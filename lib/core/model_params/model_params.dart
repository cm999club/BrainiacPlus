/// Everything one call to the model starts with, before it is known which
/// engine will answer (spec 2026-10-20-model-params, «Risoluzione dei
/// parametri»).
///
/// Pure Dart. A [ModelParams] is resolved from the profiles on every call
/// ([resolveModelParams]), never held by a client: a slider must not
/// rebuild a runner that is working (R8). What the engine gets — which keys,
/// which values — is decided per attempt by `mapRequest`.
library;

import '../services/local_ai_presets.dart';
import 'model_profile.dart';
import 'token_limit.dart';

/// The parameters of one call.
class ModelParams {
  const ModelParams({
    required this.use,
    this.thinking = ThinkingMode.engineDefault,
    this.effort,
    this.answerTokens = TokenLimit.unlimited,
    this.thinkingTokens = TokenLimit.unlimited,
    this.temperature,
    this.topP,
    this.presencePenalty,
    this.frequencyPenalty,
    this.seed,
    this.stop = const [],
    this.timeLimit,
    this.stopOnRepetition = false,
    this.backstopTokens,
    this.engines = const {},
    this.customDialect = CustomDialect.openai,
  });

  /// Nothing sent, nothing guarded: what the tests and the fake clients use.
  static const ModelParams serverDefaults = ModelParams(
    use: ModelUse.chatReply,
  );

  final ModelUse use;

  /// The call's own choice, or its profile's.
  final ThinkingMode thinking;
  final ReasoningEffort? effort;

  /// «Risposta»: the answer's own length.
  final TokenLimit answerTokens;

  /// «Spazio per ragionare»: added to the answer to make the total.
  final TokenLimit thinkingTokens;

  /// Every null is «Predefinito del server»: the key is not sent.
  final double? temperature;
  final double? topP;
  final double? presencePenalty;
  final double? frequencyPenalty;
  final int? seed;
  final List<String> stop;

  /// «Tempo massimo per risposta»; null = «Nessuno».
  final Duration? timeLimit;

  /// «Fermati se si ripete».
  final bool stopOnRepetition;

  /// Ollama: the model's context, from `/api/show`; null = unknown. The
  /// transport stops an Ollama reply that has no other limit at this many
  /// tokens: with context shift on, a reply longer than its context is a
  /// loop by definition.
  final int? backstopTokens;

  /// The snapshot of «Avanzato» for every engine.
  final Map<LocalAiBackend, EngineTuning> engines;

  /// What a «Personalizzato» server speaks.
  final CustomDialect customDialect;

  /// The tuning of [engine]: the user's, or its default.
  EngineTuning tuningFor(LocalAiBackend engine) =>
      engines[engine] ?? EngineTuning.defaultFor(engine);

  /// What `max_tokens` says (D2): null means the key is not sent («Nessun
  /// limite»). With thinking off, the answer alone. Otherwise answer + space
  /// to reason — and no total at all if either has no limit.
  ///
  /// «Predefinito del motore» counts as on: the engine may reason, so it
  /// needs the room. A space of zero tokens (no screen offers it) adds
  /// nothing: how a bare `max_tokens` is said without a budget.
  int? get maxTokens {
    if (thinking == ThinkingMode.off) return answerTokens.tokens;
    final answer = answerTokens.tokens;
    final space = thinkingTokens.tokens;
    if (answer == null || space == null) return null;
    return answer + space;
  }

  /// The cap on the reasoning alone (llama.cpp only): the space, when the
  /// call may reason and the space has a limit. Null = not sent.
  int? get reasoningBudget {
    if (thinking == ThinkingMode.off) return null;
    final space = thinkingTokens.tokens;
    return space == null || space <= 0 ? null : space;
  }

  /// The same parameters with twice the length; a length without limit stays
  /// without limit.
  ModelParams doubled() => copyWith(
    answerTokens: answerTokens.doubled(),
    thinkingTokens: thinkingTokens.doubled(),
  );

  /// Replaces what it is given. A null keeps the field: there is no way to
  /// clear one here, and none is needed — a call is resolved afresh.
  ModelParams copyWith({
    ModelUse? use,
    ThinkingMode? thinking,
    ReasoningEffort? effort,
    TokenLimit? answerTokens,
    TokenLimit? thinkingTokens,
    double? temperature,
    double? topP,
    double? presencePenalty,
    double? frequencyPenalty,
    int? seed,
    List<String>? stop,
    Duration? timeLimit,
    bool? stopOnRepetition,
    int? backstopTokens,
    Map<LocalAiBackend, EngineTuning>? engines,
    CustomDialect? customDialect,
  }) => ModelParams(
    use: use ?? this.use,
    thinking: thinking ?? this.thinking,
    effort: effort ?? this.effort,
    answerTokens: answerTokens ?? this.answerTokens,
    thinkingTokens: thinkingTokens ?? this.thinkingTokens,
    temperature: temperature ?? this.temperature,
    topP: topP ?? this.topP,
    presencePenalty: presencePenalty ?? this.presencePenalty,
    frequencyPenalty: frequencyPenalty ?? this.frequencyPenalty,
    seed: seed ?? this.seed,
    stop: stop ?? this.stop,
    timeLimit: timeLimit ?? this.timeLimit,
    stopOnRepetition: stopOnRepetition ?? this.stopOnRepetition,
    backstopTokens: backstopTokens ?? this.backstopTokens,
    engines: engines ?? this.engines,
    customDialect: customDialect ?? this.customDialect,
  );
}
