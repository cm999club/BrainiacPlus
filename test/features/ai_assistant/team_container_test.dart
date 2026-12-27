import 'dart:io';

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
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/otlp_exporter.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/team_orchestrator.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/gpu_energy_meter.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_ledger.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_providers.dart';
import 'package:brainiac_plus/features/settings/providers/autopilot_limits_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// D15 of the F4 spec: a team run's parent is a container. Its subtasks are
// recorded as runs of their own, with their files, commands and tokens; the
// parent used to be recorded with the union of their steps and the sum of
// their tokens, so every file a team wrote had two writers and every token
// was counted twice, in Prometheus and in the ledger.

const _plan =
    '{"mode":"team","subtasks":['
    '{"title":"Build","prompt":"Write the shared file","agentId":"dashboard"},'
    '{"title":"Test","prompt":"Rewrite the shared file","agentId":"test"}]}';

String _write(String path, String content) =>
    '```tool\n{"tool":"write_file","path":"$path","content":"$content"}\n```';
String _done(String s) => '```tool\n{"tool":"done","summary":"$s"}\n```';

/// The two subtasks write the same file with different contents, so both
/// writes change it and both are recorded.
const _teamScript = [
  _plan,
  '```tool\n{"tool":"write_file","path":"shared.txt","content":"A"}\n```',
  '```tool\n{"tool":"done","summary":"did A"}\n```',
  '```tool\n{"tool":"write_file","path":"shared.txt","content":"B"}\n```',
  '```tool\n{"tool":"done","summary":"did B"}\n```',
  'The team wrote the shared file twice.',
];

/// Every model call — planner, workers, synthesis — answers from one script
/// and reports the same usage, like the one shared local backend.
class _ScriptedOllama extends OllamaService {
  _ScriptedOllama(this.script);
  final List<String> script;
  int calls = 0;

  @override
  Future<bool> isAnyBackendAvailable() async => true;

  @override
  Usage? get lastUsage => const Usage(promptTokens: 100, completionTokens: 10);

  @override
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) async => calls < script.length ? script[calls++] : 'fine';
}

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

class _MemoryLedger implements UsageLedger {
  final rows = <UsageRecord>[];
  @override
  Future<void> append(UsageRecord record) async => rows.add(record);
  @override
  Future<List<UsageRecord>> readAll() async => List.of(rows);
}

class _SilentNotifier implements SystemNotifier {
  @override
  Future<void> init() async {}
  @override
  Future<void> show({required String title, required String body}) async {}
}

/// No span leaves the test.
class _NoOtlp extends OtlpRunExporter {
  const _NoOtlp();
  @override
  Future<void> export(
    String taskId,
    String request,
    RunMeta meta, {
    String? projectLabel,
  }) async {}
}

final _refProvider = Provider<Ref>((ref) => ref);

RunMeta _meta({
  int subtasks = 0,
  int iterations = 4,
  String source = 'background',
  int? promptTokens,
  int? completionTokens,
}) => RunMeta(
  outcome: 'completed',
  startedAt: DateTime.utc(2026, 10, 12, 9),
  durationMs: 60000,
  iterations: iterations,
  source: source,
  planMode: false,
  project: '/p/rete7',
  promptTokens: promptTokens,
  completionTokens: completionTokens,
  subtasks: subtasks,
);

ToolResult _ok(AgentToolCall call) =>
    ToolResult(call: call, ok: true, output: 'ok');

double _sample(String render, String series) {
  final line = render
      .split('\n')
      .firstWhere((l) => l.startsWith('$series '), orElse: () => '');
  expect(line, isNotEmpty, reason: 'no sample for $series');
  return double.parse(line.split(' ').last);
}

/// [series]'s sample, 0 when it was never declared.
double _sampleOr0(String render, String series) {
  final line = render
      .split('\n')
      .firstWhere((l) => l.startsWith('$series '), orElse: () => '');
  return line.isEmpty ? 0 : double.parse(line.split(' ').last);
}

double _runsTotal(String render) => render
    .split('\n')
    .where((l) => l.startsWith('brainiacplus_runs_total{'))
    .map((l) => double.parse(l.split(' ').last))
    .fold(0.0, (a, b) => a + b);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the recorder', () {
    final steps = [
      AgentStep(
        assistantText: 'all the subtasks did',
        results: [
          _ok(
            const AgentToolCall(
              tool: ToolType.writeFile,
              path: 'lib/a.dart',
              content: 'x',
            ),
          ),
          _ok(const AgentToolCall(tool: ToolType.run, command: 'flutter test')),
        ],
      ),
    ];

    test('a container gets its node and props, and no wrote or ran edge', () {
      final graph = KnowledgeGraph();
      GraphRecorder.recordRun(
        graph,
        taskId: 'bgtask:1',
        request: 'a team task',
        steps: steps,
        meta: _meta(subtasks: 2),
      );
      final node = graph.nodeById('bgtask:1')!;
      expect(node.props['subtasks'], '2');
      expect(node.props['outcome'], 'completed');
      expect(graph.edges, isEmpty);
      // Whatever key a file would have (absolute since the F4 spec's
      // commit 14): there is none.
      expect(graph.nodesOfType(NodeType.file), isEmpty);
      expect(graph.nodeById('command:flutter test'), isNull);
    });

    test('a run on its own records its edges and no subtasks prop', () {
      final graph = KnowledgeGraph();
      GraphRecorder.recordRun(
        graph,
        taskId: 'task:1',
        request: 'one agent',
        steps: steps,
        meta: _meta(),
      );
      expect(graph.nodeById('task:1')!.props.containsKey('subtasks'), isFalse);
      expect(graph.edges.map((e) => e.relation), [
        EdgeRelation.wrote,
        EdgeRelation.ran,
      ]);
    });

    test('AgentRunInfo reads the subtasks back; null on a run on its own', () {
      final graph = KnowledgeGraph();
      GraphRecorder.recordRun(
        graph,
        taskId: 'bgtask:1',
        request: 'team',
        steps: const [],
        meta: _meta(subtasks: 3),
      );
      GraphRecorder.recordRun(
        graph,
        taskId: 'task:2',
        request: 'solo',
        steps: const [],
        meta: _meta(),
      );
      final team = AgentRunInfo.fromNode(graph.nodeById('bgtask:1')!);
      expect(team.subtasks, 3);
      expect(team.isContainer, isTrue);
      final solo = AgentRunInfo.fromNode(graph.nodeById('task:2')!);
      expect(solo.subtasks, isNull);
      expect(solo.isContainer, isFalse);
    });
  });

  group('the observers', () {
    test('metrics: a container counts as a run, never its tokens', () {
      final m = BrainiacMetrics();
      m.onRun(_meta(subtasks: 2, promptTokens: 400, completionTokens: 40));
      final out = m.registry.render();
      expect(_runsTotal(out), 1);
      expect(
        _sample(out, 'brainiacplus_run_tokens_total{direction="prompt"}'),
        0,
      );
      expect(
        _sample(out, 'brainiacplus_run_tokens_total{direction="completion"}'),
        0,
      );
    });

    // Its iterations are the sum of its subtasks' (team_orchestrator), and
    // its window holds theirs: observed too, a team's iterations and time
    // counted twice in the histograms, and the container always sat in the
    // top bucket of «Iterazioni p95».
    test('metrics: a container is not observed in the iterations or the '
        'duration histograms', () {
      final m = BrainiacMetrics();
      m.onRun(_meta(source: 'team'));
      m.onRun(_meta(source: 'team'));
      m.onRun(_meta(subtasks: 2, iterations: 8));
      final out = m.registry.render();
      expect(_runsTotal(out), 3);
      expect(_sample(out, 'brainiacplus_run_iterations_sum{source="team"}'), 8);
      expect(
        _sample(out, 'brainiacplus_run_iterations_count{source="team"}'),
        2,
      );
      expect(
        _sampleOr0(out, 'brainiacplus_run_iterations_sum{source="background"}'),
        0,
      );
      expect(
        _sample(out, 'brainiacplus_run_duration_seconds_count{source="team"}'),
        2,
      );
      expect(
        _sampleOr0(
          out,
          'brainiacplus_run_duration_seconds_count{source="background"}',
        ),
        0,
      );
    });

    test('ledger: no row for a container', () async {
      final ledger = _MemoryLedger();
      final container = ProviderContainer(
        overrides: [
          usageLedgerProvider.overrideWithValue(ledger),
          usageModelNameProvider.overrideWithValue(() => 'qwen3.8-27b'),
          gpuEnergyMeterProvider.overrideWithValue(
            GpuEnergyMeter(readWatts: () async => null),
          ),
        ],
      );
      addTearDown(container.dispose);
      recordRunUsage(
        container.read(_refProvider),
        _meta(subtasks: 2, promptTokens: 400, completionTokens: 40),
      );
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(usageRecordsProvider), isEmpty);
      expect(ledger.rows, isEmpty);
    });
  });

  group('the team result', () {
    late Directory workspace;
    setUp(() => workspace = Directory.systemTemp.createTempSync('container'));
    tearDown(() => workspace.deleteSync(recursive: true));

    TeamOrchestrator orchestrator(List<String> script) {
      var i = 0;
      Future<AgentChatReply> chat(
        List<AgentTurn> c, {
        CancellationSignal? signal,
      }) async => AgentChatReply(i < script.length ? script[i++] : 'stuck');
      final registry = AgentRegistry();
      return TeamOrchestrator(
        planner: TeamPlanner(chat: chat, registry: registry),
        registry: registry,
        buildRunner: (persona, agentId) => AgenticRunner(
          chat: chat,
          executor: AgentToolExecutor(
            workspaceRoot: workspace.path,
            runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
          ),
          personaPrompt: persona,
        ),
      );
    }

    BackgroundTask task(String prompt) => BackgroundTask(
      id: 'bgtask:7',
      prompt: prompt,
      projectPath: null,
      planMode: false,
      status: TaskStatus.running,
      createdAt: DateTime.utc(2026, 10, 12),
    );

    Future<AgentRunResult> run(TeamOrchestrator o, String prompt) => o.execute(
      task(prompt),
      onStep: (_) {},
      shouldContinue: () => true,
      signal: CancellationSignal(),
      onTeamProgress: (_) {},
    );

    test('a team says how many subtasks it had; a single run says 0', () async {
      final team = await run(
        orchestrator([
          _plan,
          _write('a.txt', 'A'),
          _done('did A'),
          _write('a.txt', 'B'),
          _done('did B'),
          'synth',
        ]),
        'scrivi il file\npoi riscrivilo',
      );
      expect(team.subtasks, 2);

      final single = await run(orchestrator([_done('ok')]), 'fai una cosa');
      expect(single.subtasks, 0);
    });
  });

  group('backgroundRunMeta', () {
    BackgroundTask finished({
      TaskStatus status = TaskStatus.completed,
      List<TeamSubtaskState>? team,
    }) => BackgroundTask(
      id: 'bgtask:9',
      prompt: 'p',
      projectPath: '/p/rete7',
      planMode: false,
      status: status,
      createdAt: DateTime.utc(2026, 10, 12, 9),
      startedAt: DateTime.utc(2026, 10, 12, 9),
      finishedAt: DateTime.utc(2026, 10, 12, 9, 1),
      teamSubtasks: team,
    );

    test('a finished team is a container, with or without its result', () {
      const result = AgentRunResult(
        steps: [],
        completed: true,
        iterations: 4,
        promptTokens: 400,
        completionTokens: 40,
        subtasks: 2,
      );
      final completed = backgroundRunMeta(finished(), result: result);
      expect(completed.subtasks, 2);
      expect(completed.outcome, 'completed');
      expect(completed.source, 'background');
      expect(completed.durationMs, 60000);
      expect(completed.promptTokens, 400);

      final cancelled = backgroundRunMeta(
        finished(
          status: TaskStatus.cancelled,
          team: const [
            TeamSubtaskState(title: 'a', agentId: 'dashboard'),
            TeamSubtaskState(title: 'b', agentId: 'test'),
          ],
        ),
      );
      expect(cancelled.subtasks, 2);
      expect(cancelled.outcome, 'cancelled');
    });

    test('a single run is not a container', () {
      const result = AgentRunResult(steps: [], completed: true, iterations: 1);
      expect(backgroundRunMeta(finished(), result: result).subtasks, 0);
      expect(
        backgroundRunMeta(finished(status: TaskStatus.failed)).subtasks,
        0,
      );
    });
  });

  test('through the queue: the shared file has the two subtasks as writers, '
      'the parent none; tokens counted once; no ledger row for the parent; '
      'three runs', () async {
    final project = Directory.systemTemp.createTempSync('team_project');
    // The plan names two of the app's own agents, which only its own code has.
    File(
      '${project.path}/lib/features/ai_assistant/services/agent_registry.dart',
    ).createSync(recursive: true);
    final checkpoints = Directory.systemTemp.createTempSync('team_checkpoints');
    addTearDown(() {
      project.deleteSync(recursive: true);
      checkpoints.deleteSync(recursive: true);
    });
    final llm = _ScriptedOllama(_teamScript);
    final ledger = _MemoryLedger();
    final container = ProviderContainer(
      overrides: [
        backgroundTaskStoreProvider.overrideWithValue(_MemStore()),
        backgroundCheckpointRootProvider.overrideWithValue(() => checkpoints),
        ollamaServiceProvider.overrideWithValue(llm),
        llmClientForAgentProvider.overrideWith((ref, agentId) => llm),
        systemNotifierProvider.overrideWithValue(_SilentNotifier()),
        autopilotLimitsProvider.overrideWithValue(const AutopilotLimits()),
        // The production record path: graph, then Prometheus, ledger, OTLP.
        knowledgeGraphProvider.overrideWith(
          (ref) => KnowledgeGraphController(
            onRunObserved: (taskId, request, meta) =>
                observeRun(ref, taskId, request, meta),
          ),
        ),
        usageLedgerProvider.overrideWithValue(ledger),
        usageModelNameProvider.overrideWithValue(() => 'qwen3.8-27b'),
        gpuEnergyMeterProvider.overrideWithValue(
          GpuEnergyMeter(readWatts: () async => null),
        ),
        otlpExporterProvider.overrideWithValue(const _NoOtlp()),
      ],
    );
    addTearDown(container.dispose);

    final queue = container.read(backgroundAgentQueueProvider.notifier);
    for (var i = 0; i < 8; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    final id = queue.enqueue(
      'scrivi il file condiviso\npoi riscrivilo con il contenuto giusto',
      projectPath: project.path,
    );
    for (var i = 0; i < 10000; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
      final t = container.read(backgroundAgentQueueProvider).tasks.single;
      if (!t.isActive) break;
    }
    final task = container.read(backgroundAgentQueueProvider).tasks.single;
    expect(task.status, TaskStatus.completed, reason: '${task.summary}');
    expect(task.teamSubtasks, hasLength(2));
    expect(File('${project.path}/shared.txt').readAsStringSync(), 'B');

    final graph = container.read(knowledgeGraphProvider);
    final writers = [
      for (final e in graph.edges)
        if (e.to == 'file:${project.path}/shared.txt' &&
            e.relation == EdgeRelation.wrote)
          e.from,
    ];
    expect(writers.toSet(), {'$id/sub-0', '$id/sub-1'});
    final parentOut = [
      for (final e in graph.edges)
        if (e.from == id) e.relation,
    ];
    expect(parentOut, isNot(contains(EdgeRelation.wrote)));
    expect(parentOut, isNot(contains(EdgeRelation.ran)));
    expect(graph.nodeById(id)!.props['subtasks'], '2');

    // Tokens: each child's own, once.
    final children = [
      for (final n in ['$id/sub-0', '$id/sub-1'])
        AgentRunInfo.fromNode(graph.nodeById(n)!),
    ];
    final childPrompt = children.fold<int>(0, (a, r) => a + r.promptTokens!);
    final childCompletion = children.fold<int>(
      0,
      (a, r) => a + r.completionTokens!,
    );
    expect(childPrompt, greaterThan(0));
    final out = container.read(metricsProvider).registry.render();
    expect(
      _sample(out, 'brainiacplus_run_tokens_total{direction="prompt"}'),
      childPrompt,
    );
    expect(
      _sample(out, 'brainiacplus_run_tokens_total{direction="completion"}'),
      childCompletion,
    );
    // Runs: two subtasks and their parent, as before.
    expect(_runsTotal(out), 3);

    // The ledger: the children's rows, none for the parent.
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    final rows = container.read(usageRecordsProvider);
    expect(rows.map((r) => r.source), ['team', 'team']);
    expect(
      rows.fold<int>(0, (a, r) => a + r.completionTokens),
      childCompletion,
    );
  });
}
