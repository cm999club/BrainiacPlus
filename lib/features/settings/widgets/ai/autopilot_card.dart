import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/colors.dart';
import '../../models/extended_settings.dart';
import '../../providers/extended_settings_provider.dart';
import '../settings_switch_row.dart';
import '../settings_text.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// «Autopilota (modalità Agente)»: quanto un compito può andare avanti da
/// solo, e l'interruttore per tornare a com'era prima.
///
/// È il corpo della sua sezione nella scheda AI, come il motore decisioni:
/// superficie, icona e titolo li mette la testata condivisa. Scrive con
/// `setSettings`; il client del modello guarda solo i campi che legge, così
/// cambiare un tetto qui non stacca un compito che sta lavorando.
class AutopilotCard extends ConsumerWidget {
  const AutopilotCard({super.key});

  static const minutes = [30, 60, 90, 120, 180];
  static const segments = [4, 8, 12];
  static const tokensK = [100, 300, 600];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(extendedSettingsProvider);
    final on = settings.autopilotEnabled;
    void save(ExtendedAppSettings next) =>
        ref.read(extendedSettingsProvider.notifier).setSettings(next);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsSwitchRow(
          title: context.l10n.apContinue,
          value: on,
          padding: const EdgeInsets.fromLTRB(0, 4, 0, 8),
          onChanged: (v) => save(settings.copyWith(autopilotEnabled: v)),
        ),
        Text(
          on ? context.l10n.apOn : context.l10n.apOff,
          style: SettingsText.helper,
        ),
        if (on) ...[
          const SizedBox(height: 14),
          _Ceiling<int>(
            label: context.l10n.apTime,
            values: minutes,
            selected: settings.autopilotMaxMinutes,
            text: (m) => '$m min',
            onSelected: (m) => save(settings.copyWith(autopilotMaxMinutes: m)),
          ),
          const SizedBox(height: 12),
          _Ceiling<int>(
            label: context.l10n.apRounds,
            values: segments,
            selected: settings.autopilotMaxSegments,
            text: (n) => '$n',
            onSelected: (n) => save(settings.copyWith(autopilotMaxSegments: n)),
          ),
          const SizedBox(height: 12),
          _Ceiling<int>(
            label: context.l10n.apTokens,
            values: tokensK,
            selected: settings.autopilotMaxGeneratedK,
            text: (k) => '${k}K',
            onSelected: (k) =>
                save(settings.copyWith(autopilotMaxGeneratedK: k)),
          ),
          const SizedBox(height: 12),
          Text(context.l10n.apNote, style: SettingsText.helper),
        ],
      ],
    );
  }
}

/// Un tetto: la sua etichetta e una scelta fra pochi valori. Un valore
/// salvato che non è fra quelli offerti resta valido e si vede deselezionato,
/// invece di essere riscritto in silenzio.
class _Ceiling<T> extends StatelessWidget {
  final String label;
  final List<T> values;
  final T selected;
  final String Function(T) text;
  final ValueChanged<T> onSelected;

  const _Ceiling({
    required this.label,
    required this.values,
    required this.selected,
    required this.text,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: SettingsText.fieldLabel),
      const SizedBox(height: 6),
      SegmentedButton<T>(
        segments: [
          for (final v in values) ButtonSegment(value: v, label: Text(text(v))),
        ],
        selected: values.contains(selected) ? {selected} : const {},
        emptySelectionAllowed: true,
        showSelectedIcon: false,
        onSelectionChanged: (s) {
          if (s.isNotEmpty) onSelected(s.first);
        },
        style: SegmentedButton.styleFrom(
          foregroundColor: Colors.white70,
          selectedForegroundColor: Colors.white,
          selectedBackgroundColor: AppColors.brandCoral.withValues(alpha: 0.3),
          visualDensity: VisualDensity.compact,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    ],
  );
}
