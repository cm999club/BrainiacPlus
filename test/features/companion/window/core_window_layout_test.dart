import 'package:brainiac_plus/features/companion/window/core_window_layout.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const screens = [Size(1920, 1040), Size(1440, 815), Size(1280, 680)];

  test('never moved, she waits in the lower right corner', () {
    final p = corePlaceOf(null, screens.first);
    expect(p.side, const CoreSide());
    expect(p.brain.dx, greaterThan(1700));
    expect(p.brain.dy, greaterThan(850));
  });

  test('wherever she is left, all of her stays on the screen', () {
    for (final area in screens) {
      final screen = Offset.zero & area;
      for (var x = -400.0; x < area.width + 400; x += 97) {
        for (var y = -400.0; y < area.height + 400; y += 83) {
          final p = corePlaceOf(Offset(x, y), area);
          final l = CoreWindowLayout(p.side);
          final open = l.canvasAt(1);
          for (final r in [
            l.panel,
            l.bar(kCoreBarMax),
            kCoreBody.shift(open),
            Rect.fromCenter(
              center: l.brain,
              width: kCoreClosedSize,
              height: kCoreClosedSize,
            ),
          ]) {
            final at = r.shift(p.window);
            expect(
              screen.contains(at.topLeft) &&
                  screen.inflate(0.1).contains(at.bottomRight),
              isTrue,
              reason: '$area ($x, $y): $at',
            );
          }
        }
      }
    }
  });

  test('a place that was settled does not drift when it is read again', () {
    for (final area in screens) {
      for (final wish in const [Offset(900, 300), Offset(10, 10)]) {
        final once = corePlaceOf(wish, area);
        final twice = corePlaceOf(once.brain, area);
        expect(twice.window, once.window);
        expect(twice.side, once.side);
      }
    }
  });

  test('the panel, the pop-up and she do not cover each other', () {
    for (final right in [true, false]) {
      for (final bottom in [true, false]) {
        final l = CoreWindowLayout(CoreSide(right: right, bottom: bottom));
        expect(l.panel.overlaps(l.bar(kCoreBarMax)), isFalse);
        expect(l.panel.overlaps(kCoreBody.shift(l.canvasAt(1))), isFalse);
      }
    }
  });
}
