import 'dart:async';

import 'package:brainiac_plus/core/services/close_reminder.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_engine_controller.dart';
import 'package:brainiac_plus/features/settings/providers/engine_controller.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/local_server_providers.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/gpu_block_note.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../support/engine_control_fakes.dart';
import '../../images_fakes.dart';

const _comfy = GpuBlock(
  message: 'Ci sta, ma non adesso: ComfyUI tiene 12,0 GB della GPU.',
  action: GpuFreeAction.freeComfy,
  actionLabel: 'Libera la VRAM di ComfyUI',
);

const _ds4 = GpuBlock(
  message: 'Ci sta, ma non adesso: DS4 tiene 22,2 GB della GPU.',
  action: GpuFreeAction.stopDs4,
  actionLabel: 'Ferma DS4',
);

const _qwen = GpuBlock(
  message: 'Qwen tiene 24,2 GB della GPU: DS4 non ci starebbe.',
  action: GpuFreeAction.stopQwen,
  actionLabel: 'Ferma Qwen',
);

const _rizzo = GpuBlock(
  message: 'Rizzo Flow è sulla GPU: DS4 non ci starebbe.',
  action: GpuFreeAction.stopRizzo,
  actionLabel: 'Ferma Rizzo Flow',
);

const _gemma = GpuBlock(
  message: 'Ci sta, ma non adesso: gemma4:12b tiene 10,0 GB della GPU.',
  action: GpuFreeAction.unloadOllama,
  actionLabel: 'Togli gemma4:12b da Ollama',
  ollamaModel: 'gemma4:12b',
);

/// The note for [block] alone on a page, with [work] on each engine; every
/// stop and free reaches the returned fake doors, through the engine
/// controller. [events] gets `start` and `result:…` (ok and message) in
/// the order they come.
Future<FakeEngineControl> _pump(
  WidgetTester tester, {
  GpuBlock block = _ds4,
  bool emphasised = false,
  List<String>? events,
  Map<LocalAiBackend, List<RunningWorkItem>> work = const {},
  FakeEngineControl? control,
  Future<bool> Function()? comfyFrees,
}) async {
  final log = events ?? <String>[];
  final doors = control ?? FakeEngineControl();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...engineControlOverrides(control: doors),
        engineRunningWorkProvider.overrideWithValue((e) => work[e] ?? const []),
        enginesLiveProvider.overrideWith(
          (ref) async => const EngineLive(up: {}),
        ),
        backendLiveStatusProvider.overrideWith(
          (ref) async => BackendLiveStatus.online,
        ),
        if (comfyFrees != null)
          imageEngineControllerProvider.overrideWith(
            (ref) => ImageEngineController(
              docker: FakeComfyContainerControl(),
              answers: () async => true,
              freeVram: comfyFrees,
              trialRunning: () => false,
            ),
          ),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: GpuBlockNote(
            block: block,
            emphasised: emphasised,
            onStart: () => log.add('start'),
            onResult: (r) => log.add('result:${r.ok} ${r.message}'),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return doors;
}

void main() {
  testWidgets('«Libera la VRAM di ComfyUI» frees it at once: no dialog, '
      'the image engine alone, quiet power icon', (t) async {
    final events = <String>[];
    var frees = 0;
    final control = await _pump(
      t,
      block: _comfy,
      events: events,
      comfyFrees: () async {
        frees++;
        return true;
      },
    );
    expect(find.byIcon(AppIcons.power), findsOneWidget);
    final action = t.widget<SettingsAction>(
      find.ancestor(
        of: find.text('Libera la VRAM di ComfyUI'),
        matching: find.byType(SettingsAction),
      ),
    );
    expect(action.weight, ActionWeight.quiet);

    await t.tap(find.text('Libera la VRAM di ComfyUI'));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(frees, 1);
    expect(control.calls, isEmpty);
    expect(events, ['start', 'result:true VRAM liberata.']);
  });

  testWidgets('«Ferma DS4» with no work on DS4 stops it at once and reports', (
    t,
  ) async {
    final events = <String>[];
    final control = await _pump(t, block: _ds4, events: events);
    // A stop in a circle, a button's weight: the empty square of
    // AppIcons.stop, quiet in a list of settings, read as a box to tick.
    expect(find.byIcon(AppIcons.circleStop), findsOneWidget);
    expect(find.byIcon(AppIcons.stop), findsNothing);
    final stop = t.widget<SettingsAction>(
      find.ancestor(
        of: find.text('Ferma DS4'),
        matching: find.byType(SettingsAction),
      ),
    );
    expect(stop.weight, ActionWeight.secondary);

    await t.tap(find.text('Ferma DS4'));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(control.calls, ['stop ds4']);
    expect(events, ['start', 'result:true Fatto.']);
  });

  testWidgets('«Ferma Qwen» with work on Qwen asks first and names it; '
      'Annulla stops nothing', (t) async {
    final control = await _pump(
      t,
      block: _qwen,
      work: {
        LocalAiBackend.llamacpp: const [
          RunningWorkItem(label: 'Compito della chat', state: 'in corso'),
        ],
      },
    );
    await t.tap(find.text('Ferma Qwen'));
    await t.pumpAndSettle();
    expect(find.text('Fermare Qwen?'), findsOneWidget);
    expect(
      find.textContaining(
        'Fermare Qwen interrompe il lavoro in corso:\n'
        '• Compito della chat — in corso',
      ),
      findsOneWidget,
    );
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    expect(control.calls, isEmpty);
  });

  testWidgets('«Ferma Rizzo Flow» always asks, as before', (t) async {
    final control = await _pump(t, block: _rizzo);
    await t.tap(find.text('Ferma Rizzo Flow'));
    await t.pumpAndSettle();
    expect(find.text('Fermare Rizzo Flow?'), findsOneWidget);
    expect(
      find.text(
        'Le risposte e i compiti che stanno usando Rizzo Flow si interrompono.',
      ),
      findsOneWidget,
    );
    await t.tap(find.text('Ferma'));
    await t.pumpAndSettle();
    expect(control.calls, ['free stopRizzo']);
  });

  testWidgets('Togli X da Ollama unloads without asking', (tester) async {
    final events = <String>[];
    final control = await _pump(tester, block: _gemma, events: events);

    // A power icon: a download arrow would read «Scarica» on a page that
    // now downloads.
    expect(find.byIcon(AppIcons.power), findsOneWidget);
    expect(find.byIcon(AppIcons.download), findsNothing);

    await tester.tap(find.text('Togli gemma4:12b da Ollama'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(control.calls, ['free unloadOllama gemma4:12b']);
    expect(events.first, 'start');
  });

  // One lock for every stop of an engine: a note whose engine the
  // controller is already stopping or restarting (from the card, the GPU
  // page, another note) waits, and says so.
  testWidgets('while the controller acts on the engine it stops, the note '
      'is busy', (t) async {
    final control = FakeEngineControl()..holds['stop ds4'] = Completer();
    await _pump(t, block: _ds4, control: control);
    final container = ProviderScope.containerOf(
      t.element(find.byType(GpuBlockNote)),
    );
    unawaited(
      container
          .read(engineControllerProvider.notifier)
          .restart(LocalAiBackend.ds4),
    );
    await t.pump();
    SettingsAction button() => t.widget<SettingsAction>(
      find.ancestor(
        of: find.text('Ferma DS4'),
        matching: find.byType(SettingsAction),
      ),
    );
    expect(button().busy, isTrue);
    control.holds['stop ds4']!.complete((ok: true, message: 'DS4 fermato.'));
    await t.pumpAndSettle();
    expect(button().busy, isFalse);
  });

  testWidgets('emphasised wears the warning icon, in amber', (tester) async {
    await _pump(tester, emphasised: true);
    final warning = tester.widget<Icon>(find.byIcon(AppIcons.warning));
    expect(warning.color, HudTheme.amber);
    expect(find.byIcon(AppIcons.gpu), findsNothing);
    final loud = tester.widget<Text>(find.text(_ds4.message));
    expect(loud.style?.color, HudTheme.amber);
  });

  testWidgets('quiet wears the GPU icon, in the detail grey', (tester) async {
    await _pump(tester);
    expect(find.byIcon(AppIcons.warning), findsNothing);
    final gpu = tester.widget<Icon>(find.byIcon(AppIcons.gpu));
    expect(gpu.color, Colors.white.withValues(alpha: 0.6));
    final quiet = tester.widget<Text>(find.text(_ds4.message));
    expect(quiet.style?.color, isNot(HudTheme.amber));
  });
}
