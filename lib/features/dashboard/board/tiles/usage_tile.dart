// «Consumi e risparmio» su un widget della plancia: quanto ha fatto
// risparmiare oggi l'AI locale, gli ultimi sette giorni, e la spesa cloud
// del mese se c'è. Un tocco apre la pagina intera.
import 'dart:math' as math;

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/services/cloud/cloud_errors.dart' show formatUsd;
import '../../../../core/theme/app_icons.dart';
import '../../../../routes/app_routes.dart';
import '../../../ai_assistant/usage/usage_format.dart';
import '../../../ai_assistant/usage/usage_insights.dart';
import '../../../ai_assistant/usage/usage_period.dart';
import '../../../ai_assistant/usage/usage_pricing.dart';
import '../../../ai_assistant/usage/usage_providers.dart';
import '../../../ai_assistant/usage/widgets/usage_cloud_panel.dart';
import '../../../ai_assistant/usage/widgets/usage_panel.dart';
import '../../../settings/providers/cloud_engine_providers.dart';
import '../../widgets/hud/hud_theme.dart';
import '../tile_frame.dart';

class UsageTile extends ConsumerWidget {
  const UsageTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final now = ref.watch(cloudClockProvider)();
    final settings = ref.watch(usageSettingsProvider);
    final records = ref.watch(localUsageRecordsProvider);
    final days = [
      for (final b in UsagePeriod.week.buckets(now))
        UsageTotals.of(records.where((r) => b.holds(r.at))),
    ];
    final saved = [for (final d in days) d.savingsEur(settings)];
    final top = saved.fold(0.0, math.max);
    final budgets = [
      for (final b in cloudBudgets(
        ref.watch(cloudSpendRecordsProvider),
        ref.watch(cloudEnginesProvider),
        now,
      ))
        if (b.engine != null) b,
    ];
    final month = budgets.fold(0.0, (sum, b) => sum + b.monthUsd);
    final cap = budgets.fold(0.0, (sum, b) => sum + b.engine!.capUsd);
    final worst = budgets.isEmpty
        ? null
        : budgets.reduce((a, b) => b.state.index > a.state.index ? b : a);
    void open() => Navigator.of(context).pushNamed(AppRoutes.usage);

    return TileFrame(
      title: l.boardTileLabel('usage', 'Risparmio'),
      icon: AppIcons.savings,
      onTap: open,
      trailing: IconButton(
        key: const ValueKey('usage.tile.open'),
        tooltip: l.usOpen,
        iconSize: 16,
        visualDensity: VisualDensity.compact,
        icon: const Icon(AppIcons.chevronRight),
        onPressed: open,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                '${days.last.anyEstimate ? '~' : ''}${formatEur(saved.last)}',
                style: TextStyle(
                  color: saved.last < 0 ? HudTheme.amber : HudTheme.ok,
                  fontSize: 32,
                  height: 1.15,
                  fontWeight: FontWeight.w700,
                  fontFeatures: UsageInk.figures,
                ),
              ),
            ),
            Text(l.usSavedToday, style: UsageInk.note),
            const SizedBox(height: 14),
            ExcludeSemantics(
              child: SizedBox(
                height: 44,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final (i, v) in saved.indexed) ...[
                      if (i > 0) const SizedBox(width: 4),
                      Expanded(
                        child: Container(
                          height: top <= 0 || v <= 0
                              ? 2
                              : math.max(2, 44 * v / top),
                          decoration: BoxDecoration(
                            color: HudTheme.ok.withValues(
                              alpha: i == saved.length - 1 ? 0.95 : 0.45,
                            ),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              l.usLastDays(formatEur(saved.fold(0, (a, b) => a + b))),
              style: UsageInk.note,
            ),
            if (worst != null) ...[
              const SizedBox(height: 14),
              Row(
                children: [
                  Icon(AppIcons.cloud, size: 14, color: UsageInk.soft),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      l.usCloudOf(formatUsd(month), formatUsd(cap)),
                      style: UsageInk.note,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              UsageBar(share: month / cap, color: cloudBudgetColor(worst)),
            ],
          ],
        ),
      ),
    );
  }
}
