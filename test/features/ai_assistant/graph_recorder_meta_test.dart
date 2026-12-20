import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:flutter_test/flutter_test.dart';

ToolResult wrote(String path, {bool ok = true}) => ToolResult(
  call: AgentToolCall(tool: ToolType.writeFile, path: path, content: 'x'),
  ok: ok,
  output: ok ? 'Wrote $path' : 'refused',
);

RunMeta meta({
  String outcome = 'completed',
  String source = 'inline',
  String? project,
  String? summary,
  int? promptTokens,
  int? completionTokens,
  String? parentTaskId,
}) => RunMeta(
  outcome: outcome,
  startedAt: DateTime.utc(2026, 7, 23, 10, 30),
  durationMs: 4200,
  iterations: 3,
  source: source,
  planMode: false,
  project: project,
  promptTokens: promptTokens,
  completionTokens: completionTokens,
  summary: summary,
  parentTaskId: parentTaskId,
);

void main() {
  test('a run recorded with meta enriches the task node props', () {
    final graph = KnowledgeGraph();
    GraphRecorder.recordRun(
      graph,
      taskId: 'task:1',
      request: 'build the thing',
      steps: [
        AgentStep(assistantText: 'writing', results: [wrote('lib/a.dart')]),
      ],
      meta: meta(
        project: '/home/u/proj',
        summary: 'built it',
        promptTokens: 30,
        completionTokens: 12,
      ),
    );

    final props = graph.nodeById('task:1')!.props;
    expect(props['outcome'], 'completed');
    expect(
      props['startedAt'],
      DateTime.utc(2026, 7, 23, 10, 30).toIso8601String(),
    );
    expect(props['durationMs'], '4200');
    expect(props['iterations'], '3');
    expect(props['steps'], '1');
    expect(props['failedSteps'], '0');
    expect(props['source'], 'inline');
    expect(props['planMode'], 'false');
    expect(props['project'], '/home/u/proj');
    expect(props['promptTokens'], '30');
    expect(props['completionTokens'], '12');
    expect(props['summary'], 'built it');
  });

  test('failedSteps counts failed tool results; no edge for the failure', () {
    final graph = KnowledgeGraph();
    GraphRecorder.recordRun(
      graph,
      taskId: 'task:2',
      request: 'try both',
      steps: [
        AgentStep(
          assistantText: '',
          results: [wrote('lib/ok.dart'), wrote('../escape', ok: false)],
        ),
      ],
      meta: meta(),
    );

    expect(graph.nodeById('task:2')!.props['failedSteps'], '1');
    final neighborIds = graph.neighbors('task:2').map((n) => n.id).toSet();
    expect(neighborIds, {'file:lib/ok.dart'});
  });

  test('a meta-only record (empty steps) creates the task node, no edges', () {
    final graph = KnowledgeGraph();
    GraphRecorder.recordRun(
      graph,
      taskId: 'task:3',
      request: 'doomed run',
      steps: const [],
      meta: meta(outcome: 'failed', summary: 'kaboom'),
    );

    final task = graph.nodeById('task:3');
    expect(task, isNotNull);
    expect(task!.props['outcome'], 'failed');
    expect(task.props['summary'], 'kaboom');
    expect(graph.neighbors('task:3'), isEmpty);
  });

  test('a parentTaskId in meta writes a partOf edge to the parent task', () {
    final graph = KnowledgeGraph();
    GraphRecorder.recordRun(
      graph,
      taskId: 'bgtask:9/sub-0',
      request: 'subtask work',
      steps: const [],
      meta: meta(source: 'team', parentTaskId: 'bgtask:9'),
    );

    final partOf = graph.edges
        .where((e) => e.relation == EdgeRelation.partOf)
        .toList();
    expect(partOf, hasLength(1));
    expect(partOf.single.from, 'bgtask:9/sub-0');
    expect(partOf.single.to, 'bgtask:9');
  });

  test('no parentTaskId means no partOf edges', () {
    final graph = KnowledgeGraph();
    GraphRecorder.recordRun(
      graph,
      taskId: 'task:solo',
      request: 'plain run',
      steps: const [],
      meta: meta(),
    );

    expect(
      graph.edges.where((e) => e.relation == EdgeRelation.partOf),
      isEmpty,
    );
  });

  test('recording without meta leaves the task node props untouched', () {
    final graph = KnowledgeGraph();
    GraphRecorder.recordRun(
      graph,
      taskId: 'task:4',
      request: 'legacy path',
      steps: [
        AgentStep(assistantText: '', results: [wrote('lib/b.dart')]),
      ],
    );

    expect(graph.nodeById('task:4')!.props, isEmpty);
    expect(graph.neighbors('task:4').single.id, 'file:lib/b.dart');
  });
}
