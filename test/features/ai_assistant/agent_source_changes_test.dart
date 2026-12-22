import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_profile.dart'
    show ModelUse;
import 'package:brainiac_plus/core/graph/source_changes.dart';
import 'package:brainiac_plus/core/graph/source_changes_provider.dart';
import 'package:brainiac_plus/core/services/notification_service.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/settings/providers/autopilot_limits_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:brainiac_plus/features/settings/providers/decision_engine_providers.dart';

/// What an agent writes reaches the code map: every write and command of
/// a run is said to [SourceChanges], in chat, in background and in a
/// team's subtasks alike, since they all go through one executor.
void main() {
  // The chat's runner watches the MCP connection, which reads the
  // settings store: a binding and an empty store.
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory workspace;
  late List<SourceChange> heard;
  late SourceChanges changes;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    workspace = Directory.systemTemp.createTempSync('agent_changes');
    heard = [];
    changes = SourceChanges()..listen(heard.add);
  });

  tearDown(() {
    if (workspace.existsSync()) workspace.deleteSync(recursive: true);
  });

  String at(String relative) =>
      File('${workspace.path}/$relative').absolute.path;

  AgentToolExecutor executor({
    bool readOnly = false,
    ProcessRunResult result = const ProcessRunResult.ok('fatto'),
    CommandRunner? runCommand,
    Duration commandTimeout = const Duration(seconds: 120),
  }) => AgentToolExecutor(
    workspaceRoot: workspace.path,
    runCommand: runCommand ?? (_) async => result,
    commandTimeout: commandTimeout,
    readOnly: readOnly,
    sourceChanges: changes,
  );

  group('the executor says what it wrote', () {
    test('write_file: the file, by its absolute path', () async {
      final r = await executor().execute(
        const AgentToolCall(
          tool: ToolType.writeFile,
          path: 'lib/a.dart',
          content: 'void a() {}\n',
        ),
      );
      expect(r.ok, isTrue);
      expect(heard, [SourceChange.file(at('lib/a.dart'))]);
    });

    test('edit_file: the file', () async {
      File(at('lib/a.dart'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('void a() {}\n');
      final r = await executor().execute(
        const AgentToolCall(
          tool: ToolType.editFile,
          path: 'lib/a.dart',
          oldText: 'void a() {}',
          newText: 'void a() => 1;',
        ),
      );
      expect(r.ok, isTrue);
      expect(heard, [SourceChange.file(at('lib/a.dart'))]);
    });

    test('run: the folder it ran in, failed or not (it may have written '
        'before failing)', () async {
      await executor().execute(
        const AgentToolCall(tool: ToolType.run, command: 'dart format .'),
      );
      await executor(
        result: const ProcessRunResult(exitCode: 1, stdout: '', stderr: 'no'),
      ).execute(const AgentToolCall(tool: ToolType.run, command: 'make'));
      final root = Directory(workspace.path).absolute.path;
      expect(heard, [SourceChange.folder(root), SourceChange.folder(root)]);
    });

    test('run: the folder too when the runner throws, or the command goes '
        'past its time (build_runner still writing)', () async {
      final root = Directory(workspace.path).absolute.path;
      final thrown = await executor(
        runCommand: (_) async => throw const ProcessException('make', []),
      ).execute(const AgentToolCall(tool: ToolType.run, command: 'make'));
      expect(thrown.ok, isFalse);
      expect(thrown.output, startsWith('Command failed'));
      expect(heard, [SourceChange.folder(root)]);

      heard.clear();
      final late = await executor(
        runCommand: (_) => Completer<ProcessRunResult>().future,
        commandTimeout: const Duration(milliseconds: 10),
      ).execute(const AgentToolCall(tool: ToolType.run, command: 'make'));
      expect(late.ok, isFalse);
      expect(late.output, startsWith('Command timed out'));
      expect(heard, [SourceChange.folder(root)]);
    });

    test('nothing when nothing was written', () async {
      File(at('lib/a.dart'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('void a() {}\n');
      final calls = [
        // Lo stesso contenuto: non si scrive.
        const AgentToolCall(
          tool: ToolType.writeFile,
          path: 'lib/a.dart',
          content: 'void a() {}\n',
        ),
        // Fuori dal workspace: rifiutato.
        const AgentToolCall(
          tool: ToolType.writeFile,
          path: '../fuori.dart',
          content: 'x',
        ),
        // Un passo che non c'è.
        const AgentToolCall(
          tool: ToolType.editFile,
          path: 'lib/a.dart',
          oldText: 'void b() {}',
          newText: 'void c() {}',
        ),
        // Un comando distruttivo: non parte.
        const AgentToolCall(tool: ToolType.run, command: 'rm -rf /'),
        const AgentToolCall(tool: ToolType.readFile, path: 'lib/a.dart'),
        const AgentToolCall(tool: ToolType.listDir, path: 'lib'),
        const AgentToolCall(tool: ToolType.done, summary: 'ok'),
      ];
      for (final call in calls) {
        await executor().execute(call);
      }
      expect(heard, isEmpty);
    });

    test('a write that fails says nothing', () async {
      // Una cartella dove andrebbe il file.
      Directory(at('lib/a.dart')).createSync(recursive: true);
      final r = await executor().execute(
        const AgentToolCall(
          tool: ToolType.writeFile,
          path: 'lib/a.dart',
          content: 'void a() {}\n',
        ),
      );
      expect(r.ok, isFalse);
      expect(heard, isEmpty);
    });

    test('Plan mode simulates, and says nothing', () async {
      File(at('lib/a.dart'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('void a() {}\n');
      for (final call in const [
        AgentToolCall(
          tool: ToolType.writeFile,
          path: 'lib/b.dart',
          content: 'void b() {}\n',
        ),
        AgentToolCall(
          tool: ToolType.editFile,
          path: 'lib/a.dart',
          oldText: 'void a() {}',
          newText: 'void a() => 1;',
        ),
        AgentToolCall(tool: ToolType.run, command: 'dart format .'),
      ]) {
        final r = await executor(readOnly: true).execute(call);
        expect(r.output, startsWith('PLAN:'));
      }
      expect(heard, isEmpty);
    });
  });

  test('buildAgenticRunner hands its changes to the executor', () {
    final runner = buildAgenticRunner(
      use: ModelUse.agentStep,
      ollama: OllamaService(),
      projectPath: workspace.path,
      planMode: false,
      attended: true,
      sourceChanges: changes,
    );
    expect(runner.executor.sourceChanges, same(changes));
  });

  test('the chat\'s runner says its writes to the app\'s changes', () {
    final c = ProviderContainer(
      overrides: [
        // No real decision engine from a test: Rizzo may be up here.
        riskCheckProvider.overrideWith(
          (ref, _) =>
              (_) async => null,
        ),
        ollamaServiceProvider.overrideWithValue(OllamaService()),
        activeProjectProvider.overrideWith((ref) => workspace.path),
      ],
    );
    addTearDown(c.dispose);
    expect(
      c.read(agentRunnerProvider).executor.sourceChanges,
      same(c.read(sourceChangesProvider)),
    );
  });

  test('a background task that writes in a project says so', () async {
    final checkpoints = Directory.systemTemp.createTempSync('bg_checkpoints');
    addTearDown(() => checkpoints.deleteSync(recursive: true));
    final c = ProviderContainer(
      overrides: [
        // No real decision engine from a test: Rizzo may be up here.
        riskCheckProvider.overrideWith(
          (ref, _) =>
              (_) async => null,
        ),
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
    c.read(sourceChangesProvider).listen(heard.add);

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
    expect(File(at('lib/probe.dart')).existsSync(), isTrue);
    expect(heard, [SourceChange.file(at('lib/probe.dart'))]);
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
