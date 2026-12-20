/// Le domande che gli agenti dell'ufficio fanno in background (O2) e le
/// risposte che la persona sta componendo.
///
/// *Scelta di Claude su delega (2026-11-13):* queste domande **non passano
/// dall'`InteractionBroker`**: con `sessionId` null comparirebbero in ogni
/// chat, e la voce le chiuderebbe subito. Hanno una bozza per `request.id`:
/// la Scheda risponde (un clic, o Ctrl+Invio), il pannello dei compiti e la
/// striscia riflettono la stessa bozza senza mai mandarla. Una domanda nuova
/// ha un id nuovo: una bozza vecchia non si applica mai a lei.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/background_task.dart';
import '../models/interaction.dart';
import '../models/interaction_draft.dart';
import '../services/background_agent_queue.dart' show ResumeLost;
import 'background_agents_provider.dart';

/// La risposta in composizione alla domanda `request.id`. In memoria: un
/// riavvio la perde, la domanda no (resta nel compito).
final backgroundAnswerDraftProvider =
    StateProvider.family<InteractionDraft, String>(
      (ref, requestId) => const InteractionDraft(),
    );

/// Un compito fermo a una domanda dell'ufficio: la domanda, se si può
/// riprendere da dove era ([canResume]) e, se no, perché ([lost]).
typedef PendingBackgroundAsk = ({
  BackgroundTask task,
  InteractionRequest request,
  bool canResume,
  ResumeLost? lost,
});

/// I compiti in «Serve te» che hanno una domanda leggibile, nell'ordine
/// della coda (il più vecchio prima).
final pendingBackgroundAsksProvider = Provider<List<PendingBackgroundAsk>>((
  ref,
) {
  final tasks = ref.watch(backgroundAgentQueueProvider).tasks;
  final queue = ref.read(backgroundAgentQueueProvider.notifier);
  return [
    for (final t in tasks)
      if (t.status == TaskStatus.needsInput)
        if (t.pendingAsk case final request?)
          (
            task: t,
            request: request,
            canResume: queue.canResume(t.id),
            lost: queue.resumeLostOf(t.id),
          ),
  ];
});
