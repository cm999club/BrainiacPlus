import 'package:brainiac_plus/core/services/cloud/cloud_engine_store.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_prices.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_spend_ledger.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_ledger.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/widgets/today_savings_chip.dart';
import 'package:brainiac_plus/features/dashboard/board/tiles/usage_tile.dart';
import 'package:brainiac_plus/features/settings/providers/cloud_engine_providers.dart';
import 'package:brainiac_plus/routes/app_routes.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'usage_fakes.dart';

final _now = DateTime(2026, 12, 23, 18);

Future<void> _pump(
  WidgetTester t,
  Widget child, {
  List<UsageRecord> usage = const [],
  double spent = 0,
}) async {
  SharedPreferences.setMockInitialValues({});
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        usageLedgerProvider.overrideWithValue(MemoryLedger(usage)),
        cloudSpendLedgerProvider.overrideWithValue(
          MemorySpend([
            if (spent > 0)
              CloudSpendRecord(
                at: DateTime(2026, 12, 20),
                project: '/p/alfa',
                provider: CloudProviderId.anthropic,
                model: 'claude-opus-5-5',
                usage: const CloudUsage(inputTokens: 1, outputTokens: 1),
                usd: spent,
              ),
          ]),
        ),
        cloudEnginesProvider.overrideWith(
          (ref) => FakeEngines({
            if (spent > 0)
              '/p/alfa': ProjectCloudEngine(
                provider: CloudProviderId.anthropic,
                model: 'claude-opus-5-5',
                acceptedAt: DateTime(2026, 11),
              ),
          }),
        ),
        cloudClockProvider.overrideWithValue(() => _now),
      ],
      child: MaterialApp(
        routes: {AppRoutes.usage: (_) => const Text('pagina')},
        home: Scaffold(body: Center(child: child)),
      ),
    ),
  );
  await t.pumpAndSettle();
}

UsageRecord _answer(DateTime at) => UsageRecord(
  at: at,
  source: 'chat',
  model: 'qwen3.8-27b',
  promptTokens: 1000000,
  completionTokens: 1000000,
  durationMs: 60000,
  energyWh: 100,
);

void main() {
  testWidgets('the chip: today only, the month of cloud in the tooltip', (
    t,
  ) async {
    await _pump(
      t,
      TodaySavingsChip(onTap: () {}),
      usage: [_answer(DateTime(2026, 12, 23, 9)), _answer(DateTime(2026, 12))],
      spent: 3.4,
    );
    expect(find.textContaining('€ 11,01'), findsOneWidget);
    expect(find.byIcon(AppIcons.savings), findsOneWidget);
    expect(t.widget<Tooltip>(find.byType(Tooltip)).message, contains('3,40'));
  });

  testWidgets('the chip turns to a warning near a cap', (t) async {
    await _pump(t, TodaySavingsChip(onTap: () {}), spent: 17);
    expect(find.byIcon(AppIcons.warning), findsOneWidget);
  });

  testWidgets('the tile: today, the week, the cloud, and the way in', (
    t,
  ) async {
    await _pump(
      t,
      const SizedBox(width: 300, height: 330, child: UsageTile()),
      usage: [
        _answer(DateTime(2026, 12, 23, 9)),
        _answer(DateTime(2026, 12, 20)),
        _answer(DateTime(2026, 12, 1)),
      ],
      spent: 3.4,
    );
    expect(find.text('€ 11,01'), findsOneWidget);
    expect(find.textContaining('€ 22,02'), findsOneWidget);
    expect(find.text('3,40 di 20,00 \$'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('usage.tile.open')));
    await t.pumpAndSettle();
    expect(find.text('pagina'), findsOneWidget);
  });
}
