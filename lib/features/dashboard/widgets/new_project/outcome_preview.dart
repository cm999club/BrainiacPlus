import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../hud/hud_theme.dart';
import '../../../../core/project_recipes/project_outcome.dart';
import '../../../../core/project_recipes/recipe.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../../core/widgets/outcomes/outcome_card.dart';
import '../../../../core/widgets/outcomes/outcome_words.dart';
import 'recipe_l10n.dart';
import 'stack_row.dart';
import '../../../../core/services/stack_logo.dart';
import '../../../../core/widgets/stack_mark.dart';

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
            borderRadius: BorderRadius.circular(8),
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
          borderRadius: BorderRadius.circular(12),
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
        if (!outcome.creative)
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (recipeLogo(recipe) case final logo?)
                StackMark(logo, size: 24),
              PlanTag(recipe.labelIn(t)),
              if (recipe.alpha) PlanTag(t.nppAlpha, color: HudTheme.amber),
            ],
          ),
      ],
    );
  }
}
