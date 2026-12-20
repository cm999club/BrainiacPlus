import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart'
    show buildOllamaChat;
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart'
    show AgentTurn;
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// A chat-completions server on a random loopback port that records every
/// request body and answers it the way it was asked: the scripted [chunks]
/// as an SSE stream for `stream: true`, [body] as one JSON object
/// otherwise. [status] other than 200 refuses every request. [holdAfter]
/// pauses the stream after that many chunks (0: before any byte) until
/// [hold] completes — the way a slow engine looks to the client.
class _Server {
  final HttpServer _server;
  final List<Map<String, dynamic>> requests = [];
  List<Map<String, Object?>> chunks = const [];
  Map<String, Object?> body = const {};
  int status = 200;
  Completer<void>? hold;
  int holdAfter = 0;

  _Server._(this._server) {
    _server.listen(_handle);
  }

  static Future<_Server> start() async =>
      _Server._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  String get baseUrl => 'http://127.0.0.1:${_server.port}';

  Future<void> _handle(HttpRequest request) async {
    final raw = await utf8.decoder.bind(request).join();
    requests.add(
      raw.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(raw) as Map<String, dynamic>,
    );
    final response = request.response;
    try {
      if (status != 200) {
        response.statusCode = status;
        response.write('{"error":{"message":"server fault"}}');
        await response.close();
        return;
      }
      if (requests.last['stream'] == true) {
        response.headers.set('content-type', 'text/event-stream');
        // Dart buffers small writes until close(): with buffering a held
        // stream would never deliver its first chunk.
        response.bufferOutput = false;
        if (hold != null && holdAfter == 0) await hold!.future;
        for (var i = 0; i < chunks.length; i++) {
          response.write('data: ${jsonEncode(chunks[i])}\n\n');
          await response.flush();
          if (hold != null && i + 1 == holdAfter) await hold!.future;
        }
        response.write('data: [DONE]\n\n');
      } else {
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode(body));
      }
      await response.close();
    } catch (_) {
      // A cancelled client closes the socket under the server: not a fault.
    }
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

Map<String, Object?> _chunk(Map<String, Object?> delta, {String? finish}) => {
  'choices': [
    {'index': 0, 'delta': delta, 'finish_reason': finish},
  ],
};

Map<String, Object?> _text(String s) => _chunk({'content': s});
Map<String, Object?> _thought(String s) => _chunk({'reasoning_content': s});
Map<String, Object?> _tool({
  required int index,
  String? id,
  String? name,
  String? args,
}) => _chunk({
  'tool_calls': [
    {
      'index': index,
      'id': ?id,
      'type': 'function',
      'function': {'name': ?name, 'arguments': ?args},
    },
  ],
});

/// The trailing chunk llama-server sends for `include_usage`: `choices`
/// empty, `usage` and — on llama.cpp — `timings`.
Map<String, Object?> _usageChunk({
  int? prompt,
  int? completion,
  double? rate,
  int? predicted,
  int? promptN,
  int? cacheN,
  double? promptRate,
}) => {
  'choices': const [],
  if (prompt != null || completion != null)
    'usage': {'prompt_tokens': ?prompt, 'completion_tokens': ?completion},
  if (rate != null ||
      predicted != null ||
      promptN != null ||
      cacheN != null ||
      promptRate != null)
    'timings': {
      'predicted_per_second': ?rate,
      'predicted_n': ?predicted,
      'prompt_n': ?promptN,
      'cache_n': ?cacheN,
      'prompt_per_second': ?promptRate,
    },
};

final _messages = [ChatMessage.user('quanto fa 2+2?')];

/// Every snapshot the meter publishes, in order. The meter is built with
/// `frame: Duration.zero`, so each event publishes at once.
List<InferenceActivitySnapshot> _record(InferenceActivity a) {
  final seen = <InferenceActivitySnapshot>[];
  void listener() => seen.add(a.value);
  a.addListener(listener);
  addTearDown(() => a.removeListener(listener));
  return seen;
}

Set<InferencePhase> _phasesSeen(List<InferenceActivitySnapshot> seen) => {
  for (final s in seen)
    for (final call in s.open) call.phase,
};

void main() {
  late _Server server;
  late InferenceActivity activity;
  late OllamaService service;

  setUp(() async {
    OllamaService.resetNativeToolSupport();
    OllamaService.resetThinkingSwitchSupport();
    server = await _Server.start();
    activity = InferenceActivity(frame: Duration.zero);
    service = OllamaService(
      baseUrl: server.baseUrl,
      model: 'qwen',
      activity: activity,
    );
  });
  tearDown(() async {
    final hold = server.hold;
    if (hold != null && !hold.isCompleted) hold.complete();
    await server.stop();
    OllamaService.resetNativeToolSupport();
    OllamaService.resetThinkingSwitchSupport();
  });

  group('chatStream', () {
    test('pensiero, testo e usage → fasi, token esatti alla fine, velocità '
        'finale dai timings; il testo emesso è identico a oggi', () async {
      server.chunks = [
        _chunk({'role': 'assistant', 'content': null}),
        _thought('Somma '),
        _thought('semplice.'),
        _text('Fa '),
        _text('4.'),
        _chunk({}, finish: 'stop'),
        _usageChunk(prompt: 42, completion: 7, rate: 38.5, predicted: 7),
      ];
      final seen = _record(activity);
      final scope = InferenceScope(ScopeKind.chat, owner: 'ctl');

      final text = await scope.bind(service.chatStream(_messages)).join();

      expect(text, '<think>Somma semplice.</think>Fa 4.');
      expect(_phasesSeen(seen), {
        InferencePhase.reading,
        InferencePhase.thinking,
        InferencePhase.writing,
      });
      final call = activity.callOf(scope)!;
      expect(call.end, CallEnd.ok);
      expect(call.scope, same(scope));
      expect(call.outputTokens, 7);
      expect(call.outputExact, isTrue);
      expect(call.promptTokens, 42);
      expect(call.finalTokensPerSecond, 38.5);
      expect(call.finalRateFromServer, isTrue);
      expect(call.finishReason, 'stop');
      expect(call.reasoningTail, 'Somma semplice.');
      expect(call.streaming, isTrue);
      expect(call.backendUrl, server.baseUrl);
      expect(call.model, 'qwen');
      expect(activity.value.open, isEmpty);
      expect(activity.value.lastCompleted?.id, call.id);
      // The service's own fields are untouched by the meter.
      expect(service.lastUsage?.promptTokens, 42);
      expect(service.lastUsage?.completionTokens, 7);
      expect(service.lastUsage?.tokensPerSecond, 38.5);
      expect(service.lastFinishReason, 'stop');
    });

    test('il chunk col solo role non chiude il prefill', () async {
      server.chunks = [
        _chunk({'role': 'assistant', 'content': null}),
        _text('ok'),
      ];
      final seen = _record(activity);

      await service.chatStream(_messages).join();

      final afterRole = seen.firstWhere(
        (s) =>
            s.open.isNotEmpty && s.open.single.phase != InferencePhase.reading,
      );
      // Up to the first real token every published call is still reading.
      final before = seen.takeWhile((s) => !identical(s, afterRole));
      expect(before, isNotEmpty);
      for (final s in before) {
        for (final call in s.open) {
          expect(call.phase, InferencePhase.reading);
          expect(call.firstTokenAt, isNull);
        }
      }
    });

    test('un chunk di soli timings dopo quello dell\'usage tiene '
        'completion_tokens (Usage.mergedOver)', () async {
      server.chunks = [
        _text('Ciao'),
        _usageChunk(prompt: 5, completion: 1),
        _usageChunk(rate: 20, predicted: 1, promptN: 3, cacheN: 2),
      ];

      await service.chatStream(_messages).join();

      final usage = service.lastUsage!;
      expect(usage.promptTokens, 5);
      expect(usage.completionTokens, 1);
      expect(usage.tokensPerSecond, 20);
      expect(usage.predicted, 1);
      expect(usage.promptProcessed, 3);
      expect(usage.promptCached, 2);
    });
  });

  group('chatCollected', () {
    test('il pensiero arriva alla coda e non al testo; strumenti → calling '
        'e nomi; finish_reason registrato', () async {
      server.chunks = [
        _thought('Penso '),
        _thought('bene.'),
        _text('Risposta'),
        _tool(index: 0, id: 'c1', name: 'write_file', args: '{"path":'),
        _tool(index: 0, args: '"a.txt"}'),
        _chunk({}, finish: 'tool_calls'),
        _usageChunk(prompt: 30, completion: 12),
      ];
      final seen = _record(activity);
      final scope = InferenceScope(ScopeKind.task, owner: 'ctl');

      final text = await scope.run(() => service.chatCollected(_messages));

      expect(text, 'Risposta');
      expect(_phasesSeen(seen), {
        InferencePhase.reading,
        InferencePhase.thinking,
        InferencePhase.writing,
        InferencePhase.calling,
      });
      final call = activity.callOf(scope)!;
      expect(call.scope, same(scope));
      expect(call.end, CallEnd.ok);
      expect(call.reasoningTail, 'Penso bene.');
      expect(call.toolNames, ['write_file']);
      expect(call.finishReason, 'tool_calls');
      expect(call.outputTokens, 12);
      expect(call.outputExact, isTrue);
      expect(call.promptTokens, 30);
      // The service still returns exactly what it returned before.
      expect(service.lastToolCalls.single.name, 'write_file');
      expect(service.lastToolCalls.single.arguments, '{"path":"a.txt"}');
      expect(service.lastUsage?.completionTokens, 12);
    });

    test('un chunk di soli timings dopo l\'usage tiene completion_tokens '
        'anche qui', () async {
      server.chunks = [
        _text('ok'),
        _usageChunk(prompt: 5, completion: 1),
        _usageChunk(rate: 20, predicted: 1),
      ];

      await service.chatCollected(_messages);

      expect(service.lastUsage?.completionTokens, 1);
      expect(service.lastUsage?.tokensPerSecond, 20);
    });

    test('una risposta vuota → error', () async {
      server.chunks = [
        _chunk({'role': 'assistant', 'content': null}),
      ];
      final scope = InferenceScope(ScopeKind.task);

      await expectLater(
        scope.run(() => service.chatCollected(_messages)),
        throwsA(isA<OllamaEmptyReplyException>()),
      );

      expect(activity.callOf(scope)!.end, CallEnd.error);
      expect(activity.value.open, isEmpty);
      expect(activity.value.lastCompleted, isNull);
    });
  });

  group('chat (non in streaming)', () {
    test('una chiamata streaming: false, onResponse con usage; coi timings '
        'diventa lastCompleted', () async {
      server.body = {
        'choices': [
          {
            'message': {'role': 'assistant', 'content': 'quattro'},
            'finish_reason': 'stop',
          },
        ],
        'usage': {'prompt_tokens': 10, 'completion_tokens': 40},
        'timings': {'predicted_per_second': 30.0, 'predicted_n': 40},
      };
      final seen = _record(activity);
      final scope = InferenceScope(ScopeKind.chat, owner: 'ctl');

      final text = await scope.run(() => service.chat(_messages));

      expect(text, 'quattro');
      final call = activity.callOf(scope)!;
      expect(call.streaming, isFalse);
      expect(call.end, CallEnd.ok);
      expect(call.outputTokens, 40);
      expect(call.outputExact, isTrue);
      expect(call.promptTokens, 10);
      expect(call.finishReason, 'stop');
      expect(call.finalTokensPerSecond, 30);
      expect(call.finalRateFromServer, isTrue);
      expect(activity.totalsOf(scope)!.calls, 1);
      expect(activity.value.lastCompleted?.id, call.id);
      // No live number for a call without a stream (D11).
      for (final s in seen) {
        for (final open in s.open) {
          expect(open.tokensPerSecond, isNull);
        }
      }
      expect(service.lastUsage?.completionTokens, 40);
    });

    test('senza timings non diventa lastCompleted', () async {
      server.body = {
        'choices': [
          {
            'message': {'role': 'assistant', 'content': 'quattro'},
          },
        ],
        'usage': {'prompt_tokens': 10, 'completion_tokens': 40},
      };
      final scope = InferenceScope(ScopeKind.chat);

      await scope.run(() => service.chat(_messages));

      final call = activity.callOf(scope)!;
      expect(call.end, CallEnd.ok);
      expect(call.outputTokens, 40);
      expect(call.finalTokensPerSecond, isNull);
      expect(activity.value.lastCompleted, isNull);
    });
  });

  group('esito', () {
    test('chi ascolta esce con break → cancelled, non error', () async {
      // «Ferma» breaks at the next chunk while more are buffered: the
      // generator runs its `finally` at the next `yield`, without an
      // exception. (A generator parked on a network await is not resumed
      // by a cancel: that is the CancelToken's job, tested below.)
      server.chunks = [_text('a'), _text('b'), _text('c')];
      final scope = InferenceScope(ScopeKind.chat, owner: 'ctl');

      final got = <String>[];
      await for (final piece in scope.bind(service.chatStream(_messages))) {
        got.add(piece);
        break;
      }

      expect(got, ['a']);
      final call = activity.callOf(scope)!;
      expect(call.end, CallEnd.cancelled);
      expect(activity.value.open, isEmpty);
    });

    test('CancelToken → cancelled', () async {
      server.chunks = [_text('a')];
      server.hold = Completer<void>(); // nothing before the cancel
      final token = CancelToken();
      final scope = InferenceScope(ScopeKind.chat);

      final future = scope
          .bind(service.chatStream(_messages, cancelToken: token))
          .join();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      token.cancel();
      await expectLater(future, throwsA(isA<OllamaCancelledException>()));

      expect(activity.callOf(scope)!.end, CallEnd.cancelled);
      expect(activity.value.open, isEmpty);
    });

    test('un 500 → error, e lastCompleted resta quella di prima', () async {
      server.chunks = [_text('prima'), _usageChunk(completion: 1, rate: 12)];
      final first = InferenceScope(ScopeKind.chat);
      await first.bind(service.chatStream(_messages)).join();
      final firstId = activity.callOf(first)!.id;
      expect(activity.value.lastCompleted?.id, firstId);

      server.status = 500;
      final scope = InferenceScope(ScopeKind.task);
      await expectLater(
        scope.run(() => service.chatCollected(_messages)),
        throwsA(isA<OllamaException>()),
      );

      expect(activity.callOf(scope)!.end, CallEnd.error);
      expect(activity.value.lastCompleted?.id, firstId);
      expect(activity.value.open, isEmpty);
    });

    test('un 500 su chatStream → error', () async {
      server.status = 500;
      final scope = InferenceScope(ScopeKind.chat);

      await expectLater(
        scope.bind(service.chatStream(_messages)).join(),
        throwsA(isA<OllamaException>()),
      );

      expect(activity.callOf(scope)!.end, CallEnd.error);
      expect(activity.value.open, isEmpty);
    });

    test('un 500 su chat → error', () async {
      server.status = 500;
      final scope = InferenceScope(ScopeKind.chat);

      await expectLater(
        scope.run(() => service.chat(_messages)),
        throwsA(isA<OllamaException>()),
      );

      expect(activity.callOf(scope)!.end, CallEnd.error);
      expect(activity.value.open, isEmpty);
    });
  });

  group('riserva', () {
    test('primario rifiutato → una chiamata, servedBy sulla riserva, '
        'reserve (chat)', () async {
      server.body = {
        'choices': [
          {
            'message': {'role': 'assistant', 'content': 'dalla riserva'},
          },
        ],
      };
      final reserve = OllamaService(
        baseUrl: await _deadEndpoint(),
        model: 'primary-model',
        fallbackBaseUrl: server.baseUrl,
        fallbackModel: 'fallback-model',
        activity: activity,
      );
      final scope = InferenceScope(ScopeKind.chat);

      final text = await scope.run(() => reserve.chat(_messages));

      expect(text, 'dalla riserva');
      expect(activity.totalsOf(scope)!.calls, 1);
      final call = activity.callOf(scope)!;
      expect(call.reserve, isTrue);
      expect(call.backendUrl, server.baseUrl);
      expect(call.model, 'fallback-model');
      expect(call.end, CallEnd.ok);
    });

    test('lo stesso in streaming', () async {
      server.chunks = [_text('dalla riserva')];
      final reserve = OllamaService(
        baseUrl: await _deadEndpoint(),
        model: 'primary-model',
        fallbackBaseUrl: server.baseUrl,
        fallbackModel: 'fallback-model',
        activity: activity,
      );
      final scope = InferenceScope(ScopeKind.chat);

      final text = await scope.bind(reserve.chatStream(_messages)).join();

      expect(text, 'dalla riserva');
      expect(activity.totalsOf(scope)!.calls, 1);
      final call = activity.callOf(scope)!;
      expect(call.reserve, isTrue);
      expect(call.backendUrl, server.baseUrl);
      expect(call.model, 'fallback-model');
    });

    test('senza riserva la chiamata non è «riserva»', () async {
      server.chunks = [_text('ok')];
      final scope = InferenceScope(ScopeKind.chat);

      await scope.bind(service.chatStream(_messages)).join();

      expect(activity.callOf(scope)!.reserve, isFalse);
    });
  });

  group('ambiti', () {
    test('scope.bind(chatStream) attribuisce; fuori dall\'ambito la '
        'chiamata non ha ambito', () async {
      server.chunks = [_text('ok')];
      final seen = _record(activity);

      await service.chatStream(_messages).join();
      expect(seen.where((s) => s.open.isNotEmpty), isNotEmpty);
      for (final s in seen) {
        for (final call in s.open) {
          expect(call.scope, isNull);
        }
      }

      final scope = InferenceScope(ScopeKind.chat, owner: 'ctl');
      await scope.bind(service.chatStream(_messages)).join();
      expect(activity.callOf(scope)!.scope, same(scope));
      expect(activity.totalsOf(scope)!.calls, 1);
    });

    test('scope.run(chatCollected) attribuisce', () async {
      server.chunks = [_text('ok')];
      final scope = InferenceScope(ScopeKind.task, owner: 'ctl');

      await scope.run(() => service.chatCollected(_messages));

      expect(activity.callOf(scope)!.scope, same(scope));
      expect(activity.totalsOf(scope)!.calls, 1);
    });

    test('buildOllamaChat dentro scope.run attribuisce (il percorso '
        'dell\'agente)', () async {
      server.chunks = [_text('ok'), _usageChunk(prompt: 8, completion: 1)];
      final scope = InferenceScope(ScopeKind.task, owner: 'ctl');
      final chat = buildOllamaChat(
        service,
        params: () => ModelParams.serverDefaults,
        withTools: false,
      );

      final reply = await scope.run(
        () => chat([const AgentTurn('user', 'ciao')]),
      );

      expect(reply.text, 'ok');
      expect(reply.completionTokens, 1);
      final call = activity.callOf(scope)!;
      expect(call.scope, same(scope));
      expect(call.end, CallEnd.ok);
      expect(activity.totalsOf(scope)!.calls, 1);
    });

    test('ownOpen vede la chiamata aperta di questo controller', () async {
      server.chunks = [_text('a'), _text('b')];
      server.hold = Completer<void>();
      server.holdAfter = 1;
      final owner = Object();
      final scope = InferenceScope(ScopeKind.chat, owner: owner);
      final seen = _record(activity);

      final stream = scope.bind(service.chatStream(_messages));
      final first = Completer<void>();
      final done = stream.listen((_) {
        if (!first.isCompleted) first.complete();
      }).asFuture<void>();
      await first.future;

      expect(activity.value.ownOpen(owner), isNotNull);
      expect(activity.value.ownOpen(Object()), isNull);
      expect(seen.last.ownOpen(owner)?.scope, same(scope));
      server.hold!.complete();
      await done;
      expect(activity.value.ownOpen(owner), isNull);
    });
  });

  group('T6: llama-server conta i token dal vivo', () {
    OllamaService live({String? liveTimingsBaseUrl}) => OllamaService(
      baseUrl: server.baseUrl,
      model: 'qwen',
      liveTimingsBaseUrl: liveTimingsBaseUrl ?? server.baseUrl,
      activity: activity,
    );

    test('le due chiavi vanno nel corpo solo quando l\'url del tentativo è '
        'liveTimingsBaseUrl', () async {
      server.chunks = [_text('ok')];
      final service = live();

      await service.chatStream(_messages).join();
      await service.chatCollected(_messages);

      expect(server.requests, hasLength(2));
      for (final body in server.requests) {
        expect(body['timings_per_token'], isTrue);
        expect(body['return_progress'], isTrue);
      }
    });

    test('col default (la porta del preset llamacpp) un altro url non le '
        'riceve', () async {
      server.chunks = [_text('ok')];

      await service.chatStream(_messages).join();
      await service.chatCollected(_messages);

      expect(service.liveTimingsBaseUrl, LocalAiPresets.llamacppBaseUrl);
      expect(server.requests, hasLength(2));
      for (final body in server.requests) {
        expect(body.containsKey('timings_per_token'), isFalse);
        expect(body.containsKey('return_progress'), isFalse);
      }
    });

    test('mai alla riserva su un altro url', () async {
      server.chunks = [_text('dalla riserva')];
      final dead = await _deadEndpoint();
      final reserve = OllamaService(
        baseUrl: dead,
        model: 'qwen',
        fallbackBaseUrl: server.baseUrl,
        fallbackModel: 'fallback-model',
        liveTimingsBaseUrl: dead,
        activity: activity,
      );

      final text = await reserve.chatStream(_messages).join();

      expect(text, 'dalla riserva');
      final body = server.requests.single;
      expect(body.containsKey('timings_per_token'), isFalse);
      expect(body.containsKey('return_progress'), isFalse);
    });

    test('un url scritto con /v1 e la barra finale è lo stesso url', () async {
      server.chunks = [_text('ok')];
      final service = live(liveTimingsBaseUrl: '${server.baseUrl}/v1/');

      await service.chatStream(_messages).join();

      expect(service.liveTimingsBaseUrl, server.baseUrl);
      expect(server.requests.single['timings_per_token'], isTrue);
      expect(server.requests.single['return_progress'], isTrue);
    });

    test('timings.predicted_n per pezzo → outputExact a metà stream', () async {
      server.chunks = [
        for (var i = 1; i <= 5; i++)
          {
            'choices': [
              {
                'index': 0,
                'delta': {'content': 'tok$i '},
              },
            ],
            'timings': {'predicted_n': i, 'predicted_per_second': 40.0},
          },
        _usageChunk(prompt: 12, completion: 5, rate: 40.0, predicted: 5),
      ];
      final seen = _record(activity);
      final scope = InferenceScope(ScopeKind.chat);
      final service = live();

      final text = await scope.bind(service.chatStream(_messages)).join();

      expect(text, 'tok1 tok2 tok3 tok4 tok5 ');
      final mid = [
        for (final s in seen)
          for (final c in s.open)
            if (c.outputTokens > 0 && c.outputTokens < 5) c,
      ];
      expect(mid, isNotEmpty);
      for (final c in mid) {
        expect(c.outputExact, isTrue, reason: '$c');
      }
      final call = activity.callOf(scope)!;
      expect(call.outputTokens, 5);
      expect(call.outputExact, isTrue);
      expect(call.promptTokens, 12);
      expect(call.finalTokensPerSecond, 40.0);
      expect(service.lastUsage?.completionTokens, 5);
      expect(service.lastUsage?.predicted, 5);
    });

    test('un chunk prompt_progress → promptProgress, senza chiudere il '
        'prefill', () async {
      server.chunks = [
        {
          'choices': const [],
          'prompt_progress': {
            'total': 100,
            'cache': 20,
            'processed': 60,
            'time_ms': 10,
          },
        },
        {
          'choices': const [],
          'prompt_progress': {
            'total': 100,
            'cache': 20,
            'processed': 100,
            'time_ms': 20,
          },
        },
        _text('ok'),
      ];
      final seen = _record(activity);
      final scope = InferenceScope(ScopeKind.chat);
      final service = live();

      final text = await scope.bind(service.chatStream(_messages)).join();

      expect(text, 'ok');
      final reading = [
        for (final s in seen)
          for (final c in s.open)
            if (c.promptProgress != null && c.phase == InferencePhase.reading)
              c,
      ];
      expect(reading, isNotEmpty);
      expect(reading.first.promptProgress!.processed, 60);
      expect(reading.first.promptProgress!.fraction, closeTo(0.5, 1e-9));
      expect(reading.first.firstTokenAt, isNull);
      final call = activity.callOf(scope)!;
      expect(call.promptProgress!.processed, 100);
      expect(call.promptProgress!.fraction, 1.0);
    });
  });

  group('Usage.mergedOver', () {
    test('per campo vince l\'ultimo non nullo', () {
      const older = Usage(
        promptTokens: 5,
        completionTokens: 1,
        tokensPerSecond: 10,
      );
      const newer = Usage(
        tokensPerSecond: 20,
        predicted: 1,
        promptProcessed: 3,
        promptCached: 2,
        promptTokensPerSecond: 900,
      );

      final merged = newer.mergedOver(older);

      expect(merged.promptTokens, 5);
      expect(merged.completionTokens, 1);
      expect(merged.tokensPerSecond, 20);
      expect(merged.predicted, 1);
      expect(merged.promptProcessed, 3);
      expect(merged.promptCached, 2);
      expect(merged.promptTokensPerSecond, 900);
    });

    test('senza un precedente resta se stessa', () {
      const usage = Usage(promptTokens: 5, completionTokens: 1);
      final merged = usage.mergedOver(null);
      expect(merged.promptTokens, 5);
      expect(merged.completionTokens, 1);
      expect(merged.tokensPerSecond, isNull);
    });
  });
}
