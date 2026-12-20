import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/model_params/backend_caps.dart' show Dialect;
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/model_params/rejection.dart';
import 'package:brainiac_plus/core/model_params/request_mapper.dart'
    show ParamGroup;
import 'package:brainiac_plus/core/model_params/token_limit.dart';
import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

// ---------------------------------------------------------------------------
// A fake wire. The engines are told apart by their real preset addresses, so
// the transport maps each attempt exactly as it does in the app, and nothing
// here ever opens a socket: a test must not reach a model that happens to be
// running on this machine.
// ---------------------------------------------------------------------------

final _qwen = LocalAiPresets.llamacppBaseUrl;
final _ollama = LocalAiPresets.ollamaBaseUrl;
final _ds4 = LocalAiPresets.ds4BaseUrl;

class _Req {
  _Req(this.options, this.body, this.cancel);
  final RequestOptions options;
  final Map<String, dynamic> body;

  /// Completes when the transport cancels the request.
  final Future<void>? cancel;

  String get origin => '${options.uri.scheme}://${options.uri.authority}';
}

typedef _Handler = FutureOr<ResponseBody> Function(_Req req);

class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);

  final _Handler handler;
  final List<_Req> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes = <int>[];
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        bytes.addAll(chunk);
      }
    }
    final req = _Req(
      options,
      jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>,
      cancelFuture,
    );
    requests.add(req);
    return handler(req);
  }

  @override
  void close({bool force = false}) {}
}

Map<String, Object> _contentChunk(String text) => {
  'choices': [
    {
      'index': 0,
      'delta': {'content': text},
    },
  ],
};

Map<String, Object> _reasoningChunk(String text) => {
  'choices': [
    {
      'index': 0,
      'delta': {'reasoning_content': text},
    },
  ],
};

Map<String, Object> _finishChunk(String reason) => {
  'choices': [
    {'index': 0, 'delta': <String, Object>{}, 'finish_reason': reason},
  ],
};

Uint8List _sse(Object event) =>
    Uint8List.fromList(utf8.encode('data: ${jsonEncode(event)}\n\n'));

Uint8List _done() => Uint8List.fromList(utf8.encode('data: [DONE]\n\n'));

const _sseHeaders = {
  Headers.contentTypeHeader: ['text/event-stream'],
};

ResponseBody _stream(Stream<Uint8List> s) =>
    ResponseBody(s, 200, headers: _sseHeaders);

/// A finished SSE reply: the events, then [DONE].
ResponseBody _sseReply(List<Object> events) =>
    _stream(Stream.fromIterable([for (final e in events) _sse(e), _done()]));

ResponseBody _jsonReply(String text) => ResponseBody.fromString(
  jsonEncode({
    'choices': [
      {
        'message': {'role': 'assistant', 'content': text},
      },
    ],
  }),
  200,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

ResponseBody _error(int status, String body) => ResponseBody.fromString(
  body,
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

/// The server is not there: what a Qwen that has not been started does.
Never _refuse(_Req req) => throw DioException.connectionError(
  requestOptions: req.options,
  reason: 'refused',
  error: const SocketException('Connection refused'),
);

/// A 400 that says nothing about what it refused.
const _mute = '{"error":"bad request"}';

/// A 400 that names a key the request carried.
const _namesTopK =
    '{"error":{"message":"Unrecognized request argument supplied: top_k"}}';

const _tool = {
  'type': 'function',
  'function': {
    'name': 'ping',
    'description': 'answers',
    'parameters': {'type': 'object', 'properties': <String, Object>{}},
  },
};

final _messages = [ChatMessage.user('ciao')];

/// A profile row as the resolver would build it, for one use.
ModelParams _params({
  ThinkingMode thinking = ThinkingMode.engineDefault,
  TokenLimit answer = const TokenLimit.limited(1000),
  TokenLimit space = const TokenLimit.limited(500),
  double? temperature = 0.2,
  Duration? timeLimit,
  bool stopOnRepetition = false,
  int? backstopTokens,
  Map<LocalAiBackend, EngineTuning> engines = const {},
  CustomDialect customDialect = CustomDialect.openai,
}) => ModelParams(
  use: ModelUse.agentStep,
  thinking: thinking,
  answerTokens: answer,
  thinkingTokens: space,
  temperature: temperature,
  timeLimit: timeLimit,
  stopOnRepetition: stopOnRepetition,
  backstopTokens: backstopTokens,
  engines: engines,
  customDialect: customDialect,
);

void main() {
  setUp(() {
    OllamaService.resetNativeToolSupport();
    OllamaService.resetThinkingSwitchSupport();
  });
  tearDown(() {
    OllamaService.resetNativeToolSupport();
    OllamaService.resetThinkingSwitchSupport();
  });

  /// A client whose wire is [handler]. The activity meter is its own, so
  /// nothing leaks to the process-wide one.
  (OllamaService, _Adapter) client(
    _Handler handler, {
    String? baseUrl,
    String model = 'qwen',
    String? fallbackBaseUrl,
    String? fallbackModel,
    void Function(ParamRejection r)? onParamsRejected,
  }) {
    final adapter = _Adapter(handler);
    final service = OllamaService(
      baseUrl: baseUrl ?? _qwen,
      model: model,
      fallbackBaseUrl: fallbackBaseUrl,
      fallbackModel: fallbackModel,
      activity: InferenceActivity(),
      onParamsRejected: onParamsRejected,
      httpClientAdapter: adapter,
    );
    return (service, adapter);
  }

  /// The same call through each of the three entry points, so a rule of the
  /// transport is proved for all of them.
  final entryPoints =
      <
        String,
        Future<void> Function(
          OllamaService s,
          ModelParams p, {
          String? modelOverride,
          String? baseUrlOverride,
        })
      >{
        'chat': (s, p, {modelOverride, baseUrlOverride}) async {
          await s.chat(
            _messages,
            params: p,
            modelOverride: modelOverride,
            baseUrlOverride: baseUrlOverride,
          );
        },
        'chatStream': (s, p, {modelOverride, baseUrlOverride}) async {
          await s
              .chatStream(
                _messages,
                params: p,
                modelOverride: modelOverride,
                baseUrlOverride: baseUrlOverride,
              )
              .join();
        },
        'chatCollected': (s, p, {modelOverride, baseUrlOverride}) async {
          await s.chatCollected(_messages, params: p);
        },
      };

  /// What answers a request: the stream of [text] for a streamed one, a JSON
  /// reply otherwise.
  ResponseBody ok(_Req r, [String text = 'ok']) => r.body['stream'] == true
      ? _sseReply([_contentChunk(text)])
      : _jsonReply(text);

  group('the body is mapped per attempt', () {
    final qwenTuned = _params(
      thinking: ThinkingMode.on,
      answer: const TokenLimit.limited(8192),
      space: const TokenLimit.limited(8192),
      engines: {
        LocalAiBackend.llamacpp: const EngineTuning(topK: 40),
        LocalAiBackend.ollama: const EngineTuning(keepAlive: '30m'),
      },
    );

    for (final entry in entryPoints.entries) {
      test('${entry.key}: a Qwen primary that does not connect hands over; '
          'the Ollama reserve gets the Ollama body', () async {
        final (service, adapter) = client(
          (r) => r.origin == _qwen ? _refuse(r) : ok(r),
          fallbackBaseUrl: _ollama,
          fallbackModel: 'qwen3:32b',
        );

        await entry.value(service, qwenTuned);

        expect(adapter.requests, hasLength(2));
        final first = adapter.requests.first;
        expect(first.origin, _qwen);
        expect(first.body['model'], 'qwen');
        expect(first.body['max_tokens'], 16384);
        expect(first.body['temperature'], 0.2);
        expect(first.body['top_k'], 40);
        expect(first.body['reasoning_budget_tokens'], 8192);
        expect(first.body['chat_template_kwargs'], {'enable_thinking': true});
        expect(first.body.containsKey('keep_alive'), isFalse);

        final second = adapter.requests.last;
        expect(second.origin, _ollama);
        expect(second.body['model'], 'qwen3:32b');
        expect(second.body['max_tokens'], 16384);
        expect(second.body['temperature'], 0.2);
        expect(second.body['keep_alive'], '30m');
        // Ollama has no budget for the reasoning and ignores top_k.
        for (final key in [
          'top_k',
          'reasoning_budget_tokens',
          'chat_template_kwargs',
          'timings_per_token',
          'return_progress',
        ]) {
          expect(second.body.containsKey(key), isFalse, reason: key);
        }
      });
    }

    test('DS4 gets its own dialect: no budget, no effort', () async {
      final (service, adapter) = client(
        (r) => ok(r),
        baseUrl: _ds4,
        model: 'deepseek-v4-flash',
      );

      await service.chat(
        _messages,
        params: _params(thinking: ThinkingMode.off),
      );

      final body = adapter.requests.single.body;
      expect(body['reasoning_effort'], 'none');
      expect(body['think'], false);
      expect(body.containsKey('chat_template_kwargs'), isFalse);
      expect(body.containsKey('reasoning_budget_tokens'), isFalse);
      // Thinking off: the answer alone.
      expect(body['max_tokens'], 1000);
    });

    test('a server this build does not know speaks what Personalizzato '
        'says it speaks', () async {
      final custom = _params(
        thinking: ThinkingMode.off,
        engines: {LocalAiBackend.custom: const EngineTuning(topK: 20)},
      );

      for (final (dialect, key) in [
        (CustomDialect.openai, null),
        (CustomDialect.llamacpp, 'top_k'),
      ]) {
        final (service, adapter) = client(
          (r) => ok(r),
          baseUrl: 'http://127.0.0.1:9777',
        );
        await service.chat(
          _messages,
          params: custom.copyWith(customDialect: dialect),
        );
        final body = adapter.requests.single.body;
        expect(body.containsKey('top_k'), key != null, reason: '$dialect');
        expect(body['max_tokens'], 1000);
      }
    });

    test('vision baseUrlOverride is mapped as Ollama', () async {
      final (service, adapter) = client((r) => ok(r));

      await service.chat(
        _messages,
        params: qwenTuned,
        modelOverride: 'llava',
        baseUrlOverride: _ollama,
      );

      expect(adapter.requests, hasLength(1));
      final r = adapter.requests.single;
      expect(r.origin, _ollama);
      expect(r.body['model'], 'llava');
      expect(r.body['keep_alive'], '30m');
      expect(r.body.containsKey('top_k'), isFalse);
      expect(r.body.containsKey('reasoning_budget_tokens'), isFalse);
    });

    test(
      'only a streamed request to llama-server counts tokens live',
      () async {
        final (service, adapter) = client((r) => ok(r));

        await service.chat(_messages, params: qwenTuned);
        await service.chatStream(_messages, params: qwenTuned).join();
        await service.chatCollected(_messages, params: qwenTuned);

        final [plain, streamed, collected] = adapter.requests;
        expect(plain.body.containsKey('timings_per_token'), isFalse);
        for (final r in [streamed, collected]) {
          expect(r.body['timings_per_token'], isTrue);
          expect(r.body['return_progress'], isTrue);
        }
      },
    );
  });

  group('a refused request', () {
    // The first request carries every group; the mute 400 takes them off
    // one at a time, in the order of ParamGroup.
    final everything = _params(
      thinking: ThinkingMode.off,
      engines: {
        LocalAiBackend.llamacpp: const EngineTuning(
          topK: 40,
          extraJson: {'x_custom': 1},
        ),
      },
    );

    Set<String> carried(Map<String, dynamic> body) => {
      for (final key in [
        'x_custom',
        'chat_template_kwargs',
        'reasoning_effort',
        'top_k',
        'tools',
        'tool_choice',
      ])
        if (body.containsKey(key)) key,
    };

    test('refusals drop extra, then thinking, then extensions, then tools, '
        'and nothing is remembered', () async {
      final rejected = <ParamRejection>[];
      var refusals = 4;
      final (service, adapter) = client((r) {
        if (refusals-- > 0) return _error(400, _mute);
        return ok(r);
      }, onParamsRejected: rejected.add);

      await service.chatCollected(
        _messages,
        params: everything,
        tools: [_tool],
      );

      final all = {
        'x_custom',
        'chat_template_kwargs',
        'reasoning_effort',
        'top_k',
        'tools',
        'tool_choice',
      };
      expect(adapter.requests.map((r) => carried(r.body)).toList(), [
        all,
        all.difference({'x_custom'}),
        all.difference({
          'x_custom',
          'chat_template_kwargs',
          'reasoning_effort',
        }),
        {'tools', 'tool_choice'},
        <String>{},
      ]);
      expect(rejected.map((r) => r.groups.single).toList(), [
        ParamGroup.extra,
        ParamGroup.thinking,
        ParamGroup.extensions,
        ParamGroup.tools,
      ]);
      expect(rejected.every((r) => !r.remembered), isTrue);
      expect(rejected.first.keys, {'x_custom'});
      expect(rejected.first.url, _qwen);
      expect(rejected.first.model, 'qwen');

      // Nothing was remembered: the next call sends it all again.
      adapter.requests.clear();
      refusals = 0;
      await service.chatCollected(
        _messages,
        params: everything,
        tools: [_tool],
      );
      expect(carried(adapter.requests.single.body), all);
      expect(service.supportsNativeTools, isTrue);
    });

    test('a named refusal is remembered and reported; forgetRefusals '
        'clears it', () async {
      final rejected = <ParamRejection>[];
      var refuse = true;
      final (service, adapter) = client((r) {
        if (refuse && r.body.containsKey('top_k')) {
          refuse = false;
          return _error(400, _namesTopK);
        }
        return ok(r);
      }, onParamsRejected: rejected.add);

      await service.chat(_messages, params: everything);
      expect(adapter.requests, hasLength(2));
      expect(adapter.requests.first.body.containsKey('top_k'), isTrue);
      expect(adapter.requests.last.body.containsKey('top_k'), isFalse);
      // Only the group it named: the others stay.
      expect(adapter.requests.last.body['x_custom'], 1);
      expect(adapter.requests.last.body['reasoning_effort'], 'none');
      expect(rejected, hasLength(1));
      expect(rejected.single.groups, {ParamGroup.extensions});
      expect(rejected.single.keys, {'top_k'});
      expect(rejected.single.remembered, isTrue);

      // From now on it is left out without asking again.
      adapter.requests.clear();
      await service.chat(_messages, params: everything);
      expect(adapter.requests, hasLength(1));
      expect(adapter.requests.single.body.containsKey('top_k'), isFalse);
      expect(rejected, hasLength(1), reason: 'no second refusal to report');

      // Other clients of the same engine share the memory, as the old
      // thinking switches did.
      final (other, otherWire) = client((r) => ok(r));
      await other.chat(_messages, params: everything);
      expect(otherWire.requests.single.body.containsKey('top_k'), isFalse);

      // Try again.
      service.forgetRefusals(_qwen, 'qwen');
      adapter.requests.clear();
      await service.chat(_messages, params: everything);
      expect(adapter.requests.single.body['top_k'], 40);
    });

    test('a named refusal of tools turns native tool calling off as '
        'before', () async {
      final (service, adapter) = client((r) {
        if (r.body.containsKey('tools')) {
          return _error(400, '{"error":"this model does not support tools"}');
        }
        return ok(r);
      });

      await service.chatCollected(_messages, tools: [_tool]);
      expect(service.supportsNativeTools, isFalse);
      adapter.requests.clear();
      await service.chatCollected(_messages, tools: [_tool]);
      expect(adapter.requests.single.body.containsKey('tools'), isFalse);

      service.forgetRefusals(_qwen, 'qwen');
      expect(service.supportsNativeTools, isTrue);
    });

    test('a context overflow reports nothing and remembers nothing', () async {
      final rejected = <ParamRejection>[];
      final (service, adapter) = client(
        (r) => _error(
          400,
          '{"error":{"message":"request (70112 tokens) exceeds the available '
          'context size (65536 tokens)","type":"exceed_context_size_error"}}',
        ),
        onParamsRejected: rejected.add,
      );

      await expectLater(
        service.chatCollected(_messages, params: everything, tools: [_tool]),
        throwsA(isA<OllamaContextOverflowException>()),
      );
      expect(adapter.requests, hasLength(1));
      expect(rejected, isEmpty);
      expect(service.supportsNativeTools, isTrue);
    });

    test('a listener that throws never fails the request', () async {
      var refuse = true;
      final (service, _) = client((r) {
        if (refuse) {
          refuse = false;
          return _error(400, _mute);
        }
        return ok(r);
      }, onParamsRejected: (_) => throw StateError('listener bug'));

      expect(await service.chat(_messages, params: everything), 'ok');
    });
  });

  group('a call that gives no parameters', () {
    // What every caller that is not on a profile yet used to get: the 0.7 that
    // three signatures defaulted to and `generateCode`'s 2 000 tokens. Those
    // are gone (the profiles own the numbers), and nothing takes their place:
    // no argument is the server's own.
    Map<String, dynamic> bodyOf(_Req r) => {
      for (final e in r.body.entries)
        if (e.key != 'messages') e.key: e.value,
    };

    test('sends nothing but the model and the stream: no temperature, no '
        'length, no switch', () async {
      final (service, adapter) = client((r) => ok(r), baseUrl: _ollama);

      await service.chat(_messages);
      await service.chatStream(_messages).join();
      await service.chatCollected(_messages);

      expect(bodyOf(adapter.requests[0]), {'model': 'qwen', 'stream': false});
      expect(bodyOf(adapter.requests[1]), {
        'model': 'qwen',
        'stream': true,
        'stream_options': {'include_usage': true},
      });
      expect(bodyOf(adapter.requests[2]), {
        'model': 'qwen',
        'stream': true,
        'stream_options': {'include_usage': true},
      });
    });

    test('generateCode asks with the params it is given, and with no length '
        'of its own', () async {
      final (service, adapter) = client((r) => ok(r), baseUrl: _ollama);

      await service.generateCode('ciao');
      await service.generateCode(
        'ciao',
        params: _params(
          temperature: 0.4,
          answer: const TokenLimit.limited(100),
        ),
      );

      expect(bodyOf(adapter.requests[0]), {'model': 'qwen', 'stream': false});
      expect(adapter.requests[1].body['temperature'], 0.4);
      expect(adapter.requests[1].body['max_tokens'], 100 + 500);
    });

    test('a null temperature is the server\'s own: not 0.7', () async {
      final (service, adapter) = client((r) => ok(r), baseUrl: _ollama);

      await service.chat(_messages, params: _params(temperature: null));

      expect(adapter.requests.single.body.containsKey('temperature'), isFalse);
    });
  });

  group('the reply time limit', () {
    /// A reply that sends [first] and then goes quiet until the transport
    /// hangs up: what a model that has not finished looks like. Records
    /// whether the request was cancelled (the server is freed).
    (_Handler, Future<bool> Function()) quiet(List<Object> first) {
      var hungUp = false;
      Future<bool> wasHungUp() async {
        // Let the cancel travel to the fake wire before asking.
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return hungUp;
      }

      return (
        (r) {
          unawaited(r.cancel?.then((_) => hungUp = true));
          final controller = StreamController<Uint8List>();
          for (final e in first) {
            controller.add(_sse(e));
          }
          return _stream(controller.stream);
        },
        wasHungUp,
      );
    }

    const limit = Duration(milliseconds: 80);

    test('time limit ends the stream with the partial text and time_limit, '
        'no exception', () async {
      final (handler, wasHungUp) = quiet([_contentChunk('abc')]);
      final (service, _) = client(handler);
      final clock = Stopwatch()..start();

      final text = await service
          .chatStream(_messages, params: _params(timeLimit: limit))
          .join();

      expect(text, 'abc');
      expect(service.lastFinishReason, 'time_limit');
      expect(clock.elapsed, lessThan(const Duration(seconds: 5)));
      expect(await wasHungUp(), isTrue, reason: 'the server is freed');
    });

    test(
      'chatCollected keeps the text that arrived and says time_limit',
      () async {
        final (handler, wasHungUp) = quiet([_contentChunk('abc')]);
        final (service, _) = client(handler);

        final text = await service.chatCollected(
          _messages,
          params: _params(timeLimit: limit),
        );

        expect(text, 'abc');
        expect(service.lastFinishReason, 'time_limit');
        expect(await wasHungUp(), isTrue);
      },
    );

    test('the limit counts from the send, prompt reading included: a server '
        'that never answers ends a stream empty, not an error', () async {
      final (service, _) = client((r) => Completer<ResponseBody>().future);

      final text = await service
          .chatStream(_messages, params: _params(timeLimit: limit))
          .join();

      expect(text, isEmpty);
      expect(service.lastFinishReason, 'time_limit');
    });

    test('non-streaming chat throws OllamaReplyTimeLimitException', () async {
      final (service, _) = client((r) => Completer<ResponseBody>().future);

      await expectLater(
        service.chat(_messages, params: _params(timeLimit: limit)),
        throwsA(
          isA<OllamaReplyTimeLimitException>().having(
            (e) => e.message,
            'message',
            'Tempo massimo per risposta raggiunto',
          ),
        ),
      );
    });

    test('chatCollected with nothing to keep throws it too, not an empty '
        'reply', () async {
      final (service, _) = client((r) => Completer<ResponseBody>().future);

      await expectLater(
        service.chatCollected(_messages, params: _params(timeLimit: limit)),
        throwsA(isA<OllamaReplyTimeLimitException>()),
      );
    });

    for (final entry in {
      'chat': (OllamaService s, ModelParams p, CancelToken t) =>
          s.chat(_messages, params: p, cancelToken: t),
      'chatStream': (OllamaService s, ModelParams p, CancelToken t) =>
          s.chatStream(_messages, params: p, cancelToken: t).join(),
      'chatCollected': (OllamaService s, ModelParams p, CancelToken t) =>
          s.chatCollected(_messages, params: p, cancelToken: t),
    }.entries) {
      test('the caller\'s cancel still wins over the time limit: '
          '${entry.key}', () async {
        final (handler, _) = quiet([_contentChunk('abc')]);
        final (service, _) = client(handler);
        final token = CancelToken();
        Timer(const Duration(milliseconds: 30), () => token.cancel());

        await expectLater(
          entry.value(
            service,
            _params(timeLimit: const Duration(seconds: 30)),
            token,
          ),
          throwsA(isA<OllamaCancelledException>()),
        );
        expect(service.lastFinishReason, isNot('time_limit'));
      });
    }

    for (final entry in {
      'chat': (OllamaService s, ModelParams p, CancelToken t) =>
          s.chat(_messages, params: p, cancelToken: t),
      'chatStream': (OllamaService s, ModelParams p, CancelToken t) =>
          s.chatStream(_messages, params: p, cancelToken: t).join(),
      'chatCollected': (OllamaService s, ModelParams p, CancelToken t) =>
          s.chatCollected(_messages, params: p, cancelToken: t),
    }.entries) {
      test('when the limit and the user\'s cancel happen together, the '
          'cancel wins: ${entry.key}', () async {
        final token = CancelToken();
        final (service, _) = client((r) {
          // The moment the app hangs up for the limit, the user does too.
          unawaited(r.cancel?.then((_) => token.cancel()));
          if (r.body['stream'] != true) return Completer<ResponseBody>().future;
          final controller = StreamController<Uint8List>()
            ..add(_sse(_contentChunk('abc')));
          return _stream(controller.stream);
        });

        await expectLater(
          entry.value(service, _params(timeLimit: limit), token),
          throwsA(isA<OllamaCancelledException>()),
        );
        expect(service.lastFinishReason, isNot('time_limit'));
      });
    }

    test('a cancel that is already there is a cancel', () async {
      final (service, adapter) = client((r) => ok(r));
      final token = CancelToken()..cancel();

      await expectLater(
        service
            .chatStream(
              _messages,
              params: _params(timeLimit: limit),
              cancelToken: token,
            )
            .join(),
        throwsA(isA<OllamaCancelledException>()),
      );
      expect(adapter.requests, isEmpty);
    });

    test('a reply that ends before the limit is untouched', () async {
      final (service, _) = client(
        (r) => _sseReply([_contentChunk('fatto'), _finishChunk('stop')]),
      );

      final text = await service
          .chatStream(
            _messages,
            params: _params(timeLimit: const Duration(seconds: 30)),
          )
          .join();

      expect(text, 'fatto');
      expect(service.lastFinishReason, 'stop');
    });

    test('t_max_predict_ms is sent on llamacpp only', () async {
      final params = _params(timeLimit: const Duration(minutes: 30));
      final seen = <String, Object?>{};
      for (final (name, url) in [
        ('qwen', _qwen),
        ('ollama', _ollama),
        ('ds4', _ds4),
        ('custom', 'http://127.0.0.1:9777'),
      ]) {
        final (service, adapter) = client((r) => ok(r), baseUrl: url);
        await service.chat(_messages, params: params);
        await service.chatStream(_messages, params: params).join();
        for (final r in adapter.requests) {
          seen['$name ${r.body['stream']}'] = r.body['t_max_predict_ms'];
        }
      }

      expect(seen, {
        'qwen false': 1800000,
        'qwen true': 1800000,
        'ollama false': null,
        'ollama true': null,
        'ds4 false': null,
        'ds4 true': null,
        'custom false': null,
        'custom true': null,
      });
    });

    group('Qwen says length when its own limit ran out', () {
      // The rule, on its own: a test cannot hold the app's timer back while
      // a reply arrives, so the integration is checked for what it can see.
      String? reason({
        String? appFinish,
        String? finish = 'length',
        bool deadlinePassed = true,
        Dialect dialect = Dialect.llamacpp,
        int? cap = 1500,
        int generated = 10,
      }) => OllamaService.finishReasonFor(
        appFinish: appFinish,
        finish: finish,
        deadlinePassed: deadlinePassed,
        dialect: dialect,
        cap: cap,
        generated: generated,
      );

      test('Qwen length after the deadline becomes time_limit', () {
        expect(reason(), 'time_limit');
        expect(reason(cap: null), 'time_limit', reason: 'no cap to be at');
      });

      test('a length at the cap stays length', () {
        expect(reason(generated: 1500), 'length');
        expect(reason(generated: 1700), 'length');
      });

      test('a length before the deadline stays length', () {
        expect(reason(deadlinePassed: false), 'length');
      });

      test('another engine\'s length is never the limit', () {
        for (final d in [Dialect.ollama, Dialect.ds4, Dialect.openai]) {
          expect(reason(dialect: d), 'length', reason: '$d');
        }
      });

      test('only length is rewritten; the app\'s own word comes first', () {
        expect(reason(finish: 'stop'), 'stop');
        expect(reason(finish: null), isNull);
        expect(reason(appFinish: 'time_limit', finish: 'stop'), 'time_limit');
      });

      test(
        'a length well before the limit is a length, through the wire',
        () async {
          final (service, _) = client(
            (r) => _sseReply([_contentChunk('abc'), _finishChunk('length')]),
          );

          final text = await service
              .chatStream(
                _messages,
                params: _params(timeLimit: const Duration(minutes: 30)),
              )
              .join();

          expect(text, 'abc');
          expect(service.lastFinishReason, 'length');
        },
      );
    });
  });
  group('«Fermati se si ripete»', () {
    // 600 characters that say the same thing again and again, delivered in
    // deltas of 100, as a model that is stuck would.
    final block = List.filled(60, 'abcdefghij').join();
    final loop = [
      for (var i = 0; i < 40; i++)
        for (var j = 0; j < 600; j += 100) block.substring(j, j + 100),
    ];

    /// The opening, then the loop, then silence: a reply that never ends by
    /// itself. A guard that does not stop it leaves the call waiting.
    (_Handler, Future<bool> Function()) stuck(
      Map<String, Object> Function(String) chunk, {
      String opening = '',
    }) {
      var hungUp = false;
      return (
        (r) {
          unawaited(r.cancel?.then((_) => hungUp = true));
          final controller = StreamController<Uint8List>();
          if (opening.isNotEmpty) controller.add(_sse(chunk(opening)));
          for (final piece in loop) {
            controller.add(_sse(chunk(piece)));
          }
          return _stream(controller.stream);
        },
        () async {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          return hungUp;
        },
      );
    }

    const wait = Duration(seconds: 5);

    test('repetition guard stops the stream, keeps the text', () async {
      final (handler, wasHungUp) = stuck(_contentChunk, opening: 'Inizio. ');
      final (service, _) = client(handler);

      final text = await service
          .chatStream(_messages, params: _params(stopOnRepetition: true))
          .join()
          .timeout(wait);

      expect(text, startsWith('Inizio. abcdefghij'));
      // Caught after a few copies, not after all forty.
      expect(text.length, lessThan(10000));
      expect(text.length, greaterThan(1500));
      expect(service.lastFinishReason, 'repetition');
      expect(await wasHungUp(), isTrue, reason: 'the server is freed');
    });

    test('chatCollected keeps the text and says repetition', () async {
      final (handler, wasHungUp) = stuck(_contentChunk, opening: 'Inizio. ');
      final (service, _) = client(handler);

      final text = await service
          .chatCollected(_messages, params: _params(stopOnRepetition: true))
          .timeout(wait);

      expect(text, startsWith('Inizio. abcdefghij'));
      expect(text.length, lessThan(10000));
      expect(service.lastFinishReason, 'repetition');
      expect(await wasHungUp(), isTrue);
    });

    test(
      'the reasoning is watched too: chatStream closes it and ends',
      () async {
        final (handler, wasHungUp) = stuck(_reasoningChunk);
        final (service, _) = client(handler);

        final text = await service
            .chatStream(_messages, params: _params(stopOnRepetition: true))
            .join()
            .timeout(wait);

        expect(text, startsWith('<think>abcdefghij'));
        expect(text, endsWith('</think>'));
        expect(service.lastFinishReason, 'repetition');
        expect(await wasHungUp(), isTrue);
      },
    );

    test('chatCollected sees the reasoning that it does not keep', () async {
      // A thought that loops, after an answer's first words: the text kept
      // is the answer's, the loop was in the part chatCollected drops.
      var hungUp = false;
      final (service, _) = client((r) {
        unawaited(r.cancel?.then((_) => hungUp = true));
        final controller = StreamController<Uint8List>()
          ..add(_sse(_contentChunk('Risposta')));
        for (final piece in loop) {
          controller.add(_sse(_reasoningChunk(piece)));
        }
        return _stream(controller.stream);
      });

      final text = await service
          .chatCollected(_messages, params: _params(stopOnRepetition: true))
          .timeout(wait);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(text, 'Risposta');
      expect(service.lastFinishReason, 'repetition');
      expect(hungUp, isTrue);
    });

    test('a loop that is all reasoning leaves nothing to return, and says '
        'why', () async {
      final (handler, _) = stuck(_reasoningChunk);
      final (service, _) = client(handler);

      await expectLater(
        service
            .chatCollected(_messages, params: _params(stopOnRepetition: true))
            .timeout(wait),
        throwsA(isA<OllamaEmptyReplyException>()),
      );
      expect(service.lastFinishReason, 'repetition');
    });

    test('off, it is not watching', () async {
      final (service, _) = client(
        (r) => _sseReply([for (final piece in loop) _contentChunk(piece)]),
      );

      final text = await service
          .chatStream(_messages, params: _params(stopOnRepetition: false))
          .join();

      expect(text.length, 24000);
      expect(service.lastFinishReason, isNull);
    });

    test('a long varied reply never trips it', () async {
      final (service, _) = client(
        (r) => _sseReply([
          for (var i = 0; i < 400; i++)
            _contentChunk('paragrafo numero $i, con parole sue: ${i * 7919}. '),
          _finishChunk('stop'),
        ]),
      );

      final text = await service
          .chatStream(_messages, params: _params(stopOnRepetition: true))
          .join();

      expect(text, contains('paragrafo numero 399'));
      expect(service.lastFinishReason, 'stop');
    });
  });

  group('Ollama never stops by itself: a backstop', () {
    /// [count] deltas, then silence.
    (_Handler, Future<bool> Function()) endless({
      int count = 50,
      Map<String, Object> Function(String) chunk = _contentChunk,
    }) {
      var hungUp = false;
      return (
        (r) {
          unawaited(r.cancel?.then((_) => hungUp = true));
          final controller = StreamController<Uint8List>();
          for (var i = 0; i < count; i++) {
            controller.add(_sse(chunk('t$i ')));
          }
          return _stream(controller.stream);
        },
        () async {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          return hungUp;
        },
      );
    }

    final unlimited = _params(
      answer: TokenLimit.unlimited,
      space: TokenLimit.unlimited,
      backstopTokens: 5,
    );
    const wait = Duration(seconds: 5);

    test('Ollama backstop stops at backstopTokens with no max_tokens and no '
        'time limit', () async {
      final (handler, wasHungUp) = endless();
      final (service, adapter) = client(handler, baseUrl: _ollama);

      final text = await service
          .chatStream(_messages, params: unlimited)
          .join()
          .timeout(wait);

      final body = adapter.requests.single.body;
      expect(body.containsKey('max_tokens'), isFalse);
      expect(body.containsKey('t_max_predict_ms'), isFalse);
      expect(text, 't0 t1 t2 t3 t4 ');
      expect(service.lastFinishReason, 'length');
      expect(await wasHungUp(), isTrue);
    });

    test('chatCollected counts the reasoning too', () async {
      var hungUp = false;
      final (service, _) = client((r) {
        unawaited(r.cancel?.then((_) => hungUp = true));
        final controller = StreamController<Uint8List>();
        for (var i = 0; i < 3; i++) {
          controller.add(_sse(_reasoningChunk('pensiero $i ')));
        }
        for (var i = 0; i < 50; i++) {
          controller.add(_sse(_contentChunk('t$i ')));
        }
        return _stream(controller.stream);
      }, baseUrl: _ollama);

      final text = await service
          .chatCollected(_messages, params: unlimited)
          .timeout(wait);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // Five deltas in all: three thoughts, two words.
      expect(text, 't0 t1 ');
      expect(service.lastFinishReason, 'length');
      expect(hungUp, isTrue);
    });

    test(
      'an Ollama reply that is all reasoning, cut by the backstop, is a '
      'reasoning-exhausted reply: the app\'s cap reads as «length»',
      () async {
        final (handler, wasHungUp) = endless(chunk: _reasoningChunk);
        final (service, _) = client(handler, baseUrl: _ollama);

        await expectLater(
          service.chatCollected(_messages, params: unlimited).timeout(wait),
          throwsA(
            isA<OllamaReasoningExhaustedException>().having(
              (e) => e.reasoningChars,
              'reasoningChars',
              // «t0 » … «t4 »: the five deltas the backstop lets through.
              15,
            ),
          ),
        );
        expect(service.lastFinishReason, 'length');
        expect(await wasHungUp(), isTrue);
      },
    );

    test('without the model\'s context it uses the default one', () {
      expect(
        OllamaService.backstopFor(
          _params(answer: TokenLimit.unlimited, space: TokenLimit.unlimited),
          Dialect.ollama,
        ),
        OllamaService.ollamaBackstopTokens,
      );
      expect(OllamaService.ollamaBackstopTokens, 262144);
    });

    test('only an Ollama attempt with nothing else to stop it', () {
      int? backstop(ModelParams p, Dialect d) =>
          OllamaService.backstopFor(p, d);

      expect(backstop(unlimited, Dialect.ollama), 5);
      // llama.cpp and DS4 stop at their own context.
      expect(backstop(unlimited, Dialect.llamacpp), isNull);
      expect(backstop(unlimited, Dialect.ds4), isNull);
      expect(backstop(unlimited, Dialect.openai), isNull);
      // A cap on the whole reply is a stop...
      expect(
        backstop(
          _params(
            answer: const TokenLimit.limited(100),
            space: const TokenLimit.limited(100),
          ),
          Dialect.ollama,
        ),
        isNull,
      );
      // ...but a room to reason without limit leaves no total to stop at.
      expect(
        backstop(
          _params(
            answer: const TokenLimit.limited(100),
            space: TokenLimit.unlimited,
            backstopTokens: 5,
          ),
          Dialect.ollama,
        ),
        5,
      );
      // So is a time limit.
      expect(
        backstop(
          unlimited.copyWith(timeLimit: const Duration(minutes: 30)),
          Dialect.ollama,
        ),
        isNull,
      );
    });

    test('a Personalizzato server that speaks Ollama gets it too', () async {
      final (handler, _) = endless();
      final (service, _) = client(handler, baseUrl: 'http://127.0.0.1:9777');

      final text = await service
          .chatStream(
            _messages,
            params: unlimited.copyWith(customDialect: CustomDialect.ollama),
          )
          .join()
          .timeout(wait);

      expect(text, 't0 t1 t2 t3 t4 ');
    });

    test('Qwen is left to stop at its own context', () async {
      final (service, _) = client(
        (r) => _sseReply([
          for (var i = 0; i < 8; i++) _contentChunk('t$i '),
          _finishChunk('stop'),
        ]),
      );

      final text = await service
          .chatStream(_messages, params: unlimited)
          .join();

      expect(text, 't0 t1 t2 t3 t4 t5 t6 t7 ');
      expect(service.lastFinishReason, 'stop');
    });
  });

  group('why a reply ended', () {
    test('chatCollected sets lastFinishReason', () async {
      final (service, _) = client(
        (r) => _sseReply([_contentChunk('ok'), _finishChunk('stop')]),
      );
      await service.chatCollected(_messages);
      expect(service.lastFinishReason, 'stop');

      final (cut, _) = client(
        (r) => _sseReply([_contentChunk('ok'), _finishChunk('length')]),
      );
      await cut.chatCollected(_messages);
      expect(cut.lastFinishReason, 'length');
    });

    test('and resets it on every call', () async {
      var reply = [_contentChunk('ok'), _finishChunk('length')];
      final (service, _) = client((r) => _sseReply(reply));
      await service.chatCollected(_messages);
      expect(service.lastFinishReason, 'length');

      // The next call says nothing: no stale word.
      reply = [_contentChunk('ok')];
      await service.chatCollected(_messages);
      expect(service.lastFinishReason, isNull);
      await service.chatStream(_messages).join();
      expect(service.lastFinishReason, isNull);
    });
  });
}
