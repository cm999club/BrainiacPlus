import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_sessions_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_task_record.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_history_store.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/gpu_energy_meter.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_ledger.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_providers.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_presence_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_state.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/autopilot_limits_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// The real chat controller provider, with fakes only at the edges: the
/// model, the agent's model calls, the history file, the ledger and the
/// knowledge graph. Everything between a tap and a model call — panel,
/// dispatch, controller, sessions — is the code that runs in the app.
///
/// Shared by the tests that pin down how a send is routed, so «what reached
/// the model» is measured the same way everywhere.

/// The plain-chat prompt's tell: only the conversation branch says it.
const kNoToolsPrompt = 'TOOLS: you have NONE';

/// The session the incident happened in, and its last-used stamp before.
const kSessionId = 'smv1q3ejh';
const kStaleUpdatedAt = '2026-10-11T19:13:44.422895';

class SeedSettings extends ExtendedSettingsController {
  SeedSettings(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

/// The chat model: records the system prompt of every conversation call.
class FakeChatLlm extends OllamaService {
  final String reply;
  final chatSystems = <String>[];
  final chatUsers = <String>[];

  /// Every conversation call's messages, whole.
  final chatCalls = <List<ChatMessage>>[];

  /// When set, a conversation reply waits for it: the chat is answering.
  Completer<void>? gate;

  /// When set, the availability probe before a reply waits for it: the
  /// moment where a send was accepted but the chat is not yet «loading».
  Completer<void>? probeGate;

  FakeChatLlm({this.reply = 'Per applicare serve la macchina.'});

  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<bool> isAnyBackendAvailable() async {
    final wait = probeGate;
    if (wait != null) await wait.future;
    return true;
  }

  @override
  Stream<String> chatStream(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) async* {
    chatSystems.add(messages.first.content);
    chatUsers.add(messages.lastWhere((m) => m.role == 'user').content);
    chatCalls.add(List.of(messages));
    final wait = gate;
    if (wait != null) await wait.future;
    yield reply;
  }

  @override
  Future<String> chat(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) async {
    chatSystems.add(messages.first.content);
    return reply;
  }
}

/// The history file, in memory: sync futures settle under fake async.
class MemoryChatHistory implements ChatHistoryStore {
  List<AiMessage> saved;
  MemoryChatHistory([List<AiMessage> seed = const []]) : saved = [...seed];

  @override
  Future<List<AiMessage>> load() async => [...saved];
  @override
  Future<void> save(List<AiMessage> messages) async => saved = [...messages];
  @override
  Future<void> clear() async => saved = [];
}

/// A history whose read waits for [gate]: the file is still being read
/// (in the app, behind a closed chat's reserved turn). What it returns is
/// the file as it was when the read was asked, as the real store's queue
/// does: saves asked later land after it.
class HeldChatHistory extends MemoryChatHistory {
  final gate = Completer<void>();
  HeldChatHistory([super.seed]);

  @override
  Future<List<AiMessage>> load() async {
    final asked = [...saved];
    await gate.future;
    return asked;
  }
}

class MemoryLedger implements UsageLedger {
  final rows = <UsageRecord>[];
  @override
  Future<void> append(UsageRecord record) async => rows.add(record);
  @override
  Future<List<UsageRecord>> readAll() async => [...rows];
}

/// A reply that ends the run.
const kDoneReply = 'Fatto.\n```tool\n{"tool":"done","summary":"ok"}\n```';

/// A reply that reads a file and goes on: with a step limit of one, the
/// run stops there and can be continued.
const kReadReply =
    'Leggo.\n```tool\n{"tool":"read_file","path":"lib/main.dart"}\n```';

/// A reply that writes `lib/probe.dart` in the project and goes on.
const kWriteReply =
    'Scrivo.\n```tool\n{"tool":"write_file","path":"lib/probe.dart",'
    '"content":"class Probe {}\\n"}\n```';

/// A reply that schedules a nightly task and goes on: what reaches
/// [RecordingAgent.scheduleWriter].
const kScheduleReply =
    'Pianifico.\n```tool\n{"tool":"schedule","name":"Pulizia",'
    '"instruction":"Cancella la cartella build.","when":"0 3 * * *"}\n```';

/// The agent's model: every call is recorded, and the run ends at once —
/// unless [script] says otherwise, or [hold] keeps the call waiting.
class RecordingAgent {
  final calls = <List<AgentTurn>>[];
  final Directory workspace;
  RecordingAgent(this.workspace);

  /// Replies by call number; past the end, [kDoneReply].
  List<String> script = const [];

  /// When set, every call waits for it — or for the run to be stopped.
  Completer<void>? hold;

  /// Set when a held call was aborted by the run's signal.
  bool aborted = false;

  /// Step limit of the runners built from now on.
  int maxIterations = 12;

  /// Where the `schedule` tool of the runners built from now on saves, as
  /// the chat's writer does; null = no writer, the tool refuses.
  ScheduleWriter? scheduleWriter;

  /// How many runners were built, and which one served each call: a
  /// runner is rebuilt when the mode, the project or the client changes.
  int built = 0;
  final callRunners = <int>[];

  AgenticRunner runner({bool planMode = false}) {
    final serial = ++built;
    return _runner(serial, planMode);
  }

  AgenticRunner _runner(int serial, bool planMode) => AgenticRunner(
    planMode: planMode,
    maxIterations: maxIterations,
    chat: (turns, {signal}) async {
      calls.add(List.of(turns));
      callRunners.add(serial);
      final i = calls.length - 1;
      final wait = hold;
      if (wait != null) {
        final done = Completer<void>();
        signal?.attachAbort(() {
          aborted = true;
          if (!done.isCompleted) done.completeError(const AgentRunCancelled());
        });
        unawaited(
          wait.future.then((_) {
            if (!done.isCompleted) done.complete();
          }),
        );
        await done.future;
      }
      return AgentChatReply(i < script.length ? script[i] : kDoneReply);
    },
    executor: AgentToolExecutor(
      workspaceRoot: workspace.path,
      readOnly: planMode,
      runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
      scheduleWriter: scheduleWriter,
    ),
  );

  /// Everything the agent was told, flattened: for «did it see X».
  String get transcript =>
      calls.expand((c) => c).map((t) => t.content).join('\n');
}

AiMessage seedMessage(
  String id,
  String role,
  String content, {
  String? agentId,
  String? intent,
  bool isError = false,
}) => AiMessage(
  id: id,
  role: role,
  content: content,
  timestamp: DateTime(2026, 10, 11, 19, 13),
  agentId: agentId,
  intent: intent,
  isError: isError,
);

/// The build error the user pasted at 19:11:42.
const kBuildLog = 'lib/game/game_screen.dart:12: Error: Undefined name Ball.';

/// The rete7 transcript as the restarted app found it: a build-log task
/// closed with the chat, then a typed «continua» whose run stopped.
List<AiMessage> stoppedTaskTranscript() => [
  seedMessage('system', 'assistant', 'In ascolto su **rete7**.'),
  seedMessage('u1', 'user', kBuildLog),
  seedMessage(
    'a1',
    'assistant',
    '✓ legge lib/game/game_screen.dart',
    agentId: 'action',
    intent: 'action',
  ),
  seedMessage(
    'a2',
    'assistant',
    '⏹ **Compito fermato:** la chat è stata chiusa mentre lavorava.',
    agentId: 'coordinator',
    intent: 'action',
  ),
  seedMessage('u2', 'user', 'continua'),
  seedMessage(
    'a3',
    'assistant',
    '⚠️ **Il motore AI non ha risposto** (connessione rifiutata) al passo 1. '
        'Il lavoro fatto finora è conservato.',
    agentId: 'coordinator',
    intent: 'action',
  ),
];

/// The same transcript after the bug: ↻ answered «continua» as a plain
/// conversation that sent the user to a mode they were already in.
List<AiMessage> chatAnsweredTranscript() => [
  ...stoppedTaskTranscript().take(4),
  seedMessage('u3', 'user', 'continua'),
  seedMessage(
    'a4',
    'assistant',
    'Per applicare serve la macchina: passa ad Agent mode.',
    agentId: 'ai_assistant',
    intent: 'unknown',
  ),
];

/// The build-log task stopped, a «continua» took it up, and that run
/// finished. [record]: its report carries a task record (saved after
/// records existed), whose request is the build log.
List<AiMessage> continuedThenFinishedTranscript({bool record = false}) {
  const done = '✅ **Fatto:** modificato lib/game/game_screen.dart';
  return [
    ...stoppedTaskTranscript().take(4),
    seedMessage('u2', 'user', 'continua'),
    record
        ? AiMessage(
            id: 'a3',
            role: 'assistant',
            content: done,
            timestamp: DateTime(2026, 10, 11, 19, 13),
            agentId: 'coordinator',
            intent: 'action',
            task: const AgentTaskRecord(request: kBuildLog, digest: 'Done.'),
          )
        : seedMessage(
            'a3',
            'assistant',
            done,
            agentId: 'coordinator',
            intent: 'action',
          ),
  ];
}

class ChatHarness {
  final Directory root;
  final String project;
  final FakeChatLlm llm;

  /// One history per (scope, session), as the files are in the app: a
  /// change of either swaps the store and rebuilds the chat.
  final Map<String, MemoryChatHistory> stores;
  final RecordingAgent agent;
  final ProviderContainer container;

  ChatHarness._(
    this.root,
    this.project,
    this.llm,
    this.stores,
    this.agent,
    this.container,
  );

  /// The incident session's history.
  MemoryChatHistory get history => stores['$project|$kSessionId']!;

  /// The incident session's history FILE, when [realFiles] was asked.
  File get historyFile => File(
    '${root.path}/support/'
    '${chatHistoryFileName(project, sessionId: kSessionId)}',
  );

  /// What the incident session's history file holds now ('' if none).
  String get saved =>
      historyFile.existsSync() ? historyFile.readAsStringSync() : '';

  /// A project chat on session [kSessionId], last used at
  /// [kStaleUpdatedAt], holding [seed].
  ///
  /// [realFiles]: histories are JSON files under [root], as in the app —
  /// a second harness on the same [root] is the app after a restart.
  factory ChatHarness.create({
    List<AiMessage> seed = const [],
    AgentMode mode = AgentMode.agent,
    List<Override> extra = const [],
    Directory? root,
    bool realFiles = false,
    bool newClientPerSettings = false,
  }) {
    final reuse = root != null;
    root ??= Directory.systemTemp.createTempSync('chat_send');
    final project = Directory('${root.path}/rete7')..createSync();
    File('${project.path}/pubspec.yaml').writeAsStringSync('name: rete7\n');
    final support = Directory('${root.path}/support')..createSync();
    final checkpoints = Directory('${root.path}/checkpoints');
    if (!reuse) {
      File(
        '${support.path}/${chatSessionsIndexFileName(project.path)}',
      ).writeAsStringSync(
        jsonEncode({
          'activeId': kSessionId,
          'sessions': [
            {
              'id': kSessionId,
              'title': 'perchè ti sei fermato ?',
              'createdAt': '2026-10-10T03:35:57.533764',
              'updatedAt': kStaleUpdatedAt,
            },
          ],
        }),
      );
    }
    File historyFor(String? scope, String session) => File(
      '${support.path}/${chatHistoryFileName(scope, sessionId: session)}',
    );
    if (realFiles && seed.isNotEmpty) {
      historyFor(
        project.path,
        kSessionId,
      ).writeAsStringSync(jsonEncode([for (final m in seed) m.toJson()]));
    }
    final llm = FakeChatLlm();
    final stores = {'${project.path}|$kSessionId': MemoryChatHistory(seed)};
    final agent = RecordingAgent(project);
    final container = ProviderContainer(
      overrides: [
        extendedSettingsProvider.overrideWith(
          (ref) =>
              SeedSettings(const ExtendedAppSettings(aiBackendPreset: 'ds4')),
        ),
        // As in the app when asked: a NEW client whenever the fields it is
        // built from change (Settings → AI).
        llmClientForAgentProvider.overrideWith((ref, id) {
          if (!newClientPerSettings) return llm;
          ref.watch(
            extendedSettingsProvider.select(
              (s) => (s.aiBackendPreset, s.aiFailoverEnabled),
            ),
          );
          return FakeChatLlm();
        }),
        llmAvailabilityProvider.overrideWith((ref) async => true),
        llmAvailabilityRefreshProvider.overrideWithValue(
          const Duration(days: 1),
        ),
        backendStatusProvider.overrideWith(
          (ref) async => (primary: true, fallback: true),
        ),
        activeBackendUrlProvider.overrideWith((ref) => null),
        // The same dependencies as the app's runner: client, project, mode.
        agentRunnerProvider.overrideWith((ref) {
          ref.watch(ollamaServiceProvider);
          ref.watch(activeProjectProvider);
          return agent.runner(
            planMode: ref.watch(agentModeProvider) == AgentMode.plan,
          );
        }),
        chatHistoryStoreProvider.overrideWith((ref) {
          final scope = ref.watch(activeProjectProvider);
          final session = ref.watch(activeChatSessionIdProvider);
          if (realFiles) {
            return JsonFileChatHistoryStore(
              () async => historyFor(scope, session),
            );
          }
          return stores.putIfAbsent(
            '$scope|$session',
            () => MemoryChatHistory(),
          );
        }),
        chatSessionsDirProvider.overrideWithValue(() async => support),
        // Undo records next to the histories, not in the user's home.
        agentCheckpointRootProvider.overrideWithValue(() => checkpoints),
        activeProjectProvider.overrideWith((ref) => project.path),
        agentModeProvider.overrideWith((ref) => mode),
        autopilotLimitsProvider.overrideWithValue(
          const AutopilotLimits(enabled: false),
        ),
        knowledgeGraphProvider.overrideWith(
          (ref) => KnowledgeGraphController(),
        ),
        usageLedgerProvider.overrideWithValue(MemoryLedger()),
        gpuEnergyMeterProvider.overrideWithValue(
          GpuEnergyMeter(readWatts: () async => null),
        ),
        jarvisPresenceProvider.overrideWithValue(
          const JarvisPresence(
            mood: JarvisMood.idle,
            line: 'In ascolto',
            queued: 0,
            running: 0,
          ),
        ),
        ...extra,
      ],
    );
    return ChatHarness._(root, project.path, llm, stores, agent, container);
  }

  AiChatController get chat =>
      container.read(aiChatControllerProvider.notifier);
  List<AiMessage> get messages =>
      container.read(aiChatControllerProvider).messages;

  /// The session's last-used stamp, as the index holds it now.
  String? get sessionUpdatedAt => container
      .read(chatSessionsProvider(project))
      .sessions
      .firstWhere((s) => s.id == kSessionId)
      .updatedAt
      ?.toIso8601String();

  /// Waits for the controller's restore and the sessions index to load.
  Future<void> ready() async {
    chat;
    await container.read(chatSessionsProvider(project).notifier).ready;
    await settle();
    // The chat of the loaded session, done reading its history.
    await chat.restored;
  }

  /// Lets every microtask-only future run out.
  Future<void> settle([int turns = 20]) async {
    for (var i = 0; i < turns; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// True when some conversation call sent the user to Agent mode.
  bool get anyChatToldToSwitch =>
      llm.chatSystems.any((s) => s.contains('switch to Agent mode'));

  /// Waits, in real time, until [done] holds: real file IO does not
  /// settle on microtasks alone.
  Future<void> until(bool Function() done, {int tries = 100}) async {
    for (var i = 0; i < tries && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  /// [keepFiles]: the app closes, its files stay for the next harness.
  void dispose({bool keepFiles = false}) {
    container.dispose();
    if (!keepFiles && root.existsSync()) root.deleteSync(recursive: true);
  }
}

/// The project chat panel, as a project page shows it, over a harness.
Future<ChatHarness> pumpChatPanel(
  WidgetTester tester,
  List<AiMessage> seed, {
  AgentMode mode = AgentMode.agent,
}) async {
  // Tall enough that the last bubble's actions sit above the composer.
  tester.view.physicalSize = const Size(1000, 1800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final h = ChatHarness.create(seed: seed, mode: mode);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: h.container,
      child: const MaterialApp(
        home: Scaffold(body: AiChatPanel(lockScope: true)),
      ),
    ),
  );
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  return h;
}

/// Taps [button] and lets the send it starts run to its end.
Future<void> tapAndRun(WidgetTester tester, Finder button) async {
  await tester.ensureVisible(button);
  await tester.tap(button);
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Drops the panel and the harness: one-shot timers expire in fake time,
/// and the container goes INSIDE the test body, before the binding checks
/// for pending timers.
Future<void> tearDownPanel(WidgetTester tester, ChatHarness h) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(minutes: 3));
  h.dispose();
}
