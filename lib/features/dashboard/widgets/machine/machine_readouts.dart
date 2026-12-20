import 'package:material_ui/material_ui.dart';

import '../../../../core/l10n/l10n.dart';
import '../hud/hud_theme.dart';
import 'live_trace.dart';
import '../../machine/machine_format.dart';
import 'machine_l10n.dart';
import 'machine_page.dart';

/// The top of a machine page: the number now, its state in words, and the
/// trace of the last minutes beside it. Below 640 px the trace goes under
/// the number instead of squeezing beside it.
class MachineHero extends StatelessWidget {
  /// What the number is («Carico adesso», «In uso»).
  final String caption;

  /// 0..100, or null when the kernel does not say: then «—», never 0.
  final double? percent;

  /// The state in words; defaults to [loadWord] of [percent], or
  /// [fillWord] when [fills].
  final String? word;

  /// A measure of something that fills up (memory) rather than works: its
  /// colour and words follow the fill bands, 70 and 90.
  final bool fills;

  /// Short lines under the word («17,2 di 124 GB»).
  final List<String> details;

  final List<double> series;
  final int capacity;
  final String traceLabel;

  const MachineHero({
    super.key,
    required this.caption,
    required this.percent,
    required this.series,
    required this.capacity,
    required this.traceLabel,
    this.word,
    this.details = const [],
    this.fills = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = percent;
    final tone = p == null
        ? MachineText.faint
        : fills
        ? fillColor(p)
        : HudTheme.statusColor(p);
    final readout = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(caption, style: TextStyle(color: MachineText.muted, fontSize: 13)),
        const SizedBox(height: 2),
        Semantics(
          label: p == null ? context.l10n.machineUnavailable(caption) : null,
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: p == null ? '—' : '${p.round()}',
                  style: TextStyle(
                    color: MachineText.primary,
                    fontSize: 58,
                    fontWeight: FontWeight.w300,
                    letterSpacing: -2,
                    height: 1.05,
                    fontFeatures: MachineText.tabular,
                  ),
                ),
                if (p != null)
                  TextSpan(
                    text: ' %',
                    style: TextStyle(
                      color: MachineText.muted,
                      fontSize: 22,
                      fontWeight: FontWeight.w300,
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        if (p != null)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: tone, shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              Text(
                word ??
                    (fills
                        ? fillWordIn(context.l10n, p)
                        : loadWordIn(context.l10n, p)),
                style: TextStyle(
                  color: tone,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        for (final line in details) ...[
          const SizedBox(height: 6),
          Text(
            line,
            style: TextStyle(
              color: MachineText.muted,
              fontSize: 13,
              fontFeatures: MachineText.tabular,
            ),
          ),
        ],
      ],
    );

    final trace = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 150,
          child: LiveTrace(
            values: series,
            capacity: capacity,
            semanticsLabel: traceLabel,
            color: fills && series.isNotEmpty ? fillColor(series.last) : null,
            bands: fills ? const [fillAttention, fillAlarm] : const [50, 85],
          ),
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.only(right: 30),
          child: Row(
            children: [
              Text(
                context.l10n.machineMinutesAgo('${capacity * 2 ~/ 60}'),
                style: TextStyle(color: MachineText.faint, fontSize: 11.5),
              ),
              const Spacer(),
              Text(
                context.l10n.machineNow,
                style: TextStyle(color: MachineText.faint, fontSize: 11.5),
              ),
            ],
          ),
        ),
      ],
    );

    return MachinePanel(
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 640) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [readout, const SizedBox(height: 18), trace],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 210, child: readout),
              const SizedBox(width: 16),
              Expanded(child: trace),
            ],
          );
        },
      ),
    );
  }
}

/// One measure in a row of facts: a label, a value, a detail.
class MachineFact {
  final String label;
  final String value;
  final String? detail;

  /// Colour of the value when it signals a state (a hot sensor).
  final Color? tone;

  /// The last minutes of this fact, drawn small under the value; values are
  /// read on a 0..[seriesMax] scale.
  final List<double> series;
  final double seriesMax;

  const MachineFact(
    this.label,
    this.value, {
    this.detail,
    this.tone,
    this.series = const [],
    this.seriesMax = 100,
  });
}

/// A row of facts under the hero, as a definition list: no boxes around
/// them, a hairline between, wrapping on a narrow window.
class MachineFacts extends StatelessWidget {
  final List<MachineFact> facts;

  const MachineFacts({super.key, required this.facts});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 22, left: 4),
      child: Wrap(
        spacing: 0,
        runSpacing: 18,
        children: [
          for (final (i, f) in facts.indexed)
            Container(
              padding: EdgeInsets.only(left: i == 0 ? 0 : 22, right: 22),
              decoration: BoxDecoration(
                border: i == 0
                    ? null
                    : Border(left: BorderSide(color: MachineText.hairline)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    f.label,
                    style: TextStyle(color: MachineText.muted, fontSize: 12.5),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    f.value,
                    style: TextStyle(
                      color: f.tone ?? MachineText.primary,
                      fontSize: 18,
                      fontWeight: FontWeight.w500,
                      fontFeatures: MachineText.tabular,
                    ),
                  ),
                  if (f.series.length >= 2) ...[
                    const SizedBox(height: 5),
                    Sparkline(
                      values: [
                        for (final v in f.series)
                          f.seriesMax <= 0 ? 0 : v / f.seriesMax * 100,
                      ],
                      color: f.tone ?? HudTheme.indigo,
                      width: 96,
                      height: 18,
                    ),
                  ],
                  if (f.detail != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      f.detail!,
                      style: TextStyle(
                        color: MachineText.faint,
                        fontSize: 12,
                        fontFeatures: MachineText.tabular,
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// One part of a [SegmentBar].
class Segment {
  final String label;
  final double value;
  final Color color;

  /// Shown in the legend next to the label («17,2 GB»).
  final String reading;

  const Segment(this.label, this.value, this.color, this.reading);
}

/// A whole split in parts, with a legend that names each one: the colours
/// alone would leave «what is violet?» unanswered.
class SegmentBar extends StatelessWidget {
  final List<Segment> segments;
  final double total;
  final double height;

  const SegmentBar({
    super.key,
    required this.segments,
    required this.total,
    this.height = 14,
  });

  @override
  Widget build(BuildContext context) {
    final sum = total <= 0 ? 1.0 : total;
    final covered = segments.fold<double>(0, (a, s) => a + s.value);
    // Flex in thousandths: a sliver of cache still shows, a 0 part does not
    // take a pixel.
    int flex(double v) => (v / sum * 1000).round().clamp(1, 1000);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          label: segments.map((s) => '${s.label} ${s.reading}').join(', '),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(height / 2),
            child: SizedBox(
              height: height,
              child: ColoredBox(
                color: Colors.white.withValues(alpha: 0.07),
                // Stretch and Expanded: a ColoredBox without a child takes
                // the smallest size it is allowed, and a loose Row allows 0.
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final s in segments)
                      if (s.value > 0)
                        Expanded(
                          flex: flex(s.value),
                          child: ColoredBox(color: s.color),
                        ),
                    if (covered < sum)
                      Expanded(
                        flex: flex(sum - covered),
                        child: const SizedBox.expand(),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 26,
          runSpacing: 10,
          children: [
            for (final s in segments)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: s.color,
                      borderRadius: BorderRadius.circular(3),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.25),
                        width: s.color.a < 0.2 ? 1 : 0,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      s.label,
                      style: TextStyle(color: MachineText.muted, fontSize: 13),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    s.reading,
                    style: TextStyle(
                      color: MachineText.primary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      fontFeatures: MachineText.tabular,
                    ),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

/// A bar for one figure, its fill in the status colour of its share.
class LoadBar extends StatelessWidget {
  /// 0..1 of the bar filled.
  final double fraction;
  final Color color;
  final double height;

  const LoadBar({
    super.key,
    required this.fraction,
    required this.color,
    this.height = 6,
  });

  @override
  Widget build(BuildContext context) {
    final f = fraction.isNaN ? 0.0 : fraction.clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(height / 2),
      child: SizedBox(
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: Colors.white.withValues(alpha: 0.07)),
            FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: f,
              child: ColoredBox(color: color),
            ),
          ],
        ),
      ),
    );
  }
}

/// Every hardware thread as a short column, filled from the bottom by its
/// load. A busy single thread hides inside an average of 32: here it
/// stands up on its own.
class CoreGrid extends StatelessWidget {
  final List<double> values;

  const CoreGrid({super.key, required this.values});

  @override
  Widget build(BuildContext context) {
    if (values.isEmpty) {
      return Text(
        context.l10n.machineThreadsPending,
        style: TextStyle(color: MachineText.muted, fontSize: 13),
      );
    }
    final busiest = values.indexed.reduce((a, b) => b.$2 > a.$2 ? b : a);
    final idle = values.where((v) => v < 5).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            const gap = 4.0;
            final n = values.length;
            // Two rows when one would make the columns thinner than a
            // finger's guess: a tooltip still has to be reachable.
            final perRow = (constraints.maxWidth - gap * (n - 1)) / n >= 10
                ? n
                : (n / 2).ceil();
            final width = ((constraints.maxWidth - gap * (perRow - 1)) / perRow)
                .clamp(6.0, 40.0);
            return Wrap(
              spacing: gap,
              runSpacing: 10,
              children: [
                for (final (i, v) in values.indexed)
                  Tooltip(
                    message: context.l10n.machineThreadTooltip(
                      '$i',
                      itPercent(v),
                    ),
                    waitDuration: const Duration(milliseconds: 300),
                    child: _CoreColumn(value: v, width: width),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 10),
        Text(
          context.l10n.machineThreadsSummary(
            '${busiest.$1}',
            itPercent(busiest.$2),
            '$idle',
            '${values.length}',
          ),
          style: TextStyle(
            color: MachineText.muted,
            fontSize: 12.5,
            fontFeatures: MachineText.tabular,
          ),
        ),
      ],
    );
  }
}

class _CoreColumn extends StatelessWidget {
  final double value;
  final double width;

  const _CoreColumn({required this.value, required this.width});

  @override
  Widget build(BuildContext context) {
    const height = 54.0;
    final v = HudTheme.clampPercent(value);
    return SizedBox(
      width: width,
      height: height,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Container(
            width: width,
            // Two pixels even at rest: an idle thread is there, not missing.
            height: (v / 100 * height).clamp(2.0, height),
            decoration: BoxDecoration(
              color: HudTheme.statusColor(v).withValues(alpha: 0.9),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        ),
      ),
    );
  }
}

/// The colour for something that fills up, on the bands of [fillWord].
Color fillColor(double percent) {
  if (percent >= fillAlarm) return HudTheme.danger;
  if (percent >= fillAttention) return HudTheme.amber;
  return HudTheme.indigo;
}
