import 'dart:developer' show log;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

/// Grafana della workstation (`~/ai/compose/monitoring.yml`), solo su
/// questa macchina.
const grafanaBaseUrl = 'http://localhost:3001';

/// Il dashboard degli agenti, provisionato da
/// `docs/observability/grafana-brainiacplus-agents.json`. Prima non lo
/// apriva nessuna schermata: l'unico link Grafana dell'app era quello GPU.
final grafanaAgentsDashboard = Uri.parse(
  '$grafanaBaseUrl/d/brainiacplus-agents',
);

/// Il dashboard della GPU, dietro il chip tok/s della chat.
final grafanaGpuDashboard = Uri.parse('$grafanaBaseUrl/d/llm-locale-r9700');

/// Apre un dashboard nel browser. Sostituibile nei test: nessun browser
/// vero da un widget test.
typedef GrafanaLauncher = Future<void> Function(Uri uri);

final grafanaLauncherProvider = Provider<GrafanaLauncher>(
  (ref) => launchGrafana,
);

/// Best-effort, come il chip GPU: con Grafana spento il browser mostra il
/// suo errore di connessione. Never throws — a missing URL handler is
/// logged, not a crash of the screen that asked.
Future<void> launchGrafana(Uri uri) async {
  try {
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      // Su Linux desktop l'applicazione esterna può mancare: il gestore
      // predefinito del browser sì.
      await launchUrl(uri);
    }
  } catch (e) {
    log('grafana: cannot open $uri: $e');
  }
}
