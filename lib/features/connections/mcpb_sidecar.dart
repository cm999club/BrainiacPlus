/// La versione dell'estensione per Claude Desktop, scritta da
/// `tool/mcpb/build.sh` accanto al pacchetto: `build/brainiacplus.mcpb.json`
/// con `{"version": "…"}`. Dentro il `.mcpb` non si guarda: un file senza
/// il suo sidecar è di una costruzione che non sappiamo, e va rifatto.
library;

import 'dart:convert';
import 'dart:io';

/// La prima versione che porta un `brainiac-mcp` di livello 5 (marcatore nei
/// byte; la 1.4.0 portava il 4), il ponte che legge `claude-desktop.token`
/// (1.3.0) e quello che controlla di chi è la porta (1.2.0): una versione più
/// bassa ha una riserva che non filtra come l'app e va reinstallata.
const kMcpbMinVersion = '1.4.1';

/// La versione dichiarata dal sidecar di [bundlePath], o null (manca, non si
/// legge, non è JSON, niente `version`).
String? readMcpbSidecarVersion(String bundlePath) {
  try {
    final json = jsonDecode(File('$bundlePath.json').readAsStringSync());
    final v = json is Map ? json['version'] : null;
    return v is String ? v : null;
  } on Object {
    return null;
  }
}

/// Vero se [version] è almeno [kMcpbMinVersion] (confronto numerico).
bool mcpbVersionIsCurrent(String? version) {
  if (version == null) return false;
  List<int>? parse(String v) {
    final parts = v.split('.').map(int.tryParse).toList();
    return parts.contains(null) || parts.isEmpty ? null : parts.cast<int>();
  }

  final have = parse(version);
  final need = parse(kMcpbMinVersion)!;
  if (have == null) return false;
  for (var i = 0; i < need.length; i++) {
    final h = i < have.length ? have[i] : 0;
    if (h != need[i]) return h > need[i];
  }
  return true;
}
