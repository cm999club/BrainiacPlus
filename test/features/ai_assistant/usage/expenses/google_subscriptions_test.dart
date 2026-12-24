import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/features/ai_assistant/usage/expenses/expense.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/expenses/google_subscriptions.dart';
import 'package:flutter_test/flutter_test.dart';

/// The fields of Google's schema reference for the Play Store; names and
/// prices are made up.
final _export = [
  {
    'subscription': {
      'doc': {'documentType': 'Subscription', 'title': 'Nuvola 100 GB'},
      'renewalDate': '2027-01-14T09:00:00Z',
      'expirationDate': '2027-01-14T09:00:00Z',
      'pricing': [
        {
          'price': '€0.00',
          'period': {'count': 7, 'unit': 'DAY'},
        },
        {
          'price': '€1.99',
          'period': {'count': 1, 'unit': 'MONTH'},
        },
      ],
      'state': 'ACTIVE',
    },
  },
  {
    'subscription': {
      'doc': {'title': 'Meteo Pro'},
      'expirationDate': '2025-03-02T10:00:00Z',
      'pricing': {'price': '9,99 €', 'period': 'P1Y'},
    },
  },
];

/// A ZIP with one entry, deflated.
Uint8List _zip(String name, List<int> content, {int? saysSize}) {
  final packed = ZLibCodec(raw: true).encode(content);
  final n = utf8.encode(name);
  final size = saysSize ?? content.length;
  List<int> le(int v, int bytes) => [
    for (var i = 0; i < bytes; i++) (v >> (8 * i)) & 0xFF,
  ];
  final local = [
    ...le(0x04034B50, 4), ...le(20, 2), ...le(0, 2), ...le(8, 2), //
    ...le(0, 8), ...le(packed.length, 4), ...le(size, 4),
    ...le(n.length, 2), ...le(0, 2), ...n, ...packed,
  ];
  final central = [
    ...le(0x02014B50, 4), ...le(20, 4), ...le(0, 2), ...le(8, 2), //
    ...le(0, 8), ...le(packed.length, 4), ...le(size, 4),
    ...le(n.length, 2), ...le(0, 12), ...le(0, 4), ...n,
  ];
  return Uint8List.fromList([
    ...local, ...central, //
    ...le(0x06054B50, 4), ...le(0, 4), ...le(1, 2), ...le(1, 2),
    ...le(central.length, 4), ...le(local.length, 4), ...le(0, 2),
  ]);
}

void main() {
  final now = DateTime(2026, 12, 24);
  final json = utf8.encode(jsonEncode(_export));

  test('the JSON, alone and in a ZIP with a name in any language', () {
    for (final file in [
      Uint8List.fromList(json),
      _zip('Takeout/Google Play Store/Abbonamenti.json', json),
    ]) {
      final [cloud, weather] = readGoogleExport(file);
      expect(cloud.title, 'Nuvola 100 GB');
      expect((cloud.amount, cloud.currency), (1.99, 'EUR'));
      expect(cloud.every, Recurrence.monthly);
      expect(cloud.renews, DateTime(2027, 1, 14));
      expect(cloud.active(now), isTrue);
      expect((weather.amount, weather.every), (9.99, Recurrence.yearly));
      expect(weather.active(now), isFalse);
    }
  });

  test('as an expense, and again after the person renamed it', () {
    final [cloud, weather] = readGoogleExport(Uint8List.fromList(json));
    final first = cloud.toExpense(id: 'a', now: now);
    expect(first.source, 'google:Nuvola 100 GB');
    expect(first.next(now), DateTime(2027, 1, 14));
    final renamed = Expense.fromJson({
      ...first.toJson(),
      'name': 'Spazio foto',
      'note': 'mia',
      'amount': 1.0,
    })!;
    final again = cloud.toExpense(id: 'b', now: now, old: renamed);
    expect((again.id, again.name, again.note), ('a', 'Spazio foto', 'mia'));
    expect(again.amount, 1.99);
    expect(weather.toExpense(id: 'c', now: now).next(now), isNull);
  });

  test('a cancelled one that has days left no longer comes back', () {
    final s = GoogleSubscription(
      title: 'x',
      amount: 1,
      expires: DateTime(2027, 1, 5),
      state: 'CANCELED',
    );
    expect(s.active(now), isFalse);
    expect(s.toExpense(id: 'a', now: now).next(now), isNull);
  });

  test('prices as Google writes them', () {
    expect(parseGooglePrice('€1.99'), (1.99, 'EUR'));
    expect(parseGooglePrice('1.234,50 €'), (1234.5, 'EUR'));
    expect(parseGooglePrice('10.00 USD'), (10, 'USD'));
    expect(parseGooglePrice(r'US$ 4.99'), (4.99, 'USD'));
    expect(parseGooglePrice('£1,099'), (1099, 'GBP'));
    expect(parseGooglePrice('gratis'), isNull);
    expect(parseGooglePrice(null), isNull);
  });

  test('what is not an export is refused; an empty one is empty', () {
    expect(
      () => readGoogleExport(utf8.encode('ciao')),
      throwsA(isA<GoogleExportException>()),
    );
    expect(readGoogleExport(utf8.encode('[]')), isEmpty);
    // Truncated, or lying about its size.
    final zip = _zip('a.json', json);
    expect(
      () => readGoogleExport(zip.sublist(0, zip.length - 30)),
      throwsA(isA<GoogleExportException>()),
    );
    expect(
      () => readGoogleExport(
        _zip('a.json', List.filled(500000, 32), saysSize: 10),
      ),
      throwsA(isA<GoogleExportException>()),
    );
  });
}
