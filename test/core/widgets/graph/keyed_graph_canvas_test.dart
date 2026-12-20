import 'dart:typed_data';
import 'dart:ui' show Tristate;

import 'package:brainiac_plus/core/graph/layout_runner.dart';
import 'package:brainiac_plus/core/graph/layout_runner_provider.dart';
import 'package:brainiac_plus/core/theme/graph_node_style.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_canvas.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_scene.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_view_model.dart';
import 'package:brainiac_plus/core/widgets/graph/keyed_graph_canvas.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_layout_runner.dart';

/// A view of [keys] labelled `L-<key>`, with [edges] between keys.
GraphViewModel _model(
  List<String> keys, {
  List<(String, String)> edges = const [],
  String prefix = 'L-',
  int style = 0,
  String? spoken,
}) {
  final index = {for (var i = 0; i < keys.length; i++) keys[i]: i};
  return GraphViewModel(
    keys: keys,
    labels: [for (final k in keys) '$prefix$k'],
    semanticLabels: spoken == null ? null : [for (final k in keys) '$spoken$k'],
    styles: Uint8List.fromList(List.filled(keys.length, style)),
    palette: GraphNodeStyle.palette,
    edgeSources: Int32List.fromList([for (final (a, _) in edges) index[a]!]),
    edgeTargets: Int32List.fromList([for (final (_, b) in edges) index[b]!]),
  );
}

List<double> _nan(int n) => List.filled(n, double.nan);

/// Compares start positions NaN for NaN.
Matcher _positions(List<double> expected) => predicate<Float32List?>((p) {
  if (p == null || p.length != expected.length) return false;
  for (var i = 0; i < p.length; i++) {
    final e = expected[i];
    if (e.isNaN ? !p[i].isNaN : p[i] != e) return false;
  }
  return true;
}, 'start positions $expected');

class _Host {
  _Host(this.tester);
  final WidgetTester tester;
  final runners = FakeLayoutRunners();
  final controller = KeyedGraphController();

  /// The runner the canvas uses now.
  FakeLayoutRunner get runner => runners.last;
  final tapped = <int>[];

  /// The last model pumped.
  late GraphViewModel model;

  Future<void> pump(
    GraphViewModel model, {
    GraphCarry? carry,
    Map<String, Offset>? seed,
    String? selected,
    bool forceWarm = false,
  }) {
    this.model = model;
    return tester.pumpWidget(
      ProviderScope(
        overrides: [
          layoutRunnerFactoryProvider.overrideWithValue(runners.call),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 600,
              height: 400,
              child: KeyedGraphCanvas(
                model: model,
                carry: carry,
                seed: seed,
                selectedKey: selected,
                onNodeTap: tapped.add,
                controller: controller,
                forceWarm: forceWarm,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Where the node of [key] is on screen, in global coordinates.
  Offset at(String key) =>
      tester.getTopLeft(find.byType(GraphCanvas)) +
      controller.screenOf(model.indexOf(key)!)!;

  GraphScene get scene =>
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

  /// The runner's calls since its last start, that one included.
  List<String> get sinceStart {
    final calls = runner.calls;
    return calls.sublist(calls.lastIndexOf('start'));
  }

  Future<void> frame(List<double> positions) async {
    runner.emit(positions);
    await tester.pump();
  }

  Float32List? get lastStart => runner.inputs.last.initialPositions;

  GraphCanvas get canvas =>
      tester.widget<GraphCanvas>(find.byType(GraphCanvas));
}

void main() {
  group('GraphViewModel', () {
    test('keeps the caller\'s node order and sorts the edges', () {
      final m = _model(
        ['z', 'a', 'm'],
        edges: [('m', 'z'), ('z', 'a'), ('m', 'a'), ('z', 'm'), ('z', 'a')],
      );
      expect(m.keys, ['z', 'a', 'm']);
      expect(m.labels, ['L-z', 'L-a', 'L-m']);
      // (sorgente, destinazione), i duplicati restano: tirano due volte.
      expect(m.edgeSources, [0, 0, 0, 2, 2]);
      expect(m.edgeTargets, [1, 1, 2, 0, 1]);
      expect(m.indexOf('m'), 2);
      expect(m.indexOf('nope'), isNull);
      expect(m.indexOf(null), isNull);
    });

    test('edge direction and weight follow their edges into the sorted '
        'order, and reach the canvas', () {
      GraphViewModel make(List<int> directed) => GraphViewModel(
        keys: const ['z', 'a', 'm'],
        labels: const ['z', 'a', 'm'],
        styles: Uint8List(3),
        palette: GraphNodeStyle.palette,
        edgeSources: Int32List.fromList([2, 0, 2]),
        edgeTargets: Int32List.fromList([0, 1, 1]),
        edgeDirected: Uint8List.fromList(directed),
        edgeWeightClass: Uint8List.fromList([0, 1, 2]),
      );
      final m = make([1, 2, 3]);
      // (0,1) era il secondo, (2,0) il primo, (2,1) il terzo.
      expect(m.edgeSources, [0, 2, 2]);
      expect(m.edgeTargets, [1, 0, 1]);
      expect(m.edgeDirected, [2, 1, 3]);
      expect(m.edgeWeightClass, [1, 0, 2]);
      expect(m.canvasData.edgeDirected, [2, 1, 3]);
      expect(m.canvasData.edgeWeightClass, [1, 0, 2]);

      final turned = make([2, 2, 3]);
      expect(turned.sameGraph(m), isTrue, reason: 'the layout still fits');
      expect(turned.sameContent(m), isFalse, reason: 'another arrow');
      expect(make([1, 2, 3]).sameContent(m), isTrue);

      // Solo le etichette fissate cambiano (un ricaricamento ha spostato il
      // rango): la scena deve fissare le nuove.
      GraphViewModel pinned(List<int> pins) => GraphViewModel(
        keys: const ['z', 'a', 'm'],
        labels: const ['z', 'a', 'm'],
        styles: Uint8List(3),
        palette: GraphNodeStyle.palette,
        edgeSources: Int32List(0),
        edgeTargets: Int32List(0),
        rank: Int32List.fromList([3, 2, 1]),
        labelPinned: Uint8List.fromList(pins),
      );
      expect(pinned([1, 0, 0]).sameContent(pinned([1, 0, 0])), isTrue);
      expect(pinned([1, 0, 0]).sameContent(pinned([0, 1, 0])), isFalse);
      expect(
        () => GraphViewModel(
          keys: const ['a', 'b'],
          labels: const ['a', 'b'],
          styles: Uint8List(2),
          palette: GraphNodeStyle.palette,
          edgeSources: Int32List.fromList([0]),
          edgeTargets: Int32List.fromList([1]),
          edgeDirected: Uint8List(2),
        ),
        throwsArgumentError,
      );
    });

    test('rejects duplicate keys, short columns and edges out of range', () {
      expect(() => _model(['a', 'a']), throwsArgumentError);
      expect(
        () => GraphViewModel(
          keys: const ['a', 'b'],
          labels: const ['a'],
          styles: Uint8List(2),
          palette: GraphNodeStyle.palette,
          edgeSources: Int32List(0),
          edgeTargets: Int32List(0),
        ),
        throwsArgumentError,
      );
      expect(
        () => GraphViewModel(
          keys: const ['a'],
          labels: const ['a'],
          styles: Uint8List(1),
          palette: GraphNodeStyle.palette,
          edgeSources: Int32List.fromList([0]),
          edgeTargets: Int32List.fromList([1]),
        ),
        throwsArgumentError,
      );
    });

    test('tells a new graph from new labels from the same content', () {
      final a = _model(['a', 'b'], edges: [('a', 'b')]);
      final same = _model(['a', 'b'], edges: [('a', 'b')]);
      final relabelled = _model(['a', 'b'], edges: [('a', 'b')], prefix: 'K-');
      final restyled = _model(['a', 'b'], edges: [('a', 'b')], style: 1);
      final rewired = _model(['a', 'b']);
      final rekeyed = _model(['a', 'c'], edges: [('a', 'c')]);

      expect(a.sameContent(same), isTrue);
      expect(a.sameContent(relabelled), isFalse);
      expect(a.sameContent(restyled), isFalse);
      // Solo l'etichetta parlata cambia (una run ha preso il suo esito): lo
      // screen reader deve sentire la nuova.
      final heard = _model(['a', 'b'], edges: [('a', 'b')], spoken: 'run ');
      final reheard = _model(['a', 'b'], edges: [('a', 'b')], spoken: 'file ');
      expect(heard.sameContent(reheard), isFalse);
      expect(heard.sameContent(a), isFalse);
      expect(
        heard.sameContent(
          _model(['a', 'b'], edges: [('a', 'b')], spoken: 'run '),
        ),
        isTrue,
      );
      expect(a.sameGraph(relabelled), isTrue);
      expect(a.sameGraph(restyled), isTrue);
      expect(a.sameGraph(rewired), isFalse);
      expect(a.sameGraph(rekeyed), isFalse);
      expect(a.canvasData.labels, ['L-a', 'L-b']);
      expect(identical(a.canvasData, a.canvasData), isTrue);
    });
  });

  group('carryByKey', () {
    test('common keys keep their place exactly, the new ones are NaN', () {
      final out = carryByKey(
        const ['a', 'b', 'c'],
        Float32List.fromList([1, 2, 3, 4, 5, 6]),
        const ['c', 'x', 'a'],
      );
      expect(out, _positions([5, 6, double.nan, double.nan, 1, 2]));
    });
  });

  group('warmStartAlpha', () {
    test('0.3 once at least half the nodes have a place, else 1', () {
      Float32List p(List<double> v) => Float32List.fromList(v);
      expect(warmStartAlpha(null), 1);
      expect(warmStartAlpha(Float32List(0)), 1);
      expect(warmStartAlpha(p(_nan(6))), 1);
      expect(warmStartAlpha(p([1, 2, ..._nan(4)])), 1, reason: '1 of 3');
      expect(warmStartAlpha(p([1, 2, 3, 4, ..._nan(4)])), 0.3, reason: '2/4');
      expect(warmStartAlpha(p([1, 2, 3, 4])), 0.3);
      // Una coppia a metà non è una posizione.
      expect(warmStartAlpha(p([1, double.nan, 3, double.nan])), 1);
    });
  });

  group('KeyedGraphCanvas', () {
    testWidgets('new keys start from the positions remembered for them, NaN '
        'for the rest', (tester) async {
      final h = _Host(tester);
      await h.pump(_model(['a', 'b'], edges: [('a', 'b')]));
      expect(h.runner.inputs.single.initialPositions, isNull);
      await h.frame([1, 2, 3, 4]);

      await h.pump(_model(['a', 'b', 'c'], edges: [('a', 'b'), ('b', 'c')]));
      expect(h.runner.inputs, hasLength(2));
      expect(h.lastStart, _positions([1, 2, 3, 4, double.nan, double.nan]));

      // Un giro altrove e ritorno: le posizioni tornano dalla memoria.
      await h.pump(_model(['x', 'y'], edges: [('x', 'y')]));
      expect(h.lastStart, _positions(_nan(4)));
      await h.frame([50, 60, 70, 80]);
      await h.pump(_model(['b', 'y'], edges: [('b', 'y')]));
      expect(h.lastStart, _positions([3, 4, 70, 80]));
    });

    testWidgets('the same keys and edges never start the layout again', (
      tester,
    ) async {
      final h = _Host(tester);
      final m = _model(['a', 'b'], edges: [('a', 'b')]);
      await h.pump(m);
      await h.frame([1, 2, 3, 4]);
      final start = h.canvas.initialPositions;

      await h.pump(m);
      // Altre etichette e altri stili: il canvas le scambia, il layout resta.
      await h.pump(_model(['a', 'b'], edges: [('a', 'b')], prefix: 'K-'));
      await h.pump(
        _model(['a', 'b'], edges: [('a', 'b')], prefix: 'K-', style: 2),
      );
      expect(h.runner.inputs, hasLength(1));
      expect(h.canvas.initialPositions, same(start));
      expect(find.semantics.byLabel('K-a'), findsOne);
    });

    testWidgets('a model rebuilt from equal input changes nothing', (
      tester,
    ) async {
      final h = _Host(tester);
      await h.pump(_model(['a', 'b', 'c'], edges: [('a', 'b'), ('c', 'b')]));
      await h.frame([1, 2, 3, 4, 5, 6]);
      final data = h.canvas.data;

      // Stessi archi in un altro ordine: il modello li ordina.
      await h.pump(_model(['a', 'b', 'c'], edges: [('c', 'b'), ('a', 'b')]));
      expect(h.runner.inputs, hasLength(1));
      expect(h.canvas.data, same(data), reason: 'not even a relabel');
    });

    testWidgets('a carry passed in gets the old keys, positions and new '
        'keys, and its result is used; the memory fills what it left NaN', (
      tester,
    ) async {
      final h = _Host(tester);
      final seen = <(List<String>, List<double>, List<String>)>[];
      Float32List carry(List<String> from, Float32List at, List<String> to) {
        seen.add((from, List.of(at), to));
        return Float32List.fromList([9, 9, ..._nan(4)]);
      }

      await h.pump(_model(['a', 'b'], edges: [('a', 'b')]), carry: carry);
      expect(seen, isEmpty, reason: 'nothing to carry on the first layout');
      await h.frame([1, 2, 3, 4]);

      await h.pump(
        _model(['a', 'b', 'c'], edges: [('a', 'b'), ('b', 'c')]),
        carry: carry,
      );
      final (from, at, to) = seen.single;
      expect(from, ['a', 'b']);
      expect(at, [1, 2, 3, 4]);
      expect(to, ['a', 'b', 'c']);
      // a dal carry (non dalla memoria), b dalla memoria, c sconosciuto.
      expect(h.lastStart, _positions([9, 9, 3, 4, double.nan, double.nan]));
    });

    testWidgets('an explicit seed wins over the memory', (tester) async {
      final h = _Host(tester);
      const seed = {'a': Offset(100, 200)};
      await h.pump(_model(['a', 'b'], edges: [('a', 'b')]), seed: seed);
      expect(h.lastStart, _positions([100, 200, double.nan, double.nan]));
      await h.frame([1, 2, 3, 4]);

      await h.pump(_model(['c']), seed: seed);
      await h.pump(
        _model(['a', 'b', 'c'], edges: [('a', 'b'), ('b', 'c')]),
        seed: seed,
      );
      // a dal seed, b dalla memoria, c dal layout di prima (mai un frame).
      expect(h.lastStart, _positions([100, 200, 3, 4, double.nan, double.nan]));
    });

    testWidgets('restarts warm (alpha 0.3) when at least half the keys have '
        'a place, cold otherwise', (tester) async {
      final h = _Host(tester);
      await h.pump(_model(['a', 'b'], edges: [('a', 'b')]));
      expect(h.runner.inputs.last.initialAlpha, 1);
      await h.frame([1, 2, 3, 4]);

      await h.pump(_model(['a', 'b', 'c'], edges: [('a', 'b'), ('b', 'c')]));
      expect(h.runner.inputs.last.initialAlpha, warmLayoutAlpha, reason: '2/3');

      await h.pump(
        _model(['a', 'x', 'y', 'z'], edges: [('a', 'x'), ('y', 'z')]),
      );
      expect(h.runner.inputs.last.initialAlpha, 1, reason: '1 of 4');
    });

    testWidgets('forceWarm (the time-lapse\'s growth, F4 spec §6.2) restarts '
        'warm and holds what stays even when most keys are new; cold only '
        'when none has a place', (tester) async {
      final h = _Host(tester);
      await h.pump(_model(['a']), forceWarm: true);
      expect(h.runner.inputs.last.initialAlpha, 1, reason: 'nothing placed');
      await h.frame([5, 6]);

      // Un primo commit grosso: 1 chiave su 4 ha un posto.
      await h.pump(
        _model(['a', 'x', 'y', 'z'], edges: [('a', 'x'), ('y', 'z')]),
        forceWarm: true,
      );
      expect(h.runner.inputs.last.initialAlpha, warmLayoutAlpha);
      expect(h.runner.inputs.last.held, [1, 0, 0, 0]);
      expect(h.runner.inputs.last.holdTicks, warmHoldTicks);
      expect(h.lastStart, _positions([5, 6, ..._nan(6)]));
      // (Senza forceWarm 1 su 4 riparte a freddo: il test qui sotto.)
    });

    testWidgets('a warm restart holds the keys that start where they were, '
        'for warmHoldTicks; a cold one holds nothing', (tester) async {
      final h = _Host(tester);
      await h.pump(_model(['a', 'b', 'c'], edges: [('a', 'b'), ('b', 'c')]));
      expect(h.runner.inputs.last.held, isNull, reason: 'nothing on screen');
      await h.frame([1, 2, 3, 4, 5, 6]);

      // c lascia la mappa e arriva d: a e b restano fermi mentre d si
      // allarga, d no.
      await h.pump(_model(['d', 'a', 'b'], edges: [('d', 'a'), ('a', 'b')]));
      expect(h.runner.inputs.last.initialAlpha, warmLayoutAlpha);
      expect(h.runner.inputs.last.held, [0, 1, 1]);
      expect(h.runner.inputs.last.holdTicks, warmHoldTicks);
      expect(h.canvas.held, same(h.runner.inputs.last.held));

      // Prima di un frame del layout nuovo, «dov'erano» è la sua partenza
      // (d non ne aveva una).
      await h.pump(_model(['d', 'a', 'b', 'e'], edges: [('d', 'e')]));
      expect(h.lastStart, _positions([..._nan(2), 1, 2, 3, 4, ..._nan(2)]));
      expect(h.runner.inputs.last.held, [0, 1, 1, 0]);

      // A freddo (1 su 4) si ridispone tutto: niente tenuta.
      await h.frame([10, 10, 20, 20, 30, 30, 40, 40]);
      await h.pump(
        _model(['a', 'x', 'y', 'z'], edges: [('a', 'x'), ('y', 'z')]),
      );
      expect(h.runner.inputs.last.initialAlpha, 1);
      expect(h.runner.inputs.last.held, isNull);
      expect(h.runner.inputs.last.holdTicks, 0);
    });

    testWidgets('a key the carry moves, or that the seed or the memory '
        'places off the map, is not held: only what stays where the user '
        'saw it', (tester) async {
      final h = _Host(tester);
      Float32List moveA(List<String> from, Float32List at, List<String> to) =>
          Float32List.fromList([9, 9, ..._nan(2 * to.length - 2)]);
      Float32List none(List<String> from, Float32List at, List<String> to) =>
          Float32List.fromList(_nan(2 * to.length));

      await h.pump(_model(['a', 'b', 'c'], edges: [('a', 'b'), ('b', 'c')]));
      await h.frame([1, 2, 3, 4, 5, 6]);

      // a spostato dal carry; b e c lasciati NaN e rimessi dalla memoria
      // dov'erano; x nuovo.
      await h.pump(
        _model(['a', 'b', 'c', 'x'], edges: [('a', 'b'), ('c', 'x')]),
        carry: moveA,
      );
      expect(
        h.lastStart,
        _positions([9, 9, 3, 4, 5, 6, double.nan, double.nan]),
      );
      expect(h.runner.inputs.last.held, [0, 1, 1, 0]);

      // c lascia la mappa.
      await h.frame([1, 1, 2, 2, 3, 3, 4, 4]);
      await h.pump(_model(['a', 'b', 'x'], edges: [('a', 'x')]), carry: none);
      expect(h.runner.inputs.last.held, [1, 1, 1]);
      await h.frame([1, 1, 2, 2, 4, 4]);

      // c torna dalla memoria ma non era sulla mappa; b lo mette il seed
      // altrove: nessuno dei due è tenuto.
      await h.pump(
        _model(['a', 'b', 'c', 'x', 'y'], edges: [('x', 'y')]),
        carry: none,
        seed: const {'b': Offset(50, 50)},
      );
      expect(h.lastStart, _positions([1, 1, 50, 50, 3, 3, 4, 4, ..._nan(2)]));
      expect(h.runner.inputs.last.held, [1, 0, 0, 1, 0]);
    });

    testWidgets('the canvas order is the order of the keys', (tester) async {
      final h = _Host(tester);
      await h.pump(
        _model(['z', 'a', 'm'], edges: [('m', 'z'), ('z', 'a')]),
        selected: 'm',
      );
      final input = h.runner.inputs.single;
      expect(input.nodeCount, 3);
      expect(input.edgeSources, [0, 2]);
      expect(input.edgeTargets, [1, 0]);

      tester.semantics.tap(find.semantics.byLabel('L-z'));
      expect(h.tapped, [0]);
      final m = find.semantics.byLabel('L-m').evaluate().single;
      expect(m.getSemanticsData().flagsCollection.isSelected, Tristate.isTrue);
    });
  });

  // Un agente scrive nel progetto mentre l'utente tiene la mappa in mano:
  // la rilettura porta un grafo nuovo e il layout riparte, ma la mano resta.
  group('the hand across a new graph', () {
    /// a—b—c on a line, 100 apart: zoom 2 on the 600×400 canvas.
    final abc = _model(['a', 'b', 'c'], edges: [('a', 'b'), ('b', 'c')]);
    const line = [-100.0, 0.0, 0.0, 0.0, 100.0, 0.0];

    /// x arrives, linked to b: b is node 2 now.
    final xabc = _model(
      ['x', 'a', 'b', 'c'],
      edges: [('x', 'b'), ('a', 'b'), ('b', 'c')],
    );

    /// b is gone.
    final acd = _model(['a', 'c', 'd'], edges: [('a', 'c'), ('c', 'd')]);

    testWidgets('a dragged node stays in the hand: the new layout warms up '
        'with it pinned under the pointer, and the drag goes on', (
      tester,
    ) async {
      final h = _Host(tester);
      await h.pump(abc);
      await h.frame(line);
      final drag = await tester.startGesture(
        h.at('b'),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(10, 0));
      await drag.moveBy(const Offset(20, 0));
      await tester.pump();
      final (node, x, y) = h.runner.pins.last;
      expect(node, 1);
      final held = h.at('b');

      await h.pump(xabc);
      expect(h.runner.inputs, hasLength(2));
      expect(h.sinceStart, ['start', 'reheat', 'pin 2']);
      expect(h.runner.pins.last, (2, x, y), reason: 'under the pointer');
      expect(h.at('b'), held);

      await drag.moveBy(const Offset(30, 0));
      await tester.pump();
      expect(h.runner.pins.last.$1, 2);
      expect(h.at('b').dx, closeTo(held.dx + 30, 0.01));
      expect(h.at('b').dy, closeTo(held.dy, 0.01));

      await drag.up();
      await tester.pump();
      expect(h.sinceStart, [
        'start',
        'reheat',
        'pin 2',
        'pin 2',
        'cool',
        'unpin 2',
      ]);
      expect(h.runner.calls, isNot(contains('unpin 1')));
    });

    testWidgets('a dragged node the new graph no longer has: the drag ends '
        'there, as a release would', (tester) async {
      final h = _Host(tester);
      await h.pump(abc);
      await h.frame(line);
      final drag = await tester.startGesture(
        h.at('b'),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(10, 0));
      await drag.moveBy(const Offset(20, 0));
      await tester.pump();

      await h.pump(acd);
      expect(
        h.runner.calls,
        containsAllInOrder(['pin 1', 'cool', 'unpin 1', 'start']),
      );
      expect(h.sinceStart, ['start']);
      final pins = h.runner.pins.length;
      await drag.moveBy(const Offset(30, 0));
      await drag.up();
      await tester.pump();
      expect(h.runner.pins, hasLength(pins));
      expect(h.sinceStart, ['start']);
    });

    testWidgets('a pan goes on', (tester) async {
      final h = _Host(tester);
      await h.pump(abc);
      await h.frame(line);
      final pan = await tester.startGesture(
        tester.getTopLeft(find.byType(GraphCanvas)) + const Offset(300, 350),
        kind: PointerDeviceKind.mouse,
      );
      await pan.moveBy(const Offset(10, 0));
      await pan.moveBy(const Offset(20, 0));
      await tester.pump();
      final offset = h.controller.offset;

      await h.pump(xabc);
      await pan.moveBy(const Offset(0, 40));
      await tester.pump();
      expect(h.controller.offset - offset, const Offset(0, 40));
      await pan.up();
      expect(h.runner.pins, isEmpty);
    });

    testWidgets('a lit neighbourhood stays lit around the same key, now with '
        'its new edges; one whose node is gone goes out', (tester) async {
      final h = _Host(tester);
      await h.pump(abc);
      await h.frame(line);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(
        location:
            tester.getTopLeft(find.byType(GraphCanvas)) + const Offset(3, 3),
      );
      await mouse.moveTo(h.at('b'));
      await tester.pump(
        GraphCanvas.hoverDwell + const Duration(milliseconds: 10),
      );
      await tester.pump(
        GraphCanvas.hoverFade + const Duration(milliseconds: 50),
      );
      expect(h.scene.hoverFocus, 1);
      expect(h.scene.hoverDim, 1);

      await h.pump(xabc);
      expect(h.scene.hovered, 2);
      expect(h.scene.hoverFocus, 2);
      expect(h.scene.hoverDim, 1);
      await tester.pump(const Duration(milliseconds: 500));
      expect(h.scene.hoverFocus, 2, reason: 'nothing turns it off');

      await h.pump(acd);
      expect(h.scene.hovered, -1);
      expect(h.scene.hoverFocus, -1);
      expect(h.scene.hoverDim, 0);
    });

    testWidgets('a dwell in course lights the same key', (tester) async {
      final h = _Host(tester);
      await h.pump(abc);
      await h.frame(line);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(
        location:
            tester.getTopLeft(find.byType(GraphCanvas)) + const Offset(3, 3),
      );
      await mouse.moveTo(h.at('b'));
      await tester.pump(const Duration(milliseconds: 60));
      expect(h.scene.hoverFocus, -1, reason: 'not yet');

      await h.pump(xabc);
      await tester.pump(
        GraphCanvas.hoverDwell + const Duration(milliseconds: 10),
      );
      expect(h.scene.hoverFocus, 2);
    });
  });
}
