import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/google/data_portability.dart';
import 'package:brainiac_plus/core/google/gmail_receipts.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/expenses/expense.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/expenses/expense_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/expenses/google_subscriptions.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_screen.dart';
import 'package:brainiac_plus/features/connections/google/google_card.dart'
    show GoogleStep;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../support/find_tooltip.dart';
import '../usage_fakes.dart';
import 'expense_fakes.dart';

final _now = DateTime(2026, 11, 10, 18);

PickedFile _file(String name) => (
  name: '$name.pdf',
  bytes: File('test/fixtures/bills/$name.pdf').readAsBytesSync(),
);

Expense _expense(
  String id,
  double amount,
  DateTime date, {
  Recurrence? every,
  ExpenseKind kind = ExpenseKind.subscription,
  String? source,
}) => Expense(
  id: id,
  kind: kind,
  name: 'Spesa $id',
  amount: amount,
  date: date,
  every: every,
  source: source,
);

Future<ProviderContainer> _pump(
  WidgetTester t,
  MemoryExpenses store, {
  List<PickedFile> files = const [],
  List<String>? opened,
  Size size = const Size(1400, 2600),
  Locale locale = const Locale('it'),
  double text = 1,
  bool income = false,
  GoogleStep google = GoogleStep.noClient,
  Future<List<PlayMail>> Function(void Function(int, int))? mails,
}) async {
  SharedPreferences.setMockInitialValues({});
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        usageLedgerProvider.overrideWithValue(MemoryLedger([])),
        ...expenseOverrides(
          store,
          files: files,
          opened: opened,
          google: google,
          mails: mails,
        ),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        builder: (_, child) => MediaQuery.withClampedTextScaling(
          minScaleFactor: text,
          child: child!,
        ),
        home: UsageScreen(now: () => _now),
      ),
    ),
  );
  await t.pumpAndSettle();
  final l = lookupAppLocalizations(locale);
  await t.tap(find.text(income ? l.incTab : l.expTab));
  await t.pumpAndSettle();
  return ProviderScope.containerOf(t.element(find.byType(UsageScreen)));
}

Finder _key(String k) => find.byKey(ValueKey(k));

String _text(WidgetTester t, String key) =>
    t.widget<TextField>(_key(key)).controller!.text;

void main() {
  testWidgets('a bill is read, checked, saved with its copy, and its price '
      'goes to the AI usage only if asked', (t) async {
    final store = MemoryExpenses([]);
    final opened = <String>[];
    final c = await _pump(t, store, files: [_file('luce')], opened: opened);
    await tapAndRead(t, _key('expenses.upload'));

    expect(_text(t, 'expense.name'), 'ENERGIA ESEMPIO');
    expect(_text(t, 'expense.amount'), '128,47');
    expect(_text(t, 'expense.kwh'), '412');
    expect(_text(t, 'expense.tariff'), startsWith('0,248'));
    expect(find.textContaining('0,2035'), findsOneWidget);
    expect(store.book, isEmpty, reason: 'nothing before the person says so');

    await t.tap(_key('expense.useTariff'));
    await t.pump();
    await tapAndWait(t, _key('expense.save'));

    final e = store.book.single;
    expect(
      (e.kind, e.category),
      (ExpenseKind.bill, ExpenseCategory.electricity),
    );
    expect(e.date, DateTime(2026, 11, 24));
    expect(e.bill!.number, 'EE2026/004512');
    expect(store.bills.keys.single, e.bill!.pdf);
    expect(c.read(usageSettingsProvider).eurPerKwh, closeTo(0.2488, 0.0002));

    await t.tap(_key('expense.menu.${e.id}'));
    await t.pumpAndSettle();
    await t.tap(find.text('Apri il PDF').last);
    await t.pumpAndSettle();
    expect(opened.single, contains(e.bill!.pdf!));

    // The same file again says so.
    await tapAndRead(t, _key('expenses.upload'));
    expect(find.textContaining('c’è già'), findsOneWidget);
    await t.tap(_key('expense.cancel'));
    await t.pumpAndSettle();
    expect(store.book, hasLength(1));
  });

  testWidgets('several bills come one after the other; a scan and a locked '
      'one are written by hand', (t) async {
    final store = MemoryExpenses([]);
    await _pump(t, store, files: [_file('scansione'), _file('protetta')]);
    await tapAndRead(t, _key('expenses.upload'));
    expect(find.textContaining('è un’immagine'), findsOneWidget);
    await t.enterText(_key('expense.name'), 'Acquedotto');
    await t.enterText(_key('expense.amount'), '1.041,60');
    await t.pump();
    // No date found: it is asked, never guessed.
    expect(findTooltip('Scegli la data'), findsOneWidget);
    expect(store.book, isEmpty);

    // The next one opens when this is closed.
    await tapAndWait(t, _key('expense.cancel'));
    expect(find.textContaining('è protetto'), findsOneWidget);
  });

  testWidgets('what is not a PDF is refused without a form', (t) async {
    final store = MemoryExpenses([]);
    await _pump(
      t,
      store,
      files: [
        (name: 'finta.pdf', bytes: Uint8List.fromList([1, 2, 3])),
      ],
    );
    await t.runAsync(() async {
      await t.tap(_key('expenses.upload'));
      await Future<void>.delayed(const Duration(milliseconds: 600));
    });
    await t.pumpAndSettle();
    expect(_key('expense.save'), findsNothing);
    expect(store.bills, isEmpty);
  });

  testWidgets('a subscription by hand', (t) async {
    final store = MemoryExpenses([]);
    await _pump(t, store);
    expect(find.textContaining('Tieni qui bollette'), findsOneWidget);
    await t.tap(_key('expenses.add'));
    await t.pumpAndSettle();
    await t.enterText(_key('expense.name'), 'Cinema');
    await t.enterText(_key('expense.amount'), '13,99');
    await t.pump();
    await t.tap(_key('expense.save'));
    await t.pumpAndSettle();
    final e = store.book.single;
    expect((e.name, e.amount, e.every), ('Cinema', 13.99, Recurrence.monthly));
    expect(e.bill, isNull);
    expect(find.text('Cinema'), findsWidgets);
  });

  testWidgets('late, paid, cancelled, deleted', (t) async {
    final store = MemoryExpenses([
      _expense('a', 40, DateTime(2026, 11, 3), kind: ExpenseKind.bill),
      _expense('b', 10, DateTime(2026, 1, 20), every: Recurrence.monthly),
    ]);
    await _pump(t, store);
    expect(_key('expenses.overdue'), findsOneWidget);
    await t.tap(_key('expense.pay.a'));
    await t.pumpAndSettle();
    expect(store.book.first.paid, isTrue);
    expect(_key('expenses.overdue'), findsNothing);

    Future<void> menu(String id, String item) async {
      await t.tap(_key('expense.menu.$id'));
      await t.pumpAndSettle();
      await t.tap(find.text(item).last);
      await t.pumpAndSettle();
    }

    await menu('b', 'Disdetta: non si ripete più');
    expect(store.book.last.next(_now), isNull);
    await menu('b', 'È di nuovo attiva');
    expect(store.book.last.next(_now), DateTime(2026, 11, 20));

    await menu('b', 'Elimina');
    expect(store.book, hasLength(2), reason: 'it asks first');
    await t.tap(_key('expense.remove.go'));
    await t.pumpAndSettle();
    expect(store.book.single.id, 'a');
  });

  testWidgets('a change keeps what the form does not show', (t) async {
    final store = MemoryExpenses([
      _expense(
        'g',
        2,
        DateTime(2026, 1, 20),
        every: const Recurrence(4, RecurrenceUnit.week),
        source: 'google:X',
      ),
    ]);
    await _pump(t, store);
    await t.tap(_key('expense.row.g'));
    await t.pumpAndSettle();
    await t.enterText(_key('expense.amount'), '3');
    await t.pump();
    await t.tap(_key('expense.save'));
    await t.pumpAndSettle();
    final e = store.book.single;
    expect((e.amount, e.source), (3, 'google:X'));
    expect(e.every, const Recurrence(4, RecurrenceUnit.week));
  });

  testWidgets('the filter by kind', (t) async {
    await _pump(
      t,
      MemoryExpenses([
        _expense('a', 40, DateTime(2027, 6), kind: ExpenseKind.bill),
        _expense('b', 10, DateTime(2026, 1, 20), every: Recurrence.monthly),
      ]),
    );
    await t.tap(_key('usage.switch.ExpenseKind.bill'));
    await t.pumpAndSettle();
    expect(_key('expense.row.a'), findsOneWidget);
    expect(_key('expense.row.b'), findsNothing);
  });

  testWidgets('Google: the active ones are chosen, a second reading updates', (
    t,
  ) async {
    final store = MemoryExpenses([
      _expense(
        'old',
        1,
        DateTime(2026, 1, 14),
        every: Recurrence.monthly,
        source: 'google:Nuvola',
      ),
    ]);
    final c = await _pump(t, store);
    final google = c.read(googleImportProvider.notifier) as FakeGoogle;
    google.fail(PortabilityProblem.apiOff);
    await t.pumpAndSettle();
    expect(find.text('Attiva l’API'), findsOneWidget);

    google.give(const [
      GoogleSubscription(title: 'Finito', amount: 5, state: 'EXPIRED'),
      GoogleSubscription(
        title: 'Nuvola',
        amount: 1.99,
        every: Recurrence.monthly,
        state: 'ACTIVE',
      ),
    ]);
    await t.pumpAndSettle();
    await t.tap(_key('expenses.google.show'));
    await t.pumpAndSettle();
    bool on(String title) =>
        t.widget<CheckboxListTile>(_key('expenses.google.pick.$title')).value!;
    expect((on('Nuvola'), on('Finito')), (true, false));
    await t.tap(_key('expenses.google.review.save'));
    await t.pumpAndSettle();
    final e = store.book.single;
    expect((e.id, e.name, e.amount), ('old', 'Spesa old', 1.99));
  });

  testWidgets('Google connected: the receipts, then the choice', (t) async {
    final store = MemoryExpenses([
      _expense(
        'old',
        1,
        DateTime(2026, 9, 14),
        every: Recurrence.monthly,
        source: 'google:Nuvola',
      ),
    ]);
    final gate = Completer<void>();
    final c = await _pump(
      t,
      store,
      google: GoogleStep.ready,
      mails: (onProgress) async {
        onProgress(1, 3);
        await gate.future;
        return [
          playReceipt(DateTime(2026, 10, 14), 'Nuvola (Nuvola) € 2,49/mese'),
          playReceipt(DateTime(2026, 11, 2), 'Meteo (Cielo) € 9,99/anno'),
          playReceipt(DateTime(2026, 11, 3), 'Senza prezzo'),
        ];
      },
    );
    expect(find.text('Aggiorna gli abbonamenti'), findsOneWidget);
    expect(_key('expenses.google.connect'), findsNothing);
    await t.tap(_key('expenses.google.receipts'));
    await t.pump();
    await t.pump();
    expect(find.textContaining('1 di 3'), findsOneWidget);
    expect(
      t.widget<ButtonStyleButton>(_key('expenses.google.receipts')).onPressed,
      isNull,
    );
    gate.complete();
    await t.pumpAndSettle();
    // Nothing is saved before the person has chosen.
    expect(store.book.single.amount, 1);
    await t.tap(_key('expenses.google.review.save'));
    await t.pumpAndSettle();
    final [old, added] = store.book;
    expect(
      (old.id, old.amount, old.date),
      ('old', 2.49, DateTime(2026, 9, 14)),
    );
    expect(
      (added.name, added.amount, added.every),
      ('Meteo (Cielo)', 9.99, Recurrence.yearly),
    );
    expect(_key('expenses.google.receipts.unread'), findsOneWidget);
    expect(c.read(playReceiptsProvider).last!.found, hasLength(2));
  });

  testWidgets('Google: every problem says what to do', (t) async {
    var problem = GmailProblem.offline;
    await _pump(
      t,
      MemoryExpenses([]),
      google: GoogleStep.ready,
      mails: (_) async => throw GmailException(problem),
    );
    for (problem in GmailProblem.values) {
      await t.tap(_key('expenses.google.receipts'));
      await t.pumpAndSettle();
      expect(
        _key('expenses.google.connect'),
        problem == GmailProblem.offline ? findsNothing : findsOneWidget,
        reason: problem.name,
      );
    }
  });

  testWidgets('Google not connected: the way there, the file too', (t) async {
    await _pump(t, MemoryExpenses([]));
    expect(_key('expenses.google.connect'), findsOneWidget);
    expect(_key('expenses.google.receipts'), findsNothing);
    expect(_key('expenses.google.file'), findsNothing);
    await t.tap(_key('expenses.google.more'));
    await t.pumpAndSettle();
    expect(_key('expenses.google.file'), findsOneWidget);
  });

  testWidgets('the file of Takeout', (t) async {
    final json = utf8.encode(
      jsonEncode([
        {
          'subscription': {
            'doc': {'title': 'Meteo'},
            'renewalDate': '2026-12-01T00:00:00Z',
            'pricing': [
              {
                'price': '€2.50',
                'period': {'count': 1, 'unit': 'MONTH'},
              },
            ],
          },
        },
      ]),
    );
    final store = MemoryExpenses([]);
    await _pump(
      t,
      store,
      files: [(name: 'Abbonamenti.json', bytes: Uint8List.fromList(json))],
    );
    await t.tap(_key('expenses.google.more'));
    await t.pumpAndSettle();
    await t.tap(_key('expenses.google.file'));
    await t.pumpAndSettle();
    await t.tap(_key('expenses.google.review.save'));
    await t.pumpAndSettle();
    expect(store.book.single.name, 'Meteo');
    expect(store.book.single.amount, 2.5);
  });

  testWidgets('a file that cannot be written is only looked at', (t) async {
    await _pump(t, MemoryExpenses([], readOnly: true));
    expect(_key('expenses.file.problem'), findsOneWidget);
    expect(
      t.widget<ButtonStyleButton>(_key('expenses.upload')).onPressed,
      isNull,
    );
  });

  testWidgets('a save that fails leaves the list as it was', (t) async {
    final store = MemoryExpenses([
      _expense('a', 40, DateTime(2026, 11, 3), kind: ExpenseKind.bill),
    ])..fails = true;
    await _pump(t, store);
    await t.tap(_key('expense.pay.a'));
    await t.pumpAndSettle();
    expect(_key('expense.pay.a'), findsOneWidget);
  });

  testWidgets(
    'with the light system theme the form and its calendar are dark',
    (t) async {
      await _pump(t, MemoryExpenses([]), income: true);
      await t.tap(_key('expenses.add'));
      await t.pumpAndSettle();
      final name = t.element(_key('expense.name'));
      expect(Theme.of(name).brightness, Brightness.dark);
      await t.tap(_key('expense.ended'));
      await t.pumpAndSettle();
      final calendar = t.element(find.byType(CalendarDatePicker));
      expect(Theme.of(calendar).brightness, Brightness.dark);
    },
  );

  testWidgets('a salary by hand, and what is left after the expenses', (
    t,
  ) async {
    final store = MemoryExpenses([
      _expense('b', 400, DateTime(2026, 11, 20), kind: ExpenseKind.bill),
    ]);
    await _pump(t, store, income: true);
    expect(find.textContaining('Tieni qui stipendio'), findsOneWidget);
    expect(find.text('Spesa b'), findsNothing);
    await t.tap(_key('expenses.add'));
    await t.pumpAndSettle();
    expect(_key('expense.category'), findsNothing);
    await t.enterText(_key('expense.name'), 'Stipendio');
    await t.enterText(_key('expense.amount'), '1.650');
    await t.pump();
    await t.tap(_key('expense.save'));
    await t.pumpAndSettle();
    final e = store.book.last;
    expect(
      (e.kind, e.amount, e.every),
      (ExpenseKind.salary, 1650, Recurrence.monthly),
    );
    expect(t.widget<Text>(_key('balance.month')).data, 'Restano € 1.250,00');

    // The expenses do not count it.
    await t.tap(find.text('Le mie spese'));
    await t.pumpAndSettle();
    expect(_key('expense.row.${e.id}'), findsNothing);
    expect(_key('expense.row.b'), findsOneWidget);
    expect(_key('balance.month'), findsOneWidget);
  });

  testWidgets('a contract with a last day; an income that is late', (t) async {
    final store = MemoryExpenses([
      Expense(
        id: 'c',
        kind: ExpenseKind.contract,
        name: 'Sito',
        amount: 300,
        date: DateTime(2026, 1, 15),
        every: Recurrence.monthly,
        ended: DateTime(2026, 12, 31),
      ),
      _expense('f', 500, DateTime(2026, 11, 2), kind: ExpenseKind.income),
    ]);
    await _pump(t, store, income: true);
    expect(find.textContaining('fino al 31 dic'), findsOneWidget);
    expect(find.textContaining('Un’entrata è in ritardo'), findsOneWidget);
    await t.tap(_key('expense.pay.f'));
    await t.pumpAndSettle();
    expect(store.book.last.paid, isTrue);
    expect(_key('expenses.overdue'), findsNothing);

    await t.tap(_key('expense.row.c'));
    await t.pumpAndSettle();
    await t.tap(_key('expense.ended.clear'));
    await t.pump();
    await t.tap(_key('expense.save'));
    await t.pumpAndSettle();
    expect(store.book.first.ended, isNull);
  });

  for (final income in [false, true]) {
    for (final locale in AppLocalizations.supportedLocales) {
      testWidgets('fits a narrow window with large text, $locale '
          '${income ? 'income' : 'expenses'}', (t) async {
        final c = await _pump(
          t,
          MemoryExpenses([
            _expense(
              'a',
              1234.5,
              DateTime(2026, 11, 3),
              kind: ExpenseKind.bill,
            ),
            _expense('b', 10, DateTime(2026, 1, 20), every: Recurrence.monthly),
            _expense(
              's',
              1650,
              DateTime(2026, 1, 27),
              every: Recurrence.monthly,
              kind: ExpenseKind.salary,
            ),
            _expense('f', 500, DateTime(2026, 11, 2), kind: ExpenseKind.income),
          ]),
          income: income,
          size: const Size(400, 5200),
          locale: locale,
          text: 1.5,
        );
        expect(t.takeException(), isNull);
        (c.read(googleImportProvider.notifier) as FakeGoogle).fail(
          PortabilityProblem.apiOff,
        );
        await t.pumpAndSettle();
        await t.tap(_key('expenses.add'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      });
    }
  }
}
