import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Anthropic', () {
    const a = CloudProviders.anthropic;

    test('dove si parla, dove sta la chiave, dove si paga', () {
      expect(a.id, CloudProviderId.anthropic);
      expect(a.label, 'Anthropic');
      expect(a.baseUrl, 'https://api.anthropic.com');
      expect(a.envVar, 'ANTHROPIC_API_KEY');
      expect(a.keysUrl, 'https://platform.claude.com/settings/keys');
      expect(a.billingUrl, 'https://platform.claude.com/settings/billing');
      expect(a.wire, CloudWire.anthropicMessages);
    });

    test('i quattro modelli del menu, Opus 5.5 per primo scelto', () {
      expect(a.models.map((m) => m.id), [
        'claude-fable-5-2',
        'claude-opus-5-5',
        'claude-sonnet-5-5',
        'claude-haiku-5-5',
      ]);
      expect(a.defaultModel, 'claude-opus-5-5');
      expect(a.model('claude-opus-5-5')?.label, 'Claude Opus 5.5');
      expect(a.model('qwen3.8-27b'), isNull);
    });

    test('il ripiego sui rifiuti: Fable, Opus e Sonnet sì, Haiku no', () {
      expect(a.model('claude-fable-5-2')!.refusalFallback, isTrue);
      expect(a.model('claude-opus-5-5')!.refusalFallback, isTrue);
      expect(a.model('claude-sonnet-5-5')!.refusalFallback, isTrue);
      expect(a.model('claude-haiku-5-5')!.refusalFallback, isFalse);
    });
  });

  test('forUrl riconosce un servizio dal suo indirizzo, e solo quello', () {
    expect(
      CloudProviders.forUrl('https://api.anthropic.com/v1/messages'),
      same(CloudProviders.anthropic),
    );
    expect(
      CloudProviders.forUrl('https://api.anthropic.com'),
      same(CloudProviders.anthropic),
    );
    expect(CloudProviders.forUrl('http://127.0.0.1:8081'), isNull);
    expect(CloudProviders.forUrl('https://api.anthropic.com.evil.io'), isNull);
  });

  test('le variabili delle chiavi: tutti e cinque i servizi', () {
    expect(kCloudKeyEnvVars, {
      'ANTHROPIC_API_KEY',
      'OPENAI_API_KEY',
      'GEMINI_API_KEY',
      'OPENROUTER_API_KEY',
      'META_MODEL_API_KEY',
    });
    expect(kCloudKeyEnvVars, {for (final p in CloudProviders.all) p.envVar});
  });

  test('le costanti della spec', () {
    expect(kAnthropicVersion, '2026-10-21');
    expect(kAnthropicFallbackBeta, 'server-side-fallback-2026-07-01');
    expect(kCloudDefaultMaxTokens, 64000);
    expect(kCloudMaxOutputTokens, 128000);
    expect(kCloudDefaultContextChars, 120000);
    expect(kCloudDefaultCapUsd, 20.0);
    expect(kCloudWarnShare, 0.8);
  });

  test('Anthropic: i percorsi dei messaggi e della verifica', () {
    const a = CloudProviders.anthropic;
    expect(a.chatPath, '/v1/messages');
    expect(a.keyCheckPath, '/v1/models');
    expect(a.reportsCost, isFalse);
  });

  group('fase 2 (fonti lette il 2026-11-21)', () {
    test('OpenAI', () {
      const o = CloudProviders.openai;
      expect(o.id, CloudProviderId.openai);
      expect(o.label, 'OpenAI');
      expect(o.baseUrl, 'https://api.openai.com');
      expect(o.envVar, 'OPENAI_API_KEY');
      expect(o.wire, CloudWire.openAiChat);
      expect(o.chatPath, '/v1/chat/completions');
      expect(o.keyCheckPath, '/v1/models');
      expect(o.maxTokensKey, 'max_completion_tokens');
      expect(o.reasoningOff, 'low');
      expect(o.models.map((m) => m.id), [
        'gpt-6.2-astra',
        'gpt-6.2-sol',
        'gpt-6.1-terra',
        'gpt-6-luna',
      ]);
      expect(o.defaultModel, 'gpt-6.2-sol');
    });

    test('Gemini, dall\'endpoint compatibile con OpenAI', () {
      const g = CloudProviders.gemini;
      expect(g.baseUrl, 'https://generativelanguage.googleapis.com');
      expect(g.envVar, 'GEMINI_API_KEY');
      expect(g.chatPath, '/v1beta/openai/chat/completions');
      expect(g.keyCheckPath, '/v1beta/openai/models');
      expect(g.keysUrl, 'https://aistudio.google.com/apikey');
      expect(g.billingUrl, 'https://aistudio.google.com/billing');
      expect(g.maxTokensKey, isNull);
      expect(g.reasoningOff, 'minimal');
      expect(g.models.map((m) => m.id), [
        'gemini-4-carbon',
        'gemini-3.8-flash',
        'gemini-3.5-flash-lite',
      ]);
      expect(g.defaultModel, 'gemini-3.8-flash');
    });

    test('OpenRouter: il costo lo dice lui', () {
      const r = CloudProviders.openrouter;
      expect(r.baseUrl, 'https://openrouter.ai');
      expect(r.envVar, 'OPENROUTER_API_KEY');
      expect(r.chatPath, '/api/v1/chat/completions');
      expect(r.keyCheckPath, '/api/v1/key');
      expect(r.billingUrl, 'https://openrouter.ai/settings/credits');
      expect(r.reportsCost, isTrue);
      expect(r.reasoningOff, isNull);
      expect(r.defaultModel, 'qwen/qwen4-max');
      expect(r.models.map((m) => m.id), contains('qwen/qwen4-max'));
    });

    test('Meta Muse: solo i modelli Standard', () {
      const m = CloudProviders.meta;
      expect(m.baseUrl, 'https://api.meta.ai');
      expect(m.envVar, 'META_MODEL_API_KEY');
      expect(m.wire, CloudWire.openAiChat);
      expect(m.chatPath, '/v1/chat/completions');
      expect(m.keyCheckPath, '/v1/models');
      expect(m.maxTokensKey, 'max_completion_tokens');
      expect(m.reasoningOff, 'minimal');
      expect(m.defaultModel, 'muse-spark-1.3');
      expect(m.models.map((x) => x.id), [
        'muse-spark-1.3',
        'muse-wonder-1.0',
        'muse-ember-1.1',
      ]);
      expect(m.refusedKeys, containsAll(['stop', 'frequency_penalty']));
      for (final x in m.models) {
        expect(m.refusesModel(x.id), isFalse, reason: x.id);
      }
      expect(m.refusesModel('muse-spark-1.3-contributor'), isTrue);
      expect(m.refusesModel(' muse-spark-1.2-contributor '), isTrue);
      expect(kCloudKeyEnvVars, contains('META_MODEL_API_KEY'));
    });

    test('nessun altro servizio rifiuta chiavi o modelli', () {
      for (final p in CloudProviders.all) {
        if (p.id == CloudProviderId.meta) continue;
        expect(p.refusedKeys, isEmpty, reason: p.label);
        expect(p.refusesModel('${p.defaultModel}-contributor'), isFalse);
      }
    });

    test('tutti e cinque, Anthropic per primo', () {
      expect(CloudProviders.all.map((p) => p.id), CloudProviderId.values);
      for (final p in CloudProviders.all) {
        expect(p.model(p.defaultModel), isNotNull, reason: p.label);
      }
    });

    test('il ripiego sui rifiuti è solo di Anthropic', () {
      for (final p in CloudProviders.all) {
        if (p.id == CloudProviderId.anthropic) continue;
        expect(p.models.where((m) => m.refusalFallback), isEmpty);
      }
    });

    test('forUrl: ogni servizio dal suo indirizzo', () {
      expect(
        CloudProviders.forUrl('https://api.openai.com/v1/chat/completions'),
        same(CloudProviders.openai),
      );
      expect(
        CloudProviders.forUrl(
          'https://generativelanguage.googleapis.com/v1/chat/completions',
        ),
        same(CloudProviders.gemini),
      );
      expect(
        CloudProviders.forUrl('https://openrouter.ai'),
        same(CloudProviders.openrouter),
      );
      expect(CloudProviders.forUrl('https://openrouter.ai.evil.io'), isNull);
      expect(
        CloudProviders.forUrl('https://api.meta.ai/v1/chat/completions'),
        same(CloudProviders.meta),
      );
      expect(CloudProviders.forUrl('https://api.meta.ai.evil.io'), isNull);
    });
  });

  test('isSendableKey: solo ASCII stampabile, senza spazi', () {
    expect(isSendableKey('sk-ant-api03-AbC_123-xyz'), isTrue);
    expect(isSendableKey('sk-ant\u200b0001'), isFalse, reason: 'invisible');
    expect(isSendableKey('sk ant'), isFalse);
    expect(isSendableKey('sk-ànt'), isFalse);
    expect(isSendableKey('sk-ant\n'), isFalse);
    expect(isSendableKey(''), isFalse);
  });
}
