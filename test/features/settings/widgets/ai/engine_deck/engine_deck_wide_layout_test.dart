import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_deck_wide_layout.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// A small card of [height] when nothing asks it to grow: a SizedBox keeps
/// its height under loose constraints and takes the one it is given under
/// tight ones, as the real cards do.
Widget _card(int i, double height) =>
    SizedBox(key: ValueKey('small-$i'), height: height);

Future<void> _pump(
  WidgetTester t, {
  required double big,
  required List<double> small,
  TextDirection direction = TextDirection.ltr,
}) async {
  t.view.physicalSize = const Size(1280, 1600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    Directionality(
      textDirection: direction,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 1232,
          child: EngineDeckWideLayout(
            key: const ValueKey('deck'),
            big: SizedBox(key: const ValueKey('big'), height: big),
            small: [for (final (i, h) in small.indexed) _card(i, h)],
          ),
        ),
      ),
    ),
  );
}

Rect _rect(WidgetTester t, String key) => t.getRect(find.byKey(ValueKey(key)));

/// A small card that changes its own height (setState, nothing above it
/// rebuilds), as a real one does when its note or a message comes. Under a
/// height it cannot take, its column overflows: the test sees it.
class _Grower extends StatefulWidget {
  const _Grower({super.key});

  @override
  State<_Grower> createState() => _GrowerState();
}

class _GrowerState extends State<_Grower> {
  double height = 100;

  void grow(double to) => setState(() => height = to);

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [SizedBox(height: height)],
  );
}

void main() {
  group('fillHeights', () {
    test('room for all: the cards share it equally', () {
      expect(fillHeights([100, 150, 80], 576), [192, 192, 192]);
    });

    test('a tall card keeps its height; the others share the rest', () {
      expect(fillHeights([100, 150, 80], 376), [113, 150, 113]);
    });

    test('just enough room: every card as it is', () {
      expect(fillHeights([100, 150, 80], 330), [100, 150, 80]);
    });

    test('not enough room: null, the cards keep their own heights', () {
      expect(fillHeights([100, 150, 80], 329), isNull);
    });

    test('no card, or one', () {
      expect(fillHeights([], 300), isEmpty);
      expect(fillHeights([90], 300), [300]);
    });
  });

  group('EngineDeckWideLayout', () {
    testWidgets('the big card two thirds wide, the column one third, 16 '
        'apart', (t) async {
      await _pump(t, big: 600, small: [100, 150, 80]);
      final big = _rect(t, 'big');
      final first = _rect(t, 'small-0');
      expect(big.left, 0);
      expect(big.width, closeTo((1232 - 16) * 2 / 3, 0.01));
      expect(first.left, closeTo(big.right + 16, 0.01));
      expect(first.right, closeTo(1232, 0.01));
    });

    testWidgets('the column fills the big card\'s height: equal cards, 12 '
        'apart, the last on its base', (t) async {
      await _pump(t, big: 600, small: [100, 150, 80]);
      final big = _rect(t, 'big');
      final cards = [for (var i = 0; i < 3; i++) _rect(t, 'small-$i')];
      expect(cards.first.top, big.top);
      expect(cards.last.bottom, closeTo(big.bottom, 0.01));
      for (final card in cards) {
        expect(card.height, closeTo(192, 0.01));
      }
      expect(cards[1].top - cards[0].bottom, closeTo(12, 0.01));
      expect(cards[2].top - cards[1].bottom, closeTo(12, 0.01));
      expect(t.getSize(find.byKey(const ValueKey('deck'))).height, 600);
    });

    testWidgets('a taller card than the share keeps its height, and the '
        'column still ends on the base', (t) async {
      await _pump(t, big: 400, small: [100, 150, 80]);
      final heights = [for (var i = 0; i < 3; i++) _rect(t, 'small-$i').height];
      expect(heights[0], closeTo(113, 0.01));
      expect(heights[1], 150);
      expect(heights[2], closeTo(113, 0.01));
      expect(_rect(t, 'small-2').bottom, closeTo(400, 0.01));
    });

    testWidgets('no room: the cards keep their heights and the column goes '
        'on below the big card', (t) async {
      await _pump(t, big: 250, small: [100, 150, 80]);
      expect(_rect(t, 'small-0').height, 100);
      expect(_rect(t, 'small-1').height, 150);
      expect(_rect(t, 'small-2').height, 80);
      expect(_rect(t, 'small-2').bottom, 100 + 12 + 150 + 12 + 80);
      // The deck as tall as its longer side: nothing overflows.
      expect(t.getSize(find.byKey(const ValueKey('deck'))).height, 354);
      expect(t.takeException(), isNull);
    });

    testWidgets('the column follows the big card when it changes height', (
      t,
    ) async {
      await _pump(t, big: 600, small: [100, 150, 80]);
      await _pump(t, big: 720, small: [100, 150, 80]);
      expect(_rect(t, 'small-2').bottom, closeTo(720, 0.01));
      await _pump(t, big: 480, small: [100, 150, 80]);
      expect(_rect(t, 'small-2').bottom, closeTo(480, 0.01));
    });

    // Review of 2026-11-22 (COLUMN-1): a card laid out at a tight height is
    // a relayout boundary, so its own growth never reached the deck, and
    // the card kept the height the column had given it.
    testWidgets('a card that grows by itself gets its new height, and the '
        'column fills again', (t) async {
      t.view.physicalSize = const Size(1280, 1600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final grower = GlobalKey<_GrowerState>();
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 1232,
              child: EngineDeckWideLayout(
                big: const SizedBox(key: ValueKey('big'), height: 600),
                small: [
                  _card(0, 100),
                  KeyedSubtree(
                    key: const ValueKey('small-1'),
                    child: _Grower(key: grower),
                  ),
                  _card(2, 80),
                ],
              ),
            ),
          ),
        ),
      );
      expect(_rect(t, 'small-1').height, closeTo(192, 0.01));

      grower.currentState!.grow(250);
      await t.pump();
      expect(t.takeException(), isNull, reason: 'no overflow');
      expect(_rect(t, 'small-0').height, closeTo(163, 0.01));
      expect(_rect(t, 'small-1').height, closeTo(250, 0.01));
      expect(_rect(t, 'small-2').bottom, closeTo(600, 0.01));

      // Taller than the big card has room for: its own height, and the
      // column goes on below.
      grower.currentState!.grow(500);
      await t.pump();
      expect(t.takeException(), isNull, reason: 'no overflow');
      expect(_rect(t, 'small-1').height, 500);
      expect(_rect(t, 'small-2').bottom, 100 + 12 + 500 + 12 + 80);

      // And back: the column fills again.
      grower.currentState!.grow(90);
      await t.pump();
      expect(_rect(t, 'small-1').height, closeTo(192, 0.01));
      expect(_rect(t, 'small-2').bottom, closeTo(600, 0.01));
    });

    testWidgets('right to left: the big card on the right', (t) async {
      await _pump(
        t,
        big: 600,
        small: [100, 150, 80],
        direction: TextDirection.rtl,
      );
      final big = _rect(t, 'big');
      final first = _rect(t, 'small-0');
      expect(big.right, closeTo(1232, 0.01));
      expect(first.left, 0);
      expect(big.left, closeTo(first.right + 16, 0.01));
    });

    testWidgets('a tap reaches the card under it', (t) async {
      var tapped = '';
      t.view.physicalSize = const Size(1280, 1600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 1232,
              child: EngineDeckWideLayout(
                big: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => tapped = 'big',
                  child: const SizedBox(height: 600),
                ),
                small: [
                  for (final name in ['a', 'b', 'c'])
                    GestureDetector(
                      key: ValueKey(name),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => tapped = name,
                      child: const SizedBox(height: 90),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      await t.tap(find.byKey(const ValueKey('c')));
      expect(tapped, 'c');
      await t.tapAt(const Offset(100, 300));
      expect(tapped, 'big');
    });
  });
}
