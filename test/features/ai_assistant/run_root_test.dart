import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_profile.dart'
    show ModelUse;
import 'package:brainiac_plus/core/services/notification_service.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_run_info.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_workspace.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_driver.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/settings/providers/autopilot_limits_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// F4 spec, commit 10: every run records the folder it really worked in
// (`root`), taken from the executor that ran it. Before, a run kept only
// the project it was scoped to: a run whose project did not exist worked
// in the sandbox and was recorded on the project anyway, and the relative
// paths it wrote could not be placed.

const _home = '/home/u';
const _sandbox = '/home/u/BrainiacPlus/agent_workspace';

String _write(String path) =>
    '```tool\n{"tool":"write_file","path":"$path","content":"x"}\n```';
String _done(String s) => '```tool\n{"tool":"done","summary":"$s"}\n```';

ToolResult _wrote(String path) => ToolResult(
  call: AgentToolCall(tool: ToolType.writeFile, path: path, content: 'x'),
  ok: true,
  output: 'Wrote $path',
);

RunMeta _meta({String? project, String? root}) => RunMeta(
  outcome: 'completed',
  startedAt: DateTime.utc(2026, 10, 12, 9),
  durationMs: 10,
  iterations: 1,
  source: 'inline',
  planMode: false,
  project: project,
  root: root,
);

/// A scripted model: one reply per call, then «done». [onCall] runs before
/// each reply (the n-th call, from 0), so a test can change the world
/// mid-run.
class _ScriptedOllama extends OllamaService {
  _ScriptedOllama(this.script, {this.onCall});
  final List<String> script;
  final void Function(int call)? onCall;
  int calls = 0;

  @override
  Future<bool> isAnyBackendAvailable() async => true;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) async {
    final n = calls++;
    onCall?.call(n);
    // From a 'THROW' on, every call throws: a retry without tools must not
    // turn the failure into a «done».
    final thrown = script.indexOf('THROW');
    if (thrown >= 0 && n >= thrown) throw Exception('backend exploded');
    return n < script.length ? script[n] : _done('fine');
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

void main() {
  // The queue reads the profiles of the model parameters from the settings
  // store: a binding and an empty one.
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('resolveAgentWorkspace', () {
    test('an existing project resolves to itself', () {
      final w = resolveAgentWorkspace(
        '/home/u/sviluppo/rete7',
        home: _home,
        dirExists: (p) => p == '/home/u/sviluppo/rete7',
      );
      expect(w.root, '/home/u/sviluppo/rete7');
      expect(w.sandbox, isFalse);
    });

    test('a real folder on disk resolves to itself by default', () {
      final dir = Directory.systemTemp.createTempSync('ws_real');
      addTearDown(() => dir.deleteSync(recursive: true));
      final w = resolveAgentWorkspace(dir.path, home: _home);
      expect(w.root, dir.path);
      expect(w.sandbox, isFalse);
    });

    test('null, missing or empty resolves to <home>/BrainiacPlus/'
        'agent_workspace', () {
      for (final project in [null, '/home/u/sviluppo/gone', '']) {
        final w = resolveAgentWorkspace(
          project,
          home: _home,
          dirExists: (p) => false,
        );
        expect(w.root, _sandbox, reason: '$project');
        expect(w.sandbox, isTrue, reason: '$project');
      }
    });

    test('buildAgenticRunner scopes its executor to the resolved folder', () {
      final dir = Directory.systemTemp.createTempSync('ws_runner');
      addTearDown(() => dir.deleteSync(recursive: true));
      final runner = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: OllamaService(),
        projectPath: dir.path,
        planMode: false,
        attended: true,
      );
      expect(runner.executor.workspaceRoot, dir.path);
    });
  });

  group('the result says where the executor worked', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('ws_result'));
    tearDown(() => dir.deleteSync(recursive: true));

    AgenticRunner runner(List<String> script) {
      var i = 0;
      return AgenticRunner(
        chat: (_, {signal}) async =>
            AgentChatReply(i < script.length ? script[i++] : _done('fine')),
        executor: AgentToolExecutor(
          workspaceRoot: dir.path,
          runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
        ),
      );
    }

    test('AgenticRunner fills workspaceRoot from its executor', () async {
      final result = await runner([_write('a.txt'), _done('ok')]).run('go');
      expect(result.workspaceRoot, dir.path);
    });

    test('the autopilot keeps the last segment\'s workspaceRoot', () async {
      final r = runner([_write('a.txt'), _done('ok')]);
      final outcome = await AutopilotDriver(
        runSegment: ({resume, note, maxSteps}) =>
            r.run('go', resume: resume, note: note, maxSteps: maxSteps),
        probe: () async => true,
        limits: const AutopilotLimits(),
        planMode: false,
        attended: true,
      ).drive(signal: CancellationSignal());
      expect(outcome.result.workspaceRoot, dir.path);
    });
  });

  group('the recorder', () {
    test('every new run keeps its root, even when it equals the project', () {
      final graph = KnowledgeGraph();
      GraphRecorder.recordRun(
        graph,
        taskId: 'task:1',
        request: 'in rete7',
        steps: const [],
        meta: _meta(project: '/p/rete7', root: '/p/rete7'),
      );
      expect(graph.nodeById('task:1')!.props['root'], '/p/rete7');
      final info = AgentRunInfo.fromNode(graph.nodeById('task:1')!);
      expect(info.root, '/p/rete7');
      expect(info.project, '/p/rete7');
    });

    test('a run recorded before roots existed reads back without one', () {
      const node = GraphNode(
        id: 'task:old',
        type: NodeType.task,
        label: 'old',
        props: {'project': '/p/rete7'},
      );
      expect(AgentRunInfo.fromNode(node).root, isNull);
    });

    test('a sandbox run writing rete7/lib/a.dart keeps the sandbox as its '
        'root, and its paths relative to it', () {
      final graph = KnowledgeGraph();
      GraphRecorder.recordRun(
        graph,
        taskId: 'task:s',
        request: 'sandbox',
        steps: [
          AgentStep(
            assistantText: '',
            results: [
              _wrote('rete7/lib/a.dart'),
              _wrote('$_sandbox/rete7/lib/a.dart'),
            ],
          ),
        ],
        meta: _meta(root: _sandbox),
      );
      final task = graph.nodeById('task:s')!;
      expect(task.props['root'], _sandbox);
      expect(task.props.containsKey('project'), isFalse);
      // Keyed by absolute path since the F4 spec's commit 14; the path
      // the view shows stays relative to the root.
      final file = graph.nodesOfType(NodeType.file).single;
      expect(file.id, 'file:$_sandbox/rete7/lib/a.dart');
      expect(file.props['path'], 'rete7/lib/a.dart');
    });

    test('a run whose project did not exist keys its files against where it '
        'worked, not the project', () {
      final graph = KnowledgeGraph();
      GraphRecorder.recordRun(
        graph,
        taskId: 'task:v',
        request: 'vanished',
        steps: [
          AgentStep(
            assistantText: '',
            results: [_wrote('$_sandbox/lib/a.dart')],
          ),
        ],
        meta: _meta(project: '/home/u/sviluppo/gone', root: _sandbox),
      );
      expect(graph.nodeById('file:$_sandbox/lib/a.dart'), isNotNull);
      expect(
        graph.nodeById('file:$_sandbox/lib/a.dart')!.props['path'],
        'lib/a.dart',
      );
      expect(
        graph.nodeById('task:v')!.props['project'],
        '/home/u/sviluppo/gone',
      );
      expect(graph.nodeById('task:v')!.props['root'], _sandbox);
    });
  });

  group('the chat records the executor\'s folder', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('ws_chat'));
    tearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    AiChatController chat(
      AgenticRunner runner,
      List<RunMeta> metas,
      List<List<AgentStep>> steps, {
      String? project,
    }) => AiChatController(
      _ScriptedOllama(const []),
      AiOrchestratorService(
        registry: AgentRegistry(),
        guardrails: AiGuardrailsService(),
      ),
      AgentResponseParser(),
      agentRunner: runner,
      activeProject: () => project,
      checkpointRoot: () => Directory.systemTemp.createTempSync('ws_cp'),
      onAgentRun: (taskId, request, s, meta) {
        metas.add(meta);
        steps.add(s);
      },
    );

    test('a run in an existing project has root = the project', () async {
      final runner = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: _ScriptedOllama([_write('lib/a.dart'), _done('ok')]),
        projectPath: dir.path,
        planMode: false,
        attended: true,
      );
      final metas = <RunMeta>[];
      await chat(
        runner,
        metas,
        [],
        project: dir.path,
      ).sendAgentTask('scrivi a.dart');
      expect(metas.single.project, dir.path);
      expect(metas.single.root, dir.path);
    });

    test('a sandbox run writing rete7/lib/a.dart: root = the sandbox, and '
        'the file joins rete7 under it', () async {
      // The sandbox stands in a temp folder: the real one is the user's.
      final scripted = AgenticRunner(
        chat: _scriptedChat([_write('rete7/lib/a.dart'), _done('ok')]),
        executor: AgentToolExecutor(
          workspaceRoot: dir.path,
          runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
        ),
      );
      final metas = <RunMeta>[];
      final steps = <List<AgentStep>>[];
      await chat(scripted, metas, steps).sendAgentTask('crea rete7');
      final meta = metas.single;
      expect(meta.project, isNull);
      expect(meta.root, dir.path);

      final graph = KnowledgeGraph();
      GraphRecorder.recordRun(
        graph,
        taskId: 'task:sb',
        request: 'crea rete7',
        steps: steps.single,
        meta: meta,
      );
      final file = graph.nodeById('file:${dir.path}/rete7/lib/a.dart');
      expect(file, isNotNull);
      expect(file!.props['path'], 'rete7/lib/a.dart');
      expect(graph.nodeById('task:sb')!.props['root'], dir.path);
    });

    test(
      'a run that throws records the root of the executor that ran it',
      () async {
        final runner = AgenticRunner(
          chat: (_, {signal}) async => throw Exception('backend exploded'),
          executor: AgentToolExecutor(
            workspaceRoot: dir.path,
            runCommand: (cmd) async => ProcessRunResult.ok(''),
          ),
        );
        final metas = <RunMeta>[];
        await chat(runner, metas, [], project: dir.path).sendAgentTask('boom');
        expect(metas.single.outcome, 'failed');
        expect(metas.single.root, dir.path);
      },
    );

    test('a project that vanished between the runner and the record keeps '
        'the folder the run worked in', () async {
      final runner = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: _ScriptedOllama(
          [_write('lib/a.dart'), _done('ok')],
          // The project goes away after the write, before the record.
          onCall: (n) {
            if (n == 1) dir.deleteSync(recursive: true);
          },
        ),
        projectPath: dir.path,
        planMode: false,
        attended: true,
      );
      final metas = <RunMeta>[];
      await chat(
        runner,
        metas,
        [],
        project: dir.path,
      ).sendAgentTask('scrivi e sparisci');
      expect(dir.existsSync(), isFalse);
      expect(metas.single.root, dir.path);
    });
  });

  group('background runs record the executor\'s folder', () {
    late Directory project;
    late Directory checkpoints;
    setUp(() {
      project = Directory.systemTemp.createTempSync('ws_bg');
      checkpoints = Directory.systemTemp.createTempSync('ws_bg_ck');
    });
    tearDown(() {
      if (project.existsSync()) project.deleteSync(recursive: true);
      checkpoints.deleteSync(recursive: true);
    });

    Future<(ProviderContainer, String)> runInQueue(
      _ScriptedOllama llm,
      String prompt,
    ) async {
      final c = ProviderContainer(
        overrides: [
          backgroundTaskStoreProvider.overrideWithValue(_MemStore()),
          backgroundCheckpointRootProvider.overrideWithValue(() => checkpoints),
          ollamaServiceProvider.overrideWithValue(llm),
          llmClientForAgentProvider.overrideWith((ref, agentId) => llm),
          systemNotifierProvider.overrideWithValue(_SilentNotifier()),
          knowledgeGraphProvider.overrideWith(
            (ref) => KnowledgeGraphController(),
          ),
          autopilotLimitsProvider.overrideWithValue(
            const AutopilotLimits(enabled: false),
          ),
        ],
      );
      addTearDown(c.dispose);
      final queue = c.read(backgroundAgentQueueProvider.notifier);
      for (var i = 0; i < 8; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      final id = queue.enqueue(prompt, projectPath: project.path);
      for (var i = 0; i < 10000; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
        if (!c.read(backgroundAgentQueueProvider).tasks.single.isActive) break;
      }
      // onFinished records after the task's state settles.
      await Future<void>.delayed(Duration.zero);
      return (c, id);
    }

    String? rootOf(ProviderContainer c, String id) => AgentRunInfo.fromNode(
      c.read(knowledgeGraphProvider).nodeById(id)!,
    ).root;

    test(
      'a single run in an existing project has root = the project',
      () async {
        final (c, id) = await runInQueue(
          _ScriptedOllama([_write('lib/a.dart'), _done('ok')]),
          'scrivi a.dart',
        );
        expect(
          c.read(backgroundAgentQueueProvider).tasks.single.status,
          TaskStatus.completed,
        );
        expect(rootOf(c, id), project.path);
      },
    );

    test('a project that vanished mid-run keeps the folder the run worked '
        'in, never recomputed to the sandbox', () async {
      final (c, id) = await runInQueue(
        _ScriptedOllama(
          [_write('lib/a.dart'), _done('ok')],
          onCall: (n) {
            if (n == 1) project.deleteSync(recursive: true);
          },
        ),
        'scrivi e sparisci',
      );
      expect(project.existsSync(), isFalse);
      expect(rootOf(c, id), project.path);
    });

    test(
      'a task that fails keeps the root of the executor it ran in',
      () async {
        final (c, id) = await runInQueue(
          _ScriptedOllama([_write('lib/a.dart'), 'THROW']),
          'scrivi e cadi',
        );
        expect(
          c.read(backgroundAgentQueueProvider).tasks.single.status,
          TaskStatus.failed,
        );
        expect(rootOf(c, id), project.path);
      },
    );

    test('a team: every subtask and the parent keep the folder', () async {
      const plan =
          '{"mode":"team","subtasks":['
          '{"title":"Build","prompt":"Write a","agentId":"dashboard"},'
          '{"title":"Test","prompt":"Write b","agentId":"test"}]}';
      final (c, id) = await runInQueue(
        _ScriptedOllama([
          plan,
          _write('a.txt'),
          _done('did a'),
          _write('b.txt'),
          _done('did b'),
          'The team wrote two files.',
        ]),
        'scrivi il file a\npoi scrivi il file b, con i test',
      );
      final task = c.read(backgroundAgentQueueProvider).tasks.single;
      expect(task.teamSubtasks, hasLength(2), reason: '${task.summary}');
      expect(rootOf(c, '$id/sub-0'), project.path);
      expect(rootOf(c, '$id/sub-1'), project.path);
      expect(rootOf(c, id), project.path);
    });
  });
}

/// A chat function answering from [script], then «done».
AgentChat _scriptedChat(List<String> script) {
  var i = 0;
  return (_, {signal}) async =>
      AgentChatReply(i < script.length ? script[i++] : _done('fine'));
}
