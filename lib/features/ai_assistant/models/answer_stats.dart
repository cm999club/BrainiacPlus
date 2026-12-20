import '../../../core/services/inference_call.dart'
    show InferenceCall, InferenceCallSnapshot;

/// How an answer was produced: tokens, speed and time, so the chat can show
/// what the local model is actually doing instead of a silent spinner.
///
/// Three sources, kept apart on purpose. [promptTokens], [completionTokens]
/// and [reportedTokensPerSecond] are what the backend reported (OpenAI
/// `usage`, llama.cpp `timings`). [measuredTokensPerSecond] is what the
/// app's own meter read from the stream: the last two seconds while live,
/// the whole generation once done. [estimatedTokens] stands in, marked as
/// an estimate, when the backend reports no count: the meter's calibrated
/// estimate when a call was measured, the streamed chunks otherwise.
class AnswerStats {
  /// From the request to now (live) or to the last chunk (done).
  final int totalMs;

  /// Until the first chunk: prompt processing, the wait before anything shows.
  final int? firstTokenMs;

  /// How long the model reasoned before answering. Null when it didn't.
  final int? thinkingMs;

  final int estimatedTokens;
  final int? promptTokens;
  final int? completionTokens;
  final double? reportedTokensPerSecond;

  /// Tokens per second as the app measured them where the tokens passed
  /// (the meter): live, the exponentially weighted speed of the last
  /// 2 s; done, tokens over generation time. Null for a message saved
  /// before it existed, or when the server's own rate took its place.
  final double? measuredTokensPerSecond;
  final String? model;

  /// Still streaming. Never persisted: a stored answer is done by definition.
  final bool live;

  /// True when the meter measured this answer. The speed is then the
  /// meter's alone — null when it withheld one: warming up, in a stall,
  /// under [InferenceCall.minRate] — never the clock's computation, which
  /// stays for messages saved before the meter existed. Persisted, so an
  /// answer the meter kept quiet on stays quiet after a reload.
  final bool metered;

  const AnswerStats({
    required this.totalMs,
    this.firstTokenMs,
    this.thinkingMs,
    this.estimatedTokens = 0,
    this.promptTokens,
    this.completionTokens,
    this.reportedTokensPerSecond,
    this.measuredTokensPerSecond,
    this.model,
    this.live = false,
    this.metered = false,
  });

  bool get isEstimate => completionTokens == null;

  int get outputTokens => completionTokens ?? estimatedTokens;

  /// Time spent producing tokens, i.e. after the first one arrived.
  int get generationMs =>
      firstTokenMs == null ? 0 : (totalMs - firstTokenMs!).clamp(0, totalMs);

  /// The server's rate, then the app's measured one, then — only for an
  /// answer the meter never saw (saved before it existed, or the fakes of
  /// the tests) — the old computation over the clock's generation time.
  /// A [metered] answer whose meter withheld the speed has none: the line
  /// must not print a number the meter refused. Under
  /// [InferenceCall.minRate] the speed is not a number (D4), whichever
  /// source it came from, so a reader never rounds it to «0 tok/s».
  double? get tokensPerSecond {
    final v =
        reportedTokensPerSecond ??
        measuredTokensPerSecond ??
        (metered ? null : _computedTokensPerSecond);
    return v == null || v < InferenceCall.minRate ? null : v;
  }

  /// Tokens over the clock's generation time, as before the meter.
  double? get _computedTokensPerSecond {
    if (generationMs <= 0 || outputTokens <= 0) return null;
    return outputTokens / (generationMs / 1000);
  }

  Map<String, dynamic> toJson() => {
    'totalMs': totalMs,
    'firstTokenMs': firstTokenMs,
    'thinkingMs': thinkingMs,
    'estimatedTokens': estimatedTokens,
    'promptTokens': promptTokens,
    'completionTokens': completionTokens,
    'reportedTokensPerSecond': reportedTokensPerSecond,
    'measuredTokensPerSecond': measuredTokensPerSecond,
    'model': model,
    'metered': metered,
  };

  factory AnswerStats.fromJson(Map<String, dynamic> json) => AnswerStats(
    totalMs: json['totalMs'] as int,
    firstTokenMs: json['firstTokenMs'] as int?,
    thinkingMs: json['thinkingMs'] as int?,
    estimatedTokens: json['estimatedTokens'] as int? ?? 0,
    promptTokens: json['promptTokens'] as int?,
    completionTokens: json['completionTokens'] as int?,
    reportedTokensPerSecond: (json['reportedTokensPerSecond'] as num?)
        ?.toDouble(),
    measuredTokensPerSecond: (json['measuredTokensPerSecond'] as num?)
        ?.toDouble(),
    model: json['model'] as String?,
    metered: json['metered'] as bool? ?? false,
  );

  /// Stats are telemetry: a stored message with a broken map loads without
  /// them rather than failing the whole chat history.
  static AnswerStats? tryFromJson(Object? json) {
    if (json is! Map) return null;
    try {
      return AnswerStats.fromJson(json.cast<String, dynamic>());
    } catch (_) {
      return null;
    }
  }
}

/// Times a streaming answer from the chunks as they arrive.
class AnswerClock {
  final DateTime Function() _now;
  final DateTime started;
  DateTime? _firstToken;
  DateTime? _lastChunk;
  DateTime? _thinkingStarted;
  DateTime? _thinkingEnded;
  int _chunks = 0;

  AnswerClock({DateTime Function()? now})
    : _now = now ?? DateTime.now,
      started = (now ?? DateTime.now)();

  void onChunk(String chunk) {
    final t = _now();
    _firstToken ??= t;
    _lastChunk = t;
    if (chunk.contains('<think>')) _thinkingStarted ??= t;
    if (chunk.contains('</think>')) _thinkingEnded ??= t;
    // The service closes an open thought with a bare marker at the end of
    // the stream: that is bookkeeping, not a token the model wrote.
    if (chunk != '</think>') _chunks++;
  }

  /// The stats as of now. With the meter's [call] for this answer, the
  /// tokens are its calibrated count (exact when the stream said so), the
  /// prompt tokens are its, and the speed is its: the last 2 s while live,
  /// the final rate once done — the server's into
  /// [AnswerStats.reportedTokensPerSecond], the app's into
  /// [AnswerStats.measuredTokensPerSecond]. The clock keeps the times.
  /// The stats are then [AnswerStats.metered]: when the meter withholds
  /// the speed (warming up, in a stall, done under the warm-up) the line
  /// shows none, never the clock's own computation. Without a call (the
  /// fakes of the tests) it is the chunk count as before. What the caller
  /// passes explicitly wins over the call.
  AnswerStats snapshot({
    int? promptTokens,
    int? completionTokens,
    double? reportedTokensPerSecond,
    String? model,
    bool done = false,
    InferenceCallSnapshot? call,
  }) {
    final end = done ? (_lastChunk ?? _now()) : _now();
    int ms(DateTime from, DateTime to) => to.difference(from).inMilliseconds;
    final thinking = _thinkingStarted == null
        ? null
        : ms(_thinkingStarted!, _thinkingEnded ?? end);
    double? measured;
    if (call != null) {
      promptTokens ??= call.promptTokens;
      completionTokens ??= call.outputExact ? call.outputTokens : null;
      if (done) {
        if (call.finalRateFromServer) {
          reportedTokensPerSecond ??= call.finalTokensPerSecond;
        } else {
          measured = call.finalTokensPerSecond;
        }
      } else {
        measured = call.tokensPerSecond;
      }
    }
    return AnswerStats(
      totalMs: ms(started, end),
      firstTokenMs: _firstToken == null ? null : ms(started, _firstToken!),
      thinkingMs: thinking,
      estimatedTokens: call?.outputTokens ?? _chunks,
      promptTokens: promptTokens,
      completionTokens: completionTokens,
      reportedTokensPerSecond: reportedTokensPerSecond,
      measuredTokensPerSecond: measured,
      model: model,
      live: !done,
      metered: call != null,
    );
  }
}

/// 950 → «950», 1240 → «1,2k».
String formatTokens(int n) {
  if (n < 1000) return '$n';
  final k = n / 1000;
  final text = k >= 100 ? k.round().toString() : k.toStringAsFixed(1);
  return '${text.replaceAll('.', ',').replaceAll(',0', '')}k';
}

/// 800 → «0,8 s», 12400 → «12 s», 95000 → «1 min 35 s».
String formatDurationMs(int ms) {
  if (ms < 1000) {
    return '${(ms / 1000).toStringAsFixed(1).replaceAll('.', ',')} s';
  }
  final s = (ms / 1000).round();
  if (s < 60) return '$s s';
  return '${s ~/ 60} min ${s % 60} s';
}

/// «1,2k token · 41 tok/s · 18 s» — estimates carry a «~».
String answerMetaLine(AnswerStats s) {
  final mark = s.isEstimate ? '~' : '';
  final parts = <String>['$mark${formatTokens(s.outputTokens)} token'];
  final tps = s.tokensPerSecond;
  if (tps != null) {
    final speedMark = s.reportedTokensPerSecond == null ? mark : '';
    parts.add('$speedMark${tps.round()} tok/s');
  }
  parts.add(formatDurationMs(s.totalMs));
  return parts.join(' · ');
}
