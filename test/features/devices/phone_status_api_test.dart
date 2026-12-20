import 'dart:io';

import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_history_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_sessions_store.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_session_api.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_status.dart';
import 'package:flutter_test/flutter_test.dart';

AiMessage _msg(String id, String content, {bool error = false}) => AiMessage(
  id: id,
  role: 'assistant',
  content: content,
  timestamp: DateTime.utc(2026, 11, 16, 12),
  isError: error,
);

void main() {
  late Directory root;
  late Directory chats;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('phone_status_');
    chats = Directory('${root.path}/chats')..createSync();
    // Una chat del progetto con un errore nell'ultimo messaggio.
    final project = '${root.path}/sito';
    Directory(project).createSync();
    await JsonFileChatSessionsStore(() async => chats, project).save(
      ChatSessionsIndex(
        activeId: 's1',
        sessions: [
          ChatSessionMeta(
            id: 's1',
            title: 'Deploy',
            createdAt: DateTime.utc(2026, 11, 16),
          ),
        ],
      ),
    );
  });
  tearDown(() => root.delete(recursive: true));

  test(
    'status.get: compone lo stato con gli errori delle chat dei progetti',
    () async {
      final project = '${root.path}/sito';
      await JsonFileChatHistoryStore(
        () async => File(
          '${chats.path}/${chatHistoryFileName(project, sessionId: 's1')}',
        ),
      ).save([_msg('e1', 'Il motore non ha risposto.', error: true)]);
      final api = PhoneSessionApi(
        projects: () async => [
          WorkspaceProject(
            name: 'sito',
            path: project,
            hasLib: false,
            kind: ProjectKind.node,
          ),
        ],
        chatsDir: () async => chats,
        status: (chatErrors) async => PhoneStatusInput(
          coreBusy: true,
          coreProject: project,
          enginePrimary: true,
          chatErrors: chatErrors,
          // Fissato: l'errore della chat è del 16 novembre, e la finestra di
          // 24 ore partirebbe da oggi.
          now: DateTime.utc(2026, 11, 16, 13),
        ),
      );
      final r = await api.handle('status.get', {});
      expect(r['core'], {'busy': true, 'project': project});
      expect(r['services'], [
        {'name': 'Motore principale', 'up': true},
      ]);
      final errors = [for (final e in r['errors'] as List) e as Map];
      expect(errors, hasLength(1));
      expect(errors.single['where'], 'Chat');
      expect(errors.single['project'], project);
      expect(errors.single['sessionId'], 's1');
      expect(errors.single['text'], 'Il motore non ha risposto.');
    },
  );

  test(
    'senza il callback status: unknownMethod, il telefono lo dice',
    () async {
      final api = PhoneSessionApi(
        projects: () async => const [],
        chatsDir: () async => chats,
      );
      try {
        await api.handle('status.get', {});
        fail('doveva essere rifiutato');
      } on PhoneApiError catch (e) {
        expect(e.code, 'unknownMethod');
      }
    },
  );

  test(
    'projects.list: logo true solo se il logo PNG del progetto c\'è',
    () async {
      final project = '${root.path}/sito';
      Directory('$project/.brainiac/identity').createSync(recursive: true);
      File('$project/.brainiac/identity/logo.png').writeAsBytesSync([1, 2, 3]);
      final api = PhoneSessionApi(
        projects: () async => [
          WorkspaceProject(
            name: 'sito',
            path: project,
            hasLib: false,
            kind: ProjectKind.node,
          ),
        ],
        chatsDir: () async => chats,
      );
      final r = await api.handle('projects.list', {});
      expect(((r['projects'] as List).single as Map)['logo'], isTrue);
    },
  );
}
