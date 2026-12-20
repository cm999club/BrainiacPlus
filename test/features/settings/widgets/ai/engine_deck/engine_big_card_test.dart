import 'dart:async';

import 'package:brainiac_plus/core/services/ds4_binary_info.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/engine_profiles.dart';
import 'package:brainiac_plus/core/services/inference_telemetry_service.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:brainiac_plus/core/services/service_logo.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/glassmorphism.dart';
import 'package:brainiac_plus/core/widgets/model_logo.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/engine_controller.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_big_card.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_info.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_mark.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_card.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_warning.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../support/engine_control_fakes.dart';
import '../../../../../support/find_model_logo.dart';
import '../../../../../support/find_service_mark.dart';
import '../engine_test_harness.dart';

const _gib = 1024 * 1024 * 1024;

/// Personalizzato's mark, in the order the user named them.
const _trio = [ServiceLogo.claude, ServiceLogo.chatGpt, ServiceLogo.google];

final _qwenMetrics = InferenceTelemetryService.parse(
  'llamacpp:prompt_tokens_total 43796\n'
  'llamacpp:prompt_seconds_total 48.07\n'
  'llamacpp:tokens_predicted_total 90321\n'
  'llamacpp:tokens_predicted_seconds_total 1888.43\n',
);

const _abliteratedPath =
    '/h/ai/models/llamacpp/qwen3.8-27b-abliterated/'
    'Huihui-Qwen3.8-27B-abliterated-UD-Q5_K_XL.gguf';

/// Qwen's `/props`: the GGUF at [path]; nothing else answers.
EngineProbe _qwenHolding(String path) => EngineProbe(
  getJson: (u) async =>
      u.path == '/props' ? <String, Object?>{'model_path': path} : null,
);

Finder _card(LocalAiBackend e) => find.byKey(ValueKey('engine-big-${e.name}'));

/// The header's model line.
final _modelLine = find.byKey(const ValueKey('engine-big.model'));

void main() {
  group('EngineBigCard', () {
    testWidgets('it says who the engine is: server, address, «Come '
        'funziona», five rows', (t) async {
      await pumpEnginePart(t, const EngineBigCard(engine: LocalAiBackend.ds4));
      expect(find.text('DwarfStar (DS4)'), findsOneWidget);
      expect(
        find.text(EngineProfile.of(LocalAiBackend.ds4).server),
        findsOneWidget,
      );
      expect(find.text('http://127.0.0.1:8000'), findsOneWidget);
      expect(
        find.textContaining('Come funziona DwarfStar (DS4). '),
        findsOneWidget,
      );
      for (final row in [
        'Dove vive',
        'Architettura',
        'Velocità',
        'Avvio',
        'GPU',
      ]) {
        expect(find.text(row), findsOneWidget, reason: row);
      }
    });

    testWidgets('Ollama: one «In memoria» row per model it holds, with the '
        'model\'s logo', (t) async {
      await pumpEnginePart(
        t,
        const EngineBigCard(engine: LocalAiBackend.ollama),
        live: const EngineLive(
          up: {LocalAiBackend.ollama: true},
          ollamaLoaded: [OllamaLoadedModel('qwen3:32b', 20 << 30)],
        ),
      );
      final row = find.ancestor(
        of: find.text('qwen3:32b · 20 GB'),
        matching: find.byType(EngineFactRow),
      );
      expect(
        find.descendant(of: row, matching: find.text('In memoria')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: findModelLogo(ModelMaker.qwen)),
        findsOneWidget,
      );
    });

    testWidgets('the state: the probe, and the controller\'s activity first', (
      t,
    ) async {
      final control = FakeEngineControl()..holds['stop ds4'] = Completer();
      final c = await pumpEnginePart(
        t,
        const EngineBigCard(engine: LocalAiBackend.ds4),
        live: const EngineLive(up: {LocalAiBackend.ds4: true}),
        control: control,
      );
      expect(find.text('Acceso'), findsOneWidget);
      unawaited(
        c.read(engineControllerProvider.notifier).restart(LocalAiBackend.ds4),
      );
      await t.pump();
      expect(find.text('Riavvio…'), findsWidgets);
      expect(find.text('Acceso'), findsNothing);
      control.holds['stop ds4']!.complete((ok: true, message: 'DS4 fermato.'));
      await t.pump();
      await t.pump();
    });

    testWidgets('«In uso» and the reserve line only on the engine in use', (
      t,
    ) async {
      const s = ExtendedAppSettings(
        aiBackendPreset: 'ds4',
        aiFallbackModel: 'qwen3:32b',
      );
      await pumpEnginePart(
        t,
        const EngineBigCard(engine: LocalAiBackend.ds4),
        settings: s,
      );
      expect(find.text('In uso'), findsOneWidget);
      expect(
        find.text('Riserva: Ollama · qwen3:32b: si cambia in «Instradamento».'),
        findsOneWidget,
      );
      await pumpEnginePart(
        t,
        const EngineBigCard(engine: LocalAiBackend.ds4),
        settings: s.copyWith(aiFailoverEnabled: false),
      );
      expect(
        find.text('Nessuna riserva: si sceglie in «Instradamento».'),
        findsOneWidget,
      );
      await pumpEnginePart(
        t,
        const EngineBigCard(engine: LocalAiBackend.llamacpp),
        settings: s,
      );
      expect(find.text('In uso'), findsNothing);
      expect(find.textContaining('Riserva:'), findsNothing);
      expect(find.textContaining('Nessuna riserva'), findsNothing);
    });

    testWidgets('Personalizzato: its saved address, the address note and '
        '«Dimentica l\'indirizzo»', (t) async {
      final c = await pumpEnginePart(
        t,
        const EngineBigCard(engine: LocalAiBackend.custom),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'ollama',
          ollamaEndpoint: 'http://localhost:8080',
        ),
      );
      expect(find.text('http://localhost:8080'), findsOneWidget);
      expect(find.byType(SettingsWarning), findsOneWidget);
      await t.tap(find.text('Dimentica l\'indirizzo'));
      await t.pump();
      expect(c.read(extendedSettingsProvider).ollamaEndpoint, isNull);
    });

    testWidgets('DS4: a binary replaced under the running server is said', (
      t,
    ) async {
      await pumpEnginePart(
        t,
        const EngineBigCard(engine: LocalAiBackend.ds4),
        live: const EngineLive(up: {LocalAiBackend.ds4: true}),
        ds4Binary: const Ds4BinaryInfo(
          path: '/home/tester/ai/ds4/ds4-server',
          exists: true,
          sizeBytes: 1,
          modified: null,
          running: true,
          runningReplaced: true,
        ),
      );
      expect(
        find.byKey(const ValueKey('engine-big.ds4.replaced')),
        findsOneWidget,
      );
    });

    // Which ds4 runs is read where the app runs DS4: the binary on disk and
    // the running processes, never on a machine without ds4ctl.
    testWidgets('DS4 without ds4ctl: no word about its binary', (t) async {
      await pumpEnginePart(
        t,
        const EngineBigCard(engine: LocalAiBackend.ds4),
        live: const EngineLive(up: {LocalAiBackend.ds4: true}),
        scripts: false,
        ds4Binary: const Ds4BinaryInfo(
          path: '/home/tester/ai/ds4/ds4-server',
          exists: true,
          sizeBytes: 1,
          modified: null,
          running: true,
          runningReplaced: true,
        ),
      );
      expect(
        find.byKey(const ValueKey('engine-big.ds4.replaced')),
        findsNothing,
      );
    });

    testWidgets('the GPU note of the engine looked at, with its button', (
      t,
    ) async {
      await pumpEnginePart(
        t,
        const EngineBigCard(engine: LocalAiBackend.ds4),
        live: const EngineLive(
          up: {LocalAiBackend.ds4: false, LocalAiBackend.llamacpp: true},
        ),
      );
      expect(find.text('Ferma Qwen'), findsOneWidget);
    });

    testWidgets('the service\'s logo at 40 px; Personalizzato\'s three', (
      t,
    ) async {
      await pumpEnginePart(t, const EngineBigCard(engine: LocalAiBackend.ds4));
      expect(
        findServiceMark([ServiceLogo.dwarfStar], size: 40),
        findsOneWidget,
      );
      await pumpEnginePart(
        t,
        const EngineBigCard(engine: LocalAiBackend.custom),
      );
      expect(findServiceMark(_trio, size: 40), findsOneWidget);
    });

    testWidgets('Personalizzato looked at, not in use: its saved address is '
        'asked, and its state said', (t) async {
      await pumpEnginePart(
        t,
        const EngineBigCard(engine: LocalAiBackend.custom),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'ds4',
          ollamaEndpoint: 'http://127.0.0.1:9000/v1',
        ),
        probe: EngineProbe(
          getJson: (u) async =>
              u.port == 9000 ? <String, Object?>{'data': []} : null,
        ),
      );
      await t.pump();
      expect(find.text('Acceso'), findsOneWidget);
      // With no address: nothing to ask, and no pill.
      await pumpEnginePart(
        t,
        const EngineBigCard(engine: LocalAiBackend.custom),
        settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
      );
      expect(find.text('nessun indirizzo salvato'), findsOneWidget);
      expect(find.text('Acceso'), findsNothing);
      expect(find.text('Spento'), findsNothing);
      expect(find.text('Controllo…'), findsNothing);
    });

    testWidgets('the heading takes the focus it is given', (t) async {
      final heading = FocusNode();
      addTearDown(heading.dispose);
      await pumpEnginePart(
        t,
        EngineBigCard(engine: LocalAiBackend.ds4, headingFocus: heading),
      );
      heading.requestFocus();
      await t.pump();
      expect(heading.hasPrimaryFocus, isTrue);
      expect(
        find.ancestor(
          of: find.byWidgetPredicate(
            (w) => w is Focus && w.focusNode == heading,
          ),
          matching: _card(LocalAiBackend.ds4),
        ),
        findsOneWidget,
      );
    });

    group('ported from the tiles', () {
      // 'con il testo grande: la colonna delle etichette cresce col testo'.
      testWidgets('the label column grows with the text', (t) async {
        Future<double> labelColumn(double scale) async {
          t.platformDispatcher.textScaleFactorTestValue = scale;
          await pumpEnginePart(
            t,
            const EngineBigCard(engine: LocalAiBackend.llamacpp),
          );
          return t
              .getSize(
                find
                    .ancestor(
                      of: find.text('Architettura'),
                      matching: find.byType(SizedBox),
                    )
                    .first,
              )
              .width;
        }

        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        final normal = await labelColumn(1);
        final large = await labelColumn(1.3);
        expect(large, moreOrLessEquals(normal * 1.3));
      });

      // 'four engines, each saying where its model lives and how it
      // computes'.
      testWidgets('each engine says where its model lives and how it '
          'computes', (t) async {
        for (final e in LocalAiBackend.values) {
          await pumpEnginePart(t, EngineBigCard(engine: e));
          final profile = EngineProfile.of(e);
          final facts = {
            for (final r in t.widgetList<EngineFactRow>(
              find.byType(EngineFactRow),
            ))
              r.label: r.value,
          };
          expect(facts['Dove vive'], profile.home, reason: e.name);
          expect(facts['Architettura'], profile.architecture, reason: e.name);
          expect(facts['Avvio'], profile.startCost, reason: e.name);
        }
      });

      // Review UX-4 / F2: the card offered «Avvia Ollama» under «Spento»
      // and said «Avvio: Sempre acceso».
      testWidgets('Ollama stopped: its «Avvio» line does not say it is '
          'always on', (t) async {
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.ollama),
          settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
        );
        expect(find.text('Avvia Ollama'), findsOneWidget);
        final start = t
            .widgetList<EngineFactRow>(find.byType(EngineFactRow))
            .firstWhere((r) => r.label == 'Avvio')
            .value;
        expect(start, isNot(contains('acceso')));
        expect(start, 'Pochi secondi; carica il modello al primo messaggio');
      });

      testWidgets('Qwen\'s speed is live from its metrics, and says so', (
        t,
      ) async {
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.llamacpp),
          live: EngineLive(
            up: const {LocalAiBackend.llamacpp: true},
            qwen: _qwenMetrics,
          ),
        );
        expect(find.text('media 48 tok/s · lettura 911 tok/s'), findsOneWidget);
        expect(find.text('dal vivo'), findsOneWidget);
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.ds4),
        );
        expect(
          find.text('~2,4 tok/s (misurato con DeepSeek V4 Flash)'),
          findsOneWidget,
        );
        expect(find.text('dal vivo'), findsNothing);
      });

      testWidgets('Qwen off: its GPU and speed rows are the saved GGUF\'s', (
        t,
      ) async {
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.llamacpp),
          settings: const ExtendedAppSettings(
            aiBackendPreset: 'llamacpp',
            qwenModel: 'abliterated',
          ),
          live: const EngineLive(up: {LocalAiBackend.ollama: true}),
        );
        expect(find.text('~26,8 GB con 64k di contesto'), findsOneWidget);
        expect(
          find.text('47–59 tok/s (misurato il 20 novembre)'),
          findsOneWidget,
        );
      });

      testWidgets('Qwen up with nothing measured yet: its speed row is the '
          'measurement of the GGUF it holds, not of the saved one', (t) async {
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.llamacpp),
          live: const EngineLive(up: {LocalAiBackend.llamacpp: true}),
          probe: _qwenHolding(_abliteratedPath),
        );
        await t.pump();
        expect(
          find.text('47–59 tok/s (misurato il 20 novembre)'),
          findsOneWidget,
        );
      });

      testWidgets('Qwen up: its GPU row and DS4\'s GPU note say what the GGUF '
          'it holds takes, not the saved one', (t) async {
        const live = EngineLive(
          up: {LocalAiBackend.ollama: true, LocalAiBackend.llamacpp: true},
        );
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.llamacpp),
          live: live,
          probe: _qwenHolding(_abliteratedPath),
        );
        await t.pump();
        expect(find.text('~26,8 GB con 64k di contesto'), findsOneWidget);
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.ds4),
          live: live,
          probe: _qwenHolding(_abliteratedPath),
        );
        await t.pump();
        expect(
          find.text('Qwen tiene ~26,8 GB della GPU: DS4 non ci starebbe.'),
          findsOneWidget,
        );
      });

      // 'beside abliterated, a 5 GiB Ollama model keeps Qwen off'.
      testWidgets('the GPU note of the engine looked at: a 5 GiB Ollama model '
          'beside abliterated', (t) async {
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.llamacpp),
          settings: const ExtendedAppSettings(
            aiBackendPreset: 'ollama',
            qwenModel: 'abliterated',
          ),
          live: const EngineLive(
            up: {LocalAiBackend.ollama: true},
            ollamaLoaded: [OllamaLoadedModel('gemma3:12b', 5 * _gib)],
          ),
        );
        expect(find.text('Togli gemma3:12b da Ollama'), findsOneWidget);
      });

      // Ollama's GPU note says only where Ollama is in use: beside a
      // running Qwen is this machine's normal state.
      testWidgets('Ollama beside a running Qwen: its note only when in use', (
        t,
      ) async {
        const live = EngineLive(
          up: {LocalAiBackend.ollama: true, LocalAiBackend.llamacpp: true},
        );
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.ollama),
          settings: const ExtendedAppSettings(aiBackendPreset: 'llamacpp'),
          live: live,
        );
        expect(find.text('Ferma Qwen'), findsNothing);
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.ollama),
          settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
          live: live,
        );
        expect(find.text('Ferma Qwen'), findsOneWidget);
      });

      // The note keeps the last word of a free, also once its block is gone.
      testWidgets('the GPU note\'s outcome stays under it', (t) async {
        final control = FakeEngineControl()
          ..answers['free unloadOllama gemma3:12b'] = (
            ok: true,
            message: 'Ollama ha tolto gemma3:12b dalla GPU.',
          );
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.llamacpp),
          settings: const ExtendedAppSettings(qwenModel: 'abliterated'),
          live: const EngineLive(
            up: {LocalAiBackend.ollama: true},
            ollamaLoaded: [OllamaLoadedModel('gemma3:12b', 5 * _gib)],
          ),
          control: control,
        );
        await t.tap(find.text('Togli gemma3:12b da Ollama'));
        await t.pumpAndSettle();
        expect(control.calls, ['free unloadOllama gemma3:12b']);
        expect(
          find.text('Ollama ha tolto gemma3:12b dalla GPU.'),
          findsOneWidget,
        );
      });

      // 'the tiles use the names of the rest of the tab, in Italian, without
      // implementation words', and the hero's 'personalizzato: il titolo
      // dice il nome della scheda, in italiano'.
      testWidgets('the card uses the names of the rest of the tab, in '
          'Italian, without implementation words', (t) async {
        for (final e in LocalAiBackend.values) {
          await pumpEnginePart(
            t,
            EngineBigCard(engine: e),
            settings: const ExtendedAppSettings(
              aiBackendPreset: 'custom',
              ollamaEndpoint: 'http://127.0.0.1:9000',
            ),
          );
          expect(
            find.text(LocalAiPresets.label(e)),
            findsOneWidget,
            reason: e.name,
          );
          expect(find.text('DeepSeek DS4'), findsNothing);
          expect(find.text('Custom'), findsNothing);
          final texts = t
              .widgetList<Text>(
                find.descendant(of: _card(e), matching: find.byType(Text)),
              )
              .map((w) => w.data ?? w.textSpan?.toPlainText() ?? '');
          for (final text in texts) {
            expect(text, isNot(matches(RegExp(r'demone'))), reason: text);
          }
        }
      });

      // 'at 2,0 and $width px the header does not overflow', and the hero's
      // 'custom at 2,0 and 800 px: the header does not overflow'.
      testWidgets('at 2,0 and 800 px the header does not overflow', (t) async {
        t.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        for (final e in LocalAiBackend.values) {
          await pumpEnginePart(
            t,
            EngineBigCard(engine: e),
            settings: ExtendedAppSettings(
              aiBackendPreset: e.name,
              customModelName: 'foo-bar',
              ollamaEndpoint: 'http://127.0.0.1:9000/v1',
            ),
            size: const Size(800, 3000),
          );
          expect(t.takeException(), isNull, reason: e.name);
        }
        expect(findServiceMark(_trio, size: 40), findsOneWidget);
      });

      testWidgets('the logos add nothing a screen reader reads', (t) async {
        final semantics = t.ensureSemantics();
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.custom),
          settings: const ExtendedAppSettings(
            aiBackendPreset: 'custom',
            ollamaEndpoint: 'http://127.0.0.1:9000/v1',
          ),
          live: const EngineLive(up: {LocalAiBackend.custom: true}),
        );
        expect(findServiceMark(_trio, size: 40), findsOneWidget);
        expect(
          find.semantics.byPredicate(
            (n) => n.getSemanticsData().flagsCollection.isImage,
          ),
          findsNothing,
        );
        expect(
          find.semantics.byPredicate(
            (n) => RegExp('Claude|ChatGPT|Google').hasMatch(n.label),
          ),
          findsNothing,
        );
        semantics.dispose();
      });

      // The three of '«Modello» e «In memoria»: il logo del modello accanto
      // al nome'; the «In memoria» one is Step 1's.
      testWidgets('the model line carries the model\'s logo in place of the '
          'brain', (t) async {
        for (final (engine, maker) in [
          (LocalAiBackend.ollama, ModelMaker.qwen),
          (LocalAiBackend.custom, ModelMaker.qwen),
          (LocalAiBackend.llamacpp, ModelMaker.qwen),
          (LocalAiBackend.ds4, ModelMaker.deepseek),
        ]) {
          await pumpEnginePart(
            t,
            EngineBigCard(engine: engine),
            settings: const ExtendedAppSettings(
              ollamaModelName: 'qwen3:32b',
              customModelName: 'qwen3:32b',
            ),
          );
          expect(
            find.descendant(
              of: _modelLine,
              matching: findModelLogo(maker, size: 14),
            ),
            findsOneWidget,
            reason: engine.name,
          );
          expect(
            find.descendant(
              of: _modelLine,
              matching: find.byIcon(AppIcons.brain),
            ),
            findsNothing,
            reason: engine.name,
          );
        }
      });

      testWidgets('a model with no known maker keeps the brain', (t) async {
        for (final e in [LocalAiBackend.ollama, LocalAiBackend.custom]) {
          await pumpEnginePart(
            t,
            EngineBigCard(engine: e),
            settings: const ExtendedAppSettings(
              ollamaModelName: 'foo-bar',
              customModelName: 'foo-bar',
            ),
          );
          expect(
            find.descendant(of: _modelLine, matching: find.byType(ModelLogo)),
            findsNothing,
            reason: e.name,
          );
          expect(
            find.descendant(
              of: _modelLine,
              matching: find.byIcon(AppIcons.brain),
            ),
            findsOneWidget,
            reason: e.name,
          );
        }
      });

      testWidgets('«In memoria» without a known maker keeps the memory icon', (
        t,
      ) async {
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.ollama),
          live: const EngineLive(
            up: {LocalAiBackend.ollama: true},
            ollamaLoaded: [
              OllamaLoadedModel('gemma3:12b', 5 * _gib),
              OllamaLoadedModel('foo:1b', 1 * _gib),
            ],
          ),
        );
        expect(findModelLogo(ModelMaker.google, size: 13), findsOneWidget);
        expect(find.byIcon(AppIcons.memory), findsOneWidget);
      });
    });

    group('ported from the in-use card', () {
      // 'the hero is the emphasised settings card, inset like the rest'.
      testWidgets('the big card is the emphasised settings card', (t) async {
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.ollama),
        );
        expect(find.byType(GlassCard), findsNothing);
        final card = _card(LocalAiBackend.ollama);
        expect(t.widget<SettingsCard>(card).emphasis, isTrue);
        final mark = find.byType(EngineMark);
        expect(
          t.getTopLeft(mark).dx - t.getTopLeft(card).dx,
          moreOrLessEquals(16, epsilon: 1),
        );
        expect(
          t.getTopLeft(find.text('Ollama').first).dx,
          moreOrLessEquals(t.getTopRight(mark).dx, epsilon: 0.5),
        );
      });

      testWidgets('il modello e l\'indirizzo stanno su due righe loro', (
        t,
      ) async {
        const model = 'bartowski/Mistral-Small-24B-Instruct-2501-GGUF:Q4_K_M';
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.ollama),
          settings: const ExtendedAppSettings(
            aiBackendPreset: 'ollama',
            ollamaModelName: model,
          ),
        );
        // The header's line; the menu of the model section says it too.
        final name = find.descendant(
          of: _modelLine,
          matching: find.text(model),
        );
        expect(find.text('http://127.0.0.1:11434'), findsOneWidget);
        expect(find.textContaining(' · http'), findsNothing);
        expect(name, findsOneWidget);
        expect(t.widget<Text>(name).maxLines, 1);
        expect(
          t
              .widget<Tooltip>(
                find.ancestor(of: name, matching: find.byType(Tooltip)),
              )
              .message,
          model,
        );
        expect(
          t.getTopLeft(find.text('http://127.0.0.1:11434')).dy,
          greaterThan(t.getBottomLeft(name).dy - 1),
        );
      });

      testWidgets('nessun modello scelto, detto in italiano', (t) async {
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.ollama),
          settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
        );
        expect(find.text('nessun modello scelto'), findsOneWidget);
        expect(find.textContaining('no model selected'), findsNothing);
      });

      testWidgets('the four engines\' logos: Qwen keeps Qwen\'s, DS4 '
          'DwarfStar\'s symbol, Ollama the llama, Personalizzato the three', (
        t,
      ) async {
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.llamacpp),
        );
        expect(findModelLogo(ModelMaker.qwen, size: 40), findsOneWidget);
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.ds4),
        );
        expect(
          findServiceMark([ServiceLogo.dwarfStar], size: 40),
          findsOneWidget,
        );
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.ollama),
          settings: const ExtendedAppSettings(ollamaModelName: 'gemma3:12b'),
        );
        expect(findServiceMark([ServiceLogo.ollama], size: 40), findsOneWidget);
        expect(
          find.descendant(
            of: _modelLine,
            matching: findModelLogo(ModelMaker.google, size: 14),
          ),
          findsOneWidget,
        );
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.custom),
          settings: const ExtendedAppSettings(customModelName: 'foo-bar'),
        );
        expect(findServiceMark(_trio, size: 40), findsOneWidget);
        expect(
          find.descendant(of: _modelLine, matching: find.byType(ModelLogo)),
          findsNothing,
        );
      });

      // A model with no known maker, or none, keeps the brain in the logo's
      // place: drawing nothing put its name 20 px left of a known one's.
      testWidgets('the model line starts in one place for every model', (
        t,
      ) async {
        Future<double> nameStart(String? model, String shown) async {
          await pumpEnginePart(
            t,
            const EngineBigCard(engine: LocalAiBackend.custom),
            settings: ExtendedAppSettings(
              aiBackendPreset: 'custom',
              customModelName: model,
              ollamaEndpoint: 'http://127.0.0.1:9000/v1',
            ),
          );
          return t
                  .getTopLeft(
                    find.descendant(of: _modelLine, matching: find.text(shown)),
                  )
                  .dx -
              t.getTopLeft(_modelLine).dx;
        }

        final known = await nameStart('gemma3:12b', 'gemma3:12b');
        expect(known, greaterThan(0));
        expect(await nameStart('foo-bar', 'foo-bar'), known);
        expect(await nameStart(null, 'nessun modello scelto'), known);
      });

      testWidgets('the «Riserva» line carries the reserve model\'s logo in '
          'its icon slot', (t) async {
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.llamacpp),
          settings: const ExtendedAppSettings(
            aiBackendPreset: 'llamacpp',
            aiFallbackModel: 'gemma3:12b',
          ),
        );
        final line = find
            .ancestor(
              of: find.textContaining('Riserva: '),
              matching: find.byType(Row),
            )
            .first;
        expect(
          find.descendant(
            of: line,
            matching: findModelLogo(ModelMaker.google, size: 14),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: line, matching: find.byIcon(AppIcons.route)),
          findsNothing,
        );
      });

      testWidgets('without a reserve the line keeps its route icon', (t) async {
        for (final (settings, said) in [
          (
            const ExtendedAppSettings(
              aiBackendPreset: 'llamacpp',
              aiFailoverEnabled: false,
            ),
            'Nessuna riserva: si sceglie in «Instradamento».',
          ),
          (
            const ExtendedAppSettings(
              aiBackendPreset: 'custom',
              ollamaEndpoint: 'http://127.0.0.1:9000/v1',
            ),
            'Nessuna riserva: hai chiesto questo server.',
          ),
        ]) {
          await pumpEnginePart(
            t,
            EngineBigCard(
              engine: LocalAiPresets.parse(settings.aiBackendPreset),
            ),
            settings: settings,
          );
          final line = find
              .ancestor(of: find.text(said), matching: find.byType(Row))
              .first;
          expect(
            find.descendant(of: line, matching: find.byIcon(AppIcons.route)),
            findsOneWidget,
            reason: said,
          );
          expect(
            find.descendant(of: line, matching: find.byType(ModelLogo)),
            findsNothing,
            reason: said,
          );
        }
      });

      testWidgets("abliterated chosen: huihui-ai on the card's Qwen", (
        t,
      ) async {
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.llamacpp),
          settings: const ExtendedAppSettings(qwenModel: 'abliterated'),
        );
        expect(
          findModelLogo(ModelMaker.qwen, badge: ModelMaker.huihui, size: 40),
          findsOneWidget,
        );
      });

      testWidgets('DS4 holding another model than the chosen one (started '
          'from a terminal): the header names it, with its logo', (t) async {
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.ds4),
          live: const EngineLive(up: {LocalAiBackend.ds4: true}),
          ds4Loaded: (id: 'glm-5.3-flash', name: 'GLM 5.3 Flash'),
        );
        await t.pump();
        expect(
          find.descendant(of: _modelLine, matching: find.text('glm-5.3-flash')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: _modelLine,
            matching: find.text('deepseek-v4-flash'),
          ),
          findsNothing,
        );
        expect(
          findServiceMark([ServiceLogo.dwarfStar], size: 40),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: _modelLine,
            matching: findModelLogo(ModelMaker.zai, size: 14),
          ),
          findsOneWidget,
        );
      });

      testWidgets('the name is a heading for Orca', (t) async {
        final semantics = t.ensureSemantics();
        await pumpEnginePart(
          t,
          const EngineBigCard(engine: LocalAiBackend.ds4),
          settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
          live: const EngineLive(up: {LocalAiBackend.ds4: true}),
        );
        expect(
          t.getSemantics(find.text('DwarfStar (DS4)')),
          isSemantics(label: 'DwarfStar (DS4)', isHeader: true),
        );
        semantics.dispose();
      });
    });
  });
}
