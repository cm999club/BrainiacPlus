import 'dart:async';

import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_sessions_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

/// Until a scope's sessions index has been read, its chat stands on the
/// fallback session. When the index names another session, the chat is
/// rebuilt on it, and a task started in between died with the old chat:
/// «⏹ Compito fermato: la chat è stata chiusa mentre lavorava». A send
/// made in that window now waits for the index and lands in the session
/// it settles on.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const kAsked = 'correggi gli errori di build';

  /// The project chat, read before its sessions index has loaded; [seed]
  /// is the history of the session the index names.
  (ChatHarness, AiChatController) earlyChat({List<AiMessage> seed = const []}) {
    final h = ChatHarness.create(seed: seed);
    h.container.listen(aiChatControllerProvider, (_, _) {});
    h.agent.hold = Completer<void>();
    final early = h.chat;
    expect(h.container.read(chatSessionsProvider(h.project)).loaded, isFalse);
    return (h, early);
  }

  List<String> asked(List<AiMessage> messages) => [
    for (final m in messages)
      if (m.role == 'user') m.content,
  ];

  test('a task asked before the index loads runs in the session the index '
      'names, and is not stopped', () async {
    final (h, early) = earlyChat();
    addTearDown(h.dispose);

    final running = early.sendAgentTask('correggi gli errori di build');
    await h.container.read(chatSessionsProvider(h.project).notifier).ready;
    await h.until(() => h.agent.calls.isNotEmpty);

    expect(h.agent.calls, hasLength(1));
    expect(h.agent.aborted, isFalse, reason: 'the task was stopped');
    h.agent.hold!.complete();
    await running;
    await h.settle();

    final session = h.history.saved;
    expect(asked(session), ['correggi gli errori di build']);
    expect(session.last.task?.request, 'correggi gli errori di build');
    final fallback = h.stores['${h.project}|default']?.saved ?? const [];
    expect(fallback.any((m) => m.content.contains('chiusa mentre')), isFalse);
    expect(asked(fallback), isEmpty);
  });

  test('in a session that has a history, the task asked before the index '
      'loads shows after it while it runs, and is saved with it', () async {
    final (h, early) = earlyChat(seed: stoppedTaskTranscript());
    addTearDown(h.dispose);

    final running = early.sendAgentTask('correggi gli errori di build');
    await h.container.read(chatSessionsProvider(h.project).notifier).ready;
    await h.until(() => h.agent.calls.isNotEmpty);

    // While it works: the session's history, then the request.
    expect(asked(h.messages), [kBuildLog, 'continua', kAsked]);
    h.agent.hold!.complete();
    await running;
    await h.settle();

    expect(asked(h.history.saved), [kBuildLog, 'continua', kAsked]);
    expect(h.history.saved.last.task?.request, kAsked);
  });

  test(
    'a task sent while the history file is still being read stays on '
    'screen while it runs, after the history, and is saved with it',
    () async {
      // The index is read: no forwarding. The file is not, yet — in the
      // app, it waits behind a closed chat's reserved turn.
      final h = ChatHarness.create(seed: stoppedTaskTranscript());
      addTearDown(h.dispose);
      final held = HeldChatHistory(stoppedTaskTranscript());
      h.stores['${h.project}|$kSessionId'] = held;
      await h.container.read(chatSessionsProvider(h.project).notifier).ready;
      h.agent.hold = Completer<void>();

      final running = h.chat.sendAgentTask(kAsked);
      await h.until(() => h.agent.calls.isNotEmpty);
      held.gate.complete();
      await h.chat.restored;

      expect(asked(h.messages), [kBuildLog, 'continua', kAsked]);
      h.agent.hold!.complete();
      await running;
      await h.settle();

      expect(asked(held.saved), [kBuildLog, 'continua', kAsked]);
      expect(held.saved.last.task?.request, kAsked);
    },
  );

  test('so does a message from the composer', () async {
    final (h, early) = earlyChat();
    addTearDown(h.dispose);

    final running = early.sendComposed('rifai il layout');
    await h.container.read(chatSessionsProvider(h.project).notifier).ready;
    await h.until(() => h.agent.calls.isNotEmpty);
    h.agent.hold!.complete();
    await running;
    await h.settle();

    expect(asked(h.history.saved), ['rifai il layout']);
    expect(h.history.saved.last.task?.request, 'rifai il layout');
    expect(h.messages.last.task?.request, 'rifai il layout');
  });

  test('a send forwarded to a chat that closes while it reads its history '
      'goes to the chat open now, and is not lost', () async {
    final (h, early) = earlyChat();
    addTearDown(h.dispose);
    // The session the index names reads its history slowly; meanwhile
    // the user opens a new conversation, which closes that chat.
    final held = HeldChatHistory(stoppedTaskTranscript());
    h.stores['${h.project}|$kSessionId'] = held;

    Object? error;
    final running = early.sendComposed(kAsked).catchError((Object e) {
      error = e;
    });
    final sessions = h.container.read(chatSessionsProvider(h.project).notifier);
    await sessions.ready;
    await h.settle();
    await sessions.newSession();
    held.gate.complete();
    await h.until(() => h.agent.calls.isNotEmpty);
    h.agent.hold!.complete();
    await running;
    await h.settle();

    expect(error, isNull);
    expect(h.agent.calls, hasLength(1), reason: 'the send was lost');
    expect(asked(h.messages), [kAsked]);
  });
}
