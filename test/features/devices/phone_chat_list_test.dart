import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_history_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_sessions_store.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_session_api.dart';
import 'package:flutter_test/flutter_test.dart';

AiMessage _msg(String id, String content) => AiMessage(
  id: id,
  role: 'assistant',
  content: content,
  timestamp: DateTime.utc(2026, 11, 16, 10),
);

void main() {
  late Directory dir;
  late PhoneSessionApi api;
  var running = <String>{};

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('phone_chatlist_');
    running = {};
    api = PhoneSessionApi(
      projects: () async => const [],
      chatsDir: () async => dir,
      isRunning: (project, sessionId) => running.contains(sessionId),
    );
    await JsonFileChatSessionsStore(() async => dir, null).save(
      ChatSessionsIndex(
        activeId: 'a',
        sessions: [
          ChatSessionMeta(
            id: 'a',
            title: 'Piano',
            createdAt: DateTime.utc(2026, 11, 10),
            updatedAt: DateTime.utc(2026, 11, 16, 9),
          ),
          ChatSessionMeta(
            id: 'b',
            title: 'Vecchia',
            createdAt: DateTime.utc(2026, 11, 1),
            updatedAt: DateTime.utc(2026, 11, 2),
          ),
        ],
      ),
    );
    await JsonFileChatHistoryStore(
      () async =>
          File('${dir.path}/${chatHistoryFileName(null, sessionId: 'a')}'),
    ).save([
      _msg('m1', 'domanda'),
      _msg('m2', '  Ecco il piano.\nSecondo punto che non si vede.  '),
    ]);
  });
  tearDown(() => dir.delete(recursive: true));

  test('chats.list: ultima riga di ogni chat e se sta rispondendo', () async {
    running = {'a'};
    final r = await api.handle('chats.list', {'project': null});
    final rows = [for (final s in r['sessions'] as List) s as Map];
    final a = rows.firstWhere((s) => s['id'] == 'a');
    expect(a['preview'], 'Ecco il piano.');
    expect(a['running'], isTrue);
    final b = rows.firstWhere((s) => s['id'] == 'b');
    expect(b.containsKey('preview'), isFalse, reason: 'nessun messaggio');
    expect(b['running'], isFalse);
  });

  test('l\'ultima riga è tagliata a 120 caratteri', () async {
    await JsonFileChatHistoryStore(
      () async =>
          File('${dir.path}/${chatHistoryFileName(null, sessionId: 'b')}'),
    ).save([_msg('m9', 'x' * 500)]);
    final r = await api.handle('chats.list', {'project': null});
    final b = [
      for (final s in r['sessions'] as List) s as Map,
    ].firstWhere((s) => s['id'] == 'b');
    expect((b['preview'] as String).length, 120);
  });

  test('l\'anteprima si rilegge quando la storia cambia, non prima', () async {
    final file = File(
      '${dir.path}/${chatHistoryFileName(null, sessionId: 'a')}',
    );
    var r = await api.handle('chats.list', {'project': null});
    var a = [
      for (final s in r['sessions'] as List) s as Map,
    ].firstWhere((s) => s['id'] == 'a');
    expect(a['preview'], 'Ecco il piano.');
    // Stesso file, stessa dimensione e data: la lettura resta quella di prima.
    r = await api.handle('chats.list', {'project': null});
    a = [
      for (final s in r['sessions'] as List) s as Map,
    ].firstWhere((s) => s['id'] == 'a');
    expect(a['preview'], 'Ecco il piano.');
    // Un messaggio nuovo cambia dimensione: l'anteprima si rilegge.
    await JsonFileChatHistoryStore(() async => file).save([
      _msg('m1', 'domanda'),
      _msg('m2', 'Ecco il piano.'),
      _msg(
        'm3',
        'Risposta ancora più lunga, per cambiare la dimensione del file.',
      ),
    ]);
    r = await api.handle('chats.list', {'project': null});
    a = [
      for (final s in r['sessions'] as List) s as Map,
    ].firstWhere((s) => s['id'] == 'a');
    expect(
      a['preview'],
      'Risposta ancora più lunga, per cambiare la dimensione del file.',
    );
  });
}
