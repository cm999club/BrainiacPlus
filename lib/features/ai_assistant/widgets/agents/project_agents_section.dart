import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/l10n/l10n.dart';
import '../../../../core/theme/colors.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../controllers/background_agents_provider.dart';
import '../../models/background_task.dart';
import 'background_agents_panel.dart' show agentTaskAgo;

/// The project page, for whoever shows its background agents: the
/// conversations column, the header menu, the empty chat, the panel's
/// tiles. They open the agent's own panel through this; outside a project
/// page it is not there and none of them shows agents.
class ProjectAgentsScope extends InheritedWidget {
  const ProjectAgentsScope({
    super.key,
    required this.projectPath,
    required this.openTask,
    required this.openAll,
    required super.child,
  });

  final String projectPath;

  /// Opens the panel that shows what that agent is doing.
  final void Function(String taskId) openTask;

  /// Opens the list with every agent and the project's team.
  final VoidCallback openAll;

  static ProjectAgentsScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ProjectAgentsScope>();

  bool owns(BackgroundTask task) => isTaskOf(task, projectPath);

  @override
  bool updateShouldNotify(ProjectAgentsScope old) =>
      old.projectPath != projectPath;
}

bool isTaskOf(BackgroundTask task, String projectPath) {
  final path = task.projectPath?.trim() ?? '';
  return path.isNotEmpty && p.equals(path, projectPath);
}

/// The [projectPath]'s tasks in the order to look at them: working, queued,
/// waiting for the person, then the others by last thing done.
List<BackgroundTask> projectTasksOf(
  List<BackgroundTask> tasks,
  String projectPath,
) {
  int rank(BackgroundTask t) => switch (t.status) {
    TaskStatus.running => 0,
    TaskStatus.queued => 1,
    TaskStatus.needsInput => 2,
    _ => 3,
  };
  DateTime last(BackgroundTask t) => t.finishedAt ?? t.startedAt ?? t.createdAt;
  return [
    for (final t in tasks)
      if (isTaskOf(t, projectPath)) t,
  ]..sort((a, b) {
    final r = rank(a).compareTo(rank(b));
    return r != 0 ? r : last(b).compareTo(last(a));
  });
}

/// Whether the person has something to look at: it works, it asks, or it
/// ended without doing everything.
bool _calls(BackgroundTask t) =>
    t.isActive || t.status == TaskStatus.needsInput || t.partsLeft > 0;

/// The request in one line: its first line with words, without the marks of
/// a heading or a list.
String agentTaskTitle(BackgroundTask task) {
  for (final line in task.prompt.split('\n')) {
    final text = line.replaceFirst(RegExp(r'^[\s#>*•-]+'), '').trim();
    if (text.isNotEmpty) return text.characters.take(120).toString();
  }
  return task.prompt.trim();
}

/// How it is going, in plain words.
String agentTaskLine(
  BuildContext context,
  BackgroundTask task, {
  bool waitingForChat = false,
}) {
  final t = context.l10n;
  final when = agentTaskAgo(
    context,
    task.finishedAt ?? task.startedAt ?? task.createdAt,
  );
  if (task.partsLeft > 0) {
    return t.bvPartsLeft(task.partsLeft, task.teamSubtasks!.length);
  }
  return switch (task.status) {
    TaskStatus.running when waitingForChat => t.baWaitingChat,
    TaskStatus.running => t.bvWorking(task.stepCount),
    TaskStatus.queued => t.bvWaitsTurn,
    TaskStatus.needsInput => '${t.baNeedsYou} · $when',
    TaskStatus.completed => '${t.baDone} · $when',
    TaskStatus.failed => '${t.baFailed} · $when',
    TaskStatus.cancelled => '${t.baCancelled} · $when',
    TaskStatus.interrupted => '${t.baInterrupted} · $when',
  };
}

(IconData, Color) _markOf(BackgroundTask task) => task.partsLeft > 0
    ? (Icons.incomplete_circle, AppColors.systemOrange)
    : switch (task.status) {
        TaskStatus.running => (Icons.autorenew, HudTheme.accentGlow),
        TaskStatus.queued => (Icons.schedule, Colors.white70),
        TaskStatus.needsInput => (
          Icons.front_hand_outlined,
          AppColors.systemOrange,
        ),
        TaskStatus.completed => (Icons.check_circle, AppColors.systemGreen),
        TaskStatus.failed => (Icons.error_outline, AppColors.systemRed),
        TaskStatus.cancelled => (Icons.block, Colors.white54),
        TaskStatus.interrupted => (
          Icons.pause_circle_outline,
          AppColors.systemOrange,
        ),
      };

/// The state's sign: a small wheel while it works.
class AgentTaskMark extends StatelessWidget {
  final BackgroundTask task;
  final double size;
  const AgentTaskMark(this.task, {super.key, this.size = 16});

  @override
  Widget build(BuildContext context) {
    final (icon, color) = _markOf(task);
    if (task.status == TaskStatus.running) {
      return SizedBox.square(
        dimension: size,
        child: Padding(
          padding: const EdgeInsets.all(1.5),
          child: CircularProgressIndicator(strokeWidth: 2, color: color),
        ),
      );
    }
    return Icon(icon, size: size, color: color);
  }
}

/// «Agenti in background» on top of the project's conversations: who is
/// working on it and how it goes, one row each; a click shows what it is
/// doing. Nothing outside a project page.
class ProjectAgentsSection extends ConsumerWidget {
  final bool roomy;
  const ProjectAgentsSection({super.key, this.roomy = false});

  /// The rows before «Vedi tutti»: the conversations stay in sight.
  static const maxRows = 3;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = ProjectAgentsScope.maybeOf(context);
    if (scope == null) return const SizedBox.shrink();
    final state = ref.watch(backgroundAgentQueueProvider);
    final tasks = projectTasksOf(state.tasks, scope.projectPath);
    final elsewhere = state.activeCount - tasks.where((t) => t.isActive).length;
    final t = context.l10n;
    // Every one that calls, up to the limit; with none, the last one done.
    final calling = tasks.where(_calls).length;
    final shown = tasks.take(calling.clamp(1, maxRows)).toList();
    final quiet = TextStyle(
      fontSize: 12,
      height: 1.35,
      color: Colors.white.withValues(alpha: 0.6),
    );
    return Column(
      key: const ValueKey('project-agents-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 12, 4),
          child: Text(
            tasks.isEmpty
                ? t.bvAgentsCaps
                : '${t.bvAgentsCaps} · ${tasks.length}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10,
              letterSpacing: 1.8,
              fontWeight: FontWeight.w700,
              color: Colors.white.withValues(alpha: 0.6),
            ),
          ),
        ),
        if (tasks.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
            child: Text(t.bvNone, style: quiet),
          ),
        for (final task in shown)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
            child: _AgentRow(
              task: task,
              roomy: roomy,
              waitingForChat:
                  state.waitingForChat && task.status == TaskStatus.running,
              onTap: () => scope.openTask(task.id),
            ),
          ),
        if (elsewhere > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 2, 12, 2),
            child: Text(t.bvElsewhere(elsewhere), style: quiet),
          ),
        if (tasks.length > shown.length)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 10),
              child: TextButton(
                key: const ValueKey('project-agents-all'),
                onPressed: scope.openAll,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: HudTheme.accentGlow,
                  textStyle: Theme.of(
                    context,
                  ).textTheme.labelLarge?.copyWith(fontSize: 12),
                ),
                child: Text(t.bvSeeAll(tasks.length)),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
          child: Divider(
            height: 1,
            color: Colors.white.withValues(alpha: 0.08),
          ),
        ),
      ],
    );
  }
}

class _AgentRow extends StatelessWidget {
  final BackgroundTask task;
  final bool roomy;
  final bool waitingForChat;
  final VoidCallback onTap;
  const _AgentRow({
    required this.task,
    required this.roomy,
    required this.waitingForChat,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final title = agentTaskTitle(task);
    final line = agentTaskLine(context, task, waitingForChat: waitingForChat);
    final (_, color) = _markOf(task);
    return Tooltip(
      message: context.l10n.bvWatch,
      waitDuration: const Duration(milliseconds: 600),
      child: Semantics(
        button: true,
        label: '$title. $line',
        excludeSemantics: true,
        onTap: onTap,
        child: Material(
          color: _calls(task)
              ? color.withValues(alpha: 0.10)
              : Colors.white.withValues(alpha: 0.03),
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            key: ValueKey('project-agent-${task.id}'),
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: Padding(
              padding: EdgeInsets.fromLTRB(12, roomy ? 9 : 6, 6, roomy ? 9 : 6),
              child: Row(
                children: [
                  AgentTaskMark(task),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: roomy ? 14 : 13,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          line,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: roomy ? 12 : 11,
                            color: Colors.white.withValues(alpha: 0.7),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right,
                    size: 17,
                    color: Colors.white.withValues(alpha: 0.45),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The agents that call, as one small button for where the conversations
/// are hidden (the strip on the left of the chat).
class ProjectAgentsRailButton extends ConsumerWidget {
  const ProjectAgentsRailButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = ProjectAgentsScope.maybeOf(context);
    if (scope == null) return const SizedBox.shrink();
    final tasks = projectTasksOf(
      ref.watch(backgroundAgentQueueProvider.select((s) => s.tasks)),
      scope.projectPath,
    ).where(_calls).toList();
    if (tasks.isEmpty) return const SizedBox.shrink();
    final first = tasks.first;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: IconButton(
        key: const ValueKey('project-agents-rail'),
        tooltip: '${context.l10n.baTitle}: ${agentTaskLine(context, first)}',
        constraints: const BoxConstraints.tightFor(width: 34, height: 34),
        padding: EdgeInsets.zero,
        onPressed: () => scope.openTask(first.id),
        icon: AgentTaskMark(first, size: 18),
      ),
    );
  }
}

/// In the empty chat of a project where an agent already works: someone who
/// has just created it finds an empty page and does not know it started.
class ProjectAgentAtWork extends ConsumerWidget {
  const ProjectAgentAtWork({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = ProjectAgentsScope.maybeOf(context);
    if (scope == null) return const SizedBox.shrink();
    final state = ref.watch(backgroundAgentQueueProvider);
    final task = projectTasksOf(
      state.tasks,
      scope.projectPath,
    ).where(_calls).firstOrNull;
    if (task == null) return const SizedBox.shrink();
    final (_, color) = _markOf(task);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: color.withValues(alpha: 0.35)),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
            child: Row(
              children: [
                AgentTaskMark(task, size: 18),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        task.isActive
                            ? context.l10n.bvAtWork
                            : context.l10n.bvStoppedHalfway,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        agentTaskLine(
                          context,
                          task,
                          waitingForChat:
                              state.waitingForChat &&
                              task.status == TaskStatus.running,
                        ),
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.7),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  key: const ValueKey('empty-chat-watch-agent'),
                  onPressed: () => scope.openTask(task.id),
                  child: Text(context.l10n.bvWatch),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
