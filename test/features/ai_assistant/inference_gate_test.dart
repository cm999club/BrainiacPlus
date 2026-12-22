import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';

import 'package:brainiac_plus/core/services/notification_service.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/inference_gate.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_driver.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/settings/providers/autopilot_limits_provider.dart';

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

/// Records which calls reach the engine.
class _Recording extends OllamaService {
  final kinds = <String>[];
  @override
  Future<bool> isAnyBackendAvailable() async => true;
  @override
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) async {
    final system = messages.first.content;
    if (system.startsWith('You are a task planner')) {
      kinds.add('planner');
      return '{"mode":"single"}';
    }
    kinds.add('worker');
    return 'Niente da cambiare.';
  }
}

/// A chat client whose stream breaks, and whose fallback breaks too.
class _Broken extends OllamaService {
  @override
  Future<bool> isAnyBackendAvailable() async => true;
  @override
  Stream<String> chatStream(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    String? modelOverride,
    String? baseUrlOverride,
    CancelToken? cancelToken,
  }) => Stream.error(OllamaException('boom'));
  @override
  Future<String> chat(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) async => throw OllamaException('boom');
}

/// Un timer che scatta solo quando il test lo fa scattare.
class _HeldTimer implements Timer {
  @override
  void cancel() {}
  @override
  bool get isActive => true;
  @override
  int get tick => 0;
}

Future<void> _pump([int n = 20]) async {
  for (var i = 0; i < n; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  // The queue reads the profiles of the model parameters from the settings
  // store: a binding and an empty one.
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('InferenceGate', () {
    test('idle: a background call goes straight through', () async {
      final gate = InferenceGate();
      var calls = 0;
      final chat = gateChat((_, {signal}) async {
        calls++;
        return const AgentChatReply('ok');
      }, gate);
      await chat(const []);
      expect(calls, 1);
    });

    test('busy: the background call waits until the chat leaves', () async {
      final gate = InferenceGate()..enter();
      var calls = 0;
      final waits = <Duration>[];
      final chat = gateChat(
        (_, {signal}) async {
          calls++;
          return const AgentChatReply('ok');
        },
        gate,
        onWaited: waits.add,
      );
      final done = chat(const []);
      await _pump();
      expect(calls, 0);
      expect(gate.waiting, 1);

      gate.leave();
      await done;
      expect(calls, 1);
      expect(waits, hasLength(1), reason: 'the wait is reported back');
      expect(gate.waiting, 0);
    });

    test('a cancel during the wait is a cancel, not a failure', () async {
      final gate = InferenceGate()..enter();
      final signal = CancellationSignal();
      final chat = gateChat(
        (_, {signal}) async => const AgentChatReply('ok'),
        gate,
      );
      final done = chat(const [], signal: signal);
      await _pump();
      signal.cancel();
      await expectLater(done, throwsA(isA<AgentRunCancelled>()));
    });

    test('the wait meter counts the wait still going on', () {
      var now = DateTime.utc(2026, 10, 10, 9);
      final meter = ChatWaitMeter(clock: () => now);
      meter.waiting(true);
      now = now.add(const Duration(minutes: 30));
      expect(meter.waited, const Duration(minutes: 30));
      now = now.add(const Duration(minutes: 10));
      meter.waiting(false);
      now = now.add(const Duration(minutes: 5));
      expect(meter.waited, const Duration(minutes: 40));
      meter.reset();
      expect(meter.waited, Duration.zero);
    });

    test('two holders: idle only when both left', () {
      final gate = InferenceGate()
        ..enter()
        ..enter();
      gate.leave();
      expect(gate.busy, isTrue);
      gate.leave();
      gate.leave();
      expect(gate.busy, isFalse);
    });
  });

  test('an agent task holds the model until it ends', () async {
    final gate = InferenceGate();
    final release = Completer<AgentChatReply>();
    var seenBusy = false;
    final controller = AiChatController(
      _Recording(),
      AiOrchestratorService(
        registry: AgentRegistry(),
        guardrails: AiGuardrailsService(),
      ),
      AgentResponseParser(),
      inferenceGate: gate,
      agentRunner: AgenticRunner(
        chat: (_, {signal}) {
          seenBusy = gate.busy;
          return release.future;
        },
        executor: AgentToolExecutor(
          workspaceRoot: Directory.systemTemp.createTempSync('gate').path,
          runCommand: (cmd) async => ProcessRunResult.ok(cmd),
        ),
      ),
      checkpointRoot: () => Directory.systemTemp.createTempSync('cp'),
    );
    final task = controller.sendAgentTask('fai');
    await _pump();
    expect(seenBusy, isTrue);
    release.complete(
      const AgentChatReply('```tool\n{"tool":"done","summary":"ok"}\n```'),
    );
    await task;
    expect(gate.busy, isFalse);
  });

  test('a chat reply that fails leaves the gate idle', () async {
    final gate = InferenceGate();
    final controller = AiChatController(
      _Broken(),
      AiOrchestratorService(
        registry: AgentRegistry(),
        guardrails: AiGuardrailsService(),
      ),
      AgentResponseParser(),
      inferenceGate: gate,
    );
    await controller.sendMessageStream('ciao');
    expect(gate.busy, isFalse);
    expect(controller.state.messages.last.isError, isTrue);
  });

  test('a background task waits, planner included, while the chat uses '
      'the model', () async {
    final ollama = _Recording();
    final container = ProviderContainer(
      overrides: [
        backgroundTaskStoreProvider.overrideWithValue(_MemStore()),
        ollamaServiceProvider.overrideWithValue(ollama),
        llmClientForAgentProvider.overrideWith((ref, agentId) => ollama),
        systemNotifierProvider.overrideWithValue(_SilentNotifier()),
        knowledgeGraphProvider.overrideWith(
          (ref) => KnowledgeGraphController(),
        ),
        autopilotLimitsProvider.overrideWithValue(const AutopilotLimits()),
      ],
    );
    addTearDown(container.dispose);
    final gate = container.read(inferenceGateProvider)..enter();

    final queue = container.read(backgroundAgentQueueProvider.notifier);
    await _pump(2);
    queue.enqueue('crea l\'app\npoi testala');
    await _pump(50);

    expect(ollama.kinds, isEmpty, reason: 'not even the planner went out');
    expect(container.read(backgroundAgentQueueProvider).waitingForChat, isTrue);

    gate.leave();
    for (var i = 0; i < 10000; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
      final t = container.read(backgroundAgentQueueProvider).tasks.single;
      if (!t.isActive) break;
    }
    expect(ollama.kinds.first, 'planner');
    expect(ollama.kinds, contains('worker'));
    expect(
      container.read(backgroundAgentQueueProvider).waitingForChat,
      isFalse,
    );
  });

  test('a background run still waiting for the chat when its deadline '
      'fires is not stopped at the ceiling', () async {
    var now = DateTime.utc(2026, 10, 10, 9);
    final timers = <(DateTime, void Function())>[];
    void advance(Duration d) {
      now = now.add(d);
      for (final t in List.of(timers)) {
        if (now.isBefore(t.$1)) continue;
        timers.remove(t);
        t.$2();
      }
    }

    final gate = InferenceGate()..enter(); // la chat lavora
    final meter = ChatWaitMeter(clock: () => now);
    final runner = AgenticRunner(
      chat: gateChat(
        (_, {signal}) async => const AgentChatReply(
          '```tool\n{"tool":"done","summary":"fatto"}\n```',
        ),
        gate,
        onWaiting: meter.waiting,
      ),
      executor: AgentToolExecutor(
        workspaceRoot: Directory.systemTemp.path,
        runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
      ),
    );
    final signal = CancellationSignal();
    final driving = AutopilotDriver(
      runSegment: ({resume, note, maxSteps}) => runner.run(
        'fai',
        signal: signal,
        resume: resume,
        note: note,
        maxSteps: maxSteps,
      ),
      probe: () async => true,
      limits: const AutopilotLimits(),
      planMode: false,
      attended: false,
      clock: () => now,
      timer: (d, fire) {
        timers.add((now.add(d), fire));
        return _HeldTimer();
      },
      excluded: () => meter.waited,
    ).drive(signal: signal);
    await _pump();
    expect(gate.waiting, 1, reason: 'its first call waits for the chat');

    // Un compito della chat di cento minuti: la run non ha ancora lavorato.
    advance(const Duration(minutes: 100));
    expect(signal.isExpired, isFalse);

    gate.leave();
    final out = await driving;
    expect(out.move, isA<FinishMove>());
    expect(out.result.completed, isTrue);
  });
}
