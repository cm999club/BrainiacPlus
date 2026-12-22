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
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/settings/providers/autopilot_limits_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// F4 spec, commit 12: a run that failed was recorded with no steps — the
// chat's catch passed `const []`, and so did every background task that
// did not complete — so the files it had written before failing vanished
// from the memory. On the real development memory the three failed runs
// have no edge at all.

String _write(String path) =>
    '```tool\n{"tool":"write_file","path":"$path","content":"x"}\n```';
String _done(String s) => '```tool\n{"tool":"done","summary":"$s"}\n```';

/// The paths of the files [steps] wrote, in order.
List<String> _written(List<AgentStep> steps) => [
  for (final s in steps)
    for (final r in s.results)
      if (r.ok && r.call.tool == ToolType.writeFile) r.call.path!,
];

/// Who wrote [file] in [graph].
Set<String> _writers(KnowledgeGraph graph, String file) => {
  for (final e in graph.edges)
    if (e.to == file && e.relation == EdgeRelation.wrote) e.from,
};

class _Online extends OllamaService {
  @override
  Future<bool> isAnyBackendAvailable() async => true;
  @override
  Future<bool> isAvailable() async => true;
}

/// A scripted model behind the real client: one reply per call; from a
/// 'THROW' on, every call throws (a retry must not turn it into a done).
/// [onCall] runs before each reply.
class _ScriptedOllama extends OllamaService {
  _ScriptedOllama(this.script, {this.onCall});
  final List<String> script;
  final void Function(int call)? onCall;
  int calls = 0;

  @override
  Future<bool> isAnyBackendAvailable() async => true;

  @override
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) async {
    final n = calls++;
    onCall?.call(n);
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

  group('the chat', () {
    late Directory workspace;
    setUp(() => workspace = Directory.systemTemp.createTempSync('fail_chat'));
    tearDown(() => workspace.deleteSync(recursive: true));

    /// A runner that answers [replies] in order and throws from 'THROW' on.
    AgenticRunner runner(List<String> replies, {int maxIterations = 12}) {
      var i = 0;
      return AgenticRunner(
        chat: (_, {signal}) async {
          final call = i++;
          final thrown = replies.indexOf('THROW');
          if (thrown >= 0 && call >= thrown) {
            throw Exception('backend exploded');
          }
          return AgentChatReply(
            call < replies.length ? replies[call] : _done('fine'),
          );
        },
        executor: AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
        ),
        maxIterations: maxIterations,
      );
    }

    Future<(RunMeta, List<AgentStep>)> send(
      AgenticRunner r, {
      AutopilotLimits limits = const AutopilotLimits(enabled: false),
    }) async {
      final metas = <RunMeta>[];
      final steps = <List<AgentStep>>[];
      final c = AiChatController(
        _Online(),
        AiOrchestratorService(
          registry: AgentRegistry(),
          guardrails: AiGuardrailsService(),
        ),
        AgentResponseParser(),
        agentRunner: r,
        autopilotLimits: () => limits,
        autopilotDelay: (d, signal) async => true,
        checkpointRoot: () => Directory.systemTemp.createTempSync('fail_cp'),
        onAgentRun: (taskId, request, s, meta) {
          metas.add(meta);
          steps.add(s);
        },
      );
      await c.sendAgentTask('scrivi poi cadi');
      expect(
        c.state.messages.last.content,
        contains('fallito'),
        reason: 'the run must end in the catch',
      );
      return (metas.single, steps.single);
    }

    test('a run that writes a.dart then throws is recorded failed, with the '
        'wrote edge', () async {
      final (meta, steps) = await send(runner([_write('a.dart'), 'THROW']));
      expect(meta.outcome, 'failed');
      expect(_written(steps), ['a.dart']);

      final graph = KnowledgeGraph();
      GraphRecorder.recordRun(
        graph,
        taskId: 'task:f',
        request: 'scrivi poi cadi',
        steps: steps,
        meta: meta,
      );
      // Keyed by absolute path since the F4 spec's commit 14.
      expect(_writers(graph, 'file:${workspace.path}/a.dart'), {'task:f'});
      expect(graph.nodeById('task:f')!.props['outcome'], 'failed');
      expect(graph.nodeById('task:f')!.props['steps'], '1');
    });

    test('with the autopilot going on by itself, each segment\'s steps are '
        'kept once', () async {
      // One step per segment: a, then b, then the third segment throws.
      final (meta, steps) = await send(
        runner([_write('a.dart'), _write('b.dart'), 'THROW'], maxIterations: 1),
        limits: const AutopilotLimits(),
      );
      expect(meta.outcome, 'failed');
      expect(_written(steps), ['a.dart', 'b.dart']);
    });
  });

  group('the background queue', () {
    test('a task that is resumed passes only its new steps', () async {
      const a = AgentStep(assistantText: 'a', results: []);
      const b = AgentStep(assistantText: 'b', results: []);
      var round = 0;
      final finished = <(BackgroundTask, List<AgentStep>)>[];
      final completed = <List<AgentStep>>[];
      final queue = BackgroundAgentQueue(
        store: _MemStore(),
        onCompleted: (task, steps, result) => completed.add(steps),
        onFinished: (task, steps) => finished.add((task, steps)),
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async {
              if (round++ == 0) {
                onStep(a);
                // Stops to ask, with a place to go on from.
                return const AgentRunResult(
                  steps: [a],
                  completed: false,
                  iterations: 1,
                  askText: 'serve te',
                  resume: SuspendedRun(
                    conversation: [AgentTurn('system', 's')],
                    request: 0,
                  ),
                );
              }
              onStep(b);
              throw Exception('backend exploded');
            },
      );
      final id = queue.enqueue('t');
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(queue.state.tasks.single.status, TaskStatus.needsInput);
      expect(completed.single, [a]);

      queue.resume(id);
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      final (task, steps) = finished.last;
      expect(task.status, TaskStatus.failed);
      expect(steps, [b], reason: 'the first round was recorded already');
    });

    group('through the provider', () {
      late Directory project;
      late Directory checkpoints;
      setUp(() {
        project = Directory.systemTemp.createTempSync('fail_bg');
        checkpoints = Directory.systemTemp.createTempSync('fail_bg_ck');
      });
      tearDown(() {
        project.deleteSync(recursive: true);
        checkpoints.deleteSync(recursive: true);
      });

      Future<(ProviderContainer, String)> run(
        List<String> script, {
        bool cancelAtSecondCall = false,
      }) async {
        late BackgroundAgentQueue queue;
        late String id;
        final llm = _ScriptedOllama(
          script,
          onCall: (n) {
            if (cancelAtSecondCall && n == 1) queue.cancel(id);
          },
        );
        final c = ProviderContainer(
          overrides: [
            backgroundTaskStoreProvider.overrideWithValue(_MemStore()),
            backgroundCheckpointRootProvider.overrideWithValue(
              () => checkpoints,
            ),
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
        queue = c.read(backgroundAgentQueueProvider.notifier);
        for (var i = 0; i < 8; i++) {
          await Future<void>.delayed(Duration.zero);
        }
        id = queue.enqueue('scrivi a.dart', projectPath: project.path);
        for (var i = 0; i < 10000; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
          if (!c.read(backgroundAgentQueueProvider).tasks.single.isActive) {
            break;
          }
        }
        await Future<void>.delayed(Duration.zero);
        return (c, id);
      }

      test('a task that writes then fails keeps the wrote edge', () async {
        final (c, id) = await run([_write('lib/a.dart'), 'THROW']);
        expect(
          c.read(backgroundAgentQueueProvider).tasks.single.status,
          TaskStatus.failed,
        );
        final graph = c.read(knowledgeGraphProvider);
        expect(_writers(graph, 'file:${project.path}/lib/a.dart'), {id});
        final info = AgentRunInfo.fromNode(graph.nodeById(id)!);
        expect(info.outcome, 'failed');
        expect(info.steps, 1);
      });

      test(
        'a task that writes then is cancelled keeps the wrote edge',
        () async {
          final (c, id) = await run([
            _write('lib/a.dart'),
            _write('lib/b.dart'),
            _done('ok'),
          ], cancelAtSecondCall: true);
          expect(
            c.read(backgroundAgentQueueProvider).tasks.single.status,
            TaskStatus.cancelled,
          );
          final graph = c.read(knowledgeGraphProvider);
          expect(_writers(graph, 'file:${project.path}/lib/a.dart'), {id});
          expect(
            AgentRunInfo.fromNode(graph.nodeById(id)!).outcome,
            'cancelled',
          );
        },
      );
    });
  });
}
