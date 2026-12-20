import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/providers/inference_activity_provider.dart';
import '../../ai_assistant/controllers/background_agents_provider.dart';
import '../../ai_assistant/knowledge/agent_runs_provider.dart';
import '../../ai_assistant/knowledge/knowledge_graph_controller.dart';
import '../../ai_assistant/models/agent_ref.dart';
import '../../dashboard/controllers/run_overlay_providers.dart';
import '../office/curriculum.dart';
import '../office/office_live.dart';
import '../office/phase_dwell.dart';
import '../office/presence.dart';

/// The clock of the phase's dwell: time since the app started. Tests may
/// replace it.
final officePhaseClockProvider = Provider<Duration Function()>((ref) {
  final sw = Stopwatch()..start();
  return () => sw.elapsed;
});

/// The phase of the active background task's open model call, in the
/// office's words («legge», «pensa», «scrive», «usa run»); null when no
/// task is at work or its call is not open.
///
/// It listens to the meter and changes only when the words do: a model
/// writing at any speed does not rebuild the office, a new phase does. A
/// word stays at least [kPhaseDwell] ([PhaseDwell]): a phase of a few
/// milliseconds is not lost, and the tag does not flicker. A new active
/// task starts with a fresh dwell.
final officePhaseProvider = Provider<String?>((ref) {
  final activeId = ref.watch(
    backgroundAgentQueueProvider.select((s) => s.activeId),
  );
  if (activeId == null) return null;
  final meter = ref.watch(inferenceActivityProvider);
  final clock = ref.watch(officePhaseClockProvider);
  final owner = ref
      .read(backgroundAgentQueueProvider.notifier)
      .inferenceOwnerOf(activeId);
  final dwell = PhaseDwell();
  Timer? recheck;
  // Il tempo non torna mai indietro, e quando scatta l'attesa è passata
  // almeno quella: così l'attesa vale anche sotto un orologio finto.
  var last = Duration.zero;
  String? read() {
    final call = meter.value.ownOpen(owner);
    return call == null ? null : officePhaseWord(call.phase, call.toolNames);
  }

  String? offer({Duration? due}) {
    var now = clock();
    if (now < last) now = last;
    if (due != null && now < due) now = due;
    last = now;
    final r = dwell.offer(read(), now);
    recheck?.cancel();
    recheck = null;
    final wait = r.recheckIn;
    if (wait != null) {
      final at = now + wait;
      recheck = Timer(wait, () {
        final next = offer(due: at);
        if (next != ref.state) ref.state = next;
      });
    }
    return r.shown;
  }

  void changed() {
    final next = offer();
    if (next != ref.state) ref.state = next;
  }

  meter.addListener(changed);
  ref.onDispose(() {
    meter.removeListener(changed);
    recheck?.cancel();
  });
  return offer();
});

/// Where the stopped tasks the person has seen are remembered: a comfort of
/// who looks, not of the queue.
const kOfficeSeenPrefsKey = 'workspace3d_seen_failed_v1';

/// The ids of the stopped tasks («Fermo») whose Scheda the person opened,
/// oldest first, at most [kOfficeSeenMax]. Until then a stopped task stays
/// on its agent ([officeTasks]); after, it ages like any outcome.
class OfficeSeenController extends StateNotifier<List<String>> {
  OfficeSeenController() : super(const []) {
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(kOfficeSeenPrefsKey) ?? const [];
      if (!mounted) return;
      // Quello visto mentre si leggeva resta, dopo i salvati.
      var next = <String>[];
      for (final id in [...saved, ...state]) {
        next = seenWith(next, id);
      }
      state = List.unmodifiable(next);
    } catch (_) {
      // Preferenze irraggiungibili: vale per questa sessione.
    }
  }

  /// The person opened the Scheda of stopped task [id].
  Future<void> see(String id) async {
    if (state.contains(id)) return;
    state = List.unmodifiable(seenWith(state, id));
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(kOfficeSeenPrefsKey, state);
    } catch (_) {
      // Vale per questa sessione anche se il disco rifiuta.
    }
  }
}

final officeSeenProvider =
    StateNotifierProvider<OfficeSeenController, List<String>>(
      (ref) => OfficeSeenController(),
    );

/// What every agent of the office is doing, derived from the queue (each
/// task adapted by [officeTaskOf]) and from the phase of the active call.
/// An agent missing from the map is free. At most one is «al lavoro».
final officePresenceProvider = Provider<Map<AgentRef, AgentPresence>>((ref) {
  final queue = ref.watch(backgroundAgentQueueProvider);
  // Un esito resta qualche minuto: l'orologio delle run batte ogni dieci.
  final now = ref.watch(runClockProvider).valueOrNull ?? DateTime.now();
  return derivePresence(
    tasks: officeTasks(
      queue.tasks,
      activeId: queue.activeId,
      waitingForChat: queue.waitingForChat,
      now: now,
      seen: ref.watch(officeSeenProvider).toSet(),
    ),
    activeId: queue.activeId,
    phase: ref.watch(officePhaseProvider),
  );
});

/// The last five runs of [agent], newest first, from the run history: the
/// ones [runIsOf] it (its id, its project, never a team's parent).
final officeAgentRunsProvider = Provider.family<List<AgentRunInfo>, AgentRef>(
  (ref, agent) => [
    for (final r in ref.watch(agentRunsProvider))
      if (runIsOf(r, agent)) r,
  ].take(5).toList(growable: false),
);

/// The «curriculum» of [agent]: its runs still in memory, by outcome, with
/// the median times. The memory's cap tells when older runs are gone.
final officeAgentCurriculumProvider =
    Provider.family<AgentCurriculum, AgentRef>(
      (ref, agent) => curriculumOf(
        ref.watch(agentRunsProvider),
        agent,
        cap: ref.read(knowledgeGraphProvider.notifier).maxTaskNodes,
      ),
    );
