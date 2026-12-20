library;

import 'dart:io';

import '../../core/gateway/gateway_client.dart' show gatewayClaudeCodeTokenPath;
import 'gateway/gateway_bridge_command.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Come un assistente AI esterno si collega a BrainiacPlus.
///
/// Logica pura, senza widget: così si prova senza montare niente, e la
/// pagina resta un disegno sopra fatti verificabili.

/// Quanto si sa di un client su QUESTA macchina.
enum ClientPresence {
  /// Trovato: il suo eseguibile o la sua cartella di configurazione c'è.
  found,

  /// Non trovato qui. Non vuol dire che non esista — vuol dire che non
  /// risulta installato su questa macchina.
  notFound,

  /// Non si è ancora guardato.
  unknown,
}

/// Come si registra un server MCP in un client.
enum RecipeKind {
  /// Un comando da incollare in un terminale.
  command,

  /// Un blocco da mettere nel file di configurazione del client.
  configBlock,

  /// Un pacchetto da trascinare sull'app: l'estensione la installa lei.
  bundle,

  /// Il ponte del gateway (`brainiac-gateway bridge`): un comando da
  /// incollare, senza token. Il ponte legge il suo da un file `0600` che
  /// scrive il pulsante «Aggiungi Claude Code», e controlla chi ascolta la
  /// porta prima di mandarglielo.
  bridge,
}

/// Un assistente a cui si può prestare questo server.
class McpClientRecipe {
  final String name;

  /// Una riga su cosa è, per chi non lo conosce.
  final String what;

  final RecipeKind kind;

  /// Il comando o il blocco, già compilato col percorso di questa
  /// installazione.
  final String snippet;

  /// Dove va messo il blocco. Null per i comandi, che non vanno in un
  /// file.
  final String? configPath;

  final ClientPresence presence;

  /// Vero solo per ciò che è stato **provato** su questa macchina, non per
  /// ciò che dovrebbe funzionare. La pagina lo dice, perché «dovrebbe» e
  /// «l'ho visto funzionare» non sono la stessa promessa.
  final bool verified;

  /// Perché la ricetta scritta sopra NON basta, quando si è misurato che
  /// non basta. Null quando non risulta niente contro.
  ///
  /// Esiste perché è successo: il blocco in
  /// `claude_desktop_config.json` è stato scritto, l'app riavviata, e al
  /// riavvio l'app ha **riscritto quel file** scartando `mcpServers`.
  /// Una pagina che continuasse a dare quel consiglio manderebbe l'utente
  /// a sbattere ogni volta.
  final String? caveat;

  /// I passi da fare, in ordine, quando non basta un comando. Vuoto altrimenti.
  final List<String> steps;

  /// Una riga sopra lo [snippet] e una sotto (il ponte di Claude Code:
  /// togliere la registrazione vecchia, poi riavviare). Null se non servono.
  final String? before;
  final String? after;

  const McpClientRecipe({
    required this.name,
    required this.what,
    required this.kind,
    required this.snippet,
    required this.presence,
    this.configPath,
    this.verified = false,
    this.caveat,
    this.steps = const [],
    this.before,
    this.after,
  });
}

/// Costruisce le ricette per il binario che sta in [binaryPath].
///
/// [gatewayBinaryPath] è il binario del gateway che Claude Code lancia come
/// ponte; senza (o se non esiste) la ricetta di Claude Code non ha comando.
///
/// [binaryCurrent]: il binario stdio porta il marcatore di uno scrub di
/// almeno il livello dell'app (`mcpBinaryIsCurrent`, che legge i byte). Solo allora va nella riserva
/// di Claude Code e nei comandi di Codex e Cursor; altrimenti questi non
/// hanno comando, e la pagina chiede prima di ricostruirlo. Senza, falso.
///
/// [exists] e [onPath] sono iniettati: un test non deve dipendere da cosa
/// è installato sulla macchina che lo esegue.
List<McpClientRecipe> mcpClientRecipes({
  required String binaryPath,
  required String home,
  String? gatewayBinaryPath,
  String? bundlePath,
  bool binaryCurrent = false,
  bool Function(String path)? exists,
  bool Function(String binary)? onPath,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final fileExists =
      exists ?? (p) => File(p).existsSync() || Directory(p).existsSync();
  final inPath = onPath ?? _defaultOnPath;

  ClientPresence presence(bool found) =>
      found ? ClientPresence.found : ClientPresence.notFound;

  // Lo stesso oggetto che la documentazione MCP usa, e che quasi ogni
  // client accetta: cambia il file in cui va, non la sua forma.
  String mcpServersBlock() =>
      '{\n'
      '  "mcpServers": {\n'
      '    "brainiacplus": {\n'
      '      "command": "$binaryPath",\n'
      '      "args": []\n'
      '    }\n'
      '  }\n'
      '}';

  final gatewayReady =
      gatewayBinaryPath != null && fileExists(gatewayBinaryPath);

  return [
    McpClientRecipe(
      name: 'Claude Code',
      what: t.cnWhatClaudeCode,
      kind: RecipeKind.bridge,
      // Lo stesso comando della card «Client collegati» (gatewayBridgeCommand):
      // senza token, che sta nel file che scrive «Aggiungi Claude Code».
      snippet: gatewayReady
          ? gatewayBridgeCommand(
              gatewayBinary: gatewayBinaryPath,
              tokenFile: gatewayClaudeCodeTokenPath(home),
              fallback: binaryCurrent && fileExists(binaryPath)
                  ? binaryPath
                  : null,
            )
          : '',
      before: t.cnBridgeBefore,
      after: t.cnBridgeAfter,
      presence: presence(inPath('claude')),
      // Non ancora provato dal vivo con l'utente.
      verified: false,
    ),
    // Il pacchetto, non il file di configurazione: su questa build l'app
    // riscrive claude_desktop_config.json all'avvio e scarta mcpServers
    // — misurato, la chiave sparisce al riavvio. I server che le
    // funzionano arrivano dalle Estensioni, ed è lì che va questo.
    McpClientRecipe(
      name: 'Claude Desktop',
      what: t.cnWhatDesktop,
      kind: RecipeKind.bundle,
      snippet: bundlePath ?? 'tool/mcpb/build.sh',
      configPath: bundlePath,
      presence: presence(fileExists('$home/.config/Claude')),
      steps: [t.cnDesktopStep1, t.cnDesktopStep2, t.cnDesktopStep3],
      caveat: t.cnDesktopCaveat,
    ),
    McpClientRecipe(
      name: 'Codex CLI',
      what: t.cnWhatCodex,
      kind: RecipeKind.configBlock,
      snippet: binaryCurrent ? mcpServersBlock() : '',
      configPath: '$home/.codex/',
      presence: presence(inPath('codex') || fileExists('$home/.codex')),
    ),
    McpClientRecipe(
      name: 'Cursor',
      what: t.cnWhatCursor,
      kind: RecipeKind.configBlock,
      snippet: binaryCurrent ? mcpServersBlock() : '',
      configPath: '$home/.cursor/mcp.json',
      presence: presence(inPath('cursor') || fileExists('$home/.cursor')),
    ),
  ];
}

bool _defaultOnPath(String binary) {
  final path = Platform.environment['PATH'];
  if (path == null || path.isEmpty) return false;
  for (final dir in path.split(':')) {
    if (dir.isEmpty) continue;
    final file = File('$dir/$binary');
    try {
      if (file.existsSync()) return true;
    } on FileSystemException {
      // Cartella illeggibile: non è una risposta, si continua.
    }
  }
  return false;
}
