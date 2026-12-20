import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../dashboard/widgets/hud/hud_theme.dart';
import '../controllers/chat_scope.dart' show chatTaskRunningProvider;
import '../research/context_field.dart';
import '../research/proposal_reload_token.dart';
import '../services/project_plan_service.dart';
import 'project/proposal_banner.dart';
import 'project/unsaved_edits.dart';
import 'project/research_button.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The plan of one project, read from and written to `.brainiac/plan.md`.
class ProjectPlanController extends StateNotifier<PlanChecklist?> {
  final String projectPath;
  final ProjectPlanService _service;

  ProjectPlanController(
    this.projectPath, [
    this._service = const ProjectPlanService(),
  ]) : super(_service.load(projectPath));

  void reload() => state = _service.load(projectPath);

  void update(PlanChecklist next) {
    state = next;
    try {
      _service.save(projectPath, next);
    } catch (_) {
      // Read-only folder: the edit lives until the page closes.
    }
  }
}

final projectPlanProvider = StateNotifierProvider.autoDispose
    .family<ProjectPlanController, PlanChecklist?, String>(
      (ref, path) => ProjectPlanController(path),
    );

/// The project's plan as steps you tick, edit and run.
///
/// Plan mode used to end in a paragraph of prose: nothing to tick, nothing
/// to run one piece at a time. Here each step has «Esegui» (it goes to the
/// agent with the plan as context, and is ticked when the run ends well),
/// and «Esegui i prossimi» walks the open steps in order on the serial
/// queue, stopping at the first that doesn't.
class ProjectPlanPanel extends ConsumerStatefulWidget {
  final String projectPath;

  /// Index of the step being run right now, if any.
  final int? runningStep;

  /// The chat is busy — a reply being written, or a task. A step asked
  /// now would not start: one thing at a time per chat.
  final bool chatBusy;
  final void Function(int index) onRunStep;
  final VoidCallback onRunNext;

  /// Called after the plan changed through this panel — a step added,
  /// edited, ticked, moved or removed, or a proposed plan accepted — so
  /// whoever summarises the plan elsewhere (the Kit card) can read it again.
  final VoidCallback? onSaved;

  /// Told whether the «Aggiungi un passo…» field holds a step not added yet
  /// (see [ReportsUnsavedEdits]): the screen asks before it closes the window.
  final ValueNotifier<bool>? dirty;

  const ProjectPlanPanel({
    super.key,
    required this.projectPath,
    required this.onRunStep,
    required this.onRunNext,
    this.runningStep,
    this.chatBusy = false,
    this.onSaved,
    this.dirty,
  });

  @override
  ConsumerState<ProjectPlanPanel> createState() => _ProjectPlanPanelState();
}

class _ProjectPlanPanelState extends ConsumerState<ProjectPlanPanel>
    with ReportsUnsavedEdits<ProjectPlanPanel> {
  @override
  ValueNotifier<bool>? get unsavedEditsNotifier => widget.dirty;

  /// A step typed and not added: the only draft this panel holds (the steps
  /// themselves are saved as they change).
  @override
  bool get hasUnsavedEdits => _newStep.text.trim().isNotEmpty;

  final _newStep = TextEditingController();

  @override
  void initState() {
    super.initState();
    _newStep.addListener(() => reportUnsavedEdits(hasUnsavedEdits));
  }

  @override
  void dispose() {
    _newStep.dispose();
    super.dispose();
  }

  ProjectPlanController get _ctrl =>
      ref.read(projectPlanProvider(widget.projectPath).notifier);

  /// Takes [next] as the plan, and tells whoever summarises it.
  void _update(PlanChecklist next) {
    _ctrl.update(next);
    widget.onSaved?.call();
  }

  void _add(PlanChecklist? plan) {
    final text = _newStep.text.trim();
    if (text.isEmpty) return;
    _update((plan ?? const PlanChecklist(goal: null, steps: [])).added(text));
    _newStep.clear();
  }

  Future<void> _edit(PlanChecklist plan, int i) async {
    final c = TextEditingController(text: plan.steps[i].text);
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.plStepN(i + 1)),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLines: null,
          onSubmitted: (v) => Navigator.of(context).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(context.l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(c.text),
            child: Text(context.l10n.plSave),
          ),
        ],
      ),
    );
    c.dispose();
    if (text != null && text.trim().isNotEmpty) {
      _update(plan.edited(i, text));
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = ref.watch(projectPlanProvider(widget.projectPath));
    // A research that ends, a chat run that ends and a background task of
    // this project that ends can all leave a proposal: their shared token
    // is the banner's reload token, so it reads the proposals again then
    // and not on every rebuild of the panel. It must not be re-keyed
    // instead: a review open behind the research would lose its banner,
    // and with it the news that the plan changed.
    final proposalsToken = ref.watch(
      proposalReloadTokenProvider(widget.projectPath),
    );
    // Also a task the chat started by itself, from the composer: a step
    // started beside it ran as a second task that «Ferma» could not reach.
    // And a reply being written: ▶ stayed on and did nothing, silently.
    final running =
        widget.runningStep != null ||
        widget.chatBusy ||
        ref.watch(chatTaskRunningProvider);
    final muted = TextStyle(
      color: Colors.white.withValues(alpha: 0.7),
      fontSize: 12,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: ResearchButton(
            projectPath: widget.projectPath,
            field: ContextField.plan,
          ),
        ),
        ResearchStatusLine(
          projectPath: widget.projectPath,
          field: ContextField.plan,
          margin: const EdgeInsets.only(bottom: 8),
        ),
        // A plan proposed by research or the agent: nothing changes until
        // the user accepts it. No «Modifica» here: the plan's steps are
        // edited in place once it is accepted.
        ProposalBanner(
          projectPath: widget.projectPath,
          field: ContextField.plan,
          margin: const EdgeInsets.only(bottom: 8),
          onChanged: () {
            _ctrl.reload();
            widget.onSaved?.call();
          },
          reloadToken: proposalsToken,
        ),
        if (plan == null)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              context.l10n.plEmpty,
              style: muted.copyWith(height: 1.5),
            ),
          )
        else ...[
          if (plan.goal != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Text(
                plan.goal!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
            ),
          Row(
            children: [
              Text(
                '${plan.doneCount}/${plan.steps.length} fatti',
                style: muted,
              ),
              const Spacer(),
              FilledButton.icon(
                onPressed: running || plan.nextOpen == null
                    ? null
                    : widget.onRunNext,
                icon: const Icon(Icons.playlist_play_rounded, size: 18),
                label: Text(context.l10n.plRunNext),
                style: FilledButton.styleFrom(
                  backgroundColor: HudTheme.accent,
                  foregroundColor: Colors.white,
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Expanded(
            child: ReorderableListView.builder(
              buildDefaultDragHandles: false,
              itemCount: plan.steps.length,
              onReorderItem: (from, to) => _update(plan.moved(from, to)),
              itemBuilder: (context, i) {
                final step = plan.steps[i];
                final isRunning = widget.runningStep == i;
                return Material(
                  key: ValueKey('step-$i-${step.text}'),
                  color: Colors.transparent,
                  child: Row(
                    children: [
                      ReorderableDragStartListener(
                        index: i,
                        child: Icon(
                          Icons.drag_indicator,
                          size: 18,
                          color: Colors.white.withValues(alpha: 0.6),
                        ),
                      ),
                      Checkbox(
                        value: step.done,
                        onChanged: (_) => _update(plan.toggled(i)),
                      ),
                      Expanded(
                        child: InkWell(
                          onTap: () => _edit(plan, i),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Text(
                              '${i + 1}. ${step.text}',
                              style: TextStyle(
                                color: step.done
                                    ? Colors.white.withValues(alpha: 0.6)
                                    : Colors.white,
                                fontSize: 13,
                                decoration: step.done
                                    ? TextDecoration.lineThrough
                                    : null,
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (isRunning)
                        const Padding(
                          padding: EdgeInsets.all(10),
                          child: SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      else
                        IconButton(
                          tooltip: context.l10n.plRunStep,
                          onPressed: running || step.done
                              ? null
                              : () => widget.onRunStep(i),
                          icon: const Icon(Icons.play_arrow_rounded),
                          color: HudTheme.ok,
                        ),
                      IconButton(
                        tooltip: context.l10n.plRemoveStep,
                        onPressed: isRunning
                            ? null
                            : () => _update(plan.removed(i)),
                        icon: const Icon(Icons.close, size: 18),
                        color: Colors.white.withValues(alpha: 0.6),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
        if (plan == null) const Spacer(),
        TextField(
          controller: _newStep,
          style: const TextStyle(color: Colors.white, fontSize: 13),
          decoration: InputDecoration(
            hintText: context.l10n.plAddStep,
            isDense: true,
            prefixIcon: Icon(Icons.add, size: 18),
          ),
          onSubmitted: (_) => _add(plan),
        ),
      ],
    );
  }
}
