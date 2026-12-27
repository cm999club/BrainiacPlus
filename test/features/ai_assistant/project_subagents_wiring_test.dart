import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_profile.dart'
    show ModelUse;
import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:brainiac_plus/core/services/notification_service.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/code_map_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_features.dart';
import 'package:brainiac_plus/features/ai_assistant/services/team_orchestrator.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/settings/providers/autopilot_limits_provider.dart';
import 'package:brainiac_plus/features/settings/providers/decision_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

// The background queue with a project's own subagents, fakes only at the
// edges (docs/superpowers/specs/2026-10-20-project-subagents-design.md):
// the planner sees the project's team, each subagent's worker gets its
// persona, only its tools, only its folders, its model — and the run's
// Plan mode.

String _call(Map<String, Object?> json) => '```tool\n${jsonEncode(json)}\n```';

class _Call {
  _Call(this.messages, this.tools);
  final List<ChatMessage> messages;
  final List<Map<String, dynamic>>? tools;
  String get system => messages.first.content;
  String get transcript => messages.map((m) => m.content).join('\n');
  int get turns => messages.where((m) => m.role == 'assistant').length;
  Set<String> get toolNames => {
    for (final t in tools ?? const <Map<String, dynamic>>[])
      (t['function'] as Map)['name'] as String,
  };
}

class _Model extends OllamaService {
  _Model(this.reply);
  final String Function(_Call call) reply;
  final calls = <_Call>[];

  @override
  Future<bool> isAnyBackendAvailable() async => true;

  @override
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) async {
    final call = _Call(List.of(messages), tools);
    calls.add(call);
    return reply(call);
  }
}

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

class _SilentNotifier implements SystemNotifier {
  @override
  Future<void> init() async {}
  @override
  Future<void> show({required String title, required String body}) async {}
}

const _gameplay = '''---
name: "Gameplay"
role: "Regole della partita e fisica della palla"
folders: ["lib/game"]
tools: ["read_file", "write_file"]
model: "qwen3.8-27b"
---
Sei il responsabile del gameplay di rete7.
''';

/// The planner's reply: «Palla» to the gameplay subagent, «Docs» to the
/// generalist.
const _plan =
    '{"mode":"team","subtasks":['
    '{"title":"Palla","prompt":"BALL: write the ball physics","agentId":"gameplay"},'
    '{"title":"Docs","prompt":"DOCS: write the docs","agentId":"generalist"}]}';

const _prompt = 'scrivi la fisica della palla\npoi la documentazione';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;
  late String root;
  late Directory checkpoints;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    home = Directory.systemTemp.createTempSync('subagents_wiring');
    root = p.normalize(Directory('${home.path}/rete7').absolute.path);
    Directory(root).createSync();
    checkpoints = Directory('${home.path}/checkpoints')..createSync();
  });
  tearDown(() {
    if (home.existsSync()) home.deleteSync(recursive: true);
  });

  void seedAgents() {
    File('$root/.brainiac/agents/gameplay.md')
      ..createSync(recursive: true)
      ..writeAsStringSync(_gameplay);
    File('$root/.brainiac/agents/ui.md').writeAsStringSync(
      '---\nname: "Interfaccia"\nrole: "HUD"\n---\nFai la HUD.\n',
    );
  }

  /// The model: the planner gets [plan], the gameplay worker writes inside
  /// and outside its folder, everyone else ends at once.
  _Model model({String plan = _plan}) => _Model((call) {
    final s = call.system;
    if (s.startsWith('You are a task planner')) return plan;
    if (s.startsWith('Summarize what a team')) return 'Fatto in squadra.';
    if (call.transcript.contains('BALL:') && call.turns == 0) {
      return '${_call({'tool': 'write_file', 'path': 'lib/game/ball.dart', 'content': 'class Ball {}\n'})}\n'
          '${_call({'tool': 'write_file', 'path': 'lib/ui/hud.dart', 'content': 'class Hud {}\n'})}';
    }
    return _call({'tool': 'done', 'summary': 'fatto'});
  });

  /// The clients a subagent asked for, by model (null: the run's).
  late List<String?> asked;

  ProviderContainer app(_Model llm) {
    asked = [];
    final c = ProviderContainer(
      overrides: [
        riskCheckProvider.overrideWith(
          (ref, _) =>
              (_) async => null,
        ),
        ollamaServiceProvider.overrideWithValue(llm),
        llmClientForAgentProvider.overrideWith((ref, _) => llm),
        projectAgentClientProvider.overrideWith((ref, model) {
          asked.add(model);
          return llm;
        }),
        codeMapFeaturesProvider.overrideWith(
          (ref, _) => CodeMapFeatures.shipped,
        ),
        // The planner reads the map as shipped: scanned here, no isolate.
        sourceGraphScannerProvider.overrideWithValue(
          const SourceGraphScanner(inIsolate: false),
        ),
        knowledgeGraphProvider.overrideWith(
          (ref) => KnowledgeGraphController(),
        ),
        backgroundTaskStoreProvider.overrideWithValue(_MemStore()),
        backgroundCheckpointRootProvider.overrideWithValue(() => checkpoints),
        systemNotifierProvider.overrideWithValue(_SilentNotifier()),
        autopilotLimitsProvider.overrideWithValue(
          const AutopilotLimits(enabled: false),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<BackgroundTask> run(
    ProviderContainer c, {
    bool planMode = false,
  }) async {
    final queue = c.read(backgroundAgentQueueProvider.notifier);
    await Future<void>.delayed(Duration.zero);
    queue.enqueue(_prompt, projectPath: root, planMode: planMode);
    final until = DateTime.now().add(const Duration(seconds: 20));
    while (DateTime.now().isBefore(until)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final tasks = c.read(backgroundAgentQueueProvider).tasks;
      if (tasks.isNotEmpty && !tasks.single.isActive) return tasks.single;
    }
    fail('the background task never finished');
  }

  test('the planner sees the project\'s team, the subagent works within its '
      'folders and tools, the generalist with the run\'s', () async {
    seedAgents();
    final llm = model();
    final task = await run(app(llm));

    final planner = llm.calls.first;
    expect(planner.system, contains('- gameplay: Gameplay'));
    expect(planner.system, contains('(writes in lib/game/)'));
    expect(planner.system, contains('- ui: Interfaccia — HUD'));
    expect(planner.system, contains('- generalist: '));
    expect(planner.system, isNot(contains('- dashboard: ')));

    final ball = llm.calls.firstWhere(
      (c) => c.transcript.contains('BALL:') && c.turns == 0,
    );
    expect(ball.system, contains('PERSONA:'));
    expect(ball.system, contains('«Gameplay»'));
    expect(ball.toolNames, {'read_file', 'write_file', 'done'});
    expect(File('$root/lib/game/ball.dart').existsSync(), isTrue);
    expect(
      File('$root/lib/ui/hud.dart').existsSync(),
      isFalse,
      reason: 'outside the subagent\'s folder',
    );
    final refusal = llm.calls.firstWhere(
      (c) => c.transcript.contains('BALL:') && c.turns == 1,
    );
    expect(refusal.transcript, contains('Rifiutato dal perimetro'));

    final docs = llm.calls.firstWhere((c) => c.transcript.contains('DOCS:'));
    expect(docs.system, isNot(contains('PERSONA:')));
    expect(docs.toolNames, contains('run'));
    expect(docs.toolNames, contains('verify'));

    expect(task.teamSubtasks!.map((s) => s.agentId), [
      'project:gameplay',
      TeamPlanner.projectGeneralistId,
    ]);
    // The subagent asked for its model; the generalist used the run's.
    expect(asked, ['qwen3.8-27b']);
  });

  test('Plan mode reaches the subagent: its write is simulated', () async {
    seedAgents();
    final llm = model();
    await run(app(llm), planMode: true);
    expect(File('$root/lib/game/ball.dart').existsSync(), isFalse);
    final ball = llm.calls.firstWhere(
      (c) => c.transcript.contains('BALL:') && c.turns == 0,
    );
    expect(ball.system, contains('PERSONA:'));
  });

  test('no subagents: only the generalist, never the app\'s own agents, '
      'whose folders the project does not have', () async {
    final llm = model(plan: '{"mode":"single"}');
    await run(app(llm));
    expect(llm.calls.first.system, isNot(contains('- dashboard: ')));
    expect(llm.calls.first.system, contains('- generalist: '));
    expect(asked, isEmpty);
  });

  test('in BrainiacPlus\'s own code the registry roster is offered', () async {
    File(
      '$root/lib/features/ai_assistant/services/agent_registry.dart',
    ).createSync(recursive: true);
    final llm = model(plan: '{"mode":"single"}');
    await run(app(llm));
    expect(llm.calls.first.system, contains('- dashboard: '));
  });

  test('an unreadable subagent file alone leaves the generalist', () async {
    File('$root/.brainiac/agents/rotto.md')
      ..createSync(recursive: true)
      ..writeAsStringSync('---\nname: [rotto\n---\n');
    final llm = model(plan: '{"mode":"single"}');
    await run(app(llm));
    expect(llm.calls.first.system, contains('- generalist: '));
    expect(llm.calls.first.system, isNot(contains('rotto')));
  });

  group('the pieces', () {
    test('AgentToolSchemas.only keeps the named tools and done', () {
      final all = AgentToolSchemas.forRun(
        CodeMapFeatures.shipped,
        sandbox: false,
      );
      final only = AgentToolSchemas.only(all, const {ToolType.grep});
      expect(only.map((t) => (t['function'] as Map)['name']).toSet(), {
        'grep',
        'done',
      });
      expect(AgentToolSchemas.only(all, const {}).length, 1);
    });

    test('withModel keeps the engine and its reserve, changes the model', () {
      final base = OllamaService(
        baseUrl: 'http://127.0.0.1:8081',
        model: 'qwen3.8-27b',
        fallbackBaseUrl: 'http://127.0.0.1:11434',
        fallbackModel: 'qwen3:8b',
        onParamsRejected: (_) {},
      );
      expect(withModel(base, null), same(base));
      final other = withModel(base, 'deepseek-v4-flash');
      expect(other.baseUrl, base.baseUrl);
      expect(other.model, 'deepseek-v4-flash');
      expect(other.fallbackBaseUrl, base.fallbackBaseUrl);
      expect(other.fallbackModel, base.fallbackModel);
      // A subagent's refusals reach the settings too: never silent.
      expect(other.onParamsRejected, same(base.onParamsRejected));
    });

    test('buildAgenticRunner narrows the run\'s mandate for a subagent', () {
      final runner = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: OllamaService(baseUrl: 'http://127.0.0.1:9'),
        projectPath: root,
        planMode: false,
        attended: false,
        subagent: ProjectAgent.parse('gameplay', _gameplay),
      );
      final policy = runner.executor.policy!;
      expect(policy.allowedPaths, [p.join(root, 'lib/game')]);
      expect(policy.allowedTools, {ToolType.readFile, ToolType.writeFile});
      expect(runner.planMode, isFalse);
      final plain = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: OllamaService(baseUrl: 'http://127.0.0.1:9'),
        projectPath: root,
        planMode: true,
        attended: false,
      );
      expect(plain.executor.policy!.allowedTools, isNull);
      expect(plain.executor.policy!.allowedPaths, [root]);
    });
  });
}
