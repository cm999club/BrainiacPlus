import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../../core/services/local_ai_presets.dart';
import '../engine_mark.dart';

/// The logo of [engine]'s service, very large, in the background of its
/// small card (the user's request of 2026-11-22: «mostra le grandissime
/// sulla destra come filigrana, e le lasci piccole sulla sinistra come
/// titolo»). The card puts it behind its content, over the whole card
/// ([Positioned.fill]); the card's own clip cuts it.
///
/// It sits at the card's end, as tall as the card, about a quarter of it
/// past the card's edge. Personalizzato's three logos side by side
/// ([EngineMark]) are drawn smaller and cut less, so the three still show.
/// Either way it never takes more than about 60 % of the card's width: the
/// name and the state stay on the plain card.
///
/// It is drawn as ink pressed into the card ([inkOf]): what is dark in the
/// logo darkens the card, what is light goes. A faded copy of the logo as
/// the title draws it (its white tile, its colours at low opacity) would
/// lighten the card under the text: in the light theme white at 60 % reads
/// at 5,28:1 on the card, under 4,5:1 over a white tile at 8 %, and the
/// tile shows as a pale square. Ink only darkens, so the text over it
/// reads at least as well as on the plain card, in both themes. The logo
/// keeps its shape; its colours stay in the title's logo.
///
/// Decorative: no node for a screen reader, and a tap goes through it to
/// the card under it.
class EngineWatermark extends StatelessWidget {
  const EngineWatermark({super.key, required this.engine});

  final LocalAiBackend engine;

  /// The size the logo is drawn at, before it is scaled to the card: its
  /// images decode once, at this size, whatever height the card takes.
  static const double reference = 256;

  /// How dark the darkest ink is, in [brightness]: the dark theme's card is
  /// darker, and the same ink would hardly show on it.
  static double strengthOf(Brightness brightness) =>
      brightness == Brightness.dark ? 0.6 : 0.45;

  @override
  Widget build(BuildContext context) {
    final ink = inkOf(strengthOf(Theme.of(context).brightness));
    // 1 for one logo, about 2,24 for Personalizzato's three.
    final aspect = EngineMark.widthOf(engine, size: reference) / reference;
    final several = aspect > 1;
    return IgnorePointer(
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, card) {
            final height = math.min(
              card.maxHeight * (several ? 0.62 : 1.0),
              card.maxWidth * 0.62 / aspect,
            );
            final width = height * aspect;
            return Stack(
              clipBehavior: Clip.none,
              children: [
                PositionedDirectional(
                  end: -width * (several ? 0.12 : 0.28),
                  top: (card.maxHeight - height) / 2,
                  width: width,
                  height: height,
                  child: ColorFiltered(
                    colorFilter: ink,
                    child: FittedBox(
                      child: EngineMark(engine: engine, size: reference),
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

/// A logo as black ink of [strength] (0–1): each pixel's darkness (one less
/// its luminance) becomes how much black it lays down, so white and pale
/// grounds vanish and black stays black. Only the opacity of black: drawn
/// over a card it can only darken it.
ColorFilter inkOf(double strength) => ColorFilter.matrix(<double>[
  ...List.filled(15, 0.0),
  -0.2126 * strength,
  -0.7152 * strength,
  -0.0722 * strength,
  strength,
  0,
]);
