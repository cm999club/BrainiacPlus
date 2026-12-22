import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ask_tool.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_driver.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/team_orchestrator.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemStore implements BackgroundTaskStore {
  List<BackgroundTask> toLoad = const [];
  @override
  Future<List<BackgroundTask>> load() async => toLoad;
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

String _write(String f) =>
    '```tool\n{"tool":"write_file","path":"$f","content":"x"}\n```';
String _read(String f) => '```tool\n{"tool":"read_file","path":"$f"}\n```';
String _done(String s) => '```tool\n{"tool":"done","summary":"$s"}\n```';
const _install =
    '```tool\n{"tool":"package","action":"install","name":"htop"}\n```';

Future<BackgroundTask> _settle(BackgroundAgentQueue q, String id) async {
  for (var i = 0; i < 10000; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
    final t = q.state.tasks.firstWhere((t) => t.id == id);
    if (!t.isActive) return t;
  }
  fail('the task never ended');
}

void main() {
  late Directory workspace;
  setUp(() {
    workspace = Directory.systemTemp.createTempSync('bg_autopilot');
    File('${workspace.path}/a.txt').writeAsStringSync('A');
  });
  tearDown(() => workspace.deleteSync(recursive: true));

  /// A one-step-per-segment runner over [replies], unattended like the
  /// background ones: no confirmations, no package actor.
  ({TeamOrchestrator orchestrator, List<int> calls}) orchestrated(
    List<String> replies, {
    Future<bool> Function()? probe,
    CancellableDelay? delay,
    Duration Function()? excluded,
  }) {
    final calls = <int>[];
    var i = 0;
    Future<AgentChatReply> chat(
      List<AgentTurn> conversation, {
      CancellationSignal? signal,
    }) async {
      calls.add(i);
      final reply = i < replies.length ? replies[i] : 'fine';
      i++;
      return AgentChatReply(reply);
    }

    final registry = AgentRegistry();
    return (
      orchestrator: TeamOrchestrator(
        planner: TeamPlanner(chat: chat, registry: registry),
        registry: registry,
        buildRunner: (persona, agentId) => AgenticRunner(
          chat: chat,
          executor: AgentToolExecutor(
            workspaceRoot: workspace.path,
            runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
          ),
          maxIterations: 1,
        ),
        autopilotLimits: const AutopilotLimits(),
        probe: probe ?? () async => true,
        delay: delay ?? (d, s) async => true,
        excludedWait: excluded,
      ),
      calls: calls,
    );
  }

  BackgroundAgentQueue queueOver(TeamOrchestrator o) {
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
          }) => o.execute(
            task,
            onStep: onStep,
            shouldContinue: shouldContinue,
            signal: signal,
            onTeamProgress: onTeamProgress,
            resume: queue.takeResume(task.id),
          ),
    );
    return queue;
  }

  test('step limit, step limit, done: one task, completed, three '
      'segments', () async {
    final o = orchestrated([_write('b.txt'), _write('c.txt'), _done('ok')]);
    final queue = queueOver(o.orchestrator);

    final task = await _settle(queue, queue.enqueue('scrivi b e c'));

    expect(task.status, TaskStatus.completed);
    expect(o.calls, hasLength(3));
    expect(task.stepCount, 3);
  });

  test('an unattended refusal with no progress: «Serve te», never '
      'retried around', () async {
    final o = orchestrated([_read('a.txt'), _install, _install, _install]);
    final queue = queueOver(o.orchestrator);

    final task = await _settle(queue, queue.enqueue('installa htop'));

    expect(task.status, TaskStatus.needsInput);
    expect(task.summary, startsWith('⏸ **Mi fermo.**'));
    expect(task.summary, contains('eseguilo dalla chat'));
    expect(o.calls, hasLength(2), reason: 'it asked instead of insisting');
    expect(task.outcome?.stopCode, StopCode.toolDenied);
    expect(queue.canResume(task.id), isTrue);
  });

  test('Ferma while it waits for the engine: cancelled', () async {
    final waiting = Completer<void>();
    final o = orchestrated(
      [_done('ok')],
      probe: () async => false,
      delay: (d, signal) {
        final done = Completer<bool>();
        if (!waiting.isCompleted) waiting.complete();
        signal.onCancel(() => done.complete(false));
        return done.future;
      },
    );
    final queue = queueOver(o.orchestrator);
    final id = queue.enqueue('lavora');
    await waiting.future;

    queue.cancel(id);
    final task = await _settle(queue, id);

    expect(task.status, TaskStatus.cancelled);
    expect(o.calls, isEmpty);
  });

  test('«Riprendi» puts it back in the queue with where it stopped', () async {
    final o = orchestrated([
      _read('a.txt'),
      _install,
      _done('fatto, dopo la tua risposta'),
    ]);
    final queue = queueOver(o.orchestrator);
    final id = queue.enqueue('installa htop');
    final asked = await _settle(queue, id);
    expect(asked.status, TaskStatus.needsInput);

    queue.resume(id);
    final done = await _settle(queue, id);

    expect(done.status, TaskStatus.completed);
    expect(done.summary, 'fatto, dopo la tua risposta');
    expect(o.calls, hasLength(3), reason: 'it went on, not from scratch');
    expect(queue.canResume(id), isFalse);
  });

  test(
    '«Riprendi» starts without the margin line of the round before',
    () async {
      var runs = 0;
      final seen = <String?>[];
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
              seen.add(
                queue.state.tasks
                    .firstWhere((t) => t.id == task.id)
                    .autopilotLine,
              );
              if (runs == 1) {
                queue.noteAutopilot(
                  task.id,
                  'Autopilota · segmento 8 di 8 · 88 di 90 min',
                );
                return const AgentRunResult(
                  steps: [],
                  completed: false,
                  iterations: 0,
                  endReason: SegmentEndReason.ceiling,
                  resume: SuspendedRun(
                    conversation: [AgentTurn('system', 's')],
                    request: 0,
                  ),
                  askText: '⏸ **Mi fermo.** Tetto. **Mi serve:** Continua',
                );
              }
              return const AgentRunResult(
                steps: [],
                completed: true,
                iterations: 0,
                endReason: SegmentEndReason.done,
              );
            },
      );
      final id = queue.enqueue('lavora');
      expect((await _settle(queue, id)).status, TaskStatus.needsInput);

      queue.resume(id);
      await _settle(queue, id);

      expect(runs, 2);
      expect(seen, [null, null], reason: 'the new round has not decided yet');
    },
  );

  test('a task stopped at the ceiling after a green verify says only done was '
      'missing', () async {
    final queue = BackgroundAgentQueue(
      store: _MemStore(),
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) async => const AgentRunResult(
            steps: [],
            completed: false,
            iterations: 0,
            endReason: SegmentEndReason.ceiling,
            resume: SuspendedRun(
              conversation: [AgentTurn('system', 's')],
              request: 0,
            ),
            askText: '⏸ **Mi fermo.** Tetto. **Mi serve:** Continua',
            stopCode: StopCode.budgetExhausted,
            verifiedGreen: true,
          ),
    );
    final id = queue.enqueue('lavora');

    final task = await _settle(queue, id);

    expect(task.status, TaskStatus.needsInput);
    expect(task.outcome!.stopCode, StopCode.budgetExhausted);
    expect(task.outcome!.rationale, contains('L\'ultima verifica era verde'));
  });

  test('after a restart a task that needed you stays there: nothing '
      'resumes by itself', () async {
    final store = _MemStore()
      ..toLoad = [
        BackgroundTask(
          id: 'bgtask:1',
          prompt: 'x',
          projectPath: null,
          planMode: false,
          status: TaskStatus.needsInput,
          createdAt: DateTime.utc(2026, 10, 10),
        ),
        BackgroundTask(
          id: 'bgtask:2',
          prompt: 'y',
          projectPath: null,
          planMode: false,
          status: TaskStatus.running,
          createdAt: DateTime.utc(2026, 10, 10),
        ),
      ];
    var ran = 0;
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
            ran++;
            return const AgentRunResult(
              steps: [],
              completed: true,
              iterations: 0,
            );
          },
    );
    await queue.restore();
    await Future<void>.delayed(Duration.zero);

    expect(queue.state.tasks.first.status, TaskStatus.needsInput);
    expect(queue.state.tasks.last.status, TaskStatus.interrupted);
    expect(queue.canResume('bgtask:1'), isFalse, reason: '«Ricomincia» only');
    expect(ran, 0);
  });

  test('time spent waiting for the chat is not the task\'s time', () async {
    var now = DateTime.utc(2026, 10, 10, 9);
    final driver = AutopilotDriver(
      runSegment: ({resume, note, maxSteps}) async {
        now = now.add(const Duration(minutes: 15));
        return const AgentRunResult(
          steps: [],
          completed: true,
          iterations: 0,
          endReason: SegmentEndReason.done,
        );
      },
      probe: () async => true,
      limits: const AutopilotLimits(),
      planMode: false,
      attended: false,
      clock: () => now,
      timer: (d, fire) => Timer(const Duration(days: 1), () {}),
      excluded: () => const Duration(minutes: 10),
    );

    final out = await driver.drive(signal: CancellationSignal());

    expect(out.ledger.activeAt(now), const Duration(minutes: 5));
  });

  // O2 (plan 2026-11-13, task 4): an office agent that asks stops the
  // round; the queue moves on; the answer brings it back from the question.
  group('an office agent that asks', () {
    const askTwo =
        '```tool\n{"tool":"ask","questions":['
        '{"question":"DB?","options":["Postgres","SQLite"]},'
        '{"question":"Cache?","options":["Redis","Nessuna"]}]}\n```';

    /// A queue whose every run is built like the provider's worker: the
    /// executor suspends at `ask` only for a task with an agent.
    ({BackgroundAgentQueue queue, List<List<AgentTurn>> sent}) office(
      List<String> replies, {
      required bool autopilot,
    }) {
      final sent = <List<AgentTurn>>[];
      var i = 0;
      Future<AgentChatReply> chat(
        List<AgentTurn> conversation, {
        CancellationSignal? signal,
      }) async {
        sent.add(List.of(conversation));
        return AgentChatReply(i < replies.length ? replies[i++] : 'fine');
      }

      late BackgroundAgentQueue queue;
      final registry = AgentRegistry();
      queue = BackgroundAgentQueue(
        store: _MemStore(),
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) =>
                TeamOrchestrator(
                  planner: TeamPlanner(chat: chat, registry: registry),
                  registry: registry,
                  buildRunner: (persona, agentId) => AgenticRunner(
                    chat: chat,
                    executor: AgentToolExecutor(
                      workspaceRoot: workspace.path,
                      runCommand: (cmd) async =>
                          ProcessRunResult.ok('ran: $cmd'),
                      suspendOnAsk: task.agent != null,
                    ),
                    maxIterations: 4,
                  ),
                  autopilotLimits: autopilot ? const AutopilotLimits() : null,
                  probe: autopilot ? () async => true : null,
                  delay: (d, s) async => true,
                ).execute(
                  task,
                  onStep: onStep,
                  shouldContinue: shouldContinue,
                  signal: signal,
                  onTeamProgress: onTeamProgress,
                  resume: queue.takeResume(task.id),
                  resumeNote: queue.takeResumeNote(task.id),
                ),
      );
      return (queue: queue, sent: sent);
    }

    AgentRef generalist() =>
        AgentRef(kind: AgentRefKind.generalist, projectPath: workspace.path);

    for (final autopilot in [true, false]) {
      test('«Serve te» with the two questions, the queue moves on, and the '
          'answer reaches the model from the question '
          '(autopilot ${autopilot ? 'on' : 'off'})', () async {
        final o = office([
          '${_read('a.txt')}\n$askTwo',
          _done('secondo fatto'),
          _done('fatto con Postgres'),
        ], autopilot: autopilot);
        final id = o.queue.enqueue('scegli il DB', agent: generalist());
        final other = o.queue.enqueue('secondo');

        final asked = await _settle(o.queue, id);
        expect(asked.status, TaskStatus.needsInput);
        final req = asked.pendingAsk!;
        expect(req.questions, hasLength(2));
        expect(asked.summary, '⏸ Mi fermo a chiederti: DB? (+1 domanda)');
        expect(asked.outcome!.stopCode, StopCode.question);
        expect(o.queue.canResume(id), isTrue);
        final second = await _settle(o.queue, other);
        expect(
          second.status,
          TaskStatus.completed,
          reason: 'the queue did not wait for the person',
        );

        final answer = InteractionAnswer(
          choices: {
            'DB?': ['Postgres'],
            'Cache?': ['Redis'],
          },
        ).toModelText(req);
        expect(o.queue.resume(id, answer: answer, askId: req.id), isTrue);
        final done = await _settle(o.queue, id);

        expect(done.status, TaskStatus.completed);
        expect(done.summary, 'fatto con Postgres');
        expect(done.pendingAskJson, isNull);
        final last = o.sent.last;
        expect(last.last.role, 'user');
        expect(last.last.content, contains(kAskSuspendedOutput));
        expect(
          last.last.content,
          contains('Risposta della persona: "DB?" → "Postgres"'),
        );
        expect(last.last.content, contains('"Cache?" → "Redis"'));
        expect(last.first.content, o.sent.first.first.content);
      });
    }

    test('a task with no agent is as before: «decidi tu», completed, no '
        'questions on it', () async {
      final o = office([
        '${_read('a.txt')}\n$askTwo',
        _done('ho deciso io'),
      ], autopilot: true);

      final t = await _settle(o.queue, o.queue.enqueue('scegli il DB'));

      expect(t.status, TaskStatus.completed);
      expect(t.pendingAskJson, isNull);
      expect(t.toJson().containsKey('pendingAsk'), isFalse);
      expect(
        o.sent.last.last.content,
        contains(kAskUnattendedOutput),
        reason: '«decidi tu»',
      );
    });

    test('an answer to an old question does not start', () async {
      final o = office(['${_read('a.txt')}\n$askTwo'], autopilot: true);
      final id = o.queue.enqueue('scegli il DB', agent: generalist());
      final asked = await _settle(o.queue, id);
      final events = asked.events.length;

      expect(o.queue.resume(id, answer: 'x', askId: 'altro'), isFalse);

      final after = o.queue.state.tasks.firstWhere((t) => t.id == id);
      expect(after.status, TaskStatus.needsInput);
      expect(after.events, hasLength(events));
      expect(o.sent, hasLength(1));
    });
  });

  test('a team subtask at its limit is «fermato», and the parent is not '
      'completed', () async {
    var call = 0;
    Future<AgentChatReply> chat(
      List<AgentTurn> conversation, {
      CancellationSignal? signal,
    }) async {
      call++;
      if (call == 1) {
        return const AgentChatReply(
          '{"mode":"team","subtasks":['
          '{"title":"Build","prompt":"Build it","agentId":"dashboard"},'
          '{"title":"Test","prompt":"Test it","agentId":"test"}]}',
        );
      }
      if (call == 2) return AgentChatReply(_read('a.txt')); // Build: limit
      if (call == 3) return AgentChatReply(_done('tested'));
      return const AgentChatReply('sintesi');
    }

    final registry = AgentRegistry();
    final orchestrator = TeamOrchestrator(
      planner: TeamPlanner(chat: chat, registry: registry),
      registry: registry,
      buildRunner: (persona, agentId) => AgenticRunner(
        chat: chat,
        executor: AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
        ),
        maxIterations: 1,
      ),
    );
    final queue = queueOver(orchestrator);

    final task = await _settle(
      queue,
      queue.enqueue(
        "crea l'app e poi testala e poi documentala, con cura per ogni passo",
      ),
    );

    expect(task.teamSubtasks!.first.status, TeamSubtaskStatus.stopped);
    expect(task.teamSubtasks!.last.status, TeamSubtaskStatus.done);
    expect(task.status, isNot(TaskStatus.completed));
    expect(task.status, TaskStatus.needsInput);
    expect(task.summary, contains('Build'));
    expect(
      queue.canResume(task.id),
      isFalse,
      reason:
          'a team run leaves nothing to go on from: «Riprendi» would '
          'plan and run the whole team again — that is «Ricomincia»',
    );
  });
}
