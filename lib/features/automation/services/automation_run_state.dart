import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../../../core/utils/relative_future.dart';
import '../../settings/models/autonomy_level.dart';
import '../models/automation.dart';
import '../models/automation_enums.dart';
import 'automation_gate.dart';
import 'automation_origin.dart';
import 'cron_schedule.dart';
import 'schedule_parser.dart';

/// Cosa impedisce a un'automazione di partire da sola.
/// [AutomationRunState.block] è il primo in quest'ordine che vale.
///
/// L'ordine va dal più generale al più suo: un blocco globale viene per
/// primo, perché togliere la pausa o scrivere l'istruzione non basterebbe a
/// farla partire. Gli ultimi tre sono difetti dell'automazione stessa, e
/// [AutomationRunState.defect] li tiene anche quando un blocco che viene
/// prima li copre.
enum AutomationBlock {
  /// L'area automazioni è spenta (`kAutomationsEnabled`): non parte niente.
  featureOff,

  /// L'autonomia è «Solo su richiesta»: niente parte da solo.
  autonomy,

  /// L'interruttore generale delle pianificazioni è spento.
  switchedOff,

  /// Messa in pausa: non parte da sola («Esegui ora» la fa partire lo
  /// stesso).
  paused,

  /// Senza pianificazione: la avvii tu.
  manualOnly,

  /// La pianificazione non si capisce, o cade in una data che non esiste.
  invalidSchedule,

  /// Senza istruzione il motore non ha niente da affidare all'agente.
  noInstruction,

  /// L'ha creata un telefono e il PC non l'ha ancora confermata
  /// (`awaitsPhoneConfirmation`): non parte, né da sola né con «Esegui ora»,
  /// finché chi è davanti al PC non dice di sì. Un difetto come gli altri due:
  /// resta quando un blocco globale lo copre, e viene dopo di loro, perché
  /// confermare una rotta non la farebbe partire.
  unconfirmed,
}

/// I gruppi della lista delle automazioni, nell'ordine in cui si mostrano.
enum AutomationGroup { needsFix, active, manual, paused }

/// Com'è andata un'esecuzione: la consegna all'agente, poi lo stato vero del
/// suo compito in background.
enum AutomationRunOutcome {
  handedOff,
  queued,
  running,
  completed,
  failed,
  needsInput,
  interrupted,
  blocked,
  cancelled,
}

/// L'ultima esecuzione di un'automazione, quanto basta per dire com'è andata.
class LastRun {
  final AutomationRunOutcome outcome;
  final DateTime at;

  /// Il motivo, quando è fallita o è stata bloccata, così come è arrivato.
  final String? reason;

  /// L'esito l'ha detto la memoria degli agenti: la coda non tiene più il
  /// compito, e quell'esito non cambierà più.
  ///
  /// Conta per le parole: una ferma a chiedere che la coda tiene ancora è
  /// «Serve te», e si riprende dal pannello degli agenti; uscita dalla coda
  /// nessuno può più risponderle, ed è «Fermata a chiedere». Prima lo
  /// sapeva solo lo storico, e la riga accanto diceva «serve te ·
  /// affidata» di un compito che l'agente non aveva più.
  final bool fromMemory;

  /// Fallita per qualcosa di fuori dall'esecuzione: il motore AI che non
  /// risponde, una chiamata che si rompe, l'app che si chiude. È «fallita»
  /// lo stesso, ma nel tono di `RunTone.external`, mai nel rosso: il difetto
  /// non è dell'automazione. Vero solo per una fallita.
  ///
  /// Lo decide `lastRunOf`, una volta sola, e lo leggono la riga della lista
  /// e lo storico. Prima lo sapeva solo lo storico: la stessa esecuzione
  /// («Connection refused») era una croce rossa nella lista e una spina
  /// staccata, neutra, nello storico che si apriva da lei.
  final bool external;

  /// La coda la sa riprendere: ha il punto da cui ripartire. Conta solo per
  /// una ferma a chiedere che la coda tiene ancora; per le altre è vero.
  ///
  /// Il punto da cui ripartire la coda lo tiene in memoria: dopo un riavvio
  /// ricarica il compito fermo a chiedere, ma il pannello degli agenti offre
  /// solo «Ricomincia». Allora non è più viva, come una che la coda non
  /// tiene più ([fromMemory]): «Fermata a chiedere», non «Serve te ·
  /// affidata». Lo dice `lastRunOf`, da chi legge la coda.
  final bool resumable;

  const LastRun({
    required this.outcome,
    required this.at,
    this.reason,
    this.fromMemory = false,
    this.external = false,
    this.resumable = true,
  });

  /// Fallita o bloccata: un'esecuzione che chiede di sistemare qualcosa.
  /// «Serve te» e «Interrotta» no: la prima aspetta una risposta, la
  /// seconda è stata fermata dalla chiusura dell'app, non da un difetto.
  bool get wentWrong =>
      outcome == AutomationRunOutcome.failed ||
      outcome == AutomationRunOutcome.blocked;

  /// Può ancora cambiare: in coda, al lavoro, o ferma a chiedere finché la
  /// coda la tiene e la sa riprendere ([resumable]: lì si riprende).
  /// L'agente ce l'ha ancora: la riga lo dice «affidata», lo storico la
  /// segue dal vivo.
  bool get mayChange => switch (outcome) {
    AutomationRunOutcome.queued || AutomationRunOutcome.running => true,
    AutomationRunOutcome.needsInput => !fromMemory && resumable,
    _ => false,
  };

  @override
  bool operator ==(Object other) =>
      other is LastRun &&
      other.outcome == outcome &&
      other.at == at &&
      other.reason == reason &&
      other.fromMemory == fromMemory &&
      other.external == external &&
      other.resumable == resumable;

  @override
  int get hashCode =>
      Object.hash(outcome, at, reason, fromMemory, external, resumable);

  @override
  String toString() =>
      'LastRun(${outcome.name}, $at'
      '${reason == null ? '' : ', «$reason»'}'
      '${fromMemory ? ', dalla memoria' : ''}'
      '${external ? ', da fuori' : ''}'
      '${resumable ? '' : ', non si riprende'})';
}

/// Lo stato di un'automazione in un certo momento, pronto da dire: la riga
/// della lista, il riepilogo dell'editor e il riassunto della pagina lo
/// leggono tutti da qui, così nessuno dei tre chiama «pianificata»
/// un'automazione che non partirà.
///
/// Le frasi seguono il gruppo: una «Da sistemare» dice cosa sistemare
/// ([defect]) anche quando un blocco che viene prima la ferma comunque. Il
/// blocco globale lo dice la pagina nel banner, e «Solo a mano: la avvii
/// tu» senza istruzione prometterebbe un «Esegui ora» che fallisce.
///
/// In pausa prima la pausa, poi quello che riattivarla non sistemerebbe:
/// «In pausa · non partirà: manca l'istruzione». «Finché non la riattivi»
/// lo dice solo una pianificata che ha la sua istruzione, l'unica che
/// riattivata parte da sola, e solo quando nessun blocco globale la
/// fermerebbe dopo ([resumeBlock]).
class AutomationRunState {
  /// Il primo motivo che la ferma, nell'ordine di [AutomationBlock]; null =
  /// partirà da sola a [nextRun].
  final AutomationBlock? block;

  /// Cosa c'è da sistemare nell'automazione stessa: la pianificazione che
  /// non scatta ([AutomationBlock.invalidSchedule]), l'istruzione che manca
  /// ([AutomationBlock.noInstruction]) o la conferma che un'attività del
  /// telefono aspetta dal PC ([AutomationBlock.unconfirmed]), la prima in
  /// quest'ordine; null = niente.
  ///
  /// Si tiene a parte da [block] perché un blocco che viene prima lo
  /// coprirebbe: «Solo a mano» o l'autonomia «Solo su richiesta» vengono
  /// prima di «manca l'istruzione», ma toglierli non basta a farla partire.
  /// Vale anche in pausa, dove le frasi dicono prima la pausa, che hai
  /// deciso tu, e poi lui: riattivarla non basterebbe.
  final AutomationBlock? defect;

  /// Il blocco globale che una pianificata in pausa ritroverebbe
  /// riattivata: l'autonomia «Solo su richiesta»
  /// ([AutomationBlock.autonomy]) o le pianificazioni spente
  /// ([AutomationBlock.switchedOff]), il primo in quest'ordine; null per
  /// tutte le altre, e quando niente la fermerebbe.
  ///
  /// Non cambia [block] né il gruppo: in pausa non parte da sola comunque,
  /// e la pausa l'hai decisa tu. Cambia le parole: riattivata resterebbe
  /// ferma, e «finché non la riattivi» prometteva una partenza che il toast
  /// della ripresa smentiva subito dopo («Riattivata. Ferma: …»).
  final AutomationBlock? resumeBlock;

  /// La prossima esecuzione, solo quando niente la ferma.
  final DateTime? nextRun;

  final AutomationGroup group;
  final LastRun? lastRun;

  /// La pianificazione salvata, senza spazi ai lati; null = nessuna.
  final String? cron;

  /// L'istante per cui lo stato è stato calcolato: le ore relative («tra 5
  /// min», «domani alle 08:00») si dicono da qui.
  final DateTime now;

  const AutomationRunState({
    required this.block,
    required this.defect,
    required this.nextRun,
    required this.group,
    required this.lastRun,
    required this.cron,
    required this.now,
    this.resumeBlock,
    this.l10n,
  });

  /// The language of the sentences; Italian when null. Not part of the
  /// state: two states that differ only here are equal.
  final AppLocalizations? l10n;

  AppLocalizations get _t => l10n ?? italianL10n;

  /// The same state, speaking [t].
  AutomationRunState speaking(AppLocalizations t) => AutomationRunState(
    block: block,
    defect: defect,
    nextRun: nextRun,
    group: group,
    lastRun: lastRun,
    cron: cron,
    now: now,
    resumeBlock: resumeBlock,
    l10n: t,
  );

  /// Il blocco che le frasi dicono: il difetto di una «Da sistemare», prima
  /// di qualunque blocco lo copra; altrimenti [block].
  ///
  /// Pubblico perché l'editor sceglie le sue parole (l'esito in testa al
  /// riepilogo, il motivo davanti alle date sotto «Quando») con la stessa
  /// regola: prima ne teneva una copia sua, e due copie prima o poi
  /// smettono di dire lo stesso.
  AutomationBlock? get toldBlock =>
      group == AutomationGroup.needsFix ? (defect ?? block) : block;

  /// La riga sotto il nome: quando parte, e cosa la ferma se qualcosa la
  /// ferma. «Ogni giorno alle 08:00 · prossima domani alle 08:00», «Solo a
  /// mano», «Solo a mano · non partirà: manca l'istruzione».
  ///
  /// In pausa la pausa, e poi quello che farebbe riattivarla: «In pausa ·
  /// non parte da sola finché non la riattivi» (una pianificata), «In pausa
  /// · la avvii solo tu» (una a mano), «In pausa · non partirà: manca
  /// l'istruzione» (una che riattivata resterebbe ferma). «Da sola»:
  /// «Esegui ora» resta acceso e la fa partire, e prima «non parte finché
  /// non la riattivi» era falso proprio accanto a lui. Sotto un blocco
  /// globale ([resumeBlock]) solo «In pausa · non parte da sola»: riattivata
  /// resterebbe ferma, e il blocco lo dice il banner sopra la lista.
  String get scheduleLine {
    final when = whenPhrase;
    return switch (toldBlock) {
      null => switch (nextRun) {
        final next? => _t.arsNext(when, formatWhen(next, now: now, l10n: _t)),
        null => when,
      },
      AutomationBlock.featureOff ||
      AutomationBlock.autonomy ||
      AutomationBlock.switchedOff ||
      AutomationBlock.noInstruction ||
      AutomationBlock.unconfirmed => '$when · ${_lowerFirst(_clause!)}',
      AutomationBlock.paused => switch (defect) {
        final broken? => _t.arsPausedDot(_lowerFirst(_defectClause(broken))),
        null when cron == null => _t.arsPausedYouStart,
        null when resumeBlock != null => _t.arsPausedNotAlone,
        null => _t.arsPausedUntil,
      },
      AutomationBlock.manualOnly => _t.arsManualOnly,
      // La pianificazione rotta è essa stessa il «quando»: si dice e basta.
      AutomationBlock.invalidSchedule => _clause!,
    };
  }

  /// Una parola accanto all'interruttore: «Pianificata», «Solo a mano», «In
  /// pausa», «Da sistemare» o «Ferma».
  ///
  /// Segue il gruppo, così la parola e la sezione in cui sta la riga non si
  /// contraddicono. «Ferma» è per chi starebbe nelle attive ma un blocco
  /// globale tiene ferma: la pagina dice quale nel banner.
  String get stateWord => switch (group) {
    AutomationGroup.needsFix => _t.arsWordNeedsFix,
    AutomationGroup.paused => _t.arsWordPaused,
    AutomationGroup.manual =>
      block == AutomationBlock.featureOff
          ? _t.arsWordStopped
          : _t.arsManualOnly,
    AutomationGroup.active =>
      block == null ? _t.arsWordScheduled : _t.arsWordStopped,
  };

  /// Il motivo per cui non partirà da sola, in una frase intera: per il
  /// riepilogo dell'editor e per il banner. Null quando niente la ferma.
  /// Di una «Da sistemare» è il suo difetto ([defect]) anche sotto un
  /// blocco globale: quello lo dice il banner della pagina.
  String? get blockSentence {
    final clause = _clause;
    return clause == null ? null : '$clause.';
  }

  /// Perché sta tra quelle da sistemare, in una frase intera: la
  /// pianificazione che non scatta, l'istruzione che manca o l'ultima
  /// esecuzione andata male, il primo in quest'ordine. Null negli altri
  /// gruppi.
  ///
  /// Le altre frasi non sempre lo dicono: un'ultima esecuzione fallita non
  /// toglie la prossima, e la riga dice quella. Questa è per chi deve
  /// spiegare la parola «Da sistemare».
  String? get fixSentence {
    if (group != AutomationGroup.needsFix) return null;
    // Un difetto lo dice già [blockSentence]: la stessa frase.
    if (defect != null) return blockSentence;
    return lastRun?.outcome == AutomationRunOutcome.blocked
        ? _t.arsLastBlocked
        : _t.arsLastFailed;
  }

  /// L'esito in testa al riepilogo dell'editor, accanto alla piastrella: il
  /// motivo che la ferma, o quando partirà. «Partirà domani alle 08:00.»,
  /// «Solo a mano: la avvii tu.», «Non partirà: manca l'istruzione.»
  String get statusSentence {
    if (blockSentence case final sentence?) return sentence;
    return switch (nextRun) {
      final next? => _t.arsWillStart(formatWhen(next, now: now, l10n: _t)),
      null => _t.arsScheduledDot,
    };
  }

  /// «Ogni giorno alle 08:00», «Solo a mano», o «Su misura» per un cron
  /// valido che `describeCron` non sa dire in parole («0 9 1-7 * 1»): la
  /// parola dell'editor. Prima la riga, il nome per Orca e la testata dello
  /// storico dicevano «Con la pianificazione «0 9 1-7 * 1»», il cron nudo
  /// (spec §5). Uno che non si capisce resta citato, nella sua frase: l'ha
  /// scritto chi lo legge.
  ///
  /// Pubblico per la domanda prima della prima partenza di un'attività del
  /// telefono, che dice quando partirà con le parole della riga.
  String get whenPhrase {
    final c = cron;
    if (c == null) return _t.arsManualOnly;
    final words = describeCron(c, _t);
    if (ScheduleParser.isValidCron(c) && !cronHasWords(c)) {
      return _t.arsCustom;
    }
    return _upperFirst(words);
  }

  /// [blockSentence] senza il punto, per comporla nella riga.
  String? get _clause => switch (toldBlock) {
    null => null,
    AutomationBlock.featureOff => _t.arsStopFeatureOff,
    AutomationBlock.autonomy => _t.arsStopAutonomy(
      AutonomyLevel.onDemand.labelIn(_t),
    ),
    AutomationBlock.switchedOff => _t.arsStopSwitchedOff,
    // Quello che riattivarla farebbe: una a mano la avvii tu anche dopo, e
    // una rotta resterebbe ferma. Prima tutte «non parte da sola finché non
    // la riattivi», vero solo di una pianificata con la sua istruzione e
    // nessun blocco globale ([resumeBlock]) che la fermerebbe dopo: allora
    // «Stato» lo prometteva accanto alla riga sotto «Quando», che elencava
    // anche il blocco. «Esegui ora» con uno spazio che non va a capo: nella
    // colonna di «Stato» la frase andava a capo fra «Esegui» e «ora».
    AutomationBlock.paused => switch (defect) {
      final broken? => _t.arsPausedAnd(_lowerFirst(_defectClause(broken))),
      null when cron == null => _t.arsPausedRunNow,
      null when resumeBlock != null => _t.arsPausedNotAloneColon,
      null => _t.arsPausedUntilColon,
    },
    AutomationBlock.manualOnly => _t.arsManualYouStart,
    final AutomationBlock broken => _defectClause(broken),
  };

  /// Il difetto [broken] in una frase senza il punto: la pianificazione che
  /// non scatta ([AutomationBlock.invalidSchedule]), l'istruzione che manca
  /// ([AutomationBlock.noInstruction]) o la conferma che un'attività del
  /// telefono aspetta ([AutomationBlock.unconfirmed]). Una copia sola: la
  /// dicono una «Da sistemare» e, dopo la pausa, una in pausa.
  String _defectClause(AutomationBlock broken) => switch (broken) {
    // Un cron valido che finisce qui cade in una data che non esiste: non è
    // «non capisco», è «mai». Detto in parole, col nome del campo da
    // correggere: prima la riga mostrava il cron nudo («0 0 30 2 *», contro
    // la spec §5) e diceva «scatta», che il glossario (§9) non ha. Quello
    // che non si capisce invece si cita: l'ha scritto chi lo legge.
    AutomationBlock.invalidSchedule =>
      ScheduleParser.isValidCron(cron ?? '')
          ? _t.arsNeverDate
          : _t.arsNotUnderstood(cron ?? ''),
    // Da dove viene lo dice la riga sotto («Creata dal telefono …»); qui
    // solo cosa manca perché parta.
    AutomationBlock.unconfirmed => _t.arsUntilConfirmed,
    _ => _t.arsNoInstruction,
  };

  @override
  bool operator ==(Object other) =>
      other is AutomationRunState &&
      other.block == block &&
      other.defect == defect &&
      other.resumeBlock == resumeBlock &&
      other.nextRun == nextRun &&
      other.group == group &&
      other.lastRun == lastRun &&
      other.cron == cron &&
      other.now == now;

  @override
  int get hashCode => Object.hash(
    block,
    defect,
    resumeBlock,
    nextRun,
    group,
    lastRun,
    cron,
    now,
  );
}

/// Lo stato di [a] adesso ([now]), con i blocchi di [gate] e l'ultima
/// esecuzione [lastRun] (letta da chi ha i log e i compiti in background).
AutomationRunState automationRunState(
  Automation a, {
  required AutomationGate gate,
  required DateTime now,
  LastRun? lastRun,
  AppLocalizations? l10n,
}) {
  final cron = a.cronSchedule?.trim() ?? '';
  final scheduled = cron.isNotEmpty;
  // Come lo scheduler (`schedulableAutomations`): basta uno dei due. Un
  // record di prima della correzione della pausa poteva essere attivo e
  // «paused» insieme, e non partiva.
  final paused = !a.isActive || a.status == AutomationStatus.paused;
  final next = scheduled ? nextFireAfter(cron, now) : null;
  // I difetti suoi, qualunque blocco venga prima: sono quello che resta da
  // fare quando gli altri si tolgono. Senza pianificazione non c'è niente
  // da rompere, ma un'istruzione può mancare lo stesso.
  final AutomationBlock? defect;
  if (scheduled && next == null) {
    defect = AutomationBlock.invalidSchedule;
  } else if (_instructionOf(a) == null) {
    defect = AutomationBlock.noInstruction;
  } else if (awaitsPhoneConfirmation(a)) {
    // Come lo scheduler e il controller: finché il PC non la conferma, non
    // parte. La riga non promette una prossima che non ci sarà.
    defect = AutomationBlock.unconfirmed;
  } else {
    defect = null;
  }
  // I blocchi globali fermano le pianificazioni, non «Esegui ora»: a
  // un'automazione a mano o in pausa non tolgono niente, e chiamarla
  // «ferma» sarebbe falso. L'area spenta invece spegne tutto.
  final runsOnItsOwn = scheduled && !paused;

  AutomationBlock? firstBlock() {
    if (!gate.featureEnabled) return AutomationBlock.featureOff;
    if (runsOnItsOwn && !gate.autonomyAllows) return AutomationBlock.autonomy;
    if (runsOnItsOwn && !gate.switchOn) return AutomationBlock.switchedOff;
    if (paused) return AutomationBlock.paused;
    if (!scheduled) return AutomationBlock.manualOnly;
    return defect;
  }

  final block = firstBlock();

  // Quello che la ripresa ritroverebbe: i blocchi che fermano le
  // pianificazioni, nello stesso ordine di [firstBlock]. Non tocca il
  // blocco detto, che resta la pausa: solo le parole.
  AutomationBlock? blockAfterResume() {
    if (!paused || !scheduled || !gate.featureEnabled) return null;
    if (!gate.autonomyAllows) return AutomationBlock.autonomy;
    if (!gate.switchOn) return AutomationBlock.switchedOff;
    return null;
  }

  // La pausa vince su «da sistemare»: l'hai fermata tu, e una lista che la
  // rimette tra le cose rotte insisterebbe su qualcosa che hai deciso di
  // lasciare lì. Quando la riattivi, se è ancora rotta, ci torna.
  final AutomationGroup group;
  if (paused) {
    group = AutomationGroup.paused;
  } else if ((lastRun?.wentWrong ?? false) || defect != null) {
    group = AutomationGroup.needsFix;
  } else if (!scheduled) {
    group = AutomationGroup.manual;
  } else {
    group = AutomationGroup.active;
  }

  return AutomationRunState(
    block: block,
    defect: defect,
    resumeBlock: blockAfterResume(),
    nextRun: block == null ? next : null,
    group: group,
    lastRun: lastRun,
    cron: scheduled ? cron : null,
    now: now,
    l10n: l10n,
  );
}

/// L'istruzione che il motore affiderebbe all'agente, letta con la regola di
/// `agentPromptOf` (automation_engine.dart): una stringa, non vuota tolti
/// gli spazi. Non lo si importa perché il motore si porta dietro
/// `url_launcher` e questo file resta Dart puro; un test tiene allineate le
/// due regole.
String? _instructionOf(Automation a) {
  final raw = a.config['prompt'];
  if (raw is! String) return null;
  final prompt = raw.trim();
  return prompt.isEmpty ? null : prompt;
}

/// Il riassunto della pagina e della barra laterale.
class AutomationsSummary {
  /// Quante stanno nel gruppo «Attive».
  final int active;

  /// La prima esecuzione in arrivo tra tutte; null = nessuna.
  final DateTime? nextRun;

  /// Quante stanno nel gruppo «Da sistemare».
  final int needsFix;

  const AutomationsSummary({
    required this.active,
    required this.nextRun,
    required this.needsFix,
  });

  /// «2 attive · prossima oggi alle 20:00 · 1 da sistemare». Una parte che
  /// vale zero non si scrive; vuota quando non c'è niente da dire.
  String line(DateTime now, [AppLocalizations? l10n]) {
    final t = l10n ?? italianL10n;
    return [
      if (active > 0) t.arsSumActive(active),
      if (nextRun case final next?)
        t.arsSumNext(formatWhen(next, now: now, l10n: t)),
      if (needsFix > 0) t.arsSumNeedsFix(needsFix),
    ].join(' · ');
  }

  @override
  bool operator ==(Object other) =>
      other is AutomationsSummary &&
      other.active == active &&
      other.nextRun == nextRun &&
      other.needsFix == needsFix;

  @override
  int get hashCode => Object.hash(active, nextRun, needsFix);
}

AutomationsSummary summarizeAutomations(Iterable<AutomationRunState> states) {
  var active = 0;
  var needsFix = 0;
  DateTime? next;
  for (final state in states) {
    if (state.group == AutomationGroup.active) active++;
    if (state.group == AutomationGroup.needsFix) needsFix++;
    final run = state.nextRun;
    if (run != null && (next == null || run.isBefore(next))) next = run;
  }
  return AutomationsSummary(active: active, nextRun: next, needsFix: needsFix);
}

String _upperFirst(String s) =>
    s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

String _lowerFirst(String s) =>
    s.isEmpty ? s : '${s[0].toLowerCase()}${s.substring(1)}';
