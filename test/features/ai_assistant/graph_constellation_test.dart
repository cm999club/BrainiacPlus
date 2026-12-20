import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Tristate;

import 'package:brainiac_plus/core/graph/graphify_graph.dart';
import 'package:brainiac_plus/core/graph/layout_runner_provider.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_canvas.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_scene.dart';
import 'package:brainiac_plus/core/widgets/graph/keyed_graph_canvas.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_view.dart';
import 'package:brainiac_plus/features/dashboard/services/code_map_builder.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../core/graph/source_graph_fixtures.dart';
import '../../core/widgets/graph/fake_layout_runner.dart';

KnowledgeGraph _graph(
  List<String> ids, {
  List<(String, String)> edges = const [],
  Map<String, Map<String, String>> props = const {},
}) {
  final g = KnowledgeGraph();
  for (final id in ids) {
    g.upsertNode(
      GraphNode(
        id: id,
        type: id.startsWith('task') ? NodeType.task : NodeType.file,
        label: 'L-$id',
        props: props[id] ?? const {},
      ),
    );
  }
  for (final (from, to) in edges) {
    g.addEdge(from, to, EdgeRelation.wrote);
  }
  return g;
}

/// A node of the map, by the name inside its spoken label («file,
/// “L-file:a”»).
SemanticsFinder _node(String name) =>
    find.semantics.byLabel(RegExp('“${RegExp.escape(name)}”'));

class _Host {
  _Host(this.tester);
  final WidgetTester tester;
  final runners = FakeLayoutRunners();

  /// The runner the canvas uses now.
  FakeLayoutRunner get runner => runners.last;
  final tapped = <GraphNode>[];

  Future<void> pump(
    KnowledgeGraph graph, {
    String? selected,
    Set<String>? highlighted,
    Map<String, int>? marks,
  }) => tester.pumpWidget(
    ProviderScope(
      overrides: [layoutRunnerFactoryProvider.overrideWithValue(runners.call)],
      child: MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 600,
            child: GraphConstellation(
              graph: graph,
              selectedNodeId: selected,
              highlightedNodeIds: highlighted,
              onNodeTap: tapped.add,
              marks: marks,
            ),
          ),
        ),
      ),
    ),
  );

  Future<void> frame(List<double> positions) async {
    runner.emit(positions);
    await tester.pump();
  }
}

void main() {
  testWidgets('renders the graph on a GraphCanvas, nodes in id order', (
    tester,
  ) async {
    final h = _Host(tester);
    await h.pump(
      _graph(
        ['task:2', 'file:b', 'file:a'],
        edges: [('task:2', 'file:a'), ('task:2', 'file:b')],
      ),
    );

    expect(find.byType(GraphCanvas), findsOne);
    final input = h.runner.inputs.single;
    expect(input.nodeCount, 3);
    // Sorted ids: file:a = 0, file:b = 1, task:2 = 2.
    expect(input.edgeSources, [2, 2]);
    expect(input.edgeTargets, [0, 1]);
    for (final id in ['task:2', 'file:b', 'file:a']) {
      expect(_node('L-$id'), findsOne);
    }
  });

  testWidgets('a tap hands back the node as the graph has it now', (
    tester,
  ) async {
    final h = _Host(tester);
    await h.pump(_graph(['task:1', 'file:a'], edges: [('task:1', 'file:a')]));
    // Same ids, labels and edges, new props: no new layout, fresh node.
    await h.pump(
      _graph(
        ['task:1', 'file:a'],
        edges: [('task:1', 'file:a')],
        props: {
          'task:1': {'outcome': 'completed'},
        },
      ),
    );
    expect(h.runner.inputs, hasLength(1));

    tester.semantics.tap(_node('L-task:1'));
    expect(h.tapped.single.id, 'task:1');
    expect(h.tapped.single.props['outcome'], 'completed');
  });

  testWidgets('a run that gets its outcome is announced with it, though '
      'nothing else changed', (tester) async {
    final h = _Host(tester);
    await h.pump(_graph(['task:1', 'file:a'], edges: [('task:1', 'file:a')]));
    expect(find.semantics.byLabel(RegExp('^run senza esito, ')), findsOne);

    await h.pump(
      _graph(
        ['task:1', 'file:a'],
        edges: [('task:1', 'file:a')],
        props: {
          'task:1': {'outcome': 'failed'},
        },
      ),
    );
    expect(find.semantics.byLabel(RegExp('^run fallita, ')), findsOne);
    expect(find.semantics.byLabel(RegExp('^run senza esito, ')), findsNothing);
    expect(h.runner.inputs, hasLength(1), reason: 'same graph, same layout');
  });

  testWidgets('a new graph carries positions over by node id', (tester) async {
    final h = _Host(tester);
    await h.pump(_graph(['file:a', 'file:b'], edges: [('file:a', 'file:b')]));
    await h.frame([10, 20, 30, 40]);

    // An agent run adds a node: a and b keep their place, c is new.
    await h.pump(
      _graph(
        ['file:a', 'file:b', 'file:c'],
        edges: [('file:a', 'file:b'), ('file:b', 'file:c')],
      ),
    );
    expect(h.runner.inputs, hasLength(2));
    final carried = h.runner.inputs.last.initialPositions!;
    expect(carried.sublist(0, 4), [10, 20, 30, 40]);
    expect(carried[4].isNaN && carried[5].isNaN, isTrue);
  });

  testWidgets('a new relation between nodes already on the map keeps their '
      'places', (tester) async {
    final h = _Host(tester);
    final ids = ['file:a', 'file:b', 'file:c'];
    await h.pump(_graph(ids, edges: [('file:a', 'file:b')]));
    await h.frame([10, 20, 30, 40, 50, 60]);

    // Un agente lega due file già sulla mappa: stessi nodi, un arco in più.
    await h.pump(
      _graph(ids, edges: [('file:a', 'file:b'), ('file:b', 'file:c')]),
    );
    expect(h.runner.inputs, hasLength(2), reason: 'new edges, new layout');
    expect(h.runner.inputs.last.edgeSources, hasLength(2));
    expect(h.runner.inputs.last.initialPositions, [10, 20, 30, 40, 50, 60]);
  });

  testWidgets('positions survive a detour through another neighbourhood', (
    tester,
  ) async {
    final h = _Host(tester);
    final ab = _graph(['file:a', 'file:b'], edges: [('file:a', 'file:b')]);
    await h.pump(ab);
    await h.frame([1, 2, 3, 4]);

    await h.pump(_graph(['file:c', 'file:d'], edges: [('file:c', 'file:d')]));
    await h.frame([50, 60, 70, 80]);
    await h.pump(_graph(['file:a', 'file:b'], edges: [('file:a', 'file:b')]));

    expect(h.runner.inputs, hasLength(3));
    expect(h.runner.inputs.last.initialPositions, [1, 2, 3, 4]);

    // Before the first frame of a new layout, the positions in hand are the
    // old graph's: they are not pinned on the new nodes.
    await h.pump(_graph(['file:e', 'file:f'], edges: [('file:e', 'file:f')]));
    await h.pump(
      _graph(
        ['file:e', 'file:f', 'file:g'],
        edges: [('file:e', 'file:f'), ('file:f', 'file:g')],
      ),
    );
    expect(
      h.runner.inputs.last.initialPositions!.every((v) => v.isNaN),
      isTrue,
    );
  });

  testWidgets('highlightedNodeIds dims the rest without a new layout', (
    tester,
  ) async {
    final h = _Host(tester);
    final g = _graph(
      ['file:a', 'file:b', 'task:1'],
      edges: [('task:1', 'file:a'), ('task:1', 'file:b')],
    );
    await h.pump(g);
    await h.pump(g, highlighted: {'file:a'});

    expect(h.runner.inputs, hasLength(1), reason: 'a search never relays');
    String value(String name) =>
        _node(name).evaluate().single.getSemanticsData().value;
    expect(value('L-file:a'), 'corrisponde alla ricerca');
    expect(value('L-file:b'), 'non corrisponde alla ricerca');
    expect(value('L-task:1'), 'non corrisponde alla ricerca');

    await h.pump(g);
    expect(value('L-task:1'), isEmpty);
  });

  testWidgets('marks reach the canvas by node id, and changing them '
      'repaints without a new layout', (tester) async {
    final h = _Host(tester);
    final g = _graph(
      ['file:a', 'file:b', 'task:1'],
      edges: [('task:1', 'file:a'), ('task:1', 'file:b')],
    );
    Uint8List? marks() => tester
        .widget<KeyedGraphCanvas>(find.byType(KeyedGraphCanvas))
        .model
        .marks;

    await h.pump(g);
    expect(marks(), isNull, reason: 'no marks, the map of before');

    await h.pump(g, marks: {'file:b': 3});
    // Ordine per id: file:a, file:b, task:1.
    expect(marks(), [0, 3, 0]);
    await h.pump(g, marks: {'file:a': 1, 'file:b': 3});
    expect(marks(), [1, 3, 0]);
    await h.pump(g);
    expect(marks(), isNull);
    expect(h.runner.inputs, hasLength(1), reason: 'marks never relay');
  });

  testWidgets('selectedNodeId highlights that node', (tester) async {
    final h = _Host(tester);
    await h.pump(
      _graph(['file:a', 'file:b'], edges: [('file:a', 'file:b')]),
      selected: 'file:b',
    );

    final b = _node('L-file:b').evaluate().single;
    expect(b.getSemanticsData().flagsCollection.isSelected, Tristate.isTrue);
    final a = _node('L-file:a').evaluate().single;
    expect(
      a.getSemanticsData().flagsCollection.isSelected,
      isNot(Tristate.isTrue),
    );
  });

  testWidgets('edges to nodes the graph does not have are skipped', (
    tester,
  ) async {
    final h = _Host(tester);
    final g = _graph(['file:a', 'file:b'], edges: [('file:a', 'file:b')])
      ..addEdge('file:a', 'ghost', EdgeRelation.relatedTo);
    await h.pump(g);
    expect(h.runner.inputs.single.edgeSources, hasLength(1));
  });

  testWidgets('the small floating code-map panel shows the whole map', (
    tester,
  ) async {
    final runners = FakeLayoutRunners();
    final ids = [for (var i = 0; i < 12; i++) 'file:$i'];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          layoutRunnerFactoryProvider.overrideWithValue(runners.call),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              // La finestra fluttuante della mappa del codice è ~460×380.
              child: SizedBox(
                width: 460,
                height: 380,
                child: GraphConstellation(
                  graph: _graph(
                    ids,
                    edges: [for (var i = 1; i < 12; i++) ('file:0', 'file:$i')],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final positions = <double>[];
    for (var i = 0; i < 12; i++) {
      positions.addAll([100.0 * (i % 4) - 150, 80.0 * (i ~/ 4) - 80]);
    }
    runners.last.emit(positions);
    await tester.pump();

    expect(tester.takeException(), isNull);
    final box = tester.getRect(find.byType(GraphCanvas));
    final nodes = find.semantics
        .byPredicate((n) => n.label.contains('“L-file:'))
        .evaluate()
        .toList();
    expect(nodes, hasLength(12), reason: 'every node labelled, none clipped');
    for (final node in nodes) {
      // Semantics rects are in the canvas's own coordinates.
      expect(node.rect.center.dx, inInclusiveRange(0, box.width));
      expect(node.rect.center.dy, inInclusiveRange(0, box.height));
    }
  });

  testWidgets('a real-sized star in the floating panel names its '
      'neighbours: the project node no longer floats away and drives the fit', (
    tester,
  ) async {
    // Come order_detail_screen.dart di lumenbistro: 19 file attorno.
    tester.view
      ..physicalSize = const Size(800, 600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final names = [
      for (var i = 0; i < 19; i++) 'n${i.toString().padLeft(2, '0')}',
    ];
    final source = SourceGraph.build(
      root: '/proj',
      files: [
        'lib/order_detail_screen.dart',
        for (final n in names) 'lib/$n.dart',
      ],
      packageName: 'demo',
      readDart: (path) => path == 'lib/order_detail_screen.dart'
          ? [for (final n in names) "import '$n.dart';"].join('\n')
          : '',
    );
    final map = CodeMapBuilder.build(
      source,
      projectPath: '/proj',
      name: 'lumenbistro',
      selectedPath: 'lib/order_detail_screen.dart',
    );
    expect(map.graph.nodes, hasLength(21));
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 460,
                height: 342,
                child: GraphConstellation(
                  graph: map.graph,
                  selectedNodeId: 'file:lib/order_detail_screen.dart',
                  viewInsets: const EdgeInsets.only(top: 32),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 400; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final scene =
        (tester
                    .widget<CustomPaint>(
                      find.byWidgetPredicate(
                        (w) =>
                            w is CustomPaint && w.painter is GraphCanvasPainter,
                      ),
                    )
                    .painter!
                as GraphCanvasPainter)
            .scene;
    // Slegato, il nodo progetto si allontanava e il fit si allargava per
    // lui: 14 nomi su 21. Agganciato al file aperto, tutti i vicini.
    //
    // In cima e in fondo alla stella i nomi si toccano: con Ahem, il font
    // dei test (ogni glifo largo 1 em), ne resta fuori uno; prima, slegato
    // il nodo progetto, ne restavano fuori sette.
    final placed = {
      for (final (node, _) in scene.debugPlacedLabels) scene.data.labels[node],
    };
    expect(
      names.where((n) => placed.contains('$n.dart')).length,
      greaterThanOrEqualTo(18),
      reason: '$placed',
    );
    expect(placed, contains('lumenbistro'));
  });

  testWidgets('the real code map in the floating panel names all 14 nodes, '
      'none under the map\'s chips', (tester) async {
    // La mappa vera attorno a ollama_service.dart (fixture graphify 0.9.12):
    // 13 file e il nodo progetto, nei 460×342 utili del pannello flottante,
    // con i chip della mappa (120×32 in alto a destra) dichiarati come
    // inset in alto.
    //
    // I 12 vicini sono quelli con cui il fit è stato accettato (commit 3):
    // i più collegati. Dal commit 18 la mappa mette il codice prima dei
    // test e ne sceglie altri; con i font dell'app anche quella nomina 14
    // nodi su 14, ma con Ahem, il font dei test (ogni glifo largo 1 em,
    // ogni nome al tetto dei 180 px), un nome resta fuori: il test riguarda
    // il fit, non il rango, e tiene i suoi dati.
    tester.view
      ..physicalSize = const Size(800, 600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final g = sourceGraphOfGraphify(
      GraphifyGraph.parse(
        File('test/fixtures/graphify/graph-200.json').readAsStringSync(),
        packageName: 'brainiac_plus',
      ),
    );
    const ollama = 'lib/core/services/ollama_service.dart';
    final degree = List.filled(g.fileCount, 0);
    for (var k = 0; k < g.arcCount; k++) {
      degree[g.importerOf(k)]++;
      degree[g.importedOf(k)]++;
    }
    final o = g.indexOf(ollama)!;
    final neighbours = [
      for (var k = 0; k < g.arcCount; k++)
        if (g.importedOf(k) == o) g.importerOf(k),
    ]..sort((a, b) => degree[b] != degree[a] ? degree[b] - degree[a] : a - b);
    final map = KnowledgeGraph()
      ..upsertNode(
        const GraphNode(
          id: 'project:BrainiacPlus',
          type: NodeType.project,
          label: 'BrainiacPlus',
        ),
      );
    for (final i in [o, ...neighbours.take(12)]) {
      map.upsertNode(CodeMapBuilder.fileNode('/proj', '/proj/${g.files[i]}'));
      if (i != o) {
        map.addEdge('file:${g.files[i]}', 'file:$ollama', EdgeRelation.imports);
      }
    }
    expect(map.nodes, hasLength(14));
    const panel = Size(460, 342);
    const chips = Rect.fromLTWH(460 - 120, 0, 120, 32);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox.fromSize(
                size: panel,
                child: GraphConstellation(
                  graph: map,
                  selectedNodeId: 'file:$ollama',
                  viewInsets: EdgeInsets.only(top: chips.height),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 400; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final scene =
        (tester
                    .widget<CustomPaint>(
                      find.byWidgetPredicate(
                        (w) =>
                            w is CustomPaint && w.painter is GraphCanvasPainter,
                      ),
                    )
                    .painter!
                as GraphCanvasPainter)
            .scene;
    expect(scene.lastLabelCount, 14);
    for (final (node, box) in scene.debugPlacedLabels) {
      expect(
        box.overlaps(chips),
        isFalse,
        reason: 'label of node $node at $box',
      );
      expect((Offset.zero & panel).intersect(box), box, reason: 'cut: $box');
    }
  });
}
