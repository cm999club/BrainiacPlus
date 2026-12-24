/// The person's own expenses: bills, subscriptions and anything else that
/// comes back or has to be paid by a day; and what comes in, which is
/// written and repeated in the same way.
library;

enum ExpenseKind {
  bill,
  subscription,
  other,
  salary,
  contract,
  management,
  income;

  /// Money that comes in: never in the same sum as the others.
  bool get isIncome => index >= salary.index;

  static const spending = [bill, subscription, other];
  static const earning = [salary, contract, management, income];
}

enum ExpenseCategory {
  electricity,
  gas,
  water,
  internet,
  phone,
  home,
  insurance,
  entertainment,
  software,
  transport,
  health,
  other;

  static const bills = {electricity, gas, water, internet, phone, home};
}

/// Every how long an expense comes back: [count] weeks, months or years.
class Recurrence {
  const Recurrence(this.count, this.unit) : assert(count > 0);

  final int count;
  final RecurrenceUnit unit;

  static const weekly = Recurrence(1, RecurrenceUnit.week);
  static const monthly = Recurrence(1, RecurrenceUnit.month);
  static const bimonthly = Recurrence(2, RecurrenceUnit.month);
  static const quarterly = Recurrence(3, RecurrenceUnit.month);
  static const halfYearly = Recurrence(6, RecurrenceUnit.month);
  static const yearly = Recurrence(1, RecurrenceUnit.year);

  /// What the form offers; a different one read from a file stays as it is.
  static const choices = [
    weekly,
    monthly,
    bimonthly,
    quarterly,
    halfYearly,
    yearly,
  ];

  /// How many times in a year, on average.
  double get perYear => switch (unit) {
    RecurrenceUnit.day => 365.25 / count,
    RecurrenceUnit.week => 365.25 / 7 / count,
    RecurrenceUnit.month => 12 / count,
    RecurrenceUnit.year => 1 / count,
  };

  /// The [n]th time after [first]. The day of the month is the first one's:
  /// from 31 January it goes 28 February, 31 March, never 3 March.
  DateTime occurrence(DateTime first, int n) {
    switch (unit) {
      case RecurrenceUnit.day:
        return DateTime(first.year, first.month, first.day + n * count);
      case RecurrenceUnit.week:
        return DateTime(first.year, first.month, first.day + 7 * n * count);
      case RecurrenceUnit.month || RecurrenceUnit.year:
        final months = n * count * (unit == RecurrenceUnit.year ? 12 : 1);
        final month = DateTime(first.year, first.month + months);
        final last = DateTime(month.year, month.month + 1, 0).day;
        return DateTime(
          month.year,
          month.month,
          first.day > last ? last : first.day,
        );
    }
  }

  Map<String, Object> toJson() => {'count': count, 'unit': unit.name};

  static Recurrence? fromJson(Object? json) {
    if (json is! Map) return null;
    final count = json['count'];
    final unit = RecurrenceUnit.values.asNameMap()[json['unit']];
    return count is int && count > 0 && count < 1000 && unit != null
        ? Recurrence(count, unit)
        : null;
  }

  @override
  bool operator ==(Object other) =>
      other is Recurrence && other.count == count && other.unit == unit;

  @override
  int get hashCode => Object.hash(count, unit);
}

enum RecurrenceUnit { day, week, month, year }

/// What only a bill has.
class BillDetails {
  const BillDetails({
    this.number,
    this.issued,
    this.from,
    this.to,
    this.kwh,
    this.smc,
    this.tariff,
    this.pdf,
  });

  final String? number;
  final DateTime? issued;
  final DateTime? from;
  final DateTime? to;
  final double? kwh;
  final double? smc;

  /// €/kWh, taxes included, of one more kWh.
  final double? tariff;

  /// The name of the copy kept in the app's folder (its SHA-256).
  final String? pdf;

  Map<String, Object> toJson() => {
    'number': ?number,
    'issued': ?_day(issued),
    'from': ?_day(from),
    'to': ?_day(to),
    'kwh': ?kwh,
    'smc': ?smc,
    'tariff': ?tariff,
    'pdf': ?pdf,
  };

  static BillDetails? fromJson(Object? json) {
    if (json is! Map) return null;
    final pdf = json['pdf'];
    return BillDetails(
      number: json['number'] is String ? json['number'] as String : null,
      issued: _date(json['issued']),
      from: _date(json['from']),
      to: _date(json['to']),
      kwh: _positive(json['kwh']),
      smc: _positive(json['smc']),
      tariff: _positive(json['tariff']),
      // It becomes a path: only a name the app itself could have written.
      pdf: pdf is String && RegExp(r'^[0-9a-f]{64}\.pdf$').hasMatch(pdf)
          ? pdf
          : null,
    );
  }
}

/// An expense, or an income when its [kind] is one.
class Expense {
  const Expense({
    required this.id,
    required this.kind,
    required this.name,
    required this.amount,
    required this.date,
    this.category = ExpenseCategory.other,
    this.currency = 'EUR',
    this.every,
    this.ended,
    this.paid = false,
    this.note = '',
    this.source,
    this.bill,
  });

  final String id;
  final ExpenseKind kind;
  final String name;
  final double amount;
  final ExpenseCategory category;

  /// ISO code. Only euros enter the totals: no rate is made up.
  final String currency;

  /// When it is due; for one that comes back, a day it was or will be paid.
  final DateTime date;

  /// Null: once.
  final Recurrence? every;

  /// It no longer comes back after this day (a cancelled subscription).
  final DateTime? ended;

  /// Paid, or received; only for what happens once.
  final bool paid;
  final String note;

  /// Where an imported one comes from («google:Google One»): importing again
  /// updates it instead of adding a second one.
  final String? source;
  final BillDetails? bill;

  bool get inEuro => currency == 'EUR';

  bool endedBy(DateTime day) =>
      ended != null && ended!.isBefore(DateTime(day.year, day.month, day.day));

  /// A year of it at today's price; 0 for what is paid once.
  double get yearly => amount * (every?.perYear ?? 0);

  /// The days it is paid from [from] included to [to] excluded.
  Iterable<DateTime> between(DateTime from, DateTime to) sync* {
    final every = this.every;
    if (every == null) {
      if (!date.isBefore(from) && date.isBefore(to)) yield date;
      return;
    }
    for (var n = _firstFrom(from, every); ; n++) {
      final d = every.occurrence(date, n);
      if (!d.isBefore(to) || (ended != null && d.isAfter(ended!))) return;
      if (!d.isBefore(from)) yield d;
    }
  }

  /// The first repetition that may be on or after [from]; never before the
  /// first payment known.
  int _firstFrom(DateTime from, Recurrence every) {
    if (!date.isBefore(from)) return 0;
    final days = from.difference(date).inDays;
    final n = (days / 365.25 * every.perYear).floor() - 1;
    return n < 0 ? 0 : n;
  }

  /// The next payment from [today] on; for something paid once, its day
  /// while it is not paid, also if it has passed.
  DateTime? next(DateTime today) {
    if (every == null) return paid ? null : date;
    final day = DateTime(today.year, today.month, today.day);
    final horizon = DateTime(day.year + 1 + every!.count, day.month, day.day);
    return between(
      day,
      horizon.isAfter(date) ? horizon : _after(date),
    ).firstOrNull;
  }

  static DateTime _after(DateTime d) => DateTime(d.year, d.month, d.day + 1);

  Expense copyWith({
    bool? paid,
    DateTime? ended,
    bool reopen = false,
    double? amount,
    BillDetails? bill,
  }) => Expense(
    id: id,
    kind: kind,
    name: name,
    amount: amount ?? this.amount,
    date: date,
    category: category,
    currency: currency,
    every: every,
    ended: reopen ? null : ended ?? this.ended,
    paid: paid ?? this.paid,
    note: note,
    source: source,
    bill: bill ?? this.bill,
  );

  Map<String, Object> toJson() => {
    'id': id,
    'kind': kind.name,
    'name': name,
    'amount': amount,
    'category': category.name,
    if (!inEuro) 'currency': currency,
    'date': _day(date)!,
    'every': ?every?.toJson(),
    'ended': ?_day(ended),
    if (paid) 'paid': true,
    if (note.isNotEmpty) 'note': note,
    'source': ?source,
    'bill': ?bill?.toJson(),
  };

  /// Null when the row cannot be an expense.
  static Expense? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'], name = json['name'], amount = json['amount'];
    final kind = ExpenseKind.values.asNameMap()[json['kind']];
    final date = _date(json['date']);
    if (id is! String || name is! String || kind == null || date == null) {
      return null;
    }
    if (amount is! num || !amount.isFinite || amount < 0) return null;
    final currency = json['currency'];
    return Expense(
      id: id,
      kind: kind,
      name: name,
      amount: amount.toDouble(),
      category:
          ExpenseCategory.values.asNameMap()[json['category']] ??
          ExpenseCategory.other,
      currency: currency is String ? currency : 'EUR',
      date: date,
      every: Recurrence.fromJson(json['every']),
      ended: _date(json['ended']),
      paid: json['paid'] == true,
      note: json['note'] is String ? json['note'] as String : '',
      source: json['source'] is String ? json['source'] as String : null,
      bill: BillDetails.fromJson(json['bill']),
    );
  }
}

/// «2027-01-31»: a day, with no hour that a time zone could move.
String? _day(DateTime? d) => d == null
    ? null
    : '${d.year.toString().padLeft(4, '0')}-'
          '${d.month.toString().padLeft(2, '0')}-'
          '${d.day.toString().padLeft(2, '0')}';

DateTime? _date(Object? text) {
  if (text is! String || text.length != 10) return null;
  final d = DateTime.tryParse(text);
  return d == null ? null : DateTime(d.year, d.month, d.day);
}

double? _positive(Object? v) =>
    v is num && v.isFinite && v > 0 ? v.toDouble() : null;
