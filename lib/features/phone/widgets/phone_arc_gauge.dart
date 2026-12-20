import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../dashboard/widgets/hud/hud_contrast.dart';
import '../machine/phone_sparkline.dart' show gaugeColor;

/// Un indicatore ad arco per il valore principale di una parte della macchina:
/// il numero grande al centro, l'arco che si riempie. Si anima quando il valore
/// cambia (è la risposta a una lettura nuova, non un effetto).
class PhoneArcGauge extends StatelessWidget {
  final String label;
  final double percent;
  final String text;
  final double size;

  const PhoneArcGauge({
    super.key,
    required this.label,
    required this.percent,
    required this.text,
    this.size = 176,
  });

  @override
  Widget build(BuildContext context) {
    final value = percent.isNaN ? 0.0 : percent.clamp(0, 100).toDouble();
    return Semantics(
      label: '$label: $text',
      value: text,
      // Un nodo solo: TalkBack dice il valore una volta, non tre.
      excludeSemantics: true,
      child: SizedBox(
        width: size,
        height: size,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: value),
          duration: const Duration(milliseconds: 600),
          curve: Curves.easeOutCubic,
          builder: (context, animated, _) => CustomPaint(
            painter: _ArcPainter(
              percent: animated,
              color: gaugeColor(value),
              track: Colors.white.withValues(alpha: 0.08),
            ),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    text,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: size * 0.2,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    style: TextStyle(
                      color: hudMuted(context, 0.7),
                      // Sotto i 12 px la scritta che dice quale anello è
                      // illeggibile sul telefono (120 px, 8,4 px prima).
                      fontSize: size * 0.07 < 12 ? 12 : size * 0.07,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ArcPainter extends CustomPainter {
  final double percent;
  final Color color;
  final Color track;

  _ArcPainter({
    required this.percent,
    required this.color,
    required this.track,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.08;
    final rect =
        Offset(stroke / 2, stroke / 2) &
        Size(size.width - stroke, size.height - stroke);
    // Un arco di 270 gradi, aperto in basso: come un quadrante.
    const start = 0.75 * math.pi;
    const sweep = 1.5 * math.pi;
    final base = Paint()
      ..color = track
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, start, sweep, false, base);
    final progress = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, start, sweep * (percent / 100), false, progress);
  }

  @override
  bool shouldRepaint(_ArcPainter old) =>
      old.percent != percent || old.color != color || old.track != track;
}
