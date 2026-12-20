import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/phone_share.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'projects/phone_session_fakes.dart';

const _paired = SavedPairing(
  host: '192.168.0.103',
  port: 9465,
  name: 'Pixel',
  deviceId: '7f3a9c1e',
  token: 'tok',
  tokenHosts: ['192.168.0.103:9465'],
  fingerprint: 'fp',
);

Future<void> _pump(
  WidgetTester tester,
  FakeSessionClient client, {
  String? shared,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        phoneSessionClientProvider.overrideWithValue(client),
        phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
        phoneShareTakerProvider.overrideWithValue(() async => shared),
      ],
      child: MaterialApp(
        home: PhoneShareListener(child: const Scaffold(body: SizedBox())),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('un testo condiviso apre la pagina con il testo', (tester) async {
    await _pump(tester, FakeSessionClient(), shared: 'Un link da leggere');
    expect(find.text('Un link da leggere'), findsOneWidget);
    expect(find.byKey(const ValueKey('phone.share.send')), findsOneWidget);
  });

  testWidgets('niente condiviso: nessuna pagina', (tester) async {
    await _pump(tester, FakeSessionClient());
    expect(find.byKey(const ValueKey('phone.share.send')), findsNothing);
  });

  testWidgets('il pulsante manda il testo alla chat libera con chat.send', (
    tester,
  ) async {
    final client = FakeSessionClient();
    client.handlers['chats.list'] = (_) async => {'activeId': 'libera-1'};
    client.handlers['chat.send'] = (_) async => {'accepted': true};
    await _pump(tester, client, shared: 'Un link da leggere');

    await tester.tap(find.byKey(const ValueKey('phone.share.send')));
    await tester.pumpAndSettle();

    final send = client.calls.lastWhere((c) => c.$1 == 'chat.send');
    expect(send.$2, {
      'project': null,
      'sessionId': 'libera-1',
      'text': 'Un link da leggere',
    });
    expect(find.byKey(const ValueKey('phone.share.send')), findsNothing);
  });

  testWidgets('senza chat libera aperta lo dice e non manda nulla', (
    tester,
  ) async {
    final client = FakeSessionClient();
    client.handlers['chats.list'] = (_) async => {'activeId': ''};
    await _pump(tester, client, shared: 'Un link da leggere');

    await tester.tap(find.byKey(const ValueKey('phone.share.send')));
    await tester.pumpAndSettle();

    expect(client.calls.any((c) => c.$1 == 'chat.send'), isFalse);
    expect(find.textContaining('chat libera aperta'), findsOneWidget);
  });

  testWidgets(
    'pagina di condivisione su 360 dp: testo lungo, pulsante intero',
    (tester) async {
      tester.view.physicalSize = const Size(720, 1560);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final long = 'Un testo molto lungo da condividere ' * 40;
      await _pump(tester, FakeSessionClient(), shared: long);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('phone.share.send')), findsOneWidget);
    },
  );

  testWidgets(
    'il telefono parte scollegato: apre il collegamento prima di mandare',
    (tester) async {
      final client = FakeSessionClient();
      client.handlers['chats.list'] = (_) async => {'activeId': 'libera-1'};
      client.handlers['chat.send'] = (_) async => {'accepted': true};
      await _pump(tester, client, shared: 'Un link da leggere');
      // Il collegamento parte da solo: _pump non ha mai aperto la scheda Progetti.
      await tester.tap(find.byKey(const ValueKey('phone.share.send')));
      await tester.pumpAndSettle();
      expect(client.calls.any((c) => c.$1 == 'chat.send'), isTrue);
    },
  );

  testWidgets('computer spento: lo dice e il testo resta sulla pagina', (
    tester,
  ) async {
    final client = FakeSessionClient();
    client.up = false;
    client.handlers['chats.list'] = (_) async => {'activeId': 'libera-1'};
    await _pump(tester, client, shared: 'Un link da leggere');

    await tester.tap(find.byKey(const ValueKey('phone.share.send')));
    await tester.pumpAndSettle();

    expect(client.calls.any((c) => c.$1 == 'chat.send'), isFalse);
    expect(find.text('Un link da leggere'), findsOneWidget);
    expect(find.textContaining('non risponde'), findsOneWidget);
  });
}
