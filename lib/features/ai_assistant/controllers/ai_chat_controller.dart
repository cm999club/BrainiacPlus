import 'dart:async';

import '../threads/project_threads_provider.dart';
import '../threads/threads_tool.dart';
import '../../craft_apps/providers/project_craft_provider.dart';
import '../../craft_apps/craft_suite.dart';
import '../../craft_apps/craft_agent_link.dart';
import '../../craft_apps/craft_tool_scope.dart';
import '../../craft_apps/project_craft_link.dart';

import 'dart:io';
import 'dart:math' show min;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../models/person_order.dart';
import '../models/work_kit.dart';
import '../models/ai_message.dart';
import '../models/answer_stats.dart';
import '../services/generation_tool.dart';
import '../services/images_tool.dart';
import '../services/room_tool.dart';
import '../services/whatsapp_tool.dart';
import '../services/instagram_tool.dart';
import '../services/seo_tool.dart';
import '../services/computer_tool.dart';
import '../../companion/hands/hands_client.dart' show handsClientProvider;
import '../../connections/instagram/instagram_chat.dart'
    show instagramChatProvider;
import '../../connections/instagram/instagram_providers.dart'
    show instagramLinkProvider;
import '../../connections/seo/seo_providers.dart' show seoMachineProvider;
import '../../connections/whatsapp/whatsapp_providers.dart'
    show whatsappDeskProvider;
import '../services/project_plan_service.dart';
import '../services/browser_choice_card.dart';
import '../services/browser_connect.dart';
import '../services/browser_handoff.dart';
import '../services/run_inbox.dart';
import '../services/browser_tool.dart';
import '../services/done_reviewer.dart';
import '../../../core/browser/browser_choice.dart';
import '../usage/usage_providers.dart';
import '../models/agent_task.dart';
import '../models/agent_task_record.dart';
import '../models/agent_tool_call.dart';
import '../models/execution_policy.dart';
import '../models/project_agent.dart';
import '../models/agent_mode.dart';
import '../models/agent_activity.dart';
import '../models/run_verdict.dart' show classifyRun;
import '../services/background_agent_queue.dart' show isChangingCall;
import '../services/finished_status.dart';
import '../../../core/graph/source_changes.dart';
import '../../../core/graph/source_changes_provider.dart';
import '../../../core/model_catalog/image_route.dart';
import '../../../core/model_params/model_params.dart';
import '../../../core/model_params/model_profile.dart';
import '../../../core/services/automation_engine.dart' show AgentTaskDispatcher;
import 'background_agents_provider.dart' show backgroundAgentQueueProvider;
import '../../../core/providers/inference_activity_provider.dart';
import '../../../core/services/inference_activity.dart';
import '../../../core/services/cloud/cloud_provider.dart';
import '../../../core/services/engine_family.dart';
import '../../../core/services/local_ai_presets.dart';
import '../../../core/services/ollama_service.dart';
import '../../../core/services/bookkeeping_io.dart' show appHomeDir;
import '../../../core/services/process_runner.dart' show ProcessRunResult;
import '../../../core/services/gpu_metrics_service.dart';
import '../../../core/services/inference_telemetry_service.dart';
import '../../../core/platform/shell_service.dart';
import '../mcp/mcp_client.dart';
import '../mcp/mcp_confirmation_dialog.dart';
import '../mcp/mcp_providers.dart';
import '../mcp/mcp_registry.dart';
import '../mcp/mcp_script_sandbox.dart';
import '../mcp/mcp_script_tool.dart';
import '../mcp/mcp_tool_search.dart';
import '../../../core/services/github/gh_client.dart'
    show GhAuth, ghAuthProvider;
import '../../../core/services/github/gh_publisher.dart';
import '../services/agent_git_identity.dart';
import '../services/run_sandbox.dart';
import '../../../core/services/agent_sandbox_store.dart';
import '../services/agent_tool_executor.dart';
import '../services/github_context.dart';
import '../services/publish_tool.dart' show GitHostsAccess;
import '../../connections/git/git_providers.dart'
    show gitClockProvider, gitHostsProvider, gitHttpProvider;
import '../../devices/providers/device_link_providers.dart'
    show agentPhoneTargetProvider;
import '../services/agent_step_feed.dart';
import '../services/agent_workspace.dart';
import '../services/file_checkpoint.dart';
import '../services/agent_tool_schemas.dart';
import '../services/code_graph_access.dart';
import '../services/code_map_features.dart';
import '../services/code_map_tool.dart' show CodeMapTool;
import '../services/type_api_notes.dart' show TypeApiNotes;
import '../services/tool_call_parser.dart';
import '../services/verify_facts.dart';
import '../../activity/controllers/activity_log_controller.dart';
import '../../activity/models/activity_entry.dart';
import '../services/system_status_report.dart';
import '../../dashboard/controllers/process_controller.dart';
import '../../../core/services/system_metrics_service.dart';
import '../../../core/platform/package_service.dart';
import '../models/package_intent.dart';
import '../widgets/package_confirmation_dialog.dart';
import '../../automation/controllers/automation_controller.dart';
import '../../dashboard/providers/project_title_provider.dart';
import '../../dashboard/providers/unattended_project_creation.dart';
import '../../craft_apps/craft_suite_provider.dart';
import '../../dashboard/controllers/projects_provider.dart';
import '../../settings/models/extended_settings.dart' show ExtendedAppSettings;
import '../../settings/providers/generation_desk.dart';
import '../../settings/providers/engines_live_provider.dart'
    show engineProbeProvider;
import '../../settings/providers/cloud_engine_providers.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/providers/llm_client_provider.dart';
import '../../settings/providers/loaded_model_provider.dart';
import '../../settings/providers/model_namer_provider.dart';
import '../../settings/providers/project_llm_client_provider.dart';
import '../../settings/providers/model_params_provider.dart';
import '../../settings/providers/ollama_inventory_provider.dart'
    show ollamaAdminProvider;
import '../../settings/settings_paths.dart';
import '../services/agent_registry.dart';
import '../services/agent_coordinator.dart';
import '../services/ai_guardrails_service.dart';
import '../services/ai_orchestrator_service.dart';
import '../services/agent_response_parser.dart';
import '../services/agentic_runner.dart';
import '../services/attached_roots.dart';
import '../services/reply_stop_notice.dart';
import '../services/autopilot_driver.dart';
import '../services/autopilot_policy.dart';
import '../services/inference_gate.dart';
import '../research/web_tools.dart';
import '../../settings/providers/autopilot_limits_provider.dart';
import '../services/chat_history_store.dart';
import 'chat_scope.dart';
import 'code_map_providers.dart';
import 'chat_sessions_controller.dart';
import '../../../core/services/project_kind.dart';
import '../../../core/services/project_manifest.dart';
import '../../../core/services/stack_detector.dart';
import '../services/project_context.dart';
import '../services/project_skills_service.dart';
import '../services/skill_catalog.dart';
import '../models/chat_composition.dart';
import '../models/unread_image.dart';
import '../services/attachment_payload.dart';
import '../services/cloud_key_scrubber.dart' show hideCloudKeys;
import '../services/outgoing_scrub.dart';
import '../services/project_file_io.dart' show gatewayKnownSecrets;
import '../services/project_memory_service.dart';
import '../knowledge/day_recap.dart';
import '../knowledge/graph_recorder.dart';
import '../knowledge/knowledge_graph_controller.dart';
import '../observability/metrics_providers.dart';
import '../widgets/risky_command_dialog.dart';
import '../models/interaction.dart';
import '../models/publish_ask.dart' show ConfirmPublish;
import '../services/chat_confirmations.dart';
import '../services/chat_interactions.dart';
import 'interaction_broker_provider.dart';
import '../../settings/providers/decision_engine_providers.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Historical names for the shared LLM client providers. The real
/// definitions live in `settings/providers/llm_client_provider.dart` so
/// every feature (chat, automation, …) resolves preset + failover the
/// same way. Kept as aliases to avoid churning existing consumers.
final ollamaServiceProvider = llmClientProvider;
final ollamaAvailabilityProvider = llmAvailabilityProvider;

/// La sandbox dei comandi `run` dell'agente (bubblewrap, nasconde le cartelle
/// dei token). Solo su Linux e fuori dai test: i test non toccano la HOME
/// vera, e chi la prova costruisce la sua [RunSandbox].
final runSandboxProvider = Provider<RunSandbox?>((ref) {
  if (!Platform.isLinux || Platform.environment['FLUTTER_TEST'] == 'true') {
    return null;
  }
  final home = appHomeDir();
  if (home == null || home.isEmpty) return null;
  return RunSandbox(home: home);
});

final agentRegistryProvider = Provider<AgentRegistry>((ref) {
  return AgentRegistry();
});

final aiGuardrailsProvider = Provider<AiGuardrailsService>((ref) {
  return AiGuardrailsService();
});

final agentResponseParserProvider = Provider<AgentResponseParser>((ref) {
  return AgentResponseParser();
});

final aiOrchestratorProvider = Provider<AiOrchestratorService>((ref) {
  return AiOrchestratorService(
    registry: ref.watch(agentRegistryProvider),
    guardrails: ref.watch(aiGuardrailsProvider),
    coordinator: AgentCoordinator(),
  );
});

/// The project the assistant is currently working inside, or null for the
/// default sandbox. Set from the project detail screen ("Work on this in
/// chat") so the agent's file/command tools operate within that project.
final activeProjectProvider = StateProvider<String?>((ref) => null);

/// Text to drop into the chat composer (e.g. a project skill's body). The
/// input bar listens, fills its own controller and resets this to null —
/// a one-shot handoff, since the bar owns its TextEditingController.
final composerPrefillProvider = StateProvider<String?>((ref) => null);

/// Builds the agentic runner backing autonomous task execution: the local
/// LLM as the planner, real file/shell tools scoped to the active project (or
/// the isolated sandbox when none is selected).
final agentRunnerProvider = Provider<AgenticRunner>((ref) {
  // buildOllamaChat takes a snapshot of the MCP tools: built again when
  // servers finish connecting or their catalogue changes, so the first
  // send after startup offers them. A task keeps the runner it started
  // with (AiChatController.agentRunner), so a rebuild never swaps tools
  // under a running task.
  // The snapshot follows the WHOLE connectAll (mcpConnectionProvider
  // resolves when it returns): a server that connects early waits for the
  // slowest one, up to its timeout twice over, before the runner offers its
  // tools. Only adding waits: a server or tool taken away is refused live in
  // McpRegistry.call, whatever this snapshot still lists.
  ref.watch(mcpConnectionProvider.select(mcpCatalogueKey));
  // Domande e conferme della chat: card nella conversazione che le chiede,
  // e com'è finita ci resta. Il container e non questo ref: un compito
  // tiene il runner con cui è partito, anche dopo che il provider si è
  // ricostruito. Solo qui: il background non chiede a nessuno.
  final broker = ref.read(interactionBrokerProvider);
  final container = ref.container;
  final runProject = ref.watch(activeProjectProvider);
  String sessionKey() => container.read(chatInteractionKeyProvider);
  void recordInChat(InteractionRecord record) {
    // La chat che ha chiesto è ancora quella sullo schermo: altrimenti il
    // resoconto della run basta, e la domanda non finisce altrove.
    if (record.request.sessionId != sessionKey()) return;
    container.read(aiChatControllerProvider.notifier).recordInteraction(record);
  }

  return buildAgenticRunner(
    attachedRoots: () => container.read(activeChatAttachedRootsProvider),
    runSandbox: ref.read(runSandboxProvider),
    inferenceActivity: ref.read(inferenceActivityProvider),
    modelName: ref.read(modelNamerProvider),
    // The Agente profile: its lengths, sampling and protections are read at
    // each step from the source (a slider rebuilds nothing, R8); its tools
    // and the code map's switches are watched below, so the next task has
    // them (D18).
    use: ModelUse.agentStep,
    modelParams: ref.read(modelParamsSourceProvider),
    // The project's client: its cloud engine when it has one (spec
    // 2026-11-20-cloud-engine-keys, §6.5), the app's otherwise.
    ollama: ref.watch(
      projectLlmClientProvider(ProjectClientKey(projectPath: runProject)),
    ),
    // Watched: a new «contesto per chiamata» applies from the next run (a
    // running task keeps the runner it started with).
    contextChars: ref.watch(
      projectCloudEngineProvider(runProject).select((e) => e?.contextChars),
    ),
    projectPath: ref.watch(activeProjectProvider),
    // Plan mode makes the executor simulate writes/commands and tells the model
    // to propose rather than act — enforced here, not just in the UI.
    planMode: ref.watch(agentModeProvider) == AgentMode.plan,
    mcpRegistry: ref.watch(mcpRegistryProvider),
    // This is the INTERACTIVE path, so there is a user to ask about calls to
    // servers they haven't trusted. The background queue deliberately passes
    // nothing here.
    // Una card in chat; senza una chat sullo schermo, il dialogo.
    confirmMcpCall: mcpConfirmationVia(
      broker,
      projectPath: () => runProject,
      sessionKey: sessionKey,
      fallbackDialog: confirmMcpCallDialog,
      onRecord: recordInChat,
    ),
    attended: true,
    // Il telefono scelto nel selettore, riletto a ogni chiamata.
    phoneTarget: ref.read(agentPhoneTargetProvider),
    // Il browser: la prima volta la card «Dove lavoro?», poi il profilo di
    // Chrome salvato fuori dal progetto. Sempre permesso (decisione della
    // persona).
    browser: BrowserSession(
      choose: () => resolveBrowserChoice(
        broker,
        projectPath: runProject,
        sessionKey: sessionKey(),
        onRecord: recordInChat,
      ),
      forgetChoice: () => const BrowserChoiceStore().forget(runProject),
      reserve: () => browserReserve(const BrowserChoiceStore(), runProject),
      // La prima volta la card «Collega il tuo Chrome»; poi, a ogni
      // collegamento, il permesso che Chrome chiede da sé.
      connect: (choice) => connectBrowser(
        choice,
        link: chromeLinkVia(
          broker,
          sessionKey: sessionKey,
          onRecord: recordInChat,
        ),
        onPermission: (waiting) =>
            container.read(chromePermissionProvider.notifier).state = waiting,
      ),
      // Il clic su un controllo (pulsante, submit) chiede con una card.
      confirmClick: browserClickConfirmationVia(
        broker,
        sessionKey: sessionKey,
        onRecord: recordInChat,
      ),
      // Anche Invio, un riquadro o una scelta in un menu.
      confirmType: browserTypeConfirmationVia(
        broker,
        sessionKey: sessionKey,
        onRecord: recordInChat,
      ),
      // E la chiusura di una scheda col titolo enorme, che fa scartare le
      // risposte di Playwright (spec 2026-11-23, DEV B+).
      confirmCloseTabs: browserCloseTabsConfirmationVia(
        broker,
        sessionKey: sessionKey,
        onRecord: recordInChat,
      ),
      // Accessi, codici e pagamenti: il browser passa alla persona, e la run
      // aspetta che torni.
      handOver: browserHandoffVia(
        broker,
        container.read(browserHandoffsProvider),
        sessionKey: sessionKey,
        onRecord: recordInChat,
      ),
    ),
    githubBrief: runProject == null
        ? null
        : githubBriefVia(container, runProject, offersTool: true),
    ghPublisher: GhPublisher.system(),
    ghAuth: () => container.read(ghAuthProvider.future),
    gitHosts: (
      accounts: () => container.read(gitHostsProvider),
      open: container.read(gitHttpProvider),
      now: container.read(gitClockProvider),
    ),
    // Pacchetti: la conferma mostra intent.describe, l'attore è il
    // PackageService vero (pkexec, esiti misurati, 126 = annullato).
    confirmPackage: packageConfirmationVia(
      broker,
      sessionKey: sessionKey,
      fallbackDialog: confirmPackageActionDialog,
      onRecord: recordInChat,
    ),
    // Seconda opinione del motore decisioni sui comandi `run`: spento, non
    // cambia nulla; acceso, un comando giudicato distruttivo chiede a te.
    // Soglia dalle impostazioni, e ogni giudizio finisce nel suo registro.
    assessRisk: ref.watch(riskCheckProvider(false)),
    confirmRiskyCommand: riskyConfirmationVia(
      broker,
      sessionKey: sessionKey,
      fallbackDialog: confirmRiskyCommandDialog,
      onRecord: recordInChat,
    ),
    confirmPublish: publishConfirmationVia(
      broker,
      sessionKey: sessionKey,
      fallbackDialog: confirmRiskyCommandDialog,
      onRecord: recordInChat,
    ),
    askPerson: askPersonVia(
      broker,
      sessionKey: sessionKey,
      onRecord: recordInChat,
    ),
    // Un compito in chat (e un passo del piano) che scrive nel progetto:
    // la mappa e il grafo del codice rileggono i sorgenti.
    sourceChanges: ref.watch(sourceChangesProvider),
    // Ogni chiamata a uno strumento, contata per tipo ed esito.
    toolObserver: ref.watch(metricsProvider).onTool,
    // Letto a ogni ricerca, mai osservato: cambiare l'indirizzo non deve
    // ricostruire il runner a metà compito, e il runner già costruito lo
    // vede lo stesso.
    searxngEndpoint: () =>
        ref.read(extendedSettingsProvider).researchSearxngEndpoint,
    // La mappa del codice (F7 spec §4.1, D14): gli interruttori sono quelli
    // del profilo Agente, osservati — un interruttore che cambia costruisce
    // il runner del prossimo compito, come il catalogo MCP (D18). La
    // scansione invece mai: il runner chiede la mappa all'inizio di ogni
    // esecuzione; osservarla rendeva superato questo ref a metà compito
    // (F7-ENG-01).
    features: ref.watch(codeMapFeaturesProvider(ModelProfileId.agent)),
    codeGraph: ref.read(codeGraphAccessProvider),
    // Come lo scheduleWriter delle automazioni: la coda in background è
    // la stessa, sia che l'accenda un'automazione o un progetto appena nato.
    dispatchBuildAgent: (prompt, {projectPath}) async => ref
        .read(backgroundAgentQueueProvider.notifier)
        .enqueue(prompt, projectPath: projectPath),
    // La chat di un progetto è il suo coordinatore: apre i thread, e ogni
    // giro di un thread va nella stessa coda (spec 2026-12-02).
    // La stanza 3D: l'agente la legge e propone, la persona accetta lì.
    roomDesk: ref.read(roomDeskProvider),
    // Il WhatsApp personale (spec 2026-12-10): solo qui, solo collegato e
    // solo con un motore locale, così i messaggi degli altri non vanno mai
    // a un servizio cloud.
    whatsapp: whatsappToolFor(
      desk: ref.read(whatsappDeskProvider),
      cloudEngine: ref.read(projectCloudEngineProvider(runProject)) != null,
      engineUrl: ref
          .read(
            projectLlmClientProvider(ProjectClientKey(projectPath: runProject)),
          )
          .baseUrl,
      confirm: whatsappSendConfirmationVia(
        broker,
        sessionKey: sessionKey,
        onRecord: recordInChat,
      ),
      isClean: (text) => scrubOutgoing(text, projectPath: runProject) == text,
    ),
    // I profili Instagram (spec 2026-12-28-instagram-publishing): solo qui e
    // solo collegati. Anche con un motore cloud: sono i post pubblici della
    // persona, e la chiave non passa mai dal modello.
    instagram: ref.watch(instagramLinkProvider.select((l) => l.connected))
        ? ref.read(instagramChatProvider)(
            instagramPostConfirmationVia(
              broker,
              sessionKey: sessionKey,
              onRecord: recordInChat,
            ),
          )
        : null,
    // Gli strumenti SEO (spec 2026-12-14-seo-tools): solo letture, solo
    // quelli che la persona ha installato in Connessioni.
    seo: seoToolFor(ref.read(seoMachineProvider)),
    generateMedia: ref.watch(generateMediaProvider(true)),
    images: ImagesDesk(),
    // Le mani del Core (spec 2026-12-16-core-companion-design): solo con
    // «Controllo del PC» acceso, senza sandbox per scelta della persona.
    computer:
        ref.watch(extendedSettingsProvider.select((s) => s.computerControl))
        ? ComputerToolHost(
            hands: ref.read(handsClientProvider),
            atspiHelper: ComputerToolHost.bundledHelper(),
          )
        : null,
    threadsDesk: runProject == null
        ? null
        : ControllerThreadsDesk(
            ref.read(projectThreadsProvider.notifier),
            runProject,
            taskOf: (id) => ref
                .read(backgroundAgentQueueProvider)
                .tasks
                .where((t) => t.id == id)
                .firstOrNull,
          ),
    packageActor: (intent) => switch (intent.action) {
      PackageToolAction.install => PackageService().installPackage(
        intent.package,
        intent.source,
      ),
      PackageToolAction.updateLists => PackageService().updatePackageLists(),
    },
    // Stessa ragione: solo qui c'è qualcuno che ha appena chiesto
    // l'automazione e la vedrà comparire. Una run non presidiata che si
    // pianifica del lavoro da sola è un anello che non voglio chiudere per
    // effetto collaterale.
    scheduleWriter: (automation) async {
      final ok = await ref
          .read(automationControllerProvider.notifier)
          .createAutomation(automation);
      if (!ok) throw StateError('il database ha rifiutato l\'automazione');
      return automation.id;
    },
    // I progetti: lo stesso scanner della plancia (radici configurate
    // comprese) e lo stesso scaffolder della sheet «Nuovo progetto». La
    // coda in background non riceve niente di tutto questo, di proposito.
    listProjects: () => ref.read(workspaceScannerProvider).scan(),
    // Attraverso la guardia dello scope: durante il compito che l'ha
    // chiesto il cambio aspetta, e `open` è terminale, quindi si applica
    // appena il compito finisce.
    openProject: (path) {
      requestChatScope(ref.read, path);
    },
    // The same creation as the wizard (recipe, .brainiac, git, first
    // check), on its own controller so a chat never collides with a
    // creation the user started by hand.
    createProject:
        ({required name, required recipe, root, craftApps = const []}) =>
            createProjectUnattended(
              ref,
              name: name,
              recipe: recipe,
              root: root,
              craftApps: craftApps,
            ),
    // Le app creative: stesso servizio e stesso controller della pagina
    // «App creative», così un'apertura chiesta in chat finisce nel registro
    // attività come un clic, ed entrambe rileggono flatpak prima di
    // rispondere. La coda in background non le riceve.
    listCraftApps: () => listCraftAppsForAgent(container.read),
    craftCatalogue: () => container.read(craftSuiteProvider).catalogue,
    launchCraftApp: (app, {file}) =>
        launchCraftAppForAgent(container.read, app, file: file),
    // Same controller as the «App creative» card, so the card shows the
    // agent's link at once.
    linkCraftApp: (app, {required link}) async {
      final project = runProject;
      if (project == null) {
        return (ok: false, message: 'Refused: nessun progetto attivo.');
      }
      return linkCraftAppInProject(
        container.read(projectCraftProvider(project).notifier),
        project,
        app,
        link: link,
      );
    },
  );
});

/// The tools each Craft suite server offers in [schemas] (the run's MCP
/// catalogue), by app id: what `apps tools` loads and names.
Map<String, List<String>> craftToolNamesIn(List<Map<String, dynamic>> schemas) {
  final suite = {for (final a in craftSuite) a.id};
  final out = <String, List<String>>{};
  for (final s in schemas) {
    final fn = s['function'];
    final name = fn is Map ? fn['name'] : null;
    if (name is! String) continue;
    final split = McpRegistry.splitToolName(name);
    if (split == null || !suite.contains(split.$1)) continue;
    (out[split.$1] ??= []).add(split.$2);
  }
  return out;
}

/// The MCP tools a run shows its model: every connected server's, or only
/// the chosen ones of [kit], those of an on-demand server included when the
/// person picked them one by one.
List<Map<String, dynamic>>? _mcpSchemasOf(McpRegistry? registry, WorkKit? kit) {
  if (registry == null || kit == null || !kit.limitsServers) {
    return registry?.toolSchemas;
  }
  bool chosen(Map<String, dynamic> s, {bool byHand = false}) {
    final parts = McpRegistry.splitToolName(
      '${(s['function'] as Map)['name']}',
    );
    return parts != null &&
        kit.allowsTool(parts.$1, parts.$2) &&
        (!byHand || kit.serverBySlug(parts.$1)?.tools != null);
  }

  return [
    for (final s in registry.toolSchemas)
      if (chosen(s)) s,
    for (final s in registry.onDemandSchemas)
      if (chosen(s, byHand: true)) s,
  ];
}

/// Builds an [AgenticRunner] scoped to [projectPath] (or the isolated sandbox
/// when null). Shared by the inline chat runner and the background-agent queue,
/// so both drive the model through identical tools, prompts, and safety scoping.
AgenticRunner buildAgenticRunner({
  required OllamaService ollama,
  // La sandbox in cui girano i comandi `run`. Null: senza, come prima.
  RunSandbox? runSandbox,
  // Quali progetti lasciano usare Docker ai comandi `run`; riletto a ogni
  // comando, così l'interruttore vale subito.
  AgentSandboxStore agentSandbox = const AgentSandboxStore(),
  // How much conversation one call sends, when the caller knows better
  // than the engine's tuning: a cloud project's own budget.
  int? contextChars,
  // Which profile the run answers with: `agentStep` (the chat's runner) or
  // `backgroundStep` (the queue's). Obbligatorio e senza default, come
  // [attended]: chi costruisce una run DECIDE con quali parametri gira.
  required ModelUse use,
  // Where each call of the run reads its parameters, at the moment of the
  // call. Null: the defaults, for a runner built with no app around it.
  ModelParamsSource? modelParams,
  // The model's true name for the commits' author; null: as it is served.
  String Function(String url, String model)? modelName,
  // The meter the `status` tool reads its «Inference» line from; null is
  // the process's one.
  InferenceActivity? inferenceActivity,
  required String? projectPath,
  ExecutionPolicy? policy,
  required bool planMode,
  String? personaPrompt,
  McpRegistry? mcpRegistry,
  McpConfirmation? confirmMcpCall,
  ScheduleWriter? scheduleWriter,
  ProjectLister? listProjects,
  // Obbligatorio e senza default: chi costruisce una run DECIDE se c'è un
  // umano davanti. Vedi ExecutionPolicy.forProject.
  required bool attended,
  // Nessuno davanti, ma le conferme sono card che chiamano la persona:
  // vedi ExecutionPolicy.forProject.
  bool reachable = false,
  // Il revisore delle run non presidiate ([DoneReviewer]); spento da chi
  // misura la run senza (tool/agent_eval.dart, DRIVE_REVIEW=0).
  bool doneReview = true,
  // The checks the run must have passed to count as delivered (a build
  // task's project verify). Empty: none declared.
  List<String> requiredQa = const [],
  ProjectOpener? openProject,
  ProjectCreator? createProject,
  PackageActor? packageActor,
  AgentTaskDispatcher? dispatchBuildAgent,
  // I thread del progetto: solo la chat di un progetto li passa.
  ThreadsDesk? threadsDesk,
  // La stanza di Workspace V.3D: solo la chat la passa.
  RoomDesk? roomDesk,
  // Il WhatsApp personale: solo la chat del PC, con un motore locale.
  WhatsappToolHost? whatsapp,
  // I profili Instagram collegati: solo la chat del PC.
  InstagramToolHost? instagram,
  // Gli strumenti SEO sul computer: solo la chat del PC.
  SeoToolHost? seo,
  // Le mani del Core sul desktop: solo la chat del PC.
  ComputerToolHost? computer,
  // Il motore locale delle immagini: ogni run, con ComfyUI acceso.
  GenerateMedia? generateMedia,
  // Le immagini dal web nel progetto: ogni run.
  ImagesDesk? images,
  ConfirmPackageAction? confirmPackage,
  // Le app creative: solo la chat le passa, come i progetti.
  CraftAppLister? listCraftApps,
  CraftAppLauncher? launchCraftApp,
  List<CraftApp> Function()? craftCatalogue,
  // `apps link|unlink` (spec 2026-11-05, D6): only the chat passes it.
  CraftLinker? linkCraftApp,
  RiskyCommandCheck? assessRisk,
  ConfirmRiskyCommand? confirmRiskyCommand,
  ConfirmPublish? confirmPublish,
  // Chi risponde alle domande di `ask`: solo la chat. Null = «decidi tu».
  AskPerson? askPerson,
  // Un compito dell'ufficio (O2): senza [askPerson], `ask` ferma il
  // segmento con le domande invece di rispondere «decidi tu». Falso: il
  // background di sempre.
  bool suspendOnAsk = false,
  // Come chiama il modello chi costruisce la run: il background ci mette
  // davanti l'attesa che la chat lasci il modello. Null = diretto.
  AgentChat Function(AgentChat chat)? wrapChat,
  // Dove la run dice cosa ha scritto: la mappa del codice rilegge il
  // progetto. Null = nessuno a cui dirlo.
  SourceChanges? sourceChanges,
  // Chi conta le chiamate agli strumenti (le metriche). Null = nessuno.
  ToolObserver? toolObserver,
  // La mappa del codice (F7 spec §4.5): gli interruttori e da dove legge la
  // scansione del progetto. Il default è la base di una run costruita senza
  // profilo ([CodeMapFeatures.shipped]: solo la mappa del pianificatore); le
  // run dell'app passano gli interruttori del loro profilo, dove la mappa e
  // code_map partono accesi (C6). Senza [codeGraph] niente mappa e niente
  // code_map, qualunque cosa dicano gli interruttori: non c'è niente da
  // mostrare.
  CodeMapFeatures features = CodeMapFeatures.shipped,
  CodeGraphAccess? codeGraph,
  // Chi può fermare un comando prima che parta (la misura su copie, F7
  // spec §9): il perché, o null per lasciarlo andare. Null in produzione.
  CommandFilter? commandFilter,
  // Dove cerca lo strumento `search` il SearXNG dell'utente, chiesto a ogni
  // ricerca (solo loopback: altro non viene interrogato). Null: l'indirizzo
  // di default; un indirizzo vuoto o non loopback: si parte da DuckDuckGo.
  String? Function()? searxngEndpoint,
  // Un sottoagente del progetto (spec 2026-10-20): stringe il mandato della
  // run alle sue cartelle e ai suoi strumenti, mai oltre. Null: la run com'è.
  ProjectAgent? subagent,
  // Il telefono su cui lavora l'agente adesso (selettore PC/telefono), letto
  // a ogni chiamata dello strumento `phone`. Solo la chat lo passa: senza,
  // lo strumento non viene nemmeno offerto al modello (una run in
  // background non lavora sul telefono di nessuno).
  PhoneTarget? Function()? phoneTarget,
  // Il browser (spec 2026-11-18 browser integrato): solo la chat lo passa;
  // senza, lo strumento non viene offerto al modello.
  BrowserSession? browser,
  // Il blocco GITHUB di una run in un progetto (spec 2026-11-05 §4.2): chi
  // è `gh` e il repo del progetto, dalla cache. Null: nessun blocco.
  Future<String?> Function()? githubBrief,
  // Le cartelle allegate alla conversazione, rilette a ogni chiamata: solo
  // la chat le passa, e l'agente le legge soltanto.
  List<AttachedRoot> Function()? attachedRoots,
  // Lo strumento `github` (spec 2026-11-05 §4.3): chi scrive su GitHub e
  // chi dice l'account. Solo la chat lo passa, e solo in un progetto: senza,
  // lo strumento non viene offerto.
  GhPublisher? ghPublisher,
  Future<GhAuth> Function()? ghAuth,
  GitHostsAccess? gitHosts,
  // Quello che la persona ha scelto per un'automazione (spec
  // 2026-12-30-automation-kit): stringe server MCP e strumenti di casa.
  WorkKit? kit,
}) {
  final shell = ShellService();
  // Scope to the selected project, else an isolated sandbox where test apps
  // stay contained and the real app's files are physically out of reach.
  // Resolved here, once: the run's record reads it back from the executor
  // (AgentRunResult.workspaceRoot), never from the project path again.
  final workspace = resolveAgentWorkspace(projectPath);
  final active = workspace.sandbox ? null : workspace.root;
  final sandbox = Directory(workspace.root);
  if (workspace.sandbox) sandbox.createSync(recursive: true);
  final source = modelParams ?? ModelParamsSource.defaults;
  final mapFeatures = codeGraph == null ? CodeMapFeatures.shipped : features;
  // How much conversation one call of the run may send: the tuning of the
  // engine that answers (its address says which), not a rule about its URL.
  // 24 000 characters (~6K tokens) is DS4's, whose prefill is the slow part
  // of every call; Qwen runs a 64K-token context at ~1,100 tokens/s, so it
  // gets 120 000. A call that still overflows is retried trimmed hard.
  // A cloud project's engine has its own budget, chosen in its panel.
  final maxContextChars =
      contextChars ??
      source(
        use,
      ).tuningFor(LocalAiPresets.backendForUrl(ollama.baseUrl)).contextChars;
  // Il contesto in due: ciò che l'utente ha scritto col nome del progetto,
  // e l'elenco dei file, il ripiego della mappa (F7 spec §4.1). Il primo si
  // rilegge a ogni esecuzione nuova (projectContextOf): il runner della chat
  // vive per molte esecuzioni, e le regole accettate nel frattempo devono
  // arrivare alla prossima.
  final prompts = [
    for (final p
        in mcpRegistry?.prompts ??
            const <({String server, McpPrompt prompt})>[])
      if (kit?.allowsServer(p.server) ?? true) p,
  ];
  final context = active == null ? null : _projectContextFor(active, prompts);
  // The run's mandate: the declared perimeter, which matches the sandbox the
  // executor already works in — narrowed, for a subagent, to its folders and
  // tools (ExecutionPolicy.narrowedTo never widens it).
  final mandate =
      policy ??
      ExecutionPolicy.forProject(
        sandbox.path,
        attended: attended,
        reachable: reachable,
        requiredQa: requiredQa,
      );
  // A task has a subagent or a kit, never both; both would only narrow.
  final kitTools = kit?.builtInTools;
  final subTools = switch ((subagent?.tools, kitTools)) {
    (final own?, final chosen?) => own.intersection(chosen),
    (final own, final chosen) => own ?? chosen,
  };
  final builtInTools = AgentToolSchemas.forRun(
    mapFeatures,
    sandbox: workspace.sandbox,
    phone: phoneTarget != null,
    github: ghPublisher != null && active != null,
    browser: browser != null,
    threads: threadsDesk != null && active != null,
    room: roomDesk != null,
    whatsapp: whatsapp != null,
    instagram: instagram != null,
    seo: seo != null,
    computer: computer != null,
    generate: generateMedia != null,
    images: images != null,
  );
  // The model's catalogue is the built-in tools PLUS whatever the user's
  // MCP servers expose — one flat list, which is how the model reasons best.
  // code_map only with its switch, never in the sandbox (D16). A subagent
  // sees only its tools, and the MCP ones only when it names `mcp`.
  final mcpTools = subTools == null || subTools.contains(ToolType.mcp)
      ? _mcpSchemasOf(mcpRegistry, kit)
      : null;
  // mcp_script (spec 2026-11-03): with its switch, MCP tools to call and a
  // sandbox on this machine — otherwise neither offered nor runnable.
  // The Craft apps' tools (spec 2026-11-05, D7): those of the apps linked
  // to the active project at every call, others only after `apps tools`
  // in the same run; none without a project. Other MCP servers untouched.
  final craftScope = CraftToolScope(
    linked: () => active == null
        ? {...?kit?.servers.map((s) => s.slug)}
        : {
            ...const ProjectCraftLinkStore().read(active).apps,
            ...?kit?.servers.map((s) => s.slug),
          },
  );
  final scriptFunctions = mcpTools == null
      ? const <ScriptFunction>[]
      // A script calls only what the run may call (review I5).
      : scriptFunctionsFrom(craftScope.filter(mcpTools));
  final scriptSandbox =
      source.tools(use.profile).mcpScript &&
          scriptFunctions.isNotEmpty &&
          BwrapPythonSandbox.availableAt()
      ? BwrapPythonSandbox()
      : null;
  // mcp_search (spec 2026-11-03, «Fase 2»): only where a server keeps its
  // tools on demand. What it finds is sent from the next call on, for the
  // life of this runner.
  final onDemand = mcpTools == null
      ? const <String, int>{}
      : {
          // A server whose tools were picked by hand shows them at once.
          for (final MapEntry(:key, :value)
              in (mcpRegistry?.onDemandToolCounts ?? const {}).entries)
            if (kit == null ||
                !kit.limitsServers ||
                kit.servers.any((s) => s.name == key && s.tools == null))
              key: value,
        };
  final loadout = onDemand.isEmpty ? null : McpToolLoadout();
  AgentChat chatWith(ModelParams Function() params) =>
      (wrapChat ?? (chat) => chat)(
        buildOllamaChat(
          ollama,
          params: params,
          // «Chiamate native agli strumenti» of the profile: off, the run
          // speaks the fenced blocks only, as a backend that refuses tools.
          withTools: source.tools(use.profile).nativeToolCalls,
          extraTools: mcpTools == null
              ? null
              : [
                  ...mcpTools,
                  if (scriptSandbox != null) mcpScriptSchema(scriptFunctions),
                  if (loadout != null) mcpSearchSchema(onDemand),
                ],
          foundTools: loadout == null || mcpRegistry == null
              ? null
              : () => loadout.schemasIn(mcpRegistry),
          toolFilter: craftScope.filter,
          tools: subTools == null
              ? builtInTools
              : AgentToolSchemas.only(builtInTools, subTools),
        ),
      );
  // Commands run relative to the sandbox and are hard-capped so a
  // non-terminating command can never freeze the loop.
  // shellQuote: this wrapper is built AFTER CommandGuard assessed `cmd`,
  // so the guard never sees the sandbox path — an unquoted one would be
  // a substitution the guard cannot inspect.
  // executeSync, non readOutput: il codice di uscita è l'unica prova che
  // il comando ha funzionato, e readOutput lo buttava via.
  // Il filtro, quando c'è, vede il comando del modello prima del cd:
  // un rifiuto torna al modello come quello di CommandGuard.
  // Con [runSandbox] il comando gira in bubblewrap, che nasconde le cartelle
  // dei token (Task B1c); [timeout] allora ferma l'intero albero dei processi.
  // Solo se bubblewrap manca o la macchina rifiuta i namespace utente, la
  // shell di sempre.
  Future<ProcessRunResult> runAgentCommand(
    String cmd,
    Duration? timeout,
  ) async {
    final refusal = commandFilter?.call(cmd);
    if (refusal != null) {
      return ProcessRunResult(
        exitCode: 126,
        stdout: '',
        stderr: 'Blocked command ($refusal): $cmd',
      );
    }
    // L'autore dei commit lo mette l'app (spec 2026-11-05 §4.6): il
    // motore e il modello dell'ultima chiamata servita, riletti a ogni
    // comando, così dopo un failover cambia anche la firma.
    final author = agentAuthorFor(
      lastUrl: ollama.lastBackendUrl,
      lastModel: ollama.lastModel,
      baseUrl: ollama.baseUrl,
      model: ollama.model,
      nameOf: modelName,
    );
    final script = withAgentAuthor(
      'cd ${shellQuote(sandbox.path)} && $cmd',
      author,
    );
    final boxed = await runSandbox?.tryRun(
      script,
      cwd: sandbox.path,
      environment: shell.environment,
      timeout: timeout,
      docker: agentSandbox.dockerAllowed(sandbox.path),
      // La coda in background lascia CPU e disco alla persona.
      background: use == ModelUse.backgroundStep,
    );
    // `null` solo se bubblewrap manca o la macchina rifiuta i namespace
    // utente (guardia testuale come unica difesa). Ogni altro errore, anche
    // della prova di bubblewrap, rifiuta il comando: mai la shell senza
    // maschere.
    return boxed ?? await shell.executeSync(script);
  }

  return AgenticRunner(
    onRunStart: craftScope.reset,
    chat: chatWith(() => source(use)),
    // What a step whose reasoning ate the budget is retried with, and the
    // rest of that run: the profile's own parameters with the thinking
    // switch off, mapped for the engine that answers like any other call.
    // A profile that has it off has nothing more to switch off: the retry
    // would be the same call. That is asked when a step is exhausted, from the
    // profile as it is then — the chat's runner is not rebuilt when Settings →
    // AI moves it, so neither the chat nor this decision is fixed at build.
    chatNoReasoning: chatWith(
      () => source(use).copyWith(thinking: ThinkingMode.off),
    ),
    canReasonLess: () => source(use).thinking != ThinkingMode.off,
    // Nessuno guarda una run in coda o in un thread: prima che chiuda, un
    // revisore scettico confronta i file con la richiesta. In chat il
    // revisore è la persona, e la chiamata in più non serve.
    doneReviewer: attended || planMode || !doneReview
        ? null
        : DoneReviewer(chatWith(() => source(use))),
    maxContextChars: maxContextChars,
    verifyHint: active == null
        ? null
        : ProjectManifest.load(active)?.verify ??
              _stackVerify(active) ??
              verifyDescriptionForKind(detectProjectKind(active)),
    executor: AgentToolExecutor(
      workspaceRoot: sandbox.path,
      sandbox: workspace.sandbox,
      // The run's declared perimeter. It matches the sandbox the executor
      // already works in, so nothing changes for a well-behaved run — what
      // changes is that a write outside it, or into .git/.env/build, is now
      // refused by a rule instead of by whoever is watching.
      attachedRoots: attachedRoots,
      policy: subagent == null && kitTools == null
          ? mandate
          : mandate.narrowedTo(
              writePaths: subagent?.writePathsIn(sandbox.path),
              tools: subTools,
            ),
      kit: kit,
      mcpRegistry: mcpRegistry,
      // Only the interactive path passes this. A background run leaves it
      // null, which is what makes untrusted MCP calls refuse instead of
      // hanging on a prompt nobody is there to answer.
      confirmMcpCall: confirmMcpCall,
      scriptSandbox: scriptSandbox,
      toolLoadout: loadout,
      scheduleWriter: scheduleWriter,
      listProjects: listProjects,
      openProject: openProject,
      createProject: createProject,
      packageActor: packageActor,
      dispatchBuildAgent: dispatchBuildAgent,
      threadsDesk: active == null ? null : threadsDesk,
      roomDesk: roomDesk,
      whatsapp: whatsapp,
      instagram: instagram,
      seo: seo,
      computer: computer,
      generateMedia: generateMedia,
      images: images,
      roomModelLabel:
          '${LocalAiPresets.backendForUrl(ollama.baseUrl).name} · '
          '${ollama.model}',
      confirmPackage: confirmPackage,
      listCraftApps: listCraftApps,
      launchCraftApp: launchCraftApp,
      craftCatalogue: craftCatalogue,
      linkCraftApp: linkCraftApp,
      // `apps tools` loads into the run's scope only with someone watching:
      // a background run carries the linked apps and nothing more.
      craftTools: launchCraftApp == null ? null : craftScope,
      // Enforced at every call too, background runs included (review I5).
      mcpServerAllowed: craftScope.includesServer,
      craftServerTools: mcpTools == null
          ? null
          : () => craftToolNamesIn(mcpTools),
      phoneTarget: phoneTarget,
      browser: browser,
      // Una `read` sta nello spazio che questo runner dà a un risultato da
      // solo nel turno: stesso maxContextChars, così il taglio del runner non
      // le porta via la riga finale (spec 2026-11-21 lettura compatta §7.3).
      browserReadChars: min(
        kBrowserMaxChars,
        AgenticRunner.soloResultRoom(maxContextChars),
      ),
      ghPublisher: active == null ? null : ghPublisher,
      ghAuth: ghAuth,
      gitHosts: gitHosts,
      // The skills of the project, read at every call (a skill saved
      // mid-conversation counts from the next step); Craft prompts for the
      // linked apps and the ones `apps tools` loaded in this run, like their
      // tools.
      skills: active == null
          ? null
          : () => buildSkillCatalog(
              project: const ProjectSkillsService().list(active),
              prompts: [
                for (final p
                    in mcpRegistry?.prompts ??
                        const <({String server, McpPrompt prompt})>[])
                  if (kit?.allowsServer(p.server) ?? true) p,
              ],
              linkedCraftApps: {...craftScope.linked(), ...craftScope.loaded},
            ),
      loadSkill: mcpRegistry == null
          ? null
          : (entry, args) =>
                mcpRegistry.getPrompt(entry.server!, entry.prompt!.name, args),
      assessRisk: assessRisk,
      confirmRiskyCommand: confirmRiskyCommand,
      confirmPublish: confirmPublish,
      askPerson: askPerson,
      suspendOnAsk: suspendOnAsk,
      // Commands run relative to the sandbox and are hard-capped so a
      // non-terminating command can never freeze the loop.
      // shellQuote: this wrapper is built AFTER CommandGuard assessed `cmd`,
      // so the guard never sees the sandbox path — an unquoted one would be
      // a substitution the guard cannot inspect.
      // executeSync, non readOutput: il codice di uscita è l'unica prova che
      // il comando ha funzionato, e readOutput lo buttava via.
      // Il filtro, quando c'è, vede il comando del modello prima del cd:
      // un rifiuto torna al modello come quello di CommandGuard.
      runCommand: (cmd) => runAgentCommand(cmd, null),
      timedRunCommand: runAgentCommand,
      // Live internet access: `fetch` a known URL, or `search` the web.
      fetchUrl: fetchReadableText,
      webSearch: webSearcherFor(
        searxngEndpoint ?? () => ExtendedAppSettings.defaultSearxng,
      ),
      // Self-awareness: `status` reports live GPU / VRAM / inference speed.
      statusProbe: () => _systemStatus(inferenceActivity, modelName),
      // Plan mode: writes/commands are simulated, not applied.
      readOnly: planMode,
      // Inside a user project, its own main.dart/pubspec are editable; the
      // BrainiacPlus locks only apply to the default sandbox.
      lockedFiles: active != null
          ? const <String>{}
          : AgentToolExecutor.defaultLockedFiles,
      sourceChanges: sourceChanges,
      toolObserver: toolObserver,
      // Lo strumento solo in un progetto e col suo interruttore: la
      // sessione di ogni esecuzione rilegge dopo le scritture dell'app.
      codeMap: mapFeatures.tool && active != null && codeGraph != null
          ? CodeMapTool(
              root: active,
              access: codeGraph,
              changes: sourceChanges,
              maxContextChars: maxContextChars,
              includeOutline: mapFeatures.api,
            )
          : null,
      // L'API dei tipi che gli errori di verify nominano (F7 spec §4.4),
      // solo in un progetto e col suo interruttore.
      typeApi: mapFeatures.api && active != null
          ? TypeApiNotes(root: active, access: codeGraph)
          : null,
    ),
    planMode: planMode,
    // A team run's registry persona; null for a plain single-agent run.
    personaPrompt: personaPrompt,
    // Brief the assistant on the active project up front: the user's
    // project rules first, so an agent run follows them, then the project
    // and its files — or, with the map's switch, its map, asked at the
    // start of every new run (D14).
    projectContext: context?.authored,
    projectContextOf: active == null
        ? null
        : () => authoredContextFor(active, mcpRegistry?.prompts ?? const []),
    briefFallback: context?.files,
    features: mapFeatures,
    codeMapBrief: active != null && codeGraph != null
        ? () => codeMapBriefFor(codeGraph, active, tool: mapFeatures.tool)
        : null,
    githubBrief: active == null ? null : githubBrief,
  );
}

/// Refuses a command before it runs: the reason, or null to let it go.
typedef CommandFilter = String? Function(String command);

/// How often, at most, a streaming chat reply repaints: 20 times a second
/// reads as fluid, and the work no longer grows with the token rate.
const int kStreamRepaintMs = 50;

/// What a failed call of the client means for the agent loop. Prima ogni
/// errore arrivava come eccezione grezza e la run moriva con i suoi passi:
/// ora il runner sa se il motore sta caricando, è spento o ha rifiutato.
///
/// [timeLimit] è il «Tempo massimo per risposta» con cui la chiamata è stata
/// fatta: se scade senza un carattere ([OllamaReplyTimeLimitException]) il
/// messaggio dell'errore è quel limite, per dirlo com'è nel profilo.
AgentTransportError agentTransportErrorFor(
  OllamaException e, {
  Duration? timeLimit,
}) {
  final status = e.statusCode;
  // Un modello che il motore non ha non è un motore che carica: si chiede
  // subito, col nome del modello.
  if (e is OllamaModelMissingException) {
    return AgentTransportError(
      TransportKind.modelMissing,
      httpStatus: status,
      message: e.model,
    );
  }
  // Il tempo che l'utente ha dato alla risposta è finito senza niente da
  // tenere: non è il silenzio di 20 minuti e non è un errore imprevisto, ed
  // è il suo limite, non un guasto che passa aspettando.
  if (e is OllamaReplyTimeLimitException) {
    return AgentTransportError(
      TransportKind.replyTimeLimit,
      message: timeLimit == null ? '' : describeTimeLimit(timeLimit),
    );
  }
  final kind = switch (e) {
    OllamaTimeoutException() => TransportKind.timeout,
    // Prima della risposta vuota, di cui è una sottoclasse: il modello ha
    // risposto, e tutti i suoi token sono andati nel ragionamento. Il motore
    // non è giù, e un'attesa non lo cambia.
    OllamaReasoningExhaustedException() => TransportKind.reasoningExhausted,
    OllamaEmptyReplyException() => TransportKind.malformed,
    OllamaUnreachableException() => TransportKind.backendDown,
    // Il prompt non entra nel contesto: il runner ritaglia a 6 000, come
    // per ogni rifiuto. Un parametro non c'entra, e il trasporto non ha
    // spento niente.
    OllamaContextOverflowException() => TransportKind.rejected,
    _ when status == 404 || status == 503 => TransportKind.notReady,
    _ when status != null && status >= 400 && status < 500 =>
      TransportKind.rejected,
    _ => TransportKind.other,
  };
  return kind == TransportKind.timeout
      ? AgentChatTimeout(message: e.message)
      : AgentTransportError(kind, httpStatus: status, message: e.message);
}

/// The Ollama-backed [AgentChat] transport. Shared by the agentic runner and
/// the team planner/synthesis calls so every model call maps messages and
/// cancellation identically (CancelToken abort → [AgentRunCancelled]).
///
/// [params] says how each call asks the model — lengths, sampling, whether
/// it reasons, its time limit and its protections — and is read at every
/// call, not when the chat is built: a slider moved while a task works counts
/// from its next step, and rebuilds nothing (spec 2026-10-20-model-params,
/// R8). The length it carried here was a constant (16 384, reasoning
/// included): without a cap, a model stuck in a reasoning loop generated
/// until the context was full (33K+ tokens seen on Qwen — at DS4's 2.4 tok/s
/// that would be hours). Now it is the Agente or Sfondo profile's total, and
/// the cap can also be a time or a repeated stretch of text.
///
/// [withTools] false is for calls that must answer in text only — the team
/// planner (JSON) and its synthesis (prose). The tool catalogue is ~2K tokens
/// of prefill on every call (≈45 s cold on ds4) that such a call never uses.
AgentChat buildOllamaChat(
  OllamaService ollama, {
  required ModelParams Function() params,
  List<Map<String, dynamic>>? extraTools,
  // Tools that join the catalogue while the chat lives — those mcp_search
  // found — read at every call, after [extraTools].
  List<Map<String, dynamic>> Function()? foundTools,
  // Applied to [extraTools] at every call: which Craft apps' tools this
  // step carries (CraftToolScope, spec 2026-11-05 D7). Null: all of them.
  List<Map<String, dynamic>> Function(List<Map<String, dynamic>>)? toolFilter,
  bool withTools = true,
  // The built-in catalogue the run offers ([AgentToolSchemas.forRun]);
  // null: today's, without code_map.
  List<Map<String, dynamic>>? tools,
}) {
  final builtIn =
      tools ?? AgentToolSchemas.forRun(CodeMapFeatures.shipped, sandbox: false);
  return (turns, {signal}) async {
    // The signal aborts the in-flight HTTP call via a per-call CancelToken;
    // a cancel surfaces as AgentRunCancelled, never as a failure.
    final token = CancelToken();
    signal?.attachAbort(() => token.cancel());
    // Resolved now, for this call: the profile as it is at this step.
    final asked = params();
    try {
      // Streamed (then collected): the receive timeout applies BETWEEN
      // chunks, so a slow-but-alive generation (DS4 on a long agent prompt)
      // is not aborted mid-work the way the non-streaming call was.
      final String content;
      try {
        content = await ollama.chatCollected(
          [
            for (final t in turns)
              if (t.role == 'system')
                ChatMessage.system(t.content)
              else if (t.role == 'assistant')
                ChatMessage.assistant(t.content)
              else
                ChatMessage.user(t.content),
          ],
          params: asked,
          cancelToken: token,
          // Offer the tools natively. A backend that rejects them degrades to
          // the fenced-block path on its own (and remembers), so this is safe
          // to send whenever the caller can act on a tool call.
          // Il catalogo che si spedisce: code_map solo con il suo
          // interruttore (F7 spec §4.5); `all` lo elenca comunque.
          tools: withTools
              ? [
                  ...builtIn,
                  ...?(extraTools == null || toolFilter == null
                      ? extraTools
                      : toolFilter(extraTools)),
                  ...?(foundTools == null
                      ? null
                      : (toolFilter ?? (t) => t)(foundTools())),
                ]
              : null,
        );
      } on OllamaCancelledException {
        throw const AgentRunCancelled();
      } on OllamaException catch (e) {
        throw agentTransportErrorFor(e, timeLimit: asked.timeLimit);
      }
      // Attach the usage the backend just reported, so the runner can total
      // tokens per run. Read immediately after the call — lastUsage is
      // per-request state on the shared client.
      return AgentChatReply(
        content,
        promptTokens: ollama.lastUsage?.promptTokens,
        completionTokens: ollama.lastUsage?.completionTokens,
        // Read immediately after the call, like lastUsage — both are
        // per-request state on the shared client.
        toolCalls: ToolCallParser().parseNative(ollama.lastToolCalls),
        // The backend's own word, or the app's: a stream that carries no
        // usage chunk (llama.cpp, by configuration) still ends with
        // `finish_reason: length` when it hit max_tokens — and before this
        // the runner took that half reply as whole (rete7, 2026-10-21).
        // The time limit and the repetition guard end a reply too
        // (`time_limit`, `repetition`), and so does a stream closed before
        // `[DONE]` (`interrupted`): all four are a reply cut short.
        // An engine that says nothing is read by the count, against the
        // total this call was asked with.
        truncated: _agentReplyWasCut(ollama, asked),
      );
    } finally {
      signal?.detachAbort();
    }
  };
}

/// Whether the reply [ollama] just gave stopped short: by the engine's or
/// the app's word ([replyWasCut]), else — an engine that says no reason — by
/// the completion having reached the total this call was asked with.
bool _agentReplyWasCut(OllamaService ollama, ModelParams asked) {
  final reason = ollama.lastFinishReason;
  if (reason != null) return replyWasCut(reason);
  final total = asked.maxTokens;
  return total != null && (ollama.lastUsage?.completionTokens ?? 0) >= total;
}

/// The agent's project context, in two (F7 spec §4.1): the user-authored
/// context (description, identity, rules, memory, skills index, plan, stack)
/// followed by the project's name, place and toolchain; and the list of its
/// source files, which the code map takes the place of. Joined on a line of their own
/// ([AgenticRunner.briefFallback]) they are the context of before, byte
/// for byte.
({String authored, String files}) _projectContextFor(
  String path,
  List<({String server, McpPrompt prompt})> prompts,
) => (authored: authoredContextFor(path, prompts), files: _projectFiles(path));

/// The authored half of [_projectContextFor] alone: what a new run asks for
/// ([AgenticRunner.projectContextOf]). Public for the tests; what it returns
/// has gone through [scrubSecretValues].
String authoredContextFor(
  String path,
  List<({String server, McpPrompt prompt})> prompts,
) {
  final authored = projectAssistantContext(path, mcpPrompts: prompts);
  final header = _projectHeader(path);
  // A rules or memory file may be a link to a secret: whatever the loaders
  // composed is filtered once more before the model reads it.
  return scrubSecretValues(
    authored.isEmpty ? header : '$authored\n\n$header',
    projectPath: path,
  );
}

/// Probes live machine state for the agent's `status` tool.
///
/// Riportava GPU e tok/s soltanto, mentre CPU, memoria, swap, dischi e
/// processi erano già misurati e cablati solo ai widget della plancia:
/// l'app non sapeva rispondere a «Com'è messo il sistema?», che è il primo
/// suggerimento che offre su una chat vuota. La riga dell'inferenza legge
/// il misuratore ([meter], o quello del processo) e la media di `/metrics`:
/// prima stampava il secchio dell'ultimo scrape, zero fra una risposta e
/// l'altra.
Future<String> _systemStatus([
  InferenceActivity? meter,
  String Function(String url, String model)? nameOf,
]) async {
  final buf = StringBuffer();

  final gpu = await GpuMetricsService().readPrimary();
  if (gpu != null) {
    final busy = gpu.busyPercent != null ? '${gpu.busyPercent}%' : 'n/a';
    final vram = (gpu.vramUsedMB != null && gpu.vramTotalMB != null)
        ? '${gpu.vramUsedMB}/${gpu.vramTotalMB} MB'
        : 'n/a';
    final temp = gpu.temperatureC != null
        ? '${gpu.temperatureC!.toStringAsFixed(0)}°C'
        : 'n/a';
    buf.write('GPU ${gpu.cardId}: busy $busy, VRAM $vram, temp $temp');
  } else {
    buf.write('GPU: no supported GPU detected');
  }
  final gpuLine = buf.toString();
  buf.clear();

  final inferenceLine = inferenceStatusLine(
    (meter ?? InferenceActivity.instance).value,
    await InferenceTelemetryService().read(),
    nameOf: nameOf,
  );

  final metrics = SystemMetricsService();
  // Due letture: il servizio calcola la CPU come delta fra due campioni, e
  // la prima restituisce sempre 0,0% — dire «CPU a riposo» sarebbe una
  // misura inventata.
  await metrics.loadMetrics();
  await Future<void>.delayed(const Duration(milliseconds: 400));
  final now = await metrics.loadMetrics();

  final shell = ShellService();
  List<ProcessInfo> topBy(String output) => output
      .split('\n')
      .skip(1)
      .where((l) => l.trim().isNotEmpty)
      .map(ProcessInfo.fromPsLine)
      .toList();
  List<ProcessInfo> topCpu = const [];
  List<ProcessInfo> topMemory = const [];
  var disks = const <DiskUsage>[];
  try {
    topCpu = topBy(await shell.readOutput('ps aux --sort=-%cpu | head -4'));
    topMemory = topBy(await shell.readOutput('ps aux --sort=-%mem | head -4'));
    disks = parseDiskUsage(
      await shell.readOutput(
        'df -B1G --output=target,pcent,avail,size -x tmpfs -x devtmpfs '
        '-x squashfs 2>/dev/null',
      ),
    );
  } catch (_) {
    // Senza `ps` o `df` il rapporto è più corto, non sbagliato.
  } finally {
    shell.dispose();
  }

  return formatSystemStatus(
    metrics: now,
    // Senza questi, il ramo per-mount e i verdetti di soglia non scattavano
    // MAI in produzione: il rapporto cadeva sempre sul totale aggregato, e
    // «Over threshold» era codice irraggiungibile.
    disks: disks,
    topCpu: topCpu,
    topMemory: topMemory,
    gpuLine: gpuLine,
    inferenceLine: inferenceLine,
  );
}

/// The project's name, place and toolchain, for the agent's system prompt:
/// three lines, each ending in a newline.
String _projectHeader(String path) {
  final name = path.split('/').where((s) => s.isNotEmpty).last;
  final title = projectTitleOf(path);
  final called = title == name ? name : '$title (folder $name)';
  final kind = detectProjectKind(path);
  return 'Project: $called\nLocation: $path\nToolchain: ${kind.label}\n';
}

/// Up to 60 of the project's source files, a `- path` line each, in the
/// order the disk lists them: what the context showed before the code map,
/// and still shows when the map is off or late.
String _projectFiles(String path) {
  final buf = StringBuffer();
  // Source roots by convention: lib/ (dart), src/ (most others), the root
  // itself for flat projects (asm, scripts).
  const sourceExts = {
    '.dart',
    '.py',
    '.js',
    '.ts',
    '.mjs',
    '.java',
    '.kt',
    '.c',
    '.h',
    '.cc',
    '.cpp',
    '.hpp',
    '.asm',
    '.s',
    '.go',
    '.rs',
  };
  final roots = [
    Directory('$path/lib'),
    Directory('$path/src'),
    Directory(path),
  ];
  final listed = <String>{};
  for (final root in roots) {
    if (!root.existsSync() || listed.length >= 60) continue;
    try {
      final recurse = root.path != path; // root folder: top-level only
      for (final f
          in root
              .listSync(recursive: recurse, followLinks: false)
              .whereType<File>()) {
        if (!sourceExts.any(f.path.endsWith)) continue;
        final rel = f.path.substring(path.length + 1);
        if (listed.add(rel)) {
          if (listed.length > 60) break;
          buf.writeln('- $rel');
        }
      }
    } catch (_) {}
  }
  return buf.toString();
}

/// Where the chat's agent runs keep their undo records. A provider so the
/// tests that write files keep theirs out of the user's home.
final agentCheckpointRootProvider = Provider<Directory Function()>(
  (ref) => FileCheckpoint.defaultRoot,
);

/// Provider for AI chat controller
final StateNotifierProvider<AiChatController, AiChatState>
aiChatControllerProvider = StateNotifierProvider<AiChatController, AiChatState>(
  (ref) {
    // Keeps the file Qwen holds at hand for the names the chat writes
    // down; a change rebuilds nothing.
    ref.listen(loadedQwenModelProvider, (_, _) {});
    // Start sampling GPU power now, so the first answer already has
    // energy to be charged with.
    ref.read(gpuEnergyMeterProvider);
    // The scope this chat is built on, and its sessions: until their
    // index is read the chat stands on the fallback session, and a send
    // waits for it (see `sessionsLoading`).
    final scope = ref.read(activeProjectProvider);
    final sessions = ref.read(chatSessionsProvider(scope).notifier);
    // La conversazione su cui la chat è costruita: le sue card.
    final sessionId = ref.read(activeChatSessionIdProvider);
    final broker = ref.read(interactionBrokerProvider);
    final interactionKey = chatInteractionKey(scope, sessionId);
    // Letti, non osservati: il client, il runner e la modalità cambiano
    // dal prossimo invio. Osservati, ricostruivano la chat — e la chiusura
    // della vecchia fermava il compito in corso («⏹ la chat è stata
    // chiusa mentre lavorava», 21 s dopo l'avvio, per un cambio in
    // Impostazioni → Motore). Resta solo lo store: progetto e conversazione,
    // che la guardia dello scope tiene fermi mentre un compito lavora.
    // The project's client, read at every send: its cloud engine when it
    // has one (spec 2026-11-20-cloud-engine-keys, §6.5).
    OllamaService projectLlm() => ref.read(
      projectLlmClientProvider(
        ProjectClientKey(projectPath: ref.read(activeProjectProvider)),
      ),
    );
    return AiChatController(
      projectLlm(),
      ref.read(aiOrchestratorProvider),
      ref.read(agentResponseParserProvider),
      llm: projectLlm,
      runner: () => ref.read(agentRunnerProvider),
      // The Chat profile, read at every reply: a slider counts from the
      // next one, and rebuilds nothing (R8).
      modelParams: ref.read(modelParamsSourceProvider),
      onActivity: (entry) => ref.read(activityLogProvider.notifier).log(entry),
      onAgentRun: (taskId, request, steps, meta) => ref
          .read(knowledgeGraphProvider.notifier)
          .recordRun(taskId, request, steps, meta: meta),
      onAnswer: (stats) => recordAnswerUsage(
        ref,
        stats,
        project: ref.read(activeProjectProvider),
      ),
      activeProject: () => ref.read(activeProjectProvider),
      // Letti a ogni invio: la modalità decide il tragitto di OGNI invio
      // — il campo di testo, ↻, «Riprova» — e non solo di quello dal
      // campo, com'era prima.
      agentMode: () => ref.read(agentModeProvider),
      modelName: ref.read(modelNamerProvider),
      enqueueBackground: (prompt, {required planMode, words}) => ref
          .read(backgroundAgentQueueProvider.notifier)
          .enqueue(
            prompt,
            projectPath: ref.read(activeProjectProvider),
            planMode: planMode,
            words: words,
            chatSession: ref.read(activeChatSessionIdProvider),
          ),
      onSent: (text) {
        final sessions = ref.read(
          chatSessionsProvider(ref.read(activeProjectProvider)).notifier,
        );
        // Il primo messaggio di una chat nuova ne diventa il titolo, e
        // ogni invio timbra l'ultimo uso: la lista ordina per quando ci
        // hai parlato, non per quando l'hai creata.
        sessions.maybeAutoTitle(text);
        sessions.touch();
      },
      historyStore: ref.watch(chatHistoryStoreProvider),
      checkpointRoot: ref.read(agentCheckpointRootProvider),
      sourceChanges: ref.read(sourceChangesProvider),
      sessionsLoading: sessions.current.loaded ? null : sessions.ready,
      successor: () => _chatNowOn(ref.container, scope),
      // Letto una volta: i controller della guardia sopravvivono a questo
      // provider, quindi un compito che finisce dopo la ricostruzione
      // della chat abbassa comunque la guardia.
      scopeGate: ChatScopeGate.read(ref.read),
      // Letti all'avvio di ogni compito: un tetto cambiato vale dal
      // prossimo, e la chat non si ricostruisce per questo.
      autopilotLimits: () => ref.read(autopilotLimitsProvider),
      // La chat tiene il modello finché risponde o lavora a un compito:
      // il background aspetta.
      inferenceGate: ref.read(inferenceGateProvider),
      // Il misuratore del processo (D1): la riga sotto la risposta e il
      // resoconto del compito leggono i loro numeri da qui. Letto dal
      // provider e non dal singleton, così un test con l'override resta
      // coerente col client.
      inferenceActivity: ref.read(inferenceActivityProvider),
      visionModel: () => ref.read(extendedSettingsProvider).ollamaVisionModel,
      // Chiesto al motore della chat a ogni invio con immagini: solo un sì
      // dichiarato le fa leggere a lui (chi non dice niente legge testo).
      chatSeesImages: (url, model) async =>
          (await ref
                  .read(engineProbeProvider)
                  .readVision(
                    LocalAiPresets.backendForUrl(url),
                    baseUrl: url,
                    model: model,
                  ))
              .readsImages,
      useChatEngineForImages: () =>
          ref.read(extendedSettingsProvider).visionUseChatEngine,
      // Prima di un turno del lettore: Ollama ha il modello, e dice che
      // legge le immagini? La versione solo se /api/show tace: distingue un
      // Ollama spento da un modello che non c'è più.
      checkReader: (model) async {
        final admin = ref.read(ollamaAdminProvider);
        final show = await admin.show(model);
        final version = show == null ? await admin.version() : null;
        return readerReadyFrom(show: show, version: version);
      },
      // Letti adesso: alla chiusura della chat il provider è già scaduto.
      cancelInteractions: () => broker.cancelSession(interactionKey),
      rulesBlock: () {
        final p = ref.read(activeProjectProvider);
        if (p != null) {
          return projectAssistantContext(
            p,
            mcpPrompts: ref.read(mcpRegistryProvider).prompts,
            // The plain chat sends no tools: only the person's /name.
            skillTool: false,
          );
        }
        // Chat globale: data, giornata e memoria della sandbox — la
        // stessa dove remember scrive quando nessun progetto è attivo
        // (VOX-C: prima quei fatti erano scritti e mai riletti).
        final home = userHomeDir() ?? '';
        final recap = ref.read(dayRecapProvider);
        return globalAssistantContext(
          now: DateTime.now(),
          memoryBlock: const ProjectMemoryService().globalMemoryBlock(
            '$home/BrainiacPlus/agent_workspace',
          ),
          recapLine: recap.isEmpty
              ? null
              : '${recap.headline} ${recap.reasonLine}',
        );
      },
    );
  },
);

/// The chat of [scope] now, or null when the scope has moved on. Through
/// the container: a send that waited for the sessions index runs after
/// [aiChatControllerProvider] rebuilt, and the read reaches the new chat.
AiChatController? _chatNowOn(ProviderContainer container, String? scope) =>
    container.read(activeProjectProvider) == scope
    ? container.read(aiChatControllerProvider.notifier)
    : null;

/// Persists the conversation to a JSON file in the app-support directory, so
/// the chat survives app restarts. Scoped to (active project, active chat
/// session): each project keeps its own set of conversations, and switching
/// either one swaps the store — which rebuilds the controller with the right
/// history through the exact same mechanism.
final chatHistoryStoreProvider = Provider<ChatHistoryStore>((ref) {
  final project = ref.watch(activeProjectProvider);
  final sessionId = ref.watch(activeChatSessionIdProvider);
  final fileName = chatHistoryFileName(project, sessionId: sessionId);
  return JsonFileChatHistoryStore(() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/$fileName');
  });
});

/// AI Chat State
class AiChatState {
  final List<AiMessage> messages;
  final bool isLoading;
  final String? error;

  /// Result of the latest multi-agent pipeline run (null before first message)
  final AgentTask? lastPipelineResult;

  /// Live activity of the current agentic run (files, phase, timing), or null
  /// when no agent run is in flight. Powers the in-chat neural dashboard.
  final AgentActivity? activity;

  AiChatState({
    this.messages = const [],
    this.isLoading = false,
    this.error,
    this.lastPipelineResult,
    this.activity,
  });

  AiChatState copyWith({
    List<AiMessage>? messages,
    bool? isLoading,
    String? error,
    AgentTask? lastPipelineResult,
    AgentActivity? activity,
    bool clearActivity = false,
  }) {
    return AiChatState(
      messages: messages ?? this.messages,
      isLoading: isLoading ?? this.isLoading,
      error: error,
      lastPipelineResult: lastPipelineResult ?? this.lastPipelineResult,
      activity: clearActivity ? null : (activity ?? this.activity),
    );
  }
}

/// AI Chat Controller
class AiChatController extends StateNotifier<AiChatState> {
  final OllamaService _fixedLlm;

  /// The client for the next call: the app's current one when [llm] was
  /// given, else the one passed at construction. A reply or a task reads it
  /// once at its start and keeps it to the end.
  OllamaService get _ollamaService => _llm?.call() ?? _fixedLlm;

  /// The model [llm]'s last call answered with: what a run records in the
  /// usage ledger. The run's own client, captured when it started: reading
  /// the provider again after the chat closed would throw.
  String? _modelOf(OllamaService llm) {
    final m = _servedModel(llm);
    return m.isEmpty ? null : m;
  }

  /// The same, as the person knows it: the file Qwen holds, not its alias.
  String _servedModel(OllamaService llm) {
    final m = llm.lastModel;
    return m.isEmpty ? m : modelName?.call(llm.lastBackendUrl, m) ?? m;
  }

  final OllamaService Function()? _llm;

  /// Where a reply reads its parameters, at the moment of the reply: the
  /// Chat profile's lengths, sampling, reasoning and protections (spec
  /// 2026-10-20-model-params). The defaults when the chat is built with no
  /// app around it.
  final ModelParamsSource _modelParams;

  /// Backend-aware troubleshooting text for chat error bubbles: names the
  /// actual configured endpoints instead of a stale hardcoded URL.
  String _backendHelp() {
    final s = _ollamaService;
    final fallbackLine = s.fallbackBaseUrl == null
        ? ''
        : '- Provato anche: ${EngineFamily.placeForUrl(s.fallbackBaseUrl!)} '
              '(`${s.fallbackBaseUrl}`)\n';
    return '- Motore scelto: **${EngineFamily.placeForUrl(s.baseUrl)}** '
        '(`${s.baseUrl}`, modello `${s.model}`)\n'
        '$fallbackLine'
        '- Avvialo o cambialo in $kSettingsEngine, poi premi **Riprova**.';
  }

  final AiOrchestratorService _orchestrator;
  final AgentResponseParser _responseParser;

  /// Reports user queries to the app-wide activity log.
  final void Function(ActivityEntry entry)? onActivity;

  /// Agentic loop: when present, [sendAgentTask] lets the assistant actually
  /// carry out multi-step work (write files, run commands) instead of only
  /// replying with text. The current one — mode, project and client as they
  /// are now; a task keeps the runner it started with.
  AgenticRunner? get agentRunner => _runner?.call() ?? _fixedRunner;
  final AgenticRunner? _fixedRunner;
  final AgenticRunner? Function()? _runner;

  /// Records a finished agentic run into the shared knowledge graph. Called
  /// for every terminal outcome — completed, stopped, and failed alike — with
  /// the run's [RunMeta] so the graph is a full observability record.
  final void Function(
    String taskId,
    String request,
    List<AgentStep> steps,
    RunMeta meta,
  )?
  onAgentRun;

  /// A chat-mode answer finished, with its stats: feeds the usage ledger.
  /// Agent runs reach it through [onAgentRun] instead.
  final void Function(AnswerStats stats)? onAnswer;

  /// The project path the run is scoped to, or null for the sandbox. Injected
  /// as a callback (same pattern as [rulesBlock]) so recording can label the
  /// run without coupling the controller to the scope provider. Whether a
  /// run is a plan comes from its runner, which is what simulates writes.
  final String? Function()? activeProject;

  /// Persists the conversation across restarts. Null disables persistence
  /// (e.g. in tests) — the controller then behaves as an ephemeral chat.
  final ChatHistoryStore? historyStore;

  /// Returns the active project's rules block (or empty), prepended to the chat
  /// system prompt so plain chat honors the user's project rules too. Injected
  /// as a callback to keep the controller decoupled from the filesystem.
  final String Function()? rulesBlock;

  /// Chiude le card (domande e approvazioni) che questa chat ha in attesa:
  /// Stop, o la chat che si chiude. Null = nessuna card da chiudere.
  final void Function()? cancelInteractions;

  /// Il modello vision per i messaggi con immagini (stesso pattern di
  /// [rulesBlock]): vuoto = nessuno, e la chat lo dice invece di fingere.
  final String Function()? visionModel;

  /// The images of a message made ready for the model: photos over 4 MB
  /// shrunk, every image left at home with its reason ([imagePayload] by
  /// default). Injectable: a test brings its own files.
  final Future<ImagePayload> Function(List<ChatAttachment> attachments)
  _buildImagePayload;

  /// Whether the chat engine at `baseUrl` says `model` reads images, asked
  /// at a send that carries some (Ollama's capabilities, llama.cpp's
  /// `/props`, a `/v1/models` entry). Null: nobody to ask, text only.
  final Future<bool> Function(String baseUrl, String model)? chatSeesImages;

  /// Whether the person keeps the chat engine for images when it reads
  /// them (Settings, «Leggi con il modello di chat»); null: kept.
  final bool Function()? useChatEngineForImages;

  /// How long [chatSeesImages] may take: no answer by then counts as text
  /// only. Loopback answers in milliseconds; this only bounds a hung
  /// server.
  final Duration visionProbeCap;

  /// What Ollama says of the reader before a turn that goes to it
  /// ([readerReadyFrom]): the check that replaces the main engine's on a
  /// reader turn. Null: nobody to ask, the turn goes and says if it fails.
  final Future<ReaderReady> Function(String model)? checkReader;

  /// How long [checkReader] may take: no answer by then counts as an
  /// Ollama that is off.
  final Duration readerCheckCap;

  /// La guardia dello scope: mentre un compito agente lavora, la chat non
  /// cambia progetto né conversazione sotto di lui. Null nei test che non
  /// la riguardano.
  final ChatScopeGate? scopeGate;

  /// I tetti dell'autopilota per il prossimo compito. Null = spento: un
  /// segmento solo, come prima che esistesse.
  final AutopilotLimits Function()? autopilotLimits;

  /// Come l'autopilota aspetta un motore che non risponde. Iniettabile:
  /// nei test non si aspetta davvero.
  final CancellableDelay? autopilotDelay;

  /// Dice agli agenti in background che la chat sta usando il modello:
  /// aspettano invece di rallentarla. Null nei test che non la riguardano.
  final InferenceGate? inferenceGate;

  /// Il misuratore che il client alimenta (D1). Ogni risposta e ogni
  /// compito aprono un ambito suo ([InferenceScope]): le chiamate al modello
  /// fatte dentro sono di quella risposta o di quel compito, e a fine corsa
  /// la riga sotto la risposta e il resoconto leggono da qui i numeri che
  /// il chip mostra — gli stessi per costruzione. Niente del misuratore
  /// entra in [AiChatState]: i suoi tick non toccano lo stato della chat.
  final InferenceActivity _inferenceActivity;

  /// La modalità della chat adesso (la pill nella testata). Null = solo
  /// conversazione, come una chat senza modalità.
  final AgentMode Function()? agentMode;

  /// Il nome vero del modello servito a un indirizzo: Qwen risponde sempre
  /// con lo stesso alias, qualunque file abbia caricato. Null = com'è.
  final String Function(String url, String model)? modelName;

  /// Mette [prompt] nella coda in background e ne ritorna l'id. `words`: le
  /// parole che la persona ha scritto per chiederlo, se le ha scritte lei.
  final String Function(String prompt, {required bool planMode, String? words})?
  enqueueBackground;

  /// L'ordine della persona per la run che sta partendo: lo prende
  /// [_runAgent], una volta.
  PersonOrder? _nextOrder;

  /// Un invio è partito con [text]: titolo e ultimo uso della sessione.
  final void Function(String text)? onSent;

  /// Where «Annulla le modifiche» says the files it put back or removed:
  /// the code map reads the project again. Null = nobody to tell.
  final SourceChanges? sourceChanges;

  /// Finché l'indice delle conversazioni dello scope non è letto, questa
  /// chat sta sulla conversazione di ripiego; quando l'indice ne nomina
  /// un'altra, la chat si ricostruisce lì. Null quando l'indice era già
  /// letto alla costruzione.
  Future<void>? _sessionsLoading;

  /// La chat dello stesso scope adesso: quella che ha preso il posto di
  /// questa, se l'indice ha cambiato conversazione. Null se lo scope è
  /// cambiato nel frattempo.
  final AiChatController? Function()? _successor;

  AiChatController(
    this._fixedLlm,
    this._orchestrator,
    this._responseParser, {
    OllamaService Function()? llm,
    AgenticRunner? Function()? runner,
    ModelParamsSource? modelParams,
    this.onActivity,
    AgenticRunner? agentRunner,
    this.onAgentRun,
    this.onAnswer,
    this.historyStore,
    this.rulesBlock,
    this.cancelInteractions,
    this.visionModel,
    Future<ImagePayload> Function(List<ChatAttachment> attachments)?
    buildImagePayload,
    this.chatSeesImages,
    this.useChatEngineForImages,
    this.visionProbeCap = const Duration(seconds: 3),
    this.checkReader,
    this.readerCheckCap = const Duration(seconds: 4),
    this.activeProject,
    this.scopeGate,
    this.autopilotLimits,
    this.autopilotDelay,
    this.inferenceGate,
    InferenceActivity? inferenceActivity,
    this.agentMode,
    this.modelName,
    this.enqueueBackground,
    this.onSent,
    this.sourceChanges,
    Directory Function()? checkpointRoot,
    Future<void>? sessionsLoading,
    AiChatController? Function()? successor,
  }) : _llm = llm,
       _runner = runner,
       _modelParams = modelParams ?? ModelParamsSource.defaults,
       _buildImagePayload = buildImagePayload ?? imagePayload,
       _fixedRunner = agentRunner,
       _inferenceActivity = inferenceActivity ?? InferenceActivity.instance,
       _checkpointRoot = checkpointRoot ?? FileCheckpoint.defaultRoot,
       _sessionsLoading = sessionsLoading,
       _successor = successor,
       super(AiChatState()) {
    _initialize();
    restored = _restore();
    final store = historyStore;
    if (store is ReservableChatHistory) {
      _lateArrivals = store.lateArrivals.listen(_takeLateArrivals);
    }
  }

  /// Completes when the saved conversation has been read back.
  late final Future<void> restored;

  /// Where agent-run undo records live. Injectable for tests.
  final Directory Function() _checkpointRoot;

  /// Agent result message id → what that run changed, for «Annulla».
  final Map<String, FileCheckpoint> _undoable = {};

  /// Whether the run reported by [messageId] can still be undone.
  bool canUndo(String messageId) => _undoable.containsKey(messageId);

  /// Puts back every file the run changed and removes the files it created.
  /// An agent that wrote the wrong thing used to leave you to fix it by hand.
  Future<void> undoAgentChanges(String messageId) async {
    final checkpoint = _undoable.remove(messageId);
    if (checkpoint == null) return;
    final touched = await checkpoint.restore();
    final changes = sourceChanges;
    if (changes != null) touched.forEach(changes.wroteFile);
    state = state.copyWith(
      messages: [
        ...state.messages,
        assistantMessage(
          '↩️ **Modifiche annullate:** ripristinati ${touched.length} file '
          'com\'erano prima di quel compito.',
          agentId: 'coordinator',
          intent: 'action',
        ),
      ],
    );
  }

  /// Gate so persistence starts only after the prior conversation has been
  /// loaded — otherwise the fresh greeting written at construction would
  /// clobber the saved history before [_restore] gets to read it.
  bool _restored = false;

  /// Every settled state change is written to disk. We skip in-flight states
  /// (`isLoading`) so a streaming reply isn't re-serialized on every chunk —
  /// only the final message is persisted.
  @override
  set state(AiChatState value) {
    super.state = value;
    _lastMessages = value.messages;
    if (_restored && historyStore != null && !value.isLoading) {
      historyStore!.save(value.messages);
    }
  }

  /// I messaggi dell'ultimo stato, leggibili anche a controller chiuso:
  /// dopo dispose `state` lancia, e la run che finisce dopo deve poter
  /// lasciare la sua riga di chiusura nella cronologia.
  List<AiMessage> _lastMessages = const [];

  /// La chat è stata chiusa (cambio di progetto, di conversazione, di
  /// impostazioni) mentre un compito lavorava: si ferma la run invece di
  /// lasciarla scrivere file senza nessun «Ferma» a schermo.
  @override
  void dispose() {
    // Il posto in fila prima di fermare la run: la chat che prende il
    // posto di questa legge il file DOPO la riga di chiusura, non prima —
    // e il suo primo salvataggio non la cancella più.
    final store = historyStore;
    if (_activeSignal != null && store is ReservableChatHistory) {
      _orphanSlot = store.reserve();
    }
    _activeSignal?.cancel();
    cancelInteractions?.call();
    _lateArrivals?.cancel();
    super.dispose();
  }

  /// Il turno riservato alla riga di chiusura di una run rimasta orfana.
  ChatHistorySlot? _orphanSlot;

  /// Chiude nella cronologia salvata un compito la cui chat è stata chiusa
  /// mentre lavorava: i passi arrivati dopo e la riga che dice cosa è
  /// successo. Prima la run finiva su un controller morto, e in debug il
  /// primo `state =` dopo dispose lanciava.
  ///
  /// [task] goes with the line: the chat that reopens offers «Continua» on
  /// it, which starts the task over from its request.
  void _closeOrphanedRun(
    List<AiMessage> lateSteps, {
    required AgentTaskRecord task,
  }) {
    final messages = [
      ..._lastMessages,
      ...lateSteps,
      assistantMessage(
        '⏹ **Compito fermato:** la chat è stata chiusa mentre lavorava. Una '
        'parte del lavoro potrebbe essere già stata applicata.'
        '${task.resumable ? ' **Continua** lo riprende dalla richiesta.' : ''}',
        agentId: 'coordinator',
        intent: 'action',
        task: task,
      ),
    ];
    final slot = _orphanSlot;
    _orphanSlot = null;
    if (slot != null) {
      slot.save(messages);
    } else {
      historyStore?.save(messages);
    }
  }

  /// Loads any persisted conversation and, if present, shows it in place of the
  /// fresh greeting — so reopening the app continues where you left off.
  Future<void> _restore() async {
    List<AiMessage>? saved;
    try {
      saved = await historyStore?.load();
      if (saved != null && saved.isNotEmpty && mounted) {
        // Quello che è arrivato mentre il file si leggeva resta, dopo la
        // storia: la lettura può aspettare che una chat chiusa a metà
        // compito scriva la sua riga, e un messaggio inviato intanto non
        // deve sparire sotto la storia.
        final known = {for (final m in saved) m.id};
        final early = state.messages.where(
          (m) => m.id != greetingId && !known.contains(m.id),
        );
        state = state.copyWith(messages: [...saved, ...early]);
        await _recoverTasks(saved);
        // «Continua» e «Annulla» arrivano dopo la lettura dei registri, e
        // il pannello li legge solo quando lo stato cambia: senza questo
        // comparivano al primo aggiornamento qualsiasi, anche 8 s dopo.
        if (mounted) state = state.copyWith(error: state.error);
      }
    } finally {
      // Comunque vada il recupero, da qui la chat si salva: un registro
      // illeggibile lasciava la chat muta su disco a ogni apertura.
      _restored = true;
    }
    // Un invio arrivato prima della fine della lettura non si era salvato:
    // lo si scrive adesso, o un compito finito intanto resta solo in
    // memoria fino al messaggio dopo.
    if (mounted &&
        !state.isLoading &&
        state.messages.any((m) => m.id != greetingId) &&
        !_sameIds(state.messages, saved ?? const [])) {
      // Non si aspetta: `restored` è ciò che un invio attende, e la
      // scrittura può stare in fila dietro il turno riservato da una chat
      // chiusa a metà compito. Il salvataggio raccoglie da sé i suoi errori:
      // parte senza attesa, come quelli di `state =`.
      unawaited(historyStore?.save(state.messages));
    }
  }

  /// Rimette in piedi, dalla cronologia letta, quello che viveva solo nel
  /// controller: la memoria dell'agente, il «Continua» dell'ultimo compito
  /// fermato e gli «Annulla» dei compiti il cui registro è ancora su disco.
  ///
  /// Prima un riavvio (o la chat ricostruita) li perdeva tutti e tre mentre
  /// la cronologia mostrava ancora la run ferma: restava solo ↻, e un
  /// «continua» scritto partiva come compito nuovo, la cui richiesta era
  /// la parola «continua».
  Future<void> _recoverTasks(List<AiMessage> saved) async {
    // I turni registrati mentre il file si leggeva (un compito finito
    // intanto) vengono dopo la storia, non al suo posto.
    final since = [..._agentHistory];
    _agentHistory
      ..clear()
      ..addAll(_agentTurnsFrom(saved))
      ..addAll(since);
    if (_agentHistory.length > _maxAgentTurns) {
      _agentHistory.removeRange(0, _agentHistory.length - _maxAgentTurns);
    }
    await _recoverControls(saved);
  }

  /// «Annulla» on the reports in [messages] whose undo record is still on
  /// disk, «Continua» on the latest when it can be resumed.
  Future<void> _recoverControls(List<AiMessage> messages) async {
    final latest = messages.lastIndexWhere((m) => m.task != null);
    final root = _checkpointRoot();
    final seen = <String>{};
    for (var i = messages.length - 1; i >= 0; i--) {
      final message = messages[i];
      final record = message.task;
      if (record == null) continue;
      final id = record.checkpointId;
      FileCheckpoint? checkpoint;
      // Segmenti dello stesso compito condividono il registro: l'«Annulla»
      // sta sul resoconto più recente, com'era prima del riavvio.
      if (id != null && seen.add(id)) {
        checkpoint = await _loadCheckpoint(Directory('${root.path}/$id'));
        if (!mounted) return;
        if (checkpoint != null) {
          _undoable
            ..removeWhere((_, older) => older.id == id)
            ..[message.id] = checkpoint;
        }
      }
      if (i == latest && record.resumable) {
        _resumable[message.id] = (
          // La run sospesa non sopravvive al riavvio: si riparte dalla
          // richiesta, con quello che ha già fatto nella memoria.
          run: null,
          request: record.request,
          // Il registro del compito, anche vuoto, perché un solo
          // «Annulla» disfi tutti i segmenti. Senza (un piano non ne ha)
          // lo crea la ripresa, se riparte scrivendo davvero.
          checkpoint:
              checkpoint ??
              (id == null
                  ? null
                  : FileCheckpoint(
                      id: id,
                      store: Directory('${root.path}/$id'),
                    )),
          changed: record.changed.toSet(),
          planMode: record.planMode,
          // Di quale telefono fosse il registro non lo dice: la ripresa è di
          // chi la chiede adesso.
          phone: null,
        );
      }
    }
  }

  /// Una chat chiusa a metà compito ha scritto la sua chiusura dopo che
  /// questa aveva già letto il file: il suo turno era scaduto, perché lo
  /// strumento in corso (una build, una verifica) non si ferma con
  /// «Ferma». Arrivava sul file e non qui, e il primo salvataggio di questa
  /// chat la cancellava: la richiesta e la riga di chiusura sparivano.
  ///
  /// Vanno in coda, come nel file; con loro la memoria dell'agente e i
  /// pulsanti, come dopo un riavvio: l'ultimo compito vince «Continua».
  void _takeLateArrivals(List<AiMessage> added) {
    if (!mounted) return;
    final known = {for (final m in state.messages) m.id};
    final late = [
      for (final m in added)
        if (m.id != greetingId && !known.contains(m.id)) m,
    ];
    if (late.isEmpty) return;
    state = state.copyWith(
      messages: [...state.messages, ...late],
      error: state.error,
    );
    _agentHistory.addAll(_agentTurnsFrom(late));
    if (_agentHistory.length > _maxAgentTurns) {
      _agentHistory.removeRange(0, _agentHistory.length - _maxAgentTurns);
    }
    if (late.any((m) => m.task != null)) _resumable.clear();
    unawaited(
      _recoverControls(late).then((_) {
        if (mounted) state = state.copyWith(error: state.error);
      }),
    );
  }

  StreamSubscription<List<AiMessage>>? _lateArrivals;

  /// Il registro di un compito, o null quando non si legge: un «Annulla»
  /// in meno, mai una chat che non si riapre.
  static Future<FileCheckpoint?> _loadCheckpoint(Directory store) async {
    try {
      return await FileCheckpoint.load(store);
    } catch (_) {
      return null;
    }
  }

  /// La memoria dell'agente ricostruita dalla cronologia: per ogni turno
  /// che è stato un compito, la richiesta e il resoconto. Le cronologie
  /// salvate prima dei record danno il messaggio dell'utente e l'ultima
  /// riga del compito: meno, ma il compito c'è.
  static List<AgentTurn> _agentTurnsFrom(List<AiMessage> messages) {
    final turns = <AgentTurn>[];
    for (var i = 0; i < messages.length; i++) {
      if (!messages[i].opensTurn) continue;
      final next = messages.indexWhere((m) => m.opensTurn, i + 1);
      final turn = messages.sublist(i + 1, next < 0 ? messages.length : next);
      if (!_isAgentTurn(turn)) continue;
      AgentTaskRecord? record;
      for (final m in turn.reversed) {
        if (m.task != null) {
          record = m.task;
          break;
        }
      }
      final last = turn.lastWhere((m) => m.role == 'assistant');
      turns
        ..add(AgentTurn('user', record?.request ?? messages[i].content))
        ..add(AgentTurn('assistant', record?.digest ?? _clip(last.content)));
    }
    return turns.length > _maxAgentTurns
        ? turns.sublist(turns.length - _maxAgentTurns)
        : turns;
  }

  /// Quanti turni della memoria dell'agente si tengono: 8 scambi.
  static const _maxAgentTurns = 16;

  static String _clip(String text, [int max = 1500]) =>
      text.length > max ? '${text.substring(0, max)}…' : text;

  static bool _sameIds(List<AiMessage> a, List<AiMessage> b) =>
      a.length == b.length &&
      [for (var i = 0; i < a.length; i++) a[i].id == b[i].id].every((x) => x);

  /// Rolling conversation the agent sees across turns, so follow-ups like
  /// "show me what you changed" have the context of the prior work.
  final List<AgentTurn> _agentHistory = [];

  /// Signal of the inline agent run currently in flight, if any — lets the
  /// Stop button abort the in-flight model call, not just wait it out.
  CancellationSignal? _activeSignal;

  /// Aborts the inline agent run in flight, if any.
  /// Le card che la run aspettava si chiudono con lei: senza, la run
  /// restava appesa a una domanda che nessuno avrebbe più visto.
  void stopAgentTask() {
    _activeSignal?.cancel();
    cancelInteractions?.call();
  }

  /// Una domanda o un'approvazione dell'agente, com'è finita, resta nella
  /// conversazione: la persona rivede cosa ha deciso, il modello lo rilegge.
  void recordInteraction(InteractionRecord record) {
    if (!mounted) return;
    final message = AiMessage(
      id: newMessageId(),
      role: 'assistant',
      content: record.transcriptText,
      timestamp: DateTime.now(),
      agentId: 'coordinator',
      intent: 'action',
      interaction: record,
    );
    state = state.copyWith(messages: [...state.messages, message]);
    historyStore?.save(state.messages);
  }

  /// The plain chat reply streaming right now, if any.
  CancelToken? _replyCancel;
  bool _replyStopped = false;

  /// Stops the chat reply being written. What arrived so far stays, as the
  /// answer — the way every assistant's stop button works. Before, only an
  /// agent run could be stopped: a long chat reply had to be waited out.
  void stopReply() {
    if (_replyCancel == null) return;
    _replyStopped = true;
    _replyCancel!.cancel('stopped by user');
  }

  /// True while a plain chat reply is streaming and can be stopped.
  bool get canStopReply => _replyCancel != null;

  /// Asks the last question again: «Riprova» after an error, «Rigenera»
  /// for a different answer — in the mode the chat is in NOW, through the
  /// same door as the composer ([sendComposed]).
  ///
  /// Andava dritto alla conversazione: con la pill su Agent, ↻ su un
  /// compito fermato rispondeva «passa ad Agent mode» senza eseguire
  /// niente (2026-10-12).
  ///
  /// A reply is dropped and asked again. A task's log is not: its bubbles
  /// record files that really changed. The task runs again instead, from
  /// the request it was working on — not from a bare «continua». A reply
  /// to a «continua» asked again in Agent takes up the task it continues
  /// (see [_sendAgent]).
  ///
  /// A spoken request stays spoken: asked again, it is a conversation, as
  /// it was the first time. ↻ used to send it through the Agent path.
  ///
  /// A question asked again carries its files and images again: «Riprova»
  /// after a reader that did not answer used to send the text alone, and
  /// the image it asked to retry was lost.
  Future<void> retryLast() async {
    if (state.isLoading) return;
    final messages = state.messages;
    final lastUser = messages.lastIndexWhere((m) => m.opensTurn);
    if (lastUser < 0) return;
    final question = messages[lastUser];
    final conversationOnly = question.isSpoken || question.isFromPhone;
    if (!conversationOnly && _isAgentTurn(messages.skip(lastUser + 1))) {
      final queued = _isQueuedTurn(messages.skip(lastUser + 1));
      // A «continua» sent to the queue: the task it took up, as then.
      final taken = queued && isContinueRequest(question.content)
          ? _continuedTask(messages.sublist(0, lastUser))
          : null;
      return sendComposed(
        taken?.request ?? _taskRequestAt(messages, lastUser),
        origin: ComposeOrigin.retry,
        background: queued,
      );
    }
    state = state.copyWith(messages: messages.sublist(0, lastUser));
    await sendComposed(
      question.content,
      attachments: [
        for (final path in question.filesPaths ?? const <String>[])
          ChatAttachment.forFile(path),
      ],
      origin: question.isSpoken
          ? ComposeOrigin.voice
          // Una frase del telefono senza permesso resta conversazione anche
          // rifatta dal PC: ↻ non le dà gli strumenti che il telefono non ha.
          : question.isFromPhone
          ? ComposeOrigin.phone
          : ComposeOrigin.retry,
    );
  }

  /// What ↻ on the last reply does: true when it runs a task again (the
  /// last turn was an agent run, or a «continua» that takes one up, and
  /// the mode executes), false when it asks for a different answer.
  bool get retryRerunsTask {
    final messages = state.messages;
    final lastUser = messages.lastIndexWhere((m) => m.opensTurn);
    if (lastUser < 0 || !agentEnabled) return false;
    final mode = agentMode?.call() ?? AgentMode.chat;
    if (!mode.executesTools ||
        messages[lastUser].isSpoken ||
        messages[lastUser].isFromPhone) {
      return false;
    }
    if (_isAgentTurn(messages.skip(lastUser + 1))) return true;
    return isContinueRequest(messages[lastUser].content) &&
        _continuedTask(messages.sublist(0, lastUser)) != null;
  }

  /// Sends what the user composed the way the current mode says: an agent
  /// task (inline or in the background queue) or a conversation message.
  ///
  /// THE door for a user-visible send. Only the composer used to read the
  /// mode; every other button went to the conversation, whatever the pill
  /// said. Every send also stamps the session (title, last used).
  ///
  /// [phoneDeviceId]: with [ComposeOrigin.phone], the linked phone that
  /// sent it. The task it starts (or takes up) is that phone's: what the
  /// agent schedules for it is saved paused, with the phone's tag, and
  /// waits for the PC to confirm it ([AgentToolExecutor.phoneOrigin]).
  /// Without the id it is a phone all the same, one that is not known.
  ///
  /// [background]: this one task goes to the background queue and the chat
  /// stays free. Chosen at each send, beside «Invia»: it used to be a
  /// switch in the header, and one left on sent the next task away too.
  Future<void> sendComposed(
    String text, {
    List<ChatAttachment> attachments = const [],
    ComposeOrigin origin = ComposeOrigin.composer,
    bool allowAgent = false,
    String? phoneDeviceId,
    bool background = false,
  }) async {
    if (text.trim().isEmpty && attachments.isEmpty) return;
    if (_sessionsLoading != null) {
      final settled = await _settledChat();
      if (settled != null) {
        return settled.sendComposed(
          text,
          attachments: attachments,
          origin: origin,
          allowAgent: allowAgent,
          phoneDeviceId: phoneDeviceId,
          background: background,
        );
      }
      if (!mounted) return;
    }
    // «continua» si risolve sulla storia: scritto mentre la chat la legge
    // ancora (dietro il turno riservato di una chat chiusa, fino a 5 s)
    // trovava una chat vuota, e partiva come compito «continua». Gli altri
    // invii non aspettano: restano dopo la storia quando arriva.
    if (!_restored && isContinueRequest(text)) {
      try {
        await restored;
      } catch (_) {
        // A restore that failed still leaves a chat to send in.
      }
      if (!mounted) return;
    }
    _stampSession(text);
    final mode = agentMode?.call() ?? AgentMode.chat;
    if (!(background && mode.executesTools) &&
        _addToRun(text, origin, allowAgent, phoneDeviceId)) {
      return;
    }
    final spoken = origin == ComposeOrigin.voice;
    // Senza il permesso, ciò che viene dal telefono resta segnato: ↻ dal PC
    // non gli dà strumenti nemmeno se nel frattempo la pill passa ad Agent.
    final fromPhone = origin == ComposeOrigin.phone && !allowAgent;
    if (!mode.executesTools) {
      return sendMessageStream(
        text,
        attachments: attachments,
        spoken: spoken,
        fromPhone: fromPhone,
      );
    }
    if (fromPhone) {
      // Un telefono che non ha il permesso di far lavorare l'agente
      // conversa soltanto, come la voce: il testo viene da fuori della
      // stanza, e le regole deterministiche non sostituiscono il «posso?».
      _notePhoneIsConversation();
      return sendMessageStream(
        text,
        attachments: attachments,
        reason: ConversationReason.phone,
        mode: mode,
        fromPhone: true,
      );
    }
    // The voice key (P5 v2, D11.4) passes allowAgent: pressed on purpose,
    // it is a typed request. The ambient ear does not.
    if (spoken && !allowAgent) {
      // La voce resta conversazione anche in Agent: una frase captata
      // dalla stanza non lancia comandi sulla macchina. Lo si dice, e il
      // modello non manda a cercare una modalità già accesa.
      _noteVoiceIsConversation();
      return sendMessageStream(
        text,
        attachments: attachments,
        reason: ConversationReason.voice,
        mode: mode,
        spoken: true,
      );
    }
    if (agentEnabled) {
      final enqueue = enqueueBackground;
      if (enqueue != null && background) {
        // Dispatch off the chat thread: enqueue and keep chatting.
        // «continua» manda in coda il compito che riprende, non la parola:
        // la coda riceveva «continua» mentre ↻ diceva «Riprova il
        // compito». La coda non riprende una run di questa chat, la rifà
        // dalla richiesta: il «Continua» di quella run qui se ne va, o
        // premuto ne farebbe partire una seconda copia.
        final task = isContinueRequest(text)
            ? _continuedTask(state.messages)
            : null;
        final taken = task?.resumable;
        if (taken != null) _resumable.remove(taken);
        // The queue keeps the request and sends it to the model: an age
        // secret key pasted in it goes hidden (spec 2026-11-23-env-github,
        // §6.8).
        noteBackgroundQueued(
          enqueue(
            scrubSecretValues(
              task?.request ?? text,
              projectPath: activeProject?.call(),
            ),
            planMode: mode.isReadOnly,
            words: origin == ComposeOrigin.composer && task == null
                ? text
                : null,
          ),
          text,
        );
        return;
      }
      _nextOrder = origin == ComposeOrigin.composer
          ? PersonOrder(text, DateTime.now())
          : null;
      try {
        return await _sendAgent(
          text,
          phone: origin == ComposeOrigin.phone ? phoneDeviceId ?? '' : null,
        );
      } finally {
        _nextOrder = null;
      }
    }
    // La pill può dire «Agent» mentre il runner non c'è: lo si dice prima
    // di rispondere, o una risposta che non ha eseguito niente sembra una
    // che ha eseguito e non ha trovato nulla.
    noteToolsUnavailable();
    return sendMessageStream(
      text,
      attachments: attachments,
      reason: ConversationReason.executorUnavailable,
      mode: mode,
    );
  }

  /// Un compito dell'agente è in corso e legge i messaggi che arrivano.
  bool get readsWhileWorking => _inbox != null && _activeSignal != null;

  /// La posta del compito in corso, e l'esecutore che lo svolge.
  ({RunInbox box, AgentToolExecutor executor})? _inbox;

  /// Aggiunge [text] al compito in corso: vero se l'ha preso. Mai dalla voce
  /// ambientale né da un telefono senza permesso: quelli non fanno lavorare
  /// l'agente, e aggiungere parole a un compito è farlo lavorare.
  bool _addToRun(
    String text,
    ComposeOrigin origin,
    bool allowAgent,
    String? phoneDeviceId,
  ) {
    final inbox = _inbox;
    if (inbox == null) return false;
    if (origin != ComposeOrigin.composer && !allowAgent) return false;
    // Si sta fermando, o è troppo lungo per un turno: un altro invio
    // partirebbe accanto al compito.
    if (_activeSignal?.isCancelled != false ||
        text.length > kMidRunMessageMax) {
      return _refusedWhileBusy(text);
    }
    // Lo stesso controllo di un compito nuovo: una richiesta che da sola non
    // partirebbe non entra da qui.
    final checked = _orchestrator.runPipeline(text);
    _logQuery(text, checked);
    if (checked.verdict == AgentVerdict.blocked) {
      state = state.copyWith(
        messages: [
          ...state.messages,
          errorMessage(
            '🚫 **Bloccato dai controlli di sicurezza**\n\n${checked.summary}',
          ),
        ],
      );
      return true;
    }
    final phone = origin == ComposeOrigin.phone ? phoneDeviceId ?? '' : null;
    // Da qui in poi il compito fa anche quello che ha chiesto il telefono:
    // quello che pianifica aspetta il sì del computer.
    if (phone != null) inbox.executor.phoneOrigin ??= phone;
    // Parole nuove a metà compito («anzi, aspetta»): l'ordine di prima non
    // basta più da solo, e un messaggio chiede.
    inbox.executor.order = null;
    final message = userMessage(text, midRun: true);
    inbox.box.add((id: message.id, text: text, phone: phone));
    state = state.copyWith(messages: [...state.messages, message]);
    historyStore?.save(state.messages);
    return true;
  }

  /// I messaggi che il compito non ha fatto in tempo a leggere. Dopo un
  /// compito finito diventano il compito dopo; dopo uno fermato no (la
  /// persona ha detto basta, o c'è un «Continua» che andrebbe perso): si
  /// dice che non sono stati letti.
  Future<void> _afterRun(
    List<MidRunMessage> unread, {
    required bool finished,
  }) async {
    if (!mounted) return;
    if (finished && !state.isLoading) {
      final ids = {for (final m in unread) m.id};
      state = state.copyWith(
        messages: [
          for (final m in state.messages)
            if (!ids.contains(m.id)) m,
        ],
      );
      await _sendAgent(
        unread.map((m) => m.text).join('\n'),
        phone: unread.map((m) => m.phone).nonNulls.firstOrNull,
      );
      return;
    }
    state = state.copyWith(
      messages: [
        ...state.messages,
        assistantMessage(
          'Il compito si è fermato prima di leggere '
          '«${_clip(unread.map((m) => m.text).join(' · '), 160)}». '
          'Se serve ancora, scrivilo di nuovo.',
          agentId: 'coordinator',
          intent: 'note',
        ),
      ],
    );
  }

  /// Detta una volta per conversazione: ogni risposta a voce preceduta
  /// dalla stessa nota sarebbe rumore. «Svuota la chat» la porta via, e
  /// con lei questo segno.
  bool _voiceNoteShown = false;

  void _noteVoiceIsConversation() {
    if (_voiceNoteShown) return;
    _voiceNoteShown = true;
    state = state.copyWith(
      messages: [
        ...state.messages,
        assistantMessage(
          '${_toolsLead(_toolsMode)} ma dalla voce il messaggio parte '
          'come conversazione, senza strumenti: posso ragionare e proporre. '
          'Per farlo eseguire, scrivilo nella chat.',
          agentId: 'coordinator',
          intent: 'note',
        ),
      ],
    );
  }

  bool _phoneNoteShown = false;

  void _notePhoneIsConversation() {
    if (_phoneNoteShown) return;
    _phoneNoteShown = true;
    state = state.copyWith(
      messages: [
        ...state.messages,
        assistantMessage(
          '${_toolsLead(_toolsMode)} ma dal telefono si conversa soltanto: '
          'il messaggio parte senza strumenti, posso ragionare e proporre. '
          'Per farlo eseguire tocca «Chiedi il permesso» qui sotto, conferma '
          'sul computer e rimanda la richiesta. Oppure accendi «Può far '
          'lavorare l\'agente» sul computer, in Impostazioni → Telefoni.',
          agentId: 'coordinator',
          intent: 'note',
        ),
      ],
    );
  }

  /// Titolo e ultimo uso della sessione. Mai bloccante: un indice che non
  /// si scrive non deve fermare un invio.
  void _stampSession(String text) {
    try {
      onSent?.call(text);
    } catch (_) {}
  }

  /// Whether the assistant can execute tasks, not just chat about them.
  bool get agentEnabled => agentRunner != null;

  /// Runs [content] as an autonomous task: the assistant plans, writes files
  /// and runs commands step by step, and each step is posted to the chat so
  /// the user can follow the work as it happens.
  /// Records, in the chat log, that a task was handed to the background queue,
  /// so the composer stays free while the run proceeds in the Agents panel.
  void noteBackgroundQueued(String taskId, String prompt) {
    state = state.copyWith(
      messages: [
        ...state.messages,
        userMessage(prompt),
        assistantMessage(
          '$_queuedLead: la chat resta libera e lo segui nel pannello degli '
          'agenti in background.',
          agentId: 'coordinator',
          intent: 'action',
        ),
      ],
    );
    // Sul disco subito: com'è finito il compito torna in questa chat anche
    // se nel frattempo se ne è aperta un'altra.
    historyStore?.save(state.messages);
  }

  /// La modalità che le note senza strumenti e il prompt nominano: quella
  /// della pill. Agent quando la pill dice Chat: è la modalità in cui
  /// [sendAgentTask] fa partire un compito, qualunque cosa dica la pill.
  AgentMode get _toolsMode {
    final mode = agentMode?.call();
    return mode != null && mode.executesTools ? mode : AgentMode.agent;
  }

  /// Dice che il messaggio parte SENZA strumenti benché la modalità dica
  /// Agent (o Plan) — il runner non c'è. Taceva, e una risposta che non ha
  /// eseguito niente è indistinguibile da una che ha eseguito e non ha
  /// trovato nulla.
  void noteToolsUnavailable() {
    state = state.copyWith(
      messages: [
        ...state.messages,
        assistantMessage(
          '${_toolsLead(_toolsMode)} ma l\'esecutore non è disponibile: '
          'questo messaggio parte come conversazione, senza strumenti. '
          'Posso ragionare e proporre, non eseguire.',
          agentId: 'coordinator',
          // Una nota, non il resoconto di una run: ↻ dopo di lei rifà la
          // domanda, non un compito.
          intent: 'note',
        ),
      ],
    );
  }

  /// Runs [content] as an agent task, whatever the pill says: the project
  /// page's console «Risolvi con AI» and plan steps, which set Agent mode
  /// themselves. Stamps the session like every other send.
  Future<void> sendAgentTask(String content) async {
    if (content.trim().isEmpty) return;
    if (_sessionsLoading != null) {
      final settled = await _settledChat();
      if (settled != null) return settled.sendAgentTask(content);
      if (!mounted) return;
    }
    if (_refusedWhileBusy(content)) return;
    _stampSession(content);
    return _sendAgent(content);
  }

  /// The chat a send made before the scope's sessions index was read
  /// belongs to, when it is not this one.
  ///
  /// Until the index is read, this chat stands on the fallback session.
  /// When the index names another session, the chat is rebuilt on it, and
  /// a task started here died with this controller: «la chat è stata
  /// chiusa mentre lavorava». The send waits for the index, then goes to
  /// the chat of the session it settled on. Null when that is this chat,
  /// or when the scope changed meanwhile.
  ///
  /// Either way the send also waits for that chat to have read its
  /// history: built just now, it had only started, and the task ran with
  /// no memory and no «Continua» to take up.
  Future<AiChatController?> _settledChat() async {
    final loading = _sessionsLoading;
    if (loading == null) return null;
    await loading;
    _sessionsLoading = null;
    // Mentre quella chat legge la storia, la sessione o il progetto possono
    // cambiare di nuovo: la chat si chiude, e un invio lì non lo vedeva
    // nessuno. Si va alla chat aperta adesso, finché non smette di
    // cambiare (tre giri bastano per chi clicca a mano). Si rilegge il
    // provider invece di guardare `mounted`: Riverpod ricostruisce la chat
    // alla lettura, e quella vecchia risulta ancora montata fino ad allora.
    AiChatController? settledOn(AiChatController? next) =>
        next == null || identical(next, this) ? null : next;
    var settled = settledOn(_successor?.call());
    for (var attempt = 0; attempt < 3; attempt++) {
      final target = settled ?? this;
      try {
        await target.restored;
      } catch (_) {
        // A restore that failed still leaves a chat to send in.
      }
      final now = settledOn(_successor?.call());
      if (identical(now, settled) && target.mounted) return settled;
      settled = now;
    }
    return settled;
  }

  /// Un compito alla volta per chat: vero, e lo dice in chat, quando un
  /// compito o una risposta sono già in corso.
  ///
  /// Un passo del Piano avviato dalla pagina del progetto mentre lavorava
  /// un compito del composer partiva accanto a lui: due inferenze su una
  /// GPU che ne regge una, e il segnale del primo sovrascritto, così
  /// «Ferma» raggiungeva solo il secondo. Il passo dopo di «Esegui i
  /// prossimi» non è toccato: parte dal listener che vede il precedente
  /// chiudere, quando `isLoading` è già falso.
  bool _refusedWhileBusy(String content) {
    if (!state.isLoading) return false;
    final asked = content.trim().split('\n').first;
    state = state.copyWith(
      messages: [
        ...state.messages,
        assistantMessage(
          '⏳ **C\'è già un compito in corso** in questa chat: '
          '«${_clip(asked, 120)}» non è partito. Aspetta che finisca, o '
          'fermalo con **Ferma**, poi riprova.',
          agentId: 'coordinator',
          intent: 'note',
        ),
      ],
    );
    return true;
  }

  /// [phone]: the linked phone that asked (its id, '' when not known), or
  /// null when the PC did; the task, new or taken up, is that phone's.
  Future<void> _sendAgent(String content, {String? phone}) async {
    if (_refusedWhileBusy(content)) return;
    final runner = agentRunner;
    if (runner == null) {
      // No executor available — fall back to a normal chat turn, saying so.
      noteToolsUnavailable();
      return sendMessageStream(
        content,
        reason: ConversationReason.executorUnavailable,
        mode: _toolsMode,
      );
    }

    // «continua» riprende il compito su cui la chat lavorava: la run
    // fermata, quando si può, se no da capo dalla sua richiesta. Prima
    // partiva un compito nuovo, con un riassunto per memoria: «conitnua»
    // rilesse per dodici passi i file appena scritti e si fermò di nuovo.
    // E lo faceva solo se l'ultimo messaggio era quella run: dopo una
    // risposta senza strumenti (rete7, «passa ad Agent mode») il compito
    // nuovo si chiamava «continua», e così lo salvava il suo record.
    var request = content;
    if (isContinueRequest(content)) {
      final task = _continuedTask(state.messages);
      final paused = task?.resumable;
      if (paused != null) {
        return resumeAgentRun(paused, userText: content, phone: phone);
      }
      if (task != null) request = task.request;
    }

    // Da qui alla fine la chat resta su questo compito: un cambio di
    // progetto o di conversazione chiesto nel frattempo aspetta.
    scopeGate?.taskStarted();
    inferenceGate?.enter();
    try {
      await _startAgentTask(runner, content, request: request, phone: phone);
    } finally {
      inferenceGate?.leave();
      scopeGate?.taskEnded();
    }
  }

  /// The task a bare «continua» asks to take up: the last turn that was a
  /// task, walking back over conversation turns that were themselves a
  /// «continua» (answered without tools). [resumable] is its report when
  /// the run can be resumed; else it starts over from [request]. Null
  /// when the conversation moved on to something else, or when that task
  /// did not stop.
  ///
  /// Solo un compito fermato si riprende. Un «procedi» dopo un compito
  /// finito («Vuoi che faccia anche il commit?») lo rifaceva da capo, e il
  /// commit chiesto non partiva mai; così dopo un piano pronto, un compito
  /// mandato in coda, un «Annulla».
  ({String? resumable, String request})? _continuedTask(
    List<AiMessage> messages,
  ) {
    var end = messages.length;
    for (var i = end - 1; i >= 0; i--) {
      final asked = messages[i];
      if (!asked.opensTurn) continue;
      final turn = messages.sublist(i + 1, end);
      if (_isAgentTurn(turn)) {
        final stop = _stopReport(turn);
        if (stop == null) return null;
        final paused = _resumable[stop.id];
        if (paused != null) {
          return (resumable: stop.id, request: paused.request);
        }
        return (
          resumable: null,
          request: _taskRequestAt(messages.sublist(0, end), i),
        );
      }
      if (!isContinueRequest(asked.content)) return null;
      end = i;
    }
    return null;
  }

  /// [said] is what the user sent, and what the bubble shows; [request]
  /// the task that runs — different only for a «continua». [phone]: the
  /// linked phone that asked, as in [_sendAgent].
  Future<void> _startAgentTask(
    AgenticRunner runner,
    String said, {
    required String request,
    String? phone,
  }) async {
    final userMsg = userMessage(said);
    state = state.copyWith(
      messages: [...state.messages, userMsg],
      isLoading: true,
      error: null,
      activity: AgentActivity.start(DateTime.now()),
    );

    // The safety pipeline still guards the request before any execution.
    final pipelineResult = _orchestrator.runPipeline(request);
    _logQuery(request, pipelineResult);
    if (pipelineResult.verdict == AgentVerdict.blocked) {
      state = state.copyWith(
        messages: [
          ...state.messages,
          errorMessage(
            '🚫 **Bloccato dai controlli di sicurezza**\n\n${pipelineResult.summary}',
          ),
        ],
        isLoading: false,
        lastPipelineResult: pipelineResult,
        error: 'Pipeline blocked',
        clearActivity: true,
      );
      return;
    }

    await _runAgent(
      runner,
      request: request,
      said: said,
      checkpoint: _checkpointFor(runner),
      pipelineResult: pipelineResult,
      phone: phone,
    );
  }

  /// A new undo record for a run of [runner] — none in plan mode, which
  /// writes nothing.
  FileCheckpoint? _checkpointFor(AgenticRunner runner) {
    if (runner.executor.readOnly) return null;
    final id = newMessageId();
    return FileCheckpoint(
      id: id,
      store: Directory('${_checkpointRoot().path}/$id'),
    );
  }

  /// Quante volte un compito fermato al limite si può riprendere.
  static const maxResumes = 3;

  /// Resoconto di una run fermata al limite → da dove riprenderla. Solo in
  /// memoria, come [_undoable]: dopo un riavvio resta il riassunto in
  /// [_agentHistory].
  /// [run] null: il compito non era nemmeno partito (motore giù per tutta
  /// l'attesa) e riparte da capo.
  final Map<String, _PausedTask> _resumable = {};

  /// Whether the run reported by [messageId] stopped at the step limit and
  /// can continue where it left off.
  bool canResume(String messageId) => _resumable.containsKey(messageId);

  /// Riprende la run fermata riportata da [messageId], con quello che aveva
  /// già visto e cambiato. [userText] è quello che hai scritto («continua»),
  /// null dal pulsante. Mai da sola: la GPU è una, e la tiene solo chi lo
  /// chiede.
  ///
  /// [phone]: il telefono che chiede di riprenderla, come in [_sendAgent].
  /// Ripresa dal PC, un compito che un telefono aveva chiesto resta suo:
  /// quello che pianifica aspetta lo stesso il sì del PC.
  Future<void> resumeAgentRun(
    String messageId, {
    String? userText,
    String? phone,
  }) async {
    final runner = agentRunner;
    final paused = _resumable[messageId];
    if (runner == null || paused == null || state.isLoading) return;
    _stampSession(paused.request);
    scopeGate?.taskStarted();
    inferenceGate?.enter();
    try {
      await _continueAgentRun(
        runner,
        messageId,
        paused,
        userText,
        phone: phone ?? paused.phone,
      );
    } finally {
      inferenceGate?.leave();
      scopeGate?.taskEnded();
    }
  }

  Future<void> _continueAgentRun(
    AgenticRunner runner,
    String messageId,
    _PausedTask paused,
    String? userText, {
    String? phone,
  }) async {
    final said = userText ?? 'Continua';
    state = state.copyWith(
      messages: [...state.messages, userMessage(said)],
      isLoading: true,
      error: null,
      activity: AgentActivity.start(DateTime.now()),
    );
    _resumable.remove(messageId);
    // Lo stesso checkpoint tiene il primo stato di ogni file: un solo
    // «Annulla», sul resoconto nuovo, disfa entrambi i segmenti.
    final undo = _undoable.remove(messageId);
    final started = await _runAgent(
      runner,
      request: paused.request,
      said: said,
      // Un piano ripreso in Agent non aveva registro, e ora scrive davvero:
      // senza uno nuovo i suoi file restavano fuori da «Annulla».
      checkpoint: paused.checkpoint ?? _checkpointFor(runner),
      // Fermata in Piano e ripresa in Agent (o il contrario): la run
      // sospesa crede di essere nell'altra modalità, quindi si riparte
      // dalla richiesta nella modalità di adesso.
      resume: paused.planMode == runner.planMode ? paused.run : null,
      changedBefore: paused.changed,
      phone: phone,
    );
    // Motore spento (autopilota spento): il pulsante resta, si riprova
    // quando torna.
    if (!started && mounted) {
      _resumable[messageId] = paused;
      if (undo != null) _undoable[messageId] = undo;
    }
  }

  /// Un compito, nuovo o ripreso, dall'avvio al resoconto in chat: uno o
  /// più segmenti, guidati dall'autopilota. [request] è il compito; [said]
  /// quello che hai scritto per avviarlo, che resta nella memoria
  /// dell'agente. [changedBefore]: i file che i segmenti precedenti dello
  /// stesso compito hanno già modificato.
  ///
  /// Falso quando il compito non è nemmeno partito: autopilota spento e
  /// motore giù, come prima che l'autopilota esistesse.
  ///
  /// [phone]: il telefono collegato di cui è il compito (`''` se non si sa
  /// quale), o null se è del PC. Quello che pianifica viene da lui
  /// ([AgentToolExecutor.phoneOrigin]), e fermato resta suo.
  Future<bool> _runAgent(
    AgenticRunner runner, {
    required String request,
    required String said,
    required FileCheckpoint? checkpoint,
    AgentTask? pipelineResult,
    SuspendedRun? resume,
    Set<String> changedBefore = const {},
    String? phone,
  }) async {
    final taskId = 'task:${DateTime.now().millisecondsSinceEpoch}';
    final startedAt = DateTime.now();
    // Il client del compito, come il suo runner: quello dell'avvio fino
    // alla fine, anche se nel frattempo cambiano le impostazioni.
    final llm = _ollamaService;
    // Dal runner e non dal provider della modalità: è il runner che sa se
    // quello che scrive è simulato. Letti adesso, non a fine compito: la
    // chat può essere chiusa a metà, e dopo i provider non si leggono più.
    final planMode = runner.planMode;
    final project = activeProject?.call();
    final limits =
        autopilotLimits?.call() ?? const AutopilotLimits(enabled: false);
    // I passi arrivati a chat già chiusa: finiscono nella cronologia salvata.
    final lateSteps = <AiMessage>[];
    // Ogni passo del compito, di tutti i segmenti, man mano che arriva: se
    // la run lancia, il risultato muore con l'eccezione, e i file che ha già
    // scritto restano scritti (spec F4, commit 12). Prima il registro la
    // salvava senza passi.
    final doneSteps = <AgentStep>[];
    runner.executor.checkpoint = checkpoint;
    // A ogni run, anche null: l'esecutore è lo stesso per tutte, e il
    // telefono di quella prima non deve passare a questa.
    runner.executor.phoneOrigin = phone;
    runner.executor.order = _nextOrder;
    _nextOrder = null;
    // Un segnale per tutto il compito: «Ferma» interrompe la chiamata in
    // corso, un'attesa del motore e il giro dopo.
    final signal = CancellationSignal();
    _activeSignal = signal;
    final inbox = RunInbox();
    _inbox = (box: inbox, executor: runner.executor);
    var finished = false;
    // L'ambito di questo compito nel misuratore (D3): ogni chiamata al
    // modello fatta sotto `driver.drive` è di questa run, la card legge
    // solo quelle e il resoconto ne somma i totali (D12). Sull'attività
    // da subito, così la card lo trova dal primo tick.
    final scope = InferenceScope(ScopeKind.task, owner: this);
    if (mounted) {
      state = state.copyWith(
        activity: (state.activity ?? AgentActivity.start(startedAt)).copyWith(
          inferenceScope: scope,
        ),
      );
    }
    try {
      void post(
        AiMessage message,
        AgentActivity Function(AgentActivity? activity) activity,
      ) {
        if (!mounted) {
          lateSteps.add(message);
          return;
        }
        state = state.copyWith(
          messages: [...state.messages, message],
          activity: activity(state.activity),
        );
        // Ogni passo e ogni decisione su disco subito: lo stato in carico
        // non si salva da solo, e un compito di novanta minuti non deve
        // perdere il suo registro in un crash.
        historyStore?.save(state.messages);
      }

      final driver = AutopilotDriver(
        runSegment: ({resume, note, maxSteps}) => runner.run(
          scrubSecretValues(request, projectPath: activeProject?.call()),
          history: List.unmodifiable([
            for (final t in _agentHistory)
              AgentTurn(
                t.role,
                scrubSecretValues(
                  t.content,
                  projectPath: activeProject?.call(),
                ),
              ),
          ]),
          signal: signal,
          resume: resume,
          note: note,
          maxSteps: maxSteps,
          inbox: inbox,
          onStep: (step) {
            doneSteps.add(step);
            post(
              agentStepMessage(step),
              (a) => applyAgentStep(
                a,
                step,
              ).copyWith(clearWait: true, inferenceScope: scope),
            );
          },
        ),
        probe: llm.isAnyBackendAvailable,
        delay: autopilotDelay,
        limits: limits,
        planMode: planMode,
        attended: true,
        onEvent: (event) => post(
          assistantMessage(
            event.line,
            agentId: 'coordinator',
            intent: 'action',
          ),
          (a) => (a ?? AgentActivity.start(startedAt)).copyWith(
            autopilotLine: autopilotActivityLine(
              event.ledger,
              limits,
              now: DateTime.now(),
            ),
            waitUntil: event.waitUntil,
            clearWait: event.waitUntil == null,
            inferenceScope: scope,
          ),
        ),
      );
      final outcome = await scope.run(
        () => driver.drive(signal: signal, resume: resume),
      );

      if (outcome.engineDown) {
        if (!mounted) {
          _closeOrphanedRun(
            lateSteps,
            task: AgentTaskRecord(
              request: request,
              checkpointId: checkpoint?.id,
              changed: changedBefore.toList(),
              digest: 'Not started: the AI engine did not answer.',
              resumable: true,
              planMode: planMode,
              root: runner.executor.workspaceRoot,
            ),
          );
          return false;
        }
        state = state.copyWith(
          messages: [
            ...state.messages,
            errorMessage('**Il motore AI non risponde.**\n\n${_backendHelp()}'),
          ],
          isLoading: false,
          error: 'Ollama unavailable',
          clearActivity: true,
        );
        return false;
      }

      final result = outcome.result;
      final cancelled = outcome.cancelled || signal.isCancelled;
      finished = result.completed && !cancelled;
      // Si è fermato a chiedere. Il limite della modalità Piano no: lì vale
      // la riga di sempre, col «Continua» a mano.
      final move = outcome.move;
      final ask = move is AskMove && move.kind != AskKind.planLimit
          ? move
          : null;

      // Remember this turn so follow-ups ("show me what you changed") carry the
      // context of the work just done, instead of starting cold each message.
      final digest = _historyDigest(result);
      _recordAgentTurn(said, digest);
      // La stessa cartella per il registro e per il resoconto, che la tiene
      // per la striscia d'impatto (spec F4 §5.5).
      final workedIn = result.workspaceRoot ?? runner.executor.workspaceRoot;

      // Persist what the agent did into the shared knowledge graph, with the
      // run's metadata: one record per task, however many segments it took.
      // A user stop and a natural iteration cap both read as 'stopped' — the
      // run ended without the model declaring done.
      _recordRun(
        taskId,
        request,
        result.steps,
        RunMeta(
          outcome: cancelled
              ? 'stopped'
              : (result.completed ? 'completed' : 'stopped'),
          startedAt: startedAt,
          durationMs: DateTime.now().difference(startedAt).inMilliseconds,
          iterations: result.iterations,
          source: 'inline',
          planMode: planMode,
          project: project,
          model: _modelOf(llm),
          // Dove ha lavorato davvero: dall'esecutore, mai ricalcolato dal
          // progetto (che può non esistere più, o non essere mai esistito).
          root: workedIn,
          promptTokens: result.promptTokens,
          completionTokens: result.completionTokens,
          summary: result.summary,
          // Lo stesso verdetto della coda: prima le run della chat non ne
          // avevano, e «Agent Runs» non diceva perché si erano fermate.
          verdict: classifyRun(
            completed: result.completed,
            // Finita in prosa, senza `done`: lo stesso criterio della coda.
            answered: result.endReason == SegmentEndReason.answered,
            // Lo stesso criterio della coda: un tetto dopo una verifica
            // verde dice che probabilmente mancava solo `done`.
            lastVerifyGreen: result.verifiedGreen,
            iterations: result.iterations,
            maxIterations: runner.maxIterations,
            // La stessa frase della coda: il registro sa che il motore non
            // ha risposto (o che il ragionamento ha esaurito i token), non
            // «si è fermata senza un errore».
            error: ask == null && result.endReason == SegmentEndReason.transport
                ? result.transportStopText
                : null,
            // Perché si è fermato a chiedere lo sa l'autopilota: con più
            // segmenti le iterazioni passano sempre il limite di uno.
            stopCode: ask == null ? null : stopCodeForAsk(ask.kind),
            // Una scrittura che ha trovato il file già così non è un
            // cambiamento: lo stesso criterio della coda.
            changedSomething: result.steps.any(
              (s) => s.results.any(
                (r) => r.ok && !r.unchanged && isChangingCall(r.call),
              ),
            ),
            cancelled: cancelled,
            policyRefusals: result.policyRefusals.length,
            delivery: result.delivery,
          ),
        ),
      );

      // Did the run actually change anything, or did the model just talk and
      // then say "done"? Reporting "✅ complete" when no file was written is
      // the misleading behavior the user hit — so be honest about it. In plan
      // mode writes are simulated (output starts with "PLAN:"), so separate
      // proposed changes from real ones.
      // Anche quelli dei segmenti prima di una ripresa: un segmento che
      // verifica e chiude soltanto finiva in «senza cambiare nessun file»,
      // sopra un «Annulla» che ripristinava i file del primo.
      final wroteFiles = <String>{...changedBefore};
      final proposedFiles = <String>{};
      // I file che avevano già il contenuto chiesto: l'esecutore non li ha
      // scritti. Prima finivano in «✅ Fatto: modificato», su un file che
      // nessuno aveva toccato.
      final alreadyThere = <String>{};
      // I comandi e le altre azioni riuscite: un commit, un'installazione,
      // un'automazione non passano da write_file, ma sono lavoro fatto. Lo
      // stesso criterio di isChangingCall, tranne le azioni di sola lettura
      // (vedi finished_status.dart).
      // Gli strumenti MCP che il loro server fidato dichiara di sola
      // lettura non contano come lavoro fatto (né qui né nel messaggio di
      // stop): una ricerca o un profilo letti non cambiano niente.
      // Dal runner, non dal provider: a chat chiusa i provider non si
      // leggono più.
      final mcpRegistry = runner.executor.mcpRegistry;
      bool readOnlyMcp(AgentToolCall c) =>
          mcpRegistry?.isReadOnly(c.mcpTool) ?? false;
      final doneWithoutFiles = finishedWithoutFilesStatus(
        result.steps,
        readOnlyMcp: readOnlyMcp,
      );
      for (final step in result.steps) {
        for (final r in step.results) {
          // edit_file è un cambiamento quanto write_file: prima una run fatta
          // di sole edit, verde e chiusa, finiva in «senza cambiare nessun
          // file», e il pannello Piano la contava fallita.
          if (r.ok &&
              (r.call.tool == ToolType.writeFile ||
                  r.call.tool == ToolType.editFile) &&
              r.call.path != null) {
            // Il path che l'esecutore ha scritto: lo spazio o l'a capo
            // del modello attorno al path facevano un file che la striscia
            // dell'impatto (e la memoria) non ritrovavano.
            (r.output.startsWith('PLAN:')
                    ? proposedFiles
                    : r.unchanged
                    ? alreadyThere
                    : wroteFiles)
                .add(r.call.path!.trim());
          }
          if (r.call.tool == ToolType.generate ||
              r.call.tool == ToolType.images) {
            wroteFiles.addAll(r.writtenPaths);
          }
        }
      }
      alreadyThere.removeAll(wroteFiles);

      // A plan run leaves a plan: the steps the model ended with go to the
      // project's .brainiac/plan.md, where the Plan panel can run them one
      // at a time. Without a project there is nowhere to keep them.
      final planRun = planMode && result.completed;
      var savedSteps = 0;
      final planProject = project;
      if (planRun && planProject != null) {
        final reply = [
          for (final s in result.steps) s.assistantText,
          result.summary ?? '',
        ].join('\n\n');
        final steps = extractPlanSteps(splitReasoning(reply).answer);
        if (steps.isNotEmpty) {
          try {
            const ProjectPlanService().save(
              planProject,
              PlanChecklist(
                goal: request.trim(),
                steps: [for (final t in steps) PlanStep(t)],
              ),
            );
            savedSteps = steps.length;
          } catch (_) {
            // Read-only project: the plan stays in the chat only.
          }
        }
      }

      // Quanto ha fatto da solo, in coda al resoconto di un compito finito:
      // solo se è ripartito da solo almeno una volta.
      final ledger = outcome.ledger;
      final autopilotNote = ledger.autoResumes > 0
          ? '\n\n_Autopilota: ${ledger.segments} '
                '${ledger.segments == 1 ? 'segmento' : 'segmenti'}, '
                '${DateTime.now().difference(startedAt).inMinutes} min; '
                'ripreso da solo ${ledger.autoResumes} '
                '${ledger.autoResumes == 1 ? 'volta' : 'volte'}._'
          : '';
      // «Continua» vale tre volte solo ad autopilota spento: acceso, ogni
      // «Continua» dopo una sua domanda è il tuo consenso a un altro giro.
      final capped = !limits.enabled;
      final paused = result.resume;
      final resumable =
          !cancelled &&
          (ask != null ||
              (paused != null && (!capped || paused.resumes < maxResumes)));
      final String status;
      if (cancelled) {
        final segments = outcome.segmentsRun;
        // Quello che si sa davvero: senza file scritti né azioni che
        // cambiano qualcosa, niente è stato applicato. Prima diceva sempre
        // «una parte potrebbe essere già stata applicata», anche dopo sole
        // letture.
        final touched = wroteFiles.isNotEmpty || doneWithoutFiles != null;
        final post = unsentPostStatus(result.steps);
        status =
            '⏹ **Compito fermato** dopo ${result.iterations} '
            '${result.iterations == 1 ? 'passo' : 'passi'}'
            '${segments > 1 ? ' in $segments segmenti' : ''}: '
            '${touched ? 'una parte del lavoro potrebbe essere già stata '
                      'applicata.' : 'nessun file è stato cambiato.'}'
            '${post == null ? '' : ' $post'}';
      } else if (ask != null) {
        status = ask.text;
      } else if (result.endReason == SegmentEndReason.transport) {
        // Prima: «Il compito dell'agente è fallito: Instance of
        // 'AgentChatTimeout'», con i passi persi. Ora la run tiene tutto e
        // «Continua» rifà la stessa chiamata.
        final kept =
            'Il lavoro fatto finora è conservato'
            '${paused != null && (!capped || paused.resumes < maxResumes) ? ': **Continua** riprova da qui.' : '.'}';
        // Un ragionamento che ha esaurito i token anche spento non è il
        // motore che tace: il motore ha risposto, e serve un passo più
        // piccolo o più spazio alla risposta.
        status = result.transportKind == TransportKind.reasoningExhausted
            ? '⚠️ **$reasoningExhaustedFact** al passo '
                  '${result.iterations + 1}: $reasoningExhaustedAdvice. $kept'
            : '⚠️ **Il motore AI non ha risposto** '
                  '(${result.transportCauseText}) al passo '
                  '${result.iterations + 1}. $kept';
      } else if (result.endReason == SegmentEndReason.unverified) {
        // Prima: «✅ Fatto … ⚠ finished WITHOUT a passing verify», e il
        // pannello Piano spuntava un passo che non compilava.
        status =
            '⚠️ **Fermo:** ha detto «fatto» ma la verifica non passa'
            '${_redVerifyFacts(result.steps)}.'
            '${_resumeLine(result.resume, capped: capped)}';
      } else if (result.endReason == SegmentEndReason.refused) {
        final refused = [
          for (final st in result.steps)
            for (final r in st.results)
              if (AgenticRunner.isRefusal(r)) r,
        ];
        status =
            '⚠️ **Fermo:** ${refused.length} azioni rifiutate'
            '${refused.isEmpty ? '' : ', l\'ultima: «${refused.last.output.split('\n').first}»'}'
            '. Insistere non serve: dimmi come procedere.'
            '${_resumeLine(result.resume, capped: capped)}';
      } else if (result.endReason == SegmentEndReason.truncated) {
        // Prima la terza risposta tagliata diventava la risposta.
        status =
            '⚠️ **Fermo:** la risposta si è interrotta al limite di '
            'lunghezza.${_resumeLine(result.resume, capped: capped)}';
      } else if (!result.completed) {
        // Cosa ha fatto davvero, non «potrebbe essere incompleto»: è la
        // risposta a «perché si blocca sempre». La ⚠️ in testa resta, il
        // pannello Piano la legge come passo non riuscito.
        status =
            '⚠️ **Fermo al limite di ${result.iterations} passi.** '
            '${_stopFacts(result.steps)}'
            '${_resumeLine(result.resume, capped: capped)}';
      } else if (planRun || proposedFiles.isNotEmpty) {
        status =
            '📋 **Piano pronto**'
            '${proposedFiles.isEmpty ? '.' : ': modifiche proposte a ${proposedFiles.join(', ')} (non è stato scritto nulla).'}'
            '${savedSteps > 0 ? '\n\n**$savedSteps passi** salvati nel pannello **Piano** del progetto (menu ⋯): eseguili uno alla volta da lì, o tutti di fila.' : ''}'
            '${result.summary != null ? '\n\n${result.summary}' : ''}'
            '$autopilotNote';
      } else if (wroteFiles.isNotEmpty) {
        status =
            '✅ **Fatto:** modificato ${wroteFiles.join(', ')}'
            '${result.summary != null ? '\n\n${result.summary}' : ''}'
            '$autopilotNote';
      } else if (alreadyThere.isNotEmpty) {
        // Non ha descritto invece di fare: ha scritto, e i file erano già
        // così. Prima qui arrivava il consiglio di essere più espliciti.
        status =
            'ℹ️ **Finito senza cambiare nessun file:** '
            '${alreadyThere.join(', ')} '
            '${alreadyThere.length == 1 ? 'aveva' : 'avevano'} già '
            'esattamente quel contenuto.'
            '${result.summary != null ? '\n\n${result.summary}' : ''}'
            '$autopilotNote';
      } else if (doneWithoutFiles != null) {
        status =
            '$doneWithoutFiles'
            '${result.summary != null ? '\n\n${result.summary}' : ''}'
            '$autopilotNote';
      } else if (onlyReadTools(result.steps, readOnlyMcp: readOnlyMcp)) {
        // Un compito di sola lettura (browser, read_file, search) finito: il
        // riassunto è la risposta. Dire «nessun file cambiato» era rumore.
        status =
            '${result.summary ?? '✅ **Fatto.**'}'
            '$autopilotNote';
      } else {
        // Completed but touched no files: almost always the model described a
        // change instead of using write_file. Tell the user plainly.
        status =
            'ℹ️ **Finito senza cambiare nessun file.** Probabilmente '
            'l\'assistente ha descritto la modifica invece di farla. Sii più '
            'esplicito — per esempio «modifica `lib/main.dart`: <cosa '
            'cambiare>» — o riformula la richiesta.$autopilotNote';
      }
      // The run's totals, summed over every model call: the agent's
      // answer carries them like a chat reply does. From the meter's
      // scope (D12): «~4,1k token · ~38 tok/s · 3 min 41 s», the speed
      // over generation time only — no prefill, no tools — and exact
      // tokens without the «~» only when every call reported them.
      // Without totals (the fakes of the tests measure nothing) the old
      // rule holds: the usage the loop summed, or nothing.
      final totals = _inferenceActivity.totalsOf(scope);
      final runStats = totals != null && totals.outputTokens > 0
          ? AnswerStats(
              totalMs: DateTime.now().difference(startedAt).inMilliseconds,
              promptTokens: totals.promptTokens > 0
                  ? totals.promptTokens
                  : result.promptTokens,
              completionTokens: totals.exact ? totals.outputTokens : null,
              estimatedTokens: totals.outputTokens,
              measuredTokensPerSecond: totals.generationRate,
              model: _servedModel(llm),
            )
          : result.completionTokens == null
          ? null
          : AnswerStats(
              totalMs: DateTime.now().difference(startedAt).inMilliseconds,
              promptTokens: result.promptTokens,
              completionTokens: result.completionTokens,
              model: _servedModel(llm),
            );
      final resultMsg = assistantMessage(
        status,
        agentId: 'coordinator',
        intent: 'action',
        stats: runStats,
        // La striscia d'impatto si disegna da qui, mai dal testo: il testo
        // va al modello con la cronologia (spec F4 §5.5, D5).
        task: AgentTaskRecord(
          request: request,
          checkpointId: checkpoint?.id,
          changed: wroteFiles.toList(),
          digest: digest,
          resumable: resumable,
          planMode: planMode,
          proposed: proposedFiles.toList(),
          root: workedIn,
        ),
      );
      if (checkpoint != null && !checkpoint.isEmpty) {
        _undoable[resultMsg.id] = checkpoint;
      }
      // La chat è stata chiusa mentre lavorava: il resoconto va nella
      // cronologia salvata, non in uno stato che non esiste più.
      if (!mounted) {
        _closeOrphanedRun(
          lateSteps,
          task: AgentTaskRecord(
            request: request,
            checkpointId: checkpoint?.id,
            changed: wroteFiles.toList(),
            digest: digest,
            // Fermato dalla chat chiusa, non da te: si riprende.
            resumable: !result.completed,
            planMode: planMode,
            proposed: proposedFiles.toList(),
            root: workedIn,
          ),
        );
        return true;
      }
      if (resumable) {
        _resumable[resultMsg.id] = (
          run: paused,
          request: request,
          checkpoint: checkpoint,
          changed: wroteFiles,
          planMode: planMode,
          phone: phone ?? runner.executor.phoneOrigin,
        );
      }
      state = state.copyWith(
        messages: [...state.messages, resultMsg],
        isLoading: false,
        lastPipelineResult: pipelineResult,
        clearActivity: true,
      );
      return true;
    } catch (e) {
      // Even a crashed run is part of the observability record, with the
      // steps it made before the exception (what it wrote stays written)
      // and the error text as summary.
      _recordRun(
        taskId,
        request,
        List.unmodifiable(doneSteps),
        RunMeta(
          outcome: 'failed',
          startedAt: startedAt,
          durationMs: DateTime.now().difference(startedAt).inMilliseconds,
          iterations: 0,
          source: 'inline',
          planMode: planMode,
          model: _modelOf(llm),
          project: project,
          // Il risultato è morto con l'eccezione: la cartella la sa
          // l'esecutore che ha lavorato.
          root: runner.executor.workspaceRoot,
          summary: e.toString(),
          verdict: classifyRun(
            completed: false,
            iterations: 0,
            maxIterations: runner.maxIterations,
            error: e.toString(),
          ),
        ),
      );
      // A 400 from the local model almost always means the conversation grew
      // past its context window — give an actionable message, not a raw dump.
      final raw = e.toString();
      final friendly = raw.contains('400')
          ? 'Il modello locale ha rifiutato la richiesta: probabilmente la '
                'conversazione ha superato il suo contesto. Apri una chat nuova '
                'o dai un compito più corto, e valuta un contesto più ampio sul '
                'server.'
          : 'Il compito dell\'agente è fallito: $raw';
      AgentTaskRecord failed({required bool resumable}) => AgentTaskRecord(
        request: request,
        checkpointId: checkpoint?.id,
        changed: changedBefore.toList(),
        digest: _clip('Failed: $raw'),
        resumable: resumable,
        planMode: planMode,
        root: runner.executor.workspaceRoot,
      );
      final failMsg = errorMessage(
        '⚠️ $friendly',
        task: failed(resumable: false),
      );
      if (!mounted) {
        _closeOrphanedRun(lateSteps, task: failed(resumable: true));
        return true;
      }
      // A run that crashed half-way may have written files: undo matters
      // most exactly here.
      if (checkpoint != null && !checkpoint.isEmpty) {
        _undoable[failMsg.id] = checkpoint;
      }
      state = state.copyWith(
        messages: [...state.messages, failMsg],
        isLoading: false,
        error: raw,
        clearActivity: true,
      );
      return true;
    } finally {
      // Solo se sono ancora di questo compito. Il passo dopo del Piano parte
      // dal listener di fine di questo, prima di questo `finally`, e ha già
      // messo il suo segnale e il suo checkpoint: azzerarli lasciava il
      // passo concatenato senza «Ferma» che lo fermasse e con i suoi file
      // fuori da «Annulla».
      if (identical(_activeSignal, signal)) _activeSignal = null;
      if (identical(_inbox?.box, inbox)) _inbox = null;
      final unread = inbox.take();
      if (unread.isNotEmpty) {
        // Dopo che questo compito ha lasciato la chat e la GPU.
        Timer.run(() => unawaited(_afterRun(unread, finished: finished)));
      }
      if (identical(runner.executor.checkpoint, checkpoint)) {
        runner.executor.checkpoint = null;
      }
      // Una run orfana che non ha lasciato la sua riga non tiene la fila.
      if (!mounted) {
        _orphanSlot?.release();
        _orphanSlot = null;
      }
      // Dopo il resoconto, che ha letto i totali: il misuratore non tiene
      // più niente di questo compito.
      _inferenceActivity.closeScope(scope);
    }
  }

  /// Registra la run nel grafo. Protetto come `onServed`: il grafo passa da
  /// un `ref` che, a chat chiusa a metà compito, non si può più usare, e
  /// l'osservabilità non deve mai rompere la chiusura di un compito.
  void _recordRun(
    String taskId,
    String request,
    List<AgentStep> steps,
    RunMeta meta,
  ) {
    try {
      onAgentRun?.call(taskId, request, steps, meta);
    } catch (_) {}
  }

  /// Come riprendere una run in pausa, detto senza promettere di più. La
  /// run sospesa vive in memoria; il suo record no: dopo un riavvio
  /// «Continua» c'è ancora, e riparte dalla richiesta con quello che ha già
  /// fatto.
  static String _resumeLine(SuspendedRun? paused, {bool capped = true}) =>
      paused == null
      ? ''
      : capped && paused.resumes >= maxResumes
      ? '\n\nHo già ripreso $maxResumes volte: dividi il compito o riformulalo.'
      : '\n\n**Continua** riprende da qui (dopo un riavvio dell\'app, '
            'dalla richiesta).';

  /// « (2 errori, il primo in `lib/a.dart:3`)» dall'ultima verifica rossa
  /// della run; vuoto se non ce n'è una da raccontare.
  static String _redVerifyFacts(List<AgentStep> steps) {
    for (final step in steps.reversed) {
      for (final r in step.results.reversed) {
        if (r.call.tool != ToolType.verify || r.ok) continue;
        final fact = classifyVerify(r);
        if (fact.kind == VerifyKind.couldNotRun) {
          return ' (la verifica non è riuscita a girare)';
        }
        final first = fact.first;
        if (fact.errorCount == 0 || first == null) return '';
        final n = fact.errorCount;
        return ' ($n ${n == 1 ? 'errore' : 'errori'}, il primo in '
            '`${first.file}:${first.line}`)';
      }
    }
    return '';
  }

  /// Cosa ha fatto una run fermata, in una frase: i file letti (e quanti il
  /// modello ne ha visti solo in parte), quelli modificati, l'ultima
  /// verifica.
  static String _stopFacts(List<AgentStep> steps) {
    final seenWhole = <String, bool>{};
    final changed = <String>{};
    bool? lastVerify;
    for (final step in steps) {
      for (final (i, r) in step.results.indexed) {
        final path = r.call.path;
        if (!r.ok) {
          if (r.call.tool == ToolType.verify) lastVerify = false;
          continue;
        }
        switch (r.call.tool) {
          case ToolType.readFile when path != null:
            seenWhole[path] =
                (seenWhole[path] ?? false) || !step.partiallySeen.contains(i);
          // Una scrittura che ha trovato il file già così non l'ha
          // modificato.
          case ToolType.writeFile || ToolType.editFile
              when path != null &&
                  !r.output.startsWith('PLAN:') &&
                  !r.unchanged:
            changed.add(path);
          case ToolType.generate || ToolType.images:
            changed.addAll(r.writtenPaths);
          case ToolType.verify when !r.output.startsWith('PLAN:'):
            lastVerify = true;
          default:
            break;
        }
      }
    }
    final partial = seenWhole.values.where((whole) => !whole).length;
    final parts = [
      if (seenWhole.isNotEmpty)
        'ha letto ${seenWhole.length} file'
            '${partial > 0 ? ' ($partial ${partial == 1 ? 'visto' : 'visti'} solo in parte)' : ''}',
      changed.isEmpty
          ? 'non ha modificato nulla'
          : 'ha modificato ${changed.length} file',
      switch (lastVerify) {
        null => 'nessuna verifica',
        true => 'l\'ultima verifica è verde',
        false => 'l\'ultima verifica è rossa',
      },
    ];
    final text = parts.join(', ');
    return '${text[0].toUpperCase()}${text.substring(1)}.';
  }

  /// Appends the just-finished task to the rolling agent history: the user's
  /// request plus a compact digest of what the agent actually did (files it
  /// read/wrote, commands it ran, its own summary). The next message the user
  /// sends is prepended with this, so "what did you change?" or "now add a
  /// button to that file" resolves against real context.
  ///
  /// The digest is kept terse — the model doesn't need the full tool output
  /// echoed back, only enough to know what state the workspace is in. History
  /// is capped so a long session can't grow the prompt without bound.
  void _recordAgentTurn(String request, String digest) {
    _agentHistory.add(AgentTurn('user', request));
    _agentHistory.add(AgentTurn('assistant', digest));
    if (_agentHistory.length > _maxAgentTurns) {
      _agentHistory.removeRange(0, _agentHistory.length - _maxAgentTurns);
    }
  }

  /// [_historyDigest]: what a finished run leaves in the agent's history
  /// for the next message. Public for the code map measure (F7 spec §9),
  /// whose T1b replays it as a fixed first turn.
  static String historyDigestOf(AgentRunResult result) =>
      _historyDigest(result);

  /// A short, model-facing recap of one run: which files it touched and its
  /// closing summary. Not shown to the user — this is the agent's own memory.
  static String _historyDigest(AgentRunResult result) {
    final wrote = <String>{};
    final read = <String>{};
    final ran = <String>[];
    final searched = <String>[];
    final published = <String>[];
    // L'ultimo errore che la run lascia aperto: una verify verde lo chiude.
    // Una verify rossa ancora aperta vince sugli altri errori: un «done»
    // rifiutato dal gate QA o una lettura sbagliata venuti dopo ne
    // coprivano gli errori, l'unica cosa che al compito dopo serve davvero.
    String? lastFailure;
    String? redVerify;
    for (final step in result.steps) {
      for (final r in step.results) {
        if (!r.ok) {
          final failure = '${r.call.tool.name}: ${r.output}';
          if (r.call.tool == ToolType.verify) {
            redVerify = failure;
          } else if (r.call.tool != ToolType.done &&
              // Il testo della mappa non entra mai nel digest (F7 spec §5).
              r.call.tool != ToolType.codeMap) {
            lastFailure = failure;
          }
          continue;
        }
        if (r.call.tool == ToolType.verify) {
          lastFailure = null;
          redVerify = null;
        }
        switch (r.call.tool) {
          // Read-only navigation: nothing to record here.
          case ToolType.grep:
          case ToolType.listDir:
          case ToolType.codeMap:
            break;
          case ToolType.editFile:
          case ToolType.writeFile:
            if (r.call.path != null) wrote.add(r.call.path!);
          case ToolType.generate:
          case ToolType.images:
            wrote.addAll(r.writtenPaths);
          case ToolType.readFile:
            if (r.call.path != null) read.add(r.call.path!);
          case ToolType.run:
            if (r.call.command != null) ran.add(r.call.command!);
          case ToolType.search:
            if (r.call.query != null) searched.add(r.call.query!);
          case ToolType.fetch:
          case ToolType.status:
          case ToolType.verify:
          case ToolType.done:
          case ToolType.remember:
          case ToolType.proposeUpdate:
          case ToolType.schedule:
          case ToolType.projects:
          case ToolType.package:
          case ToolType.apps:
          case ToolType.ask:
          case ToolType.skill:
          case ToolType.phone:
          case ToolType.github:
          case ToolType.browser:
          case ToolType.threads:
          case ToolType.room:
          case ToolType.whatsapp:
            break;
          case ToolType.instagram:
            // Un post già uscito resta detto: la richiesta dopo non lo rifà.
            if (capabilityOfCall(r.call) == CapabilityClass.publication) {
              published.add(r.output);
            }
          case ToolType.seo:
          case ToolType.computer:
          case ToolType.mcp:
          case ToolType.mcpScript:
          case ToolType.mcpSearch:
          case ToolType.unknown:
            break;
        }
      }
    }
    final buf = StringBuffer();
    // Prima una run fermata si leggeva come una finita (lo diceva solo
    // quando non c'era altro), e l'errore della verify andava perso: il
    // compito dopo rifaceva da capo quello che sapeva già.
    if (!result.completed) {
      buf.writeln('Stopped after ${result.iterations} steps, unfinished.');
    }
    if (result.summary != null && result.summary!.trim().isNotEmpty) {
      buf.writeln(result.summary!.trim());
    }
    if (wrote.isNotEmpty) buf.writeln('Wrote: ${wrote.join(', ')}');
    if (read.isNotEmpty) buf.writeln('Read: ${read.join(', ')}');
    if (ran.isNotEmpty) buf.writeln('Ran: ${ran.join('; ')}');
    if (searched.isNotEmpty) buf.writeln('Searched: ${searched.join('; ')}');
    if (published.isNotEmpty) buf.writeln(published.join('\n'));
    final failure = redVerify ?? lastFailure;
    if (!result.completed && failure != null) {
      const maxFailure = 1500;
      buf.writeln(
        'Last failure — ${failure.length > maxFailure ? '${failure.substring(0, maxFailure)}…' : failure}',
      );
    }
    final text = buf.toString().trim();
    return text.isEmpty ? 'Task completed.' : text;
  }

  /// Logs the query as soon as the pipeline has judged it — blocked
  /// attempts are part of the audit trail too.
  void _logQuery(String content, AgentTask pipelineResult) {
    onActivity?.call(
      ActivityEntry(
        type: ActivityType.ai,
        title: pipelineResult.verdict == AgentVerdict.blocked
            ? 'AI query blocked'
            : 'AI query',
        description: content,
        timestamp: DateTime.now(),
      ),
    );
  }

  /// Id of the opening greeting — the marker the panel uses to tell a fresh
  /// conversation from one the user has actually started.
  static const String greetingId = 'system';

  /// Says the greeting again, for a project whose name has changed. Only
  /// while nothing else was said: a conversation is never touched.
  void refreshGreeting() {
    if (state.messages.length == 1 && state.messages.single.id == greetingId) {
      _initialize();
    }
  }

  void _initialize() {
    final project = activeProject?.call();
    final name = project == null ? null : projectTitleOf(project);
    final systemMsg = AiMessage(
      id: greetingId,
      role: 'assistant',
      // Speaks like the Core does on the dashboard: present, specific about
      // where it is, and in the user's language.
      // Non promette più di saper fare: in conversazione l'assistente
      // ragiona e propone, ed è la modalità Agent che tocca la macchina.
      // Il saluto diceva «posso costruire, correggere e automatizzare su
      // questa macchina» anche quando non aveva un solo strumento.
      content: name == null
          ? 'In ascolto. Ragioniamo insieme, e quando serve mettere le mani '
                'sulla macchina passiamo in Agent — da dove partiamo?'
          : 'In ascolto su **$name**. Vedo il progetto, le sue regole e la '
                'sua memoria: da dove partiamo?',
      timestamp: DateTime.now(),
    );
    state = state.copyWith(messages: [systemMsg]);
  }

  /// Send a user message and get AI response. Plain conversation, no mode:
  /// the app sends through [sendComposed].
  @visibleForTesting
  Future<void> sendMessage(String content) async {
    if (content.trim().isEmpty) return;

    final userMsg = userMessage(content);
    state = state.copyWith(
      messages: [...state.messages, userMsg],
      isLoading: true,
      error: null,
    );

    // ── Multi-agent pipeline ─────────────────────────────────────────────
    final pipelineResult = _orchestrator.runPipeline(content);
    _logQuery(content, pipelineResult);
    if (pipelineResult.verdict == AgentVerdict.blocked) {
      final blockedMsg = errorMessage(
        '🚫 **Bloccato dai controlli di sicurezza**\n\n${pipelineResult.summary}',
      );
      state = state.copyWith(
        messages: [...state.messages, blockedMsg],
        isLoading: false,
        lastPipelineResult: pipelineResult,
        error: 'Pipeline blocked',
        clearActivity: true,
      );
      return;
    }
    // ─────────────────────────────────────────────────────────────────────

    try {
      final isAvailable = await _ollamaService.isAnyBackendAvailable();
      if (!isAvailable) {
        final errorMsg = errorMessage(
          '**Il motore AI non risponde.**\n\n${_backendHelp()}',
        );
        state = state.copyWith(
          messages: [...state.messages, errorMsg],
          isLoading: false,
          lastPipelineResult: pipelineResult,
          error: 'Ollama unavailable',
        );
        return;
      }

      final decision = _orchestrator.route(content);
      final chatMessages = _buildChatHistory(decision.systemPrompt);
      // Anche la chiamata non in streaming è di questa chat (D3, D11): il
      // chip la vede come sua e non come «· altro».
      final scope = InferenceScope(ScopeKind.chat, owner: this);
      final String response;
      try {
        response = await scope.run(
          () => _ollamaService.chat(
            chatMessages,
            params: _modelParams(ModelUse.chatReply),
          ),
        );
      } finally {
        _inferenceActivity.closeScope(scope);
      }
      final assistantMsg = _buildAssistantMessage(decision, response);

      final msgs = [...state.messages];
      if (pipelineResult.verdict == AgentVerdict.warning) {
        msgs.add(
          assistantMessage(
            '⚠️ **Avvisi dei controlli**\n\n${pipelineResult.summary}',
            agentId: 'coordinator',
            intent: 'review',
          ),
        );
      }
      msgs.add(assistantMsg);

      state = state.copyWith(
        messages: msgs,
        isLoading: false,
        lastPipelineResult: pipelineResult,
      );
    } catch (e) {
      final errorMsg = errorMessage(
        '**Qualcosa è andato storto:** ${_extractErrorMessage(e)}\n\n'
        '${_backendHelp()}',
      );
      state = state.copyWith(
        messages: [...state.messages, errorMsg],
        isLoading: false,
        lastPipelineResult: pipelineResult,
        error: e.toString(),
      );
    }
  }

  /// Send a message with streaming response.
  /// [attachments]: i file di testo entrano nel prompt (la chat semplice
  /// non ha read_file), le immagini viaggiano come content-parts verso il
  /// modello vision; ciò che resta fuori viene DETTO, mai perso zitto.
  ///
  /// The conversation branch only, whatever the mode: the app reaches it
  /// through [sendComposed], which reads the mode first. A caller outside
  /// this file is how ↻ answered «passa ad Agent mode» with the pill on
  /// Agent; a fitness test keeps it that way.
  ///
  /// [mode]: the mode the pill is on, which the prompt names when [reason]
  /// is not Chat mode. [spoken]: the request was said, not typed — the
  /// user message keeps it, so asking it again keeps it a conversation.
  @visibleForTesting
  Future<void> sendMessageStream(
    String content, {
    List<ChatAttachment> attachments = const [],
    ConversationReason reason = ConversationReason.chatMode,
    AgentMode mode = AgentMode.agent,
    bool spoken = false,
    bool fromPhone = false,
  }) async {
    if (content.trim().isEmpty && attachments.isEmpty) return;
    // Il modello è della chat finché la risposta arriva: il background
    // aspetta. try/finally: un `enter` senza `leave` lo bloccherebbe per
    // sempre.
    inferenceGate?.enter();
    try {
      await _streamReply(content, attachments, reason, mode, spoken, fromPhone);
    } finally {
      inferenceGate?.leave();
    }
  }

  Future<void> _streamReply(
    String content,
    List<ChatAttachment> attachments,
    ConversationReason reason,
    AgentMode mode,
    bool spoken,
    bool fromPhone,
  ) async {
    // Un client per tutta la risposta: chi la scrive è anche chi dice
    // quanti token ha usato.
    final llm = _ollamaService;
    // The images of the question that no model reads, and why: the bubble
    // shows a chip under each. Known once the payload and the route are.
    Map<String, UnreadImageReason>? unreadImages;
    AiMessage asked() => userMessage(
      content,
      filesPaths: attachments.isEmpty
          ? null
          : [
              for (final a in attachments)
                if (a.kind == AttachmentKind.file ||
                    a.kind == AttachmentKind.image)
                  a.value,
            ],
      spoken: spoken,
      fromPhone: fromPhone,
      unreadImages: unreadImages,
    );
    // ── Multi-agent pipeline ─────────────────────────────────────────────
    final pipelineResult = _orchestrator.runPipeline(content);
    _logQuery(content, pipelineResult);
    if (pipelineResult.verdict == AgentVerdict.blocked) {
      final userMsg = asked();
      final blockedMsg = errorMessage(
        '🚫 **Bloccato dai controlli di sicurezza**\n\n${pipelineResult.summary}',
      );
      state = state.copyWith(
        messages: [...state.messages, userMsg, blockedMsg],
        isLoading: false,
        lastPipelineResult: pipelineResult,
        error: 'Pipeline blocked',
        clearActivity: true,
      );
      return;
    }
    // ─────────────────────────────────────────────────────────────────────

    // The images of this message, before anything is asked of an engine:
    // photos over 4 MB shrunk, each one left at home with its reason. A
    // message without images asks nothing of the disk.
    final images = attachments.any((a) => a.kind == AttachmentKind.image)
        ? await _buildImagePayload(attachments)
        : ImagePayload.none;
    // Who reads them: the chat engine when it declares vision, else the
    // reader in Ollama, else nobody (imageRouteFor, the rule Settings shows).
    final route = images.uris.isEmpty ? null : await _imageRouteOf(llm);
    // A reader turn goes to Ollama alone: the reader is checked instead of
    // the main engine — one that is down must not stop it, one that is up
    // does not prove the reader. A reader that declares text only leaves
    // the turn to the chat engine, without the images.
    final readerState = route is ToReader
        ? await _readerReady(route.model)
        : null;
    // What stays home: what the payload refused, and every image nobody
    // reads (no reader, or a reader that reads only text).
    final unread = <String, UnreadImageReason>{
      ...images.unread,
      if (route is NoReader)
        for (final path in images.sentPaths) path: UnreadImageReason.noReader,
      if (readerState == ReaderReady.textOnly)
        for (final path in images.sentPaths)
          path: UnreadImageReason.readerTextOnly,
    };
    unreadImages = unread.isEmpty ? null : unread;
    if (route is ToReader &&
        (readerState == ReaderReady.off ||
            readerState == ReaderReady.missing)) {
      final userMsg = asked();
      final errorMsg = errorMessage(
        '**Il lettore ${route.model} non risponde.** '
        '${readerState == ReaderReady.off ? 'Ollama è spento.' : 'Ollama non ha più questo modello.'}'
        '\n\n- Controllalo in $kSettingsImageReader, poi premi **Riprova**.',
      );
      state = state.copyWith(
        messages: [...state.messages, userMsg, errorMsg],
        isLoading: false,
        lastPipelineResult: pipelineResult,
        error: 'Image reader unavailable',
      );
      return;
    }
    // The reader that answers this turn, when one does.
    final reader = route is ToReader && readerState == ReaderReady.ready
        ? route.model
        : null;

    if (reader == null) {
      final isAvailable = await llm.isAnyBackendAvailable();
      if (!isAvailable) {
        final userMsg = asked();
        final errorMsg = errorMessage(
          '**Il motore AI non risponde.** L\'assistente ha bisogno di un '
          'motore locale acceso.\n\n'
          '${_backendHelp()}',
        );
        state = state.copyWith(
          messages: [...state.messages, userMsg, errorMsg],
          isLoading: false,
          lastPipelineResult: pipelineResult,
          error: 'Ollama unavailable',
        );
        return;
      }
    }

    final decision = _orchestrator.route(content, reason: reason, mode: mode);
    final userMsg = asked();

    // Inject pipeline warning message before streaming starts
    final preMessages = [...state.messages, userMsg];
    if (pipelineResult.verdict == AgentVerdict.warning) {
      preMessages.add(
        assistantMessage(
          '⚠️ **Avvisi dei controlli**\n\n${pipelineResult.summary}',
          agentId: 'coordinator',
          intent: 'review',
        ),
      );
    }

    state = state.copyWith(
      messages: preMessages,
      isLoading: true,
      lastPipelineResult: pipelineResult,
      error: null,
    );

    // An attached file's text goes into the prompt, so the cloud keys are
    // hidden there as in every tool result (spec
    // 2026-11-20-cloud-engine-keys, §6.4).
    final keysProject = activeProject?.call();
    var effectivePrompt = inlineTextAttachments(
      content,
      attachments,
      readText: (path) {
        final text = readTextForInline(path);
        return text == null
            ? null
            : hideCloudKeys(text, projectPath: keysProject);
      },
    );
    // Il turno con immagini va a chi le legge, sul SUO server: il modello di
    // chat stesso, fissato sul primario (il failover non passa l'immagine a
    // una riserva che non ha dichiarato di leggerla); o il lettore, che
    // vive su Ollama — col preset ds4 l'immagine finirebbe a un backend che
    // quel modello non ce l'ha.
    String? visionOverride;
    String? visionBaseUrl;
    var readerLeavesSoon = false;
    switch (route) {
      case null:
        break;
      case ToChatEngine():
        visionOverride = llm.model;
        visionBaseUrl = llm.baseUrl;
      case ToReader(:final model, :final keepAliveShort):
        if (readerState == ReaderReady.textOnly) {
          effectivePrompt += _textOnlyReaderNote(model, images.uris.length);
        } else {
          visionOverride = model;
          visionBaseUrl = LocalAiPresets.ollamaBaseUrl;
          readerLeavesSoon = keepAliveShort;
        }
      case NoReader():
        effectivePrompt += _noReaderNote(images.uris.length);
    }
    if (images.unread.isNotEmpty) {
      effectivePrompt +=
          '\n\n[Immagini non inviate al modello (formato non supportato, '
          'illeggibili, troppo grandi o oltre le $maxImagesPerMessage per '
          'messaggio): ${images.unread.keys.join(', ')}]';
    }

    final chatMessages = _buildChatHistory(
      decision.systemPrompt,
      lastUserText: effectivePrompt == content ? null : effectivePrompt,
      lastUserImages: visionOverride == null ? const [] : images.uris,
    );
    final streamMsgId = newMessageId();
    final streamed = StringBuffer();
    var receivedChunk = false;
    var shownLength = 0;
    final sinceShown = Stopwatch();
    final cancel = _replyCancel = CancelToken();
    _replyStopped = false;
    final clock = AnswerClock();
    // The Chat profile as it is at this reply: its total, its temperature,
    // its reasoning, its time limit and its guard. The same parameters for
    // the stream and for the non-streaming call it falls back to (C1), and
    // the numbers the notice under a cut reply names. A turn the reader in
    // Ollama answers while another engine holds the chat leaves the GPU
    // sooner.
    final params = readerLeavesSoon
        ? _readerKeepAlive(_modelParams(ModelUse.chatReply))
        : _modelParams(ModelUse.chatReply);
    // L'ambito di questa risposta nel misuratore (D3): lo stream è
    // ascoltato dentro (`bind`), così il client attribuisce qui la sua
    // chiamata, e il ripiego non in streaming gira dentro `run`. Il chip
    // sa che la chiamata è di questa chat dall'`owner`.
    final scope = InferenceScope(ScopeKind.chat, owner: this);

    // What the backend reported once the stream is over, on top of the
    // clock's own timing: real token counts and speed when it sends them.
    // The meter's call of this reply fills what the backend did not say
    // (calibrated tokens, the measured speed): the line under the answer
    // and the chip's «ultima» are the same number by construction.
    AnswerStats finalStats() {
      final usage = llm.lastUsage;
      return clock.snapshot(
        promptTokens: usage?.promptTokens,
        completionTokens: usage?.completionTokens,
        reportedTokensPerSecond: usage?.tokensPerSecond,
        model: _servedModel(llm),
        done: true,
        call: _inferenceActivity.callOf(scope),
      );
    }

    // Live-split so the bubble streams the reasoning into its own panel
    // and the answer stays clean while <think> is still open.
    void showLive() {
      final live = splitReasoning(streamed.toString());
      final updatedMsg = AiMessage(
        id: streamMsgId,
        role: 'assistant',
        content: live.answer,
        timestamp: DateTime.now(),
        agentId: decision.agent.id,
        intent: decision.intent,
        reasoning: live.reasoning,
        stats: clock.snapshot(
          model: _servedModel(llm),
          call: _inferenceActivity.callOf(scope),
        ),
      );

      final messages = state.messages
          .where((m) => m.id != streamMsgId)
          .toList();
      messages.add(updatedMsg);

      state = state.copyWith(messages: messages);
      shownLength = streamed.length;
      sinceShown
        ..reset()
        ..start();
    }

    try {
      await for (final chunk in scope.bind(
        llm.chatStream(
          chatMessages,
          params: params,
          modelOverride: visionOverride,
          baseUrlOverride: visionBaseUrl,
          cancelToken: cancel,
        ),
      )) {
        if (_replyStopped) break;
        receivedChunk = true;
        clock.onChunk(chunk);
        streamed.write(chunk);
        // One chunk is about one token: Qwen sends ~70 a second, and each
        // one used to rebuild the state, re-split the whole reply and
        // re-parse its Markdown. The first chunk shows at once, then the
        // bubble grows at most every [kStreamRepaintMs].
        if (!sinceShown.isRunning ||
            sinceShown.elapsedMilliseconds >= kStreamRepaintMs) {
          showLive();
        }
      }

      final streamContent = streamed.toString();
      final split = splitReasoning(streamContent);
      // A reply that ended short says why, in the profile's words: its cap,
      // its time limit, or the text it kept repeating.
      final notice = replyStopNotice(
        finishReason: llm.lastFinishReason,
        params: params,
      );
      final parsedResponse = _responseParser.parse(
        notice == null ? split.answer : '${split.answer}\n\n$notice',
      );
      final sanitizedPaths = _orchestrator.sanitizePaths(
        decision,
        parsedResponse.filesPaths,
      );

      final finalizedMsg = assistantMessage(
        parsedResponse.content,
        codeSnippet: parsedResponse.codeSnippet,
        filesPaths: sanitizedPaths,
        agentId: decision.agent.id,
        intent: decision.intent,
        reasoning: split.reasoning,
        stats: finalStats(),
      );
      _reportAnswer(finalizedMsg.stats);

      final messages = state.messages
          .where((m) => m.id != streamMsgId)
          .toList();
      messages.add(finalizedMsg);

      state = state.copyWith(messages: messages, isLoading: false);
    } catch (e) {
      if (_replyStopped) {
        // Stopped on purpose: keep what arrived, no error, no retry.
        final partial = splitReasoning(streamed.toString());
        final messages = state.messages
            .where((m) => m.id != streamMsgId)
            .toList();
        // Stopped or not, the tokens were generated and the GPU spent.
        _reportAnswer(finalStats());
        if (partial.answer.trim().isNotEmpty) {
          messages.add(
            assistantMessage(
              partial.answer,
              agentId: decision.agent.id,
              intent: decision.intent,
              reasoning: partial.reasoning,
              stats: finalStats(),
            ),
          );
        }
        state = state.copyWith(messages: messages, isLoading: false);
        return;
      }
      if (!receivedChunk) {
        try {
          final response = await scope.run(
            () => llm.chat(
              chatMessages,
              // The stream's own parameters: the fallback used to be the one
              // call with no cap at all (C1).
              params: params,
              modelOverride: visionOverride,
              baseUrlOverride: visionBaseUrl,
            ),
          );
          final parsedResponse = _responseParser.parse(response);
          final sanitizedPaths = _orchestrator.sanitizePaths(
            decision,
            parsedResponse.filesPaths,
          );

          final fallbackMsg = assistantMessage(
            parsedResponse.content,
            codeSnippet: parsedResponse.codeSnippet,
            filesPaths: sanitizedPaths,
            agentId: decision.agent.id,
            intent: decision.intent,
          );

          final messages = state.messages
              .where((m) => m.id != streamMsgId)
              .toList();
          messages.add(fallbackMsg);

          state = state.copyWith(messages: messages, isLoading: false);
          return;
        } catch (fallbackError) {
          // A reader turn names the reader, on its own server: the main
          // engine did not take it.
          final errorMsg = errorMessage(
            '**Nessuna risposta dal modello:** '
            '${_extractErrorMessage(e, url: visionBaseUrl)}'
            '\n\n${reader == null ? _backendHelp() : _readerHelp(reader)}',
          );
          state = state.copyWith(
            messages: [...state.messages, errorMsg],
            isLoading: false,
            error: e.toString(),
          );
          return;
        }
      }

      // «Sopra c'è la parte arrivata»: the last chunks may still be
      // waiting for the next repaint.
      if (streamed.length != shownLength) showLive();
      final errorMsg = errorMessage(
        '**Risposta interrotta:** il collegamento col motore è caduto a '
        'metà. Sopra c\'è la parte arrivata; premi **Riprova** per '
        'ricominciare.',
      );
      state = state.copyWith(
        messages: [...state.messages, errorMsg],
        isLoading: false,
        error: e.toString(),
      );
    } finally {
      if (identical(_replyCancel, cancel)) _replyCancel = null;
      // Dopo le statistiche finali, che leggono la chiamata dell'ambito:
      // chiuso qui, il misuratore non tiene niente di questa risposta.
      _inferenceActivity.closeScope(scope);
    }
  }

  /// Who reads the images of a message to [llm] (spec
  /// 2026-11-20-images-settings, phase 3). The chat engine is asked whether
  /// its model reads images, within [visionProbeCap]: no answer, an error
  /// or no one to ask is text only.
  Future<ImageRoute> _imageRouteOf(OllamaService llm) async {
    var sees = false;
    final probe = chatSeesImages;
    if (CloudProviders.forUrl(llm.baseUrl) != null) {
      // A project's cloud engine reads images: every model of the cloud
      // menus takes them (spec 2026-11-20-cloud-engine-keys, §6.5), and the
      // probe would ask the service without the key. The person's choice
      // of the reader still holds: with it, the image stays home.
      sees = true;
    } else if (probe != null) {
      try {
        sees = await probe(llm.baseUrl, llm.model).timeout(visionProbeCap);
      } catch (_) {
        sees = false;
      }
    }
    return imageRouteFor(
      chatSeesImages: sees,
      useChatEngine: useChatEngineForImages?.call() ?? true,
      reader: visionModel?.call() ?? '',
      chatEngine: LocalAiPresets.backendForUrl(llm.baseUrl),
    );
  }

  /// What the model is told when nobody reads the [count] images it would
  /// have had: they are there, by path only, and where a reader is chosen.
  static String _noReaderNote(int count) => count == 1
      ? "\n\n[NOTA: un'immagine allegata ma nessun modello le legge (si "
            'sceglie in $kSettingsImageReader): la conosco solo per percorso]'
      : '\n\n[NOTA: $count immagini allegate ma nessun modello le legge (si '
            'sceglie in $kSettingsImageReader): le conosco solo per percorso]';

  /// What the model is told when the reader [model] declares text only:
  /// the [count] images stayed home, and the reader is named, as on its
  /// chip.
  static String _textOnlyReaderNote(String model, int count) => count == 1
      ? "\n\n[NOTA: un'immagine allegata ma il lettore $model legge solo "
            'testo (si cambia in $kSettingsImageReader): la conosco solo per '
            'percorso]'
      : '\n\n[NOTA: $count immagini allegate ma il lettore $model legge solo '
            'testo (si cambia in $kSettingsImageReader): le conosco solo per '
            'percorso]';

  /// Whether the reader [model] can take its turn, from [checkReader]
  /// within [readerCheckCap]: no answer, or an error, is an Ollama that is
  /// off. Nobody to ask: ready, and the turn says if it fails.
  Future<ReaderReady> _readerReady(String model) async {
    final check = checkReader;
    if (check == null) return ReaderReady.ready;
    try {
      return await check(model).timeout(readerCheckCap);
    } catch (_) {
      return ReaderReady.off;
    }
  }

  /// Where a failed reader turn sends the person: the reader on its own
  /// server, not the main engine ([_backendHelp]).
  static String _readerHelp(String model) =>
      '- Il lettore delle immagini: **$model** in Ollama '
      '(`${LocalAiPresets.ollamaBaseUrl}`)\n'
      '- Controllalo in $kSettingsImageReader, poi premi **Riprova**.';

  /// [params] with Ollama keeping the reader [ParamLimits.readerKeepAlive]
  /// after the turn, through the mapping table like every keep-alive. A
  /// person's «0» (out at once) is shorter still, and stays.
  static ModelParams _readerKeepAlive(ModelParams params) {
    final ollama = params.tuningFor(LocalAiBackend.ollama);
    if (ollama.keepAlive == '0') return params;
    return params.copyWith(
      engines: {
        ...params.engines,
        LocalAiBackend.ollama: ollama.copyWith(
          keepAlive: ParamLimits.readerKeepAlive,
        ),
      },
    );
  }

  void _reportAnswer(AnswerStats? stats) {
    if (stats == null) return;
    try {
      onAnswer?.call(stats);
    } catch (_) {
      // Telemetry must never break a reply.
    }
  }

  /// Extract readable error message from exception
  /// [url]: the server the failed call went to, when it was not the main
  /// engine (the image reader, on Ollama).
  String _extractErrorMessage(Object e, {String? url}) {
    final msg = e.toString();
    final engine = LocalAiPresets.labelForUrl(url ?? _ollamaService.baseUrl);
    if (e is OllamaModelMissingException) {
      return '$engine non ha il modello `${e.model}`';
    }
    if (msg.contains('not available')) {
      return '$engine non è disponibile';
    } else if (msg.contains('endpoint not found')) {
      return 'indirizzo di $engine non trovato';
    } else if (msg.contains('Connection refused')) {
      return 'connessione rifiutata: $engine è spento?';
    } else if (msg.contains('timeout')) {
      return '$engine non ha risposto in tempo (modello lento o bloccato)';
    }
    return msg.substring(0, min(msg.length, 100));
  }

  AiMessage _buildAssistantMessage(RoutingDecision decision, String response) {
    // Separate a THINKING model's chain-of-thought before parsing, so the
    // reasoning never leaks into the answer, code snippet, or file paths.
    final split = splitReasoning(response);
    final parsedResponse = _responseParser.parse(split.answer);
    final sanitizedPaths = _orchestrator.sanitizePaths(
      decision,
      parsedResponse.filesPaths,
    );

    return assistantMessage(
      parsedResponse.content,
      codeSnippet: parsedResponse.codeSnippet,
      filesPaths: sanitizedPaths,
      agentId: decision.agent.id,
      intent: decision.intent,
      reasoning: split.reasoning,
    );
  }

  /// Build chat history for Ollama API
  List<ChatMessage> _buildChatHistory(
    String systemPrompt, {
    String? lastUserText,
    List<String> lastUserImages = const [],
  }) {
    // Prepend the active project's rules so plain chat follows them too.
    final rules = rulesBlock?.call() ?? '';
    final keysProject = activeProject?.call();
    // The gateway's token values, read once for the whole history: each
    // message scrubbed on its own would read the token files again.
    final known = gatewayKnownSecrets();
    // The whole system prompt, rules block included: a rules file may be a
    // link to a secret.
    final system = scrubSecretValues(
      rules.isEmpty ? systemPrompt : '$rules\n\n$systemPrompt',
      projectPath: keysProject,
      known: known,
    );
    final history = <ChatMessage>[ChatMessage.system(system)];

    // The last messages for context: as many as the Chat profile says (10
    // until the user changes it), read at this reply.
    final recentMessages = state.messages.reversed
        .take(_modelParams.historyMessages())
        .toList()
        .reversed;
    // An age secret key the person pasted never goes to the model (spec
    // 2026-11-23-env-github, §6.8); the chat shows the message as typed.
    for (final msg in recentMessages) {
      if (msg.role == 'user') {
        history.add(
          ChatMessage.user(
            scrubSecretValues(
              msg.content,
              projectPath: keysProject,
              known: known,
            ),
          ),
        );
      } else if (msg.role == 'assistant' && !msg.isError) {
        history.add(
          ChatMessage.assistant(
            scrubSecretValues(
              msg.content,
              projectPath: keysProject,
              known: known,
            ),
          ),
        );
      }
    }

    // L'ULTIMO messaggio utente può differire da ciò che il bubble
    // mostra: contenuti dei file inlineati e immagini per il modello
    // vision — il bubble resta la prosa dell'utente, il modello riceve
    // il carico completo.
    if (lastUserText != null || lastUserImages.isNotEmpty) {
      for (var i = history.length - 1; i > 0; i--) {
        if (history[i].role == 'user') {
          history[i] = ChatMessage.user(
            scrubSecretValues(
              lastUserText ?? history[i].content,
              projectPath: keysProject,
              known: known,
            ),
            images: lastUserImages,
          );
          break;
        }
      }
    }

    return history;
  }

  /// Clear chat history — also wipes the persisted copy, so a cleared chat
  /// stays cleared across restarts. The greeting reset is suppressed from
  /// persistence so it doesn't immediately re-create a history file.
  void clearChat() {
    _agentHistory.clear();
    _resumable.clear();
    // The note went with the transcript: the next spoken request says
    // again that it runs without tools.
    _voiceNoteShown = false;
    _phoneNoteShown = false;
    historyStore?.clear();
    _restored = false;
    _initialize();
    _restored = true;
  }

  /// Delete a message
  void deleteMessage(String id) {
    state = state.copyWith(
      messages: state.messages.where((m) => m.id != id).toList(),
    );
  }
}

/// A task stopped where it can be taken up again: the suspended run (null
/// after a restart: it starts over from [request]), its undo record, the
/// files it already changed, whether it was a plan, and the linked phone
/// whose task it is (null: the PC's, or not known after a restart).
typedef _PausedTask = ({
  SuspendedRun? run,
  String request,
  FileCheckpoint? checkpoint,
  Set<String> changed,
  bool planMode,
  String? phone,
});

/// Where a send comes from. The routing is the same for all of them
/// ([AiChatController.sendComposed]); the origin is for the few details
/// that differ.
enum ComposeOrigin {
  /// The composer, in the chat or on the dashboard.
  composer,

  /// ↻ «Rigenera», «Riprova», the retry on an unparsed tool call.
  retry,

  /// A starting point on an empty chat.
  suggestion,

  /// A spoken request (wake word, or the dashboard's «Invia»). Stays a
  /// conversation even in Agent mode, and says so.
  voice,

  /// A message from a linked phone (the data session). Converses only, like
  /// [voice], unless the device was given the agent
  /// (`sendComposed(allowAgent: true)`).
  phone,
}

/// How the notes that a message runs without tools start: they name the
/// mode the pill is on. They said «Modalità Agent attiva» with the pill on
/// Plan too.
String _toolsLead(AgentMode mode) => 'Modalità ${mode.label} attiva,';

/// How the «executor unavailable» note started before notes had their own
/// intent: how such a saved note is told from a run's report.
const _toolsUnavailableLead = 'Modalità Agent attiva,';

/// How the line of a task handed to the background queue opens, now and in
/// the chats saved before it was in Italian.
const _queuedLead = '🛰️ Compito in coda, in background';

/// Whether [turn] handed its task to the background queue: ↻ on it sends
/// the task there again.
bool _isQueuedTurn(Iterable<AiMessage> turn) =>
    turn.any((m) => m.role == 'assistant' && m.content.startsWith('🛰️'));

/// True when [turn] — the messages after a user message, up to the next —
/// is an agent run: its steps, or the report it ended with.
bool _isAgentTurn(Iterable<AiMessage> turn) => turn.any(
  (m) =>
      m.role == 'assistant' &&
      (m.task != null ||
          m.agentId == 'action' ||
          (m.agentId == 'coordinator' &&
              m.intent == 'action' &&
              !m.content.startsWith(_toolsUnavailableLead))),
);

/// The report [turn] — an agent run — stopped on, where the task can be
/// taken up again; null when it finished, was handed to the background
/// queue, or was undone after.
///
/// The turn's closing line decides, notes aside (they land after the turn
/// they follow). With a record, the record says it. Saved before records
/// existed, its first sign does: ⏹ stopped, ⏸ stopped to ask, ⚠️ stopped
/// short. An error line is a run that crashed: its record would not offer
/// to take it up either.
AiMessage? _stopReport(List<AiMessage> turn) {
  for (final m in turn.reversed) {
    if (m.role != 'assistant' || _isNote(m)) continue;
    final record = m.task;
    if (record != null) return record.resumable ? m : null;
    if (m.isError) return null;
    final line = m.content.trimLeft();
    return line.startsWith('⏹') || line.startsWith('⏸') || line.startsWith('⚠')
        ? m
        : null;
  }
  return null;
}

/// A note the chat adds about how a message runs (no executor, voice, a
/// task already running): never a run's closing line.
bool _isNote(AiMessage m) =>
    m.intent == 'note' || m.content.startsWith(_toolsUnavailableLead);

/// The request of the task the turn at [userIndex] belongs to. A
/// «continua» is not a task: the task is the request before it, the one
/// the run was working on — walking back over a chain of «continua» that
/// each took up a stopped run, and stopping at a conversation turn or at a
/// task that finished (no task to go back to: that «continua» was its own).
String _taskRequestAt(List<AiMessage> messages, int userIndex) {
  // The run's own record says it, when it has one.
  for (var i = messages.length - 1; i > userIndex; i--) {
    final task = messages[i].task;
    if (task != null) return task.request;
  }
  final asked = messages[userIndex].content;
  if (!isContinueRequest(asked)) return asked;
  for (var i = userIndex - 1; i >= 0; i--) {
    final m = messages[i];
    if (!m.opensTurn) continue;
    final next = messages.indexWhere((x) => x.opensTurn, i + 1);
    final turn = messages.sublist(i + 1, next < 0 ? messages.length : next);
    if (!_isAgentTurn(turn) || _stopReport(turn) == null) break;
    if (!isContinueRequest(m.content)) return m.content;
  }
  return asked;
}

/// Parole che, da sole, chiedono di continuare il compito fermato.
const _continueWords = {
  'continua',
  'continue',
  'procedi',
  'prosegui',
  'riprendi',
  'vai avanti',
  'avanti',
};

/// Vero quando [text] è solo un «continua» — anche scritto di fretta:
/// una parola di almeno 6 lettere a distanza ≤ 2 da una di quelle
/// («conitnua»). Una richiesta vera («continua con il login») non lo è.
bool isContinueRequest(String text) {
  final t = text
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[\s.!…]+$'), '')
      .replaceAll(RegExp(r'\s+'), ' ');
  if (t.isEmpty) return false;
  if (_continueWords.contains(t)) return true;
  if (t.contains(' ') || t.length < 6) return false;
  return _continueWords.any(
    (w) => !w.contains(' ') && _editDistance(t, w) <= 2,
  );
}

/// Distanza di Levenshtein tra [a] e [b].
int _editDistance(String a, String b) {
  var prev = List<int>.generate(b.length + 1, (j) => j);
  for (var i = 1; i <= a.length; i++) {
    final cur = List<int>.filled(b.length + 1, 0)..[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = a[i - 1] == b[j - 1] ? 0 : 1;
      cur[j] = min(min(cur[j - 1] + 1, prev[j] + 1), prev[j - 1] + cost);
    }
    prev = cur;
  }
  return prev[b.length];
}

/// The detected stack's check, for the prompt's verify line — not for
/// Flutter/Dart, whose own gate the executor runs.
String? _stackVerify(String projectPath) {
  final stack = detectStack(projectPath);
  if (stack == null || stack.kind == ProjectKind.flutter) return null;
  return stack.verify;
}
