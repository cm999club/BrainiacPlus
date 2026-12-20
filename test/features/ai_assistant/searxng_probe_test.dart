import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/research/research_providers.dart';
import 'package:flutter_test/flutter_test.dart';

/// Plain `test()`s on purpose: with a widget binding in the file every
/// HttpClient answers 400 and no connection is made.
void main() {
  group('probeSearxng', () {
    late HttpServer server;
    var status = 200;
    final paths = <String>[];

    setUp(() async {
      status = 200;
      paths.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) {
        paths.add(req.uri.path);
        req.response
          ..statusCode = status
          ..write('OK');
        req.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    test('true on a 200 from /healthz', () async {
      expect(await probeSearxng('http://127.0.0.1:${server.port}'), isTrue);
      expect(paths, ['/healthz']);
    });

    test('a trailing slash does not double up', () async {
      expect(await probeSearxng('http://127.0.0.1:${server.port}/'), isTrue);
      expect(paths, ['/healthz']);
    });

    test('false on any other status', () async {
      status = 500;
      expect(await probeSearxng('http://127.0.0.1:${server.port}'), isFalse);
    });

    test('false when nobody listens', () async {
      final port = server.port;
      await server.close(force: true);
      expect(await probeSearxng('http://127.0.0.1:$port'), isFalse);
    });

    test('an address off this machine is false, and never called', () async {
      expect(await probeSearxng('http://192.0.2.1:8888'), isFalse);
      expect(await probeSearxng('https://example.com'), isFalse);
      expect(await probeSearxng(''), isFalse);
    });
  });
}
