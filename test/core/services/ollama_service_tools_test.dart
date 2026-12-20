import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Fake SSE server that replays a scripted list of chat-completion chunks,
/// and records the request bodies it received so tests can assert on what was
/// (or wasn't) sent.
class _FakeSseServer {
  final HttpServer _server;

  /// Each entry is one `data:` payload, replayed in order.
  List<Map<String, dynamic>> chunks;

  /// When > 0, the next N chat requests answer with this status instead of
  /// streaming — used to simulate a backend that rejects `tools`.
  int failNext = 0;
  int failStatus = 400;

  final List<Map<String, dynamic>> requests = [];

  _FakeSseServer._(this._server, this.chunks) {
    _server.listen(_handle);
  }

  static Future<_FakeSseServer> start(List<Map<String, dynamic>> chunks) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return _FakeSseServer._(server, chunks);
  }

  String get baseUrl => 'http://127.0.0.1:${_server.port}';

  Future<void> _handle(HttpRequest request) async {
    final body = await utf8.decoder.bind(request).join();
    if (body.isNotEmpty) {
      requests.add(jsonDecode(body) as Map<String, dynamic>);
    }

    if (failNext > 0) {
      failNext--;
      request.response.statusCode = failStatus;
      request.response.write('{"error":"tools not supported"}');
      await request.response.close();
      return;
    }

    request.response.statusCode = 200;
    request.response.headers.set('content-type', 'text/event-stream');
    for (final chunk in chunks) {
      request.response.write('data: ${jsonEncode(chunk)}\n\n');
    }
    request.response.write('data: [DONE]\n\n');
    await request.response.close();
  }

  Future<void> stop() => _server.close(force: true);
}

/// One SSE chunk carrying a delta.
Map<String, dynamic> _delta(Map<String, dynamic> delta) => {
  'choices': [
    {'delta': delta, 'index': 0},
  ],
};

/// One `tool_calls` delta fragment.
Map<String, dynamic> _toolDelta(
  int index, {
  String? id,
  String? name,
  String? args,
}) => _delta({
  'tool_calls': [
    {
      'index': index,
      'id': ?id,
      if (name != null || args != null)
        'function': {'name': ?name, 'arguments': ?args},
    },
  ],
});

const _writeFileTool = {
  'type': 'function',
  'function': {
    'name': 'write_file',
    'description': 'Write a file',
    'parameters': {
      'type': 'object',
      'properties': {
        'path': {'type': 'string'},
      },
    },
  },
};

void main() {
  setUp(OllamaService.resetNativeToolSupport);
  tearDown(OllamaService.resetNativeToolSupport);

  group('native tool calls', () {
    test('a tool-call-only reply succeeds with EMPTY text', () async {
      // The load-bearing case: before this feature, empty text was an
      // "invalid response" — which is exactly what a native tool call looks
      // like. If this regresses, the feature fails when it works.
      final server = await _FakeSseServer.start([
        _toolDelta(0, id: 'call_1', name: 'write_file'),
        _toolDelta(0, args: '{"path":"a.txt","content":"hi"}'),
      ]);
      addTearDown(server.stop);
      final service = OllamaService(baseUrl: server.baseUrl, model: 'm');

      final text = await service.chatCollected(
        [ChatMessage.user('write a file')],
        tools: const [_writeFileTool],
      );

      expect(text, isEmpty);
      expect(service.lastToolCalls, hasLength(1));
      expect(service.lastToolCalls.single.name, 'write_file');
      expect(service.lastToolCalls.single.id, 'call_1');
      expect(
        service.lastToolCalls.single.arguments,
        '{"path":"a.txt","content":"hi"}',
      );
    });

    test(
      'arguments fragmented across deltas are reassembled in order',
      () async {
        final server = await _FakeSseServer.start([
          _toolDelta(0, id: 'c1', name: 'run'),
          _toolDelta(0, args: '{"comm'),
          _toolDelta(0, args: 'and":"ls '),
          _toolDelta(0, args: '-la"}'),
        ]);
        addTearDown(server.stop);
        final service = OllamaService(baseUrl: server.baseUrl, model: 'm');

        await service.chatCollected(
          [ChatMessage.user('list files')],
          tools: const [_writeFileTool],
        );

        expect(service.lastToolCalls.single.arguments, '{"command":"ls -la"}');
      },
    );

    test('text and tool calls in the same reply are both kept', () async {
      final server = await _FakeSseServer.start([
        _delta({'content': 'Let me check that. '}),
        _toolDelta(0, id: 'c1', name: 'read_file'),
        _toolDelta(0, args: '{"path":"x"}'),
      ]);
      addTearDown(server.stop);
      final service = OllamaService(baseUrl: server.baseUrl, model: 'm');

      final text = await service.chatCollected(
        [ChatMessage.user('read x')],
        tools: const [_writeFileTool],
      );

      expect(text, 'Let me check that. ');
      expect(service.lastToolCalls.single.name, 'read_file');
    });

    test(
      'several tool calls come back sorted by index, gaps and all',
      () async {
        final server = await _FakeSseServer.start([
          // Deliberately out of order, with a gap at index 1.
          _toolDelta(2, id: 'c2', name: 'search', args: '{"query":"b"}'),
          _toolDelta(0, id: 'c0', name: 'fetch', args: '{"url":"a"}'),
        ]);
        addTearDown(server.stop);
        final service = OllamaService(baseUrl: server.baseUrl, model: 'm');

        await service.chatCollected(
          [ChatMessage.user('go')],
          tools: const [_writeFileTool],
        );

        expect(service.lastToolCalls.map((c) => c.name).toList(), [
          'fetch',
          'search',
        ]);
      },
    );

    test('a tool call the model never named is dropped', () async {
      final server = await _FakeSseServer.start([
        _delta({'content': 'hello'}),
        _toolDelta(0, id: 'orphan', args: '{"path":"x"}'), // no name
      ]);
      addTearDown(server.stop);
      final service = OllamaService(baseUrl: server.baseUrl, model: 'm');

      await service.chatCollected(
        [ChatMessage.user('hi')],
        tools: const [_writeFileTool],
      );

      expect(service.lastToolCalls, isEmpty);
    });

    test('a plain text reply reports no tool calls', () async {
      final server = await _FakeSseServer.start([
        _delta({'content': 'just prose'}),
      ]);
      addTearDown(server.stop);
      final service = OllamaService(baseUrl: server.baseUrl, model: 'm');

      final text = await service.chatCollected([ChatMessage.user('hi')]);

      expect(text, 'just prose');
      expect(service.lastToolCalls, isEmpty);
    });

    test(
      'a stream with neither text nor tool calls is still invalid',
      () async {
        final server = await _FakeSseServer.start([]);
        addTearDown(server.stop);
        final service = OllamaService(baseUrl: server.baseUrl, model: 'm');

        expect(
          () => service.chatCollected([ChatMessage.user('hi')]),
          throwsA(isA<OllamaException>()),
        );
      },
    );

    test('lastToolCalls is reset per call, never carried over', () async {
      final server = await _FakeSseServer.start([
        _toolDelta(0, id: 'c1', name: 'done', args: '{"summary":"ok"}'),
      ]);
      addTearDown(server.stop);
      final service = OllamaService(baseUrl: server.baseUrl, model: 'm');

      await service.chatCollected(
        [ChatMessage.user('go')],
        tools: const [_writeFileTool],
      );
      expect(service.lastToolCalls, hasLength(1));

      server.chunks = [
        _delta({'content': 'plain'}),
      ];
      await service.chatCollected([ChatMessage.user('again')]);

      expect(service.lastToolCalls, isEmpty);
    });
  });

  group('backends without native tool calling', () {
    test('a 400 while sending tools retries once WITHOUT them', () async {
      final server = await _FakeSseServer.start([
        _delta({'content': 'answered anyway'}),
      ]);
      addTearDown(server.stop);
      server.failNext = 1;
      final service = OllamaService(baseUrl: server.baseUrl, model: 'm');

      final text = await service.chatCollected(
        [ChatMessage.user('go')],
        tools: const [_writeFileTool],
      );

      // The run survives the rejection instead of failing.
      expect(text, 'answered anyway');
      expect(server.requests, hasLength(2));
      expect(server.requests.first.containsKey('tools'), isTrue);
      expect(server.requests.last.containsKey('tools'), isFalse);
    });

    test(
      'the rejection is remembered — later calls send no tools at all',
      () async {
        final server = await _FakeSseServer.start([
          _delta({'content': 'ok'}),
        ]);
        addTearDown(server.stop);
        server.failNext = 1;
        final service = OllamaService(baseUrl: server.baseUrl, model: 'm');

        await service.chatCollected(
          [ChatMessage.user('one')],
          tools: const [_writeFileTool],
        );
        expect(service.supportsNativeTools, isFalse);

        server.requests.clear();
        await service.chatCollected(
          [ChatMessage.user('two')],
          tools: const [_writeFileTool],
        );

        // One request, no retry, no tools — the memo paid for itself.
        expect(server.requests, hasLength(1));
        expect(server.requests.single.containsKey('tools'), isFalse);
      },
    );

    test('a 500 is a server fault, not a capability signal', () async {
      final server = await _FakeSseServer.start([
        _delta({'content': 'unused'}),
      ]);
      addTearDown(server.stop);
      server.failNext = 1;
      server.failStatus = 500;
      final service = OllamaService(baseUrl: server.baseUrl, model: 'm');

      await expectLater(
        service.chatCollected(
          [ChatMessage.user('go')],
          tools: const [_writeFileTool],
        ),
        throwsA(isA<OllamaException>()),
      );
      // Native tools stay enabled: a 500 must not silently downgrade the
      // client for the rest of the session.
      expect(service.supportsNativeTools, isTrue);
    });

    test('no tools requested: the body never carries a tools key', () async {
      final server = await _FakeSseServer.start([
        _delta({'content': 'hi'}),
      ]);
      addTearDown(server.stop);
      final service = OllamaService(baseUrl: server.baseUrl, model: 'm');

      await service.chatCollected([ChatMessage.user('hi')]);

      expect(server.requests.single.containsKey('tools'), isFalse);
    });
  });
}
