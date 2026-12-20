import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// An SSE server that sends one reply as raw bytes, cut wherever the test
/// says — including in the middle of a multi-byte character, which is what
/// TCP does to a real stream whenever it pleases.
Future<HttpServer> _sseServer(List<List<int>> pieces) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    await request.drain<void>();
    request.response.statusCode = 200;
    request.response.headers.contentType = ContentType('text', 'event-stream');
    request.response.bufferOutput = false;
    for (final piece in pieces) {
      request.response.add(piece);
      await request.response.flush();
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    await request.response.close();
  });
  return server;
}

/// `data: {...}\n\n` for one delta, as bytes.
List<int> _event(String delta) => utf8.encode(
  'data: ${jsonEncode({
    'choices': [
      {
        'delta': {'content': delta},
      },
    ],
  })}\n\n',
);

void main() {
  // «perché è così» — the accents are two bytes each in UTF-8.
  const reply = 'perché è così';

  List<List<int>> splitInsideAccent() {
    final bytes = [..._event(reply), ...utf8.encode('data: [DONE]\n\n')];
    // Cut right after the first byte of «é» (0xC3 0xA9).
    final cut = bytes.indexOf(0xC3) + 1;
    return [bytes.sublist(0, cut), bytes.sublist(cut)];
  }

  test('chatStream keeps an accent cut in half by the network', () async {
    final server = await _sseServer(splitInsideAccent());
    addTearDown(() => server.close(force: true));

    final service = OllamaService(baseUrl: 'http://127.0.0.1:${server.port}');
    final text = await service.chatStream([ChatMessage.user('hi')]).join();

    expect(text, reply);
  });

  test('chatCollected keeps an accent cut in half by the network', () async {
    final server = await _sseServer(splitInsideAccent());
    addTearDown(() => server.close(force: true));

    final service = OllamaService(baseUrl: 'http://127.0.0.1:${server.port}');
    final text = await service.chatCollected([ChatMessage.user('hi')]);

    expect(text, reply);
  });
}
