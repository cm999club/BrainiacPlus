import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../controllers/background_agents_provider.dart';
import '../models/background_task.dart';
import 'project_threads_controller.dart';
import 'project_threads_store.dart';
import 'thread_branch.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// The threads of the projects, kept in step with the background queue:
/// each change of the queue's tasks reaches [ProjectThreadsController.syncTasks].
final projectThreadsProvider =
    StateNotifierProvider<ProjectThreadsController, ProjectThreadsState>((ref) {
      final queue = ref.read(backgroundAgentQueueProvider.notifier);
      final controller = ProjectThreadsController(
        storeFor: (projectPath) => ProjectThreadsStore(() async {
          final dir = await getApplicationSupportDirectory();
          return projectThreadsFileIn(Directory(dir.path), projectPath);
        }),
        enqueue: (prompt, {required projectPath}) =>
            queue.enqueue(prompt, projectPath: projectPath),
        makeCopy: (projectPath, thread) =>
            ref.read(threadBranchesProvider)?.prepare(projectPath, thread) ??
            Future.value(),
      );
      ref.listen(
        backgroundAgentQueueProvider.select((s) => s.tasks),
        (_, tasks) => controller.syncTasks(tasks),
        fireImmediately: true,
      );
      return controller;
    });

/// The queue's tasks, as the threads' UI reads them: one seam, so a panel
/// test does not build the whole queue.
final threadQueueTasksProvider = Provider<List<BackgroundTask>>(
  (ref) => ref.watch(backgroundAgentQueueProvider.select((s) => s.tasks)),
);

/// Stops a thread's running round: the queue's `cancel`.
final threadCancelTaskProvider = Provider<void Function(String taskId)>(
  (ref) => ref.read(backgroundAgentQueueProvider.notifier).cancel,
);

/// The git of the threads' branches; null without a HOME (no copies).
final threadBranchesProvider = Provider<ThreadBranches?>((ref) {
  final home = userHomeDir();
  if (home == null || !home.startsWith('/')) return null;
  return ThreadBranches(home: home);
});
