import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_theme.dart';
import 'hud_theme.dart';

/// Faint technical grid with a soft cyan glow rising from the centre-bottom —
/// the surface the HUD readouts float on. Static and quiet by design: the
/// motion budget belongs to the ring gauges.
///
/// The surface is dark whatever the system's theme, so what stands on it gets
/// the dark theme and its text colour: on a Mac, or a desktop, with the light
/// theme the words without a colour of their own came out black on it.
class HudBackground extends StatelessWidget {
  final Widget child;
  const HudBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0, 0.4),
          radius: 1.1,
          colors: [Color(0xFF0A1A2E), HudTheme.background],
          stops: [0, 1],
        ),
      ),
      child: CustomPaint(
        painter: _GridPainter(),
        child: Theme(
          data: AppTheme.darkTheme.copyWith(
            platform: Theme.of(context).platform,
          ),
          child: Builder(
            builder: (context) => DefaultTextStyle(
              style: Theme.of(context).textTheme.bodyMedium!,
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = HudTheme.gridLine
      ..strokeWidth = 1;
    const step = 46.0;
    for (var x = 0.0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (var y = 0.0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }

    // Static CRT scanlines: depth and texture with zero motion budget —
    // the only thing allowed to move on this surface is the Core.
    final scan = Paint()
      ..color = Colors.black.withValues(alpha: 0.10)
      ..strokeWidth = 1;
    for (var y = 0.0; y < size.height; y += 3) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), scan);
    }

    // Corner vignette pulls the eye to the centre, where the Core lives.
    final vignette = Paint()
      ..shader = RadialGradient(
        center: Alignment.center,
        radius: 1.25,
        colors: [Colors.transparent, Colors.black.withValues(alpha: 0.35)],
        stops: const [0.62, 1],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, vignette);
  }

  @override
  bool shouldRepaint(_GridPainter oldDelegate) => false;
}
