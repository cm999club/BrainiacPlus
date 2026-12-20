import 'package:brainiac_plus/core/motion/motion_beats.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MotionBeats', () {
    test('a move is a count of beats', () {
      expect(MotionBeats.beatsFor(3, reduced: false), MotionBeats.beat * 3);
      expect(MotionBeats.beatsFor(1, reduced: false), MotionBeats.beat);
    });

    test('no move, or no beat, takes no time', () {
      expect(MotionBeats.beatsFor(0, reduced: false), Duration.zero);
      expect(MotionBeats.beatsFor(-2, reduced: false), Duration.zero);
    });

    test('reduced motion takes no time at all', () {
      expect(MotionBeats.beatsFor(4, reduced: true), Duration.zero);
    });

    test('reduced when the system asks or power save is on', () {
      expect(
        MotionBeats.shouldReduce(systemReduce: false, powerSave: false),
        isFalse,
      );
      expect(
        MotionBeats.shouldReduce(systemReduce: true, powerSave: false),
        isTrue,
      );
      expect(
        MotionBeats.shouldReduce(systemReduce: false, powerSave: true),
        isTrue,
      );
    });
  });
}
