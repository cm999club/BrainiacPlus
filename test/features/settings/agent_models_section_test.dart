import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/services/engine_family.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/agent_models_section.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:brainiac_plus/core/widgets/model_logo.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/find_tooltip.dart';
import '../../support/find_model_logo.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<ProviderContainer> pump(
    WidgetTester tester,
    ExtendedAppSettings settings, {
    List<String> installed = const [],
  }) async {
    final container = ProviderContainer(
      overrides: [
        // The engine's 15 s poll: no socket and no timer left behind.
        backendStatusProvider.overrideWith(
          (ref) async => (primary: false, fallback: null),
        ),
        ollamaAvailableModelsProvider.overrideWith(
          (ref, url) async => [
            for (final name in installed)
              OllamaModel(name: name, modifiedAt: DateTime(2026, 10, 1)),
          ],
        ),
      ],
    );
    addTearDown(container.dispose);
    await container
        .read(extendedSettingsProvider.notifier)
        .setSettings(settings);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: AgentModelsSection()),
          ),
        ),
      ),
    );
    await tester.pump();
    return container;
  }

  testWidgets('every persona renders, unassigned ones read "Globale"', (
    tester,
  ) async {
    await pump(
      tester,
      const ExtendedAppSettings(
        aiBackendPreset: 'ollama',
        ollamaModelName: 'mistral-24b',
      ),
    );

    // Nomi e descrizioni in italiano: prima la card più grande della
    // scheda mostrava dodici nomi e dodici descrizioni in inglese.
    expect(find.text('Coordinator Agent'), findsNothing);
    expect(find.text('Coordinatore'), findsOneWidget);
    expect(find.text('Terminale'), findsOneWidget);
    expect(
      find.text('Il codice del terminale e dell\'esecuzione dei comandi.'),
      findsOneWidget,
    );
    expect(findTooltip('Modello per Coordinatore'), findsOneWidget);
    // Nothing assigned yet, so every row shows the global chip.
    expect(find.text('Globale'), findsWidgets);
  });

  // DS4 runs one model, the one chosen in its card's menu: an agent on it
  // shows that one, not a model saved with the assignment before a pick
  // (review, 2026-11-20).
  testWidgets('an assigned persona shows its own backend and the model it '
      'gets there', (tester) async {
    await pump(
      tester,
      const ExtendedAppSettings(
        aiBackendPreset: 'ollama',
        ollamaModelName: 'mistral-24b',
        ds4Model: 'GLM-5.3-Flash-Q2.gguf',
        agentModelOverrides: {
          'coordinator': AgentModelOverride(backendId: 'ds4', model: 'glm-5.2'),
        },
      ),
    );

    expect(find.text('DwarfStar (DS4) · glm-5.3-flash'), findsOneWidget);
    expect(find.text('DwarfStar (DS4) · glm-5.2'), findsNothing);
  });

  group('«Globale» dice quale modello intende', () {
    testWidgets('una riga sopra gli agenti nomina il modello globale: prima '
        'si leggeva solo dentro il menu', (tester) async {
      await pump(
        tester,
        const ExtendedAppSettings(
          aiBackendPreset: 'ollama',
          ollamaModelName: 'qwen3:32b',
        ),
        installed: ['qwen3:32b'],
      );

      expect(find.textContaining('Globale = '), findsOneWidget);
      expect(find.text('Globale = Ollama · qwen3:32b'), findsOneWidget);
      expect(find.textContaining('modello globale non è'), findsNothing);
    });

    testWidgets('con un server personalizzato la riga non parla inglese: '
        'diceva «Globale = Custom · …»', (tester) async {
      await pump(
        tester,
        const ExtendedAppSettings(
          aiBackendPreset: 'custom',
          ollamaEndpoint: 'http://127.0.0.1:9000',
          customModelName: 'mio-modello',
        ),
      );

      expect(
        find.text('Globale = Personalizzato · mio-modello'),
        findsOneWidget,
      );
      expect(find.textContaining('Custom'), findsNothing);
    });

    testWidgets('il modello globale che Ollama non ha: gli agenti che lo '
        'ereditano falliscono, e la sezione lo dice', (tester) async {
      await pump(
        tester,
        const ExtendedAppSettings(
          aiBackendPreset: 'ollama',
          ollamaModelName: 'mistral-24b',
        ),
        installed: ['qwen3:32b'],
      );

      // La sezione sta nella scheda Agente, lontano dalla card del motore e
      // da «Modelli di Ollama»: dice dove si sceglie e dove si scarica.
      expect(
        find.text(
          'Il modello globale non è installato in Ollama: gli agenti senza '
          'un modello proprio falliscono. Sceglilo in Impostazioni → Motore '
          '→ card del motore, o scaricalo in Impostazioni → Motore → Modelli '
          'di Ollama.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('con DS4 globale l\'elenco di Ollama non c\'entra', (
      tester,
    ) async {
      await pump(
        tester,
        const ExtendedAppSettings(
          aiBackendPreset: 'ds4',
          ollamaModelName: 'mistral-24b',
        ),
        installed: ['qwen3:32b'],
      );

      expect(find.textContaining('modello globale non è'), findsNothing);
    });

    // Qwen: DS4 always has a model now, the one chosen in its card
    // (2026-11-20).
    testWidgets('un agente su un motore senza modello scelto dice «modello '
        'del server», non l\'inglese «default»', (tester) async {
      await pump(
        tester,
        const ExtendedAppSettings(
          aiBackendPreset: 'ollama',
          ollamaModelName: 'mistral-24b',
          agentModelOverrides: {
            'coordinator': AgentModelOverride(backendId: 'llamacpp'),
          },
        ),
      );

      expect(find.textContaining('modello del server'), findsOneWidget);
      expect(find.text('default'), findsNothing);
      expect(find.textContaining('· default'), findsNothing);
      // No model saved is the engine's own: Qwen keeps Qwen's logo.
      final chip = find
          .ancestor(
            of: find.textContaining('modello del server'),
            matching: find.byType(Row),
          )
          .first;
      expect(
        find.descendant(
          of: chip,
          matching: findModelLogo(ModelMaker.qwen, size: 16),
        ),
        findsOneWidget,
      );
    });
  });

  testWidgets('one ollama model pinned: no weight-thrashing warning', (
    tester,
  ) async {
    await pump(
      tester,
      const ExtendedAppSettings(
        aiBackendPreset: 'ollama',
        ollamaModelName: 'mistral-24b',
      ),
    );
    expect(find.textContaining('uno alla volta'), findsNothing);
  });

  testWidgets('two ollama models pinned: the daemon will swap weights, and '
      'the warning says so', (tester) async {
    await pump(
      tester,
      const ExtendedAppSettings(
        aiBackendPreset: 'ollama',
        ollamaModelName: 'mistral-24b',
        agentModelOverrides: {
          'terminal': AgentModelOverride(
            backendId: 'ollama',
            model: 'tinyllama:latest',
          ),
        },
      ),
    );
    // «Il daemon ne tiene uno alla volta»: gergo inglese in una riga
    // italiana. Chi lo tiene in memoria è Ollama, e lo si dice.
    expect(
      find.textContaining('Ollama ne tiene in memoria uno alla volta'),
      findsOneWidget,
    );
    expect(find.textContaining('daemon'), findsNothing);
  });

  testWidgets('picking "Globale" removes the assignment rather than pinning '
      'the current preset', (tester) async {
    final container = await pump(
      tester,
      const ExtendedAppSettings(
        aiBackendPreset: 'ollama',
        ollamaModelName: 'mistral-24b',
        agentModelOverrides: {
          'coordinator': AgentModelOverride(backendId: 'ds4'),
        },
      ),
    );

    // DS4's row names the model DS4 runs (2026-11-20).
    await tester.tap(find.text('DwarfStar (DS4) · deepseek-v4-flash'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Globale —').last);
    await tester.pumpAndSettle();

    // Removed, not rewritten as an explicit "same as global" entry: the
    // global preset can change later and this persona must follow it.
    expect(
      container.read(extendedSettingsProvider).agentModelOverrides,
      isEmpty,
    );
  });

  test(
    'assignableModels offre di ogni backend solo ciò che serve davvero: '
    'DS4 e Qwen il loro unico modello, Ollama niente se non elenca niente',
    () {
      final choices = assignableModels(const []);

      final ds4 = choices.where((c) => c.backendId == 'ds4').toList();
      final qwen = choices.where((c) => c.backendId == 'llamacpp').toList();
      expect(ds4.map((c) => c.model), [LocalAiPresets.ds4Model]);
      expect(qwen.map((c) => c.model), [LocalAiPresets.llamacppModel]);
      expect(choices.where((c) => c.backendId == 'ollama'), isEmpty);
    },
  );

  test('assignableModels offre per Ollama i modelli installati', () {
    final ollama = assignableModels(const [
      'qwen3:32b',
    ]).where((c) => c.backendId == 'ollama').toList();

    expect(ollama.map((c) => c.model), ['qwen3:32b']);
  });

  String menuLabel(LocalAiBackend backend, String model) =>
      '${EngineFamily.of(backend).label} · $model';

  testWidgets('il menu offre i modelli installati in Ollama, non il '
      'catalogo: prima qwen3:32b non si poteva assegnare e glm-5.2, che '
      'ds4-server non carica, sì', (tester) async {
    await pump(
      tester,
      const ExtendedAppSettings(
        aiBackendPreset: 'ollama',
        ollamaModelName: 'qwen3:32b',
      ),
      installed: ['qwen3:32b'],
    );

    await tester.tap(find.text('Globale').first);
    await tester.pumpAndSettle();

    expect(
      find.text(menuLabel(LocalAiBackend.ollama, 'qwen3:32b')),
      findsOneWidget,
    );
    expect(
      find.text(menuLabel(LocalAiBackend.ds4, LocalAiPresets.ds4Model)),
      findsOneWidget,
    );
    expect(
      find.text(
        menuLabel(LocalAiBackend.llamacpp, LocalAiPresets.llamacppModel),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('llama3.1:405b'), findsNothing);
    expect(find.textContaining('mistral:large'), findsNothing);
    expect(find.textContaining('glm-5.2'), findsNothing);
  });

  testWidgets('un agente assegnato a un modello che Ollama non ha resta '
      'assegnato, ma lo dice', (tester) async {
    await pump(
      tester,
      const ExtendedAppSettings(
        aiBackendPreset: 'ollama',
        ollamaModelName: 'qwen3:32b',
        agentModelOverrides: {
          'coordinator': AgentModelOverride(
            backendId: 'ollama',
            model: 'llama3.1:70b',
          ),
        },
      ),
      installed: ['qwen3:32b'],
    );

    expect(
      findTooltip(
        "Questo modello non è installato in Ollama: l'agente fallirà",
      ),
      findsOneWidget,
    );

    // Il coordinatore è l'ultima riga: fuori dai 600 px della finestra.
    final chip = find.text(menuLabel(LocalAiBackend.ollama, 'llama3.1:70b'));
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();
    await tester.tap(chip);
    await tester.pumpAndSettle();

    expect(find.textContaining('non installato'), findsOneWidget);
  });

  testWidgets('con Ollama che non risponde non si dichiara mancante niente', (
    tester,
  ) async {
    await pump(
      tester,
      const ExtendedAppSettings(
        aiBackendPreset: 'ollama',
        ollamaModelName: 'qwen3:32b',
        agentModelOverrides: {
          'coordinator': AgentModelOverride(
            backendId: 'ollama',
            model: 'llama3.1:70b',
          ),
        },
      ),
    );

    expect(
      findTooltip(
        "Questo modello non è installato in Ollama: l'agente fallirà",
      ),
      findsNothing,
    );
  });

  group('i loghi dei modelli', () {
    testWidgets('an assigned persona shows the logo of its model; «Globale» '
        'none', (tester) async {
      await pump(
        tester,
        const ExtendedAppSettings(
          aiBackendPreset: 'ollama',
          ollamaModelName: 'mistral-24b',
          // DS4 runs the model chosen in its card (2026-11-20).
          ds4Model: 'GLM-5.3-Flash-Q2.gguf',
          agentModelOverrides: {
            'coordinator': AgentModelOverride(
              backendId: 'ds4',
              model: 'glm-5.2',
            ),
          },
        ),
      );
      final chip = find
          .ancestor(
            of: find.text('DwarfStar (DS4) · glm-5.3-flash'),
            matching: find.byType(Row),
          )
          .first;
      expect(
        find.descendant(
          of: chip,
          matching: findModelLogo(ModelMaker.zai, size: 16),
        ),
        findsOneWidget,
      );
      expect(find.byType(ModelLogo), findsOneWidget);
    });

    testWidgets('the menu shows each choice with the logo of its model', (
      tester,
    ) async {
      await pump(
        tester,
        const ExtendedAppSettings(
          aiBackendPreset: 'ollama',
          ollamaModelName: 'mistral-24b',
        ),
        installed: const ['qwen3:32b', 'gemma3:12b'],
      );
      await tester.tap(find.text('Globale').first);
      await tester.pumpAndSettle();
      // qwen3:32b on Ollama and Qwen's own model.
      expect(findModelLogo(ModelMaker.qwen, size: 16), findsNWidgets(2));
      expect(findModelLogo(ModelMaker.google, size: 16), findsOneWidget);
      expect(findModelLogo(ModelMaker.deepseek, size: 16), findsOneWidget);
    });
  });

  test('the DS4 choice offered to the agents is the model chosen in DS4\'s '
      'engine card', () {
    final ds4 = assignableModels(
      const [],
      ds4ModelId: 'glm-5.3-flash',
    ).firstWhere((c) => c.backendId == LocalAiBackend.ds4.name);
    expect(ds4.model, 'glm-5.3-flash');
    expect(
      assignableModels(
        const [],
      ).firstWhere((c) => c.backendId == LocalAiBackend.ds4.name).model,
      LocalAiPresets.ds4Model,
    );
  });
}
