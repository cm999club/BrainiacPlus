/// The office's live layer: the queue's tasks as the office sees them, the
/// model's phase in words, how each seat stands right now and what is
/// worth saying aloud when that changes
/// (docs/superpowers/specs/2026-11-12-workspace-office-design.md, «Dati
/// derivati» and «Affidare, seguire, rispondere»). Derived, never saved;
/// pure Dart: the providers feed it, the widgets lay it out.
library;

import '../../../core/services/inference_call.dart' show InferencePhase;
import '../../ai_assistant/models/agent_ref.dart';
import '../../ai_assistant/models/background_task.dart';
import 'presence.dart';
import 'roster.dart';

/// How long a finished task still shows on its agent («Finito», and
/// «Fermo» once seen): a few minutes, then the workstation is ready again.
const kOfficeOutcomeKeep = Duration(minutes: 10);

/// How the office reads a task's status. An interrupted task (the app
/// closed under it) did not finish: it is stopped.
OfficeTaskStatus officeStatusOf(TaskStatus status) => switch (status) {
  TaskStatus.queued => OfficeTaskStatus.queued,
  TaskStatus.running => OfficeTaskStatus.running,
  TaskStatus.needsInput => OfficeTaskStatus.needsInput,
  TaskStatus.completed => OfficeTaskStatus.done,
  TaskStatus.failed || TaskStatus.interrupted => OfficeTaskStatus.failed,
  TaskStatus.cancelled => OfficeTaskStatus.cancelled,
};

/// [task] as the office sees it. [waitingForChat]: it is the active task
/// and waits for the chat to let go of the GPU.
OfficeTask officeTaskOf(BackgroundTask task, {bool waitingForChat = false}) {
  final status = officeStatusOf(task.status);
  return OfficeTask(
    id: task.id,
    agent: task.agent,
    projectPath: task.projectPath,
    status: status,
    waitingForChat: waitingForChat,
    stepCount: task.stepCount,
    autopilotLine: task.autopilotLine,
    // Chi si ferma a chiedere tiene la domanda nel riassunto.
    askText: task.status == TaskStatus.needsInput ? task.summary : null,
    // Le domande di un agente dell'ufficio (O2): la striscia le conta.
    questions: task.status == TaskStatus.needsInput
        ? task.pendingAsk?.questions.length ?? 0
        : 0,
    error: switch (task.status) {
      TaskStatus.failed => task.error,
      TaskStatus.interrupted => 'interrotto: l\'app si è chiusa',
      _ => null,
    },
    subtasks: [
      for (final s in task.teamSubtasks ?? const <TeamSubtaskState>[])
        (agentId: s.agentId, status: s.status.name),
    ],
  );
}

/// The queue's [tasks] (oldest first) as the office sees them at [now]: an
/// outcome older than [keep] is gone, so its agent reads ready again. A task
/// waiting for you never ages out: it is still waiting. A stopped task
/// («Fermo»: failed, or cut by the app closing) stays until the person has
/// opened its Scheda — its id in [seen] — and only then ages like the rest:
/// a bad outcome does not fade away unread.
List<OfficeTask> officeTasks(
  List<BackgroundTask> tasks, {
  String? activeId,
  bool waitingForChat = false,
  required DateTime now,
  Duration keep = kOfficeOutcomeKeep,
  Set<String> seen = const {},
}) => [
  for (final t in tasks)
    if (!_aged(t, now, keep, seen))
      officeTaskOf(t, waitingForChat: waitingForChat && t.id == activeId),
];

/// How many seen stopped tasks are remembered: the oldest go first.
const kOfficeSeenMax = 200;

/// [seen] (oldest first) with [id] seen now: at the end, once, and at most
/// [max] ids — the oldest go.
List<String> seenWith(
  List<String> seen,
  String id, {
  int max = kOfficeSeenMax,
}) {
  final next = [
    for (final s in seen)
      if (s != id) s,
    id,
  ];
  return next.length <= max ? next : next.sublist(next.length - max);
}

bool _aged(BackgroundTask t, DateTime now, Duration keep, Set<String> seen) {
  switch (t.status) {
    case TaskStatus.queued || TaskStatus.running || TaskStatus.needsInput:
      return false;
    case TaskStatus.failed || TaskStatus.interrupted when !seen.contains(t.id):
      return false;
    case TaskStatus.completed ||
        TaskStatus.failed ||
        TaskStatus.interrupted ||
        TaskStatus.cancelled:
      final at = t.finishedAt;
      return at == null || now.difference(at) > keep;
  }
}

/// The model's phase as the office says it: «legge», «pensa», «scrive»,
/// «usa» and the tool. [tools] are the tools the open call has named so far.
String officePhaseWord(InferencePhase phase, List<String> tools) =>
    switch (phase) {
      InferencePhase.reading => 'legge',
      InferencePhase.thinking => 'pensa',
      InferencePhase.writing => 'scrive',
      InferencePhase.calling =>
        tools.isEmpty ? 'usa uno strumento' : 'usa ${tools.last}',
    };

/// How [seat] stands right now: a workstation whose agent does not read or
/// is gone says so; a seated one takes its presence from [presence], free
/// when it has nothing to say.
AgentPresence seatPresence(
  OfficeSeat seat,
  Map<AgentRef, AgentPresence> presence,
) => switch (seat.state) {
  SeatState.unreadable => AgentPresence(
    PresenceKind.unreadable,
    line: seat.problems.firstOrNull,
  ),
  SeatState.orphan => AgentPresence(
    PresenceKind.orphan,
    line: seat.problems.firstOrNull,
  ),
  SeatState.seated => presence[seat.ref] ?? AgentPresence.free,
};

/// Whether [p] is a task still on its way (in line, at work, waiting).
bool _live(AgentPresence? p) => switch (p?.kind) {
  PresenceKind.queued ||
  PresenceKind.working ||
  PresenceKind.waitingForChat => true,
  _ => false,
};

/// What to say aloud when the office goes from [before] to [after]: only
/// the passages that matter — it started, it needs you, it finished, it
/// stopped, a task of an agent at work waits for you (once, when the first
/// one does). An outcome is said only for a task that was seen on its way,
/// so opening the room on old results says nothing. [nameOf] names an
/// agent of the office; null leaves it out (no workstation, no voice).
List<String> presenceAnnouncements(
  Map<AgentRef, AgentPresence> before,
  Map<AgentRef, AgentPresence> after,
  String? Function(AgentRef ref) nameOf,
) {
  final said = <String>[];
  for (final MapEntry(key: ref, value: now) in after.entries) {
    final name = nameOf(ref);
    if (name == null) continue;
    final old = before[ref];
    final sameTask = old?.taskId == now.taskId;
    switch (now.kind) {
      case PresenceKind.working when old?.kind != PresenceKind.working:
        said.add('«$name» è al lavoro.');
      case PresenceKind.needsYou when _live(old) && sameTask:
        said.add('«$name» si è fermato: serve te.');
      case PresenceKind.done when _live(old) && sameTask:
        said.add('«$name» ha finito.');
      case PresenceKind.failed when _live(old) && sameTask:
        said.add('«$name» è fermo.');
      default:
        break;
    }
    if (old != null && old.alsoNeedsYou == 0 && now.alsoNeedsYou > 0) {
      said.add('«$name» ha un compito che aspetta te.');
    }
  }
  return said;
}
