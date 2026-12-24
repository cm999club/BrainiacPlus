import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/services/cloud/cloud_errors.dart' show formatUsd;
import '../../../../core/services/cloud/cloud_spend_ledger.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../usage_format.dart';
import '../usage_insights.dart';
import '../usage_pricing.dart';
import 'usage_cloud_actions.dart';
import 'usage_panel.dart';

/// The things worth doing about the figures, each with the button that does
/// it. Every line comes from the ledgers: no generic tips.
class UsageAdvicePanel extends StatelessWidget {
  const UsageAdvicePanel({
    super.key,
    required this.advice,
    required this.settings,
    required this.now,
    required this.onSetWatts,
    required this.onSetTariff,
  });

  final List<UsageAdvice> advice;
  final UsageSettings settings;
  final DateTime now;
  final VoidCallback onSetWatts;
  final VoidCallback onSetTariff;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return UsagePanel(
      title: l.usAdvice,
      icon: AppIcons.advice,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (advice.isEmpty)
            Row(
              children: [
                const Icon(AppIcons.checkCircle, size: 18, color: HudTheme.ok),
                const SizedBox(width: 10),
                Expanded(child: Text(l.usAdvOk, style: UsageInk.body)),
              ],
            ),
          for (final (i, a) in advice.indexed) ...[
            if (i > 0) const SizedBox(height: 18),
            _line(context, a),
          ],
        ],
      ),
    );
  }

  Widget _line(BuildContext context, UsageAdvice a) {
    final l = context.l10n;
    switch (a) {
      case BudgetAdvice(budget: final b):
        final name = p.basename(b.project);
        final title = switch (b.state) {
          BudgetState.capReached => l.usAdvCap(name),
          BudgetState.warn => l.usAdvWarn(
            name,
            '${(b.monthUsd / b.engine!.capUsd * 100).floor()}',
          ),
          BudgetState.ok => l.usAdvOver(name),
        };
        final forecast = b.forecastUsd;
        return _Advice(
          icon: AppIcons.warning,
          color: b.state == BudgetState.capReached
              ? HudTheme.danger
              : HudTheme.amber,
          title: title,
          body: [
            if (b.headingOver && forecast != null)
              '${_capital(l.usCloudForecast(formatUsd(forecast)))}.',
            l.usAdvLocalBody,
          ].join(' '),
          action: l.cloudStayLocal,
          onAction: () => cloudLocalThisMonth(context, b.project, now),
        );
      case UnmeasuredAdvice():
        return _Advice(
          icon: AppIcons.zap,
          color: HudTheme.amber,
          title: l.usAdvWatts,
          body: l.usAdvWattsBody,
          action: l.usAdvWattsDo,
          onAction: onSetWatts,
        );
      case ThirstyModelAdvice(:final thirsty, :final lean, :final ratio):
        return _Advice(
          icon: AppIcons.powerSave,
          color: HudTheme.ok,
          title: l.usAdvThirsty(
            thirsty,
            lean,
            ratio.toStringAsFixed(1).replaceAll('.', ','),
          ),
          body: l.usAdvThirstyBody(lean),
        );
      case TariffAdvice():
        return _Advice(
          icon: AppIcons.zap,
          color: HudTheme.violetSoft,
          title: l.usAdvTariff,
          body: l.usAdvTariffBody(formatPlain(settings.eurPerKwh)),
          action: l.usAdvTariffDo,
          onAction: onSetTariff,
        );
    }
  }

  static String _capital(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}

class _Advice extends StatelessWidget {
  const _Advice({
    required this.icon,
    required this.color,
    required this.title,
    required this.body,
    this.action,
    this.onAction,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String body;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, size: 16, color: color),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: UsageInk.body.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 2),
            Text(body, style: UsageInk.note),
            if (action != null) ...[
              const SizedBox(height: 8),
              OutlinedButton(onPressed: onAction, child: Text(action!)),
            ],
          ],
        ),
      ),
    ],
  );
}
