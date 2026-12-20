import 'package:brainiac_plus/core/services/pairing_link.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:brainiac_plus/core/services/device_link/relay/relay_address.dart';
import 'package:brainiac_plus/core/services/device_link/relay/relay_protocol.dart';

void main() {
  test('quello che il desktop scrive, il telefono lo rilegge identico', () {
    const original = PairingLink(
      host: '192.168.0.153',
      port: 9465,
      code: 'ZZD77KQ4',
    );
    final parsed = parsePairingLink(buildPairingLink(original));

    expect(parsed, isNotNull);
    expect(parsed!.host, original.host);
    expect(parsed.port, original.port);
    expect(parsed.code, original.code);
  });

  test('il computer scrive brainiacplus://, il telefono legge anche '
      'brainiacmic:// dei computer non aggiornati', () {
    final link = buildPairingLink(
      const PairingLink(host: 'h', port: 9465, invite: 'ABCD2345'),
    );
    expect(link, startsWith('brainiacplus://pair?'));

    final legacy = parsePairingLink(
      'brainiacmic://pair?v=2&host=h&port=9465&invite=ABCD2345',
    );
    expect(legacy?.invite, 'ABCD2345');
    expect(
      parsePairingLink('brainiac://pair?v=2&host=h&port=9465&invite=ABCD2345'),
      isNull,
    );
  });

  test('il codice viene normalizzato in scrittura', () {
    final link = buildPairingLink(
      const PairingLink(host: 'h', port: 1, code: 'zzd7-7kq4'),
    );
    expect(link, contains('code=ZZD77KQ4'));
  });

  test('un QR solo porta tutti gli indirizzi del computer', () {
    // Il difetto visto dal vivo: il QR portava il solo indirizzo tailnet e
    // il tablet, che nella tailnet non è, restava a piedi in casa propria.
    const original = PairingLink(
      host: '100.75.199.14',
      port: 9465,
      code: 'KDKESUH6',
      alternates: ['192.168.0.103:9465'],
    );
    final parsed = parsePairingLink(buildPairingLink(original))!;

    expect(parsed.alternates, ['192.168.0.103:9465']);
    expect(parsed.candidates, hasLength(2));
    expect(parsed.candidates.first.host, '100.75.199.14');
    expect(parsed.candidates.last.host, '192.168.0.103');
    expect(parsed.candidates.last.port, 9465);
  });

  test('gli alternates malformati o doppi non diventano tentativi', () {
    const link = PairingLink(
      host: '10.0.0.1',
      port: 9465,
      code: 'ABCD2345',
      alternates: ['10.0.0.1:9465', 'senza-porta', '10.0.0.2:zero', ''],
    );
    expect(link.candidates, hasLength(1));
    expect(link.candidates.single.host, '10.0.0.1');
  });

  test('rifiuta ciò che non è un link di pairing completo', () {
    expect(
      parsePairingLink('https://example.com/pair?host=h&port=1&code=A'),
      isNull,
      reason: 'scheme sbagliato',
    );
    expect(
      parsePairingLink('brainiacmic://pair?port=9465&code=ABCD'),
      isNull,
      reason: 'host mancante',
    );
    expect(
      parsePairingLink('brainiacmic://pair?host=h&port=9465'),
      isNull,
      reason: 'codice mancante',
    );
    expect(
      parsePairingLink('brainiacmic://pair?host=h&port=zero&code=A'),
      isNull,
      reason: 'porta non numerica',
    );
    expect(
      parsePairingLink('brainiacmic://pair?host=h&port=70000&code=A'),
      isNull,
      reason: 'porta fuori range',
    );
    expect(parsePairingLink('non un uri :('), isNull);
  });

  // Un URL legge «casa@altro» come l'utente «casa» sul computer «altro»:
  // il campo del telefono mostrava l'indirizzo di casa e il collegamento
  // andava all'altro. Con spazi prima della «@», la parte che conta usciva
  // perfino dal campo, su una riga sola.
  test('un host che non è un indirizzo nudo non fa un link di pairing', () {
    for (final host in [
      '192.168.0.103@10.6.6.6',
      '192.168.0.103${' ' * 40}@10.6.6.6',
      '10.6.6.6/192.168.0.103',
      '10.6.6.6#192.168.0.103',
      '10.6.6.6?192.168.0.103',
      '192.168.0.103:9465',
    ]) {
      expect(
        parsePairingLink(
          buildPairingLink(
            PairingLink(host: host, port: 9465, invite: 'ABCD2345'),
          ),
        ),
        isNull,
        reason: host,
      );
    }
  });

  // Il risolutore legge «192.168.1.010» alla maniera di inet_aton: «010» è
  // ottale, cioè 8. Il campo mostrava l'indirizzo del proprio computer
  // (192.168.1.10) e l'invito vero, scritto a mano, andava al 192.168.1.8,
  // che diventava il computer della chiave e del microfono.
  test('un host che il risolutore legge come un altro IPv4 non fa un link '
      'di pairing', () {
    for (final host in [
      '192.168.1.010',
      '127.0.0.010',
      '192.168.001.10',
      '0x7f.1',
      '127.1',
      '2130706433',
      '0xc0a8010a',
      '0XC0.0XA8.0X1.0XA',
      '192.168.1.256',
      '1.2.3.4.5',
    ]) {
      expect(
        parsePairingLink(
          buildPairingLink(
            PairingLink(host: host, port: 9465, invite: 'ABCD2345'),
          ),
        ),
        isNull,
        reason: host,
      );
    }
    final parsed = parsePairingLink(
      buildPairingLink(
        const PairingLink(
          host: '192.168.0.103',
          port: 9465,
          invite: 'ABCD2345',
          alternates: ['192.168.0.010:9465', '100.75.199.14:9465'],
        ),
      ),
    )!;
    expect(parsed.candidates.map((c) => c.host), [
      '192.168.0.103',
      '100.75.199.14',
    ]);
  });

  test('gli indirizzi veri restano: IPv4, nomi, IPv6', () {
    for (final host in [
      '192.168.0.153',
      '100.75.199.14',
      'workstation.tail1234.ts.net',
      'h',
      'fd7a:115c:a1e0::1',
      '0.0.0.0',
      '10.0.0.1',
      '255.255.255.255',
      'host-10',
      '0x7f.local',
    ]) {
      expect(
        parsePairingLink(
          buildPairingLink(
            PairingLink(host: host, port: 9465, invite: 'ABCD2345'),
          ),
        )?.host,
        host,
      );
    }
  });

  test('un alternate che non è un indirizzo nudo non diventa un '
      'tentativo', () {
    const link = PairingLink(
      host: '192.168.0.103',
      port: 9465,
      invite: 'ABCD2345',
      alternates: ['192.168.0.103@10.6.6.6:9465', '100.75.199.14:9465'],
    );
    final parsed = parsePairingLink(buildPairingLink(link))!;
    expect(parsed.candidates.map((c) => c.host), [
      '192.168.0.103',
      '100.75.199.14',
    ]);
  });

  test('v2: l\'invito sostituisce il codice, un invito vuoto non vale', () {
    const link = PairingLink(host: 'h', port: 9465, invite: 'abcd-2345');
    final parsed = parsePairingLink(buildPairingLink(link))!;
    expect(parsed.isV2, isTrue);
    expect(parsed.invite, 'ABCD2345');
    expect(parsed.code, isEmpty);
    expect(
      parsePairingLink('brainiacmic://pair?v=2&host=h&port=9465&invite='),
      isNull,
    );
  });

  group('punto d\'incontro nel QR', () {
    final relay = RelayEndpoint.tryParse(
      'https://brainiac-relay.example.workers.dev',
      'AAAAAAAAAAAAAAAAAAAAAA',
    )!;

    test('base e stanza tornano identiche', () {
      final parsed = parsePairingLink(
        buildPairingLink(
          PairingLink(
            host: '192.168.0.10',
            port: 9465,
            invite: 'ABCD2345',
            fingerprint: 'A' * 43,
            relay: relay,
          ),
        ),
      )!;
      expect(parsed.relay, relay);
    });

    test('il segnaposto entra per ultimo, e solo con l\'impronta', () {
      final withFp = PairingLink(
        host: '192.168.0.10',
        port: 9465,
        invite: 'ABCD2345',
        fingerprint: 'A' * 43,
        relay: relay,
      );
      expect(withFp.candidates.last, (
        host: relayMarkerHost,
        port: relayMarkerPort,
      ));
      // La strada diretta subito prima: la prova una sessione già su.
      final all = withFp.candidates;
      expect(all[all.length - 2], (
        host: directMarkerHost,
        port: directMarkerPort,
      ));
      // Senza TLS il relay vedrebbe tutto in chiaro: niente segnaposto.
      final noFp = PairingLink(
        host: '192.168.0.10',
        port: 9465,
        invite: 'ABCD2345',
        relay: relay,
      );
      expect(noFp.candidates, hasLength(1));
    });

    test('un relay in http fuori dal loopback non entra', () {
      final parsed = parsePairingLink(
        '$pairingLinkScheme://pair?v=2&host=h&port=9465&invite=ABCD2345'
        '&relay=${Uri.encodeQueryComponent('http://evil.example')}'
        '&room=AAAAAAAAAAAAAAAAAAAAAA',
      );
      expect(parsed, isNotNull);
      expect(parsed!.relay, isNull);
    });
  });
}
