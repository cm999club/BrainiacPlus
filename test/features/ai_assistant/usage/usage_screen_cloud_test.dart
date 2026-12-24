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

import 'usage_fakes.dart';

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
  List<UsageRecord> usage = const [],
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1400, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        usageLedgerProvider.overrideWithValue(MemoryLedger(usage)),
        cloudSpendLedgerProvider.overrideWithValue(MemorySpend(spend)),
        cloudEnginesProvider.overrideWith((ref) => FakeEngines(engines)),
        cloudClockProvider.overrideWithValue(() => _now),
      ],
      child: MaterialApp(home: UsageScreen(now: () => _now)),
    ),
  );
  await tester.pumpAndSettle();
}

ProjectCloudEngine _engine({double cap = 20}) => ProjectCloudEngine(
  provider: CloudProviderId.anthropic,
  model: 'claude-opus-5-5',
  capUsd: cap,
  acceptedAt: DateTime(2026, 10, 1),
);

void main() {
  ProjectCloudEngine? engineOf(WidgetTester t) => ProviderScope.containerOf(
    t.element(find.byType(UsageScreen)),
  ).read(cloudEnginesProvider)['/p/alfa'];

  testWidgets('la spesa cloud vera, per progetto, col tetto', (tester) async {
    await _pump(
      tester,
      [
        _spend(DateTime(2026, 11, 3), 1.40),
        _spend(DateTime(2026, 11, 20), 2.00),
        _spend(DateTime(2026, 10, 30), 5.00),
      ],
      engines: {'/p/alfa': _engine()},
    );
    expect(find.text('Spesa cloud vera'), findsOneWidget);
    expect(find.text('alfa'), findsOneWidget);
    expect(find.text('Anthropic · claude-opus-5-5'), findsOneWidget);
    expect(find.text('3,40 di 20,00 \$'), findsOneWidget);
    expect(find.text('8,40 \$ da sempre'), findsOneWidget);
  });

  testWidgets('senza spesa cloud il pannello non c\'è', (tester) async {
    await _pump(tester, const []);
    expect(find.text('Spesa cloud vera'), findsNothing);
  });

  testWidgets('il tetto si cambia da qui: niente zero, e un tetto già '
      'superato lo dice prima', (tester) async {
    await _pump(
      tester,
      [_spend(DateTime(2026, 11, 3), 3.40)],
      engines: {'/p/alfa': _engine()},
    );
    await tester.tap(find.byKey(const ValueKey('usage.cap./p/alfa')));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('usage.cap.field'));

    await tester.enterText(field, '0');
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('usage.cap.save')),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();
    expect(field, findsOneWidget);
    expect(engineOf(tester)!.capUsd, 20);

    await tester.enterText(field, '3');
    await tester.pump();
    expect(find.textContaining('si fermano subito'), findsOneWidget);

    await tester.enterText(field, '35,5');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('usage.cap.save')));
    await tester.pumpAndSettle();
    expect(field, findsNothing);
    expect(engineOf(tester)!.capUsd, 35.5);
    expect(find.text('3,40 di 35,50 \$'), findsOneWidget);
  });

  testWidgets('in locale fino a fine mese, e ritorno', (tester) async {
    await _pump(tester, const [], engines: {'/p/alfa': _engine()});
    await tester.tap(find.byKey(const ValueKey('usage.local./p/alfa')));
    await tester.pumpAndSettle();
    expect(engineOf(tester)!.localUntil, DateTime(2026, 12));

    await tester.tap(find.byKey(const ValueKey('usage.cloud./p/alfa')));
    await tester.pumpAndSettle();
    expect(engineOf(tester)!.localUntil, isNull);
  });

  testWidgets('una risposta del cloud non è un risparmio', (tester) async {
    UsageRecord answer(String model, int hour) => UsageRecord(
      at: DateTime(2026, 11, 20, hour),
      source: 'chat',
      project: '/p/alfa',
      model: model,
      promptTokens: 1000000,
      completionTokens: 1000000,
      durationMs: 60000,
      energyWh: 100,
    );
    await _pump(
      tester,
      [_spend(DateTime(2026, 11, 20, 10), 2)],
      engines: {'/p/alfa': _engine()},
      usage: [answer('claude-opus-5-5', 10), answer('qwen3.8-27b', 12)],
    );
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('usage.saved'))).data,
      '€ 11,01',
    );
  });
}
