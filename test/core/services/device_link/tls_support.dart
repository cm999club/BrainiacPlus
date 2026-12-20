import 'dart:io';

import 'package:brainiac_plus/core/services/device_link/link_identity.dart';

/// Un certificato vero per i test, creato con openssl una volta per
/// processo in una cartella temporanea: i test del collegamento girano su
/// `wss://` come il desktop vero.
Future<LinkIdentity> testLinkIdentity() async {
  final cached = _identity;
  if (cached != null) return cached;
  final dir = await Directory.systemTemp.createTemp('brainiac_link_tls_');
  final identity = await loadOrCreateLinkIdentity(dir: dir.path);
  if (identity == null) {
    throw StateError('openssl non disponibile: servono /usr/bin/openssl');
  }
  return _identity = identity;
}

LinkIdentity? _identity;

/// Un WebSocket verso [port] su loopback che si fida solo di [identity].
Future<WebSocket> connectPinned(int port, LinkIdentity identity) {
  final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
    ..badCertificateCallback = (cert, _, _) =>
        certFingerprint(cert.der) == identity.fingerprint;
  return WebSocket.connect('wss://127.0.0.1:$port', customClient: client);
}
