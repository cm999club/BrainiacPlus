import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';

/// Minimal OpenAI-compatible fake server for failover integration tests.
///
/// Serves `/v1/models` and `/v1/chat/completions` on a random loopback
/// port; [statusCode] lets a test simulate an alive-but-broken backend.
class _FakeOpenAiServer {
  final HttpServer _server;
  final String reply;
  final int statusCode;
  int chatRequests = 0;

  _FakeOpenAiServer._(this._server, this.reply, this.statusCode) {
    _server.listen(_handle);
  }

  static Future<_FakeOpenAiServer> start({
    String reply = 'ok',
    int statusCode = 200,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return _FakeOpenAiServer._(server, reply, statusCode);
  }

  String get baseUrl => 'http://127.0.0.1:${_server.port}';

  Future<void> _handle(HttpRequest request) async {
    request.response.statusCode = statusCode;
    request.response.headers.contentType = ContentType.json;
    if (request.uri.path == '/v1/chat/completions') {
      chatRequests++;
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {'role': 'assistant', 'content': reply},
            },
          ],
        }),
      );
    } else {
      request.response.write(jsonEncode({'object': 'list', 'data': []}));
    }
    await request.response.close();
  }

  Future<void> stop() => _server.close(force: true);
}

/// A loopback port with nothing listening: connection refused, instantly.
Future<String> _deadEndpoint() async {
  final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = probe.port;
  await probe.close();
  return 'http://127.0.0.1:$port';
}

void main() {
  group('OllamaService failover', () {
    test('chat fails over to the fallback when the primary is down', () async {
      final fallback = await _FakeOpenAiServer.start(reply: 'from-fallback');
      addTearDown(fallback.stop);

      final service = OllamaService(
        baseUrl: await _deadEndpoint(),
        model: 'primary-model',
        fallbackBaseUrl: fallback.baseUrl,
        fallbackModel: 'fallback-model',
      );

      final answer = await service.chat([ChatMessage.user('hi')]);

      expect(answer, 'from-fallback');
      expect(fallback.chatRequests, 1);
      expect(service.lastBackendUrl, fallback.baseUrl);
    });

    test('chat uses the primary when it is up (no failover)', () async {
      final primary = await _FakeOpenAiServer.start(reply: 'from-primary');
      final fallback = await _FakeOpenAiServer.start(reply: 'from-fallback');
      addTearDown(primary.stop);
      addTearDown(fallback.stop);

      final service = OllamaService(
        baseUrl: primary.baseUrl,
        fallbackBaseUrl: fallback.baseUrl,
      );

      final answer = await service.chat([ChatMessage.user('hi')]);

      expect(answer, 'from-primary');
      expect(fallback.chatRequests, 0);
      expect(service.lastBackendUrl, primary.baseUrl);
    });

    test('HTTP errors from a live primary do NOT trigger failover', () async {
      // Alive-but-broken backend: switching would mask the real problem.
      final primary = await _FakeOpenAiServer.start(statusCode: 500);
      final fallback = await _FakeOpenAiServer.start(reply: 'from-fallback');
      addTearDown(primary.stop);
      addTearDown(fallback.stop);

      final service = OllamaService(
        baseUrl: primary.baseUrl,
        fallbackBaseUrl: fallback.baseUrl,
      );

      await expectLater(
        service.chat([ChatMessage.user('hi')]),
        throwsA(isA<OllamaException>()),
      );
      expect(fallback.chatRequests, 0);
    });

    test('chat still fails when both backends are down', () async {
      final service = OllamaService(
        baseUrl: await _deadEndpoint(),
        fallbackBaseUrl: await _deadEndpoint(),
      );

      await expectLater(
        service.chat([ChatMessage.user('hi')]),
        throwsA(isA<OllamaException>()),
      );
    });

    test(
      'isAnyBackendAvailable sees the fallback when primary is down',
      () async {
        final fallback = await _FakeOpenAiServer.start();
        addTearDown(fallback.stop);

        final service = OllamaService(
          baseUrl: await _deadEndpoint(),
          fallbackBaseUrl: fallback.baseUrl,
        );

        expect(await service.isAnyBackendAvailable(), isTrue);
        expect(service.lastBackendUrl, fallback.baseUrl);
        // Primary-only check still reports the truth about the primary.
        expect(await service.isAvailable(), isFalse);
      },
    );

    test('isAnyBackendAvailable is false when everything is down', () async {
      final service = OllamaService(
        baseUrl: await _deadEndpoint(),
        fallbackBaseUrl: await _deadEndpoint(),
      );
      expect(await service.isAnyBackendAvailable(), isFalse);
    });

    test(
      'slow server maps to a helpful timeout message, no failover',
      () async {
        // Accepts the connection but never answers: simulates a heavy local
        // model still computing. Must NOT fail over (server is alive) and the
        // error must explain the local-backend reality, not Dio internals.
        final hang = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => hang.close(force: true));
        final fallback = await _FakeOpenAiServer.start(reply: 'from-fallback');
        addTearDown(fallback.stop);

        final service = OllamaService(
          baseUrl: 'http://127.0.0.1:${hang.port}',
          fallbackBaseUrl: fallback.baseUrl,
          receiveTimeout: const Duration(seconds: 1),
        );

        await expectLater(
          service.chat([ChatMessage.user('hi')]),
          throwsA(
            isA<OllamaException>().having(
              (e) => e.toString(),
              'message',
              contains('did not answer within'),
            ),
          ),
        );
        expect(fallback.chatRequests, 0);
      },
    );
  });
}
