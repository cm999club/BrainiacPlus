import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/research/web_fetch.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a 2xx html response comes back readable', () async {
    final page = await fetchReadable(
      'https://example.com/a',
      get: (_) async => const HttpTextResponse(
        status: 200,
        contentType: 'text/html',
        body:
            '<html><head><title>A</title></head><body><main><p>Hi</p></main></body></html>',
      ),
    );
    expect(page.title, 'A');
    expect(page.text, 'Hi');
  });

  test('a non-2xx response throws with the status code', () async {
    expect(
      () => fetchReadable(
        'https://example.com/missing',
        get: (_) async => const HttpTextResponse(
          status: 404,
          contentType: 'text/html',
          body: 'nope',
        ),
      ),
      throwsA(
        isA<HttpException>().having((e) => e.message, 'message', 'HTTP 404'),
      ),
    );
  });

  test('links resolve against the final url after redirects', () async {
    final page = await fetchReadable(
      'https://example.com/start',
      get: (_) async => HttpTextResponse(
        status: 200,
        contentType: 'text/html',
        body: '<html><body><main><a href="/a">x</a></main></body></html>',
        finalUrl: Uri.parse('https://real.dev/docs/'),
      ),
    );
    expect(page.url, 'https://real.dev/docs/');
    expect(page.text, contains('[x](https://real.dev/a)'));
  });

  group('httpTextGet over loopback', () {
    late HttpServer server;
    late String base;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}';
      server.listen((req) async {
        // A page that stalls: the first goes quiet after its headers and a
        // piece of body, the second never answers at all.
        if (req.uri.path == '/stalls-in-body') {
          req.response.bufferOutput = false;
          req.response.headers.contentType = ContentType.html;
          req.response.write('<html><body><p>start');
          await req.response.flush();
          return;
        }
        if (req.uri.path == '/never-answers') return;
        switch (req.uri.path) {
          case '/start':
            req.response.statusCode = HttpStatus.found;
            req.response.headers.set(HttpHeaders.locationHeader, '/second');
          case '/second':
            req.response.headers.contentType = ContentType.html;
            req.response.write(
              '<html><body><main><p>Second</p></main></body></html>',
            );
          case '/latin':
            req.response.headers.contentType = ContentType(
              'text',
              'html',
              charset: 'iso-8859-1',
            );
            req.response.add(latin1.encode('<p>café</p>'));
          default:
            req.response.statusCode = HttpStatus.notFound;
        }
        await req.response.close();
      });
    });

    tearDown(() => server.close(force: true));

    test('a redirect is followed and the final url is reported', () async {
      final resp = await httpTextGet(Uri.parse('$base/start'));
      expect(resp.status, 200);
      expect(resp.finalUrl, Uri.parse('$base/second'));
      expect(resp.body, contains('Second'));
    });

    test('without a redirect the final url is null', () async {
      final resp = await httpTextGet(Uri.parse('$base/second'));
      expect(resp.finalUrl, isNull);
    });

    test('a page that sends headers and then stalls ends at the deadline, '
        'with a TimeoutException', () async {
      final watch = Stopwatch()..start();
      await expectLater(
        httpTextGet(
          Uri.parse('$base/stalls-in-body'),
          timeout: const Duration(milliseconds: 300),
        ).timeout(
          const Duration(seconds: 10),
          // The test's own net must not look like the deadline it checks.
          onTimeout: () => throw StateError('the deadline never fired'),
        ),
        throwsA(isA<TimeoutException>()),
      );
      // The deadline ended it, not the test's own safety net.
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    });

    test('a server that never answers ends at the same deadline', () async {
      await expectLater(
        httpTextGet(
          Uri.parse('$base/never-answers'),
          timeout: const Duration(milliseconds: 300),
        ).timeout(
          const Duration(seconds: 10),
          // The test's own net must not look like the deadline it checks.
          onTimeout: () => throw StateError('the deadline never fired'),
        ),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('a page that answers within the deadline is not cut', () async {
      final resp = await httpTextGet(
        Uri.parse('$base/second'),
        timeout: const Duration(seconds: 5),
      );
      expect(resp.body, contains('Second'));
    });

    test('a latin1 body is decoded by its declared charset', () async {
      final resp = await httpTextGet(Uri.parse('$base/latin'));
      expect(resp.contentType, 'text/html');
      expect(resp.body, contains('café'));
    });
  });
}
