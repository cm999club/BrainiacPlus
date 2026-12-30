import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/hud/hud_theme.dart';
import 'tiled_layout.dart';

/// What the area draws for one panel id.
class TiledPanelSpec {
  /// The panel's own content.
  final WidgetBuilder builder;

  /// A title bar for panels that have none of their own (the ones that used
  /// to live only in a floating window). Null: the content brings its own
  /// header, and the frame only adds the handles and the move grip.
  final String? title;
  final IconData? icon;
  final Color? iconColor;

  /// Drawn in place of [icon] when given: a product's own logo.
  final Widget? leading;

  /// Title-bar actions, right of the title.
  final List<Widget> actions;

  /// For a panel without our title bar: an X by the move grip, named
  /// [closeLabel]. Null: none.
  final VoidCallback? onClose;
  final String closeLabel;

  const TiledPanelSpec({
    required this.builder,
    this.title,
    this.icon,
    this.iconColor,
    this.leading,
    this.actions = const [],
    this.onClose,
    this.closeLabel = '',
  });
}

/// Words the frame shows, from the page's localizations.
class TiledPanelLabels {
  final String move;
  final String resize;

  /// «Stacca in primo piano» and its way back, «Riaggancia».
  final String lift;
  final String dock;
  const TiledPanelLabels({
    required this.move,
    required this.resize,
    this.lift = '',
    this.dock = '',
  });
}

/// The project page as panels (spec 2026-12-16-project-layout-custom-panels,
/// §1). Draws [layout] scaled to the space it gets; every panel has a grab
/// handle at the middle of each side, shown while the pointer is on that
/// side, and a move grip at the top. The geometry is [TiledLayout]'s:
/// pinned panels never overlap, a resize stops at the neighbour.
///
/// While a drag runs the area keeps its own copy; [onChanged] gets the
/// layout when the drag ends, in this area's pixels.
class TiledPanelArea extends StatefulWidget {
  final TiledLayout layout;
  final Map<String, TiledPanelSpec> specs;
  final ValueChanged<TiledLayout> onChanged;
  final TiledPanelLabels labels;

  /// «+ Aggiungi scheda» in the biggest empty space of the page: called
  /// with that rectangle and the area it is measured in. Null = no spot.
  final void Function(PanelRect rect, Size area)? onAdd;

  /// The spot's words: a label and a line under it.
  final String addLabel, addHint;

  /// A panel brought back from the foreground found no room in the page: it
  /// stays where it is, on top, and the page says so. Null: no word.
  final VoidCallback? onNoRoom;

  const TiledPanelArea({
    super.key,
    required this.layout,
    required this.specs,
    required this.onChanged,
    required this.labels,
    this.onAdd,
    this.addLabel = '',
    this.addHint = '',
    this.onNoRoom,
  });

  @override
  State<TiledPanelArea> createState() => _TiledPanelAreaState();
}

class _TiledPanelAreaState extends State<TiledPanelArea> {
  /// The layout being dragged, in this area's pixels; null when idle.
  TiledLayout? _live;

  /// The panel being dragged and its rectangle when the drag began.
  String? _dragId;
  PanelRect? _from;
  Offset _total = Offset.zero;

  void _begin(TiledLayout shown, String id) {
    setState(() {
      _live = shown.raised(id);
      _dragId = id;
      _from = shown.panel(id)?.rect;
      _total = Offset.zero;
    });
  }

  void _update(Offset delta, PanelEdge? edge) {
    final live = _live, id = _dragId, from = _from;
    if (live == null || id == null || from == null) return;
    _total += delta;
    setState(() {
      _live = edge == null
          ? live.moved(id, from, _total)
          : live.resized(
              id,
              edge,
              from,
              edge == PanelEdge.left || edge == PanelEdge.right
                  ? _total.dx
                  : _total.dy,
            );
    });
  }

  void _end() {
    final live = _live;
    setState(() {
      _live = null;
      _dragId = null;
      _from = null;
    });
    if (live != null) widget.onChanged(live);
  }

  /// One keyboard step: Alt+arrow moves, Alt+Shift+arrow resizes from the
  /// right or bottom edge.
  void _nudge(TiledLayout shown, String id, Offset step, {required bool size}) {
    final from = shown.panel(id)?.rect;
    if (from == null) return;
    final next = !size
        ? shown.moved(id, from, step)
        : step.dx != 0
        ? shown.resized(id, PanelEdge.right, from, step.dx)
        : shown.resized(id, PanelEdge.bottom, from, step.dy);
    if (!identical(next, shown)) widget.onChanged(next);
  }

  /// «Stacca in primo piano»: [id] leaves the tiling where it is and stays
  /// on top of the others, free to move over them; its old place stays
  /// empty, so a neighbour can grow into it. «Riaggancia» pins it back:
  /// where it is if that space is free, else in the first free spot of its
  /// size; with no room at all it stays on top ([TiledPanelArea.onNoRoom]).
  void _toggleLift(TiledLayout shown, String id) {
    final p = shown.panel(id);
    if (p == null) return;
    if (p.pinned) {
      widget.onChanged(shown.floated(id));
      return;
    }
    final back = shown.pinnedBack(id);
    if (back == null) {
      widget.onNoRoom?.call();
      return;
    }
    widget.onChanged(back);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final area = Size(box.maxWidth, box.maxHeight);
        final shown = _live ?? widget.layout.scaledTo(area);
        // Only while nothing is dragged: the spot would chase the pointer.
        final free = _live == null && widget.onAdd != null
            ? shown.largestFree()
            : null;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            if (free != null)
              Positioned(
                key: const ValueKey('tile-add'),
                left: free.x,
                top: free.y,
                width: free.w,
                height: free.h,
                child: PanelAddSpot(
                  label: widget.addLabel,
                  hint: widget.addHint,
                  onTap: () => widget.onAdd!(free, area),
                ),
              ),
            // Pinned panels first: a panel in the foreground stays above
            // every pinned one, also one added to the page after it.
            for (final p in [
              ...shown.panels.where((p) => p.pinned),
              ...shown.panels.where((p) => !p.pinned),
            ])
              if (widget.specs[p.id] case final spec?)
                Positioned(
                  key: ValueKey('tile-${p.id}'),
                  left: p.rect.x,
                  top: p.rect.y,
                  width: p.rect.w,
                  height: p.rect.h,
                  child: _PanelFrame(
                    spec: spec,
                    floating: !p.pinned,
                    dragging: _dragId == p.id,
                    size: '${p.rect.w.round()}×${p.rect.h.round()}',
                    labels: widget.labels,
                    onBegin: () => _begin(shown, p.id),
                    onUpdate: _update,
                    onEnd: _end,
                    onNudge: (step, {required size}) =>
                        _nudge(shown, p.id, step, size: size),
                    onLift: widget.labels.lift.isEmpty
                        ? null
                        : () => _toggleLift(shown, p.id),
                    id: p.id,
                  ),
                ),
          ],
        );
      },
    );
  }
}

class _PanelFrame extends StatefulWidget {
  final String id;
  final TiledPanelSpec spec;
  final bool floating;
  final bool dragging;
  final String size;
  final TiledPanelLabels labels;
  final VoidCallback onBegin;
  final void Function(Offset delta, PanelEdge? edge) onUpdate;
  final VoidCallback onEnd;
  final void Function(Offset step, {required bool size}) onNudge;

  /// «Stacca in primo piano» / «Riaggancia»; null: not offered.
  final VoidCallback? onLift;

  const _PanelFrame({
    required this.id,
    required this.spec,
    required this.floating,
    required this.dragging,
    required this.size,
    required this.labels,
    required this.onBegin,
    required this.onUpdate,
    required this.onEnd,
    required this.onNudge,
    this.onLift,
  });

  @override
  State<_PanelFrame> createState() => _PanelFrameState();
}

class _PanelFrameState extends State<_PanelFrame> {
  bool _hover = false;
  bool _gripFocused = false;

  /// The width of the strip on each side where the handle shows.
  static const _edge = 10.0;

  @override
  Widget build(BuildContext context) {
    final spec = widget.spec;
    Widget body = spec.builder(context);
    if (spec.title != null) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _titleBar(spec),
          Expanded(child: body),
        ],
      );
      body = DecoratedBox(
        decoration: BoxDecoration(
          color: HudTheme.background.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: HudTheme.violetSoft.withValues(alpha: 0.22),
          ),
        ),
        child: ClipRRect(borderRadius: BorderRadius.circular(8), child: body),
      );
    }
    if (widget.floating || widget.dragging) {
      body = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: HudTheme.accentGlow.withValues(
              alpha: widget.dragging ? 0.8 : 0.5,
            ),
          ),
          boxShadow: widget.floating
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.5),
                    blurRadius: 28,
                    offset: const Offset(0, 10),
                  ),
                ]
              : null,
        ),
        child: body,
      );
    }
    final showGrip = _hover || _gripFocused || widget.dragging;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(child: body),
          for (final e in PanelEdge.values) _edgeHandle(e),
          Positioned(
            top: 2,
            left: 0,
            right: 0,
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _moveGrip(showGrip),
                  // A panel with its own header (the assistant, the code)
                  // has no title bar of ours: its «primo piano» sits by the
                  // grip, on hover, and always while it is on top.
                  if (widget.onLift != null && spec.title == null) ...[
                    const SizedBox(width: 6),
                    AnimatedOpacity(
                      duration: const Duration(milliseconds: 120),
                      opacity: showGrip || widget.floating ? 1 : 0,
                      child: _pill(
                        key: ValueKey('tile-${widget.id}-lift'),
                        label: _liftLabel,
                        icon: _liftIcon,
                        lit: widget.floating,
                        onTap: widget.onLift!,
                      ),
                    ),
                  ],
                  if (spec.title == null && spec.onClose != null) ...[
                    const SizedBox(width: 6),
                    AnimatedOpacity(
                      duration: const Duration(milliseconds: 120),
                      opacity: showGrip ? 1 : 0,
                      child: _pill(
                        key: ValueKey('tile-${widget.id}-close'),
                        label: spec.closeLabel,
                        icon: Icons.close,
                        lit: false,
                        onTap: spec.onClose!,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _titleBar(TiledPanelSpec spec) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onPanStart: (_) => widget.onBegin(),
    onPanUpdate: (d) => widget.onUpdate(d.delta, null),
    onPanEnd: (_) => widget.onEnd(),
    child: MouseRegion(
      cursor: SystemMouseCursors.move,
      child: Container(
        height: 38,
        padding: const EdgeInsets.only(left: 12, right: 6),
        color: HudTheme.panel.withValues(alpha: 0.9),
        child: Row(
          children: [
            if (spec.icon != null) ...[
              spec.leading ??
                  Icon(
                    spec.icon,
                    size: 14,
                    color:
                        spec.iconColor ??
                        HudTheme.accent.withValues(alpha: 0.85),
                  ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Text(
                spec.title!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.5,
                ),
              ),
            ),
            if (widget.onLift != null) _liftButton(),
            ...spec.actions,
          ],
        ),
      ),
    ),
  );

  String get _liftLabel =>
      widget.floating ? widget.labels.dock : widget.labels.lift;

  IconData get _liftIcon =>
      widget.floating ? Icons.flip_to_back : Icons.flip_to_front;

  /// In the title bar, with the panel's own actions.
  Widget _liftButton() => IconButton(
    key: ValueKey('tile-${widget.id}-lift'),
    tooltip: _liftLabel,
    onPressed: widget.onLift,
    icon: Icon(_liftIcon, size: 15),
    color: widget.floating ? HudTheme.accentGlow : Colors.white70,
    splashRadius: 14,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
  );

  /// By the move grip, for a panel without our title bar: a small pill.
  Widget _pill({
    required Key key,
    required String label,
    required IconData icon,
    required bool lit,
    required VoidCallback onTap,
  }) => Semantics(
    button: true,
    label: label,
    child: Tooltip(
      message: label,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Container(
            height: 16,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: lit
                  ? HudTheme.accentGlow.withValues(alpha: 0.25)
                  : HudTheme.panel.withValues(alpha: 0.9),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: HudTheme.accentGlow.withValues(alpha: 0.6),
              ),
            ),
            child: Icon(icon, size: 11, color: HudTheme.accentGlow),
          ),
        ),
      ),
    ),
  );

  /// The strip on side [e]: the resize cursor everywhere on it, the pill at
  /// its middle only while the pointer is on it.
  Widget _edgeHandle(PanelEdge e) {
    final vertical = e == PanelEdge.left || e == PanelEdge.right;
    return Positioned(
      left: e == PanelEdge.left ? 0 : (vertical ? null : 24),
      right: e == PanelEdge.right ? 0 : (vertical ? null : 24),
      top: e == PanelEdge.top ? 0 : (vertical ? 24 : null),
      bottom: e == PanelEdge.bottom ? 0 : (vertical ? 24 : null),
      width: vertical ? _edge : null,
      height: vertical ? null : _edge,
      child: _EdgeHandle(
        key: ValueKey('tile-${widget.id}-edge-${e.name}'),
        vertical: vertical,
        tooltip: widget.labels.resize,
        onBegin: widget.onBegin,
        onUpdate: (d) => widget.onUpdate(d, e),
        onEnd: widget.onEnd,
      ),
    );
  }

  Widget _moveGrip(bool shown) {
    final dragging = widget.dragging;
    return Focus(
      onFocusChange: (f) => setState(() => _gripFocused = f),
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final keys = HardwareKeyboard.instance;
        if (!keys.isAltPressed) return KeyEventResult.ignored;
        const s = TiledLayout.step;
        final step = switch (event.logicalKey) {
          LogicalKeyboardKey.arrowLeft => const Offset(-s, 0),
          LogicalKeyboardKey.arrowRight => const Offset(s, 0),
          LogicalKeyboardKey.arrowUp => const Offset(0, -s),
          LogicalKeyboardKey.arrowDown => const Offset(0, s),
          _ => null,
        };
        if (step == null) return KeyEventResult.ignored;
        widget.onNudge(step, size: keys.isShiftPressed);
        return KeyEventResult.handled;
      },
      child: Semantics(
        label: widget.labels.move,
        child: Tooltip(
          message: widget.labels.move,
          child: GestureDetector(
            key: ValueKey('tile-${widget.id}-move'),
            behavior: HitTestBehavior.opaque,
            onPanStart: (_) => widget.onBegin(),
            onPanUpdate: (d) => widget.onUpdate(d.delta, null),
            onPanEnd: (_) => widget.onEnd(),
            child: MouseRegion(
              cursor: SystemMouseCursors.move,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 120),
                opacity: shown ? 1 : 0,
                child: Container(
                  height: 16,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: dragging
                        ? HudTheme.accentGlow.withValues(alpha: 0.25)
                        : HudTheme.panel.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: HudTheme.accentGlow.withValues(alpha: 0.6),
                    ),
                  ),
                  child: Center(
                    child: dragging
                        ? Text(
                            widget.size,
                            style: const TextStyle(
                              color: Color(0xFFFFC79A),
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                            ),
                          )
                        : Container(
                            width: 24,
                            height: 4,
                            decoration: BoxDecoration(
                              color: HudTheme.accentGlow,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EdgeHandle extends StatefulWidget {
  final bool vertical;
  final String tooltip;
  final VoidCallback onBegin;
  final ValueChanged<Offset> onUpdate;
  final VoidCallback onEnd;

  const _EdgeHandle({
    super.key,
    required this.vertical,
    required this.tooltip,
    required this.onBegin,
    required this.onUpdate,
    required this.onEnd,
  });

  @override
  State<_EdgeHandle> createState() => _EdgeHandleState();
}

class _EdgeHandleState extends State<_EdgeHandle> {
  bool _hover = false;
  bool _active = false;

  @override
  Widget build(BuildContext context) {
    final on = _hover || _active;
    return Semantics(
      label: widget.tooltip,
      child: MouseRegion(
        cursor: widget.vertical
            ? SystemMouseCursors.resizeColumn
            : SystemMouseCursors.resizeRow,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (_) {
            setState(() => _active = true);
            widget.onBegin();
          },
          onPanUpdate: (d) => widget.onUpdate(d.delta),
          onPanEnd: (_) {
            setState(() => _active = false);
            widget.onEnd();
          },
          onPanCancel: () => setState(() => _active = false),
          child: Center(
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 120),
              opacity: on ? 1 : 0,
              child: PanelEdgePill(vertical: widget.vertical),
            ),
          ),
        ),
      ),
    );
  }
}

/// The lit handle at the middle of a side: the same on a project's page and
/// on the board.
class PanelEdgePill extends StatelessWidget {
  final bool vertical;
  const PanelEdgePill({super.key, required this.vertical});

  @override
  Widget build(BuildContext context) => Container(
    width: vertical ? 6 : 44,
    height: vertical ? 44 : 6,
    decoration: BoxDecoration(
      color: HudTheme.accentGlow,
      borderRadius: BorderRadius.circular(3),
      boxShadow: [
        BoxShadow(
          color: HudTheme.accentGlow.withValues(alpha: 0.7),
          blurRadius: 10,
        ),
      ],
    ),
  );
}

/// The empty space of the page, offering a tile: a quiet dashed frame that
/// lights up under the pointer.
class PanelAddSpot extends StatefulWidget {
  final String label, hint;
  final VoidCallback onTap;
  const PanelAddSpot({
    super.key,
    required this.label,
    required this.hint,
    required this.onTap,
  });

  @override
  State<PanelAddSpot> createState() => _AddSpotState();
}

class _AddSpotState extends State<PanelAddSpot> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final a = _hover ? 0.85 : 0.35;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Semantics(
        button: true,
        label: widget.label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: CustomPaint(
            painter: _DashedFrame(HudTheme.violetSoft.withValues(alpha: a)),
            child: Center(
              // A low spot (the board's last row) keeps every word.
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.add_circle_outline,
                      size: 30,
                      color: HudTheme.accentGlow.withValues(alpha: a + 0.1),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      widget.label,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: a + 0.1),
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.hint,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: a),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DashedFrame extends CustomPainter {
  final Color color;
  const _DashedFrame(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(1),
          const Radius.circular(9),
        ),
      );
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 12) {
        canvas.drawPath(metric.extractPath(d, d + 6), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedFrame old) => old.color != color;
}
