import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/run_sandbox.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/expenses/expense.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/expenses/expense_figures.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/expenses/expense_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/expenses/expense_store.dart';
import 'package:flutter_test/flutter_test.dart';

Expense _e(
  String id,
  double amount,
  DateTime date, {
  Recurrence? every,
  ExpenseKind kind = ExpenseKind.other,
  bool paid = false,
  DateTime? ended,
  String currency = 'EUR',
  BillDetails? bill,
}) => Expense(
  id: id,
  kind: kind,
  name: id,
  amount: amount,
  date: date,
  every: every,
  paid: paid,
  ended: ended,
  currency: currency,
  bill: bill,
);

void main() {
  final now = DateTime(2026, 12, 24, 15);

  group('when it comes back', () {
    test('the 31st does not slide', () {
      final first = DateTime(2027, 1, 31);
      expect(
        [for (var i = 0; i < 4; i++) Recurrence.monthly.occurrence(first, i)],
        [
          DateTime(2027, 1, 31),
          DateTime(2027, 2, 28),
          DateTime(2027, 3, 31),
          DateTime(2027, 4, 30),
        ],
      );
      expect(
        Recurrence.yearly.occurrence(DateTime(2028, 2, 29), 1),
        DateTime(2029, 2, 28),
      );
    });

    test('from an old first day, none is skipped and none is early', () {
      for (final every in [...Recurrence.choices]) {
        final e = _e('a', 1, DateTime(2019, 3, 31), every: every);
        final slow = <DateTime>[];
        for (var n = 0; ; n++) {
          final d = every.occurrence(e.date, n);
          if (!d.isBefore(DateTime(2028))) break;
          if (!d.isBefore(DateTime(2026))) slow.add(d);
        }
        expect(e.between(DateTime(2026), DateTime(2028)).toList(), slow);
      }
    });

    test('the next one, also today and far away', () {
      final today = DateTime(2026, 12, 24);
      expect(_e('a', 1, today, every: Recurrence.monthly).next(now), today);
      expect(
        _e('a', 1, DateTime(2020, 12, 23), every: Recurrence.yearly).next(now),
        DateTime(2027, 12, 23),
      );
      expect(
        _e('a', 1, DateTime(2031), every: Recurrence.yearly).next(now),
        DateTime(2031),
      );
      expect(_e('a', 1, DateTime(2026, 12)).next(now), DateTime(2026, 12));
      expect(_e('a', 1, DateTime(2026, 12), paid: true).next(now), isNull);
      expect(
        _e(
          'a',
          1,
          DateTime(2026),
          every: Recurrence.monthly,
          ended: DateTime(2026, 12, 20),
        ).next(now),
        isNull,
      );
    });
  });

  test('the figures', () {
    final f = ExpenseFigures.of([
      _e('late', 50, DateTime(2026, 12, 10), kind: ExpenseKind.bill),
      _e('paid', 80, DateTime(2026, 12, 5), paid: true),
      _e('soon', 30, DateTime(2027, 1, 7)),
      _e(
        'sub',
        10,
        DateTime(2026, 1, 28),
        every: Recurrence.monthly,
        kind: ExpenseKind.subscription,
      ),
      _e('early', 5, DateTime(2026, 11, 3), every: Recurrence.monthly),
      _e(
        'over',
        99,
        DateTime(2026, 1, 28),
        every: Recurrence.monthly,
        ended: DateTime(2026, 2, 27),
      ),
      _e('usd', 7, DateTime(2026, 12, 28), currency: 'USD'),
    ], now);
    expect(f.month, 50 + 80 + 10 + 5);
    // Not «early»: its day of December has gone by.
    expect(f.monthLeft, 50 + 10);
    expect(f.fixedPerMonth, 15);
    expect(f.year, 50 + 80 + 12 * 10 + 2 * 5 + 99);
    expect(f.overdue.map((p) => p.expense.id), ['late']);
    expect(f.upcoming.map((p) => p.expense.id), [
      'sub',
      'usd',
      'early',
      'soon',
      'sub',
      'early',
    ]);
    expect(f.foreign, 1);
    expect(f.months, hasLength(12));
    expect(f.months[8].month, DateTime(2026, 12));
    expect(f.months[8].total, f.month);
    expect(f.months[9].total, 30 + 10 + 5);
  });

  group('on the disk', () {
    late Directory home;
    late ExpenseStore store;
    setUp(() {
      home = Directory.systemTemp.createTempSync('expenses');
      store = ExpenseStore(home.path);
    });
    tearDown(() => home.deleteSync(recursive: true));

    final whole = Expense(
      id: 'x',
      kind: ExpenseKind.bill,
      name: 'Luce',
      amount: 12.5,
      category: ExpenseCategory.electricity,
      date: DateTime(2026, 12, 31),
      paid: true,
      note: 'nota',
      source: 'google:x',
      every: const Recurrence(2, RecurrenceUnit.week),
      ended: DateTime(2027),
      bill: BillDetails(
        number: 'N1',
        issued: DateTime(2026, 12),
        from: DateTime(2026, 10),
        to: DateTime(2026, 11, 30),
        kwh: 120,
        smc: 3,
        tariff: 0.25,
        pdf: '${'a' * 64}.pdf',
      ),
    );

    test(
      'everything comes back as it was, readable only by the person',
      () async {
        await store.write([whole]);
        final book = await store.read();
        expect(jsonEncode(book.expenses.single), jsonEncode(whole));
        expect((book.readOnly, book.damaged), (false, false));
        if (!Platform.isWindows) {
          expect(store.file.statSync().mode & 0x1ff, 0x180);
          expect(store.dir.statSync().mode & 0x1ff, 0x1c0);
        }
        expect(store.dir.listSync(), hasLength(1), reason: 'no .tmp left');
      },
    );

    test('a bill: a copy under its fingerprint, removed with the last expense '
        'that has it', () async {
      final pdf = Uint8List.fromList([1, 2, 3]);
      final name = await store.saveBill(pdf);
      expect(File(store.billPath(name)!).readAsBytesSync(), pdf);
      final notifier = ExpensesNotifier(store);
      final a = _e('a', 1, now, bill: BillDetails(pdf: name));
      final b = _e('b', 1, now, bill: BillDetails(pdf: name));
      expect(await notifier.save([a, b]), isTrue);
      expect(await notifier.remove(a), isTrue);
      expect(store.billPath(name), isNotNull);
      expect(await notifier.remove(b), isTrue);
      expect(store.billPath(name), isNull);
      expect(notifier.state.expenses, isEmpty);
    });

    test('a name in the file cannot point out of the folder', () {
      expect(BillDetails.fromJson({'pdf': '../../.ssh/id_rsa'})!.pdf, isNull);
    });

    test('a file half understood is copied before the first save', () async {
      store.dir.createSync(recursive: true);
      store.file.writeAsStringSync(
        '{"schemaVersion":1,"expenses":[{"id":"?"}]}',
      );
      final notifier = ExpensesNotifier(store);
      expect(await notifier.save([whole]), isTrue);
      final copies = store.dir.listSync().where(
        (f) => f.path.contains('.bad-'),
      );
      expect(copies, hasLength(1));
      expect((await store.read()).expenses.single.id, 'x');
      await notifier.save([whole]);
      expect(
        store.dir.listSync().where((f) => f.path.contains('.bad-')),
        hasLength(1),
      );
    });

    test('incomes come back too, and an app without them is warned', () async {
      int version() =>
          (jsonDecode(store.file.readAsStringSync()) as Map)['schemaVersion']
              as int;
      await store.write([whole]);
      expect(version(), 1);
      final salary = _e(
        's',
        1650,
        DateTime(2026, 1, 27),
        every: Recurrence.monthly,
        kind: ExpenseKind.salary,
      );
      await store.write([whole, salary]);
      expect(version(), 2);
      final book = await store.read();
      expect(book.readOnly, isFalse);
      expect(book.expenses.last.kind, ExpenseKind.salary);
    });

    test('a file of a newer app is never written over', () async {
      store.dir.createSync(recursive: true);
      const text = '{"schemaVersion":3,"expenses":[]}';
      store.file.writeAsStringSync(text);
      final notifier = ExpensesNotifier(store);
      expect(await notifier.save([whole]), isFalse);
      expect(store.file.readAsStringSync(), text);
    });

    test('a link in place of the folder is refused', () async {
      final elsewhere = Directory('${home.path}/altrove')..createSync();
      Directory('${home.path}/.brainiac').createSync();
      Link(store.dir.path).createSync(elsewhere.path);
      expect(await ExpensesNotifier(store).save([whole]), isFalse);
      expect(elsewhere.listSync(), isEmpty);
    }, testOn: '!windows');

    test('two changes in a row both stay', () async {
      final notifier = ExpensesNotifier(store);
      final a = notifier.save([_e('a', 1, now)]);
      final b = notifier.save([_e('b', 2, now)]);
      expect((await a, await b), (true, true));
      expect((await store.read()).expenses.map((e) => e.id), ['a', 'b']);
    });

    test('closed to the agent, files and commands', () {
      expect(isGatewaySecretPath(store.file.path, home: home.path), isTrue);
      expect(RunSandbox.tokenFolderNames, contains('expenses'));
    });
  });
}
