// The bridge on the OpenAI wire (spec 2026-11-20-cloud-engine-keys, phase
// 2): OpenAI, Gemini's OpenAI-compatible endpoint and OpenRouter. The body
// passes through with the key as a Bearer, on each service's own path; the
// stream passes through byte for byte while the bridge reads its usage.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:brainiac_plus/core/services/cloud/cloud_bridge_adapter.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_errors.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_spend_ledger.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cloud_bridge_support.dart';

RequestOptions chatAt(CloudProvider p) => RequestOptions(
  method: 'POST',
  path: '${p.baseUrl}/v1/chat/completions',
  responseType: ResponseType.stream,
);

Map<String, Object?> body(String model, {bool stream = true}) => {
  'model': model,
  'messages': [
    {'role': 'user', 'content': 'Ciao'},
  ],
  'stream': stream,
  'max_tokens': 500,
  'reasoning_effort': 'none',
};

Future<Object?> _errorOf(Future<Object?> Function() run) async {
  try {
    await run();
  } catch (e) {
    return e;
  }
  return null;
}

void main() {
  final openai = CloudProviders.openai;
  final gemini = CloudProviders.gemini;
  final openrouter = CloudProviders.openrouter;
  final meta = CloudProviders.meta;

  group('il percorso di ogni servizio, con la chiave come Bearer', () {
    for (final (p, url) in [
      (openai, 'https://api.openai.com/v1/chat/completions'),
      (
        gemini,
        'https://generativelanguage.googleapis.com/v1beta/openai/chat/'
            'completions',
      ),
      (openrouter, 'https://openrouter.ai/api/v1/chat/completions'),
      (meta, 'https://api.meta.ai/v1/chat/completions'),
    ]) {
      test(p.label, () async {
        final inner = FakeInner((_) => openAiFixture('text'));
        final r = await openAiBridge(
          p,
          inner,
        ).fetch(chatAt(p), jsonBody(body(p.defaultModel)), null);
        await textOf(r);
        final seen = inner.seen.single;
        expect(seen.options.uri.toString(), url);
        expect(seen.options.method, 'POST');
        expect(seen.options.headers['Authorization'], 'Bearer $fakeKey');
        expect(seen.options.headers.containsKey('x-api-key'), isFalse);
        expect(
          (seen.json['stream_options'] as Map)['include_usage'],
          isTrue,
          reason: 'the spend is read from the usage chunk',
        );
      });
    }
  });

  test('OpenAI: max_completion_tokens, e «spento» è intensità bassa', () async {
    final inner = FakeInner((_) => openAiFixture('text'));
    await textOf(
      await openAiBridge(
        openai,
        inner,
      ).fetch(chatAt(openai), jsonBody(body('gpt-6.2-sol')), null),
    );
    final sent = inner.seen.single.json;
    expect(sent['max_completion_tokens'], 500);
    expect(sent.containsKey('max_tokens'), isFalse);
    expect(sent['reasoning_effort'], 'low');
  });

  test('Gemini: max_tokens resta, «spento» è il minimo', () async {
    final inner = FakeInner((_) => openAiFixture('text'));
    await textOf(
      await openAiBridge(
        gemini,
        inner,
      ).fetch(chatAt(gemini), jsonBody(body('gemini-3.8-flash')), null),
    );
    final sent = inner.seen.single.json;
    expect(sent['max_tokens'], 500);
    expect(sent['reasoning_effort'], 'minimal');
  });

  test('OpenRouter: il corpo resta com\'è', () async {
    final inner = FakeInner((_) => openAiFixture('openrouter'));
    await textOf(
      await openAiBridge(
        openrouter,
        inner,
      ).fetch(chatAt(openrouter), jsonBody(body('qwen/qwen4-max')), null),
    );
    final sent = inner.seen.single.json;
    expect(sent['max_tokens'], 500);
    expect(sent['reasoning_effort'], 'none');
    expect(sent['model'], 'qwen/qwen4-max');
  });

  test('Meta: max_completion_tokens, «spento» è il minimo, niente stop '
      'né penalità', () async {
    final inner = FakeInner((_) => openAiFixture('text'));
    await textOf(
      await openAiBridge(meta, inner).fetch(
        chatAt(meta),
        jsonBody({
          ...body('muse-spark-1.3'),
          'stop': ['FINE'],
          'frequency_penalty': 0.3,
          'presence_penalty': 0.2,
          'temperature': 0.7,
        }),
        null,
      ),
    );
    final sent = inner.seen.single.json;
    expect(sent['max_completion_tokens'], 500);
    expect(sent.containsKey('max_tokens'), isFalse);
    expect(sent['reasoning_effort'], 'minimal');
    expect(sent.containsKey('stop'), isFalse);
    expect(sent.containsKey('frequency_penalty'), isFalse);
    expect(sent.containsKey('presence_penalty'), isFalse);
    expect(sent['temperature'], 0.7);
  });

  test('Meta: un modello contributor non parte mai', () async {
    final inner = FakeInner((_) => openAiFixture('text'));
    final error = await _errorOf(
      () => openAiBridge(
        meta,
        inner,
      ).fetch(chatAt(meta), jsonBody(body('muse-spark-1.3-contributor')), null),
    );
    expect(inner.seen, isEmpty, reason: 'no byte leaves');
    expect(error, isA<DioException>());
    final cloud = (error! as DioException).error;
    expect(cloud, isA<CloudRejected>());
    expect((cloud! as CloudRejected).status, 400);
  });

  test('lo stream passa com\'è, e la spesa viene dall\'usage', () async {
    final ledger = MemoryLedger();
    CloudSpendRecord? told;
    final bridge = CloudBridgeAdapter(
      provider: openai,
      projectPath: '/p/alfa/',
      keyOf: () => fakeKey,
      ledger: ledger,
      gate: () =>
          const CloudGate(state: BudgetState.ok, capUsd: 20, spentUsd: 0),
      refusalFallback: (_) => false,
      onRecord: (r) => told = r,
      inner: FakeInner((_) => openAiFixture('text')),
      clock: () => DateTime(2026, 11, 21, 12),
    );
    final r = await bridge.fetch(
      chatAt(openai),
      jsonBody(body('gpt-6.2-sol')),
      null,
    );
    expect(await textOf(r), openAiFixtureText('text'));
    await pumpEventQueue();
    final rec = ledger.records.single;
    expect(told, same(rec));
    expect(rec.provider, CloudProviderId.openai);
    expect(rec.project, '/p/alfa');
    expect(rec.model, 'gpt-6.2-sol-2026-09-30');
    expect(rec.usage.inputTokens, 200);
    expect(rec.usage.cacheReadTokens, 1000);
    expect(rec.usage.cacheWriteTokens, 0);
    expect(rec.usage.outputTokens, 300);
    // 200 × 2 + 1000 × 0,10 + 300 × 10, per million.
    expect(rec.usd, closeTo(0.0035, 1e-12));
    expect(rec.estimated, isFalse);
  });

  test('OpenRouter: la spesa è il costo che dice OpenRouter', () async {
    final ledger = MemoryLedger();
    final r = await openAiBridge(
      openrouter,
      FakeInner((_) => openAiFixture('openrouter')),
      ledger: ledger,
    ).fetch(chatAt(openrouter), jsonBody(body('qwen/qwen4-max')), null);
    expect(await textOf(r), openAiFixtureText('openrouter'));
    await pumpEventQueue();
    final rec = ledger.records.single;
    expect(rec.model, 'qwen/qwen4-max');
    expect(rec.usage.inputTokens, 1500);
    expect(rec.usage.cacheReadTokens, 500);
    expect(rec.usage.outputTokens, 100);
    expect(rec.usd, 0.0123);
    expect(rec.estimated, isFalse);
  });

  test('uno stream interrotto: l\'errore arriva, la spesa è stimata', () async {
    final ledger = MemoryLedger();
    final r = await openAiBridge(
      openai,
      FakeInner((_) => openAiFixture('broken')),
      ledger: ledger,
    ).fetch(chatAt(openai), jsonBody(body('gpt-6.2-sol')), null);
    final error = await _errorOf(() => textOf(r));
    expect(error, isA<DioException>());
    expect(
      ((error! as DioException).error! as CloudFailure).message,
      'OpenAI ha chiuso la risposta a metà',
    );
    await pumpEventQueue();
    final rec = ledger.records.single;
    expect(rec.estimated, isTrue);
    expect(rec.usage.outputTokens, greaterThan(0));
    expect(rec.usage.inputTokens, greaterThan(0));
    expect(rec.usd, greaterThan(0));
  });

  test('un errore a metà stream non arriva come risposta', () async {
    final ledger = MemoryLedger();
    final r = await openAiBridge(
      openrouter,
      FakeInner((_) => openAiFixture('error_midstream')),
      ledger: ledger,
    ).fetch(chatAt(openrouter), jsonBody(body('qwen/qwen4-max')), null);
    final error = await _errorOf(() => textOf(r));
    expect(
      ((error! as DioException).error! as CloudFailure).message,
      'OpenRouter: Provider returned error',
    );
    await pumpEventQueue();
    expect(ledger.records.single.estimated, isTrue);
  });

  test('senza stream: il JSON passa, e la spesa', () async {
    final ledger = MemoryLedger();
    final answer = {
      'id': 'chatcmpl-9',
      'object': 'chat.completion',
      'model': 'gemini-3.8-flash',
      'choices': [
        {
          'index': 0,
          'message': {'role': 'assistant', 'content': 'Ciao!'},
          'finish_reason': 'stop',
        },
      ],
      'usage': {
        'prompt_tokens': 1000,
        'completion_tokens': 200,
        'total_tokens': 1200,
      },
    };
    final r =
        await openAiBridge(
          gemini,
          FakeInner((_) => jsonAnswer(200, answer)),
          ledger: ledger,
        ).fetch(
          chatAt(gemini),
          jsonBody(body('gemini-3.8-flash', stream: false)),
          null,
        );
    expect(jsonDecode(await textOf(r)), answer);
    await pumpEventQueue();
    final rec = ledger.records.single;
    expect(rec.usage.inputTokens, 1000);
    expect(rec.usage.outputTokens, 200);
    // 1000 × 0,75 + 200 × 3,75 per million, before 2027.
    expect(rec.usd, closeTo(0.0015, 1e-12));
  });

  group('gli errori di ogni servizio', () {
    Future<CloudFailure> failure(
      CloudProvider p,
      int status,
      Object answer,
    ) async {
      final error = await _errorOf(
        () => openAiBridge(
          p,
          FakeInner((_) => jsonAnswer(status, answer)),
        ).fetch(chatAt(p), jsonBody(body(p.defaultModel)), null),
      );
      final dio = error! as DioException;
      expect(
        dio.type,
        DioExceptionType.connectionError,
        reason: 'handed over to the local engine',
      );
      expect('$error', isNot(contains(fakeKey)));
      return dio.error! as CloudFailure;
    }

    test('401: la chiave', () async {
      final f = await failure(openai, 401, {
        'error': {
          'message': 'Incorrect API key provided',
          'type': 'invalid_request_error',
          'code': 'invalid_api_key',
        },
      });
      expect(
        f.message,
        'Chiave non valida: controlla OPENAI_API_KEY nel .env del progetto',
      );
    });

    test('Gemini: un 400 «API key not valid» è la chiave', () async {
      final f = await failure(gemini, 400, [
        {
          'error': {
            'code': 400,
            'message': 'API key not valid. Please pass a valid API key.',
            'status': 'INVALID_ARGUMENT',
          },
        },
      ]);
      expect(
        f.message,
        'Chiave non valida: controlla GEMINI_API_KEY nel .env del progetto',
      );
    });

    test('OpenAI: insufficient_quota è credito esaurito', () async {
      final f = await failure(openai, 429, {
        'error': {
          'message': 'You exceeded your current quota.',
          'type': 'insufficient_quota',
          'code': 'insufficient_quota',
        },
      });
      expect(
        f.message,
        'Credito esaurito: ricarica su '
        'platform.openai.com/settings/organization/billing/overview',
      );
    });

    test('OpenRouter 402: credito esaurito', () async {
      final f = await failure(openrouter, 402, {
        'error': {'code': 402, 'message': 'Insufficient credits'},
      });
      expect(
        f.message,
        'Credito esaurito: ricarica su openrouter.ai/settings/credits',
      );
    });
  });

  test('GET /v1/models risponde dal catalogo, senza rete', () async {
    final inner = FakeInner((_) => throw StateError('no network'));
    final r = await openAiBridge(openrouter, inner).fetch(
      RequestOptions(method: 'GET', path: '${openrouter.baseUrl}/v1/models'),
      null,
      null,
    );
    final ids = [
      for (final m in (jsonDecode(await textOf(r)) as Map)['data'] as List)
        (m as Map)['id'],
    ];
    expect(ids, [for (final m in openrouter.models) m.id]);
    expect(inner.seen, isEmpty);
  });

  group('verifyCloudKey: Bearer sul percorso del servizio', () {
    for (final (p, url) in [
      (openai, 'https://api.openai.com/v1/models'),
      (
        gemini,
        'https://generativelanguage.googleapis.com/v1beta/openai/models',
      ),
      (openrouter, 'https://openrouter.ai/api/v1/key'),
    ]) {
      test(p.label, () async {
        final inner = FakeInner((_) => jsonAnswer(200, {'data': []}));
        expect(
          await verifyCloudKey(p, fakeKey, adapter: inner),
          KeyCheck.valid,
        );
        final seen = inner.seen.single;
        expect(seen.options.method, 'GET');
        expect(seen.options.uri.toString(), url);
        expect(seen.options.headers['Authorization'], 'Bearer $fakeKey');
      });
    }

    test('401 e il 400 di Gemini: non valida', () async {
      expect(
        await verifyCloudKey(
          openai,
          fakeKey,
          adapter: FakeInner((_) => jsonAnswer(401, {'error': {}})),
        ),
        KeyCheck.invalid,
      );
      expect(
        await verifyCloudKey(
          gemini,
          fakeKey,
          adapter: FakeInner(
            (_) => jsonAnswer(400, [
              {
                'error': {'message': 'API key not valid.'},
              },
            ]),
          ),
        ),
        KeyCheck.invalid,
      );
    });
  });

  group('una risposta senza stream non aspetta per sempre', () {
    ResponseBody hanging() =>
        ResponseBody(StreamController<Uint8List>().stream, 200);

    RequestOptions quick(CloudProvider p) => RequestOptions(
      method: 'POST',
      path: '${p.baseUrl}/v1/chat/completions',
      responseType: ResponseType.stream,
      receiveTimeout: const Duration(milliseconds: 100),
    );

    for (final p in [CloudProviders.anthropic, openai]) {
      test(p.label, () async {
        final ledger = MemoryLedger();
        final error = await _errorOf(
          () =>
              (p == CloudProviders.anthropic
                      ? bridge(FakeInner((_) => hanging()), ledger: ledger)
                      : openAiBridge(
                          p,
                          FakeInner((_) => hanging()),
                          ledger: ledger,
                        ))
                  .fetch(
                    quick(p),
                    jsonBody(body(p.defaultModel, stream: false)),
                    null,
                  )
                  .timeout(const Duration(seconds: 5)),
        );
        expect(error, isA<DioException>());
        expect(
          ((error! as DioException).error! as CloudFailure).message,
          '${p.label} non risponde più',
        );
        await pumpEventQueue();
        expect(ledger.records.single.estimated, isTrue);
      });
    }

    test('e si annulla', () async {
      final cancel = Completer<void>();
      final pending = openAiBridge(openai, FakeInner((_) => hanging())).fetch(
        chatAt(openai),
        jsonBody(body('gpt-6.2-sol', stream: false)),
        cancel.future,
      );
      cancel.complete();
      final error = await _errorOf(
        () => pending.timeout(const Duration(seconds: 5)),
      );
      expect((error! as DioException).type, DioExceptionType.cancel);
    });
  });

  group('reindirizzamenti e modelli che non ci sono', () {
    test('nessuna richiesta segue un reindirizzamento', () async {
      final a = FakeInner((_) => sseFixture('text'));
      await textOf(
        await bridge(a).fetch(chatOptions(), jsonBody(chatBody()), null),
      );
      final o = FakeInner((_) => openAiFixture('text'));
      await textOf(
        await openAiBridge(
          openai,
          o,
        ).fetch(chatAt(openai), jsonBody(body('gpt-6.2-sol')), null),
      );
      final k = FakeInner((_) => jsonAnswer(200, {'data': []}));
      await verifyCloudKey(openrouter, fakeKey, adapter: k);
      for (final seen in [a.seen.single, o.seen.single, k.seen.single]) {
        expect(seen.options.followRedirects, isFalse);
      }
    });

    test('un reindirizzamento passa al locale, senza la chiave', () async {
      final error = await _errorOf(
        () => openAiBridge(
          openai,
          FakeInner(
            (_) => ResponseBody.fromString(
              '',
              307,
              headers: {
                'location': ['https://altrove.example/v1/chat/completions'],
              },
            ),
          ),
        ).fetch(chatAt(openai), jsonBody(body('gpt-6.2-sol')), null),
      );
      final dio = error! as DioException;
      expect(dio.type, DioExceptionType.connectionError);
      expect(
        (dio.error! as CloudFailure).message,
        'OpenAI ha risposto con un reindirizzamento: la chiave non lo segue',
      );
      expect('$dio', isNot(contains(fakeKey)));
    });

    test(
      'un modello che il servizio non ha: si passa al locale e si dice',
      () async {
        final error = await _errorOf(
          () => bridge(
            FakeInner(
              (_) => jsonAnswer(404, {
                'type': 'error',
                'error': {
                  'type': 'not_found_error',
                  'message': 'model: claude-opus-5-5',
                },
              }),
            ),
          ).fetch(chatOptions(), jsonBody(chatBody()), null),
        );
        final dio = error! as DioException;
        expect(dio.type, DioExceptionType.connectionError);
        expect(
          (dio.error! as CloudFailure).message,
          'Anthropic non ha il modello claude-opus-5-5: sceglilo di nuovo in '
          '«Motore AI»',
        );
      },
    );
  });
}
