import 'package:brainiac_plus/core/window/title_with_actions.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<RenderTitleWithActions> pump(WidgetTester tester, double width) async {
    tester.view.physicalSize = const Size(1400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            child: TitleWithActions(
              title: const SizedBox(key: Key('title'), width: 400, height: 40),
              actions: const SizedBox(
                key: Key('actions'),
                width: 500,
                height: 36,
              ),
            ),
          ),
        ),
      ),
    );
    return tester.renderObject(find.byType(TitleWithActions));
  }

  testWidgets('room for both: one line, the actions at the right end', (
    tester,
  ) async {
    final bar = await pump(tester, 1200);
    expect(bar.oneLine, isTrue);
    expect(bar.size.height, 48);
    expect(tester.getTopRight(find.byKey(const Key('actions'))).dx, 1200);
    expect(tester.getCenter(find.byKey(const Key('title'))).dy, 24);
  });

  testWidgets('the title squeezed, never under its minimum', (tester) async {
    final bar = await pump(tester, 800);
    // 800 − 500 − 12 = 288 ≥ 240: the title gives up 112 px, stays.
    expect(bar.oneLine, isTrue);
    expect(tester.getSize(find.byKey(const Key('title'))).width, 288);
  });

  testWidgets('no room: the actions on a second line, the title level with '
      'the row', (tester) async {
    final bar = await pump(tester, 700);
    expect(bar.oneLine, isFalse);
    expect(tester.getCenter(find.byKey(const Key('title'))).dy, 24);
    expect(
      tester.getTopLeft(find.byKey(const Key('actions'))),
      const Offset(0, 54),
    );
    expect(bar.size.height, 54 + 36);
  });
}
