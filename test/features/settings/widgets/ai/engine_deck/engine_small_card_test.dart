import 'dart:async';

import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:brainiac_plus/core/services/service_logo.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/widgets/model_logo.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/engine_controller.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_small_card.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_state.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_mark.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/gpu_block_note.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:brainiac_plus/features/settings/widgets/status_pill.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../support/engine_control_fakes.dart';
import '../../../../../support/find_model_logo.dart';
import '../../../../../support/find_service_mark.dart';
import '../../../../../support/find_tooltip.dart';
import '../engine_test_harness.dart';

const _gib = 1024 * 1024 * 1024;

/// Personalizzato's mark, in the order the user named them.
const _trio = [ServiceLogo.claude, ServiceLogo.chatGpt, ServiceLogo.google];

Finder _card(LocalAiBackend e) =>
    find.byKey(ValueKey('engine-small-${e.name}'));

Finder _name(LocalAiBackend e) =>
    find.descendant(of: _card(e), matching: find.text(LocalAiPresets.label(e)));

/// The logo of the card's title, 20 px: the watermark draws another, far
/// bigger, behind the card.
final _titleMark = find.byWidgetPredicate(
  (w) => w is EngineMark && w.size == 20,
  description: 'EngineMark of 20 px',
);

/// A [ModelLogo] of [size], whoever made the model.
Finder _logoOfSize(double size) =>
    find.byWidgetPredicate((w) => w is ModelLogo && w.size == size);

void main() {
  group('EngineSmallCard', () {
    testWidgets('logo, name, state, the model in one line, «In uso»', (
      t,
    ) async {
      await pumpEnginePart(
        t,
        EngineSmallCard(engine: LocalAiBackend.ds4, onWatch: () {}),
        settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
        live: const EngineLive(up: {LocalAiBackend.ds4: true}),
      );
      expect(
        findServiceMark([ServiceLogo.dwarfStar], size: 20),
        findsOneWidget,
      );
      expect(find.text('DwarfStar (DS4)'), findsOneWidget);
      expect(find.text('Acceso'), findsOneWidget);
      expect(find.text('In uso'), findsOneWidget);
      expect(find.text('deepseek-v4-flash'), findsOneWidget);
    });

    testWidgets('a tap asks to watch it, and leaves the engine in use alone', (
      t,
    ) async {
      var watched = 0;
      final c = await pumpEnginePart(
        t,
        EngineSmallCard(
          engine: LocalAiBackend.llamacpp,
          onWatch: () => watched++,
        ),
        settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
      );
      await t.tap(find.byKey(const ValueKey('engine-small-llamacpp')));
      expect(watched, 1);
      expect(c.read(extendedSettingsProvider).aiBackendPreset, 'ds4');
    });

    testWidgets('Orca hears «<nome>, <stato>[, in uso]»', (t) async {
      final semantics = t.ensureSemantics();
      await pumpEnginePart(
        t,
        EngineSmallCard(engine: LocalAiBackend.ds4, onWatch: () {}),
        settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
        live: const EngineLive(up: {LocalAiBackend.ds4: true}),
      );
      expect(
        find.bySemanticsLabel('DwarfStar (DS4), acceso, in uso'),
        findsOneWidget,
      );
      // One button Orca can press: the InkWell's own node is under it.
      expect(
        t.getSemantics(
          find.bySemanticsLabel('DwarfStar (DS4), acceso, in uso'),
        ),
        isSemantics(isButton: true, isFocusable: true, hasTapAction: true),
      );
      semantics.dispose();
    });

    testWidgets('the urgent action only, outside the tappable part: «Ferma '
        'Qwen» on DS4\'s card while Qwen holds the GPU', (t) async {
      var watched = 0;
      final control = FakeEngineControl();
      await pumpEnginePart(
        t,
        EngineSmallCard(engine: LocalAiBackend.ds4, onWatch: () => watched++),
        settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
        live: const EngineLive(
          up: {LocalAiBackend.ds4: false, LocalAiBackend.llamacpp: true},
        ),
        control: control,
      );
      expect(find.byType(SettingsAction), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('engine-small-ds4')),
          matching: find.text('Ferma Qwen'),
        ),
        findsNothing,
      );
      await t.tap(find.text('Ferma Qwen'));
      await t.pumpAndSettle();
      // Two expects, not a record: a record compares its lists by identity.
      expect(control.calls, ['stop llamacpp']);
      expect(watched, 0);
    });

    testWidgets('Ollama beside a running Qwen: no note unless Ollama is in '
        'use', (t) async {
      const live = EngineLive(
        up: {LocalAiBackend.ollama: true, LocalAiBackend.llamacpp: true},
      );
      await pumpEnginePart(
        t,
        EngineSmallCard(engine: LocalAiBackend.ollama, onWatch: () {}),
        settings: const ExtendedAppSettings(aiBackendPreset: 'llamacpp'),
        live: live,
      );
      expect(find.byType(GpuBlockNote), findsNothing);
      await pumpEnginePart(
        t,
        EngineSmallCard(engine: LocalAiBackend.ollama, onWatch: () {}),
        settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
        live: live,
      );
      expect(find.byType(GpuBlockNote), findsOneWidget);
    });

    testWidgets('a restart by the controller reads «Riavvio…» here too', (
      t,
    ) async {
      final control = FakeEngineControl()..holds['stop ds4'] = Completer();
      final c = await pumpEnginePart(
        t,
        EngineSmallCard(engine: LocalAiBackend.ds4, onWatch: () {}),
        live: const EngineLive(up: {LocalAiBackend.ds4: true}),
        control: control,
      );
      unawaited(
        c.read(engineControllerProvider.notifier).restart(LocalAiBackend.ds4),
      );
      await t.pump();
      expect(find.text('Riavvio…'), findsOneWidget);
      control.holds['stop ds4']!.complete((ok: true, message: 'DS4 fermato.'));
      await t.pump();
      await t.pump();
    });

    testWidgets('Personalizzato: its three logos, and no state while not '
        'probed', (t) async {
      final semantics = t.ensureSemantics();
      await pumpEnginePart(
        t,
        EngineSmallCard(engine: LocalAiBackend.custom, onWatch: () {}),
        settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
      );
      expect(findServiceMark(_trio, size: 20), findsOneWidget);
      expect(find.byType(StatusPill), findsNothing);
      expect(
        find.bySemanticsLabel('Personalizzato, non controllato'),
        findsOneWidget,
      );
      semantics.dispose();
    });

    // Ported from engine_picker_test.dart: 'il nome del motore va a capo
    // invece di troncarsi' and 'at 1,3 and 700 px every engine name stays
    // whole'. The test font draws every glyph one em wide: at 1,3 no name
    // of two words fits two lines of a 160 px card, so the card is 260 px,
    // the narrowest where «Qwen (llama.cpp)» fits them in that font.
    testWidgets('a long engine name wraps, never cut', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpEnginePart(
        t,
        Column(
          children: [
            for (final e in LocalAiBackend.values)
              SizedBox(
                width: 260,
                child: EngineSmallCard(engine: e, onWatch: () {}),
              ),
          ],
        ),
        settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
        size: const Size(1280, 2400),
      );
      expect(t.takeException(), isNull);
      for (final e in LocalAiBackend.values) {
        final name = t.renderObject<RenderParagraph>(_name(e));
        expect(name.didExceedMaxLines, isFalse, reason: e.name);
      }
      // «Qwen (llama.cpp)» took its second line: it wraps, it is not cut.
      expect(
        t.getSize(_name(LocalAiBackend.llamacpp)).height,
        greaterThan(t.getSize(_name(LocalAiBackend.ollama)).height),
      );
    });

    // Ported from engine_picker_test.dart: 'a tile\'s old message clears
    // when a new free starts'.
    testWidgets('the urgent action\'s old message clears when a new free '
        'starts', (t) async {
      final control = FakeEngineControl();
      await pumpEnginePart(
        t,
        EngineSmallCard(engine: LocalAiBackend.ds4, onWatch: () {}),
        settings: const ExtendedAppSettings(aiBackendPreset: 'llamacpp'),
        live: const EngineLive(
          up: {LocalAiBackend.ds4: false, LocalAiBackend.llamacpp: true},
        ),
        control: control,
      );
      // No work on Qwen: «Ferma Qwen» stops it at once.
      Future<void> stopQwen() => t.tap(find.text('Ferma Qwen'));

      control.answers['stop llamacpp'] = (ok: true, message: 'fatto 1');
      await stopQwen();
      await t.pumpAndSettle();
      expect(find.text('fatto 1'), findsOneWidget);

      control.holds['stop llamacpp'] = Completer();
      await stopQwen();
      await t.pump();
      await t.pump();
      expect(find.text('fatto 1'), findsNothing);
      expect(control.calls, ['stop llamacpp', 'stop llamacpp']);

      control.holds['stop llamacpp']!.complete((ok: true, message: 'fatto 2'));
      await t.pumpAndSettle();
      expect(find.text('fatto 2'), findsOneWidget);
    });

    // Ported from engine_picker_test.dart: 'a big Ollama model blocks Qwen:
    // one tap unloads it, no question asked'.
    testWidgets('on Qwen\'s card, «Togli <model> da Ollama» unloads it at '
        'once', (t) async {
      final control = FakeEngineControl();
      await pumpEnginePart(
        t,
        EngineSmallCard(engine: LocalAiBackend.llamacpp, onWatch: () {}),
        settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
        live: const EngineLive(
          up: {LocalAiBackend.ollama: true},
          ollamaLoaded: [OllamaLoadedModel('qwen3:32b', 20 * _gib)],
        ),
        control: control,
      );
      await t.tap(find.text('Togli qwen3:32b da Ollama'));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(control.calls, ['free unloadOllama qwen3:32b']);
    });

    // Ported from engine_picker_test.dart: 'each tile shows its service\'s
    // official logo; Qwen keeps Qwen\'s'.
    testWidgets('each small card shows its service\'s logo at 20; Qwen keeps '
        'Qwen\'s', (t) async {
      for (final (engine, logos) in [
        (LocalAiBackend.ollama, [ServiceLogo.ollama]),
        (LocalAiBackend.ds4, [ServiceLogo.dwarfStar]),
        (LocalAiBackend.custom, _trio),
      ]) {
        await pumpEnginePart(
          t,
          EngineSmallCard(engine: engine, onWatch: () {}),
          settings: const ExtendedAppSettings(aiBackendPreset: 'llamacpp'),
        );
        expect(
          findServiceMark(logos, size: 20),
          findsOneWidget,
          reason: engine.name,
        );
        // Not the model's: that one is on the model line, at 13 px.
        expect(_logoOfSize(20), findsNothing, reason: engine.name);
      }
      await pumpEnginePart(
        t,
        EngineSmallCard(engine: LocalAiBackend.llamacpp, onWatch: () {}),
      );
      expect(findModelLogo(ModelMaker.qwen, size: 20), findsOneWidget);
    });

    group('the model line', () {
      // Ported from engine_picker_test.dart: 'the DS4 tile shows the model
      // chosen in its menu, with its maker\'s logo'.
      testWidgets('the DS4 card shows the model chosen in its menu, with its '
          'maker\'s logo', (t) async {
        await pumpEnginePart(
          t,
          EngineSmallCard(engine: LocalAiBackend.ds4, onWatch: () {}),
          settings: const ExtendedAppSettings(
            aiBackendPreset: 'llamacpp',
            ds4Model: 'GLM-5.3-Flash-Q2.gguf',
          ),
        );
        expect(find.text('glm-5.3-flash'), findsOneWidget);
        expect(
          findServiceMark([ServiceLogo.dwarfStar], size: 20),
          findsOneWidget,
        );
        expect(findModelLogo(ModelMaker.zai, size: 13), findsOneWidget);
      });

      // Ported from engine_picker_test.dart: 'DS4 up holding another model:
      // its tile names that one, with its logo'.
      testWidgets('DS4 up holding another model: its card names that one, '
          'with its logo', (t) async {
        await pumpEnginePart(
          t,
          EngineSmallCard(engine: LocalAiBackend.ds4, onWatch: () {}),
          live: const EngineLive(up: {LocalAiBackend.ds4: true}),
          ds4Loaded: (id: 'glm-5.3-flash', name: 'GLM 5.3 Flash'),
        );
        await t.pump();
        expect(find.text('glm-5.3-flash'), findsOneWidget);
        expect(findModelLogo(ModelMaker.zai, size: 13), findsOneWidget);
      });

      // Ported from engine_picker_test.dart: 'a model with no known maker
      // leaves its tile as it was'.
      testWidgets('a model with no known maker leaves its card as it was', (
        t,
      ) async {
        const odd = ExtendedAppSettings(
          aiBackendPreset: 'llamacpp',
          ollamaModelName: 'foo-bar',
          customModelName: 'foo-bar',
        );
        for (final (engine, logos) in [
          (LocalAiBackend.ollama, [ServiceLogo.ollama]),
          (LocalAiBackend.custom, _trio),
        ]) {
          await pumpEnginePart(
            t,
            EngineSmallCard(engine: engine, onWatch: () {}),
            settings: odd,
          );
          expect(find.text('foo-bar'), findsOneWidget, reason: engine.name);
          // The engine's logo is its service's, whatever model it runs, and
          // the model line keeps the brain.
          expect(findServiceMark(logos, size: 20), findsOneWidget);
          expect(_logoOfSize(13), findsNothing, reason: engine.name);
          expect(find.byIcon(AppIcons.brain), findsOneWidget);
        }
      });

      // Ported from engine_picker_test.dart: 'the GGUF Qwen holds puts its
      // badge, before the saved one'. No logo carries a badge below 24 px
      // (kModelLogoBadgeMinSize), and the small card's are 20 and 13: the
      // model line names the GGUF Qwen holds instead.
      testWidgets('the GGUF Qwen holds names its model line, before the '
          'saved one', (t) async {
        await pumpEnginePart(
          t,
          EngineSmallCard(engine: LocalAiBackend.llamacpp, onWatch: () {}),
          live: const EngineLive(up: {LocalAiBackend.llamacpp: true}),
          probe: EngineProbe(
            getJson: (u) async => u.path == '/props'
                ? <String, Object?>{
                    'model_path':
                        '/home/u/ai/models/llamacpp/qwen3.8-27b-abliterated/'
                        'Huihui-Qwen3.8-27B-abliterated-UD-Q5_K_XL.gguf',
                  }
                : null,
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Abliterated'), findsOneWidget);
        expect(find.text('Normale'), findsNothing);
        expect(findModelLogo(ModelMaker.qwen, size: 13), findsOneWidget);
      });

      // Ported from engine_picker_test.dart: 'a long model id still fits a
      // narrow tile'.
      testWidgets('a long model id is cut with «…», whole in its tooltip', (
        t,
      ) async {
        const id = 'hf.co/unsloth/Qwen3-30B-A3B-Instruct-2507-GGUF:UD-Q4_K_XL';
        await pumpEnginePart(
          t,
          SizedBox(
            width: 200,
            child: EngineSmallCard(
              engine: LocalAiBackend.ollama,
              onWatch: () {},
            ),
          ),
          settings: const ExtendedAppSettings(
            aiBackendPreset: 'ollama',
            ollamaModelName: id,
          ),
        );
        expect(t.takeException(), isNull);
        final line = find.text(id);
        expect(t.widget<Text>(line).maxLines, 1);
        expect(t.widget<Text>(line).overflow, TextOverflow.ellipsis);
        expect(t.renderObject<RenderParagraph>(line).didExceedMaxLines, isTrue);
        expect(findTooltip(id), findsOneWidget);
        // The model's logo, on its line; the name has Ollama's llama.
        expect(findModelLogo(ModelMaker.qwen, size: 13), findsOneWidget);
      });

      testWidgets('nessun modello scelto: said, with the brain', (t) async {
        await pumpEnginePart(
          t,
          EngineSmallCard(engine: LocalAiBackend.custom, onWatch: () {}),
        );
        expect(find.text('nessun modello scelto'), findsOneWidget);
        expect(find.byIcon(AppIcons.brain), findsOneWidget);
      });
    });

    // Ported from engine_picker_test.dart: 'with twice the text, a mark that
    // shows keeps its size, and nothing overflows'.
    testWidgets('with twice the text, a mark keeps its size, and nothing '
        'overflows', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpEnginePart(
        t,
        Column(
          children: [
            for (final e in LocalAiBackend.values)
              SizedBox(
                width: 260,
                child: EngineSmallCard(engine: e, onWatch: () {}),
              ),
          ],
        ),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'ollama',
          ollamaModelName: 'hf.co/unsloth/Qwen3-30B-A3B-Instruct-2507-GGUF',
        ),
        live: const EngineLive(
          up: {LocalAiBackend.ollama: true, LocalAiBackend.llamacpp: true},
        ),
        size: const Size(1280, 3000),
      );
      expect(t.takeException(), isNull);
      expect(_titleMark, findsNWidgets(4));
      for (final e in _titleMark.evaluate()) {
        final mark = e.widget as EngineMark;
        // 20 px high, as wide as its logos, and its 8 px gap.
        expect(
          t.getSize(find.byWidget(mark)),
          Size(EngineMark.widthOf(mark.engine, size: 20) + 8, 20),
          reason: mark.engine.name,
        );
      }
    });

    // Ported from engine_picker_test.dart: 'Personalizzato in use: nothing
    // in its header moves when the first probe answers'. The pill sits
    // under the name, so the name has nothing to move for.
    testWidgets('Personalizzato in use: its name does not move when the '
        'first probe answers', (t) async {
      var answered = false;
      final c = await pumpEnginePart(
        t,
        SizedBox(
          width: 300,
          child: EngineSmallCard(engine: LocalAiBackend.custom, onWatch: () {}),
        ),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'custom',
          ollamaEndpoint: 'http://127.0.0.1:9000/v1',
        ),
        liveNow: () =>
            EngineLive(up: {if (answered) LocalAiBackend.custom: true}),
      );
      final name = _name(LocalAiBackend.custom);
      expect(find.text('Controllo…'), findsOneWidget);
      final before = t.getRect(name);

      answered = true;
      c.invalidate(enginesLiveProvider);
      await t.pump();
      await t.pump();
      expect(find.text('Acceso'), findsOneWidget);
      expect(t.getRect(name), before);
    });

    // Ported from engine_picker_test.dart: 'Personalizzato in use with no
    // address keeps no room for a pill'.
    testWidgets('Personalizzato with no address: no pill, and no room kept '
        'for one', (t) async {
      await pumpEnginePart(
        t,
        EngineSmallCard(engine: LocalAiBackend.custom, onWatch: () {}),
        settings: const ExtendedAppSettings(aiBackendPreset: 'custom'),
      );
      expect(find.byType(StatusPill), findsNothing);
      // «In uso» starts at the card's edge, under the logo: no room is
      // kept before it for a pill that never comes.
      expect(
        t.getTopLeft(find.byType(EngineInUseTag)).dx,
        t.getTopLeft(_titleMark).dx,
      );
    });
  });
}
