import 'package:brainiac_plus/features/phone/automations/phone_automation_form.dart';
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

Future<FakeSessionClient> _pump(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 2412);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final client = FakeSessionClient();
  client.handlers['automations.create'] = (_) async => {'id': 'n1'};
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        phoneSessionClientProvider.overrideWithValue(client),
        phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
      ],
      child: const MaterialApp(home: PhoneAutomationForm()),
    ),
  );
  await tester.pumpAndSettle();
  return client;
}

void main() {
  testWidgets('una pianificazione a un tocco riempie il campo e parte così', (
    tester,
  ) async {
    final client = await _pump(tester);
    expect(find.text('Dal lunedì al venerdì alle 09:00'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('phone.auto.quick.0 9 * * 1-5')),
    );
    await tester.pump();
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('phone.auto.schedule')),
    );
    expect(field.controller!.text, '0 9 * * 1-5');

    await tester.enterText(
      find.byKey(const ValueKey('phone.auto.name')),
      'Riepilogo',
    );
    await tester.enterText(
      find.byKey(const ValueKey('phone.auto.instruction')),
      'Riassumi i progetti.',
    );
    // «Crea» si accende al fotogramma dopo nome e istruzione.
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('phone.auto.submit')));
    await tester.tap(find.byKey(const ValueKey('phone.auto.submit')));
    await tester.pump();
    final create = client.calls.lastWhere((c) => c.$1 == 'automations.create');
    expect(create.$2['schedule'], '0 9 * * 1-5');
  });

  testWidgets('un cron scritto a mano si rilegge in parole', (tester) async {
    await _pump(tester);
    await tester.enterText(
      find.byKey(const ValueKey('phone.auto.schedule')),
      '30 18 * * 5',
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('phone.auto.reads')), findsOneWidget);
    expect(find.text('Si legge: ogni venerdì alle 18:30'), findsOneWidget);
  });

  testWidgets('una frase non si rilegge: la legge il computer', (tester) async {
    await _pump(tester);
    await tester.enterText(
      find.byKey(const ValueKey('phone.auto.schedule')),
      'ogni mattina alle 8',
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('phone.auto.reads')), findsNothing);
  });
}
