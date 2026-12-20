import 'package:brainiac_plus/core/graph/force_layout.dart';
import 'package:brainiac_plus/core/graph/graph_view_settings.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_forces_section.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// The section as the panel holds it (268 px of content), on [forces];
/// every change lands in [changes] and is shown back.
Future<void> _pump(
  WidgetTester tester,
  GraphForces forces,
  List<GraphForces> changes,
) async {
  var current = forces;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 268,
            child: StatefulBuilder(
              builder: (context, setState) => GraphForcesSection(
                forces: current,
                onChanged: (next) {
                  changes.add(next);
                  setState(() => current = next);
                },
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

const _center = ValueKey('graph.forces.center');
const _repel = ValueKey('graph.forces.repel');
const _auto = ValueKey('graph.forces.linkAuto');
const _strength = ValueKey('graph.forces.linkStrength');
const _distance = ValueKey('graph.forces.linkDistance');
const _reset = ValueKey('graph.forces.reset');

Future<void> _toEnd(WidgetTester tester, Key key) async {
  final slider = find.byKey(key);
  await tester.drag(slider, Offset(tester.getSize(slider).width, 0));
  await tester.pump();
}

void main() {
  test('the sliders map onto the layout: centre → gravity, repulsion r → '
      'charge −r, «Automatica» → d3\'s strength, distance', () {
    expect(forceLayoutParamsOf(const GraphForces()), const ForceLayoutParams());
    final p = forceLayoutParamsOf(
      const GraphForces(
        center: 0.2,
        repel: 120,
        linkStrength: 0.6,
        linkDistance: 80,
      ),
    );
    expect(p.gravity, 0.2);
    expect(p.chargeStrength, -120);
    expect(p.linkStrength, 0.6);
    expect(p.linkDistance, 80);
    expect(p.theta, const ForceLayoutParams().theta, reason: 'the rest stays');
  });

  testWidgets('four forces and «Reimposta», their values in Italian', (
    tester,
  ) async {
    await _pump(tester, const GraphForces(), []);
    for (final label in [
      'Forza centrale',
      'Repulsione',
      'Forza dei collegamenti',
      'Automatica',
      'Distanza dei collegamenti',
      'Reimposta',
    ]) {
      expect(find.text(label), findsOne, reason: label);
    }
    expect(find.text('0,05'), findsOne);
    expect(find.text('30'), findsNWidgets(2));
    expect(find.text('auto'), findsOne);
    expect(tester.widget<Slider>(find.byKey(_strength)).onChanged, isNull);
    expect(
      tester.widget<TextButton>(find.byKey(_reset)).onPressed,
      isNull,
      reason: 'nothing to reset',
    );
    for (final (key, range) in [
      (_center, GraphForces.centerRange),
      (_repel, GraphForces.repelRange),
      (_strength, GraphForces.linkStrengthRange),
      (_distance, GraphForces.linkDistanceRange),
    ]) {
      final slider = tester.widget<Slider>(find.byKey(key));
      expect((slider.min, slider.max), (range.min, range.max));
    }
  });

  testWidgets('each slider sets its force; «Automatica» off gives the '
      'strength a value, on takes it back', (tester) async {
    final changes = <GraphForces>[];
    await _pump(tester, const GraphForces(), changes);

    await _toEnd(tester, _repel);
    expect(changes.last, const GraphForces(repel: 150));
    expect(find.text('150'), findsOne);
    await _toEnd(tester, _center);
    expect(changes.last.center, 0.3);
    await _toEnd(tester, _distance);
    expect(changes.last.linkDistance, 200);

    await tester.tap(find.byKey(_auto));
    await tester.pump();
    expect(changes.last.linkStrength, isNotNull);
    expect(tester.widget<Slider>(find.byKey(_strength)).onChanged, isNotNull);
    await _toEnd(tester, _strength);
    expect(changes.last.linkStrength, 1);

    await tester.tap(find.byKey(_auto));
    await tester.pump();
    expect(changes.last.linkStrength, isNull);
    expect(find.text('auto'), findsOne);
  });

  testWidgets('«Reimposta» brings back the defaults: ForceLayoutParams()', (
    tester,
  ) async {
    final changes = <GraphForces>[];
    await _pump(
      tester,
      const GraphForces(center: 0.2, repel: 90, linkStrength: 0.3),
      changes,
    );
    await tester.tap(find.byKey(_reset));
    await tester.pump();
    expect(changes.single, const GraphForces());
    expect(forceLayoutParamsOf(changes.single), const ForceLayoutParams());
    expect(tester.widget<TextButton>(find.byKey(_reset)).onPressed, isNull);
  });
}
