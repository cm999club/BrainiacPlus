import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/model_catalog/figures.dart';
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/services/close_reminder.dart';
import 'package:brainiac_plus/core/services/ds4_control_service.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/gpu_lease.dart';
import 'package:brainiac_plus/core/services/gpu_lease_provider.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/model_suggestions_service.dart';
import 'package:brainiac_plus/core/services/ollama_admin.dart';
import 'package:brainiac_plus/core/services/ollama_pull.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_models.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_session_api.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_models_provider.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/local_server_providers.dart';
import 'package:brainiac_plus/features/settings/providers/ollama_inventory_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/engine_control_fakes.dart';
import '../settings/images_fakes.dart';
import '../settings/settings_screen_fakes.dart';

const _qwenGguf = '/home/tester/ai/models/Qwen3.8-27B-UD-Q4_K_XL.gguf';

class _NoProcess implements ProcessRunner {
  const _NoProcess();

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async => const ProcessRunResult(exitCode: 0, stdout: '', stderr: '');
}

/// I motori come dice la prova: nessun socket.
class _Probe extends EngineProbe {
  _Probe(this.up);

  Set<LocalAiBackend> up;
  String? qwenPath = _qwenGguf;

  @override
  Future<EngineLive> read({String? customUrl}) async => EngineLive(
    up: {for (final e in LocalAiBackend.values) e: up.contains(e)},
  );

  @override
  Future<bool> answers(String baseUrl) async => false;

  @override
  Future<QwenProps?> readQwenProps() async => QwenProps(modelPath: qwenPath);
}

/// Ollama con due modelli; le azioni si ricordano e finiscono quando dice la
/// prova.
class _Admin extends FakeOllamaAdmin {
  _Admin({super.models});

  final calls = <String>[];
  Completer<bool>? hold;
  bool answer = true;
  int reads = 0;

  Future<bool> _do(String call) {
    calls.add(call);
    return hold?.future ?? Future.value(answer);
  }

  @override
  Future<List<OllamaInstalledModel>?> installed() async {
    reads++;
    return models;
  }

  @override
  Future<bool> load(String model) => _do('load $model');
  @override
  Future<bool> unload(String model) => _do('unload $model');
  @override
  Future<bool> delete(String model) => _do('delete $model');
}

class _GpuProbe extends FakeMachineProbe {
  _GpuProbe() : super(diskFree: 100 * gib);

  @override
  Future<({int used, int total})?> gpuVram(GpuMaker maker) async =>
      (used: 26000000000, total: 34208743424);
}

const _models = [
  OllamaInstalledModel(
    name: 'qwen3:8b',
    sizeBytes: 5 * gib,
    parameterSize: '8.2B',
    quantization: 'Q4_K_M',
    contextLength: 40960,
    capabilities: ['completion', 'tools', 'thinking'],
    loadedVramBytes: 6 * gib,
    loadedTotalBytes: 6 * gib,
  ),
  OllamaInstalledModel(
    name: 'gemma3:4b',
    sizeBytes: 3 * gib,
    capabilities: ['completion', 'vision'],
  ),
];

OllamaModelInfo _suggestion(
  String name,
  String title,
  double size,
  ModelRecommendationRating rating,
  String reason,
) => OllamaModelInfo(
  name: name,
  displayName: title,
  description: '',
  sizeGB: size,
  tags: const [],
  rating: rating,
  reason: reason,
);

/// La riserva è qwen3:8b di Ollama, il motore in uso è Qwen.
const _settings = ExtendedAppSettings(
  aiBackendPreset: 'llamacpp',
  ollamaModelName: 'qwen3:8b',
  aiFallbackBackend: 'ollama',
  aiFallbackModel: 'qwen3:8b',
  aiFailoverEnabled: true,
);

Future<void> _settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Matcher _refusal(String code, [String? says]) => throwsA(
  isA<PhoneApiError>()
      .having((e) => e.code, 'code', code)
      .having((e) => e.reason, 'reason', contains(says ?? '')),
);

void main() {
  late ProviderContainer c;
  late _Probe probe;
  late _Admin admin;
  late FakeEngineControl control;
  late FakeOllamaPullClient pulls;
  late GpuLease lease;
  late List<RunningWorkItem> work;

  setUp(() => SharedPreferences.setMockInitialValues({}));

  void build({
    Set<LocalAiBackend> up = const {
      LocalAiBackend.llamacpp,
      LocalAiBackend.ollama,
    },
    ExtendedAppSettings settings = _settings,
    bool scripts = true,
    List<Ds4DiskModel> ds4Disk = const [],
  }) {
    probe = _Probe(up);
    admin = _Admin(models: _models);
    control = FakeEngineControl()..controllable = scripts;
    pulls = FakeOllamaPullClient(answer: null);
    lease = GpuLease();
    work = [];
    c = ProviderContainer(
      overrides: [
        extendedSettingsProvider.overrideWith(
          (ref) => SeededSettings(settings),
        ),
        ...engineControlOverrides(control: control, probe: probe),
        ollamaAdminProvider.overrideWithValue(admin),
        engineRunningWorkProvider.overrideWithValue((_) => work),
        allRunningWorkProvider.overrideWithValue(() => work),
        gpuLeaseProvider.overrideWithValue(lease),
        ds4ControlServiceProvider.overrideWithValue(
          Ds4ControlService(
            runner: const _NoProcess(),
            home: '/home/tester',
            isLinux: true,
            pathExists: (_) => scripts,
            probeModels: () async => null,
            gpuHolder: () async => null,
            modelsJson: () async => null,
          ),
        ),
        ds4DiskListerProvider.overrideWithValue((_) async => ds4Disk),
        ds4BuildReaderProvider.overrideWithValue((_) async => null),
        recommendedModelsProvider.overrideWith(
          (ref) async => [
            _suggestion(
              'qwen3:8b',
              'Qwen3 8B',
              5,
              ModelRecommendationRating.optimal,
              'Ci sta comodo',
            ),
            _suggestion(
              'llama3.2:3b',
              'Llama 3.2 3B',
              2,
              ModelRecommendationRating.good,
              'Veloce',
            ),
          ],
        ),
        ...imagesFakes(pullClient: pulls, probe: _GpuProbe()),
      ],
    );
    addTearDown(c.dispose);
  }

  Future<Map<String, Object?>> ask(
    String method, [
    Map<String, Object?> params = const {},
    bool canManage = true,
  ]) =>
      c.read(phoneModelsProvider).handle(method, params, canManage: canManage);

  Map<String, Object?> last(Map<String, Object?> state) =>
      state['last']! as Map<String, Object?>;

  ExtendedAppSettings settings() => c.read(extendedSettingsProvider);

  test('models.get dà la risposta della fixture, la stessa che legge '
      'l\'app per iPhone e iPad', () async {
    build();
    final fixture =
        jsonDecode(
              File(
                'mobile/brainiacplus_ios/Tests/BrainiacLinkTests/Fixtures/'
                'session_models_get.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    final got = await ask('models.get');
    expect(jsonDecode(jsonEncode(got)), (fixture['message'] as Map)['result']);
  });

  test('nessun percorso del computer nella risposta', () async {
    build();
    expect(jsonEncode(await ask('models.get')), isNot(contains('/home/')));
  });

  test('senza il permesso si guarda e basta: ogni azione è rifiutata e non '
      'arriva a nessuna porta', () async {
    build();
    expect((await ask('models.get', {}, false))['canManage'], isFalse);
    for (final (method, params) in <(String, Map<String, Object?>)>[
      ('models.download', {'model': 'llama3.2:3b'}),
      ('models.cancelDownload', {'model': 'llama3.2:3b'}),
      ('models.load', {'model': 'gemma3:4b'}),
      ('models.unload', {'model': 'qwen3:8b', 'force': true}),
      ('models.delete', {'model': 'gemma3:4b'}),
      ('models.use', {'model': 'gemma3:4b', 'role': 'chat'}),
      ('engine.start', {'engine': 'ds4'}),
      ('engine.stop', {'engine': 'llamacpp', 'force': true}),
      ('engine.model', {'engine': 'llamacpp', 'model': 'turbo'}),
      ('engine.use', {'engine': 'ollama', 'force': true}),
    ]) {
      await expectLater(
        ask(method, params, false),
        _refusal('refused', 'Può far lavorare'),
        reason: method,
      );
    }
    expect(control.calls, isEmpty);
    expect(admin.calls, isEmpty);
    expect(pulls.calls, isEmpty);
    expect(settings().toJson(), _settings.toJson());
  });

  test('senza gli script (macOS, Windows) DS4 e Qwen non si mostrano, e non '
      'si avviano', () async {
    build(
      scripts: false,
      up: {LocalAiBackend.ollama},
      settings: const ExtendedAppSettings(
        aiBackendPreset: 'ollama',
        ollamaModelName: 'qwen3:8b',
      ),
    );
    final engines = (await ask('models.get'))['engines']! as List;
    expect([for (final e in engines) (e as Map)['id']], ['ollama']);
    await expectLater(
      ask('engine.start', {'engine': 'llamacpp'}),
      _refusal('refused'),
    );
  });

  test('Ollama non si accende né si spegne da qui: chiederebbe la password '
      'sul computer', () async {
    build();
    for (final method in ['engine.start', 'engine.stop']) {
      await expectLater(
        ask(method, {'engine': 'ollama'}),
        _refusal('refused', 'solo dal'),
      );
    }
  });

  group('scaricare', () {
    test('parte subito, si vede avanzare e lascia l\'esito; la chat non '
        'cambia modello', () async {
      build();
      expect(await ask('models.download', {'model': 'llama3.2:3b'}), {
        'accepted': true,
      });
      await _settle();
      expect(pulls.calls, ['llama3.2:3b']);
      pulls.pulls.single.emit(
        const PullProgress(
          doneBytes: gib,
          totalBytes: 2 * gib,
          status: 'pulling',
        ),
      );
      await _settle();
      final job = (await ask('models.get'))['download']! as Map;
      expect(job['model'], 'llama3.2:3b');
      expect(job['done'], gib);
      expect(job['total'], 2 * gib);
      expect(job['canCancel'], isTrue);

      // Un altro intanto no.
      await expectLater(
        ask('models.download', {'model': 'gemma3:1b'}),
        _refusal('busy', 'llama3.2:3b'),
      );

      pulls.pulls.single.finish(const PullDone());
      await _settle();
      final after = await ask('models.get');
      expect(after['download'], isNull);
      expect(last(after)['ok'], isTrue);
      expect(last(after)['text'], contains('llama3.2:3b'));
      expect(settings().ollamaModelName, 'qwen3:8b');
    });

    test('si annulla solo quello in corso', () async {
      build();
      await ask('models.download', {'model': 'llama3.2:3b'});
      await _settle();
      await expectLater(
        ask('models.cancelDownload', {'model': 'altro'}),
        _refusal('gone'),
      );
      await ask('models.cancelDownload', {'model': 'llama3.2:3b'});
      await _settle();
      expect(pulls.pulls.single.cancelled, isTrue);
    });

    test('un nome che non è un nome di modello non arriva a Ollama', () async {
      build();
      for (final bad in [
        null,
        '',
        7,
        'due parole',
        '../segreto',
        'a/../b',
        'https://evil.example/m',
        '-rf',
        'm:tag:altro',
        'x' * 201,
      ]) {
        await expectLater(
          ask('models.download', {'model': bad}),
          _refusal('badModel'),
          reason: '$bad',
        );
      }
      expect(pulls.calls, isEmpty);
      expect(checkModelName('hf.co/unsloth/Qwen3-8B-GGUF:Q4_K_M'), isNotEmpty);
    });

    test('con Ollama spento lo dice', () async {
      build(up: {LocalAiBackend.llamacpp});
      await expectLater(
        ask('models.download', {'model': 'llama3.2:3b'}),
        _refusal('ollamaOff'),
      );
    });
  });

  group('i modelli di Ollama', () {
    test('caricare accanto a Qwen è rifiutato col motivo; con la GPU libera '
        'parte e lascia l\'esito', () async {
      build();
      await expectLater(
        ask('models.load', {'model': 'gemma3:4b'}),
        _refusal('gpu', 'Qwen'),
      );
      probe.up = {LocalAiBackend.ollama};
      admin.hold = Completer();
      await ask('models.load', {'model': 'gemma3:4b'});
      final rows =
          ((await ask('models.get'))['ollama']! as Map)['models'] as List;
      expect((rows[1] as Map)['busy'], 'carico');
      // Uno alla volta.
      await expectLater(
        ask('models.delete', {'model': 'gemma3:4b'}),
        _refusal('busy'),
      );
      admin.hold!.complete(true);
      await _settle();
      expect(admin.calls, ['load gemma3:4b']);
      final state = await ask('models.get');
      expect(last(state)['ok'], isTrue);
      expect(last(state)['text'], startsWith('gemma3:4b: '));
    });

    test('una generazione ha la scheda: non si carica niente', () async {
      build(up: {LocalAiBackend.ollama});
      final turn = (await lease.takeTurn())!;
      turn.pauseText();
      await expectLater(
        ask('models.load', {'model': 'gemma3:4b'}),
        _refusal('gpu'),
      );
      expect(admin.calls, isEmpty);
    });

    test('eliminare: mai un modello in uso, mai uno che non c\'è', () async {
      build();
      await expectLater(
        ask('models.delete', {'model': 'qwen3:8b'}),
        _refusal('inUse', 'Riserva'),
      );
      await expectLater(
        ask('models.delete', {'model': 'mai-visto'}),
        _refusal('gone'),
      );
      expect(admin.calls, isEmpty);
      await ask('models.delete', {'model': 'gemma3:4b'});
      await _settle();
      expect(admin.calls, ['delete gemma3:4b']);
    });

    test(
      'un fallimento di Ollama arriva come esito, non come silenzio',
      () async {
        build();
        admin.answer = false;
        await ask('models.delete', {'model': 'gemma3:4b'});
        await _settle();
        expect(last(await ask('models.get'))['ok'], isFalse);
      },
    );

    test('togliere dalla memoria mentre lavora chiede conferma', () async {
      build();
      work = const [RunningWorkItem(label: 'Riassunto', state: 'in corso')];
      await expectLater(
        ask('models.unload', {'model': 'qwen3:8b'}),
        _refusal('working', 'Riassunto'),
      );
      await ask('models.unload', {'model': 'qwen3:8b', 'force': true});
      await _settle();
      expect(admin.calls, ['unload qwen3:8b']);
    });

    test(
      '«Usa per…» salva la scelta; le immagini solo a chi le legge',
      () async {
        build();
        await ask('models.use', {'model': 'gemma3:4b', 'role': 'chat'});
        expect(settings().ollamaModelName, 'gemma3:4b');
        await ask('models.use', {'model': 'gemma3:4b', 'role': 'reserve'});
        expect(settings().aiFallbackModel, 'gemma3:4b');
        await ask('models.use', {'model': 'gemma3:4b', 'role': 'images'});
        expect(settings().ollamaVisionModel, 'gemma3:4b');
        await expectLater(
          ask('models.use', {'model': 'qwen3:8b', 'role': 'images'}),
          _refusal('badRole'),
        );
        await expectLater(
          ask('models.use', {'model': 'qwen3:8b', 'role': 'altro'}),
          _refusal('badRole'),
        );
      },
    );

    test(
      'l\'elenco non si richiede a ogni colpo, ma dopo un\'azione sì',
      () async {
        build();
        await ask('models.get');
        await ask('models.get');
        expect(admin.reads, 1);
        await ask('models.delete', {'model': 'gemma3:4b'});
        await _settle();
        await ask('models.get');
        expect(admin.reads, 2);
      },
    );
  });

  group('i motori', () {
    test('DS4 non parte con Qwen sulla GPU; a GPU libera risponde subito e '
        'intanto dice «Avvio…»', () async {
      build();
      await expectLater(
        ask('engine.start', {'engine': 'ds4'}),
        _refusal('gpu', 'Qwen'),
      );
      expect(control.calls, isEmpty);

      probe.up = {};
      final hold = control.holds['start ds4'] = Completer();
      await ask('engine.start', {'engine': 'ds4'});
      await _settle();
      Map ds4(Map<String, Object?> s) => (s['engines']! as List)
          .cast<Map>()
          .firstWhere((e) => e['id'] == 'ds4');
      expect(ds4(await ask('models.get'))['activity'], 'Avvio…');
      await expectLater(
        ask('engine.start', {'engine': 'ds4'}),
        _refusal('busy'),
      );
      hold.complete((ok: true, message: 'DS4 pronto.'));
      await _settle();
      final state = await ask('models.get');
      expect(ds4(state)['activity'], isNull);
      expect(last(state)['text'], 'DS4: DS4 pronto.');
    });

    test(
      'fermare un motore che lavora chiede conferma, poi lo ferma',
      () async {
        build();
        work = const [RunningWorkItem(label: 'Una chat', state: 'in corso')];
        await expectLater(
          ask('engine.stop', {'engine': 'llamacpp'}),
          _refusal('working', 'Una chat'),
        );
        expect(control.calls, isEmpty);
        await ask('engine.stop', {'engine': 'llamacpp', 'force': true});
        await _settle();
        expect(control.calls, ['stop llamacpp']);
      },
    );

    test('cambiare modello a Qwen acceso lo salva e lo riavvia; lo stesso '
        'modello no', () async {
      build();
      await ask('engine.model', {'engine': 'llamacpp', 'model': 'normale'});
      await _settle();
      expect(control.calls, isEmpty);
      await ask('engine.model', {'engine': 'llamacpp', 'model': 'turbo'});
      await _settle();
      expect(settings().qwenModel, 'turbo');
      expect(control.calls, ['stop llamacpp', 'start llamacpp']);
      await expectLater(
        ask('engine.model', {'engine': 'llamacpp', 'model': '../x'}),
        _refusal('gone'),
      );
    });

    test(
      'mentre lavora, un modello nuovo non si salva senza conferma',
      () async {
        build();
        work = const [RunningWorkItem(label: 'Una chat', state: 'in corso')];
        await expectLater(
          ask('engine.model', {'engine': 'llamacpp', 'model': 'turbo'}),
          _refusal('working'),
        );
        expect(settings().qwenModel, _settings.qwenModel);
      },
    );

    test('DS4 spento: si sceglie un file che c\'è, senza avviarlo', () async {
      build(
        ds4Disk: const [Ds4DiskModel(file: 'mio.gguf', bytes: gib)],
      );
      await ask('engine.model', {'engine': 'ds4', 'model': 'mio.gguf'});
      await _settle();
      expect(settings().ds4Model, 'mio.gguf');
      expect(control.calls, isEmpty);
      await expectLater(
        ask('engine.model', {'engine': 'ds4', 'model': 'altro.gguf'}),
        _refusal('gone'),
      );
    });

    test(
      '«Usa questo motore» cambia chi risponde, con conferma se lavora',
      () async {
        build();
        work = const [RunningWorkItem(label: 'Una chat', state: 'in corso')];
        await expectLater(
          ask('engine.use', {'engine': 'ollama'}),
          _refusal('working'),
        );
        await ask('engine.use', {'engine': 'ollama', 'force': true});
        expect(settings().aiBackendPreset, 'ollama');
        await expectLater(
          ask('engine.use', {'engine': 'inventato'}),
          _refusal('badEngine'),
        );
      },
    );
  });

  test('un messaggio lunghissimo di uno script arriva corto', () async {
    build();
    control.answers['stop llamacpp'] = (ok: false, message: 'x' * 5000);
    await ask('engine.stop', {'engine': 'llamacpp'});
    await _settle();
    expect((last(await ask('models.get'))['text']! as String).length, 401);
  });
}
