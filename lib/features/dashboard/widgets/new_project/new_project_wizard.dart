import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/project_creation_controller.dart';
import '../../../../core/project_recipes/project_outcome.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/cosmic/cosmic_backdrop.dart';
import 'plan_draft.dart';
import 'step_idea.dart';
import 'step_creation.dart';
import 'step_plan.dart';
import '../../controllers/window_bus_provider.dart';

enum WizardStep { idea, plan, creation }

/// «Nuovo progetto»: pick what to make, say what it is about, create. A
/// dialog on a desktop window, a full-screen page below 600 px (the
/// detached 480 px window included).
class NewProjectWizard extends ConsumerStatefulWidget {
  final Proposer? proposer;

  /// What to make, already chosen elsewhere (a card of the empty Projects
  /// page): the wizard opens on the second screen.
  final ProjectOutcome? outcome;

  const NewProjectWizard({super.key, this.proposer, this.outcome});

  /// [resume]: open on the last creation (the toast's «Dettagli») instead
  /// of starting a new project.
  static Future<void> show(
    BuildContext context, {
    Proposer? proposer,
    ProjectOutcome? outcome,
    bool resume = false,
  }) {
    final container = ProviderScope.containerOf(context, listen: false);
    // A finished creation is history: this is a new project. (Here, not
    // in initState: a provider can't change while the tree builds.)
    if (!resume) container.read(projectCreationProvider.notifier).reset();
    final open = container.read(newProjectWizardOpenProvider.notifier);
    open.state = true;
    return _present(
      context,
      NewProjectWizard(proposer: proposer, outcome: outcome),
    ).whenComplete(() => open.state = false);
  }

  static Future<void> _present(BuildContext context, NewProjectWizard wizard) {
    final size = MediaQuery.sizeOf(context);
    if (size.width < 600) {
      return Navigator.of(context).push(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => Scaffold(
            backgroundColor: Neon.night,
            body: CosmicBackdrop(child: SafeArea(child: wizard)),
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
          width: math.min(1120, size.width - 48),
          height: math.min(840, size.height - 48),
          child: CosmicBackdrop(
            focus: const Alignment(0.7, -1.1),
            child: wizard,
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

  /// The second screen as the user left it, made from [_idea]: back to the
  /// cards and on again with the same words and card hands it back; another
  /// card starts a new plan with what the user had already put in this one.
  PlanDraft? _draft;

  /// The second screen has been shown for [_idea]. False only in a wizard
  /// opened fresh (or reopened on a creation): it has an empty idea and no
  /// plan yet.
  bool _planned = false;

  /// «Cambia nome e riprova»: the second screen opens on the name.
  bool _focusName = false;

  @override
  void initState() {
    super.initState();
    // Reopened while a creation runs (the ghost row), or on its outcome
    // (the toast): show it.
    if (ref.read(projectCreationProvider).phase != CreationPhase.idle) {
      _step = WizardStep.creation;
    } else if (widget.outcome case final o?) {
      _idea = IdeaResult(type: o.type, outcome: o);
      _planned = true;
      _step = WizardStep.plan;
    }
  }

  void _go(WizardStep step) => setState(() => _step = step);

  void _ideaChosen(IdeaResult idea) {
    // StepIdea hands back [_idea] itself when the words and the card are
    // still its own; anything else is another plan, and what the user had
    // already given (a name of their own, the folder, the files) goes along.
    if (!identical(idea, _idea)) {
      final d = _draft;
      _idea = d == null
          ? idea
          : idea.keeping(
              name: d.nameFixed && _idea.proposal == null ? d.name : null,
              root: d.root,
              materials: d.materials,
            );
      _draft = null;
    }
    _planned = true;
    _focusName = false;
    _go(WizardStep.plan);
  }

  /// Back to the cards, with the words as they are now: both screens ask
  /// the same question.
  void _back() {
    final d = _draft;
    if (d != null) {
      _idea = IdeaResult(
        intent: d.description,
        type: d.type,
        outcome: d.outcome == null ? _idea.outcome : outcomeById(d.outcome!),
        proposal: _idea.proposal,
        recipe: _idea.recipe,
        root: _idea.root,
      );
    }
    _go(WizardStep.idea);
  }

  /// Back to the plan after a creation that stopped. This wizard made it
  /// itself, so it gets its draft, or the idea it was seeded from. Only a
  /// wizard opened afresh on the failure (the toast, the ghost row) has
  /// neither: it makes the plan again from the request the controller kept.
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
      // Going back to the cards shows the words, and on again keeps this
      // plan.
      _idea = IdeaResult(
        intent: draft.description,
        type: draft.type,
        outcome: draft.outcome == null
            ? outcomeForRecipe(request.recipe)
            : outcomeById(draft.outcome!),
      );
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
                  proposer: widget.proposer,
                  onBack: _back,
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

  /// Where we are, in one word, and the way out.
  Widget _header() => Padding(
    padding: const EdgeInsets.fromLTRB(28, 14, 10, 4),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: NeonEyebrow(
              context.l10n.npoNew,
              key: const ValueKey('np.title'),
            ),
          ),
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
  );
}
