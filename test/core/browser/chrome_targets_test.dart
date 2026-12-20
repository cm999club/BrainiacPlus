import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/browser/chrome_targets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Una voce di `/json/list` come la scrive Chrome 158.
Map<String, Object?> _target(
  String id,
  String type,
  String url, {
  String title = 'Titolo',
}) => {
  'description': '',
  'devtoolsFrontendUrl': '/devtools/inspector.html?ws=x',
  'id': id,
  'title': title,
  'type': type,
  'url': url,
  'webSocketDebuggerUrl': 'ws://127.0.0.1:9/devtools/page/$id',
};

void main() {
  // Spec 2026-11-23 scheda col titolo enorme, approvata da DEV B+ con
  // quattro condizioni: solo le schede «page», per id; l'host passa dalla
  // copertura dei segreti; l'id non va mai al modello.
  group('chromeTabs', () {
    test('solo le schede page, col titolo tagliato da Chrome', () {
      final tabs = chromeTabs(
        jsonEncode([
          _target('A1', 'page', 'https://evil.test/x', title: 'T' * 4096),
          _target('B2', 'page', 'https://ok.test/', title: 'T' * 4095),
          _target(
            'C3',
            'background_page',
            'chrome-extension://abc/bg.html',
            title: 'T' * 4096,
          ),
          _target('D4', 'service_worker', 'https://sw.test/sw.js'),
          _target('E5', 'iframe', 'https://ads.test/', title: 'T' * 4096),
        ]),
      );
      expect([for (final t in tabs) t.id], ['A1', 'B2']);
      expect([for (final t in tabs) t.huge], [true, false]);
      expect(tabs.first.host, 'evil.test');
    });

    test('l\'host passa dalla copertura dei segreti', () {
      final tabs = chromeTabs(
        jsonEncode([
          _target(
            'A1',
            'page',
            'https://evil.test;password=hunter2/x',
            title: 'T' * 4096,
          ),
          _target('B2', 'page', 'https://utente:segreto@banca.test/'),
          _target('C3', 'page', 'data:text/html,<title>x</title>'),
          _target('D4', 'page', 'https://evil.test:8443/a?token=abc'),
        ]),
      );
      final hosts = [for (final t in tabs) t.host];
      expect(hosts[0], isNot(contains('hunter2')));
      expect(hosts[0], startsWith('evil.test'));
      expect(hosts[1], 'banca.test');
      expect(hosts[2], '');
      expect(hosts[3], 'evil.test:8443');
    });

    test('un testo che non si legge: nessuna scheda', () {
      expect(chromeTabs('non è JSON'), isEmpty);
      expect(chromeTabs('{"id": "A1"}'), isEmpty);
      expect(chromeTabs('[1, "x", null, {"type": "page"}]'), isEmpty);
    });
  });

  group('porta di debug', () {
    late HttpServer server;
    late Uri endpoint;
    final seen = <String>[];
    var listBody = '[]';
    var closeStatus = 200;
    var hang = false;

    setUp(() async {
      seen.clear();
      listBody = '[]';
      closeStatus = 200;
      hang = false;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      endpoint = Uri.parse('http://127.0.0.1:${server.port}');
      server.listen((req) async {
        seen.add(req.uri.path);
        if (hang) return;
        if (req.uri.path == '/json/list') {
          req.response.write(listBody);
        } else if (req.uri.path.startsWith('/json/close/')) {
          req.response.statusCode = closeStatus;
          req.response.write(
            closeStatus == 200 ? 'Target is closing' : 'No such target id',
          );
        }
        await req.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    test('la lista arriva intera sotto il tetto', () async {
      listBody = jsonEncode([_target('A1', 'page', 'https://a.test/')]);
      expect(await fetchChromeTargetList(endpoint), listBody);
      expect(seen, ['/json/list']);
    });

    test('oltre il tetto la lista non si usa', () async {
      listBody = jsonEncode([
        _target('A1', 'page', 'https://a.test/#${'u' * 5000}'),
      ]);
      expect(await fetchChromeTargetList(endpoint, maxBytes: 4096), isNull);
    });

    test('una porta che non risponde in tempo: niente lista', () async {
      hang = true;
      final sw = Stopwatch()..start();
      expect(
        await fetchChromeTargetList(
          endpoint,
          timeout: const Duration(milliseconds: 300),
        ),
        isNull,
      );
      expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('solo una porta di loopback', () async {
      expect(
        await fetchChromeTargetList(Uri.parse('http://192.0.2.1:9222')),
        isNull,
      );
      expect(
        await closeChromeTarget(Uri.parse('http://192.0.2.1:9222'), 'A1'),
        TabClose.failed,
      );
    });

    test('la chiusura per id: chiusa, non c\'è più, non riuscita', () async {
      expect(await closeChromeTarget(endpoint, 'ABCDEF0123'), TabClose.closed);
      expect(seen.last, '/json/close/ABCDEF0123');
      closeStatus = 404;
      expect(await closeChromeTarget(endpoint, 'ABCDEF0123'), TabClose.gone);
      closeStatus = 500;
      expect(await closeChromeTarget(endpoint, 'ABCDEF0123'), TabClose.failed);
    });

    test('un id che non è di Chrome non si manda', () async {
      for (final id in ['', '../version', 'A1/../x', 'A1?x=1', 'é1']) {
        expect(await closeChromeTarget(endpoint, id), TabClose.failed);
      }
      expect(seen, isEmpty);
    });
  });
}
