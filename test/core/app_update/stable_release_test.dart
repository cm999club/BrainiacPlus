// Una stabile si prepara dal workflow, con la versione del pubspec e le note
// scritte prima: qui si prova lo script che la lascia partire, e che ciò che
// pubblica resti una bozza.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final version = RegExp(
    r'^version: *([0-9.]+)\+',
    multiLine: true,
  ).firstMatch(File('pubspec.yaml').readAsStringSync())![1]!;

  Future<ProcessResult> ask(String pubspec, List<String> tags) async {
    final dir = Directory.systemTemp.createTempSync('stable_version');
    addTearDown(() => dir.deleteSync(recursive: true));
    final list = File('${dir.path}/tags')
      ..writeAsStringSync([for (final t in tags) 'abc\trefs/tags/$t\n'].join());
    return Process.run('/bin/bash', [
      '-c',
      r'tool/packaging/stable_version.sh "$1" < "$2"',
      'ask',
      pubspec,
      list.path,
    ]);
  }

  group('la versione della stabile', () {
    test('è quella del pubspec, se è nuova e ha le note', () async {
      final r = await ask('$version+99', ['v0.9.0', 'v99.0.0-beta.3']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect('${r.stdout}'.trim(), version);
    });

    test('non esce due volte, né più vecchia', () async {
      for (final tag in ['v$version', 'v99.0.0']) {
        final r = await ask(version, ['v0.9.0', tag]);
        expect(r.exitCode, 1, reason: tag);
        expect('${r.stdout}', isEmpty);
        expect('${r.stderr}', contains('non è più nuova'));
      }
    });

    test('senza note non parte', () async {
      final r = await ask('98.0.0+1', ['v$version']);
      expect(r.exitCode, 1);
      expect('${r.stderr}', contains('docs/releases/v98.0.0.md'));
    });
  }, skip: Platform.isWindows ? 'the workflow runs it on Linux' : false);

  test('il workflow lascia una bozza, con tutti i file', () {
    final text = File(
      '.github/workflows/beta-release.yml',
    ).readAsStringSync().replaceAll('\r\n', '\n');
    final stable = text.substring(
      text.indexOf(r'if [ "$STABLE" = true ]; then', text.indexOf('publish:')),
      text.indexOf('exit 0'),
    );
    expect(stable, contains('--draft'));
    for (final file in [
      'brainiac-plus_amd64.deb',
      'brainiac-plus-linux-x64.tar.gz',
      'brainiac-plus-macos.zip',
      'brainiac-plus-windows-x64-setup.exe',
      'brainiac-plus-windows-x64-unsigned.zip',
    ]) {
      expect(stable, contains(file));
    }
  });
}
