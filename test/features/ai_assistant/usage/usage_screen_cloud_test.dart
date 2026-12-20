import 'package:brainiac_plus/core/services/cloud/cloud_engine_store.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_prices.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_spend_ledger.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_ledger.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_screen.dart';
import 'package:brainiac_plus/features/settings/providers/cloud_engine_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoUsage implements UsageLedger {
  @override
  Future<void> append(UsageRecord record) async {}
  @override
  Future<List<UsageRecord>> readAll() async => const [];
}

class _Spend implements CloudSpendLedger {
  _Spend(this.records);
  final List<CloudSpendRecord> records;
  @override
  Future<void> append(CloudSpendRecord record) async => records.add(record);
  @override
  Future<List<CloudSpendRecord>> readAll() async => List.of(records);
}

class _Engines extends CloudEnginesNotifier {
  _Engines(Map<String, ProjectCloudEngine> engines)
    : super(const CloudEngineStore(home: '/nonexistent-home')) {
    state = engines;
  }
}

final _now = DateTime(2026, 11, 21, 12);

CloudSpendRecord _spend(DateTime at, double usd) => CloudSpendRecord(
  at: at,
  project: '/p/alfa',
  provider: CloudProviderId.anthropic,
  model: 'claude-opus-5-5',
  usage: const CloudUsage(inputTokens: 1000, outputTokens: 100),
  usd: usd,
);

Future<void> _pump(
  WidgetTester tester,
  List<CloudSpendRecord> spend, {
  Map<String, ProjectCloudEngine> engines = const {},
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1400, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        usageLedgerProvider.overrideWithValue(_NoUsage()),
        cloudSpendLedgerProvider.overrideWithValue(_Spend(spend)),
        cloudEnginesProvider.overrideWith((ref) => _Engines(engines)),
        cloudClockProvider.overrideWithValue(() => _now),
      ],
      child: MaterialApp(home: UsageScreen(now: () => _now)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('la spesa cloud reale, per progetto, col tetto', (tester) async {
    await _pump(
      tester,
      [
        _spend(DateTime(2026, 11, 3), 1.40),
        _spend(DateTime(2026, 11, 20), 2.00),
        _spend(DateTime(2026, 10, 30), 5.00),
      ],
      engines: {
        '/p/alfa': ProjectCloudEngine(
          provider: CloudProviderId.anthropic,
          model: 'claude-opus-5-5',
          acceptedAt: DateTime(2026, 10, 1),
        ),
      },
    );
    expect(find.text('SPESA CLOUD REALE'), findsOneWidget);
    expect(find.text('alfa'), findsOneWidget);
    expect(find.text('Anthropic · claude-opus-5-5'), findsOneWidget);
    expect(find.text('3,40 / 20,00 \$ questo mese'), findsOneWidget);
    expect(find.text('8,40 \$ da sempre'), findsOneWidget);
  });

  testWidgets('senza spesa cloud il pannello non c\'è', (tester) async {
    await _pump(tester, const []);
    expect(find.text('SPESA CLOUD REALE'), findsNothing);
  });
}
