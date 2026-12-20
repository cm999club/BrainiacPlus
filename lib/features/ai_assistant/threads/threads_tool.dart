import '../models/background_task.dart';
import 'project_thread.dart';
import 'project_threads_controller.dart';

/// What the `threads` tool of the project's coordinator reaches: the
/// threads of the chat's project. Null in an unattended run or a chat
/// without a project, where the tool refuses and says why.
abstract interface class ThreadsDesk {
  Future<List<ProjectThread>> list();
  ThreadState stateOf(ProjectThread thread);
  Future<ProjectThread> open({required String title, required String goal});
  Future<ProjectThread> message(String threadId, String text);
  Future<ProjectThread> resolve(String threadId, {required bool accepted});
}

/// [ThreadsDesk] on the app's controller, for one project.
class ControllerThreadsDesk implements ThreadsDesk {
  ControllerThreadsDesk(
    this._controller,
    this.projectPath, {
    required this.taskOf,
  });

  final ProjectThreadsController _controller;
  final String projectPath;

  /// The queue's task by id, when it still has it.
  final BackgroundTask? Function(String taskId) taskOf;

  @override
  Future<List<ProjectThread>> list() async {
    await _controller.load(projectPath);
    return _controller.current.of(projectPath);
  }

  @override
  ThreadState stateOf(ProjectThread thread) {
    final id = thread.latestTaskId;
    return threadStateOf(thread, id == null ? null : taskOf(id));
  }

  @override
  Future<ProjectThread> open({required String title, required String goal}) =>
      _controller.open(projectPath: projectPath, title: title, goal: goal);

  @override
  Future<ProjectThread> message(String threadId, String text) =>
      _controller.message(threadId, text);

  @override
  Future<ProjectThread> resolve(String threadId, {required bool accepted}) =>
      _controller.resolve(threadId, accepted: accepted);
}

/// The Italian word of each state, the same the person reads in the panel.
String threadStateLabel(ThreadState s) => switch (s) {
  ThreadState.working => 'lavora',
  ThreadState.blocked => 'serve te',
  ThreadState.reviewReady => 'da rivedere',
  ThreadState.done => 'fatto',
  ThreadState.failed => 'fallito',
  ThreadState.stopped => 'fermato',
};

/// The threads as the model reads them, open ones first.
String formatThreadList(
  List<ProjectThread> threads,
  ThreadState Function(ProjectThread) stateOf,
) {
  if (threads.isEmpty) {
    return 'Nessun thread in questo progetto. Se ne apre uno con '
        '{"tool":"threads","action":"open","name":"...","instruction":"..."}.';
  }
  final sorted = sortThreads(threads, stateOf);
  final buf = StringBuffer('Thread (${threads.length}):\n');
  for (final t in sorted) {
    buf.writeln(
      '• ${t.id} «${t.title}» — ${threadStateLabel(stateOf(t))} · '
      '${t.taskIds.length} giri\n  obiettivo: ${t.goal}',
    );
  }
  return buf.toString().trimRight();
}

/// The thread [query] names: its id, else its exact title, else the one
/// title that starts with it. Null when none or more than one fit.
ProjectThread? findThread(String query, List<ProjectThread> threads) {
  final q = query.trim();
  if (q.isEmpty) return null;
  for (final t in threads) {
    if (t.id == q) return t;
  }
  final lower = q.toLowerCase();
  final exact = threads.where((t) => t.title.toLowerCase() == lower).toList();
  if (exact.length == 1) return exact.single;
  if (exact.length > 1) return null;
  final prefix = threads
      .where((t) => t.title.toLowerCase().startsWith(lower))
      .toList();
  return prefix.length == 1 ? prefix.single : null;
}
