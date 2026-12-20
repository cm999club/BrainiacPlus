import 'dart:async';

import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/reasoning_panel.dart';
import 'package:flutter_test/flutter_test.dart';

/// A clock the test moves by hand: every timestamp the meter sees comes
/// from here, so speeds and stalls are exact arithmetic, never wall time.
class _Clock {
  DateTime t = DateTime(2026, 10, 21, 12);
  DateTime now() => t;
  void tick(Duration d) => t = t.add(d);
  void tickMs(int ms) => tick(Duration(milliseconds: ms));
}

InferenceActivity _meter(_Clock c) =>
    InferenceActivity(now: c.now, frame: Duration.zero);

const _url = 'http://127.0.0.1:8081';
const _model = 'qwen3.8-27b';

InferenceCall _begin(InferenceActivity a, {bool streaming = true}) =>
    a.begin(url: _url, model: _model, streaming: streaming);

Map<String, Object?> _delta(Map<String, Object?> delta, {String? finish}) => {
  'id': 'x',
  'object': 'chat.completion.chunk',
  'choices': [
    {'index': 0, 'delta': delta, 'finish_reason': finish},
  ],
};

Map<String, Object?> _content(String s) => _delta({'content': s});
Map<String, Object?> _thought(String s) => _delta({'reasoning_content': s});
Map<String, Object?> _tool(String name, String args, {int index = 0}) =>
    _delta({
      'tool_calls': [
        {
          'index': index,
          'id': 'call_$index',
          'type': 'function',
          'function': {'name': name, 'arguments': args},
        },
      ],
    });

/// A chunk that carries an exact cumulative token count, the llama-server
/// `timings_per_token` shape: four characters of text and `predicted_n`.
Map<String, Object?> _exactPiece(int predictedN, {String text = 'abcd'}) => {
  'choices': [
    {
      'index': 0,
      'delta': {'content': text},
    },
  ],
  'timings': {'predicted_n': predictedN},
};

Map<String, Object?> _usage({
  int? prompt,
  int? completion,
  double? rate,
  int? promptN,
  int? cacheN,
}) => {
  'choices': const [],
  if (prompt != null || completion != null)
    'usage': {'prompt_tokens': ?prompt, 'completion_tokens': ?completion},
  if (rate != null || promptN != null || cacheN != null)
    'timings': {
      'predicted_per_second': ?rate,
      'prompt_n': ?promptN,
      'cache_n': ?cacheN,
    },
};

/// Feeds exact one-token pieces at [tps] tokens per second for [span].
/// Returns the cumulative count after the last piece.
int _streamExact(
  InferenceCall call,
  _Clock c, {
  required double tps,
  required Duration span,
  int from = 0,
}) {
  final gapUs = (1e6 / tps).round();
  final pieces = (span.inMicroseconds / gapUs).round();
  var n = from;
  for (var i = 0; i < pieces; i++) {
    c.tick(Duration(microseconds: gapUs));
    call.onEvent(_exactPiece(++n));
  }
  return n;
}

/// Feeds estimated pieces (no server count) of [chars] characters each,
/// [tokensPerPiece] nominal tokens per piece at [tps] tokens per second.
void _streamEstimated(
  InferenceCall call,
  _Clock c, {
  required double tps,
  required Duration span,
  int chars = 4,
  int tokensPerPiece = 1,
}) {
  final gapUs = (1e6 * tokensPerPiece / tps).round();
  final pieces = (span.inMicroseconds / gapUs).round();
  for (var i = 0; i < pieces; i++) {
    c.tick(Duration(microseconds: gapUs));
    call.onEvent(_content('x' * chars));
  }
}

void main() {
  group('RateMeter', () {
    test('50 tok/s costanti → 50 ± 1 dopo 3 s', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      call.onEvent(_exactPiece(1)); // first token: the clock of generation
      _streamExact(call, c, tps: 50, span: const Duration(seconds: 3), from: 1);
      expect(a.value.current!.tokensPerSecond, closeTo(50, 1));
      expect(a.callOf(null), isNull); // no scope, nothing to attribute
    });

    test(
      '50 → 20 tok/s: entro il 37 % dello scarto dopo 2 s, 5 % dopo 6 s',
      () {
        final c = _Clock();
        final a = _meter(c);
        final call = _begin(a);
        call.onEvent(_exactPiece(1));
        var n = _streamExact(
          call,
          c,
          tps: 50,
          span: const Duration(seconds: 3),
          from: 1,
        );
        n = _streamExact(
          call,
          c,
          tps: 20,
          span: const Duration(seconds: 2),
          from: n,
        );
        final after2 = a.value.current!.tokensPerSecond!;
        expect(after2 - 20, lessThanOrEqualTo(0.37 * 30));
        expect(after2, greaterThan(20));
        _streamExact(
          call,
          c,
          tps: 20,
          span: const Duration(seconds: 4),
          from: n,
        );
        final after6 = a.value.current!.tokensPerSecond!;
        expect(after6 - 20, lessThanOrEqualTo(0.05 * 30));
      },
    );

    test('un blocco di 10 token a Δt = 0 non legge mai oltre il doppio', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      call.onEvent(_exactPiece(1));
      var n = _streamExact(
        call,
        c,
        tps: 50,
        span: const Duration(seconds: 2),
        from: 1,
      );
      // Ten tokens in one network read, at the same instant as the last.
      n += 10;
      call.onEvent(_exactPiece(n));
      var worst = a.value.current!.tokensPerSecond!;
      final gapUs = (1e6 / 50).round();
      for (var i = 0; i < 50; i++) {
        c.tick(Duration(microseconds: gapUs));
        call.onEvent(_exactPiece(++n));
        final v = a.value.current!.tokensPerSecond!;
        if (v > worst) worst = v;
      }
      expect(worst, lessThan(100));
      expect(worst, greaterThan(45));
    });

    test('un primo pezzo di 10 token non gonfia la velocità', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      call.onEvent(_exactPiece(10));
      var n = 10;
      final gapUs = (1e6 / 50).round();
      var worst = 0.0;
      for (var i = 0; i < 100; i++) {
        c.tick(Duration(microseconds: gapUs));
        call.onEvent(_exactPiece(++n));
        final v = a.value.current!.tokensPerSecond;
        if (v != null && v > worst) worst = v;
      }
      expect(worst, lessThan(100));
    });

    test('null in riscaldamento: prima di 0,5 s e di 4 token', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      expect(a.value.current!.tokensPerSecond, isNull);
      call.onEvent(_exactPiece(1));
      expect(a.value.current!.tokensPerSecond, isNull);
      // Three tokens in 0.6 s: time is there, tokens are not.
      c.tickMs(300);
      call.onEvent(_exactPiece(2));
      c.tickMs(300);
      call.onEvent(_exactPiece(3));
      expect(a.value.current!.tokensPerSecond, isNull);
      // Four tokens in 0.3 s: tokens are there, time is not.
      final c2 = _Clock();
      final a2 = _meter(c2);
      final call2 = _begin(a2);
      call2.onEvent(_exactPiece(1));
      for (var n = 2; n <= 4; n++) {
        c2.tickMs(100);
        call2.onEvent(_exactPiece(n));
      }
      expect(a2.value.current!.tokensPerSecond, isNull);
      // A fifth token at 0.5 s: a number.
      c2.tickMs(200);
      call2.onEvent(_exactPiece(5));
      expect(a2.value.current!.tokensPerSecond, isNotNull);
      // The boundary itself: the fourth token at exactly 0.5 s of
      // generation is the first instant with a number.
      final c3 = _Clock();
      final a3 = _meter(c3);
      final call3 = _begin(a3);
      call3.onEvent(_exactPiece(1));
      c3.tickMs(100);
      call3.onEvent(_exactPiece(2));
      c3.tickMs(100);
      call3.onEvent(_exactPiece(3));
      expect(a3.value.current!.tokensPerSecond, isNull);
      c3.tickMs(300);
      call3.onEvent(_exactPiece(4));
      expect(a3.value.current!.generation, InferenceCall.warmUp);
      expect(a3.value.current!.outputTokens, InferenceCall.warmUpTokens);
      expect(a3.value.current!.tokensPerSecond, isNotNull);
    });

    test('mai un numero sotto 0,5 tok/s', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      call.onEvent(_exactPiece(1));
      for (var n = 2; n <= 8; n++) {
        c.tick(const Duration(seconds: 5)); // 0.2 tok/s
        call.onEvent(_exactPiece(n));
      }
      final s = a.value.current!;
      expect(s.tokensPerSecond, isNull);
      expect(s.silentFor, isNull);
      expect(s.outputTokens, 8);
    });

    test('in silenzio il valore resta quello dell\'ultimo pezzo', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      call.onEvent(_exactPiece(1));
      _streamExact(call, c, tps: 50, span: const Duration(seconds: 2), from: 1);
      final atPiece = a.value.current!.tokensPerSecond!;
      c.tickMs(1500);
      final later = a.value.current!;
      expect(later.tokensPerSecond, atPiece);
      expect(later.silentFor, isNull);
    });
  });

  group('stallo', () {
    test('2,5 s di silenzio dopo 50 tok/s → silentFor, velocità null', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      call.onEvent(_exactPiece(1));
      _streamExact(call, c, tps: 50, span: const Duration(seconds: 2), from: 1);
      c.tickMs(2500);
      final s = a.value.current!;
      expect(s.tokensPerSecond, isNull);
      expect(s.silentFor, const Duration(milliseconds: 2500));
    });

    test('dopo uno stream tipo ds4 (EWMA ~0,8 s) gli stessi 2,5 s no', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      call.onEvent(_exactPiece(1));
      for (var n = 2; n <= 12; n++) {
        c.tickMs(800);
        call.onEvent(_exactPiece(n));
      }
      c.tickMs(2500);
      final s = a.value.current!;
      expect(s.silentFor, isNull);
      expect(s.tokensPerSecond, closeTo(1.25, 0.05));
      c.tickMs(1000); // 3.5 s > max(2 s, 4 × 0.8 s)
      final later = a.value.current!;
      expect(later.tokensPerSecond, isNull);
      expect(later.silentFor, const Duration(milliseconds: 3500));
    });

    test('nessuno stallo prima della prima parola: è il prefill', () {
      final c = _Clock();
      final a = _meter(c);
      _begin(a);
      c.tick(const Duration(seconds: 30));
      final s = a.value.current!;
      expect(s.silentFor, isNull);
      expect(s.phase, InferencePhase.reading);
      expect(s.elapsed(c.now()), const Duration(seconds: 30));
    });
  });

  group('stima', () {
    test('stream a un token per pezzo → k ≈ 1', () {
      final c = _Clock();
      final a = _meter(c);
      for (var round = 0; round < 2; round++) {
        final call = _begin(a);
        _streamEstimated(call, c, tps: 50, span: const Duration(seconds: 2));
        call.onEvent(_usage(prompt: 10, completion: 100));
        call.end(CallEnd.ok);
      }
      final cal = a.calibration(url: _url, model: _model);
      expect(cal.k, closeTo(1, 0.01));
      expect(cal.c, closeTo(4, 0.01));
    });

    test(
      '3 token per delta con usage → la chiamata dopo stima entro il 5 %',
      () {
        final c = _Clock();
        final a = _meter(c);
        // Ollama-like: 40 deltas of 15 characters, 120 tokens reported.
        for (var round = 0; round < 4; round++) {
          final call = _begin(a);
          _streamEstimated(
            call,
            c,
            tps: 30,
            span: const Duration(seconds: 4),
            chars: 15,
            tokensPerPiece: 3,
          );
          call.onEvent(_usage(prompt: 10, completion: 120));
          call.end(CallEnd.ok);
        }
        final call = _begin(a);
        _streamEstimated(
          call,
          c,
          tps: 30,
          span: const Duration(seconds: 4),
          chars: 15,
          tokensPerPiece: 3,
        );
        final s = a.value.current!;
        expect(s.outputExact, isFalse);
        expect(s.outputTokens, closeTo(120, 6));
      },
    );

    test('un delta di strumento da 3 000 caratteri → contato dai caratteri, '
        'e k non impara da quella chiamata', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      c.tickMs(100);
      call.onEvent(_tool('write_file', 'x' * 3000));
      var s = a.value.current!;
      expect(s.outputTokens, 750);
      expect(s.outputExact, isFalse);
      expect(s.phase, InferencePhase.calling);
      call.onEvent(_usage(prompt: 10, completion: 800));
      call.end(CallEnd.ok);
      final cal = a.calibration(url: _url, model: _model);
      expect(cal.k, 1);
      expect(cal.c, closeTo(3.875, 0.001));
      // The next call, with one short piece, is not read as 400 tokens.
      final next = _begin(a);
      next.onEvent(_content('abcd'));
      s = a.value.current!;
      expect(s.outputTokens, 1);
    });

    test('una chat() senza flusso insegna c ma non k: il corpo è un pezzo '
        'solo, e il primo pezzo della chiamata dopo vale 1 token', () {
      final c = _Clock();
      final a = _meter(c);
      final plain = _begin(a, streaming: false);
      c.tick(const Duration(seconds: 2));
      // 240 characters for 40 tokens: a body is one piece, the whole
      // message at once, so pieces say nothing about tokens per delta.
      plain.onResponse({
        'choices': [
          {
            'index': 0,
            'message': {'role': 'assistant', 'content': 'x' * 240},
            'finish_reason': 'stop',
          },
        ],
        'usage': {'prompt_tokens': 12, 'completion_tokens': 40},
      });
      plain.end(CallEnd.ok);
      final cal = a.calibration(url: _url, model: _model);
      expect(cal.k, 1);
      expect(cal.c, closeTo(5, 1e-9)); // ½·4 + ½·240/40
      final next = _begin(a);
      c.tickMs(100);
      next.onEvent(_content('abcd'));
      final s = a.value.current!;
      expect(s.outputTokens, 1);
      expect(s.outputExact, isFalse);
    });

    test('senza usage resta «~»', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      _streamEstimated(call, c, tps: 50, span: const Duration(seconds: 2));
      call.end(CallEnd.ok);
      final s = a.value.lastCompleted!;
      expect(s.outputExact, isFalse);
      expect(s.outputTokens, 100);
      expect(s.finalRateFromServer, isFalse);
      expect(s.finalTokensPerSecond, closeTo(50, 1));
    });

    test('passaggio stima → esatto con l\'usage, senza salto', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      _streamEstimated(call, c, tps: 50, span: const Duration(seconds: 2));
      final before = a.value.current!;
      expect(before.outputTokens, 100);
      call.onEvent(_usage(prompt: 10, completion: 120));
      final after = a.value.current!;
      expect(after.outputTokens, 120);
      expect(after.outputExact, isTrue);
      expect(after.promptTokens, 10);
      expect(after.tokensPerSecond, before.tokensPerSecond);
    });

    test('passaggio stima → esatto con predicted_n per pezzo, senza salto', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      _streamEstimated(call, c, tps: 50, span: const Duration(seconds: 2));
      final before = a.value.current!.tokensPerSecond!;
      var n = 130; // the server counted more than the estimate
      final gapUs = (1e6 / 50).round();
      for (var i = 0; i < 25; i++) {
        c.tick(Duration(microseconds: gapUs));
        call.onEvent(_exactPiece(n++));
        final s = a.value.current!;
        expect(s.outputExact, isTrue);
        expect(s.tokensPerSecond, closeTo(before, before * 0.1));
      }
      expect(a.value.current!.outputTokens, 154);
    });

    test('un pezzo stimato dopo un conteggio esatto riporta il «~»', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      c.tickMs(10);
      call.onEvent(_exactPiece(1));
      c.tickMs(20);
      call.onEvent(_exactPiece(2));
      expect(a.value.current!.outputExact, isTrue);
      c.tickMs(20);
      call.onEvent(_content('abcd'));
      final s = a.value.current!;
      expect(s.outputExact, isFalse);
      expect(s.outputTokens, 3);
    });
  });

  group('fasi', () {
    test('pensiero → thinking, testo → writing, strumenti → calling', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      expect(a.value.current!.phase, InferencePhase.reading);
      c.tickMs(100);
      call.onEvent(_thought('Let me '));
      call.onEvent(_thought('see.'));
      var s = a.value.current!;
      expect(s.phase, InferencePhase.thinking);
      expect(s.reasoningTail, 'Let me see.');
      expect(s.timeToFirstToken, const Duration(milliseconds: 100));
      c.tickMs(500);
      call.onEvent(_content('Hello'));
      s = a.value.current!;
      expect(s.phase, InferencePhase.writing);
      expect(s.thinking, const Duration(milliseconds: 500));
      call.onEvent(_tool('write_file', '{"path":'));
      call.onEvent(_tool('write_file', '"a.txt"}'));
      call.onEvent(_tool('run', '{}', index: 1));
      s = a.value.current!;
      expect(s.phase, InferencePhase.calling);
      expect(s.toolNames, ['write_file', 'run']);
      // Six pieces, 34 characters: max(6 · 1, 34 / 4) rounds to 9.
      expect(s.outputTokens, 9);
      call.onEvent(_delta({}, finish: 'tool_calls'));
      expect(a.value.current!.finishReason, 'tool_calls');
    });

    test('<think> nel content → thinking, il testo va nella coda', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      c.tickMs(10);
      call.onEvent(_content('<think>'));
      var s = a.value.current!;
      expect(s.phase, InferencePhase.thinking);
      expect(s.firstTokenAt, isNotNull);
      call.onEvent(_content('ponder'));
      call.onEvent(_content('ing'));
      s = a.value.current!;
      expect(s.phase, InferencePhase.thinking);
      expect(s.reasoningTail, 'pondering');
      call.onEvent(_content('</think>Answer'));
      s = a.value.current!;
      expect(s.phase, InferencePhase.writing);
      expect(s.reasoningTail, 'pondering');
      // Four pieces of text, the markers do not count as characters.
      expect(s.outputTokens, 4);
    });

    test('un pensiero in un solo delta coi marcatori', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      call.onEvent(_content('<think>deep</think>out'));
      final s = a.value.current!;
      expect(s.phase, InferencePhase.writing);
      expect(s.reasoningTail, 'deep');
      expect(s.thinking, isNotNull);
    });

    test('il chunk col solo role non chiude il prefill', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      call.onEvent(_delta({'role': 'assistant', 'content': ''}));
      call.onEvent(_delta({'content': null, 'reasoning_content': null}));
      final s = a.value.current!;
      expect(s.phase, InferencePhase.reading);
      expect(s.firstTokenAt, isNull);
      expect(s.outputTokens, 0);
    });

    test('coda ≤ 6 000 caratteri con 50 000 in ingresso, tiene la fine', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      for (var i = 0; i < 500; i++) {
        call.onEvent(_thought(i.toString().padLeft(4, '0') * 25));
      }
      final tail = a.value.current!.reasoningTail;
      expect(tail.length, lessThanOrEqualTo(6000));
      expect(tail.length, greaterThan(5000));
      expect(tail, endsWith('0499'));
      expect(InferenceCall.tailChars, ReasoningPanel.liveTailChars);
    });

    test('un evento che non è una mappa non fa nulla', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      call.onEvent(null);
      call.onEvent('data');
      call.onEvent([1, 2]);
      call.onEvent({'choices': 'no'});
      call.onEvent({
        'choices': [1],
      });
      expect(a.value.current!.phase, InferencePhase.reading);
    });
  });

  group('usage, timings, prompt_progress', () {
    test('usage → prompt e output esatti', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      call.onEvent(_content('abcd'));
      call.onEvent(_usage(prompt: 1234, completion: 7));
      final s = a.value.current!;
      expect(s.promptTokens, 1234);
      expect(s.promptReread, isNull);
      expect(s.outputTokens, 7);
      expect(s.outputExact, isTrue);
      expect(s.contextTokens, 1241);
    });

    test('prompt_n + cache_n senza usage; promptReread = prompt_n', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      call.onEvent(_usage(promptN: 400, cacheN: 1800));
      var s = a.value.current!;
      expect(s.promptTokens, 2200);
      expect(s.promptReread, 400);
      // The usage, when it comes, is the whole context.
      call.onEvent(_usage(prompt: 2205, completion: 3));
      s = a.value.current!;
      expect(s.promptTokens, 2205);
      expect(s.promptReread, 400);
    });

    test('prompt_progress nelle due forme → fraction, prefill aperto', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      call.onEvent({
        'choices': const [],
        'prompt_progress': {
          'total': 6000,
          'cache': 1000,
          'processed': 3000,
          'time_ms': 900,
        },
      });
      var s = a.value.current!;
      expect(s.promptProgress, isNotNull);
      expect(s.promptProgress!.fraction, closeTo(0.4, 1e-9));
      expect(s.phase, InferencePhase.reading);
      expect(s.firstTokenAt, isNull);
      call.onEvent({
        'choices': [
          {'index': 0, 'delta': <String, Object?>{}},
        ],
        'prompt_progress': {'total': 6000, 'cache': 1000, 'processed': 6000},
      });
      s = a.value.current!;
      expect(s.promptProgress!.fraction, 1.0);
      expect(s.phase, InferencePhase.reading);
    });

    test('PromptProgress.fraction è fra 0 e 1 anche con numeri strani', () {
      expect(
        const PromptProgress(total: 100, cached: 100, processed: 100).fraction,
        1.0,
      );
      expect(
        const PromptProgress(total: 100, cached: 20, processed: 10).fraction,
        0.0,
      );
      expect(
        const PromptProgress(total: 100, cached: 0, processed: 300).fraction,
        1.0,
      );
    });

    test('timings.predicted_per_second → velocità finale del server', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      _streamEstimated(call, c, tps: 50, span: const Duration(seconds: 1));
      call.onEvent(_usage(prompt: 5, completion: 50, rate: 41.5));
      call.end(CallEnd.ok);
      final s = a.value.lastCompleted!;
      expect(s.finalTokensPerSecond, 41.5);
      expect(s.finalRateFromServer, isTrue);
      expect(s.end, CallEnd.ok);
      expect(s.open, isFalse);
    });
  });

  group('reset e lastCompleted', () {
    test('la seconda chiamata parte da 0; lastCompleted è la prima', () {
      final c = _Clock();
      final a = _meter(c);
      final first = _begin(a);
      c.tickMs(100);
      first.onEvent(_thought('hm'));
      _streamEstimated(first, c, tps: 50, span: const Duration(seconds: 2));
      first.end(CallEnd.ok);
      final second = _begin(a);
      final s = a.value.current!;
      expect(s.id, isNot(a.value.lastCompleted!.id));
      expect(s.outputTokens, 0);
      expect(s.tokensPerSecond, isNull);
      expect(s.phase, InferencePhase.reading);
      expect(s.reasoningTail, isEmpty);
      expect(s.toolNames, isEmpty);
      expect(a.value.lastCompleted!.outputTokens, 101);
      expect(a.value.open.map((o) => o.id), [s.id]);
      second.end(CallEnd.ok);
      expect(a.value.open, isEmpty);
      expect(a.value.busy, isFalse);
    });

    test('un errore non sostituisce lastCompleted', () {
      final c = _Clock();
      final a = _meter(c);
      final first = _begin(a);
      _streamEstimated(first, c, tps: 50, span: const Duration(seconds: 2));
      first.end(CallEnd.ok);
      final firstId = a.value.lastCompleted!.id;
      final failing = _begin(a);
      _streamEstimated(failing, c, tps: 50, span: const Duration(seconds: 2));
      failing.end(CallEnd.error);
      expect(a.value.lastCompleted!.id, firstId);
    });

    test('un annullamento sotto 32 token o sotto 1 s non la sostituisce', () {
      final c = _Clock();
      final a = _meter(c);
      expect(a.value.lastCompleted, isNull);
      final short = _begin(a);
      _streamEstimated(short, c, tps: 10, span: const Duration(seconds: 2));
      short.end(CallEnd.cancelled); // 20 tokens
      expect(a.value.lastCompleted, isNull);
      final quick = _begin(a);
      _streamEstimated(
        quick,
        c,
        tps: 100,
        span: const Duration(milliseconds: 800),
      );
      quick.end(CallEnd.cancelled); // 80 tokens in 0.79 s
      expect(a.value.lastCompleted, isNull);
      final enough = _begin(a);
      _streamEstimated(enough, c, tps: 40, span: const Duration(seconds: 2));
      enough.end(CallEnd.cancelled); // 80 tokens in 1.975 s
      expect(a.value.lastCompleted?.id, enough.id);
      expect(a.value.lastCompleted!.end, CallEnd.cancelled);
    });

    test('un annullamento a 32 token e 1 s esatti è «ultima»; '
        'a 31 token o a 999 ms no', () {
      final c = _Clock();
      final a = _meter(c);
      // One-token pieces: the first starts the generation clock, the next
      // come every 30 ms, and the last gap lands the final piece exactly
      // where the case wants it.
      InferenceCall cancelled({required int tokens, required int lastGapMs}) {
        final call = _begin(a);
        c.tickMs(100);
        call.onEvent(_content('abcd'));
        for (var i = 2; i < tokens; i++) {
          c.tickMs(30);
          call.onEvent(_content('abcd'));
        }
        c.tickMs(lastGapMs);
        call.onEvent(_content('abcd'));
        call.end(CallEnd.cancelled);
        return call;
      }

      // 31 tokens, 29 × 30 ms + 130 ms = 1 000 ms of generation.
      final oneShort = cancelled(tokens: 31, lastGapMs: 130);
      expect(a.value.lastCompleted, isNull);
      // 32 tokens, 30 × 30 ms + 99 ms = 999 ms.
      final oneMsShort = cancelled(tokens: 32, lastGapMs: 99);
      expect(a.value.lastCompleted, isNull);
      // 32 tokens, 30 × 30 ms + 100 ms = 1 000 ms: both thresholds met.
      final exact = cancelled(tokens: 32, lastGapMs: 100);
      final last = a.value.lastCompleted!;
      expect(last.id, exact.id);
      expect(last.id, isNot(oneShort.id));
      expect(last.id, isNot(oneMsShort.id));
      expect(last.outputTokens, InferenceActivity.lastCompletedMinTokens);
      expect(last.generation, InferenceActivity.lastCompletedMinGeneration);
      expect(last.end, CallEnd.cancelled);
      // Below either threshold again: the exact one stays «ultima».
      cancelled(tokens: 31, lastGapMs: 130);
      cancelled(tokens: 32, lastGapMs: 99);
      expect(a.value.lastCompleted!.id, exact.id);
    });

    test('una chiamata ok senza velocità finale non è «ultima»', () {
      final c = _Clock();
      final a = _meter(c);
      final tiny = _begin(a);
      tiny.onEvent(_content('ok'));
      tiny.end(CallEnd.ok);
      expect(a.value.lastCompleted, isNull);
    });

    test('end due volte non fa danni; gli eventi dopo end sono ignorati', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      _streamEstimated(call, c, tps: 50, span: const Duration(seconds: 2));
      call.end(CallEnd.ok);
      final endedAt = a.value.lastCompleted!.endedAt;
      c.tick(const Duration(seconds: 5));
      call.end(CallEnd.error);
      call.onEvent(_content('late'));
      call.servedBy('http://127.0.0.1:11434', 'other', reserve: true);
      final s = a.value.lastCompleted!;
      expect(s.end, CallEnd.ok);
      expect(s.endedAt, endedAt);
      expect(s.outputTokens, 100);
      expect(s.reserve, isFalse);
      expect(a.value.open, isEmpty);
    });

    test(
      'chat() senza flusso: niente numeri vivi, «ultima» solo coi timings',
      () {
        final c = _Clock();
        final a = _meter(c);
        final plain = _begin(a, streaming: false);
        c.tick(const Duration(seconds: 4));
        var s = a.value.current!;
        expect(s.streaming, isFalse);
        expect(s.tokensPerSecond, isNull);
        expect(s.silentFor, isNull);
        plain.onResponse({
          'choices': [
            {
              'index': 0,
              'message': {'role': 'assistant', 'content': 'hi'},
              'finish_reason': 'stop',
            },
          ],
          'usage': {'prompt_tokens': 12, 'completion_tokens': 40},
        });
        plain.end(CallEnd.ok);
        expect(a.value.lastCompleted, isNull);
        final timed = _begin(a, streaming: false);
        timed.onResponse({
          'choices': [
            {
              'index': 0,
              'message': {'role': 'assistant', 'content': 'hi'},
              'finish_reason': 'stop',
            },
          ],
          'usage': {'prompt_tokens': 12, 'completion_tokens': 40},
          'timings': {'predicted_per_second': 38.0, 'prompt_n': 12},
        });
        timed.end(CallEnd.ok);
        final last = a.value.lastCompleted!;
        expect(last.id, timed.id);
        expect(last.finalTokensPerSecond, 38.0);
        expect(last.finalRateFromServer, isTrue);
        expect(last.outputTokens, 40);
        expect(last.outputExact, isTrue);
        expect(last.promptTokens, 12);
        expect(last.finishReason, 'stop');
      },
    );

    test('servedBy sposta url e modello e accende la riserva', () {
      final c = _Clock();
      final a = _meter(c);
      final call = _begin(a);
      call.servedBy('http://127.0.0.1:11434', 'qwen3:8b', reserve: true);
      final s = a.value.current!;
      expect(s.backendUrl, 'http://127.0.0.1:11434');
      expect(s.model, 'qwen3:8b');
      expect(s.reserve, isTrue);
      expect(s.startedAt, c.now());
    });
  });

  group('ambiti', () {
    test('run attribuisce la chiamata all\'ambito', () async {
      final c = _Clock();
      final a = _meter(c);
      final scope = InferenceScope(ScopeKind.task, owner: 'ctl');
      expect(InferenceScope.current, isNull);
      await scope.run(() async {
        expect(InferenceScope.current, same(scope));
        final call = _begin(a);
        await Future<void>.delayed(Duration.zero);
        expect(InferenceScope.current, same(scope));
        call.end(CallEnd.ok);
      });
      expect(InferenceScope.current, isNull);
      final s = a.callOf(scope)!;
      expect(s.scope, same(scope));
      expect(s.open, isFalse);
      expect(scope.kind, ScopeKind.task);
      expect(scope.owner, 'ctl');
    });

    test('bind attribuisce un async* ascoltato nella zona', () async {
      final c = _Clock();
      final a = _meter(c);
      final scope = InferenceScope(ScopeKind.chat, owner: 'ctl');
      Stream<String> gen() async* {
        final call = _begin(a);
        yield 'a';
        await Future<void>.delayed(Duration.zero);
        yield 'b';
        call.end(CallEnd.ok);
      }

      final got = <String>[];
      await for (final piece in scope.bind(gen())) {
        got.add(piece);
        expect(InferenceScope.current, isNull); // the consumer stays outside
      }
      expect(got, ['a', 'b']);
      expect(a.callOf(scope)!.scope, same(scope));
    });

    test('bind: il finally di un async* gira nell\'ambito al break', () async {
      final scope = InferenceScope(ScopeKind.chat);
      final seen = <InferenceScope?>[];
      var cleaned = false;
      Stream<int> gen() async* {
        try {
          yield 1;
          yield 2;
          yield 3;
        } finally {
          seen.add(InferenceScope.current);
          cleaned = true;
        }
      }

      await for (final v in scope.bind(gen())) {
        if (v == 2) break;
      }
      expect(cleaned, isTrue);
      expect(seen, [same(scope)]);
    });

    test('bind inoltra errori e fine', () async {
      final scope = InferenceScope(ScopeKind.chat);
      Stream<int> gen() async* {
        yield 1;
        throw StateError('boom');
      }

      final got = <int>[];
      Object? error;
      try {
        await for (final v in scope.bind(gen())) {
          got.add(v);
        }
      } catch (e) {
        error = e;
      }
      expect(got, [1]);
      expect(error, isA<StateError>());
    });

    test('due ambiti insieme: ognuno vede solo la sua chiamata', () {
      final c = _Clock();
      final a = _meter(c);
      final chat = InferenceScope(ScopeKind.chat, owner: 'A');
      final research = InferenceScope(ScopeKind.research);
      late InferenceCall chatCall, researchCall;
      chat.run(() async => chatCall = _begin(a));
      research.run(() async => researchCall = _begin(a));
      c.tickMs(100);
      researchCall.onEvent(_content('abcd'));
      expect(a.callOf(chat)!.id, chatCall.id);
      expect(a.callOf(research)!.id, researchCall.id);
      expect(a.callOf(chat)!.outputTokens, 0);
      expect(a.callOf(research)!.outputTokens, 1);
      expect(a.value.open.length, 2);
      expect(a.totalsOf(InferenceScope(ScopeKind.background)), isNull);
      expect(a.callOf(InferenceScope(ScopeKind.background)), isNull);
    });

    test(
      'current è appiccicosa: la prima aperta con un pezzo, finché chiude',
      () {
        final c = _Clock();
        final a = _meter(c);
        final first = _begin(a);
        final second = _begin(a);
        // Nothing received yet: the oldest open one.
        expect(a.value.current!.id, first.id);
        c.tickMs(100);
        second.onEvent(_content('abcd'));
        expect(a.value.current!.id, second.id);
        first.onEvent(_content('abcd'));
        expect(a.value.current!.id, second.id); // sticky
        second.end(CallEnd.ok);
        expect(a.value.current!.id, first.id);
        first.end(CallEnd.ok);
        expect(a.value.current, isNull);
      },
    );

    test('ownOpen: l\'aperta più recente di quel proprietario', () {
      final c = _Clock();
      final a = _meter(c);
      final owner = Object();
      final other = Object();
      final mine = InferenceScope(ScopeKind.chat, owner: owner);
      final theirs = InferenceScope(ScopeKind.task, owner: other);
      late InferenceCall m1, m2, t1;
      mine.run(() async => m1 = _begin(a));
      theirs.run(() async => t1 = _begin(a));
      mine.run(() async => m2 = _begin(a));
      final snap = a.value;
      expect(snap.ownOpen(owner)!.id, m2.id);
      expect(snap.ownOpen(other)!.id, t1.id);
      expect(snap.ownOpen(Object()), isNull);
      m2.end(CallEnd.ok);
      expect(a.value.ownOpen(owner)!.id, m1.id);
      m1.end(CallEnd.ok);
      expect(a.value.ownOpen(owner), isNull);
      t1.end(CallEnd.ok);
    });

    test('totali sommati, exact, generationMs senza prefill', () {
      final c = _Clock();
      final a = _meter(c);
      final scope = InferenceScope(ScopeKind.task);
      expect(a.totalsOf(scope), isNull);
      late InferenceCall one, two;
      scope.run(() async => one = _begin(a));
      c.tick(const Duration(seconds: 3)); // prefill: not generation
      one.onEvent(_content('abcd'));
      _streamEstimated(one, c, tps: 50, span: const Duration(seconds: 2));
      // 101 tokens for 101 pieces: the calibration stays at k = 1, c = 4,
      // so the second call's estimate below is plain piece counting.
      one.onEvent(_usage(prompt: 1000, completion: 101, promptN: 300));
      one.end(CallEnd.ok);
      var t = a.totalsOf(scope)!;
      expect(t.calls, 1);
      expect(t.promptTokens, 1000);
      expect(t.promptReread, 300);
      expect(t.outputTokens, 101);
      expect(t.exact, isTrue);
      expect(t.generationMs, 2000);
      expect(t.generationRate, closeTo(50.5, 0.01));
      expect(t.lastContextTokens, 1101);
      scope.run(() async => two = _begin(a));
      c.tick(const Duration(seconds: 1));
      two.onEvent(_content('abcd'));
      _streamEstimated(two, c, tps: 50, span: const Duration(seconds: 1));
      // Live: the open call counts too, and is not exact yet.
      t = a.totalsOf(scope)!;
      expect(t.calls, 2);
      expect(t.outputTokens, 152);
      expect(t.exact, isFalse);
      expect(t.generationMs, 3000);
      two.end(CallEnd.ok);
      t = a.totalsOf(scope)!;
      expect(t.calls, 2);
      expect(t.promptTokens, 1000);
      expect(t.promptReread, 300);
      expect(t.outputTokens, 152);
      expect(t.exact, isFalse);
      expect(t.generation, const Duration(seconds: 3));
      expect(t.lastContextTokens, 1101);
    });

    test('generationRate solo da 500 ms di generazione', () {
      final c = _Clock();
      final a = _meter(c);
      final scope = InferenceScope(ScopeKind.task);
      late InferenceCall call;
      scope.run(() async => call = _begin(a));
      call.onEvent(_content('abcd'));
      c.tickMs(200);
      call.onEvent(_content('abcd'));
      call.end(CallEnd.ok);
      expect(a.totalsOf(scope)!.generationRate, isNull);
    });

    test('thoughtOf sopravvive a una chiamata che non pensa', () {
      final c = _Clock();
      final a = _meter(c);
      final scope = InferenceScope(ScopeKind.task);
      expect(a.thoughtOf(scope), isNull);
      late InferenceCall thinker, doer, thinker2;
      scope.run(() async => thinker = _begin(a));
      c.tickMs(100);
      thinker.onEvent(_thought('first idea'));
      var th = a.thoughtOf(scope)!;
      expect(th.callId, thinker.id);
      expect(th.text, 'first idea');
      expect(th.live, isTrue);
      c.tickMs(400);
      thinker.onEvent(_content('done'));
      th = a.thoughtOf(scope)!;
      expect(th.live, isFalse);
      expect(th.thinking, const Duration(milliseconds: 400));
      thinker.end(CallEnd.ok);
      scope.run(() async => doer = _begin(a));
      doer.onEvent(_tool('run', '{}'));
      th = a.thoughtOf(scope)!;
      expect(th.callId, thinker.id);
      expect(th.text, 'first idea');
      expect(th.live, isFalse);
      expect(a.value.thoughtOf(scope)!.callId, thinker.id);
      doer.end(CallEnd.ok);
      scope.run(() async => thinker2 = _begin(a));
      thinker2.onEvent(_thought('second'));
      th = a.thoughtOf(scope)!;
      expect(th.callId, thinker2.id);
      expect(th.text, 'second');
      expect(th.live, isTrue);
      thinker2.end(CallEnd.ok);
    });

    test('closeScope pota chiamata, totali e pensiero', () {
      final c = _Clock();
      final a = _meter(c);
      final scope = InferenceScope(ScopeKind.task);
      late InferenceCall call;
      scope.run(() async => call = _begin(a));
      call.onEvent(_thought('x'));
      call.end(CallEnd.ok);
      expect(a.callOf(scope), isNotNull);
      a.closeScope(scope);
      expect(a.callOf(scope), isNull);
      expect(a.totalsOf(scope), isNull);
      expect(a.thoughtOf(scope), isNull);
      expect(a.value.callOf(scope), isNull);
      expect(a.value.totalsOf(scope), isNull);
      expect(a.value.thoughtOf(scope), isNull);
      a.closeScope(scope); // twice: harmless
    });

    test('una chiamata che finisce dopo closeScope non lo resuscita', () {
      final c = _Clock();
      final a = _meter(c);
      final scope = InferenceScope(ScopeKind.task);
      late InferenceCall call;
      scope.run(() async => call = _begin(a));
      a.closeScope(scope);
      call.onEvent(_content('abcd'));
      call.end(CallEnd.ok);
      expect(a.callOf(scope), isNull);
      expect(a.totalsOf(scope), isNull);
      expect(a.value.open, isEmpty);
    });

    test('tetto di 32 ambiti: i più vecchi chiusi lasciano il posto', () {
      final c = _Clock();
      final a = _meter(c);
      final scopes = <InferenceScope>[];
      for (var i = 0; i < 40; i++) {
        final scope = InferenceScope(ScopeKind.background);
        scopes.add(scope);
        late InferenceCall call;
        scope.run(() async => call = _begin(a));
        call.end(CallEnd.ok);
      }
      expect(a.callOf(scopes.first), isNull);
      expect(a.callOf(scopes[7]), isNull);
      expect(a.callOf(scopes[8]), isNotNull);
      expect(a.callOf(scopes.last), isNotNull);
      expect(a.value.callOf(scopes.last), isNotNull);
    });

    test('un ambito con una chiamata aperta non viene sfrattato', () {
      final c = _Clock();
      final a = _meter(c);
      final live = InferenceScope(ScopeKind.task);
      late InferenceCall open;
      live.run(() async => open = _begin(a));
      for (var i = 0; i < 40; i++) {
        final scope = InferenceScope(ScopeKind.background);
        late InferenceCall call;
        scope.run(() async => call = _begin(a));
        call.end(CallEnd.ok);
      }
      expect(a.callOf(live)!.id, open.id);
      open.end(CallEnd.ok);
    });

    test('tetto: con 32 ambiti tutti aperti il 33° appena nato resta, '
        'e il primo chiuso lascia il posto al 34°', () {
      final c = _Clock();
      final a = _meter(c);
      final scopes = <InferenceScope>[];
      final older = <InferenceCall>[];
      for (var i = 0; i < InferenceActivity.maxScopes; i++) {
        final scope = InferenceScope(ScopeKind.background);
        scopes.add(scope);
        scope.run(() async => older.add(_begin(a)));
      }
      final fresh = InferenceScope(ScopeKind.task);
      late InferenceCall call;
      fresh.run(() async => call = _begin(a));
      // The scope being created is never the one evicted.
      expect(a.callOf(fresh)!.id, call.id);
      expect(a.totalsOf(fresh)!.calls, 1);
      expect(a.value.callOf(fresh)!.id, call.id);
      for (final scope in scopes) {
        expect(a.callOf(scope), isNotNull);
      }
      c.tickMs(100);
      call.onEvent(_content('abcd'));
      call.end(CallEnd.ok);
      // Closed, it stays until another scope needs the room.
      expect(a.callOf(fresh)!.id, call.id);
      expect(a.callOf(fresh)!.open, isFalse);
      final next = InferenceScope(ScopeKind.task);
      late InferenceCall nextCall;
      next.run(() async => nextCall = _begin(a));
      expect(a.callOf(fresh), isNull);
      expect(a.callOf(next)!.id, nextCall.id);
      for (final scope in scopes) {
        expect(a.callOf(scope), isNotNull);
      }
      for (final o in older) {
        o.end(CallEnd.ok);
      }
      nextCall.end(CallEnd.ok);
    });

    test('il valore è fresco senza ascoltatori', () {
      final c = _Clock();
      final a = _meter(c);
      _begin(a);
      c.tick(const Duration(seconds: 7));
      expect(a.value.current!.elapsed(c.now()), const Duration(seconds: 7));
      expect(a.value.takenAt, c.now());
    });

    test('scope: id crescenti e toString leggibile', () {
      final s1 = InferenceScope(ScopeKind.chat);
      final s2 = InferenceScope(ScopeKind.research);
      expect(s2.id, greaterThan(s1.id));
      expect(s1.toString(), contains('chat'));
    });
  });

  group('TokenCalibration', () {
    test('impara a metà passo e resta nei limiti', () {
      final cal = TokenCalibration();
      expect(cal.k, 1);
      expect(cal.c, 4);
      cal.learn(pieces: 10, chars: 1000, completion: 100, bigToolDelta: false);
      expect(cal.k, closeTo(5.5, 1e-9));
      expect(cal.c, closeTo(7, 1e-9));
      for (var i = 0; i < 20; i++) {
        cal.learn(
          pieces: 1,
          chars: 100000,
          completion: 100,
          bigToolDelta: false,
        );
      }
      expect(cal.k, 16);
      expect(cal.c, 8);
      for (var i = 0; i < 20; i++) {
        cal.learn(
          pieces: 1000,
          chars: 100,
          completion: 100,
          bigToolDelta: false,
        );
      }
      expect(cal.k, 0.5);
      expect(cal.c, 1.5);
    });

    test('non impara sotto 32 token né k da un blocco di strumento', () {
      final cal = TokenCalibration();
      cal.learn(pieces: 10, chars: 1000, completion: 31, bigToolDelta: false);
      expect(cal.k, 1);
      expect(cal.c, 4);
      cal.learn(pieces: 1, chars: 3000, completion: 800, bigToolDelta: true);
      expect(cal.k, 1);
      expect(cal.c, closeTo(3.875, 1e-9));
    });
  });
}
