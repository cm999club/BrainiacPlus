import 'package:brainiac_plus/core/graph/graph_view_settings.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_display_section.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/find_tooltip.dart';

/// The section as the panel holds it (268 px of content), on [display];
/// every change lands in [changes] and is shown back.
Future<void> _pump(
  WidgetTester tester,
  GraphDisplay display,
  List<GraphDisplay> changes,
) async {
  var current = display;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 268,
            child: StatefulBuilder(
              builder: (context, setState) => GraphDisplaySection(
                display: current,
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

const _arrows = ValueKey('graph.display.arrows');
const _textFade = ValueKey('graph.display.textFade');
const _nodeSize = ValueKey('graph.display.nodeSize');
const _thickness = ValueKey('graph.display.linkThickness');

void main() {
  testWidgets('four controls, their values in Italian', (tester) async {
    await _pump(tester, const GraphDisplay(), []);
    for (final label in [
      'Frecce',
      'Soglia del testo',
      'Dimensione dei nodi',
      'Spessore dei collegamenti',
    ]) {
      expect(find.text(label), findsOne, reason: label);
    }
    expect(find.text('0'), findsOne);
    expect(find.text('1,0×'), findsNWidgets(2));
    expect(tester.widget<Switch>(find.byKey(_arrows)).value, isTrue);

    await _pump(
      tester,
      const GraphDisplay(textFade: -0.5, nodeSize: 1.5, linkThickness: 2.5),
      [],
    );
    expect(find.text('−0,5'), findsOne);
    expect(find.text('1,5×'), findsOne);
    expect(find.text('2,5×'), findsOne);
    await _pump(tester, const GraphDisplay(textFade: 1.25), []);
    expect(find.text('+1,25'), findsOne);
  });

  testWidgets('each slider spans its range and says its value to a screen '
      'reader', (tester) async {
    await _pump(tester, const GraphDisplay(), []);
    for (final (key, range, label, value) in [
      (_textFade, GraphDisplay.textFadeRange, 'Soglia del testo', '0'),
      (_nodeSize, GraphDisplay.nodeSizeRange, 'Dimensione dei nodi', '1,0×'),
      (
        _thickness,
        GraphDisplay.linkThicknessRange,
        'Spessore dei collegamenti',
        '1,0×',
      ),
    ]) {
      final slider = tester.widget<Slider>(find.byKey(key));
      expect((slider.min, slider.max), (range.min, range.max), reason: label);
      expect(
        tester.getSemantics(find.byKey(key)),
        isSemantics(label: label, value: value, isSlider: true),
        reason: label,
      );
    }
  });

  testWidgets('«Frecce» and the sliders change the display, one field at a '
      'time', (tester) async {
    final changes = <GraphDisplay>[];
    await _pump(tester, const GraphDisplay(), changes);

    await tester.tap(find.byKey(_arrows));
    await tester.pump();
    expect(changes.last, const GraphDisplay(arrows: false));

    // Il cursore tutto a destra: il massimo dell'intervallo.
    final size = find.byKey(_nodeSize);
    await tester.drag(size, Offset(tester.getSize(size).width, 0));
    await tester.pump();
    expect(changes.last, const GraphDisplay(arrows: false, nodeSize: 2));
    expect(find.text('2,0×'), findsOne);

    final fade = find.byKey(_textFade);
    await tester.drag(fade, Offset(-tester.getSize(fade).width, 0));
    await tester.pump();
    expect(changes.last.textFade, -2);
    expect(find.text('−2'), findsOne);
  });

  testWidgets('«Frecce» with a reason is off, does nothing and says why', (
    tester,
  ) async {
    final changes = <GraphDisplay>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 268,
            child: GraphDisplaySection(
              display: const GraphDisplay(),
              onChanged: changes.add,
              arrowsDisabledReason: 'Nessun collegamento ha un verso',
            ),
          ),
        ),
      ),
    );
    final arrows = tester.widget<Switch>(find.byKey(_arrows));
    expect(arrows.value, isFalse);
    expect(arrows.onChanged, isNull);
    expect(findTooltip('Nessun collegamento ha un verso'), findsOne);
    await tester.tap(find.byKey(_arrows));
    await tester.pump();
    expect(changes, isEmpty);
  });
}
