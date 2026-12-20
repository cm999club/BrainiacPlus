import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../engine_deck/engine_watermark.dart' show EngineWatermark, inkOf;

/// An `AppIcons` glyph very large, in the background of a small card of
/// the image engine's deck (spec 2026-11-23-image-engine-deck, §17): what
/// [EngineWatermark] does with an engine's logo, done with the card's
/// glyph. The card puts it behind its content, over the whole card
/// ([Positioned.fill]); the card's own clip cuts it.
///
/// It sits at the card's end, as tall as the card, about a quarter of it
/// past the card's edge, and never takes more than about 60 % of the
/// card's width: the name and the summary stay on the plain card.
///
/// Drawn with the engine deck's rule: black ink ([inkOf]) as strong as
/// [EngineWatermark.strengthOf] says for the theme, 0,6 dark and 0,45
/// light. Ink only darkens, so the text over it reads at least as well as
/// on the plain card, in both themes.
///
/// Decorative: no node for a screen reader, and a tap goes through it to
/// the card under it.
class IconWatermark extends StatelessWidget {
  const IconWatermark({super.key, required this.icon});

  final IconData icon;

  /// The size the glyph is drawn at, before it is scaled to the card.
  static const double reference = 256;

  @override
  Widget build(BuildContext context) {
    final ink = inkOf(EngineWatermark.strengthOf(Theme.of(context).brightness));
    return IgnorePointer(
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, card) {
            final side = math.min(card.maxHeight, card.maxWidth * 0.62);
            return Stack(
              clipBehavior: Clip.none,
              children: [
                PositionedDirectional(
                  end: -side * 0.28,
                  top: (card.maxHeight - side) / 2,
                  width: side,
                  height: side,
                  child: ColorFiltered(
                    colorFilter: ink,
                    child: FittedBox(
                      child: Icon(icon, size: reference, color: Colors.black),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
