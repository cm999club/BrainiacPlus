import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Spec F4 commit 7: how the agent-run memory grows, in three series —
// the edges it gains (by node types and relation), the nodes it holds (set
// from the loaded graph at startup, not only after the first run), and the
// runs its cap drops. Every declared series starts at 0.

const _edges = 'brainiacplus_knowledge_edges_total';
const _nodes = 'brainiacplus_knowledge_nodes';
const _pruned = 'brainiacplus_knowledge_runs_pruned_total';

/// The sample lines of [metric] (no HELP/TYPE).
List<String> _lines(String render, String metric) => [
  for (final l in render.split('\n'))
    if (l.startsWith('$metric{') || l.startsWith('$metric ')) l,
];

double _sample(String render, String series) {
  final line = render
      .split('\n')
      .firstWhere((l) => l.startsWith('$series '), orElse: () => '');
  expect(line, isNotEmpty, reason: 'no sample for $series');
  return double.parse(line.split(' ').last);
}

String _edge(String source, String target, String relation) =>
    '$_edges{relation="$relation",source_type="$source",target_type="$target"}';

String _node(NodeType type) => '$_nodes{type="${type.name}"}';

ToolResult _wrote(String path) => ToolResult(
  call: AgentToolCall(tool: ToolType.writeFile, path: path, content: 'x'),
  ok: true,
  output: 'Wrote $path',
);

ToolResult _ran(String cmd) => ToolResult(
  call: AgentToolCall(tool: ToolType.run, command: cmd),
  ok: true,
  output: 'ran',
);

RunMeta _meta({DateTime? startedAt, String? parentTaskId, int subtasks = 0}) =>
    RunMeta(
      outcome: 'completed',
      startedAt: startedAt ?? DateTime.utc(2026, 10, 12, 9),
      durationMs: 1000,
      iterations: 2,
      source: parentTaskId != null ? 'team' : 'inline',
      planMode: false,
      project: '/home/u/sviluppo/rete7',
      parentTaskId: parentTaskId,
      subtasks: subtasks,
    );

/// The tuples the registry declares: three from commit 7, and task→file
/// `proposed` from commit 13, which created the relation.
const _declared = {
  ('task', 'file', 'wrote'),
  ('task', 'command', 'ran'),
  ('task', 'task', 'partOf'),
  ('task', 'file', 'proposed'),
};

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the recorder says which edges a run added', () {
    test('2 files and 1 command: 2 wrote and 1 ran; a file already linked '
        'is not counted twice', () {
      final graph = KnowledgeGraph();
      final recorded = GraphRecorder.recordRun(
        graph,
        taskId: 'task:1',
        request: 'scrivi due file',
        steps: [
          AgentStep(
            assistantText: '',
            results: [_wrote('lib/a.dart'), _wrote('lib/b.dart')],
          ),
          // The same file again, in the same run: one edge, one count.
          AgentStep(assistantText: '', results: [_wrote('lib/a.dart')]),
          AgentStep(assistantText: '', results: [_ran('flutter test')]),
        ],
        meta: _meta(),
      );

      expect(recorded.newEdges, [
        (NodeType.task, NodeType.file, EdgeRelation.wrote),
        (NodeType.task, NodeType.file, EdgeRelation.wrote),
        (NodeType.task, NodeType.command, EdgeRelation.ran),
      ]);
      expect(graph.edges, hasLength(3));
    });

    test('another run on the same file is a new edge; a subtask adds its '
        'partOf', () {
      final graph = KnowledgeGraph();
      GraphRecorder.recordRun(
        graph,
        taskId: 'task:1',
        request: 'primo',
        steps: [
          AgentStep(assistantText: '', results: [_wrote('lib/a.dart')]),
        ],
        meta: _meta(),
      );
      final second = GraphRecorder.recordRun(
        graph,
        taskId: 'task:2',
        request: 'secondo',
        steps: [
          AgentStep(assistantText: '', results: [_wrote('lib/a.dart')]),
        ],
        meta: _meta(parentTaskId: 'team:1'),
      );
      expect(second.newEdges, [
        (NodeType.task, NodeType.task, EdgeRelation.partOf),
        (NodeType.task, NodeType.file, EdgeRelation.wrote),
      ]);
    });

    test('a container adds no file or command edge', () {
      final graph = KnowledgeGraph();
      final recorded = GraphRecorder.recordRun(
        graph,
        taskId: 'team:1',
        request: 'squadra',
        steps: [
          AgentStep(assistantText: '', results: [_wrote('lib/a.dart')]),
        ],
        meta: _meta(subtasks: 2),
      );
      expect(recorded.newEdges, isEmpty);
    });

    test('a run without meta still reports its edges', () {
      final recorded = GraphRecorder.recordRun(
        KnowledgeGraph(),
        taskId: 'task:1',
        request: 'senza meta',
        steps: [
          AgentStep(assistantText: '', results: [_ran('ls')]),
        ],
      );
      expect(recorded.newEdges, [
        (NodeType.task, NodeType.command, EdgeRelation.ran),
      ]);
    });

    test('KnowledgeGraph.addEdge says whether the edge is new', () {
      final graph = KnowledgeGraph();
      expect(graph.addEdge('a', 'b', EdgeRelation.wrote), isTrue);
      expect(graph.addEdge('a', 'b', EdgeRelation.wrote), isFalse);
      expect(graph.addEdge('a', 'b', EdgeRelation.ran), isTrue);
    });
  });

  group('the controller reports every change after the save', () {
    test('maxTaskNodes 3 and 5 runs: 2 pruned', () {
      final metrics = BrainiacMetrics();
      final pruned = <int>[];
      final controller = KnowledgeGraphController(
        maxTaskNodes: 3,
        onGraphChanged: (recorded, prunedRuns, graph) {
          pruned.add(prunedRuns);
          metrics.onGraphChanged(recorded, prunedRuns, graph);
        },
      );
      for (var i = 1; i <= 5; i++) {
        controller.recordRun('task:$i', 'run $i', [
          AgentStep(assistantText: '', results: [_wrote('lib/f$i.dart')]),
        ], meta: _meta(startedAt: DateTime.utc(2026, 10, 12, 9, i)));
      }
      expect(pruned, [0, 0, 0, 1, 1]);
      final out = metrics.registry.render();
      expect(_sample(out, _pruned), 2);
      expect(_sample(out, _edge('task', 'file', 'wrote')), 5);
      // The gauge says what is left, not what was ever recorded.
      expect(_sample(out, _node(NodeType.task)), 3);
      expect(_sample(out, _node(NodeType.file)), 3);
    });

    test('a change observer that throws breaks neither the record nor the '
        'run observers', () {
      var observed = 0;
      final controller = KnowledgeGraphController(
        onGraphChanged: (_, _, _) => throw StateError('boom'),
        onRunObserved: (_, _, _) => observed++,
      );
      controller.recordRun('task:1', 'run', const [], meta: _meta());
      expect(controller.state.nodeById('task:1'), isNotNull);
      expect(observed, 1);
    });

    test('a run without meta still reaches the change observer', () {
      var changes = 0;
      KnowledgeGraphController(
        onGraphChanged: (_, _, _) => changes++,
      ).recordRun('task:1', 'senza meta', const []);
      expect(changes, 1);
    });
  });

  group('the registry declares the growth series at zero', () {
    test('a fresh registry: 8 node types, the 4 declared edge tuples and '
        'the pruned counter, all at 0', () {
      final out = BrainiacMetrics().registry.render();
      final nodeLines = _lines(out, _nodes);
      expect(nodeLines, hasLength(NodeType.values.length));
      for (final t in NodeType.values) {
        expect(_sample(out, _node(t)), 0);
      }
      final edgeLines = _lines(out, _edges);
      expect(edgeLines, hasLength(_declared.length));
      for (final (s, t, r) in _declared) {
        expect(_sample(out, _edge(s, t, r)), 0);
      }
      expect(_lines(out, _pruned), ['$_pruned 0']);
    });

    test('after records the gauge matches nodesOfType and every emitted '
        'tuple is a declared one', () {
      final metrics = BrainiacMetrics();
      final controller = KnowledgeGraphController(
        onGraphChanged: metrics.onGraphChanged,
      );
      controller.recordRun('task:1', 'scrivi', [
        AgentStep(
          assistantText: '',
          results: [_wrote('lib/a.dart'), _ran('dart test')],
        ),
      ], meta: _meta());
      controller.recordRun('task:2', 'sottocompito', [
        AgentStep(assistantText: '', results: [_wrote('lib/b.dart')]),
      ], meta: _meta(parentTaskId: 'task:1'));
      final out = metrics.registry.render();
      for (final t in NodeType.values) {
        expect(
          _sample(out, _node(t)),
          controller.state.nodesOfType(t).length,
          reason: t.name,
        );
      }
      final emitted = {
        for (final l in _lines(out, _edges))
          (
            RegExp('source_type="([^"]*)"').firstMatch(l)!.group(1)!,
            RegExp('target_type="([^"]*)"').firstMatch(l)!.group(1)!,
            RegExp('relation="([^"]*)"').firstMatch(l)!.group(1)!,
          ),
      };
      expect(emitted, _declared);
      expect(_sample(out, _edge('task', 'file', 'wrote')), 2);
      expect(_sample(out, _edge('task', 'command', 'ran')), 1);
      expect(_sample(out, _edge('task', 'task', 'partOf')), 1);
    });

    test('nothing about a file or a command leaves in a label', () {
      final metrics = BrainiacMetrics();
      KnowledgeGraphController(
        onGraphChanged: metrics.onGraphChanged,
      ).recordRun('task:"secret"', 'richiesta segreta', [
        AgentStep(
          assistantText: '',
          results: [
            _wrote('/home/u/secret "x".dart'),
            _ran('curl https://example.com/token'),
          ],
        ),
      ], meta: _meta());
      final out = metrics.registry.render();
      for (final poison in ['secret', 'segret', 'example.com', 'curl']) {
        expect(out, isNot(contains(poison)), reason: poison);
      }
    });
  });

  group('the app wiring', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('knowledge_growth'));
    tearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    ProviderContainer container(String persistPath) {
      final c = ProviderContainer(
        overrides: [
          knowledgeGraphProvider.overrideWith(
            (ref) => appKnowledgeGraphController(ref, persistPath: persistPath),
          ),
          backgroundTaskStoreProvider.overrideWithValue(_MemStore()),
          backgroundCheckpointRootProvider.overrideWithValue(
            () => Directory('${dir.path}/checkpoints'),
          ),
          backendStatusProvider.overrideWith(
            (ref) async => (primary: true, fallback: null),
          ),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    test('right after start, knowledge_nodes{type="task"} is the runs in '
        'memory, before any run', () async {
      final path = '${dir.path}/knowledge_graph.json';
      final saved = KnowledgeGraph();
      for (var i = 0; i < 7; i++) {
        saved.upsertNode(
          GraphNode(id: 'task:$i', type: NodeType.task, label: 'run $i'),
        );
      }
      saved.upsertNode(
        const GraphNode(
          id: 'file:/w/lib/a.dart',
          type: NodeType.file,
          label: 'a',
        ),
      );
      saved.addEdge('task:0', 'file:/w/lib/a.dart', EdgeRelation.wrote);
      File(path).writeAsStringSync(jsonEncode(saved.toJson()));

      final c = container(path);
      c.read(metricsWiringProvider);
      final out = c.read(metricsProvider).registry.render();
      expect(_sample(out, _node(NodeType.task)), 7);
      expect(_sample(out, _node(NodeType.file)), 1);
      expect(_sample(out, _node(NodeType.command)), 0);
      // Loading counts nothing as grown: the edges were there already.
      expect(_sample(out, _edge('task', 'file', 'wrote')), 0);
    });

    test(
      'a run recorded through the app controller grows the series',
      () async {
        final c = container('${dir.path}/knowledge_graph.json');
        c.read(metricsWiringProvider);
        c.read(knowledgeGraphProvider.notifier).recordRun('task:1', 'scrivi', [
          AgentStep(assistantText: '', results: [_wrote('lib/a.dart')]),
        ], meta: _meta());
        await c.read(knowledgeGraphProvider.notifier).idle;
        final out = c.read(metricsProvider).registry.render();
        expect(_sample(out, _edge('task', 'file', 'wrote')), 1);
        expect(_sample(out, _node(NodeType.task)), 1);
        expect(_sample(out, _node(NodeType.file)), 1);
      },
    );
  });
}
