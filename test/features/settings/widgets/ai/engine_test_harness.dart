// One page for a part of the engine deck (the lifecycle buttons, the model
// menus, the engine cards, «Modelli di Ollama»): every engine, door and
// machine fact it can read, faked. No ds4ctl, qwenctl, systemctl,
// journalctl or pkexec runs, no /proc is read and no socket opens.
//
// Vary what the page sees through the named parameters, never through
// `extra` for a provider pumpEnginePart overrides: Riverpod asserts on a
// provider overridden twice. A provider it leaves alone
// (ollamaInventoryProvider, ollamaServiceFactoryProvider,
// localAiInstallerProvider) may come through `extra`.
import 'package:brainiac_plus/core/model_catalog/figures.dart';
import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/providers/inference_activity_provider.dart';
import 'package:brainiac_plus/core/services/close_reminder.dart';
import 'package:brainiac_plus/core/services/ds4_binary_info.dart';
import 'package:brainiac_plus/core/services/ds4_control_service.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/local_server_control.dart';
import 'package:brainiac_plus/core/services/model_suggestions_service.dart';
import 'package:brainiac_plus/core/services/ollama_admin.dart';
import 'package:brainiac_plus/core/services/ollama_pull.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/ollama_service_control.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_models_provider.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_providers.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/providers/local_server_providers.dart';
import 'package:brainiac_plus/features/settings/providers/ollama_inventory_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../support/engine_control_fakes.dart';
import '../../images_fakes.dart';
import '../../settings_screen_fakes.dart';

/// No script ever runs: every call answers «exit 0», empty.
class _NoProcess implements ProcessRunner {
  const _NoProcess();

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async => const ProcessRunResult(exitCode: 0, stdout: '', stderr: '');
}

/// A queue with nothing in it and nothing kept on disk.
class _NoTasks implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

/// The DS4 build as the engine card finds it by default: on disk, and the
/// running server is that binary.
final _ds4BinaryRunning = Ds4BinaryInfo(
  path: '/home/tester/ai/ds4/ds4-server',
  exists: true,
  sizeBytes: 9 * 1024 * 1024,
  modified: DateTime(2026, 7, 14),
  running: true,
  runningReplaced: false,
);

/// Pumps [child] alone on a page, as a part of the Motore tab sees the
/// world:
///
/// - the settings are [settings], and nothing is read from or written to
///   disk;
/// - the engines answer as [live] says, or as [liveNow] says at each round
///   when given (a test flips it, then invalidates `enginesLiveProvider`);
///   no round comes by itself;
/// - every start, stop and restart reaches [control] (DS4 and Qwen),
///   [ollama] (the service) and [processes], through
///   [engineControlOverrides]; [probe] answers a restart's settle wait;
///   Ollama's unit is [unit] (null: never answered);
/// - [work] is the work on each engine, [allWork] everything going on;
///   with [chatTasks], the work on each engine is read as the app reads it
///   (an empty queue, no open call, [chatTasks] chat tasks under way), not
///   from [work];
/// - Ollama lists [ollamaModels] (null: it does not answer), and the
///   server at an address lists what [serverModels] says (nothing by
///   default); the shop offers [recommended] and [allRated];
/// - DS4 has [ds4Disk] in its `gguf/` folder, holds [ds4Loaded], runs
///   [ds4Binary] (by default: running, not replaced) whose build loads the
///   families [ds4Archs] (null: not known), and logged [ds4Errors]; Qwen
///   holds [qwenLoaded];
/// - with [scripts] false, ds4ctl and qwenctl are not there: not in the
///   services, and not in the default [FakeEngineControl];
/// - pulls go to [pullClient], and every disk has [diskFree] bytes free.
///
/// The page is the app's dark (or, [dark] false, light) theme, [size]
/// large, with [child] in a scrolling column padded by 24. The harness
/// builds its own container, disposed at the end of the test, and returns
/// it. A test may pump `UncontrolledProviderScope(container: c, child: …)`
/// itself, to close the page and open it again in the same container.
Future<ProviderContainer> pumpEnginePart(
  WidgetTester t,
  Widget child, {
  ExtendedAppSettings settings = const ExtendedAppSettings(),
  EngineLive live = const EngineLive(
    up: {
      LocalAiBackend.ollama: false,
      LocalAiBackend.ds4: false,
      LocalAiBackend.llamacpp: false,
    },
  ),
  EngineLive Function()? liveNow,
  FakeEngineControl? control,
  FakeOllamaServiceControl? ollama,
  FakeEngineProcesses? processes,
  EngineProbe? probe,
  OllamaUnit? unit = OllamaUnit.present,
  Map<LocalAiBackend, List<RunningWorkItem>> work = const {},
  int? chatTasks,
  List<RunningWorkItem> allWork = const [],
  List<OllamaInstalledModel>? ollamaModels = const [],
  List<Ds4DiskModel> ds4Disk = const [],
  ({String id, String? name})? ds4Loaded,
  String? qwenLoaded,
  Ds4BinaryInfo? ds4Binary,
  Set<String>? ds4Archs,
  List<String> ds4Errors = const [],
  bool scripts = true,
  Future<List<OllamaModel>> Function(String url)? serverModels,
  List<OllamaModelInfo> recommended = const [],
  List<OllamaModelInfo> allRated = const [],
  OllamaPullClient? pullClient,
  int diskFree = 1870 * gib,
  List<Override> extra = const [],
  Size size = const Size(1280, 1600),
  bool dark = true,
}) async {
  SharedPreferences.setMockInitialValues({});
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);

  bool scriptThere(String path) =>
      scripts && (path.endsWith('/ds4ctl') || path.endsWith('/qwenctl'));

  final container = ProviderContainer(
    overrides: [
      extendedSettingsProvider.overrideWith((ref) => SeededSettings(settings)),
      enginesLiveProvider.overrideWith((ref) async => liveNow?.call() ?? live),
      enginesLiveRefreshProvider.overrideWithValue(null),
      // The machine's figures are never read: on Windows that starts a tool
      // whose timer would outlive the test.
      systemMetricsProvider.overrideWith(
        (ref) => SystemMetricsNotifier.withoutPolling(SystemMetrics.initial()),
      ),
      // The chat's own probe agrees with [live], and opens no socket.
      backendStatusProvider.overrideWith((ref) async {
        final inUse = LocalAiPresets.parse(
          ref.watch(extendedSettingsProvider).aiBackendPreset,
        );
        return (primary: (liveNow?.call() ?? live).isUp(inUse), fallback: null);
      }),
      ...engineControlOverrides(
        control: control ?? (FakeEngineControl()..controllable = scripts),
        probe:
            probe ??
            (qwenLoaded == null
                ? null
                : EngineProbe(
                    getJson: (u) async => u.path == '/props'
                        ? <String, Object?>{'model_path': qwenLoaded}
                        : null,
                  )),
        ollama: ollama,
        processes: processes,
        unit: unit,
      ),
      if (chatTasks == null)
        engineRunningWorkProvider.overrideWithValue((e) => work[e] ?? const [])
      else ...[
        backgroundAgentQueueProvider.overrideWith(
          (ref) => BackgroundAgentQueue(
            store: _NoTasks(),
            // The empty queue never starts a task.
            run:
                (
                  task, {
                  required onStep,
                  required shouldContinue,
                  required signal,
                  required onTeamProgress,
                }) async => const AgentRunResult(
                  steps: [],
                  completed: true,
                  iterations: 0,
                ),
          ),
        ),
        inferenceActivityProvider.overrideWithValue(InferenceActivity()),
        chatTasksInFlightProvider.overrideWith((ref) => chatTasks),
      ],
      allRunningWorkProvider.overrideWithValue(() => allWork),
      ollamaAdminProvider.overrideWithValue(
        fakeOllamaAdmin(models: ollamaModels),
      ),
      ollamaInventoryRefreshProvider.overrideWithValue(null),
      ds4ControlServiceProvider.overrideWithValue(
        Ds4ControlService(
          runner: const _NoProcess(),
          home: '/home/tester',
          isLinux: true,
          pathExists: scriptThere,
          // No socket: DS4's own probes answer nothing.
          probeModels: () async => null,
          gpuHolder: () async => null,
          modelsJson: () async => null,
        ),
      ),
      localServerControlProvider.overrideWithValue(
        LocalServerControl(
          runner: const _NoProcess(),
          home: '/home/tester',
          isLinux: true,
          pathExists: scriptThere,
        ),
      ),
      ds4DiskModelsProvider.overrideWith((ref) async => ds4Disk),
      ds4LoadedModelProvider.overrideWith((ref) async => ds4Loaded),
      qwenLoadedModelProvider.overrideWith((ref) async => qwenLoaded),
      ds4BuildArchsProvider.overrideWith((ref) async => ds4Archs),
      ds4BinaryInfoProvider.overrideWithValue(ds4Binary ?? _ds4BinaryRunning),
      ds4RecentErrorsProvider.overrideWith((ref) async => ds4Errors),
      ollamaAvailableModelsProvider.overrideWith(
        (ref, url) =>
            serverModels?.call(url) ?? Future.value(const <OllamaModel>[]),
      ),
      recommendedModelsProvider.overrideWith((ref) async => recommended),
      allRatedModelsProvider.overrideWith((ref) async => allRated),
      ...imagesFakes(pullClient: pullClient, diskFree: diskFree),
      // The image engine: no docker process, no ComfyUI.
      ...imageFakes(),
      ...extra,
    ],
  );
  addTearDown(container.dispose);

  await t.pumpWidget(
    UncontrolledProviderScope(
      // A page of its own at every call: nothing of the last pump's tree
      // (its container, an open dialog) carries over.
      key: ObjectKey(container),
      container: container,
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        home: Scaffold(
          body: SingleChildScrollView(
            child: Padding(padding: const EdgeInsets.all(24), child: child),
          ),
        ),
      ),
    ),
  );
  await t.pump();
  await t.pump();
  return container;
}
