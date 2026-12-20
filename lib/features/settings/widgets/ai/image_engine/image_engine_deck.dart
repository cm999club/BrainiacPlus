import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../models/extended_settings.dart';
import '../../../providers/extended_settings_provider.dart';
import '../../settings_focus.dart';
import '../engine_deck/engine_deck.dart';
import 'comfy_big_card.dart';
import 'image_engine_small_card.dart';

/// The image engine of the Motore tab (spec 2026-11-23-image-engine-deck,
/// §2 and §6): ComfyUI's big card ([ComfyBigCard]) and, beside it, the
/// three small cards that open its pages ([ImageEngineSmallCard]: «Funzioni»,
/// «Modelli», «Consigliati»), laid out as the engine deck lays out its
/// engines ([EngineDeck.layout]).
///
/// [wide] (a desktop tab of 1200 px or more): the big card about two
/// thirds wide, the three small ones in a column beside it, as tall as the
/// big card. Otherwise the big card across, then the three in a row, one
/// per row under 520 px.
///
/// With «Nessuno» as the image engine only the big card, compact, with
/// «Usa ComfyUI»: no small card, so the deck asks ComfyUI nothing and reads
/// nothing of its folder (the promise of 2026-11-20: «finché non lo
/// scegli, la app non parla con ComfyUI»).
///
/// Tab goes through the big card's controls, then the small cards, in the
/// order of the code.
class ImageEngineDeck extends ConsumerWidget {
  const ImageEngineDeck({super.key, required this.wide});

  final bool wide;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final comfy = ref.watch(
      extendedSettingsProvider.select(
        (s) => s.imageBackend == ExtendedAppSettings.imageBackendComfyui,
      ),
    );
    final big = ComfyBigCard(wide: wide);
    return SettingsTraversalGroup(
      child: comfy
          ? EngineDeck.layout(
              wide: wide,
              big: big,
              small: [
                for (final door in ImageDeckDoor.values)
                  ImageEngineSmallCard(key: ValueKey(door), door: door),
              ],
            )
          : big,
    );
  }
}
