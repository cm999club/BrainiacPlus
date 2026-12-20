import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../../../core/utils/relative_future.dart';
import '../../../core/utils/relative_time.dart';
import '../../ai_assistant/knowledge/agent_run_info.dart';
import '../../ai_assistant/models/background_task.dart';
import '../models/automation.dart';
import 'automation_labels.dart';
import 'automation_run_facts.dart';
import 'automation_run_state.dart';

/// Quante esecuzioni mostra lo storico, le più recenti: le stesse che legge
/// dal database (`AutomationController.logsFor`).
const kHistoryLimit = 20;

/// Le esecuzioni di [automationId] che lo storico mostra, dalla più
/// recente: quelle lette dal database ([stored]) e quelle in memoria
/// ([inMemory]), una volta sola per id.
///
/// Le due liste si sovrappongono. Il database ha le esecuzioni scritte, la
/// memoria quelle lette all'avvio e quelle appena registrate, che su disco
/// possono non esserci ancora. Per lo stesso id vince la memoria: il
/// controller scrive lì per prima. A pari ora di partenza viene prima
/// l'ultima arrivata, come in `latestLogOf`. L'ordine si fa qui e non ci si
/// fida di quello del database: la memoria non ne ha uno.
List<AutomationLog> historyLogs(
  String automationId, {
  required Iterable<AutomationLog> stored,
  required Iterable<AutomationLog> inMemory,
  int limit = kHistoryLimit,
}) {
  final byId = <String, AutomationLog>{};
  final arrival = <String, int>{};
  var n = 0;
  for (final log in [...stored, ...inMemory]) {
    if (log.automationId != automationId) continue;
    byId[log.id] = log;
    arrival[log.id] = n++;
  }
  final logs = byId.values.toList()
    ..sort((a, b) {
      final at = b.startTime.compareTo(a.startTime);
      return at != 0 ? at : arrival[b.id]!.compareTo(arrival[a.id]!);
    });
  return logs.take(limit).toList();
}

/// Quante esecuzioni di ogni automazione restano in memoria
/// (`AutomationState.logs`): quante ne chiede lo storico a [historyLogs],
/// cioè le [kHistoryLimit] che mostra più una.
///
/// Quella in più serve all'indicatore «Mostro le ultime 20 esecuzioni.»:
/// lo storico legge il disco una volta sola, all'apertura, e le esecuzioni
/// arrivate dopo le vede solo qui. Aperto su un'automazione mai eseguita,
/// dopo 21 esecuzioni dal vivo sa che ce ne sono di più solo se in memoria
/// ne restano 21: con 20 l'indicatore spariva.
const kLogsKeptInMemory = kHistoryLimit + 1;

/// [logs] con al più [limit] esecuzioni per automazione: le più recenti
/// per ora di partenza e, a parità, le ultime arrivate, come sceglie
/// `latestLogOf`. Le altre automazioni non si toccano, e l'ordine della
/// lista resta quello di [logs].
///
/// È il tetto dei log in memoria (`AutomationState.logs`). Senza, ogni
/// esecuzione ne aggiungeva uno fino alla rilettura: con un cron ogni
/// minuto 1.440 al giorno, che `latestLogOf` scorre tutti a ogni riga e a
/// ogni guardia di «Esegui ora». Di più non serve a nessuno: lo storico ne
/// mostra le ultime [kHistoryLimit] (spec
/// `2026-11-03-automations-redesign-design.md`, «Le ultime 20») e ne chiede
/// una in più per sapere se ce ne sono altre ([kLogsKeptInMemory]), unite a
/// quelle lette dal disco; la riga e i toast guardano solo l'ultima. Il
/// disco le tiene tutte.
List<AutomationLog> capLogsPerAutomation(
  List<AutomationLog> logs, {
  int limit = kLogsKeptInMemory,
}) {
  final positions = <String, List<int>>{};
  for (var i = 0; i < logs.length; i++) {
    (positions[logs[i].automationId] ??= []).add(i);
  }
  final dropped = <int>{};
  for (final group in positions.values) {
    if (group.length <= limit) continue;
    // Dalla più recente; a pari ora prima l'ultima arrivata.
    group.sort((a, b) {
      final at = logs[b].startTime.compareTo(logs[a].startTime);
      return at != 0 ? at : b.compareTo(a);
    });
    dropped.addAll(group.skip(limit));
  }
  if (dropped.isEmpty) return [...logs];
  return [
    for (var i = 0; i < logs.length; i++)
      if (!dropped.contains(i)) logs[i],
  ];
}

/// Perché lo storico non si legge: detto in italiano, con il testo com'è
/// arrivato per «Dettagli tecnici».
///
/// Prima la frase finiva con il messaggio dell'eccezione, e sqflite lo
/// scrive per chi programma: «DatabaseException(database is locked (code 5
/// SQLITE_BUSY))», oppure il nome della classe, il codice e tutta la query.
/// Ora le due cause che si riconoscono si dicono a parole, il resto con
/// una frase sola, e il testo intero resta a un clic.
class HistoryReadFailure {
  const HistoryReadFailure({required this.reason, required this.technical});

  /// «il database è chiuso»: quello che viene dopo «Non riesco a leggere lo
  /// storico:».
  final String reason;

  /// L'errore com'è arrivato, intero; vuoto se non diceva niente.
  final String technical;

  /// «Non riesco a leggere lo storico: il database è chiuso.»
  String get sentence => italianL10n.histReadFailed(reason);

  /// [sentence] in [t].
  String sentenceIn(AppLocalizations t) => t.histReadFailed(reason);
}

/// [HistoryReadFailure] per l'errore [error] di una lettura dello storico.
///
/// La traduzione è quella di tutti i guasti del database
/// (`explainDatabaseError`, in automation_labels.dart): la lista che non si
/// legge, lo storico e il salvataggio dicono lo stesso motivo con le stesse
/// parole.
HistoryReadFailure historyReadFailure(Object error, [AppLocalizations? l10n]) {
  final explained = explainDatabaseError(error, l10n);
  return HistoryReadFailure(
    reason: explained.reason,
    technical: explained.technical,
  );
}

/// Dove porta «Apri l'esecuzione».
enum RunTarget {
  /// Il pannello degli agenti in background: il compito è in coda, in
  /// corso o fermo a chiedere (lì si riprende), oppure è finito ma la
  /// memoria non l'ha registrato.
  agentsPanel,

  /// Il dettaglio dell'esecuzione nella memoria degli agenti (il grafo
  /// della conoscenza): il compito vi è registrato con il suo stesso id.
  runDetail,
}

/// Un'esecuzione dello storico, pronta da dire: la parola, la frase che
/// spiega, la durata quando è vera, dove portarla.
///
/// Prima l'esito era lo stato del log, e per un'istruzione affidata
/// all'agente il log dice «completata» nel momento in cui il compito entra
/// in coda: lo storico chiamava «Riuscita» un lavoro che l'agente non aveva
/// ancora cominciato, con una durata di «0s». Ora l'esito vero viene dal
/// compito in background ([task]), letto dalla coda per l'id che il log
/// conserva.
///
/// La coda però tiene solo gli ultimi cinquanta compiti finiti: uscito il
/// compito, lo storico di un'automazione oraria diventava in un giorno o
/// due un muro di «Affidata all'agente». Allora l'esito si legge dalla
/// memoria degli agenti ([memory]), dove la coda registra ogni compito che
/// finisce con lo stesso id; solo senza nessuno dei due resta «Affidata
/// all'agente», che è tutto quello che si sa.
class HistoryRun {
  HistoryRun._(this.log, this.last, this.task, this.memory, this.l10n);

  /// The language of [word] and [sentence]; Italian when null.
  final AppLocalizations? l10n;

  AppLocalizations get _t => l10n ?? italianL10n;

  /// [task] è il compito in background con l'id che [log] conserva, se la
  /// coda lo tiene ancora; [memory] è lo stesso compito come l'ha
  /// registrato la memoria degli agenti, se l'ha registrato.
  ///
  /// L'esito viene da `lastRunOf`, la stessa funzione della riga della
  /// lista, e la parola da `runWord`, la stessa della riga: le due non
  /// possono dire due cose diverse della stessa esecuzione. [resumable] è
  /// quello di `lastRunOf`: se la coda sa riprendere [task], fermo a
  /// chiedere.
  factory HistoryRun.of(
    AutomationLog log, {
    BackgroundTask? task,
    AgentRunInfo? memory,
    bool resumable = true,
    AppLocalizations? l10n,
  }) => HistoryRun._(
    log,
    lastRunOf(log, task: task, memory: memory, resumable: resumable),
    task,
    memory,
    l10n,
  );

  final AutomationLog log;
  final LastRun last;
  final BackgroundTask? task;

  /// Il compito come lo ricorda la memoria degli agenti, se l'ha registrato.
  final AgentRunInfo? memory;

  /// L'esito viene dalla memoria: la coda non tiene più il compito
  /// ([LastRun.fromMemory], quello che legge anche la riga).
  bool get fromMemory => last.fromMemory;

  String get id => log.id;
  AutomationRunOutcome get outcome => last.outcome;
  DateTime get at => last.at;

  /// La memoria degli agenti ha registrato il compito: c'è un dettaglio da
  /// aprire.
  bool get recorded => memory != null;

  /// Il compito in background a cui l'esecuzione ha consegnato
  /// l'istruzione; null se si è fermata prima.
  String? get taskId => agentTaskIdOf(log);

  /// L'istruzione consegnata, come il motore l'ha scritta nel risultato.
  String? get sentPrompt {
    final prompt = log.result?['prompt'];
    if (prompt is! String) return null;
    final sent = prompt.trim();
    return sent.isEmpty ? null : sent;
  }

  /// La parola dell'esito, la stessa della riga della lista (`runWord`):
  /// «Bloccata dal controllo di sicurezza», e «Fermata a chiedere» per una
  /// ferma a chiedere che la coda non tiene più.
  String get word => runWord(last, _t);

  /// Può ancora cambiare mentre lo storico è aperto: in coda, al lavoro, o
  /// ferma a chiedere finché la coda la tiene e la sa riprendere (lì si
  /// riprende).
  bool get mayChange => last.mayChange;

  /// Cosa è successo e, quando c'è, cosa fare: una frase con il punto, o
  /// null quando la parola basta.
  String? get sentence => switch (outcome) {
    AutomationRunOutcome.handedOff =>
      // Con un posto dove guardare lo dice il pulsante; senza, la riga
      // dice perché non c'è.
      target == null ? _t.histHandedOffLost : null,
    AutomationRunOutcome.queued => _t.histQueued,
    AutomationRunOutcome.running => _working,
    AutomationRunOutcome.completed => null,
    AutomationRunOutcome.failed => _explained.sentence,
    // Il rimedio di una che non si riprende più è «Esegui ora»: la rifà da
    // capo dentro il suo storico e la sua guardia di chi è già al lavoro, e
    // può fermarsi a chiedere di nuovo. Dopo un riavvio il pannello offre
    // solo «Ricomincia», che fa un compito nuovo che l'automazione non vede:
    // lo storico restava fermo a questa, e il cron o «Esegui ora» potevano
    // metterne in coda un altro sull'unica GPU.
    AutomationRunOutcome.needsInput =>
      fromMemory
          ? _t.histAskGone
          : !last.resumable
          ? _t.histAskNotResumable
          : _t.histAsk,
    AutomationRunOutcome.interrupted => _t.histInterrupted,
    AutomationRunOutcome.blocked => _blockedMotive,
    AutomationRunOutcome.cancelled => _cancelled,
  };

  /// [sentence], senza il rimedio quando non c'è più niente da rimediare.
  ///
  /// Una fallita perché mancava l'istruzione diceva «scrivi cosa deve fare»
  /// anche dopo che l'istruzione era stata scritta: un ordine per una cosa
  /// già fatta. Con l'istruzione al suo posto ([instructionMissing] falso)
  /// resta il fatto, prima dei due punti: «Non aveva un'istruzione.».
  String? sentenceFor({required bool instructionMissing}) {
    final said = sentence;
    if (said == null || !fixInstruction || instructionMissing) return said;
    final colon = said.indexOf(':');
    return colon < 0 ? said : '${said.substring(0, colon)}.';
  }

  String? get _working {
    if (taskId == null) return null;
    final steps = task?.stepCount ?? 0;
    if (steps == 0) return _t.histWorking;
    return _t.histWorkingSteps(steps);
  }

  /// Dalla coda si sa se è partita; dalla memoria lo dicono i passi, e
  /// senza passi non si sa: la parola basta.
  String? get _cancelled {
    final remembered = memory;
    if (fromMemory && remembered != null) {
      return (remembered.steps ?? 0) > 0 ? _t.histStoppedByYou : null;
    }
    return task?.startedAt == null
        ? _t.histRemovedFromQueue
        : _t.histStoppedByYou;
  }

  RunErrorExplanation get _explained => explainRunError(last.reason ?? '', _t);

  /// «Motivo: tocca un file protetto («.env»).»: il motivo del blocco senza
  /// ripetere chi l'ha bloccata, che la parola dice già.
  String get _blockedMotive {
    final raw = last.reason?.trim() ?? '';
    // Il motivo di un compito rifiutato alla consegna può arrivare nudo
    // (quello della coda, non quello del motore): detto così, la
    // traduzione lo leggerebbe come un errore qualunque.
    final explained = explainRunError(
      raw.toLowerCase().contains('controllo di sicurezza')
          ? raw
          : 'Bloccata dal controllo di sicurezza: $raw',
      _t,
    );
    final lead = _t.autoErrSafety('').replaceFirst(RegExp(r'[.。]$'), '');
    final sentence = explained.sentence;
    return sentence.startsWith(lead)
        ? _t.histMotive(sentence.substring(lead.length))
        : sentence;
  }

  /// Fallita perché mancava l'istruzione (o per una modalità che senza
  /// istruzione non funziona): il rimedio è scriverla.
  bool get fixInstruction =>
      outcome == AutomationRunOutcome.failed && _explained.fixInstruction;

  /// Fallita per qualcosa di fuori dall'esecuzione: il motore AI che non
  /// risponde, una chiamata che si rompe, un ragionamento che esaurisce i
  /// token. È «Fallita» lo stesso, ma nel tono di `RunTone.external`, mai
  /// nel rosso: il difetto non è dell'automazione (`run_tone.dart`).
  ///
  /// La regola è una, in `lastRunOf` ([LastRun.external]): la stessa
  /// esecuzione è neutra qui e sulla piastrella della riga. Prima la regola
  /// stava solo qui, e la riga accanto la dipingeva di rosso.
  bool get external => last.external;

  /// Il testo com'è arrivato, per «Dettagli tecnici»: la traduzione non fa
  /// mai sparire l'unica cosa che dice davvero perché. Null quando non c'è,
  /// o quando la frase lo dice già tutto.
  String? get technical {
    if (outcome != AutomationRunOutcome.failed &&
        outcome != AutomationRunOutcome.blocked) {
      return null;
    }
    final raw = last.reason?.trim();
    if (raw == null || raw.isEmpty || raw == sentence) return null;
    return raw;
  }

  /// Quanto ha lavorato l'agente, solo quando è vero: dall'inizio alla fine
  /// di un compito finito.
  ///
  /// Mai per una consegna: il log misura il tempo di mettere in coda, e la
  /// vecchia sheet lo mostrava come «0s» su ogni esecuzione. Mai per un
  /// compito vivo, né per uno fermo a chiedere: non è finito. Dalla memoria
  /// solo per chi ha lavorato davvero: la durata registrata di un compito
  /// mai partito è il tempo passato in coda.
  Duration? get duration {
    if (outcome == AutomationRunOutcome.needsInput) return null;
    final remembered = memory;
    if (fromMemory && remembered != null) {
      final worked = switch (outcome) {
        AutomationRunOutcome.completed || AutomationRunOutcome.failed => true,
        AutomationRunOutcome.cancelled => (remembered.steps ?? 0) > 0,
        _ => false,
      };
      final ms = remembered.durationMs;
      if (!worked || ms == null || ms <= 0) return null;
      return Duration(milliseconds: ms);
    }
    final t = task;
    if (t == null || t.isActive || t.status == TaskStatus.needsInput) {
      return null;
    }
    final start = t.startedAt;
    final end = t.finishedAt;
    if (start == null || end == null) return null;
    final took = end.difference(start);
    return took > Duration.zero ? took : null;
  }

  /// L'inizio della risposta dell'agente quando ha finito, o di quello che
  /// chiede quando si è fermato: «com'è andata» detto da lui, in chiaro.
  String? get answer {
    if (outcome != AutomationRunOutcome.completed &&
        outcome != AutomationRunOutcome.needsInput) {
      return null;
    }
    final summary = fromMemory ? memory?.summary : task?.summary;
    if (summary == null) return null;
    final text = plainExcerpt(summary);
    return text.isEmpty ? null : text;
  }

  /// Dove porta «Apri l'esecuzione», o null: senza un compito non c'è
  /// niente da aprire, e un pulsante che non porta da nessuna parte non si
  /// mostra.
  RunTarget? get target {
    if (taskId == null) return null;
    final t = task;
    if (t != null && (t.isActive || t.status == TaskStatus.needsInput)) {
      return RunTarget.agentsPanel;
    }
    if (recorded) return RunTarget.runDetail;
    return t == null ? null : RunTarget.agentsPanel;
  }
}

/// L'esecuzione che offre «Correggi», o null: la più recente fra quelle che
/// si sistemano riscrivendo l'istruzione, e solo finché il problema c'è
/// ancora. [instruction] è quella che l'automazione ha adesso.
///
/// Uno solo per storico: dieci «Correggi» uguali, uno per ogni scatto del
/// cron andato a vuoto, aprirebbero tutti lo stesso modulo. E sparisce
/// quando non serve più: scritta l'istruzione, quelle fallite restano a
/// dire com'è andata, senza un rimedio da applicare.
///
/// Una bloccata dal controllo di sicurezza lo offre finché l'istruzione è
/// ancora quella bloccata: il rimedio è riscriverla.
String? fixableRunId(List<HistoryRun> runs, {required String? instruction}) {
  final now = instruction?.trim();
  final missing = now == null || now.isEmpty;
  for (final run in runs) {
    if (run.fixInstruction && missing) return run.id;
    if (run.outcome == AutomationRunOutcome.blocked &&
        !missing &&
        run.sentPrompt == now) {
      return run.id;
    }
  }
  return null;
}

/// Quello che chi legge lo schermo sente per una riga dello storico, in una
/// frase sola: «Fallita, 1 h fa, 03/11 06:00. Non aveva un'istruzione:
/// scrivi cosa deve fare. Durata 12 s.». [time] è quello della riga
/// («1 h fa · 03/11 06:00»), [sentence] la frase che la riga mostra.
///
/// La riga è un nodo solo, come quelle della lista: prima ogni testo era un
/// pezzo a sé, e l'ora che scorre faceva ridire tutto.
///
/// Il «·» si dice virgola anche nella risposta dell'agente, dove
/// [plainExcerpt] unisce titoli e voci d'elenco: Orca sentiva «Test rossi ·
/// rete7: …». A chi guarda la risposta resta coi suoi «·».
String historyRunLabel(
  HistoryRun run, {
  required String time,
  required String? sentence,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final duration = run.duration == null
      ? null
      : formatRunDuration(run.duration!, t);
  final parts = [
    '${run.word}, ${time.replaceAll(' · ', ', ')}',
    ?sentence,
    if (duration != null) t.histDuration(duration),
    ?run.answer?.replaceAll(' · ', ', '),
  ];
  final ended = RegExp(r'[.!?…]$');
  final said = StringBuffer();
  for (final part in parts) {
    final text = part.trim();
    if (text.isEmpty) continue;
    if (said.isNotEmpty) said.write(' ');
    said.write(text);
    if (!ended.hasMatch(text)) said.write('.');
  }
  return said.toString();
}

/// Quello che si annuncia quando un'esecuzione cambia mentre lo storico è
/// aperto: «Esecuzione delle 06:40: completata.».
String historyRunNews(HistoryRun run, [AppLocalizations? l10n]) {
  final word = run.word;
  final lower = word.isEmpty
      ? word
      : '${word[0].toLowerCase()}${word.substring(1)}';
  return (l10n ?? italianL10n).histNews(formatClock(run.at), lower);
}

/// «12 s», «1 min 40 s», «2 h 5 min»: quanto è durata un'esecuzione. Null
/// per una durata nulla o negativa (l'orologio può tornare indietro): mai
/// «0 s», che sembrerebbe una misura.
String? formatRunDuration(Duration d, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  if (d <= Duration.zero) return null;
  if (d < const Duration(seconds: 1)) return t.durLessThanSecond;
  final seconds = d.inSeconds;
  if (seconds < 60) return t.durSeconds('$seconds');
  final minutes = d.inMinutes;
  if (minutes < 60) {
    final rest = seconds % 60;
    return rest == 0
        ? t.durMinutes('$minutes')
        : t.durMinutesSeconds('$minutes', '$rest');
  }
  final rest = minutes % 60;
  return rest == 0
      ? t.durHours('${d.inHours}')
      : t.durHoursMinutes('${d.inHours}', '$rest');
}

/// Quanto tempo fa, come lo dicono la riga della lista («Ultima: completata
/// 2 h fa») e lo storico quando si apre: «2 h fa», «3 g fa»; da una
/// settimana in su il giorno con l'articolo e l'ora, «il 22/10 alle 03:00».
/// `formatRelativeTime` lì dà la data nuda, «22/10/2026», che non si
/// leggeva («completata 22/10/2026») e a voce non si capiva.
///
/// Una regola sola: prima la riga e lo storico ne avevano una copia
/// ciascuno, perché la riga importa lo storico e non il contrario.
String formatRunAgo(
  DateTime at, {
  required DateTime now,
  AppLocalizations? l10n,
}) => now.difference(at).inDays >= 7
    ? formatWhen(at, now: now, l10n: l10n)
    : formatRelativeTime(
        at,
        now: now,
        words: relativeWordsOf(l10n ?? italianL10n),
      );

/// «2 h fa · 03/11 03:35»: quanto tempo fa, e quando. Dopo una settimana
/// la distanza non dice più niente e resta la data, con l'anno solo se non
/// è quello di [now].
String formatRunTime(
  DateTime at, {
  required DateTime now,
  AppLocalizations? l10n,
}) {
  final local = at.toLocal();
  final year = local.year == now.toLocal().year ? '' : '/${local.year}';
  final absolute =
      '${_two(local.day)}/${_two(local.month)}$year ${formatClock(local)}';
  if (now.difference(at).inDays >= 7) return absolute;
  return '${formatRelativeTime(at, now: now, words: relativeWordsOf(l10n ?? italianL10n))} · $absolute';
}

/// Il testo di un agente ridotto a una riga da leggere: senza i segni del
/// markdown (titoli, elenchi, grassetti, codice) e al più [max] caratteri,
/// tagliato fra due parole con «…».
///
/// Le righe si uniscono con uno spazio dopo una frase finita, con « · »
/// dopo un titolo o una voce d'elenco: unite e basta, «Test rossi rete7: 3
/// test rossi» si leggeva come una frase sola.
String plainExcerpt(String text, {int max = 240}) {
  final lines = [
    for (final line in text.split('\n'))
      if (_plainLine(line) case final plain when plain.isNotEmpty) plain,
  ];
  final ended = RegExp(r'[.!?…:;,]$');
  final buffer = StringBuffer();
  for (final (i, line) in lines.indexed) {
    if (i > 0) buffer.write(ended.hasMatch(lines[i - 1]) ? ' ' : ' · ');
    buffer.write(line);
  }
  final joined = buffer.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  if (joined.length <= max) return joined;
  var end = max;
  final space = joined.lastIndexOf(' ', max);
  if (space > max * 0.6) end = space;
  // Mai a metà di una coppia surrogata: mezza emoji è un glifo rotto.
  final last = joined.codeUnitAt(end - 1);
  if (last >= 0xD800 && last <= 0xDBFF) end--;
  return '${joined.substring(0, end).trimRight()}…';
}

String _plainLine(String line) {
  final trimmed = line.trim();
  if (trimmed.startsWith('```')) return '';
  return trimmed
      .replaceFirst(RegExp(r'^#{1,6}\s+'), '')
      .replaceFirst(RegExp(r'^>\s?'), '')
      .replaceFirst(RegExp(r'^([-*+]|\d+[.)])\s+'), '')
      .replaceAllMapped(
        RegExp(r'\[([^\]]+)\]\([^)]*\)'),
        (m) => m.group(1) ?? '',
      )
      .replaceAll(RegExp(r'\*\*|__|`'), '')
      .trim();
}

String _two(int n) => n.toString().padLeft(2, '0');
