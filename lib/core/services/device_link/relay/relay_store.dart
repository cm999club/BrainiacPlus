import 'dart:convert';
import 'dart:io';

import '../../../gateway/gateway_token_file.dart'
    show readGatewayTokenFile, writeGatewayTokenFile;
import 'relay_protocol.dart';

/// Il nome del file con stanza e chiave, in `~/.brainiac/device_link/`:
/// una cartella fra quelle segrete (tmpfs dentro `run`, rifiutata dagli
/// strumenti dei file).
const relayCredentialsFile = 'relay.json';

/// Stanza e chiave di questo PC, create la prima volta.
///
/// Scritte con lo scrittore dei token (cartella 0700, file 0600, mai
/// attraverso un link), su una riga sola. Null se non si può scrivere: il
/// ponte allora resta spento.
Future<RelayCredentials?> loadOrCreateRelayCredentials({
  required String dir,
  Future<bool> Function(String path, String mode)? chmod,
}) async {
  final path = '$dir/$relayCredentialsFile';
  final raw = readGatewayTokenFile(path);
  if (raw != null) {
    try {
      final existing = RelayCredentials.fromJson(jsonDecode(raw));
      if (existing != null) return existing;
    } on FormatException {
      // Storto: se ne fanno di nuove.
    }
  }
  final fresh = RelayCredentials.generate();
  try {
    await writeGatewayTokenFile(
      relayCredentialsFile,
      jsonEncode(fresh.toJson()),
      root: Directory(dir),
      chmod: chmod,
    );
  } on Object {
    return null;
  }
  return fresh;
}
