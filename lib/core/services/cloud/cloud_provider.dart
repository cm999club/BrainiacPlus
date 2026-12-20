/// The cloud services a project can use as its AI engine, with an API key
/// read from the project's `.env` (spec 2026-11-20-cloud-engine-keys,
/// §6.1). Pure Dart and a leaf: it imports nothing of the app, so the
/// presets, the transport and the capability table can all read it.
///
/// A cloud engine is deliberately not a `LocalAiBackend`: that enum feeds
/// every global engine menu, and the cloud is chosen per project only.
library;

/// Which cloud service.
enum CloudProviderId { anthropic, openai, gemini, openrouter, meta }

/// What a service speaks on the wire.
enum CloudWire {
  /// Anthropic's native Messages API, translated by the bridge adapter.
  anthropicMessages,

  /// OpenAI Chat Completions with a Bearer key.
  openAiChat,
}

/// One model a project can pick for a service.
class CloudModel {
  const CloudModel({
    required this.id,
    required this.label,
    this.refusalFallback = false,
  });

  /// The id the API takes (`claude-opus-5-5`).
  final String id;

  /// The name the menu shows.
  final String label;

  /// Whether the server-side refusal fallback (`fallbacks: "default"`)
  /// exists for this model: Fable 5.2, Opus 5.5 and Sonnet 5.5 have it,
  /// Haiku 5.5 does not.
  final bool refusalFallback;
}

/// One cloud service: where it answers, where its key lives, what it runs.
class CloudProvider {
  const CloudProvider({
    required this.id,
    required this.label,
    required this.baseUrl,
    required this.envVar,
    required this.keysUrl,
    required this.billingUrl,
    required this.wire,
    required this.chatPath,
    required this.keyCheckPath,
    required this.models,
    required this.defaultModel,
    this.maxTokensKey,
    this.reasoningOff,
    this.reportsCost = false,
    this.refusedKeys = const {},
    this.refusedModelSuffix,
  });

  final CloudProviderId id;
  final String label;

  /// The origin the transport talks to, without a trailing slash.
  final String baseUrl;

  /// The variable of the project's `.env` that holds the key.
  final String envVar;

  /// Where the person creates a key.
  final String keysUrl;

  /// Where the person buys credit.
  final String billingUrl;

  final CloudWire wire;

  /// Where the bridge sends a chat, under [baseUrl]: the transport always
  /// asks `/v1/chat/completions`, and the bridge moves it here.
  final String chatPath;

  /// The free GET that says whether a key is valid.
  final String keyCheckPath;

  final List<CloudModel> models;
  final String defaultModel;

  /// The name this service wants for the answer's length, when it is not
  /// `max_tokens` (OpenAI: deprecated there in favour of
  /// `max_completion_tokens`).
  final String? maxTokensKey;

  /// What «Spento» becomes when the service cannot turn the reasoning off:
  /// the transport's `reasoning_effort: none` is replaced by this. Null:
  /// sent as it is.
  final String? reasoningOff;

  /// The service puts the call's real cost in `usage.cost` (OpenRouter):
  /// the spend is that, not the price list's estimate.
  final bool reportsCost;

  /// Body keys the service answers with a 400: the bridge leaves them out
  /// (Meta: `stop` on its reasoning models, the penalties).
  final Set<String> refusedKeys;

  /// Models this app never sends a call to, by the end of their id (Meta's
  /// `-contributor` models trade the project's content for a discount: it
  /// trains Meta's next models). Null: none.
  final String? refusedModelSuffix;

  /// Whether a call to [model] is refused before it leaves.
  bool refusesModel(String model) {
    final suffix = refusedModelSuffix;
    return suffix != null && model.trim().endsWith(suffix);
  }

  /// The model of the catalogue with this [id], or null.
  CloudModel? model(String id) {
    for (final m in models) {
      if (m.id == id) return m;
    }
    return null;
  }
}

abstract final class CloudProviders {
  /// Anthropic: keys and credit from the Claude Console
  /// (`platform.claude.com`; `console.anthropic.com` redirects there).
  /// Models and ids from the official Models overview, 2026-11-20.
  static const anthropic = CloudProvider(
    id: CloudProviderId.anthropic,
    label: 'Anthropic',
    baseUrl: 'https://api.anthropic.com',
    envVar: 'ANTHROPIC_API_KEY',
    keysUrl: 'https://platform.claude.com/settings/keys',
    billingUrl: 'https://platform.claude.com/settings/billing',
    wire: CloudWire.anthropicMessages,
    chatPath: '/v1/messages',
    keyCheckPath: '/v1/models',
    models: [
      CloudModel(
        id: 'claude-fable-5-2',
        label: 'Claude Fable 5.2',
        refusalFallback: true,
      ),
      CloudModel(
        id: 'claude-opus-5-5',
        label: 'Claude Opus 5.5',
        refusalFallback: true,
      ),
      CloudModel(
        id: 'claude-sonnet-5-5',
        label: 'Claude Sonnet 5.5',
        refusalFallback: true,
      ),
      CloudModel(id: 'claude-haiku-5-5', label: 'Claude Haiku 5.5'),
    ],
    defaultModel: 'claude-opus-5-5',
  );

  /// OpenAI on Chat Completions. Ids, prices and parameters from
  /// developers.openai.com (models, pricing, chat reference, reasoning
  /// guide), read 2026-11-21: four reasoning models, `max_tokens`
  /// deprecated for `max_completion_tokens`, `none` refused by the 6.2
  /// models. The dashboard links (keys, billing) are the usual ones of
  /// platform.openai.com: no official page named them.
  static const openai = CloudProvider(
    id: CloudProviderId.openai,
    label: 'OpenAI',
    baseUrl: 'https://api.openai.com',
    envVar: 'OPENAI_API_KEY',
    keysUrl: 'https://platform.openai.com/api-keys',
    billingUrl:
        'https://platform.openai.com/settings/organization/billing/overview',
    wire: CloudWire.openAiChat,
    chatPath: '/v1/chat/completions',
    keyCheckPath: '/v1/models',
    maxTokensKey: 'max_completion_tokens',
    reasoningOff: 'low',
    models: [
      CloudModel(id: 'gpt-6.2-astra', label: 'GPT-6.2 Astra'),
      CloudModel(id: 'gpt-6.2-sol', label: 'GPT-6.2 Sol'),
      CloudModel(id: 'gpt-6.1-terra', label: 'GPT-6.1 Terra'),
      CloudModel(id: 'gpt-6-luna', label: 'GPT-6 Luna'),
    ],
    defaultModel: 'gpt-6.2-sol',
  );

  /// Google Gemini through its OpenAI-compatible endpoint
  /// (aistudio.google.com/docs/openai, models, pricing, api-key, billing,
  /// read 2026-11-21). Gemini 3 and 4 cannot stop reasoning: «Spento» is
  /// `minimal`. Flash and Flash-Lite are the stable models; Gemini 4 Carbon
  /// is the most capable.
  static const gemini = CloudProvider(
    id: CloudProviderId.gemini,
    label: 'Gemini',
    baseUrl: 'https://generativelanguage.googleapis.com',
    envVar: 'GEMINI_API_KEY',
    keysUrl: 'https://aistudio.google.com/apikey',
    billingUrl: 'https://aistudio.google.com/billing',
    wire: CloudWire.openAiChat,
    chatPath: '/v1beta/openai/chat/completions',
    keyCheckPath: '/v1beta/openai/models',
    reasoningOff: 'minimal',
    models: [
      CloudModel(id: 'gemini-4-carbon', label: 'Gemini 4 Carbon'),
      CloudModel(id: 'gemini-3.8-flash', label: 'Gemini 3.8 Flash'),
      CloudModel(id: 'gemini-3.5-flash-lite', label: 'Gemini 3.5 Flash-Lite'),
    ],
    defaultModel: 'gemini-3.8-flash',
  );

  /// OpenRouter: one key, many vendors. Endpoints and usage from
  /// openrouter.ai/docs (overview, usage accounting, keys, FAQ), the models
  /// from its public models API, read 2026-11-21: only models with tools
  /// and image input, so the agent and the chat's images work on each.
  /// Every answer carries its cost (`usage.cost`, in dollars). No
  /// attribution headers: they would tell OpenRouter which app and project
  /// sent the call.
  static const openrouter = CloudProvider(
    id: CloudProviderId.openrouter,
    label: 'OpenRouter',
    baseUrl: 'https://openrouter.ai',
    envVar: 'OPENROUTER_API_KEY',
    keysUrl: 'https://openrouter.ai/settings/keys',
    billingUrl: 'https://openrouter.ai/settings/credits',
    wire: CloudWire.openAiChat,
    chatPath: '/api/v1/chat/completions',
    keyCheckPath: '/api/v1/key',
    reportsCost: true,
    models: [
      CloudModel(id: 'qwen/qwen4-max', label: 'Qwen4 Max'),
      CloudModel(id: 'anthropic/claude-sonnet-5.5', label: 'Claude Sonnet 5.5'),
      CloudModel(id: 'openai/gpt-6.2-sol', label: 'GPT-6.2 Sol'),
      CloudModel(id: 'google/gemini-4-carbon', label: 'Gemini 4 Carbon'),
      CloudModel(id: 'moonshotai/kimi-k3.1-pro', label: 'Kimi K3.1 Pro'),
      CloudModel(
        id: 'deepseek/deepseek-v4.1-flash',
        label: 'DeepSeek V4.1 Flash',
      ),
    ],
    defaultModel: 'qwen/qwen4-max',
  );

  /// Meta's Model API with the Muse models, on its OpenAI-compatible Chat
  /// Completions (dev.meta.ai/docs: chat completions, schemas, pricing and
  /// rate limits, authentication, choose a model; read 2026-12-12). Every
  /// model takes text and images and has a 1 048 576-token context. Only
  /// the Standard models: Meta does not train on their content, while the
  /// discounted `-contributor` ones are paid with the project's prompts,
  /// files and answers, so the bridge refuses them. `stop` is a 400 on the
  /// reasoning models and the penalties «can return an error»: left out.
  /// `reasoning_effort: none` is a 400 too, so «Spento» is `minimal`. The
  /// key lives in the dashboard (no billing page is named by the docs).
  /// The variable is not the docs' `MODEL_API_KEY`: a name that generic
  /// may already hold another service's key in a project's `.env`.
  static const meta = CloudProvider(
    id: CloudProviderId.meta,
    label: 'Meta Muse',
    baseUrl: 'https://api.meta.ai',
    envVar: 'META_MODEL_API_KEY',
    keysUrl: 'https://dev.meta.ai/',
    billingUrl: 'https://dev.meta.ai/',
    wire: CloudWire.openAiChat,
    chatPath: '/v1/chat/completions',
    keyCheckPath: '/v1/models',
    maxTokensKey: 'max_completion_tokens',
    reasoningOff: 'minimal',
    refusedKeys: {
      'stop',
      'logit_bias',
      'frequency_penalty',
      'presence_penalty',
    },
    refusedModelSuffix: '-contributor',
    models: [
      CloudModel(id: 'muse-spark-1.3', label: 'Muse Spark 1.3'),
      CloudModel(id: 'muse-wonder-1.0', label: 'Muse Wonder 1.0'),
      CloudModel(id: 'muse-ember-1.1', label: 'Muse Ember 1.1'),
    ],
    defaultModel: 'muse-spark-1.3',
  );

  /// Every service this build can use, Anthropic first.
  static const List<CloudProvider> all = [
    anthropic,
    openai,
    gemini,
    openrouter,
    meta,
  ];

  static CloudProvider byId(CloudProviderId id) =>
      all.firstWhere((p) => p.id == id, orElse: () => anthropic);

  /// The service [url] belongs to: its origin, or a path under it. A host
  /// that only starts like it (`api.anthropic.com.evil.io`) is not it.
  static CloudProvider? forUrl(String url) {
    for (final p in all) {
      if (url == p.baseUrl || url.startsWith('${p.baseUrl}/')) return p;
    }
    return null;
  }
}

/// The `.env` variables of every service's key, built or not yet: the
/// scrubber hides all five from what the model reads.
const Set<String> kCloudKeyEnvVars = {
  'ANTHROPIC_API_KEY',
  'OPENAI_API_KEY',
  'GEMINI_API_KEY',
  'OPENROUTER_API_KEY',
  'META_MODEL_API_KEY',
};

/// The `anthropic-version` header: with it, sampling parameters are a 400.
const String kAnthropicVersion = '2026-10-21';

/// The beta header of the server-side refusal fallback.
const String kAnthropicFallbackBeta = 'server-side-fallback-2026-07-01';

/// `max_tokens` when the profile sets no limit: the Messages API needs one.
const int kCloudDefaultMaxTokens = 64000;

/// The most output a current Claude model gives in one answer.
const int kCloudMaxOutputTokens = 128000;

/// How much conversation an agent call of a cloud project sends, in
/// characters: Qwen's budget, the user's choice of 2026-11-21.
const int kCloudDefaultContextChars = 120000;

/// The monthly cap a project is offered when the cloud is turned on.
const double kCloudDefaultCapUsd = 20.0;

/// The share of the cap at which the person is warned.
const double kCloudWarnShare = 0.8;

/// A key the HTTP stack can send: printable ASCII, no spaces, not empty.
/// Anything else (a zero-width space from a web page, an accented letter, a
/// newline inside quotes) would make dart:io throw an error that prints the
/// key.
bool isSendableKey(String key) =>
    key.isNotEmpty && key.codeUnits.every((c) => c > 0x20 && c < 0x7f);
