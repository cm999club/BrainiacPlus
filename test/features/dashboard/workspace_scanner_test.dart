import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('ws_scan'));
  tearDown(() => root.deleteSync(recursive: true));

  void makeApp(String name, {bool withLib = true, String? description}) {
    final dir = Directory('${root.path}/$name')..createSync(recursive: true);
    File('${dir.path}/pubspec.yaml').writeAsStringSync(
      'name: $name\n${description != null ? 'description: $description\n' : ''}',
    );
    if (withLib) {
      Directory('${dir.path}/lib').createSync();
      File('${dir.path}/lib/main.dart').writeAsStringSync('void main() {}');
    }
  }

  test('lists each subdirectory that holds a pubspec as a project', () async {
    makeApp('rainbow_arc', description: 'A rainbow demo');
    makeApp('hello_word');

    final projects = await WorkspaceScanner(root.path).scan();

    expect(
      projects.map((p) => p.name),
      containsAll(['rainbow_arc', 'hello_word']),
    );
    final rainbow = projects.firstWhere((p) => p.name == 'rainbow_arc');
    expect(rainbow.description, 'A rainbow demo');
    expect(rainbow.hasLib, isTrue);
    expect(rainbow.path, '${root.path}/rainbow_arc');
  });

  test('a description the user saved wins over the pubspec one', () async {
    makeApp('gym', description: 'Pubspec text');
    File('${root.path}/gym/.brainiac/description.md')
      ..createSync(recursive: true)
      ..writeAsStringSync('Gestionale\n');

    final projects = await WorkspaceScanner(root.path).scan();

    expect(projects.single.description, 'Gestionale');
  });

  test('a cleared description is none, not the pubspec one; a template '
      'pubspec description is none too', () async {
    makeApp('cleared', description: 'Pubspec text');
    File('${root.path}/cleared/.brainiac/description.md')
      ..createSync(recursive: true)
      ..writeAsStringSync('  \n');
    makeApp('stock', description: 'A new Flutter project.');

    final projects = await WorkspaceScanner(root.path).scan();

    expect(projects.firstWhere((p) => p.name == 'cleared').description, isNull);
    expect(projects.firstWhere((p) => p.name == 'stock').description, isNull);
  });

  test(
    'a project says what it makes, and whether it is made of files',
    () async {
      void write(String name, Map<String, Object?> says) =>
          ProjectManifest.fileFor('${root.path}/$name')
            ..createSync(recursive: true)
            ..writeAsStringSync(
              jsonEncode({
                'schema': ProjectManifest.schemaVersion,
                'kind': 'generic',
                ...says,
              }),
            );
      write('reel', {
        'type': 'creative',
        'recipe': 'creative.video',
        'outcome': 'reel',
      });
      write('bot', {'type': 'bot', 'recipe': 'bot.telegram'});
      makeApp('by_hand');

      final projects = {
        for (final p in await WorkspaceScanner(root.path).scan()) p.name: p,
      };

      expect(projects['reel']!.outcome?.id, 'reel');
      expect(projects['reel']!.madeOfFiles, isTrue);
      expect(projects['bot']!.outcome?.id, 'telegram-bot');
      expect(projects['bot']!.madeOfFiles, isFalse);
      expect(projects['by_hand']!.outcome, isNull);
      expect(projects['by_hand']!.madeOfFiles, isFalse);
    },
  );

  test('ignores plain folders without a pubspec', () async {
    Directory('${root.path}/not_an_app').createSync();
    makeApp('real_app');

    final projects = await WorkspaceScanner(root.path).scan();

    expect(projects.map((p) => p.name), ['real_app']);
  });

  test('results are sorted by name', () async {
    makeApp('zebra');
    makeApp('alpha');

    final projects = await WorkspaceScanner(root.path).scan();

    expect(projects.map((p) => p.name), ['alpha', 'zebra']);
  });

  test('a missing workspace yields an empty list', () async {
    final projects = await WorkspaceScanner('${root.path}/nope').scan();
    expect(projects, isEmpty);
  });

  test('a root reached through a symlink lists each project once', () async {
    // ~/dev -> ~/sviluppo: both roots hold the same folder under two paths.
    makeApp('sviluppo_app');
    Link('${root.path}/dev').createSync(root.path);

    final projects = await WorkspaceScanner.roots([
      root.path,
      '${root.path}/dev',
    ]).scan();

    expect(projects.map((p) => p.name), ['sviluppo_app']);
  });

  test('scans multiple roots and merges their projects', () async {
    // A second root (e.g. ~/sviluppo) alongside the sandbox.
    final other = Directory.systemTemp.createTempSync('ws_scan_other');
    addTearDown(() => other.deleteSync(recursive: true));
    Directory('${other.path}/sideproject').createSync();
    File(
      '${other.path}/sideproject/pubspec.yaml',
    ).writeAsStringSync('name: sideproject\n');
    makeApp('sandbox_app');

    final projects = await WorkspaceScanner.roots([
      root.path,
      other.path,
      '${root.path}/does_not_exist', // a missing root is skipped, not fatal
    ]).scan();

    expect(
      projects.map((p) => p.name),
      containsAll(['sandbox_app', 'sideproject']),
    );
  });

  test('the name the person gave, else the folder\'s', () async {
    makeApp('caffe_del_mattino');
    makeApp('senza_nome');
    const ProjectManifest(
      type: 'app',
      recipe: 'app.flutter',
      kind: ProjectKind.flutter,
      title: 'Caffè del mattino',
    ).save('${root.path}/caffe_del_mattino');

    final projects = await WorkspaceScanner(root.path).scan();

    expect(projects.map((p) => (p.name, p.title)), [
      ('caffe_del_mattino', 'Caffè del mattino'),
      ('senza_nome', 'senza_nome'),
    ]);
  });
}
