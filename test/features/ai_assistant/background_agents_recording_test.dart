import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:brainiac_plus/core/services/notification_service.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:brainiac_plus/features/settings/providers/decision_engine_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/settings/providers/autopilot_limits_provider.dart';

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

/// No backend reachable: every queued run fails fast without touching the
/// network, which is exactly the terminal state this test wants recorded.
class _DeadOllama extends OllamaService {
  @override
  Future<bool> isAnyBackendAvailable() async => false;
}

/// Available backend replying plain prose: the run ends after one step with
/// no tool calls, exercising the queue → orchestrator → runner delegation
/// end-to-end without a network.
class _EchoOllama extends OllamaService {
  @override
  Future<bool> isAnyBackendAvailable() async => true;
  @override
  Future<String> chat(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) async => 'All good, nothing to change.';

  // The agent transport calls the streamed-collected variant. It now offers
  // native tool schemas; this fake ignores them and answers in prose, which
  // is exactly the no-native-tool-calling path.
  @override
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) async => 'All good, nothing to change.';
}

/// Answers like [_EchoOllama] and records the inference scope every agent
/// call found itself in: a queued task's calls belong to a background scope.
class _ScopedEcho extends _EchoOllama {
  final kinds = <ScopeKind?>[];

  @override
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) {
    kinds.add(InferenceScope.current?.kind);
    return super.chatCollected(
      messages,
      params: params,
      cancelToken: cancelToken,
      tools: tools,
    );
  }
}

/// Asks for a package install on every call: refused in an unattended run,
/// so the autopilot stops to ask.
class _InstallingOllama extends _EchoOllama {
  @override
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) async =>
      '```tool\n{"tool":"package","action":"install","name":"htop"}\n```';
}

class _SilentNotifier implements SystemNotifier {
  @override
  Future<void> init() async {}
  @override
  Future<void> show({required String title, required String body}) async {}
}

/// Yields to the event loop a few times so the (un-awaited) worker can advance.
Future<void> pump([int times = 8]) async {
  for (var i = 0; i < times; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// Yields to the event loop until the single task of [container] has
/// stopped running and its run [id] is in the knowledge graph. The worker is
/// un-awaited and needs more turns of the loop when the machine is busy, so
/// a fixed number of turns flaked under a loaded full suite; the clock
/// bound keeps a real hang from waiting forever.
Future<void> settleRun(
  ProviderContainer container,
  String id, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  bool settled() =>
      !container.read(backgroundAgentQueueProvider).tasks.single.isActive &&
      container.read(knowledgeGraphProvider).nodeById(id) != null;
  final clock = Stopwatch()..start();
  while (!settled()) {
    if (clock.elapsed > timeout) {
      fail('the background run $id did not settle within $timeout');
    }
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  // The queue reads the profiles of the model parameters from the settings
  // store: a binding and an empty one.
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a failed background task lands in the knowledge graph as a '
      'meta-only failed run', () async {
    final container = ProviderContainer(
      overrides: [
        // No real decision engine from a test: Rizzo may be up here.
        riskCheckProvider.overrideWith(
          (ref, _) =>
              (_) async => null,
        ),
        backgroundTaskStoreProvider.overrideWithValue(_MemStore()),
        ollamaServiceProvider.overrideWithValue(_DeadOllama()),
        systemNotifierProvider.overrideWithValue(_SilentNotifier()),
        knowledgeGraphProvider.overrideWith(
          (ref) => KnowledgeGraphController(),
        ),
        // Autopilot off: a dead engine fails at once, as before. Switched
        // on, it is waited for (the driver's tests cover that).
        autopilotLimitsProvider.overrideWithValue(
          const AutopilotLimits(enabled: false),
        ),
      ],
    );
    addTearDown(container.dispose);

    final queue = container.read(backgroundAgentQueueProvider.notifier);
    // Let the provider's fire-and-forget restore() settle before enqueuing,
    // as it does in the app (restore runs at startup, enqueues come later).
    await pump();
    final id = queue.enqueue('do a background thing');
    await settleRun(container, id);

    expect(
      container.read(backgroundAgentQueueProvider).tasks.single.status,
      TaskStatus.failed,
    );

    final graph = container.read(knowledgeGraphProvider);
    final node = graph.nodeById(id);
    expect(node, isNotNull, reason: 'a failed run must still be recorded');
    expect(node!.type, NodeType.task);
    expect(node.props['outcome'], 'failed');
    expect(node.props['source'], 'background');
    expect(node.props['summary'], contains('not available'));
    expect(graph.neighbors(id), isEmpty, reason: 'meta-only: no artifacts');
  });

  test('a simple prompt runs single-mode through the orchestrator and is '
      'recorded as a completed background run', () async {
    final container = ProviderContainer(
      overrides: [
        // No real decision engine from a test: Rizzo may be up here.
        riskCheckProvider.overrideWith(
          (ref, _) =>
              (_) async => null,
        ),
        backgroundTaskStoreProvider.overrideWithValue(_MemStore()),
        ollamaServiceProvider.overrideWithValue(_EchoOllama()),
        // Agent runs resolve their client per persona, so faking the LLM
        // means faking the family — the app-wide provider alone would leave
        // the runners talking to a real endpoint.
        llmClientForAgentProvider.overrideWith((ref, agentId) => _EchoOllama()),
        systemNotifierProvider.overrideWithValue(_SilentNotifier()),
        knowledgeGraphProvider.overrideWith(
          (ref) => KnowledgeGraphController(),
        ),
        autopilotLimitsProvider.overrideWithValue(const AutopilotLimits()),
      ],
    );
    addTearDown(container.dispose);

    final queue = container.read(backgroundAgentQueueProvider.notifier);
    await pump();
    // Short single sentence → the prefilter skips the planner entirely.
    final id = queue.enqueue('sistema il bottone');
    await settleRun(container, id);

    final task = container.read(backgroundAgentQueueProvider).tasks.single;
    expect(task.status, TaskStatus.completed);
    expect(task.teamSubtasks, isNull, reason: 'single run — no checklist');

    final node = container.read(knowledgeGraphProvider).nodeById(id);
    expect(node, isNotNull);
    expect(node!.props['outcome'], 'completed');
    expect(node.props['source'], 'background');
  });

  test(
    'every model call of a queued task runs in a background scope',
    () async {
      final echo = _ScopedEcho();
      final container = ProviderContainer(
        overrides: [
          riskCheckProvider.overrideWith(
            (ref, _) =>
                (_) async => null,
          ),
          backgroundTaskStoreProvider.overrideWithValue(_MemStore()),
          ollamaServiceProvider.overrideWithValue(echo),
          llmClientForAgentProvider.overrideWith((ref, agentId) => echo),
          systemNotifierProvider.overrideWithValue(_SilentNotifier()),
          knowledgeGraphProvider.overrideWith(
            (ref) => KnowledgeGraphController(),
          ),
          autopilotLimitsProvider.overrideWithValue(const AutopilotLimits()),
        ],
      );
      addTearDown(container.dispose);

      final queue = container.read(backgroundAgentQueueProvider.notifier);
      await pump();
      final id = queue.enqueue('sistema il bottone');
      await settleRun(container, id);

      expect(
        container.read(backgroundAgentQueueProvider).tasks.single.status,
        TaskStatus.completed,
      );
      expect(echo.kinds, isNotEmpty);
      expect(echo.kinds, everyElement(ScopeKind.background));
    },
  );

  test('a task that stopped to ask is recorded as stopped, not completed, '
      'with its steps', () async {
    final container = ProviderContainer(
      overrides: [
        // No real decision engine from a test: Rizzo may be up here.
        riskCheckProvider.overrideWith(
          (ref, _) =>
              (_) async => null,
        ),
        backgroundTaskStoreProvider.overrideWithValue(_MemStore()),
        ollamaServiceProvider.overrideWithValue(_InstallingOllama()),
        llmClientForAgentProvider.overrideWith(
          (ref, agentId) => _InstallingOllama(),
        ),
        systemNotifierProvider.overrideWithValue(_SilentNotifier()),
        knowledgeGraphProvider.overrideWith(
          (ref) => KnowledgeGraphController(),
        ),
        autopilotLimitsProvider.overrideWithValue(const AutopilotLimits()),
      ],
    );
    addTearDown(container.dispose);

    final queue = container.read(backgroundAgentQueueProvider.notifier);
    await pump();
    final id = queue.enqueue('installa htop');
    await settleRun(container, id);

    final task = container.read(backgroundAgentQueueProvider).tasks.single;
    expect(task.status, TaskStatus.needsInput);
    final node = container.read(knowledgeGraphProvider).nodeById(id);
    expect(node!.props['outcome'], 'stopped');
    expect(
      needsInputLine(task.summary),
      startsWith('Serve te: Mi sono fermato dopo 3 azioni rifiutate'),
    );
    expect(needsInputLine(task.summary), contains(' — eseguilo dalla chat'));
    expect(needsInputLine(task.summary), isNot(contains('**')));
  });
}
