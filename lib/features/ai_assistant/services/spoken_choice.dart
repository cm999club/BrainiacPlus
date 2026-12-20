import '../../../core/services/ambient_listening.dart';
import '../models/interaction.dart';

/// Parole che stanno intorno a una scelta detta a voce senza cambiarla.
const _fillers = {
  'il',
  'lo',
  'la',
  'l',
  'i',
  'gli',
  'le',
  'un',
  'una',
  'quello',
  'quella',
  'per',
  'favore',
  'grazie',
  'ok',
  'va',
  'bene',
  'allora',
  'direi',
  'prendo',
  'scelgo',
  'voglio',
  'opzione',
  'numero',
};

/// Una di queste e la frase non è una scelta: «non il blu» non sceglie blu.
const _negations = {'non', 'mai', 'senza', 'nessuna', 'nessuno'};

const _ordinals = {
  'prima': 0,
  'primo': 0,
  'uno': 0,
  '1': 0,
  'seconda': 1,
  'secondo': 1,
  'due': 1,
  '2': 1,
  'terza': 2,
  'terzo': 2,
  'tre': 2,
  '3': 2,
  'quarta': 3,
  'quarto': 3,
  'quattro': 3,
  '4': 3,
};

/// Quale delle [labels] ha detto la persona in [transcript], o null.
///
/// Come i comandi vocali, la scelta dev'essere quasi tutta la frase: una
/// frase che dice altro va in chat, che è la direzione sicura — una scelta
/// sbagliata manderebbe la run per una strada che nessuno ha chiesto.
int? matchSpokenChoice(String transcript, List<String> labels) {
  final words = normalizeForWake(transcript).split(' ')
    ..removeWhere((w) => w.isEmpty);
  if (words.any(_negations.contains)) return null;
  final rest = [
    for (final w in words)
      if (!_fillers.contains(w)) w,
  ];
  if (rest.isEmpty) return null;

  if (rest.length == 1) {
    final ordinal = _ordinals[rest.single];
    if (ordinal != null) return ordinal < labels.length ? ordinal : null;
  }

  final heard = rest.join(' ');
  int? match;
  for (var i = 0; i < labels.length; i++) {
    final label = [
      for (final w in normalizeForWake(labels[i]).split(' '))
        if (w.isNotEmpty && !_fillers.contains(w)) w,
    ].join(' ');
    if (label.isEmpty || label != heard) continue;
    if (match != null) return null;
    match = i;
  }
  return match;
}

/// La risposta a voce per una delle domande in [pending]: la prima che la
/// frase sceglie. Solo domande di una parte sola (le altre si rispondono
/// sulla card) e mai approvazioni: una frase captata dalla stanza non deve
/// far partire niente sulla macchina (spec 2026-11-05, D5).
({String id, String label, InteractionAnswer answer})? spokenAnswerFor(
  String transcript,
  List<InteractionRequest> pending,
) {
  for (final r in pending) {
    if (r.kind != InteractionKind.question || r.questions.length != 1) {
      continue;
    }
    final q = r.questions.single;
    final index = matchSpokenChoice(transcript, [
      for (final o in q.options) o.label,
    ]);
    if (index == null) continue;
    final label = q.options[index].label;
    return (
      id: r.id,
      label: label,
      answer: InteractionAnswer(
        choices: {
          q.question: [label],
        },
      ),
    );
  }
  return null;
}
