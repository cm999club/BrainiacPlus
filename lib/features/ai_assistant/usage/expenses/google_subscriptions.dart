/// The subscriptions paid through Google Play, as Google exports them: the
/// same JSON whether it comes from the Data Portability API or from a file
/// of Google Takeout.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'expense.dart';

class GoogleSubscription {
  const GoogleSubscription({
    required this.title,
    this.amount,
    this.currency = 'EUR',
    this.every,
    this.renews,
    this.expires,
    this.state,
    this.since,
  });

  final String title;

  /// Null when the export does not say the price.
  final double? amount;
  final String currency;
  final Recurrence? every;
  final DateTime? renews;
  final DateTime? expires;
  final String? state;

  /// The first payment known, when there is more than the last one to read.
  final DateTime? since;

  String get source => 'google:$title';

  /// Whether it still renews. The state is free text in Google's reference:
  /// it is believed only when it says that it is over, and the dates decide
  /// the rest.
  bool active(DateTime now) {
    final s = state?.toLowerCase() ?? '';
    if (RegExp('cancel|expired|ended|inactive').hasMatch(s)) return false;
    final today = DateTime(now.year, now.month, now.day);
    if (renews != null && !renews!.isBefore(today)) return true;
    if (expires != null) return !expires!.isBefore(today);
    return renews == null;
  }

  /// As an expense; [old] is the one imported before, whose name, category
  /// and note belong to the person.
  Expense toExpense({required String id, required DateTime now, Expense? old}) {
    final end = expires ?? renews;
    return Expense(
      id: old?.id ?? id,
      kind: ExpenseKind.subscription,
      name: old?.name ?? title,
      amount: amount ?? old?.amount ?? 0,
      currency: amount == null ? old?.currency ?? currency : currency,
      category: old?.category ?? _category(title),
      date: _first(old) ?? DateTime(now.year, now.month, now.day),
      every: every ?? old?.every ?? Recurrence.monthly,
      ended: active(now)
          ? null
          : (end != null && end.isBefore(now)
                ? end
                : old?.ended ?? DateTime(now.year, now.month, now.day - 1)),
      note: old?.note ?? '',
      source: source,
    );
  }

  /// The oldest payment that leads to the next one: starting from it, the
  /// months already paid stay in the totals when the list is read again.
  DateTime? _first(Expense? old) {
    final next = renews ?? since;
    final every = this.every;
    if (next != null && every != null) {
      for (final day in [if (old?.every == every) ?old?.date, ?since]) {
        for (var n = 0; n <= 400; n++) {
          final d = every.occurrence(day, n);
          if (d == next) return day;
          if (d.isAfter(next)) break;
        }
      }
    }
    return next ?? expires ?? old?.date;
  }

  static ExpenseCategory _category(String title) =>
      RegExp(
        'youtube|netflix|spotify|disney|music|tv|dazn|prime|play pass|game',
        caseSensitive: false,
      ).hasMatch(title)
      ? ExpenseCategory.entertainment
      : ExpenseCategory.software;
}

/// The file is not an export that this app can read.
class GoogleExportException implements Exception {
  const GoogleExportException();
}

const _maxEntry = 20 * 1024 * 1024;

/// Reads a `.zip` of the export or one of its `.json`. The names of files
/// and folders change with the account's language, so what counts is what
/// is inside. Throws [GoogleExportException] when there is no JSON at all.
List<GoogleSubscription> readGoogleExport(Uint8List bytes) {
  final texts = <String>[];
  if (bytes.length > 4 && bytes[0] == 0x50 && bytes[1] == 0x4B) {
    texts.addAll(_jsonInZip(bytes));
  } else if (bytes.length <= _maxEntry) {
    texts.add(utf8.decode(bytes, allowMalformed: true));
  }
  var understood = false;
  final found = <String, GoogleSubscription>{};
  for (final text in texts) {
    final Object? json;
    try {
      json = jsonDecode(text.startsWith('\uFEFF') ? text.substring(1) : text);
    } on FormatException {
      continue;
    }
    understood = true;
    for (final s in _subscriptions(json, 0)) {
      // The same one taken up again after a break: the latest counts.
      final before = found[s.title];
      if (before == null || !_when(s).isBefore(_when(before))) {
        found[s.title] = s;
      }
    }
  }
  if (!understood) throw const GoogleExportException();
  return found.values.toList();
}

DateTime _when(GoogleSubscription s) => s.renews ?? s.expires ?? DateTime(1970);

Iterable<GoogleSubscription> _subscriptions(Object? json, int depth) sync* {
  if (depth > 6) return;
  if (json is List) {
    for (final e in json) {
      yield* _subscriptions(e, depth + 1);
    }
  } else if (json is Map) {
    final inner = json['subscription'];
    if (inner is Map) {
      if (_one(inner) case final s?) yield s;
    } else if (json['doc'] is Map &&
        (json.containsKey('renewalDate') ||
            json.containsKey('expirationDate') ||
            json.containsKey('pricing'))) {
      if (_one(json) case final s?) yield s;
    } else {
      for (final e in json.values) {
        if (e is List || e is Map) yield* _subscriptions(e, depth + 1);
      }
    }
  }
}

GoogleSubscription? _one(Map<Object?, Object?> s) {
  final doc = s['doc'];
  final title = doc is Map ? doc['title'] : null;
  if (title is! String || title.trim().isEmpty) return null;
  var pricing = s['pricing'];
  // Several when it had a trial or a launch price: the last is the current.
  if (pricing is List) pricing = pricing.lastOrNull;
  (double, String)? price;
  Recurrence? every;
  if (pricing is Map) {
    final p = pricing['price'];
    price = parseGooglePrice(p is Map ? '${p['amount']} ${p['currency']}' : p);
    every = _period(pricing['period']);
  }
  return GoogleSubscription(
    title: title.trim(),
    amount: price?.$1,
    currency: price?.$2 ?? 'EUR',
    every: every,
    renews: _day(s['renewalDate']),
    expires: _day(s['expirationDate']),
    state: s['state'] is String ? s['state']! as String : null,
  );
}

Recurrence? _period(Object? period) {
  if (period is String) {
    final m = RegExp(r'^P(\d+)([DWMY])$').firstMatch(period);
    if (m != null) {
      return Recurrence.fromJson({
        'count': int.parse(m[1]!),
        'unit': const {
          'D': 'day',
          'W': 'week',
          'M': 'month',
          'Y': 'year',
        }[m[2]],
      });
    }
  }
  final unit = switch (period) {
    {'unit': final String u} => u,
    final String u => u,
    _ => '',
  }.toLowerCase();
  final count = period is Map ? int.tryParse('${period['count'] ?? 1}') : 1;
  for (final u in RecurrenceUnit.values) {
    if (unit.startsWith(u.name)) {
      return Recurrence.fromJson({'count': count ?? 1, 'unit': u.name});
    }
  }
  return null;
}

/// «€1.99», «1,99 €», «1.234,50 EUR», «US$ 1.99» → figure and ISO code.
(double, String)? parseGooglePrice(Object? text) {
  if (text is! String) return null;
  final digits = RegExp(r'\d[\d.,\u00A0\u202F ]*').firstMatch(text)?[0];
  if (digits == null) return null;
  var n = digits.replaceAll(RegExp(r'[\s\u00A0\u202F]'), '');
  n = n.replaceFirst(RegExp(r'[.,]+$'), '');
  // The last separator is the decimal one when it has one or two figures.
  final cents = RegExp(r'[.,](\d{1,2})$').firstMatch(n);
  final whole = (cents == null ? n : n.substring(0, cents.start)).replaceAll(
    RegExp('[.,]'),
    '',
  );
  final v = double.tryParse('$whole.${cents?[1] ?? '0'}');
  if (v == null) return null;
  final code = RegExp(r'\b[A-Z]{3}\b').firstMatch(text)?[0];
  final sign = _signs.entries.where((e) => text.contains(e.key)).firstOrNull;
  final currency = sign?.value == 'EUR' ? 'EUR' : code ?? sign?.value ?? 'EUR';
  return (v, currency);
}

/// The longer ones first: «R$» is not a dollar.
const _signs = {
  '€': 'EUR',
  r'R$': 'BRL',
  r'CA$': 'CAD',
  r'MX$': 'MXN',
  r'A$': 'AUD',
  r'$': 'USD',
  '£': 'GBP',
  '₹': 'INR',
  '¥': 'JPY',
  '￥': 'JPY',
  '₩': 'KRW',
  '₺': 'TRY',
  '₽': 'RUB',
  '₴': 'UAH',
  '₫': 'VND',
  '₱': 'PHP',
  '฿': 'THB',
  'Rp': 'IDR',
  'zł': 'PLN',
};

/// Whether [text] says a currency that [parseGooglePrice] knows.
bool hasGoogleCurrency(String text) =>
    RegExp(r'\b[A-Z]{3}\b').hasMatch(text) || _signs.keys.any(text.contains);

DateTime? _day(Object? text) {
  final d = text is String ? DateTime.tryParse(text)?.toLocal() : null;
  return d == null ? null : DateTime(d.year, d.month, d.day);
}

/// The `.json` files inside a ZIP. Only what an export needs: stored or
/// deflated entries, each and all together under a limit, so that a small
/// file cannot fill the memory.
Iterable<String> _jsonInZip(Uint8List zip) sync* {
  final data = ByteData.sublistView(zip);
  int u16(int at) => data.getUint16(at, Endian.little);
  int u32(int at) => data.getUint32(at, Endian.little);
  var end = zip.length - 22;
  final stop = end - 65557;
  while (end >= 0 && end > stop && u32(end) != 0x06054B50) {
    end--;
  }
  if (end < 0 || u32(end) != 0x06054B50) return;
  var at = u32(end + 16);
  var budget = 4 * _maxEntry;
  for (var i = u16(end + 10); i > 0 && at + 46 <= zip.length; i--) {
    if (u32(at) != 0x02014B50) return;
    final method = u16(at + 10);
    final packed = u32(at + 20);
    final size = u32(at + 24);
    final nameLength = u16(at + 28);
    final local = u32(at + 42);
    if (at + 46 + nameLength > zip.length) return;
    final name = utf8
        .decode(
          zip.sublist(at + 46, at + 46 + nameLength),
          allowMalformed: true,
        )
        .toLowerCase();
    at += 46 + nameLength + u16(at + 30) + u16(at + 32);
    if (!name.endsWith('.json') || size > _maxEntry || size > budget) continue;
    if (local + 30 > zip.length || u32(local) != 0x04034B50) continue;
    final from = local + 30 + u16(local + 26) + u16(local + 28);
    if (from + packed > zip.length) continue;
    final raw = Uint8List.sublistView(zip, from, from + packed);
    final bytes = switch (method) {
      0 => raw,
      8 => _inflate(raw, size),
      _ => null,
    };
    if (bytes == null) continue;
    budget -= bytes.length;
    yield utf8.decode(bytes, allowMalformed: true);
  }
}

/// [raw] unpacked; null when it is broken or longer than it said.
Uint8List? _inflate(Uint8List raw, int size) {
  final out = BytesBuilder(copy: false);
  final filter = RawZLibFilter.inflateFilter(raw: true);
  try {
    for (var i = 0; i < raw.length; i += 16384) {
      final to = i + 16384 < raw.length ? i + 16384 : raw.length;
      filter.process(raw, i, to);
      while (true) {
        final part = filter.processed(flush: false);
        if (part == null) break;
        out.add(part);
        if (out.length > size) return null;
      }
    }
    final last = filter.processed(end: true);
    if (last != null) out.add(last);
  } on Object {
    return null;
  }
  return out.length == size ? out.takeBytes() : null;
}
