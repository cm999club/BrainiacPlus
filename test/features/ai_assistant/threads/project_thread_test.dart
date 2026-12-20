import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/project_thread.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/project_threads_store.dart';
import 'package:flutter_test/flutter_test.dart';

final _t0 = DateTime.utc(2026, 12, 2, 10);

ProjectThread _thread({
  List<String> tasks = const [],
  TaskStatus? last,
  ThreadResolution resolution = ThreadResolution.open,
}) => ProjectThread(
  id: 'th_abc',
  projectPath: '/home/u/progetto',
  title: 'Sistema il login',
  goal: 'Il login non parte su Safari',
  createdAt: _t0,
  updatedAt: _t0,
  taskIds: tasks,
  lastTaskStatus: last,
  resolution: resolution,
);

BackgroundTask _task(String id, TaskStatus status, {RunVerdict? verdict}) =>
    BackgroundTask(
      id: id,
      prompt: 'p',
      projectPath: '/home/u/progetto',
      planMode: false,
      status: status,
      createdAt: _t0,
      outcome: verdict == null
          ? null
          : RunOutcome(
              verdict: verdict,
              stopCode: StopCode.done,
              rationale: 'r',
            ),
    );

void main() {
  group('threadStateOf', () {
    test('a thread with no task yet is about to work', () {
      expect(threadStateOf(_thread()), ThreadState.working);
    });

    test('the latest task decides', () {
      final t = _thread(tasks: ['a', 'b']);
      expect(
        threadStateOf(t, _task('b', TaskStatus.running)),
        ThreadState.working,
      );
      expect(
        threadStateOf(t, _task('b', TaskStatus.needsInput)),
        ThreadState.blocked,
      );
      expect(
        threadStateOf(t, _task('b', TaskStatus.completed)),
        ThreadState.reviewReady,
      );
      expect(
        threadStateOf(t, _task('b', TaskStatus.interrupted)),
        ThreadState.failed,
      );
      expect(
        threadStateOf(t, _task('b', TaskStatus.cancelled)),
        ThreadState.stopped,
      );
    });

    test('a completed task with a failed or blocked verdict is not review', () {
      final t = _thread(tasks: ['b']);
      expect(
        threadStateOf(
          t,
          _task('b', TaskStatus.completed, verdict: RunVerdict.failed),
        ),
        ThreadState.failed,
      );
      expect(
        threadStateOf(
          t,
          _task('b', TaskStatus.completed, verdict: RunVerdict.blocked),
        ),
        ThreadState.blocked,
      );
    });

    test('an older task of the thread does not decide', () {
      final t = _thread(tasks: ['a', 'b'], last: TaskStatus.running);
      expect(
        threadStateOf(t, _task('a', TaskStatus.failed)),
        ThreadState.working,
      );
    });

    test('a pruned task falls back on the last status seen', () {
      final t = _thread(tasks: ['b'], last: TaskStatus.completed);
      expect(threadStateOf(t), ThreadState.reviewReady);
    });

    test('the person decides over the task', () {
      final running = _task('b', TaskStatus.running);
      expect(
        threadStateOf(
          _thread(tasks: ['b'], resolution: ThreadResolution.accepted),
          running,
        ),
        ThreadState.done,
      );
      expect(
        threadStateOf(
          _thread(tasks: ['b'], resolution: ThreadResolution.stopped),
          running,
        ),
        ThreadState.stopped,
      );
    });
  });

  group('ProjectThread', () {
    test('a new round reopens the thread and clears the old verdict', () {
      final t = syncThreadWithTask(
        _thread(tasks: ['a'], resolution: ThreadResolution.accepted),
        _task('a', TaskStatus.completed, verdict: RunVerdict.failed),
        at: _t0,
      );
      final next = t.withTask('b', at: _t0.add(const Duration(minutes: 1)));
      expect(next.taskIds, ['a', 'b']);
      expect(next.resolution, ThreadResolution.open);
      expect(next.lastTaskStatus, TaskStatus.queued);
      expect(next.lastVerdict, isNull);
      expect(threadStateOf(next), ThreadState.working);
    });

    test('sync keeps status and verdict, ignores other tasks', () {
      final t = _thread(tasks: ['a']);
      final synced = syncThreadWithTask(
        t,
        _task('a', TaskStatus.completed, verdict: RunVerdict.passed),
        at: _t0.add(const Duration(minutes: 5)),
      );
      expect(synced.lastTaskStatus, TaskStatus.completed);
      expect(synced.lastVerdict, RunVerdict.passed);
      expect(synced.updatedAt, _t0.add(const Duration(minutes: 5)));
      expect(
        identical(
          syncThreadWithTask(t, _task('x', TaskStatus.failed), at: _t0),
          t,
        ),
        isTrue,
      );
    });

    test('outputs do not repeat and keep at most the newest', () {
      var t = _thread();
      t = t.withOutputs(const [
        ThreadOutput(kind: ThreadOutputKind.file, ref: 'a.txt'),
        ThreadOutput(kind: ThreadOutputKind.file, ref: 'a.txt'),
      ]);
      expect(t.outputs, hasLength(1));
      t = t.withOutputs([
        for (var i = 0; i < kThreadOutputsMax + 5; i++)
          ThreadOutput(kind: ThreadOutputKind.file, ref: 'f$i'),
      ]);
      expect(t.outputs, hasLength(kThreadOutputsMax));
      expect(t.outputs.last.ref, 'f${kThreadOutputsMax + 4}');
    });

    test('JSON round trip keeps unknown keys and drops bad outputs', () {
      final json = {
        ..._thread(tasks: ['a'], last: TaskStatus.needsInput).toJson(),
        'branch': 'thread/login',
        'merge': 'open',
        'outputs': [
          {'kind': 'link', 'ref': 'https://github.com/o/r/pull/1'},
          {'kind': 'boh', 'ref': 'x'},
          'non un oggetto',
        ],
        'futuro': {'x': 1},
      };
      final t = ProjectThread.fromJson(json);
      expect(t.branch, 'thread/login');
      expect(t.merge, ThreadMerge.open);
      expect(t.outputs.single.kind, ThreadOutputKind.link);
      expect(t.lastTaskStatus, TaskStatus.needsInput);
      expect(t.toJson()['futuro'], {'x': 1});
      expect(threadStateOf(t), ThreadState.blocked);
    });

    test('a row without a valid id is refused', () {
      expect(
        () => ProjectThread.fromJson({'id': '../x', 'projectPath': '/p'}),
        throwsFormatException,
      );
    });

    test('new ids skip the taken ones', () {
      final first = newThreadId(now: _t0);
      expect(isThreadId(first), isTrue);
      final second = newThreadId(now: _t0, taken: {first});
      expect(second, isNot(first));
      expect(isThreadId(second), isTrue);
    });

    test('open threads come first, blocked before review before working', () {
      final now = _t0;
      ProjectThread mk(String id, TaskStatus s, int minutes) => ProjectThread(
        id: id,
        projectPath: '/p',
        title: id,
        goal: '',
        createdAt: now,
        updatedAt: now.add(Duration(minutes: minutes)),
        taskIds: const ['t'],
        lastTaskStatus: s,
      );
      final sorted = sortThreads([
        mk('th_done', TaskStatus.failed, 9),
        mk('th_work', TaskStatus.running, 8),
        mk('th_rev', TaskStatus.completed, 1),
        mk('th_block', TaskStatus.needsInput, 0),
      ], threadStateOf);
      expect(
        [for (final t in sorted) t.id],
        ['th_block', 'th_rev', 'th_work', 'th_done'],
      );
    });
  });

  group('ProjectThreadsStore', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('threads_'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('save and load round trip, one file per project', () async {
      final file = projectThreadsFileIn(dir, '/home/u/progetto');
      expect(file.path, contains('/project_threads/threads_progetto_'));
      final store = ProjectThreadsStore(() async => file);
      expect(await store.load(), isEmpty);
      await store.save([
        _thread(tasks: ['a']),
      ]);
      final back = await store.load();
      expect(back.single.id, 'th_abc');
      expect(back.single.taskIds, ['a']);
    });

    test('a file that does not decode is set aside and reported', () async {
      final file = projectThreadsFileIn(dir, '/p')..writeAsStringSync('{rotto');
      final store = ProjectThreadsStore(() async => file);
      await expectLater(store.load(), throwsFormatException);
      expect(file.existsSync(), isFalse);
      final aside = file.parent.listSync().where(
        (e) => e.path.contains('.bad-'),
      );
      expect(aside, hasLength(1));
    });

    test('a bad row is skipped, copied aside, and left out after', () async {
      final file = projectThreadsFileIn(dir, '/p')
        ..writeAsStringSync(
          '[{"id":"th_ok","projectPath":"/p"},{"id":"no"},'
          '{"id":"th_ok","projectPath":"/p"}]',
        );
      final store = ProjectThreadsStore(() async => file);
      expect([for (final t in await store.load()) t.id], ['th_ok']);
      expect(
        file.parent.listSync().where((e) => e.path.contains('.bad-')),
        hasLength(1),
      );
      // Rewritten with the good rows: the next launch copies nothing.
      expect([for (final t in await store.load()) t.id], ['th_ok']);
      expect(
        file.parent.listSync().where((e) => e.path.contains('.bad-')),
        hasLength(1),
      );
    });
  });
}
