import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../../ai_assistant/models/work_kit.dart';
import '../models/automation.dart';
import '../models/automation_enums.dart';
import '../models/automation_templates.dart';
import 'cron_schedule.dart';
import 'schedule_parser.dart';

/// I campi che una persona compila per un'automazione, separati sia dal
/// modulo che li raccoglie sia dal record che finisce nel database.
///
/// Esiste perché la stessa manciata di decisioni — questa pianificazione è
/// scritta in cron o a parole? questa automazione è eseguibile o è solo una
/// descrizione? — serviva in due posti (creazione e modifica) e presto in un
/// terzo (l'assistente che ne crea una dalla conversazione). Tenerla qui la
/// rende verificabile senza pompare un widget.
class AutomationDraft {
  final String name;
  final String description;

  /// Cosa deve fare, a parole. Finisce in `config['prompt']`, che è l'unico
  /// campo che il motore consegna davvero all'agente.
  final String instruction;

  /// Un'espressione cron, oppure una frase come «ogni mattina alle 8».
  /// Vuota = automazione manuale.
  final String schedule;

  /// La cartella su cui l'agente deve lavorare, quando ce n'è una.
  final String? projectPath;

  /// Gli strumenti e le skill scelti dalla persona, in `config[kitKey]`;
  /// null: nessuna scelta (spec 2026-12-30-automation-kit).
  final WorkKit? kit;

  static const kitKey = 'kit';

  final AutomationCategory category;
  final ServiceProvider service;
  final bool isActive;

  const AutomationDraft({
    this.name = '',
    this.description = '',
    this.instruction = '',
    this.schedule = '',
    this.projectPath,
    this.kit,
    this.category = AutomationCategory.custom,
    this.service = ServiceProvider.custom,
    this.isActive = true,
  });

  AutomationDraft copyWith({
    String? name,
    String? description,
    String? instruction,
    String? schedule,
    String? projectPath,
    bool clearProjectPath = false,
    WorkKit? kit,
    bool clearKit = false,
    AutomationCategory? category,
    ServiceProvider? service,
    bool? isActive,
  }) => AutomationDraft(
    name: name ?? this.name,
    description: description ?? this.description,
    instruction: instruction ?? this.instruction,
    schedule: schedule ?? this.schedule,
    projectPath: clearProjectPath ? null : (projectPath ?? this.projectPath),
    kit: clearKit ? null : (kit ?? this.kit),
    category: category ?? this.category,
    service: service ?? this.service,
    isActive: isActive ?? this.isActive,
  );

  /// I campi di [automation] riportati in un modulo, per modificarla.
  factory AutomationDraft.from(Automation automation) => AutomationDraft(
    name: automation.name,
    description: automation.description,
    instruction: switch (automation.config['prompt']) {
      final String p => p,
      _ => '',
    },
    schedule: automation.cronSchedule ?? '',
    projectPath: switch (automation.config['projectPath']) {
      final String p when p.trim().isNotEmpty => p,
      _ => null,
    },
    kit: WorkKit.fromJson(automation.config[kitKey]),
    category: automation.category,
    service: automation.service,
    isActive: automation.isActive,
  );

  /// Il modulo riempito da un modello: istruzione, pianificazione e nome
  /// sono i suoi, così l'editor mostra esattamente cosa farà prima di
  /// crearla. Le note restano vuote: sono di chi la crea (spec §5), e il
  /// testo della scheda del modello, copiato lì, sembrava scritto da te. Il
  /// servizio è sempre «custom», anche quando il modello ne descrive un
  /// altro: è l'unico che il motore esegue, affidando l'istruzione
  /// all'agente.
  factory AutomationDraft.fromTemplate(AutomationTemplate template) =>
      AutomationDraft(
        name: template.name,
        instruction: template.prompt ?? '',
        schedule: template.cronSchedule ?? '',
        category: template.category,
        service: ServiceProvider.custom,
      );

  /// Quanto può essere lungo il nome proposto da [suggestedName].
  static const _suggestedNameMax = 40;

  /// Il nome che l'automazione prende se non gliene dai uno: le prime
  /// parole dell'istruzione, con la maiuscola («Controlla i progetti nel
  /// workspace»). Si ferma alla prima frase, o prima di un esempio («, es.
  /// quella di ieri»). Vuoto finché l'istruzione è vuota.
  ///
  /// Una frase che sta nei 40 caratteri resta com'è: l'hai scritta tu.
  /// Una più lunga si accorcia dove finisce una proposizione, mai su una
  /// parola che regge quella tagliata o su un verbo rimasto senza il suo
  /// complemento: prima «guarda i progetti e dimmi quali hanno test rossi»
  /// diventava «Guarda i progetti e dimmi quali hanno», ora «Guarda i
  /// progetti» ([_shortenedName]).
  String get suggestedName {
    // Il segno di un elenco («1. », «- ») va via prima: il punto di «1.»
    // non chiude nessuna frase.
    var text = instruction.trim().replaceFirst(_listMarker, '');
    // La prima frase: un punto seguito da uno spazio, non quello di
    // «main.dart». Un esempio che comincia prima è un dettaglio, e il suo
    // punto non chiude niente.
    var cut = text.length;
    final end = _sentenceEnd.firstMatch(text);
    if (end != null) cut = end.start;
    final aside = _exampleAside.firstMatch(text);
    if (aside != null && aside.start > 0 && aside.start < cut) {
      cut = aside.start;
    }
    text = text
        .substring(0, cut)
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceFirst(RegExp(r'^[^\p{L}\p{N}]+', unicode: true), '');
    if (text.length > _suggestedNameMax) {
      final whole = text;
      text = _shortenedName(whole);
      // Un nome che dice solo quando («Ogni sera alle 22») non dice cosa
      // fa: senza la virgola dopo il quando, il taglio aveva tolto il
      // comando. Allora conta il comando, e quello che viene dopo.
      if (_onlySaysWhen(_tidied(text))) text = _fromCommand(whole) ?? text;
    }
    text = _tidied(text);
    if (text.isEmpty) return '';
    return '${text[0].toUpperCase()}${text.substring(1)}';
  }

  /// Il primo motivo che impedisce di salvare, detto a chi compila; null =
  /// si può salvare.
  ///
  /// Uno solo, il primo: l'editor lo scrive accanto al pulsante bloccato, e
  /// un elenco lì non si legge. Creando, senza istruzione l'automazione non
  /// farebbe niente; modificando la si può svuotare, e finisce tra quelle da
  /// sistemare. Il nome si può lasciare vuoto finché l'istruzione ne
  /// propone uno.
  String? blockedReason({required bool creating, AppLocalizations? l10n}) {
    final t = l10n ?? italianL10n;
    if (creating && instruction.trim().isEmpty) return t.edWriteInstruction;
    final text = schedule.trim();
    if (text.isNotEmpty) {
      final cron = resolvedCron;
      if (cron == null) {
        return t.draftNotUnderstood(text);
      }
      // Una data che non esiste (il 30 febbraio) si capisce, ma non scatta
      // mai: salvarla vorrebbe dire un'automazione che aspetta per sempre.
      if (isImpossibleCron(cron)) {
        return t.draftNever(text);
      }
    }
    if (kit?.whatsapp?.chats.isEmpty ?? false) return t.akNoChatChosen;
    if (name.trim().isEmpty && suggestedName.isEmpty) {
      return t.draftNeedName;
    }
    return null;
  }

  /// L'espressione cron che questa pianificazione produce, o null.
  ///
  /// Si accetta sia il cron scritto a mano sia la frase: il parser è locale
  /// e deterministico, quindi il risultato si può mostrare sotto il campo
  /// mentre si scrive, invece di scoprire alle 3 di notte che non parte.
  ///
  /// Severo: una frase che dice altro oltre al quando («ogni giorno alle 9
  /// per favore», «ogni giorno 8:30») non si capisce. Quello che il parser
  /// non ha letto sparirebbe in silenzio dal cron salvato.
  String? get resolvedCron {
    final text = schedule.trim();
    if (text.isEmpty) return null;
    if (ScheduleParser.isValidCron(text)) return text;
    return ScheduleParser().tryParse(text, strict: true);
  }

  /// True quando questa automazione, una volta salvata, farà qualcosa: il
  /// motore esegue solo chi ha un'istruzione.
  bool get isRunnable => instruction.trim().isNotEmpty;

  /// I problemi che impediscono di salvare, in italiano e rivolti a chi
  /// compila. Vuoto = si può salvare.
  List<String> validate() {
    final problems = <String>[];
    if (name.trim().isEmpty) {
      problems.add('Serve un nome.');
    }
    // Una pianificazione scritta e non capita è il caso peggiore: sembra
    // impostata e non scatta mai.
    final text = schedule.trim();
    final cron = resolvedCron;
    if (text.isNotEmpty && cron == null) {
      problems.add(
        'Non ho capito «$text». Scrivi un\'espressione cron '
        '(es. «0 8 * * *») o una frase come «ogni mattina alle 8».',
      );
    } else if (cron != null && isImpossibleCron(cron)) {
      // Capita, ma non arriva mai: lo strumento della chat la salvava e
      // rispondeva «partirà da sola». Come [blockedReason], a parole sue.
      problems.add(
        'Quella data non esiste: «$text» non partirebbe mai. Scegli un '
        'giorno che c\'è in ogni mese, o una frase come «ogni mattina '
        'alle 8».',
      );
    }
    return problems;
  }

  /// Costruisce l'automazione da salvare.
  ///
  /// Passando [original] si modifica invece di creare: id, data di
  /// creazione e i contatori delle esecuzioni passate sopravvivono — la
  /// storia di un'automazione non si azzera perché ne è cambiato il nome.
  /// [extraConfig] è per chi ha già una sua configurazione da portare — il
  /// wizard porta template e campi compilati. Le chiavi decise qui
  /// (`prompt`, `projectPath`) vincono comunque: sono le uniche che il
  /// motore legge per decidere se e come eseguire.
  Automation build({
    required DateTime now,
    required String id,
    Automation? original,
    Map<String, dynamic> extraConfig = const {},
  }) {
    final cron = resolvedCron;
    final config = <String, dynamic>{
      ...?original?.config,
      ...extraConfig,
      if (instruction.trim().isNotEmpty) 'prompt': instruction.trim(),
      if (projectPath != null && projectPath!.trim().isNotEmpty)
        'projectPath': projectPath!.trim(),
    };
    // Un'istruzione cancellata deve sparire, non restare quella di prima per
    // via dello spread — ma solo quando si sta *modificando*: lì il campo
    // partiva pieno, quindi vuoto vuol dire «l'ho tolta». Creando da zero,
    // un campo vuoto vuol dire «non l'ho scritta», e il prompt che arriva da
    // un template va lasciato stare.
    if (instruction.trim().isEmpty && original != null) {
      config.remove('prompt');
    }
    if (projectPath == null || projectPath!.trim().isEmpty) {
      config.remove('projectPath');
    }
    // Solo quelli del modulo: né un modello né [extraConfig] danno permessi.
    final chosen = kit;
    if (chosen == null || chosen.isEmpty) {
      config.remove(kitKey);
    } else {
      config[kitKey] = chosen.toJson();
    }

    return Automation(
      id: original?.id ?? id,
      name: name.trim(),
      description: description.trim(),
      category: category,
      service: service,
      preferredMode: original?.preferredMode ?? AutomationMode.hybrid,
      triggerType: cron == null ? TriggerType.manual : TriggerType.scheduled,
      status: switch ((cron, isActive)) {
        (final String _, true) => AutomationStatus.scheduled,
        (_, false) => AutomationStatus.paused,
        // Senza pianificazione è manuale: portarsi dietro lo «scheduled» di
        // prima faceva dire alla scheda «in attesa» a un'automazione che non
        // aspettava più niente.
        (null, true) => AutomationStatus.idle,
      },
      config: config,
      cronSchedule: cron,
      createdAt: original?.createdAt ?? now,
      updatedAt: now,
      isActive: isActive,
      executionCount: original?.executionCount ?? 0,
      successCount: original?.successCount ?? 0,
      failureCount: original?.failureCount ?? 0,
      lastRun: original?.lastRun,
      tags: original?.tags ?? const [],
    );
  }
}

/// Il segno di un elenco all'inizio dell'istruzione: «1. », «2) », «- »,
/// «* », «• ».
final _listMarker = RegExp(r'^(?:\d+[.)]|[-*•])\s+');

/// La fine di una frase: un segno seguito da uno spazio o dalla fine, o un
/// a capo.
final _sentenceEnd = RegExp(r'[.!?;…](?=\s|$)|\n');

/// Un'abbreviazione che apre un esempio o un rimando, con il suo «ad» o
/// «per» davanti: «es.», «ad es.», «p.es.», «cfr.», «e.g.», «i.e.». Solo
/// come parola a sé, così «test.es» resta un nome di file.
final _exampleAside = RegExp(
  r'(?<![^\s(])(?:(?:ad|per)\s+)?(?:es|p\.\s?es|cfr|e\.g|i\.e)\.(?=\s|$)',
  caseSensitive: false,
);

/// Le parole che in fondo a un nome tagliato restano appese: articoli,
/// preposizioni, congiunzioni, le parole che aprono una subordinata (e le
/// poche inglesi di chi scrive in inglese).
///
/// Le preposizioni sono anche quelle lunghe («senza», «verso», «entro»):
/// prima «Di notte aggiorna i pacchetti apt senza» finiva lì. Restano fuori
/// quelle che sono anche avverbi e chiudono una frase («prima», «dentro»,
/// «fuori», «circa»).
///
/// Anche i possessivi, i dimostrativi e «ogni», che reggono il nome tagliato
/// dopo di loro: prima «Leggi le email non lette della mia», «Riassumi cosa è
/// cambiato questa», «Scrivi un rapporto di quello» finivano nella lista come
/// nomi. «Loro» no: è anche un pronome che chiude una frase («Manda il
/// riepilogo a loro»), e resta appeso solo da possessivo ([_hangs]). Restano
/// fuori anche «tutti», «tutte», «alcuni», «alcune»: pronomi che chiudono una
/// frase («Manda il riepilogo a tutti»).
final _fillerWords = {
  ...'e ed o od ma che se non poi come quando anche '
          'dove perché quali quale cosa chi cui mentre '
          'il lo la i gli le un uno una '
          'di a ad da in con su per tra fra '
          'del dello della dei degli delle al allo alla ai agli alle '
          'dal dallo dalla dai dagli dalle nel nello nella nei negli nelle '
          'sul sullo sulla sui sugli sulle col coi '
          'senza verso dopo sopra sotto entro oltre contro presso durante '
          'tramite fino tranne eccetto mediante attraverso '
          'oppure quindi però cioè ovvero altrimenti anziché affinché '
          'finché sebbene benché '
          'mi ti si ci vi ne '
          'mio mia miei mie tuo tua tuoi tue suo sua suoi sue '
          'nostro nostra nostri nostre vostro vostra vostri vostre '
          'questo questa questi queste quel quello quella quei quegli quelle '
          'ogni '
          'and or the an of to on for with at by from'
      .split(' '),
};

/// Gli articoli e le preposizioni articolate: dopo uno di questi «loro» è
/// un possessivo («della loro …»), e aspetta ancora il suo nome.
const _beforePossessive = {
  'il', 'lo', 'la', 'i', 'gli', 'le', 'del', 'dello', 'della', 'dei', //
  'degli', 'delle', 'al', 'allo', 'alla', 'ai', 'agli', 'alle', 'dal',
  'dalla', 'dai', 'nel', 'nella', 'nei', 'sul', 'sulla', 'sui', 'col', 'coi',
};

/// Le parole che aprono una proposizione: tornando indietro da «più», il
/// «non» che lo regge sta prima di loro.
const _clauseOpeners = {
  'che', 'se', 'quando', 'e', 'ed', 'ma', 'o', 'perché', //
};

/// Una parola vuota, o un articolo eliso rimasto senza il suo nome
/// («dell'»).
bool _isFiller(String word) =>
    _fillerWords.contains(word) || word.endsWith('\'') || word.endsWith('’');

/// [last], l'ultima parola di un nome (minuscola), resta appesa dopo
/// [before], il testo che la precede: una parola vuota ([_isFiller]);
/// «più» o «meno» senza il «di» davanti e senza un «non» prima, nella
/// stessa proposizione ([_negated]); «loro» da possessivo, dopo un articolo
/// o una preposizione articolata. «Guarda le notizie di tecnologia più»
/// aspetta ancora l'aggettivo, e «… della loro» il suo nome; «Dimmi chi
/// consuma di più», «Dimmi se il backup non parte più» e «Manda il
/// riepilogo a loro» sono finite. Prima «più» e «loro» andavano via
/// comunque, anche da un nome che stava intero nei 40 caratteri: «non parte
/// più» diventava «non parte», il contrario. Dove il taglio dei 40
/// caratteri cade subito dopo, conta anche cosa veniva dopo
/// ([_moreLeftOpen]).
bool _hangs(String last, String before) {
  final previous = before.trim().isEmpty ? null : _lastWord(before);
  if (last == 'loro') return _beforePossessive.contains(previous);
  if (const {'più', 'meno'}.contains(last)) {
    return previous != 'di' && !_negated(before);
  }
  return _isFiller(last);
}

/// L'ultima proposizione di [text], quella che arriva in fondo, ha un
/// «non»: tornando indietro parola per parola, prima di una punteggiatura
/// (, ; : . ! ?) o di una parola che apre una proposizione
/// ([_clauseOpeners]).
bool _negated(String text) {
  for (final raw in text.trim().split(RegExp(r'\s+')).reversed) {
    // La punteggiatura dopo una parola chiude la proposizione prima.
    if (_clauseMark.hasMatch(raw)) return false;
    final word = _lastWord(raw);
    if (word == 'non') return true;
    if (_clauseOpeners.contains(word)) return false;
  }
  return false;
}

/// Una parola che chiude la sua proposizione con la punteggiatura.
final _clauseMark = RegExp(r'[,;:.!?]$');

/// Un passo di pulizia della fine di un nome tagliato: la punteggiatura,
/// una virgoletta o parentesi di chiusura rimasta senza la sua apertura
/// (tolta davanti, o tagliata via), una parola appesa.
String _tidyNameEnd(String name) {
  var text = name.replaceFirst(RegExp(r'[\s.,;:!?…\-–—(«\[]+$'), '');
  for (final (open, close) in const [('«', '»'), ('(', ')'), ('[', ']')]) {
    if (text.endsWith(close) &&
        open.allMatches(text).length < close.allMatches(text).length) {
      text = text.substring(0, text.length - 1);
    }
  }
  if (text.endsWith('"') && '"'.allMatches(text).length.isOdd) {
    text = text.substring(0, text.length - 1);
  }
  final lastSpace = text.lastIndexOf(' ');
  final before = lastSpace < 0 ? '' : text.substring(0, lastSpace);
  if (_hangs(text.substring(lastSpace + 1).toLowerCase(), before)) {
    text = lastSpace < 0 ? '' : text.substring(0, lastSpace);
  }
  return text;
}

/// [text] senza quello che in fondo resta appeso, passo dopo passo finché
/// non cambia più ([_tidyNameEnd]).
String _tidied(String text) {
  String before;
  do {
    before = text;
    text = _tidyNameEnd(text);
  } while (text != before);
  return text;
}

// ─── Accorciare un nome ────────────────────────────────────────────────────

/// Dove una proposizione finisce e la successiva comincia: la virgola, il
/// punto e virgola, i due punti, il trattino tra spazi e le congiunzioni
/// che legano due azioni («e», «ed», «e poi», «poi», «ma», «o», «oppure»).
/// «e» tra due nomi («i test e i log») taglia lo stesso: quello che resta
/// prima sta in piedi lo stesso.
final _clauseBoundary = RegExp(
  r',\s+(?:(?:e\s+poi|e|ed|poi|ma|oppure|o)\s+)?'
  r'|;\s+|:\s+|\s+[–—-]\s+'
  r'|\s+(?:e\s+poi|e|ed|poi|ma|oppure|o|od)\s+',
  caseSensitive: false,
);

/// Il confine [m] di [text] è un «o», «od» o «oppure» fra due cose («OK
/// oppure KO») e non fra due azioni («…, oppure avvisami»): lì non finisce
/// una proposizione. Tagliare terrebbe la prima cosa sola, e il nome
/// direbbe il contrario dell'istruzione («Rispondi solo con: OK»).
bool _joinsAlternatives(String text, Match m) {
  final joint = m.group(0)!.replaceAll(RegExp(r'[\s,]'), '').toLowerCase();
  if (!const {'o', 'od', 'oppure'}.contains(joint)) return false;
  final next = RegExp(
    r"^[\p{L}'’]+",
    unicode: true,
  ).firstMatch(text.substring(m.end))?.group(0)?.toLowerCase();
  return next == null || !_commandVerbs.contains(next);
}

/// Una subordinata: la parola che la apre, tra due spazi.
final _subordinate = RegExp(
  r' (?:che|se|quando|dove|perché|quali|quale|cosa|come|chi|cui|mentre|'
  r'finché) ',
  caseSensitive: false,
);

/// Le parole con cui comincia un'apertura che non dice cosa fare: una
/// preposizione o una congiunzione che regge un tempo, un luogo o una
/// condizione («Per ogni progetto…», «Se la GPU è libera…», «Ogni
/// lunedì…»).
const _openingWords = {
  'per', 'in', 'su', 'a', 'ad', 'da', 'con', 'tra', 'fra', 'dopo', 'prima', //
  'durante', 'entro', 'ogni', 'se', 'quando', 'mentre', 'appena', 'finché',
  'nel', 'nella', 'nello', 'nei', 'negli', 'nelle', 'sul', 'sulla', 'sui',
  'sugli', 'sulle', 'al', 'alla', 'allo', 'ai', 'agli', 'alle', 'dal',
  'dalla', 'dai', 'dagli', 'dalle', 'tutti', 'tutte', 'ciascun', 'ciascuno',
  'ciascuna',
};

/// I verbi che in fondo a un nome tagliato aspettano ancora qualcosa:
/// ausiliari e servili («… quali hanno», «… che sono»).
const _auxiliaryVerbs = {
  'è', 'sono', 'era', 'erano', 'sia', 'siano', 'sarà', 'saranno', "c'è", //
  'c’è', 'ho', 'hai', 'ha', 'abbiamo', 'avete', 'hanno', 'aveva', 'avevano',
  'abbia', 'abbiano', 'può', 'possono', 'puoi', 'deve', 'devono', 'devi',
  'vuole', 'vogliono', 'vuoi', 'fa', 'fanno', 'sta', 'stanno', 'va', 'vanno',
  'serve', 'servono', 'devo', 'dobbiamo', 'posso', 'possiamo', 'voglio',
  'vogliamo', 'vorrei',
};

/// Gli infiniti più corti di cinque lettere, che la regola degli infiniti
/// ([_infinitiveOrGerund]) non guarda: «… ricordami di fare».
const _shortInfinitives = {'fare', 'dire', 'dare', 'bere'};

/// I comandi con cui comincia un'istruzione. In fondo a un nome tagliato
/// sono un verbo appeso («… e dimmi», «…, poi controlla»); in un'apertura
/// dicono che è già un'azione («In ogni progetto lancia i test»). Restano
/// fuori quelli che sono anche nomi o aggettivi comuni («sistema»,
/// «libera», «ferma», «copia», «prova», «carica»).
const _commandVerbs = {
  'guarda', 'controlla', 'verifica', 'cerca', 'trova', 'apri', 'leggi', //
  'scrivi', 'elenca', 'riassumi', 'lancia', 'esegui', 'aggiorna', 'prepara',
  'segnala', 'mostra', 'manda', 'invia', 'crea', 'fai', 'scarica', 'pulisci',
  'cancella', 'elimina', 'riavvia', 'avvia', 'salva', 'sposta', 'confronta',
  'analizza', 'calcola', 'conta', 'raccogli', 'rispondi', 'usa', 'misura',
  'correggi', 'aggiungi', 'rimuovi', 'installa', 'compila', 'pubblica',
  'ordina', 'filtra', 'sincronizza', 'archivia', 'svuota', 'chiudi',
  'aspetta', 'tieni', 'avvisa', 'ricorda', 'metti', 'togli', 'prendi',
  'dimmi', 'fammi', 'dammi', 'mandami', 'mostrami', 'scrivimi', 'avvisami',
  'ricordami', 'segnalami', 'dimmelo', 'fammelo', 'tienimi',
};

/// Un infinito («liberare», «aprire», anche con il pronome: «aprirlo») o un
/// gerundio («usando»).
final _infinitiveOrGerund = RegExp(
  r'(?:are|ere|ire|ando|endo)$'
  r'|(?:ar|er|ir|ando|endo)(?:lo|la|li|le|ne|ci|si|mi|ti|gli)$',
);

/// Le parole che finiscono come un infinito o un gerundio, e non lo sono.
const _looksLikeVerb = {
  'comando', 'mare', 'carattere', 'cantiere', 'tastiere', 'maniere', //
  'barriere', 'frontiere',
};

/// [word] in fondo a un nome tagliato è un verbo che aspetta ancora il suo
/// complemento.
bool _hangingVerb(String word) =>
    _auxiliaryVerbs.contains(word) ||
    _commandVerbs.contains(word) ||
    _shortInfinitives.contains(word) ||
    (word.length >= 5 &&
        !_looksLikeVerb.contains(word) &&
        _infinitiveOrGerund.hasMatch(word));

/// L'ultima parola di [text], minuscola, senza la punteggiatura intorno
/// (l'apostrofo di «dell'» resta: dice che l'articolo è appeso).
String _lastWord(String text) {
  final words = text.trim().split(' ');
  return words.last.toLowerCase().replaceAll(
    RegExp(r'^[«"(\[]+|[.,;:!?…»")\]]+$'),
    '',
  );
}

/// [phrase] finisce bene: non su una parola appesa né su un verbo appeso.
bool _endsWell(String phrase) {
  final text = phrase.replaceFirst(RegExp(r'[\s.,;:!?…\-–—(«\[]+$'), '').trim();
  if (text.isEmpty) return false;
  final last = _lastWord(text);
  final space = text.lastIndexOf(' ');
  final before = space < 0 ? '' : text.substring(0, space);
  return last.isNotEmpty && !_hangs(last, before) && !_hangingVerb(last);
}

/// [phrase] può fare da nome da sola: almeno due parole, e finisce bene.
bool _standsAlone(String phrase) =>
    phrase.trim().contains(' ') && _endsWell(phrase);

/// Dove finisce ogni proposizione di [text] (`end`) e dove comincia la
/// successiva (`next`); l'ultima finisce con il testo.
List<({int end, int next})> _clauseEnds(String text) => [
  for (final m in _clauseBoundary.allMatches(text))
    if (!_joinsAlternatives(text, m)) (end: m.start, next: m.end),
  (end: text.length, next: text.length),
];

/// Le parole di un orario: «ogni», «sera», «lunedì», «alle»… Un nome fatto
/// solo di queste (e di ore: «22», «9:30») dice quando, non cosa
/// ([_onlySaysWhen]).
const _whenWords = {
  'ogni', 'tutti', 'tutte', 'i', 'le', 'gli', 'il', 'la', 'l', 'giorno', //
  'giorni', 'mattina', 'mattine', 'mattino', 'pomeriggio', 'pomeriggi',
  'sera', 'sere', 'notte', 'notti', 'lunedì', 'lunedi', 'martedì', 'martedi',
  'mercoledì', 'mercoledi', 'giovedì', 'giovedi', 'venerdì', 'venerdi',
  'sabato', 'sabati', 'domenica', 'domeniche', 'weekend', 'fine',
  'settimana', 'settimane', 'mese', 'mesi', 'anno', 'ora', 'ore', 'minuto',
  'minuti', 'alle', 'all', 'a', 'al', 'ai', 'di', 'del', 'della', 'dei',
  'delle', 'da', 'dalle', 'e', 'mezza', 'mezzanotte', 'mezzogiorno',
  'presto', 'tardi', 'oggi', 'domani', 'stamattina', 'stasera', 'stanotte',
  'lavorativo', 'lavorativi', 'feriali', 'festivi', 'volta', 'volte', 'due',
  'tre', 'alba', 'tramonto', 'inizio', 'prossimo', 'prossima', 'in', 'punto',
};

/// [name] dice solo quando: «Ogni sera alle 22», «Domenica mattina»,
/// «Tutti i giorni alle 9:30».
bool _onlySaysWhen(String name) {
  final words = name
      .toLowerCase()
      .split(RegExp(r'[^\p{L}\p{N}:.]+', unicode: true))
      .where((w) => w.isNotEmpty)
      .toList();
  return words.isNotEmpty &&
      words.every(
        (w) =>
            _whenWords.contains(w) ||
            RegExp(r'^\d{1,2}(?:[:.]\d{2})?$').hasMatch(w),
      );
}

/// [text] dal suo primo comando in poi, accorciato come un nome se serve; null
/// se di comandi non ne ha. Per il nome che il taglio aveva ridotto al solo
/// quando: «Ogni lunedì alle 9 controlla gli aggiornamenti…» diventa
/// «Controlla gli aggiornamenti di sicurezza».
String? _fromCommand(String text) {
  for (final m in RegExp(r"[\p{L}'’]+", unicode: true).allMatches(text)) {
    if (m.start == 0 || !_commandVerbs.contains(m.group(0)!.toLowerCase())) {
      continue;
    }
    final main = text.substring(m.start);
    return main.length > AutomationDraft._suggestedNameMax
        ? _shortenedName(main)
        : main;
  }
  return null;
}

/// Le proposizioni intere di [text], dall'inizio: quante ne stanno nel nome
/// e finiscono bene ([_endsWell]); null se non ce n'è nemmeno una.
String? _wholeClauses(String text, List<({int end, int next})> clauses) {
  String? best;
  for (final clause in clauses) {
    if (clause.end > AutomationDraft._suggestedNameMax) break;
    final prefix = text.substring(0, clause.end);
    if (_endsWell(prefix)) best = prefix;
  }
  return best;
}

/// La proposizione [clause] è un'apertura che non dice cosa fare: comincia
/// con una delle [_openingWords] e non contiene un comando.
bool _isOpening(String clause) {
  final words = clause
      .toLowerCase()
      .split(RegExp(r"[^\p{L}\p{N}'’]+", unicode: true))
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.isEmpty || !_openingWords.contains(words.first)) return false;
  return !words.any(_commandVerbs.contains);
}

/// [text], più lungo del nome, accorciato dove finisce una proposizione.
///
/// Prima le proposizioni intere, quante ne stanno e purché l'ultima non
/// finisca su un verbo appeso («… e dimmi»). Un'apertura senza un'azione
/// («Per ogni progetto nel workspace, …», «Se la GPU è libera, …») non dice
/// cosa fa l'automazione: allora conta quello che viene dopo. Davanti a un
/// elenco i due punti chiudono il nome ([_beforeList]). Senza una
/// proposizione che stia intera, si taglia dentro la prima ([_cutInside]).
String _shortenedName(String text) {
  final clauses = _clauseEnds(text);
  final whole = _wholeClauses(text, clauses);
  if (whole == null) return _cutInside(text);
  if (clauses.length > 1 &&
      whole.length == clauses.first.end &&
      _isOpening(whole)) {
    final main = _shortenedName(text.substring(clauses.first.next));
    if (_endsWell(_tidied(main))) return main;
  }
  return _beforeList(whole, text) ?? whole;
}

/// [whole] fermato ai due punti quando dopo comincia un elenco che nel nome
/// non sta tutto («Controlla questi progetti: rete7, brainiac e …»); null
/// se i due punti non ci sono, se il testo sta tutto, o se prima dei due
/// punti la frase non sta in piedi da sola («Rispondi solo con: …»).
String? _beforeList(String whole, String text) {
  // I due punti di una proposizione, non quelli di «127.0.0.1:8080».
  final colon = whole.indexOf(RegExp(r':\s'));
  if (colon <= 0 || whole.length >= text.length) return null;
  final before = whole.substring(0, colon);
  return _standsAlone(before) ? before : null;
}

/// Le parole che, subito dopo «non … più» o «non … meno», dicono che lì la
/// frase era finita: un'altra preposizione («da quando…», «per colpa…»),
/// una congiunzione o una parola che apre un'altra proposizione. Il «di» e
/// le sue preposizioni articolate no: «più di 10», «meno del 20 %» sono un
/// confronto che continua.
const _afterFinishedMore = {
  'a', 'ad', 'da', 'in', 'con', 'su', 'per', 'tra', 'fra', 'al', 'allo', //
  'alla', 'ai', 'agli', 'alle', 'dal', 'dallo', 'dalla', 'dai', 'dagli',
  'dalle', 'nel', 'nello', 'nella', 'nei', 'negli', 'nelle', 'sul', 'sullo',
  'sulla', 'sui', 'sugli', 'sulle', 'col', 'coi', 'senza', 'verso', 'dopo',
  'prima', 'entro', 'oltre', 'durante', 'fino', 'e', 'ed', 'o', 'od', 'ma',
  'oppure', 'però', 'quindi', 'poi', 'anche', 'che', 'se', 'quando', 'dove',
  'perché', 'come', 'mentre', 'finché', 'appena',
};

/// [cut], tagliato dall'inizio di [text] per stare nel nome, finisce su un
/// «più» o un «meno» che [_hangs] tiene perché un «non» lo regge, ma nel
/// testo intero la frase andava avanti: dopo veniva un «di» («non sono più
/// di 10»), un articolo o una parola piena («non sono più rossi», «non ha
/// più spazio»), e il taglio l'ha portata via. Tenuto, «non sono più»
/// diceva il contrario dell'istruzione. Finita lo era solo dove dopo
/// veniva la fine, una punteggiatura o una delle [_afterFinishedMore]
/// («non parte più da quando…»). «Di più» chiude da sé.
bool _moreLeftOpen(String cut, String text) {
  final last = _lastWord(cut);
  if (last != 'più' && last != 'meno') return false;
  final space = cut.lastIndexOf(' ');
  if (space < 0 || _lastWord(cut.substring(0, space)) == 'di') return false;
  final next = RegExp(
    r"^\s*([\p{L}\p{N}'’]+)",
    unicode: true,
  ).firstMatch(text.substring(cut.length))?.group(1)?.toLowerCase();
  return next != null && !_afterFinishedMore.contains(next);
}

/// [text] tagliato dentro una proposizione che non sta nel nome: tra due
/// parole entro il limite; via le parole appese ([_tidied]), i verbi
/// rimasti senza complemento («… che sono», «… per liberare») e un «più» o
/// un «meno» rimasto senza il resto del suo confronto ([_moreLeftOpen]); e
/// se in fondo una subordinata è rimasta a metà («Controlla ogni mattina
/// che i backup»), quello che c'era prima di lei, quando sta in piedi da
/// solo («Controlla ogni mattina»). Se prima resterebbe un verbo nudo
/// («Dimmi»), la subordinata resta.
String _cutInside(String text) {
  const max = AutomationDraft._suggestedNameMax;
  var cut = text;
  if (cut.length > max) {
    final space = cut.lastIndexOf(' ', max);
    cut = cut.substring(0, space > 0 ? space : max);
  }
  cut = _tidied(cut);
  while (cut.contains(' ') &&
      (_hangingVerb(_lastWord(cut)) || _moreLeftOpen(cut, text))) {
    cut = _tidied(cut.substring(0, cut.lastIndexOf(' ')));
  }
  for (final opener in _subordinate.allMatches(cut).toList().reversed) {
    final before = cut.substring(0, opener.start);
    if (_standsAlone(before)) return before;
  }
  return cut;
}
