import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/phone_session_client.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter_test/flutter_test.dart';

import 'phone_session_fakes.dart';

/// Il telefono dice che cosa sta facendo mentre si collega: la strada che
/// prova, quando riprova, e la sincronizzazione dopo.
void main() {
  const pairing = SavedPairing(
    host: '192.168.1.6',
    port: 9465,
    name: 'PC',
    deviceId: 'd1',
    token: 'tok',
    tokenHosts: ['192.168.1.6:9465'],
    fingerprint: 'fp',
  );

  test('la strada di ogni indirizzo', () {
    expect(linkRouteOf('192.168.1.6', 9465), LinkRoute.home);
    expect(linkRouteOf('nebula.local', 9465), LinkRoute.localName);
    expect(linkRouteOf('100.101.2.3', 9465), LinkRoute.tailnet);
    expect(linkRouteOf('direct.brainiac.invalid', 1), LinkRoute.direct);
    expect(linkRouteOf('relay.brainiac.invalid', 1), LinkRoute.relay);
  });

  test('i giri automatici si vedono: prova, aspetta, prova', () async {
    final client = FakeSessionClient()..up = false;
    final controller = PhoneLinkController(client, FakeStore(pairing));
    addTearDown(controller.dispose);
    const routes = [LinkRoute.home, LinkRoute.relay];

    client.report(const LinkProgress.trying(LinkRoute.relay, routes));
    await Future<void>.delayed(Duration.zero);
    expect(controller.state.connecting, isTrue);
    expect(controller.state.route, LinkRoute.relay);
    expect(controller.state.routes, routes);

    final at = DateTime(2026, 12, 12, 15, 0, 8);
    client.report(LinkProgress.waiting(at, routes));
    await Future<void>.delayed(Duration.zero);
    expect(controller.state.connecting, isFalse);
    expect(controller.state.route, isNull);
    expect(controller.state.retryAt, at);

    client.report(const LinkProgress.idle());
    await Future<void>.delayed(Duration.zero);
    expect(controller.state.retryAt, isNull);
    // Le strade del giro restano, per i passi.
    expect(controller.state.routes, routes);
  });

  test(
    'collegato: sincronizza finché strade e stato non sono arrivati',
    () async {
      final client = FakeSessionClient()
        ..up = false
        ..route = LinkRoute.relay;
      client.handlers['link.info'] = (_) async => {'relay': null};
      final controller = PhoneLinkController(client, FakeStore(pairing));
      addTearDown(controller.dispose);

      client.setUp(true);
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.connected, isTrue);
      expect(controller.state.syncing, isTrue);
      expect(controller.state.route, LinkRoute.relay);
      expect(controller.state.retryAt, isNull);

      // Le strade sono arrivate, lo stato della Home ancora no.
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(controller.state.syncing, isTrue);

      controller.markSynced();
      expect(controller.state.syncing, isFalse);
    },
  );

  test('senza la Home aperta, «sincronizzo» finisce da solo', () async {
    final client = FakeSessionClient()..up = false;
    client.handlers['link.info'] = (_) async => {'relay': null};
    final controller = PhoneLinkController(
      client,
      FakeStore(pairing),
      syncTimeout: const Duration(milliseconds: 40),
    );
    addTearDown(controller.dispose);
    client.setUp(true);
    await Future<void>.delayed(Duration.zero);
    expect(controller.state.syncing, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(controller.state.syncing, isFalse);
  });

  test('una progressione dopo il collegamento non lo smentisce', () async {
    final client = FakeSessionClient()..up = false;
    final controller = PhoneLinkController(client, FakeStore(pairing));
    addTearDown(controller.dispose);
    client.setUp(true);
    await Future<void>.delayed(Duration.zero);
    client.report(const LinkProgress.trying(LinkRoute.home, [LinkRoute.home]));
    await Future<void>.delayed(Duration.zero);
    expect(controller.state.connected, isTrue);
    expect(controller.state.connecting, isFalse);
  });
}
