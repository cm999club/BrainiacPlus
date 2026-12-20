import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_share.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_sessions_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// The exported chat is the whole conversation: like the suspended runs it
/// must be only its owner's file (`0600`), whatever the umask.
void main() {
  final session = ChatSessionMeta(
    id: 's1abc',
    title: 'Refactor del login',
    createdAt: DateTime(2026, 11, 12, 9, 30),
  );
  final messages = [
    AiMessage(
      id: 'm1',
      role: 'user',
      content: 'una conversazione privata',
      timestamp: DateTime(2026, 11, 12, 9, 31),
    ),
  ];

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('chat_share_files'));
  tearDown(() => dir.deleteSync(recursive: true));

  /// The shares folder, not yet there: the export creates it.
  Directory shares() => Directory('${dir.path}/shares/chat');

  Future<String> write(ChatShareStore store) => store.write(
    session: session,
    projectName: 'app',
    projectPath: '/home/u/app',
    messages: messages,
  );

  const notOnWindows = 'POSIX permissions: not on Windows';

  test(
    'the exported file is 0600, also over an older world-readable one',
    () async {
      final old = File('${dir.path}/s1abc.md')..writeAsStringSync('vecchio');
      await Process.run('chmod', ['644', old.path]);

      final path = await write(ChatShareStore(() => Future.value(dir)));

      expect(FileStat.statSync(path).mode & 0x1FF, 0x180);
      expect(File(path).readAsStringSync(), contains('conversazione privata'));
      expect(dir.listSync().map((e) => e.uri.pathSegments.last), [
        's1abc.md',
      ], reason: 'no temporary file is left behind');
    },
    skip: Platform.isWindows ? notOnWindows : false,
  );

  test(
    'the shares folder is 0700, also when it was already there and open',
    () async {
      await write(ChatShareStore(() => Future.value(shares())));
      expect(FileStat.statSync(shares().path).mode & 0x1FF, 0x1C0);

      await Process.run('chmod', ['755', shares().path]);
      await write(ChatShareStore(() => Future.value(shares())));
      expect(FileStat.statSync(shares().path).mode & 0x1FF, 0x1C0);
    },
    skip: Platform.isWindows ? notOnWindows : false,
  );

  test(
    'when the folder permissions cannot be set nothing is exported',
    () async {
      final store = ChatShareStore(
        () => Future.value(shares()),
        chmod: (_, mode) async => mode != '700',
      );
      await expectLater(write(store), throwsA(isA<FileSystemException>()));
      expect(shares().listSync(), isEmpty);
    },
    skip: Platform.isWindows ? notOnWindows : false,
  );

  test('when the file permissions cannot be set nothing is exported', () async {
    final store = ChatShareStore(
      () => Future.value(shares()),
      chmod: (_, mode) async => mode != '600',
    );
    await expectLater(write(store), throwsA(isA<FileSystemException>()));
    expect(shares().listSync(), isEmpty);
  }, skip: Platform.isWindows ? notOnWindows : false);
}
