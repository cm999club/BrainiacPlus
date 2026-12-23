import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../usage_format.dart';
import '../usage_period.dart';
import '../usage_pricing.dart';
import 'usage_panel.dart';

/// The name of the model the work is compared with.
String usageReferenceName(AppLocalizations l, UsageSettings s) =>
    PricePreset.byId(s.presetId)?.label ?? l.usYourPrices;

/// The answer to «quanto ho risparmiato?»: one figure, how it compares with
/// the time before, and the two costs it comes from as bars on one scale.
class UsageHero extends StatelessWidget {
  const UsageHero({
    super.key,
    required this.period,
    required this.totals,
    required this.before,
    required this.settings,
  });

  final UsagePeriod period;
  final UsageTotals totals;

  /// The period before; null when there is nothing to compare with.
  final UsageTotals? before;
  final UsageSettings settings;

  @override
  Widget build(BuildContext context) {
    final figure = _Figure(
      period: period,
      totals: totals,
      before: before,
      settings: settings,
    );
    final costs = _Costs(totals: totals, settings: settings);
    return UsagePanel(
      padding: const EdgeInsets.all(24),
      child: LayoutBuilder(
        builder: (context, c) => c.maxWidth < 760
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [figure, const SizedBox(height: 24), costs],
              )
            : Row(
                children: [
                  Expanded(flex: 5, child: figure),
                  const SizedBox(width: 32),
                  Expanded(flex: 6, child: costs),
                ],
              ),
      ),
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure({
    required this.period,
    required this.totals,
    required this.before,
    required this.settings,
  });

  final UsagePeriod period;
  final UsageTotals totals;
  final UsageTotals? before;
  final UsageSettings settings;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final saved = totals.savingsEur(settings);
    final lost = saved < 0;
    final mark = totals.anyEstimate || totals.energyEstimated(settings)
        ? '~'
        : '';
    final ink = lost ? HudTheme.amber : HudTheme.ok;
    final reference = usageReferenceName(l, settings);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              lost ? AppIcons.warning : AppIcons.savings,
              size: 18,
              color: ink,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                lost ? l.usCostMore : l.usSaved,
                style: TextStyle(
                  color: UsageInk.strong,
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: saved.abs()),
            duration: cosmicMotion(context)
                ? const Duration(milliseconds: 500)
                : Duration.zero,
            curve: Curves.easeOutCubic,
            builder: (context, v, _) => Text(
              '$mark${formatEur(v)}',
              key: const ValueKey('usage.saved'),
              style: TextStyle(
                color: ink,
                fontSize: 56,
                height: 1.15,
                fontWeight: FontWeight.w700,
                letterSpacing: -1,
                fontFeatures: UsageInk.figures,
              ),
            ),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          totals.energyUnknown(settings)
              ? l.usVersusNoPower(reference)
              : l.usVersus(reference),
          style: UsageInk.note.copyWith(fontSize: 13),
        ),
        if (_delta case final d?) ...[
          const SizedBox(height: 12),
          _DeltaPill(up: d >= 0, text: l.usDelta(period.name, _percent(d))),
        ],
      ],
    );
  }

  /// The change of the savings, as a share; null when the time before has
  /// too little to be a comparison.
  double? get _delta {
    final b = before?.savingsEur(settings);
    if (b == null || b < 0.01) return null;
    return totals.savingsEur(settings) / b - 1;
  }

  static String _percent(double d) {
    // Past ten times a percentage stops saying anything.
    if (d >= 9) return '×${(d + 1).round()}';
    return '${d < 0 ? '−' : '+'}${(d.abs() * 100).round()} %';
  }
}

class _DeltaPill extends StatelessWidget {
  const _DeltaPill({required this.up, required this.text});

  final bool up;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.07),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          up ? AppIcons.trendUp : AppIcons.trendDown,
          size: 14,
          color: UsageInk.soft,
        ),
        const SizedBox(width: 6),
        Flexible(child: Text(text, style: UsageInk.note)),
      ],
    ),
  );
}

class _Costs extends StatelessWidget {
  const _Costs({required this.totals, required this.settings});

  final UsageTotals totals;
  final UsageSettings settings;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final cloud = totals.cloudEur(settings);
    final power = totals.energyEur(settings);
    final top = cloud > power ? cloud : power;
    final unknown = totals.energyUnknown(settings);
    final guess = totals.energyEstimated(settings) ? '~' : '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _bar(
          l.usWouldCost,
          '${totals.anyEstimate ? '~' : ''}${formatEur(cloud)}',
          null,
          top <= 0 ? 0 : cloud / top,
          HudTheme.violetSoft,
        ),
        const SizedBox(height: 14),
        _bar(
          l.usHereCost,
          unknown ? l.usNotMeasured : '$guess${formatEur(power)}',
          unknown
              ? null
              : '$guess${formatEnergy(totals.energyWhWith(settings))}',
          top <= 0 ? 0 : power / top,
          HudTheme.amber,
        ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 28,
          runSpacing: 12,
          children: [
            _stat(l.usAnswers, '${totals.answers}'),
            _stat(
              l.usTokensOut,
              '${totals.anyEstimate ? '~' : ''}'
              '${formatTokenCount(totals.completionTokens)}',
            ),
            _stat(l.usTokensIn, formatTokenCount(totals.promptTokens)),
            _stat(l.usGeneration, formatSpan(totals.durationMs)),
          ],
        ),
      ],
    );
  }

  Widget _bar(
    String label,
    String value,
    String? detail,
    double share,
    Color color,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(child: Text(label, style: UsageInk.body)),
          const SizedBox(width: 8),
          if (detail != null) ...[
            Text(detail, style: UsageInk.note),
            const SizedBox(width: 10),
          ],
          Text(
            value,
            style: UsageInk.body.copyWith(
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
      const SizedBox(height: 6),
      UsageBar(share: share, color: color, height: 10),
    ],
  );

  Widget _stat(String label, String value) => MergeSemantics(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: UsageInk.body.copyWith(
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
        Text(label, style: UsageInk.note),
      ],
    ),
  );
}
