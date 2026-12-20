import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/graph/layout_runner_provider.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/graph_node_style.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_canvas.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_canvas_data.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_layout_runner.dart';

/// What the engine was sent, one entry per node update: its label and its
/// custom actions. On Linux the semantics tree is always on (AT-SPI), so
/// every node resent is work of every frame that rebuilds semantics.
final _sent = <(String, List<int>)>[];

class _Spy implements ui.SemanticsUpdateBuilder {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    switch (invocation.memberName) {
      case #updateNode:
        final named = invocation.namedArguments;
        _sent.add((
          named[#label] as String,
          (named[#additionalActions] as Int32List).toList(),
        ));
        return null;
      case #updateCustomAction:
        return null;
      case #build:
        return ui.SemanticsUpdateBuilder().build();
    }
    return super.noSuchMethod(invocation);
  }
}

class _SpyBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  ui.SemanticsUpdateBuilder createSemanticsUpdateBuilder() => _Spy();
}

const _nodes = 300;

/// A random tree of [_nodes] nodes, every one on a 1200×800 canvas once
/// laid out on [_grid].
GraphCanvasData _tree() {
  final rnd = math.Random(1);
  return GraphCanvasData(
    labels: [for (var i = 0; i < _nodes; i++) 'node_$i'],
    styles: Uint8List(_nodes),
    palette: GraphNodeStyle.palette,
    edgeSources: Int32List.fromList([
      for (var i = 1; i < _nodes; i++) rnd.nextInt(i),
    ]),
    edgeTargets: Int32List.fromList([for (var i = 1; i < _nodes; i++) i]),
  );
}

List<double> get _grid {
  final side = math.sqrt(_nodes).ceil();
  return [
    for (var i = 0; i < _nodes; i++) ...[(i % side) * 40.0, (i ~/ side) * 40.0],
  ];
}

/// The knowledge screen's two actions: «Apri», primary, on every node, and
/// «Vicinato» on every node but [notOn].
List<GraphNodeAction<int>> _actions({int Function()? notOn}) => [
  GraphNodeAction(
    id: 'open',
    label: 'Apri',
    icon: AppIcons.open,
    primary: true,
    appliesTo: (_) => true,
    run: (_) {},
  ),
  GraphNodeAction(
    id: 'local',
    label: 'Vicinato',
    icon: AppIcons.neighbourhood,
    appliesTo: (node) => node != (notOn?.call() ?? -1),
    run: (_) {},
  ),
];

int _id(String label) =>
    CustomSemanticsAction.getIdentifier(CustomSemanticsAction(label: label));

/// The canvas laid out and settled, the view held so nothing refits.
Future<GraphCanvasController> _ready(
  WidgetTester tester,
  List<GraphNodeAction<int>> actions,
) async {
  final runners = FakeLayoutRunners();
  final controller = GraphCanvasController();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [layoutRunnerFactoryProvider.overrideWithValue(runners.call)],
      child: MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 1200,
            height: 800,
            child: GraphCanvas(
              data: _tree(),
              controller: controller,
              onNodeTap: (_) {},
              nodeActions: actions,
            ),
          ),
        ),
      ),
    ),
  );
  runners.last.emit(_grid, settled: true);
  await tester.pump();
  controller.jumpTo(scale: controller.scale, offset: controller.offset);
  await tester.pump();
  return controller;
}

void main() {
  _SpyBinding();

  for (final withActions in [false, true]) {
    final what = withActions ? 'with node actions' : 'without node actions';

    testWidgets('$what, a rebuild where nothing changed resends no node, and '
        'a hover change a handful, not every node', (tester) async {
      final controller = await _ready(
        tester,
        withActions ? _actions() : const [],
      );
      _sent.clear();
      controller.zoomBy(1);
      await tester.pump();
      expect(_sent, isEmpty, reason: 'nothing changed');

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      final origin = tester.getTopLeft(find.byType(GraphCanvas));
      await mouse.addPointer(location: origin + controller.screenOf(5)!);
      await tester.pump();
      for (final node in [6, 5, 6]) {
        _sent.clear();
        await mouse.moveTo(origin + controller.screenOf(node)!);
        await tester.pump();
        expect(_sent.length, lessThanOrEqualTo(3), reason: 'onto $node');
      }
      await tester.pump(const Duration(milliseconds: 500));
    });
  }

  testWidgets('a node whose actions change, and nothing else, is resent with '
      'them', (tester) async {
    var notOn = 3;
    final controller = await _ready(tester, _actions(notOn: () => notOn));
    expect(
      find.semantics
          .byLabel('node_3')
          .evaluate()
          .single
          .getSemanticsData()
          .customSemanticsActionIds,
      [_id('Apri')],
    );

    notOn = 4;
    _sent.clear();
    controller.zoomBy(1);
    await tester.pump();
    List<int> sentFor(String label) => _sent.lastWhere((s) => s.$1 == label).$2;
    expect(sentFor('node_3'), [_id('Apri'), _id('Vicinato')]);
    expect(sentFor('node_4'), [_id('Apri')]);
    expect(_sent.length, lessThanOrEqualTo(3), reason: 'only those two');
  });

  testWidgets('after a rebuild with new actions, a custom action runs the '
      'new callback, not the one of the first build', (tester) async {
    // Guardia di comportamento per il fix 3.50 (mappa stabile per nodo): dopo
    // un rebuild l'azione parte con quella nuova. Oggi la tiene vera anche la
    // scena, che risolve l'azione per id al momento della chiamata.
    final ran = <String>[];
    List<GraphNodeAction<int>> tagged(String tag) => [
      GraphNodeAction(
        id: 'open',
        label: 'Apri',
        icon: AppIcons.open,
        primary: true,
        appliesTo: (_) => true,
        run: (node) => ran.add('$tag $node'),
      ),
    ];
    final actions = ValueNotifier(tagged('primo'));
    addTearDown(actions.dispose);
    final runners = FakeLayoutRunners();
    final controller = GraphCanvasController();
    addTearDown(controller.dispose);
    final data = _tree();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          layoutRunnerFactoryProvider.overrideWithValue(runners.call),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 1200,
              height: 800,
              child: ValueListenableBuilder(
                valueListenable: actions,
                builder: (_, value, _) => GraphCanvas(
                  data: data,
                  controller: controller,
                  onNodeTap: (_) {},
                  nodeActions: value,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    runners.last.emit(_grid, settled: true);
    await tester.pump();
    controller.jumpTo(scale: controller.scale, offset: controller.offset);
    await tester.pump();

    actions.value = tagged('secondo');
    await tester.pump();
    tester.semantics.customAction(
      find.semantics.byLabel('node_3'),
      const CustomSemanticsAction(label: 'Apri'),
    );
    expect(ran, ['secondo 3']);
  });
}
