/// Tools the local AI can invoke to actually get work done, rather than only
/// describing it. Emitted by the model as ```tool JSON blocks and executed by
/// [AgentToolExecutor].
enum ToolType {
  writeFile,

  /// Search the workspace's text files for a pattern (read-only).
  grep,

  /// List a workspace folder (read-only).
  listDir,

  /// The project's code map from the scan: folders, who imports whom, who
  /// depends on a file (read-only; F7 spec §3).
  codeMap,

  /// Replace one exact, unique passage of an existing file. Cheaper and
  /// safer than rewriting the whole file on a slow local model.
  editFile,
  readFile,
  run,
  fetch,
  search,
  status,
  verify,

  /// Save one durable fact to the project's memory (.brainiac/memory.md).
  remember,

  /// Propose a change to rules, description, plan, identity or a skill; the
  /// user reviews it.
  proposeUpdate,

  /// Crea un'automazione pianificata: quello che l'assistente sa fare a
  /// mano, messo su un cron. Scrive stato dell'app, non file.
  schedule,

  /// Elenca, apre o crea i progetti del workspace. `open` è terminale: il
  /// runner è costruito sulla cartella attiva, quindi il cambio vale dal
  /// turno successivo.
  projects,

  /// Installa un pacchetto o aggiorna gli elenchi, con conferma della
  /// persona e il dialogo di polkit. Solo nelle conversazioni presidiate.
  package,

  /// Elenca o apre le app creative (la suite Craft, Flatpak), con un file
  /// se c'è. Non terminale. Solo nelle conversazioni presidiate: una run
  /// non presidiata non apre finestre sullo schermo di nessuno.
  apps,

  /// Fa una domanda alla persona (card in chat) e aspetta la risposta.
  /// Nelle run non presidiate risponde subito «decidi tu».
  ask,

  /// Carica le istruzioni di una skill del catalogo (del progetto, o il
  /// prompt di un server MCP `server:prompt`). Una lettura: vale anche in
  /// plan mode e nelle run non presidiate.
  skill,

  /// Lavora sul telefono scelto come bersaglio (selettore del
  /// dispositivo): info, elenco, lettura e scrittura di file nella cartella
  /// privata dell'app. Rifiuta se il telefono non è il bersaglio.
  phone,

  /// GitHub attraverso il `gh` della macchina (spec 2026-11-05 §4.3):
  /// status legge; publish crea il repo e fa il primo push; push manda il
  /// branch corrente. Le scritture chiedono conferma alla persona.
  github,

  /// Il browser guidato (spec 2026-11-18 browser integrato): in fase 1
  /// apre, legge, torna indietro ed elenca le schede. Solo la chat.
  browser,

  /// I thread del progetto (spec 2026-12-02): il coordinatore li elenca,
  /// li apre, scrive loro, li chiude. Solo la chat di un progetto.
  threads,

  /// La stanza di Workspace V.3D (spec 2026-11-11 §4): `describe` la
  /// legge, `propose` mette da parte modifiche che la persona accetta o
  /// rifiuta nella stanza. Non cambia mai niente da sé.
  room,

  /// Il WhatsApp personale della persona (spec 2026-12-10): legge le chat,
  /// invia solo dopo il clic della persona, tiene bozze. Solo la chat del
  /// PC, solo con un motore locale.
  whatsapp,

  /// Instagram della persona (spec 2026-12-28-instagram-publishing): vede i
  /// profili collegati e i loro post, controlla un video e lo pubblica come
  /// reel o storia solo dopo il clic della persona. Solo la chat del PC.
  instagram,

  /// Gli strumenti SEO sul computer (spec 2026-12-14-seo-tools): link
  /// rotti, velocità, testo di una pagina. Solo letture; solo la chat del
  /// PC, solo con uno strumento installato.
  seo,

  /// Le mani del Core sul desktop (spec 2026-12-16-core-companion-design):
  /// finestre, accessibilità, mouse, tastiera e comandi diretti sul
  /// sistema, senza sandbox. Solo la chat del PC, solo con «Controllo del
  /// PC» acceso.
  computer,

  /// Immagini e video col motore locale (ComfyUI), un passo creativo di un
  /// piano: il modello di testo si ferma, il flusso gira, poi si riprende
  /// (spec 2026-12-21-generation-priority).
  generate,

  /// Immagini dal web nel progetto: cerca quelle libere, legge quelle di una
  /// pagina, le scarica e controlla che si vedano (spec 2026-12-26-web-images).
  images,

  done,

  /// A tool exposed by a configured MCP server, addressed as
  /// `mcp__<server>__<tool>`. Its arguments are arbitrary — the server owns
  /// that schema — so they ride in [AgentToolCall.mcpArguments] as raw JSON
  /// rather than in the fixed fields below.
  mcp,

  /// A Python script that calls the MCP tools as functions, run in a
  /// sandbox (spec 2026-11-03): several calls in one step, and only what the
  /// script prints comes back. The code rides in [AgentToolCall.content].
  mcpScript,

  /// Find tools of the MCP servers kept on demand (spec 2026-11-03, «Fase
  /// 2»): what it finds joins the catalogue from the next step. The words
  /// ride in [AgentToolCall.query].
  mcpSearch,
  unknown,
}

/// A single tool invocation parsed from the model's reply.
class AgentToolCall {
  final ToolType tool;

  /// write_file: target path, relative to the workspace root.
  /// apps open: il file da aprire (relativo alla cartella di lavoro, o
  /// assoluto).
  final String? path;

  /// write_file: full file contents.
  /// mcp_script: the Python code.
  final String? content;

  /// edit_file: the exact text to find (must occur exactly once).
  final String? oldText;

  /// edit_file: what replaces it.
  final String? newText;

  /// run: shell command to execute.
  final String? command;

  /// fetch: URL to retrieve from the internet.
  final String? url;

  /// search: free-text web search query.
  /// mcp_search: the words to look for among the on-demand MCP tools.
  final String? query;

  /// done: short summary of what was accomplished.
  final String? summary;

  /// remember: the durable fact to append to the project memory.
  final String? fact;

  /// propose_update: which field to change — rules, description, plan, skill
  /// or identity (JSON `field`). For a skill, its name rides in [taskName].
  final String? contextField;

  /// propose_update: why, in a sentence or two.
  final String? reason;

  /// propose_update: the URLs the proposal rests on, one per line (a JSON
  /// list is joined by newlines when parsed).
  final String? sources;

  /// schedule: cosa dovrà fare l'automazione, ogni volta che scatta.
  final String? instruction;

  /// schedule: quando — un cron o una frase («ogni mattina alle 8»).
  final String? when;

  /// schedule: come chiamarla nell'elenco delle automazioni.
  /// projects: il nome del progetto da aprire o creare.
  /// apps: l'app da aprire, per id o nome («gridcraft»).
  final String? taskName;

  /// projects: cosa fare — «list», «open», «create».
  /// apps: «list» o «open».
  final String? action;

  /// projects create: il toolchain del nuovo progetto («flutter», «node»…).
  final String? toolchain;

  /// projects create: lo stack del catalogo («api.fastapi»…), preferito a
  /// [toolchain].
  final String? recipe;

  /// projects create: in quale cartella dei progetti crearlo.
  final String? root;

  /// projects create: le app ArtCraft da collegare, id separati da virgola
  /// («vectorcraft, photocraft»). Null = quelle della recipe.
  final String? apps;

  /// package: da dove installare — «apt» (default) o «snap».
  final String? source;

  /// read_file: prima e ultima riga da leggere (da 1, incluse); null =
  /// dall'inizio / fino in fondo. Prima si leggeva solo il file intero, e
  /// per vedere le righe citate da un errore il modello affettava il file
  /// con `sed -n` un passo alla volta.
  final int? startLine;
  final int? endLine;

  /// mcp: the full namespaced tool name (`mcp__server__tool`).
  final String? mcpTool;

  /// mcp: the model's arguments, kept as raw JSON. Not decoded here because
  /// the shape belongs to the MCP server's own schema, not to this model.
  final String? mcpArguments;

  /// github publish: «private» (il default), «public», o «internal» sul
  /// GitLab di un'azienda.
  final String? visibility;

  /// github publish: su quale servizio collegato; vuoto = GitHub.
  final String? server;

  /// ask: le domande come JSON grezzo (`questions`, o la forma breve
  /// `question` + `options`), lette da `parseAskQuestions`.
  final String? askJson;

  /// skill: il nome della skill (`poster-bar`, `vectorcraft:poster`).
  final String? skillName;

  /// skill: gli argomenti di un prompt MCP, come oggetto JSON grezzo.
  final String? skillArgsJson;

  /// browser click/type: il riferimento dell'elemento, com'è scritto
  /// nell'ultima lettura della pagina.
  final String? ref;

  /// browser type: il testo da scrivere nel campo.
  final String? text;

  /// browser type: premere Invio dopo, solo se la persona l'ha chiesto.
  final bool? submit;

  /// generate: «square», «landscape» o «portrait».
  final String? shape;

  /// generate: la durata di un video.
  final int? seconds;

  /// instagram: gli argomenti che ha solo lui, come JSON grezzo (`account`,
  /// `kind`, `collaborators`, `cover_seconds`, `made_with_ai`), letti da
  /// `InstagramAsk`. Il video è in [path], il testo in [content].
  final String? postJson;

  const AgentToolCall({
    required this.tool,
    this.path,
    this.content,
    this.oldText,
    this.newText,
    this.command,
    this.url,
    this.query,
    this.summary,
    this.fact,
    this.contextField,
    this.reason,
    this.sources,
    this.instruction,
    this.when,
    this.taskName,
    this.action,
    this.toolchain,
    this.recipe,
    this.root,
    this.apps,
    this.source,
    this.startLine,
    this.endLine,
    this.mcpTool,
    this.mcpArguments,
    this.askJson,
    this.visibility,
    this.server,
    this.skillName,
    this.skillArgsJson,
    this.ref,
    this.text,
    this.submit,
    this.shape,
    this.seconds,
    this.postJson,
  });

  static ToolType typeFromName(String? name) {
    switch (name) {
      case 'write_file':
        return ToolType.writeFile;
      case 'edit_file':
        return ToolType.editFile;
      case 'grep':
        return ToolType.grep;
      case 'list_dir':
        return ToolType.listDir;
      case 'code_map':
        return ToolType.codeMap;
      case 'read_file':
        return ToolType.readFile;
      case 'run':
        return ToolType.run;
      case 'fetch':
        return ToolType.fetch;
      case 'search':
        return ToolType.search;
      case 'status':
        return ToolType.status;
      case 'verify':
        return ToolType.verify;
      case 'remember':
        return ToolType.remember;
      case 'propose_update':
        return ToolType.proposeUpdate;
      case 'schedule':
        return ToolType.schedule;
      case 'projects':
        return ToolType.projects;
      case 'package':
        return ToolType.package;
      case 'apps':
        return ToolType.apps;
      case 'ask':
        return ToolType.ask;
      case 'skill':
        return ToolType.skill;
      case 'phone':
        return ToolType.phone;
      case 'github':
        return ToolType.github;
      case 'browser':
        return ToolType.browser;
      case 'threads':
        return ToolType.threads;
      case 'workspace3d':
        return ToolType.room;
      case 'whatsapp':
        return ToolType.whatsapp;
      case 'instagram':
        return ToolType.instagram;
      case 'seo':
        return ToolType.seo;
      case 'computer':
        return ToolType.computer;
      case 'generate':
        return ToolType.generate;
      case 'images':
        return ToolType.images;
      case 'done':
        return ToolType.done;
      case 'mcp_script':
        return ToolType.mcpScript;
      case 'mcp_search':
        return ToolType.mcpSearch;
      default:
        return ToolType.unknown;
    }
  }

  /// The name the model knows [tool] by: the inverse of [typeFromName]
  /// (a test holds them in lockstep). `mcp` stands for every tool of the
  /// MCP servers, which the model addresses as `mcp__<server>__<tool>`.
  static String nameOf(ToolType tool) => switch (tool) {
    ToolType.writeFile => 'write_file',
    ToolType.editFile => 'edit_file',
    ToolType.grep => 'grep',
    ToolType.listDir => 'list_dir',
    ToolType.codeMap => 'code_map',
    ToolType.readFile => 'read_file',
    ToolType.run => 'run',
    ToolType.fetch => 'fetch',
    ToolType.search => 'search',
    ToolType.status => 'status',
    ToolType.verify => 'verify',
    ToolType.remember => 'remember',
    ToolType.proposeUpdate => 'propose_update',
    ToolType.schedule => 'schedule',
    ToolType.projects => 'projects',
    ToolType.package => 'package',
    ToolType.apps => 'apps',
    ToolType.ask => 'ask',
    ToolType.skill => 'skill',
    ToolType.phone => 'phone',
    ToolType.github => 'github',
    ToolType.browser => 'browser',
    ToolType.threads => 'threads',
    ToolType.room => 'workspace3d',
    ToolType.whatsapp => 'whatsapp',
    ToolType.instagram => 'instagram',
    ToolType.seo => 'seo',
    ToolType.computer => 'computer',
    ToolType.generate => 'generate',
    ToolType.images => 'images',
    ToolType.done => 'done',
    ToolType.mcp => 'mcp',
    ToolType.mcpScript => 'mcp_script',
    ToolType.mcpSearch => 'mcp_search',
    ToolType.unknown => 'unknown',
  };
}

/// Outcome of executing one [AgentToolCall], fed back to the model so it can
/// decide the next step.
class ToolResult {
  final AgentToolCall call;
  final bool ok;

  /// Human/model-readable outcome (command output, error, confirmation).
  final String output;

  /// Come inizia [output] di una scrittura che non ha cambiato niente: il
  /// file aveva già esattamente quel contenuto. Riuscita, ma non è lavoro.
  static const unchangedPrefix = 'Unchanged:';

  /// Una scrittura riuscita che non ha cambiato niente (vedi
  /// [unchangedPrefix]): chi conta i file modificati la salta.
  bool get unchanged => ok && output.startsWith(unchangedPrefix);

  /// Come [output] nomina ogni file di una generazione o di un salvataggio
  /// di immagini, uno per riga.
  static const generatedPrefix = 'Wrote ';

  /// I file del progetto che la chiamata ha scritto: una generazione ne fa
  /// più d'uno, coi nomi che dice il suo esito.
  List<String> get writtenPaths => !ok || output.startsWith('PLAN:')
      ? const []
      : switch (call.tool) {
          ToolType.writeFile || ToolType.editFile => [?call.path],
          ToolType.generate || ToolType.images => [
            for (final line in output.split('\n'))
              if (line.startsWith(generatedPrefix))
                line.substring(generatedPrefix.length),
          ],
          _ => const [],
        };

  const ToolResult({
    required this.call,
    required this.ok,
    required this.output,
  });
}
