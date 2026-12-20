import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_history_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _OnlineOllama extends OllamaService {
  @override
  Future<bool> isAnyBackendAvailable() async => true;
}

class _MemoryStore implements ChatHistoryStore {
  List<AiMessage> saved = const [];
  @override
  Future<List<AiMessage>> load() async => const [];
  @override
  Future<void> save(List<AiMessage> messages) async =>
      saved = List.of(messages);
  @override
  Future<void> clear() async => saved = const [];
}

/// A model call that never answers until it is released or aborted: the
/// shape of a long agent step on the GPU.
class _BlockingChat {
  final calls = Completer<void>();
  final release = Completer<AgentChatReply>();
  var aborted = false;

  Future<AgentChatReply> call(
    List<AgentTurn> conversation, {
    CancellationSignal? signal,
  }) {
    if (!calls.isCompleted) calls.complete();
    final done = Completer<AgentChatReply>();
    signal?.attachAbort(() {
      aborted = true;
      if (!done.isCompleted) done.completeError(const AgentRunCancelled());
    });
    release.future.then((r) {
      if (!done.isCompleted) done.complete(r);
    });
    return done.future;
  }
}

void main() {
  late Directory workspace;
  setUp(() => workspace = Directory.systemTemp.createTempSync('keeps_scope'));
  tearDown(() => workspace.deleteSync(recursive: true));

  AiChatController controllerWith(
    _BlockingChat chat, {
    ChatHistoryStore? store,
    ChatScopeGate? gate,
  }) => AiChatController(
    _OnlineOllama(),
    AiOrchestratorService(
      registry: AgentRegistry(),
      guardrails: AiGuardrailsService(),
    ),
    AgentResponseParser(),
    agentRunner: AgenticRunner(
      chat: chat.call,
      executor: AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
      ),
    ),
    historyStore: store,
    scopeGate: gate,
    checkpointRoot: () => Directory.systemTemp.createTempSync('cp'),
  );

  test(
    'a scope change asked mid-task waits for the task, then applies',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(activeProjectProvider.notifier).state = '/p/a';
      final chat = _BlockingChat();
      final controller = controllerWith(
        chat,
        gate: ChatScopeGate.read(container.read),
      );

      final task = controller.sendAgentTask('fai una cosa');
      await chat.calls.future;
      expect(container.read(chatTaskRunningProvider), isTrue);

      expect(requestChatScope(container.read, '/p/b'), isFalse);
      expect(container.read(activeProjectProvider), '/p/a');

      chat.release.complete(
        const AgentChatReply('```tool\n{"tool":"done","summary":"ok"}\n```'),
      );
      await task;
      expect(container.read(chatTaskRunningProvider), isFalse);
      expect(container.read(activeProjectProvider), '/p/b');
    },
  );

  test('a chat closed mid-task aborts the model call, throws nothing and '
      'leaves the stop line in the saved conversation', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final chat = _BlockingChat();
    final store = _MemoryStore();
    final controller = controllerWith(
      chat,
      store: store,
      gate: ChatScopeGate.read(container.read),
    );
    await Future<void>.delayed(Duration.zero); // _restore()

    final task = controller.sendAgentTask('lavoro lungo');
    await chat.calls.future;
    controller.dispose();
    await expectLater(task, completes);

    expect(chat.aborted, isTrue);
    expect(store.saved.last.content, contains('⏹'));
    expect(store.saved.last.content, contains('la chat è stata chiusa'));
    expect(
      store.saved.map((m) => m.content),
      contains('lavoro lungo'),
      reason: 'the request that started it stays in the record',
    );
    expect(
      container.read(chatTaskRunningProvider),
      isFalse,
      reason: 'a closed chat must not keep the scope guard up forever',
    );
  });
}
