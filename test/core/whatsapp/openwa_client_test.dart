import 'package:brainiac_plus/core/whatsapp/openwa_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'whatsapp_fakes.dart';

void main() {
  group('refusalFor', () {
    test('only plain http on 127.0.0.1 with a port', () {
      expect(OpenWaClient.refusalFor(kWhatsappBaseUrl), isNull);
      expect(
        OpenWaClient.refusalFor(Uri.parse('https://127.0.0.1:2790')),
        isNotNull,
      );
      expect(
        OpenWaClient.refusalFor(Uri.parse('http://localhost:2790')),
        isNotNull,
      );
      expect(
        OpenWaClient.refusalFor(Uri.parse('http://10.0.0.123:2785')),
        isNotNull,
      );
      expect(OpenWaClient.refusalFor(Uri.parse('http://127.0.0.1')), isNotNull);
      expect(
        OpenWaClient.refusalFor(Uri.parse('http://u:p@127.0.0.1:2790')),
        isNotNull,
      );
    });

    test('a client for another host is never built', () {
      expect(
        () => OpenWaClient(
          base: Uri.parse('http://192.168.1.2:2790'),
          apiKey: 'k',
        ),
        throwsArgumentError,
      );
    });

    test('the personal OpenWA is not another app\'s port', () {
      expect(kWhatsappBaseUrl.port, 2790);
      expect(kWhatsappBaseUrl.port, isNot(2785));
    });
  });

  group('against a fake OpenWA', () {
    late FakeOpenWa wa;
    late OpenWaClient client;

    setUp(() async {
      wa = await FakeOpenWa.start();
      client = OpenWaClient(base: wa.base, apiKey: 'secret-key-1234');
    });
    tearDown(() async {
      client.close();
      await wa.close();
    });

    test('health needs no key and reads status ok', () async {
      wa.routes['GET /api/health'] = (200, {'status': 'ok'});
      expect(await client.healthy(), isTrue);
      expect(wa.requests.single.key, isNull);
    });

    test('health is false when OpenWA is off or says otherwise', () async {
      wa.routes['GET /api/health'] = (503, {'status': 'down'});
      expect(await client.healthy(), isFalse);
    });

    test('the key goes in X-API-Key, never in the URL', () async {
      wa.routes['GET /api/sessions'] = (200, <Object?>[]);
      await client.listSessions();
      final r = wa.requests.single;
      expect(r.key, 'secret-key-1234');
      expect(r.path, isNot(contains('secret')));
    });

    test('sessions are read with their status', () async {
      wa.routes['GET /api/sessions'] = (
        200,
        [
          {'id': 's1', 'name': 'personale', 'status': 'qr_ready'},
          {'id': 's2', 'name': 'x', 'status': 'ready', 'phone': '39333'},
          {'nope': true},
        ],
      );
      final list = await client.listSessions();
      expect(list.map((s) => s.id), ['s1', 's2']);
      expect(list.first.status, WaSessionStatus.qrReady);
      expect(list.last.phone, '39333');
    });

    test('create, start and qr', () async {
      wa.routes['POST /api/sessions'] = (
        201,
        {'id': 'abc', 'name': 'personale', 'status': 'created'},
      );
      wa.routes['POST /api/sessions/abc/start'] = (
        200,
        {'id': 'abc', 'name': 'personale', 'status': 'initializing'},
      );
      wa.routes['GET /api/sessions/abc/qr'] = (
        200,
        {'qrCode': onePixelPng, 'status': 'qr_ready'},
      );
      final s = await client.createSession('personale');
      expect(wa.requests.last.body, {'name': 'personale'});
      expect(
        (await client.startSession(s.id)).status,
        WaSessionStatus.initializing,
      );
      final qr = await client.qr(s.id);
      expect(qr.status, WaSessionStatus.qrReady);
      expect(qr.pngBytes, isNotNull);
    });

    test('a key is made for one session', () async {
      wa.routes['POST /api/auth/api-keys'] = (
        201,
        {'id': 'k1', 'apiKey': 'new-key-value'},
      );
      final k = await client.createApiKey(
        name: 'brainiacplus-lettura',
        role: 'viewer',
        allowedSessions: ['abc'],
      );
      expect(k.apiKey, 'new-key-value');
      expect(wa.requests.single.body, {
        'name': 'brainiacplus-lettura',
        'role': 'viewer',
        'allowedSessions': ['abc'],
      });
    });

    test('a refused key is said plainly, with the status', () async {
      wa.routes['GET /api/sessions'] = (401, {'message': 'Invalid API key'});
      await expectLater(
        client.listSessions(),
        throwsA(
          isA<OpenWaException>()
              .having((e) => e.statusCode, 'status', 401)
              .having((e) => e.message, 'message', contains('chiave')),
        ),
      );
    });

    test('a redirect is never followed', () async {
      wa.routes['GET /api/sessions'] = (302, null);
      await expectLater(client.listSessions(), throwsA(isA<OpenWaException>()));
      expect(wa.requests, hasLength(1));
    });

    test('an answer too big is dropped', () async {
      wa.routes['GET /api/sessions'] = (
        200,
        '"${'x' * (OpenWaClient.maxBodyBytes + 10)}"',
      );
      await expectLater(
        client.listSessions(),
        throwsA(
          isA<OpenWaException>().having(
            (e) => e.message,
            'message',
            contains('grande'),
          ),
        ),
      );
    });
  });

  test('OpenWA off is a plain message', () async {
    final client = OpenWaClient(
      base: Uri.parse('http://127.0.0.1:1'),
      apiKey: 'k',
    );
    addTearDown(client.close);
    await expectLater(
      client.listSessions(),
      throwsA(
        isA<OpenWaException>().having(
          (e) => e.message,
          'message',
          contains('non è acceso'),
        ),
      ),
    );
  });

  test('a code that is not a base64 PNG has no bytes', () {
    expect(
      const WaQr(
        dataUrl: 'data:image/svg+xml,<svg/>',
        status: WaSessionStatus.qrReady,
      ).pngBytes,
      isNull,
    );
  });
}
