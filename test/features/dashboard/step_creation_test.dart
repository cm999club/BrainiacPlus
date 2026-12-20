import 'dart:io';

import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_creation_controller.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/creation_ghost_row.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/step_creation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// A creation frozen in one state, recording what the UI asks of it.
class _Frozen extends ProjectCreationController {
  int cancels = 0;

  _Frozen(CreationState s)
    : super(probe: ToolchainProbe(env: const {'PATH': ''})) {
    state = s;
  }

  @override
  void cancel() => cancels++;

  @override
  void reset() {}
}

const _stages = [
  CreationStage('Controllo l\'ambiente', StageState.done, Duration(seconds: 1)),
  CreationStage('Preparo la cartella', StageState.done, Duration.zero),
  CreationStage('Installo le dipendenze', StageState.running),
  CreationStage('Scrivo i file del progetto'),
];

void main() {
  WidgetController.hitTestWarningShouldBeFatal = true;

  late Directory root;
  late List<String> trashed;
  late List<String> opened;
  late int retries;
  late int closes;

  setUp(() {
    root = Directory.systemTemp.createTempSync('creation_step');
    trashed = [];
    opened = [];
    retries = 0;
    closes = 0;
  });
  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  Future<_Frozen> pump(
    WidgetTester tester,
    CreationState s, {
    Widget? child,
    Size size = const Size(1000, 800),
    DateTime Function()? now,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final frozen = _Frozen(s);
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          projectCreationProvider.overrideWith((ref) => frozen),
          moveToTrashProvider.overrideWithValue((path) async {
            trashed.add(path);
            return true;
          }),
        ],
        child: MaterialApp(
          home: Scaffold(
            body:
                child ??
                StepCreation(
                  onRetry: () => retries++,
                  onClose: () => closes++,
                  onOpen: opened.add,
                  now: now,
                ),
          ),
        ),
      ),
    );
    await tester.pump();
    return frozen;
  }

  testWidgets('running: stages with their times, the clock, «Interrompi» '
      'and «continuo in background»', (tester) async {
    final c = await pump(
      tester,
      CreationState(
        phase: CreationPhase.running,
        projectName: 'demo',
        stages: _stages,
        log: [for (var i = 0; i < 10; i++) 'riga $i'],
      ),
      size: const Size(400, 800),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Creo demo'), findsOneWidget);
    expect(find.text('1 s'), findsOneWidget);
    expect(find.byKey(const ValueKey('np.elapsed')), findsOneWidget);
    // The last 6 lines only, until asked.
    expect(find.textContaining('riga 3'), findsNothing);
    expect(find.textContaining('riga 9'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('np.fullLog')));
    await tester.pump();
    expect(find.textContaining('riga 0'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('np.stop')));
    await tester.tap(find.byKey(const ValueKey('np.background')));
    expect(c.cancels, 1);
    expect(closes, 1);
  });

  testWidgets('running: a bar fills with the stages behind it and half of '
      'the one running; gone once the creation ends', (tester) async {
    await pump(
      tester,
      const CreationState(
        phase: CreationPhase.running,
        projectName: 'demo',
        stages: _stages,
      ),
    );
    final bar = find.descendant(
      of: find.byKey(const ValueKey('np.progress')),
      matching: find.byType(FractionallySizedBox),
    );
    // Two of four done, the third running: 2.5 / 4.
    expect(tester.widget<FractionallySizedBox>(bar).widthFactor, 0.625);

    await pump(
      tester,
      const CreationState(
        phase: CreationPhase.done,
        projectName: 'demo',
        stages: _stages,
      ),
    );
    expect(find.byKey(const ValueKey('np.progress')), findsNothing);
  });

  testWidgets('the clock counts from the start of the creation, not from the '
      'moment the step opened', (tester) async {
    final start = DateTime(2026, 10, 18, 9);
    // The wizard was closed and reopened 30 s into the creation: the step
    // is built now, the creation began earlier.
    await pump(
      tester,
      CreationState(
        phase: CreationPhase.running,
        projectName: 'demo',
        stages: _stages,
        startedAt: start,
      ),
      now: () => start.add(const Duration(seconds: 30)),
    );
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('np.elapsed'))).data,
      '30 s',
    );

    // A minute and a half in: minutes, like the stage times.
    await pump(
      tester,
      CreationState(
        phase: CreationPhase.running,
        projectName: 'demo',
        stages: _stages,
        startedAt: start,
      ),
      now: () => start.add(const Duration(seconds: 95)),
    );
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('np.elapsed'))).data,
      '1 min 35 s',
    );
  });

  testWidgets('without a start the clock falls back to when the step opened', (
    tester,
  ) async {
    var t = DateTime(2026, 10, 18, 9);
    await pump(
      tester,
      CreationState(
        phase: CreationPhase.running,
        projectName: 'demo',
        stages: _stages,
      ),
      now: () => t,
    );
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('np.elapsed'))).data,
      '0 s',
    );
    t = t.add(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 1));
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('np.elapsed'))).data,
      '5 s',
    );
  });

  testWidgets('failed: where it stopped, the tail of the log, and every way '
      'out', (tester) async {
    final path = '${root.path}/demo';
    Directory(path).createSync();
    await pump(
      tester,
      CreationState(
        phase: CreationPhase.failed,
        projectName: 'demo',
        projectPath: path,
        message: 'Si è fermato a: npm install (exit 1)',
        stages: [
          ..._stages.take(2),
          const CreationStage('Installo le dipendenze', StageState.failed),
        ],
        log: [for (var i = 0; i < 30; i++) 'npm ERR $i'],
      ),
    );
    expect(
      find.text('Mi sono fermato a: Installo le dipendenze'),
      findsOneWidget,
    );
    expect(find.text('Si è fermato a: npm install (exit 1)'), findsOneWidget);
    expect(find.byKey(const ValueKey('np.openAnyway')), findsOneWidget);
    expect(find.byKey(const ValueKey('np.copyLog')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('np.trashRetry')));
    await tester.pumpAndSettle();
    expect(trashed, [path]);
    expect(retries, 1);
  });

  testWidgets('interrupted: the partial folder is the user\'s call', (
    tester,
  ) async {
    final path = '${root.path}/demo';
    Directory(path).createSync();
    await pump(
      tester,
      CreationState(
        phase: CreationPhase.cancelled,
        projectName: 'demo',
        projectPath: path,
        stages: _stages,
      ),
    );
    expect(find.byKey(const ValueKey('np.partial')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('np.keepPartial')));
    await tester.pump();
    expect(find.byKey(const ValueKey('np.partial')), findsNothing);
    expect(trashed, isEmpty);
  });

  testWidgets('ready: the project opens by itself after a moment', (
    tester,
  ) async {
    await pump(
      tester,
      const CreationState(
        phase: CreationPhase.done,
        projectName: 'demo',
        projectPath: '/p/demo',
        message: 'Creato.',
        verifyOk: true,
        agentNote: 'In coda',
      ),
    );
    expect(find.text('Pronto'), findsOneWidget);
    expect(find.text('Agente: In coda'), findsOneWidget);
    expect(opened, isEmpty);
    await tester.pump(const Duration(milliseconds: 900));
    expect(opened, ['/p/demo']);
  });

  testWidgets('a red check stays on screen instead of opening', (tester) async {
    await pump(
      tester,
      const CreationState(
        phase: CreationPhase.done,
        projectName: 'demo',
        projectPath: '/p/demo',
        message: 'Creato, ma la verifica iniziale non passa.',
        verifyOk: false,
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    expect(opened, isEmpty);
    expect(
      find.text('Creato, ma la verifica iniziale non passa.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('np.open')));
    expect(opened, ['/p/demo']);
  });

  testWidgets('the ghost row shows a background creation and nothing else', (
    tester,
  ) async {
    await pump(
      tester,
      const CreationState(
        phase: CreationPhase.running,
        projectName: 'demo',
        stages: _stages,
      ),
      child: const CreationGhostRow(),
    );
    expect(find.text('demo · creazione 3/4'), findsOneWidget);

    await pump(
      tester,
      const CreationState(phase: CreationPhase.done),
      child: const CreationGhostRow(),
    );
    expect(find.byKey(const ValueKey('np.ghost')), findsNothing);
  });
}
