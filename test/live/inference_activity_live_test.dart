/// The inference meter, live check: a real `OllamaService` with its own
/// `InferenceActivity` against the real llama-server, over real HTTP — the
/// numbers the header chip, the task card and the answer line would show,
/// taken from the stream itself and not from `/metrics` (D1–D7, D13, D14).
///
/// Skipped unless `TELEMETRY_LIVE=1`, so the normal suite ignores it:
///
///   TELEMETRY_LIVE=1 flutter test test/live/inference_activity_live_test.dart
///
/// It needs llama-server with the `llamacpp` preset's model on
/// 127.0.0.1:8081 (`~/ai/scripts/qwenctl`) with every slot idle: the GPU
/// runs one inference at a time, so no app answering and no other model
/// call beside it (the check refuses to start on a busy slot). About 25 s
/// of GPU in three calls: a ~6 000-token prompt streamed (A), the same
/// prompt again for the cache (B), a short one with thinking on (C).
///
/// `TELEMETRY_LIVE_URL` (and `TELEMETRY_LIVE_MODEL`) point it at another
/// server — Ollama or ds4, when they run — where only the engine-neutral
/// checks apply: the live token count and the prompt progress are
/// llama-server's keys (D7), sent to the `llamacpp` url alone.
///
/// Every number goes to the log as `TELEMETRY-LIVE …` and from there into
/// the design's «Esito».
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/model_params/token_limit.dart';
import 'package:brainiac_plus/core/services/context_window_service.dart';
import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:flutter_test/flutter_test.dart';

const String _skipReason =
    'live check — TELEMETRY_LIVE=1 flutter test '
    'test/live/inference_activity_live_test.dart';

final String _baseUrl =
    Platform.environment['TELEMETRY_LIVE_URL'] ??
    LocalAiPresets.llamacppBaseUrl;
final String _modelName =
    Platform.environment['TELEMETRY_LIVE_MODEL'] ??
    LocalAiPresets.llamacppModel;

// ignore: avoid_print
void _log(String line) => print('TELEMETRY-LIVE $line');

String _n(num? v, [int digits = 1]) =>
    v == null ? '—' : v.toStringAsFixed(digits);

String _ms(Duration? d) => d == null ? '—' : '${d.inMilliseconds} ms';

double? _median(Iterable<double> values) {
  final sorted = values.toList()..sort();
  if (sorted.isEmpty) return null;
  final mid = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[mid]
      : (sorted[mid - 1] + sorted[mid]) / 2;
}

/// One GET, the body as text; throws on anything but 200.
Future<String> _get(String url) async {
  const timeout = Duration(seconds: 5);
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client.getUrl(Uri.parse(url));
    final response = await request.close().timeout(timeout);
    final body = await utf8.decoder.bind(response).join();
    if (response.statusCode != 200) {
      throw HttpException('${response.statusCode} at $url');
    }
    return body;
  } finally {
    client.close(force: true);
  }
}

Future<void> _mustAnswer(String what, String url) async {
  try {
    await _get(url);
  } on Object catch (e) {
    fail('$what is not reachable at $url: $e');
  }
}

/// The gauge's value in a Prometheus text body, as printed.
String? _gauge(String metrics, String name) =>
    RegExp('^$name (\\S+)', multiLine: true).firstMatch(metrics)?.group(1);

/// A paragraph repeated until the prompt is about 6 000 tokens, with a
/// nonce in front so the server's prefix cache cannot know it from an
/// earlier run — the second call with the same text is the cached one.
String _longPrompt(String nonce) {
  const paragraph =
      'Il misuratore legge ogni pezzo dello stream dove passano i token, nel '
      'client dell\'app, e non chiede al server una media che non può dire '
      'la velocità di adesso. La card del compito mostra solo le chiamate del '
      'suo ambito, il chip di testata preferisce la chiamata aperta di questa '
      'chat, e la riga sotto la risposta dice la stessa cifra del chip. '
      'Nessun lettore scrive mai zero mentre il modello lavora.';
  final b = StringBuffer('Sessione $nonce.\n\n');
  for (var i = 1; i <= 64; i++) {
    b.writeln('Paragrafo $i. $paragraph\n');
  }
  b.write('Riassumi il testo qui sopra in due frasi.');
  return b.toString();
}

void main() {
  final live = Platform.environment['TELEMETRY_LIVE'] == '1';

  group('inference meter live check', skip: live ? null : _skipReason, () {
    late InferenceActivity meter;
    late OllamaService model;
    late bool liveTimings;
    final published = <InferenceActivitySnapshot>[];
    late String longPrompt;
    void record() => published.add(meter.value);

    /// The published snapshots of [scope]'s call, in order.
    List<InferenceCallSnapshot> seenOf(InferenceScope scope) => published
        .map((s) => s.callOf(scope))
        .whereType<InferenceCallSnapshot>()
        .toList();

    void timeline(String tag, List<InferenceCallSnapshot> seen) {
      PromptProgress? progress;
      var exact = false;
      var i = 0;
      for (final c in seen) {
        final notable =
            i % 4 == 0 ||
            c.promptProgress?.toString() != progress?.toString() ||
            c.outputExact != exact ||
            !c.open;
        progress = c.promptProgress;
        exact = c.outputExact;
        i++;
        if (!notable) continue;
        _log(
          '$tag +${c.sinceStart.inMilliseconds} ms ${c.phase.name} '
          '${c.outputTokens}${c.outputExact ? '' : '~'} tok '
          '${_n(c.tokensPerSecond)} tok/s'
          '${c.silentFor == null ? '' : ' silent ${_ms(c.silentFor)}'}'
          '${c.promptProgress == null ? '' : ' ${c.promptProgress}'}'
          '${c.open ? '' : ' end=${c.end!.name}'}',
        );
      }
    }

    setUpAll(() async {
      // The real network, not flutter_test's: nothing installs the mock
      // client unless a widget binding starts, but say it.
      HttpOverrides.global = null;

      // The meter and the client first — they touch no network — so when
      // the probe below fails, tearDownAll finds a meter to release and the
      // run reports that one failure, not a `late` never assigned.
      meter = InferenceActivity();
      model = OllamaService(
        baseUrl: _baseUrl,
        model: _modelName,
        activity: meter,
      );
      liveTimings = model.baseUrl == model.liveTimingsBaseUrl;
      meter.addListener(record);
      longPrompt = _longPrompt(DateTime.now().toIso8601String());
      _log(
        'server $_baseUrl model $_modelName '
        'live timings ${liveTimings ? 'on' : 'off'}',
      );

      await _mustAnswer('the model server', '$_baseUrl/v1/models');

      // One inference at a time: a busy slot is someone else's call.
      try {
        final slots = jsonDecode(await _get('$_baseUrl/slots')) as List;
        final busy = slots
            .whereType<Map>()
            .where((s) => s['is_processing'] == true)
            .length;
        if (busy > 0) {
          fail('$busy slot(s) are processing on $_baseUrl: the GPU is taken');
        }
      } on TestFailure {
        rethrow;
      } on Object catch (e) {
        _log('no /slots to check ($e)');
      }
    });

    tearDownAll(() {
      meter.removeListener(record);
    });

    test('1. the context window: /slots and /props n_ctx', () async {
      int? slotsCtx;
      int? propsCtx;
      try {
        final slots = jsonDecode(await _get('$_baseUrl/slots')) as List;
        slotsCtx = (slots.first as Map)['n_ctx'] as int?;
      } on Object catch (e) {
        _log('/slots: $e');
      }
      try {
        final props = jsonDecode(await _get('$_baseUrl/props')) as Map;
        final settings = props['default_generation_settings'];
        propsCtx = settings is Map ? settings['n_ctx'] as int? : null;
      } on Object catch (e) {
        _log('/props: $e');
      }
      final window = await ContextWindowService().windowFor(_baseUrl);
      _log(
        'n_ctx: /slots $slotsCtx · /props $propsCtx · '
        'ContextWindowService $window',
      );
      if (liveTimings) {
        expect(slotsCtx, isNotNull);
        expect(window?.tokens, slotsCtx);
        expect(window?.source, ContextWindowSource.server);
      }
    });

    test('2–3. A: a ~6 000-token prompt streamed — live speed, exact tokens, '
        'prompt progress; then /metrics twice', () async {
      published.clear();
      final scope = InferenceScope(ScopeKind.chat);
      final kBefore = meter.calibration(url: _baseUrl, model: _modelName).k;
      final cBefore = meter.calibration(url: _baseUrl, model: _modelName).c;
      final text = StringBuffer();
      final started = DateTime.now();
      await for (final piece in scope.bind(
        model.chatStream(
          [ChatMessage.user(longPrompt)],
          params: const ModelParams(
            use: ModelUse.chatReply,
            thinking: ThinkingMode.off,
            answerTokens: TokenLimit.limited(200),
          ),
        ),
      )) {
        text.write(piece);
      }
      final elapsed = DateTime.now().difference(started);

      // Right after the end: the bucket of /metrics, two reads 50 ms
      // apart. Printed, not asserted — Prometheus or an open app may
      // read between them, and nothing in the design depends on it.
      if (liveTimings) {
        for (var i = 1; i <= 2; i++) {
          try {
            final at = DateTime.now();
            final body = await _get('$_baseUrl/metrics');
            _log(
              'metrics read $i at ${at.toIso8601String()}: '
              'predicted_tokens_seconds '
              '${_gauge(body, 'llamacpp:predicted_tokens_seconds')} · '
              'prompt_tokens_seconds '
              '${_gauge(body, 'llamacpp:prompt_tokens_seconds')} · '
              'requests_processing '
              '${_gauge(body, 'llamacpp:requests_processing')}',
            );
          } on Object catch (e) {
            _log('metrics read $i failed: $e');
          }
          if (i == 1) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        }
      }

      final seen = seenOf(scope);
      final during = seen.where((c) => c.open).toList();
      final done = meter.callOf(scope);
      expect(done, isNotNull, reason: 'the scope saw no call');
      timeline('A', seen);

      final liveRates = during
          .map((c) => c.tokensPerSecond)
          .whereType<double>()
          .toList();
      final generation = done!.generation;
      final appFinal = generation == null || generation == Duration.zero
          ? null
          : done.outputTokens / (generation.inMicroseconds / 1e6);
      final progressSeen = <String>[];
      for (final c in seen) {
        final p = c.promptProgress?.toString();
        if (p != null && (progressSeen.isEmpty || progressSeen.last != p)) {
          progressSeen.add(p);
        }
      }
      final usage = model.lastUsage;
      final firstWord = text
          .toString()
          .trim()
          .split(RegExp(r'\s+'))
          .firstWhere((w) => w.isNotEmpty, orElse: () => '');
      final k = meter.calibration(url: _baseUrl, model: _modelName).k;
      final c = meter.calibration(url: _baseUrl, model: _modelName).c;

      _log(
        'A: ${seen.length} snapshots (${during.length} open) · '
        'elapsed ${elapsed.inMilliseconds} ms · '
        'first token after ${_ms(done.timeToFirstToken)} · '
        'generation ${_ms(generation)} · end ${done.end?.name} · '
        'finish ${done.finishReason}',
      );
      _log(
        'A: prompt ${done.promptTokens} tok (usage prompt_tokens '
        '${usage?.promptTokens}, timings prompt_n ${usage?.promptProcessed}, '
        'cache_n ${usage?.promptCached}) · output ${done.outputTokens} tok '
        '${done.outputExact ? 'exact' : 'estimated'} '
        '(usage completion_tokens ${usage?.completionTokens}, '
        'timings predicted_n ${usage?.predicted}) · ${text.length} chars',
      );
      _log(
        'A: live tok/s median ${_n(_median(liveRates))} over '
        '${liveRates.length} snapshots (min ${_n(liveRates.isEmpty ? null : liveRates.reduce((a, b) => a < b ? a : b))}, '
        'max ${_n(liveRates.isEmpty ? null : liveRates.reduce((a, b) => a > b ? a : b))}) · '
        'final server ${done.finalRateFromServer ? _n(done.finalTokensPerSecond) : '—'} · '
        'final app ${_n(appFinal)} · '
        'prompt tok/s ${_n(usage?.promptTokensPerSecond)}',
      );
      _log(
        'A: calibration k $kBefore → ${_n(k, 3)} tokens/piece, '
        'c $cBefore → ${_n(c, 3)} chars/token '
        '(this call: ${_n(done.outputTokens == 0 ? null : text.length / done.outputTokens, 3)} chars/token)',
      );
      _log('A: first word «$firstWord»');
      _log(
        'A: prompt_progress ${progressSeen.length} distinct: '
        'first ${progressSeen.firstOrNull} · last ${progressSeen.lastOrNull}',
      );

      // The chip and the card had a speed before the end (D4).
      expect(
        liveRates,
        isNotEmpty,
        reason: 'no published snapshot had a live tokensPerSecond',
      );
      expect(liveRates.every((r) => r > 0), isTrue);
      if (liveTimings) {
        // T6 (D7): exact tokens mid-stream and the prompt being read.
        expect(
          during.any((c) => c.outputTokens > 0 && c.outputExact),
          isTrue,
          reason: 'no open snapshot had an exact output count',
        );
        expect(
          seen.any((c) => c.promptProgress != null),
          isTrue,
          reason: 'no snapshot carried a prompt_progress',
        );
        expect(done.outputExact, isTrue);
        expect(done.finalRateFromServer, isTrue);
      }
      expect(done.end, CallEnd.ok);
      expect(done.promptTokens, isNotNull);
      expect(done.outputTokens, greaterThanOrEqualTo(4));
      expect(text.toString().trim(), isNotEmpty);
      expect(text.toString(), isNot(contains('<think>')));
    }, timeout: const Timeout(Duration(minutes: 5)));

    test(
      '4. B: the same prompt again — prompt_tokens vs prompt_n (D14)',
      () async {
        published.clear();
        final scope = InferenceScope(ScopeKind.chat);
        final text = StringBuffer();
        await for (final piece in scope.bind(
          model.chatStream(
            [ChatMessage.user(longPrompt)],
            params: const ModelParams(
              use: ModelUse.chatReply,
              thinking: ThinkingMode.off,
              answerTokens: TokenLimit.limited(50),
            ),
          ),
        )) {
          text.write(piece);
        }
        final done = meter.callOf(scope);
        expect(done, isNotNull);
        final usage = model.lastUsage;
        final prompt = done!.promptTokens;
        final reread = done.promptReread;
        _log(
          'B: usage prompt_tokens ${usage?.promptTokens} · '
          'timings prompt_n ${usage?.promptProcessed} · '
          'cache_n ${usage?.promptCached} · '
          'meter promptTokens $prompt, promptReread $reread'
          '${prompt != null && reread != null && prompt > 0 ? ' (${(100 * reread / prompt).toStringAsFixed(1)} % re-read)' : ''}'
          ' · first token after ${_ms(done.timeToFirstToken)} · '
          'output ${done.outputTokens} tok · '
          'final ${_n(done.finalTokensPerSecond)} tok/s',
        );
        // The shape of `prompt_progress` with a cache: whether `processed`
        // counts the cached part fixes `PromptProgress.fraction`.
        final progressSeen = <String>[];
        for (final c in seenOf(scope)) {
          final p = c.promptProgress?.toString();
          if (p != null && (progressSeen.isEmpty || progressSeen.last != p)) {
            progressSeen.add(p);
          }
        }
        _log(
          'B: prompt_progress ${progressSeen.length} distinct: '
          '${progressSeen.join(' → ')} · last fraction '
          '${_n(done.promptProgress?.fraction, 3)}',
        );
        expect(done.end, CallEnd.ok);
        expect(prompt, isNotNull);
        if (liveTimings) {
          expect(reread, isNotNull, reason: 'llama-server sends prompt_n');
        }
      },
      timeout: const Timeout(Duration(minutes: 5)),
    );

    test('5. C: a short prompt with thinking on, chatCollected — the phase, '
        'the tail, and no thought in the text', () async {
      published.clear();
      final scope = InferenceScope(ScopeKind.task);
      String text;
      try {
        text = await scope.run(
          () => model.chatCollected(
            [
              ChatMessage.user(
                'Rispondi con una sola parola: qual è la capitale '
                'd\'Italia?',
              ),
            ],
            // Reasoning on, and 400 tokens in all: no room to reason beyond
            // the answer's own, as the old `maxTokens: 400` meant.
            params: const ModelParams(
              use: ModelUse.chatReply,
              thinking: ThinkingMode.on,
              answerTokens: TokenLimit.limited(400),
              thinkingTokens: TokenLimit.limited(0),
            ),
          ),
        );
      } on OllamaEmptyReplyException {
        final tail = meter.callOf(scope)?.reasoningTail ?? '';
        fail(
          'the reasoning ate the 400-token budget (tail ${tail.length} '
          'chars) and no text came back',
        );
      }
      final seen = seenOf(scope);
      final done = meter.callOf(scope);
      expect(done, isNotNull);
      timeline('C', seen);
      final thought = meter.thoughtOf(scope);
      final tail = done!.reasoningTail;
      final phases = seen.map((c) => c.phase.name).toSet();
      _log(
        'C: phases seen ${phases.join(', ')} · thinking ${_ms(done.thinking)} '
        '· tail ${tail.length} chars · thoughtOf live ${thought?.live} · '
        'output ${done.outputTokens} tok ${done.outputExact ? 'exact' : '~'} '
        '· finish ${done.finishReason} · final ${_n(done.finalTokensPerSecond)} tok/s',
      );
      _log('C: text «${text.trim()}»');
      _log(
        'C: tail starts «${tail.substring(0, tail.length < 120 ? tail.length : 120).replaceAll('\n', ' ')}»',
      );

      expect(done.end, CallEnd.ok);
      expect(
        seen.any((c) => c.phase == InferencePhase.thinking),
        isTrue,
        reason: 'no published snapshot was in the thinking phase',
      );
      expect(tail, isNotEmpty);
      expect(thought?.text, isNotEmpty);
      expect(thought?.live, isFalse);
      expect(text, isNot(contains('<think>')));
      expect(text, isNot(contains('</think>')));
      if (tail.length >= 60) {
        expect(text, isNot(contains(tail.substring(0, 60))));
      }
      expect(text.trim(), isNotEmpty);
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('after: the meter is quiet, its frame stopped, lastCompleted is the '
        'last ok call', () async {
      // With a listener `value` is the published snapshot, and the end of
      // C publishes at the next 250 ms tick (D16): one frame later the
      // meter says idle and its timer is gone.
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final v = meter.value;
      expect(v.open, isEmpty);
      expect(v.busy, isFalse);
      expect(meter.frameRunning, isFalse);
      expect(v.lastCompleted, isNotNull);
      expect(v.lastCompleted!.finalTokensPerSecond, greaterThan(0));
      _log(
        'lastCompleted #${v.lastCompleted!.id} ${v.lastCompleted!.model} '
        '${_n(v.lastCompleted!.finalTokensPerSecond)} tok/s '
        '${v.lastCompleted!.finalRateFromServer ? '(server)' : '(app)'} · '
        '${published.length} snapshots published for C',
      );
    });
  });
}
