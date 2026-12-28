import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/glass/glass_kit.dart';
import '../controllers/chat_scope.dart' show chatTaskRunningProvider;
import '../research/context_field.dart';
import '../research/proposal_reload_token.dart';
import '../services/project_plan_service.dart';
import 'project/panel_chrome.dart';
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

  /// The line being rewritten in place: a step's index, or [_goalLine].
  int? _editing;
  static const _goalLine = -1;
  final _edited = TextEditingController();

  /// The step just taken away, until the plan changes again.
  ({int at, PlanStep step})? _removed;

  bool _hideDone = false;

  @override
  void initState() {
    super.initState();
    _newStep.addListener(() => reportUnsavedEdits(hasUnsavedEdits));
  }

  @override
  void dispose() {
    _newStep.dispose();
    _edited.dispose();
    super.dispose();
  }

  ProjectPlanController get _ctrl =>
      ref.read(projectPlanProvider(widget.projectPath).notifier);

  /// Takes [next] as the plan, and tells whoever summarises it.
  void _update(PlanChecklist next, {({int at, PlanStep step})? removed}) {
    _ctrl.update(next);
    setState(() {
      _removed = removed;
      _editing = null;
    });
    widget.onSaved?.call();
  }

  /// What was typed: one step, or a whole list pasted at once.
  void _add(PlanChecklist? plan) {
    final steps = planStepsIn(_newStep.text);
    if (steps.isEmpty) return;
    var next = plan ?? const PlanChecklist(goal: null, steps: []);
    for (final step in steps) {
      next = next.inserted(next.steps.length, step);
    }
    _newStep.clear();
    _update(next);
  }

  void _edit(int line, String text) => setState(() {
    _editing = line;
    _edited.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  });

  void _keepEdit(PlanChecklist plan) {
    final line = _editing;
    final text = _edited.text;
    if (line == null) return;
    if (line == _goalLine) return _update(plan.withGoal(text));
    // Emptied, or the list changed under the edit: the step stays as it was.
    if (text.trim().isEmpty || line >= plan.steps.length) {
      return setState(() => _editing = null);
    }
    _update(plan.edited(line, text));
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
    final removed = _removed;
    final t = context.l10n;

    return GlassPane(
      child: ProjectPanelBody(
        top: [
          ProjectPanelHeader(
            icon: AppIcons.plan,
            title: t.plTitle,
            hint: t.plSubtitle,
            trailing: ResearchHeaderTrailing(
              projectPath: widget.projectPath,
              field: ContextField.plan,
            ),
          ),
          ResearchStatusLine(
            projectPath: widget.projectPath,
            field: ContextField.plan,
          ),
          // A plan proposed by research or the agent: nothing changes until
          // the user accepts it. No «Modifica» here: the plan's steps are
          // edited in place once it is accepted.
          ProposalBanner(
            projectPath: widget.projectPath,
            field: ContextField.plan,
            onChanged: () {
              _ctrl.reload();
              widget.onSaved?.call();
            },
            reloadToken: proposalsToken,
          ),
        ],
        content: [
          if (plan == null)
            GlassEmpty(
              icon: AppIcons.plan,
              title: t.plEmptyTitle,
              text: t.plEmpty,
            )
          else ...[
            _progress(plan),
            _goal(plan),
            _now(plan, running: running),
            if (plan.doneCount > 0) _doneSwitch(),
          ],
        ],
        slivers: [
          if (plan != null)
            SliverReorderableList(
              itemCount: plan.steps.length,
              onReorderItem: (from, to) => _update(plan.moved(from, to)),
              proxyDecorator: (child, _, _) =>
                  GlassPane(child: Opacity(opacity: 0.95, child: child)),
              itemBuilder: (context, i) => KeyedSubtree(
                key: ValueKey('step-$i-${plan.steps[i].text}'),
                // Hidden, not left out: the others keep their numbers.
                child: _hideDone && plan.steps[i].done
                    ? const SizedBox(width: double.infinity)
                    : _step(plan, i, running: running),
              ),
            ),
        ],
        footer: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (removed != null && plan != null)
              GlassUndo(
                text: t.panelRemoved(removed.step.text),
                label: t.commonRestore,
                onUndo: () => _update(plan.inserted(removed.at, removed.step)),
              )
            else if (removed != null)
              GlassUndo(
                text: t.panelRemoved(removed.step.text),
                label: t.commonRestore,
                onUndo: () =>
                    _update(PlanChecklist(goal: null, steps: [removed.step])),
              ),
            _adder(plan),
          ],
        ),
      ),
    );
  }

  Widget _progress(PlanChecklist plan) {
    final value = plan.steps.isEmpty ? 0.0 : plan.doneCount / plan.steps.length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: GlassMeter(
        value: value,
        label: context.l10n.kitPlanDone(plan.doneCount, plan.steps.length),
        trailing: '${(value * 100).round()} %',
      ),
    );
  }

  /// A line rewritten in place: Enter keeps it, Esc leaves it as it was.
  Widget _editor(PlanChecklist plan, {String? hint}) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): () =>
          setState(() => _editing = null),
    },
    child: TextField(
      key: const Key('plan-edit'),
      controller: _edited,
      autofocus: true,
      minLines: 1,
      maxLines: 6,
      keyboardType: TextInputType.text,
      textInputAction: TextInputAction.done,
      style: const TextStyle(fontSize: 13.5),
      onSubmitted: (_) => _keepEdit(plan),
      decoration: InputDecoration(
        hintText: hint,
        isDense: true,
        suffixIcon: IconButton(
          tooltip: context.l10n.plSave,
          onPressed: () => _keepEdit(plan),
          icon: const Icon(AppIcons.check, size: 18),
        ),
      ),
    ),
  );

  Widget _goal(PlanChecklist plan) {
    if (_editing == _goalLine) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: _editor(plan, hint: context.l10n.plGoalHint),
      );
    }
    return GlassTile(
      key: const Key('plan-goal'),
      icon: AppIcons.timelineEnd,
      title: plan.goal ?? context.l10n.plGoal,
      subtitle: plan.goal == null
          ? context.l10n.plGoalHint
          : context.l10n.plGoal,
      trailing: const Padding(
        padding: EdgeInsets.all(8),
        child: Icon(AppIcons.edit, size: 16),
      ),
      margin: const EdgeInsets.only(bottom: 12),
      onTap: () => _edit(_goalLine, plan.goal ?? ''),
    );
  }

  /// The step the work is at, big, with what can be done about it.
  Widget _now(PlanChecklist plan, {required bool running}) {
    final t = context.l10n;
    final at = widget.runningStep ?? plan.nextOpen;
    if (at == null || at >= plan.steps.length) {
      return GlassSection(
        title: t.plAllDone,
        icon: AppIcons.checkCircle,
        tone: KitTone.done,
        child: Text(t.plAllDoneHint),
      );
    }
    final working = widget.runningStep == at;
    final open = plan.steps.length - plan.doneCount;
    return GlassSection(
      key: const Key('plan-now'),
      title: t.plNow(at + 1),
      icon: AppIcons.play,
      tone: KitTone.going,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            plan.steps[at].text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w600,
              height: 1.35,
            ),
          ),
          if (working || running)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                working ? t.plWorking : t.plBusy,
                style: const TextStyle(color: GlassInk.going, fontSize: 12.5),
              ),
            ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              GlassButton(
                key: const Key('plan-run-now'),
                label: t.plRunNow,
                icon: AppIcons.play,
                primary: true,
                busy: working,
                onPressed: running ? null : () => widget.onRunStep(at),
              ),
              GlassButton(
                key: const Key('plan-done-now'),
                label: t.plMarkDone,
                icon: AppIcons.check,
                onPressed: working ? null : () => _update(plan.markedDone(at)),
              ),
              if (open > 1)
                GlassButton(
                  key: const Key('plan-run-next'),
                  label: t.plRunNext,
                  icon: AppIcons.draftTokens,
                  tooltip: t.plRunNextHint,
                  onPressed: running ? null : widget.onRunNext,
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _doneSwitch() => Align(
    alignment: AlignmentDirectional.centerEnd,
    child: TextButton.icon(
      key: const Key('plan-hide-done'),
      onPressed: () => setState(() => _hideDone = !_hideDone),
      icon: Icon(
        _hideDone ? AppIcons.visibilityOn : AppIcons.visibilityOff,
        size: 16,
      ),
      label: Text(
        _hideDone ? context.l10n.plShowDone : context.l10n.plHideDone,
      ),
    ),
  );

  Widget _step(PlanChecklist plan, int i, {required bool running}) {
    final step = plan.steps[i];
    final isRunning = widget.runningStep == i;
    if (_editing == i) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: _editor(plan),
      );
    }
    return GlassTile(
      padding: const EdgeInsets.fromLTRB(6, 4, 4, 4),
      selected: isRunning,
      onTap: () => _edit(i, step.text),
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ReorderableDragStartListener(
            index: i,
            child: Semantics(
              label: context.l10n.plMove,
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Icon(AppIcons.grip, size: 16, color: GlassInk.soft),
                ),
              ),
            ),
          ),
          Checkbox(
            value: step.done,
            onChanged: (_) => _update(plan.toggled(i)),
          ),
        ],
      ),
      titleWidget: Text(
        '${i + 1}. ${step.text}',
        style: TextStyle(
          color: step.done ? GlassInk.soft : Colors.white,
          fontSize: 13.5,
          height: 1.35,
          decoration: step.done ? TextDecoration.lineThrough : null,
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isRunning)
            const Padding(
              padding: EdgeInsets.all(12),
              child: SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else if (!step.done)
            IconButton(
              tooltip: context.l10n.plRunStep,
              onPressed: running ? null : () => widget.onRunStep(i),
              icon: const Icon(AppIcons.play, size: 17),
            ),
          IconButton(
            tooltip: context.l10n.plRemoveStep,
            onPressed: isRunning
                ? null
                : () => _update(plan.removed(i), removed: (at: i, step: step)),
            icon: const Icon(AppIcons.close, size: 17),
          ),
        ],
      ),
    );
  }

  Widget _adder(PlanChecklist? plan) => GlassBar(
    actions: [
      TextField(
        key: const Key('plan-add'),
        controller: _newStep,
        minLines: 1,
        maxLines: 5,
        keyboardType: TextInputType.text,
        textInputAction: TextInputAction.done,
        style: const TextStyle(fontSize: 13.5),
        onSubmitted: (_) => _add(plan),
        decoration: InputDecoration(
          hintText: context.l10n.plAddStep,
          prefixIcon: const Icon(AppIcons.add, size: 18),
          suffixIcon: IconButton(
            tooltip: context.l10n.rlAdd,
            onPressed: () => _add(plan),
            icon: const Icon(AppIcons.arrowUp, size: 18),
          ),
        ),
      ),
    ],
  );
}
