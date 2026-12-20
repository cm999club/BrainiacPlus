import 'dart:io';

import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory workspace;
  setUp(() => workspace = Directory.systemTemp.createTempSync('overflow'));
  tearDown(() => workspace.deleteSync(recursive: true));

  test('OllamaContextOverflowException maps to TransportKind.rejected and the '
      'runner retries at 6000 chars', () async {
    final error = agentTransportErrorFor(
      OllamaContextOverflowException(promptTokens: 70112, contextTokens: 65536),
    );
    expect(error.kind, TransportKind.rejected);
    expect(error.httpStatus, 400);
    expect(error, isNot(isA<AgentChatTimeout>()));

    // Two prose-heavy steps fill the run past 6 000 characters; the third
    // call overflows the context; the retry fits the aggressive budget.
    Directory('${workspace.path}/lib').createSync();
    final prose = 'p' * 4000;
    final replies = [
      '$prose\n```tool\n{"tool":"list_dir","path":"."}\n```',
      '$prose\n```tool\n{"tool":"list_dir","path":"lib"}\n```',
    ];
    final sizes = <int>[];
    var calls = 0;
    final runner = AgenticRunner(
      chat: (conversation, {signal}) async {
        calls++;
        sizes.add(
          conversation
              .where((t) => t.role != 'system')
              .fold(0, (n, t) => n + t.content.length),
        );
        if (calls <= replies.length) return AgentChatReply(replies[calls - 1]);
        if (calls == replies.length + 1) throw error;
        return const AgentChatReply(
          '```tool\n{"tool":"done","summary":"visto"}\n```',
        );
      },
      executor: AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
      ),
    );

    final result = await runner.run('guarda il progetto');

    expect(calls, 4, reason: 'the overflow is retried once, trimmed');
    expect(
      sizes[2],
      greaterThan(6000),
      reason: 'the call that overflowed carried the whole run',
    );
    expect(
      sizes[3],
      lessThanOrEqualTo(6000),
      reason: 'the retry fits the 6000-char budget',
    );
    expect(result.completed, isTrue, reason: 'the run went on');
  });
}
