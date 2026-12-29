import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/services/cloud/cloud_errors.dart' show formatUsd;
import '../../../../core/services/cloud/cloud_spend_ledger.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../settings/providers/cloud_engine_providers.dart';
import '../usage_format.dart';
import '../usage_insights.dart';
import '../usage_period.dart';
import '../usage_pricing.dart';
import '../usage_providers.dart';

/// What the local AI saved today: the amount («~€ 0,42», null before the
/// first answer of the day), whether a project is near its cloud cap or past
/// it, and what the cloud cost this month.
typedef TodaySavings = ({String? amount, bool alert, double month});

final todaySavingsProvider = Provider<TodaySavings>((ref) {
  final records = ref.watch(localUsageRecordsProvider);
  final settings = ref.watch(usageSettingsProvider);
  final now = ref.watch(cloudClockProvider)();
  final dayStart = UsagePeriod.today.start(now)!;
  final today = UsageTotals.of(records.where((r) => !r.at.isBefore(dayStart)));
  final budgets = cloudBudgets(
    ref.watch(cloudSpendRecordsProvider),
    ref.watch(cloudEnginesProvider),
    now,
  );
  final alert = budgets.any(
    (b) => b.state != BudgetState.ok && !b.engine!.localNow(now),
  );
  final month = budgets.fold(0.0, (sum, b) => sum + b.monthUsd);
  return (
    amount: today.answers == 0
        ? null
        : '${today.anyEstimate ? '~' : ''}'
              '${formatEur(today.savingsEur(settings))}',
    alert: alert,
    month: month,
  );
});

/// Compact «€ x oggi» for the bar of the dashboard: the ledger made visible
/// where the person already looks, one tap from the full page. Amber, with a
/// warning in the tooltip, while a project is near its cloud cap.
class TodaySavingsChip extends ConsumerWidget {
  final VoidCallback onTap;

  /// Icon only, figure in the tooltip: a phone-width bar has no room for it.
  final bool compact;

  /// Nothing, unless a project is near its cloud cap or past it: the open
  /// Isola has the figure, this is the warning.
  final bool alertOnly;

  const TodaySavingsChip({
    super.key,
    required this.onTap,
    this.compact = false,
    this.alertOnly = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final (:amount, :alert, :month) = ref.watch(todaySavingsProvider);
    if (alertOnly && !alert) return const SizedBox.shrink();
    final label = amount == null ? l.usChip : l.usChipToday(amount);
    return Tooltip(
      message: [
        compact ? '$label · ${l.usChipTipLower}' : l.usChipTip,
        if (month > 0) l.usChipCloud(formatUsd(month)),
        if (alert) l.usChipAlert,
      ].join('\n'),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                alert ? AppIcons.warning : AppIcons.savings,
                size: 16,
                color: alert ? HudTheme.amber : HudTheme.ok,
              ),
              if (!compact) ...[
                const SizedBox(width: 6),
                Text(
                  label,
                  style: const TextStyle(
                    color: Color(0xDDFFFFFF),
                    fontSize: 12,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
