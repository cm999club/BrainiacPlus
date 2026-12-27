import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../dashboard/widgets/hud/hud_contrast.dart';
import '../widgets/phone_glass_section.dart';
import 'phone_update_provider.dart';
import 'phone_update_screen.dart';

/// In cima alla Home, quando c'è una versione nuova: c'è anche col telefono
/// non collegato, perché proprio una versione vecchia può non collegarsi.
class PhoneUpdateCard extends ConsumerWidget {
  const PhoneUpdateCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(phoneSelfUpdatesProvider)) return const SizedBox.shrink();
    final state = ref.watch(phoneUpdateStateProvider);
    final release = state.release;
    if (!state.offered || release == null) return const SizedBox.shrink();
    final t = context.l10n;
    final first = release.changes.firstOrNull;
    final more = release.changes.length - 1;
    return PhoneGlassSection(
      key: const ValueKey('phone.home.update'),
      icon: AppIcons.update,
      title: t.pupCardTitle,
      color: Neon.magenta,
      glow: true,
      onTap: () => openPhoneUpdate(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            release.version,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          if (state.phase.busy)
            Text(phoneUpdatePhaseText(t, state), style: _note(context))
          else if (first != null)
            Text(
              more > 0 ? '$first ${t.updMainMore(more)}' : first,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: _note(context),
            )
          else
            Text(t.pupCardHint, style: _note(context)),
        ],
      ),
    );
  }

  static TextStyle _note(BuildContext context) =>
      TextStyle(color: hudMuted(context, 0.85), fontSize: 13.5, height: 1.35);
}

/// In fondo alla Home: la versione che gira e la strada per la pagina.
class PhoneUpdateFooter extends ConsumerWidget {
  const PhoneUpdateFooter({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(phoneSelfUpdatesProvider)) return const SizedBox.shrink();
    final version = ref.watch(phoneUpdateControllerProvider).currentVersion;
    return Center(
      child: TextButton.icon(
        key: const ValueKey('phone.home.version'),
        onPressed: () => openPhoneUpdate(context),
        style: TextButton.styleFrom(
          foregroundColor: Colors.white70,
          minimumSize: const Size(0, 48),
        ),
        icon: const Icon(AppIcons.update, size: 16),
        label: Text(context.l10n.pupFooter(version)),
      ),
    );
  }
}
