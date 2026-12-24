import 'package:brainiac_plus/core/model_catalog/figures.dart' show gib;
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:brainiac_plus/core/services/model_suggestions_service.dart';
import 'package:brainiac_plus/core/services/ollama_admin.dart';
import 'package:brainiac_plus/core/services/ollama_pull.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/widgets/model_logo.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/ollama_inventory_provider.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_rating_colors.dart'
    show ratingBadgeColors;
import 'package:brainiac_plus/features/settings/widgets/ai/ollama_model_shop.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_text.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../support/find_model_logo.dart';
import '../../../../support/find_tooltip.dart';
import '../../images_fakes.dart';
import 'engine_test_harness.dart';

// «Modelli di Ollama» finds and downloads models: the recommended ones with
// their «Scarica», the catalog with the picked model's card, and a name
// typed by hand. They were in «Modelli» and in «Installazione di Ollama»;
// their cases came here with them.

/// A catalog entry, as the tab's tests wrote it (`_catalogEntry`).
OllamaModelInfo _entry(
  String name, {
  Set<LocalAiBackend>? backends,
  double? sizeGB = 4.0,
  int? vramRequiredMB = 4096,
}) => OllamaModelInfo(
  name: name,
  displayName: name,
  description: 'test entry',
  sizeGB: sizeGB,
  vramRequiredMB: vramRequiredMB,
  tags: const ['test'],
  rating: ModelRecommendationRating.good,
  reason: 'fits',
  backends: backends,
);

const _ollamaUp = EngineLive(up: {LocalAiBackend.ollama: true});

/// The row of a recommended model.
Finder _row(String name) =>
    find.byKey(ValueKey('ollama-shop.recommended.$name'));

/// What is inside the row of [name].
Finder _inRow(String name, Finder f) =>
    find.descendant(of: _row(name), matching: f);

// With no engine chosen the engine in use is Ollama: a recommended row then
// says «Scarica e usa» (review UX-3).

/// The pull that ends at once with [outcome].
FakeOllamaPullClient _pulls([PullOutcome? outcome = const PullDone()]) =>
    FakeOllamaPullClient(answer: outcome);

/// Opens the catalog and picks [name] in it.
Future<void> _pick(WidgetTester t, String name) async {
  await t.tap(find.byKey(const ValueKey('ollama-shop.catalog')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(ValueKey('ollama-shop.catalog.$name')).last);
  await t.pumpAndSettle();
}

/// The shop alone again, in the same container: [shown] false closes it.
Future<void> _mount(
  WidgetTester t,
  ProviderContainer c, {
  bool shown = true,
}) async {
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: shown ? const OllamaModelShop() : const SizedBox(),
          ),
        ),
      ),
    ),
  );
  await t.pump();
  await t.pump();
}

void main() {
  group('OllamaModelShop', () {
    testWidgets('a recommended model not on disk: its size with the comma, '
        'and «Scarica» on its row downloads that one', (t) async {
      final pulls = _pulls();
      await pumpEnginePart(
        t,
        const OllamaModelShop(),
        live: _ollamaUp,
        recommended: [_entry('qwen3:8b', sizeGB: 5.5)],
        pullClient: pulls,
      );
      expect(
        _inRow('qwen3:8b', find.text('Non ancora scaricato · 5,5 GB')),
        findsOneWidget,
      );
      await t.tap(_inRow('qwen3:8b', find.text('Scarica e usa')));
      await t.pumpAndSettle();
      expect(pulls.calls, ['qwen3:8b']);
    });

    testWidgets('it shows with no model installed and with Ollama down; '
        'down, «Scarica» waits and says why', (t) async {
      await pumpEnginePart(
        t,
        const OllamaModelShop(),
        ollamaModels: null,
        recommended: [_entry('qwen3:32b', sizeGB: 20)],
      );
      expect(_row('qwen3:32b'), findsOneWidget);
      expect(
        t
            .widget<SettingsAction>(
              _inRow('qwen3:32b', find.byType(SettingsAction)),
            )
            .onPressed,
        isNull,
      );
      expect(findTooltip('Ollama non risponde'), findsOneWidget);
    });

    testWidgets('an installed model is «Installato», with no button, and not '
        'in the catalog', (t) async {
      await pumpEnginePart(
        t,
        const OllamaModelShop(),
        live: _ollamaUp,
        ollamaModels: const [
          OllamaInstalledModel(name: 'qwen3:32b', sizeBytes: 20 << 30),
        ],
        recommended: [_entry('qwen3:32b', sizeGB: 20)],
        allRated: [
          _entry('qwen3:32b', sizeGB: 20),
          _entry('qwen3:14b', sizeGB: 12),
        ],
      );
      expect(_inRow('qwen3:32b', find.text('Installato')), findsOneWidget);
      expect(_inRow('qwen3:32b', find.byType(SettingsAction)), findsNothing);
      await t.tap(find.byKey(const ValueKey('ollama-shop.catalog')));
      await t.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('ollama-shop.catalog.qwen3:32b')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('ollama-shop.catalog.qwen3:14b')),
        findsWidgets,
      );
    });

    testWidgets('a catalog pick downloads the row\'s name and leaves the chat '
        'model alone', (t) async {
      final pulls = _pulls();
      final c = await pumpEnginePart(
        t,
        const OllamaModelShop(),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'ollama',
          ollamaModelName: 'mistral',
        ),
        live: _ollamaUp,
        allRated: [_entry('qwen3:14b', sizeGB: 12)],
        pullClient: pulls,
      );
      await _pick(t, 'qwen3:14b');
      expect(find.text('Scarica qwen3:14b · 12 GB'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('ollama-shop.download')));
      await t.pumpAndSettle();
      expect(pulls.calls, ['qwen3:14b']);
      expect(c.read(extendedSettingsProvider).ollamaModelName, 'mistral');
    });

    testWidgets('«Altro modello, per nome»: Enter downloads it', (t) async {
      final pulls = _pulls();
      await pumpEnginePart(
        t,
        const OllamaModelShop(),
        live: _ollamaUp,
        pullClient: pulls,
      );
      await t.enterText(
        find.byKey(const ValueKey('ollama-shop.free')),
        'gemma3:27b',
      );
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(pulls.calls, ['gemma3:27b']);
    });

    testWidgets('«Altro modello, per nome»: its «Scarica» trims the name; an '
        'empty name does nothing', (t) async {
      final pulls = _pulls();
      final c = await pumpEnginePart(
        t,
        const OllamaModelShop(),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'ollama',
          ollamaModelName: 'mistral',
        ),
        live: _ollamaUp,
        pullClient: pulls,
      );
      final free = find.byKey(const ValueKey('ollama-shop.free.download'));
      expect(t.widget<SettingsAction>(free).onPressed, isNull);
      await t.enterText(find.byKey(const ValueKey('ollama-shop.free')), '   ');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      expect(pulls.calls, isEmpty);

      await t.enterText(
        find.byKey(const ValueKey('ollama-shop.free')),
        '  gemma3:27b  ',
      );
      await t.pump();
      await t.tap(free);
      await t.pumpAndSettle();
      expect(pulls.calls, ['gemma3:27b']);
      // A name typed by hand never becomes the chat model by itself.
      expect(c.read(extendedSettingsProvider).ollamaModelName, 'mistral');
    });

    testWidgets('during a pull its row spins and nothing else starts', (
      t,
    ) async {
      final pulls = _pulls(null);
      await pumpEnginePart(
        t,
        const OllamaModelShop(),
        live: _ollamaUp,
        recommended: [
          _entry('qwen3:8b', sizeGB: 5.5),
          _entry('gemma3:12b', sizeGB: 8),
        ],
        allRated: [_entry('qwen3:14b', sizeGB: 12)],
        pullClient: pulls,
      );
      await t.tap(_inRow('qwen3:8b', find.text('Scarica e usa')));
      await t.pump();
      expect(_inRow('qwen3:8b', find.text('Scaricamento…')), findsOneWidget);
      expect(
        t
            .widget<SettingsAction>(
              _inRow('gemma3:12b', find.byType(SettingsAction)),
            )
            .onPressed,
        isNull,
      );
      expect(
        t
            .widget<SettingsAction>(
              find.byKey(const ValueKey('ollama-shop.free.download')),
            )
            .onPressed,
        isNull,
      );
      pulls.pulls.single.finish(const PullCancelled());
      await t.pump();
    });

    testWidgets('a failed pull says so on its row and why under the shop, not '
        'under the installation', (t) async {
      await pumpEnginePart(
        t,
        const OllamaModelShop(),
        live: _ollamaUp,
        recommended: [_entry('qwen3:8b', sizeGB: 5.5)],
        pullClient: FakeOllamaPullClient(
          answer: const PullFailed(
            'Ollama: pull model manifest: file does not exist',
          ),
        ),
      );
      expect(find.textContaining('Scaricamento non riuscito'), findsNothing);
      await t.tap(_inRow('qwen3:8b', find.text('Scarica e usa')));
      await t.pumpAndSettle();
      expect(
        _inRow(
          'qwen3:8b',
          find.text('Scaricamento non riuscito: il motivo è qui sotto.'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(OllamaModelShop),
          matching: find.textContaining(
            'Scaricamento di qwen3:8b non riuscito',
          ),
        ),
        findsOneWidget,
      );
      // Red that reads, at 11 px on the row.
      final why = t.widget<Text>(
        find.text('Scaricamento non riuscito: il motivo è qui sotto.'),
      );
      expect(why.style?.color, SettingsText.errorColor);
      expect(why.style?.fontSize, 11);
    });

    // From ai_services_tab_test.dart: 'ollama active: DS4-only entries are
    // excluded from "Recommended"'.
    testWidgets('the shop offers only what Ollama runs, in the recommended '
        'and in the catalog', (t) async {
      await pumpEnginePart(
        t,
        const OllamaModelShop(),
        live: _ollamaUp,
        recommended: [
          _entry('ds4-only-model', backends: {LocalAiBackend.ds4}),
          _entry('universal-model'),
        ],
        allRated: [
          _entry('qwen-only-model', backends: {LocalAiBackend.llamacpp}),
          _entry('catalog-model'),
        ],
      );
      expect(find.textContaining('ds4-only-model'), findsNothing);
      expect(_row('universal-model'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('ollama-shop.catalog')));
      await t.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('ollama-shop.catalog.qwen-only-model')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('ollama-shop.catalog.catalog-model')),
        findsWidgets,
      );
    });

    // From ai_services_tab_test.dart: 'detail chips render honest unknown
    // size/VRAM'.
    group('the picked model\'s card', () {
      testWidgets('unknown size and memory', (t) async {
        await pumpEnginePart(
          t,
          const OllamaModelShop(),
          allRated: [
            _entry('mystery-model', sizeGB: null, vramRequiredMB: null),
          ],
        );
        await _pick(t, 'mystery-model');
        expect(find.text('Dimensione ignota'), findsOneWidget);
        expect(find.text('Memoria ignota'), findsOneWidget);
      });

      // A model outside the catalog's numbers: the memory is not declared,
      // but the file weighs what goes into memory.
      testWidgets('only the size: at least the file, plus the context', (
        t,
      ) async {
        await pumpEnginePart(
          t,
          const OllamaModelShop(),
          allRated: [_entry('local-model', sizeGB: 18.8, vramRequiredMB: null)],
        );
        await _pick(t, 'local-model');
        expect(
          find.text('Almeno 19 GB di memoria, più il contesto'),
          findsOneWidget,
        );
        expect(find.text('Memoria ignota'), findsNothing);
      });

      testWidgets('both: GB with the comma, and «memoria»', (t) async {
        await pumpEnginePart(
          t,
          const OllamaModelShop(),
          allRated: [_entry('known-model', sizeGB: 4.0, vramRequiredMB: 4096)],
        );
        await _pick(t, 'known-model');
        expect(find.text('4,0 GB'), findsOneWidget);
        expect(find.text('4,0 GB di memoria'), findsOneWidget);
        expect(find.text('Dimensione ignota'), findsNothing);
        expect(find.text('Memoria ignota'), findsNothing);
      });

      // From model_picker_section_test.dart: 'la memoria richiesta non si
      // chiama «RAM»…'.
      testWidgets('it says «memoria», with the comma', (t) async {
        final llama = ModelSuggestionsService().getAllModels().firstWhere(
          (m) => m.name == 'llama3.1:8b',
        );
        await pumpEnginePart(t, const OllamaModelShop(), allRated: [llama]);
        await _pick(t, 'llama3.1:8b');
        expect(find.textContaining('GB RAM'), findsNothing);
        expect(find.text('5,5 GB di memoria'), findsOneWidget);
        expect(find.text('4,9 GB'), findsOneWidget);
        expect(find.text('4.9 GB'), findsNothing);
      });
    });

    // From ai_services_tab_test.dart: 'i consigliati col pollice, dimensione
    // col disco, quantizzazione con l'info'. The size and the quantization
    // are on the picked model's card, which shows once a model is picked.
    testWidgets('the icons say what they show: the thumb for the '
        'recommended, the disk for the size, the info for the quantization', (
      t,
    ) async {
      await pumpEnginePart(
        t,
        const OllamaModelShop(),
        live: _ollamaUp,
        recommended: [_entry('qwen3:8b')],
        allRated: [
          OllamaModelInfo(
            name: 'known-model',
            displayName: 'known-model',
            description: 'test entry',
            sizeGB: 4.0,
            vramRequiredMB: 4096,
            tags: const ['test'],
            rating: ModelRecommendationRating.good,
            reason: 'fits',
            isQuantized: true,
            quantization: 'q4',
          ),
        ],
      );
      await _pick(t, 'known-model');
      IconData? iconBeside(String label) => t
          .widget<Icon>(
            find.descendant(
              of: find
                  .ancestor(of: find.text(label), matching: find.byType(Row))
                  .first,
              matching: find.byType(Icon),
            ),
          )
          .icon;
      expect(iconBeside('Consigliati per il tuo sistema'), AppIcons.thumbsUp);
      expect(
        t
            .widget<Icon>(
              find.descendant(
                of: find
                    .ancestor(
                      of: find.text('Consigliati per il tuo sistema'),
                      matching: find.byType(Row),
                    )
                    .first,
                matching: find.byType(Icon),
              ),
            )
            .color,
        HudTheme.ok,
      );
      expect(iconBeside('4,0 GB'), AppIcons.disk);
      expect(iconBeside('q4'), AppIcons.info);
    });

    // From ai_services_tab_test.dart: 'the model groups are neutral insets
    // with quiet headings', its «Consigliati» half: the colour is the rows'
    // state, not the frame's.
    testWidgets('the recommended are a neutral inset with a quiet heading', (
      t,
    ) async {
      await pumpEnginePart(
        t,
        const OllamaModelShop(),
        recommended: [_entry('qwen3:8b')],
      );
      const heading = 'Consigliati per il tuo sistema';
      expect(t.widget<Text>(find.text(heading)).style!.color, Colors.white70);
      final frame = t.widget<Container>(
        find
            .ancestor(of: find.text(heading), matching: find.byType(Container))
            .first,
      );
      final decoration = frame.decoration! as BoxDecoration;
      expect(decoration.border, isNull);
      expect(decoration.color, Colors.white.withValues(alpha: 0.04));
    });

    // From ai_services_tab_test.dart: '«Scarica il modello» spento porta il
    // perché nel suo nodo'; and from model_picker_section_test.dart: 'Ollama
    // spento: la riga da scaricare dice perché non si può'.
    testWidgets('a «Scarica» that waits says why to Orca', (t) async {
      final handle = t.ensureSemantics();
      await pumpEnginePart(
        t,
        const OllamaModelShop(),
        recommended: [_entry('qwen3:8b')],
      );
      expect(
        t.getSemantics(_inRow('qwen3:8b', find.byType(SettingsAction))),
        isSemantics(
          label: 'Scarica e usa qwen3:8b',
          hint: 'Ollama non risponde',
          isButton: true,
          isEnabled: false,
        ),
      );
      handle.dispose();
    });

    // From model_picker_section_test.dart: 'un consigliato da scaricare è
    // una fermata sola, col nome del modello'. The row is no button: its
    // «Scarica» is, with the model's name.
    testWidgets('«Scarica» is one stop for Orca, with the model\'s name', (
      t,
    ) async {
      final handle = t.ensureSemantics();
      final pulls = _pulls();
      await pumpEnginePart(
        t,
        const OllamaModelShop(),
        live: _ollamaUp,
        recommended: [_entry('qwen3:8b')],
        pullClient: pulls,
      );
      final scarica = _inRow('qwen3:8b', find.byType(SettingsAction));
      expect(
        t.getSemantics(scarica),
        isSemantics(
          label: 'Scarica e usa qwen3:8b',
          isButton: true,
          isEnabled: true,
          hasTapAction: true,
        ),
      );
      // The name alone is no stop of its own.
      expect(
        t.getSemantics(_inRow('qwen3:8b', find.text('qwen3:8b'))),
        isNot(isSemantics(isButton: true)),
      );
      Focus.of(
        t.element(_inRow('qwen3:8b', find.text('Scarica e usa'))),
      ).requestFocus();
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(pulls.calls, ['qwen3:8b']);
      handle.dispose();
    });

    // From model_picker_section_test.dart: 'Ollama spento con l'elenco
    // ancora in memoria'. The engines' probe decides, not the list.
    testWidgets('Ollama down with its list still read: «Scarica» waits', (
      t,
    ) async {
      final pulls = _pulls();
      await pumpEnginePart(
        t,
        const OllamaModelShop(),
        ollamaModels: const [
          OllamaInstalledModel(name: 'qwen3:32b', sizeBytes: 20 << 30),
        ],
        recommended: [_entry('llama3.1:70b', sizeGB: 40)],
        pullClient: pulls,
      );
      final scarica = _inRow('llama3.1:70b', find.byType(SettingsAction));
      expect(t.widget<SettingsAction>(scarica).onPressed, isNull);
      expect(
        _inRow('llama3.1:70b', findTooltip('Ollama non risponde')),
        findsOneWidget,
      );
      await t.tap(scarica);
      await t.pump();
      expect(pulls.calls, isEmpty);
    });

    // From model_picker_section_test.dart: 'Ollama acceso ma senza
    // modelli: un elenco vuoto non vuol dire spento'.
    testWidgets('Ollama up with no model: «Scarica» is the first step', (
      t,
    ) async {
      final pulls = _pulls();
      await pumpEnginePart(
        t,
        const OllamaModelShop(),
        live: _ollamaUp,
        recommended: [_entry('llama3.1:70b', sizeGB: 40)],
        pullClient: pulls,
      );
      expect(findTooltip('Ollama non risponde'), findsNothing);
      expect(
        _inRow(
          'llama3.1:70b',
          findTooltip('Scarica llama3.1:70b con Ollama e usalo nella chat'),
        ),
        findsOneWidget,
      );
      await t.tap(_inRow('llama3.1:70b', find.text('Scarica e usa')));
      await t.pumpAndSettle();
      expect(pulls.calls, ['llama3.1:70b']);
    });

    // From ai_services_tab_test.dart: 'un nome lungo si accorcia, intero nel
    // suggerimento'.
    testWidgets('a long name is cut in the button, whole in its tooltip', (
      t,
    ) async {
      const long = 'bartowski/Mistral-Small-24B-Instruct-2501-GGUF:Q4_K_M';
      await pumpEnginePart(
        t,
        const OllamaModelShop(),
        live: _ollamaUp,
        allRated: [_entry(long, sizeGB: 14)],
      );
      await _pick(t, long);
      final label = t
          .widget<SettingsAction>(
            find.byKey(const ValueKey('ollama-shop.download')),
          )
          .label;
      expect(label, startsWith('Scarica '));
      expect(label, contains('…'));
      expect(label, isNot(contains(long)));
      expect(findTooltip(long), findsOneWidget);
    });

    // Review UX-3: the recommended rows' «Scarica» switched the chat model
    // in silence, while the catalog's and the free name's do not.
    testWidgets('with Ollama in use a recommended row says «Scarica e usa», '
        'and its outcome says the chat uses it; otherwise «Scarica»', (
      t,
    ) async {
      await pumpEnginePart(
        t,
        const OllamaModelShop(),
        settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
        live: _ollamaUp,
        recommended: [_entry('llama3.1:70b')],
      );
      expect(_inRow('llama3.1:70b', find.text('Scarica')), findsOneWidget);
      expect(_inRow('llama3.1:70b', find.text('Scarica e usa')), findsNothing);

      final handle = t.ensureSemantics();
      final c = await pumpEnginePart(
        t,
        const OllamaModelShop(),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'ollama',
          ollamaModelName: 'qwen3:32b',
        ),
        live: _ollamaUp,
        recommended: [_entry('llama3.1:70b')],
        pullClient: _pulls(),
      );
      final action = _inRow('llama3.1:70b', find.byType(SettingsAction));
      expect(t.widget<SettingsAction>(action).label, 'Scarica e usa');
      expect(
        t.getSemantics(action),
        isSemantics(label: 'Scarica e usa llama3.1:70b', isButton: true),
      );
      expect(
        _inRow(
          'llama3.1:70b',
          findTooltip('Scarica llama3.1:70b con Ollama e usalo nella chat'),
        ),
        findsOneWidget,
      );
      await t.tap(action);
      await t.pumpAndSettle();
      expect(c.read(extendedSettingsProvider).ollamaModelName, 'llama3.1:70b');
      expect(
        find.text('Scaricato llama3.1:70b: ora la chat usa questo modello.'),
        findsOneWidget,
      );
      handle.dispose();
    });

    // From ai_services_tab_test.dart: 'un consigliato non installato diventa
    // il modello attivo solo se il pull riesce' and 'un pull partito con
    // Ollama e finito con un server personalizzato non fa attivo il
    // modello'.
    group('a recommended pull makes it the chat model only when it ends well '
        'with Ollama in use', () {
      for (final (outcome, answer, saved) in [
        ('riuscito', const PullDone(), 'llama3.1:70b'),
        (
          'fallito',
          const PullFailed('Ollama: pull model manifest: file does not exist'),
          'qwen3:32b',
        ),
      ]) {
        testWidgets('pull $outcome', (t) async {
          final c = await pumpEnginePart(
            t,
            const OllamaModelShop(),
            settings: const ExtendedAppSettings(
              aiBackendPreset: 'ollama',
              ollamaModelName: 'qwen3:32b',
            ),
            live: _ollamaUp,
            recommended: [_entry('llama3.1:70b')],
            pullClient: FakeOllamaPullClient(answer: answer),
          );
          await t.tap(_inRow('llama3.1:70b', find.text('Scarica e usa')));
          await t.pumpAndSettle();
          expect(c.read(extendedSettingsProvider).ollamaModelName, saved);
        });
      }

      testWidgets('a pull begun with Ollama and ended with Personalizzato '
          'leaves the model alone', (t) async {
        final pulls = _pulls(null);
        final c = await pumpEnginePart(
          t,
          const OllamaModelShop(),
          settings: const ExtendedAppSettings(
            aiBackendPreset: 'ollama',
            ollamaModelName: 'qwen3:32b',
          ),
          live: _ollamaUp,
          recommended: [_entry('llama3.1:70b')],
          pullClient: pulls,
        );
        await t.tap(_inRow('llama3.1:70b', find.text('Scarica e usa')));
        await t.pump();
        await c
            .read(extendedSettingsProvider.notifier)
            .setSettings(
              c
                  .read(extendedSettingsProvider)
                  .copyWith(
                    aiBackendPreset: 'custom',
                    ollamaEndpoint: 'http://192.168.1.50:1234',
                  ),
            );
        await t.pump();
        expect(pulls.calls, ['llama3.1:70b']);
        pulls.pulls.single.finish(const PullDone());
        await t.pump();
        await t.pump();
        expect(c.read(extendedSettingsProvider).ollamaModelName, 'qwen3:32b');
      });
    });

    // From ai_services_tab_test.dart: 'un consigliato si scarica solo se il
    // disco ne ha lo spazio, e lo dice'.
    testWidgets('a recommended model downloads only when the disk has the '
        'room, and says so', (t) async {
      final pulls = _pulls(null);
      await pumpEnginePart(
        t,
        const OllamaModelShop(),
        live: _ollamaUp,
        recommended: [_entry('prova:7b')],
        pullClient: pulls,
        diskFree: 5 * gib,
      );
      await t.tap(_inRow('prova:7b', find.text('Scarica e usa')));
      await t.pump();
      await t.pump();
      expect(pulls.calls, isEmpty);
      expect(
        find.textContaining(
          "Non c'è spazio: servono 4,0 GB più 2 di margine, sul disco ne "
          'restano 5,0.',
        ),
        findsOneWidget,
      );
    });

    // From ai_services_tab_test.dart: 'uno scaricamento sopravvive alla
    // scheda'. The shop is closed and opened again in the same container.
    group('a pull outlives the shop', () {
      testWidgets('ended with the shop closed: the chat model is set, and '
          'the shop opened again shows it installed', (t) async {
        final pulls = _pulls(null);
        var done = false;
        final c = await pumpEnginePart(
          t,
          const OllamaModelShop(),
          settings: const ExtendedAppSettings(
            aiBackendPreset: 'ollama',
            ollamaModelName: 'qwen3:32b',
          ),
          live: _ollamaUp,
          recommended: [_entry('llama3.1:70b')],
          pullClient: pulls,
          extra: [
            ollamaInventoryProvider.overrideWith(
              (ref) async => [
                if (done)
                  const OllamaInstalledModel(
                    name: 'llama3.1:70b',
                    sizeBytes: 40 << 30,
                  ),
              ],
            ),
          ],
        );
        await t.tap(_inRow('llama3.1:70b', find.text('Scarica e usa')));
        await t.pump();

        await _mount(t, c, shown: false);
        done = true;
        pulls.pulls.single.finish(const PullDone());
        await t.pump();
        expect(
          c.read(extendedSettingsProvider).ollamaModelName,
          'llama3.1:70b',
        );

        await _mount(t, c);
        expect(_inRow('llama3.1:70b', find.text('Installato')), findsOneWidget);
      });

      testWidgets('the shop opened again during a pull says so, offers no '
          'other, and the pull ends as it should', (t) async {
        final pulls = _pulls(null);
        final c = await pumpEnginePart(
          t,
          const OllamaModelShop(),
          settings: const ExtendedAppSettings(
            aiBackendPreset: 'ollama',
            ollamaModelName: 'qwen3:32b',
          ),
          live: _ollamaUp,
          recommended: [_entry('llama3.1:70b'), _entry('mistral:7b')],
          pullClient: pulls,
        );
        await t.tap(_inRow('llama3.1:70b', find.text('Scarica e usa')));
        await t.pump();

        await _mount(t, c, shown: false);
        await _mount(t, c);
        expect(
          _inRow('llama3.1:70b', find.text('Scaricamento…')),
          findsOneWidget,
        );
        expect(
          t
              .widget<SettingsAction>(
                _inRow('mistral:7b', find.byType(SettingsAction)),
              )
              .onPressed,
          isNull,
        );

        pulls.pulls.single.finish(const PullDone());
        await t.pump();
        await t.pump();
        expect(
          c.read(extendedSettingsProvider).ollamaModelName,
          'llama3.1:70b',
        );
        expect(
          _inRow('llama3.1:70b', find.text('Scaricamento…')),
          findsNothing,
        );
      });
    });

    // From model_picker_section_test.dart: 'il menu dei modelli veste come
    // gli altri campi' and 'senza catalogo il campo del nome veste come gli
    // altri'.
    testWidgets('the catalog menu and the name field dress like the other '
        'fields', (t) async {
      await pumpEnginePart(
        t,
        const OllamaModelShop(),
        live: _ollamaUp,
        allRated: [_entry('qwen3:14b', sizeGB: 12)],
      );
      final dropdown = find.byKey(const ValueKey('ollama-shop.catalog'));
      final decoration = t
          .widget<InputDecorator>(
            find.descendant(
              of: dropdown,
              matching: find.byType(InputDecorator),
            ),
          )
          .decoration;
      expect(decoration.filled, isTrue);
      expect(
        (decoration.border! as OutlineInputBorder).borderSide,
        BorderSide.none,
      );
      expect(
        decoration.focusedBorder?.borderSide,
        const BorderSide(color: HudTheme.accent, width: 2),
      );
      final button = t.widget<DropdownButton<String>>(
        find.descendant(
          of: dropdown,
          matching: find.byType(DropdownButton<String>),
        ),
      );
      expect(button.style?.fontSize, 13);

      final field = t.widget<TextField>(
        find.byKey(const ValueKey('ollama-shop.free')),
      );
      expect(field.style?.fontSize, 13);
      expect(
        field.decoration!.focusedBorder?.borderSide,
        const BorderSide(color: HudTheme.accent, width: 2),
      );
      expect(field.decoration!.hintText, 'es. qwen3:32b');
    });

    // From model_picker_section_test.dart: 'il suggerimento non promette di
    // scrivere: in un menu a tendina non si scrive'.
    testWidgets('the catalog\'s hint is «Scegli dal catalogo»', (t) async {
      await pumpEnginePart(
        t,
        const OllamaModelShop(),
        allRated: [_entry('qwen3:14b', sizeGB: 12)],
      );
      expect(find.text('Scegli dal catalogo'), findsOneWidget);
      // Light words also under the light theme, whose own hint is black.
      final words = t.widget<RichText>(
        find.descendant(
          of: find.text('Scegli dal catalogo'),
          matching: find.byType(RichText),
        ),
      );
      expect(words.text.style!.color, Colors.white60);
      expect(find.textContaining('scrivi il nome'), findsNothing);
    });

    testWidgets('the heading names what the shop is for', (t) async {
      await pumpEnginePart(t, const OllamaModelShop());
      expect(find.text('Scarica un modello nuovo'), findsOneWidget);
      expect(
        t.widget<Text>(find.text('Scarica un modello nuovo')).style,
        SettingsText.fieldLabel,
      );
      expect(find.text('Altro modello, per nome'), findsOneWidget);
    });

    // From model_picker_section_test.dart: 'Consigliati: the logo of each
    // model…', 'the catalog field and the model's card show its logo' and
    // 'a hand-typed model with no known maker keeps the brain'.
    group('the shop\'s logos', () {
      testWidgets('each recommended model, none for a name with no known '
          'maker', (t) async {
        await pumpEnginePart(
          t,
          const OllamaModelShop(),
          recommended: [
            _entry('llama3.1:8b', sizeGB: 4.9),
            _entry('codegemma:7b', sizeGB: 5),
            _entry('tinyllama', sizeGB: 0.6),
          ],
        );
        for (final (name, maker) in [
          ('llama3.1:8b', ModelMaker.meta),
          ('codegemma:7b', ModelMaker.google),
        ]) {
          expect(
            _inRow(name, findModelLogo(maker, size: 24)),
            findsOneWidget,
            reason: name,
          );
        }
        expect(_inRow('tinyllama', find.byType(ModelLogo)), findsNothing);
      });

      testWidgets('each catalog item, and the picked model\'s card; the '
          'brain before a pick', (t) async {
        final llama = ModelSuggestionsService().getAllModels().firstWhere(
          (m) => m.name == 'llama3.1:8b',
        );
        await pumpEnginePart(t, const OllamaModelShop(), allRated: [llama]);
        final dropdown = find.byKey(const ValueKey('ollama-shop.catalog'));
        expect(
          find.descendant(of: dropdown, matching: find.byIcon(AppIcons.brain)),
          findsOneWidget,
        );
        await t.tap(dropdown);
        await t.pumpAndSettle();
        expect(
          find.descendant(
            of: find
                .byKey(const ValueKey('ollama-shop.catalog.llama3.1:8b'))
                .last,
            matching: findModelLogo(ModelMaker.meta, size: 16),
          ),
          findsOneWidget,
        );
        await t.tap(
          find.byKey(const ValueKey('ollama-shop.catalog.llama3.1:8b')).last,
        );
        await t.pumpAndSettle();
        expect(
          find.descendant(of: dropdown, matching: find.byIcon(AppIcons.brain)),
          findsNothing,
        );
        expect(
          find.descendant(
            of: dropdown,
            matching: findModelLogo(ModelMaker.meta, size: 16),
          ),
          findsWidgets,
        );
        // The card of the picked model, under the menu.
        expect(findModelLogo(ModelMaker.meta, size: 24), findsOneWidget);
      });
    });

    // From model_picker_section_test.dart: 'il badge usa quei colori, a
    // 10,5 px' and the weight of '«IN USO» e il peso si leggono'.
    testWidgets('the rating badge and the weight wear their readable '
        'colours', (t) async {
      await pumpEnginePart(
        t,
        const OllamaModelShop(),
        live: _ollamaUp,
        recommended: [
          OllamaModelInfo(
            name: 'llama3.1:70b',
            displayName: 'Llama 3.1 70B',
            description: 'test entry',
            sizeGB: 40,
            vramRequiredMB: 4096,
            tags: const ['test'],
            rating: ModelRecommendationRating.optimal,
            reason: 'fits',
          ),
        ],
      );
      final badge = t.widget<Text>(_inRow('llama3.1:70b', find.text('Ideale')));
      expect(
        badge.style?.color,
        ratingBadgeColors(const Color(0xFF10B981)).text,
      );
      expect(badge.style?.fontSize, 10.5);
      expect(badge.style?.fontWeight, FontWeight.w600);
      expect(
        t
            .widget<Text>(
              _inRow('llama3.1:70b', find.text('Non ancora scaricato · 40 GB')),
            )
            .style
            ?.color,
        Colors.white60,
      );
    });
  });
}
