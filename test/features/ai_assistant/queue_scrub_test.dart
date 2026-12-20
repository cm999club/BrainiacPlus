// Every queued prompt is stored scrubbed, and the team planner reads it
// through the same filter: the dashboard tile, automations and «Riprova» all
// enqueue raw text (review gw2, scrub-1).
import 'dart:io';

import 'package:brainiac_plus/core/gateway/gateway_client.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/services/bookkeeping_io.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_engine_store.dart';
import 'package:brainiac_plus/core/services/notification_service.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/suspended_run_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/team_orchestrator.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/settings/providers/autopilot_limits_provider.dart';
import 'package:brainiac_plus/features/settings/providers/cloud_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/decision_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _age = 'AGE-SECRET-KEY-1${'QPZRY9X8GF2TVDW0S3JN54KHCE6MUA7L' * 2}'
    .substring(0, 74);
const _cloud = 'sk-ant-api03-ZZZZZZZZZZZZZZZZZZZZprobe';
// A real-looking `.env` value that matches no known key form: only the
// project's `.env` rule (entry points) can hide it.
const _envOnly = 'Xk9mQ2vLp7RtZ4nBw8YcD3fGh6JsA1uE5oVx0iMa';

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

class _Silent implements SystemNotifier {
  @override
  Future<void> init() async {}
  @override
  Future<void> show({required String title, required String body}) async {}
}

/// Records every agent-transport call (planner, runner, synthesis).
class _Recorder extends OllamaService {
  final calls = <List<ChatMessage>>[];
  @override
  Future<bool> isAnyBackendAvailable() async => true;
  @override
  Future<String> chat(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) async {
    calls.add(List.of(messages));
    return 'Fatto.';
  }

  @override
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) async {
    calls.add(List.of(messages));
    return 'Fatto, niente da cambiare.';
  }
}

String _text(ChatMessage m) => m.toJson().toString();

void main() {
  late String? Function() previousHome;
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory base;
  late Directory home;
  late Directory proj;
  late String token;
  late String prompt;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    base = Directory.systemTemp.createTempSync('queue_scrub');
    home = Directory('${base.path}/home')..createSync();
    proj = Directory('${base.path}/proj')..createSync();
    File('${proj.path}/pubspec.yaml').writeAsStringSync('name: p\n');
    File('${proj.path}/.env').writeAsStringSync(
      'ANTHROPIC_API_KEY=$_cloud\nOPENAI_API_KEY=$_envOnly\n',
    );
    previousHome = appHomeDir;
    appHomeDir = () => home.path;
    token = newGatewayToken();
    prompt =
        'Configura il deploy del progetto e poi scrivi i test.\n'
        'La chiave age e $_age, il token del gateway e $token.\n'
        'ANTHROPIC_API_KEY=$_cloud\n'
        'Il valore del .env e $_envOnly.';
  });
  tearDown(() {
    appHomeDir = previousHome;
    base.deleteSync(recursive: true);
  });

  Future<(ProviderContainer, _Recorder)> boot() async {
    final rec = _Recorder();
    final container = ProviderContainer(
      overrides: [
        riskCheckProvider.overrideWith(
          (ref, _) =>
              (_) async => null,
        ),
        backgroundTaskStoreProvider.overrideWithValue(_MemStore()),
        ollamaServiceProvider.overrideWithValue(rec),
        llmClientForAgentProvider.overrideWith((ref, agentId) => rec),
        systemNotifierProvider.overrideWithValue(_Silent()),
        knowledgeGraphProvider.overrideWith(
          (ref) => KnowledgeGraphController(),
        ),
        autopilotLimitsProvider.overrideWithValue(
          const AutopilotLimits(enabled: false),
        ),
        cloudEngineStoreProvider.overrideWithValue(
          CloudEngineStore(home: home.path),
        ),
        suspendedRunStoreProvider.overrideWithValue(
          JsonFileSuspendedRunStore.resolved(
            () async => Directory('${base.path}/runs'),
          ),
        ),
        backgroundCheckpointRootProvider.overrideWithValue(
          () => Directory('${base.path}/ckpt'),
        ),
      ],
    );
    addTearDown(container.dispose);
    for (var i = 0; i < 8; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    return (container, rec);
  }

  Future<void> settle(ProviderContainer c, _Recorder rec, String id) async {
    final clock = Stopwatch()..start();
    while (c
            .read(backgroundAgentQueueProvider)
            .tasks
            .firstWhere((t) => t.id == id)
            .isActive ||
        rec.calls.isEmpty) {
      if (clock.elapsed > const Duration(seconds: 20)) fail('no settle');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  void expectClean(String text) {
    expect(text, isNot(contains(_age)));
    expect(text, isNot(contains(token)));
    expect(text, isNot(contains(_cloud)));
    expect(text, isNot(contains(_envOnly)));
  }

  void expectAllClean(ProviderContainer c, _Recorder rec) {
    expect(rec.calls.length, greaterThanOrEqualTo(2));
    expect(
      rec.calls.first.map(_text).join(),
      contains('task planner'),
      reason: 'the planner is the first call',
    );
    for (final call in rec.calls) {
      expectClean(call.map(_text).join('\n'));
    }
    for (final t in c.read(backgroundAgentQueueProvider).tasks) {
      expectClean(t.prompt);
    }
  }

  test('a queued prompt reaches neither the planner nor the run, and the '
      'stored task is clean', () async {
    final (c, rec) = await boot();
    final id = c
        .read(backgroundAgentQueueProvider.notifier)
        .enqueue(prompt, projectPath: proj.path, planMode: true);
    await settle(c, rec, id);
    expectAllClean(c, rec);
  });

  test('an automation dispatch gives the same result', () async {
    final (c, rec) = await boot();
    final id = await dispatchAutomationToAgent(
      c.read(backgroundAgentQueueProvider.notifier),
      prompt,
      projectPath: proj.path,
    );
    await settle(c, rec, id);
    expectAllClean(c, rec);
  });

  test('a run saved with a secret in its conversation does not send it '
      'again', () async {
    final seen = <List<AgentTurn>>[];
    final runner = AgenticRunner(
      chat: (conv, {signal}) async {
        seen.add(List.of(conv));
        return const AgentChatReply(
          '```tool\n{"tool":"done","summary":"ok"}\n```',
        );
      },
      executor: AgentToolExecutor(
        workspaceRoot: proj.path,
        runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
      ),
    );
    await runner.run(
      '',
      resume: SuspendedRun(
        conversation: [
          AgentTurn('system', 'S $_age $_envOnly'),
          AgentTurn('user', 'TASK $token ANTHROPIC_API_KEY=$_cloud $_envOnly'),
          const AgentTurn('assistant', '```tool\n{"tool":"list_dir"}\n```'),
          AgentTurn('user', 'Tool results:\nchiave $_cloud'),
        ],
        request: 1,
      ),
    );
    expect(seen, isNotEmpty);
    for (final conv in seen) {
      expectClean(conv.map((t) => t.content).join('\n'));
    }
  });

  test('a task saved raw before the fix: the planner reads it scrubbed, the '
      'project .env value included', () async {
    final planned = <String>[];
    final worked = <String>[];
    final registry = AgentRegistry();
    final orchestrator = TeamOrchestrator(
      planner: TeamPlanner(
        chat: (conv, {signal}) async {
          planned.add(conv.map((t) => t.content).join('\n'));
          return const AgentChatReply('{"mode":"single"}');
        },
        registry: registry,
      ),
      registry: registry,
      buildRunner: (persona, agentId) => AgenticRunner(
        chat: (conv, {signal}) async {
          worked.add(conv.map((t) => t.content).join('\n'));
          return const AgentChatReply(
            '```tool\n{"tool":"done","summary":"ok"}\n```',
          );
        },
        executor: AgentToolExecutor(
          workspaceRoot: proj.path,
          runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
        ),
      ),
    );
    await orchestrator.execute(
      BackgroundTask(
        id: 'bgtask:raw',
        prompt: prompt,
        projectPath: proj.path,
        planMode: false,
        status: TaskStatus.running,
        createdAt: DateTime.utc(2026, 11, 24),
      ),
      onStep: (_) {},
      shouldContinue: () => true,
      signal: CancellationSignal(),
      onTeamProgress: (_) {},
    );
    expect(planned, isNotEmpty);
    for (final t in [...planned, ...worked]) {
      expectClean(t);
    }
  });
}
