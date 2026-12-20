import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ai_assistant/controllers/ambient_listening_provider.dart'
    show tailnetHealthProvider;
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/widgets/settings_text.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Quel che l'app sa della tailnet e non direbbe da sola.
///
/// Un indirizzo 100.x che promette «da ovunque» vale finché la tailnet è
/// su e la chiave non è scaduta: alla scadenza il computer esce dalla
/// tailnet e da fuori casa smette di rispondere — in silenzio, se nessuno
/// avvisa prima.
class TailnetHealthNote extends ConsumerWidget {
  const TailnetHealthNote({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final health = ref.watch(tailnetHealthProvider).valueOrNull;
    if (health == null || !health.active) return const SizedBox.shrink();

    final days = health.daysToExpiry();
    final warn = health.expiringSoon();
    final peers = health.totalPeers == 0
        ? context.l10n.ldvNoPeers
        : context.l10n.ldvPeersOnline(
            '${health.onlinePeers}',
            '${health.totalPeers}',
          );

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        children: [
          Center(
            child: Text(
              context.l10n.ldvTailnetActive(
                health.selfName ?? context.l10n.ldvThisComputer,
                peers,
              ),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11.5, height: 1.4),
            ),
          ),
          if (days != null) ...[
            const SizedBox(height: 4),
            Center(
              child: Text(
                warn
                    ? context.l10n.ldvKeyExpiring('$days')
                    : context.l10n.ldvKeyValid('$days'),
                textAlign: TextAlign.center,
                style: warn
                    ? const TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        color: HudTheme.amber,
                      )
                    : SettingsText.helper,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
