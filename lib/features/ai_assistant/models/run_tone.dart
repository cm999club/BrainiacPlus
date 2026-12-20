import '../knowledge/agent_run_info.dart';
import 'run_verdict.dart';

// Dart puro di proposito: lo leggono anche le sovrapposizioni delle
// esecuzioni sul codice (F4 spec §3.5) e `tool/`, che non hanno Flutter.

/// How a run went, in one tone (F4 spec §3.4, D13). The badge's glyph and
/// colour follow it; the word is always the verdict's.
enum RunTone {
  /// Passed: did what was asked.
  passed,

  /// Passed with conditions, or blocked: worth a look, nothing broke.
  attention,

  /// Failed, and the run itself is the reason.
  failed,

  /// Failed because something outside the run stopped it: the call to the
  /// AI engine failed (the engine went away, timed out, or spent all its
  /// tokens reasoning), or the app closed. Still «fallita» (the detail says
  /// so, and so does `verdict:fallita`); a glyph of its own and a neutral
  /// colour tell it apart, never red: the file may be half written, not
  /// broken by the code.
  external,

  /// Recorded before verdicts were kept: only its outcome is known.
  unknown,
}

/// One word for a run, the same on every surface that shows it: the
/// verdict's word with the stop code's reason beside it
/// («fallita · errore di comunicazione»).
class RunToneInfo {
  const RunToneInfo({
    required this.tone,
    required this.word,
    this.reason,
    this.hint,
  });

  final RunTone tone;

  /// `RunVerdict.label` («passata», «bloccata», «fallita», …); for a run
  /// without a verdict, its outcome's word («fermata», «completata», …).
  final String word;

  /// `StopCode.label`; null when there is none, when it is «completata»
  /// (a run that passed says nothing more) or when it would repeat [word].
  final String? reason;

  /// Only for [RunTone.external]: what it means for what the run wrote.
  final String? hint;

  /// «‹word› · ‹reason›», and «(prima dei verdetti)» after a run's word
  /// when it has no verdict: the word is then its outcome's, not a
  /// judgement.
  String get text {
    final base = reason == null ? word : '$word · $reason';
    return tone == RunTone.unknown ? '$base (prima dei verdetti)' : base;
  }

  @override
  bool operator ==(Object other) =>
      other is RunToneInfo &&
      other.tone == tone &&
      other.word == word &&
      other.reason == reason &&
      other.hint == hint;

  @override
  int get hashCode => Object.hash(tone, word, reason, hint);

  @override
  String toString() => 'RunToneInfo(${tone.name}, $text)';
}

/// The stop codes that mean «something outside the run stopped it».
const _externalStops = {
  StopCode.transportError,
  StopCode.backendUnavailable,
  StopCode.interrupted,
};

/// The tone of a run from its recorded names: [verdict] is a
/// `RunVerdict.name`, [stopCode] a `StopCode.name`, [outcome] the graph's
/// outcome (`completed`, `stopped`, …). Unknown names count as absent.
RunToneInfo runToneOf({String? verdict, String? stopCode, String? outcome}) {
  final v = RunVerdict.byName(verdict);
  final code = StopCode.byName(stopCode);
  final word = v?.label ?? _outcomeWord(outcome);
  final label = code?.label;
  final reason = code == null || code == StopCode.done || label == word
      ? null
      : label;
  if (v == null) {
    return RunToneInfo(tone: RunTone.unknown, word: word, reason: reason);
  }
  final external = v == RunVerdict.failed && _externalStops.contains(code);
  return RunToneInfo(
    tone: switch (v) {
      RunVerdict.passed => RunTone.passed,
      RunVerdict.passedWithConditions ||
      RunVerdict.blocked => RunTone.attention,
      RunVerdict.failed => external ? RunTone.external : RunTone.failed,
    },
    word: word,
    reason: reason,
    hint: external ? _externalHint(code!) : null,
  );
}

/// What an outside stop means for what the run wrote. Only
/// [StopCode.backendUnavailable] says the engine did not answer: a
/// [StopCode.transportError] is also a run whose reasoning spent all its
/// tokens (the engine answered, all reasoning) or a request the engine
/// refused, so its hint names the call, not the engine's silence.
String _externalHint(StopCode code) => switch (code) {
  StopCode.interrupted =>
    'l\'app si è chiusa durante l\'esecuzione: il file può essere a metà',
  StopCode.backendUnavailable =>
    'il motore AI non ha risposto: il file può essere a metà',
  _ =>
    'la chiamata al motore AI non è andata a buon fine: il file può '
        'essere a metà',
};

/// [runToneOf] for a run read from the memory.
RunToneInfo runToneOfInfo(AgentRunInfo run) => runToneOf(
  verdict: run.verdict?.name,
  stopCode: run.stopCode?.name,
  outcome: run.outcome,
);

String _outcomeWord(String? outcome) => switch (outcome) {
  'completed' => 'completata',
  'stopped' => 'fermata',
  'cancelled' => 'annullata',
  'failed' => 'fallita',
  'interrupted' => 'interrotta',
  _ => 'senza esito',
};
