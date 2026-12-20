/// How each use of the model answers: five profiles with the numbers a
/// call is made with, and per-engine tuning (spec 2026-10-20-model-params).
///
/// Pure Dart. Every figure the app used to write in the code lives here, in
/// [ModelProfiles.defaults], each with the commit it came from — nothing
/// else in `lib/` should hold a temperature or a token count (the guard
/// test `no_hardcoded_params_test.dart` keeps it so).
///
/// The JSON is lenient, and one rule governs all of it (D5, «La regola del
/// null»): a field is a value or a written marker — `"unlimited"` for a
/// length, `"none"` for the reply time limit, `"server"` for sampling — and
/// a null, a missing key, a wrong type or a number out of its interval
/// means the field's default, never «no limit», never «none», never «the
/// server's». «No limit» is something a person chose, not something a
/// stray null turns into. Every object keeps the keys it does not know, so
/// a field written by a newer build survives this build's save (D15).
library;

import 'dart:convert';

import '../services/local_ai_presets.dart';
import 'token_limit.dart';

/// The marker a settings file holds for «Predefinito del server»: the key
/// is not sent, the server uses its own.
const String kServerMarker = 'server';

/// The marker for «Nessuno» as the reply time limit.
const String kNoneMarker = 'none';

/// Which profile a call belongs to.
enum ModelProfileId { chat, agent, background, research, quick }

/// One kind of call to the model. A profile holds one row per use.
enum ModelUse {
  chatReply(ModelProfileId.chat),
  agentStep(ModelProfileId.agent),
  backgroundStep(ModelProfileId.background),
  teamPlanner(ModelProfileId.background),
  teamSynthesis(ModelProfileId.background),
  researchQuestions(ModelProfileId.research),
  researchNote(ModelProfileId.research),
  researchCompose(ModelProfileId.research),

  /// The claim audit of a description proposal (`c6b48826`): one more call
  /// after the compose, added to the research after the spec.
  researchAudit(ModelProfileId.research),

  /// The sources' context under a description the audit kept as it is
  /// (`5ecda431`): the same, one call more.
  researchContext(ModelProfileId.research),
  architect(ModelProfileId.quick),
  automationAssistant(ModelProfileId.quick),

  /// The machine pages' expert (spec 2026-10-22-machine-pages, phase 2):
  /// one streamed reading of a snapshot of the processor, memory, GPU or
  /// disks, asked by a click and read while it arrives.
  machineExpert(ModelProfileId.quick),

  /// The news tile's digest (dashboard board, phase 2): three summary lines
  /// and a few headlines rewritten by index over the items the local search
  /// found, made in the background and shown under the headlines.
  newsDigest(ModelProfileId.quick),

  /// The project history (spec 2026-11-10 §6.4): «In breve» on a commit,
  /// «✦ Spiega» on a block, questions under a diff, and the proposed
  /// commit message. Read-only, streamed, asked by the person.
  historyExplainer(ModelProfileId.quick);

  const ModelUse(this.profile);

  /// The profile whose row this use is.
  final ModelProfileId profile;
}

/// «Predefinito del motore» · «Acceso» · «Spento».
enum ThinkingMode { engineDefault, on, off }

/// «Bassa · Media · Alta»; null is «Predefinita». Never `minimal` nor `max`:
/// on the Qwen template they `raise_exception`, a 500 no refusal path takes
/// (D17).
enum ReasoningEffort { low, medium, high }

/// What a «Personalizzato» server speaks: «OpenAI rigido · llama.cpp ·
/// Ollama» (D13).
enum CustomDialect { openai, llamacpp, ollama }

/// «Preciso» and «Creativo» (D14): a quick start that fills the sampling
/// fields of a profile once. Nothing links the profile to it afterwards.
enum SamplingPreset { precise, creative }

/// «Not given», for the `copyWith` of a field that can also be cleared: a
/// null there means «Predefinito del server» (or «Nessuno»), so it can not
/// also mean «keep».
const Object _keep = Object();

/// A number given to a `copyWith` as a number (`1` for `1.0`), or null.
double? _asDouble(Object? v) => (v as num?)?.toDouble();

/// A closed interval, for the screen, the JSON and the request alike.
class NumRange {
  const NumRange(this.min, this.max);

  final num min;
  final num max;

  bool contains(num v) => v >= min && v <= max;

  double clampDouble(num v) => v.clamp(min, max).toDouble();

  int clampInt(num v) => v.clamp(min, max).round();
}

/// The validation intervals of «Intervalli» (spec): what the screen can
/// produce, what `fromJson` accepts and what the request mapper clamps to
/// (I7). Documented limits, not generation parameters.
abstract final class ParamLimits {
  // Lengths.
  static const int answerTokensMin = 64;
  static const int thinkingTokensMin = 256;
  static const int tokensMax = 262144;

  // Times.
  static const Duration timeLimitMin = Duration(seconds: 30);
  static const Duration timeLimitMax = Duration(hours: 6);
  static const Duration researchCeilingMin = Duration(minutes: 5);
  static const Duration researchCeilingMax = Duration(minutes: 120);

  // The chat.
  static const NumRange historyMessages = NumRange(2, 50);

  // Stop words (OpenAI: at most four).
  static const int stopMaxCount = 4;
  static const int stopMaxChars = 32;

  // Sampling, per profile.
  static const NumRange temperature = NumRange(0, 2);
  static const NumRange topP = NumRange(0.05, 1);
  static const NumRange penalty = NumRange(-2, 2);
  static const NumRange seed = NumRange(1, 2147483647);

  // Sampling, per engine.
  static const NumRange topK = NumRange(0, 200);
  static const NumRange minP = NumRange(0, 1);
  static const NumRange typicalP = NumRange(0.05, 1);
  static const NumRange repeatPenalty = NumRange(1, 2);

  /// b11081 answers 400 to `-1`.
  static const NumRange repeatLastN = NumRange(0, 4096);
  static const NumRange dryMultiplier = NumRange(0, 2);

  /// A base below 1 silently goes back to 1.75 on the server.
  static const NumRange dryBase = NumRange(1, 4);
  static const NumRange dryAllowedLength = NumRange(1, 20);

  /// b11081 answers 400 below 0.
  static const NumRange dryPenaltyLastN = NumRange(0, 4096);
  static const NumRange xtcProbability = NumRange(0, 1);
  static const NumRange xtcThreshold = NumRange(0, 0.5);
  static const NumRange topNSigma = NumRange(0, 5);
  static const NumRange dynatempRange = NumRange(0, 2);
  static const NumRange dynatempExponent = NumRange(0.1, 4);
  static const NumRange mirostat = NumRange(0, 2);
  static const NumRange mirostatTau = NumRange(0, 10);
  static const NumRange mirostatEta = NumRange(0, 1);

  /// Entries of the sampler order, `;`-separated. An unknown name is a 400.
  static const int samplersMaxEntries = 12;

  // The agent's input budget, in characters.
  static const NumRange contextChars = NumRange(8000, 400000);

  /// «JSON extra»: an object of at most 4 KB.
  static const int extraJsonMaxBytes = 4096;

  /// «Tieni in memoria»: `0` unload now, `5m` Ollama's default, `-1` always.
  static const Set<String> keepAliveChoices = {'0', '5m', '30m', '1h', '-1'};

  /// How long the image reader stays in Ollama after a turn it read, while
  /// another engine (DS4, Qwen) answers the rest: out of the GPU sooner
  /// than Ollama's five minutes (spec 2026-11-20-images-settings, phase 3).
  /// Sent by the chat for that turn only. Not one of [keepAliveChoices]:
  /// «Avanzato» never offers it, and `fromJson` never reads it back.
  static const String readerKeepAlive = '2m';
}

// ---------------------------------------------------------------------------
// Lenient reading helpers: the same few rules for every field.
// ---------------------------------------------------------------------------

Map<String, Object?>? _asMap(Object? raw) => raw is Map
    ? {
        for (final e in raw.entries)
          if (e.key is String) e.key as String: e.value,
      }
    : null;

Map<String, Object?> _unknownKeys(Map<String, Object?> m, Set<String> known) =>
    {
      for (final e in m.entries)
        if (!known.contains(e.key)) e.key: e.value,
    };

T? _enumByName<T extends Enum>(List<T> values, Object? raw) {
  if (raw is! String) return null;
  for (final v in values) {
    if (v.name == raw) return v;
  }
  return null;
}

int? _wholeNumber(Object? raw) => switch (raw) {
  final int i => i,
  final double d when d.isFinite && d == d.truncateToDouble() => d.toInt(),
  _ => null,
};

/// A sampling number: a value in [range], the marker (null: the server's
/// own), or — for anything else — [fallback].
double? _samplingDouble(
  Object? raw, {
  required double? fallback,
  required NumRange range,
}) {
  if (raw == kServerMarker) return null;
  final v = raw is num && raw.isFinite ? raw.toDouble() : null;
  return v == null || !range.contains(v) ? fallback : v;
}

int? _samplingInt(
  Object? raw, {
  required int? fallback,
  required NumRange range,
}) {
  if (raw == kServerMarker) return null;
  final v = _wholeNumber(raw);
  return v == null || !range.contains(v) ? fallback : v;
}

int _boundedInt(Object? raw, {required int fallback, required NumRange range}) {
  final v = _wholeNumber(raw);
  return v == null || !range.contains(v) ? fallback : v;
}

bool _bool(Object? raw, bool fallback) => raw is bool ? raw : fallback;

// ---------------------------------------------------------------------------
// One call of a profile.
// ---------------------------------------------------------------------------

/// One row of a profile: what a single call is allowed and how it samples.
class CallSettings {
  const CallSettings({
    required this.answerTokens,
    this.temperature,
    this.thinking,
    this.unknown = const {},
  });

  /// «Risposta»: the answer's own length. With the profile's thinking space
  /// it makes the total (D2).
  final TokenLimit answerTokens;

  /// Null = «Predefinito del server»: the key is not sent.
  final double? temperature;

  /// Null = «come il profilo».
  final ThinkingMode? thinking;

  /// Keys of this object this build does not know, written back as read.
  final Map<String, Object?> unknown;

  static const _known = {'answerTokens', 'temperature', 'thinking'};

  /// The same row with what is given changed. A null [temperature] is
  /// «Predefinito del server», a null [thinking] is «come il profilo»;
  /// leave them out to keep them.
  CallSettings copyWith({
    TokenLimit? answerTokens,
    Object? temperature = _keep,
    Object? thinking = _keep,
    Map<String, Object?>? unknown,
  }) => CallSettings(
    answerTokens: answerTokens ?? this.answerTokens,
    temperature: identical(temperature, _keep)
        ? this.temperature
        : _asDouble(temperature),
    thinking: identical(thinking, _keep)
        ? this.thinking
        : thinking as ThinkingMode?,
    unknown: unknown ?? this.unknown,
  );

  /// Reads one call; [fallback] answers for anything unreadable.
  factory CallSettings.fromJson(Object? raw, CallSettings fallback) {
    final m = _asMap(raw);
    if (m == null) return fallback;
    return CallSettings(
      answerTokens: TokenLimit.parse(
        m['answerTokens'],
        fallback: fallback.answerTokens,
        min: ParamLimits.answerTokensMin,
        max: ParamLimits.tokensMax,
      ),
      temperature: _samplingDouble(
        m['temperature'],
        fallback: fallback.temperature,
        range: ParamLimits.temperature,
      ),
      thinking:
          _enumByName(ThinkingMode.values, m['thinking']) ?? fallback.thinking,
      unknown: _unknownKeys(m, _known),
    );
  }

  Map<String, Object?> toJson() => {
    ...unknown,
    'answerTokens': answerTokens.toJson(),
    'temperature': temperature ?? kServerMarker,
    if (thinking != null) 'thinking': thinking!.name,
  };
}

// ---------------------------------------------------------------------------
// The agent's tools.
// ---------------------------------------------------------------------------

/// What an agent run may use besides its own tools: native tool calls and
/// the code map's features. Read when a runner is built, not per call: a
/// tool catalogue does not change under an agent that is working (D18).
class AgentTools {
  const AgentTools({
    this.nativeToolCalls = true,
    this.codeMapBrief = false,
    this.codeMapTool = false,
    this.codeMapApi = false,
    this.plannerMap = false,
    this.mcpScript = false,
    this.unknown = const {},
  });

  /// `tools` + `tool_choice: auto`. Off: only the text-block parser.
  final bool nativeToolCalls;

  /// The map takes the place of the file list in a project's context.
  final bool codeMapBrief;

  /// The `code_map` tool. Needs [codeMapBrief]: never true without it.
  final bool codeMapTool;

  /// The API of the types an error names arrives without asking.
  final bool codeMapApi;

  /// The team planner reads the map. Only Sfondo e team shows it; Agente
  /// carries the same value so the two profiles' features agree.
  final bool plannerMap;

  /// The `mcp_script` tool: a Python script calls the MCP tools as
  /// functions, in a sandbox (spec 2026-11-03). Off until measured on Qwen.
  final bool mcpScript;

  final Map<String, Object?> unknown;

  static const _known = {
    'nativeToolCalls',
    'codeMapBrief',
    'codeMapTool',
    'codeMapApi',
    'plannerMap',
    'mcpScript',
  };

  /// The same tools with what is given changed. The tool without the map is
  /// not a thing: it follows the map off, and can not be asked for without
  /// it.
  AgentTools copyWith({
    bool? nativeToolCalls,
    bool? codeMapBrief,
    bool? codeMapTool,
    bool? codeMapApi,
    bool? plannerMap,
    bool? mcpScript,
    Map<String, Object?>? unknown,
  }) {
    final brief = codeMapBrief ?? this.codeMapBrief;
    return AgentTools(
      nativeToolCalls: nativeToolCalls ?? this.nativeToolCalls,
      codeMapBrief: brief,
      codeMapTool: brief && (codeMapTool ?? this.codeMapTool),
      codeMapApi: codeMapApi ?? this.codeMapApi,
      plannerMap: plannerMap ?? this.plannerMap,
      mcpScript: mcpScript ?? this.mcpScript,
      unknown: unknown ?? this.unknown,
    );
  }

  factory AgentTools.fromJson(Object? raw, AgentTools fallback) {
    final m = _asMap(raw);
    if (m == null) return fallback;
    final brief = _bool(m['codeMapBrief'], fallback.codeMapBrief);
    return AgentTools(
      nativeToolCalls: _bool(m['nativeToolCalls'], fallback.nativeToolCalls),
      codeMapBrief: brief,
      // The tool without the map is not a thing (CodeMapFeatures asserts it).
      codeMapTool: brief && _bool(m['codeMapTool'], fallback.codeMapTool),
      codeMapApi: _bool(m['codeMapApi'], fallback.codeMapApi),
      plannerMap: _bool(m['plannerMap'], fallback.plannerMap),
      mcpScript: _bool(m['mcpScript'], fallback.mcpScript),
      unknown: _unknownKeys(m, _known),
    );
  }

  Map<String, Object?> toJson() => {
    ...unknown,
    'nativeToolCalls': nativeToolCalls,
    'codeMapBrief': codeMapBrief,
    'codeMapTool': codeMapTool && codeMapBrief,
    'codeMapApi': codeMapApi,
    'plannerMap': plannerMap,
    'mcpScript': mcpScript,
  };
}

// ---------------------------------------------------------------------------
// A profile.
// ---------------------------------------------------------------------------

/// How one use answers: reasoning, lengths, sampling, time and protections.
class ModelProfile {
  const ModelProfile({
    required this.calls,
    this.thinking = ThinkingMode.on,
    this.effort,
    this.thinkingTokens = const TokenLimit.limited(8192),
    this.topP,
    this.seed,
    this.stop = const [],
    this.presencePenalty,
    this.frequencyPenalty,
    this.timeLimit,
    this.stopOnRepetition = true,
    this.historyMessages,
    this.researchCeiling,
    this.tools,
    this.unknown = const {},
    this.unknownCalls = const {},
  });

  /// «Ragionamento» of the whole profile; a call may say otherwise.
  final ThinkingMode thinking;

  /// Null = «Predefinita».
  final ReasoningEffort? effort;

  /// «Spazio per ragionare»: added to the answer to make the total.
  final TokenLimit thinkingTokens;

  /// One row per use of this profile, exactly.
  final Map<ModelUse, CallSettings> calls;

  /// Null = «Predefinito del server» (also for the next four).
  final double? topP;

  /// Null = «Casuale».
  final int? seed;

  /// At most [ParamLimits.stopMaxCount] words.
  final List<String> stop;
  final double? presencePenalty;
  final double? frequencyPenalty;

  /// «Tempo massimo per risposta». Null = «Nessuno».
  final Duration? timeLimit;

  /// «Fermati se si ripete».
  final bool stopOnRepetition;

  /// Chat only: messages the model rereads on every reply.
  final int? historyMessages;

  /// Ricerca only: the ceiling of the whole research (15 minutes today).
  final Duration? researchCeiling;

  /// Agente and Sfondo e team only.
  final AgentTools? tools;

  /// Keys of this object this build does not know.
  final Map<String, Object?> unknown;

  /// Entries of `calls` this build does not know (a newer build's uses).
  final Map<String, Object?> unknownCalls;

  static const _known = {
    'thinking',
    'effort',
    'thinkingTokens',
    'calls',
    'topP',
    'seed',
    'stop',
    'presencePenalty',
    'frequencyPenalty',
    'timeLimitSec',
    'stopOnRepetition',
    'historyMessages',
    'researchCeilingMin',
    'tools',
  };

  /// Reads the profile [id]; [fallback] (its default) answers for anything
  /// unreadable, and a field that belongs to another profile is dropped.
  factory ModelProfile.fromJson(
    Object? raw,
    ModelProfileId id,
    ModelProfile fallback,
  ) {
    final m = _asMap(raw);
    if (m == null) return fallback;
    final callsJson = _asMap(m['calls']);
    final allUses = {for (final use in ModelUse.values) use.name};
    final rawTimeLimit = _wholeNumber(m['timeLimitSec']);
    final timeLimit = m['timeLimitSec'] == kNoneMarker
        ? null
        : rawTimeLimit != null &&
              rawTimeLimit >= ParamLimits.timeLimitMin.inSeconds &&
              rawTimeLimit <= ParamLimits.timeLimitMax.inSeconds
        ? Duration(seconds: rawTimeLimit)
        : fallback.timeLimit;
    final stop = _stopWords(m['stop']) ?? fallback.stop;
    return ModelProfile(
      thinking:
          _enumByName(ThinkingMode.values, m['thinking']) ?? fallback.thinking,
      effort: m['effort'] == kServerMarker
          ? null
          : _enumByName(ReasoningEffort.values, m['effort']) ?? fallback.effort,
      thinkingTokens: TokenLimit.parse(
        m['thinkingTokens'],
        fallback: fallback.thinkingTokens,
        min: ParamLimits.thinkingTokensMin,
        max: ParamLimits.tokensMax,
      ),
      calls: {
        for (final use in ModelUse.values)
          if (use.profile == id)
            use: CallSettings.fromJson(
              callsJson?[use.name],
              fallback.calls[use]!,
            ),
      },
      topP: _samplingDouble(
        m['topP'],
        fallback: fallback.topP,
        range: ParamLimits.topP,
      ),
      seed: _samplingInt(
        m['seed'],
        fallback: fallback.seed,
        range: ParamLimits.seed,
      ),
      stop: stop,
      presencePenalty: _samplingDouble(
        m['presencePenalty'],
        fallback: fallback.presencePenalty,
        range: ParamLimits.penalty,
      ),
      frequencyPenalty: _samplingDouble(
        m['frequencyPenalty'],
        fallback: fallback.frequencyPenalty,
        range: ParamLimits.penalty,
      ),
      timeLimit: timeLimit,
      stopOnRepetition: _bool(m['stopOnRepetition'], fallback.stopOnRepetition),
      historyMessages: id == ModelProfileId.chat
          ? _boundedInt(
              m['historyMessages'],
              fallback: fallback.historyMessages ?? 10,
              range: ParamLimits.historyMessages,
            )
          : null,
      researchCeiling: id == ModelProfileId.research
          ? _researchCeiling(
              m['researchCeilingMin'],
              fallback.researchCeiling ?? const Duration(minutes: 15),
            )
          : null,
      tools: _hasTools(id)
          ? AgentTools.fromJson(
              m['tools'],
              fallback.tools ?? const AgentTools(),
            )
          : null,
      unknown: _unknownKeys(m, _known),
      unknownCalls: callsJson == null
          ? const {}
          : {
              for (final e in callsJson.entries)
                // A use of another profile is dropped; a name this build
                // never heard of belongs to a newer one and is kept.
                if (!allUses.contains(e.key)) e.key: e.value,
            },
    );
  }

  static bool _hasTools(ModelProfileId id) =>
      id == ModelProfileId.agent || id == ModelProfileId.background;

  static List<String>? _stopWords(Object? raw) {
    if (raw is! List || raw.length > ParamLimits.stopMaxCount) return null;
    final out = <String>[];
    for (final w in raw) {
      if (w is! String || w.isEmpty || w.length > ParamLimits.stopMaxChars) {
        return null;
      }
      out.add(w);
    }
    return out;
  }

  static Duration _researchCeiling(Object? raw, Duration fallback) {
    final minutes = _wholeNumber(raw);
    if (minutes == null ||
        minutes < ParamLimits.researchCeilingMin.inMinutes ||
        minutes > ParamLimits.researchCeilingMax.inMinutes) {
      return fallback;
    }
    return Duration(minutes: minutes);
  }

  /// The same profile with what is given changed; every other field, the
  /// keys this build does not know included, goes through untouched.
  ///
  /// [effort], [topP], [seed], [presencePenalty], [frequencyPenalty] and
  /// [timeLimit] can be cleared — a null is «Predefinita», «Predefinito del
  /// server», «Casuale» or «Nessuno» — so leaving one out keeps it, and only
  /// an explicit null clears it.
  ModelProfile copyWith({
    ThinkingMode? thinking,
    Object? effort = _keep,
    TokenLimit? thinkingTokens,
    Map<ModelUse, CallSettings>? calls,
    Object? topP = _keep,
    Object? seed = _keep,
    List<String>? stop,
    Object? presencePenalty = _keep,
    Object? frequencyPenalty = _keep,
    Object? timeLimit = _keep,
    bool? stopOnRepetition,
    int? historyMessages,
    Duration? researchCeiling,
    AgentTools? tools,
    Map<String, Object?>? unknown,
    Map<String, Object?>? unknownCalls,
  }) => ModelProfile(
    calls: calls ?? this.calls,
    thinking: thinking ?? this.thinking,
    effort: identical(effort, _keep) ? this.effort : effort as ReasoningEffort?,
    thinkingTokens: thinkingTokens ?? this.thinkingTokens,
    topP: identical(topP, _keep) ? this.topP : _asDouble(topP),
    seed: identical(seed, _keep) ? this.seed : seed as int?,
    stop: stop ?? this.stop,
    presencePenalty: identical(presencePenalty, _keep)
        ? this.presencePenalty
        : _asDouble(presencePenalty),
    frequencyPenalty: identical(frequencyPenalty, _keep)
        ? this.frequencyPenalty
        : _asDouble(frequencyPenalty),
    timeLimit: identical(timeLimit, _keep)
        ? this.timeLimit
        : timeLimit as Duration?,
    stopOnRepetition: stopOnRepetition ?? this.stopOnRepetition,
    historyMessages: historyMessages ?? this.historyMessages,
    researchCeiling: researchCeiling ?? this.researchCeiling,
    tools: tools ?? this.tools,
    unknown: unknown ?? this.unknown,
    unknownCalls: unknownCalls ?? this.unknownCalls,
  );

  /// The same profile with the row of [use] replaced.
  ModelProfile withCall(ModelUse use, CallSettings call) =>
      copyWith(calls: {...calls, use: call});

  /// «Preciso» or «Creativo» (D14): fills the sampling of this profile once.
  /// Preciso writes temperature 0,2 on every row, top-p 0,9 and no penalty;
  /// Creativo temperature 0,9, top-p 0,95 and a presence of 0,3, and says
  /// nothing of the frequency. Reasoning, lengths, times and everything else
  /// are not touched.
  ModelProfile withPreset(SamplingPreset preset) {
    final (temperature, topP, presence, frequency) = switch (preset) {
      SamplingPreset.precise => (0.2, 0.9, 0.0, 0.0),
      SamplingPreset.creative => (0.9, 0.95, 0.3, frequencyPenalty),
    };
    return copyWith(
      calls: {
        for (final e in calls.entries)
          e.key: e.value.copyWith(temperature: temperature),
      },
      topP: topP,
      presencePenalty: presence,
      frequencyPenalty: frequency,
    );
  }

  /// «Senza limiti» (spec, «Il profilo: l'editor»): every answer and the
  /// space to reason are «Nessun limite». The reply time limit is not chosen
  /// here — the screen asks the person (`ModelProfiles.suggestedTimeLimit`).
  ModelProfile withoutLimits() => copyWith(
    calls: {
      for (final e in calls.entries)
        e.key: e.value.copyWith(answerTokens: TokenLimit.unlimited),
    },
    thinkingTokens: TokenLimit.unlimited,
  );

  /// «Ripristina»: the defaults of the profile [id] back, with every key a
  /// newer build wrote — in the profile, in its rows and in its tools —
  /// still there (D15).
  ModelProfile restoredToDefault(ModelProfileId id) {
    final base = ModelProfiles.defaults.profileFor(id);
    return base.copyWith(
      calls: {
        for (final e in base.calls.entries)
          e.key: e.value.copyWith(unknown: calls[e.key]?.unknown),
      },
      tools: base.tools?.copyWith(unknown: tools?.unknown),
      unknown: unknown,
      unknownCalls: unknownCalls,
    );
  }

  Map<String, Object?> toJson() => {
    ...unknown,
    'thinking': thinking.name,
    'effort': effort?.name ?? kServerMarker,
    'thinkingTokens': thinkingTokens.toJson(),
    'timeLimitSec': timeLimit?.inSeconds ?? kNoneMarker,
    'stopOnRepetition': stopOnRepetition,
    'topP': topP ?? kServerMarker,
    'seed': seed ?? kServerMarker,
    'stop': stop,
    'presencePenalty': presencePenalty ?? kServerMarker,
    'frequencyPenalty': frequencyPenalty ?? kServerMarker,
    if (historyMessages != null) 'historyMessages': historyMessages,
    if (researchCeiling != null)
      'researchCeilingMin': researchCeiling!.inMinutes,
    if (tools != null) 'tools': tools!.toJson(),
    'calls': {
      ...unknownCalls,
      for (final e in calls.entries) e.key.name: e.value.toJson(),
    },
  };
}

// ---------------------------------------------------------------------------
// An engine's own tuning.
// ---------------------------------------------------------------------------

/// «Avanzato» for one engine (D3): samplers and options only that engine
/// understands, and what belongs to the server rather than to a use. Every
/// null is «Predefinito del server».
class EngineTuning {
  const EngineTuning({
    this.topK,
    this.minP,
    this.typicalP,
    this.repeatPenalty,
    this.repeatLastN,
    this.dryMultiplier,
    this.dryBase,
    this.dryAllowedLength,
    this.dryPenaltyLastN,
    this.xtcProbability,
    this.xtcThreshold,
    this.topNSigma,
    this.dynatempRange,
    this.dynatempExponent,
    this.mirostat,
    this.mirostatTau,
    this.mirostatEta,
    this.samplers,
    this.reasoningBudgetMessage,
    this.keepAlive,
    this.contextChars = kDefaultContextChars,
    this.extraJson = const {},
    this.unknown = const {},
  });

  /// What an agent run may send per call on an engine whose prefill is slow:
  /// 24K characters (about 6K tokens), tuned for DS4 (`d77af979`).
  static const int kDefaultContextChars = 24000;

  /// Qwen on llama.cpp reads ~1,100 tokens/s with a 64K context, so it gets
  /// 120K characters (`d77af979`).
  static const int kQwenContextChars = 120000;

  final int? topK;
  final double? minP;
  final double? typicalP;
  final double? repeatPenalty;
  final int? repeatLastN;
  final double? dryMultiplier;
  final double? dryBase;
  final int? dryAllowedLength;
  final int? dryPenaltyLastN;
  final double? xtcProbability;
  final double? xtcThreshold;
  final double? topNSigma;
  final double? dynatempRange;
  final double? dynatempExponent;
  final int? mirostat;
  final double? mirostatTau;
  final double? mirostatEta;

  /// llama.cpp: the order of the samplers, `penalties;dry;top_k;…`.
  final String? samplers;

  /// llama.cpp: the text put before the reasoning is closed at its budget.
  final String? reasoningBudgetMessage;

  /// Ollama: `0`, `5m`, `30m`, `1h` or `-1`.
  final String? keepAlive;

  /// The agent's input per call, in characters: per engine, where it was a
  /// rule on the URL (120 000 for Qwen's, 24 000 for every other).
  final int contextChars;

  /// «JSON extra», merged into the request last.
  final Map<String, Object?> extraJson;

  final Map<String, Object?> unknown;

  /// The tuning an engine has until someone changes it.
  static EngineTuning defaultFor(LocalAiBackend engine) =>
      engine == LocalAiBackend.llamacpp
      ? const EngineTuning(contextChars: kQwenContextChars)
      : const EngineTuning();

  /// The same tuning with what is given changed; every other field, the keys
  /// this build does not know included, goes through untouched.
  ///
  /// Every field that is «Predefinito del server» when it is null can be
  /// cleared — leave it out to keep it, pass an explicit null to clear it.
  /// [contextChars] is a number the agent always has, and [extraJson] an
  /// object (empty says nothing): neither can be null.
  EngineTuning copyWith({
    Object? topK = _keep,
    Object? minP = _keep,
    Object? typicalP = _keep,
    Object? repeatPenalty = _keep,
    Object? repeatLastN = _keep,
    Object? dryMultiplier = _keep,
    Object? dryBase = _keep,
    Object? dryAllowedLength = _keep,
    Object? dryPenaltyLastN = _keep,
    Object? xtcProbability = _keep,
    Object? xtcThreshold = _keep,
    Object? topNSigma = _keep,
    Object? dynatempRange = _keep,
    Object? dynatempExponent = _keep,
    Object? mirostat = _keep,
    Object? mirostatTau = _keep,
    Object? mirostatEta = _keep,
    Object? samplers = _keep,
    Object? reasoningBudgetMessage = _keep,
    Object? keepAlive = _keep,
    int? contextChars,
    Map<String, Object?>? extraJson,
    Map<String, Object?>? unknown,
  }) => EngineTuning(
    topK: identical(topK, _keep) ? this.topK : topK as int?,
    minP: identical(minP, _keep) ? this.minP : _asDouble(minP),
    typicalP: identical(typicalP, _keep) ? this.typicalP : _asDouble(typicalP),
    repeatPenalty: identical(repeatPenalty, _keep)
        ? this.repeatPenalty
        : _asDouble(repeatPenalty),
    repeatLastN: identical(repeatLastN, _keep)
        ? this.repeatLastN
        : repeatLastN as int?,
    dryMultiplier: identical(dryMultiplier, _keep)
        ? this.dryMultiplier
        : _asDouble(dryMultiplier),
    dryBase: identical(dryBase, _keep) ? this.dryBase : _asDouble(dryBase),
    dryAllowedLength: identical(dryAllowedLength, _keep)
        ? this.dryAllowedLength
        : dryAllowedLength as int?,
    dryPenaltyLastN: identical(dryPenaltyLastN, _keep)
        ? this.dryPenaltyLastN
        : dryPenaltyLastN as int?,
    xtcProbability: identical(xtcProbability, _keep)
        ? this.xtcProbability
        : _asDouble(xtcProbability),
    xtcThreshold: identical(xtcThreshold, _keep)
        ? this.xtcThreshold
        : _asDouble(xtcThreshold),
    topNSigma: identical(topNSigma, _keep)
        ? this.topNSigma
        : _asDouble(topNSigma),
    dynatempRange: identical(dynatempRange, _keep)
        ? this.dynatempRange
        : _asDouble(dynatempRange),
    dynatempExponent: identical(dynatempExponent, _keep)
        ? this.dynatempExponent
        : _asDouble(dynatempExponent),
    mirostat: identical(mirostat, _keep) ? this.mirostat : mirostat as int?,
    mirostatTau: identical(mirostatTau, _keep)
        ? this.mirostatTau
        : _asDouble(mirostatTau),
    mirostatEta: identical(mirostatEta, _keep)
        ? this.mirostatEta
        : _asDouble(mirostatEta),
    samplers: identical(samplers, _keep) ? this.samplers : samplers as String?,
    reasoningBudgetMessage: identical(reasoningBudgetMessage, _keep)
        ? this.reasoningBudgetMessage
        : reasoningBudgetMessage as String?,
    keepAlive: identical(keepAlive, _keep)
        ? this.keepAlive
        : keepAlive as String?,
    contextChars: contextChars ?? this.contextChars,
    extraJson: extraJson ?? this.extraJson,
    unknown: unknown ?? this.unknown,
  );

  static const _known = {
    'topK',
    'minP',
    'typicalP',
    'repeatPenalty',
    'repeatLastN',
    'dryMultiplier',
    'dryBase',
    'dryAllowedLength',
    'dryPenaltyLastN',
    'xtcProbability',
    'xtcThreshold',
    'topNSigma',
    'dynatempRange',
    'dynatempExponent',
    'mirostat',
    'mirostatTau',
    'mirostatEta',
    'samplers',
    'reasoningBudgetMessage',
    'keepAlive',
    'contextChars',
    'extraJson',
  };

  factory EngineTuning.fromJson(Object? raw, EngineTuning fallback) {
    final m = _asMap(raw);
    if (m == null) return fallback;
    double? d(String key, double? fb, NumRange r) =>
        _samplingDouble(m[key], fallback: fb, range: r);
    int? i(String key, int? fb, NumRange r) =>
        _samplingInt(m[key], fallback: fb, range: r);
    final samplers = m['samplers'];
    final message = m['reasoningBudgetMessage'];
    final keepAlive = m['keepAlive'];
    final extra = _asMap(m['extraJson']);
    return EngineTuning(
      topK: i('topK', fallback.topK, ParamLimits.topK),
      minP: d('minP', fallback.minP, ParamLimits.minP),
      typicalP: d('typicalP', fallback.typicalP, ParamLimits.typicalP),
      repeatPenalty: d(
        'repeatPenalty',
        fallback.repeatPenalty,
        ParamLimits.repeatPenalty,
      ),
      repeatLastN: i(
        'repeatLastN',
        fallback.repeatLastN,
        ParamLimits.repeatLastN,
      ),
      dryMultiplier: d(
        'dryMultiplier',
        fallback.dryMultiplier,
        ParamLimits.dryMultiplier,
      ),
      dryBase: d('dryBase', fallback.dryBase, ParamLimits.dryBase),
      dryAllowedLength: i(
        'dryAllowedLength',
        fallback.dryAllowedLength,
        ParamLimits.dryAllowedLength,
      ),
      dryPenaltyLastN: i(
        'dryPenaltyLastN',
        fallback.dryPenaltyLastN,
        ParamLimits.dryPenaltyLastN,
      ),
      xtcProbability: d(
        'xtcProbability',
        fallback.xtcProbability,
        ParamLimits.xtcProbability,
      ),
      xtcThreshold: d(
        'xtcThreshold',
        fallback.xtcThreshold,
        ParamLimits.xtcThreshold,
      ),
      topNSigma: d('topNSigma', fallback.topNSigma, ParamLimits.topNSigma),
      dynatempRange: d(
        'dynatempRange',
        fallback.dynatempRange,
        ParamLimits.dynatempRange,
      ),
      dynatempExponent: d(
        'dynatempExponent',
        fallback.dynatempExponent,
        ParamLimits.dynatempExponent,
      ),
      mirostat: i('mirostat', fallback.mirostat, ParamLimits.mirostat),
      mirostatTau: d(
        'mirostatTau',
        fallback.mirostatTau,
        ParamLimits.mirostatTau,
      ),
      mirostatEta: d(
        'mirostatEta',
        fallback.mirostatEta,
        ParamLimits.mirostatEta,
      ),
      samplers: samplers == kServerMarker
          ? null
          : samplers is String &&
                samplers.trim().isNotEmpty &&
                samplers.split(';').length <= ParamLimits.samplersMaxEntries
          ? samplers
          : fallback.samplers,
      reasoningBudgetMessage: message == kServerMarker
          ? null
          : message is String && message.isNotEmpty
          ? message
          : fallback.reasoningBudgetMessage,
      keepAlive: keepAlive == kServerMarker
          ? null
          : keepAlive is String &&
                ParamLimits.keepAliveChoices.contains(keepAlive)
          ? keepAlive
          : fallback.keepAlive,
      contextChars: _boundedInt(
        m['contextChars'],
        fallback: fallback.contextChars,
        range: ParamLimits.contextChars,
      ),
      extraJson:
          extra != null &&
              utf8.encode(jsonEncode(extra)).length <=
                  ParamLimits.extraJsonMaxBytes
          ? extra
          : fallback.extraJson,
      unknown: _unknownKeys(m, _known),
    );
  }

  /// Only what was set: every default here is null, so an absent key reads
  /// back as the same thing.
  Map<String, Object?> toJson() => {
    ...unknown,
    if (topK != null) 'topK': topK,
    if (minP != null) 'minP': minP,
    if (typicalP != null) 'typicalP': typicalP,
    if (repeatPenalty != null) 'repeatPenalty': repeatPenalty,
    if (repeatLastN != null) 'repeatLastN': repeatLastN,
    if (dryMultiplier != null) 'dryMultiplier': dryMultiplier,
    if (dryBase != null) 'dryBase': dryBase,
    if (dryAllowedLength != null) 'dryAllowedLength': dryAllowedLength,
    if (dryPenaltyLastN != null) 'dryPenaltyLastN': dryPenaltyLastN,
    if (xtcProbability != null) 'xtcProbability': xtcProbability,
    if (xtcThreshold != null) 'xtcThreshold': xtcThreshold,
    if (topNSigma != null) 'topNSigma': topNSigma,
    if (dynatempRange != null) 'dynatempRange': dynatempRange,
    if (dynatempExponent != null) 'dynatempExponent': dynatempExponent,
    if (mirostat != null) 'mirostat': mirostat,
    if (mirostatTau != null) 'mirostatTau': mirostatTau,
    if (mirostatEta != null) 'mirostatEta': mirostatEta,
    if (samplers != null) 'samplers': samplers,
    if (reasoningBudgetMessage != null)
      'reasoningBudgetMessage': reasoningBudgetMessage,
    if (keepAlive != null) 'keepAlive': keepAlive,
    'contextChars': contextChars,
    'extraJson': extraJson,
  };
}

// ---------------------------------------------------------------------------
// Everything, and the defaults.
// ---------------------------------------------------------------------------

/// The five profiles, the four engines' tuning and the dialect of
/// «Personalizzato».
class ModelProfiles {
  const ModelProfiles({
    required this.profiles,
    required this.engines,
    this.customDialect = CustomDialect.openai,
    this.unknown = const {},
    this.unknownProfiles = const {},
    this.unknownEngines = const {},
  });

  final Map<ModelProfileId, ModelProfile> profiles;
  final Map<LocalAiBackend, EngineTuning> engines;
  final CustomDialect customDialect;

  /// Keys of the top object this build does not know.
  final Map<String, Object?> unknown;

  /// Profile ids this build does not know (a newer build's).
  final Map<String, Object?> unknownProfiles;

  /// Engine ids this build does not know.
  final Map<String, Object?> unknownEngines;

  /// The profile [id]: the user's, or its default when absent.
  ModelProfile profileFor(ModelProfileId id) =>
      profiles[id] ?? defaults.profiles[id]!;

  /// The tuning of [engine]: the user's, or its default when absent.
  EngineTuning engineFor(LocalAiBackend engine) =>
      engines[engine] ?? EngineTuning.defaultFor(engine);

  /// The same profiles with [profile] in place of the one of [id]. The other
  /// profiles, the engines and every key this build does not know are the
  /// same.
  ModelProfiles withProfile(ModelProfileId id, ModelProfile profile) =>
      ModelProfiles(
        profiles: {...profiles, id: profile},
        engines: engines,
        customDialect: customDialect,
        unknown: unknown,
        unknownProfiles: unknownProfiles,
        unknownEngines: unknownEngines,
      );

  /// The same profiles with [tuning] in place of the one of [engine]. The
  /// profiles, the other engines, the dialect and every key this build does
  /// not know are the same.
  ModelProfiles withEngine(LocalAiBackend engine, EngineTuning tuning) =>
      ModelProfiles(
        profiles: profiles,
        engines: {...engines, engine: tuning},
        customDialect: customDialect,
        unknown: unknown,
        unknownProfiles: unknownProfiles,
        unknownEngines: unknownEngines,
      );

  /// The same profiles with what «Personalizzato» speaks changed to
  /// [dialect] (D13).
  ModelProfiles withCustomDialect(CustomDialect dialect) => ModelProfiles(
    profiles: profiles,
    engines: engines,
    customDialect: dialect,
    unknown: unknown,
    unknownProfiles: unknownProfiles,
    unknownEngines: unknownEngines,
  );

  /// The time «Senza limiti» proposes for [id] when the reply time limit is
  /// «Nessuno»: the longest a person would wait there. Per call for the
  /// research, whose whole is bounded by its own ceiling.
  static Duration suggestedTimeLimit(ModelProfileId id) => switch (id) {
    ModelProfileId.chat => const Duration(minutes: 30),
    ModelProfileId.agent => const Duration(minutes: 30),
    ModelProfileId.background => const Duration(minutes: 60),
    ModelProfileId.research => const Duration(minutes: 10),
    ModelProfileId.quick => const Duration(minutes: 2),
  };

  /// The one place the numbers live. Each is what the code held before this
  /// existed, with the commit it came from, except the deliberate changes
  /// C1–C4 and C6 of the spec (C6: the code map's brief and tool on).
  static const ModelProfiles defaults = ModelProfiles(
    profiles: {
      // 16 384 total = 8 192 to reason + 8 192 to answer (C2: before, a
      // reasoning loop could eat all 16 384 and leave the answer empty). The
      // 16 384 cap itself: `808783ed` (chat), 0.7 and history of 10: `686e41a7`.
      ModelProfileId.chat: ModelProfile(
        historyMessages: 10,
        calls: {
          ModelUse.chatReply: CallSettings(
            answerTokens: TokenLimit.limited(8192),
            temperature: 0.7,
          ),
        },
      ),
      // The agent's cap: `f82363df`. Native tool calls: `4362b3d1`. The
      // planner map is on since `843da117`. The code map's brief and the
      // `code_map` tool are on since C6: the user asked for the advanced
      // tools on (2026-10-20), against the measure of F7 §15.9 (n=5), which
      // the «Strumenti» block quotes in full: the tool raises the T2
      // checklist 1.0 vs 0.6 at 156 s vs 118 s; the map alone takes T2 from
      // 8 turns to 6 but T3 from 5 to 8, and T1 with both runs 57 s vs 40 s.
      // The API notes stay off (T1 187 s vs 57 s). The MCP script stays off
      // in both profiles until it is measured (spec 2026-11-03, «Misura»).
      ModelProfileId.agent: ModelProfile(
        tools: AgentTools(
          codeMapBrief: true,
          codeMapTool: true,
          plannerMap: true,
        ),
        calls: {
          ModelUse.agentStep: CallSettings(
            answerTokens: TokenLimit.limited(8192),
            temperature: 0.7,
          ),
        },
      ),
      // Background runs and the team's planner and synthesis shared the
      // agent's 16 384 and the default 0.7 (`f82363df`). The same tools as
      // the agent, for the same reason (C6).
      ModelProfileId.background: ModelProfile(
        tools: AgentTools(
          codeMapBrief: true,
          codeMapTool: true,
          plannerMap: true,
        ),
        calls: {
          ModelUse.backgroundStep: CallSettings(
            answerTokens: TokenLimit.limited(8192),
            temperature: 0.7,
          ),
          ModelUse.teamPlanner: CallSettings(
            answerTokens: TokenLimit.limited(8192),
            temperature: 0.7,
          ),
          ModelUse.teamSynthesis: CallSettings(
            answerTokens: TokenLimit.limited(8192),
            temperature: 0.7,
          ),
        },
      ),
      // Thinking off with 600 / 400 / 3 000 tokens and 0.2 / 0.1 / 0.3:
      // `c6f27094`; the switch off since the 2026-10-20 measure (Qwen's
      // reasoning ate all 600 tokens of the questions and every note).
      // The 15-minute ceiling of the whole research: `c6f27094`.
      ModelProfileId.research: ModelProfile(
        thinking: ThinkingMode.off,
        thinkingTokens: TokenLimit.limited(4096),
        researchCeiling: Duration(minutes: 15),
        calls: {
          ModelUse.researchQuestions: CallSettings(
            answerTokens: TokenLimit.limited(600),
            temperature: 0.2,
          ),
          ModelUse.researchNote: CallSettings(
            answerTokens: TokenLimit.limited(400),
            temperature: 0.1,
          ),
          ModelUse.researchCompose: CallSettings(
            answerTokens: TokenLimit.limited(3000),
            temperature: 0.3,
          ),
          // The audit (`c6b48826`) and the sources' context (`5ecda431`)
          // arrived after the spec, with their own 0.1 and 3 000 / 600
          // tokens: rows of their own so that no number stays in the
          // pipeline, and the audit keeps its strict temperature.
          ModelUse.researchAudit: CallSettings(
            answerTokens: TokenLimit.limited(3000),
            temperature: 0.1,
          ),
          ModelUse.researchContext: CallSettings(
            answerTokens: TokenLimit.limited(600),
            temperature: 0.1,
          ),
        },
      ),
      // The architect's 0.2, 4 096 tokens (2 048 + 2 048 to reason) and 90 s
      // timer: `7fd68513`. The automations' 0.3 and 2 000 tokens: `fb3a0294`
      // and `686e41a7`, now 1 024 + 2 048 to reason and the 90 s too (C3).
      ModelProfileId.quick: ModelProfile(
        thinkingTokens: TokenLimit.limited(2048),
        timeLimit: Duration(seconds: 90),
        calls: {
          ModelUse.architect: CallSettings(
            answerTokens: TokenLimit.limited(2048),
            temperature: 0.2,
          ),
          ModelUse.automationAssistant: CallSettings(
            answerTokens: TokenLimit.limited(1024),
            temperature: 0.3,
          ),
          // A report of four short sections: 2 048 tokens, and the
          // architect's 0,2 — a reading of facts, not a creative task.
          ModelUse.machineExpert: CallSettings(
            answerTokens: TokenLimit.limited(2048),
            temperature: 0.2,
          ),
          // Three lines and a few rewritten titles need no reasoning, so the
          // row turns it off and the 1 024 are the answer alone. Born with
          // these numbers on 2026-10-27.
          ModelUse.newsDigest: CallSettings(
            answerTokens: TokenLimit.limited(1024),
            temperature: 0.3,
            thinking: ThinkingMode.off,
          ),
          // Two lines and a risk, or a commit message, while the person
          // waits: reasoning off, the 1 024 are the answer. Born 2026-11-11.
          ModelUse.historyExplainer: CallSettings(
            answerTokens: TokenLimit.limited(1024),
            temperature: 0.2,
            thinking: ThinkingMode.off,
          ),
        },
      ),
    },
    engines: {
      LocalAiBackend.llamacpp: EngineTuning(
        contextChars: EngineTuning.kQwenContextChars,
      ),
      LocalAiBackend.ollama: EngineTuning(),
      LocalAiBackend.ds4: EngineTuning(),
      LocalAiBackend.custom: EngineTuning(),
    },
  );

  static const _known = {'v', 'profiles', 'engines', 'customDialect'};

  /// Reads the saved profiles. Never throws: absent, not an object, or
  /// corrupt in any part gives the defaults for that part and no more — one
  /// bad profile does not cost the others.
  factory ModelProfiles.fromJson(Object? raw) {
    final m = _asMap(raw);
    if (m == null) return defaults;
    final profilesJson = _asMap(m['profiles']);
    final enginesJson = _asMap(m['engines']);
    final profileIds = {for (final id in ModelProfileId.values) id.name};
    final engineIds = {for (final e in LocalAiBackend.values) e.name};
    return ModelProfiles(
      profiles: {
        for (final id in ModelProfileId.values)
          id: ModelProfile.fromJson(
            profilesJson?[id.name],
            id,
            defaults.profiles[id]!,
          ),
      },
      engines: {
        for (final e in LocalAiBackend.values)
          e: EngineTuning.fromJson(
            enginesJson?[e.name],
            EngineTuning.defaultFor(e),
          ),
      },
      customDialect:
          _enumByName(CustomDialect.values, m['customDialect']) ??
          defaults.customDialect,
      unknown: _unknownKeys(m, _known),
      unknownProfiles: profilesJson == null
          ? const {}
          : {
              for (final e in profilesJson.entries)
                if (!profileIds.contains(e.key)) e.key: e.value,
            },
      unknownEngines: enginesJson == null
          ? const {}
          : {
              for (final e in enginesJson.entries)
                if (!engineIds.contains(e.key)) e.key: e.value,
            },
    );
  }

  Map<String, Object?> toJson() => {
    ...unknown,
    'v': 1,
    'profiles': {
      ...unknownProfiles,
      for (final id in ModelProfileId.values) id.name: profileFor(id).toJson(),
    },
    'engines': {
      ...unknownEngines,
      for (final e in LocalAiBackend.values) e.name: engineFor(e).toJson(),
    },
    'customDialect': customDialect.name,
  };
}
