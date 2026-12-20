import 'package:brainiac_plus/core/services/device_link/relay/relay_address.dart';
import 'package:flutter_test/flutter_test.dart';

/// Il segnaposto del punto d'incontro non deve mai uscire dal telefono come
/// indirizzo vero, e un indirizzo vero non deve mai passare dal ponte.
void main() {
  test('un indirizzo vero resta com\'è', () async {
    expect(await resolveLinkAddress('192.168.0.10', 9465), (
      host: '192.168.0.10',
      port: 9465,
    ));
  });

  test('il nome del segnaposto con un\'altra porta non è il segnaposto', () {
    expect(isRelayMarker(relayMarkerHost, 9465), isFalse);
    expect(isRelayMarker(relayMarkerHost, relayMarkerPort), isTrue);
  });

  test(
    'il segnaposto senza punto d\'incontro non porta da nessuna parte',
    () async {
      PhoneRelay.instance.endpoint = null;
      expect(
        await resolveLinkAddress(relayMarkerHost, relayMarkerPort),
        isNull,
      );
    },
  );
}
