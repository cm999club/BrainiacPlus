import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// A chat-completions server that records every request body and answers it
/// the way it was asked, unless a failure is queued: then it answers with
/// that status and error body, oldest first.
class _Server {
  final HttpServer _server;
  final List<Map<String, dynamic>> requests = [];

  /// `(status, body)` for the next requests, consumed in order. Once empty,
  /// every request succeeds.
  final List<(int, String)> failures = [];

  /// Whether an error body goes out in two chunks with a pause between
  /// them, as a socket may deliver it: the client has to read the stream.
  bool chunkedErrors = false;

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
    if (failures.isNotEmpty) {
      final (status, error) = failures.removeAt(0);
      request.response.statusCode = status;
      request.response.headers.contentType = ContentType.json;
      if (chunkedErrors) {
        final half = error.length ~/ 2;
        request.response.write(error.substring(0, half));
        await request.response.flush();
        await Future<void>.delayed(const Duration(milliseconds: 40));
        request.response.write(error.substring(half));
      } else {
        request.response.write(error);
      }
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

const _tool = {
  'type': 'function',
  'function': {
    'name': 'ping',
    'description': 'answers',
    'parameters': {'type': 'object', 'properties': <String, Object>{}},
  },
};

/// llama-server b11081: the slot is 65 536 tokens, the prompt 70 112.
const _llamaOverflow =
    '{"error":{"code":400,"message":"request (70112 tokens) exceeds the '
    'available context size (65536 tokens), try increasing it",'
    '"type":"exceed_context_size_error"}}';

/// DS4, the same overflow in its words.
const _ds4Overflow =
    '{"error":{"message":"Prompt has 70112 tokens, but the configured '
    'context size is 65536 tokens","type":"invalid_request_error"}}';

const _noTools =
    '{"error":{"message":"this model does not support tools",'
    '"type":"invalid_request_error"}}';

const _noThinking =
    '{"error":{"message":"this model does not support thinking",'
    '"type":"invalid_request_error"}}';

/// A 400 that says nothing about what it refused.
const _mute = '{"error":"bad request"}';

const _switches = {'chat_template_kwargs', 'reasoning_effort'};
const _tools = {'tools', 'tool_choice'};
const _all = {..._switches, ..._tools};

/// The parameter keys a request body carried, among those a 400 can blame.
Set<String> carried(Map<String, dynamic> body) => {
  for (final key in _all)
    if (body.containsKey(key)) key,
};

Matcher overflowOf(int prompt, int context) =>
    isA<OllamaContextOverflowException>()
        .having((e) => e.promptTokens, 'promptTokens', prompt)
        .having((e) => e.contextTokens, 'contextTokens', context)
        .having((e) => e.statusCode, 'statusCode', 400);

/// A call that asks a thinking model not to reason, for a server this build
/// does not know (so «Personalizzato») speaking llama-server's dialect: the
/// two switches every engine used to be sent for the old `thinking`
/// argument.
const _off = ModelParams(
  use: ModelUse.chatReply,
  thinking: ThinkingMode.off,
  customDialect: CustomDialect.llamacpp,
);

void main() {
  late _Server server;
  late OllamaService service;

  setUp(() async {
    OllamaService.resetNativeToolSupport();
    OllamaService.resetThinkingSwitchSupport();
    server = await _Server.start();
    service = OllamaService(baseUrl: server.baseUrl, model: 'm');
  });
  tearDown(() async {
    OllamaService.resetNativeToolSupport();
    OllamaService.resetThinkingSwitchSupport();
    await server.stop();
  });

  Future<String> collected(String text) => service.chatCollected(
    [ChatMessage.user(text)],
    tools: [_tool],
    params: _off,
  );

  test('an overflow with thinking switches and tools throws '
      'OllamaContextOverflowException and remembers nothing', () async {
    server.failures.add((400, _llamaOverflow));

    await expectLater(collected('x'), throwsA(overflowOf(70112, 65536)));

    expect(
      server.requests,
      hasLength(1),
      reason: 'an overflow is not retried with a parameter dropped',
    );
    expect(carried(server.requests.single), _all);
    expect(service.supportsNativeTools, isTrue);

    server.requests.clear();
    expect(await collected('y'), 'ok');
    expect(
      carried(server.requests.single),
      _all,
      reason: 'the next request still carries tools and the switches',
    );
  });

  test('an overflow in a streamed request reads the error body', () async {
    server.chunkedErrors = true;
    server.failures.add((400, _ds4Overflow));

    await expectLater(
      service.chatStream([ChatMessage.user('x')], params: _off).join(),
      throwsA(overflowOf(70112, 65536)),
    );
    expect(server.requests, hasLength(1));
  });

  test('«does not support tools» remembers tools as today', () async {
    server.failures.add((400, _noTools));

    expect(await collected('x'), 'ok');

    expect(server.requests, hasLength(2));
    expect(carried(server.requests.first), _all);
    expect(
      carried(server.requests.last),
      _switches,
      reason: 'only the blamed group goes, the switches stay',
    );
    expect(service.supportsNativeTools, isFalse);

    server.requests.clear();
    expect(await collected('y'), 'ok');
    expect(server.requests, hasLength(1), reason: 'no second refusal');
    expect(carried(server.requests.single), _switches);
  });

  // The llama.cpp dialect of a streamed request also carries the server's
  // live counters (`timings_per_token`, `return_progress`): keys of the
  // engine's extensions, a group of their own between the thinking switches
  // and the tools.
  const counters = {'timings_per_token', 'return_progress'};
  Set<String> extensionsOf(Map<String, dynamic> body) => {
    for (final key in counters)
      if (body.containsKey(key)) key,
  };

  test('an anonymous 400 drops thinking, then the engine\'s extensions, then '
      'tools, for this request only', () async {
    server.failures.addAll([(400, _mute), (400, _mute), (400, _mute)]);

    expect(await collected('x'), 'ok');

    expect(server.requests, hasLength(4));
    expect(carried(server.requests[0]), _all);
    expect(extensionsOf(server.requests[0]), counters);
    expect(carried(server.requests[1]), _tools, reason: 'thinking goes first');
    expect(extensionsOf(server.requests[1]), counters);
    expect(carried(server.requests[2]), _tools);
    expect(
      extensionsOf(server.requests[2]),
      isEmpty,
      reason: 'then the extensions',
    );
    expect(carried(server.requests[3]), isEmpty, reason: 'then tools');
    expect(service.supportsNativeTools, isTrue, reason: 'nothing remembered');

    server.requests.clear();
    expect(await collected('y'), 'ok');
    expect(server.requests, hasLength(1));
    expect(
      carried(server.requests.single),
      _all,
      reason: 'the next call sends them again',
    );
  });

  test('an anonymous 400 with nothing left to drop is the original '
      'error', () async {
    server.failures.addAll([
      (400, _mute),
      (400, _mute),
      (400, _mute),
      (400, _mute),
    ]);

    await expectLater(
      collected('x'),
      throwsA(
        isA<OllamaException>()
            .having((e) => e.statusCode, 'statusCode', 400)
            .having(
              (e) => e,
              'type',
              isNot(isA<OllamaContextOverflowException>()),
            ),
      ),
    );
    expect(server.requests, hasLength(4));
    expect(service.supportsNativeTools, isTrue);
  });

  // 2026-11-29, arrusa_studio on Claude Opus 5.5: every refusal showed only
  // Dio's generic text, and the motor's reason was read and thrown away.
  test('a 400 that stays refused says the motor\'s reason', () async {
    const said =
        '{"error":{"message":"fallbacks: Extra inputs are not permitted",'
        '"type":"invalid_request_error"}}';
    server.failures.addAll([for (var i = 0; i < 4; i++) (400, said)]);
    await expectLater(
      collected('x'),
      throwsA(
        isA<OllamaException>()
            .having((e) => e.statusCode, 'statusCode', 400)
            .having(
              (e) => e.message,
              'message',
              'HTTP 400: fallbacks: Extra inputs are not permitted',
            ),
      ),
    );
  });

  test('refusalReasonOf reads the shapes a motor answers with', () {
    expect(refusalReasonOf(r'{"error":{"message":"  a\n b "}}'), 'a b');
    expect(refusalReasonOf('{"error":"bad request"}'), 'bad request');
    expect(refusalReasonOf('{"message":"nope"}'), 'nope');
    expect(refusalReasonOf('plain text'), 'plain text');
    expect(refusalReasonOf('   '), isNull);
    final long = refusalReasonOf('x' * 1000)!;
    expect(long.length, kRefusalReasonChars + 1);
    expect(long, endsWith('…'));
  });

  test('the non-streaming chat classifies the same way', () async {
    Future<String> chat(String text) =>
        service.chat([ChatMessage.user(text)], params: _off);

    // An overflow: thrown as such, nothing remembered.
    server.failures.add((400, _llamaOverflow));
    await expectLater(chat('x'), throwsA(overflowOf(70112, 65536)));
    expect(server.requests, hasLength(1));
    server.requests.clear();
    expect(await chat('y'), 'ok');
    expect(carried(server.requests.single), _switches);

    // A body that names thinking: remembered, as today.
    server.requests.clear();
    server.failures.add((400, _noThinking));
    expect(await chat('x'), 'ok');
    expect(server.requests, hasLength(2));
    expect(carried(server.requests.last), isEmpty);
    server.requests.clear();
    expect(await chat('y'), 'ok');
    expect(server.requests, hasLength(1), reason: 'no second refusal');
    expect(carried(server.requests.single), isEmpty);

    // A mute 400: the switches go for that request only.
    OllamaService.resetThinkingSwitchSupport();
    server.requests.clear();
    server.failures.add((400, _mute));
    expect(await chat('x'), 'ok');
    expect(server.requests, hasLength(2));
    expect(carried(server.requests.last), isEmpty);
    server.requests.clear();
    expect(await chat('y'), 'ok');
    expect(carried(server.requests.single), _switches);
  });
}
