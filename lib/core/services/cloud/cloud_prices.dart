/// What a cloud call cost, from the tokens the API reports and the list
/// prices (spec 2026-11-20-cloud-engine-keys, §6.9). Pure Dart.
library;

import 'cloud_provider.dart';

/// The tokens of one call, by how they are billed.
class CloudUsage {
  const CloudUsage({
    this.inputTokens = 0,
    this.cacheWriteTokens = 0,
    this.cacheReadTokens = 0,
    this.outputTokens = 0,
  });

  /// Input read at the full price (not from the cache, not written to it).
  final int inputTokens;

  /// Input written to the prompt cache (5 minutes).
  final int cacheWriteTokens;

  /// Input read from the prompt cache.
  final int cacheReadTokens;

  /// Output, reasoning included.
  final int outputTokens;

  /// The whole prompt: what decides Haiku 5.5's price band.
  int get promptTokens => inputTokens + cacheWriteTokens + cacheReadTokens;

  CloudUsage operator +(CloudUsage o) => CloudUsage(
    inputTokens: inputTokens + o.inputTokens,
    cacheWriteTokens: cacheWriteTokens + o.cacheWriteTokens,
    cacheReadTokens: cacheReadTokens + o.cacheReadTokens,
    outputTokens: outputTokens + o.outputTokens,
  );

  Map<String, int> toJson() => {
    'input': inputTokens,
    'cacheWrite': cacheWriteTokens,
    'cacheRead': cacheReadTokens,
    'output': outputTokens,
  };

  static CloudUsage fromJson(Map<dynamic, dynamic> json) {
    int read(String k) => json[k] is int ? json[k] as int : 0;
    return CloudUsage(
      inputTokens: read('input'),
      cacheWriteTokens: read('cacheWrite'),
      cacheReadTokens: read('cacheRead'),
      outputTokens: read('output'),
    );
  }
}

/// Dollars per million tokens, by kind.
class CloudPrice {
  const CloudPrice(
    this.inPerM,
    this.cacheWritePerM,
    this.cacheReadPerM,
    this.outPerM,
  );

  final double inPerM;
  final double cacheWritePerM;
  final double cacheReadPerM;
  final double outPerM;

  double usdFor(CloudUsage u) =>
      (u.inputTokens * inPerM +
          u.cacheWriteTokens * cacheWritePerM +
          u.cacheReadTokens * cacheReadPerM +
          u.outputTokens * outPerM) /
      1e6;
}

/// The cost of one call. [estimated] when the model was not in the list
/// and the highest rate of the service was applied.
class CloudCost {
  const CloudCost(this.usd, {this.estimated = false});

  final double usd;
  final bool estimated;
}

abstract final class CloudPriceTable {
  static const String anthropicSource =
      'https://platform.claude.com/docs/en/about-claude/pricing';
  static const String anthropicCheckedOn = '2026-11-20';

  /// Every current model of the Pricing page (read 2026-11-20): the four of
  /// the menu and the ones a refusal fallback can answer with. Retired
  /// models are left out. Haiku 5.5 has its own two bands, below.
  static const Map<String, CloudPrice> _anthropic = {
    'claude-fable-5-2': CloudPrice(8, 10, 0.20, 40),
    'claude-mythos-5-2': CloudPrice(8, 10, 0.20, 40),
    'claude-fable-5-1': CloudPrice(10, 12.50, 0.25, 50),
    'claude-mythos-5-1': CloudPrice(10, 12.50, 0.25, 50),
    'claude-fable-5': CloudPrice(10, 12.50, 1, 50),
    'claude-mythos-5': CloudPrice(10, 12.50, 1, 50),
    'claude-opus-5-5': CloudPrice(4, 5, 0.20, 20),
    'claude-opus-5': CloudPrice(5, 6.25, 0.50, 25),
    'claude-opus-4-8': CloudPrice(5, 6.25, 0.50, 25),
    'claude-opus-4-7': CloudPrice(5, 6.25, 0.50, 25),
    'claude-opus-4-6': CloudPrice(5, 6.25, 0.50, 25),
    'claude-opus-4-5': CloudPrice(5, 6.25, 0.50, 25),
    'claude-sonnet-5-5': CloudPrice(2, 2.50, 0.10, 10),
    'claude-sonnet-5': CloudPrice(2, 2.50, 0.20, 10),
    'claude-sonnet-4-6': CloudPrice(3, 3.75, 0.30, 15),
    'claude-sonnet-4-5': CloudPrice(3, 3.75, 0.30, 15),
    'claude-haiku-4-5': CloudPrice(1, 1.25, 0.10, 5),
  };

  /// Haiku 5.5 for prompts up to 100 000 tokens, and above.
  static const CloudPrice _haiku55Low = CloudPrice(0.10, 0.125, 0.01, 0.50);
  static const CloudPrice _haiku55High = CloudPrice(0.50, 0.625, 0.05, 2.50);
  static const int _haiku55Band = 100000;

  /// The highest rate of each kind among Anthropic's current models: what a
  /// model the list does not know is charged, so the cap still counts it.
  static const CloudPrice _anthropicHighest = CloudPrice(10, 12.50, 1, 50);

  /// OpenAI's Standard tier, prompts up to 272 000 tokens (pricing page,
  /// read 2026-11-21; the same numbers are on OpenRouter). Caching is
  /// automatic: no write charge.
  static const String openAiSource =
      'https://developers.openai.com/api/docs/pricing';
  static const Map<String, CloudPrice> _openAi = {
    'gpt-6.2-astra': CloudPrice(8, 8, 0.40, 40),
    'gpt-6.2-sol': CloudPrice(2, 2, 0.10, 10),
    'gpt-6.1-terra': CloudPrice(1, 1, 0.05, 5),
    'gpt-6-luna': CloudPrice(0.10, 0.10, 0.01, 0.50),
    'gpt-5.4-mini': CloudPrice(0.75, 0.75, 0.075, 4.50),
    'gpt-5.4-nano': CloudPrice(0.20, 0.20, 0.02, 1.25),
  };

  /// Above this prompt OpenAI charges a long-context rate the page does not
  /// give: the cost is the band's doubled, and estimated.
  static const int _openAiBand = 272000;
  static const CloudPrice _openAiHighest = CloudPrice(8, 8, 0.40, 40);

  /// Gemini's paid tier (pricing page, read 2026-11-21). Gemini 4 Carbon
  /// and 3.8 Flash have launch prices with an end date; implicit caching
  /// has no write charge.
  static const String geminiSource = 'https://aistudio.google.com/docs/pricing';
  static final Map<String, List<_Dated>> _gemini = {
    'gemini-4-carbon': [
      _Dated(const CloudPrice(2, 2, 0.10, 10), until: DateTime.utc(2026, 12)),
      const _Dated(CloudPrice(4, 4, 0.20, 20)),
    ],
    'gemini-3.8-flash': [
      _Dated(
        const CloudPrice(0.75, 0.75, 0.075, 3.75),
        until: DateTime.utc(2027),
      ),
      const _Dated(CloudPrice(1.50, 1.50, 0.15, 7.50)),
    ],
    'gemini-3.6-flash': [
      _Dated(
        const CloudPrice(0.75, 0.75, 0.075, 3.75),
        until: DateTime.utc(2027),
      ),
      const _Dated(CloudPrice(1.50, 1.50, 0.15, 7.50)),
    ],
    'gemini-4-hydrogen': [const _Dated(CloudPrice(1.50, 1.50, 0.075, 7.50))],
    'gemini-3.5-flash-lite': [const _Dated(CloudPrice(0.30, 0.30, 0.03, 2.50))],
    'gemini-3.1-flash-lite': [
      const _Dated(CloudPrice(0.25, 0.25, 0.025, 1.50)),
    ],
  };
  static const CloudPrice _geminiHighest = CloudPrice(4, 4, 0.20, 20);

  /// OpenRouter's own prices (its models API, read 2026-11-21), per token
  /// there and per million here. Only an estimate: every answer carries
  /// its real cost, and the bridge records that.
  static const String openRouterSource = 'https://openrouter.ai/api/v1/models';
  static const Map<String, CloudPrice> _openRouter = {
    'qwen/qwen4-max': CloudPrice(1.425, 1.78125, 0.07125, 4.275),
    'anthropic/claude-sonnet-5.5': CloudPrice(2, 2.5, 0.10, 10),
    'openai/gpt-6.2-sol': CloudPrice(2, 2.5, 0.10, 10),
    'google/gemini-4-carbon': CloudPrice(2, 0.1875, 0.10, 10),
    'moonshotai/kimi-k3.1-pro': CloudPrice(0.253, 0.253, 0.18, 8.8),
    'deepseek/deepseek-v4.1-flash': CloudPrice(
      0.0507,
      0.0507,
      0.001014,
      0.2028,
    ),
  };

  /// Meta's Model API, Standard mode (pricing and rate limits page, read
  /// 2026-12-12). Caching has no write charge on the page. Muse Ember 1.1
  /// is free until 11:59 pm Pacific on 15 December 2026; Ember 1.0 has two
  /// bands at 200 000 input tokens. The `-contributor` models are not here:
  /// the bridge never sends them.
  static const String metaSource =
      'https://dev.meta.ai/docs/pricing-rate-limits';
  static final Map<String, List<_Dated>> _meta = {
    'muse-spark-1.3': [const _Dated(CloudPrice(1.25, 1.25, 0.15, 4.25))],
    'muse-spark-1.2': [const _Dated(CloudPrice(1.25, 1.25, 0.15, 4.25))],
    'muse-spark-1.1': [const _Dated(CloudPrice(1.25, 1.25, 0.15, 4.25))],
    'muse-wonder-1.0': [const _Dated(CloudPrice(4, 4, 0.20, 20))],
    'muse-ember-1.1': [
      _Dated(
        const CloudPrice(0, 0, 0, 0),
        until: DateTime.utc(2026, 12, 16, 8),
      ),
      const _Dated(CloudPrice(0.07, 0.07, 0.002, 0.35)),
    ],
  };
  static const CloudPrice _ember10Low = CloudPrice(0.10, 0.10, 0.004, 0.50);
  static const CloudPrice _ember10High = CloudPrice(0.30, 0.30, 0.012, 1.50);
  static const int _ember10Band = 200000;
  static const CloudPrice _metaHighest = CloudPrice(4, 4, 0.20, 20);

  static final RegExp _dateSuffix = RegExp(r'-(\d{8}|\d{4}-\d{2}-\d{2})$');

  /// The price of [model] at [at] (now when null), or null when the list
  /// does not know it. [promptTokens] picks Haiku 5.5's band.
  static CloudPrice? priceOf(
    CloudProviderId provider,
    String model, {
    int promptTokens = 0,
    DateTime? at,
  }) {
    final id = model.trim().replaceFirst(_dateSuffix, '');
    switch (provider) {
      case CloudProviderId.anthropic:
        if (id == 'claude-haiku-5-5') {
          return promptTokens > _haiku55Band ? _haiku55High : _haiku55Low;
        }
        return _anthropic[id];
      case CloudProviderId.openai:
        return _openAi[id];
      case CloudProviderId.gemini:
        final when = at ?? DateTime.now();
        for (final d in _gemini[id] ?? const <_Dated>[]) {
          if (d.until == null || when.isBefore(d.until!)) return d.price;
        }
        return null;
      case CloudProviderId.openrouter:
        return _openRouter[id];
      case CloudProviderId.meta:
        if (id == 'muse-ember-1.0') {
          return promptTokens > _ember10Band ? _ember10High : _ember10Low;
        }
        final when = at ?? DateTime.now();
        for (final d in _meta[id] ?? const <_Dated>[]) {
          if (d.until == null || when.isBefore(d.until!)) return d.price;
        }
        return null;
    }
  }

  static CloudPrice _highestOf(CloudProviderId provider) => switch (provider) {
    CloudProviderId.anthropic => _anthropicHighest,
    CloudProviderId.openai => _openAiHighest,
    CloudProviderId.gemini => _geminiHighest,
    // Some of OpenRouter's vendors cost more: only an estimate of a broken
    // stream ever uses it.
    CloudProviderId.openrouter => _anthropicHighest,
    CloudProviderId.meta => _metaHighest,
  };

  /// What [usage] cost on [model] at [at]. An unknown model costs the
  /// service's highest rate and says so.
  static CloudCost costOf(
    CloudProviderId provider,
    String model,
    CloudUsage usage, {
    DateTime? at,
  }) {
    final price = priceOf(
      provider,
      model,
      promptTokens: usage.promptTokens,
      at: at,
    );
    if (price == null) {
      return CloudCost(_highestOf(provider).usdFor(usage), estimated: true);
    }
    if (provider == CloudProviderId.openai &&
        usage.promptTokens > _openAiBand) {
      return CloudCost(price.usdFor(usage) * 2, estimated: true);
    }
    return CloudCost(price.usdFor(usage));
  }
}

/// A price that holds until [until] (excluded), or from then on when null.
class _Dated {
  const _Dated(this.price, {this.until});

  final CloudPrice price;
  final DateTime? until;
}
