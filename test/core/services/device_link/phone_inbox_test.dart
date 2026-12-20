import 'dart:io';

import 'package:brainiac_plus/core/services/device_link/device_link_server.dart';
import 'package:brainiac_plus/core/services/device_link/phone_inbox.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('safeUploadName', () {
    test('solo l\'ultimo pezzo, niente punti in testa', () {
      expect(safeUploadName('../../.bashrc'), 'bashrc');
      expect(safeUploadName(r'C:\Users\a\VID 1.mp4'), 'VID 1.mp4');
      expect(safeUploadName('.gitignore'), 'gitignore');
      expect(safeUploadName('...'), 'file');
      expect(safeUploadName('   '), 'file');
    });

    test('caratteri che non si vedono o che girano il testo diventano _', () {
      expect(safeUploadName('foto\u202Egpj.exe'), 'foto_gpj.exe');
      expect(safeUploadName('a\u0000b\nc.mov'), 'a_b_c.mov');
      expect(safeUploadName('a:b*c?.mp4'), 'a_b_c_.mp4');
    });

    test('un nome lunghissimo si accorcia e tiene l\'estensione', () {
      final name = safeUploadName('${'x' * 300}.mp4');
      expect(name.length, 120);
      expect(name, endsWith('.mp4'));
    });
  });

  group('PhoneInbox', () {
    late Directory tmp;
    late String project;
    late PhoneInbox inbox;
    int? free;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('phone_inbox_');
      project = p.join(tmp.path, 'progetto');
      Directory(project).createSync();
      free = null;
      inbox = PhoneInbox(
        partsDir: p.join(tmp.path, 'home', '.brainiac', 'uploads'),
        freeBytes: (_) async => free,
        verdict: ({required missingBytes, required freeBytes}) =>
            freeBytes != null && missingBytes > freeBytes ? 'pieno' : null,
      );
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    Future<String> send(String name, List<int> bytes) async {
      final sink = await inbox.open(
        deviceId: 'd1',
        projectPath: project,
        name: name,
        size: bytes.length,
      );
      await sink.write(bytes);
      return sink.finish();
    }

    test('il file arriva in inbox/, con un .gitignore che lo tiene fuori '
        'da git', () async {
      final saved = await send('VID.mp4', [1, 2, 3]);
      expect(saved, 'inbox/VID.mp4');
      expect(File(p.join(project, 'inbox', 'VID.mp4')).readAsBytesSync(), [
        1,
        2,
        3,
      ]);
      expect(
        File(p.join(project, 'inbox', '.gitignore')).readAsStringSync(),
        phoneInboxGitignore,
      );
      // Il parziale non c'è più.
      expect(
        Directory(inbox.partsDir).listSync().whereType<File>().toList(),
        isEmpty,
      );
    });

    test('un nome che c\'è già non si sovrascrive', () async {
      await send('VID.mp4', [1]);
      expect(await send('VID.mp4', [2]), 'inbox/VID (2).mp4');
      expect(File(p.join(project, 'inbox', 'VID.mp4')).readAsBytesSync(), [1]);
    });

    test('un invio interrotto riprende da dove era arrivato', () async {
      final first = await inbox.open(
        deviceId: 'd1',
        projectPath: project,
        name: 'lungo.mov',
        size: 6,
      );
      expect(first.offset, 0);
      await first.write([1, 2, 3, 4]);
      await first.abandon();

      final again = await inbox.open(
        deviceId: 'd1',
        projectPath: project,
        name: 'lungo.mov',
        size: 6,
      );
      expect(again.offset, 4);
      await again.write([5, 6]);
      expect(await again.finish(), 'inbox/lungo.mov');
      expect(File(p.join(project, 'inbox', 'lungo.mov')).readAsBytesSync(), [
        1,
        2,
        3,
        4,
        5,
        6,
      ]);
    });

    test(
      'lo stesso nome da un altro telefono non riprende quel parziale',
      () async {
        final first = await inbox.open(
          deviceId: 'd1',
          projectPath: project,
          name: 'a.mov',
          size: 4,
        );
        await first.write([1, 2]);
        await first.abandon();
        final other = await inbox.open(
          deviceId: 'd2',
          projectPath: project,
          name: 'a.mov',
          size: 4,
        );
        expect(other.offset, 0);
        await other.abandon();
      },
    );

    test('più byte di quelli annunciati: rifiutati', () async {
      final sink = await inbox.open(
        deviceId: 'd1',
        projectPath: project,
        name: 'a.mov',
        size: 2,
      );
      expect(
        () => sink.write([1, 2, 3]),
        throwsA(
          isA<SessionRequestError>().having((e) => e.code, 'code', 'tooBig'),
        ),
      );
      await sink.abandon();
    });

    test('poco spazio: noSpace prima di aprire il file', () async {
      free = 10;
      expect(
        () => inbox.open(
          deviceId: 'd1',
          projectPath: project,
          name: 'a.mov',
          size: 100,
        ),
        throwsA(
          isA<SessionRequestError>().having((e) => e.code, 'code', 'noSpace'),
        ),
      );
    });

    test('inbox che è un link: rifiutata, mai seguita', () async {
      final elsewhere = Directory(p.join(tmp.path, 'altrove'))..createSync();
      Link(p.join(project, 'inbox')).createSync(elsewhere.path);
      expect(
        () => inbox.open(
          deviceId: 'd1',
          projectPath: project,
          name: 'a.mov',
          size: 1,
        ),
        throwsA(
          isA<SessionRequestError>().having((e) => e.code, 'code', 'refused'),
        ),
      );
      expect(elsewhere.listSync(), isEmpty);
    });
  });
}
