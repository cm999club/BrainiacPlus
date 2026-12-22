import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_driver.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_plan_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/team_orchestrator.dart';
import 'package:flutter_test/flutter_test.dart';

/// Un modello che non chiude mai il compito: il requisito è che l'agente
/// non si fermi, ma la GPU non deve girare per sempre. Qui il runner, la
/// politica e il driver sono quelli veri; finti solo il modello, il disco
/// di prova e l'orologio.

class _Online extends OllamaService {
  @override
  Future<bool> isAnyBackendAvailable() async => true;
}

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

class _FakeTimer implements Timer {
  var cancelled = false;
  @override
  void cancel() => cancelled = true;
  @override
  bool get isActive => !cancelled;
  @override
  int get tick => 0;
}

/// Un orologio finto con i suoi timer: [advance] fa scattare quelli dovuti.
class _Clock {
  DateTime now = DateTime.utc(2026, 10, 10, 9);
  final _due = <(DateTime, void Function(), _FakeTimer)>[];

  Timer schedule(Duration after, void Function() fire) {
    final t = _FakeTimer();
    _due.add((now.add(after), fire, t));
    return t;
  }

  void advance(Duration d) {
    now = now.add(d);
    for (final entry in List.of(_due)) {
      final (at, fire, t) = entry;
      if (t.cancelled || now.isBefore(at)) continue;
      _due.remove(entry);
      t.cancelled = true;
      fire();
    }
  }
}

String _write(String f, String content) =>
    '```tool\n{"tool":"write_file","path":"$f","content":"$content"}\n```';
String _read(String f) => '```tool\n{"tool":"read_file","path":"$f"}\n```';

void main() {
  late Directory workspace;
  setUp(() {
    workspace = Directory.systemTemp.createTempSync('autopilot_bounded');
    File('${workspace.path}/a.txt').writeAsStringSync('A');
  });
  tearDown(() => workspace.deleteSync(recursive: true));

  AgentToolExecutor executor() => AgentToolExecutor(
    workspaceRoot: workspace.path,
    runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
  );

  group('in the chat, a model that never calls done', () {
    final metas = <RunMeta>[];
    setUp(metas.clear);

    AiChatController controller(AgenticRunner r) => AiChatController(
      _Online(),
      AiOrchestratorService(
        registry: AgentRegistry(),
        guardrails: AiGuardrailsService(),
      ),
      AgentResponseParser(),
      agentRunner: r,
      autopilotLimits: () => const AutopilotLimits(),
      autopilotDelay: (d, signal) async => true,
      checkpointRoot: () => Directory.systemTemp.createTempSync('cp'),
      onAgentRun: (taskId, request, steps, meta) => metas.add(meta),
    );

    test('and only reads: it stops after two rounds without progress, and '
        'says so', () async {
      var calls = 0;
      final c = controller(
        AgenticRunner(
          chat: (_, {signal}) async {
            calls++;
            return AgentChatReply(_read('a.txt'));
          },
          executor: executor(),
        ),
      );

      await c.sendAgentTask('sistema a');

      // 12 + 12 + 6 (il guinzaglio dopo un giro a vuoto), poi chiede.
      expect(calls, 30);
      expect(c.state.isLoading, isFalse);
      final last = c.state.messages.last;
      expect(
        last.content,
        startsWith(
          '⏸ **Mi fermo.** Due segmenti di fila senza progressi '
          '(ha solo letto)',
        ),
      );
      expect(planStepSucceeded(last.content), isFalse);
      expect(c.canResume(last.id), isTrue, reason: 'Continua is yours');
      expect(metas.single.verdict?.stopCode, StopCode.noProgress);
    });

    test('and rewrites a file with the content it already has: no progress, '
        'it asks within two segments', () async {
      var calls = 0;
      final c = controller(
        AgenticRunner(
          chat: (_, {signal}) async {
            calls++;
            return AgentChatReply(_write('a.txt', 'A'));
          },
          executor: executor(),
        ),
      );

      await c.sendAgentTask('scrivi a');

      // 12, poi il guinzaglio di 6 dopo il giro a vuoto, poi chiede.
      expect(calls, 12 + const AutopilotLimits().leash);
      final last = c.state.messages.last.content;
      expect(
        last,
        startsWith(
          '⏸ **Mi fermo.** Due segmenti di fila senza progressi '
          '(non ha cambiato niente)',
        ),
      );
      expect(metas.single.verdict?.stopCode, StopCode.noProgress);
    });

    test('and keeps rewriting the same file with new content: the segment '
        'ceiling ends it, never an endless loop', () async {
      var calls = 0;
      final c = controller(
        AgenticRunner(
          chat: (_, {signal}) async {
            calls++;
            // Un contenuto diverso a ogni scrittura: lavoro vero, solo
            // senza fine. Lo stesso contenuto non è più un progresso.
            return AgentChatReply(_write('b.txt', calls.isEven ? 'x' : 'y'));
          },
          executor: executor(),
        ),
      );

      await c.sendAgentTask('scrivi b');

      expect(calls, 12 * const AutopilotLimits().maxSegments);
      final last = c.state.messages.last.content;
      expect(
        last,
        startsWith(
          '⏸ **Mi fermo.** Ho raggiunto il tetto che hai impostato '
          '(8 segmenti)',
        ),
      );
      expect(metas.single.verdict?.stopCode, StopCode.budgetExhausted);
      expect(metas.single.outcome, 'stopped');
    });
  });

  test('a slow model that never finishes: the time ceiling stops it within '
      'the minutes you set, resumable and not cancelled', () async {
    final clock = _Clock();
    final start = clock.now;
    var calls = 0;
    final runner = AgenticRunner(
      chat: (_, {signal}) async {
        calls++;
        // Ogni risposta costa dieci minuti di GPU.
        clock.advance(const Duration(minutes: 10));
        return AgentChatReply(_write('f$calls.txt', 'x'));
      },
      executor: executor(),
    );
    final signal = CancellationSignal();

    final out = await AutopilotDriver(
      runSegment: ({resume, note, maxSteps}) => runner.run(
        'scrivi',
        signal: signal,
        resume: resume,
        note: note,
        maxSteps: maxSteps,
      ),
      probe: () async => true,
      limits: const AutopilotLimits(),
      planMode: false,
      attended: true,
      clock: () => clock.now,
      timer: clock.schedule,
      delay: (d, s) async {
        clock.advance(d);
        return true;
      },
    ).drive(signal: signal);

    expect(calls, 9, reason: 'the ninth reply lands at 90 minutes');
    expect(clock.now.difference(start), const Duration(minutes: 90));
    expect((out.move as AskMove).kind, AskKind.ceiling);
    expect(out.result.askText, contains('90 min'));
    expect(out.result.resume, isNotNull);
    expect(signal.isCancelled, isFalse);
  });

  test('an engine that fails after every couple of steps: each failure is '
      'waited out, and the segment ceiling still ends it', () async {
    final clock = _Clock();
    var calls = 0;
    final runner = AgenticRunner(
      chat: (_, {signal}) async {
        calls++;
        clock.advance(const Duration(minutes: 1));
        if (calls % 3 == 0) {
          throw const AgentTransportError(TransportKind.backendDown);
        }
        return AgentChatReply(_write('f$calls.txt', 'x'));
      },
      executor: executor(),
    );
    final signal = CancellationSignal();
    final waits = <Duration>[];

    final out = await AutopilotDriver(
      runSegment: ({resume, note, maxSteps}) => runner.run(
        'scrivi',
        signal: signal,
        resume: resume,
        note: note,
        maxSteps: maxSteps,
      ),
      probe: () async => true,
      limits: const AutopilotLimits(),
      planMode: false,
      attended: true,
      clock: () => clock.now,
      timer: clock.schedule,
      delay: (d, s) async {
        waits.add(d);
        clock.advance(d);
        return true;
      },
    ).drive(signal: signal);

    expect((out.move as AskMove).kind, AskKind.ceiling);
    expect(out.result.askText, contains('8 segmenti'));
    expect(calls, 8 * 3);
    expect(
      waits,
      everyElement(const Duration(seconds: 15)),
      reason: 'the engine answered in between: every failure is a new one',
    );
  });

  test('in the background, a model that never calls done: «Serve te», '
      'within the ceilings', () async {
    var calls = 0;
    Future<AgentChatReply> chat(
      List<AgentTurn> conversation, {
      CancellationSignal? signal,
    }) async {
      calls++;
      return AgentChatReply(_read('a.txt'));
    }

    final registry = AgentRegistry();
    final orchestrator = TeamOrchestrator(
      planner: TeamPlanner(chat: chat, registry: registry),
      registry: registry,
      buildRunner: (persona, agentId) =>
          AgenticRunner(chat: chat, executor: executor()),
      autopilotLimits: const AutopilotLimits(),
      probe: () async => true,
      delay: (d, s) async => true,
    );
    final queue = BackgroundAgentQueue(
      store: _MemStore(),
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) => orchestrator.execute(
            task,
            onStep: onStep,
            shouldContinue: shouldContinue,
            signal: signal,
            onTeamProgress: onTeamProgress,
          ),
    );

    final id = queue.enqueue('guarda a');
    BackgroundTask? task;
    for (var i = 0; i < 10000; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
      task = queue.state.tasks.firstWhere((t) => t.id == id);
      if (!task.isActive) break;
    }

    expect(task!.isActive, isFalse, reason: 'it ended');
    expect(task.status, TaskStatus.needsInput);
    expect(task.summary, contains('Due segmenti di fila senza progressi'));
    expect(calls, 30);
  });
}
