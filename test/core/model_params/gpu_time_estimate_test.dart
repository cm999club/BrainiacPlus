import 'package:brainiac_plus/core/model_params/gpu_time_estimate.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('min of tokens/speed and cap', () {
    test('tokens over speed when there is no cap', () {
      // The spec's own examples: 16 384 tokens on Qwen ≈ 5 minutes…
      final qwen = estimateGpuTime(tokens: 16384, tokPerSec: 50)!;
      expect(qwen, const Duration(milliseconds: 327680));
      expect(qwen.inMinutes, 5);
      // …and on DS4 ≈ 1 h 54 min.
      final ds4 = estimateGpuTime(tokens: 16384, tokPerSec: 2.4)!;
      expect(ds4.inMinutes, 113);
      expect(ds4.inSeconds, 6826);
    });

    test('a cap shorter than that is the answer', () {
      expect(
        estimateGpuTime(
          tokens: 16384,
          tokPerSec: 2.4,
          cap: const Duration(minutes: 30),
        ),
        const Duration(minutes: 30),
      );
    });

    test('a cap longer than that changes nothing', () {
      expect(
        estimateGpuTime(
          tokens: 16384,
          tokPerSec: 50,
          cap: const Duration(minutes: 30),
        ),
        const Duration(milliseconds: 327680),
      );
    });

    test('no tokens is no time', () {
      expect(estimateGpuTime(tokens: 0, tokPerSec: 50), Duration.zero);
    });
  });

  group('unlimited uses server context', () {
    test('Qwen: the whole slot at its speed', () {
      final t = estimateGpuTime(
        tokens: null,
        tokPerSec: 50,
        serverContext: 65536,
      )!;
      expect(t, const Duration(milliseconds: 1310720));
      expect(t.inMinutes, 21);
    });

    test('DS4: 100 000 tokens at 2,4 per second is 11 h 34 min', () {
      final t = estimateGpuTime(
        tokens: null,
        tokPerSec: 2.4,
        serverContext: 100000,
      )!;
      expect(t.inHours, 11);
      expect(t.inMinutes % 60, 34);
    });

    test('a time limit still wins', () {
      expect(
        estimateGpuTime(
          tokens: null,
          tokPerSec: 2.4,
          serverContext: 100000,
          cap: const Duration(minutes: 30),
        ),
        const Duration(minutes: 30),
      );
    });

    test('a length above the context is the context (W4)', () {
      expect(
        estimateGpuTime(tokens: 200000, tokPerSec: 50, serverContext: 65536),
        const Duration(milliseconds: 1310720),
      );
      // Under it, the length itself.
      expect(
        estimateGpuTime(tokens: 8192, tokPerSec: 50, serverContext: 65536),
        const Duration(milliseconds: 163840),
      );
    });

    test('with no context to stop at, only the time limit bounds it', () {
      expect(estimateGpuTime(tokens: null, tokPerSec: 50), isNull);
      expect(
        estimateGpuTime(
          tokens: null,
          tokPerSec: 50,
          cap: const Duration(minutes: 20),
        ),
        const Duration(minutes: 20),
      );
    });
  });

  group('no speed → null', () {
    test('an engine nobody measured has no estimate, cap or not', () {
      expect(estimateGpuTime(tokens: 16384, tokPerSec: null), isNull);
      expect(
        estimateGpuTime(
          tokens: 16384,
          tokPerSec: null,
          cap: const Duration(minutes: 5),
        ),
        isNull,
      );
      expect(
        estimateGpuTime(tokens: null, tokPerSec: null, serverContext: 65536),
        isNull,
      );
    });

    test('a speed that is not a speed is none', () {
      for (final bad in [0.0, -3.0, double.nan, double.infinity]) {
        expect(
          estimateGpuTime(tokens: 16384, tokPerSec: bad),
          isNull,
          reason: '$bad',
        );
      }
    });
  });
}
