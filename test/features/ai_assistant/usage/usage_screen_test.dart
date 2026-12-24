import 'package:brainiac_plus/features/ai_assistant/usage/usage_format.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_ledger.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_period.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_screen.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:brainiac_plus/core/widgets/model_logo.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../support/find_model_logo.dart';
import 'usage_fakes.dart';

final _now = DateTime(2026, 10, 9, 18);

UsageRecord _row(DateTime at, {bool estimated = false}) => UsageRecord(
  at: at,
  source: 'chat',
  model: 'qwen3.8-27b',
  promptTokens: 1000000,
  completionTokens: 1000000,
  estimated: estimated,
  durationMs: 60000,
  energyWh: 100,
);

Future<void> _pump(
  WidgetTester tester,
  List<UsageRecord> rows, {
  Size size = const Size(1400, 1800),
  Locale locale = const Locale('it'),
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [usageLedgerProvider.overrideWithValue(MemoryLedger(rows))],
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        home: UsageScreen(now: () => _now),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  Future<void> period(WidgetTester t, UsagePeriod p) async {
    await t.tap(find.byKey(ValueKey('usage.switch.$p')));
    await t.pumpAndSettle();
  }

  String saved(WidgetTester t) =>
      t.widget<Text>(find.byKey(const ValueKey('usage.saved'))).data!;

  testWidgets('the period chosen decides the figure, at Sonnet 5.5 prices', (
    tester,
  ) async {
    await _pump(tester, [
      _row(DateTime(2026, 10, 9, 10)),
      _row(DateTime(2026, 9, 20)),
      _row(DateTime(2026, 6, 1)),
      _row(DateTime(2025, 6, 1)),
    ]);

    // 1M in × $2 + 1M out × $10 = $12 × 0,92 = €11,04 − 0,1 kWh × 0,30 €.
    expect(saved(tester), '€ 22,02'); // thirty days, on opening
    await period(tester, UsagePeriod.today);
    expect(saved(tester), '€ 11,01');
    await period(tester, UsagePeriod.year);
    expect(saved(tester), '€ 33,03');
    await period(tester, UsagePeriod.ever);
    expect(saved(tester), '€ 44,04');
    expect(find.text('qwen3.8-27b'), findsOneWidget);
  });

  testWidgets('estimates carry the «~»', (tester) async {
    await _pump(tester, [_row(DateTime(2026, 10, 9, 10), estimated: true)]);
    expect(saved(tester), '~€ 11,01');
  });

  testWidgets('an empty ledger says what will appear, not zeros', (
    tester,
  ) async {
    await _pump(tester, []);
    expect(find.text('Ancora niente'), findsOneWidget);
    expect(find.byKey(const ValueKey('usage.saved')), findsNothing);
    expect(find.text('€ 0,00'), findsNothing);
  });

  testWidgets('an empty period offers the whole history', (tester) async {
    await _pump(tester, [_row(DateTime(2026, 6, 1))]);
    expect(find.byKey(const ValueKey('usage.saved')), findsNothing);
    await tester.tap(find.text('Guarda da sempre'));
    await tester.pumpAndSettle();
    expect(saved(tester), '€ 11,01');
  });

  testWidgets('a bar chosen filters who worked, arrows move it, Esc and a '
      'new period let it go', (tester) async {
    await _pump(tester, [
      _row(DateTime(2026, 10, 9, 10)),
      UsageRecord(
        at: DateTime(2026, 10, 8, 10),
        source: 'team',
        model: 'gemma4:12b',
        promptTokens: 1000,
        completionTokens: 1000,
        durationMs: 1000,
        energyWh: 1,
      ),
    ]);
    Finder bar(int day) => find.byKey(
      ValueKey('usage.bar.${DateTime(2026, 10, day).toIso8601String()}'),
    );
    expect(find.text('gemma4:12b'), findsOneWidget);
    await tester.tap(bar(9));
    await tester.pumpAndSettle();
    expect(find.text('gemma4:12b'), findsNothing);
    expect(find.text('qwen3.8-27b'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('gemma4:12b'), findsOneWidget);
    expect(find.text('qwen3.8-27b'), findsNothing);

    // The page stays: Esc first frees the bar.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('qwen3.8-27b'), findsOneWidget);
    expect(find.text('gemma4:12b'), findsOneWidget);

    await tester.tap(bar(8));
    await tester.pumpAndSettle();
    await period(tester, UsagePeriod.week);
    expect(find.text('qwen3.8-27b'), findsOneWidget);
  });

  testWidgets('without a reading of the watts it says so, and the watts '
      'written by hand enter the sums', (tester) async {
    await _pump(tester, [
      for (var i = 0; i < 2; i++)
        UsageRecord(
          at: DateTime(2026, 10, 9, 10 + i),
          source: 'chat',
          model: 'qwen3.8-27b',
          promptTokens: 1000000,
          completionTokens: 1000000,
          durationMs: 3600000,
        ),
    ]);
    expect(saved(tester), '€ 22,08');
    expect(find.text('La corrente non è contata'), findsOneWidget);

    await tester.tap(find.text('Scrivi i watt'));
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: find.byKey(const ValueKey('usage.watts')),
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    tester.testTextInput.enterText('200');
    await tester.pumpAndSettle();
    // Two hours at 200 W = 0,4 kWh × 0,30 €, and an estimate from now on.
    expect(saved(tester), '~€ 21,96');
    expect(find.text('La corrente non è contata'), findsNothing);
  });

  testWidgets('a price typed digit by digit keeps the field, and «Ripristina» '
      'brings the defaults back', (tester) async {
    await _pump(tester, [_row(DateTime(2026, 10, 9, 10))]);
    final field = find.byKey(const ValueKey('usage.in'));
    await tester.tap(field);
    for (final text in ['4', '4,', '4,5']) {
      await tester.enterText(field, text);
      await tester.pumpAndSettle();
      expect(find.text(text), findsOneWidget);
    }
    // 4,5 + 10 = $14,5 × 0,92 − 0,03.
    expect(saved(tester), '€ 13,31');
    expect(find.widgetWithText(Chip, 'Personalizzato'), findsOneWidget);

    await tester.enterText(field, '');
    await tester.pumpAndSettle();
    expect(saved(tester), '€ 13,31', reason: 'an empty field changes nothing');

    await tester.tap(find.byKey(const ValueKey('usage.reset')));
    await tester.pumpAndSettle();
    expect(saved(tester), '€ 11,01');
  });

  for (final language in AppLocalizations.supportedLocales) {
    testWidgets('$language: at 800 px and with large text nothing overflows', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _pump(
        tester,
        [_row(DateTime(2026, 10, 9, 10))],
        size: const Size(800, 600),
        locale: language,
      );
      expect(tester.takeException(), isNull);
    });
  }

  test('euro formatting', () {
    expect(formatEur(12.345), '€ 12,35');
    expect(formatEur(0.004), '< € 0,01');
    expect(formatEur(0), '€ 0,00');
    expect(formatEur(-1.5), '-€ 1,50');
    expect(formatEur(1234567.8), '€ 1.234.567,80');
  });

  test('tokens, energy, time and typed prices', () {
    expect(formatTokenCount(20228000), '20,2 M');
    expect(formatTokenCount(950), '950');
    expect(formatEnergy(4140), '4,14 kWh');
    expect(formatEnergy(42), '42 Wh');
    expect(formatSpan(65220000), '18 h 7 min');
    expect(formatPlain(0.3), '0,30');
    expect(formatPlain(0.125), '0,125');
    expect(formatPlain(10), '10');
    expect(parsePlain(' 0,3 '), 0.3);
    expect(parsePlain('0.3'), 0.3);
    expect(parsePlain('1,2,3'), isNull);
    expect(parsePlain(''), isNull);
  });

  testWidgets("The breakdown and the price chips carry the makers' logos", (
    tester,
  ) async {
    await _pump(tester, [
      _row(DateTime(2026, 10, 9, 10)),
      UsageRecord(
        at: DateTime(2026, 10, 9, 11),
        source: 'chat',
        model: 'claude-3-5-sonnet-latest',
        promptTokens: 1000,
        completionTokens: 1000,
        estimated: false,
        durationMs: 1000,
        energyWh: 1,
      ),
    ]);
    expect(findModelLogo(ModelMaker.qwen, size: 22), findsOneWidget);
    // A local model named after Claude: no cloud logo in the table.
    final claude = find.text('claude-3-5-sonnet-latest');
    expect(
      find.descendant(
        of: find.ancestor(of: claude, matching: find.byType(Row)).first,
        matching: find.byType(ModelLogo),
      ),
      findsNothing,
    );
    // The price chips are Claude by construction: Anthropic's logo.
    final chips = tester.widgetList<ChoiceChip>(find.byType(ChoiceChip));
    expect(chips, isNotEmpty);
    for (final chip in chips) {
      expect(
        chip.avatar,
        isA<ModelLogo>().having((l) => l.maker, 'maker', ModelMaker.anthropic),
      );
    }
  });
}
