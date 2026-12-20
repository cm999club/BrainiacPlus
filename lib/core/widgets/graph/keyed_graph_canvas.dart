import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../graph/force_layout.dart';
import '../../graph/graph_view_settings.dart';
import '../../graph/layout_runner.dart';
import 'graph_canvas.dart';
import 'graph_canvas_data.dart';
import 'graph_view_model.dart';

/// The default [GraphCarry]: every key of [newKeys] that was in [oldKeys]
/// keeps its position exactly, the others get NaN.
Float32List carryByKey(
  List<String> oldKeys,
  Float32List oldPositions,
  List<String> newKeys,
) {
  final out = Float32List(2 * newKeys.length)
    ..fillRange(0, 2 * newKeys.length, double.nan);
  if (oldPositions.length != 2 * oldKeys.length) return out;
  final at = {for (var i = 0; i < oldKeys.length; i++) oldKeys[i]: i};
  for (var i = 0; i < newKeys.length; i++) {
    final j = at[newKeys[i]];
    if (j == null) continue;
    out[2 * i] = oldPositions[2 * j];
    out[2 * i + 1] = oldPositions[2 * j + 1];
  }
  return out;
}

/// A [GraphCanvasController] that also steers a [KeyedGraphCanvas] by key:
/// the screen knows its nodes by key, never by canvas index.
class KeyedGraphController extends GraphCanvasController {
  GraphViewModel? _model;

  /// Puts the node of [key] in the middle of the view, zooming in to
  /// [minScale] (see [GraphCanvasController.centreOn]). False when the view
  /// does not show that key.
  bool centreOnKey(String key, {double? minScale}) {
    final node = _model?.indexOf(key);
    if (node == null) return false;
    centreOn(node, minScale: minScale);
    return true;
  }

  /// Where every node of the view is now, by key: what a screen keeps to
  /// lay the same view out again from there (a `KeyedGraphCanvas.seed`).
  /// Empty without a canvas.
  Map<String, Offset> positionsByKey() {
    final keys = _model?.keys;
    final p = positions;
    if (keys == null || p == null || p.length != 2 * keys.length) {
      return const {};
    }
    return {
      for (var i = 0; i < keys.length; i++)
        if (p[2 * i].isFinite && p[2 * i + 1].isFinite)
          keys[i]: Offset(p[2 * i], p[2 * i + 1]),
    };
  }
}

/// A [GraphCanvas] fed a [GraphViewModel]: nodes are known by key, so a new
/// model starts its layout from where its nodes already were.
///
/// It keeps the current layout (keys and positions) and a memory key →
/// position of every node it has laid out (up to [memoryCap]). When a model
/// with other keys or edges arrives, the start positions are:
/// 1. the [carry] given, or else [carryByKey], from the current layout;
/// 2. for what is still NaN, the [seed], then the memory.
///
/// The layout restarts warm ([warmLayoutAlpha]) when at least half the
/// keys have a place, so the map resettles instead of being laid out
/// again; the keys that start exactly where they were on the map are held
/// there for its first [warmHoldTicks] ticks, while the new ones spread
/// (spec F3 §4.4). A model with the same keys and edges never restarts the
/// layout: new labels or styles are swapped in, and an equal model changes
/// nothing. A restart under the user's hand keeps it on the same key: a
/// node dragged stays under the pointer, a lit neighbourhood stays lit
/// (see [GraphCanvas.reindex]).
class KeyedGraphCanvas extends StatefulWidget {
  const KeyedGraphCanvas({
    super.key,
    required this.model,
    this.carry,
    this.seed,
    this.selectedKey,
    this.hidden,
    this.highlighted,
    this.onNodeTap,
    this.onNodeOpen,
    this.nodeActions = const [],
    this.controller,
    this.layoutParams = const ForceLayoutParams(),
    this.viewInsets = EdgeInsets.zero,
    this.display = const GraphDisplay(),
    this.forceWarm = false,
  });

  /// Remembered positions at most; past it the memory starts over from the
  /// current layout (it serves recent views, not everything ever shown).
  static const int memoryCap = 20000;

  final GraphViewModel model;

  /// How a new model inherits the current layout (e.g. a folder that opens
  /// into its files); null = by key.
  final GraphCarry? carry;

  /// Positions by key that win over the memory (e.g. a view restored from
  /// the session); read whenever the layout (re)starts.
  final Map<String, Offset>? seed;

  final String? selectedKey;

  /// Per node of [model], non-zero = not painted: see [GraphCanvas.hidden].
  final Uint8List? hidden;

  /// Per node of [model], non-zero = matches the search: see
  /// [GraphCanvas.highlighted].
  final Uint8List? highlighted;

  /// Called with the node's index in [model]'s keys.
  final ValueChanged<int>? onNodeTap;

  /// See [GraphCanvas.onNodeOpen]; the node's index in [model]'s keys.
  final ValueChanged<int>? onNodeOpen;

  /// See [GraphCanvas.nodeActions]; on the node's index in [model]'s keys.
  final List<GraphNodeAction<int>> nodeActions;

  final GraphCanvasController? controller;
  final ForceLayoutParams layoutParams;
  final EdgeInsets viewInsets;

  /// See [GraphCanvas.display].
  final GraphDisplay display;

  /// Restarts warm ([warmLayoutAlpha], holding what stays) whenever at least
  /// one key has a place, not only when half of them do: the time-lapse's
  /// growth (F4 spec §6.2), where a first big commit brings in most of the
  /// keys and the map must still go on from where it was. Cold only when
  /// no key has a place.
  final bool forceWarm;

  @override
  State<KeyedGraphCanvas> createState() => _KeyedGraphCanvasState();
}

class _KeyedGraphCanvasState extends State<KeyedGraphCanvas> {
  /// The model the canvas shows (an equal newer one is not swapped in).
  late GraphViewModel _model;

  /// Where the current layout started; a new list on every restart, since
  /// its identity is what tells the canvas the layout is new.
  Float32List? _start;

  /// The alpha it started from: warm when at least half the keys had a
  /// place (see [warmStartAlpha]).
  double _startAlpha = 1;

  /// On a warm restart, the keys that start where they were on the map:
  /// held there while the new ones spread. Null = none.
  Uint8List? _held;

  /// On a restart, where each key of the model before is in [_model]
  /// (see [GraphCanvas.reindex]): the user's hand stays on its node.
  Int32List? _reindex;

  /// The canvas's latest positions for [_model], or null before the first
  /// frame of the current layout.
  Float32List? _positions;

  final Map<String, Offset> _memory = {};

  @override
  void initState() {
    super.initState();
    _model = widget.model;
    final seed = widget.seed;
    if (seed != null && seed.isNotEmpty) {
      _start = _fill(_nans(_model.nodeCount), _model.keys);
      _startAlpha = warmStartAlpha(_start);
    }
  }

  @override
  void didUpdateWidget(KeyedGraphCanvas old) {
    super.didUpdateWidget(old);
    final next = widget.model;
    if (identical(next, _model) || next.sameContent(_model)) return;
    if (next.sameGraph(_model)) {
      // Nuove etichette o nuovi stili: il layout che gira va ancora bene.
      _model = next;
      return;
    }
    _remember();
    final from = _positions ?? _start;
    final carried = from == null
        ? _nans(next.nodeCount)
        : (widget.carry ?? carryByKey)(_model.keys, from, next.keys);
    if (carried.length != 2 * next.nodeCount) {
      throw StateError(
        'carry returned ${carried.length} values for ${next.nodeCount} keys',
      );
    }
    _start = _fill(carried, next.keys);
    _startAlpha = widget.forceWarm && _anyPlaced(_start!)
        ? warmLayoutAlpha
        : warmStartAlpha(_start);
    _held = from == null || _startAlpha >= 1
        ? null
        : _stayed(_model.keys, from, next.keys, _start!);
    _reindex = Int32List.fromList([
      for (final key in _model.keys) next.indexOf(key) ?? -1,
    ]);
    // Fino al primo frame del layout nuovo le posizioni in mano sono del
    // grafo vecchio: non vanno attribuite ai nodi nuovi.
    _positions = null;
    _model = next;
  }

  static bool _anyPlaced(Float32List start) {
    for (var i = 0; i + 1 < start.length; i += 2) {
      if (start[i].isFinite && start[i + 1].isFinite) return true;
    }
    return false;
  }

  static Float32List _nans(int n) =>
      Float32List(2 * n)..fillRange(0, 2 * n, double.nan);

  /// Per key of [newKeys], 1 when it was among [oldKeys] and [start] puts
  /// it exactly where [old] had it; null when none is.
  static Uint8List? _stayed(
    List<String> oldKeys,
    Float32List old,
    List<String> newKeys,
    Float32List start,
  ) {
    if (old.length != 2 * oldKeys.length) return null;
    final at = {for (var i = 0; i < oldKeys.length; i++) oldKeys[i]: i};
    final held = Uint8List(newKeys.length);
    var any = false;
    for (var i = 0; i < newKeys.length; i++) {
      final j = at[newKeys[i]];
      if (j == null) continue;
      final x = start[2 * i], y = start[2 * i + 1];
      if (x.isFinite && y.isFinite && x == old[2 * j] && y == old[2 * j + 1]) {
        held[i] = 1;
        any = true;
      }
    }
    return any ? held : null;
  }

  /// Fills the NaN pairs of [start] from the seed, then from the memory.
  Float32List _fill(Float32List start, List<String> keys) {
    final seed = widget.seed;
    for (var i = 0; i < keys.length; i++) {
      if (start[2 * i].isFinite && start[2 * i + 1].isFinite) continue;
      final at = seed?[keys[i]] ?? _memory[keys[i]];
      if (at == null) continue;
      start[2 * i] = at.dx;
      start[2 * i + 1] = at.dy;
    }
    return start;
  }

  /// Writes the current positions into the memory, by key.
  void _remember() {
    final p = _positions;
    final keys = _model.keys;
    if (p == null || p.length != 2 * keys.length) return;
    if (_memory.length > KeyedGraphCanvas.memoryCap) _memory.clear();
    for (var i = 0; i < keys.length; i++) {
      final x = p[2 * i];
      final y = p[2 * i + 1];
      if (x.isFinite && y.isFinite) _memory[keys[i]] = Offset(x, y);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    if (controller is KeyedGraphController) controller._model = _model;
    final GraphCanvasData data = _model.canvasData;
    return GraphCanvas(
      data: data,
      initialPositions: _start,
      initialAlpha: _startAlpha,
      held: _held,
      reindex: _reindex,
      selectedNode: _model.indexOf(widget.selectedKey),
      hidden: widget.hidden,
      highlighted: widget.highlighted,
      onNodeTap: widget.onNodeTap,
      onNodeOpen: widget.onNodeOpen,
      nodeActions: widget.nodeActions,
      onPositions: (p) => _positions = p,
      controller: widget.controller,
      layoutParams: widget.layoutParams,
      viewInsets: widget.viewInsets,
      display: widget.display,
    );
  }
}
