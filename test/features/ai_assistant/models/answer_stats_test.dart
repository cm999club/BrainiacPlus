import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:brainiac_plus/features/ai_assistant/models/answer_stats.dart';
import 'package:flutter_test/flutter_test.dart';

/// One SSE chunk with [content] in its delta, as the meter reads it.
Map<String, Object?> _text(String content) => {
  'choices': [
    {
      'index': 0,
      'delta': {'content': content},
      'finish_reason': null,
    },
  ],
};

void main() {
  group('AnswerClock', () {
    late DateTime now;
    AnswerClock clock() => AnswerClock(now: () => now);

    test('times first token, thinking and generation from the chunks', () {
      now = DateTime(2026, 10, 9, 12);
      final c = clock();
      now = now.add(const Duration(seconds: 2)); // prompt processing
      c.onChunk('<think>hmm');
      now = now.add(const Duration(seconds: 8));
      c.onChunk(' still thinking');
      now = now.add(const Duration(seconds: 1));
      c.onChunk('</think>Ciao');
      now = now.add(const Duration(seconds: 3));
      c.onChunk(' mondo');

      final s = c.snapshot();
      expect(s.firstTokenMs, 2000);
      expect(s.thinkingMs, 9000);
      expect(s.totalMs, 14000);
      expect(s.generationMs, 12000);
      expect(s.estimatedTokens, 4);
      expect(s.live, isTrue);
    });

    test('a thought still open keeps counting up to now', () {
      now = DateTime(2026, 10, 9, 12);
      final c = clock();
      c.onChunk('<think>a');
      now = now.add(const Duration(seconds: 5));
      expect(c.snapshot().thinkingMs, 5000);
    });

    test('the bare closing marker is not a token', () {
      now = DateTime(2026, 10, 9, 12);
      final c = clock()
        ..onChunk('<think>a')
        ..onChunk('</think>');
      expect(c.snapshot().estimatedTokens, 1);
    });

    test('no thinking means no thinking time', () {
      now = DateTime(2026, 10, 9, 12);
      final c = clock()..onChunk('risposta');
      expect(c.snapshot().thinkingMs, isNull);
    });

    test('the final snapshot carries what the backend reported', () {
      now = DateTime(2026, 10, 9, 12);
      final c = clock()..onChunk('x');
      final s = c.snapshot(
        promptTokens: 120,
        completionTokens: 300,
        reportedTokensPerSecond: 41.5,
        model: 'qwen3.8-27b',
        done: true,
      );
      expect(s.live, isFalse);
      expect(s.outputTokens, 300);
      expect(s.isEstimate, isFalse);
      expect(s.tokensPerSecond, 41.5);
      expect(s.model, 'qwen3.8-27b');
    });
  });

  group('AnswerStats', () {
    test('estimates tokens/s from the chunks when nothing is reported', () {
      const s = AnswerStats(
        totalMs: 12000,
        firstTokenMs: 2000,
        estimatedTokens: 400,
      );
      expect(s.isEstimate, isTrue);
      expect(s.outputTokens, 400);
      expect(s.tokensPerSecond, closeTo(40, 0.001));
    });

    test('no generation time yet means no speed', () {
      const s = AnswerStats(totalMs: 0, estimatedTokens: 0);
      expect(s.tokensPerSecond, isNull);
    });

    test('survives a JSON round trip, and live is never persisted', () {
      const s = AnswerStats(
        totalMs: 9000,
        firstTokenMs: 700,
        thinkingMs: 4000,
        estimatedTokens: 210,
        promptTokens: 88,
        completionTokens: 205,
        reportedTokensPerSecond: 38.2,
        model: 'qwen3.8-27b',
        live: true,
      );
      final back = AnswerStats.fromJson(s.toJson());
      expect(back.toJson(), s.toJson());
      expect(back.live, isFalse);
    });

    test('a malformed map gives null, never a crash', () {
      expect(AnswerStats.tryFromJson('nope'), isNull);
      expect(AnswerStats.tryFromJson({'totalMs': 'x'}), isNull);
    });
  });

  group('measured speed', () {
    test('precedence: reported, then measured, then computed', () {
      const all = AnswerStats(
        totalMs: 12000,
        firstTokenMs: 2000,
        estimatedTokens: 400,
        reportedTokensPerSecond: 41,
        measuredTokensPerSecond: 38.5,
      );
      expect(all.tokensPerSecond, 41);
      const measured = AnswerStats(
        totalMs: 12000,
        firstTokenMs: 2000,
        estimatedTokens: 400,
        measuredTokensPerSecond: 38.5,
      );
      expect(measured.tokensPerSecond, 38.5);
      const computed = AnswerStats(
        totalMs: 12000,
        firstTokenMs: 2000,
        estimatedTokens: 400,
      );
      expect(computed.tokensPerSecond, closeTo(40, 0.001));
    });

    test('a measured speed without usage still carries the «~»', () {
      const estimated = AnswerStats(
        totalMs: 11000,
        firstTokenMs: 1000,
        estimatedTokens: 400,
        measuredTokensPerSecond: 38.4,
      );
      expect(answerMetaLine(estimated), '~400 token · ~38 tok/s · 11 s');
      const exact = AnswerStats(
        totalMs: 11000,
        firstTokenMs: 1000,
        estimatedTokens: 400,
        completionTokens: 410,
        measuredTokensPerSecond: 38.4,
      );
      expect(answerMetaLine(exact), '410 token · 38 tok/s · 11 s');
    });

    test('survives the JSON round trip; an old history reads as before', () {
      const s = AnswerStats(totalMs: 9000, measuredTokensPerSecond: 38.2);
      final back = AnswerStats.fromJson(s.toJson());
      expect(back.measuredTokensPerSecond, 38.2);
      expect(back.toJson(), s.toJson());
      expect(s.toJson().containsKey('measuredTokensPerSecond'), isTrue);

      final old = AnswerStats.fromJson({
        'totalMs': 9000,
        'firstTokenMs': 700,
        'estimatedTokens': 210,
      });
      expect(old.measuredTokensPerSecond, isNull);
      expect(old.tokensPerSecond, closeTo(210 / 8.3, 0.01));
    });

    test(
      'agreement: the chip\'s «ultima» and the line are the same double',
      () {
        var now = DateTime(2026, 10, 21, 9);
        final activity = InferenceActivity(
          now: () => now,
          frame: Duration.zero,
        );
        final clock = AnswerClock(now: () => now);
        final call = activity.begin(url: 'http://127.0.0.1:8081', model: 'q');
        now = now.add(const Duration(milliseconds: 730));
        for (var i = 0; i < 97; i++) {
          call.onEvent(_text('ab'));
          clock.onChunk('ab');
          now = now.add(const Duration(milliseconds: 23));
        }
        call.end(CallEnd.ok);

        final last = activity.value.lastCompleted!;
        expect(last.finalTokensPerSecond, isNotNull);
        expect(last.finalRateFromServer, isFalse);
        final line = clock.snapshot(call: last, done: true);
        expect(line.reportedTokensPerSecond, isNull);
        expect(line.measuredTokensPerSecond, last.finalTokensPerSecond);
        expect(line.tokensPerSecond, last.finalTokensPerSecond);
        // No usage: the tokens are the meter's calibrated estimate, «~».
        expect(line.isEstimate, isTrue);
        expect(line.outputTokens, last.outputTokens);
        expect(line.live, isFalse);
      },
    );

    test('a server rate is reported, not measured; usage makes it exact', () {
      var now = DateTime(2026, 10, 21, 9);
      final activity = InferenceActivity(now: () => now, frame: Duration.zero);
      final clock = AnswerClock(now: () => now);
      final call = activity.begin(url: 'http://127.0.0.1:8081', model: 'q');
      now = now.add(const Duration(milliseconds: 730));
      for (var i = 0; i < 97; i++) {
        call.onEvent(_text('ab'));
        clock.onChunk('ab');
        now = now.add(const Duration(milliseconds: 23));
      }
      call.onEvent({
        'choices': <Object?>[],
        'usage': {'prompt_tokens': 120, 'completion_tokens': 97},
        'timings': {
          'predicted_n': 97,
          'prompt_n': 120,
          'predicted_per_second': 41.3,
        },
      });
      call.end(CallEnd.ok);

      final last = activity.value.lastCompleted!;
      expect(last.finalRateFromServer, isTrue);
      final line = clock.snapshot(call: last, done: true);
      expect(line.reportedTokensPerSecond, 41.3);
      expect(line.measuredTokensPerSecond, isNull);
      expect(line.tokensPerSecond, last.finalTokensPerSecond);
      expect(line.completionTokens, 97);
      expect(line.promptTokens, 120);
      expect(line.isEstimate, isFalse);
      expect(answerMetaLine(line), startsWith('97 token · 41 tok/s · '));
    });

    test('live, the line takes the calibrated tokens and the 2 s speed', () {
      var now = DateTime(2026, 10, 21, 9);
      final activity = InferenceActivity(now: () => now, frame: Duration.zero);
      final clock = AnswerClock(now: () => now);
      final call = activity.begin(url: 'http://127.0.0.1:8081', model: 'q');
      now = now.add(const Duration(seconds: 1));
      for (var i = 0; i < 60; i++) {
        call.onEvent(_text('ab'));
        clock.onChunk('ab');
        now = now.add(const Duration(milliseconds: 25));
      }
      final open = activity.value.open.single;
      expect(open.tokensPerSecond, isNotNull);
      final live = clock.snapshot(call: open);
      expect(live.live, isTrue);
      expect(live.measuredTokensPerSecond, open.tokensPerSecond);
      expect(live.estimatedTokens, open.outputTokens);
      expect(live.completionTokens, isNull);
      expect(live.reportedTokensPerSecond, isNull);
      // The clock keeps the times.
      expect(live.firstTokenMs, 1000);
      call.end(CallEnd.cancelled);
    });
  });

  group('metered speed', () {
    // The plan's binding invariant: no reader text ever reads «0 tok/s».
    final zero = RegExp(r'\b0([.,]0)? tok/s');

    test('live, warming up: the meter withholds the speed, the line too', () {
      var now = DateTime(2026, 10, 21, 9);
      final activity = InferenceActivity(now: () => now, frame: Duration.zero);
      final clock = AnswerClock(now: () => now);
      final call = activity.begin(url: 'http://127.0.0.1:8081', model: 'q');
      now = now.add(const Duration(seconds: 1));
      for (var i = 0; i < 2; i++) {
        call.onEvent(_text('ab'));
        clock.onChunk('ab');
        now = now.add(const Duration(milliseconds: 100));
      }
      final open = activity.value.open.single;
      expect(open.tokensPerSecond, isNull, reason: 'under 0,5 s and 4 tokens');
      final live = clock.snapshot(call: open);
      expect(live.metered, isTrue);
      expect(live.measuredTokensPerSecond, isNull);
      // Before: 2 tokens over the clock's 200 ms read «~10 tok/s».
      expect(live.tokensPerSecond, isNull);
      expect(answerMetaLine(live), isNot(contains('tok/s')));
      call.end(CallEnd.cancelled);
    });

    test('live, in a stall: the speed is hidden and the line keeps quiet', () {
      var now = DateTime(2026, 10, 21, 9);
      final activity = InferenceActivity(now: () => now, frame: Duration.zero);
      final clock = AnswerClock(now: () => now);
      final call = activity.begin(url: 'http://127.0.0.1:8081', model: 'q');
      now = now.add(const Duration(seconds: 1));
      for (var i = 0; i < 60; i++) {
        call.onEvent(_text('ab'));
        clock.onChunk('ab');
        now = now.add(const Duration(milliseconds: 25));
      }
      expect(activity.value.open.single.tokensPerSecond, isNotNull);
      now = now.add(const Duration(seconds: 3));
      final stalled = call.snapshot(now);
      expect(stalled.silentFor, isNotNull);
      expect(stalled.tokensPerSecond, isNull);
      final live = clock.snapshot(call: stalled);
      expect(live.metered, isTrue);
      // Before: 60 tokens over 4,5 s read «~13 tok/s» while nothing moved.
      expect(live.tokensPerSecond, isNull);
      expect(answerMetaLine(live), isNot(contains('tok/s')));
      call.end(CallEnd.cancelled);
    });

    test('done under the warm-up: no final rate, and not the clock\'s', () {
      var now = DateTime(2026, 10, 21, 9);
      final activity = InferenceActivity(now: () => now, frame: Duration.zero);
      final clock = AnswerClock(now: () => now);
      final call = activity.begin(url: 'http://127.0.0.1:8081', model: 'q');
      now = now.add(const Duration(seconds: 1));
      for (var i = 0; i < 3; i++) {
        call.onEvent(_text('ab'));
        clock.onChunk('ab');
        now = now.add(const Duration(milliseconds: 100));
      }
      call.end(CallEnd.ok);
      final done = call.snapshot(now);
      expect(done.finalTokensPerSecond, isNull, reason: '3 tokens < 4');
      final line = clock.snapshot(call: done, done: true);
      expect(line.metered, isTrue);
      expect(line.live, isFalse);
      // Before: 3 tokens over 200 ms read «~15 tok/s».
      expect(line.tokensPerSecond, isNull);
      expect(answerMetaLine(line), isNot(contains('tok/s')));
    });

    test('a metered answer with a rate shows it: measured, then reported', () {
      const measured = AnswerStats(
        totalMs: 11000,
        firstTokenMs: 1000,
        estimatedTokens: 400,
        measuredTokensPerSecond: 38.4,
        metered: true,
      );
      expect(measured.tokensPerSecond, 38.4);
      const reported = AnswerStats(
        totalMs: 11000,
        firstTokenMs: 1000,
        estimatedTokens: 400,
        reportedTokensPerSecond: 41,
        measuredTokensPerSecond: 38.4,
        metered: true,
      );
      expect(reported.tokensPerSecond, 41);
    });

    test('persisted: a metered answer stays quiet after a reload', () {
      const s = AnswerStats(
        totalMs: 9000,
        firstTokenMs: 700,
        estimatedTokens: 210,
        metered: true,
      );
      expect(s.tokensPerSecond, isNull);
      final json = s.toJson();
      expect(json['metered'], isTrue);
      final back = AnswerStats.fromJson(json);
      expect(back.metered, isTrue);
      expect(back.tokensPerSecond, isNull);
      expect(back.toJson(), json);

      // An old history has no key: it reads as before, computed.
      final old = AnswerStats.fromJson({
        'totalMs': 9000,
        'firstTokenMs': 700,
        'estimatedTokens': 210,
      });
      expect(old.metered, isFalse);
      expect(old.tokensPerSecond, closeTo(210 / 8.3, 0.01));
    });

    test('never «0 tok/s»: under 0,5 the speed is not a number', () {
      // The computed fallback: 1 token over 3 s used to round to «~0».
      const computed = AnswerStats(
        totalMs: 4000,
        firstTokenMs: 1000,
        estimatedTokens: 1,
      );
      // The meter's final rate: 4 tokens over a minute.
      const measured = AnswerStats(
        totalMs: 61000,
        firstTokenMs: 1000,
        estimatedTokens: 4,
        measuredTokensPerSecond: 4 / 60,
        metered: true,
      );
      // The server's own rate for a one-token answer.
      const reported = AnswerStats(
        totalMs: 4000,
        firstTokenMs: 1000,
        estimatedTokens: 1,
        completionTokens: 1,
        reportedTokensPerSecond: 0.3,
        metered: true,
      );
      for (final s in [computed, measured, reported]) {
        expect(s.tokensPerSecond, isNull);
        expect(answerMetaLine(s), isNot(matches(zero)));
        expect(answerMetaLine(s), isNot(contains('tok/s')));
      }
      // At the threshold it is a number, and it rounds up, never to 0.
      const edge = AnswerStats(
        totalMs: 3000,
        firstTokenMs: 1000,
        estimatedTokens: 1,
      );
      expect(edge.tokensPerSecond, 0.5);
      expect(answerMetaLine(edge), '~1 token · ~1 tok/s · 3 s');
    });
  });

  group('formatting', () {
    test('compact counts and durations in Italian', () {
      expect(formatTokens(950), '950');
      expect(formatTokens(1240), '1,2k');
      expect(formatDurationMs(800), '0,8 s');
      expect(formatDurationMs(12400), '12 s');
      expect(formatDurationMs(95000), '1 min 35 s');
    });

    test('the meta line says what it knows and marks estimates', () {
      const reported = AnswerStats(
        totalMs: 18000,
        firstTokenMs: 1000,
        thinkingMs: 6000,
        estimatedTokens: 700,
        completionTokens: 1240,
        promptTokens: 300,
        reportedTokensPerSecond: 41,
      );
      expect(answerMetaLine(reported), '1,2k token · 41 tok/s · 18 s');

      const estimated = AnswerStats(
        totalMs: 11000,
        firstTokenMs: 1000,
        estimatedTokens: 400,
      );
      expect(answerMetaLine(estimated), '~400 token · ~40 tok/s · 11 s');
    });
  });
}
