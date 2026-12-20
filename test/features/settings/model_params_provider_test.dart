import 'package:brainiac_plus/core/model_params/backend_caps.dart';
import 'package:brainiac_plus/core/model_params/model_params_resolver.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/model_params/token_limit.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_admin.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/providers/model_params_provider.dart';
import 'package:brainiac_plus/features/settings/providers/ollama_inventory_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The profiles as the calls read them (spec 2026-10-20-model-params,
/// «Un resolver, letto per chiamata»): resolved afresh at every call from
/// the container, so a slider moves the next call and rebuilds nothing (R8).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  ProviderContainer app({List<Override> overrides = const []}) {
    final c = ProviderContainer(overrides: overrides);
    addTearDown(c.dispose);
    return c;
  }

  /// The profiles with the JSON's changes on top of the defaults.
  ModelProfiles profiles(Map<String, Object?> json) =>
      ModelProfiles.fromJson({'v': 1, ...json});

  /// The settings controller reads the store once, when it is built: waits
  /// for that, so a later change is the only thing that moves the state.
  Future<void> ready(ProviderContainer c) async {
    final settings = c.read(extendedSettingsProvider.notifier);
    while (!settings.isLoaded) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  Future<void> save(ProviderContainer c, ExtendedAppSettings s) async {
    await ready(c);
    await c.read(extendedSettingsProvider.notifier).setSettings(s);
  }

  group('modelProfilesProvider', () {
    test('is the defaults until something is saved', () {
      final c = app();
      expect(
        c.read(modelProfilesProvider).toJson(),
        ModelProfiles.defaults.toJson(),
      );
    });

    test('follows what the settings hold', () async {
      final c = app();
      final changed = profiles({
        'profiles': {
          'chat': {
            'calls': {
              'chatReply': {'answerTokens': 1234},
            },
          },
        },
      });

      await save(c, ExtendedAppSettings(modelProfiles: changed));

      expect(
        c
            .read(modelProfilesProvider)
            .profileFor(ModelProfileId.chat)
            .calls[ModelUse.chatReply]!
            .answerTokens,
        const TokenLimit.limited(1234),
      );
    });

    test('does not move when another setting does', () async {
      final c = app();
      await ready(c);
      final seen = <ModelProfiles>[];
      c.listen<ModelProfiles>(
        modelProfilesProvider,
        (_, next) => seen.add(next),
      );

      await save(c, const ExtendedAppSettings(aiBackendPreset: 'ds4'));
      await save(c, const ExtendedAppSettings(aiBackendPreset: 'ollama'));

      expect(seen, isEmpty);
    });
  });

  // The screen speaks of the engine the request goes to, and the request
  // takes its engine from the URL it is sent to (`OllamaService._engineFor`):
  // a «Personalizzato» that points at Ollama's port is Ollama, whatever the
  // preset id says.
  group('the engine, the dialect and Ollama in the route follow the URL the '
      'request goes to', () {
    Future<ProviderContainer> with_(ExtendedAppSettings s) async {
      final c = app();
      await save(c, s);
      return c;
    }

    test('a preset is its own engine', () async {
      for (final (preset, engine, dialect) in [
        ('ollama', LocalAiBackend.ollama, Dialect.ollama),
        ('ds4', LocalAiBackend.ds4, Dialect.ds4),
        ('llamacpp', LocalAiBackend.llamacpp, Dialect.llamacpp),
      ]) {
        final c = await with_(ExtendedAppSettings(aiBackendPreset: preset));
        expect(c.read(activeEngineProvider), engine, reason: preset);
        expect(c.read(activeDialectProvider), dialect, reason: preset);
      }
    });

    test('«Personalizzato» on the port of a preset is that engine', () async {
      for (final (url, engine, dialect) in [
        ('http://127.0.0.1:11434', LocalAiBackend.ollama, Dialect.ollama),
        ('http://127.0.0.1:8081', LocalAiBackend.llamacpp, Dialect.llamacpp),
        ('http://127.0.0.1:8000', LocalAiBackend.ds4, Dialect.ds4),
      ]) {
        final c = await with_(
          ExtendedAppSettings(aiBackendPreset: 'custom', ollamaEndpoint: url),
        );
        expect(c.read(activeEngineProvider), engine, reason: url);
        expect(c.read(activeDialectProvider), dialect, reason: url);
      }
    });

    test(
      '«Personalizzato» with no endpoint goes to Ollama, and says so',
      () async {
        final c = await with_(
          const ExtendedAppSettings(aiBackendPreset: 'custom'),
        );

        expect(c.read(activeEngineProvider), LocalAiBackend.ollama);
        expect(c.read(activeDialectProvider), Dialect.ollama);
        expect(c.read(ollamaInRouteProvider), isTrue);
      },
    );

    test('«Personalizzato» on a server nobody knows is custom, and speaks '
        'what its user said', () async {
      final c = await with_(
        const ExtendedAppSettings(
          aiBackendPreset: 'custom',
          ollamaEndpoint: 'http://127.0.0.1:9000',
        ),
      );
      expect(c.read(activeEngineProvider), LocalAiBackend.custom);
      expect(c.read(activeDialectProvider), Dialect.openai);
      expect(c.read(ollamaInRouteProvider), isFalse);

      await save(
        c,
        ExtendedAppSettings(
          aiBackendPreset: 'custom',
          ollamaEndpoint: 'http://127.0.0.1:9000',
          modelProfiles: profiles({'customDialect': 'llamacpp'}),
        ),
      );
      expect(c.read(activeEngineProvider), LocalAiBackend.custom);
      expect(c.read(activeDialectProvider), Dialect.llamacpp);
    });

    test('Ollama is in the route as the primary, or as the reserve while the '
        'reserve is on', () async {
      Future<bool> inRoute(ExtendedAppSettings s) async =>
          (await with_(s)).read(ollamaInRouteProvider);

      expect(
        await inRoute(const ExtendedAppSettings(aiBackendPreset: 'ollama')),
        isTrue,
      );
      // Qwen and DS4 fall back to Ollama by default.
      expect(
        await inRoute(const ExtendedAppSettings(aiBackendPreset: 'llamacpp')),
        isTrue,
      );
      expect(
        await inRoute(
          const ExtendedAppSettings(
            aiBackendPreset: 'llamacpp',
            aiFailoverEnabled: false,
          ),
        ),
        isFalse,
      );
      // A reserve that is not Ollama.
      expect(
        await inRoute(
          const ExtendedAppSettings(
            aiBackendPreset: 'llamacpp',
            aiFallbackBackend: 'ds4',
          ),
        ),
        isFalse,
      );
      // A «Personalizzato» on the port of Ollama is Ollama in the route even
      // though it has no reserve.
      expect(
        await inRoute(
          const ExtendedAppSettings(
            aiBackendPreset: 'custom',
            ollamaEndpoint: 'http://127.0.0.1:11434',
          ),
        ),
        isTrue,
      );
    });
  });

  group('ModelParamsSource', () {
    test('resolves every use as the resolver does, from the saved '
        'profiles', () {
      final source = app().read(modelParamsSourceProvider);

      for (final use in ModelUse.values) {
        final want = resolveModelParams(ModelProfiles.defaults, use);
        final got = source(use);
        expect(got.use, use);
        expect(got.maxTokens, want.maxTokens, reason: '$use');
        expect(got.temperature, want.temperature, reason: '$use');
        expect(got.thinking, want.thinking, reason: '$use');
        expect(got.timeLimit, want.timeLimit, reason: '$use');
      }
    });

    test('reads the profiles at the time of the call: a change moves the next '
        'call, and the source is the same object', () async {
      final c = app();
      final source = c.read(modelParamsSourceProvider);
      expect(source(ModelUse.agentStep).maxTokens, 16384);

      await save(
        c,
        ExtendedAppSettings(
          modelProfiles: profiles({
            'profiles': {
              'agent': {
                'thinking': 'off',
                'calls': {
                  'agentStep': {'answerTokens': 3000, 'temperature': 0.1},
                },
              },
            },
          }),
        ),
      );

      final next = source(ModelUse.agentStep);
      expect(next.maxTokens, 3000);
      expect(next.temperature, 0.1);
      expect(next.thinking, ThinkingMode.off);
      expect(c.read(modelParamsSourceProvider), same(source));
    });

    test('the Qwen budget of the agent: 8 192 of the 16 384 for reasoning '
        'with the defaults', () {
      final p = app().read(modelParamsSourceProvider)(ModelUse.agentStep);
      expect(p.reasoningBudget, 8192);
    });

    test('hands the engines\' tuning along, so the agent reads its input '
        'budget from it', () async {
      final c = app();
      await save(
        c,
        ExtendedAppSettings(
          modelProfiles: profiles({
            'engines': {
              'ollama': {'contextChars': 50000},
            },
          }),
        ),
      );

      final p = c.read(modelParamsSourceProvider)(ModelUse.agentStep);

      expect(p.tuningFor(_ollama).contextChars, 50000);
      expect(p.tuningFor(_llamacpp).contextChars, 120000);
    });

    test('tools(): the agent and the background profiles have them, the '
        'others none', () async {
      final c = app();
      // Both start with the map and the tool on (C6); the agent takes them
      // off and Sfondo keeps its own.
      final source = c.read(modelParamsSourceProvider);
      for (final id in [ModelProfileId.agent, ModelProfileId.background]) {
        final t = source.tools(id);
        expect((t.codeMapBrief, t.codeMapTool), (true, true), reason: id.name);
      }
      await save(
        c,
        ExtendedAppSettings(
          modelProfiles: profiles({
            'profiles': {
              'agent': {
                'tools': {'codeMapBrief': false},
              },
            },
          }),
        ),
      );

      final agent = source.tools(ModelProfileId.agent);
      expect((agent.codeMapBrief, agent.codeMapTool), (false, false));
      // Sfondo is its own profile: the agent's switches are not its.
      expect(source.tools(ModelProfileId.background).codeMapBrief, isTrue);
      // A profile with no tools block carries the defaults of a bare one.
      final chat = source.tools(ModelProfileId.chat);
      expect(chat.nativeToolCalls, isTrue);
      expect(chat.codeMapBrief, isFalse);
    });

    test('historyMessages: the Chat profile\'s, 10 as today', () async {
      final c = app();
      final source = c.read(modelParamsSourceProvider);
      expect(source.historyMessages(), 10);

      await save(
        c,
        ExtendedAppSettings(
          modelProfiles: profiles({
            'profiles': {
              'chat': {'historyMessages': 25},
            },
          }),
        ),
      );
      expect(source.historyMessages(), 25);
    });

    test('a fixed source answers from the profiles it was given, no '
        'container', () {
      final source = ModelParamsSource.fixed(
        profiles({
          'profiles': {
            'quick': {'timeLimitSec': 45},
          },
        }),
      );
      expect(source(ModelUse.architect).timeLimit, const Duration(seconds: 45));
      expect(ModelParamsSource.defaults(ModelUse.architect).maxTokens, 4096);
    });

    test('a call after the container is gone still resolves, from the last '
        'profiles it read', () async {
      final c = ProviderContainer();
      final source = c.read(modelParamsSourceProvider);
      await save(
        c,
        ExtendedAppSettings(
          modelProfiles: profiles({
            'profiles': {
              'chat': {
                'calls': {
                  'chatReply': {'answerTokens': 2000},
                },
              },
            },
          }),
        ),
      );
      expect(source(ModelUse.chatReply).maxTokens, 10192);

      c.dispose();

      expect(source(ModelUse.chatReply).maxTokens, 10192);
    });
  });

  group('backstopTokens, from the models Ollama was asked about', () {
    const qwen = OllamaInstalledModel(
      name: 'qwen3:32b',
      sizeBytes: 1,
      contextLength: 40960,
    );

    List<Override> inventory(List<OllamaInstalledModel>? models) => [
      ollamaInventoryProvider.overrideWith((ref) async => models),
    ];

    Future<void> ollama(ProviderContainer c) => save(
      c,
      const ExtendedAppSettings(
        aiBackendPreset: 'ollama',
        ollamaModelName: 'qwen3:32b',
      ),
    );

    test('the context of the Ollama model that answers, when the inventory '
        'has been read', () async {
      final c = app(overrides: inventory([qwen]));
      await ollama(c);
      c.listen(ollamaInventoryProvider, (_, _) {});
      await c.read(ollamaInventoryProvider.future);

      expect(
        c.read(modelParamsSourceProvider)(ModelUse.chatReply).backstopTokens,
        40960,
      );
    });

    test('the reserve counts when it is the Ollama one', () async {
      final c = app(overrides: inventory([qwen]));
      await save(
        c,
        const ExtendedAppSettings(
          aiBackendPreset: 'llamacpp',
          aiFallbackBackend: 'ollama',
          aiFallbackModel: 'qwen3:32b',
        ),
      );
      c.listen(ollamaInventoryProvider, (_, _) {});
      await c.read(ollamaInventoryProvider.future);

      expect(
        c.read(modelParamsSourceProvider)(ModelUse.chatReply).backstopTokens,
        40960,
      );
    });

    test('nothing is fetched for it: no inventory read yet is no backstop, '
        'and no request to Ollama', () async {
      var asked = 0;
      final c = app(
        overrides: [
          ollamaInventoryProvider.overrideWith((ref) async {
            asked++;
            return [qwen];
          }),
        ],
      );
      await ollama(c);

      final p = c.read(modelParamsSourceProvider)(ModelUse.chatReply);

      expect(p.backstopTokens, isNull);
      expect(asked, 0);
      expect(c.exists(ollamaInventoryProvider), isFalse);
    });

    test('no Ollama model in the way, or one the inventory does not know: '
        'none', () async {
      final c = app(overrides: inventory([qwen]));
      await save(c, const ExtendedAppSettings(aiBackendPreset: 'ds4'));
      c.listen(ollamaInventoryProvider, (_, _) {});
      await c.read(ollamaInventoryProvider.future);
      expect(
        c.read(modelParamsSourceProvider)(ModelUse.chatReply).backstopTokens,
        isNull,
      );

      await save(
        c,
        const ExtendedAppSettings(
          aiBackendPreset: 'ollama',
          ollamaModelName: 'another:7b',
        ),
      );
      expect(
        c.read(modelParamsSourceProvider)(ModelUse.chatReply).backstopTokens,
        isNull,
      );
    });
  });

  group('R8: no slider rebuilds a client', () {
    test(
      'the client watches the fields it reads and not modelProfiles',
      () async {
        final c = app();
        await ready(c);
        final before = c.read(llmClientProvider);
        final perAgent = c.read(llmClientForAgentProvider('coder'));

        await save(
          c,
          ExtendedAppSettings(
            modelProfiles: profiles({
              'profiles': {
                'agent': {
                  'calls': {
                    'agentStep': {'answerTokens': 999},
                  },
                },
              },
            }),
          ),
        );

        expect(c.read(llmClientProvider), same(before));
        expect(c.read(llmClientForAgentProvider('coder')), same(perAgent));
      },
    );
  });
}

const _ollama = LocalAiBackend.ollama;
const _llamacpp = LocalAiBackend.llamacpp;
