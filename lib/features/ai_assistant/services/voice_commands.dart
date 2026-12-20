import '../../../core/services/ambient_listening.dart';

/// Something the app can do by itself, without asking a language model.
///
/// This is TimmyKB's capability idea pointed at the voice loop: "apri il
/// terminale" is deterministic code, not inference. Routing it through a
/// local LLM would cost seconds, a GPU, and the chance of a creative
/// interpretation — to perform an action with exactly one correct outcome.
enum VoiceCommand {
  openDashboard,
  openTerminal,
  openAutomations,
  openFiles,
  openSettings,

  /// Close the ear. Must work by voice: telling the assistant to stop
  /// listening and having to reach for the mouse is absurd.
  stopListening,

  /// Shut up mid-sentence.
  beQuiet,

  /// Say how the machine is doing, from real metrics.
  systemStatus;

  /// What the Core says back. Short on purpose: a confirmation you have to
  /// sit through is worse than no confirmation.
  String get confirmation => switch (this) {
    VoiceCommand.openDashboard => 'Dashboard.',
    VoiceCommand.openTerminal => 'Terminale.',
    VoiceCommand.openAutomations => 'Automazioni.',
    VoiceCommand.openFiles => 'File.',
    VoiceCommand.openSettings => 'Impostazioni.',
    VoiceCommand.stopListening => 'Chiudo l\'orecchio.',
    VoiceCommand.beQuiet => '',
    VoiceCommand.systemStatus => '',
  };
}

/// Phrases that trigger each command, normalized the same way transcripts
/// are. Several per command because people do not say things one way, and
/// whisper does not hear them one way either.
const Map<VoiceCommand, List<String>> commandPhrases = {
  VoiceCommand.openDashboard: [
    'apri la dashboard',
    'vai alla dashboard',
    'torna alla dashboard',
    'mostra la dashboard',
  ],
  VoiceCommand.openTerminal: [
    'apri il terminale',
    'vai al terminale',
    'mostra il terminale',
    'apri terminale',
  ],
  VoiceCommand.openAutomations: [
    'apri le automazioni',
    'vai alle automazioni',
    'mostra le automazioni',
  ],
  VoiceCommand.openFiles: [
    'apri i file',
    'apri il file manager',
    'vai ai file',
    'mostra i file',
  ],
  VoiceCommand.openSettings: [
    'apri le impostazioni',
    'vai alle impostazioni',
    'mostra le impostazioni',
    'apri impostazioni',
  ],
  VoiceCommand.stopListening: [
    'smetti di ascoltare',
    'spegni il microfono',
    'chiudi l orecchio',
    'non ascoltare piu',
  ],
  VoiceCommand.beQuiet: ['taci', 'silenzio', 'basta cosi', 'stai zitto'],
  VoiceCommand.systemStatus: [
    'come stai',
    'come sta il sistema',
    'stato del sistema',
    'come va la macchina',
  ],
};

/// Words that turn an order into its opposite. Whatever else is left over,
/// one of these means the sentence was not a command — and acting on a
/// negated order is the worst possible failure of this matcher.
const _negations = {'non', 'mai', 'senza', 'smetti', 'evita'};

/// Words that can sit around a command without changing it.
const _fillers = {
  'per',
  'favore',
  'grazie',
  'adesso',
  'ora',
  'subito',
  'ti',
  'prego',
  'mi',
  'puoi',
  'potresti',
};

/// Matches [request] against the command vocabulary.
///
/// Returns null for anything else, and anything else goes to the model —
/// which is the safe direction: a missed command costs a few seconds of
/// inference, while a false match performs an action nobody asked for.
///
/// A command has to be essentially the whole sentence. "Cosa fa il terminale
/// su Linux?" contains "il terminale" and is plainly a question about
/// terminals, not an order to open one; requiring the rest of the sentence
/// to be empty is what keeps the two apart.
VoiceCommand? matchCommand(String request) {
  final normalized = normalizeForWake(request);
  if (normalized.isEmpty) return null;

  VoiceCommand? best;
  var bestPhraseLength = -1;

  for (final entry in commandPhrases.entries) {
    for (final phrase in entry.value) {
      final leftover = _leftoverAfter(normalized, phrase);
      if (leftover == null) continue;
      if (leftover.length > 2) continue;
      // "smetti" negates an open-something order but IS the stop-listening
      // command, so the check only applies to the other commands.
      if (entry.key != VoiceCommand.stopListening &&
          leftover.any(_negations.contains)) {
        continue;
      }
      // Longest matching phrase wins: "apri il file manager" must beat
      // "apri i file" rather than depending on map order.
      if (phrase.length > bestPhraseLength) {
        best = entry.key;
        bestPhraseLength = phrase.length;
      }
    }
  }
  return best;
}

/// The words left over once [phrase] is removed from [text], or null when
/// the phrase is not there at all.
List<String>? _leftoverAfter(String text, String phrase) {
  final index = text.indexOf(phrase);
  if (index < 0) return null;
  final rest =
      '${text.substring(0, index)} '
      '${text.substring(index + phrase.length)}';
  return rest
      .split(' ')
      .where((t) => t.isNotEmpty && !_fillers.contains(t))
      .toList();
}
