import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/graph/source_changes_provider.dart';
import '../../../core/model_params/model_profile.dart';
import '../../../core/services/inference_activity.dart'
    show InferenceScope, ScopeKind;
import '../../../core/services/notification_service.dart';
import '../../../core/services/ollama_service.dart';
import '../../settings/providers/generation_desk.dart';
import '../../settings/providers/cloud_engine_providers.dart';
import '../../settings/providers/project_llm_client_provider.dart';
import '../../settings/providers/llm_client_provider.dart';
import '../knowledge/graph_recorder.dart';
import '../knowledge/knowledge_graph_controller.dart';
import '../mcp/mcp_providers.dart';
import '../models/task_origin.dart';
import '../models/agent_task.dart' show AgentVerdict;
import '../models/background_task.dart';
import '../models/project_agent.dart';
import '../observability/metrics_providers.dart';
import '../services/agent_registry.dart';
import '../services/images_tool.dart';
import '../services/background_agent_queue.dart';
import '../services/background_task_store.dart';
import '../services/suspended_run_store.dart';
import '../services/project_agents_service.dart';
import '../services/agentic_runner.dart'
    show AgentChat, AgenticRunner, AgentRunResult, CancellationSignal;
import '../services/file_checkpoint.dart';
import '../services/autopilot_policy.dart' show autopilotActivityLine, meterOf;
import '../services/inference_gate.dart';
import '../../settings/providers/autopilot_limits_provider.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/providers/model_namer_provider.dart';
import '../../settings/providers/model_params_provider.dart';
import '../services/team_orchestrator.dart';
import 'ai_chat_controller.dart'
    show
        agentRegistryProvider,
        aiOrchestratorProvider,
        buildAgenticRunner,
        buildOllamaChat,
        runSandboxProvider;
import '../../../core/services/github/gh_client.dart' show ghAuthProvider;
import '../../../core/whatsapp/send_order.dart';
import '../../connections/git/git_providers.dart'
    show gitClockProvider, gitHostsProvider, gitHttpProvider;
import '../models/person_order.dart';
import '../services/whatsapp_aftermath.dart';
import '../services/whatsapp_tool.dart' show WhatsappDelivery;
import 'background_connectors.dart';
import 'background_run_log.dart';
import 'kit_run.dart';
import 'code_map_providers.dart';
import '../../settings/providers/decision_engine_providers.dart';

/// Persists the background task list to a JSON file in the app-support dir, so
/// the queue's history survives a restart.
/// Where background runs keep their undo records. A function so tests can
/// point it at a temp dir; production uses ~/.local/share/brainiac/checkpoints.
final backgroundCheckpointRootProvider = Provider<Directory Function()>(
  (ref) => FileCheckpoint.defaultRoot,
);

/// The undo record of one background task.
Directory backgroundCheckpointDir(Directory root, String taskId) =>
    Directory('${root.path}/bg-$taskId');

/// The saved changes of a finished background task, or null when it changed
/// nothing (or was already undone).
final backgroundUndoProvider = FutureProvider.autoDispose
    .family<FileCheckpoint?, String>(
      (ref, taskId) => FileCheckpoint.load(
        backgroundCheckpointDir(
          ref.watch(backgroundCheckpointRootProvider)(),
          taskId,
        ),
      ),
    );

/// The client of a project subagent (spec 2026-10-20): the app-wide one —
/// not the per-persona assignment of a registry id, which a subagent is
/// not — with the subagent's [model] when it names one. Same engine, same
/// reserve: a project file chooses a model, never an address.
///
/// A family so that tests can stand in for it, like
/// [llmClientForAgentProvider].
final projectAgentClientProvider = Provider.family<OllamaService, String?>(
  (ref, model) => withModel(ref.watch(llmClientForAgentProvider(null)), model),
);

/// [base] asking for [model] instead of its own: the same engine and
/// reserve, the same listeners. [base] itself when [model] is null.
OllamaService withModel(OllamaService base, String? model) =>
    model == null ? base : base.copyWithModel(model);

final backgroundTaskStoreProvider = Provider<BackgroundTaskStore>((ref) {
  return JsonFileBackgroundTaskStore(() async {
    final dir = await getApplicationSupportDirectory();
    return backgroundTasksFileIn(dir);
  });
});

/// Where an office agent's run stopped at a question waits for the answer
/// across a restart (O2): next to the task list, one `0600` file per task in
/// `background_runs/`, never in a project. The queue drops each file when
/// the run is taken back, let go, or its task leaves the list.
final suspendedRunStoreProvider = Provider<SuspendedRunStore>((ref) {
  return JsonFileSuspendedRunStore.resolved(() async {
    final dir = await getApplicationSupportDirectory();
    return Directory('${dir.path}/background_runs');
  });
});

/// The background-agent queue: one worker drains queued agentic tasks off the
/// chat thread. Wired to the same safety pipeline, runner factory, and
/// knowledge-graph recorder the inline chat runner uses.
final backgroundAgentQueueProvider =
    StateNotifierProvider<BackgroundAgentQueue, BackgroundQueueState>((ref) {
      // Nothing here is watched, deliberately. Watching the LLM client or the
      // orchestrator rebuilt this provider whenever the AI backend changed —
      // which happens during boot, as settings load — disposing a queue whose
      // restore() and worker were still in flight. That both threw ("used
      // after dispose") and silently orphaned queued work. The queue is built
      // once; every dependency is read at the moment it is actually used, so
      // it always sees current settings without being destroyed by them.
      late final BackgroundAgentQueue queue;
      // Every model call of a background run — planner, workers, synthesis —
      // waits while the chat uses the model: on one GPU the two slowed each
      // other down and thrashed the prompt cache. The time waited is kept
      // per run, so the autopilot leaves it out of the run's time ceiling.
      final gate = ref.read(inferenceGateProvider);
      // Anche l'attesa ancora in corso: il tetto di tempo può scattare
      // mentre la run aspetta (vedi ChatWaitMeter).
      final waits = ChatWaitMeter();
      // Dove ha lavorato ogni compito in corso: la cartella del primo
      // esecutore costruito per lui. Serve a registrare un compito che
      // finisce senza un risultato (fallito, annullato), che non porta la
      // sua; mai ricalcolata dal progetto del compito.
      final workspaces = <String, String>{};
      // I messaggi WhatsApp di ogni compito in corso, com'è finito ognuno.
      final sent = <String, List<WhatsappDelivery>>{};
      // Le conferme di un'automazione rimaste senza risposta.
      final unanswered = <String, List<String>>{};
      AgentChat gated(AgentChat chat) => gateChat(
        chat,
        gate,
        onWaiting: (waiting) {
          queue.setWaitingForChat(waiting);
          waits.waiting(waiting);
        },
      );
      queue = BackgroundAgentQueue(
        store: ref.read(backgroundTaskStoreProvider),
        suspendedStore: ref.read(suspendedRunStoreProvider),
        // Same safety gate as an inline agent task: a blocked request never
        // enters the queue.
        guard: (prompt) {
          final result = ref.read(aiOrchestratorProvider).runPipeline(prompt);
          return result.verdict == AgentVerdict.blocked ? result.summary : null;
        },
        // Record a finished run into the shared knowledge graph, exactly as the
        // inline chat path does via onAgentRun — steps plus full run metadata.
        onCompleted: (task, steps, result) {
          ref
              .read(knowledgeGraphProvider.notifier)
              .recordRun(
                task.id,
                task.prompt,
                steps,
                meta: backgroundRunMeta(
                  task,
                  result: result,
                  root: workspaces[task.id],
                  model: _taskModel(ref, task),
                ),
              );
        },
        // Surface every finished task: activity feed + snackbar + OS
        // notification (completed/failed only; cancelled stays silent).
        // Non-completed terminal states also land in the knowledge graph,
        // with the steps the run made before it failed or was cancelled: a
        // file it wrote stays written (F4 spec, commit 12). Completed tasks
        // were already recorded by onCompleted, so they are guarded against
        // double writes.
        // A task that leaves the list takes its undo record with it: nothing
        // could reach the record any more, it would only fill the disk.
        onRemoved: (taskId) {
          ref.read(backgroundRunLogProvider.notifier).remove(taskId);
          final dir = backgroundCheckpointDir(
            ref.read(backgroundCheckpointRootProvider)(),
            taskId,
          );
          dir.exists().then((exists) {
            if (exists) dir.delete(recursive: true).ignore();
          }).ignore();
        },
        // Quello che l'app ha visto partire, non quello che il modello dice.
        aftermath: (task) {
          final seen = whatsappAftermath(
            sent[task.id] ?? const [],
            ordered:
                !task.planMode && SendOrder.asksToSend(task.order?.words ?? ''),
          );
          return (
            line: seen.line,
            failure:
                seen.failure ?? unansweredLine(unanswered[task.id] ?? const []),
          );
        },
        onFinished: (task, steps) {
          final root = workspaces.remove(task.id);
          sent.remove(task.id);
          unanswered.remove(task.id);
          // Completed and needs-input runs were recorded, with their steps,
          // by onCompleted.
          if (task.status != TaskStatus.completed &&
              task.status != TaskStatus.needsInput) {
            ref
                .read(knowledgeGraphProvider.notifier)
                .recordRun(
                  task.id,
                  task.prompt,
                  steps,
                  meta: backgroundRunMeta(
                    task,
                    root: root,
                    model: _taskModel(ref, task),
                  ),
                );
          }
          ref.read(notificationServiceProvider).notifyTaskFinished(task);
          if (taskEndLine(task) case final line?) {
            ref.read(taskChatProvider)(task, line).ignore();
          }
        },
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async {
              // Con l'autopilota acceso un motore giù si aspetta (fino alla
              // finestra), come in chat; spento, si fallisce subito come
              // prima.
              final limits = ref.read(autopilotLimitsProvider);
              // The client of a call of this task: the project's cloud
              // engine when it has one and the person started the task
              // (spec 2026-11-20-cloud-engine-keys, §6.5), the client of
              // today otherwise.
              OllamaService client(String? agentId) => ref.read(
                projectLlmClientProvider(
                  ProjectClientKey(
                    projectPath: task.projectPath,
                    agentId: agentId,
                    origin: task.origin,
                  ),
                ),
              );
              // A project subagent with its own model: on the cloud when
              // the project's engine has that model, on the local engine
              // otherwise (where [projectAgentClientProvider] always put it).
              final cloudTask =
                  task.origin == TaskOrigin.person &&
                  ref.read(projectCloudEngineProvider(task.projectPath)) !=
                      null;
              OllamaService subagentClient(String? model) => cloudTask
                  ? ref.read(
                      projectLlmClientProvider(
                        ProjectClientKey(
                          projectPath: task.projectPath,
                          origin: task.origin,
                          model: model,
                        ),
                      ),
                    )
                  : ref.read(projectAgentClientProvider(model));
              final contextChars = cloudTask
                  ? cloudContextCharsFor(ref, task.projectPath)
                  : null;
              final probe = client(null).isAnyBackendAvailable;
              if (!limits.enabled && !await probe()) {
                throw Exception(
                  'Local LLM server not available — start Ollama/DS4 and retry.',
                );
              }
              // Un'automazione coi suoi strumenti parte solo se ci sono
              // tutti; altrimenti dice quale manca.
              final kit = task.kit;
              final brief = kit == null
                  ? null
                  : await prepareKit(ref, kit, engineUrl: client(null).baseUrl);
              waits.reset();
              // Undo record for this task. «Riprova» creates a new task with
              // its own id, so each attempt has its own record and its own
              // «Annulla»; loading an existing one only matters if the same
              // task id ever runs twice (an interrupted run, restored).
              final checkpointDir = backgroundCheckpointDir(
                ref.read(backgroundCheckpointRootProvider)(),
                task.id,
              );
              final checkpoint = task.planMode
                  ? null
                  : await FileCheckpoint.load(checkpointDir) ??
                        FileCheckpoint(id: task.id, store: checkpointDir);
              // La mappa del codice (F7 spec §4.5): letta a ogni compito, come
              // il resto. Gli interruttori sono quelli del profilo Sfondo e
              // team: un cambio vale dal prossimo compito (D18).
              final features = ref.read(
                codeMapFeaturesProvider(ModelProfileId.background),
              );
              // I parametri di ogni chiamata, letti al momento della
              // chiamata: uno slider mosso a metà compito vale dal passo dopo.
              final source = ref.read(modelParamsSourceProvider);
              final codeGraph = ref.read(codeGraphAccessProvider);
              // Planning and synthesis speak as the coordinator, so they can
              // be pointed at a bigger model than the workers use. Both
              // answer in text (JSON / prose), so no tool schemas.
              final plannerChat = gated(
                buildOllamaChat(
                  client(TeamPlanner.plannerAgentId),
                  params: () => source(ModelUse.teamPlanner),
                  withTools: false,
                ),
              );
              // La sintesi è una chiamata sua (riga «Sintesi» del profilo):
              // stessa persona e stesso modello del pianificatore, ma la
              // sua lunghezza e la sua temperatura.
              final synthesisChat = gated(
                buildOllamaChat(
                  client(TeamPlanner.plannerAgentId),
                  params: () => source(ModelUse.teamSynthesis),
                  withTools: false,
                ),
              );
              final registry = ref.read(agentRegistryProvider);
              // The project's own team (spec 2026-10-20), read at every task
              // like the rest: a change in the Sottoagenti panel counts from
              // the next task. Empty: its generalist alone. The registry is
              // for a task without a project, and for BrainiacPlus's own
              // code, whose folders it knows.
              final projectPath = task.projectPath;
              final projectAgents = projectPath == null
                  ? const <ProjectAgent>[]
                  : const ProjectAgentsService().teamFor(projectPath);
              final inProject =
                  projectPath != null && !AgentRegistry.knows(projectPath);
              // I connettori della persona e le loro conferme: card in chat e
              // sul Core. Uno per compito, condivisi dai suoi sottoagenti.
              final connectors = BackgroundConnectors.of(
                ref,
                task,
                cloudEngine: cloudTask,
                engineUrl: client(null).baseUrl,
                signal: signal,
                ledger: sent[task.id] = [],
                unanswered: unanswered[task.id] = [],
              );
              // One worker of this task: every subtask, and the single run,
              // is built here. [subagent] narrows it to a subagent's folders
              // and tools; the task's Plan mode is never its to change.
              AgenticRunner worker(
                String? persona,
                OllamaService ollama, {
                ProjectAgent? subagent,
              }) => _withWorkspace(
                workspaces,
                task.id,
                _withCheckpoint(
                  checkpoint,
                  order: task.order,
                  buildAgenticRunner(
                    runSandbox: ref.read(runSandboxProvider),
                    // Un passo creativo del piano vale anche in coda: aspetta
                    // che la chat abbia finito.
                    generateMedia: ref.read(generateMediaProvider(false)),
                    images: ImagesDesk(),
                    ollama: ollama,
                    contextChars: contextChars,
                    use: ModelUse.backgroundStep,
                    modelParams: source,
                    modelName: ref.read(modelNamerProvider),
                    subagent: subagent,
                    kit: task.kit,
                    projectPath: task.projectPath,
                    planMode: task.planMode,
                    requiredQa: task.requiredQa,
                    personaPrompt: persona,
                    // Whatever MCP servers are connected right now. Read (not
                    // watched) so a settings change mid-run can't swap the tool
                    // catalogue out from under an executing agent.
                    mcpRegistry: ref.read(mcpRegistryProvider),
                    // Una run in coda non ha nessuno davanti al dialogo di
                    // polkit: niente escalation, per policy e non per caso.
                    attended: false,
                    reachable: connectors.reachable,
                    whatsapp: connectors.whatsapp,
                    instagram: connectors.instagram,
                    seo: connectors.seo,
                    confirmMcpCall: connectors.confirmMcpCall,
                    confirmPublish: connectors.confirmPublish,
                    ghPublisher: connectors.ghPublisher,
                    ghAuth: () => ref.read(ghAuthProvider.future),
                    gitHosts: (
                      accounts: () => ref.read(gitHostsProvider),
                      open: ref.read(gitHttpProvider),
                      now: ref.read(gitClockProvider),
                    ),
                    // The goals and the review are for the task as asked;
                    // a team's slices are checked by its synthesis.
                    doneReview: persona == null && subagent == null,
                    // O2: un agente dell'ufficio che chiede si ferma e
                    // aspetta te (la GPU si libera, la coda va avanti); ogni
                    // altro compito in coda decide da sé, come prima.
                    suspendOnAsk: task.agent != null,
                    // Stessa seconda opinione della chat, ma senza nessuno a
                    // cui chiedere: un comando segnalato non parte.
                    assessRisk: ref.read(riskCheckProvider(true)),
                    wrapChat: gated,
                    // Come in chat: ciò che scrive si vede sulla mappa.
                    sourceChanges: ref.read(sourceChangesProvider),
                    // Come in chat: ogni chiamata a uno strumento si conta.
                    toolObserver: ref.read(metricsProvider).onTool,
                    // Come in chat: la mappa all'inizio di ogni esecuzione
                    // e code_map, ognuno col suo interruttore. Ogni
                    // sottocompito legge la scansione da qui, e vede ciò
                    // che hanno scritto quelli prima di lui.
                    features: features,
                    codeGraph: codeGraph,
                    // Letto a ogni ricerca, come la chat: l'indirizzo di
                    // SearXNG di adesso, senza ricostruire la coda.
                    searxngEndpoint: () => ref
                        .read(extendedSettingsProvider)
                        .researchSearxngEndpoint,
                  ),
                ),
              );
              // Team orchestration wraps the plain runner: the planner decides
              // whether this task deserves a team, and every orchestration
              // failure degrades to the single run built here.
              final orchestrator = TeamOrchestrator(
                // Con plannerMap il planner legge la mappa come dati, se la
                // scansione arriva in 2 s (F7 spec §4.3); senza, è quello
                // di prima.
                planner: features.plannerMap
                    ? _MappedPlanner(
                        chat: plannerChat,
                        synthesisChat: synthesisChat,
                        registry: registry,
                        projectAgents: projectAgents,
                        inProject: inProject,
                        map: () =>
                            plannerCodeMapFor(codeGraph, task.projectPath),
                      )
                    : TeamPlanner(
                        chat: plannerChat,
                        synthesisChat: synthesisChat,
                        registry: registry,
                        projectAgents: projectAgents,
                        inProject: inProject,
                      ),
                registry: ref.read(agentRegistryProvider),
                // Each worker gets the client its persona is assigned to;
                // personas with no assignment resolve to the app-wide one.
                buildRunner: (persona, agentId) =>
                    worker(persona, client(agentId)),
                // A subagent: its persona, its limits, its model on the
                // run's engine.
                buildProjectRunner: (persona, agent) => worker(
                  persona,
                  subagentClient(agent.model),
                  subagent: agent,
                ),
                // Each subtask lands in the knowledge graph as its own run,
                // partOf-linked to this parent task.
                onSubtaskRecorded: (subtaskId, prompt, steps, meta) => ref
                    .read(knowledgeGraphProvider.notifier)
                    .recordRun(subtaskId, prompt, steps, meta: meta),
                // Una run singola continua da sola sotto gli stessi tetti
                // della chat, senza nessuno a cui chiedere: i rifiuti di
                // una run non presidiata restano tali.
                autopilotLimits: limits.enabled ? limits : null,
                probe: probe,
                excludedWait: () => waits.waited,
                // Quanto può fare il sottoagente, fissato alla prima run del
                // compito: una ripresa o «Riprova» che lo legge più largo
                // (anche riscritto dalla sua stessa shell) non parte.
                onAgentPinned: queue.pinAgentMandate,
                onAutopilotEvent: (event) {
                  final now = DateTime.now();
                  queue.noteAutopilot(
                    task.id,
                    autopilotActivityLine(event.ledger, limits, now: now),
                    // Il segmento annunciato non ha ancora fatto passi:
                    // li aggiunge `noteStep`, uno per passo.
                    meter: meterOf(
                      event.ledger,
                      limits,
                      now: now,
                      segmentSteps: 0,
                      maxSegmentSteps: event.maxSegmentSteps,
                      // Il segmento annunciato conta già, come nella riga.
                      inProgress: true,
                    ),
                  );
                },
              );
              // Un ambito del misuratore per compito (D3): pianificatore,
              // persone e sintesi girano tutti qui dentro, e il chip della
              // chat le vede come «· in background», mai come sue. L'owner
              // è il gettone del compito: l'ufficio trova la chiamata
              // aperta di *questo* compito, e la chat non la scambia per sua.
              final scope = InferenceScope(
                ScopeKind.background,
                owner: queue.inferenceOwnerOf(task.id),
              );
              // Cosa sta facendo, passo per passo, per la scheda del
              // progetto: solo in memoria.
              final log = ref.read(backgroundRunLogProvider.notifier)
                ..start(task.id, scope);
              return scope.run(
                () => orchestrator.execute(
                  task,
                  onStep: (step) {
                    log.step(task.id, step);
                    onStep(step);
                  },
                  shouldContinue: shouldContinue,
                  signal: signal,
                  onTeamProgress: onTeamProgress,
                  // «Riprendi»: da dove si era fermato a chiedere.
                  resume: queue.takeResume(task.id),
                  // «Rispondi e riprendi»: la risposta della persona, nota
                  // del primo segmento ripreso.
                  resumeNote: queue.takeResumeNote(task.id),
                  brief: brief,
                ),
              );
            },
      );

      // Rehydrate persisted tasks (mid-flight ones become 'interrupted').
      queue.restore();
      return queue;
    });

/// The [RunMeta] of a finished background task. With its [result] (the
/// run ended: completed, or stopped to ask) the numbers are the result's;
/// without (failed, cancelled, interrupted) they are what the task kept.
///
/// A team's parent is a container (spec F4, D15): `subtasks` comes from
/// the result, or from the task's checklist when there is no result, so a
/// cancelled team is a container too.
///
/// [root] is where the task's executor worked, for a task that ended
/// without a result; with one, the result's own `workspaceRoot` wins.
/// Never worked out from the task's project at record time.
RunMeta backgroundRunMeta(
  BackgroundTask task, {
  AgentRunResult? result,
  String? root,
  String? model,
}) {
  final startedAt = task.startedAt ?? task.createdAt;
  final finishedAt = task.finishedAt ?? DateTime.now();
  return RunMeta(
    // Il vero esito: un compito che si è fermato a chiederti qualcosa non è
    // «completato». Prima era scritto fisso.
    outcome: result == null
        ? task.status.name
        : (task.status == TaskStatus.completed ? 'completed' : 'stopped'),
    startedAt: startedAt,
    durationMs: finishedAt.difference(startedAt).inMilliseconds,
    iterations: result?.iterations ?? task.iterations,
    source: 'background',
    planMode: task.planMode,
    project: task.projectPath,
    root: result?.workspaceRoot ?? root,
    promptTokens: result?.promptTokens,
    completionTokens: result?.completionTokens,
    summary: result == null ? (task.error ?? task.summary) : result.summary,
    verdict: task.outcome,
    subtasks: result?.subtasks ?? task.teamSubtasks?.length ?? 0,
    // L'agente a cui il compito era affidato (l'ufficio): anche una run
    // singola lo dice nel registro, non solo le sottoattività di squadra.
    agent: task.agent?.recordId,
    model: model,
  );
}

/// The team planner, with the project's map when [map] gives one in time
/// (the `plannerMap` switch, F7 spec §4.3).
class _MappedPlanner extends TeamPlanner {
  _MappedPlanner({
    required super.chat,
    super.synthesisChat,
    required super.registry,
    super.projectAgents,
    super.inProject,
    required this.map,
  });

  final Future<PlannerCodeMap?> Function() map;

  @override
  Future<TeamPlan> plan(
    String prompt, {
    CancellationSignal? signal,
    PlannerCodeMap? codeMap,
  }) async =>
      super.plan(prompt, signal: signal, codeMap: codeMap ?? await map());
}

/// Notes where the first executor built for [taskId] works: a team builds
/// one per subtask, all in the same place, and the first one counts.
AgenticRunner _withWorkspace(
  Map<String, String> workspaces,
  String taskId,
  AgenticRunner runner,
) {
  workspaces.putIfAbsent(taskId, () => runner.executor.workspaceRoot);
  return runner;
}

/// Every worker of one background task records into the same checkpoint,
/// so one «Annulla» undoes the whole task, team subtasks included.
AgenticRunner _withCheckpoint(
  FileCheckpoint? checkpoint,
  AgenticRunner runner, {
  PersonOrder? order,
}) {
  runner.executor.checkpoint = checkpoint;
  runner.executor.order = order;
  return runner;
}

/// The model the task's own client answered with last: the project's cloud
/// engine, or the app's. Null before any call.
String? _taskModel(Ref ref, BackgroundTask task) {
  try {
    final m = ref
        .read(
          projectLlmClientProvider(
            ProjectClientKey(
              projectPath: task.projectPath,
              origin: task.origin,
            ),
          ),
        )
        .lastModel;
    return m.isEmpty ? null : m;
  } catch (_) {
    return null;
  }
}
