import 'dart:async';
import 'dart:collection';

/// Who may use the GPU between the local text model and a generation of
/// images or video (spec 2026-12-21-generation-priority).
///
/// One card holds one big model at a time. On 2026-12-21 a video started in
/// ComfyUI while Qwen kept 24 of the 32 GB: the card filled up, the driver
/// hung for two minutes evicting memory, the app went away and ComfyUI died
/// of «out of memory». Nothing stood between the two. This does:
///
/// - Generations take turns ([takeTurn]), in the order they asked: never two
///   on the card.
/// - While a turn has the text model paused ([GpuTurn.pauseText]), every call
///   to a local text engine waits at the door ([textCall]) instead of hitting
///   a stopped server, or waking up the reserve engine on the very card the
///   generation needs. A call to a cloud engine never waits.
/// - The pause is asked first, then the calls already running are waited for
///   ([GpuTurn.textIdle]): a reply is never cut in half.
///
/// Pure Dart. One per process ([instance]), like `InferenceActivity`: the
/// chat, the queue and every other caller share the card, so they share this.
class GpuLease {
  GpuLease();

  static GpuLease instance = GpuLease();

  final Queue<_Waiting> _line = Queue();
  final StreamController<bool> _changes = StreamController.broadcast(
    sync: true,
  );
  GpuTurn? _turn;
  bool _paused = false;
  int _pauses = 0;
  int _textCalls = 0;
  int _textWaiting = 0;
  Completer<void>? _resumed;
  Completer<void>? _idle;

  /// Local text calls wait now.
  bool get textPaused => _paused;

  /// How many times the text model was paused: a call that sees it grow had
  /// its engine stopped under it, even when the engine is already back.
  int get textPauses => _pauses;

  /// A generation has the turn.
  bool get busy => _turn != null;

  /// Generations waiting for their turn.
  int get waiting => _line.length;

  /// Local text calls running now.
  int get textCalls => _textCalls;

  /// Local text calls waiting at the door now.
  int get textWaiting => _textWaiting;

  /// Completes when the text model is not paused (at once when it is not).
  Future<void> whenTextResumes() async {
    while (_paused) {
      await (_resumed ??= Completer<void>()).future;
    }
  }

  /// [textPaused], each time it changes.
  Stream<bool> get changes => _changes.stream;

  /// The turn of a generation, once the ones before it ended. [cancelled]
  /// leaves the line: the answer is then null.
  Future<GpuTurn?> takeTurn({Future<void>? cancelled}) async {
    if (_turn == null && _line.isEmpty) return _turn = GpuTurn._(this);
    final me = _Waiting();
    _line.add(me);
    if (cancelled != null) {
      unawaited(
        cancelled.then((_) {
          if (_line.remove(me)) me.turn.complete(null);
        }),
      );
    }
    return me.turn.future;
  }

  /// Runs one call to a local text engine at [url]: waits while the text
  /// model is paused, then counts as running until [LocalTextCall.end].
  /// Null when [cancelled] came first. An address off this machine never
  /// waits and is never counted.
  Future<LocalTextCall?> textCall(String url, {Future<void>? cancelled}) async {
    if (!isLocal(url)) return LocalTextCall._(null);
    var gone = false;
    if (_paused && cancelled != null) {
      unawaited(cancelled.then((_) => gone = true));
    }
    while (_paused) {
      final resumed = (_resumed ??= Completer<void>()).future;
      _textWaiting++;
      try {
        await (cancelled == null
            ? resumed
            : Future.any<void>([resumed, cancelled]));
      } finally {
        _textWaiting--;
      }
      if (gone) return null;
    }
    _textCalls++;
    return LocalTextCall._(this);
  }

  /// Whether [url] is an engine on this machine: the only ones that share
  /// its card.
  static bool isLocal(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase();
    return host == 'localhost' ||
        host == '::1' ||
        (host != null && host.startsWith('127.'));
  }

  void _textEnded() {
    if (_textCalls > 0) _textCalls--;
    if (_textCalls > 0) return;
    _idle?.complete();
    _idle = null;
  }

  void _setPaused(bool on) {
    if (_paused == on) return;
    _paused = on;
    if (on) _pauses++;
    if (!on) {
      _resumed?.complete();
      _resumed = null;
    }
    _changes.add(on);
  }

  void _turnEnded(GpuTurn turn, {required bool keepPause}) {
    if (!identical(_turn, turn)) return;
    if (!keepPause || _line.isEmpty) _setPaused(false);
    _turn = null;
    if (_line.isEmpty) return;
    final next = _line.removeFirst();
    next.turn.complete(_turn = GpuTurn._(this));
  }
}

class _Waiting {
  final turn = Completer<GpuTurn?>();
}

/// The turn of one generation; [end] gives it back.
class GpuTurn {
  GpuTurn._(this._lease);

  final GpuLease _lease;

  bool get _mine => identical(_lease._turn, this);

  /// From now on new local text calls wait; the ones running go on
  /// ([textIdle]).
  void pauseText() {
    if (_mine) _lease._setPaused(true);
  }

  /// Completes when no local text call runs: true, or false when
  /// [cancelled] came first.
  Future<bool> textIdle({Future<void>? cancelled}) async {
    if (_lease._textCalls == 0) return true;
    final idle = (_lease._idle ??= Completer<void>()).future.then((_) => true);
    if (cancelled == null) return idle;
    return Future.any([idle, cancelled.then((_) => false)]);
  }

  /// The text calls go on, and the next generation takes its turn. With
  /// [keepPause] and a generation in line the text model stays paused for
  /// it: no point in loading 24 GB to drop them again. Twice is once.
  void end({bool keepPause = false}) =>
      _lease._turnEnded(this, keepPause: keepPause);
}

/// One local text call let through by [GpuLease.textCall].
class LocalTextCall {
  LocalTextCall._(this._lease);

  GpuLease? _lease;

  /// Twice is once.
  void end() {
    final lease = _lease;
    _lease = null;
    lease?._textEnded();
  }
}
