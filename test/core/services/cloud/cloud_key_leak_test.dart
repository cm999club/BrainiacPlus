import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/cloud/cloud_bridge_adapter.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_errors.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_spend_ledger.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cloud_bridge_support.dart';

/// The key must never show up anywhere the bridge writes or throws: not in
/// an exception, not in the options an exception carries, not in a ledger
/// line, not in a chunk.
void main() {
  final everything = StringBuffer();

  void record(Object? o) => everything.writeln(o);

  Future<void> drive(Upstream upstream, {CloudGate? gate, String? key}) async {
    final ledger = MemoryLedger();
    try {
      final answer = await bridge(
        FakeInner(upstream),
        ledger: ledger,
        key: key ?? fakeKey,
        gate:
            gate ??
            const CloudGate(state: BudgetState.ok, capUsd: 20, spentUsd: 0),
      ).fetch(chatOptions(), jsonBody(chatBody()), null);
      record(await textOf(answer));
    } on DioException catch (e) {
      record(e);
      record(e.error);
      record(e.message);
      record(e.requestOptions.headers);
      record(e.requestOptions.uri);
      record(e.requestOptions.data);
    }
    for (final r in ledger.records) {
      record(jsonEncode(r.toJson()));
    }
  }

  test('in nessuna strada compare la chiave', () async {
    await drive((_) => sseFixture('text'));
    await drive((_) => sseFixture('tool_use'));
    await drive((_) => sseFixture('refusal'));
    await drive((_) => sseFixture('error_midstream'));
    await drive(
      (_) => jsonAnswer(401, {
        'error': {'message': 'bad key'},
      }),
    );
    await drive(
      (_) => jsonAnswer(400, {
        'error': {'message': 'bad request'},
      }),
    );
    await drive(
      (_) => jsonAnswer(529, {
        'error': {'message': 'overloaded'},
      }),
    );
    await drive((_) => throw const SocketException('Connection refused'));
    await drive(
      (_) => sseFixture('text'),
      gate: const CloudGate(
        state: BudgetState.capReached,
        capUsd: 20,
        spentUsd: 21,
      ),
    );
    final all = everything.toString();
    expect(all, isNotEmpty);
    expect(all, isNot(contains(fakeKey)));
    expect(all, isNot(contains('LEAKCHECK')));
  });

  test('anche sul filo OpenAI la chiave non compare', () async {
    final seen = StringBuffer();
    Future<void> driveWire(CloudProvider p, Upstream upstream) async {
      final ledger = MemoryLedger();
      try {
        final answer =
            await openAiBridge(p, FakeInner(upstream), ledger: ledger).fetch(
              RequestOptions(
                method: 'POST',
                path: '${p.baseUrl}/v1/chat/completions',
                responseType: ResponseType.stream,
              ),
              jsonBody({...chatBody(), 'model': p.defaultModel}),
              null,
            );
        seen.writeln(await textOf(answer));
      } on DioException catch (e) {
        seen
          ..writeln(e)
          ..writeln(e.error)
          ..writeln(e.requestOptions.headers)
          ..writeln(e.requestOptions.uri);
      }
      for (final r in ledger.records) {
        seen.writeln(jsonEncode(r.toJson()));
      }
    }

    for (final p in [
      CloudProviders.openai,
      CloudProviders.gemini,
      CloudProviders.openrouter,
    ]) {
      await driveWire(p, (_) => openAiFixture('text'));
      await driveWire(p, (_) => openAiFixture('error_midstream'));
      await driveWire(p, (_) => openAiFixture('broken'));
      await driveWire(
        p,
        (_) => jsonAnswer(401, {
          'error': {'message': 'bad key'},
        }),
      );
      await driveWire(p, (_) => throw const SocketException('refused'));
    }
    final all = seen.toString();
    expect(all, isNotEmpty);
    expect(all, isNot(contains(fakeKey)));
    expect(all, isNot(contains('LEAKCHECK')));
  });

  test(
    'una chiave con un carattere invisibile non arriva in un errore',
    () async {
      final inner = FakeInner((_) => sseFixture('text'));
      Object? error;
      try {
        await bridge(
          inner,
          key: 'sk-ant-test-LEAKCHECK\u200b0001',
        ).fetch(chatOptions(), jsonBody(chatBody()), null);
      } catch (e) {
        error = e;
      }
      expect(error, isA<DioException>());
      final dio = error! as DioException;
      expect('$dio ${dio.error} ${dio.message}', isNot(contains('LEAKCHECK')));
      expect(
        (dio.error! as CloudFailure).message,
        'ANTHROPIC_API_KEY ha caratteri non validi (uno spazio invisibile?): '
        'ricopiala nel .env del progetto',
      );
      expect(inner.seen, isEmpty, reason: 'nothing left the machine');
    },
  );

  test('un errore grezzo dello strato di rete non porta la chiave', () async {
    Object? error;
    try {
      await bridge(
        FakeInner(
          (_) => throw const FormatException(
            'Invalid HTTP header field value: "$fakeKey"',
          ),
        ),
      ).fetch(chatOptions(), jsonBody(chatBody()), null);
    } catch (e) {
      error = e;
    }
    expect(error, isA<DioException>());
    final dio = error! as DioException;
    expect(dio.type, DioExceptionType.connectionError);
    expect('$dio ${dio.error} ${dio.message}', isNot(contains('LEAKCHECK')));
  });
}
