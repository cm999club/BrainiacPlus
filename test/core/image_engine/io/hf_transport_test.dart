import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/image_engine/hf_hub.dart';
import 'package:brainiac_plus/core/image_engine/io/hf_transport.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the local server saw of one request.
typedef _Seen = ({
  String method,
  String target,
  Map<String, List<String>> headers,
  String body,
});

/// The `dart:io` transport against a server on 127.0.0.1 (plain http): the
/// transport judges no host, `HfHubClient` does (see `hf_hub_test.dart`).
void main() {
  late HttpServer server;
  late List<_Seen> seen;
  late Map<String, Future<void> Function(HttpResponse response)> routes;

  /// Answers that never finish, let go at the end of each test.
  late Completer<void> hang;

  Uri at(String target) => Uri.parse('http://127.0.0.1:${server.port}$target');

  setUp(() async {
    seen = [];
    routes = {};
    hang = Completer<void>();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final headers = <String, List<String>>{};
      request.headers.forEach((name, values) => headers[name] = values);
      final response = request.response;
      // The client may go first (a refused body, a timeout): the server
      // has nothing left to say then.
      response.done.ignore();
      try {
        seen.add((
          method: request.method,
          target: request.uri.toString(),
          headers: headers,
          body: await utf8.decodeStream(request),
        ));
        final route = routes[request.uri.path];
        if (route == null) {
          response.statusCode = 404;
          response.write('{"error":"nothing here"}');
          await response.close();
          return;
        }
        await route(response);
      } catch (_) {
        // Gone already.
      }
    });
  });

  tearDown(() async {
    if (!hang.isCompleted) hang.complete();
    await server.close(force: true);
  });

  void json(String path, String body, {Map<String, String>? headers}) {
    routes[path] = (response) async {
      headers?.forEach(response.headers.set);
      response.headers.contentType = ContentType.json;
      response.write(body);
      await response.close();
    };
  }

  /// [bytes] of spaces inside `[]`, sent in 64 KB chunks.
  void sized(String path, int bytes) {
    routes[path] = (response) async {
      response.add(utf8.encode('['));
      var left = bytes - 2;
      while (left > 0) {
        final n = left < 65536 ? left : 65536;
        response.add(List.filled(n, 0x20));
        left -= n;
      }
      response.add(utf8.encode(']'));
      await response.close();
    };
  }

  group('hfGet', () {
    test('sends BrainiacPlus, identity and no cookie; reads a 200', () async {
      json('/api/models', '[{"id":"a/b"}]', headers: {'set-cookie': 's=1'});
      final reply = await hfGet(
        at('/api/models?author=a'),
        const Duration(seconds: 5),
      );
      expect(reply.status, 200);
      expect(reply.body, '[{"id":"a/b"}]');
      expect(reply.location, isNull);

      // A second request does not carry the cookie the first was given.
      await hfGet(at('/api/models?author=b'), const Duration(seconds: 5));
      expect(seen, hasLength(2));
      for (final request in seen) {
        expect(request.method, 'GET');
        expect(request.headers['user-agent'], ['BrainiacPlus']);
        expect(request.headers['accept-encoding'], ['identity']);
        expect(request.headers.containsKey('cookie'), isFalse);
        expect(request.headers.containsKey('authorization'), isFalse);
      }
      expect(seen.map((r) => r.target), [
        '/api/models?author=a',
        '/api/models?author=b',
      ]);
    });

    test('a redirect comes back as it is, never followed', () async {
      routes['/old'] = (response) async {
        response.statusCode = 307;
        response.headers.set('location', '/new?x[]=1');
        response.write('Temporary Redirect. Redirecting to /new?x[]=1');
        await response.close();
      };
      json('/new', '{}');
      final reply = await hfGet(at('/old'), const Duration(seconds: 5));
      expect(reply.status, 307);
      expect(reply.location, '/new?x[]=1');
      expect(reply.body, '');
      expect(seen.map((r) => r.target), ['/old']);
    });

    test('another status gives its code, without reading the body', () async {
      final reply = await hfGet(at('/missing'), const Duration(seconds: 5));
      expect(reply.status, 404);
      expect(reply.body, '');
    });

    test('a body of 4 MB is read; one byte more is refused', () async {
      sized('/exact', HfHubClient.maxBodyBytes);
      sized('/over', HfHubClient.maxBodyBytes + 1);
      final exact = await hfGet(at('/exact'), const Duration(seconds: 10));
      expect(exact.body, hasLength(HfHubClient.maxBodyBytes));
      await expectLater(
        hfGet(at('/over'), const Duration(seconds: 10)),
        throwsA(isA<HubBodyTooLarge>()),
      );
    });

    test('a body declared over 4 MB is refused before it is read', () async {
      routes['/declared'] = (response) async {
        response.contentLength = HfHubClient.maxBodyBytes + 1;
        response.add(utf8.encode('['));
        await response.flush();
        // The rest never comes: the transport must not wait for it.
        await hang.future;
      };
      await expectLater(
        hfGet(at('/declared'), const Duration(seconds: 5)),
        throwsA(isA<HubBodyTooLarge>()),
      );
    });

    test('a server that does not answer fails at the timeout', () async {
      routes['/slow'] = (response) => hang.future;
      final started = DateTime.now();
      await expectLater(
        hfGet(at('/slow'), const Duration(milliseconds: 300)),
        throwsA(isA<TimeoutException>()),
      );
      expect(
        DateTime.now().difference(started),
        lessThan(const Duration(seconds: 5)),
      );
    });
  });

  group('hfPostForm', () {
    test('posts the form url-encoded, one field per pair, with the same '
        'headers', () async {
      json('/api/models/a/b/paths-info/c', '[]');
      final reply = await hfPostForm(at('/api/models/a/b/paths-info/c'), [
        ('paths', 'split_files/vae/ae.safetensors'),
        ('paths', 'a b&c=d'),
      ], const Duration(seconds: 5));
      expect(reply.status, 200);
      expect(reply.body, '[]');
      final request = seen.single;
      expect(request.method, 'POST');
      expect(request.target, '/api/models/a/b/paths-info/c');
      expect(
        request.headers['content-type']!.single,
        startsWith('application/x-www-form-urlencoded'),
      );
      expect(
        request.body,
        'paths=split_files%2Fvae%2Fae.safetensors&paths=a+b%26c%3Dd',
      );
      expect(request.headers['user-agent'], ['BrainiacPlus']);
      expect(request.headers['accept-encoding'], ['identity']);
      expect(request.headers.containsKey('cookie'), isFalse);
      expect(request.headers.containsKey('authorization'), isFalse);
    });

    test('a redirect of a POST comes back as it is', () async {
      routes['/old'] = (response) async {
        response.statusCode = 307;
        response.headers.set('location', '/new');
        await response.close();
      };
      final reply = await hfPostForm(at('/old'), [
        ('paths', 'x'),
      ], const Duration(seconds: 5));
      expect(reply.status, 307);
      expect(reply.location, '/new');
      expect(seen.map((r) => r.target), ['/old']);
    });
  });
}
