import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../machine/machine_format.dart';
import '../hud/hud_theme.dart';
import 'machine_page.dart';
import 'machine_readouts.dart';
import '../../../../core/l10n/l10n.dart';

/// Every hardware thread over the last minutes: one row per thread, one
/// column per reading, the newest on the right. A thread pinned at 100 %
/// for a minute is a bright line; a burst on all threads is a column.
/// Hovering names the cell.
class ThreadHeatmap extends StatefulWidget {
  final List<List<double>> cores;
  final int capacity;

  const ThreadHeatmap({super.key, required this.cores, required this.capacity});

  @override
  State<ThreadHeatmap> createState() => _ThreadHeatmapState();
}

class _ThreadHeatmapState extends State<ThreadHeatmap> {
  ({int thread, int ago, double value})? _hover;

  static const _rowHeight = 6.0;
  static const _gap = 1.0;

  void _locate(Offset at, Size size) {
    final cores = widget.cores;
    if (cores.isEmpty) return;
    final row = (at.dy / (_rowHeight + _gap)).floor();
    final step = size.width / widget.capacity;
    final fromRight = ((size.width - at.dx) / step).floor();
    if (row < 0 || row >= cores.length || fromRight < 0) {
      setState(() => _hover = null);
      return;
    }
    final series = cores[row];
    final index = series.length - 1 - fromRight;
    if (index < 0 || index >= series.length) {
      setState(() => _hover = null);
      return;
    }
    setState(
      () => _hover = (thread: row, ago: fromRight * 2, value: series[index]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cores = widget.cores;
    if (cores.isEmpty) return const SizedBox.shrink();
    final height = cores.length * (_rowHeight + _gap);
    final hover = _hover;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final size = Size(constraints.maxWidth, height);
            return MouseRegion(
              onHover: (e) => _locate(e.localPosition, size),
              onExit: (_) => setState(() => _hover = null),
              child: Semantics(
                label: context.l10n.machineHeatmapLabel('${cores.length}'),
                child: CustomPaint(
                  size: size,
                  painter: _HeatPainter(
                    cores: cores,
                    capacity: widget.capacity,
                    rowHeight: _rowHeight,
                    gap: _gap,
                    highlight: hover?.thread,
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Text(
              context.l10n.machineMinutesAgo('${widget.capacity * 2 ~/ 60}'),
              style: TextStyle(color: MachineText.faint, fontSize: 11.5),
            ),
            Expanded(
              child: Text(
                hover == null
                    ? context.l10n.machineHeatmapHint
                    : context.l10n.machineHeatmapHover(
                        '${hover.thread}',
                        hover.ago == 0
                            ? context.l10n.machineHeatmapNow
                            : context.l10n.machineSecondsAgo('${hover.ago}'),
                        itPercent(hover.value),
                      ),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: hover == null
                      ? MachineText.faint
                      : MachineText.primary,
                  fontSize: 12,
                  fontFeatures: MachineText.tabular,
                ),
              ),
            ),
            Text(
              context.l10n.machineNow,
              style: TextStyle(color: MachineText.faint, fontSize: 11.5),
            ),
          ],
        ),
      ],
    );
  }
}

class _HeatPainter extends CustomPainter {
  final List<List<double>> cores;
  final int capacity;
  final double rowHeight;
  final double gap;
  final int? highlight;

  _HeatPainter({
    required this.cores,
    required this.capacity,
    required this.rowHeight,
    required this.gap,
    required this.highlight,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final step = size.width / capacity;
    final paint = Paint();
    for (var row = 0; row < cores.length; row++) {
      final top = row * (rowHeight + gap);
      paint.color = Colors.white.withValues(
        alpha: row == highlight ? 0.10 : 0.04,
      );
      canvas.drawRect(Rect.fromLTWH(0, top, size.width, rowHeight), paint);
      final series = cores[row];
      final first = capacity - series.length;
      for (var i = 0; i < series.length; i++) {
        final v = HudTheme.clampPercent(series[i]);
        if (v < 3) continue;
        paint.color = HudTheme.statusColor(
          v,
        ).withValues(alpha: 0.25 + 0.75 * v / 100);
        canvas.drawRect(
          Rect.fromLTWH((first + i) * step, top, step + 0.5, rowHeight),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_HeatPainter old) =>
      !identical(old.cores, cores) ||
      old.highlight != highlight ||
      old.capacity != capacity;
}

/// One row of a ranked list: a name, a detail, a bar and a reading.
class RankedRow {
  final String name;
  final String? detail;
  final String reading;
  final double fraction;
  final Color color;
  final String? tooltip;

  const RankedRow({
    required this.name,
    required this.reading,
    required this.fraction,
    required this.color,
    this.detail,
    this.tooltip,
  });
}

/// «Chi sta nello swap», «Chi usa la memoria video», «Da guardare»: the
/// same shape, one widget.
class RankedList extends StatelessWidget {
  final List<RankedRow> rows;
  final String empty;

  const RankedList({super.key, required this.rows, required this.empty});

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) {
      return Text(
        empty,
        style: TextStyle(color: MachineText.muted, fontSize: 13),
      );
    }
    return Column(
      children: [
        for (final r in rows)
          Tooltip(
            message: r.tooltip ?? '',
            waitDuration: const Duration(milliseconds: 600),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(
                children: [
                  Expanded(
                    flex: 5,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          r.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: MachineText.primary,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (r.detail != null)
                          Text(
                            r.detail!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: MachineText.faint,
                              fontSize: 11.5,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 4,
                    child: LoadBar(fraction: r.fraction, color: r.color),
                  ),
                  SizedBox(
                    width: 92,
                    child: Text(
                      r.reading,
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        color: MachineText.primary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        fontFeatures: MachineText.tabular,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Two rates over the last minutes on one auto-scaled axis: read as a
/// filled line, write as a dashed one — told apart by style, not by
/// colour alone.
class DualRateTrace extends StatelessWidget {
  final List<double> primary;
  final List<double> secondary;
  final int capacity;
  final String semanticsLabel;

  /// The smallest top of the scale, so idle noise does not fill the panel.
  final double floor;

  const DualRateTrace({
    super.key,
    required this.primary,
    required this.secondary,
    required this.capacity,
    required this.semanticsLabel,
    this.floor = 1024 * 1024,
  });

  /// A round top for the scale: 1, 2 or 5 × a power of ten, above [peak].
  static double niceTop(double peak, double floor) {
    final p = math.max(peak, floor);
    final magnitude = math
        .pow(10, (math.log(p) / math.ln10).floor())
        .toDouble();
    for (final m in const [1.0, 2.0, 5.0, 10.0]) {
      if (m * magnitude >= p) return m * magnitude;
    }
    return 10 * magnitude;
  }

  @override
  Widget build(BuildContext context) {
    final peak = [...primary, ...secondary].fold<double>(0, math.max);
    final top = niceTop(peak, floor);
    return Semantics(
      label: context.l10n.machineScaleUpTo(
        semanticsLabel,
        itBytesFromKB(top / 1024),
      ),
      child: CustomPaint(
        painter: _DualPainter(
          primary: primary,
          secondary: secondary,
          capacity: capacity,
          top: top,
          fontFamily: DefaultTextStyle.of(context).style.fontFamily,
        ),
      ),
    );
  }
}

class _DualPainter extends CustomPainter {
  final List<double> primary;
  final List<double> secondary;
  final int capacity;
  final double top;
  final String? fontFamily;

  _DualPainter({
    required this.primary,
    required this.secondary,
    required this.capacity,
    required this.top,
    this.fontFamily,
  });

  static const _scale = 58.0;

  @override
  void paint(Canvas canvas, Size size) {
    final right = size.width - _scale;
    final bottom = size.height - 2;
    double y(double v) => 4 + (1 - (v / top).clamp(0, 1)) * (bottom - 4);
    canvas.drawLine(
      Offset(0, bottom),
      Offset(right, bottom),
      Paint()..color = Colors.white.withValues(alpha: 0.10),
    );
    final tp = TextPainter(
      text: TextSpan(
        text: '${itBytesFromKB(top / 1024)}/s',
        style: TextStyle(
          fontFamily: fontFamily,
          color: MachineText.faint,
          fontSize: 10.5,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: _scale);
    tp.paint(canvas, Offset(size.width - tp.width, 0));

    final step = right / (capacity - 1);
    Path line(List<double> values) {
      final first = capacity - values.length;
      final path = Path();
      for (var i = 0; i < values.length; i++) {
        final p = Offset((first + i) * step, y(values[i]));
        i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
      }
      return path;
    }

    if (primary.length >= 2) {
      final path = line(primary);
      final firstX = (capacity - primary.length) * step;
      final area = Path.from(path)
        ..lineTo(right, bottom)
        ..lineTo(firstX, bottom)
        ..close();
      canvas.drawPath(
        area,
        Paint()
          ..shader = ui.Gradient.linear(Offset.zero, Offset(0, bottom), [
            HudTheme.indigo.withValues(alpha: 0.35),
            HudTheme.indigo.withValues(alpha: 0.0),
          ]),
      );
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..color = HudTheme.indigo,
      );
    }
    if (secondary.length >= 2) {
      final path = line(secondary);
      final dashed = Path();
      for (final metric in path.computeMetrics()) {
        for (var d = 0.0; d < metric.length; d += 9) {
          dashed.addPath(metric.extractPath(d, d + 5), Offset.zero);
        }
      }
      canvas.drawPath(
        dashed,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..color = HudTheme.violetSoft,
      );
    }
  }

  @override
  bool shouldRepaint(_DualPainter old) =>
      !identical(old.primary, primary) ||
      !identical(old.secondary, secondary) ||
      old.top != top;
}
