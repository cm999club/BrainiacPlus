import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/autopilot_meter.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:brainiac_plus/features/ai_assistant/models/task_event.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/suspended_run_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// In-memory store so queue tests don't touch the filesystem.
class _MemStore implements BackgroundTaskStore {
  List<BackgroundTask> saved = const [];
  List<BackgroundTask> toLoad = const [];
  @override
  Future<List<BackgroundTask>> load() async => toLoad;
  @override
  Future<void> save(List<BackgroundTask> tasks) async => saved = List.of(tasks);
}

/// A store whose load waits for [release], to put an enqueue inside it, and
/// then throws [failWith] when there is one.
class _SlowStore implements BackgroundTaskStore {
  final _loaded = Completer<void>();
  List<BackgroundTask> saved = const [];
  List<BackgroundTask> toLoad = const [];
  Object? failWith;
  int saves = 0;
  void release() => _loaded.complete();
  @override
  Future<List<BackgroundTask>> load() async {
    await _loaded.future;
    if (failWith case final error?) throw error;
    return toLoad;
  }

  @override
  Future<void> save(List<BackgroundTask> tasks) async {
    saves++;
    saved = List.of(tasks);
  }
}

/// The file store, with every save it was asked for: a test waits for the
/// disk instead of guessing how long it takes.
class _TrackedFileStore implements BackgroundTaskStore, BackgroundTaskSetAside {
  _TrackedFileStore(File file)
    : _inner = JsonFileBackgroundTaskStore(() async => file);
  final JsonFileBackgroundTaskStore _inner;
  final saves = <Future<void>>[];

  @override
  Future<List<BackgroundTask>> load() => _inner.load();
  @override
  Future<bool> hasSetAside() => _inner.hasSetAside();
  @override
  Future<void> save(List<BackgroundTask> tasks) {
    final done = _inner.save(tasks);
    saves.add(done);
    return done;
  }
}

/// The task file, when it cannot be moved aside: the rename fails, while a
/// save's rename over it would go through.
class _NoRenameFile implements File {
  _NoRenameFile(this._file);
  final File _file;

  @override
  String get path => _file.path;
  @override
  Uri get uri => _file.uri;
  @override
  Directory get parent => _file.parent;
  @override
  Future<bool> exists() => _file.exists();
  @override
  Future<Uint8List> readAsBytes() => _file.readAsBytes();
  @override
  Future<File> rename(String newPath) async =>
      throw const FileSystemException('non si sposta');
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A store whose «is a file set aside?» waits for [release]: what happens
/// to a run in that wait.
class _SlowAsideStore extends _MemStore implements BackgroundTaskSetAside {
  final asked = Completer<void>();
  final _answer = Completer<bool>();
  void release() => _answer.complete(false);
  @override
  Future<bool> hasSetAside() {
    if (!asked.isCompleted) asked.complete();
    return _answer.future;
  }
}

AgentRunResult _result({
  int steps = 1,
  bool completed = true,
  String? summary,
}) {
  return AgentRunResult(
    steps: List.generate(
      steps,
      (_) => const AgentStep(assistantText: 'x', results: []),
    ),
    completed: completed,
    iterations: steps,
    summary: summary,
  );
}

/// Yields to the event loop a few times so the (un-awaited) worker can advance.
Future<void> pump([int times = 8]) async {
  for (var i = 0; i < times; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('BackgroundAgentQueue', () {
    test('drains queued tasks in order with a single worker', () async {
      final order = <String>[];
      var concurrent = 0;
      var maxConcurrent = 0;
      final queue = BackgroundAgentQueue(
        store: _MemStore(),
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async {
              concurrent++;
              maxConcurrent = concurrent > maxConcurrent
                  ? concurrent
                  : maxConcurrent;
              await Future<void>.delayed(Duration.zero);
              order.add(task.prompt);
              concurrent--;
              return _result();
            },
      );

      queue.enqueue('first');
      queue.enqueue('second');
      queue.enqueue('third');
      await pump();

      expect(order, ['first', 'second', 'third']);
      expect(maxConcurrent, 1, reason: 'only one worker may run at a time');
      expect(
        queue.state.tasks.every((t) => t.status == TaskStatus.completed),
        isTrue,
      );
      expect(queue.state.activeId, isNull);
    });

    test(
      'a failing task is marked failed and does not stall the queue',
      () async {
        final queue = BackgroundAgentQueue(
          store: _MemStore(),
          run:
              (
                task, {
                required onStep,
                required shouldContinue,
                required signal,
                required onTeamProgress,
              }) async {
                if (task.prompt == 'boom') throw StateError('kaboom');
                return _result(summary: 'ok');
              },
        );

        queue.enqueue('boom');
        queue.enqueue('good');
        await pump();

        final boom = queue.state.tasks.firstWhere((t) => t.prompt == 'boom');
        final good = queue.state.tasks.firstWhere((t) => t.prompt == 'good');
        expect(boom.status, TaskStatus.failed);
        expect(boom.error, contains('kaboom'));
        expect(
          good.status,
          TaskStatus.completed,
          reason: 'queue kept draining',
        );
        expect(good.summary, 'ok');
      },
    );

    test(
      'onStep updates live stepCount; final reflects result steps',
      () async {
        final queue = BackgroundAgentQueue(
          store: _MemStore(),
          run:
              (
                task, {
                required onStep,
                required shouldContinue,
                required signal,
                required onTeamProgress,
              }) async {
                onStep(const AgentStep(assistantText: 'a', results: []));
                onStep(const AgentStep(assistantText: 'b', results: []));
                return _result(steps: 2);
              },
        );
        queue.enqueue('work');
        await pump();
        expect(queue.state.tasks.single.stepCount, 2);
      },
    );

    test('completed tasks invoke onCompleted with the final record, steps '
        'and run result', () async {
      BackgroundTask? seenTask;
      int? seenSteps;
      AgentRunResult? seenResult;
      final queue = BackgroundAgentQueue(
        store: _MemStore(),
        onCompleted: (task, steps, result) {
          seenTask = task;
          seenSteps = steps.length;
          seenResult = result;
        },
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async => _result(steps: 3, summary: 'all done'),
      );
      queue.enqueue('record me');
      await pump();
      expect(seenTask!.prompt, 'record me');
      // The FINAL record — it must already carry the run's timing.
      expect(seenTask!.status, TaskStatus.completed);
      expect(seenTask!.startedAt, isNotNull);
      expect(seenTask!.finishedAt, isNotNull);
      expect(seenSteps, 3);
      expect(seenResult!.iterations, 3);
      expect(seenResult!.summary, 'all done');
    });

    test('a cancelled task never fires onCompleted', () async {
      final gate = Completer<void>();
      var completedCalls = 0;
      final queue = BackgroundAgentQueue(
        store: _MemStore(),
        onCompleted: (task, steps, result) => completedCalls++,
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async {
              await gate.future;
              return _result();
            },
      );
      final id = queue.enqueue('to be cancelled');
      await pump(2);
      queue.cancel(id);
      gate.complete();
      await pump();

      expect(queue.state.tasks.single.status, TaskStatus.cancelled);
      expect(completedCalls, 0);
    });

    test('a queued task can be cancelled before it runs', () async {
      final gate = Completer<void>();
      final queue = BackgroundAgentQueue(
        store: _MemStore(),
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async {
              if (task.prompt == 'slow') await gate.future;
              return _result();
            },
      );
      queue.enqueue('slow');
      final queuedId = queue.enqueue('victim');
      await pump(2); // 'slow' is now running and blocked on the gate

      queue.cancel(queuedId);
      final victim = queue.state.tasks.firstWhere((t) => t.id == queuedId);
      expect(victim.status, TaskStatus.cancelled);

      gate.complete();
      await pump();
      // 'victim' never ran (still cancelled), 'slow' finished.
      expect(
        queue.state.tasks.firstWhere((t) => t.id == queuedId).status,
        TaskStatus.cancelled,
      );
    });

    test(
      'a running task cancels cooperatively after the current step',
      () async {
        final gate = Completer<void>();
        var sawStop = false;
        final queue = BackgroundAgentQueue(
          store: _MemStore(),
          run:
              (
                task, {
                required onStep,
                required shouldContinue,
                required signal,
                required onTeamProgress,
              }) async {
                onStep(const AgentStep(assistantText: 'step', results: []));
                await gate.future;
                sawStop = !shouldContinue();
                return _result(completed: !sawStop);
              },
        );
        final id = queue.enqueue('long');
        await pump(2);
        expect(queue.state.tasks.single.status, TaskStatus.running);
        expect(queue.state.activeId, id);

        queue.cancel(id);
        gate.complete();
        await pump();

        expect(sawStop, isTrue, reason: 'runner observed shouldContinue=false');
        expect(queue.state.tasks.single.status, TaskStatus.cancelled);
        expect(queue.state.activeId, isNull);
      },
    );

    test(
      'guard blocks a request into a failed task without queuing it',
      () async {
        var ran = false;
        final queue = BackgroundAgentQueue(
          store: _MemStore(),
          guard: (prompt) =>
              prompt.contains('rm -rf') ? 'blocked: destructive' : null,
          run:
              (
                task, {
                required onStep,
                required shouldContinue,
                required signal,
                required onTeamProgress,
              }) async {
                ran = true;
                return _result();
              },
        );
        queue.enqueue('please rm -rf /');
        queue.enqueue('safe task');
        await pump();

        final blocked = queue.state.tasks.first;
        expect(blocked.status, TaskStatus.failed);
        expect(blocked.error, contains('blocked'));
        expect(
          queue.state.tasks.last.status,
          TaskStatus.completed,
          reason: 'a blocked task must not stall a good one',
        );
        expect(ran, isTrue);
      },
    );

    test('retry re-enqueues a finished task; dismiss removes it', () async {
      final queue = BackgroundAgentQueue(
        store: _MemStore(),
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async => _result(),
      );
      final id = queue.enqueue('do it');
      await pump();
      expect(queue.state.tasks.single.status, TaskStatus.completed);

      queue.retry(id);
      await pump();
      expect(queue.state.tasks.length, 2, reason: 'retry adds a fresh task');
      expect(queue.state.tasks.last.status, TaskStatus.completed);

      queue.dismiss(id);
      expect(queue.state.tasks.any((t) => t.id == id), isFalse);
    });

    test('onRemoved fires for a dismissed task and for trimmed ones', () async {
      final removed = <String>[];
      final queue = BackgroundAgentQueue(
        store: _MemStore(),
        maxFinished: 1,
        onRemoved: removed.add,
        now: () {
          _tick = _tick.add(const Duration(seconds: 1));
          return _tick;
        },
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async => _result(),
      );
      final first = queue.enqueue('one');
      await pump();
      final second = queue.enqueue('two');
      await pump();
      expect(removed, [first], reason: 'trimmed past maxFinished');

      queue.dismiss(second);
      expect(removed, [first, second]);
    });

    test(
      'a question waiting for an answer is not trimmed as finished',
      () async {
        // Un compito d\'ufficio fermo a una domanda non è finito: il tetto dei
        // finiti non lo butta fuori, né cancella la sua run su disco.
        const ref = AgentRef(
          kind: AgentRefKind.project,
          projectPath: '/home/u/rete7',
          agentId: 'gameplay',
        );
        var tick = DateTime.utc(2026, 11, 14, 9);
        final queue = BackgroundAgentQueue(
          store: _MemStore(),
          maxFinished: 1,
          now: () {
            tick = tick.add(const Duration(seconds: 1));
            return tick;
          },
          run:
              (
                task, {
                required onStep,
                required shouldContinue,
                required signal,
                required onTeamProgress,
              }) async => task.prompt == 'chiede'
              ? AgentRunResult(
                  steps: const [AgentStep(assistantText: 'x', results: [])],
                  completed: false,
                  iterations: 1,
                  askText: '⏸ Mi fermo: quale DB?',
                  resume: const SuspendedRun(
                    conversation: [AgentTurn('system', 's')],
                    request: 0,
                  ),
                )
              : _result(),
        );
        final asking = queue.enqueue('chiede', agent: ref);
        await pump();
        expect(
          queue.state.tasks.firstWhere((t) => t.id == asking).status,
          TaskStatus.needsInput,
        );

        queue.enqueue('uno');
        await pump();
        queue.enqueue('due');
        await pump();

        expect(
          queue.state.tasks.any((t) => t.id == asking),
          isTrue,
          reason: 'the waiting question stays in the Scheda',
        );
      },
    );

    test('finished tasks are capped at maxFinished', () async {
      final queue = BackgroundAgentQueue(
        store: _MemStore(),
        maxFinished: 2,
        // deterministic increasing ids via a fake clock
        now: () {
          _tick = _tick.add(const Duration(seconds: 1));
          return _tick;
        },
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async => _result(),
      );
      for (var i = 0; i < 5; i++) {
        queue.enqueue('t$i');
        await pump();
      }
      expect(queue.state.tasks.length, 2, reason: 'only 2 finished retained');
    });

    test('restore marks previously active tasks interrupted', () async {
      final store = _MemStore()
        ..toLoad = [
          _task('a', TaskStatus.running),
          _task('b', TaskStatus.queued),
          _task('c', TaskStatus.completed),
          _task('d', TaskStatus.failed),
        ];
      final queue = BackgroundAgentQueue(
        store: store,
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async => _result(),
      );
      await queue.restore();
      Map<String, TaskStatus> byId = {
        for (final t in queue.state.tasks) t.id: t.status,
      };
      expect(byId['a'], TaskStatus.interrupted);
      expect(byId['b'], TaskStatus.interrupted);
      expect(byId['c'], TaskStatus.completed);
      expect(byId['d'], TaskStatus.failed);
    });

    test('cancel of a running task fires the CancellationSignal', () async {
      CancellationSignal? seen;
      final started = Completer<void>();
      final unblock = Completer<void>();
      final queue = BackgroundAgentQueue(
        store: _MemStore(),
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async {
              seen = signal;
              started.complete();
              await unblock.future;
              return const AgentRunResult(
                steps: [],
                completed: false,
                iterations: 1,
              );
            },
      );
      final id = queue.enqueue('long task');
      await started.future;
      queue.cancel(id);
      expect(
        seen!.isCancelled,
        isTrue,
      ); // in-flight abort requested immediately
      unblock.complete();
      await pump();
      expect(queue.state.tasks.single.status, TaskStatus.cancelled);
    });

    test(
      'a run that throws while being cancelled ends cancelled, not failed',
      () async {
        final started = Completer<void>();
        final queue = BackgroundAgentQueue(
          store: _MemStore(),
          run:
              (
                task, {
                required onStep,
                required shouldContinue,
                required signal,
                required onTeamProgress,
              }) async {
                started.complete();
                // Abort surfaces as an exception from the transport layer.
                await Future<void>.delayed(const Duration(milliseconds: 50));
                throw Exception('socket closed by cancel');
              },
        );
        final id = queue.enqueue('t');
        await started.future;
        queue.cancel(id);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(queue.state.tasks.single.status, TaskStatus.cancelled);
      },
    );

    test(
      'onTeamProgress updates the task teamSubtasks live and persists',
      () async {
        final store = _MemStore();
        final queue = BackgroundAgentQueue(
          store: store,
          run:
              (
                task, {
                required onStep,
                required shouldContinue,
                required signal,
                required onTeamProgress,
              }) async {
                onTeamProgress(const [
                  TeamSubtaskState(
                    title: 'Build',
                    agentId: 'dashboard',
                    status: TeamSubtaskStatus.running,
                  ),
                  TeamSubtaskState(title: 'Test', agentId: 'test'),
                ]);
                return _result();
              },
        );
        queue.enqueue('team job');
        await pump();

        final task = queue.state.tasks.single;
        expect(task.teamSubtasks, hasLength(2));
        expect(task.teamSubtasks!.first.title, 'Build');
        // Progress must be persisted, not just held in memory — the panel state
        // survives a restart like every other task field.
        expect(
          store.saved.single.teamSubtasks,
          hasLength(2),
          reason: 'onTeamProgress must persist through the store',
        );
      },
    );

    test('onFinished fires with the final task record', () async {
      final finished = <BackgroundTask>[];
      final queue = BackgroundAgentQueue(
        store: _MemStore(),
        onFinished: (task, _) => finished.add(task),
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async => const AgentRunResult(
              steps: [],
              completed: true,
              iterations: 1,
              summary: 'ok',
            ),
      );
      queue.enqueue('t');
      await pump();
      expect(finished.single.status, TaskStatus.completed);
      expect(finished.single.summary, 'ok');
    });
  });

  group('the agent of a task (office, O1.3)', () {
    const ref = AgentRef(
      kind: AgentRefKind.project,
      projectPath: '/home/u/rete7',
      agentId: 'gameplay',
    );

    /// A queue whose runs stop to ask the first time and finish after;
    /// every task it runs, and the note each run was handed, are kept.
    ({
      BackgroundAgentQueue queue,
      List<BackgroundTask> ran,
      List<String?> notes,
    })
    asking() {
      final ran = <BackgroundTask>[];
      final notes = <String?>[];
      late BackgroundAgentQueue queue;
      queue = BackgroundAgentQueue(
        store: _MemStore(),
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async {
              ran.add(task);
              final from = queue.takeResume(task.id);
              notes.add(queue.takeResumeNote(task.id));
              return from == null
                  ? const AgentRunResult(
                      steps: [],
                      completed: false,
                      iterations: 1,
                      askText: '⏸ Mi fermo. Mi serve: quale motore?',
                      resume: SuspendedRun(
                        conversation: [AgentTurn('system', 's')],
                        request: 0,
                      ),
                    )
                  : _result(summary: 'fatto');
            },
      );
      return (queue: queue, ran: ran, notes: notes);
    }

    test('enqueue keeps the agent on the task; without one, as before', () {
      final queue = BackgroundAgentQueue(
        store: _MemStore(),
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) => Completer<AgentRunResult>().future,
      );
      final id = queue.enqueue(
        'fai la palla',
        projectPath: ref.projectPath,
        agent: ref,
      );
      expect(queue.state.tasks.single.id, id);
      expect(queue.state.tasks.single.agent, ref);
      queue.enqueue('altro');
      expect(queue.state.tasks.last.agent, isNull);
    });

    test('an agent with no project path given: the agent\'s project', () {
      final queue = BackgroundAgentQueue(
        store: _MemStore(),
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) => Completer<AgentRunResult>().future,
      );
      queue.enqueue('fai la palla', agent: ref);
      expect(queue.state.tasks.single.projectPath, ref.projectPath);
    });

    test('«Riprova» keeps the agent', () async {
      final queue = BackgroundAgentQueue(
        store: _MemStore(),
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async => throw StateError('rotto'),
      );
      final id = queue.enqueue(
        'fai la palla',
        projectPath: ref.projectPath,
        planMode: true,
        agent: ref,
      );
      await pump();
      expect(queue.state.tasks.single.status, TaskStatus.failed);
      queue.retry(id);
      await pump();
      final again = queue.state.tasks.last;
      expect(again.id, isNot(id));
      expect(again.agent, ref);
      expect(again.planMode, isTrue);
    });

    test('«Rispondi e riprendi»: the same task, the same agent, the answer as '
        'the note of the run that goes on — once', () async {
      final a = asking();
      final id = a.queue.enqueue(
        'fai la palla',
        projectPath: ref.projectPath,
        agent: ref,
      );
      await pump();
      expect(a.queue.state.tasks.single.status, TaskStatus.needsInput);
      expect(a.notes, [null]);

      a.queue.resume(id, answer: '  usa Box2D  ');
      await pump();
      final done = a.queue.state.tasks.single;
      expect(done.status, TaskStatus.completed);
      expect(a.ran.last.id, id);
      expect(a.ran.last.agent, ref);
      expect(a.notes.last, 'Risposta della persona: usa Box2D');
      expect(a.queue.takeResumeNote(id), isNull, reason: 'taken once');
    });

    test('«Lascia stare»: a task that waits for you closes as cancelled, '
        'says so in its summary, cannot go on and runs nothing', () async {
      final store = _MemStore();
      final ran = <BackgroundTask>[];
      late BackgroundAgentQueue queue;
      queue = BackgroundAgentQueue(
        store: store,
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async {
              ran.add(task);
              return const AgentRunResult(
                steps: [],
                completed: false,
                iterations: 1,
                askText: '⏸ Mi fermo. Mi serve: quale motore?',
                resume: SuspendedRun(
                  conversation: [AgentTurn('system', 's')],
                  request: 0,
                ),
              );
            },
      );
      final id = queue.enqueue('fai la palla', agent: ref);
      await pump();
      expect(queue.state.tasks.single.status, TaskStatus.needsInput);
      expect(queue.canResume(id), isTrue);

      queue.letGo(id);
      await pump();
      final t = queue.state.tasks.single;
      expect(t.status, TaskStatus.cancelled);
      expect(t.finishedAt, isNotNull);
      expect(t.summary, endsWith('Lasciato stare dalla persona.'));
      expect(t.summary, contains('quale motore?'), reason: 'history kept');
      expect(queue.canResume(id), isFalse);
      expect(ran, hasLength(1), reason: 'no work on the GPU');
      expect(store.saved.single.status, TaskStatus.cancelled);
    });

    test('«Lascia stare» leaves a queued or running task as it is', () async {
      final gate = Completer<AgentRunResult>();
      final queue = BackgroundAgentQueue(
        store: _MemStore(),
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) => gate.future,
      );
      final running = queue.enqueue('uno', agent: ref);
      final queued = queue.enqueue('due', agent: ref);
      await pump();
      queue.letGo(running);
      queue.letGo(queued);
      queue.letGo('nessuno');
      expect(queue.state.tasks.map((t) => t.status), [
        TaskStatus.running,
        TaskStatus.queued,
      ]);
      expect(queue.state.tasks.map((t) => t.summary), [null, null]);
      gate.complete(_result());
      await pump();
    });

    test('«Riprendi» without an answer goes on with no note of ours', () async {
      final a = asking();
      final id = a.queue.enqueue('fai la palla', agent: ref);
      await pump();
      a.queue.resume(id, answer: '   ');
      await pump();
      expect(a.queue.state.tasks.single.status, TaskStatus.completed);
      expect(a.notes, [null, null]);
    });

    test('an answer to a task that cannot go on is not kept', () async {
      final a = asking();
      final id = a.queue.enqueue('fai la palla', agent: ref);
      await pump();
      a.queue.resume(id, answer: 'sì');
      await pump();
      expect(a.queue.state.tasks.single.status, TaskStatus.completed);
      // Finished: nothing to resume, so nothing waits for its next run.
      a.queue.resume(id, answer: 'ancora');
      expect(a.queue.takeResumeNote(id), isNull);
    });

    test('the meter owner of a task is one per task, the same object every '
        'time', () {
      final queue = BackgroundAgentQueue(
        store: _MemStore(),
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) => Completer<AgentRunResult>().future,
      );
      final one = queue.enqueue('uno');
      final two = queue.enqueue('due');
      expect(
        identical(queue.inferenceOwnerOf(one), queue.inferenceOwnerOf(one)),
        isTrue,
      );
      expect(
        identical(queue.inferenceOwnerOf(one), queue.inferenceOwnerOf(two)),
        isFalse,
      );
      expect(queue.inferenceOwnerOf(one).taskId, one);
    });
  });

  group('JsonFileBackgroundTaskStore', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('bgstore'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('round-trips tasks through a file', () async {
      final store = JsonFileBackgroundTaskStore(
        () async => File('${dir.path}/tasks.json'),
      );
      final tasks = [
        _task('x', TaskStatus.completed),
        _task('y', TaskStatus.failed),
      ];
      await store.save(tasks);
      final loaded = await store.load();
      expect(loaded.map((t) => t.id), ['x', 'y']);
      expect(loaded.map((t) => t.status), [
        TaskStatus.completed,
        TaskStatus.failed,
      ]);
    });

    test('missing file loads as empty', () async {
      final store = JsonFileBackgroundTaskStore(
        () async => File('${dir.path}/nope.json'),
      );
      expect(await store.load(), isEmpty);
    });

    test('two saves in flight: the file is valid JSON and the last one wins, '
        'with no .tmp left', () async {
      final file = File('${dir.path}/tasks.json');
      final store = JsonFileBackgroundTaskStore(() async => file);
      final big = [
        for (var i = 0; i < 2000; i++)
          _task('big-$i-${'x' * 200}', TaskStatus.completed),
      ];
      final first = store.save(big);
      final second = store.save([_task('last', TaskStatus.failed)]);
      await Future.wait([first, second]);

      final decoded = jsonDecode(file.readAsStringSync()) as List;
      expect(decoded.map((e) => (e as Map)['id']), ['last']);
      expect(dir.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
    });

    test('a truncated file is not read as empty: it is set aside as '
        '.bad-<ms>, and the next save does not write over it', () async {
      final file = File('${dir.path}/tasks.json');
      const broken = '[{"id":"x","prompt":"p","status":"need';
      file.writeAsStringSync(broken);
      final store = JsonFileBackgroundTaskStore(() async => file);

      await expectLater(store.load(), throwsA(anything));
      await store.save([_task('new', TaskStatus.completed)]);

      final bad = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.contains('tasks.json.bad-'))
          .toList();
      expect(bad, hasLength(1));
      expect(bad.single.readAsStringSync(), broken);
      expect((await store.load()).map((t) => t.id), ['new']);
    });
  });

  group('JsonFileBackgroundTaskStore, una scrittura fallita', () {
    test('non ferma la catena: il save dopo scrive', () async {
      final dir = Directory.systemTemp.createTempSync('bgstore_fail');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/tasks.json');
      var calls = 0;
      final store = JsonFileBackgroundTaskStore(() async {
        if (calls++ == 0) throw const FileSystemException('disco pieno');
        return file;
      });

      final failed = store.save([_task('persa', TaskStatus.completed)]);
      final next = store.save([_task('dopo', TaskStatus.completed)]);
      await expectLater(failed, completes);
      await next;

      final decoded = jsonDecode(file.readAsStringSync()) as List;
      expect(decoded.map((e) => (e as Map)['id']), ['dopo']);
    });
  });

  group('restore con il file dei compiti illeggibile', () {
    const run = SuspendedRun(
      conversation: [AgentTurn('user', 'scegli il DB')],
      request: 1,
      dirty: {},
      endReason: SegmentEndReason.asked,
    );

    test('la run sospesa resta su disco: niente sweep su una lettura '
        'fallita', () async {
      final dir = Directory.systemTemp.createTempSync('bgstore_bad');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/background_tasks.json')
        ..writeAsStringSync('[{"id":"bgtask:1","prompt":"scegli il DB","st');
      final runs = MemorySuspendedRunStore()..saved['bgtask:1'] = run;
      final queue = BackgroundAgentQueue(
        store: JsonFileBackgroundTaskStore(() async => file),
        suspendedStore: runs,
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async => _result(),
      );
      addTearDown(queue.dispose);

      await expectLater(queue.restore(), completes);
      await pump();

      expect(runs.saved.keys, ['bgtask:1']);
    });

    test('al secondo avvio, con il .bad-* ancora lì, la run resta; tolto '
        'il .bad-*, lo sweep torna', () async {
      final dir = Directory.systemTemp.createTempSync('bgstore_bad2');
      addTearDown(() => dir.deleteSync(recursive: true));
      // Il primo avvio ha messo da parte il file rotto e salvato da capo.
      final file = File('${dir.path}/background_tasks.json')
        ..writeAsStringSync('[]');
      final bad = File('${dir.path}/background_tasks.json.bad-1789000000000')
        ..writeAsStringSync('[{"id":"bgtask:1","st');
      final runs = MemorySuspendedRunStore()..saved['bgtask:1'] = run;
      BackgroundAgentQueue launch() {
        final queue = BackgroundAgentQueue(
          store: JsonFileBackgroundTaskStore(() async => file),
          suspendedStore: runs,
          run:
              (
                task, {
                required onStep,
                required shouldContinue,
                required signal,
                required onTeamProgress,
              }) async => _result(),
        );
        addTearDown(queue.dispose);
        return queue;
      }

      await launch().restore();
      await pump();
      expect(runs.saved.keys, ['bgtask:1']);

      bad.deleteSync();
      await launch().restore();
      await pump();
      expect(runs.saved, isEmpty);
    });

    test('un file che non si è letto (non un JSON rotto) non viene mai '
        'sovrascritto: nessun save per tutta la sessione', () async {
      final store = _SlowStore()
        ..failWith = const FileSystemException('permesso negato');
      final runs = MemorySuspendedRunStore()..saved['bgtask:1'] = run;
      final queue = BackgroundAgentQueue(
        store: store,
        suspendedStore: runs,
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async => _result(),
      );
      addTearDown(queue.dispose);

      final pending = queue.restore();
      queue.enqueue('durante il caricamento');
      store.release();
      await pending;
      await pump();
      queue.enqueue('dopo');
      await pump();

      expect(
        queue.state.tasks.map((t) => t.status),
        everyElement(TaskStatus.completed),
        reason: 'la coda lavora lo stesso',
      );
      expect(store.saves, 0, reason: 'il file è ancora lì, non letto');
      expect(runs.saved.keys, ['bgtask:1']);
    });

    test(
      'file senza permesso di lettura: dopo un accodamento ha ancora i '
      'suoi byte, e all\'avvio dopo il compito e la sua run ci sono',
      () async {
        final dir = Directory.systemTemp.createTempSync('bgstore_noread');
        addTearDown(() => dir.deleteSync(recursive: true));
        final waiting = BackgroundTask(
          id: 'bgtask:1',
          prompt: 'scegli il DB',
          projectPath: '/home/u/rete7',
          planMode: false,
          status: TaskStatus.needsInput,
          createdAt: DateTime.utc(2026, 11, 14),
          agent: const AgentRef(
            kind: AgentRefKind.project,
            projectPath: '/home/u/rete7',
            agentId: 'gameplay',
          ),
          pendingAskJson: _request.toJson(),
        );
        final original = jsonEncode([waiting.toJson()]);
        final file = File('${dir.path}/background_tasks.json')
          ..writeAsStringSync(original);
        void chmod(String mode) => Process.runSync('chmod', [mode, file.path]);
        chmod('000');
        addTearDown(() => chmod('644'));
        try {
          file.readAsBytesSync();
          // Root legge comunque: qui il caso non si può costruire.
          markTestSkipped('il file si legge anche senza permessi');
          return;
        } on FileSystemException {
          // Illeggibile, come serve.
        }
        final runs = MemorySuspendedRunStore()..saved['bgtask:1'] = run;
        ({BackgroundAgentQueue queue, _TrackedFileStore store}) launch() {
          final store = _TrackedFileStore(file);
          final queue = BackgroundAgentQueue(
            store: store,
            suspendedStore: runs,
            run:
                (
                  task, {
                  required onStep,
                  required shouldContinue,
                  required signal,
                  required onTeamProgress,
                }) async => _result(),
          );
          addTearDown(queue.dispose);
          return (queue: queue, store: store);
        }

        final first = launch();
        await first.queue.restore();
        first.queue.enqueue('nuovo');
        await pump();
        await Future.wait(first.store.saves);

        chmod('644');
        expect(file.readAsStringSync(), original);
        expect(runs.saved.keys, ['bgtask:1']);

        final second = launch();
        await second.queue.restore();
        await pump();
        expect(second.queue.state.tasks.map((t) => t.id), ['bgtask:1']);
        expect(second.queue.canResume('bgtask:1'), isTrue);
        expect(runs.saved.keys, ['bgtask:1']);
      },
    );

    test('una run che si ferma a chiedere mentre restore aspetta di sapere '
        'se c\'è un file messo da parte non viene spazzata', () async {
      final store = _SlowAsideStore();
      final runs = MemorySuspendedRunStore();
      final queue = BackgroundAgentQueue(
        store: store,
        suspendedStore: runs,
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async => _question(),
      );
      addTearDown(queue.dispose);

      final pending = queue.restore();
      await store.asked.future;
      final id = queue.enqueue(
        'scegli il DB',
        agent: const AgentRef(
          kind: AgentRefKind.project,
          projectPath: '/home/u/rete7',
          agentId: 'gameplay',
        ),
      );
      await pump();
      expect(runs.saved.keys, [id], reason: 'ferma alla domanda, salvata');

      store.release();
      await pending;
      await pump();

      expect(runs.saved.keys, [id]);
      expect(queue.canResume(id), isTrue);
    });
  });

  group('restore con un accodamento durante il caricamento', () {
    BackgroundAgentQueue build(
      BackgroundTaskStore store,
      Completer<void> gate,
    ) => BackgroundAgentQueue(
      store: store,
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) async {
            await gate.future;
            return _result();
          },
    );

    test(
      'la storia caricata si unisce al compito accodato, non lo sostituisce',
      () async {
        final store = _SlowStore()
          ..toLoad = [
            _task('old-done', TaskStatus.completed),
            _task('old-run', TaskStatus.running),
          ];
        final gate = Completer<void>();
        final queue = build(store, gate);

        final pending = queue.restore();
        final id = queue.enqueue('nuovo dallo spool MCP');
        await pump();
        store.release();
        await pending;

        final byId = {for (final t in queue.state.tasks) t.id: t.status};
        expect(byId.keys, ['old-done', 'old-run', id]);
        expect(byId['old-done'], TaskStatus.completed);
        expect(byId['old-run'], TaskStatus.interrupted);
        expect(byId[id], TaskStatus.running);

        gate.complete();
        await pump();
        queue.dispose();
      },
    );

    test('nessun salvataggio mentre il caricamento è in volo', () async {
      final store = _SlowStore()
        ..toLoad = [_task('old-done', TaskStatus.completed)];
      final gate = Completer<void>();
      final queue = build(store, gate);

      final pending = queue.restore();
      final id = queue.enqueue('nuovo');
      await pump();
      expect(store.saves, 0, reason: 'un save qui scriverebbe solo «nuovo»');

      store.release();
      await pending;
      expect(store.saves, greaterThan(0));
      expect(store.saved.map((t) => t.id), ['old-done', id]);

      gate.complete();
      await pump();
      queue.dispose();
    });

    test('il caricamento trova un JSON rotto: il compito accodato nel '
        'frattempo va su disco appena atterra, senza aspettare che '
        'finisca', () async {
      final store = _SlowStore()..failWith = const FormatException('rotto');
      final gate = Completer<void>();
      final queue = build(store, gate);

      final pending = queue.restore();
      final id = queue.enqueue('nuovo');
      await pump();
      expect(store.saves, 0);

      store.release();
      await pending;
      expect(store.saved.map((t) => t.id), [id]);
      expect(store.saved.single.status, TaskStatus.running);

      gate.complete();
      await pump();
      queue.dispose();
    });

    test('lo stesso sul file vero: il compito nuovo è nel file, quello rotto '
        'resta intero nel .bad-*', () async {
      final dir = Directory.systemTemp.createTempSync('bgstore_flush');
      addTearDown(() => dir.deleteSync(recursive: true));
      const broken = '[{"id":"bgtask:1","prompt":"scegli il DB","st';
      final file = File('${dir.path}/background_tasks.json')
        ..writeAsStringSync(broken);
      final store = _TrackedFileStore(file);
      final gate = Completer<void>();
      final queue = build(store, gate);

      final pending = queue.restore();
      final id = queue.enqueue('nuovo');
      await pending;
      await Future.wait(store.saves);

      final rows = jsonDecode(file.readAsStringSync()) as List;
      expect(rows.map((r) => (r as Map)['id']), [id]);
      final bad = dir.listSync().whereType<File>().where(
        (f) => f.path.contains('.bad-'),
      );
      expect(bad.single.readAsStringSync(), broken);

      gate.complete();
      await pump();
      queue.dispose();
    });

    test('un JSON rotto che non si è potuto mettere da parte è ancora lì: '
        'il compito accodato non lo sovrascrive', () async {
      final dir = Directory.systemTemp.createTempSync('bgstore_stuck');
      addTearDown(() => dir.deleteSync(recursive: true));
      const broken = '[{"id":"bgtask:1","prompt":"scegli il DB","st';
      final file = File('${dir.path}/background_tasks.json')
        ..writeAsStringSync(broken);
      final store = _TrackedFileStore(_NoRenameFile(file));
      final gate = Completer<void>();
      final queue = build(store, gate);

      final pending = queue.restore();
      queue.enqueue('durante il caricamento');
      await pending;
      queue.enqueue('dopo');
      gate.complete();
      await pump();
      await Future.wait(store.saves);

      expect(file.readAsStringSync(), broken);
      expect(dir.listSync(), hasLength(1), reason: 'né copie né temporanei');
      queue.dispose();
    });
  });

  group('coda smontata mentre lavora', () {
    test('restore() che atterra dopo il dispose non lancia', () async {
      final store = _MemStore()
        ..toLoad = [_task('bgtask:1', TaskStatus.queued)];
      final queue = BackgroundAgentQueue(
        store: store,
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async => _result(),
      );

      // Il provider viene ricostruito — cambio del backend AI durante l'avvio
      // — mentre il caricamento da disco è ancora in volo.
      final pending = queue.restore();
      queue.dispose();

      await expectLater(pending, completes);
    });

    test(
      'un run in corso si ferma invece di lanciare dopo il dispose',
      () async {
        final gate = Completer<AgentRunResult>();
        final queue = BackgroundAgentQueue(
          store: _MemStore(),
          run:
              (
                task, {
                required onStep,
                required shouldContinue,
                required signal,
                required onTeamProgress,
              }) => gate.future,
        );

        queue.enqueue('lavoro lungo');
        await pump();

        // L'app si chiude a metà run: il worker deve smettere, non trasformare
        // la chiusura in «Tried to use BackgroundAgentQueue after dispose».
        queue.dispose();
        gate.complete(_result());
        await pump();
      },
    );

    test('enqueue su una coda morta non lancia', () {
      final queue = BackgroundAgentQueue(
        store: _MemStore(),
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async => _result(),
      )..dispose();

      expect(() => queue.enqueue('tardi'), returnsNormally);
    });
  });

  group('verdetto della run', () {
    Future<BackgroundTask> runWith(
      Future<AgentRunResult> Function() result, {
      int maxIterations = 12,
    }) async {
      final queue = BackgroundAgentQueue(
        store: _MemStore(),
        maxIterations: maxIterations,
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) => result(),
      );
      queue.enqueue('fai qualcosa');
      await pump();
      return queue.state.tasks.single;
    }

    test('una run che chiama un tool e si dichiara finita: passata', () async {
      final task = await runWith(
        () async => const AgentRunResult(
          steps: [
            AgentStep(
              assistantText: 'fatto',
              results: [
                ToolResult(
                  call: AgentToolCall(tool: ToolType.writeFile),
                  ok: true,
                  output: 'ok',
                ),
              ],
            ),
          ],
          completed: true,
          iterations: 1,
        ),
      );

      expect(task.outcome?.verdict, RunVerdict.passed);
      expect(task.outcome?.stopCode, StopCode.done);
    });

    test(
      'dice di aver finito senza aver chiamato niente: con riserva',
      () async {
        // È la prova che conta, non la dichiarazione dell'agente.
        final task = await runWith(
          () async => const AgentRunResult(
            steps: [AgentStep(assistantText: 'ho finito', results: [])],
            completed: true,
            iterations: 1,
          ),
        );

        expect(task.outcome?.verdict, RunVerdict.passedWithConditions);
        expect(task.outcome?.stopCode, StopCode.noOp);
      },
    );

    test(
      'chiama solo done: con riserva, non «ha fatto quello che le era chiesto»',
      () async {
        // Il `done` finale è ok per costruzione. Contarlo come prova rendeva
        // irraggiungibile il verdetto «non ha fatto niente»: bastava che il
        // modello dicesse «fatto» perché una run a vuoto fosse «passata».
        final task = await runWith(
          () async => const AgentRunResult(
            steps: [
              AgentStep(
                assistantText: 'fatto',
                results: [
                  ToolResult(
                    call: AgentToolCall(tool: ToolType.done, summary: 'Fatto'),
                    ok: true,
                    output: 'done',
                  ),
                ],
              ),
            ],
            completed: true,
            iterations: 1,
          ),
        );

        expect(task.outcome?.stopCode, StopCode.noOp);
        expect(task.outcome?.verdict, RunVerdict.passedWithConditions);
      },
    );

    test('legge un file e poi dice fatto: guardare non è fare', () async {
      final task = await runWith(
        () async => const AgentRunResult(
          steps: [
            AgentStep(
              assistantText: 'guardo',
              results: [
                ToolResult(
                  call: AgentToolCall(
                    tool: ToolType.readFile,
                    path: 'lib/main.dart',
                  ),
                  ok: true,
                  output: 'void main() {}',
                ),
              ],
            ),
            AgentStep(
              assistantText: 'fatto',
              results: [
                ToolResult(
                  call: AgentToolCall(tool: ToolType.done, summary: 'ok'),
                  ok: true,
                  output: 'done',
                ),
              ],
            ),
          ],
          completed: true,
          iterations: 2,
        ),
      );

      expect(task.outcome?.stopCode, StopCode.noOp);
    });

    test(
      'riscrive un file col contenuto che ha già: non è un cambiamento',
      () async {
        // L'esecutore non ha scritto niente e lo dice: la prova è quella.
        final task = await runWith(
          () async => const AgentRunResult(
            steps: [
              AgentStep(
                assistantText: 'scrivo',
                results: [
                  ToolResult(
                    call: AgentToolCall(
                      tool: ToolType.writeFile,
                      path: 'lib/a.dart',
                      content: 'void main() {}',
                    ),
                    ok: true,
                    output:
                        '${ToolResult.unchangedPrefix} lib/a.dart already has '
                        'exactly this content; nothing was written.',
                  ),
                  ToolResult(
                    call: AgentToolCall(tool: ToolType.done, summary: 'ok'),
                    ok: true,
                    output: 'done',
                  ),
                ],
              ),
            ],
            completed: true,
            iterations: 1,
          ),
        );

        expect(task.outcome?.stopCode, StopCode.noOp);
      },
    );

    test('un comando fallito non conta come cambiamento', () async {
      final task = await runWith(
        () async => const AgentRunResult(
          steps: [
            AgentStep(
              assistantText: 'provo',
              results: [
                ToolResult(
                  call: AgentToolCall(
                    tool: ToolType.run,
                    command: 'flutter test',
                  ),
                  ok: false,
                  output: 'Command exited with code 1.',
                ),
                ToolResult(
                  call: AgentToolCall(tool: ToolType.done, summary: 'ok'),
                  ok: true,
                  output: 'done',
                ),
              ],
            ),
          ],
          completed: true,
          iterations: 1,
        ),
      );

      expect(task.outcome?.stopCode, StopCode.noOp);
    });

    test('esaurisce i passi disponibili: con riserva, non successo', () async {
      final task = await runWith(
        () async => const AgentRunResult(
          steps: [
            AgentStep(
              assistantText: 'ancora',
              results: [
                ToolResult(
                  call: AgentToolCall(tool: ToolType.run),
                  ok: true,
                  output: '',
                ),
              ],
            ),
          ],
          completed: false,
          iterations: 4,
        ),
        maxIterations: 4,
      );

      expect(task.outcome?.stopCode, StopCode.iterationLimit);
    });

    test('il backend spento diventa un motivo, non «failed» e basta', () async {
      final task = await runWith(
        () async => throw Exception('Local LLM server not available'),
      );

      expect(task.status, TaskStatus.failed);
      expect(task.outcome?.stopCode, StopCode.backendUnavailable);
    });

    test('il verdetto sopravvive al salvataggio su disco', () async {
      final task = await runWith(
        () async => const AgentRunResult(
          steps: [AgentStep(assistantText: 'niente', results: [])],
          completed: true,
          iterations: 1,
        ),
      );

      final back = BackgroundTask.fromJson(task.toJson());
      expect(back.outcome?.stopCode, StopCode.noOp);
      expect(back.outcome?.rationale, task.outcome?.rationale);
    });

    test(
      'una run interrotta dal riavvio viene classificata al caricamento',
      () {
        final restored = BackgroundAgentQueue.sanitizeOnLoad([
          _task('bgtask:1', TaskStatus.running),
        ]);

        expect(restored.single.status, TaskStatus.interrupted);
        expect(restored.single.outcome?.stopCode, StopCode.interrupted);
      },
    );
  });

  group('events and the autopilot meter (O2 follow, task 2)', () {
    const ref = AgentRef(
      kind: AgentRefKind.project,
      projectPath: '/home/u/rete7',
      agentId: 'gameplay',
    );
    final t0 = DateTime.utc(2026, 11, 13, 9);

    /// (kind, seconds after t0, text, steps, status) of every event.
    List<(TaskEventKind?, int, String?, int?, String?)> shape(
      BackgroundTask t,
    ) => [
      for (final e in t.events)
        (e.kind, e.at.difference(t0).inSeconds, e.text, e.steps, e.status),
    ];

    test('the office task\'s whole life, from real times only: given, '
        'started, paused, answered, started again, ended', () async {
      final h = _Clocked(t0.subtract(const Duration(seconds: 1)));
      // Something else holds the one worker, so the task waits its turn.
      h.queue.enqueue('altro');
      h.at(t0);
      final id = h.queue.enqueue('scegli il DB', agent: ref);
      await pump();
      expect(h.task(id).status, TaskStatus.queued);

      h.at(t0.add(const Duration(seconds: 5)));
      h.finish('altro', _result());
      await pump();
      expect(h.task(id).status, TaskStatus.running);

      h.at(t0.add(const Duration(seconds: 65)));
      h.finish(
        'scegli il DB',
        AgentRunResult(
          steps: List.generate(
            4,
            (_) => const AgentStep(assistantText: 'x', results: []),
          ),
          completed: false,
          iterations: 4,
          askText: '⏸ Mi fermo: quale DB?\nMi serve: una scelta.',
          resume: const SuspendedRun(
            conversation: [AgentTurn('system', 's')],
            request: 0,
          ),
        ),
      );
      await pump();
      expect(h.task(id).status, TaskStatus.needsInput);

      // Another task holds the worker when the answer comes.
      h.at(t0.add(const Duration(seconds: 3500)));
      h.queue.enqueue('altro ancora');
      await pump();
      h.at(t0.add(const Duration(seconds: 3600)));
      h.queue.resume(id, answer: '  Postgres  ');
      await pump();
      expect(h.task(id).status, TaskStatus.queued);

      h.at(t0.add(const Duration(seconds: 3602)));
      h.finish('altro ancora', _result());
      await pump();
      expect(h.task(id).status, TaskStatus.running);
      expect(
        h.task(id).startedAt,
        t0.add(const Duration(seconds: 3602)),
        reason: 'startedAt keeps its meaning: the start of this round',
      );

      h.at(t0.add(const Duration(seconds: 3700)));
      h.finish('scegli il DB', _result(steps: 2));
      await pump();

      final done = h.task(id);
      expect(done.status, TaskStatus.completed);
      expect(done.createdAt, t0, reason: 'createdAt is never touched');
      expect(shape(done), [
        (TaskEventKind.given, 0, null, null, null),
        (TaskEventKind.started, 5, null, null, null),
        (TaskEventKind.paused, 65, '⏸ Mi fermo: quale DB?', 4, null),
        (TaskEventKind.answered, 3600, 'Postgres', null, null),
        (TaskEventKind.started, 3602, null, null, null),
        (TaskEventKind.ended, 3700, null, 2, 'completed'),
      ]);
      expect(
        h.store.saved.firstWhere((t) => t.id == id).events,
        hasLength(6),
        reason: 'the events reach the disk with the transitions',
      );
    });

    test('a task with no agent starts «queued», never «given»', () async {
      final h = _Clocked(t0);
      final id = h.queue.enqueue('fai una cosa');
      await pump();
      h.finish('fai una cosa', _result());
      await pump();
      final kinds = h.task(id).events.map((e) => e.kind).toList();
      expect(kinds, [
        TaskEventKind.queued,
        TaskEventKind.started,
        TaskEventKind.ended,
      ]);
    });

    test('a task the guard refuses: «queued», then «ended» failed', () {
      final queue = BackgroundAgentQueue(
        store: _MemStore(),
        guard: (_) => 'bloccato',
        now: () => t0,
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) => Completer<AgentRunResult>().future,
      );
      queue.enqueue('rm -rf /');
      expect(shape(queue.state.tasks.single), [
        (TaskEventKind.queued, 0, null, null, null),
        (TaskEventKind.ended, 0, null, null, 'failed'),
      ]);
    });

    test('«Annulla» on a running task: «cancelled» at the click, the state '
        'still running, then «ended» cancelled; a second click adds '
        'nothing', () async {
      final h = _Clocked(t0);
      final id = h.queue.enqueue('lungo', agent: ref);
      await pump();
      h.at(t0.add(const Duration(seconds: 10)));
      h.queue.cancel(id);
      expect(h.task(id).status, TaskStatus.running);
      expect(h.task(id).events.last.kind, TaskEventKind.cancelled);
      expect(h.task(id).events.last.at, t0.add(const Duration(seconds: 10)));
      h.queue.cancel(id);
      h.at(t0.add(const Duration(seconds: 12)));
      h.finish('lungo', _result(completed: false));
      await pump();
      expect(shape(h.task(id)), [
        (TaskEventKind.given, 0, null, null, null),
        (TaskEventKind.started, 0, null, null, null),
        (TaskEventKind.cancelled, 10, null, null, null),
        (TaskEventKind.ended, 12, null, 1, 'cancelled'),
      ]);
    });

    test('«Annulla» on a queued task: «cancelled» and «ended»', () async {
      final h = _Clocked(t0);
      h.queue.enqueue('primo');
      h.at(t0.add(const Duration(seconds: 1)));
      final id = h.queue.enqueue('secondo');
      await pump();
      h.at(t0.add(const Duration(seconds: 3)));
      h.queue.cancel(id);
      expect(h.task(id).status, TaskStatus.cancelled);
      expect(shape(h.task(id)), [
        (TaskEventKind.queued, 1, null, null, null),
        (TaskEventKind.cancelled, 3, null, null, null),
        (TaskEventKind.ended, 3, null, null, 'cancelled'),
      ]);
    });

    test('«Lascia stare»: «letGo», and the task is cancelled', () async {
      final h = _Clocked(t0);
      final id = h.queue.enqueue('chiede', agent: ref);
      await pump();
      h.finish('chiede', _asking());
      await pump();
      h.at(t0.add(const Duration(minutes: 30)));
      h.queue.letGo(id);
      final t = h.task(id);
      expect(t.status, TaskStatus.cancelled);
      expect(t.events.last.kind, TaskEventKind.letGo);
      expect(t.events.last.at, t0.add(const Duration(minutes: 30)));
    });

    test('«Riprendi» without an answer: «resumed», not «answered»', () async {
      final h = _Clocked(t0);
      final id = h.queue.enqueue('chiede', agent: ref);
      await pump();
      h.finish('chiede', _asking());
      await pump();
      h.queue.resume(id, answer: '   ');
      // The worker was free: the round starts at once.
      final events = h.task(id).events;
      expect(events.map((e) => e.kind).skip(events.length - 2), [
        TaskEventKind.resumed,
        TaskEventKind.started,
      ]);
      expect(events[events.length - 2].text, isNull);
    });

    test('«Riprova»: the new task starts with «retried» and the old id; the '
        'old one is left as it was', () async {
      final h = _Clocked(t0);
      final id = h.queue.enqueue('rotto', agent: ref);
      await pump();
      h.fail('rotto', StateError('rotto'));
      await pump();
      final before = h.task(id).events;
      h.at(t0.add(const Duration(minutes: 1)));
      h.queue.retry(id);
      final again = h.queue.state.tasks.last;
      expect(again.id, isNot(id));
      expect(again.events.first.kind, TaskEventKind.retried);
      expect(again.events.first.text, id);
      expect(again.events.where((e) => e.kind == TaskEventKind.given), isEmpty);
      expect(h.task(id).events, same(before));
      expect(before.last.kind, TaskEventKind.ended);
      expect(before.last.status, 'failed');
    });

    test('sixty transitions keep 48 events, the first «given» first', () async {
      final h = _Clocked(t0);
      final id = h.queue.enqueue('chiede sempre', agent: ref);
      await pump();
      h.finish('chiede sempre', _asking());
      await pump();
      for (var i = 0; i < 20; i++) {
        h.at(h.now.add(const Duration(seconds: 1)));
        h.queue.resume(id, answer: 'a$i');
        await pump();
        h.finish('chiede sempre', _asking());
        await pump();
      }
      final events = h.task(id).events;
      expect(events, hasLength(kTaskEventsMax));
      expect(events.first.kind, TaskEventKind.given);
      expect(events.last.kind, TaskEventKind.paused);
    });

    test('the meter: noteAutopilot sets it, noteStep adds to the segment, '
        'and neither writes to disk', () async {
      final h = _Clocked(t0);
      final id = h.queue.enqueue('guidato', agent: ref);
      await pump();
      final saves = h.store.saves;
      final m = AutopilotMeter(
        segments: 1,
        maxSegments: 8,
        activeSeconds: 120,
        maxMinutes: 90,
        generatedTokens: null,
        maxGeneratedTokens: 300000,
        segmentSteps: 0,
        maxSegmentSteps: 12,
        at: t0,
      );
      h.queue.noteAutopilot(id, 'Autopilota · segmento 2 di 8', meter: m);
      for (var i = 0; i < 3; i++) {
        h.queue.noteStep(id);
      }
      final t = h.task(id);
      expect(t.meter!.segmentSteps, m.segmentSteps + 3);
      expect(t.meter!.generatedTokens, isNull);
      expect(t.stepCount, 3);
      expect(t.autopilotLine, 'Autopilota · segmento 2 di 8');
      expect(h.store.saves, saves, reason: 'no write per step or per line');

      // A round that brings no meter of its own keeps the one it had.
      h.finish('guidato', _result());
      await pump();
      expect(h.task(id).meter!.segmentSteps, 3);
      expect(h.store.saved.single.meter!.segmentSteps, 3);
    });

    test('steps from the run count through noteStep, and the meter with '
        'them', () async {
      final h = _Clocked(t0);
      final id = h.queue.enqueue('guidato', agent: ref);
      await pump();
      h.queue.noteAutopilot(
        id,
        'riga',
        meter: AutopilotMeter(
          segments: 1,
          maxSegments: 8,
          activeSeconds: 0,
          maxMinutes: 90,
          generatedTokens: 1000,
          maxGeneratedTokens: 300000,
          segmentSteps: 0,
          maxSegmentSteps: 6,
          at: t0,
        ),
      );
      h.step('guidato');
      h.step('guidato');
      expect(h.task(id).stepCount, 2);
      expect(h.task(id).meter!.segmentSteps, 2);
    });

    test('the round\'s own meter wins at its end; a resumed round starts '
        'with none', () async {
      final h = _Clocked(t0);
      final id = h.queue.enqueue('guidato', agent: ref);
      await pump();
      final last = AutopilotMeter(
        segments: 2,
        maxSegments: 8,
        activeSeconds: 600,
        maxMinutes: 90,
        generatedTokens: 41000,
        maxGeneratedTokens: 300000,
        segmentSteps: 7,
        maxSegmentSteps: 12,
        at: t0,
      );
      h.finish(
        'guidato',
        AgentRunResult(
          steps: const [],
          completed: false,
          iterations: 1,
          askText: '⏸ Mi fermo.',
          resume: const SuspendedRun(
            conversation: [AgentTurn('system', 's')],
            request: 0,
          ),
          meter: last,
        ),
      );
      await pump();
      expect(h.task(id).meter, last);
      expect(h.store.saved.single.meter, last);

      h.queue.resume(id, answer: 'sì');
      await pump();
      expect(h.task(id).meter, isNull, reason: 'the meter is of the round');
    });

    test('without the autopilot the meter stays null', () async {
      final h = _Clocked(t0);
      final id = h.queue.enqueue('semplice');
      await pump();
      h.queue.noteStep(id);
      h.finish('semplice', _result());
      await pump();
      expect(h.task(id).meter, isNull);
      expect(h.task(id).toJson().containsKey('meter'), isFalse);
    });
  });

  group('i listener sanno quando una domanda si può riprendere', () {
    const ref = AgentRef(
      kind: AgentRefKind.project,
      projectPath: '/home/u/rete7',
      agentId: 'gameplay',
    );
    const run = SuspendedRun(
      conversation: [AgentTurn('user', 'scegli il DB')],
      request: 1,
      dirty: {},
      endReason: SegmentEndReason.asked,
    );

    test('dopo restore con la run su disco un listener riceve uno stato in '
        'cui canResume è vero', () async {
      final store = _MemStore()
        ..toLoad = [
          BackgroundTask(
            id: 'bgtask:1',
            prompt: 'scegli il DB',
            projectPath: '/home/u/rete7',
            planMode: false,
            status: TaskStatus.needsInput,
            createdAt: DateTime.utc(2026, 11, 14),
            agent: ref,
            pendingAskJson: _request.toJson(),
          ),
        ];
      final runs = MemorySuspendedRunStore()..saved['bgtask:1'] = run;
      final queue = BackgroundAgentQueue(
        store: store,
        suspendedStore: runs,
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async => _result(),
      );
      addTearDown(queue.dispose);
      final seen = <bool>[];
      queue.addListener(
        (_) => seen.add(queue.canResume('bgtask:1')),
        fireImmediately: false,
      );

      await queue.restore();
      await pump();

      expect(seen, isNotEmpty);
      expect(seen.last, isTrue);
    });

    test('restore senza domande in attesa non tocca resumeRevision', () async {
      final queue = BackgroundAgentQueue(
        store: _MemStore()..toLoad = [_task('bgtask:1', TaskStatus.completed)],
        suspendedStore: MemorySuspendedRunStore(),
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async => _result(),
      );
      addTearDown(queue.dispose);

      await queue.restore();
      await pump();

      expect(queue.state.resumeRevision, 0);
    });

    for (final (why, runs) in [
      (ResumeLost.tooBig, _RefusingRuns(throws: false)),
      (ResumeLost.notSaved, _RefusingRuns(throws: true)),
    ]) {
      test('una run che non si salva ($why) arriva ai listener', () async {
        final queue = BackgroundAgentQueue(
          store: _MemStore(),
          suspendedStore: runs,
          run:
              (
                task, {
                required onStep,
                required shouldContinue,
                required signal,
                required onTeamProgress,
              }) async => _question(),
        );
        addTearDown(queue.dispose);
        final seen = <ResumeLost?>[];
        queue.addListener(
          (s) => seen.add(queue.resumeLostOf(s.tasks.single.id)),
          fireImmediately: false,
        );

        final id = queue.enqueue('scegli il DB', agent: ref);
        await pump();

        expect(queue.resumeLostOf(id), why);
        expect(seen.last, why);
      });
    }
  });

  group('an office agent\'s question (O2 follow, task 4)', () {
    const ref = AgentRef(
      kind: AgentRefKind.project,
      projectPath: '/home/u/rete7',
      agentId: 'gameplay',
    );
    final t0 = DateTime.utc(2026, 11, 13, 9);

    test('the round ends at the question: «Serve te» with the questions on '
        'the task, the runner\'s line, «asked» with the title', () async {
      final h = _Clocked(t0);
      final id = h.queue.enqueue('scegli il DB', agent: ref);
      await pump();
      h.at(t0.add(const Duration(seconds: 40)));
      h.finish('scegli il DB', _question());
      await pump();

      final t = h.task(id);
      expect(t.status, TaskStatus.needsInput);
      expect(t.pendingAskJson, _request.toJson());
      expect(t.pendingAsk!.id, _request.id);
      expect(t.pendingAsk!.questions, hasLength(2));
      expect(t.summary, '⏸ Mi fermo a chiederti: DB? (+1 domanda)');
      expect(t.outcome!.stopCode, StopCode.question);
      expect(h.queue.canResume(id), isTrue);
      expect(t.events.last.kind, TaskEventKind.asked);
      expect(t.events.last.text, 'DB?');
      expect(t.events.last.steps, 2);
      expect(t.events.last.at, t0.add(const Duration(seconds: 40)));
      expect(
        h.store.saved.firstWhere((s) => s.id == id).pendingAskJson,
        _request.toJson(),
        reason: 'saved with the transition',
      );
    });

    test('an answer to another question does not start: false, nothing '
        'changes, no event', () async {
      final h = _Clocked(t0);
      final id = h.queue.enqueue('scegli il DB', agent: ref);
      await pump();
      h.finish('scegli il DB', _question());
      await pump();
      final before = h.task(id);

      expect(h.queue.resume(id, answer: 'Postgres', askId: 'altro'), isFalse);
      expect(h.queue.resume(id, answer: 'Postgres'), isFalse);

      final after = h.task(id);
      expect(after.status, TaskStatus.needsInput);
      expect(after.events, hasLength(before.events.length));
      expect(h.queue.canResume(id), isTrue, reason: 'still waiting for you');
    });

    test('the answer to this question starts; the questions stay until the '
        'resumed round ends, then go', () async {
      final h = _Clocked(t0);
      h.queue.enqueue('altro');
      h.at(t0.add(const Duration(seconds: 1)));
      final id = h.queue.enqueue('scegli il DB', agent: ref);
      await pump();
      h.finish('altro', _result());
      await pump();
      h.finish('scegli il DB', _question());
      await pump();
      h.at(t0.add(const Duration(seconds: 2)));
      h.queue.enqueue('altro ancora');
      await pump();

      expect(
        h.queue.resume(id, answer: '"DB?" → "Postgres"', askId: _request.id),
        isTrue,
      );
      expect(h.task(id).status, TaskStatus.queued);
      expect(h.task(id).pendingAskJson, isNotNull);
      expect(h.task(id).events.last.kind, TaskEventKind.answered);

      h.finish('altro ancora', _result());
      await pump();
      expect(h.task(id).status, TaskStatus.running);
      expect(h.task(id).pendingAskJson, isNotNull);

      h.finish('scegli il DB', _result());
      await pump();
      final done = h.task(id);
      expect(done.status, TaskStatus.completed);
      expect(done.pendingAskJson, isNull);
      expect(done.toJson().containsKey('pendingAsk'), isFalse);
    });

    test('a resumed round that fails keeps the questions and the answer in '
        'sight', () async {
      final h = _Clocked(t0);
      final id = h.queue.enqueue('scegli il DB', agent: ref);
      await pump();
      h.finish('scegli il DB', _question());
      await pump();

      h.queue.resume(id, answer: 'Postgres', askId: _request.id);
      await pump();
      h.fail('scegli il DB', StateError('nessun lavoro fatto'));
      await pump();

      final t = h.task(id);
      expect(t.status, TaskStatus.failed);
      expect(t.pendingAskJson, _request.toJson());
      final kinds = t.events.map((e) => e.kind).toList();
      expect(kinds.skip(kinds.length - 3), [
        TaskEventKind.answered,
        TaskEventKind.started,
        TaskEventKind.ended,
      ]);
      expect(t.events.last.status, 'failed');
    });

    test(
      'a round asking again replaces the questions with the new ones',
      () async {
        final h = _Clocked(t0);
        final id = h.queue.enqueue('scegli il DB', agent: ref);
        await pump();
        h.finish('scegli il DB', _question());
        await pump();
        h.queue.resume(id, answer: 'Postgres', askId: _request.id);
        await pump();
        const next = InteractionRequest(
          id: 'ask-2-2',
          kind: InteractionKind.question,
          title: 'Porta?',
          questions: [
            InteractionQuestion(
              header: 'Porta',
              question: 'Porta?',
              options: [
                InteractionOption(label: '5432'),
                InteractionOption(label: '5433'),
              ],
            ),
          ],
        );
        h.finish('scegli il DB', _question(next));
        await pump();
        expect(h.task(id).pendingAsk!.id, 'ask-2-2');
        expect(
          h.queue.resume(id, answer: 'x', askId: _request.id),
          isFalse,
          reason: 'an answer to the old question never starts the new one',
        );
      },
    );

    test('«Lascia stare» clears the questions; «Riprova» does not copy '
        'them', () async {
      final h = _Clocked(t0);
      final id = h.queue.enqueue('scegli il DB', agent: ref);
      await pump();
      h.finish('scegli il DB', _question());
      await pump();

      h.queue.letGo(id);
      expect(h.task(id).pendingAskJson, isNull);

      h.at(t0.add(const Duration(seconds: 1)));
      h.queue.retry(id);
      final again = h.queue.state.tasks.last;
      expect(again.id, isNot(id));
      expect(again.pendingAskJson, isNull);
    });

    test('a resumed round where no segment ran (the engine down for the '
        'whole wait) goes back to its question, resumable again', () async {
      final h = _Clocked(t0);
      final id = h.queue.enqueue('scegli il DB', agent: ref);
      await pump();
      h.finish('scegli il DB', _question());
      await pump();
      expect(
        h.queue.resume(id, answer: 'Postgres', askId: _request.id),
        isTrue,
      );
      await pump();
      final handed = h.taken['scegli il DB'];
      expect(handed, isNotNull);
      h.at(t0.add(const Duration(minutes: 40)));
      // The driver's ask after the engine wait: no steps, the same run.
      h.finish(
        'scegli il DB',
        AgentRunResult(
          steps: const [],
          completed: false,
          iterations: 0,
          endReason: SegmentEndReason.transport,
          transportKind: TransportKind.backendDown,
          askText: '⏸ **Mi fermo.** Il motore non risponde.',
          resume: handed,
        ),
      );
      await pump();

      final t = h.task(id);
      expect(t.status, TaskStatus.needsInput);
      expect(t.pendingAskJson, _request.toJson());
      expect(t.error, isNull);
      expect(h.queue.canResume(id), isTrue);
      expect(t.events.last.kind, TaskEventKind.paused);
      expect(t.events.last.text, contains('Il motore AI non ha risposto'));
      expect(
        h.queue.resume(id, answer: 'Postgres', askId: _request.id),
        isTrue,
        reason: 'the same question takes the answer again',
      );
    });

    test('a resumed round that ran a segment is not taken back', () async {
      final h = _Clocked(t0);
      final id = h.queue.enqueue('scegli il DB', agent: ref);
      await pump();
      h.finish('scegli il DB', _question());
      await pump();
      h.queue.resume(id, answer: 'Postgres', askId: _request.id);
      await pump();
      h.finish(
        'scegli il DB',
        const AgentRunResult(
          steps: [AgentStep(assistantText: 'x', results: [])],
          completed: false,
          iterations: 1,
          endReason: SegmentEndReason.transport,
          transportKind: TransportKind.backendDown,
          resume: SuspendedRun(
            conversation: [AgentTurn('system', 's'), AgentTurn('user', 'u')],
            request: 0,
          ),
        ),
      );
      await pump();
      expect(h.task(id).status, TaskStatus.failed);
      expect(h.task(id).pendingAskJson, isNull);
    });

    test('a resumed run that fails before taking its resume goes back to '
        'its question', () async {
      var runs = 0;
      late BackgroundAgentQueue queue;
      queue = BackgroundAgentQueue(
        store: _MemStore(),
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async {
              runs++;
              if (runs == 1) return _question();
              // The provider's early throw: the engine down, the autopilot
              // off, before `takeResume`.
              throw Exception('Local LLM server not available');
            },
      );
      addTearDown(queue.dispose);
      final id = queue.enqueue('scegli il DB', agent: ref);
      await pump();
      expect(queue.resume(id, answer: 'Postgres', askId: _request.id), isTrue);
      await pump();

      final t = queue.state.tasks.single;
      expect(runs, 2);
      expect(t.status, TaskStatus.needsInput);
      expect(t.pendingAskJson, _request.toJson());
      expect(queue.canResume(id), isTrue);
      expect(queue.takeResumeNote(id), isNull, reason: 'nothing left over');
    });

    test('«Annulla» on an answered task still queued lets go of its run and '
        'its answer', () async {
      final h = _Clocked(t0);
      h.queue.enqueue('altro');
      h.at(t0.add(const Duration(seconds: 1)));
      final id = h.queue.enqueue('scegli il DB', agent: ref);
      await pump();
      h.finish('altro', _result());
      await pump();
      h.finish('scegli il DB', _question());
      await pump();
      h.at(t0.add(const Duration(seconds: 2)));
      h.queue.enqueue('altro ancora');
      await pump();
      h.queue.resume(id, answer: 'Postgres', askId: _request.id);
      expect(h.task(id).status, TaskStatus.queued);

      h.queue.cancel(id);

      expect(h.task(id).status, TaskStatus.cancelled);
      expect(h.queue.takeResume(id), isNull);
      expect(h.queue.takeResumeNote(id), isNull);
      expect(h.queue.canResume(id), isFalse);
    });

    test('«Ricomincia» on a task waiting on its question lets the old one '
        'go: no second run of the same request can be answered', () async {
      final h = _Clocked(t0);
      final id = h.queue.enqueue('scegli il DB', agent: ref);
      await pump();
      h.finish('scegli il DB', _question());
      await pump();

      h.at(t0.add(const Duration(seconds: 1)));
      h.queue.retry(id);

      final old = h.task(id);
      expect(old.status, TaskStatus.cancelled);
      expect(old.pendingAskJson, isNull);
      expect(h.queue.canResume(id), isFalse);
      expect(
        h.queue.resume(id, answer: 'Postgres', askId: _request.id),
        isFalse,
      );
      final again = h.queue.state.tasks.last;
      expect(again.id, isNot(id));
      expect(again.events.first.kind, TaskEventKind.retried);
    });

    test('on load, an answered task whose round never started waits on its '
        'question again; any other queued task is interrupted', () {
      final asked = DateTime.utc(2026, 11, 13, 18);
      final waiting = BackgroundTask(
        id: 'a',
        prompt: 'scegli il DB',
        projectPath: ref.projectPath,
        planMode: false,
        agent: ref,
        status: TaskStatus.queued,
        createdAt: t0,
        pendingAskJson: _request.toJson(),
        events: [
          TaskEvent(TaskEventKind.asked, asked, text: 'DB?'),
          TaskEvent(
            TaskEventKind.answered,
            asked.add(const Duration(hours: 1)),
          ),
        ],
      );
      final plain = _task('b', TaskStatus.queued);
      final out = BackgroundAgentQueue.sanitizeOnLoad([waiting, plain]);
      expect(out.first.status, TaskStatus.needsInput);
      expect(out.first.pendingAskJson, _request.toJson());
      expect(out.first.finishedAt, asked);
      expect(out.last.status, TaskStatus.interrupted);
    });

    test('a task with no agent never keeps questions on itself', () async {
      final h = _Clocked(t0);
      final id = h.queue.enqueue('semplice');
      await pump();
      h.finish('semplice', _question());
      await pump();
      final t = h.task(id);
      expect(t.pendingAskJson, isNull);
      expect(t.toJson().containsKey('pendingAsk'), isFalse);
      expect(t.events.last.kind, TaskEventKind.paused);
    });
  });
}

const _request = InteractionRequest(
  id: 'ask-1-1',
  kind: InteractionKind.question,
  title: 'DB?',
  questions: [
    InteractionQuestion(
      header: 'DB',
      question: 'DB?',
      options: [
        InteractionOption(label: 'Postgres'),
        InteractionOption(label: 'SQLite'),
      ],
    ),
    InteractionQuestion(
      header: 'Cache',
      question: 'Cache?',
      options: [
        InteractionOption(label: 'Redis'),
        InteractionOption(label: 'Nessuna'),
      ],
    ),
  ],
);

/// A round that stopped at `ask`, as the runner ends it.
AgentRunResult _question([InteractionRequest request = _request]) =>
    AgentRunResult(
      steps: const [
        AgentStep(assistantText: 'x', results: []),
        AgentStep(assistantText: 'y', results: []),
      ],
      completed: false,
      iterations: 2,
      endReason: SegmentEndReason.asked,
      askText: request.questions.length > 1
          ? '⏸ Mi fermo a chiederti: ${request.title} (+1 domanda)'
          : '⏸ Mi fermo a chiederti: ${request.title}',
      resume: const SuspendedRun(
        conversation: [AgentTurn('system', 's')],
        request: 0,
      ),
      pendingAsk: request,
    );

/// A store of suspended runs that never keeps one: too big ([throws]
/// false), or a disk that fails.
class _RefusingRuns extends MemorySuspendedRunStore {
  _RefusingRuns({required this.throws});
  final bool throws;
  @override
  Future<bool> save(String taskId, SuspendedRun r) async {
    if (throws) throw const FileSystemException('disco pieno');
    return false;
  }
}

/// A store that counts its writes.
class _CountingStore extends _MemStore {
  int saves = 0;
  @override
  Future<void> save(List<BackgroundTask> tasks) async {
    saves++;
    await super.save(tasks);
  }
}

AgentRunResult _asking() => const AgentRunResult(
  steps: [],
  completed: false,
  iterations: 1,
  askText: '⏸ Mi fermo.',
  resume: SuspendedRun(conversation: [AgentTurn('system', 's')], request: 0),
);

/// A queue on a clock moved by hand, whose runs end when the test says so
/// (by prompt: the latest run of that prompt).
class _Clocked {
  _Clocked(this.now) {
    queue = BackgroundAgentQueue(
      store: store,
      now: () => now,
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) {
            taken[task.prompt] = queue.takeResume(task.id);
            queue.takeResumeNote(task.id);
            final c = Completer<AgentRunResult>();
            _runs[task.prompt] = c;
            _steps[task.prompt] = onStep;
            return c.future;
          },
    );
  }

  DateTime now;
  final store = _CountingStore();
  late final BackgroundAgentQueue queue;
  final _runs = <String, Completer<AgentRunResult>>{};

  /// The resume each prompt's latest run took.
  final taken = <String, SuspendedRun?>{};
  final _steps = <String, void Function(AgentStep)>{};

  void at(DateTime t) => now = t;

  BackgroundTask task(String id) =>
      queue.state.tasks.firstWhere((t) => t.id == id);

  void finish(String prompt, AgentRunResult result) =>
      _runs.remove(prompt)!.complete(result);

  void fail(String prompt, Object error) =>
      _runs.remove(prompt)!.completeError(error);

  void step(String prompt) =>
      _steps[prompt]!(const AgentStep(assistantText: 's', results: []));
}

DateTime _tick = DateTime.utc(2026, 1, 1);

BackgroundTask _task(String id, TaskStatus status) => BackgroundTask(
  id: id,
  prompt: 'p-$id',
  projectPath: null,
  planMode: false,
  status: status,
  createdAt: DateTime.utc(2026, 1, 1),
);
