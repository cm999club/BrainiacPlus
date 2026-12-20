import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_share.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_sessions_store.dart';
import 'package:flutter_test/flutter_test.dart';

final _session = ChatSessionMeta(
  id: 's1abc',
  title: 'Refactor del login',
  createdAt: DateTime(2026, 11, 12, 9, 30),
  updatedAt: DateTime(2026, 11, 13, 14, 5),
);

final _messages = [
  AiMessage(
    id: 'm1',
    role: 'user',
    content: 'Sposta il login in un servizio',
    timestamp: DateTime(2026, 11, 12, 9, 31),
  ),
  AiMessage(
    id: 'm2',
    role: 'assistant',
    content: 'Fatto: LoginService in lib/auth.',
    timestamp: DateTime(2026, 11, 12, 9, 33),
    reasoning: 'Pensiero interno che non deve uscire.',
    actions: const ['write_file lib/auth/login_service.dart'],
  ),
];

void main() {
  group('identifier', () {
    test('names the project and the conversation, nothing else', () {
      expect(
        ChatShare.identifier(
          projectPath: '/home/u/sviluppo/app',
          sessionId: 's1abc',
        ),
        'brainiac-chat://%2Fhome%2Fu%2Fsviluppo%2Fapp/s1abc',
      );
    });
  });

  group('markdown', () {
    final md = ChatShare.markdown(
      session: _session,
      projectName: 'app',
      projectPath: '/home/u/sviluppo/app',
      messages: _messages,
    );

    test('has the title, the identifier and the time span', () {
      expect(md, startsWith('# Refactor del login'));
      expect(md, contains('brainiac-chat://'));
      expect(md, contains('2026-11-12 09:30'));
      expect(md, contains('2026-11-13 14:05'));
    });

    test('every turn, in order, with the role and what the assistant did', () {
      expect(
        md.indexOf('Sposta il login'),
        lessThan(md.indexOf('LoginService')),
      );
      expect(md, contains('## 1 · Tu'));
      expect(md, contains('## 2 · Assistente'));
      expect(md, contains('write_file lib/auth/login_service.dart'));
    });

    test('the model\'s private reasoning is not in the share', () {
      expect(md, isNot(contains('Pensiero interno')));
      expect(md, contains('ragionamento interno del modello non è incluso'));
    });
  });

  test(
    'the prompt points the other assistant at the file and says the job',
    () {
      final prompt = ChatShare.prompt(
        filePath: '/home/u/.brainiac/shares/s1abc.md',
        identifier: 'brainiac-chat://x/s1abc',
      );
      expect(prompt, contains('/home/u/.brainiac/shares/s1abc.md'));
      expect(prompt, contains('brainiac-chat://x/s1abc'));
      expect(prompt, contains('come avrebbe potuto fare meglio'));
    },
  );

  group('ChatShareStore', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('chat_share'));
    tearDown(() => dir.deleteSync(recursive: true));

    test(
      'writes the markdown under its own folder and returns the path',
      () async {
        final store = ChatShareStore(() => Future.value(dir));
        final path = await store.write(
          session: _session,
          projectName: 'app',
          projectPath: '/home/u/sviluppo/app',
          messages: _messages,
        );
        expect(path, '${dir.path}/s1abc.md');
        expect(File(path).readAsStringSync(), startsWith('# Refactor'));
      },
    );

    test(
      'a session id that is not a plain id is refused, nothing written',
      () async {
        final store = ChatShareStore(() => Future.value(dir));
        final bad = ChatSessionMeta(
          id: '../evil',
          title: 'x',
          createdAt: DateTime(2026),
        );
        await expectLater(
          store.write(
            session: bad,
            projectName: 'app',
            projectPath: '/p',
            messages: const [],
          ),
          throwsArgumentError,
        );
        expect(dir.listSync(), isEmpty);
      },
    );
  });
}
