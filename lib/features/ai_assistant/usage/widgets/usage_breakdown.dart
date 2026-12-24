import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/model_logo.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../usage_format.dart';
import '../usage_ledger.dart';
import '../usage_pricing.dart';
import 'usage_panel.dart';

enum UsageGroup { model, project, activity }

/// Who did the work: the same records by model, by project or by the way
/// they were asked, each with its share and what it saved.
class UsageBreakdown extends StatefulWidget {
  const UsageBreakdown({
    super.key,
    required this.records,
    required this.settings,
    this.filter,
    required this.onClearFilter,
  });

  final List<UsageRecord> records;
  final UsageSettings settings;

  /// The chosen bar's name, when the records are only that bar's.
  final String? filter;
  final VoidCallback onClearFilter;

  @override
  State<UsageBreakdown> createState() => _UsageBreakdownState();
}

class _UsageBreakdownState extends State<UsageBreakdown> {
  static const _short = 5;

  UsageGroup _group = UsageGroup.model;
  bool _all = false;

  String? _keyOf(UsageRecord r) => switch (_group) {
    UsageGroup.model => r.model,
    UsageGroup.project => r.project,
    UsageGroup.activity => r.source,
  };

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final s = widget.settings;
    final rows = UsageTotals.groupedBy(widget.records, _keyOf).entries.toList()
      ..sort((a, b) => b.value.cloudEur(s).compareTo(a.value.cloudEur(s)));
    final whole = UsageTotals.of(widget.records).cloudEur(s);
    final shown = _all ? rows : rows.take(_short).toList();
    return UsagePanel(
      title: l.usWhere,
      icon: AppIcons.agents,
      trailing: UsageSwitch<UsageGroup>(
        values: UsageGroup.values,
        selected: _group,
        label: (g) => l.usGroupName(g.name),
        onSelected: (g) => setState(() {
          _group = g;
          _all = false;
        }),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.filter case final f?)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    f,
                    style: UsageInk.body.copyWith(fontWeight: FontWeight.w600),
                  ),
                  TextButton.icon(
                    key: const ValueKey('usage.filter.clear'),
                    onPressed: widget.onClearFilter,
                    icon: const Icon(AppIcons.close, size: 14),
                    label: Text(l.usWholePeriod),
                  ),
                ],
              ),
            ),
          if (rows.isEmpty) Text(l.usNonePeriod, style: UsageInk.note),
          for (final e in shown)
            _Row(
              key: ValueKey('usage.row.${e.key}'),
              mark: _mark(e.key),
              name: _name(l, e.key),
              totals: e.value,
              share: whole <= 0 ? 0 : e.value.cloudEur(s) / whole,
              settings: s,
            ),
          if (rows.length > _short)
            TextButton(
              onPressed: () => setState(() => _all = !_all),
              child: Text(_all ? l.usShowLess : l.usShowAll(rows.length)),
            ),
        ],
      ),
    );
  }

  String _name(AppLocalizations l, String? key) => switch (_group) {
    UsageGroup.model => key ?? l.usUnknownModel,
    UsageGroup.project => key == null ? l.baNoProject : p.basename(key),
    UsageGroup.activity => l.usSourceName(key ?? ''),
  };

  Widget _mark(String? key) {
    Widget icon(IconData i) => Icon(i, size: 20, color: UsageInk.soft);
    return switch (_group) {
      UsageGroup.model => ModelMark(
        model: key,
        size: 22,
        fallback: icon(AppIcons.cpu),
      ),
      UsageGroup.project => icon(key == null ? AppIcons.chat : AppIcons.folder),
      UsageGroup.activity => icon(switch (key) {
        'chat' => AppIcons.chat,
        'background' => AppIcons.repeat,
        'team' => AppIcons.agents,
        _ => AppIcons.ai,
      }),
    };
  }
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.mark,
    required this.name,
    required this.totals,
    required this.share,
    required this.settings,
  });

  final Widget mark;
  final String name;
  final UsageTotals totals;
  final double share;
  final UsageSettings settings;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final t = totals;
    final saved = t.savingsEur(settings);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 24, child: Center(child: mark)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: UsageInk.body.copyWith(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text('${(share * 100).round()} %', style: UsageInk.note),
                      const SizedBox(width: 12),
                      ConstrainedBox(
                        constraints: const BoxConstraints(minWidth: 68),
                        child: Text(
                          '${t.anyEstimate || t.energyEstimated(settings) ? '~' : ''}'
                          '${formatEur(saved)}',
                          textAlign: TextAlign.end,
                          style: UsageInk.body.copyWith(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: saved < 0 ? HudTheme.amber : HudTheme.ok,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  UsageBar(share: share, color: HudTheme.violetSoft),
                  const SizedBox(height: 5),
                  Text(
                    [
                      l.usRowLine(
                        '${t.anyEstimate ? '~' : ''}'
                        '${formatTokenCount(t.completionTokens)}',
                        formatSpan(t.durationMs),
                      ),
                      if (!t.energyUnknown(settings))
                        formatEnergy(t.energyWhWith(settings)),
                    ].join(' · '),
                    style: UsageInk.note,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
