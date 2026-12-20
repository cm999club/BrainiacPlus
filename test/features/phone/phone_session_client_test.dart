import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/audio_handshake.dart';
import 'package:brainiac_plus/core/services/device_link/device_link_server.dart';
import 'package:brainiac_plus/core/services/device_link/link_identity.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/features/phone/phone_session_client.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../core/services/device_link/tls_support.dart';

final _device = LinkedDevice(
  id: '7f3a9c1e',
  name: 'Pixel',
  platform: DevicePlatform.android,
  token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
  pairedAt: DateTime(2026, 11, 4),
);

const _wsGuid = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';

Future<void> _settle([int ms = 80]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

Future<int> _freePort() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = s.port;
  await s.close();
  return port;
}

/// Un [HttpClient] vero che conta le proprie chiusure: ogni tentativo di
/// connessione ne crea uno e deve chiuderlo, qualunque sia l'esito.
class _CountingHttpClient implements HttpClient {
  _CountingHttpClient(this._inner);

  final HttpClient _inner;
  final closes = <bool>[];

  @override
  set badCertificateCallback(
    bool Function(X509Certificate cert, String host, int port)? callback,
  ) => _inner.badCertificateCallback = callback;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      _inner.openUrl(method, url);

  @override
  void close({bool force = false}) {
    closes.add(force);
    _inner.close(force: force);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('ogni giro dice la strada che prova, poi quando riprova', () async {
    final port = await _freePort();
    final client = PhoneSessionClient(backoff: const [Duration(seconds: 30)]);
    addTearDown(client.close);
    final seen = <LinkProgress>[];
    final sub = client.progress.listen(seen.add);
    addTearDown(sub.cancel);
    final before = DateTime.now();
    final ok = await client.connect(
      host: '127.0.0.1',
      port: port,
      alternates: [(host: '127.0.0.1', port: port + 0)],
      deviceId: _device.id,
      token: _device.token,
      fingerprint: 'fp',
    );
    await _settle(20);
    expect(ok, isFalse);
    expect(seen.first.route, LinkRoute.home);
    expect(seen.first.routes, [LinkRoute.home]);
    final last = seen.last;
    expect(last.trying, isFalse);
    expect(
      last.retryAt!.isAfter(before.add(const Duration(seconds: 29))),
      isTrue,
    );
    await client.disconnect();
    await _settle(20);
    expect(seen.last.retryAt, isNull);
    expect(seen.last.trying, isFalse);
  });

  test('i tentativi si diradano fino a 30 s e non vanno oltre', () {
    final client = PhoneSessionClient();
    expect(client.backoff.first, const Duration(seconds: 1));
    expect(client.backoff.last, const Duration(seconds: 30));
  });

  late LinkIdentity tls;
  late DeviceLinkServer server;
  late int port;
  late Future<Map<String, Object?>> Function(String, Map<String, Object?>)
  handler;
  late int requestsSeen;
  PhoneSessionClient? client;

  setUpAll(() async => tls = await testLinkIdentity());

  DeviceLinkServer buildServer() => DeviceLinkServer(
    bindAddresses: [InternetAddress.loopbackIPv4],
    devices: () => [_device],
    invite: () => null,
    onPaired: (_) async {},
    onRequest: (id, method, params) {
      requestsSeen++;
      return handler(method, params);
    },
    security: tls.context(),
    port: port,
  );

  late List<_CountingHttpClient> httpClients;

  PhoneSessionClient newClient({
    Duration callTimeout = const Duration(seconds: 10),
  }) => client = PhoneSessionClient(
    callTimeout: callTimeout,
    backoff: const [Duration(milliseconds: 40), Duration(milliseconds: 80)],
    connectTimeout: const Duration(seconds: 2),
    httpClientFactory: ({SecurityContext? context}) {
      final c = _CountingHttpClient(HttpClient(context: context));
      httpClients.add(c);
      return c;
    },
  );

  /// Ogni HttpClient creato è stato chiuso una e una sola volta.
  void expectAllHttpClientsClosedOnce() {
    expect(httpClients, isNotEmpty);
    for (final (i, c) in httpClients.indexed) {
      expect(c.closes, hasLength(1), reason: 'HttpClient #$i');
    }
  }

  Future<bool> connect(
    PhoneSessionClient c, {
    String? fingerprint,
    String? token,
    bool pinned = true,
  }) => c.connect(
    host: '127.0.0.1',
    port: port,
    deviceId: _device.id,
    token: token ?? _device.token,
    fingerprint: pinned ? (fingerprint ?? tls.fingerprint) : null,
  );

  setUp(() async {
    port = await _freePort();
    requestsSeen = 0;
    httpClients = [];
    handler = (method, params) async => {'echo': method, 'params': params};
    server = buildServer();
    await server.open();
  });

  tearDown(() async {
    await client?.close();
    client = null;
    await server.dispose();
  });

  test('connect e una chiamata: il risultato torna', () async {
    final c = newClient();
    expect(await connect(c), isTrue);
    expect(c.isConnected, isTrue);
    final r = await c.call('projects.list', {'a': 1});
    expect(r, {
      'echo': 'projects.list',
      'params': {'a': 1},
    });
  });

  test(
    'due chiamate insieme con le risposte invertite: ognuna la sua',
    () async {
      final slow = Completer<void>();
      handler = (method, params) async {
        if (method == 'slow') await slow.future;
        return {'who': method};
      };
      final c = newClient();
      await connect(c);
      final first = c.call('slow');
      final second = c.call('fast');
      expect(await second, {'who': 'fast'});
      slow.complete();
      expect(await first, {'who': 'slow'});
    },
  );

  test('una chiamata senza risposta scade con timeout', () async {
    handler = (_, _) => Completer<Map<String, Object?>>().future;
    final c = newClient(callTimeout: const Duration(milliseconds: 150));
    await connect(c);
    await expectLater(
      c.call('x'),
      throwsA(
        isA<PhoneApiException>().having((e) => e.code, 'code', 'timeout'),
      ),
    );
    // La sessione è viva: una chiamata dopo funziona ancora.
    handler = (_, _) async => {'ok': true};
    expect(await c.call('y'), {'ok': true});
  });

  test('un rifiuto del PC diventa PhoneApiException col suo codice', () async {
    handler = (_, _) async =>
        throw const SessionRequestError('busy', 'Il Core lavora.');
    final c = newClient();
    await connect(c);
    await expectLater(
      c.call('chat.send'),
      throwsA(
        isA<PhoneApiException>()
            .having((e) => e.code, 'code', 'busy')
            .having((e) => e.reason, 'reason', 'Il Core lavora.'),
      ),
    );
  });

  test(
    'un\'impronta sbagliata: nessuna connessione, il token non parte',
    () async {
      final c = newClient();
      expect(await connect(c, fingerprint: 'x' * 43), isFalse);
      expect(c.isConnected, isFalse);
      expect(c.pinMismatch, isTrue);
      await _settle();
      expect(server.sessionCount, 0);
      expect(requestsSeen, 0);
    },
  );

  test('senza impronta non si collega nemmeno', () async {
    final c = newClient();
    expect(await connect(c, pinned: false), isFalse);
    expect(c.refusalReason, contains('QR'));
    expect(server.sessionCount, 0);
  });

  test('token scollegato: unknownDevice, e non insiste', () async {
    final c = newClient();
    expect(await connect(c, token: 'x' * 43), isFalse);
    expect(c.refusal, HandshakeRefusal.unknownDevice);
    expect(c.refusalReason, contains('scollegato'));
    await _settle(300);
    expect(c.isConnected, isFalse);
    expect(server.sessionCount, 0);
  });

  test('gli eventi del PC arrivano su events', () async {
    final c = newClient();
    await connect(c);
    final got = <({String event, Map<String, Object?> data})>[];
    c.events.listen(got.add);
    server.broadcast('chat.done', {'project': null, 'sessionId': 's1'});
    await _settle();
    expect(got.single.event, 'chat.done');
    expect(got.single.data, {'project': null, 'sessionId': 's1'});
  });

  test('il server cade: connected falso, poi si riconnette da solo', () async {
    final c = newClient();
    final states = <bool>[];
    c.connected.listen(states.add);
    await connect(c);
    await _settle();
    expect(states, contains(true));

    await server.close();
    await _settle(120);
    expect(c.isConnected, isFalse);
    expect(states.last, isFalse);

    await server.open();
    await _settle(400);
    expect(c.isConnected, isTrue);
    expect(states.last, isTrue);
    expect(await c.call('x'), {'echo': 'x', 'params': <String, Object?>{}});
  });

  test(
    'una chiamata in volo quando cade la connessione fallisce subito',
    () async {
      handler = (_, _) => Completer<Map<String, Object?>>().future;
      final c = newClient();
      await connect(c);
      final pending = c.call('x');
      await _settle();
      await server.close();
      await expectLater(
        pending,
        throwsA(
          isA<PhoneApiException>().having((e) => e.code, 'code', 'offline'),
        ),
      );
    },
  );

  test(
    'close(): niente riconnessione, le chiamate dopo sono offline',
    () async {
      final c = newClient();
      await connect(c);
      await c.close();
      await _settle(300);
      expect(c.isConnected, isFalse);
      expect(server.sessionCount, 0);
      await expectLater(
        c.call('x'),
        throwsA(
          isA<PhoneApiException>().having((e) => e.code, 'code', 'offline'),
        ),
      );
    },
  );

  test('un indirizzo di riserva: si prova il successivo', () async {
    final c = newClient();
    final ok = await c.connect(
      host: '127.0.0.1',
      port: await _freePort(),
      alternates: [(host: '127.0.0.1', port: port)],
      deviceId: _device.id,
      token: _device.token,
      fingerprint: tls.fingerprint,
    );
    expect(ok, isTrue);
  });

  test('la rete cade con un errore invece di una chiusura pulita: il client '
      'se ne accorge e si riconnette', () async {
    // Un computer che accetta la sessione e poi butta giù il TCP senza un
    // frame di chiusura, come un cambio di rete.
    final raw = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      tls.context(),
    );
    addTearDown(() => raw.close(force: true));
    var connections = 0;
    raw.listen((request) async {
      // Upgrade a mano: serve il socket grezzo per poterlo distruggere.
      final key = request.headers.value('sec-websocket-key')!;
      final accept = base64.encode(
        sha1.convert(utf8.encode('$key$_wsGuid')).bytes,
      );
      final tcp = await request.response.detachSocket(writeHeaders: false);
      tcp.add(
        utf8.encode(
          'HTTP/1.1 101 Switching Protocols\r\n'
          'Upgrade: websocket\r\n'
          'Connection: Upgrade\r\n'
          'Sec-WebSocket-Accept: $accept\r\n\r\n',
        ),
      );
      final socket = WebSocket.fromUpgradedSocket(tcp, serverSide: true);
      connections++;
      socket.listen((_) {
        socket.add('{"ok":true}');
        // Da qui nessun frame di chiusura: si butta giù il TCP.
        Future<void>.delayed(const Duration(milliseconds: 60), tcp.destroy);
      });
    });
    final c = newClient();
    final states = <bool>[];
    c.connected.listen(states.add);
    final ok = await c.connect(
      host: '127.0.0.1',
      port: raw.port,
      deviceId: _device.id,
      token: _device.token,
      fingerprint: tls.fingerprint,
    );
    expect(ok, isTrue);
    await _settle(600);

    expect(states, containsAllInOrder([true, false]));
    expect(connections, greaterThan(1), reason: 'ha riprovato da solo');
  });

  test('un computer vecchio che non conosce la sessione: il motivo dice di '
      'aggiornarlo, non «handshake non leggibile»', () async {
    final raw = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      tls.context(),
    );
    addTearDown(() => raw.close(force: true));
    raw.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((_) {
        socket.add(jsonEncode(HandshakeRefusal.malformed.reply));
        socket.close();
      });
    });
    final c = newClient();
    final ok = await c.connect(
      host: '127.0.0.1',
      port: raw.port,
      deviceId: _device.id,
      token: _device.token,
      fingerprint: tls.fingerprint,
    );
    expect(ok, isFalse);
    expect(c.refusal, HandshakeRefusal.malformed);
    expect(c.refusalReason, contains('Aggiorna BrainiacPlus sul computer'));
  });

  group('HttpClient di ogni tentativo', () {
    test(
      'sessione aperta: chiuso senza force, il WebSocket resta vivo',
      () async {
        final c = newClient();
        expect(await connect(c), isTrue);
        expect(httpClients, hasLength(1));
        expect(httpClients.single.closes, [false]);
        // Il client chiuso non taglia il socket staccato dall'upgrade.
        // Nota: anche close(force: true) non lo taglierebbe (il socket non è
        // più nel pool), quindi è l'expect su `closes` sopra a fissare
        // «senza force», non la sessione viva.
        await _settle(200);
        expect(c.isConnected, isTrue);
        expect(await c.call('ping'), {
          'echo': 'ping',
          'params': <String, Object?>{},
        });
      },
    );

    test('il computer rifiuta il token: chiuso', () async {
      final c = newClient();
      expect(await connect(c, token: 'x' * 43), isFalse);
      expectAllHttpClientsClosedOnce();
    });

    test('impronta sbagliata: chiuso', () async {
      final c = newClient();
      expect(await connect(c, fingerprint: 'A' * 43), isFalse);
      expect(c.pinMismatch, isTrue);
      expectAllHttpClientsClosedOnce();
      expect(httpClients.single.closes, [true]);
    });

    test(
      'un tentativo automatico che fallisce pubblica il suo motivo',
      () async {
        final c = newClient();
        final reasons = <String?>[];
        final sub = c.reasons.listen(reasons.add);
        await c.connect(
          host: '127.0.0.1',
          port: await _freePort(),
          deviceId: _device.id,
          token: _device.token,
          fingerprint: tls.fingerprint,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(reasons, contains(PhoneSessionClient.refusedReason));
        await sub.cancel();
      },
    );

    test('porta chiusa: il computer risponde no, ma BrainiacPlus è chiuso, '
        'e il motivo lo dice', () async {
      final c = newClient();
      final ok = await c.connect(
        host: '127.0.0.1',
        port: await _freePort(),
        deviceId: _device.id,
        token: _device.token,
        fingerprint: tls.fingerprint,
      );
      expect(ok, isFalse);
      expect(c.refusalReason, PhoneSessionClient.refusedReason);
    });

    test('porta chiusa a ripetizione: dopo sette giri smette di riprovare da '
        'sola, e il motivo dice entrambe le cause', () async {
      // Un telefono scollegato trova la porta chiusa come uno con l'app
      // spenta: riprovare per sempre non lo risolve, e il motivo lo dice.
      final c = PhoneSessionClient(backoff: const [Duration(milliseconds: 5)]);
      client = c;
      final reasons = <String?>[];
      final sub = c.reasons.listen(reasons.add);
      await c.connect(
        host: '127.0.0.1',
        port: await _freePort(),
        deviceId: _device.id,
        token: _device.token,
        fingerprint: tls.fingerprint,
      );
      // Aspetta il settimo giro (il tetto), non un tempo fisso: niente
      // attese da macchina lenta.
      await c.reasons
          .firstWhere(
            (_) => reasons.length >= PhoneSessionClient.maxRefusedRounds,
          )
          .timeout(const Duration(seconds: 10));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(reasons.length, PhoneSessionClient.maxRefusedRounds);
      expect(c.refusalReason, PhoneSessionClient.unlinkedReason);
      expect(reasons.last, PhoneSessionClient.unlinkedReason);
      // Smesso da solo: nessun giro in più.
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(reasons.length, PhoneSessionClient.maxRefusedRounds);
      await sub.cancel();
    });

    // Il tetto dura almeno un minuto col backoff di default: un computer che
    // si riaccende piano non resta fuori. Con meno giri questo fallisce.
    test('il tetto di giri dura almeno un minuto col backoff di default', () {
      final c = PhoneSessionClient();
      final gaps = [
        for (var i = 0; i < PhoneSessionClient.maxRefusedRounds - 1; i++)
          c.backoff[i < c.backoff.length ? i : c.backoff.length - 1],
      ];
      final total = gaps.fold(Duration.zero, (a, b) => a + b);
      expect(total, greaterThanOrEqualTo(const Duration(seconds: 60)));
    });

    test(
      'il motivo dello stop nomina entrambe le cause e cosa fare per ognuna',
      () {
        expect(
          PhoneSessionClient.unlinkedReason,
          contains('BrainiacPlus è chiuso'),
        );
        expect(PhoneSessionClient.unlinkedReason, contains('scollegato'));
        // Il testo vecchio, che diceva «non accetta più»: non deve tornare.
        expect(
          PhoneSessionClient.unlinkedReason,
          isNot(contains('non accetta più')),
        );
        expect(
          PhoneSessionClient.unlinkedReason,
          contains('o BrainiacPlus è chiuso, o il telefono è stato scollegato'),
        );
        // Un pezzo che c'è solo nel testo nuovo, non il «QR» da solo che stava
        // anche nel testo vecchio: il consiglio per il telefono scollegato.
        expect(
          PhoneSessionClient.unlinkedReason,
          contains('Se è scollegato, inquadra di nuovo il QR'),
        );
        expect(
          PhoneSessionClient.unlinkedReason,
          contains('se BrainiacPlus è chiuso, aprilo sul computer'),
        );
      },
    );

    test('dopo lo stop, Riprova riparte col conto da zero: il primo giro dice '
        'ancora che BrainiacPlus è chiuso', () async {
      final c = PhoneSessionClient(backoff: const [Duration(milliseconds: 5)]);
      client = c;
      final reasons = <String?>[];
      final sub = c.reasons.listen(reasons.add);
      final port = await _freePort();
      await c.connect(
        host: '127.0.0.1',
        port: port,
        deviceId: _device.id,
        token: _device.token,
        fingerprint: tls.fingerprint,
      );
      await c.reasons
          .firstWhere(
            (_) => reasons.length >= PhoneSessionClient.maxRefusedRounds,
          )
          .timeout(const Duration(seconds: 10));
      await Future<void>.delayed(const Duration(milliseconds: 40));
      reasons.clear();

      // Riprova: un connect nuovo, col conto azzerato.
      await c.connect(
        host: '127.0.0.1',
        port: port,
        deviceId: _device.id,
        token: _device.token,
        fingerprint: tls.fingerprint,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(reasons.first, PhoneSessionClient.refusedReason);
      await sub.cancel();
    });

    test('nessuno risponde all\'indirizzo: chiusi tutti, anche i tentativi '
        'di riserva', () async {
      final c = newClient();
      final ok = await c.connect(
        host: '127.0.0.1',
        port: await _freePort(),
        alternates: [(host: '127.0.0.1', port: port)],
        deviceId: _device.id,
        token: _device.token,
        fingerprint: tls.fingerprint,
      );
      expect(ok, isTrue);
      expect(httpClients, hasLength(2));
      expectAllHttpClientsClosedOnce();
      expect(httpClients.first.closes, [true]);
    });

    test('upgrade riuscito ma nessuna risposta all\'handshake, e i tentativi '
        'interrotti da close(): chiusi tutti', () async {
      final raw = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        tls.context(),
      );
      addTearDown(() => raw.close(force: true));
      raw.listen((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.listen((_) => socket.close());
      });
      final c = newClient();
      final ok = await c.connect(
        host: '127.0.0.1',
        port: raw.port,
        deviceId: _device.id,
        token: _device.token,
        fingerprint: tls.fingerprint,
      );
      expect(ok, isFalse);
      await _settle(300);
      await c.close();
      await _settle(300);
      expect(httpClients.length, greaterThan(1), reason: 'ha riprovato');
      expectAllHttpClientsClosedOnce();
      expect(httpClients.first.closes, [false]);
    });
  });

  group('richieste del desktop', () {
    test('il gestore risponde e il risultato torna al desktop', () async {
      final c = newClient();
      c.requestHandler = (method, params) async => {
        'method': method,
        'params': params,
      };
      await connect(c);
      final answer = await server.request(_device.id, 'phone.info', {'a': 1});
      expect(answer, {
        'method': 'phone.info',
        'params': {'a': 1},
      });
    });

    test('un rifiuto del telefono arriva col suo codice', () async {
      final c = newClient();
      c.requestHandler = (_, _) async =>
          throw const PhoneApiException('notFound', 'File non trovato.');
      await connect(c);
      await expectLater(
        server.request(_device.id, 'phone.read', {}),
        throwsA(
          isA<SessionRequestError>()
              .having((e) => e.code, 'code', 'notFound')
              .having((e) => e.reason, 'reason', 'File non trovato.'),
        ),
      );
    });

    test(
      'un\'eccezione qualunque: internal, e la sessione resta viva',
      () async {
        final c = newClient();
        c.requestHandler = (method, _) async {
          if (method == 'boom') throw StateError('segreto interno');
          return {'ok': true};
        };
        await connect(c);
        await expectLater(
          server.request(_device.id, 'boom', {}),
          throwsA(
            isA<SessionRequestError>()
                .having((e) => e.code, 'code', 'internal')
                .having((e) => e.reason, 'reason', isNot(contains('segreto'))),
          ),
        );
        expect(await server.request(_device.id, 'fine', {}), {'ok': true});
      },
    );

    test('senza gestore ogni richiesta è unknownMethod', () async {
      final c = newClient();
      await connect(c);
      await expectLater(
        server.request(_device.id, 'phone.info', {}),
        throwsA(
          isA<SessionRequestError>().having(
            (e) => e.code,
            'code',
            'unknownMethod',
          ),
        ),
      );
    });

    test('le chiamate del telefono e quelle del desktop convivono', () async {
      final c = newClient();
      c.requestHandler = (_, _) async => {'from': 'phone'};
      await connect(c);
      final both = await Future.wait([
        c.call('projects.list'),
        server.request(_device.id, 'phone.info', {}),
      ]);
      expect(both[0], {'echo': 'projects.list', 'params': <String, Object?>{}});
      expect(both[1], {'from': 'phone'});
    });
  });
}
