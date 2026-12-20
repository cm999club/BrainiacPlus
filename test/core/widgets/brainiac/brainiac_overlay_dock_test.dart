// Brainiac beside the composer: inside a project she stands in the strip to
// the composer's left, feet on its bottom edge, level with the microphone.
import 'package:brainiac_plus/core/widgets/brainiac/brainiac_figure.dart';
import 'package:brainiac_plus/core/widgets/brainiac/brainiac_overlay.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _prefsKey = 'test_brainiac_dock';
const _composer = ValueKey('composer');
const _figure = ValueKey('brainiac-overlay');
const _bubble = ValueKey('brainiac-overlay-bubble');

/// A page 1200 × 800 with a composer 1000 × 64 whose left edge is 120 px
/// in and whose bottom edge is 12 px above the page's.
Widget _page({bool dockable = true, bool composer = true}) {
  return MaterialApp(
    home: Scaffold(
      body: Stack(
        children: [
          if (composer)
            Positioned(
              left: 120,
              bottom: 12,
              width: 1000,
              height: 64,
              child: BrainiacDockTarget(
                child: Container(key: _composer, color: Colors.black),
              ),
            ),
          Positioned.fill(
            child: BrainiacOverlay(
              prefsKey: _prefsKey,
              pose: BrainiacPose.inPiedi,
              mood: BrainiacMood.calma,
              line: 'Sono qui.',
              semanticLabel: 'Brainiac',
              figureHeight: 116,
              defaultSpot: const Offset(0, 0.5),
              dockable: dockable,
              motion: false,
            ),
          ),
        ],
      ),
    ),
  );
}

Future<void> _pump(WidgetTester tester, Widget page) async {
  tester.view.physicalSize = const Size(1200, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(page);
  await tester.pump();
  await tester.pump();
}

Future<void> _drain(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(minutes: 3));
}

Future<List<String>?> _saved() async =>
    (await SharedPreferences.getInstance()).getStringList(_prefsKey);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('she stands beside the composer, feet on its bottom edge', (
    tester,
  ) async {
    await _pump(tester, _page());
    final composer = tester.getRect(find.byKey(_composer));
    final figure = tester.getRect(find.byKey(_figure));
    expect(figure.bottom, moreOrLessEquals(composer.bottom));
    // In the strip to its left, close to the composer.
    expect(figure.right, moreOrLessEquals(composer.left, epsilon: 0.5));
    await _drain(tester);
  });

  testWidgets('her bubble ends above the composer', (tester) async {
    await _pump(tester, _page());
    final composer = tester.getRect(find.byKey(_composer));
    final bubble = tester.getRect(find.byKey(_bubble));
    expect(bubble.bottom, lessThanOrEqualTo(composer.top));
    expect(bubble.left, greaterThan(tester.getRect(find.byKey(_figure)).left));
    await _drain(tester);
  });

  testWidgets('dragged away she is free; dropped back near, she docks', (
    tester,
  ) async {
    await _pump(tester, _page());
    final home = tester.getRect(find.byKey(_figure));

    await tester.drag(find.byKey(_figure), const Offset(400, -300));
    await tester.pumpAndSettle();
    final free = tester.getRect(find.byKey(_figure));
    final moved = free.topLeft - home.topLeft;
    expect(moved.dx, moreOrLessEquals(400));
    expect(moved.dy, moreOrLessEquals(-300));
    expect(await _saved(), hasLength(2));

    // Let go 30 px from her place: she steps back there.
    final back = home.topLeft - free.topLeft + const Offset(30, 0);
    await tester.drag(find.byKey(_figure), back, touchSlopX: 0, touchSlopY: 0);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(_figure)), home);
    expect(await _saved(), [kBrainiacDockedSpot]);
    await _drain(tester);
  });

  testWidgets('a small nudge keeps her docked', (tester) async {
    await _pump(tester, _page());
    final home = tester.getRect(find.byKey(_figure));
    await tester.drag(find.byKey(_figure), const Offset(20, -20));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(_figure)), home);
    await _drain(tester);
  });

  testWidgets('without a composer she keeps her free spot', (tester) async {
    await _pump(tester, _page(composer: false));
    final figure = tester.getRect(find.byKey(_figure));
    expect(figure.left, 0);
    expect(figure.top, moreOrLessEquals((800 - 116) / 2));
    await _drain(tester);
  });

  testWidgets('not dockable, the composer does not move her', (tester) async {
    await _pump(tester, _page(dockable: false));
    final figure = tester.getRect(find.byKey(_figure));
    expect(figure.top, moreOrLessEquals((800 - 116) / 2));
    await _drain(tester);
  });

  testWidgets('a saved free spot wins over the composer', (tester) async {
    SharedPreferences.setMockInitialValues({
      'flutter.$_prefsKey': ['0.5000', '0.0000'],
    });
    await _pump(tester, _page());
    expect(tester.getRect(find.byKey(_figure)).top, 0);
    await _drain(tester);
  });
}
