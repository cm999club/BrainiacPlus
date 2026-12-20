import 'dart:math';

import 'package:brainiac_plus/core/services/device_link/link_identity.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/core/services/device_link/relay/relay_protocol.dart';
import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter_test/flutter_test.dart';

import 'phone_session_fakes.dart';

/// Un telefono collegato prima del punto d'incontro lo impara dal computer
/// alla prima sessione (`link.info`), senza un QR nuovo.
class _SavingStore extends FakeStore {
  _SavingStore(super.pairing);
  var saves = 0;
  @override
  Future<void> save(SavedPairing next) async {
    saves++;
    pairing = next;
  }
}

void main() {
  final token = generateDeviceToken(random: Random(3));
  final pairing = SavedPairing(
    host: '192.168.1.6',
    port: 9465,
    name: 'PC',
    deviceId: 'd1',
    token: token,
    tokenHosts: const ['192.168.1.6:9465'],
    fingerprint: certFingerprint([1, 2, 3]),
  );
  const base = 'https://relay.example.workers.dev';
  const room = 'AbCdEfGhIjKlMnOpQrStUv';

  test('il punto d\'incontro detto dal computer si ricorda', () async {
    final client = FakeSessionClient()
      ..handlers['link.info'] = (_) async => {
        'relay': {'base': base, 'room': room},
      };
    final store = _SavingStore(pairing);
    final controller = PhoneLinkController(client, store);
    await controller.syncRoutes();
    expect(store.saves, 1);
    expect(store.pairing!.relay, RelayEndpoint.tryParse(base, room));
    expect(store.pairing!.tokenHosts, contains('relay.brainiac.invalid:1'));
    expect(controller.state.pairing!.relay, isNotNull);
    // Già uguale: non si riscrive.
    await controller.syncRoutes();
    expect(store.saves, 1);
    controller.dispose();
  });

  test('un computer di prima (unknownMethod) non cambia niente', () async {
    final client = FakeSessionClient();
    final store = _SavingStore(pairing);
    final controller = PhoneLinkController(client, store);
    await controller.syncRoutes();
    expect(store.saves, 0);
    expect(store.pairing!.relay, isNull);
    controller.dispose();
  });

  test('il computer l\'ha spento: i segnaposto escono', () async {
    final client = FakeSessionClient()
      ..handlers['link.info'] = (_) async => {'relay': null};
    final store = _SavingStore(
      pairing.withRelay(RelayEndpoint.tryParse(base, room)),
    );
    final controller = PhoneLinkController(client, store);
    await controller.syncRoutes();
    expect(store.saves, 1);
    expect(store.pairing!.relay, isNull);
    expect(store.pairing!.tokenHosts, ['192.168.1.6:9465']);
    controller.dispose();
  });
}
