import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/team_orchestrator.dart';
import 'package:flutter_test/flutter_test.dart';

/// A long multi-step prompt that passes the prefilter, so tests exercise the
/// planner path instead of being silently routed to single mode.
const _teamPrompt =
    "crea l'app e poi testala e poi documentala, con cura per ogni passo";

const _planJson =
    '{"mode":"team","subtasks":['
    '{"title":"Build","prompt":"Build the app","agentId":"dashboard"},'
    '{"title":"Test","prompt":"Test the app","agentId":"test"}]}';

String _done(String summary) =>
    '```tool\n{"tool":"done","summary":"$summary"}\n```';

void main() {
  late Directory workspace;
  final registry = AgentRegistry();

  setUp(() => workspace = Directory.systemTemp.createTempSync('team'));
  tearDown(() => workspace.deleteSync(recursive: true));

  /// One scripted transport shared by planner, subtask runners, and synthesis
  /// — exactly how production shares the single Ollama backend. Each entry is
  /// a reply String or an Object to throw; conversations are recorded so
  /// tests can assert call order and prompt contents.
  AgentChat scripted(List<Object> script, List<List<AgentTurn>> calls) {
    var i = 0;
    return (conversation, {signal}) async {
      // Snapshot: the runner keeps appending to its live conversation list.
      calls.add(List.of(conversation));
      final entry = i < script.length ? script[i++] : 'stuck';
      if (entry is String) return AgentChatReply(entry);
      throw entry; // ignore: only_throw_errors
    };
  }

  BackgroundTask task({String prompt = _teamPrompt}) => BackgroundTask(
    id: 'bgtask:42',
    prompt: prompt,
    projectPath: null,
    planMode: false,
    status: TaskStatus.running,
    createdAt: DateTime.utc(2026, 7, 23),
  );

  TeamOrchestrator orchestrator(
    AgentChat chat, {
    List<String?>? personas,
    List<String?>? agentIds,
    void Function(String, String, List<AgentStep>, RunMeta)? onSubtaskRecorded,
  }) {
    return TeamOrchestrator(
      planner: TeamPlanner(chat: chat, registry: registry),
      registry: registry,
      buildRunner: (persona, agentId) {
        personas?.add(persona);
        agentIds?.add(agentId);
        return AgenticRunner(
          chat: chat,
          executor: AgentToolExecutor(
            workspaceRoot: workspace.path,
            runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
          ),
          personaPrompt: persona,
        );
      },
      onSubtaskRecorded: onSubtaskRecorded,
    );
  }

  Future<AgentRunResult> execute(
    TeamOrchestrator orch,
    BackgroundTask t, {
    List<List<TeamSubtaskState>>? progress,
    bool Function()? shouldContinue,
    CancellationSignal? signal,
  }) {
    return orch.execute(
      t,
      onStep: (_) {},
      shouldContinue: shouldContinue ?? () => true,
      signal: signal ?? CancellationSignal(),
      onTeamProgress: (subtasks) => progress?.add(subtasks),
    );
  }

  test('a simple prompt skips the planner and runs single-mode', () async {
    final calls = <List<AgentTurn>>[];
    final personas = <String?>[];
    final agentIds = <String?>[];
    final orch = orchestrator(
      scripted([_done('quick fix')], calls),
      personas: personas,
      agentIds: agentIds,
    );

    final result = await execute(orch, task(prompt: 'sistema il bottone'));

    expect(calls, hasLength(1), reason: 'no planner call for a simple prompt');
    expect(personas, [null]);
    expect(agentIds, [null], reason: 'single mode acts as no persona');
    expect(result.completed, isTrue);
    expect(result.summary, 'quick fix');
  });

  test('a single-mode plan falls back to one plain run', () async {
    final calls = <List<AgentTurn>>[];
    final orch = orchestrator(
      scripted(['{"mode":"single"}', _done('solo')], calls),
    );

    final result = await execute(orch, task());

    expect(calls, hasLength(2), reason: 'planner + one single run');
    expect(result.summary, 'solo');
  });

  test('a team plan runs subtasks in order with carried context, personas, '
      'synthesis, and aggregation', () async {
    final calls = <List<AgentTurn>>[];
    final personas = <String?>[];
    final agentIds = <String?>[];
    final progress = <List<TeamSubtaskState>>[];
    final orch = orchestrator(
      scripted([
        _planJson,
        _done('did A'),
        _done('did B'),
        'Team run: A and B done',
      ], calls),
      personas: personas,
      agentIds: agentIds,
    );

    final result = await execute(orch, task(), progress: progress);

    // planner → subtask 1 → subtask 2 → synthesis, strictly sequential.
    expect(calls, hasLength(4));
    // Subtask 2 sees subtask 1's outcome as carried context.
    final sub2Prompt = calls[2].last.content;
    expect(sub2Prompt, contains('CONTESTO DAI PASSI PRECEDENTI'));
    expect(sub2Prompt, contains('did A'));
    expect(sub2Prompt, contains('TASK:'));
    expect(sub2Prompt, contains('Test the app'));
    // Personas come from the registry profiles the planner assigned.
    expect(personas, hasLength(2));
    expect(personas.first, contains('Dashboard Agent'));
    expect(personas.last, contains('Test Agent'));
    // The agent id travels alongside the persona prompt, so the factory can
    // give each worker the model its persona is assigned to.
    expect(agentIds, ['dashboard', 'test']);

    expect(result.completed, isTrue);
    expect(result.iterations, 2);
    expect(result.summary, 'Team run: A and B done');
    // Every subtask called `done`: the container ends done too.
    expect(result.endReason, SegmentEndReason.done);

    // Checklist progression: all pending → sub0 running → sub0 done →
    // sub1 running → sub1 done.
    expect(progress.first.map((s) => s.status), [
      TeamSubtaskStatus.pending,
      TeamSubtaskStatus.pending,
    ]);
    expect(progress.last.map((s) => s.status), [
      TeamSubtaskStatus.done,
      TeamSubtaskStatus.done,
    ]);
    expect(
      progress.any(
        (p) =>
            p.first.status == TeamSubtaskStatus.done &&
            p.last.status == TeamSubtaskStatus.running,
      ),
      isTrue,
    );
    expect(progress.first.first.title, 'Build');
    expect(progress.first.first.agentId, 'dashboard');
  });

  test(
    'the synthesis summary never carries the model\'s <think> block',
    () async {
      final orch = orchestrator(
        scripted([
          _planJson,
          _done('did A'),
          _done('did B'),
          '<think>riassumo cosa ha fatto il team</think>\nTeam run: A and B done',
        ], []),
      );

      final result = await execute(orch, task());

      expect(result.summary, 'Team run: A and B done');
    },
  );

  test('a synthesis that is only (truncated) reasoning falls back to the '
      'outcome lines', () async {
    final orch = orchestrator(
      scripted([
        _planJson,
        _done('did A'),
        _done('did B'),
        '<think>riassumo ma vengo troncato',
      ], []),
    );

    final result = await execute(orch, task());

    expect(result.summary, isNot(contains('<think>')));
    expect(result.summary, contains('did A'));
    expect(result.summary, contains('did B'));
  });

  test('a failed subtask is marked failed, later subtasks still run and see '
      'the failure', () async {
    final calls = <List<AgentTurn>>[];
    final progress = <List<TeamSubtaskState>>[];
    final orch = orchestrator(
      scripted([
        _planJson,
        // _chatSafe retries once, so a subtask failure costs two throws.
        Exception('GPU on fire'),
        Exception('GPU on fire'),
        _done('did B anyway'),
        'partial success',
      ], calls),
    );

    final result = await execute(orch, task(), progress: progress);

    expect(progress.last.map((s) => s.status), [
      TeamSubtaskStatus.failed,
      TeamSubtaskStatus.done,
    ]);
    // Subtask 2's context mentions subtask 1's failure.
    final sub2Prompt = calls[3].last.content;
    expect(sub2Prompt, contains('Build'));
    expect(sub2Prompt.toLowerCase(), contains('gpu on fire'));
    expect(result.completed, isFalse);
    expect(result.summary, 'partial success');
  });

  test(
    'cancel after subtask 1 leaves subtask 2 pending and skips synthesis',
    () async {
      final calls = <List<AgentTurn>>[];
      final signal = CancellationSignal();
      final progress = <List<TeamSubtaskState>>[];
      final orch = orchestrator(scripted([_planJson, _done('did A')], calls));

      final result = await orch.execute(
        task(),
        onStep: (_) {},
        shouldContinue: () => !signal.isCancelled,
        signal: signal,
        // Cancel as soon as subtask 1 reports done, before subtask 2 starts.
        onTeamProgress: (subtasks) {
          progress.add(subtasks);
          if (subtasks.first.status == TeamSubtaskStatus.done) signal.cancel();
        },
      );

      expect(result.completed, isFalse);
      expect(calls, hasLength(2), reason: 'planner + subtask 1, no synthesis');
      expect(progress.last.map((s) => s.status), [
        TeamSubtaskStatus.done,
        TeamSubtaskStatus.pending,
      ]);
    },
  );

  test(
    'onSubtaskRecorded fires per subtask with parent-linked team meta',
    () async {
      final recorded = <(String, RunMeta)>[];
      final orch = orchestrator(
        scripted([_planJson, _done('did A'), _done('did B'), 'synth'], []),
        onSubtaskRecorded: (id, prompt, steps, meta) =>
            recorded.add((id, meta)),
      );

      await execute(orch, task());

      expect(recorded.map((r) => r.$1), ['bgtask:42/sub-0', 'bgtask:42/sub-1']);
      for (final (_, meta) in recorded) {
        expect(meta.source, 'team');
        expect(meta.parentTaskId, 'bgtask:42');
        expect(meta.outcome, 'completed');
      }
    },
  );

  test('a team whose subtasks answered in prose ends answered, and the queue\'s '
      'verdict is not done', () async {
    final orch = orchestrator(
      scripted([
        _planJson,
        // Subtask 1 writes a file, then talks instead of calling `done`
        // (a README is not code, so no auto-verify stands in the way).
        '```tool\n{"tool":"write_file","path":"README.md","content":"# A"}\n```',
        'Ho scritto il README, direi che basta così.',
        // Subtask 2 only talks.
        'Il test non serve, va bene così.',
        'Team run: README written, tests skipped',
      ], []),
    );

    final result = await execute(orch, task());

    expect(result.completed, isTrue);
    // The container is hand-built: without the subtasks' end reason it fell
    // back to `done`, and a team that never called `done` read «ha fatto
    // quello che le era stato chiesto».
    expect(result.endReason, SegmentEndReason.answered);

    // Classified as the background queue does, on the evidence of the
    // steps (a write_file happened, so this is not a no-op).
    final outcome = classifyRun(
      completed: result.completed,
      answered: result.endReason == SegmentEndReason.answered,
      iterations: result.iterations,
      maxIterations: 12,
      changedSomething: result.steps.any(
        (s) => s.results.any(
          (r) => r.ok && !r.unchanged && isChangingTool(r.call.tool),
        ),
      ),
    );
    expect(outcome.stopCode, StopCode.answered);
    expect(outcome.verdict, RunVerdict.passedWithConditions);
  });

  test('one subtask answering in prose is enough: the team is answered even if '
      'the other called done', () async {
    final orch = orchestrator(
      scripted([
        _planJson,
        _done('did A'),
        'B è a posto, non serve altro.',
        'Team run: A done, B talked',
      ], []),
    );

    final result = await execute(orch, task());

    expect(result.completed, isTrue);
    expect(result.endReason, SegmentEndReason.answered);
  });
}
