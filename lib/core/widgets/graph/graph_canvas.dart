import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../features/dashboard/widgets/hud/hud_theme.dart';
import '../../graph/force_layout.dart';
import '../../graph/graph_view_settings.dart';
import '../../graph/layout_runner.dart';
import '../../graph/layout_runner_provider.dart';
import '../../graph/spatial_index.dart';
import '../../theme/app_icons.dart';
import 'graph_canvas_data.dart';
import 'graph_scene.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Reads and steers a [GraphCanvas] from outside: its view transform, a
/// refit, whether the layout has settled. The bench drives the view with
/// it; the canvas works without one.
class GraphCanvasController {
  _GraphCanvasState? _state;

  /// True once the current layout has come to rest.
  final ValueNotifier<bool> settled = ValueNotifier(false);

  GraphScene? get _scene => _state?._scene;

  double get scale => _scene?.scale ?? 1;

  /// Screen position of the world origin.
  Offset get offset {
    final s = _scene;
    return s == null ? Offset.zero : Offset(s.dx, s.dy);
  }

  /// Whether the view still follows the layout (no gesture since the last
  /// fit).
  bool get autoFit => _scene?.autoFit ?? true;

  /// Labels drawn by the last frame.
  int get lastLabelCount => _scene?.lastLabelCount ?? 0;

  /// µs the last computed fit took, and how many fits were computed (see
  /// [GraphScene.lastFitMicros]).
  int get lastFitMicros => _scene?.lastFitMicros ?? 0;
  int get fitComputations => _scene?.fitComputations ?? 0;

  /// Label text layouts the last frame charged to
  /// [GraphScene.labelLayoutBudget].
  int get lastLabelLayouts => _scene?.lastLabelLayouts ?? 0;

  /// The node whose neighbourhood the hover lit, or -1, and how many
  /// neighbourhoods were worked out (see [GraphScene.hoverMaskCount]).
  int get hoverFocus => _scene?.hoverFocus ?? -1;
  int get hoverMasks => _scene?.hoverMaskCount ?? 0;

  /// From which zoom labels are full: relative to the fit, then moved by
  /// «Soglia del testo» (see [GraphScene.fadeEnd]). Where a search centres
  /// a match, so its neighbours read too.
  double get labelFadeEnd => _scene?.fadeEnd ?? GraphScene.labelFadeEnd;

  /// Where every node is now, in the world (`[x0, y0, …]`), or null
  /// without a canvas. The canvas's own list: copy it to keep it.
  Float32List? get positions => _scene?.positions;

  /// Where [node] is on the canvas, in its local coordinates.
  Offset? screenOf(int node) {
    final s = _scene;
    if (s == null || node < 0 || node >= s.data.nodeCount) return null;
    return s.toScreen(node);
  }

  /// Fits the whole graph and follows the layout again, like «Centra».
  void fit() => _state?._fitNow();

  /// Sets the view transform (screen = world × [scale] + [offset]).
  void jumpTo({required double scale, required Offset offset}) =>
      _state?._jumpTo(scale, offset);

  /// Zooms by [factor] around the middle of the view.
  void zoomBy(double factor) => _state?._zoomBy(factor);

  /// Puts [node] in the middle of the view, zooming in to [minScale] if the
  /// view is further out; never zooms out.
  void centreOn(int node, {double? minScale}) =>
      _state?._centreOn(node, minScale);

  void dispose() => settled.dispose();
}

/// Something a screen lets the user do on a node of its graph («Apri»,
/// «Vicinato»), declared once and offered everywhere: the info bar's
/// buttons, the menu of a right click, a long press or Shift+F10, Enter and
/// a double click for the [primary] one, and a custom action of the node
/// for screen readers.
///
/// [N] is how the declaring side knows a node: the canvas works on indices
/// (`GraphNodeAction<int>`), a screen on its own nodes; [on] carries an
/// action from one to the other.
@immutable
class GraphNodeAction<N> {
  const GraphNodeAction({
    required this.id,
    required this.label,
    required this.icon,
    required this.appliesTo,
    required this.run,
    this.primary = false,
  });

  /// Stable: it names the action to screen readers across rebuilds.
  final String id;

  /// What the user reads: «Vicinato».
  final String label;
  final IconData icon;
  final bool Function(N node) appliesTo;
  final void Function(N node) run;

  /// The action of Enter and of a double click («Apri»); it comes first
  /// wherever actions are listed.
  final bool primary;

  /// The same action on nodes known as [M], each mapped to its [N] by
  /// [nodeOf] when the action is asked about or run.
  GraphNodeAction<M> on<M>(N Function(M node) nodeOf) => GraphNodeAction<M>(
    id: id,
    label: label,
    icon: icon,
    primary: primary,
    appliesTo: (node) => appliesTo(nodeOf(node)),
    run: (node) => run(nodeOf(node)),
  );

  /// The actions of [all] that apply to [node], the primary ones first,
  /// otherwise in their order.
  static List<GraphNodeAction<N>> applicable<N>(
    List<GraphNodeAction<N>> all,
    N node,
  ) => [
    for (final a in all)
      if (a.primary && a.appliesTo(node)) a,
    for (final a in all)
      if (!a.primary && a.appliesTo(node)) a,
  ];

  /// Whether two lists name the same actions in the same order (what the
  /// semantics tree shows does not change).
  static bool sameNames<N>(
    List<GraphNodeAction<N>> a,
    List<GraphNodeAction<N>> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].label != b[i].label ||
          a[i].primary != b[i].primary) {
        return false;
      }
    }
    return true;
  }
}

/// The menu of [actions] on a node, HUD style, at [position] (global); the
/// action chosen, or null.
Future<GraphNodeAction<N>?> showGraphNodeMenu<N>(
  BuildContext context, {
  required Offset position,
  required List<GraphNodeAction<N>> actions,
}) async {
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final id = await showMenu<String>(
    context: context,
    position: RelativeRect.fromRect(
      position & const Size(1, 1),
      Offset.zero & overlay.size,
    ),
    color: HudTheme.panel,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
      side: BorderSide(color: HudTheme.accent.withValues(alpha: 0.3)),
    ),
    constraints: const BoxConstraints(minWidth: 160),
    items: [
      for (final a in actions)
        PopupMenuItem<String>(
          value: a.id,
          height: 38,
          child: Row(
            children: [
              Icon(
                a.icon,
                size: 15,
                color: a.primary ? HudTheme.accent : Colors.white,
              ),
              const SizedBox(width: 10),
              Text(
                a.label,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: a.primary ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
    ],
  );
  if (id == null) return null;
  for (final a in actions) {
    if (a.id == id) return a;
  }
  return null;
}

/// The graph view of BrainiacPlus: a force-laid-out graph that pans and
/// zooms (wheel at the cursor, drag, pinch), lets nodes be dragged with
/// live physics, and labels nodes as you zoom in. A mouse resting on a
/// node for [hoverDwell] lights its neighbourhood: the rest dims over
/// [hoverFade] (at once with reduced motion or during a search), never
/// while a node is dragged or the view panned.
///
/// [data] is columnar (see [GraphCanvasData]); node `i` is the layout's
/// node `i`. The canvas asks [layoutRunnerFactoryProvider] for its own
/// runner, starts it with [data] (from [initialPositions] when given, NaN
/// for unknown nodes) and disposes it with itself. A new graph that
/// crosses the isolate threshold ([layoutRunnerKindFor], with hysteresis)
/// gets a runner of the other kind, and the old one is closed. Layout frames and
/// gestures only repaint (through the [GraphScene] the painter listens
/// to): nothing is rebuilt per frame.
///
/// Trasformazione propria invece di InteractiveViewer: le etichette hanno
/// dimensione costante sullo schermo e il culling lavora in coordinate
/// schermo, mentre InteractiveViewer scalerebbe tutto il canvas (testo
/// compreso) e il trascinamento di un nodo dovrebbe combattere col suo pan.
class GraphCanvas extends ConsumerStatefulWidget {
  const GraphCanvas({
    super.key,
    required this.data,
    this.initialPositions,
    this.initialAlpha,
    this.held,
    this.reindex,
    this.selectedNode,
    this.hidden,
    this.highlighted,
    this.onNodeTap,
    this.onNodeOpen,
    this.nodeActions = const [],
    this.onPositions,
    this.controller,
    this.layoutParams = const ForceLayoutParams(),
    this.viewInsets = EdgeInsets.zero,
    this.display = const GraphDisplay(),
  });

  final GraphCanvasData data;

  /// Where to start the layout (`[x0, y0, …]`, NaN = unknown). Null = the
  /// deterministic seed.
  ///
  /// Read when the layout (re)starts: a new [data] restarts it when its
  /// topology differs or this list is a different object; same topology and
  /// same list only swaps labels and styles, the layout keeps running.
  final Float32List? initialPositions;

  /// The heat the layout (re)starts from, read with [initialPositions].
  /// Null = [warmStartAlpha] of them: warm ([warmLayoutAlpha]) when at
  /// least half the nodes are carried, else 1.
  ///
  /// A warm restart keeps the map on screen: with reduced motion the nodes
  /// stay where they are and jump once to the settled layout; only a cold
  /// start hides them («Calcolo le posizioni…») until it settles.
  final double? initialAlpha;

  /// Per node, non-zero = stays where [initialPositions] puts it for the
  /// first [warmHoldTicks] ticks of the layout, then moves freely (see
  /// `LayoutInput.held`): what a warm restart carried, while the new nodes
  /// spread. Read with [initialPositions], when the layout (re)starts; null
  /// or of another length than the nodes = nothing held.
  final Uint8List? held;

  /// Per node of the graph shown until now, its index in [data], or -1
  /// when [data] no longer has it. Read when the layout (re)starts, so
  /// the user's hand goes on across it (a project read again while the
  /// user drags): a node pressed or dragged stays in the hand, pinned
  /// under the pointer, and a lit neighbourhood stays lit, both on the
  /// same node. Null, or of another length than the old graph's nodes: a
  /// gesture on a node ends and the neighbourhood goes out. A pan goes on
  /// either way.
  final Int32List? reindex;

  /// Highlighted node (ring, label, its edges in front), if any.
  final int? selectedNode;

  /// Per node, non-zero = not painted, nor its edges; the layout still
  /// runs on every node, so filtering never reshuffles the map.
  final Uint8List? hidden;

  /// Per node, non-zero = matches the search: the rest is dimmed (see
  /// [GraphScene.highlighted]) and screen readers hear which is which.
  /// Null = no search. Never mutate a mask once passed: a new search is a
  /// new list, and one with other content repaints and re-announces.
  /// Searching never touches the layout.
  final Uint8List? highlighted;

  /// A tap or a click on a node, and a screen reader's tap on it: the
  /// screen selects it.
  final ValueChanged<int>? onNodeTap;

  /// Opens a node: a double click, or Enter on the [selectedNode]. When a
  /// primary action of [nodeActions] applies to the node, it runs instead.
  final ValueChanged<int>? onNodeOpen;

  /// What the user can do on a node (see [GraphNodeAction]): a right
  /// click, a long press of a finger held still, or Shift+F10 and the Menu
  /// key on the [selectedNode] open a menu of the ones that apply; Enter
  /// and a double click run the primary one; screen readers get them as
  /// custom actions of each node. Compared by id and label: a new list with
  /// the same names keeps the semantics tree, and runs the newest closures.
  final List<GraphNodeAction<int>> nodeActions;

  /// Called with the current positions after every layout frame and every
  /// drag step (the list is the canvas's own: read it, keep a reference,
  /// don't write it).
  final ValueChanged<Float32List>? onPositions;

  final GraphCanvasController? controller;

  /// The forces of the layout. A change reaches the running layout (see
  /// `LayoutRunner.setParams`): the map resettles from where it is, and is
  /// never laid out again for it.
  final ForceLayoutParams layoutParams;

  /// Bands of the canvas covered by what the screen lays over it (chips,
  /// a panel, an info bar). The fit centres the graph in the rest, no label
  /// goes under them, keyboard zoom and [GraphCanvasController.centreOn]
  /// aim at the middle of the rest, and «Centra» sits above the bottom one.
  final EdgeInsets viewInsets;

  /// The panel's «Display» (arrowheads, text fade threshold, node size,
  /// edge thickness): a change repaints and never restarts the layout.
  final GraphDisplay display;

  /// How long the mouse rests on the same node before its neighbourhood
  /// lights: crossing nodes on the way elsewhere lights nothing.
  static const Duration hoverDwell = Duration(milliseconds: 120);

  /// How long the rest of the map takes to dim, or to come back.
  static const Duration hoverFade = Duration(milliseconds: 150);

  @override
  ConsumerState<GraphCanvas> createState() => _GraphCanvasState();
}

/// `pending`: a press on a node that has not moved past the drag slop yet;
/// released there, it is a click.
enum _Gesture { none, view, pending, node }

class _GraphCanvasState extends ConsumerState<GraphCanvas>
    with SingleTickerProviderStateMixin {
  /// Extra screen distance around a node that still counts as a hit.
  static const double _hitSlop = 6;

  /// A finger hits a node within at least this screen radius (a 32 px
  /// target), however small the node is drawn.
  static const double _touchHitRadius = 16;

  /// How far a mouse press on a node moves before it drags the node: below
  /// this it is a click that wobbled. A finger uses [kTouchSlop].
  static const double _mouseDragSlop = 6;

  /// While the layout streams, semantics follow the nodes every this many
  /// frames (~0.5 s at 60 fps), plus the first and the settled frame.
  static const int _semanticsEvery = 30;

  /// One press of + or −, or a screen reader's increase or decrease.
  static const double _keyZoom = 1.25;

  /// An arrow pans the view this far; with Shift, [_keyPanFar].
  static const double _keyPan = 64;
  static const double _keyPanFar = 256;

  late final GraphScene _scene;
  late LayoutRunner _runner;

  /// The thread [_runner] runs on, as [layoutRunnerKindFor] chose it.
  late LayoutRunnerKind _runnerKind;
  StreamSubscription<LayoutFrame>? _frames;
  // Il runner ha chiuso lo stream da sé (l'isolate è morto): il prossimo
  // grafo ne prende uno nuovo invece di chiamare start() su un runner
  // chiuso.
  bool _runnerGone = false;
  final _paintKey = GlobalKey();
  final _index = SpatialIndex();
  Int32List _candidates = Int32List(0);
  bool _indexDirty = true;
  bool _everSettled = false;
  bool _reduceMotion = false;
  // Riavvio tiepido con reduced motion: la mappa resta ferma dov'è e salta
  // una volta sola, al frame assestato.
  bool _holdFrames = false;
  int _version = 0;
  int _framesSinceSemantics = _semanticsEvery;

  final _offFit = ValueNotifier<bool>(false);
  final _cursor = ValueNotifier<MouseCursor>(SystemMouseCursors.basic);
  final _focusNode = FocusNode(debugLabel: 'GraphCanvas');
  final _focused = ValueNotifier<bool>(false);

  /// The zoom as a rounded percentage, the canvas's semantic value: only
  /// the semantics wrapper rebuilds when it changes.
  final _zoomPercent = ValueNotifier<int>(100);

  /// The node a click of the press in course acts on: the one under it,
  /// or, for the second press of a double click, the first one's.
  int? _pressed;

  /// The node under the press in course: the one a drag takes.
  int? _pressHit;

  /// The press in course is the second of a double click: see
  /// [_isSecondClick].
  bool _secondClick = false;
  Offset _pressAt = Offset.zero;
  double _dragSlop = kTouchSlop;
  _Gesture _gesture = _Gesture.none;
  int _dragNode = -1;
  Offset _grab = Offset.zero;

  /// Where the pointer holds [_dragNode], in canvas coordinates: a restart
  /// pins it there again.
  Offset _dragAt = Offset.zero;
  double _lastScale = 1;
  int _lastPointers = 0;

  // La pressione in corso è del tasto destro: un clic apre il menu, un
  // trascinamento sposta la vista, mai il nodo.
  bool _secondaryPress = false;

  // Un dito fermo su un nodo per kLongPressTimeout: al rilascio si apre il
  // menu invece del tocco. Se poi si muove, è un trascinamento (F3-21).
  Timer? _longPress;
  bool _longPressReady = false;

  // Il doppio clic: l'ultimo nodo cliccato e dove lo si è premuto, finché
  // dura la finestra.
  Timer? _doubleClick;
  int _lastClick = -1;
  Offset _lastClickAt = Offset.zero;

  // La sosta del mouse su un nodo, e la sfumatura del resto della mappa.
  Timer? _dwell;
  late final AnimationController _hoverFade;

  @override
  void initState() {
    super.initState();
    final data = widget.data;
    _scene = GraphScene(data: data, positions: _seed(data))
      ..selected = _selectedIn(data)
      ..hidden = widget.hidden
      ..highlighted = widget.highlighted
      ..viewInsets = widget.viewInsets
      ..display = widget.display
      ..onNodeTap = widget.onNodeTap == null ? null : _tapFromSemantics
      ..semanticActionsOf = widget.nodeActions.isEmpty
          ? null
          : _semanticActions;
    _attachRunner(data.nodeCount);
    _runner.start(_input(data));
    widget.controller?._state = this;
    _hoverFade =
        AnimationController(vsync: this, duration: GraphCanvas.hoverFade)
          ..addListener(_onHoverFade)
          ..addStatusListener(_onHoverFadeStatus);
  }

  void _attachRunner(int nodeCount) {
    _runner = ref.read(layoutRunnerFactoryProvider)(nodeCount);
    // La factory sceglie con la soglia semplice (createLayoutRunner): un
    // runner nuovo è di quel tipo.
    _runnerKind = layoutRunnerKindFor(null, nodeCount);
    _runnerGone = false;
    _frames = _runner.frames.listen(
      _onFrame,
      onError: _onLayoutError,
      // Il canvas toglie l'ascolto prima di chiudere il suo runner: una
      // fine che arriva qui è il runner che si è chiuso da solo.
      onDone: () => _runnerGone = true,
    );
  }

  int _selectedIn(GraphCanvasData data) {
    final s = widget.selectedNode ?? -1;
    return s >= 0 && s < data.nodeCount ? s : -1;
  }

  Float32List? get _initial {
    final p = widget.initialPositions;
    return p != null && p.length == 2 * widget.data.nodeCount ? p : null;
  }

  /// The positions the layout starts from: exactly what the runner's
  /// engine computes first, so the graph is on screen before any frame.
  Float32List _seed(GraphCanvasData data) => ForceLayout(
    data.nodeCount,
    data.edgeSources,
    data.edgeTargets,
    params: widget.layoutParams,
    initialPositions: _initial,
  ).positions;

  /// The alpha the layout starts from (see [GraphCanvas.initialAlpha]).
  double get _startAlpha =>
      (widget.initialAlpha ?? warmStartAlpha(_initial)).clamp(0.0, 1.0);

  Uint8List? get _held {
    final h = widget.held;
    return h != null && h.length == widget.data.nodeCount ? h : null;
  }

  LayoutInput _input(GraphCanvasData data) {
    final held = _held;
    return LayoutInput(
      nodeCount: data.nodeCount,
      edgeSources: data.edgeSources,
      edgeTargets: data.edgeTargets,
      params: widget.layoutParams,
      initialPositions: _initial,
      initialAlpha: _startAlpha,
      held: held,
      holdTicks: held == null ? 0 : warmHoldTicks,
    );
  }

  @override
  void didUpdateWidget(GraphCanvas old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      if (old.controller?._state == this) old.controller!._state = null;
      widget.controller?._state = this;
    }
    final data = widget.data;
    var restarted = false;
    if (!identical(old.data, data)) {
      if (data.sameTopology(_scene.data) &&
          identical(old.initialPositions, widget.initialPositions)) {
        _scene.data = data;
      } else {
        _restart(data);
        restarted = true;
      }
      _version++;
    }
    // Forze nuove sul layout che gira (un riavvio le ha già prese).
    if (!restarted && old.layoutParams != widget.layoutParams) {
      _steer(widget.layoutParams);
    }
    final selected = _selectedIn(data);
    if (selected != _scene.selected) {
      _scene.selected = selected;
      _version++;
    }
    if (!listEquals(old.hidden, widget.hidden)) {
      _scene.hidden = widget.hidden;
      _dropHiddenHover();
      _version++;
    }
    if (!listEquals(old.highlighted, widget.highlighted)) {
      _scene.highlighted = widget.highlighted;
      _version++;
    }
    if (old.viewInsets != widget.viewInsets) {
      _scene
        ..viewInsets = widget.viewInsets
        ..repaint();
      _version++;
    }
    // Solo pittura: dischi, etichette e archi cambiano, le posizioni no.
    if (old.display != widget.display) {
      _scene
        ..display = widget.display
        ..repaint();
      _version++;
    }
    if ((old.onNodeTap == null) != (widget.onNodeTap == null)) {
      _scene.onNodeTap = widget.onNodeTap == null ? null : _tapFromSemantics;
      _version++;
    }
    if (!GraphNodeAction.sameNames(old.nodeActions, widget.nodeActions)) {
      _scene.semanticActionsOf = widget.nodeActions.isEmpty
          ? null
          : _semanticActions;
      _version++;
    }
  }

  void _restart(GraphCanvasData data) {
    // Gli indici del grafo vecchio, portati nel nuovo (-1: non c'è più).
    final given = widget.reindex;
    final reindex = given != null && given.length == _scene.data.nodeCount
        ? given
        : null;
    int carry(int? node) {
      if (reindex == null || node == null || node < 0) return -1;
      if (node >= reindex.length) return -1;
      final next = reindex[node];
      return next < data.nodeCount ? next : -1;
    }

    // La mano resta sul nodo che tiene, se c'è ancora: la rilettura di un
    // progetto mentre l'utente trascina non gliela toglie. Un pan non
    // dipende dai nodi e va avanti comunque.
    final onNode = _gesture == _Gesture.pending || _gesture == _Gesture.node;
    if (onNode && carry(_dragNode) < 0) {
      _endGesture();
    } else {
      _dragNode = carry(_dragNode);
      final pressed = carry(_pressed);
      final pressHit = carry(_pressHit);
      _pressed = pressed < 0 ? null : pressed;
      _pressHit = pressHit < 0 ? null : pressHit;
    }
    // Il nodo del primo clic, se c'è ancora, aspetta il secondo.
    final lastClick = carry(_lastClick);
    if (lastClick < 0) {
      _endDoubleClick();
    } else {
      _lastClick = lastClick;
    }
    final hovered = carry(_scene.hovered);
    final focus = carry(_scene.hoverFocus);
    final dwelling = _dwell != null;
    _dwell?.cancel();
    _dwell = null;
    _scene
      ..setGraph(data, _seed(data))
      ..hovered = hovered;
    if (focus >= 0) {
      // Il vicinato acceso resta, attorno allo stesso nodo e con i suoi
      // archi di adesso (setGraph l'aveva spento).
      _scene
        ..setHoverFocus(focus)
        ..hoverDim = _hoverFade.value;
    } else {
      _hoverFade.value = 0;
    }
    // Una sosta in corso riparte sullo stesso nodo.
    if (dwelling && hovered >= 0) _hoverChanged(hovered);
    if (_gesture != _Gesture.node) {
      _cursor.value = hovered >= 0
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic;
    }
    _indexDirty = true;
    // Con reduced motion un avvio a freddo si mostra solo fermo; uno
    // tiepido lascia la mappa dov'è (i nodi portati restano al loro posto,
    // i nuovi accanto ai vicini) e la fa saltare una volta, all'assestamento.
    final warm = _startAlpha < 1;
    if (!warm) _everSettled = false;
    _holdFrames = warm && _reduceMotion && _everSettled;
    _framesSinceSemantics = _semanticsEvery;
    widget.controller?.settled.value = false;
    // Un runner morto, o un grafo che ha passato la soglia dell'isolate
    // (con l'isteresi 500/400): se ne prende uno nuovo e si chiude il
    // vecchio, senza più ascoltarlo.
    if (_runnerGone ||
        layoutRunnerKindFor(_runnerKind, data.nodeCount) != _runnerKind) {
      unawaited(_frames?.cancel());
      unawaited(_runner.dispose());
      _attachRunner(data.nodeCount);
    }
    _runner.start(_input(data));
    if (_gesture == _Gesture.node) {
      // Come a inizio trascinamento: il layout nuovo si scalda e segue la
      // mano, che tiene il nodo dov'era (la vista non segue più il fit).
      _holdFrames = false;
      _runner.reheat(paced: !_reduceMotion);
      _pinAt(_dragAt);
    }
  }

  /// New forces on the running layout: it warms up to
  /// [warmLayoutAlpha] and resettles under them from where the nodes are,
  /// one tick per frame; with reduced motion the map stays put and jumps
  /// once to where they lead.
  void _steer(ForceLayoutParams params) {
    _holdFrames = _reduceMotion && _everSettled;
    widget.controller?.settled.value = false;
    _runner.setParams(params, paced: !_reduceMotion);
  }

  void _onFrame(LayoutFrame frame) {
    if (frame.positions.length != 2 * _scene.data.nodeCount) return;
    if (_holdFrames) {
      if (!frame.settled) return;
      _holdFrames = false;
    }
    _scene.positions = frame.positions;
    _indexDirty = true;
    widget.onPositions?.call(frame.positions);
    if (frame.settled) {
      widget.controller?.settled.value = true;
      if (!_everSettled) {
        _everSettled = true;
        // Con reduced motion i nodi compaiono solo adesso, già fermi.
        if (_reduceMotion) setState(() {});
      }
    }
    _scene.repaint();
    // Lo screen reader segue i nodi mentre si muovono, ma non a ogni frame:
    // ricostruire la semantica rifà fit, proiezione e scelta dei nodi su
    // tutto il grafo e manda l'albero al motore, e su Linux la semantica
    // è sempre accesa, screen reader o no.
    _framesSinceSemantics++;
    if (frame.settled || _framesSinceSemantics >= _semanticsEvery) {
      _markSemantics();
    }
  }

  void _onLayoutError(Object error, StackTrace stack) {
    // Il layout si ferma dov'era: la mappa resta usabile, ma l'errore si
    // vede in console invece di sparire. Se il runner è morto, il prossimo
    // grafo ne avrà uno nuovo.
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'graph canvas',
        context: ErrorDescription('while laying out the graph'),
      ),
    );
  }

  void _tapFromSemantics(int node) => widget.onNodeTap?.call(node);

  /// A screen reader's custom actions on [node]: those that apply, the
  /// primary first.
  Map<CustomSemanticsAction, VoidCallback> _semanticActions(int node) => {
    for (final a in GraphNodeAction.applicable(widget.nodeActions, node))
      GraphScene.semanticsAction(a.id, a.label): () => _runAction(a.id, node),
  };

  /// Runs the current widget's action [id] on [node], if it still applies:
  /// a menu or the semantics tree may outlive the list they were built from.
  void _runAction(String id, int node) {
    if (node < 0 || node >= _scene.data.nodeCount) return;
    for (final a in widget.nodeActions) {
      if (a.id != id) continue;
      if (a.appliesTo(node)) a.run(node);
      return;
    }
  }

  GraphNodeAction<int>? _primaryFor(int node) {
    for (final a in widget.nodeActions) {
      if (a.primary && a.appliesTo(node)) return a;
    }
    return null;
  }

  /// Whether opening [node] does anything: a primary action or
  /// [GraphCanvas.onNodeOpen].
  bool _canOpen(int node) =>
      _primaryFor(node) != null || widget.onNodeOpen != null;

  /// Opens [node]: its primary action, else [GraphCanvas.onNodeOpen].
  void _open(int node) {
    final primary = _primaryFor(node);
    if (primary != null) {
      primary.run(node);
    } else {
      widget.onNodeOpen?.call(node);
    }
  }

  /// A click or a tap on [node], pressed at [_pressAt]: it is selected; the
  /// second on the same node within [kDoubleTapTimeout] opens it as well.
  void _click(int node) {
    widget.onNodeTap?.call(node);
    if (_doubleClick != null && _lastClick == node) {
      _endDoubleClick();
      _open(node);
      return;
    }
    _endDoubleClick();
    _lastClick = node;
    _lastClickAt = _pressAt;
    _doubleClick = Timer(kDoubleTapTimeout, _endDoubleClick);
  }

  void _endDoubleClick() {
    _doubleClick?.cancel();
    _doubleClick = null;
    _lastClick = -1;
  }

  /// Whether [event] is the second press of a double click: within
  /// [kDoubleTapTimeout] of a click on a node still shown, with the primary
  /// button, where that click was pressed (a mouse within the slop of a
  /// click that wobbled, a finger within [kTouchSlop]). It acts on the
  /// first click's node, whatever is under it now: the first click selects,
  /// and a selection can move the map under a still pointer (the fit redone
  /// around the info bar that just came up, an inset of the canvas).
  bool _isSecondClick(PointerDownEvent event) {
    final node = _lastClick;
    if (_doubleClick == null || node < 0 || node >= _scene.data.nodeCount) {
      return false;
    }
    if (event.buttons & kSecondaryButton != 0) return false;
    final hidden = _scene.hidden;
    if (hidden != null && node < hidden.length && hidden[node] != 0) {
      return false;
    }
    final slop = event.kind == PointerDeviceKind.mouse
        ? _mouseDragSlop
        : kTouchSlop;
    return (event.localPosition - _lastClickAt).distance <= slop;
  }

  /// The selected node if the user can act on it (painted and shown), or
  /// -1.
  int get _actionableSelection {
    final s = _scene.selected;
    final hidden = _scene.hidden;
    if (s < 0 || s >= _scene.data.nodeCount || !_scene.nodesVisible) return -1;
    if (hidden != null && s < hidden.length && hidden[s] != 0) return -1;
    return s;
  }

  /// Opens the menu of the actions that apply to [node] at [global], or
  /// over the node; nothing when none applies.
  Future<void> _openMenu(int node, {Offset? global}) async {
    final actions = GraphNodeAction.applicable(widget.nodeActions, node);
    final box = _paintKey.currentContext?.findRenderObject();
    if (actions.isEmpty || box is! RenderBox || !box.attached) return;
    final at = global ?? box.localToGlobal(_scene.toScreen(node));
    final data = _scene.data;
    final chosen = await showGraphNodeMenu(
      context,
      position: at,
      actions: actions,
    );
    if (chosen == null || !mounted) return;
    // Il grafo è cambiato mentre il menu era aperto: quell'indice non è più
    // quel nodo.
    if (!identical(data, _scene.data) && !data.sameTopology(_scene.data)) {
      return;
    }
    _runAction(chosen.id, node);
  }

  void _endLongPress() {
    _longPress?.cancel();
    _longPress = null;
    _longPressReady = false;
  }

  /// Screen readers (and tests) read labels and rects from the painter's
  /// semantics; they follow the view only when told.
  void _markSemantics() {
    _framesSinceSemantics = 0;
    _paintKey.currentContext?.findRenderObject()?.markNeedsSemanticsUpdate();
    _syncZoom();
  }

  void _syncZoom() => _zoomPercent.value = _percent(_scene.scale);

  static int _percent(double scale) => (scale * 100).round();

  /// A filter hid the node under a resting mouse: it is no longer hovered.
  void _dropHiddenHover() {
    final h = _scene.hovered;
    final hidden = _scene.hidden;
    if (h < 0 || hidden == null || h >= hidden.length || hidden[h] == 0) {
      return;
    }
    _scene.hovered = -1;
    _cursor.value = SystemMouseCursors.basic;
    _hoverChanged(-1);
  }

  /// The mouse moved onto [node], or off any (-1). Still on it for
  /// [GraphCanvas.hoverDwell], its neighbourhood lights; off every node,
  /// the map comes back. On another node the lit neighbourhood stays until
  /// that one's dwell is over.
  void _hoverChanged(int node) {
    _dwell?.cancel();
    _dwell = null;
    if (node < 0) {
      _dimOut();
      return;
    }
    final status = _hoverFade.status;
    if (node == _scene.hoverFocus &&
        (status == AnimationStatus.forward ||
            status == AnimationStatus.completed)) {
      return;
    }
    _dwell = Timer(GraphCanvas.hoverDwell, () {
      _dwell = null;
      if (!mounted || _scene.hovered != node || _gesture != _Gesture.none) {
        return;
      }
      _light(node);
    });
  }

  /// Lights [node]'s neighbourhood: a fade, or at once with reduced motion
  /// or during a search (two masks do not blend).
  void _light(int node) {
    _scene.setHoverFocus(node);
    if (_reduceMotion || widget.highlighted != null) {
      _hoverFade.value = 1;
    } else {
      unawaited(_hoverFade.forward());
    }
    _scene.repaint();
  }

  /// Brings the map back from a lit neighbourhood (and drops a pending
  /// dwell).
  void _dimOut() {
    _dwell?.cancel();
    _dwell = null;
    if (_scene.hoverFocus < 0) return;
    if (_reduceMotion || widget.highlighted != null) {
      _hoverFade.value = 0;
    } else {
      unawaited(_hoverFade.reverse());
    }
  }

  void _onHoverFade() {
    _scene
      ..hoverDim = _hoverFade.value
      ..repaint();
  }

  void _onHoverFadeStatus(AnimationStatus status) {
    if (status != AnimationStatus.dismissed || _scene.hoverFocus < 0) return;
    _scene
      ..setHoverFocus(-1)
      ..repaint();
  }

  /// The node under [local] (canvas coordinates), if any, as the user sees
  /// it: the disc painted on top under the point; else the label drawn
  /// there; else the node whose rim is nearest, within a small slop (for a
  /// [coarse] pointer, a finger, at least [_touchHitRadius]).
  int? _hit(Offset local, {bool coarse = false}) {
    final s = _scene;
    final data = s.data;
    final n = data.nodeCount;
    if (!s.nodesVisible || n == 0) return null;
    if (_indexDirty) {
      _index.rebuild(s.positions);
      _indexDirty = false;
    }
    if (_candidates.length < n) _candidates = Int32List(n);
    final minRadius = coarse ? _touchHitRadius : 0.0;
    final reach = math.max(
      s.screenRadius(data.maxRadius) + _hitSlop,
      minRadius,
    );
    final world = s.toWorld(local);
    final w = reach / s.scale;
    final count = _index.visible(
      world.dx - w,
      world.dy - w,
      world.dx + w,
      world.dy + w,
      _candidates,
    );
    final hidden = s.hidden;
    final hid = hidden != null && hidden.length >= n ? hidden : null;
    final p = s.positions;
    var inside = -1;
    var near = -1;
    var nearGap = double.infinity;
    for (var k = 0; k < count; k++) {
      final i = _candidates[k];
      if (hid != null && hid[i] != 0) continue;
      final dx = (p[2 * i] - world.dx) * s.scale;
      final dy = (p[2 * i + 1] - world.dy) * s.scale;
      final d = math.sqrt(dx * dx + dy * dy);
      final r = s.screenRadius(data.radiusOf(i));
      if (d <= r) {
        if (inside < 0 || _paintedAbove(data, i, inside)) inside = i;
      } else if (d <= math.max(r + _hitSlop, minRadius)) {
        final gap = d - r;
        if (gap < nearGap || (gap == nearGap && i < near)) {
          near = i;
          nearGap = gap;
        }
      }
    }
    if (inside >= 0) return inside;
    final label = s.labelAt(local);
    if (label >= 0 && (hid == null || hid[label] == 0)) return label;
    return near >= 0 ? near : null;
  }

  /// Whether [a] is painted over [b]: nodes go out bucket by bucket (bigger
  /// size classes later within a colour), in index order inside a bucket.
  static bool _paintedAbove(GraphCanvasData data, int a, int b) {
    final ba = data.bucketOf(a);
    final bb = data.bucketOf(b);
    return ba != bb ? ba > bb : a > b;
  }

  /// The user took the view: it stops following the layout.
  void _userMoved() {
    if (!_scene.autoFit) return;
    _scene.autoFit = false;
    _offFit.value = true;
  }

  void _fitNow() {
    _scene.autoFit = true;
    _offFit.value = false;
    // Subito, non al prossimo paint: il valore semantico dice lo zoom nuovo.
    if (!_viewSize.isEmpty) _scene.fitTo(_viewSize);
    _scene.repaint();
    _markSemantics();
  }

  void _jumpTo(double scale, Offset offset) {
    _userMoved();
    _scene
      ..scale = scale.clamp(GraphScene.minScale, GraphScene.maxScale)
      ..dx = offset.dx
      ..dy = offset.dy
      ..repaint();
    _syncZoom();
  }

  /// The canvas's size on screen (zero before its first layout).
  Size get _viewSize {
    final box = _paintKey.currentContext?.findRenderObject();
    return box is RenderBox && box.hasSize ? box.size : Size.zero;
  }

  /// The middle of the view less its insets, where keyboard zoom and
  /// [_centreOn] aim.
  Offset get _viewCentre =>
      widget.viewInsets.deflateRect(Offset.zero & _viewSize).center;

  void _zoomBy(double factor) {
    if (_viewSize.isEmpty) return;
    _userMoved();
    _scene
      ..zoomAt(_viewCentre, factor)
      ..repaint();
    _markSemantics();
  }

  void _panBy(Offset delta) {
    _userMoved();
    _scene
      ..dx += delta.dx
      ..dy += delta.dy
      ..repaint();
    _markSemantics();
  }

  void _centreOn(int node, double? minScale) {
    final p = _scene.positions;
    if (node < 0 || 2 * node + 1 >= p.length || _viewSize.isEmpty) return;
    final x = p[2 * node];
    final y = p[2 * node + 1];
    if (!x.isFinite || !y.isFinite) return;
    _userMoved();
    final s = math
        .max(_scene.scale, minScale ?? 0)
        .clamp(GraphScene.minScale, GraphScene.maxScale);
    final c = _viewCentre;
    _scene
      ..scale = s
      ..dx = c.dx - x * s
      ..dy = c.dy - y * s
      ..repaint();
    _markSemantics();
  }

  /// Keyboard on the focused canvas: + and − (by the character typed, so
  /// any layout and Shift work, or the keypad) zoom around the middle, 0
  /// fits like «Centra», the arrows pan; Enter opens the selected node,
  /// Shift+F10 and the Menu key open its menu. With Ctrl, Alt or Meta the
  /// key is the app's shortcut; Esc is the screen's.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      final selected = _actionableSelection;
      if (selected < 0 || !_canOpen(selected)) return KeyEventResult.ignored;
      // Tenere premuto Invio non riapre il nodo a ripetizione.
      if (event is KeyDownEvent) _open(selected);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.contextMenu ||
        (key == LogicalKeyboardKey.f10 && keyboard.isShiftPressed)) {
      final selected = _actionableSelection;
      if (selected < 0 ||
          GraphNodeAction.applicable(widget.nodeActions, selected).isEmpty) {
        return KeyEventResult.ignored;
      }
      if (event is KeyDownEvent) unawaited(_openMenu(selected));
      return KeyEventResult.handled;
    }
    final character = event.character;
    if (character == '+' || key == LogicalKeyboardKey.numpadAdd) {
      _zoomBy(_keyZoom);
    } else if (character == '-' || key == LogicalKeyboardKey.numpadSubtract) {
      _zoomBy(1 / _keyZoom);
    } else if (character == '0' || key == LogicalKeyboardKey.numpad0) {
      _fitNow();
    } else {
      final step = keyboard.isShiftPressed ? _keyPanFar : _keyPan;
      final pan = switch (key) {
        // La freccia sposta lo sguardo: il grafo scorre al contrario.
        LogicalKeyboardKey.arrowLeft => Offset(step, 0),
        LogicalKeyboardKey.arrowRight => Offset(-step, 0),
        LogicalKeyboardKey.arrowUp => Offset(0, step),
        LogicalKeyboardKey.arrowDown => Offset(0, -step),
        _ => null,
      };
      if (pan == null) return KeyEventResult.ignored;
      _panBy(pan);
    }
    return KeyEventResult.handled;
  }

  void _onHover(PointerHoverEvent event) {
    if (_gesture != _Gesture.none) return;
    final node = _hit(event.localPosition) ?? -1;
    if (node == _scene.hovered) return;
    _scene
      ..hovered = node
      ..repaint();
    _cursor.value = node >= 0
        ? SystemMouseCursors.click
        : SystemMouseCursors.basic;
    _hoverChanged(node);
    _markSemantics();
  }

  void _onExit(PointerExitEvent event) {
    _hoverChanged(-1);
    if (_scene.hovered < 0) return;
    _scene
      ..hovered = -1
      ..repaint();
    _cursor.value = SystemMouseCursors.basic;
    _markSemantics();
  }

  void _onPointerDown(PointerDownEvent event) {
    if (!_focusNode.hasFocus) _focusNode.requestFocus();
    // Un secondo dito durante un gesto non cambia il nodo preso, e non è
    // più una pressione lunga.
    if (_gesture != _Gesture.none) {
      _endLongPress();
      return;
    }
    _endLongPress();
    _pressHit = _hit(
      event.localPosition,
      coarse: event.kind == PointerDeviceKind.touch,
    );
    _secondClick = _isSecondClick(event);
    _pressed = _secondClick ? _lastClick : _pressHit;
    _pressAt = event.localPosition;
    _secondaryPress = event.buttons & kSecondaryButton != 0;
    _dragSlop = event.kind == PointerDeviceKind.mouse
        ? _mouseDragSlop
        : kTouchSlop;
    final finger =
        event.kind == PointerDeviceKind.touch ||
        event.kind == PointerDeviceKind.stylus;
    if (finger && _pressed != null && widget.nodeActions.isNotEmpty) {
      _longPress = Timer(kLongPressTimeout, () {
        _longPress = null;
        // Ancora fermo sul nodo: al rilascio si apre il menu.
        if (_pressed == null || _gesture == _Gesture.node) return;
        if (_gesture == _Gesture.view) return;
        _longPressReady = true;
        if (mounted) unawaited(Feedback.forLongPress(context));
      });
    }
  }

  /// The pointer left the screen: a long press can no longer start (one
  /// already ready is read by the tap or the gesture's end).
  void _onPointerUp(PointerEvent event) {
    _longPress?.cancel();
    _longPress = null;
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent && event is! PointerScaleEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (e) {
      final factor = switch (e) {
        PointerScrollEvent(:final scrollDelta) => math.exp(
          -scrollDelta.dy / 500,
        ),
        PointerScaleEvent(:final scale) => scale,
        _ => 1.0,
      };
      if (factor == 1.0) return;
      _userMoved();
      _scene
        ..zoomAt(e.localPosition, factor)
        ..repaint();
      _markSemantics();
    });
  }

  void _onTapUp(TapUpDetails details) {
    final longPress = _longPressReady;
    _endLongPress();
    final node = _secondClick
        ? _pressed
        : _hit(
            details.localPosition,
            coarse: details.kind == PointerDeviceKind.touch,
          );
    if (node == null) return;
    if (longPress) {
      unawaited(_openMenu(node, global: details.globalPosition));
    } else {
      _click(node);
    }
  }

  void _onSecondaryTapUp(TapUpDetails details) {
    final node = _hit(details.localPosition);
    if (node != null) {
      unawaited(_openMenu(node, global: details.globalPosition));
    }
  }

  void _onScaleStart(ScaleStartDetails details) {
    _lastScale = 1;
    _lastPointers = details.pointerCount;
    final node = _pressed;
    if (details.pointerCount == 1 && node != null) {
      // Il riconoscitore di scala vince già a 2 px col mouse: finché il
      // puntatore resta entro la soglia di trascinamento è ancora un clic.
      _gesture = _Gesture.pending;
      _dragNode = node;
      _dragOnceFar(details.localFocalPoint);
    } else {
      _endLongPress();
      _gesture = _Gesture.view;
      _userMoved();
      _dimOut();
    }
  }

  /// Starts dragging the node under the press once the pointer is past the
  /// drag slop from where it went down; with the right button, or from
  /// empty space (the second press of a double click that went on to
  /// drag), pans the view.
  void _dragOnceFar(Offset local) {
    if ((local - _pressAt).distance <= _dragSlop) return;
    _endLongPress();
    final grabbed = _pressHit;
    if (_secondaryPress || grabbed == null) {
      _gesture = _Gesture.view;
      _dragNode = -1;
      _userMoved();
      _dimOut();
      return;
    }
    // Come in Obsidian: il nodo segue il puntatore e il resto del grafo si
    // riassesta attorno, finché lo si tiene.
    final node = _dragNode = grabbed;
    // Niente sosta che si compie a metà trascinamento; il vicinato già
    // acceso resta solo se è di questo nodo.
    if (_scene.hoverFocus == node) {
      _dwell?.cancel();
      _dwell = null;
    } else {
      _dimOut();
    }
    _gesture = _Gesture.node;
    // Chi trascina vuole vedere il grafo seguirlo, assestato o no.
    _holdFrames = false;
    _userMoved();
    final w = _scene.toWorld(_pressAt);
    final p = _scene.positions;
    _grab = Offset(p[2 * node] - w.dx, p[2 * node + 1] - w.dy);
    // Al passo del frame il grafo segue la mano e poi si riassesta piano;
    // con reduced motion salta subito a riposo.
    _runner.reheat(paced: !_reduceMotion);
    _pinAt(local);
    _cursor.value = SystemMouseCursors.grabbing;
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    switch (_gesture) {
      case _Gesture.pending:
        if (details.pointerCount > 1) {
          // Un secondo dito: diventa un pan/zoom della vista.
          _endLongPress();
          _gesture = _Gesture.view;
          _dragNode = -1;
          _lastPointers = details.pointerCount;
          _lastScale = details.scale;
          _userMoved();
          _dimOut();
        } else {
          _dragOnceFar(details.localFocalPoint);
        }
      case _Gesture.node:
        _pinAt(details.localFocalPoint);
      case _Gesture.view:
        // Un dito in più o in meno riparte da scala 1: si ragiona sul
        // rapporto fra un aggiornamento e il precedente.
        if (details.pointerCount != _lastPointers) {
          _lastPointers = details.pointerCount;
          _lastScale = details.scale;
        }
        final ratio = _lastScale > 0 ? details.scale / _lastScale : 1.0;
        _lastScale = details.scale;
        _scene
          ..dx += details.focalPointDelta.dx
          ..dy += details.focalPointDelta.dy;
        if (ratio != 1.0) _scene.zoomAt(details.localFocalPoint, ratio);
        _scene.repaint();
      case _Gesture.none:
        break;
    }
  }

  void _onScaleEnd(ScaleEndDetails details) {
    final click = _gesture == _Gesture.pending ? _dragNode : -1;
    final menu = _secondaryPress || _longPressReady;
    final at = _pressAt;
    _endGesture();
    _markSemantics();
    if (click < 0) return;
    if (menu) {
      final box = _paintKey.currentContext?.findRenderObject();
      unawaited(
        _openMenu(
          click,
          global: box is RenderBox ? box.localToGlobal(at) : null,
        ),
      );
    } else {
      _click(click);
    }
  }

  void _endGesture() {
    if (_gesture == _Gesture.node && _dragNode >= 0) {
      _runner.cool();
      _runner.unpin(_dragNode);
      _cursor.value = SystemMouseCursors.basic;
    }
    _gesture = _Gesture.none;
    _dragNode = -1;
    _pressed = null;
    _pressHit = null;
    _secondClick = false;
    _secondaryPress = false;
    _endLongPress();
  }

  void _pinAt(Offset local) {
    final node = _dragNode;
    _dragAt = local;
    final w = _scene.toWorld(local);
    final x = w.dx + _grab.dx;
    final y = w.dy + _grab.dy;
    _runner.pin(node, x, y);
    // Subito sullo schermo, senza aspettare il prossimo frame del layout.
    final p = _scene.positions;
    p[2 * node] = x;
    p[2 * node + 1] = y;
    _scene.markPositionsMoved();
    _indexDirty = true;
    _scene.repaint();
    widget.onPositions?.call(p);
  }

  @override
  void dispose() {
    _endLongPress();
    _endDoubleClick();
    _dwell?.cancel();
    _hoverFade.dispose();
    _frames?.cancel();
    unawaited(_runner.dispose());
    if (widget.controller?._state == this) widget.controller!._state = null;
    _scene.dispose();
    _offFit.dispose();
    _cursor.dispose();
    _focusNode.dispose();
    _focused.dispose();
    _zoomPercent.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    final show = _everSettled || !_reduceMotion;
    if (show != _scene.nodesVisible) {
      _scene.nodesVisible = show;
      _version++;
    }
    final painted = RepaintBoundary(
      child: GraphPaint(
        key: _paintKey,
        painter: GraphCanvasPainter(_scene, version: _version),
        isComplex: true,
        willChange: true,
        size: Size.infinite,
      ),
    );
    final nodes = widget.data.nodeCount;
    // Lo zoom è un valore regolabile: uno screen reader lo legge e lo
    // cambia (increase/decrease), e solo questo involucro si ricostruisce.
    final canvas = ValueListenableBuilder<int>(
      valueListenable: _zoomPercent,
      builder: (context, percent, child) => Semantics(
        container: true,
        label: context.l10n.grSemantic(nodes),
        value: 'zoom $percent%',
        increasedValue: 'zoom ${_percentAfter(_keyZoom)}%',
        decreasedValue: 'zoom ${_percentAfter(1 / _keyZoom)}%',
        onIncrease: () => _zoomBy(_keyZoom),
        onDecrease: () => _zoomBy(1 / _keyZoom),
        child: child,
      ),
      child: painted,
    );
    final interactive = ValueListenableBuilder<MouseCursor>(
      valueListenable: _cursor,
      builder: (context, cursor, child) => MouseRegion(
        cursor: cursor,
        onHover: _onHover,
        onExit: _onExit,
        child: child,
      ),
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _onPointerDown,
        onPointerUp: _onPointerUp,
        onPointerCancel: _onPointerUp,
        onPointerSignal: _onPointerSignal,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: _onTapUp,
          onSecondaryTapUp: _onSecondaryTapUp,
          onScaleStart: _onScaleStart,
          onScaleUpdate: _onScaleUpdate,
          onScaleEnd: _onScaleEnd,
          child: canvas,
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        // Senza un limite (dentro una Column, un Row) la mappa prende una
        // misura ragionevole invece di chiedere uno spazio infinito.
        final w = constraints.hasBoundedWidth ? constraints.maxWidth : 360.0;
        final h = constraints.hasBoundedHeight ? constraints.maxHeight : 240.0;
        return SizedBox(
          width: w,
          height: h,
          child: ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                Focus(
                  focusNode: _focusNode,
                  onKeyEvent: _onKey,
                  onFocusChange: (focused) => _focused.value = focused,
                  child: interactive,
                ),
                // Bordo pieno da 2 px: 5,13:1 sullo sfondo (quello da 1 px
                // ad alpha 0,4 faceva 1,84:1).
                Positioned.fill(
                  child: IgnorePointer(
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _focused,
                      builder: (context, focused, _) => focused
                          ? const DecoratedBox(
                              key: ValueKey('graph.focusRing'),
                              decoration: BoxDecoration(
                                border: Border.fromBorderSide(
                                  BorderSide(color: HudTheme.accent, width: 2),
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                ),
                if (!show)
                  Center(
                    child: Text(
                      context.l10n.grLayingOut,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.7),
                        fontFamily: 'monospace',
                        fontSize: 11,
                        letterSpacing: 1,
                      ),
                    ),
                  ),
                Positioned(
                  right: 6 + widget.viewInsets.right,
                  bottom: 6 + widget.viewInsets.bottom,
                  child: ValueListenableBuilder<bool>(
                    valueListenable: _offFit,
                    builder: (context, off, _) =>
                        off ? _centreButton() : const SizedBox.shrink(),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// The rounded zoom percentage after one more step of [factor].
  int _percentAfter(double factor) => _percent(
    (_scene.scale * factor).clamp(GraphScene.minScale, GraphScene.maxScale),
  );

  Widget _centreButton() => Material(
    color: HudTheme.panel.withValues(alpha: 0.85),
    shape: CircleBorder(
      side: BorderSide(color: HudTheme.accent.withValues(alpha: 0.4)),
    ),
    child: IconButton(
      tooltip: context.l10n.grCenter,
      onPressed: _fitNow,
      icon: const Icon(AppIcons.locate, size: 16),
      color: HudTheme.accent,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 32, height: 32),
      visualDensity: VisualDensity.compact,
    ),
  );
}
