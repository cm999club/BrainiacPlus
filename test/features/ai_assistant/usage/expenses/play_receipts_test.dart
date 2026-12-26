import 'package:brainiac_plus/core/google/gmail_receipts.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/expenses/expense.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/expenses/google_subscriptions.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/expenses/play_receipts.dart';
import 'package:flutter_test/flutter_test.dart';

// The layout is the one of Google's receipts; names, orders and figures are
// made up. Only the English one was seen: the others follow it.
final _now = DateTime(2026, 12, 26, 18);

PlayMail _mail(
  DateTime day,
  String text, {
  String subject = 'Your Google Play Order Receipt',
}) => PlayMail(received: day, subject: subject, texts: [text]);

String _receipt(String item, {String total = r'Total: $4.99 /month'}) =>
    '''
Thank you.
Your subscription from Example LLC on Google Play has renewed.

Order number: GPA.0000-0000-0000-00000..3
Order date: Dec 10, 2026 11:02:35 AM GMT+1
Item Price
$item
Auto-renewing subscription
$total
''';

GoogleSubscription _one(List<PlayMail> mails) {
  final r = readPlayReceipts(mails, _now);
  expect(r.unread, 0);
  return r.found.single;
}

void main() {
  test('a receipt: name, price, period, next renewal', () {
    final s = _one([
      _mail(
        DateTime(2026, 12, 10, 11),
        _receipt(r'Meteo Plus (Meteo) $4.99/month'),
      ),
    ]);
    expect((s.title, s.amount, s.currency), ('Meteo Plus', 4.99, 'USD'));
    expect(s.every, Recurrence.monthly);
    expect(s.renews, DateTime(2027, 1, 10));
    expect(s.active(_now), isTrue);
  });

  test('prices and periods as each language writes them', () {
    for (final (line, title, amount, currency, every) in [
      (
        'Meteo Pro (Nuvole) 21,99 €/mese',
        'Meteo Pro (Nuvole)',
        21.99,
        'EUR',
        Recurrence.monthly,
      ),
      (
        'Nuvola (2 TB) (Nuvola Uno) €99.99/anno',
        'Nuvola (2 TB) (Nuvola Uno)',
        99.99,
        'EUR',
        Recurrence.yearly,
      ),
      (
        'Extra (App) € 1.234,50 all’anno',
        'Extra (App)',
        1234.5,
        'EUR',
        Recurrence.yearly,
      ),
      (
        'Extra (App) 3,49 € al mese',
        'Extra (App)',
        3.49,
        'EUR',
        Recurrence.monthly,
      ),
      (
        'Extra (App) 9,99 €/3 mesi',
        'Extra (App)',
        9.99,
        'EUR',
        Recurrence.quarterly,
      ),
      ('Extra (App) 9,99 €/año', 'Extra (App)', 9.99, 'EUR', Recurrence.yearly),
      (
        r'Extra (App) R$ 14,90/mês',
        'Extra (App)',
        14.9,
        'BRL',
        Recurrence.monthly,
      ),
      (
        'Extra (App) Rp 39.000,00/month',
        'Extra (App)',
        39000,
        'IDR',
        Recurrence.monthly,
      ),
      ('会员（应用） ¥980/月', '会员（应用）', 980, 'JPY', Recurrence.monthly),
      (
        'Gym 24/7 pass (App) £2.50/week',
        'Gym 24/7 pass (App)',
        2.5,
        'GBP',
        Recurrence.weekly,
      ),
    ]) {
      final s = _one([
        _mail(DateTime(2026, 12, 24), _receipt(line, total: '')),
      ]);
      expect(
        (s.title, s.amount, s.currency, s.every),
        (title, amount, currency, every),
        reason: line,
      );
    }
  });

  test('name, note and price in cells of their own; the taxes', () {
    final s = _one([
      _mail(DateTime(2026, 12, 20), r'''
Order number: GPA.0000-0000-0000-00000
Item
Price
Meteo Plus (Meteo)
Auto-renewing subscription
$4.99/month
Tax:
$0.40
Total:
$5.39/month
'''),
    ]);
    expect((s.title, s.amount), ('Meteo Plus', 5.39));
  });

  test('the newest price; the first month of the unbroken row', () {
    final s = _one([
      for (final (m, eur) in [
        (12, '5,99'),
        (11, '5,99'),
        (10, '4,99'),
        (7, '4,99'),
      ])
        _mail(DateTime(2026, m, 12), _receipt('Extra (App) € $eur/mese')),
    ]);
    expect(s.amount, 5.99);
    expect(s.renews, DateTime(2027, 1, 12));
    expect(s.since, DateTime(2026, 7, 12));
    final e = s.toExpense(id: 'x', now: _now);
    // The months already paid stay in the totals.
    expect(e.date, DateTime(2026, 7, 12));
    expect(e.next(_now), DateTime(2027, 1, 12));
    // Read again a month later: still from there.
    final later = _one([
      _mail(DateTime(2026, 12, 12), _receipt('Extra (App) € 5,99/mese')),
    ]).toExpense(id: 'y', now: _now, old: e);
    expect((later.id, later.date), ('x', DateTime(2026, 7, 12)));
  });

  test('no receipt after the renewal day: over; a few days late: not yet', () {
    final over = _one([
      _mail(DateTime(2026, 9, 12), _receipt('Extra (App) € 5,99/mese')),
    ]);
    expect(over.active(_now), isFalse);
    // Paid on the 12th of September, not on the 12th of October.
    final e = over.toExpense(id: 'x', now: _now);
    expect(e.between(DateTime(2026), DateTime(2027)), [DateTime(2026, 9, 12)]);
    final late = _one([
      _mail(DateTime(2026, 11, 24), _receipt('Extra (App) € 5,99/mese')),
    ]);
    expect(late.active(_now), isTrue);
    expect(late.renews, DateTime(2027, 1, 24));
  });

  test('cancelled: until the day the mail says', () {
    final paid = [
      _mail(DateTime(2026, 12, 10), _receipt('Extra Uno (App) € 5,99/mese')),
      _mail(DateTime(2026, 12, 11), _receipt('Altro (Cosa) € 1,99/mese')),
    ];
    final r = readPlayReceipts([
      ...paid,
      _mail(
        DateTime(2026, 12, 15),
        'Il tuo abbonamento Extra Uno di Esempio su Google Play verrà '
        'annullato il giorno 10 gen 2027.',
        subject: 'Il tuo abbonamento Extra Uno verrà annullato',
      ),
    ], _now);
    final (gone, stays) = (r.found.first, r.found.last);
    expect((gone.active(_now), stays.active(_now)), (false, true));
    expect(gone.expires, DateTime(2027, 1, 9));
    expect(r.unread, 0);
    // Taken up again after the cancellation.
    final again = readPlayReceipts([
      _mail(DateTime(2026, 12, 20), _receipt('Extra Uno (App) € 5,99/mese')),
      _mail(
        DateTime(2026, 12, 15),
        'You will still have access until Jan 10, 2027.',
        subject: 'Your subscription from App on Google Play has been canceled',
      ),
      paid.first,
    ], _now);
    expect(again.found.single.active(_now), isTrue);
  });

  test('a cancellation that could be of two is not guessed', () {
    final r = readPlayReceipts([
      _mail(DateTime(2026, 12, 10), _receipt('Uno (App) € 5,99/mese')),
      _mail(DateTime(2026, 12, 11), _receipt('Due (App) € 1,99/mese')),
      _mail(
        DateTime(2026, 12, 15),
        'See you.',
        subject: 'Your subscription from App on Google Play has been canceled',
      ),
    ], _now);
    expect(r.found.every((s) => s.active(_now)), isTrue);
    expect(r.unread, 1);
  });

  test('a trial is not a payment', () {
    final s = _one([
      _mail(DateTime(2026, 12, 20), '''
You have signed up for a trial subscription from Example on Google Play.
Your trial will end on Dec 27, 2026.
Order number: GPA.0000-0000-0000-00000
Extra (App) € 5,99/month
'''),
    ]);
    expect((s.renews, s.since), (DateTime(2026, 12, 27), null));
    expect(s.toExpense(id: 'x', now: _now).date, DateTime(2026, 12, 27));
  });

  test('what is not a subscription, and what is not understood', () {
    final r = readPlayReceipts([
      _mail(
        DateTime(2026, 12, 1),
        'Order number: GPA.0000-0000-0000-00000\nGioco (Gioco) € 2,99\n'
        'Total: € 2,99',
      ),
      _mail(
        DateTime(2026, 12, 2),
        _receipt('Extra (App) € 5,99/mese'),
        subject: 'Your Google Play refund',
      ),
      // No figure, no currency, no name of an app: not guessed.
      _mail(DateTime(2026, 12, 3), _receipt('Extra (App)', total: '')),
      _mail(DateTime(2026, 12, 4), _receipt('Extra (App) 5/mese', total: '')),
      _mail(DateTime(2026, 12, 5), _receipt('Extra € 5/mese', total: '')),
      _mail(DateTime(2026, 12, 6), 'New sign-in on your phone'),
    ], _now);
    expect((r.found.length, r.unread), (0, 3));
  });

  test('a mail made to be slow is not', () {
    final watch = Stopwatch()..start();
    readPlayReceipts([
      _mail(_now, 'GPA.1 ${'1 ' * 200000}\n${'(a' * 200000}\n' * 3),
      _mail(_now, List.filled(5000, 'GPA.1 ${'9,' * 200}').join('\n')),
    ], _now);
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
  });
}
