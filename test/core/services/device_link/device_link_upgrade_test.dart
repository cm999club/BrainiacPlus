import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/services/audio_handshake.dart';
import 'package:brainiac_plus/core/services/device_link/device_link_server.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:flutter_test/flutter_test.dart';

/// Quello che arriva alla porta dei telefoni prima di qualunque credenziale:
/// richieste scritte a mano, come le manderebbe chiunque sulla Wi-Fi o sulla
/// tailnet, non un telefono vero.

final _phone = LinkedDevice(
  id: '7f3a9c1e',
  name: 'telefono di Genna',
  platform: DevicePlatform.android,
  token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
  pairedAt: DateTime(2026, 11, 22),
);

/// Una richiesta di upgrade WebSocket come la scrive un client, più [extra].
String _upgrade({List<String> extra = const []}) => [
  'GET / HTTP/1.1',
  'Host: 127.0.0.1',
  'Upgrade: websocket',
  'Connection: Upgrade',
  'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==',
  'Sec-WebSocket-Version: 13',
  ...extra,
  '',
  '',
].join('\r\n');

/// Una connessione TCP aperta a mano verso la porta.
class _Raw {
  _Raw._(this.socket) {
    socket.listen(
      (chunk) {
        _received.addAll(chunk);
        if (_head.isCompleted) return;
        final text = latin1.decode(_received);
        final end = text.indexOf('\r\n\r\n');
        if (end >= 0) _head.complete(text.substring(0, end));
      },
      onError: (Object _) => _finish(),
      onDone: _finish,
    );
  }

  /// [from]: l'indirizzo di partenza. Tutto 127.0.0.0/8 è loopback, così un
  /// test fa arrivare connessioni da più host.
  static Future<_Raw> connect(int port, {String? from}) async => _Raw._(
    await Socket.connect(
      InternetAddress.loopbackIPv4,
      port,
      sourceAddress: from == null ? null : InternetAddress(from),
    ),
  );

  final Socket socket;
  final _received = <int>[];
  final _head = Completer<String?>();
  final _closed = Completer<void>();

  /// Tutto quello che il server ha mandato, testata compresa.
  String get text => latin1.decode(_received);

  /// La testata della risposta HTTP, o null se non arriva entro [wait].
  Future<String?> head([Duration wait = const Duration(seconds: 2)]) =>
      _head.future.timeout(wait, onTimeout: () => null);

  /// Vero se il server chiude la connessione entro [wait].
  Future<bool> closedWithin(Duration wait) =>
      _closed.future.then((_) => true).timeout(wait, onTimeout: () => false);

  /// Quanto il server tiene ancora il suo socket, anche dopo aver chiuso la
  /// sua metà: un ping ogni 50 ms finché una scrittura non fallisce, cioè
  /// finché dall'altra parte non c'è più nessuno e il sistema risponde con
  /// un reset. Un ping dopo la chiusura il server lo ignora.
  Future<Duration> heldFor({Duration max = const Duration(seconds: 8)}) async {
    final watch = Stopwatch()..start();
    // Una scrittura che fallisce chiude il lato di scrittura con l'errore.
    final gone = socket.done.then<void>((_) {}, onError: (Object _) {});
    final pings = Timer.periodic(const Duration(milliseconds: 50), (_) {
      try {
        socket.add(_frame(const [], opcode: 0x9));
      } catch (_) {
        // Già chiuso: lo dice `done`.
      }
    });
    await gone.timeout(max, onTimeout: () {});
    pings.cancel();
    return watch.elapsed;
  }

  void _finish() {
    if (!_head.isCompleted) _head.complete(null);
    if (!_closed.isCompleted) _closed.complete();
  }
}

/// Un frame come lo manda un client: mascherato, con la chiave zero (il
/// payload resta com'è). [fin] falso lascia il messaggio aperto, [opcode] 0
/// è una continuazione, [rsv1] dice «compresso», [declaredLength] mente
/// sulla lunghezza.
List<int> _frame(
  List<int> payload, {
  int opcode = 0x1,
  bool fin = true,
  bool rsv1 = false,
  int? declaredLength,
}) {
  final length = declaredLength ?? payload.length;
  final header = <int>[(fin ? 0x80 : 0) | (rsv1 ? 0x40 : 0) | opcode];
  if (length < 126) {
    header.add(0x80 | length);
  } else if (length < 65536) {
    header.addAll([0x80 | 126, length >> 8, length & 0xFF]);
  } else {
    header.add(0x80 | 127);
    for (var shift = 56; shift >= 0; shift -= 8) {
      header.add((length >> shift) & 0xFF);
    }
  }
  return [...header, 0, 0, 0, 0, ...payload];
}

String _sessionHello({String? token}) => jsonEncode({
  'v': 2,
  'type': 'session',
  'deviceId': _phone.id,
  'token': token ?? _phone.token,
});

void main() {
  late DeviceLinkServer server;
  late int port;

  /// Gli errori che la porta lascia uscire: in produzione finirebbero nel
  /// banner rosso dell'app, a ogni richiesta di uno sconosciuto.
  late List<Object> escaped;

  /// Il timer dell'handshake è lungo apposta: un socket che si chiude prima
  /// lo ha chiuso il limite che il test prova, non il tempo.
  Future<void> start({
    Duration handshakeTimeout = const Duration(seconds: 30),
    int maxPendingSockets = 16,
  }) async {
    await runZonedGuarded(() async {
      server = DeviceLinkServer(
        bindAddresses: [InternetAddress.loopbackIPv4],
        devices: () => [_phone],
        invite: () => null,
        onPaired: (_) async {},
        onRequest: (_, method, params) async => {
          'method': method,
          'length': '${params['text']}'.length,
        },
        desktopName: 'workstation',
        port: 0,
        handshakeTimeout: handshakeTimeout,
        maxPendingSockets: maxPendingSockets,
      );
      await server.open();
    }, (error, _) => escaped.add(error));
    port = server.boundPort!;
  }

  setUp(() async {
    escaped = [];
    await start();
  });
  tearDown(() => server.dispose());

  /// Riavvia la porta con altre regole.
  Future<void> restart({
    Duration handshakeTimeout = const Duration(seconds: 30),
    int maxPendingSockets = 16,
  }) async {
    await server.dispose();
    await start(
      handshakeTimeout: handshakeTimeout,
      maxPendingSockets: maxPendingSockets,
    );
  }

  /// Un socket a mano già passato a WebSocket, da [from] se c'è.
  Future<_Raw> upgraded({List<String> extra = const [], String? from}) async {
    final raw = await _Raw.connect(port, from: from);
    raw.socket.write(_upgrade(extra: extra));
    expect(await raw.head(), startsWith('HTTP/1.1 101'));
    return raw;
  }

  /// Il telefono collegato apre una sessione da 127.0.0.1: la risposta al
  /// suo hello.
  Future<Object?> sessionReply() async {
    final ws = await WebSocket.connect('ws://127.0.0.1:$port');
    final first = Completer<Object?>();
    ws.listen(
      (m) {
        if (!first.isCompleted) first.complete(jsonDecode(m as String));
      },
      onDone: () {
        if (!first.isCompleted) first.complete(null);
      },
    );
    ws.add(_sessionHello());
    final reply = await first.future.timeout(const Duration(seconds: 2));
    await ws.close();
    return reply;
  }

  /// Vero se nessuno di [sockets] si chiude entro poco: sono ancora in
  /// attesa.
  Future<bool> allOpen(Iterable<_Raw> sockets) async {
    for (final raw in sockets) {
      if (await raw.closedWithin(const Duration(milliseconds: 50))) {
        return false;
      }
    }
    return true;
  }

  /// La porta risponde ancora a un client vero: il rifiuto di un token
  /// sbagliato arriva.
  Future<void> stillServes() async {
    final ws = await WebSocket.connect('ws://127.0.0.1:$port');
    final replies = <String>[];
    ws.listen((m) => replies.add(m as String));
    ws.add(
      jsonEncode({
        'v': 2,
        'type': 'session',
        'deviceId': _phone.id,
        'token': 'x' * 43,
      }),
    );
    await ws.done.timeout(const Duration(seconds: 2));
    expect(
      (jsonDecode(replies.single) as Map)['refusal'],
      HandshakeRefusal.unknownDevice.name,
    );
  }

  group('una richiesta di upgrade malformata', () {
    test('due Sec-WebSocket-Key: 400, la connessione si chiude, niente '
        'sfugge e la porta serve ancora', () async {
      final raw = await _Raw.connect(port);
      raw.socket.write(
        _upgrade(extra: ['Sec-WebSocket-Key: AQIDBAUGBwgJCgsMDQ4PEA==']),
      );
      expect(await raw.head(), startsWith('HTTP/1.1 400'));
      expect(await raw.closedWithin(const Duration(seconds: 2)), isTrue);
      expect(escaped, isEmpty);
      await stillServes();
    });

    test('un permessage-deflate con server_max_window_bits=08: la porta '
        'risponde e niente sfugge', () async {
      final raw = await _Raw.connect(port);
      raw.socket.write(
        _upgrade(
          extra: [
            'Sec-WebSocket-Extensions: permessage-deflate; '
                'server_max_window_bits=08',
          ],
        ),
      );
      expect(await raw.head(), isNotNull);
      raw.socket.destroy();
      expect(escaped, isEmpty);
      await stillServes();
    });
  });

  group('la richiesta letta a mano', () {
    test(
      'Connection con più valori (keep-alive, Upgrade): è un upgrade',
      () async {
        final raw = await _Raw.connect(port);
        raw.socket.write(
          _upgrade().replaceFirst(
            'Connection: Upgrade',
            'Connection: keep-alive, Upgrade',
          ),
        );
        expect(await raw.head(), startsWith('HTTP/1.1 101'));
        raw.socket.destroy();
      },
    );

    test(
      'una testata arrivata un byte alla volta resta una richiesta',
      () async {
        final raw = await _Raw.connect(port);
        for (final byte in latin1.encode(_upgrade())) {
          raw.socket.add([byte]);
          await raw.socket.flush();
        }
        expect(await raw.head(), startsWith('HTTP/1.1 101'));
        raw.socket.destroy();
      },
    );

    test('testata e primo messaggio nello stesso pacchetto: il messaggio non '
        'si perde', () async {
      final raw = await _Raw.connect(port);
      raw.socket.add([
        ...latin1.encode(_upgrade()),
        ..._frame(utf8.encode(_sessionHello())),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(raw.text, contains('{"ok":true}'));
      expect(server.sessionCount, 1);
      raw.socket.destroy();
    });

    test('una testata oltre gli 8 KiB chiude la connessione senza '
        'risposta', () async {
      final raw = await _Raw.connect(port);
      raw.socket.write(_upgrade(extra: ['X-Riempitivo: ${'a' * 9000}']));
      expect(await raw.closedWithin(const Duration(seconds: 1)), isTrue);
      expect(raw.text, isEmpty);
      expect(escaped, isEmpty);
    });

    test('chi resetta la connessione subito dopo il 101, prima che il server '
        'scriva altro: niente sfugge e la porta serve ancora', () async {
      final raw = await upgraded();
      // SO_LINGER a zero: la chiusura è un reset, non un FIN.
      raw.socket.setRawOption(
        RawSocketOption(
          RawSocketOption.levelSocket,
          13,
          Uint8List.fromList([1, 0, 0, 0, 0, 0, 0, 0]),
        ),
      );
      raw.socket.destroy();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(escaped, isEmpty);
      await stillServes();
    });

    test('un metodo che non è GET: 400', () async {
      final raw = await _Raw.connect(port);
      raw.socket.write(_upgrade().replaceFirst('GET', 'POST'));
      expect(await raw.head(), startsWith('HTTP/1.1 400'));
      expect(await raw.closedWithin(const Duration(seconds: 2)), isTrue);
    });
  });

  group('prima della credenziale la memoria è limitata', () {
    test('permessage-deflate non si negozia, e un frame compresso chiude il '
        'socket', () async {
      // Compresso, un frame di 64 KB diventava un messaggio di 64 MB.
      final raw = await upgraded(
        extra: [
          'Sec-WebSocket-Extensions: permessage-deflate; '
              'client_max_window_bits',
        ],
      );
      expect(
        (await raw.head())!.toLowerCase(),
        isNot(contains('sec-websocket-extensions')),
      );
      raw.socket.add(_frame(utf8.encode('{}'), rsv1: true));
      expect(await raw.closedWithin(const Duration(seconds: 1)), isTrue);
      expect(escaped, isEmpty);
    });

    test('un frame che si dichiara oltre il tetto chiude il socket alla '
        'testata, prima del suo contenuto', () async {
      final raw = await upgraded();
      raw.socket.add(
        _frame(List.filled(1024, 0x20), declaredLength: 2 * 1024 * 1024),
      );
      expect(await raw.closedWithin(const Duration(seconds: 1)), isTrue);
    });

    test('un messaggio spezzato in frame piccoli oltre il budget: tagliato '
        'appena lo supera, senza aspettare il timer', () async {
      // Il tetto di dart:io vale per frame: mille frame da 1 KB senza FIN
      // erano un messaggio da 1 MB tenuto in memoria.
      final raw = await upgraded();
      final piece = List<int>.filled(1000, 0x20);
      raw.socket.add([
        ..._frame(piece, fin: false),
        for (var i = 0; i < 100; i++) ..._frame(piece, opcode: 0, fin: false),
      ]);
      unawaited(raw.socket.flush().catchError((Object _) {}));
      expect(await raw.closedWithin(const Duration(seconds: 1)), isTrue);
    });

    test('un hello spezzato in tre frame resta un hello', () async {
      final raw = await upgraded();
      final hello = utf8.encode(_sessionHello());
      final third = hello.length ~/ 3;
      raw.socket.add([
        ..._frame(hello.sublist(0, third), fin: false),
        ..._frame(hello.sublist(third, 2 * third), opcode: 0, fin: false),
        ..._frame(hello.sublist(2 * third), opcode: 0),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(raw.text, contains('{"ok":true}'));
      expect(server.sessionCount, 1);
      raw.socket.destroy();
    });

    test('dopo la credenziale il budget non vale più: un messaggio grande '
        'passa', () async {
      final ws = await WebSocket.connect('ws://127.0.0.1:$port');
      final replies = <Map<String, dynamic>>[];
      ws.listen((m) => replies.add(jsonDecode(m as String)));
      ws.add(_sessionHello());
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(replies.single, {'ok': true});
      ws.add(
        jsonEncode({
          'id': 1,
          'method': 'chat.send',
          'params': {'text': 'x' * 300000},
        }),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(replies.last, {
        'id': 1,
        'ok': true,
        'result': {'method': 'chat.send', 'length': 300000},
      });
      await ws.close();
    });

    test('chi tiene tutti i posti in attesa non tiene fuori il telefono: '
        'lascia il posto il socket più vecchio dell\'indirizzo che ne tiene '
        'di più', () async {
      // Sedici socket muti da quattro host: i posti in attesa sono pieni.
      final held = <String, List<_Raw>>{};
      for (var i = 0; i < 16; i++) {
        final from = '127.0.0.${2 + i % 4}';
        (held[from] ??= []).add(await upgraded(from: from));
      }
      // Prima chi arrivava adesso aveva 503, cioè il telefono restava fuori
      // finché l'altro host voleva.
      expect(await sessionReply(), {'ok': true});
      final oldest = held['127.0.0.2']!.first;
      expect(await oldest.closedWithin(const Duration(seconds: 1)), isTrue);
      expect(
        await allOpen([
          for (final sockets in held.values)
            ...sockets.where((r) => r != oldest),
        ]),
        isTrue,
      );
      expect(escaped, isEmpty);
    });

    test('dallo stesso indirizzo al massimo quattro in attesa: il nuovo prende '
        'il posto del più vecchio, e un altro host entra', () async {
      final mine = [
        for (var i = 0; i < 16; i++) await upgraded(from: '127.0.0.2'),
      ];
      // Ne restano gli ultimi quattro: gli altri sono usciti man mano.
      for (final raw in mine.take(12)) {
        expect(await raw.closedWithin(const Duration(seconds: 1)), isTrue);
      }
      expect(await allOpen(mine.skip(12)), isTrue);
      expect(await sessionReply(), {'ok': true});

      final seventeenth = await upgraded(from: '127.0.0.2');
      expect(await mine[12].closedWithin(const Duration(seconds: 1)), isTrue);
      expect(await allOpen([...mine.skip(13), seventeenth]), isTrue);
    });

    test('un socket rifiutato non tiene fuori chi arriva: lascia il suo '
        'posto in attesa al nuovo', () async {
      await restart(maxPendingSockets: 1);
      final refused = await upgraded(from: '127.0.0.2');
      refused.socket.add(_frame(utf8.encode(_sessionHello(token: 'x' * 43))));
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(refused.text, contains(HandshakeRefusal.unknownDevice.name));
      // Il rifiutato non risponde alla chiusura: tiene il posto finché non è
      // distrutto, ma chi arriva lo fa uscire. Prima lo teneva per i cinque
      // secondi in cui dart:io aspetta, e chi arrivava aveva 503.
      await upgraded(from: '127.0.0.3');
      expect(escaped, isEmpty);
    });

    test('un socket rifiutato che non risponde alla chiusura se ne va dopo un '
        'secondo, non dopo cinque', () async {
      final refused = await upgraded();
      refused.socket.add(_frame(utf8.encode(_sessionHello(token: 'x' * 43))));
      await Future<void>.delayed(const Duration(milliseconds: 150));
      // Il rifiuto è arrivato prima del taglio: il telefono deve poter dire
      // perché.
      expect(refused.text, contains(HandshakeRefusal.unknownDevice.name));
      expect(
        await refused.heldFor(),
        lessThan(const Duration(milliseconds: 2500)),
      );
    });

    test('chi apre un socket e tace viene tagliato al timer: nessun saluto '
        'che lo tenga in lettura altri cinque secondi', () async {
      await restart(handshakeTimeout: const Duration(milliseconds: 100));
      final ws = await WebSocket.connect('ws://127.0.0.1:$port');
      // Non `ws.done`: un client che non ha mai scritto non lo vede finire.
      final ended = Completer<void>();
      ws.listen((_) {}, onDone: ended.complete);
      await ended.future.timeout(const Duration(seconds: 2));
      // 1006: il socket è caduto senza il frame di chiusura.
      expect(ws.closeCode, WebSocketStatus.abnormalClosure);
    });

    test('una richiesta HTTP che non finisce mai la testata viene chiusa '
        'entro il tempo dell\'handshake', () async {
      await restart(handshakeTimeout: const Duration(milliseconds: 100));
      final raw = await _Raw.connect(port);
      raw.socket.write('GET / HTTP/1.1\r\nHost: 127.0.0.1\r\n');
      expect(await raw.closedWithin(const Duration(seconds: 2)), isTrue);
    });
  });
}
