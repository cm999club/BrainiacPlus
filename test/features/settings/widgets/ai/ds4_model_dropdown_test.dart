import 'dart:async';

import 'package:brainiac_plus/core/services/close_reminder.dart';
import 'package:brainiac_plus/core/services/ds4_model.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_models_provider.dart';
import 'package:brainiac_plus/features/settings/providers/engine_controller.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/ds4_model_dropdown.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_lifecycle_actions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../support/engine_control_fakes.dart';
import '../../../../support/find_model_logo.dart';
import 'engine_test_harness.dart';

const _flash =
    'DeepSeek-V4-Flash-IQ2XXS-w2Q2K-AProjQ8-SExpQ8-OutQ8-chat-v2-imatrix.gguf';
const _glm = 'GLM-5.3-Flash-Q2.gguf';
const _qwen = 'Qwen3.8-Flash-Next-Q2.gguf';

/// The menu alone: DS4 [up] or not, holding [loaded], with [disk] in its
/// `gguf/` folder and [chosen] saved; [archs] are the families the
/// installed build loads (null: not known).
Future<ProviderContainer> _pump(
  WidgetTester t, {
  bool up = false,
  ({String id, String? name})? loaded,
  String chosen = '',
  List<String> disk = const [_flash, _glm],
  Set<String>? archs,
}) => pumpEnginePart(
  t,
  const Ds4ModelDropdown(),
  settings: ExtendedAppSettings(ds4Model: chosen),
  live: EngineLive(up: {LocalAiBackend.ds4: up}),
  ds4Disk: [
    for (final f in disk) Ds4DiskModel(file: f, bytes: 87 * 1000000000),
  ],
  ds4Loaded: loaded,
  ds4Archs: archs,
);

Finder _trigger() => find.byKey(const ValueKey('ds4-model.trigger'));
Finder _item(String id) => find.byKey(ValueKey('ds4-model.item.$id'));

Future<void> _open(WidgetTester t) async {
  await t.tap(_trigger());
  await t.pumpAndSettle();
}

void main() {
  testWidgets('closed: the chosen model, with its logo; with none chosen, '
      'DeepSeek V4 Flash, at the next start', (t) async {
    await _pump(t);
    expect(
      find.descendant(of: _trigger(), matching: find.text('DeepSeek V4 Flash')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _trigger(),
        matching: findModelLogo(ModelMaker.deepseek),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _trigger(), matching: find.text('Al prossimo avvio')),
      findsOneWidget,
    );
  });

  testWidgets('open: the models on disk to choose from, then the rest of the '
      'catalog greyed, with the command to download each', (t) async {
    await _pump(t);
    await _open(t);
    final onDisk = t.widget<MenuItemButton>(_item('disk.$_glm'));
    expect(onDisk.onPressed, isNotNull);
    expect(
      find.descendant(
        of: _item('disk.$_glm'),
        matching: findModelLogo(ModelMaker.zai),
      ),
      findsOneWidget,
    );
    for (final target in [
      'ds41f-q2',
      'pro-q2-imatrix',
      'glm-antirez-q2',
      'qwen38-q2',
    ]) {
      final item = t.widget<MenuItemButton>(_item('catalog.$target'));
      expect(item.onPressed, isNull, reason: target);
      expect(
        find.descendant(
          of: _item('catalog.$target'),
          matching: find.textContaining('./download_model.sh $target'),
        ),
        findsOneWidget,
        reason: target,
      );
    }
    // The two on disk are not repeated in the catalog.
    expect(_item('catalog.ds4f-q2'), findsNothing);
    expect(_item('catalog.glm53-q2'), findsNothing);
  });

  testWidgets('a model on disk that does not run on ROCm cannot be chosen, '
      'and says why', (t) async {
    await _pump(t, disk: const [_flash, _qwen]);
    await _open(t);
    expect(t.widget<MenuItemButton>(_item('disk.$_qwen')).onPressed, isNull);
    expect(
      find.descendant(
        of: _item('disk.$_qwen'),
        matching: find.textContaining('non gira su ROCm'),
      ),
      findsWidgets,
    );
  });

  // The PNG review (2026-11-20) read «ROCm gira su ROCm» in every row.
  testWidgets('the ROCm row says ROCm once: «ROCm sì», not «ROCm gira su '
      'ROCm»', (t) async {
    await _pump(t, disk: const [_flash, _glm, _qwen]);
    await _open(t);
    expect(find.textContaining(RegExp('ROCm.*ROCm')), findsNothing);
    expect(
      find.descendant(of: _item('disk.$_glm'), matching: find.text('ROCm sì')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _item('disk.$_qwen'),
        matching: find.text('ROCm no (solo Metal e CUDA)'),
      ),
      findsOneWidget,
    );
  });

  // The July build in ~/ai/ds4 loads only DeepSeek V4: a GLM on disk would
  // fail after a three-minute start, one in the catalog after a 90-262 GB
  // download (review, 2026-11-20).
  testWidgets('a model the installed build cannot load shows but cannot be '
      'chosen, and the catalog says it before a download', (t) async {
    await _pump(t, archs: const {'deepseek4'});
    await _open(t);
    expect(t.widget<MenuItemButton>(_item('disk.$_glm')).onPressed, isNull);
    expect(
      find.descendant(
        of: _item('disk.$_glm'),
        matching: find.text('Build installata non lo carica'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _item('disk.$_glm'),
        matching: find.textContaining('serve una più recente'),
      ),
      findsOneWidget,
    );
    expect(
      t.widget<MenuItemButton>(_item('disk.$_flash')).onPressed,
      isNotNull,
    );
    expect(
      find.descendant(
        of: _item('disk.$_flash'),
        matching: find.text('Build installata lo carica'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _item('catalog.glm-antirez-q2'),
        matching: find.textContaining('La build installata non lo carica'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _item('catalog.pro-q2-imatrix'),
        matching: find.textContaining('non lo carica'),
      ),
      findsNothing,
    );
  });

  testWidgets('a file the catalog does not know is chosen by its name', (
    t,
  ) async {
    final c = await _pump(t, disk: const [_flash, 'foo.gguf']);
    await _open(t);
    await t.tap(_item('disk.foo.gguf'));
    await t.pumpAndSettle();
    expect(c.read(extendedSettingsProvider).ds4Model, 'foo.gguf');
  });

  // The failure itself is the controller's last outcome, shown by
  // EngineOutcomeLine beside the engine's buttons; the menu says the pick
  // is kept.
  testWidgets('a restart that fails keeps the choice saved, and says so', (
    t,
  ) async {
    final control = FakeEngineControl()
      ..answers['start ds4'] = (
        ok: false,
        message: 'ds4ctl start è uscito con codice 1: guarda il log.',
      );
    final c = await pumpEnginePart(
      t,
      const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Ds4ModelDropdown(),
          EngineOutcomeLine(engine: LocalAiBackend.ds4),
        ],
      ),
      live: const EngineLive(up: {LocalAiBackend.ds4: true}),
      control: control,
      ds4Disk: [
        for (final f in const [_flash, _glm])
          Ds4DiskModel(file: f, bytes: 87 * 1000000000),
      ],
      ds4Loaded: (id: 'deepseek-v4-flash', name: 'DeepSeek V4 Flash'),
    );
    await _open(t);
    await t.tap(_item('disk.$_glm'));
    await t.pumpAndSettle();
    expect(control.calls, ['stop ds4', 'start ds4']);
    expect(c.read(extendedSettingsProvider).ds4Model, _glm);
    expect(
      find.text('La scelta resta salvata: DS4 la carica al prossimo avvio.'),
      findsOneWidget,
    );
    expect(find.textContaining('guarda il log'), findsOneWidget);
  });

  testWidgets('DS4 started from a terminal with another model: the menu says '
      'the one it holds', (t) async {
    await _pump(
      t,
      up: true,
      loaded: (id: 'glm-5.3-flash', name: 'GLM 5.3 Flash'),
    );
    expect(
      find.descendant(of: _trigger(), matching: find.text('GLM 5.3 Flash')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _trigger(), matching: find.text('Caricato')),
      findsOneWidget,
    );
  });

  testWidgets('Orca hears the menu by its name and state', (t) async {
    final semantics = t.ensureSemantics();
    await _pump(t);
    expect(
      find.bySemanticsLabel(
        'Modello di DS4: DeepSeek V4 Flash, Al prossimo avvio',
      ),
      findsOneWidget,
    );
    semantics.dispose();
  });

  group('through the controller', () {
    final disk = [
      Ds4DiskModel(file: _flash, bytes: 87 * 1000000000),
      Ds4DiskModel(file: _glm, bytes: 87 * 1000000000),
    ];
    // Picks _glm. A busy spinner never settles: two pumps, not
    // pumpAndSettle, after the pick.
    Future<ProviderContainer> pickGlm(
      WidgetTester t, {
      required bool up,
      String holds = 'deepseek-v4-flash',
      required FakeEngineControl control,
      Map<LocalAiBackend, List<RunningWorkItem>> work = const {},
    }) async {
      final c = await pumpEnginePart(
        t,
        const Ds4ModelDropdown(),
        live: EngineLive(up: {LocalAiBackend.ds4: up}),
        control: control,
        ds4Disk: disk,
        ds4Loaded: up ? (id: holds, name: null) : null,
        work: work,
      );
      await t.tap(find.byKey(const ValueKey('ds4-model.trigger')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('ds4-model.item.disk.$_glm')));
      await t.pump();
      await t.pump();
      return c;
    }

    testWidgets('another GGUF picked with DS4 up: saved, then DS4 restarts '
        'through the controller', (t) async {
      final control = FakeEngineControl();
      final c = await pickGlm(t, up: true, control: control);
      expect(c.read(extendedSettingsProvider).ds4Model, _glm);
      expect(control.calls, ['stop ds4', 'start ds4']);
    });

    testWidgets('DS4 off: picking saves the choice, nothing restarts', (
      t,
    ) async {
      final control = FakeEngineControl();
      final c = await pickGlm(t, up: false, control: control);
      expect(c.read(extendedSettingsProvider).ds4Model, _glm);
      expect(control.calls, isEmpty);
    });

    testWidgets('picking the model DS4 already holds restarts nothing', (
      t,
    ) async {
      final control = FakeEngineControl();
      await pickGlm(
        t,
        up: true,
        holds: Ds4Model.fromFile(_glm)!.serverId,
        control: control,
      );
      expect(control.calls, isEmpty);
    });

    testWidgets('it asks only when DS4 itself has work', (t) async {
      final control = FakeEngineControl();
      await pickGlm(
        t,
        up: true,
        control: control,
        work: {
          LocalAiBackend.llamacpp: const [
            RunningWorkItem(label: 'Ricerca', state: 'in corso'),
          ],
        },
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(control.calls, ['stop ds4', 'start ds4']);
    });

    testWidgets('work on DS4: «Riavviare DS4?» names it, and Annulla changes '
        'nothing', (t) async {
      final control = FakeEngineControl();
      final c = await pickGlm(
        t,
        up: true,
        control: control,
        work: {
          LocalAiBackend.ds4: const [
            RunningWorkItem(label: 'Risposta della chat', state: 'in corso'),
          ],
        },
      );
      expect(find.text('Riavviare DS4?'), findsOneWidget);
      expect(
        find.textContaining(
          'Riavviare DS4 interrompe il lavoro in corso:\n'
          '• Risposta della chat — in corso',
        ),
        findsOneWidget,
      );
      await t.tap(find.text('Annulla'));
      await t.pumpAndSettle();
      expect(c.read(extendedSettingsProvider).ds4Model, '');
      expect(control.calls, isEmpty);
    });

    testWidgets('the menu stays shut while the controller holds DS4', (
      t,
    ) async {
      final control = FakeEngineControl()..holds['stop ds4'] = Completer();
      final c = await pumpEnginePart(
        t,
        const Ds4ModelDropdown(),
        live: const EngineLive(up: {LocalAiBackend.ds4: true}),
        control: control,
        ds4Disk: disk,
      );
      unawaited(
        c.read(engineControllerProvider.notifier).stop(LocalAiBackend.ds4),
      );
      await t.pump();
      expect(find.text('Arresto…'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('ds4-model.trigger')));
      await t.pump();
      expect(
        find.byKey(const ValueKey('ds4-model.item.disk.$_glm')),
        findsNothing,
      );
      control.holds['stop ds4']!.complete((ok: true, message: 'DS4 fermato.'));
      await t.pump();
    });
  });
}
