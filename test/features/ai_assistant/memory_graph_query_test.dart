import 'package:brainiac_plus/core/graph/graph_query.dart';
import 'package:brainiac_plus/core/graph/graph_topology.dart';
import 'package:brainiac_plus/core/graph/graph_view_settings.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/memory_graph_model.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/memory_graph_query.dart';
import 'package:flutter_test/flutter_test.dart';

/// A small memory shaped like the real one (§1.4): runs with and without
/// data, the files they wrote and the commands they ran.
KnowledgeGraph _memory() {
  final g = KnowledgeGraph();
  g.upsertNode(
    const GraphNode(
      id: 'task:1',
      type: NodeType.task,
      label: 'Build the app',
      props: {'outcome': 'failed', 'startedAt': '2026-10-08T10:00:00Z'},
    ),
  );
  g.upsertNode(
    const GraphNode(
      id: 'task:2',
      type: NodeType.task,
      label: 'fix the tests',
      props: {'outcome': 'completed', 'verdict': 'passedWithConditions'},
    ),
  );
  g.upsertNode(
    const GraphNode(id: 'task:3', type: NodeType.task, label: 'legacy run'),
  );
  g.upsertNode(
    const GraphNode(
      id: 'file:lib/core/main.dart',
      type: NodeType.file,
      label: 'main.dart',
      props: {'path': 'lib/core/main.dart'},
    ),
  );
  g.upsertNode(
    const GraphNode(
      id: r'file:test\widget_test.dart',
      type: NodeType.file,
      label: 'widget_test.dart',
      props: {'path': r'.\test\widget_test.dart'},
    ),
  );
  g.upsertNode(
    const GraphNode(
      id: 'command:flutter test',
      type: NodeType.command,
      label: 'flutter test',
    ),
  );
  g.addEdge('task:1', 'file:lib/core/main.dart', EdgeRelation.wrote);
  g.addEdge('task:2', r'file:test\widget_test.dart', EdgeRelation.wrote);
  g.addEdge('task:2', 'command:flutter test', EdgeRelation.ran);
  g.addEdge('task:2', 'task:1', EdgeRelation.partOf);
  // Un arco verso un nodo che non c'è più non conta.
  g.addEdge('task:3', 'file:gone.dart', EdgeRelation.wrote);
  return g;
}

void main() {
  final graph = _memory();
  final model = MemoryGraphModel.of(graph);
  final query = MemoryGraphQuery(model.nodes, graph.edges);

  /// The ids [source] takes, in the model's order.
  List<String> hits(String source) {
    final q = GraphQuery.parse(source, fields: query.fields);
    expect(q.isValid, isTrue, reason: q.error?.message);
    final mask = evaluate(q, query);
    return [
      for (var i = 0; i < mask.length; i++)
        if (mask[i] == 1) model.nodes[i].id,
    ];
  }

  test('one node per model node, in the model order', () {
    expect(query.nodeCount, model.nodes.length);
    expect(query.fields, QueryFields.memory);
  });

  test('bare text looks into the label and the path', () {
    expect(hits('main'), ['file:lib/core/main.dart']);
    expect(hits('lib/core'), ['file:lib/core/main.dart']);
    expect(hits('BUILD'), ['task:1']);
  });

  test('path: and file: read the path, slashes normalised', () {
    expect(hits('path:test/'), [r'file:test\widget_test.dart']);
    expect(hits(r'path:test\widget'), [r'file:test\widget_test.dart']);
    expect(hits('file:widget'), [r'file:test\widget_test.dart']);
    expect(hits('path:*'), [
      'file:lib/core/main.dart',
      r'file:test\widget_test.dart',
    ]);
  });

  test('label: reads the label only', () {
    expect(hits('label:lib'), isEmpty);
    expect(
      hits('label:test'),
      ['command:flutter test', 'task:2', r'file:test\widget_test.dart']..sort(),
    );
  });

  test('type: and its Italian aliases', () {
    expect(hits('type:task'), ['task:1', 'task:2', 'task:3']);
    expect(hits('type:compito'), ['task:1', 'task:2', 'task:3']);
    expect(hits('tag:comando'), ['command:flutter test']);
    expect(hits('type:file'), [
      'file:lib/core/main.dart',
      r'file:test\widget_test.dart',
    ]);
    expect(hits('type:cartella'), isEmpty);
  });

  test('outcome: and verdict: compare whole values, aliases too', () {
    expect(hits('outcome:failed'), ['task:1']);
    expect(hits('outcome:fallita'), ['task:1']);
    expect(hits('outcome:Completata'), ['task:2']);
    expect(hits('verdict:passed'), isEmpty);
    expect(hits('verdict:passedWithConditions'), ['task:2']);
    expect(hits('verdict:"con riserva"'), ['task:2']);
    expect(hits('type:compito -outcome:*'), ['task:3']);
  });

  test('relation: an incident edge with that relation, either end', () {
    expect(hits('relation:wrote'), [
      'file:lib/core/main.dart',
      r'file:test\widget_test.dart',
      'task:1',
      'task:2',
    ]);
    expect(hits('relation:scritto'), hits('relation:wrote'));
    expect(hits('relation:eseguito'), ['command:flutter test', 'task:2']);
    expect(hits('relation:partedi'), ['task:1', 'task:2']);
    expect(hits('relation:partOf'), ['task:1', 'task:2']);
    // task:3 wrote a file that is gone: no relation left.
    expect(hits('-relation:*'), ['task:3']);
  });

  test('a field of the code graph is text in the memory', () {
    final q = GraphQuery.parse('ext:dart', fields: query.fields);
    expect(q.toString(), '"ext:dart"');
    expect(evaluate(q, query).every((m) => m == 0), isTrue);
  });

  test('the suggestions name only memory fields', () {
    final texts = [for (final s in MemoryGraphQuery.suggestions) s.text];
    expect(
      texts,
      containsAll([
        'type:compito',
        'outcome:fallita',
        'relation:scritto',
        'path:lib/',
      ]),
    );
    for (final s in MemoryGraphQuery.suggestions) {
      expect(QueryFields.memory, containsAll(s.fields), reason: s.text);
      expect(GraphQuery.parse(s.text, fields: query.fields).isValid, isTrue);
      expect(s.hint, isNotEmpty);
    }
    expect(
      suggestionsFor(query.fields, MemoryGraphQuery.suggestions),
      MemoryGraphQuery.suggestions,
    );
  });

  test('the memory\'s view points every edge from its source to its target: '
      'one arrow each, at the end the run wrote or ran', () {
    final view = MemoryGraphModel.of(_memory()).view;
    expect(view.edgeSources, isNotEmpty);
    expect(view.edgeDirected, hasLength(view.edgeSources.length));
    expect(view.edgeDirected!.toSet(), {edgeForward});
    expect(view.edgeWeightClass, isNull, reason: 'every link weighs the same');
  });

  group('filterMemoryGraph', () {
    List<String> ids(KnowledgeGraph g) =>
        [for (final n in g.nodes) n.id]..sort();

    test('default filters give back the very same graph', () {
      expect(
        identical(filterMemoryGraph(graph, const GraphFilters()), graph),
        isTrue,
      );
    });

    test('«Filtra» keeps what the query takes, and the edges among them', () {
      final runs = filterMemoryGraph(
        graph,
        const GraphFilters(query: 'type:compito'),
      );
      expect(ids(runs), ['task:1', 'task:2', 'task:3']);
      expect([for (final e in runs.edges) e.key], ['task:2|partOf|task:1']);
      // Il grafo d'origine non si tocca.
      expect(graph.nodes, hasLength(6));
    });

    test('«Orfani» off drops the nodes left without a link', () {
      final linked = filterMemoryGraph(
        graph,
        const GraphFilters(orphans: false),
      );
      // task:3 points only at a file that is gone.
      expect(ids(linked), ids(graph)..remove('task:3'));
      final runs = filterMemoryGraph(
        graph,
        const GraphFilters(query: 'type:compito', orphans: false),
      );
      expect(ids(runs), ['task:1', 'task:2']);
    });

    test('filters that take everything give an empty graph', () {
      final none = filterMemoryGraph(graph, const GraphFilters(query: 'zzz'));
      expect(none.nodes, isEmpty);
      expect(none.edges, isEmpty);
    });
  });
}
