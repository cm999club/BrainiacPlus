import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/services/chat_history_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_sessions_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('session-aware file naming', () {
    test('default session keeps the LEGACY file names (no migration)', () {
      // Regression pin: these are the exact names shipped before multi-chat.
      expect(chatHistoryFileName(null), 'chat_history.json');
      expect(
        chatHistoryFileName(null, sessionId: kDefaultChatSessionId),
        'chat_history.json',
      );
      expect(
        chatHistoryFileName('/a/b'),
        chatHistoryFileName('/a/b', sessionId: kDefaultChatSessionId),
      );
      expect(chatHistoryFileName('/a/b'), startsWith('chat_history_b_'));
      expect(chatHistoryFileName('/a/b'), endsWith('.json'));
      expect(chatHistoryFileName('/a/b'), isNot(contains('_s')));
    });

    test('non-default sessions get a distinct suffixed name', () {
      final name = chatHistoryFileName('/a/b', sessionId: 's123');
      expect(name, contains('_s123.json'));
      expect(name, isNot(chatHistoryFileName('/a/b')));
      // Distinct projects stay distinct for the same session id.
      expect(name, isNot(chatHistoryFileName('/c/b', sessionId: 's123')));
    });

    test('sessions index name: global and per-project', () {
      expect(chatSessionsIndexFileName(null), 'chat_sessions.json');
      final n = chatSessionsIndexFileName('/a/b');
      expect(n, startsWith('chat_sessions_b_'));
      expect(n, endsWith('.json'));
    });

    test('newChatSessionId is generated, filesystem-safe, unique-ish', () {
      final id = newChatSessionId(now: DateTime(2026, 8, 24));
      expect(id, startsWith('s'));
      expect(RegExp(r'^s[a-z0-9]+$').hasMatch(id), isTrue);
      expect(newChatSessionId(now: DateTime(2026, 8, 24, 0, 0, 1)), isNot(id));
    });
  });

  group('JsonFileChatSessionsStore', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('chat_sessions'));
    tearDown(() => dir.deleteSync(recursive: true));

    JsonFileChatSessionsStore store([String? project]) =>
        JsonFileChatSessionsStore(() async => dir, project);

    test('empty dir -> fallback index with the default session', () async {
      final index = await store('/a/b').load();
      expect(index.activeId, kDefaultChatSessionId);
      expect(index.sessions, hasLength(1));
      expect(index.sessions.single.id, kDefaultChatSessionId);
      expect(index.sessions.single.title, 'Chat 1');
    });

    test('save/load roundtrip preserves sessions and activeId', () async {
      final s = store('/a/b');
      final index = ChatSessionsIndex(
        activeId: 's123',
        sessions: [
          ChatSessionMeta(
            id: kDefaultChatSessionId,
            title: 'Chat 1',
            createdAt: DateTime(2026, 1, 1),
          ),
          ChatSessionMeta(
            id: 's123',
            title: 'Refactor idee',
            createdAt: DateTime(2026, 8, 24),
          ),
        ],
      );
      await s.save(index);
      final back = await s.load();
      expect(back.activeId, 's123');
      expect(back.sessions.map((e) => e.id), ['default', 's123']);
      expect(back.sessions.last.title, 'Refactor idee');
    });

    test('corrupt index file -> fallback, no crash', () async {
      final file = File('${dir.path}/${chatSessionsIndexFileName('/a/b')}');
      file.writeAsStringSync('not json at all');
      final index = await store('/a/b').load();
      expect(index.activeId, kDefaultChatSessionId);
      expect(index.sessions, hasLength(1));
    });

    test('deleteSessionHistory removes only that session file', () async {
      final s = store('/a/b');
      final keep = File('${dir.path}/${chatHistoryFileName('/a/b')}')
        ..writeAsStringSync('[]');
      final gone = File(
        '${dir.path}/${chatHistoryFileName('/a/b', sessionId: 's1')}',
      )..writeAsStringSync('[]');
      await s.deleteSessionHistory('s1');
      expect(gone.existsSync(), isFalse);
      expect(keep.existsSync(), isTrue);
    });
  });

  test('«Fissa in alto» survives the index; unpinned writes nothing', () {
    final now = DateTime(2026, 12, 16, 10);
    final meta = ChatSessionMeta(
      id: 'p1',
      title: 'Fissata',
      createdAt: now,
      updatedAt: now,
    );
    expect(meta.pinned, isFalse);
    expect(meta.toJson().containsKey('pinned'), isFalse);
    final pinned = meta.copyWith(pinned: true);
    expect(pinned.toJson()['pinned'], isTrue);
    expect(ChatSessionMeta.fromJson(pinned.toJson()).pinned, isTrue);
    expect(ChatSessionMeta.fromJson(meta.toJson()).pinned, isFalse);
  });
}
