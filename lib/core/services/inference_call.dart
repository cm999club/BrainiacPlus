// Pure Dart, no `package:flutter/foundation.dart`: `InferenceCallSnapshot`
// is what `AnswerClock.snapshot` reads, and `answer_stats.dart` travels with
// the chat history into the MCP server, whose closure must reach no Flutter.
// The value classes below are immutable by construction (final fields, const
// constructors); the annotation that would say so lives in Flutter.
import 'dart:math' as math;

import 'inference_scope.dart' show InferenceScope;

/// Where a call is, read from its own stream: the prompt is being read
/// until the first non-empty delta, then the model thinks, writes, or
/// prepares a tool call.
enum InferencePhase { reading, thinking, writing, calling }

/// How a call closed. A consumer that leaves the stream early is a
/// cancellation, never an error.
enum CallEnd { ok, cancelled, error }

/// llama-server's `prompt_progress` (sent with `return_progress`): how much
/// of the prompt the GPU has read so far. `processed` is assumed to include
/// the cached part, so the fraction is the part actually being re-read —
/// the wait the user sees. The live check fixes the shape.
class PromptProgress {
  const PromptProgress({
    required this.total,
    required this.cached,
    required this.processed,
  });

  final int total;
  final int cached;
  final int processed;

  /// 0 at the start of the re-read, 1 when the whole prompt is in; 1 when
  /// nothing had to be re-read.
  double get fraction {
    final toRead = total - cached;
    if (toRead <= 0) return 1.0;
    return ((processed - cached) / toRead).clamp(0.0, 1.0);
  }

  /// `{total, cache, processed, time_ms}` → progress, or null when the
  /// object is not that shape.
  static PromptProgress? parse(Object? raw) {
    if (raw is! Map) return null;
    final total = _int(raw['total']);
    final processed = _int(raw['processed']);
    if (total == null || processed == null) return null;
    return PromptProgress(
      total: total,
      cached: _int(raw['cache']) ?? _int(raw['cached']) ?? 0,
      processed: processed,
    );
  }

  @override
  String toString() => 'PromptProgress($processed/$total, cached $cached)';
}

/// Exponentially weighted tokens-per-second (D4): with `d = exp(−Δt/τ)` at
/// every piece carrying `n` tokens, `S ← S·d + n·w`, `T ← T·d + τ(1 − d)`,
/// speed `S/T` computed at that piece and held until the next one. The
/// weight `w = τ(1 − d)/Δt` spreads the piece's tokens over the gap they
/// took, so a constant 50 tok/s reads 50 and not 50 plus a bias that grows
/// with the gap; at Δt = 0 it is 1 and nothing divides by zero.
///
/// The first piece only starts the clock: there is no span to measure its
/// tokens over, and a ten-token first read would otherwise double the
/// reading for the next half second.
class RateMeter {
  RateMeter({Duration tau = const Duration(seconds: 2)})
    : _tau = tau.inMicroseconds / 1e6;

  final double _tau;
  double _s = 0;
  double _t = 0;
  DateTime? _last;
  double? _speed;
  double? _gap;

  /// Tokens per second as of the last piece; null before the second piece.
  double? get speed => _speed;

  /// EWMA of the gaps between pieces, `g ← 0,8·g + 0,2·Δt` from the first
  /// gap (D5), in seconds; null before the second piece.
  double? get averageGap => _gap;

  /// Silence beyond this and the speed is no longer a number: `max(2 s, 4g)`,
  /// adaptive so a slow engine with irregular gaps is not a false alarm.
  Duration get stallThreshold {
    final seconds = math.max(2.0, 4 * (_gap ?? 0));
    return Duration(microseconds: (seconds * 1e6).round());
  }

  void piece(int n, DateTime at) {
    final last = _last;
    _last = at;
    if (last == null) return;
    final dt = math.max(0, at.difference(last).inMicroseconds) / 1e6;
    _gap = _gap == null ? dt : 0.8 * _gap! + 0.2 * dt;
    final d = math.exp(-dt / _tau);
    final weight = dt <= 0 ? 1.0 : _tau * (1 - d) / dt;
    _s = _s * d + n * weight;
    _t = _t * d + _tau * (1 - d);
    _speed = _t > 0 ? _s / _t : null;
  }
}

/// How many tokens a piece and a character are worth for one `(url, model)`
/// (D6): live tokens are `max(pieces·k, chars/c)`, with `k` and `c` learnt
/// at half steps from every call that reported an exact count of at least
/// 32 tokens — `k` only from streamed pieces, never from a `chat()` body.
/// Lives in the meter instance, never in a static: a new instance in a
/// test starts clean.
class TokenCalibration {
  static const double minK = 0.5;
  static const double maxK = 16;
  static const double minC = 1.5;
  static const double maxC = 8;
  static const int minCompletion = 32;

  double _k = 1;
  double _c = 4;

  /// Tokens per piece.
  double get k => _k;

  /// Characters per token.
  double get c => _c;

  /// Learns from a finished call. `k` is left alone when a single tool
  /// delta was over 256 characters: Ollama sends a whole tool call in one
  /// delta, which would inflate the tokens-per-piece for the next call.
  void learn({
    required int pieces,
    required int chars,
    required int completion,
    required bool bigToolDelta,
  }) {
    if (completion < minCompletion) return;
    if (chars > 0) {
      _c = (0.5 * _c + 0.5 * chars / completion).clamp(minC, maxC);
    }
    if (!bigToolDelta && pieces > 0) {
      _k = (0.5 * _k + 0.5 * completion / pieces).clamp(minK, maxK);
    }
  }
}

/// What a call needs from the meter that owns it. Implemented privately by
/// `InferenceActivity`; the call never reaches the meter's public surface.
abstract class InferenceCallHost {
  DateTime now();
  Duration get tau;
  TokenCalibration calibrationFor(String url, String model);

  /// A piece arrived or a field moved: the next frame should publish.
  void callChanged(InferenceCall call);

  /// The call closed; [how] is what `end` was given the first time.
  void callEnded(InferenceCall call, CallEnd how);
}

/// The handle `OllamaService` touches for one request: `servedBy` when an
/// attempt accepts the connection, `onEvent` for every decoded SSE chunk
/// (or `onResponse` for a non-streaming body), `end` in the `finally`. It
/// reads the chunk itself, never throws, and ignores everything after
/// `end`. Created by `InferenceActivity.begin`.
class InferenceCall {
  InferenceCall(
    this._host, {
    required this.id,
    required this.scope,
    required String url,
    required String model,
    required this.streaming,
  }) : _url = url,
       _model = model,
       startedAt = _host.now(),
       _meter = RateMeter(tau: _host.tau),
       _calibration = _host.calibrationFor(url, model) {
    _k = _calibration.k;
    _c = _calibration.c;
  }

  /// Characters of reasoning kept for the live view — the same number as
  /// `ReasoningPanel.liveTailChars`, which cannot be imported here.
  static const int tailChars = 6000;
  static const int _tailBuffer = 2 * tailChars;

  /// A tool delta longer than this is a whole call in one piece (Ollama):
  /// it is counted by its characters and does not teach `k`.
  static const int bigToolDeltaChars = 256;

  /// A speed is shown from this much generation and this many tokens.
  static const Duration warmUp = Duration(milliseconds: 500);
  static const int warmUpTokens = 4;

  /// Under this the speed is not a number.
  static const double minRate = 0.5;

  static const String _thinkOpen = '<think>';
  static const String _thinkClose = '</think>';

  final InferenceCallHost _host;
  final int id;
  final InferenceScope? scope;
  final bool streaming;
  final DateTime startedAt;

  String _url;
  String _model;
  bool _reserve = false;
  DateTime? _firstTokenAt;
  DateTime? _lastDeltaAt;
  DateTime? _endedAt;
  CallEnd? _end;
  InferencePhase _phase = InferencePhase.reading;
  bool _inThink = false;
  int _pieces = 0;
  int _chars = 0;
  int? _exact;
  int _estimateAtExact = 0;
  int _piecesAtExact = 0;
  int? _usagePrompt;
  int? _promptN;
  int? _cacheN;
  PromptProgress? _progress;
  double? _serverRate;
  final StringBuffer _tail = StringBuffer();
  DateTime? _thinkStart;
  DateTime? _thinkEnd;
  final List<String> _toolNames = [];
  bool _bigToolDelta = false;
  String? _finishReason;
  final RateMeter _meter;

  /// The calibration this call learns into at `end` — and whose `k`, `c`
  /// it copied at `begin`/`servedBy`: what it learns serves the next call,
  /// never its own count after the fact.
  TokenCalibration _calibration;
  double _k = 1;
  double _c = 4;
  double? _finalRate;
  bool _finalFromServer = false;

  bool get open => _end == null;
  CallEnd? get outcome => _end;
  String get backendUrl => _url;
  String get model => _model;
  bool get reserve => _reserve;
  InferencePhase get phase => _phase;
  DateTime? get firstTokenAt => _firstTokenAt;
  DateTime? get lastDeltaAt => _lastDeltaAt;
  DateTime? get endedAt => _endedAt;
  bool get hasThought => _thinkStart != null;
  String? get finishReason => _finishReason;
  List<String> get toolNames => List.unmodifiable(_toolNames);
  PromptProgress? get promptProgress => _progress;
  double? get finalTokensPerSecond => _finalRate;
  bool get finalRateFromServer => _finalFromServer;

  /// Pieces counted so far (events with a non-empty delta).
  int get pieces => _pieces;

  /// Characters of those pieces, markers excluded.
  int get chars => _chars;

  int get _estimate => math.max(_pieces * _k, _chars / _c).round();

  /// Exact when the stream said so; otherwise the calibrated estimate. After
  /// an exact count, pieces that came without one add their estimate on top.
  int get outputTokens {
    final exact = _exact;
    final estimate = _estimate;
    if (exact == null) return estimate;
    return exact + math.max(0, estimate - _estimateAtExact);
  }

  /// True when every counted piece is covered by a server count.
  bool get outputExact => _exact != null && _pieces == _piecesAtExact;

  /// The whole context: `usage.prompt_tokens`, else `prompt_n + cache_n`.
  int? get promptTokens {
    final usage = _usagePrompt;
    if (usage != null) return usage;
    final n = _promptN;
    return n == null ? null : n + (_cacheN ?? 0);
  }

  /// `timings.prompt_n`: the part of the prompt the GPU re-read (D14).
  int? get promptReread => _promptN;

  /// Last token minus first token: no prefill, no tools.
  Duration? get generation {
    final first = _firstTokenAt;
    final last = _lastDeltaAt;
    if (first == null || last == null) return null;
    return last.difference(first);
  }

  /// The last [tailChars] of the reasoning seen so far.
  String get reasoningTail {
    final s = _tail.toString();
    return s.length <= tailChars ? s : s.substring(s.length - tailChars);
  }

  /// Time spent thinking: until the first non-thinking piece, the end of
  /// the call, or [now].
  Duration? thinkingAt(DateTime now) {
    final start = _thinkStart;
    if (start == null) return null;
    return (_thinkEnd ?? _endedAt ?? now).difference(start);
  }

  /// The attempt that accepted the connection; the reserve moves url and
  /// model and marks the call so the card can say «riserva».
  void servedBy(String url, String model, {bool reserve = false}) {
    if (_end != null) return;
    _url = url;
    _model = model;
    _reserve = reserve;
    _calibration = _host.calibrationFor(url, model);
    _k = _calibration.k;
    _c = _calibration.c;
    _host.callChanged(this);
  }

  /// One decoded SSE event, in the OpenAI chunk shape. Read-only, never
  /// throws: anything that is not the expected shape is skipped.
  void onEvent(Object? sseJson) {
    if (_end != null || sseJson is! Map) return;
    final now = _host.now();
    final outBefore = outputTokens;
    final estimateBefore = _estimate;
    final hadExact = _exact != null;
    final progress = PromptProgress.parse(sseJson['prompt_progress']);
    if (progress != null) _progress = progress;
    final exactNow = _readUsage(sseJson['usage'], sseJson['timings']);
    var pieceChars = -1;
    final choices = sseJson['choices'];
    if (choices is List && choices.isNotEmpty) {
      final first = choices.first;
      if (first is Map) {
        _readFinish(first['finish_reason']);
        final delta = first['delta'];
        if (delta is Map) pieceChars = _readDelta(delta, now);
      }
    }
    final piece = pieceChars >= 0;
    if (piece) {
      _pieces++;
      _chars += pieceChars;
      _firstTokenAt ??= now;
      _lastDeltaAt = now;
    }
    if (exactNow) _realign();
    if (piece) {
      // On the first exact count the meter is fed this piece's estimate,
      // not the jump between estimate and count: no speed spike.
      final n = exactNow && !hadExact
          ? _estimate - estimateBefore
          : outputTokens - outBefore;
      _meter.piece(math.max(0, n), now);
    }
    _host.callChanged(this);
  }

  /// A non-streaming body: usage and timings, the finish reason, and the
  /// message as one piece (its tool names and reasoning tail).
  void onResponse(Object? body) {
    if (_end != null || body is! Map) return;
    final now = _host.now();
    final choices = body['choices'];
    if (choices is List && choices.isNotEmpty) {
      final first = choices.first;
      if (first is Map) {
        _readFinish(first['finish_reason']);
        final message = first['message'];
        if (message is Map) {
          final chars = _readDelta(message, now);
          if (chars >= 0) {
            _pieces++;
            _chars += chars;
          }
        }
      }
    }
    if (_readUsage(body['usage'], body['timings'])) _realign();
    _host.callChanged(this);
  }

  /// Idempotent: the first call wins, later ones and later events are
  /// ignored.
  void end(CallEnd how) {
    if (_end != null) return;
    final now = _host.now();
    _end = how;
    _endedAt = now;
    if (_thinkStart != null && _thinkEnd == null) _thinkEnd = now;
    final server = _serverRate;
    if (server != null) {
      _finalRate = server;
      _finalFromServer = true;
    } else if (streaming) {
      final g = generation;
      final tokens = outputTokens;
      if (g != null && g >= warmUp && tokens >= warmUpTokens) {
        _finalRate = tokens / (g.inMicroseconds / 1e6);
      }
    }
    final exact = _exact;
    if (exact != null && outputExact) {
      // A body is one piece — the whole message at once — so it says
      // nothing about tokens per delta: `chat()` teaches `c` and leaves
      // `k` alone (learn skips `k` at zero pieces). Otherwise one body of
      // 40 tokens would push `k` to its cap and the next stream on the
      // same model would read 16 tokens per delta.
      _calibration.learn(
        pieces: streaming ? _pieces : 0,
        chars: _chars,
        completion: exact,
        bigToolDelta: _bigToolDelta,
      );
    }
    _trimTail(tailChars);
    _host.callEnded(this, how);
  }

  /// Live speed (D4) at [now]: null while warming up, below [minRate], in
  /// a stall (D5), for a non-streaming call, and once closed.
  double? tokensPerSecondAt(DateTime now) {
    if (_end != null || !streaming) return null;
    final g = generation;
    if (g == null || g < warmUp || outputTokens < warmUpTokens) return null;
    if (silentForAt(now) != null) return null;
    final speed = _meter.speed;
    return speed == null || speed < minRate ? null : speed;
  }

  /// Silence since the last piece, only beyond the stall threshold and only
  /// after the first token: before it the engine is reading the prompt.
  Duration? silentForAt(DateTime now) {
    if (_end != null || !streaming) return null;
    final last = _lastDeltaAt;
    if (last == null) return null;
    final silence = now.difference(last);
    return silence > _meter.stallThreshold ? silence : null;
  }

  InferenceCallSnapshot snapshot(DateTime now) => InferenceCallSnapshot(
    id: id,
    scope: scope,
    backendUrl: _url,
    model: _model,
    reserve: _reserve,
    streaming: streaming,
    startedAt: startedAt,
    firstTokenAt: _firstTokenAt,
    lastDeltaAt: _lastDeltaAt,
    endedAt: _endedAt,
    takenAt: now,
    phase: _phase,
    outputTokens: outputTokens,
    outputExact: outputExact,
    promptTokens: promptTokens,
    promptReread: _promptN,
    promptProgress: _progress,
    tokensPerSecond: tokensPerSecondAt(now),
    finalTokensPerSecond: _finalRate,
    finalRateFromServer: _finalFromServer,
    silentFor: silentForAt(now),
    thinking: thinkingAt(now),
    reasoningTail: reasoningTail,
    toolNames: toolNames,
    finishReason: _finishReason,
    end: _end,
  );

  void _realign() {
    _estimateAtExact = _estimate;
    _piecesAtExact = _pieces;
  }

  void _readFinish(Object? finish) {
    if (finish is String && finish.isNotEmpty) _finishReason = finish;
  }

  /// `usage` and `timings` of a chunk or a body. Returns true when an exact
  /// output count was read (`timings.predicted_n`, then `usage` wins).
  bool _readUsage(Object? usage, Object? timings) {
    var exact = false;
    if (timings is Map) {
      final n = _int(timings['predicted_n']);
      if (n != null) {
        _exact = n;
        exact = true;
      }
      final promptN = _int(timings['prompt_n']);
      if (promptN != null) _promptN = promptN;
      final cacheN = _int(timings['cache_n']);
      if (cacheN != null) _cacheN = cacheN;
      final rate = timings['predicted_per_second'];
      if (rate is num && rate > 0) _serverRate = rate.toDouble();
    }
    if (usage is Map) {
      final prompt = _int(usage['prompt_tokens']);
      if (prompt != null) _usagePrompt = prompt;
      final completion = _int(usage['completion_tokens']);
      if (completion != null) {
        _exact = completion;
        exact = true;
      }
    }
    return exact;
  }

  /// A delta (or a whole message): returns the characters it carried, or −1
  /// when it was empty — a role-only chunk does not close the prefill.
  int _readDelta(Map<Object?, Object?> delta, DateTime now) {
    var chars = -1;
    final thought = delta['reasoning_content'] ?? delta['reasoning'];
    if (thought is String && thought.isNotEmpty) {
      chars = thought.length;
      _appendTail(thought);
      _setPhase(InferencePhase.thinking, now);
    }
    final content = delta['content'];
    if (content is String && content.isNotEmpty) {
      chars = math.max(chars, 0) + _readContent(content, now);
    }
    final tools = delta['tool_calls'];
    if (tools is List) {
      final toolChars = _readTools(tools);
      if (toolChars >= 0) {
        chars = math.max(chars, 0) + toolChars;
        _setPhase(InferencePhase.calling, now);
      }
    }
    return chars;
  }

  /// Content with `<think>` … `</think>` written in it by a model that does
  /// not separate its reasoning: the text between the markers goes to the
  /// tail and the markers count for nothing, as `AnswerClock.onChunk` does.
  int _readContent(String content, DateTime now) {
    var chars = 0;
    var text = content;
    while (text.isNotEmpty) {
      if (_inThink) {
        final i = text.indexOf(_thinkClose);
        final part = i < 0 ? text : text.substring(0, i);
        _appendTail(part);
        chars += part.length;
        if (i < 0) break;
        _inThink = false;
        text = text.substring(i + _thinkClose.length);
      } else {
        final i = text.indexOf(_thinkOpen);
        final part = i < 0 ? text : text.substring(0, i);
        chars += part.length;
        if (i < 0) break;
        _inThink = true;
        _setPhase(InferencePhase.thinking, now);
        text = text.substring(i + _thinkOpen.length);
      }
    }
    _setPhase(_inThink ? InferencePhase.thinking : InferencePhase.writing, now);
    return chars;
  }

  /// Returns the characters of `arguments` across the entries, or −1 when
  /// no entry carried a function.
  int _readTools(List<Object?> tools) {
    var chars = -1;
    for (final entry in tools) {
      if (entry is! Map) continue;
      final fn = entry['function'];
      if (fn is! Map) continue;
      chars = math.max(chars, 0);
      final name = fn['name'];
      if (name is String && name.isNotEmpty && !_toolNames.contains(name)) {
        _toolNames.add(name);
      }
      final args = fn['arguments'];
      if (args is String) {
        chars += args.length;
        if (args.length > bigToolDeltaChars) _bigToolDelta = true;
      }
    }
    return chars;
  }

  void _setPhase(InferencePhase phase, DateTime now) {
    if (phase == InferencePhase.thinking) {
      _thinkStart ??= now;
      _thinkEnd = null;
    } else if (_thinkStart != null && _thinkEnd == null) {
      _thinkEnd = now;
    }
    _phase = phase;
  }

  void _appendTail(String text) {
    _tail.write(text);
    if (_tail.length > _tailBuffer) _trimTail(tailChars);
  }

  void _trimTail(int keep) {
    if (_tail.length <= keep) return;
    final s = _tail.toString();
    _tail
      ..clear()
      ..write(s.substring(s.length - keep));
  }
}

int? _int(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return null;
}

/// One call as the readers see it: frozen at [takenAt], every live number
/// (speed, silence, elapsed) computed for that instant.
class InferenceCallSnapshot {
  const InferenceCallSnapshot({
    required this.id,
    required this.scope,
    required this.backendUrl,
    required this.model,
    required this.reserve,
    required this.streaming,
    required this.startedAt,
    required this.firstTokenAt,
    required this.lastDeltaAt,
    required this.endedAt,
    required this.takenAt,
    required this.phase,
    required this.outputTokens,
    required this.outputExact,
    required this.promptTokens,
    required this.promptReread,
    required this.promptProgress,
    required this.tokensPerSecond,
    required this.finalTokensPerSecond,
    required this.finalRateFromServer,
    required this.silentFor,
    required this.thinking,
    required this.reasoningTail,
    required this.toolNames,
    required this.finishReason,
    required this.end,
  });

  final int id;
  final InferenceScope? scope;

  /// Updated by `servedBy`: the reserve when the primary refused.
  final String backendUrl;
  final String model;
  final bool reserve;

  /// False for `chat()`: no live numbers, the speed shows at the end.
  final bool streaming;
  final DateTime startedAt;
  final DateTime? firstTokenAt;
  final DateTime? lastDeltaAt;
  final DateTime? endedAt;

  /// The instant this snapshot was built.
  final DateTime takenAt;
  final InferencePhase phase;

  /// Exact or estimated (D6); [outputExact] says which.
  final int outputTokens;
  final bool outputExact;

  /// The whole context: `usage.prompt_tokens`, else `prompt_n + cache_n`.
  final int? promptTokens;

  /// `timings.prompt_n`: the part re-read by the GPU (D14).
  final int? promptReread;
  final PromptProgress? promptProgress;

  /// Live (D4): null while warming up, in a stall, for `chat()`, and once
  /// closed.
  final double? tokensPerSecond;

  /// `timings.predicted_per_second` when the server sent it, otherwise
  /// tokens over generation time from 0,5 s and 4 tokens.
  final double? finalTokensPerSecond;
  final bool finalRateFromServer;

  /// Only beyond the stall threshold (D5).
  final Duration? silentFor;
  final Duration? thinking;

  /// At most `InferenceCall.tailChars` characters.
  final String reasoningTail;

  /// Native tool calls named so far, in order, each once.
  final List<String> toolNames;
  final String? finishReason;
  final CallEnd? end;

  bool get open => end == null;

  /// Last token minus first token.
  Duration? get generation {
    final first = firstTokenAt;
    final last = lastDeltaAt;
    if (first == null || last == null) return null;
    return last.difference(first);
  }

  Duration? get timeToFirstToken => firstTokenAt?.difference(startedAt);

  /// Prompt plus output: what the context window holds after this call.
  int? get contextTokens {
    final prompt = promptTokens;
    return prompt == null ? null : prompt + outputTokens;
  }

  /// From `begin` to the end of the call, or to [now] while open.
  Duration elapsed(DateTime now) => (endedAt ?? now).difference(startedAt);

  /// [elapsed] at the instant the snapshot was taken.
  Duration get sinceStart => elapsed(takenAt);

  @override
  String toString() =>
      'InferenceCallSnapshot#$id(${phase.name}, $outputTokens tok'
      '${outputExact ? '' : '~'}, ${tokensPerSecond?.toStringAsFixed(1)} tok/s'
      '${end == null ? ', open' : ', ${end!.name}'})';
}
