import 'dart:async';

import 'package:brainiac_plus/core/services/close_reminder.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:brainiac_plus/core/services/qwen_model.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/engine_controller.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_lifecycle_actions.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/qwen_model_dropdown.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../support/engine_control_fakes.dart';
import 'engine_test_harness.dart';

const _normalePath =
    '/home/u/ai/models/llamacpp/qwen3.8-27b/Qwen3.8-27B-UD-Q4_K_XL.gguf';
const _abliteratedPath =
    '/home/u/ai/models/llamacpp/qwen3.8-27b-abliterated/'
    'Huihui-Qwen3.8-27B-abliterated-UD-Q5_K_XL.gguf';
const _turboPath =
    '/home/u/ai/models/llamacpp/qwen3.8-27b-turbo/'
    'Qwen3.8-27B-TurboFCFusion-735-882-Here-Uncen-NEO-CODER-MAX-MTP-Q6_K.gguf';

/// The menu alone, [width] wide: Qwen [up] or not, holding [loaded], with
/// [chosen] saved; starts, stops and restarts reach [control].
Future<ProviderContainer> _pump(
  WidgetTester t, {
  bool up = true,
  String? loaded,
  String chosen = 'normale',
  double width = 700,
  FakeEngineControl? control,
}) => pumpEnginePart(
  t,
  const QwenModelDropdown(),
  settings: ExtendedAppSettings(qwenModel: chosen),
  live: EngineLive(up: {LocalAiBackend.llamacpp: up}),
  control: control,
  qwenLoaded: loaded,
  // The harness pads the page by 24 on each side.
  size: Size(width + 48, 1600),
);

final _trigger = find.byKey(const ValueKey('qwen-model.trigger'));
final _state = find.byKey(const ValueKey('qwen-model.state'));
Finder _item(QwenModel m) => find.byKey(ValueKey('qwen-model.item.${m.name}'));

/// The assets the [Image]s under [of] draw.
List<String> _assets(WidgetTester t, Finder of) => [
  for (final image in t.widgetList<Image>(
    find.descendant(of: of, matching: find.byType(Image)),
  ))
    switch (image.image) {
      final ResizeImage r => (r.imageProvider as AssetImage).assetName,
      final AssetImage a => a.assetName,
      _ => '?',
    },
];

Future<void> _open(WidgetTester t) async {
  await t.tap(_trigger);
  await t.pumpAndSettle();
}

Future<void> _pick(WidgetTester t, QwenModel m) async {
  await _open(t);
  await t.tap(_item(m));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('closed: the loaded GGUF, its logo, its line and «Caricato»', (
    t,
  ) async {
    await _pump(t, loaded: _normalePath);
    expect(
      find.descendant(of: _trigger, matching: find.text('Normale')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _trigger,
        matching: find.text(QwenModel.normale.summary),
      ),
      findsOneWidget,
    );
    expect(_assets(t, _trigger), [ModelMaker.qwen.asset]);
    expect(
      find.descendant(of: _state, matching: find.text('Caricato')),
      findsOneWidget,
    );
    // Closed: no entry in the tree.
    expect(_item(QwenModel.abliterated), findsNothing);
  });

  testWidgets('abliterated loaded: the huihui-ai badge on the Qwen logo', (
    t,
  ) async {
    await _pump(t, loaded: _abliteratedPath);
    expect(
      find.descendant(of: _trigger, matching: find.text('Abliterated')),
      findsOneWidget,
    );
    expect(_assets(t, _trigger), [
      ModelMaker.qwen.asset,
      ModelMaker.huihui.asset,
    ]);
  });

  testWidgets('Turbo loaded: the DavidAU badge on the Qwen logo', (t) async {
    await _pump(t, loaded: _turboPath);
    expect(
      find.descendant(of: _trigger, matching: find.text('Turbo')),
      findsOneWidget,
    );
    expect(_assets(t, _trigger), [
      ModelMaker.qwen.asset,
      ModelMaker.davidau.asset,
    ]);
  });

  testWidgets('open: every GGUF with logos, the three groups and every spec', (
    t,
  ) async {
    await _pump(t, loaded: _normalePath);
    await _open(t);
    for (final group in ['Memoria', 'Prestazioni', 'Comportamento']) {
      expect(
        find.text(group),
        findsNWidgets(QwenModel.values.length),
        reason: group,
      );
    }
    for (final spec in [
      '17,6 GB',
      '20,7 GB',
      '~24,2 GB',
      '~26,8 GB',
      '52–67 tok/s',
      '47–59 tok/s',
      'ottobre–novembre',
      '20 novembre',
      "sì, come l'originale",
      'no, strati 17–52 ablati',
      'revisione c4b90228, SHA-256 verificato',
      'UD-Q4_K_XL',
      'UD-Q5_K_XL',
      '24,0 GB',
      '~30,9 GB',
      '34–44 tok/s',
      'pochi, 11 su 100 secondo DavidAU',
      'revisione 36116c48, SHA-256 verificato',
      'Q6_K',
      'messo a punto, fuso e quantizzato da DavidAU',
      '36,2 GB',
      '~28,0 GB',
      '78–84 tok/s',
      '8 dicembre',
      'revisione 85a51187, SHA-256 verificato',
      'Qwen4-35B-A3B · Qwen',
    ]) {
      // The menu puts a WORD JOINER after a value's hyphens (no break).
      final pattern = RegExp(spec.split('-').map(RegExp.escape).join('-⁠?'));
      expect(
        find.textContaining(pattern, findRichText: true),
        findsWidgets,
        reason: spec,
      );
    }
    final abl = _assets(t, _item(QwenModel.abliterated));
    expect(abl, contains(ModelMaker.qwen.asset));
    expect(abl, contains(ModelMaker.huihui.asset));
    expect(abl, contains(ModelMaker.unsloth.asset));
    expect(
      _assets(t, _item(QwenModel.turbo)),
      containsAll([ModelMaker.qwen.asset, ModelMaker.davidau.asset]),
    );
    expect(
      _assets(t, _item(QwenModel.normale)),
      containsAll([ModelMaker.qwen.asset, ModelMaker.unsloth.asset]),
    );
    expect(
      find.descendant(
        of: _item(QwenModel.abliterated),
        matching: find.text('Sceglierlo riavvia Qwen con questo GGUF'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('off: the pick shows as the GGUF of the next start', (t) async {
    await _pump(t, up: false);
    expect(
      find.descendant(of: _state, matching: find.text('Al prossimo avvio')),
      findsOneWidget,
    );
    await _pick(t, QwenModel.abliterated);
    expect(
      find.descendant(of: _trigger, matching: find.text('Abliterated')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _state, matching: find.text('Al prossimo avvio')),
      findsOneWidget,
    );
  });

  // The failure itself is the controller's last outcome, shown by
  // EngineOutcomeLine beside the engine's buttons; the menu says the pick
  // is kept.
  testWidgets('a restart that fails keeps the choice saved, and says so', (
    t,
  ) async {
    final control = FakeEngineControl()
      ..answers['start llamacpp'] = (
        ok: false,
        message: 'qwen: ds4 occupa la GPU. Prima: ~/ai/scripts/ds4ctl stop',
      );
    final c = await pumpEnginePart(
      t,
      const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QwenModelDropdown(),
          EngineOutcomeLine(engine: LocalAiBackend.llamacpp),
        ],
      ),
      live: const EngineLive(up: {LocalAiBackend.llamacpp: true}),
      control: control,
      qwenLoaded: _normalePath,
    );
    await _pick(t, QwenModel.abliterated);
    expect(control.calls, ['stop llamacpp', 'start llamacpp']);
    expect(c.read(extendedSettingsProvider).qwenModel, 'abliterated');
    expect(
      find.text('La scelta resta salvata: Qwen la carica al prossimo avvio.'),
      findsOneWidget,
    );
    expect(find.textContaining('ds4ctl stop'), findsOneWidget);
  });

  testWidgets('a GGUF out of the list reads «avviato da terminale»', (t) async {
    final control = FakeEngineControl();
    await _pump(t, loaded: '/x/Other-Q8_0.gguf', control: control);
    expect(
      find.descendant(of: _trigger, matching: find.text('Other-Q8_0.gguf')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _trigger,
        matching: find.text('avviato da terminale'),
      ),
      findsOneWidget,
    );
    // Picking a GGUF of the list restarts Qwen with it.
    await _pick(t, QwenModel.normale);
    expect(control.calls, ['stop llamacpp', 'start llamacpp']);
  });

  testWidgets('from the keyboard: Tab reaches it, Enter opens, arrows and '
      'Enter pick', (t) async {
    final c = await _pump(t, up: false);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(_item(QwenModel.normale), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(c.read(extendedSettingsProvider).qwenModel, 'abliterated');
    expect(_item(QwenModel.normale), findsNothing);
  });

  testWidgets('the open menu hides the page under it', (t) async {
    await _pump(t, loaded: _normalePath);
    await _open(t);
    final panel = t
        .widgetList<Material>(
          find.ancestor(
            of: find.text('Memoria').first,
            matching: find.byType(Material),
          ),
        )
        .map((m) => m.color)
        .whereType<Color>()
        .firstWhere((c) => c.a > 0.5);
    expect(panel.a, 1.0);
  });

  testWidgets('a value never splits at its hyphen', (t) async {
    // At this width «Quantizzazione UD-» fitted a line and «Q4_K_XL» went
    // to the next (seen at 1280 px with the real font, review 2026-11-20).
    await _pump(t, loaded: _normalePath, width: 925);
    await _open(t);
    for (final (model, tail) in [
      (QwenModel.normale, 'Q4_K_XL'),
      (QwenModel.abliterated, 'Q5_K_XL'),
    ]) {
      final row = t.renderObject<RenderParagraph>(
        find.descendant(
          of: _item(model),
          matching: find.textContaining(tail, findRichText: true),
        ),
      );
      final text = row.text.toPlainText();
      final at = text.indexOf(tail);
      final boxes = row.getBoxesForSelection(
        TextSelection(baseOffset: at - 3, extentOffset: at + tail.length),
      );
      expect(
        boxes.map((b) => b.top).toSet(),
        hasLength(1),
        reason: '«${text.substring(at - 3, at + tail.length)}» of $model',
      );
    }
  });

  testWidgets('Orca hears the menu when Tab lands on it', (t) async {
    final semantics = t.ensureSemantics();
    await _pump(t, loaded: _normalePath);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(
      t.getSemantics(_trigger),
      isSemantics(
        isButton: true,
        isFocusable: true,
        isFocused: true,
        isEnabled: true,
        label: 'Modello di Qwen: Normale, Caricato',
      ),
    );
    semantics.dispose();
  });

  testWidgets('Orca hears «avviato da terminale» too', (t) async {
    final semantics = t.ensureSemantics();
    await _pump(t, loaded: '/x/Other-Q8_0.gguf');
    expect(
      t.getSemantics(_trigger),
      isSemantics(
        label: 'Modello di Qwen: Other-Q8_0.gguf, avviato da terminale',
      ),
    );
    semantics.dispose();
  });

  group('through the controller', () {
    const normaleLoaded = '/m/Qwen3.8-27B-UD-Q4_K_XL.gguf';
    Future<ProviderContainer> pick(
      WidgetTester t,
      String name, {
      required bool up,
      required FakeEngineControl control,
      Map<LocalAiBackend, List<RunningWorkItem>> work = const {},
    }) async {
      final c = await pumpEnginePart(
        t,
        const QwenModelDropdown(),
        live: EngineLive(up: {LocalAiBackend.llamacpp: up}),
        control: control,
        qwenLoaded: up ? normaleLoaded : null,
        work: work,
      );
      await t.tap(find.byKey(const ValueKey('qwen-model.trigger')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(ValueKey('qwen-model.item.$name')));
      await t.pump();
      await t.pump();
      return c;
    }

    testWidgets('another GGUF picked with Qwen up: qwenModel is saved before '
        'qwenctl starts', (t) async {
      final control = FakeEngineControl()
        ..holds['start llamacpp'] = Completer();
      final c = await pick(t, 'abliterated', up: true, control: control);
      expect(control.calls, ['stop llamacpp', 'start llamacpp']);
      expect(c.read(extendedSettingsProvider).qwenModel, 'abliterated');
      control.holds['start llamacpp']!.complete((
        ok: true,
        message: 'Qwen avviato.',
      ));
      await t.pump();
    });

    testWidgets('Qwen off: picking saves the choice and runs nothing', (
      t,
    ) async {
      final control = FakeEngineControl();
      final c = await pick(t, 'abliterated', up: false, control: control);
      expect(c.read(extendedSettingsProvider).qwenModel, 'abliterated');
      expect(control.calls, isEmpty);
    });

    testWidgets('Qwen up with the same GGUF: picking does nothing', (t) async {
      final control = FakeEngineControl();
      await pick(t, 'normale', up: true, control: control);
      expect(control.calls, isEmpty);
    });

    testWidgets('it asks only when Qwen itself has work, and names it', (
      t,
    ) async {
      final control = FakeEngineControl();
      await pick(
        t,
        'abliterated',
        up: true,
        control: control,
        work: {
          LocalAiBackend.ds4: const [
            RunningWorkItem(label: 'Ricerca', state: 'in corso'),
          ],
        },
      );
      expect(find.byType(AlertDialog), findsNothing);
      await pick(
        t,
        'abliterated',
        up: true,
        control: FakeEngineControl(),
        work: {
          LocalAiBackend.llamacpp: const [
            RunningWorkItem(label: 'Compito della chat', state: 'in corso'),
          ],
        },
      );
      expect(find.text('Riavviare Qwen?'), findsOneWidget);
      expect(
        find.textContaining('• Compito della chat — in corso'),
        findsOneWidget,
      );
    });

    testWidgets('the menu stays shut while the controller holds Qwen', (
      t,
    ) async {
      final control = FakeEngineControl()
        ..holds['start llamacpp'] = Completer();
      final c = await pumpEnginePart(
        t,
        const QwenModelDropdown(),
        control: control,
      );
      unawaited(
        c
            .read(engineControllerProvider.notifier)
            .start(LocalAiBackend.llamacpp),
      );
      await t.pump();
      await t.tap(find.byKey(const ValueKey('qwen-model.trigger')));
      await t.pump();
      expect(
        find.byKey(const ValueKey('qwen-model.item.abliterated')),
        findsNothing,
      );
      control.holds['start llamacpp']!.complete((
        ok: true,
        message: 'Qwen avviato.',
      ));
      await t.pump();
    });
  });
}
