import 'package:brainiac_plus/features/ai_assistant/usage/usage_ledger.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_screen.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:brainiac_plus/core/widgets/model_logo.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../support/find_model_logo.dart';

class _MemoryLedger implements UsageLedger {
  final List<UsageRecord> rows;
  _MemoryLedger(this.rows);
  @override
  Future<void> append(UsageRecord record) async => rows.add(record);
  @override
  Future<List<UsageRecord>> readAll() async => List.of(rows);
}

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

Future<void> _pump(WidgetTester tester, List<UsageRecord> rows) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1400, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [usageLedgerProvider.overrideWithValue(_MemoryLedger(rows))],
      child: MaterialApp(home: UsageScreen(now: () => _now)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('totals for today, 30 days and ever, at Sonnet 5.5 prices', (
    tester,
  ) async {
    await _pump(tester, [
      _row(DateTime(2026, 10, 9, 10)),
      _row(DateTime(2026, 9, 20)),
      _row(DateTime(2026, 6, 1)),
    ]);

    // 1M in × $2 + 1M out × $10 = $12 × 0,92 = €11,04 − 0,1 kWh × 0,30 €.
    expect(find.text('€ 11,01'), findsOneWidget); // today
    expect(find.text('€ 22,02'), findsOneWidget); // 30 days
    // Ever — and the only model's row in the table, same three answers.
    expect(find.text('€ 33,03'), findsNWidgets(2));
    expect(find.text('qwen3.8-27b'), findsOneWidget);
  });

  testWidgets('estimates carry the «~»', (tester) async {
    await _pump(tester, [_row(DateTime(2026, 10, 9, 10), estimated: true)]);
    // Today, 30 days, ever; the model table shows money without the mark.
    expect(find.text('~€ 11,01'), findsNWidgets(3));
  });

  testWidgets('an empty ledger says what will appear, not zeros', (
    tester,
  ) async {
    await _pump(tester, []);
    expect(find.text('ANCORA NIENTE'), findsOneWidget);
    expect(find.text('€ 0,00'), findsNothing);
  });

  test('euro formatting', () {
    expect(formatEur(12.345), '€ 12,35');
    expect(formatEur(0.004), '< € 0,01');
    expect(formatEur(0), '€ 0,00');
    expect(formatEur(-1.5), '-€ 1,50');
  });

  testWidgets("«Per modello» and the price chips carry the makers' logos", (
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
    expect(findModelLogo(ModelMaker.qwen, size: 16), findsOneWidget);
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
