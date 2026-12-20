import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// A loopback OpenAI-style server: [chatStatus] for chat completions, and
/// [models] listed by `/v1/models`.
class _Server {
  final HttpServer _server;
  final int chatStatus;
  final List<String> models;

  _Server._(this._server, this.chatStatus, this.models) {
    _server.listen(_handle);
  }

  static Future<_Server> start({
    int chatStatus = 200,
    List<String> models = const ['m'],
  }) async => _Server._(
    await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    chatStatus,
    models,
  );

  String get baseUrl => 'http://127.0.0.1:${_server.port}';

  Future<void> _handle(HttpRequest request) async {
    await request.drain<void>();
    final res = request.response..headers.contentType = ContentType.json;
    if (request.uri.path == '/v1/chat/completions') {
      res.statusCode = chatStatus;
      res.write(
        chatStatus == 200
            ? jsonEncode({
                'choices': [
                  {
                    'message': {'role': 'assistant', 'content': 'ok'},
                  },
                ],
              })
            : jsonEncode({'error': 'model not found'}),
      );
    } else {
      res.write(
        jsonEncode({
          'object': 'list',
          'data': [
            for (final m in models) {'id': m},
          ],
        }),
      );
    }
    await res.close();
  }

  Future<void> stop() => _server.close(force: true);
}

Future<String> _dead() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = s.port;
  await s.close();
  return 'http://127.0.0.1:$port';
}

void main() {
  // The routing view shows the last hand-over to the reserve and why. The
  // client is the only one who knows: it tried the primary, it saw it fail,
  // it asked the reserve and saw how that went.
  group('onFailover', () {
    test('a dead primary and a reserve that answers: one event, served, '
        'with the reason the primary failed', () async {
      final reserve = await _Server.start();
      addTearDown(reserve.stop);
      final events = <FailoverEvent>[];
      final dead = await _dead();
      final service = OllamaService(
        baseUrl: dead,
        model: 'qwen3.8-27b',
        fallbackBaseUrl: reserve.baseUrl,
        fallbackModel: 'qwen3:32b',
        onFailover: events.add,
      );

      expect(await service.chat([ChatMessage.user('hi')]), 'ok');

      expect(events, hasLength(1));
      final e = events.single;
      expect(e.fromUrl, dead);
      expect(e.fromModel, 'qwen3.8-27b');
      expect(e.toUrl, reserve.baseUrl);
      expect(e.toModel, 'qwen3:32b');
      expect(e.outcome, FailoverOutcome.served);
      expect(e.cause, contains('rifiutata'));
      expect(e.failure, isNull);
    });

    test('the 2026-10-11 case: the reserve lacks the model, the event says '
        'so and the request still fails the same way', () async {
      final reserve = await _Server.start(
        chatStatus: 404,
        models: const ['qwen3:32b'],
      );
      addTearDown(reserve.stop);
      final events = <FailoverEvent>[];
      final service = OllamaService(
        baseUrl: await _dead(),
        model: 'qwen3.8-27b',
        fallbackBaseUrl: reserve.baseUrl,
        fallbackModel: 'bartowski/Mistral-Small-24B-Instruct-2501-GGUF:Q4_K_M',
        onFailover: events.add,
      );

      await expectLater(
        service.chatStream([ChatMessage.user('hi')]).drain<void>(),
        throwsA(isA<OllamaModelMissingException>()),
      );

      expect(events.single.outcome, FailoverOutcome.failed);
      expect(
        events.single.failure,
        contains('non ha il modello bartowski/Mistral-Small'),
      );
    });

    test('no event when the primary answers', () async {
      final primary = await _Server.start();
      final reserve = await _Server.start();
      addTearDown(primary.stop);
      addTearDown(reserve.stop);
      final events = <FailoverEvent>[];
      final service = OllamaService(
        baseUrl: primary.baseUrl,
        fallbackBaseUrl: reserve.baseUrl,
        onFailover: events.add,
      );
      await service.chat([ChatMessage.user('hi')]);
      await service.chatStream([ChatMessage.user('hi')]).drain<void>();
      expect(events, isEmpty);
    });

    test('a listener that throws never fails the request', () async {
      final reserve = await _Server.start();
      addTearDown(reserve.stop);
      final service = OllamaService(
        baseUrl: await _dead(),
        fallbackBaseUrl: reserve.baseUrl,
        onFailover: (_) => throw StateError('listener bug'),
      );
      expect(await service.chat([ChatMessage.user('hi')]), 'ok');
    });
  });

  test('FailoverEvent survives json, and a broken entry reads as null', () {
    final e = FailoverEvent(
      at: DateTime(2026, 10, 11, 17, 24, 33),
      fromUrl: 'http://127.0.0.1:8081',
      fromModel: 'qwen3.8-27b',
      toUrl: 'http://127.0.0.1:11434',
      toModel: 'x',
      cause: 'connessione rifiutata',
      outcome: FailoverOutcome.failed,
      failure: 'non ha il modello x',
    );
    final back = FailoverEvent.tryParse(e.toJson())!;
    expect(back.at, e.at);
    expect(back.toModel, 'x');
    expect(back.outcome, FailoverOutcome.failed);
    expect(back.failure, 'non ha il modello x');
    expect(FailoverEvent.tryParse({'at': 'ieri'}), isNull);
    expect(FailoverEvent.tryParse('nope'), isNull);
  });
}
