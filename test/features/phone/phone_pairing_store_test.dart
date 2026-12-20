import 'dart:convert';
import 'dart:math';

import 'package:brainiac_plus/core/services/device_link/link_identity.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/core/services/device_link/relay/relay_protocol.dart';
import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Ciò che il telefono ricorda decide a chi manda il token e quale
/// certificato accetta: un campo perso in salvataggio vuol dire un token
/// che va ovunque o un'impronta che non protegge più.
void main() {
  final token = generateDeviceToken(random: Random(11));
  final fingerprint = certFingerprint([9, 9, 9]);

  final full = SavedPairing(
    host: '192.168.1.20',
    port: 9470,
    name: 'PC di Genna',
    deviceId: 'a1b2c3d4',
    token: token,
    tokenHosts: const ['192.168.1.20:9470', '100.64.0.7:9470'],
    fingerprint: fingerprint,
    candidates: const [
      (host: '100.64.0.7', port: 9470),
      (host: 'pc.local', port: 9465),
    ],
  );

  void expectSame(SavedPairing? got, SavedPairing want) {
    expect(got, isNotNull);
    expect(got!.host, want.host);
    expect(got.port, want.port);
    expect(got.code, want.code);
    expect(got.name, want.name);
    expect(got.deviceId, want.deviceId);
    expect(got.token, want.token);
    expect(got.tokenHosts, want.tokenHosts);
    expect(got.fingerprint, want.fingerprint);
    expect(got.candidates, want.candidates);
  }

  /// Passa per una stringa JSON, come fa lo store.
  SavedPairing? roundtrip(SavedPairing p) => SavedPairing.fromJson(
    jsonDecode(jsonEncode(p.toJson())) as Map<String, dynamic>,
  );

  group('SavedPairing toJson/fromJson', () {
    test('roundtrip completo: token, tokenHosts e impronta restano', () {
      final back = roundtrip(full);
      expectSame(back, full);
      expect(back!.hasToken, isTrue);
    });

    test('il punto d\'incontro resta, e uno storto si perde', () {
      final relay = RelayEndpoint.tryParse(
        'https://brainiac-relay.example.workers.dev',
        'AAAAAAAAAAAAAAAAAAAAAA',
      )!;
      final withRelay = SavedPairing(
        host: full.host,
        port: full.port,
        name: full.name,
        token: full.token,
        tokenHosts: full.tokenHosts,
        fingerprint: full.fingerprint,
        relay: relay,
      );
      expect(roundtrip(withRelay)!.relay, relay);
      expect(roundtrip(full)!.relay, isNull);

      final bent = withRelay.toJson()
        ..['relay'] = {'base': 'http://evil.example', 'room': 'x'};
      expect(SavedPairing.fromJson(bent)!.relay, isNull);
    });

    test('pairing v1 col codice: niente token, niente tokenHosts', () {
      const v1 = SavedPairing(
        host: '10.0.0.5',
        port: 9465,
        code: 'ABCD2345',
        name: 'vecchio desktop',
      );
      final json = v1.toJson();
      expect(json.containsKey('token'), isFalse);
      expect(json.containsKey('deviceId'), isFalse);
      expect(json.containsKey('tokenHosts'), isFalse);
      expect(json.containsKey('fingerprint'), isFalse);
      final back = roundtrip(v1);
      expectSame(back, v1);
      expect(back!.hasToken, isFalse);
    });

    test('tokenHosts senza token non si salvano: vanno solo col token', () {
      const p = SavedPairing(
        host: 'h',
        port: 1,
        name: 'n',
        tokenHosts: ['h:1'],
      );
      expect(p.toJson().containsKey('tokenHosts'), isFalse);
      expect(roundtrip(p)!.tokenHosts, isEmpty);
    });

    test('deviceId senza token: si scrive, ma rileggendo cade', () {
      const p = SavedPairing(host: 'h', port: 1, name: 'n', deviceId: 'id');
      expect(p.toJson()['deviceId'], 'id');
      final back = roundtrip(p)!;
      expect(back.deviceId, isNull);
      expect(back.hasToken, isFalse);
    });

    test('null, host mancante o vuoto: nessun pairing', () {
      expect(SavedPairing.fromJson(null), isNull);
      expect(SavedPairing.fromJson({}), isNull);
      expect(SavedPairing.fromJson({'host': ''}), isNull);
      expect(SavedPairing.fromJson({'host': null, 'token': token}), isNull);
    });

    test('solo l\'host basta: il resto prende i valori di default', () {
      final p = SavedPairing.fromJson({'host': 'pc'})!;
      expect(p.port, 9465);
      expect(p.code, '');
      expect(p.name, '');
      expect(p.deviceId, isNull);
      expect(p.token, isNull);
      expect(p.tokenHosts, isEmpty);
      expect(p.fingerprint, isNull);
      expect(p.candidates, isEmpty);
    });

    test(
      'token o deviceId vuoti o mancanti: cadono entrambi, coi tokenHosts',
      () {
        for (final json in <Map<String, dynamic>>[
          {'deviceId': 'id', 'token': ''},
          {'deviceId': '', 'token': token},
          {'deviceId': 'id'},
          {'token': token},
          {'deviceId': null, 'token': token},
        ]) {
          final p = SavedPairing.fromJson({
            'host': 'pc',
            ...json,
            'tokenHosts': ['pc:9465'],
          })!;
          expect(p.deviceId, isNull, reason: '$json');
          expect(p.token, isNull, reason: '$json');
          expect(p.tokenHosts, isEmpty, reason: '$json');
          expect(p.hasToken, isFalse, reason: '$json');
        }
      },
    );

    test('tipi sbagliati: comportamento attuale, nessuna eccezione', () {
      final p = SavedPairing.fromJson({
        'host': 42, // diventa '42'
        'port': '9470', // non int: torna 9465
        'code': 7,
        'name': true,
        'deviceId': 123,
        'token': 456,
        'tokenHosts': 'pc:9470', // non lista: ignorato
        'fingerprint': 0,
        'candidates': {'host': 'x'}, // non lista: ignorato
      })!;
      expect(p.host, '42');
      expect(p.port, 9465);
      expect(p.code, '7');
      expect(p.name, 'true');
      expect(p.deviceId, '123');
      expect(p.token, '456');
      expect(p.tokenHosts, isEmpty);
      // L'impronta non viene validata qui: qualsiasi valore diventa stringa.
      expect(p.fingerprint, '0');
      expect(p.candidates, isEmpty);
    });

    test('porta double non è int: torna 9465', () {
      expect(SavedPairing.fromJson({'host': 'pc', 'port': 9470.0})!.port, 9465);
    });

    test('tokenHosts: ogni elemento diventa stringa, anche null', () {
      final p = SavedPairing.fromJson({
        'host': 'pc',
        'deviceId': 'id',
        'token': token,
        'tokenHosts': ['pc:9465', 7, null],
      })!;
      expect(p.tokenHosts, ['pc:9465', '7', 'null']);
    });

    test('candidates: si tengono solo mappe con host non vuoto', () {
      final p = SavedPairing.fromJson({
        'host': 'pc',
        'candidates': [
          {'host': 'a', 'port': 1},
          {'host': 'b'},
          {'host': 'c', 'port': '2'},
          {'host': ''},
          {'port': 3},
          'd:4',
          null,
        ],
      })!;
      expect(p.candidates, [
        (host: 'a', port: 1),
        (host: 'b', port: 9465),
        (host: 'c', port: 9465),
      ]);
    });

    test('impronta vuota resta vuota (non null): il pinning poi rifiuta', () {
      final p = SavedPairing.fromJson({'host': 'pc', 'fingerprint': ''})!;
      expect(p.fingerprint, '');
      expect(deviceTokensMatch(fingerprint, p.fingerprint!), isFalse);
    });

    test('token valido ma senza impronta: resta così, il telefono poi '
        'chiede di ricollegare', () {
      final noPin = SavedPairing(
        host: '192.168.1.20',
        port: 9470,
        name: 'collegato prima della cifratura',
        deviceId: 'a1b2c3d4',
        token: token,
        tokenHosts: const ['192.168.1.20:9470'],
      );
      expect(noPin.toJson().containsKey('fingerprint'), isFalse);
      final back = roundtrip(noPin)!;
      expectSame(back, noPin);
      expect(back.hasToken, isTrue);
      expect(back.fingerprint, isNull);
    });

    test('l\'impronta si conserva anche senza token', () {
      final p = SavedPairing.fromJson({
        'host': 'pc',
        'fingerprint': fingerprint,
      });
      expect(p!.fingerprint, fingerprint);
    });
  });

  group('PhonePairingStore', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('niente salvato: null', () async {
      expect(await PhonePairingStore().load(), isNull);
    });

    test('salva e rilegge, anche da un\'istanza nuova', () async {
      await PhonePairingStore().save(full);
      expectSame(await PhonePairingStore().load(), full);
    });

    test('la chiave resta phone_pairing: i telefoni già appaiati la '
        'ritrovano', () async {
      await PhonePairingStore().save(full);
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('phone_pairing');
      expect(raw, isNotNull);
      expect(jsonDecode(raw!)['token'], token);
      expect(jsonDecode(raw)['fingerprint'], fingerprint);
    });

    test(
      'un salvataggio nuovo sostituisce il vecchio, token compreso',
      () async {
        final store = PhonePairingStore();
        await store.save(full);
        const plain = SavedPairing(host: 'altro', port: 9465, name: 'x');
        await store.save(plain);
        final back = await store.load();
        expectSame(back, plain);
        expect(back!.hasToken, isFalse);
        expect(back.fingerprint, isNull);
      },
    );

    test('tolta la chiave, non resta nulla', () async {
      await PhonePairingStore().save(full);
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('phone_pairing');
      expect(await PhonePairingStore().load(), isNull);
    });

    for (final (label, raw) in [
      ('non JSON', 'non è json'),
      ('JSON troncato', '{"host": "pc"'),
      ('lista', '["pc", 9465]'),
      ('null', 'null'),
      ('stringa', '"pc"'),
      ('host vuoto', '{"host": ""}'),
    ]) {
      test('dato corrotto ($label): null, nessuna eccezione', () async {
        SharedPreferences.setMockInitialValues({'phone_pairing': raw});
        expect(await PhonePairingStore().load(), isNull);
      });
    }
  });

  group('withRelay: le strade che il computer dice in una sessione', () {
    final relay = RelayEndpoint.tryParse(
      'https://relay.example.workers.dev',
      'AbCdEfGhIjKlMnOpQrStUv',
    )!;

    test('aggiunge strada diretta e punto d\'incontro, anche per il token', () {
      final next = full.withRelay(relay);
      expect(next.relay, relay);
      expect(next.candidates.length, full.candidates.length + 2);
      expect(next.candidates.take(2), full.candidates);
      expect(next.tokenHosts, [
        ...full.tokenHosts,
        'direct.brainiac.invalid:1',
        'relay.brainiac.invalid:1',
      ]);
      // La chiave e l'impronta non cambiano.
      expect(next.token, full.token);
      expect(next.fingerprint, full.fingerprint);
    });

    test('ripetuto non raddoppia, e null toglie i segnaposto', () {
      final twice = full.withRelay(relay).withRelay(relay);
      expect(twice.candidates.length, full.candidates.length + 2);
      expect(twice.tokenHosts.length, full.tokenHosts.length + 2);
      final off = twice.withRelay(null);
      expect(off.relay, isNull);
      expect(off.candidates, full.candidates);
      expect(off.tokenHosts, full.tokenHosts);
    });

    test('senza impronta o senza chiave non cambia niente', () {
      const bare = SavedPairing(host: 'pc', port: 9465, name: 'PC');
      expect(identical(bare.withRelay(relay), bare), isTrue);
      final noPin = SavedPairing(
        host: 'pc',
        port: 9465,
        name: 'PC',
        deviceId: 'a1',
        token: token,
        tokenHosts: const ['pc:9465'],
      );
      expect(identical(noPin.withRelay(relay), noPin), isTrue);
    });

    test('sopravvive al salvataggio', () {
      final next = full.withRelay(relay);
      final back = SavedPairing.fromJson(
        jsonDecode(jsonEncode(next.toJson())) as Map<String, dynamic>,
      );
      expect(back!.relay, relay);
      expect(back.tokenHosts, next.tokenHosts);
      expect(back.candidates, next.candidates);
    });
  });
}
