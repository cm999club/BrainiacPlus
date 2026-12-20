import 'package:brainiac_plus/core/graph/graph_query.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/memory_graph_model.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/memory_graph_query.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/screens/agent_runs_screen.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// F4 spec, commit 13 (D3): a run in Plan mode simulates its writes — the
// executor answers «PLAN: would write …» with ok: true and touches nothing.
// The memory used to record those as `wrote`, so a plan stood among a
// file's writers. They are `proposed` now, and a plan run never writes.

const _project = '/home/u/sviluppo/rete7';

/// What the executor answers in Plan mode (agent_tool_executor.dart).
ToolResult _planWrite(String path) => ToolResult(
  call: AgentToolCall(tool: ToolType.writeFile, path: path, content: 'x'),
  ok: true,
  output: 'PLAN: would write $path',
);

ToolResult _planEdit(String path) => ToolResult(
  call: AgentToolCall(
    tool: ToolType.editFile,
    path: path,
    oldText: 'a',
    newText: 'b',
  ),
  ok: true,
  output: 'PLAN: would edit $path',
);

ToolResult _wrote(String path) => ToolResult(
  call: AgentToolCall(tool: ToolType.writeFile, path: path, content: 'x'),
  ok: true,
  output: 'Wrote $path',
);

RunMeta _meta({required bool plan}) => RunMeta(
  outcome: 'completed',
  startedAt: DateTime.utc(2026, 10, 12, 9),
  durationMs: 1000,
  iterations: 1,
  source: 'inline',
  planMode: plan,
  project: _project,
  root: _project,
);

/// The ids of the runs with a [relation] edge into [fileId].
Set<String> _sourcesInto(KnowledgeGraph g, String fileId, EdgeRelation r) => {
  for (final e in g.edges)
    if (e.to == fileId && e.relation == r) e.from,
};

const _edges = 'brainiacplus_knowledge_edges_total';

String _edge(String relation) =>
    '$_edges{relation="$relation",source_type="task",target_type="file"}';

double _sample(String render, String series) {
  final line = render
      .split('\n')
      .firstWhere((l) => l.startsWith('$series '), orElse: () => '');
  expect(line, isNotEmpty, reason: 'no sample for $series');
  return double.parse(line.split(' ').last);
}

class _Seeded extends KnowledgeGraphController {
  _Seeded(KnowledgeGraph graph) : super() {
    state = graph;
  }
}

void main() {
  group('the recorder', () {
    test('planMode true with «PLAN: would write» gives a proposed edge and '
        'no wrote edge', () {
      final graph = KnowledgeGraph();
      final recorded = GraphRecorder.recordRun(
        graph,
        taskId: 'task:plan',
        request: 'proponi i livelli',
        steps: [
          AgentStep(
            assistantText: '',
            results: [
              _planWrite('lib/game/levels.dart'),
              _planEdit('lib/game/water_grid.dart'),
            ],
          ),
        ],
        meta: _meta(plan: true),
      );

      final relations = {for (final e in graph.edges) e.relation};
      expect(relations, {EdgeRelation.proposed});
      expect(graph.edges, hasLength(2));
      expect(recorded.newEdges, [
        (NodeType.task, NodeType.file, EdgeRelation.proposed),
        (NodeType.task, NodeType.file, EdgeRelation.proposed),
      ]);
      // The file is still in the memory, as what the plan proposed.
      expect(graph.nodesOfType(NodeType.file), hasLength(2));
    });

    test('a plan run never appears among a file\'s writers', () {
      final graph = KnowledgeGraph();
      GraphRecorder.recordRun(
        graph,
        taskId: 'task:plan',
        request: 'piano',
        steps: [
          AgentStep(assistantText: '', results: [_planWrite('lib/a.dart')]),
        ],
        meta: _meta(plan: true),
      );
      GraphRecorder.recordRun(
        graph,
        taskId: 'task:agent',
        request: 'fallo',
        steps: [
          AgentStep(assistantText: '', results: [_wrote('lib/a.dart')]),
        ],
        meta: _meta(plan: false),
      );
      final file = graph.nodesOfType(NodeType.file).single.id;
      expect(_sourcesInto(graph, file, EdgeRelation.wrote), {'task:agent'});
      expect(_sourcesInto(graph, file, EdgeRelation.proposed), {'task:plan'});
    });

    test('an Agent-mode run still writes', () {
      final graph = KnowledgeGraph();
      GraphRecorder.recordRun(
        graph,
        taskId: 'task:agent',
        request: 'fallo',
        steps: [
          AgentStep(assistantText: '', results: [_wrote('lib/a.dart')]),
        ],
        meta: _meta(plan: false),
      );
      expect(graph.edges.single.relation, EdgeRelation.wrote);
    });
  });

  group('the relation on disk', () {
    test('a JSON with proposed, read by the fromJson of before, becomes '
        'unknown; this build reads it back', () {
      final graph = KnowledgeGraph();
      GraphRecorder.recordRun(
        graph,
        taskId: 'task:plan',
        request: 'piano',
        steps: [
          AgentStep(assistantText: '', results: [_planWrite('lib/a.dart')]),
        ],
        meta: _meta(plan: true),
      );
      final json = graph.toJson();
      final saved = (json['edges'] as List).single as Map<String, dynamic>;
      // By name, never by index: an older build looks the name up.
      expect(saved['relation'], 'proposed');

      // The reader of before this commit: the same lookup over the names
      // it knew, unknown for any other.
      const before = [
        EdgeRelation.wrote,
        EdgeRelation.ran,
        EdgeRelation.produced,
        EdgeRelation.relatedTo,
        EdgeRelation.partOf,
        EdgeRelation.imports,
        EdgeRelation.unknown,
      ];
      EdgeRelation readBefore(Object? name) => before.firstWhere(
        (r) => r.name == name,
        orElse: () => EdgeRelation.unknown,
      );
      expect(readBefore(saved['relation']), EdgeRelation.unknown);
      // And today's reader does the same with a name it does not know.
      expect(
        GraphEdge.fromJson(const {
          'from': 'a',
          'to': 'b',
          'relation': 'someLaterRelation',
        }).relation,
        EdgeRelation.unknown,
      );

      expect(
        KnowledgeGraph.fromJson(json).edges.single.relation,
        EdgeRelation.proposed,
      );
    });
  });

  group('the memory\'s query', () {
    test('relation:proposto matches the plan and the file it proposed', () {
      final graph = KnowledgeGraph();
      GraphRecorder.recordRun(
        graph,
        taskId: 'task:plan',
        request: 'piano',
        steps: [
          AgentStep(assistantText: '', results: [_planWrite('lib/a.dart')]),
        ],
        meta: _meta(plan: true),
      );
      GraphRecorder.recordRun(
        graph,
        taskId: 'task:agent',
        request: 'fallo',
        steps: [
          AgentStep(assistantText: '', results: [_wrote('lib/b.dart')]),
        ],
        meta: _meta(plan: false),
      );
      final model = MemoryGraphModel.of(graph);
      final query = MemoryGraphQuery(model.nodes, graph.edges);
      List<String> hits(String source) {
        final q = GraphQuery.parse(source, fields: query.fields);
        expect(q.isValid, isTrue, reason: q.error?.message);
        final mask = evaluate(q, query);
        return [
          for (var i = 0; i < mask.length; i++)
            if (mask[i] == 1) model.nodes[i].id,
        ]..sort();
      }

      final proposedFile = graph.edges
          .firstWhere((e) => e.relation == EdgeRelation.proposed)
          .to;
      final writtenFile = graph.edges
          .firstWhere((e) => e.relation == EdgeRelation.wrote)
          .to;
      expect(hits('relation:proposto'), [proposedFile, 'task:plan']..sort());
      expect(hits('relation:proposed'), hits('relation:proposto'));
      // The plan is no writer: «scritto» keeps to the Agent-mode run.
      expect(hits('relation:scritto'), [writtenFile, 'task:agent']..sort());
    });
  });

  group('the run detail', () {
    KnowledgeGraph seeded() {
      final g = KnowledgeGraph();
      GraphRecorder.recordRun(
        g,
        taskId: 'task:plan',
        request: 'proponi i livelli',
        steps: [
          AgentStep(
            assistantText: '',
            results: [_planWrite('lib/game/levels.dart')],
          ),
        ],
        meta: _meta(plan: true),
      );
      // A plan recorded before this commit: its simulated write is a
      // `wrote` edge on disk, and it is still no write (D3).
      g.upsertNode(
        const GraphNode(
          id: 'task:legacy-plan',
          type: NodeType.task,
          label: 'vecchio piano',
          props: {
            'outcome': 'completed',
            'startedAt': '2026-10-08T18:25:52.768779',
            'durationMs': '6300',
            'planMode': 'true',
          },
        ),
      );
      g.upsertNode(
        const GraphNode(
          id: 'file:lib/arcobaleno_animation.dart',
          type: NodeType.file,
          label: 'arcobaleno_animation.dart',
          props: {'path': 'lib/arcobaleno_animation.dart'},
        ),
      );
      g.addEdge(
        'task:legacy-plan',
        'file:lib/arcobaleno_animation.dart',
        EdgeRelation.wrote,
      );
      return g;
    }

    Widget host(KnowledgeGraph graph) => ProviderScope(
      overrides: [knowledgeGraphProvider.overrideWith((ref) => _Seeded(graph))],
      child: const MaterialApp(home: AgentRunsScreen()),
    );

    testWidgets(
      'a plan run shows «FILE PROPOSTI (PIANO)», never «FILE SCRITTI»',
      (tester) async {
        await tester.pumpWidget(host(seeded()));
        await tester.tap(find.text('proponi i livelli'));
        await tester.pumpAndSettle();
        expect(find.text('FILE PROPOSTI (PIANO)'), findsOne);
        expect(find.text('FILE SCRITTI'), findsNothing);
        expect(find.text('levels.dart'), findsOne);
      },
    );

    testWidgets('a plan recorded before with a wrote edge: still proposed', (
      tester,
    ) async {
      await tester.pumpWidget(host(seeded()));
      await tester.tap(find.text('vecchio piano'));
      await tester.pumpAndSettle();
      expect(find.text('FILE PROPOSTI (PIANO)'), findsOne);
      expect(find.text('FILE SCRITTI'), findsNothing);
      expect(find.text('arcobaleno_animation.dart'), findsOne);
    });
  });

  group('the growth metric', () {
    test('the proposed series starts at 0 and grows by one', () {
      final metrics = BrainiacMetrics();
      expect(_sample(metrics.registry.render(), _edge('proposed')), 0);

      KnowledgeGraphController(
        onGraphChanged: metrics.onGraphChanged,
      ).recordRun('task:plan', 'piano', [
        AgentStep(assistantText: '', results: [_planWrite('lib/a.dart')]),
      ], meta: _meta(plan: true));

      final out = metrics.registry.render();
      expect(_sample(out, _edge('proposed')), 1);
      expect(_sample(out, _edge('wrote')), 0);
    });
  });
}
