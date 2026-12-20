import 'package:brainiac_plus/core/services/cloud/cloud_prices.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:flutter_test/flutter_test.dart';

const _m = 1000000;

/// Il costo in dollari di un milione di token di un solo tipo, con la
/// fascia di prezzo di un prompt di [promptTokens] token.
({double input, double write, double read, double output}) _perMillion(
  String model, {
  int promptTokens = 0,
}) {
  final price = CloudPriceTable.priceOf(
    CloudProviderId.anthropic,
    model,
    promptTokens: promptTokens,
  );
  expect(price, isNotNull, reason: model);
  return (
    input: price!.usdFor(const CloudUsage(inputTokens: _m)),
    write: price.usdFor(const CloudUsage(cacheWriteTokens: _m)),
    read: price.usdFor(const CloudUsage(cacheReadTokens: _m)),
    output: price.usdFor(const CloudUsage(outputTokens: _m)),
  );
}

void expectPrices(
  String model,
  double input,
  double write,
  double read,
  double output, {
  int promptTokens = 0,
}) {
  final p = _perMillion(model, promptTokens: promptTokens);
  expect(p.input, closeTo(input, 1e-9), reason: '$model input');
  expect(p.write, closeTo(write, 1e-9), reason: '$model scrittura cache');
  expect(p.read, closeTo(read, 1e-9), reason: '$model lettura cache');
  expect(p.output, closeTo(output, 1e-9), reason: '$model output');
}

void main() {
  group('listino Anthropic (pagina Pricing, 2026-11-20)', () {
    test('Opus 5.5', () => expectPrices('claude-opus-5-5', 4, 5, 0.20, 20));
    test('Sonnet 5.5', () {
      expectPrices('claude-sonnet-5-5', 2, 2.50, 0.10, 10);
    });
    test('Fable 5.2', () => expectPrices('claude-fable-5-2', 8, 10, 0.20, 40));
    test('Haiku 5.5 fino a 100 000 token di prompt', () {
      expectPrices(
        'claude-haiku-5-5',
        0.10,
        0.125,
        0.01,
        0.50,
        promptTokens: 100000,
      );
    });
    test('Haiku 5.5 sopra i 100 000 token di prompt', () {
      expectPrices(
        'claude-haiku-5-5',
        0.50,
        0.625,
        0.05,
        2.50,
        promptTokens: 100001,
      );
    });
    test('i modelli di un ripiego hanno un prezzo', () {
      expectPrices('claude-opus-4-8', 5, 6.25, 0.50, 25);
      expectPrices('claude-opus-5', 5, 6.25, 0.50, 25);
      expectPrices('claude-sonnet-5', 2, 2.50, 0.20, 10);
    });
    test('un suffisso di data cade prima della ricerca', () {
      expectPrices('claude-haiku-4-5-20251001', 1, 1.25, 0.10, 5);
    });
  });

  test('un modello sconosciuto costa la tariffa più alta, stimato', () {
    final cost = CloudPriceTable.costOf(
      CloudProviderId.anthropic,
      'claude-qualcosa-9',
      const CloudUsage(
        inputTokens: _m,
        cacheWriteTokens: _m,
        cacheReadTokens: _m,
        outputTokens: _m,
      ),
    );
    expect(cost.usd, closeTo(10 + 12.50 + 1 + 50, 1e-9));
    expect(cost.estimated, isTrue);
  });

  test('un modello noto non è stimato, e somma i quattro tipi', () {
    final cost = CloudPriceTable.costOf(
      CloudProviderId.anthropic,
      'claude-opus-5-5',
      const CloudUsage(
        inputTokens: 120,
        cacheWriteTokens: 30,
        cacheReadTokens: 1000,
        outputTokens: 42,
      ),
    );
    expect(cost.estimated, isFalse);
    expect(
      cost.usd,
      closeTo((120 * 4 + 30 * 5 + 1000 * 0.20 + 42 * 20) / _m, 1e-12),
    );
  });

  test('la fascia di Haiku guarda tutto il prompt, cache compresa', () {
    const usage = CloudUsage(
      inputTokens: 1,
      cacheReadTokens: 100000,
      outputTokens: 0,
    );
    expect(usage.promptTokens, 100001);
    final cost = CloudPriceTable.costOf(
      CloudProviderId.anthropic,
      'claude-haiku-5-5',
      usage,
    );
    expect(cost.usd, closeTo((1 * 0.50 + 100000 * 0.05) / _m, 1e-12));
  });

  test('CloudUsage si somma e fa andata e ritorno in JSON', () {
    const a = CloudUsage(inputTokens: 1, cacheWriteTokens: 2);
    const b = CloudUsage(cacheReadTokens: 3, outputTokens: 4);
    final s = a + b;
    expect(s.inputTokens, 1);
    expect(s.cacheWriteTokens, 2);
    expect(s.cacheReadTokens, 3);
    expect(s.outputTokens, 4);
    expect(s.promptTokens, 6);
    final back = CloudUsage.fromJson(s.toJson());
    expect(back.toJson(), s.toJson());
    expect(CloudUsage.fromJson(const {}).promptTokens, 0);
  });

  group('fase 2: OpenAI, Gemini e OpenRouter (2026-11-21)', () {
    void expectOf(
      CloudProviderId provider,
      String model,
      double input,
      double read,
      double output, {
      DateTime? at,
      double? write,
    }) {
      final price = CloudPriceTable.priceOf(provider, model, at: at);
      expect(price, isNotNull, reason: model);
      double per(CloudUsage u) => price!.usdFor(u);
      expect(per(const CloudUsage(inputTokens: _m)), closeTo(input, 1e-9));
      expect(
        per(const CloudUsage(cacheWriteTokens: _m)),
        closeTo(write ?? input, 1e-9),
        reason: '$model: no cache write charge unless the service has one',
      );
      expect(per(const CloudUsage(cacheReadTokens: _m)), closeTo(read, 1e-9));
      expect(per(const CloudUsage(outputTokens: _m)), closeTo(output, 1e-9));
    }

    const openai = CloudProviderId.openai;
    const gemini = CloudProviderId.gemini;
    const openrouter = CloudProviderId.openrouter;

    test('OpenAI, il listino Standard', () {
      expectOf(openai, 'gpt-6.2-astra', 8, 0.40, 40);
      expectOf(openai, 'gpt-6.2-sol', 2, 0.10, 10);
      expectOf(openai, 'gpt-6.1-terra', 1, 0.05, 5);
      expectOf(openai, 'gpt-6-luna', 0.10, 0.01, 0.50);
    });

    test('OpenAI: la data in coda al nome cade', () {
      expect(
        CloudPriceTable.priceOf(openai, 'gpt-6.2-sol-2026-09-30'),
        isNotNull,
      );
    });

    test('OpenAI oltre 272 000 token di prompt: stimato', () {
      final cost = CloudPriceTable.costOf(
        openai,
        'gpt-6.2-sol',
        const CloudUsage(inputTokens: 300000),
      );
      expect(cost.estimated, isTrue);
      expect(cost.usd, greaterThanOrEqualTo(300000 * 2 / _m));
    });

    test('Gemini: i prezzi di lancio scadono', () {
      expectOf(
        gemini,
        'gemini-4-carbon',
        2,
        0.10,
        10,
        at: DateTime.utc(2026, 11, 30, 23),
      );
      expectOf(
        gemini,
        'gemini-4-carbon',
        4,
        0.20,
        20,
        at: DateTime.utc(2026, 12, 1, 1),
      );
      expectOf(
        gemini,
        'gemini-3.8-flash',
        0.75,
        0.075,
        3.75,
        at: DateTime.utc(2026, 12, 31, 12),
      );
      expectOf(
        gemini,
        'gemini-3.8-flash',
        1.50,
        0.15,
        7.50,
        at: DateTime.utc(2027, 1, 1, 12),
      );
      expectOf(gemini, 'gemini-3.5-flash-lite', 0.30, 0.03, 2.50);
    });

    test('OpenRouter: il listino dell\'API dei modelli', () {
      expectOf(
        openrouter,
        'qwen/qwen4-max',
        1.425,
        0.07125,
        4.275,
        write: 1.78125,
      );
      expectOf(
        openrouter,
        'anthropic/claude-sonnet-5.5',
        2,
        0.10,
        10,
        write: 2.5,
      );
      expectOf(
        openrouter,
        'deepseek/deepseek-v4.1-flash',
        0.0507,
        0.001014,
        0.2028,
      );
    });

    test('ogni modello del menu ha il suo prezzo', () {
      for (final p in CloudProviders.all) {
        for (final m in p.models) {
          expect(
            CloudPriceTable.priceOf(p.id, m.id),
            isNotNull,
            reason: '${p.label} ${m.id}',
          );
        }
      }
    });

    test('un modello sconosciuto: la tariffa più alta del servizio', () {
      for (final p in [openai, gemini, openrouter]) {
        final cost = CloudPriceTable.costOf(
          p,
          'sconosciuto-9',
          const CloudUsage(inputTokens: _m, outputTokens: _m),
        );
        expect(cost.estimated, isTrue, reason: p.name);
        expect(cost.usd, greaterThan(0), reason: p.name);
      }
    });
  });

  group('Meta Muse, modalità Standard (2026-12-12)', () {
    double per(String model, CloudUsage u, {DateTime? at}) =>
        CloudPriceTable.costOf(CloudProviderId.meta, model, u, at: at).usd;
    const inM = CloudUsage(inputTokens: _m);
    const readM = CloudUsage(cacheReadTokens: _m);
    const outM = CloudUsage(outputTokens: _m);
    final after = DateTime.utc(2027);

    test('Spark 1.3: 1,25 · 0,15 · 4,25', () {
      expect(per('muse-spark-1.3', inM), closeTo(1.25, 1e-9));
      expect(per('muse-spark-1.3', readM), closeTo(0.15, 1e-9));
      expect(per('muse-spark-1.3', outM), closeTo(4.25, 1e-9));
    });

    test('Wonder 1.0: 4 · 0,20 · 20', () {
      expect(per('muse-wonder-1.0', inM), closeTo(4, 1e-9));
      expect(per('muse-wonder-1.0', readM), closeTo(0.20, 1e-9));
      expect(per('muse-wonder-1.0', outM), closeTo(20, 1e-9));
    });

    test('Ember 1.1: gratis fino al 15 dicembre (ora del Pacifico)', () {
      final before = DateTime.utc(2026, 12, 16, 7, 59);
      expect(per('muse-ember-1.1', inM, at: before), 0);
      expect(per('muse-ember-1.1', outM, at: before), 0);
      expect(per('muse-ember-1.1', inM, at: after), closeTo(0.07, 1e-9));
      expect(per('muse-ember-1.1', outM, at: after), closeTo(0.35, 1e-9));
    });

    test('Ember 1.0: due fasce a 200 000 token', () {
      expect(per('muse-ember-1.0', inM), closeTo(0.30, 1e-9));
      const small = CloudUsage(inputTokens: 100000);
      expect(per('muse-ember-1.0', small), closeTo(0.01, 1e-9));
    });

    test('un modello contributor non ha prezzo: la tariffa più alta', () {
      final cost = CloudPriceTable.costOf(
        CloudProviderId.meta,
        'muse-spark-1.3-contributor',
        outM,
      );
      expect(cost.estimated, isTrue);
      expect(cost.usd, closeTo(20, 1e-9));
    });
  });
}
