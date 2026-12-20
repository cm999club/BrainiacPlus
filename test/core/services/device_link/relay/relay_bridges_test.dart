import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:brainiac_plus/core/services/device_link/relay/relay_host_bridge.dart';
import 'package:brainiac_plus/core/services/device_link/relay/relay_phone_bridge.dart';
import 'package:brainiac_plus/core/services/device_link/relay/relay_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

/// Un relay finto, in Dart, con le stesse regole di `relay/src/room.ts`
/// (una stanza, chiave al primo uso, 503 senza PC): basta per provare i due
/// ponti senza Cloudflare. Il Worker vero si prova con
/// `RELAY_LIVE_URL=http://127.0.0.1:8787` (vedi in fondo).
class FakeRelay {
  late final HttpServer server;
  String? keyOfRoom;
  WebSocket? host;
  final pending = <String, WebSocket>{};
  final hostConnects = <int>[];
  var _next = 0;

  Uri get base => Uri.parse('http://127.0.0.1:${server.port}');

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_handle);
  }

  Future<void> _handle(HttpRequest req) async {
    final parts = req.uri.pathSegments;
    final verb = parts.length > 3 ? parts[3] : '';
    final key = req.headers.value(relayHostKeyHeader);
    if (verb == 'host' || verb == 'accept') {
      if (key == null) return _status(req, 401);
      keyOfRoom ??= verb == 'host' ? key : null;
      if (keyOfRoom != key) return _status(req, 403);
    }
    switch (verb) {
      case 'host':
        hostConnects.add(DateTime.now().millisecondsSinceEpoch);
        host = await WebSocketTransformer.upgrade(req);
        host!.listen((_) {}, onDone: () => host = null);
      case 'connect':
        if (host == null) return _status(req, 503);
        final id = (_next++).toRadixString(16).padLeft(16, '0');
        final phone = await WebSocketTransformer.upgrade(req);
        pending[id] = phone;
        host!.add(jsonEncode({'t': 'incoming', 'id': id}));
      case 'accept':
        final phone = pending.remove(parts[4]);
        if (phone == null) return _status(req, 404);
        final accept = await WebSocketTransformer.upgrade(req);
        phone.listen(accept.add, onDone: () => accept.close());
        accept.listen(phone.add, onDone: () => phone.close());
      default:
        _status(req, 404);
    }
  }

  void _status(HttpRequest req, int code) {
    req.response.statusCode = code;
    unawaited(req.response.close());
  }

  Future<void> close() => server.close(force: true);
}

/// Il «server dei telefoni» finto: un eco TCP su loopback.
Future<ServerSocket> echoServer() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  s.listen((c) => c.listen(c.add, onDone: c.destroy));
  return s;
}

Future<List<int>> roundTrip(int port, List<int> payload) async {
  final c = await Socket.connect(InternetAddress.loopbackIPv4, port);
  final got = <int>[];
  final done = Completer<void>();
  c.listen((b) {
    got.addAll(b);
    if (got.length >= payload.length && !done.isCompleted) done.complete();
  });
  c.add(payload);
  await done.future.timeout(const Duration(seconds: 20));
  c.destroy();
  return got;
}

Future<void> runEndToEnd(Uri base, {String? room}) async {
  final echo = await echoServer();
  final endpoint = RelayEndpoint(base, room ?? generateRelayRoom());
  final hostBridge = RelayHostBridge(
    endpoint: endpoint,
    hostKey: generateRelayHostKey(),
    localPort: () => echo.port,
  );
  final phone = RelayPhoneBridge(endpoint);
  try {
    hostBridge.start();
    await hostBridge.states
        .firstWhere((s) => s == RelayHostState.online)
        .timeout(const Duration(seconds: 10));
    final port = await phone.start();
    // Il primo byte parte prima che il PC accetti, come un ClientHello.
    final rng = Random(7);
    final payload = List<int>.generate(300 * 1024, (_) => rng.nextInt(256));
    expect(await roundTrip(port, payload), payload);
    // Più flussi insieme.
    final many = await Future.wait([
      for (var i = 0; i < 4; i++) roundTrip(port, utf8.encode('flusso $i')),
    ]);
    for (var i = 0; i < 4; i++) {
      expect(utf8.decode(many[i]), 'flusso $i');
    }
  } finally {
    await phone.stop();
    await hostBridge.dispose();
    await echo.close();
  }
}

void main() {
  group('protocol', () {
    test('endpoint builds ws urls under the base path', () {
      final e = RelayEndpoint.tryParse(
        'https://brainiac-relay.example.workers.dev/',
        'AbCdEfGhIjKlMnOpQrSt_-',
      )!;
      expect(
        e.host.toString(),
        'wss://brainiac-relay.example.workers.dev/v1/rooms/AbCdEfGhIjKlMnOpQrSt_-/host',
      );
      expect(
        e.accept('0123456789abcdef').path,
        endsWith('/accept/0123456789abcdef'),
      );
      expect(
        RelayEndpoint.tryParse(
          'http://127.0.0.1:8787',
          'AbCdEfGhIjKlMnOpQrSt_-',
        )!.connect.scheme,
        'ws',
      );
    });

    test('base refuses plain http off loopback and anything odd', () {
      for (final raw in [
        'http://relay.example.com',
        'https://user@relay.example.com',
        'https://relay.example.com/?x=1',
        'https://relay.example.com/#f',
        'ftp://relay.example.com',
        'relay.example.com',
        '',
      ]) {
        expect(parseRelayBase(raw), isNull, reason: raw);
      }
      expect(parseRelayBase('https://relay.example.com/base/'), isNotNull);
    });

    test('rooms and keys are random and well formed', () {
      final a = RelayCredentials.generate();
      final b = RelayCredentials.generate();
      expect(relayRoomPattern.hasMatch(a.room), isTrue);
      expect(relayHostKeyPattern.hasMatch(a.hostKey), isTrue);
      expect(a.room, isNot(b.room));
      expect(RelayCredentials.fromJson(a.toJson())!.hostKey, a.hostKey);
      expect(
        RelayCredentials.fromJson({'room': 'x', 'hostKey': a.hostKey}),
        isNull,
      );
    });

    test('control messages: only a well-formed incoming counts', () {
      expect(
        incomingStreamOf('{"t":"incoming","id":"0123456789abcdef"}'),
        '0123456789abcdef',
      );
      expect(incomingStreamOf('{"t":"incoming","id":"../x"}'), isNull);
      expect(incomingStreamOf('pong'), isNull);
      expect(incomingStreamOf(<int>[1, 2]), isNull);
    });
  });

  group('bridges over a fake relay', () {
    late FakeRelay relay;
    setUp(() async {
      relay = FakeRelay();
      await relay.start();
    });
    tearDown(() => relay.close());

    test('bytes go phone → relay → PC loopback and back', () async {
      await runEndToEnd(relay.base);
    });

    test('phone reports a PC that is not on the relay', () async {
      final phone = RelayPhoneBridge(
        RelayEndpoint(relay.base, generateRelayRoom()),
      );
      final port = await phone.start();
      final c = await Socket.connect(InternetAddress.loopbackIPv4, port);
      await c.drain<void>().timeout(const Duration(seconds: 5));
      expect(phone.hostOffline, isTrue);
      await phone.stop();
    });

    test('a room claimed by another key is refused, not retried', () async {
      relay.keyOfRoom = generateRelayHostKey();
      final bridge = RelayHostBridge(
        endpoint: RelayEndpoint(relay.base, generateRelayRoom()),
        hostKey: generateRelayHostKey(),
        localPort: () => 1,
      );
      bridge.start();
      await bridge.states
          .firstWhere((s) => s == RelayHostState.refused)
          .timeout(const Duration(seconds: 5));
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(relay.hostConnects, isEmpty);
      await bridge.dispose();
    });

    test('the control reconnects after the relay drops it', () async {
      final bridge = RelayHostBridge(
        endpoint: RelayEndpoint(relay.base, generateRelayRoom()),
        hostKey: generateRelayHostKey(),
        localPort: () => 1,
        backoff: const [Duration(milliseconds: 50)],
      );
      bridge.start();
      await bridge.states.firstWhere((s) => s == RelayHostState.online);
      await relay.host!.close();
      await bridge.states.firstWhere((s) => s == RelayHostState.connecting);
      await bridge.states
          .firstWhere((s) => s == RelayHostState.online)
          .timeout(const Duration(seconds: 5));
      expect(relay.hostConnects.length, 2);
      await bridge.dispose();
    });
  });

  // Il Worker vero, con `npx wrangler dev` in relay/:
  // RELAY_LIVE_URL=http://127.0.0.1:8787 flutter test <questo file>
  final live = Platform.environment['RELAY_LIVE_URL'];
  test(
    'live: the Cloudflare Worker pairs and pipes',
    () => runEndToEnd(parseRelayBase(live!)!),
    skip: live == null ? 'RELAY_LIVE_URL non impostata' : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
