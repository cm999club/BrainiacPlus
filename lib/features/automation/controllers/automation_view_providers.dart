import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ai_assistant/controllers/background_agents_provider.dart';
import '../../ai_assistant/knowledge/agent_run_info.dart';
import '../../ai_assistant/knowledge/knowledge_graph.dart';
import '../../ai_assistant/knowledge/knowledge_graph_controller.dart';
import '../../ai_assistant/models/background_task.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../models/automation.dart';
import '../services/automation_origin.dart';
import '../services/automation_run_facts.dart';
import '../services/automation_run_state.dart';
import 'automation_controller.dart';

/// L'ora con cui le righe dicono «prossima tra 5 min» e «2 h fa».
///
/// Batte al cambio di minuto, quando può cambiare quello che si legge: la
/// risoluzione del cron è il minuto. Nei test si sostituisce con un
/// [AutomationClock] fermo, così le frasi non dipendono da quando girano.
final automationClockProvider =
    StateNotifierProvider<AutomationClock, DateTime>(
      (ref) => AutomationClock(),
    );

class AutomationClock extends StateNotifier<DateTime> {
  final DateTime Function() _now;
  Timer? _timer;

  /// [ticking] falso: l'ora resta quella del primo istante.
  AutomationClock({DateTime Function()? now, bool ticking = true})
    : _now = now ?? DateTime.now,
      super((now ?? DateTime.now)()) {
    if (ticking) _schedule();
  }

  void _schedule() {
    final now = _now();
    // Il minuto dopo si conta dall'epoca, non sull'orologio da muro: «il
    // minuto + 1» dell'ora locale saltava un'ora al cambio dell'ora legale
    // (alle 02:59 della prima volta era le 03:00 della seconda, e la pagina
    // restava ferma 61 minuti), e nell'ora vissuta due volte cadeva nel
    // passato, con un timer che ripartiva subito, all'infinito. Fra 1 e
    // 60000 ms, mai negativo.
    final wait = 60000 - now.millisecondsSinceEpoch % 60000;
    _timer = Timer(Duration(milliseconds: wait), () {
      if (!mounted) return;
      state = _now();
      _schedule();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

/// L'automazione appena creata o salvata, da illuminare una volta nella
/// lista. La scrive l'editor, la legge (e la azzera) la lista.
final automationHighlightProvider = StateProvider<String?>((ref) => null);

/// Una richiesta alla lista di prendere il fuoco: chi la fa aumenta il
/// numero, e la lista lo dà a quello che mostra (la riga del fermo di Tab,
/// o il pulsante del riquadro che ne ha preso il posto). Se la lista non ha
/// niente da prendere, lo prende «Nuova automazione» della pagina.
///
/// La fa il banner dei blocchi, quando il gesto che aveva il fuoco toglie
/// la sua riga e non resta niente del banner: prima il fuoco ricadeva su
/// «Nuova automazione», sopra il banner, e la tastiera tornava indietro.
final automationListFocusRequestProvider = StateProvider<int>((ref) => 0);

/// Com'è andata l'ultima esecuzione di un'automazione: la consegna dal log,
/// l'esito vero dal suo compito in background finché la coda lo tiene, e
/// dopo dalla memoria degli agenti, come lo storico (`lastRunOf` è la stessa
/// funzione). Null se non è mai partita.
///
/// La coda tiene solo gli ultimi cinquanta compiti finiti: prima, uscito il
/// compito, la riga tornava a «Affidata all'agente» e un fallimento non la
/// teneva più tra quelle da sistemare, mentre lo storico diceva com'era
/// finita.
///
/// La memoria si guarda solo per il compito di questa esecuzione, e solo
/// quando la coda non lo tiene più: la memoria si ricopia intera a ogni
/// esecuzione registrata, e senza il `select` sul suo nodo ogni compito di
/// ogni agente rifarebbe tutte le righe.
///
/// Di un compito fermo a chiedere si chiede anche se la coda lo sa
/// riprendere ([automationTaskResumableProvider]): dopo un riavvio no, e la
/// riga dice «fermata a chiedere», non «serve te · affidata».
final automationLastRunProvider = Provider.family<LastRun?, String>((
  ref,
  automationId,
) {
  final log = ref.watch(
    automationControllerProvider.select(
      (s) => latestLogOf(automationId, s.logs),
    ),
  );
  if (log == null) return null;
  final task = ref.watch(automationLastTaskProvider(automationId));
  final resumable = task?.status == TaskStatus.needsInput
      ? ref.watch(automationTaskResumableProvider(task!.id))
      : true;
  final remembered = task == null ? rememberedTaskIdOf(log) : null;
  final node = remembered == null
      ? null
      : ref
            .watch(
              knowledgeGraphProvider.select(
                (graph) => _MemoryNode(graph.nodeById(remembered)),
              ),
            )
            .node;
  return lastRunOf(
    log,
    task: task,
    memory: node == null ? null : AgentRunInfo.fromNode(node),
    resumable: resumable,
  );
});

/// Se la coda sa riprendere il compito [taskId], fermo a chiedere: ha il
/// punto da cui ripartire (`BackgroundAgentQueue.canResume`).
///
/// Il punto da cui ripartire la coda lo tiene in memoria: dopo un riavvio
/// ricarica il compito fermo a chiedere, ma il pannello degli agenti offre
/// solo «Ricomincia». Si rilegge quando cambia lo stato del compito: la coda
/// scrive il punto prima di dire che si è fermato, e lo toglie quando
/// riparte. E quando cambia `resumeRevision`: dopo un riavvio la run torna
/// dal disco con lo stato del compito già «Serve te».
final automationTaskResumableProvider = Provider.family<bool, String>((
  ref,
  taskId,
) {
  ref.watch(
    backgroundAgentQueueProvider.select(
      (q) => (
        q.tasks.where((t) => t.id == taskId).firstOrNull?.status,
        q.resumeRevision,
      ),
    ),
  );
  return ref.read(backgroundAgentQueueProvider.notifier).canResume(taskId);
});

/// Il nodo di un compito nella memoria degli agenti, uguale a un altro
/// quando ne ha le stesse proprietà: la memoria si ricopia intera a ogni
/// registrazione, e confrontati per identità i suoi nodi cambierebbero
/// tutti ogni volta.
@immutable
class _MemoryNode {
  const _MemoryNode(this.node);

  final GraphNode? node;

  @override
  bool operator ==(Object other) =>
      other is _MemoryNode &&
      other.node?.id == node?.id &&
      other.node?.label == node?.label &&
      mapEquals(other.node?.props, node?.props);

  @override
  int get hashCode => Object.hash(node?.id, node?.props.length);
}

/// Lo stato di un'automazione adesso: la sua riga, il suo gruppo, la sua
/// prossima esecuzione. Null se non c'è (più).
final automationRunStateProvider = Provider.family<AutomationRunState?, String>(
  (ref, automationId) {
    final automation = ref.watch(
      automationControllerProvider.select(
        (s) =>
            s.activeAutomations.where((a) => a.id == automationId).firstOrNull,
      ),
    );
    if (automation == null) return null;
    return automationRunState(
      automation,
      gate: ref.watch(automationGateProvider),
      now: ref.watch(automationClockProvider),
      lastRun: ref.watch(automationLastRunProvider(automationId)),
    );
  },
);

/// Il nome di adesso del telefono [deviceId] fra quelli collegati, come lo
/// mostra il PC (`phoneNameShown`); null se quel telefono non è più
/// collegato. Dalle impostazioni, non dall'attività: rinominato o
/// scollegato, la riga lo segue.
final automationPhoneNameProvider = Provider.family<String?, String>((
  ref,
  deviceId,
) {
  final name = ref.watch(
    extendedSettingsProvider.select(
      (s) => s.linkedDevices.where((d) => d.id == deviceId).firstOrNull?.name,
    ),
  );
  if (name == null) return null;
  final shown = phoneNameShown(name);
  // Collegato, ma senza un nome che si veda: come lo chiama l'appaiamento
  // quando il telefono non ne dà uno.
  return shown.isEmpty ? 'telefono' : shown;
});

/// Una riga della lista: l'automazione e il suo stato, calcolati insieme.
class AutomationRowData {
  final Automation automation;
  final AutomationRunState state;

  const AutomationRowData(this.automation, this.state);

  @override
  bool operator ==(Object other) =>
      other is AutomationRowData &&
      identical(other.automation, automation) &&
      other.state == state;

  @override
  int get hashCode => Object.hash(identityHashCode(automation), state);
}

/// Tutte le righe, nell'ordine in cui la pagina le mostra: per gruppo
/// («Da sistemare», «Attive», «Solo a mano», «In pausa»), e dentro un gruppo
/// le attive per prossima esecuzione, le altre per nome.
///
/// Il nome tiene fermo l'ordine: una riga non salta quando la modifichi o la
/// esegui. Le attive invece seguono il tempo, perché è quello che chiedi a
/// quel gruppo: cosa parte per prima.
final automationRowsProvider = Provider<List<AutomationRowData>>((ref) {
  final automations = ref.watch(
    automationControllerProvider.select((s) => s.activeAutomations),
  );
  final rows = <AutomationRowData>[
    for (final a in automations)
      if (ref.watch(automationRunStateProvider(a.id)) case final state?)
        AutomationRowData(a, state),
  ];
  rows.sort(_byPlace);
  return List.unmodifiable(rows);
});

int _byPlace(AutomationRowData a, AutomationRowData b) {
  final group = a.state.group.index.compareTo(b.state.group.index);
  if (group != 0) return group;
  if (a.state.group == AutomationGroup.active) {
    final an = a.state.nextRun;
    final bn = b.state.nextRun;
    if (an != null && bn != null && an != bn) return an.compareTo(bn);
    // Difensivo: un blocco globale toglie la prossima a tutte le attive.
    if (an == null && bn != null) return 1;
    if (an != null && bn == null) return -1;
  }
  final name = a.automation.name.toLowerCase().compareTo(
    b.automation.name.toLowerCase(),
  );
  return name != 0 ? name : a.automation.id.compareTo(b.automation.id);
}

/// Il riassunto della pagina e della barra laterale: «2 attive · prossima
/// oggi alle 20:00 · 1 da sistemare».
final automationsSummaryProvider = Provider<AutomationsSummary>(
  (ref) => summarizeAutomations([
    for (final row in ref.watch(automationRowsProvider)) row.state,
  ]),
);
