import 'dart:io';

import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('OllamaService cancellation', () {
    late HttpServer server;
    late OllamaService service;
    final requests = <HttpRequest>[];

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      // Hang every request: never answer, so only cancel can end the call.
      server.listen((req) => requests.add(req));
      service = OllamaService(baseUrl: 'http://127.0.0.1:${server.port}');
    });

    tearDown(() async {
      for (final r in requests) {
        try {
          await r.response.close();
        } catch (_) {}
      }
      requests.clear();
      await server.close(force: true);
    });

    test(
      'cancelToken aborts an in-flight chat with OllamaCancelledException',
      () async {
        final token = CancelToken();
        final future = service.chat([
          ChatMessage.user('hi'),
        ], cancelToken: token);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        token.cancel('user cancelled');
        await expectLater(future, throwsA(isA<OllamaCancelledException>()));
      },
    );

    test('cancellation is not retried on the fallback backend', () async {
      final fallbackHits = <HttpRequest>[];
      final fallback = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      fallback.listen((req) => fallbackHits.add(req));
      addTearDown(() => fallback.close(force: true));

      final svc = OllamaService(
        baseUrl: 'http://127.0.0.1:${server.port}',
        fallbackBaseUrl: 'http://127.0.0.1:${fallback.port}',
      );
      final token = CancelToken();
      final future = svc.chat([ChatMessage.user('hi')], cancelToken: token);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      token.cancel();
      await expectLater(future, throwsA(isA<OllamaCancelledException>()));
      expect(fallbackHits, isEmpty);
    });
  });
}
