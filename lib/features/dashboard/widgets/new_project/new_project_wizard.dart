import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/project_creation_controller.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../hud/hud_theme.dart';
import 'plan_draft.dart';
import 'step_idea.dart';
import 'step_creation.dart';
import 'step_plan.dart';
import '../../controllers/window_bus_provider.dart';

enum WizardStep {
  idea('Idea'),
  plan('Piano'),
  creation('Creazione');

  final String label;
  const WizardStep(this.label);
}

/// The new-project wizard: «1 Idea · 2 Piano · 3 Creazione». A dialog on
/// a desktop window, a full-screen page below 600 px (the detached 480 px
/// window included).
class NewProjectWizard extends ConsumerStatefulWidget {
  final Proposer? proposer;

  /// Full-screen layout: «Passo 1 di 3 · Idea» instead of the step strip.
  final bool compact;

  const NewProjectWizard({super.key, this.proposer, this.compact = false});

  /// [resume]: open on the last creation (the toast's «Dettagli») instead
  /// of starting a new project.
  static Future<void> show(
    BuildContext context, {
    Proposer? proposer,
    bool resume = false,
  }) {
    final container = ProviderScope.containerOf(context, listen: false);
    // A finished creation is history: this is a new project. (Here, not
    // in initState: a provider can't change while the tree builds.)
    if (!resume) container.read(projectCreationProvider.notifier).reset();
    final open = container.read(newProjectWizardOpenProvider.notifier);
    open.state = true;
    return _present(context, proposer).whenComplete(() => open.state = false);
  }

  static Future<void> _present(BuildContext context, Proposer? proposer) {
    final size = MediaQuery.sizeOf(context);
    if (size.width < 600) {
      return Navigator.of(context).push(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => Scaffold(
            backgroundColor: Neon.night,
            body: CosmicBackdrop(
              child: SafeArea(
                child: NewProjectWizard(proposer: proposer, compact: true),
              ),
            ),
          ),
        ),
      );
    }
    return showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Neon.night,
        insetPadding: const EdgeInsets.all(24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Neon.magenta.withValues(alpha: 0.45)),
        ),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: math.min(1040, size.width - 48),
          height: math.min(760, size.height - 48),
          child: CosmicBackdrop(
            focus: const Alignment(0.7, -1.1),
            child: NewProjectWizard(proposer: proposer),
          ),
        ),
      ),
    );
  }

  @override
  ConsumerState<NewProjectWizard> createState() => _NewProjectWizardState();
}

class _NewProjectWizardState extends ConsumerState<NewProjectWizard> {
  WizardStep _step = WizardStep.idea;
  IdeaResult _idea = const IdeaResult();

  /// The Plan as the user left it, made from [_idea]: back to Idea and on
  /// again with the same words and type hands it back; a new idea drops it.
  PlanDraft? _draft;

  /// Piano has been shown for [_idea]. False only in a wizard opened fresh
  /// (or reopened on a creation): it has an empty idea and no plan yet.
  bool _planned = false;

  /// «Cambia nome e riprova»: Piano opens on the name.
  bool _focusName = false;

  @override
  void initState() {
    super.initState();
    // Reopened while a creation runs (the ghost row), or on its outcome
    // (the toast): show it.
    if (ref.read(projectCreationProvider).phase != CreationPhase.idle) {
      _step = WizardStep.creation;
    }
  }

  void _go(WizardStep step) => setState(() => _step = step);

  void _ideaChosen(IdeaResult idea) {
    // StepIdea hands back [_idea] itself when the words and type are still
    // its own; anything else is a new idea, asked again, and its plan starts
    // from the idea.
    if (!identical(idea, _idea)) {
      _draft = null;
      _idea = idea;
    }
    _planned = true;
    _focusName = false;
    _go(WizardStep.plan);
  }

  /// Back to Piano after a creation that stopped. This wizard made the plan
  /// itself, so Piano gets its draft, or the idea it was seeded from, and
  /// the Idea step stays as it is. Only a wizard opened afresh on the
  /// failure (the toast, the ghost row) has neither: it makes the plan
  /// again from the request the controller kept.
  void _retry() {
    final request = ref.read(projectCreationProvider).request;
    ref.read(projectCreationProvider.notifier).reset();
    if (!_planned && request != null) {
      final draft = PlanDraft.fromRequest(
        request,
        type: request.recipe.type,
        brief: request.agentBrief,
      );
      _draft = draft;
      // Going back to Idea shows the type, and on again keeps this plan.
      _idea = IdeaResult(type: draft.type);
    }
    _planned = true;
    _focusName = true;
    _go(WizardStep.plan);
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(),
        Expanded(
          child: AnimatedSwitcher(
            duration: reduced
                ? Duration.zero
                : const Duration(milliseconds: 180),
            child: KeyedSubtree(
              key: ValueKey(_step),
              child: switch (_step) {
                WizardStep.idea => StepIdea(
                  initial: _idea,
                  draftIdea: _planned ? _idea : null,
                  proposer: widget.proposer,
                  onNext: _ideaChosen,
                ),
                WizardStep.plan => StepPlan(
                  idea: _idea,
                  draft: _draft,
                  onDraftChanged: (draft) => _draft = draft,
                  focusName: _focusName,
                  onBack: () => _go(WizardStep.idea),
                  onCreate: (request) {
                    ref.read(projectCreationProvider.notifier).start(request);
                    _go(WizardStep.creation);
                  },
                ),
                WizardStep.creation => StepCreation(
                  onRetry: _retry,
                  onClose: () => Navigator.of(context).maybePop(),
                  onOpen: (path) {
                    Navigator.of(context).maybePop();
                    ref.read(projectOpenRequestProvider.notifier).state = path;
                  },
                ),
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _header() {
    final index = _step.index;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 14, 8, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: widget.compact
                    ? Text(
                        context.l10n.npStepOf(
                          context.l10n.npStepLabel(_step.name).toUpperCase(),
                          index + 1,
                          WizardStep.values.length,
                        ),
                        key: const ValueKey('np.steps'),
                        style: _eyebrow(HudTheme.accent),
                      )
                    : _NeonStepper(key: const ValueKey('np.steps'), at: _step),
              ),
              IconButton(
                key: const ValueKey('np.close'),
                tooltip: context.l10n.commonClose,
                icon: const Icon(AppIcons.close, size: 18),
                color: Colors.white70,
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
          if (widget.compact) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: (index + 1) / WizardStep.values.length,
                  minHeight: 3,
                  color: HudTheme.accent,
                  backgroundColor: Colors.white.withValues(alpha: 0.08),
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  TextStyle _eyebrow(Color color) => TextStyle(
    color: color,
    fontFamily: 'monospace',
    fontSize: 11,
    letterSpacing: 2,
  );
}

/// «① Idea ── ② Piano ── ③ Creazione» on the wide wizard: a neon orb per
/// step, a check on the ones behind, the current one lit, and the line
/// between them filling up as the user goes on. One label for a screen
/// reader: «Passo 2 di 3: Piano».
class _NeonStepper extends StatelessWidget {
  final WizardStep at;

  const _NeonStepper({super.key, required this.at});

  /// What each step is for, under its name.
  static String hint(WizardStep s, AppLocalizations t) => t.npStepHint(s.name);

  @override
  Widget build(BuildContext context) {
    const steps = WizardStep.values;
    final t = context.l10n;
    return Semantics(
      container: true,
      label: t.npStepA11y(t.npStepLabel(at.name), at.index + 1, steps.length),
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.only(right: 16),
        child: Row(
          children: [
            for (final s in steps) ...[
              if (s.index > 0)
                Expanded(
                  child: Container(
                    height: 2,
                    margin: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(1),
                      gradient: s.index <= at.index ? Neon.warmGradient : null,
                      color: s.index <= at.index
                          ? null
                          : Colors.white.withValues(alpha: 0.12),
                    ),
                  ),
                ),
              _orb(s, t),
            ],
          ],
        ),
      ),
    );
  }

  Widget _orb(WizardStep s, AppLocalizations t) {
    final done = s.index < at.index;
    final current = s == at;
    final lit = done || current;
    return Row(
      key: ValueKey('np.step.${s.name}'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: lit ? Neon.warmGradient : null,
            color: lit ? null : Colors.white.withValues(alpha: 0.06),
            border: lit
                ? null
                : Border.all(color: Colors.white.withValues(alpha: 0.3)),
            boxShadow: [
              if (current)
                BoxShadow(
                  color: Neon.orange.withValues(alpha: 0.6),
                  blurRadius: 14,
                ),
            ],
          ),
          child: done
              ? const Icon(AppIcons.check, size: 14, color: Colors.white)
              : Text(
                  '${s.index + 1}',
                  style: TextStyle(
                    color: lit ? Colors.white : Colors.white70,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
        ),
        const SizedBox(width: 8),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              t.npStepLabel(s.name).toUpperCase(),
              style: TextStyle(
                color: current ? Colors.white : Colors.white70,
                fontFamily: 'monospace',
                fontSize: 11,
                letterSpacing: 2,
                fontWeight: current ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
            Text(
              hint(s, t),
              style: const TextStyle(color: Colors.white70, fontSize: 11),
            ),
          ],
        ),
      ],
    );
  }
}
