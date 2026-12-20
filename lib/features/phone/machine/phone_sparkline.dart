import 'package:material_ui/material_ui.dart';

import '../../dashboard/widgets/hud/hud_theme.dart';

/// Un grafico a linea delle letture (vecchie → nuove), nello stile del
/// pannello del PC: una linea luminosa su un velo. Fisso tra 0 e [max]
/// quando è una percentuale, altrimenti sul massimo dei dati.
class PhoneSparkline extends StatelessWidget {
  final List<double> values;
  final Color color;
  final double? max;

  /// L'altezza del grafico: 64 nella lettura, meno negli anelli.
  final double height;

  const PhoneSparkline({
    super.key,
    required this.values,
    this.color = HudTheme.accent,
    this.max,
    this.height = 64,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _SparkPainter(values: values, color: color, max: max),
      ),
    );
  }
}

class _SparkPainter extends CustomPainter {
  final List<double> values;
  final Color color;
  final double? max;

  _SparkPainter({required this.values, required this.color, this.max});

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final top =
        max ??
        values.reduce((a, b) => a > b ? a : b).clamp(1e-9, double.infinity);
    const low = 0.0;
    final step = size.width / (values.length - 1);
    final points = [
      for (var i = 0; i < values.length; i++)
        Offset(
          i * step,
          size.height -
              (((values[i] - low) / (top - low)).clamp(0.0, 1.0)) * size.height,
        ),
    ];
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final p in points.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    final fill = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0.28), color.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_SparkPainter old) =>
      old.values != values || old.color != color || old.max != max;
}

/// Il colore della barra secondo quanto è piena: sotto 70 % calma, poi
/// ambra, poi rossa, come il pannello del PC.
Color gaugeColor(double percent) {
  if (percent >= 90) return HudTheme.danger;
  if (percent >= 70) return HudTheme.amber;
  return HudTheme.ok;
}
