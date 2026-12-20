import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Minimal OpenAI-compatible fake server whose chat responses can carry (or
/// omit) a `usage` map, so tests can drive [OllamaService.lastUsage] both ways.
class _FakeOpenAiServer {
  final HttpServer _server;

  /// Body of the next `usage` field; null omits the key entirely.
  Map<String, dynamic>? usage;

  _FakeOpenAiServer._(this._server) {
    _server.listen(_handle);
  }

  static Future<_FakeOpenAiServer> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return _FakeOpenAiServer._(server);
  }

  String get baseUrl => 'http://127.0.0.1:${_server.port}';

  Future<void> _handle(HttpRequest request) async {
    request.response.statusCode = 200;
    request.response.headers.contentType = ContentType.json;
    request.response.write(
      jsonEncode({
        'choices': [
          {
            'message': {'role': 'assistant', 'content': 'ok'},
          },
        ],
        if (usage != null) 'usage': usage,
      }),
    );
    await request.response.close();
  }

  Future<void> stop() => _server.close(force: true);
}

void main() {
  group('OllamaService usage parsing', () {
    test('chat exposes the response usage via lastUsage', () async {
      final server = await _FakeOpenAiServer.start()
        ..usage = {'prompt_tokens': 12, 'completion_tokens': 34};
      addTearDown(server.stop);

      final service = OllamaService(baseUrl: server.baseUrl);
      await service.chat([ChatMessage.user('hi')]);

      expect(service.lastUsage, isNotNull);
      expect(service.lastUsage!.promptTokens, 12);
      expect(service.lastUsage!.completionTokens, 34);
    });

    test('a response without usage resets lastUsage to null', () async {
      final server = await _FakeOpenAiServer.start()
        ..usage = {'prompt_tokens': 1, 'completion_tokens': 2};
      addTearDown(server.stop);

      final service = OllamaService(baseUrl: server.baseUrl);
      await service.chat([ChatMessage.user('hi')]);
      expect(service.lastUsage, isNotNull);

      // Next call reports no usage — the stale value must not survive.
      server.usage = null;
      await service.chat([ChatMessage.user('again')]);
      expect(service.lastUsage, isNull);
    });

    test(
      'a malformed usage map yields null token counts, never a throw',
      () async {
        final server = await _FakeOpenAiServer.start()
          ..usage = {'prompt_tokens': 'not-a-number'};
        addTearDown(server.stop);

        final service = OllamaService(baseUrl: server.baseUrl);
        await service.chat([ChatMessage.user('hi')]);

        expect(service.lastUsage?.promptTokens, isNull);
        expect(service.lastUsage?.completionTokens, isNull);
      },
    );
  });
}
