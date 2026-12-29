import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/project_thread.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/project_threads_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/project_threads_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/project_threads_store.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/thread_branch.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_threads_panel.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _project = '/home/u/progetto';

void main() {
  late Directory data;
  late List<String> queued;
  late List<String> cancelled;
  late ProjectThreadsController controller;

  setUp(() {
    data = Directory.systemTemp.createTempSync('threads_panel_');
    queued = [];
    cancelled = [];
    controller = ProjectThreadsController(
      storeFor: (p) =>
          ProjectThreadsStore(() async => projectThreadsFileIn(data, p)),
      enqueue: (prompt, {required projectPath}) {
        queued.add(prompt);
        return 'bgtask:${queued.length}';
      },
    );
  });
  tearDown(() => data.deleteSync(recursive: true));

  Future<void> pump(
    WidgetTester tester, {
    List<BackgroundTask> tasks = const [],
    ThreadBranches? branches,
  }) async {
    await tester.runAsync(() => controller.load(_project));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectThreadsProvider.overrideWith((_) => controller),
          threadQueueTasksProvider.overrideWithValue(tasks),
          threadCancelTaskProvider.overrideWithValue(cancelled.add),
          threadBranchesProvider.overrideWithValue(branches),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 480,
              height: 620,
              child: ProjectThreadsPanel(projectPath: _project),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(() => controller.load(_project));
    await tester.pump();
  }

  BackgroundTask task(String id, TaskStatus status, {String? summary}) =>
      BackgroundTask(
        id: id,
        prompt: 'p',
        projectPath: _project,
        planMode: false,
        status: status,
        createdAt: DateTime.utc(2026, 12, 2),
        summary: summary,
      );

  testWidgets('empty, then a thread opened from the panel', (tester) async {
    await pump(tester);
    expect(find.byKey(const ValueKey('threads-empty')), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('thread-new-title')),
      'Logo',
    );
    await tester.enterText(
      find.byKey(const ValueKey('thread-new-goal')),
      'Disegna il logo',
    );
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('thread-open')));
      // The save is real IO: wait for the form to clear, which comes after.
      final title = tester.widget<TextField>(
        find.byKey(const ValueKey('thread-new-title')),
      );
      for (var i = 0; i < 100 && title.controller!.text.isNotEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pump();

    expect(queued.single, contains('Obiettivo: Disegna il logo'));
    final id = controller.current.of(_project).single.id;
    final row = find.byKey(ValueKey('thread-$id'));
    expect(
      find.descendant(of: row, matching: find.text('Logo')),
      findsOneWidget,
    );
    expect(find.textContaining('Lavora · 1 giro'), findsOneWidget);
    // Working: no «Accetta», and no writing to it.
    expect(find.byKey(ValueKey('thread-accept-$id')), findsNothing);
    expect(find.byKey(ValueKey('thread-write-$id')), findsNothing);
  });

  testWidgets('a finished round: review, accept', (tester) async {
    late ProjectThread t;
    await tester.runAsync(() async {
      t = await controller.open(
        projectPath: _project,
        title: 'Sito',
        goal: 'Fai la pagina',
      );
    });
    await pump(
      tester,
      tasks: [task('bgtask:1', TaskStatus.completed, summary: 'Pagina pronta')],
    );
    expect(find.textContaining('Da rivedere'), findsOneWidget);
    expect(find.text('Pagina pronta'), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.byKey(ValueKey('thread-accept-${t.id}')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(threadStateOf(controller.current.find(t.id)!), ThreadState.done);
    expect(find.textContaining('Fatto'), findsOneWidget);
  });

  testWidgets('stopping a running thread cancels its round', (tester) async {
    late ProjectThread t;
    await tester.runAsync(() async {
      t = await controller.open(projectPath: _project, title: 'A', goal: 'g');
    });
    await pump(tester, tasks: [task('bgtask:1', TaskStatus.running)]);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(ValueKey('thread-stop-${t.id}')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(cancelled, ['bgtask:1']);
    expect(threadStateOf(controller.current.find(t.id)!), ThreadState.stopped);
  });

  testWidgets('writing to a thread that needs you queues a new round', (
    tester,
  ) async {
    late ProjectThread t;
    await tester.runAsync(() async {
      t = await controller.open(projectPath: _project, title: 'A', goal: 'g');
      await controller.syncTasks([task('bgtask:1', TaskStatus.needsInput)]);
    });
    await pump(tester, tasks: [task('bgtask:1', TaskStatus.needsInput)]);
    expect(find.textContaining('Serve te'), findsOneWidget);

    await tester.tap(find.byKey(ValueKey('thread-write-${t.id}')));
    await tester.pump();
    await tester.enterText(
      find.byKey(ValueKey('thread-message-${t.id}')),
      'usa il blu',
    );
    await tester.ensureVisible(find.byKey(ValueKey('thread-send-${t.id}')));
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(ValueKey('thread-send-${t.id}')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(queued.last, contains('usa il blu'));
    expect(controller.current.find(t.id)!.taskIds, ['bgtask:1', 'bgtask:2']);
  });

  testWidgets('«Rivedi e unisci»: what the branch brings, merge on «Unisci»', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    controller = ProjectThreadsController(
      storeFor: (p) =>
          ProjectThreadsStore(() async => projectThreadsFileIn(data, p)),
      enqueue: (prompt, {required projectPath}) {
        queued.add(prompt);
        return 'bgtask:${queued.length}';
      },
      makeCopy: (projectPath, thread) async => ThreadCopy(
        path: '/home/u/BrainiacPlus/thread/progetto/${thread.id}',
        branch: 'thread/logo',
        baseBranch: 'main',
      ),
    );
    final calls = <List<String>>[];
    final branches = ThreadBranches(
      home: '/home/u',
      git: (args) async {
        calls.add(args);
        final verb = args[2];
        return ProcessRunResult.ok(switch (verb) {
          'merge-base' => 'abc123',
          'rev-list' => '2',
          'diff' => '3\t1\ta.txt\x00',
          'symbolic-ref' => 'main',
          _ => '',
        });
      },
    );
    late ProjectThread t;
    await tester.runAsync(() async {
      t = await controller.open(
        projectPath: _project,
        title: 'Logo',
        goal: 'g',
      );
      await controller.syncTasks([task('bgtask:1', TaskStatus.completed)]);
    });
    await pump(
      tester,
      tasks: [task('bgtask:1', TaskStatus.completed)],
      branches: branches,
    );
    expect(find.text('thread/logo'), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.byKey(ValueKey('thread-merge-${t.id}')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(find.text('thread/logo → main · 2 commit · 1 file'), findsOneWidget);
    expect(find.text('a.txt  +3 −1'), findsOneWidget);
    expect(calls.where((c) => c[2] == 'merge'), isEmpty);

    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('thread-merge-go')));
      for (var i = 0; i < 100; i++) {
        if (controller.current.find(t.id)?.merge == ThreadMerge.merged) break;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pumpAndSettle();
    final merge = calls.firstWhere((c) => c[2] == 'merge');
    expect(merge, containsAll(['--no-ff', 'thread/logo']));
    final after = controller.current.find(t.id)!;
    expect(after.merge, ThreadMerge.merged);
    expect(threadStateOf(after), ThreadState.done);
    expect(find.textContaining('unito in main'), findsOneWidget);
    expect(find.byKey(ValueKey('thread-merge-${t.id}')), findsNothing);
  });
}
