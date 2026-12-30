/// La suite «Crafting Apps» di ArtCraft: 12 app native installate come
/// Flatpak utente, più il launcher che le installa e aggiorna.
///
/// Catalogo puro (niente Flutter, niente I/O): lo leggono la pagina delle
/// app creative, il tool `apps` dell'agente e i preset MCP, così l'elenco
/// vive in un posto solo. Design:
/// `docs/superpowers/specs/2026-10-13-craft-suite-design.md`.
library;

import 'dart:convert';

import 'package:path/path.dart' as p;

enum CraftAppKind { app, launcher }

/// Tried on DesignCraft 0.23.0 without a window, 2026-12-29: an A4 page with a
/// background, a picture and a title, saved and exported to PDF and PNG.
const _designcraftHow =
    'designcraft, from an empty page to the finished files (all of it fits in '
    'one mcp_script; each step is execute {command, params}):\n'
    '1. file.new {preset:"A4", facingPages:false, bleed:8.5}. Lengths are '
    'points: A4 is 595x842.\n'
    '2. frame.create {rect:[x0,y0,x1,y1], content:"unassigned"|"graphic"|'
    '"text", text} gives {id}. Background first: later frames go on top.\n'
    '3. object.color {color:"#rrggbb", ids:[id]} fills a frame.\n'
    '4. Picture: file.place {path, frame:id}, then object.fit '
    '{mode:"fillProportionally", ids:[id]}.\n'
    '5. Type: selection.set {ids:[id]}, then type.char {attrs:{size:56}}, '
    'type.align {align:"center"} and, for the colour of the letters, '
    'object.color {color, text:true} without ids. In inspect_document a story '
    'with overset:true does not fit its frame.\n'
    '6. save_document {path} in assets/designcraft/, file.exportPdf {path, '
    'bleed:true, marks:true} and file.exportPng {path, ppi:150} in exports/. '
    'Absolute paths.\n'
    'Other commands: list_commands {filter:"word"}, never without a filter. '
    'If a date, a place or a contact is needed and nobody gave it, ask first: '
    'never invent it.';

/// I fatti MCP di un'app: cosa il modello può chiamare e come si avvia.
class CraftMcpProfile {
  const CraftMcpProfile({
    required this.allowedTools,
    this.rootsSince,
    this.how,
    this.settingsDir,
    this.cliNeedsApp = false,
  });

  /// Whether its command line is only a door to the app's own program, and
  /// does not start without it beside.
  final bool cliNeedsApp;

  /// The folder of the app's settings when it is not named after its id.
  final String? settingsDir;

  /// Lista + esegui + ispeziona + apri + salva: pochi KB invece delle
  /// centinaia di schemi che ogni server espone (lightcraft da solo 168 KB).
  final List<String> allowedTools;

  /// Da quale versione la CLI non lavora sui file (o non parte) senza
  /// `--automation-read-root` e `--automation-write-root`; null se ne fa a
  /// meno. Si passa `/`, cioè tutto ciò che il sandbox lascia vedere: le
  /// root dei progetti sono più d'una e wordcraft rifiuta il flag ripetuto.
  /// Il confine resta il sandbox (`--filesystem` per root, o bubblewrap).
  final String? rootsSince;

  /// The road from an empty document to a finished file, with commands tried
  /// on the real app: without it a local model spends its whole run looking
  /// for them. In the project's context while the app's tools are on.
  final String? how;
}

class CraftApp {
  const CraftApp({
    required this.id,
    required this.name,
    required this.labelIt,
    required this.repo,
    this.extensions = const {},
    this.kind = CraftAppKind.app,
    this.mcp,
    this.tagline,
    this.publisher,
    this.community = false,
    this.color,
    this.curated = true,
    String? flatpakId,
  }) : _flatpakId = flatpakId;

  /// 'photocraft': anche nome del server MCP, quindi corto (≤ 11 caratteri
  /// tengono `mcp__<id>__<tool>` entro i 64 dei nomi tool).
  final String id;

  /// 'PhotoCraft'
  final String name;

  /// 'Fotoritocco': lo scopo in una riga, in italiano.
  final String labelIt;

  /// 'storytold/photocraft' su GitHub, da dove arrivano i bundle.
  final String repo;

  /// Minuscole, senza punto.
  final Set<String> extensions;

  final CraftAppKind kind;

  /// Null per il launcher: non ha un server MCP. Null anche per le app
  /// scoperte dal catalogo del Launcher, finché nessuno scrive il loro
  /// profilo.
  final CraftMcpProfile? mcp;

  /// 'Image editing': la riga del catalogo del Launcher, in inglese.
  final String? tagline;

  /// 'ArtCraft', o chi pubblica un'app della comunità.
  final String? publisher;

  /// Un'app della comunità nel catalogo del Launcher (`kind = "community"`),
  /// non di ArtCraft.
  final bool community;

  /// Il colore dell'app nel catalogo del Launcher, ARGB opaco.
  final int? color;

  /// In [craftSuite]: profilo MCP ed estensioni scritti e provati qui. False
  /// per le app che arrivano solo dal catalogo del Launcher.
  final bool curated;

  final String? _flatpakId;

  /// L'id Flatpak: quello del catalogo del Launcher quando lo dice (le app
  /// della comunità hanno il loro, `io.tangencylabs.solidcraft`).
  String get flatpakId => _flatpakId ?? 'ai.storyteller.$id';

  /// Lo stesso [CraftApp] con quello che il catalogo del Launcher sa in più:
  /// colore, riga, editore. Il resto, scritto qui, resta.
  CraftApp withLauncherInfo(CraftApp from) => CraftApp(
    id: id,
    name: name,
    labelIt: labelIt,
    repo: repo,
    extensions: extensions,
    kind: kind,
    mcp: mcp,
    tagline: from.tagline ?? tagline,
    publisher: from.publisher ?? publisher,
    community: from.community,
    color: from.color ?? color,
    curated: curated,
    // Never from the Launcher's cache: it is not verified here, and for an
    // app written here it would change what `flatpak run` starts (and what
    // a file the agent hands over goes to).
    flatpakId: curated || mcp != null
        ? _flatpakId
        : (_flatpakId ?? from._flatpakId),
  );

  String get cliName => '$id-cli';

  /// Da dove si prende quando manca: lo scrive la scheda sotto «Apri»
  /// spento, e lo aggiunge il rifiuto che legge l'agente.
  String get installHint => kind == CraftAppKind.launcher
      ? 'Si installa da qui, con «Installa il Launcher».'
      : 'Si installa dall\'ArtCraft Launcher.';
}

/// Le 12 app, nell'ordine delle card. Nessuna estensione è di due app (un
/// test lo verifica): un file porta a una sola.
const List<CraftApp> craftSuite = [
  CraftApp(
    id: 'photocraft',
    name: 'PhotoCraft',
    labelIt: 'Fotoritocco',
    repo: 'storytold/photocraft',
    extensions: {
      'psd',
      'psb',
      'png',
      'jpg',
      'jpeg',
      'tif',
      'tiff',
      'webp',
      'gif',
      'bmp',
      'tga',
      'ico',
      'pnm',
      'pbm',
      'pgm',
      'ppm',
      'exr',
      'hdr',
      'avif',
      'qoi',
      'ora',
      'pdn',
      'pcraft',
    },
    mcp: CraftMcpProfile(
      rootsSince: '0.8.0',
      allowedTools: [
        'agent_folders',
        'command_list',
        'command_run',
        'doc_inspect',
        'doc_open',
        'doc_save',
      ],
    ),
  ),
  CraftApp(
    id: 'vectorcraft',
    name: 'VectorCraft',
    labelIt: 'Grafica vettoriale',
    repo: 'storytold/vectorcraft',
    extensions: {'svg', 'vectorcraft'},
    mcp: CraftMcpProfile(
      allowedTools: [
        'agent_folders',
        'command_list',
        'command_run',
        'doc_inspect',
        'open_file',
        'save_file',
      ],
    ),
  ),
  CraftApp(
    id: 'filmcraft',
    name: 'FilmCraft',
    labelIt: 'Montaggio video',
    repo: 'storytold/filmcraft',
    extensions: {'fcproj', 'mp4', 'mov', 'mkv', 'webm'},
    mcp: CraftMcpProfile(
      allowedTools: [
        'agent_folders',
        'command_list',
        'command_run',
        'doc_inspect',
        'project_inspect',
      ],
    ),
  ),
  CraftApp(
    id: 'lightcraft',
    name: 'LightCraft',
    labelIt: 'Sviluppo foto RAW',
    repo: 'storytold/lightcraft',
    extensions: {'dng', 'arw', 'cr2', 'cr3', 'nef', 'raf', 'orf', 'rw2', 'pef'},
    mcp: CraftMcpProfile(
      allowedTools: [
        'agent_folders',
        'command_list',
        'command_run',
        'doc_inspect',
        'query_photos',
      ],
    ),
  ),
  CraftApp(
    id: 'pdfcraft',
    name: 'PdfCraft',
    labelIt: 'Documenti PDF',
    repo: 'storytold/pdfcraft',
    extensions: {'pdf'},
    mcp: CraftMcpProfile(
      allowedTools: [
        'agent_folders',
        'doc_open',
        'doc_info',
        'text_extract',
        'doc_save',
        'command_list',
        'command_run',
      ],
    ),
  ),
  CraftApp(
    id: 'effectcraft',
    name: 'EffectCraft',
    labelIt: 'Motion graphics e compositing',
    repo: 'storytold/effectcraft',
    extensions: {'ecproj'},
    mcp: CraftMcpProfile(
      rootsSince: '0.10.0',
      allowedTools: [
        'agent_folders',
        'command_list',
        'command_run',
        'doc_inspect',
        'open_project',
        'save_project',
      ],
    ),
  ),
  CraftApp(
    id: 'designcraft',
    name: 'DesignCraft',
    labelIt: 'Impaginazione',
    repo: 'storytold/designcraft',
    mcp: CraftMcpProfile(
      rootsSince: '0.10.0',
      how: _designcraftHow,
      allowedTools: [
        'agent_folders',
        'list_commands',
        'execute',
        'inspect_document',
        'open_document',
        'save_document',
      ],
    ),
  ),
  CraftApp(
    id: 'wordcraft',
    name: 'WordCraft',
    labelIt: 'Videoscrittura',
    repo: 'storytold/wordcraft',
    extensions: {
      'docx',
      'docm',
      'dotx',
      'dotm',
      'doc',
      'dot',
      'odt',
      'rtf',
      'md',
      'tex',
    },
    mcp: CraftMcpProfile(
      rootsSince: '0.7.0',
      allowedTools: [
        'agent_folders',
        'list_commands',
        'execute',
        'inspect_document',
        'open_document',
        'save_document',
      ],
    ),
  ),
  CraftApp(
    id: 'soundcraft',
    name: 'SoundCraft',
    labelIt: 'Audio e mixaggio',
    repo: 'storytold/soundcraft',
    extensions: {'wav', 'aif', 'aiff', 'flac', 'mp3', 'mid', 'midi', 'scraft'},
    mcp: CraftMcpProfile(
      allowedTools: [
        'agent_folders',
        'list_commands',
        'execute',
        'inspect_session',
        'open_session',
        'save_session',
      ],
    ),
  ),
  CraftApp(
    id: 'deckcraft',
    name: 'DeckCraft',
    labelIt: 'Presentazioni',
    repo: 'storytold/deckcraft',
    extensions: {'pptx', 'potx', 'ppsx', 'deckcraft'},
    mcp: CraftMcpProfile(
      allowedTools: [
        'agent_folders',
        'list_commands',
        'run_command',
        'inspect_document',
        'open_presentation',
        'save_presentation',
      ],
    ),
  ),
  CraftApp(
    id: 'cadcraft',
    name: 'CADCraft',
    labelIt: 'Disegno CAD',
    repo: 'storytold/cadcraft',
    extensions: {'dxf', 'dwg'},
    mcp: CraftMcpProfile(
      allowedTools: [
        'agent_folders',
        'list_commands',
        'execute',
        'inspect_drawing',
        'open',
        'save',
      ],
    ),
  ),
  CraftApp(
    id: 'gridcraft',
    name: 'GridCraft',
    labelIt: 'Fogli di calcolo',
    repo: 'storytold/gridcraft',
    extensions: {'xlsx', 'xlsm', 'xlsb', 'ods', 'csv', 'tsv'},
    mcp: CraftMcpProfile(
      allowedTools: [
        'agent_folders',
        'list_commands',
        'execute_command',
        'inspect_workbook',
        'open_workbook',
        'save_workbook',
      ],
    ),
  ),
];

/// Il launcher installa e aggiorna le altre: si apre, ma non apre file e
/// non ha un server MCP.
const CraftApp craftLauncher = CraftApp(
  id: 'artcraft-launcher',
  name: 'ArtCraft Launcher',
  labelIt: 'Installa e aggiorna la suite',
  repo: 'storytold/craft-launcher',
  kind: CraftAppKind.launcher,
);

/// The apps that only the Launcher's catalogue shows, and that an agent can
/// use too: their MCP profile, tried on their AppImages on 2026-12-30.
const List<CraftApp> craftLauncherApps = [
  CraftApp(
    id: 'figcraft',
    name: 'FigCraft',
    labelIt: 'Design di interfacce e prototipi',
    repo: 'storytold/figcraft',
    curated: false,
    mcp: CraftMcpProfile(
      rootsSince: '0',
      settingsDir: 'FigCraft',
      allowedTools: [
        'agent_folders',
        'list_commands',
        'run_command',
        'inspect_document',
        'open_file',
        'save_file',
        'export',
      ],
    ),
  ),
  CraftApp(
    id: 'texturecraft',
    name: 'TextureCraft',
    labelIt: 'Texture painting 3D',
    repo: 'storytold/texturecraft',
    curated: false,
    mcp: CraftMcpProfile(
      rootsSince: '0',
      allowedTools: [
        'agent_folders',
        'command_list',
        'command_run',
        'session_inspect',
        'project_new',
        'project_open',
        'project_save',
        'textures_export',
      ],
    ),
  ),
  CraftApp(
    id: 'materialcraft',
    name: 'MaterialCraft',
    labelIt: 'Materiali procedurali',
    repo: 'storytold/materialcraft',
    curated: false,
    mcp: CraftMcpProfile(
      rootsSince: '0',
      allowedTools: [
        'agent_folders',
        'command_list',
        'command_run',
        'session_inspect',
        'graph_new',
        'package_open',
        'package_save',
        'outputs_export',
      ],
    ),
  ),
  CraftApp(
    id: 'anicraft',
    name: 'AniCraft',
    labelIt: 'Animazione vettoriale 2D',
    repo: 'storytold/anicraft',
    curated: false,
    mcp: CraftMcpProfile(
      rootsSince: '0',
      allowedTools: [
        'anicraft_commands',
        'anicraft_run',
        'anicraft_run_script',
        'anicraft_document',
        'anicraft_render',
      ],
    ),
  ),
  CraftApp(
    id: 'solidcraft',
    name: 'SolidCraft',
    labelIt: 'CAD 3D parametrico',
    repo: 'tangency-labs/solidcraft',
    curated: false,
    community: true,
    flatpakId: 'io.tangencylabs.solidcraft',
    mcp: CraftMcpProfile(
      cliNeedsApp: true,
      allowedTools: [
        'find_commands',
        'call_command',
        'batch',
        'inspect_design',
        'measure',
        'screenshot',
      ],
    ),
  ),
];

/// Tutto ciò che può risultare installato: la suite e, in coda, il launcher.
const List<CraftApp> craftCatalogue = [...craftSuite, craftLauncher];

/// L'app con [id] (maiuscole indifferenti), launcher compreso. [among] è il
/// catalogo da guardare: quello unito al Launcher, quando c'è; senza, le
/// app scritte qui.
CraftApp? craftAppById(String id, {List<CraftApp>? among}) {
  final q = id.trim().toLowerCase();
  for (final app in among ?? craftCatalogue) {
    if (app.id == q) return app;
  }
  if (among != null) return null;
  for (final app in craftLauncherApps) {
    if (app.id == q) return app;
  }
  return null;
}

/// L'app che apre [path], dall'estensione del nome del file. Null senza
/// estensione o se nessuna la dichiara.
CraftApp? craftAppForFile(String path) {
  // p.extension guarda solo il nome del file («foto.vacanze/LEGGIMI» non ha
  // estensione) e non conta il punto iniziale dei file nascosti.
  final ext = p.extension(path).toLowerCase();
  if (ext.length < 2) return null;
  final bare = ext.substring(1);
  for (final app in craftSuite) {
    if (app.extensions.contains(bare)) return app;
  }
  return null;
}

/// L'esito della risoluzione di un nome di app.
///
/// L'ambiguità è un errore, non una scelta: come per i progetti
/// (`resolveProject`), un agente che indovina quale aprire sbaglia finestra.
sealed class CraftAppMatch {
  const CraftAppMatch();
}

class CraftAppFound extends CraftAppMatch {
  const CraftAppFound(this.app);
  final CraftApp app;
}

class CraftAppAmbiguous extends CraftAppMatch {
  const CraftAppAmbiguous(this.candidates);
  final List<CraftApp> candidates;
}

class CraftAppNotFound extends CraftAppMatch {
  const CraftAppNotFound();
}

/// Over the apps of [among] (default craftSuite), never the launcher (it is
/// not an "app to open with a file"). Matches id or name: exact, then
/// case-insensitive, then prefix; two at one level = ambiguous.
CraftAppMatch resolveCraftApp(String query, {List<CraftApp>? among}) {
  final q = query.trim();
  if (q.isEmpty) return const CraftAppNotFound();
  final lower = q.toLowerCase();
  final apps = [
    for (final a in among ?? craftSuite)
      if (a.kind == CraftAppKind.app) a,
  ];

  CraftAppMatch? level(bool Function(CraftApp app) hit) {
    final found = apps.where(hit).toList();
    if (found.length == 1) return CraftAppFound(found.single);
    if (found.length > 1) return CraftAppAmbiguous(found);
    return null;
  }

  return level((a) => a.id == q || a.name == q) ??
      level((a) => a.id == lower || a.name.toLowerCase() == lower) ??
      level(
        (a) => a.id.startsWith(lower) || a.name.toLowerCase().startsWith(lower),
      ) ??
      const CraftAppNotFound();
}

/// Come è installata un'app: Flatpak (`flatpak list`) o AppImage (il
/// Launcher nuovo, `~/.local/share/artcraft-launcher/installed.json`).
enum CraftInstallKind { flatpak, appImage }

/// Un'app installata: quale versione e dove.
class CraftInstall {
  const CraftInstall({
    required this.version,
    required this.installation,
    this.kind = CraftInstallKind.flatpak,
    this.path,
  });

  /// '0.8.2'
  final String version;

  /// 'user' | 'system' (whatever flatpak prints); 'user' for an AppImage.
  final String installation;

  final CraftInstallKind kind;

  /// The AppImage file; null for a Flatpak.
  final String? path;
}

/// Parses `flatpak list --app --columns=application,version,installation`
/// (tab-separated, one app per line). Keeps only the Flatpak ids of
/// [catalogue] (default: the apps written here); key = CraftApp.id. If an
/// app is in both user and system, `user` wins.
Map<String, CraftInstall> parseFlatpakList(
  String stdout, {
  List<CraftApp>? catalogue,
}) {
  // L'id Flatpak è case-sensitive: confronto esatto.
  final byFlatpak = {
    for (final a in catalogue ?? craftCatalogue) a.flatpakId: a,
  };
  final out = <String, CraftInstall>{};
  for (final line in const LineSplitter().convert(stdout)) {
    final cols = line.trim().split('\t');
    final appId = cols.first.trim();
    final app = byFlatpak[appId];
    if (app == null) continue;
    // Le app della suite si installano con --user: una copia di sistema
    // più vecchia non deve nascondere quella che il launcher aggiorna.
    if (out[app.id]?.installation == 'user') continue;
    out[app.id] = CraftInstall(
      version: cols.length > 1 ? cols[1].trim() : '',
      installation: cols.length > 2 ? cols[2].trim() : '',
    );
  }
  return out;
}
