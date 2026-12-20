import 'dart:io';

import 'package:brainiac_plus/features/devices/relay_worker_kit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('relay_kit_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<String> fromRepo(String file) =>
      File(p.join('relay', file)).readAsString();

  test('every worker file exists in relay/ and is a pubspec asset', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    for (final file in kRelayWorkerFiles) {
      expect(File(p.join('relay', file)).existsSync(), isTrue, reason: file);
      final listed =
          pubspec.contains('- relay/$file') ||
          pubspec.contains('- relay/${p.dirname(file)}/');
      expect(listed, isTrue, reason: '$file is not an asset');
    }
  });

  test('the folder sits in the home, outside ~/.brainiac', () {
    expect(relayWorkerFolder(home: '/home/ada'), '/home/ada/brainiac-relay');
  });

  test('the commands go in order: deps, login, deploy', () {
    expect(relayWorkerCommands('/home/ada/brainiac-relay').split('\n'), [
      "cd '/home/ada/brainiac-relay'",
      'npm ci',
      'npx wrangler login',
      'npx wrangler deploy',
    ]);
  });

  test('writes the worker files and leaves the rest alone', () async {
    final folder = p.join(tmp.path, 'brainiac-relay');
    Directory(p.join(folder, 'node_modules')).createSync(recursive: true);
    final mine = File(p.join(folder, 'note.txt'))..writeAsStringSync('mia');
    File(p.join(folder, 'wrangler.toml')).writeAsStringSync('vecchio');

    await prepareRelayWorker(folder, fromRepo);

    for (final file in kRelayWorkerFiles) {
      expect(
        File(p.join(folder, file)).readAsStringSync(),
        await fromRepo(file),
        reason: file,
      );
    }
    expect(mine.readAsStringSync(), 'mia');
    expect(Directory(p.join(folder, 'node_modules')).existsSync(), isTrue);
  });

  test('refuses a folder that is a link', () async {
    final real = Directory(p.join(tmp.path, 'altrove'))..createSync();
    final link = Link(p.join(tmp.path, 'brainiac-relay'))
      ..createSync(real.path);
    await expectLater(
      prepareRelayWorker(link.path, fromRepo),
      throwsA(isA<FileSystemException>()),
    );
    expect(real.listSync(), isEmpty);
  });

  test('refuses a worker file that is a link', () async {
    final folder = Directory(p.join(tmp.path, 'brainiac-relay'))..createSync();
    final victim = File(p.join(tmp.path, 'bashrc'))..writeAsStringSync('x');
    Link(p.join(folder.path, 'package.json')).createSync(victim.path);
    await expectLater(
      prepareRelayWorker(folder.path, fromRepo),
      throwsA(isA<FileSystemException>()),
    );
    expect(victim.readAsStringSync(), 'x');
  });
}
