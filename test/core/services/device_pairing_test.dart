import 'dart:math';

import 'package:brainiac_plus/core/services/device_pairing.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  _settingsTests();
  group('generazione del codice', () {
    test('lungo quanto dichiarato e fatto solo di caratteri ammessi', () {
      for (var i = 0; i < 200; i++) {
        final code = generatePairingCode();
        expect(code.length, pairingCodeLength);
        for (final ch in code.split('')) {
          expect(pairingAlphabet, contains(ch), reason: code);
        }
      }
    });

    test('l\'alfabeto non contiene coppie che si confondono a occhio', () {
      // Un codice vale la sua entropia solo se sopravvive alla copiatura a
      // mano: due caratteri simili trasformano un controllo di sicurezza in
      // una fonte di tentativi falliti, e i tentativi falliti insegnano a
      // disattivare il controllo.
      for (final ambiguous in ['0', 'O', '1', 'I', 'L']) {
        expect(pairingAlphabet, isNot(contains(ambiguous)), reason: ambiguous);
      }
    });

    test('due codici di seguito non sono uguali', () {
      final codes = {for (var i = 0; i < 500; i++) generatePairingCode()};
      // Con 40 bit, 500 estrazioni distinte sono praticamente certe: se
      // questo test fallisce, la sorgente casuale non lo è.
      expect(codes.length, 500);
    });

    test('usa la sorgente iniettata quando gliela si dà', () {
      final a = generatePairingCode(random: Random(42));
      final b = generatePairingCode(random: Random(42));
      expect(a, b);
    });
  });

  group('normalizzazione', () {
    test(
      'maiuscole, spazi e trattini sono rumore intorno allo stesso codice',
      () {
        expect(normalizePairingCode('abcd-2345'), 'ABCD2345');
        expect(normalizePairingCode(' A B C D 2 3 4 5 '), 'ABCD2345');
        expect(normalizePairingCode('ABCD—2345'), 'ABCD2345');
      },
    );

    test('una stringa senza caratteri utili resta vuota', () {
      expect(normalizePairingCode('---'), isEmpty);
      expect(normalizePairingCode(''), isEmpty);
    });
  });

  group('confronto', () {
    test('lo stesso codice combacia comunque sia scritto', () {
      expect(pairingCodesMatch('ABCD2345', 'abcd-2345'), isTrue);
      expect(pairingCodesMatch('ABCD2345', ' ABCD 2345 '), isTrue);
    });

    test('un codice diverso non combacia', () {
      expect(pairingCodesMatch('ABCD2345', 'ABCD2346'), isFalse);
      expect(pairingCodesMatch('ABCD2345', 'ZZZZ9999'), isFalse);
    });

    test('un prefisso giusto non basta', () {
      // È il caso che il confronto a tempo costante protegge: chi indovina
      // una lettera alla volta deve non poter misurare il progresso.
      expect(pairingCodesMatch('ABCD2345', 'ABCD'), isFalse);
      expect(pairingCodesMatch('ABCD', 'ABCD2345'), isFalse);
    });

    test('il vuoto non appaia niente', () {
      // Senza questo, un dispositivo che non manda nessun codice
      // combacerebbe con un desktop che non ne ha ancora generato uno.
      expect(pairingCodesMatch('', ''), isFalse);
      expect(pairingCodesMatch('ABCD2345', ''), isFalse);
      expect(pairingCodesMatch('', 'ABCD2345'), isFalse);
      expect(pairingCodesMatch('---', 'ABCD2345'), isFalse);
    });

    test('guarda tutti i caratteri, non si ferma al primo diverso', () {
      // Non misuriamo i tempi in un unit test — sarebbe instabile. Quello
      // che si può provare è la proprietà osservabile: due confronti che
      // differiscono al primo carattere e all'ultimo danno lo stesso esito
      // negativo, senza scorciatoie di lunghezza.
      expect(pairingCodesMatch('ABCD2345', 'ZBCD2345'), isFalse);
      expect(pairingCodesMatch('ABCD2345', 'ABCD2349'), isFalse);
    });
  });

  group('formato leggibile', () {
    test('a gruppi si rilegge meglio di otto caratteri di fila', () {
      expect(formatPairingCode('ABCD2345'), 'ABCD-2345');
    });

    test('un resto più corto del gruppo non viene troncato', () {
      expect(formatPairingCode('ABCDE'), 'ABCD-E');
    });

    test('quello che si mostra è quello che si confronta', () {
      final code = generatePairingCode();
      expect(pairingCodesMatch(formatPairingCode(code), code), isTrue);
    });
  });

  group('dispositivo appaiato', () {
    test('andata e ritorno', () {
      final device = PairedDevice(
        name: 'telefono di Genna',
        code: 'ABCD2345',
        pairedAt: DateTime(2026, 8, 28, 21),
      );
      final back = PairedDevice.fromJson(device.toJson())!;

      expect(back.name, device.name);
      expect(back.code, device.code);
      expect(back.pairedAt, device.pairedAt);
    });

    test('un record senza codice non appaia niente', () {
      // Altrimenti in interfaccia comparirebbe il nome di un dispositivo
      // accanto a nessun permesso reale.
      expect(PairedDevice.fromJson(const {'name': 'telefono'}), isNull);
      expect(PairedDevice.fromJson(const {'code': 'ABCD2345'}), isNull);
      expect(PairedDevice.fromJson(null), isNull);
    });

    test('una data illeggibile non fa saltare il record', () {
      final d = PairedDevice.fromJson(const {
        'name': 'telefono',
        'code': 'ABCD2345',
        'pairedAt': 'quando capita',
      });
      expect(d, isNotNull);
      expect(d!.code, 'ABCD2345');
    });
  });

  _reachTests();
}

void _settingsTests() {
  group('dispositivi collegati nelle impostazioni', () {
    final device = LinkedDevice(
      id: '7f3a9c1e',
      name: 'telefono di Genna',
      platform: DevicePlatform.android,
      token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
      pairedAt: DateTime(2026, 8, 28),
    );

    test('per difetto non c\'è nessun dispositivo: il ricevitore resta '
        'chiuso', () {
      // Un microfono raggiungibile dalla rete è un microfono che chiunque
      // sulla rete può aprire: non esiste finché qualcuno non ha inquadrato
      // un QR.
      expect(const ExtendedAppSettings().linkedDevices, isEmpty);
    });

    test('sopravvive al salvataggio', () {
      final s = ExtendedAppSettings(linkedDevices: [device]);
      final back = ExtendedAppSettings.fromJson(s.toJson());

      expect(back.linkedDevices.single.token, device.token);
      expect(back.linkedDevices.single.name, 'telefono di Genna');
    });

    test('si può scollegare davvero', () {
      final linked = ExtendedAppSettings(linkedDevices: [device]);
      expect(linked.copyWith(linkedDevices: const []).linkedDevices, isEmpty);
    });

    test('un copyWith che non parla di dispositivi non li tocca', () {
      final linked = ExtendedAppSettings(linkedDevices: [device]);
      expect(
        linked.copyWith(powerSaveEnabled: true).linkedDevices.single.id,
        '7f3a9c1e',
      );
    });

    test('un record salvato malformato non autorizza niente', () {
      final s = ExtendedAppSettings.fromJson(const {
        'pairedDevice': {'name': 'telefono'},
        'linkedDevices': null,
      });
      expect(s.linkedDevices, isEmpty);
      final t = ExtendedAppSettings.fromJson(const {
        'linkedDevices': [
          {'id': 'x', 'name': 'senza token'},
        ],
      });
      expect(t.linkedDevices, isEmpty);
    });
  });
}

void _reachTests() {
  group('isTailnetAddress — dove arriva davvero', () {
    test('il range CGNAT di Tailscale è tailnet', () {
      // Questa macchina, oggi: 100.75.199.14 su tailscale0.
      expect(isTailnetAddress('100.75.199.14'), isTrue);
      // Il nome MagicDNS del computer vale come il suo 100.x.
      expect(isTailnetAddress('nebula.tail1234.ts.net'), isTrue);
      expect(isTailnetAddress('NEBULA.TAIL1234.TS.NET'), isTrue);
      expect(isTailnetAddress('example.net'), isFalse);
      expect(isTailnetAddress('100.64.0.1'), isTrue);
      expect(isTailnetAddress('100.127.255.254'), isTrue);
    });

    test('la rete di casa e gli IP pubblici non lo sono', () {
      expect(isTailnetAddress('192.168.0.103'), isFalse);
      expect(isTailnetAddress('10.0.2.2'), isFalse);
      // 100.x fuori dal /10 è spazio pubblico: chiamarlo tailnet sarebbe
      // promettere un tunnel che non c'è.
      expect(isTailnetAddress('100.63.0.1'), isFalse);
      expect(isTailnetAddress('100.128.0.1'), isFalse);
      expect(isTailnetAddress('non-un-ip'), isFalse);
    });
  });

  group('reachableAddresses — la tailnet per prima', () {
    test('classifica e ordina: prima ciò che funziona da lontano', () async {
      final found = await reachableAddresses(
        list: () async => [
          _FakeInterface('wlp11s0', ['192.168.0.103']),
          _FakeInterface('docker0', ['172.17.0.1']),
          _FakeInterface('tailscale0', ['100.75.199.14']),
        ],
      );

      expect(found, hasLength(2), reason: 'i bridge docker restano fuori');
      expect(found.first.kind, ReachKind.tailnet);
      expect(found.first.address, '100.75.199.14');
      expect(found.last.kind, ReachKind.lan);
      expect(found.first.label, contains('ovunque'));
      expect(found.last.label, contains('casa'));
    });

    test('senza tailnet resta la sola rete di casa', () async {
      final found = await reachableAddresses(
        list: () async => [
          _FakeInterface('wlp11s0', ['192.168.0.103']),
        ],
      );
      expect(found, hasLength(1));
      expect(found.single.kind, ReachKind.lan);
    });

    // Venivano dai test di lanAddress, tolto perché nessuno lo chiamava
    // più: il QR legge questi indirizzi, e sono loro a dover tenere fuori
    // i bridge e a non far saltare la schermata.
    test('ogni bridge virtuale resta fuori, non solo docker', () async {
      final found = await reachableAddresses(
        list: () async => [
          _FakeInterface('br-abc123', ['172.18.0.1']),
          _FakeInterface('veth9f2', ['172.17.0.5']),
          _FakeInterface('virbr0', ['192.168.122.1']),
          _FakeInterface('wlan0', ['192.168.1.42']),
        ],
      );
      expect(found.map((a) => a.address), ['192.168.1.42']);
    });

    test('un errore di sistema: nessun indirizzo, non un\'eccezione', () async {
      final found = await reachableAddresses(
        list: () async => throw const SocketException('x'),
      );
      expect(found, isEmpty);
    });
  });
}

class _FakeInterface implements NetworkInterface {
  @override
  final String name;
  final List<String> ips;

  _FakeInterface(this.name, this.ips);

  @override
  List<InterfaceAddress> get addresses => [
    for (final ip in ips) _FakeAddress(InternetAddress(ip)),
  ];

  @override
  int get index => 0;
}

/// Da Dart 3.14 `NetworkInterface.addresses` dà [InterfaceAddress]: il fake
/// delega a un [InternetAddress] vero i membri che il codice legge.
class _FakeAddress implements InterfaceAddress {
  _FakeAddress(this._address);

  final InternetAddress _address;

  @override
  String get address => _address.address;

  @override
  String get host => _address.host;

  @override
  bool get isLoopback => _address.isLoopback;

  @override
  bool get isLinkLocal => _address.isLinkLocal;

  @override
  bool get isMulticast => _address.isMulticast;

  @override
  InternetAddressType get type => _address.type;

  @override
  Uint8List get rawAddress => _address.rawAddress;

  @override
  int get prefixLength => 24;

  @override
  InternetAddress? get broadcast => null;

  @override
  Future<InternetAddress> reverse() => _address.reverse();
}
