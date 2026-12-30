import '../../ai_assistant/models/interaction.dart';
import '../../ai_assistant/services/outgoing_scrub.dart';
import 'phone_session_api.dart';

/// Le domande e le approvazioni in attesa, come le legge il telefono. Pura:
/// nessuno stato, nessuna scrittura.
///
/// Regola: una **domanda** ha opzioni e il telefono può rispondere. Una
/// **approvazione** (server MCP non fidato, comando rischioso, pacchetto) non
/// ha opzioni né risposta dal telefono: la decide il computer. Qui la
/// distinzione si fa **sul computer**, dal tipo di richiesta, non dalla UI.
const maxPhoneAnswerText = 1000;

/// Una richiesta in attesa come il telefono la mostra.
Map<String, Object?> interactionJson(InteractionRequest r) {
  final (project, sessionId) = splitInteractionKey(r.sessionId);
  return {
    'id': r.id,
    'kind': r.kind.name,
    'title': r.title,
    // Il dettaglio di un'approvazione sono gli argomenti grezzi (percorsi,
    // contenuti, token): non esce dal PC. Di una domanda non c'è. Unica
    // eccezione l'invio WhatsApp: è il messaggio della persona stessa, e il
    // telefono lo deve leggere per decidere.
    if ((r.kind == InteractionKind.question || _phoneDecides(r)) &&
        r.detail != null)
      'detail': r.detail,
    if (_phoneDecides(r)) 'phoneDecides': true,
    // Il passaggio di controllo del browser: un telefono nuovo ne fa la sua
    // schermata, uno di prima mostra la domanda con le sue due risposte.
    'handoff': ?r.handoff?.toJson(),
    'project': project,
    'sessionId': sessionId,
    if (r.kind == InteractionKind.question) ...{
      'questions': [for (final q in r.questions) _questionJson(q)],
      // Il passaggio del browser ha le sue due risposte: niente «Salta».
      if (r.handoff == null && r.chromeLink == null) 'canSkip': true,
    } else if (!_phoneDecides(r))
      'waiting': 'computer',
  };
}

/// Una domanda come la disegna il telefono: con la scelta consigliata e le
/// anteprime, mai l'immagine di un account (è un file di questo computer).
Map<String, Object?> _questionJson(InteractionQuestion q) => {
  'header': q.header,
  'question': q.question,
  'options': [
    for (final o in q.options)
      {
        'label': o.label,
        if (o.description != null) 'description': o.description,
        if (o.recommended) 'recommended': true,
        if (o.preview case final p?) 'preview': scrubOutgoing(p),
      },
  ],
  'multiSelect': q.multiSelect,
  'allowText': q.allowText,
};

/// Una domanda già chiusa, com'è rimasta nella conversazione: cosa è stato
/// chiesto e cosa ha scelto la persona. Di un'approvazione solo il titolo e
/// l'esito: gli argomenti restano sul computer, come quando aspettava.
Map<String, Object?> interactionRecordJson(InteractionRecord r) => {
  'kind': r.request.kind.name,
  'title': r.request.title,
  if (r.request.kind == InteractionKind.question)
    'questions': [
      for (final q in r.request.questions)
        {'header': q.header, 'question': q.question},
    ],
  if (r.answer case final a?)
    'answer': {
      if (r.request.kind == InteractionKind.approval)
        'approval': (a.approval ?? ApprovalScope.never).name
      else ...{
        'choices': a.choices,
        'texts': a.texts,
        if (a.skipped) 'skipped': true,
        if (a.unseen) 'unseen': true,
      },
    },
};

/// The approvals a phone may decide: only a WhatsApp send the person asked
/// for (spec 2026-12-10, F4). Every other approval stays on the computer.
bool _phoneDecides(InteractionRequest r) =>
    r.kind == InteractionKind.approval && r.actionKind == kWhatsappSendAction;

/// Progetto e chat da una chiave di card (`progetto::chat`, o `-::chat` per la
/// chat libera). Null per le card senza chat.
(String?, String?) splitInteractionKey(String? key) {
  if (key == null) return (null, null);
  final at = key.indexOf('::');
  if (at < 0) return (null, null);
  final project = key.substring(0, at);
  final session = key.substring(at + 2);
  return (project == '-' ? null : project, session.isEmpty ? null : session);
}

/// La risposta del telefono a una domanda, validata contro la richiesta. Ogni
/// domanda va risposta; le scelte devono essere opzioni vere (una sola se la
/// domanda non è a scelta multipla); il testo solo dove c'è «Altro…».
/// Con «Salta» ([rawSkipped]) decide l'agente. Un'approvazione non si risponde
/// qui: è `refused`.
InteractionAnswer answerFromPhone(
  InteractionRequest request,
  Object? rawChoices,
  Object? rawTexts, {
  Object? rawApprove,
  Object? rawSkipped,
}) {
  if (_phoneDecides(request)) {
    if (rawApprove is! bool) {
      throw const PhoneApiError('badAnswer', 'La risposta non è valida.');
    }
    return InteractionAnswer(
      approval: rawApprove ? ApprovalScope.once : ApprovalScope.never,
    );
  }
  if (request.kind != InteractionKind.question) {
    throw const PhoneApiError(
      'refused',
      'Le approvazioni si danno sul computer.',
    );
  }
  if (rawSkipped == true &&
      request.handoff == null &&
      request.chromeLink == null) {
    return const InteractionAnswer(skipped: true);
  }
  final questionsByText = {for (final q in request.questions) q.question: q};

  final choices = <String, List<String>>{};
  if (rawChoices != null) {
    if (rawChoices is! Map) {
      throw const PhoneApiError('badAnswer', 'La risposta non è valida.');
    }
    for (final e in rawChoices.entries) {
      final q = questionsByText[e.key];
      final picked = e.value;
      if (q == null || picked is! List) {
        throw const PhoneApiError('badAnswer', 'La risposta non è valida.');
      }
      // Una lista più lunga delle opzioni è una lista che si ripete: non
      // entra nel contesto del modello. Le etichette doppie si contano una volta.
      if (picked.length > q.options.length) {
        throw const PhoneApiError('badAnswer', 'La risposta non è valida.');
      }
      final labels = <String>[];
      for (final p in picked) {
        if (p is! String) {
          throw const PhoneApiError('badAnswer', 'La risposta non è valida.');
        }
        if (!labels.contains(p)) labels.add(p);
      }
      // Nessuna scelta su questa domanda: non è una risposta, salvo il testo.
      if (labels.isEmpty) continue;
      final known = {for (final o in q.options) o.label};
      if (labels.any((l) => !known.contains(l))) {
        throw const PhoneApiError(
          'badAnswer',
          'Quella scelta non è tra le opzioni della domanda.',
        );
      }
      if (labels.length > 1 && !q.multiSelect) {
        throw const PhoneApiError(
          'badAnswer',
          'Questa domanda accetta una sola scelta.',
        );
      }
      choices[q.question] = labels;
    }
  }

  final texts = <String, String>{};
  if (rawTexts != null) {
    if (rawTexts is! Map) {
      throw const PhoneApiError('badAnswer', 'La risposta non è valida.');
    }
    for (final e in rawTexts.entries) {
      final q = questionsByText[e.key];
      final text = e.value;
      if (q == null || text is! String || !q.allowText) {
        throw const PhoneApiError('badAnswer', 'La risposta non è valida.');
      }
      final trimmed = text.trim();
      if (trimmed.runes.length > maxPhoneAnswerText) {
        throw const PhoneApiError(
          'badAnswer',
          'Il testo è troppo lungo (massimo $maxPhoneAnswerText caratteri).',
        );
      }
      if (trimmed.isNotEmpty) texts[q.question] = trimmed;
    }
  }

  for (final q in request.questions) {
    if (!choices.containsKey(q.question) && !texts.containsKey(q.question)) {
      throw const PhoneApiError(
        'badAnswer',
        'Rispondi a ogni domanda prima di inviare.',
      );
    }
  }
  return InteractionAnswer(choices: choices, texts: texts);
}
