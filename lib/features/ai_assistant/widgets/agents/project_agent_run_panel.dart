import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../tool_activity/tool_work_card.dart';
import '../../../../core/l10n/l10n.dart';
import '../../../../core/providers/inference_activity_provider.dart';
import '../../../../core/services/inference_activity.dart';
import '../../../../core/services/local_ai_presets.dart';
import '../../../../core/theme/colors.dart';
import '../../../../core/widgets/model_logo.dart';
import '../../../../routes/app_routes.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../settings/providers/loaded_model_provider.dart';
import '../../controllers/background_agents_provider.dart';
import '../../controllers/background_run_log.dart';
import '../../controllers/project_agents_provider.dart';
import '../../models/background_task.dart';
import '../../models/project_team.dart';
import '../../services/agent_turn.dart';
import '../chat/agent_turn_steps.dart';
import '../chat/markdown_text.dart';
import '../chat/neural_dashboard.dart';
import 'background_agents_panel.dart';
import 'project_agents_section.dart';

/// One background agent of a project, seen from inside: what it was asked,
/// what it is doing now, the steps it made, how it ended and what can be
/// done about it. The steps come from [backgroundRunLogProvider], drawn as
/// the chat draws its own.
class ProjectAgentRunPanel extends ConsumerWidget {
  final String projectPath;

  /// The task to show; null or gone = the first to look at.
  final String? taskId;
  final ValueChanged<String> onSelect;

  const ProjectAgentRunPanel({
    super.key,
    required this.projectPath,
    required this.taskId,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(backgroundAgentQueueProvider);
    final tasks = projectTasksOf(state.tasks, projectPath);
    final t = context.l10n;
    if (tasks.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            t.bvNothing,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, height: 1.4),
          ),
        ),
      );
    }
    final task = tasks.firstWhere(
      (x) => x.id == taskId,
      orElse: () => tasks.first,
    );
    final waiting = state.waitingForChat && task.status == TaskStatus.running;
    final view = ref.watch(
      backgroundRunLogProvider.select((runs) => runs[task.id]),
    );
    final running = task.status == TaskStatus.running;
    final turn = view == null || view.steps.isEmpty
        ? null
        : AgentTurn(
            steps: [for (final s in view.steps) parseAgentStep(s)],
            running: running,
          );
    final queue = ref.read(backgroundAgentQueueProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _head(context, task, tasks, waiting),
        Divider(height: 1, color: Colors.white.withValues(alpha: 0.08)),
        Expanded(
          child: SingleChildScrollView(
            key: ValueKey('agent-run-${task.id}'),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                BackgroundTaskActions(task: task, queue: queue, labelled: true),
                if (running && view != null) ...[
                  const SizedBox(height: 12),
                  _ModelLine(scope: view.activity.inferenceScope),
                  NeuralDashboard(activity: view.activity),
                ],
                if (view?.activity.inferenceScope case final scope?)
                  running
                      ? ToolWorkCards.live(scope: scope.id)
                      : ToolWorkCards.finished(
                          messageIds: [for (final s in view!.steps) s.id],
                          saved: const [],
                        ),
                ?_ending(context, task, turn),
                if (task.teamSubtasks case final parts?
                    when parts.isNotEmpty) ...[
                  _Title(t.bvParts),
                  _Parts(projectPath: projectPath, task: task),
                ],
                _Title(t.bvSteps),
                if (turn != null) ...[
                  if (view!.dropped > 0) _note(t.bvDropped(view.dropped)),
                  AgentTurnSteps(
                    key: ValueKey('agent-steps-${task.id}'),
                    turn: turn,
                  ),
                ] else if (task.isActive)
                  _note(t.bvNoStepsYet)
                else ...[
                  _note(t.bvStepsGone),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () =>
                          Navigator.of(context).pushNamed(AppRoutes.agentRuns),
                      child: Text(t.baHistory),
                    ),
                  ),
                ],
                _Title(t.bvRequest),
                _Request(key: ValueKey('request-${task.id}'), task.prompt),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _head(
    BuildContext context,
    BackgroundTask task,
    List<BackgroundTask> tasks,
    bool waiting,
  ) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
    child: Row(
      children: [
        AgentTaskMark(task, size: 20),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                agentTaskTitle(task),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                agentTaskLine(context, task, waitingForChat: waiting),
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.75),
                  fontSize: 12.5,
                ),
              ),
            ],
          ),
        ),
        if (tasks.length > 1)
          PopupMenuButton<String>(
            key: const ValueKey('agent-run-others'),
            tooltip: context.l10n.bvOthers,
            icon: const Icon(Icons.unfold_more, size: 18),
            onSelected: onSelect,
            itemBuilder: (context) => [
              for (final other in tasks)
                CheckedPopupMenuItem(
                  value: other.id,
                  checked: other.id == task.id,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        agentTaskTitle(other),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        agentTaskLine(context, other),
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Colors.white70,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
      ],
    ),
  );

  /// How it ended: what it did, what it asks, or what went wrong.
  Widget? _ending(BuildContext context, BackgroundTask task, AgentTurn? turn) {
    if (task.isActive) return null;
    final t = context.l10n;
    final summary = (task.summary ?? '').trim();
    final said = turn?.answer.trim() ?? '';
    final text = said.length > summary.length ? said : summary;
    final error = (task.error ?? '').trim();
    final asks = task.status == TaskStatus.needsInput;
    if (text.isEmpty && error.isEmpty) return null;
    final color = asks || task.partsLeft > 0
        ? AppColors.systemOrange
        : error.isNotEmpty
        ? AppColors.systemRed
        : AppColors.systemGreen;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Title(
          asks
              ? t.bvNeedsFromYou
              : text.isEmpty
              ? t.bvProblem
              : t.bvResult,
        ),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: color.withValues(alpha: 0.35)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (text.isNotEmpty) MarkdownText(text, fontSize: 13.5),
              if (error.isNotEmpty && !text.contains(error))
                SelectableText(
                  error,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
            ],
          ),
        ),
      ],
    );
  }

  static Widget _note(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text,
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.7),
        fontSize: 12.5,
        height: 1.4,
      ),
    ),
  );
}

class _Title extends StatelessWidget {
  final String text;
  const _Title(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 6),
    child: Text(
      text,
      style: const TextStyle(
        color: HudTheme.accentGlow,
        fontSize: 12.5,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

/// The parts of a team's work, with who does each and why one failed.
class _Parts extends ConsumerWidget {
  final String projectPath;
  final BackgroundTask task;
  const _Parts({required this.projectPath, required this.task});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final team = buildProjectTeam(
      projectPath: projectPath,
      agents:
          ref.watch(projectAgentsProvider(projectPath)).valueOrNull?.agents ??
          const [],
      tasks: const [],
      generalistName: context.l10n.baGeneralist,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final part in task.teamSubtasks!)
          TeamPartRow(part: part, team: team, why: true),
      ],
    );
  }
}

/// The model answering this run now, as its server says: the reserve engine
/// says so.
class _ModelLine extends ConsumerWidget {
  final InferenceScope? scope;
  const _ModelLine({required this.scope});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final meter = ref.watch(inferenceActivityProvider);
    final loaded = ref.watch(loadedQwenModelProvider).valueOrNull;
    return ValueListenableBuilder<InferenceActivitySnapshot>(
      valueListenable: meter,
      builder: (context, snapshot, _) {
        final call = snapshot.callOf(scope);
        if (call == null) return const SizedBox.shrink();
        final model = trueModelName(call.backendUrl, call.model, loaded);
        final engine = LocalAiPresets.labelForUrl(call.backendUrl);
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              ModelMark(model: model, size: 16, gap: 7),
              Expanded(
                child: Text(
                  call.reserve
                      ? context.l10n.bvModelReserve(model, engine)
                      : context.l10n.bvModel(model, engine),
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.75),
                    fontSize: 12.5,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// What was asked, whole: a long one opens on request.
class _Request extends StatefulWidget {
  final String text;
  const _Request(this.text, {super.key});

  @override
  State<_Request> createState() => _RequestState();
}

class _RequestState extends State<_Request> {
  static const _short = 320;
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final text = widget.text.trim();
    final long = text.length > _short;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SelectableText(
          long && !_open
              ? '${text.characters.take(_short).toString().trimRight()}…'
              : text,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.85),
            fontSize: 13,
            height: 1.45,
          ),
        ),
        if (long)
          TextButton(
            key: const ValueKey('agent-request-toggle'),
            onPressed: () => setState(() => _open = !_open),
            child: Text(
              _open ? context.l10n.bvShowLess : context.l10n.bvShowAll,
            ),
          ),
      ],
    );
  }
}
