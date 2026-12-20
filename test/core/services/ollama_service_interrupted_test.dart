import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/reply_stop_notice.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:flutter_test/flutter_test.dart';

/// A server that streams two words and then ends the way it is told:
/// with `[DONE]`, with a finish_reason only, or by just closing — a backend
/// killed mid-reply.
Future<HttpServer> _server({bool done = false, String? finish}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    await utf8.decoder.bind(request).join();
    request.response.headers.contentType = ContentType('text', 'event-stream');
    final words = ['Ciao', ' mondo'];
    for (var i = 0; i < words.length; i++) {
      final last = i == words.length - 1;
      request.response.write(
        'data: ${jsonEncode({
          'choices': [
            {
              'delta': {'content': words[i]},
              'finish_reason': last ? finish : null,
            },
          ],
        })}\n\n',
      );
    }
    if (done) request.response.write('data: [DONE]\n\n');
    await request.response.close();
  });
  return server;
}

Future<OllamaService> _service({bool done = false, String? finish}) async {
  final server = await _server(done: done, finish: finish);
  addTearDown(() => server.close(force: true));
  return OllamaService(baseUrl: 'http://127.0.0.1:${server.port}');
}

void main() {
  group('chatStream', () {
    test(
      'a stream closed without [DONE] nor finish_reason is interrupted',
      () async {
        final service = await _service();
        final text = await service.chatStream([
          ChatMessage.user('ciao'),
        ]).join();
        expect(text, 'Ciao mondo');
        expect(service.lastFinishReason, 'interrupted');
      },
    );

    test('[DONE] without a finish_reason is a finished reply', () async {
      final service = await _service(done: true);
      await service.chatStream([ChatMessage.user('ciao')]).join();
      expect(service.lastFinishReason, isNull);
    });

    test('a finish_reason without [DONE] is the backend\'s word', () async {
      final service = await _service(finish: 'stop');
      await service.chatStream([ChatMessage.user('ciao')]).join();
      expect(service.lastFinishReason, 'stop');
    });
  });

  group('chatCollected', () {
    test(
      'a stream closed without [DONE] nor finish_reason is interrupted',
      () async {
        final service = await _service();
        final text = await service.chatCollected([ChatMessage.user('ciao')]);
        expect(text, 'Ciao mondo');
        expect(service.lastFinishReason, 'interrupted');
      },
    );

    test('[DONE] with stop stays stop', () async {
      final service = await _service(done: true, finish: 'stop');
      await service.chatCollected([ChatMessage.user('ciao')]);
      expect(service.lastFinishReason, 'stop');
    });
  });

  test('an interrupted reply is cut, and the chat says so', () {
    expect(replyWasCut('interrupted'), isTrue);
    expect(
      replyStopNotice(
        finishReason: 'interrupted',
        params: ModelParams.serverDefaults,
      ),
      contains('interrotta'),
    );
  });
}
