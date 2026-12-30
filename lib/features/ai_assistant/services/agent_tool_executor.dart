import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../../core/services/inference_scope.dart';
import '../tool_activity/tool_activity.dart';
import '../tool_activity/tool_watch.dart';
import '../../../core/services/agent_command_feed.dart';
import '../../../core/services/bookkeeping_io.dart' show appHomeDir;
import '../../../core/services/github/gh_client.dart' show GhAuth;
import '../../../core/services/github/gh_publisher.dart';
import '../../../core/services/github/project_repo.dart';
import '../../../core/services/cloud/project_env_file.dart';
import '../../../core/services/process_runner.dart';
import '../../../core/services/project_kind.dart';
import '../../../core/project_recipes/app_type.dart';
import '../../../core/services/project_manifest.dart';
import '../../../core/services/stack_detector.dart';
import '../../../core/platform/package_service.dart';
import '../../../core/services/automation_engine.dart' show AgentTaskDispatcher;
import '../../automation/models/automation.dart';
import '../models/package_intent.dart';
import '../../../core/project_recipes/recipe.dart';
import '../../dashboard/services/workspace_scanner.dart';
import 'projects_tool.dart';
import '../threads/project_threads_controller.dart' show ThreadRefusal;
import '../threads/threads_tool.dart';
import 'room_tool.dart';
import 'outgoing_scrub.dart' show scrubOutgoing;
import 'seo_tool.dart';
import 'cancellation_signal.dart';
import 'generation_tool.dart';
import 'computer_tool.dart';
import 'whatsapp_tool.dart';
import 'instagram_tool.dart';
import '../../craft_apps/craft_tool_scope.dart';
import '../../craft_apps/craft_suite.dart';
import '../../craft_apps/craft_suite_service.dart' show CraftLaunchResult;
import '../../../core/services/device_link/device_link_server.dart'
    show SessionRequestError;
import 'apps_tool.dart';
import 'ask_tool.dart';
import 'browser_tool.dart';
import 'browser_interaction.dart';
import 'cloud_key_scrubber.dart';
import '../../../core/services/cloud/project_env_store.dart'
    show readProjectEnvSync;
import 'gateway_secret_scrubber.dart';
import '../../../core/gateway/gateway_token_file.dart';
import '../../../core/services/env_vault/age_cli.dart' show hideAgeSecretKeys;
import '../../../core/services/github/github_app_token.dart'
    show GithubAppTokenStore;
import 'credential_file_guard.dart';
import 'skill_catalog.dart';
import '../../automation/models/automation_enums.dart';
import '../../automation/services/automation_draft.dart';
import '../../automation/services/automation_origin.dart' show withPhoneOrigin;
import '../../terminal/services/command_guard.dart';
import '../mcp/mcp_client.dart' show McpException;
import '../mcp/mcp_registry.dart';
import '../mcp/mcp_script_sandbox.dart';
import '../mcp/mcp_script_tool.dart';
import '../mcp/mcp_tool_search.dart';
import '../models/agent_tool_call.dart';
import '../models/interaction.dart';
import '../../../core/graph/source_changes.dart';
import 'code_map_tool.dart';
import 'file_checkpoint.dart';
import 'type_api_notes.dart';
import 'images_tool.dart';
import 'verify_facts.dart'
    show
        moreFailingTestsLine,
        nothingDeliveredLine,
        splitTestName,
        testFailureLine;
import '../models/execution_policy.dart';
import 'attached_roots.dart';
import '../vault/vault_privacy.dart'
    show scrubSecrets, scrubSecretsInCode, secretPlaceholder;
import 'package:path/path.dart' as p;
import 'package:crypto/crypto.dart' show sha256;
import '../../../core/web_images/image_credits.dart';
import '../../../core/web_images/image_refs.dart';
import '../../../core/web_images/web_image.dart';
import 'project_memory_service.dart';
import 'project_skills_service.dart';
import 'time_travel_guard.dart';
import '../../../core/git_history/time_travel_state.dart'
    show readTimeTravelSync;
import '../research/context_field.dart';
import '../research/context_field_store.dart';
import '../research/context_proposal.dart';
import '../research/project_sources_service.dart';
import '../research/research_prompts.dart' show normalizeForField;
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Esegue un comando e ne restituisce l'ESITO: codice di uscita più output.
///
/// Prima restituiva solo il testo, e l'agente dichiarava riuscito qualunque
/// comando che non lanciasse un'eccezione — `flutter test` con un test rosso,
/// o un binario inesistente, comparivano in chat con la spunta verde.
/// Iniettabile perché l'executor si possa provare senza avviare processi.
typedef CommandRunner = Future<ProcessRunResult> Function(String command);

/// Come [CommandRunner], ma sa il tempo massimo: chi lo esegue dentro una
/// sandbox (`RunSandbox`) ferma l'intero albero dei processi allo scadere,
/// non si limita ad abbandonarlo.
typedef TimedCommandRunner =
    Future<ProcessRunResult> Function(String command, Duration timeout);

/// Il telefono scelto come bersaglio nel selettore del dispositivo: come si
/// chiama, e come gli si fa una richiesta (`phone.list`, `phone.read`…).
/// Null dove il bersaglio è il PC o il telefono non è collegato.
class PhoneTarget {
  final String name;
  final Future<Map<String, Object?>> Function(
    String method,
    Map<String, Object?> params,
  )
  call;

  const PhoneTarget({required this.name, required this.call});
}

/// Fetches a URL and returns its body text. Injectable for tests and so the
/// executor doesn't depend on a concrete HTTP client.
typedef UrlFetcher = Future<String> Function(String url);

/// Runs a web search and returns a formatted, model-readable result list.
/// Injectable so the executor stays independent of the search backend.
typedef WebSearcher = Future<String> Function(String query);

/// Reports the machine's live state (GPU, VRAM, inference tok/s, LLM up) as a
/// short model-readable string, so the agent can reason about its own hardware.
typedef StatusProbe = Future<String> Function();

/// Esegue l'azione sui pacchetti tramite PackageService (pkexec, esiti
/// misurati, 126 = annullato). Null = run non presidiata: si rifiuta.
typedef PackageActor = Future<PackageActionResult> Function(PackageIntent);

/// Chiede alla persona di confermare [PackageIntent.describe] — la frase
/// nasce dall'intent, mai dal riassunto del modello. Null = nessuno a cui
/// chiedere.
typedef ConfirmPackageAction = Future<bool> Function(PackageIntent);

/// I progetti del workspace, letti dallo scanner reale.
typedef ProjectLister = Future<List<WorkspaceProject>> Function();

/// Rende attivo il progetto a [path]. Il cambio vale dal turno successivo:
/// il runner è costruito sulla cartella attiva.
typedef ProjectOpener = void Function(String path);

/// Crea un progetto e restituisce l'esito misurato dello scaffolder.
typedef ProjectCreator =
    Future<ScaffoldResult> Function({
      required String name,
      required Recipe recipe,
      String? root,
      List<String> craftApps,
    });

/// Le app creative installate (flatpak list), per id.
typedef CraftAppLister = Future<Map<String, CraftInstall>> Function();

/// Apre [app], con [file] se c'è, staccata: non blocca la run e le
/// sopravvive. Il messaggio dell'esito è quello che il modello rilegge.
typedef CraftAppLauncher =
    Future<CraftLaunchResult> Function(CraftApp app, {String? file});

/// Collega [app] al progetto attivo ([link] vero) o lo toglie
/// (`.brainiac/craft.json`, spec 2026-11-05 D6). Il messaggio è quello che
/// il modello rilegge; `ok` falso = non fatto (nessun progetto, un errore).
typedef CraftLinker =
    Future<({bool ok, String message})> Function(
      CraftApp app, {
      required bool link,
    });

/// Salva un'automazione appena creata e restituisce il suo id.
///
/// Iniettata come [StatusProbe] e [McpConfirmation]: l'executor non conosce
/// né Riverpod né il database. Null significa «qui non si creano
/// automazioni» — è così che una run non presidiata viene rifiutata invece
/// di riempire il cron da sola.
typedef ScheduleWriter = Future<String> Function(Automation automation);

/// Asks the user whether one call to an untrusted MCP server may proceed.
/// Receives the server's display name, the namespaced tool name, and the raw
/// arguments — the MCP spec asks that the user see the inputs before the call
/// leaves, precisely so data exfiltration is visible.
typedef McpConfirmation =
    Future<bool> Function(String server, String tool, String arguments);

/// Mostra alla persona una domanda dell'agente e aspetta la risposta. Null
/// (il callback) = run non presidiata: `ask` risponde «decidi tu»; null (la
/// risposta) = nessuna risposta, la run è stata fermata.
typedef AskPerson =
    Future<InteractionAnswer?> Function(InteractionRequest request);

/// A second opinion on a shell command CommandGuard let through: the reason
/// it looks destructive, or null when it looks fine. Optional and advisory —
/// it can only add a question for the person, never unblock anything.
/// Il corpo di una skill che non è un file del progetto: il prompt di un
/// server MCP (`prompts/get`), con i suoi argomenti.
typedef SkillLoader =
    Future<String> Function(SkillEntry entry, Map<String, String> args);

typedef RiskyCommandCheck = Future<String?> Function(String command);

/// Asks the person whether to run a command [RiskyCommandCheck] flagged.
typedef ConfirmRiskyCommand =
    Future<bool> Function(String command, String reason);

/// Told once about every call that reaches [AgentToolExecutor.execute]: the
/// tool, whether it ended well, whether the run's perimeter refused it
/// before anything ran, and how long the perimeter check plus the tool
/// took. For the metrics: the [ToolType] is all that leaves about the call,
/// never a path, a command, an MCP server's name or its arguments.
typedef ToolObserver =
    void Function(
      ToolType tool, {
      required bool ok,
      required bool refused,
      required Duration elapsed,
    });

/// Executes [AgentToolCall]s produced by the local AI, turning the assistant
/// from a talker into a doer while keeping hard safety rails:
///
/// - file writes are confined to the workspace and refuse locked project
///   files (pubspec, main.dart, secrets, native build config);
/// - commands pass through the same [CommandGuard] as the embedded terminal,
///   so `rm -rf /` and friends never run.
class AgentToolExecutor {
  final String workspaceRoot;

  /// Hides the cloud engines' keys of the project's `.env` from every
  /// result (spec 2026-11-20-cloud-engine-keys, §6.4).
  late final CloudKeyScrubber _cloudKeys = CloudKeyScrubber(workspaceRoot);
  final CommandRunner _run;

  /// Se c'è, il `run` dell'agente passa da qui (la sandbox che nasconde i
  /// token): riceve il tempo massimo e ferma il suo albero di processi.
  final TimedCommandRunner? _timedRun;
  final CommandGuard _guard = CommandGuard();

  /// A single command may not run longer than this — a non-terminating
  /// command (a server, an interactive prompt) would otherwise hang the whole
  /// agent loop and freeze the app.
  final Duration commandTimeout;

  /// Files that must not be overwritten in this workspace. Defaults to
  /// BrainiacPlus's own locked files; when the agent is scoped to a *user*
  /// project, the caller passes an empty set so the project's own main.dart
  /// and pubspec are editable.
  final Set<String> lockedFiles;

  /// The declared mandate for this run: where it may write and which
  /// capabilities it may use. Checked before every call, here rather than in
  /// the runner, because this executor is the single funnel every tool passes
  /// through — inline chat, background queue and team subtasks alike.
  ///
  /// Null means unrestricted, which is what the app itself has always been:
  /// callers opt into a perimeter rather than having one imposed on paths
  /// that never had it.
  final ExecutionPolicy? policy;

  /// Le cartelle allegate alla conversazione (altri progetti, cartelle del
  /// PC), rilette a ogni chiamata: si allegano e si tolgono a metà chat.
  /// Solo lettura (`read_file`, `list_dir`, `grep` con `@nome/…`); ogni
  /// scrittura che le nomina è rifiutata. Null fuori dalla chat.
  final List<AttachedRoot> Function()? attachedRoots;

  /// Calls refused by [policy], in order. Kept so a run can report that it
  /// was fenced in rather than merely unproductive.
  final List<String> policyRefusals = [];

  /// Every command this run executed, with its outcome. Recorded here, at
  /// the one place commands pass through, because a required QA gate is met
  /// by what actually ran — not by the model saying it ran it.
  final List<ExecutedCommand> executedCommands = [];

  /// Fetches URLs for the `fetch` tool; null disables internet access.
  final UrlFetcher? _fetch;

  /// Runs web searches for the `search` tool; null disables search.
  final WebSearcher? _search;

  /// Probes machine state for the `status` tool; null disables it.
  final StatusProbe? _status;

  /// Plan mode: file writes and commands are simulated, not applied — the
  /// executor reports what it *would* do so the assistant can propose changes
  /// without touching the project. Reads/fetches/searches stay live.
  final bool readOnly;

  /// Budget for one `verify` pass. Separate from [commandTimeout]: a cold
  /// `flutter test` compiles first and legitimately outlives a normal
  /// one-shot command.
  final Duration verifyTimeout;

  /// Configured MCP servers, when any. Null (the default) means the agent has
  /// only its built-in tools — exactly today's behavior.
  final McpRegistry? mcpRegistry;

  /// Asks the user to approve one call to an *untrusted* MCP server.
  ///
  /// Null means nobody is watching — a background run — and untrusted calls
  /// are refused instead of hanging on a prompt no one will answer. Trusted
  /// servers never reach this.
  final McpConfirmation? confirmMcpCall;

  /// Chi risponde alle domande di `ask`. Null in background: nessuno
  /// aspetterebbe la card.
  final AskPerson? askPerson;
  var _askCount = 0;

  /// Un compito dell'ufficio (O2, piano 2026-11-13): senza [askPerson],
  /// `ask` non risponde «decidi tu» ma tiene la richiesta in [pendingAsk],
  /// e il runner chiude il segmento lì. Falso: il background di sempre.
  final bool suspendOnAsk;
  InteractionRequest? _pendingAsk;

  /// Le domande che questo segmento ha consegnato alla persona; null finché
  /// nessun `ask` l'ha fermato. Riparte da null a ogni [beginRun].
  InteractionRequest? get pendingAsk => _pendingAsk;

  /// Where `mcp_script` runs its Python (spec 2026-11-03). Null — the
  /// default, and every run whose profile leaves the switch off — means the
  /// tool is not offered, and a call to it says so.
  final ScriptSandbox? scriptSandbox;

  /// What `mcp_search` found in this runner, which the chat sends from the
  /// next call on. Null: no server is on demand, and the tool is not
  /// offered.
  final McpToolLoadout? toolLoadout;

  /// Chi salva le automazioni create dal tool `schedule`. Null = qui non se
  /// ne creano (run in background), e il tool lo dice invece di fallire.
  final ScheduleWriter? scheduleWriter;

  /// I tre collaboratori del tool `projects`. Null = run non presidiata:
  /// il tool rifiuta e lo dice, come per schedule e MCP non fidato.
  final ProjectLister? listProjects;
  final ProjectOpener? openProject;
  final ProjectCreator? createProject;

  /// Chi mette in coda l'agente che costruisce un progetto appena creato —
  /// stesso AgentTaskDispatcher delle automazioni-prompt. Null = niente
  /// costruzione automatica: il tool crea comunque lo scheletro.
  final AgentTaskDispatcher? dispatchBuildAgent;

  /// I thread del progetto della chat, per lo strumento `threads` del
  /// coordinatore (spec 2026-12-02). Null = run non presidiata o chat senza
  /// progetto: lo strumento rifiuta e lo dice.
  final ThreadsDesk? threadsDesk;

  /// La stanza di Workspace V.3D, per lo strumento `workspace3d`. Null
  /// dove la stanza non c'è o la run non è la chat: lo strumento rifiuta.
  final RoomDesk? roomDesk;

  /// Motore e modello della run, scritti sulle proposte per la stanza.
  final String roomModelLabel;

  /// Il WhatsApp personale, per lo strumento `whatsapp`. Null fuori dalla
  /// chat del PC o con un motore cloud: lo strumento rifiuta.
  final WhatsappToolHost? whatsapp;

  /// I profili Instagram della persona, per lo strumento `instagram`. Null
  /// fuori dalla chat del PC o senza un profilo collegato: lo strumento
  /// rifiuta.
  final InstagramToolHost? instagram;

  /// Gli strumenti SEO sul computer, per lo strumento `seo`. Null fuori
  /// dalla chat del PC o senza uno strumento installato: lo strumento
  /// rifiuta.
  final SeoToolHost? seo;

  /// Le mani del Core per lo strumento `computer`. Null fuori dalla chat
  /// del PC o con «Controllo del PC» spento: lo strumento rifiuta.
  final ComputerToolHost? computer;

  /// Il motore locale delle immagini, per lo strumento `generate`. Null
  /// senza ComfyUI come motore: lo strumento rifiuta.
  final GenerateMedia? generateMedia;

  /// Le immagini dal web, per lo strumento `images`. Null: lo strumento
  /// rifiuta, e le pagine scritte non si controllano.
  final ImagesDesk? images;

  /// Lo stop della run in corso, messo dal runner: ferma anche una
  /// generazione, che dura minuti.
  CancellationSignal? runSignal;

  /// I due collaboratori del tool `package`. Vanno insieme: senza attore
  /// non si chiede nemmeno la conferma — chiedere a un umano il permesso di
  /// fare una cosa che l'app non può fare è peggio che inutile.
  final PackageActor? packageActor;
  final ConfirmPackageAction? confirmPackage;

  /// I due collaboratori del tool `apps`. Null = run non presidiata: il
  /// tool rifiuta e lo dice, come per projects e package.
  final CraftAppLister? listCraftApps;
  final CraftAppLauncher? launchCraftApp;

  /// Il catalogo delle app adesso: quello unito al Launcher (AppImage e app
  /// della comunità comprese). Null = le dodici scritte qui. Letto a ogni
  /// chiamata, dopo `list`, che rilegge il Launcher.
  final List<CraftApp> Function()? craftCatalogue;

  /// `apps link|unlink`: solo con qualcuno davanti, come `open`.
  final CraftLinker? linkCraftApp;

  /// Quali strumenti Craft porta la run: `apps tools` vi carica un'app.
  /// Null = run non presidiata, dove non si carica niente.
  final CraftToolScope? craftTools;

  /// Gli strumenti che ogni server della suite offre adesso, per id
  /// dell'app: vuoto o assente = server spento o non connesso.
  final Map<String, List<String>> Function()? craftServerTools;

  /// Whether this run may call the MCP server [server]: false for a Craft
  /// app outside the run's scope (CraftToolScope.includesServer). Checked
  /// at every call, a script's included: the scope is not only what is
  /// sent. Null: every server.
  final bool Function(String server)? mcpServerAllowed;

  /// Second opinion on `run` commands (the local decision engine). Null =
  /// no check, exactly the behavior before it existed.
  final RiskyCommandCheck? assessRisk;

  /// Who answers when [assessRisk] flags a command. Null = nobody is
  /// watching (background run): a flagged command is refused, not run.
  final ConfirmRiskyCommand? confirmRiskyCommand;

  /// Where the run says what it wrote: every file `write_file` or
  /// `edit_file` changed, every folder a `run` command ran in (it may have
  /// written there). The code map and the code graph read the project
  /// again from it. Null = nobody to tell (tests). Plan mode writes
  /// nothing, and says nothing.
  final SourceChanges? sourceChanges;

  /// Who counts the calls (the Prometheus metrics). Null = nobody. Called
  /// inside a `try`: a broken observer never changes a result. The QA
  /// gate's refusals and the runner's «Not run again» never reach
  /// [execute], so they are not counted here.
  final ToolObserver? toolObserver;

  /// The project's code map (F7 spec §3). Null = no `code_map` here: the
  /// sandbox has nothing to map (D16), and a run built without it.
  final CodeMapTool? codeMap;

  /// The API notes (F7 spec §4.4): a red verify carries the API of the
  /// types its errors name. Null = the `api` switch is off, and verify
  /// says exactly what it said before.
  final TypeApiNotes? typeApi;

  /// The run works in the sandbox, not in a project: `propose_update` has
  /// no project panel to land in and refuses.
  final bool sandbox;

  /// The run under way's use of [codeMap], from [beginRun] to [endRun]:
  /// this executor outlives a run (the chat reuses it), its session must
  /// not.
  CodeMapSession? _codeMapSession;

  /// Le richieste già rifiutate in questa run: un modello che ripropone la
  /// stessa chiamata dopo un «no» sta lavando un rifiuto.
  final Set<String> _declinedPackages = {};

  /// Il telefono bersaglio **adesso**: riletto a ogni chiamata, perché la
  /// persona può cambiare il selettore a metà run senza ricostruire niente.
  final PhoneTarget? Function()? phoneTarget;

  /// Il browser della run (spec 2026-11-18): si apre alla prima chiamata.
  /// Null = lo strumento non c'è (il background, i test): rifiuta e lo dice.
  final BrowserSession? browser;

  /// Quanto può essere lunga una `read` del browser (spec 2026-11-21 lettura
  /// compatta §7.3): lo spazio che il runner di questa run dà a un risultato
  /// da solo nel turno, al massimo [kBrowserMaxChars].
  final int browserReadChars;

  /// Le due scritture del tool `github` (spec 2026-11-05 §4.3). Null = il
  /// tool non c'è in questa run (il background, i test): rifiuta e lo dice.
  final GhPublisher? ghPublisher;

  /// Chi è `gh` adesso, per la conferma e per `status`. Null = non si sa.
  final Future<GhAuth> Function()? ghAuth;

  /// Il catalogo delle skill di questa run, riletto a ogni chiamata. Null =
  /// nessuna skill.
  final List<SkillEntry> Function()? skills;

  /// Chi legge il corpo dei prompt MCP. Null = i prompt non si caricano.
  final SkillLoader? loadSkill;

  /// Tetto del corpo di una skill restituito al modello.
  static const maxSkillChars = 6000;

  AgentToolExecutor({
    required this.workspaceRoot,
    required CommandRunner runCommand,
    TimedCommandRunner? timedRunCommand,
    UrlFetcher? fetchUrl,
    WebSearcher? webSearch,
    StatusProbe? statusProbe,
    this.readOnly = false,
    this.commandTimeout = const Duration(seconds: 120),
    this.verifyTimeout = const Duration(minutes: 5),
    this.lockedFiles = defaultLockedFiles,
    this.mcpRegistry,
    this.confirmMcpCall,
    this.scriptSandbox,
    this.toolLoadout,
    this.scheduleWriter,
    this.listProjects,
    this.openProject,
    this.createProject,
    this.dispatchBuildAgent,
    this.threadsDesk,
    this.roomDesk,
    this.roomModelLabel = '',
    this.whatsapp,
    this.instagram,
    this.seo,
    this.computer,
    this.generateMedia,
    this.images,
    this.packageActor,
    this.confirmPackage,
    this.listCraftApps,
    this.launchCraftApp,
    this.craftCatalogue,
    this.linkCraftApp,
    this.craftTools,
    this.craftServerTools,
    this.mcpServerAllowed,
    this.assessRisk,
    this.confirmRiskyCommand,
    this.askPerson,
    this.suspendOnAsk = false,
    this.policy,
    this.attachedRoots,
    this.sourceChanges,
    this.toolObserver,
    this.codeMap,
    this.typeApi,
    this.phoneTarget,
    this.browser,
    this.browserReadChars = kBrowserMaxChars,
    this.ghPublisher,
    this.ghAuth,
    this.skills,
    this.loadSkill,
    this.sandbox = false,
    String? Function()? homeDir,
  }) : _homeDir = homeDir ?? (() => appHomeDir()),
       _run = runCommand,
       _timedRun = timedRunCommand,
       _fetch = fetchUrl,
       _search = webSearch,
       _status = statusProbe;

  /// Where the gateway's secrets live: the app home ([appHomeDir], `$HOME`
  /// unless a test isolates it; injectable too), read at each call, so an
  /// executor made before the home is set still asks the current one.
  final String? Function() _homeDir;

  /// Cap on fetched body size fed back to the model.
  static const _maxFetchChars = 8000;

  /// Proposals of the agent that may wait for one field (one skill) before
  /// `propose_update` refuses more: the user reviews them, one by one.
  static const maxPendingProposals = 5;

  /// What `propose_update field=identity` answers to a content that is not the
  /// whole `identity.json`: a fragment would be merged by guesswork.
  static const identityNotUsable =
      'identity must be the complete identity.json object';

  /// What `propose_update` answers to a logo, as a field or inside an
  /// identity: the logo is files the user picks in the Identità panel, which
  /// a proposal cannot bring ([ContextFieldStore.changesLogo]).
  static const logoNotProposed =
      'The logo is not proposed: the user picks it in the Identità panel. '
      'An identity proposal keeps the current logo.';

  /// How much of an MCP call's arguments a plan-mode preview repeats: enough
  /// to say what it would do, not a whole file the model meant to write.
  static const _planArgumentsLimit = 300;

  /// BrainiacPlus's own protected files. Mirrors the locked-files list in the
  /// project contract.
  static const defaultLockedFiles = <String>{
    'pubspec.yaml',
    'pubspec.lock',
    'lib/main.dart',
    'go_backend/.env',
    'android/app/build.gradle.kts',
  };

  /// `done` chiude sempre; `projects open` pure — il runner è costruito
  /// sulla cartella attiva, quindi il cambio vale solo dal prossimo turno,
  /// e un open non terminale sarebbe un agente convinto di aver cambiato
  /// stanza mentre è ancora nella vecchia. Passando di qui, l'open con
  /// modifiche non verificate viene fermato dallo stesso gate QA di done.
  static bool isTerminal(AgentToolCall call) =>
      call.tool == ToolType.done ||
      // lowercase come nel dispatch: un modello che scrive «Open» eseguiva
      // il cambio ma sfuggiva al gate e non chiudeva il turno.
      (call.tool == ToolType.projects &&
          call.action?.trim().toLowerCase() == 'open');

  /// The run whose operations `ToolActivity` shows.
  int? _activityScope;

  /// A run (a segment of it) begins: a fresh [CodeMapSession] when there
  /// is a [codeMap]. [briefShown] is the map in the run's context, if any.
  void beginRun({String? briefShown}) {
    _activityScope = InferenceScope.current?.id;
    _pendingAsk = null;
    _codeMapSession?.close();
    _codeMapSession = codeMap?.session(briefShown: briefShown);
  }

  /// The run is over, however it ended: the session lets the scan go.
  void endRun() {
    ToolActivity.instance.closeRun(_activityScope);
    _codeMapSession?.close();
    _codeMapSession = null;
  }

  /// The runner's step: what the code map's repeat memo counts in.
  void beginStep(int step) => _codeMapSession?.step = step;

  /// The model's context starts again at [step]: maps given before it are
  /// no longer above.
  void forgetCodeMapBefore(int step) => _codeMapSession?.forgetBefore(step);

  /// A map answered at [step] reached the model cut: it is not above whole.
  void forgetCodeMapAt(int step) => _codeMapSession?.forgetStep(step);

  Future<ToolResult> execute(AgentToolCall call) => _execute(call);

  /// [execute], with the ceiling of an MCP result: a direct call's result
  /// goes to the model and keeps the registry's cut; a call from a script
  /// goes to the script, which is where a big result belongs.
  Future<ToolResult> _execute(AgentToolCall call, {int? mcpOutputLimit}) async {
    final result = _hideGatewaySecrets(
      await _executeRaw(call, mcpOutputLimit: mcpOutputLimit),
    );
    if (call.tool == ToolType.run && !readOnly) {
      AgentCommandFeed.instance.tell(
        AgentCommand(
          root: workspaceRoot,
          command: call.command ?? '',
          output: result.output,
          ok: result.ok,
        ),
      );
    }
    return result;
  }

  /// Whatever path built [r] (refusals, crashes, tools), no gateway token
  /// reaches the model.
  ToolResult _hideGatewaySecrets(ToolResult r) {
    // The age key of the encrypted .env copy goes the same way (spec
    // 2026-11-23-env-github, §6.8), whatever path reached it.
    final clean = hideAgeSecretKeys(
      scrubGatewaySecrets(r.output, known: _gatewaySecrets()),
    );
    if (clean == r.output) return r;
    return ToolResult(call: r.call, ok: r.ok, output: clean);
  }

  Future<ToolResult> _executeRaw(
    AgentToolCall call, {
    int? mcpOutputLimit,
  }) async {
    // Una lettura o una scrittura fra due mappe chiude la serie (§3.6).
    _codeMapSession?.observe(call.tool);
    final clock = Stopwatch()..start();
    final verdict = policy?.check(
      call,
      workspaceRoot: workspaceRoot,
      sandbox: sandbox,
    );
    if (verdict != null && !verdict.allowed) {
      policyRefusals.add(verdict.reason!);
      _observe(call.tool, ok: false, refused: true, clock: clock);
      // Refused as a failed tool result, not an exception: the model reads
      // the reason and can pick a different move, which is the difference
      // between a boundary and a wall.
      return ToolResult(
        call: call,
        ok: false,
        output: 'Rifiutato dal perimetro della run: ${verdict.reason}',
      );
    }

    // Un progetto in prova di una versione vecchia non si scrive: vale per
    // ogni agente, perché tutti passano da qui (spec 2026-11-10 §6.6).
    final trial = timeTravelRefusal(workspaceRoot, call);
    if (trial != null) {
      policyRefusals.add(trial);
      _observe(call.tool, ok: false, refused: true, clock: clock);
      return ToolResult(call: call, ok: false, output: trial);
    }

    // Uno strumento che lancia (una cartella senza permessi, un file che
    // sparisce a metà) è un passo fallito che il modello legge, non una run
    // morta: prima l'eccezione risaliva fino alla chat e buttava via tutto.
    final ToolResult result;
    try {
      result = _hideCloudKeys(
        await _dispatch(call, mcpOutputLimit: mcpOutputLimit),
      );
    } catch (e) {
      _observe(call.tool, ok: false, refused: false, clock: clock);
      return ToolResult(
        call: call,
        ok: false,
        output: _cloudKeys.scrub('tool crashed: $e'),
      );
    }
    if (call.tool == ToolType.run || call.tool == ToolType.verify) {
      final command = call.command ?? call.path ?? call.tool.name;
      executedCommands.add((command: command, ok: result.ok));
    }
    _observe(call.tool, ok: result.ok, refused: false, clock: clock);
    return result;
  }

  /// Il testo di uno strumento che esegue o legge, col segreto nascosto
  /// prima che torni al modello e alla chat: la stessa regola del diario
  /// (`scrubSecrets`, vault_privacy). [commandShapes] per l'output di un
  /// comando, che può ristampare una riga di comando con `-p X`. L'esito e
  /// la chiamata restano com'erano.
  ToolResult _redacted(ToolResult r, {bool commandShapes = false}) {
    // The age key first: it keeps its own words, not the diary's placeholder.
    final clean = scrubSecrets(
      hideAgeSecretKeys(r.output),
      commandShapes: commandShapes,
    );
    if (clean == r.output) return r;
    return ToolResult(call: r.call, ok: r.ok, output: clean);
  }

  /// Every result without the values of the cloud engines' keys: whatever
  /// the tool, a file, a command, an MCP server.
  ToolResult _hideCloudKeys(ToolResult r) {
    final clean = scrubGatewaySecrets(
      _cloudKeys.scrub(r.output),
      known: _gatewaySecrets(),
    );
    if (clean == r.output) return r;
    return ToolResult(call: r.call, ok: r.ok, output: clean);
  }

  /// The secret values to hide: the Claude Desktop and Claude Code bridge
  /// tokens (the social tokens come with part B) and the BrainiacPlus GitHub
  /// App's user token (also hidden by shape, `ghu_…`). Unreadable, missing
  /// or not a plain small file: none. Read through [readGatewayTokenFile]
  /// (no link, no FIFO, 4 KiB at most) and kept per (path, mtime, size), so
  /// the two calls for every tool result cost two `stat`s, not two reads.
  List<String> _gatewaySecrets() {
    final home = _homeDir();
    if (home == null || home.isEmpty) return const [];
    final found = <String>[];
    for (final path in gatewayBridgeTokenPaths(home)) {
      final v = _tokenFileValue(path);
      if (v != null) found.add(v);
    }
    final github = GithubAppTokenStore(home).read()?.token;
    if (github != null && github.length >= _minGatewaySecretLength) {
      found.add(github);
    }
    return found;
  }

  /// What [path] says, trimmed; null when it is no token. A value shorter
  /// than [_minGatewaySecretLength] is not hidden: a letter would garble
  /// every output (as for the cloud keys, 8).
  String? _tokenFileValue(String path) {
    try {
      if (FileSystemEntity.typeSync(path, followLinks: false) !=
          FileSystemEntityType.file) {
        _tokenFileCache.remove(path);
        return null;
      }
      final stat = File(path).statSync();
      final cached = _tokenFileCache[path];
      if (cached != null &&
          cached.modified == stat.modified &&
          cached.size == stat.size) {
        return cached.value;
      }
      final text = readGatewayTokenFile(path)?.trim();
      final value = text == null || text.length < _minGatewaySecretLength
          ? null
          : text;
      _tokenFileCache[path] = (
        modified: stat.modified,
        size: stat.size,
        value: value,
      );
      return value;
    } catch (_) {
      return null;
    }
  }

  static const _minGatewaySecretLength = 8;

  final Map<String, ({DateTime modified, int size, String? value})>
  _tokenFileCache = {};

  /// The refusal of a path in one of the app's secret folders, or null.
  /// [resolveLinks] false takes [path] as already physical.
  ToolResult? _secretDenied(
    AgentToolCall call,
    String path, {
    bool resolveLinks = true,
  }) {
    final why = appSecretRefusal(
      path,
      resolveLinks: resolveLinks,
      home: _homeDir(),
    );
    return why == null ? null : ToolResult(call: call, ok: false, output: why);
  }

  /// Whether [call] reads or writes a `.env` (by its file name).
  static bool _isDotenvCall(AgentToolCall call) =>
      isDotenvFileName(p.basename((call.path ?? '').trim()));

  /// [text] about to be written into the `.env` [target]: the placeholders
  /// the agent copied become the real values again (§6.4).
  String _restoredForEnv(File target, String text) {
    final current = target.existsSync()
        ? ProjectEnvFile.parse(target.readAsStringSync())
        : ProjectEnvFile.empty;
    // The scrubber numbered a doubled name after the root .env (cks-1).
    return restoreEnvPlaceholders(
      text,
      current,
      numberedFrom: readProjectEnvSync(workspaceRoot),
    );
  }

  /// What the model is told when a key it wrote stays a placeholder: the
  /// value is not in that file, and it never comes from another.
  static String _placeholderNote(String written) {
    final names = hiddenNamesIn(written);
    if (names.isEmpty) return '';
    return '\nNota: ${[for (final n in names) '$n resta «${hiddenValue(n)}»'].join(', ')}: '
        'le chiavi cloud non passano dal modello, la persona la scrive a mano.';
  }

  /// One report per call to [toolObserver], guarded: counting must never
  /// change what the model reads back.
  void _observe(
    ToolType tool, {
    required bool ok,
    required bool refused,
    required Stopwatch clock,
  }) {
    final observer = toolObserver;
    if (observer == null) return;
    try {
      observer(tool, ok: ok, refused: refused, elapsed: clock.elapsed);
    } catch (_) {}
  }

  Future<ToolResult> _dispatch(
    AgentToolCall call, {
    int? mcpOutputLimit,
  }) async {
    switch (call.tool) {
      case ToolType.writeFile:
        return _writeFile(call);
      case ToolType.editFile:
        return _editFile(call);
      case ToolType.readFile when _attachedTarget(call) != null:
        return _redacted(_readAttached(call, _attachedTarget(call)!));
      case ToolType.grep when _attachedTarget(call) != null:
        return _grepAttached(call, _attachedTarget(call)!);
      case ToolType.listDir when _attachedTarget(call) != null:
        return _listAttached(call, _attachedTarget(call)!);
      case ToolType.readFile:
        // Un .env si legge com'è, nomi compresi (decisione del 2026-11-21):
        // il filtro generico ne toglieva anche il nome, e riscriverlo lo
        // distruggeva. Le chiavi dei motori cloud le nasconde
        // [_hideCloudKeys] in [_execute].
        if (_isDotenvCall(call)) return _readFile(call);
        return _redacted(await _readFile(call));
      case ToolType.grep:
        return _grep(call);
      case ToolType.listDir:
        return _listDir(call);
      case ToolType.codeMap:
        return _codeMap(call);
      case ToolType.run:
        return _redacted(await _runCommand(call), commandShapes: true);
      case ToolType.fetch:
        return _fetchUrl(call);
      case ToolType.search:
        return _webSearch(call);
      case ToolType.status:
        return _systemStatus(call);
      case ToolType.verify:
        return verify(call);
      case ToolType.remember:
        return _remember(call);
      case ToolType.proposeUpdate:
        return _proposeUpdate(call);
      case ToolType.schedule:
        return _schedule(call);
      case ToolType.projects:
        return _projects(call);
      case ToolType.package:
        return _package(call);
      case ToolType.apps:
        return _apps(call);
      case ToolType.ask:
        return _ask(call);
      case ToolType.skill:
        return _skill(call);
      case ToolType.phone:
        return _phone(call);
      case ToolType.github:
        return _github(call);
      case ToolType.threads:
        return _threads(call);
      case ToolType.room:
        return _room(call);
      case ToolType.whatsapp:
        return _whatsapp(call);
      case ToolType.instagram:
        return _instagram(call);
      case ToolType.seo:
        return _seo(call);
      case ToolType.computer:
        return _computer(call);
      case ToolType.generate:
        return _generate(call);
      case ToolType.images:
        return _images(call);
      case ToolType.browser:
        // Plan mode: cliccare o scrivere cambia la pagina, quindi si dice
        // cosa si farebbe, senza farlo. Leggere e aprire restano vivi.
        if (readOnly &&
            kBrowserWriteActions.contains(call.action?.trim().toLowerCase())) {
          return ToolResult(
            call: call,
            ok: true,
            output:
                'PLAN: would ${call.action} on the page — not run in plan '
                'mode, so there is no result.',
          );
        }
        return runBrowserTool(call, browser, maxChars: browserReadChars);
      case ToolType.done:
        return ToolResult(
          call: call,
          ok: true,
          output: call.summary ?? 'Done.',
        );
      case ToolType.mcp:
        return _mcpCall(call, outputLimit: mcpOutputLimit);
      case ToolType.mcpScript:
        return _mcpScript(call);
      case ToolType.mcpSearch:
        return _mcpSearch(call);
      case ToolType.unknown:
        return ToolResult(call: call, ok: false, output: 'Unknown tool.');
    }
  }

  /// Carica una skill del catalogo: il file del progetto senza frontmatter,
  /// o il prompt di un server con i suoi argomenti. Rifiuta le skill che si
  /// usano solo su richiesta della persona.
  Future<ToolResult> _skill(AgentToolCall call) async {
    ToolResult fail(String why) =>
        ToolResult(call: call, ok: false, output: why);
    final name = (call.skillName ?? call.taskName ?? '').trim();
    final entries = skills?.call() ?? const <SkillEntry>[];
    final entry =
        entries.where((e) => e.name == name).firstOrNull ??
        entries
            .where((e) => e.name.toLowerCase() == name.toLowerCase())
            .firstOrNull;
    if (entry == null) {
      final names = entries.take(10).map((e) => e.name).join(', ');
      return fail(
        'Skill sconosciuta: $name. Disponibili: '
        '${names.isEmpty ? 'nessuna' : names}.',
      );
    }
    if (entry.userOnly) {
      return fail(
        'Refused: ${entry.name} si usa solo su richiesta della persona.',
      );
    }
    String body;
    if (entry.skill case final skill?) {
      body = skill.body.trim();
    } else {
      final server = entry.server ?? '';
      // A prompt comes from an MCP server: the run must be allowed to reach
      // that server at all, as for its tools.
      final tools = policy?.allowedTools;
      if (tools != null && !tools.contains(ToolType.mcp)) {
        return fail(
          'Refused: ${entry.name} viene da un server MCP, che questa run non '
          'può usare.',
        );
      }
      if (mcpServerAllowed?.call(server) == false) {
        return fail(
          'Refused: l\'app $server non è collegata al progetto. '
          'Caricala prima con apps tools.',
        );
      }
      final args = _skillArguments(call.skillArgsJson);
      final missing = [
        for (final a in entry.prompt?.requiredArguments ?? const <String>[])
          if ((args[a] ?? '').trim().isEmpty) a,
      ];
      if (missing.isNotEmpty) {
        return fail('Mancano gli argomenti: ${missing.join(', ')}.');
      }
      final loader = loadSkill;
      if (loader == null) {
        return fail('Il server ${entry.server} non è collegato.');
      }
      // Arguments the model wrote go to the server: an untrusted one gets
      // them only with the person's yes, as a tool call would (without
      // arguments nothing of the run leaves).
      final trusted =
          mcpRegistry?.isTrusted(mcpToolName(server, entry.prompt!.name)) ??
          false;
      if (args.isNotEmpty && !trusted) {
        final confirm = confirmMcpCall;
        if (confirm == null) {
          return fail(
            'Refused: the MCP server "$server" is not marked trusted, and '
            'this run is unattended. Call the skill without arguments, or '
            'mark the server trusted in Settings.',
          );
        }
        final approved = await confirm(
          server,
          'prompt ${entry.prompt!.name}',
          jsonEncode(args),
        );
        if (!approved) {
          return fail('The user declined this call to "$server".');
        }
      }
      try {
        body = (await loader(entry, args)).trim();
      } on McpException catch (e) {
        return fail(e.message);
      } catch (e) {
        return fail('Skill ${entry.name} non caricata: $e');
      }
    }
    if (body.length > maxSkillChars) {
      body = '${body.substring(0, maxSkillChars)}\n…[troncata]';
    }
    return ToolResult(
      call: call,
      ok: true,
      output: 'SKILL ${entry.name}:\n$body',
    );
  }

  static Map<String, String> _skillArguments(String? raw) {
    if (raw == null) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      return {
        for (final e in decoded.entries)
          if (e.value != null) '${e.key}': '${e.value}',
      };
    } catch (_) {
      return const {};
    }
  }

  /// Lavora sul telefono bersaglio: info, elenco, lettura e scrittura di
  /// file nella cartella privata dell'app. Il PC filtra i percorsi prima di
  /// mandarli (il telefono li ricontrolla): un'iniezione in una pagina web
  /// non deve poter chiedere `../` a un dispositivo.
  /// `github`: status, publish, push (spec 2026-11-05 §4.3–4.7). Le
  /// scritture partono solo col sì della persona, che vede account, repo,
  /// visibilità, branch e commit in uscita.
  Future<ToolResult> _github(AgentToolCall call) async {
    ToolResult fail(String message) =>
        ToolResult(call: call, ok: false, output: message);
    final publisher = ghPublisher;
    if (publisher == null || sandbox) {
      return fail(
        'github is not available in this run: say what is ready to publish '
        'and leave it to the person.',
      );
    }
    final action = call.action?.trim().toLowerCase() ?? '';
    if (!const {'status', 'publish', 'push'}.contains(action)) {
      return fail('github: action must be status, publish or push.');
    }
    final root = Directory(workspaceRoot).absolute.path;
    GhAuth? auth;
    try {
      auth = await ghAuth?.call();
    } catch (_) {
      auth = null;
    }
    final login = auth?.activeLogin;

    if (action == 'status') {
      final repo = await readProjectRepo(root, publisher.git);
      final facts = await publisher.inspect(root, first: !repo.hasOrigin);
      final lines = <String>[
        auth == null
            ? 'Account: non si sa.'
            : !auth.installed
            ? 'gh non è installato.'
            : login == null
            ? 'gh non è collegato: la persona esegue `gh auth login`.'
            : 'Account: $login.',
        repo.repo != null
            ? 'Repo: ${repo.repo}.'
            : repo.hasOrigin
            ? 'Remote origin non su GitHub.'
            : repo.isGitRoot
            ? 'Nessun remote origin: action "publish" per crearlo.'
            : 'Non è la radice di un repository git.',
        if (facts.refusal == null) ...[
          'Branch: ${facts.branch}.',
          repo.hasOrigin
              ? 'Commit da pushare: ${facts.commits.length}.'
              : 'Commit: ${facts.commits.length}.',
        ],
      ];
      return ToolResult(call: call, ok: true, output: lines.join('\n'));
    }

    if (auth != null && !auth.installed) {
      return fail('gh non è installato su questa macchina: non si pubblica.');
    }
    if (action == 'publish' && auth == null) {
      return fail('Stato di gh non letto (timeout o rete): riprova più tardi.');
    }
    if (action == 'publish' && login == null) {
      return fail(
        'GitHub non è collegato: la persona esegue `gh auth login` nel '
        'terminale. Non chiedere token né URL.',
      );
    }

    final first = action == 'publish';
    final facts = await publisher.inspect(root, first: first);
    final name = (call.taskName ?? '').trim();
    final public = call.visibility?.trim().toLowerCase() == 'public';
    final refusal = first
        ? await publisher.publishRefusal(root, name, facts)
        : publisher.pushRefusal(facts);
    if (refusal != null) return fail(refusal);

    final count = facts.commits.length;
    final commits = count == 1 ? '1 commit' : '$count commit';
    final reason = describeOutgoing(
      facts,
      first: first,
      login: login,
      newName: name,
      public: public,
    );
    final command = first
        ? 'gh repo create $name ${public ? '--public' : '--private'} '
              '--source . --remote origin --push'
        : 'git push -u origin ${facts.branch}';

    if (readOnly) {
      return ToolResult(call: call, ok: true, output: 'PLAN: would $reason');
    }
    final confirm = confirmRiskyCommand;
    if (confirm == null) {
      return fail(
        'Not done: publishing needs a person to confirm it, and nobody can '
        'here. Say what is ready to publish instead.',
      );
    }
    if (!await confirm(command, reason)) {
      return fail(
        'The user declined: $reason Do not retry it; say what is ready and '
        'leave it to them.',
      );
    }
    // Review of 7a8aa9c6, P3: the card waited, and gh and git push send
    // HEAD as it is when they run. A commit made meanwhile (another run,
    // the terminal) would leave unchecked and uncounted: read again, and go
    // only with what the person confirmed.
    final again = await publisher.inspect(root, first: first);
    if (again.refusal != null ||
        again.branch != facts.branch ||
        again.commits.map((c) => c.sha).join(' ') !=
            facts.commits.map((c) => c.sha).join(' ')) {
      return fail(
        'Il progetto è cambiato mentre la persona decideva (un commit o un '
        'branch nuovo): non è partito niente. Rileggi lo stato e chiedi di '
        'nuovo.',
      );
    }
    if (first) {
      final late = await publisher.publishRefusal(root, name, again);
      if (late != null) return fail(late);
    }
    final ProcessRunResult result;
    try {
      result = first
          ? await publisher.publish(root, name, private: !public)
          : await publisher.push(root, facts.branch);
    } catch (e) {
      return fail('github $action failed: $e');
    }
    if (!result.ok) {
      return fail(
        'github $action failed (exit ${result.exitCode}): '
        '${_firstLine(result.stderr)}',
      );
    }
    final after = await readProjectRepo(root, publisher.git);
    return ToolResult(
      call: call,
      ok: true,
      output: first
          ? 'Pubblicato: ${after.repo ?? name} (${public ? 'pubblico' : 'privato'}), '
                'branch ${facts.branch}, $commits.'
          : 'Push fatto: ${after.repo ?? 'origin'}, branch ${facts.branch}, '
                '$commits.',
    );
  }

  /// La prima riga non vuota di [text], al massimo 200 caratteri: mai
  /// l'output intero, che può portare un URL con credenziali.
  static String _firstLine(String text) {
    final line = text
        .split('\n')
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty, orElse: () => '');
    final clean = line.replaceAll(RegExp(r'https://[^@\s]+@'), 'https://');
    return clean.length > 200 ? clean.substring(0, 200) : clean;
  }

  Future<ToolResult> _phone(AgentToolCall call) async {
    ToolResult fail(String why) =>
        ToolResult(call: call, ok: false, output: why);
    final target = phoneTarget?.call();
    if (target == null) {
      return fail(
        'Il telefono non è il bersaglio: la persona deve sceglierlo nel '
        'selettore del dispositivo (PC · telefono) e avere il telefono '
        'collegato. Gli altri strumenti agiscono sul PC.',
      );
    }
    final action = call.action?.trim().toLowerCase() ?? '';
    final path = call.path?.trim() ?? '';
    final bad =
        path.startsWith('/') ||
        path.contains('\\') ||
        path.contains('\u0000') ||
        path.split('/').contains('..');
    try {
      switch (action) {
        case 'info':
          final r = await target.call('phone.info', const {});
          return ToolResult(
            call: call,
            ok: true,
            output:
                'Telefono ${r['name'] ?? target.name} (${r['platform']}, '
                '${r['osVersion']}): lavori nella ${r['workspace']}, '
                '${r['files'] ?? 0} file.',
          );
        case 'list':
          if (bad) return fail('Percorso non valido: dev\'essere relativo.');
          final r = await target.call('phone.list', {'path': path});
          final entries = (r['entries'] as List?) ?? const [];
          if (entries.isEmpty) {
            return ToolResult(call: call, ok: true, output: 'Cartella vuota.');
          }
          final lines = [
            for (final e in entries)
              if (e is Map)
                e['type'] == 'dir'
                    ? '${e['name']}/'
                    : '${e['name']} (${e['size'] ?? 0} B)',
          ];
          return ToolResult(
            call: call,
            ok: true,
            output:
                '${lines.join('\n')}'
                '${r['truncated'] == true ? '\n… altri file non mostrati (elenco troncato)' : ''}',
          );
        case 'read':
          if (path.isEmpty || bad) {
            return fail('Serve un percorso relativo alla cartella dell\'app.');
          }
          final r = await target.call('phone.read', {'path': path});
          return ToolResult(
            call: call,
            ok: true,
            output:
                '${r['content'] ?? ''}'
                '${r['truncated'] == true ? '\n[contenuto troncato]' : ''}',
          );
        case 'write':
          if (path.isEmpty || bad) {
            return fail('Serve un percorso relativo alla cartella dell\'app.');
          }
          final content = call.content;
          if (content == null) return fail('Manca il contenuto da scrivere.');
          if (content.length > 200000) {
            return fail('Il file è troppo grande per il telefono.');
          }
          final r = await target.call('phone.write', {
            'path': path,
            'content': content,
          });
          return ToolResult(
            call: call,
            ok: true,
            output:
                'Scritti ${r['bytes'] ?? content.length} byte in '
                '${r['path'] ?? path} sul telefono.',
          );
        default:
          return fail('Azione sconosciuta: usa info, list, read o write.');
      }
    } on SessionRequestError catch (e) {
      return fail(e.reason);
    }
  }

  /// Installa un pacchetto o aggiorna gli elenchi, con conferma.
  Future<ToolResult> _package(AgentToolCall call) async {
    final action = call.action?.trim().toLowerCase() ?? '';

    // remove/upgrade: capacità che non diamo — un agente che disinstalla in
    // autonomia non ha ancora una ragione di esistere. Si rimanda dove il
    // permesso lo dà il sistema, clic per clic.
    if (action == 'remove' || action == 'upgrade') {
      return ToolResult(
        call: call,
        ok: false,
        output:
            'Removing/upgrading packages is not available to the agent. '
            'Ask the user to do it from the Packages screen.',
      );
    }

    final PackageIntent intent;
    switch (action) {
      case 'install':
        final name = call.taskName?.trim() ?? '';
        if (name.isEmpty) {
          return ToolResult(
            call: call,
            ok: false,
            output: 'Missing "name": say which package to install.',
          );
        }
        final source = call.source?.trim().toLowerCase() ?? 'apt';
        if (source != 'apt' && source != 'snap') {
          return ToolResult(
            call: call,
            ok: false,
            output: 'Unknown source «$source»: use "apt" or "snap".',
          );
        }
        intent = PackageIntent(
          action: PackageToolAction.install,
          package: name,
          source: source,
        );
      case 'update_lists':
        intent = const PackageIntent(action: PackageToolAction.updateLists);
      default:
        return ToolResult(
          call: call,
          ok: false,
          output:
              'Unknown package action «$action». Use "install" or '
              '"update_lists".',
        );
    }

    if (readOnly) {
      return ToolResult(
        call: call,
        ok: true,
        output: 'PLAN: ${intent.describe}',
      );
    }

    final actor = packageActor;
    final confirm = confirmPackage;
    if (actor == null || confirm == null) {
      // Prima dell'eventuale conferma: senza attore non si chiede niente.
      return ToolResult(
        call: call,
        ok: false,
        output:
            'Refused: package actions are only available in an interactive '
            'conversation, not in an unattended run.',
      );
    }

    if (_declinedPackages.contains(intent.signature)) {
      return ToolResult(
        call: call,
        ok: false,
        output:
            'Already declined in this run: ${intent.describe} '
            'Do not ask again.',
      );
    }

    // La frase confermata è intent.describe: la stessa da cui nasce
    // l'esecuzione. Mai il riassunto del modello.
    final approved = await confirm(intent);
    if (!approved) {
      _declinedPackages.add(intent.signature);
      return ToolResult(
        call: call,
        ok: false,
        output: 'The user declined: ${intent.describe}',
      );
    }

    final result = await actor(intent);
    if (result.cancelled) {
      // Chiudere il dialogo di polkit è un altro modo di dire no.
      _declinedPackages.add(intent.signature);
    }
    return ToolResult(call: call, ok: result.ok, output: result.message);
  }

  /// Elenca, apre o crea i progetti del workspace.
  Future<ToolResult> _projects(AgentToolCall call) async {
    final action = call.action?.trim().toLowerCase() ?? '';
    final name = call.taskName?.trim() ?? '';

    switch (action) {
      case 'list':
        final list = listProjects;
        if (list == null) {
          return ToolResult(
            call: call,
            ok: false,
            output:
                'Refused: project access is only available in an interactive '
                'conversation, not in an unattended run.',
          );
        }
        return ToolResult(
          call: call,
          ok: true,
          output: formatProjectList(await list()),
        );

      case 'open':
        final list = listProjects;
        final open = openProject;
        if (list == null || open == null) {
          return ToolResult(
            call: call,
            ok: false,
            output:
                'Refused: opening projects is only available in an '
                'interactive conversation, not in an unattended run.',
          );
        }
        if (name.isEmpty) {
          return ToolResult(
            call: call,
            ok: false,
            output: 'Missing "name": say which project to open.',
          );
        }
        final projects = await list();
        switch (resolveProject(name, projects)) {
          case ProjectFound(project: final p):
            if (readOnly) {
              return ToolResult(
                call: call,
                ok: true,
                output: 'PLAN: would open ${p.name} (${p.path})',
              );
            }
            open(p.path);
            return ToolResult(
              call: call,
              ok: true,
              output:
                  'Aperto ${p.name} (${p.path}). Il cambio vale dal '
                  'prossimo messaggio: questo turno finisce qui.',
            );
          case ProjectAmbiguous(candidates: final c):
            // Indovinare quale aprire significa poi scriverci dentro.
            return ToolResult(
              call: call,
              ok: false,
              output:
                  '«$name» è ambiguo: ${c.map((p) => p.name).join(', ')}. '
                  'Di\' quale.',
            );
          case ProjectNotFound():
            return ToolResult(
              call: call,
              ok: false,
              output:
                  'Nessun progetto «$name». '
                  '${formatProjectList(projects)}',
            );
        }

      case 'create':
        final create = createProject;
        if (create == null) {
          return ToolResult(
            call: call,
            ok: false,
            output:
                'Refused: creating projects is only available in an '
                'interactive conversation, not in an unattended run.',
          );
        }
        if (name.isEmpty) {
          return ToolResult(
            call: call,
            ok: false,
            output: 'Missing "name" for the new project.',
          );
        }
        final pick = resolveCreateRecipe(
          recipeId: call.recipe,
          toolchain: call.toolchain,
        );
        final recipe = pick.recipe;
        if (recipe == null) {
          return ToolResult(call: call, ok: false, output: pick.error!);
        }
        final craft = resolveCreateCraftApps(call.apps, recipe);
        final appsNote = craft.apps.isEmpty
            ? ''
            : ' with apps ${craft.apps.join(', ')}';
        if (readOnly) {
          // Plan mode promette di dire esattamente cosa succederebbe: un
          // agente in coda che si mette a scrivere codice è un effetto
          // ben più grande di «crea una cartella», e va nominato qui,
          // non solo nel ramo che lo esegue davvero.
          final planBrief = call.instruction?.trim() ?? '';
          final wouldDispatch =
              planBrief.isNotEmpty && dispatchBuildAgent != null;
          return ToolResult(
            call: call,
            ok: true,
            output: wouldDispatch
                ? 'PLAN: would create $name (${recipe.label})$appsNote and '
                      'queue a background agent to build it: "$planBrief"'
                : 'PLAN: would create $name (${recipe.label})$appsNote',
          );
        }
        final created = await create(
          name: name,
          recipe: recipe,
          root: call.root,
          craftApps: craft.apps,
        );
        final result = craft.unknown.isEmpty
            ? created
            : ScaffoldResult(
                ok: created.ok,
                projectPath: created.projectPath,
                missingTools: created.missingTools,
                message:
                    '${created.message}\n'
                    '${[for (final id in craft.unknown) 'app sconosciuta ignorata: $id'].join('\n')}',
              );
        if (!result.ok || result.projectPath == null) {
          final aptNote = missingToolsNote(result.missingTools);
          return ToolResult(
            call: call,
            ok: result.ok,
            output: aptNote == null
                ? result.message
                : '${result.message}\n$aptNote',
          );
        }

        final brief = call.instruction?.trim() ?? '';
        final dispatch = dispatchBuildAgent;
        if (brief.isNotEmpty && dispatch != null) {
          await dispatch(brief, projectPath: result.projectPath);
          // Niente suggerimento di «open» qui: un agente sta per scrivere
          // in quella cartella, e due scritture concorrenti sullo stesso
          // albero sono esattamente il tipo di corsa che vogliamo evitare.
          return ToolResult(
            call: call,
            ok: true,
            output:
                '${result.message} Ho messo in coda un agente per '
                'costruirlo: non lavorarci finché non ha finito.',
          );
        }

        return ToolResult(
          call: call,
          ok: true,
          output:
              '${result.message}\nPer lavorarci: '
              '{"tool":"projects","action":"open",'
              '"name":"${result.projectPath!.split('/').last}"}',
        );

      default:
        return ToolResult(
          call: call,
          ok: false,
          output:
              'Unknown projects action «$action». Use "list", "open" or '
              '"create".',
        );
    }
  }

  Future<ToolResult> _room(AgentToolCall call) async {
    final desk = roomDesk;
    if (desk == null) {
      return ToolResult(
        call: call,
        ok: false,
        output:
            'Refused: the 3D room is only reachable from the chat, with '
            'someone in front of it.',
      );
    }
    final action = call.action?.trim().toLowerCase() ?? '';
    switch (action) {
      case 'describe':
        return ToolResult(call: call, ok: true, output: await desk.describe());
      case 'propose':
        final ops = call.content?.trim() ?? '';
        if (ops.isEmpty) {
          return ToolResult(
            call: call,
            ok: false,
            output:
                'Missing "content": the JSON array of ops. Call action '
                '"describe" for the format.',
          );
        }
        // Come `propose_update`: vale anche in plan mode, perché niente
        // cambia finché la persona non accetta.
        final result = await desk.propose(
          opsJson: ops,
          rationale: call.reason?.trim() ?? '',
          model: roomModelLabel,
        );
        return ToolResult(call: call, ok: result.ok, output: result.text);
      default:
        return ToolResult(
          call: call,
          ok: false,
          output:
              'Unknown workspace3d action «$action». Use "describe" or '
              '"propose".',
        );
    }
  }

  Future<ToolResult> _whatsapp(AgentToolCall call) async {
    final host = whatsapp;
    if (host == null) {
      return ToolResult(
        call: call,
        ok: false,
        output:
            'Refused: WhatsApp is only reachable from the chat of the PC, '
            'with a local engine and someone in front of it.',
      );
    }
    final action = call.action?.trim().toLowerCase() ?? '';
    // Plan mode: leggere sì, inviare no (come i clic del browser).
    if (readOnly && (action == 'send' || action == 'draft')) {
      return ToolResult(
        call: call,
        ok: true,
        output:
            '[plan mode] would $action to «${call.query ?? ''}»: '
            '${call.content ?? ''}',
      );
    }
    final r = await host.run(
      action: action,
      who: call.query,
      content: call.content,
      when: call.when,
    );
    return ToolResult(call: call, ok: r.ok, output: r.text);
  }

  Future<ToolResult> _instagram(AgentToolCall call) async {
    ToolResult no(String why) => ToolResult(call: call, ok: false, output: why);
    final host = instagram;
    if (host == null) {
      return no(
        'Refused: Instagram is only reachable from the chat of the PC, with '
        'a profile connected in Connessioni → Instagram and someone in front '
        'of it.',
      );
    }
    final (:ask, :error) = InstagramAsk.parse(call);
    if (ask == null) return no(error!);
    String? video;
    if (ask.path.isNotEmpty) {
      final attached = _attachedTarget(call);
      if (attached is AttachedRefusal) return no(attached.message);
      video = attached is AttachedTarget
          ? attached.physical
          : resolveAppFilePath(
              ask.path,
              workspaceRoot: workspaceRoot,
              home: _homeDir(),
            );
      if (_secretDenied(call, video) case final denied?) return denied;
    }
    // Plan mode: leggere e controllare sì, pubblicare no.
    if (readOnly && ask.publishes) {
      return ToolResult(
        call: call,
        ok: true,
        output:
            '[plan mode] would publish ${ask.path} as a ${ask.kind.name}: '
            '${ask.caption}',
      );
    }
    final r = await host.run(ask, video: video, stop: runSignal);
    // Il testo di un post arriva al modello: i valori del .env no.
    return ToolResult(
      call: call,
      ok: r.ok,
      output: scrubOutgoing(r.text, projectPath: workspaceRoot),
    );
  }

  Future<ToolResult> _seo(AgentToolCall call) async {
    final host = seo;
    if (host == null) {
      return ToolResult(
        call: call,
        ok: false,
        output:
            'Refused: the SEO tools are only reachable from the chat of the '
            'PC, once the user has installed one in Connessioni → SEO.',
      );
    }
    final r = await host.run(
      action: call.action ?? '',
      url: call.url,
      path: call.path,
      projectRoot: workspaceRoot,
    );
    // Il testo di un sito arriva al modello: i valori del .env no.
    return ToolResult(
      call: call,
      ok: r.ok,
      output: scrubOutgoing(r.text, projectPath: workspaceRoot),
    );
  }

  /// The most bytes of the picture a generation starts from.
  static const _maxStartImage = 32 * 1024 * 1024;

  Future<ToolResult> _generate(AgentToolCall call) async {
    ToolResult no(String why) => ToolResult(call: call, ok: false, output: why);
    final desk = generateMedia;
    if (desk == null) {
      return no(
        'Refused: local generation is off. The user turns ComfyUI on in '
        'Impostazioni → Motore.',
      );
    }
    final (:ask, :error) = GenerationAsk.parse(call);
    if (ask == null) return no(error!);
    // Judged before minutes of work, not after.
    final (asked, _, refused) = _resolveWritable(call);
    if (asked == null) return refused!;
    if (p.basenameWithoutExtension(asked.path).isEmpty) {
      return no('"path" must name a file, such as assets/hero.png.');
    }

    var request = ask;
    final source = call.source?.trim() ?? '';
    if (source.isNotEmpty) {
      final root = Directory(workspaceRoot).absolute.path;
      final file = File(resolveWithin(workspaceRoot, source));
      if (!_isInside(root, file.path)) {
        return no('Refused: "$source" is outside the workspace.');
      }
      if (_secretDenied(call, file.path) case final denied?) return denied;
      if (!file.existsSync()) return no('No such file: $source');
      if (file.lengthSync() > _maxStartImage) {
        return no('"$source" is too large to start from (32 MB at most).');
      }
      final bytes = await file.readAsBytes();
      if (!_isPicture(bytes)) {
        return no('"$source" is not a PNG, JPEG or WebP image.');
      }
      request = ask.withStart(bytes);
    }
    if (readOnly) {
      return ToolResult(
        call: call,
        ok: true,
        output:
            'PLAN: would generate ${ask.prompts.length} ${ask.kind.name}(s) '
            'at ${call.path}',
      );
    }

    final reply = await desk(request, signal: runSignal);
    final lines = <String>[];
    for (final (i, made) in reply.files.indexed) {
      final (target, rel, denied) = _freeName(
        call,
        made.extension,
        ask.prompts.length == 1 ? null : i + 1,
      );
      if (target == null) return denied!;
      await checkpoint?.capture(target);
      await target.parent.create(recursive: true);
      await target.writeAsBytes(made.bytes);
      sourceChanges?.wroteFile(target.path);
      lines.add('${ToolResult.generatedPrefix}$rel');
    }
    final why = reply.error;
    if (lines.isEmpty) return no(why ?? 'Nothing was generated.');
    if (reply.note.isNotEmpty) lines.add('Made with ${reply.note}.');
    if (why != null) {
      lines.add('Only ${reply.files.length} of ${ask.prompts.length}: $why');
    }
    return ToolResult(call: call, ok: true, output: lines.join('\n'));
  }

  /// A file beside [call]'s path, with [extension] and piece [number], that
  /// does not exist yet; or the refusal. Each name passes the same checks
  /// as a write.
  (File?, String, ToolResult?) _freeName(
    AgentToolCall call,
    String extension,
    int? number,
  ) {
    final stem = p.withoutExtension(call.path!.trim());
    final base = number == null ? stem : '$stem-$number';
    for (var n = 1; ; n++) {
      final rel = '$base${n == 1 ? '' : '_$n'}$extension';
      final one = AgentToolCall(tool: call.tool, path: rel);
      final verdict = policy?.check(
        one,
        workspaceRoot: workspaceRoot,
        sandbox: sandbox,
      );
      if (verdict != null && !verdict.allowed) {
        return (
          null,
          rel,
          ToolResult(call: call, ok: false, output: verdict.reason!),
        );
      }
      final (target, _, denied) = _resolveWritable(one);
      if (target == null) {
        return (
          null,
          rel,
          ToolResult(call: call, ok: false, output: denied!.output),
        );
      }
      if (FileSystemEntity.typeSync(target.path, followLinks: false) ==
          FileSystemEntityType.notFound) {
        return (target, rel, null);
      }
    }
  }

  /// `images` (spec 2026-12-26-web-images): the desk finds and downloads,
  /// here the files are written, inside the run's perimeter.
  Future<ToolResult> _images(AgentToolCall call) async {
    ToolResult said(bool ok, String text) => ToolResult(
      call: call,
      ok: ok,
      output: scrubOutgoing(text, projectPath: workspaceRoot),
    );
    final desk = images;
    if (desk == null) return said(false, 'images is not available here.');
    switch (call.action?.trim().toLowerCase()) {
      case 'search':
        final r = await desk.search(
          scrubOutgoing(call.query ?? '', projectPath: workspaceRoot),
        );
        return said(r.ok, r.text);
      case 'page':
        final r = await desk.page(call.url ?? '');
        return said(r.ok, r.text);
      case 'check':
        return _checkImages(call, desk);
      case 'save':
        return _saveImages(call, desk);
      case 'clear':
        return _clearImage(call);
      default:
        return said(
          false,
          'images: action must be search, page, save, check or clear.',
        );
    }
  }

  Future<ToolResult> _checkImages(AgentToolCall call, ImagesDesk desk) async {
    final root = Directory(workspaceRoot).absolute.path;
    final r = await desk.check(root, pageFiles(root));
    final lines = <String>[
      if (r.checked == 0)
        'The pages name no picture.'
      else if (r.broken.isEmpty)
        '${r.checked - r.unsure.length} of ${r.checked} pictures checked: '
            'none is broken.'
      else ...[
        '${r.broken.length} of ${r.checked} pictures do NOT show:',
        for (final b in r.broken.take(20)) '- ${b.ref}: ${b.why}',
      ],
      if (r.unsure.isNotEmpty)
        'Not checked (no answer now): '
            '${r.unsure.take(5).map((u) => u.ref).join(', ')}.',
      if (draftImages(root) case final drafts when drafts.isNotEmpty)
        'Drafts to replace or get authorised before going online: '
            '${drafts.map((d) => d.file).join(', ')}.',
    ];
    return ToolResult(
      call: call,
      ok: r.broken.isEmpty,
      output: scrubOutgoing(lines.join('\n'), projectPath: workspaceRoot),
    );
  }

  Future<ToolResult> _saveImages(AgentToolCall call, ImagesDesk desk) async {
    ToolResult no(String why) => ToolResult(call: call, ok: false, output: why);
    final root = Directory(workspaceRoot).absolute.path;
    var path = (call.path ?? '').trim();
    if (path.isEmpty) {
      return no('save needs "path", such as public/img/hero.');
    }
    // A folder: the pictures get a plain name in it.
    if (path.endsWith('/') ||
        path.endsWith(r'\') ||
        Directory(resolveWithin(workspaceRoot, path)).existsSync()) {
      path = p.join(path, 'image');
    }
    // Judged before downloading, not after.
    final asked = AgentToolCall(tool: call.tool, path: path);
    final (target, _, refused) = _resolveWritable(asked);
    if (target == null) return no(refused!.output);
    if (!_isInside(root, target.path)) {
      return no('Pictures are saved only inside the project.');
    }

    final jobs = <(String, Future<ImageObtained> Function())>[];
    final source = call.source?.trim() ?? '';
    if (source.isNotEmpty) {
      final (:files, :error) = _picturesAt(call, source);
      if (error != null) return no(error);
      for (final f in files) {
        jobs.add((
          p.relative(f.path, from: root),
          () async => desk.fromFile(await f.readAsBytes(), page: call.url),
        ));
      }
    } else {
      final (:images, :error) = desk.picks(call.ref, call.url);
      if (error != null) return no(error);
      for (final (label, image) in images) {
        jobs.add((label, () => desk.obtain(image)));
      }
    }
    if (readOnly) {
      return ToolResult(
        call: call,
        ok: true,
        output: 'PLAN: would save ${jobs.length} picture(s) at $path',
      );
    }

    final lines = <String>[];
    final failed = <String>[];
    final credits = <ImageCredit>[];
    final written = <File>[];
    for (final (i, (label, get)) in jobs.indexed) {
      // One at a time: the libraries of free pictures refuse a burst.
      if (runSignal?.isCancelled ?? false) break;
      final (:image, :prepared, :error) = await get();
      if (prepared == null) {
        failed.add('Not saved $label: $error.');
        continue;
      }
      final (file, rel, denied) = _freeName(
        asked,
        prepared.extension,
        jobs.length == 1 ? null : i + 1,
      );
      if (file == null) return no(denied!.output);
      await checkpoint?.capture(file);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(prepared.bytes, flush: true);
      written.add(file);
      final name = p.split(p.relative(file.path, from: root)).join('/');
      credits.add(
        ImageCredit(
          file: name,
          sha256: '${sha256.convert(prepared.bytes)}',
          rights: image.rights,
          url: '${image.url}',
          page: image.page,
          title: image.title,
          author: image.author,
          license: image.license,
          licenseUrl: image.licenseUrl,
          savedAt: DateTime.now().toUtc().toIso8601String(),
        ),
      );
      lines
        ..add('${ToolResult.generatedPrefix}$rel')
        ..add(
          [
            '  ${prepared.width}×${prepared.height}',
            '${(prepared.bytes.length / 1024).ceil()} KB',
            if (image.rights == ImageRights.free) 'credit: ${image.credit}',
            if (image.rights == ImageRights.draft)
              'DRAFT, from ${image.author}',
          ].join(' · '),
        );
    }
    if (written.isEmpty) {
      return no(
        [
          ...failed,
          'No picture was saved: pick others, or tell the user. Do not link '
              'them from the page instead.',
        ].join('\n'),
      );
    }
    try {
      await checkpoint?.capture(File(p.join(root, '.brainiac', 'images.json')));
      addImageCredits(root, credits);
    } catch (_) {
      // Without its origin a picture could go online by mistake: no picture.
      for (final f in written) {
        try {
          f.deleteSync();
        } on FileSystemException {
          // It stays: the answer says the saving failed.
        }
      }
      return no(
        'Nothing was saved: where the pictures come from cannot be written '
        'in $kImageCreditsPath.',
      );
    }
    for (final f in written) {
      sourceChanges?.wroteFile(f.path);
    }
    lines
      ..addAll(failed)
      ..add(_howToShow(credits.first.file));
    if (credits.any((c) => c.rights == ImageRights.draft)) {
      lines.add(
        'Tell the user: the DRAFT ones belong to the site they come from; '
        'they are fine on this computer, to replace or get authorised before '
        'the project goes online.',
      );
    }
    return ToolResult(
      call: call,
      ok: true,
      output: scrubOutgoing(lines.join('\n'), projectPath: workspaceRoot),
    );
  }

  /// How a page names the saved [file].
  static String _howToShow(String file) {
    final parts = file.split('/');
    final public = parts.indexWhere((s) => s == 'public' || s == 'static');
    if (public >= 0 && public < parts.length - 1) {
      return 'In the pages: "/${parts.skip(public + 1).join('/')}". Then use '
          'action "check".';
    }
    return parts.contains('src')
        ? 'In a component import the file, do not write its path as text. '
              'Then use action "check".'
        : 'In the pages use the path relative to the page. Then use action '
              '"check".';
  }

  /// The pictures [source] names in the project: a file, or those of a folder.
  ({List<File> files, String? error}) _picturesAt(
    AgentToolCall call,
    String source,
  ) {
    ({List<File> files, String? error}) no(String why) =>
        (files: const [], error: why);
    final root = Directory(workspaceRoot).absolute.path;
    final path = resolveWithin(workspaceRoot, source);
    if (!_isInside(root, path)) {
      return no('Refused: "$source" is outside the workspace.');
    }
    if (_secretDenied(call, path) case final denied?) return no(denied.output);
    final folder = Directory(path);
    final files = folder.existsSync()
        ? ([
            for (final e in folder.listSync(followLinks: false))
              if (e is File && !p.basename(e.path).startsWith('.')) e,
          ]..sort((a, b) => a.path.compareTo(b.path)))
        : [File(path)];
    if (files.isEmpty) return no('No picture in "$source".');
    if (files.length > ImagesDesk.maxPicks) {
      return no('At most ${ImagesDesk.maxPicks} pictures in one call.');
    }
    for (final f in files) {
      if (!f.existsSync()) return no('No such file: $source');
      if (f.lengthSync() > ImagesDesk.maxImageBytes) {
        return no('"${p.basename(f.path)}" is too large (25 MB at most).');
      }
    }
    return (files: files, error: null);
  }

  /// The person says a draft may go online: only their click counts.
  Future<ToolResult> _clearImage(AgentToolCall call) async {
    ToolResult no(String why) => ToolResult(call: call, ok: false, output: why);
    final root = Directory(workspaceRoot).absolute.path;
    final file = p
        .split(
          p.relative(
            resolveWithin(workspaceRoot, (call.path ?? '').trim()),
            from: root,
          ),
        )
        .join('/');
    final credits = readImageCredits(root);
    final draft = credits
        .where((c) => c.file == file && c.rights == ImageRights.draft)
        .firstOrNull;
    if (draft == null) return no('No draft picture at "${call.path ?? ''}".');
    if (readOnly) {
      return ToolResult(
        call: call,
        ok: true,
        output: 'PLAN: would mark $file as authorised',
      );
    }
    final confirm = confirmRiskyCommand;
    if (confirm == null) {
      return no('Only the user can say a picture is authorised: leave it.');
    }
    final from = draft.page.isEmpty ? draft.url : draft.page;
    if (!await confirm(
      'immagine autorizzata: $file',
      'viene da $from: conferma solo se hai il permesso di chi ha fatto la '
          'foto, perché poi può andare online senza altri avvisi',
    )) {
      return no('The user did not confirm: $file stays a draft.');
    }
    writeImageCredits(root, [
      for (final c in readImageCredits(root))
        c.file == file ? c.withRights(ImageRights.cleared) : c,
    ]);
    return ToolResult(
      call: call,
      ok: true,
      output: '$file is marked as authorised.',
    );
  }

  /// Pages this executor wrote, by absolute path: their pictures are looked
  /// at before a run ends.
  final Set<String> _pagesWritten = {};

  /// Broken pictures the model was already told about.
  final Set<String> _toldPictures = {};

  /// The pictures that do not show in the pages written here: a [nudge] for
  /// the model the first time, then a [note] for the person. A site was once
  /// called finished with every photo missing, and nobody said so. Without
  /// network nothing is judged, and nothing blocks.
  Future<PictureTrouble> pictureTrouble() async {
    final desk = images;
    if (desk == null || readOnly || _pagesWritten.isEmpty) {
      return noPictureTrouble;
    }
    final List<BrokenImage> broken;
    try {
      final root = Directory(workspaceRoot).absolute.path;
      broken = (await desk.check(root, _pagesWritten)).broken;
    } catch (_) {
      return noPictureTrouble;
    }
    if (broken.isEmpty) return noPictureTrouble;
    final fresh = [
      for (final b in broken)
        if (_toldPictures.add('${b.ref.file}|${b.ref.ref}')) b,
    ];
    if (fresh.isNotEmpty) {
      return (
        nudge: scrubOutgoing(
          'Not done yet: these pictures do not show in the pages you wrote:\n'
          '${[for (final b in fresh.take(12)) '- ${b.ref}: ${b.why}'].join('\n')}\n'
          'Fix them: use the images tool (search, then save) and put the '
          'saved files in the pages, or correct the path. If you cannot, say '
          'so to the user plainly.',
          projectPath: workspaceRoot,
        ),
        note: null,
      );
    }
    final names = broken.take(4).map((b) => b.ref.file).toSet().join(', ');
    return (
      nudge: null,
      note: broken.length == 1
          ? 'Attenzione: 1 immagine non si vede nelle pagine ($names).'
          : 'Attenzione: ${broken.length} immagini non si vedono nelle '
                'pagine ($names).',
    );
  }

  static bool _isPicture(List<int> b) =>
      b.length > 12 &&
      ((b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) ||
          (b[0] == 0xFF && b[1] == 0xD8) ||
          (b[0] == 0x52 && b[1] == 0x49 && b[8] == 0x57 && b[9] == 0x45));

  Future<ToolResult> _computer(AgentToolCall call) async {
    final host = computer;
    if (host == null) {
      return ToolResult(
        call: call,
        ok: false,
        output:
            'Refused: the computer tool is only in the chat of the PC, once '
            'the user has turned on «Controllo del PC» in Impostazioni → '
            'Sistema → Estensioni.',
      );
    }
    final action = call.action?.trim().toLowerCase() ?? '';
    // Plan mode: si guarda, non si tocca.
    if (readOnly && action != 'look') {
      return ToolResult(
        call: call,
        ok: true,
        output:
            'PLAN: would $action on the desktop — not run in plan mode, so '
            'there is no result.',
      );
    }
    final r = await host.run(action: action, ref: call.ref, text: call.text);
    // Mani libere, ma i segreti non escono verso il modello.
    return ToolResult(
      call: call,
      ok: r.ok,
      output: scrubOutgoing(r.text, projectPath: workspaceRoot),
    );
  }

  Future<ToolResult> _threads(AgentToolCall call) async {
    final desk = threadsDesk;
    if (desk == null) {
      return ToolResult(
        call: call,
        ok: false,
        output:
            'Refused: threads exist only in the chat of a project, with '
            'someone in front of it, not in an unattended run.',
      );
    }
    final action = call.action?.trim().toLowerCase() ?? '';
    final name = call.taskName?.trim() ?? '';
    final text = call.instruction?.trim() ?? '';
    ToolResult fail(String output) =>
        ToolResult(call: call, ok: false, output: output);

    try {
      switch (action) {
        case 'list':
          return ToolResult(
            call: call,
            ok: true,
            output: formatThreadList(await desk.list(), desk.stateOf),
          );
        case 'open':
          if (text.isEmpty) {
            return fail(
              'Missing "instruction": the goal of the thread, written as '
              'the agent that does the work must read it.',
            );
          }
          if (readOnly) {
            return ToolResult(
              call: call,
              ok: true,
              output:
                  'PLAN: would open the thread «$name» and queue its '
                  'first round: "$text"',
            );
          }
          final t = await desk.open(title: name, goal: text);
          return ToolResult(
            call: call,
            ok: true,
            output:
                'Aperto il thread ${t.id} «${t.title}»: il suo primo giro è '
                'in coda. Lavora in background, uno alla volta sulla GPU; '
                'non rifare tu lo stesso lavoro.',
          );
        case 'message':
        case 'accept':
        case 'stop':
          final threads = await desk.list();
          final t = findThread(name, threads);
          if (t == null) {
            return fail(
              'No single thread matches «$name». '
              '${formatThreadList(threads, desk.stateOf)}',
            );
          }
          if (action == 'message') {
            if (text.isEmpty) {
              return fail('Missing "instruction": the message to the thread.');
            }
            if (readOnly) {
              return ToolResult(
                call: call,
                ok: true,
                output: 'PLAN: would send to «${t.title}»: "$text"',
              );
            }
            final next = await desk.message(t.id, text);
            return ToolResult(
              call: call,
              ok: true,
              output:
                  'Messaggio in coda per «${next.title}» '
                  '(giro ${next.taskIds.length}).',
            );
          }
          if (readOnly) {
            return ToolResult(
              call: call,
              ok: true,
              output:
                  'PLAN: would mark «${t.title}» as '
                  '${action == 'accept' ? 'done' : 'stopped'}',
            );
          }
          final closed = await desk.resolve(t.id, accepted: action == 'accept');
          return ToolResult(
            call: call,
            ok: true,
            output:
                'Thread «${closed.title}»: '
                '${threadStateLabel(desk.stateOf(closed))}.',
          );
        default:
          return fail(
            'Unknown threads action «$action». Use "list", "open", '
            '"message", "accept" or "stop".',
          );
      }
    } on ThreadRefusal catch (e) {
      return fail(e.message);
    }
  }

  /// Gli id delle app, per i messaggi d'errore: il modello rilegge lì come
  /// chiamarle, senza un `list` in più.
  static String get _craftIds => craftSuite.map((a) => a.id).join(', ');

  /// Le app che `list` e `open` conoscono: anche quelle del Launcher.
  List<CraftApp> get _openableApps => [
    for (final a in craftCatalogue?.call() ?? craftSuite)
      if (a.kind == CraftAppKind.app) a,
  ];

  String get _openableIds => _openableApps.map((a) => a.id).join(', ');

  /// Elenca o apre le app creative (la suite Craft, Flatpak). Non
  /// terminale: aprire una finestra non cambia la cartella della run.
  /// `ask`: la domanda va alla persona anche in plan mode — chiedere non
  /// cambia niente. Senza nessuno a cui chiedere l'agente decide da sé.
  Future<ToolResult> _ask(AgentToolCall call) async {
    final parsed = parseAskQuestions(call.askJson ?? '');
    final error = parsed.error;
    if (error != null) return ToolResult(call: call, ok: false, output: error);
    final ask = askPerson;
    if (ask == null && !suspendOnAsk) {
      return ToolResult(call: call, ok: true, output: kAskUnattendedOutput);
    }
    // Già fermo a chiedere: il runner non lo fa partire, e se qualcuno lo
    // chiamasse lo stesso la prima domanda non si sovrascrive.
    if (ask == null && _pendingAsk != null) {
      return ToolResult(call: call, ok: false, output: kAskNotRunOutput);
    }
    final request = InteractionRequest(
      id: 'ask-${++_askCount}-${DateTime.now().millisecondsSinceEpoch}',
      kind: InteractionKind.question,
      title: parsed.questions.first.question,
      questions: parsed.questions,
    );
    if (ask == null) {
      // Nessuno aspetta dentro la chiamata (la GPU è una): il segmento
      // finisce, e la risposta arriva con la ripresa.
      _pendingAsk = request;
      return ToolResult(call: call, ok: true, output: kAskSuspendedOutput);
    }
    final answer = await ask(request);
    if (answer == null) {
      return ToolResult(call: call, ok: false, output: kAskStoppedOutput);
    }
    return ToolResult(
      call: call,
      ok: true,
      output: answer.toModelText(request),
    );
  }

  Future<ToolResult> _apps(AgentToolCall call) async {
    final action = call.action?.trim().toLowerCase() ?? '';
    final name = call.taskName?.trim() ?? '';
    final rawPath = call.path?.trim() ?? '';

    switch (action) {
      case 'list':
        final list = listCraftApps;
        if (list == null) {
          return ToolResult(
            call: call,
            ok: false,
            output:
                'Refused: the creative apps are only available in an '
                'interactive conversation, not in an unattended run.',
          );
        }
        try {
          final installed = await list();
          return ToolResult(
            call: call,
            ok: true,
            output: formatCraftAppList(
              // Dopo la lettura: `list` rilegge anche il Launcher.
              _openableApps,
              installed,
              linked: craftTools?.linked() ?? const {},
            ),
          );
        } catch (e) {
          // flatpak che fallisce è un passo fallito che il modello legge,
          // non un «tool crashed».
          return ToolResult(
            call: call,
            ok: false,
            output: 'Non riesco a leggere le app installate: $e',
          );
        }

      case 'open':
        final launch = launchCraftApp;
        if (launch == null) {
          // Prima serratura; la policy non presidiata è la seconda.
          return ToolResult(
            call: call,
            ok: false,
            output:
                'Refused: opening apps is only available in an interactive '
                'conversation, not in an unattended run.',
          );
        }
        final onlyLinked = craftTools?.linked() ?? const <String>{};
        if (name.isEmpty && rawPath.isEmpty && onlyLinked.length == 1) {
          final app = craftAppById(onlyLinked.single)!;
          if (readOnly) {
            return ToolResult(
              call: call,
              ok: true,
              output: 'PLAN: would open ${app.name}',
            );
          }
          final result = await launch(app);
          return ToolResult(call: call, ok: result.ok, output: result.message);
        }
        if (name.isEmpty && rawPath.isEmpty) {
          return ToolResult(
            call: call,
            ok: false,
            output:
                'Missing "name" or "path": say which app to open, or which '
                'file. Apps: $_openableIds.',
          );
        }

        // Il file si controlla prima di scegliere l'app: dal suo tipo può
        // dipendere quale, e un percorso sbagliato non deve aprire una
        // finestra vuota.
        String? file;
        if (rawPath.isNotEmpty) {
          file = resolveAppFilePath(
            rawPath,
            workspaceRoot: workspaceRoot,
            home: userHomeDir(),
          );
          final type = FileSystemEntity.typeSync(file);
          if (type == FileSystemEntityType.notFound) {
            return ToolResult(
              call: call,
              ok: false,
              output: 'Nessun file «$rawPath» ($file).',
            );
          }
          if (type != FileSystemEntityType.file) {
            return ToolResult(
              call: call,
              ok: false,
              output:
                  '«$rawPath» non è un file ($file): indica un file, non una '
                  'cartella.',
            );
          }
          // Prima di ogni lancio, plan mode compreso: un segreto non si
          // consegna a un'app di terzi, né col suo nome né attraverso un
          // link dal nome innocuo (all'app arriva il bersaglio).
          String? refusal(String path) => appFileRefusal(
            path,
            workspaceRoot: workspaceRoot,
            home: userHomeDir(),
            lockedFiles: lockedFiles,
          );
          String? why = refusal(file);
          if (why == null) {
            try {
              final real = File(file).resolveSymbolicLinksSync();
              if (real != file) why = refusal(real);
            } on FileSystemException {
              // Sparito o rotto dopo il controllo di sopra: il servizio lo
              // rifiuta da sé, col suo messaggio.
            }
          }
          if (why != null) {
            return ToolResult(
              call: call,
              ok: false,
              output:
                  'Refused: «$rawPath» ($file) is not handed to another '
                  'app: $why.',
            );
          }
        }

        final match = name.isEmpty
            ? null
            : resolveCraftApp(name, among: _openableApps);
        if (match is CraftAppAmbiguous) {
          // Come per i progetti: indovinare quale aprire non è un aiuto.
          return ToolResult(
            call: call,
            ok: false,
            output:
                '«$name» è ambiguo: '
                '${match.candidates.map((a) => a.name).join(', ')}. '
                'Di\' quale.',
          );
        }
        if (match is CraftAppNotFound) {
          return ToolResult(
            call: call,
            ok: false,
            output: 'Nessuna app «$name». Le app: $_openableIds.',
          );
        }
        final app = match is CraftAppFound
            ? match.app
            : (file == null ? null : craftAppForFile(file));
        if (app == null) {
          return ToolResult(
            call: call,
            ok: false,
            output:
                'Nessuna app della suite apre «$rawPath»: indica "name" '
                '($_openableIds).',
          );
        }

        if (readOnly) {
          return ToolResult(
            call: call,
            ok: true,
            output:
                'PLAN: would open ${app.name}'
                '${file == null ? '' : ' with $file'}',
          );
        }
        final result = await launch(app, file: file);
        return ToolResult(call: call, ok: result.ok, output: result.message);

      case 'link':
      case 'unlink':
        return _appsLink(call, name: name, link: action == 'link');

      case 'tools':
        return _appsTools(call, name: name);

      default:
        return ToolResult(
          call: call,
          ok: false,
          output:
              'Unknown apps action «$action». Use one of: list, open, link, '
              'unlink, tools.',
        );
    }
  }

  /// Why the MCP tool [name] is out of this run's scope; null when it is in.
  String? _outOfScope(String name) {
    final allowed = mcpServerAllowed;
    if (allowed == null) return null;
    final server = McpRegistry.splitToolName(name)?.$1;
    if (server == null || allowed(server)) return null;
    return 'Refused: $server non è collegata a questo progetto: collegala '
        'con apps link, o caricala per questa run con apps tools.';
  }

  /// L'app della suite che [name] indica, o il passo fallito che lo dice.
  (CraftApp?, ToolResult?) _suiteAppNamed(AgentToolCall call, String name) {
    if (name.isEmpty) {
      return (
        null,
        ToolResult(
          call: call,
          ok: false,
          output: 'Missing "name": which app? Apps: $_craftIds.',
        ),
      );
    }
    final match = resolveCraftApp(name);
    if (match is CraftAppAmbiguous) {
      return (
        null,
        ToolResult(
          call: call,
          ok: false,
          output:
              '«$name» è ambiguo: '
              '${match.candidates.map((a) => a.name).join(', ')}. Di\' quale.',
        ),
      );
    }
    final app = match is CraftAppFound ? match.app : null;
    if (app == null || app.kind != CraftAppKind.app) {
      return (
        null,
        ToolResult(
          call: call,
          ok: false,
          output: 'Nessuna app «$name». Le app: $_craftIds.',
        ),
      );
    }
    return (app, null);
  }

  Future<ToolResult> _appsLink(
    AgentToolCall call, {
    required String name,
    required bool link,
  }) async {
    final linker = linkCraftApp;
    if (linker == null) {
      return ToolResult(
        call: call,
        ok: false,
        output:
            'Refused: linking apps is only available in an interactive '
            'conversation, not in an unattended run.',
      );
    }
    final (app, failed) = _suiteAppNamed(call, name);
    if (app == null) return failed!;
    if (readOnly) {
      return ToolResult(
        call: call,
        ok: true,
        output: link
            ? 'PLAN: would link ${app.name} to the project'
            : 'PLAN: would unlink ${app.name} from the project',
      );
    }
    final result = await linker(app, link: link);
    return ToolResult(call: call, ok: result.ok, output: result.message);
  }

  Future<ToolResult> _appsTools(AgentToolCall call, {required String name}) {
    final scope = craftTools;
    if (scope == null) {
      return Future.value(
        ToolResult(
          call: call,
          ok: false,
          output:
              'Refused: loading app tools is only available in an '
              'interactive conversation, not in an unattended run.',
        ),
      );
    }
    final (app, failed) = _suiteAppNamed(call, name);
    if (app == null) return Future.value(failed!);
    final tools = craftServerTools?.call()[app.id] ?? const <String>[];
    if (tools.isEmpty) {
      return Future.value(
        ToolResult(
          call: call,
          ok: false,
          output:
              'Refused: ${app.name} non è acceso per l\'agente: attivalo '
              'dalla card App creative o da App creative → «Usa con '
              'l\'agente».',
        ),
      );
    }
    scope.load(app.id);
    return Future.value(
      ToolResult(
        call: call,
        ok: true,
        output:
            'Caricati ${tools.length} strumenti di ${app.name}: '
            '${tools.join(', ')}. Usali dal prossimo passo.',
      ),
    );
  }

  /// Crea un'automazione pianificata: quello che l'assistente sa fare a
  /// mano, messo su un cron.
  ///
  /// Non tocca né Riverpod né sqflite: normalizza, costruisce con lo stesso
  /// [AutomationDraft] del wizard, e consegna a [scheduleWriter].
  Future<ToolResult> _schedule(AgentToolCall call) async {
    final instruction = call.instruction?.trim() ?? '';
    final name = call.taskName?.trim() ?? '';
    final when = call.when?.trim() ?? '';

    if (instruction.isEmpty) {
      return ToolResult(
        call: call,
        ok: false,
        output:
            'Missing "instruction": say what the automation must do each '
            'time it fires.',
      );
    }

    final draft = AutomationDraft(
      // Un nome vuoto non è un motivo per rifiutare: la prima riga
      // dell'istruzione descrive già l'automazione.
      name: name.isEmpty ? _nameFrom(instruction) : name,
      instruction: instruction,
      schedule: when,
      category: AutomationCategory.custom,
    );

    if (when.isEmpty) {
      return ToolResult(
        call: call,
        ok: false,
        output:
            'Missing "when": a schedule automation needs one. Use a cron '
            'expression ("0 8 * * *") or a phrase ("ogni mattina alle 8").',
      );
    }
    final problems = draft.validate();
    if (problems.isNotEmpty) {
      return ToolResult(call: call, ok: false, output: problems.join(' '));
    }

    // Plan mode: si dice cosa si farebbe. Un piano non installa cron.
    if (readOnly) {
      return ToolResult(
        call: call,
        ok: true,
        output: 'PLAN: would schedule "${draft.name}" at ${draft.resolvedCron}',
      );
    }

    final write = scheduleWriter;
    if (write == null) {
      // Stessa forma del rifiuto MCP non fidato: chi non ha un umano davanti
      // non crea lavoro futuro non presidiato.
      return ToolResult(
        call: call,
        ok: false,
        output:
            'Refused: creating automations is only allowed in an interactive '
            'conversation, not in an unattended run. Ask the user to set it '
            'up, or describe the automation in your summary.',
      );
    }

    // Chiesta da un telefono: viene da lui, e aspetta il sì del PC.
    final phone = phoneOrigin;
    try {
      final now = DateTime.now();
      final built = (phone == null ? draft : draft.copyWith(isActive: false))
          .build(now: now, id: now.millisecondsSinceEpoch.toString());
      final id = await write(
        phone == null ? built : withPhoneOrigin(built, phone),
      );
      if (phone != null) {
        return ToolResult(
          call: call,
          ok: true,
          output:
              'Saved "${draft.name}" at ${draft.resolvedCron} (id $id), '
              'paused: the request came from a phone, so it does not run '
              'until the person at the computer reads it and switches it on '
              'there. Tell the user so.',
        );
      }
      return ToolResult(
        call: call,
        ok: true,
        output:
            'Scheduled "${draft.name}" at ${draft.resolvedCron} (id $id). '
            'It will run by itself from now on.',
      );
    } catch (e) {
      return ToolResult(
        call: call,
        ok: false,
        output: 'Could not save the automation: $e',
      );
    }
  }

  /// Un nome dall'istruzione, quando il modello non ne dà uno: la prima
  /// riga, accorciata.
  static String _nameFrom(String instruction) {
    final firstLine = instruction.split('\n').first.trim();
    if (firstLine.length <= 48) return firstLine;
    return '${firstLine.substring(0, 45)}…';
  }

  /// Appends one durable fact to the workspace's project memory
  /// (.brainiac/memory.md) — confined by construction: the file lives under
  /// [workspaceRoot], sandbox included.
  Future<ToolResult> _remember(AgentToolCall call) async {
    final fact = call.fact?.trim() ?? '';
    if (fact.isEmpty) {
      return ToolResult(
        call: call,
        ok: false,
        output: 'remember needs a non-empty "fact".',
      );
    }
    try {
      const ProjectMemoryService().append(workspaceRoot, fact);
      return ToolResult(
        call: call,
        ok: true,
        output: 'Saved to project memory (.brainiac/memory.md).',
      );
    } catch (e) {
      return ToolResult(call: call, ok: false, output: 'remember failed: $e');
    }
  }

  /// Saves a change to rules, description, plan, identity or a skill as a
  /// proposal for the person to review, with the URLs the agent read. Nothing in the
  /// field itself changes: only accepting the proposal writes it. Like
  /// [_remember] it does not check [readOnly] — it is bookkeeping, and the
  /// reviewed proposal is exactly what Plan mode is for.
  Future<ToolResult> _proposeUpdate(AgentToolCall call) async {
    ToolResult fail(String why) =>
        ToolResult(call: call, ok: false, output: why);

    if (sandbox) {
      return fail(
        'propose_update needs an open project: there is no project to '
        'propose to.',
      );
    }
    final wire = call.contextField?.trim().toLowerCase();
    if (wire == 'logo') return fail(logoNotProposed);
    final field = contextFieldFromWire(wire);
    if (field == null) {
      return fail(
        'propose_update needs "field": one of '
        '${ContextField.values.map((f) => f.wire).join(', ')}.',
      );
    }
    String? skill;
    if (field == ContextField.skill) {
      skill = ProjectSkillsService.slugify(call.taskName ?? '');
      if (skill.isEmpty) {
        return fail('A skill proposal needs "name": the skill\'s name.');
      }
    }
    final proposed = call.content ?? '';
    if (proposed.trim().isEmpty) {
      return fail('propose_update needs the complete new "content".');
    }
    // A run that keeps proposing would bury the one review the user has to
    // do: past a handful waiting for the same field, it waits for them.
    final waiting = [
      for (final p in const ProjectProposalsService().forField(
        workspaceRoot,
        field,
        skill: skill,
      ))
        if (p.origin == ProposalOrigin.agent) p,
    ];
    if (waiting.length >= maxPendingProposals) {
      return fail(
        "Ci sono già $maxPendingProposals proposte dell'agente in attesa per "
        "${field.label}${skill == null ? '' : ' $skill'}: aspetta che "
        "l'utente le riveda",
      );
    }

    const same =
        'Nothing to propose: the content is the same as the '
        'current one.';
    final base = const ContextFieldStore().read(
      workspaceRoot,
      field,
      skill: skill,
    );
    if (proposed.trim() == base.trim()) return fail(same);
    final content = normalizeForField(field, proposed, base);
    if (content == null) {
      if (field == ContextField.identity) return fail(identityNotUsable);
      return fail(
        'The content is not usable for ${field.label}'
        '${field == ContextField.plan ? ' (it needs at least one "- [ ]" step)' : ''}.',
      );
    }
    // The logo the identity carried is dropped for the current one: said,
    // so the agent does not take the proposal for one with its logo in it.
    final logoLeftOut =
        field == ContextField.identity &&
        const ContextFieldStore().changesLogo(proposed, current: base);
    if (content.trim() == base.trim()) {
      return fail(
        logoLeftOut
            ? 'Nothing to propose: but for the logo, the content is the same '
                  'as the current one. $logoNotProposed'
            : same,
      );
    }

    // The sources first (the proposal cites them), then the proposal.
    // Split on whitespace only: a comma is a valid character in a URL
    // (`/a,b`, `?ids=1,2`). A separator the model wrote after an address
    // ("url1, url2") is not part of it.
    final urls = <String>{};
    for (final raw in (call.sources ?? '').split(RegExp(r'\s+'))) {
      final token = raw.replaceFirst(RegExp(r'[,;]+$'), '');
      final uri = Uri.tryParse(token);
      if (uri != null &&
          (uri.scheme == 'http' || uri.scheme == 'https') &&
          uri.host.isNotEmpty) {
        urls.add(token);
      }
    }
    const sourcesService = ProjectSourcesService();
    final now = DateTime.now();
    final id = newProposalId(now);
    final stored = sourcesService.addAll(
      workspaceRoot,
      [
        for (final url in urls)
          SourceDraft(url: url, title: Uri.parse(url).host, provider: 'agent'),
      ],
      usedBy: id,
      now: now,
    );
    final saved = const ProjectProposalsService().save(
      workspaceRoot,
      ContextProposal(
        id: id,
        field: field,
        skill: skill,
        origin: ProposalOrigin.agent,
        createdAt: now,
        baseContent: base,
        content: content,
        rationale: call.reason?.trim() ?? '',
        sourceIds: [for (final s in stored) s.id],
      ),
    );
    if (!saved) {
      sourcesService.releaseProposal(workspaceRoot, id);
      return fail('propose_update failed: the proposal could not be saved.');
    }
    return ToolResult(
      call: call,
      ok: true,
      output:
          'Proposal saved for ${field.label}: the user will review it in the '
          '${field.label} panel.${logoLeftOut ? ' $logoNotProposed' : ''}',
    );
  }

  /// Hand a namespaced call to the MCP registry. Every failure comes back as
  /// a readable result rather than an exception, so the model can pick another
  /// route instead of the run ending.
  Future<ToolResult> _mcpCall(AgentToolCall call, {int? outputLimit}) async {
    final registry = mcpRegistry;
    final name = call.mcpTool;
    // Before anything else: out of scope is the answer whatever the
    // registry would say (review P2, I5).
    if (name != null && name.isNotEmpty) {
      final scopeRefusal = _outOfScope(name);
      if (scopeRefusal != null) {
        return ToolResult(call: call, ok: false, output: scopeRefusal);
      }
    }
    if (registry == null) {
      return ToolResult(
        call: call,
        ok: false,
        output: 'No MCP servers are configured.',
      );
    }
    if (name == null || name.isEmpty) {
      return ToolResult(
        call: call,
        ok: false,
        output: 'Missing MCP tool name.',
      );
    }

    // Plan mode changes nothing, and an MCP server can write files or
    // commit: no call leaves, trusted or not, and nobody is asked to approve
    // a preview. A call the registry would refuse anyway gets that refusal,
    // so the preview never promises a tool that cannot run.
    if (readOnly) {
      final refusal = registry.refusalFor(name);
      if (refusal != null) {
        return ToolResult(call: call, ok: false, output: refusal);
      }
      final server = registry.serverNameFor(name);
      final tool = McpRegistry.splitToolName(name)?.$2 ?? name;
      if (!registry.offersTool(name)) {
        return ToolResult(
          call: call,
          ok: false,
          output: 'The MCP server "$server" has no tool "$tool".',
        );
      }
      final (:arguments, :error) = McpRegistry.decodeArguments(
        call.mcpArguments ?? '',
      );
      if (arguments == null) {
        return ToolResult(call: call, ok: false, output: error!);
      }
      // What would be sent, not what was typed: a non-object value sends
      // nothing, so the preview says so.
      final shown = _clipPreview(jsonEncode(arguments), _planArgumentsLimit);
      return ToolResult(
        call: call,
        ok: true,
        output:
            'PLAN: would call the MCP tool "$tool" on "$server" '
            '${arguments.isEmpty ? 'with no arguments' : 'with $shown'} '
            '— not run in plan mode, so there is no result.',
      );
    }

    // Trust gate. A trusted server runs straight through; an untrusted one
    // needs a human, and whether there IS a human is what [confirmMcpCall]
    // encodes — null means an unattended run, where asking would block
    // forever, so the honest answer is to refuse and say why.
    final trusted = registry.isTrusted(name);
    final confirm = confirmMcpCall;
    final watch = trusted || confirm != null
        ? ToolWatch.open(registry, call, name, asks: !trusted)
        : null;
    if (!trusted) {
      final server = registry.serverNameFor(name);
      if (confirm == null) {
        return ToolResult(
          call: call,
          ok: false,
          output:
              'Refused: the MCP server "$server" is not marked trusted, and '
              'this run is unattended. Mark it trusted in Settings to let the '
              'agent use it here.',
        );
      }
      final approved = await confirm(server, name, call.mcpArguments ?? '');
      if (!approved) {
        watch?.refused();
        return ToolResult(
          call: call,
          ok: false,
          output: 'The user declined this call to "$server".',
        );
      }
    }

    final raw = call.mcpArguments ?? '';
    final result = watch == null
        ? await registry.call(name, raw, maxChars: outputLimit)
        : await watch.run(raw, maxChars: outputLimit);
    return ToolResult(call: call, ok: result.ok, output: result.output);
  }

  /// The longest script `mcp_script` takes: a script, not a program.
  static const _maxScriptChars = 20000;

  /// How much of one MCP result reaches a script (not the model): enough for
  /// a big listing, not enough to fill the sandbox's memory. It was 200,000,
  /// and DesignCraft lists its commands in 240,527: the JSON came cut in the
  /// middle and no script could read it.
  static const _scriptResultChars = 2000000;

  /// What a script's run says back to the model: the same ceiling as an MCP
  /// result, which is the size this tool exists to stay under.
  static const _scriptOutputChars = 8000;

  /// The tail of a traceback that comes back: the frames near the error.
  static const _scriptErrorChars = 1500;

  /// Run the model's Python in the sandbox (spec 2026-11-03). Each call the
  /// script makes is an `mcp` call through [_execute]: the run's perimeter,
  /// the allowlist, the trust gate and the metrics judge it as they judge a
  /// direct one, so the script is a shorter road, never a way around.
  Future<ToolResult> _mcpScript(AgentToolCall call) async {
    final registry = mcpRegistry;
    final sandbox = scriptSandbox;
    if (registry == null || sandbox == null) {
      return ToolResult(
        call: call,
        ok: false,
        output:
            'MCP scripts are not available in this run: call the MCP tools '
            'one at a time.',
      );
    }
    // The calls it makes show in the step of the script.
    ToolActivity.instance.tag(call);
    final code = call.content ?? '';
    if (code.trim().isEmpty) {
      return ToolResult(
        call: call,
        ok: false,
        output: 'Missing script: put the Python code in content.',
      );
    }
    if (code.length > _maxScriptChars) {
      return ToolResult(
        call: call,
        ok: false,
        output:
            'The script is ${code.length} characters; the limit is '
            '$_maxScriptChars. Keep it short: the tools do the work.',
      );
    }
    // What the model can see: the shown tools and those it found.
    final functions = scriptFunctionsFrom([
      for (final s in [
        ...registry.toolSchemas,
        ...?toolLoadout?.schemasIn(registry),
      ])
        if (_outOfScope('${(s['function'] as Map)['name']}') == null) s,
    ]);
    if (functions.isEmpty) {
      return ToolResult(
        call: call,
        ok: false,
        output: 'No MCP tools are available for a script.',
      );
    }

    // Plan mode runs nothing: a script fed preview results would print
    // things that are not true. What it would call is what can be said.
    if (readOnly) {
      final named = scriptFunctionsNamedIn(code, functions);
      final lines = '\n'.allMatches(code.trimRight()).length + 1;
      return ToolResult(
        call: call,
        ok: true,
        output:
            'PLAN: would run a $lines-line MCP script'
            '${named.isEmpty ? '' : ' calling ${named.join(', ')}'} '
            '— not run in plan mode, so there is no result.',
      );
    }

    final run = await sandbox.run(code, functions, (name, arguments) async {
      final inner = await _execute(
        AgentToolCall(
          tool: ToolType.mcp,
          mcpTool: name,
          mcpArguments: jsonEncode(arguments),
        ),
        mcpOutputLimit: _scriptResultChars,
      );
      // Half a JSON is worse than none: the script would fail on a
      // character instead of on the size.
      if (inner.ok && inner.output.length > _scriptResultChars) {
        return (
          ok: false,
          text:
              'The result is longer than $_scriptResultChars characters: ask '
              'for less (a filter, a page, one item).',
        );
      }
      return (ok: inner.ok, text: inner.output);
    });

    final tally =
        '[mcp_script: ${run.calls} call${run.calls == 1 ? '' : 's'}, '
        '${run.failedCalls} failed]';
    final printed = run.output.trimRight();
    if (run.ok) {
      final shown = printed.isEmpty ? '(the script printed nothing)' : printed;
      return ToolResult(
        call: call,
        // A script that caught the error of every call it made did nothing:
        // its step is not a success.
        ok: run.calls == 0 || run.failedCalls < run.calls,
        output: '${_clipped(shown, _scriptOutputChars)}\n$tally',
      );
    }
    final error = run.error.trim();
    final tail = error.length <= _scriptErrorChars
        ? error
        : '…${error.substring(error.length - _scriptErrorChars)}';
    final before = printed.isEmpty
        ? ''
        : '\nPrinted before the failure:\n'
              '${_clipped(printed, _scriptOutputChars)}';
    return ToolResult(
      call: call,
      ok: false,
      // The reason on the first line: it is the one the chat shows and the
      // autopilot compares between two segments.
      output:
          'Script failed: ${run.reason.isEmpty ? '' : '${run.reason}\n'}'
          '$tail$before\n$tally',
    );
  }

  /// Look through the on-demand MCP tools (spec 2026-11-03, «Fase 2») and
  /// add what matches to [toolLoadout]: the chat sends their schemas from
  /// the next call. A read of a catalogue in memory, so plan mode runs it
  /// too; the found tools still pass every gate when they are called.
  Future<ToolResult> _mcpSearch(AgentToolCall call) async {
    final registry = mcpRegistry;
    final loadout = toolLoadout;
    final counts = registry?.onDemandToolCounts ?? const <String, int>{};
    if (registry == null || loadout == null || counts.isEmpty) {
      return ToolResult(
        call: call,
        ok: false,
        output: 'No MCP server keeps its tools on demand in this run.',
      );
    }
    final query = call.query?.trim() ?? '';
    if (query.isEmpty) {
      return ToolResult(
        call: call,
        ok: false,
        output: 'Missing query: say in a few words what the tool should do.',
      );
    }
    final found = [
      for (final s in registry.searchOnDemand(query))
        if (_outOfScope('${(s['function'] as Map)['name']}') == null) s,
    ];
    loadout.addAll([
      for (final s in found) '${(s['function'] as Map)['name']}',
    ]);
    return ToolResult(
      call: call,
      ok: true,
      output: describeFound(query, found, counts),
    );
  }

  /// [text] cut to [limit] characters, saying so.
  static String _clipped(String text, int limit) =>
      text.length <= limit ? text : '${text.substring(0, limit)}\n…[truncated]';

  /// [text] cut to [limit] UTF-16 units with an ellipsis, stepping back one
  /// unit rather than keeping half of a surrogate pair: a lone surrogate is
  /// not valid UTF-8 and breaks the JSON that carries the preview.
  static String _clipPreview(String text, int limit) {
    if (text.length <= limit) return text;
    var end = limit;
    final last = text.codeUnitAt(end - 1);
    if (last >= 0xD800 && last <= 0xDBFF) end--;
    return '${text.substring(0, end)}…';
  }

  /// The file a write/edit targets, or the refusal: missing path, a
  /// protected file, or a path escaping the workspace. Shared so edit_file
  /// can never be looser than write_file.
  (File?, String, ToolResult?) _resolveWritable(AgentToolCall call) {
    // writeTargetOf and resolveWithin are the policy's too: what it judged
    // is exactly what is written below.
    final writeTarget = writeTargetOf(call);
    final rel = writeTarget.path;
    if (rel == null) {
      return (
        null,
        '',
        ToolResult(
          call: call,
          ok: false,
          output: writeTarget.refusal ?? 'Missing file path.',
        ),
      );
    }
    if (_namesAttached(rel)) return _resolveAttachedWritable(call, rel);
    if (_isLocked(rel)) {
      return (
        null,
        rel,
        ToolResult(
          call: call,
          ok: false,
          output: 'Refused: "$rel" is a protected project file.',
        ),
      );
    }

    final root = Directory(workspaceRoot).absolute.path;
    // Accept both a path relative to the workspace and an absolute path that
    // already points inside it (models emit either) — the [_isInside] guard
    // below still blocks anything that escapes the workspace.
    final target = File(resolveWithin(workspaceRoot, rel));
    // Reject traversal outside the workspace after resolving '..' segments.
    if (!_isInside(root, target.path)) {
      return (
        null,
        rel,
        ToolResult(
          call: call,
          ok: false,
          output: 'Refused: "$rel" is outside the workspace.',
        ),
      );
    }
    // Un link del progetto che porta in ~/.brainiac/gateway, /social o
    // /env_vault: si giudica dove la scrittura arriva davvero, non il nome
    // che ha.
    if (_secretDenied(call, target.path) case final denied?) {
      return (null, rel, denied);
    }
    // ~/.brainiac is the app's own state: read yes, write never, even
    // through a project link.
    if (isAppStatePath(target.path, home: _homeDir())) {
      return (
        null,
        rel,
        ToolResult(call: call, ok: false, output: appStateWriteRefusal),
      );
    }
    return (target, rel, null);
  }

  /// Replaces one exact, unique passage of an existing file.
  ///
  /// Every failure says what to do next, because the reader is a model
  /// that will try again: not found → read the file again; more than one
  /// match → add surrounding lines.
  Future<ToolResult> _editFile(AgentToolCall call) async {
    final (target, rel, refusal) = _resolveWritable(call);
    if (refusal != null) return refusal;
    final oldText = call.oldText ?? '';
    if (oldText.isEmpty) {
      return ToolResult(
        call: call,
        ok: false,
        output: 'Missing old_text: copy the exact passage to replace.',
      );
    }
    // Senza new_text la modifica non parte. Una risposta tagliata al tetto
    // dei token dentro new_text arriva col blocco che si legge ancora, ma
    // il campo manca: prima diventava `''` e il passaggio veniva cancellato,
    // annunciato come «Edited» (rete7, 2026-10-21). Un new_text vuoto
    // scritto apposta resta una cancellazione voluta: il parser dà null
    // solo quando la chiave non c'è.
    if (call.newText == null) {
      return ToolResult(
        call: call,
        ok: false,
        output:
            'edit_file $rel: no "new_text" arrived (the reply was cut, or '
            'the call could not be read). Nothing was changed. Send the '
            'call again with the complete new_text; for a long passage, '
            'edit it in smaller parts.',
      );
    }
    if (!await target!.exists()) {
      return ToolResult(
        call: call,
        ok: false,
        output: '"$rel" does not exist. Use write_file to create it.',
      );
    }
    final String current;
    try {
      current = await target.readAsString();
    } catch (e) {
      return ToolResult(call: call, ok: false, output: 'Read failed: $e');
    }
    final dotenv = isDotenvFileName(p.basename(target.path));
    final find = dotenv ? _restoredForEnv(target, oldText) : oldText;
    final replacement = dotenv
        ? _restoredForEnv(target, call.newText!)
        : call.newText!;
    final matches = find.allMatches(current).length;
    if (matches == 0) {
      return ToolResult(
        call: call,
        ok: false,
        output:
            'old_text not found in $rel. read_file it again and copy the '
            'passage exactly, including indentation.',
      );
    }
    if (matches > 1) {
      return ToolResult(
        call: call,
        ok: false,
        output:
            'old_text occurs $matches times in $rel. Include a few '
            'surrounding lines so it matches exactly once.',
      );
    }
    if (readOnly) {
      return ToolResult(call: call, ok: true, output: 'PLAN: would edit $rel');
    }
    final updated = current.replaceFirst(find, replacement);
    // Una modifica che lascia il file com'era non è lavoro: si dice, e non
    // si scrive (vedi [_writeFile]).
    if (updated == current) {
      return ToolResult(
        call: call,
        ok: true,
        output:
            '${ToolResult.unchangedPrefix} new_text is the same as old_text; '
            '$rel is exactly as it was.',
      );
    }
    try {
      await checkpoint?.capture(target);
      await target.writeAsString(updated);
      sourceChanges?.wroteFile(target.path);
      if (isPageFile(target.path)) _pagesWritten.add(target.path);
      return ToolResult(
        call: call,
        ok: true,
        output: await _withPublicApi('Edited $rel', target.path, updated),
      );
    } catch (e) {
      return ToolResult(call: call, ok: false, output: 'Write failed: $e');
    }
  }

  /// The run in progress's undo record, set by the caller around a run.
  /// Null = no undo for this run (background runs, tests).
  FileCheckpoint? checkpoint;

  /// Il telefono collegato (il suo id) che ha chiesto la run in corso, o
  /// null quando l'ha chiesta il PC; lo mette chi la fa partire, a ogni run,
  /// come [checkpoint].
  ///
  /// Quello che una run così pianifica (`schedule`) viene da quel telefono,
  /// come le attività che il telefono crea da sé (`automations.create`):
  /// si salva col suo tag (`withPhoneOrigin`) e in pausa, e non parte
  /// finché chi è davanti al PC non la conferma. Prima nasceva accesa e
  /// senza segno, e partiva da sola dal cron: il pannello prometteva che
  /// dal telefono le attività non partono finché non le accende il PC.
  String? phoneOrigin;

  Future<ToolResult> _writeFile(AgentToolCall call) async {
    final (resolved, rel, refusal) = _resolveWritable(call);
    if (refusal != null) return refusal;
    final target = resolved!;

    // Plan mode: report the intended change without touching disk.
    if (readOnly) {
      return ToolResult(call: call, ok: true, output: 'PLAN: would write $rel');
    }

    // Senza contenuto la scrittura non parte. Una risposta tagliata al tetto
    // dei token, o un blocco ```tool che il parser non riesce a leggere,
    // arriva senza "content": prima diventava `''`, un file di 0 byte
    // annunciato come «Wrote», che su un file esistente lo cancellava
    // (rete7, 2026-10-20). Un contenuto vuoto scritto apposta resta valido.
    final sent = call.content;
    if (sent == null) {
      return ToolResult(
        call: call,
        ok: false,
        output:
            'write_file $rel: no "content" arrived (the reply was cut, or '
            'the call could not be read). Nothing was written. Send the '
            'call again with the complete content; for a long file, write '
            'it in smaller parts with edit_file.',
      );
    }
    final content = isDotenvFileName(p.basename(target.path))
        ? _restoredForEnv(target, sent)
        : sent;
    // Prima riscrivere un file con lo stesso identico contenuto era «Wrote»
    // e contava come progresso: un modello chiuso in quel giro consumava
    // tutti gli 8 segmenti (fino a 90 minuti) prima che il tetto chiedesse.
    // Ora la scrittura non avviene e il risultato lo dice, al modello e
    // all'autopilota.
    if (await _hasExactly(target, content)) {
      return ToolResult(
        call: call,
        ok: true,
        output:
            '${ToolResult.unchangedPrefix} $rel already has exactly this '
            'content; nothing was written.',
      );
    }

    try {
      await checkpoint?.capture(target);
      await target.parent.create(recursive: true);
      await target.writeAsString(content);
      sourceChanges?.wroteFile(target.path);
      if (isPageFile(target.path)) _pagesWritten.add(target.path);
      return ToolResult(
        call: call,
        ok: true,
        output:
            await _withPublicApi('Wrote $rel', target.path, content) +
            (isDotenvFileName(p.basename(target.path))
                ? _placeholderNote(content)
                : ''),
      );
    } catch (e) {
      return ToolResult(call: call, ok: false, output: 'Write failed: $e');
    }
  }

  /// [output] of a write, with [typeApi]: the file's public API now when
  /// other project files import it (F7 spec §4.4 b), so callers are not
  /// written against an API rewritten a step before. [content] is what the
  /// file holds after the write.
  Future<String> _withPublicApi(
    String output,
    String absolutePath,
    String content,
  ) async {
    final notes = typeApi;
    if (notes == null) return output;
    try {
      final note = await notes.afterWrite(absolutePath, content);
      return note == null ? output : '$output\n$note';
    } catch (_) {
      // Una nota che non riesce non cambia la scrittura, già fatta.
      return output;
    }
  }

  /// [target] contiene già, byte per byte, [content] in UTF-8 (quello che
  /// `writeAsString` scriverebbe). Un file che non si legge non è uguale.
  static Future<bool> _hasExactly(File target, String content) async {
    try {
      if (!await target.exists()) return false;
      final want = utf8.encode(content);
      if (await target.length() != want.length) return false;
      final have = await target.readAsBytes();
      for (var i = 0; i < want.length; i++) {
        if (have[i] != want[i]) return false;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<ToolResult> _runCommand(AgentToolCall call) async {
    final command = call.command?.trim();
    if (command == null || command.isEmpty) {
      return ToolResult(call: call, ok: false, output: 'Missing command.');
    }

    final check = _guard.assess(command);
    if (check.isDangerous) {
      return ToolResult(
        call: call,
        ok: false,
        output: 'Blocked destructive command (${check.reason}): $command',
      );
    }

    // Un comando che nomina un file con credenziali non si esegue: il suo
    // output (un `grep` su un `.env`) andrebbe in chat e al modello. Vale
    // anche in plan mode, dove il comando non parte comunque.
    final credentials = credentialFileRefusal(command);
    if (credentials != null) {
      policyRefusals.add(credentials);
      return ToolResult(call: call, ok: false, output: credentials);
    }

    // Plan mode: report the intended command without running it.
    if (readOnly) {
      return ToolResult(
        call: call,
        ok: true,
        output: 'PLAN: would run `$command`',
      );
    }

    // Un push o un `gh` che scrive esce dalla macchina a nome della
    // persona: lo conferma lei (spec 2026-11-05 §4.5), anche scritto a mano.
    // Una run non presidiata non arriva qui: il perimetro lo rifiuta prima.
    if (publishesOutward(command)) {
      final refused = await _confirmPublication(call, command);
      if (refused != null) return refused;
    } else if (putsOnline(command)) {
      final refused = await _confirmDrafts(call, command);
      if (refused != null) return refused;
    }

    final refusal = await _secondOpinion(call, command);
    if (refusal != null) return refusal;

    try {
      final timed = _timedRun;
      final result =
          await (timed != null ? timed(command, commandTimeout) : _run(command))
              .timeout(commandTimeout + const Duration(seconds: 3));
      final out = result.combined;
      if (result.ok) {
        return ToolResult(call: call, ok: true, output: out);
      }
      // Il codice va detto al modello: senza, legge un output di errore
      // marcato «[OK]» e prosegue come se avesse funzionato.
      return ToolResult(
        call: call,
        ok: false,
        output: out.isEmpty
            ? 'Command exited with code ${result.exitCode}: $command'
            : 'Command exited with code ${result.exitCode}.\n$out',
      );
    } on TimeoutException {
      return ToolResult(
        call: call,
        ok: false,
        output:
            'Command timed out after ${commandTimeout.inSeconds}s '
            '(did not terminate): $command',
      );
    } catch (e) {
      return ToolResult(call: call, ok: false, output: 'Command failed: $e');
    } finally {
      // Partito, il comando può aver scritto ovunque sotto la cartella,
      // anche se poi è fallito o è andato oltre il tempo.
      sourceChanges?.ranIn(Directory(workspaceRoot).absolute.path);
    }
  }

  /// The person's yes to a command that publishes, or the refusal to
  /// report. Nobody to ask is a refusal: a publication never goes out on
  /// its own.
  Future<ToolResult?> _confirmPublication(
    AgentToolCall call,
    String command,
  ) async {
    final drafts = _draftsNote();
    final reason =
        'pubblica fuori da questa macchina a tuo nome (GitHub o un altro '
        'remote): resta, e Annulla non lo toglie'
        '${drafts.isEmpty ? '' : '. $drafts'}';
    final confirm = confirmRiskyCommand;
    if (confirm == null) {
      return ToolResult(
        call: call,
        ok: false,
        output:
            'Not run: publishing ($command) needs a person to confirm it, '
            'and nobody can here. Say what is ready to publish instead.',
      );
    }
    if (await confirm(command, reason)) return null;
    return ToolResult(
      call: call,
      ok: false,
      output:
          'The user declined publishing: $command. Do not retry it; say '
          'what is ready and leave the push to them.',
    );
  }

  String _draftsNote() =>
      draftImagesNote(draftImages(Directory(workspaceRoot).absolute.path));

  /// A deploy with pictures of someone else still marked as draft: the
  /// person decides, and with nobody to ask it does not start.
  Future<ToolResult?> _confirmDrafts(AgentToolCall call, String command) async {
    final drafts = _draftsNote();
    if (drafts.isEmpty) return null;
    final confirm = confirmRiskyCommand;
    if (confirm != null && await confirm(command, drafts)) return null;
    return ToolResult(
      call: call,
      ok: false,
      output:
          'Not run: the project has draft pictures from other sites, to '
          'replace or get authorised before it goes online '
          '($kImageCreditsPath). Replace them with action "search" of the '
          'images tool, or leave the publishing to the user.',
    );
  }

  /// Asks [assessRisk] about [command] and, when it is flagged, the person.
  /// Returns the refusal to report, or null to go ahead. An assessor that
  /// fails is ignored: the check is optional and must never block work.
  Future<ToolResult?> _secondOpinion(AgentToolCall call, String command) async {
    final assess = assessRisk;
    if (assess == null) return null;
    final String? reason;
    try {
      reason = await assess(command);
    } catch (_) {
      return null;
    }
    if (reason == null) return null;
    final confirm = confirmRiskyCommand;
    if (confirm == null) {
      return ToolResult(
        call: call,
        ok: false,
        output:
            'Not run: this command needs a person to approve it ($reason), '
            'and this run is unattended. Find a non-destructive way, e.g. '
            'edit_file instead of rewriting or deleting files.',
      );
    }
    if (await confirm(command, reason)) return null;
    return ToolResult(
      call: call,
      ok: false,
      output:
          'The user declined this command ($reason): $command. Do not retry '
          'it; find another way or ask what they prefer.',
    );
  }

  /// Folders never worth searching or listing: generated, vendored, VCS.
  static const _skipDirs = {
    '.git',
    '.dart_tool',
    'build',
    'node_modules',
    '.gradle',
    '.idea',
    'graphify-out',
    'target',
    '__pycache__',
    '.venv',
  };

  static const _maxGrepMatches = 120;
  static const _maxListEntries = 300;

  /// Resolves an optional folder inside the workspace; null path = root.
  (Directory?, String?) _resolveDir(String? rel) {
    final root = Directory(workspaceRoot).absolute.path;
    final r = (rel == null || rel.trim().isEmpty) ? '.' : rel.trim();
    final dir =
        (r.startsWith('/') ? Directory(r) : Directory('$root/$r')).absolute;
    if (!_isInside(root, dir.path) && dir.path != root) {
      return (null, 'Refused: "$r" is outside the workspace.');
    }
    if (!dir.existsSync()) return (null, 'No such folder: $r');
    return (dir, null);
  }

  /// [path] with every link and `..` resolved the way the OS does; [path]
  /// itself when it cannot be resolved.
  static String _physicalPath(String path) {
    try {
      return Directory(path).resolveSymbolicLinksSync();
    } on FileSystemException {
      return path;
    }
  }

  /// [rel] as an existing file, or null when it names no file.
  File? _resolveFile(String? rel) {
    final r = rel?.trim();
    if (r == null || r.isEmpty) return null;
    final root = Directory(workspaceRoot).absolute.path;
    final file = (r.startsWith('/') ? File(r) : File('$root/$r')).absolute;
    return file.existsSync() ? file : null;
  }

  Future<ToolResult> _listDir(AgentToolCall call) async {
    final (dir, error) = _resolveDir(call.path);
    if (dir == null) return ToolResult(call: call, ok: false, output: error!);
    if (_secretDenied(call, dir.path) case final denied?) return denied;
    final root = Directory(workspaceRoot).absolute.path;
    final entries = dir.listSync(followLinks: false)
      ..sort((a, b) => a.path.compareTo(b.path));
    final lines = <String>[];
    for (final e in entries.take(_maxListEntries)) {
      final name = e.path.substring(e.path.lastIndexOf('/') + 1);
      if (e is Directory) {
        lines.add('$name/${_skipDirs.contains(name) ? '  (skipped)' : ''}');
      } else if (e is File) {
        lines.add('$name  ${e.lengthSync()} B');
      }
    }
    if (entries.length > _maxListEntries) {
      lines.add('…${entries.length - _maxListEntries} more');
    }
    final shown = dir.path == root ? '.' : dir.path.substring(root.length + 1);
    return ToolResult(
      call: call,
      ok: true,
      output: 'Contents of $shown/:\n${lines.join('\n')}',
    );
  }

  /// `code_map`: a read, live in Plan mode too. Without a session (the
  /// sandbox, a call the block parser let through) it is not available.
  Future<ToolResult> _codeMap(AgentToolCall call) async {
    final session = _codeMapSession;
    if (session == null) {
      return ToolResult(call: call, ok: false, output: codeMapNotAvailableText);
    }
    final answer = await session.answer(call.path);
    return ToolResult(call: call, ok: answer.ok, output: answer.text);
  }

  /// The first line of a private key block: PEM's (`RSA`, `EC`,
  /// `ENCRYPTED`, `OPENSSH`… or none) as [_grep] masks it.
  static final RegExp _pemKeyBegin = RegExp(
    r'-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----',
  );

  Future<ToolResult> _grep(AgentToolCall call) async {
    final pattern = call.query?.trim() ?? '';
    if (pattern.isEmpty) {
      return ToolResult(call: call, ok: false, output: 'Missing query.');
    }
    final RegExp re;
    try {
      re = RegExp(pattern);
    } catch (e) {
      return ToolResult(call: call, ok: false, output: 'Bad pattern: $e');
    }
    // Normalized, like every path compared with it below (a trailing slash
    // in the workspace root would otherwise break the mapping).
    final root = p.normalize(Directory(workspaceRoot).absolute.path);
    final matches = <String>[];
    var truncated = false;

    // The walk goes through the physical tree (see below): a file under the
    // workspace shows relative, one that a link led out of it shows absolute.
    late final physicalRoot = _physicalPath(root);
    // Where the walk starts and the project path that led there: a hit under
    // a link is shown with the link's path, which read_file and edit_file
    // open (the physical one, outside the project, they refuse).
    String? walkedFrom;
    String? walkedAs;
    String shown(String path) {
      final from = walkedFrom, as = walkedAs;
      if (from != null && as != null) {
        if (path == from) return as;
        if (path.startsWith('$from/')) {
          return '$as${path.substring(from.length)}';
        }
      }
      for (final r in [root, physicalRoot]) {
        if (path.startsWith('$r/')) return path.substring(r.length + 1);
      }
      return path;
    }

    // Each hit is filtered as read_file filters its file (review of
    // 402cdb42, merge-1-nested-dotenv-line-rule): a key of a nested .env
    // copied into code, with no NOME= around it, is hidden when it looks
    // like one. A .env's lines keep their names, as read_file keeps them
    // (the decision of 2026-11-21): their keys are [_hideCloudKeys]'s.
    // The named rules only hide a value that may be a secret, so code that
    // names a token or a key stays as written (review of 31e8935a, cks-5).
    String hit(File e, String line) => isDotenvFileName(p.basename(e.path))
        ? line
        : scrubSecretsInCode(hideAgeSecretKeys(line));

    void searchFile(File e) {
      if (e.lengthSync() > 1024 * 1024) return;
      final List<String> lines;
      try {
        lines = e.readAsLinesSync();
      } catch (_) {
        return; // binary or unreadable: not a text match
      }
      // The lines of a private key block, BEGIN to END (or to the end of
      // the file): grep filters a hit on its own, and a body line alone,
      // or the short last one, is not seen as part of a key (review of
      // 31e8935a, cks-6). They show only as a placeholder, in any file.
      final inKey = List<bool>.filled(lines.length, false);
      var open = false;
      for (var i = 0; i < lines.length; i++) {
        if (!open && _pemKeyBegin.hasMatch(lines[i])) open = true;
        inKey[i] = open;
        if (open && lines[i].contains('-----END ')) open = false;
      }
      for (var i = 0; i < lines.length; i++) {
        if (!re.hasMatch(lines[i])) continue;
        final line = inKey[i] ? secretPlaceholder : hit(e, lines[i].trim());
        matches.add(
          '${shown(e.path)}:${i + 1}: '
          '${line.length > 200 ? '${line.substring(0, 200)}…' : line}',
        );
        if (matches.length >= _maxGrepMatches) {
          truncated = true;
          return;
        }
      }
    }

    void walk(Directory d) {
      if (truncated) return;
      for (final e in d.listSync(followLinks: false)) {
        if (truncated) return;
        final name = e.path.substring(e.path.lastIndexOf('/') + 1);
        if (e is Directory) {
          if (!_skipDirs.contains(name) &&
              appSecretRefusal(e.path, resolveLinks: false, home: _homeDir()) ==
                  null) {
            walk(e);
          }
          continue;
        }
        if (e is File &&
            appSecretRefusal(e.path, resolveLinks: false, home: _homeDir()) ==
                null) {
          searchFile(e);
        }
      }
    }

    // Un file come path cerca solo lì. Prima _resolveDir voleva una
    // cartella: «No such folder: lib/game/game_screen.dart» costò a Chat 1
    // un passo intero.
    final file = _resolveFile(call.path);
    if (file != null) {
      if (!_isInside(root, file.path)) {
        return ToolResult(
          call: call,
          ok: false,
          output: 'Refused: "${call.path!.trim()}" is outside the workspace.',
        );
      }
      if (_secretDenied(call, file.path) case final denied?) return denied;
      searchFile(file);
    } else {
      final (dir, error) = _resolveDir(call.path);
      if (dir == null) {
        return ToolResult(call: call, ok: false, output: error!);
      }
      if (_secretDenied(call, dir.path) case final denied?) return denied;
      // The walk starts from the real path of [dir], resolved once, so every
      // entry carries a physical path and the per-entry check can skip the
      // link walk (`resolveLinks: false`: cheap on big projects) yet still
      // compares with the secret folders as they are on disk. Walking the
      // raw `assets/..` would read `proj/assets/../gateway/t`, which a
      // lexical check sees as `proj/gateway/t` while the OS opens the token
      // folder.
      final real = Directory(_physicalPath(dir.path));
      if (_secretDenied(call, real.path, resolveLinks: false)
          case final denied?) {
        return denied;
      }
      // Only a lexically clean path maps back: after a link, `..` means
      // something else on disk than in the string.
      final lexical = p.normalize(dir.path);
      if (!dir.path.split('/').contains('..') &&
          lexical != root &&
          lexical.startsWith('$root/')) {
        walkedFrom = real.path;
        walkedAs = lexical.substring(root.length + 1);
      }
      walk(real);
    }
    if (matches.isEmpty) {
      return ToolResult(
        call: call,
        ok: true,
        output: 'No matches for $pattern',
      );
    }
    return ToolResult(
      call: call,
      ok: true,
      output:
          '${matches.join('\n')}'
          '${truncated ? '\n…stopped at $_maxGrepMatches matches: narrow the path or pattern' : ''}',
    );
  }

  /// La lettura di [call] in una cartella allegata: un [AttachedTarget], un
  /// [AttachedRefusal], o null se il percorso resta al progetto.
  Object? _attachedTarget(AgentToolCall call) {
    final roots = attachedRoots?.call() ?? const <AttachedRoot>[];
    if (roots.isEmpty) return null;
    final home = _homeDir();
    if (home == null) {
      return const AttachedRefusal('Refused: home folder unknown.');
    }
    return resolveAttachedPath(call.path ?? '', roots, home: home);
  }

  /// Se una scrittura nomina una cartella allegata (`@nome/…` o un percorso
  /// dentro una di loro).
  bool _namesAttached(String rel) {
    final r = rel.trim();
    if (r.startsWith('@')) return true;
    final roots = attachedRoots?.call() ?? const <AttachedRoot>[];
    if (!p.isAbsolute(r)) return false;
    final norm = p.normalize(r);
    return roots.any((c) => p.equals(c.path, norm) || p.isWithin(c.path, norm));
  }

  /// Una scrittura in una cartella allegata (fase 2, scelta della persona
  /// del 2026-12-03): solo `@nome/…`, solo nelle cartelle con la scrittura
  /// accesa, mai `.git`, la `.brainiac` di quella cartella, un file di
  /// credenziali o un link che porta fuori; una cartella in prova di una
  /// versione vecchia non si scrive. Il file restituito è il percorso vero:
  /// [checkpoint] lo cattura come ogni altro, quindi «Annulla» lo riporta.
  (File?, String, ToolResult?) _resolveAttachedWritable(
    AgentToolCall call,
    String rel,
  ) {
    ToolResult refuse(String why) =>
        ToolResult(call: call, ok: false, output: why);
    final roots = attachedRoots?.call() ?? const <AttachedRoot>[];
    final home = _homeDir();
    if (home == null) {
      return (null, rel, refuse('Refused: home folder unknown.'));
    }
    final r = rel.trim();
    if (!r.startsWith('@')) {
      final norm = p.normalize(r);
      final root = roots.firstWhere(
        (c) => p.equals(c.path, norm) || p.isWithin(c.path, norm),
      );
      return (
        null,
        rel,
        refuse(
          root.writable
              ? attachedAbsoluteWriteRefusal(root)
              : attachedWriteRefusal,
        ),
      );
    }
    final resolved = resolveAttachedPath(r, roots, home: home);
    if (resolved is AttachedRefusal) {
      return (null, rel, refuse(resolved.message));
    }
    if (resolved is! AttachedTarget) {
      return (null, rel, refuse(attachedWriteRefusal));
    }
    if (attachedWriteRefusalFor(resolved) case final why?) {
      return (null, rel, refuse(why));
    }
    if (isAppStatePath(resolved.physical, home: home)) {
      return (null, rel, refuse(appStateWriteRefusal));
    }
    if (readTimeTravelSync(resolved.root.path) != null) {
      return (
        null,
        rel,
        refuse(
          'Refused: @${resolved.root.alias} is trying an old version; '
          'the person brings it back to the present before anything is '
          'written there.',
        ),
      );
    }
    if (Directory(resolved.physical).existsSync()) {
      return (
        null,
        rel,
        refuse('Refused: "${resolved.shown}" is a folder, not a file.'),
      );
    }
    return (File(resolved.physical), resolved.shown, null);
  }

  ToolResult _readAttached(AgentToolCall call, Object target) {
    if (target is AttachedRefusal) {
      return ToolResult(call: call, ok: false, output: target.message);
    }
    final t = target as AttachedTarget;
    final file = File(t.physical);
    if (!file.existsSync()) {
      return ToolResult(
        call: call,
        ok: false,
        output: 'No such file: ${t.shown}',
      );
    }
    final String content;
    try {
      content = file.readAsStringSync();
    } catch (e) {
      return ToolResult(call: call, ok: false, output: 'Read failed: $e');
    }
    final lines = content.split('\n');
    if (lines.isNotEmpty && lines.last.isEmpty) lines.removeLast();
    final n = lines.length;
    if (n == 0) {
      return ToolResult(
        call: call,
        ok: true,
        output: 'Contents of ${t.shown} (empty)',
      );
    }
    final start = (call.startLine ?? 1).clamp(1, n);
    final end = (call.endLine ?? n).clamp(start, n);
    var k = start - 1;
    var used = 0;
    while (k < end && used + lines[k].length + 1 <= _maxFetchChars) {
      used += lines[k].length + 1;
      k++;
    }
    if (k < start) {
      final long = lines[start - 1];
      return ToolResult(
        call: call,
        ok: true,
        output:
            'Contents of ${t.shown} (line $start of $n):\n'
            '${long.substring(0, long.length < _maxFetchChars ? long.length : _maxFetchChars)}',
      );
    }
    final rest = k < end
        ? '\n…[lines ${k + 1}–$end not shown: read_file with start_line=${k + 1}]'
        : '';
    return ToolResult(
      call: call,
      ok: true,
      output:
          'Contents of ${t.shown} (lines $start–$k of $n, read-only):\n'
          '${lines.sublist(start - 1, k).join('\n')}$rest',
    );
  }

  ToolResult _listAttached(AgentToolCall call, Object target) {
    if (target is AttachedRefusal) {
      return ToolResult(call: call, ok: false, output: target.message);
    }
    final t = target as AttachedTarget;
    final dir = Directory(t.physical);
    if (!dir.existsSync()) {
      return ToolResult(
        call: call,
        ok: false,
        output: 'No such folder: ${t.shown}',
      );
    }
    final home = _homeDir()!;
    final entries = dir.listSync(followLinks: false)
      ..sort((a, b) => a.path.compareTo(b.path));
    final lines = <String>[];
    for (final e in entries.take(_maxListEntries)) {
      final name = p.basename(e.path);
      final hidden = attachedReadRefusal(e.path, home: home) != null;
      if (e is Directory) {
        lines.add(
          '$name/${hidden
              ? '  (not readable)'
              : _skipDirs.contains(name)
              ? '  (skipped)'
              : ''}',
        );
      } else if (e is File) {
        lines.add(
          hidden ? '$name  (not readable)' : '$name  ${e.lengthSync()} B',
        );
      }
    }
    if (entries.length > _maxListEntries) {
      lines.add('…${entries.length - _maxListEntries} more');
    }
    return ToolResult(
      call: call,
      ok: true,
      output: 'Contents of ${t.shown}/ (read-only):\n${lines.join('\n')}',
    );
  }

  Future<ToolResult> _grepAttached(AgentToolCall call, Object target) async {
    if (target is AttachedRefusal) {
      return ToolResult(call: call, ok: false, output: target.message);
    }
    final t = target as AttachedTarget;
    final pattern = call.query?.trim() ?? '';
    if (pattern.isEmpty) {
      return ToolResult(call: call, ok: false, output: 'Missing query.');
    }
    final RegExp re;
    try {
      re = RegExp(pattern);
    } catch (e) {
      return ToolResult(call: call, ok: false, output: 'Bad pattern: $e');
    }
    final home = _homeDir()!;
    final physicalRoot = Directory(t.root.path).resolveSymbolicLinksSync();
    String shown(String path) =>
        '@${t.root.alias}/${p.relative(path, from: physicalRoot)}';
    final matches = <String>[];
    var truncated = false;

    void searchFile(File f) {
      if (attachedReadRefusal(f.path, home: home) != null) return;
      if (f.lengthSync() > 1024 * 1024) return;
      final List<String> lines;
      try {
        lines = f.readAsLinesSync();
      } catch (_) {
        return;
      }
      var inKey = false;
      for (var i = 0; i < lines.length; i++) {
        if (!inKey && _pemKeyBegin.hasMatch(lines[i])) inKey = true;
        final keyLine = inKey;
        if (inKey && lines[i].contains('-----END ')) inKey = false;
        if (!re.hasMatch(lines[i])) continue;
        final line = keyLine
            ? secretPlaceholder
            : scrubSecretsInCode(hideAgeSecretKeys(lines[i].trim()));
        matches.add(
          '${shown(f.path)}:${i + 1}: '
          '${line.length > 200 ? '${line.substring(0, 200)}…' : line}',
        );
        if (matches.length >= _maxGrepMatches) {
          truncated = true;
          return;
        }
      }
    }

    void walk(Directory d) {
      if (truncated) return;
      for (final e in d.listSync(followLinks: false)) {
        if (truncated) return;
        final name = p.basename(e.path);
        if (e is Directory) {
          if (!_skipDirs.contains(name) &&
              attachedReadRefusal(e.path, home: home) == null) {
            walk(e);
          }
        } else if (e is File) {
          searchFile(e);
        }
      }
    }

    final type = FileSystemEntity.typeSync(t.physical, followLinks: false);
    if (type == FileSystemEntityType.file) {
      searchFile(File(t.physical));
    } else if (type == FileSystemEntityType.directory) {
      walk(Directory(t.physical));
    } else {
      return ToolResult(
        call: call,
        ok: false,
        output: 'No such path: ${t.shown}',
      );
    }
    if (matches.isEmpty) {
      return ToolResult(
        call: call,
        ok: true,
        output: 'No matches for $pattern',
      );
    }
    return _redacted(
      ToolResult(
        call: call,
        ok: true,
        output:
            '${matches.join('\n')}'
            '${truncated ? '\n…stopped at $_maxGrepMatches matches: narrow the path or pattern' : ''}',
      ),
    );
  }

  Future<ToolResult> _readFile(AgentToolCall call) async {
    final rel = call.path?.trim();
    if (rel == null || rel.isEmpty) {
      return ToolResult(call: call, ok: false, output: 'Missing file path.');
    }
    final root = Directory(workspaceRoot).absolute.path;
    final target =
        (rel.startsWith('/') ? File(rel) : File('$root/$rel')).absolute;
    if (!_isInside(root, target.path)) {
      return ToolResult(
        call: call,
        ok: false,
        output: 'Refused: "$rel" is outside the workspace.',
      );
    }
    if (_secretDenied(call, target.path) case final denied?) return denied;
    if (!target.existsSync()) {
      return ToolResult(call: call, ok: false, output: 'No such file: $rel');
    }
    final String content;
    try {
      content = target.readAsStringSync();
    } catch (e) {
      return ToolResult(call: call, ok: false, output: 'Read failed: $e');
    }
    final lines = content.split('\n');
    if (lines.isNotEmpty && lines.last.isEmpty) lines.removeLast();
    final n = lines.length;
    if (n == 0) {
      return ToolResult(
        call: call,
        ok: true,
        output: 'Contents of $rel (empty)',
      );
    }
    final start = (call.startLine ?? 1).clamp(1, n + 1);
    final end = (call.endLine ?? n).clamp(1, n);
    if (start > n || start > end) {
      return ToolResult(
        call: call,
        ok: false,
        output:
            'read_file: start_line ${call.startLine} is past '
            '${start > n ? 'the end of $rel ($n lines)' : 'end_line $end'}.',
      );
    }
    // Righe intere fino al tetto, e l'intestazione dice sempre quali sono:
    // prima un taglio a metà riga col solo «…[truncated]», e il modello non
    // sapeva da dove riprendere. Le righe non sono numerate una per una,
    // così il testo copiato in old_text di edit_file resta esatto.
    var k = start - 1;
    var used = 0;
    while (k < end && used + lines[k].length + 1 <= _maxFetchChars) {
      used += lines[k].length + 1;
      k++;
    }
    // Una sola riga più lunga del tetto (un file minificato): se ne mostra
    // l'inizio, e il segno lo dice — senza, «lines 1–1 of 1» faceva credere
    // al modello di avere il file intero. Qui è lunga almeno quanto il
    // tetto, altrimenti il ciclo sopra l'avrebbe presa.
    final long = k < start ? lines[start - 1] : null;
    final shown = long == null
        ? lines.sublist(start - 1, k).join('\n')
        : long.substring(0, _maxFetchChars);
    if (k < start) k = start;
    final notes = [
      if (long != null && long.length > _maxFetchChars)
        'the rest of line $start (${long.length - _maxFetchChars} chars) '
            'not shown',
      if (k < end)
        'lines ${k + 1}–$end not shown: read_file with start_line=${k + 1}',
    ];
    final rest = notes.isEmpty ? '' : '\n…[${notes.join('; ')}]';
    return ToolResult(
      call: call,
      ok: true,
      output: 'Contents of $rel (lines $start–$k of $n):\n$shown$rest',
    );
  }

  Future<ToolResult> _fetchUrl(AgentToolCall call) async {
    final url = call.url?.trim();
    if (url == null || url.isEmpty) {
      return ToolResult(call: call, ok: false, output: 'Missing url.');
    }
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return ToolResult(
        call: call,
        ok: false,
        output: 'Only http/https URLs can be fetched: $url',
      );
    }
    final fetch = _fetch;
    if (fetch == null) {
      return ToolResult(
        call: call,
        ok: false,
        output: 'Internet fetching is not available in this context.',
      );
    }
    try {
      final body = await fetch(url).timeout(commandTimeout);
      final out = body.length > _maxFetchChars
          ? '${body.substring(0, _maxFetchChars)}\n…[truncated ${body.length - _maxFetchChars} chars]'
          : body;
      return ToolResult(call: call, ok: true, output: out);
    } on TimeoutException {
      return ToolResult(call: call, ok: false, output: 'Fetch timed out: $url');
    } catch (e) {
      return ToolResult(call: call, ok: false, output: 'Fetch failed: $e');
    }
  }

  Future<ToolResult> _webSearch(AgentToolCall call) async {
    final query = call.query?.trim();
    if (query == null || query.isEmpty) {
      return ToolResult(call: call, ok: false, output: 'Missing search query.');
    }
    final search = _search;
    if (search == null) {
      return ToolResult(
        call: call,
        ok: false,
        output: 'Web search is not available in this context.',
      );
    }
    try {
      final out = await search(query).timeout(commandTimeout);
      return ToolResult(
        call: call,
        ok: true,
        output: out.isEmpty ? 'No results for "$query".' : out,
      );
    } on TimeoutException {
      return ToolResult(
        call: call,
        ok: false,
        output: 'Search timed out: $query',
      );
    } catch (e) {
      return ToolResult(call: call, ok: false, output: 'Search failed: $e');
    }
  }

  Future<ToolResult> _systemStatus(AgentToolCall call) async {
    final probe = _status;
    if (probe == null) {
      return ToolResult(
        call: call,
        ok: false,
        output: 'System status is not available in this context.',
      );
    }
    try {
      final out = await probe().timeout(commandTimeout);
      return ToolResult(
        call: call,
        ok: true,
        output: out.isEmpty ? 'No status available.' : out,
      );
    } on TimeoutException {
      return ToolResult(
        call: call,
        ok: false,
        output: 'Status probe timed out.',
      );
    } catch (e) {
      return ToolResult(
        call: call,
        ok: false,
        output: 'Status probe failed: $e',
      );
    }
  }

  /// QA gate: analyze (and test, when a test/ folder exists) the Dart project
  /// at `call.path` (relative to the workspace; defaults to the workspace
  /// root, else its single project subfolder). Deterministic by design — the
  /// model cannot "pretend" it verified: this runs the real toolchain and
  /// reports the real outcome.
  ///
  /// Public (not just via [execute]) so the runner's done-gate and tests can
  /// exercise it directly.
  ///
  /// Red, with [typeApi]: the API of the types its errors name follows the
  /// first error (F7 spec §4.4), so the QA gate's nudge carries it too.
  Future<ToolResult> verify(AgentToolCall call) async {
    final result = _hideGatewaySecrets(
      _redacted(await _verify(call), commandShapes: true),
    );
    final notes = typeApi;
    if (notes == null || result.ok || readOnly) return result;
    final projectDir = _resolveProjectDir(call.path);
    if (projectDir == null || !notes.covers(projectDir)) return result;
    try {
      final annotated = await notes.annotate(result.output);
      if (identical(annotated, result.output)) return result;
      return ToolResult(call: result.call, ok: false, output: annotated);
    } catch (_) {
      // Le note aiutano, non decidono: un guasto lascia la verify com'era.
      return result;
    }
  }

  Future<ToolResult> _verify(AgentToolCall call) async {
    final projectDir = _resolveProjectDir(call.path);
    if (projectDir == null) {
      return ToolResult(
        call: call,
        ok: false,
        output:
            'verify: no recognizable project found (no toolchain marker — '
            'pubspec, package.json, pom/gradle, pyproject/requirements, '
            'CMake/Makefile, go.mod, Cargo.toml, .asm — in the workspace or '
            'its direct subfolders). Pass {"tool":"verify","path":"<project '
            'folder>"} pointing at the project root.',
      );
    }

    final kind = detectProjectKind(projectDir);

    if (readOnly) {
      return ToolResult(
        call: call,
        ok: true,
        output:
            'PLAN: would verify ${_relativeLabel(projectDir)} '
            '(${kind.label} toolchain gate)',
      );
    }

    // A project created from a recipe declares its own check (FastAPI:
    // ruff + pytest, Vite: the build): it wins over the kind's default.
    final declared = ProjectManifest.load(projectDir)?.verify;
    if (declared != null && declared.trim().isNotEmpty) {
      return _verifyGate(
        call,
        kind,
        'cd ${shellQuote(projectDir)} && $declared',
      );
    }

    if (kind != ProjectKind.flutter && kind != ProjectKind.dart) {
      // Senza manifest, il check dello stack rilevato prima di quello del
      // linguaggio: «npm test» falliva sempre su un progetto Vite che non lo
      // definisce, e «./gradlew test || mvn -q test» su uno Spring Boot col
      // solo wrapper Maven, con mvn che qui non c'è.
      final stack = detectStack(projectDir)?.verify;
      if (stack != null) {
        return _verifyGate(
          call,
          kind,
          'cd ${shellQuote(projectDir)} && $stack',
        );
      }
      return _verifyPolyglot(call, projectDir, kind);
    }

    // SECURITY: projectDir is model-influenced (the model can create a
    // folder with any name via write_file). Single-quote it so shell
    // metacharacters in the path can never break out of the command string.
    final cd = 'cd ${_shellSingleQuote(projectDir)}';

    final buf = StringBuffer();
    var allGreen = true;
    try {
      // Resolve packages when they are missing or stale (pubspec newer than
      // the resolved config), otherwise `--no-pub` analyze/test would fail
      // for the wrong reason after a dependency change.
      if (_needsPubGet(projectDir)) {
        final pubOut = await _runGuarded(
          '$cd && flutter pub get 2>&1',
        ).timeout(verifyTimeout + const Duration(seconds: 3));
        if (!pubOut.ok) {
          return ToolResult(
            call: call,
            ok: false,
            output: 'PUB GET: FAILED\n${_tail(pubOut.combined)}',
          );
        }
      }

      final analyzeOut = await _runGuarded(
        '$cd && flutter analyze --no-pub 2>&1',
      ).timeout(verifyTimeout + const Duration(seconds: 3));
      // `flutter analyze` esce non-zero quando trova problemi: è il verdetto
      // del toolchain, non una frase da cercare nell'output.
      allGreen = analyzeOut.ok;
      buf.writeln(
        analyzeOut.ok
            ? 'ANALYZE: passed'
            : 'ANALYZE: FAILED\n'
                  '${compactAnalyzeOutput(analyzeOut.combined) ?? _tail(analyzeOut.combined)}',
      );

      final testDir = Directory('$projectDir/test');
      final hasTests =
          testDir.existsSync() &&
          testDir
              .listSync(recursive: true)
              .any((e) => e is File && e.path.endsWith('_test.dart'));
      if (hasTests) {
        final testOut = await _runGuarded(
          '$cd && flutter test --no-pub 2>&1',
        ).timeout(verifyTimeout + const Duration(seconds: 3));
        allGreen = allGreen && testOut.ok;
        buf.writeln(
          testOut.ok
              ? 'TEST: passed'
              : 'TEST: FAILED\n'
                    '${compactTestOutput(testOut.combined, projectDir: projectDir) ?? _tail(testOut.combined)}',
        );
      } else {
        buf.writeln(
          'TEST: none found — add a smoke test (test/smoke_test.dart) that '
          'pumps the home widget: it catches runtime layout crashes that '
          'analyze cannot see.',
        );
      }
    } on _GuardRejected catch (e) {
      return ToolResult(call: call, ok: false, output: e.message);
    } on TimeoutException {
      return ToolResult(
        call: call,
        ok: false,
        output:
            'verify timed out after ${verifyTimeout.inMinutes} min in '
            '${_relativeLabel(projectDir)}.',
      );
    } catch (e) {
      return ToolResult(call: call, ok: false, output: 'verify failed: $e');
    }

    return ToolResult(call: call, ok: allGreen, output: buf.toString().trim());
  }

  /// True when packages are unresolved or the manifest changed after the
  /// last resolution — either makes `--no-pub` analyze/test lie.
  bool _needsPubGet(String projectDir) {
    final config = File('$projectDir/.dart_tool/package_config.json');
    if (!config.existsSync()) return true;
    final pubspec = File('$projectDir/pubspec.yaml');
    if (!pubspec.existsSync()) return false;
    return pubspec.lastModifiedSync().isAfter(config.lastModifiedSync());
  }

  /// Runs a verify sub-command through the same [CommandGuard] as the `run`
  /// tool, so a poisoned path or command can never reach the shell. Throws
  /// [_GuardRejected] if the guard blocks it.
  /// Verify for non-Dart toolchains: the kind's own gate command (tests /
  /// vet), or the build as the gate where no test convention exists (asm —
  /// "it assembles" is the only automated signal). Il verdetto è il codice
  /// di uscita del gate: prima serviva un marcatore VERIFY_OK stampato in
  /// coda, perché il runner il codice non lo riportava.
  Future<ToolResult> _verifyPolyglot(
    AgentToolCall call,
    String projectDir,
    ProjectKind kind,
  ) async {
    // Raw path: verifyCommandForKind/commandsForKind quote it themselves
    // (POSIX single quotes), so `$(...)` in a model-created folder name is
    // inert. Pre-quoting here produced `cd ''path''` — accidental, and it
    // corrupted any path with an apostrophe.
    final gate =
        verifyCommandForKind(kind, projectDir) ??
        commandsForKind(kind, projectDir).build?.replaceFirst('exec ', '');
    return _verifyGate(call, kind, gate, projectDir: projectDir);
  }

  /// What a creative project has in `exports/`, for the check that has no
  /// command to run: the finished files are the only fact there is. Empty
  /// for every other project.
  String _creativeDelivery(String projectDir) {
    if (ProjectManifest.load(projectDir)?.type != AppType.creative.name) {
      return '';
    }
    final names = <String>[];
    try {
      for (final e in Directory(
        p.join(projectDir, 'exports'),
      ).listSync(followLinks: false)) {
        final name = p.basename(e.path);
        if (e is File && !name.startsWith('.')) names.add(name);
      }
    } on FileSystemException {
      // No folder: nothing finished.
    }
    if (names.isEmpty) {
      return '\n$nothingDeliveredLine: what brief.md asks to deliver is not '
          'made yet. If that is the task, go on and make it; if not, say in '
          'the summary that it is still to do.';
    }
    names.sort();
    return '\nexports/ holds: ${names.take(8).join(', ')}'
        '${names.length > 8 ? ', …' : ''}.';
  }

  /// Runs [gate] (guarded) as the QA gate; null = no automated check.
  Future<ToolResult> _verifyGate(
    AgentToolCall call,
    ProjectKind kind,
    String? gate, {
    String? projectDir,
  }) async {
    if (gate == null) {
      return ToolResult(
        call: call,
        ok: true,
        output:
            'VERIFY (${kind.label}): no automated toolchain gate exists — '
            'treat the work as UNVERIFIED and say so in the summary.'
            '${projectDir == null ? '' : _creativeDelivery(projectDir)}',
      );
    }
    try {
      final out = await _runGuarded(
        '{ $gate; } 2>&1',
      ).timeout(verifyTimeout + const Duration(seconds: 3));
      // The gate itself, not just «verify»: a run declared to need the
      // project's check (requiredQa) is held to the command that ran.
      executedCommands.add((command: gate, ok: out.ok));
      return ToolResult(
        call: call,
        ok: out.ok,
        output: out.ok
            ? 'VERIFY (${kind.label}): passed'
            : 'VERIFY (${kind.label}): FAILED (exit ${out.exitCode})\n'
                  '${_tail(out.combined)}',
      );
    } on TimeoutException {
      return ToolResult(
        call: call,
        ok: false,
        output: 'VERIFY (${kind.label}): timed out.',
      );
    } on _GuardRejected catch (e) {
      return ToolResult(call: call, ok: false, output: e.message);
    } catch (e) {
      return ToolResult(
        call: call,
        ok: false,
        output: 'VERIFY (${kind.label}): failed to run: $e',
      );
    }
  }

  Future<ProcessRunResult> _runGuarded(String command) {
    final check = _guard.assess(command);
    if (check.isDangerous) {
      throw _GuardRejected(
        'verify: blocked a command (${check.reason}). This should not happen '
        'with a normal project path — check for shell metacharacters in the '
        'folder name.',
      );
    }
    // Col tempo massimo dentro il runner: la sandbox chiude l'albero dei
    // processi allo scadere (come `run`), non lo lascia girare.
    final timed = _timedRun;
    return timed != null ? timed(command, verifyTimeout) : _run(command);
  }

  /// Wraps [value] in single quotes for safe shell interpolation: everything
  /// inside single quotes is literal, and an embedded `'` is closed, escaped,
  /// and reopened (`'\''`).
  static String _shellSingleQuote(String value) =>
      "'${value.replaceAll("'", r"'\''")}'";

  /// Whether `verify` could find anything at all in the workspace: the root
  /// or one of its direct subfolders is a recognizable project. False for a
  /// chat with no project whose sandbox holds no app: there the QA gate has
  /// nothing to wait for.
  bool get workspaceHasProject {
    final root = Directory(workspaceRoot).absolute.path;
    bool isProject(String dir) => detectProjectKind(dir) != ProjectKind.unknown;
    if (isProject(root)) return true;
    final rootDir = Directory(root);
    if (!rootDir.existsSync()) return false;
    try {
      return rootDir.listSync().whereType<Directory>().any(
        (d) => isProject(d.absolute.path),
      );
    } on FileSystemException {
      // Unreadable sandbox: assume there may be code, so the gate still asks.
      return true;
    }
  }

  /// The Dart project to verify: an explicit path (must contain pubspec.yaml),
  /// else the workspace root, else the single direct subfolder with a pubspec
  /// (the sandbox pattern: the agent builds each app in its own subfolder).
  String? _resolveProjectDir(String? relPath) {
    final root = Directory(workspaceRoot).absolute.path;
    bool isProject(String dir) => detectProjectKind(dir) != ProjectKind.unknown;

    if (relPath != null && relPath.trim().isNotEmpty) {
      final target = Directory(
        relPath.startsWith('/') ? relPath : '$root/${relPath.trim()}',
      ).absolute.path;
      if (!_isInside(root, target)) return null;
      return isProject(target) ? target : null;
    }
    if (isProject(root)) return root;
    final rootDir = Directory(root);
    // The sandbox can be deleted out from under a cached provider; listing a
    // missing directory throws, and this runs before verify()'s try/catch.
    if (!rootDir.existsSync()) return null;
    final candidates = rootDir
        .listSync()
        .whereType<Directory>()
        .where((d) => isProject(d.absolute.path))
        .toList();
    return candidates.length == 1 ? candidates.first.absolute.path : null;
  }

  /// Stable per-project key for the QA gate: the top-level path segment
  /// relative to the workspace (the app subfolder in sandbox mode), or '.'
  /// for a file at the workspace root / an unspecified target. The runner
  /// keys "code changed here" and "verified here" the same way, so verifying
  /// a sibling app can't clear the gate for the one that actually changed.
  String projectKey(String? relOrAbsPath) {
    if (relOrAbsPath == null || relOrAbsPath.trim().isEmpty) return '.';
    final root = Directory(workspaceRoot).absolute.path;
    var p = relOrAbsPath.trim().replaceAll('\\', '/');
    if (p.startsWith(root)) p = p.substring(root.length);
    p = p.replaceFirst(RegExp(r'^\./'), '').replaceFirst(RegExp(r'^/+'), '');
    final seg = p.split('/').firstWhere((s) => s.isNotEmpty, orElse: () => '.');
    return seg;
  }

  String _relativeLabel(String dir) {
    final root = Directory(workspaceRoot).absolute.path;
    return dir == root ? '.' : dir.replaceFirst('$root/', '');
  }

  /// Last chunk of a toolchain output — errors live at the end; the model
  /// doesn't need the whole scroll-back.
  static String _tail(String out, [int max = 1600]) {
    final t = out.trim();
    return t.length <= max ? t : '…${t.substring(t.length - max)}';
  }

  /// Whether [rel] is one of the [lockedFiles], however it is written:
  /// compared as the shared resolver resolves it, relative to the workspace,
  /// so `lib/../lib/main.dart`, `lib//main.dart` and an absolute path to the
  /// same file are the locked file too. A backslash counts as a separator
  /// here (it always did): refusing `lib\main.dart` costs nothing.
  bool _isLocked(String rel) {
    if (lockedFiles.isEmpty) return false;
    final base = p.normalize(p.absolute(workspaceRoot));
    for (final candidate in {rel, rel.replaceAll('\\', '/')}) {
      final relative = p.relative(
        resolveWithin(workspaceRoot, candidate),
        from: base,
      );
      if (lockedFiles.contains(relative)) return true;
    }
    return false;
  }

  bool _isInside(String root, String candidate) {
    final normalizedRoot = root.endsWith('/') ? root : '$root/';
    final resolved = _collapse(candidate);
    return resolved == root || resolved.startsWith(normalizedRoot);
  }

  /// Collapses '.' and '..' segments so traversal cannot escape the root.
  String _collapse(String path) {
    final parts = path.split('/');
    final stack = <String>[];
    for (final part in parts) {
      if (part == '..') {
        if (stack.isNotEmpty) stack.removeLast();
      } else if (part != '.' && part.isNotEmpty) {
        stack.add(part);
      }
    }
    return '/${stack.join('/')}';
  }
}

/// L'output di `flutter analyze` con ogni errore, prima di tutto: poi
/// warning e info fino a [maxOthers], quanti ne restano, e la riga «N issues
/// found». Prima la verify ne teneva gli ultimi 1.600 caratteri: su 26
/// problemi se ne vedevano 9, e gli errori in cima (quelli che rompevano la
/// build) sparivano. Null quando [out] non sembra output dell'analyzer —
/// allora resta la coda.
String? compactAnalyzeOutput(String out, {int maxOthers = 20}) {
  final issue = RegExp(r'^\s*(error|warning|info) • ');
  final errors = <String>[];
  final warnings = <String>[];
  final infos = <String>[];
  String? summary;
  for (final raw in out.split('\n')) {
    final m = issue.firstMatch(raw);
    if (m == null) {
      if (RegExp(r'^\d+ issues? found').hasMatch(raw.trim())) {
        summary = raw.trim();
      }
      continue;
    }
    switch (m.group(1)) {
      case 'error':
        errors.add(raw.trim());
      case 'warning':
        warnings.add(raw.trim());
      default:
        infos.add(raw.trim());
    }
  }
  if (errors.isEmpty && warnings.isEmpty && infos.isEmpty) return null;
  final others = [...warnings, ...infos];
  final more = others.length - maxOthers;
  return [
    ...errors,
    ...others.take(maxOthers),
    if (more > 0) '…and $more more (warning/info)',
    ?summary,
  ].join('\n');
}

/// L'output di `flutter test` con i test falliti, non quelli che passano:
/// ogni riga `MM:SS +N -M: nome [E]` con il suo blocco indentato (fino a 12
/// righe, la prima parte del messaggio), poi la riga finale e il blocco
/// «Failing tests:». Prima la verify ne teneva gli ultimi 1.600 caratteri:
/// righe di avanzamento di test verdi e il riepilogo, gli `[E]` fuori — e un
/// «TEST: FAILED» che non nominava nessun test. Al più [maxTests] test; gli
/// altri sono contati («…and N more failing tests»). Null quando [out] non è
/// output di `flutter test` o non ha nessun test fallito da mostrare (un
/// crash, un timeout): allora resta la coda.
///
/// Il marcatore ` [E]` non si taglia mai: [classifyVerify] conta i test da
/// lì. Una riga troppo lunga (il percorso assoluto, il nome lungo come una
/// frase) cede prima il percorso, poi la fine del nome. Con [projectDir] i
/// percorsi sono relativi al progetto.
///
/// Un `testWidgets` fallito scrive l'eccezione NON indentata PRIMA della riga
/// `[E]`, e sotto dice solo «Test failed. See exception logs above.»: in quel
/// caso il digest porta le prime righe dell'eccezione (senza lo stack) al
/// posto del rimando.
String? compactTestOutput(String out, {int maxTests = 10, String? projectDir}) {
  String shorten(String s) => projectDir == null
      ? s
      : s.replaceAll('file://$projectDir/', '').replaceAll('$projectDir/', '');
  final lines = out.split('\n').map((l) => l.trimRight()).toList();
  var sawProgress = false;
  String? summary;
  final failed = <_FailedTest>[];
  final failingBlock = <String>[];
  var inFailing = false;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (inFailing) {
      if (line.startsWith(' ') && line.trim().isNotEmpty) {
        failingBlock.add(line);
        continue;
      }
      if (line.trim().isEmpty) continue;
      inFailing = false;
    }
    if (line == 'Failing tests:') {
      inFailing = true;
      continue;
    }
    if (!_testProgress.hasMatch(line)) continue;
    sawProgress = true;
    final e = testFailureLine.firstMatch(line);
    if (e == null) {
      if (_testSummary.hasMatch(line)) summary = line;
      continue;
    }
    final block = <String>[];
    for (var j = i + 1; j < lines.length; j++) {
      final next = lines[j];
      if (next.trim().isEmpty) continue;
      if (!next.startsWith(' ')) break;
      if (block.length < _testBlockLines) {
        block.add(_clipLine(_blockLine(shorten(next))));
      }
    }
    // Il rimando «See exception logs above» c'è se sopra c'è l'eccezione da
    // portare qui; senza, resta com'è.
    final pointed = block.any(_pointsAtLogs);
    final exception = pointed
        ? _exceptionAbove(lines, i, shorten)
        : const <String>[];
    final captured = e.group(1)!;
    final (:file, :name) = splitTestName(captured);
    final head = line.substring(0, line.length - captured.length - 4);
    failed.add(
      _FailedTest(
        _failureLine(
          head,
          file == null ? null : shorten(file),
          file == null ? shorten(name) : name,
        ),
        name,
        exception.isEmpty ? block : [...exception, ...block.where(_notPointer)],
      ),
    );
  }
  if (!sawProgress || (failed.isEmpty && failingBlock.isEmpty)) return null;

  final shown = failed.take(maxTests).toList();
  final hidden = failed.length - shown.length;
  // Il blocco elenca i test falliti con percorso e nome: tengo le voci dei
  // test mostrati, così si leggono insieme. Se nessuna corrisponde, le prime
  // [maxTests] del blocco.
  final names = {for (final t in shown) t.name};
  var listed = [
    for (final l in failingBlock)
      if (names.any((n) => l.endsWith(': $n'))) l,
  ];
  if (listed.isEmpty) listed = failingBlock.take(maxTests).toList();
  return [
    for (final t in shown) ...[t.line, ...t.block],
    if (hidden > 0) moreFailingTestsLine(hidden),
    ?summary,
    if (failingBlock.isNotEmpty) ...[
      '',
      'Failing tests:',
      for (final l in listed) shorten(l),
    ],
  ].join('\n');
}

/// La riga `[E]` di un test fallito, di al più [_lineMax] caratteri e sempre
/// con il suo ` [E]`: se non ci sta, il percorso si accorcia ai suoi ultimi
/// segmenti (al più un terzo della riga), poi il nome finisce con «…».
String _failureLine(String head, String? file, String name) {
  const marker = ' [E]';
  var path = file == null ? '' : '$file: ';
  var shownName = name;
  final room = _lineMax - head.length - marker.length;
  if (path.length + shownName.length > room) {
    final pathRoom = room ~/ 3;
    if (path.length > pathRoom) {
      var tail = path.substring(path.length - (pathRoom - 1));
      final slash = tail.indexOf('/');
      if (slash >= 0) tail = tail.substring(slash);
      path = '…$tail';
    }
    final nameRoom = room - path.length;
    if (shownName.length > nameRoom) {
      shownName = '${shownName.substring(0, nameRoom - 1)}…';
    }
  }
  return '$head$path$shownName$marker';
}

/// Il rimando di un `testWidgets` fallito all'eccezione che ha già stampato.
bool _pointsAtLogs(String line) => line.contains('See exception logs above');
bool _notPointer(String line) => !_pointsAtLogs(line);

/// Una riga `Compilation failed for testPath=ASSOLUTO: RELATIVO:R:C: Error:
/// …` perde il `testPath=ASSOLUTO: `: il percorso mangia la riga e il primo
/// errore finirebbe fuori dal taglio.
String _blockLine(String line) => line.replaceFirst(
  RegExp(r'Compilation failed for testPath=.*?\.dart: '),
  'Compilation failed: ',
);

/// I blocchi `══╡ EXCEPTION CAUGHT BY … ╞══` che `flutter test` ha scritto
/// tra la riga di avanzamento precedente e la riga `[E]` alla posizione
/// [end]: di ognuno le prime righe del messaggio e la riga di test su cui
/// l'attesa è fallita, senza lo stack. Al più [_exceptionLines] righe, già
/// indentate come il resto del blocco.
List<String> _exceptionAbove(
  List<String> lines,
  int end,
  String Function(String) shorten,
) {
  var from = end;
  while (from > 0 && !_testProgress.hasMatch(lines[from - 1])) {
    from--;
  }
  // Subito dopo la riga precedente c'è, indentato, il blocco del test
  // fallito prima: non è di questo.
  while (from < end &&
      (lines[from].trim().isEmpty || lines[from].startsWith(' '))) {
    from++;
  }
  final out = <String>[];
  for (var i = from; i < end; i++) {
    if (!lines[i].startsWith('══╡ EXCEPTION CAUGHT')) continue;
    final body = <String>[];
    var shownHead = 0;
    var inStack = false;
    for (i++; i < end && !_ruleLine.hasMatch(lines[i]); i++) {
      final t = lines[i];
      if (t.trim().isEmpty) {
        inStack = false;
        continue;
      }
      if (t.startsWith('When the exception was thrown')) {
        inStack = true;
        continue;
      }
      if (inStack || _stackFrame.hasMatch(t)) continue;
      if (t.startsWith('The test description was')) break;
      if (t.startsWith('This was caught by the test expectation')) {
        body.add('  $t');
        if (i + 1 < end) body.add('  ${shorten(lines[i + 1].trim())}');
        i++;
        continue;
      }
      if (shownHead < _exceptionHeadLines) {
        body.add('  ${shorten(t)}');
        shownHead++;
      }
    }
    while (i < end && !_ruleLine.hasMatch(lines[i])) {
      i++;
    }
    // «Multiple exceptions (2) were detected…» riassume gli altri blocchi:
    // con quelli sopra, non aggiunge niente.
    final summary =
        body.length >= 2 && body[1].trim().startsWith('Multiple exceptions');
    if (!(summary && out.isNotEmpty)) out.addAll(body);
  }
  return [for (final l in out.take(_exceptionLines)) _clipLine(l)];
}

final _ruleLine = RegExp(r'^═{20,}$');
final _stackFrame = RegExp(r'^(?:#\d+\s|<asynchronous suspension>|\(elided )');

/// Le righe dell'eccezione che un test fallito si porta nel digest, e di
/// ogni blocco `EXCEPTION CAUGHT` quante sono del messaggio.
const _exceptionLines = 12;
const _exceptionHeadLines = 5;

/// `00:02 +3 -1: nome` — una riga di avanzamento di `flutter test` (con
/// `~N` per i test saltati e senza `-M` finché nessuno fallisce).
final _testProgress = RegExp(r'^\d\d:\d\d \+\d+(?: ~\d+)?(?: -\d+)?: ');

/// La riga finale di una corsa: «Some tests failed.», «All tests passed!».
/// Una riga di avanzamento qualunque non lo è: se la corsa muore a metà non
/// c'è riepilogo, e il digest non ne inventa uno.
final _testSummary = RegExp(
  r': (?:Some tests failed|All tests (?:passed|skipped)|No tests ran)[.!]?$',
);

/// Le righe del blocco di un test fallito che la verify tiene.
const _testBlockLines = 12;

/// Una riga lunga (un `Actual:` che stampa una lista intera) non deve
/// mangiare da sola il digest.
String _clipLine(String line, [int max = _lineMax]) =>
    line.length <= max ? line : '${line.substring(0, max)}…';

/// La lunghezza oltre cui una riga del digest viene accorciata.
const _lineMax = 240;

class _FailedTest {
  /// La riga `MM:SS +N -M: [file: ]nome [E]`, accorciata senza perdere il
  /// marcatore.
  final String line;

  /// Il nome del test, senza il percorso: così compare nel blocco «Failing
  /// tests:» (`<percorso>: <nome>`).
  final String name;
  final List<String> block;
  const _FailedTest(this.line, this.name, this.block);
}

/// Internal signal that [CommandGuard] rejected a verify sub-command; carries
/// a model-readable message back out of the toolchain sequence.
class _GuardRejected implements Exception {
  final String message;
  const _GuardRejected(this.message);
}

extension AgentToolExecutorDelivery on AgentToolExecutor {
  /// Checks this run's delivery against its declared policy, on the real
  /// filesystem. Returns null when no policy was declared: there is nothing
  /// to hold the run to.
  DeliveryReport? checkDelivery() {
    final declared = policy;
    if (declared == null) return null;
    return checkDeliveryAgainst(
      declared,
      workspaceRoot: workspaceRoot,
      executed: executedCommands,
      exists: (path) => File(path).existsSync() || Directory(path).existsSync(),
    );
  }
}
