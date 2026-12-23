import 'dart:math' as math;

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../usage_format.dart';
import '../usage_ledger.dart';
import '../usage_period.dart';
import '../usage_pricing.dart';
import 'usage_panel.dart';

/// What the bars measure.
enum UsageMetric { saved, tokens, power }

/// How a bar's stretch of time is called: «14–15», «23 dic», «dicembre 2026».
String usageSpanName(BuildContext context, UsageSpan s, UsageGrain grain) {
  final words = MaterialLocalizations.of(context);
  return switch (grain) {
    UsageGrain.hour => '${s.from.hour}–${s.from.hour + 1}',
    UsageGrain.day => words.formatShortMonthDay(s.from),
    UsageGrain.month => words.formatMonthYear(s.from),
  };
}

/// The period cut in bars. Passing over one reads it in the line above;
/// tapping it (or the arrows, with the chart focused) keeps it chosen, and
/// the page's breakdown follows.
class UsageChart extends StatefulWidget {
  const UsageChart({
    super.key,
    required this.period,
    required this.buckets,
    required this.records,
    required this.settings,
    required this.now,
    required this.selected,
    required this.onSelected,
  });

  final UsagePeriod period;
  final List<UsageSpan> buckets;
  final List<UsageRecord> records;
  final UsageSettings settings;
  final DateTime now;
  final UsageSpan? selected;
  final ValueChanged<UsageSpan?> onSelected;

  @override
  State<UsageChart> createState() => _UsageChartState();
}

class _UsageChartState extends State<UsageChart> {
  static const _height = 176.0;

  UsageMetric _metric = UsageMetric.saved;
  UsageSpan? _hovered;
  final _focus = FocusNode(debugLabel: 'usage.chart');

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  UsageSettings get _s => widget.settings;

  double _valueOf(UsageTotals t) => switch (_metric) {
    // The bar is the cloud's price: what is left above the electricity is
    // the savings.
    UsageMetric.saved => math.max(t.cloudEur(_s), t.energyEur(_s)),
    UsageMetric.tokens => t.completionTokens.toDouble(),
    UsageMetric.power => t.energyWhWith(_s),
  };

  String _write(double v) => switch (_metric) {
    UsageMetric.saved => formatEur(v),
    UsageMetric.tokens => formatTokenCount(v.round()),
    UsageMetric.power => formatEnergy(v),
  };

  /// The next number above [v] that reads well, and whose half does too.
  static double _niceTop(double v) {
    if (v <= 0) return 1;
    final unit = math
        .pow(10, (math.log(v) / math.ln10).floorToDouble())
        .toDouble();
    for (final m in const [1.0, 1.5, 2.0, 3.0, 4.0, 5.0, 6.0, 8.0]) {
      if (v <= m * unit) return m * unit;
    }
    return 10 * unit;
  }

  bool _future(UsageSpan s) => s.from.isAfter(widget.now);

  void _toggle(UsageSpan s) {
    _focus.requestFocus();
    widget.onSelected(widget.selected == s ? null : s);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final open = [
      for (final b in widget.buckets)
        if (!_future(b)) b,
    ];
    final chosen = widget.selected;
    if (key == LogicalKeyboardKey.escape && chosen != null) {
      widget.onSelected(null);
      return KeyEventResult.handled;
    }
    final step = key == LogicalKeyboardKey.arrowLeft
        ? -1
        : key == LogicalKeyboardKey.arrowRight
        ? 1
        : 0;
    if (step == 0 || open.isEmpty) return KeyEventResult.ignored;
    final at = chosen == null ? open.length - 1 : open.indexOf(chosen) + step;
    widget.onSelected(open[at.clamp(0, open.length - 1)]);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final grain = widget.period.grain;
    final groups = [for (final _ in widget.buckets) <UsageRecord>[]];
    for (final r in widget.records) {
      final i = widget.buckets.indexWhere((b) => b.holds(r.at));
      if (i >= 0) groups[i].add(r);
    }
    final totals = [for (final g in groups) UsageTotals.of(g)];
    var peak = 0;
    for (var i = 1; i < totals.length; i++) {
      if (_valueOf(totals[i]) > _valueOf(totals[peak])) peak = i;
    }
    final top = _niceTop(_valueOf(totals[peak]));

    final shown = _hovered ?? widget.selected;
    final shownAt = shown == null ? -1 : widget.buckets.indexOf(shown);
    final line = shownAt >= 0
        ? _read(context, widget.buckets[shownAt], totals[shownAt])
        : l.usPeak(
            usageSpanName(context, widget.buckets[peak], grain),
            _peakWords(totals[peak]),
          );

    return UsagePanel(
      title: l.usOverTime,
      icon: AppIcons.typeData,
      trailing: UsageSwitch<UsageMetric>(
        values: UsageMetric.values,
        selected: _metric,
        label: (m) => l.usMetricName(m.name),
        onSelected: (m) => setState(() => _metric = m),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            // Two lines kept: the bars must not jump while they are read.
            constraints: const BoxConstraints(minHeight: 36),
            child: Text(
              line,
              key: const ValueKey('usage.chart.line'),
              style: shownAt >= 0 ? UsageInk.body : UsageInk.note,
            ),
          ),
          const SizedBox(height: 8),
          Focus(
            focusNode: _focus,
            onKeyEvent: _onKey,
            child: ListenableBuilder(
              listenable: _focus,
              builder: (context, child) => DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: _focus.hasPrimaryFocus
                        ? Colors.white.withValues(alpha: 0.35)
                        : Colors.transparent,
                  ),
                ),
                child: child,
              ),
              child: SizedBox(
                height: _height,
                child: Stack(
                  children: [
                    for (final share in const [1.0, 0.5, 0.0])
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: share * (_height - 18),
                        child: _GridLine(
                          label: share == 0 ? null : _write(top * share),
                        ),
                      ),
                    Positioned.fill(
                      top: 18,
                      right: 64,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (i, b) in widget.buckets.indexed)
                            Expanded(
                              child: _column(context, b, totals[i], top),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(right: 64),
            child: _Axis(
              names: [
                for (final b in widget.buckets)
                  switch (grain) {
                    UsageGrain.hour => '${b.from.hour}',
                    UsageGrain.day => '${b.from.day}/${b.from.month}',
                    UsageGrain.month =>
                      '${b.from.month}/${(b.from.year % 100).toString().padLeft(2, '0')}',
                  },
              ],
            ),
          ),
          if (_metric == UsageMetric.saved) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                _legend(HudTheme.ok, l.usMetricName('saved')),
                _legend(HudTheme.amber, l.usMetricName('power')),
              ],
            ),
          ],
        ],
      ),
    );
  }

  String _peakWords(UsageTotals t) => _metric == UsageMetric.saved
      ? formatEur(t.savingsEur(_s))
      : _write(_valueOf(t));

  String _read(BuildContext context, UsageSpan b, UsageTotals t) {
    final l = context.l10n;
    final when = usageSpanName(context, b, widget.period.grain);
    if (t.answers == 0) return l.usBarNone(when);
    return l.usBarLine(
      when,
      t.answers,
      formatEur(t.savingsEur(_s)),
      t.energyUnknown(_s) ? l.usNotMeasured : formatEur(t.energyEur(_s)),
      formatTokenCount(t.completionTokens),
    );
  }

  Widget _column(BuildContext context, UsageSpan b, UsageTotals t, double top) {
    if (_future(b)) return const SizedBox.shrink();
    final value = _valueOf(t);
    final chosen = widget.selected == b;
    final lit = chosen || _hovered == b;
    final dim = widget.selected != null && !lit;
    final power = t.energyEur(_s);
    Color tone(Color c) => c.withValues(alpha: dim ? 0.3 : (lit ? 1 : 0.82));
    return Semantics(
      button: true,
      selected: chosen,
      label: _read(context, b, t),
      onTap: () => _toggle(b),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = b),
        onExit: (_) => setState(() {
          if (_hovered == b) _hovered = null;
        }),
        child: GestureDetector(
          key: ValueKey('usage.bar.${b.from.toIso8601String()}'),
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: () => _toggle(b),
          // The whole column answers, not only the bar: a quiet day's sliver
          // must still be reachable.
          child: LayoutBuilder(
            builder: (context, c) {
              final h = value <= 0
                  ? 0.0
                  : math.max(3.0, c.maxHeight * value / top);
              final width = math.min(34.0, c.maxWidth * 0.72);
              return DecoratedBox(
                decoration: BoxDecoration(
                  color: lit ? Colors.white.withValues(alpha: 0.06) : null,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: ClipRRect(
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(math.min(5, width / 3)),
                    ),
                    child: SizedBox(
                      width: width,
                      height: h,
                      child: _metric != UsageMetric.saved
                          ? ColoredBox(
                              color: tone(
                                _metric == UsageMetric.tokens
                                    ? HudTheme.violetSoft
                                    : HudTheme.amber,
                              ),
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  child: ColoredBox(color: tone(HudTheme.ok)),
                                ),
                                if (power > 0 && value > 0)
                                  SizedBox(
                                    height: math.min(
                                      h,
                                      math.max(2, h * power / value),
                                    ),
                                    child: ColoredBox(
                                      color: tone(HudTheme.amber),
                                    ),
                                  ),
                              ],
                            ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _legend(Color color, String text) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
      const SizedBox(width: 6),
      Text(text, style: UsageInk.note),
    ],
  );
}

class _GridLine extends StatelessWidget {
  const _GridLine({this.label});

  final String? label;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 1,
    child: Row(
      children: [
        Expanded(
          child: ColoredBox(
            color: Colors.white.withValues(alpha: label == null ? 0.2 : 0.07),
            child: const SizedBox(height: 1),
          ),
        ),
        SizedBox(
          width: 64,
          child: label == null
              ? null
              : OverflowBox(
                  maxHeight: 20,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: ExcludeSemantics(
                        child: Text(label!, style: UsageInk.note),
                      ),
                    ),
                  ),
                ),
        ),
      ],
    ),
  );
}

/// The names under the bars: as many as fit, evenly spaced, the last one
/// always there (it is today, or this month).
class _Axis extends StatelessWidget {
  const _Axis({required this.names});

  final List<String> names;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: LayoutBuilder(
      builder: (context, c) {
        final each = c.maxWidth / names.length;
        final every = math.max(1, (46 / each).ceil());
        return SizedBox(
          height: 18,
          child: Stack(
            // The last name is wider than its bar.
            clipBehavior: Clip.none,
            children: [
              for (var i = names.length - 1; i >= 0; i -= every)
                Positioned(
                  left: each * i + each / 2 - 30,
                  width: 60,
                  child: Text(
                    names[i],
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.visible,
                    style: UsageInk.note.copyWith(fontSize: 11),
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );
}
