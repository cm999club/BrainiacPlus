import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../cosmic/cosmic_backdrop.dart';
import 'brainiac_figure.dart';
import 'brainiac_guide.dart';

/// What the overlay saves instead of a spot when she stands beside the
/// composer.
const kBrainiacDockedSpot = 'dock';

/// How close to her place beside the composer a drop has to land, in
/// pixels, to put her back there.
const double kBrainiacDockSnap = 56;

/// The chat's composer, a place Brainiac can stand beside: a
/// [BrainiacOverlay] with `dockable` on the same page puts her feet on its
/// bottom edge, in the strip to its left, the way a person stands beside a
/// counter. It only marks its child: nothing changes on screen.
class BrainiacDockTarget extends StatefulWidget {
  const BrainiacDockTarget({super.key, required this.child});

  final Widget child;

  /// The composers on screen now, newest last.
  static final List<BrainiacDockTargetState> live = [];

  /// Bumped when a composer appears, goes or moves.
  static final ValueNotifier<int> changes = ValueNotifier(0);

  @override
  State<BrainiacDockTarget> createState() => BrainiacDockTargetState();
}

class BrainiacDockTargetState extends State<BrainiacDockTarget> {
  /// The page this composer sits on: Brainiac docks only on her own page,
  /// never on the dashboard's composer left mounted under a project.
  ModalRoute<Object?>? route;
  Rect? _last;

  @override
  void initState() {
    super.initState();
    BrainiacDockTarget.live.add(this);
  }

  @override
  void dispose() {
    BrainiacDockTarget.live.remove(this);
    BrainiacDockTarget.changes.value++;
    super.dispose();
  }

  /// Where the composer is on screen, if it is laid out.
  Rect? get globalRect {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  Widget build(BuildContext context) {
    route = ModalRoute.of(context);
    // After layout: tell Brainiac when the composer moved (a resize, the
    // chat column dragged), so her feet follow its edge.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final now = globalRect;
      if (now != _last) {
        _last = now;
        BrainiacDockTarget.changes.value++;
      }
    });
    return widget.child;
  }
}

/// Brainiac free over a page instead of inside a tile: she floats where she
/// was left, flies slowly around that spot, can be dragged anywhere and
/// lands softly inside the area; every new [line] shows in a bubble for as
/// long as it takes to read it. Used by the Core on the dashboard and by
/// the project page; each keeps its own spot under [prefsKey].
///
/// With [dockable] and a [BrainiacDockTarget] on the same page she starts
/// beside the composer, feet on its bottom edge, and stays there still
/// (only her own breath moves her); dragged away she is free, dropped back
/// near that place she docks again.
class BrainiacOverlay extends StatefulWidget {
  const BrainiacOverlay({
    super.key,
    required this.prefsKey,
    required this.pose,
    required this.mood,
    required this.line,
    required this.semanticLabel,
    this.level = 0,
    this.onTap,
    this.motion,
    this.figureHeight = 150,
    this.defaultSpot = const Offset(0.94, 0.78),
    this.dockable = false,
    this.figureKey = const ValueKey('brainiac-overlay'),
    this.bubbleKey = const ValueKey('brainiac-overlay-bubble'),
  });

  /// Where her spot is saved, as fractions of the area (0..1 on each axis),
  /// or [kBrainiacDockedSpot].
  final String prefsKey;
  final BrainiacPose pose;
  final BrainiacMood mood;
  final String line;
  final double level;
  final String semanticLabel;
  final VoidCallback? onTap;

  /// False stills her whatever the app says (power save).
  final bool? motion;
  final double figureHeight;

  /// Her free spot when nothing is saved, and when there is no composer to
  /// stand beside.
  final Offset defaultSpot;

  /// She may stand beside the page's composer (see [BrainiacDockTarget]).
  final bool dockable;
  final Key figureKey;
  final Key bubbleKey;

  @override
  State<BrainiacOverlay> createState() => _BrainiacOverlayState();
}

class _BrainiacOverlayState extends State<BrainiacOverlay>
    with TickerProviderStateMixin {
  late Offset _spot = widget.defaultSpot;

  /// Beside the composer rather than on [_spot].
  late bool _docked = widget.dockable;

  /// The composer she stands beside, in this area's coordinates.
  Rect? _dock;

  /// While dragging, the finger's offset in pixels on top of her place.
  Offset? _drag;

  /// The slow flight around her spot: one figure-eight every 24 s.
  late final AnimationController _flight = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 24),
  );

  /// The landing after a drag: [_settleFrom] (where she was let go, from
  /// her new place) shrinks to nothing with a soft overshoot.
  late final AnimationController _landing = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );
  Offset _settleFrom = Offset.zero;

  Timer? _bubbleTimer;
  bool _bubble = false;
  bool _hover = false;

  @override
  void initState() {
    super.initState();
    _loadSpot();
    if (widget.dockable) {
      BrainiacDockTarget.changes.addListener(_scheduleMeasure);
      _scheduleMeasure();
    }
    // She greets with her line when she appears.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _say(widget.line);
    });
  }

  @override
  void didUpdateWidget(BrainiacOverlay old) {
    super.didUpdateWidget(old);
    if (old.line != widget.line) _say(widget.line);
  }

  Future<void> _loadSpot() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(widget.prefsKey);
    if (saved == null || !mounted) return;
    if (saved.length == 1 && saved.first == kBrainiacDockedSpot) {
      setState(() => _docked = widget.dockable);
      return;
    }
    if (saved.length != 2) return;
    final x = double.tryParse(saved[0]);
    final y = double.tryParse(saved[1]);
    if (x == null || y == null) return;
    setState(() {
      _spot = Offset(x.clamp(0, 1), y.clamp(0, 1));
      _docked = false;
    });
  }

  Future<void> _saveSpot() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      widget.prefsKey,
      _docked
          ? const [kBrainiacDockedSpot]
          : [_spot.dx.toStringAsFixed(4), _spot.dy.toStringAsFixed(4)],
    );
  }

  bool _measureQueued = false;

  void _scheduleMeasure() {
    if (_measureQueued) return;
    _measureQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureQueued = false;
      _measureDock();
    });
  }

  /// Finds the composer on this page and keeps its rect in this area's
  /// coordinates.
  void _measureDock() {
    if (!mounted) return;
    final me = context.findRenderObject();
    if (me is! RenderBox || !me.attached || !me.hasSize) return;
    final route = ModalRoute.of(context);
    final area = Offset.zero & me.size;
    Rect? found;
    for (final target in BrainiacDockTarget.live.reversed) {
      if (!target.mounted || target.route != route) continue;
      final g = target.globalRect;
      if (g == null) continue;
      final r = me.globalToLocal(g.topLeft) & g.size;
      if (r.overlaps(area)) {
        found = r;
        break;
      }
    }
    if (found != _dock) setState(() => _dock = found);
  }

  bool get _moving => widget.motion != false && cosmicMotion(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_moving) {
      if (!_flight.isAnimating) _flight.repeat();
    } else {
      _flight.stop();
    }
  }

  void _say(String line) {
    _bubbleTimer?.cancel();
    setState(() => _bubble = true);
    _bubbleTimer = Timer(
      brainiacSpeakTime(line) + const Duration(seconds: 2),
      () {
        if (mounted) setState(() => _bubble = false);
      },
    );
  }

  @override
  void dispose() {
    BrainiacDockTarget.changes.removeListener(_scheduleMeasure);
    _bubbleTimer?.cancel();
    _flight.dispose();
    _landing.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        // A new size moves the composer too.
        if (widget.dockable) _scheduleMeasure();
        // Smaller on a narrow area, where she would cover the content.
        final h = box.maxWidth < 700
            ? widget.figureHeight * 0.7
            : widget.figureHeight;
        final figureW = h * kBrainiacStandingAspect * 1.5;
        final freeW = math.max(0.0, box.maxWidth - figureW);
        final freeH = math.max(0.0, box.maxHeight - h);
        final geometry = _Geometry(
          freeW: freeW,
          freeH: freeH,
          dockAt: _dockPlace(h, figureW, freeW, freeH),
        );
        return AnimatedBuilder(
          animation: Listenable.merge([_flight, _landing]),
          builder: (context, _) {
            final docked = _docked && geometry.dockAt != null;
            // A slow figure-eight of ±18 × 12 px: she flies, she does not
            // wander off. Still while dragged or held, and beside the
            // composer, where her feet stay on its edge.
            final a = _flight.value * 2 * math.pi;
            final fly = docked || _drag != null || _hover || !_moving
                ? Offset.zero
                : Offset(18 * math.sin(a), 12 * math.sin(2 * a));
            final settle = _landing.isAnimating
                ? _settleFrom *
                      (1 - Curves.easeOutBack.transform(_landing.value))
                : Offset.zero;
            final base = docked
                ? geometry.dockAt!
                : Offset(_spot.dx * freeW, _spot.dy * freeH);
            final at = base + (_drag ?? Offset.zero) + settle + fly;
            final left = at.dx.clamp(0.0, freeW);
            final top = at.dy.clamp(0.0, freeH);
            return Stack(
              clipBehavior: Clip.none,
              children: [
                if (_bubble || _hover)
                  _bubbleAt(
                    box: box,
                    left: left,
                    top: top,
                    h: h,
                    figureW: figureW,
                    docked: docked && _drag == null,
                  ),
                Positioned(
                  left: left,
                  top: top,
                  child: Semantics(
                    button: true,
                    label: widget.semanticLabel,
                    child: MouseRegion(
                      cursor: _drag != null
                          ? SystemMouseCursors.grabbing
                          : SystemMouseCursors.click,
                      onEnter: (_) => setState(() => _hover = true),
                      onExit: (_) => setState(() => _hover = false),
                      child: GestureDetector(
                        key: widget.figureKey,
                        // Counted from the press, not from where the drag
                        // was recognised: she stays under the pointer
                        // instead of lagging it by the slop.
                        dragStartBehavior: DragStartBehavior.down,
                        onTap: () {
                          _say(widget.line);
                          widget.onTap?.call();
                        },
                        onPanStart: (_) {
                          _landing.stop();
                          setState(() {
                            _settleFrom = Offset.zero;
                            _drag = Offset.zero;
                          });
                        },
                        onPanUpdate: (d) =>
                            setState(() => _drag = _drag! + d.delta),
                        onPanEnd: (_) => _land(geometry),
                        child: BrainiacFigure(
                          pose: widget.pose,
                          mood: widget.mood,
                          level: widget.level,
                          height: h,
                          utterance: widget.line,
                          restAfter: const Duration(minutes: 2),
                          motion: widget.motion,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// Her top-left beside the composer, feet level with its bottom edge
  /// where the microphone sits, close to its left end so she stays with
  /// the chat she speaks for (not out over a sidebar). When the strip to
  /// its left is too thin for her (a half screen, a narrow window) she
  /// stands on the composer's top edge at its left end instead of over its
  /// buttons. Null without a composer to stand by.
  Offset? _dockPlace(double h, double figureW, double freeW, double freeH) {
    final dock = _dock;
    if (!widget.dockable || dock == null) return null;
    if (_perchedOnTop(figureW)) {
      return Offset(
        (dock.left + 6).clamp(0.0, freeW),
        (dock.top - h + 4).clamp(0.0, freeH),
      );
    }
    final x = (dock.left - figureW).clamp(0.0, freeW);
    // The frames end at her soles (555 of 560 px): the box bottom is the
    // floor she stands on.
    final y = (dock.bottom - h).clamp(0.0, freeH);
    return Offset(x, y);
  }

  /// No room beside the composer: she stands on it.
  bool _perchedOnTop(double figureW) {
    final dock = _dock;
    return dock != null && dock.left < figureW * 0.75;
  }

  /// Her bubble. Beside the composer it opens to her right but ends above
  /// the composer, so it never covers what the person is typing; free, it
  /// opens toward the middle of the area at her face.
  Widget _bubbleAt({
    required BoxConstraints box,
    required double left,
    required double top,
    required double h,
    required double figureW,
    required bool docked,
  }) {
    final dock = _dock;
    if (docked && dock != null && _perchedOnTop(figureW)) {
      // On the composer: the bubble at her face, to her right, above the
      // field.
      return Positioned(
        left: left + figureW * 0.72,
        bottom: math.max(0, box.maxHeight - top - h * 0.45),
        child: IgnorePointer(
          child: BrainiacBubble(
            key: widget.bubbleKey,
            text: widget.line,
            maxWidth: 260,
            tail: AxisDirection.left,
          ),
        ),
      );
    }
    if (docked && dock != null) {
      return Positioned(
        left: left + figureW * 0.72,
        bottom: math.max(0, box.maxHeight - dock.top + 6),
        child: IgnorePointer(
          child: BrainiacBubble(
            key: widget.bubbleKey,
            text: widget.line,
            maxWidth: 260,
            tail: AxisDirection.left,
          ),
        ),
      );
    }
    final opensLeft = !_docked && _spot.dx > 0.5;
    return Positioned(
      left: opensLeft ? null : left + figureW * 0.8,
      right: opensLeft ? box.maxWidth - left - figureW * 0.2 : null,
      top: math.max(0, top + h * 0.05),
      child: IgnorePointer(
        child: BrainiacBubble(
          key: widget.bubbleKey,
          text: widget.line,
          maxWidth: 240,
          tail: opensLeft ? AxisDirection.right : AxisDirection.left,
        ),
      ),
    );
  }

  /// After a drag she lands where she was let go, kept inside the area,
  /// with a soft overshoot; let go near her place beside the composer, she
  /// steps back there.
  void _land(_Geometry g) {
    final drag = _drag ?? Offset.zero;
    final wasDocked = _docked && g.dockAt != null;
    final from = wasDocked
        ? g.dockAt!
        : Offset(_spot.dx * g.freeW, _spot.dy * g.freeH);
    final droppedAt = from + drag;
    final dockAt = g.dockAt;
    final Offset to;
    if (dockAt != null && (droppedAt - dockAt).distance <= kBrainiacDockSnap) {
      _docked = true;
      to = dockAt;
    } else {
      _docked = false;
      _spot = Offset(
        g.freeW == 0 ? _spot.dx : (droppedAt.dx / g.freeW).clamp(0.0, 1.0),
        g.freeH == 0 ? _spot.dy : (droppedAt.dy / g.freeH).clamp(0.0, 1.0),
      );
      to = Offset(_spot.dx * g.freeW, _spot.dy * g.freeH);
    }
    setState(() {
      _drag = null;
      _settleFrom = _moving ? droppedAt - to : Offset.zero;
    });
    _saveSpot();
    if (_moving) _landing.forward(from: 0);
  }
}

/// The room she has in the area, measured once per layout.
class _Geometry {
  const _Geometry({
    required this.freeW,
    required this.freeH,
    required this.dockAt,
  });

  final double freeW;
  final double freeH;
  final Offset? dockAt;
}
