import 'dart:io';

import 'package:brainiac_plus/core/instagram/instagram_post.dart';
import 'package:brainiac_plus/core/instagram/instagram_store.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/outgoing_scrub.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_file_io.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_instagram.dart';

const _accounts = [
  InstagramAccount(id: '17841400000000001', username: 'casa.di.prova'),
  InstagramAccount(id: '17841400000000002', username: 'bottega_di_prova'),
];

void main() {
  late Directory home;
  late InstagramStore store;
  setUp(() {
    home = Directory.systemTemp.createTempSync('bp-ig-store');
    store = InstagramStore(home.path);
  });
  tearDown(() => home.deleteSync(recursive: true));

  String path(String name) => '${store.dir.path}/$name';

  test('a new computer has nothing', () {
    expect(store.readKey(), isNull);
    expect(store.readKeyElsewhere(), isNull);
    expect(store.accounts(), isEmpty);
    expect(store.log(), isEmpty);
    expect(store.knownSecrets(), isEmpty);
    expect(store.dir.existsSync(), isFalse);
  });

  test('the key and its profiles, for this user only', () async {
    await store.connect(kFakeInstagramKey, _accounts);
    expect(store.readKey(), kFakeInstagramKey);
    expect(store.accounts(), _accounts);
    if (!Platform.isWindows) {
      expect(store.dir.statSync().mode & 0x1ff, 0x1c0); // 0700
      for (final name in [
        InstagramStore.keyFile,
        InstagramStore.accountsFile,
      ]) {
        expect(File(path(name)).statSync().mode & 0x1ff, 0x180); // 0600
      }
    }
  });

  test('forgotten: the key goes, the log stays', () async {
    await store.connect(kFakeInstagramKey, _accounts);
    await store.record(_record(1));
    store.disconnect();
    expect(store.readKey(), isNull);
    expect(store.accounts(), isEmpty);
    expect(store.log(), hasLength(1));
    store.disconnect(); // twice is fine
  });

  test('the key another program keeps is found, and only if it is one', () {
    final file = File('${home.path}/.config/instagram-mcp/ig_token')
      ..createSync(recursive: true)
      ..writeAsStringSync('$kFakeInstagramKey\n');
    expect(store.readKeyElsewhere(), kFakeInstagramKey);
    expect(store.readKey(), isNull);
    file.writeAsStringSync('0123456789abcdef0123456789abcdef');
    expect(store.readKeyElsewhere(), isNull);
  });

  test('the log is newest first, keeps its links and has an end', () async {
    for (var i = 0; i < 3; i++) {
      await store.record(_record(i));
    }
    final log = store.log();
    expect([for (final r in log) r.fileName], ['2.mp4', '1.mp4', '0.mp4']);
    expect(log.first.caption, 'testo 2');
    expect('${log.first.link}', 'https://www.instagram.com/reel/2/');
    expect(log.first.kind, InstagramPostKind.story);
    expect(log.first.at.isUtc, isFalse);
    expect(log.first.madeWithAi, isTrue);
    expect(log.first.fromChat, isTrue);
    expect(log.first.sha256, 'abc2');
    expect(
      File(path(InstagramStore.logFile)).readAsStringSync(),
      isNot(contains('EAA')),
    );

    File(
      path(InstagramStore.logFile),
    ).writeAsStringSync('[${List.filled(600, _line).join(',')}]');
    await store.record(_record(9));
    expect(store.log(), hasLength(InstagramStore.logKeep));
    expect(store.log().first.fileName, '9.mp4');
  });

  test('damaged files are nothing, not an error', () async {
    await store.connect(kFakeInstagramKey, _accounts);
    for (final text in ['', '{', '{}', '[1,null,{}]', '[{"id":"../x"}]']) {
      File(path(InstagramStore.accountsFile)).writeAsStringSync(text);
      File(path(InstagramStore.logFile)).writeAsStringSync(text);
      expect(store.accounts(), isEmpty, reason: text);
      expect(store.log(), isEmpty, reason: text);
    }
    // A link to another site never comes back as a button.
    File(path(InstagramStore.logFile)).writeAsStringSync(
      '[${_line.replaceAll('www.instagram.com', 'esempio.it')}]',
    );
    expect(store.log().single.link, isNull);
  });

  test('a link in the place of the key is not followed', () async {
    await store.connect(kFakeInstagramKey, _accounts);
    final elsewhere = File('${home.path}/altro')
      ..writeAsStringSync('$kFakeInstagramKey\n');
    File(path(InstagramStore.keyFile)).deleteSync();
    Link(path(InstagramStore.keyFile)).createSync(elsewhere.path);
    expect(store.readKey(), isNull);
    store.disconnect();
    expect(elsewhere.existsSync(), isTrue);
    expect(
      FileSystemEntity.typeSync(
        path(InstagramStore.keyFile),
        followLinks: false,
      ),
      FileSystemEntityType.notFound,
    );
  }, skip: Platform.isWindows ? 'links need a permission there' : false);

  test('a folder that is not one is an error with a reason, as any other of '
      'the disk', () async {
    store.dir.parent.createSync(recursive: true);
    File(store.dir.path).writeAsStringSync('');
    for (final write in [
      () => store.connect(kFakeInstagramKey, _accounts),
      () => store.record(_record(1)),
    ]) {
      await expectLater(
        write(),
        throwsA(
          isA<FileSystemException>().having(
            (e) => e.message,
            'message',
            contains('non è una cartella vera'),
          ),
        ),
      );
    }
    expect(store.readKey(), isNull);
  });

  test('no model ever sees the key', () async {
    await store.connect(kFakeInstagramKey, _accounts);
    expect(gatewayKnownSecrets(home.path), contains(kFakeInstagramKey));
    expect(isGatewaySecretPath(path(InstagramStore.keyFile)), isTrue);
    // Even one never saved, pasted in the chat by mistake.
    for (final key in [kFakeInstagramKey, 'IGAA${'k1Z9' * 40}']) {
      expect(
        scrubSecretValues('usa $key qui', known: const []),
        isNot(contains(key)),
      );
      expect(
        scrubOutgoing('usa $key qui', known: const []),
        isNot(contains(key)),
      );
    }
  });
}

InstagramRecord _record(int i) => InstagramRecord(
  at: DateTime(2026, 12, 28, 10, i),
  username: 'casa.di.prova',
  kind: InstagramPostKind.story,
  fileName: '$i.mp4',
  caption: 'testo $i',
  link: Uri.parse('https://www.instagram.com/reel/$i/'),
  madeWithAi: true,
  fromChat: true,
  sha256: 'abc$i',
);

const _line =
    '{"at":"2026-12-28T09:00:00Z","username":"casa.di.prova","kind":"reel",'
    '"file":"x.mp4","link":"https://www.instagram.com/reel/x/"}';
