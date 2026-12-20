import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Tristate;

import 'package:brainiac_plus/core/graph/force_layout.dart';
import 'package:brainiac_plus/core/graph/graph_view_settings.dart';
import 'package:brainiac_plus/core/graph/layout_runner.dart';
import 'package:brainiac_plus/core/graph/layout_runner_provider.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/graph_node_style.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_canvas.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_canvas_data.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_scene.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_layout_runner.dart';

import '../../../support/find_tooltip.dart';

GraphCanvasData _chain(int n, {String prefix = 'n'}) => GraphCanvasData(
  labels: [for (var i = 0; i < n; i++) '$prefix$i'],
  styles: Uint8List.fromList(List.filled(n, NodeType.file.index)),
  palette: GraphNodeStyle.palette,
  edgeSources: Int32List.fromList([for (var i = 0; i + 1 < n; i++) i]),
  edgeTargets: Int32List.fromList([for (var i = 0; i + 1 < n; i++) i + 1]),
);

/// Node 0 a hub linked to [n] - 1 leaves: 41 links make it the biggest
/// size class (world radius 13), the leaves the smallest (4).
GraphCanvasData _star(int n) => GraphCanvasData(
  labels: [for (var i = 0; i < n; i++) 's$i'],
  styles: Uint8List.fromList(List.filled(n, NodeType.file.index)),
  palette: GraphNodeStyle.palette,
  edgeSources: Int32List.fromList(List.filled(n - 1, 0)),
  edgeTargets: Int32List.fromList([for (var i = 1; i < n; i++) i]),
);

/// Three nodes on a line, 100 apart: fit to the 600×400 canvas they sit at
/// zoom 2, 200 px apart, on its middle row.
const _line = [-100.0, 0.0, 0.0, 0.0, 100.0, 0.0];

class _Host {
  _Host(this.tester);
  final WidgetTester tester;
  final runners = FakeLayoutRunners();

  /// The runner the canvas uses now.
  FakeLayoutRunner get runner => runners.last;
  final controller = GraphCanvasController();
  final tapped = <int>[];
  final opened = <int>[];

  /// What the [actions] ran, as 'id node'.
  final ran = <String>[];

  /// «Apri», the primary action, on every node; «Solo uno» on node 1 only.
  late final actions = <GraphNodeAction<int>>[
    GraphNodeAction(
      id: 'only1',
      label: 'Solo uno',
      icon: AppIcons.info,
      appliesTo: (node) => node == 1,
      run: (node) => ran.add('only1 $node'),
    ),
    GraphNodeAction(
      id: 'open',
      label: 'Apri',
      icon: AppIcons.open,
      primary: true,
      appliesTo: (_) => true,
      run: (node) => ran.add('open $node'),
    ),
  ];

  Future<void> pump(
    GraphCanvasData data, {
    int? selected,
    Uint8List? hidden,
    Uint8List? highlighted,
    Float32List? initial,
    double? initialAlpha,
    Uint8List? held,
    bool reduceMotion = false,
    List<GraphNodeAction<int>> nodeActions = const [],
    bool canOpen = false,
    GraphDisplay display = const GraphDisplay(),
    ForceLayoutParams layoutParams = const ForceLayoutParams(),
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          layoutRunnerFactoryProvider.overrideWithValue(runners.call),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(disableAnimations: reduceMotion),
              child: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 600,
                    height: 400,
                    child: GraphCanvas(
                      data: data,
                      controller: controller,
                      selectedNode: selected,
                      hidden: hidden,
                      highlighted: highlighted,
                      initialPositions: initial,
                      initialAlpha: initialAlpha,
                      held: held,
                      onNodeTap: tapped.add,
                      onNodeOpen: canOpen ? opened.add : null,
                      nodeActions: nodeActions,
                      display: display,
                      layoutParams: layoutParams,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Offset get origin => tester.getTopLeft(find.byType(GraphCanvas));

  /// Where node [i] is on screen, in global coordinates.
  Offset at(int i) => origin + controller.screenOf(i)!;

  Future<void> frame(List<double> positions, {bool settled = false}) async {
    runner.emit(positions, settled: settled);
    await tester.pump();
  }
}

Finder get _painterFinder => find.byWidgetPredicate(
  (w) => w is CustomPaint && w.painter is GraphCanvasPainter,
);

void main() {
  testWidgets('owns its runner: starts it with the graph, disposes it', (
    tester,
  ) async {
    final h = _Host(tester);
    final data = _chain(3);
    await h.pump(data);

    final input = h.runner.inputs.single;
    expect(input.nodeCount, 3);
    expect(input.edgeSources, data.edgeSources);
    expect(input.edgeTargets, data.edgeTargets);
    expect(input.initialPositions, isNull);
    // Before any frame the seed positions are already on screen.
    expect(find.semantics.byLabel('n1'), findsOne);

    await tester.pumpWidget(const SizedBox());
    expect(h.runner.disposed, isTrue);
  });

  testWidgets('a layout frame repaints without rebuilding the widget', (
    tester,
  ) async {
    final h = _Host(tester);
    await h.pump(_chain(3));
    await h.frame(_line);
    final painter = tester.widget<CustomPaint>(_painterFinder).painter;
    final before = h.at(0);

    h.runner.emit([-100, 40, 0, 0, 100, 0]);
    final render = tester.renderObject<RenderCustomPaint>(_painterFinder);
    expect(render.debugNeedsPaint, isTrue);
    await tester.pump();

    expect(tester.widget<CustomPaint>(_painterFinder).painter, same(painter));
    expect(h.at(0), isNot(before));
  });

  testWidgets('fits the layout while it settles, until the first gesture', (
    tester,
  ) async {
    final h = _Host(tester);
    await h.pump(_chain(3));
    await h.frame(_line);
    // Tre nodi in fila: si allargano oltre lo zoom dei nodi, centrati.
    expect(h.controller.scale, greaterThan(GraphScene.nodeZoomCap));
    expect(h.at(1).dx, closeTo(h.origin.dx + 300, 0.01));

    await h.frame([-1000, 0, 0, 0, 1000, 0]);
    expect(h.controller.scale, lessThan(0.3));

    await tester.dragFrom(
      h.origin + const Offset(300, 350),
      const Offset(60, 0),
    );
    await tester.pump();
    final scale = h.controller.scale;
    final offset = h.controller.offset;
    await h.frame([-3000, 0, 0, 0, 3000, 0]);
    expect(h.controller.scale, scale);
    expect(h.controller.offset, offset);
  });

  testWidgets('a streaming layout rebuilds semantics now and then, not per '
      'frame', (tester) async {
    final h = _Host(tester);
    await h.pump(_chain(3));
    final scene =
        (tester.widget<CustomPaint>(_painterFinder).painter
                as GraphCanvasPainter)
            .scene;
    await h.frame(_line);
    final before = scene.debugSemanticsBuilds;
    for (var i = 1; i <= 60; i++) {
      await h.frame([-100.0 - i, 0, 0, 0, 100.0 + i, 0]);
    }
    expect(scene.debugSemanticsBuilds - before, inInclusiveRange(1, 3));

    final streaming = scene.debugSemanticsBuilds;
    await h.frame([-200, 0, 0, 0, 200, 0], settled: true);
    expect(scene.debugSemanticsBuilds, streaming + 1, reason: 'at rest');
  });

  testWidgets('dragging empty space pans the view', (tester) async {
    final h = _Host(tester);
    await h.pump(_chain(3));
    await h.frame(_line);
    final before = h.controller.offset;
    final scale = h.controller.scale;

    await tester.dragFrom(
      h.origin + const Offset(300, 350),
      const Offset(120, -40),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();

    final moved = h.controller.offset - before;
    expect(moved.dx, closeTo(120, 4));
    expect(moved.dy, closeTo(-40, 4));
    expect(h.controller.scale, scale);
    expect(h.runner.pins, isEmpty);
    expect(h.tapped, isEmpty);
  });

  testWidgets('the mouse wheel zooms around the cursor', (tester) async {
    final h = _Host(tester);
    await h.pump(_chain(3));
    await h.frame(_line);
    final under = h.at(2);
    final scale = h.controller.scale;

    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(under));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -120)));
    await tester.pump();

    expect(h.controller.scale, greaterThan(scale));
    expect(h.at(2).dx, closeTo(under.dx, 0.01));
    expect(h.at(2).dy, closeTo(under.dy, 0.01));

    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 600)));
    await tester.pump();
    expect(h.controller.scale, lessThan(scale));
  });

  testWidgets('a trackpad pinch zooms', (tester) async {
    final h = _Host(tester);
    await h.pump(_chain(3));
    await h.frame(_line);
    final scale = h.controller.scale;
    final centre = h.origin + const Offset(300, 300);

    final g = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await g.panZoomStart(centre);
    await g.panZoomUpdate(centre, scale: 1.2);
    await g.panZoomUpdate(centre, scale: 1.6);
    await g.panZoomEnd();
    await tester.pump();

    expect(h.controller.scale, greaterThan(scale * 1.2));
  });

  testWidgets('dragging a node pins it through the runner, like Obsidian', (
    tester,
  ) async {
    final h = _Host(tester);
    await h.pump(_chain(3));
    await h.frame(_line);
    final offset = h.controller.offset;
    final start = h.at(0);

    final g = await tester.startGesture(start, kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(10, 0));
    await g.moveBy(const Offset(40, 30));
    await tester.pump();

    expect(h.runner.calls, containsAllInOrder(['reheat', 'pin 0']));
    expect(h.runner.calls, isNot(contains('cool')));
    final (node, x, y) = h.runner.pins.last;
    expect(node, 0);
    // The node follows the pointer, in world units (zoom 2).
    expect(x, greaterThan(-100 + 15));
    expect(y, greaterThan(10));
    // Shown at once, before the runner sends its next frame.
    expect(h.at(0).dx, greaterThan(start.dx + 30));

    await g.up();
    await tester.pump();
    expect(
      h.runner.calls,
      containsAllInOrder(['reheat', 'pin 0', 'cool', 'unpin 0']),
    );
    expect(h.controller.offset, offset, reason: 'a node drag is not a pan');
    expect(h.tapped, isEmpty);
  });

  testWidgets('a tap on a node reports it; on empty space, nothing', (
    tester,
  ) async {
    final h = _Host(tester);
    await h.pump(_chain(3));
    await h.frame(_line);

    await tester.tapAt(h.at(1) + const Offset(3, -2));
    await tester.tapAt(h.origin + const Offset(300, 350));
    await tester.tapAt(h.at(2));

    expect(h.tapped, [1, 2]);
  });

  testWidgets('«Centra» shows up once the view moved, and refits it', (
    tester,
  ) async {
    final h = _Host(tester);
    await h.pump(_chain(3));
    await h.frame(_line);
    final scale = h.controller.scale;
    final offset = h.controller.offset;
    expect(findTooltip('Centra'), findsNothing);

    await tester.dragFrom(
      h.origin + const Offset(300, 350),
      const Offset(-150, 60),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(h.controller.offset, isNot(offset));
    expect(findTooltip('Centra'), findsOne);

    await tester.tap(findTooltip('Centra'));
    await tester.pump();
    expect(h.controller.scale, scale);
    expect(h.controller.offset, offset);
    expect(findTooltip('Centra'), findsNothing);
    expect(h.tapped, isEmpty);
  });

  testWidgets('«Centra» sits above the inset at the bottom, and the fit '
      'keeps the nodes out of the insets', (tester) async {
    final runners = FakeLayoutRunners();
    final controller = GraphCanvasController();
    addTearDown(controller.dispose);
    const insets = EdgeInsets.only(top: 30, bottom: 56, right: 20);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          layoutRunnerFactoryProvider.overrideWithValue(runners.call),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 600,
                height: 400,
                child: GraphCanvas(
                  data: _chain(3),
                  controller: controller,
                  viewInsets: insets,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    runners.last.emit([-100, 0, 0, 0, 100, 0], settled: true);
    await tester.pump();
    final canvas = tester.getRect(find.byType(GraphCanvas));
    final free = insets.deflateRect(canvas);
    for (var i = 0; i < 3; i++) {
      final at = canvas.topLeft + controller.screenOf(i)!;
      expect(free.contains(at), isTrue, reason: 'node $i at $at');
    }
    // Il grafo sta al centro di ciò che gli inset lasciano.
    final middle = canvas.topLeft + controller.screenOf(1)!;
    expect(middle.dx, closeTo(free.center.dx, 0.5));

    await tester.dragFrom(
      canvas.topLeft + const Offset(300, 200),
      const Offset(-100, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    final centra = tester.getRect(findTooltip('Centra'));
    expect(centra.bottom, lessThanOrEqualTo(canvas.bottom - insets.bottom));
    expect(centra.right, lessThanOrEqualTo(canvas.right - insets.right));
    expect(centra.bottom, greaterThan(canvas.bottom - insets.bottom - 48));
  });

  testWidgets('hovering a node labels it even when labels are culled', (
    tester,
  ) async {
    final h = _Host(tester);
    await h.pump(_chain(3));
    await h.frame([0, 0, 4000, 0, 0, 3000]);
    // Al fit le etichette sono piene: fuori dal fit, sotto la soglia, no.
    expect(h.controller.lastLabelCount, 3);
    h.controller.zoomBy(0.4);
    await tester.pump();
    expect(
      h.controller.scale,
      lessThan(
        h.controller.labelFadeEnd *
            GraphScene.labelFadeStart /
            GraphScene.labelFadeEnd,
      ),
    );
    expect(h.controller.lastLabelCount, 0);
    // Disegnate o no, le etichette arrivano allo screen reader.
    expect(find.semantics.byLabel('n0'), findsOne);

    final g = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(g.removePointer);
    await g.addPointer(location: h.origin + const Offset(5, 5));
    await g.moveTo(h.at(0));
    await tester.pump();

    expect(h.controller.lastLabelCount, 1);
  });

  group('a small graph at the default fit names every node', () {
    /// Lays [data] out with the real runner in a [size] view and waits for
    /// it to settle.
    Future<GraphCanvasController> settle(
      WidgetTester tester,
      GraphCanvasData data,
      Size size,
    ) async {
      tester.view
        ..physicalSize = const Size(1400, 800)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = GraphCanvasController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox.fromSize(
                  size: size,
                  child: GraphCanvas(data: data, controller: controller),
                ),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 300 && !controller.settled.value; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(controller.settled.value, isTrue);
      await tester.pump();
      return controller;
    }

    GraphCanvasData run(int tasks) {
      final labels = <String>[];
      final styles = <int>[];
      final s = <int>[];
      final t = <int>[];
      for (var k = 0; k < tasks; k++) {
        final task = labels.length;
        labels.add('Aggiungi il filtro per tipo alla ricerca nel grafo $k');
        styles.add(NodeType.task.index);
        for (final f in ['graph_canvas_$k.dart', 'graph_scene_$k.dart']) {
          s.add(task);
          t.add(labels.length);
          labels.add(f);
          styles.add(NodeType.file.index);
        }
        s.add(task);
        t.add(labels.length);
        labels.add('flutter test test/core/widgets/graph/$k');
        styles.add(NodeType.command.index);
      }
      return GraphCanvasData(
        labels: labels,
        styles: Uint8List.fromList(styles),
        palette: GraphNodeStyle.palette,
        edgeSources: Int32List.fromList(s),
        edgeTargets: Int32List.fromList(t),
      );
    }

    final files = [
      'graph_canvas.dart',
      'graph_canvas_data.dart',
      'graph_scene.dart',
      'force_layout.dart',
      'layout_runner.dart',
      'layout_runner_provider.dart',
      'spatial_index.dart',
      'hud_theme.dart',
      'app_icons.dart',
      'knowledge_graph_view.dart',
      'graph_canvas_test.dart',
      'graph_canvas_bench.dart',
      'graph_node_style.dart',
      'project_detail_screen.dart',
    ];
    // Il file aperto al centro, i suoi import e chi lo importa.
    final codeMap = GraphCanvasData(
      labels: files,
      styles: Uint8List.fromList(List.filled(14, NodeType.file.index)),
      palette: GraphNodeStyle.palette,
      edgeSources: Int32List.fromList([
        for (var i = 1; i < 14; i++) 0,
        1,
        2,
        3,
        4,
        9,
      ]),
      edgeTargets: Int32List.fromList([
        for (var i = 1; i < 14; i++) i,
        2,
        4,
        4,
        5,
        1,
      ]),
    );

    for (final (name, data, size) in [
      ('one agent run on the knowledge screen', run(1), const Size(1280, 600)),
      ('one agent run in the floating panel', run(1), const Size(458, 318)),
      ('two agent runs in the floating panel', run(2), const Size(458, 318)),
      ('a 14-file code map on a wide screen', codeMap, const Size(1280, 600)),
    ]) {
      testWidgets(name, (tester) async {
        final c = await settle(tester, data, size);
        expect(c.lastLabelCount, data.nodeCount);
        expect(c.scale, greaterThan(GraphScene.nodeZoomCap));
      });
    }
  });

  testWidgets('with reduced motion nothing shows until the layout settled', (
    tester,
  ) async {
    final h = _Host(tester);
    await h.pump(_chain(3), reduceMotion: true);
    expect(find.text('Calcolo le posizioni…'), findsOne);
    expect(find.semantics.byLabel('n0'), findsNothing);

    await h.frame([-60, 0, 0, 0, 60, 0]);
    expect(find.semantics.byLabel('n0'), findsNothing);

    await h.frame(_line, settled: true);
    expect(find.text('Calcolo le posizioni…'), findsNothing);
    expect(find.semantics.byLabel('n0'), findsOne);
    expect(h.controller.scale, greaterThan(GraphScene.nodeZoomCap));

    // A new graph waits for its own settled layout too.
    await h.pump(_chain(4), reduceMotion: true);
    expect(find.text('Calcolo le posizioni…'), findsOne);
    expect(find.semantics.byLabel('n3'), findsNothing);
    await h.frame([-100, 0, 0, 0, 100, 0, 200, 0], settled: true);
    expect(find.semantics.byLabel('n3'), findsOne);
  });

  testWidgets('the start alpha reaches the runner: given, or warm when at '
      'least half the nodes are carried', (tester) async {
    final h = _Host(tester);
    await h.pump(_chain(3));
    expect(h.runner.inputs.last.initialAlpha, 1, reason: 'the seed is cold');

    final two = Float32List.fromList([
      -100,
      0,
      0,
      0,
      ...List.filled(4, double.nan),
    ]);
    await h.pump(_chain(4), initial: two);
    expect(h.runner.inputs.last.initialAlpha, warmLayoutAlpha, reason: '2/4');

    final one = Float32List.fromList([1, 2, ...List.filled(6, double.nan)]);
    await h.pump(_chain(4, prefix: 'k'), initial: one);
    expect(h.runner.inputs.last.initialAlpha, 1, reason: '1/4');

    await h.pump(_chain(5), initialAlpha: 0.5);
    expect(h.runner.inputs.last.initialAlpha, 0.5);
  });

  testWidgets('the held nodes reach the runner with the start positions, '
      'for warmHoldTicks; a mask of another length is dropped', (tester) async {
    final h = _Host(tester);
    await h.pump(_chain(3));
    expect(h.runner.inputs.last.held, isNull);
    expect(h.runner.inputs.last.holdTicks, 0);
    await h.frame(_line);

    final carried = Float32List.fromList([..._line, double.nan, double.nan]);
    final held = Uint8List.fromList([1, 1, 1, 0]);
    await h.pump(_chain(4), initial: carried, held: held);
    expect(h.runner.inputs, hasLength(2));
    expect(h.runner.inputs.last.held, same(held));
    expect(h.runner.inputs.last.holdTicks, warmHoldTicks);

    // Una maschera nuova da sola non riavvia il layout: si legge con le
    // posizioni di partenza.
    await h.pump(_chain(4), initial: carried, held: Uint8List(4));
    expect(h.runner.inputs, hasLength(2));

    final again = Float32List.fromList([..._line, 0, 9]);
    await h.pump(_chain(4), initial: again, held: Uint8List(3));
    expect(h.runner.inputs, hasLength(3));
    expect(h.runner.inputs.last.held, isNull);
    expect(h.runner.inputs.last.holdTicks, 0);
  });

  testWidgets('with reduced motion a warm restart keeps the map on screen and '
      'jumps once to the settled layout; a cold one hides it', (tester) async {
    final h = _Host(tester);
    await h.pump(_chain(3), reduceMotion: true);
    await h.frame(_line, settled: true);

    // Un nodo in più, i tre di prima portati: un riavvio tiepido.
    final carried = Float32List.fromList([..._line, double.nan, double.nan]);
    await h.pump(_chain(4), initial: carried, reduceMotion: true);
    expect(h.runner.inputs.last.initialAlpha, warmLayoutAlpha);
    expect(find.text('Calcolo le posizioni…'), findsNothing);
    expect(find.semantics.byLabel('n0'), findsOne);
    expect(find.semantics.byLabel('n3'), findsOne);
    final before = h.at(1);

    await h.frame([-300, 0, 0, 0, 300, 0, 400, 0]);
    expect(h.at(1), before, reason: 'no motion before the settled frame');
    await h.frame([-200, 0, 0, 0, 200, 0, 600, 0], settled: true);
    expect(h.at(1), isNot(before), reason: 'then it jumps there');
    expect(find.semantics.byLabel('n3'), findsOne);

    // A freddo (niente di portato) la mappa aspetta il suo assestamento.
    await h.pump(_chain(5), reduceMotion: true);
    expect(h.runner.inputs.last.initialAlpha, 1);
    expect(find.text('Calcolo le posizioni…'), findsOne);
    expect(find.semantics.byLabel('n0'), findsNothing);
    await h.frame([
      for (var i = 0; i < 5; i++) ...[100.0 * i, 0],
    ], settled: true);
    expect(find.semantics.byLabel('n4'), findsOne);
  });

  testWidgets('new labels keep the layout; a new graph restarts it', (
    tester,
  ) async {
    final h = _Host(tester);
    await h.pump(_chain(3));
    await h.frame(_line);

    await h.pump(_chain(3, prefix: 'm'));
    expect(h.runner.inputs, hasLength(1));
    expect(find.semantics.byLabel('m1'), findsOne);
    expect(find.semantics.byLabel('n1'), findsNothing);

    final carried = Float32List.fromList([
      -100, 0, 0, 0, 100, 0, double.nan, double.nan, //
    ]);
    await h.pump(_chain(4), initial: carried);
    expect(h.runner.inputs, hasLength(2));
    expect(h.runner.inputs.last.nodeCount, 4);
    expect(h.runner.inputs.last.initialPositions, same(carried));
    expect(find.semantics.byLabel('n3'), findsOne);

    // Same shape, other nodes: a new start list says the layout is new.
    final other = Float32List.fromList(List.filled(8, double.nan));
    await h.pump(_chain(4, prefix: 'k'), initial: other);
    expect(h.runner.inputs, hasLength(3));
    expect(h.runner.inputs.last.initialPositions, same(other));
  });

  testWidgets('selection and hidden nodes reach the canvas', (tester) async {
    final h = _Host(tester);
    await h.pump(_chain(3), selected: 2, hidden: Uint8List.fromList([1, 0, 0]));
    await h.frame(_line);

    expect(find.semantics.byLabel('n0'), findsNothing);
    final n2 = find.semantics.byLabel('n2').evaluate().single;
    expect(n2.getSemanticsData().flagsCollection.isSelected, Tristate.isTrue);

    await tester.tapAt(h.at(0));
    expect(h.tapped, isEmpty, reason: 'a hidden node cannot be tapped');

    tester.semantics.tap(find.semantics.byLabel('n1'));
    expect(h.tapped, [1]);
  });

  testWidgets('a new search mask repaints and re-announces; one with the '
      'same content changes nothing; neither restarts the layout', (
    tester,
  ) async {
    final h = _Host(tester);
    final data = _chain(3);
    await h.pump(data, highlighted: Uint8List.fromList([1, 0, 0]));
    await h.frame(_line);
    String? value(String label) => find.semantics
        .byLabel(label)
        .evaluate()
        .single
        .getSemanticsData()
        .value;
    expect(value('n0'), 'corrisponde alla ricerca');
    expect(value('n2'), 'non corrisponde alla ricerca');
    int version() =>
        (tester.widget<CustomPaint>(_painterFinder).painter
                as GraphCanvasPainter)
            .version;
    final before = version();

    await h.pump(data, highlighted: Uint8List.fromList([1, 0, 0]));
    expect(version(), before, reason: 'same content: nothing to redo');

    await h.pump(data, highlighted: Uint8List.fromList([0, 0, 1]));
    expect(version(), greaterThan(before), reason: 'repaint, re-announce');
    expect(value('n0'), 'non corrisponde alla ricerca');
    expect(value('n2'), 'corrisponde alla ricerca');

    await h.pump(data);
    expect(value('n2'), isEmpty, reason: 'no search, no value');
    expect(h.runner.inputs, hasLength(1), reason: 'a search never relays');
  });

  testWidgets('a display change repaints and re-announces, and never restarts '
      'the layout', (tester) async {
    final h = _Host(tester);
    final data = _chain(3);
    await h.pump(data);
    await h.frame(_line);
    GraphCanvasPainter painter() =>
        tester.widget<CustomPaint>(_painterFinder).painter
            as GraphCanvasPainter;
    final before = painter().version;
    const display = GraphDisplay(
      arrows: false,
      textFade: 1,
      nodeSize: 2,
      linkThickness: 3,
    );

    await h.pump(data, display: display);
    expect(painter().version, greaterThan(before));
    expect(painter().scene.display, display);
    final after = painter().version;
    await h.pump(data, display: display);
    expect(painter().version, after, reason: 'an equal display: nothing');
    expect(h.runner.inputs, hasLength(1));
    expect(h.runner.calls.where((c) => c == 'start'), hasLength(1));
  });

  testWidgets('«Dimensione dei nodi» 2 doubles the click target too', (
    tester,
  ) async {
    final h = _Host(tester);
    final data = _chain(3);
    await h.pump(data);
    await h.frame(_line);
    GraphScene scene() =>
        (tester.widget<CustomPaint>(_painterFinder).painter
                as GraphCanvasPainter)
            .scene;
    double radius() => scene().screenRadius(scene().data.radiusOf(0));

    // A sinistra del nodo 0, 8 px oltre il suo bordo: oltre i 6 di tolleranza.
    var r = radius();
    await tester.tapAt(
      h.at(0) - Offset(r + 8, 0),
      kind: PointerDeviceKind.mouse,
    );
    expect(h.tapped, isEmpty);

    await h.pump(data, display: const GraphDisplay(nodeSize: 2));
    r = radius();
    // Lo stesso punto rispetto al raggio di prima, allo zoom di adesso.
    await tester.tapAt(
      h.at(0) - Offset(r / 2 + 8, 0),
      kind: PointerDeviceKind.mouse,
    );
    expect(h.tapped, [0]);
  });

  testWidgets('the controller says from which zoom labels are full, after the '
      'display moved the threshold', (tester) async {
    final h = _Host(tester);
    final data = _chain(3);
    await h.pump(data);
    await h.frame(_line);
    final fitted = math.min(GraphScene.labelFadeEnd, h.controller.scale);
    expect(h.controller.labelFadeEnd, fitted);

    await h.pump(data, display: const GraphDisplay(textFade: -1));
    expect(h.controller.labelFadeEnd, closeTo(fitted / 2, 1e-9));
  });

  group('hovering a node lights its neighbourhood after a dwell', () {
    // Il centro 0 con tre vicini; 4 è legato a 3, non al centro.
    final data = GraphCanvasData(
      labels: const ['hub', 'a', 'b', 'c', 'far'],
      styles: Uint8List(5),
      palette: GraphNodeStyle.palette,
      edgeSources: Int32List.fromList([0, 0, 0, 3]),
      edgeTargets: Int32List.fromList([1, 2, 3, 4]),
    );
    const positions = <double>[0, 0, 120, 0, -120, 0, 0, 120, 0, 240];

    GraphScene sceneOf(WidgetTester tester) =>
        (tester.widget<CustomPaint>(_painterFinder).painter
                as GraphCanvasPainter)
            .scene;

    /// The canvas laid out, a mouse resting on its empty corner.
    Future<(_Host, TestGesture)> ready(
      WidgetTester tester, {
      bool reduceMotion = false,
      Uint8List? highlighted,
    }) async {
      final h = _Host(tester);
      await h.pump(data, reduceMotion: reduceMotion, highlighted: highlighted);
      await h.frame(positions, settled: true);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: h.origin + const Offset(3, 3));
      await tester.pump();
      return (h, mouse);
    }

    testWidgets('120 ms still on the hub light it, fading in over 150 ms', (
      tester,
    ) async {
      final (h, mouse) = await ready(tester);
      final scene = sceneOf(tester);
      await mouse.moveTo(h.at(0));
      await tester.pump(const Duration(milliseconds: 100));
      expect(scene.hovered, 0);
      expect(scene.hoverFocus, -1, reason: 'not yet');

      await tester.pump(const Duration(milliseconds: 30));
      expect(scene.hoverFocus, 0);
      expect(scene.hoverDim, lessThan(1), reason: 'it fades in');
      await tester.pump(const Duration(milliseconds: 75));
      expect(scene.hoverDim, inExclusiveRange(0, 1));
      await tester.pump(const Duration(milliseconds: 100));
      expect(scene.hoverDim, 1);
      expect(scene.hoverMaskCount, 1);
    });

    testWidgets('crossing nodes faster than the dwell lights nothing', (
      tester,
    ) async {
      final (h, mouse) = await ready(tester);
      final scene = sceneOf(tester);
      for (final node in [0, 1, 3, 4, 2]) {
        await mouse.moveTo(h.at(node));
        await tester.pump(const Duration(milliseconds: 80));
      }
      await mouse.moveTo(h.origin + const Offset(3, 3));
      await tester.pump(const Duration(milliseconds: 400));
      expect(scene.hoverMaskCount, 0);
      expect(scene.hoverFocus, -1);
    });

    testWidgets('nothing lights while a node is dragged or the view panned', (
      tester,
    ) async {
      final (h, mouse) = await ready(tester);
      final scene = sceneOf(tester);
      await mouse.moveTo(h.at(0));
      await tester.pump(const Duration(milliseconds: 60));
      // Si preme sul centro e lo si trascina, ben oltre la sosta.
      await mouse.down(h.at(0));
      for (var k = 0; k < 10; k++) {
        await mouse.moveBy(const Offset(8, 0));
        await tester.pump(const Duration(milliseconds: 40));
      }
      await mouse.up();
      await tester.pump(const Duration(milliseconds: 50));
      expect(scene.hoverMaskCount, 0, reason: 'a node drag');

      // Il tasto destro trascinato sposta la vista.
      final right = await tester.startGesture(
        h.at(2),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      for (var k = 0; k < 10; k++) {
        await right.moveBy(const Offset(0, 8));
        await tester.pump(const Duration(milliseconds: 40));
      }
      await right.up();
      await tester.pump(const Duration(milliseconds: 50));
      expect(scene.hoverMaskCount, 0, reason: 'a pan');
    });

    /// The mouse comes from the empty corner and rests on the hub until its
    /// neighbourhood is fully lit.
    Future<void> lightHub(
      WidgetTester tester,
      _Host h,
      TestGesture mouse,
    ) async {
      await mouse.moveTo(h.origin + const Offset(3, 3));
      await tester.pump(const Duration(milliseconds: 300));
      await mouse.moveTo(h.at(0));
      await tester.pump(const Duration(milliseconds: 130));
      await tester.pump(const Duration(milliseconds: 200));
      expect(sceneOf(tester).hoverFocus, 0);
      expect(sceneOf(tester).hoverDim, 1);
    }

    testWidgets('a lit neighbourhood goes out when the view is panned: a '
        'right drag from the hub, or a trackpad pan over it', (tester) async {
      final (h, mouse) = await ready(tester);
      final scene = sceneOf(tester);
      await lightHub(tester, h, mouse);
      final right = await tester.startGesture(
        h.at(0),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      for (var k = 0; k < 4; k++) {
        await right.moveBy(const Offset(0, 8));
        await tester.pump(const Duration(milliseconds: 60));
      }
      expect(scene.hoverFocus, -1, reason: 'out while the right drag pans');
      await right.up();
      await tester.pump(const Duration(milliseconds: 500));

      // Il mouse resta sul centro; due dita sul trackpad spostano la vista.
      await lightHub(tester, h, mouse);
      final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
      await pad.panZoomStart(h.at(0));
      for (var k = 0; k < 4; k++) {
        await pad.panZoomUpdate(h.at(0), pan: Offset(0, 10.0 * (k + 1)));
        await tester.pump(const Duration(milliseconds: 60));
      }
      expect(scene.hoverFocus, -1, reason: 'out while the trackpad pans');
      await pad.panZoomEnd();
      await tester.pump(const Duration(milliseconds: 500));
    });

    testWidgets('dragging the lit hub keeps its neighbourhood; dragging a '
        'neighbour before its own dwell puts it out', (tester) async {
      final (h, mouse) = await ready(tester);
      final scene = sceneOf(tester);
      await lightHub(tester, h, mouse);
      await mouse.down(h.at(0));
      for (var k = 0; k < 4; k++) {
        await mouse.moveBy(const Offset(10, 0));
        await tester.pump(const Duration(milliseconds: 60));
      }
      expect(scene.hoverFocus, 0, reason: 'the dragged node is the lit one');
      expect(scene.hoverDim, 1);
      await mouse.up();
      await tester.pump(const Duration(milliseconds: 50));

      await lightHub(tester, h, mouse);
      // Sul vicino 1, premuto e trascinato prima che la sua sosta finisca.
      await mouse.moveTo(h.at(1));
      await tester.pump(const Duration(milliseconds: 40));
      await mouse.down(h.at(1));
      for (var k = 0; k < 4; k++) {
        await mouse.moveBy(const Offset(10, 0));
        await tester.pump(const Duration(milliseconds: 60));
      }
      expect(scene.hoverFocus, -1, reason: 'another node is dragged');
      await mouse.up();
      await tester.pump(const Duration(milliseconds: 500));
    });

    testWidgets('moving off it, everything comes back', (tester) async {
      final (h, mouse) = await ready(tester);
      final scene = sceneOf(tester);
      await mouse.moveTo(h.at(0));
      await tester.pump(const Duration(milliseconds: 130));
      await tester.pump(const Duration(milliseconds: 200));
      expect(scene.hoverDim, 1);

      // Una sfumatura parte dal frame dopo: il primo, poi 150 ms.
      await mouse.moveTo(h.origin + const Offset(3, 3));
      await tester.pump();
      expect(scene.hoverDim, 1);
      await tester.pump(const Duration(milliseconds: 75));
      expect(scene.hoverDim, inExclusiveRange(0, 1), reason: 'fading back');
      await tester.pump(const Duration(milliseconds: 100));
      expect(scene.hoverDim, 0);
      expect(scene.hoverFocus, -1);

      // Fuori dal canvas, lo stesso.
      await mouse.moveTo(h.at(0));
      await tester.pump(const Duration(milliseconds: 130));
      await tester.pump(const Duration(milliseconds: 200));
      expect(scene.hoverFocus, 0);
      await mouse.moveTo(h.origin - const Offset(20, 20));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(scene.hoverFocus, -1);
    });

    testWidgets('during a search the hover wins at once, then the search is '
        'back at once', (tester) async {
      final (h, mouse) = await ready(
        tester,
        highlighted: Uint8List.fromList([0, 0, 0, 0, 1]),
      );
      final scene = sceneOf(tester);
      await mouse.moveTo(h.at(0));
      await tester.pump(const Duration(milliseconds: 130));
      expect(scene.hoverFocus, 0);
      expect(scene.hoverDim, 1, reason: 'no fade between two masks');

      await mouse.moveTo(h.origin + const Offset(3, 3));
      await tester.pump();
      expect(scene.hoverFocus, -1);
      expect(scene.hoverDim, 0);
      expect(scene.highlighted, [0, 0, 0, 0, 1]);
    });

    testWidgets('with reduced motion it lights at once, without a fade', (
      tester,
    ) async {
      final (h, mouse) = await ready(tester, reduceMotion: true);
      final scene = sceneOf(tester);
      await mouse.moveTo(h.at(0));
      await tester.pump(const Duration(milliseconds: 130));
      expect(scene.hoverDim, 1);
      await mouse.moveTo(h.origin + const Offset(3, 3));
      await tester.pump();
      expect(scene.hoverDim, 0);
    });
  });

  testWidgets('new forces reach the running layout, never equal ones, and '
      'never restart it', (tester) async {
    final h = _Host(tester);
    final data = _chain(3);
    await h.pump(data);
    await h.frame(_line, settled: true);

    // ignore: prefer_const_constructors
    await h.pump(data, layoutParams: ForceLayoutParams());
    expect(h.runner.paramsSet, isEmpty, reason: 'equal forces');

    const wide = ForceLayoutParams(chargeStrength: -90, linkDistance: 60);
    await h.pump(data, layoutParams: wide);
    expect(h.runner.paramsSet, [(wide, warmLayoutAlpha, true)]);
    expect(h.runner.inputs, hasLength(1), reason: 'no new layout');
    expect(h.controller.settled.value, isFalse, reason: 'it moves again');

    await h.pump(data, layoutParams: wide);
    expect(h.runner.paramsSet, hasLength(1));

    // Un grafo nuovo riparte già con le forze nuove: niente setParams.
    const tight = ForceLayoutParams(chargeStrength: -10);
    await h.pump(_chain(4), layoutParams: tight);
    expect(h.runner.inputs, hasLength(2));
    expect(h.runner.inputs.last.params, tight);
    expect(h.runner.paramsSet, hasLength(1));
  });

  testWidgets('with reduced motion new forces resettle unpaced, and the map '
      'jumps once to where they lead', (tester) async {
    final h = _Host(tester);
    final data = _chain(3);
    await h.pump(data, reduceMotion: true);
    await h.frame(_line, settled: true);
    final before = h.at(1);
    const wide = ForceLayoutParams(chargeStrength: -90);
    await h.pump(data, reduceMotion: true, layoutParams: wide);
    expect(h.runner.calls.last, 'params unpaced');
    await h.frame([-300, 40, 0, 0, 300, 0]);
    expect(h.at(1), before, reason: 'held until settled');
    await h.frame([-300, 40, 0, 0, 300, 0], settled: true);
    expect(h.at(1), isNot(before));
  });

  testWidgets('with reduced motion a node drag reheats without pacing', (
    tester,
  ) async {
    final h = _Host(tester);
    await h.pump(_chain(3), reduceMotion: true);
    await h.frame(_line, settled: true);
    final g = await tester.startGesture(h.at(0), kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(20, 0));
    await g.moveBy(const Offset(20, 0));
    await g.up();
    await tester.pump();
    expect(
      h.runner.calls,
      containsAllInOrder(['reheat unpaced', 'pin 0', 'cool', 'unpin 0']),
    );
  });

  testWidgets('a layout that dies is reported; the next graph gets a new '
      'runner', (tester) async {
    final runners = <FakeLayoutRunner>[];
    Future<void> pump(GraphCanvasData data) => tester.pumpWidget(
      ProviderScope(
        overrides: [
          layoutRunnerFactoryProvider.overrideWithValue((_) {
            final r = FakeLayoutRunner();
            runners.add(r);
            return r;
          }),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 600,
              height: 400,
              child: GraphCanvas(data: data, onNodeTap: (_) {}),
            ),
          ),
        ),
      ),
    );
    await pump(_chain(3));
    runners.single.emit(_line);
    await tester.pump();

    runners.single.fail(StateError('graph layout isolate exited'));
    await tester.pump();
    expect(tester.takeException(), isA<StateError>());

    // Il vicinato cambia: un runner nuovo, niente StateError.
    await pump(_chain(4));
    expect(tester.takeException(), isNull);
    expect(runners, hasLength(2));
    expect(runners.last.inputs.single.nodeCount, 4);
    runners.last.emit([-100, 0, 0, 0, 100, 0, 200, 0]);
    await tester.pump();
    expect(find.semantics.byLabel('n3'), findsOne);

    await tester.pumpWidget(const SizedBox());
    expect(runners.last.disposed, isTrue);
  });

  testWidgets('a graph that crosses the isolate threshold gets a runner on '
      'the other thread, and the old one is closed; back inline only below '
      '400 nodes', (tester) async {
    final runners = FakeLayoutRunners();
    final seen = <int>[];
    Future<void> pump(GraphCanvasData data) => tester.pumpWidget(
      ProviderScope(
        overrides: [
          layoutRunnerFactoryProvider.overrideWithValue(runners.call),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 600,
              height: 400,
              child: GraphCanvas(
                data: data,
                onPositions: (p) => seen.add(p.length ~/ 2),
              ),
            ),
          ),
        ),
      ),
    );
    await pump(_chain(400));
    expect(runners.nodeCounts, [400]);

    await pump(_chain(600));
    expect(runners.nodeCounts, [400, 600]);
    expect(runners.created.first.disposed, isTrue);
    expect(
      runners.created.first.inputs,
      hasLength(1),
      reason: 'the closed runner starts nothing more',
    );
    expect(runners.last.inputs.single.nodeCount, 600);

    // Fra 400 e 500 nodi resta dov'è: nessun runner nuovo.
    await pump(_chain(450));
    expect(runners.nodeCounts, [400, 600]);
    expect(runners.last.inputs.map((i) => i.nodeCount), [600, 450]);

    await pump(_chain(390));
    expect(runners.nodeCounts, [400, 600, 390]);
    expect(runners.created[1].disposed, isTrue);
    expect(runners.last.disposed, isFalse);
    expect(runners.last.inputs.single.nodeCount, 390);

    // I frame arrivano dal runner nuovo.
    runners.last.emit([
      for (var i = 0; i < 390; i++) ...[i * 2.0, 0.0],
    ]);
    await tester.pump();
    expect(seen, [390]);

    await tester.pumpWidget(const SizedBox());
    expect(runners.created.every((r) => r.disposed), isTrue);
    expect(tester.takeException(), isNull);
  });

  group('what a click lands on', () {
    /// A hub at the origin, leaf 1 [gap] world units to its right, the
    /// other leaves far away; the view at zoom 2 around the hub.
    Future<_Host> hubAndLeaf(WidgetTester tester, {double gap = 17.5}) async {
      final h = _Host(tester);
      final data = _star(42);
      expect(data.radiusOf(0), 13);
      expect(data.radiusOf(1), 4);
      await h.pump(data);
      final p = <double>[0, 0, gap, 0];
      for (var i = 2; i < 42; i++) {
        p.addAll([-300.0, -200.0 + 10 * i]);
      }
      await h.frame(p, settled: true);
      h.controller.jumpTo(scale: 2, offset: const Offset(300, 200));
      await tester.pump();
      return h;
    }

    testWidgets('inside a hub\'s disc it is the hub, even nearer a leaf', (
      tester,
    ) async {
      final h = await hubAndLeaf(tester);
      final hub = h.at(0);
      // 19 px right of the hub centre: inside its 26 px disc, 16 px from the
      // centre of the leaf (whose disc is 8 px).
      await tester.tapAt(
        hub + const Offset(19, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.tapAt(hub + const Offset(19, 0));
      await tester.tapAt(
        hub + const Offset(-19, 0),
        kind: PointerDeviceKind.mouse,
      );
      expect(h.tapped, [0, 0, 0]);

      // The leaf's own disc, outside the hub's: the leaf.
      await tester.tapAt(h.at(1) + const Offset(4, 0));
      expect(h.tapped.last, 1);
    });

    testWidgets('where two discs overlap, the one painted on top', (
      tester,
    ) async {
      // Leaf 24 px from the hub centre at zoom 2: their discs overlap from
      // 16 to 26 px, and the hub is painted over the leaf.
      final h = await hubAndLeaf(tester, gap: 12);
      await tester.tapAt(
        h.at(0) + const Offset(22, 0),
        kind: PointerDeviceKind.mouse,
      );
      expect(h.tapped, [0]);
      // Past the hub's rim, still on the leaf.
      await tester.tapAt(
        h.at(1) + const Offset(5, 0),
        kind: PointerDeviceKind.mouse,
      );
      expect(h.tapped, [0, 1]);
    });

    testWidgets('a pressed hub drags the hub, not the view', (tester) async {
      final h = await hubAndLeaf(tester);
      final offset = h.controller.offset;
      final g = await tester.startGesture(
        h.at(0) + const Offset(19, 0),
        kind: PointerDeviceKind.mouse,
      );
      await g.moveBy(const Offset(30, 0));
      await g.moveBy(const Offset(30, 0));
      await g.up();
      await tester.pump();
      expect(h.runner.pins.map((p) => p.$1).toSet(), {0});
      expect(h.controller.offset, offset);
    });

    testWidgets('a click on a drawn label opens its node', (tester) async {
      final h = _Host(tester);
      await h.pump(_chain(3, prefix: 'graph_scene_node_'));
      await h.frame(_line);
      expect(h.controller.lastLabelCount, 3);

      // Under node 1, off its disc and its slop, on the text.
      await tester.tapAt(
        h.at(1) + const Offset(40, 17),
        kind: PointerDeviceKind.mouse,
      );
      await tester.tapAt(h.at(2) + const Offset(-40, 17));
      expect(h.tapped, [1, 2]);
    });

    testWidgets('a finger gets a bigger target than the mouse', (tester) async {
      final h = _Host(tester);
      await h.pump(_chain(3));
      await h.frame(_line);
      // 15 px above an end of the chain (disc 8 px + 6 px slop = 14 px for
      // the mouse).
      await tester.tapAt(
        h.at(2) + const Offset(0, -15),
        kind: PointerDeviceKind.mouse,
      );
      expect(h.tapped, isEmpty);
      await tester.tapAt(h.at(2) + const Offset(0, -15));
      expect(h.tapped, [2]);
    });

    for (final (kind, jitter) in [
      (PointerDeviceKind.mouse, 3.0),
      (PointerDeviceKind.mouse, 5.0),
      (PointerDeviceKind.touch, 12.0),
    ]) {
      testWidgets('a ${kind.name} click that moves ${jitter.toInt()} px is '
          'still a click', (tester) async {
        final h = _Host(tester);
        await h.pump(_chain(3));
        await h.frame(_line, settled: true);
        final g = await tester.startGesture(h.at(1), kind: kind);
        await tester.pump(const Duration(milliseconds: 40));
        await g.moveBy(Offset(jitter, 0));
        await tester.pump(const Duration(milliseconds: 40));
        await g.up();
        await tester.pump();

        expect(h.tapped, [1]);
        expect(h.runner.calls, ['start'], reason: 'no reheat, no pin');
        expect(h.controller.autoFit, isTrue);
        expect(findTooltip('Centra'), findsNothing);
      });
    }
  });

  testWidgets('a new selection on a mounted canvas moves the highlight', (
    tester,
  ) async {
    final h = _Host(tester);
    final data = _chain(3);
    await h.pump(data, selected: 0);
    await h.frame(_line);
    Tristate flag(String label) => find.semantics
        .byLabel(label)
        .evaluate()
        .single
        .getSemanticsData()
        .flagsCollection
        .isSelected;
    expect(flag('n0'), Tristate.isTrue);

    // Same data, another file tapped: only the selection changes.
    await h.pump(data, selected: 2);
    expect(flag('n0'), isNot(Tristate.isTrue));
    expect(flag('n2'), Tristate.isTrue);
    final scene =
        (tester.widget<CustomPaint>(_painterFinder).painter
                as GraphCanvasPainter)
            .scene;
    final canvas = TestRecordingCanvas();
    scene.paint(canvas, tester.getSize(find.byType(GraphCanvas)));
    final rings = [
      for (final i in canvas.invocations)
        if (i.invocation.memberName == #drawCircle)
          i.invocation.positionalArguments[0] as Offset,
    ];
    expect(rings, isNotEmpty);
    final at = h.controller.screenOf(2)!;
    for (final c in rings) {
      expect((c - at).distance, lessThan(0.01), reason: '$c, not $at');
    }
  });

  group('a 500-node map on the real layout runner', () {
    // Cinque hub da ~100 archi, il resto appeso a loro e in catena.
    final data = () {
      const n = 500;
      final s = <int>[];
      final t = <int>[];
      for (var i = 5; i < n; i++) {
        s.add(i);
        t.add(i % 5);
        if (i % 7 == 0) {
          s.add(i);
          t.add(i - 1);
        }
      }
      return GraphCanvasData(
        labels: [for (var i = 0; i < n; i++) i < 5 ? 'hub$i' : 'm$i'],
        styles: Uint8List.fromList([
          for (var i = 0; i < n; i++)
            i < 5 ? NodeType.task.index : NodeType.file.index,
        ]),
        palette: GraphNodeStyle.palette,
        edgeSources: Int32List.fromList(s),
        edgeTargets: Int32List.fromList(t),
      );
    }();
    const view = Size(1000, 700);

    Future<GraphCanvasController> mount(
      WidgetTester tester, {
      int? selected,
      bool reduceMotion = false,
      GraphCanvasController? controller,
    }) async {
      tester.view
        ..physicalSize = const Size(1200, 800)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = controller ?? GraphCanvasController();
      if (controller == null) addTearDown(c.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(disableAnimations: reduceMotion),
                child: Scaffold(
                  body: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox.fromSize(
                      size: view,
                      child: GraphCanvas(
                        data: data,
                        controller: c,
                        selectedNode: selected,
                        onNodeTap: (_) {},
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      return c;
    }

    Future<void> settle(WidgetTester tester, GraphCanvasController c) async {
      for (var i = 0; i < 400 && !c.settled.value; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(c.settled.value, isTrue);
      await tester.pump();
    }

    testWidgets('settles inside the view, labels capped, hubs announced '
        'first, and the selection follows', (tester) async {
      final c = await mount(tester);
      expect(c.settled.value, isFalse, reason: 'it takes several frames');
      await settle(tester, c);

      for (var i = 0; i < data.nodeCount; i++) {
        final at = c.screenOf(i)!;
        expect(at.dx.isFinite && at.dy.isFinite, isTrue, reason: 'node $i');
        expect(at.dx, inInclusiveRange(0, view.width), reason: 'node $i');
        expect(at.dy, inInclusiveRange(0, view.height), reason: 'node $i');
      }
      expect(c.lastLabelCount, lessThanOrEqualTo(GraphScene.maxLabels));
      final announced = find.semantics
          .byPredicate(
            (n) => n.label.startsWith('m') || n.label.startsWith('hub'),
          )
          .evaluate()
          .length;
      expect(announced, GraphScene.maxLabels);
      for (var h = 0; h < 5; h++) {
        expect(find.semantics.byLabel('hub$h'), findsOne);
      }

      Tristate flag(String label) => find.semantics
          .byLabel(label)
          .evaluate()
          .single
          .getSemanticsData()
          .flagsCollection
          .isSelected;
      await mount(tester, selected: 321, controller: c);
      expect(flag('m321'), Tristate.isTrue);
      await mount(tester, selected: 2, controller: c);
      expect(flag('hub2'), Tristate.isTrue);
      for (final m in find.semantics.byLabel('m321').evaluate()) {
        expect(
          m.getSemanticsData().flagsCollection.isSelected,
          isNot(Tristate.isTrue),
        );
      }
    });

    testWidgets('with reduced motion it shows once the real layout settled', (
      tester,
    ) async {
      final c = await mount(tester, reduceMotion: true);
      expect(find.text('Calcolo le posizioni…'), findsOne);
      expect(find.semantics.byLabel('hub0'), findsNothing);
      await settle(tester, c);
      expect(find.text('Calcolo le posizioni…'), findsNothing);
      expect(find.semantics.byLabel('hub0'), findsOne);
    });
  });

  group('keyboard, focus and semantics', () {
    /// The canvas in a 600×400 box under app shortcuts for Esc and Ctrl+=.
    Future<_Host> host(WidgetTester tester, {List<String>? shortcuts}) async {
      final h = _Host(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            layoutRunnerFactoryProvider.overrideWithValue(h.runners.call),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.escape): () =>
                      shortcuts?.add('esc'),
                  const SingleActivator(
                    LogicalKeyboardKey.equal,
                    control: true,
                  ): () =>
                      shortcuts?.add('ctrl+='),
                },
                child: Center(
                  child: SizedBox(
                    width: 600,
                    height: 400,
                    child: GraphCanvas(
                      data: _chain(3),
                      controller: h.controller,
                      onNodeTap: h.tapped.add,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await h.frame(_line, settled: true);
      return h;
    }

    /// Focuses the canvas with a click on empty space.
    Future<void> focus(WidgetTester tester, _Host h) async {
      await tester.tapAt(
        h.origin + const Offset(300, 380),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
    }

    /// The world point at the middle of the 600×400 view.
    Offset middle(_Host h) =>
        (const Offset(300, 200) - h.controller.offset) / h.controller.scale;

    Future<void> press(
      WidgetTester tester,
      LogicalKeyboardKey key, {
      String? character,
      bool shift = false,
    }) async {
      // Il + della tastiera italiana sta dove la US ha la ].
      final physical = key == LogicalKeyboardKey.add
          ? PhysicalKeyboardKey.bracketRight
          : null;
      if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(
        key,
        character: character,
        physicalKey: physical,
      );
      await tester.sendKeyUpEvent(key, physicalKey: physical);
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
    }

    testWidgets('+ and - zoom by 1.25 around the middle, with or without '
        'Shift; 0 fits again', (tester) async {
      final h = await host(tester);
      await focus(tester, h);
      final scale = h.controller.scale;
      final centre = middle(h);

      // Tastiera italiana: il + ha il suo tasto.
      await press(tester, LogicalKeyboardKey.add, character: '+');
      expect(h.controller.scale, closeTo(scale * 1.25, 1e-6));
      expect(middle(h).dx, closeTo(centre.dx, 1e-3));
      expect(middle(h).dy, closeTo(centre.dy, 1e-3));
      expect(h.controller.autoFit, isFalse);
      // Tastiera US: il + è Maiusc+=.
      await press(
        tester,
        LogicalKeyboardKey.equal,
        character: '+',
        shift: true,
      );
      expect(h.controller.scale, closeTo(scale * 1.25 * 1.25, 1e-6));
      await press(tester, LogicalKeyboardKey.minus, character: '-');
      expect(h.controller.scale, closeTo(scale * 1.25, 1e-6));
      expect(findTooltip('Centra'), findsOne);

      await press(tester, LogicalKeyboardKey.digit0, character: '0');
      expect(h.controller.autoFit, isTrue);
      expect(h.controller.scale, closeTo(scale, 1e-6));
      expect(
        find.semantics.byLabel('Grafo, 3 nodi').evaluate().single.value,
        'zoom ${(scale * 100).round()}%',
        reason: 'the value follows the fit at once',
      );
    });

    testWidgets('the numeric keypad zooms and fits too', (tester) async {
      final h = await host(tester);
      await focus(tester, h);
      final scale = h.controller.scale;
      await press(tester, LogicalKeyboardKey.numpadAdd);
      expect(h.controller.scale, closeTo(scale * 1.25, 1e-6));
      await press(tester, LogicalKeyboardKey.numpadSubtract);
      await press(tester, LogicalKeyboardKey.numpadSubtract);
      expect(h.controller.scale, closeTo(scale / 1.25, 1e-6));
      await press(tester, LogicalKeyboardKey.numpad0);
      expect(h.controller.autoFit, isTrue);
    });

    testWidgets('arrows pan by 64 px, 256 with Shift', (tester) async {
      final h = await host(tester);
      await focus(tester, h);
      final start = h.controller.offset;
      final scale = h.controller.scale;

      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(h.controller.offset - start, const Offset(64, 0));
      await press(tester, LogicalKeyboardKey.arrowUp, shift: true);
      expect(h.controller.offset - start, const Offset(64, 256));
      await press(tester, LogicalKeyboardKey.arrowRight);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(h.controller.offset - start, const Offset(0, 192));
      expect(h.controller.scale, scale);
      expect(h.controller.autoFit, isFalse);
    });

    testWidgets('Esc and Ctrl+= go on to the app\'s shortcuts', (tester) async {
      final shortcuts = <String>[];
      final h = await host(tester, shortcuts: shortcuts);
      await focus(tester, h);
      final scale = h.controller.scale;

      await press(tester, LogicalKeyboardKey.escape);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.equal, character: '=');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.equal);
      // Ctrl con un + vero: resta una scorciatoia dell'app.
      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.add,
        character: '+',
        physicalKey: PhysicalKeyboardKey.bracketRight,
      );
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.add,
        physicalKey: PhysicalKeyboardKey.bracketRight,
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();

      expect(shortcuts, ['esc', 'ctrl+=']);
      expect(h.controller.scale, scale);
      expect(h.controller.autoFit, isTrue);
    });

    testWidgets('the canvas is an adjustable zoom for a screen reader', (
      tester,
    ) async {
      final h = await host(tester);
      h.controller.jumpTo(scale: 1, offset: const Offset(300, 200));
      await tester.pump();

      final canvas = find.semantics.byLabel('Grafo, 3 nodi');
      expect(canvas, findsOne);
      final data = canvas.evaluate().single.getSemanticsData();
      expect(data.value, 'zoom 100%');
      expect(data.increasedValue, 'zoom 125%');
      expect(data.decreasedValue, 'zoom 80%');
      expect(data.hasAction(SemanticsAction.increase), isTrue);
      expect(data.hasAction(SemanticsAction.decrease), isTrue);

      tester.semantics.performAction(canvas, SemanticsAction.increase);
      await tester.pump();
      expect(h.controller.scale, closeTo(1.25, 1e-6));
      expect(
        find.semantics.byLabel('Grafo, 3 nodi').evaluate().single.value,
        'zoom 125%',
      );
      tester.semantics.performAction(
        find.semantics.byLabel('Grafo, 3 nodi'),
        SemanticsAction.decrease,
      );
      await tester.pump();
      expect(h.controller.scale, closeTo(1, 1e-6));
      // I nodi restano raggiungibili sotto il canvas.
      expect(find.semantics.byLabel('n1'), findsOne);
    });

    testWidgets('a click takes the focus and shows a 2 px accent ring', (
      tester,
    ) async {
      final h = await host(tester);
      Finder ring() => find.byKey(const ValueKey('graph.focusRing'));
      expect(ring(), findsNothing);

      await focus(tester, h);
      expect(ring(), findsOne);
      final box = tester.widget<DecoratedBox>(ring());
      final border = (box.decoration as BoxDecoration).border! as Border;
      expect(border.top.width, 2);
      expect(border.top.color, HudTheme.accent);
      expect(tester.getRect(ring()), tester.getRect(find.byType(GraphCanvas)));

      FocusManager.instance.primaryFocus?.unfocus();
      // Il fuoco passa dopo un frame, il bordo sparisce al successivo.
      await tester.pump();
      await tester.pump();
      expect(ring(), findsNothing);
    });

    testWidgets('centreOn brings a node to the middle, at least at minScale', (
      tester,
    ) async {
      final h = await host(tester);
      h.controller.jumpTo(scale: 0.4, offset: const Offset(10, 10));
      await tester.pump();

      h.controller.centreOn(2, minScale: 1);
      await tester.pump();
      expect(h.controller.scale, closeTo(1, 1e-6));
      expect(h.at(2).dx, closeTo(h.origin.dx + 300, 1e-3));
      expect(h.at(2).dy, closeTo(h.origin.dy + 200, 1e-3));

      // Più vicino di minScale: la scala resta.
      h.controller.jumpTo(scale: 3, offset: Offset.zero);
      h.controller.centreOn(0, minScale: 1);
      await tester.pump();
      expect(h.controller.scale, 3);
      expect(h.at(0).dx, closeTo(h.origin.dx + 300, 1e-3));

      h.controller.zoomBy(2);
      await tester.pump();
      expect(h.controller.scale, 6);
      expect(h.at(0).dx, closeTo(h.origin.dx + 300, 1e-3));
    });
  });

  testWidgets('a filter that hides the hovered node drops the hover', (
    tester,
  ) async {
    final h = _Host(tester);
    final data = _chain(3);
    await h.pump(data, selected: 2);
    await h.frame(_line);
    final scene =
        tester.widget<CustomPaint>(_painterFinder).painter
            as GraphCanvasPainter;

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: h.at(0));
    await mouse.moveTo(h.at(0) + const Offset(1, 0));
    await tester.pump();
    expect(scene.scene.hovered, 0);

    await h.pump(data, selected: 2, hidden: Uint8List.fromList([1, 0, 0]));
    expect(scene.scene.hovered, -1);
    final region = tester
        .widgetList<MouseRegion>(
          find.descendant(
            of: find.byType(GraphCanvas),
            matching: find.byType(MouseRegion),
          ),
        )
        .first;
    expect(region.cursor, SystemMouseCursors.basic);
  });

  group('acting on a node: pointer, keyboard, screen reader', () {
    /// The menu's entries, top to bottom.
    List<String> menu(WidgetTester tester) {
      final items = find.byWidgetPredicate((w) => w is PopupMenuItem<String>);
      final found = items.evaluate().toList()
        ..sort(
          (a, b) => tester
              .getTopLeft(find.byWidget(a.widget))
              .dy
              .compareTo(tester.getTopLeft(find.byWidget(b.widget)).dy),
        );
      return [
        for (final e in found) (e.widget as PopupMenuItem<String>).value!,
      ];
    }

    Future<void> closeMenu(WidgetTester tester) async {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(menu(tester), isEmpty);
    }

    testWidgets('a right click on a node opens a menu of the actions that '
        'apply to it, the primary first; it selects nothing', (tester) async {
      final h = _Host(tester);
      await h.pump(_chain(3), nodeActions: h.actions);
      await h.frame(_line, settled: true);

      await tester.tapAt(
        h.at(2),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(menu(tester), ['open']);
      await tester.tap(find.text('Apri'));
      await tester.pumpAndSettle();
      expect(h.ran, ['open 2']);

      await tester.tapAt(
        h.at(1),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(menu(tester), ['open', 'only1']);
      await tester.tap(find.text('Solo uno'));
      await tester.pumpAndSettle();
      expect(h.ran, ['open 2', 'only1 1']);
      expect(h.tapped, isEmpty, reason: 'a right click selects nothing');

      // Sul vuoto, nessun menu.
      await tester.tapAt(
        h.origin + const Offset(300, 350),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(menu(tester), isEmpty);
    });

    testWidgets('without actions a right click opens no menu', (tester) async {
      final h = _Host(tester);
      await h.pump(_chain(3));
      await h.frame(_line, settled: true);
      await tester.tapAt(
        h.at(1),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(menu(tester), isEmpty);
      expect(h.tapped, isEmpty);
    });

    testWidgets('a finger held still for 600 ms opens the menu when lifted; '
        'held and then moved, it drags the node and opens nothing', (
      tester,
    ) async {
      final h = _Host(tester);
      await h.pump(_chain(3), nodeActions: h.actions);
      await h.frame(_line, settled: true);

      final hold = await tester.startGesture(h.at(1));
      await tester.pump(const Duration(milliseconds: 600));
      expect(menu(tester), isEmpty, reason: 'nothing before the finger lifts');
      await hold.up();
      await tester.pumpAndSettle();
      expect(menu(tester), ['open', 'only1']);
      expect(h.tapped, isEmpty, reason: 'a long press is not a tap');
      await closeMenu(tester);

      final drag = await tester.startGesture(h.at(1));
      await tester.pump(const Duration(milliseconds: 600));
      await drag.moveBy(const Offset(30, 0));
      await drag.moveBy(const Offset(30, 0));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(menu(tester), isEmpty);
      expect(h.runner.pins.map((p) => p.$1).toSet(), {1});
      expect(h.tapped, isEmpty);

      // Un tocco breve resta un tocco.
      await tester.tapAt(h.at(2));
      await tester.pumpAndSettle();
      expect(h.tapped, [2]);
      expect(menu(tester), isEmpty);
    });

    testWidgets('a double click opens the node, each click still selects '
        'it; two clicks too far apart in time or on two nodes do not', (
      tester,
    ) async {
      final h = _Host(tester);
      await h.pump(_chain(3), canOpen: true);
      await h.frame(_line, settled: true);

      await tester.tapAt(h.at(1), kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(h.at(1), kind: PointerDeviceKind.mouse);
      expect(h.tapped, [1, 1]);
      expect(h.opened, [1]);

      await tester.pump(const Duration(milliseconds: 500));
      await tester.tapAt(h.at(2), kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tapAt(h.at(2), kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(h.at(0), kind: PointerDeviceKind.mouse);
      expect(h.opened, [1]);
      await tester.pump(const Duration(milliseconds: 500));
    });

    /// A canvas whose selection brings up a bar along the bottom, an inset,
    /// as the screens do: the fit recentres the map above it. Laid out on
    /// [_line], nothing selected.
    Future<
      (FakeLayoutRunner, GraphCanvasController, List<int>, int? Function())
    >
    insetOnSelection(WidgetTester tester) async {
      final runners = FakeLayoutRunners();
      final controller = GraphCanvasController();
      final opened = <int>[];
      int? selected;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            layoutRunnerFactoryProvider.overrideWithValue(runners.call),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 600,
                  height: 400,
                  child: StatefulBuilder(
                    builder: (context, setState) => GraphCanvas(
                      data: _chain(3),
                      controller: controller,
                      selectedNode: selected,
                      viewInsets: EdgeInsets.only(
                        bottom: selected == null ? 0 : 120,
                      ),
                      onNodeTap: (node) => setState(() => selected = node),
                      onNodeOpen: opened.add,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      runners.last.emit(_line, settled: true);
      await tester.pump();
      return (runners.last, controller, opened, () => selected);
    }

    testWidgets('a double click opens the node of its first click, though the '
        'fit moved the map under the still mouse; a click elsewhere does not '
        'count', (tester) async {
      final (_, controller, opened, selected) = await insetOnSelection(tester);
      final origin = tester.getTopLeft(find.byType(GraphCanvas));
      final first = origin + controller.screenOf(1)!;

      await tester.tapAt(first, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 100));
      expect(selected(), 1);
      expect(controller.autoFit, isTrue);
      expect(
        (origin + controller.screenOf(1)! - first).distance,
        greaterThan(20),
        reason: 'the map moved under the mouse',
      );
      await tester.tapAt(first, kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(opened, [1]);

      // Un clic lontano dal primo, dentro la finestra, è un clic nuovo.
      await tester.pump(const Duration(milliseconds: 500));
      final at2 = origin + controller.screenOf(2)!;
      await tester.tapAt(at2, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(
        origin + controller.screenOf(0)!,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      expect(opened, [1]);
      expect(selected(), 0);
      await tester.pump(const Duration(milliseconds: 500));
    });

    testWidgets('the second press of a double click that goes on to drag '
        'drags what is under it: from empty space, the view', (tester) async {
      final (runner, controller, opened, _) = await insetOnSelection(tester);
      final origin = tester.getTopLeft(find.byType(GraphCanvas));
      final first = origin + controller.screenOf(1)!;
      await tester.tapAt(first, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 100));
      expect(controller.autoFit, isTrue);

      final drag = await tester.startGesture(
        first,
        kind: PointerDeviceKind.mouse,
      );
      for (var k = 0; k < 4; k++) {
        await drag.moveBy(const Offset(15, 0));
        await tester.pump();
      }
      await drag.up();
      await tester.pump();
      expect(runner.pins, isEmpty, reason: 'no node under the press');
      expect(controller.autoFit, isFalse, reason: 'the view was panned');
      expect(opened, isEmpty);
      await tester.pump(const Duration(milliseconds: 500));
    });

    testWidgets('a double click runs the primary action when there is one', (
      tester,
    ) async {
      final h = _Host(tester);
      await h.pump(_chain(3), nodeActions: h.actions, canOpen: true);
      await h.frame(_line, settled: true);
      await tester.tapAt(h.at(0), kind: PointerDeviceKind.mouse);
      await tester.tapAt(h.at(0), kind: PointerDeviceKind.mouse);
      expect(h.ran, ['open 0']);
      expect(h.opened, isEmpty);
      await tester.pump(const Duration(milliseconds: 500));
    });

    Future<void> focusCanvas(WidgetTester tester, _Host h) async {
      await tester.tapAt(
        h.origin + const Offset(300, 380),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 500));
    }

    testWidgets('Enter opens the selected node; nothing is selected, '
        'nothing opens', (tester) async {
      final h = _Host(tester);
      await h.pump(_chain(3), canOpen: true);
      await h.frame(_line, settled: true);
      await focusCanvas(tester, h);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(h.opened, isEmpty);

      await h.pump(_chain(3), selected: 2, canOpen: true);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(h.opened, [2]);
      await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
      await tester.pump();
      expect(h.opened, [2, 2]);
    });

    testWidgets('holding Enter opens the selected node once', (tester) async {
      final h = _Host(tester);
      await h.pump(_chain(3), selected: 2, canOpen: true);
      await h.frame(_line, settled: true);
      await focusCanvas(tester, h);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      for (var k = 0; k < 3; k++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(h.opened, [2]);
    });

    testWidgets('a mouse held still on a node is a click: only a finger opens '
        'the menu by holding', (tester) async {
      final h = _Host(tester);
      await h.pump(_chain(3), nodeActions: h.actions);
      await h.frame(_line, settled: true);
      final hold = await tester.startGesture(
        h.at(1),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 600));
      await hold.up();
      await tester.pumpAndSettle();
      expect(h.tapped, [1]);
      expect(menu(tester), isEmpty);
    });

    testWidgets('a menu that outlived its graph, or an action that no longer '
        'applies, runs nothing', (tester) async {
      final h = _Host(tester);
      await h.pump(_chain(3), nodeActions: h.actions);
      await h.frame(_line, settled: true);
      Future<void> rightClick(int node) async {
        await tester.tapAt(
          h.at(node),
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
      }

      // Il grafo cambia mentre il menu è aperto: quell'indice non è più
      // quel nodo.
      await rightClick(1);
      expect(menu(tester), ['open', 'only1']);
      await h.pump(_chain(4, prefix: 'm'), nodeActions: h.actions);
      await tester.pump();
      await tester.tap(find.text('Apri'));
      await tester.pumpAndSettle();
      expect(h.ran, isEmpty);

      // Le azioni cambiano mentre il menu è aperto: «Solo uno» non vale più
      // per 1.
      await h.pump(_chain(3), nodeActions: h.actions);
      await h.frame(_line, settled: true);
      await rightClick(1);
      expect(menu(tester), ['open', 'only1']);
      await h.pump(
        _chain(3),
        nodeActions: [
          GraphNodeAction(
            id: 'only1',
            label: 'Solo uno',
            icon: AppIcons.info,
            appliesTo: (node) => node == 2,
            run: (node) => h.ran.add('only1 $node'),
          ),
          h.actions.last,
        ],
      );
      await tester.pump();
      await tester.tap(find.text('Solo uno'));
      await tester.pumpAndSettle();
      expect(h.ran, isEmpty);
    });

    testWidgets('with actions, Enter runs the primary one; Shift+F10 and the '
        'Menu key open the selected node\'s menu', (tester) async {
      final h = _Host(tester);
      await h.pump(_chain(3), selected: 1, nodeActions: h.actions);
      await h.frame(_line, settled: true);
      await focusCanvas(tester, h);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(h.ran, ['open 1']);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(menu(tester), ['open', 'only1']);
      await closeMenu(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(menu(tester), ['open', 'only1']);
      await tester.tap(find.text('Solo uno'));
      await tester.pumpAndSettle();
      expect(h.ran, ['open 1', 'only1 1']);

      // F10 da solo non è il menu.
      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.pumpAndSettle();
      expect(menu(tester), isEmpty);
    });

    testWidgets('every action that applies is a custom semantics action of '
        'its node, and runs on it', (tester) async {
      final h = _Host(tester);
      await h.pump(_chain(3), nodeActions: h.actions);
      await h.frame(_line, settled: true);

      int id(String label) => CustomSemanticsAction.getIdentifier(
        CustomSemanticsAction(label: label),
      );
      List<int> actionsOf(String node) =>
          find.semantics
              .byLabel(node)
              .evaluate()
              .single
              .getSemanticsData()
              .customSemanticsActionIds ??
          const [];

      expect(actionsOf('n1'), containsAll([id('Apri'), id('Solo uno')]));
      expect(actionsOf('n2'), [id('Apri')]);

      tester.semantics.customAction(
        find.semantics.byLabel('n1'),
        const CustomSemanticsAction(label: 'Solo uno'),
      );
      tester.semantics.customAction(
        find.semantics.byLabel('n2'),
        const CustomSemanticsAction(label: 'Apri'),
      );
      expect(h.ran, ['only1 1', 'open 2']);
    });
  });
}
