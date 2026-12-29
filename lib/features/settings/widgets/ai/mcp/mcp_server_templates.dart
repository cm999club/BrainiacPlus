import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/project_recipes/sculta3d_files.dart';

import 'mcp_server_brand.dart';

/// What a ready-made server is for: how the add form groups them.
enum McpTemplateGroup {
  web,
  code,
  computer,
  creative;

  String labelOf(AppLocalizations t) => switch (this) {
    web => t.mcpCatWeb,
    code => t.mcpCatCode,
    computer => t.mcpGroupComputer,
    creative => t.mcpCatCreative,
  };
}

/// A ready-made server the add form can fill in.
///
/// Versions are pinned: `npx` and `uvx` would otherwise fetch whatever was
/// published last, on every launch — code of a third party, run with the
/// user's permissions, changing under them. The pins were the latest on the
/// registries on 2026-12-03 (Playwright stays at the version DEV B+
/// checked, F1-FENCE-2). A new one is a deliberate edit here. A remote
/// template ([url]) runs no code on this machine, so it has nothing to pin.
///
/// Every template comes in **untrusted**, like any added server: each call
/// asks in chat until the user trusts it.
class McpServerTemplate {
  /// Stable id, for keys and tests.
  final String id;

  /// The name of the server it creates.
  final String name;
  final String command;
  final List<String> args;

  /// An argument the user must replace with a path of theirs (the folder a
  /// file server may touch): the form refuses to add while it is there.
  final String? placeholder;

  /// Whether its tools start on demand: a server with many tools would
  /// weigh on every step of the agent.
  final bool onDemand;

  /// The only tools the server starts with; null = all. The others are
  /// switched on one by one from the server's card.
  final List<String>? allowedTools;

  /// How long one request may take; null = the client's default.
  final int? timeoutSeconds;

  /// The line added to every tool description of the server (see
  /// [McpServerConfig.hint]).
  final String? hint;

  /// For a server that is a program installed apart (not fetched by `npx` or
  /// `uvx` at launch): the command that installs it, with the version pinned.
  /// Shown in the note; the pin is what the template guard checks.
  final String? install;

  /// The same, for a program the app installs itself: its id in
  /// `kInstallables`. The form offers it while it is missing.
  final String? installId;

  /// A remote server (Streamable HTTP) instead of a program: [command] and
  /// [args] stay empty.
  final String? url;

  /// The headers of a remote server. A value in `<…>` is one the user must
  /// replace (a token): the form refuses to add while it is there.
  final Map<String, String> headers;

  /// The environment of a program.
  final Map<String, String> env;

  const McpServerTemplate({
    required this.id,
    required this.name,
    this.command = '',
    this.args = const [],
    this.url,
    this.headers = const {},
    this.env = const {},
    this.placeholder,
    this.onDemand = false,
    this.allowedTools,
    this.timeoutSeconds,
    this.hint,
    this.install,
    this.installId,
  });

  /// Its icon: the same rule as a configured server's, so the chip and the
  /// card it becomes look alike.
  McpBrand get brand =>
      mcpBrandOf(name: name, command: command, args: args, url: url);

  bool get isRemote => url != null;

  /// The label on its chip.
  String labelOf(AppLocalizations t) => switch (id) {
    'playwright' => t.mcpPlaywrightLabel,
    'files' => t.mcpTplFilesLabel,
    'git' => t.mcpTplGitLabel,
    'fetch' => t.mcpTplFetchLabel,
    'memory' => t.mcpTplMemoryLabel,
    'time' => t.mcpTplTimeLabel,
    'blender' => t.mcpTplBlenderLabel,
    'sculta' => t.mcpTplScultaLabel,
    // Nomi propri: uguali in ogni lingua.
    'context7' => 'Context7',
    'chrome-devtools' => 'Chrome DevTools',
    'github' => 'GitHub',
    'supabase' => 'Supabase',
    'freefall' => 'Freefall',
    'obscura' => 'Obscura',
    _ => name,
  };

  McpTemplateGroup get group => switch (id) {
    'playwright' ||
    'chrome-devtools' ||
    'fetch' ||
    'obscura' => McpTemplateGroup.web,
    'context7' || 'github' || 'supabase' || 'git' => McpTemplateGroup.code,
    'blender' || 'sculta' => McpTemplateGroup.creative,
    _ => McpTemplateGroup.computer,
  };

  /// What it does in a few words, on its tile.
  String shortOf(AppLocalizations t) => switch (id) {
    'playwright' => t.mcpTplPlaywrightShort,
    'chrome-devtools' => t.mcpTplChromeDevtoolsShort,
    'fetch' => t.mcpTplFetchShort,
    'obscura' => t.mcpTplObscuraShort,
    'context7' => t.mcpTplContext7Short,
    'github' => t.mcpTplGithubShort,
    'supabase' => t.mcpTplSupabaseShort,
    'git' => t.mcpTplGitShort,
    'files' => t.mcpTplFilesShort,
    'memory' => t.mcpTplMemoryShort,
    'time' => t.mcpTplTimeShort,
    'freefall' => t.mcpTplFreefallShort,
    'blender' => t.mcpTplBlenderShort,
    'sculta' => t.mcpTplScultaShort,
    _ => '',
  };

  /// What it does and what it needs, in full once chosen.
  String noteOf(AppLocalizations t) => switch (id) {
    'playwright' => t.mcpPlaywrightNote,
    'files' => t.mcpTplFilesNote,
    'git' => t.mcpTplGitNote,
    'fetch' => t.mcpTplFetchNote,
    'memory' => t.mcpTplMemoryNote,
    'time' => t.mcpTplTimeNote,
    'blender' => t.mcpTplBlenderNote(install ?? ''),
    'sculta' => t.mcpTplScultaNote,
    'context7' => t.mcpTplContext7Note,
    'chrome-devtools' => t.mcpTplChromeDevtoolsNote,
    'github' => t.mcpTplGithubNote,
    'supabase' => t.mcpTplSupabaseNote,
    'freefall' => t.mcpTplFreefallNote,
    'obscura' => t.mcpTplObscuraNote,
    _ => '',
  };

  /// Browser automation (Microsoft, Apache-2.0). Headless and isolated: no
  /// window popping up, no profile (cookies, logins) written to disk.
  static const playwright = McpServerTemplate(
    id: 'playwright',
    name: 'browser',
    command: 'npx',
    // Senza gli strumenti WebMCP delle pagine: finivano nella lettura
    // (verifica di DEV B+, F1-FENCE-2).
    args: [
      '-y',
      '@playwright/mcp@0.0.88',
      '--headless',
      '--isolated',
      '--no-webmcp',
    ],
  );

  /// Files of one folder (reference server, MIT): reads, writes, moves.
  static const files = McpServerTemplate(
    id: 'files',
    name: 'files',
    command: 'npx',
    args: [
      '-y',
      '@modelcontextprotocol/server-filesystem@2.6.0',
      filesPlaceholder,
    ],
    placeholder: filesPlaceholder,
  );

  static const filesPlaceholder = '/percorso/della/cartella';

  /// One git repository (reference server, MIT), via `uvx`.
  static const git = McpServerTemplate(
    id: 'git',
    name: 'git',
    command: 'uvx',
    args: ['mcp-server-git==2026.12.25', '--repository', gitPlaceholder],
    placeholder: gitPlaceholder,
  );

  static const gitPlaceholder = '/percorso/del/repository';

  /// Web pages as text (reference server, MIT), via `uvx`. It goes out on
  /// the internet: the reason it is untrusted like the rest.
  static const fetch = McpServerTemplate(
    id: 'fetch',
    name: 'fetch',
    command: 'uvx',
    args: ['mcp-server-fetch==2026.12.25'],
  );

  /// A knowledge graph kept between chats (reference server, MIT).
  static const memory = McpServerTemplate(
    id: 'memory',
    name: 'memory',
    command: 'npx',
    args: ['-y', '@modelcontextprotocol/server-memory@2.2.4'],
    onDemand: true,
  );

  /// Current time and time zones (reference server, MIT), via `uvx`.
  static const time = McpServerTemplate(
    id: 'time',
    name: 'time',
    command: 'uvx',
    args: ['mcp-server-time==2026.12.25'],
  );

  /// A real Blender driven from outside: the Rust port of BlenderMCP
  /// (`blender-mcp-rs`, MIT, spec 2026-12-07). It talks to the BlenderMCP
  /// addon on `127.0.0.1:9876`, which the person installs in Blender and
  /// starts with «Connect». Of its 23 tools it starts with the four that stay
  /// on this machine: the asset ones go out to PolyHaven, Sketchfab, Hyper3D
  /// and Hunyuan3D (whose local mode calls `localhost:8081`, llamacpp's port),
  /// and are switched on from the card only if the person wants them.
  static const blender = McpServerTemplate(
    id: 'blender',
    name: 'blender',
    command: 'blender-mcp-rs',
    args: [],
    install: 'cargo install blender-mcp-rs --version 1.9.0 --locked',
    allowedTools: [
      'get_scene_info',
      'get_object_info',
      'get_viewport_screenshot',
      'execute_blender_code',
    ],
    // Un render o un import in Blender passa i 30 s di default.
    timeoutSeconds: 120,
    hint:
        'Blender deve essere aperto con l\'addon BlenderMCP collegato '
        '(«Connect» nella barra laterale).',
  );

  /// Light 3D modelling without Blender (Sculta, formerly Forma; spec
  /// 2026-12-07). GPL-3.0-or-later: only ever run as a separate program via
  /// `npx`, never part of the app. Its `export` writes wherever it is told,
  /// hence the hint.
  static const sculta = McpServerTemplate(
    id: 'sculta',
    name: 'sculta',
    command: 'npx',
    args: ['-y', scultaPackage, 'mcp'],
    hint:
        'Esporta con percorsi assoluti dentro la cartella del progetto '
        '(per esempio <progetto>/exports/).',
  );

  /// Fresh library docs (Upstash, MIT), from its remote server as its
  /// README says (checked 2026-12-14): `https://mcp.context7.com/mcp`, a key
  /// optional in `Authorization: Bearer`.
  static const context7 = McpServerTemplate(
    id: 'context7',
    name: 'context7',
    url: 'https://mcp.context7.com/mcp',
    onDemand: true,
  );

  /// Chrome DevTools (Google, Apache-2.0): `npx chrome-devtools-mcp`, pinned
  /// to the latest on npm on 2026-12-14. A throwaway profile, and no usage
  /// statistics or update checks (both on by default, per its README).
  static const chromeDevtools = McpServerTemplate(
    id: 'chrome-devtools',
    name: 'chrome-devtools',
    command: 'npx',
    args: [
      '-y',
      'chrome-devtools-mcp@1.17.0',
      '--isolated',
      '--no-usage-statistics',
    ],
    env: {'CHROME_DEVTOOLS_MCP_NO_UPDATE_CHECKS': '1'},
    onDemand: true,
    timeoutSeconds: 60,
  );

  /// GitHub's official remote server, with a personal access token (its
  /// README: any host that speaks remote MCP works with a PAT; its OAuth
  /// needs an app registered for the host).
  static const github = McpServerTemplate(
    id: 'github',
    name: 'github',
    url: 'https://api.githubcopilot.com/mcp/',
    headers: {'Authorization': 'Bearer <GITHUB_PAT>'},
    onDemand: true,
  );

  /// Supabase's official remote server (OAuth 2.1, signed in from the card),
  /// read-only to start: `read_only=true` is in the address.
  static const supabase = McpServerTemplate(
    id: 'supabase',
    name: 'supabase',
    url: 'https://mcp.supabase.com/mcp?read_only=true',
    onDemand: true,
  );

  /// Freefall (MIT, github.com/walidboulanouar/freefall, read on
  /// 2026-12-19): a voice and screen agent that sees the screen and acts
  /// through its own safety gate. Its `freefall mcp` talks to a Freefall
  /// brain already running (the Linux AppImage); without one it captures
  /// by itself and only dry-runs. Not on PyPI: the `freefall` there is
  /// another project, so `uvx` takes the source at the v0.3.0 commit, a
  /// pin that cannot move. The planner is a local vision model on Ollama
  /// and the decisions stay offline (`local`): nothing leaves the PC
  /// unless the person changes the two variables on the card.
  static const freefall = McpServerTemplate(
    id: 'freefall',
    name: 'freefall',
    command: 'uvx',
    args: [
      '--from',
      'git+https://github.com/walidboulanouar/freefall'
          '@8fc22dd0255aebf05d1aa777dd2920ebdcdd472a',
      'freefall',
      'mcp',
    ],
    env: {
      'FREEFALL_PROVIDER': 'ollama:qwen2.5vl:7b',
      'FREEFALL_DECIDER': 'local',
    },
    onDemand: true,
    // Un modello vision locale legge uno screenshot in decine di secondi.
    timeoutSeconds: 300,
    hint:
        'Freefall parte in prova a secco: cambia modalità con '
        'freefall_set_mode solo se la persona lo chiede.',
  );

  /// A headless browser of its own, without Chrome (Obscura, Apache-2.0,
  /// github.com/h4ckf0r0day/obscura, 0.3.0 tried on 2026-12-29; spec
  /// 2026-12-29-obscura-mcp-design). For reading public pages: the `browser`
  /// tool stays the way to sites with a login, with its confirmations.
  ///
  /// Its stealth mode is never asked for. Left alone it still calls itself
  /// Chrome on Windows, so it is given a name of its own. Local addresses
  /// and `file://` are refused by the server itself. It starts with the
  /// tools that read; clicks, forms, scripts and cookies are switched on
  /// from the card.
  static const obscura = McpServerTemplate(
    id: 'obscura',
    name: 'obscura',
    command: 'obscura',
    args: [
      'mcp',
      '--user-agent',
      'Mozilla/5.0 (compatible; Obscura; +https://obscura.sh)',
    ],
    installId: 'obscura',
    allowedTools: [
      'browser_navigate',
      'browser_back',
      'browser_snapshot',
      'browser_markdown',
      'browser_links',
      'browser_search',
      'browser_wait_for_text',
      'browser_screenshot',
      'browser_close',
    ],
    onDemand: true,
    timeoutSeconds: 60,
    hint:
        'Obscura legge pagine pubbliche senza finestra. Per un sito con '
        'accesso, o una pagina che non si apre, usa lo strumento browser.',
  );

  static const all = [
    context7,
    chromeDevtools,
    playwright,
    github,
    supabase,
    files,
    git,
    fetch,
    memory,
    time,
    blender,
    sculta,
    freefall,
    obscura,
  ];
}
