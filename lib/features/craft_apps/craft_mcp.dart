/// I server MCP della suite «Crafting Apps»: un preset per app e la
/// funzione che li mette o toglie dalla lista dei server dell'utente.
///
/// Puro (niente Flutter, niente I/O): lo usano lo switch «Usa con
/// l'agente» delle card e la sincronizzazione delle root di progetto.
/// Design: `docs/superpowers/specs/2026-10-13-craft-suite-design.md`,
/// «C — MCP».
library;

import '../ai_assistant/mcp/mcp_server_config.dart';
import 'craft_suite.dart';

/// Assoluto: la cartella `exports/bin` di Flatpak non è nel PATH dell'app.
const String kFlatpakPath = '/usr/bin/flatpak';

/// Un comando di un'app creativa (un render, un export) può durare ben più
/// dei 30 s di default del client MCP.
const int _timeoutSeconds = 120;

/// Le [roots] che `--filesystem` concede davvero.
///
/// Flatpak legge quello che segue un `:` come suffisso (`:ro`, `:create`):
/// `--filesystem=/x/colon:dir` avvisa «Unexpected filesystem suffix dir,
/// ignoring» e concede `/x/colon`, un'altra cartella. Una radice con `:`
/// resta fuori dal sandbox (e dall'avviso, che nomina solo ciò che c'è).
List<String> _grantable(List<String> roots) => [
  for (final root in roots)
    if (!root.contains(':')) root,
];

/// Il promemoria aggiunto alla descrizione di ogni tool della suite: le
/// radici che il sandbox concede, esattamente quelle.
///
/// Il sandbox vede solo le root: un salvataggio altrove (`/tmp`, `$HOME`)
/// risponde «fatto» e il file non arriva mai sull'host (misurato con
/// gridcraft). Senza il promemoria il modello salva proprio lì. Senza
/// nessuna root concessa l'app tiene solo le sue cartelle XDG.
///
/// Quando la persona lascia entrare gli agenti nella finestra aperta, l'app
/// li tiene nelle cartelle che ha scelto lei, e solo `agent_folders` le dice.
String craftMcpHint(List<String> roots) {
  final granted = _grantable(roots);
  const window =
      ' Se agent_folders nomina altre cartelle, valgono solo quelle.';
  if (granted.isEmpty) {
    return 'File: solo le cartelle dell\'app; '
        'altrove il salvataggio si perde.$window';
  }
  return 'File: usa percorsi assoluti dentro ${granted.join(', ')}; '
      'altrove il salvataggio si perde.$window';
}

/// Il server MCP di [app], confinato alle [roots] di progetto.
///
/// `--die-with-parent`: senza, un SIGTERM a `flatpak run` lascia vivo il
/// server nel sandbox finché non gli si chiude lo stdin. Una
/// `--filesystem` per root è l'unico confine: i flag di root delle CLI
/// prendono una cartella sola (vedi [CraftMcpProfile.extraArgs]). Una root
/// con `:` non si può concedere e resta fuori (vedi [_grantable]).
/// Il nome è l'id, quindi lo slug resta l'id e `mcp__<id>__<tool>` sta nei
/// 64 caratteri. [trusted] di default è falso, come ogni server nuovo.
McpServerConfig craftMcpServer(
  CraftApp app,
  List<String> roots, {
  bool trusted = false,
}) {
  final profile = app.mcp;
  if (profile == null) {
    throw ArgumentError.value(app.id, 'app', 'has no MCP server');
  }
  return McpServerConfig(
    name: app.id,
    command: kFlatpakPath,
    args: [
      'run',
      '--die-with-parent',
      for (final root in _grantable(roots)) '--filesystem=$root',
      '--command=${app.cliName}',
      app.flatpakId,
      'mcp',
      ...profile.extraArgs,
    ],
    enabled: true,
    trusted: trusted,
    allowedTools: profile.allowedTools,
    timeoutSeconds: _timeoutSeconds,
    hint: craftMcpHint(roots),
  );
}

/// L'app della suite che [server] avvia, o null se il server è dell'utente.
CraftApp? _suiteAppOf(McpServerConfig server) {
  final app = craftAppById(server.name);
  if (app == null || app.kind != CraftAppKind.app || app.mcp == null) {
    return null;
  }
  return server.args.contains(app.flatpakId) ? app : null;
}

/// Se [server] è un preset della suite: nome di un'app (maiuscole
/// indifferenti) **e** il suo flatpakId negli argomenti. Un server
/// dell'utente che si chiama soltanto come un'app non lo è.
bool isCraftServer(McpServerConfig server) => _suiteAppOf(server) != null;

/// Le id delle app della suite il cui server è acceso: lo stato degli
/// switch «Usa con l'agente».
Set<String> enabledCraftIds(List<McpServerConfig> servers) => {
  for (final server in servers.where((s) => s.enabled))
    ?_suiteAppOf(server)?.id,
};

/// Se [server] occupa il nome di [id]: due server con lo stesso slug si
/// contenderebbero i nomi dei tool. Maiuscole indifferenti, come
/// [craftAppById].
bool _takesName(McpServerConfig server, String id) =>
    server.name.trim().toLowerCase() == id || server.slug.toLowerCase() == id;

/// La lista dei server con il server della suite di [app] acceso
/// ([enabled]) o tolto, e nessun altro toccato: è lo switch «Usa con
/// l'agente» della sua scheda.
///
/// - Accesa: la sua voce della suite, se c'è (anche spenta in
///   Impostazioni), torna dal preset con le [roots] di oggi, accesa, al suo
///   posto e con la fiducia scelta dall'utente; una seconda voce della
///   stessa app sparisce. Se non c'è entra in coda, non fidata; se un
///   server dell'utente ne occupa già il nome non entra, e `clash` è vero.
/// - Spenta: escono tutte le sue voci della suite, e la fiducia con loro.
/// - Ogni altro server, della suite o dell'utente, acceso o spento, fidato
///   o no, resta identico e al suo posto: lo switch di un'app non decide
///   delle altre (un server parcheggiato in Impostazioni resta parcheggiato).
///
/// Pura e idempotente. Lancia [ArgumentError] per un'app senza server MCP.
({List<McpServerConfig> servers, bool clash}) withCraftServer(
  List<McpServerConfig> current,
  CraftApp app,
  bool enabled,
  List<String> roots,
) {
  if (app.mcp == null) {
    throw ArgumentError.value(app.id, 'app', 'has no MCP server');
  }
  final servers = <McpServerConfig>[];
  var placed = false;
  for (final server in current) {
    if (_suiteAppOf(server)?.id != app.id) {
      servers.add(server);
      continue;
    }
    if (!enabled || placed) continue;
    placed = true;
    servers.add(craftMcpServer(app, roots, trusted: server.trusted));
  }
  if (!enabled || placed) return (servers: servers, clash: false);
  // Qui chi occupa il nome è dell'utente: una voce della suite sarebbe già
  // al suo posto.
  if (current.any((s) => _takesName(s, app.id))) {
    return (servers: servers, clash: true);
  }
  return (servers: [...servers, craftMcpServer(app, roots)], clash: false);
}

/// La lista dei server con accese esattamente le app in [enabledIds]:
/// [withCraftServer] per ogni app della suite, nell'ordine del catalogo.
///
/// - I server dell'utente restano identici e al loro posto.
/// - Un'app accesa che ha già un server della suite lo ritrova rifatto dal
///   preset con le [roots] di oggi, nella stessa posizione e con la fiducia
///   scelta dall'utente; una seconda voce della stessa app sparisce.
/// - Un'app accesa senza server entra in coda, nell'ordine del catalogo;
///   se un server dell'utente ne occupa già il nome, non entra e la sua id
///   finisce in `clashes`.
/// - I server della suite di app non in [enabledIds] escono, anche quelli
///   spenti in Impostazioni. Id sconosciute e il launcher sono ignorate.
///
/// Decide di tutta la suite: lo switch di una scheda usa [withCraftServer],
/// che lascia stare le altre app.
///
/// Pura e idempotente: riapplicarla al proprio risultato non cambia nulla.
({List<McpServerConfig> servers, List<String> clashes}) withCraftServers(
  List<McpServerConfig> current,
  Set<String> enabledIds,
  List<String> roots,
) {
  var servers = current;
  final clashes = <String>[];
  for (final app in craftSuite) {
    if (app.mcp == null) continue;
    final r = withCraftServer(servers, app, enabledIds.contains(app.id), roots);
    servers = r.servers;
    if (r.clash) clashes.add(app.id);
  }
  return (servers: servers, clashes: clashes);
}

/// Rifà dal preset OGNI server della suite per [roots], tenendo com'erano
/// solo «acceso» e «fidato»: le radici cambiano dove l'app può leggere, non
/// se l'utente la vuole o se ne fida. Il resto è del preset, non
/// dell'utente: argv e suggerimento seguono le radici, e allowlist, timeout
/// ed env tornano quelli del preset (nessuna schermata li modifica; un
/// ritocco a mano del file si perde). Gli altri server restano identici e
/// al loro posto.
List<McpServerConfig> rebuildCraftServers(
  List<McpServerConfig> current,
  List<String> roots,
) => [
  for (final s in current)
    if (isCraftServer(s))
      craftMcpServer(
        craftAppById(s.name)!,
        roots,
        trusted: s.trusted,
      ).copyWith(enabled: s.enabled)
    else
      s,
];
