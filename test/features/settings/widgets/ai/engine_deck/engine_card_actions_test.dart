import 'dart:async';

import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/services/close_reminder.dart';
import 'package:brainiac_plus/core/services/ds4_model.dart';
import 'package:brainiac_plus/core/services/engine_family.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/ollama_service_control.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/engine_checks_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/screens/pages/engine_log_page.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_big_card.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_card_actions.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/ollama_family_models.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../support/engine_control_fakes.dart';
import '../../../../../support/fake_ollama_service.dart';
import '../../../../../support/find_tooltip.dart';
import '../engine_test_harness.dart';

void main() {
  group('EngineCardActions', () {
    testWidgets('«Usa questo motore» only on an engine not in use; it changes '
        'the engine in use, starts nothing, and touches no model', (t) async {
      final control = FakeEngineControl();
      final c = await pumpEnginePart(
        t,
        const EngineCardActions(engine: LocalAiBackend.llamacpp),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'ds4',
          ollamaModelName: 'qwen3:32b',
          customModelName: 'gpt-oss:20b',
          ds4Model: 'GLM-5.3-Flash-Q2.gguf',
        ),
        control: control,
      );
      await t.tap(find.byKey(const ValueKey('engine.use')));
      await t.pumpAndSettle();
      final s = c.read(extendedSettingsProvider);
      expect(s.aiBackendPreset, 'llamacpp');
      expect(
        (s.ollamaModelName, s.customModelName, s.ds4Model),
        ('qwen3:32b', 'gpt-oss:20b', 'GLM-5.3-Flash-Q2.gguf'),
      );
      expect(control.calls, isEmpty);
      expect(find.byKey(const ValueKey('engine.use')), findsNothing);
    });

    testWidgets('«Usa questo motore» with work in progress asks first; '
        'Annulla keeps the engine', (t) async {
      final c = await pumpEnginePart(
        t,
        const EngineCardActions(engine: LocalAiBackend.llamacpp),
        settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
        allWork: const [
          RunningWorkItem(label: 'Risposta della chat', state: 'in corso'),
        ],
      );
      await t.tap(find.byKey(const ValueKey('engine.use')));
      await t.pumpAndSettle();
      expect(find.text('Usare Qwen?'), findsOneWidget);
      expect(
        find.textContaining(
          'C\'è lavoro in corso: dalla prossima richiesta passa a '
          'Qwen.\n• Risposta della chat — in corso',
        ),
        findsOneWidget,
      );
      await t.tap(find.text('Annulla'));
      await t.pumpAndSettle();
      expect(c.read(extendedSettingsProvider).aiBackendPreset, 'ds4');
      // «Usa» confirms.
      await t.tap(find.byKey(const ValueKey('engine.use')));
      await t.pumpAndSettle();
      await t.tap(find.text('Usa'));
      await t.pumpAndSettle();
      expect(c.read(extendedSettingsProvider).aiBackendPreset, 'llamacpp');
    });

    testWidgets('«Usa questo motore» on Personalizzato waits for a saved '
        'address', (t) async {
      await pumpEnginePart(
        t,
        const EngineCardActions(engine: LocalAiBackend.custom),
        settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
      );
      expect(
        t
            .widget<SettingsAction>(find.byKey(const ValueKey('engine.use')))
            .onPressed,
        isNull,
      );
      expect(
        findTooltip('Prima salva l\'indirizzo del server.'),
        findsOneWidget,
      );
    });

    testWidgets('Log for DS4, Qwen and Ollama with its service; never for '
        'Personalizzato', (t) async {
      await pumpEnginePart(
        t,
        const EngineCardActions(engine: LocalAiBackend.llamacpp),
      );
      await t.tap(find.byKey(const ValueKey('engine.log')));
      await t.pumpAndSettle();
      expect(
        t.widget<EngineLogPage>(find.byType(EngineLogPage)).engine,
        LocalAiBackend.llamacpp,
      );
      await pumpEnginePart(
        t,
        const EngineCardActions(engine: LocalAiBackend.ollama),
      );
      expect(find.byKey(const ValueKey('engine.log')), findsOneWidget);
      await pumpEnginePart(
        t,
        const EngineCardActions(engine: LocalAiBackend.ollama),
        unit: OllamaUnit.missing,
      );
      expect(find.byKey(const ValueKey('engine.log')), findsNothing);
      await pumpEnginePart(
        t,
        const EngineCardActions(engine: LocalAiBackend.custom),
      );
      expect(find.byKey(const ValueKey('engine.log')), findsNothing);
      // DS4 without ds4ctl has no log here either.
      await pumpEnginePart(
        t,
        const EngineCardActions(engine: LocalAiBackend.ds4),
        scripts: false,
      );
      expect(find.byKey(const ValueKey('engine.log')), findsNothing);
    });

    testWidgets('DS4\'s log errors: their count on «Log», said to Orca', (
      t,
    ) async {
      final semantics = t.ensureSemantics();
      await pumpEnginePart(
        t,
        const EngineCardActions(engine: LocalAiBackend.ds4),
        ds4Errors: const ['ERROR x', 'ERROR y'],
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('engine.log.badge')),
          matching: find.text('2'),
        ),
        findsOneWidget,
      );
      expect(
        t.getSemantics(find.byKey(const ValueKey('engine.log'))),
        isSemantics(value: '2 errori nel log'),
      );
      semantics.dispose();
    });

    testWidgets('one error in the log: «1 errore nel log»; none: no badge', (
      t,
    ) async {
      final semantics = t.ensureSemantics();
      await pumpEnginePart(
        t,
        const EngineCardActions(engine: LocalAiBackend.ds4),
        ds4Errors: const ['ERROR x'],
      );
      expect(
        t.getSemantics(find.byKey(const ValueKey('engine.log'))),
        isSemantics(value: '1 errore nel log'),
      );
      await pumpEnginePart(
        t,
        const EngineCardActions(engine: LocalAiBackend.ds4),
      );
      expect(find.byKey(const ValueKey('engine.log.badge')), findsNothing);
      semantics.dispose();
    });

    testWidgets('«Prova la connessione» tests the engine looked at, with its '
        'model; each engine keeps its own result', (t) async {
      final urls = <String>[];
      final client = FakeOllamaService(reachable: true);
      await pumpEnginePart(
        t,
        const Column(
          children: [
            EngineCardActions(key: ValueKey('ds4'), engine: LocalAiBackend.ds4),
            EngineCardActions(
              key: ValueKey('qwen'),
              engine: LocalAiBackend.llamacpp,
            ),
          ],
        ),
        extra: [
          ollamaServiceFactoryProvider.overrideWithValue((url) {
            urls.add(url);
            return client;
          }),
        ],
      );
      Finder inCard(String key, Finder f) =>
          find.descendant(of: find.byKey(ValueKey(key)), matching: f);
      await t.tap(inCard('qwen', find.byKey(const ValueKey('engine.check'))));
      await t.pumpAndSettle();
      // Two expects, not a record: a record compares its lists by identity.
      expect(urls, ['http://127.0.0.1:8081']);
      expect(client.probedModels, ['qwen3.8-27b']);
      expect(
        inCard('qwen', find.byKey(const ValueKey('engine.check.result'))),
        findsOneWidget,
      );
      expect(
        inCard('ds4', find.byKey(const ValueKey('engine.check.result'))),
        findsNothing,
      );
    });

    testWidgets('the check result: under the buttons, red when it failed, '
        'clear when it worked; gone when what it tested changes', (t) async {
      final c = await pumpEnginePart(
        t,
        const EngineCardActions(engine: LocalAiBackend.ollama),
        settings: const ExtendedAppSettings(ollamaModelName: 'qwen3:32b'),
        extra: [
          ollamaServiceFactoryProvider.overrideWithValue(
            (_) => FakeOllamaService(reachable: false),
          ),
        ],
      );
      await t.tap(find.byKey(const ValueKey('engine.check')));
      await t.pumpAndSettle();
      final failed = t.widget<Text>(
        find.byKey(const ValueKey('engine.check.result')),
      );
      expect(
        (failed.data, failed.style?.color),
        (
          'Non raggiungibile su http://127.0.0.1:11434.',
          SettingsText.errorColor,
        ),
      );
      expect(
        t.getTopLeft(find.byKey(const ValueKey('engine.check.result'))).dy,
        greaterThan(
          t.getBottomLeft(find.byKey(const ValueKey('engine.check'))).dy,
        ),
      );
      await c
          .read(extendedSettingsProvider.notifier)
          .setSettings(
            c
                .read(extendedSettingsProvider)
                .copyWith(ollamaModelName: 'llama3.3'),
          );
      await t.pump();
      expect(find.byKey(const ValueKey('engine.check.result')), findsNothing);
      await pumpEnginePart(
        t,
        const EngineCardActions(engine: LocalAiBackend.ollama),
        extra: [
          ollamaServiceFactoryProvider.overrideWithValue(
            (_) => FakeOllamaService(reachable: true),
          ),
        ],
      );
      await t.tap(find.byKey(const ValueKey('engine.check')));
      await t.pumpAndSettle();
      expect(
        t
            .widget<Text>(find.byKey(const ValueKey('engine.check.result')))
            .style
            ?.color,
        isNot(SettingsText.errorColor),
      );
    });

    testWidgets('DS4: after a pick in its menu, «Prova» asks for the model '
        'picked', (t) async {
      final client = FakeOllamaService(reachable: true);
      await pumpEnginePart(
        t,
        const EngineCardActions(engine: LocalAiBackend.ds4),
        settings: const ExtendedAppSettings(ds4Model: 'GLM-5.3-Flash-Q2.gguf'),
        extra: [ollamaServiceFactoryProvider.overrideWithValue((_) => client)],
      );
      await t.tap(find.byKey(const ValueKey('engine.check')));
      await t.pumpAndSettle();
      expect(client.probedModels, [
        Ds4Model.fromFile('GLM-5.3-Flash-Q2.gguf')!.serverId,
      ]);
    });

    testWidgets('the engine in use, down: where the next message goes, grey '
        'or red', (t) async {
      Future<List<OllamaModel>> installed(String _) async => [
        OllamaModel(name: 'qwen3:32b', modifiedAt: DateTime(2026, 11, 1)),
      ];
      const ollamaUp = {LocalAiBackend.ollama: true};
      const nothingUp = <LocalAiBackend, bool>{};
      for (final (engine, settings, up, scripts, unit, text, red) in [
        (
          LocalAiBackend.ds4,
          const ExtendedAppSettings(
            aiBackendPreset: 'ds4',
            ollamaModelName: 'qwen3:32b',
          ),
          ollamaUp,
          true,
          OllamaUnit.present,
          'DS4 è spento: i messaggi passano a Ollama finché non lo avvii.',
          false,
        ),
        (
          LocalAiBackend.ds4,
          const ExtendedAppSettings(
            aiBackendPreset: 'ds4',
            ollamaModelName: 'qwen3:32b',
            aiFailoverEnabled: false,
          ),
          ollamaUp,
          true,
          OllamaUnit.present,
          'DS4 è spento e il passaggio a Ollama è disattivato: la chat non '
              'risponde finché non lo avvii.',
          true,
        ),
        (
          LocalAiBackend.ds4,
          const ExtendedAppSettings(
            aiBackendPreset: 'ds4',
            ollamaModelName: 'qwen3:32b',
          ),
          nothingUp,
          true,
          OllamaUnit.present,
          'DS4 è spento e nemmeno Ollama risponde: la chat non risponde '
              'finché non avvii uno dei due.',
          true,
        ),
        (
          LocalAiBackend.ds4,
          const ExtendedAppSettings(aiBackendPreset: 'ds4'),
          ollamaUp,
          true,
          OllamaUnit.present,
          'DS4 è spento: i messaggi passerebbero a Ollama, ma non c\'è un '
              'modello di riserva. Sceglilo in «Instradamento».',
          true,
        ),
        (
          LocalAiBackend.ds4,
          const ExtendedAppSettings(
            aiBackendPreset: 'ds4',
            aiFallbackModel: 'llama3.3',
          ),
          ollamaUp,
          true,
          OllamaUnit.present,
          'DS4 è spento: i messaggi passerebbero a Ollama, ma il modello di '
              'riserva (llama3.3) non è installato. Scegline uno installato '
              'in «Instradamento».',
          true,
        ),
        (
          LocalAiBackend.llamacpp,
          const ExtendedAppSettings(
            aiBackendPreset: 'llamacpp',
            ollamaModelName: 'qwen3:32b',
          ),
          ollamaUp,
          true,
          OllamaUnit.present,
          'Qwen è spento: i messaggi passano a Ollama. La GPU regge un '
              'modello grande per volta: se DS4 è acceso, fermalo prima di '
              'avviare Qwen.',
          false,
        ),
        (
          LocalAiBackend.llamacpp,
          const ExtendedAppSettings(
            aiBackendPreset: 'llamacpp',
            ollamaModelName: 'qwen3:32b',
          ),
          ollamaUp,
          false,
          OllamaUnit.present,
          'Qwen è spento: i messaggi passano a Ollama.',
          false,
        ),
        (
          LocalAiBackend.llamacpp,
          const ExtendedAppSettings(
            aiBackendPreset: 'llamacpp',
            ollamaModelName: 'qwen3:32b',
            aiFailoverEnabled: false,
          ),
          ollamaUp,
          true,
          OllamaUnit.present,
          'Qwen è spento e il passaggio a Ollama è disattivato: la chat non '
              'risponde finché non lo avvii.',
          true,
        ),
        (
          LocalAiBackend.llamacpp,
          const ExtendedAppSettings(
            aiBackendPreset: 'llamacpp',
            ollamaModelName: 'qwen3:32b',
          ),
          nothingUp,
          true,
          OllamaUnit.present,
          'Qwen è spento e nemmeno Ollama risponde: la chat non risponde '
              'finché non avvii uno dei due.',
          true,
        ),
        (
          LocalAiBackend.llamacpp,
          const ExtendedAppSettings(
            aiBackendPreset: 'llamacpp',
            aiFallbackModel: 'llama3.3',
          ),
          ollamaUp,
          true,
          OllamaUnit.present,
          'Qwen è spento: i messaggi passerebbero a Ollama, ma il modello di '
              'riserva (llama3.3) non è installato. Scegline uno installato '
              'in «Instradamento».',
          true,
        ),
        // Review UX-2 / F4: Ollama's reserve is DS4 by default, and the
        // reserve named is the one chosen.
        (
          LocalAiBackend.ollama,
          const ExtendedAppSettings(aiBackendPreset: 'ollama'),
          nothingUp,
          true,
          OllamaUnit.present,
          'Ollama è fermo e nemmeno DS4 risponde: la chat non risponde '
              'finché non avvii uno dei due.',
          true,
        ),
        (
          LocalAiBackend.ollama,
          const ExtendedAppSettings(aiBackendPreset: 'ollama'),
          nothingUp,
          true,
          OllamaUnit.missing,
          'Ollama non risponde, e nemmeno DS4: la chat non risponde finché '
              'non avvii uno dei due.',
          true,
        ),
        (
          LocalAiBackend.ollama,
          const ExtendedAppSettings(aiBackendPreset: 'ollama'),
          const {LocalAiBackend.ds4: true},
          true,
          OllamaUnit.present,
          'Ollama è fermo: i messaggi passano a DS4 finché non lo avvii con '
              '«Avvia Ollama».',
          false,
        ),
        (
          LocalAiBackend.ollama,
          const ExtendedAppSettings(
            aiBackendPreset: 'ollama',
            aiFallbackBackend: 'llamacpp',
          ),
          const {LocalAiBackend.llamacpp: true},
          true,
          OllamaUnit.present,
          'Ollama è fermo: i messaggi passano a Qwen finché non lo avvii con '
              '«Avvia Ollama».',
          false,
        ),
        (
          LocalAiBackend.ollama,
          const ExtendedAppSettings(
            aiBackendPreset: 'ollama',
            aiFailoverEnabled: false,
          ),
          const {LocalAiBackend.ds4: true},
          true,
          OllamaUnit.present,
          'Ollama è fermo e il passaggio a DS4 è disattivato: la chat non '
              'risponde finché non lo avvii con «Avvia Ollama».',
          true,
        ),
        (
          LocalAiBackend.ds4,
          const ExtendedAppSettings(
            aiBackendPreset: 'ds4',
            aiFallbackBackend: 'llamacpp',
          ),
          const {LocalAiBackend.llamacpp: true},
          true,
          OllamaUnit.present,
          'DS4 è spento: i messaggi passano a Qwen finché non lo avvii.',
          false,
        ),
        (
          LocalAiBackend.ds4,
          const ExtendedAppSettings(
            aiBackendPreset: 'ds4',
            aiFallbackBackend: 'llamacpp',
          ),
          ollamaUp,
          true,
          OllamaUnit.present,
          'DS4 è spento e nemmeno Qwen risponde: la chat non risponde '
              'finché non avvii uno dei due.',
          true,
        ),
        (
          LocalAiBackend.custom,
          const ExtendedAppSettings(
            aiBackendPreset: 'custom',
            ollamaEndpoint: 'http://127.0.0.1:9000/v1',
          ),
          const {LocalAiBackend.custom: false},
          true,
          OllamaUnit.present,
          'Questo indirizzo non risponde.',
          true,
        ),
      ]) {
        await pumpEnginePart(
          t,
          EngineCardActions(engine: engine),
          settings: settings,
          live: EngineLive(up: up),
          scripts: scripts,
          unit: unit,
          serverModels: installed,
        );
        final note = t.widget<Text>(find.byKey(const ValueKey('engine.note')));
        expect(
          (note.data, note.style?.color == SettingsText.errorColor),
          (text, red),
          reason: text,
        );
      }
    });

    testWidgets('no note for the engine in use while it answers, nor for an '
        'engine not in use', (t) async {
      await pumpEnginePart(
        t,
        const EngineCardActions(engine: LocalAiBackend.ds4),
        settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
        live: const EngineLive(up: {LocalAiBackend.ds4: true}),
      );
      expect(find.byKey(const ValueKey('engine.note')), findsNothing);
      await pumpEnginePart(
        t,
        const EngineCardActions(engine: LocalAiBackend.ds4),
        settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
      );
      expect(find.byKey(const ValueKey('engine.note')), findsNothing);
    });

    testWidgets('Ollama with no service here, or masked: no Avvia, and the '
        'sentence that says why', (t) async {
      await pumpEnginePart(
        t,
        const EngineCardActions(engine: LocalAiBackend.ollama),
        unit: OllamaUnit.missing,
      );
      expect(
        find.text(
          '${OllamaServiceControl.missingNote} Avvialo come l\'hai installato.',
        ),
        findsOneWidget,
      );
      expect(find.text('Avvia Ollama'), findsNothing);
      await pumpEnginePart(
        t,
        const EngineCardActions(engine: LocalAiBackend.ollama),
        unit: OllamaUnit.masked,
      );
      expect(find.text(OllamaServiceControl.maskedNote), findsOneWidget);
    });

    // Review: with ollama.service stopped and another Ollama on 11434, the
    // card offered Ferma and Riavvia for an Ollama the service is not.
    testWidgets('another Ollama answers while ollama.service is stopped: no '
        'Ferma, no Riavvia, and why', (t) async {
      await pumpEnginePart(
        t,
        const EngineCardActions(engine: LocalAiBackend.ollama),
        live: const EngineLive(up: {LocalAiBackend.ollama: true}),
        ollama: FakeOllamaServiceControl()
          ..state = (active: 'inactive', result: 'success'),
      );
      expect(find.text(OllamaServiceControl.notTheServiceNote), findsOneWidget);
      expect(find.text('Ferma Ollama'), findsNothing);
      expect(find.text('Riavvia Ollama'), findsNothing);
      // The service itself answering: its buttons, no note.
      await pumpEnginePart(
        t,
        const EngineCardActions(engine: LocalAiBackend.ollama),
        live: const EngineLive(up: {LocalAiBackend.ollama: true}),
      );
      expect(find.text('Ferma Ollama'), findsOneWidget);
      expect(find.text(OllamaServiceControl.notTheServiceNote), findsNothing);
    });

    testWidgets('without ds4ctl or qwenctl: no buttons, and why', (t) async {
      await pumpEnginePart(
        t,
        const EngineCardActions(engine: LocalAiBackend.llamacpp),
        scripts: false,
      );
      expect(
        find.text(
          'Script qwenctl non trovato in ~/ai/scripts: Qwen va avviato da '
          'terminale.',
        ),
        findsOneWidget,
      );
      expect(find.text('Avvia Qwen'), findsNothing);
      // DS4: what its control service says.
      await pumpEnginePart(
        t,
        const EngineCardActions(engine: LocalAiBackend.ds4),
        scripts: false,
      );
      expect(
        find.textContaining('Script di controllo non trovato'),
        findsOneWidget,
      );
      expect(find.text('Avvia DS4'), findsNothing);
    });

    testWidgets('the model sits above the actions', (t) async {
      await pumpEnginePart(
        t,
        const EngineBigCard(family: EngineFamily.ollama),
        settings: const ExtendedAppSettings(aiBackendPreset: 'llamacpp'),
      );
      expect(
        t.getTopLeft(find.byType(OllamaFamilyModels)).dy,
        lessThan(t.getTopLeft(find.text('Avvia Qwen')).dy),
      );
    });

    testWidgets('one primary button at most: with a new address, «Salva» is '
        'it and «Usa questo motore» steps back', (t) async {
      final address = TextEditingController(text: 'http://127.0.0.1:9001/v1');
      addTearDown(address.dispose);
      await pumpEnginePart(
        t,
        EngineBigCard(family: EngineFamily.custom, customAddress: address),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'ds4',
          ollamaEndpoint: 'http://127.0.0.1:9000/v1',
        ),
      );
      expect(find.byType(FilledButton), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Salva'), findsOneWidget);
      for (final engine in [
        LocalAiBackend.ds4,
        LocalAiBackend.llamacpp,
        LocalAiBackend.ollama,
      ]) {
        for (final preset in ['ds4', 'ollama']) {
          await pumpEnginePart(
            t,
            EngineBigCard(family: EngineFamily.of(engine)),
            settings: ExtendedAppSettings(aiBackendPreset: preset),
          );
          expect(
            find.byType(FilledButton).evaluate().length,
            lessThanOrEqualTo(1),
            reason: '$engine, $preset in use',
          );
        }
      }
    });

    test('a check still running when the page closes ends without touching '
        'its state', () async {
      final reachable = Completer<bool>();
      final container = ProviderContainer(
        overrides: [
          ollamaServiceFactoryProvider.overrideWithValue(
            (_) => FakeOllamaService.later(reachable.future),
          ),
        ],
      );
      final sub = container.listen(engineChecksProvider, (_, _) {});
      final run = container
          .read(engineChecksProvider.notifier)
          .run(
            LocalAiBackend.ds4,
            url: LocalAiPresets.ds4BaseUrl,
            model: 'deepseek-v4-flash',
          );
      sub.close();
      container.dispose();
      reachable.complete(false);
      await expectLater(run, completes);
    });

    group('ported', () {
      // From ai_services_tab_test.dart: 'raggiungibile ma non genera:
      // l'esito è un fallimento, in rosso'.
      testWidgets('reachable but no token: a failure, in red', (t) async {
        await pumpEnginePart(
          t,
          const EngineCardActions(engine: LocalAiBackend.ollama),
          settings: const ExtendedAppSettings(ollamaModelName: 'qwen3:32b'),
          extra: [
            ollamaServiceFactoryProvider.overrideWithValue(
              (_) => FakeOllamaService(
                reachable: true,
                generation: GenerationProbe.failed(
                  'Il backend ha rifiutato la richiesta (HTTP 500): out of '
                  'memory',
                  model: 'qwen3:32b',
                  elapsed: const Duration(seconds: 1),
                ),
              ),
            ),
          ],
        );
        await t.tap(find.byKey(const ValueKey('engine.check')));
        await t.pumpAndSettle();
        final result = t.widget<Text>(
          find.byKey(const ValueKey('engine.check.result')),
        );
        expect(result.data, contains('out of memory'));
        expect(result.style?.color, SettingsText.errorColor);
      });

      // From ai_services_tab_test.dart: 'cambiare motore a prova in corso:
      // il suo esito non finisce sotto il motore nuovo'.
      testWidgets('while it runs the button says «Provo…»; what it tested '
          'changed meanwhile, its answer is dropped', (t) async {
        final reachable = Completer<bool>();
        final c = await pumpEnginePart(
          t,
          const EngineCardActions(engine: LocalAiBackend.ollama),
          settings: const ExtendedAppSettings(ollamaModelName: 'qwen3:32b'),
          extra: [
            ollamaServiceFactoryProvider.overrideWithValue(
              (_) => FakeOllamaService.later(reachable.future),
            ),
          ],
        );
        await t.tap(find.byKey(const ValueKey('engine.check')));
        await t.pump();
        expect(find.text('Provo…'), findsOneWidget);
        await c
            .read(extendedSettingsProvider.notifier)
            .setSettings(
              c
                  .read(extendedSettingsProvider)
                  .copyWith(ollamaModelName: 'llama3.3'),
            );
        await t.pump();
        expect(find.text('Prova la connessione'), findsOneWidget);
        reachable.complete(true);
        await t.pumpAndSettle();
        expect(find.textContaining('Raggiungibile'), findsNothing);
        expect(find.textContaining('Generazione riuscita'), findsNothing);
      });

      // From ai_services_tab_test.dart: 'verso Ollama: deepseek-v4-flash non
      // è il modello, e la prova non lo chiede'.
      testWidgets('Ollama with no model: the token asks the server\'s own', (
        t,
      ) async {
        final client = FakeOllamaService(reachable: true);
        await pumpEnginePart(
          t,
          const EngineCardActions(engine: LocalAiBackend.ollama),
          settings: const ExtendedAppSettings(
            aiBackendPreset: 'ollama',
            ds4Model: 'GLM-5.3-Flash-Q2.gguf',
          ),
          extra: [
            ollamaServiceFactoryProvider.overrideWithValue((_) => client),
          ],
        );
        await t.tap(find.byKey(const ValueKey('engine.check')));
        await t.pumpAndSettle();
        expect(client.probedModels, [null]);
      });

      testWidgets('Personalizzato: the address typed is the one tested, with '
          'its own model', (t) async {
        final urls = <String>[];
        final client = FakeOllamaService(reachable: true);
        final address = TextEditingController(text: 'http://127.0.0.1:9001/v1');
        addTearDown(address.dispose);
        await pumpEnginePart(
          t,
          EngineCardActions(
            engine: LocalAiBackend.custom,
            customAddress: address,
          ),
          settings: const ExtendedAppSettings(
            aiBackendPreset: 'custom',
            ollamaEndpoint: 'http://127.0.0.1:9000/v1',
            ollamaModelName: 'qwen3:32b',
            customModelName: 'gpt-oss:20b',
          ),
          extra: [
            ollamaServiceFactoryProvider.overrideWithValue((url) {
              urls.add(url);
              return client;
            }),
          ],
        );
        await t.tap(find.byKey(const ValueKey('engine.check')));
        await t.pumpAndSettle();
        expect(urls, ['http://127.0.0.1:9001/v1']);
        expect(client.probedModels, ['gpt-oss:20b']);
      });
    });
  });
}
