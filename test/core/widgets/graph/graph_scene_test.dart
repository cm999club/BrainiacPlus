import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:brainiac_plus/core/graph/force_layout.dart';
import 'package:brainiac_plus/core/graph/graph_topology.dart';
import 'package:brainiac_plus/core/graph/graph_view_settings.dart';
import 'package:brainiac_plus/core/theme/graph_node_style.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_canvas_data.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_scene.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

/// A recording canvas that also keeps what each drawRawPoints call got.
class _Canvas extends TestRecordingCanvas {
  final lines = <Float32List>[];
  final points = <Float32List>[];

  /// The colour each batch of [lines] was drawn with.
  final lineColors = <Color>[];

  /// The stroke width each batch of [lines] was drawn with.
  final lineWidths = <double>[];

  /// The colour and stroke width of each batch of [points].
  final pointPaints = <(Color, double)>[];

  @override
  void drawRawPoints(PointMode pointMode, Float32List points, Paint paint) {
    if (pointMode == PointMode.lines) {
      lines.add(points);
      lineColors.add(paint.color);
      lineWidths.add(paint.strokeWidth);
    } else {
      this.points.add(points);
      pointPaints.add((paint.color, paint.strokeWidth));
    }
  }

  int count(Symbol method) =>
      invocations.where((i) => i.invocation.memberName == method).length;

  int get floatsInLines => lines.fold(0, (sum, l) => sum + l.length);
  int get floatsInPoints => points.fold(0, (sum, l) => sum + l.length);
}

const _size = Size(800, 600);

GraphCanvasData _data(
  int n, {
  List<int>? styles,
  List<(int, int)> edges = const [],
}) => GraphCanvasData(
  labels: [for (var i = 0; i < n; i++) 'n$i'],
  styles: Uint8List.fromList(styles ?? List.filled(n, NodeType.file.index)),
  palette: GraphNodeStyle.palette,
  edgeSources: Int32List.fromList([for (final e in edges) e.$1]),
  edgeTargets: Int32List.fromList([for (final e in edges) e.$2]),
);

/// [n] nodes on a grid of [cols] columns, [step] world units apart.
Float32List _grid(int n, {int cols = 50, double step = 10}) {
  final p = Float32List(2 * n);
  for (var i = 0; i < n; i++) {
    p[2 * i] = (i % cols) * step;
    p[2 * i + 1] = (i ~/ cols) * step;
  }
  return p;
}

GraphScene _scene(
  GraphCanvasData data,
  Float32List positions, {
  double scale = 1,
  Offset offset = Offset.zero,
}) => GraphScene(data: data, positions: positions)
  ..autoFit = false
  ..scale = scale
  ..dx = offset.dx
  ..dy = offset.dy;

_Canvas _paint(GraphScene scene, [Size size = _size]) {
  final canvas = _Canvas();
  GraphCanvasPainter(scene).paint(canvas, size);
  return canvas;
}

/// Paints until no label waits for its text layout (see
/// [GraphScene.labelLayoutBudget]); returns the last paint.
_Canvas _paintSettled(GraphScene scene, [Size size = _size]) {
  for (var k = 0; k < 40; k++) {
    final canvas = _paint(scene, size);
    if (scene.lastLabelLayouts == 0) return canvas;
  }
  throw StateError('labels never settled');
}

Set<String> _semanticLabels(GraphScene scene, [Size size = _size]) => {
  for (final s in scene.semantics(size)) s.properties.label!,
};

List<(int, int)> _randomEdges(int n, int m, int seed) {
  final rnd = math.Random(seed);
  return [for (var e = 0; e < m; e++) (rnd.nextInt(n), rnd.nextInt(n))];
}

void main() {
  // Le etichette in attesa chiedono un ridisegno allo scheduler.
  TestWidgetsFlutterBinding.ensureInitialized();

  test('5,000 edges go out in a handful of drawRawPoints, never drawLine', () {
    // 1000 nodes, all on screen: 40 × 25 at 18 units, offset 20.
    final data = _data(1000, edges: _randomEdges(1000, 5000, 1));
    final scene = _scene(
      data,
      _grid(1000, cols: 40, step: 18),
      offset: const Offset(20, 20),
    );
    final canvas = _paint(scene);

    expect(canvas.count(#drawLine), 0);
    expect(canvas.lines.length, lessThanOrEqualTo(3));
    expect(canvas.floatsInLines, 4 * 5000, reason: 'every edge is on screen');
    scene.dispose();
  });

  test('nodes are batched by colour and size, not drawn one by one', () {
    const n = 3000;
    final styles = [for (var i = 0; i < n; i++) i % 6];
    final data = _data(n, styles: styles, edges: _randomEdges(n, 6000, 2));
    final scene = _scene(
      data,
      _grid(n, cols: 60, step: 11),
      offset: const Offset(10, 10),
    );
    final canvas = _paint(scene);

    // Glow, core and (when big enough) the dark inner disc, per bucket.
    final buckets = 6 * GraphCanvasData.sizeClassRadii.length;
    expect(canvas.points.length, lessThanOrEqualTo(3 * buckets));
    expect(canvas.floatsInPoints, greaterThanOrEqualTo(2 * n));
    expect(canvas.count(#drawCircle), 0, reason: 'nothing selected');
    expect(canvas.count(#drawPath), 0);
    scene.dispose();
  });

  group('labels', () {
    // 2000 nodes, 10 hubs linked to 60 nodes each, all on screen at zoom 2.
    GraphScene hubScene({double scale = 2}) {
      const n = 2000;
      final edges = [
        for (var h = 0; h < 10; h++)
          for (var k = 0; k < 60; k++) (h, 10 + h * 60 + k),
      ];
      return _scene(
        _data(n, edges: edges),
        _grid(n, cols: 50, step: 7),
        scale: scale,
        offset: const Offset(40, 20),
      );
    }

    test('at most 200 per frame at high zoom, hubs first', () {
      final scene = hubScene();
      final canvas = _paint(scene);

      // 200 candidates, hubs first (what a screen reader is told about)…
      final labelled = _semanticLabels(scene);
      expect(labelled, hasLength(GraphScene.maxLabels));
      expect(labelled, containsAll([for (var h = 0; h < 10; h++) 'n$h']));
      // …of which those that fit without overlapping are drawn.
      expect(scene.lastLabelCount, greaterThan(0));
      expect(scene.lastLabelCount, lessThanOrEqualTo(GraphScene.maxLabels));
      expect(scene.lastIconCount, lessThanOrEqualTo(GraphScene.maxIcons));
      expect(
        canvas.count(#drawParagraph),
        scene.lastLabelCount + scene.lastIconCount,
      );
      scene.dispose();
    });

    test('never overlap: a label that would cover another is skipped', () {
      final scene = hubScene(scale: 3);
      final canvas = _paint(scene);

      // Glyphs are painted first, labels last.
      final labels = canvas.invocations
          .where((i) => i.invocation.memberName == #drawParagraph)
          .toList()
          .reversed
          .take(scene.lastLabelCount)
          .map((i) {
            final paragraph = i.invocation.positionalArguments[0] as Paragraph;
            final at = i.invocation.positionalArguments[1] as Offset;
            return at & Size(paragraph.longestLine, paragraph.height);
          })
          .toList();
      expect(labels, hasLength(scene.lastLabelCount));
      for (var a = 0; a < labels.length; a++) {
        for (var b = a + 1; b < labels.length; b++) {
          expect(
            labels[a].overlaps(labels[b]),
            isFalse,
            reason: '${labels[a]} vs ${labels[b]}',
          );
        }
      }
      scene.dispose();
    });

    test('the selected node keeps the spot under it where labels crowd', () {
      // Eight nodes 2 px apart on screen: around them there is room for a
      // few labels only (under, above, right, left), so some give way.
      final p = Float32List(16);
      for (var i = 0; i < 8; i++) {
        p[2 * i] = i.toDouble();
      }
      final scene = _scene(
        _data(8),
        p,
        scale: 2,
        offset: const Offset(300, 300),
      );
      List<Rect> drawn(_Canvas canvas) => [
        for (final i
            in canvas.invocations
                .where((i) => i.invocation.memberName == #drawParagraph)
                .toList()
                .reversed
                .take(scene.lastLabelCount))
          (i.invocation.positionalArguments[1] as Offset) &
              Size(
                (i.invocation.positionalArguments[0] as Paragraph).longestLine,
                (i.invocation.positionalArguments[0] as Paragraph).height,
              ),
      ];
      // Sotto il nodo: centrata su di lui, 3 px sotto il disco (raggio 8).
      bool under(List<Rect> labels, double x) => labels.any(
        (r) => (r.center.dx - x).abs() < 0.01 && (r.top - 311).abs() < 0.01,
      );

      var canvas = _paint(scene);
      expect(scene.lastLabelCount, inInclusiveRange(2, 7));
      expect(_semanticLabels(scene), hasLength(8), reason: 'all announced');
      expect(under(drawn(canvas), 300), isTrue, reason: 'ties go to node 0');

      scene.selected = 7;
      canvas = _paint(scene);
      expect(under(drawn(canvas), 314), isTrue, reason: 'the selection wins');
      expect(under(drawn(canvas), 300), isFalse);
      scene.dispose();
    });

    test('none drawn when zoomed far out; a screen reader still reaches '
        'the hubs', () {
      final scene = hubScene(scale: 0.2);
      final canvas = _paint(scene);

      expect(scene.lastLabelCount, 0);
      expect(canvas.count(#drawParagraph), 0, reason: 'no labels, no icons');
      final announced = [
        for (final s in scene.semantics(_size)) s.properties.label,
      ];
      expect(announced, hasLength(GraphScene.maxLabels));
      expect(announced.take(10), [for (var h = 0; h < 10; h++) 'n$h']);
      scene.dispose();
    });

    test('they fade in with zoom', () {
      expect(GraphScene.labelOpacity(0.1), 0);
      expect(GraphScene.labelOpacity(GraphScene.labelFadeStart), 0);
      final mid = GraphScene.labelOpacity(
        (GraphScene.labelFadeStart + GraphScene.labelFadeEnd) / 2,
      );
      expect(mid, greaterThan(0));
      expect(mid, lessThan(1));
      expect(GraphScene.labelOpacity(GraphScene.labelFadeEnd), 1);
      expect(GraphScene.labelOpacity(5), 1);
    });

    test('nodes outside the viewport are neither drawn nor labelled', () {
      // 100 nodes on screen, 200 far to the right.
      final p = Float32List(2 * 300);
      for (var i = 0; i < 300; i++) {
        p[2 * i] = i < 100 ? (i % 10) * 40.0 : 10000.0 + i;
        p[2 * i + 1] = (i % 100 ~/ 10) * 40.0;
      }
      final scene = _scene(
        _data(300),
        p,
        scale: 1.5,
        offset: const Offset(20, 20),
      );
      final canvas = _paintSettled(scene);

      expect(scene.lastLabelCount, 100);
      expect(_semanticLabels(scene), {for (var i = 0; i < 100; i++) 'n$i'});
      // Core discs: 2 floats per on-screen node (glow/inner reuse them).
      expect(canvas.floatsInPoints % 200, 0);
      expect(canvas.floatsInPoints, lessThanOrEqualTo(3 * 200));
      scene.dispose();
    });

    test('the selected and the hovered node are labelled even zoomed out', () {
      final scene = hubScene(scale: 0.2)..selected = 3;
      var canvas = _paint(scene);
      expect(scene.lastLabelCount, 1);
      expect(scene.semantics(_size).first.properties.label, 'n3');
      expect(canvas.count(#drawCircle), greaterThanOrEqualTo(1));

      scene
        ..selected = -1
        ..hovered = 7;
      canvas = _paint(scene);
      expect(scene.lastLabelCount, 1);
      expect(scene.semantics(_size).first.properties.label, 'n7');
      scene.dispose();
    });

    test('the hovered node shows its whole label, the others one line', () {
      const long =
          'Aggiungi il pulsante Centra alla mappa del codice quando la '
          'vista si sposta';
      final scene = _scene(
        GraphCanvasData(
          labels: const [long, long],
          styles: Uint8List.fromList([
            NodeType.task.index,
            NodeType.task.index,
          ]),
          palette: GraphNodeStyle.palette,
          edgeSources: Int32List(0),
          edgeTargets: Int32List(0),
        ),
        Float32List.fromList([0, 0, 0, 120]),
        scale: 2,
        offset: const Offset(400, 40),
      )..hovered = 0;
      final canvas = _paint(scene);
      expect(scene.lastLabelCount, 2);
      // Labels go last, the focus label first among them.
      final labels = canvas.invocations
          .where((i) => i.invocation.memberName == #drawParagraph)
          .toList()
          .reversed
          .take(2)
          .map((i) => i.invocation.positionalArguments[0] as Paragraph)
          .toList()
          .reversed
          .toList();
      final hovered = labels.first;
      final other = labels.last;
      expect(hovered.didExceedMaxLines, isFalse, reason: 'nothing cut');
      expect(hovered.computeLineMetrics().length, greaterThan(1));
      expect(other.didExceedMaxLines, isTrue, reason: 'one line, ellipsis');
      scene.dispose();
    });

    test('labels are hidden or readable, never faint', () {
      for (var z = 0.0; z <= 2.0; z += 0.01) {
        final a = GraphScene.labelAlphaAt(z);
        expect(a == 0 || a >= 0.55, isTrue, reason: 'zoom $z: alpha $a');
      }
      expect(GraphScene.labelAlphaAt(GraphScene.labelFadeStart), 0);
      expect(
        GraphScene.labelAlphaAt(GraphScene.labelFadeEnd),
        GraphScene.labelAlpha,
      );
    });

    test('the label cache evicts past its capacity while panning', () {
      // 2000 nodes 40 px apart at zoom 1: every 800×600 view holds ~300 of
      // them and labels 200, a different 200 in each view. Six views ask
      // for 1200 painters, more than the cache holds.
      final scene = _scene(_data(2000), _grid(2000, cols: 50, step: 40));
      var peak = 0;
      for (final dy in [0.0, -600.0, -1200.0]) {
        for (final dx in [0.0, -800.0]) {
          scene
            ..dx = dx
            ..dy = dy;
          _paintSettled(scene);
          peak = math.max(peak, scene.debugLabelCacheSize);
        }
      }
      expect(peak, GraphScene.labelCacheCapacity, reason: 'it filled up');
      expect(scene.debugLabelCacheSize, GraphScene.labelCacheCapacity);

      // Back to the first view: its labels were evicted, they are made
      // again, and the cache stays at capacity.
      scene
        ..dx = 0
        ..dy = 0;
      _paintSettled(scene);
      expect(scene.debugLabelCacheSize, GraphScene.labelCacheCapacity);
      scene.dispose();
      expect(scene.debugLabelCacheSize, 0);
    });
  });

  group('text layouts per paint', () {
    // 300 nodes 30 world units apart, all in an 800×600 view between zoom
    // 0.55 and 0.9: 200 label candidates, hubs first.
    GraphScene crowd({double scale = 0.6}) =>
        _scene(_data(300), _grid(300, cols: 20, step: 30), scale: scale)
          ..postFrame = (_) {};

    /// Paints until no label is waiting for its text layout.
    void warm(GraphScene scene) {
      for (var k = 0; k < 40; k++) {
        _paint(scene);
        if (scene.lastLabelLayouts == 0) return;
      }
      fail('labels never settled');
    }

    // Uno scalino della dissolvenza fra 0.6 e 0.7.
    test('the zoom steps used here sit on two fade steps', () {
      expect(GraphScene.labelAlphaAt(0.6), isNot(GraphScene.labelAlphaAt(0.7)));
      expect(GraphScene.labelAlphaAt(0.6), greaterThan(0));
    });

    test('a fade step lays out at most the budget in one paint', () {
      final scene = crowd();
      warm(scene);
      scene.scale = 0.7;
      _paint(scene);
      expect(scene.lastLabelLayouts, greaterThan(0));
      expect(
        scene.lastLabelLayouts,
        lessThanOrEqualTo(GraphScene.labelLayoutBudget),
      );
      scene.dispose();
    });

    /// Labels drawn at [scale] with no cap on text layouts.
    int uncappedAt(double scale) {
      final budget = GraphScene.labelLayoutBudget;
      GraphScene.labelLayoutBudget = 0;
      final free = crowd(scale: scale);
      _paint(free);
      GraphScene.labelLayoutBudget = budget;
      expect(free.lastLabelLayouts, GraphScene.maxLabels, reason: 'no cap');
      final count = free.lastLabelCount;
      free.dispose();
      return count;
    }

    test('the first paint after a step draws every label, from the cached '
        'variants', () {
      final uncapped = uncappedAt(0.7);
      final scene = crowd();
      warm(scene);
      expect(scene.lastLabelCount, greaterThan(GraphScene.labelLayoutBudget));
      scene.scale = 0.7;
      _paint(scene);
      expect(scene.lastLabelLayouts, greaterThan(0), reason: 'a new step');
      expect(scene.lastLabelCount, uncapped, reason: 'none dropped');
      scene.dispose();
    });

    test('from cold, within ceil(200 / budget) paints the labels are back to '
        'the uncapped count', () {
      final uncapped = uncappedAt(0.7);
      final scene = crowd(scale: 0.7);
      _paint(scene);
      expect(scene.lastLabelCount, lessThan(uncapped), reason: 'some wait');
      final paints = (GraphScene.maxLabels / GraphScene.labelLayoutBudget)
          .ceil();
      for (var k = 1; k < paints; k++) {
        _paint(scene);
      }
      expect(scene.lastLabelCount, uncapped);
      _paint(scene);
      expect(scene.lastLabelLayouts, 0, reason: 'every label is cached');
      scene.dispose();
    });

    test('a cold view comes in over a few paints, never more than the '
        'budget at once', () {
      final scene = crowd(scale: 0.9);
      for (var k = 0; k < 20; k++) {
        _paint(scene);
        expect(
          scene.lastLabelLayouts,
          lessThanOrEqualTo(GraphScene.labelLayoutBudget),
        );
      }
      expect(scene.lastLabelCount, greaterThan(GraphScene.labelLayoutBudget));
      scene.dispose();
    });

    test('the selected and the hovered label are laid out past the budget', () {
      final budget = GraphScene.labelLayoutBudget;
      addTearDown(() => GraphScene.labelLayoutBudget = budget);
      GraphScene.labelLayoutBudget = 1;
      final scene = crowd(scale: 0.9)
        ..selected = 250
        ..hovered = 260;
      _paint(scene);
      expect(scene.lastLabelLayouts, 1, reason: 'the regular ones');
      Offset under(int node) =>
          scene.toScreen(node) +
          Offset(0, scene.screenRadius(scene.data.radiusOf(node)) + 6);
      expect(scene.labelAt(under(250)), 250);
      expect(scene.labelAt(under(260)), 260);
      scene.dispose();
    });

    test('labels waiting for a layout ask for one repaint, not one per '
        'paint', () {
      final requests = <VoidCallback>[];
      final scene = crowd(scale: 0.9)..postFrame = requests.add;
      var repaints = 0;
      scene.addListener(() => repaints++);
      _paint(scene);
      _paint(scene);
      expect(requests, hasLength(1));

      requests.single();
      expect(repaints, 1);
      _paint(scene);
      expect(requests, hasLength(2), reason: 'still waiting: one more');

      warm(scene);
      final settled = requests.length;
      requests.last();
      _paint(scene);
      expect(requests, hasLength(settled), reason: 'nothing left to lay out');
      scene.dispose();
    });

    test('the cache stays within its capacity across steps and pans', () {
      final scene = _scene(_data(2000), _grid(2000, cols: 50, step: 30))
        ..postFrame = (_) {};
      for (final dx in [0.0, -700.0, -1400.0]) {
        for (var s = 0.55; s <= 0.95; s += 0.05) {
          scene
            ..scale = s
            ..dx = dx;
          for (var k = 0; k < 10; k++) {
            _paint(scene);
          }
          expect(
            scene.debugLabelCacheSize,
            lessThanOrEqualTo(GraphScene.labelCacheCapacity),
          );
        }
      }
      scene.dispose();
    });
  });

  group('a search', () {
    // Una stella: il centro 0 (grado 5, classe 2) e cinque foglie (classe 0),
    // più un nodo 6 isolato, tutti in vista a scala 2.
    GraphScene searched(List<int> matches, {double scale = 2}) {
      final p = Float32List(14);
      for (var k = 1; k <= 5; k++) {
        p[2 * k] = 60 * math.cos(k * 2 * math.pi / 5);
        p[2 * k + 1] = 60 * math.sin(k * 2 * math.pi / 5);
      }
      p[12] = 120;
      p[13] = 120;
      final mask = Uint8List(7);
      for (final m in matches) {
        mask[m] = 1;
      }
      return _scene(
          _data(7, edges: [for (var k = 1; k <= 5; k++) (0, k)]),
          p,
          scale: scale,
          offset: const Offset(400, 300),
        )
        ..highlighted = mask
        ..postFrame = (_) {};
    }

    const dimmed = Color(0x40C4C1E6); // GraphNodeStyle.neutral ad alpha 0,25

    test('the rest is one dimmed batch per size class: no glow, no glyph, '
        'no inner disc, no label', () {
      final scene = searched([1]);
      final canvas = _paintSettled(scene);

      // Le non corrispondenze: 0 (classe 2), 2..5 e 6 (classe 0).
      final dim = [
        for (final (color, width) in canvas.pointPaints)
          if (color.toARGB32() == dimmed.toARGB32()) width,
      ];
      expect(dim, hasLength(2), reason: 'one batch per size class');
      expect(dim.toSet(), {
        2 * scene.screenRadius(GraphCanvasData.sizeClassRadii[0]),
        2 * scene.screenRadius(GraphCanvasData.sizeClassRadii[2]),
      });
      // Il resto passa solo dalla corrispondenza: alone, nucleo, disco.
      expect(canvas.pointPaints, hasLength(dim.length + 3));
      expect(scene.lastIconCount, 1, reason: 'only the match has a glyph');
      expect(scene.debugPlacedLabels.map((l) => l.$1), [1]);
      scene.dispose();
    });

    test('matches are labelled even at 0.3, far below the fade', () {
      final scene = searched([0, 6], scale: 0.3);
      expect(GraphScene.labelOpacity(0.3), 0);
      _paintSettled(scene);
      expect(scene.debugPlacedLabels.map((l) => l.$1).toSet(), {0, 6});
      // E a piena opacità: la ricerca è quello che l'utente ha chiesto.
      scene.dispose();
    });

    test('edges that touch no match are dimmed, the others drawn as usual', () {
      final scene = searched([1]);
      final canvas = _paint(scene);
      expect(canvas.lines, hasLength(2));
      expect(canvas.floatsInLines, 4 * 5);
      // 0–1 tocca la corrispondenza; 0–2…0–5 no.
      final byLength = {
        for (var k = 0; k < canvas.lines.length; k++)
          canvas.lines[k].length: canvas.lineColors[k].a,
      };
      expect(byLength[4 * 4]!, lessThan(byLength[4]!));
      scene.dispose();
    });

    test(
      'a match nothing: every node dimmed, no label; no search: as before',
      () {
        final scene = searched(const []);
        _paintSettled(scene);
        expect(scene.lastLabelCount, 0);
        expect(scene.lastIconCount, 0);
        scene.highlighted = null;
        _paintSettled(scene);
        expect(scene.lastLabelCount, 7);
        expect(scene.lastIconCount, greaterThan(1));
        scene.dispose();
      },
    );

    test('screen readers hear whether each node matches, matches first', () {
      final scene = searched([5]);
      final nodes = scene.semantics(_size);
      expect(nodes, hasLength(7), reason: 'dimmed nodes stay in the tree');
      expect(nodes.first.properties.label, 'n5');
      expect(nodes.first.properties.value, 'corrisponde alla ricerca');
      for (final n in nodes.skip(1)) {
        expect(n.properties.value, 'non corrisponde alla ricerca');
      }
      scene.highlighted = null;
      expect(scene.semantics(_size).map((n) => n.properties.value).toSet(), {
        null,
      });
      scene.dispose();
    });
  });

  test('semantics read the speaking label when the data has one', () {
    final data = GraphCanvasData(
      labels: const ['build app', 'main.dart'],
      semanticLabels: const ['run fallita, “build app”', 'file, “main.dart”'],
      styles: Uint8List.fromList([NodeType.task.index, NodeType.file.index]),
      palette: GraphNodeStyle.palette,
      edgeSources: Int32List.fromList([0]),
      edgeTargets: Int32List.fromList([1]),
    );
    final scene = _scene(
      data,
      Float32List.fromList([0, 0, 80, 0]),
      scale: 2,
      offset: const Offset(200, 200),
    );
    expect(_semanticLabels(scene), {
      'run fallita, “build app”',
      'file, “main.dart”',
    });
    _paintSettled(scene);
    expect(scene.lastLabelCount, 2, reason: 'the map still shows the names');
    scene.dispose();
  });

  test('hidden nodes are skipped, and so is every edge touching one', () {
    final data = _data(4, edges: [(0, 1), (1, 2), (2, 3), (3, 0)]);
    final p = Float32List.fromList([0, 0, 100, 0, 100, 100, 0, 100]);
    final scene = _scene(data, p, scale: 2, offset: const Offset(50, 50))
      ..hidden = Uint8List.fromList([0, 1, 0, 0]);
    final canvas = _paint(scene);

    expect(canvas.floatsInLines, 2 * 4, reason: 'only 2–3 and 3–0');
    expect(_semanticLabels(scene), {'n0', 'n2', 'n3'});
    // Node 1 sits at (250, 50) on screen: no batch carries it.
    for (final batch in canvas.points) {
      for (var k = 0; k < batch.length; k += 2) {
        expect(
          batch[k] == 250 && batch[k + 1] == 50,
          isFalse,
          reason: 'hidden node painted',
        );
      }
    }
    scene.dispose();
  });

  test('a hovered node that is hidden neither dims nor takes the edges', () {
    // Chain 0-1-2, node 2 selected, the mouse on node 0 when a filter hid it.
    final scene =
        _scene(
            _data(3, edges: [(0, 1), (1, 2)]),
            Float32List.fromList([0, 0, 100, 0, 200, 0]),
            offset: const Offset(100, 100),
          )
          ..selected = 2
          ..hovered = 0
          ..hidden = Uint8List.fromList([1, 0, 0]);
    final canvas = _paint(scene);

    // Only 1-2 is left, and it belongs to the selection: highlighted.
    expect(canvas.lines, hasLength(1));
    expect(canvas.lineColors.single.a, greaterThan(0.5));
    expect(scene.lastLabelCount, greaterThan(0));
    scene.dispose();
  });

  test('the selected node\'s edges go in a batch of their own', () {
    // A star around 0 plus a ring among the leaves.
    final edges = [
      for (var k = 1; k <= 8; k++) (0, k),
      for (var k = 1; k < 8; k++) (k, k + 1),
    ];
    final p = Float32List(2 * 9);
    for (var k = 1; k <= 8; k++) {
      p[2 * k] = 100 * math.cos(k * math.pi / 4);
      p[2 * k + 1] = 100 * math.sin(k * math.pi / 4);
    }
    final scene = _scene(
      _data(9, edges: edges),
      p,
      offset: const Offset(400, 300),
    )..selected = 0;
    final canvas = _paint(scene);

    expect(canvas.lines, hasLength(2));
    expect(canvas.floatsInLines, 4 * edges.length);
    expect(canvas.lines.map((l) => l.length).toSet(), {4 * 8, 4 * 7});
    scene.dispose();
  });

  test('reuses its buffers from frame to frame', () {
    final data = _data(200, edges: _randomEdges(200, 400, 3));
    final p = _grid(200, cols: 20, step: 20);
    final scene = _scene(data, p, offset: const Offset(10, 10));
    final first = _paint(scene);
    for (var i = 0; i < p.length; i++) {
      p[i] += 3;
    }
    final second = _paint(scene);

    // Views over the same storage: a ByteBuffer equals another over the
    // same memory.
    expect(first.lines.single.buffer == second.lines.single.buffer, isTrue);
    expect(first.points.first.buffer == second.points.first.buffer, isTrue);
    scene.dispose();
  });

  test('with nodes held back (reduced motion) nothing is painted', () {
    final scene = _scene(
      _data(3, edges: [(0, 1)]),
      _grid(3),
      scale: 2,
      offset: const Offset(100, 100),
    )..nodesVisible = false;
    final canvas = _paint(scene);

    expect(canvas.lines, isEmpty);
    expect(canvas.points, isEmpty);
    expect(canvas.count(#drawParagraph), 0);
    expect(scene.semantics(_size), isEmpty);
    scene.dispose();
  });

  test('semantics carry the label, the selection and a tap action', () {
    final tapped = <int>[];
    final scene = _scene(
      _data(3),
      Float32List.fromList([0, 0, 60, 0, 0, 60]),
      scale: 2,
      offset: const Offset(100, 100),
    )..selected = 2;
    expect(
      scene.semantics(_size).every((s) => s.properties.onTap == null),
      isTrue,
      reason: 'no tap action without a handler',
    );
    scene.onNodeTap = tapped.add;
    final nodes = scene.semantics(_size);

    expect(nodes.map((s) => s.properties.label).toSet(), {'n0', 'n1', 'n2'});
    final n1 = nodes.firstWhere((s) => s.properties.label == 'n1');
    expect(n1.rect.center, const Offset(220, 100));
    expect(n1.properties.button, isTrue);
    n1.properties.onTap!();
    expect(tapped, [1]);
    final n2 = nodes.firstWhere((s) => s.properties.label == 'n2');
    expect(n2.properties.selected, isTrue);
    scene.dispose();
  });

  group('fit to view', () {
    test('frames the whole layout inside the viewport', () {
      final rnd = math.Random(4);
      final p = Float32List(2 * 500);
      for (var i = 0; i < p.length; i++) {
        p[i] = (rnd.nextDouble() - 0.3) * 3000;
      }
      final scene = GraphScene(data: _data(500), positions: p);
      expect(scene.autoFit, isTrue);
      _paint(scene);

      for (var i = 0; i < 500; i++) {
        final s = scene.toScreen(i);
        expect(s.dx, inInclusiveRange(0, _size.width), reason: 'node $i');
        expect(s.dy, inInclusiveRange(0, _size.height), reason: 'node $i');
      }
      expect(scene.scale, lessThan(1));
      scene.dispose();
    });

    test('a lone node sits in the middle, no bigger than the node cap', () {
      final scene = GraphScene(
        data: _data(1),
        positions: Float32List.fromList([12, -7]),
      );
      _paint(scene);
      expect(scene.scale, GraphScene.maxFitScale);
      expect(scene.toScreen(0).dx, 400);
      expect(scene.screenRadius(4), 4 * GraphScene.nodeZoomCap);
      scene.dispose();
    });

    test('spreads a small graph over the view: nodes keep their size, '
        'every label is drawn inside it', () {
      // Una run dell'agente: il task, tre file e un comando.
      final data = GraphCanvasData(
        labels: const [
          'Aggiungi il pulsante Centra alla mappa del codice',
          'graph_canvas.dart',
          'graph_scene.dart',
          'graph_canvas_test.dart',
          'flutter test test/core/widgets/graph',
        ],
        styles: Uint8List.fromList([
          NodeType.task.index,
          NodeType.file.index,
          NodeType.file.index,
          NodeType.file.index,
          NodeType.command.index,
        ]),
        palette: GraphNodeStyle.palette,
        edgeSources: Int32List.fromList([0, 0, 0, 0]),
        edgeTargets: Int32List.fromList([1, 2, 3, 4]),
      );
      final layout = ForceLayout(5, data.edgeSources, data.edgeTargets)
        ..tickFor(maxTicks: 1000);
      final scene = GraphScene(
        data: data,
        positions: Float32List.fromList(layout.positions),
      );
      const view = Size(1280, 600);
      final canvas = _paint(scene, view);

      expect(scene.scale, greaterThan(GraphScene.nodeZoomCap * 2));
      expect(scene.screenRadius(4), 4 * GraphScene.nodeZoomCap);
      expect(scene.lastLabelCount, 5);
      final labels = canvas.invocations
          .where((i) => i.invocation.memberName == #drawParagraph)
          .toList()
          .reversed
          .take(5);
      for (final i in labels) {
        final paragraph = i.invocation.positionalArguments[0] as Paragraph;
        final at = i.invocation.positionalArguments[1] as Offset;
        final box = at & Size(paragraph.longestLine, paragraph.height);
        expect(
          (Offset.zero & view).intersect(box),
          box,
          reason: '$box is cut by the view',
        );
      }
      scene.dispose();
    });
  });

  group('the fit of a small map', () {
    const panel = Size(460, 342);
    const words = [
      'graph',
      'canvas',
      'scene',
      'layout',
      'runner',
      'provider',
      'service',
      'controller',
      'screen',
      'widget',
      'ollama',
      'knowledge',
    ];

    /// 14 file nodes with names of 20–32 characters and random links, laid
    /// out by the real force layout; [seed] picks names and links.
    (GraphCanvasData, Float32List) mapOf(int seed) {
      final rnd = math.Random(seed);
      final labels = <String>[];
      for (var i = 0; i < 14; i++) {
        final length = 20 + rnd.nextInt(13);
        final b = StringBuffer();
        while (b.length < length - 5) {
          if (b.isNotEmpty) b.write('_');
          b.write(words[rnd.nextInt(words.length)]);
        }
        final name = b.toString();
        labels.add(
          '${name.substring(0, math.min(name.length, length - 5))}.dart',
        );
      }
      final edges = <(int, int)>[
        for (var i = 1; i < 14; i++) (rnd.nextInt(i), i),
        for (var e = 0; e < 4; e++) (rnd.nextInt(14), rnd.nextInt(14)),
      ];
      final data = _data(14, edges: edges);
      final named = GraphCanvasData(
        labels: labels,
        styles: data.styles,
        palette: data.palette,
        edgeSources: data.edgeSources,
        edgeTargets: data.edgeTargets,
      );
      final layout = ForceLayout(14, data.edgeSources, data.edgeTargets)
        ..tickFor(maxTicks: 1000);
      return (named, Float32List.fromList(layout.positions));
    }

    test('places as many labels as the best scale it tried, on 50 maps', () {
      for (var seed = 0; seed < 50; seed++) {
        final (data, p) = mapOf(seed);
        for (final label in data.labels) {
          expect(label.length, inInclusiveRange(20, 32));
        }
        final scene = GraphScene(data: data, positions: p)..postFrame = (_) {};
        _paint(scene, panel);
        final tried = scene.debugFitTried;
        expect(tried, isNotEmpty, reason: 'seed $seed');
        final best = tried.map((t) => t.$2).reduce(math.max);
        expect(scene.lastLabelCount, best, reason: 'seed $seed: $tried');
        // Tutte piazzate alla scala più grande che le contiene, o la
        // scansione di 12 scale (più la bisezione).
        expect(
          tried.length == 1 && best == 14 ||
              tried.length > GraphScene.fitScanSteps,
          isTrue,
          reason: 'seed $seed: $tried',
        );
        scene.dispose();
      }
      // Il 14 su 14 si chiede solo alla mappa vera (graph_constellation_test):
      // qui le etichette sono lunghe apposta e non ci stanno sempre tutte.
    });

    test('no label in an inset, and the map centred in what is left', () {
      final (data, p) = mapOf(7);
      const insets = EdgeInsets.only(top: 32, bottom: 40);
      final scene = GraphScene(data: data, positions: p)
        ..postFrame = (_) {}
        ..viewInsets = insets;
      _paint(scene, panel);
      final free = insets.deflateRect(Offset.zero & panel);
      for (final (node, box) in scene.debugPlacedLabels) {
        expect(
          free.intersect(box),
          box,
          reason: 'label of $node at $box leaves $free',
        );
      }
      scene.dispose();
    });

    test('is not computed again while positions, view and insets stay', () {
      final (data, p) = mapOf(3);
      final scene = GraphScene(data: data, positions: p)..postFrame = (_) {};
      _paint(scene, panel);
      _paint(scene, panel);
      _paint(scene, panel);
      expect(scene.fitComputations, 1);

      scene.positions = Float32List.fromList(p);
      _paint(scene, panel);
      expect(scene.fitComputations, 2, reason: 'a layout frame');
      _paint(scene, const Size(500, 342));
      expect(scene.fitComputations, 3, reason: 'a new size');
      scene.viewInsets = const EdgeInsets.only(top: 32);
      _paint(scene, const Size(500, 342));
      expect(scene.fitComputations, 4, reason: 'new insets');
      scene.selected = 2;
      _paint(scene, const Size(500, 342));
      expect(scene.fitComputations, 5, reason: 'a bold label');
      scene.hovered = 3;
      _paint(scene, const Size(500, 342));
      expect(scene.fitComputations, 5, reason: 'hover does not refit');
      scene.dispose();
    });
  });

  group('the hover\'s neighbourhood', () {
    // Il centro 0 e le foglie 1..5 in stella; 7 legato alla foglia 1, 6
    // isolato: né 6 né 7 sono vicini di 0. Tutti in vista a scala 2.
    GraphScene star({Uint8List? highlighted}) {
      final p = Float32List(16);
      for (var k = 1; k <= 5; k++) {
        p[2 * k] = 60 * math.cos(k * 2 * math.pi / 5);
        p[2 * k + 1] = 60 * math.sin(k * 2 * math.pi / 5);
      }
      p[12] = 120;
      p[13] = 120;
      p[14] = -120;
      p[15] = 120;
      return _scene(
          _data(8, edges: [for (var k = 1; k <= 5; k++) (0, k), (1, 7)]),
          p,
          scale: 2,
          offset: const Offset(400, 300),
        )
        ..highlighted = highlighted
        ..postFrame = (_) {};
    }

    const dimmed = Color(0x40C4C1E6); // come la ricerca

    /// The nodes whose core is painted at [x], [y] in a batch of [color].
    bool paintedIn(_Canvas canvas, Color color, Offset at) {
      // Il Paint tiene il colore in float32: si confronta entro mezzo passo.
      bool same(Color a) =>
          (a.a - color.a).abs() < 0.002 &&
          (a.r - color.r).abs() < 0.002 &&
          (a.g - color.g).abs() < 0.002 &&
          (a.b - color.b).abs() < 0.002;
      for (var b = 0; b < canvas.points.length; b++) {
        if (!same(canvas.pointPaints[b].$1)) continue;
        final pts = canvas.points[b];
        for (var k = 0; k < pts.length; k += 2) {
          if ((pts[k] - at.dx).abs() < 0.01 &&
              (pts[k + 1] - at.dy).abs() < 0.01) {
            return true;
          }
        }
      }
      return false;
    }

    test('lit: the hub and its neighbours keep their colours, the rest is '
        'dimmed as by a search', () {
      final scene = star()
        ..hovered = 0
        ..setHoverFocus(0)
        ..hoverDim = 1;
      final canvas = _paintSettled(scene);
      expect(paintedIn(canvas, dimmed, scene.toScreen(6)), isTrue);
      expect(paintedIn(canvas, dimmed, scene.toScreen(7)), isTrue);
      for (var i = 0; i <= 5; i++) {
        expect(paintedIn(canvas, dimmed, scene.toScreen(i)), isFalse);
      }
      expect(scene.debugPlacedLabels.map((l) => l.$1).toSet(), {
        0,
        1,
        2,
        3,
        4,
        5,
      });
      scene.dispose();
    });

    test('while it fades in, the rest goes from its colour toward the dim '
        'one, without glyph or label', () {
      final scene = star()
        ..hovered = 0
        ..setHoverFocus(0)
        ..hoverDim = 0.5;
      final canvas = _paintSettled(scene);
      final fading = Color.lerp(
        GraphNodeStyle.of(NodeType.file).color,
        GraphNodeStyle.neutral.withValues(alpha: GraphScene.dimmedNodeAlpha),
        0.5,
      )!;
      expect(paintedIn(canvas, fading, scene.toScreen(6)), isTrue);
      expect(paintedIn(canvas, dimmed, scene.toScreen(6)), isFalse);
      expect(scene.debugPlacedLabels.map((l) => l.$1), isNot(contains(6)));
      expect(scene.debugPlacedLabels.map((l) => l.$1), isNot(contains(7)));
      scene.dispose();
    });

    test('a search is set aside while it is lit, and comes back', () {
      final mask = Uint8List(8);
      mask[2] = 1;
      mask[6] = 1;
      final scene = star(highlighted: mask)
        ..hovered = 0
        ..setHoverFocus(0)
        ..hoverDim = 1;
      final canvas = _paintSettled(scene);
      // Vince l'hover: 6 corrisponde ma sta fuori, 3 no ma sta dentro.
      expect(paintedIn(canvas, dimmed, scene.toScreen(6)), isTrue);
      expect(paintedIn(canvas, dimmed, scene.toScreen(3)), isFalse);
      expect(scene.debugPlacedLabels.map((l) => l.$1), isNot(contains(6)));

      scene
        ..hovered = -1
        ..setHoverFocus(-1)
        ..hoverDim = 0;
      final after = _paintSettled(scene);
      expect(paintedIn(after, dimmed, scene.toScreen(3)), isTrue);
      expect(scene.debugPlacedLabels.map((l) => l.$1).toSet(), {2, 6});
      scene.dispose();
    });

    test('labels: the hovered node, then at most 30 neighbours by rank, '
        'whatever the zoom, each charged to the layout budget', () {
      // Il centro 0 e 60 foglie; le foglie 41..60 anche legate a 61, così
      // salgono di rango. Lontani fra loro: ogni etichetta ha posto.
      const n = 62;
      final edges = [
        for (var k = 1; k <= 60; k++) (0, k),
        for (var k = 41; k <= 60; k++) (k, 61),
      ];
      final p = Float32List(2 * n);
      for (var i = 0; i < n; i++) {
        p[2 * i] = (i % 8) * 400.0;
        p[2 * i + 1] = (i ~/ 8) * 120.0;
      }
      final scene =
          _scene(
              _data(n, edges: edges),
              p,
              scale: 0.3,
              offset: const Offset(20, 20),
            )
            ..postFrame = (_) {}
            ..hovered = 0
            ..setHoverFocus(0)
            ..hoverDim = 1;
      expect(GraphScene.labelOpacity(0.3), 0, reason: 'below the fade');
      _paint(scene, const Size(1200, 400));
      expect(scene.lastLabelLayouts, GraphScene.maxNeighbourLabels);
      final candidates = scene.debugLabelCandidates;
      expect(candidates.first, 0);
      expect(candidates.skip(1), [
        for (var k = 41; k <= 60; k++) k,
        for (var k = 1; k <= 10; k++) k,
      ]);
      scene.dispose();
    });

    test('a dwell on another node puts the old neighbourhood out: only the '
        'new one is lit', () {
      final scene = star()
        ..hovered = 0
        ..setHoverFocus(0)
        ..hoverDim = 1;
      _paintSettled(scene);
      // 6 è isolato: il suo vicinato è lui solo.
      scene
        ..hovered = 6
        ..setHoverFocus(6);
      final canvas = _paintSettled(scene);
      for (final i in [0, 1, 2, 3, 4, 5, 7]) {
        expect(
          paintedIn(canvas, dimmed, scene.toScreen(i)),
          isTrue,
          reason: '$i',
        );
      }
      expect(paintedIn(canvas, dimmed, scene.toScreen(6)), isFalse);
      scene.dispose();
    });

    test('the node under the mouse keeps its colour while the lit mask is '
        'still the previous node\'s', () {
      // Il mouse è passato su 6, fuori dal vicinato di 0, e la sua sosta non
      // è ancora compiuta: la maschera è quella di 0.
      final scene = star()
        ..setHoverFocus(0)
        ..hoverDim = 1
        ..hovered = 6;
      final canvas = _paintSettled(scene);
      expect(paintedIn(canvas, dimmed, scene.toScreen(6)), isFalse);
      expect(
        paintedIn(
          canvas,
          GraphNodeStyle.of(NodeType.file).color,
          scene.toScreen(6),
        ),
        isTrue,
      );
      expect(paintedIn(canvas, dimmed, scene.toScreen(7)), isTrue);
      scene.dispose();
    });

    test('the mask is worked out only when the dwelt node changes', () {
      final scene = star();
      expect(scene.hoverMaskCount, 0);
      scene.setHoverFocus(0);
      scene.setHoverFocus(0);
      expect(scene.hoverMaskCount, 1);
      scene.setHoverFocus(1);
      expect(scene.hoverMaskCount, 2);
      scene.setHoverFocus(-1);
      expect(scene.hoverMaskCount, 2, reason: 'clearing is not a mask');
      expect(scene.hoverFocus, -1);

      scene
        ..setHoverFocus(0)
        ..hoverDim = 1
        ..setGraph(scene.data, Float32List.fromList(scene.positions));
      expect(scene.hoverFocus, -1, reason: 'a new layout drops it');
      expect(scene.hoverDim, 0);
      scene.dispose();
    });
  });

  group('display', () {
    /// Two nodes 200 world units apart on a row, at zoom 1: an edge 200 px
    /// long, far more than three wings (18 px), between discs of 4 px.
    GraphScene pair(
      int? bits, {
      double gap = 200,
      GraphDisplay display = const GraphDisplay(),
    }) => _scene(
      GraphCanvasData(
        labels: const ['a', 'b'],
        styles: Uint8List(2),
        palette: GraphNodeStyle.palette,
        edgeSources: Int32List.fromList([0]),
        edgeTargets: Int32List.fromList([1]),
        edgeDirected: bits == null ? null : Uint8List.fromList([bits]),
      ),
      Float32List.fromList([0, 0, gap, 0]),
      offset: const Offset(100, 300),
    )..display = display;

    /// Segments drawn by one paint of [scene], which is then disposed.
    int segments(GraphScene scene) {
      final canvas = _paint(scene);
      scene.dispose();
      return canvas.floatsInLines ~/ 4;
    }

    test('arrows: two strokes per head on a directed edge long enough, a head '
        'per direction bit, none without a direction', () {
      expect(segments(pair(null)), 1);
      expect(segments(pair(0)), 1);
      expect(segments(pair(edgeForward)), 3);
      expect(segments(pair(edgeBackward)), 3);
      expect(segments(pair(edgeForward | edgeBackward)), 5);
      expect(
        segments(pair(edgeForward, display: const GraphDisplay(arrows: false))),
        1,
        reason: '«Frecce» off',
      );
      // 20 px fra i centri, 12 fra i bordi: meno di tre ali.
      expect(segments(pair(edgeForward, gap: 20)), 1, reason: 'too short');
    });

    test('an arrowhead sits 1.5 px off the target\'s rim, wings 6 px × '
        'thickness at ±25°, in the edge\'s own batch', () {
      for (final thickness in [1.0, 2.0]) {
        final scene = pair(
          edgeForward,
          display: GraphDisplay(linkThickness: thickness),
        );
        final canvas = _paint(scene);
        expect(canvas.lines, hasLength(1), reason: 'no extra call');
        final l = canvas.lines.single;
        // La linea, poi le due ali, ciascuna dalla punta.
        final tip = 300 - (scene.screenRadius(4) + 1.5);
        final wing = 6 * thickness;
        final back = tip - wing * math.cos(25 * math.pi / 180);
        final side = wing * math.sin(25 * math.pi / 180);
        expect(l.sublist(4), [
          closeTo(tip, 1e-3),
          closeTo(300, 1e-3),
          closeTo(back, 1e-3),
          closeTo(300 - side, 1e-3),
          closeTo(tip, 1e-3),
          closeTo(300, 1e-3),
          closeTo(back, 1e-3),
          closeTo(300 + side, 1e-3),
        ]);
        scene.dispose();
      }
    });

    test('link thickness multiplies the width of every weight class, in at '
        'most four batches, plus the selection\'s', () {
      // Nove nodi in fila, otto archi: due per classe di peso.
      final data = GraphCanvasData(
        labels: [for (var i = 0; i < 9; i++) 'n$i'],
        styles: Uint8List(9),
        palette: GraphNodeStyle.palette,
        edgeSources: Int32List.fromList([for (var k = 0; k < 8; k++) k]),
        edgeTargets: Int32List.fromList([for (var k = 0; k < 8; k++) k + 1]),
        edgeWeightClass: Uint8List.fromList([0, 1, 2, 3, 0, 1, 2, 3]),
      );
      final p = Float32List(18);
      for (var i = 0; i < 9; i++) {
        p[2 * i] = 60.0 * i;
      }
      final scene = _scene(data, p, offset: const Offset(100, 300))
        ..display = const GraphDisplay(linkThickness: 2);
      var canvas = _paint(scene);
      expect(canvas.lines, hasLength(4));
      expect(canvas.floatsInLines, 4 * 8);
      // Larghezze in float32 nel Paint.
      expect(canvas.lineWidths, [
        for (final w in GraphScene.edgeClassWidths) closeTo(2 * w, 1e-6),
      ]);

      scene.selected = 4;
      canvas = _paint(scene);
      expect(canvas.lines, hasLength(5), reason: 'the selection\'s on top');
      expect(canvas.lineWidths.last, closeTo(2 * 1.6, 1e-6));
      expect(canvas.lines.last, hasLength(8), reason: '3–4 and 4–5');
      scene.dispose();

      // Senza classi: un solo lotto, largo quanto lo spessore.
      final plain = _scene(_data(3, edges: [(0, 1), (1, 2)]), _grid(3))
        ..display = const GraphDisplay(linkThickness: 0.5);
      canvas = _paint(plain);
      expect(canvas.lineWidths, [0.5]);
      plain.dispose();
    });

    /// 300 nodes 100 world units apart: they fit at about 0.51 in 1366×768
    /// and 0.36 in 1000×560, both under the old fade (0.5 to 0.85).
    GraphScene wide({GraphDisplay display = const GraphDisplay()}) =>
        GraphScene(data: _data(300), positions: _grid(300, cols: 20, step: 100))
          ..postFrame = (_) {}
          ..display = display;

    test('labels are full at the fit on any screen: the same candidates at '
        '1366×768 and at 1000×560', () {
      final big = wide();
      _paintSettled(big, const Size(1366, 768));
      final small = wide();
      _paintSettled(small, const Size(1000, 560));
      for (final s in [big, small]) {
        expect(s.scale, lessThan(GraphScene.labelFadeEnd));
        expect(s.fitScale, s.scale);
        expect(s.fadeEnd, s.fitScale);
        expect(
          GraphScene.labelAlphaAt(s.scale, fadeEnd: s.fadeEnd),
          GraphScene.labelAlpha,
        );
      }
      expect(small.scale, lessThan(big.scale));
      expect(big.debugLabelCandidates, hasLength(GraphScene.maxLabels));
      expect(small.debugLabelCandidates, big.debugLabelCandidates);
      expect(big.lastLabelCount, greaterThanOrEqualTo(20));
      expect(small.lastLabelCount, greaterThanOrEqualTo(20));

      // Sotto il fit sfumano, e a metà del fit non c'è più nessuna.
      big
        ..autoFit = false
        ..zoomAt(const Offset(683, 384), 0.5);
      _paintSettled(big, const Size(1366, 768));
      expect(big.lastLabelCount, 0);
      expect(big.fitScale, 2 * big.scale, reason: 'the fit is remembered');
      big.dispose();
      small.dispose();
    });

    test('«Soglia del testo» +1: no label at the fit, labels at twice it', () {
      const view = Size(1366, 768);
      final scene = wide(display: const GraphDisplay(textFade: 1));
      _paintSettled(scene, view);
      expect(scene.fadeEnd, closeTo(2 * scene.fitScale, 1e-9));
      expect(scene.debugLabelCandidates, isEmpty);
      expect(scene.lastLabelCount, 0);

      scene
        ..autoFit = false
        ..zoomAt(const Offset(683, 384), 2);
      _paintSettled(scene, view);
      expect(scene.lastLabelCount, greaterThanOrEqualTo(20));
      expect(
        GraphScene.labelAlphaAt(scene.scale, fadeEnd: scene.fadeEnd),
        GraphScene.labelAlpha,
      );
      scene.dispose();
    });

    test('a new graph laid out under a view the user moved takes the fit of '
        'its own positions as the threshold, without moving the view', () {
      const view = Size(1366, 768);
      final scene = wide();
      _paintSettled(scene, view);
      final fit = scene.fitScale;
      scene
        ..autoFit = false
        ..zoomAt(const Offset(683, 384), 1.5);
      final at = (scene.scale, scene.dx, scene.dy);
      // Lo stesso grafo, la metà più vicino: il suo fit è circa doppio.
      final half = _grid(300, cols: 20, step: 50);
      scene.setGraph(scene.data, half);
      _paint(scene, view);
      expect((scene.scale, scene.dx, scene.dy), at, reason: 'view unmoved');
      expect(scene.fitScale, greaterThan(1.8 * fit));
      expect(scene.fitScale, lessThan(2.2 * fit));
      scene.dispose();
    });

    test('«Dimensione dei nodi» 2 doubles every node on screen', () {
      final scene = _scene(_data(1), Float32List(2), scale: 1.5);
      final r = scene.screenRadius(4);
      scene.display = const GraphDisplay(nodeSize: 2);
      expect(scene.screenRadius(4), 2 * r);
      expect(scene.screenRadius(0.1), GraphScene.minNodeRadius);
      scene.dispose();
    });

    for (final (name, n, cols, step) in [
      ('a small map (labels placed in the fit)', 12, 4, 40.0),
      ('a graph spread over the view', 100, 10, 25.0),
    ]) {
      test('the fit makes room for nodes twice as big: $name', () {
        const view = Size(900, 700);
        final scene = GraphScene(
          data: _data(n),
          positions: _grid(n, cols: cols, step: step),
        )..postFrame = (_) {};
        _paint(scene, view);
        final fits = scene.fitComputations;
        scene.display = const GraphDisplay(nodeSize: 2);
        _paint(scene, view);
        expect(scene.fitComputations, fits + 1, reason: 'a new size refits');
        const free = GraphScene.fitPadding - 0.5;
        for (var i = 0; i < n; i++) {
          final c = scene.toScreen(i);
          final r = scene.screenRadius(scene.data.radiusOf(i));
          expect(r, 2 * 4 * GraphScene.nodeZoomCap, reason: 'zoomed past 2');
          final disc = Rect.fromCircle(center: c, radius: r);
          expect(
            (Offset.zero & view).deflate(free).intersect(disc),
            disc,
            reason: 'node $i at $disc',
          );
        }
        scene.dispose();
      });
    }
  });

  test('an empty graph paints nothing and does not throw', () {
    final scene = GraphScene(data: _data(0), positions: Float32List(0));
    final canvas = _paint(scene);
    expect(
      canvas.invocations.where(
        (i) =>
            i.invocation.memberName != #save &&
            i.invocation.memberName != #restore,
      ),
      isEmpty,
    );
    expect(canvas.points, isEmpty);
    expect(scene.semantics(_size), isEmpty);
    scene.dispose();
  });

  group('levels of detail (spec F3 §4.2)', () {
    GraphCanvasData lod(
      int n, {
      Uint8List? sizeClasses,
      Int32List? rank,
      Uint8List? labelPinned,
    }) => GraphCanvasData(
      labels: [for (var i = 0; i < n; i++) 'unit_$i'],
      styles: Uint8List(n),
      palette: GraphNodeStyle.palette,
      edgeSources: Int32List(0),
      edgeTargets: Int32List(0),
      sizeClasses: sizeClasses,
      rank: rank,
      labelPinned: labelPinned,
    );

    test('a pinned label is drawn at scale 0.3, where the others are not', () {
      final scene = _scene(
        lod(100, labelPinned: Uint8List(100)..[42] = 1),
        _grid(100, cols: 10, step: 200),
        scale: 0.3,
        offset: const Offset(20, 20),
      );
      expect(GraphScene.labelOpacity(0.3), 0, reason: 'below the fade');
      _paintSettled(scene, const Size(1600, 1200));
      expect([for (final (node, _) in scene.debugPlacedLabels) node], [42]);
      // Piena, non al primo passo della dissolvenza.
      expect(scene.debugPlacedLabelAlphas, [
        closeTo(GraphScene.labelAlpha, 1e-3),
      ]);
      scene.dispose();
    });

    test('pinned labels come before the others, by rank, at full alpha', () {
      final rank = Int32List.fromList([for (var i = 0; i < 20; i++) 20 - i]);
      final scene = _scene(
        lod(
          20,
          rank: rank,
          labelPinned: Uint8List(20)
            ..[15] = 1
            ..[12] = 1,
        ),
        _grid(20, cols: 5, step: 200),
        scale: 0.6,
        offset: const Offset(20, 20),
      );
      _paintSettled(scene, const Size(1600, 1200));
      expect(scene.debugLabelCandidates.take(3), [12, 15, 0]);
      // Una fissata non prende due posti fra le candidate.
      expect(
        scene.debugLabelCandidates.toSet(),
        hasLength(scene.debugLabelCandidates.length),
      );
      scene.dispose();
    });

    test('a node ranked low but drawn big still gets its glyph', () {
      // Il rango non segue la grandezza: il nodo 3, ultimo per rango, è il
      // solo abbastanza grande per il glifo.
      final scene = _scene(
        lod(
          4,
          sizeClasses: Uint8List.fromList([0, 0, 0, 4]),
          rank: Int32List.fromList([9, 8, 7, 1]),
        ),
        _grid(4, step: 100),
        offset: const Offset(100, 100),
      );
      expect(scene.data.sizeFollowsRank, isFalse);
      _paint(scene);
      expect(scene.lastIconCount, 1);
      scene.dispose();
    });
  });

  group('GraphCanvasData', () {
    test('degree, size class and hub order come from the edges', () {
      final d = _data(4, edges: [(0, 1), (0, 2), (0, 3), (1, 1)]);
      expect(d.degree, [3, 1, 1, 1], reason: 'the self-loop does not count');
      expect(d.byRank.first, 0);
      expect(d.radiusOf(0), greaterThan(d.radiusOf(1)));
    });

    test('neighboursOf lists each neighbour once, parallel and reverse '
        'edges too, in rank order', () {
      final d = _data(3, edges: [(0, 1), (0, 1), (1, 0), (0, 2)]);
      expect(d.neighboursOf(0), [1, 2]);
      expect(d.neighboursOf(1), [0]);
      expect(d.neighboursOf(2), [0]);
    });

    test('rejects edges out of range and mismatched lists', () {
      expect(
        () => GraphCanvasData(
          labels: const ['a'],
          styles: Uint8List(1),
          palette: GraphNodeStyle.palette,
          edgeSources: Int32List.fromList([0]),
          edgeTargets: Int32List.fromList([1]),
        ),
        throwsArgumentError,
      );
      expect(
        () => GraphCanvasData(
          labels: const ['a', 'b'],
          styles: Uint8List(1),
          palette: GraphNodeStyle.palette,
          edgeSources: Int32List(0),
          edgeTargets: Int32List(0),
        ),
        throwsArgumentError,
      );
    });

    test('semanticLabels must match the nodes, and count as content', () {
      GraphCanvasData make(List<String>? semantic) => GraphCanvasData(
        labels: const ['a', 'b'],
        semanticLabels: semantic,
        styles: Uint8List(2),
        palette: GraphNodeStyle.palette,
        edgeSources: Int32List(0),
        edgeTargets: Int32List(0),
      );
      expect(() => make(const ['a']), throwsArgumentError);
      expect(make(const ['x', 'y']).semanticLabelOf(1), 'y');
      expect(make(null).semanticLabelOf(1), 'b');
      expect(make(null).sameContent(make(null)), isTrue);
      expect(make(null).sameContent(make(const ['a', 'b'])), isFalse);
      expect(make(null).sameTopology(make(const ['x', 'y'])), isTrue);
    });

    test('edge direction and weight: one per edge, a class in 0..3; they '
        'count as content, not as topology', () {
      GraphCanvasData make({List<int>? directed, List<int>? weight}) =>
          GraphCanvasData(
            labels: const ['a', 'b'],
            styles: Uint8List(2),
            palette: GraphNodeStyle.palette,
            edgeSources: Int32List.fromList([0]),
            edgeTargets: Int32List.fromList([1]),
            edgeDirected: directed == null
                ? null
                : Uint8List.fromList(directed),
            edgeWeightClass: weight == null ? null : Uint8List.fromList(weight),
          );
      expect(() => make(directed: [1, 1]), throwsArgumentError);
      expect(() => make(weight: const []), throwsArgumentError);
      expect(() => make(weight: [4]), throwsArgumentError);
      final plain = make();
      final arrow = make(directed: [edgeForward]);
      final thick = make(weight: [3]);
      expect(plain.sameTopology(arrow), isTrue);
      expect(plain.sameTopology(thick), isTrue);
      expect(plain.sameContent(arrow), isFalse);
      expect(plain.sameContent(thick), isFalse);
      expect(arrow.sameContent(make(directed: [edgeForward])), isTrue);
    });

    test('sameTopology ignores labels and styles, not edges', () {
      final a = _data(3, edges: [(0, 1)]);
      final b = GraphCanvasData(
        labels: const ['x', 'y', 'z'],
        styles: Uint8List.fromList([1, 1, 1]),
        palette: GraphNodeStyle.palette,
        edgeSources: Int32List.fromList([0]),
        edgeTargets: Int32List.fromList([1]),
      );
      expect(a.sameTopology(b), isTrue);
      expect(a.sameTopology(_data(3, edges: [(0, 2)])), isFalse);
      expect(a.sameTopology(_data(4, edges: [(0, 1)])), isFalse);
    });
  });
}
