import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:flutter_test/flutter_test.dart';

AgentStep stepWriting(String path) => AgentStep(
  assistantText: '',
  results: [
    ToolResult(
      call: AgentToolCall(tool: ToolType.writeFile, path: path, content: 'x'),
      ok: true,
      output: 'Wrote $path',
    ),
  ],
);

RunMeta metaAt(DateTime startedAt) => RunMeta(
  outcome: 'completed',
  startedAt: startedAt,
  durationMs: 100,
  iterations: 1,
  source: 'inline',
  planMode: false,
);

void main() {
  test(
    'keeps only the newest maxTaskNodes task nodes, dropping their edges',
    () {
      final controller = KnowledgeGraphController(maxTaskNodes: 2);
      for (var i = 1; i <= 3; i++) {
        controller.recordRun('task:$i', 'run $i', [
          stepWriting('lib/f$i.dart'),
        ], meta: metaAt(DateTime.utc(2026, 7, 23, 10, i)));
      }

      final graph = controller.state;
      expect(graph.nodeById('task:1'), isNull, reason: 'oldest run pruned');
      expect(graph.nodeById('task:2'), isNotNull);
      expect(graph.nodeById('task:3'), isNotNull);
      expect(
        graph.edges.any((e) => e.from == 'task:1'),
        isFalse,
        reason: 'edges of a pruned task must go with it',
      );
    },
  );

  test('artifacts orphaned by pruning are removed; shared ones survive', () {
    final controller = KnowledgeGraphController(maxTaskNodes: 2);
    // Runs 1 and 2 both touch shared.dart; run 1 alone touches lonely.dart.
    controller.recordRun('task:1', 'first', [
      stepWriting('lib/shared.dart'),
      stepWriting('lib/lonely.dart'),
    ], meta: metaAt(DateTime.utc(2026, 7, 23, 10, 1)));
    controller.recordRun('task:2', 'second', [
      stepWriting('lib/shared.dart'),
    ], meta: metaAt(DateTime.utc(2026, 7, 23, 10, 2)));
    controller.recordRun('task:3', 'third', [
      stepWriting('lib/other.dart'),
    ], meta: metaAt(DateTime.utc(2026, 7, 23, 10, 3)));

    final graph = controller.state;
    expect(
      graph.nodeById('file:lib/lonely.dart'),
      isNull,
      reason: 'only referenced by the pruned run',
    );
    expect(
      graph.nodeById('file:lib/shared.dart'),
      isNotNull,
      reason: 'still referenced by surviving task:2',
    );
    expect(graph.nodeById('file:lib/other.dart'), isNotNull);
  });

  test('task nodes without a startedAt prop count as oldest', () {
    final controller = KnowledgeGraphController(maxTaskNodes: 2);
    // A legacy record (no meta → no startedAt prop), then two dated runs.
    controller.recordRun('task:legacy', 'old-style run', const []);
    controller.recordRun(
      'task:new1',
      'newer',
      const [],
      meta: metaAt(DateTime.utc(2026, 7, 23, 10, 1)),
    );
    controller.recordRun(
      'task:new2',
      'newest',
      const [],
      meta: metaAt(DateTime.utc(2026, 7, 23, 10, 2)),
    );

    final graph = controller.state;
    expect(graph.nodeById('task:legacy'), isNull);
    expect(graph.nodesOfType(NodeType.task), hasLength(2));
  });

  test('under the cap nothing is pruned', () {
    final controller = KnowledgeGraphController(maxTaskNodes: 2);
    controller.recordRun('task:1', 'only run', [
      stepWriting('lib/a.dart'),
    ], meta: metaAt(DateTime.utc(2026, 7, 23)));

    expect(controller.state.nodeById('task:1'), isNotNull);
    expect(controller.state.nodeById('file:lib/a.dart'), isNotNull);
  });
}
