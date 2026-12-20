import '../models/background_task.dart';
import '../models/run_verdict.dart';

/// Where a thread stands, as the person reads it: the same five words the
/// project's coordinator uses, plus «fermato».
///
/// Never saved: [threadStateOf] derives it from the thread and its latest
/// task each time, so the list, the panel and the phone cannot disagree.
enum ThreadState {
  /// Its task is queued or running.
  working,

  /// The agent stopped to ask, or a safety check refused the run: it needs
  /// the person.
  blocked,

  /// The task finished and the result waits for the person's review.
  reviewReady,

  /// The person accepted the result.
  done,

  /// The run broke, or the app was closed under it.
  failed,

  /// The person stopped it (or cancelled its task).
  stopped;

  static ThreadState? byName(String? name) {
    for (final v in values) {
      if (v.name == name) return v;
    }
    return null;
  }

  /// Still owes something to someone: shown first, and counted on the badge.
  bool get isOpen => this == working || this == blocked || this == reviewReady;
}

/// What the person decided about a thread. Only [ThreadResolution.open]
/// lets the task decide the state.
enum ThreadResolution {
  open,
  accepted,
  stopped;

  static ThreadResolution byName(String? name) {
    for (final v in values) {
      if (v.name == name) return v;
    }
    return open;
  }
}

/// How a code thread's branch stands against the main branch.
enum ThreadMerge {
  none,
  open,
  merged,
  conflict;

  static ThreadMerge byName(String? name) {
    for (final v in values) {
      if (v.name == name) return v;
    }
    return none;
  }
}

/// The kind of a thread's output.
enum ThreadOutputKind {
  /// A file, by its path relative to the project.
  file,

  /// An https link (a pull request, a page).
  link,

  /// A git branch of the project.
  branch;

  static ThreadOutputKind? byName(String? name) {
    for (final v in values) {
      if (v.name == name) return v;
    }
    return null;
  }
}

/// One thing a thread delivered.
class ThreadOutput {
  final ThreadOutputKind kind;
  final String ref;

  /// Display text; empty means «show [ref]».
  final String title;

  const ThreadOutput({required this.kind, required this.ref, this.title = ''});

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'ref': ref,
    if (title.isNotEmpty) 'title': title,
  };

  /// Null for a row this build cannot read: one bad output never drops the
  /// thread.
  static ThreadOutput? fromJson(Object? json) {
    if (json is! Map) return null;
    final kind = ThreadOutputKind.byName(json['kind']?.toString());
    final ref = json['ref']?.toString() ?? '';
    if (kind == null || ref.isEmpty) return null;
    return ThreadOutput(
      kind: kind,
      ref: ref,
      title: json['title']?.toString() ?? '',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ThreadOutput && other.kind == kind && other.ref == ref;

  @override
  int get hashCode => Object.hash(kind, ref);
}

/// The outputs a thread keeps, at most: the list is for the person to read,
/// not a log.
const int kThreadOutputsMax = 50;

/// The tasks a thread remembers, at most (one per round of work).
const int kThreadTasksMax = 30;

/// One piece of work of a project, with one goal: what the project's
/// coordinator opens and the person follows.
///
/// Immutable; the controller advances a thread by replacing it.
class ProjectThread {
  /// `th_<base36 millis>`, also safe in a file or branch name.
  final String id;
  final String projectPath;
  final String title;

  /// What the thread is for, in the words it was opened with.
  final String goal;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// The background tasks of the thread, oldest first; the last one drives
  /// the state.
  final List<String> taskIds;

  /// The last status seen of the last task: what the state falls back on
  /// once the queue has pruned the task from its history.
  final TaskStatus? lastTaskStatus;

  /// The last verdict seen of the last task, for the same reason.
  final RunVerdict? lastVerdict;

  final ThreadResolution resolution;
  final List<ThreadOutput> outputs;

  /// The thread's git branch, when it works on one.
  final String? branch;
  final ThreadMerge merge;

  /// The branch [branch] started from and merges into (`main`).
  final String? baseBranch;

  /// The thread's own copy of the project (a linked worktree in
  /// `~/BrainiacPlus/thread`), where its rounds work; null once merged, or
  /// for a thread without a branch.
  final String? worktree;

  /// Keys a newer build wrote: written back as they were.
  final Map<String, Object?> extra;

  const ProjectThread({
    required this.id,
    required this.projectPath,
    required this.title,
    required this.goal,
    required this.createdAt,
    required this.updatedAt,
    this.taskIds = const [],
    this.lastTaskStatus,
    this.lastVerdict,
    this.resolution = ThreadResolution.open,
    this.outputs = const [],
    this.branch,
    this.merge = ThreadMerge.none,
    this.baseBranch,
    this.worktree,
    this.extra = const {},
  });

  /// Where the thread's rounds work: its copy, or the project itself.
  String get workPath => worktree ?? projectPath;

  /// The task driving the state, if any.
  String? get latestTaskId => taskIds.isEmpty ? null : taskIds.last;

  ProjectThread copyWith({
    String? title,
    DateTime? updatedAt,
    List<String>? taskIds,
    TaskStatus? lastTaskStatus,
    RunVerdict? lastVerdict,
    ThreadResolution? resolution,
    List<ThreadOutput>? outputs,
    String? branch,
    ThreadMerge? merge,
    String? baseBranch,
    String? worktree,
    bool dropWorktree = false,
  }) => ProjectThread(
    id: id,
    projectPath: projectPath,
    title: title ?? this.title,
    goal: goal,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    taskIds: taskIds ?? this.taskIds,
    lastTaskStatus: lastTaskStatus ?? this.lastTaskStatus,
    lastVerdict: lastVerdict ?? this.lastVerdict,
    resolution: resolution ?? this.resolution,
    outputs: outputs ?? this.outputs,
    branch: branch ?? this.branch,
    merge: merge ?? this.merge,
    baseBranch: baseBranch ?? this.baseBranch,
    worktree: dropWorktree ? null : worktree ?? this.worktree,
    extra: extra,
  );

  /// A new round of work: [taskId] goes last and drives the state. A
  /// thread the person had closed opens again, as a message to a resolved
  /// thread does in the coordinator's world.
  ProjectThread withTask(String taskId, {required DateTime at}) {
    final ids = [...taskIds.where((t) => t != taskId), taskId];
    return ProjectThread(
      id: id,
      projectPath: projectPath,
      title: title,
      goal: goal,
      createdAt: createdAt,
      updatedAt: at,
      taskIds: ids.length > kThreadTasksMax
          ? ids.sublist(ids.length - kThreadTasksMax)
          : ids,
      lastTaskStatus: TaskStatus.queued,
      resolution: ThreadResolution.open,
      outputs: outputs,
      branch: branch,
      merge: merge,
      baseBranch: baseBranch,
      worktree: worktree,
      extra: extra,
    );
  }

  /// [found] added after the outputs already there, without repeats, the
  /// oldest dropped past [kThreadOutputsMax].
  ProjectThread withOutputs(Iterable<ThreadOutput> found, {DateTime? at}) {
    final merged = <ThreadOutput>[...outputs];
    for (final o in found) {
      if (!merged.contains(o)) merged.add(o);
    }
    if (merged.length == outputs.length) return this;
    return copyWith(
      outputs: merged.length > kThreadOutputsMax
          ? merged.sublist(merged.length - kThreadOutputsMax)
          : merged,
      updatedAt: at,
    );
  }

  static const _knownKeys = {
    'id',
    'projectPath',
    'title',
    'goal',
    'createdAt',
    'updatedAt',
    'taskIds',
    'lastTaskStatus',
    'lastVerdict',
    'resolution',
    'outputs',
    'branch',
    'merge',
    'baseBranch',
    'worktree',
  };

  Map<String, Object?> toJson() => {
    ...extra,
    'id': id,
    'projectPath': projectPath,
    'title': title,
    'goal': goal,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'taskIds': taskIds,
    if (lastTaskStatus != null) 'lastTaskStatus': lastTaskStatus!.name,
    if (lastVerdict != null) 'lastVerdict': lastVerdict!.name,
    'resolution': resolution.name,
    if (outputs.isNotEmpty) 'outputs': [for (final o in outputs) o.toJson()],
    if (branch != null) 'branch': branch,
    if (merge != ThreadMerge.none) 'merge': merge.name,
    if (baseBranch != null) 'baseBranch': baseBranch,
    if (worktree != null) 'worktree': worktree,
  };

  /// Throws [FormatException] when the row has no id or project: the store
  /// skips it. Anything else unreadable falls back to its default.
  factory ProjectThread.fromJson(Map<String, Object?> json) {
    final id = json['id']?.toString() ?? '';
    final projectPath = json['projectPath']?.toString() ?? '';
    if (!isThreadId(id) || projectPath.isEmpty) {
      throw const FormatException('thread without id or project');
    }
    final created =
        DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
        DateTime.now();
    final rawTasks = json['taskIds'];
    final rawOutputs = json['outputs'];
    final status = json['lastTaskStatus']?.toString();
    return ProjectThread(
      id: id,
      projectPath: projectPath,
      title: json['title']?.toString() ?? 'Thread',
      goal: json['goal']?.toString() ?? '',
      createdAt: created,
      updatedAt:
          DateTime.tryParse(json['updatedAt']?.toString() ?? '') ?? created,
      taskIds: [
        if (rawTasks is List)
          for (final t in rawTasks)
            if (t is String && t.isNotEmpty) t,
      ],
      lastTaskStatus: TaskStatus.values
          .where((s) => s.name == status)
          .firstOrNull,
      lastVerdict: RunVerdict.byName(json['lastVerdict']?.toString()),
      resolution: ThreadResolution.byName(json['resolution']?.toString()),
      outputs: [
        if (rawOutputs is List)
          for (final o in rawOutputs) ?ThreadOutput.fromJson(o),
      ],
      branch: switch (json['branch']) {
        final String b when b.isNotEmpty => b,
        _ => null,
      },
      merge: ThreadMerge.byName(json['merge']?.toString()),
      baseBranch: switch (json['baseBranch']) {
        final String b when b.isNotEmpty => b,
        _ => null,
      },
      worktree: switch (json['worktree']) {
        final String w when w.startsWith('/') => w,
        _ => null,
      },
      extra: {
        for (final e in json.entries)
          if (!_knownKeys.contains(e.key)) e.key: e.value,
      },
    );
  }
}

final _threadIdPattern = RegExp(r'^th_[a-z0-9]{1,32}$');

/// Whether [id] is a thread id: the only ids the store, the phone and a
/// branch name accept.
bool isThreadId(String id) => _threadIdPattern.hasMatch(id);

/// A new thread id from [now]; [taken] ids are skipped (two threads opened
/// in the same millisecond).
String newThreadId({DateTime? now, Set<String> taken = const {}}) {
  var ms = (now ?? DateTime.now()).millisecondsSinceEpoch;
  while (true) {
    final id = 'th_${ms.toRadixString(36)}';
    if (!taken.contains(id)) return id;
    ms++;
  }
}

/// The one rule for a thread's state. [task] is the thread's latest task
/// when the queue still has it; without it the last status seen decides.
ThreadState threadStateOf(ProjectThread thread, [BackgroundTask? task]) {
  switch (thread.resolution) {
    case ThreadResolution.accepted:
      return ThreadState.done;
    case ThreadResolution.stopped:
      return ThreadState.stopped;
    case ThreadResolution.open:
      break;
  }
  final live = task != null && task.id == thread.latestTaskId ? task : null;
  final status = live?.status ?? thread.lastTaskStatus;
  final verdict = live?.outcome?.verdict ?? thread.lastVerdict;
  if (status == null) return ThreadState.working;
  return switch (status) {
    TaskStatus.queued || TaskStatus.running => ThreadState.working,
    TaskStatus.needsInput => ThreadState.blocked,
    TaskStatus.completed => switch (verdict) {
      RunVerdict.failed => ThreadState.failed,
      RunVerdict.blocked => ThreadState.blocked,
      _ => ThreadState.reviewReady,
    },
    TaskStatus.failed || TaskStatus.interrupted => ThreadState.failed,
    TaskStatus.cancelled => ThreadState.stopped,
  };
}

/// [thread] with what the queue says of its latest [task]: status and
/// verdict saved, so the state survives the queue pruning the task. The
/// same thread when [task] is not its latest or nothing changed.
ProjectThread syncThreadWithTask(
  ProjectThread thread,
  BackgroundTask task, {
  required DateTime at,
}) {
  if (task.id != thread.latestTaskId) return thread;
  final verdict = task.outcome?.verdict;
  if (task.status == thread.lastTaskStatus && verdict == thread.lastVerdict) {
    return thread;
  }
  return ProjectThread(
    id: thread.id,
    projectPath: thread.projectPath,
    title: thread.title,
    goal: thread.goal,
    createdAt: thread.createdAt,
    updatedAt: at,
    taskIds: thread.taskIds,
    lastTaskStatus: task.status,
    // A new round clears the old verdict: the copy keeps null as null.
    lastVerdict: verdict,
    resolution: thread.resolution,
    outputs: thread.outputs,
    branch: thread.branch,
    merge: thread.merge,
    baseBranch: thread.baseBranch,
    worktree: thread.worktree,
    extra: thread.extra,
  );
}

/// Open threads first (blocked, then review, then working), the most
/// recently touched first inside each group, then the closed ones.
List<ProjectThread> sortThreads(
  List<ProjectThread> threads,
  ThreadState Function(ProjectThread) stateOf,
) {
  int rank(ThreadState s) => switch (s) {
    ThreadState.blocked => 0,
    ThreadState.reviewReady => 1,
    ThreadState.working => 2,
    ThreadState.failed => 3,
    ThreadState.done => 4,
    ThreadState.stopped => 5,
  };
  return [...threads]..sort((a, b) {
    final byState = rank(stateOf(a)).compareTo(rank(stateOf(b)));
    if (byState != 0) return byState;
    return b.updatedAt.compareTo(a.updatedAt);
  });
}
