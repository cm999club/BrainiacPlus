/// What the expenses add up to. Only euros: another currency is listed and
/// named, never converted with a made-up rate.
library;

import 'expense.dart';

/// One payment on its day.
typedef Payment = ({Expense expense, DateTime day});

class ExpenseMonth {
  const ExpenseMonth(this.month, this.byKind);

  /// Its first day.
  final DateTime month;
  final Map<ExpenseKind, double> byKind;

  double get total => byKind.values.fold(0, (a, b) => a + b);
}

class ExpenseFigures {
  const ExpenseFigures({
    required this.month,
    required this.monthLeft,
    required this.fixedPerMonth,
    required this.year,
    required this.months,
    required this.categories,
    required this.upcoming,
    required this.overdue,
    required this.foreign,
  });

  /// This calendar month: all of it, and what is still to pay.
  final double month;
  final double monthLeft;

  /// What comes back, spread over the months at today's prices.
  final double fixedPerMonth;

  /// This calendar year, payments to come included.
  final double year;

  /// Eight months behind and three ahead of this one.
  final List<ExpenseMonth> months;

  /// This calendar year by category, the largest first.
  final List<(ExpenseCategory, double)> categories;

  /// The next [upcomingDays] days, in order; not what is overdue.
  final List<Payment> upcoming;

  /// To pay, with their day gone by.
  final List<Payment> overdue;

  /// How many are left out of the totals because of their currency.
  final int foreign;

  static const upcomingDays = 45;

  factory ExpenseFigures.of(List<Expense> expenses, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final euros = [
      for (final e in expenses)
        if (e.inEuro) e,
    ];
    double sum(Expense e, DateTime from, DateTime to) =>
        e.between(from, to).length * e.amount;

    final month = DateTime(now.year, now.month);
    final next = DateTime(now.year, now.month + 1);
    final year = DateTime(now.year);
    final nextYear = DateTime(now.year + 1);
    var left = 0.0;
    for (final e in euros) {
      left += e.every == null
          ? (e.paid ? 0 : sum(e, month, next))
          : sum(e, today, next);
    }
    final categories = <ExpenseCategory, double>{};
    for (final e in euros) {
      final v = sum(e, year, nextYear);
      if (v > 0) categories[e.category] = (categories[e.category] ?? 0) + v;
    }
    final soon = DateTime(now.year, now.month, now.day + upcomingDays);
    final upcoming = <Payment>[
      for (final e in expenses)
        if (!e.paid)
          for (final d in e.between(today, soon)) (expense: e, day: d),
    ]..sort((a, b) => a.day.compareTo(b.day));
    return ExpenseFigures(
      month: euros.fold(0, (t, e) => t + sum(e, month, next)),
      monthLeft: left,
      fixedPerMonth: euros.fold(
        0,
        (t, e) => t + (e.endedBy(now) ? 0 : e.yearly / 12),
      ),
      year: categories.values.fold(0, (a, b) => a + b),
      months: [
        for (var i = -8; i <= 3; i++)
          () {
            final from = DateTime(now.year, now.month + i);
            final to = DateTime(now.year, now.month + i + 1);
            final by = <ExpenseKind, double>{};
            for (final e in euros) {
              final v = sum(e, from, to);
              if (v > 0) by[e.kind] = (by[e.kind] ?? 0) + v;
            }
            return ExpenseMonth(from, by);
          }(),
      ],
      categories: [for (final c in categories.entries) (c.key, c.value)]
        ..sort((a, b) => b.$2.compareTo(a.$2)),
      upcoming: upcoming,
      overdue: [
        for (final e in expenses)
          if (e.every == null && !e.paid && e.date.isBefore(today))
            (expense: e, day: e.date),
      ]..sort((a, b) => a.day.compareTo(b.day)),
      foreign: expenses.length - euros.length,
    );
  }
}
