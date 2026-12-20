/// Il livello di scrub di `build/brainiac-mcp` lo dice il binario stesso, ma
/// **senza eseguirlo**: la pagina Connessioni legge i byte del file e cerca
/// il marcatore `brainiac-mcp scrub=N` che il codice compilato porta dentro
/// (`mcpScrubMarker`, la stessa riga che `--version` stampa). Eseguire un
/// file di `build/` all'apertura della pagina farebbe girare, fuori da ogni
/// recinto, un binario che un agente può aver messo lì.
///
/// Un binario senza il marcatore, o col livello più basso di quello
/// dell'app, è vecchio: serve i token e le chiavi in chiaro, e non va né nel
/// `--fallback` del ponte né nei comandi di Codex e Cursor. Nessun file
/// accanto al binario decide niente. Non è un'autenticazione: dice quanto è
/// vecchia la compilazione, non chi l'ha fatta.
library;

import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../ai_assistant/mcp/mcp_scrub_level.dart';

const List<int> _prefix = [
  // "brainiac-mcp scrub="
  0x62, 0x72, 0x61, 0x69, 0x6e, 0x69, 0x61, 0x63, 0x2d, 0x6d, 0x63, 0x70, //
  0x20, 0x73, 0x63, 0x72, 0x75, 0x62, 0x3d,
];

const int _chunk = 1 << 20;
const int _maxDigits = 9;

/// The most of a file that is read: a real binary is tens of MB.
const int kMcpBinaryMaxScanBytes = 256 << 20;

/// The whole scan's time limit; past it the isolate is killed.
const Duration kMcpBinaryScanTimeout = Duration(seconds: 20);

/// Il livello più alto che il marcatore dichiara nei byte di [binaryPath], o
/// null se il file non si legge o non lo porta. Il file di `build/` non è
/// fidato: dev'essere un file regolare (`lstat`: non un link, non una FIFO,
/// non un socket), se ne leggono al massimo [maxBytes], e l'intera scansione
/// ha un tetto di tempo, scaduto il quale l'isolate si uccide. Un rifiuto, un
/// tetto o un tempo scaduto valgono null (binario vecchio). Gira su un
/// isolate: un binario pesa decine di MB e la pagina non si ferma.
Future<int?> readMcpBinaryScrubLevel(
  String binaryPath, {
  Duration timeout = kMcpBinaryScanTimeout,
  int maxBytes = kMcpBinaryMaxScanBytes,
}) async {
  try {
    if (FileSystemEntity.typeSync(binaryPath, followLinks: false) !=
        FileSystemEntityType.file) {
      return null;
    }
  } on Object {
    return null;
  }
  final port = ReceivePort();
  Isolate? isolate;
  try {
    isolate = await Isolate.spawn<(SendPort, String, int)>(_scanEntry, (
      port.sendPort,
      binaryPath,
      maxBytes,
    ));
    final answer = await port.first.timeout(timeout);
    return answer is int && answer >= 0 ? answer : null;
  } on Object {
    return null;
  } finally {
    isolate?.kill(priority: Isolate.immediate);
    port.close();
  }
}

void _scanEntry((SendPort, String, int) args) {
  final (port, path, maxBytes) = args;
  port.send(scanMcpBinaryScrubLevel(path, maxBytes: maxBytes) ?? -1);
}

/// [readMcpBinaryScrubLevel], sul thread che chiama (lo usa l'isolate; i
/// test lo chiamano direttamente).
int? scanMcpBinaryScrubLevel(
  String binaryPath, {
  int maxBytes = kMcpBinaryMaxScanBytes,
}) {
  RandomAccessFile? f;
  try {
    f = File(binaryPath).openSync();
    var best = -1;
    var carry = Uint8List(0);
    final window = _prefix.length + _maxDigits;
    var total = 0;
    while (true) {
      final read = f.readSync(_chunk);
      if (read.isEmpty) break;
      total += read.length;
      // Past the cap this is no binary of ours: stale.
      if (total > maxBytes) return null;
      final buf = Uint8List(carry.length + read.length)
        ..setRange(0, carry.length, carry)
        ..setRange(carry.length, carry.length + read.length, read);
      final last = buf.length - _prefix.length;
      for (var i = 0; i <= last; i++) {
        if (buf[i] != 0x62) continue;
        var k = 1;
        while (k < _prefix.length && buf[i + k] == _prefix[k]) {
          k++;
        }
        if (k < _prefix.length) continue;
        var at = i + _prefix.length;
        var n = 0;
        var digits = 0;
        while (at < buf.length && digits < _maxDigits) {
          final c = buf[at];
          if (c < 0x30 || c > 0x39) break;
          n = n * 10 + (c - 0x30);
          digits++;
          at++;
        }
        if (digits > 0 && n > best) best = n;
      }
      final keep = buf.length < window ? buf.length : window;
      carry = Uint8List.sublistView(buf, buf.length - keep);
    }
    return best < 0 ? null : best;
  } on Object {
    return null;
  } finally {
    f?.closeSync();
  }
}

/// Vero se il binario nasconde i segreti come il codice di adesso: porta un
/// marcatore con un livello di almeno [kMcpScrubLevel].
Future<bool> mcpBinaryIsCurrent(
  String binaryPath, {
  Duration timeout = kMcpBinaryScanTimeout,
  int maxBytes = kMcpBinaryMaxScanBytes,
}) async {
  final level = await readMcpBinaryScrubLevel(
    binaryPath,
    timeout: timeout,
    maxBytes: maxBytes,
  );
  return level != null && level >= kMcpScrubLevel;
}

/// Il comando che compila il binario.
String mcpBinaryCompileCommand(String projectRoot) =>
    'cd $projectRoot && dart compile exe tool/brainiac_mcp_server.dart '
    '-o build/brainiac-mcp';
