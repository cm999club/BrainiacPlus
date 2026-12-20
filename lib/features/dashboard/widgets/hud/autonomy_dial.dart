import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../settings/models/autonomy_level.dart';
import '../../../settings/providers/extended_settings_provider.dart';
import 'hud_theme.dart';

/// The one control that says how much BrainiacPlus may do on its own.
///
/// On the dashboard rather than buried in settings, because for an assistant
/// that listens continuously and runs work on a schedule, "stop doing things
/// by yourself" has to be reachable in one gesture from the main screen.
class AutonomyDial extends ConsumerWidget {
  /// False inside a widget of the board: the frame and the title are the
  /// tile's, so the dial draws neither its glass nor its 'AUTONOMIA'.
  final bool framed;

  const AutonomyDial({super.key, this.framed = true});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final level = ref.watch(
      extendedSettingsProvider.select((s) => s.autonomyLevel),
    );

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (framed) ...[
          Text(
            'AUTONOMIA',
            style: TextStyle(
              fontSize: 10,
              letterSpacing: 3,
              fontWeight: FontWeight.w700,
              color: Colors.white.withValues(alpha: 0.75),
            ),
          ),
          const SizedBox(height: 8),
        ],
        // Wrap, non Row: tre etichette su una finestra stretta traboccavano
        // di 87 pixel — trovato da un test, non a occhio. Qui vanno a capo.
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final option in AutonomyLevel.values)
              _Segment(
                level: option,
                selected: option == level,
                onTap: () {
                  final current = ref.read(extendedSettingsProvider);
                  ref
                      .read(extendedSettingsProvider.notifier)
                      .setSettings(current.copyWith(autonomyLevel: option));
                },
              ),
          ],
        ),
        const SizedBox(height: 8),
        // Non il nome del livello, ma cosa comporta: è la conseguenza che
        // decide se è quello giusto.
        Text(
          level.description,
          style: TextStyle(
            fontSize: 11.5,
            height: 1.35,
            color: Colors.white.withValues(alpha: 0.6),
          ),
        ),
        const SizedBox(height: 10),
        const _PowerSaveRow(),
      ],
    );
    if (!framed) return content;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: HudTheme.panel.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HudTheme.accent.withValues(alpha: 0.12)),
      ),
      child: content,
    );
  }
}

class _Segment extends StatelessWidget {
  final AutonomyLevel level;
  final bool selected;
  final VoidCallback onTap;

  const _Segment({
    required this.level,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: '${level.label}. ${level.description}',
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          // 40px: è il controllo più importante della plancia, e con 24px
          // di altezza si mancava col dito.
          constraints: const BoxConstraints(minHeight: 40),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: selected
                ? HudTheme.accent.withValues(alpha: 0.16)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected
                  ? HudTheme.accent.withValues(alpha: 0.5)
                  : Colors.white.withValues(alpha: 0.12),
            ),
          ),
          child: Text(
            level.label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: selected
                  ? HudTheme.accent
                  : Colors.white.withValues(alpha: 0.60),
            ),
          ),
        ),
      ),
    );
  }
}

/// L'interruttore del risparmio energia, con il costo dichiarato.
///
/// Sta qui e non fra le preferenze perché è la stessa domanda: quanto
/// lavoro fa la macchina quando non le stai chiedendo niente.
class _PowerSaveRow extends ConsumerWidget {
  const _PowerSaveRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(
      extendedSettingsProvider.select((s) => s.powerSaveEnabled),
    );

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () {
        final current = ref.read(extendedSettingsProvider);
        ref
            .read(extendedSettingsProvider.notifier)
            .setSettings(current.copyWith(powerSaveEnabled: !on));
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Icon(
              on ? AppIcons.powerSave : AppIcons.glow,
              size: 15,
              color: on ? HudTheme.accent : Colors.white38,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                on
                    ? 'Risparmio energia: il Core non respira, niente aloni.'
                    : 'Il Core respira e si illumina. Circa 3 punti di '
                          'processore.',
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.white.withValues(alpha: 0.55),
                ),
              ),
            ),
            Switch(
              value: on,
              onChanged: (value) {
                final current = ref.read(extendedSettingsProvider);
                ref
                    .read(extendedSettingsProvider.notifier)
                    .setSettings(current.copyWith(powerSaveEnabled: value));
              },
            ),
          ],
        ),
      ),
    );
  }
}
