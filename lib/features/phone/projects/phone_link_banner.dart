import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_contrast.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../widgets/phone_link_hero.dart' show linkRouteLabel;
import 'phone_session_providers.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// La riga che dice che il computer non risponde, e perché. Sparisce
/// quando la sessione torna: chi legge una chat non deve indovinare se
/// quello che vede è ancora vero.
class PhoneLinkBanner extends ConsumerWidget {
  const PhoneLinkBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final link = ref.watch(phoneLinkProvider);
    if (link.connected || !link.paired) return const SizedBox.shrink();
    return Container(
      key: const ValueKey('phone.link.banner'),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: BoxDecoration(
        color: HudTheme.amber.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HudTheme.amber.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          link.connecting
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(AppIcons.wifi, size: 20, color: HudTheme.amber),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  link.connecting
                      ? context.l10n.plbConnecting
                      : context.l10n.plbNotConnected,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (link.connecting && link.route != null)
                  Text(
                    context.l10n.plbTrying(
                      linkRouteLabel(link.route!, context.l10n),
                    ),
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 13,
                      height: 1.35,
                    ),
                  ),
                if (!link.connecting)
                  Text(
                    link.reason ?? context.l10n.plbCheck,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 13,
                      height: 1.35,
                    ),
                  ),
              ],
            ),
          ),
          if (!link.connecting)
            TextButton(
              key: const ValueKey('phone.link.retry'),
              style: TextButton.styleFrom(
                minimumSize: const Size(64, 48),
                foregroundColor: HudTheme.amber,
              ),
              onPressed: () => ref.read(phoneLinkProvider.notifier).retryNow(),
              child: Text(context.l10n.commonRetry),
            ),
        ],
      ),
    );
  }
}

/// Sopra un elenco che non è di adesso: il computer non risponde, quello
/// che si vede è quello di prima. Sparisce col collegamento.
class PhoneStaleNote extends StatelessWidget {
  const PhoneStaleNote({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: const ValueKey('phone.stale.note'),
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Text(
        context.l10n.plbStale,
        style: TextStyle(
          fontSize: 13,
          height: 1.35,
          color: hudMuted(context, 0.7),
        ),
      ),
    );
  }
}
