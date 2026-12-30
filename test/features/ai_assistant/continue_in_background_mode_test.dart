import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_task_record.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

/// Sent to the background, a task goes to the queue instead of running
/// here. A bare «continua» went there as it was: the queue got
/// the word «continua» while ↻ said «Riprova il compito», and the task the
/// chat had stopped on was never taken up.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// A chat with the pill on Agent, reopened on [seed]: what the queue was given goes to [queued].
  Future<(AiChatController, RecordingAgent)> reopen(
    List<AiMessage> seed,
    List<String> queued,
  ) async {
    final agent = RecordingAgent(Directory.systemTemp);
    final chat = AiChatController(
      FakeChatLlm(),
      AiOrchestratorService(
        registry: AgentRegistry(),
        guardrails: AiGuardrailsService(),
      ),
      AgentResponseParser(),
      agentRunner: agent.runner(),
      agentMode: () => AgentMode.agent,
      enqueueBackground: (prompt, {required planMode, words}) {
        queued.add(prompt);
        return 'bgtask:${queued.length}';
      },
      historyStore: MemoryChatHistory(seed),
    );
    addTearDown(chat.dispose);
    await chat.restored;
    return (chat, agent);
  }

  String lastAsked(AiChatController chat) =>
      chat.state.messages.lastWhere((m) => m.role == 'user').content;

  for (final (name, transcript) in [
    ('after a conversation reply (the rete7 chat)', chatAnsweredTranscript),
    ('after a run that stopped', stoppedTaskTranscript),
  ]) {
    test('typed «continua» $name queues the build-log task', () async {
      final queued = <String>[];
      final (chat, agent) = await reopen(transcript(), queued);

      await chat.sendComposed('continua', background: true);

      expect(queued, [kBuildLog]);
      expect(agent.calls, isEmpty);
      // What the user typed stays what the bubble says.
      expect(lastAsked(chat), 'continua');
    });
  }

  test('↻ on a «continua» sent to the background queues the build-log '
      'task again', () async {
    final queued = <String>[];
    final (chat, _) = await reopen(chatAnsweredTranscript(), queued);
    expect(chat.retryRerunsTask, isTrue);

    await chat.sendComposed('continua', background: true);
    await chat.retryLast();

    expect(queued, [kBuildLog, kBuildLog]);
  });

  /// ↻ on a run queues that task again — the request it was working on,
  /// not the «continua» that took it up — and the queued line names it.
  /// It goes back where it had been sent.
  for (final (name, transcript) in [
    ('a run that stopped', stoppedTaskTranscript),
    (
      'a finished run that a «continua» took up',
      continuedThenFinishedTranscript,
    ),
    (
      'a finished run that a «continua» took up, with its record',
      () => continuedThenFinishedTranscript(record: true),
    ),
  ]) {
    test('↻ on a task queued after $name queues it again', () async {
      final queued = <String>[];
      final (chat, agent) = await reopen(transcript(), queued);
      expect(chat.retryRerunsTask, isTrue);

      await chat.sendComposed(kBuildLog, background: true);
      await chat.retryLast();

      expect(queued, [kBuildLog, kBuildLog]);
      expect(lastAsked(chat), kBuildLog);
      expect(agent.calls, isEmpty);
      expect(chat.state.messages.map((m) => m.id), contains('a3'));
    });
  }

  test('a stopped run handed to the queue loses its «Continua»: pressed, it '
      'would run a second copy here', () async {
    const request = 'correggi gli errori di build';
    final queued = <String>[];
    final (chat, agent) = await reopen([
      seedMessage('u1', 'user', request),
      AiMessage(
        id: 'stop',
        role: 'assistant',
        content: '⚠️ **Fermo al limite di 12 passi.**',
        timestamp: DateTime(2026, 10, 11, 19, 13),
        agentId: 'coordinator',
        intent: 'action',
        task: const AgentTaskRecord(
          request: request,
          digest: 'Stopped after 12 steps, unfinished.',
          resumable: true,
        ),
      ),
    ], queued);
    expect(chat.canResume('stop'), isTrue);

    await chat.sendComposed('continua', background: true);

    expect(queued, [request]);
    expect(chat.canResume('stop'), isFalse);
    expect(agent.calls, isEmpty);
  });

  test(
    '«continua» after a task that finished goes to the queue as it is',
    () async {
      final queued = <String>[];
      final (chat, _) = await reopen([
        seedMessage('u1', 'user', 'aggiungi una riga al CHANGELOG'),
        seedMessage(
          'a1',
          'assistant',
          '✅ **Fatto:** modificato CHANGELOG.md',
          agentId: 'coordinator',
          intent: 'action',
        ),
      ], queued);

      await chat.sendComposed('continua', background: true);

      expect(queued, ['continua']);
    },
  );
}
