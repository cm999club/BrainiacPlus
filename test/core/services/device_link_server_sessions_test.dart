import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/audio_handshake.dart';
import 'package:brainiac_plus/core/services/device_link/device_link_protocol.dart';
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
  pairedAt: DateTime(2026, 11, 4),
);
final _tablet = LinkedDevice(
  id: 'aa11bb22',
  name: 'tablet',
  platform: DevicePlatform.android,
  token: 'tablet-token-0123456789-abcdefghijklmnopqrstu',
  pairedAt: DateTime(2026, 11, 4),
);

LinkedDevice _another(String id) => LinkedDevice(
  id: id,
  name: id,
  platform: DevicePlatform.android,
  token: 'token-$id-0123456789-abcdefghijklmnopq',
  pairedAt: DateTime(2026, 11, 4),
);

String _sessionHello(LinkedDevice d) =>
    jsonEncode({'v': 2, 'type': 'session', 'deviceId': d.id, 'token': d.token});

/// Un telefono finto con una sessione dati aperta.
class _Session {
  final WebSocket ws;
  final messages = <Map<String, dynamic>>[];
  int? closeCode;
  final done = Completer<void>();

  late final StreamSubscription<dynamic> sub;

  _Session(this.ws) {
    sub = ws.listen(
      (m) {
        if (m is String) messages.add(jsonDecode(m) as Map<String, dynamic>);
      },
      onDone: () {
        closeCode = ws.closeCode;
        if (!done.isCompleted) done.complete();
      },
    );
  }

  static Future<_Session> open(
    int port,
    LinkIdentity tls,
    LinkedDevice device,
  ) async {
    final session = _Session(await connectPinned(port, tls));
    session.ws.add(_sessionHello(device));
    await _settle();
    return session;
  }

  void send(Object? json) => ws.add(json is String ? json : jsonEncode(json));
}

Future<void> _settle([int ms = 60]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  late LinkIdentity tls;
  late List<LinkedDevice> devices;
  late DeviceLinkServer server;
  late List<(String, String, Map<String, Object?>)> requests;
  late Future<Map<String, Object?>> Function(
    String,
    String,
    Map<String, Object?>,
  )
  handler;

  setUpAll(() async => tls = await testLinkIdentity());

  setUp(() async {
    devices = [_phone, _tablet];
    requests = [];
    handler = (device, method, params) async {
      requests.add((device, method, params));
      return {'echo': method};
    };
    server = DeviceLinkServer(
      bindAddresses: [InternetAddress.loopbackIPv4],
      devices: () => devices,
      invite: () => null,
      onPaired: (_) async {},
      onRequest: (device, method, params) => handler(device, method, params),
      security: tls.context(),
      port: 0,
    );
    await server.open();
  });
  tearDown(() => server.dispose());

  test('una sessione accettata risponde con {"ok":true} e conta', () async {
    final s = await _Session.open(server.boundPort!, tls, _phone);
    expect(s.messages.single, {'ok': true});
    expect(server.sessionCount, 1);
    // L'audio resta libero: la sessione non lo occupa.
    expect(server.isStreaming, isFalse);
    await s.ws.close();
    await _settle();
    expect(server.sessionCount, 0);
  });

  test('la richiesta riceve la risposta con lo stesso id', () async {
    final s = await _Session.open(server.boundPort!, tls, _phone);
    s.send({
      'id': 1,
      'method': 'projects.list',
      'params': {'a': 1},
    });
    await _settle();
    expect(s.messages.last, {
      'id': 1,
      'ok': true,
      'result': {'echo': 'projects.list'},
    });
    expect(requests.single.$1, '7f3a9c1e');
    expect(requests.single.$2, 'projects.list');
    expect(requests.single.$3, {'a': 1});
    await s.ws.close();
  });

  test(
    'un errore di dominio torna come {ok:false} con il suo codice',
    () async {
      handler = (_, _, _) async =>
          throw const SessionRequestError('busy', 'Il Core lavora.');
      final s = await _Session.open(server.boundPort!, tls, _phone);
      s.send({'id': 4, 'method': 'chat.send'});
      await _settle();
      expect(s.messages.last, {
        'id': 4,
        'ok': false,
        'error': 'busy',
        'reason': 'Il Core lavora.',
      });
      await s.ws.close();
    },
  );

  test(
    'un\'eccezione in onRequest: internal, e la sessione resta viva',
    () async {
      handler = (_, method, _) async {
        if (method == 'x') throw StateError('boom');
        return {'ok': 1};
      };
      final s = await _Session.open(server.boundPort!, tls, _phone);
      s.send({'id': 1, 'method': 'x'});
      await _settle();
      expect(s.messages.last, {'id': 1, 'ok': false, 'error': 'internal'});
      s.send({'id': 2, 'method': 'y'});
      await _settle();
      expect(s.messages.last, {
        'id': 2,
        'ok': true,
        'result': {'ok': 1},
      });
      await s.ws.close();
    },
  );

  test('messaggi non JSON o senza id/method sono ignorati', () async {
    final s = await _Session.open(server.boundPort!, tls, _phone);
    final before = s.messages.length;
    s.send('not json');
    s.send({'method': 'x'});
    s.send({'id': 1});
    s.send({'id': 'uno', 'method': 'x'});
    s.send([1, 2]);
    await _settle();
    expect(s.messages.length, before);
    expect(requests, isEmpty);
    expect(server.sessionCount, 1);
    await s.ws.close();
  });

  test('i binari su una sessione sono ignorati: non sono audio', () async {
    server.acceptingAudio = true;
    final frames = <List<int>>[];
    final sub = server.frames.listen(frames.add);
    final s = await _Session.open(server.boundPort!, tls, _phone);
    s.ws.add(List<int>.filled(640, 1));
    await _settle();
    expect(frames, isEmpty);
    expect(server.sessionCount, 1);
    await sub.cancel();
    await s.ws.close();
  });

  test(
    'broadcast arriva a tutte le sessioni, di dispositivi diversi',
    () async {
      final a = await _Session.open(server.boundPort!, tls, _phone);
      final b = await _Session.open(server.boundPort!, tls, _tablet);
      server.broadcast('chat.done', {'project': null, 'sessionId': 's1'});
      await _settle();
      const expected = {
        'event': 'chat.done',
        'data': {'project': null, 'sessionId': 's1'},
      };
      expect(a.messages.last, expected);
      expect(b.messages.last, expected);
      await a.ws.close();
      await b.ws.close();
    },
  );

  test('broadcast senza sessioni è un no-op', () {
    server.broadcast('busy', {'running': true});
    expect(server.sessionCount, 0);
  });

  test(
    'dropDevice chiude le sessioni di quel dispositivo e nessun\'altra',
    () async {
      final a = await _Session.open(server.boundPort!, tls, _phone);
      final b = await _Session.open(server.boundPort!, tls, _tablet);
      await server.dropDevice(_phone.id);
      await a.done.future.timeout(const Duration(seconds: 2));
      expect(a.closeCode, WebSocketStatus.policyViolation);
      expect(server.sessionCount, 1);
      // Nessun evento dopo lo scollegamento.
      server.broadcast('busy', {'running': true});
      await _settle();
      expect(a.messages.where((m) => m['event'] == 'busy'), isEmpty);
      expect(b.messages.last['event'], 'busy');
      await b.ws.close();
    },
  );

  test('una richiesta in volo quando il dispositivo è scollegato non '
      'torna indietro', () async {
    final gate = Completer<Map<String, Object?>>();
    handler = (_, _, _) => gate.future;
    final s = await _Session.open(server.boundPort!, tls, _phone);
    s.send({'id': 1, 'method': 'slow'});
    await _settle();
    await server.dropDevice(_phone.id);
    gate.complete({'late': true});
    await _settle();
    expect(s.messages.where((m) => m.containsKey('id')), isEmpty);
  });

  test('close() chiude tutte le sessioni', () async {
    final a = await _Session.open(server.boundPort!, tls, _phone);
    final b = await _Session.open(server.boundPort!, tls, _tablet);
    await server.close();
    await a.done.future.timeout(const Duration(seconds: 2));
    await b.done.future.timeout(const Duration(seconds: 2));
    expect(server.sessionCount, 0);
  });

  test('il terzo socket di un dispositivo prende il posto del suo più '
      'vecchio, invece di un sessionLimit', () async {
    // Due salti di rete lasciano due sessioni mezze aperte: il telefono
    // che torna si sentiva dire di chiudere l'app sugli altri telefoni.
    final a = await _Session.open(server.boundPort!, tls, _phone);
    final b = await _Session.open(server.boundPort!, tls, _phone);
    final c = await _Session.open(server.boundPort!, tls, _phone);
    expect(a.messages.single, {'ok': true});
    expect(b.messages.single, {'ok': true});
    expect(c.messages.single, {'ok': true});
    await a.done.future.timeout(const Duration(seconds: 2));
    expect(a.closeCode, WebSocketStatus.goingAway);
    expect(server.sessionCount, 2);

    // La sessione nuova lavora: le richieste arrivano.
    c.send({'id': 1, 'method': 'projects.list'});
    await _settle();
    expect(c.messages.last['id'], 1);
    expect(c.messages.last['ok'], isTrue);
    for (final s in [b, c]) {
      await s.ws.close();
    }
  });

  test('il limite totale resta: chi ne aprirebbe una in più non toglie '
      'le sessioni degli altri', () async {
    final third = _another('cc33dd44');
    final fourth = _another('ee55ff66');
    devices = [_phone, _tablet, third, fourth];
    final open = [
      for (final d in [_phone, _phone, _tablet, _tablet, third, third])
        await _Session.open(server.boundPort!, tls, d),
    ];
    expect(server.sessionCount, maxSessionsTotal);
    final extra = await _Session.open(server.boundPort!, tls, fourth);
    expect(
      extra.messages.single['refusal'],
      HandshakeRefusal.sessionLimit.name,
    );
    expect(server.sessionCount, maxSessionsTotal);
    expect(open.where((s) => s.done.isCompleted), isEmpty);
    for (final s in open) {
      await s.ws.close();
    }
  });

  test('token sbagliato: unknownDevice, nessuna sessione', () async {
    final s = _Session(await connectPinned(server.boundPort!, tls));
    s.ws.add(
      jsonEncode({
        'v': 2,
        'type': 'session',
        'deviceId': _phone.id,
        'token': 'x' * 43,
      }),
    );
    await _settle();
    expect(s.messages.single['refusal'], HandshakeRefusal.unknownDevice.name);
    expect(server.sessionCount, 0);
  });

  test('le sessioni non fanno aprire la porta senza consenso', () async {
    // Con un dispositivo collegato la porta c'è; senza, `open` rifiuta.
    await server.close();
    devices = [];
    expect(await server.open(), isFalse);
  });

  test('onRequest assente: ogni richiesta è unknownMethod', () async {
    await server.dispose();
    server = DeviceLinkServer(
      bindAddresses: [InternetAddress.loopbackIPv4],
      devices: () => devices,
      invite: () => null,
      onPaired: (_) async {},
      security: tls.context(),
      port: 0,
    );
    await server.open();
    final s = await _Session.open(server.boundPort!, tls, _phone);
    s.send({'id': 1, 'method': 'x'});
    await _settle();
    expect(s.messages.last['ok'], false);
    expect(s.messages.last['error'], 'unknownMethod');
    await s.ws.close();
  });

  test(
    'sessionChanges avvisa quando una sessione si apre e quando si chiude',
    () async {
      var changes = 0;
      final sub = server.sessionChanges.listen((_) => changes++);
      final s = await _Session.open(server.boundPort!, tls, _phone);
      await _settle();
      expect(changes, 1);
      expect(server.sessionDeviceIds, {_phone.id});

      await s.ws.close();
      await _settle();
      expect(changes, 2);
      expect(server.sessionDeviceIds, isEmpty);

      // dropDevice avvisa una volta sola per sessione chiusa.
      final again = await _Session.open(server.boundPort!, tls, _phone);
      await _settle();
      changes = 0;
      await server.dropDevice(_phone.id);
      await _settle();
      expect(changes, 1);
      await again.ws.close();
      await sub.cancel();
    },
  );

  group('riappaiare lo stesso dispositivo', () {
    const invite = 'ABCD2345';

    setUp(() async {
      await server.dispose();
      server = DeviceLinkServer(
        bindAddresses: [InternetAddress.loopbackIPv4],
        devices: () => devices,
        invite: () => PairingInvite(
          code: invite,
          expiresAt: DateTime.now().add(const Duration(minutes: 5)),
        ),
        // Come le impostazioni: il dispositivo rinnovato sostituisce il
        // vecchio, token compreso.
        onPaired: (d) async =>
            devices = [for (final x in devices) x.id == d.id ? d : x],
        onRequest: (device, method, params) => handler(device, method, params),
        security: tls.context(),
        port: 0,
      );
      await server.open();
    });

    /// Appaia di nuovo [_phone] e, all'arrivo del `paired`, fotografa le
    /// sessioni del server: devono essere già finite quando il telefono
    /// riceve il token nuovo.
    ///
    /// Fotografa anche all'evento [DeviceLinkServer.paired], che parte
    /// subito dopo dropDevice e prima della risposta: lì le sessioni
    /// vecchie sono già fuori solo se dropDevice le toglie prima del suo
    /// primo `await`.
    Future<({Map<String, dynamic> reply, int sessions, Set<String> ids})>
    rePair() async {
      final atPaired = <(int, bool)>[];
      final pairedSub = server.paired.listen(
        (_) => atPaired.add((server.sessionCount, server.isStreaming)),
      );
      final ws = await connectPinned(server.boundPort!, tls);
      final got =
          Completer<
            ({Map<String, dynamic> reply, int sessions, Set<String> ids})
          >();
      ws.listen((m) {
        if (m is! String || got.isCompleted) return;
        got.complete((
          reply: jsonDecode(m) as Map<String, dynamic>,
          sessions: server.sessionCount,
          ids: Set.of(server.sessionDeviceIds),
        ));
      });
      ws.add(
        jsonEncode({
          'v': 2,
          'type': 'pair',
          'invite': invite,
          'device': 'telefono di Genna',
          'platform': 'android',
          'deviceId': _phone.id,
        }),
      );
      final seen = await got.future.timeout(const Duration(seconds: 2));
      await ws.done.timeout(const Duration(seconds: 2));
      await pairedSub.cancel();
      expect(atPaired, [(0, false)]);
      expect(seen.reply['deviceId'], _phone.id);
      expect(seen.reply['token'], isNot(_phone.token));
      return seen;
    }

    /// La sessione col token nuovo riceve una richiesta del desktop e
    /// risponde.
    Future<void> answersRequest(_Session fresh) async {
      final asked = server.request(_phone.id, 'ping', {});
      await _settle();
      final call = fresh.messages.last;
      expect(call['method'], 'ping');
      fresh.send({
        'id': call['id'],
        'ok': true,
        'result': {'pong': 1},
      });
      expect(await asked, {'pong': 1});
    }

    test('chiude le sessioni del token vecchio prima di consegnare quello '
        'nuovo', () async {
      final old = await _Session.open(server.boundPort!, tls, _phone);
      expect(old.messages.single, {'ok': true});

      final seen = await rePair();
      // Quando il telefono legge il token nuovo, il vecchio non vale già più.
      expect(seen.sessions, 0);
      expect(seen.ids, isEmpty);

      await old.done.future.timeout(const Duration(seconds: 2));
      expect(old.closeCode, WebSocketStatus.policyViolation);
      expect(server.sessionDeviceIds, isNot(contains(_phone.id)));
      expect(server.sessionCount, 0);

      // Il token nuovo apre una sessione pulita, e le richieste arrivano lì.
      final renewed = devices.firstWhere((d) => d.id == _phone.id);
      final fresh = await _Session.open(server.boundPort!, tls, renewed);
      expect(fresh.messages.single, {'ok': true});
      expect(server.sessionCount, 1);
      await answersRequest(fresh);
      await fresh.ws.close();
    });

    test('chiude anche il flusso audio del token vecchio, e la sessione '
        'nuova aperta subito dopo resta viva', () async {
      server.acceptingAudio = true;
      final stream = _Session(await connectPinned(server.boundPort!, tls));
      stream.ws.add(
        jsonEncode({
          'v': 2,
          'type': 'stream',
          'deviceId': _phone.id,
          'token': _phone.token,
          'device': 'telefono di Genna',
          'rate': requiredSampleRate,
          'channels': requiredChannels,
          'format': requiredFormat,
        }),
      );
      await _settle();
      expect(server.isStreaming, isTrue);
      final old = await _Session.open(server.boundPort!, tls, _phone);
      expect(old.messages.single, {'ok': true});

      // Il telefono che trasmette non risponde alla chiusura (rete lenta,
      // app sospesa): dropDevice non deve aspettarlo prima di togliere le
      // sessioni, o toglierebbe anche quella nuova.
      stream.sub.pause();

      final seen = await rePair();
      expect(seen.sessions, 0);
      expect(seen.ids, isEmpty);
      expect(server.isStreaming, isFalse);
      expect(server.sessionCount, 0);

      // Subito, senza pause: la sessione col token nuovo si apre e resta.
      final renewed = devices.firstWhere((d) => d.id == _phone.id);
      final fresh = await _Session.open(server.boundPort!, tls, renewed);
      expect(fresh.messages.single, {'ok': true});
      await answersRequest(fresh);
      expect(fresh.done.isCompleted, isFalse);
      expect(server.sessionDeviceIds, {_phone.id});

      await old.done.future.timeout(const Duration(seconds: 2));
      expect(old.closeCode, WebSocketStatus.policyViolation);
      stream.sub.resume();
      await stream.done.future.timeout(const Duration(seconds: 2));
      expect(stream.closeCode, WebSocketStatus.policyViolation);
      await fresh.ws.close();
    });
  });

  group('richieste dal desktop al telefono', () {
    test(
      'request manda {id,method,params} alla sessione e torna il risultato',
      () async {
        final s = await _Session.open(server.boundPort!, tls, _phone);
        final pending = server.request(_phone.id, 'phone.info', {'a': 1});
        await _settle();
        final call = s.messages.last;
        expect(call['method'], 'phone.info');
        expect(call['params'], {'a': 1});
        expect(call['id'], isA<int>());
        s.send(sessionResultFrame(call['id'] as int, {'os': 'android'}));
        expect(await pending, {'os': 'android'});
        await s.ws.close();
      },
    );

    test(
      'due richieste insieme con le risposte invertite: ognuna la sua',
      () async {
        final s = await _Session.open(server.boundPort!, tls, _phone);
        final first = server.request(_phone.id, 'a', {});
        final second = server.request(_phone.id, 'b', {});
        await _settle();
        final calls = s.messages.where((m) => m.containsKey('method')).toList();
        expect(calls, hasLength(2));
        s.send(sessionResultFrame(calls[1]['id'] as int, {'who': 'b'}));
        s.send(sessionResultFrame(calls[0]['id'] as int, {'who': 'a'}));
        expect(await first, {'who': 'a'});
        expect(await second, {'who': 'b'});
        await s.ws.close();
      },
    );

    test('un rifiuto del telefono arriva col suo codice', () async {
      final s = await _Session.open(server.boundPort!, tls, _phone);
      final pending = server.request(_phone.id, 'phone.read', {});
      await _settle();
      s.send(
        sessionErrorFrame(
          s.messages.last['id'] as int,
          'notFound',
          'File non trovato.',
        ),
      );
      await expectLater(
        pending,
        throwsA(
          isA<SessionRequestError>()
              .having((e) => e.code, 'code', 'notFound')
              .having((e) => e.reason, 'reason', 'File non trovato.'),
        ),
      );
      await s.ws.close();
    });

    test('nessuna sessione di quel dispositivo: offline, subito', () async {
      await expectLater(
        server.request(_phone.id, 'phone.info', {}),
        throwsA(
          isA<SessionRequestError>().having((e) => e.code, 'code', 'offline'),
        ),
      );
      final other = await _Session.open(server.boundPort!, tls, _tablet);
      await expectLater(
        server.request(_phone.id, 'phone.info', {}),
        throwsA(
          isA<SessionRequestError>().having((e) => e.code, 'code', 'offline'),
        ),
        reason: 'la sessione di un altro dispositivo non vale',
      );
      await other.ws.close();
    });

    test('senza risposta scade con timeout', () async {
      final s = await _Session.open(server.boundPort!, tls, _phone);
      await expectLater(
        server.request(
          _phone.id,
          'phone.info',
          {},
          timeout: const Duration(milliseconds: 150),
        ),
        throwsA(
          isA<SessionRequestError>().having((e) => e.code, 'code', 'timeout'),
        ),
      );
      await s.ws.close();
    });

    test(
      'la sessione cade con una richiesta in volo: offline, non attesa',
      () async {
        final s = await _Session.open(server.boundPort!, tls, _phone);
        final pending = server.request(_phone.id, 'phone.info', {});
        final failure = expectLater(
          pending,
          throwsA(
            isA<SessionRequestError>().having((e) => e.code, 'code', 'offline'),
          ),
        );
        await _settle();
        await server.dropDevice(_phone.id);
        await failure;
        await s.done.future.timeout(const Duration(seconds: 2));
      },
    );

    test('una risposta con un id che nessuno aspetta si ignora', () async {
      final s = await _Session.open(server.boundPort!, tls, _phone);
      s.send(sessionResultFrame(9999, {'x': 1}));
      await _settle();
      expect(server.sessionCount, 1);
      await s.ws.close();
    });

    test(
      'una richiesta del telefono e una risposta non si confondono',
      () async {
        final s = await _Session.open(server.boundPort!, tls, _phone);
        final pending = server.request(_phone.id, 'phone.info', {});
        await _settle();
        // Il telefono fa una sua richiesta con lo stesso numero d'id.
        final serverId = s.messages.last['id'] as int;
        s.send({'id': serverId, 'method': 'projects.list'});
        await _settle();
        expect(
          s.messages.last['ok'],
          true,
          reason: 'la sua richiesta riceve risposta',
        );
        s.send(sessionResultFrame(serverId, {'os': 'android'}));
        expect(await pending, {'os': 'android'});
        await s.ws.close();
      },
    );
  });
}
