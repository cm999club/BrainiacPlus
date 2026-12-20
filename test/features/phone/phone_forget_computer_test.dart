import 'dart:async';

import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

/// «Dimentica il computer»: il telefono toglie chiave e indirizzi, chiude la
/// sessione, e da lì è «mai collegato». Il collegamento sul computer resta
/// finché non lo si scollega lì: il telefono non lo può fare.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('clear() dimentica il collegamento: al riavvio non c\'è più', () async {
    final store = PhonePairingStore();
    await store.save(_paired);
    expect(await store.load(), isNotNull);

    await store.clear();

    expect(await store.load(), isNull);
  });

  test('forget() toglie chiave e indirizzi, chiude la sessione e non '
      'riconnette', () async {
    final store = PhonePairingStore();
    await store.save(_paired);
    final client = FakeSessionClient();
    final link = PhoneLinkController(client, store);
    await link.refresh();
    expect(link.state.paired, isTrue);

    await link.forget();

    expect(link.state.paired, isFalse);
    expect(link.state.pairing, isNull);
    expect(link.state.connected, isFalse);
    expect(link.state.reason, isNull);
    expect(link.state.loaded, isTrue);
    expect(client.disconnects, 1);
    expect(await store.load(), isNull);

    final connectsBefore = client.connectCalls;
    await link.refresh();
    expect(client.connectCalls, connectsBefore);
    link.dispose();
  });

  // G1: mentre lo store scrive, un tentativo già in volo o il timer di riprova
  // non deve poter aprire una sessione con la chiave che si sta togliendo. La
  // sessione si chiude prima di toccare lo store.
  test('G1: forget() chiude la sessione prima che lo store finisca', () async {
    final store = _SlowClearStore();
    final client = FakeSessionClient();
    final link = PhoneLinkController(client, store);

    final done = link.forget();
    await Future<void>.delayed(Duration.zero);

    expect(store.clearStarted, isTrue);
    expect(client.disconnects, 1);

    store.gate.complete();
    await done;
    expect(link.state.paired, isFalse);
    link.dispose();
  });
}

/// Store il cui clear() aspetta un Completer: lo store è fermo a metà.
class _SlowClearStore extends PhonePairingStore {
  final gate = Completer<void>();
  var clearStarted = false;

  @override
  Future<void> clear() async {
    clearStarted = true;
    await gate.future;
    await super.clear();
  }
}
