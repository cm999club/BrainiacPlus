import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'force_layout.dart';

/// A graph to lay out: the arguments of [ForceLayout], as one value that
/// can cross into an isolate.
class LayoutInput {
  LayoutInput({
    required this.nodeCount,
    required this.edgeSources,
    required this.edgeTargets,
    this.params = const ForceLayoutParams(),
    this.initialPositions,
    this.initialAlpha = 1,
    this.held,
    this.holdTicks = 0,
  });

  final int nodeCount;
  final Int32List edgeSources;
  final Int32List edgeTargets;
  final ForceLayoutParams params;

  /// An earlier layout to carry over (`[x0, y0, x1, …]`); NaN = a node
  /// with no position yet. See [ForceLayout].
  final Float32List? initialPositions;

  /// The heat the layout starts from (clamped to 0..1): 1 lays the graph
  /// out from scratch, [warmLayoutAlpha] resettles carried positions (see
  /// [warmStartAlpha]).
  final double initialAlpha;

  /// Per node, non-zero = stays where it starts for the first [holdTicks]
  /// ticks, then moves freely ([ForceLayout.hold]): on a warm restart, the
  /// nodes the user already sees, while the new ones spread. Null = none.
  final Uint8List? held;

  /// How long [held] lasts, in ticks; 0 holds nothing.
  final int holdTicks;
}

/// The alpha a layout restarts from when most of its nodes already have a
/// place: d3's `alpha(0.3).restart()`, a resettle instead of a new layout.
/// It settles in 248 ticks instead of 300, and the nodes already on the
/// map move far less.
const double warmLayoutAlpha = 0.3;

/// The ticks a warm restart holds the nodes it carried where they were
/// (spec F3 §4.4): about the first quarter of its 248, while alpha falls
/// from [warmLayoutAlpha] to ~0.075. The new nodes spread around a map
/// that stays put, and only then does everything resettle, gently.
///
/// Misurato con `tool/graph_lod_stats.dart`, aprendo una alla volta le 6
/// cartelle più grandi di BrainiacPlus, bp, lumenbistro e
/// verdeurbano: lo spostamento mediano delle unità non aperte scende
/// da 1,33–1,99 a 0,57–0,90 `linkDistance` (gate ≤ 1). Più tick lo
/// abbassano ancora, ma stringono i file aperti contro unità ferme; alpha
/// 0,1 senza tenuta resta a 0,79–1,15.
const int warmHoldTicks = 60;

/// The alpha a layout should start from at [start] (`[x0, y0, …]`, NaN =
/// no place yet): [warmLayoutAlpha] when at least half the nodes have a
/// place, else 1 (a cold start, as from the seed).
double warmStartAlpha(Float32List? start) {
  if (start == null || start.length < 2) return 1;
  final n = start.length ~/ 2;
  var placed = 0;
  for (var i = 0; i < n; i++) {
    if (start[2 * i].isFinite && start[2 * i + 1].isFinite) placed++;
  }
  return 2 * placed >= n ? warmLayoutAlpha : 1;
}

/// One picture of a layout in progress.
class LayoutFrame {
  const LayoutFrame({
    required this.positions,
    required this.alpha,
    required this.tick,
    required this.settled,
    required this.generation,
  });

  /// `[x0, y0, x1, y1, …]`, 2 × nodeCount values. Owned by the listener:
  /// the runner never writes into a frame it has delivered.
  final Float32List positions;

  /// The simulation's heat when the frame was taken.
  final double alpha;

  /// Ticks run since the graph was started.
  final int tick;

  /// True on the frame that ends a run: nothing more comes until [pin],
  /// [LayoutRunner.reheat] or [LayoutRunner.start] wakes the layout.
  final bool settled;

  /// Which [LayoutRunner.start] call this frame belongs to (1, 2, …).
  final int generation;
}

/// A frame as the runners make it: it also says how many unpins the
/// engine had applied when it was taken, so one already in flight at a
/// release still shows the node where it was let go.
class _RunnerFrame extends LayoutFrame {
  const _RunnerFrame({
    required super.positions,
    required super.alpha,
    required super.tick,
    required super.settled,
    required super.generation,
    required this.unpinsApplied,
  });

  final int unpinsApplied;
}

/// Drives a [ForceLayout] off the frame path and streams its positions.
///
/// One runner per view: two views of the same graph pan, pin and drag
/// independently, so each owns its own layout (see
/// `layoutRunnerFactoryProvider`). The view creates it, listens to
/// [frames], calls [start] and, when it goes away, [dispose].
abstract class LayoutRunner {
  /// Broadcast. Nothing is ever emitted from inside a call, so a listener
  /// added right after [start] still gets the first frame. Engine errors
  /// arrive as stream errors; the stream closes on [dispose].
  Stream<LayoutFrame> get frames;

  /// Lays out [input], replacing any graph in progress: from this call on
  /// no frame of an earlier graph is delivered, and earlier pins are gone.
  /// Throws [StateError] after [dispose].
  void start(LayoutInput input);

  /// Holds [node] at ([x], [y]) until [unpin]: every frame delivered after
  /// this call shows it there (pin during drag is immediate). A settled
  /// layout posts one frame with the node moved; like d3's drag, call
  /// [reheat] as well to let the others follow. Throws [RangeError] for a
  /// node outside the current graph; ignored after [dispose].
  void pin(int node, double x, double y);

  /// Lets [node] move again. Throws [RangeError] for a node outside the
  /// current graph; ignored after [dispose].
  void unpin(int node);

  /// Drag start: the layout warms up and keeps stepping until [cool].
  ///
  /// [paced] (the default) ties the simulation to the clock as d3 does:
  /// one tick per frame until it settles again, so the neighbours drift
  /// after the dragged node and, once released, everything eases to rest
  /// over a few seconds. Unpaced it steps as fast as the slices allow and
  /// the picture jumps to rest (reduced motion). A [start] runs unpaced.
  void reheat({bool paced = true});

  /// Drag end: the layout cools down, posts its settled frame and stops.
  void cool();

  /// New forces for the graph being laid out (the «Forze» panel), with the
  /// nodes where they are: d3's `alpha(0.3).restart()`, so alpha goes up
  /// to [alpha] (never down) and the layout resettles under them, one tick
  /// per frame when [paced] (see [reheat]; unpaced it jumps to rest).
  /// Ignored before the first [start] and after [dispose]; the next
  /// [start] takes the params of its own input.
  void setParams(
    ForceLayoutParams params, {
    double alpha = warmLayoutAlpha,
    bool paced = true,
  });

  /// Stops stepping, releases the thread and closes [frames]. Idempotent;
  /// no frame is delivered once the returned future completes.
  Future<void> dispose();
}

/// Up to this many nodes the layout runs on the calling isolate
/// ([InlineLayoutRunner]); above, in its own ([IsolateLayoutRunner]).
///
/// Misurato sul grafo vero (sottografi BFS dall'hub più connesso, JIT,
/// Ryzen 9 9950X3D): 500 nodi costano 0,15 ms/tick e 51 ms di CPU in
/// tutto, ~3 frame di budget UI, che l'InlineLayoutRunner spalma in 15
/// fette da ≤ 4 ms (assestato in ~280 ms). 1000 nodi sono 154 ms (~10
/// frame), 1500 sono 264 ms (~16): troppi per il thread UI. Uno spawn
/// costa 0,2–3,5 ms, quindi sopra soglia l'isolate non costa quasi niente
/// e si assesta pure prima (500 nodi in ~50 ms, il grafo intero in ~2,2 s).
const int inlineLayoutMaxNodes = 500;

/// A view laid out in an isolate comes back to the calling isolate only
/// below this many nodes: between it and [inlineLayoutMaxNodes] it stays
/// where it is, so a graph that hovers around 500 nodes (a folder opened
/// and closed, a filter typed) does not spawn and kill an isolate each time.
const int inlineLayoutReturnNodes = 400;

/// Which thread a layout runs on: [InlineLayoutRunner] or
/// [IsolateLayoutRunner].
enum LayoutRunnerKind { inline, isolate }

/// The thread for a graph of [nodeCount] nodes laid out by a view whose
/// runner is of the [current] kind (null: none yet), with hysteresis
/// (spec F3 §4.4): into the isolate above [inlineLayoutMaxNodes], back
/// inline only below [inlineLayoutReturnNodes].
LayoutRunnerKind layoutRunnerKindFor(LayoutRunnerKind? current, int nodeCount) {
  if (current == LayoutRunnerKind.isolate) {
    return nodeCount < inlineLayoutReturnNodes
        ? LayoutRunnerKind.inline
        : LayoutRunnerKind.isolate;
  }
  return nodeCount > inlineLayoutMaxNodes
      ? LayoutRunnerKind.isolate
      : LayoutRunnerKind.inline;
}

/// The runner for a new view of a graph of [nodeCount] nodes:
/// `layoutRunnerKindFor(null, nodeCount)`. A view whose graph later grows
/// or shrinks asks [layoutRunnerKindFor] whether to change it; when it
/// does, the count is past both thresholds, so this gives the other kind.
LayoutRunner createLayoutRunner(int nodeCount) =>
    switch (layoutRunnerKindFor(null, nodeCount)) {
      LayoutRunnerKind.inline => InlineLayoutRunner(),
      LayoutRunnerKind.isolate => IsolateLayoutRunner(),
    };

/// The calling-isolate runner: slices of at most [sliceBudget] spaced by
/// [frameInterval] Timers, one frame per slice (one tick per slice after a
/// paced reheat). The UI thread keeps most of every frame, and widget
/// tests drive it with `tester.pump(duration)`.
class InlineLayoutRunner extends _LayoutRunnerBase {
  InlineLayoutRunner({
    Duration sliceBudget = const Duration(milliseconds: 4),
    Duration frameInterval = const Duration(milliseconds: 16),
  }) {
    _loop = _LayoutLoop(
      sliceBudget: sliceBudget,
      frameInterval: frameInterval,
      // Mai un timer a zero in coda all'altro: con FakeAsync un layout
      // caldo terrebbe `pump()` in un giro senza fine.
      sliceGap: frameInterval,
      postEverySlice: true,
      onFrame: (generation, positions, alpha, tick, settled, unpins) =>
          _deliver(
            _RunnerFrame(
              // Il buffer del motore viene riscritto al tick dopo.
              positions: Float32List.fromList(positions),
              alpha: alpha,
              tick: tick,
              settled: settled,
              generation: generation,
              unpinsApplied: unpins,
            ),
          ),
      onError: _deliverError,
    );
  }

  late final _LayoutLoop _loop;

  @override
  void _startLayout(LayoutInput input, int generation) =>
      _loop.start(input, generation);

  @override
  void _pinLayout(int node, double x, double y) => _loop.pin(node, x, y);

  @override
  void _unpinLayout(int node, int seq) => _loop.unpin(node, seq);

  @override
  void _reheatLayout(bool paced) => _loop.reheat(paced: paced);

  @override
  void _coolLayout() => _loop.cool();

  @override
  void _paramsLayout(ForceLayoutParams params, double alpha, bool paced) =>
      _loop.setParams(params, alpha: alpha, paced: paced);

  @override
  Future<void> _shutdown() async => _loop.stop();
}

/// The off-thread runner: one long-lived isolate per runner, spawned at
/// the first [start] and fed commands over a [SendPort].
///
/// Inside, the layout steps in slices of about [sliceBudget], yielding to
/// the isolate's event loop between them so a pin or a new graph is read
/// within one slice, and posts at most one frame per [frameInterval] as
/// [TransferableTypedData] (the send is O(1), the receiver materializes it
/// without a copy); after a paced reheat, one tick and one frame per
/// [frameInterval]. Once settled it posts the final frame and holds no
/// timer until a command wakes it.
class IsolateLayoutRunner extends _LayoutRunnerBase {
  IsolateLayoutRunner({
    this.sliceBudget = const Duration(milliseconds: 10),
    this.frameInterval = const Duration(milliseconds: 16),
  });

  final Duration sliceBudget;
  final Duration frameInterval;

  RawReceivePort? _messages;
  RawReceivePort? _errors;
  RawReceivePort? _exits;
  Isolate? _isolate;
  SendPort? _commands;
  Future<void>? _spawned;
  final _exited = Completer<void>();
  // Un errore non gestito nell'isolate è già arrivato sullo stream: la sua
  // uscita, subito dopo, non ne aggiunge un secondo.
  bool _crashed = false;
  // Comandi dati prima che l'isolate sia pronto, in ordine.
  final _pending = <List<Object?>>[];

  @override
  void _startLayout(LayoutInput input, int generation) {
    // Finché l'isolate non risponde, un grafo nuovo rende inutile tutto
    // quello che era in coda per il vecchio.
    if (_commands == null) _pending.clear();
    _send([_cmdStart, generation, input]);
  }

  @override
  void _pinLayout(int node, double x, double y) => _send([_cmdPin, node, x, y]);

  @override
  void _unpinLayout(int node, int seq) => _send([_cmdUnpin, node, seq]);

  @override
  void _reheatLayout(bool paced) => _send([_cmdReheat, paced]);

  @override
  void _coolLayout() => _send([_cmdCool]);

  @override
  void _paramsLayout(ForceLayoutParams params, double alpha, bool paced) =>
      _send([_cmdParams, params, alpha, paced]);

  /// For tests only: an uncaught error inside the isolate, which then
  /// exits as it would on any crash.
  void debugCrash() {
    if (!_disposed) _send([_cmdDebugCrash]);
  }

  void _send(List<Object?> command) {
    final port = _commands;
    if (port != null) {
      port.send(command);
      return;
    }
    _pending.add(command);
    _spawned ??= _spawn();
  }

  Future<void> _spawn() async {
    final messages = _messages = RawReceivePort(_onMessage, 'layout frames');
    final errors = _errors = RawReceivePort(_onError, 'layout errors');
    final exits = _exits = RawReceivePort(_onExit, 'layout exit');
    try {
      _isolate = await Isolate.spawn(
        _layoutIsolateMain,
        [
          messages.sendPort,
          sliceBudget.inMicroseconds,
          frameInterval.inMicroseconds,
        ],
        onError: errors.sendPort,
        onExit: exits.sendPort,
        debugName: 'graph-layout',
      );
    } catch (error, stack) {
      if (!_exited.isCompleted) _exited.complete();
      _fail(error, stack);
    }
  }

  void _onMessage(Object? message) {
    final m = message as List<Object?>;
    switch (m[0]) {
      case _msgReady:
        final port = _commands = m[1] as SendPort;
        for (final command in _pending) {
          port.send(command);
        }
        _pending.clear();
      case _msgFrame:
        final generation = m[1] as int;
        // Un frame di un grafo vecchio si butta senza materializzarlo.
        if (!_wants(generation)) return;
        final data = m[2] as TransferableTypedData;
        _deliver(
          _RunnerFrame(
            positions: data.materialize().asFloat32List(),
            alpha: m[3] as double,
            tick: m[4] as int,
            settled: m[5] as bool,
            generation: generation,
            unpinsApplied: m[6] as int,
          ),
        );
      case _msgError:
        final stack = m[3] as String;
        _deliverError(
          m[1] as int,
          RemoteError(m[2] as String, stack),
          StackTrace.fromString(stack),
        );
    }
  }

  /// An error nobody caught inside the isolate (onError: `[message,
  /// stack]`); with errorsAreFatal the isolate then exits.
  void _onError(Object? message) {
    final m = message as List<Object?>;
    final stack = m[1] as String? ?? '';
    _crashed = true;
    _deliverAnyError(
      RemoteError(m[0] as String? ?? 'error', stack),
      StackTrace.fromString(stack),
    );
  }

  void _onExit(Object? _) {
    if (!_exited.isCompleted) _exited.complete();
    if (_crashed) {
      if (!_disposed) unawaited(dispose());
      return;
    }
    _fail(StateError('graph layout isolate exited'), StackTrace.current);
  }

  /// The isolate is gone without a dispose: say so on the stream, then
  /// behave as disposed (the view sees the error and the end).
  void _fail(Object error, StackTrace stack) {
    if (_disposed) return;
    _deliverAnyError(error, stack);
    unawaited(dispose());
  }

  @override
  Future<void> _shutdown() async {
    _pending.clear();
    final spawned = _spawned;
    if (spawned != null) {
      await spawned;
      final isolate = _isolate;
      if (isolate != null && !_exited.isCompleted) {
        isolate.kill(priority: Isolate.immediate);
        // onExit conferma che l'isolate non esiste più; il timeout è solo
        // una rete, dispose deve finire comunque.
        await _exited.future.timeout(
          const Duration(seconds: 2),
          onTimeout: () {},
        );
      }
    }
    _messages?.close();
    _errors?.close();
    _exits?.close();
    _commands = null;
  }
}

/// What both runners share on the listening side: the stream, the
/// generation rule, the pin overlay and the dispose bookkeeping.
abstract class _LayoutRunnerBase implements LayoutRunner {
  final _controller = StreamController<LayoutFrame>.broadcast();
  int _generation = 0;
  int _nodeCount = 0;
  bool _disposed = false;
  Future<void>? _disposing;
  // Gli unpin dati finora, numerati: ogni frame dice fin dove il motore li
  // aveva applicati.
  int _unpins = 0;
  // I pin da riscrivere in ogni frame consegnato, anche in quelli già in
  // viaggio quando sono arrivati: (x, y, unpin), dove unpin è 0 finché il
  // nodo è tenuto e poi il numero del suo unpin. Un nodo rilasciato resta
  // dove lo si è lasciato finché non arriva un frame calcolato dopo il
  // rilascio: prima, i frame in coda lo mostrerebbero indietro lungo il
  // trascinamento.
  final _pins = <int, (double, double, int)>{};

  // Filtrato alla consegna, non all'invio: un frame accodato prima di uno
  // start() e consegnato dopo viene comunque scartato.
  @override
  late final Stream<LayoutFrame> frames = _controller.stream
      .where((f) => !_disposed && f.generation == _generation)
      .map(_withPins);

  LayoutFrame _withPins(LayoutFrame frame) {
    final applied = frame is _RunnerFrame ? frame.unpinsApplied : _unpins;
    _pins.removeWhere((_, pin) => pin.$3 != 0 && pin.$3 <= applied);
    final p = frame.positions;
    _pins.forEach((node, at) {
      p[2 * node] = at.$1;
      p[2 * node + 1] = at.$2;
    });
    return frame;
  }

  bool _wants(int generation) => !_disposed && generation == _generation;

  void _deliver(LayoutFrame frame) {
    if (_wants(frame.generation)) _controller.add(frame);
  }

  void _deliverError(int generation, Object error, StackTrace stack) {
    if (_wants(generation)) _controller.addError(error, stack);
  }

  void _deliverAnyError(Object error, StackTrace stack) {
    if (!_disposed) _controller.addError(error, stack);
  }

  void _startLayout(LayoutInput input, int generation);
  void _pinLayout(int node, double x, double y);
  void _unpinLayout(int node, int seq);
  void _reheatLayout(bool paced);
  void _coolLayout();
  void _paramsLayout(ForceLayoutParams params, double alpha, bool paced);
  Future<void> _shutdown();

  @override
  void start(LayoutInput input) {
    if (_disposed) throw StateError('LayoutRunner used after dispose()');
    _generation++;
    _nodeCount = input.nodeCount;
    _pins.clear();
    _startLayout(input, _generation);
  }

  @override
  void pin(int node, double x, double y) {
    if (_disposed) return;
    RangeError.checkValueInInterval(node, 0, _nodeCount - 1, 'node');
    _pins[node] = (x, y, 0);
    _pinLayout(node, x, y);
  }

  @override
  void unpin(int node) {
    if (_disposed) return;
    RangeError.checkValueInInterval(node, 0, _nodeCount - 1, 'node');
    final seq = ++_unpins;
    final held = _pins[node];
    if (held != null) _pins[node] = (held.$1, held.$2, seq);
    _unpinLayout(node, seq);
  }

  @override
  void reheat({bool paced = true}) {
    if (_disposed || _generation == 0) return;
    _reheatLayout(paced);
  }

  @override
  void cool() {
    if (_disposed || _generation == 0) return;
    _coolLayout();
  }

  @override
  void setParams(
    ForceLayoutParams params, {
    double alpha = warmLayoutAlpha,
    bool paced = true,
  }) {
    if (_disposed || _generation == 0) return;
    _paramsLayout(params, alpha, paced);
  }

  @override
  Future<void> dispose() => _disposing ??= _dispose();

  Future<void> _dispose() async {
    _disposed = true;
    _pins.clear();
    await _shutdown();
    await _controller.close();
  }
}

// Protocollo fra runner e isolate: liste con un tag intero in testa.
const int _cmdStart = 0; // [tag, generation, LayoutInput]
const int _cmdPin = 1; // [tag, node, x, y]
const int _cmdUnpin = 2; // [tag, node, numero dell'unpin]
const int _cmdReheat = 3; // [tag, paced]
const int _cmdCool = 4; // [tag]
const int _cmdDebugCrash = 5; // [tag]: solo per i test
const int _cmdParams = 6; // [tag, ForceLayoutParams, alpha, paced]

const int _msgReady = 0; // [tag, SendPort dei comandi]
// [tag, generation, TTD, alpha, tick, settled, unpin applicati]
const int _msgFrame = 1;
const int _msgError = 2; // [tag, generation, message, stack]

/// The isolate's entry: `[SendPort toRunner, sliceBudgetµs, frameIntervalµs]`.
void _layoutIsolateMain(List<Object?> args) {
  final toRunner = args[0] as SendPort;
  final loop = _LayoutLoop(
    sliceBudget: Duration(microseconds: args[1] as int),
    frameInterval: Duration(microseconds: args[2] as int),
    sliceGap: Duration.zero,
    postEverySlice: false,
    onFrame: (generation, positions, alpha, tick, settled, unpins) =>
        toRunner.send([
          _msgFrame,
          generation,
          // Copia il buffer del motore in uno trasferibile: l'invio è O(1).
          TransferableTypedData.fromList([positions]),
          alpha,
          tick,
          settled,
          unpins,
        ]),
    onError: (generation, error, stack) =>
        toRunner.send([_msgError, generation, '$error', '$stack']),
  );
  final commands = RawReceivePort(null, 'layout commands');
  commands.handler = (Object? message) {
    final m = message as List<Object?>;
    switch (m[0]) {
      case _cmdStart:
        loop.start(m[2] as LayoutInput, m[1] as int);
      case _cmdPin:
        loop.pin(m[1] as int, m[2] as double, m[3] as double);
      case _cmdUnpin:
        loop.unpin(m[1] as int, m[2] as int);
      case _cmdReheat:
        loop.reheat(paced: m[1] as bool);
      case _cmdCool:
        loop.cool();
      case _cmdParams:
        loop.setParams(
          m[1] as ForceLayoutParams,
          alpha: m[2] as double,
          paced: m[3] as bool,
        );
      case _cmdDebugCrash:
        throw StateError('debugCrash');
    }
  };
  toRunner.send([_msgReady, commands.sendPort]);
}

typedef _FrameSink =
    void Function(
      int generation,
      Float32List positions,
      double alpha,
      int tick,
      bool settled,
      int unpinsApplied,
    );

typedef _ErrorSink =
    void Function(int generation, Object error, StackTrace stack);

/// Steps one [ForceLayout] in time slices: the part both runners share.
/// They differ only in where it runs, how far apart the slices are and how
/// a frame leaves.
///
/// A slice runs ticks while one more (at the average cost so far) still
/// fits in [sliceBudget], always at least one. A frame goes out when the
/// layout settles, on the first slice after a start or a wake, and
/// otherwise every slice ([postEverySlice]) or once [frameInterval] has
/// passed. After a paced reheat a slice is one tick and one frame, one
/// slice per [frameInterval]: the wall clock, not the CPU, sets how fast
/// a dragged graph moves. Settled, it schedules nothing until a command
/// wakes it.
class _LayoutLoop {
  _LayoutLoop({
    required this.sliceBudget,
    required this.frameInterval,
    required this.sliceGap,
    required this.postEverySlice,
    required this.onFrame,
    required this.onError,
  });

  final Duration sliceBudget;
  final Duration frameInterval;
  final Duration sliceGap;
  final bool postEverySlice;
  final _FrameSink onFrame;
  final _ErrorSink onError;

  ForceLayout? _layout;
  int _generation = 0;
  int _ticks = 0;
  int _unpins = 0;
  bool _paced = false;
  Timer? _timer;
  bool _postDue = false;
  final _sincePost = Stopwatch();
  final _sliceWatch = Stopwatch();

  void start(LayoutInput input, int generation) {
    stop();
    _generation = generation;
    _ticks = 0;
    _paced = false;
    try {
      final layout = ForceLayout(
        input.nodeCount,
        input.edgeSources,
        input.edgeTargets,
        params: input.params,
        initialPositions: input.initialPositions,
      );
      // Niente da disporre: assestato prima di cominciare. Un riavvio
      // tiepido parte da un alpha più basso (d3: alpha(0.3).restart()).
      layout.alpha = input.nodeCount == 0
          ? 0
          : input.initialAlpha.clamp(0.0, 1.0);
      final held = input.held;
      if (held != null) layout.hold(held, ticks: input.holdTicks);
      _layout = layout;
    } catch (error, stack) {
      onError(generation, error, stack);
      return;
    }
    _wake();
  }

  void pin(int node, double x, double y) {
    final layout = _layout;
    if (layout == null) return;
    try {
      layout.pin(node, x, y);
    } catch (error, stack) {
      onError(_generation, error, stack);
      return;
    }
    _wake();
  }

  // Sbloccare o raffreddare non sposta niente: un layout fermo resta
  // fermo, uno in corsa se ne accorge al prossimo tick.
  void unpin(int node, int seq) {
    _unpins = seq;
    final layout = _layout;
    if (layout == null || node < 0 || node >= layout.nodeCount) return;
    layout.unpin(node);
  }

  void cool() => _layout?.cool();

  /// New forces on the running layout, alpha up to [alpha]: see
  /// [LayoutRunner.setParams].
  void setParams(
    ForceLayoutParams params, {
    required double alpha,
    required bool paced,
  }) {
    final layout = _layout;
    if (layout == null) return;
    layout
      ..updateParams(params)
      ..alpha = math.max(layout.alpha, alpha.clamp(0.0, 1.0));
    _paced = paced;
    _wake();
  }

  void reheat({required bool paced}) {
    _paced = paced;
    _layout?.reheat();
    _wake();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _layout = null;
  }

  /// Schedules a slice right away unless one is already coming (then the
  /// next regular frame carries the change).
  void _wake() {
    if (_layout == null || _timer != null) return;
    _postDue = true;
    _timer = Timer(Duration.zero, _slice);
  }

  void _slice() {
    _timer = null;
    final layout = _layout;
    if (layout == null) return;
    _sliceWatch
      ..reset()
      ..start();
    try {
      final paced = _paced;
      if (paced) {
        if (!layout.isSettled) {
          layout.tick();
          _ticks++;
        }
      } else {
        _ticks += _step(layout);
      }
      final settled = layout.isSettled;
      if (settled ||
          paced ||
          postEverySlice ||
          _postDue ||
          _sincePost.elapsed >= frameInterval) {
        _postDue = false;
        _sincePost
          ..reset()
          ..start();
        onFrame(
          _generation,
          layout.positions,
          layout.alpha,
          _ticks,
          settled,
          _unpins,
        );
      }
      if (!settled) {
        // Al passo del frame: la prossima fetta a un intervallo dall'inizio
        // di questa (mai prima di sliceGap).
        final left = frameInterval - _sliceWatch.elapsed;
        final gap = paced && left > sliceGap ? left : sliceGap;
        _timer = Timer(gap, _slice);
      }
    } catch (error, stack) {
      // Un motore che ha lanciato non è più affidabile: si ferma fino al
      // prossimo start().
      _layout = null;
      onError(_generation, error, stack);
    }
  }

  int _step(ForceLayout layout) {
    final budget = sliceBudget.inMicroseconds;
    final watch = Stopwatch()..start();
    var done = 0;
    while (!layout.isSettled) {
      layout.tick();
      done++;
      final spent = watch.elapsedMicroseconds;
      if (spent + spent ~/ done > budget) break;
    }
    return done;
  }
}
