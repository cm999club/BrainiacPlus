/// Il comando che registra il ponte del gateway in Claude Code. Dart puro:
/// lo usano la card «Client collegati» e la ricetta di Claude Code, e
/// devono dire la stessa cosa.
///
/// Nel comando non c'è mai un token: il ponte lo legge da [tokenFile]
/// (`0600`). Un token in argv sarebbe leggibile da ogni utente della
/// macchina via /proc e resterebbe nella cronologia della shell.
library;

/// [value] fra apici singoli, con un apice dentro scritto `'\''`.
String shellQuote(String value) => "'${value.replaceAll("'", "'\\''")}'";

/// `claude mcp add --scope user brainiacplus -- 'GATEWAY' bridge
/// --token-file 'FILE'`, più `--fallback 'BRAINIAC-MCP'` se [fallback] è dato
/// (chi chiama lo passa solo se quel binario esiste).
String gatewayBridgeCommand({
  required String gatewayBinary,
  required String tokenFile,
  String? fallback,
}) =>
    'claude mcp add --scope user brainiacplus -- ${shellQuote(gatewayBinary)} '
    'bridge --token-file ${shellQuote(tokenFile)}'
    '${fallback == null ? '' : ' --fallback ${shellQuote(fallback)}'}';

/// Sopra il comando: prima il pulsante (scrive il file del token che il ponte
/// legge: senza, il ponte non ha niente da mandare), poi la registrazione
/// vecchia da togliere.
const kBridgeBeforeCommand =
    'Prima premi «Aggiungi Claude Code» in Client collegati: scrive il file '
    'del token che il ponte legge. Poi togli la registrazione vecchia, se '
    'c\'è: `claude mcp remove brainiacplus`. Una registrazione `local` (quella '
    'senza --scope, anche la HTTP della versione precedente) sta nella '
    'cartella dove l\'avevi aggiunta: va tolta in ogni cartella dove l\'hai '
    'fatto, e `claude mcp list` lì la mostra. Se Claude Code chiede quale '
    'togliere, scegli `-s local`; `-s user` solo prima di rieseguire il '
    'comando qui sotto.';

/// Sotto il comando.
const kBridgeAfterCommand = 'Poi riavvia Claude Code.';
