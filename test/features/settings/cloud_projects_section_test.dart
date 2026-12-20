import 'dart:io';

import 'package:brainiac_plus/core/services/cloud/cloud_engine_store.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_prices.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_spend_ledger.dart';
import 'package:brainiac_plus/core/widgets/service_mark.dart';
import 'package:brainiac_plus/features/settings/providers/cloud_engine_providers.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/cloud_projects_section.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/services/cloud/cloud_bridge_support.dart' as cloud;

void main() {
  late Directory home;
  final now = DateTime(2026, 11, 21, 12);

  setUp(() => home = Directory.systemTemp.createTempSync('cloud_section'));
  tearDown(() => home.deleteSync(recursive: true));

  Future<void> pump(
    WidgetTester tester, {
    bool engine = true,
    DateTime? localUntil,
  }) async {
    final store = CloudEngineStore(home: home.path);
    if (engine) {
      store.write(
        '/p/alfa',
        ProjectCloudEngine(
          provider: CloudProviderId.anthropic,
          model: 'claude-sonnet-5-5',
          acceptedAt: now,
          localUntil: localUntil,
        ),
      );
    }
    final ledger = cloud.MemoryLedger()
      ..records.add(
        CloudSpendRecord(
          at: now,
          project: '/p/alfa',
          provider: CloudProviderId.anthropic,
          model: 'claude-sonnet-5-5',
          usage: const CloudUsage(outputTokens: 1),
          usd: 1.25,
        ),
      );
    final c = ProviderContainer(
      overrides: [
        cloudEngineStoreProvider.overrideWithValue(store),
        cloudSpendLedgerProvider.overrideWithValue(ledger),
        cloudClockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(c.dispose);
    c.read(cloudSpendRecordsProvider);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: const MaterialApp(home: Scaffold(body: CloudProjectsSection())),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('i progetti col motore cloud, e la loro spesa', (tester) async {
    await pump(tester);
    expect(find.text('alfa'), findsOneWidget);
    expect(find.byType(ServiceMark), findsOneWidget);
    expect(find.text('Anthropic · claude-sonnet-5-5'), findsOneWidget);
    expect(find.text('1,25 / 20,00 \$'), findsOneWidget);
    expect(find.text('in locale questo mese'), findsNothing);
  });

  testWidgets('un progetto in locale fino a fine mese lo dice', (tester) async {
    await pump(tester, localUntil: startOfNextMonth(now));
    expect(find.text('alfa'), findsOneWidget);
    expect(find.text('in locale questo mese'), findsOneWidget);
  });

  testWidgets('nessun progetto usa il cloud', (tester) async {
    await pump(tester, engine: false);
    expect(find.text('Nessun progetto usa il cloud'), findsOneWidget);
  });
}
