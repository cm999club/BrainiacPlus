import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_run_info.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_labels.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/otlp_exporter.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/team_orchestrator.dart';
import 'package:flutter_test/flutter_test.dart';

// Spec F4 commit 5: why runs stop (stop code × verdict) and which persona
// ran them, in Prometheus and on the OTLP span — closed sets only.

const _plan =
    '{"mode":"team","subtasks":['
    '{"title":"Build","prompt":"Write the file","agentId":"dashboard"},'
    '{"title":"Review","prompt":"Review the file","agentId":"code_review"}]}';

String _done(String s) => '```tool\n{"tool":"done","summary":"$s"}\n```';

/// The sample lines of [metric] (no HELP/TYPE).
List<String> _lines(String render, String metric) => [
  for (final l in render.split('\n'))
    if (l.startsWith('$metric{') || l.startsWith('$metric ')) l,
];

RunMeta _meta({
  String outcome = 'completed',
  RunOutcome? verdict,
  String? agent,
  String source = 'inline',
  int subtasks = 0,
  String? project,
}) => RunMeta(
  outcome: outcome,
  startedAt: DateTime.utc(2026, 10, 12, 9),
  durationMs: 1000,
  iterations: 1,
  source: source,
  planMode: false,
  verdict: verdict,
  agent: agent,
  subtasks: subtasks,
  project: project,
);

const _transport = RunOutcome(
  verdict: RunVerdict.failed,
  stopCode: StopCode.transportError,
  rationale: 'il motore AI non ha risposto: /home/u/secret "prompt"',
);

Map<String, dynamic> _attrs(Map<String, dynamic> payload) {
  final span =
      ((payload['resourceSpans'] as List).first['scopeSpans'] as List)
              .first['spans']
              .first
          as Map<String, dynamic>;
  return {
    for (final a in span['attributes'] as List)
      (a as Map<String, dynamic>)['key'] as String: a['value'],
  };
}

void main() {
  group('the persona of a run', () {
    late Directory workspace;
    setUp(() => workspace = Directory.systemTemp.createTempSync('persona'));
    tearDown(() => workspace.deleteSync(recursive: true));

    TeamOrchestrator orchestrator(
      List<String> script,
      List<(String, RunMeta)> recorded,
    ) {
      var i = 0;
      Future<AgentChatReply> chat(
        List<AgentTurn> c, {
        CancellationSignal? signal,
      }) async => AgentChatReply(i < script.length ? script[i++] : 'stuck');
      final registry = AgentRegistry();
      return TeamOrchestrator(
        planner: TeamPlanner(chat: chat, registry: registry),
        registry: registry,
        buildRunner: (persona, agentId) => AgenticRunner(
          chat: chat,
          executor: AgentToolExecutor(
            workspaceRoot: workspace.path,
            runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
          ),
          personaPrompt: persona,
        ),
        onSubtaskRecorded: (id, prompt, steps, meta) =>
            recorded.add((id, meta)),
      );
    }

    BackgroundTask task(String prompt) => BackgroundTask(
      id: 'bgtask:5',
      prompt: prompt,
      projectPath: null,
      planMode: false,
      status: TaskStatus.running,
      createdAt: DateTime.utc(2026, 10, 12),
    );

    Future<AgentRunResult> run(TeamOrchestrator o, String prompt) => o.execute(
      task(prompt),
      onStep: (_) {},
      shouldContinue: () => true,
      signal: CancellationSignal(),
      onTeamProgress: (_) {},
    );

    test('a subtask records its agent; a single run does not', () async {
      final recorded = <(String, RunMeta)>[];
      await run(
        orchestrator([
          _plan,
          _done('built'),
          _done('reviewed'),
          'synth',
        ], recorded),
        'scrivi il file\npoi rivedilo',
      );
      expect(recorded.map((r) => r.$2.agent), ['dashboard', 'code_review']);

      final graph = KnowledgeGraph();
      for (final (id, meta) in recorded) {
        GraphRecorder.recordRun(
          graph,
          taskId: id,
          request: 'sub',
          steps: const [],
          meta: meta,
        );
      }
      final sub = graph.nodeById(recorded.first.$1)!;
      expect(sub.props['agent'], 'dashboard');
      expect(AgentRunInfo.fromNode(sub).agent, 'dashboard');

      // The parent and a run on its own: no persona, no prop.
      final single = backgroundRunMeta(
        BackgroundTask(
          id: 'bgtask:6',
          prompt: 'p',
          projectPath: null,
          planMode: false,
          status: TaskStatus.completed,
          createdAt: DateTime.utc(2026, 10, 12, 9),
        ),
        result: const AgentRunResult(steps: [], completed: true, iterations: 1),
      );
      expect(single.agent, isNull);
      GraphRecorder.recordRun(
        graph,
        taskId: 'bgtask:6',
        request: 'p',
        steps: const [],
        meta: single,
      );
      final node = graph.nodeById('bgtask:6')!;
      expect(node.props.containsKey('agent'), isFalse);
      expect(AgentRunInfo.fromNode(node).agent, isNull);
    });
  });

  group('run_stop_total and agent_runs_total', () {
    test('every stop code × verdict and every persona × outcome starts at '
        '0; no other until something is wrong', () {
      final out = BrainiacMetrics().registry.render();
      final stops = _lines(out, 'brainiacplus_run_stop_total');
      expect(stops, hasLength(17 * 5));
      expect(stops, everyElement(endsWith(' 0')));
      expect(StopCode.values, hasLength(16));
      final agents = _lines(out, 'brainiacplus_agent_runs_total');
      expect(agents, hasLength(13 * 5));
      expect(agents, everyElement(endsWith(' 0')));
      expect(out, isNot(contains('agent="other"')));
      expect(out, contains('brainiacplus_run_stop_total{stop_code="none",'));
    });

    test('a failed run for a transport error lands in its series, and only '
        'there', () {
      final m = BrainiacMetrics()
        ..onRun(_meta(outcome: 'stopped', verdict: _transport));
      final out = m.registry.render();
      final ones = _lines(
        out,
        'brainiacplus_run_stop_total',
      ).where((l) => !l.endsWith(' 0'));
      expect(ones, [
        'brainiacplus_run_stop_total{stop_code="transportError",verdict="failed"} 1',
      ]);
      expect(out, isNot(contains('secret')));
    });

    test('a run without a verdict is none/none, a run on its own is '
        'agent none', () {
      final m = BrainiacMetrics()..onRun(_meta());
      final out = m.registry.render();
      expect(
        out,
        contains(
          'brainiacplus_run_stop_total{stop_code="none",verdict="none"} 1',
        ),
      );
      expect(
        out,
        contains(
          'brainiacplus_agent_runs_total{agent="none",outcome="completed"} 1',
        ),
      );
    });

    test('a subtask counts under its persona and its outcome', () {
      final m = BrainiacMetrics()
        ..onRun(
          _meta(
            outcome: 'failed',
            agent: 'code_review',
            source: 'team',
            verdict: _transport,
          ),
        );
      expect(
        m.registry.render(),
        contains(
          'brainiacplus_agent_runs_total{agent="code_review",outcome="failed"} 1',
        ),
      );
    });

    test('an unknown persona is other, never its name (and the assert '
        'fires in debug)', () {
      final m = BrainiacMetrics();
      expect(
        () => m.onRun(_meta(agent: 'ghost "writer" /tmp/x')),
        throwsA(isA<AssertionError>()),
      );
      final out = m.registry.render();
      expect(
        out,
        contains(
          'brainiacplus_agent_runs_total{agent="other",outcome="completed"} 1',
        ),
      );
      expect(out, isNot(contains('ghost')));
      expect(agentLabel('ghost'), otherLabel);
    });

    test('a team\'s parent counts in both, like any run', () {
      final m = BrainiacMetrics()
        ..onRun(_meta(subtasks: 2, source: 'background'));
      final out = m.registry.render();
      expect(
        out,
        contains(
          'brainiacplus_run_stop_total{stop_code="none",verdict="none"} 1',
        ),
      );
      expect(
        out,
        contains(
          'brainiacplus_agent_runs_total{agent="none",outcome="completed"} 1',
        ),
      );
    });
  });

  group('the OTLP span says the same', () {
    const exporter = OtlpRunExporter();

    test('verdict, stop code and agent, as their label values', () {
      final attrs = _attrs(
        exporter.buildPayload(
          'bgtask:5/sub-1',
          'x',
          _meta(
            outcome: 'failed',
            agent: 'code_review',
            source: 'team',
            verdict: _transport,
          ),
        ),
      );
      expect(attrs['brainiac.verdict'], {'stringValue': 'failed'});
      expect(attrs['brainiac.stop_code'], {'stringValue': 'transportError'});
      expect(attrs['brainiac.agent'], {'stringValue': 'code_review'});
    });

    test('a run on its own without a verdict: none, none, none', () {
      final attrs = _attrs(exporter.buildPayload('t', 'x', _meta()));
      expect(attrs['brainiac.verdict'], {'stringValue': 'none'});
      expect(attrs['brainiac.stop_code'], {'stringValue': 'none'});
      expect(attrs['brainiac.agent'], {'stringValue': 'none'});
    });

    test('an unknown persona is other on the span too', () {
      final attrs = _attrs(
        exporter.buildPayload('t', 'x', _meta(agent: 'ghost')),
      );
      expect(attrs['brainiac.agent'], {'stringValue': 'other'});
    });

    test('no project with the opt-in off: neither the attribute nor the '
        'path', () {
      final payload = exporter.buildPayload(
        't',
        'x',
        _meta(project: '/home/u/sviluppo/rete7', verdict: _transport),
      );
      expect(_attrs(payload).containsKey('brainiac.project'), isFalse);
      final json = jsonEncode(payload);
      expect(json, isNot(contains('rete7')));
      expect(json, isNot(contains('secret')), reason: 'no rationale either');
    });
  });
}
