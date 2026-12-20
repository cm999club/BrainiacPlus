import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/services/inference_activity.dart'
    show InferenceScope, ScopeKind;
import 'package:brainiac_plus/core/services/notification_service.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/code_map_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_features.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/settings/providers/autopilot_limits_provider.dart';
import 'package:brainiac_plus/features/settings/providers/decision_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

// A task handed to one subagent, through the real background queue with
// fakes only at the edges (office O1.3,
// docs/superpowers/specs/2026-11-12-workspace-office-design.md): no
// planner, the subagent's persona, tools and folders — a write outside
// them is refused — its model, the agent in the run's record, and its
// model calls owned by the task in the meter.

String _call(Map<String, Object?> json) => '```tool\n${jsonEncode(json)}\n```';

class _Call {
  _Call(this.messages, this.tools, this.scope);
  final List<ChatMessage> messages;
  final List<Map<String, dynamic>>? tools;
  final InferenceScope? scope;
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
    final call = _Call(List.of(messages), tools, InferenceScope.current);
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

/// Multi-line: without an agent the planner would be asked.
const _prompt = 'BALL: scrivi la fisica della palla\npoi la documentazione';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;
  late String root;
  late Directory checkpoints;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    home = Directory.systemTemp.createTempSync('agent_task_wiring');
    root = p.normalize(Directory('${home.path}/rete7').absolute.path);
    Directory(root).createSync();
    checkpoints = Directory('${home.path}/checkpoints')..createSync();
  });
  tearDown(() {
    if (home.existsSync()) home.deleteSync(recursive: true);
  });

  AgentRef gameplay() => AgentRef(
    kind: AgentRefKind.project,
    projectPath: root,
    agentId: 'gameplay',
  );

  /// The gameplay worker writes inside and outside its folder, then ends.
  _Model model() => _Model((call) {
    if (call.system.startsWith('You are a task planner')) {
      return '{"mode":"single"}';
    }
    if (call.transcript.contains('BALL:') && call.turns == 0) {
      return '${_call({'tool': 'write_file', 'path': 'lib/game/ball.dart', 'content': 'class Ball {}\n'})}\n'
          '${_call({'tool': 'write_file', 'path': 'lib/ui/hud.dart', 'content': 'class Hud {}\n'})}';
    }
    return _call({'tool': 'done', 'summary': 'fatto'});
  });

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

  Future<BackgroundTask> run(ProviderContainer c, {AgentRef? agent}) async {
    final queue = c.read(backgroundAgentQueueProvider.notifier);
    await Future<void>.delayed(Duration.zero);
    queue.enqueue(_prompt, projectPath: root, agent: agent);
    final until = DateTime.now().add(const Duration(seconds: 20));
    while (DateTime.now().isBefore(until)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final tasks = c.read(backgroundAgentQueueProvider).tasks;
      if (tasks.isNotEmpty && !tasks.single.isActive) return tasks.single;
    }
    fail('the background task never finished');
  }

  test('the subagent\'s task: no planner, its persona, its tools, its '
      'folder — a write outside is refused — and its model', () async {
    File('$root/.brainiac/agents/gameplay.md')
      ..createSync(recursive: true)
      ..writeAsStringSync(_gameplay);
    final llm = model();
    final task = await run(app(llm), agent: gameplay());

    expect(task.status, TaskStatus.completed);
    expect(
      llm.calls.where((c) => c.system.startsWith('You are a task planner')),
      isEmpty,
    );
    final first = llm.calls.first;
    expect(first.system, contains('PERSONA:'));
    expect(first.system, contains('«Gameplay»'));
    expect(first.toolNames, {'read_file', 'write_file', 'done'});
    expect(File('$root/lib/game/ball.dart').existsSync(), isTrue);
    expect(
      File('$root/lib/ui/hud.dart').existsSync(),
      isFalse,
      reason: 'outside the subagent\'s folder',
    );
    expect(llm.calls[1].transcript, contains('Rifiutato dal perimetro'));
    expect(asked, everyElement('qwen3.8-27b'));
    expect(asked, isNotEmpty);
  });

  test('every model call of the task is owned by the task in the meter: '
      'one token per task, never the chat\'s', () async {
    File('$root/.brainiac/agents/gameplay.md')
      ..createSync(recursive: true)
      ..writeAsStringSync(_gameplay);
    final llm = model();
    final c = app(llm);
    final task = await run(c, agent: gameplay());
    final owner = c
        .read(backgroundAgentQueueProvider.notifier)
        .inferenceOwnerOf(task.id);
    expect(llm.calls, isNotEmpty);
    for (final call in llm.calls) {
      expect(call.scope?.kind, ScopeKind.background);
      expect(identical(call.scope?.owner, owner), isTrue);
    }
  });

  test('a subagent that is not there: the task fails closed, nothing is '
      'asked and nothing written', () async {
    final llm = model();
    final task = await run(app(llm), agent: gameplay());
    expect(task.status, TaskStatus.failed);
    expect(
      task.error,
      'Il sottoagente "gameplay" non c\'è o non si legge: nessun lavoro fatto',
    );
    expect(llm.calls, isEmpty);
    expect(Directory('$root/lib').existsSync(), isFalse);
  });

  test('a subagent file that is a symbolic link: the same', () async {
    final outside = File('${home.path}/gameplay.md')
      ..writeAsStringSync(_gameplay);
    Directory('$root/.brainiac/agents').createSync(recursive: true);
    Link('$root/.brainiac/agents/gameplay.md').createSync(outside.path);
    final llm = model();
    final task = await run(app(llm), agent: gameplay());
    expect(task.status, TaskStatus.failed);
    expect(llm.calls, isEmpty);
  });

  group('the run\'s record', () {
    BackgroundTask finished({AgentRef? agent}) => BackgroundTask(
      id: 'bgtask:1',
      prompt: 'x',
      projectPath: '/home/u/rete7',
      planMode: false,
      status: TaskStatus.completed,
      createdAt: DateTime.utc(2026, 11, 12),
      finishedAt: DateTime.utc(2026, 11, 12, 0, 1),
      agent: agent,
    );

    test('names the agent of a single run', () {
      expect(
        backgroundRunMeta(
          finished(
            agent: const AgentRef(
              kind: AgentRefKind.project,
              projectPath: '/home/u/rete7',
              agentId: 'gameplay',
            ),
          ),
        ).agent,
        'project:gameplay',
      );
      expect(
        backgroundRunMeta(
          finished(
            agent: const AgentRef(
              kind: AgentRefKind.generalist,
              projectPath: '/home/u/rete7',
            ),
          ),
        ).agent,
        'project',
      );
    });

    test('a task with no agent names none, as before', () {
      expect(backgroundRunMeta(finished()).agent, isNull);
    });
  });
}
