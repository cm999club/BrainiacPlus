import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/panel_windows.dart';
import '../../../core/services/notification_service.dart' show navigatorKey;
import '../../../routes/app_routes.dart';
import '../../../core/platform/window_bus.dart';
import '../../ai_assistant/controllers/background_agents_provider.dart';
import '../../ai_assistant/models/background_task.dart';

/// Topic names carried over the window bus.
abstract final class WindowTopics {
  static const agents = 'agents';
}

/// Action names a detached panel can ask the main window to perform.
abstract final class WindowActions {
  static const cancelTask = 'agents.cancel';
  static const retryTask = 'agents.retry';
  static const dismissTask = 'agents.dismiss';
  static const openProject = 'projects.open';
  static const dockDocument = 'document.dock';

  /// A detached window asks the main one to open a page of its own.
  static const openRoute = 'route.open';
}

/// The pages a detached window may open in the main one: the machine's
/// four. A route name crosses a process boundary, so it is checked against
/// a list instead of pushed as it comes.
const detachedOpenableRoutes = {
  AppRoutes.cpuDetail,
  AppRoutes.ramDetail,
  AppRoutes.gpuDetail,
  AppRoutes.diskDetail,
};

/// A project path a detached window asked the main window to open. The
/// dashboard shell listens and pushes the detail screen: the bus has no
/// BuildContext, the shell does.
final projectOpenRequestProvider = StateProvider<String?>((ref) => null);

/// A detached document asking to go back into its project's page: the
/// page with that [project] open picks it up and reopens [path] inline.
final documentDockRequestProvider =
    StateProvider<({String project, String path})?>((ref) => null);

/// The main window's end of the bus, alive for as long as the app is.
final mainWindowBusProvider = Provider<MainWindowBus>((ref) {
  final bus = MainWindowBus()..start();

  // A detached panel shows state but never owns it: every button it offers
  // turns into one of these, executed here, against the one real queue.
  bus
    ..onAction(
      WindowActions.cancelTask,
      (args) => _withId(args, (id) {
        ref.read(backgroundAgentQueueProvider.notifier).cancel(id);
      }),
    )
    ..onAction(
      WindowActions.retryTask,
      (args) => _withId(args, (id) {
        ref.read(backgroundAgentQueueProvider.notifier).retry(id);
      }),
    )
    ..onAction(
      WindowActions.dismissTask,
      (args) => _withId(args, (id) {
        ref.read(backgroundAgentQueueProvider.notifier).dismiss(id);
      }),
    )
    ..onAction(WindowActions.dockDocument, (args) {
      final project = args['project']?.toString() ?? '';
      final path = args['path']?.toString() ?? '';
      if (project.isEmpty || path.isEmpty) return;
      ref.read(documentDockRequestProvider.notifier).state = (
        project: project,
        path: path,
      );
      // Hidden, never closed: destroying a sub-window crashes the runner
      // (linux/runner/my_application.cc).
      final from = args['fromWindow'];
      if (from is int) hidePanelWindow(from);
    })
    ..onAction(WindowActions.openRoute, (args) {
      final route = args['route']?.toString();
      if (!detachedOpenableRoutes.contains(route)) return;
      navigatorKey.currentState?.pushNamed(route!);
    })
    ..onAction(WindowActions.openProject, (args) {
      final path = args['path']?.toString();
      if (path != null && path.isNotEmpty) {
        ref.read(projectOpenRequestProvider.notifier).state = path;
      }
    });

  ref.onDispose(bus.stop);
  return bus;
});

void _withId(Map<String, dynamic> args, void Function(String id) run) {
  final id = args['id']?.toString();
  if (id != null && id.isNotEmpty) run(id);
}

/// Mirrors the agent queue to every detached panel.
///
/// Watched (not read) so each change to the queue is pushed out: the whole
/// point of a detached runs panel is that it stays live while you work in
/// another window.
final agentsPublisherProvider = Provider<void>((ref) {
  final bus = ref.watch(mainWindowBusProvider);
  final state = ref.watch(backgroundAgentQueueProvider);
  bus.publish(WindowTopics.agents, encodeAgentsSnapshot(state.tasks));
});

/// The wire format for the runs list. Kept as a function so it can be tested
/// against the decoder without a window in sight.
Map<String, dynamic> encodeAgentsSnapshot(List<BackgroundTask> tasks) => {
  'tasks': [for (final task in tasks) task.toJson()],
};

/// Reads a snapshot back.
///
/// Anything unreadable becomes an empty list rather than an exception: a
/// panel that crashes on a malformed message is worse than one that shows
/// nothing, because the message came from another process and there is
/// nobody in this one to catch it.
List<BackgroundTask> decodeAgentsSnapshot(Object? payload) {
  if (payload is! Map) return const [];
  final raw = payload['tasks'];
  if (raw is! List) return const [];
  final tasks = <BackgroundTask>[];
  for (final item in raw) {
    if (item is! Map) continue;
    // An id is what every button on this panel sends back. BackgroundTask
    // .fromJson tolerates a missing one and hands back a task with an empty
    // id — which would render as a blank row whose "Annulla" cancels
    // nothing. Refusing it here is cheaper than explaining it later.
    if (item['id']?.toString().isNotEmpty != true) continue;
    try {
      tasks.add(BackgroundTask.fromJson(Map<String, dynamic>.from(item)));
    } catch (_) {
      // One unreadable entry must not hide the other twenty.
    }
  }
  return tasks;
}
