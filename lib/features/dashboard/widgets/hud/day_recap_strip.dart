import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../routes/app_routes.dart';
import '../../../ai_assistant/knowledge/day_recap.dart';
import 'hud_theme.dart';

/// What happened while you were not watching.
///
/// For something that listens all day and runs work on a schedule, this is
/// the question that matters most on opening the app. It stays quiet when
/// there is nothing to say — a strip that announces "0 failures" every
/// morning teaches you to stop reading it.
class DayRecapStrip extends ConsumerWidget {
  /// False inside a widget of the board: the glass and the border are the
  /// tile's, and the strip draws only its lines.
  final bool framed;

  const DayRecapStrip({super.key, this.framed = true});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recap = ref.watch(dayRecapProvider);
    if (recap.isEmpty) return const SizedBox.shrink();

    final accent = recap.failed > 0
        ? HudTheme.danger
        : (recap.allClear ? HudTheme.accent : HudTheme.amber);

    final content = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          recap.allClear ? AppIcons.checkCircle : AppIcons.history,
          size: 16,
          color: accent,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                recap.headline,
                style: const TextStyle(fontSize: 12.5, height: 1.35),
              ),
              if (recap.reasonLine.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  recap.reasonLine,
                  // Il pericolo e il corallo restano sull'icona e sul
                  // bordo: come testo sul vetro il pericolo misura 3,77:1.
                  // Le parole sono verdi quando va tutto bene, se no ambra.
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.35,
                    color: recap.allClear ? HudTheme.ok : HudTheme.amber,
                  ),
                ),
              ],
              if (recap.unclassified > 0) ...[
                const SizedBox(height: 3),
                Text(
                  '${recap.unclassified} senza verdetto: registrate prima '
                  'che il sistema tenesse il conto.',
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.white.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 6),
        Icon(
          AppIcons.chevronRight,
          size: 16,
          color: Colors.white.withValues(alpha: 0.3),
        ),
      ],
    );

    // Un riassunto che non porta da nessuna parte lascia la domanda
    // successiva senza risposta: quali run, e cosa hanno fatto.
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => Navigator.of(context).pushNamed(AppRoutes.agentRuns),
      child: framed
          ? Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              decoration: BoxDecoration(
                color: HudTheme.panel.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: accent.withValues(alpha: 0.20)),
              ),
              child: content,
            )
          : content,
    );
  }
}
