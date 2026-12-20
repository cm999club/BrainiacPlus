import 'dart:convert';
import 'dart:typed_data';

import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_bridge_adapter.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_spend_ledger.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cloud/cloud_bridge_support.dart';

const _local = 'http://127.0.0.1:8081';

/// The local reserve's answer, as an OpenAI stream.
ResponseBody _localStream(String text) => ResponseBody(
  Stream.fromIterable([
    Uint8List.fromList(
      utf8.encode(
        'data: ${jsonEncode({
          'choices': [
            {
              'index': 0,
              'delta': {'content': text},
            },
          ],
        })}\n\n'
        'data: ${jsonEncode({
          'choices': [
            {'index': 0, 'delta': <String, Object>{}, 'finish_reason': 'stop'},
          ],
        })}\n\ndata: [DONE]\n\n',
      ),
    ),
  ]),
  200,
  headers: {
    Headers.contentTypeHeader: ['text/event-stream'],
  },
);

OllamaService _client(
  FakeInner inner, {
  CloudGate gate = const CloudGate(
    state: BudgetState.ok,
    capUsd: 20,
    spentUsd: 0,
  ),
  void Function(FailoverEvent)? onFailover,
}) => OllamaService(
  baseUrl: CloudProviders.anthropic.baseUrl,
  model: 'claude-opus-5-5',
  fallbackBaseUrl: _local,
  fallbackModel: 'qwen3.8-27b',
  onFailover: onFailover,
  httpClientAdapter: bridge(inner, gate: gate),
);

void main() {
  test('una chiamata cloud parte come Messages, senza campionamento', () async {
    final inner = FakeInner((_) => sseFixture('text'));
    final out = await _client(inner).chatStream(
      [ChatMessage.user('Ciao')],
      params: const ModelParams(
        use: ModelUse.chatReply,
        temperature: 0.2,
        thinking: ThinkingMode.on,
      ),
    ).join();
    expect(out, 'Ciao, mondo');
    final seen = inner.seen.single;
    expect(
      seen.options.uri.toString(),
      'https://api.anthropic.com/v1/messages',
    );
    expect(seen.json.containsKey('temperature'), isFalse);
    expect(seen.json['thinking'], {
      'type': 'adaptive',
      'display': 'summarized',
    });
  });

  test('l\'uso del cloud dice quanti token venivano dalla cache', () async {
    final inner = FakeInner((_) => sseFixture('text'));
    final client = _client(inner);
    await client.chatStream([ChatMessage.user('Ciao')]).join();
    expect(client.lastUsage?.promptCached, 1000);
    expect(client.lastUsage?.promptTokens, 1150);
    expect(client.lastUsage?.completionTokens, 42);
  });

  test('una chiave rifiutata passa alla riserva locale, col motivo', () async {
    final events = <FailoverEvent>[];
    final inner = FakeInner(
      (s) => s.options.uri.origin == _local
          ? _localStream('dal locale')
          : jsonAnswer(401, {
              'type': 'error',
              'error': {'type': 'authentication_error', 'message': 'bad'},
            }),
    );
    final client = _client(inner, onFailover: events.add);
    final out = await client.chatStream([ChatMessage.user('Ciao')]).join();
    expect(out, 'dal locale');
    expect(client.lastBackendUrl, _local);
    expect(
      events.single.cause,
      'Chiave non valida: controlla ANTHROPIC_API_KEY nel .env del progetto',
    );
  });

  test('il tetto ferma la chiamata, e non tocca la riserva', () async {
    final inner = FakeInner((_) => _localStream('non dovrebbe'));
    final client = _client(
      inner,
      gate: const CloudGate(
        state: BudgetState.capReached,
        capUsd: 20,
        spentUsd: 20.5,
      ),
    );
    await expectLater(
      client.chatStream([ChatMessage.user('Ciao')]).join(),
      throwsA(
        isA<CloudCapException>()
            .having((e) => e.capUsd, 'capUsd', 20)
            .having((e) => e.spentUsd, 'spentUsd', 20.5)
            .having(
              (e) => e.message,
              'message',
              'Tetto mensile di 20,00 \$ raggiunto per questo progetto',
            ),
      ),
    );
    expect(inner.seen, isEmpty);
  });

  test('copyWithModel resta sul ponte, col modello nuovo', () async {
    final inner = FakeInner((_) => sseFixture('text'));
    final haiku = _client(inner).copyWithModel('claude-haiku-5-5');
    expect(haiku.model, 'claude-haiku-5-5');
    expect(haiku.fallbackBaseUrl, _local);
    await haiku.chatStream([ChatMessage.user('Ciao')]).join();
    expect(inner.seen.single.json['model'], 'claude-haiku-5-5');
  });

  test(
    'OpenRouter col trasporto vero: testo, uso e il commento ignorato',
    () async {
      final inner = FakeInner((_) => openAiFixture('openrouter'));
      final client = OllamaService(
        baseUrl: CloudProviders.openrouter.baseUrl,
        model: 'qwen/qwen4-max',
        fallbackBaseUrl: _local,
        fallbackModel: 'qwen3.8-27b',
        httpClientAdapter: openAiBridge(CloudProviders.openrouter, inner),
      );
      final out = await client.chatStream([ChatMessage.user('Ciao')]).join();
      expect(out, 'Ciao!');
      expect(client.lastUsage?.promptTokens, 2000);
      expect(client.lastUsage?.promptCached, 500);
      expect(client.lastUsage?.completionTokens, 100);
      expect(
        inner.seen.single.options.uri.toString(),
        'https://openrouter.ai/api/v1/chat/completions',
      );
    },
  );

  test('Gemini: una chiave rifiutata passa alla riserva locale', () async {
    final events = <FailoverEvent>[];
    final inner = FakeInner(
      (s) => s.options.uri.origin == _local
          ? _localStream('dal locale')
          : jsonAnswer(400, [
              {
                'error': {'code': 400, 'message': 'API key not valid.'},
              },
            ]),
    );
    final client = OllamaService(
      baseUrl: CloudProviders.gemini.baseUrl,
      model: 'gemini-3.8-flash',
      fallbackBaseUrl: _local,
      fallbackModel: 'qwen3.8-27b',
      onFailover: events.add,
      httpClientAdapter: openAiBridge(CloudProviders.gemini, inner),
    );
    final out = await client.chatStream([ChatMessage.user('Ciao')]).join();
    expect(out, 'dal locale');
    expect(
      events.single.cause,
      'Chiave non valida: controlla GEMINI_API_KEY nel .env del progetto',
    );
  });

  test('il modello dei Consumi è quello che ha risposto', () async {
    // The server-side fallback answers with another model.
    final client = _client(FakeInner((_) => sseFixture('fallback')));
    await client.chatStream([ChatMessage.user('Ciao')]).join();
    expect(client.lastModel, 'claude-opus-4-8');
  });

  test('le etichette conoscono i servizi cloud', () {
    expect(
      LocalAiPresets.labelForUrl('https://api.anthropic.com'),
      'Anthropic',
    );
    expect(LocalAiPresets.labelForUrl('https://api.openai.com'), 'OpenAI');
    expect(
      LocalAiPresets.labelForUrl('https://generativelanguage.googleapis.com'),
      'Gemini',
    );
    expect(LocalAiPresets.labelForUrl('https://openrouter.ai'), 'OpenRouter');
    expect(
      LocalAiPresets.labelForUrl(LocalAiPresets.ds4BaseUrl),
      'DwarfStar (DS4)',
    );
  });
}
