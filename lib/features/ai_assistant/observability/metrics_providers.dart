import 'dart:async';
import 'dart:developer' show log;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/local_ai_presets.dart';
import '../../dashboard/controllers/projects_provider.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/providers/llm_client_provider.dart';
import '../controllers/background_agents_provider.dart';
import '../models/background_task.dart';
import '../services/background_agent_queue.dart';
import '../knowledge/graph_recorder.dart';
import '../knowledge/knowledge_graph.dart';
import '../knowledge/knowledge_graph_controller.dart';
import 'metrics_http_server.dart';
import 'metrics_label_settings.dart';
import 'metrics_labels.dart';
import 'metrics_registry.dart';
import 'otlp_exporter.dart';
import 'stack_probe.dart';
import '../usage/usage_providers.dart';
import '../vault/vault_sync.dart';

/// The one [BrainiacMetrics] instance runs, queue and backend state report to.
final metricsProvider = Provider<BrainiacMetrics>((ref) => BrainiacMetrics());

/// Exporter port. A Provider so tests can override it to 0 (ephemeral,
/// loopback-only) instead of squatting the real 9464.
final metricsExporterPortProvider = Provider<int>((ref) => 9464);

/// Maps the active preset to the metric-label names of its backend pair.
/// Closed cardinality by construction: ollama | ds4 | llamacpp | custom.
({String primary, String? fallback}) metricBackendNames(String? presetId) {
  switch (LocalAiPresets.parse(presetId)) {
    case LocalAiBackend.ollama:
      return (primary: 'ollama', fallback: 'ds4');
    case LocalAiBackend.ds4:
      return (primary: 'ds4', fallback: 'ollama');
    case LocalAiBackend.llamacpp:
      return (primary: 'llamacpp', fallback: 'ollama');
    case LocalAiBackend.custom:
      return (primary: 'custom', fallback: null);
  }
}

/// Quando Prometheus ha letto `/metrics` l'ultima volta; null = mai da
/// quando l'app è partita. Prima nessuna superficie lo diceva e Prometheus
/// è rimasto giù per settimane: ora la card Osservabilità mostra «mai».
/// Vive fuori dall'exporter, così spegnere e riaccendere le metriche non
/// cancella l'ultimo scrape visto.
final lastScrapeProvider = StateProvider<DateTime?>((ref) => null);

/// «Adesso» per le etichette «N min fa» della card: sostituibile nei test.
final metricsClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// The probe behind the stack dots. A Provider so tests never touch the
/// network.
final stackProberProvider = Provider<StackProber>((ref) => httpStackProber);

/// Prometheus, Grafana and openlit, up or down, read on loopback. Nessun
/// timer: si sonda solo mentre la card è montata (autoDispose) e quando si
/// tocca «Riprova». Never throws: a probe that fails reads as down.
final observabilityStackProvider =
    FutureProvider.autoDispose<Map<StackService, bool>>(
      (ref) => probeObservabilityStack(ref.watch(stackProberProvider)),
    );

/// Owns the /metrics HTTP server lifecycle, following the settings toggle:
/// watching the flag means flipping it rebuilds this provider, whose dispose
/// stops the previous server before a new one starts.
final metricsExporterProvider = Provider<void>((ref) {
  final enabled = ref.watch(
    extendedSettingsProvider.select((s) => s.metricsExporterEnabled),
  );
  if (!enabled) return;
  // Il controller, non il ref: uno scrape che arriva mentre il server si
  // chiude non deve usare un ref già smaltito.
  final lastScrape = ref.read(lastScrapeProvider.notifier);
  final server = MetricsHttpServer(
    () => ref.read(metricsProvider).registry.render(),
    port: ref.read(metricsExporterPortProvider),
    onScrape: (at) => lastScrape.state = at,
  );
  unawaited(
    server.start().then((status) {
      if (!status.running) {
        log('metrics exporter disabled: ${status.reason}');
      } else {
        log('metrics exporter on ${status.addresses.join(', ')}');
      }
    }),
  );
  ref.onDispose(() => unawaited(server.stop()));
});

/// Keeps the opt-in project series in step with their switch and with the
/// dashboard's projects (F4 spec, §4.6): declared at 0 when it is switched
/// on and whenever the list changes, gone when it is switched off. The
/// projects are watched only while the opt-in is on: with it off, nothing
/// about a project is read for the metrics.
///
/// The opt-in holds only while «Metriche Prometheus» is on: with the
/// metrics off its switch is disabled, so the user could not take it back,
/// and the OTLP spans (on by default) kept carrying the folder name to
/// openlit. Off, the labels are cleared and [observeRun] gives the span
/// none.
final metricsProjectSeriesProvider = Provider<void>((ref) {
  final m = ref.read(metricsProvider);
  final metricsOn = ref.watch(
    extendedSettingsProvider.select((s) => s.metricsExporterEnabled),
  );
  if (!metricsOn || !ref.watch(metricsProjectLabelsProvider)) {
    m.clearProjectSeries();
    return;
  }
  // Still scanning: no project is known yet, only other and none.
  final projects = ref.watch(workspaceProjectsProvider).valueOrNull ?? const [];
  m.syncProjectSeries(projectLabels([for (final p in projects) p.path]));
});

/// Pushes live state (queue depth, backend reachability, failover) into the
/// gauges. Split from the exporter so metrics keep updating even while the
/// HTTP server is toggled off — turning it back on serves current values.
final metricsWiringProvider = Provider<void>((ref) {
  final m = ref.read(metricsProvider);

  // Kept alive (and rebuilt on every change it watches) by this listener.
  ref.listen<void>(metricsProjectSeriesProvider, (_, _) {});

  // The memory as loaded from disk, at startup: a scrape before the first
  // run already says how many runs it holds. Every record after that also
  // reaches the gauge through onGraphChanged.
  ref.listen<KnowledgeGraph>(
    knowledgeGraphProvider,
    (_, graph) => m.setKnowledgeNodes(graph),
    fireImmediately: true,
  );

  ref.listen<BackgroundQueueState>(backgroundAgentQueueProvider, (_, next) {
    m.setQueueDepth(
      queued: next.tasks.where((t) => t.status == TaskStatus.queued).length,
      running: next.tasks.where((t) => t.status == TaskStatus.running).length,
    );
  }, fireImmediately: true);

  ref.listen<AsyncValue<({bool primary, bool? fallback})>>(
    backendStatusProvider,
    (_, next) {
      next.whenData((s) {
        final names = metricBackendNames(
          ref.read(extendedSettingsProvider).aiBackendPreset,
        );
        m.setBackendUp(names.primary, s.primary);
        final fallbackName = names.fallback;
        final fallbackUp = s.fallback;
        if (fallbackName != null && fallbackUp != null) {
          m.setBackendUp(fallbackName, fallbackUp);
        }
      });
    },
    fireImmediately: true,
  );

  ref.listen<String?>(activeBackendUrlProvider, (_, servedUrl) {
    final st = ref.read(extendedSettingsProvider);
    final primary = st.aiTarget.baseUrl;
    m.setFailover(servedUrl != null && !servedUrl.startsWith(primary));
  }, fireImmediately: true);
});

/// The (stateless) OTLP exporter for agent-run spans.
final otlpExporterProvider = Provider<OtlpRunExporter>(
  (ref) => const OtlpRunExporter(),
);

/// Dispatches one finished run to every observer — Prometheus facade and
/// OTLP exporter — each individually guarded: a broken observer must never
/// break the record path that feeds it.
void observeRun(Ref ref, String taskId, String request, RunMeta meta) {
  // One label for the counters and the span: null with the opt-in off.
  String? project;
  try {
    final metrics = ref.read(metricsProvider);
    project = metrics.projectLabelFor(meta.project);
    metrics.onRun(meta, projectLabel: project);
  } catch (_) {}
  // The usage ledger: tokens and GPU energy of every run, for the
  // «Consumi» page. Guarded inside, like every observer here.
  recordRunUsage(ref, meta);
  scheduleVaultSync(ref, meta); // the Obsidian vault (F6), guarded inside
  try {
    if (ref.read(extendedSettingsProvider).otlpExportEnabled) {
      unawaited(
        ref
            .read(otlpExporterProvider)
            .export(taskId, request, meta, projectLabel: project),
      );
    }
  } catch (_) {}
}
