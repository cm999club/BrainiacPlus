/// From the saved profiles to the parameters of one call.
library;

import '../services/local_ai_presets.dart';
import 'model_params.dart';
import 'model_profile.dart';

/// Resolves [use] against [profiles]: the call's row and its profile's
/// reasoning, protections and sampling, plus a snapshot of every engine's
/// tuning. Read on every call, from the profiles as they are now.
///
/// A call's own «Ragionamento» wins over its profile's (`thinking` of the
/// row); a row that says nothing follows the profile. [backstopTokens] is
/// Ollama's context for the model that will answer, when known.
ModelParams resolveModelParams(
  ModelProfiles profiles,
  ModelUse use, {
  int? backstopTokens,
}) {
  final profile = profiles.profileFor(use.profile);
  // A profile built by hand without this row falls back to the default one.
  final call =
      profile.calls[use] ??
      ModelProfiles.defaults.profiles[use.profile]!.calls[use]!;
  return ModelParams(
    use: use,
    thinking: call.thinking ?? profile.thinking,
    effort: profile.effort,
    answerTokens: call.answerTokens,
    thinkingTokens: profile.thinkingTokens,
    temperature: call.temperature,
    topP: profile.topP,
    presencePenalty: profile.presencePenalty,
    frequencyPenalty: profile.frequencyPenalty,
    seed: profile.seed,
    stop: profile.stop,
    timeLimit: profile.timeLimit,
    stopOnRepetition: profile.stopOnRepetition,
    backstopTokens: backstopTokens,
    engines: {
      for (final engine in LocalAiBackend.values)
        engine: profiles.engineFor(engine),
    },
    customDialect: profiles.customDialect,
  );
}

/// Every limited total of [profiles], one per use: the numbers of tokens a
/// reply can be stopped at by its profile. What the server log reads a
/// finished request against («al tetto»): a reply of exactly one of them was
/// almost certainly cut there. A use with no limit has none, and two uses
/// with the same total count once.
Set<int> replyTotals(ModelProfiles profiles) => {
  for (final use in ModelUse.values)
    ?resolveModelParams(profiles, use).maxTokens,
};
