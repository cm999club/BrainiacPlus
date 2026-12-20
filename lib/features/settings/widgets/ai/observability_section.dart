import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/utils/relative_time.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../ai_assistant/observability/grafana_links.dart';
import '../../../ai_assistant/observability/metrics_label_settings.dart';
import '../../../ai_assistant/observability/metrics_providers.dart';
import '../../../ai_assistant/observability/stack_probe.dart';
import '../../providers/extended_settings_provider.dart';
import '../settings_action.dart';
import '../settings_refresh_button.dart';
import '../settings_switch_row.dart';
import '../settings_text.dart';
import '../status_pill.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// «Osservabilità»: where agent runs are reported. Lived inside the engine
/// card, between the engine selector and its start button, where it had
/// nothing to do with choosing or starting a model.
class ObservabilitySection extends ConsumerWidget {
  const ObservabilitySection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(extendedSettingsProvider);
    final notifier = ref.read(extendedSettingsProvider.notifier);
    // Righe condivise, non più Row(Text, Switch) nude: toccare il titolo
    // non faceva niente e lo switch non aveva nome per il lettore di
    // schermo. Senza rientro: la sezione ha già il suo.
    //
    // A sinistra, come ogni riga della card: col centro di default la riga
    // dello scrape e i pallini, larghi quanto il loro testo, galleggiavano
    // a metà card.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Prometheus exporter: agent-run metrics on :9464, loopback only
        // (Prometheus runs with host networking; the LAN never sees them).
        SettingsSwitchRow(
          padding: EdgeInsets.zero,
          title: context.l10n.obPrometheus,
          subtitle: context.l10n.obPrometheusSub,
          value: settings.metricsExporterEnabled,
          onChanged: (v) => notifier.setSettings(
            settings.copyWith(metricsExporterEnabled: v),
          ),
        ),
        const ProjectLabelsSwitch(),
        const SizedBox(height: 12),
        // OTLP: every agent run as a span to the openlit collector of the
        // local Docker stack (127.0.0.1:4318). Loopback-only by construction.
        SettingsSwitchRow(
          padding: EdgeInsets.zero,
          title: context.l10n.obOtlp,
          subtitle: context.l10n.obOtlpSub,
          value: settings.otlpExportEnabled,
          onChanged: (v) =>
              notifier.setSettings(settings.copyWith(otlpExportEnabled: v)),
        ),
        const SizedBox(height: 16),
        const _StackStatus(),
        const SizedBox(height: 12),
        // Le esecuzioni registrate qui si leggono nel dashboard agenti:
        // prima non c'era modo di arrivarci dall'app.
        Align(
          alignment: Alignment.centerLeft,
          child: SettingsAction(
            label: context.l10n.obOpenDashboard,
            icon: AppIcons.activity,
            onPressed: () =>
                ref.read(grafanaLauncherProvider)(grafanaAgentsDashboard),
          ),
        ),
      ],
    );
  }
}

/// Se lo stack legge davvero quello che l'app esporta.
///
/// Prima la sezione aveva solo i due interruttori: Prometheus è rimasto giù
/// per settimane, ogni dashboard era vuota e qui tutto sembrava a posto.
/// Ora dice quando `/metrics` è stato letto l'ultima volta e quali dei tre
/// servizi rispondono su loopback. Si sonda solo a card aperta e su
/// «Riprova»: nessun timer.
class _StackStatus extends ConsumerWidget {
  const _StackStatus();

  /// «mai» con le metriche spente non è lo stesso guasto di «mai» con le
  /// metriche accese: il primo si spiega da sé, il secondo vuol dire che
  /// Prometheus non sta leggendo. Si dicono tutti e due.
  static String scrapeLine(
    DateTime? at,
    DateTime now, {
    required bool exporterOn,
    AppLocalizations? l10n,
  }) {
    final t = l10n ?? italianL10n;
    final when = at == null
        ? t.obNever
        : formatRelativeTime(at, now: now, words: relativeWordsOf(t));
    final line = t.obLastScrape(when);
    if (exporterOn) return line;
    return at == null ? t.obOffNever(line) : t.obOffNow(line);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final exporterOn = ref.watch(
      extendedSettingsProvider.select((s) => s.metricsExporterEnabled),
    );
    final now = ref.watch(metricsClockProvider)();
    final line = scrapeLine(
      ref.watch(lastScrapeProvider),
      now,
      exporterOn: exporterOn,
      l10n: context.l10n,
    );
    final stack = ref.watch(observabilityStackProvider);
    final up = stack.valueOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(line, style: SettingsText.helper),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final e in observabilityStackEndpoints)
              StatusPill(
                label: e.label,
                // Giù è grigio, non rosso: lo stack è facoltativo e vive
                // fuori dall'app, spento non è un guasto dell'app.
                tone: up == null
                    ? StatusTone.busy
                    : (up[e.service] ?? false)
                    ? StatusTone.ok
                    : StatusTone.idle,
              ),
            SettingsRefreshButton(
              tooltip: context.l10n.commonRetry,
              onPressed: stack.isLoading
                  ? null
                  : () => ref.invalidate(observabilityStackProvider),
            ),
          ],
        ),
      ],
    );
  }
}
