// «Le mie spese» drawn to PNG, for a reviewer to look at.
//
//   mkdir -p /abs/folder && EXPENSES_PNG=/abs/folder \
//     flutter test test/features/ai_assistant/usage/expenses/expenses_png_test.dart
//
// Without EXPENSES_PNG the group is skipped. Names and figures are made up.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/l10n/app_language.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/expenses/expense.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/expenses/expense_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/expenses/google_subscriptions.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_screen.dart';
import 'package:brainiac_plus/features/settings/providers/cloud_engine_providers.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../dashboard/dashboard_png.dart' show loadDashboardPngFonts;
import '../usage_fakes.dart';
import 'expense_fakes.dart';

final _now = DateTime(2026, 12, 24, 18);

final _made = [
  for (final (m, eur, kwh) in const [
    (4, 96.4, 310.0),
    (6, 88.1, 282.0),
    (8, 131.7, 455.0),
    (10, 128.47, 412.0),
    (12, 139.2, 468.0),
  ])
    Expense(
      id: 'luce$m',
      kind: ExpenseKind.bill,
      name: 'Energia Esempio',
      amount: eur,
      category: ExpenseCategory.electricity,
      date: DateTime(2026, m, m == 12 ? 29 : 24),
      paid: m != 12,
      bill: BillDetails(kwh: kwh, pdf: '${'a' * 64}.pdf'),
    ),
  Expense(
    id: 'acqua',
    kind: ExpenseKind.bill,
    name: 'Acquedotto di Prova',
    amount: 41.6,
    category: ExpenseCategory.water,
    date: DateTime(2026, 12, 18),
    bill: const BillDetails(),
  ),
  Expense(
    id: 'fibra',
    kind: ExpenseKind.subscription,
    name: 'Fibra di casa',
    amount: 27.9,
    category: ExpenseCategory.internet,
    date: DateTime(2025, 3, 5),
    every: Recurrence.monthly,
  ),
  Expense(
    id: 'nuvola',
    kind: ExpenseKind.subscription,
    name: 'Nuvola 100 GB',
    amount: 1.99,
    category: ExpenseCategory.software,
    date: DateTime(2026, 1, 14),
    every: Recurrence.monthly,
    source: 'google:Nuvola 100 GB',
  ),
  Expense(
    id: 'film',
    kind: ExpenseKind.subscription,
    name: 'Cinema in salotto',
    amount: 13.99,
    category: ExpenseCategory.entertainment,
    date: DateTime(2026, 2, 27),
    every: Recurrence.monthly,
  ),
  Expense(
    id: 'auto',
    kind: ExpenseKind.other,
    name: 'Assicurazione dell’auto',
    amount: 412,
    category: ExpenseCategory.insurance,
    date: DateTime(2026, 9, 12),
    every: Recurrence.yearly,
  ),
  Expense(
    id: 'vecchio',
    kind: ExpenseKind.subscription,
    name: 'Palestra',
    amount: 35,
    category: ExpenseCategory.health,
    date: DateTime(2026, 1, 3),
    every: Recurrence.monthly,
    ended: DateTime(2026, 8, 3),
  ),
];

final _earned = [
  Expense(
    id: 'stipendio',
    kind: ExpenseKind.salary,
    name: 'Stipendio',
    amount: 1650,
    date: DateTime(2025, 1, 27),
    every: Recurrence.monthly,
  ),
  Expense(
    id: 'tredicesima',
    kind: ExpenseKind.salary,
    name: 'Tredicesima',
    amount: 1500,
    date: DateTime(2025, 12, 18),
    every: Recurrence.yearly,
  ),
  Expense(
    id: 'contratto',
    kind: ExpenseKind.contract,
    name: 'Sito per lo Studio Esempio',
    amount: 300,
    date: DateTime(2026, 6, 10),
    every: Recurrence.monthly,
    ended: DateTime(2027, 5, 31),
  ),
  Expense(
    id: 'gestione',
    kind: ExpenseKind.management,
    name: 'Gestione pagina social',
    amount: 180,
    date: DateTime(2026, 3, 5),
    every: Recurrence.monthly,
  ),
  Expense(
    id: 'foto',
    kind: ExpenseKind.income,
    name: 'Servizio fotografico',
    amount: 420,
    date: DateTime(2026, 12, 15),
  ),
];

void main() {
  final dir = Platform.environment['EXPENSES_PNG'];
  final bill = File('test/fixtures/bills/luce.pdf').readAsBytesSync();
  const google = [
    GoogleSubscription(
      title: 'Nuvola 100 GB',
      amount: 1.99,
      every: Recurrence.monthly,
      state: 'ACTIVE',
    ),
    GoogleSubscription(
      title: 'Meteo Pro',
      amount: 9.99,
      every: Recurrence.yearly,
      state: 'EXPIRED',
    ),
  ];
  group('png', skip: dir == null ? 'EXPENSES_PNG non impostata' : null, () {
    for (final (name, size) in const [
      ('piena', Size(1440, 1500)),
      ('piena', Size(1000, 2000)),
      ('piena', Size(420, 3600)),
      ('vuota', Size(1440, 900)),
      ('bolletta', Size(1200, 900)),
      ('nuova', Size(420, 900)),
      ('google', Size(1200, 900)),
      ('entrate', Size(1440, 1300)),
      ('entrate', Size(420, 3000)),
      ('stipendio', Size(1200, 900)),
    ]) {
      testWidgets('$name ${size.width}', (t) async {
        await t.runAsync(loadDashboardPngFonts);
        SharedPreferences.setMockInitialValues({});
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          ProviderScope(
            overrides: [
              ...expenseOverrides(
                MemoryExpenses(switch (name) {
                  'vuota' => [],
                  'entrate' || 'stipendio' => [..._made, ..._earned],
                  _ => _made,
                }),
                files: [(name: 'luce-ottobre.pdf', bytes: bill)],
              ),
              usageLedgerProvider.overrideWithValue(MemoryLedger([])),
              cloudSpendLedgerProvider.overrideWithValue(MemorySpend([])),
              cloudClockProvider.overrideWithValue(() => _now),
            ],
            child: RepaintBoundary(
              key: const ValueKey('png'),
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                // The system's light theme: the page stays dark all the same.
                theme: AppTheme.lightTheme,
                locale: const Locale('it'),
                supportedLocales: AppLanguage.supportedLocales,
                localizationsDelegates: const [
                  AppLocalizations.delegate,
                  ...GlobalMaterialLocalizations.delegates,
                ],
                home: UsageScreen(now: () => _now),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(
          find.text(
            name == 'entrate' || name == 'stipendio'
                ? 'Le mie entrate'
                : 'Le mie spese',
          ),
        );
        await t.pumpAndSettle();
        if (name == 'bolletta') {
          await tapAndRead(t, find.byKey(const ValueKey('expenses.upload')));
        } else if (name == 'nuova' || name == 'stipendio') {
          await t.tap(find.byKey(const ValueKey('expenses.add')));
        } else if (name == 'google') {
          final c = ProviderScope.containerOf(
            t.element(find.byType(UsageScreen)),
          );
          (c.read(googleImportProvider.notifier) as FakeGoogle).give(google);
          await t.pumpAndSettle();
          final show = find.byKey(const ValueKey('expenses.google.show'));
          await t.ensureVisible(show);
          await t.tap(show);
        }
        await t.pumpAndSettle();
        final b = t.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('png')),
        );
        await t.runAsync(() async {
          for (final e in find.byType(Image).evaluate()) {
            await precacheImage((e.widget as Image).image, e);
          }
        });
        await t.pumpAndSettle();
        await t.runAsync(() async {
          final img = await b.toImage(pixelRatio: 2);
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          await File(
            '$dir/spese-$name-${size.width.round()}.png',
          ).writeAsBytes(png!.buffer.asUint8List());
        });
      });
    }
  });
}
