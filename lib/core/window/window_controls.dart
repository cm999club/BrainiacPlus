import 'dart:math' as math;

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/dashboard/widgets/hud/hud_theme.dart';
import '../widgets/bar/bar_glass.dart';
import '../widgets/bar/bar_metrics.dart';
import 'window_chrome.dart';

/// − ◾ ×, a piece of glass of their own in the corner of the window, the
/// same on every page. At the right, or at the left where the desktop is set
/// that way ([WindowChromeState.buttonsLeft]). None on macOS, which draws its
/// own lights. Each one a single node for a screen reader, with its name
/// written out: Orca on Linux reads labels, not icons.
class WindowControls extends StatelessWidget {
  final WindowChrome chrome;
  final bool maximized;

  /// The desktop keeps them at the left: × first, as it does.
  final bool left;

  const WindowControls({
    super.key,
    required this.chrome,
    required this.maximized,
    this.left = false,
  });

  /// One button; the piece is three of them and its two rims.
  static const Size button = Size(46, 48);

  /// The whole piece.
  static const double width = 3 * 46 + 8;
  static const double height = 48 + 8;

  @override
  Widget build(BuildContext context) {
    final minimize = _WindowButton(
      key: const ValueKey('window.minimize'),
      glyph: _Glyph.minimize,
      label: context.l10n.ctMinimize,
      onPressed: chrome.minimize,
    );
    final maximize = ValueListenableBuilder<bool>(
      valueListenable: chrome.maximizeHovered,
      builder: (context, hovered, _) => _WindowButton(
        key: const ValueKey('window.maximize'),
        glyph: maximized ? _Glyph.restore : _Glyph.maximize,
        label: maximized ? context.l10n.ctRestore : context.l10n.ctMaximize,
        onPressed: chrome.toggleMaximize,
        lit: hovered,
      ),
    );
    final close = _WindowButton(
      key: const ValueKey('window.close'),
      glyph: _Glyph.close,
      label: context.l10n.ctCloseWindow,
      onPressed: chrome.close,
      danger: true,
    );
    return BarGlass(
      padding: const EdgeInsets.all(4),
      child: _MaximizeZone(
        chrome: chrome,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: left
              ? [close, minimize, maximize]
              : [minimize, maximize, close],
        ),
      ),
    );
  }
}

/// Tells the runner where the square is, in the window: on Windows the panel
/// with the layouts opens by itself when the pointer rests there, only if
/// the window answers that the point is its maximize button.
class _MaximizeZone extends StatefulWidget {
  final WindowChrome chrome;
  final Widget child;

  const _MaximizeZone({required this.chrome, required this.child});

  @override
  State<_MaximizeZone> createState() => _MaximizeZoneState();
}

class _MaximizeZoneState extends State<_MaximizeZone> {
  @override
  void dispose() {
    widget.chrome.maximizeZone(this, null);
    super.dispose();
  }

  void _tell() {
    if (!mounted) return;
    final current = ModalRoute.isCurrentOf(context) ?? true;
    final box = context.findRenderObject() as RenderBox?;
    if (!current || box == null || !box.hasSize) {
      widget.chrome.maximizeZone(this, null);
      return;
    }
    // The square is the middle one at the right of the window.
    final origin = box.localToGlobal(Offset(WindowControls.button.width, 0));
    widget.chrome.maximizeZone(this, origin & WindowControls.button);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.chrome.wantsMaximizeZone) return widget.child;
    MediaQuery.sizeOf(context);
    ModalRoute.isCurrentOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) => _tell());
    return widget.child;
  }
}

enum _Glyph { minimize, maximize, restore, close }

class _WindowButton extends StatelessWidget {
  final _Glyph glyph;
  final String label;
  final VoidCallback onPressed;

  /// The close button turns red under the pointer, as on every desktop.
  final bool danger;

  /// Under the pointer, said by the runner instead of seen here.
  final bool lit;

  const _WindowButton({
    super.key,
    required this.glyph,
    required this.label,
    required this.onPressed,
    this.danger = false,
    this.lit = false,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      button: true,
      label: label,
      onTap: onPressed,
      excludeSemantics: true,
      child: IconButton(
        onPressed: onPressed,
        tooltip: label,
        icon: Builder(
          builder: (context) => CustomPaint(
            size: const Size.square(14),
            painter: _GlyphPainter(glyph, IconTheme.of(context).color!),
          ),
        ),
        constraints: BoxConstraints.tight(WindowControls.button),
        padding: EdgeInsets.zero,
        style: ButtonStyle(
          visualDensity: VisualDensity.standard,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          fixedSize: const WidgetStatePropertyAll(WindowControls.button),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(BarMetrics.buttonRadius),
            ),
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) =>
                states.contains(WidgetState.hovered) ||
                    states.contains(WidgetState.focused)
                ? Colors.white
                : Colors.white.withValues(alpha: 0.86),
          ),
          side: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.focused)
                ? const BorderSide(color: Colors.white, width: 2)
                : BorderSide.none,
          ),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (!lit &&
                !states.contains(WidgetState.hovered) &&
                !states.contains(WidgetState.pressed)) {
              return Colors.transparent;
            }
            return danger
                ? HudTheme.danger.withValues(alpha: 0.9)
                : Colors.white.withValues(alpha: 0.14);
          }),
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        ),
      ),
    );
  }
}

/// The three signs, drawn by hand so they weigh the same: a line, a filled
/// square (two when the window is maximized), a cross.
class _GlyphPainter extends CustomPainter {
  final _Glyph glyph;
  final Color color;

  const _GlyphPainter(this.glyph, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(size.width, size.height);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round;
    final fill = Paint()..color = color;
    RRect square(double x, double y, double side) => RRect.fromRectAndRadius(
      Rect.fromLTWH(x, y, side, side),
      const Radius.circular(2.4),
    );
    switch (glyph) {
      case _Glyph.minimize:
        canvas.drawLine(Offset(1, s / 2), Offset(s - 1, s / 2), line);
      case _Glyph.maximize:
        canvas.drawRRect(square(1.5, 1.5, s - 3), fill);
      case _Glyph.restore:
        canvas
          ..drawRRect(square(4.6, 1, s - 5.8), line..strokeWidth = 1.5)
          ..drawRRect(square(.6, 4.6, s - 5.2), fill);
      case _Glyph.close:
        canvas
          ..drawLine(const Offset(2, 2), Offset(s - 2, s - 2), line)
          ..drawLine(Offset(s - 2, 2), Offset(2, s - 2), line);
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.glyph != glyph || old.color != color;
}
