/// The words and the figures of «Parametri del modello» (spec 2026-10-20-
/// model-params, its «UI» section): how a number, a length of time and
/// a profile are said on the screen, in one place, so the summary, the
/// editor and the warnings never say the same thing two ways.
///
/// Pure Dart: nothing here knows a widget, so every rule is tested without
/// one.
library;

import 'dart:convert';

import '../../../../../core/model_params/backend_caps.dart'
    show kReservedExtraKeys;
import '../../../../../core/model_params/model_profile.dart';
import '../../../../../core/services/engine_live.dart' show QwenProps;
import '../../../../../core/services/local_ai_presets.dart';
import '../../../settings_paths.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The space that does not break a line: «16 384» must stay in one piece,
/// and so must «90 s», «1 h 30 min» and «≈ 5 min».
const String _nbsp = '\u00A0';

// ---------------------------------------------------------------------------
// Numbers.
// ---------------------------------------------------------------------------

/// A length in tokens, with a space between thousands: `16 384`.
String formatTokens(int n) {
  final digits = n.abs().toString();
  final out = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(_nbsp);
    out.write(digits[i]);
  }
  return out.toString();
}

/// A decimal with the comma and no useless zero: `0,7`, `0,05`, `1`.
String formatDecimal(num v, {int maxDecimals = 2}) {
  var s = v.toStringAsFixed(maxDecimals);
  if (s.contains('.')) {
    s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }
  if (s == '-0') s = '0';
  return s.replaceAll('.', ',');
}

final RegExp _decimal = RegExp(r'^-?\d+(?:[.,]\d+)?$');

/// What was typed, as a number: a comma or a dot, nothing else. Null when it
/// is not one.
double? parseDecimal(String text) {
  final t = text.trim();
  if (!_decimal.hasMatch(t)) return null;
  return double.tryParse(t.replaceAll(',', '.'));
}

// ---------------------------------------------------------------------------
// Time.
// ---------------------------------------------------------------------------

/// What an estimate says, rounded to the minute: `12 s`, `5 min`,
/// `1 h 54 min`. The caller puts «≈» in front ([formatApprox]).
///
/// [cap] is the time limit that bounded the estimate, when there is one: the
/// rounding never carries the figure past it, so a call stopped at 90 s says
/// `90 s` and not «≈ 2 min» next to «tempo massimo 90 s». It says the limit
/// in the words the limit is said with ([formatLimit]).
///
/// Number and unit are joined by the space that does not break: the summary
/// of «Strumenti rapidi» went to a new line between «≈ 90» and «s».
String formatEstimate(Duration d, {Duration? cap}) {
  if (d.inSeconds < 60) return '${d.inSeconds}${_nbsp}s';
  final minutes = (d.inSeconds / 60).round();
  if (cap != null && Duration(minutes: minutes) > cap) return formatLimit(cap);
  if (minutes < 60) return '$minutes${_nbsp}min';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  return m == 0 ? '$h${_nbsp}h' : '$h${_nbsp}h$_nbsp$m${_nbsp}min';
}

/// «≈ 5 min»: an estimate as the screen says it, the sign tied to the figure
/// so that a line never ends on «≈» alone.
String formatApprox(Duration d, {Duration? cap}) =>
    '≈$_nbsp${formatEstimate(d, cap: cap)}';

/// A time limit as it was set: `90 s`, `5 min`, `1 h 30 min`, in one piece
/// like [formatEstimate].
String formatLimit(Duration d) {
  final total = d.inSeconds;
  if (total < 120 && total % 60 != 0) return '$total${_nbsp}s';
  final h = total ~/ 3600;
  final m = total % 3600 ~/ 60;
  final s = total % 60;
  return [
    if (h > 0) '$h${_nbsp}h',
    if (m > 0) '$m${_nbsp}min',
    if (s > 0) '$s${_nbsp}s',
  ].join(_nbsp);
}

final RegExp _durationInput = RegExp(
  r'^(\d+(?:[.,]\d+)?)\s*(s|sec|m|min|h|ora|ore)?$',
  caseSensitive: false,
);

/// A time typed in «Altro…»: `45`, `45 min`, `90 s`, `1,5 h`. A bare number
/// is minutes. Null when it is not a time or is not above zero; the caller
/// checks the range of the field.
Duration? parseDurationInput(String text) {
  final m = _durationInput.firstMatch(text.trim());
  if (m == null) return null;
  final value = double.tryParse(m.group(1)!.replaceAll(',', '.'));
  if (value == null || value <= 0) return null;
  final unit = (m.group(2) ?? 'min').toLowerCase();
  final perUnit = switch (unit) {
    's' || 'sec' => Duration.millisecondsPerSecond,
    'h' || 'ora' || 'ore' => Duration.millisecondsPerHour,
    _ => Duration.millisecondsPerMinute,
  };
  return Duration(milliseconds: (value * perUnit).round());
}

// ---------------------------------------------------------------------------
// Engines.
// ---------------------------------------------------------------------------

/// «Qwen», «DS4», «Ollama», «Personalizzato»: the short name the lists use.
String engineShortName(LocalAiBackend engine, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  return switch (engine) {
    LocalAiBackend.llamacpp => 'Qwen',
    LocalAiBackend.ds4 => 'DS4',
    LocalAiBackend.ollama => 'Ollama',
    LocalAiBackend.custom => t.mpCustom,
  };
}

// ---------------------------------------------------------------------------
// Profiles and uses (D1).
// ---------------------------------------------------------------------------

/// The name of a profile on the screen.
String profileLabel(ModelProfileId id, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  return switch (id) {
    ModelProfileId.chat => t.mpProfileChat,
    ModelProfileId.agent => t.mpProfileAgent,
    ModelProfileId.background => t.mpProfileBackground,
    ModelProfileId.research => t.mpProfileResearch,
    ModelProfileId.quick => t.mpProfileQuick,
  };
}

/// What a profile is for, under its name in the editor.
String profileDescription(ModelProfileId id, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  return switch (id) {
    ModelProfileId.chat => t.mpDescChat,
    ModelProfileId.agent => t.mpDescAgent,
    // «Modelli per agente» è nella scheda Agente, non qui accanto: il percorso
    // intero, non solo il nome della sezione.
    ModelProfileId.background => t.mpDescBackground(kSettingsAgentModels),
    ModelProfileId.research => t.mpDescResearch,
    ModelProfileId.quick => t.mpDescQuick,
  };
}

/// The name of one call of a profile: the row in the editor.
String useLabel(ModelUse use, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  return switch (use) {
    ModelUse.chatReply => t.mpUseReply,
    ModelUse.agentStep => t.mpUseStep,
    ModelUse.backgroundStep => t.mpUseStep,
    ModelUse.teamPlanner => t.mpUsePlanner,
    ModelUse.teamSynthesis => t.mpUseSynthesis,
    ModelUse.researchQuestions => t.mpUseQuestions,
    ModelUse.researchNote => t.mpUseNotes,
    ModelUse.researchCompose => t.mpUseCompose,
    ModelUse.researchAudit => t.mpUseAudit,
    ModelUse.researchContext => t.mpUseContext,
    ModelUse.architect => t.mpUseArchitect,
    ModelUse.automationAssistant => t.mpUseAutomations,
    ModelUse.machineExpert => t.mpUseMachine,
    ModelUse.newsDigest => t.mpUseNews,
    ModelUse.historyExplainer => t.mpUseHistory,
  };
}

/// The calls a profile's summary line speaks of: the ones of the spec's
/// table. The audit and the sources' context of the research came after it
/// and live in the editor, with the others.
List<ModelUse> summaryUses(ModelProfileId id) => switch (id) {
  ModelProfileId.research => const [
    ModelUse.researchQuestions,
    ModelUse.researchNote,
    ModelUse.researchCompose,
  ],
  _ => [
    for (final use in ModelUse.values)
      if (use.profile == id) use,
  ],
};

/// Where a reasoning that differs from the profile's is said: «nelle
/// domande», «nel testo proposto»…
String _where(ModelUse use, AppLocalizations t) => switch (use) {
  ModelUse.chatReply => t.mpWhereReply,
  ModelUse.agentStep || ModelUse.backgroundStep => t.mpWhereStep,
  ModelUse.teamPlanner => t.mpWherePlanner,
  ModelUse.teamSynthesis => t.mpWhereSynthesis,
  ModelUse.researchQuestions => t.mpWhereQuestions,
  ModelUse.researchNote => t.mpWhereNotes,
  ModelUse.researchCompose => t.mpWhereCompose,
  ModelUse.researchAudit => t.mpWhereAudit,
  ModelUse.researchContext => t.mpWhereContext,
  ModelUse.architect => t.mpWhereArchitect,
  ModelUse.automationAssistant => t.mpWhereAutomations,
  ModelUse.machineExpert => t.mpWhereMachine,
  ModelUse.newsDigest => t.mpWhereNews,
  ModelUse.historyExplainer => t.mpWhereHistory,
};

/// How the rows of [profile] that think differently from it are told:
/// «acceso nel testo proposto», or «predefinito del motore nelle domande;
/// spento nelle note e nel controllo». Null when no row differs.
String? thinkingExceptions(ModelProfile profile, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  final what = {
    ThinkingMode.on: t.mpThinkOn,
    ThinkingMode.off: t.mpThinkOff,
    ThinkingMode.engineDefault: t.mpThinkDefault,
  };
  // By what they do, in the order the first of each shows up.
  final byMode = <ThinkingMode, List<String>>{};
  for (final e in profile.calls.entries) {
    final own = e.value.thinking;
    if (own == null || own == profile.thinking) continue;
    (byMode[own] ??= []).add(_where(e.key, t));
  }
  if (byMode.isEmpty) return null;
  String join(List<String> names) => names.length == 1
      ? names.single
      : t.edAnd(names.sublist(0, names.length - 1).join(', '), names.last);
  return byMode.entries
      .map((e) => '${what[e.key]} ${join(e.value)}')
      .join('; ');
}

// ---------------------------------------------------------------------------
// «Avanzato per motore».
// ---------------------------------------------------------------------------

/// What typing into «JSON extra» came to: the object that can be written, or
/// the message to show under the field. Never both.
typedef ExtraJsonResult = ({Map<String, Object?>? value, String? error});

/// Reads the text of «JSON extra» (spec, «Avanzato per motore»): an empty
/// field is an empty object, which says nothing; anything else must be a JSON
/// object of at most 4 KB that sets none of the keys the app decides
/// ([kReservedExtraKeys]) and that JSON can write (no number past a double's
/// range). The messages are the ones the field shows.
///
/// The 4 KB are the object's, as it is saved and as `EngineTuning.fromJson`
/// reads it back: its compact encoding, not the typed text. The field shows
/// the object indented, which is longer; measuring that would refuse, on
/// blur and with no edit, an object that loads fine. The typed text is only
/// bounded, at three times the limit, so a huge paste is not parsed.
ExtraJsonResult validateExtraJson(String text, [AppLocalizations? l10n]) {
  final l = l10n ?? italianL10n;
  final t = text.trim();
  if (t.isEmpty) return (value: const <String, Object?>{}, error: null);
  if (utf8.encode(t).length > 3 * ParamLimits.extraJsonMaxBytes) {
    return (value: null, error: l.mpTooBig);
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(t);
  } on FormatException {
    return (value: null, error: l.mpNotObject('{"top_k": 40}'));
  }
  if (decoded is! Map) {
    return (value: null, error: l.mpNotObject('{"top_k": 40}'));
  }
  final map = <String, Object?>{
    for (final e in decoded.entries) e.key as String: e.value,
  };
  for (final key in map.keys) {
    if (kReservedExtraKeys.contains(key)) {
      return (value: null, error: l.mpReservedKey(key));
    }
  }
  final String compact;
  try {
    compact = jsonEncode(map);
  } on JsonUnsupportedObjectError {
    // `1e999` decodes to Infinity, which JSON cannot write back.
    return (value: null, error: l.mpNotFinite);
  }
  if (utf8.encode(compact).length > ParamLimits.extraJsonMaxBytes) {
    return (value: null, error: l.mpTooBig);
  }
  return (value: map, error: null);
}

/// «temperatura 0,6, top-k 40, top-p 0,9, min-p 0,05»: what Qwen's server
/// says it generates with, as `/props` told it. Only what it said.
String qwenDefaultsLine(QwenProps p, [AppLocalizations? l10n]) => [
  if (p.temperature != null)
    (l10n ?? italianL10n).mpTemperature(formatDecimal(p.temperature!)),
  if (p.topK != null) 'top-k ${p.topK}',
  if (p.topP != null) 'top-p ${formatDecimal(p.topP!)}',
  if (p.minP != null) 'min-p ${formatDecimal(p.minP!)}',
].join(', ');

/// The status line of «Contesto del modello» in Ollama's tab: it is read
/// here and set nowhere in the app. [tokens] is what `/api/ps` said, [loaded]
/// whether the model is in memory at all.
String ollamaContextLine({
  required int? tokens,
  required bool loaded,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final head = t.mpCtxHead;
  if (tokens != null) {
    return t.mpCtxInUse(head, formatTokens(tokens));
  }
  if (loaded) {
    return t.mpCtxUnknown(head);
  }
  return t.mpCtxNotLoaded(head);
}
