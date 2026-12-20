import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  ProviderContainer makeContainer() {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    return container;
  }

  group('aiFailoverEnabled setting', () {
    test('defaults to true (today\'s behavior preserved)', () {
      expect(const ExtendedAppSettings().aiFailoverEnabled, isTrue);
    });

    test('round-trips through json', () {
      final off = const ExtendedAppSettings().copyWith(
        aiFailoverEnabled: false,
      );
      expect(
        ExtendedAppSettings.fromJson(off.toJson()).aiFailoverEnabled,
        isFalse,
      );
      // Absent key (pre-existing stored settings) → default true.
      expect(ExtendedAppSettings.fromJson(const {}).aiFailoverEnabled, isTrue);
    });
  });

  group('llmClientProvider failover gating', () {
    test('toggle ON (default): ds4 preset keeps its ollama fallback', () async {
      final container = makeContainer();
      await container
          .read(extendedSettingsProvider.notifier)
          .setSettings(const ExtendedAppSettings(aiBackendPreset: 'ds4'));

      final service = container.read(llmClientProvider);

      expect(service.baseUrl, LocalAiPresets.ds4BaseUrl);
      expect(service.fallbackBaseUrl, LocalAiPresets.ollamaBaseUrl);
    });

    test('toggle OFF: the client is built with no fallback at all', () async {
      final container = makeContainer();
      await container
          .read(extendedSettingsProvider.notifier)
          .setSettings(
            const ExtendedAppSettings(
              aiBackendPreset: 'ds4',
              aiFailoverEnabled: false,
            ),
          );

      final service = container.read(llmClientProvider);

      expect(service.baseUrl, LocalAiPresets.ds4BaseUrl);
      expect(service.fallbackBaseUrl, isNull);
      expect(service.fallbackModel, isNull);
    });
  });

  group('llmClientForAgentProvider', () {
    test(
      'no assignment: the persona client matches the app-wide one',
      () async {
        final container = makeContainer();
        await container
            .read(extendedSettingsProvider.notifier)
            .setSettings(
              const ExtendedAppSettings(
                aiBackendPreset: 'ollama',
                ollamaModelName: 'mistral-24b',
              ),
            );

        final global = container.read(llmClientProvider);
        final persona = container.read(llmClientForAgentProvider('core'));

        expect(persona.baseUrl, global.baseUrl);
        expect(persona.model, global.model);
        expect(persona.fallbackBaseUrl, global.fallbackBaseUrl);
      },
    );

    test('an assignment sends that persona to its own backend', () async {
      final container = makeContainer();
      await container
          .read(extendedSettingsProvider.notifier)
          .setSettings(
            const ExtendedAppSettings(
              aiBackendPreset: 'ollama',
              ollamaModelName: 'mistral-24b',
              agentModelOverrides: {
                'coordinator': AgentModelOverride(
                  backendId: 'ds4',
                  model: 'glm-5.2',
                ),
              },
            ),
          );

      final planner = container.read(llmClientForAgentProvider('coordinator'));
      final worker = container.read(llmClientForAgentProvider('terminal'));

      // The planner goes to DS4 while the worker stays on Ollama — the
      // whole point of the feature. DS4 runs one model, the one chosen in
      // its card's menu: the 'glm-5.2' saved with the assignment was only
      // a label, DS4 echoes `model` and answers with what it holds
      // (review, 2026-11-20).
      expect(planner.baseUrl, LocalAiPresets.ds4BaseUrl);
      expect(planner.model, 'deepseek-v4-flash');
      expect(worker.baseUrl, LocalAiPresets.ollamaBaseUrl);
      expect(worker.model, 'mistral-24b');
    });

    test(
      'failover OFF also strips the fallback from an assigned persona',
      () async {
        final container = makeContainer();
        await container
            .read(extendedSettingsProvider.notifier)
            .setSettings(
              const ExtendedAppSettings(
                aiBackendPreset: 'ollama',
                ollamaModelName: 'mistral-24b',
                aiFailoverEnabled: false,
                agentModelOverrides: {
                  'coordinator': AgentModelOverride(backendId: 'ds4'),
                },
              ),
            );

        final planner = container.read(
          llmClientForAgentProvider('coordinator'),
        );

        expect(planner.baseUrl, LocalAiPresets.ds4BaseUrl);
        expect(planner.fallbackBaseUrl, isNull);
      },
    );

    test('an unusable assignment falls back to the app-wide client', () async {
      final container = makeContainer();
      await container
          .read(extendedSettingsProvider.notifier)
          .setSettings(
            const ExtendedAppSettings(
              aiBackendPreset: 'ollama',
              ollamaModelName: 'mistral-24b',
              // 'custom' with no endpoint configured: nowhere to connect.
              agentModelOverrides: {
                'core': AgentModelOverride(backendId: 'custom', model: 'x'),
              },
            ),
          );

      final persona = container.read(llmClientForAgentProvider('core'));

      expect(persona.baseUrl, LocalAiPresets.ollamaBaseUrl);
      expect(persona.model, 'mistral-24b');
    });
  });

  group('activeBackendUrlProvider', () {
    test('starts null (no request served yet)', () {
      final container = makeContainer();
      expect(container.read(activeBackendUrlProvider), isNull);
    });

    test('the client\'s onServed wiring updates it', () async {
      final container = makeContainer();
      final service = container.read(llmClientProvider);

      service.onServed!.call('http://127.0.0.1:8000');

      expect(container.read(activeBackendUrlProvider), 'http://127.0.0.1:8000');
    });

    // Una persona col suo modello che risponde dal suo motore non è un
    // passaggio alla riserva: prima il HUD e la testata della chat dicevano
    // «Motore di riserva attivo: sto rispondendo da Ollama» con DS4 su.
    group('solo chi segue il motore globale dice chi ha risposto', () {
      Future<ProviderContainer> withCoordinatorOnOllama() async {
        final container = makeContainer();
        await container
            .read(extendedSettingsProvider.notifier)
            .setSettings(
              const ExtendedAppSettings(
                aiBackendPreset: 'ds4',
                ollamaModelName: 'qwen3:32b',
                agentModelOverrides: {
                  'coordinator': AgentModelOverride(
                    backendId: 'ollama',
                    model: 'mistral-24b',
                  ),
                },
              ),
            );
        return container;
      }

      test('una persona col suo motore non lo dice', () async {
        final container = await withCoordinatorOnOllama();

        expect(
          container.read(llmClientForAgentProvider('coordinator')).onServed,
          isNull,
        );
      });

      test('una persona senza assegnazione lo dice: il suo passaggio a '
          'Ollama è un passaggio vero', () async {
        final container = await withCoordinatorOnOllama();

        container.read(llmClientForAgentProvider('terminal')).onServed!(
          LocalAiPresets.ollamaBaseUrl,
        );

        expect(
          container.read(activeBackendUrlProvider),
          LocalAiPresets.ollamaBaseUrl,
        );
      });

      test('il client dell\'app lo dice', () async {
        final container = await withCoordinatorOnOllama();

        container.read(llmClientForAgentProvider(null)).onServed!(
          LocalAiPresets.ollamaBaseUrl,
        );

        expect(
          container.read(activeBackendUrlProvider),
          LocalAiPresets.ollamaBaseUrl,
        );
      });

      // Un'assegnazione sullo stesso motore del globale, o una che non si
      // può usare e ricade sul globale, parte dal motore globale: se
      // risponde la riserva, il passaggio è vero. Contava solo l'esserci
      // di un'assegnazione, e quei passaggi sparivano dal HUD.
      test('una persona che parte dal motore globale lo dice', () async {
        final container = makeContainer();
        await container
            .read(extendedSettingsProvider.notifier)
            .setSettings(
              const ExtendedAppSettings(
                aiBackendPreset: 'ds4',
                ollamaModelName: 'qwen3:32b',
                agentModelOverrides: {
                  'coordinator': AgentModelOverride(
                    backendId: 'ds4',
                    model: 'glm-5.2',
                  ),
                  // 'custom' senza indirizzo: ricade sul motore globale.
                  'core': AgentModelOverride(backendId: 'custom', model: 'x'),
                },
              ),
            );

        for (final agent in ['coordinator', 'core']) {
          container.read(activeBackendUrlProvider.notifier).state = null;
          final onServed = container
              .read(llmClientForAgentProvider(agent))
              .onServed;
          expect(onServed, isNotNull, reason: agent);
          onServed!(LocalAiPresets.ollamaBaseUrl);
          expect(
            container.read(activeBackendUrlProvider),
            LocalAiPresets.ollamaBaseUrl,
            reason: agent,
          );
        }
      });
    });
  });

  group('backendStatusProvider', () {
    test('failover disabled: fallback status is null even though the ds4 '
        'preset configures one', () async {
      final container = makeContainer();
      await container
          .read(extendedSettingsProvider.notifier)
          .setSettings(
            const ExtendedAppSettings(
              aiBackendPreset: 'ds4',
              aiFailoverEnabled: false,
            ),
          );

      final status = await container.read(backendStatusProvider.future);

      expect(status.fallback, isNull);
    });

    test(
      'failover enabled: the configured fallback IS probed (non-null)',
      () async {
        final container = makeContainer();
        await container
            .read(extendedSettingsProvider.notifier)
            .setSettings(const ExtendedAppSettings(aiBackendPreset: 'ds4'));

        final status = await container.read(backendStatusProvider.future);

        // Environment-independent: we assert the fallback was probed (either
        // outcome), not that a real server is listening on the test machine.
        expect(status.fallback, isNotNull);
      },
    );

    test('custom preset has no fallback to probe', () async {
      final container = makeContainer();
      await container
          .read(extendedSettingsProvider.notifier)
          .setSettings(
            const ExtendedAppSettings(
              aiBackendPreset: 'custom',
              ollamaEndpoint: 'http://127.0.0.1:1',
              customModelName: 'm',
            ),
          );

      final status = await container.read(backendStatusProvider.future);

      expect(status.fallback, isNull);
    });
  });

  group('the client is rebuilt only by the fields it reads', () {
    // Ogni ricostruzione del client ricostruisce runner e chat: un compito
    // agente in corso veniva staccato da un'impostazione qualunque.
    const base = ExtendedAppSettings(
      aiBackendPreset: 'ds4',
      agentModelOverrides: {
        'coordinator': AgentModelOverride(backendId: 'ollama', model: 'm'),
      },
    );

    Future<ProviderContainer> seeded() async {
      final container = makeContainer();
      await container.read(extendedSettingsProvider.notifier).setSettings(base);
      return container;
    }

    Future<bool> rebuiltBy(
      ExtendedAppSettings Function(ExtendedAppSettings) change, {
      String? agentId,
    }) async {
      final container = await seeded();
      final before = container.read(llmClientForAgentProvider(agentId));
      await container
          .read(extendedSettingsProvider.notifier)
          .setSettings(change(container.read(extendedSettingsProvider)));
      return !identical(
        container.read(llmClientForAgentProvider(agentId)),
        before,
      );
    }

    test('a setting the client does not read keeps the same client', () async {
      expect(
        await rebuiltBy((s) => s.copyWith(voiceRepliesEnabled: true)),
        isFalse,
      );
      expect(
        await rebuiltBy((s) => s.copyWith(projectRoots: const ['/x'])),
        isFalse,
      );
      expect(
        await rebuiltBy(
          (s) => s.copyWith(
            agentModelOverrides: {
              ...s.agentModelOverrides,
              'designer': const AgentModelOverride(backendId: 'ds4'),
            },
          ),
        ),
        isFalse,
        reason: 'another persona\'s model is not the app-wide client\'s',
      );
    });

    test('DS4\'s model rebuilds only the clients DS4 answers for', () async {
      final container = makeContainer();
      final settings = container.read(extendedSettingsProvider.notifier);
      // Qwen with Ollama as its reserve: DS4 is neither.
      await settings.setSettings(
        const ExtendedAppSettings(aiBackendPreset: 'llamacpp'),
      );
      final qwen = container.read(llmClientProvider);
      await settings.setSettings(
        container
            .read(extendedSettingsProvider)
            .copyWith(ds4Model: 'GLM-5.3-Flash-Q2.gguf'),
      );
      expect(identical(container.read(llmClientProvider), qwen), isTrue);
    });

    test('every field the client reads rebuilds it', () async {
      expect(
        await rebuiltBy((s) => s.copyWith(aiBackendPreset: 'ollama')),
        isTrue,
      );
      expect(
        await rebuiltBy((s) => s.copyWith(ollamaEndpoint: 'http://h:1')),
        isTrue,
      );
      expect(
        await rebuiltBy((s) => s.copyWith(ollamaModelName: 'other')),
        isTrue,
      );
      expect(
        await rebuiltBy((s) => s.copyWith(customModelName: 'gpt-oss:20b')),
        isTrue,
      );
      expect(
        await rebuiltBy((s) => s.copyWith(aiFailoverEnabled: false)),
        isTrue,
      );
      // DS4's model, picked in its card's menu: the pick changes only
      // `ds4Model`, and the client kept asking for the old id (review,
      // 2026-11-20).
      expect(
        await rebuiltBy((s) => s.copyWith(ds4Model: 'GLM-5.3-Flash-Q2.gguf')),
        isTrue,
      );
      expect(
        await rebuiltBy(
          (s) => s.copyWith(
            agentModelOverrides: {
              'coordinator': const AgentModelOverride(
                backendId: 'ollama',
                model: 'n',
              ),
            },
          ),
          agentId: 'coordinator',
        ),
        isTrue,
      );
    });
  });
}
