import 'dart:io';

import 'package:brainiac_plus/core/services/cloud/cloud_engine_store.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_prices.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_spend_ledger.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/cloud_engine_chip.dart';
import 'package:brainiac_plus/features/settings/providers/cloud_engine_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/services/cloud/cloud_bridge_support.dart' as cloud;
import '../../../support/find_tooltip.dart';

void main() {
  late Directory home;
  late CloudEngineStore store;
  const project = '/p/alfa';
  final now = DateTime(2026, 11, 21, 12);

  setUp(() {
    // The dialog shell reads the power-save setting.
    SharedPreferences.setMockInitialValues({});
    home = Directory.systemTemp.createTempSync('cloud_chip');
    store = CloudEngineStore(home: home.path);
  });
  tearDown(() => home.deleteSync(recursive: true));

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Widget child, {
    bool engine = true,
  }) async {
    if (engine) {
      store.write(
        project,
        ProjectCloudEngine(
          provider: CloudProviderId.anthropic,
          model: 'claude-opus-5-5',
          acceptedAt: now,
        ),
      );
    }
    final ledger = cloud.MemoryLedger()
      ..records.add(
        CloudSpendRecord(
          at: now,
          project: project,
          provider: CloudProviderId.anthropic,
          model: 'claude-opus-5-5',
          usage: const CloudUsage(outputTokens: 1),
          usd: 3.40,
        ),
      );
    final c = ProviderContainer(
      overrides: [
        activeProjectProvider.overrideWith((ref) => project),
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
        child: MaterialApp(home: Scaffold(body: child)),
      ),
    );
    await tester.pumpAndSettle();
    return c;
  }

  testWidgets('il chip: modello, cloud e spesa del mese', (tester) async {
    await pump(tester, const CloudEngineChip());
    expect(
      find.text('claude-opus-5-5 · cloud · 3,40 / 20,00 \$'),
      findsOneWidget,
    );
    expect(
      findTooltip('Questo progetto usa Claude con la sua chiave API'),
      findsOneWidget,
    );
  });

  testWidgets('senza motore cloud il chip non c\'è', (tester) async {
    await pump(tester, const CloudEngineChip(), engine: false);
    expect(find.textContaining('cloud'), findsNothing);
  });

  group('la card del tetto', () {
    Future<ProviderContainer> withNotice(WidgetTester tester) async {
      final c = await pump(tester, const CloudCapCard());
      c
          .read(cloudCapNoticesProvider.notifier)
          .raise(
            const CloudCapNotice(
              projectPath: project,
              capUsd: 20,
              spentUsd: 20.4,
            ),
          );
      await tester.pumpAndSettle();
      return c;
    }

    testWidgets('il testo e le tre azioni', (tester) async {
      await withNotice(tester);
      expect(
        find.text('Tetto mensile di 20,00 \$ raggiunto per questo progetto'),
        findsOneWidget,
      );
      expect(find.text('Alza il tetto'), findsOneWidget);
      expect(find.text('Continua in locale questo mese'), findsOneWidget);
      expect(find.text('Ferma'), findsOneWidget);
    });

    testWidgets('«Continua in locale questo mese» fino al primo del mese', (
      tester,
    ) async {
      final c = await withNotice(tester);
      await tester.tap(find.text('Continua in locale questo mese'));
      await tester.pumpAndSettle();
      expect(store.read(project)!.localUntil, startOfNextMonth(now));
      expect(c.read(projectCloudEngineProvider(project)), isNull);
      expect(c.read(cloudCapNoticesProvider), isEmpty);
    });

    testWidgets('«Alza il tetto» scrive il tetto nuovo', (tester) async {
      final c = await withNotice(tester);
      await tester.tap(find.text('Alza il tetto'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('cap-raise-field')),
        '40',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('cap-raise-ok')));
      await tester.pumpAndSettle();
      expect(store.read(project)!.capUsd, 40);
      expect(c.read(cloudCapNoticesProvider), isEmpty);
    });

    testWidgets('due progetti al tetto: ognuno la sua card', (tester) async {
      final c = await pump(tester, const CloudCapCard());
      final notices = c.read(cloudCapNoticesProvider.notifier);
      notices.raise(
        const CloudCapNotice(projectPath: project, capUsd: 20, spentUsd: 20.4),
      );
      notices.raise(
        const CloudCapNotice(projectPath: '/p/beta', capUsd: 5, spentUsd: 6),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Tetto mensile di 20,00 \$ raggiunto per questo progetto'),
        findsOneWidget,
      );
      await tester.tap(find.text('Ferma'));
      await tester.pumpAndSettle();
      expect(c.read(cloudCapNoticesProvider).keys, ['/p/beta']);
    });

    testWidgets('«Ferma» toglie la card', (tester) async {
      final c = await withNotice(tester);
      await tester.tap(find.text('Ferma'));
      await tester.pumpAndSettle();
      expect(c.read(cloudCapNoticesProvider), isEmpty);
      expect(find.text('Ferma'), findsNothing);
    });
  });
}
