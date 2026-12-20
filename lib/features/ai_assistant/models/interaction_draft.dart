/// La risposta che la persona sta componendo a una domanda dell'agente,
/// prima che parta: le scelte e il testo di «Altro…», per testo della
/// domanda (le stesse chiavi di [InteractionAnswer]). Dart puro, immutabile:
/// ogni gesto ne fa una nuova.
///
/// Una domanda dell'ufficio (O2) ha la sua bozza per `request.id`
/// (`backgroundAnswerDraftProvider`): la Scheda la scrive, pannello e
/// striscia la leggono. Una domanda nuova ha un id nuovo, quindi una bozza
/// vecchia non si applica mai a una domanda nuova.
library;

import 'interaction.dart';

class InteractionDraft {
  /// Le etichette scelte, per testo della domanda.
  final Map<String, List<String>> choices;

  /// Quello che la persona scrive in «Altro…», per testo della domanda,
  /// com'è nel campo (spazi compresi: li toglie [toAnswer]).
  final Map<String, String> texts;

  /// L'ultima scelta l'ha fatta la voce: la Scheda dice che per riprendere
  /// serve un clic. Un gesto della mano lo toglie.
  final bool byVoice;

  const InteractionDraft({
    this.choices = const {},
    this.texts = const {},
    this.byVoice = false,
  });

  /// [label] scelta per [q]: una scelta singola sostituisce la precedente,
  /// una multipla si aggiunge o, se c'era già, si toglie.
  InteractionDraft pick(InteractionQuestion q, String label) {
    final now = choices[q.question] ?? const <String>[];
    final next = !q.multiSelect
        ? [label]
        : now.contains(label)
        ? [
            for (final l in now)
              if (l != label) l,
          ]
        : [...now, label];
    return InteractionDraft(
      choices: Map<String, List<String>>.unmodifiable({
        ...choices,
        q.question: List<String>.unmodifiable(next),
      }),
      texts: texts,
    );
  }

  /// [t] scritto in «Altro…» di [q].
  InteractionDraft text(InteractionQuestion q, String t) => InteractionDraft(
    choices: choices,
    texts: Map<String, String>.unmodifiable({...texts, q.question: t}),
  );

  /// Se [q] ha una risposta: una scelta, o un testo non vuoto dove c'è
  /// «Altro…».
  bool answered(InteractionQuestion q) =>
      (choices[q.question] ?? const <String>[]).isNotEmpty ||
      (q.allowText && (texts[q.question] ?? '').trim().isNotEmpty);

  /// Ogni domanda di [r] ha una risposta: solo allora si può mandare. Mai
  /// per un'approvazione, che si decide coi suoi pulsanti.
  bool complete(InteractionRequest r) =>
      r.kind == InteractionKind.question &&
      r.questions.isNotEmpty &&
      r.questions.every(answered);

  /// La risposta da mandare: scelte non vuote, testi senza spazi ai bordi.
  InteractionAnswer toAnswer() => InteractionAnswer(
    choices: {
      for (final e in choices.entries)
        if (e.value.isNotEmpty) e.key: List<String>.unmodifiable(e.value),
    },
    texts: {
      for (final e in texts.entries)
        if (e.value.trim().isNotEmpty) e.key: e.value.trim(),
    },
  );

  /// La bozza che riparte da [a]: la voce la riempie così ([byVoice]).
  static InteractionDraft fromAnswer(
    InteractionAnswer a, {
    bool byVoice = false,
  }) => InteractionDraft(
    choices: Map<String, List<String>>.unmodifiable({
      for (final e in a.choices.entries)
        e.key: List<String>.unmodifiable(e.value),
    }),
    texts: Map<String, String>.unmodifiable(a.texts),
    byVoice: byVoice,
  );
}
