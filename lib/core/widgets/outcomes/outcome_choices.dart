import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../project_recipes/project_outcome.dart';
import '../../theme/glass_chips.dart';
import 'outcome_words.dart';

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
