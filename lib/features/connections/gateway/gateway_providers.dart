import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_version.dart';
import '../../../core/gateway/gateway_client.dart';
import '../../../core/gateway/gateway_core_router.dart';
import '../../../core/gateway/gateway_mcp_backend.dart';
import '../../../core/gateway/gateway_process.dart';
import '../../../core/gateway/gateway_rpc_channel.dart';
import '../../../core/gateway/gateway_token_file.dart';
import '../../ai_assistant/mcp/brainiac_mcp_factory.dart';
import '../../settings/providers/extended_settings_provider.dart';
import 'app_control_host.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Come si avvia il gateway. Iniettabile: i test mettono un processo finto.
///
/// Sotto `flutter test` il predefinito non lancia nessun processo (come
/// `LinuxAutostartController` non scrive nessun file): un test che
/// dimenticasse l'override non deve far partire un gateway vero.
final gatewayStarterProvider = Provider<GatewayStarter>((ref) {
  if (Platform.environment['FLUTTER_TEST'] == 'true') {
    return (exe, args) => Future<Process>.error(
      StateError('Sotto flutter test il gateway non si avvia.'),
    );
  }
  return (exe, args) => Process.start(exe, args);
});

/// Dove sta il binario: il bundle, poi (in sviluppo) `build/gateway/`.
final gatewayBinaryPathProvider = Provider<String>((ref) {
  final bundled = gatewayBinaryPath(
    resolvedExecutable: Platform.resolvedExecutable,
    env: Platform.environment,
  );
  if (File(bundled).existsSync()) return bundled;
  final dev = '${Directory.current.path}/build/gateway/brainiac-gateway';
  return File(dev).existsSync() ? dev : bundled;
});

/// La cartella di casa, dove vive `~/.brainiac/gateway/`. Vuota se `HOME`
/// non c'è: chi scrive un token rifiuta, mai una cartella temporanea.
/// Iniettabile: i test usano una cartella temporanea e non toccano mai il
/// vero `~/.brainiac` (sotto `flutter test` il predefinito è una cartella
/// che non esiste).
final gatewayHomeProvider = Provider<String>((ref) {
  if (Platform.environment['FLUTTER_TEST'] == 'true') {
    return '${Directory.systemTemp.path}/brainiac_no_home_under_test';
  }
  return userHomeDir() ?? '';
});

/// Il file dei log del gateway (stderr), `~/.brainiac/logs/gateway.log`.
final gatewayLogFileProvider = Provider<File>((ref) {
  final home = userHomeDir() ?? Directory.systemTemp.path;
  return File('$home/.brainiac/logs/gateway.log');
});

/// Il server MCP dentro l'app, a cui il gateway chiede strumenti e risorse.
/// Si monta alla prima richiesta e si chiude con l'app.
final gatewayMcpBackendProvider = Provider<GatewayMcpBackend>((ref) {
  final backend = GatewayMcpBackend.lazy(
    McpServerPaths.fromEnvironment(Platform.environment),
    // L'app aperta: Claude Code e Desktop la guidano (app_*, chat_*).
    control: ref.read(appControlProvider),
  );
  ref.onDispose(() => unawaited(backend.close()));
  return backend;
});

/// Il processo del gateway. Tenuto in vita finché c'è l'app; parte solo
/// quando [gatewaySyncProvider] lo chiede (registro con almeno un client).
final gatewayProcessProvider = Provider<GatewayProcess>((ref) {
  late final GatewayProcess process;
  process = GatewayProcess(
    start: ref.watch(gatewayStarterProvider),
    binaryPath: ref.watch(gatewayBinaryPathProvider),
    log: ref.watch(gatewayLogFileProvider),
    attach: (channel) => _attachCore(ref, channel, () => process),
  );
  ref.onDispose(process.dispose);
  return process;
});

/// Lo stato del gateway, per le card.
final gatewayStateProvider = StreamProvider<GatewayState>((ref) async* {
  final process = ref.watch(gatewayProcessProvider);
  yield process.state;
  yield* process.states;
});

/// Il cuore risponde a `hello` e alle richieste `mcp.*` ([GatewayCoreRouter]),
/// poi manda `clients.set`: il gateway vede solo le impronte, mai un token.
void _attachCore(
  Ref ref,
  GatewayRpcChannel channel,
  GatewayProcess Function() process,
) {
  GatewayCoreRouter(
    mcp: ref.read(gatewayMcpBackendProvider),
    coreVersion: kAppVersion,
    seen: (clientId, at) => _markSeen(ref, clientId, at),
    onHello: (channel) {
      // La risposta parte per prima; il registro subito dopo.
      Timer.run(() => sendGatewayClients(channel, _currentClients(ref)));
      process().markHello();
    },
  ).attach(channel);
}

/// Aggiorna `lastSeenAt` del client: lo legge il dialogo di chiusura. Un id
/// sconosciuto (client tolto nel frattempo) non fa niente.
void _markSeen(Ref ref, String clientId, DateTime at) {
  final settings = ref.read(extendedSettingsProvider);
  if (!settings.gatewayClients.any((c) => c.id == clientId)) return;
  unawaited(
    ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(
          settings.copyWith(
            gatewayClients: [
              for (final c in settings.gatewayClients)
                c.id == clientId ? c.copyWith(lastSeenAt: at) : c,
            ],
          ),
        ),
  );
}

List<GatewayClient> _currentClients(Ref ref) =>
    ref.read(extendedSettingsProvider).gatewayClients;

/// Manda `clients.set` con [clients] (solo impronte). Un errore (gateway
/// morto o chiuso) non esce: il prossimo avvio rimanda il registro.
Future<void> sendGatewayClients(
  GatewayRpcChannel channel,
  List<GatewayClient> clients,
) async {
  try {
    await channel.call('clients.set', {
      'clients': [for (final c in clients) c.toGatewayJson()],
    });
  } on Object {
    // StateError a canale chiuso, GatewayRpcError se il gateway rifiuta.
  }
}

String _fingerprint(List<GatewayClient> clients) =>
    jsonEncode([for (final c in clients) c.toGatewayJson()]);

/// L'impronta del token nel file [path], o null se manca o non si legge.
String? _tokenFileSha(String home, String path) {
  if (home.isEmpty) return null;
  final trimmed = readGatewayTokenFile(path)?.trim() ?? '';
  return trimmed.isEmpty ? null : gatewayTokenSha256(trimmed);
}

/// Toglie `desktop.token`, il file che i ponti 1.1.0 e 1.2.0 leggono: senza,
/// un ponte vecchio non trova il token e passa alla sua riserva stdio. Un
/// link si toglie lui, mai il suo bersaglio (`File.delete` su un link non lo
/// segue); un errore non ferma l'avvio.
void _deleteLegacyDesktopTokenFile(String home) {
  if (home.isEmpty) return;
  final path = gatewayDesktopTokenPath(home);
  try {
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return;
    if (type == FileSystemEntityType.link) {
      Link(path).deleteSync();
    } else if (type == FileSystemEntityType.file) {
      File(path).deleteSync();
    }
  } on FileSystemException {
    // Non cancellabile: il client vecchio è comunque revocato.
  }
}

/// Revoca i collegamenti vecchi, una volta per avvio, prima che il gateway
/// parta:
/// - Claude Code della parte A (HTTP col token nel comando): resta solo il
///   client la cui impronta è quella di `claude-code.token`;
/// - Claude Desktop con un ponte vecchio: resta solo il client la cui
///   impronta è quella di `claude-desktop.token`; `desktop.token`, il file
///   dei ponti 1.1.0/1.2.0, si cancella.
/// Se ne ha tolto qualcuno alza `gatewayLegacyRevoked` e/o
/// `gatewayDesktopLegacyRevoked`, che la card mostra una volta ciascuno.
Future<void> _revokeLegacyClients(Ref ref) async {
  final settings = ref.read(extendedSettingsProvider);
  final home = ref.read(gatewayHomeProvider);
  final codeSha = _tokenFileSha(home, gatewayClaudeCodeTokenPath(home));
  final desktopSha = _tokenFileSha(home, gatewayClaudeDesktopTokenPath(home));
  _deleteLegacyDesktopTokenFile(home);
  var codeRevoked = false;
  var desktopRevoked = false;
  final kept = <GatewayClient>[];
  for (final c in settings.gatewayClients) {
    if (isLegacyClaudeCodeClient(c, codeSha)) {
      codeRevoked = true;
    } else if (isLegacyClaudeDesktopClient(c, desktopSha)) {
      desktopRevoked = true;
    } else {
      kept.add(c);
    }
  }
  if (!codeRevoked && !desktopRevoked) return;
  await ref
      .read(extendedSettingsProvider.notifier)
      .setSettings(
        settings.copyWith(
          gatewayClients: kept,
          gatewayLegacyRevoked: codeRevoked || settings.gatewayLegacyRevoked,
          gatewayDesktopLegacyRevoked:
              desktopRevoked || settings.gatewayDesktopLegacyRevoked,
        ),
      );
}

/// Tenuto vivo dalla shell (come `linuxAutostartSyncProvider`): il gateway
/// parte quando il registro passa da vuoto a pieno, si ferma quando torna
/// vuoto, e se i client cambiano mentre gira rimanda `clients.set`. La prima
/// volta che il registro ha dei client, e prima di accendere il gateway, si
/// revocano i collegamenti vecchi di Claude Code e di Claude Desktop
/// ([_revokeLegacyClients]).
final gatewaySyncProvider = Provider<void>((ref) {
  var migrated = false;
  var migrating = false;

  void apply(List<GatewayClient>? previous, List<GatewayClient> next) {
    final process = ref.read(gatewayProcessProvider);
    final wasEmpty = previous == null || previous.isEmpty;
    if (next.isEmpty) {
      if (!wasEmpty) unawaited(process.stop());
      return;
    }
    if (wasEmpty) {
      unawaited(process.ensureRunning());
      return;
    }
    final channel = process.channel;
    if (_fingerprint(previous) != _fingerprint(next) &&
        process.state is GatewayRunning &&
        channel != null) {
      unawaited(sendGatewayClients(channel, next));
    }
  }

  ref.listen<List<GatewayClient>>(
    extendedSettingsProvider.select((s) => s.gatewayClients),
    (previous, next) {
      if (migrated || next.isEmpty) {
        apply(previous, next);
        return;
      }
      if (migrating) return; // il giro dopo la migrazione li rilegge tutti
      migrating = true;
      unawaited(() async {
        // Un provider non scrive in un altro mentre si costruisce.
        await Future<void>.delayed(Duration.zero);
        try {
          await _revokeLegacyClients(ref);
        } on Object {
          // Non riuscire a scrivere le impostazioni non ferma il gateway.
        }
        migrated = true;
        apply(previous, ref.read(extendedSettingsProvider).gatewayClients);
      }());
    },
    fireImmediately: true,
  );
});

/// I client visti negli ultimi 10 minuti, col gateway acceso: li elenca il
/// dialogo «Chiudere BrainiacPlus?».
List<String> collectConnectedGatewayClients(Ref ref, {DateTime? now}) {
  final running = ref.read(gatewayProcessProvider).state is GatewayRunning;
  if (!running) return const [];
  final t = now ?? DateTime.now();
  return [
    for (final c in ref.read(extendedSettingsProvider).gatewayClients)
      if (c.lastSeenAt != null &&
          t.difference(c.lastSeenAt!) <= const Duration(minutes: 10))
        c.name,
  ];
}
