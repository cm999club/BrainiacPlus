import '../models/automation_enums.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'automation_run_state.dart';

/// La parola per l'esito di un'esecuzione.
///
/// Una consegna all'agente è «Affidata all'agente», non «Riuscita»: il
/// motore la registra nel momento in cui il compito entra in coda, e
/// chiamarla riuscita faceva sembrare verde anche un agente che poi falliva.
/// L'esito vero arriva dal compito in background.
String outcomeWord(AutomationRunOutcome outcome, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  return switch (outcome) {
    AutomationRunOutcome.handedOff => t.autoOutHandedOff,
    AutomationRunOutcome.queued => t.autoOutQueued,
    AutomationRunOutcome.running => t.autoOutRunning,
    AutomationRunOutcome.completed => t.autoOutCompleted,
    AutomationRunOutcome.failed => t.autoOutFailed,
    AutomationRunOutcome.needsInput => t.autoOutNeedsInput,
    AutomationRunOutcome.interrupted => t.autoOutInterrupted,
    AutomationRunOutcome.blocked => t.autoOutBlocked,
    AutomationRunOutcome.cancelled => t.autoOutCancelled,
  };
}

/// La parola per l'esecuzione [run], la stessa nella riga della lista
/// («Ultima: …», in minuscolo) e nello storico: le due non possono dire due
/// cose diverse della stessa esecuzione.
///
/// «Bloccata» dice chi l'ha bloccata: da sola si leggeva come il blocco
/// dell'autonomia, che è un'altra cosa. Una ferma a chiedere che la coda non
/// tiene più ([LastRun.fromMemory]), o che tiene ma non sa più riprendere
/// (dopo un riavvio, [LastRun.resumable]), non è «Serve te»: nessuno può
/// più risponderle, e la parola prometterebbe un «Riprendi» che non c'è.
String runWord(LastRun run, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  return switch (run.outcome) {
    AutomationRunOutcome.blocked => t.autoRunBlockedSafety,
    AutomationRunOutcome.needsInput when run.fromMemory || !run.resumable =>
      t.autoRunStoppedAsking,
    final outcome => outcomeWord(outcome, t),
  };
}

/// Un errore di esecuzione detto a chi deve rimediare.
class RunErrorExplanation {
  /// Cosa è successo e, quando si sa, cosa fare: una frase italiana con il
  /// punto.
  final String sentence;

  /// True quando il rimedio è scrivere l'istruzione: lo storico offre
  /// «Correggi», che apre l'editor su «Cosa deve fare».
  final bool fixInstruction;

  /// Il testo com'è arrivato, per «Dettagli tecnici»: la traduzione non deve
  /// mai far sparire l'unica cosa che dice davvero perché.
  final String technical;

  const RunErrorExplanation({
    required this.sentence,
    required this.fixInstruction,
    required this.technical,
  });
}

/// Traduce l'errore di un'esecuzione in una frase italiana con il rimedio.
///
/// Riconoscere un errore dal testo è fragile, quindi lo si fa in un posto
/// solo e contro le frasi che questa base di codice produce davvero: il
/// motore delle automazioni, la coda degli agenti in background e il suo
/// controllo di sicurezza. Quello che non riconosce lo riporta com'è, senza
/// il nome della classe d'eccezione davanti e senza la maiuscola, perché
/// continua la frase («Non è riuscita: il backend non risponde.»); quello
/// che riconosce come inglese ([_readsAsEnglish]) non lo riporta, e lo
/// dice. Il testo com'è arrivato resta in [RunErrorExplanation.technical].
RunErrorExplanation explainRunError(String raw, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  final technical = raw.trim();
  final message = withoutExceptionNames(technical);
  final lower = message.toLowerCase();

  RunErrorExplanation said(String sentence, {bool fixInstruction = false}) =>
      RunErrorExplanation(
        sentence: sentence,
        fixInstruction: fixInstruction,
        technical: technical,
      );

  // Prima il controllo di sicurezza: il suo resoconto elenca più motivi, e
  // nessuno va scambiato per un altro caso.
  if (_safetyMarkers.any(lower.contains)) {
    return said(t.autoErrSafety(_safetyReason(message, t)));
  }
  // Il vecchio motore lo diceva in inglese («API execution not yet
  // implemented for Facebook»): è lo stesso caso, con lo stesso rimedio.
  if (_missingInstruction.hasMatch(lower) || _notImplemented.hasMatch(lower)) {
    return said(t.autoErrNoInstruction, fixInstruction: true);
  }
  // La modalità (App, Browser) conta solo per chi non ha un'istruzione:
  // con un'istruzione l'esegue l'agente, su qualunque sistema. Il rimedio
  // quindi è sempre lo stesso.
  if (_modeUnsupported(message, t) case final sentence?) {
    return said(sentence, fixInstruction: true);
  }
  if (_unreachable.any(lower.contains)) {
    return said(t.autoErrEngineDown);
  }
  if (_agentMissing.hasMatch(lower)) {
    return said(t.autoErrAgentMissing);
  }
  // Un guasto del database si dice come lo dice il database: mai
  // «DatabaseException(…)» con la sua query.
  if (isDatabaseError(technical)) {
    return said(
      t.autoErrFailedBecause('${explainDatabaseError(technical, t).reason}.'),
    );
  }
  final firstLine = message
      .split('\n')
      .map((line) => line.trim())
      .firstWhere((line) => line.isNotEmpty, orElse: () => '');
  if (firstLine.isEmpty) return said(t.autoErrUnknown);
  if (_readsAsEnglish(firstLine)) {
    return said(t.autoErrUntranslatable);
  }
  return said(t.autoErrFailedBecause(_withPeriod(_continuing(firstLine))));
}

/// I prefissi con cui Dart stampa un'eccezione: «UnimplementedError: »,
/// «RangeError (index): », «Bad state: », «Unsupported operation: »,
/// «Exception: », «ClientException with »… Sono il nome di una classe, non
/// un motivo. Tra parentesi c'è il nome dell'argomento; dopo «after» la
/// durata di un TimeoutException.
final _typeNames = [
  RegExp(
    r'^(?:[A-Z]\w*)?(?:Error|Exception)(?: \([^)]*\))?(?: after [\d:.]+)?'
    r'(?::\s*|\s+with\s+|$)',
  ),
  RegExp(r'^Bad state:\s*'),
  RegExp(r'^Unsupported operation:\s*'),
  RegExp(r'^Invalid argument(?:\(s\))?(?: \([^)]*\))?(?::\s*|$)'),
];

/// Un'eccezione che si stampa tra parentesi, tutta: «FooException(il
/// messaggio)». Quella di sqflite non arriva qui: è un guasto del database
/// ([isDatabaseError]), e si dice a parole.
final _wrapped = RegExp(
  r'^([A-Z]\w*(?:Exception|Error))\((.*)\)$',
  dotAll: true,
);

/// Il nome di una classe in mezzo al testo, con i suoi due punti: «(Socket
/// Exception: Connection refused)», «SqliteException(1): …».
final _innerTypeName = RegExp(
  r'\b[A-Z]\w*(?:Exception|Error)\b(?:\(\d+\))?(?::\s*|\s+with\s+)',
);

/// Come Dart stampa un oggetto senza `toString`: «Instance of '_Foo'».
final _instanceOf = RegExp(r"Instance of '[^']*'");

/// [text] senza i nomi delle classi con cui Dart e i plugin stampano
/// un'eccezione: i prefissi («Bad state: », «Exception: Bad state: »,
/// «RangeError (index): »), gli involucri («FooException(il messaggio)»,
/// «PlatformException(codice, messaggio, null, null)», di cui resta il
/// messaggio), i nomi rimasti in mezzo e gli «Instance of '…'». Il
/// messaggio resta com'è, nella sua lingua: tradurlo è di [explainRunError].
///
/// La usa anche `failureReason` del motore, per il motivo che resta nello
/// storico. Vuota se dell'errore non resta niente da leggere.
String withoutExceptionNames(String text) {
  var rest = text.trim();
  var changed = true;
  // «Exception: Bad state: …» ne ha più d'uno, e un involucro può averne
  // dentro un altro.
  while (changed) {
    changed = false;
    for (final prefix in _typeNames) {
      final stripped = rest.replaceFirst(prefix, '').trim();
      if (stripped != rest) {
        rest = stripped;
        changed = true;
      }
    }
    if (_wrapped.firstMatch(rest) case final m?) {
      rest = _wrappedMessage(m.group(1)!, m.group(2)!).trim();
      changed = true;
    }
  }
  return rest
      .replaceAll(_innerTypeName, '')
      .replaceAll(_instanceOf, '')
      .replaceFirst(RegExp(r'[\s:;,]+$'), '')
      .trim();
}

/// Il messaggio dentro l'involucro [inner] di un'eccezione [type]. Quella
/// dei plugin di Flutter ha quattro campi, «codice, messaggio, dettagli,
/// traccia»: il messaggio, o il codice se manca. Le altre lo hanno intero.
String _wrappedMessage(String type, String inner) {
  if (type != 'PlatformException') return inner;
  final fields = inner.split(', ');
  final message = fields.length > 1 ? fields[1].trim() : '';
  return message.isNotEmpty && message != 'null' ? message : fields[0];
}

/// Le frasi del vecchio motore, in inglese, quando un'automazione non
/// aveva niente da eseguire: «API execution not yet implemented for
/// Facebook», «Browser automation not yet implemented for Custom», «Action
/// type searchFlights not implemented».
final _notImplemented = RegExp(
  r'\b(?:api|browser|app) (?:automation|execution) not (?:yet )?implemented'
  r'|\baction type \S+ not implemented',
);

/// Le parole da cui un messaggio si riconosce come inglese: quelle che
/// l'italiano non ha. Le ambigue («in», «no», «file», «server», «timeout»,
/// «data», «state», «error») non contano, e nemmeno i prestiti che i
/// messaggi italiani usano («socket», «handshake», «overflow», «gateway»,
/// «stack», «client»): una parola sola dell'elenco, senza italiane, basta a
/// dire inglese, e «Socket chiuso» diventerebbe «non so tradurre». In fondo
/// quelle degli errori che la coda salva con `e.toString()` («No element»,
/// «Queue closed», «Connection closed while receiving data, uri = …») e
/// degli errori HTTP più comuni («Internal Server Error», «Service
/// Unavailable», «Bad Gateway», «Too many requests», «context length
/// exceeded»).
const _englishWords = {
  'the', 'of', 'to', 'is', 'are', 'was', 'were', 'be', 'been', 'not', //
  'for', 'with', 'from', 'and', 'or', 'this', 'that', 'it', 'its', 'has',
  'have', 'had', 'cannot', 'could', 'failed', 'unable', 'invalid',
  'required', 'missing', 'found', 'implemented', 'supported', 'available',
  'completed', 'refused', 'denied', 'yet', 'does', 'did', 'should', 'must',
  'will', 'would', 'unexpected', 'unknown', 'expected', 'while', 'when',
  'after', 'before', 'such', 'any', 'only', 'on', 'at', 'by', 'an', 'as',
  'if', 'into', 'which', 'what', 'you', 'your', 'called', 'method',
  'element', 'queue', 'closed', 'connection', 'receiving', 'received',
  'response', 'request', 'reset', 'broken', 'empty', 'peer', 'uri',
  'internal', 'unavailable', 'bad', 'too', 'many', 'requests', 'exceeded',
};

/// Le parole che dicono «italiano».
const _italianWords = {
  'il', 'lo', 'la', 'gli', 'le', 'un', 'una', 'uno', 'di', 'del', 'della', //
  'dei', 'degli', 'delle', 'che', 'non', 'è', 'e', 'per', 'con', 'su', 'da',
  'nel', 'nella', 'ha', 'hanno', 'sono', 'si', 'ci', 'questo', 'questa',
  'al', 'alla', 'dal', 'dalla', 'sul', 'sulla', 'come', 'quando', 'perché',
  'più', 'anche', 'ancora', 'già', 'cosa', 'manca', 'era',
};

/// Il testo [line] si riconosce come inglese: almeno due parole di
/// [_englishWords], e più di quelle italiane; o almeno una, e nessuna
/// italiana. Una frase italiana con dentro un errore HTTP resta italiana, e
/// una parola di nessuna lingua («boom», «timeout», «Gemma») si riporta
/// com'è. Riconosce solo le parole che conosce: «Stack Overflow» o «Socket
/// timeout», fatte di prestiti, passano come sono.
///
/// La parola inglese sola, senza italiane, è degli errori che la coda salva
/// con `e.toString()`: «No element» diventava «Non è riuscita: no
/// element.», in inglese nella frase rossa.
///
/// Conta prima come comincia, fino ai primi due punti: «Il comando git è
/// fallito: fatal: not a git repository (or any of …)» è una frase
/// italiana che riporta l'uscita inglese di un comando. Contata intera,
/// l'uscita aveva più parole, e il motivo vero spariva nei dettagli.
bool _readsAsEnglish(String line) {
  final colon = line.indexOf(': ');
  if (colon > 0) {
    final (:english, :italian) = _languageWords(line.substring(0, colon));
    if (italian >= 2 && italian > english) return false;
  }
  final (:english, :italian) = _languageWords(line);
  return (english >= 2 && english > italian) || (english >= 1 && italian == 0);
}

/// Quante parole di [text] sono solo inglesi e quante italiane.
({int english, int italian}) _languageWords(String text) {
  var english = 0;
  var italian = 0;
  for (final word in text.toLowerCase().split(
    RegExp(r"[^\p{L}']+", unicode: true),
  )) {
    if (_englishWords.contains(word)) english++;
    if (_italianWords.contains(word)) italian++;
  }
  return (english: english, italian: italian);
}

/// I nomi che restano con la maiuscola anche in mezzo a una frase: i
/// programmi e i sistemi che i messaggi dell'app nominano, e quelli che
/// girano su questa macchina (i sistemi, i modelli, gli strumenti).
const _properNames = {
  'Ollama', 'Linux', 'Android', 'Windows', 'Flutter', 'Dart', 'Docker', //
  'Python', 'Qwen', 'Rust', 'Java', 'Facebook', 'Instagram', 'Google',
  'Chrome', 'Firefox', 'Telegram', 'Grafana', 'Prometheus', 'Obsidian',
  'Ubuntu', 'Debian', 'Fedora', 'Arch', 'Wayland', 'Brainiac', 'Gemma',
  'Llama', 'Mistral', 'Gemini', 'Claude', 'Whisper', 'Piper', 'Orca', 'Git',
  'Go', 'Node', 'Kotlin', 'Swift', 'Gradle', 'Xcode', 'Apple', 'Chromium',
  'Slack', 'Discord', 'Gmail', 'Supabase', 'Postgres', 'Redis', 'Nginx',
  'Vulkan', 'Steam', 'Blender', 'Krita', 'Inkscape', 'Notion', 'Spotify',
  'Signal', 'Reddit', 'Figma', 'Firebase', 'Vercel',
};

/// [text] che continua una frase dopo i due punti: la prima parola senza
/// maiuscola, tranne le sigle («API», «HTTP»), le parole con una maiuscola
/// dentro («BrainiacPlus») e i nomi propri ([_properNames]).
String _continuing(String text) {
  final first = RegExp(r'^[^\s:;,.!?]+').firstMatch(text)?.group(0) ?? '';
  if (first.isEmpty) return text;
  final head = first[0];
  if (head == head.toLowerCase()) return text;
  final rest = first.substring(1);
  // Una sigla o un nome scritto a gobbe: una maiuscola dopo la prima, o una
  // cifra («X11»).
  if (rest != rest.toLowerCase() || rest.contains(RegExp(r'\d'))) {
    return text;
  }
  if (_properNames.contains(first.replaceAll(RegExp(r"['’].*$"), ''))) {
    return text;
  }
  return '${head.toLowerCase()}${text.substring(1)}';
}

/// Le frasi del motore quando un'automazione non ha un'istruzione: le tre
/// «Nessun …» di oggi, che nominano `config["prompt"]`, e le parole con cui
/// il motore lo dirà in italiano.
final _missingInstruction = RegExp(
  r'nessun esecutore'
  r'|nessuna azione browser'
  r'|nessuna automazione app'
  r'''|config\[["']prompt["']\]'''
  r"|manca (?:l['’]|un['’]|una )?istruzione"
  r'|istruzione mancante'
  r"|senza (?:un['’]|alcuna )?istruzione"
  r'|nessuna istruzione'
  r'|niente da eseguire',
);

/// «App automation not supported on Linux» (il motore di oggi) o «Su Linux
/// non so automatizzare le app» (come lo dirà): detto in italiano, con il
/// rimedio.
String? _modeUnsupported(String message, AppLocalizations t) {
  final english = RegExp(
    r'(browser|app) automation not supported on (\S+)',
    caseSensitive: false,
  ).firstMatch(message);
  final italian = RegExp(
    r'su (\S+) non so automatizzare (il browser|le app)',
    caseSensitive: false,
  ).firstMatch(message);
  final String platform;
  final bool browser;
  if (english != null) {
    platform = english.group(2)!;
    browser = english.group(1)!.toLowerCase() == 'browser';
  } else if (italian != null) {
    platform = italian.group(1)!;
    browser = italian.group(2)!.toLowerCase() == 'il browser';
  } else {
    return null;
  }
  return t.autoErrMode(
    platform,
    browser ? t.autoErrModeBrowser : t.autoErrModeApps,
  );
}

/// Il motore AI che non risponde, con le frasi che la coda e i client
/// producono (le stesse che `run_verdict.dart` riconosce).
const _unreachable = [
  'local llm server',
  'llm server not available',
  'connection refused',
  'failed host lookup',
  'non raggiungibile',
];

/// Il motore senza la coda degli agenti (fuori dalla dashboard).
final _agentMissing = RegExp(
  r'agente (?:in background )?non (?:è|era) disponibile',
);

/// Il resoconto del controllo di sicurezza («Agent Pipeline Report — 1
/// blocker(s)»), un suo pezzo — anche solo un motivo di `SafetyAgent` — o
/// una frase che lo nomina.
const _safetyMarkers = [
  'agent pipeline report',
  'blocker(s)',
  '**blockers',
  'locked file referenced',
  'potential secret/credential file',
  'dangerous operation requested',
  'dangerous shell pattern',
  'controllo di sicurezza',
];

/// Il primo motivo del blocco, in italiano. I motivi noti sono quelli di
/// `SafetyAgent`; uno sconosciuto si riporta com'è.
String _safetyReason(String message, AppLocalizations t) {
  final quoted = RegExp(
    r'(Locked file referenced|Potential secret/credential file|'
    r'Dangerous operation requested|Dangerous shell pattern in code): '
    r'"([^"]+)"',
  ).firstMatch(message);
  if (quoted != null) {
    final what = quoted.group(2)!;
    return switch (quoted.group(1)!) {
      'Locked file referenced' => t.autoSafeLocked(what),
      'Potential secret/credential file' => t.autoSafeSecret(what),
      _ => t.autoSafeDanger(what),
    };
  }
  for (final line in message.split('\n')) {
    final text = line.trim();
    if (text.startsWith('•')) {
      return _withoutFinalPunctuation(text.substring(1).trim());
    }
  }
  // Una frase già in italiano («Bloccata dal controllo di sicurezza: …»):
  // il motivo è quello che viene dopo i due punti.
  final after = RegExp(
    r'controllo di sicurezza[^:\n]*:\s*([^\n]+)',
    caseSensitive: false,
  ).firstMatch(message)?.group(1);
  final reason = after == null ? '' : _withoutFinalPunctuation(after.trim());
  return reason.isNotEmpty ? reason : t.autoSafePermission;
}

String _withPeriod(String text) {
  final trimmed = text.replaceFirst(RegExp(r'[\s:;,]+$'), '');
  return RegExp(r'[.!?…]$').hasMatch(trimmed) ? trimmed : '$trimmed.';
}

/// Un guasto del database delle automazioni detto a chi usa l'app: il
/// motivo in italiano, e l'errore com'è arrivato per «Dettagli tecnici».
///
/// Lo danno [explainDatabaseError] e, per lo storico, `historyReadFailure`.
/// Dentro `AutomationState.loadError` dice perché la lista non si legge.
class DatabaseErrorExplanation {
  const DatabaseErrorExplanation({
    required this.reason,
    required this.technical,
  });

  /// Il motivo, minuscolo e senza punto, da mettere dopo i due punti: «Non
  /// riesco a leggere le automazioni: il database è chiuso.», «Non sono
  /// riuscito a salvare: il database è occupato da un altro processo.».
  final String reason;

  /// L'errore com'è arrivato, intero; vuoto se non diceva niente. Mai da
  /// mostrare al posto di [reason]: è scritto per chi programma.
  final String technical;

  /// Il motivo da solo, come frase: «Il database è chiuso.».
  String get sentence =>
      reason.isEmpty ? '' : '${reason[0].toUpperCase()}${reason.substring(1)}.';

  @override
  bool operator ==(Object other) =>
      other is DatabaseErrorExplanation &&
      other.reason == reason &&
      other.technical == technical;

  @override
  int get hashCode => Object.hash(reason, technical);

  @override
  String toString() => 'DatabaseErrorExplanation($reason)';
}

/// Un guasto del database delle automazioni detto in italiano: l'unica
/// traduzione per la lista che non si legge, lo storico che non si legge e
/// il salvataggio che il database rifiuta.
///
/// Due cause si riconoscono e si dicono a parole: un altro processo che
/// tiene il database (SQLITE_BUSY, SQLITE_LOCKED: «il database è occupato
/// da un altro processo») e il database già chiuso («il database è
/// chiuso»). Tutto il resto è «il database delle automazioni ha dato un
/// errore»: chi la chiama sa già che l'errore viene dal database, anche
/// quando non lo dice ([isDatabaseError] serve a chi non lo sa).
///
/// [error] è l'eccezione o il suo testo. Si riconosce dal testo, come fa
/// sqflite stesso (`isDatabaseClosedError` cerca «database_closed» nel
/// messaggio): così vale anche per un errore avvolto in un'altra eccezione,
/// per il testo che `failureReason` lascia intero nel log o nello stato,
/// per le frasi di questa funzione (si rileggono uguali), e il servizio
/// resta Dart puro.
DatabaseErrorExplanation explainDatabaseError(
  Object error, [
  AppLocalizations? l10n,
]) {
  final t = l10n ?? italianL10n;
  final technical = error.toString().trim();
  final text = technical.toLowerCase();
  final String reason;
  if (_busy.any(text.contains)) {
    reason = t.autoDbBusy;
  } else if (_closed.any(text.contains)) {
    reason = t.autoDbClosed;
  } else {
    reason = t.autoDbOther;
  }
  return DatabaseErrorExplanation(reason: reason, technical: technical);
}

/// Se il testo di [error] è quello di un guasto del database: un'eccezione
/// di sqflite o di SQLite, o una frase di [explainDatabaseError].
///
/// Si riconoscono le eccezioni e le frasi del database, non le parole:
/// «sqflite» o «sqlite_» in un testo qualunque — un percorso
/// («…/sqflite_demo/…»), un errore dell'agente sul progetto dell'utente —
/// facevano dire «il database delle automazioni ha dato un errore» di cose
/// che col database delle automazioni non c'entravano. «already been
/// closed» da sola non basta: lo dice anche chi chiude uno stream. Deve
/// parlare di un database.
bool isDatabaseError(Object error) {
  final text = error.toString().toLowerCase();
  return _databaseMarkers.any(text.contains) ||
      _otherDatabaseReasons.any(text.contains) ||
      (text.contains('database') &&
          (_busy.any(text.contains) || _closed.any(text.contains)));
}

/// Le frasi di SQLite quando un'altra connessione tiene il database
/// (SQLITE_BUSY, codice 5; SQLITE_LOCKED, codice 6), e la nostra.
final _busy = [
  'sqlite_busy',
  'sqlite_locked',
  'database is locked',
  'database table is locked',
  'il database è occupato',
  ..._inEveryLanguage((t) => t.autoDbBusy),
];

/// Quelle di sqflite per un database già chiuso, e la nostra.
final _closed = [
  'database_closed',
  'already been closed',
  'il database è chiuso',
  ..._inEveryLanguage((t) => t.autoDbClosed),
];

/// I nomi con cui sqflite e SQLite si presentano in un errore: le loro
/// eccezioni, e il canale del plugin, che manca quando il database non si
/// apre. I codici di SQLite («sqlite_error», «SQLITE_CONSTRAINT») arrivano
/// sempre dentro una di quelle eccezioni: da soli, come «sqflite», possono
/// essere il nome di qualunque cosa.
const _databaseMarkers = [
  'databaseexception',
  'sqfliteffiexception',
  'sqliteexception',
  'com.tekartik.sqflite',
];

/// Our own sentences, in every language the app speaks: a reason said in
/// English is read back as a database error like the Italian one.
final _otherDatabaseReasons = _inEveryLanguage((t) => t.autoDbOther);

List<String> _inEveryLanguage(String Function(AppLocalizations t) words) => [
  for (final locale in AppLocalizations.supportedLocales)
    words(lookupAppLocalizations(locale)).toLowerCase(),
];

String _withoutFinalPunctuation(String text) =>
    text.replaceFirst(RegExp(r'[\s.:;,]+$'), '');

/// La categoria in italiano. Il nome inglese resta nell'enum, perché lo
/// leggono i test e gli strumenti; l'interfaccia usa questa tabella.
String categoryLabel(AutomationCategory category, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  return switch (category) {
    AutomationCategory.socialMedia => t.autoCatSocial,
    AutomationCategory.productivity => t.autoCatProductivity,
    AutomationCategory.communication => t.autoCatCommunication,
    AutomationCategory.dataSync => t.autoCatData,
    AutomationCategory.monitoring => t.autoCatMonitoring,
    AutomationCategory.reporting => t.autoCatReporting,
    AutomationCategory.marketing => t.autoCatMarketing,
    AutomationCategory.development => t.autoCatDevelopment,
    AutomationCategory.custom => t.autoCatOther,
  };
}
