import 'package:brainiac_plus/features/settings/widgets/settings_grid.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _tile(int i, double height) =>
    SizedBox(key: ValueKey('tile.$i'), height: height);

Future<void> _pump(
  WidgetTester tester,
  double width,
  List<Widget> tiles,
) async {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          child: SettingsGrid(minTileWidth: 300, gap: 10, children: tiles),
        ),
      ),
    ),
  );
}

void main() {
  test('as many columns as fit, at least one, at most the cap', () {
    expect(SettingsGrid.columnsFor(200, minTile: 300, gap: 10), 1);
    expect(SettingsGrid.columnsFor(609, minTile: 300, gap: 10), 1);
    expect(SettingsGrid.columnsFor(610, minTile: 300, gap: 10), 2);
    expect(SettingsGrid.columnsFor(1232, minTile: 340, gap: 12), 3);
    expect(SettingsGrid.columnsFor(5000, minTile: 300, gap: 10, max: 4), 4);
    expect(SettingsGrid.columnsFor(double.infinity), 1);
  });

  testWidgets('row by row, left to right, the row as tall as its tallest', (
    tester,
  ) async {
    await _pump(tester, 930, [
      _tile(0, 40),
      _tile(1, 80),
      _tile(2, 20),
      _tile(3, 30),
    ]);
    Rect at(int i) => tester.getRect(find.byKey(ValueKey('tile.$i')));
    // 930 = three of 303,3 and two gaps of 10.
    expect(at(0).top, at(1).top);
    expect(at(1).left - at(0).right, 10);
    expect(at(2).left - at(1).right, 10);
    expect(at(0).height, 80);
    expect(at(2).height, 80);
    expect(at(3).top - at(0).bottom, 10);
    expect(at(3).left, at(0).left);
    expect(at(3).width, closeTo(at(0).width, 0.01));
  });

  testWidgets('one column when narrow: one under the other', (tester) async {
    await _pump(tester, 400, [_tile(0, 40), _tile(1, 80)]);
    final a = tester.getRect(find.byKey(const ValueKey('tile.0')));
    final b = tester.getRect(find.byKey(const ValueKey('tile.1')));
    expect(a.width, 400);
    expect(b.top - a.bottom, 10);
    expect(a.height, 40);
  });
}
