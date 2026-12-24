import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/theme/app_icons.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../usage_format.dart';
import '../expense.dart';

/// How the expenses are written and drawn, in one place.

IconData expenseIcon(ExpenseCategory c) => switch (c) {
  ExpenseCategory.electricity => AppIcons.zap,
  ExpenseCategory.gas => AppIcons.gas,
  ExpenseCategory.water => AppIcons.water,
  ExpenseCategory.internet => AppIcons.wifi,
  ExpenseCategory.phone => AppIcons.smartphone,
  ExpenseCategory.home => AppIcons.home,
  ExpenseCategory.insurance => AppIcons.shieldCheck,
  ExpenseCategory.entertainment => AppIcons.entertainment,
  ExpenseCategory.software => AppIcons.code,
  ExpenseCategory.transport => AppIcons.transport,
  ExpenseCategory.health => AppIcons.health,
  ExpenseCategory.other => AppIcons.otherExpense,
};

Color expenseKindColor(ExpenseKind k) => switch (k) {
  ExpenseKind.bill => HudTheme.accentGlow,
  ExpenseKind.subscription => HudTheme.violetSoft,
  ExpenseKind.other => HudTheme.ok,
  ExpenseKind.salary => HudTheme.ok,
  ExpenseKind.contract => HudTheme.violetSoft,
  ExpenseKind.management => HudTheme.accentGlow,
  ExpenseKind.income => _sky,
};

const _sky = Color(0xFF38BDF8);

/// The sign of a row: an expense says its category, an income its kind.
IconData entryIcon(Expense e) =>
    e.kind.isIncome ? incomeIcon(e.kind) : expenseIcon(e.category);

IconData incomeIcon(ExpenseKind k) => switch (k) {
  ExpenseKind.salary => AppIcons.salary,
  ExpenseKind.contract => AppIcons.contract,
  ExpenseKind.management => AppIcons.management,
  _ => AppIcons.income,
};

String formatAmount(double v, String currency) =>
    currency == 'EUR' ? formatEur(v) : '${formatEur(v).substring(2)} $currency';

/// «24 gen», with the year when it is not [now]'s.
String expenseDay(BuildContext context, DateTime d, DateTime now) {
  final locale = Localizations.localeOf(context).toString();
  return d.year == now.year
      ? DateFormat.MMMd(locale).format(d)
      : DateFormat.yMMMd(locale).format(d);
}

/// «oggi», «domani», «fra 6 giorni», «3 giorni fa».
String expenseWhen(AppLocalizations l, DateTime day, DateTime now) {
  // Through UTC: with the summer time a day has 23 hours.
  final days = DateTime.utc(
    day.year,
    day.month,
    day.day,
  ).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
  if (days == 0) return l.expToday;
  if (days == 1) return l.expTomorrow;
  return days > 0 ? l.expInDays(days) : l.expDaysAgo(-days);
}

String recurrenceName(AppLocalizations l, Recurrence? r) {
  if (r == null) return l.expOnce;
  return l.expEvery(r.unit.name, r.count);
}
