/// Quando l'agente ha bisogno della persona: una domanda (scegli fra
/// opzioni, o scrivi) o un'approvazione (posso fare questa cosa?). Una sola
/// forma per le due, così la chat le disegna con la stessa card e la
/// trascrizione le conserva allo stesso modo (spec 2026-11-05, D1).
library;

import '../../../core/instagram/instagram_post.dart';
import '../../../core/instagram/instagram_store.dart' show InstagramRecord;
import 'publish_ask.dart';

/// Cosa dice al modello una card saltata: non è un errore, è un «decidi tu».
const kAskSkippedOutput =
    'La persona ha saltato la domanda: decidi tu e dichiara l\'ipotesi.';

/// Cosa dice al modello una domanda fatta quando nessuna chat era sullo
/// schermo: nessuno l'avrebbe vista, e la run non resta ad aspettare.
const kAskUnseenOutput =
    'Nessuno vede la chat in questo momento: decidi tu e scrivi l\'ipotesi '
    'all\'inizio del riepilogo.';

enum InteractionKind { question, approval }

/// Cosa ha scelto la persona davanti a un'approvazione.
/// The kind of a WhatsApp send card (spec 2026-12-10-whatsapp-personale,
/// F4): the one approval a linked phone with «può far lavorare l'agente»
/// may decide too. It is the person's own message: the phone shows it.
const kWhatsappSendAction = 'whatsapp:send';

enum ApprovalScope {
  once,

  /// «Sempre per questo progetto»: solo dove non indebolisce una guardia.
  project,
  never,
}

/// Il segno disegnato accanto a un'opzione in una domanda a griglia
/// ([InteractionQuestion.groups]): un logo, oppure la persona (avatar).
enum InteractionMark {
  /// Il mark di BrainiacPlus.
  brainiac,

  /// Il logo di Google Chrome (solo per dire quale programma è).
  chrome,

  /// Chrome e BrainiacPlus insieme: un Chrome gestito dall'app.
  brainiacChrome,
}

/// Il colore di un gruppo di opzioni: la tavolozza è del widget, qui solo
/// il nome, così il modello resta Dart puro.
enum InteractionTone { violet, amber, coral }

/// Un gruppo di opzioni di una domanda a griglia: una sezione con il suo
/// nome, la nota che vale per tutte le sue opzioni (così le righe non la
/// ripetono) e un colore che la distingue a colpo d'occhio.
class InteractionOptionGroup {
  final String id;
  final String label;
  final String? note;
  final InteractionTone tone;

  /// Il segno della sezione, accanto al nome.
  final InteractionMark? mark;

  const InteractionOptionGroup({
    required this.id,
    required this.label,
    this.note,
    this.tone = InteractionTone.violet,
    this.mark,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'note': ?note,
    'tone': tone.name,
    'mark': ?mark?.name,
  };

  static InteractionOptionGroup? fromJson(Object? json) {
    if (json is! Map || json['id'] is! String || json['label'] is! String) {
      return null;
    }
    final note = json['note'];
    return InteractionOptionGroup(
      id: json['id'] as String,
      label: json['label'] as String,
      note: note is String ? note : null,
      tone:
          InteractionTone.values
              .where((t) => t.name == json['tone'])
              .firstOrNull ??
          InteractionTone.violet,
      mark: InteractionMark.values
          .where((m) => m.name == json['mark'])
          .firstOrNull,
    );
  }
}

class InteractionOption {
  /// Unica nella domanda: è la risposta che torna, e la riga della
  /// trascrizione.
  final String label;
  final String? description;

  /// Il gruppo ([InteractionOptionGroup.id]) dove la griglia la mette.
  final String? group;

  /// Il nome corto sulla tessera della griglia; null = [label].
  final String? title;

  /// La riga sotto il nome sulla tessera (un'email); null = [description].
  /// La descrizione resta per la vista a righe, dove la nota del gruppo non
  /// c'è.
  final String? subtitle;

  /// Il segno della tessera; con [person] diventa il distintivo
  /// nell'angolo dell'avatar.
  final InteractionMark? mark;

  /// La tessera mostra una persona (un account): [image] se si legge,
  /// altrimenti le iniziali di [title] sul colore [tint].
  final bool person;

  /// Un'immagine sul disco di questo computer (l'avatar di un account).
  final String? image;

  /// Il colore delle iniziali, ARGB.
  final int? tint;

  /// La scelta che l'agente consiglia: la card la segna «Consigliata».
  final bool recommended;

  /// Un'anteprima di cosa vuol dire sceglierla (codice, una bozza, uno
  /// schema in testo): la card la mostra accanto alle opzioni.
  final String? preview;

  const InteractionOption({
    required this.label,
    this.description,
    this.group,
    this.title,
    this.subtitle,
    this.mark,
    this.person = false,
    this.image,
    this.tint,
    this.recommended = false,
    this.preview,
  });

  Map<String, dynamic> toJson() => {
    'label': label,
    'description': ?description,
    'group': ?group,
    'title': ?title,
    'subtitle': ?subtitle,
    'mark': ?mark?.name,
    if (person) 'person': true,
    'image': ?image,
    'tint': ?tint,
    if (recommended) 'recommended': true,
    'preview': ?preview,
  };

  static InteractionOption? fromJson(Object? json) {
    if (json is! Map || json['label'] is! String) return null;
    String? str(String k) => json[k] is String ? json[k] as String : null;
    final tint = json['tint'];
    return InteractionOption(
      label: json['label'] as String,
      description: str('description'),
      group: str('group'),
      title: str('title'),
      subtitle: str('subtitle'),
      mark: InteractionMark.values
          .where((m) => m.name == json['mark'])
          .firstOrNull,
      person: json['person'] == true,
      image: str('image'),
      tint: tint is int ? tint : null,
      recommended: json['recommended'] == true,
      preview: str('preview'),
    );
  }
}

class InteractionQuestion {
  /// Etichetta corta sopra la domanda (al massimo 12 caratteri).
  final String header;
  final String question;
  final List<InteractionOption> options;
  final bool multiSelect;

  /// La riga «Altro…» dove la persona scrive la sua risposta.
  final bool allowText;

  /// Non vuoto: le opzioni si mostrano come tessere in una griglia, una
  /// sezione per gruppo, nell'ordine di questa lista ([InteractionOption.group]).
  final List<InteractionOptionGroup> groups;

  const InteractionQuestion({
    required this.header,
    required this.question,
    required this.options,
    this.multiSelect = false,
    this.allowText = true,
    this.groups = const [],
  });

  Map<String, dynamic> toJson() => {
    'header': header,
    'question': question,
    'options': [for (final o in options) o.toJson()],
    'multiSelect': multiSelect,
    'allowText': allowText,
    if (groups.isNotEmpty) 'groups': [for (final g in groups) g.toJson()],
  };

  static InteractionQuestion? fromJson(Object? json) {
    if (json is! Map) return null;
    final header = json['header'], question = json['question'];
    final options = json['options'];
    if (header is! String || question is! String || options is! List) {
      return null;
    }
    return InteractionQuestion(
      header: header,
      question: question,
      options: [for (final o in options) ?InteractionOption.fromJson(o)],
      multiSelect: json['multiSelect'] == true,
      allowText: json['allowText'] != false,
      groups: json['groups'] is List
          ? [
              for (final g in json['groups'] as List)
                ?InteractionOptionGroup.fromJson(g),
            ]
          : const [],
    );
  }
}

/// Di cosa parla un'approvazione: la card ne mostra l'icona e lo
/// disegna a modo suo (un comando come in un terminale, un messaggio come
/// una bolla, gli argomenti di un server come righe).
enum InteractionSubject {
  mcp,
  command,
  package,
  browserClick,
  browserType,
  browserTabs,
  whatsapp,
  instagram,
  publish,
}

/// Quanto pesa dire sì: il colore della card e del pulsante.
enum InteractionRisk { normal, caution, danger }

/// Come si disegna un'approvazione: solo aspetto. Titolo e dettaglio della
/// richiesta restano le parole che valgono (trascrizione, telefono, dialogo
/// di riserva); qui [note] e [code] ne sono la stessa sostanza divisa in
/// spiegazione e contenuto esatto.
class InteractionLook {
  final InteractionSubject subject;
  final InteractionRisk risk;

  /// La riga sopra il titolo: «Server MCP · gridcraft», «Pacchetto · apt».
  final String label;

  /// La spiegazione, senza il contenuto esatto; null = nessuna.
  final String? note;

  /// Il contenuto esatto (il comando, il testo da scrivere o da mandare,
  /// gli argomenti JSON), mostrato intero.
  final String? code;

  /// Il post di Instagram da mostrare com'è, col suo video, e quando lo
  /// stesso video è già uscito lì. Solo finché la card aspetta: non si salva,
  /// e di una card chiusa restano le parole.
  final ({InstagramPost post, InstagramRecord? before})? instagram;

  /// Cosa si manda online e dove, pezzo per pezzo. Come il post: solo finché
  /// la card aspetta.
  final PublishAsk? publish;

  const InteractionLook({
    required this.subject,
    required this.label,
    this.risk = InteractionRisk.caution,
    this.note,
    this.code,
    this.instagram,
    this.publish,
  });

  Map<String, dynamic> toJson() => {
    'subject': subject.name,
    'risk': risk.name,
    'label': label,
    'note': ?note,
    'code': ?code,
  };

  static InteractionLook? fromJson(Object? json) {
    if (json is! Map || json['label'] is! String) return null;
    final subject = InteractionSubject.values
        .where((s) => s.name == json['subject'])
        .firstOrNull;
    if (subject == null) return null;
    String? str(String k) => json[k] is String ? json[k] as String : null;
    return InteractionLook(
      subject: subject,
      label: json['label'] as String,
      risk:
          InteractionRisk.values
              .where((r) => r.name == json['risk'])
              .firstOrNull ??
          InteractionRisk.caution,
      note: str('note'),
      code: str('code'),
    );
  }
}

/// Le due risposte di un passaggio di controllo del browser: le stesse parole
/// sul computer, sul telefono e nella trascrizione.
const kHandoffReturn = 'Restituisci il controllo';
const kHandoffDecline = 'Non adesso';

/// Il browser è in mano alla persona (spec 2026-12-27-browser-handoff): la
/// domanda resta una domanda (un telefono di prima la mostra e risponde), e
/// questo dice alla card di disegnarla coi pulsanti del passaggio.
class InteractionHandoff {
  /// L'host della pagina, o vuoto.
  final String site;

  /// Il telefono può vedere e toccare la pagina: solo il Chrome di
  /// BrainiacPlus, che ha una porta di controllo nostra.
  final bool remote;

  /// Il Chrome gira senza finestra: dal computer non si vede niente.
  final bool windowless;

  const InteractionHandoff({
    required this.site,
    this.remote = false,
    this.windowless = false,
  });

  Map<String, dynamic> toJson() => {
    'site': site,
    if (remote) 'remote': true,
    if (windowless) 'windowless': true,
  };

  static InteractionHandoff? fromJson(Object? json) =>
      json is Map && json['site'] is String
      ? InteractionHandoff(
          site: json['site'] as String,
          remote: json['remote'] == true,
          windowless: json['windowless'] == true,
        )
      : null;
}

/// Le due risposte della card «Collega il tuo Chrome».
const kChromeLinkDone = 'Fatto, continua';
const kChromeLinkDecline = 'Non adesso';

/// L'agente aspetta che la persona accenda il debug remoto nel suo Chrome
/// (spec 2026-12-30 browser-own-chrome). Come [InteractionHandoff]: la
/// domanda resta una domanda, e il telefono la mostra e risponde.
class InteractionChromeLink {
  /// Il nome di un `ChromeFlavor`.
  final String flavor;

  /// La cartella del profilo scelto.
  final String directory;

  const InteractionChromeLink({required this.flavor, required this.directory});

  Map<String, dynamic> toJson() => {'flavor': flavor, 'directory': directory};

  static InteractionChromeLink? fromJson(Object? json) =>
      json is Map && json['flavor'] is String && json['directory'] is String
      ? InteractionChromeLink(
          flavor: json['flavor'] as String,
          directory: json['directory'] as String,
        )
      : null;
}

class InteractionRequest {
  final String id;
  final InteractionKind kind;

  /// La domanda (la prima, se sono più d'una) o l'azione in una riga.
  final String title;
  final String? detail;

  /// Vuoto per un'approvazione.
  final List<InteractionQuestion> questions;

  /// Se la card offre «Sempre per questo progetto».
  final bool offerAlways;

  /// Il tipo d'azione che «Sempre» ricorda, come `mcp:gridcraft`.
  final String? actionKind;

  /// La chat a cui appartiene la card: con due chat aperte, ognuna
  /// risponde alle sue.
  final String? sessionId;

  /// Come disegnare un'approvazione; null = la card semplice.
  final InteractionLook? look;

  /// Non null: la domanda passa il browser alla persona.
  final InteractionHandoff? handoff;

  /// Non null: la domanda accompagna la persona a collegare il suo Chrome.
  final InteractionChromeLink? chromeLink;

  /// Il lavoro in background che chiede, con le parole con cui è nato; null
  /// quando chiede la chat. Senza [sessionId]: la card si vede in ogni chat e
  /// sul Core (spec 2026-12-30-background-connector-approvals).
  final String? askedBy;

  const InteractionRequest({
    required this.id,
    required this.kind,
    required this.title,
    this.detail,
    this.questions = const [],
    this.offerAlways = false,
    this.actionKind,
    this.sessionId,
    this.look,
    this.handoff,
    this.chromeLink,
    this.askedBy,
  });

  /// La stessa richiesta, per la chat [key] ([chatInteractionKey]).
  InteractionRequest withSession(String key) => InteractionRequest(
    id: id,
    kind: kind,
    title: title,
    detail: detail,
    questions: questions,
    offerAlways: offerAlways,
    actionKind: actionKind,
    sessionId: key,
    look: look,
    handoff: handoff,
    chromeLink: chromeLink,
    askedBy: askedBy,
  );

  /// La stessa richiesta, fatta dal lavoro in background [task]: di nessuna
  /// chat, quindi di tutte.
  InteractionRequest byTask(String task) => InteractionRequest(
    id: id,
    kind: kind,
    title: title,
    detail: detail,
    questions: questions,
    offerAlways: offerAlways,
    actionKind: actionKind,
    look: look,
    handoff: handoff,
    chromeLink: chromeLink,
    askedBy: task,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind.name,
    'title': title,
    'detail': ?detail,
    'questions': [for (final q in questions) q.toJson()],
    'offerAlways': offerAlways,
    'actionKind': ?actionKind,
    'sessionId': ?sessionId,
    'look': ?look?.toJson(),
    'handoff': ?handoff?.toJson(),
    'chromeLink': ?chromeLink?.toJson(),
    'askedBy': ?askedBy,
  };

  static InteractionRequest? fromJson(Object? json) {
    if (json is! Map) return null;
    final kind = InteractionKind.values.where((k) => k.name == json['kind']);
    final id = json['id'], title = json['title'];
    if (kind.isEmpty || id is! String || title is! String) return null;
    String? str(String k) => json[k] is String ? json[k] as String : null;
    final questions = json['questions'];
    return InteractionRequest(
      id: id,
      kind: kind.first,
      title: title,
      detail: str('detail'),
      questions: questions is List
          ? [for (final q in questions) ?InteractionQuestion.fromJson(q)]
          : const [],
      offerAlways: json['offerAlways'] == true,
      actionKind: str('actionKind'),
      sessionId: str('sessionId'),
      look: InteractionLook.fromJson(json['look']),
      handoff: InteractionHandoff.fromJson(json['handoff']),
      chromeLink: InteractionChromeLink.fromJson(json['chromeLink']),
      askedBy: str('askedBy'),
    );
  }
}

class InteractionAnswer {
  /// Le etichette scelte, per testo della domanda.
  final Map<String, List<String>> choices;

  /// Quello che la persona ha scritto in «Altro…», per testo della domanda.
  final Map<String, String> texts;

  /// Solo per un'approvazione.
  final ApprovalScope? approval;

  /// «Salta»: la persona lascia decidere all'agente.
  final bool skipped;

  /// Nessuna chat sullo schermo: la domanda non è stata mostrata a nessuno.
  final bool unseen;

  const InteractionAnswer({
    this.choices = const {},
    this.texts = const {},
    this.approval,
    this.skipped = false,
    this.unseen = false,
  });

  /// Come la risposta torna al modello: una riga per domanda,
  /// `"domanda" → "scelta"`, con il testo libero in coda.
  String toModelText(InteractionRequest request) {
    if (unseen) return kAskUnseenOutput;
    if (skipped) return kAskSkippedOutput;
    final lines = <String>[];
    for (final q in request.questions) {
      final picked = choices[q.question] ?? const [];
      final text = texts[q.question]?.trim() ?? '';
      if (picked.isEmpty && text.isEmpty) continue;
      final buf = StringBuffer('"${q.question}" →');
      if (picked.isNotEmpty) buf.write(' "${picked.join(', ')}"');
      if (text.isNotEmpty) buf.write(' (testo: $text)');
      lines.add(buf.toString());
    }
    return lines.join('\n');
  }

  Map<String, dynamic> toJson() => {
    'choices': choices,
    'texts': texts,
    'approval': ?approval?.name,
    'skipped': skipped,
    if (unseen) 'unseen': true,
  };

  static InteractionAnswer? fromJson(Object? json) {
    if (json is! Map) return null;
    final rawChoices = json['choices'], rawTexts = json['texts'];
    final approval = ApprovalScope.values.where(
      (s) => s.name == json['approval'],
    );
    return InteractionAnswer(
      choices: {
        if (rawChoices is Map)
          for (final e in rawChoices.entries)
            if (e.key is String && e.value is List)
              e.key as String: (e.value as List).whereType<String>().toList(),
      },
      texts: {
        if (rawTexts is Map)
          for (final e in rawTexts.entries)
            if (e.key is String && e.value is String)
              e.key as String: e.value as String,
      },
      approval: approval.isEmpty ? null : approval.first,
      skipped: json['skipped'] == true,
      unseen: json['unseen'] == true,
    );
  }
}

/// Una domanda con la sua risposta, com'è rimasta nella trascrizione.
/// [answer] null: nessuna risposta (run fermata, app chiusa).
class InteractionRecord {
  final InteractionRequest request;
  final InteractionAnswer? answer;

  const InteractionRecord({required this.request, this.answer});

  /// Cosa ha scelto la persona, in parole: «Blu», «Consentito una volta»,
  /// «Senza risposta».
  String get outcome {
    final a = answer;
    if (a == null) return 'Senza risposta';
    if (request.kind == InteractionKind.approval) {
      return switch (a.approval) {
        ApprovalScope.once => 'Consentito una volta',
        ApprovalScope.project => 'Consentito sempre, per questo progetto',
        ApprovalScope.never || null => 'Non consentito',
      };
    }
    if (a.unseen) return 'Nessuno la vedeva: ha deciso l\'agente';
    if (a.skipped) return 'Saltata: decide l\'agente';
    final parts = <String>[
      for (final q in request.questions) ...?a.choices[q.question],
      for (final q in request.questions)
        if ((a.texts[q.question] ?? '').trim().isNotEmpty)
          '«${a.texts[q.question]!.trim()}»',
    ];
    return parts.isEmpty ? 'Senza risposta' : 'Hai scelto: ${parts.join(', ')}';
  }

  /// Il testo del messaggio nella cronologia (che il modello rilegge).
  String get transcriptText => request.kind == InteractionKind.approval
      ? 'Posso ${request.title}? → $outcome'
      : '${request.title} → $outcome';

  Map<String, dynamic> toJson() => {
    'request': request.toJson(),
    'answer': ?answer?.toJson(),
  };

  static InteractionRecord? fromJson(Object? json) {
    if (json is! Map) return null;
    final request = InteractionRequest.fromJson(json['request']);
    if (request == null) return null;
    return InteractionRecord(
      request: request,
      answer: InteractionAnswer.fromJson(json['answer']),
    );
  }
}
