import 'package:brainiac_plus/core/services/ds4_control_service.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/engine_vision.dart';
import 'package:brainiac_plus/core/services/inference_telemetry_service.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/local_server_control.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/qwen_model.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_providers.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/local_server_providers.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

/// Every script call, recorded; the scripts «succeed».
class _Runner implements ProcessRunner {
  final calls = <String>[];

  /// What each call added to the environment, null for nothing.
  final envs = <Map<String, String>?>[];
  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    calls.add('${executable.split('/').last} ${args.join(' ')}');
    envs.add(environment);
    return const ProcessRunResult.ok('fatto');
  }
}

/// Answers [EngineProbe.readVision] with [answer]; each question is kept as
/// `'<engine> <baseUrl> <model>'`. Nothing else reaches a server.
class _VisionProbe extends EngineProbe {
  _VisionProbe(this.answer)
    : super(
        getJson: (_) async => null,
        telemetry: InferenceTelemetryService(fetcher: (_) async => ''),
      );

  final EngineVision Function(LocalAiBackend engine) answer;
  final asked = <String>[];

  @override
  Future<EngineVision> readVision(
    LocalAiBackend engine, {
    required String baseUrl,
    String? model,
  }) async {
    asked.add('${engine.name} $baseUrl $model');
    return answer(engine);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  (EngineControl, _Runner, List<String>) control() {
    final runner = _Runner();
    final unloaded = <String>[];
    return (
      EngineControl(
        ds4: Ds4ControlService(
          runner: runner,
          home: '/h',
          isLinux: true,
          pathExists: (_) => true,
          probeModels: () async => null,
          gpuHolder: () async => null,
        ),
        servers: LocalServerControl(
          runner: runner,
          home: '/h',
          isLinux: true,
          pathExists: (_) => true,
        ),
        probe: EngineProbe(
          postJson: (url, body) async {
            unloaded.add('${body['model']}');
            return true;
          },
        ),
      ),
      runner,
      unloaded,
    );
  }

  group('qwenLoadedModelProvider', () {
    /// Qwen [up] or not in the engines' probe; every question to a server
    /// lands in [asked].
    ProviderContainer containerFor(bool up, List<Uri> asked) {
      final c = ProviderContainer(
        overrides: [
          enginesLiveProvider.overrideWith(
            (ref) async => EngineLive(up: {LocalAiBackend.llamacpp: up}),
          ),
          engineProbeProvider.overrideWithValue(
            EngineProbe(
              getJson: (url) async {
                asked.add(url);
                return url.path == '/props'
                    ? {
                        'model_path':
                            '/x/Huihui-Qwen3.8-27B-abliterated-UD-Q5_K_XL.gguf',
                      }
                    : null;
              },
            ),
          ),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    test('the loaded GGUF is read from /props while Qwen answers', () async {
      final asked = <Uri>[];
      final c = containerFor(true, asked);
      final sub = c.listen(qwenLoadedModelProvider, (_, _) {});
      addTearDown(sub.close);
      await c.read(enginesLiveProvider.future);
      expect(
        await c.read(qwenLoadedModelProvider.future),
        '/x/Huihui-Qwen3.8-27B-abliterated-UD-Q5_K_XL.gguf',
      );
      expect(asked.single.toString(), 'http://127.0.0.1:8081/props');
    });

    test('off, nothing is asked and nothing is loaded', () async {
      final asked = <Uri>[];
      final c = containerFor(false, asked);
      final sub = c.listen(qwenLoadedModelProvider, (_, _) {});
      addTearDown(sub.close);
      await c.read(enginesLiveProvider.future);
      expect(await c.read(qwenLoadedModelProvider.future), isNull);
      expect(asked, isEmpty);
    });

    // The engine card can look at Qwen while DS4 is in use (spec
    // 2026-11-21-engine-deck, §6.2): the GGUF follows Qwen's own state.
    test('qwenLoadedModelProvider reads Qwen while Qwen is up, whatever '
        'engine is in use', () async {
      final container = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => _Seed(const ExtendedAppSettings(aiBackendPreset: 'ds4')),
          ),
          enginesLiveProvider.overrideWith(
            (ref) async =>
                const EngineLive(up: {LocalAiBackend.llamacpp: true}),
          ),
          engineProbeProvider.overrideWithValue(
            EngineProbe(
              getJson: (u) async => u.path == '/props'
                  ? <String, Object?>{
                      'model_path': '/m/Qwen3.8-27B-UD-Q4_K_XL.gguf',
                    }
                  : null,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(qwenLoadedModelProvider, (_, _) {});
      await container.read(enginesLiveProvider.future);
      expect(
        await container.read(qwenLoadedModelProvider.future),
        '/m/Qwen3.8-27B-UD-Q4_K_XL.gguf',
      );
    });
  });

  // Qwen's VRAM figures — the GPU row of its tile, «Qwen tiene …», the room
  // an Ollama model has beside it — follow the GGUF: the one Qwen holds
  // while it is up (`/props` → `model_path`), the saved choice while it is
  // off, because the next start loads that one.
  group('qwenSpecsModelProvider', () {
    const abliteratedPath =
        '/h/ai/models/llamacpp/qwen3.8-27b-abliterated/'
        'Huihui-Qwen3.8-27B-abliterated-UD-Q5_K_XL.gguf';
    const normalePath =
        '/h/ai/models/llamacpp/qwen3.8-27b/Qwen3.8-27B-UD-Q4_K_XL.gguf';

    /// A container where Qwen is [up] (or not) in the engines' probe and
    /// `/props` names [path]; [asked] records every path the probe read.
    ProviderContainer containerFor({
      required String saved,
      required bool Function() up,
      required String? Function() path,
      required List<String> asked,
    }) {
      final c = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => _Seed(ExtendedAppSettings(qwenModel: saved)),
          ),
          enginesLiveProvider.overrideWith(
            (ref) async => EngineLive(up: {LocalAiBackend.llamacpp: up()}),
          ),
          engineProbeProvider.overrideWithValue(
            EngineProbe(
              getJson: (url) async {
                asked.add(url.path);
                final p = path();
                return url.path == '/props' && p != null
                    ? {'model_path': p}
                    : null;
              },
            ),
          ),
        ],
      );
      addTearDown(c.dispose);
      final sub = c.listen(qwenSpecsModelProvider, (_, _) {});
      addTearDown(sub.close);
      return c;
    }

    Future<QwenModel> settle(ProviderContainer c) async {
      await c.read(enginesLiveProvider.future);
      await c.read(qwenHeldModelProvider.future);
      return c.read(qwenSpecsModelProvider);
    }

    test('Qwen off: the saved choice, and /props is not asked', () async {
      for (final (saved, expected) in [
        ('abliterated', QwenModel.abliterated),
        ('normale', QwenModel.normale),
        ('altro', QwenModel.normale),
      ]) {
        final asked = <String>[];
        final c = containerFor(
          saved: saved,
          up: () => false,
          path: () => abliteratedPath,
          asked: asked,
        );
        expect(await settle(c), expected, reason: saved);
        expect(asked, isNot(contains('/props')), reason: saved);
      }
    });

    test('Qwen on: the GGUF it holds, whatever was saved', () async {
      for (final (saved, path, expected) in [
        ('normale', abliteratedPath, QwenModel.abliterated),
        ('abliterated', normalePath, QwenModel.normale),
      ]) {
        final asked = <String>[];
        final c = containerFor(
          saved: saved,
          up: () => true,
          path: () => path,
          asked: asked,
        );
        expect(await settle(c), expected, reason: saved);
        expect(asked, ['/props'], reason: saved);
      }
    });

    test('Qwen on with a GGUF outside the list, or no /props answer: the '
        'saved choice', () async {
      for (final path in ['/x/Other-Q8_0.gguf', null]) {
        final c = containerFor(
          saved: 'abliterated',
          up: () => true,
          path: () => path,
          asked: [],
        );
        expect(await settle(c), QwenModel.abliterated, reason: '$path');
      }
    });

    test('a restart is read again when Qwen is back up, and never polled '
        'meanwhile', () async {
      var up = true;
      String? path = abliteratedPath;
      final asked = <String>[];
      final c = containerFor(
        saved: 'normale',
        up: () => up,
        path: () => path,
        asked: asked,
      );
      expect(await settle(c), QwenModel.abliterated);

      // Another round of the probe with Qwen still up: nothing re-read.
      c.invalidate(enginesLiveProvider);
      expect(await settle(c), QwenModel.abliterated);
      expect(asked, ['/props']);

      // Stopped: the saved choice, which the next start loads, and a
      // choice saved meanwhile.
      up = false;
      c.invalidate(enginesLiveProvider);
      expect(await settle(c), QwenModel.normale);
      await c
          .read(extendedSettingsProvider.notifier)
          .setSettings(const ExtendedAppSettings(qwenModel: 'abliterated'));
      expect(c.read(qwenSpecsModelProvider), QwenModel.abliterated);

      // Started again from a terminal with the normal GGUF: what it holds,
      // not what was saved.
      up = true;
      path = normalePath;
      c.invalidate(enginesLiveProvider);
      expect(await settle(c), QwenModel.normale);
      expect(asked, ['/props', '/props']);
    });
  });

  group('EngineControl', () {
    test('starts and stops DS4 and Qwen through their own scripts', () async {
      final (c, runner, _) = control();
      expect(c.canControl(LocalAiBackend.ds4), isTrue);
      expect(c.canControl(LocalAiBackend.llamacpp), isTrue);
      expect(c.canControl(LocalAiBackend.ollama), isFalse);
      await c.start(LocalAiBackend.ds4);
      await c.stop(LocalAiBackend.ds4);
      await c.start(LocalAiBackend.llamacpp);
      await c.stop(LocalAiBackend.llamacpp);
      expect(runner.calls, [
        'ds4ctl start',
        'ds4ctl stop',
        'qwenctl start',
        'qwenctl stop',
      ]);
    });

    test('Qwen starts with the GGUF saved in the settings, read at each '
        'start', () async {
      final runner = _Runner();
      final container = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => _Seed(const ExtendedAppSettings(qwenModel: 'abliterated')),
          ),
          localServerControlProvider.overrideWithValue(
            LocalServerControl(
              runner: runner,
              home: '/h',
              isLinux: true,
              pathExists: (_) => true,
            ),
          ),
          ds4ControlServiceProvider.overrideWithValue(
            Ds4ControlService(isLinux: false),
          ),
          engineProbeProvider.overrideWithValue(
            EngineProbe(getJson: (_) async => null),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(engineControlProvider)
          .start(LocalAiBackend.llamacpp);
      expect(runner.calls.last, 'qwenctl start');
      expect(runner.envs.last, {'QWEN_MODEL': 'abliterated'});

      await container
          .read(extendedSettingsProvider.notifier)
          .setSettings(const ExtendedAppSettings(qwenModel: 'normale'));
      await container
          .read(engineControlProvider)
          .start(LocalAiBackend.llamacpp);
      expect(runner.envs.last, {'QWEN_MODEL': 'normale'});
    });

    test('DS4 starts with the model saved in the settings, read at each '
        'start', () async {
      final runner = _Runner();
      final container = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => _Seed(
              const ExtendedAppSettings(ds4Model: 'GLM-5.3-Flash-Q2.gguf'),
            ),
          ),
          ds4ControlServiceProvider.overrideWithValue(
            Ds4ControlService(
              runner: runner,
              home: '/h',
              isLinux: true,
              pathExists: (_) => true,
              probeModels: () async => null,
              gpuHolder: () async => null,
            ),
          ),
          engineProbeProvider.overrideWithValue(
            EngineProbe(getJson: (_) async => null),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(engineControlProvider).start(LocalAiBackend.ds4);
      expect(runner.calls.last, 'ds4ctl start');
      expect(runner.envs.last, {'DS4_MODEL': 'gguf/GLM-5.3-Flash-Q2.gguf'});

      await container
          .read(extendedSettingsProvider.notifier)
          .setSettings(const ExtendedAppSettings());
      await container.read(engineControlProvider).start(LocalAiBackend.ds4);
      expect(runner.envs.last, isNull);
    });

    test('Ollama and custom are not started from here, and say so', () async {
      final (c, runner, _) = control();
      for (final b in [LocalAiBackend.ollama, LocalAiBackend.custom]) {
        expect((await c.start(b)).ok, isFalse);
        expect((await c.stop(b)).ok, isFalse);
      }
      expect(runner.calls, isEmpty);
    });

    test('each GPU block is freed by its own action', () async {
      final (c, runner, unloaded) = control();
      Future<void> free(GpuFreeAction a, {String? model}) => c.free(
        GpuBlock(message: '', action: a, actionLabel: '', ollamaModel: model),
      );
      await free(GpuFreeAction.stopQwen);
      await free(GpuFreeAction.stopDs4);
      await free(GpuFreeAction.stopRizzo);
      await free(GpuFreeAction.unloadOllama, model: 'qwen3:32b');
      expect(runner.calls, ['qwenctl stop', 'ds4ctl stop', 'rizzoctl stop']);
      expect(unloaded, ['qwen3:32b']);
    });

    test('an Ollama that does not unload points to the command', () async {
      final c = EngineControl(
        ds4: Ds4ControlService(isLinux: false),
        servers: LocalServerControl(isLinux: false),
        probe: EngineProbe(postJson: (_, _) async => false),
      );
      final r = await c.free(
        const GpuBlock(
          message: '',
          action: GpuFreeAction.unloadOllama,
          actionLabel: '',
          ollamaModel: 'qwen3:32b',
        ),
      );
      expect(r.ok, isFalse);
      expect(r.message, contains('ollama stop qwen3:32b'));
    });
  });

  group('enginesLiveProvider', () {
    Future<List<String>> askedWith(ExtendedAppSettings s) async {
      final asked = <String>[];
      final c = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith((ref) => _Seed(s)),
          enginesLiveRefreshProvider.overrideWithValue(null),
          engineProbeProvider.overrideWithValue(
            EngineProbe(
              getJson: (url) async {
                asked.add(url.toString());
                return null;
              },
              telemetry: InferenceTelemetryService(fetcher: (_) async => ''),
            ),
          ),
        ],
      );
      addTearDown(c.dispose);
      final sub = c.listen(enginesLiveProvider, (_, _) {});
      addTearDown(sub.close);
      await c.read(enginesLiveProvider.future);
      return asked;
    }

    test('the custom address is knocked on only while it is in use', () async {
      const remote = 'http://192.168.1.50:9000';
      expect(
        await askedWith(
          const ExtendedAppSettings(
            aiBackendPreset: 'llamacpp',
            ollamaEndpoint: remote,
          ),
        ),
        isNot(contains(startsWith(remote))),
      );
      expect(
        await askedWith(
          const ExtendedAppSettings(
            aiBackendPreset: 'custom',
            ollamaEndpoint: remote,
          ),
        ),
        contains('$remote/v1/models'),
      );
    });
  });

  // Personalizzato's own state, for its card: what the engines' probe says
  // while it is in use, else its saved address asked only while watched.
  group('customEngineLiveProvider', () {
    ProviderContainer box(
      ExtendedAppSettings s,
      List<Uri> asked, {
      EngineLive? live,
      Duration? refresh,
    }) => ProviderContainer(
      overrides: [
        extendedSettingsProvider.overrideWith((ref) => _Seed(s)),
        engineProbeProvider.overrideWithValue(
          EngineProbe(
            getJson: (u) async {
              asked.add(u);
              return u.port == 9000 ? <String, Object?>{'data': []} : null;
            },
            telemetry: InferenceTelemetryService(fetcher: (_) async => ''),
          ),
        ),
        enginesLiveRefreshProvider.overrideWithValue(refresh),
        if (live != null) enginesLiveProvider.overrideWith((ref) async => live),
      ],
    );

    test('Personalizzato not in use: its saved address is asked only while '
        'watched', () async {
      final asked = <Uri>[];
      final c = box(
        const ExtendedAppSettings(
          aiBackendPreset: 'ollama',
          ollamaEndpoint: 'http://127.0.0.1:9000/v1',
        ),
        asked,
      );
      addTearDown(c.dispose);
      final sub = c.listen(customEngineLiveProvider, (_, _) {});
      expect(await c.read(customEngineLiveProvider.future), isTrue);
      expect(
        [
          for (final u in asked)
            if (u.port == 9000) '$u',
        ],
        ['http://127.0.0.1:9000/v1/models'],
      );
      sub.close();
      await pumpEventQueue();
      expect(asked.where((u) => u.port == 9000), hasLength(1));
    });

    test('Personalizzato in use: what the engines\' probe says, no request '
        'of its own', () async {
      final asked = <Uri>[];
      final c = box(
        const ExtendedAppSettings(
          aiBackendPreset: 'custom',
          ollamaEndpoint: 'http://127.0.0.1:9000/v1',
        ),
        asked,
        live: const EngineLive(up: {LocalAiBackend.custom: false}),
      );
      addTearDown(c.dispose);
      c.listen(customEngineLiveProvider, (_, _) {});
      expect(await c.read(customEngineLiveProvider.future), isFalse);
      expect(asked.where((u) => u.port == 9000), isEmpty);
    });

    test('no saved address: no state and no request', () async {
      final asked = <Uri>[];
      final c = box(
        const ExtendedAppSettings(aiBackendPreset: 'ollama'),
        asked,
      );
      addTearDown(c.dispose);
      c.listen(customEngineLiveProvider, (_, _) {});
      expect(await c.read(customEngineLiveProvider.future), isNull);
      expect(asked, isEmpty);
    });

    test('a blank address is no address', () async {
      final asked = <Uri>[];
      final c = box(
        const ExtendedAppSettings(
          aiBackendPreset: 'custom',
          ollamaEndpoint: '   ',
        ),
        asked,
      );
      addTearDown(c.dispose);
      c.listen(customEngineLiveProvider, (_, _) {});
      expect(await c.read(customEngineLiveProvider.future), isNull);
      expect(asked, isEmpty);
    });

    testWidgets('not in use: asked again after each answer while watched, '
        'never once nobody watches', (t) async {
      final asked = <Uri>[];
      final c = box(
        const ExtendedAppSettings(
          aiBackendPreset: 'ds4',
          ollamaEndpoint: 'http://127.0.0.1:9000',
        ),
        asked,
        refresh: const Duration(seconds: 4),
      );
      addTearDown(c.dispose);
      final sub = c.listen(customEngineLiveProvider, (_, _) {});
      await t.pump();
      int at9000() => asked.where((u) => u.port == 9000).length;
      expect(at9000(), 1);
      await t.pump(const Duration(seconds: 4));
      await t.pump();
      expect(at9000(), 2);
      sub.close();
      await t.pump();
      await t.pump(const Duration(seconds: 20));
      expect(at9000(), 2);
    });
  });

  // Whether the chat engine reads images: asked of the engine the chat
  // talks to, at its address, for its model.
  group('chatEngineVisionProvider', () {
    test('asks the chat engine, returns its answer, and asks again when '
        'the engine changes', () async {
      const ds4Says = EngineVision(false, VisionEvidence.inputModalities);
      const ollamaSays = EngineVision(true, VisionEvidence.ollamaCapabilities);
      final probe = _VisionProbe(
        (e) => e == LocalAiBackend.ds4 ? ds4Says : ollamaSays,
      );
      final c = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => _Seed(
              const ExtendedAppSettings(
                aiBackendPreset: 'ds4',
                ollamaModelName: 'gemma4:12b',
              ),
            ),
          ),
          enginesLiveProvider.overrideWith(
            (ref) async => const EngineLive(
              up: {LocalAiBackend.ds4: true, LocalAiBackend.ollama: true},
            ),
          ),
          engineProbeProvider.overrideWithValue(probe),
        ],
      );
      addTearDown(c.dispose);
      final sub = c.listen(chatEngineVisionProvider, (_, _) {});
      addTearDown(sub.close);

      await c.read(enginesLiveProvider.future);
      expect(await c.read(chatEngineVisionProvider.future), ds4Says);
      expect(probe.asked.toSet(), {
        'ds4 http://127.0.0.1:8000 deepseek-v4-flash',
      });

      await c
          .read(extendedSettingsProvider.notifier)
          .setSettings(
            const ExtendedAppSettings(
              aiBackendPreset: 'ollama',
              ollamaModelName: 'gemma4:12b',
            ),
          );
      expect(await c.read(chatEngineVisionProvider.future), ollamaSays);
      expect(probe.asked.last, 'ollama http://127.0.0.1:11434 gemma4:12b');
    });

    test('read again when the chat engine comes up, not at every round of '
        'the probe', () async {
      var up = false;
      final probe = _VisionProbe((_) => EngineVision.unknown);
      final c = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => _Seed(const ExtendedAppSettings(aiBackendPreset: 'ds4')),
          ),
          enginesLiveProvider.overrideWith(
            (ref) async => EngineLive(up: {LocalAiBackend.ds4: up}),
          ),
          engineProbeProvider.overrideWithValue(probe),
        ],
      );
      addTearDown(c.dispose);
      final sub = c.listen(chatEngineVisionProvider, (_, _) {});
      addTearDown(sub.close);

      Future<void> round() async {
        c.invalidate(enginesLiveProvider);
        await c.read(enginesLiveProvider.future);
        await c.read(chatEngineVisionProvider.future);
      }

      await c.read(enginesLiveProvider.future);
      await c.read(chatEngineVisionProvider.future);
      final asked = probe.asked.length;

      await round();
      expect(probe.asked.length, asked, reason: 'still down: nothing new');

      up = true;
      await round();
      expect(probe.asked.length, asked + 1, reason: 'it came up');

      await round();
      expect(probe.asked.length, asked + 1, reason: 'still up');
    });
  });

  test('engineControlProvider is wired to the app\'s own doors', () {
    final runner = _Runner();
    final c = ProviderContainer(
      overrides: [
        ds4ControlServiceProvider.overrideWithValue(
          Ds4ControlService(runner: runner, isLinux: false),
        ),
        localServerControlProvider.overrideWithValue(
          LocalServerControl(runner: runner, isLinux: false),
        ),
      ],
    );
    addTearDown(c.dispose);
    final control = c.read(engineControlProvider);
    expect(control.canControl(LocalAiBackend.ds4), isFalse);
    expect(control.canControl(LocalAiBackend.llamacpp), isFalse);
  });
}
