import 'dart:io';

import 'package:brainiac_plus/core/whatsapp/io/openwa_container.dart';
import 'package:brainiac_plus/core/whatsapp/openwa_client.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_link.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'whatsapp_fakes.dart';

void main() {
  late Directory home;
  late FakeOpenWa wa;
  late FakeDocker docker;
  late WhatsappStore store;

  WhatsappLink linkFor() => WhatsappLink(
    container: OpenWaContainerControl(
      runner: docker,
      home: home.path,
      exists: (p) => p == '/usr/bin/docker',
    ),
    store: store,
    clientFor: (key) => OpenWaClient(base: wa.base, apiKey: key),
  );

  setUp(() async {
    home = Directory.systemTemp.createTempSync('bp-wa-link');
    wa = await FakeOpenWa.start();
    docker = FakeDocker(
      inspect: inspectOf(
        running: true,
        composeFile: '${home.path}/ai/compose/whatsapp.yml',
      ),
    );
    store = WhatsappStore(home.path);
    wa.routes['GET /api/health'] = (200, {'status': 'ok'});
  });
  tearDown(() async {
    await wa.close();
    home.deleteSync(recursive: true);
  });

  test('read says what it saw, never a key', () async {
    await store.writeKey(WhatsappStore.adminKeyFile, 'admin-key-1234');
    await store.writeSessionId('s1');
    wa.routes['GET /api/sessions/s1'] = (
      200,
      {
        'id': 's1',
        'name': 'personale',
        'status': 'disconnected',
        'lastError': 'LOGOUT',
      },
    );
    final s = await linkFor().read();
    expect(s.step, WhatsappStep.disconnected);
    final text = s.details.join('\n');
    expect(text, contains('openwa-personale'));
    expect(text, contains('risponde'));
    expect(text, contains('disconnected'));
    expect(text, contains('LOGOUT'));
    expect(text, isNot(contains('admin-key-1234')));
  });

  group('read', () {
    test('no docker binary', () async {
      final link = WhatsappLink(
        container: OpenWaContainerControl(
          runner: docker,
          home: home.path,
          exists: (_) => false,
        ),
        store: store,
        clientFor: (k) => OpenWaClient(base: wa.base, apiKey: k),
      );
      expect((await link.read()).step, WhatsappStep.noDocker);
    });

    test('container never created', () async {
      docker.inspect = null;
      expect((await linkFor().read()).step, WhatsappStep.containerMissing);
    });

    test('a container of another app is never started', () async {
      docker.inspect = inspectOf(
        running: false,
        service: 'openwa',
        composeFile: '/h/OpenWA/docker-compose.dev.yml',
      );
      final link = linkFor();
      expect((await link.read()).step, WhatsappStep.notOurs);
      final r = await link.container.start();
      expect(r.ok, isFalse);
      expect(docker.calls.where((c) => c[1] == 'start'), isEmpty);
    });

    test('stopped, then started with a fixed argv', () async {
      docker.inspect = inspectOf(
        running: false,
        composeFile: '${home.path}/ai/compose/whatsapp.yml',
      );
      final link = linkFor();
      expect((await link.read()).step, WhatsappStep.stopped);
      expect((await link.container.start()).ok, isTrue);
      expect(docker.calls.last, [
        '/usr/bin/docker',
        'start',
        'openwa-personale',
      ]);
    });

    test('running but OpenWA not answering yet', () async {
      wa.routes['GET /api/health'] = (503, null);
      final s = await linkFor().read();
      expect(s.step, WhatsappStep.starting);
      expect(s.moving, isTrue);
    });

    test('no admin key', () async {
      expect((await linkFor().read()).step, WhatsappStep.noAdminKey);
    });

    test('no session yet', () async {
      await store.writeKey(WhatsappStore.adminKeyFile, 'admin-key-1234');
      expect((await linkFor().read()).step, WhatsappStep.notLinked);
    });

    test('a code to scan', () async {
      await store.writeKey(WhatsappStore.adminKeyFile, 'admin-key-1234');
      await store.writeSessionId('s1');
      wa.routes['GET /api/sessions/s1'] = (
        200,
        {'id': 's1', 'name': 'personale', 'status': 'qr_ready'},
      );
      wa.routes['GET /api/sessions/s1/qr'] = (
        200,
        {'qrCode': onePixelPng, 'status': 'qr_ready'},
      );
      final s = await linkFor().read();
      expect(s.step, WhatsappStep.qr);
      expect(s.qr?.pngBytes, isNotNull);
      expect(s.moving, isTrue);
    });

    test('linked, with the number', () async {
      await store.writeKey(WhatsappStore.adminKeyFile, 'admin-key-1234');
      await store.writeSessionId('s1');
      wa.routes['GET /api/sessions/s1'] = (
        200,
        {
          'id': 's1',
          'name': 'personale',
          'status': 'ready',
          'phone': '393331234567',
          'pushName': 'Ucca',
        },
      );
      final s = await linkFor().read();
      expect(s.step, WhatsappStep.ready);
      expect(s.phone, '393331234567');
      expect(s.moving, isFalse);
    });

    test('a session OpenWA forgot is not linked', () async {
      await store.writeKey(WhatsappStore.adminKeyFile, 'admin-key-1234');
      await store.writeSessionId('gone');
      expect((await linkFor().read()).step, WhatsappStep.notLinked);
    });
  });

  group('link', () {
    setUp(() async {
      await store.writeKey(WhatsappStore.adminKeyFile, 'admin-key-1234');
      wa.routes['GET /api/sessions'] = (200, <Object?>[]);
      wa.routes['POST /api/sessions'] = (
        201,
        {'id': 'new', 'name': 'personale', 'status': 'created'},
      );
      wa.routes['POST /api/auth/api-keys'] = (
        201,
        {'id': 'k', 'apiKey': 'made-key-5678'},
      );
      wa.routes['POST /api/sessions/new/start'] = (
        200,
        {'id': 'new', 'name': 'personale', 'status': 'initializing'},
      );
      wa.routes['GET /api/sessions/new'] = (
        200,
        {'id': 'new', 'name': 'personale', 'status': 'created'},
      );
    });

    test('makes the session, two keys limited to it, and starts it', () async {
      await linkFor().link();
      expect(store.readSessionId(), 'new');
      final keyCalls = wa.requests.where((r) => r.path == '/api/auth/api-keys');
      expect(keyCalls.map((r) => (r.body as Map)['role']), [
        'viewer',
        'operator',
      ]);
      for (final r in keyCalls) {
        expect((r.body as Map)['allowedSessions'], ['new']);
        expect((r.body as Map).containsKey('allowedChats'), isFalse);
        expect(r.key, 'admin-key-1234');
      }
      expect(store.readKey(WhatsappStore.viewerKeyFile), 'made-key-5678');
      expect(store.readKey(WhatsappStore.operatorKeyFile), 'made-key-5678');
      expect(wa.requests.last.path, '/api/sessions/new/start');
    });

    test('reuses a session called personale and keys already there', () async {
      wa.routes['GET /api/sessions'] = (
        200,
        [
          {'id': 'old', 'name': 'personale', 'status': 'disconnected'},
        ],
      );
      wa.routes['POST /api/sessions/old/start'] = (
        200,
        {'id': 'old', 'name': 'personale', 'status': 'initializing'},
      );
      wa.routes['GET /api/sessions/old'] = (
        200,
        {'id': 'old', 'name': 'personale', 'status': 'created'},
      );
      await store.writeKey(WhatsappStore.viewerKeyFile, 'v-key-12345');
      await store.writeKey(WhatsappStore.operatorKeyFile, 'o-key-12345');
      await linkFor().link();
      expect(store.readSessionId(), 'old');
      expect(
        wa.requests.where(
          (r) => r.method == 'POST' && r.path == '/api/sessions',
        ),
        isEmpty,
      );
      expect(wa.requests.where((r) => r.path == '/api/auth/api-keys'), isEmpty);
    });

    group('a session the phone dropped (2026-12-14)', () {
      const started = (400, {'message': 'Session is already started'});
      setUp(() async {
        await store.writeSessionId('new');
        await store.writeKey(WhatsappStore.viewerKeyFile, 'v-key-12345');
        await store.writeKey(WhatsappStore.operatorKeyFile, 'o-key-12345');
        wa.routes['POST /api/sessions/new/stop'] = (
          200,
          {'id': 'new', 'name': 'personale', 'status': 'disconnected'},
        );
      });

      test('disconnected: stopped first, then started', () async {
        wa.routes['GET /api/sessions/new'] = (
          200,
          {'id': 'new', 'name': 'personale', 'status': 'disconnected'},
        );
        final steps = <String>[];
        await linkFor().link(onStep: steps.add);
        final posts = [
          for (final r in wa.requests)
            if (r.method == 'POST') r.path,
        ];
        expect(posts, ['/api/sessions/new/stop', '/api/sessions/new/start']);
        expect(steps, contains('POST stop: fermata'));
      });

      test('«already started» gets one stop and one more start', () async {
        wa.queued['POST /api/sessions/new/start'] = [started];
        final steps = <String>[];
        await linkFor().link(onStep: steps.add);
        final posts = [
          for (final r in wa.requests)
            if (r.method == 'POST') r.path,
        ];
        expect(posts, [
          '/api/sessions/new/start',
          '/api/sessions/new/stop',
          '/api/sessions/new/start',
        ]);
        expect(
          steps.any((s) => s.contains('HTTP 400') && s.contains('already')),
          isTrue,
          reason: steps.join('\n'),
        );
      });

      test(
        'refused twice: the error says the request and the answer',
        () async {
          wa.routes['POST /api/sessions/new/start'] = started;
          final steps = <String>[];
          final e = await linkFor()
              .link(onStep: steps.add)
              .then<Object?>((_) => null, onError: (Object e) => e);
          expect(e, isA<OpenWaException>());
          final x = e! as OpenWaException;
          expect(x.debugLine, contains('POST /api/sessions/new/start'));
          expect(x.debugLine, contains('HTTP 400'));
          expect(steps.last, x.debugLine);
        },
      );

      test('a session already on screen is left as it is', () async {
        wa.routes['GET /api/sessions/new'] = (
          200,
          {'id': 'new', 'name': 'personale', 'status': 'qr_ready'},
        );
        await linkFor().link();
        expect(wa.requests.where((r) => r.method == 'POST'), isEmpty);
      });
    });

    test('without the admin key it says so and calls nobody', () async {
      File('${store.dir.path}/admin.key').deleteSync();
      await expectLater(linkFor().link(), throwsA(isA<OpenWaException>()));
      expect(wa.requests, isEmpty);
    });
  });
}
