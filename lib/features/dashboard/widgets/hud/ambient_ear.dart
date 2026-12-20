import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/services/device_pairing.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../ai_assistant/controllers/ambient_listening_provider.dart';
import '../../../settings/providers/extended_settings_provider.dart';
import '../../../settings/providers/ambient_ear_toggle.dart';
import 'hud_theme.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The open-microphone indicator, and the switch that closes it.
///
/// An always-on microphone is not a feature to be discreet about. It sits in
/// the Core's header, it is one tap from off, and when it says "in ascolto"
/// that is a claim the app has verified — never a hopeful label over a
/// device that isn't there.
class AmbientEar extends ConsumerWidget {
  /// Drops the label and keeps only the icon.
  ///
  /// The icon is the part that must never disappear: it is how you know the
  /// microphone is open. The words are a convenience, and a convenience is
  /// what gives way when the tile is narrow — rather than the title being
  /// cut, or the header overflowing, which is what happened before.
  final bool compact;

  const AmbientEar({super.key, this.compact = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(ambientListeningProvider);
    // La regola che sceglie il microfono dell'orecchio
    // (ambientListenerProvider), non la sola scelta: «telefono» senza un
    // telefono che si colleghi, o coi soli collegamenti di prima, ascolta
    // da questo computer, e l'indicatore deve dirlo. Un sì o un no: la
    // lista intera ricostruirebbe l'orecchio a ogni «visto adesso».
    final fromPhone = ref.watch(
      extendedSettingsProvider.select(
        (s) => shouldUseNetworkMic(s.micSource, s.linkedDevices),
      ),
    );
    final enabled = ref.watch(
      extendedSettingsProvider.select((s) => s.ambientListeningEnabled),
    );

    // Porta aperta ≠ telefono collegato: «ascolto dal telefono» con nessun
    // telefono dall'altra parte sarebbe un indicatore che mente.
    final phoneLive =
        fromPhone && ref.watch(phoneClientProvider).valueOrNull != null;

    // L'icona tiene il colore dello stato (un'icona non è testo); le parole
    // ne prendono uno che si legge sul vetro: indaco e viola come testo non
    // arrivano a 4,5:1.
    final (icon, color, label, labelColor) = switch (state) {
      // Da quale microfono cambia cosa stai facendo: parlare al portatile
      // o parlare al telefono in un'altra stanza non sono la stessa cosa.
      AmbientState.listening when fromPhone && !phoneLive => (
        AppIcons.smartphone,
        HudTheme.indigo,
        context.l10n.aeWaitingPhone,
        HudTheme.violetSoft,
      ),
      AmbientState.listening => (
        fromPhone ? AppIcons.smartphone : AppIcons.mic,
        HudTheme.accent,
        fromPhone ? context.l10n.aeFromPhone : context.l10n.aeListening,
        HudTheme.accentGlow,
      ),
      AmbientState.answering => (
        AppIcons.audio,
        HudTheme.violet,
        context.l10n.aeAnswering,
        HudTheme.violetSoft,
      ),
      // Dirlo cambia come parli: sai di non dover ripetere il nome.
      AmbientState.engaged => (
        AppIcons.speech,
        HudTheme.accent,
        context.l10n.aeGoOn,
        HudTheme.accentGlow,
      ),
      AmbientState.unavailable => (
        AppIcons.micOff,
        HudTheme.amber,
        fromPhone ? context.l10n.aeNoPhone : context.l10n.aeNoMic,
        HudTheme.amber,
      ),
      AmbientState.off => (
        AppIcons.micOff,
        Colors.white38,
        context.l10n.aeOff,
        Colors.white.withValues(alpha: 0.60),
      ),
    };

    return Semantics(
      button: true,
      label: enabled ? context.l10n.aeOnSem : context.l10n.aeOffSem,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        // Toccare l'orecchio muove il livello di autonomia, non un
        // interruttore parallelo — e chiuderlo torna al livello di prima.
        onTap: () => setAmbientEar(ref.read, on: !enabled),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: color),
              if (!compact) ...[
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    color: labelColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
