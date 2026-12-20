import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// One streamed reply ending with a usage chunk, the way llama-server sends
/// it when asked for `stream_options.include_usage`: `choices` empty,
/// `usage` filled and, on llama.cpp, `timings` with the real decode speed.
/// Records the request body so the test can see what was asked.
Future<(HttpServer, List<Map<String, dynamic>>)> _server({
  Map<String, Object?>? usage,
  Map<String, Object?>? timings,
}) async {
  final bodies = <Map<String, dynamic>>[];
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    bodies.add(
      jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>,
    );
    request.response.headers.contentType = ContentType('text', 'event-stream');
    for (final word in ['Ciao', ' mondo']) {
      request.response.write(
        'data: ${jsonEncode({
          'choices': [
            {
              'delta': {'content': word},
              'finish_reason': null,
            },
          ],
        })}\n\n',
      );
    }
    if (usage != null || timings != null) {
      request.response.write(
        'data: ${jsonEncode({'choices': [], 'usage': ?usage, 'timings': ?timings})}\n\n',
      );
    }
    request.response.write('data: [DONE]\n\n');
    await request.response.close();
  });
  return (server, bodies);
}

void main() {
  test('chat streaming asks for usage and exposes it when done', () async {
    final (server, bodies) = await _server(
      usage: {'prompt_tokens': 42, 'completion_tokens': 2},
      timings: {'predicted_per_second': 38.5, 'predicted_n': 2},
    );
    addTearDown(() => server.close(force: true));
    final service = OllamaService(baseUrl: 'http://127.0.0.1:${server.port}');

    final text = await service.chatStream([ChatMessage.user('ciao')]).join();

    expect(text, 'Ciao mondo');
    expect(bodies.single['stream_options'], {'include_usage': true});
    expect(service.lastUsage?.promptTokens, 42);
    expect(service.lastUsage?.completionTokens, 2);
    expect(service.lastUsage?.tokensPerSecond, 38.5);
  });

  test('timings alone still give the speed', () async {
    final (server, _) = await _server(timings: {'predicted_per_second': 20});
    addTearDown(() => server.close(force: true));
    final service = OllamaService(baseUrl: 'http://127.0.0.1:${server.port}');

    await service.chatStream([ChatMessage.user('ciao')]).join();

    expect(service.lastUsage?.tokensPerSecond, 20);
    expect(service.lastUsage?.completionTokens, isNull);
  });

  test('a stream without usage leaves lastUsage null', () async {
    final (server, _) = await _server();
    addTearDown(() => server.close(force: true));
    final service = OllamaService(baseUrl: 'http://127.0.0.1:${server.port}');

    await service.chatStream([ChatMessage.user('ciao')]).join();

    expect(service.lastUsage, isNull);
  });
}
