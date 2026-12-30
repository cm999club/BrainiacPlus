import 'mcp_library.dart';

/// One job an MCP server does, and the one server the library recommends
/// for it (user's ask of 2026-12-16: «non ha senso che ci siano 10 MCP per
/// la stessa cosa, deve esserci uno, il migliore»).
///
/// The library shows one card per job: the [pick], why it was picked, and
/// on request up to three [alternatives] with their numbers (stars, Glama
/// grade, licence) to compare. Every other server of the job stays in
/// [others]: it is found by the search, never shown twice.
///
/// How a pick was chosen, in this order: it fits this PC (local, loopback,
/// no key where a local choice exists, Linux); it is official or the
/// reference; Glama's grade; GitHub stars. The reason is in [whyIt].
class McpJob {
  /// Stable id, for keys and tests.
  final String id;

  /// The job, in Italian and in English (the other languages show the
  /// English one).
  final String it;
  final String en;

  /// The recommended server's [McpLibraryEntry.id].
  final String pick;

  /// Why [pick], in a line.
  final String whyIt;
  final String whyEn;

  /// Up to three alternatives, best first.
  final List<String> alternatives;

  /// The rest of the job: found by the search only.
  final List<String> others;

  const McpJob({
    required this.id,
    required this.it,
    required this.en,
    required this.pick,
    required this.whyIt,
    required this.whyEn,
    this.alternatives = const [],
    this.others = const [],
  });

  String labelFor(String languageCode) => languageCode == 'it' ? it : en;
  String whyFor(String languageCode) => languageCode == 'it' ? whyIt : whyEn;

  McpLibraryEntry get pickEntry => mcpLibraryEntry(pick)!;

  List<McpLibraryEntry> get alternativeEntries => [
    for (final id in alternatives) mcpLibraryEntry(id)!,
  ];

  /// Every server of the job.
  Iterable<String> get members => [pick, ...alternatives, ...others];

  /// The category of its pick, for the chips.
  McpLibraryCategory get category => pickEntry.category;

  /// Whether [query] (lower case) matches the job or one of its servers.
  bool matches(String query) {
    if (query.isEmpty) return true;
    return it.toLowerCase().contains(query) ||
        en.toLowerCase().contains(query) ||
        members.any((id) => mcpLibraryEntry(id)!.matches(query));
  }
}

/// The entry with [id], or null.
McpLibraryEntry? mcpLibraryEntry(String id) =>
    kMcpLibrary.where((e) => e.id == id).firstOrNull;

/// The job [entry] belongs to.
McpJob mcpJobOf(McpLibraryEntry entry) =>
    kMcpJobs.firstWhere((j) => j.members.contains(entry.id));

/// A job with one server only has nothing to compare: its card shows no
/// alternatives button.
const kMcpJobs = <McpJob>[
  // ── Web ─────────────────────────────────────────────────────────────
  McpJob(
    id: 'browser',
    it: 'Guidare un browser',
    en: 'Drive a browser',
    pick: 'playwright',
    whyIt:
        'Di Microsoft, il più usato: senza finestra e senza profilo salvato, '
        'ed è già uno dei motori del browser dell\'agente.',
    whyEn:
        'By Microsoft, the most used: headless, no profile saved, and '
        'already one of the agent browser\'s engines.',
    alternatives: ['mcp-chrome', 'browsermcp'],
  ),
  McpJob(
    id: 'browser-debug',
    it: 'Analizzare una pagina web',
    en: 'Inspect a web page',
    pick: 'chrome-devtools',
    whyIt:
        'Di Google: rete, console e tracce di prestazioni dagli strumenti '
        'veri di Chrome.',
    whyEn:
        'By Google: network, console and performance traces from Chrome\'s '
        'own DevTools.',
    alternatives: ['browser-tools'],
  ),
  McpJob(
    id: 'web-search',
    it: 'Cercare sul web',
    en: 'Search the web',
    pick: 'searxng',
    whyIt:
        'Usa il SearXNG di questo PC (127.0.0.1:8888): niente chiavi, '
        'niente account, le ricerche non escono a nome tuo.',
    whyEn:
        'Uses this PC\'s SearXNG (127.0.0.1:8888): no keys, no account, the '
        'searches do not leave in your name.',
    alternatives: ['brave-search', 'tavily', 'exa'],
    others: ['perplexity', 'open-websearch', 'duckduckgo', 'wigolo'],
  ),
  McpJob(
    id: 'web-extract',
    it: 'Estrarre dati dai siti',
    en: 'Extract data from sites',
    pick: 'firecrawl',
    whyIt:
        'Ufficiale: cerca, legge e attraversa siti interi in testo pulito, '
        'con un piano gratuito.',
    whyEn:
        'Official: searches, scrapes and crawls whole sites into clean text, '
        'with a free plan.',
    alternatives: ['apify', 'brightdata'],
  ),
  // ── Codice e documentazione ─────────────────────────────────────────
  McpJob(
    id: 'library-docs',
    it: 'Documentazione delle librerie',
    en: 'Library documentation',
    pick: 'context7',
    whyIt:
        'Il più usato in assoluto: documentazione aggiornata, versione per '
        'versione.',
    whyEn: 'The most used of all: up-to-date docs, version by version.',
    alternatives: ['ref-tools', 'docs-mcp'],
  ),
  McpJob(
    id: 'repo-docs',
    it: 'Capire un repository GitHub',
    en: 'Understand a GitHub repository',
    pick: 'gitmcp',
    whyIt: 'Remoto e senza installare niente: la documentazione di ogni repo.',
    whyEn: 'Remote, nothing to install: the docs of any repository.',
    alternatives: ['deepwiki'],
  ),
  McpJob(
    id: 'code-map',
    it: 'Capire il codice di un progetto',
    en: 'Understand a project\'s code',
    pick: 'serena',
    whyIt:
        'Tutto locale, legge il codice coi language server come un IDE: '
        'trova, rinomina e modifica per simboli.',
    whyEn:
        'All local, reads code through language servers like an IDE: finds, '
        'renames and edits by symbol.',
    alternatives: ['codebase-memory', 'code-review-graph', 'claude-context'],
    others: ['codegraphcontext', 'socraticode', 'language-server'],
  ),
  McpJob(
    id: 'github',
    it: 'GitHub',
    en: 'GitHub',
    pick: 'github',
    whyIt: 'Il server ufficiale di GitHub.',
    whyEn: 'GitHub\'s official server.',
  ),
  McpJob(
    id: 'gitlab',
    it: 'GitLab',
    en: 'GitLab',
    pick: 'gitlab',
    whyIt: 'Progetti, merge request, issue e pipeline.',
    whyEn: 'Projects, merge requests, issues and pipelines.',
  ),
  McpJob(
    id: 'multi-model',
    it: 'Far lavorare più modelli insieme',
    en: 'Make several models work together',
    pick: 'pal',
    whyIt: 'Funziona anche con Ollama, il motore locale di questo PC.',
    whyEn: 'Works with Ollama too, this PC\'s local engine.',
  ),
  McpJob(
    id: 'spec',
    it: 'Sviluppo guidato da specifiche',
    en: 'Spec-driven development',
    pick: 'spec-workflow',
    whyIt: 'Requisiti, design e compiti con un pannello.',
    whyEn: 'Requirements, design and tasks, with a dashboard.',
  ),
  McpJob(
    id: 'thinking',
    it: 'Ragionare per passi',
    en: 'Think step by step',
    pick: 'sequential-thinking',
    whyIt: 'Il server di riferimento del protocollo MCP.',
    whyEn: 'The MCP reference server.',
  ),
  McpJob(
    id: 'terminal',
    it: 'Terminale e file (fuori dalla sandbox)',
    en: 'Terminal and files (outside the sandbox)',
    pick: 'desktop-commander',
    whyIt:
        'Attenzione: gira fuori dalla sandbox dei comandi dell\'agente. '
        'Lo strumento run dell\'app di solito basta.',
    whyEn:
        'Careful: it runs outside the agent\'s command sandbox. The app\'s '
        'own run tool is usually enough.',
  ),
  McpJob(
    id: 'agents-talk',
    it: 'Coordinare più agenti sullo stesso repo',
    en: 'Coordinate agents on one repository',
    pick: 'concord',
    whyIt: 'Gli agenti di codice si parlano e si dividono il lavoro.',
    whyEn: 'Coding agents talk and split the work.',
  ),
  McpJob(
    id: 'feedback',
    it: 'Chiederti un parere a metà lavoro',
    en: 'Ask you for feedback mid-task',
    pick: 'feedback-enhanced',
    whyIt: 'L\'agente si ferma e ti chiede in una finestra.',
    whyEn: 'The agent stops and asks you in a window.',
  ),
  // ── Database ────────────────────────────────────────────────────────
  McpJob(
    id: 'sql',
    it: 'Database SQL (PostgreSQL, MySQL, SQLite)',
    en: 'SQL databases (PostgreSQL, MySQL, SQLite)',
    pick: 'dbhub',
    whyIt:
        'Uno solo per Postgres, MySQL, MariaDB, SQL Server e SQLite, '
        'senza un server per ciascuno.',
    whyEn:
        'One server for Postgres, MySQL, MariaDB, SQL Server and SQLite, '
        'instead of one each.',
    alternatives: ['postgres-mcp', 'mcp-toolbox', 'mysql'],
    others: ['mysql-designcomputer', 'pg-aiguide'],
  ),
  McpJob(
    id: 'supabase',
    it: 'Supabase',
    en: 'Supabase',
    pick: 'supabase',
    whyIt: 'Ufficiale, parte in sola lettura.',
    whyEn: 'Official, starts read-only.',
  ),
  McpJob(
    id: 'mongodb',
    it: 'MongoDB',
    en: 'MongoDB',
    pick: 'mongodb',
    whyIt: 'Ufficiale, in sola lettura.',
    whyEn: 'Official, read-only.',
  ),
  // ── DevOps e cloud ──────────────────────────────────────────────────
  McpJob(
    id: 'kubernetes',
    it: 'Kubernetes',
    en: 'Kubernetes',
    pick: 'kubernetes',
    whyIt: 'Kubernetes e OpenShift: pod, risorse, log ed Helm.',
    whyEn: 'Kubernetes and OpenShift: pods, resources, logs and Helm.',
    alternatives: ['kubernetes-flux159', 'radar'],
  ),
  McpJob(
    id: 'cloudflare',
    it: 'Cloudflare',
    en: 'Cloudflare',
    pick: 'cloudflare',
    whyIt: 'Ufficiale: Workers, DNS, R2, D1.',
    whyEn: 'Official: Workers, DNS, R2, D1.',
  ),
  McpJob(
    id: 'aws',
    it: 'Documentazione AWS',
    en: 'AWS documentation',
    pick: 'aws-docs',
    whyIt: 'Dai server ufficiali di awslabs.',
    whyEn: 'From the official awslabs servers.',
  ),
  McpJob(
    id: 'azure',
    it: 'Azure',
    en: 'Azure',
    pick: 'azure',
    whyIt: 'Il server ufficiale di Microsoft.',
    whyEn: 'Microsoft\'s official server.',
    alternatives: ['azure-devops'],
  ),
  McpJob(
    id: 'grafana',
    it: 'Monitoraggio (Grafana)',
    en: 'Monitoring (Grafana)',
    pick: 'grafana',
    whyIt: 'Ufficiale: dashboard, metriche, log e avvisi.',
    whyEn: 'Official: dashboards, metrics, logs and alerts.',
  ),
  McpJob(
    id: 'terraform',
    it: 'Infrastruttura (Terraform)',
    en: 'Infrastructure (Terraform)',
    pick: 'terraform',
    whyIt: 'Ufficiale di HashiCorp.',
    whyEn: 'HashiCorp\'s official one.',
  ),
  McpJob(
    id: 'vendor-docs',
    it: 'Documentazione Microsoft',
    en: 'Microsoft documentation',
    pick: 'microsoft-learn',
    whyIt: 'Ufficiale, letta dal vivo.',
    whyEn: 'Official, read live.',
  ),
  McpJob(
    id: 'apple-docs',
    it: 'Documentazione Apple',
    en: 'Apple documentation',
    pick: 'apple-docs',
    whyIt: 'SwiftUI, UIKit, iOS e macOS.',
    whyEn: 'SwiftUI, UIKit, iOS and macOS.',
  ),
  // ── Design ──────────────────────────────────────────────────────────
  McpJob(
    id: 'figma',
    it: 'Figma',
    en: 'Figma',
    pick: 'figma-context',
    whyIt: 'Il più usato: legge i layout di Figma per farne codice.',
    whyEn: 'The most used: reads Figma layouts to turn them into code.',
    alternatives: ['talk-to-figma', 'figma-console', 'figwright'],
  ),
  McpJob(
    id: 'diagrams',
    it: 'Disegnare diagrammi',
    en: 'Draw diagrams',
    pick: 'excalidraw',
    whyIt:
        'Tutto su questo PC: una lavagna Excalidraw locale che guardi '
        'mentre l\'agente disegna.',
    whyEn:
        'All on this PC: a local Excalidraw canvas you watch while the '
        'agent draws.',
    alternatives: ['next-ai-drawio', 'drawio'],
  ),
  McpJob(
    id: 'ui-components',
    it: 'Componenti di interfaccia',
    en: 'UI components',
    pick: 'shadcn-ui',
    whyIt: 'Componenti shadcn/ui gratuiti, senza chiave.',
    whyEn: 'Free shadcn/ui components, no key.',
    alternatives: ['magic', 'awwwards'],
  ),
  McpJob(
    id: 'charts',
    it: 'Grafici dai dati',
    en: 'Charts from data',
    pick: 'antv-chart',
    whyIt: 'Più di 25 tipi di grafico.',
    whyEn: '25+ chart types.',
  ),
  // ── Creatività ──────────────────────────────────────────────────────
  McpJob(
    id: 'blender',
    it: '3D in Blender',
    en: '3D in Blender',
    pick: 'blender-mcp',
    whyIt: 'Il più usato per Blender, col suo addon.',
    whyEn: 'The most used for Blender, with its addon.',
  ),
  McpJob(
    id: 'light-3d',
    it: '3D leggero senza Blender',
    en: 'Light 3D without Blender',
    pick: 'sculta',
    whyIt: 'Esporta glTF e STL; GPL, gira solo come programma esterno.',
    whyEn: 'Exports glTF and STL; GPL, runs only as an outside program.',
  ),
  McpJob(
    id: 'cad',
    it: 'CAD (FreeCAD)',
    en: 'CAD (FreeCAD)',
    pick: 'freecad',
    whyIt: 'Modellazione CAD col suo addon.',
    whyEn: 'CAD modelling through its addon.',
  ),
  McpJob(
    id: 'game-engine',
    it: 'Motori di gioco',
    en: 'Game engines',
    pick: 'godot',
    whyIt: 'Godot è libero e gira su Linux.',
    whyEn: 'Godot is free and runs on Linux.',
    alternatives: ['unreal'],
  ),
  McpJob(
    id: 'video',
    it: 'Montare video',
    en: 'Edit video',
    pick: 'ffmpeg-skill',
    whyIt: 'Tutto locale con FFmpeg: tagli, sottotitoli, formati.',
    whyEn: 'All local with FFmpeg: cuts, captions, formats.',
    alternatives: ['davinci-resolve'],
  ),
  McpJob(
    id: 'music',
    it: 'Musica (Ableton Live)',
    en: 'Music (Ableton Live)',
    pick: 'ableton',
    whyIt: 'Tracce, clip e arrangiamenti.',
    whyEn: 'Tracks, clips and arrangements.',
  ),
  McpJob(
    id: 'pixel-art',
    it: 'Pixel art',
    en: 'Pixel art',
    pick: 'aseprite',
    whyIt: 'Tele, livelli ed esportazione in Aseprite.',
    whyEn: 'Canvases, layers and export in Aseprite.',
  ),
  McpJob(
    id: 'gen-media',
    it: 'Generare immagini e video nel cloud',
    en: 'Generate images and video in the cloud',
    pick: 'minimax',
    whyIt:
        'Ufficiale: voce, immagini, video e musica. Per le immagini in '
        'locale c\'è il Motore delle immagini.',
    whyEn:
        'Official: speech, images, video and music. For local images there '
        'is the image engine.',
    alternatives: ['meigen'],
  ),
  // ── Produttività ────────────────────────────────────────────────────
  McpJob(
    id: 'google',
    it: 'Google (Gmail, Calendar, Drive)',
    en: 'Google (Gmail, Calendar, Drive)',
    pick: 'google-workspace',
    whyIt: 'Uno solo per Gmail, Calendar, Drive, Docs e Sheets.',
    whyEn: 'One for Gmail, Calendar, Drive, Docs and Sheets.',
    alternatives: ['google-calendar'],
  ),
  McpJob(
    id: 'microsoft-365',
    it: 'Microsoft 365',
    en: 'Microsoft 365',
    pick: 'ms-365',
    whyIt: 'Outlook, Calendar, OneDrive, Excel e Teams.',
    whyEn: 'Outlook, Calendar, OneDrive, Excel and Teams.',
  ),
  McpJob(
    id: 'atlassian',
    it: 'Jira e Confluence',
    en: 'Jira and Confluence',
    pick: 'atlassian',
    whyIt: 'Il server ufficiale di Atlassian, con accesso OAuth.',
    whyEn: 'Atlassian\'s official server, with OAuth sign-in.',
    alternatives: ['mcp-atlassian'],
  ),
  McpJob(
    id: 'notes',
    it: 'Appunti (Obsidian)',
    en: 'Notes (Obsidian)',
    pick: 'mcpvault',
    whyIt: 'Legge il vault direttamente dai file, senza plugin.',
    whyEn: 'Reads the vault straight from the files, no plugin.',
    alternatives: ['obsidian'],
  ),
  McpJob(
    id: 'notion',
    it: 'Notion',
    en: 'Notion',
    pick: 'notion',
    whyIt: 'Ufficiale.',
    whyEn: 'Official.',
  ),
  McpJob(
    id: 'slack',
    it: 'Slack',
    en: 'Slack',
    pick: 'slack',
    whyIt: 'Canali, messaggi e ricerca.',
    whyEn: 'Channels, messages and search.',
  ),
  McpJob(
    id: 'telegram',
    it: 'Telegram',
    en: 'Telegram',
    pick: 'telegram',
    whyIt: 'Il tuo account: chat, gruppi, messaggi.',
    whyEn: 'Your account: chats, groups, messages.',
  ),
  McpJob(
    id: 'spreadsheets',
    it: 'Fogli Excel',
    en: 'Excel files',
    pick: 'excel',
    whyIt: 'Senza Excel, solo nella cartella scelta.',
    whyEn: 'Without Excel, only in the chosen folder.',
  ),
  McpJob(
    id: 'convert',
    it: 'Convertire documenti in Markdown',
    en: 'Convert documents to Markdown',
    pick: 'markdownify',
    whyIt: 'PDF, Office, immagini, audio e pagine web.',
    whyEn: 'PDFs, Office files, images, audio and web pages.',
  ),
  McpJob(
    id: 'n8n',
    it: 'Workflow n8n',
    en: 'n8n workflows',
    pick: 'n8n-mcp',
    whyIt: 'Conosce i nodi di n8n e controlla i workflow della tua istanza.',
    whyEn: 'Knows n8n\'s nodes and checks your instance\'s workflows.',
  ),
  // ── Ricerca ─────────────────────────────────────────────────────────
  McpJob(
    id: 'papers',
    it: 'Articoli scientifici',
    en: 'Scientific papers',
    pick: 'paper-search',
    whyIt: 'Una ricerca sola su arXiv, PubMed, Semantic Scholar e altri.',
    whyEn: 'One search across arXiv, PubMed, Semantic Scholar and more.',
    alternatives: ['arxiv'],
  ),
  McpJob(
    id: 'zotero',
    it: 'Bibliografia (Zotero)',
    en: 'Bibliography (Zotero)',
    pick: 'zotero',
    whyIt: 'La tua libreria: ricerca, note, annotazioni.',
    whyEn: 'Your library: search, notes, annotations.',
  ),
  McpJob(
    id: 'notebooklm',
    it: 'Gemini Notebook',
    en: 'Gemini Notebook',
    pick: 'notebooklm',
    whyIt: 'Il server di Google, lo stesso delle «Fonti del progetto».',
    whyEn: 'Google\'s own server, the one the project sources use.',
  ),
  McpJob(
    id: 'notebooks',
    it: 'Notebook di codice',
    en: 'Code notebooks',
    pick: 'jupyter',
    whyIt: 'Jupyter gira su questo PC.',
    whyEn: 'Jupyter runs on this PC.',
    alternatives: ['colab'],
  ),
  McpJob(
    id: 'matlab',
    it: 'MATLAB',
    en: 'MATLAB',
    pick: 'matlab',
    whyIt: 'Il server ufficiale di MathWorks.',
    whyEn: 'MathWorks\' official server.',
  ),
  McpJob(
    id: 'open-data',
    it: 'Dati pubblici',
    en: 'Open data',
    pick: 'datagouv',
    whyIt: 'Ufficiale del governo francese.',
    whyEn: 'The French government\'s official one.',
  ),
  // ── Memoria ─────────────────────────────────────────────────────────
  McpJob(
    id: 'memory',
    it: 'Memoria a lungo termine',
    en: 'Long-term memory',
    pick: 'memory-service',
    whyIt: 'Locale su SQLite, con ricerca per significato.',
    whyEn: 'Local on SQLite, with semantic search.',
    alternatives: ['iwe', 'deja-vu', 'qdrant'],
  ),
  // ── Sicurezza ───────────────────────────────────────────────────────
  McpJob(
    id: 'reverse',
    it: 'Analisi dei binari',
    en: 'Binary analysis',
    pick: 'ghidra',
    whyIt: 'Ghidra è libero: funzioni, decompilazione, rinomine.',
    whyEn: 'Ghidra is free: functions, decompilation, renames.',
    alternatives: ['ghidra-bethington', 'ida'],
  ),
  McpJob(
    id: 'cve',
    it: 'Vulnerabilità note',
    en: 'Known vulnerabilities',
    pick: 'cve',
    whyIt: 'NVD, EPSS, KEV e reputazione, per difendersi.',
    whyEn: 'NVD, EPSS, KEV and reputation, for defence.',
  ),
  // ── Dispositivi ─────────────────────────────────────────────────────
  McpJob(
    id: 'phone-apps',
    it: 'Usare app sul telefono',
    en: 'Use apps on a phone',
    pick: 'mobile-mcp',
    whyIt: 'Il più usato: Android e iOS, emulatori e telefoni veri.',
    whyEn: 'The most used: Android and iOS, emulators and real phones.',
    alternatives: ['agent-device', 'pinky'],
  ),
  McpJob(
    id: 'electronics',
    it: 'Circuiti (KiCad)',
    en: 'Circuits (KiCad)',
    pick: 'kicad',
    whyIt: 'Schemi, componenti e PCB.',
    whyEn: 'Schematics, parts and PCBs.',
  ),
  McpJob(
    id: 'robots',
    it: 'Robot (ROS)',
    en: 'Robots (ROS)',
    pick: 'ros',
    whyIt: 'Topic, servizi e azioni.',
    whyEn: 'Topics, services and actions.',
  ),
  McpJob(
    id: 'fitness',
    it: 'Sport e salute (Garmin)',
    en: 'Fitness (Garmin)',
    pick: 'garmin',
    whyIt: 'Attività, sonno e battito.',
    whyEn: 'Activities, sleep and heart rate.',
  ),
  McpJob(
    id: 'network',
    it: 'Rete di casa (UniFi)',
    en: 'Home network (UniFi)',
    pick: 'unifi',
    whyIt: 'Dispositivi, client e firewall.',
    whyEn: 'Devices, clients and firewall.',
  ),
  // ── Affari ──────────────────────────────────────────────────────────
  McpJob(
    id: 'markets',
    it: 'Dati di mercato',
    en: 'Market data',
    pick: 'tradingmcp',
    whyIt: 'Quotazioni e indicatori, solo in lettura.',
    whyEn: 'Quotes and indicators, read-only.',
    alternatives: ['aktools'],
  ),
  McpJob(
    id: 'analytics',
    it: 'Statistiche del sito',
    en: 'Site analytics',
    pick: 'google-analytics',
    whyIt: 'Ufficiale di Google, in sola lettura.',
    whyEn: 'Google\'s official one, read-only.',
    alternatives: ['search-console'],
  ),
  McpJob(
    id: 'ads',
    it: 'Pubblicità (Google Ads)',
    en: 'Advertising (Google Ads)',
    pick: 'google-ads',
    whyIt: 'Ufficiale: campagne, spesa e risultati.',
    whyEn: 'Official: campaigns, spend and results.',
  ),
  McpJob(
    id: 'flights',
    it: 'Voli',
    en: 'Flights',
    pick: 'fli',
    whyIt: 'Voli e date più economiche su Google Flights.',
    whyEn: 'Flights and cheapest dates on Google Flights.',
  ),
];
