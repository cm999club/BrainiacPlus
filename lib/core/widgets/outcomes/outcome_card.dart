import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../project_recipes/project_outcome.dart';
import '../cosmic/cosmic_backdrop.dart';
import 'outcome_art.dart';
import 'outcome_words.dart';

/// One thing that can be made: its drawing, its name, a line about it.
/// The whole card is the button.
class OutcomeCard extends StatefulWidget {
  final ProjectOutcome outcome;
  final VoidCallback? onTap;

  /// The best match for what is being typed: lit, and Enter picks it.
  final bool lit;

  /// Without the line about it, for a narrow row.
  final bool dense;

  const OutcomeCard({
    super.key,
    required this.outcome,
    required this.onTap,
    this.lit = false,
    this.dense = false,
  });

  static const _artHeight = 98.0;
  static const _denseArtHeight = 72.0;

  /// How tall a card is with the text size in use: a grid gives every card
  /// the same height, and no text is cut by the system's larger letters.
  static double heightOf(BuildContext context, {bool dense = false}) {
    final text = MediaQuery.textScalerOf(context);
    return (dense ? _denseArtHeight : _artHeight) +
        20 +
        text.scale(13.5) * 1.25 +
        (dense ? 0 : 4 + text.scale(12) * 1.35 * 2) +
        2;
  }

  @override
  State<OutcomeCard> createState() => _OutcomeCardState();
}

class _OutcomeCardState extends State<OutcomeCard> {
  bool _hot = false;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final o = widget.outcome;
    final colors = outcomeColors(o.group);
    final on = widget.onTap != null;
    final hot = on && (_hot || widget.lit);
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    const shape = BorderRadius.all(Radius.circular(16));
    return Semantics(
      button: true,
      enabled: on,
      label: '${o.labelIn(t)}. ${o.blurbIn(t)}',
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: still ? Duration.zero : const Duration(milliseconds: 140),
        decoration: BoxDecoration(
          borderRadius: shape,
          // Opaque: the stars of the sky would show through the words.
          color: Color.alphaBlend(
            Neon.lilac.withValues(alpha: hot ? 0.16 : 0.09),
            Neon.night,
          ),
          border: Border.all(
            color: hot
                ? Color.lerp(colors.from, Colors.white, 0.35)!
                : Colors.white.withValues(alpha: 0.14),
          ),
          boxShadow: [
            if (hot)
              BoxShadow(
                color: colors.from.withValues(alpha: 0.35),
                blurRadius: 22,
              ),
          ],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: widget.onTap,
            onHover: (over) => setState(() => _hot = over),
            onFocusChange: (focused) => setState(() => _hot = focused),
            borderRadius: shape,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(15),
                  ),
                  child: OutcomeStage(
                    outcome: o,
                    height: widget.dense
                        ? OutcomeCard._denseArtHeight
                        : OutcomeCard._artHeight,
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // The longest titles shrink a little: a cut one
                        // does not say what it is.
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            o.labelIn(t),
                            maxLines: 1,
                            style: const TextStyle(
                              fontSize: 13.5,
                              height: 1.25,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        if (!widget.dense) ...[
                          const SizedBox(height: 4),
                          Text(
                            o.blurbIn(t),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.35,
                              color: Colors.white.withValues(alpha: 0.72),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The lit floor a drawing stands on, in the colours of its shelf.
class OutcomeStage extends StatelessWidget {
  final ProjectOutcome outcome;
  final double? height;
  final double? aspect;
  final String? title;
  final EdgeInsets padding;

  const OutcomeStage({
    super.key,
    required this.outcome,
    this.height,
    this.aspect,
    this.title,
    this.padding = const EdgeInsets.all(10),
  });

  @override
  Widget build(BuildContext context) {
    final colors = outcomeColors(outcome.group);
    return Container(
      height: height,
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: const Alignment(0, 0.6),
          radius: 1.2,
          colors: [
            Color.lerp(colors.to, Neon.night, 0.45)!,
            Color.lerp(colors.from, Neon.night, 0.82)!,
          ],
        ),
      ),
      child: OutcomeArtView(outcome: outcome, aspect: aspect, title: title),
    );
  }
}
