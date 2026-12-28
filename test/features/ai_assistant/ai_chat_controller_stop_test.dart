import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/instagram_tool.dart';
import 'package:flutter_test/flutter_test.dart';

class _OnlineOllama extends OllamaService {
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<bool> isAnyBackendAvailable() async => true;
}

/// A post on its way out until the run is stopped.
class _SlowPost implements InstagramToolHost {
  final started = Completer<void>();

  @override
  Future<({bool ok, String text})> run(
    InstagramAsk ask, {
    String? video,
    CancellationSignal? stop,
  }) async {
    final stopped = Completer<void>();
    stop!.onCancel(stopped.complete);
    started.complete();
    await stopped.future;
    return (ok: false, text: 'Su @x non è uscito niente.\nNon riprovare.');
  }
}

void main() {
  late Directory workspace;

  setUp(() => workspace = Directory.systemTemp.createTempSync('chat_stop'));
  tearDown(() => workspace.deleteSync(recursive: true));

  final metas = <RunMeta>[];
  setUp(metas.clear);

  AiChatController buildController(AgenticRunner runner) {
    return AiChatController(
      _OnlineOllama(),
      AiOrchestratorService(
        registry: AgentRegistry(),
        guardrails: AiGuardrailsService(),
      ),
      AgentResponseParser(),
      agentRunner: runner,
      // Undo records go to a temp dir, never to the user's data folder.
      checkpointRoot: () => Directory.systemTemp.createTempSync('cp'),
      onAgentRun: (taskId, request, steps, meta) => metas.add(meta),
    );
  }

  test('stopAgentTask cancels the in-flight inline run', () async {
    final started = Completer<void>();
    final runner = AgenticRunner(
      chat: (conv, {signal}) async {
        if (!started.isCompleted) started.complete();
        // Block until the signal aborts us, like a real long inference.
        while (!(signal?.isCancelled ?? false)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        throw const AgentRunCancelled();
      },
      executor: AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
      ),
    );
    final controller = buildController(runner);

    final send = controller.sendAgentTask('do something long');
    await started.future;
    controller.stopAgentTask();
    await send;

    expect(controller.state.isLoading, isFalse);
    expect(controller.state.messages.last.content, contains('Compito fermato'));
    // Nothing was written: the stop says so instead of «may already have
    // been applied» (chat smx7dv6u1).
    expect(
      controller.state.messages.last.content,
      contains('nessun file è stato cambiato'),
    );
    // The cancelled run still lands in the knowledge graph, as stopped.
    expect(metas.single.outcome, 'stopped');
    expect(metas.single.source, 'inline');
  });

  test('a stop after a write still warns that part of the work may be '
      'applied', () async {
    var turn = 0;
    final runner = AgenticRunner(
      chat: (conv, {signal}) async {
        if (turn++ == 0) {
          return const AgentChatReply(
            '```tool\n{"tool":"write_file","path":"notes.txt",'
            '"content":"x"}\n```',
          );
        }
        while (!(signal?.isCancelled ?? false)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        throw const AgentRunCancelled();
      },
      executor: AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
      ),
    );
    final controller = buildController(runner);

    final send = controller.sendAgentTask('write a note, then think');
    while (!File('${workspace.path}/notes.txt').existsSync()) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    controller.stopAgentTask();
    await send;

    final last = controller.state.messages.last.content;
    expect(last, contains('Compito fermato'));
    expect(last, contains('potrebbe essere già stata applicata'));
  });

  test('a stop while a post leaves for Instagram says whether it is '
      'out', () async {
    File('${workspace.path}/a.mp4').writeAsStringSync('video');
    final host = _SlowPost();
    final controller = buildController(
      AgenticRunner(
        chat: (conv, {signal}) async => const AgentChatReply(
          '```tool\n{"tool":"instagram","action":"publish",'
          '"path":"a.mp4","content":"x"}\n```',
        ),
        executor: AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
          instagram: host,
        ),
      ),
    );

    final send = controller.sendAgentTask('publish it');
    await host.started.future;
    controller.stopAgentTask();
    await send;

    // The person's line alone, without what the model must do with it.
    expect(
      controller.state.messages.last.content,
      endsWith('nessun file è stato cambiato. Su @x non è uscito niente.'),
    );
  });
}
