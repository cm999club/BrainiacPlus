import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/device_link/device_link_server.dart';
import 'package:brainiac_plus/core/services/device_link/link_identity.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tls_support.dart';

/// Le connessioni alla porta dei telefoni prima ancora del TLS: chiunque
/// sulla Wi-Fi o sulla tailnet apre una connessione TCP e non dice niente, o
/// manda un ClientHello e si ferma. dart:io fa il TLS di ogni connessione
/// accettata senza tempo massimo e senza tenerne l'elenco: prima nessuna di
/// queste si chiudeva, nemmeno con dispose().

final _phone = LinkedDevice(
  id: '7f3a9c1e',
  name: 'telefono di Genna',
  platform: DevicePlatform.android,
  token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
  pairedAt: DateTime(2026, 11, 22),
);

/// Una connessione TCP aperta a mano: sa solo se il server la chiude.
class _Tcp {
  _Tcp._(this.socket) {
    socket.listen((_) {}, onError: (Object _) => _finish(), onDone: _finish);
  }

  static Future<_Tcp> connect(int port, {String? from}) async => _Tcp._(
    await Socket.connect(
      InternetAddress.loopbackIPv4,
      port,
      sourceAddress: from == null ? null : InternetAddress(from),
    ),
  );

  final Socket socket;
  final _closed = Completer<void>();

  Future<bool> closedWithin(Duration wait) =>
      _closed.future.then((_) => true).timeout(wait, onTimeout: () => false);

  void _finish() {
    if (!_closed.isCompleted) _closed.complete();
  }
}

/// I byte del primo messaggio TLS di un client vero, presi da una porta
/// trappola in chiaro: inviati a mano, il server comincia l'handshake e poi
/// aspetta una risposta che non arriva.
Future<List<int>> _clientHello() async {
  final trap = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final hello = Completer<List<int>>();
  trap.listen((s) {
    s.listen((data) {
      if (!hello.isCompleted) hello.complete(data);
      s.destroy();
    }, onError: (Object _) {});
  });
  unawaited(
    SecureSocket.connect(
      InternetAddress.loopbackIPv4,
      trap.port,
      onBadCertificate: (_) => true,
    ).then((s) => s.destroy(), onError: (Object _) {}),
  );
  final bytes = await hello.future.timeout(const Duration(seconds: 2));
  await trap.close();
  return bytes;
}

void main() {
  late LinkIdentity tls;
  late DeviceLinkServer server;
  late int port;

  setUpAll(() async => tls = await testLinkIdentity());

  Future<void> start({
    Duration handshakeTimeout = const Duration(seconds: 30),
  }) async {
    server = DeviceLinkServer(
      bindAddresses: [InternetAddress.loopbackIPv4],
      devices: () => [_phone],
      invite: () => null,
      onPaired: (_) async {},
      onRequest: (_, _, _) async => const {},
      desktopName: 'workstation',
      security: tls.context(),
      port: 0,
      handshakeTimeout: handshakeTimeout,
    );
    await server.open();
    port = server.boundPort!;
  }

  tearDown(() => server.dispose());

  /// Il telefono collegato apre una sessione su TLS: la risposta al suo
  /// hello.
  Future<Object?> sessionReply() async {
    final ws = await connectPinned(port, tls);
    final first = Completer<Object?>();
    ws.listen(
      (m) {
        if (!first.isCompleted) first.complete(jsonDecode(m as String));
      },
      onDone: () {
        if (!first.isCompleted) first.complete(null);
      },
    );
    ws.add(
      jsonEncode({
        'v': 2,
        'type': 'session',
        'deviceId': _phone.id,
        'token': _phone.token,
      }),
    );
    final reply = await first.future.timeout(const Duration(seconds: 3));
    await ws.close();
    return reply;
  }

  test('una connessione che non comincia mai il TLS si chiude al tempo '
      'dell\'handshake', () async {
    await start(handshakeTimeout: const Duration(milliseconds: 200));
    final silent = [for (var i = 0; i < 3; i++) await _Tcp.connect(port)];
    for (final tcp in silent) {
      expect(await tcp.closedWithin(const Duration(seconds: 2)), isTrue);
    }
  });

  test('un ClientHello e poi niente: si chiude anche quella', () async {
    final hello = await _clientHello();
    await start(handshakeTimeout: const Duration(milliseconds: 200));
    final stalled = await _Tcp.connect(port);
    stalled.socket.add(hello);
    expect(await stalled.closedWithin(const Duration(seconds: 2)), isTrue);
  });

  test('close() chiude anche le connessioni a metà del TLS', () async {
    await start();
    final silent = [for (var i = 0; i < 3; i++) await _Tcp.connect(port)];
    await server.close();
    for (final tcp in silent) {
      expect(await tcp.closedWithin(const Duration(seconds: 1)), isTrue);
    }
  });

  test('dispose() le chiude anche lui', () async {
    await start();
    final silent = [for (var i = 0; i < 3; i++) await _Tcp.connect(port)];
    await server.dispose();
    for (final tcp in silent) {
      expect(await tcp.closedWithin(const Duration(seconds: 1)), isTrue);
    }
  });

  test('anche prima del TLS contano fra i posti in attesa: oltre i quattro '
      'dello stesso indirizzo esce subito il più vecchio', () async {
    await start();
    final mine = [
      for (var i = 0; i < 5; i++) await _Tcp.connect(port, from: '127.0.0.2'),
    ];
    expect(await mine.first.closedWithin(const Duration(seconds: 1)), isTrue);
    for (final tcp in mine.skip(1)) {
      expect(await tcp.closedWithin(const Duration(milliseconds: 50)), isFalse);
    }
  });

  test('posti pieni di connessioni mute: il telefono entra lo stesso, '
      'TLS compreso', () async {
    await start();
    final held = [
      for (var i = 0; i < 16; i++)
        await _Tcp.connect(port, from: '127.0.0.${2 + i % 4}'),
    ];
    expect(await sessionReply(), {'ok': true});
    expect(await held.first.closedWithin(const Duration(seconds: 1)), isTrue);
  });

  test('il tempo dell\'handshake vale dall\'accept al primo messaggio: un '
      'telefono vero ci sta', () async {
    await start(handshakeTimeout: const Duration(seconds: 2));
    expect(await sessionReply(), {'ok': true});
  });
}
