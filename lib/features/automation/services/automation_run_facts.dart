import '../../ai_assistant/knowledge/agent_run_info.dart';
import '../../ai_assistant/models/background_task.dart';
import '../../ai_assistant/models/run_tone.dart';
import '../../ai_assistant/models/run_verdict.dart';
import '../models/automation.dart';
import '../models/automation_enums.dart';
import 'automation_run_state.dart';

/// Lo stato di un'automazione ferma, derivato come fa `AutomationDraft.build`:
/// in pausa se non è attiva, pianificata se ha un cron, manuale (idle) se no.
///
/// Mai «running», «completed» o «failed»: com'è andata un'esecuzione lo dice
/// il suo log. Scritto qui, dopo la prima esecuzione un'automazione smetteva
/// di sembrare pianificata, e un «running» rimasto da un crash non tornava
/// più indietro.
AutomationStatus restingStatus(Automation automation) {
  if (!automation.isActive) return AutomationStatus.paused;
  final cron = automation.cronSchedule?.trim() ?? '';
  return cron.isEmpty ? AutomationStatus.idle : AutomationStatus.scheduled;
}

/// L'id del compito in background a cui [log] ha consegnato l'istruzione, o
/// null se non ne ha: un'esecuzione fallita prima della consegna, o una che
/// non passava dall'agente.
String? agentTaskIdOf(AutomationLog log) {
  final id = log.result?['agentTaskId'];
  return id is String && id.isNotEmpty ? id : null;
}

/// L'esecuzione più recente di [automationId] fra [logs], o null.
///
/// I log in memoria non hanno un ordine garantito (quelli letti dal
/// database vanno dal più recente, quelli nuovi si aggiungono in coda): si
/// sceglie per ora di partenza, e a parità vince l'ultimo arrivato.
AutomationLog? latestLogOf(String automationId, Iterable<AutomationLog> logs) {
  AutomationLog? latest;
  for (final log in logs) {
    if (log.automationId != automationId) continue;
    if (latest == null || !log.startTime.isBefore(latest.startTime)) {
      latest = log;
    }
  }
  return latest;
}

/// Com'è andata l'esecuzione [log]: prima la consegna, scritta nel log, poi
/// lo stato vero del suo compito in background ([task], letto dalla coda
/// per l'id che il log conserva) e, quando la coda non lo tiene più, com'è
/// finito secondo la memoria degli agenti ([memory], lo stesso compito,
/// registrato con lo stesso id).
///
/// È la funzione sola da cui la riga della lista («Ultima: …», «Da
/// sistemare») e lo storico (`HistoryRun.of`) leggono l'esito: prima solo
/// lo storico guardava la memoria, e uscito il compito dalla coda la riga
/// diceva «Affidata all'agente» mentre lo storico, accanto, diceva
/// «Completata».
///
/// Il log di una consegna dice «completata» nel momento in cui il compito
/// entra in coda: da solo non sa se l'agente ha poi finito, fallito o si è
/// fermato a chiedere. Senza [task] né una [memory] che lo dica — la coda
/// tiene solo gli ultimi cinquanta compiti finiti — resta «Affidata
/// all'agente», che è tutto quello che si sa.
///
/// Di una fallita dice anche se è fallita per colpa di fuori
/// ([LastRun.external]): qui, una volta, perché la riga e lo storico la
/// dipingano allo stesso modo.
///
/// [resumable] è se la coda sa riprendere [task], quando è fermo a chiedere
/// (`BackgroundAgentQueue.canResume`): dopo un riavvio la coda lo tiene ma
/// non ha più il punto da cui ripartire ([LastRun.resumable]). Lo passa chi
/// legge la coda; per gli altri esiti, e per quelli della memoria, non
/// conta.
LastRun lastRunOf(
  AutomationLog log, {
  BackgroundTask? task,
  AgentRunInfo? memory,
  bool resumable = true,
}) {
  final run = _outcomeOf(log, task, memory, resumable: resumable);
  if (run.outcome != AutomationRunOutcome.failed ||
      !_causedOutside(run, task, memory)) {
    return run;
  }
  return LastRun(
    outcome: run.outcome,
    at: run.at,
    reason: run.reason,
    fromMemory: run.fromMemory,
    external: true,
    resumable: run.resumable,
  );
}

/// Fallita per qualcosa di fuori dall'esecuzione: il motore AI che non
/// risponde, una chiamata che si rompe, un ragionamento che esaurisce i
/// token, l'app che si chiude. È il tono `RunTone.external` di `runToneOf`,
/// lo stesso delle esecuzioni degli agenti.
///
/// Il codice d'arresto viene da chi l'ha deciso, la coda ([task]) o la
/// memoria ([memory], quando l'esito viene da lei); senza, dal testo
/// dell'errore, con il classificatore unico dell'app (`classifyRun`), lo
/// stesso che lo scrive per le esecuzioni degli agenti.
bool _causedOutside(LastRun run, BackgroundTask? task, AgentRunInfo? memory) {
  final code =
      task?.outcome?.stopCode ??
      (run.fromMemory ? memory?.stopCode : null) ??
      _stopCodeOf(run.reason);
  if (code == null) return false;
  return runToneOf(verdict: RunVerdict.failed.name, stopCode: code.name).tone ==
      RunTone.external;
}

/// Il codice d'arresto che il testo [raw] di un errore si merita, o null
/// senza testo.
StopCode? _stopCodeOf(String? raw) {
  final text = raw?.trim() ?? '';
  if (text.isEmpty) return null;
  return classifyRun(
    completed: false,
    iterations: 0,
    maxIterations: 0,
    error: text,
  ).stopCode;
}

/// L'esito di [log], senza ancora chiedersi di chi è la colpa.
LastRun _outcomeOf(
  AutomationLog log,
  BackgroundTask? task,
  AgentRunInfo? memory, {
  required bool resumable,
}) {
  if (_remembered(log, task, memory) case final remembered?) {
    return remembered;
  }
  final reason = log.errorMessage?.trim();
  if (log.isFailed) {
    return LastRun(
      outcome: _refusedBySafety(log, task)
          ? AutomationRunOutcome.blocked
          : AutomationRunOutcome.failed,
      at: log.startTime,
      reason: (reason?.isEmpty ?? true) ? null : reason,
    );
  }
  if (log.status == AutomationStatus.running) {
    return LastRun(outcome: AutomationRunOutcome.running, at: log.startTime);
  }
  if (agentTaskIdOf(log) == null) {
    return LastRun(outcome: AutomationRunOutcome.completed, at: log.startTime);
  }
  if (task == null) {
    return LastRun(outcome: AutomationRunOutcome.handedOff, at: log.startTime);
  }
  final taskReason = task.error?.trim();
  return LastRun(
    outcome: switch (task.status) {
      TaskStatus.queued => AutomationRunOutcome.queued,
      TaskStatus.running => AutomationRunOutcome.running,
      TaskStatus.completed => AutomationRunOutcome.completed,
      TaskStatus.failed when task.startedAt == null =>
        AutomationRunOutcome.blocked,
      TaskStatus.failed => AutomationRunOutcome.failed,
      TaskStatus.cancelled => AutomationRunOutcome.cancelled,
      TaskStatus.interrupted => AutomationRunOutcome.interrupted,
      TaskStatus.needsInput => AutomationRunOutcome.needsInput,
    },
    at: log.startTime,
    reason: switch (task.status) {
      TaskStatus.failed when taskReason?.isNotEmpty ?? false => taskReason,
      _ => null,
    },
    // Riprendere ha senso solo per chi si è fermato a chiedere.
    resumable: task.status != TaskStatus.needsInput || resumable,
  );
}

/// Rifiutata dal controllo di sicurezza alla consegna: il compito è nato
/// fallito senza mai partire, o — quando la coda non lo tiene più — il
/// motore l'ha scritto nel motivo.
bool _refusedBySafety(AutomationLog log, BackgroundTask? task) {
  if (task != null) {
    return task.status == TaskStatus.failed && task.startedAt == null;
  }
  return log.errorMessage?.contains('controllo di sicurezza') ?? false;
}

/// Se l'esito di [log] lo dice la memoria degli agenti: la coda non tiene
/// più il compito ([task] null) e la memoria ([memory]) ha registrato com'è
/// finito. È [LastRun.fromMemory] di `lastRunOf`, la stessa risposta che
/// leggono la riga e lo storico per scegliere le parole di un esito che
/// non può più cambiare («Fermata a chiedere», non «Serve te»).
bool outcomeFromMemory(
  AutomationLog log, {
  BackgroundTask? task,
  AgentRunInfo? memory,
}) => lastRunOf(log, task: task, memory: memory).fromMemory;

/// Il compito di [log] di cui la memoria degli agenti può dire com'è finito,
/// o null: un'esecuzione fallita prima della consegna, una ancora in volo o
/// una che non passava dall'agente non hanno chiesto niente all'agente, e
/// il loro esito è quello del log.
///
/// La riga guarda la memoria solo per questo compito, e solo quando la coda
/// non lo tiene più.
String? rememberedTaskIdOf(AutomationLog log) {
  if (log.isFailed || log.status == AutomationStatus.running) return null;
  return agentTaskIdOf(log);
}

/// Com'è finita l'esecuzione [log] secondo la memoria degli agenti, quando
/// la coda non tiene più il compito ([task] null); null quando la coda lo
/// tiene ancora (vale di più: è dal vivo), quando la memoria non lo dice
/// (una registrazione di prima che la coda scrivesse l'esito) o quando il
/// log sa già di più ([rememberedTaskIdOf]).
///
/// L'esito è quello che la coda vi scrive (`backgroundRunMeta`): finita,
/// ferma a chiedere (`stopped`), fallita, annullata, interrotta. Un
/// rifiuto del controllo di sicurezza è una fallita con il suo codice.
LastRun? _remembered(
  AutomationLog log,
  BackgroundTask? task,
  AgentRunInfo? memory,
) {
  if (task != null || memory == null) return null;
  if (rememberedTaskIdOf(log) == null) return null;
  final outcome = switch (memory.outcome) {
    'completed' => AutomationRunOutcome.completed,
    'stopped' => AutomationRunOutcome.needsInput,
    'cancelled' => AutomationRunOutcome.cancelled,
    'interrupted' => AutomationRunOutcome.interrupted,
    'failed' when memory.stopCode == StopCode.blockedBySafety =>
      AutomationRunOutcome.blocked,
    'failed' => AutomationRunOutcome.failed,
    _ => null,
  };
  if (outcome == null) return null;
  // Per un compito fallito la coda scrive l'errore nel riassunto.
  final reason = (memory.summary ?? memory.rationale)?.trim();
  final wentWrong =
      outcome == AutomationRunOutcome.failed ||
      outcome == AutomationRunOutcome.blocked;
  return LastRun(
    outcome: outcome,
    at: log.startTime,
    reason: wentWrong && reason != null && reason.isNotEmpty ? reason : null,
    fromMemory: true,
  );
}
