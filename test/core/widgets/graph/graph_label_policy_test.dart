import 'dart:typed_data';
import 'dart:ui';

import 'package:brainiac_plus/core/theme/graph_node_style.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_canvas_data.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_scene.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:flutter_test/flutter_test.dart';

/// The label precedence table of the graph view (spec
/// 2026-10-11-graph-f3-obsidian-design.md §8.2), one row per kind of
/// label candidate. A commit that adds a kind of candidate adds its row
/// here; no commit changes a row it did not add.
class _Row {
  const _Row(
    this.number,
    this.name,
    this.make, {
    required this.ignoresFade,
    required this.exemptFromBudget,
    required this.winsCollisions,
    this.focus = false,
    this.others,
  });

  /// Its number in the spec's table.
  final int number;
  final String name;

  /// Turns [node] into a candidate of this kind.
  final void Function(GraphScene scene, int node) make;

  /// Labelled even below [GraphScene.labelFadeStart].
  final bool ignoresFade;

  /// Laid out even when the paint has spent [GraphScene.labelLayoutBudget].
  final bool exemptFromBudget;

  /// Drawn under its node even where another label already is.
  final bool winsCollisions;

  /// The selected or the hovered node: labelled before anything ranked,
  /// so even past the cap.
  final bool focus;

  /// Makes every node an ordinary candidate where this kind narrows the
  /// labels to itself (a search labels only its matches): what "the other
  /// labels" are, for the tests that need some.
  final void Function(GraphScene scene)? others;
}

/// Adds [node] to the scene's search matches (a new mask: masks are never
/// written in place).
void _match(GraphScene scene, int node) {
  final n = scene.data.nodeCount;
  final mask = Uint8List(n);
  final old = scene.highlighted;
  if (old != null) mask.setAll(0, old);
  mask[node] = 1;
  scene.highlighted = mask;
}

/// Pins [node]'s label (a new data: the columns are immutable).
void _pin(GraphScene scene, int node) {
  final d = scene.data;
  final pinned = Uint8List(d.nodeCount);
  final old = d.labelPinned;
  if (old != null) pinned.setAll(0, old);
  pinned[node] = 1;
  scene.data = _withPins(d, pinned);
}

GraphCanvasData _withPins(GraphCanvasData d, Uint8List pinned) =>
    GraphCanvasData(
      labels: d.labels,
      styles: d.styles,
      palette: d.palette,
      edgeSources: d.edgeSources,
      edgeTargets: d.edgeTargets,
      labelPinned: pinned,
    );

/// [d] with node 0 linked to each node of [to], and no other edge.
GraphCanvasData _linked(GraphCanvasData d, List<int> to) => GraphCanvasData(
  labels: d.labels,
  styles: d.styles,
  palette: d.palette,
  edgeSources: Int32List.fromList(List.filled(to.length, 0)),
  edgeTargets: Int32List.fromList(to),
  labelPinned: d.labelPinned,
);

/// Makes [node] a neighbour of node 0, hovered, its neighbourhood lit (the
/// dwell over): by an edge 0–[node], unless every node is already linked
/// to 0.
void _neighbour(GraphScene scene, int node) {
  assert(node != 0);
  final d = scene.data;
  var linked = false;
  for (var e = 0; e < d.edgeCount; e++) {
    if (d.edgeSources[e] == 0 && d.edgeTargets[e] == node) linked = true;
  }
  if (!linked) scene.setGraph(_linked(d, [node]), scene.positions);
  scene
    ..hovered = 0
    ..setHoverFocus(0)
    ..hoverDim = 1;
}

final _rows = [
  _Row(
    1,
    'selected',
    (s, node) => s.selected = node,
    ignoresFade: true,
    exemptFromBudget: true,
    winsCollisions: true,
    focus: true,
  ),
  _Row(
    2,
    'hovered',
    (s, node) => s.hovered = node,
    ignoresFade: true,
    exemptFromBudget: true,
    winsCollisions: true,
    focus: true,
  ),
  _Row(
    3,
    'the lit hover\'s neighbours',
    _neighbour,
    ignoresFade: true,
    exemptFromBudget: false,
    winsCollisions: false,
    // Tutti vicini di 0, e tutti corrispondenze: col vicinato acceso le
    // altre etichette sono quelle della ricerca dentro di lui (riga 4).
    others: (s) {
      final n = s.data.nodeCount;
      s
        ..setGraph(
          _linked(s.data, [for (var i = 1; i < n; i++) i]),
          s.positions,
        )
        ..highlighted = (Uint8List(n)..fillRange(0, n, 1));
    },
  ),
  _Row(
    4,
    'search matches',
    _match,
    ignoresFade: true,
    exemptFromBudget: false,
    winsCollisions: false,
    others: (s) =>
        s.highlighted = Uint8List(s.data.nodeCount)
          ..fillRange(0, s.data.nodeCount, 1),
  ),
  _Row(
    5,
    'pinned labels',
    _pin,
    ignoresFade: true,
    exemptFromBudget: false,
    winsCollisions: false,
    // Tutte fissate: le «altre» sono le fissate che vengono prima per rango.
    others: (s) => s.data = _withPins(
      s.data,
      Uint8List(s.data.nodeCount)..fillRange(0, s.data.nodeCount, 1),
    ),
  ),
  _Row(
    6,
    'the others, by rank',
    (s, node) {},
    ignoresFade: false,
    exemptFromBudget: false,
    winsCollisions: false,
  ),
];

GraphCanvasData _data(int n, {String prefix = 'n'}) => GraphCanvasData(
  labels: [for (var i = 0; i < n; i++) '$prefix$i'],
  styles: Uint8List.fromList(List.filled(n, NodeType.file.index)),
  palette: GraphNodeStyle.palette,
  edgeSources: Int32List(0),
  edgeTargets: Int32List(0),
);

/// 300 nodes on a 20-column grid, [step] world units apart. All degree 0:
/// the rank is the index.
Float32List _grid({double step = 30}) {
  final p = Float32List(600);
  for (var i = 0; i < 300; i++) {
    p[2 * i] = (i % 20) * step;
    p[2 * i + 1] = (i ~/ 20) * step;
  }
  return p;
}

const _view = Size(1600, 1200);

GraphScene _scene(GraphCanvasData data, Float32List p, double scale) =>
    GraphScene(data: data, positions: p)
      ..autoFit = false
      ..scale = scale
      ..dx = 40
      ..dy = 40
      ..postFrame = (_) {};

TestRecordingCanvas _paint(GraphScene scene, [Size size = _view]) {
  final canvas = TestRecordingCanvas();
  GraphCanvasPainter(scene).paint(canvas, size);
  return canvas;
}

/// Whether the last paint drew [node]'s label right under it.
bool _labelledUnder(GraphScene scene, int node) {
  final r = scene.screenRadius(scene.data.radiusOf(node));
  return scene.labelAt(scene.toScreen(node) + Offset(0, r + 6)) == node;
}

void main() {
  for (final row in _rows) {
    group('row ${row.number}, ${row.name}:', () {
      test(row.ignoresFade ? 'ignores the fade' : 'fades with the zoom', () {
        final scene = _scene(_data(300), _grid(), 0.2);
        row.make(scene, 7);
        _paint(scene);
        expect(_labelledUnder(scene, 7), row.ignoresFade);
        scene.dispose();
      });

      test('counts in the cap of ${GraphScene.maxLabels}', () {
        // Spaced out: every candidate's label fits.
        final scene = _scene(_data(300), _grid(), 2);
        row.others?.call(scene);
        row.make(scene, 250);
        _paint(scene);
        for (var k = 0; k < 20 && scene.lastLabelLayouts > 0; k++) {
          _paint(scene);
        }
        expect(scene.lastLabelCount, GraphScene.maxLabels);
        // Past the cap by rank: only a focus kind brings it in.
        expect(_labelledUnder(scene, 250), row.focus);
        scene.dispose();
      });

      test(
        row.exemptFromBudget
            ? 'is laid out past the text-layout budget'
            : 'spends the text-layout budget',
        () {
          final budget = GraphScene.labelLayoutBudget;
          addTearDown(() => GraphScene.labelLayoutBudget = budget);
          GraphScene.labelLayoutBudget = 1;
          final scene = _scene(_data(300), _grid(), 2);
          row.others?.call(scene);
          // Rank 5: node 0 takes the one layout of a regular label first.
          row.make(scene, 5);
          _paint(scene);
          expect(scene.lastLabelLayouts, 1);
          expect(_labelledUnder(scene, 5), row.exemptFromBudget);
          scene.dispose();
        },
      );

      test(
        row.winsCollisions
            ? 'takes the spot under its node over other labels'
            : 'gives way where labels collide',
        () {
          // Eight nodes 2 px apart on screen around (300, 300), each with a
          // label ~100 px wide: under every node the spot overlaps node 0's.
          final p = Float32List(16);
          for (var i = 0; i < 8; i++) {
            p[2 * i] = i.toDouble();
          }
          final scene =
              GraphScene(
                  data: _data(8, prefix: 'label_number_'),
                  positions: p,
                )
                ..autoFit = false
                ..scale = 2
                ..dx = 300
                ..dy = 300
                ..postFrame = (_) {};
          row.others?.call(scene);
          row.make(scene, 7);
          _paint(scene);
          expect(_labelledUnder(scene, 7), row.winsCollisions);
          scene.dispose();
        },
      );
    });
  }

  test('a dimmed node is never labelled, except rows 1 and 2', () {
    final scene = _scene(_data(300), _grid(), 2)
      ..selected = 7
      ..hovered = 8;
    _match(scene, 5);
    // Fissata ma fuori dalla ricerca: attenuata, senza etichetta.
    _pin(scene, 9);
    _paint(scene);
    final labelled = {for (final (node, _) in scene.debugPlacedLabels) node};
    expect(labelled, {5, 7, 8});
    scene.dispose();
  });

  test('with the hover lit, pinned labels show only inside its '
      'neighbourhood, after the neighbours', () {
    final scene = _scene(_data(300), _grid(), 2);
    scene.setGraph(
      _linked(scene.data, [for (var i = 1; i <= 60; i++) i]),
      scene.positions,
    );
    _pin(scene, 45);
    _pin(scene, 100);
    scene
      ..hovered = 0
      ..setHoverFocus(0)
      ..hoverDim = 1;
    _paint(scene);
    for (var k = 0; k < 20 && scene.lastLabelLayouts > 0; k++) {
      _paint(scene);
    }
    final labelled = {for (final (node, _) in scene.debugPlacedLabels) node};
    // 0 a fuoco, i vicini 1..30 (riga 3), poi 45, vicino oltre il tetto
    // dei 30 ma fissato (riga 5); 100 è fuori dal vicinato.
    expect(labelled, {0, for (var i = 1; i <= 30; i++) i, 45});
    expect(scene.debugLabelCandidates.last, 45);
    scene.dispose();
  });

  test('with the hover lit, a node outside its neighbourhood is never '
      'labelled, except rows 1 and 2; at most 30 neighbours are', () {
    final scene = _scene(_data(300), _grid(), 2)..selected = 250;
    scene.setGraph(
      _linked(scene.data, [for (var i = 1; i <= 60; i++) i]),
      scene.positions,
    );
    final all = Uint8List(300)..fillRange(0, 300, 1);
    scene
      ..highlighted = all
      ..hovered = 0
      ..setHoverFocus(0)
      ..hoverDim = 1;
    _paint(scene);
    for (var k = 0; k < 20 && scene.lastLabelLayouts > 0; k++) {
      _paint(scene);
    }
    final labelled = {for (final (node, _) in scene.debugPlacedLabels) node};
    // 0 e 250 a fuoco; i vicini 1..30 (riga 3); i vicini 31..60, che
    // corrispondono alla ricerca, per la riga 4; niente fuori.
    expect(labelled, {0, 250, for (var i = 1; i <= 60; i++) i});
    expect(
      scene.debugLabelCandidates.sublist(2, 2 + GraphScene.maxNeighbourLabels),
      [for (var i = 1; i <= 30; i++) i],
    );
    scene.dispose();
  });

  test('row 2 wins after row 1: both drawn, the hovered one on top', () {
    final p = Float32List(16);
    for (var i = 0; i < 8; i++) {
      p[2 * i] = i.toDouble();
    }
    final scene = GraphScene(data: _data(8), positions: p)
      ..autoFit = false
      ..scale = 2
      ..dx = 300
      ..dy = 300
      ..postFrame = (_) {}
      ..selected = 6
      ..hovered = 7;
    _paint(scene);
    final placed = scene.debugPlacedLabels;
    // Le prime due disegnate sono la selezionata e poi quella sotto il mouse,
    // ciascuna sotto il suo nodo, anche se si coprono.
    expect([placed[0].$1, placed[1].$1], [6, 7]);
    expect(placed[0].$2.center.dx, closeTo(300 + 2 * 6, 0.01));
    expect(placed[1].$2.center.dx, closeTo(300 + 2 * 7, 0.01));
    expect(placed[0].$2.overlaps(placed[1].$2), isTrue);
    expect(scene.labelAt(placed[1].$2.center), 7, reason: 'on top');
    scene.dispose();
  });
}
