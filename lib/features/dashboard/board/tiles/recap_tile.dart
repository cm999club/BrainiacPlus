import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../ai_assistant/knowledge/day_recap.dart';
import '../../widgets/hud/day_recap_strip.dart';
import '../tile_frame.dart';

/// «Riepilogo del giorno»: cosa è successo mentre non guardavi. Da widget
/// non sparisce quando non c'è niente da dire: lo dice.
class RecapTile extends ConsumerWidget {
  const RecapTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final empty = ref.watch(dayRecapProvider.select((r) => r.isEmpty));
    return TileFrame(
      title: context.l10n.boardTileLabel('recap', 'Riepilogo del giorno'),
      icon: AppIcons.history,
      child: SingleChildScrollView(
        child: empty ? const _QuietDay() : const DayRecapStrip(framed: false),
      ),
    );
  }
}

/// Un giorno senza lavoro degli agenti: lo dice, e dice cosa comparirà
/// qui. Prima era una riga sola in un widget largo due corsie, e non si
/// capiva se fosse vuoto o rotto.
class _QuietDay extends StatelessWidget {
  const _QuietDay();

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 36,
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            AppIcons.history,
            size: 18,
            color: Colors.white.withValues(alpha: 0.55),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.l10n.recapEmpty,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.45,
                  color: Colors.white.withValues(alpha: 0.85),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                context.l10n.recapEmptyHint,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.45,
                  color: Colors.white.withValues(alpha: 0.6),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
