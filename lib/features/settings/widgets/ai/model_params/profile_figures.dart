/// What a profile's numbers come to: the minutes a length keeps the GPU, the
/// line of the summary, the total under a call and the warnings W1–W7
/// (spec 2026-10-20-model-params, «Intervalli», «Avvisi» and «Come risponde,
/// uso per uso»).
///
/// Pure Dart, like the words in `model_params_text.dart`: the summary and the
/// editor only lay out what is worked out here.
library;

import '../../../../../core/model_params/backend_caps.dart' show Dialect;
import '../../../../../core/model_params/gpu_time_estimate.dart';
import '../../../../../core/model_params/model_params.dart';
import '../../../../../core/model_params/model_params_resolver.dart';
import '../../../../../core/model_params/model_profile.dart';
import '../../../../../core/services/engine_profiles.dart';
import '../../../../../core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

import 'model_params_text.dart';

/// A wait longer than this earns a ⚠ in the summary (spec, «Come risponde,
/// uso per uso»).
const Duration kLongWait = Duration(minutes: 30);

/// Below this total, an engine with no ceiling for the reasoning can spend
/// the whole of it thinking (W1).
const int _smallTotal = 2048;

/// The tokens a second an engine goes at: the average Qwen reports, else the
/// measured reference, else nothing.
typedef TokPerSec = double? Function(LocalAiBackend engine);

/// How long [p] can keep [engine]: `min(tokens ÷ speed, time limit)`, and for
/// «Nessun limite» the context the server stops at. Null where there is no
/// speed to say it with.
Duration? callEstimate(
  ModelParams p,
  LocalAiBackend engine,
  double? tokPerSec,
) => estimateGpuTime(
  tokens: p.maxTokens,
  tokPerSec: tokPerSec,
  cap: p.timeLimit,
  serverContext: EngineProfile.of(engine).serverContextTokens,
);

// ---------------------------------------------------------------------------
// The summary line.
// ---------------------------------------------------------------------------

/// What a row of the summary says of one profile, after its engine.
class ProfileSummaryLine {
  const ProfileSummaryLine({
    required this.reasoning,
    required this.length,
    required this.limit,
    required this.longWait,
  });

  /// «ragiona (fino a 8 192)» · «ragionamento spento (acceso nel testo
  /// proposto)».
  final String reasoning;

  /// «fino a 16 384 token ≈ 5 min» · «600 / 400 / 3 000 token».
  final String length;

  /// «nessun tempo massimo» · «tempo massimo 90 s» · «ricerca entro 15 min».
  final String limit;

  /// The estimate is above [kLongWait]: the row carries a ⚠.
  final bool longWait;
}

/// The summary line of profile [id] on [engine], at [tokPerSec]. [dialect] is
/// what that engine speaks: only llama.cpp can close the reasoning at the
/// space it was given, so the others do not get a ceiling promised.
ProfileSummaryLine summarizeProfile({
  required ModelProfiles profiles,
  required ModelProfileId id,
  required LocalAiBackend engine,
  required Dialect dialect,
  required double? tokPerSec,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final profile = profiles.profileFor(id);
  final calls = [
    for (final use in summaryUses(id)) resolveModelParams(profiles, use),
  ];
  Duration? longest;
  for (final c in calls) {
    final d = callEstimate(c, engine, tokPerSec);
    if (d != null && (longest == null || d > longest)) longest = d;
  }
  // Every call of a profile has the profile's time limit: the estimate that
  // the limit capped says the limit (spec, R10 and «Intervalli»).
  final estimate = longest == null
      ? ''
      : ' ${formatApprox(longest, cap: profile.timeLimit)}';
  return ProfileSummaryLine(
    reasoning: _reasoningPhrase(
      profile,
      t,
      ceiling: dialect == Dialect.llamacpp,
    ),
    length:
        '${_lengthPhrase(calls, engine, t, profileThinking: profile.thinking)}'
        '$estimate',
    limit: _limitPhrase(id, profile, t),
    longWait: longest != null && longest > kLongWait,
  );
}

String _reasoningPhrase(
  ModelProfile p,
  AppLocalizations t, {
  required bool ceiling,
}) {
  final exceptions = thinkingExceptions(p, t);
  switch (p.thinking) {
    case ThinkingMode.on:
      final space = p.thinkingTokens.tokens;
      final details = [
        if (ceiling)
          space == null ? t.mpRsNoCeiling : t.mpRsUpTo(formatTokens(space)),
        ?exceptions,
      ];
      return details.isEmpty
          ? t.mpRsReasons
          : t.mpRsReasonsWith(details.join('; '));
    case ThinkingMode.engineDefault:
      return '${t.mpRsEngineDefault}'
          '${exceptions == null ? '' : ' ($exceptions)'}';
    case ThinkingMode.off:
      return '${t.mpRsOff}'
          '${exceptions == null ? '' : ' ($exceptions)'}';
  }
}

String _lengthPhrase(
  List<ModelParams> calls,
  LocalAiBackend engine,
  AppLocalizations t, {
  required ThinkingMode profileThinking,
}) {
  final totals = [for (final c in calls) c.maxTokens];
  if (totals.every((n) => n == null)) {
    final context = EngineProfile.of(engine).serverContextTokens;
    // The context rounded down to the thousand: «~65 000».
    return context == null
        ? t.mpLenNoCap
        : t.mpLenToContext(formatTokens(context ~/ 1000 * 1000));
  }

  // The profile does not reason itself and some of its calls do (the research
  // that thinks only in the text): the answers as they are and the space that
  // is added to those that think, once — «600 / 400 / 3 000 + 4 096 token».
  // A profile that reasons with one call off (the quick one, with the news
  // digest) has no such space to add to the rest: it lists its totals.
  final reasoning = [for (final c in calls) c.thinking != ThinkingMode.off];
  final space = calls.first.thinkingTokens.tokens;
  final mixed =
      profileThinking == ThinkingMode.off &&
      reasoning.contains(true) &&
      reasoning.contains(false);
  if (mixed &&
      space != null &&
      calls.every((c) => !c.answerTokens.isUnlimited)) {
    final answers = [
      for (final c in calls) formatTokens(c.answerTokens.tokens!),
    ];
    return t.mpTokensList('${answers.join(' / ')} + ${formatTokens(space)}');
  }

  final distinct = <int?>[];
  for (final n in totals) {
    if (!distinct.contains(n)) distinct.add(n);
  }
  if (distinct.length == 1) {
    return t.mpLenUpToTokens(formatTokens(distinct.single!));
  }
  final each = [
    for (final n in distinct) n == null ? t.mpLenNoLimit : formatTokens(n),
  ];
  return t.mpTokensList(each.join(' / '));
}

String _limitPhrase(ModelProfileId id, ModelProfile p, AppLocalizations t) {
  final time = p.timeLimit;
  final limit = time == null ? null : t.mpLimTime(formatLimit(time));
  if (id == ModelProfileId.research) {
    final ceiling =
        p.researchCeiling ??
        ModelProfiles.defaults.profileFor(id).researchCeiling!;
    return [?limit, t.mpLimResearch(formatLimit(ceiling))].join(' · ');
  }
  return limit ?? t.mpLimNone;
}

// ---------------------------------------------------------------------------
// The total under a call.
// ---------------------------------------------------------------------------

/// «Tetto totale 16 384 token · ≈ 5 min su Qwen · ≈ 1 h 54 min su DS4», the
/// line under each call of the editor. «Nessun limite» says the context the
/// server stops at, and what Ollama does instead (it does not stop).
String totalLine(ModelParams p, TokPerSec tokPerSec, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  final total = p.maxTokens;
  final parts = [
    total == null ? t.mpTotNoLimit : t.mpTotCap(formatTokens(total)),
  ];
  for (final engine in [LocalAiBackend.llamacpp, LocalAiBackend.ds4]) {
    final d = callEstimate(p, engine, tokPerSec(engine));
    if (d != null) {
      parts.add(
        t.mpTimeOnEngine(
          formatApprox(d, cap: p.timeLimit),
          engineShortName(engine, t),
        ),
      );
    }
  }
  if (total == null) {
    parts.add(t.mpTotOllama);
  }
  return parts.join(' · ');
}

// ---------------------------------------------------------------------------
// Warnings: they do not block, they stand next to the field.
// ---------------------------------------------------------------------------

/// One warning of the spec's list, with its code (W1…W7).
class ParamWarning {
  const ParamWarning(this.id, this.text);

  final String id;
  final String text;

  @override
  String toString() => '$id: $text';
}

/// W4: a length above the context of the engine that answers. Null where the
/// engine has no context to say, or the length has none.
ParamWarning? lengthWarning(
  ModelParams p,
  LocalAiBackend primary, [
  AppLocalizations? l10n,
]) {
  final t = l10n ?? italianL10n;
  final context = EngineProfile.of(primary).serverContextTokens;
  final total = p.maxTokens;
  if (context == null || total == null || total <= context) return null;
  return ParamWarning(
    'W4',
    t.mpW4(engineShortName(primary, t), formatTokens(context)),
  );
}

/// W5: keep-alive «Sempre» on Ollama. It keeps the model in memory for good,
/// and Qwen and DS4 each want nearly the whole card. Null for any other
/// choice.
ParamWarning? keepAliveWarning(EngineTuning t, [AppLocalizations? l10n]) =>
    t.keepAlive == '-1' ? ParamWarning('W5', (l10n ?? italianL10n).mpW5) : null;

/// How many characters an agent call may be worth at one token each: the
/// pessimistic reading of three characters to a token that W6 compares the
/// agent's input budget with.
const int _charsPerTokenFloor = 3;

/// What the runner cuts a first step to when the server refuses it for its
/// size (`agentic_runner.dart`, `_chatSafe`): said in characters.
const int _overflowRetryChars = 6000;

/// W6: the agent's input per call, in characters, against the context of the
/// server in tokens. Past three characters to a token the first step will
/// not fit: the server refuses it and the agent cuts it to 6 000 characters.
/// Ollama is the exception ([refuses] false): it never refuses a prompt, its
/// context slides and the start of the task is lost without a word (R2). Null
/// where the context is not known — Ollama's depends on the model and on what
/// it was loaded with, a custom server's is anyone's.
ParamWarning? contextBudgetWarning({
  required int contextChars,
  required int? contextTokens,
  bool refuses = true,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  if (contextTokens == null || contextTokens <= 0) return null;
  if (contextChars <= contextTokens * _charsPerTokenFloor) return null;
  return ParamWarning(
    'W6',
    refuses ? t.mpW6Refuse(formatTokens(_overflowRetryChars)) : t.mpW6Slide,
  );
}

/// The warnings of profile [id]: W1, W2, W3 and, for the research, W7. W4
/// stands next to each call ([lengthWarning]); W5 and W6 stand in «Avanzato»,
/// next to the field they speak of.
///
/// [primary] and [primaryDialect] are the engine that answers now;
/// [ollamaInRoute] is whether Ollama is the primary or the reserve that is
/// switched on. [researchSources] is how many pages the research reads.
List<ParamWarning> profileWarnings({
  required ModelProfiles profiles,
  required ModelProfileId id,
  required LocalAiBackend primary,
  required Dialect primaryDialect,
  required bool ollamaInRoute,
  required TokPerSec tokPerSec,
  int researchSources = 6,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final profile = profiles.profileFor(id);
  final params = {
    for (final use in ModelUse.values)
      if (use.profile == id) use: resolveModelParams(profiles, use),
  };
  final warnings = <ParamWarning>[];

  // W1: reasoning on an engine with no ceiling for it, in a small total.
  if (primaryDialect != Dialect.llamacpp) {
    final names = [
      for (final e in params.entries)
        if (e.value.thinking != ThinkingMode.off &&
            (e.value.maxTokens ?? _smallTotal) < _smallTotal)
          useLabel(e.key, t),
    ];
    if (names.isNotEmpty) {
      warnings.add(
        ParamWarning(
          'W1',
          t.mpW1(
            engineShortName(primary, t),
            formatTokens(_smallTotal),
            _join(names, t),
          ),
        ),
      );
    }
  }

  final noLimit = params.values.any((p) => p.maxTokens == null);
  // W2: no limit, no time limit, and Ollama on the route.
  if (noLimit && profile.timeLimit == null && ollamaInRoute) {
    warnings.add(ParamWarning('W2', t.mpW2));
  }
  // W3: no limit, no time limit and no guard, on any engine.
  if (noLimit && profile.timeLimit == null && !profile.stopOnRepetition) {
    warnings.add(ParamWarning('W3', t.mpW3));
  }

  if (id == ModelProfileId.research) {
    final w7 = _researchWarning(
      profile: profile,
      questions: params[ModelUse.researchQuestions]!,
      note: params[ModelUse.researchNote]!,
      compose: params[ModelUse.researchCompose]!,
      primary: primary,
      tokPerSec: tokPerSec,
      sources: researchSources,
      t: t,
    );
    if (w7 != null) warnings.add(w7);
  }
  return warnings;
}

/// W7: the whole research against its ceiling. The estimate is the
/// questions, one note per page and the text — the calls that always run —
/// at the speed of the engine that answers; the audit and the sources'
/// context come after and are not counted, so it is a lower bound.
ParamWarning? _researchWarning({
  required ModelProfile profile,
  required ModelParams questions,
  required ModelParams note,
  required ModelParams compose,
  required LocalAiBackend primary,
  required TokPerSec tokPerSec,
  required int sources,
  required AppLocalizations t,
}) {
  final ceiling =
      profile.researchCeiling ??
      ModelProfiles.defaults
          .profileFor(ModelProfileId.research)
          .researchCeiling!;
  final calls = 2 + sources;

  Duration? whole(LocalAiBackend engine) {
    final speed = tokPerSec(engine);
    final q = callEstimate(questions, engine, speed);
    final n = callEstimate(note, engine, speed);
    final c = callEstimate(compose, engine, speed);
    if (q == null || n == null || c == null) return null;
    return q + n * sources + c;
  }

  final reasons = [
    questions,
    note,
    compose,
  ].any((p) => p.thinking != ThinkingMode.off);
  final mine = whole(primary);
  if (reasons && mine != null && mine > ceiling) {
    final says = [
      for (final e in [LocalAiBackend.llamacpp, LocalAiBackend.ds4])
        if (whole(e) case final d?)
          t.mpTimeOnEngine(formatApprox(d), engineShortName(e, t)),
    ];
    return ParamWarning(
      'W7',
      t.mpW7Reason('${ceiling.inMinutes}', '$calls', _join(says, t)),
    );
  }
  final perCall = profile.timeLimit;
  if (perCall != null && perCall * calls > ceiling) {
    return ParamWarning(
      'W7',
      t.mpW7Time(
        formatLimit(perCall),
        '$calls',
        formatLimit(perCall * calls),
        formatLimit(ceiling),
      ),
    );
  }
  return null;
}

String _join(List<String> names, AppLocalizations t) => names.length == 1
    ? names.single
    : t.mpListAnd(names.sublist(0, names.length - 1).join(', '), names.last);
