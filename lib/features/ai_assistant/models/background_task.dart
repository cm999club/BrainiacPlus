import 'person_order.dart';
import 'task_origin.dart';
import 'work_kit.dart';
import 'agent_mandate.dart';
import 'agent_ref.dart';
import 'autopilot_meter.dart';
import 'interaction.dart';
import 'run_verdict.dart';
import 'task_event.dart';

/// Lifecycle state of a background agent task.
enum TaskStatus {
  /// Waiting in the queue for the worker.
  queued,

  /// Currently being executed by the worker.
  running,

  /// Finished — the agent emitted `done` (or ran to a natural end).
  completed,

  /// Aborted by an error (backend down, exception, safety block).
  failed,

  /// Cancelled by the user.
  cancelled,

  /// Was queued/running when the app was killed; cannot be auto-resumed.
  interrupted,

  /// The autopilot stopped to ask: it needs something it may not grant
  /// itself, or it made no progress, or it reached a ceiling. Not finished,
  /// not failed: «Serve te».
  needsInput,
}

/// Progress of one subtask inside a team run — pending until its turn on the
/// single GPU, then running/done/failed. What the panel checklist renders.
/// `stopped`: the subtask ended without calling `done` (its step limit, an
/// unverified ending). It ran, but it did not finish, and the parent must
/// not read it as done.
enum TeamSubtaskStatus { pending, running, done, failed, stopped }

/// One entry of a team run's live checklist. Immutable like [BackgroundTask];
/// the orchestrator advances a subtask by replacing it via [copyWith].
class TeamSubtaskState {
  final String title;
  final String agentId;
  final TeamSubtaskStatus status;

  /// What the worker was asked, as the planner wrote it: with it «Riprendi»
  /// does this part again without planning the whole task a second time.
  /// Null in a task saved before 2026-12-26.
  final String? prompt;

  /// How it ended, in one line: what the parts after it are told, and why
  /// a failed one failed. Null until it ends.
  final String? note;

  /// The project files it wrote, relative to the project: where the parts
  /// after it find its work, a resumed one too.
  final List<String> files;

  const TeamSubtaskState({
    required this.title,
    required this.agentId,
    this.status = TeamSubtaskStatus.pending,
    this.prompt,
    this.note,
    this.files = const [],
  });

  TeamSubtaskState copyWith({
    TeamSubtaskStatus? status,
    String? note,
    List<String>? files,
  }) => TeamSubtaskState(
    title: title,
    agentId: agentId,
    status: status ?? this.status,
    prompt: prompt,
    note: note ?? this.note,
    files: files ?? this.files,
  );

  /// This part to be done again: how it ended the last time goes.
  TeamSubtaskState again() =>
      TeamSubtaskState(title: title, agentId: agentId, prompt: prompt);

  Map<String, dynamic> toJson() => {
    'title': title,
    'agentId': agentId,
    'status': status.name,
    if (prompt != null) 'prompt': prompt,
    if (note != null) 'note': note,
    if (files.isNotEmpty) 'files': files,
  };

  /// Unknown/absent status → pending: a persisted checklist we can no longer
  /// interpret is shown as not-yet-run rather than lying about progress.
  factory TeamSubtaskState.fromJson(Map<String, dynamic> json) {
    final name = json['status']?.toString();
    return TeamSubtaskState(
      title: (json['title'] ?? '').toString(),
      agentId: (json['agentId'] ?? '').toString(),
      status: TeamSubtaskStatus.values.firstWhere(
        (s) => s.name == name,
        orElse: () => TeamSubtaskStatus.pending,
      ),
      prompt: json['prompt'] as String?,
      note: json['note'] as String?,
      files: [
        if (json['files'] case final List<Object?> list)
          for (final f in list)
            if (f is String) f,
      ],
    );
  }
}

/// One background agent run: a request handed to the [BackgroundAgentQueue],
/// executed off the chat thread by a single worker.
///
/// Immutable; the queue advances a task by replacing it with [copyWith]. Step
/// contents are not stored here (they can be large and are already recorded
/// into the knowledge graph) — only a live [stepCount] and the final [summary].
class BackgroundTask {
  /// Stable id, `bgtask:<millis>`.
  final String id;

  /// The user's request driving the agentic run.
  final String prompt;

  /// Project the executor is scoped to, or null for the global sandbox.
  final String? projectPath;

  /// Whether the run is plan-only (writes/commands simulated).
  final bool planMode;

  /// Checks the run must have run and passed to count as delivered — a
  /// build task carries its new project's own verify.
  final List<String> requiredQa;

  final TaskStatus status;

  final DateTime createdAt;
  final DateTime? startedAt;
  final DateTime? finishedAt;

  /// Number of agent steps taken so far (updated live while running).
  final int stepCount;

  /// Loop iterations reported by the runner on completion.
  final int iterations;

  /// Whether the runner reported the task as fully completed.
  final bool completed;

  /// Final human-readable summary, when the run produced one.
  final String? summary;

  /// Error message when [status] is [TaskStatus.failed].
  final String? error;

  /// Live checklist of a team run's subtasks; null for a plain single run
  /// (which is what keeps the UI unchanged for non-team tasks).
  final List<TeamSubtaskState>? teamSubtasks;

  /// «Autopilota · segmento 2 di 8 · 12 di 90 min»: the margin left to a
  /// task the autopilot is driving. Null when it is not driving one.
  final String? autopilotLine;

  /// Why the run ended the way it did, once it has ended.
  ///
  /// [status] says what happened to the task; this says whether the result is
  /// trustworthy and why. "completed" and "completed without changing
  /// anything" are the same status and very different outcomes.
  final RunOutcome? outcome;

  /// The agent the task was handed to (the office of Workspace V.3D): a
  /// project's subagent or its generalist. Null: nobody in particular —
  /// the planner may build a team, as before.
  ///
  /// With an agent the run never takes the whole perimeter: it reads the
  /// agent again when it starts, on a resume too, and fails closed when
  /// the agent is not there to read (`TeamOrchestrator.execute`).
  final AgentRef? agent;

  /// How far the subagent of [agent] could go when the task first ran,
  /// pinned then and carried by «Riprova»: a later run reads the agent
  /// again and fails closed when it reads wider than this. Null: not run
  /// yet, or no subagent.
  final AgentMandate? agentMandate;

  /// What happened to the task and when, oldest first, at most
  /// [kTaskEventsMax]. Empty for a task saved before events existed: its
  /// timeline was not recorded, and nothing is made up for it.
  final List<TaskEvent> events;

  /// The question an office agent stopped to ask, as [InteractionRequest]
  /// JSON, kept raw: a field this build does not know is written back as it
  /// was. Read it with [pendingAsk].
  final Map<String, Object?>? pendingAskJson;

  /// How close this round came to the autopilot's ceilings. Null: no
  /// autopilot drove it.
  final AutopilotMeter? meter;

  /// Keys of the saved task this build does not know (a newer build wrote
  /// them): kept and written back as they were, never over a known key.
  final Map<String, Object?> extra;

  /// Who started the task: work a program started stays on the local
  /// engine even in a cloud project (spec 2026-11-20-cloud-engine-keys).
  final TaskOrigin origin;

  /// What the person themselves wrote to start it; null when a model or a
  /// program composed [prompt] (spec
  /// 2026-12-30-background-connector-approvals).
  final PersonOrder? order;

  /// The conversation (its session id, in [projectPath]) that handed the
  /// task over and hears how it ended. Null: no chat did.
  final String? chatSession;

  /// What the person lets this job use, as it was when the run started
  /// (spec 2026-12-30-automation-kit). Null: no choice was made.
  final WorkKit? kit;

  const BackgroundTask({
    required this.id,
    required this.prompt,
    required this.projectPath,
    required this.planMode,
    this.requiredQa = const [],
    required this.status,
    required this.createdAt,
    this.startedAt,
    this.finishedAt,
    this.stepCount = 0,
    this.iterations = 0,
    this.completed = false,
    this.summary,
    this.error,
    this.teamSubtasks,
    this.outcome,
    this.autopilotLine,
    this.agent,
    this.agentMandate,
    this.events = const [],
    this.pendingAskJson,
    this.meter,
    this.extra = const {},
    this.origin = TaskOrigin.person,
    this.order,
    this.chatSession,
    this.kit,
  });

  /// [pendingAskJson] read as a request; null when there is none or it does
  /// not read (the Scheda then shows [summary], as before).
  InteractionRequest? get pendingAsk {
    final json = pendingAskJson;
    if (json == null) return null;
    try {
      return InteractionRequest.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  /// The parts of a team run not done yet, once the run has ended: what
  /// «Riprendi» would do. 0 for a single run, or while it works.
  int get partsLeft => isActive
      ? 0
      : teamSubtasks?.where((s) => s.status != TeamSubtaskStatus.done).length ??
            0;

  /// Queued or running — i.e. still counts toward the "active" badge.
  bool get isActive =>
      status == TaskStatus.queued || status == TaskStatus.running;

  BackgroundTask copyWith({
    TaskStatus? status,
    DateTime? startedAt,
    DateTime? finishedAt,
    int? stepCount,
    int? iterations,
    bool? completed,
    String? summary,
    String? error,
    List<TeamSubtaskState>? teamSubtasks,
    RunOutcome? outcome,
    String? autopilotLine,
    AgentMandate? agentMandate,
    List<TaskEvent>? events,
    Map<String, Object?>? pendingAskJson,
    AutopilotMeter? meter,

    /// The question was answered, let go, or the round ended without one.
    bool clearPendingAsk = false,

    /// A new round has not measured anything yet.
    bool clearMeter = false,

    /// A task put back in the queue («Riprendi») has not finished yet.
    bool clearFinished = false,

    /// The reason it stopped the last time is not this round's.
    bool clearError = false,

    /// …and its new round has not said how much margin is left.
    bool clearAutopilotLine = false,
  }) {
    return BackgroundTask(
      id: id,
      prompt: prompt,
      projectPath: projectPath,
      planMode: planMode,
      requiredQa: requiredQa,
      status: status ?? this.status,
      createdAt: createdAt,
      startedAt: startedAt ?? this.startedAt,
      finishedAt: clearFinished ? null : (finishedAt ?? this.finishedAt),
      stepCount: stepCount ?? this.stepCount,
      iterations: iterations ?? this.iterations,
      completed: completed ?? this.completed,
      summary: summary ?? this.summary,
      error: clearError ? null : (error ?? this.error),
      teamSubtasks: teamSubtasks ?? this.teamSubtasks,
      outcome: outcome ?? this.outcome,
      autopilotLine: clearAutopilotLine
          ? null
          : (autopilotLine ?? this.autopilotLine),
      agent: agent,
      agentMandate: agentMandate ?? this.agentMandate,
      events: events ?? this.events,
      pendingAskJson: clearPendingAsk
          ? null
          : (pendingAskJson ?? this.pendingAskJson),
      meter: clearMeter ? null : (meter ?? this.meter),
      extra: extra,
      origin: origin,
      order: order,
      chatSession: chatSession,
      kit: kit,
    );
  }

  /// Every key [toJson] may write. [fromJson] keeps any other in [extra];
  /// these never go there, and [extra] never writes one of them.
  static const knownKeys = {
    'id',
    'prompt',
    'projectPath',
    'planMode',
    'requiredQa',
    'status',
    'createdAt',
    'startedAt',
    'finishedAt',
    'stepCount',
    'iterations',
    'completed',
    'summary',
    'error',
    'teamSubtasks',
    'outcome',
    'autopilotLine',
    'agent',
    'agentMandate',
    'events',
    'pendingAsk',
    'meter',
    'origin',
    'order',
    'chatSession',
    'kit',
  };

  Map<String, dynamic> toJson() => {
    // Unknown keys first, and never one of ours: a known key always wins.
    for (final e in extra.entries)
      if (!knownKeys.contains(e.key)) e.key: e.value,
    'id': id,
    'prompt': prompt,
    'projectPath': projectPath,
    'planMode': planMode,
    if (requiredQa.isNotEmpty) 'requiredQa': requiredQa,
    'status': status.name,
    'createdAt': createdAt.toIso8601String(),
    'startedAt': startedAt?.toIso8601String(),
    'finishedAt': finishedAt?.toIso8601String(),
    'stepCount': stepCount,
    'iterations': iterations,
    'completed': completed,
    'summary': summary,
    'error': error,
    if (teamSubtasks != null)
      'teamSubtasks': [for (final s in teamSubtasks!) s.toJson()],
    if (outcome != null) 'outcome': outcome!.toJson(),
    if (autopilotLine != null) 'autopilotLine': autopilotLine,
    if (agent != null) 'agent': agent!.toJson(),
    if (agentMandate != null) 'agentMandate': agentMandate!.toJson(),
    if (events.isNotEmpty) 'events': [for (final e in events) e.toJson()],
    if (pendingAskJson != null) 'pendingAsk': pendingAskJson,
    if (meter != null) 'meter': meter!.toJson(),
    if (origin != TaskOrigin.person) 'origin': origin.name,
    if (order != null) 'order': order!.toJson(),
    'chatSession': ?chatSession,
    'kit': ?kit?.toJson(),
  };

  factory BackgroundTask.fromJson(Map<String, dynamic> json) {
    return BackgroundTask(
      id: (json['id'] ?? '').toString(),
      prompt: (json['prompt'] ?? '').toString(),
      projectPath: json['projectPath'] as String?,
      planMode: json['planMode'] == true,
      requiredQa: json['requiredQa'] is List
          ? [for (final q in json['requiredQa'] as List) '$q']
          : const [],
      status: _statusFrom(json['status']),
      createdAt:
          DateTime.tryParse('${json['createdAt']}') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      startedAt: _dateOrNull(json['startedAt']),
      finishedAt: _dateOrNull(json['finishedAt']),
      stepCount: (json['stepCount'] as num?)?.toInt() ?? 0,
      iterations: (json['iterations'] as num?)?.toInt() ?? 0,
      completed: json['completed'] == true,
      summary: json['summary'] as String?,
      error: json['error'] as String?,
      teamSubtasks: _subtasksFrom(json['teamSubtasks']),
      outcome: RunOutcome.fromJson(
        json['outcome'] is Map
            ? Map<String, dynamic>.from(json['outcome'] as Map)
            : null,
      ),
      autopilotLine: json['autopilotLine'] as String?,
      agent: _agentFrom(json),
      agentMandate: json['agentMandate'] == null
          ? null
          : AgentMandate.fromJson(json['agentMandate']),
      events: _eventsFrom(json['events']),
      pendingAskJson: json['pendingAsk'] is Map
          ? {
              for (final e in (json['pendingAsk'] as Map).entries)
                '${e.key}': e.value,
            }
          : null,
      meter: AutopilotMeter.fromJson(json['meter']),
      origin: taskOriginOf(json['origin']),
      order: PersonOrder.fromJson(json['order']),
      chatSession: json['chatSession'] is String
          ? json['chatSession'] as String
          : null,
      kit: WorkKit.fromJson(json['kit']),
      extra: {
        for (final e in json.entries)
          if (!knownKeys.contains(e.key)) e.key: e.value,
      },
    );
  }

  /// Absent or non-list → none. An element that is not a map is skipped;
  /// one this build cannot read is kept raw ([TaskEvent.raw]).
  static List<TaskEvent> _eventsFrom(Object? raw) {
    if (raw is! List) return const [];
    return List.unmodifiable([for (final e in raw) ?TaskEvent.fromJson(e)]);
  }

  /// Absent → null, a task saved before the field: as before. Present but
  /// unreadable → [unreadableAgent], never null: a task handed to an agent
  /// that turned into one with no agent would run, on «Riprova», with the
  /// project's whole perimeter.
  static AgentRef? _agentFrom(Map<String, dynamic> json) {
    if (!json.containsKey('agent') || json['agent'] == null) return null;
    try {
      return AgentRef.fromJson(json['agent']);
    } on FormatException {
      return unreadableAgent;
    }
  }

  /// The agent of a task whose saved agent no longer reads: not
  /// [AgentRef.isValid], so its run fails closed, and it saves and reads
  /// back as itself.
  static const unreadableAgent = AgentRef(
    kind: AgentRefKind.project,
    projectPath: '',
  );

  /// Absent or non-list → null (single run); malformed entries are skipped so
  /// one bad element can't discard a whole persisted checklist.
  static List<TeamSubtaskState>? _subtasksFrom(Object? raw) {
    if (raw is! List) return null;
    return [
      for (final e in raw)
        if (e is Map<String, dynamic>) TeamSubtaskState.fromJson(e),
    ];
  }

  /// Unknown/absent status → [TaskStatus.interrupted]: a persisted task we can
  /// no longer make sense of is treated as one we can't safely resume.
  static TaskStatus _statusFrom(Object? raw) {
    final name = raw?.toString();
    for (final s in TaskStatus.values) {
      if (s.name == name) return s;
    }
    return TaskStatus.interrupted;
  }

  static DateTime? _dateOrNull(Object? raw) {
    if (raw == null) return null;
    return DateTime.tryParse(raw.toString());
  }
}
