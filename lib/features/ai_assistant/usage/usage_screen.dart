import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../core/widgets/page_nav.dart';
import '../../../core/window/app_title_bar.dart';
import '../../../core/window/page_title.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/providers/cloud_engine_providers.dart';
import 'expenses/expenses_view.dart';
import 'usage_insights.dart';
import 'usage_ledger.dart';
import 'usage_period.dart';
import 'usage_pricing.dart';
import 'usage_providers.dart';
import 'widgets/usage_advice_panel.dart';
import 'widgets/usage_breakdown.dart';
import 'widgets/usage_calc_panel.dart';
import 'widgets/usage_chart.dart';
import 'widgets/usage_cloud_panel.dart';
import 'widgets/usage_hero.dart';
import 'widgets/usage_panel.dart';

/// «Consumi e risparmio»: how much the local AI saved in the period the
/// person picks, where that work went, what the cloud engines really cost
/// and what can be done about it; and, in its other parts, the person's own
/// expenses and incomes ([ExpensesView]). Prices are applied here, from
/// [UsageSettings], so changing them recomputes everything shown.
class UsageScreen extends ConsumerStatefulWidget {
  /// Injectable for tests; defaults to the real clock.
  final DateTime Function() now;

  const UsageScreen({super.key, this.now = DateTime.now});

  @override
  ConsumerState<UsageScreen> createState() => _UsageScreenState();
}

/// The parts of the page.
enum _Part { ai, expenses, income }

class _UsageScreenState extends ConsumerState<UsageScreen> {
  _Part _part = _Part.ai;
  UsagePeriod _period = UsagePeriod.month;

  /// The chosen bar of the chart: the breakdown shows only its work.
  UsageSpan? _bar;

  final _calc = GlobalKey();
  final _watts = FocusNode(debugLabel: 'usage.watts');
  final _tariff = FocusNode(debugLabel: 'usage.tariff');

  @override
  void dispose() {
    _watts.dispose();
    _tariff.dispose();
    super.dispose();
  }

  void _pick(UsagePeriod p) => setState(() {
    _period = p;
    _bar = null;
  });

  Future<void> _openCalc(FocusNode field) async {
    final target = _calc.currentContext;
    if (target != null) {
      await Scrollable.ensureVisible(
        target,
        duration: cosmicMotion(context)
            ? const Duration(milliseconds: 300)
            : Duration.zero,
        curve: Curves.easeOutCubic,
      );
    }
    if (mounted) field.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final records = ref.watch(localUsageRecordsProvider);
    final settings = ref.watch(usageSettingsProvider);
    final now = widget.now();
    final budgets = cloudBudgets(
      ref.watch(cloudSpendRecordsProvider),
      ref.watch(cloudEnginesProvider),
      now,
    );

    final start = _period.start(now);
    final inPeriod = [
      for (final r in records)
        if (start == null || !r.at.isBefore(start)) r,
    ];
    final totals = UsageTotals.of(inPeriod);

    final cloud = budgets.isEmpty
        ? null
        : UsageCloudPanel(budgets: budgets, now: now);
    final calc = UsageCalcPanel(
      key: _calc,
      totals: totals,
      wattsFocus: _watts,
      tariffFocus: _tariff,
    );

    return PageEscapeScope(
      child: Theme(
        data: usageTheme(Theme.of(context).platform),
        child: Scaffold(
          backgroundColor: HudTheme.background,
          body: CosmicBackdrop(
            child: SafeArea(
              child: Column(
                children: [
                  // Out of the scroll: the window's − □ × must not go away.
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: AppTitleBar(
                      child: Row(
                        children: [
                          const PageNavCluster(),
                          const SizedBox(width: 4),
                          Flexible(
                            child: PageTitle(
                              child: Text(
                                l.usTitleCaps,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 3,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1280),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Align(
                                alignment: Alignment.centerLeft,
                                child: UsageSwitch<_Part>(
                                  large: true,
                                  values: _Part.values,
                                  selected: _part,
                                  label: (p) => switch (p) {
                                    _Part.ai => l.expTabAi,
                                    _Part.expenses => l.expTab,
                                    _Part.income => l.incTab,
                                  },
                                  onSelected: (p) => setState(() => _part = p),
                                ),
                              ),
                              const SizedBox(height: 16),
                              if (_part != _Part.ai)
                                ExpensesView(
                                  key: ValueKey(_part),
                                  now: now,
                                  income: _part == _Part.income,
                                )
                              else if (records.isEmpty) ...[
                                const _EmptyLedger(),
                                if (cloud != null) ...[
                                  const SizedBox(height: 16),
                                  cloud,
                                ],
                              ] else
                                ..._figures(
                                  context,
                                  records: records,
                                  inPeriod: inPeriod,
                                  totals: totals,
                                  settings: settings,
                                  budgets: budgets,
                                  cloud: cloud,
                                  now: now,
                                ),
                              if (_part == _Part.ai) ...[
                                const SizedBox(height: 16),
                                calc,
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _figures(
    BuildContext context, {
    required List<UsageRecord> records,
    required List<UsageRecord> inPeriod,
    required UsageTotals totals,
    required UsageSettings settings,
    required List<CloudBudget> budgets,
    required Widget? cloud,
    required DateTime now,
  }) {
    final l = context.l10n;
    final before = _period.before(now);
    final bar = _bar;
    final work = [
      if (inPeriod.isEmpty)
        _EmptyPeriod(onSeeEver: () => _pick(UsagePeriod.ever))
      else ...[
        UsageChart(
          period: _period,
          buckets: _period.buckets(
            now,
            first: records
                .map((r) => r.at)
                .reduce((a, b) => a.isBefore(b) ? a : b),
          ),
          records: inPeriod,
          settings: settings,
          now: now,
          selected: bar,
          onSelected: (b) => setState(() => _bar = b),
        ),
        const SizedBox(height: 16),
        UsageBreakdown(
          records: bar == null
              ? inPeriod
              : [
                  for (final r in inPeriod)
                    if (bar.holds(r.at)) r,
                ],
          settings: settings,
          filter: bar == null
              ? null
              : usageSpanName(context, bar, _period.grain),
          onClearFilter: () => setState(() => _bar = null),
        ),
      ],
    ];
    final side = [
      UsageAdvicePanel(
        advice: usageAdvice(
          records: records,
          settings: settings,
          budgets: budgets,
          now: now,
        ),
        settings: settings,
        now: now,
        onSetWatts: () => _openCalc(_watts),
        onSetTariff: () => _openCalc(_tariff),
      ),
      if (cloud != null) ...[const SizedBox(height: 16), cloud],
    ];
    return [
      Align(
        alignment: Alignment.centerLeft,
        child: UsageSwitch<UsagePeriod>(
          large: true,
          values: UsagePeriod.values,
          selected: _period,
          label: (p) => l.usPeriodName(p.name),
          onSelected: _pick,
        ),
      ),
      const SizedBox(height: 16),
      if (inPeriod.isNotEmpty) ...[
        UsageHero(
          period: _period,
          totals: totals,
          before: before == null
              ? null
              : UsageTotals.of(records.where((r) => before.holds(r.at))),
          settings: settings,
        ),
        const SizedBox(height: 16),
      ],
      LayoutBuilder(
        builder: (context, c) => c.maxWidth < 1000
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [...side, const SizedBox(height: 16), ...work],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 8,
                    child: FocusTraversalGroup(child: Column(children: work)),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 5,
                    child: FocusTraversalGroup(child: Column(children: side)),
                  ),
                ],
              ),
      ),
    ];
  }
}

class _EmptyLedger extends StatelessWidget {
  const _EmptyLedger();

  @override
  Widget build(BuildContext context) => UsagePanel(
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
    child: Column(
      children: [
        const Icon(AppIcons.savings, size: 44, color: HudTheme.ok),
        const SizedBox(height: 14),
        Text(
          context.l10n.usNothingYet,
          style: TextStyle(
            color: UsageInk.strong,
            fontSize: 20,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Text(
            context.l10n.usEmptyBody,
            textAlign: TextAlign.center,
            style: UsageInk.body.copyWith(color: UsageInk.soft),
          ),
        ),
      ],
    ),
  );
}

class _EmptyPeriod extends StatelessWidget {
  const _EmptyPeriod({required this.onSeeEver});

  final VoidCallback onSeeEver;

  @override
  Widget build(BuildContext context) => UsagePanel(
    padding: const EdgeInsets.all(28),
    child: Column(
      children: [
        Text(
          context.l10n.usNonePeriod,
          textAlign: TextAlign.center,
          style: UsageInk.body,
        ),
        const SizedBox(height: 10),
        OutlinedButton(
          onPressed: onSeeEver,
          child: Text(context.l10n.usSeeEver),
        ),
      ],
    ),
  );
}
