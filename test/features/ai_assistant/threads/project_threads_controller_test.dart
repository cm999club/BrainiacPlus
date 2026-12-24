import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/project_thread.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/project_threads_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/project_threads_store.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/thread_branch.dart';
import 'package:flutter_test/flutter_test.dart';

const _project = '/home/u/progetto';

void main() {
  late Directory dir;
  late List<({String prompt, String projectPath})> queued;
  late DateTime clock;

  ProjectThreadsController make() => ProjectThreadsController(
    storeFor: (p) =>
        ProjectThreadsStore(() async => projectThreadsFileIn(dir, p)),
    enqueue: (prompt, {required projectPath}) {
      queued.add((prompt: prompt, projectPath: projectPath));
      return 'bgtask:${queued.length}';
    },
    now: () => clock,
  );

  BackgroundTask task(String id, TaskStatus status) => BackgroundTask(
    id: id,
    prompt: 'p',
    projectPath: _project,
    planMode: false,
    status: status,
    createdAt: clock,
  );

  setUp(() {
    dir = Directory.systemTemp.createTempSync('threads_ctl_');
    queued = [];
    clock = DateTime.utc(2026, 12, 2, 14);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('open queues the first round with the goal and saves it', () async {
    final c = make();
    final t = await c.open(
      projectPath: _project,
      title: 'Login Safari',
      goal: 'Il login non parte su Safari',
    );
    expect(queued.single.projectPath, _project);
    expect(queued.single.prompt, contains('Obiettivo: Il login non parte'));
    expect(t.taskIds, ['bgtask:1']);
    expect(threadStateOf(t), ThreadState.working);

    final again = make();
    await again.load(_project);
    expect(again.state.of(_project).single.id, t.id);
  });

  test('a goal is required; the title falls back on it', () async {
    final c = make();
    await expectLater(
      c.open(projectPath: _project, title: 'x', goal: '  '),
      throwsA(isA<ThreadRefusal>()),
    );
    final t = await c.open(
      projectPath: _project,
      title: '',
      goal: 'Fai il logo',
    );
    expect(t.title, 'Fai il logo');
  });

  test(
    'the queue moves the state; a message waits for the round to end',
    () async {
      final c = make();
      final t = await c.open(projectPath: _project, title: 'T', goal: 'G');
      await c.syncTasks([task('bgtask:1', TaskStatus.running)]);
      await expectLater(
        c.message(t.id, 'aggiungi un test'),
        throwsA(isA<ThreadRefusal>()),
      );

      clock = clock.add(const Duration(minutes: 3));
      await c.syncTasks([task('bgtask:1', TaskStatus.completed)]);
      final done = c.state.find(t.id)!;
      expect(threadStateOf(done), ThreadState.reviewReady);
      expect(done.updatedAt, clock);

      final next = await c.message(t.id, 'aggiungi un test');
      expect(next.taskIds, ['bgtask:1', 'bgtask:2']);
      expect(queued.last.prompt, contains('Obiettivo: G'));
      expect(queued.last.prompt, contains('aggiungi un test'));
      expect(threadStateOf(next), ThreadState.working);
    },
  );

  test('the state survives the queue pruning the task', () async {
    final c = make();
    final t = await c.open(projectPath: _project, title: 'T', goal: 'G');
    await c.syncTasks([task('bgtask:1', TaskStatus.needsInput)]);
    await c.syncTasks(const []);
    expect(threadStateOf(c.state.find(t.id)!), ThreadState.blocked);

    final reread = make();
    await reread.load(_project);
    expect(threadStateOf(reread.state.find(t.id)!), ThreadState.blocked);
  });

  test('resolve closes, a message opens again', () async {
    final c = make();
    final t = await c.open(projectPath: _project, title: 'T', goal: 'G');
    await c.syncTasks([task('bgtask:1', TaskStatus.completed)]);
    final accepted = await c.resolve(t.id, accepted: true);
    expect(threadStateOf(accepted), ThreadState.done);
    final reopened = await c.message(t.id, 'ancora una cosa');
    expect(threadStateOf(reopened), ThreadState.working);
    expect(reopened.resolution, ThreadResolution.open);
  });

  test('the app may close while a decision is being saved', () async {
    final c = make();
    final a = await c.open(projectPath: _project, title: 'A', goal: 'G');
    final b = await c.open(projectPath: _project, title: 'B', goal: 'G');
    final accepted = c.resolve(a.id, accepted: true);
    final merged = c.setMerge(b.id, ThreadMerge.merged);
    c.dispose();
    expect(threadStateOf(await accepted), ThreadState.done);
    expect((await merged).merge, ThreadMerge.merged);

    final again = make();
    await again.load(_project);
    expect(threadStateOf(again.state.find(a.id)!), ThreadState.done);
    expect(again.state.find(b.id)!.merge, ThreadMerge.merged);
  });

  test('an unknown thread is refused', () async {
    final c = make();
    expect(() => c.message('th_nope', 'ciao'), throwsA(isA<ThreadRefusal>()));
    expect(
      () => c.resolve('th_nope', accepted: true),
      throwsA(isA<ThreadRefusal>()),
    );
  });

  test(
    'a file that did not decode is set aside and the project works',
    () async {
      projectThreadsFileIn(dir, _project).writeAsStringSync('{rotto');
      final c = make();
      final t = await c.open(projectPath: _project, title: 'T', goal: 'G');
      final reread = make();
      await reread.load(_project);
      expect(reread.state.of(_project).single.id, t.id);
    },
  );

  test('threads of another project in the file are not taken', () async {
    final file = projectThreadsFileIn(dir, _project);
    await ProjectThreadsStore(() async => file).save([
      ProjectThread(
        id: 'th_altro',
        projectPath: '/altrove',
        title: 'x',
        goal: 'y',
        createdAt: clock,
        updatedAt: clock,
      ),
    ]);
    final c = make();
    await c.load(_project);
    expect(c.state.of(_project), isEmpty);
  });

  test('a thread with a copy works there, on its branch', () async {
    final c = ProjectThreadsController(
      storeFor: (p) =>
          ProjectThreadsStore(() async => projectThreadsFileIn(dir, p)),
      enqueue: (prompt, {required projectPath}) {
        queued.add((prompt: prompt, projectPath: projectPath));
        return 'bgtask:${queued.length}';
      },
      makeCopy: (projectPath, thread) async => ThreadCopy(
        path: '/home/u/BrainiacPlus/thread/progetto/${thread.id}',
        branch: 'thread/logo-${thread.id.substring(3)}',
        baseBranch: 'main',
      ),
      now: () => clock,
    );
    final t = await c.open(projectPath: _project, title: 'Logo', goal: 'g');
    expect(t.projectPath, _project);
    expect(t.worktree, '/home/u/BrainiacPlus/thread/progetto/${t.id}');
    expect(t.merge, ThreadMerge.open);
    expect(t.outputs.single.kind, ThreadOutputKind.branch);
    expect(queued.single.projectPath, t.worktree);
    expect(queued.single.prompt, contains(t.branch));

    await c.syncTasks([
      BackgroundTask(
        id: 'bgtask:1',
        prompt: 'p',
        projectPath: t.worktree!,
        planMode: false,
        status: TaskStatus.completed,
        createdAt: clock,
      ),
    ]);
    await c.message(t.id, 'ancora');
    expect(queued.last.projectPath, t.worktree);

    final merged = await c.setMerge(t.id, ThreadMerge.merged);
    expect(merged.merge, ThreadMerge.merged);
    expect(merged.worktree, isNull);
    expect(threadStateOf(merged), ThreadState.done);
    // Saved and read back the same.
    final again = await ProjectThreadsStore(
      () async => projectThreadsFileIn(dir, _project),
    ).load();
    expect(again.single.branch, t.branch);
    expect(again.single.baseBranch, 'main');
    expect(again.single.worktree, isNull);
  });

  test('a copy that fails: the thread works in the project', () async {
    final c = ProjectThreadsController(
      storeFor: (p) =>
          ProjectThreadsStore(() async => projectThreadsFileIn(dir, p)),
      enqueue: (prompt, {required projectPath}) {
        queued.add((prompt: prompt, projectPath: projectPath));
        return 'bgtask:${queued.length}';
      },
      makeCopy: (_, _) async => throw const FileSystemException('no'),
      now: () => clock,
    );
    final t = await c.open(projectPath: _project, title: 'A', goal: 'g');
    expect(t.branch, isNull);
    expect(queued.single.projectPath, _project);
  });
}
