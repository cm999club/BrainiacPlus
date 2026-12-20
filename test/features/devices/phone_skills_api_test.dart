import 'dart:io';

import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_session_api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  late PhoneSessionApi api;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('phone_skills_');
    final skills = Directory('${root.path}/.brainiac/skills')
      ..createSync(recursive: true);
    File('${skills.path}/release-notes.md').writeAsStringSync(
      '# Note di rilascio\n\nScrivi le note dalla storia dei commit.\n'
      'Usa l\'italiano.\n',
    );
    File('${skills.path}/vuota.md').writeAsStringSync('\n\n');
    File(
      '${skills.path}/lunga.md',
    ).writeAsStringSync('Prima riga\n${'x' * 9000}');
    api = PhoneSessionApi(
      projects: () async => [
        WorkspaceProject(
          name: 'rete7',
          path: root.path,
          hasLib: true,
          kind: ProjectKind.flutter,
        ),
      ],
      chatsDir: () async => root,
    );
  });
  tearDown(() => root.delete(recursive: true));

  test('skills.list: nome e prima riga, mai il corpo intero', () async {
    final r = await api.handle('skills.list', {'project': root.path});
    final list = [
      for (final s in r['skills'] as List) s as Map<String, Object?>,
    ];
    expect(
      [for (final s in list) s['name']],
      ['lunga', 'release-notes', 'vuota'],
    );
    final notes = list.firstWhere((s) => s['name'] == 'release-notes');
    expect(notes['description'], 'Note di rilascio');
    expect(notes.containsKey('content'), isFalse);
    final empty = list.firstWhere((s) => s['name'] == 'vuota');
    expect(empty['description'], '');
  });

  test('skills.list su chat globale (project null): elenco vuoto', () async {
    final r = await api.handle('skills.list', {'project': null});
    expect(r['skills'], isEmpty);
  });

  test('skills.get: corpo intero, tagliato a 8000 con un avviso', () async {
    final notes = await api.handle('skills.get', {
      'project': root.path,
      'name': 'release-notes',
    });
    expect(notes['name'], 'release-notes');
    expect(notes['content'], contains('Usa l\'italiano.'));
    expect(notes['truncated'], isFalse);

    final long = await api.handle('skills.get', {
      'project': root.path,
      'name': 'lunga',
    });
    expect((long['content'] as String).length, 8000);
    expect(long['truncated'], isTrue);
  });

  test('skills.get: nome che non c\'è o che esce dalla cartella è '
      'unknownSkill', () async {
    for (final name in ['assente', '../../etc/passwd', '']) {
      try {
        await api.handle('skills.get', {'project': root.path, 'name': name});
        fail('doveva essere rifiutato: $name');
      } on PhoneApiError catch (e) {
        expect(e.code, 'unknownSkill');
      }
    }
  });

  test('skills.get su un progetto fuori elenco: badProject', () async {
    try {
      await api.handle('skills.get', {
        'project': '/altrove',
        'name': 'release-notes',
      });
      fail('doveva essere rifiutato');
    } on PhoneApiError catch (e) {
      expect(e.code, 'badProject');
    }
  });

  test(
    'un link dentro la cartella delle skill non si legge né si elenca',
    () async {
      final dir = Directory('${root.path}/.brainiac/skills');
      Link('${dir.path}/leak.md').createSync('/etc/hostname');
      final r = await api.handle('skills.list', {'project': root.path});
      final names = [for (final s in r['skills'] as List) (s as Map)['name']];
      expect(names, isNot(contains('leak')));
      try {
        await api.handle('skills.get', {'project': root.path, 'name': 'leak'});
        fail('un link non doveva aprirsi');
      } on PhoneApiError catch (e) {
        expect(e.code, 'unknownSkill');
      }
    },
  );

  test('una cartella skills che è un link: nessuna skill', () async {
    final other = await Directory.systemTemp.createTemp('skills_other_');
    addTearDown(() => other.delete(recursive: true));
    File('${other.path}/x.md').writeAsStringSync('Segreto');
    Directory('${root.path}/.brainiac/skills').deleteSync(recursive: true);
    Link('${root.path}/.brainiac/skills').createSync(other.path);
    final r = await api.handle('skills.list', {'project': root.path});
    expect(r['skills'], isEmpty);
  });

  test('il nome dell\'elenco è quello che «Usa» riceve: un file con '
      'maiuscole si apre', () async {
    File(
      '${root.path}/.brainiac/skills/Deploy.md',
    ).writeAsStringSync('# Deploy\nPubblica.');
    final r = await api.handle('skills.list', {'project': root.path});
    final names = [for (final s in r['skills'] as List) (s as Map)['name']];
    expect(names, contains('Deploy'));
    final body = await api.handle('skills.get', {
      'project': root.path,
      'name': 'Deploy',
    });
    expect(body['content'], contains('Pubblica.'));
    expect(body['name'], 'Deploy');
  });
}
