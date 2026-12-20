import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/device_link/p2p/p2p_host.dart';
import '../../../core/services/device_link/relay/relay_host_bridge.dart';
import '../../../core/services/device_link/relay/relay_protocol.dart';
import '../../../core/services/device_link/relay/relay_store.dart';
import '../../connections/gateway/gateway_providers.dart';
import '../../settings/providers/extended_settings_provider.dart';
import 'device_link_providers.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Stanza e chiave di questo PC sul punto d'incontro, create la prima
/// volta in `~/.brainiac/device_link/relay.json`. Sotto `flutter test` è
/// null: nessun `relay.json` si legge o si crea nel vero `~/.brainiac`.
final relayCredentialsProvider = FutureProvider<RelayCredentials?>((ref) async {
  if (Platform.environment['FLUTTER_TEST'] == 'true') return null;
  final home = userHomeDir();
  if (home == null || home.isEmpty) return null;
  return loadOrCreateRelayCredentials(dir: '$home/.brainiac/device_link');
});

/// Dove sta la stanza di questo PC, o null se il punto d'incontro è spento
/// (nessun indirizzo nelle impostazioni) o le credenziali non ci sono.
final relayEndpointProvider = Provider<RelayEndpoint?>((ref) {
  final url = ref.watch(extendedSettingsProvider.select((s) => s.relayUrl));
  if (url.trim().isEmpty) return null;
  final credentials = ref.watch(relayCredentialsProvider).valueOrNull;
  if (credentials == null) return null;
  return RelayEndpoint.tryParse(url, credentials.room);
});

/// Il ponte verso il punto d'incontro, ricostruito se cambia la stanza.
final relayHostBridgeProvider = Provider<RelayHostBridge?>((ref) {
  // Prima l'indirizzo: senza punto d'incontro le credenziali non si
  // leggono né si creano.
  final endpoint = ref.watch(relayEndpointProvider);
  if (endpoint == null) return null;
  final key = ref.watch(relayCredentialsProvider).valueOrNull?.hostKey;
  if (key == null) return null;
  final server = ref.watch(deviceLinkServerProvider);
  final bridge = RelayHostBridge(
    endpoint: endpoint,
    hostKey: key,
    // Solo se la porta ascolta sul loopback: è lì che il ponte si collega.
    localPort: () =>
        server.boundAddresses.contains(InternetAddress.loopbackIPv4.address)
        ? server.boundPort
        : null,
  );
  ref.onDispose(bridge.dispose);
  return bridge;
});

/// Il ponte acceso se e solo se la porta dei telefoni è aperta: la stessa
/// regola del consenso (un invito sullo schermo o un telefono collegato).
final relayHostSyncProvider = Provider<void>((ref) {
  final bridge = ref.watch(relayHostBridgeProvider);
  if (bridge == null) return;
  final server = ref.watch(deviceLinkServerProvider);
  void apply() {
    if (server.isOpen) {
      bridge.start();
    } else {
      unawaited(bridge.stop());
    }
  }

  apply();
  final sub = server.portChanges.listen((_) => apply());
  ref.onDispose(sub.cancel);
});

/// Lo stato del ponte, per la riga nelle impostazioni dei telefoni.
final relayHostStateProvider = StreamProvider<RelayHostState>((ref) async* {
  final bridge = ref.watch(relayHostBridgeProvider);
  if (bridge == null) {
    yield RelayHostState.off;
    return;
  }
  yield bridge.state;
  yield* bridge.states;
});

/// La strada diretta coi telefoni (tappa 3): `brainiac-gateway p2p`,
/// avviato alla prima offerta. Usa lo stesso binario e lo stesso avvio del
/// gateway, quindi sotto `flutter test` non parte.
final p2pHostProvider = Provider<P2pHost>((ref) {
  final server = ref.watch(deviceLinkServerProvider);
  final start = ref.watch(gatewayStarterProvider);
  final host = P2pHost(
    binary: ref.watch(gatewayBinaryPathProvider),
    port: () => server.boundPort ?? ref.read(deviceLinkPortProvider),
    start: start,
  );
  ref.onDispose(() => unawaited(host.dispose()));
  return host;
});
