import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:flutter_test/flutter_test.dart';

/// Serves one streamed reply made of [deltas], each the `delta` map of one
/// SSE event, the way llama-server and Ollama send them.
Future<HttpServer> _sseServer(
  List<Map<String, Object?>> deltas, {
  String? finish,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    await request.drain<void>();
    request.response.headers.contentType = ContentType('text', 'event-stream');
    for (final delta in deltas) {
      request.response.write(
        'data: ${jsonEncode({
          'choices': [
            {'delta': delta, 'finish_reason': null},
          ],
        })}\n\n',
      );
    }
    if (finish != null) {
      request.response.write(
        'data: ${jsonEncode({
          'choices': [
            {'delta': {}, 'finish_reason': finish},
          ],
        })}\n\n',
      );
    }
    request.response.write('data: [DONE]\n\n');
    await request.response.close();
  });
  return server;
}

/// Serves one streamed reply per request, in order: `(text, finish)`, the
/// finish chunk left out when [finish] is null — a backend that never says
/// why it stopped. No usage chunk, as llama.cpp by configuration.
Future<HttpServer> _sequenceServer(
  List<({String text, String? finish})> replies,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  var next = 0;
  server.listen((request) async {
    await request.drain<void>();
    final reply = replies[next++ % replies.length];
    request.response.headers.contentType = ContentType('text', 'event-stream');
    request.response.write(
      'data: ${jsonEncode({
        'choices': [
          {
            'delta': {'content': reply.text},
            'finish_reason': null,
          },
        ],
      })}\n\n',
    );
    if (reply.finish != null) {
      request.response.write(
        'data: ${jsonEncode({
          'choices': [
            {'delta': {}, 'finish_reason': reply.finish},
          ],
        })}\n\n',
      );
    }
    request.response.write('data: [DONE]\n\n');
    await request.response.close();
  });
  return server;
}

Future<String> _streamed(List<Map<String, Object?>> deltas) async {
  final server = await _sseServer(deltas);
  addTearDown(() => server.close(force: true));
  final service = OllamaService(baseUrl: 'http://127.0.0.1:${server.port}');
  return service.chatStream([ChatMessage.user('quanto fa 2+2?')]).join();
}

void main() {
  test('reasoning sent in reasoning_content (llama-server, Qwen) reaches '
      'the chat as <think>, and the answer stays clean', () async {
    final text = await _streamed([
      {'role': 'assistant', 'content': null},
      {'reasoning_content': 'Somma '},
      {'reasoning_content': 'semplice.'},
      {'content': 'Fa '},
      {'content': '4.'},
    ]);

    final split = splitReasoning(text);
    expect(split.reasoning, 'Somma semplice.');
    expect(split.answer, 'Fa 4.');
  });

  test('Ollama names the field «reasoning»: same result', () async {
    final text = await _streamed([
      {'reasoning': 'penso'},
      {'content': 'risposta'},
    ]);

    expect(splitReasoning(text).reasoning, 'penso');
    expect(splitReasoning(text).answer, 'risposta');
  });

  test('a stream that ends mid-think still closes the tag', () async {
    final text = await _streamed([
      {'reasoning_content': 'ancora a pensare'},
    ]);

    expect(text, '<think>ancora a pensare</think>');
  });

  test('a model without reasoning streams exactly as before', () async {
    final text = await _streamed([
      {'content': 'ciao '},
      {'content': 'mondo'},
    ]);

    expect(text, 'ciao mondo');
  });

  test('lastFinishReason says when the backend stopped at max_tokens, and '
      'is reset by the next reply', () async {
    final cut = await _sseServer([
      {'content': 'a metà'},
    ], finish: 'length');
    addTearDown(() => cut.close(force: true));
    final whole = await _sseServer([
      {'content': 'intera'},
    ]);
    addTearDown(() => whole.close(force: true));

    final service = OllamaService(baseUrl: 'http://127.0.0.1:${cut.port}');
    await service.chatStream([ChatMessage.user('x')]).join();
    expect(service.lastFinishReason, 'length');

    await service.chatStream([
      ChatMessage.user('x'),
    ], baseUrlOverride: 'http://127.0.0.1:${whole.port}').join();
    expect(service.lastFinishReason, isNull);
  });

  // The agent loop never calls chatStream: chatCollected is its only
  // transport, and it was the one that dropped the backend's word.
  group('chatCollected records why the backend stopped', () {
    test('finish_reason length is lastFinishReason, and a later reply that '
        'says nothing resets it', () async {
      final server = await _sequenceServer([
        (text: 'half a sent', finish: 'length'),
        (text: 'whole', finish: null),
      ]);
      addTearDown(() => server.close(force: true));
      final service = OllamaService(baseUrl: 'http://127.0.0.1:${server.port}');

      expect(
        await service.chatCollected([ChatMessage.user('x')]),
        'half a sent',
      );
      expect(service.lastFinishReason, 'length');

      expect(await service.chatCollected([ChatMessage.user('x')]), 'whole');
      expect(service.lastFinishReason, isNull);
    });

    test('a chat reply that hit its cap does not leave «length» behind for '
        'the agent call that follows on the same client', () async {
      final server = await _sequenceServer([
        (text: 'half a sent', finish: 'length'),
        (text: 'whole', finish: 'stop'),
        (text: 'half a sent', finish: 'length'),
        (text: 'silent', finish: null),
      ]);
      addTearDown(() => server.close(force: true));
      final service = OllamaService(baseUrl: 'http://127.0.0.1:${server.port}');

      // The chat screen streams on the shared client and is cut at its cap.
      await service.chatStream([ChatMessage.user('x')]).join();
      expect(service.lastFinishReason, 'length');
      // The agent call that follows ends with «stop»: that is what it says.
      await service.chatCollected([ChatMessage.user('x')]);
      expect(service.lastFinishReason, 'stop');

      await service.chatStream([ChatMessage.user('x')]).join();
      expect(service.lastFinishReason, 'length');
      // A reply that never says why it stopped: not the chat's «length».
      await service.chatCollected([ChatMessage.user('x')]);
      expect(service.lastFinishReason, isNull);
    });
  });
  // Defect j (rete7 M6/M7, 2026-10-22): a step whose whole token budget went
  // on reasoning read as an «Invalid response format» — a backend problem —
  // when the backend had answered, at length, in a field nobody read.
  group('a reply that is all reasoning is told apart from an empty one', () {
    test('a reply that is all reasoning and stopped at length is '
        'OllamaReasoningExhaustedException', () async {
      final server = await _sseServer([
        {'role': 'assistant', 'content': null},
        {'reasoning_content': 'Prima '},
        {'reasoning_content': 'penso '},
        {'reasoning_content': 'ancora.'},
      ], finish: 'length');
      addTearDown(() => server.close(force: true));
      final service = OllamaService(baseUrl: 'http://127.0.0.1:${server.port}');

      await expectLater(
        service.chatCollected([ChatMessage.user('x')]),
        throwsA(
          isA<OllamaReasoningExhaustedException>().having(
            (e) => e.reasoningChars,
            'reasoningChars',
            'Prima penso ancora.'.length,
          ),
        ),
      );
      expect(service.lastFinishReason, 'length');
    });

    test('it is still an OllamaEmptyReplyException, so a catch written '
        'before it keeps working', () async {
      final server = await _sseServer([
        {'reasoning_content': 'penso'},
      ], finish: 'length');
      addTearDown(() => server.close(force: true));
      final service = OllamaService(baseUrl: 'http://127.0.0.1:${server.port}');

      await expectLater(
        service.chatCollected([ChatMessage.user('x')]),
        throwsA(isA<OllamaEmptyReplyException>()),
      );
    });

    test('Ollama names the field «reasoning»: the same', () async {
      final server = await _sseServer([
        {'reasoning': 'penso'},
      ], finish: 'length');
      addTearDown(() => server.close(force: true));
      final service = OllamaService(baseUrl: 'http://127.0.0.1:${server.port}');

      await expectLater(
        service.chatCollected([ChatMessage.user('x')]),
        throwsA(isA<OllamaReasoningExhaustedException>()),
      );
    });

    test('the reasoning tokens are the completion the backend counted, when '
        'it counted, and nothing came but reasoning', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        await request.drain<void>();
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
        );
        for (final event in [
          {
            'choices': [
              {
                'delta': {'reasoning_content': 'penso'},
                'finish_reason': null,
              },
            ],
          },
          {
            'choices': [
              {'delta': {}, 'finish_reason': 'length'},
            ],
          },
          {
            'choices': [],
            'usage': {'prompt_tokens': 40, 'completion_tokens': 8192},
          },
        ]) {
          request.response.write('data: ${jsonEncode(event)}\n\n');
        }
        request.response.write('data: [DONE]\n\n');
        await request.response.close();
      });
      final service = OllamaService(baseUrl: 'http://127.0.0.1:${server.port}');

      await expectLater(
        service.chatCollected([ChatMessage.user('x')]),
        throwsA(
          isA<OllamaReasoningExhaustedException>().having(
            (e) => e.reasoningTokens,
            'reasoningTokens',
            8192,
          ),
        ),
      );
    });

    test(
      'a reasoning that is a <think> block in the content counts too',
      () async {
        final server = await _sseServer([
          {'content': '<think>ragiono '},
          {'content': 'senza fine'},
        ], finish: 'length');
        addTearDown(() => server.close(force: true));
        final service = OllamaService(
          baseUrl: 'http://127.0.0.1:${server.port}',
        );

        await expectLater(
          service.chatCollected([ChatMessage.user('x')]),
          throwsA(
            isA<OllamaReasoningExhaustedException>().having(
              (e) => e.reasoningChars,
              'reasoningChars',
              'ragiono senza fine'.length,
            ),
          ),
        );
      },
    );

    test('a reply with no reasoning and no text stays '
        'OllamaEmptyReplyException', () async {
      final server = await _sseServer([
        {'role': 'assistant', 'content': null},
      ], finish: 'length');
      addTearDown(() => server.close(force: true));
      final service = OllamaService(baseUrl: 'http://127.0.0.1:${server.port}');

      await expectLater(
        service.chatCollected([ChatMessage.user('x')]),
        throwsA(
          isA<OllamaEmptyReplyException>().having(
            (e) => e is OllamaReasoningExhaustedException,
            'is exhausted',
            isFalse,
          ),
        ),
      );
    });

    test('reasoning the backend ended on its own (stop) is not a budget '
        'problem: it stays an empty reply', () async {
      final server = await _sseServer([
        {'reasoning_content': 'ho pensato e non ho altro'},
      ], finish: 'stop');
      addTearDown(() => server.close(force: true));
      final service = OllamaService(baseUrl: 'http://127.0.0.1:${server.port}');

      await expectLater(
        service.chatCollected([ChatMessage.user('x')]),
        throwsA(
          isA<OllamaEmptyReplyException>().having(
            (e) => e is OllamaReasoningExhaustedException,
            'is exhausted',
            isFalse,
          ),
        ),
      );
    });

    test('reasoning plus a tool call is not exhausted: the call is the '
        'answer', () async {
      final server = await _sseServer([
        {'reasoning_content': 'devo chiamare lo strumento'},
        {
          'tool_calls': [
            {
              'index': 0,
              'id': 'c1',
              'function': {'name': 'ping', 'arguments': '{}'},
            },
          ],
        },
      ], finish: 'length');
      addTearDown(() => server.close(force: true));
      final service = OllamaService(baseUrl: 'http://127.0.0.1:${server.port}');

      final text = await service.chatCollected([ChatMessage.user('x')]);

      expect(text, isEmpty);
      expect(service.lastToolCalls.single.name, 'ping');
    });

    test('reasoning plus an answer is not exhausted either, even cut at '
        'length', () async {
      final server = await _sseServer([
        {'reasoning_content': 'penso'},
        {'content': 'Fa 4'},
      ], finish: 'length');
      addTearDown(() => server.close(force: true));
      final service = OllamaService(baseUrl: 'http://127.0.0.1:${server.port}');

      expect(await service.chatCollected([ChatMessage.user('x')]), 'Fa 4');
      expect(service.lastFinishReason, 'length');
    });

    test('a <think> block that closed and was followed by an answer is '
        'an answer', () async {
      final server = await _sseServer([
        {'content': '<think>penso</think>Fa 4'},
      ], finish: 'length');
      addTearDown(() => server.close(force: true));
      final service = OllamaService(baseUrl: 'http://127.0.0.1:${server.port}');

      expect(
        await service.chatCollected([ChatMessage.user('x')]),
        '<think>penso</think>Fa 4',
      );
    });
  });
}
