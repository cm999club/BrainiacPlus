import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/cloud/cloud_bridge_adapter.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_errors.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_spend_ledger.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cloud_bridge_support.dart';

void main() {
  test('un\'altra origine passa identica: è la riserva locale', () async {
    final inner = FakeInner((_) => jsonAnswer(200, {'ok': true}));
    final local = RequestOptions(
      method: 'POST',
      path: 'http://127.0.0.1:8081/v1/chat/completions',
    );
    await bridge(inner).fetch(local, jsonBody({'model': 'qwen'}), null);
    expect(inner.seen.single.options, same(local));
    expect(inner.seen.single.json, {'model': 'qwen'});
  });

  test('l\'elenco dei modelli viene dal catalogo, senza rete', () async {
    final inner = FakeInner((_) => throw StateError('nessuna rete'));
    final answer = await bridge(inner).fetch(
      RequestOptions(
        method: 'GET',
        path: 'https://api.anthropic.com/v1/models',
      ),
      null,
      null,
    );
    expect(answer.statusCode, 200);
    final json = jsonDecode(await textOf(answer)) as Map;
    expect(
      (json['data'] as List).map((m) => (m as Map)['id']),
      CloudProviders.anthropic.models.map((m) => m.id),
    );
    expect(inner.seen, isEmpty);
  });

  test('un altro percorso sull\'origine cloud: 404 locale', () async {
    final inner = FakeInner((_) => throw StateError('nessuna rete'));
    final answer = await bridge(inner).fetch(
      RequestOptions(method: 'GET', path: 'https://api.anthropic.com/api/tags'),
      null,
      null,
    );
    expect(answer.statusCode, 404);
    expect(inner.seen, isEmpty);
  });

  test('senza chiave: errore di connessione, si passa al locale', () async {
    final inner = FakeInner((_) => sseFixture('text'));
    await expectLater(
      bridge(inner, key: null).fetch(chatOptions(), jsonBody(chatBody()), null),
      throwsA(
        isA<DioException>()
            .having((e) => e.type, 'type', DioExceptionType.connectionError)
            .having(
              (e) => e.error.toString(),
              'error',
              'Manca ANTHROPIC_API_KEY nel .env del progetto',
            ),
      ),
    );
    expect(inner.seen, isEmpty);
  });

  test('al tetto la chiamata non parte e non passa al locale', () async {
    final inner = FakeInner((_) => sseFixture('text'));
    await expectLater(
      bridge(
        inner,
        gate: const CloudGate(
          state: BudgetState.capReached,
          capUsd: 20,
          spentUsd: 20.4,
        ),
      ).fetch(chatOptions(), jsonBody(chatBody()), null),
      throwsA(
        isA<DioException>()
            .having(
              (e) => e.type,
              'type',
              isNot(DioExceptionType.connectionError),
            )
            .having((e) => e.error, 'error', isA<CloudCapReached>()),
      ),
    );
    expect(inner.seen, isEmpty);
  });

  test('la richiesta: Messages, chiave, versione e ripiego', () async {
    final inner = FakeInner((_) => sseFixture('text'));
    final answer = await bridge(
      inner,
      refusalFallback: true,
    ).fetch(chatOptions(), jsonBody(chatBody()), null);
    await textOf(answer);
    final seen = inner.seen.single;
    expect(seen.options.method, 'POST');
    expect(
      seen.options.uri.toString(),
      'https://api.anthropic.com/v1/messages',
    );
    expect(seen.options.headers['x-api-key'], fakeKey);
    expect(seen.options.headers['anthropic-version'], '2026-10-21');
    expect(
      seen.options.headers['anthropic-beta'],
      'server-side-fallback-2026-07-01',
    );
    expect(seen.json['system'], 'Sei un assistente.');
    expect(seen.json['fallbacks'], 'default');
    expect(seen.json['cache_control'], {'type': 'ephemeral'});
    expect(seen.json.containsKey('stream_options'), isFalse);
  });

  test('stream: i chunk tradotti, l\'uso, poi [DONE]', () async {
    final inner = FakeInner((_) => sseFixture('text'));
    final answer = await bridge(
      inner,
    ).fetch(chatOptions(), jsonBody(chatBody()), null);
    expect(answer.statusCode, 200);
    final text = await textOf(answer);
    final events = [
      for (final line in const LineSplitter().convert(text))
        if (line.startsWith('data: ')) line.substring(6),
    ];
    expect(events.last, '[DONE]');
    final chunks = [
      for (final e in events.take(events.length - 1)) jsonDecode(e) as Map,
    ];
    final content = [
      for (final c in chunks)
        if ((c['choices'] as List).isNotEmpty)
          ((c['choices'] as List).first as Map)['delta']?['content'],
    ].whereType<String>();
    expect(content.join(), 'Ciao, mondo');
    expect(chunks.last['usage'], isA<Map>());
    expect((chunks.last['usage'] as Map)['completion_tokens'], 42);
  });

  test('non in streaming: un chat.completion intero', () async {
    final inner = FakeInner((_) => sseFixture('tool_use'));
    final answer = await bridge(
      inner,
    ).fetch(chatOptions(), jsonBody(chatBody(stream: false)), null);
    final json = jsonDecode(await textOf(answer)) as Map;
    final message = ((json['choices'] as List).single as Map)['message'] as Map;
    expect(message['content'], 'Leggo due file.');
    expect((message['tool_calls'] as List), hasLength(2));
    expect(inner.seen.single.json['stream'], isTrue);
  });

  group('errori HTTP', () {
    test('401: connessione rifiutata con il motivo, per la riserva', () async {
      final inner = FakeInner(
        (_) => jsonAnswer(401, {
          'type': 'error',
          'error': {
            'type': 'authentication_error',
            'message': 'invalid x-api-key',
          },
        }),
      );
      await expectLater(
        bridge(inner).fetch(chatOptions(), jsonBody(chatBody()), null),
        throwsA(
          isA<DioException>()
              .having((e) => e.type, 'type', DioExceptionType.connectionError)
              .having((e) => e.error, 'error', isA<CloudUnavailable>()),
        ),
      );
    });

    test('400: torna al trasporto come errore HTTP', () async {
      final inner = FakeInner(
        (_) => jsonAnswer(400, {
          'type': 'error',
          'error': {
            'type': 'invalid_request_error',
            'message': 'prompt is too long: 250000 tokens > 200000 maximum',
          },
        }),
      );
      final answer = await bridge(
        inner,
      ).fetch(chatOptions(), jsonBody(chatBody()), null);
      expect(answer.statusCode, 400);
      expect(await textOf(answer), contains('prompt is too long'));
    });

    test('rete giù: Anthropic non raggiungibile', () async {
      final inner = FakeInner(
        (_) => throw const SocketException('Connection refused'),
      );
      await expectLater(
        bridge(inner).fetch(chatOptions(), jsonBody(chatBody()), null),
        throwsA(
          isA<DioException>()
              .having((e) => e.type, 'type', DioExceptionType.connectionError)
              .having(
                (e) => e.error.toString(),
                'error',
                'Anthropic non raggiungibile',
              ),
        ),
      );
    });
  });

  group('la spesa', () {
    test('una riga a fine stream, al prezzo di listino', () async {
      final ledger = MemoryLedger();
      final seen = <CloudSpendRecord>[];
      final inner = FakeInner((_) => sseFixture('text'));
      await textOf(
        await bridge(
          inner,
          ledger: ledger,
          onRecord: seen.add,
        ).fetch(chatOptions(), jsonBody(chatBody()), null),
      );
      final r = ledger.records.single;
      expect(r.project, '/p/alfa');
      expect(r.model, 'claude-opus-5-5');
      expect(r.usage.inputTokens, 120);
      expect(r.usage.cacheReadTokens, 1000);
      expect(r.usage.outputTokens, 42);
      expect(
        r.usd,
        closeTo((120 * 4 + 30 * 5 + 1000 * 0.2 + 42 * 20) / 1e6, 1e-12),
      );
      expect(r.estimated, isFalse);
      expect(seen.single, same(r));
    });

    test('il ripiego si paga per iterazione, sul suo modello', () async {
      final ledger = MemoryLedger();
      final inner = FakeInner((_) => sseFixture('fallback'));
      await textOf(
        await bridge(
          inner,
          ledger: ledger,
        ).fetch(chatOptions(), jsonBody(chatBody()), null),
      );
      final r = ledger.records.single;
      expect(r.model, 'claude-opus-4-8');
      expect(r.usd, closeTo((300 * 4 + 300 * 5 + 10 * 25) / 1e6, 1e-12));
    });

    test('uno stream rotto si registra lo stesso, stimato', () async {
      final ledger = MemoryLedger();
      final inner = FakeInner((_) => sseFixture('error_midstream'));
      final answer = await bridge(
        inner,
        ledger: ledger,
      ).fetch(chatOptions(), jsonBody(chatBody()), null);
      await expectLater(
        textOf(answer),
        throwsA(
          isA<DioException>().having(
            (e) => e.error.toString(),
            'error',
            'Anthropic è sovraccarico',
          ),
        ),
      );
      final r = ledger.records.single;
      expect(r.estimated, isTrue);
      expect(r.usage.inputTokens, 90);
      expect(r.usage.outputTokens, 'Inizio della risposta'.length ~/ 4);
    });

    test('un registro che non scrive non fa fallire la chiamata', () async {
      final ledger = MemoryLedger()..failAppend = true;
      final inner = FakeInner((_) => sseFixture('text'));
      final text = await textOf(
        await bridge(
          inner,
          ledger: ledger,
        ).fetch(chatOptions(), jsonBody(chatBody()), null),
      );
      expect(text, contains('[DONE]'));
    });
  });

  test(
    'un rifiuto di tutta la catena chiude lo stream col suo testo',
    () async {
      final inner = FakeInner((_) => sseFixture('refusal'));
      final answer = await bridge(
        inner,
      ).fetch(chatOptions(), jsonBody(chatBody()), null);
      await expectLater(
        textOf(answer),
        throwsA(
          isA<DioException>().having(
            (e) => e.error.toString(),
            'error',
            'Claude ha rifiutato la richiesta (categoria: cyber)',
          ),
        ),
      );
    },
  );

  group('verifyCloudKey', () {
    test('200 valida, 401 non valida, rete giù, altro', () async {
      Future<KeyCheck> check(Upstream answer) => verifyCloudKey(
        CloudProviders.anthropic,
        fakeKey,
        adapter: FakeInner(answer),
      );
      expect(await check((_) => jsonAnswer(200, {'data': []})), KeyCheck.valid);
      expect(await check((_) => jsonAnswer(401, {})), KeyCheck.invalid);
      expect(await check((_) => jsonAnswer(403, {})), KeyCheck.invalid);
      expect(
        await check((_) => throw const SocketException('down')),
        KeyCheck.offline,
      );
      expect(await check((_) => jsonAnswer(500, {})), KeyCheck.error);
    });

    test('chiede l\'elenco dei modelli con la chiave, gratis', () async {
      final inner = FakeInner((_) => jsonAnswer(200, {'data': []}));
      await verifyCloudKey(CloudProviders.anthropic, fakeKey, adapter: inner);
      final seen = inner.seen.single;
      expect(seen.options.method, 'GET');
      expect(
        seen.options.uri.toString(),
        'https://api.anthropic.com/v1/models',
      );
      expect(seen.options.headers['x-api-key'], fakeKey);
      expect(seen.options.headers['anthropic-version'], '2026-10-21');
    });
  });
}
