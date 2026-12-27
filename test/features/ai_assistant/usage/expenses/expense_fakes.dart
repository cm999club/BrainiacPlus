// What the «Le mie spese» tests hand to the page instead of the files in
// the person's home, the file chooser and Google.
import 'dart:typed_data';

import 'package:brainiac_plus/core/google/data_portability.dart';
import 'package:brainiac_plus/core/google/gmail_receipts.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/expenses/expense.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/expenses/expense_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/expenses/expense_store.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/expenses/expenses_view.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/expenses/google_subscriptions.dart';
import 'package:brainiac_plus/features/connections/google/google_card.dart';
import 'package:flutter/foundation.dart' show ValueKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class MemoryExpenses extends ExpenseStore {
  MemoryExpenses(List<Expense> expenses, {this.readOnly = false})
    : book = List.of(expenses),
      super('/nonexistent-home');

  List<Expense> book;
  final bool readOnly;
  bool fails = false;
  final bills = <String, Uint8List>{};

  @override
  Future<ExpenseBook> read() async => ExpenseBook(book, readOnly: readOnly);
  @override
  Future<void> write(List<Expense> expenses) async {
    if (fails) throw StateError('disco pieno');
    book = expenses;
  }

  @override
  Future<String> saveBill(Uint8List pdf) async {
    final name = ExpenseStore.billName(pdf);
    bills[name] = pdf;
    return name;
  }

  @override
  String? billPath(String name) => bills.containsKey(name) ? '/$name' : null;
  @override
  Future<void> removeBill(String name) async => bills.remove(name);
}

/// Google that answers when the test says so.
class FakeGoogle extends GoogleImportNotifier {
  FakeGoogle()
    : super(
        DataPortability(home: '/nonexistent-home', openUrl: (_) async => true),
      );

  void give(List<GoogleSubscription> found) =>
      state = GoogleImportState(GoogleImportStep.ready, found: found);
  void fail(PortabilityProblem p) => state = GoogleImportState(
    GoogleImportStep.error,
    problem: PortabilityException(p),
  );
}

List<Override> expenseOverrides(
  MemoryExpenses store, {
  List<PickedFile> files = const [],
  List<String>? opened,
  GoogleStep google = GoogleStep.noClient,
  Future<List<PlayMail>> Function(void Function(int, int))? mails,
}) => [
  googleStepProvider.overrideWith((ref) => google),
  gmailReceiptsProvider.overrideWithValue(mails ?? (_) async => const []),
  googleHomeProvider.overrideWithValue('/nonexistent-home'),
  expenseStoreProvider.overrideWithValue(store),
  pickFilesProvider.overrideWithValue((extensions, _) async {
    return [
      for (final f in files)
        if (extensions.any(f.name.endsWith)) f,
    ];
  }),
  openBillProvider.overrideWithValue((path) async {
    opened?.add(path);
    return true;
  }),
  googleImportProvider.overrideWith((ref) => FakeGoogle()),
];

/// A receipt of Google Play with the layout of the real ones. Made up.
PlayMail playReceipt(DateTime day, String item) => PlayMail(
  received: day,
  subject: 'Your Google Play Order Receipt',
  texts: ['Order number: GPA.0000-0000-0000-00000\n$item\nAuto-renewing'],
);

/// Taps [button] and gives the reader of the PDF, which works in an isolate,
/// the real time it needs.
Future<void> tapAndRead(WidgetTester t, Finder button) async {
  await t.runAsync(() async {
    await t.tap(button);
    for (var i = 0; i < 100; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await t.pump();
      if (find.byKey(const ValueKey('expense.save')).evaluate().isNotEmpty) {
        return;
      }
    }
  });
  await t.pumpAndSettle();
}

/// Taps where what follows began in [tapAndRead]'s real time.
Future<void> tapAndWait(WidgetTester t, Finder button) async {
  await t.tap(button);
  // Some of the work runs on the real clock, some on the test's: in turns.
  for (var i = 0; i < 8; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await t.pump();
  }
  await t.pumpAndSettle();
}
