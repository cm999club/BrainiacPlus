import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../../../features/ai_assistant/models/run_tone.dart';
import '../../../features/dashboard/widgets/hud/hud_theme.dart';
import '../../graph/graph_topology.dart';
import '../../graph/graph_view_settings.dart';
import '../../theme/graph_node_style.dart';
import 'graph_canvas_data.dart';

/// Everything the graph painter reads, kept mutable on purpose: the canvas
/// moves positions and the view transform every frame and calls [repaint],
/// and only the painter runs — no widget rebuilds.
///
/// The draw path is columnar. Positions are projected to the screen into
/// reused [Float32List]s, edges go out in one `drawRawPoints(lines)` per
/// weight class (their arrowheads with them), plus the dimmed and the
/// highlighted ones, nodes in one
/// `drawRawPoints(points)` per colour × size bucket with round caps (glow,
/// core and inner disc are three such batches), labels and icons are
/// cached [TextPainter]s drawn only for visible nodes, by rank (the hubs,
/// unless the data ranks its nodes), under a cap, and a label never covers
/// another. Niente BoxShadow, blur o saveLayer: costerebbero per nodo.
///
/// A node an agent's run wrote ([GraphCanvasData.marks], F4 spec §3.7)
/// wears a white presence ring, parted from its core by a dark gap: one
/// batch of rings and one of gaps per size class, between the halos and
/// the cores. Where it shows its glyph it also has its tone's badge on the
/// ring. A dimmed node has neither; selection, hover and the label under
/// the node move out past the ring.
///
/// Screen = world × [scale] + ([dx], [dy]).
class GraphScene extends ChangeNotifier {
  GraphScene({required GraphCanvasData data, required Float32List positions})
    : _data = data,
      _positions = positions {
    _checkPositions(data, positions);
    _allocate();
  }

  /// Label candidates per frame at most, the selected and the hovered node
  /// included; those that would overlap a label already placed are skipped.
  static const int maxLabels = 200;

  /// Labels of the lit hover's neighbours at most, by rank (row 3 of the
  /// label precedence).
  static const int maxNeighbourLabels = 30;

  /// Label text layouts one paint may do at most (0 = no cap): when the zoom
  /// crosses a fade step, up to [maxLabels] labels want a new painter in the
  /// same frame. Past the budget a label is drawn with the nearest fade
  /// step already in the cache, or waits a frame; the selected and the
  /// hovered label never wait, and the fit's measures do not count.
  ///
  /// Not const, so the bench can try other values. Tuned as
  /// floor(2 ms / one layout) within [8, 48]: `graph_canvas_bench` timed a
  /// label layout at 23.6 µs (profile, Skia, Ryzen 9 9950X3D), so 84,
  /// clamped to 48.
  static int labelLayoutBudget = 48;

  /// Opacity steps a label fades in by (2..5); each step is one cached
  /// painter per label. Not const, so the bench can compare; set it before
  /// any scene exists.
  static int labelFadeSteps = 4;

  /// Node glyphs drawn per frame at most.
  static const int maxIcons = 200;

  /// Below this zoom no label shows; they fade in up to [labelFadeEnd]
  /// (the «text fade threshold» of Obsidian). The defaults: a scene that
  /// has been fitted fades relative to its fit (see [fadeEnd]).
  static const double labelFadeStart = 0.5;
  static const double labelFadeEnd = 0.85;

  /// Stroke widths of the edge weight classes
  /// ([GraphCanvasData.edgeWeightClass]), before «Spessore dei
  /// collegamenti» multiplies them.
  static const List<double> edgeClassWidths = [1, 1.6, 2.4, 3.4];

  /// The selected or hovered node's edges, before the thickness.
  static const double focusEdgeWidth = 1.6;

  /// An arrowhead: two wings this long at thickness 1, this far apart from
  /// the edge (each side), the tip this far off the node's rim. Drawn only
  /// on an edge longer than three wings between the two discs.
  static const double arrowWing = 6;
  static const double arrowAngle = 25 * math.pi / 180;
  static const double arrowGap = 1.5;
  static final double _arrowCos = math.cos(arrowAngle);
  static final double _arrowSin = math.sin(arrowAngle);

  /// A node shows its glyph once its on-screen radius reaches this.
  static const double iconMinRadius = 7;

  /// However far out, a node stays this big on screen.
  static const double minNodeRadius = 1.5;

  /// Nodes grow with the zoom up to this; past it they keep their size and
  /// only the distances grow, so a small graph spreads over the view
  /// instead of blowing its dots up.
  static const double nodeZoomCap = 2;

  /// Fit to view never zooms past this (a lone node, two linked ones).
  static const double maxFitScale = 8;
  static const double minScale = 0.02;
  static const double maxScale = 8;

  /// Screen margin kept around the graph when fitting it.
  static const double fitPadding = 28;

  /// Up to this many nodes the fit also asks that every label find a place
  /// (see [placeLabels]); bigger graphs are read by their hubs.
  static const int labelFitMaxNodes = 64;

  /// Scales the fit of a small graph tries before refining the best one.
  static const int fitScanSteps = 12;

  /// Cached label painters at most (each fade step of a label is one).
  static const int labelCacheCapacity = 4 * maxLabels + 64;

  /// A node outside the search is [GraphNodeStyle.neutral] at this alpha.
  static const double dimmedNodeAlpha = 0.25;

  /// What a screen reader hears after a node's label during a search.
  static const String matchValue = 'corrisponde alla ricerca';
  static const String noMatchValue = 'non corrisponde alla ricerca';

  /// Label colour: white at this alpha once fully faded in.
  static const double labelAlpha = 0.88;

  /// Labels are never fainter than this, the readability floor: they fade
  /// in from hidden straight to it, then up to [labelAlpha].
  static const double labelMinAlpha = 0.55;
  static const double labelFontSize = 10.5;
  static const double labelMaxWidth = 180;

  /// The hovered node's label is shown whole: up to this wide, on up to
  /// [hoverLabelMaxLines] lines.
  static const double hoverLabelMaxWidth = 320;
  static const int hoverLabelMaxLines = 4;

  static int get _fadeSteps => labelFadeSteps.clamp(2, 5);

  // Varianti di un'etichetta in cache: 0.._fadeSteps-1 i passi della
  // dissolvenza, poi la selezionata (grassetto), quella sotto il mouse
  // (intera) e quella selezionata e sotto il mouse. Al massimo 8 per nodo.
  static int get _selectedVariant => _fadeSteps;
  static int get _hoverVariant => _fadeSteps + 1;
  static int get _hoverSelectedVariant => _fadeSteps + 2;

  /// The presence ring's width on screen (F4 spec §3.7), whatever the zoom.
  static const double runRingWidth = 1.5;

  /// The dark gap between a node's core and its presence ring: never 0,
  /// since a ring stuck to its node read as a bigger node.
  static const double runRingGap = 1.5;
  static const double runRingGapSmall = 1;

  /// From this on-screen radius the gap is [runRingGap], below it
  /// [runRingGapSmall].
  static const double runRingGapFrom = 3;

  /// The gap between a core of on-screen radius [r] and its ring.
  static double runRingGapAt(double r) =>
      r >= runRingGapFrom ? runRingGap : runRingGapSmall;

  /// How far the presence ring reaches past a core of on-screen radius
  /// [r]: what the selection, the hover and the label move out by.
  static double runRingExtent(double r) => runRingGapAt(r) + runRingWidth;

  /// The radius of a tone badge on a node of on-screen radius [r].
  static double badgeRadiusFor(double r) => (0.5 * r).clamp(4.0, 7.0);

  /// Screen gap between a node's disc and the label under it.
  static const double _labelGap = 3;
  static const double _glowScale = 2.2;
  static const double _glowMinRadius = 2.5;

  GraphCanvasData _data;
  Float32List _positions;

  double scale = 1;
  double dx = 0;
  double dy = 0;

  /// While true, every paint refits the graph to the viewport (the layout
  /// keeps spreading as it settles); the first user gesture turns it off.
  bool autoFit = true;

  /// Node index, or -1.
  int selected = -1;

  /// Node index under the mouse, or -1.
  int hovered = -1;

  /// Per node, non-zero = not painted (and its edges neither). Null = all.
  Uint8List? hidden;

  /// The node whose neighbourhood the hover has lit (after the canvas's
  /// dwell), or -1: see [setHoverFocus].
  int get hoverFocus => _hoverFocus;
  int _hoverFocus = -1;

  // Il vicinato di _hoverFocus, lui compreso: 1 dentro. Si riscrive solo
  // quando cambia il nodo, e solo le sue voci.
  Uint8List _hoverMask = Uint8List(0);

  /// How far the map outside [hoverFocus]'s neighbourhood has dimmed: 0 to
  /// 1 over the canvas's fade (at once with reduced motion or a search).
  /// While above 0 the neighbourhood wins over a search: the rest is
  /// dimmed as a search dims, and only the hovered node, up to
  /// [maxNeighbourLabels] neighbours by rank and the search's matches
  /// among them are labelled.
  double hoverDim = 0;

  /// Neighbourhoods worked out since the scene was made: one per node that
  /// completed the dwell, none for the same node again.
  int hoverMaskCount = 0;

  /// Lights [node]'s neighbourhood (its edges' other ends), or none for -1:
  /// only the entries of the old and the new node are written. [hoverDim]
  /// says how far it shows.
  void setHoverFocus(int node) {
    final next = node < _data.nodeCount ? node : -1;
    if (next == _hoverFocus) return;
    final mask = _hoverMask;
    final old = _hoverFocus;
    if (old >= 0) {
      mask[old] = 0;
      for (final v in _data.neighboursOf(old)) {
        mask[v] = 0;
      }
    }
    _hoverFocus = next;
    if (next < 0) return;
    mask[next] = 1;
    for (final v in _data.neighboursOf(next)) {
      mask[v] = 1;
    }
    hoverMaskCount++;
  }

  bool get _hoverLit => _hoverFocus >= 0 && hoverDim > 0;

  /// What dims the map now: the lit hover's neighbourhood, which wins, or
  /// the search; null = nothing.
  Uint8List? get _dimMask => _hoverLit ? _hoverMask : _matches;

  /// Per node, non-zero = matches the search. The others are dimmed: a
  /// small neutral dot per size class, no glow, glyph, inner disc or label
  /// (the selected and the hovered node keep their label), and their edges
  /// fade; the matches keep their colours and are labelled at any zoom, by
  /// rank, under the cap. Null = no search. A mask is never written in
  /// place: a new search is a new mask.
  Uint8List? highlighted;

  /// Bands of the view covered by something laid over the canvas (the map's
  /// chips, a panel, an info bar): the fit centres the graph in what is
  /// left, and no label is placed in them.
  EdgeInsets viewInsets = EdgeInsets.zero;

  /// The panel's «Display»: arrowheads, the text fade threshold, node size
  /// and edge thickness. Paint only: the layout never hears of it.
  GraphDisplay display = const GraphDisplay();

  /// The scale of the last fit of the current graph ([fitTo]): every fit
  /// while [autoFit], «Centra», and, for a new graph laid out while the
  /// user holds the view, the fit its first positions would have, measured
  /// without moving the view. Infinite before any.
  double get fitScale => _fitScale;
  double _fitScale = double.infinity;

  // Un grafo nuovo arrivato con la vista in mano all'utente: il suo fit si
  // misura al prossimo paint, senza applicarlo.
  bool _fitScaleStale = false;

  /// From this zoom labels are full: the default [labelFadeEnd], or the
  /// fit's scale when lower, so labels are full at the fit on any screen
  /// and fade only as one zooms out of it; then moved by «Soglia del
  /// testo», × `2^textFade`. They start at [fadeEnd] × [labelFadeStart] /
  /// [labelFadeEnd].
  double get fadeEnd =>
      math.min(labelFadeEnd, _fitScale) *
      math.pow(2, display.textFade).toDouble();

  /// False holds every node back (reduced motion, before the layout has
  /// settled): nothing is painted, nothing is announced.
  bool nodesVisible = true;

  /// Tap action announced to screen readers for each labelled node.
  ValueChanged<int>? onNodeTap;

  /// The custom actions a screen reader offers on a node («Apri»,
  /// «Vicinato»), built with [semanticsAction]; null = none.
  Map<CustomSemanticsAction, VoidCallback> Function(int node)?
  semanticActionsOf;

  // Un'azione per id, creata una volta: lo screen reader la riconosce da
  // un albero all'altro, e non si alloca a ogni ricostruzione.
  static final Map<String, CustomSemanticsAction> _semanticsActions = {};

  /// The screen readers' action for the node action [id], labelled [label].
  static CustomSemanticsAction semanticsAction(String id, String label) {
    final known = _semanticsActions[id];
    if (known != null && known.label == label) return known;
    return _semanticsActions[id] = CustomSemanticsAction(label: label);
  }

  /// Labels and glyphs drawn by the last paint (for tests and the bench);
  /// labels after the overlap check.
  int lastLabelCount = 0;
  int lastIconCount = 0;

  /// Tone badges drawn by the last paint.
  int lastBadgeCount = 0;

  /// Label text layouts the last paint charged to [labelLayoutBudget].
  int lastLabelLayouts = 0;

  /// How long the last fit that was computed took, in µs (a fit is
  /// remembered while positions, view, insets and labels stay the same).
  int lastFitMicros = 0;

  /// Fits computed, not taken from the memo, since the scene was made.
  int fitComputations = 0;

  /// Runs a callback once the current frame is done. The scheduler's by
  /// default; tests swap it.
  void Function(VoidCallback callback)? postFrame;

  // Una richiesta di ridisegno è già in coda per le etichette in attesa.
  bool _repaintRequested = false;

  // Buffer riusati fra un frame e l'altro: crescono col grafo, mai per frame.
  Float32List _screen = Float32List(0);
  Float32List _fitBoxes = Float32List(0);
  Uint8List _vis = Uint8List(0);
  // Gli archi, una regione per classe di peso (GraphCanvasData
  // .edgeRegionStart), con le loro punte; la fine scritta di ogni regione.
  Float32List _edgeBuf = Float32List(0);
  final Int32List _regionEnd = Int32List(GraphCanvasData.weightClasses);
  // Gli archi del nodo a fuoco, sopra gli altri.
  Float32List _edgeHiBuf = Float32List(0);
  // Gli archi che non toccano una corrispondenza, durante una ricerca.
  Float32List _edgeDimBuf = Float32List(0);
  Float32List _nodeBuf = Float32List(0);
  // Le non corrispondenze in _nodeBuf, per classe di grandezza.
  final Int32List _dimFrom = Int32List(GraphCanvasData.sizeClassRadii.length);
  final Int32List _dimTo = Int32List(GraphCanvasData.sizeClassRadii.length);
  Int32List _bucketFrom = Int32List(0);
  Int32List _bucketTo = Int32List(0);
  // I nodi che sfumano verso l'attenuato (l'hover che si accende), per
  // secchio.
  Int32List _fadingFrom = Int32List(0);
  Int32List _fadingTo = Int32List(0);
  // Dove cominciano e finiscono le etichette dei vicini fra le candidate, e
  // quelle delle fissate.
  int _neighbourFrom = 0;
  int _neighbourTo = 0;
  int _pinnedFrom = 0;
  int _pinnedTo = 0;
  final Int32List _labelNodes = Int32List(maxLabels);
  final Int32List _iconNodes = Int32List(maxIcons);
  final Float32List _labelBoxes = Float32List(4 * maxLabels);
  // Il nodo di ogni etichetta disegnata, nello stesso ordine di _labelBoxes.
  final Int32List _placedNodes = Int32List(maxLabels);
  // Le candidate di un frame, per placeLabels: centro, raggio, misura.
  final Int32List _candNodes = Int32List(maxLabels);
  final List<TextPainter?> _candPainters = List.filled(maxLabels, null);
  final Float32List _candCentres = Float32List(2 * maxLabels);
  final Float32List _candRadii = Float32List(maxLabels);
  final Float32List _candSizes = Float32List(2 * maxLabels);
  final Int32List _candPlaced = Int32List(maxLabels);

  // Il fit di un grafo piccolo: le stesse colonne, per scala provata.
  final Int32List _fitNodes = Int32List(labelFitMaxNodes);
  final Float32List _fitCentres = Float32List(2 * labelFitMaxNodes);
  final Float32List _fitRadii = Float32List(labelFitMaxNodes);
  final Float32List _fitSizes = Float32List(2 * labelFitMaxNodes);
  final Float32List _fitPlacedBoxes = Float32List(4 * labelFitMaxNodes);
  final Int32List _fitPlaced = Int32List(labelFitMaxNodes);
  final List<(double, int)> _fitTried = [];
  final Stopwatch _fitWatch = Stopwatch();

  // Il fit ricordato e ciò da cui dipende.
  int _positionsVersion = 0;
  bool _fitValid = false;
  int _fitVersion = -1;
  GraphCanvasData? _fitData;
  int _fitSelected = -1;
  Uint8List? _fitHidden;
  Size _fitSize = Size.zero;
  EdgeInsets _fitInsets = EdgeInsets.zero;
  double _fitNodeSize = 1;
  double _fitMemoScale = 1;
  double _fitDx = 0;
  double _fitDy = 0;
  int _placedCount = 0;
  int _labelCount = 0;
  int _iconCount = 0;
  double _fade = 0;

  final LinkedHashMap<int, TextPainter> _labels = LinkedHashMap();
  final Map<int, TextPainter> _icons = {};
  bool _disposed = false;

  final Paint _edgePaint = Paint()
    ..strokeWidth = 1
    ..color = HudTheme.accent.withValues(alpha: 0.22);
  final Paint _edgeDimPaint = Paint()
    ..strokeWidth = 1
    ..color = HudTheme.accent.withValues(alpha: 0.07);
  final Paint _edgeHiPaint = Paint()
    ..strokeWidth = 1.6
    ..color = HudTheme.accentGlow.withValues(alpha: 0.9);
  final Paint _glowPaint = Paint()..strokeCap = StrokeCap.round;
  final Paint _corePaint = Paint()..strokeCap = StrokeCap.round;
  final Paint _innerPaint = Paint()
    ..strokeCap = StrokeCap.round
    ..color = HudTheme.background;
  final Paint _dimNodePaint = Paint()
    ..strokeCap = StrokeCap.round
    ..color = GraphNodeStyle.neutral.withValues(alpha: dimmedNodeAlpha);
  final Paint _ringPaint = Paint()..style = PaintingStyle.stroke;
  // Gli anelli di presenza, i loro intervalli e i dischi dei badge: punti
  // tondi, come i nodi.
  final Paint _runRingPaint = Paint()
    ..strokeCap = StrokeCap.round
    ..color = GraphNodeStyle.runRing;
  final Paint _runGapPaint = Paint()
    ..strokeCap = StrokeCap.round
    ..color = HudTheme.background;
  final Paint _badgePaint = Paint()..strokeCap = StrokeCap.round;
  // I nodi segnati di un frame, per classe di grandezza.
  Float32List _markBuf = Float32List(0);
  final Int32List _markFrom = Int32List(GraphCanvasData.sizeClassRadii.length);
  final Int32List _markTo = Int32List(GraphCanvasData.sizeClassRadii.length);
  // I badge di un frame, per classe × tono: dove comincia ogni gruppo, i
  // nodi in quell'ordine e i centri dei dischi.
  final Int32List _badgeStart = Int32List(
    GraphCanvasData.sizeClassRadii.length * RunTone.values.length + 1,
  );
  final Int32List _badgeFill = Int32List(
    GraphCanvasData.sizeClassRadii.length * RunTone.values.length,
  );
  final Int32List _badgeNodes = Int32List(maxIcons);
  final Float32List _badgeBuf = Float32List(2 * maxIcons);
  final Map<int, TextPainter> _badgeGlyphs = {};

  GraphCanvasData get data => _data;

  /// The search mask if it covers the graph, else null.
  Uint8List? get _matches {
    final h = highlighted;
    return h != null && h.length >= _data.nodeCount ? h : null;
  }

  /// The hovered node if it is painted, else -1: a filter can hide the
  /// node under a resting mouse.
  int get _hover {
    final h = hovered;
    if (h < 0 || h >= _data.nodeCount) return -1;
    final hid = hidden;
    return hid != null && h < hid.length && hid[h] != 0 ? -1 : h;
  }

  /// The node whose label the last paint drew under [screen], or -1. Labels
  /// never overlap, except the selected and the hovered one: the later
  /// drawn is on top.
  int labelAt(Offset screen) {
    final boxes = _labelBoxes;
    for (var k = _placedCount - 1; k >= 0; k--) {
      final b = 4 * k;
      if (screen.dx >= boxes[b] &&
          screen.dx <= boxes[b + 2] &&
          screen.dy >= boxes[b + 1] &&
          screen.dy <= boxes[b + 3]) {
        return _placedNodes[k];
      }
    }
    return -1;
  }

  /// Swaps in data with the same topology (labels or styles changed): the
  /// positions stay valid.
  set data(GraphCanvasData value) {
    if (identical(value, _data)) return;
    if (!value.sameTopology(_data)) {
      throw ArgumentError('a new topology needs setGraph()');
    }
    _replace(value);
  }

  Float32List get positions => _positions;
  set positions(Float32List value) {
    _checkPositions(_data, value);
    _positions = value;
    _positionsVersion++;
  }

  /// Tells the scene that [positions] changed in place (a node dragged):
  /// the remembered fit no longer holds.
  void markPositionsMoved() => _positionsVersion++;

  /// Replaces graph and positions together (a new layout).
  void setGraph(GraphCanvasData data, Float32List positions) {
    _checkPositions(data, positions);
    // Gli indici del grafo vecchio non valgono per il nuovo.
    setHoverFocus(-1);
    hoverDim = 0;
    _positions = positions;
    _positionsVersion++;
    _fitScaleStale = true;
    if (!identical(data, _data)) _replace(data);
    if (selected >= data.nodeCount) selected = -1;
    if (hovered >= data.nodeCount) hovered = -1;
  }

  void _replace(GraphCanvasData value) {
    final old = _data;
    _data = value;
    if (!listEquals(old.labels, value.labels)) _clearLabels();
    if (!listEquals(old.palette, value.palette)) _clearIcons();
    _allocate();
  }

  static void _checkPositions(GraphCanvasData data, Float32List positions) {
    if (positions.length != 2 * data.nodeCount) {
      throw ArgumentError(
        'positions has ${positions.length} entries, '
        'expected ${2 * data.nodeCount}',
      );
    }
  }

  void _allocate() {
    final n = _data.nodeCount;
    final b = _data.bucketCount;
    if (_screen.length < 2 * n) _screen = Float32List(2 * n);
    if (_vis.length < n) _vis = Uint8List(n);
    if (_nodeBuf.length < 2 * n) _nodeBuf = Float32List(2 * n);
    final edgeFloats = _data.edgeRegionStart[GraphCanvasData.weightClasses];
    if (_edgeBuf.length < edgeFloats) _edgeBuf = Float32List(edgeFloats);
    if (_bucketFrom.length < b) {
      _bucketFrom = Int32List(b);
      _bucketTo = Int32List(b);
      _fadingFrom = Int32List(b);
      _fadingTo = Int32List(b);
    }
    if (_hoverMask.length < n) _hoverMask = Uint8List(n);
    final marked = 2 * _data.markedNodes.length;
    if (_markBuf.length < marked) _markBuf = Float32List(marked);
  }

  /// Repaints the canvas (the painter listens).
  void repaint() {
    if (!_disposed) notifyListeners();
  }

  /// How far labels have faded in at [scale]: 1 from [fadeEnd], 0 below
  /// [fadeEnd] × [labelFadeStart] / [labelFadeEnd] (by default
  /// [labelFadeStart]).
  static double labelOpacity(double scale, {double fadeEnd = labelFadeEnd}) {
    final start = fadeEnd * labelFadeStart / labelFadeEnd;
    final t = (scale - start) / (fadeEnd - start);
    return t.clamp(0.0, 1.0);
  }

  /// The alpha of a label at [scale] (not the selected or hovered one) with
  /// labels full from [fadeEnd]: 0 while labels are hidden, then from
  /// [labelMinAlpha] to [labelAlpha] in steps, never in between.
  static double labelAlphaAt(double scale, {double fadeEnd = labelFadeEnd}) {
    final fade = labelOpacity(scale, fadeEnd: fadeEnd);
    if (fade == 0) return 0;
    return _alphaOfStep(_stepOf(fade) - 1);
  }

  static int _stepOf(double fade) =>
      (fade * _fadeSteps).ceil().clamp(1, _fadeSteps);

  static double _alphaOfStep(int step) =>
      labelMinAlpha + (labelAlpha - labelMinAlpha) * step / (_fadeSteps - 1);

  Offset toScreen(int node) => Offset(
    _positions[2 * node] * scale + dx,
    _positions[2 * node + 1] * scale + dy,
  );

  Offset toWorld(Offset screen) =>
      Offset((screen.dx - dx) / scale, (screen.dy - dy) / scale);

  /// How much nodes are magnified: the zoom, up to [nodeZoomCap].
  double get nodeScale => math.min(scale, nodeZoomCap);

  /// On-screen radius of a node of world radius [worldRadius]: magnified
  /// by [nodeScale] and «Dimensione dei nodi», never below
  /// [minNodeRadius].
  double screenRadius(double worldRadius) =>
      math.max(worldRadius * nodeScale * display.nodeSize, minNodeRadius);

  /// Zooms by [factor] keeping the world point under [focal] in place.
  void zoomAt(Offset focal, double factor) {
    final next = (scale * factor).clamp(minScale, maxScale);
    final world = toWorld(focal);
    scale = next;
    dx = focal.dx - world.dx * next;
    dy = focal.dy - world.dy * next;
  }

  /// Sets the transform so the whole layout fits [size], less
  /// [viewInsets], with [fitPadding]. A graph that fits at [nodeZoomCap]
  /// with room to spare is spread further, up to [maxFitScale], as long as
  /// every node and its label still fit (see [_spread]); up to
  /// [labelFitMaxNodes] nodes the scale is the one at which [placeLabels]
  /// places the most labels (see [_fitSmall]). The result is remembered
  /// while positions, size, insets, labels, node size and selection stay
  /// the same. It becomes [fitScale].
  void fitTo(Size size) {
    final insets = viewInsets;
    _fitScaleStale = false;
    if (_fitValid &&
        _fitVersion == _positionsVersion &&
        identical(_fitData, _data) &&
        _fitSelected == selected &&
        identical(_fitHidden, hidden) &&
        _fitSize == size &&
        _fitInsets == insets &&
        _fitNodeSize == display.nodeSize) {
      scale = _fitScale = _fitMemoScale;
      dx = _fitDx;
      dy = _fitDy;
      return;
    }
    fitComputations++;
    _fitWatch
      ..reset()
      ..start();
    _fit(size, insets);
    _fitWatch.stop();
    lastFitMicros = _fitWatch.elapsedMicroseconds;
    _fitValid = true;
    _fitVersion = _positionsVersion;
    _fitData = _data;
    _fitSelected = selected;
    _fitHidden = hidden;
    _fitSize = size;
    _fitInsets = insets;
    _fitNodeSize = display.nodeSize;
    _fitMemoScale = _fitScale = scale;
    _fitDx = dx;
    _fitDy = dy;
  }

  /// [fitScale] for a graph the user laid out under a view they moved: the
  /// fit is measured, and the view stays where it is.
  void _measureFit(Size size) {
    final s = scale;
    final x = dx;
    final y = dy;
    fitTo(size);
    scale = s;
    dx = x;
    dy = y;
  }

  void _fit(Size size, EdgeInsets insets) {
    _fitTried.clear();
    final free = insets.deflateRect(Offset.zero & size);
    final p = _positions;
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;
    for (var i = 0; i < p.length; i += 2) {
      final x = p[i];
      final y = p[i + 1];
      if (x.isNaN || y.isNaN) continue;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
    if (minX > maxX) {
      scale = 1;
      dx = free.center.dx;
      dy = free.center.dy;
      return;
    }
    final r = _data.maxRadius * display.nodeSize;
    final bw = maxX - minX + 2 * r;
    final bh = maxY - minY + 2 * r;
    final aw = math.max(free.width - 2 * fitPadding, 1.0);
    final ah = math.max(free.height - 2 * fitPadding, 1.0);
    var s = math.min(
      bw > 0 ? aw / bw : nodeZoomCap,
      bh > 0 ? ah / bh : nodeZoomCap,
    );
    if (_data.nodeCount <= labelFitMaxNodes && _fitSmall(size, free, aw, ah)) {
      return;
    }
    if (s >= nodeZoomCap && _spread(free, aw, ah)) return;
    s = s.clamp(minScale, nodeZoomCap);
    scale = s;
    dx = free.center.dx - (minX + maxX) / 2 * s;
    dy = free.center.dy - (minY + maxY) / 2 * s;
  }

  /// The fit of a graph of up to [labelFitMaxNodes] nodes: the scale at
  /// which [placeLabels] places the most labels. The largest scale at which
  /// every node and the label under it fit in [aw] × [ah] goes first, and
  /// wins if it places them all; otherwise [fitScanSteps] scales from the
  /// one where the nodes alone fill the view down to a quarter of it (never
  /// below [labelFadeEnd]), then a bisection next to the best. Most labels
  /// wins, ties go to the larger scale. False (and nothing set) when no
  /// label could show.
  bool _fitSmall(Size size, Rect free, double aw, double ah) {
    final d = _data;
    final n = d.nodeCount;
    final p = _positions;
    final hid = hidden != null && hidden!.length >= n ? hidden : null;
    bool usable(int i) =>
        !p[2 * i].isNaN && !p[2 * i + 1].isNaN && (hid == null || hid[i] == 0);
    // Le candidate nell'ordine del paint: la selezionata, poi per rango.
    var count = 0;
    var focus = 0;
    final sel = selected;
    if (sel >= 0 && sel < n && usable(sel)) {
      _fitNodes[count++] = sel;
      focus = 1;
    }
    for (var k = 0; k < n; k++) {
      final i = d.byRank[k];
      if (i == sel || !usable(i)) continue;
      _fitNodes[count++] = i;
    }
    if (count == 0) return false;
    for (var k = 0; k < count; k++) {
      final i = _fitNodes[k];
      final tp = _label(i, i == sel ? _selectedVariant : _fadeSteps - 1);
      _fitSizes[2 * k] = tp.width;
      _fitSizes[2 * k + 1] = tp.height;
    }

    var left = 0.0, right = 0.0, top = 0.0, bottom = 0.0;
    final k = display.nodeSize;
    // Con l'anello di presenza, se il nodo ce l'ha: è parte del nodo.
    double radiusAt(int i, double s) {
      final r = math.max(
        d.radiusOf(i) * math.min(s, nodeZoomCap) * k,
        minNodeRadius,
      );
      return d.markOf(i) == 0 ? r : r + runRingExtent(r);
    }

    // Ingombro a scala s, centrato sull'origine: i soli dischi, o anche le
    // etichette sotto i nodi.
    bool fits(double s, {bool labels = true}) {
      left = double.infinity;
      right = double.negativeInfinity;
      top = double.infinity;
      bottom = double.negativeInfinity;
      for (var k = 0; k < count; k++) {
        final i = _fitNodes[k];
        final x = p[2 * i] * s;
        final y = p[2 * i + 1] * s;
        final rs = radiusAt(i, s);
        final half = labels ? math.max(_fitSizes[2 * k] / 2, rs) : rs;
        final below = labels ? rs + _labelGap + _fitSizes[2 * k + 1] : rs;
        left = math.min(left, x - half);
        right = math.max(right, x + half);
        top = math.min(top, y - rs);
        bottom = math.max(bottom, y + below);
      }
      return right - left <= aw && bottom - top <= ah;
    }

    /// The largest scale up to [hi] where [fits] holds, or null.
    double? largest(double lo, double hi, {bool labels = true}) {
      if (!fits(lo, labels: labels)) return null;
      if (fits(hi, labels: labels)) return hi;
      for (var k = 0; k < 24; k++) {
        final mid = (lo + hi) / 2;
        if (fits(mid, labels: labels)) {
          lo = mid;
        } else {
          hi = mid;
        }
      }
      return lo;
    }

    // Trasformazione a scala s, centrata nell'area libera.
    double txAt(double s) => free.center.dx - (left + right) / 2;
    double tyAt(double s) => free.center.dy - (top + bottom) / 2;
    int placedAt(double s) {
      fits(s);
      final ox = txAt(s);
      final oy = tyAt(s);
      for (var k = 0; k < count; k++) {
        final i = _fitNodes[k];
        // Come _project, nella stessa precisione.
        _fitCentres[2 * k] = p[2 * i] * s + ox;
        _fitCentres[2 * k + 1] = p[2 * i + 1] * s + oy;
        _fitRadii[k] = radiusAt(i, s);
      }
      final placed = placeLabels(
        count: count,
        centres: _fitCentres,
        radii: _fitRadii,
        sizes: _fitSizes,
        focus: focus,
        viewport: size,
        insets: viewInsets,
        boxes: _fitPlacedBoxes,
        placed: _fitPlaced,
      );
      _fitTried.add((s, placed));
      return placed;
    }

    final nodesFill = largest(minScale, maxFitScale, labels: false);
    if (nodesFill == null || nodesFill < labelFadeEnd) return false;
    final all = largest(labelFadeEnd, nodesFill);
    if (all == null || placedAt(all) < count) {
      final lo = math.max(labelFadeEnd, nodesFill / 4);
      final steps = <double>[
        for (var k = 0; k < fitScanSteps; k++)
          nodesFill * math.pow(lo / nodesFill, k / (fitScanSteps - 1)),
      ];
      var best = 0;
      var bestPlaced = -1;
      for (var k = 0; k < steps.length; k++) {
        final c = placedAt(steps[k]);
        if (c > bestPlaced) {
          best = k;
          bestPlaced = c;
        }
      }
      if (best > 0) {
        // Fra la migliore e la scala più grande accanto.
        var good = steps[best];
        var bad = steps[best - 1];
        for (var k = 0; k < 10; k++) {
          final mid = (good + bad) / 2;
          if (placedAt(mid) >= bestPlaced) {
            good = mid;
          } else {
            bad = mid;
          }
        }
      }
    }
    var s = _fitTried.first.$1;
    var most = _fitTried.first.$2;
    for (final (scale, placed) in _fitTried) {
      if (placed > most || (placed == most && scale > s)) {
        s = scale;
        most = placed;
      }
    }
    fits(s);
    scale = s;
    dx = txAt(s);
    dy = tyAt(s);
    return true;
  }

  /// Spreads a graph that is small for the view: the largest zoom up to
  /// [maxFitScale] at which every node, at its [nodeZoomCap] size, and the
  /// label under it fit in [aw] × [ah], centred in [free]. Labels are what a
  /// small graph is read by: spread like this, they rarely have to give way
  /// to one another. False (and nothing set) when there are more nodes than
  /// labels or the labels do not fit even at [nodeZoomCap].
  bool _spread(Rect free, double aw, double ah) {
    final n = _data.nodeCount;
    if (n > maxLabels) return false;
    if (_fitBoxes.length < 3 * n) _fitBoxes = Float32List(3 * n);
    // Per nodo, a scala fissa: mezza larghezza, sopra e sotto il centro.
    final box = _fitBoxes;
    final k = display.nodeSize;
    for (var i = 0; i < n; i++) {
      final core = _data.radiusOf(i) * nodeZoomCap * k;
      final r = _data.markOf(i) == 0 ? core : core + runRingExtent(core);
      final tp = _label(i, i == selected ? _selectedVariant : _fadeSteps - 1);
      box[3 * i] = math.max(tp.width / 2, r);
      box[3 * i + 1] = r;
      box[3 * i + 2] = r + _labelGap + tp.height;
    }
    final p = _positions;
    var left = 0.0, right = 0.0, top = 0.0, bottom = 0.0;
    bool fits(double s) {
      left = double.infinity;
      right = double.negativeInfinity;
      top = double.infinity;
      bottom = double.negativeInfinity;
      for (var i = 0; i < n; i++) {
        final x = p[2 * i] * s;
        final y = p[2 * i + 1] * s;
        if (x.isNaN || y.isNaN) continue;
        left = math.min(left, x - box[3 * i]);
        right = math.max(right, x + box[3 * i]);
        top = math.min(top, y - box[3 * i + 1]);
        bottom = math.max(bottom, y + box[3 * i + 2]);
      }
      return right - left <= aw && bottom - top <= ah;
    }

    if (!fits(nodeZoomCap)) return false;
    var lo = nodeZoomCap;
    var hi = maxFitScale;
    if (fits(hi)) {
      lo = hi;
    } else {
      // L'ingombro cresce con la scala: bisezione.
      for (var k = 0; k < 24; k++) {
        final mid = (lo + hi) / 2;
        if (fits(mid)) {
          lo = mid;
        } else {
          hi = mid;
        }
      }
    }
    fits(lo);
    scale = lo;
    dx = free.center.dx - (left + right) / 2;
    dy = free.center.dy - (top + bottom) / 2;
    return true;
  }

  /// Places labels by their nodes, never one over another (sigma.js's
  /// label grid, with exact boxes), and writes where: for each placed
  /// label its box in [boxes] (left, top, right, bottom) and its candidate
  /// index in [placed], in placing order. Returns how many were placed.
  ///
  /// Candidate `k` has its node's screen centre at `centres[2k..2k+1]`, its
  /// disc's screen radius at `radii[k]` and its label's size at
  /// `sizes[2k..2k+1]`. The first [focus] candidates (the selected and the
  /// hovered node) go under their node and always show. Each other one goes
  /// under its node or, where that spot is taken or leaves the free area
  /// ([viewport] less [insets]), above, right or left of it, or nowhere.
  /// Pure: the paint and the fit run the same placing.
  static int placeLabels({
    required int count,
    required Float32List centres,
    required Float32List radii,
    required Float32List sizes,
    required int focus,
    required Size viewport,
    EdgeInsets insets = EdgeInsets.zero,
    required Float32List boxes,
    required Int32List placed,
  }) {
    final minX = insets.left;
    final minY = insets.top;
    final maxX = viewport.width - insets.right;
    final maxY = viewport.height - insets.bottom;
    var n = 0;
    for (var k = 0; k < count; k++) {
      final cx = centres[2 * k];
      final cy = centres[2 * k + 1];
      final r = radii[k];
      final w = sizes[2 * k];
      final h = sizes[2 * k + 1];
      var x0 = cx - w / 2;
      var y0 = cy + r + _labelGap;
      if (k >= focus) {
        var found = false;
        for (var a = 0; a < 4 && !found; a++) {
          switch (a) {
            case 0: // sotto
              break;
            case 1: // sopra
              x0 = cx - w / 2;
              y0 = cy - r - _labelGap - h;
            case 2: // a destra
              x0 = cx + r + _labelGap;
              y0 = cy - h / 2;
            default: // a sinistra
              x0 = cx - r - _labelGap - w;
              y0 = cy - h / 2;
          }
          found =
              x0 >= minX &&
              y0 >= minY &&
              x0 + w <= maxX &&
              y0 + h <= maxY &&
              !_collides(boxes, n, x0, y0, x0 + w, y0 + h);
        }
        if (!found) continue;
      }
      final b = 4 * n;
      boxes[b] = x0;
      boxes[b + 1] = y0;
      boxes[b + 2] = x0 + w;
      boxes[b + 3] = y0 + h;
      placed[n++] = k;
    }
    return n;
  }

  void paint(Canvas canvas, Size size) {
    if (autoFit) {
      fitTo(size);
    } else if (_fitScaleStale) {
      _measureFit(size);
    }
    lastLabelCount = 0;
    lastIconCount = 0;
    lastBadgeCount = 0;
    lastLabelLayouts = 0;
    _placedCount = 0;
    if (_data.nodeCount == 0 || !nodesVisible) return;
    _project(size);
    _paintEdges(canvas, size);
    _paintNodes(canvas);
    _paintFocus(canvas);
    _select();
    _paintIcons(canvas);
    _paintLabels(canvas, size);
  }

  /// One entry per visible node, in this order: the selected one, the
  /// hovered one, then by rank up to [maxLabels]; each with its circle,
  /// label, selection and a tap action. Whether its label is drawn does
  /// not matter (hidden by a neighbour's, or zoomed below
  /// [labelFadeStart]): a screen reader always reaches the hubs in view.
  List<CustomPainterSemantics> semantics(Size size) {
    debugSemanticsBuilds++;
    if (autoFit) fitTo(size);
    final d = _data;
    final n = d.nodeCount;
    if (n == 0 || !nodesVisible) return const [];
    _project(size);
    final vis = _vis;
    final canTap = onNodeTap != null;
    final hover = _hover;
    final out = <CustomPainterSemantics>[];
    if (selected >= 0 && selected < n && vis[selected] == 1) {
      out.add(_semanticsOf(selected, canTap));
    }
    if (hover >= 0 && hover != selected && vis[hover] == 1) {
      out.add(_semanticsOf(hover, canTap));
    }
    final order = d.byRank;
    final matches = _matches;
    var regular = 0;
    // Durante una ricerca le corrispondenze per prime: lo screen reader le
    // raggiunge anche in un grafo grande.
    for (var pass = matches == null ? 1 : 0; pass < 2; pass++) {
      for (var k = 0; k < n && regular < maxLabels; k++) {
        final i = order[k];
        if (vis[i] == 0 || i == selected || i == hover) continue;
        if (pass == 0 && matches![i] == 0) continue;
        if (pass == 1 && matches != null && matches[i] != 0) continue;
        out.add(_semanticsOf(i, canTap));
        regular++;
      }
    }
    return out;
  }

  CustomPainterSemantics _semanticsOf(int node, bool canTap) {
    final r = math.max(screenRadius(_data.radiusOf(node)), 12.0);
    final actions = semanticActionsOf?.call(node);
    return CustomPainterSemantics(
      key: ValueKey<int>(node),
      rect: Rect.fromCircle(
        center: Offset(_screen[2 * node], _screen[2 * node + 1]),
        radius: r,
      ),
      properties: SemanticsProperties(
        label: _data.semanticLabelOf(node),
        value: switch (_matches) {
          null => null,
          final m => m[node] != 0 ? matchValue : noMatchValue,
        },
        textDirection: TextDirection.ltr,
        button: true,
        selected: node == selected ? true : null,
        onTap: canTap ? () => onNodeTap?.call(node) : null,
        customSemanticsActions: actions == null || actions.isEmpty
            ? null
            : actions,
      ),
    );
  }

  /// The configuration of a node's semantics from the properties
  /// [_semanticsOf] sets, its custom actions included (keep the two in
  /// step): [GraphPaint] writes it once per rebuild.
  static SemanticsConfiguration _semanticsConfigOf(SemanticsProperties p) {
    final config = SemanticsConfiguration()
      ..isButton = p.button ?? false
      ..textDirection = p.textDirection;
    if (p.selected != null) config.isSelected = p.selected!;
    if (p.label != null) config.label = p.label!;
    if (p.value != null) config.value = p.value!;
    if (p.onTap != null) config.onTap = p.onTap;
    final actions = p.customSemanticsActions;
    if (actions != null) config.customSemanticsActions = actions;
    return config;
  }

  /// Screen positions and visibility of every node for this frame.
  void _project(Size size) {
    final n = _data.nodeCount;
    final p = _positions;
    final scr = _screen;
    final vis = _vis;
    final s = scale;
    final ox = dx;
    final oy = dy;
    final w = size.width;
    final h = size.height;
    // Un nodo col centro appena fuori conta finché il suo alone si vede.
    final m = screenRadius(_data.maxRadius) * _glowScale;
    final hid = hidden != null && hidden!.length >= n ? hidden : null;
    for (var i = 0; i < n; i++) {
      final x = p[2 * i] * s + ox;
      final y = p[2 * i + 1] * s + oy;
      scr[2 * i] = x;
      scr[2 * i + 1] = y;
      vis[i] =
          (x >= -m &&
              x <= w + m &&
              y >= -m &&
              y <= h + m &&
              (hid == null || hid[i] == 0))
          ? 1
          : 0;
    }
  }

  /// Edges in one batch per weight class, thin first, with their
  /// arrowheads; under them the ones a search dims, over them the focus
  /// node's. «Spessore dei collegamenti» scales every width.
  void _paintEdges(Canvas canvas, Size size) {
    final d = _data;
    final m = d.edgeCount;
    if (m == 0) return;
    final src = d.edgeSources;
    final tgt = d.edgeTargets;
    final scr = _screen;
    final n = d.nodeCount;
    final hid = hidden != null && hidden!.length >= n ? hidden : null;
    final w = size.width;
    final h = size.height;
    final hover = _hover;
    final focus = hover >= 0 ? hover : selected;
    // Durante una ricerca (senza hover, che vince) gli archi che non
    // toccano una corrispondenza vanno attenuati, in un buffer a parte.
    final matches = hover >= 0 ? null : _matches;
    final regions = d.edgeRegionStart;
    final total = regions[GraphCanvasData.weightClasses];
    if (focus >= 0 && _edgeHiBuf.length < total) {
      _edgeHiBuf = Float32List(total);
    }
    if (matches != null && _edgeDimBuf.length < total) {
      _edgeDimBuf = Float32List(total);
    }
    final buf = _edgeBuf;
    final hiBuf = _edgeHiBuf;
    final dimBuf = _edgeDimBuf;
    final ends = _regionEnd;
    for (var c = 0; c < ends.length; c++) {
      ends[c] = regions[c];
    }
    var hi = 0;
    var dim = 0;
    final directed = display.arrows ? d.edgeDirected : null;
    final thickness = display.linkThickness;
    final wing = arrowWing * thickness;
    for (var e = 0; e < m; e++) {
      final a = src[e];
      final b = tgt[e];
      if (hid != null && (hid[a] != 0 || hid[b] != 0)) continue;
      final ax = scr[2 * a];
      final ay = scr[2 * a + 1];
      final bx = scr[2 * b];
      final by = scr[2 * b + 1];
      // Fuori se entrambi gli estremi stanno oltre lo stesso bordo.
      if ((ax < 0 && bx < 0) ||
          (ax > w && bx > w) ||
          (ay < 0 && by < 0) ||
          (ay > h && by > h)) {
        continue;
      }
      final Float32List out;
      final int at;
      if (a == focus || b == focus) {
        out = hiBuf;
        at = hi;
      } else if (matches != null && matches[a] == 0 && matches[b] == 0) {
        out = dimBuf;
        at = dim;
      } else {
        out = buf;
        at = ends[d.weightClassOf(e)];
      }
      out[at] = ax;
      out[at + 1] = ay;
      out[at + 2] = bx;
      out[at + 3] = by;
      var next = at + 4;
      final bits = directed == null ? 0 : directed[e];
      if (bits != 0) {
        next = _arrowheads(out, next, bits, a, b, ax, ay, bx, by, wing);
      }
      if (identical(out, hiBuf)) {
        hi = next;
      } else if (identical(out, dimBuf)) {
        dim = next;
      } else {
        ends[d.weightClassOf(e)] = next;
      }
    }
    if (dim > 0) {
      canvas.drawRawPoints(
        ui.PointMode.lines,
        Float32List.sublistView(dimBuf, 0, dim),
        _edgeDimPaint..strokeWidth = thickness,
      );
    }
    // Con il mouse su un nodo, il resto degli archi si attenua.
    final paint = hover >= 0 ? _edgeDimPaint : _edgePaint;
    for (var c = 0; c < ends.length; c++) {
      if (ends[c] == regions[c]) continue;
      canvas.drawRawPoints(
        ui.PointMode.lines,
        Float32List.sublistView(buf, regions[c], ends[c]),
        paint..strokeWidth = edgeClassWidths[c] * thickness,
      );
    }
    if (hi > 0) {
      canvas.drawRawPoints(
        ui.PointMode.lines,
        Float32List.sublistView(hiBuf, 0, hi),
        _edgeHiPaint..strokeWidth = focusEdgeWidth * thickness,
      );
    }
  }

  /// Writes the arrowheads of the edge from [a] at (ax, ay) to [b] at (bx,
  /// by) into [out] from [at] — at [b] for [edgeForward], at [a] for
  /// [edgeBackward] — and returns where it stopped: none when the edge
  /// between the two discs is not longer than three wings.
  int _arrowheads(
    Float32List out,
    int at,
    int bits,
    int a,
    int b,
    double ax,
    double ay,
    double bx,
    double by,
    double wing,
  ) {
    final dx = bx - ax;
    final dy = by - ay;
    final length = math.sqrt(dx * dx + dy * dy);
    final ra = screenRadius(_data.radiusOf(a));
    final rb = screenRadius(_data.radiusOf(b));
    // Anche NaN: niente punte su un arco che non si sa dove sta.
    if (!(length - ra - rb > 3 * wing)) return at;
    final ux = dx / length;
    final uy = dy / length;
    var next = at;
    if (bits & edgeForward != 0) {
      final gap = rb + arrowGap;
      next = _head(out, next, bx - ux * gap, by - uy * gap, -ux, -uy, wing);
    }
    if (bits & edgeBackward != 0) {
      final gap = ra + arrowGap;
      next = _head(out, next, ax + ux * gap, ay + uy * gap, ux, uy, wing);
    }
    return next;
  }

  /// The two strokes of an arrowhead from its tip (tx, ty): [wing] long,
  /// along the unit vector (bx, by) that points back from the tip, turned
  /// by ± [arrowAngle].
  static int _head(
    Float32List out,
    int at,
    double tx,
    double ty,
    double bx,
    double by,
    double wing,
  ) {
    final c = _arrowCos;
    final s = _arrowSin;
    out[at] = tx;
    out[at + 1] = ty;
    out[at + 2] = tx + wing * (bx * c - by * s);
    out[at + 3] = ty + wing * (bx * s + by * c);
    out[at + 4] = tx;
    out[at + 5] = ty;
    out[at + 6] = tx + wing * (bx * c + by * s);
    out[at + 7] = ty + wing * (by * c - bx * s);
    return at + 8;
  }

  void _paintNodes(Canvas canvas) {
    final d = _data;
    final order = d.bucketNodes;
    final start = d.bucketStart;
    final buckets = d.bucketCount;
    final vis = _vis;
    final scr = _screen;
    final buf = _nodeBuf;
    final from = _bucketFrom;
    final to = _bucketTo;
    final mask = _dimMask;
    // Sotto il suo stesso vicinato il nodo sotto il mouse non si attenua
    // mai (la maschera può essere ancora quella del nodo di prima).
    final keep = _hoverLit ? _hover : -1;
    final t = _hoverLit ? hoverDim.clamp(0.0, 1.0) : 1.0;
    var w = 0;
    if (mask != null && t >= 1) {
      // Gli attenuati, per classe di grandezza (i secchi di una classe sono
      // b ≡ c modulo il numero di classi): un punto neutro attenuato per
      // classe, sotto a tutto.
      final classes = GraphCanvasData.sizeClassRadii.length;
      for (var c = 0; c < classes; c++) {
        _dimFrom[c] = w;
        for (var b = c; b < buckets; b += classes) {
          for (var k = start[b], end = start[b + 1]; k < end; k++) {
            final i = order[k];
            if (vis[i] == 0 || mask[i] != 0 || i == keep) continue;
            buf[w] = scr[2 * i];
            buf[w + 1] = scr[2 * i + 1];
            w += 2;
          }
        }
        _dimTo[c] = w;
      }
      for (var c = 0; c < classes; c++) {
        if (_dimTo[c] == _dimFrom[c]) continue;
        _dimNodePaint.strokeWidth =
            2 * screenRadius(GraphCanvasData.sizeClassRadii[c]);
        canvas.drawRawPoints(
          ui.PointMode.points,
          Float32List.sublistView(buf, _dimFrom[c], _dimTo[c]),
          _dimNodePaint,
        );
      }
    } else if (mask != null) {
      // L'hover si sta accendendo: il resto va dal suo colore al neutro
      // attenuato, secchio per secchio, senza disco interno né glifo.
      final dim = _dimNodePaint.color;
      for (var b = 0; b < buckets; b++) {
        _fadingFrom[b] = w;
        for (var k = start[b], end = start[b + 1]; k < end; k++) {
          final i = order[k];
          if (vis[i] == 0 || mask[i] != 0 || i == keep) continue;
          buf[w] = scr[2 * i];
          buf[w + 1] = scr[2 * i + 1];
          w += 2;
        }
        _fadingTo[b] = w;
      }
      for (var b = 0; b < buckets; b++) {
        if (_fadingTo[b] == _fadingFrom[b]) continue;
        final r = screenRadius(d.radiusOfBucket(b));
        final colour = d.styleOfBucket(b).color;
        final points = Float32List.sublistView(
          buf,
          _fadingFrom[b],
          _fadingTo[b],
        );
        if (r >= _glowMinRadius) {
          _glowPaint
            ..color = colour.withValues(alpha: 0.18 * (1 - t))
            ..strokeWidth = 2 * r * _glowScale;
          canvas.drawRawPoints(ui.PointMode.points, points, _glowPaint);
        }
        _corePaint
          ..color = Color.lerp(colour, dim, t)!
          ..strokeWidth = 2 * r;
        canvas.drawRawPoints(ui.PointMode.points, points, _corePaint);
      }
    }
    for (var b = 0; b < buckets; b++) {
      from[b] = w;
      for (var k = start[b], end = start[b + 1]; k < end; k++) {
        final i = order[k];
        if (vis[i] == 0 || (mask != null && mask[i] == 0 && i != keep)) {
          continue;
        }
        buf[w] = scr[2 * i];
        buf[w + 1] = scr[2 * i + 1];
        w += 2;
      }
      to[b] = w;
    }
    // Prima tutti gli aloni, poi gli anelli di presenza e i loro
    // intervalli, poi i nuclei, poi i dischi interni: l'alone di un secchio
    // non copre il nucleo di un altro.
    for (var b = 0; b < buckets; b++) {
      if (to[b] == from[b]) continue;
      final r = screenRadius(d.radiusOfBucket(b));
      if (r < _glowMinRadius) continue;
      _glowPaint
        ..color = d.styleOfBucket(b).color.withValues(alpha: 0.18)
        ..strokeWidth = 2 * r * _glowScale;
      canvas.drawRawPoints(
        ui.PointMode.points,
        Float32List.sublistView(buf, from[b], to[b]),
        _glowPaint,
      );
    }
    if (d.markedNodes.isNotEmpty) _paintRings(canvas, mask, keep);
    for (var b = 0; b < buckets; b++) {
      if (to[b] == from[b]) continue;
      _corePaint
        ..color = d.styleOfBucket(b).color
        ..strokeWidth = 2 * screenRadius(d.radiusOfBucket(b));
      canvas.drawRawPoints(
        ui.PointMode.points,
        Float32List.sublistView(buf, from[b], to[b]),
        _corePaint,
      );
    }
    // Da vicino il nodo diventa un anello scuro che ospita il glifo, come
    // le «chip» di prima.
    for (var b = 0; b < buckets; b++) {
      if (to[b] == from[b]) continue;
      final r = screenRadius(d.radiusOfBucket(b));
      if (r < iconMinRadius) continue;
      _innerPaint.strokeWidth = 2 * r - 3;
      canvas.drawRawPoints(
        ui.PointMode.points,
        Float32List.sublistView(buf, from[b], to[b]),
        _innerPaint,
      );
    }
  }

  /// The presence rings of the marked nodes in view that are not dimmed
  /// ([mask], [keep] as for the cores), then the dark gaps that part them
  /// from their cores: one batch of each per size class, white then the
  /// map's colour, before the cores go on top.
  void _paintRings(Canvas canvas, Uint8List? mask, int keep) {
    final d = _data;
    final marked = d.markedNodes;
    final start = d.markedStart;
    final vis = _vis;
    final scr = _screen;
    final buf = _markBuf;
    final classes = GraphCanvasData.sizeClassRadii.length;
    var w = 0;
    for (var c = 0; c < classes; c++) {
      _markFrom[c] = w;
      for (var k = start[c], end = start[c + 1]; k < end; k++) {
        final i = marked[k];
        if (vis[i] == 0 || (mask != null && mask[i] == 0 && i != keep)) {
          continue;
        }
        buf[w] = scr[2 * i];
        buf[w + 1] = scr[2 * i + 1];
        w += 2;
      }
      _markTo[c] = w;
    }
    if (w == 0) return;
    for (var pass = 0; pass < 2; pass++) {
      for (var c = 0; c < classes; c++) {
        if (_markTo[c] == _markFrom[c]) continue;
        final r = screenRadius(GraphCanvasData.sizeClassRadii[c]);
        final gap = runRingGapAt(r);
        final paint = pass == 0
            ? (_runRingPaint..strokeWidth = 2 * (r + gap + runRingWidth))
            : (_runGapPaint..strokeWidth = 2 * (r + gap));
        canvas.drawRawPoints(
          ui.PointMode.points,
          Float32List.sublistView(buf, _markFrom[c], _markTo[c]),
          paint,
        );
      }
    }
  }

  /// Whether [node] wears its presence ring this frame: marked, and not
  /// dimmed by a search or by the hover's neighbourhood.
  bool _ringed(int node) {
    if (_data.markOf(node) == 0) return false;
    final mask = _dimMask;
    return mask == null || mask[node] != 0 || (_hoverLit && node == _hover);
  }

  /// How far past its core [node]'s ring reaches this frame (0 without
  /// one), its core being [r] on screen.
  double _ringExtentOf(int node, double r) =>
      _ringed(node) ? runRingExtent(r) : 0;

  /// Rings around the selected and the hovered node, outside the presence
  /// ring of a marked node: at most four circles.
  void _paintFocus(Canvas canvas) {
    final n = _data.nodeCount;
    final sel = selected;
    if (sel >= 0 && sel < n && _vis[sel] == 1) {
      final c = Offset(_screen[2 * sel], _screen[2 * sel + 1]);
      final core = screenRadius(_data.radiusOf(sel));
      final r = core + _ringExtentOf(sel, core);
      final color = _data.palette[_data.styles[sel]].color;
      canvas.drawCircle(
        c,
        r + 8,
        _ringPaint
          ..color = color.withValues(alpha: 0.28)
          ..strokeWidth = 5,
      );
      canvas.drawCircle(
        c,
        r + 4,
        _ringPaint
          ..color = color
          ..strokeWidth = 2,
      );
    }
    final hov = _hover;
    if (hov >= 0 && hov != sel && _vis[hov] == 1) {
      final c = Offset(_screen[2 * hov], _screen[2 * hov + 1]);
      final core = screenRadius(_data.radiusOf(hov));
      final r = core + _ringExtentOf(hov, core);
      canvas.drawCircle(
        c,
        r + 3,
        _ringPaint
          ..color = Colors.white.withValues(alpha: 0.75)
          ..strokeWidth = 1.2,
      );
    }
  }

  /// Picks which visible nodes get a label and a glyph this frame: the
  /// selected and hovered node always, then by rank up to the caps.
  /// During a search only the matches compete, whatever the zoom (row 4 of
  /// the label precedence): a dimmed node has neither label nor glyph.
  /// Pinned labels ([GraphCanvasData.labelPinned], row 5) come next,
  /// whatever the zoom, then the others if the zoom shows labels (row 6).
  /// With the hover's neighbourhood lit, up to [maxNeighbourLabels]
  /// neighbours by rank come first (row 3), then the matches and the
  /// pinned labels among the neighbourhood; nothing else.
  void _select() {
    final d = _data;
    final n = d.nodeCount;
    final vis = _vis;
    final s = scale;
    final labels = _labelNodes;
    final icons = _iconNodes;
    final hover = _hover;
    var nl = 0;
    var ni = 0;
    if (selected >= 0 && selected < n && vis[selected] == 1) {
      labels[nl++] = selected;
    }
    if (hover >= 0 && hover != selected && vis[hover] == 1) {
      labels[nl++] = hover;
    }
    _fade = labelOpacity(s, fadeEnd: fadeEnd);
    final lit = _hoverLit;
    final mask = _dimMask;
    final keep = lit ? hover : -1;
    _neighbourFrom = nl;
    if (lit) {
      // Il nodo della sosta (se il mouse è già altrove) e i suoi vicini.
      final focus = _hoverFocus;
      var taken = 0;
      bool take(int i) {
        if (vis[i] == 0 || i == selected || i == hover) return false;
        labels[nl++] = i;
        return true;
      }

      if (take(focus)) taken++;
      for (final v in d.neighboursOf(focus)) {
        if (taken >= maxNeighbourLabels || nl >= maxLabels) break;
        if (take(v)) taken++;
      }
    }
    _neighbourTo = nl;
    final matches = _matches;
    // Le fissate (riga 5) prima delle altre, quando non c'è una ricerca:
    // durante una ricerca una fissata che non corrisponde è attenuata, e le
    // altre sono già fra le corrispondenze. Col vicinato acceso vengono
    // dopo le corrispondenze, più sotto.
    final pinnedFirst = !lit && matches == null;
    _pinnedFrom = nl;
    if (pinnedFirst) nl = _takePinned(nl, mask, keep);
    _pinnedTo = nl;
    final labelsOn = lit ? matches != null : matches != null || _fade > 0;
    final ns = nodeScale * display.nodeSize;
    var iconsOn = d.maxRadius * ns >= iconMinRadius;
    if (labelsOn || iconsOn) {
      final order = d.byRank;
      for (var k = 0; k < n; k++) {
        final i = order[k];
        if (vis[i] == 0 || (mask != null && mask[i] == 0 && i != keep)) {
          continue;
        }
        if (labelsOn &&
            nl < maxLabels &&
            i != selected &&
            i != hover &&
            !(pinnedFirst && d.isLabelPinned(i)) &&
            (!lit || (matches![i] != 0 && !_isNeighbourLabel(i)))) {
          labels[nl++] = i;
        }
        if (iconsOn) {
          if (d.radiusOf(i) * ns < iconMinRadius) {
            // Se il raggio non cresce lungo il rango, sotto soglia uno,
            // sotto soglia tutti i successivi.
            if (d.sizeFollowsRank) iconsOn = false;
          } else if (ni < maxIcons) {
            icons[ni++] = i;
          }
        }
        if ((!labelsOn || nl >= maxLabels) && (!iconsOn || ni >= maxIcons)) {
          break;
        }
      }
    }
    if (lit) {
      _pinnedFrom = nl;
      nl = _takePinned(nl, mask, keep);
      _pinnedTo = nl;
    }
    _labelCount = nl;
    _iconCount = ni;
  }

  /// Adds the visible pinned labels that are not dimmed and not candidates
  /// yet to the candidates from [nl], by rank, under the cap; returns the
  /// new count.
  int _takePinned(int nl, Uint8List? mask, int keep) {
    final d = _data;
    final vis = _vis;
    final hover = _hover;
    final lit = _hoverLit;
    final matches = _matches;
    for (final i in d.pinnedByRank) {
      if (nl >= maxLabels) break;
      if (vis[i] == 0 || i == selected || i == hover) continue;
      if (mask != null && mask[i] == 0 && i != keep) continue;
      // Col vicinato acceso, i vicini e le corrispondenze sono già in lista.
      if (lit &&
          (_isNeighbourLabel(i) || (matches != null && matches[i] != 0))) {
        continue;
      }
      _labelNodes[nl++] = i;
    }
    return nl;
  }

  /// Whether [node] is already a candidate as a neighbour of the hover.
  bool _isNeighbourLabel(int node) {
    for (var k = _neighbourFrom; k < _neighbourTo; k++) {
      if (_labelNodes[k] == node) return true;
    }
    return false;
  }

  void _paintIcons(Canvas canvas) {
    final d = _data;
    final scr = _screen;
    for (var k = 0; k < _iconCount; k++) {
      final i = _iconNodes[k];
      final r = screenRadius(d.radiusOf(i));
      // Taglie a passi di 2 px: poche voci in cache, nessun relayout per
      // ogni zoom.
      final size = ((r * 1.1).clamp(8.0, 22.0) / 2).round() * 2;
      final tp = _icon(d.styles[i], size);
      tp.paint(
        canvas,
        Offset(scr[2 * i] - tp.width / 2, scr[2 * i + 1] - tp.height / 2),
      );
    }
    lastIconCount = _iconCount;
    if (d.markedNodes.isNotEmpty) _paintBadges(canvas);
  }

  /// The tone badges of the marked nodes that show their glyph this frame
  /// (a dimmed node shows none): a disc of [badgeRadiusFor] on the ring at
  /// 45° up and right, outlined 1 px in the map's colour, with the tone's
  /// glyph in it. Outlines in one batch per size class, discs in one per
  /// size class × tone, then the glyphs, cached per tone × size.
  void _paintBadges(Canvas canvas) {
    final d = _data;
    final scr = _screen;
    final tones = RunTone.values.length;
    final classes = GraphCanvasData.sizeClassRadii.length;
    final groups = classes * tones;
    final start = _badgeStart..fillRange(0, groups + 1, 0);
    final badges = GraphNodeStyle.runBadges;
    for (var k = 0; k < _iconCount; k++) {
      final i = _iconNodes[k];
      final mark = d.markOf(i);
      if (mark == 0 || badges[mark - 1] == null) continue;
      start[d.sizeClass[i] * tones + mark - 1 + 1]++;
    }
    for (var g = 0; g < groups; g++) {
      start[g + 1] += start[g];
    }
    final total = start[groups];
    if (total == 0) return;
    final fill = _badgeFill;
    for (var g = 0; g < groups; g++) {
      fill[g] = start[g];
    }
    final nodes = _badgeNodes;
    for (var k = 0; k < _iconCount; k++) {
      final i = _iconNodes[k];
      final mark = d.markOf(i);
      if (mark == 0 || badges[mark - 1] == null) continue;
      nodes[fill[d.sizeClass[i] * tones + mark - 1]++] = i;
    }
    final buf = _badgeBuf;
    for (var j = 0; j < total; j++) {
      final i = nodes[j];
      final r = screenRadius(d.radiusOf(i));
      final along = (r + runRingGapAt(r) + runRingWidth / 2) * math.sqrt1_2;
      buf[2 * j] = scr[2 * i] + along;
      buf[2 * j + 1] = scr[2 * i + 1] - along;
    }
    for (var c = 0; c < classes; c++) {
      final from = start[c * tones];
      final to = start[(c + 1) * tones];
      if (to == from) continue;
      final br = badgeRadiusFor(
        screenRadius(GraphCanvasData.sizeClassRadii[c]),
      );
      _badgePaint
        ..color = GraphNodeStyle.runBadgeInk
        ..strokeWidth = 2 * (br + 1);
      canvas.drawRawPoints(
        ui.PointMode.points,
        Float32List.sublistView(buf, 2 * from, 2 * to),
        _badgePaint,
      );
    }
    for (var g = 0; g < groups; g++) {
      if (start[g + 1] == start[g]) continue;
      final c = g ~/ tones;
      final br = badgeRadiusFor(
        screenRadius(GraphCanvasData.sizeClassRadii[c]),
      );
      _badgePaint
        ..color = badges[g % tones]!.color
        ..strokeWidth = 2 * br;
      canvas.drawRawPoints(
        ui.PointMode.points,
        Float32List.sublistView(buf, 2 * start[g], 2 * start[g + 1]),
        _badgePaint,
      );
    }
    for (var j = 0; j < total; j++) {
      final i = nodes[j];
      final br = badgeRadiusFor(screenRadius(d.radiusOf(i)));
      final tp = _badgeGlyph(d.markOf(i) - 1, (br * 1.5).round().clamp(6, 11));
      tp.paint(
        canvas,
        Offset(buf[2 * j] - tp.width / 2, buf[2 * j + 1] - tp.height / 2),
      );
    }
    lastBadgeCount = total;
  }

  /// The glyph of the badge of tone [tone] at font size [size].
  TextPainter _badgeGlyph(int tone, int size) {
    return _badgeGlyphs.putIfAbsent(tone * 64 + size, () {
      final icon = GraphNodeStyle.runBadges[tone]!.icon;
      return TextPainter(
        text: TextSpan(
          text: String.fromCharCode(icon.codePoint),
          style: TextStyle(
            fontFamily: icon.fontFamily,
            package: icon.fontPackage,
            fontSize: size.toDouble(),
            height: 1,
            color: GraphNodeStyle.runBadgeInk,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
    });
  }

  /// Draws the chosen labels by their nodes where [placeLabels] puts them:
  /// focus labels first, under their node, always; then hubs, under their
  /// node or above, right or left of it inside the view and out of the
  /// insets, or not at all.
  void _paintLabels(Canvas canvas, Size size) {
    final d = _data;
    final scr = _screen;
    // Le corrispondenze di una ricerca si leggono piene a ogni zoom.
    final step = _matches != null ? _fadeSteps : _stepOf(_fade);
    final budget = labelLayoutBudget;
    var layouts = 0;
    var waiting = false;
    var count = 0;
    var focusCount = 0;
    for (var k = 0; k < _labelCount; k++) {
      final i = _labelNodes[k];
      final sel = i == selected;
      final hov = i == hovered;
      final focus = sel || hov;
      // I vicini dell'hover e le fissate sono pieni a ogni zoom, ma prima
      // di impaginare si prendono la variante già in cache più vicina.
      final neighbour =
          !focus &&
          ((k >= _neighbourFrom && k < _neighbourTo) ||
              (k >= _pinnedFrom && k < _pinnedTo));
      final variant = hov
          ? (sel ? _hoverSelectedVariant : _hoverVariant)
          : sel
          ? _selectedVariant
          : neighbour
          ? _fadeSteps - 1
          : step - 1;
      var tp = _cachedLabel(i, variant);
      if (tp == null && neighbour) tp = _nearestCachedStep(i, variant);
      if (tp == null) {
        if (focus) {
          tp = _layoutLabel(i, variant);
        } else if (budget <= 0 || layouts < budget) {
          tp = _layoutLabel(i, variant);
          layouts++;
        } else {
          // Budget finito: il passo più vicino già in cache (stessa
          // misura, altra opacità), o l'etichetta aspetta un frame.
          waiting = true;
          tp = _nearestCachedStep(i, variant);
          if (tp == null) continue;
        }
      }
      // Le etichette a fuoco sono le prime e non saltano mai.
      final c = count++;
      if (focus) focusCount = count;
      _candNodes[c] = i;
      _candPainters[c] = tp;
      _candCentres[2 * c] = scr[2 * i];
      _candCentres[2 * c + 1] = scr[2 * i + 1];
      // Sotto l'anello di presenza, se il nodo ce l'ha.
      final r = screenRadius(d.radiusOf(i));
      _candRadii[c] = r + _ringExtentOf(i, r);
      _candSizes[2 * c] = tp.width;
      _candSizes[2 * c + 1] = tp.height;
    }
    final boxes = _labelBoxes;
    final placed = placeLabels(
      count: count,
      centres: _candCentres,
      radii: _candRadii,
      sizes: _candSizes,
      focus: focusCount,
      viewport: size,
      insets: viewInsets,
      boxes: boxes,
      placed: _candPlaced,
    );
    for (var k = 0; k < placed; k++) {
      final c = _candPlaced[k];
      _placedNodes[k] = _candNodes[c];
      final painter = _candPainters[c]!;
      assert(() {
        _debugPlacedAlphas[k] = (painter.text! as TextSpan).style!.color!.a;
        return true;
      }());
      painter.paint(canvas, Offset(boxes[4 * k], boxes[4 * k + 1]));
    }
    // Nessun riferimento ai painter oltre il frame: la cache li può buttare.
    _candPainters.fillRange(0, count, null);
    lastLabelCount = placed;
    _placedCount = placed;
    lastLabelLayouts = layouts;
    if (waiting) _repaintAfterFrame();
  }

  /// Asks for one more paint once this frame is done, for the labels that
  /// waited for their layout; one request at a time.
  void _repaintAfterFrame() {
    if (_repaintRequested || _disposed) return;
    _repaintRequested = true;
    final schedule =
        postFrame ??
        (callback) =>
            SchedulerBinding.instance.addPostFrameCallback((_) => callback());
    schedule(() {
      _repaintRequested = false;
      repaint();
    });
  }

  static bool _collides(
    Float32List boxes,
    int count,
    double x0,
    double y0,
    double x1,
    double y1,
  ) {
    for (var k = 0; k < count; k++) {
      final b = 4 * k;
      if (x0 < boxes[b + 2] &&
          x1 > boxes[b] &&
          y0 < boxes[b + 3] &&
          y1 > boxes[b + 1]) {
        return true;
      }
    }
    return false;
  }

  /// The painter of [node]'s label, from the cache or laid out now (see
  /// [_layoutLabel]); used by the fit, whose measures are not budgeted.
  TextPainter _label(int node, int variant) =>
      _cachedLabel(node, variant) ?? _layoutLabel(node, variant);

  /// [node]'s painter for [variant] if the cache has it (it becomes the
  /// most recently used).
  TextPainter? _cachedLabel(int node, int variant) {
    final key = node * 8 + variant;
    final hit = _labels.remove(key);
    if (hit != null) _labels[key] = hit;
    return hit;
  }

  /// The cached fade step of [node] nearest to [step], if any.
  TextPainter? _nearestCachedStep(int node, int step) {
    final steps = _fadeSteps;
    if (step >= steps) return null;
    for (var d = 1; d < steps; d++) {
      final below = step - d;
      if (below >= 0 && _labels.containsKey(node * 8 + below)) {
        return _cachedLabel(node, below);
      }
      final above = step + d;
      if (above < steps && _labels.containsKey(node * 8 + above)) {
        return _cachedLabel(node, above);
      }
    }
    return null;
  }

  /// Lays out [node]'s label: variants 0..[labelFadeSteps]-1 are the fade
  /// steps, then the bold one of the selected node, the whole one of the
  /// hovered node and the whole bold one. Least recently used goes first.
  TextPainter _layoutLabel(int node, int variant) {
    final emphasis =
        variant == _selectedVariant || variant == _hoverSelectedVariant;
    final whole = variant >= _hoverVariant;
    final tp = labelPainter(
      _data.labels[node],
      alpha: emphasis
          ? 1.0
          : whole
          ? labelAlpha
          : _alphaOfStep(variant),
      emphasis: emphasis,
      whole: whole,
    );
    _labels[node * 8 + variant] = tp;
    while (_labels.length > labelCacheCapacity) {
      _labels.remove(_labels.keys.first)!.dispose();
    }
    return tp;
  }

  /// A label laid out the way the scene draws it: white at [alpha], bold
  /// when [emphasis], one line up to [labelMaxWidth], or up to
  /// [hoverLabelMaxLines] centred lines up to [hoverLabelMaxWidth] when
  /// [whole]. The bench times it.
  static TextPainter labelPainter(
    String text, {
    required double alpha,
    bool emphasis = false,
    bool whole = false,
  }) => TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        color: Colors.white.withValues(alpha: alpha),
        fontFamily: 'monospace',
        fontSize: labelFontSize,
        fontWeight: emphasis ? FontWeight.w700 : FontWeight.w400,
        height: 1.15,
      ),
    ),
    textDirection: TextDirection.ltr,
    textAlign: whole ? TextAlign.center : TextAlign.start,
    textWidthBasis: whole ? TextWidthBasis.longestLine : TextWidthBasis.parent,
    maxLines: whole ? hoverLabelMaxLines : 1,
    ellipsis: '…',
  )..layout(maxWidth: whole ? hoverLabelMaxWidth : labelMaxWidth);

  TextPainter _icon(int style, int size) {
    return _icons.putIfAbsent(style * 64 + size, () {
      final s = _data.palette[style];
      return TextPainter(
        text: TextSpan(
          text: String.fromCharCode(s.icon.codePoint),
          style: TextStyle(
            fontFamily: s.icon.fontFamily,
            package: s.icon.fontPackage,
            fontSize: size.toDouble(),
            height: 1,
            color: s.color,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
    });
  }

  /// How many times [semantics] ran: each run walks the whole graph.
  @visibleForTesting
  int debugSemanticsBuilds = 0;

  /// The scales the last computed fit of a small graph tried, with the
  /// labels [placeLabels] placed at each.
  @visibleForTesting
  List<(double, int)> get debugFitTried => List.unmodifiable(_fitTried);

  /// Label painters held right now (bounded by [labelCacheCapacity]).
  @visibleForTesting
  int get debugLabelCacheSize => _labels.length;

  /// The nodes the last paint chose to label, in precedence order, before
  /// the overlap check placed them.
  @visibleForTesting
  List<int> get debugLabelCandidates => [
    for (var k = 0; k < _labelCount; k++) _labelNodes[k],
  ];

  /// The opacity of each label the last paint drew, in the order of
  /// [debugPlacedLabels]; recorded in debug builds only.
  @visibleForTesting
  List<double> get debugPlacedLabelAlphas => [
    for (var k = 0; k < _placedCount; k++) _debugPlacedAlphas[k],
  ];

  final Float32List _debugPlacedAlphas = Float32List(maxLabels);

  /// The labels the last paint drew, in drawing order: node and box.
  @visibleForTesting
  List<(int, Rect)> get debugPlacedLabels => [
    for (var k = 0; k < _placedCount; k++)
      (
        _placedNodes[k],
        Rect.fromLTRB(
          _labelBoxes[4 * k],
          _labelBoxes[4 * k + 1],
          _labelBoxes[4 * k + 2],
          _labelBoxes[4 * k + 3],
        ),
      ),
  ];

  void _clearLabels() {
    for (final tp in _labels.values) {
      tp.dispose();
    }
    _labels.clear();
  }

  void _clearIcons() {
    for (final tp in _icons.values) {
      tp.dispose();
    }
    _icons.clear();
  }

  @override
  void dispose() {
    _disposed = true;
    _clearLabels();
    _clearIcons();
    for (final tp in _badgeGlyphs.values) {
      tp.dispose();
    }
    _badgeGlyphs.clear();
    super.dispose();
  }
}

/// Paints a [GraphScene]. Repaints whenever the scene says so (per frame,
/// through `CustomPainter(repaint:)`), and rebuilds its semantics when the
/// widget hands it a new [version].
class GraphCanvasPainter extends CustomPainter {
  GraphCanvasPainter(this.scene, {this.version = 0}) : super(repaint: scene);

  final GraphScene scene;

  /// Bumped by the canvas when what is labelled may have changed (data,
  /// filter, selection).
  final int version;

  @override
  void paint(Canvas canvas, Size size) => scene.paint(canvas, size);

  @override
  bool shouldRepaint(GraphCanvasPainter oldDelegate) =>
      !identical(oldDelegate.scene, scene) || oldDelegate.version != version;

  @override
  SemanticsBuilderCallback get semanticsBuilder => scene.semantics;

  @override
  bool shouldRebuildSemantics(GraphCanvasPainter oldDelegate) =>
      shouldRepaint(oldDelegate);
}

/// A [CustomPaint] for a [GraphCanvasPainter] whose node semantics also
/// carry their custom actions ([GraphScene.semanticActionsOf]).
/// [RenderCustomPaint] drops `customSemanticsActions` from the properties
/// of a [CustomPainterSemantics], so its render object builds the nodes'
/// semantics itself: each node written once per rebuild, actions included,
/// so one that did not change is not sent to the engine again (on Linux
/// the semantics tree is always on).
class GraphPaint extends CustomPaint {
  const GraphPaint({
    super.key,
    required GraphCanvasPainter super.painter,
    super.size,
    super.isComplex,
    super.willChange,
  });

  @override
  RenderCustomPaint createRenderObject(BuildContext context) =>
      _RenderGraphPaint(
        painter: painter,
        preferredSize: size,
        isComplex: isComplex,
        willChange: willChange,
      );
}

class _RenderGraphPaint extends RenderCustomPaint {
  _RenderGraphPaint({
    super.painter,
    super.preferredSize,
    super.isComplex,
    super.willChange,
  });

  // La semantica dei nodi del grafo, per chiave, con le azioni
  // personalizzate scritte l'ultima volta.
  Map<Key, (SemanticsNode, _NodeActions)> _nodes = {};

  @override
  void assembleSemanticsNode(
    SemanticsNode node,
    SemanticsConfiguration config,
    Iterable<SemanticsNode> children,
  ) {
    final p = painter;
    if (p is! GraphCanvasPainter) {
      super.assembleSemanticsNode(node, config, children);
      return;
    }
    // Non RenderCustomPaint: scriverebbe ogni nodo senza le sue azioni, e
    // riscriverle dopo lo segnerebbe cambiato a ogni ricostruzione.
    node.updateWith(
      config: config,
      childrenInInversePaintOrder: [
        ..._nodeSemantics(p.scene.semantics(size)),
        ...children,
      ],
    );
  }

  /// One semantics node per entry of [described], reused by key and
  /// written once: an entry that did not change leaves its node clean.
  List<SemanticsNode> _nodeSemantics(List<CustomPainterSemantics> described) {
    final next = <Key, (SemanticsNode, _NodeActions)>{};
    final out = <SemanticsNode>[];
    for (final s in described) {
      final key = s.key!;
      final old = _nodes[key];
      final child = old?.$1 ?? SemanticsNode(key: key);
      final box = old?.$2 ?? _NodeActions();
      final config = GraphScene._semanticsConfigOf(s.properties);
      final stable = box.update(s.properties.customSemanticsActions);
      if (stable != null) config.customSemanticsActions = stable;
      child
        ..updateWith(config: config)
        ..rect = s.rect
        ..transform = s.transform
        ..tags = s.tags;
      next[key] = (child, box);
      out.add(child);
    }
    _nodes = next;
    return out;
  }

  @override
  void clearSemantics() {
    super.clearSemantics();
    _nodes = {};
  }
}

/// The custom actions of one graph node across rebuilds.
///
/// Since Flutter 3.50 a [SemanticsNode] compares its custom actions with
/// `mapEquals`, callbacks included: the fresh closures of every rebuild
/// would mark every node with actions as changed and resend it to the
/// engine. The node gets instead a [stable] map, rebuilt only when the
/// list of actions changes (so a node whose actions change is still
/// resent), whose callbacks call the latest ones.
class _NodeActions {
  List<CustomSemanticsAction> _actions = const [];
  Map<CustomSemanticsAction, VoidCallback> _latest = const {};
  Map<CustomSemanticsAction, VoidCallback>? _stable;

  /// Records [latest] and returns the map to write on the node, or null
  /// when the node has no custom action.
  Map<CustomSemanticsAction, VoidCallback>? update(
    Map<CustomSemanticsAction, VoidCallback>? latest,
  ) {
    if (latest == null || latest.isEmpty) {
      _actions = const [];
      _latest = const {};
      return _stable = null;
    }
    _latest = latest;
    final actions = latest.keys.toList(growable: false);
    if (_stable == null || !listEquals(_actions, actions)) {
      _actions = actions;
      _stable = {for (final a in actions) a: () => _latest[a]?.call()};
    }
    return _stable;
  }
}
