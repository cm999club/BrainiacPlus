import '../../../core/services/inference_activity.dart' show InferenceScope;

/// Live snapshot of what the agent is doing during a run, aggregated across
/// steps so the neural dashboard can show it without re-scanning messages.
///
/// Immutable; the controller rebuilds it (via [applyStep]) as each step lands.
enum AgentPhase { thinking, writing, running, verifying, done }

class AgentActivity {
  final DateTime startedAt;

  /// Distinct project files the agent has written / read this run.
  final Set<String> filesWritten;
  final Set<String> filesRead;

  /// How many shell commands it has run, and how many steps total.
  final int commandsRun;
  final int stepCount;

  /// How many times it looked at the code map (`code_map` that answered).
  final int mapLookups;

  /// Where the agent is right now, inferred from the latest tool.
  final AgentPhase phase;

  /// A verify has been requested but not yet passed (QA gate armed).
  final bool verifyPending;

  /// The file touched most recently — the "you are here" of the run.
  final String? currentFile;

  /// The model's live chain-of-thought for the current step, if any.
  final String? reasoning;

  /// «Autopilota · segmento 2 di 8 · 12 di 90 min»: quanto margine resta
  /// al compito. Null finché l'autopilota non ha deciso niente.
  final String? autopilotLine;

  /// Quando finisce l'attesa del motore che non risponde: l'etichetta di
  /// «Ferma» conta i secondi. Null quando non sta aspettando.
  final DateTime? waitUntil;

  /// L'ambito del misuratore in cui girano le chiamate al modello di questo
  /// compito (D3): la card legge solo le chiamate di questa run, mai quelle
  /// di una ricerca, della coda o di un'altra chat. Null fuori da una run.
  final InferenceScope? inferenceScope;

  /// Quando è arrivato l'ultimo passo: la card sa da quanto il modello
  /// lavora al passo in corso. Null prima del primo.
  final DateTime? lastStepAt;

  const AgentActivity({
    required this.startedAt,
    this.filesWritten = const {},
    this.filesRead = const {},
    this.commandsRun = 0,
    this.stepCount = 0,
    this.mapLookups = 0,
    this.phase = AgentPhase.thinking,
    this.verifyPending = false,
    this.currentFile,
    this.reasoning,
    this.autopilotLine,
    this.waitUntil,
    this.inferenceScope,
    this.lastStepAt,
  });

  factory AgentActivity.start(DateTime at) => AgentActivity(startedAt: at);

  Duration elapsed(DateTime now) => now.difference(startedAt);

  // The card's label («valuta», «ha scritto», …) lives in
  // widgets/chat/run_card_text.dart: it also reads the run's live call.

  AgentActivity copyWith({
    Set<String>? filesWritten,
    Set<String>? filesRead,
    int? commandsRun,
    int? stepCount,
    int? mapLookups,
    AgentPhase? phase,
    bool? verifyPending,
    String? currentFile,
    String? reasoning,
    String? autopilotLine,
    DateTime? waitUntil,
    bool clearWait = false,
    InferenceScope? inferenceScope,
    DateTime? lastStepAt,
  }) {
    return AgentActivity(
      startedAt: startedAt,
      filesWritten: filesWritten ?? this.filesWritten,
      filesRead: filesRead ?? this.filesRead,
      commandsRun: commandsRun ?? this.commandsRun,
      stepCount: stepCount ?? this.stepCount,
      mapLookups: mapLookups ?? this.mapLookups,
      phase: phase ?? this.phase,
      verifyPending: verifyPending ?? this.verifyPending,
      currentFile: currentFile ?? this.currentFile,
      reasoning: reasoning ?? this.reasoning,
      autopilotLine: autopilotLine ?? this.autopilotLine,
      waitUntil: clearWait ? null : (waitUntil ?? this.waitUntil),
      inferenceScope: inferenceScope ?? this.inferenceScope,
      lastStepAt: lastStepAt ?? this.lastStepAt,
    );
  }
}
