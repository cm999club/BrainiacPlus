import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/project_recipes/project_outcome.dart';
import '../../../../core/project_recipes/recipe.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/glass_chips.dart';
import '../../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../../core/widgets/outcomes/outcome_card.dart';
import '../../../../core/widgets/outcomes/outcome_words.dart';
import 'recipe_l10n.dart';
import 'stack_row.dart';

/// What is being made, as it takes shape: the drawing in the format chosen,
/// with the project's name on it, and what there will be at the end. Beside
/// the form on a wide window, a strip above it on a narrow one ([compact]).
class OutcomePreview extends StatelessWidget {
  final ProjectOutcome outcome;
  final Recipe recipe;
  final String title;
  final Map<String, String> picked;
  final bool compact;

  /// The name of the project, right under the drawing it is written on.
  /// Only beside the form: a narrow window has it in the form.
  final Widget? name;

  /// «Cambia»: back to the gallery.
  final VoidCallback onChange;

  const OutcomePreview({
    super.key,
    required this.outcome,
    required this.recipe,
    required this.title,
    required this.picked,
    required this.onChange,
    this.compact = false,
    this.name,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final change = TextButton.icon(
      key: const ValueKey('np.change'),
      onPressed: onChange,
      icon: const Icon(AppIcons.layoutGrid, size: 15),
      label: Text(t.npoChange),
    );
    final label = Text(
      outcome.labelIn(t),
      key: const ValueKey('np.outcome'),
      style: TextStyle(
        color: Colors.white,
        fontSize: compact ? 16 : 20,
        fontWeight: FontWeight.w700,
      ),
    );
    final blurb = Text(
      outcome.blurbIn(t),
      maxLines: compact ? 2 : null,
      overflow: compact ? TextOverflow.ellipsis : null,
      style: const TextStyle(color: Colors.white70, fontSize: 12.5),
    );
    if (compact) {
      return Row(
        key: const ValueKey('np.preview'),
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 104,
              child: OutcomeStage(
                outcome: outcome,
                height: 72,
                padding: const EdgeInsets.all(6),
                aspect: outcome.aspectOf(picked),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [label, const SizedBox(height: 2), blurb],
            ),
          ),
          change,
        ],
      );
    }
    final delivery = outcome.deliveryIn(t);
    return Column(
      key: const ValueKey('np.preview'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: OutcomeStage(
            outcome: outcome,
            height: 236,
            padding: const EdgeInsets.all(18),
            aspect: outcome.aspectOf(picked),
            title: title,
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(child: label),
            change,
          ],
        ),
        blurb,
        const SizedBox(height: 18),
        ?name,
        if (delivery.isNotEmpty) ...[
          NeonEyebrow(t.npoDelivery),
          const SizedBox(height: 6),
          Text(
            delivery,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 14),
        ],
        // What it is built with, for who wants to know: «Altre opzioni»
        // has the others.
        if (!outcome.creative) PlanTag(recipe.labelIn(t)),
      ],
    );
  }
}

/// The chips of «Nuovo progetto»: many on a screen, so quieter than a chip
/// on its own — a faint outline, and no empty band around each.
class QuietChips extends StatelessWidget {
  final List<Widget> children;

  /// One row that scrolls sideways, instead of wrapping.
  final bool oneLine;

  const QuietChips({super.key, required this.children, this.oneLine = false});

  @override
  Widget build(BuildContext context) => GlassChipTheme(
    restEdge: Colors.white.withValues(alpha: 0.28),
    child: Builder(
      builder: (context) => Theme(
        data: Theme.of(context).copyWith(
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
        ),
        child: oneLine
            ? SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(spacing: 6, children: children),
              )
            : Wrap(spacing: 6, runSpacing: 6, children: children),
      ),
    ),
  );
}

/// The quick choices: format, length, tone. One line each, a tap to change.
class OutcomeChoicesField extends StatelessWidget {
  final ProjectOutcome outcome;
  final Map<String, String> picked;
  final void Function(String choice, String option) onPick;

  const OutcomeChoicesField({
    super.key,
    required this.outcome,
    required this.picked,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final c in outcome.choices)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 84,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 8, right: 8),
                    child: Text(
                      c.labelIn(t),
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: QuietChips(
                    children: [
                      for (final o in c.options)
                        ChoiceChip(
                          key: ValueKey('np.choice.${c.id}.${o.id}'),
                          showCheckmark: false,
                          label: Text(o.labelIn(t, c)),
                          selected:
                              (c.option(picked[c.id]) ?? c.initial).id == o.id,
                          onSelected: (_) => onPick(c.id, o.id),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
