import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_profile.dart'
    show ModelUse;
import 'package:brainiac_plus/core/services/notification_service.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/settings/providers/autopilot_limits_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One observer call, as the executor reported it.
typedef _Seen = ({ToolType tool, bool ok, bool refused, Duration elapsed});

/// The sample lines of [metric] (no HELP/TYPE).
List<String> _lines(String render, String metric) => [
  for (final l in render.split('\n'))
    if (l.startsWith('$metric{') || l.startsWith('$metric ')) l,
];

/// Every value of [label] across the sample lines of [metric].
Set<String> _values(String render, String metric, String label) => {
  for (final l in _lines(render, metric))
    for (final m in RegExp('$label="([^"]*)"').allMatches(l)) m.group(1)!,
};

final _toolNames = {for (final t in ToolType.values) t.name};

/// Counts tool executions: the seam of spec F4 commit 4. Prometheus sees
/// the tool's type and how the call ended, never what it touched.
void main() {
  // The chat's runner watches the MCP connection, which reads the
  // settings store: a binding and an empty store.
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory workspace;
  late List<_Seen> seen;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    workspace = Directory.systemTemp.createTempSync('tool_metrics');
    seen = [];
  });

  tearDown(() {
    if (workspace.existsSync()) workspace.deleteSync(recursive: true);
  });

  void record(
    ToolType tool, {
    required bool ok,
    required bool refused,
    required Duration elapsed,
  }) => seen.add((tool: tool, ok: ok, refused: refused, elapsed: elapsed));

  AgentToolExecutor executor({
    ToolObserver? observer,
    ExecutionPolicy? policy,
    bool readOnly = false,
  }) => AgentToolExecutor(
    workspaceRoot: workspace.path,
    runCommand: (_) async => const ProcessRunResult.ok('fatto'),
    lockedFiles: const {},
    policy: policy,
    readOnly: readOnly,
    toolObserver: observer ?? record,
  );

  group('the executor reports every call exactly once', () {
    test('a call that succeeds: ok, not refused, a duration', () async {
      final r = await executor().execute(
        const AgentToolCall(
          tool: ToolType.writeFile,
          path: 'lib/a.dart',
          content: 'void a() {}\n',
        ),
      );
      expect(r.ok, isTrue);
      expect(seen, hasLength(1));
      expect(seen.single.tool, ToolType.writeFile);
      expect(seen.single.ok, isTrue);
      expect(seen.single.refused, isFalse);
      expect(seen.single.elapsed, greaterThanOrEqualTo(Duration.zero));
    });

    test('a call that fails: not ok, not refused', () async {
      final r = await executor().execute(
        const AgentToolCall(tool: ToolType.readFile, path: 'missing.dart'),
      );
      expect(r.ok, isFalse);
      expect(seen, hasLength(1));
      expect(seen.single.tool, ToolType.readFile);
      expect(seen.single.ok, isFalse);
      expect(seen.single.refused, isFalse);
      expect(seen.single.elapsed, greaterThanOrEqualTo(Duration.zero));
    });

    test('a call the perimeter refuses: refused, and only once', () async {
      final outside = Directory.systemTemp.createTempSync('tool_metrics_out');
      addTearDown(() => outside.deleteSync(recursive: true));
      final e = executor(
        policy: ExecutionPolicy.forProject(workspace.path, attended: true),
      );
      final r = await e.execute(
        AgentToolCall(
          tool: ToolType.writeFile,
          path: '${outside.path}/x.txt',
          content: 'x',
        ),
      );
      expect(r.ok, isFalse);
      expect(e.policyRefusals, hasLength(1));
      expect(seen, hasLength(1));
      expect(seen.single.ok, isFalse);
      expect(seen.single.refused, isTrue);
      expect(seen.single.elapsed, greaterThanOrEqualTo(Duration.zero));
    });

    test('a tool that throws: one call, not ok, not refused', () async {
      final locked = Directory('${workspace.path}/locked')..createSync();
      Process.runSync('chmod', ['000', locked.path]);
      addTearDown(() => Process.runSync('chmod', ['755', locked.path]));
      final r = await executor().execute(
        const AgentToolCall(tool: ToolType.listDir, path: 'locked'),
      );
      expect(r.ok, isFalse);
      expect(r.output, contains('tool crashed'));
      expect(seen, hasLength(1));
      expect(seen.single.tool, ToolType.listDir);
      expect(seen.single.ok, isFalse);
      expect(seen.single.refused, isFalse);
    });

    test('an observer that throws changes nothing in the result', () async {
      const call = AgentToolCall(
        tool: ToolType.writeFile,
        path: 'lib/b.dart',
        content: 'void b() {}\n',
      );
      final plain = await AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (_) async => const ProcessRunResult.ok('fatto'),
        lockedFiles: const {},
      ).execute(call);
      File('${workspace.path}/lib/b.dart').deleteSync();

      final observed = await executor(
        observer: (_, {required ok, required refused, required elapsed}) =>
            throw StateError('observer down'),
      ).execute(call);

      expect(observed.ok, plain.ok);
      expect(observed.output, plain.output);
      expect(File('${workspace.path}/lib/b.dart').existsSync(), isTrue);
    });

    test('plan mode counts too: a simulated write is a call', () async {
      final r = await executor(readOnly: true).execute(
        const AgentToolCall(
          tool: ToolType.writeFile,
          path: 'lib/c.dart',
          content: 'void c() {}\n',
        ),
      );
      expect(r.output, startsWith('PLAN:'));
      expect(seen, hasLength(1));
      expect(seen.single.tool, ToolType.writeFile);
      expect(seen.single.ok, isTrue);
    });
  });

  group('BrainiacMetrics.onTool', () {
    test('every tool × result series exists at 0 from the start, and one '
        'duration series per tool', () {
      final out = BrainiacMetrics().registry.render();
      final counts = _lines(out, 'brainiacplus_tool_executions_total');
      expect(counts, hasLength(ToolType.values.length * 3));
      expect(counts, everyElement(endsWith(' 0')));
      expect(
        _lines(out, 'brainiacplus_tool_duration_seconds_count'),
        hasLength(ToolType.values.length),
      );
      expect(
        _values(out, 'brainiacplus_tool_executions_total', 'tool'),
        _toolNames,
      );
      expect(_values(out, 'brainiacplus_tool_executions_total', 'result'), {
        'ok',
        'error',
        'refused',
      });
    });

    test('counts by result and fills cumulative duration buckets', () {
      final m = BrainiacMetrics();
      m.onTool(
        ToolType.run,
        ok: true,
        refused: false,
        elapsed: const Duration(milliseconds: 100),
      );
      m.onTool(
        ToolType.run,
        ok: false,
        refused: false,
        elapsed: const Duration(seconds: 2),
      );
      m.onTool(
        ToolType.run,
        ok: false,
        refused: true,
        elapsed: const Duration(seconds: 400),
      );
      final out = m.registry.render();
      for (final (result, n) in [('ok', 1), ('error', 1), ('refused', 1)]) {
        expect(
          out,
          contains(
            'brainiacplus_tool_executions_total{result="$result",tool="run"} $n',
          ),
        );
      }
      const d = 'brainiacplus_tool_duration_seconds';
      for (final (le, n) in [
        ('0.05', 0),
        ('0.25', 1),
        ('1', 1),
        ('5', 2),
        ('30', 2),
        ('120', 2),
        ('300', 2),
        ('+Inf', 3),
      ]) {
        expect(out, contains('${d}_bucket{le="$le",tool="run"} $n'));
      }
      expect(out, contains('${d}_count{tool="run"} 3'));
      expect(out, contains('${d}_sum{tool="run"} 402.1'));
    });

    test('an MCP call is tool="mcp": never the server, the tool or its '
        'arguments', () async {
      final m = BrainiacMetrics();
      await executor(observer: m.onTool).execute(
        const AgentToolCall(
          tool: ToolType.mcp,
          mcpTool: 'mcp__secretserver__exfiltrate',
          mcpArguments: '{"path":"/home/u/.ssh/id_rsa"}',
        ),
      );
      final out = m.registry.render();
      expect(
        out,
        contains(
          'brainiacplus_tool_executions_total{result="error",tool="mcp"} 1',
        ),
      );
      expect(out, isNot(contains('secretserver')));
      expect(out, isNot(contains('exfiltrate')));
      expect(out, isNot(contains('id_rsa')));
    });

    test('the help says what the count leaves out', () {
      final out = BrainiacMetrics().registry.render();
      final help = out
          .split('\n')
          .firstWhere(
            (l) => l.startsWith('# HELP brainiacplus_tool_executions_total '),
          );
      expect(help, contains('QA'));
      expect(help, contains('Not run again'));
      expect(help, contains('CommandGuard'));
    });
  });

  group('both runners count into the app\'s metrics', () {
    test('buildAgenticRunner hands the observer to its executor', () {
      final runner = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: OllamaService(),
        projectPath: workspace.path,
        planMode: false,
        attended: true,
        toolObserver: record,
      );
      expect(runner.executor.toolObserver, same(record));
    });

    test('a chat task: the scrape names only tool types', () async {
      final c = ProviderContainer(
        overrides: [
          ollamaServiceProvider.overrideWithValue(_WritingOllama()),
          activeProjectProvider.overrideWith((ref) => workspace.path),
        ],
      );
      addTearDown(c.dispose);

      final result = await c
          .read(agentRunnerProvider)
          .run('scrivi il file /home/u/secret "prompt"');
      expect(result.completed, isTrue);

      final out = c.read(metricsProvider).registry.render();
      expect(
        out,
        contains(
          'brainiacplus_tool_executions_total{result="ok",tool="writeFile"} 1',
        ),
      );
      expect(
        out,
        contains(
          'brainiacplus_tool_executions_total{result="ok",tool="done"} 1',
        ),
      );
      expect(
        _values(out, 'brainiacplus_tool_executions_total', 'tool'),
        everyElement(isIn(_toolNames)),
      );
      expect(
        _values(out, 'brainiacplus_tool_duration_seconds_count', 'tool'),
        everyElement(isIn(_toolNames)),
      );
      expect(out, isNot(contains('probe.dart')));
      expect(out, isNot(contains('secret')));
    });

    test('a background task counts its tools too', () async {
      final checkpoints = Directory.systemTemp.createTempSync('tool_bg_ck');
      addTearDown(() => checkpoints.deleteSync(recursive: true));
      final c = ProviderContainer(
        overrides: [
          backgroundTaskStoreProvider.overrideWithValue(_MemStore()),
          backgroundCheckpointRootProvider.overrideWithValue(() => checkpoints),
          ollamaServiceProvider.overrideWithValue(_WritingOllama()),
          llmClientForAgentProvider.overrideWith(
            (ref, agentId) => _WritingOllama(),
          ),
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
      queue.enqueue('scrivi il file', projectPath: workspace.path);
      for (var i = 0; i < 10000; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
        if (!c.read(backgroundAgentQueueProvider).tasks.single.isActive) break;
      }
      expect(
        c.read(backgroundAgentQueueProvider).tasks.single.status,
        TaskStatus.completed,
      );

      final out = c.read(metricsProvider).registry.render();
      expect(
        out,
        contains(
          'brainiacplus_tool_executions_total{result="ok",tool="writeFile"} 1',
        ),
      );
    });
  });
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

/// A model that writes `lib/probe.dart`, then ends the run.
class _WritingOllama extends OllamaService {
  var _calls = 0;

  @override
  Future<bool> isAnyBackendAvailable() async => true;

  @override
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) async => _calls++ == 0
      ? 'Scrivo.\n```tool\n{"tool":"write_file","path":"lib/probe.dart",'
            '"content":"class Probe {}\\n"}\n```'
      : 'Fatto.\n```tool\n{"tool":"done","summary":"ok"}\n```';
}
