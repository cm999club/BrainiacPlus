import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/background_task.dart';
import 'project_thread.dart';
import 'project_threads_store.dart';
import 'thread_branch.dart';

/// Puts a thread's round of work in the background queue; returns the task
/// id. In the app: `BackgroundAgentQueue.enqueue`.
typedef ThreadTaskEnqueuer =
    String Function(String prompt, {required String projectPath});

/// Makes a thread's own copy of its project (phase 5); null when the
/// thread works in the project itself. In the app: [ThreadBranches.prepare].
typedef ThreadCopyMaker =
    Future<ThreadCopy?> Function(String projectPath, ProjectThread thread);

/// The threads of the projects opened so far, by project path.
class ProjectThreadsState {
  final Map<String, List<ProjectThread>> byProject;

  /// Projects whose file did not read: their list here is not the one on
  /// disk, and nothing is saved over it until the app reads it again.
  final Set<String> unreadable;

  const ProjectThreadsState({
    this.byProject = const {},
    this.unreadable = const {},
  });

  List<ProjectThread> of(String projectPath) =>
      byProject[projectPath] ?? const [];

  ProjectThread? find(String threadId) {
    for (final list in byProject.values) {
      for (final t in list) {
        if (t.id == threadId) return t;
      }
    }
    return null;
  }
}

/// Why a thread operation did not happen, in words the coordinator can
/// pass on.
class ThreadRefusal implements Exception {
  final String message;
  const ThreadRefusal(this.message);

  @override
  String toString() => message;
}

/// Longest title and message a thread takes: the coordinator writes them,
/// and a run's prompt is not the place for a novel.
const int kThreadTitleMax = 80;
const int kThreadTextMax = 4000;

/// Opens, feeds and closes the threads of a project — the coordinator's
/// hands (spec 2026-12-02-project-threads, phase 2).
///
/// A thread does no work itself: each round is one task of the background
/// queue, which runs one at a time on the single GPU. [syncTasks] keeps the
/// threads in step with what the queue says of their tasks, so the state
/// survives the queue pruning its history.
class ProjectThreadsController extends StateNotifier<ProjectThreadsState> {
  ProjectThreadsController({
    required ProjectThreadsStore Function(String projectPath) storeFor,
    required ThreadTaskEnqueuer enqueue,
    ThreadCopyMaker? makeCopy,
    DateTime Function()? now,
  }) : _storeFor = storeFor,
       _enqueue = enqueue,
       _makeCopy = makeCopy,
       _now = now ?? DateTime.now,
       super(const ProjectThreadsState());

  final ProjectThreadsStore Function(String projectPath) _storeFor;
  final ThreadTaskEnqueuer _enqueue;
  final ThreadCopyMaker? _makeCopy;
  final DateTime Function() _now;
  final Map<String, ProjectThreadsStore> _stores = {};
  final Map<String, Future<void>> _loads = {};

  /// What the controller knows now, for readers outside the widget tree.
  ProjectThreadsState get current => state;

  ProjectThreadsStore _store(String projectPath) =>
      _stores.putIfAbsent(projectPath, () => _storeFor(projectPath));

  /// Reads [projectPath]'s threads once; later calls wait on the same read.
  Future<void> load(String projectPath) =>
      _loads.putIfAbsent(projectPath, () => _read(projectPath));

  Future<void> _read(String projectPath) async {
    List<ProjectThread> threads;
    var unreadable = false;
    try {
      threads = [
        for (final t in await _store(projectPath).load())
          if (t.projectPath == projectPath) t,
      ];
    } on FormatException {
      // Messo da parte come `.bad-<ms>` dallo store: il posto è libero.
      threads = const [];
    } on Object {
      threads = const [];
      unreadable = true;
    }
    if (!mounted) return;
    state = ProjectThreadsState(
      byProject: {...state.byProject, projectPath: threads},
      unreadable: unreadable
          ? {...state.unreadable, projectPath}
          : ({...state.unreadable}..remove(projectPath)),
    );
  }

  /// Opens a thread for [goal] and queues its first round.
  Future<ProjectThread> open({
    required String projectPath,
    required String title,
    required String goal,
  }) async {
    await load(projectPath);
    if (state.unreadable.contains(projectPath)) {
      throw const ThreadRefusal(
        'Non riesco a leggere i thread di questo progetto: '
        'un thread nuovo andrebbe perso.',
      );
    }
    final cleanTitle = _clip(title.trim(), kThreadTitleMax);
    final cleanGoal = _clip(goal.trim(), kThreadTextMax);
    if (cleanGoal.isEmpty) {
      throw const ThreadRefusal('Un thread ha bisogno di un obiettivo.');
    }
    final at = _now();
    final taken = {for (final t in state.of(projectPath)) t.id};
    var thread = ProjectThread(
      id: newThreadId(now: at, taken: taken),
      projectPath: projectPath,
      title: cleanTitle.isEmpty ? _clip(cleanGoal, 48) : cleanTitle,
      goal: cleanGoal,
      createdAt: at,
      updatedAt: at,
    );
    ThreadCopy? copy;
    try {
      copy = await _makeCopy?.call(projectPath, thread);
    } on Object {
      // Al meglio: senza copia il thread lavora nel progetto, come prima.
      copy = null;
    }
    if (copy != null) {
      thread = thread.copyWith(
        branch: copy.branch,
        baseBranch: copy.baseBranch,
        worktree: copy.path,
        merge: ThreadMerge.open,
        outputs: [
          ThreadOutput(kind: ThreadOutputKind.branch, ref: copy.branch),
        ],
      );
    }
    final taskId = _enqueue(
      threadTaskPrompt(thread, null),
      projectPath: thread.workPath,
    );
    final started = thread.withTask(taskId, at: at);
    await _put(started);
    return started;
  }

  /// Sends [text] to the thread: a new round of work with the thread's
  /// goal in front. A closed thread opens again.
  Future<ProjectThread> message(String threadId, String text) async {
    final thread = state.find(threadId);
    if (thread == null) {
      throw ThreadRefusal('Nessun thread «$threadId».');
    }
    final clean = _clip(text.trim(), kThreadTextMax);
    if (clean.isEmpty) {
      throw const ThreadRefusal('Il messaggio è vuoto.');
    }
    if (threadStateOf(thread) == ThreadState.working) {
      throw ThreadRefusal(
        'Il thread «${thread.title}» sta già lavorando: '
        'il messaggio va mandato quando ha finito il giro in corso.',
      );
    }
    final taskId = _enqueue(
      threadTaskPrompt(thread, clean),
      projectPath: thread.workPath,
    );
    final next = thread.withTask(taskId, at: _now());
    await _put(next);
    return next;
  }

  /// The person's decision: [accepted] closes the thread as done, else as
  /// stopped. Does not cancel a running task: the caller does, with the
  /// queue.
  Future<ProjectThread> resolve(
    String threadId, {
    required bool accepted,
  }) async {
    final thread = state.find(threadId);
    if (thread == null) {
      throw ThreadRefusal('Nessun thread «$threadId».');
    }
    final next = thread.copyWith(
      resolution: accepted
          ? ThreadResolution.accepted
          : ThreadResolution.stopped,
      updatedAt: _now(),
    );
    // Not read back from the state: the app may close during the save.
    await _put(next);
    return next;
  }

  /// What happened to the thread's branch: [ThreadMerge.merged] closes the
  /// thread as done and forgets its copy (gone with the merge); a conflict
  /// leaves it open, for a new round to sort out.
  Future<ProjectThread> setMerge(String threadId, ThreadMerge merge) async {
    final thread = state.find(threadId);
    if (thread == null) {
      throw ThreadRefusal('Nessun thread «$threadId».');
    }
    final merged = merge == ThreadMerge.merged;
    final next = thread.copyWith(
      merge: merge,
      resolution: merged ? ThreadResolution.accepted : null,
      dropWorktree: merged,
      updatedAt: _now(),
    );
    await _put(next);
    return next;
  }

  /// Brings the loaded threads in step with the queue's [tasks]; saves only
  /// the projects that changed.
  Future<void> syncTasks(List<BackgroundTask> tasks) async {
    final byId = {for (final t in tasks) t.id: t};
    final changed = <String, List<ProjectThread>>{};
    final at = _now();
    for (final entry in state.byProject.entries) {
      var touched = false;
      final next = [
        for (final thread in entry.value)
          if (byId[thread.latestTaskId] case final task?)
            () {
              final synced = syncThreadWithTask(thread, task, at: at);
              if (!identical(synced, thread)) touched = true;
              return synced;
            }()
          else
            thread,
      ];
      if (touched) changed[entry.key] = next;
    }
    if (changed.isEmpty) return;
    state = ProjectThreadsState(
      byProject: {...state.byProject, ...changed},
      unreadable: state.unreadable,
    );
    for (final entry in changed.entries) {
      await _save(entry.key);
    }
  }

  Future<void> _put(ProjectThread thread) async {
    final list = [
      for (final t in state.of(thread.projectPath))
        if (t.id != thread.id) t,
      thread,
    ];
    state = ProjectThreadsState(
      byProject: {...state.byProject, thread.projectPath: list},
      unreadable: state.unreadable,
    );
    await _save(thread.projectPath);
  }

  Future<void> _save(String projectPath) async {
    // A list that did not read is not the one on disk: never saved over it.
    if (state.unreadable.contains(projectPath)) return;
    try {
      await _store(projectPath).save(state.of(projectPath));
    } on Object {
      // Al meglio: il thread resta in memoria, il prossimo salvataggio
      // riprova con la lista intera.
    }
  }

  static String _clip(String s, int max) =>
      s.length <= max ? s : '${s.substring(0, max - 1).trimRight()}…';
}

/// The prompt of one round of a thread: its goal always in front, so a
/// later round never works without knowing what the thread is for.
String threadTaskPrompt(ProjectThread thread, String? message) {
  final buf = StringBuffer()
    ..writeln('Thread «${thread.title}» del progetto.')
    ..writeln('Obiettivo: ${thread.goal}');
  if (thread.worktree != null && thread.branch != null) {
    buf.writeln(
      'Lavori in una copia del progetto, sul ramo ${thread.branch} '
      '(partito da ${thread.baseBranch}): fai commit lì del tuo lavoro. La '
      'persona lo rivede e lo unisce lei; non cambiare ramo e non '
      'pubblicare.',
    );
  }
  if (message != null) {
    buf
      ..writeln()
      ..writeln('Nuovo messaggio per questo thread: $message');
  }
  return buf.toString().trimRight();
}
