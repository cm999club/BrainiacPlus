import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/services/cloud/cloud_errors.dart' show formatUsd;
import '../../../../core/services/cloud/cloud_provider.dart';
import '../../../../core/services/cloud/cloud_spend_ledger.dart';
import '../../../../core/services/service_logo.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/service_mark.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../usage_insights.dart';
import 'usage_cloud_actions.dart';
import 'usage_panel.dart';

/// The colour of a budget: calm, near the cap (or heading over it), at it.
Color cloudBudgetColor(CloudBudget b) => switch (b.state) {
  BudgetState.capReached => HudTheme.danger,
  BudgetState.warn => HudTheme.amber,
  BudgetState.ok => b.headingOver ? HudTheme.amber : HudTheme.violetSoft,
};

/// What the projects' cloud engines really cost (spec
/// 2026-11-20-cloud-engine-keys, §6.9): each against its cap, where it is
/// heading, and the two decisions that change it.
class UsageCloudPanel extends StatelessWidget {
  const UsageCloudPanel({super.key, required this.budgets, required this.now});

  final List<CloudBudget> budgets;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return UsagePanel(
      title: l.usCloudTitle,
      icon: AppIcons.cloud,
      trailing: Text(
        l.usThisMonth(formatUsd(budgets.fold(0, (sum, b) => sum + b.monthUsd))),
        style: UsageInk.body.copyWith(fontWeight: FontWeight.w600),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, b) in budgets.indexed) ...[
            if (i > 0)
              Divider(height: 28, color: Colors.white.withValues(alpha: 0.08)),
            _Budget(budget: b, now: now),
          ],
        ],
      ),
    );
  }
}

class _Budget extends StatelessWidget {
  const _Budget({required this.budget, required this.now});

  final CloudBudget budget;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final b = budget;
    final engine = b.engine;
    final id = engine?.provider ?? b.last!.provider;
    final logo = cloudServiceLogo(id);
    final local = engine?.localNow(now) ?? false;
    final reached = b.state == BudgetState.capReached;
    final notes = [
      if (engine != null && !reached)
        l.usCloudLeft(formatUsd(engine.capUsd - b.monthUsd)),
      if (engine != null && !local && !reached && b.forecastUsd != null)
        l.usCloudForecast(formatUsd(b.forecastUsd!)),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (logo != null) ...[
              ServiceMark(logos: [logo], size: 22),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p.basename(b.project),
                    style: UsageInk.body.copyWith(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    '${CloudProviders.byId(id).label}'
                    ' · ${engine?.model ?? b.last!.model}',
                    style: UsageInk.note,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(
              engine == null
                  ? '${formatUsd(b.monthUsd)} \$'
                  : l.usCloudOf(
                      formatUsd(b.monthUsd),
                      formatUsd(engine.capUsd),
                    ),
              style: UsageInk.body.copyWith(
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        if (engine != null) ...[
          const SizedBox(height: 10),
          UsageBar(
            share: b.monthUsd / engine.capUsd,
            color: cloudBudgetColor(b),
            height: 8,
            mark: kCloudWarnShare,
          ),
        ],
        const SizedBox(height: 8),
        if (reached)
          Text(
            l.usCloudReached,
            style: UsageInk.note.copyWith(color: UsageInk.strong),
          )
        else if (notes.isNotEmpty)
          Text(notes.join(', '), style: UsageInk.note),
        Text(
          [
            l.usCloudEver(formatUsd(b.everUsd)),
            if (b.estimated) l.usCloudPartly,
            if (engine == null) l.usCloudOff,
            if (local) l.cpLocal,
          ].join(', '),
          style: UsageInk.note,
        ),
        if (engine != null) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OutlinedButton(
                key: ValueKey('usage.cap.${b.project}'),
                onPressed: () => changeCloudCap(context, b),
                child: Text(l.usCloudChangeCap),
              ),
              if (local)
                TextButton(
                  key: ValueKey('usage.cloud.${b.project}'),
                  onPressed: () => cloudBackNow(context, b.project),
                  child: Text(l.usCloudBack),
                )
              else
                TextButton(
                  key: ValueKey('usage.local.${b.project}'),
                  onPressed: () => cloudLocalThisMonth(context, b.project, now),
                  child: Text(l.cloudStayLocal),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
