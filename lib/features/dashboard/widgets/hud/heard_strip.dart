import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../ai_assistant/controllers/ambient_listening_provider.dart';
import '../../../../core/theme/app_icons.dart';
import '../../controllers/chat_overlay_request_provider.dart';
import 'hud_theme.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// La riga sotto il Core: cosa ha appena sentito, e il bottone che lo
/// invia nello stesso condotto della wake word. A orecchio chiuso non
/// compare: una striscia che promette invii senza microfono è una bugia.
class HeardStrip extends ConsumerWidget {
  const HeardStrip({super.key});

  /// L'altezza della striscia quando c'è, uguale su ogni piattaforma (10 px
  /// d'aria e una riga di 40): il Core la tiene da parte prima di misurare
  /// la sfera, così il bottone d'invio non finisce sotto il bordo.
  static const double height = 50;

  /// Se in [state] la striscia compare.
  static bool showsFor(AmbientState state) =>
      state != AmbientState.off && state != AmbientState.unavailable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(ambientListeningProvider);
    final entry = ref.watch(ambientHeardProvider);

    if (!showsFor(state)) return const SizedBox.shrink();

    final answering = state == AmbientState.answering;
    final canSend = entry != null && !answering;
    final text = answering
        ? context.l10n.hsAnswering
        : entry == null
        ? context.l10n.hsHint
        : '«${entry.transcript}»';

    return Container(
      height: height,
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                // The hint is neutral ink: thin coral monospace on indigo
                // passed the contrast floor on paper and still read as
                // faint. Coral stays on the send button.
                color: canSend
                    ? Colors.white.withValues(alpha: 0.85)
                    : Colors.white.withValues(alpha: 0.7),
                fontFamily: 'monospace',
                fontSize: 12.5,
              ),
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: context.l10n.hsOpenChat,
            visualDensity: VisualDensity.compact,
            onPressed: () =>
                ref.read(chatOverlayRequestProvider.notifier).state++,
            icon: Icon(
              AppIcons.chat,
              size: 18,
              color: HudTheme.accent.withValues(alpha: 0.7),
            ),
          ),
          IconButton(
            tooltip: context.l10n.hsSend,
            visualDensity: VisualDensity.compact,
            onPressed: canSend
                ? () => ref.read(ambientListeningProvider.notifier).sendHeard()
                : null,
            icon: Icon(
              AppIcons.send,
              size: 18,
              color: canSend ? HudTheme.accent : Colors.white24,
            ),
          ),
        ],
      ),
    );
  }
}
