import 'package:material_ui/material_ui.dart';

import '../hud/hud_theme.dart';

/// A panel detached into an in-app floating window: drag its title bar to move
/// it, drag the bottom-right corner to resize it, and re-dock or close it from
/// the header. Reliable everywhere (unlike native OS multi-window on Wayland),
/// while giving the same "pop out / re-attach" feel.
///
/// Must be placed directly inside a [Stack] — it returns a [Positioned]
/// that fills it, so the panel knows the area it may move in: the title bar
/// can never be dragged out of reach, and a window made smaller pulls the
/// panel back in.
class FloatingPanel extends StatefulWidget {
  final String title;
  final IconData icon;

  /// Drawn in place of [icon] when given: a product's own logo.
  final Widget? leading;
  final Widget child;
  final Offset initialOffset;
  final Size initialSize;

  /// Re-attach the panel to the docked layout.
  final VoidCallback onDock;

  /// Optional close action; hidden when null.
  final VoidCallback? onClose;

  /// Optional: pins the panel into the page as a tile, content and all, so
  /// nothing is asked first. Hidden when null; [pinTooltip] names it.
  final VoidCallback? onPin;
  final String? pinTooltip;

  /// Asked before [onDock] or [onClose] acts: true lets the panel go, false
  /// keeps it where it is. Null (the default) lets it go at once. A panel
  /// holding something the user could lose — an unsaved edit — asks the user
  /// here.
  final Future<bool> Function()? canClose;

  final Size minSize;

  /// Position and size after a move or a resize ends.
  final void Function(Offset offset, Size size)? onGeometryChanged;

  const FloatingPanel({
    super.key,
    required this.title,
    required this.icon,
    this.leading,
    required this.child,
    required this.onDock,
    this.onClose,
    this.canClose,
    this.onPin,
    this.pinTooltip,
    this.initialOffset = const Offset(80, 80),
    this.initialSize = const Size(420, 360),
    this.minSize = const Size(240, 180),
    this.onGeometryChanged,
  });

  @override
  State<FloatingPanel> createState() => _FloatingPanelState();

  /// How much of the title bar always stays inside [bounds], in pixels:
  /// enough to grab it again.
  static const double grip = 80;
  static const double titleBarHeight = 38;

  /// [offset] moved just enough that a [panel]-sized window still shows
  /// [grip] pixels of its title bar inside [bounds]. The body may hang out
  /// to the right, left or bottom; the title bar never goes above the top.
  static Offset clampOffset(Offset offset, Size panel, Size bounds) {
    final minLeft = grip - panel.width;
    final maxLeft = bounds.width - grip;
    final maxTop = bounds.height - titleBarHeight;
    return Offset(
      offset.dx.clamp(minLeft, maxLeft < minLeft ? minLeft : maxLeft),
      offset.dy.clamp(0, maxTop < 0 ? 0 : maxTop),
    );
  }
}

class _FloatingPanelState extends State<FloatingPanel> {
  late Offset _offset = widget.initialOffset;
  late Size _size = widget.initialSize;
  Size _bounds = Size.infinite;

  /// [FloatingPanel.canClose] is being answered: a second tap on «Riaggancia»
  /// or «Chiudi» in the meantime does not ask again.
  bool _asking = false;

  /// Runs [action] — dock or close — once [FloatingPanel.canClose] agrees. With
  /// no question it runs in the tap, as before. A panel that is gone by the
  /// time the answer comes (its page left, another path took it away) is not
  /// acted on again.
  Future<void> _leave(VoidCallback? action) async {
    final ask = widget.canClose;
    if (ask == null) {
      action?.call();
      return;
    }
    if (_asking) return;
    _asking = true;
    bool agreed;
    try {
      agreed = await ask();
    } finally {
      _asking = false;
    }
    if (agreed && mounted) action?.call();
  }

  @override
  Widget build(BuildContext context) {
    // Filling the Stack does not swallow clicks: an empty Stack area hits
    // nothing, so the page underneath stays usable around the panel.
    return Positioned.fill(
      child: LayoutBuilder(
        builder: (context, constraints) {
          _bounds = constraints.biggest;
          _offset = FloatingPanel.clampOffset(_offset, _size, _bounds);
          return Stack(children: [_window()]);
        },
      ),
    );
  }

  Widget _window() {
    return Positioned(
      left: _offset.dx,
      top: _offset.dy,
      child: Container(
        width: _size.width,
        height: _size.height,
        decoration: BoxDecoration(
          color: HudTheme.background,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: HudTheme.accent.withValues(alpha: 0.4)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.55),
              blurRadius: 28,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Column(
            children: [
              _titleBar(),
              Expanded(child: widget.child),
              _resizeHandle(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _titleBar() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanEnd: (_) => widget.onGeometryChanged?.call(_offset, _size),
      onPanUpdate: (d) => setState(
        () => _offset = FloatingPanel.clampOffset(
          _offset + d.delta,
          _size,
          _bounds,
        ),
      ),
      child: MouseRegion(
        cursor: SystemMouseCursors.move,
        child: Container(
          height: 38,
          padding: const EdgeInsets.only(left: 12, right: 6),
          color: HudTheme.panel.withValues(alpha: 0.9),
          child: Row(
            children: [
              widget.leading ??
                  Icon(
                    widget.icon,
                    size: 14,
                    color: HudTheme.accent.withValues(alpha: 0.85),
                  ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.title,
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
              if (widget.onPin != null)
                IconButton(
                  key: const ValueKey('floating.pin'),
                  tooltip: widget.pinTooltip,
                  onPressed: widget.onPin,
                  icon: const Icon(Icons.push_pin_outlined, size: 15),
                  color: HudTheme.accentGlow,
                  splashRadius: 15,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 30,
                    minHeight: 30,
                  ),
                ),
              IconButton(
                tooltip: 'Riaggancia',
                onPressed: () => _leave(widget.onDock),
                icon: const Icon(Icons.close_fullscreen, size: 15),
                color: HudTheme.accentGlow,
                splashRadius: 15,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              ),
              if (widget.onClose != null)
                IconButton(
                  tooltip: 'Chiudi',
                  onPressed: () => _leave(widget.onClose),
                  icon: const Icon(Icons.close, size: 16),
                  color: Colors.white54,
                  splashRadius: 15,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 30,
                    minHeight: 30,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _resizeHandle() {
    return Align(
      alignment: Alignment.centerRight,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanEnd: (_) => widget.onGeometryChanged?.call(_offset, _size),
        onPanUpdate: (d) => setState(() {
          _size = Size(
            (_size.width + d.delta.dx).clamp(widget.minSize.width, 2000.0),
            (_size.height + d.delta.dy).clamp(widget.minSize.height, 2000.0),
          );
        }),
        child: MouseRegion(
          cursor: SystemMouseCursors.resizeDownRight,
          child: Container(
            width: 22,
            height: 22,
            alignment: Alignment.bottomRight,
            padding: const EdgeInsets.all(3),
            child: Icon(
              Icons.open_in_full,
              size: 12,
              color: HudTheme.accent.withValues(alpha: 0.6),
            ),
          ),
        ),
      ),
    );
  }
}
