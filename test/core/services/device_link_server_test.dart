import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/services/audio_handshake.dart';
import 'package:brainiac_plus/core/services/device_link/device_link_server.dart';
import 'package:brainiac_plus/core/services/device_link/link_identity.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:flutter_test/flutter_test.dart';

import 'device_link/tls_support.dart';

final _phone = LinkedDevice(
  id: '7f3a9c1e',
  name: 'telefono di Genna',
  platform: DevicePlatform.android,
  token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
  pairedAt: DateTime(2026, 10, 25),
);

final _tablet = LinkedDevice(
  id: 'aa11bb22',
  name: 'tablet',
  platform: DevicePlatform.android,
  token: 'tablet-token-0123456789-abcdefghijklmnopqrstu',
  pairedAt: DateTime(2026, 10, 25),
);

/// Il telefono del sistema di prima, migrato dal vecchio `pairedDevice`: il
/// token è il suo codice v1.
final _legacy = LinkedDevice(
  id: 'legacy',
  name: 'telefono',
  platform: DevicePlatform.android,
  token: 'WXYZ6789',
  pairedAt: DateTime(2026, 8, 28),
  legacy: true,
);

String streamHello({
  String id = '7f3a9c1e',
  String? token,
  int rate = requiredSampleRate,
  String device = 'telefono di Genna',
}) => jsonEncode({
  'v': 2,
  'type': 'stream',
  'deviceId': id,
  'token': token ?? _phone.token,
  'device': device,
  'rate': rate,
  'channels': requiredChannels,
  'format': requiredFormat,
});

String pairHello(String invite, {String? deviceId}) => jsonEncode({
  'v': 2,
  'type': 'pair',
  'invite': invite,
  'device': 'iPhone di Genna',
  'platform': 'ios',
  'deviceId': ?deviceId,
});

/// Un telefono finto: connette, manda l'handshake, raccoglie le risposte.
class _Phone {
  final WebSocket ws;
  final replies = <Map<String, dynamic>>[];
  int? closeCode;
  final done = Completer<void>();

  _Phone(this.ws) {
    ws.listen(
      (m) {
        if (m is String) replies.add(jsonDecode(m) as Map<String, dynamic>);
      },
      onDone: () {
        closeCode = ws.closeCode;
        if (!done.isCompleted) done.complete();
      },
    );
  }

  static Future<_Phone> connect(int port, String hello) async {
    final phone = _Phone(await WebSocket.connect('ws://127.0.0.1:$port'));
    phone.ws.add(hello);
    await _settle();
    return phone;
  }

  Future<void> close() => ws.close();
}

Future<void> _settle([int ms = 60]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

/// Abbastanza livelli perché `toString()` finisca lo stack anche nella VM
/// dei test (lì fra 20 000 e 25 000), e ancora dentro i 64 KiB che un socket
/// può mandare prima della credenziale: 60 000 byte di parentesi.
const _overflowDepth = 30000;

/// Una lista JSON annidata [depth] volte.
String _nested(int depth) => '${'[' * depth}${']' * depth}';

/// Un socket aperto a mano da [from], come lo apre chiunque sulla rete:
/// l'upgrade, poi un primo messaggio, e alla chiusura non risponde.
class _Hostile {
  _Hostile._(this.socket, this._local) {
    _reading = socket.listen(
      (chunk) {
        _received.add(chunk);
        if (!_head.isCompleted && text.contains('\r\n\r\n')) {
          _head.complete();
        }
      },
      onError: (Object _) => _finish(),
      onDone: _finish,
    );
    // Una scrittura che fallisce chiude il lato di scrittura con l'errore:
    // è il modo in cui un client che non legge vede il reset del server.
    unawaited(socket.done.then<void>((_) {}, onError: (Object _) {}));
  }

  /// Già passato a WebSocket: il 101 è arrivato. Con [tls] su `wss://` come
  /// un telefono vero, fidandosi solo di quel certificato.
  static Future<_Hostile> open(
    int port, {
    required String from,
    LinkIdentity? tls,
  }) async {
    final source = InternetAddress(from);
    final tcp = await Socket.connect(
      InternetAddress.loopbackIPv4,
      port,
      sourceAddress: source,
    );
    // Il suo capo della connessione, per ritrovarla in /proc/net/tcp. Non
    // `tcp.address`: in un client è l'indirizzo a cui si è collegato.
    final local = (address: source, port: tcp.port);
    final hostile = _Hostile._(
      tls == null
          ? tcp
          : await SecureSocket.secure(
              tcp,
              onBadCertificate: (cert) =>
                  certFingerprint(cert.der) == tls.fingerprint,
            ),
      local,
    );
    hostile.socket.write(
      'GET / HTTP/1.1\r\n'
      'Host: 127.0.0.1:$port\r\n'
      'Upgrade: websocket\r\n'
      'Connection: Upgrade\r\n'
      'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n'
      'Sec-WebSocket-Version: 13\r\n\r\n',
    );
    await hostile._head.future.timeout(const Duration(seconds: 2));
    expect(hostile.text, startsWith('HTTP/1.1 101'));
    return hostile;
  }

  final Socket socket;
  final ({InternetAddress address, int port}) _local;
  late final StreamSubscription<Uint8List> _reading;
  final _received = BytesBuilder();
  final _head = Completer<void>();
  final _closed = Completer<void>();

  /// Tutto quello che il server ha mandato, testata compresa.
  String get text => latin1.decode(_received.toBytes());

  /// Da qui non legge più: quello che il server scrive resta nei buffer,
  /// finché non sono pieni.
  void stopReading() => _reading.pause();

  void resumeReading() => _reading.resume();

  /// [bytes] byte di ping da 125: il server risponde a ognuno con un pong
  /// grande uguale, e chi non legge non li toglie mai dai buffer.
  void flood(int bytes) {
    final ping = [0x89, 0x80 | 125, 0, 0, 0, 0, ...List.filled(125, 0x41)];
    final all = BytesBuilder(copy: false);
    for (var i = 0; i < bytes ~/ ping.length; i++) {
      all.add(ping);
    }
    socket.add(all.takeBytes());
  }

  /// Il frame di chiusura (1000), mascherato con la chiave zero.
  void sendClose() => socket.add(const [0x88, 0x82, 0, 0, 0, 0, 0x03, 0xE8]);

  /// Chiude il suo lato di scrittura: un FIN, e la lettura resta com'è.
  void finish() =>
      unawaited(socket.close().then<void>((_) {}, onError: (Object _) {}));

  /// Aspetta che fra quello che il server ha mandato compaia [expected].
  Future<void> received(String expected) async {
    final watch = Stopwatch()..start();
    while (!text.contains(expected)) {
      if (watch.elapsed > const Duration(seconds: 3)) {
        fail('$expected non è arrivato: $text');
      }
      await _settle(10);
    }
  }

  /// Vero se il server tiene ancora il suo socket di questa connessione.
  bool heldBy(int serverPort) =>
      _serverHolds(serverPort, _local.address, _local.port);

  /// Vero se il server distrugge il suo socket entro [max].
  Future<bool> releasedBy(
    int serverPort, {
    Duration max = const Duration(seconds: 4),
  }) async {
    final watch = Stopwatch()..start();
    while (heldBy(serverPort)) {
      if (watch.elapsed > max) return false;
      await _settle(20);
    }
    return true;
  }

  /// Quanto il server tiene ancora il suo socket, visto da qui: un ping ogni
  /// 50 ms finché una scrittura non fallisce, cioè finché dall'altra parte non
  /// c'è più nessuno e il sistema risponde con un reset. Funziona anche
  /// senza leggere.
  Future<Duration> heldFor({Duration max = const Duration(seconds: 4)}) async {
    final watch = Stopwatch()..start();
    final gone = socket.done.then<void>((_) {}, onError: (Object _) {});
    final pings = Timer.periodic(const Duration(milliseconds: 50), (_) {
      try {
        socket.add(const [0x89, 0x80, 0, 0, 0, 0]);
      } catch (_) {
        // Già chiuso: lo dice `done`.
      }
    });
    await gone.timeout(max, onTimeout: () {});
    pings.cancel();
    return watch.elapsed;
  }

  void destroy() => socket.destroy();

  /// Il primo messaggio, in un frame di testo mascherato con la chiave zero
  /// (il payload resta com'è).
  void send(String message) {
    final payload = utf8.encode(message);
    final length = payload.length;
    socket.add([
      0x81,
      if (length < 126)
        0x80 | length
      else ...[
        0xFE,
        length >> 8,
        length & 0xFF,
      ],
      0,
      0,
      0,
      0,
      ...payload,
    ]);
  }

  /// Vero se il server chiude la connessione entro [wait].
  Future<bool> closedWithin(Duration wait) =>
      _closed.future.then((_) => true).timeout(wait, onTimeout: () => false);

  void _finish() {
    if (!_head.isCompleted) _head.complete();
    if (!_closed.isCompleted) _closed.complete();
  }
}

/// Un indirizzo come lo scrive /proc/net/tcp: i suoi byte al contrario, in
/// esadecimale maiuscolo.
String _procAddress(InternetAddress a) => [
  for (final b in a.rawAddress.reversed) b.toRadixString(16).padLeft(2, '0'),
].join().toUpperCase();

/// Un capo di una connessione come lo scrive /proc/net/tcp.
String _procEnd(InternetAddress a, int port) =>
    '${_procAddress(a)}:${port.toRadixString(16).toUpperCase().padLeft(4, '0')}';

/// Se il processo ha ancora un descrittore per la connessione fra la porta
/// [serverPort] e il client [address]:[port], come la vede il server in
/// /proc/net/tcp: la riga c'è e ha un inode. Un socket che il processo ha
/// chiuso sparisce, o resta al solo kernel (inode 0) finché non finisce di
/// consegnare o non lo resetta.
bool _serverHolds(int serverPort, InternetAddress address, int port) {
  final local = _procEnd(InternetAddress.loopbackIPv4, serverPort);
  final remote = _procEnd(address, port);
  for (final line in File('/proc/net/tcp').readAsLinesSync().skip(1)) {
    final fields = line.trim().split(RegExp(r'\s+'));
    if (fields.length > 9 && fields[1] == local && fields[2] == remote) {
      return fields[9] != '0';
    }
  }
  return false;
}

/// Se il sistema ha già completato, verso la porta [serverPort], una
/// connessione da [from]: la riga del capo del server c'è, ESTABLISHED (01),
/// anche se il processo non l'ha ancora accettata (allora senza inode).
bool _connectedFrom(int serverPort, InternetAddress from) {
  final local = _procEnd(InternetAddress.loopbackIPv4, serverPort);
  final remote = '${_procAddress(from)}:';
  for (final line in File('/proc/net/tcp').readAsLinesSync().skip(1)) {
    final fields = line.trim().split(RegExp(r'\s+'));
    if (fields.length > 3 &&
        fields[1] == local &&
        fields[2].startsWith(remote) &&
        fields[3] == '01') {
      return true;
    }
  }
  return false;
}

/// Aspetta che il sistema abbia completato la connessione da [from] verso
/// [serverPort] lasciando girare solo microtask, perché è in uno di questi
/// che parte il connect; poi un decimo di secondo ancora senza cedere, perché
/// l'accept arrivi in coda agli eventi di questo isolate. Il server lo vede
/// al primo evento dopo ciò che fa adesso, che è fatto solo di microtask.
Future<void> _untilQueued(int serverPort, InternetAddress from) async {
  final watch = Stopwatch()..start();
  while (!_connectedFrom(serverPort, from) &&
      watch.elapsed < const Duration(seconds: 2)) {
    await Future<void>.microtask(() {});
  }
  final spin = Stopwatch()..start();
  while (spin.elapsed < const Duration(milliseconds: 100)) {}
}

/// Quanti byte di pong riempiono i buffer fra il server e un client che non
/// legge: quello di scrittura del server al massimo (tcp_wmem, che su
/// loopback si allarga fino a lì), più quello di lettura del client e un
/// margine. Oltre, i pong restano al server. Un client con un SO_RCVBUF
/// minuscolo, come la sonda, ci arriva dentro i 64 KiB prima della
/// credenziale; un socket di Dart non sceglie i suoi buffer prima del
/// connect, e manda più ping.
int _floodBytes() {
  final wmem = File(
    '/proc/sys/net/ipv4/tcp_wmem',
  ).readAsStringSync().trim().split(RegExp(r'\s+'));
  return int.parse(wmem.last) + (2 << 20);
}

void main() {
  late List<LinkedDevice> devices;
  PairingInvite? invite;
  late DeviceLinkServer server;
  late List<LinkedDevice> saved;
  late List<String> seen;

  DeviceLinkServer build({Duration keepAlive = const Duration(seconds: 5)}) =>
      DeviceLinkServer(
        bindAddresses: [InternetAddress.loopbackIPv4],
        devices: () => devices,
        invite: () => invite,
        onPaired: (d) async {
          saved.add(d);
          devices = [...devices.where((x) => x.id != d.id), d];
          invite = null;
        },
        onSeen: (id, _) => seen.add(id),
        desktopName: 'workstation',
        port: 0,
        keepAlive: keepAlive,
      );

  setUp(() {
    devices = [_phone];
    invite = null;
    saved = [];
    seen = [];
    server = build();
  });
  tearDown(() => server.dispose());

  group('consenso', () {
    test('senza dispositivi né invito la porta non si apre', () async {
      devices = [];
      expect(await server.open(), isFalse);
      expect(server.isOpen, isFalse);
    });

    test('un invito sullo schermo basta ad aprirla', () async {
      devices = [];
      invite = PairingInvite.generate();
      expect(await server.open(), isTrue);
    });

    test('coi soli collegamenti di prima e nessun invito la porta non si '
        'apre: un legacy non si collega più', () async {
      devices = [_legacy];
      expect(await server.open(), isFalse);
      expect(server.isOpen, isFalse);
      expect(server.boundPort, isNull);
      expect(server.boundAddresses, isEmpty);
    });

    test('coi soli legacy un invito la apre: è da lì che il telefono si '
        'ricollega', () async {
      devices = [_legacy];
      invite = PairingInvite.generate();
      expect(await server.open(), isTrue);
    });

    test('chiudere chiude davvero', () async {
      await server.open();
      final port = server.boundPort!;
      await server.close();
      expect(server.isOpen, isFalse);
      await expectLater(
        WebSocket.connect('ws://127.0.0.1:$port'),
        throwsA(anything),
      );
    });

    test('una richiesta HTTP normale non è un canale', () async {
      await server.open();
      final client = HttpClient();
      final response = await (await client.get(
        '127.0.0.1',
        server.boundPort!,
        '/',
      )).close();
      expect(response.statusCode, HttpStatus.badRequest);
      client.close();
    });
  });

  group('appaiamento', () {
    setUp(() async {
      invite = PairingInvite(
        code: 'ABCD2345',
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
      );
      await server.open();
    });

    test(
      'invito valido: token consegnato, salvato, socket chiuso 1000',
      () async {
        final announced = <LinkedDevice>[];
        server.paired.listen(announced.add);

        final phone = await _Phone.connect(
          server.boundPort!,
          pairHello('ABCD2345'),
        );
        await phone.done.future.timeout(const Duration(seconds: 2));

        final reply = phone.replies.single;
        expect(reply['ok'], isTrue);
        expect(reply['type'], 'paired');
        expect(reply['desktop'], 'workstation');
        expect(reply['token'], matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
        expect(phone.closeCode, WebSocketStatus.normalClosure);

        expect(saved.single.token, reply['token']);
        expect(saved.single.platform, DevicePlatform.ios);
        expect(saved.single.name, 'iPhone di Genna');
        expect(announced.single.id, reply['deviceId']);
      },
    );

    test('lo stesso invito due volte: il secondo è inviteInvalid', () async {
      // Il callback di salvataggio di questo test NON annulla l'invito: è il
      // server stesso a ricordare che è stato speso.
      await server.dispose();
      server = DeviceLinkServer(
        bindAddresses: [InternetAddress.loopbackIPv4],
        devices: () => devices,
        invite: () => invite,
        onPaired: (d) async => saved.add(d),
        port: 0,
      );
      await server.open();
      final first = await _Phone.connect(
        server.boundPort!,
        pairHello('ABCD2345'),
      );
      final second = await _Phone.connect(
        server.boundPort!,
        pairHello('ABCD2345'),
      );
      expect(first.replies.single['ok'], isTrue);
      expect(second.replies.single['refusal'], 'inviteInvalid');
      expect(saved, hasLength(1));
    });

    test(
      'ri-appaiare lo stesso telefono rinnova il token, stesso id',
      () async {
        final phone = await _Phone.connect(
          server.boundPort!,
          pairHello('ABCD2345', deviceId: '7f3a9c1e'),
        );
        expect(phone.replies.single['deviceId'], '7f3a9c1e');
        expect(phone.replies.single['token'], isNot(_phone.token));
        expect(devices.where((d) => d.id == '7f3a9c1e'), hasLength(1));
      },
    );

    test('il salvataggio fallisce: niente token', () async {
      await server.dispose();
      server = DeviceLinkServer(
        bindAddresses: [InternetAddress.loopbackIPv4],
        devices: () => devices,
        invite: () => invite,
        onPaired: (_) async => throw const FileSystemException('disco pieno'),
        port: 0,
      );
      await server.open();
      final phone = await _Phone.connect(
        server.boundPort!,
        pairHello('ABCD2345'),
      );
      expect(phone.replies.single['ok'], isFalse);
      expect(phone.replies.single.containsKey('token'), isFalse);
      // L'invito resta speso: il salvataggio può essersi fermato a metà, e
      // anche le impostazioni lo segnano speso prima di salvare. Il telefono
      // si appaia con un QR nuovo.
      final again = await _Phone.connect(
        server.boundPort!,
        pairHello('ABCD2345'),
      );
      expect(again.replies.single['refusal'], 'inviteInvalid');
    });
  });

  group('trasmissione', () {
    late int port;

    setUp(() async {
      await server.open();
      port = server.boundPort!;
    });

    test('orecchio spento: notListening, nessun byte passa', () async {
      final frames = <List<int>>[];
      server.frames.listen(frames.add);
      final phone = await _Phone.connect(port, streamHello());
      phone.ws.add(<int>[1, 2]);
      await _settle();
      expect(phone.replies.single['refusal'], 'notListening');
      expect(frames, isEmpty);
      expect(server.isStreaming, isFalse);
    });

    test('orecchio acceso: i byte arrivano e si sa chi parla', () async {
      server.acceptingAudio = true;
      final frames = <List<int>>[];
      final names = <String?>[];
      server.frames.listen(frames.add);
      server.clientChanges.listen(names.add);

      final phone = await _Phone.connect(
        port,
        streamHello(device: 'Pixel in cucina'),
      );
      phone.ws.add(<int>[1, 2, 3, 4]);
      await _settle();

      expect(phone.replies.single, {'ok': true});
      expect(frames.single, [1, 2, 3, 4]);
      expect(names, ['Pixel in cucina']);
      expect(server.streamingDeviceId, '7f3a9c1e');
      expect(seen, ['7f3a9c1e']);
      await phone.close();
    });

    test('token sbagliato: unknownDevice, e il testo per chi legge', () async {
      server.acceptingAudio = true;
      final phone = await _Phone.connect(port, streamHello(token: 'x' * 43));
      expect(phone.replies.single['refusal'], 'unknownDevice');
      expect(
        phone.replies.single['reason'],
        HandshakeRefusal.unknownDevice.message,
      );
    });

    test('formato sbagliato: rifiutato, non ricampionato', () async {
      server.acceptingAudio = true;
      final phone = await _Phone.connect(port, streamHello(rate: 44100));
      expect(phone.replies.single['refusal'], 'wrongFormat');
    });

    test('la v1 dell\'app di prima, col codice giusto di un legacy: '
        'wrongCode, e nessun byte passa', () async {
      devices = [_phone, _legacy];
      server.acceptingAudio = true;
      final frames = <List<int>>[];
      server.frames.listen(frames.add);
      final phone = await _Phone.connect(
        port,
        jsonEncode({
          'code': _legacy.token,
          'device': 'Pixel 6',
          'rate': requiredSampleRate,
          'channels': requiredChannels,
          'format': requiredFormat,
        }),
      );
      phone.ws.add(<int>[1, 2]);
      await _settle();
      expect(phone.replies.single['refusal'], 'wrongCode');
      expect(frames, isEmpty);
      expect(server.isStreaming, isFalse);
      expect(seen, isEmpty);
    });

    test('audio prima dell\'handshake non passa', () async {
      server.acceptingAudio = true;
      final frames = <List<int>>[];
      server.frames.listen(frames.add);
      final ws = await WebSocket.connect('ws://127.0.0.1:$port');
      ws.add(<int>[7, 7, 7, 7]);
      await _settle();
      expect(frames, isEmpty);
      await ws.close();
    });

    test(
      'un secondo dispositivo viene respinto mentre il primo trasmette',
      () async {
        devices = [_phone, _tablet];
        server.acceptingAudio = true;
        final first = await _Phone.connect(port, streamHello());
        final second = await _Phone.connect(
          port,
          streamHello(id: _tablet.id, token: _tablet.token, device: 'tablet'),
        );
        expect(first.replies.single['ok'], isTrue);
        expect(second.replies.single['refusal'], 'alreadyStreaming');
        expect(server.streamingDeviceId, _phone.id);
        await first.close();
      },
    );

    test('lo stesso dispositivo che torna mentre il suo socket vecchio è '
        'ancora aperto prende il posto, senza un «smesso» in mezzo', () async {
      server.acceptingAudio = true;
      final frames = <List<int>>[];
      final names = <String?>[];
      server.frames.listen(frames.add);
      server.clientChanges.listen(names.add);

      // Il vecchio resta aperto, come quello mezzo aperto dopo un salto
      // di Wi-Fi che il PC tiene finché il ping non scade.
      final stale = await _Phone.connect(port, streamHello());
      final back = await _Phone.connect(
        port,
        streamHello(device: 'Pixel in cucina'),
      );
      expect(back.replies.single, {'ok': true});
      stale.ws.add(<int>[9, 9]);
      await stale.done.future.timeout(const Duration(seconds: 2));
      expect(stale.closeCode, WebSocketStatus.goingAway);

      back.ws.add(<int>[5, 6]);
      await _settle();
      expect(frames, [
        [5, 6],
      ]);
      expect(server.streamingDeviceId, _phone.id);
      expect(server.label, 'Pixel in cucina');
      expect(names, ['telefono di Genna', 'Pixel in cucina']);
      expect(seen, [_phone.id, _phone.id]);
      await back.close();
    });

    test('quando il primo se ne va, il posto si libera', () async {
      server.acceptingAudio = true;
      final first = await _Phone.connect(port, streamHello());
      expect(server.isStreaming, isTrue);
      await first.close();
      await _settle(80);
      expect(server.isStreaming, isFalse);
    });

    test('spegnere l\'orecchio chiude il flusso in corso', () async {
      server.acceptingAudio = true;
      final phone = await _Phone.connect(port, streamHello());
      server.acceptingAudio = false;
      await phone.done.future.timeout(const Duration(seconds: 2));
      expect(server.isStreaming, isFalse);
    });

    test('scollegare il dispositivo che parla lo zittisce subito', () async {
      server.acceptingAudio = true;
      final phone = await _Phone.connect(port, streamHello());
      devices = [];
      await server.dropDevice('7f3a9c1e');
      await phone.done.future.timeout(const Duration(seconds: 2));
      expect(server.isStreaming, isFalse);
    });

    test('gli eventi vanno solo a chi trasmette', () async {
      server.acceptingAudio = true;
      server.sendEvent({'type': 'state', 'value': 'idle'}); // nessuno: no-op
      final phone = await _Phone.connect(port, streamHello());
      server.sendEvent({'type': 'reply', 'text': 'Dimmi.'});
      await _settle();
      expect(phone.replies.last, {'type': 'reply', 'text': 'Dimmi.'});
      await phone.close();
    });
  });

  test('in TLS: chi ha l\'impronta giusta trasmette, chi no non arriva '
      'nemmeno a parlare', () async {
    final tls = await testLinkIdentity();
    await server.dispose();
    server = DeviceLinkServer(
      bindAddresses: [InternetAddress.loopbackIPv4],
      devices: () => devices,
      invite: () => invite,
      onPaired: (_) async {},
      security: tls.context(),
      port: 0,
    );
    server.acceptingAudio = true;
    await server.open();
    final port = server.boundPort!;

    final phone = _Phone(await connectPinned(port, tls));
    phone.ws.add(streamHello());
    await _settle();
    expect(phone.replies.single, {'ok': true});
    await phone.close();

    // In chiaro su una porta TLS: nessun handshake possibile.
    await expectLater(
      WebSocket.connect(
        'ws://127.0.0.1:$port',
      ).timeout(const Duration(seconds: 2)),
      throwsA(anything),
    );
  });

  test('chiuso mentre aspettava il certificato: non apre più', () async {
    final tls = await testLinkIdentity();
    final gate = Completer<SecurityContext?>();
    await server.dispose();
    server = DeviceLinkServer(
      bindAddresses: [InternetAddress.loopbackIPv4],
      devices: () => devices,
      invite: () => invite,
      onPaired: (_) async {},
      loadSecurity: () => gate.future,
      port: 0,
    );
    final opening = server.open();
    await server.close();
    gate.complete(tls.context());
    expect(await opening, isFalse);
    expect(server.isOpen, isFalse);
  });

  test('senza certificato dal loader: la porta resta chiusa', () async {
    await server.dispose();
    server = DeviceLinkServer(
      bindAddresses: [InternetAddress.loopbackIPv4],
      devices: () => devices,
      invite: () => invite,
      onPaired: (_) async {},
      loadSecurity: () async => null,
      port: 0,
    );
    expect(await server.open(), isFalse);
  });

  group('chiudere chiude tutto', () {
    test('un socket già aperto non sopravvive a close(): niente «ok» da '
        'una porta chiusa', () async {
      server.acceptingAudio = true;
      await server.open();
      final ws = await WebSocket.connect('ws://127.0.0.1:${server.boundPort}');
      final phone = _Phone(ws);
      await _settle();
      await server.close();
      await phone.done.future.timeout(const Duration(seconds: 2));
      expect(phone.replies, isEmpty);
      expect(server.isStreaming, isFalse);
    });

    test('chi apre un socket e tace viene tagliato', () async {
      await server.dispose();
      server = DeviceLinkServer(
        bindAddresses: [InternetAddress.loopbackIPv4],
        devices: () => devices,
        invite: () => invite,
        onPaired: (_) async {},
        port: 0,
        handshakeTimeout: const Duration(milliseconds: 100),
      );
      await server.open();
      final phone = _Phone(
        await WebSocket.connect('ws://127.0.0.1:${server.boundPort}'),
      );
      await phone.done.future.timeout(const Duration(seconds: 2));
      // Senza frame di chiusura: chiuso con garbo, il socket restava in
      // lettura altri cinque secondi ad aspettare la risposta.
      expect(phone.closeCode, WebSocketStatus.abnormalClosure);
    });

    test('un server smaltito non riapre e non accetta più audio', () async {
      server.acceptingAudio = true;
      await server.dispose();
      expect(await server.open(), isFalse);
      expect(server.acceptingAudio, isFalse);
    });
  });

  /// Gli errori che la porta lascia uscire: senza padrone, in produzione
  /// finiscono nel banner rosso dell'app, e il socket che li ha fatti nascere
  /// restava aperto.
  late List<Object> escaped;

  /// La porta, dentro una zona che raccoglie gli errori che le sfuggono. Il
  /// tempo dell'handshake è lungo: un socket che si chiude prima lo ha
  /// chiuso ciò che il test prova.
  Future<int> guarded({
    Duration handshakeTimeout = const Duration(seconds: 30),
    List<LinkedDevice> Function()? readDevices,
    Future<void> Function(LinkedDevice device)? save,
    void Function(String deviceId, DateTime at)? onSeen,
    SecurityContext? security,
    int preAuthBudget = 64 * 1024,
  }) async {
    await server.dispose();
    escaped = [];
    await runZonedGuarded(() async {
      server = DeviceLinkServer(
        bindAddresses: [InternetAddress.loopbackIPv4],
        devices: readDevices ?? () => devices,
        invite: () => invite,
        onPaired: save ?? (d) async => saved.add(d),
        onSeen: onSeen,
        desktopName: 'workstation',
        security: security,
        port: 0,
        handshakeTimeout: handshakeTimeout,
        preAuthBudget: preAuthBudget,
      );
      await server.open();
    }, (error, _) => escaped.add(error));
    return server.boundPort!;
  }

  /// Vero se il server chiude [phone] entro tre secondi.
  Future<bool> closes(_Phone phone) => phone.done.future
      .then((_) => true)
      .timeout(const Duration(seconds: 3), onTimeout: () => false);

  group('un primo messaggio ostile', () {
    // Prima decideLink lanciava su `{"v": 1e999}` o su una lista annidata:
    // l'errore restava senza padrone, e dal primo messaggio il socket era
    // fuori dal tempo e dai posti in attesa. Nessun rifiuto, nessuna
    // chiusura: uno sconosciuto ne accumulava quanti voleva.
    final deepType = '{"v":2,"type":${_nested(_overflowDepth)}}';

    test('con una sessione aperta, un deviceId annidato non fa cadere il '
        'conto delle sessioni del dispositivo: unknownDevice, come un id '
        'che manca', () async {
      final port = await guarded();
      final open = await _Phone.connect(
        port,
        jsonEncode({
          'v': 2,
          'type': 'session',
          'deviceId': _phone.id,
          'token': _phone.token,
        }),
      );
      expect(open.replies.single, {'ok': true});
      // Il conto si fa prima di decideLink, e solo con una sessione aperta.
      final hostile = await _Phone.connect(
        port,
        '{"v":2,"type":"session",'
        '"deviceId":${_nested(_overflowDepth)},"token":"x"}',
      );
      final closed = await closes(hostile);
      expect(escaped, isEmpty);
      expect(hostile.replies, [HandshakeRefusal.unknownDevice.reply]);
      expect(closed, isTrue);
      expect(server.sessionCount, 1);
      await open.close();
    });

    for (final (label, hello) in [
      ('{"v": 1e999}', '{"v": 1e999}'),
      ('una lista annidata trentamila volte nel tipo', deepType),
    ]) {
      test('$label: malformed, e il socket si chiude', () async {
        final phone = await _Phone.connect(await guarded(), hello);
        final closed = await closes(phone);
        expect(escaped, isEmpty);
        expect(phone.replies, [HandshakeRefusal.malformed.reply]);
        expect(closed, isTrue);
        expect(phone.closeCode, WebSocketStatus.policyViolation);
      });
    }

    test(
      'dodici socket ostili dallo stesso indirizzo: passato il tempo '
      'nessuno è più aperto, e nessuno ha avuto altro che malformed',
      () async {
        // Come la sonda: prima ne restavano aperti dodici su dodici.
        final port = await guarded(
          handshakeTimeout: const Duration(milliseconds: 500),
        );
        final hostile = <_Hostile>[];
        for (var i = 0; i < 12; i++) {
          final h = await _Hostile.open(port, from: '127.0.0.2');
          h.send(i.isEven ? '{"v": 1e999}' : deepType);
          hostile.add(h);
        }
        // Il tempo dell'handshake (mezzo secondo) e quello di un rifiuto (un
        // secondo) bastano: il margine è per una macchina carica, come nella
        // suite che gira i file in parallelo.
        for (final (i, h) in hostile.indexed) {
          expect(
            await h.closedWithin(const Duration(seconds: 5)),
            isTrue,
            reason: 'socket $i',
          );
          if (h.text.contains('"refusal"')) {
            expect(
              h.text,
              contains('"refusal":"malformed"'),
              reason: 'socket $i',
            );
          }
        }
        expect(hostile.where((h) => h.text.contains('"refusal"')), isNotEmpty);
        expect(escaped, isEmpty);
      },
    );

    test('finché tacciono, i socket ostili stanno nei posti in attesa, '
        'quattro per indirizzo e sedici in tutto; quando parlano, ognuno ha '
        'il suo rifiuto e se ne va', () async {
      final port = await guarded();
      Future<bool> allOpen(Iterable<_Hostile> sockets) async {
        for (final h in sockets) {
          if (await h.closedWithin(const Duration(milliseconds: 50))) {
            return false;
          }
        }
        return true;
      }

      // Sei dallo stesso indirizzo: i due più vecchi lasciano il posto.
      final mine = [
        for (var i = 0; i < 6; i++)
          await _Hostile.open(port, from: '127.0.0.2'),
      ];
      for (final h in mine.take(2)) {
        expect(await h.closedWithin(const Duration(seconds: 1)), isTrue);
      }
      // Altri dodici da tre indirizzi: sedici in attesa, tutti aperti.
      final others = [
        for (var i = 0; i < 12; i++)
          await _Hostile.open(port, from: '127.0.0.${3 + i % 3}'),
      ];
      final pending = [...mine.skip(2), ...others];
      expect(await allOpen(pending), isTrue);
      // Il diciassettesimo, da un quinto indirizzo, fa uscire il più vecchio
      // dell'indirizzo che ne tiene di più.
      final fifth = await _Hostile.open(port, from: '127.0.0.6');
      expect(await mine[2].closedWithin(const Duration(seconds: 1)), isTrue);
      final speaking = [...pending.skip(1), fifth];
      expect(speaking, hasLength(16));
      expect(await allOpen(speaking), isTrue);

      for (final (i, h) in speaking.indexed) {
        h.send(i.isEven ? '{"v": 1e999}' : deepType);
      }
      for (final (i, h) in speaking.indexed) {
        // Il rifiuto, poi il taglio dopo un secondo: non rispondono alla
        // chiusura.
        expect(
          await h.closedWithin(const Duration(seconds: 3)),
          isTrue,
          reason: 'socket $i',
        );
        expect(h.text, contains('"refusal":"malformed"'), reason: 'socket $i');
      }
      expect(escaped, isEmpty);
    });
  });

  group('rispondere al primo messaggio si rompe a metà', () {
    // Qualunque errore mentre si risponde finisce come un messaggio
    // illeggibile: malformed e chiuso. Prima restava senza padrone, e il
    // socket aperto fuori dal tempo e dai posti in attesa.
    String sessionHello() => jsonEncode({
      'v': 2,
      'type': 'session',
      'deviceId': _phone.id,
      'token': _phone.token,
    });

    setUp(() {
      invite = PairingInvite(
        code: 'ABCD2345',
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
      );
    });

    test('l\'elenco dei dispositivi che non si legge: malformed e chiuso, '
        'come un messaggio illeggibile', () async {
      var broken = false;
      final port = await guarded(
        readDevices: () => broken
            ? throw const FileSystemException('impostazioni illeggibili')
            : devices,
      );
      broken = true;
      final phone = await _Phone.connect(port, sessionHello());
      final closed = await closes(phone);
      expect(escaped, isEmpty);
      expect(phone.replies, [HandshakeRefusal.malformed.reply]);
      expect(closed, isTrue);
      expect(phone.closeCode, WebSocketStatus.policyViolation);
      expect(server.sessionCount, 0);
    });

    test('onSeen che lancia dopo l\'«ok»: la sessione non resta a metà, '
        'esce dall\'elenco e si chiude', () async {
      final port = await guarded(
        onSeen: (_, _) => throw StateError('impostazioni smaltite'),
      );
      final phone = await _Phone.connect(port, sessionHello());
      final closed = await closes(phone);
      expect(escaped, isEmpty);
      expect(phone.replies, [
        {'ok': true},
        HandshakeRefusal.malformed.reply,
      ]);
      expect(closed, isTrue);
      expect(phone.closeCode, WebSocketStatus.policyViolation);
      expect(server.sessionCount, 0);
    });

    test('appaiamento, un errore dopo l\'invito e prima del salvataggio: '
        'malformed e chiuso, niente salvato, e lo stesso invito collega il '
        'telefono subito dopo', () async {
      // La lettura per decidere passa; quella con cui l'appaiamento ritrova
      // il dispositivo di prima no, una volta sola.
      var reads = 0;
      var failAt = -1;
      final port = await guarded(
        readDevices: () => ++reads == failAt
            ? throw const FileSystemException('impostazioni illeggibili')
            : devices,
      );
      failAt = reads + 2;
      final first = await _Phone.connect(port, pairHello('ABCD2345'));
      final closed = await closes(first);
      expect(escaped, isEmpty);
      expect(first.replies, [HandshakeRefusal.malformed.reply]);
      expect(closed, isTrue);
      expect(first.closeCode, WebSocketStatus.policyViolation);
      expect(saved, isEmpty);

      // Nessun token è partito e niente è salvato: l'invito non è speso.
      final again = await _Phone.connect(port, pairHello('ABCD2345'));
      await closes(again);
      expect(again.replies.single['type'], 'paired');
      expect(saved.single.token, again.replies.single['token']);
      expect(escaped, isEmpty);
    });

    test('appaiamento, la porta chiusa durante il salvataggio: niente '
        'sfugge e il socket si chiude; il dispositivo resta salvato e '
        'l\'invito speso', () async {
      final reached = Completer<void>();
      final gate = Completer<void>();
      final port = await guarded(
        save: (d) async {
          reached.complete();
          await gate.future;
          saved.add(d);
        },
      );
      final phone = await _Phone.connect(port, pairHello('ABCD2345'));
      await reached.future.timeout(const Duration(seconds: 2));
      await server.close();
      gate.complete();
      await closes(phone);
      await _settle();
      expect(escaped, isEmpty);
      // Il token non è partito: la porta era già chiusa.
      expect(phone.replies, isEmpty);
      // Salvato, e non si può disfare: è lo stato di un `paired` perso in
      // volo, che il desktop non può mai escludere. La persona lo vede
      // nell'elenco e lo scollega; il telefono si appaia con un QR nuovo.
      expect(saved, hasLength(1));

      expect(await server.open(), isTrue);
      final again = await _Phone.connect(
        server.boundPort!,
        pairHello('ABCD2345'),
      );
      expect(again.replies.single['refusal'], 'inviteInvalid');
      expect(saved, hasLength(1));
      expect(escaped, isEmpty);
    });

    test('appaiamento arrivato a porta già chiusa: niente salvato, niente '
        'speso, e a porta riaperta lo stesso invito collega', () async {
      final port = await guarded();
      final phone = _Phone(await WebSocket.connect('ws://127.0.0.1:$port'));
      await _settle();
      // Il messaggio parte, ma il server lo legge solo dopo che close() ha
      // salutato il socket.
      phone.ws.add(pairHello('ABCD2345'));
      await server.close();
      await closes(phone);
      await _settle();
      expect(escaped, isEmpty);
      expect(phone.replies, isEmpty);
      expect(saved, isEmpty);

      expect(await server.open(), isTrue);
      final again = await _Phone.connect(
        server.boundPort!,
        pairHello('ABCD2345'),
      );
      expect(again.replies.single['type'], 'paired');
      expect(saved, hasLength(1));
      expect(escaped, isEmpty);
    });
  });

  /// Chi non legge: il server gli scrive finché i buffer non sono pieni, e da
  /// lì la chiusura del WebSocket di dart:io aspetta per sempre di aver
  /// scritto tutto prima di chiudere il socket. Prima nessuno lo distruggeva:
  /// finito il WebSocket il socket usciva dal tempo e dai posti in attesa, e
  /// restava aperto anche dopo dispose() (la sonda: dodici su dodici).
  group('chi non legge non tiene aperto un socket', () {
    late LinkIdentity tls;
    late int flood;

    setUpAll(() async {
      tls = await testLinkIdentity();
      flood = _floodBytes();
    });

    /// La porta su TLS. Il budget prima della credenziale basta per i ping
    /// che riempiono i buffer ([_floodBytes]).
    Future<int> slowPort({
      Duration handshakeTimeout = const Duration(seconds: 30),
    }) => guarded(
      security: tls.context(),
      handshakeTimeout: handshakeTimeout,
      preAuthBudget: 64 << 20,
    );

    /// Un client su TLS che smette di leggere e fa scrivere al server più
    /// pong di quanti ne stiano nei buffer.
    Future<_Hostile> slowReader(int port, {String from = '127.0.0.2'}) async {
      final reader = await _Hostile.open(port, from: from, tls: tls);
      addTearDown(reader.destroy);
      reader
        ..stopReading()
        ..flood(flood);
      return reader;
    }

    String sessionHello({String? token}) => jsonEncode({
      'v': 2,
      'type': 'session',
      'deviceId': _phone.id,
      'token': token ?? _phone.token,
    });

    /// Un telefono collegato che manda [hello], ha il suo «ok» e poi smette di
    /// leggere, mentre il server gli scrive con [write] più di quanto stia nei
    /// buffer.
    Future<_Hostile> stalledPhone(
      int port,
      String hello,
      void Function(String blob) write, {
      String from = '127.0.0.2',
    }) async {
      final phone = await _Hostile.open(port, from: from, tls: tls);
      addTearDown(phone.destroy);
      phone.send(hello);
      await phone.received('{"ok":true}');
      phone.stopReading();
      final blob = 'a' * (1 << 20);
      for (var sent = 0; sent < flood; sent += blob.length) {
        write(blob);
      }
      return phone;
    }

    /// Una sessione su TLS che legge, già accettata.
    Future<_Phone> session(int port) async {
      final phone = _Phone(await connectPinned(port, tls));
      phone.ws.add(sessionHello());
      final watch = Stopwatch()..start();
      while (phone.replies.isEmpty && watch.elapsed.inSeconds < 3) {
        await _settle(10);
      }
      expect(phone.replies, [
        {'ok': true},
      ]);
      return phone;
    }

    for (final (label, first, deadline) in [
      ('senza aver mai parlato', null, const Duration(seconds: 30)),
      ('dopo un rifiuto', '{"v": 1e999}', const Duration(seconds: 30)),
      (
        'senza aver mai parlato, col tempo dell\'handshake che scade prima '
            'del tempo di grazia',
        null,
        const Duration(seconds: 1),
      ),
    ]) {
      for (final fin in [false, true]) {
        final how = fin ? 'chiude il suo lato con un FIN' : 'manda la chiusura';
        test('chi non legge e $how $label: passato il tempo il server ha '
            'distrutto il socket, e non ne tiene più niente', () async {
          final port = await slowPort(handshakeTimeout: deadline);
          final reader = await slowReader(port);
          if (first != null) reader.send(first);
          if (fin) {
            reader.finish();
          } else {
            reader.sendClose();
          }
          // Un secondo dopo il rifiuto o la fine del WebSocket, o al tempo
          // dell'handshake se viene prima: quattro secondi bastano anche a
          // una macchina carica.
          expect(
            await reader.releasedBy(port),
            isTrue,
            reason: 'il server tiene ancora il socket',
          );
          if (fin) {
            // Riprende a leggere: quello che il sistema aveva ancora da
            // consegnare, poi la fine.
            reader.resumeReading();
            expect(
              await reader.closedWithin(const Duration(seconds: 3)),
              isTrue,
            );
          } else {
            // Anche senza leggere: la prossima scrittura trova il reset.
            expect(
              await reader.heldFor(),
              lessThan(const Duration(milliseconds: 500)),
            );
          }
          expect(server.connectionCount, 0);
          expect(escaped, isEmpty);
        });
      }
    }

    test('finché non sono distrutti, i socket rifiutati contano fra i '
        'quattro posti di un indirizzo: il quinto fa uscire subito il più '
        'vecchio, senza aspettare il suo tempo di grazia', () async {
      final port = await slowPort();
      final refused = [
        for (var i = 0; i < 4; i++)
          await _Hostile.open(port, from: '127.0.0.2', tls: tls),
      ];
      for (final h in refused) {
        addTearDown(h.destroy);
        h.send('{"v": 1e999}');
      }
      for (final h in refused) {
        await h.received('"refusal":"malformed"');
      }
      // Rifiutati, ma non distrutti: nessuno risponde alla chiusura, e il
      // tempo di grazia (un secondo) non è passato.
      expect([for (final h in refused) h.heldBy(port)], everyElement(isTrue));
      final fifth = await _Hostile.open(port, from: '127.0.0.2', tls: tls);
      addTearDown(fifth.destroy);
      expect(
        await refused.first.releasedBy(
          port,
          max: const Duration(milliseconds: 300),
        ),
        isTrue,
      );
      expect([
        for (final h in refused.skip(1)) h.heldBy(port),
      ], everyElement(isTrue));
      expect(escaped, isEmpty);
    });

    test('e fra i sedici posti in tutto: con dodici socket in attesa e '
        'quattro rifiutati non ancora distrutti, il diciassettesimo fa '
        'uscire il più vecchio', () async {
      final port = await slowPort();
      final waiting = [
        for (var i = 0; i < 12; i++)
          await _Hostile.open(port, from: '127.0.0.${3 + i % 3}', tls: tls),
      ];
      final refused = [
        for (var i = 0; i < 4; i++)
          await _Hostile.open(port, from: '127.0.0.2', tls: tls),
      ];
      for (final h in [...waiting, ...refused]) {
        addTearDown(h.destroy);
      }
      for (final h in refused) {
        h.send('{"v": 1e999}');
      }
      for (final h in refused) {
        await h.received('"refusal":"malformed"');
      }
      final last = await _Hostile.open(port, from: '127.0.0.6', tls: tls);
      addTearDown(last.destroy);
      // Quattro posti per indirizzo: esce il più vecchio, il primo arrivato.
      expect(
        await waiting.first.closedWithin(const Duration(milliseconds: 500)),
        isTrue,
      );
      for (final h in waiting.skip(1)) {
        expect(await h.closedWithin(const Duration(milliseconds: 10)), isFalse);
      }
      expect([for (final h in refused) h.heldBy(port)], everyElement(isTrue));
      expect(escaped, isEmpty);
    });

    test('dispose() distrugge subito ogni socket: chi non legge prima e dopo '
        'la credenziale, chi è in chiusura e una sessione che legge', () async {
      final port = await slowPort();
      // Uno che non legge e non dice niente: in attesa.
      final silent = await slowReader(port, from: '127.0.0.3');
      // Un telefono collegato che non legge.
      final stalled = await stalledPhone(
        port,
        sessionHello(),
        (blob) => server.broadcast('blob', {'text': blob}),
        from: '127.0.0.4',
      );
      final phone = await session(port);
      // Ultimo, uno che non legge e ha chiuso il WebSocket: in chiusura, per
      // il suo secondo di grazia.
      final gone = await slowReader(port);
      gone.sendClose();
      await _settle(300);
      final readers = [silent, stalled, gone];
      expect([for (final r in readers) r.heldBy(port)], everyElement(isTrue));

      final watch = Stopwatch()..start();
      await server.dispose();
      expect(watch.elapsed, lessThan(const Duration(milliseconds: 500)));
      for (final (i, r) in readers.indexed) {
        expect(
          await r.releasedBy(port, max: const Duration(milliseconds: 200)),
          isTrue,
          reason: 'socket $i',
        );
      }
      await phone.done.future.timeout(const Duration(milliseconds: 500));
      expect(server.connectionCount, 0);
      expect(server.sessionCount, 0);
      expect(escaped, isEmpty);
    });

    test('un telefono collegato che non legge, scollegato: dropDevice non lo '
        'aspetta per sempre, e passato il tempo di grazia il socket è '
        'distrutto', () async {
      final port = await slowPort();
      final stalled = await stalledPhone(
        port,
        sessionHello(),
        (blob) => server.broadcast('blob', {'text': blob}),
      );
      final dropping = server.dropDevice(_phone.id);
      expect(await stalled.releasedBy(port), isTrue);
      await dropping.timeout(const Duration(seconds: 1));
      expect(
        await stalled.heldFor(),
        lessThan(const Duration(milliseconds: 500)),
      );
      expect(server.sessionCount, 0);
      expect(server.connectionCount, 0);
      expect(escaped, isEmpty);
    });

    test('una sessione che non legge e lascia il posto alla terza dello '
        'stesso telefono: passato il tempo di grazia il suo socket è '
        'distrutto', () async {
      final port = await slowPort();
      final stalled = await stalledPhone(
        port,
        sessionHello(),
        (blob) => server.broadcast('blob', {'text': blob}),
      );
      final second = await session(port);
      final third = await session(port);
      expect(await stalled.releasedBy(port), isTrue);
      expect(server.sessionCount, 2);
      expect(server.connectionCount, 2);
      await second.close();
      await third.close();
      expect(escaped, isEmpty);
    });

    test('un flusso che non legge, chiuso perché l\'orecchio si spegne: '
        'passato il tempo di grazia il socket è distrutto', () async {
      final port = await slowPort();
      server.acceptingAudio = true;
      final stalled = await stalledPhone(
        port,
        streamHello(),
        (blob) => server.sendEvent({'type': 'reply', 'text': blob}),
      );
      expect(server.isStreaming, isTrue);
      server.acceptingAudio = false;
      expect(await stalled.releasedBy(port), isTrue);
      expect(server.isStreaming, isFalse);
      expect(server.connectionCount, 0);
      expect(escaped, isEmpty);
    });

    test('un telefono che legge riceve il suo rifiuto e poi la chiusura, '
        'come prima; chiuso dalle due parti, il server non lo tiene più, '
        'senza aspettare il tempo di grazia', () async {
      final port = await slowPort();
      final phone = _Phone(await connectPinned(port, tls));
      phone.ws.add(sessionHello(token: 'x' * 43));
      expect(await closes(phone), isTrue);
      expect(phone.replies, [HandshakeRefusal.unknownDevice.reply]);
      // Il frame di chiusura è arrivato: non è stato tagliato.
      expect(phone.closeCode, WebSocketStatus.policyViolation);
      final watch = Stopwatch()..start();
      while (server.connectionCount > 0 &&
          watch.elapsed < const Duration(milliseconds: 500)) {
        await _settle(10);
      }
      expect(server.connectionCount, 0);
      expect(escaped, isEmpty);
    });
  }, skip: Platform.isLinux ? false : 'legge /proc/net/tcp');

  test('un telefono si appaia coi sedici posti in attesa presi da sedici '
      'sconosciuti, uno per indirizzo, e un diciassettesimo arriva alla fine '
      'del salvataggio: esce il più vecchio degli sconosciuti, e il telefono '
      'ha il suo token', () async {
    // Prima l'appaiamento salvato tornava fra i posti in attesa mentre si
    // chiudeva, e ne era il più vecchio: il diciassettesimo lo faceva
    // uscire prima che il TLS scrivesse il token. Il dispositivo restava
    // salvato e l'invito speso, e il telefono non ne sapeva niente.
    final tls = await testLinkIdentity();
    invite = PairingInvite(
      code: 'ABCD2345',
      expiresAt: DateTime.now().add(const Duration(minutes: 10)),
    );
    final strangersGone = <Future<void>>[];
    var heldDuringSave = 0;
    Future<Socket>? seventeenth;
    late final int port;
    port = await guarded(
      security: tls.context(),
      save: (device) async {
        // Sedici sconosciuti che tacciono, uno per indirizzo: i posti in
        // attesa sono pieni. L'appaiamento che si salva non ne tiene uno.
        for (var i = 1; i <= 16; i++) {
          final stranger = await Socket.connect(
            InternetAddress.loopbackIPv4,
            port,
            sourceAddress: InternetAddress('127.0.3.$i'),
          );
          addTearDown(stranger.destroy);
          strangersGone.add(
            stranger.drain<void>().then<void>((_) {}, onError: (Object _) {}),
          );
        }
        final watch = Stopwatch()..start();
        while (server.connectionCount < 17 && watch.elapsed.inSeconds < 3) {
          await _settle(10);
        }
        heldDuringSave = server.connectionCount;
        saved.add(device);
        // Il diciassettesimo, da un altro indirizzo: il sistema lo accetta
        // adesso, il server lo vede solo al prossimo evento, quando il
        // token è già partito verso il TLS ma non è ancora scritto.
        final from = InternetAddress('127.0.3.17');
        seventeenth = Socket.connect(
          InternetAddress.loopbackIPv4,
          port,
          sourceAddress: from,
        );
        await _untilQueued(port, from);
      },
    );
    final phone = _Phone(await connectPinned(port, tls));
    phone.ws.add(pairHello('ABCD2345'));
    await phone.done.future.timeout(const Duration(seconds: 5));
    addTearDown((await seventeenth!).destroy);

    expect(heldDuringSave, 17, reason: 'il telefono e i sedici sconosciuti');
    expect(saved, hasLength(1));
    expect(phone.replies, [
      containsPair('token', saved.single.token),
    ], reason: 'il dispositivo è salvato, il telefono non ha il suo token');
    expect(phone.replies.single['type'], 'paired');
    expect(phone.closeCode, WebSocketStatus.normalClosure);
    // I posti erano pieni davvero: il diciassettesimo ha fatto uscire il
    // più vecchio degli sconosciuti.
    await strangersGone.first.timeout(const Duration(seconds: 1));
    expect(escaped, isEmpty);
  }, skip: Platform.isLinux ? false : 'legge /proc/net/tcp');

  test('un telefono collegato che risponde a una richiesta del desktop con '
      'un errore annidato centomila volte: niente sfugge, e la richiesta '
      'finisce subito con un errore', () async {
    // Prima `toString()` sul codice dell'errore finiva lo stack: l'errore
    // usciva dal socket senza padrone, e la richiesta aspettava il timeout.
    final tls = await testLinkIdentity();
    final port = await guarded(security: tls.context());
    final phone = _Phone(await connectPinned(port, tls));
    Future<Map<String, dynamic>> reply(
      bool Function(Map<String, dynamic>) wanted,
    ) async {
      final watch = Stopwatch()..start();
      while (!phone.replies.any(wanted)) {
        if (watch.elapsed.inSeconds >= 3) fail('nessuna risposta attesa');
        await _settle(10);
      }
      return phone.replies.firstWhere(wanted);
    }

    phone.ws.add(
      jsonEncode({
        'v': 2,
        'type': 'session',
        'deviceId': _phone.id,
        'token': _phone.token,
      }),
    );
    await reply((m) => m['ok'] == true);
    final asked = server.request(
      _phone.id,
      'phone.read',
      {},
      timeout: const Duration(seconds: 5),
    );
    final call = await reply((m) => m['method'] == 'phone.read');
    final deep = _nested(100000);
    phone.ws.add(
      '{"id":${call['id']},"ok":false,"error":$deep,"reason":$deep}',
    );
    await expectLater(
      asked.timeout(const Duration(seconds: 2)),
      throwsA(
        isA<SessionRequestError>()
            .having((e) => e.code, 'code', 'internal')
            .having((e) => e.reason, 'reason', 'Il telefono non ha potuto.'),
      ),
    );
    expect(escaped, isEmpty);
    expect(server.sessionCount, 1);
    await phone.close();
  });

  test(
    'un telefono sparito senza chiudere libera il posto: il ping scade',
    () async {
      await server.dispose();
      server = build(keepAlive: const Duration(milliseconds: 150));
      server.acceptingAudio = true;
      await server.open();
      final port = server.boundPort!;

      final ghost = await _connectAndVanish(port, streamHello());
      addTearDown(ghost.destroy);
      await _settle(80);
      expect(server.isStreaming, isTrue);

      // Due intervalli: uno per mandare il ping, uno perché il pong non arrivi.
      await _settle(500);
      expect(server.isStreaming, isFalse);

      final back = await _Phone.connect(port, streamHello());
      expect(back.replies.single['ok'], isTrue);
      await back.close();
    },
  );
}

/// Apre un WebSocket a mano e poi tace: niente pong, niente close — com'è
/// visto dal desktop un telefono che ha perso il Wi-Fi.
Future<Socket> _connectAndVanish(int port, String hello) async {
  final raw = await Socket.connect('127.0.0.1', port);
  raw.write(
    'GET / HTTP/1.1\r\n'
    'Host: 127.0.0.1:$port\r\n'
    'Upgrade: websocket\r\n'
    'Connection: Upgrade\r\n'
    'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n'
    'Sec-WebSocket-Version: 13\r\n\r\n',
  );
  await Future<void>.delayed(const Duration(milliseconds: 50));
  // Un frame di testo mascherato (chiave 0 → payload invariato).
  final payload = utf8.encode(hello);
  raw.add([
    0x81,
    0x80 | 126,
    payload.length >> 8,
    payload.length & 0xFF,
    0,
    0,
    0,
    0,
    ...payload,
  ]);
  await raw.flush();
  raw.listen((_) {});
  return raw;
}
