/// Cosa sa l'agente delle app ArtCraft collegate al progetto (spec
/// 2026-11-05, D6): un blocco del contesto del progetto, dopo l'indice delle
/// skill. Dart puro: lo compone anche il server MCP.
library;

import '../settings/settings_paths.dart';
import 'craft_suite.dart';
import 'project_craft_link.dart';

/// Il tetto del blocco: dodici app collegate non mangiano il prompt. Le
/// istruzioni di un'app ([CraftMcpProfile.how]) vengono dopo, fuori dal
/// tetto: ci sono solo per le app con gli strumenti accesi.
const int kCraftContextMaxChars = 600;

const String _header = 'CRAFT APPS (linked to this project):';

/// Il progetto sta fuori dalle cartelle concesse alle app (`--filesystem`).
const String kCraftUnseenWarning =
    'Attenzione: le app non vedono questa cartella: un file salvato qui da '
    'un\'app va perso. Aggiungi la cartella in $kSettingsProjectFolders, '
    'poi lavoraci con le app.';
const String _omitted = '…[altre app omesse]';

/// Il blocco per [projectPath]; vuoto senza app collegate.
///
/// [installed] è cosa dice flatpak, [agentServers] gli id della suite con il
/// server MCP acceso, [roots] le cartelle che i server vedono
/// (`--filesystem`): vuote = non ancora note, e allora nessun avviso.
/// [known] falso = nessuna lettura della suite (il server MCP, fuori
/// dall'app): niente stato d'installazione né di strumenti, che sarebbe
/// inventato.
String craftContextBlock(
  String projectPath, {
  required ProjectCraftLink link,
  required Map<String, CraftInstall> installed,
  required Set<String> agentServers,
  required List<String> roots,
  bool known = true,
}) {
  final apps = link.craftApps;
  if (apps.isEmpty) return '';
  final lines = [
    for (final app in apps)
      known
          ? '- ${app.id} (${app.name}, ${app.labelIt}): '
                '${_installState(installed[app.id])}; '
                'strumenti: ${_toolsState(app, installed, agentServers)}'
          : '- ${app.id} (${app.name}, ${app.labelIt})',
  ];
  // Una cartella che le app non vedono: niente «salva qui», dove un
  // salvataggio andrebbe perso, ma cosa fare.
  final unseen = roots.isNotEmpty && !craftRootsSee(projectPath, roots);
  final tail = [
    if (unseen)
      kCraftUnseenWarning
    else
      'Files: save inside $projectPath/assets/ or exports/.',
  ];
  String compose(List<String> body, {bool cut = false}) =>
      [_header, ...body, if (cut) _omitted, ...tail].join('\n');

  var kept = lines;
  var text = compose(kept);
  while (text.length > kCraftContextMaxChars && kept.isNotEmpty) {
    kept = kept.sublist(0, kept.length - 1);
    text = compose(kept, cut: true);
  }
  if (!known || unseen) return text;
  return [
    text,
    for (final app in apps)
      if (app.mcp?.how case final how?
          when _toolsState(app, installed, agentServers) == 'attivi')
        how,
  ].join('\n');
}

String _installState(CraftInstall? install) =>
    install == null ? 'non installata' : 'installata ${install.version}';

/// «attivi» quando l'app c'è e il suo server è acceso: i suoi strumenti
/// partono con ogni run del progetto (D7). Altrimenti «spenti».
String _toolsState(
  CraftApp app,
  Map<String, CraftInstall> installed,
  Set<String> agentServers,
) => installed.containsKey(app.id) && agentServers.contains(app.id)
    ? 'attivi'
    : 'spenti';

/// Se una delle [roots] concesse alle app (`--filesystem`) contiene
/// [projectPath].
bool craftRootsSee(String projectPath, List<String> roots) {
  for (final root in roots) {
    // Come `--filesystem`: una radice con «:» non si concede.
    if (root.contains(':')) continue;
    final base = root.endsWith('/') ? root : '$root/';
    if (projectPath == root || projectPath.startsWith(base)) return true;
  }
  return false;
}

/// L'ultimo stato noto della suite, per chi compone il contesto senza
/// provider (il contesto del progetto è una funzione pura e sincrona). Lo
/// aggiorna [craftContextSnapshotSyncProvider]; vuoto finché non arriva la
/// prima lettura.
class CraftContextSnapshot {
  final Map<String, CraftInstall> installed;
  final Set<String> agentServers;
  final List<String> roots;

  /// Se flatpak è stato letto senza errori: prima, nessuno stato si dice.
  final bool known;

  const CraftContextSnapshot({
    required this.installed,
    required this.agentServers,
    required this.roots,
    this.known = true,
  });

  static const empty = CraftContextSnapshot(
    installed: {},
    agentServers: {},
    roots: [],
    known: false,
  );

  static CraftContextSnapshot current = empty;
}

/// Il blocco di [projectPath] dal suo `craft.json` e da
/// [CraftContextSnapshot.current].
String craftContextBlockFor(String projectPath) {
  final link = const ProjectCraftLinkStore().read(projectPath);
  if (link.isEmpty) return '';
  final snap = CraftContextSnapshot.current;
  return craftContextBlock(
    known: snap.known,
    projectPath,
    link: link,
    installed: snap.installed,
    agentServers: snap.agentServers,
    roots: snap.roots,
  );
}
