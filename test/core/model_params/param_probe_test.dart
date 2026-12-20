import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/model_params/backend_caps.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/model_params/param_probe.dart';
import 'package:brainiac_plus/core/model_params/request_mapper.dart'
    show ParamGroup, mapRequest;
import 'package:brainiac_plus/core/model_params/token_limit.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:flutter_test/flutter_test.dart';

// ---------------------------------------------------------------------------
// The doubles: no network, no GPU, no widget.
// ---------------------------------------------------------------------------

/// The queue of the GPU, as a test can move it: someone else holds it until
/// [release].
class _FakeGate implements ProbeGate {
  _FakeGate({int foreign = 0}) : _foreign = foreign;

  int _foreign;
  int holders = 0;
  int enters = 0;
  int leaves = 0;
  final List<Completer<void>> _waiters = [];

  @override
  bool get busy => _foreign + holders > 0;

  /// The one who held the GPU leaves.
  void release() {
    _foreign = 0;
    for (final w in List.of(_waiters)) {
      if (!w.isCompleted) w.complete();
    }
    _waiters.clear();
  }

  @override
  Future<void> whenIdle({ProbeCancel? cancel}) async {
    while (_foreign > 0) {
      final idle = Completer<void>();
      _waiters.add(idle);
      cancel?.onCancel(() {
        if (!idle.isCompleted) idle.completeError(const ProbeCancelled());
      });
      await idle.future;
    }
  }

  @override
  void enter() {
    holders++;
    enters++;
  }

  @override
  void leave() {
    if (holders > 0) holders--;
    leaves++;
  }
}

typedef _Post =
    FutureOr<ProbeHttpResponse> Function(String url, Map<String, Object?> body);

/// A server that answers what the test says; it records what it was asked.
class _FakeHttp implements ProbeHttp {
  _FakeHttp({this.onPost, Map<String, Object?> gets = const {}}) : _gets = gets;

  /// Answers the chat completion, and anything else posted.
  _Post? onPost;
  final Map<String, Object?> _gets;

  final List<String> postedUrls = [];
  final List<Map<String, Object?>> posted = [];
  final List<Duration> timeouts = [];
  final List<String> got = [];

  @override
  Future<ProbeHttpResponse> postJson(
    String url,
    Map<String, Object?> body, {
    required Duration timeout,
    ProbeCancel? cancel,
  }) async {
    postedUrls.add(url);
    posted.add(body);
    timeouts.add(timeout);
    final answer = onPost;
    if (answer == null) throw StateError('nobody answers $url');
    return answer(url, body);
  }

  @override
  Future<Object?> getJson(
    String url, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    got.add(url);
    return _gets[url];
  }

  /// The chat completions, the first post.
  Map<String, Object?> get chat => posted.first;
}

/// What a chat completion says.
ProbeHttpResponse _reply({
  int status = 200,
  int? tokens,
  String? finish,
  String? content,
  String? reasoning,
  String reasoningKey = 'reasoning_content',
}) => ProbeHttpResponse(status, {
  'choices': [
    {
      'finish_reason': ?finish,
      'message': {
        'role': 'assistant',
        'content': content,
        reasoningKey: ?reasoning,
      },
    },
  ],
  if (tokens != null) 'usage': {'completion_tokens': tokens},
});

const _qwenUrl = 'http://127.0.0.1:8081';
const _ollamaUrl = 'http://127.0.0.1:11434';
const _ds4Url = 'http://127.0.0.1:8000';

/// A call as the chat makes it today: answer 8 192, 0,7, reasoning off.
const ModelParams _chat = ModelParams(
  use: ModelUse.chatReply,
  thinking: ThinkingMode.off,
  answerTokens: TokenLimit.limited(8192),
  thinkingTokens: TokenLimit.limited(8192),
  temperature: 0.7,
);

Future<ProbeReport> _run(
  ProbeHttp http, {
  ModelParams params = _chat,
  Dialect dialect = Dialect.llamacpp,
  String url = _qwenUrl,
  String model = 'qwen3.8-27b',
  ProbeGate? gate,
  ProbeCancel? cancel,
  LocalAiBackend? engine,
  bool slotsVerified = kSlotsReadBackVerified,
  void Function(ProbePhase phase)? onPhase,
}) => ParamProbe(http: http, slotsVerified: slotsVerified).run(
  params,
  dialect,
  url: url,
  model: model,
  gate: gate ?? _FakeGate(),
  signal: cancel,
  engine: engine,
  onPhase: onPhase,
);

/// llama-server's `/slots` as the probe expects it: one slot per entry, the
/// parameters the server holds for the last request of each.
List<Map<String, Object?>> _slots({
  Map<String, Object?>? params,
  int task = 7,
}) => [
  {
    'id': 0,
    'id_task': 3,
    'params': {'top_k': 99, 'temperature': 9},
  },
  {
    'id': 1,
    'id_task': task,
    'params': {
      'temperature': 0.7,
      'top_k': 20,
      'top_p': 0.949999988079071,
      'min_p': 0.05000000074505806,
      'n_predict': 16,
      'seed': 4294967295,
      ...?params,
    },
  },
  {
    'id': 2,
    'id_task': -1,
    'params': {'top_k': 1},
  },
];

void main() {
  // The probe is the one call that is made on purpose, and the one that takes
  // the GPU: it waits its turn, holds it, and puts it back whatever happens.
  group('the GPU', () {
    test('probe waits on a busy gate and holds it', () async {
      final gate = _FakeGate(foreign: 1);
      final phases = <ProbePhase>[];
      late int heldDuringPost;
      final http = _FakeHttp(
        onPost: (url, body) {
          heldDuringPost = gate.holders;
          return _reply(tokens: 16, finish: 'length', content: '1, 2, 3');
        },
      );

      final done = _run(http, gate: gate, onPhase: phases.add);
      await Future<void>.delayed(Duration.zero);
      // Somebody else answers: nothing is asked of the server yet.
      expect(http.posted, isEmpty);
      expect(gate.enters, 0);
      expect(phases, [ProbePhase.waiting]);

      gate.release();
      final report = await done;

      expect(http.posted, hasLength(1));
      expect(heldDuringPost, 1, reason: 'the gate is held while it asks');
      expect(gate.holders, 0, reason: 'and put back afterwards');
      expect(gate.enters, 1);
      expect(gate.leaves, 1);
      expect(phases, [ProbePhase.waiting, ProbePhase.running]);
      expect(report.cancelled, isFalse);
    });

    test('a free gate is taken without a wait', () async {
      final gate = _FakeGate();
      final phases = <ProbePhase>[];
      final http = _FakeHttp(
        onPost: (_, _) => _reply(tokens: 16, finish: 'length', content: '1'),
      );
      await _run(http, gate: gate, onPhase: phases.add);
      expect(phases, [ProbePhase.running]);
      expect(gate.leaves, 1);
    });

    test('the gate is put back when the server does not answer', () async {
      final gate = _FakeGate();
      final http = _FakeHttp(
        onPost: (_, _) => throw const ProbeHttpException(
          'Non riesco a collegarmi a http://127.0.0.1:8081.',
        ),
      );
      final report = await _run(http, gate: gate);
      expect(gate.holders, 0);
      expect(gate.leaves, 1);
      expect(report.status, isNull);
      expect(report.error, contains('Non riesco a collegarmi'));
      expect(report.length.kind, VerdictKind.unknown);
      expect(report.reasoning.kind, VerdictKind.unknown);
    });

    test('a timeout says so and puts the gate back', () async {
      final gate = _FakeGate();
      final http = _FakeHttp(
        onPost: (_, _) => throw const ProbeHttpException(
          'Nessuna risposta entro 120 s.',
          timedOut: true,
        ),
      );
      final report = await _run(http, gate: gate);
      expect(gate.holders, 0);
      expect(report.error, contains('120 s'));
      expect(report.timedOut, isTrue);
    });

    test(
      '«Annulla» while it waits: no request, no gate, a cancelled report',
      () async {
        final gate = _FakeGate(foreign: 1);
        final cancel = ProbeCancel();
        final http = _FakeHttp(
          onPost: (_, _) => _reply(tokens: 16, finish: 'length', content: '1'),
        );
        final done = _run(http, gate: gate, cancel: cancel);
        await Future<void>.delayed(Duration.zero);
        cancel.cancel();
        final report = await done;
        expect(report.cancelled, isTrue);
        expect(http.posted, isEmpty);
        expect(gate.enters, 0);
      },
    );

    test(
      '«Annulla» while the engine answers: a cancelled report, gate back',
      () async {
        final gate = _FakeGate();
        final cancel = ProbeCancel();
        final http = _FakeHttp(
          onPost: (_, _) {
            cancel.cancel();
            throw const ProbeCancelled();
          },
        );
        final report = await _run(http, gate: gate, cancel: cancel);
        expect(report.cancelled, isTrue);
        expect(gate.holders, 0);
      },
    );
  });

  group('the request', () {
    test('probe sends max_tokens 16, no tools, Conta da 1 a 40', () async {
      final http = _FakeHttp(
        onPost: (_, _) => _reply(tokens: 16, finish: 'length', content: '1'),
      );
      await _run(http);

      expect(http.postedUrls.first, '$_qwenUrl/v1/chat/completions');
      final body = http.chat;
      expect(body['model'], 'qwen3.8-27b');
      expect(body['max_tokens'], 16);
      expect(body['stream'], false);
      expect(body.containsKey('tools'), isFalse);
      expect(body.containsKey('tool_choice'), isFalse);
      expect(body.containsKey('stream_options'), isFalse);
      expect(body['messages'], [
        {
          'role': 'user',
          'content': 'Conta da 1 a 40, separando i numeri con una virgola.',
        },
      ]);
      // The rest is the call's own, as the table maps it for this engine.
      expect(body['temperature'], 0.7);
    });

    test('16 replaces any length, «Nessun limite» included', () async {
      for (final p in [
        _chat,
        _chat.copyWith(
          answerTokens: TokenLimit.unlimited,
          thinking: ThinkingMode.on,
          thinkingTokens: TokenLimit.unlimited,
        ),
      ]) {
        final http = _FakeHttp(
          onPost: (_, _) => _reply(tokens: 16, finish: 'length', content: '1'),
        );
        await _run(http, params: p);
        expect(http.chat['max_tokens'], 16);
      }
    });

    test('the body is the one the table maps, then 16', () async {
      final http = _FakeHttp(
        onPost: (_, _) => _reply(tokens: 16, finish: 'length', content: '1'),
      );
      final p = _chat.copyWith(topP: 0.9, seed: 7, stop: const ['###']);
      await _run(http, params: p);
      final mapped = mapRequest(p, Dialect.llamacpp).body;
      for (final e in mapped.entries) {
        if (e.key == 'max_tokens') continue;
        expect(http.chat[e.key], e.value, reason: e.key);
      }
    });

    test(
      'Qwen with the reasoning on is told to close it after 8 tokens',
      () async {
        for (final thinking in [ThinkingMode.on, ThinkingMode.engineDefault]) {
          final http = _FakeHttp(
            onPost: (_, _) =>
                _reply(tokens: 16, finish: 'length', content: '1'),
          );
          await _run(http, params: _chat.copyWith(thinking: thinking));
          expect(http.chat['reasoning_budget_tokens'], 8, reason: '$thinking');
        }
      },
    );

    test('Qwen with the reasoning off has no budget to ask', () async {
      final http = _FakeHttp(
        onPost: (_, _) => _reply(tokens: 16, finish: 'length', content: '1'),
      );
      await _run(http);
      expect(http.chat.containsKey('reasoning_budget_tokens'), isFalse);
      expect(http.chat['chat_template_kwargs'], {'enable_thinking': false});
      expect(http.chat['reasoning_effort'], 'none');
    });

    test('only llama.cpp has a budget for the reasoning', () async {
      for (final (dialect, url) in [
        (Dialect.ollama, _ollamaUrl),
        (Dialect.ds4, _ds4Url),
        (Dialect.openai, 'http://127.0.0.1:9000'),
      ]) {
        final http = _FakeHttp(
          onPost: (_, _) => _reply(tokens: 16, finish: 'length', content: '1'),
        );
        await _run(
          http,
          params: _chat.copyWith(thinking: ThinkingMode.on),
          dialect: dialect,
          url: url,
        );
        expect(
          http.chat.containsKey('reasoning_budget_tokens'),
          isFalse,
          reason: '$dialect',
        );
      }
    });

    test('a strict server gets only the standard keys', () async {
      final http = _FakeHttp(
        onPost: (_, _) => _reply(tokens: 16, finish: 'length', content: '1'),
      );
      await _run(
        http,
        params: _chat.copyWith(
          engines: {
            LocalAiBackend.custom: const EngineTuning(topK: 20, minP: 0.1),
          },
        ),
        dialect: Dialect.openai,
        url: 'http://127.0.0.1:9000',
        engine: LocalAiBackend.custom,
      );
      expect(http.chat.containsKey('top_k'), isFalse);
      expect(http.chat.containsKey('min_p'), isFalse);
    });

    test('a custom server on the llama.cpp dialect gets that tuning', () async {
      final http = _FakeHttp(
        onPost: (_, _) => _reply(tokens: 16, finish: 'length', content: '1'),
      );
      await _run(
        http,
        params: _chat.copyWith(
          engines: {
            LocalAiBackend.custom: const EngineTuning(topK: 25),
            LocalAiBackend.llamacpp: const EngineTuning(topK: 99),
          },
        ),
        dialect: Dialect.llamacpp,
        url: 'http://127.0.0.1:9000',
        engine: LocalAiBackend.custom,
      );
      expect(http.chat['top_k'], 25);
      expect(
        http.postedUrls.first,
        'http://127.0.0.1:9000/v1/chat/completions',
      );
    });

    test('the report carries the whole request that was sent', () async {
      final http = _FakeHttp(
        onPost: (_, _) => _reply(tokens: 16, finish: 'length', content: '1'),
      );
      final report = await _run(http);
      expect(report.sent, http.chat);
      expect(report.sent['max_tokens'], 16);
    });

    test('a slow engine gets time: two minutes, five on DS4', () async {
      final qwen = _FakeHttp(
        onPost: (_, _) => _reply(tokens: 16, finish: 'length', content: '1'),
      );
      await _run(qwen);
      expect(qwen.timeouts.first, const Duration(minutes: 2));
      final ds4 = _FakeHttp(
        onPost: (_, _) => _reply(tokens: 16, finish: 'length', content: '1'),
      );
      await _run(ds4, dialect: Dialect.ds4, url: _ds4Url);
      expect(ds4.timeouts.first, const Duration(minutes: 5));
    });

    test(
      'an address typed with /v1 or a trailing slash is the same one',
      () async {
        for (final url in [
          '$_qwenUrl/',
          '$_qwenUrl/v1',
          '$_qwenUrl/v1/',
          '127.0.0.1:8081',
        ]) {
          final http = _FakeHttp(
            onPost: (_, _) =>
                _reply(tokens: 16, finish: 'length', content: '1'),
          );
          await _run(http, url: url);
          expect(
            http.postedUrls.first,
            '$_qwenUrl/v1/chat/completions',
            reason: url,
          );
        }
      },
    );
  });

  // «16 tokens on a prompt that needs more, so an honoured cap must end with
  // length».
  group('the length verdict', () {
    Future<Verdict> length({int? tokens, String? finish}) async {
      final http = _FakeHttp(
        onPost: (_, _) => _reply(tokens: tokens, finish: finish, content: '1'),
      );
      return (await _run(http)).length;
    }

    test('16 + length is honoured', () async {
      final v = await length(tokens: 16, finish: 'length');
      expect(v.kind, VerdictKind.ok);
      expect(v.text, 'rispettata — 16 token, fermata per limite');
    });

    test('37 is ignored', () async {
      final v = await length(tokens: 37, finish: 'stop');
      expect(v.kind, VerdictKind.mismatch);
      expect(v.text, 'ignorata — 37 token');
    });

    test('more than 16 is ignored even if it says length', () async {
      final v = await length(tokens: 37, finish: 'length');
      expect(v.kind, VerdictKind.mismatch);
    });

    test('missing is not reported', () async {
      final v = await length(tokens: null, finish: 'stop');
      expect(v.kind, VerdictKind.unknown);
      expect(v.text, 'non riportata dal server');
      final none = await length(tokens: null, finish: null);
      expect(none.kind, VerdictKind.unknown);
      expect(none.text, 'non riportata dal server');
    });

    test('length without a count is still the cap', () async {
      final v = await length(tokens: null, finish: 'length');
      expect(v.kind, VerdictKind.ok);
      expect(v.text, contains('fermata per limite'));
    });

    test('a reply that ended by itself before 16 proves nothing', () async {
      final v = await length(tokens: 9, finish: 'stop');
      expect(v.kind, VerdictKind.unknown);
      expect(v.text, contains('9 token'));
      expect(v.text, contains('finita da sé'));
    });
  });

  group('the reasoning verdict', () {
    Future<Verdict> reasoning({
      ThinkingMode thinking = ThinkingMode.off,
      Dialect dialect = Dialect.llamacpp,
      String url = _qwenUrl,
      String? content,
      String? reasoning,
      int tokens = 16,
    }) async {
      final http = _FakeHttp(
        onPost: (_, _) => _reply(
          tokens: tokens,
          finish: 'length',
          content: content,
          reasoning: reasoning,
        ),
      );
      return (await _run(
        http,
        params: _chat.copyWith(thinking: thinking),
        dialect: dialect,
        url: url,
      )).reasoning;
    }

    test('off as asked', () async {
      final v = await reasoning(content: '1, 2, 3');
      expect(v.kind, VerdictKind.ok);
      expect(v.text, 'spento come chiesto');
    });

    test('engine ignores the switch', () async {
      final v = await reasoning(content: '1, 2', reasoning: 'Vediamo…');
      expect(v.kind, VerdictKind.mismatch);
      expect(
        v.text,
        'chiesto spento, ma ha ragionato: questo motore ignora l\'interruttore',
      );
    });

    test('closed after 8', () async {
      final v = await reasoning(
        thinking: ThinkingMode.on,
        reasoning: 'Devo contare fino a',
        content: '1, 2, 3, 4',
      );
      expect(v.kind, VerdictKind.ok);
      expect(v.text, 'chiuso dopo 8 token, come chiesto');
    });

    test('a budget that did not close it says so', () async {
      final v = await reasoning(
        thinking: ThinkingMode.on,
        reasoning: 'Devo contare fino a quaranta e separare',
      );
      expect(v.kind, VerdictKind.mismatch);
      expect(v.text, contains('non si è chiuso a 8 token'));
    });

    test(
      'Qwen that answered without reasoning shows no budget at work',
      () async {
        final v = await reasoning(
          thinking: ThinkingMode.on,
          content: '1, 2, 3',
        );
        expect(v.kind, VerdictKind.unknown);
        expect(v.text, contains('senza ragionare'));
      },
    );

    test(
      'on another engine, 16 tokens of thought and no answer are normal',
      () async {
        final v = await reasoning(
          thinking: ThinkingMode.on,
          dialect: Dialect.ollama,
          url: _ollamaUrl,
          reasoning: 'Allora, devo contare',
        );
        expect(v.kind, VerdictKind.unknown);
        expect(
          v.text,
          'acceso: 16 token di pensiero e nessuna risposta, normale con 16 token',
        );
      },
    );

    test('Ollama says its thought as `reasoning`', () async {
      final http = _FakeHttp(
        onPost: (_, _) => _reply(
          tokens: 16,
          finish: 'length',
          reasoning: 'Allora',
          reasoningKey: 'reasoning',
        ),
      );
      final r = await _run(
        http,
        params: _chat.copyWith(thinking: ThinkingMode.off),
        dialect: Dialect.ollama,
        url: _ollamaUrl,
      );
      expect(r.reasoned, isTrue);
      expect(r.reasoning.kind, VerdictKind.mismatch);
    });

    test(
      'the default of the engine that did not reason is only said',
      () async {
        final v = await reasoning(
          thinking: ThinkingMode.engineDefault,
          dialect: Dialect.ollama,
          url: _ollamaUrl,
          content: '1, 2, 3',
        );
        expect(v.kind, VerdictKind.unknown);
      },
    );
  });

  // «Le righe ✓/✗ escono solo dopo aver verificato la forma di /slots».
  group('what Qwen holds for the request (/slots)', () {
    Future<ProbeReport> probe({
      bool verified = false,
      Object? slots,
      ModelParams? params,
    }) {
      final http = _FakeHttp(
        onPost: (_, _) => _reply(tokens: 16, finish: 'length', content: '1'),
        gets: {'$_qwenUrl/slots': slots},
      );
      return _run(
        http,
        slotsVerified: verified,
        params:
            params ??
            _chat.copyWith(
              engines: {LocalAiBackend.llamacpp: const EngineTuning(topK: 20)},
            ),
      );
    }

    test('slots rows are hidden when the probe is built with slotsVerified: '
        'false', () async {
      final r = await probe(slots: _slots());
      expect(r.params, isNull);
      expect(r.paramsVerdict.kind, VerdictKind.unknown);
      expect(
        r.paramsVerdict.text,
        'non verificabile (lettura di /slots non ancora provata)',
      );
      // What it read is kept, for the day the shape is recorded.
      expect(r.slotsRaw, isNotNull);
    });

    test(
      'the default constructor shows the rows: the shape is proved',
      () async {
        final http = _FakeHttp(
          onPost: (_, _) => _reply(tokens: 16, finish: 'length', content: '1'),
          gets: {'$_qwenUrl/slots': _slots()},
        );
        final r = await ParamProbe(http: http).run(
          _chat,
          Dialect.llamacpp,
          url: _qwenUrl,
          model: 'm',
          gate: _FakeGate(),
        );
        expect(r.params, isNotNull);
        expect(r.paramsVerdict.kind, VerdictKind.ok);
      },
    );

    test(
      'with the flag true on a fixture: top_k sent 20, server 40 is ✗',
      () async {
        final r = await probe(
          verified: true,
          slots: _slots(params: {'top_k': 40}),
        );
        final rows = r.params!;
        final topK = rows.singleWhere((f) => f.key == 'top_k');
        expect(topK.kind, VerdictKind.mismatch);
        expect(topK.sent, 20);
        expect(topK.server, 40);
        expect(topK.text, 'top_k: inviato 20, il server usa 40 ✗');
        expect(r.paramsVerdict.kind, VerdictKind.mismatch);
      },
    );

    test('what the server holds as sent is ✓', () async {
      final r = await probe(verified: true, slots: _slots());
      final rows = r.params!;
      expect(
        rows.every((f) => f.kind == VerdictKind.ok),
        isTrue,
        reason: '$rows',
      );
      final keys = rows.map((f) => f.key).toSet();
      expect(keys, containsAll(['temperature', 'top_k', 'n_predict']));
      expect(
        rows.singleWhere((f) => f.key == 'temperature').text,
        'temperature 0,7 ✓',
      );
      expect(
        rows.singleWhere((f) => f.key == 'n_predict').text,
        'n_predict 16 ✓',
      );
      expect(r.paramsVerdict.kind, VerdictKind.ok);
    });

    test('the slot read is the one of the latest task', () async {
      // Slot 0 holds an older request with other numbers: it is not ours.
      final r = await probe(verified: true, slots: _slots());
      expect(r.params!.singleWhere((f) => f.key == 'top_k').server, 20);
    });

    test('a float32 round trip is the same number', () async {
      final r = await probe(
        verified: true,
        params: _chat.copyWith(
          topP: 0.95,
          engines: {LocalAiBackend.llamacpp: const EngineTuning(minP: 0.05)},
        ),
        slots: _slots(),
      );
      final rows = r.params!;
      expect(rows.singleWhere((f) => f.key == 'top_p').kind, VerdictKind.ok);
      expect(rows.singleWhere((f) => f.key == 'min_p').kind, VerdictKind.ok);
    });

    test('a field the server does not report is said, not failed', () async {
      final r = await probe(
        verified: true,
        params: _chat.copyWith(
          engines: {LocalAiBackend.llamacpp: const EngineTuning(typicalP: 0.9)},
        ),
        slots: _slots(),
      );
      final f = r.params!.singleWhere((f) => f.key == 'typical_p');
      expect(f.kind, VerdictKind.unknown);
      expect(f.text, 'typical_p: inviato 0,9, il server non lo riporta');
    });

    test('only what was sent is compared', () async {
      final r = await probe(verified: true, slots: _slots());
      final keys = r.params!.map((f) => f.key);
      expect(keys, isNot(contains('min_p')));
      expect(keys, isNot(contains('typical_p')));
    });

    test('a /slots that does not answer is not a mismatch', () async {
      final r = await probe(verified: true, slots: null);
      expect(r.params, isNull);
      expect(r.paramsVerdict.kind, VerdictKind.unknown);
      expect(r.paramsVerdict.text, contains('non verificabile'));
      expect(r.paramsVerdict.text, contains('/slots'));
    });

    test('a shape that is not the expected one is not a mismatch', () async {
      for (final shape in <Object?>[
        {'slots': []},
        <Object?>[],
        [
          {'id': 0},
        ],
        'nope',
      ]) {
        final r = await probe(verified: true, slots: shape);
        expect(r.params, isNull, reason: '$shape');
        expect(r.paramsVerdict.kind, VerdictKind.unknown);
      }
    });

    test('an engine that is not llama.cpp is not asked for /slots', () async {
      final http = _FakeHttp(
        onPost: (_, _) => _reply(tokens: 16, finish: 'length', content: '1'),
      );
      await _run(http, dialect: Dialect.ds4, url: _ds4Url, slotsVerified: true);
      expect(http.got, isEmpty);
    });
  });

  // The reply of a real llama-server b11081, recorded by the live check of
  // 2026-10-22 (`test/live/model_params_live_check_test.dart`): the probe's own
  // request with every sampler set off the server's default, so a row that is
  // ✓ cannot be the default matching by luck. Four slots; the one that
  // answered is slot 1 (the highest `id_task`), the other three hold older
  // requests of the app with other numbers.
  group('a real /slots of llama-server b11081', () {
    const tuning = EngineTuning(
      topK: 37,
      minP: 0.07,
      typicalP: 0.95,
      repeatPenalty: 1.05,
      repeatLastN: 48,
      dryMultiplier: 0.4,
      dryBase: 1.8,
      dryAllowedLength: 3,
      dryPenaltyLastN: 96,
      xtcProbability: 0.1,
      xtcThreshold: 0.2,
      topNSigma: 2.0,
      dynatempRange: 0.2,
      dynatempExponent: 1.5,
    );
    const sent = ModelParams(
      use: ModelUse.agentStep,
      thinking: ThinkingMode.off,
      answerTokens: TokenLimit.limited(1024),
      temperature: 0.31,
      topP: 0.91,
      seed: 4242,
      presencePenalty: 0.3,
      frequencyPenalty: 0.2,
      engines: {LocalAiBackend.llamacpp: tuning},
    );

    Object? fixture() => jsonDecode(
      File('test/fixtures/llamacpp_slots_b11081.json').readAsStringSync(),
    );

    /// The probe on [slots], through the constructor the app uses.
    Future<ProbeReport> probe(Object? slots, {ModelParams params = sent}) {
      final http = _FakeHttp(
        onPost: (_, _) => _reply(tokens: 16, finish: 'length', content: '1, 2'),
        gets: {'$_qwenUrl/slots': slots},
      );
      return ParamProbe(http: http).run(
        params,
        Dialect.llamacpp,
        url: _qwenUrl,
        model: 'qwen3.8-27b',
        gate: _FakeGate(),
      );
    }

    test('slots fixture parses into field verdicts', () async {
      final r = await probe(fixture());
      final rows = r.params;
      expect(rows, isNotNull, reason: r.paramsVerdict.text);
      expect(rows!.map((f) => f.key).toList(), [
        'temperature',
        'top_k',
        'top_p',
        'min_p',
        'typical_p',
        'repeat_penalty',
        'repeat_last_n',
        'presence_penalty',
        'frequency_penalty',
        'dry_multiplier',
        'dry_base',
        'dry_allowed_length',
        'dry_penalty_last_n',
        'xtc_probability',
        'xtc_threshold',
        'top_n_sigma',
        'dynatemp_range',
        'dynatemp_exponent',
        'seed',
        'n_predict',
      ]);
      for (final f in rows) {
        expect(f.kind, VerdictKind.ok, reason: f.text);
        expect(f.server, isNotNull, reason: f.key);
      }
      expect(r.paramsVerdict.kind, VerdictKind.ok);
      // The server keeps float32: 0,31 comes back as 0.3100000023841858.
      final temperature = rows.firstWhere((f) => f.key == 'temperature');
      expect(temperature.server, isNot(0.31));
      expect(temperature.text, 'temperature 0,31 ✓');
      expect(
        rows.firstWhere((f) => f.key == 'n_predict').text,
        'n_predict 16 ✓',
      );
      expect(rows.firstWhere((f) => f.key == 'seed').text, 'seed 4242 ✓');
    });

    test('the slot read is the one with the highest id_task, not the first '
        'in the list', () async {
      final slots = (fixture() as List).cast<Map<String, Object?>>();
      // Slot 0 is first in the list and holds another request of the app.
      final first = (slots.first['params'] as Map)['top_k'];
      expect(first, 20);
      final r = await probe(slots);
      expect(r.params!.firstWhere((f) => f.key == 'top_k').server, 37);

      // Make slot 0 the latest: the same rows now read ITS parameters, and
      // the request that was sent no longer matches what the server holds.
      final moved = [
        for (final s in slots)
          {...s, 'id_task': s['id'] == 0 ? 999999999 : s['id_task']},
      ];
      final wrong = await probe(moved);
      expect(wrong.paramsVerdict.kind, VerdictKind.mismatch);
      expect(
        wrong.params!.firstWhere((f) => f.key == 'top_k').text,
        'top_k: inviato 37, il server usa 20 ✗',
      );
    });

    test('a value the server does not hold is ✗, with both numbers', () async {
      final r = await probe(
        fixture(),
        params: sent.copyWith(
          engines: {LocalAiBackend.llamacpp: tuning.copyWith(topK: 38)},
        ),
      );
      final topK = r.params!.firstWhere((f) => f.key == 'top_k');
      expect(topK.kind, VerdictKind.mismatch);
      expect(topK.text, 'top_k: inviato 38, il server usa 37 ✗');
      expect(r.paramsVerdict.kind, VerdictKind.mismatch);
      expect(r.paramsVerdict.text, '1 parametro diverso da quello inviato');
    });

    test('the shape is proved: the rows are on by default', () {
      expect(kSlotsReadBackVerified, isTrue);
    });
  });

  group('the engines that report nothing', () {
    test('DS4 and strict OpenAI say non verificabile', () async {
      final ds4 = await _run(
        _FakeHttp(
          onPost: (_, _) => _reply(tokens: 16, finish: 'length', content: '1'),
        ),
        dialect: Dialect.ds4,
        url: _ds4Url,
      );
      expect(ds4.params, isNull);
      expect(ds4.paramsVerdict.kind, VerdictKind.unknown);
      expect(ds4.paramsVerdict.text, contains('non verificabile'));
      expect(ds4.paramsVerdict.text, contains('DS4 non riporta i parametri'));
      expect(ds4.paramsVerdict.text, contains('vale la tabella'));

      final strict = await _run(
        _FakeHttp(
          onPost: (_, _) => _reply(tokens: 16, finish: 'length', content: '1'),
        ),
        dialect: Dialect.openai,
        url: 'http://127.0.0.1:9000',
        engine: LocalAiBackend.custom,
      );
      expect(strict.params, isNull);
      expect(strict.paramsVerdict.kind, VerdictKind.unknown);
      expect(strict.paramsVerdict.text, contains('non verificabile'));
      expect(
        strict.paramsVerdict.text,
        contains('il server non riporta i parametri'),
      );
    });

    test(
      'DS4 reasoning: the sampling is without effect, and it says so',
      () async {
        final on = await _run(
          _FakeHttp(
            onPost: (_, _) =>
                _reply(tokens: 16, finish: 'length', content: '1'),
          ),
          params: _chat.copyWith(thinking: ThinkingMode.on),
          dialect: Dialect.ds4,
          url: _ds4Url,
        );
        expect(
          on.paramsVerdict.text,
          contains(
            'Col ragionamento acceso temperatura e top-p sono senza effetto',
          ),
        );
        final off = await _run(
          _FakeHttp(
            onPost: (_, _) =>
                _reply(tokens: 16, finish: 'length', content: '1'),
          ),
          dialect: Dialect.ds4,
          url: _ds4Url,
        );
        expect(off.paramsVerdict.text, isNot(contains('senza effetto')));
      },
    );
  });

  group('Ollama: the context it runs with', () {
    Future<ProbeReport> probe({
      Object? ps,
      Object? show,
      ModelParams? params,
      String model = 'qwen3:32b',
    }) {
      final http = _FakeHttp(
        onPost: (url, body) => url.endsWith('/api/show')
            ? ProbeHttpResponse(show == null ? 404 : 200, show)
            : _reply(tokens: 16, finish: 'length', content: '1'),
        gets: {'$_ollamaUrl/api/ps': ps},
      );
      return _run(
        http,
        params: params ?? _chat,
        dialect: Dialect.ollama,
        url: _ollamaUrl,
        model: model,
        engine: LocalAiBackend.ollama,
      );
    }

    Object loaded(int? context) => {
      'models': [
        {'name': 'other', 'context_length': 1024},
        {'name': 'qwen3:32b', 'context_length': ?context},
      ],
    };

    test('the context in use, against the agent\'s input budget', () async {
      final r = await probe(ps: loaded(4096));
      expect(r.context, contains('Contesto in uso: 4${_n}096 token'));
      // 24 000 characters at four to a token: 6 000 tokens, over 4 096.
      expect(r.context, contains('24${_n}000 caratteri'));
      expect(r.context, contains('6${_n}000 token'));
      expect(
        r.context,
        contains('oltre il contesto Ollama scorre e perde l\'inizio'),
      );
    });

    test('a model saved without its tag is the one /api/ps lists with '
        '«:latest»', () async {
      final ps = {
        'models': [
          {'name': 'qwen3:latest', 'context_length': 4096},
        ],
      };
      final r = await probe(ps: ps, model: 'qwen3');
      expect(r.context, contains('Contesto in uso: 4${_n}096 token'));
      // Another tag of the same name is another model.
      final other = await probe(ps: ps, model: 'qwen3:32b');
      expect(other.context, contains('non risulta caricato'));
    });

    test('a context that holds the budget says it fits', () async {
      final r = await probe(ps: loaded(32768));
      expect(r.context, contains('32${_n}768 token'));
      expect(r.context, contains('ci sta'));
      expect(r.context, isNot(contains('perde l\'inizio')));
    });

    test('the budget is the Ollama tuning\'s own', () async {
      final r = await probe(
        ps: loaded(4096),
        params: _chat.copyWith(
          engines: {
            LocalAiBackend.ollama: const EngineTuning(contextChars: 8000),
          },
        ),
      );
      expect(r.context, contains('8${_n}000 caratteri'));
      expect(r.context, contains('ci sta'));
    });

    test('Ollama that does not say its context says that', () async {
      final r = await probe(ps: loaded(null));
      expect(r.context, contains('non riporta il contesto'));
    });

    test('a model that is not loaded, or no /api/ps, leaves no line', () async {
      final r = await probe(ps: {'models': []});
      expect(r.context, contains('non risulta caricato'));
      final none = await probe(ps: null);
      expect(none.context, isNotNull);
      expect(none.context, contains('/api/ps'));
    });

    test('only an Ollama is asked for /api/ps', () async {
      final http = _FakeHttp(
        onPost: (_, _) => _reply(tokens: 16, finish: 'length', content: '1'),
      );
      final r = await _run(http);
      expect(http.got.where((u) => u.contains('/api/ps')), isEmpty);
      expect(r.context, isNull);
    });

    test('a model without the thinking capability is told apart', () async {
      final r = await probe(
        ps: loaded(4096),
        show: {
          'capabilities': ['completion', 'tools'],
        },
        params: _chat.copyWith(thinking: ThinkingMode.on),
      );
      expect(r.reasoning.kind, VerdictKind.unknown);
      expect(r.reasoning.text, contains('«thinking»'));
    });

    test('a model that can think is not told apart', () async {
      final r = await probe(
        ps: loaded(4096),
        show: {
          'capabilities': ['completion', 'thinking'],
        },
        params: _chat.copyWith(thinking: ThinkingMode.on),
      );
      expect(r.reasoning.text, isNot(contains('«thinking»')));
    });
  });

  group('what a refusal says', () {
    Future<ProbeReport> refused(
      String body, {
      int status = 400,
      ModelParams? params,
      Dialect dialect = Dialect.llamacpp,
      String url = _qwenUrl,
    }) => _run(
      _FakeHttp(onPost: (_, _) => ProbeHttpResponse(status, body)),
      params:
          params ??
          _chat.copyWith(
            engines: {LocalAiBackend.llamacpp: const EngineTuning(topK: 20)},
          ),
      dialect: dialect,
      url: url,
    );

    test('an HTTP error shows the short body and proves nothing', () async {
      final r = await refused('x' * 500, status: 500);
      expect(r.status, 500);
      expect(r.error, hasLength(lessThanOrEqualTo(201)));
      expect(r.error, endsWith('…'));
      expect(r.length.kind, VerdictKind.unknown);
      expect(r.length.text, contains('HTTP 500'));
      expect(r.reasoning.kind, VerdictKind.unknown);
      expect(r.params, isNull);
      expect(r.refusals, isEmpty);
    });

    test('a 400 that names a key sent says which group it blames', () async {
      final r = await refused('{"error":{"message":"Unknown field top_k"}}');
      expect(r.status, 400);
      expect(r.refusals, hasLength(1));
      expect(r.refusals.single.groups, {ParamGroup.extensions});
      expect(r.refusals.single.keys, {'top_k'});
      expect(r.refusals.single.model, 'qwen3.8-27b');
    });

    test('a 400 that says nothing blames every group that was sent', () async {
      final r = await refused('{"error":"bad request"}');
      expect(r.refusals, hasLength(1));
      expect(r.refusals.single.remembered, isFalse);
      expect(r.refusals.single.groups, contains(ParamGroup.thinking));
      expect(r.refusals.single.groups, contains(ParamGroup.extensions));
    });

    test('a context overflow is nobody\'s parameter', () async {
      final r = await refused(
        '{"error":{"type":"exceed_context_size_error","message":"request '
        '(70000 tokens) exceeds the available context size (65536 tokens)"}}',
      );
      expect(r.refusals, isEmpty);
      expect(r.error, contains('exceeds the available context size'));
    });

    test('a 404 is a missing model or route, not a refusal', () async {
      final r = await refused('model not found', status: 404);
      expect(r.refusals, isEmpty);
      expect(r.status, 404);
    });
  });

  group('the edges of an answer', () {
    Future<ProbeReport> answer(String content, {ModelParams? params}) => _run(
      _FakeHttp(
        onPost: (_, _) =>
            _reply(tokens: 16, finish: 'length', content: content),
      ),
      params: params ?? _chat.copyWith(thinking: ThinkingMode.on),
    );

    test('a thought written inline is reasoning, and what follows is the '
        'answer', () async {
      final r = await answer('<think>Vediamo</think>1, 2, 3');
      expect(r.reasoned, isTrue);
      expect(r.answered, isTrue);
      expect(r.reasoning.text, 'chiuso dopo 8 token, come chiesto');
    });

    test('a thought cut off by the cap has no answer behind it', () async {
      final r = await answer('<think>Vediamo come');
      expect(r.reasoned, isTrue);
      expect(r.answered, isFalse);
      expect(r.reasoning.kind, VerdictKind.mismatch);
    });

    test(
      'an inline thought with the switch off is a thought all the same',
      () async {
        final r = await answer(
          '<think>Vediamo</think>1',
          params: _chat.copyWith(thinking: ThinkingMode.off),
        );
        expect(r.reasoning.kind, VerdictKind.mismatch);
      },
    );

    test('a cancel that fired as the turn came is not a probe', () async {
      final gate = _FakeGate();
      final cancel = ProbeCancel()..cancel();
      final http = _FakeHttp(
        onPost: (_, _) => _reply(tokens: 16, finish: 'length', content: '1'),
      );
      final r = await _run(http, gate: gate, cancel: cancel);
      expect(r.cancelled, isTrue);
      expect(http.posted, isEmpty);
      expect(gate.enters, 0);
    });

    test(
      'a refusal body longer than the classifier reads is still read',
      () async {
        final r = await _run(
          _FakeHttp(onPost: (_, _) => ProbeHttpResponse(400, 'x' * 5000)),
          params: _chat.copyWith(
            engines: {LocalAiBackend.llamacpp: const EngineTuning(topK: 20)},
          ),
        );
        expect(r.status, 400);
        expect(r.refusals.single.remembered, isFalse);
        expect(r.error, hasLength(201));
      },
    );

    test(
      'a 400 with nothing sent that could be given up blames nobody',
      () async {
        // A strict server, thinking left to the engine, no JSON extra: the body
        // carries only the core, which is never given up.
        final r = await _run(
          _FakeHttp(onPost: (_, _) => const ProbeHttpResponse(400, 'bad')),
          params: _chat.copyWith(thinking: ThinkingMode.engineDefault),
          dialect: Dialect.openai,
          url: 'http://127.0.0.1:9000',
          engine: LocalAiBackend.custom,
        );
        expect(r.refusals, isEmpty);
      },
    );

    test(
      'an /api/show that fails leaves the reasoning verdict as it is',
      () async {
        for (final failure in <Object>[
          const ProbeHttpException('no'),
          const ProbeCancelled(),
        ]) {
          final r = await _run(
            _FakeHttp(
              onPost: (url, _) => url.endsWith('/api/show')
                  ? throw failure
                  : _reply(
                      tokens: 16,
                      finish: 'length',
                      reasoning: 'Allora',
                      reasoningKey: 'reasoning',
                    ),
            ),
            params: _chat.copyWith(thinking: ThinkingMode.on),
            dialect: Dialect.ollama,
            url: _ollamaUrl,
            model: 'qwen3:32b',
            engine: LocalAiBackend.ollama,
          );
          expect(
            r.reasoning.text,
            isNot(contains('«thinking»')),
            reason: '$failure',
          );
          expect(r.reasoned, isTrue);
        }
      },
    );

    test('a 200 without a body of choices says nothing it can read', () async {
      final r = await _run(
        _FakeHttp(onPost: (_, _) => const ProbeHttpResponse(200, 'nope')),
      );
      expect(r.status, 200);
      expect(r.length.kind, VerdictKind.unknown);
      expect(r.length.text, 'non riportata dal server');
      expect(r.reasoned, isFalse);
      expect(r.answered, isFalse);
    });
  });

  group('the rows of /slots, summed up', () {
    test('several mismatches are counted', () async {
      final http = _FakeHttp(
        onPost: (_, _) => _reply(tokens: 16, finish: 'length', content: '1'),
        gets: {
          '$_qwenUrl/slots': _slots(params: {'top_k': 40, 'temperature': 0.1}),
        },
      );
      final r = await _run(
        http,
        slotsVerified: true,
        params: _chat.copyWith(
          engines: {LocalAiBackend.llamacpp: const EngineTuning(topK: 20)},
        ),
      );
      expect(r.paramsVerdict.kind, VerdictKind.mismatch);
      expect(r.paramsVerdict.text, '2 parametri diversi da quelli inviati');
    });

    test('one mismatch is said in the singular', () async {
      final http = _FakeHttp(
        onPost: (_, _) => _reply(tokens: 16, finish: 'length', content: '1'),
        gets: {
          '$_qwenUrl/slots': _slots(params: {'top_k': 40}),
        },
      );
      final r = await _run(
        http,
        slotsVerified: true,
        params: _chat.copyWith(
          engines: {LocalAiBackend.llamacpp: const EngineTuning(topK: 20)},
        ),
      );
      expect(r.paramsVerdict.text, '1 parametro diverso da quello inviato');
    });

    test('rows the server does not report prove nothing', () async {
      final http = _FakeHttp(
        onPost: (_, _) => _reply(tokens: 16, finish: 'length', content: '1'),
        gets: {
          '$_qwenUrl/slots': [
            {
              'id': 0,
              'id_task': 1,
              'params': {'something_else': 1},
            },
          ],
        },
      );
      final r = await _run(
        http,
        slotsVerified: true,
        params: _chat.copyWith(
          engines: {LocalAiBackend.llamacpp: const EngineTuning(topK: 20)},
        ),
      );
      expect(r.params, isNotEmpty);
      expect(r.params!.every((f) => f.kind == VerdictKind.unknown), isTrue);
      expect(r.paramsVerdict.kind, VerdictKind.unknown);
    });
  });

  group('the address', () {
    test('probeBaseUrl takes what the transport takes', () {
      expect(probeBaseUrl('http://127.0.0.1:8081'), 'http://127.0.0.1:8081');
      expect(probeBaseUrl(' http://127.0.0.1:8081/ '), 'http://127.0.0.1:8081');
      expect(probeBaseUrl('http://127.0.0.1:8081/v1'), 'http://127.0.0.1:8081');
      expect(
        probeBaseUrl('http://127.0.0.1:8081/v1/'),
        'http://127.0.0.1:8081',
      );
      expect(
        probeBaseUrl('http://127.0.0.1:8081/api'),
        'http://127.0.0.1:8081',
      );
      expect(probeBaseUrl('127.0.0.1:9000'), 'http://127.0.0.1:9000');
      expect(probeBaseUrl('https://example.test/'), 'https://example.test');
    });
  });
}

const _n = '\u00a0';
