import 'package:brainiac_plus/core/l10n/l10n.dart';

/// How much BrainiacPlus is allowed to do without being asked.
///
/// Until now the answer was scattered across separate switches — the cron
/// scheduler here, the always-on microphone there — and no single place said
/// "don't do anything on your own". For an assistant that listens
/// continuously and runs work on a schedule, that one sentence is the most
/// important control in the app.
///
/// The idea comes from JarvisAI's autonomy ladder, with one deliberate
/// difference: it stops where the mechanisms stop. A "full auto" rung, with
/// the app pursuing standing goals of its own, would be a label over
/// nothing — BrainiacPlus has no such machinery, and a control that promises
/// autonomy it cannot exercise is worse than one rung fewer.
enum AutonomyLevel {
  /// Answers when addressed, and only then. No microphone, no schedules.
  onDemand,

  /// Runs what you set up: cron automations fire, queued agents work.
  /// Nothing starts listening or speaking on its own.
  assisted,

  /// Keeps an ear open: you can call it by name from across the room.
  proactive;

  /// Schedules only run from [assisted] up.
  bool get allowsScheduledWork => index >= AutonomyLevel.assisted.index;

  /// The microphone only opens at [proactive].
  bool get allowsAmbientListening => index >= AutonomyLevel.proactive.index;

  String get label => switch (this) {
    AutonomyLevel.onDemand => 'Solo su richiesta',
    AutonomyLevel.assisted => 'Assistito',
    AutonomyLevel.proactive => 'Proattivo',
  };

  /// What actually changes, in the terms the consequence is felt.
  String get description => switch (this) {
    AutonomyLevel.onDemand =>
      'Risponde quando lo chiami tu. Microfono chiuso, automazioni ferme.',
    AutonomyLevel.assisted =>
      'Le automazioni pianificate partono da sole e gli agenti in coda '
          'lavorano. Il microfono resta chiuso.',
    AutonomyLevel.proactive =>
      'Come sopra, e l\'orecchio resta aperto: basta chiamarlo per nome.',
  };

  /// [label] in the language of [t].
  String labelIn(AppLocalizations t) => switch (this) {
    AutonomyLevel.onDemand => t.autonomyOnDemand,
    AutonomyLevel.assisted => t.autonomyAssisted,
    AutonomyLevel.proactive => t.autonomyProactive,
  };

  /// [description] in the language of [t].
  String descriptionIn(AppLocalizations t) => switch (this) {
    AutonomyLevel.onDemand => t.autonomyOnDemandDesc,
    AutonomyLevel.assisted => t.autonomyAssistedDesc,
    AutonomyLevel.proactive => t.autonomyProactiveDesc,
  };

  static AutonomyLevel? byName(String? name) {
    for (final level in values) {
      if (level.name == name) return level;
    }
    return null;
  }
}
