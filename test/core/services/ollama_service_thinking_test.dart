import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// A chat-completions server that records every request body and answers it
/// the way it was asked: an SSE stream for `stream: true`, one JSON object
/// otherwise. [failNext] requests are answered with [failStatus] instead.
class _Server {
  final HttpServer _server;
  final List<Map<String, dynamic>> requests = [];
  int failNext = 0;
  int failStatus = 400;

  _Server._(this._server) {
    _server.listen(_handle);
  }

  static Future<_Server> start() async =>
      _Server._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  String get baseUrl => 'http://127.0.0.1:${_server.port}';

  Future<void> _handle(HttpRequest request) async {
    final body =
        jsonDecode(await utf8.decoder.bind(request).join())
            as Map<String, dynamic>;
    requests.add(body);
    if (failNext > 0) {
      failNext--;
      request.response.statusCode = failStatus;
      // A refusal that names the switch: a 400 that said nothing would be
      // dropped for that request only, not remembered.
      request.response.write(
        '{"error":{"message":"Unrecognized request argument supplied: '
        'chat_template_kwargs"}}',
      );
      await request.response.close();
      return;
    }
    if (body['stream'] == true) {
      request.response.headers.set('content-type', 'text/event-stream');
      request.response.write(
        'data: ${jsonEncode({
          'choices': [
            {
              'delta': {'content': 'ok'},
            },
          ],
        })}\n\n',
      );
      request.response.write('data: [DONE]\n\n');
    } else {
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {'role': 'assistant', 'content': 'ok'},
            },
          ],
        }),
      );
    }
    await request.response.close();
  }

  Future<void> stop() => _server.close(force: true);
}

/// The two switches, as llama-server (Qwen and GLM templates) and Ollama's
/// OpenAI route read them: measured live on 2026-10-20, Ollama's `/v1`
/// ignores `think` and honours `reasoning_effort`, llama-server ignores both
/// and honours `chat_template_kwargs`, and neither rejects the other's key.
const _off = {
  'chat_template_kwargs': {'enable_thinking': false},
  'reasoning_effort': 'none',
};

/// A call that asks a thinking model not to reason, and one that asks it to,
/// for a server this build does not know (so «Personalizzato»), speaking
/// llama-server's dialect: the same two switches every engine used to be
/// sent for the old `thinking` argument.
const _askOff = ModelParams(
  use: ModelUse.chatReply,
  thinking: ThinkingMode.off,
  customDialect: CustomDialect.llamacpp,
);
const _askOn = ModelParams(
  use: ModelUse.chatReply,
  thinking: ThinkingMode.on,
  customDialect: CustomDialect.llamacpp,
);

void main() {
  late _Server server;
  late OllamaService service;

  setUp(() async {
    OllamaService.resetThinkingSwitchSupport();
    server = await _Server.start();
    service = OllamaService(baseUrl: server.baseUrl, model: 'm');
  });
  tearDown(() async {
    OllamaService.resetThinkingSwitchSupport();
    await server.stop();
  });

  Map<String, dynamic> switches(Map<String, dynamic> body) => {
    for (final key in ['chat_template_kwargs', 'reasoning_effort', 'think'])
      if (body.containsKey(key)) key: body[key],
  };

  group('params: _askOff asks every backend not to reason', () {
    test('chatStream', () async {
      final text = await service.chatStream([
        ChatMessage.user('x'),
      ], params: _askOff).join();
      expect(text, 'ok');
      expect(switches(server.requests.single), _off);
    });

    test('chat', () async {
      expect(
        await service.chat([ChatMessage.user('x')], params: _askOff),
        'ok',
      );
      expect(switches(server.requests.single), _off);
    });

    test('chatCollected', () async {
      expect(
        await service.chatCollected([ChatMessage.user('x')], params: _askOff),
        'ok',
      );
      expect(switches(server.requests.single), _off);
    });
  });

  test('no thinking given leaves the backend its default: no switch at '
      'all', () async {
    await service.chatStream([ChatMessage.user('x')]).join();
    await service.chat([ChatMessage.user('x')]);
    await service.chatCollected([ChatMessage.user('x')]);
    expect(server.requests, hasLength(3));
    for (final body in server.requests) {
      expect(switches(body), isEmpty);
    }
  });

  test('params: _askOn turns llama-server\'s switch on and leaves Ollama its '
      'default', () async {
    await service.chatStream([ChatMessage.user('x')], params: _askOn).join();
    expect(switches(server.requests.single), {
      'chat_template_kwargs': {'enable_thinking': true},
    });
  });

  group('a backend that refuses the switches', () {
    test('a 400 with them is asked once more without them, and that is '
        'remembered', () async {
      server.failNext = 1;
      final text = await service.chatStream([
        ChatMessage.user('x'),
      ], params: _askOff).join();
      expect(text, 'ok');
      expect(server.requests, hasLength(2));
      expect(switches(server.requests.first), _off);
      expect(switches(server.requests.last), isEmpty);

      server.requests.clear();
      await service.chat([ChatMessage.user('y')], params: _askOff);
      expect(server.requests, hasLength(1), reason: 'no second refusal');
      expect(switches(server.requests.single), isEmpty);
    });

    test('the same holds for chat', () async {
      server.failNext = 1;
      expect(
        await service.chat([ChatMessage.user('x')], params: _askOff),
        'ok',
      );
      expect(server.requests, hasLength(2));
      expect(switches(server.requests.last), isEmpty);
    });

    test('a 500 is a server fault: an error, the switches kept', () async {
      server.failNext = 1;
      server.failStatus = 500;
      await expectLater(
        service.chatStream([ChatMessage.user('x')], params: _askOff).join(),
        throwsA(isA<OllamaException>()),
      );
      server.requests.clear();
      await service.chatStream([ChatMessage.user('x')], params: _askOff).join();
      expect(switches(server.requests.single), _off);
    });
  });
}
