import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_sessions_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_task_record.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

/// A send made before the scope's sessions index was read waits for it,
/// then goes to the chat of the session it names — a chat built right
/// then, which had only started reading its history. The task ran with
/// no memory of the conversation and «continua» could not resume, then
/// the late restore replaced the agent's memory under it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const request = 'correggi gli errori di build';
  final stoppedRun = [
    seedMessage('system', 'assistant', 'In ascolto su **rete7**.'),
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
  ];

  test('«continua» sent while the index loads resumes the stopped run of '
      'the session it lands in, with its memory', () async {
    final h = ChatHarness.create(realFiles: true, seed: stoppedRun);
    addTearDown(h.dispose);
    h.container.listen(aiChatControllerProvider, (_, _) {});
    final early = h.chat;
    expect(h.container.read(chatSessionsProvider(h.project)).loaded, isFalse);

    await early.sendComposed('continua');
    await h.until(() => h.messages.any((m) => m.id == 'stop'));

    expect(h.agent.calls, hasLength(1));
    final told = h.agent.calls.first;
    expect(told.last.content, request);
    expect(
      told.map((t) => t.content),
      contains('Stopped after 12 steps, unfinished.'),
      reason: 'the task started without its memory',
    );
    expect(h.chat.canResume('stop'), isFalse, reason: 'it was not resumed');
    expect(h.messages.lastWhere((m) => m.task != null).task!.request, request);
  });

  /// The index is read, the history file is not yet: in the app it waits
  /// behind a closed chat's reserved turn, up to 5 s. A «continua» typed
  /// then was resolved on an empty chat and ran as the bare word.
  for (final (name, seed, task) in [
    ('the stopped run', stoppedRun, request),
    ('a run saved before task records', stoppedTaskTranscript(), kBuildLog),
  ]) {
    test('«continua» typed while the history is still being read waits for '
        'it, then takes up $name', () async {
      final h = ChatHarness.create(seed: seed);
      addTearDown(h.dispose);
      final held = HeldChatHistory(seed);
      h.stores['${h.project}|$kSessionId'] = held;
      await h.container.read(chatSessionsProvider(h.project).notifier).ready;

      final sent = h.chat.sendComposed('continua');
      await h.settle();
      expect(h.agent.calls, isEmpty, reason: 'it ran before the history');
      held.gate.complete();
      await sent;

      expect(h.agent.calls, hasLength(1));
      expect(h.agent.calls.first.last.content, task);
      expect(h.messages.lastWhere((m) => m.task != null).task!.request, task);
      expect(h.messages.last.task, isNotNull);
    });
  }

  test('a task that ends while the history is still being read stays in '
      'the agent\'s memory after the restore', () async {
    final h = ChatHarness.create(seed: stoppedRun);
    addTearDown(h.dispose);
    final held = HeldChatHistory(stoppedRun);
    h.stores['${h.project}|$kSessionId'] = held;
    await h.container.read(chatSessionsProvider(h.project).notifier).ready;

    // The chat stands on its session from the start: no forwarding.
    await h.chat.sendAgentTask('aggiungi un test');
    held.gate.complete();
    await h.chat.restored;
    await h.chat.sendAgentTask('e adesso la documentazione');

    final told = h.agent.calls.last.map((t) => t.content).toList();
    expect(told, contains('aggiungi un test'));
    expect(told, contains(request), reason: 'the saved history is memory too');
  });
}
