import 'package:brainiac_plus/features/phone/automations/phone_automations_tab.dart';
import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../projects/phone_session_fakes.dart';

const _paired = SavedPairing(
  host: '192.168.0.103',
  port: 9465,
  name: 'Pixel',
  deviceId: '7f3a9c1e',
  token: 'tok',
  tokenHosts: ['192.168.0.103:9465'],
  fingerprint: 'fp',
);

Future<void> _pump(WidgetTester tester, Map<String, Object?> result) async {
  final client = FakeSessionClient();
  client.handlers['automations.list'] = (_) async => result;
  tester.view.physicalSize = const Size(1080, 6000);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        phoneSessionClientProvider.overrideWithValue(client),
        phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
      ],
      child: const MaterialApp(home: Scaffold(body: PhoneAutomationsTab())),
    ),
  );
  await tester.pumpAndSettle();
}

Map<String, Object?> _a(String id, {required bool active, String cron = ''}) =>
    {
      'id': id,
      'name': 'Attività $id',
      'active': active,
      'cron': cron,
      'successCount': 0,
      'failureCount': 0,
    };

void main() {
  testWidgets('accese e spente insieme: il filtro sceglie quali vedere', (
    tester,
  ) async {
    await _pump(tester, {
      'automations': [
        _a('on', active: true, cron: '*/5 * * * *'),
        _a('off', active: false, cron: '0 9 * * 1'),
      ],
    });
    expect(find.byKey(const ValueKey('phone.automation.on')), findsOneWidget);
    expect(find.byKey(const ValueKey('phone.automation.off')), findsOneWidget);
    // La pianificazione si legge in parole.
    expect(find.text('Ogni 5 minuti'), findsOneWidget);
    expect(find.text('Ogni lunedì alle 09:00'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('phone.automations.filter.paused')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('phone.automation.on')), findsNothing);
    expect(find.byKey(const ValueKey('phone.automation.off')), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('phone.automations.filter.active')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('phone.automation.on')), findsOneWidget);
    expect(find.byKey(const ValueKey('phone.automation.off')), findsNothing);
  });

  testWidgets('tutte accese: niente filtro', (tester) async {
    await _pump(tester, {
      'automations': [_a('on', active: true)],
    });
    expect(
      find.byKey(const ValueKey('phone.automations.filter.all')),
      findsNothing,
    );
    // Senza pianificazione si dice che non c'è.
    expect(find.text('Non impostato'), findsOneWidget);
  });

  testWidgets('nessuna attività: la lastra dice che cosa sono', (tester) async {
    await _pump(tester, {'automations': <Object?>[]});
    expect(
      find.byKey(const ValueKey('phone.automations.empty')),
      findsOneWidget,
    );
    expect(find.textContaining('Creane una'), findsOneWidget);
  });

  testWidgets('nessuna attività e niente permesso: si creano dal computer', (
    tester,
  ) async {
    await _pump(tester, {'automations': <Object?>[], 'canCreate': false});
    expect(find.textContaining('Si creano dal computer'), findsOneWidget);
  });
}
