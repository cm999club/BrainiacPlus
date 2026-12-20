/// La costruzione del server MCP, condivisa dal wrapper stdio
/// (`tool/brainiac_mcp_server.dart`) e dal cuore dell'app
/// (`lib/core/gateway/gateway_mcp_backend.dart`): così le due vie danno le
/// stesse risposte perché montano lo stesso server sulle stesse cartelle.
///
/// **Dart puro, non Flutter**: il tool stdio gira senza motore Flutter.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dart_mcp/stdio.dart';

import '../../../core/services/linux_desktop_integration.dart'
    show LinuxDesktopIntegration;
import 'app_control.dart';
import 'brainiac_mcp_server.dart';
import 'mcp_spool.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Dove il server legge e scrive: le cartelle della persona, calcolate una
/// volta sola dall'ambiente.
class McpServerPaths {
  /// Dove l'app tiene chat e indici (`~/.local/share/<app id>`).
  final Directory appSupportDir;

  /// Le radici che la plancia scandaglia per i progetti.
  final List<String> projectRoots;

  /// La sandbox dell'agente, radice della memoria globale.
  final String sandboxRoot;

  /// La cartella delle richieste di `enqueue_agent` che l'app drena.
  final Directory spoolDir;

  /// Dove può stare la memoria delle run ([runMemoryCandidates]).
  final List<String> runMemory;

  const McpServerPaths({
    required this.appSupportDir,
    required this.projectRoots,
    required this.sandboxRoot,
    required this.spoolDir,
    required this.runMemory,
  });

  /// Le cartelle di sempre: gli stessi valori che il tool stdio calcolava
  /// a mano.
  factory McpServerPaths.fromEnvironment(Map<String, String> env) {
    final home = userHomeFrom(env) ?? '';
    final dataHome = env['XDG_DATA_HOME'] ?? '$home/.local/share';
    final sandbox = '$home/BrainiacPlus/agent_workspace';
    final support = Directory(
      '$dataHome/${LinuxDesktopIntegration.applicationId}',
    );
    return McpServerPaths(
      appSupportDir: support,
      projectRoots: [sandbox, '$home/sviluppo'],
      sandboxRoot: sandbox,
      spoolDir: Directory('${support.path}/mcp-spool'),
      // L'app scrive il grafo in <cwd di avvio>/.brainiac/: l'installata,
      // lanciata da $HOME, in ~/.brainiac/; un avvio dal repository in
      // ~/BrainiacPlus/.brainiac/. Si legge la più recente delle due, o
      // BRAINIAC_GRAPH se c'è.
      runMemory: [for (final f in runMemoryCandidates(env)) f.path],
    );
  }
}

/// Monta il server su [input]/[output] (righe JSON, come stdin e stdout).
///
/// [probe] e [appRunning] sono iniettabili: il tool stdio usa quelli veri
/// (`/v1/models` dei backend, `/proc`); l'app, che è viva per definizione,
/// passa `() => true`.
BrainiacMcpServer buildBrainiacMcpServer({
  required Stream<List<int>> input,
  required StreamSink<List<int>> output,
  required McpServerPaths paths,
  bool Function()? appRunning,
  BackendProbe? probe,
  AppControl? control,
}) {
  return BrainiacMcpServer(
    // stdioChannel fa la cornice: una riga JSON per messaggio.
    stdioChannel(input: input, output: output),
    appSupportDir: paths.appSupportDir,
    projectRoots: paths.projectRoots,
    sandboxRoot: paths.sandboxRoot,
    probe: probe ?? probeModels,
    // L'app è viva? Senza un'indicazione si deduce dal suo stesso stato.
    appRunning: appRunning ?? processAppRunning,
    spool: McpSpool(paths.spoolDir),
    runMemory: [for (final p in paths.runMemory) File(p)],
    // Solo dentro l'app: gli strumenti che la guidano (app_*, chat_*).
    control: control,
  );
}

/// Gli id dei modelli serviti, o null se il backend è spento. Solo
/// raggiungibilità: non prova che sappia generare.
Future<List<String>?> probeModels(String baseUrl) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
  try {
    final request = await client.getUrl(Uri.parse('$baseUrl/v1/models'));
    final response = await request.close().timeout(const Duration(seconds: 3));
    if (response.statusCode != 200) return null;
    final decoded = jsonDecode(await response.transform(utf8.decoder).join());
    if (decoded is! Map) return const [];
    final data = decoded['data'];
    if (data is! List) return const [];
    return [
      for (final m in data)
        if (m is Map && m['id'] is String) m['id'] as String,
    ];
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// Se un processo di BrainiacPlus gira adesso, letto da /proc: serve solo
/// a dire al client se il task parte subito o al prossimo avvio.
bool processAppRunning() {
  try {
    for (final entry in Directory('/proc').listSync()) {
      final pid = entry.path.split('/').last;
      if (int.tryParse(pid) == null) continue;
      try {
        final exe = Link('${entry.path}/exe').targetSync();
        if (exe.endsWith('/brainiac_plus')) return true;
      } on FileSystemException {
        // Processo di un altro utente, o morto nel frattempo.
      }
    }
  } on FileSystemException {
    return false;
  }
  return false;
}
