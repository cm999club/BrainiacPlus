import 'dart:math' as math;

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/theme/app_icons.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../usage_format.dart';
import '../../widgets/usage_panel.dart';
import '../expense.dart';
import '../expense_figures.dart';
import 'expense_words.dart';

/// The three figures of the section, with what is late said first.
class ExpenseHero extends StatelessWidget {
  const ExpenseHero({
    super.key,
    required this.figures,
    required this.now,
    required this.cloudUsd,
  });

  final ExpenseFigures figures;
  final DateTime now;

  /// What the projects' cloud engines cost this month: said, not summed.
  final double cloudUsd;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final f = figures;
    final late = f.overdue.fold(
      0.0,
      (t, p) => t + (p.expense.inEuro ? p.expense.amount : 0),
    );
    final cells = [
      _Cell(
        label: l.expThisMonth,
        value: formatEur(f.month),
        note: f.monthLeft > 0
            ? l.expStillToPay(formatEur(f.monthLeft))
            : f.month > 0
            ? l.expAllPaid
            : l.expNothingThisMonth,
        main: true,
      ),
      _Cell(
        label: l.expFixed,
        value: formatEur(f.fixedPerMonth),
        note: l.expFixedNote(formatEur(f.fixedPerMonth * 12)),
      ),
      _Cell(
        label: l.expYear('${now.year}'),
        value: formatEur(f.year),
        note: l.expYearNote,
      ),
    ];
    return UsagePanel(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (f.overdue.isNotEmpty) ...[
            Row(
              children: [
                const Icon(AppIcons.warning, size: 16, color: HudTheme.amber),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l.expOverdue(f.overdue.length, formatEur(late)),
                    key: const ValueKey('expenses.overdue'),
                    style: UsageInk.body.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
          ],
          LayoutBuilder(
            builder: (context, c) => c.maxWidth < 700
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (i, cell) in cells.indexed) ...[
                        if (i > 0) const SizedBox(height: 18),
                        cell,
                      ],
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (final (i, cell) in cells.indexed) ...[
                        if (i > 0) const SizedBox(width: 24),
                        Expanded(flex: i == 0 ? 4 : 3, child: cell),
                      ],
                    ],
                  ),
          ),
          if (cloudUsd > 0 || f.foreign > 0) ...[
            const SizedBox(height: 16),
            Text(
              [
                if (cloudUsd > 0)
                  l.expCloudToo(formatEur(cloudUsd).substring(2)),
                if (f.foreign > 0) l.expForeign(f.foreign),
              ].join(' '),
              style: UsageInk.note,
            ),
          ],
        ],
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({
    required this.label,
    required this.value,
    required this.note,
    this.main = false,
  });

  final String label;
  final String value;
  final String note;
  final bool main;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: UsageInk.body.copyWith(color: UsageInk.soft)),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: TextStyle(
              color: Colors.white,
              fontSize: main ? 44 : 26,
              height: 1.15,
              fontWeight: FontWeight.w700,
              fontFeatures: UsageInk.figures,
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(note, style: UsageInk.note),
      ],
    ),
  );
}

/// The year around today, month by month, by kind. What has yet to come is
/// paler: it is a forecast from what is written here.
class ExpenseMonths extends StatelessWidget {
  const ExpenseMonths({super.key, required this.figures, required this.now});

  final ExpenseFigures figures;
  final DateTime now;

  static const _height = 130.0;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final locale = Localizations.localeOf(context).toString();
    final peak = figures.months.fold(0.0, (m, x) => math.max(m, x.total));
    final current = DateTime(now.year, now.month);
    return UsagePanel(
      title: l.expMonths,
      icon: AppIcons.calendarRange,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final m in figures.months)
                Expanded(
                  child: Tooltip(
                    message: [
                      '${DateFormat.yMMMM(locale).format(m.month)}: '
                          '${formatEur(m.total)}',
                      for (final k in ExpenseKind.values)
                        if (m.byKind[k] case final v?)
                          '${l.expKinds(k.name)} ${formatEur(v)}',
                    ].join('\n'),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: Column(
                        children: [
                          SizedBox(
                            height: _height,
                            child: Opacity(
                              opacity: m.month.isAfter(current) ? 0.45 : 1,
                              child: _bar(m, peak),
                            ),
                          ),
                          const SizedBox(height: 6),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              DateFormat.MMM(locale).format(m.month),
                              style: UsageInk.note.copyWith(
                                color: m.month == current
                                    ? Colors.white
                                    : UsageInk.soft,
                                fontWeight: m.month == current
                                    ? FontWeight.w700
                                    : null,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              for (final k in ExpenseKind.values)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: expenseKindColor(k),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(l.expKinds(k.name), style: UsageInk.note),
                  ],
                ),
              Text(l.expForecastNote, style: UsageInk.note),
            ],
          ),
        ],
      ),
    );
  }

  Widget _bar(ExpenseMonth m, double peak) => Align(
    alignment: Alignment.bottomCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 44),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(5)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (m.total == 0)
              Container(height: 2, color: Colors.white.withValues(alpha: 0.2)),
            for (final k in ExpenseKind.values.reversed)
              if (m.byKind[k] case final v?)
                Container(
                  height: math.max(2, v / peak * (_height - 4)),
                  color: expenseKindColor(k),
                ),
          ],
        ),
      ),
    ),
  );
}

/// What is due: first what is late, then the next weeks.
class ExpenseUpcoming extends StatelessWidget {
  const ExpenseUpcoming({
    super.key,
    required this.figures,
    required this.now,
    required this.onPaid,
  });

  final ExpenseFigures figures;
  final DateTime now;
  final ValueChanged<Expense> onPaid;

  static const _most = 8;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final rows = [...figures.overdue, ...figures.upcoming];
    return UsagePanel(
      title: l.expUpcoming,
      icon: AppIcons.scheduledWork,
      child: rows.isEmpty
          ? Text(
              l.expNoUpcoming(ExpenseFigures.upcomingDays),
              style: UsageInk.body.copyWith(color: UsageInk.soft),
            )
          : Column(
              children: [
                for (final (i, p) in rows.take(_most).indexed) ...[
                  if (i > 0) const SizedBox(height: 12),
                  _row(context, l, p, late: i < figures.overdue.length),
                ],
                if (rows.length > _most) ...[
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      l.expMore(rows.length - _most),
                      style: UsageInk.note,
                    ),
                  ),
                ],
              ],
            ),
    );
  }

  Widget _row(
    BuildContext context,
    AppLocalizations l,
    Payment p, {
    required bool late,
  }) {
    final e = p.expense;
    return Row(
      children: [
        Icon(
          late ? AppIcons.warning : expenseIcon(e.category),
          size: 18,
          color: late ? HudTheme.amber : expenseKindColor(e.kind),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                e.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: UsageInk.body,
              ),
              Text(
                '${expenseDay(context, p.day, now)} · '
                '${expenseWhen(l, p.day, now)}',
                style: UsageInk.note.copyWith(
                  color: late ? HudTheme.amber : null,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Text(
          formatAmount(e.amount, e.currency),
          style: UsageInk.body.copyWith(fontWeight: FontWeight.w600),
        ),
        if (e.every == null)
          IconButton(
            key: ValueKey('expense.pay.${e.id}'),
            tooltip: l.expMarkPaid(e.name),
            icon: const Icon(AppIcons.check, size: 18, color: HudTheme.ok),
            onPressed: () => onPaid(e),
          )
        else
          const SizedBox(width: 48),
      ],
    );
  }
}

/// Where the money of the year goes.
class ExpenseCategories extends StatelessWidget {
  const ExpenseCategories({
    super.key,
    required this.figures,
    required this.now,
  });

  final ExpenseFigures figures;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final top = figures.categories.first.$2;
    return UsagePanel(
      title: l.expWhere('${now.year}'),
      icon: AppIcons.savings,
      child: Column(
        children: [
          for (final (i, (c, v)) in figures.categories.indexed) ...[
            if (i > 0) const SizedBox(height: 12),
            MergeSemantics(
              child: Column(
                children: [
                  Row(
                    children: [
                      Icon(expenseIcon(c), size: 15, color: UsageInk.soft),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l.expCategory(c.name),
                          style: UsageInk.body,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          '${formatEur(v)} · ${(v / figures.year * 100).round()} %',
                          textAlign: TextAlign.end,
                          style: UsageInk.note,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  UsageBar(share: v / top, color: HudTheme.violetSoft),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Every expense, by kind. A click opens it.
class ExpenseList extends StatefulWidget {
  const ExpenseList({
    super.key,
    required this.expenses,
    required this.now,
    required this.onOpen,
    required this.onPaid,
    required this.onEnd,
    required this.onRemove,
    required this.onOpenPdf,
  });

  final List<Expense> expenses;
  final DateTime now;
  final ValueChanged<Expense> onOpen;
  final ValueChanged<Expense> onPaid;
  final ValueChanged<Expense> onEnd;
  final ValueChanged<Expense> onRemove;
  final ValueChanged<Expense> onOpenPdf;

  @override
  State<ExpenseList> createState() => _ExpenseListState();
}

class _ExpenseListState extends State<ExpenseList> {
  ExpenseKind? _kind;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final now = widget.now;
    // What is to pay first, by day; then what is over, the latest first.
    final open = <(DateTime, Expense)>[];
    final over = <Expense>[];
    for (final e in widget.expenses) {
      if (_kind != null && e.kind != _kind) continue;
      final next = e.next(now);
      next == null ? over.add(e) : open.add((next, e));
    }
    open.sort((a, b) => a.$1.compareTo(b.$1));
    over.sort((a, b) => b.date.compareTo(a.date));
    final rows = [for (final (_, e) in open) e, ...over];
    return UsagePanel(
      title: l.expAll,
      icon: AppIcons.listChecks,
      trailing: UsageSwitch<ExpenseKind?>(
        values: const [null, ...ExpenseKind.values],
        selected: _kind,
        label: (k) => k == null ? l.expEverything : l.expKinds(k.name),
        onSelected: (k) => setState(() => _kind = k),
      ),
      child: rows.isEmpty
          ? Text(
              l.expNoneOfKind,
              style: UsageInk.body.copyWith(color: UsageInk.soft),
            )
          : Material(
              type: MaterialType.transparency,
              child: Column(
                children: [
                  for (final (i, e) in rows.indexed) ...[
                    if (i > 0)
                      Divider(
                        height: 1,
                        color: Colors.white.withValues(alpha: 0.07),
                      ),
                    _Row(e, list: widget),
                  ],
                ],
              ),
            ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.e, {required this.list});

  final Expense e;
  final ExpenseList list;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final now = list.now;
    final next = e.next(now);
    final late = e.every == null && next != null && _before(next, now);
    final ended = e.every != null && next == null;
    final kwh = e.bill?.kwh;
    final facts = [
      if (e.every != null)
        recurrenceName(l, e.every)
      else
        l.expCategory(e.category.name),
      if (ended)
        l.expEnded
      else if (e.every == null && e.paid)
        l.expPaidOn(expenseDay(context, e.date, now))
      else if (next != null)
        '${expenseDay(context, next, now)} (${expenseWhen(l, next, now)})',
      if (kwh != null) '${formatPlain(kwh)} kWh',
    ];
    return InkWell(
      key: ValueKey('expense.row.${e.id}'),
      borderRadius: BorderRadius.circular(10),
      onTap: () => list.onOpen(e),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 0, 8),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: expenseKindColor(e.kind).withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                expenseIcon(e.category),
                size: 17,
                color: expenseKindColor(e.kind),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    e.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: UsageInk.body.copyWith(
                      fontWeight: FontWeight.w600,
                      color: next == null ? UsageInk.soft : null,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    facts.join(' · '),
                    style: UsageInk.note.copyWith(
                      color: late ? HudTheme.amber : null,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text(
              formatAmount(e.amount, e.currency),
              style: UsageInk.body.copyWith(
                fontWeight: FontWeight.w600,
                color: next == null ? UsageInk.soft : null,
              ),
            ),
            PopupMenuButton<VoidCallback>(
              key: ValueKey('expense.menu.${e.id}'),
              tooltip: l.expActions(e.name),
              icon: Icon(AppIcons.moreVert, size: 18, color: UsageInk.soft),
              onSelected: (f) => f(),
              itemBuilder: (_) => [
                if (e.every == null)
                  PopupMenuItem(
                    value: () => list.onPaid(e),
                    child: Text(e.paid ? l.expNotPaid : l.expPaid),
                  )
                else
                  PopupMenuItem(
                    value: () => list.onEnd(e),
                    child: Text(ended ? l.expResume : l.expEnd),
                  ),
                if (e.bill?.pdf != null)
                  PopupMenuItem(
                    value: () => list.onOpenPdf(e),
                    child: Text(l.expOpenPdf),
                  ),
                PopupMenuItem(
                  value: () => list.onOpen(e),
                  child: Text(l.expEdit),
                ),
                PopupMenuItem(
                  value: () => list.onRemove(e),
                  child: Text(l.expRemove),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static bool _before(DateTime d, DateTime now) =>
      d.isBefore(DateTime(now.year, now.month, now.day));
}
