import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:path/path.dart' as p;

import '../../../core/services/cloud/cloud_engine_store.dart';
import '../../../core/services/cloud/cloud_errors.dart' show formatUsd;
import '../../../core/services/cloud/cloud_provider.dart';
import '../../../core/services/cloud/cloud_spend_ledger.dart';
import '../../../core/services/model_maker.dart';
import '../../../core/theme/glass_chips.dart';
import '../../../core/widgets/model_logo.dart';
import '../../../core/widgets/page_nav.dart';
import '../../dashboard/widgets/hud/hud_background.dart';
import '../../dashboard/widgets/hud/hud_panel.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../models/answer_stats.dart';
import 'usage_ledger.dart';
import 'usage_pricing.dart';
import 'usage_providers.dart';
import '../../settings/providers/cloud_engine_providers.dart';
import '../../../core/window/app_title_bar.dart';
import '../../../core/window/page_title.dart';

/// «€ 12,34»; below a cent, «< € 0,01» instead of a misleading zero.
String formatEur(double v) {
  if (v.abs() > 0 && v.abs() < 0.01) return v < 0 ? '> -€ 0,01' : '< € 0,01';
  final sign = v < 0 ? '-' : '';
  return '$sign€ ${v.abs().toStringAsFixed(2).replaceAll('.', ',')}';
}

/// What the local AI has done, what that would have cost in the cloud,
/// what the electricity cost, and the difference — today, over 30 days and
/// since the ledger started. Prices are applied here, from [UsageSettings],
/// so changing them recomputes everything shown.
class UsageScreen extends ConsumerWidget {
  /// Injectable for tests; defaults to the real clock.
  final DateTime Function() now;

  const UsageScreen({super.key, this.now = DateTime.now});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final records = ref.watch(usageRecordsProvider);
    final settings = ref.watch(usageSettingsProvider);
    final today = now();
    final dayStart = DateTime(today.year, today.month, today.day);
    final monthStart = dayStart.subtract(const Duration(days: 29));

    final totals = [
      (
        context.l10n.usToday,
        UsageTotals.of(records.where((r) => !r.at.isBefore(dayStart))),
      ),
      (
        '30 GIORNI',
        UsageTotals.of(records.where((r) => !r.at.isBefore(monthStart))),
      ),
      (context.l10n.usAllTime, UsageTotals.of(records)),
    ];

    return PageEscapeScope(
      child: Scaffold(
        body: HudBackground(
          child: SafeArea(
            child: Column(
              children: [
                // Out of the list: the window's − □ × must not scroll away.
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: AppTitleBar(
                    child: Row(
                      children: [
                        PageNavCluster(),
                        SizedBox(width: 4),
                        Flexible(
                          child: PageTitle(
                            child: Text(
                              context.l10n.usTitleCaps,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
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
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    children: [
                      const SizedBox(height: 4),
                      Text(
                        context.l10n.usCompare(settings.referenceLabel),
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.7),
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (records.isEmpty)
                        const _EmptyLedger()
                      else ...[
                        LayoutBuilder(
                          builder: (context, c) {
                            final cards = [
                              for (final (label, t) in totals)
                                _TotalCard(
                                  label: label,
                                  totals: t,
                                  settings: settings,
                                ),
                            ];
                            if (c.maxWidth < 720) {
                              return Column(
                                children: [
                                  for (final card in cards) ...[
                                    card,
                                    const SizedBox(height: 12),
                                  ],
                                ],
                              );
                            }
                            return IntrinsicHeight(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  for (var i = 0; i < cards.length; i++) ...[
                                    if (i > 0) const SizedBox(width: 12),
                                    Expanded(child: cards[i]),
                                  ],
                                ],
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 16),
                        HudPanel(
                          title: 'RISPARMIO, ULTIMI 30 GIORNI',
                          icon: Icons.bar_chart_rounded,
                          child: _DailyBars(
                            days: UsageTotals.byDay(
                              records.where((r) => !r.at.isBefore(monthStart)),
                            ),
                            from: monthStart,
                            settings: settings,
                          ),
                        ),
                        const SizedBox(height: 16),
                        HudPanel(
                          title: context.l10n.usByModel,
                          icon: Icons.memory_rounded,
                          child: _ModelTable(
                            models: UsageTotals.byModel(records),
                            settings: settings,
                          ),
                        ),
                      ],
                      // What the projects' cloud engines really spent: the
                      // service's bill, not the local work's comparison.
                      _CloudSpendPanel(now: today),
                      const SizedBox(height: 16),
                      HudPanel(
                        title: context.l10n.usHowCaps,
                        icon: Icons.tune_rounded,
                        child: _SettingsForm(settings: settings),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

const _muted = TextStyle(color: Color(0x99FFFFFF), fontSize: 12);

class _EmptyLedger extends StatelessWidget {
  const _EmptyLedger();

  @override
  Widget build(BuildContext context) {
    return HudPanel(
      title: context.l10n.usNothingYet,
      icon: Icons.hourglass_empty_rounded,
      child: Text(
        context.l10n.usEmptyBody,
        style: TextStyle(color: Colors.white.withValues(alpha: 0.75)),
      ),
    );
  }
}

class _TotalCard extends StatelessWidget {
  final String label;
  final UsageTotals totals;
  final UsageSettings settings;

  const _TotalCard({
    required this.label,
    required this.totals,
    required this.settings,
  });

  @override
  Widget build(BuildContext context) {
    final t = totals;
    final mark = t.anyEstimate ? '~' : '';
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: HudTheme.panel.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HudTheme.accent.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: HudTheme.accent,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 2,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '$mark${formatEur(t.savingsEur(settings))}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 28,
              fontWeight: FontWeight.w700,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const Text('risparmiati', style: _muted),
          const SizedBox(height: 12),
          _line(
            context.l10n.usTokensOut,
            '$mark${formatTokens(t.completionTokens)}',
          ),
          _line(context.l10n.usTokensIn, formatTokens(t.promptTokens)),
          _line(
            context.l10n.usOnCloud,
            '$mark${formatEur(t.cloudEur(settings))}',
          ),
          _line(
            context.l10n.usPower,
            t.answers == t.unmeasuredEnergy
                ? context.l10n.usNotMeasured
                : '${formatEur(t.energyEur(settings))} · '
                      '${(t.energyWh / 1000).toStringAsFixed(2).replaceAll('.', ',')} kWh',
          ),
          _line(context.l10n.usGeneration, formatDurationMs(t.durationMs)),
          _line(context.l10n.usAnswers, '${t.answers}'),
        ],
      ),
    );
  }

  Widget _line(String k, String v) => Padding(
    padding: const EdgeInsets.only(top: 3),
    child: Row(
      children: [
        Expanded(child: Text(k, style: _muted)),
        Text(
          v,
          style: const TextStyle(
            color: Color(0xDDFFFFFF),
            fontSize: 12,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    ),
  );
}

/// One bar per day, savings in euro. A single series: no legend, the panel
/// title names it. Each bar's tooltip breaks the day down.
class _DailyBars extends StatelessWidget {
  final Map<DateTime, UsageTotals> days;
  final DateTime from;
  final UsageSettings settings;

  const _DailyBars({
    required this.days,
    required this.from,
    required this.settings,
  });

  @override
  Widget build(BuildContext context) {
    final series = [
      for (var i = 0; i < 30; i++)
        (from.add(Duration(days: i)), days[from.add(Duration(days: i))]),
    ];
    final max = series
        .map((e) => e.$2?.savingsEur(settings) ?? 0)
        .fold<double>(0, (a, b) => b > a ? b : a);

    return SizedBox(
      height: 150,
      child: Column(
        children: [
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final (day, t) in series)
                  Expanded(
                    child: Tooltip(
                      message: _tip(context.l10n, day, t),
                      // The hover target is the whole column, not the bar:
                      // a quiet day's 1px bar must still be reachable.
                      child: Container(
                        color: Colors.transparent,
                        alignment: Alignment.bottomCenter,
                        padding: const EdgeInsets.symmetric(horizontal: 1),
                        child: FractionallySizedBox(
                          heightFactor: max <= 0 || t == null
                              ? 0
                              : (t.savingsEur(settings) / max).clamp(0.02, 1),
                          child: Container(
                            decoration: const BoxDecoration(
                              color: HudTheme.indigo,
                              borderRadius: BorderRadius.vertical(
                                top: Radius.circular(4),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Container(height: 1, color: Colors.white.withValues(alpha: 0.15)),
          const SizedBox(height: 4),
          Row(
            children: [
              Text(_d(series.first.$1), style: _muted),
              const Spacer(),
              Text('max ${formatEur(max)}', style: _muted),
              const Spacer(),
              Text(_d(series.last.$1), style: _muted),
            ],
          ),
        ],
      ),
    );
  }

  static String _d(DateTime d) => '${d.day}/${d.month}';

  String _tip(AppLocalizations l, DateTime day, UsageTotals? t) {
    if (t == null) return l.usDayEmpty(_d(day));
    return l.usDayTip(
      _d(day),
      formatEur(t.savingsEur(settings)),
      formatEur(t.cloudEur(settings)),
      formatEur(t.energyEur(settings)),
      formatTokens(t.completionTokens),
      t.answers,
    );
  }
}

class _ModelTable extends StatelessWidget {
  final Map<String, UsageTotals> models;
  final UsageSettings settings;

  const _ModelTable({required this.models, required this.settings});

  @override
  Widget build(BuildContext context) {
    TextStyle cell([bool head = false]) => TextStyle(
      color: head ? HudTheme.accent : const Color(0xDDFFFFFF),
      fontSize: 12,
      fontWeight: head ? FontWeight.w700 : FontWeight.w400,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        headingRowHeight: 32,
        dataRowMinHeight: 32,
        dataRowMaxHeight: 36,
        columnSpacing: 24,
        columns: [
          for (final h in [
            context.l10n.usModel,
            context.l10n.usTokensIn,
            context.l10n.usTokensOut,
            context.l10n.usGeneration,
            'kWh',
            context.l10n.usSavings,
          ])
            DataColumn(label: Text(h, style: cell(true))),
        ],
        rows: [
          for (final e in models.entries)
            DataRow(
              cells: [
                DataCell(
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ModelMark(model: e.key, gap: 6),
                      Text(e.key, style: cell()),
                    ],
                  ),
                ),
                DataCell(
                  Text(formatTokens(e.value.promptTokens), style: cell()),
                ),
                DataCell(
                  Text(
                    '${e.value.anyEstimate ? '~' : ''}'
                    '${formatTokens(e.value.completionTokens)}',
                    style: cell(),
                  ),
                ),
                DataCell(
                  Text(formatDurationMs(e.value.durationMs), style: cell()),
                ),
                DataCell(
                  Text(
                    (e.value.energyWh / 1000)
                        .toStringAsFixed(2)
                        .replaceAll('.', ','),
                    style: cell(),
                  ),
                ),
                DataCell(
                  Text(formatEur(e.value.savingsEur(settings)), style: cell()),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _SettingsForm extends ConsumerWidget {
  final UsageSettings settings;

  const _SettingsForm({required this.settings});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(usageSettingsProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(context.l10n.usReference, style: _muted),
        const SizedBox(height: 6),
        // On the glass in the light theme too: there the chips were white
        // pills on the dark panel, and the chosen one black on violet, 3.7:1.
        GlassChipTheme(
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final p in PricePreset.all)
                ChoiceChip(
                  // The presets are Claude's prices: Anthropic's logo, from
                  // the preset, never from a model's name.
                  avatar: const ModelLogo(
                    maker: ModelMaker.anthropic,
                    size: 16,
                  ),
                  label: Text(
                    '${p.label} · \$${_n(p.inPerMillionUsd)}/\$${_n(p.outPerMillionUsd)}',
                  ),
                  selected: settings.presetId == p.id,
                  onSelected: (_) => notifier.update(settings.withPreset(p)),
                ),
              if (settings.presetId == 'custom')
                Chip(label: Text(context.l10n.usCustom)),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _NumberField(
              key: ValueKey('in-${settings.presetId}'),
              label: context.l10n.usPriceIn,
              value: settings.inPerMillionUsd,
              onChanged: (v) =>
                  notifier.update(settings.copyWith(inPerMillionUsd: v)),
            ),
            _NumberField(
              key: ValueKey('out-${settings.presetId}'),
              label: context.l10n.usPriceOut,
              value: settings.outPerMillionUsd,
              onChanged: (v) =>
                  notifier.update(settings.copyWith(outPerMillionUsd: v)),
            ),
            _NumberField(
              label: context.l10n.usKwh,
              value: settings.eurPerKwh,
              onChanged: (v) =>
                  notifier.update(settings.copyWith(eurPerKwh: v)),
            ),
            _NumberField(
              label: context.l10n.usFx,
              value: settings.usdToEur,
              onChanged: (v) => notifier.update(settings.copyWith(usdToEur: v)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(context.l10n.usHowBody, style: _muted.copyWith(height: 1.5)),
      ],
    );
  }

  static String _n(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();
}

class _NumberField extends StatefulWidget {
  final String label;
  final double value;
  final ValueChanged<double> onChanged;

  const _NumberField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  @override
  State<_NumberField> createState() => _NumberFieldState();
}

class _NumberFieldState extends State<_NumberField> {
  late final _controller = TextEditingController(
    text: widget.value.toString().replaceAll('.', ','),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 240,
      child: TextField(
        controller: _controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [
          FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
        ],
        style: const TextStyle(color: Colors.white),
        decoration: InputDecoration(
          labelText: widget.label,
          labelStyle: _muted,
          isDense: true,
          border: const OutlineInputBorder(),
        ),
        onChanged: (text) {
          final v = double.tryParse(text.replaceAll(',', '.'));
          if (v != null && v >= 0) widget.onChanged(v);
        },
      ),
    );
  }
}

/// Compact «€ x risparmiati oggi» for the dashboard top bar: the ledger made
/// visible where the user already looks, one tap from the full page.
class TodaySavingsChip extends ConsumerWidget {
  final VoidCallback onTap;

  /// Icon only, figure in the tooltip: a phone-width bar has no room for it.
  final bool compact;

  const TodaySavingsChip({
    super.key,
    required this.onTap,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final records = ref.watch(usageRecordsProvider);
    final settings = ref.watch(usageSettingsProvider);
    final now = DateTime.now();
    final dayStart = DateTime(now.year, now.month, now.day);
    final today = UsageTotals.of(
      records.where((UsageRecord r) => !r.at.isBefore(dayStart)),
    );
    final label = today.answers == 0
        ? context.l10n.usChip
        : '${today.anyEstimate ? '~' : ''}'
              '${formatEur(today.savingsEur(settings))} oggi';
    return Tooltip(
      message: compact
          ? '$label · ${context.l10n.usChipTipLower}'
          : context.l10n.usChipTip,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.savings_outlined, size: 16, color: HudTheme.ok),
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

/// What the projects' cloud engines really spent (spec
/// 2026-11-20-cloud-engine-keys, §6.9), from `cloud_spend.jsonl`: one row
/// per project, this month against its cap, and since ever. Nothing when no
/// project ever used the cloud.
class _CloudSpendPanel extends ConsumerWidget {
  const _CloudSpendPanel({required this.now});

  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final records = ref.watch(cloudSpendRecordsProvider);
    if (records.isEmpty) return const SizedBox.shrink();
    final engines = ref.watch(cloudEnginesProvider);
    final byProject = <String, List<CloudSpendRecord>>{};
    for (final r in records) {
      byProject
          .putIfAbsent(CloudEngineStore.keyFor(r.project), () => [])
          .add(r);
    }
    final rows = [
      for (final e in byProject.entries)
        (
          project: e.key,
          list: e.value,
          month: monthToDateUsd(e.value, e.key, now),
        ),
    ]..sort((a, b) => b.month.compareTo(a.month));
    const style = TextStyle(color: Color(0xDDFFFFFF), fontSize: 12);
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: HudPanel(
        title: context.l10n.usCloudSpend,
        icon: Icons.cloud_outlined,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: _CloudSpendRow(
                  name: p.basename(row.project),
                  service:
                      '${CloudProviders.byId(engines[row.project]?.provider ?? row.list.last.provider).label}'
                      ' · ${engines[row.project]?.model ?? row.list.last.model}',
                  month: engines[row.project] == null
                      ? context.l10n.usThisMonth(formatUsd(row.month))
                      : context.l10n.usThisMonth(
                          '${formatUsd(row.month)} / '
                          '${formatUsd(engines[row.project]!.capUsd)}',
                        ),
                  ever:
                      '${formatUsd(row.list.fold(0.0, (sum, r) => sum + r.usd))} '
                      '\$ da sempre'
                      '${row.list.any((r) => r.estimated) ? ' (in parte stimato)' : ''}',
                  style: style,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CloudSpendRow extends StatelessWidget {
  const _CloudSpendRow({
    required this.name,
    required this.service,
    required this.month,
    required this.ever,
    required this.style,
  });

  final String name;
  final String service;
  final String month;
  final String ever;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 16,
    runSpacing: 4,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(name, style: style.copyWith(fontWeight: FontWeight.w700)),
      Text(service, style: style),
      Text(month, style: style),
      Text(ever, style: style.copyWith(color: const Color(0x99FFFFFF))),
    ],
  );
}
