import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:brainiac_plus/core/graph/graph_view_settings.dart';
import 'package:brainiac_plus/core/theme/graph_node_style.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_canvas_data.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_scene.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_view_model.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_tone.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:flutter_test/flutter_test.dart';

// F4 spec §3.7, commit 23 (D6): a node an agent's run wrote has a white
// presence ring, apart from its core by a dark gap, and — where it shows
// its glyph — a badge with its tone's glyph. Painted in batches: halos of
// all, then rings, then gaps, then cores; nothing more without marks;
// nothing on a dimmed node; selection and hover move out past the ring.

/// One drawRawPoints(points) batch: its paint, and a copy of its points.
typedef _Batch = ({Color color, double width, Float32List points});

/// Whether [a] and [b] are the same 32-bit colour (a Paint hands back its
/// own instance).
bool _same(Color a, Color b) => a.toARGB32() == b.toARGB32();

/// One drawCircle: centre, radius and its paint as it was then.
typedef _Circle = ({Offset c, double r, Color color, double width});

class _Canvas extends TestRecordingCanvas {
  final batches = <_Batch>[];
  final circles = <_Circle>[];

  @override
  void drawRawPoints(PointMode pointMode, Float32List points, Paint paint) {
    if (pointMode != PointMode.points) return;
    batches.add((
      color: paint.color,
      width: paint.strokeWidth,
      points: Float32List.fromList(points),
    ));
  }

  @override
  void drawCircle(Offset c, double radius, Paint paint) {
    circles.add((
      c: c,
      r: radius,
      color: paint.color,
      width: paint.strokeWidth,
    ));
  }

  int count(Symbol method) =>
      invocations.where((i) => i.invocation.memberName == method).length;

  List<_Batch> get rings => [
    for (final b in batches)
      if (_same(b.color, GraphNodeStyle.runRing)) b,
  ];

  List<_Batch> get gaps => [
    for (final b in batches)
      if (_same(b.color, HudTheme.background) && b.width > 0) b,
  ];
}

const _size = Size(800, 600);

int _mark(RunTone tone) => tone.index + 1;

/// [n] nodes in a row, 40 world units apart, of size class [classes]
/// (cycled), file-green, no edges.
GraphCanvasData _data(
  int n, {
  List<int> classes = const [0, 2],
  Uint8List? marks,
}) => GraphCanvasData(
  labels: [for (var i = 0; i < n; i++) 'n$i'],
  styles: Uint8List(n),
  palette: [GraphNodeStyle.codePalette[1]],
  edgeSources: Int32List(0),
  edgeTargets: Int32List(0),
  sizeClasses: Uint8List.fromList([
    for (var i = 0; i < n; i++) classes[i % classes.length],
  ]),
  marks: marks,
);

Float32List _row(int n) {
  final p = Float32List(2 * n);
  for (var i = 0; i < n; i++) {
    p[2 * i] = 40.0 * (i % 12);
    p[2 * i + 1] = 40.0 * (i ~/ 12);
  }
  return p;
}

GraphScene _scene(GraphCanvasData data, {double scale = 0.8}) =>
    GraphScene(data: data, positions: _row(data.nodeCount))
      ..autoFit = false
      ..scale = scale
      ..dx = 40
      ..dy = 40;

_Canvas _paint(GraphScene scene) {
  final canvas = _Canvas();
  GraphCanvasPainter(scene).paint(canvas, _size);
  return canvas;
}

/// Three tones on two sizes: nodes 0..5 marked, 6..11 not.
Uint8List _threeTones() => Uint8List.fromList([
  _mark(RunTone.passed),
  _mark(RunTone.failed),
  _mark(RunTone.external),
  _mark(RunTone.passed),
  _mark(RunTone.failed),
  _mark(RunTone.external),
  for (var i = 6; i < 12; i++) 0,
]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('rings', () {
    test('marks in three tones and two sizes add four drawRawPoints, ordered '
        'halos → rings → gaps → cores', () {
      // At 0.8 no node is big enough for its glyph: no badge yet.
      final plain = _paint(_scene(_data(12)));
      final marked = _paint(_scene(_data(12, marks: _threeTones())));

      expect(marked.batches.length - plain.batches.length, 4);
      expect(marked.rings, hasLength(2));
      expect(marked.gaps, hasLength(2));
      expect(marked.count(#drawParagraph), plain.count(#drawParagraph));

      int first(bool Function(_Batch b) test) =>
          marked.batches.indexWhere(test);
      int last(bool Function(_Batch b) test) =>
          marked.batches.lastIndexWhere(test);
      bool halo(_Batch b) => (b.color.a - 0.18).abs() < 0.01;
      bool ring(_Batch b) => _same(b.color, GraphNodeStyle.runRing);
      bool gap(_Batch b) => _same(b.color, HudTheme.background);
      bool core(_Batch b) =>
          _same(b.color, GraphNodeStyle.codePalette[1].color);
      expect(first(halo), 0);
      expect(last(halo), lessThan(first(ring)));
      expect(last(ring), lessThan(first(gap)));
      expect(last(gap), lessThan(first(core)));
      // Each ring holds the marked nodes of its size, and only them.
      expect(marked.rings.fold<int>(0, (s, b) => s + b.points.length), 2 * 6);
    });

    test('no extra calls without marks, or with every mark 0', () {
      final none = _paint(_scene(_data(12)));
      final zeros = _paint(_scene(_data(12, marks: Uint8List(12))));
      expect(zeros.batches.length, none.batches.length);
      expect(zeros.rings, isEmpty);
      expect(zeros.gaps, isEmpty);
      expect(zeros.circles, isEmpty);
    });

    test('the gap is never under 1 px, and the ring 1.5 px, at every '
        'radius', () {
      for (final nodeSize in [0.5, 1.0, 2.0]) {
        for (final scale in [0.02, 0.1, 0.3, 0.5, 0.75, 1.0, 1.5, 2.0, 4.0]) {
          final scene = _scene(
            _data(1, classes: const [0], marks: Uint8List.fromList([1])),
            scale: scale,
          )..display = GraphDisplay(nodeSize: nodeSize);
          final canvas = _paint(scene);
          final r = scene.screenRadius(GraphCanvasData.sizeClassRadii[0]);
          final ring = canvas.rings.single.width / 2;
          final gap = canvas.gaps.first.width / 2;
          final core =
              canvas.batches
                  .firstWhere(
                    (b) => _same(b.color, GraphNodeStyle.codePalette[1].color),
                  )
                  .width /
              2;
          final why = 'scale $scale, node size $nodeSize, r $r';
          expect(core, closeTo(r, 1e-4), reason: why);
          expect(gap - core, greaterThanOrEqualTo(1), reason: why);
          expect(
            gap - core,
            r >= 3 ? closeTo(1.5, 1e-4) : closeTo(1, 1e-4),
            reason: why,
          );
          expect(ring - gap, closeTo(1.5, 1e-4), reason: why);
          scene.dispose();
        }
      }
    });

    test('a dimmed node gets neither ring nor badge', () {
      // Nodes 0..5 marked; the search takes 0, 1 and 7 only.
      final scene = _scene(_data(12, marks: _threeTones()), scale: 2)
        ..highlighted = Uint8List.fromList([
          1, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, //
        ]);
      final canvas = _paint(scene);
      final ringed = canvas.rings.fold<int>(0, (s, b) => s + b.points.length);
      expect(ringed, 2 * 2, reason: 'only 0 and 1 keep their ring');
      // Glyphs for the three matches; badges for 0 (✓) and 1 (✕) only.
      expect(scene.lastIconCount, 3);
      expect(canvas.count(#drawParagraph), 3 + 2 + scene.lastLabelCount);

      // Nothing matches among the marked nodes: no ring at all.
      scene.highlighted = Uint8List(12)..[7] = 1;
      final none = _paint(scene);
      expect(none.rings, isEmpty);
      expect(scene.lastIconCount, 1);
      expect(none.count(#drawParagraph), 1 + scene.lastLabelCount);
      scene.dispose();
    });

    test('the hover\'s neighbourhood dims the marks outside it too', () {
      final scene = _scene(_data(12, marks: _threeTones()))
        ..hovered = 7
        ..setHoverFocus(7)
        ..hoverDim = 1;
      final canvas = _paint(scene);
      expect(canvas.rings, isEmpty);
      scene.dispose();
    });
  });

  group('badges', () {
    test('a node that shows its glyph gets its tone\'s badge on the ring, '
        'at 45° up and right; a run without a verdict, only the ring', () {
      final marks = Uint8List.fromList([
        _mark(RunTone.passed),
        _mark(RunTone.attention),
        _mark(RunTone.failed),
        _mark(RunTone.external),
        _mark(RunTone.unknown),
        0,
      ]);
      final scene = _scene(
        _data(6, classes: const [2], marks: marks),
        scale: 2,
      );
      final canvas = _paint(scene);

      expect(scene.lastIconCount, 6);
      // Four badge glyphs on top of the six node glyphs.
      expect(canvas.count(#drawParagraph), 6 + 4 + scene.lastLabelCount);
      final r = scene.screenRadius(GraphCanvasData.sizeClassRadii[2]);
      final along =
          r + GraphScene.runRingGapAt(r) + GraphScene.runRingWidth / 2;
      final badge = GraphScene.badgeRadiusFor(r);
      expect(badge, inInclusiveRange(4, 7));
      for (final tone in [
        RunTone.passed,
        RunTone.attention,
        RunTone.failed,
        RunTone.external,
      ]) {
        final colour = GraphNodeStyle.runBadges[tone.index]!.color;
        final disc = canvas.batches.singleWhere(
          (b) => _same(b.color, colour) && (b.width - 2 * badge).abs() < 1e-4,
          orElse: () => throw StateError('no disc for $tone'),
        );
        final node = tone.index; // marks 0..3 above, in tone order
        final centre = scene.toScreen(node);
        expect(disc.points[0], closeTo(centre.dx + along * math.sqrt1_2, 1e-3));
        expect(disc.points[1], closeTo(centre.dy - along * math.sqrt1_2, 1e-3));
      }
      // Each disc is outlined in the map's colour, 1 px wider.
      final outlines = canvas.batches.where(
        (b) =>
            _same(b.color, HudTheme.background) &&
            (b.width - 2 * (badge + 1)).abs() < 1e-4,
      );
      expect(outlines.fold<int>(0, (s, b) => s + b.points.length), 2 * 4);
      scene.dispose();
    });

    test('no badge where the node is too small for its glyph', () {
      final scene = _scene(
        _data(
          6,
          classes: const [0],
          marks: Uint8List.fromList([1, 2, 3, 4, 1, 3]),
        ),
        scale: 0.8,
      );
      final canvas = _paint(scene);
      expect(scene.lastIconCount, 0);
      expect(canvas.count(#drawParagraph), scene.lastLabelCount);
      scene.dispose();
    });
  });

  group('focus and labels move out past the ring', () {
    test('selection and hover rings sit outside the presence ring', () {
      final scene =
          _scene(
              _data(2, classes: const [2], marks: Uint8List.fromList([1, 1])),
              scale: 1,
            )
            ..selected = 0
            ..hovered = 1;
      final canvas = _paint(scene);
      final r = scene.screenRadius(GraphCanvasData.sizeClassRadii[2]);
      final outer = r + GraphScene.runRingGapAt(r) + GraphScene.runRingWidth;
      expect(canvas.circles, hasLength(3));
      for (final c in canvas.circles) {
        expect(c.r - c.width / 2, greaterThan(outer), reason: '$c');
        expect(_same(c.color, GraphNodeStyle.runRing), isFalse);
      }
      // The same gaps as without a mark, counted from the ring.
      final sel = canvas.circles.where((c) => c.c == scene.toScreen(0));
      expect(
        sel.map((c) => c.r - outer),
        containsAll([closeTo(4, 1e-4), closeTo(8, 1e-4)]),
      );
      final hov = canvas.circles.singleWhere((c) => c.c == scene.toScreen(1));
      expect(hov.r - outer, closeTo(3, 1e-4));
      scene.dispose();
    });

    // TQ8: a node dimmed by a search wears no ring (see «a dimmed node
    // gets neither ring nor badge»): its selection circles sit on its core,
    // with no gap left for a ring it does not show.
    test('a dimmed marked node is selected around its core', () {
      final scene =
          _scene(
              _data(2, classes: const [2], marks: Uint8List.fromList([1, 1])),
              scale: 1,
            )
            ..highlighted = Uint8List.fromList([0, 1])
            ..selected = 0;
      final canvas = _paint(scene);
      final r = scene.screenRadius(GraphCanvasData.sizeClassRadii[2]);
      final sel = canvas.circles.where((c) => c.c == scene.toScreen(0));
      expect(
        sel.map((c) => c.r),
        containsAll([closeTo(r + 4, 1e-4), closeTo(r + 8, 1e-4)]),
      );
      scene.dispose();
    });

    // TQ8: fit to view counts the ring as part of a marked node: the one
    // at the edge keeps its ring inside the padding, not cut by it.
    test('fit to view keeps a marked node\'s ring inside the padding', () {
      final data = _data(
        2,
        classes: const [2],
        marks: Uint8List.fromList([1, 1]),
      );
      final scene = GraphScene(
        data: data,
        positions: Float32List.fromList([0, 0, 300, 0]),
      )..fitTo(_size);
      final r = scene.screenRadius(GraphCanvasData.sizeClassRadii[2]);
      final reach = r + GraphScene.runRingExtent(r);
      final left = scene.toScreen(0).dx - reach;
      final right = scene.toScreen(1).dx + reach;
      expect(left, greaterThanOrEqualTo(GraphScene.fitPadding - 1e-3));
      expect(
        right,
        lessThanOrEqualTo(_size.width - GraphScene.fitPadding + 1e-3),
      );
      // Tight: the nodes and their rings fill the width, not less.
      expect(right - left, closeTo(_size.width - 2 * GraphScene.fitPadding, 1));
      scene.dispose();
    });

    test('without a mark the focus rings stay where they were', () {
      final scene = _scene(_data(1, classes: const [2]), scale: 1)
        ..selected = 0;
      final canvas = _paint(scene);
      final r = scene.screenRadius(GraphCanvasData.sizeClassRadii[2]);
      expect(
        canvas.circles.map((c) => c.r),
        containsAll([closeTo(r + 4, 1e-4), closeTo(r + 8, 1e-4)]),
      );
      scene.dispose();
    });

    test('the label under a marked node drops by the ring', () {
      Rect labelOf(Uint8List? marks) {
        final scene = _scene(
          _data(1, classes: const [2], marks: marks),
          scale: 1,
        )..selected = 0;
        _paint(scene);
        final (_, box) = scene.debugPlacedLabels.single;
        scene.dispose();
        return box;
      }

      final plain = labelOf(null);
      final marked = labelOf(Uint8List.fromList([1]));
      const r = 7.5;
      final ext = GraphScene.runRingGapAt(r) + GraphScene.runRingWidth;
      expect(marked.top - plain.top, closeTo(ext, 1e-4));
    });
  });

  group('the column', () {
    GraphViewModel model({Uint8List? marks}) => GraphViewModel(
      keys: const ['a', 'b', 'c'],
      labels: const ['a', 'b', 'c'],
      styles: Uint8List(3),
      palette: [GraphNodeStyle.codePalette[1]],
      edgeSources: Int32List.fromList([0]),
      edgeTargets: Int32List.fromList([1]),
      marks: marks,
    );

    test('marks change the content, not the graph: a repaint, no new '
        'layout', () {
      final a = model();
      final b = model(marks: Uint8List.fromList([1, 0, 4]));
      expect(b.sameGraph(a), isTrue);
      expect(b.sameContent(a), isFalse);
      expect(b.canvasData.sameTopology(a.canvasData), isTrue);
      expect(b.canvasData.sameContent(a.canvasData), isFalse);
      expect(
        model(marks: Uint8List.fromList([1, 0, 4])).sameContent(b),
        isTrue,
      );
      expect(b.canvasData.marks, [1, 0, 4]);

      final c = a.withMarks(Uint8List.fromList([0, 2, 0]));
      expect(c.sameGraph(a), isTrue);
      expect(c.sameContent(a), isFalse);
      expect(c.keys, a.keys);
      expect(a.withMarks(null).sameContent(a), isTrue);
    });

    test('a column of the wrong length throws ArgumentError', () {
      expect(
        () => model(marks: Uint8List.fromList([1, 0])),
        throwsArgumentError,
      );
      expect(() => model().withMarks(Uint8List(4)), throwsArgumentError);
      expect(() => _data(3, marks: Uint8List(2)), throwsArgumentError);
      // A mark is a tone + 1: nothing past the last tone.
      expect(
        () => _data(1, marks: Uint8List.fromList([RunTone.values.length + 1])),
        throwsArgumentError,
      );
    });
  });
}
