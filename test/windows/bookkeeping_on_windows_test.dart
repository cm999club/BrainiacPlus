// The files of `<project>/.brainiac/` on a real Windows machine (the
// windows-build workflow): the app joins its folders with `/`, Windows
// answers with `\`, and a path may hold both.
import 'dart:io';

import 'package:brainiac_plus/core/services/bookkeeping_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final skip = !Platform.isWindows ? 'only on Windows' : false;

  late Directory project;
  setUp(() => project = Directory.systemTemp.createTempSync('un progetto è '));
  tearDown(() => project.deleteSync(recursive: true));

  test('a file is written whichever way its path is spelled', () {
    final root = project.path;
    for (final path in [
      '$root/.brainiac/a.json',
      '$root\\.brainiac\\b.json',
      '${root.replaceAll('\\', '/')}/.brainiac/agents/c.md',
      '$root\\.brainiac/agents\\d.md',
    ]) {
      writeBookkeepingFile(path, 'uno');
      expect(File(path).readAsStringSync(), 'uno', reason: path);
      writeBookkeepingFile(path, 'due');
      expect(File(path).readAsStringSync(), 'due', reason: path);
    }
    expect(
      [
        for (final e in project.listSync(recursive: true))
          if (e is File) e.uri.pathSegments.last,
      ]..sort(),
      ['a.json', 'b.json', 'c.md', 'd.md'],
      reason: 'no temporary file stays',
    );
  }, skip: skip);

  test('a linked .brainiac is refused, whichever way its path is spelled', () {
    final elsewhere = Directory('${project.path}\\altrove')..createSync();
    Directory('${project.path}\\p').createSync();
    Link('${project.path}\\p\\.brainiac').createSync(elsewhere.path);
    for (final path in [
      '${project.path}/p/.brainiac/a.json',
      '${project.path}\\p\\.brainiac\\a.json',
      '${project.path}\\p\\.brainiac\\agents\\a.md',
    ]) {
      expect(
        () => writeBookkeepingFile(path, 'x'),
        throwsA(isA<ProjectFileWriteRefused>()),
        reason: path,
      );
    }
    expect(elsewhere.listSync(), isEmpty);
  }, skip: skip);

  test("the app's own state is refused", () {
    final before = appHomeDir;
    appHomeDir = () => project.path;
    addTearDown(() => appHomeDir = before);
    for (final path in [
      '${project.path}/.brainiac/approvals.json',
      '${project.path}\\.brainiac\\gateway\\x.token',
    ]) {
      expect(
        () => writeBookkeepingFile(path, 'x'),
        throwsA(isA<ProjectFileWriteRefused>()),
        reason: path,
      );
    }
  }, skip: skip);
}
