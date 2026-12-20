import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/widgets/settings_switch_row.dart';
import '../../settings/widgets/settings_text.dart';
import 'metrics_labels.dart';

/// Where the opt-in lives: `{"projects": false}`. Its own key, not
/// `ExtendedSettings`: the label rules belong to the metrics (F4 spec,
/// §4.6), and the AI settings are another session's file.
const metricsLabelsPrefsKey = 'metrics_labels_v1';

/// Whether the dashboard projects' folder names go on runs, tokens and
/// energy in the metrics. Off by default: a folder name says what the user
/// works on, and it would stay in Prometheus for its whole retention.
class MetricsProjectLabelsController extends StateNotifier<bool> {
  MetricsProjectLabelsController() : super(false) {
    _load();
  }

  /// Set by [set]: a stored value that loads after the user chose must not
  /// undo the choice.
  bool _chosen = false;

  Future<void> _load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(
        metricsLabelsPrefsKey,
      );
      if (raw == null || _chosen || !mounted) return;
      final json = jsonDecode(raw);
      state = json is Map && json['projects'] == true;
    } catch (_) {
      // Unreadable: off, the default.
    }
  }

  Future<void> set(bool on) async {
    _chosen = true;
    state = on;
    try {
      await (await SharedPreferences.getInstance()).setString(
        metricsLabelsPrefsKey,
        jsonEncode({'projects': on}),
      );
    } catch (_) {
      // The switch still holds for this session.
    }
  }
}

final metricsProjectLabelsProvider =
    StateNotifierProvider<MetricsProjectLabelsController, bool>(
      (ref) => MetricsProjectLabelsController(),
    );

/// «Nomi dei progetti nelle metriche», right under «Metriche Prometheus»
/// and indented under it: it means nothing with the metrics off, so then
/// it is disabled, says why (UX-13) and shows off, which is what holds
/// then: no name leaves, in the metrics or in the spans. The stored choice
/// comes back with the metrics.
class ProjectLabelsSwitch extends ConsumerWidget {
  const ProjectLabelsSwitch({super.key});

  static const title = 'Nomi dei progetti nelle metriche';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final metricsOn = ref.watch(
      extendedSettingsProvider.select((s) => s.metricsExporterEnabled),
    );
    final on = ref.watch(metricsProjectLabelsProvider);
    return Padding(
      padding: const EdgeInsets.only(left: 16, top: 12),
      child: SettingsSwitchRow(
        key: const ValueKey('metrics.projectLabels'),
        padding: EdgeInsets.zero,
        title: title,
        subtitle:
            'Aggiunge il nome della cartella (al più $maxProjectLabels '
            'progetti della dashboard) a esecuzioni, token, energia e alle '
            'tracce per openlit. Resta su questo computer; spegnendolo '
            'l\'app smette subito di esportarlo, ma Prometheus tiene quello '
            'già letto per 15 giorni.',
        // Con le metriche spente nessun nome esce, nemmeno nelle tracce:
        // l'interruttore lo dice, invece di restare acceso e grigio.
        value: metricsOn && on,
        onChanged: metricsOn
            ? (v) => ref.read(metricsProjectLabelsProvider.notifier).set(v)
            : null,
        footer: metricsOn
            ? null
            : Text(
                'Disponibile solo con le metriche accese, qui sopra.',
                style: SettingsText.helper,
              ),
      ),
    );
  }
}
