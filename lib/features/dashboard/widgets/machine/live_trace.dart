import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../hud/hud_theme.dart';
import 'machine_page.dart';
import '../../../../core/l10n/l10n.dart';

/// The last minutes of a 0..100 measure, newest at the right edge.
///
/// The x axis is fixed to [capacity] samples, so a trace that has only
/// collected thirty seconds starts near the right instead of stretching to
/// look like three minutes. Older samples fade: the eye goes to now. The
/// hairlines at 50 and 85 are the colour bands of `HudTheme.statusColor`,
/// so the line's colour has a visible reason.
///
/// Nothing animates: the trace moves only when a new reading arrives.
class LiveTrace extends StatelessWidget {
  final List<double> values;
  final int capacity;

  /// Line colour; defaults to the status colour of the latest value.
  final Color? color;

  /// Draw the 0 / 50 / 100 scale on the right.
  final bool showScale;

  /// Where the colour changes, drawn as dashed hairlines: the load bands
  /// by default, the fill bands (70, 90) for memory.
  final List<double> bands;

  /// What the trace shows, for a screen reader («Carico del processore»).
  final String semanticsLabel;

  const LiveTrace({
    super.key,
    required this.values,
    required this.capacity,
    required this.semanticsLabel,
    this.color,
    this.showScale = true,
    this.bands = const [50, 85],
  });

  @override
  Widget build(BuildContext context) {
    final latest = values.isEmpty ? null : values.last;
    final tone = color ?? HudTheme.statusColor(latest ?? 0);
    final summary = values.length < 2
        ? context.l10n.machineTraceCollecting(semanticsLabel)
        : context.l10n.machineTraceSummary(
            semanticsLabel,
            '${latest!.round()}',
            '${_min.round()}',
            '${_max.round()}',
          );

    return Semantics(
      label: summary,
      child: ExcludeSemantics(
        child: Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(
              painter: _TracePainter(
                values: values,
                capacity: capacity,
                color: tone,
                showScale: showScale,
                bands: bands,
                // The scale in the page's own font: a TextPainter does not
                // inherit DefaultTextStyle.
                fontFamily: DefaultTextStyle.of(context).style.fontFamily,
              ),
            ),
            if (values.length < 2)
              Center(
                child: Text(
                  context.l10n.machineTraceFirstSeconds,
                  style: TextStyle(color: MachineText.faint, fontSize: 12.5),
                ),
              ),
          ],
        ),
      ),
    );
  }

  double get _min => values.reduce((a, b) => a < b ? a : b);
  double get _max => values.reduce((a, b) => a > b ? a : b);
}

class _TracePainter extends CustomPainter {
  final List<double> values;
  final int capacity;
  final Color color;
  final bool showScale;
  final List<double> bands;
  final String? fontFamily;

  _TracePainter({
    required this.values,
    required this.capacity,
    required this.color,
    required this.showScale,
    required this.bands,
    this.fontFamily,
  });

  static const _scaleWidth = 30.0;

  @override
  void paint(Canvas canvas, Size size) {
    final right = showScale ? size.width - _scaleWidth : size.width;
    // Room for the dot's halo at the top and bottom edge.
    const top = 6.0;
    final bottom = size.height - 6;
    final height = bottom - top;
    double y(double v) => top + (1 - v.clamp(0, 100) / 100) * height;

    final rule = Paint()
      ..color = Colors.white.withValues(alpha: 0.10)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, bottom), Offset(right, bottom), rule);
    for (final band in bands) {
      _dashed(
        canvas,
        y(band),
        right,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.08)
          ..strokeWidth = 1,
      );
    }

    if (showScale) {
      for (final mark in const [0.0, 50.0, 100.0]) {
        final tp = TextPainter(
          text: TextSpan(
            text: '${mark.round()}',
            style: TextStyle(
              fontFamily: fontFamily,
              color: MachineText.faint,
              fontSize: 10.5,
              fontFeatures: const [ui.FontFeature.tabularFigures()],
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(
          canvas,
          Offset(size.width - tp.width, y(mark) - tp.height / 2),
        );
      }
    }

    if (values.length < 2) return;

    final step = right / (capacity - 1);
    final first = capacity - values.length;
    final points = [
      for (var i = 0; i < values.length; i++)
        Offset((first + i) * step, y(values[i])),
    ];

    // Midpoint quadratic smoothing: the curve never leaves the hull of two
    // neighbouring samples, so it does not invent peaks or dips.
    final line = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length; i++) {
      final mid = Offset.lerp(points[i - 1], points[i], 0.5)!;
      line.quadraticBezierTo(
        points[i - 1].dx,
        points[i - 1].dy,
        mid.dx,
        mid.dy,
      );
    }
    line.lineTo(points.last.dx, points.last.dy);

    final area = Path.from(line)
      ..lineTo(points.last.dx, bottom)
      ..lineTo(points.first.dx, bottom)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = ui.Gradient.linear(Offset(0, top), Offset(0, bottom), [
          color.withValues(alpha: 0.30),
          color.withValues(alpha: 0.0),
        ]),
    );

    canvas.drawPath(
      line,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..shader = ui.Gradient.linear(
          Offset(points.first.dx, 0),
          Offset(points.last.dx, 0),
          [color.withValues(alpha: 0.35), color],
        ),
    );

    final now = points.last;
    canvas.drawCircle(now, 8, Paint()..color = color.withValues(alpha: 0.22));
    canvas.drawCircle(now, 3.5, Paint()..color = color);
  }

  void _dashed(Canvas canvas, double y, double width, Paint paint) {
    for (var x = 0.0; x < width; x += 8) {
      canvas.drawLine(Offset(x, y), Offset((x + 3).clamp(0, width), y), paint);
    }
  }

  @override
  bool shouldRepaint(_TracePainter old) =>
      !identical(old.values, values) ||
      old.color != color ||
      old.capacity != capacity ||
      old.showScale != showScale ||
      old.bands != bands ||
      old.fontFamily != fontFamily;
}

/// A trace the size of a word, for the menu: no scale, no dot halo.
class Sparkline extends StatelessWidget {
  final List<double> values;
  final Color color;
  final double width;
  final double height;

  const Sparkline({
    super.key,
    required this.values,
    required this.color,
    this.width = 34,
    this.height = 12,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: height,
    child: CustomPaint(
      painter: _SparkPainter(values: values, color: color),
    ),
  );
}

class _SparkPainter extends CustomPainter {
  final List<double> values;
  final Color color;

  _SparkPainter({required this.values, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final step = size.width / (values.length - 1);
    double y(double v) => (1 - v.clamp(0, 100) / 100) * (size.height - 1) + 0.5;
    final path = Path()..moveTo(0, y(values.first));
    for (var i = 1; i < values.length; i++) {
      path.lineTo(i * step, y(values[i]));
    }
    final area = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(area, Paint()..color = color.withValues(alpha: 0.18));
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_SparkPainter old) =>
      !identical(old.values, values) || old.color != color;
}
