// What a project button on the board does (spec 2026-10-26-dashboard-board
// §6.1): open the page, start it, chat in it, hand it to the agent, open its
// folder or its code graph. Every action checks first that the folder is
// still there: a project deleted while the app is open is read again, never
// opened.
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/platform/system_open.dart';
import '../../../ai_assistant/controllers/background_agents_provider.dart';
import '../../../ai_assistant/controllers/chat_scope.dart'
    show requestChatScope;
import '../../../ai_assistant/widgets/agents/background_agents_panel.dart'
    show showAgentsSheet;
import '../../controllers/chat_overlay_request_provider.dart';
import '../../controllers/projects_provider.dart';
import '../../layout/custom_panels.dart' show PanelButtonAction;
import '../../screens/code_graph_screen.dart';
import '../../services/project_runner.dart';
import '../../services/workspace_scanner.dart';
import '../../widgets/hud/projects_panel.dart';

/// Opens the page of a project: [autoRun] starts it there, [openFile] opens
/// that file in its code panel.
typedef ProjectPageOpener =
    void Function(
      BuildContext context,
      WidgetRef ref,
      WorkspaceProject project, {
      RunTarget? autoRun,
      String? openFile,
    });

/// Who opens a project page: [openProjectDetail]. A test records instead.
final projectPageOpenerProvider = Provider<ProjectPageOpener>(
  (ref) => openProjectDetail,
);

/// A project command asked from outside its page (a button of a panel on the
/// board): the page takes it once it is open, because the process lives and
/// dies with its console.
final pendingProjectButtonProvider =
    StateProvider<({String path, PanelButtonAction action})?>((ref) => null);

/// Opens a project folder in the file manager, the quoted path never run as
/// a command. A test records instead.
final projectFolderOpenerProvider = Provider<void Function(String path)>(
  (ref) =>
      (path) => openWithSystem(path),
);

/// Whether a project folder is still on disk. A test answers instead.
final projectDirExistsProvider = Provider<Future<bool> Function(String path)>(
  (ref) =>
      (path) => Directory(path).exists(),
);

/// The three projects modified last: by the latest of the folder's own date,
/// its git index and its HEAD log (what a commit or a checkout touches); a
/// path that is missing is skipped, a project with none of the three left
/// out. For the last-project tile while it has nothing else to show.
final recentlyModifiedProjectsProvider = FutureProvider<List<WorkspaceProject>>(
  (ref) async {
    final projects = await ref.watch(workspaceProjectsProvider.future);
    final dated = await Future.wait([
      for (final project in projects)
        _latestChange(project.path).then((at) => (project, at)),
    ]);
    final known = [
      for (final (project, at) in dated)
        if (at != null) (project, at),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    return [for (final (project, _) in known.take(3)) project];
  },
);

/// The latest modification among [path], its git index and its HEAD log;
/// null when none of them exists.
Future<DateTime?> _latestChange(String path) async {
  DateTime? latest;
  for (final candidate in [path, '$path/.git/index', '$path/.git/logs/HEAD']) {
    final stat = await FileStat.stat(candidate);
    if (stat.type == FileSystemEntityType.notFound) continue;
    if (latest == null || stat.modified.isAfter(latest)) {
      latest = stat.modified;
    }
  }
  return latest;
}

/// The project buttons of the board. Each one awaits [ensureExists] first.
abstract final class ProjectActions {
  /// Whether [p]'s folder is still there. When it is not, the project list
  /// is read again (only the list: [rescanProjects]) and a SnackBar says
  /// so.
  static Future<bool> ensureExists(
    BuildContext context,
    WidgetRef ref,
    WorkspaceProject p,
  ) async {
    // Taken before the wait: the tile can be gone when the answer lands.
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l10n = context.l10n;
    final exists = await ref.read(projectDirExistsProvider)(p.path);
    if (exists) return true;
    if (context.mounted) rescanProjects(ref);
    messenger?.showSnackBar(
      SnackBar(content: Text(l10n.projectFolderGone(p.title))),
    );
    return false;
  }

  /// The project's page; with [agentInProgress] (an agent's task queued,
  /// running or waiting there) the agents sheet over it, on that task.
  static Future<void> open(
    BuildContext context,
    WidgetRef ref,
    WorkspaceProject p, {
    bool agentInProgress = false,
  }) async {
    if (!await ensureExists(context, ref, p) || !context.mounted) return;
    ref.read(projectPageOpenerProvider)(context, ref, p);
    if (agentInProgress) unawaited(showAgentsSheet(context));
  }

  /// The project's page, started on Linux there: the tile never owns a
  /// process.
  static Future<void> run(
    BuildContext context,
    WidgetRef ref,
    WorkspaceProject p,
  ) async {
    if (!await ensureExists(context, ref, p) || !context.mounted) return;
    ref.read(projectPageOpenerProvider)(
      context,
      ref,
      p,
      autoRun: RunTarget.linux,
    );
  }

  /// The project's page, with [action] (Avvia · Compila · Test) started there.
  static Future<void> command(
    BuildContext context,
    WidgetRef ref,
    WorkspaceProject p,
    PanelButtonAction action,
  ) async {
    if (!await ensureExists(context, ref, p) || !context.mounted) return;
    ref.read(pendingProjectButtonProvider.notifier).state = (
      path: p.path,
      action: action,
    );
    ref.read(projectPageOpenerProvider)(context, ref, p);
  }

  /// The chat, scoped to the project (through the gate: with a task at work
  /// in the chat, the scope follows when it ends) and opened.
  static Future<void> chat(
    BuildContext context,
    WidgetRef ref,
    WorkspaceProject p,
  ) async {
    if (!await ensureExists(context, ref, p) || !context.mounted) return;
    requestChatScope(ref.read, p.path);
    ref.read(chatOverlayRequestProvider.notifier).state++;
  }

  /// Queues [prompt] for the background agent in the project; the new
  /// task's id, or null when nothing was queued (an empty prompt, a folder
  /// that is gone).
  static Future<String?> enqueueAgent(
    BuildContext context,
    WidgetRef ref,
    WorkspaceProject p,
    String prompt,
  ) async {
    if (!await ensureExists(context, ref, p) || !context.mounted) return null;
    final text = prompt.trim();
    if (text.isEmpty) return null;
    return ref
        .read(backgroundAgentQueueProvider.notifier)
        .enqueue(text, projectPath: p.path, words: text);
  }

  /// The project folder in the file manager.
  static Future<void> openFolder(
    BuildContext context,
    WidgetRef ref,
    WorkspaceProject p,
  ) async {
    if (!await ensureExists(context, ref, p) || !context.mounted) return;
    ref.read(projectFolderOpenerProvider)(p.path);
  }

  /// The project's code graph, full screen; a file it comes back with
  /// («Apri nell'editor») opens the page on that file.
  static Future<void> openGraph(
    BuildContext context,
    WidgetRef ref,
    WorkspaceProject p,
  ) async {
    if (!await ensureExists(context, ref, p) || !context.mounted) return;
    final file = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) =>
            CodeGraphScreen(projectPath: p.path, projectName: p.title),
      ),
    );
    if (file == null || !context.mounted) return;
    ref.read(projectPageOpenerProvider)(context, ref, p, openFile: file);
  }
}
