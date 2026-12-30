// Fakes shared by every test that builds the dashboard shell or its board: a
// fixed workspace, a still Core, a queue that never touches the disk and a
// settings controller that never reads shared_preferences.
import 'package:brainiac_plus/core/services/gpu_metrics_service.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_runs_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/day_recap.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/composition_dispatch.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_ledger.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_sync.dart';
import 'package:brainiac_plus/features/craft_apps/craft_mcp_controller.dart';
import 'package:brainiac_plus/features/dashboard/board/tile_registry.dart';
import 'package:brainiac_plus/features/dashboard/board/tiles/project_actions.dart';
import 'package:brainiac_plus/features/dashboard/controllers/gpu_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/machine_history_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/run_overlay_providers.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/window_bus_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_can_run_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/last_project.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_creation_controller.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_identity_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/recent_projects.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_presence_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_state.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../support/git_runner_fakes.dart';

/// The two projects every shell test starts from. `hasLib` is required by the
/// constructor; the paths are fake and nothing may open them.
const List<WorkspaceProject> kFakeProjects = [
  WorkspaceProject(
    name: 'rete7',
    path: '/ws/rete7',
    description: 'Gioco 2D in Flutter',
    hasLib: true,
    kind: ProjectKind.flutter,
  ),
  WorkspaceProject(
    name: 'arborurbano',
    path: '/ws/arborurbano',
    description: 'App musicale',
    hasLib: true,
  ),
];

/// A Core that is awake, has nothing to do and says so.
const JarvisPresence kIdlePresence = JarvisPresence(
  mood: JarvisMood.idle,
  line: 'Pronto · Qwen online',
  queued: 0,
  running: 0,
);

/// The morning every board test is set in: the clock of [memAgentQueue]
/// starts here, and a card that reads «oggi alle …» is judged against it.
final DateTime kBoardNow = DateTime(2026, 10, 26, 10);

/// A [BackgroundTaskStore] that lives in memory: [load] hands back what it
/// was seeded with, or what [save] last wrote.
class MemTaskStore implements BackgroundTaskStore {
  List<BackgroundTask> _tasks;

  MemTaskStore([List<BackgroundTask> seed = const []]) : _tasks = seed;

  @override
  Future<List<BackgroundTask>> load() async => _tasks;

  @override
  Future<void> save(List<BackgroundTask> tasks) async => _tasks = tasks;
}

Future<AgentRunResult> _completeAtOnce(
  BackgroundTask task, {
  required void Function(AgentStep step) onStep,
  required bool Function() shouldContinue,
  required CancellationSignal signal,
  required void Function(List<TeamSubtaskState> subtasks) onTeamProgress,
}) async => const AgentRunResult(steps: [], completed: true, iterations: 0);

/// The restore each [memAgentQueue] started, so [agentQueueRestored] can hand
/// it back.
final Expando<Future<void>> _restores = Expando<Future<void>>(
  'memAgentQueue restore',
);

/// A [BackgroundAgentQueue] with no disk and no model.
///
/// [run] defaults to finishing at once. A «running» fixture is a [run] that
/// never completes, followed by `enqueue`.
///
/// [seed] is what the store holds on [BackgroundAgentQueue.restore]: a
/// completed task stays completed, a queued or running one comes back
/// `interrupted` (`BackgroundAgentQueue.sanitizeOnLoad`).
///
/// The clock moves on by a microsecond per read: `enqueue` derives the task
/// id from it, so a frozen clock would give two tasks of one test the same
/// id and the second would overwrite the first.
///
/// **Wait for the restore before you enqueue.** The queue restores from its
/// store as it is built, and the restore *replaces* the task list with what
/// the store holds. A task enqueued in the same synchronous turn is lost when
/// it lands (the list goes back to the seed). So:
///
/// ```dart
/// final queue = container.read(backgroundAgentQueueProvider.notifier);
/// await agentQueueRestored(queue);
/// queue.enqueue('uno');
/// queue.enqueue('due'); // both stay
/// ```
BackgroundAgentQueue memAgentQueue({
  BackgroundRunFn? run,
  List<BackgroundTask> seed = const [],
}) {
  var n = 0;
  final queue = BackgroundAgentQueue(
    store: MemTaskStore(seed),
    run: run ?? _completeAtOnce,
    now: () => kBoardNow.add(Duration(microseconds: n++)),
  );
  _restores[queue] = queue.restore();
  return queue;
}

/// Completes once the restore of a [memAgentQueue] has landed, so that a task
/// enqueued afterwards is not overwritten by it. A queue that did not come
/// from [memAgentQueue] has nothing to wait for.
Future<void> agentQueueRestored(BackgroundAgentQueue queue) =>
    _restores[queue] ?? Future<void>.value();

/// A [UsageLedger] in memory: [readAll] hands back the seed and every row
/// appended since, and nothing reaches the disk.
class MemUsageLedger implements UsageLedger {
  final List<UsageRecord> _records;

  MemUsageLedger(List<UsageRecord> seed) : _records = [...seed];

  @override
  Future<void> append(UsageRecord record) async => _records.add(record);

  @override
  Future<List<UsageRecord>> readAll() async => [..._records];
}

// The two classes below are a copy of the private ones in
// system_health_provider_test.dart. Debt: that test should import this one.
class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

/// Settings fixed to [initial]: nothing is read from, or written to, disk.
class FixedSettings extends ExtendedSettingsController {
  FixedSettings(ExtendedAppSettings initial) : super(_NullStorage()) {
    state = initial;
  }
}

final SystemMetrics _metrics = SystemMetrics(
  cpuUsage: 23,
  memoryUsage: 61,
  diskUsage: 48,
  totalMemoryMB: 128000,
  usedMemoryMB: 78000,
  freeMemoryMB: 50000,
  totalDiskGB: 3600,
  usedDiskGB: 1700,
  freeDiskGB: 1900,
  lastUpdate: DateTime(2026, 10, 26, 9, 30),
);

/// An identity service that finds no identity anywhere, so a card reads no
/// project folder for its logo and shows the monogram.
class NoIdentityService extends ProjectIdentityService {
  const NoIdentityService();

  @override
  ProjectIdentity? load(String projectPath) => null;

  @override
  String? corruptReason(String projectPath) => null;
}

/// What a project card or a project button reaches outside the process,
/// replaced: the runner behind the cards' `du` and `git` (it answers with
/// nothing), the check behind «Avvia» (every project can run), the folder
/// check (every folder exists), the file manager (it opens nothing) and the
/// folders' dates ([modified] are the projects modified last). No test that
/// uses it spawns a process or reads a project folder for these.
///
/// It leaves the project list and the project page alone: a test that keeps
/// its own list (a counting scanner) or the real page (it asserts what the
/// page shows) puts this **first** instead of [projectOverrides].
List<Override> projectProcessOverrides({
  List<WorkspaceProject> modified = const [],
}) => [
  projectCommandRunnerProvider.overrideWithValue((_) async => ''),
  projectGitRunnerProvider.overrideWithValue(gitAnswering((_) async => '')),
  projectCanRunCheckProvider.overrideWithValue((_) => true),
  projectDirExistsProvider.overrideWithValue((_) async => true),
  projectFolderOpenerProvider.overrideWithValue((_) {}),
  recentlyModifiedProjectsProvider.overrideWith((ref) async => modified),
];

/// The project list, what the cards and the project buttons reach
/// ([projectProcessOverrides]), the identity behind the cards' logos and the
/// project page, replaced: no test scans the real `$HOME`, reads a real
/// project folder, spawns a process or pushes a project page, every card can
/// run, every folder exists, none has an identity and [modified] are the
/// projects modified last. It goes **first** in every override list that
/// builds the dashboard or a project tile, so a test's own override placed
/// after it wins.
List<Override> projectOverrides({
  List<WorkspaceProject> projects = kFakeProjects,
  List<WorkspaceProject> modified = const [],
}) => [
  workspaceProjectsProvider.overrideWith((ref) async => projects),
  ...projectProcessOverrides(modified: modified),
  projectIdentityServiceProvider.overrideWithValue(const NoIdentityService()),
  projectPageOpenerProvider.overrideWithValue(
    (context, ref, project, {autoRun, openFile}) {},
  ),
];

/// The last-project tile's fixture: rete7, where the agent finished «M9
/// gamepad» last night at 23:40 (the light is off), with arborurbano
/// among the recents.
final LastProject kLastRete7 = LastProject(
  project: kFakeProjects.first,
  activity: ProjectActivity(
    path: '/ws/rete7',
    at: DateTime(2026, 10, 25, 23, 40),
    kind: ActivityKind.agentTask,
    title: 'M9 gamepad',
    taskStatus: TaskStatus.completed,
  ),
  working: false,
  lit: false,
  recents: [kFakeProjects.last],
);

/// The four tile types the board started with. Tests that pin the default
/// board use `boardOverrides(registry: registryOf(kBaseTileIds))`, so the
/// tiles later added to the registry never change them.
const Set<String> kBaseTileIds = {'core', 'projects', 'autonomy', 'recap'};

/// The built-in tile types whose id is in [ids], in registry order.
TileRegistry registryOf(Set<String> ids) => TileRegistry([
  for (final t in builtInTileTypes)
    if (ids.contains(t.id)) t,
]);

/// The real ambient controller with its state imposed and `sendHeard`
/// counted: the public contract stays the real one, the pipeline does not
/// run. (A copy of the one in heard_strip_test.dart.)
class FixedAmbient extends AmbientListeningController {
  int sends = 0;

  FixedAmbient(super.ref, AmbientState initial) {
    state = initial;
  }

  @override
  Future<bool> sendHeard() async {
    sends++;
    return true;
  }
}

/// Everything the board reads from the outside world, replaced: the
/// projects ([projectOverrides] first), the Core's presence and mic level,
/// the ear (off), a day with no agent runs, a queue with no disk, a usage
/// ledger in memory, the clock stopped at [kBoardNow] and recent projects
/// stamped at it. [registry] replaces the tile registry when given; [last]
/// replaces the last project when given, otherwise the real one is derived
/// from these fakes; [modified] are the projects modified last
/// ([projectOverrides]).
List<Override> boardOverrides({
  List<WorkspaceProject> projects = kFakeProjects,
  List<WorkspaceProject> modified = const [],
  JarvisPresence presence = kIdlePresence,
  Stream<double>? level,
  TileRegistry? registry,
  LastProject? last,
}) => [
  ...projectOverrides(projects: projects, modified: modified),
  jarvisPresenceProvider.overrideWithValue(presence),
  ambientLevelProvider.overrideWith((ref) => level ?? Stream.value(0.0)),
  ambientListeningProvider.overrideWith(
    (ref) => FixedAmbient(ref, AmbientState.off),
  ),
  dayRecapProvider.overrideWithValue(
    const DayRecap(
      total: 0,
      passed: 0,
      withConditions: 0,
      blocked: 0,
      failed: 0,
      unclassified: 0,
    ),
  ),
  agentRunsProvider.overrideWithValue(const []),
  backgroundAgentQueueProvider.overrideWith((ref) => memAgentQueue()),
  runClockProvider.overrideWith((ref) => Stream.value(kBoardNow)),
  usageLedgerProvider.overrideWithValue(MemUsageLedger(const [])),
  recentProjectsProvider.overrideWith(
    (ref) => RecentProjectsController(now: () => kBoardNow),
  ),
  if (registry != null) tileRegistryProvider.overrideWithValue(registry),
  if (last != null) lastProjectProvider.overrideWithValue(last),
];

/// Settings with Brainiac off, so the Core is the sphere in its tile: for
/// the tests about that tile, which the Core in overlay hides from the
/// board. A later override of the settings wins.
Override sphereCoreSettings() => extendedSettingsProvider.overrideWith(
  (ref) =>
      FixedSettings(const ExtendedAppSettings(brainiacGuideEnabled: false)),
);

/// Everything the dashboard shell reads from the outside world, replaced:
/// the board ([boardOverrides]), the machine meters, the model probe and the
/// shell's start-up side effects. A test's own override placed after these
/// wins (Riverpod keeps the last override of a provider).
List<Override> dashboardShellOverrides({
  List<WorkspaceProject> projects = kFakeProjects,
  JarvisPresence presence = kIdlePresence,
}) => [
  ...boardOverrides(projects: projects, presence: presence),
  systemMetricsProvider.overrideWith(
    (ref) => SystemMetricsNotifier.withoutPolling(_metrics),
  ),
  gpuMetricsProvider.overrideWith(
    (ref) => GpuMetricsNotifier.withoutPolling(
      GpuMetricsService(drmRoot: '/nonexistent-drm'),
    ),
  ),
  machineHistoryProvider.overrideWith(
    (ref) => MachineHistoryNotifier(
      const MachineHistory(cpu: [20, 30, 23], ram: [60, 61]),
    ),
  ),
  llmAvailabilityProvider.overrideWith((ref) async => true),
  composerGateProvider.overrideWithValue((canCompose: true, canSend: true)),
  // The shell's start-up side effects: an HTTP exporter on :9464, the vault
  // export, the ear (host mic probe), the detached-panel bus, the Craft MCP
  // roots. None of them draws anything on the dashboard.
  metricsExporterProvider.overrideWith((ref) {}),
  vaultSyncStartupProvider.overrideWith((ref) {}),
  ambientListeningSyncProvider.overrideWith((ref) {}),
  agentsPublisherProvider.overrideWith((ref) {}),
  craftMcpRootsSyncProvider.overrideWith((ref) {}),
];

/// A project being made, at its second step of three.
class MakingProject extends ProjectCreationController {
  MakingProject() : super(probe: ToolchainProbe(env: const {})) {
    state = const CreationState(
      phase: CreationPhase.running,
      projectName: 'reel_pane',
      stages: [
        CreationStage('Controllo', StageState.done),
        CreationStage('Cartella', StageState.running),
        CreationStage('File'),
      ],
    );
  }
}
