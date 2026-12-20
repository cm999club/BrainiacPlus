import 'dart:async';

import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:brainiac_plus/core/services/ollama_admin.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/engine_controller.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/ollama_inventory_provider.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/ds4_model_dropdown.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_big_card.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_card_actions.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_info.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_model_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/qwen_model_dropdown.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_input.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../support/fake_ollama_service.dart';
import '../../../../../support/find_model_logo.dart';
import '../engine_test_harness.dart';

const _ollamaUp = EngineLive(up: {LocalAiBackend.ollama: true});
OllamaModel _served(String name) =>
    OllamaModel(name: name, modifiedAt: DateTime(2026, 11, 1));

void main() {
  group('EngineModelSection', () {
    testWidgets('DS4 and Qwen keep their GGUF menus, also when not in use; '
        'without their script, none', (t) async {
      await pumpEnginePart(
        t,
        const EngineModelSection(engine: LocalAiBackend.llamacpp),
        settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
      );
      expect(find.byType(QwenModelDropdown), findsOneWidget);
      await pumpEnginePart(
        t,
        const EngineModelSection(engine: LocalAiBackend.ds4),
        settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
      );
      expect(find.byType(Ds4ModelDropdown), findsOneWidget);
      await pumpEnginePart(
        t,
        const EngineModelSection(engine: LocalAiBackend.llamacpp),
        scripts: false,
      );
      expect(find.byType(QwenModelDropdown), findsNothing);
      expect(find.byType(TextField), findsNothing);
      // DS4 without ds4ctl likewise, and no name typed by hand.
      await pumpEnginePart(
        t,
        const EngineModelSection(engine: LocalAiBackend.ds4),
        scripts: false,
      );
      expect(find.byType(Ds4ModelDropdown), findsNothing);
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('Ollama: its chat models with their logos, also those Ollama '
        'said nothing of; a pick saves ollamaModelName alone', (t) async {
      final c = await pumpEnginePart(
        t,
        const EngineModelSection(engine: LocalAiBackend.ollama),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'custom',
          ollamaEndpoint: 'http://127.0.0.1:9000/v1',
          customModelName: 'gpt-oss:20b',
        ),
        live: _ollamaUp,
        ollamaModels: const [
          OllamaInstalledModel(
            name: 'qwen3:32b',
            sizeBytes: 20 << 30,
            capabilities: ['completion'],
          ),
          OllamaInstalledModel(name: 'llama3.3', sizeBytes: 40 << 30),
          OllamaInstalledModel(
            name: 'nomic-embed-text',
            sizeBytes: 1 << 28,
            capabilities: ['embedding'],
          ),
        ],
      );
      await t.tap(find.byKey(const ValueKey('ollama-model.menu')));
      await t.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('ollama-model.item.llama3.3')),
        findsWidgets,
      );
      expect(
        find.byKey(const ValueKey('ollama-model.item.nomic-embed-text')),
        findsNothing,
      );
      expect(findModelLogo(ModelMaker.qwen, size: 16), findsWidgets);
      await t.tap(
        find.byKey(const ValueKey('ollama-model.item.qwen3:32b')).last,
      );
      await t.pumpAndSettle();
      final s = c.read(extendedSettingsProvider);
      expect(
        (s.ollamaModelName, s.customModelName),
        ('qwen3:32b', 'gpt-oss:20b'),
      );
    });

    testWidgets('Ollama: a saved model it lacks is said; down, the menu waits '
        'and says why; up and still reading, it says so', (t) async {
      await pumpEnginePart(
        t,
        const EngineModelSection(engine: LocalAiBackend.ollama),
        settings: const ExtendedAppSettings(ollamaModelName: 'llama3.3'),
        live: _ollamaUp,
        ollamaModels: const [
          OllamaInstalledModel(
            name: 'qwen3:32b',
            sizeBytes: 20 << 30,
            capabilities: ['completion'],
          ),
        ],
      );
      expect(find.text('llama3.3 (non installato)'), findsOneWidget);
      await pumpEnginePart(
        t,
        const EngineModelSection(engine: LocalAiBackend.ollama),
        ollamaModels: null,
      );
      expect(
        find.text(
          'Ollama non risponde: i suoi modelli si vedono quando è acceso.',
        ),
        findsOneWidget,
      );
      expect(
        t
            .widget<DropdownButtonFormField<String>>(
              find.byKey(const ValueKey('ollama-model.menu')),
            )
            .onChanged,
        isNull,
      );
      await pumpEnginePart(
        t,
        const EngineModelSection(engine: LocalAiBackend.ollama),
        live: _ollamaUp,
        extra: [
          ollamaInventoryProvider.overrideWith(
            (ref) => Completer<List<OllamaInstalledModel>?>().future,
          ),
        ],
      );
      expect(find.text('Leggo i modelli di Ollama…'), findsOneWidget);
    });

    testWidgets('Ollama up with no chat model: where to get one', (t) async {
      await pumpEnginePart(
        t,
        const EngineModelSection(engine: LocalAiBackend.ollama),
        live: _ollamaUp,
      );
      expect(
        find.text(
          'Nessun modello di chat installato: scaricane uno in «Modelli di '
          'Ollama».',
        ),
        findsOneWidget,
      );
    });

    testWidgets('«Avvia Ollama»: the menu opens at once, without waiting for '
        'the inventory\'s round', (t) async {
      var up = false;
      final c = await pumpEnginePart(
        t,
        const EngineModelSection(engine: LocalAiBackend.ollama),
        liveNow: () => EngineLive(up: {LocalAiBackend.ollama: up}),
        // The controller says «avviato» once the port answers.
        probe: EngineProbe(
          getJson: (u) async =>
              up && u.port == 11434 ? <String, Object?>{'data': []} : null,
        ),
        extra: [
          ollamaInventoryProvider.overrideWith(
            (ref) async => up
                ? const [
                    OllamaInstalledModel(
                      name: 'qwen3:32b',
                      sizeBytes: 20 << 30,
                      capabilities: ['completion'],
                    ),
                  ]
                : null,
          ),
        ],
      );
      expect(
        find.text(
          'Ollama non risponde: i suoi modelli si vedono quando è acceso.',
        ),
        findsOneWidget,
      );
      up = true;
      await c
          .read(engineControllerProvider.notifier)
          .start(LocalAiBackend.ollama);
      await t.pump();
      await t.pump();
      expect(
        find.text(
          'Ollama non risponde: i suoi modelli si vedono quando è acceso.',
        ),
        findsNothing,
      );
      await t.tap(find.byKey(const ValueKey('ollama-model.menu')));
      await t.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('ollama-model.item.qwen3:32b')),
        findsWidgets,
      );
    });

    testWidgets('«Tutti i modelli» asks the page to show «Modelli di Ollama»', (
      t,
    ) async {
      var shown = 0;
      await pumpEnginePart(
        t,
        EngineModelSection(
          engine: LocalAiBackend.ollama,
          onShowOllamaModels: () => shown++,
        ),
        live: _ollamaUp,
      );
      await t.tap(find.byKey(const ValueKey('engine.allModels')));
      expect(shown, 1);
    });

    testWidgets('Personalizzato: «Modelli del server»; a pick saves '
        'customModelName alone', (t) async {
      final c = await pumpEnginePart(
        t,
        const EngineModelSection(engine: LocalAiBackend.custom),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'ollama',
          ollamaEndpoint: 'http://127.0.0.1:9000/v1',
          ollamaModelName: 'qwen3:32b',
        ),
        serverModels: (url) async => [_served('gpt-oss:20b')],
      );
      expect(find.text('Modelli del server'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('custom-model.menu')));
      await t.pumpAndSettle();
      await t.tap(find.text('gpt-oss:20b').last);
      await t.pumpAndSettle();
      final s = c.read(extendedSettingsProvider);
      expect(
        (s.customModelName, s.ollamaModelName),
        ('gpt-oss:20b', 'qwen3:32b'),
      );
    });

    testWidgets('Personalizzato: a server that lists nothing, or does not '
        'answer, gets a field for the name', (t) async {
      const saved = ExtendedAppSettings(
        aiBackendPreset: 'custom',
        ollamaEndpoint: 'http://127.0.0.1:9000/v1',
      );
      final c = await pumpEnginePart(
        t,
        const EngineModelSection(engine: LocalAiBackend.custom),
        settings: saved,
        live: const EngineLive(up: {LocalAiBackend.custom: true}),
      );
      expect(
        find.text('Il server non elenca modelli: scrivi il nome.'),
        findsOneWidget,
      );
      await t.enterText(
        find.byKey(const ValueKey('custom-model.free')),
        'gpt-oss:20b',
      );
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      expect(c.read(extendedSettingsProvider).customModelName, 'gpt-oss:20b');
      await pumpEnginePart(
        t,
        const EngineModelSection(engine: LocalAiBackend.custom),
        settings: saved,
        live: const EngineLive(up: {LocalAiBackend.custom: false}),
      );
      expect(
        find.text(
          'Il server non risponde: non so quali modelli ha. Scrivi il nome.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('custom-model.free')), findsOneWidget);
    });

    // Review UX-1: a name typed and left without Enter was never saved,
    // and «Prova la connessione» tested the old one.
    testWidgets('Personalizzato: the name typed is saved when the field is '
        'left, by a click elsewhere or by Tab, not only by Enter', (t) async {
      final c = await pumpEnginePart(
        t,
        const EngineModelSection(engine: LocalAiBackend.custom),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'custom',
          ollamaEndpoint: 'http://127.0.0.1:9000/v1',
          customModelName: 'qwen3:32b',
        ),
        live: const EngineLive(up: {LocalAiBackend.custom: true}),
      );
      String? saved() => c.read(extendedSettingsProvider).customModelName;
      final free = find.byKey(const ValueKey('custom-model.free'));
      expect(
        t.widget<TextField>(free).decoration?.hintText,
        'es. gpt-oss:20b, poi Invio',
      );
      await t.enterText(free, '  qwen3:14b ');
      await t.pump();
      expect(saved(), 'qwen3:32b');
      // A click anywhere else: a button, a small card, the tab strip.
      await t.tapAt(const Offset(4, 4));
      await t.pump();
      expect(saved(), 'qwen3:14b');
      await t.enterText(free, 'gpt-oss:20b');
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      expect(saved(), 'gpt-oss:20b');
      // Emptied, it keeps the model it had: no server takes «».
      await t.enterText(free, '   ');
      await t.tapAt(const Offset(4, 4));
      await t.pump();
      expect(saved(), 'gpt-oss:20b');
    });

    testWidgets('Personalizzato: Orca hears the name field with its label', (
      t,
    ) async {
      final handle = t.ensureSemantics();
      await pumpEnginePart(
        t,
        const EngineModelSection(engine: LocalAiBackend.custom),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'custom',
          ollamaEndpoint: 'http://127.0.0.1:9000/v1',
        ),
        live: const EngineLive(up: {LocalAiBackend.custom: true}),
      );
      expect(
        t.getSemantics(find.byKey(const ValueKey('custom-model.free'))).label,
        contains('Modelli del server'),
      );
      handle.dispose();
    });

    testWidgets('Personalizzato: «Prova la connessione» right after typing a '
        'name tests that name', (t) async {
      final client = FakeOllamaService(reachable: true);
      final address = TextEditingController(text: 'http://127.0.0.1:9000/v1');
      addTearDown(address.dispose);
      await pumpEnginePart(
        t,
        Column(
          children: [
            EngineModelSection(
              engine: LocalAiBackend.custom,
              customAddress: address,
            ),
            EngineCardActions(
              engine: LocalAiBackend.custom,
              customAddress: address,
            ),
          ],
        ),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'custom',
          ollamaEndpoint: 'http://127.0.0.1:9000/v1',
          customModelName: 'qwen3:32b',
        ),
        live: const EngineLive(up: {LocalAiBackend.custom: true}),
        extra: [ollamaServiceFactoryProvider.overrideWithValue((_) => client)],
      );
      await t.enterText(
        find.byKey(const ValueKey('custom-model.free')),
        'qwen3:14b',
      );
      await t.tap(find.byKey(const ValueKey('engine.check')));
      await t.pumpAndSettle();
      expect(client.probedModels, ['qwen3:14b']);
    });

    testWidgets('Personalizzato: the saved model the server does not list is '
        'said, without sending to Ollama', (t) async {
      await pumpEnginePart(
        t,
        const EngineModelSection(engine: LocalAiBackend.custom),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'custom',
          ollamaEndpoint: 'http://127.0.0.1:9000/v1',
          customModelName: 'llama3.3',
        ),
        serverModels: (url) async => [_served('gpt-oss:20b')],
      );
      expect(find.text('llama3.3 (non elencato dal server)'), findsOneWidget);
      expect(find.textContaining('Ollama'), findsNothing);
    });

    testWidgets('Personalizzato: a server that comes up is asked again for its '
        'models', (t) async {
      var up = false;
      var asks = 0;
      final c = await pumpEnginePart(
        t,
        const EngineModelSection(engine: LocalAiBackend.custom),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'custom',
          ollamaEndpoint: 'http://127.0.0.1:9000/v1',
        ),
        liveNow: () => EngineLive(up: {LocalAiBackend.custom: up}),
        serverModels: (url) async {
          asks++;
          return up ? [_served('gpt-oss:20b')] : const [];
        },
      );
      expect(asks, 1);
      up = true;
      c.invalidate(enginesLiveProvider);
      await t.pump();
      await t.pump();
      expect(asks, 2);
      // The list it read comes in the frame after: invalidated from the
      // test, the probe's round takes a pump to be scheduled.
      await t.pump();
      expect(find.byKey(const ValueKey('custom-model.menu')), findsOneWidget);
    });

    // Review UX-7: the menus were rebuilt on the person's own pick, and the
    // focus the pick left on them fell to another control.
    for (final (engine, key, settings, item, menuItems) in [
      (
        LocalAiBackend.ollama,
        'ollama-model',
        const ExtendedAppSettings(ollamaModelName: 'llama3.3'),
        'qwen3:32b',
        null,
      ),
      (
        LocalAiBackend.custom,
        'custom-model',
        const ExtendedAppSettings(
          aiBackendPreset: 'custom',
          ollamaEndpoint: 'http://127.0.0.1:9000/v1',
          customModelName: 'gpt-oss:20b',
        ),
        'qwen3:14b',
        ['gpt-oss:20b', 'qwen3:14b'],
      ),
    ]) {
      testWidgets('a pick in the $key menu keeps the menu, and the focus on '
          'it; a change made elsewhere still shows', (t) async {
        final c = await pumpEnginePart(
          t,
          EngineModelSection(engine: engine),
          settings: settings,
          live: _ollamaUp,
          ollamaModels: const [
            OllamaInstalledModel(
              name: 'qwen3:32b',
              sizeBytes: 20 << 30,
              capabilities: ['completion'],
            ),
            OllamaInstalledModel(
              name: 'llama3.3',
              sizeBytes: 40 << 30,
              capabilities: ['completion'],
            ),
          ],
          serverModels: menuItems == null
              ? null
              : (url) async => [for (final n in menuItems) _served(n)],
        );
        final menu = find.byKey(ValueKey('$key.menu'));
        final before = t.element(menu);
        await t.tap(menu);
        await t.pumpAndSettle();
        await t.tap(find.byKey(ValueKey('$key.item.$item')).last);
        await t.pumpAndSettle();
        expect(identical(t.element(menu), before), isTrue);
        final focused = FocusManager.instance.primaryFocus?.context;
        expect(focused, isNotNull);
        var inMenu = false;
        focused!.visitAncestorElements((e) {
          inMenu = e == before;
          return !inMenu;
        });
        expect(inMenu, isTrue, reason: 'the focus left the menu');
        // Saved elsewhere (another page, the shop): the menu shows it.
        final other = engine == LocalAiBackend.ollama
            ? 'llama3.3'
            : 'gpt-oss:20b';
        final s = c.read(extendedSettingsProvider);
        await c
            .read(extendedSettingsProvider.notifier)
            .setSettings(
              engine == LocalAiBackend.ollama
                  ? s.copyWith(ollamaModelName: other)
                  : s.copyWith(customModelName: other),
            );
        await t.pumpAndSettle();
        expect(
          t.widget<DropdownButtonFormField<String>>(menu).initialValue,
          other,
        );
        expect(
          find.descendant(of: menu, matching: find.text(other)),
          findsOneWidget,
        );
      });
    }

    testWidgets('Personalizzato: «Salva» shows only for a new address', (
      t,
    ) async {
      final address = TextEditingController(text: 'http://127.0.0.1:9000/v1');
      addTearDown(address.dispose);
      var saved = 0;
      await pumpEnginePart(
        t,
        EngineModelSection(
          engine: LocalAiBackend.custom,
          customAddress: address,
          onSaveAddress: () => saved++,
        ),
        settings: const ExtendedAppSettings(
          ollamaEndpoint: 'http://127.0.0.1:9000/v1',
        ),
      );
      expect(find.byKey(const ValueKey('custom.save')), findsNothing);
      await t.enterText(
        find.byKey(const ValueKey('custom.address')),
        'http://127.0.0.1:9001/v1',
      );
      await t.pump();
      await t.tap(find.byKey(const ValueKey('custom.save')));
      expect(saved, 1);
    });

    testWidgets('Personalizzato: only the saved address is asked for its '
        'models', (t) async {
      final asked = <String>[];
      final address = TextEditingController(text: 'http://127.0.0.1:9000/v1');
      addTearDown(address.dispose);
      await pumpEnginePart(
        t,
        EngineModelSection(
          engine: LocalAiBackend.custom,
          customAddress: address,
        ),
        settings: const ExtendedAppSettings(
          ollamaEndpoint: 'http://127.0.0.1:9000/v1',
        ),
        serverModels: (url) async {
          asked.add(url);
          return const [];
        },
      );
      await t.enterText(
        find.byKey(const ValueKey('custom.address')),
        'http://10.0.0.5:9',
      );
      await t.pump(const Duration(seconds: 5));
      expect(asked, everyElement('http://127.0.0.1:9000/v1'));
    });

    // From ai_services_tab.dart's «Modelli», gone with the deck: where
    // Ollama keeps its models is its service's choice, not a field here.
    testWidgets('Ollama says where its models live, and that it is not '
        'changed here; the other engines say nothing of it', (t) async {
      await pumpEnginePart(
        t,
        const EngineModelSection(engine: LocalAiBackend.ollama),
        live: _ollamaUp,
      );
      expect(
        find.text(
          'Ollama tiene i modelli nella cartella scelta dal suo servizio '
          '(variabile OLLAMA_MODELS): da qui non si cambia.',
        ),
        findsOneWidget,
      );
      for (final e in [
        LocalAiBackend.ds4,
        LocalAiBackend.llamacpp,
        LocalAiBackend.custom,
      ]) {
        await pumpEnginePart(t, EngineModelSection(engine: e));
        expect(
          find.textContaining('OLLAMA_MODELS'),
          findsNothing,
          reason: e.name,
        );
      }
    });

    group('ported', () {
      // From runtime_hero_card_test.dart: 'installato: nessun avviso', and
      // model_picker_section_test.dart: 'con modelli: l'elenco, senza
      // avvisi'.
      testWidgets('an installed saved model: no «(non installato)», and no '
          'note', (t) async {
        await pumpEnginePart(
          t,
          const EngineModelSection(engine: LocalAiBackend.ollama),
          settings: const ExtendedAppSettings(ollamaModelName: 'qwen3:32b'),
          live: _ollamaUp,
          ollamaModels: const [
            OllamaInstalledModel(
              name: 'qwen3:32b',
              sizeBytes: 20 << 30,
              capabilities: ['completion'],
            ),
          ],
        );
        expect(find.textContaining('non installato'), findsNothing);
        expect(find.textContaining('Ollama non risponde'), findsNothing);
        expect(find.textContaining('Leggo'), findsNothing);
        expect(find.textContaining('Nessun modello'), findsNothing);
        expect(find.text('qwen3:32b'), findsOneWidget);
      });

      // From ai_services_tab_test.dart: '«qwen3» salvato è «qwen3:latest»
      // installato…'.
      testWidgets('a saved «qwen3» is the installed «qwen3:latest»: chosen, '
          'not «(non installato)»', (t) async {
        await pumpEnginePart(
          t,
          const EngineModelSection(engine: LocalAiBackend.ollama),
          settings: const ExtendedAppSettings(ollamaModelName: 'qwen3'),
          live: _ollamaUp,
          ollamaModels: const [
            OllamaInstalledModel(name: 'qwen3:latest', sizeBytes: 5 << 30),
            OllamaInstalledModel(name: 'llama3.3', sizeBytes: 40 << 30),
          ],
        );
        expect(find.textContaining('non installato'), findsNothing);
        expect(
          t
              .widget<DropdownButtonFormField<String>>(
                find.byKey(const ValueKey('ollama-model.menu')),
              )
              .initialValue,
          'qwen3:latest',
        );
      });

      // From runtime_hero_card_test.dart: 'personalizzato: l'indirizzo veste
      // come gli altri campi, con l'etichetta sopra'.
      testWidgets('Personalizzato: the address dresses like the other fields, '
          'its label above', (t) async {
        await pumpEnginePart(
          t,
          const EngineModelSection(engine: LocalAiBackend.custom),
        );
        final field = t.widget<TextField>(
          find.byKey(const ValueKey('custom.address')),
        );
        final dress = settingsInputDecoration();
        expect(field.decoration?.filled, dress.filled);
        expect(field.decoration?.fillColor, dress.fillColor);
        expect(field.decoration?.labelText, isNull);
        expect(field.style, settingsInputText);
        expect(
          t.getBottomLeft(find.text('Indirizzo')).dy,
          lessThanOrEqualTo(
            t.getTopLeft(find.byKey(const ValueKey('custom.address'))).dy,
          ),
        );
      });

      // From runtime_hero_card_test.dart: 'personalizzato: il campo
      // dell'indirizzo si annuncia «Indirizzo»'.
      testWidgets('the address field announces itself «Indirizzo»', (t) async {
        final handle = t.ensureSemantics();
        await pumpEnginePart(
          t,
          const EngineModelSection(engine: LocalAiBackend.custom),
        );
        final node = t.getSemantics(find.byType(EditableText));
        expect(node.label, contains('Indirizzo'));
        expect(node.getSemanticsData().flagsCollection.isTextField, isTrue);
        handle.dispose();
      });

      // From model_picker_section_test.dart: 'gli installati sono «Modelli
      // del server»': with no saved address nothing is asked.
      testWidgets('Personalizzato with no saved address asks no server', (
        t,
      ) async {
        final asked = <String>[];
        await pumpEnginePart(
          t,
          const EngineModelSection(engine: LocalAiBackend.custom),
          serverModels: (url) async {
            asked.add(url);
            return const [];
          },
        );
        expect(asked, isEmpty);
        expect(find.text('Modelli del server'), findsNothing);
      });
    });

    group('in the big card', () {
      testWidgets('the model comes after who the engine is', (t) async {
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.llamacpp),
        );
        expect(
          t.getTopLeft(find.byType(QwenModelDropdown)).dy,
          greaterThan(t.getBottomLeft(find.byType(EngineInfo)).dy),
        );
      });

      testWidgets('the big card hands the page\'s address and callbacks on', (
        t,
      ) async {
        final address = TextEditingController(text: 'http://127.0.0.1:9001');
        addTearDown(address.dispose);
        var saved = 0, edited = 0, shown = 0;
        await pumpEnginePart(
          t,
          EngineBigCard(
            engine: LocalAiBackend.custom,
            customAddress: address,
            addressError: 'Indirizzo non valido: x',
            onSaveAddress: () => saved++,
            onAddressEdited: () => edited++,
            onShowOllamaModels: () => shown++,
          ),
        );
        expect(find.text('Indirizzo non valido: x'), findsOneWidget);
        await t.enterText(
          find.byKey(const ValueKey('custom.address')),
          'http://127.0.0.1:9002',
        );
        await t.pump();
        await t.tap(find.byKey(const ValueKey('custom.save')));
        expect((saved, edited), (1, 1));
        await pumpEnginePart(
          t,
          EngineBigCard(
            engine: LocalAiBackend.ollama,
            onShowOllamaModels: () => shown++,
          ),
        );
        await t.tap(find.byKey(const ValueKey('engine.allModels')));
        expect(shown, 1);
      });
    });
  });
}
