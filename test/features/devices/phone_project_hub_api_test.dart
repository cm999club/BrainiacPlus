import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_project_hub.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_session_api.dart';
import 'package:flutter_test/flutter_test.dart';

final _png1x1 = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

const _fixtures = 'mobile/brainiacplus_ios/Tests/BrainiacLinkTests/Fixtures';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Directory project;
  late PhoneSessionApi api;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('phone_hub_');
    project = Directory('${root.path}/manifesto')..createSync();
    api = PhoneSessionApi(
      projects: () async => [
        WorkspaceProject(
          name: 'manifesto',
          givenTitle: 'Manifesto del festival',
          path: project.path,
          description: 'Poster per il festival',
          hasLib: false,
          kind: ProjectKind.flutter,
        ),
      ],
      chatsDir: () async => root,
      hub: PhoneProjectHub(
        offLimits: (_) => false,
        scrub: (text, _) => text.replaceAll('sk-segreto', '[nascosto]'),
      ),
      gitFacts: (_) async => (changes: 3, ahead: 1),
    );
  });
  tearDown(() => root.delete(recursive: true));

  File write(String rel, Object content) {
    final f = File('${project.path}/$rel')..createSync(recursive: true);
    if (content is String) {
      f.writeAsStringSync(content);
    } else {
      f.writeAsBytesSync(content as List<int>);
    }
    return f;
  }

  test('project.overview: app collegate, cartelle, recenti, git', () async {
    write('.brainiac/craft.json', '{"schema":1,"apps":["photocraft","nope"]}');
    write('.brainiac/skills/poster.md', '# Poster\n');
    write('inbox/foto.jpg', 'x');
    write('exports/poster.png', 'x');
    write('brief.md', '# Brief');
    write('.env', 'KEY=1');
    write('node_modules/pkg/index.js', 'x');
    final r = await api.handle('project.overview', {'project': project.path});
    expect(r['name'], 'Manifesto del festival');
    expect(r['kind'], 'flutter');
    expect(r['description'], 'Poster per il festival');
    expect(r['craftApps'], [
      {'id': 'photocraft', 'name': 'PhotoCraft', 'label': isA<String>()},
    ]);
    expect(r['folders'], [
      {'name': 'inbox', 'files': 1},
      {'name': 'exports', 'files': 1},
    ]);
    final recent = [for (final f in r['recent'] as List) (f as Map)['path']];
    expect(recent, containsAll(['brief.md', 'inbox/foto.jpg']));
    expect(recent, isNot(contains('.env')));
    expect(recent.where((p) => '$p'.startsWith('node_modules')), isEmpty);
    expect(r['skills'], 1);
    expect(r['git'], {'changes': 3, 'ahead': 1});
  });

  test('project.files: cartelle prima, niente nascosti, chiavi né link', () {
    write('brief.md', '# Brief');
    write('assets/a.png', 'x');
    write('.env', 'K=1');
    write('release.keystore', 'x');
    write('key.properties', 'x');
    Link('${project.path}/fuori').createSync(root.path);
    return api.handle('project.files', {'project': project.path}).then((r) {
      final names = [for (final e in r['entries'] as List) (e as Map)['name']];
      expect(names, ['assets', 'brief.md']);
      expect(r['dir'], '');
      expect(r['truncated'], false);
    });
  });

  test('project.files dentro una cartella', () async {
    write('assets/logo/a.svg', '<svg/>');
    final r = await api.handle('project.files', {
      'project': project.path,
      'dir': 'assets/logo',
    });
    expect(r['dir'], 'assets/logo');
    expect((r['entries'] as List).single, containsPair('type', 'text'));
  });

  test('le fixture dell\'iPhone hanno i campi che il computer manda', () async {
    Map result(String name) =>
        ((jsonDecode(File('$_fixtures/$name.json').readAsStringSync())
                as Map)['message']
            as Map)['result'];
    write('exports/bozze/a.txt', 'x');
    write('exports/poster.md', '# Poster');
    final files = await api.handle('project.files', {
      'project': project.path,
      'dir': 'exports',
    });
    final wanted = result('session_project_files');
    expect(files.keys, unorderedEquals(wanted.keys));
    for (final (i, e) in (files['entries'] as List).indexed) {
      expect((e as Map).keys, (wanted['entries'][i] as Map).keys);
    }

    final file = await api.handle('project.file', {
      'project': project.path,
      'path': 'exports/poster.md',
    });
    expect(file.keys, unorderedEquals(result('session_project_file').keys));
  });

  for (final bad in [
    '../manifesto',
    '/etc',
    'assets/../..',
    '.git',
    '.brainiac/craft.json',
    'a\\b',
    'fuori',
    'fuori/x',
  ]) {
    test('un percorso che esce o si nasconde è rifiutato: $bad', () async {
      write('assets/a.png', 'x');
      write('.brainiac/craft.json', '{}');
      Directory('${project.path}/.git').createSync();
      Link('${project.path}/fuori').createSync(root.path);
      await expectLater(
        api.handle('project.file', {'project': project.path, 'path': bad}),
        throwsA(
          isA<PhoneApiError>().having(
            (e) => e.code,
            'code',
            anyOf('badPath', 'notFound'),
          ),
        ),
      );
    });
  }

  test('la chat libera non ha un hub', () async {
    await expectLater(
      api.handle('project.overview', {'project': null}),
      throwsA(isA<PhoneApiError>()),
    );
  });

  test('ciò che il PC non legge mai resta chiuso', () async {
    final closed = PhoneSessionApi(
      projects: () async => [
        WorkspaceProject(name: 'm', path: project.path, hasLib: false),
      ],
      chatsDir: () async => root,
      hub: PhoneProjectHub(offLimits: (p) => p.endsWith('/segreti')),
    );
    write('segreti/a.txt', 'x');
    await expectLater(
      closed.handle('project.files', {
        'project': project.path,
        'dir': 'segreti',
      }),
      throwsA(isA<PhoneApiError>()),
    );
  });

  test('project.file: un testo arriva filtrato e tagliato', () async {
    write('note.md', 'chiave sk-segreto\n${'a' * 20000}');
    final r = await api.handle('project.file', {
      'project': project.path,
      'path': 'note.md',
    });
    expect(r['type'], 'text');
    expect(r['text'], startsWith('chiave [nascosto]'));
    expect(r['truncated'], true);
    expect(r.keys, isNot(contains('image')));
  });

  test('project.file: un\'immagine arriva come miniatura PNG', () async {
    write('exports/poster.png', _png1x1);
    final r = await api.handle('project.file', {
      'project': project.path,
      'path': 'exports/poster.png',
    });
    final image = r['image'] as Map<String, Object?>;
    expect(image['contentType'], 'image/png');
    expect(image['width'], 1);
    expect(r['path'], 'exports/poster.png');
  });

  test('project.file: un\'immagine rotta non rompe la risposta', () async {
    write('rotta.png', 'non sono un png');
    final r = await api.handle('project.file', {
      'project': project.path,
      'path': 'rotta.png',
    });
    expect(r['unreadable'], true);
  });

  test('una cartella non è un file', () async {
    write('assets/a.png', 'x');
    await expectLater(
      api.handle('project.file', {'project': project.path, 'path': 'assets'}),
      throwsA(isA<PhoneApiError>()),
    );
  });
}
