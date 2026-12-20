import 'dart:convert';
import 'dart:io';
import 'dart:math';
import '../services/trusted_tools.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Il token di un client del gateway sta in un file della cartella
/// `~/.brainiac/gateway`, scritto e letto solo dall'app. Qui vivono i due
/// gesti, scritti per non seguire mai un link piantato da altri (un agente
/// con `run` può farlo): lo scrittore e il lettore.

/// Un token non si scrive o non si legge: il messaggio è per la persona.
class GatewayTokenFileException implements Exception {
  const GatewayTokenFileException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Il tetto di un file di token: un token sono 48 caratteri, 4 KiB è già
/// largo. Un file più grosso non è un token.
const int kGatewayTokenFileMaxBytes = 4096;

/// La cartella dei token per difetto: `~/.brainiac/gateway`. Senza `HOME`
/// (o vuota) si rifiuta: scrivere in una cartella temporanea di tutti
/// metterebbe il token dove non deve stare.
Directory gatewayTokenRoot(Map<String, String> env) {
  final home = userHomeFrom(env);
  if (home == null || home.isEmpty) {
    throw const GatewayTokenFileException(
      'la variabile HOME non è impostata: non so dove stia ~/.brainiac',
    );
  }
  return Directory('$home/.brainiac/gateway');
}

Directory _defaultRoot() => gatewayTokenRoot(Platform.environment);

Future<bool> _systemChmod(String path, String mode) async =>
    Platform.isWindows || await trustedChmod(path, mode);

final Random _random = Random.secure();

String _randomSuffix() => List.generate(
  8,
  (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

/// Scrive [token] in `<root>/<name>`: la cartella `0700` e il file `0600`,
/// mai leggibile da altri nemmeno per un istante, e senza mai seguire un
/// link.
///
/// - La cartella dev'essere una cartella vera (`lstat`): un link al suo
///   posto porterebbe il token dove l'ha scelto chi l'ha piantato.
/// - Si scrive in `<name>.<casuale>.tmp`, nome nuovo ogni volta e creato in
///   esclusiva: niente che sia già lì viene seguito o riempito. Come
///   `writeProjectEnv`.
/// - La rinomina su `<name>` sostituisce un link al posto della destinazione
///   senza seguirlo.
///
/// [chmod] è il seam dei test (vero quando riesce); per difetto il comando
/// di sistema. Se i permessi non si applicano non resta nessun file.
Future<void> writeGatewayTokenFile(
  String name,
  String token, {
  Directory? root,
  Future<bool> Function(String path, String mode)? chmod,
}) async {
  if (name.isEmpty || name.contains('/') || name.contains('\u0000')) {
    throw GatewayTokenFileException('Nome del file di token non valido: $name');
  }
  final dir = root ?? _defaultRoot();
  final setMode = chmod ?? _systemChmod;

  switch (FileSystemEntity.typeSync(dir.path, followLinks: false)) {
    case FileSystemEntityType.notFound:
      dir.createSync(recursive: true);
    case FileSystemEntityType.directory:
      break;
    default:
      throw GatewayTokenFileException(
        '${dir.path} non è una cartella vera (è un link o un file): '
        'non ci scrivo il token.',
      );
  }
  // Riletto dopo la creazione: un link comparso nel frattempo non passa.
  if (FileSystemEntity.typeSync(dir.path, followLinks: false) !=
      FileSystemEntityType.directory) {
    throw GatewayTokenFileException(
      '${dir.path} non è una cartella vera: non ci scrivo il token.',
    );
  }
  if (!await setMode(dir.path, '700')) {
    throw GatewayTokenFileException(
      'i permessi 0700 di ${dir.path} non sono stati applicati',
    );
  }

  final tmp = File('${dir.path}/$name.${_randomSuffix()}.tmp');
  tmp.createSync(exclusive: true);
  try {
    // Prima vuoto e privato, il token dopo.
    if (!await setMode(tmp.path, '600')) {
      throw GatewayTokenFileException(
        'i permessi 0600 di ${tmp.path} non sono stati applicati',
      );
    }
    tmp.writeAsStringSync(token, flush: true);
    tmp.renameSync('${dir.path}/$name');
  } on Object {
    try {
      if (FileSystemEntity.typeSync(tmp.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        tmp.deleteSync();
      }
    } on Object {
      // Resta un file vuoto e 0600, o con il token ma 0600: nessuna fuga.
    }
    rethrow;
  }
}

/// Il token nel file [path], o null: il file dev'essere un file regolare
/// (`lstat`, non un link, non una FIFO né una cartella). Non si apre
/// nient'altro, quindi una FIFO piantata non blocca chi legge.
///
/// Si leggono al massimo [kGatewayTokenFileMaxBytes] byte, si prende la
/// prima riga e solo quella si decodifica, senza spazi attorno (la stessa
/// regola di `readToken` del ponte Go): una coda dopo la prima riga, lunga o
/// con byte che non sono UTF-8, come lascia il `remember` di un
/// `brainiac-mcp` vecchio, non cambia il token. Una prima riga vuota, o con
/// spazi o NUL dentro, o non UTF-8, non è un token: null. Senza un a capo
/// entro il tetto la riga è tutta quella che si è letta: se il file è più
/// grande è troppo lungo per un token (il ponte Go qui prende i primi byte:
/// Dart è più severo). La forma non si controlla (la stessa regola vale per
/// i token Meta).
String? readGatewayTokenFile(String path) {
  RandomAccessFile? f;
  try {
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.file) {
      return null;
    }
    f = File(path).openSync();
    final length = f.lengthSync();
    final bytes = f.readSync(kGatewayTokenFileMaxBytes);
    final nl = bytes.indexOf(0x0A);
    if (nl < 0 && length > kGatewayTokenFileMaxBytes) return null;
    final line = nl < 0 ? bytes : bytes.sublist(0, nl);
    final first = utf8.decode(line).trim();
    if (first.isEmpty || first.contains(RegExp(r'[\s\u0000]'))) return null;
    return first;
  } on Object {
    return null;
  } finally {
    f?.closeSync();
  }
}

/// Every bridge token file under [home]: the ones whose values are hidden
/// from a model, an MCP client or an exporter. The one list: the core's
/// scrubber ([gatewayKnownSecrets]) and the agent's executor both read it.
/// (The names match gateway_client.dart, which pulls in package:crypto and
/// so cannot be imported here; `gateway_token_names_test` pins them.)
List<String> gatewayBridgeTokenPaths(String home) => [
  '$home/.brainiac/gateway/claude-desktop.token',
  '$home/.brainiac/gateway/desktop.token', // the old file, while it exists
  '$home/.brainiac/gateway/claude-code.token',
];
