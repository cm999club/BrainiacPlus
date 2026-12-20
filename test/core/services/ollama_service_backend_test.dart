import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';

/// Minimal OpenAI-compatible fake server (non-streaming), same pattern as
/// `ollama_service_failover_test.dart`.
class _FakeOpenAiServer {
  final HttpServer _server;
  final String reply;
  int chatRequests = 0;
  int modelsRequests = 0;

  _FakeOpenAiServer._(this._server, this.reply) {
    _server.listen(_handle);
  }

  static Future<_FakeOpenAiServer> start({String reply = 'ok'}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return _FakeOpenAiServer._(server, reply);
  }

  String get baseUrl => 'http://127.0.0.1:${_server.port}';

  Future<void> _handle(HttpRequest request) async {
    request.response.statusCode = 200;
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
      modelsRequests++;
      request.response.write(jsonEncode({'object': 'list', 'data': []}));
    }
    await request.response.close();
  }

  Future<void> stop() => _server.close(force: true);
}

/// SSE fake: streams OpenAI chat-completions chunks (`data: {json}\n\n`),
/// optionally spacing them out, appending a `usage` chunk, or stalling
/// forever after the first delta (to trip the per-chunk receive timeout).
class _FakeSseServer {
  final HttpServer _server;
  final List<String> deltas;
  final Map<String, dynamic>? usage;
  final Duration chunkDelay;
  final bool stallAfterFirst;
  int chatRequests = 0;

  _FakeSseServer._(
    this._server,
    this.deltas,
    this.usage,
    this.chunkDelay,
    this.stallAfterFirst,
  ) {
    _server.listen(_handle);
  }

  static Future<_FakeSseServer> start({
    List<String> deltas = const [],
    Map<String, dynamic>? usage,
    Duration chunkDelay = Duration.zero,
    bool stallAfterFirst = false,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return _FakeSseServer._(server, deltas, usage, chunkDelay, stallAfterFirst);
  }

  String get baseUrl => 'http://127.0.0.1:${_server.port}';

  Future<void> _handle(HttpRequest request) async {
    chatRequests++;
    final response = request.response
      ..statusCode = 200
      ..headers.contentType = ContentType('text', 'event-stream')
      ..bufferOutput = false;
    void event(Object payload) {
      response.write(
        'data: ${payload is String ? payload : jsonEncode(payload)}\n\n',
      );
    }

    var sent = 0;
    for (final delta in deltas) {
      if (chunkDelay > Duration.zero) await Future<void>.delayed(chunkDelay);
      event({
        'choices': [
          {
            'delta': {'content': delta},
          },
        ],
      });
      await response.flush();
      sent++;
      if (stallAfterFirst && sent == 1) return; // never close, never send more
    }
    if (usage != null) {
      event({'choices': [], 'usage': usage});
      await response.flush();
    }
    event('[DONE]');
    await response.flush();
    await response.close();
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
  group('OllamaTimeoutException', () {
    test('a receive timeout throws the typed timeout exception', () async {
      // Accepts the connection but never answers.
      final hang = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => hang.close(force: true));

      final service = OllamaService(
        baseUrl: 'http://127.0.0.1:${hang.port}',
        receiveTimeout: const Duration(seconds: 1),
      );

      await expectLater(
        service.chat([ChatMessage.user('hi')]),
        throwsA(
          isA<OllamaTimeoutException>().having(
            (e) => e.toString(),
            'message',
            contains('did not answer within'),
          ),
        ),
      );
    });
  });

  group('onServed', () {
    test('fires with the primary URL on a successful chat', () async {
      final primary = await _FakeOpenAiServer.start(reply: 'hello');
      addTearDown(primary.stop);

      final served = <String>[];
      final service = OllamaService(
        baseUrl: primary.baseUrl,
        onServed: served.add,
      );

      await service.chat([ChatMessage.user('hi')]);

      expect(served, [primary.baseUrl]);
    });

    test('fires with the FALLBACK URL when the primary is down', () async {
      final fallback = await _FakeOpenAiServer.start(reply: 'from-fallback');
      addTearDown(fallback.stop);

      final served = <String>[];
      final service = OllamaService(
        baseUrl: await _deadEndpoint(),
        fallbackBaseUrl: fallback.baseUrl,
        onServed: served.add,
      );

      await service.chat([ChatMessage.user('hi')]);

      expect(served, [fallback.baseUrl]);
    });

    test('a throwing callback never fails the request', () async {
      final primary = await _FakeOpenAiServer.start(reply: 'hello');
      addTearDown(primary.stop);

      final service = OllamaService(
        baseUrl: primary.baseUrl,
        onServed: (_) => throw StateError('listener bug'),
      );

      expect(await service.chat([ChatMessage.user('hi')]), 'hello');
    });

    test('is NOT fired by isAnyBackendAvailable', () async {
      final primary = await _FakeOpenAiServer.start();
      addTearDown(primary.stop);

      final served = <String>[];
      final service = OllamaService(
        baseUrl: primary.baseUrl,
        onServed: served.add,
      );

      await service.isAnyBackendAvailable();

      expect(served, isEmpty);
    });
  });

  group('probe', () {
    test('true for a live backend, per URL', () async {
      final live = await _FakeOpenAiServer.start();
      addTearDown(live.stop);

      // The service's own baseUrl points elsewhere: probe is per-URL.
      final service = OllamaService(baseUrl: await _deadEndpoint());

      expect(await service.probe(live.baseUrl), isTrue);
      expect(live.modelsRequests, 1);
    });

    test('false for a closed port, never throws', () async {
      final service = OllamaService();
      expect(await service.probe(await _deadEndpoint()), isFalse);
    });
  });

  group('chatCollected', () {
    test('accumulates SSE deltas and parses trailing usage', () async {
      final server = await _FakeSseServer.start(
        deltas: ['Hel', 'lo ', 'world'],
        usage: {'prompt_tokens': 11, 'completion_tokens': 7},
      );
      addTearDown(server.stop);

      final served = <String>[];
      final service = OllamaService(
        baseUrl: server.baseUrl,
        onServed: served.add,
      );

      final text = await service.chatCollected([ChatMessage.user('hi')]);

      expect(text, 'Hello world');
      expect(service.lastUsage?.promptTokens, 11);
      expect(service.lastUsage?.completionTokens, 7);
      expect(service.lastBackendUrl, server.baseUrl);
      expect(served, [server.baseUrl]);
    });

    test('lastUsage is null when the backend sends no usage chunk', () async {
      final server = await _FakeSseServer.start(deltas: ['ciao']);
      addTearDown(server.stop);

      final service = OllamaService(baseUrl: server.baseUrl);

      expect(await service.chatCollected([ChatMessage.user('hi')]), 'ciao');
      expect(service.lastUsage, isNull);
    });

    test('survives a generation longer than receiveTimeout as long as '
        'chunks keep arriving (per-chunk timeout)', () async {
      // 3 chunks 1s apart: total ~3s > the 2s receiveTimeout, but each
      // inter-chunk gap stays under 2s.
      final server = await _FakeSseServer.start(
        deltas: ['a', 'b', 'c'],
        chunkDelay: const Duration(seconds: 1),
      );
      addTearDown(server.stop);

      final service = OllamaService(
        baseUrl: server.baseUrl,
        receiveTimeout: const Duration(seconds: 2),
      );

      expect(await service.chatCollected([ChatMessage.user('hi')]), 'abc');
    });

    test('a stalled stream maps to OllamaTimeoutException', () async {
      final server = await _FakeSseServer.start(
        deltas: ['first', 'never-sent'],
        stallAfterFirst: true,
      );
      addTearDown(server.stop);

      final service = OllamaService(
        baseUrl: server.baseUrl,
        receiveTimeout: const Duration(seconds: 1),
      );

      await expectLater(
        service.chatCollected([ChatMessage.user('hi')]),
        throwsA(isA<OllamaTimeoutException>()),
      );
    });

    test('cancel mid-stream throws OllamaCancelledException', () async {
      final server = await _FakeSseServer.start(
        deltas: ['one', 'two', 'three'],
        chunkDelay: const Duration(seconds: 1),
      );
      addTearDown(server.stop);

      final service = OllamaService(baseUrl: server.baseUrl);
      final token = CancelToken();
      Future<void>.delayed(const Duration(milliseconds: 1500), token.cancel);

      await expectLater(
        service.chatCollected([ChatMessage.user('hi')], cancelToken: token),
        throwsA(isA<OllamaCancelledException>()),
      );
    });

    test(
      'an empty stream is an invalid response, not an empty reply',
      () async {
        final server = await _FakeSseServer.start(deltas: const []);
        addTearDown(server.stop);

        final service = OllamaService(baseUrl: server.baseUrl);

        await expectLater(
          service.chatCollected([ChatMessage.user('hi')]),
          throwsA(
            isA<OllamaException>().having(
              (e) => e.toString(),
              'message',
              contains('Invalid response format'),
            ),
          ),
        );
      },
    );

    test('fails over to the fallback at connection time', () async {
      final fallback = await _FakeSseServer.start(deltas: ['from-fallback']);
      addTearDown(fallback.stop);

      final served = <String>[];
      final service = OllamaService(
        baseUrl: await _deadEndpoint(),
        fallbackBaseUrl: fallback.baseUrl,
        onServed: served.add,
      );

      final text = await service.chatCollected([ChatMessage.user('hi')]);

      expect(text, 'from-fallback');
      expect(served, [fallback.baseUrl]);
    });
  });

  group('errors carry what the agent loop needs to recover', () {
    // Il runner decide se aspettare, riprovare o chiedere guardando il tipo
    // e lo stato HTTP: prima aveva solo il testo.
    Future<HttpServer> answering(int status) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        request.response.statusCode = status;
        request.response.write('{"error":"Loading model"}');
        await request.response.close();
      });
      return server;
    }

    test('an HTTP error keeps its status code', () async {
      final server = await answering(503);
      addTearDown(() => server.close(force: true));
      final service = OllamaService(baseUrl: 'http://127.0.0.1:${server.port}');

      await expectLater(
        service.chatCollected([ChatMessage.user('hi')]),
        throwsA(
          isA<OllamaException>().having((e) => e.statusCode, 'status', 503),
        ),
      );
    });

    /// Un server che risponde 404 alla chat e [modelsStatus] a
    /// `/v1/models`, elencando [models]: Ollama con un nome sbagliato.
    /// [noModels]: Ollama appena installato, che elenca `"data": null`.
    Future<HttpServer> notFound({
      int modelsStatus = 200,
      List<String> models = const [],
      bool noModels = false,
    }) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        request.response.headers.contentType = ContentType.json;
        if (request.uri.path == '/v1/models') {
          request.response.statusCode = modelsStatus;
          request.response.write(
            jsonEncode({
              'object': 'list',
              'data': noModels
                  ? null
                  : [
                      for (final m in models) {'id': m},
                    ],
            }),
          );
        } else {
          request.response.statusCode = 404;
          request.response.write('{"error":{"message":"model not found"}}');
        }
        await request.response.close();
      });
      return server;
    }

    test('a 404 for a model the server does not list is a missing model, '
        'named, not a model still loading', () async {
      final server = await notFound(models: ['qwen3:8b', 'llama3:latest']);
      addTearDown(() => server.close(force: true));
      final service = OllamaService(
        baseUrl: 'http://127.0.0.1:${server.port}',
        model: 'qwen3:14b',
      );

      await expectLater(
        service.chatCollected([ChatMessage.user('hi')]),
        throwsA(
          isA<OllamaModelMissingException>()
              .having((e) => e.model, 'model', 'qwen3:14b')
              .having((e) => e.statusCode, 'status', 404)
              .having((e) => e.available, 'available', contains('qwen3:8b')),
        ),
      );
    });

    test('an Ollama with no model at all («"data": null») is a missing '
        'model too, not a model still loading', () async {
      // Com'è davvero: Ollama 0.40 senza modelli scaricati risponde
      // {"object":"list","data":null}, non una lista vuota.
      final server = await notFound(noModels: true);
      addTearDown(() => server.close(force: true));
      final service = OllamaService(
        baseUrl: 'http://127.0.0.1:${server.port}',
        model: 'qwen3:8b',
      );

      await expectLater(
        service.chatCollected([ChatMessage.user('hi')]),
        throwsA(
          isA<OllamaModelMissingException>()
              .having((e) => e.model, 'model', 'qwen3:8b')
              .having((e) => e.available, 'available', isEmpty),
        ),
      );
    });

    test('a 404 for a model the server lists is still «not ready»', () async {
      final server = await notFound(models: ['qwen3:14b']);
      addTearDown(() => server.close(force: true));
      final service = OllamaService(
        baseUrl: 'http://127.0.0.1:${server.port}',
        model: 'qwen3:14b',
      );

      await expectLater(
        service.chatCollected([ChatMessage.user('hi')]),
        throwsA(
          allOf(
            isA<OllamaException>().having((e) => e.statusCode, 'status', 404),
            isNot(isA<OllamaModelMissingException>()),
          ),
        ),
      );
    });

    test('a name without a tag is the «:latest» the server lists', () async {
      final server = await notFound(models: ['llama3:latest']);
      addTearDown(() => server.close(force: true));
      final service = OllamaService(
        baseUrl: 'http://127.0.0.1:${server.port}',
        model: 'llama3',
      );

      await expectLater(
        service.chatCollected([ChatMessage.user('hi')]),
        throwsA(isNot(isA<OllamaModelMissingException>())),
      );
    });

    test(
      'a 404 where /v1/models does not answer is still «not ready»',
      () async {
        final server = await notFound(modelsStatus: 503);
        addTearDown(() => server.close(force: true));
        final service = OllamaService(
          baseUrl: 'http://127.0.0.1:${server.port}',
          model: 'qwen3:14b',
        );

        await expectLater(
          service.chatCollected([ChatMessage.user('hi')]),
          throwsA(
            allOf(
              isA<OllamaException>().having((e) => e.statusCode, 'status', 404),
              isNot(isA<OllamaModelMissingException>()),
            ),
          ),
        );
      },
    );

    test('an empty stream is its own kind of error', () async {
      final server = await _FakeSseServer.start(deltas: const []);
      addTearDown(server.stop);
      final service = OllamaService(baseUrl: server.baseUrl);

      await expectLater(
        service.chatCollected([ChatMessage.user('hi')]),
        throwsA(isA<OllamaEmptyReplyException>()),
      );
    });

    test('a server that is not there is unreachable, not a generic '
        'failure', () async {
      // A port nobody listens on: bind, read the port, close.
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();
      final service = OllamaService(baseUrl: 'http://127.0.0.1:$port');

      await expectLater(
        service.chatCollected([ChatMessage.user('hi')]),
        throwsA(isA<OllamaUnreachableException>()),
      );
    });
  });
}
