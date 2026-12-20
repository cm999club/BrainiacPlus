import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/controllers/chat_sessions_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_history_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_session_move.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_sessions_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  Future<Directory> resolve() async => dir;

  setUp(() async => dir = await Directory.systemTemp.createTemp('move'));
  tearDown(() => dir.delete(recursive: true));

  JsonFileChatHistoryStore history(String? project, String id) =>
      JsonFileChatHistoryStore(
        () async =>
            File('${dir.path}/${chatHistoryFileName(project, sessionId: id)}'),
      );

  test(
    'a project conversation moves to the free chat with its history',
    () async {
      final from = ChatSessionsController(
        JsonFileChatSessionsStore(resolve, '/p/rete7'),
      );
      final to = ChatSessionsController(
        JsonFileChatSessionsStore(resolve, null),
      );
      await from.ready;
      await to.ready;
      await from.newSession();
      final id = from.current.activeId;
      await from.rename(id, 'Gioco di calcetto');
      await history(
        '/p/rete7',
        id,
      ).save([userMessage('voglio un gioco'), assistantMessage('partiamo')]);

      final newId = await moveChatSession(
        from: from,
        to: to,
        sessionId: id,
        fromProject: '/p/rete7',
        toProject: null,
        resolveDir: resolve,
      );

      expect(from.current.sessions.any((s) => s.id == id), isFalse);
      final moved = to.current.sessions.singleWhere((s) => s.id == newId);
      expect(moved.title, 'Gioco di calcetto');
      expect(to.current.activeId, newId);

      final messages = await history(null, newId).load();
      expect(messages.first.content, contains('Spostata da rete7'));
      expect(messages.skip(1).map((m) => m.content), [
        'voglio un gioco',
        'partiamo',
      ]);
      expect(
        File(
          '${dir.path}/${chatHistoryFileName('/p/rete7', sessionId: id)}',
        ).existsSync(),
        isFalse,
      );
    },
  );

  test('the default conversation gets a new id instead of overwriting the '
      'destination default', () async {
    final from = ChatSessionsController(
      JsonFileChatSessionsStore(resolve, null),
    );
    final to = ChatSessionsController(
      JsonFileChatSessionsStore(resolve, '/p/rete7'),
    );
    await from.ready;
    await to.ready;
    await history(null, kDefaultChatSessionId).save([userMessage('globale')]);
    await history(
      '/p/rete7',
      kDefaultChatSessionId,
    ).save([userMessage('del progetto')]);

    final newId = await moveChatSession(
      from: from,
      to: to,
      sessionId: kDefaultChatSessionId,
      fromProject: null,
      toProject: '/p/rete7',
      resolveDir: resolve,
    );

    expect(newId, isNot(kDefaultChatSessionId));
    final dest = await history('/p/rete7', kDefaultChatSessionId).load();
    expect(dest.single.content, 'del progetto');
    // The source never drops to zero sessions.
    expect(from.current.sessions, isNotEmpty);
  });
}
