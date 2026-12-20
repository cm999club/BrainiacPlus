import 'dart:convert';

import '../models/interaction.dart';

/// Le stesse soglie di AskUserQuestion: è lo schema che il modello ha più
/// probabilmente visto (spec 2026-11-05, D1).
const kAskMaxQuestions = 4;
const kAskMinOptions = 2;
const kAskMaxOptions = 4;
const kAskHeaderMax = 12;
const kAskLabelMax = 60;
const kAskDescriptionMax = 160;

/// L'anteprima di un'opzione: abbastanza per una ventina di righe di codice.
const kAskPreviewMax = 1500;

/// «(Consigliata)» in fondo all'etichetta, come la scrivono i modelli che
/// hanno visto AskUserQuestion: diventa il segno, l'etichetta resta pulita.
final _recommendedSuffix = RegExp(
  r'\s*[(\[]\s*(consigliat[ao]|recommended|raccomandat[ao])\s*[)\]]\s*$',
  caseSensitive: false,
);

/// Cosa risponde `ask` in una run non presidiata: nessuno aspetta, ma una
/// domanda senza risposta non è un fallimento (spec 2026-11-05, D4).
const kAskUnattendedOutput =
    "Nessuno a cui chiedere: decidi tu e scrivi l'ipotesi all'inizio del "
    'riepilogo.';

/// Cosa risponde `ask` quando la run viene fermata mentre aspetta.
const kAskStoppedOutput = 'Run fermata mentre aspettava una risposta.';

/// Cosa risponde `ask` in un compito dell'ufficio (O2, piano 2026-11-13):
/// il segmento finisce qui, la GPU si libera, e la risposta della persona
/// arriva in coda a questo stesso turno quando riprende.
const kAskSuspendedOutput =
    'Domande consegnate alla persona: il compito resta fermo finché '
    'risponde. La risposta arriva qui sotto.';

/// Il risultato delle chiamate venute dopo un `ask` che ha fermato il
/// segmento: non sono partite, e il modello non deve crederle eseguite.
const kAskNotRunOutput =
    'Non eseguito: ti eri fermato a chiedere alla persona. Rifallo dopo la '
    'risposta, se serve ancora.';

/// La nota di una ripresa dopo un `ask` senza risposta della persona.
const kAskNoAnswerNote =
    'La persona ha ripreso senza rispondere: decidi tu e dillo nel riassunto.';

/// La riga di chi segue il compito quando l'agente si ferma a chiedere:
/// la prima domanda, e quante altre ce ne sono.
String askedLine(InteractionRequest r) {
  final more = r.questions.length - 1;
  final tail = more <= 0
      ? ''
      : more == 1
      ? ' (+1 domanda)'
      : ' (+$more domande)';
  return '⏸ Mi fermo a chiederti: ${r.title}$tail';
}

/// Le domande di una chiamata `ask`, dal JSON grezzo di [askJson]: la forma
/// completa `questions` o quella breve `question` + `options` (opzioni anche
/// come semplici stringhe). Mai un'eccezione: un errore torna al modello
/// con la soglia da rispettare, così riprova giusto.
({List<InteractionQuestion> questions, String? error}) parseAskQuestions(
  String askJson,
) {
  ({List<InteractionQuestion> questions, String? error}) fail(String why) =>
      (questions: const <InteractionQuestion>[], error: why);

  final Object? decoded;
  try {
    decoded = jsonDecode(askJson);
  } catch (_) {
    return fail(
      'ask: JSON non valido. Manda questions oppure question + options.',
    );
  }
  if (decoded is! Map) {
    return fail('ask: manda questions oppure question + options.');
  }

  final raw = _decodedText(decoded['questions']);
  final List<Object?> items;
  if (raw is List) {
    items = raw;
  } else if (decoded['question'] != null) {
    items = [decoded];
  } else {
    return fail(
      'ask: nessuna domanda. Manda questions oppure question + options.',
    );
  }
  if (items.isEmpty || items.length > kAskMaxQuestions) {
    return fail(
      'ask: servono 1-$kAskMaxQuestions domande, ne hai mandate '
      '${items.length}.',
    );
  }

  final questions = <InteractionQuestion>[];
  for (final item in items) {
    if (item is! Map) return fail('ask: ogni domanda è un oggetto.');
    final text = item['question']?.toString().trim() ?? '';
    if (text.isEmpty) return fail('ask: una domanda è vuota.');
    // Coi parametri XML di Qwen arrivano come testo: `["Blu","Rosso"]`.
    final rawOptions = _decodedText(item['options']);
    var options = <InteractionOption>[
      if (rawOptions is List)
        for (final o in rawOptions) ?_option(o),
    ];
    final multi = item['multiSelect'] == true || item['multiSelect'] == 'true';
    // Una scelta singola ha al più una consigliata: la prima segnata.
    if (!multi) {
      final first = options.indexWhere((o) => o.recommended);
      options = [
        for (var i = 0; i < options.length; i++)
          options[i].recommended && i != first
              ? _unrecommended(options[i])
              : options[i],
      ];
    }
    if (options.length < kAskMinOptions || options.length > kAskMaxOptions) {
      return fail(
        'ask: «$text» deve avere $kAskMinOptions-$kAskMaxOptions '
        'opzioni, ne ha ${options.length}.',
      );
    }
    final header = item['header']?.toString().trim() ?? '';
    questions.add(
      InteractionQuestion(
        header: _cut(header.isEmpty ? 'Domanda' : header, kAskHeaderMax),
        question: text,
        options: options,
        multiSelect: multi,
      ),
    );
  }
  return (questions: questions, error: null);
}

/// [value] com'è, o decodificato se è un testo JSON (un elenco mandato come
/// stringa): i modelli lo fanno coi parametri XML e a volte da soli.
Object? _decodedText(Object? value) {
  if (value is! String) return value;
  try {
    return jsonDecode(value);
  } catch (_) {
    return null;
  }
}

InteractionOption? _option(Object? raw) {
  if (raw is String) {
    final (label, marked) = _label(raw);
    return label.isEmpty
        ? null
        : InteractionOption(label: label, recommended: marked);
  }
  if (raw is! Map) return null;
  final (label, marked) = _label(raw['label']?.toString() ?? '');
  if (label.isEmpty) return null;
  final description = raw['description']?.toString().trim();
  final preview = raw['preview']?.toString();
  final flag = raw['recommended'];
  return InteractionOption(
    label: label,
    description: description == null || description.isEmpty
        ? null
        : _cut(description, kAskDescriptionMax),
    recommended: marked || flag == true || flag == 'true',
    preview: preview == null || preview.trim().isEmpty
        ? null
        : _cut(preview.trimRight(), kAskPreviewMax),
  );
}

/// L'etichetta senza «(Consigliata)» in fondo, e se c'era.
(String, bool) _label(String raw) {
  final text = raw.trim();
  final bare = text.replaceFirst(_recommendedSuffix, '').trim();
  return (_cut(bare, kAskLabelMax), bare.length != text.length);
}

InteractionOption _unrecommended(InteractionOption o) => InteractionOption(
  label: o.label,
  description: o.description,
  preview: o.preview,
);

String _cut(String s, int max) => s.length <= max ? s : s.substring(0, max);
