import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import 'inference_call.dart';
import 'inference_scope.dart';

export 'inference_call.dart';
// `ScopeKind` and `InferenceScope` live in their own pure-Dart file (the
// call snapshot names the scope and reaches the MCP server's closure through
// `AnswerStats`); importers of the meter see them from here, as designed.
export 'inference_scope.dart';

/// The sums of a scope's calls, open ones included, for the task report
/// («~4,1k token · ~38 tok/s · 3 min 41 s») and the card's third row.
@immutable
class ScopeTotals {
  const ScopeTotals({
    required this.calls,
    required this.promptTokens,
    required this.outputTokens,
    required this.generationMs,
    required this.promptReread,
    required this.exact,
    required this.lastContextTokens,
  });

  final int calls;

  /// Sum of each call's whole context (D14: the cache re-reads only
  /// [promptReread] of it).
  final int promptTokens;
  final int outputTokens;

  /// Sum of last token minus first token: no prefill, no tools (D12).
  final int generationMs;

  /// Sum of `prompt_n`; null when no call reported it.
  final int? promptReread;

  /// True when every call reported an exact output count.
  final bool exact;

  /// Prompt plus output of the last call that said its prompt.
  final int? lastContextTokens;

  Duration get generation => Duration(milliseconds: generationMs);

  /// Output tokens over generation time, from 500 ms of it.
  double? get generationRate {
    if (generationMs < 500 || outputTokens <= 0) return null;
    return outputTokens / generationMs * 1000;
  }
}

/// The last reasoning of a scope: the tail of the call that thought last,
/// live while that call still thinks. It outlives a call that does not
/// think (D15) and goes with `closeScope`.
@immutable
class ThoughtSnapshot {
  const ThoughtSnapshot({
    required this.callId,
    required this.text,
    required this.live,
    required this.thinking,
  });

  final int callId;
  final String text;
  final bool live;
  final Duration thinking;
}

/// Everything the readers need, frozen at [takenAt].
@immutable
class InferenceActivitySnapshot {
  const InferenceActivitySnapshot._({
    required this.takenAt,
    required this.current,
    required this.open,
    required this.lastCompleted,
    required Map<int, InferenceCallSnapshot> calls,
    required Map<int, ScopeTotals> totals,
    required Map<int, ThoughtSnapshot> thoughts,
  }) : _calls = calls,
       _totals = totals,
       _thoughts = thoughts;

  final DateTime takenAt;

  /// For the chip: sticky — the first open call that received a piece,
  /// until it closes; else the oldest open one. Two streams at once do not
  /// make the chip flicker.
  final InferenceCallSnapshot? current;

  /// The open calls, in `begin` order.
  final List<InferenceCallSnapshot> open;

  /// The last closed call with a final speed: `ok`, or `cancelled` after
  /// 32 tokens and 1 s of generation. Errors never replace it.
  final InferenceCallSnapshot? lastCompleted;

  final Map<int, InferenceCallSnapshot> _calls;
  final Map<int, ScopeTotals> _totals;
  final Map<int, ThoughtSnapshot> _thoughts;

  bool get busy => open.isNotEmpty;

  /// The most recent open call of that controller.
  InferenceCallSnapshot? ownOpen(Object owner) {
    for (var i = open.length - 1; i >= 0; i--) {
      final call = open[i];
      if (identical(call.scope?.owner, owner)) return call;
    }
    return null;
  }

  /// The last call of the scope, open or closed; null for a scope that
  /// never began a call, was closed, or is null.
  InferenceCallSnapshot? callOf(InferenceScope? scope) =>
      scope == null ? null : _calls[scope.id];

  ScopeTotals? totalsOf(InferenceScope? scope) =>
      scope == null ? null : _totals[scope.id];

  ThoughtSnapshot? thoughtOf(InferenceScope? scope) =>
      scope == null ? null : _thoughts[scope.id];
}

/// The one meter of the process (D1): every `OllamaService` feeds it
/// through an [InferenceCall]; the chip, the task card and the wait line
/// listen to it with `ValueListenableBuilder`. A piece never notifies: a
/// 250 ms frame publishes while a call is open and someone listens, so a
/// model at any speed costs at most four rebuilds per second (D16).
/// Without listeners there is no timer and [value] is built on read.
class InferenceActivity extends ChangeNotifier
    implements ValueListenable<InferenceActivitySnapshot> {
  InferenceActivity({
    DateTime Function()? now,
    Duration frame = const Duration(milliseconds: 250),
    Duration tau = const Duration(seconds: 2),
  }) : _now = now ?? DateTime.now,
       _frame = frame,
       _tau = tau {
    _host = _Host(this);
  }

  static final InferenceActivity instance = InferenceActivity();

  /// Scopes remembered at most; `closeScope` prunes earlier.
  static const int maxScopes = 32;

  /// A quiet frame still publishes every this many ticks: elapsed time and
  /// silence move without pieces.
  static const int publishEveryTicks = 4;

  /// A cancelled call counts as «ultima» from this much output.
  static const int lastCompletedMinTokens = 32;
  static const Duration lastCompletedMinGeneration = Duration(seconds: 1);

  final DateTime Function() _now;
  final Duration _frame;
  final Duration _tau;
  late final _Host _host;

  int _lastCallId = 0;
  final List<InferenceCall> _open = [];
  InferenceCall? _sticky;
  InferenceCallSnapshot? _lastCompleted;
  final LinkedHashMap<int, _ScopeState> _scopes = LinkedHashMap();
  final Map<String, TokenCalibration> _calibrations = {};

  Timer? _timer;
  Zone? _zone;
  bool _dirty = false;
  int _ticksSincePublish = 0;
  DateTime? _lastPublishAt;
  InferenceActivitySnapshot? _published;

  /// Opens a call attributed to `InferenceScope.current`. [streaming] false
  /// is `chat()`: measured, but without live numbers (D11).
  InferenceCall begin({
    required String url,
    required String model,
    bool streaming = true,
  }) {
    final scope = InferenceScope.current;
    final call = InferenceCall(
      _host,
      id: ++_lastCallId,
      scope: scope,
      url: url,
      model: model,
      streaming: streaming,
    );
    _open.add(call);
    if (scope != null) {
      final state = _stateFor(scope, create: true)!;
      state.last = call;
      state.lastSnapshot = null;
    }
    _changedNow();
    return call;
  }

  /// The published snapshot while someone listens; fresh otherwise.
  @override
  InferenceActivitySnapshot get value =>
      hasListeners ? (_published ??= _build(_now())) : _build(_now());

  /// Fresh, unthrottled: the scope's last call, open or closed.
  InferenceCallSnapshot? callOf(InferenceScope? scope) {
    if (scope == null) return null;
    final state = _scopes[scope.id];
    final call = state?.last;
    if (state == null || call == null) return null;
    return call.open ? call.snapshot(_now()) : _closedSnapshot(state, call);
  }

  ScopeTotals? totalsOf(InferenceScope? scope) {
    if (scope == null) return null;
    final state = _scopes[scope.id];
    return state == null ? null : _totals(scope.id, state);
  }

  ThoughtSnapshot? thoughtOf(InferenceScope? scope) {
    if (scope == null) return null;
    final state = _scopes[scope.id];
    return state == null ? null : _thought(state, _now());
  }

  /// Forgets the scope's last call, totals and thought. A call of that
  /// scope still open keeps running but does not bring the scope back.
  void closeScope(InferenceScope scope) {
    if (_scopes.remove(scope.id) == null) return;
    _changedNow();
  }

  /// `k` and `c` learnt for `(url, model)` in this instance.
  TokenCalibration calibration({required String url, required String model}) =>
      _calibrations.putIfAbsent('$url\n$model', TokenCalibration.new);

  /// True while the frame timer runs: only with a listener and an open
  /// call (or a pending change).
  @visibleForTesting
  bool get frameRunning => _timer != null;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    _zone ??= Zone.current;
    _syncTimer();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) {
      _zone = null;
      _published = null;
      _syncTimer();
    }
  }

  // ---- host side ----------------------------------------------------------

  void _onChanged(InferenceCall call) {
    final scope = call.scope;
    if (scope != null && call.hasThought) {
      final state = _scopes[scope.id];
      if (state != null && !identical(state.thought, call)) {
        state.thought = call;
        state.thoughtSnapshot = null;
      }
    }
    _changedLater();
  }

  void _onEnded(InferenceCall call, CallEnd how) {
    _open.remove(call);
    if (identical(_sticky, call)) _sticky = null;
    final snapshot = call.snapshot(_now());
    final scope = call.scope;
    if (scope != null) {
      final state = _scopes[scope.id];
      if (state != null) {
        state.add(snapshot);
        if (identical(state.last, call)) state.lastSnapshot = snapshot;
      }
    }
    if (_countsAsLast(snapshot, how)) _lastCompleted = snapshot;
    _changedNow();
  }

  static bool _countsAsLast(InferenceCallSnapshot s, CallEnd how) {
    if (s.finalTokensPerSecond == null) return false;
    return switch (how) {
      CallEnd.ok => true,
      CallEnd.error => false,
      CallEnd.cancelled =>
        s.outputTokens >= lastCompletedMinTokens &&
            (s.generation ?? Duration.zero) >= lastCompletedMinGeneration,
    };
  }

  // ---- scopes -------------------------------------------------------------

  _ScopeState? _stateFor(InferenceScope scope, {required bool create}) {
    final existing = _scopes[scope.id];
    if (existing != null || !create) return existing;
    final state = _ScopeState();
    _scopes[scope.id] = state;
    _evictScopes();
    return state;
  }

  /// Keeps the [maxScopes] most recent scopes: the oldest whose last call
  /// is closed go first; one with an open call is never evicted, and
  /// neither is the state being created — its call is not attached yet
  /// (`last == null`), and evicting it would leave the new scope without
  /// `callOf`, `totalsOf` and `thoughtOf` while its call runs.
  void _evictScopes() {
    if (_scopes.length <= maxScopes) return;
    for (final id in _scopes.keys.toList()) {
      if (_scopes.length <= maxScopes) return;
      final last = _scopes[id]!.last;
      if (last != null && !last.open) _scopes.remove(id);
    }
  }

  InferenceCallSnapshot _closedSnapshot(_ScopeState state, InferenceCall call) {
    final cached = state.lastSnapshot;
    if (cached != null && cached.id == call.id) return cached;
    return state.lastSnapshot = call.snapshot(_now());
  }

  ScopeTotals _totals(int scopeId, _ScopeState state) {
    var calls = state.calls;
    var prompt = state.promptTokens;
    var output = state.outputTokens;
    var generationMs = state.generationMs;
    var reread = state.promptReread;
    var exact = state.exact;
    var lastContext = state.lastContextTokens;
    for (final call in _open) {
      if (call.scope?.id != scopeId) continue;
      calls++;
      prompt += call.promptTokens ?? 0;
      output += call.outputTokens;
      generationMs += call.generation?.inMilliseconds ?? 0;
      final r = call.promptReread;
      if (r != null) reread = (reread ?? 0) + r;
      exact = exact && call.outputExact;
      final p = call.promptTokens;
      if (p != null) lastContext = p + call.outputTokens;
    }
    return ScopeTotals(
      calls: calls,
      promptTokens: prompt,
      outputTokens: output,
      generationMs: generationMs,
      promptReread: reread,
      exact: exact,
      lastContextTokens: lastContext,
    );
  }

  ThoughtSnapshot? _thought(_ScopeState state, DateTime now) {
    final call = state.thought;
    if (call == null) return null;
    if (call.open) {
      return ThoughtSnapshot(
        callId: call.id,
        text: call.reasoningTail,
        live: call.phase == InferencePhase.thinking,
        thinking: call.thinkingAt(now) ?? Duration.zero,
      );
    }
    return state.thoughtSnapshot ??= ThoughtSnapshot(
      callId: call.id,
      text: call.reasoningTail,
      live: false,
      thinking: call.thinkingAt(now) ?? Duration.zero,
    );
  }

  InferenceCall? _resolveCurrent() {
    final sticky = _sticky;
    if (sticky != null && sticky.open) return sticky;
    _sticky = null;
    for (final call in _open) {
      if (call.firstTokenAt != null) return _sticky = call;
    }
    return _open.firstOrNull;
  }

  InferenceActivitySnapshot _build(DateTime now) {
    final open = <InferenceCallSnapshot>[];
    final byId = <int, InferenceCallSnapshot>{};
    for (final call in _open) {
      final s = call.snapshot(now);
      open.add(s);
      byId[call.id] = s;
    }
    final current = _resolveCurrent();
    final calls = <int, InferenceCallSnapshot>{};
    final totals = <int, ScopeTotals>{};
    final thoughts = <int, ThoughtSnapshot>{};
    for (final entry in _scopes.entries) {
      final state = entry.value;
      final last = state.last;
      if (last != null) {
        calls[entry.key] = byId[last.id] ?? _closedSnapshot(state, last);
      }
      totals[entry.key] = _totals(entry.key, state);
      final thought = _thought(state, now);
      if (thought != null) thoughts[entry.key] = thought;
    }
    return InferenceActivitySnapshot._(
      takenAt: now,
      current: current == null ? null : byId[current.id],
      open: List.unmodifiable(open),
      lastCompleted: _lastCompleted,
      calls: calls,
      totals: totals,
      thoughts: thoughts,
    );
  }

  // ---- publication --------------------------------------------------------

  /// A piece or a field: the next frame publishes.
  void _changedLater() {
    if (_frame == Duration.zero) {
      _publish();
      return;
    }
    _dirty = true;
    _syncTimer();
  }

  /// `begin`, `end`, `closeScope`: at once if the last publication is older
  /// than a frame, otherwise at the tick.
  void _changedNow() {
    if (_frame == Duration.zero) {
      _publish();
      return;
    }
    _dirty = true;
    final last = _lastPublishAt;
    if (hasListeners && (last == null || _now().difference(last) >= _frame)) {
      _publish();
      return;
    }
    _syncTimer();
  }

  void _publish() {
    final now = _now();
    _published = _build(now);
    _lastPublishAt = now;
    _dirty = false;
    _ticksSincePublish = 0;
    notifyListeners();
    _syncTimer();
  }

  void _tick(Timer _) {
    _ticksSincePublish++;
    if (_dirty || _ticksSincePublish >= publishEveryTicks) {
      _publish();
    } else {
      _syncTimer();
    }
  }

  /// The frame runs only with a listener and something to say: an open
  /// call, or a change not yet published. It is born in the zone of the
  /// first listener, so a widget test's fake clock drives it.
  void _syncTimer() {
    final wanted =
        hasListeners && _frame > Duration.zero && (_open.isNotEmpty || _dirty);
    if (wanted && _timer == null) {
      final zone = _zone ?? Zone.current;
      _timer = zone.run(() => Timer.periodic(_frame, _tick));
    } else if (!wanted && _timer != null) {
      _timer!.cancel();
      _timer = null;
    }
  }
}

class _Host implements InferenceCallHost {
  _Host(this._activity);

  final InferenceActivity _activity;

  @override
  DateTime now() => _activity._now();

  @override
  Duration get tau => _activity._tau;

  @override
  TokenCalibration calibrationFor(String url, String model) =>
      _activity.calibration(url: url, model: model);

  @override
  void callChanged(InferenceCall call) => _activity._onChanged(call);

  @override
  void callEnded(InferenceCall call, CallEnd how) =>
      _activity._onEnded(call, how);
}

/// What the meter keeps per scope: the last call (open or closed), the
/// last call that thought, and the running sums of the closed ones.
class _ScopeState {
  InferenceCall? last;
  InferenceCallSnapshot? lastSnapshot;
  InferenceCall? thought;
  ThoughtSnapshot? thoughtSnapshot;
  int calls = 0;
  int promptTokens = 0;
  int outputTokens = 0;
  int generationMs = 0;
  int? promptReread;
  bool exact = true;
  int? lastContextTokens;

  void add(InferenceCallSnapshot s) {
    calls++;
    promptTokens += s.promptTokens ?? 0;
    outputTokens += s.outputTokens;
    generationMs += s.generation?.inMilliseconds ?? 0;
    final r = s.promptReread;
    if (r != null) promptReread = (promptReread ?? 0) + r;
    exact = exact && s.outputExact;
    lastContextTokens = s.contextTokens ?? lastContextTokens;
  }
}
