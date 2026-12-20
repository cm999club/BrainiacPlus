import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/craft_apps/project_craft_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ProjectCraftLink', () {
    test('round trip keeps the apps in order', () {
      const link = ProjectCraftLink(apps: ['vectorcraft', 'photocraft']);
      final back = ProjectCraftLink.fromJson(
        jsonDecode(jsonEncode(link.toJson())),
      );
      expect(back.apps, ['vectorcraft', 'photocraft']);
      expect(link.toJson(), {
        'schema': 1,
        'apps': ['vectorcraft', 'photocraft'],
      });
    });

    test('duplicates drop, unknown ids are kept apart', () {
      final link = ProjectCraftLink.fromJson({
        'schema': 1,
        'apps': ['photocraft', 'photocraft', 'nope'],
      });
      expect(link.apps, ['photocraft']);
      expect(link.unknown, ['nope']);
      expect(link.craftApps.map((a) => a.id), ['photocraft']);
    });

    test('unknown ids go back to disk, so a newer suite keeps them', () {
      final link = ProjectCraftLink.fromJson({
        'schema': 1,
        'apps': ['photocraft', 'nope'],
      });
      expect(link.toJson()['apps'], ['photocraft', 'nope']);
    });

    test('anything that is not the shape is no link', () {
      for (final bad in <Object?>[
        'x',
        null,
        42,
        {'schema': 1, 'apps': 'photocraft'},
        {
          'schema': 2,
          'apps': ['photocraft'],
        },
        {
          'apps': ['photocraft'],
        },
      ]) {
        expect(ProjectCraftLink.fromJson(bad).apps, isEmpty, reason: '$bad');
      }
    });

    test('withApp adds once, withoutApp removes', () {
      final link = ProjectCraftLink.empty
          .withApp('photocraft')
          .withApp('vectorcraft')
          .withApp('photocraft');
      expect(link.apps, ['photocraft', 'vectorcraft']);
      expect(link.withoutApp('photocraft').apps, ['vectorcraft']);
    });

    test('withApp refuses the launcher and unknown ids', () {
      expect(
        () => ProjectCraftLink.empty.withApp('artcraft-launcher'),
        throwsArgumentError,
      );
      expect(() => ProjectCraftLink.empty.withApp('nope'), throwsArgumentError);
    });
  });

  group('ProjectCraftLinkStore', () {
    late Directory project;
    const store = ProjectCraftLinkStore();

    setUp(() => project = Directory.systemTemp.createTempSync('craft_link_'));
    tearDown(() => project.deleteSync(recursive: true));

    test('a missing file is no link', () {
      expect(store.read(project.path).apps, isEmpty);
    });

    test('write then read gives the same link, in .brainiac/craft.json', () {
      const link = ProjectCraftLink(apps: ['gridcraft']);
      expect(store.write(project.path, link), isTrue);
      expect(
        store.fileFor(project.path).path,
        endsWith('.brainiac/craft.json'),
      );
      expect(store.read(project.path).apps, ['gridcraft']);
      expect(
        File('${store.fileFor(project.path).path}.tmp').existsSync(),
        isFalse,
      );
    });

    test('a hand-broken file reads as no link, and a write mends it', () {
      final file = store.fileFor(project.path)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('{not json');
      expect(store.read(project.path).apps, isEmpty);
      store.write(project.path, const ProjectCraftLink(apps: ['photocraft']));
      expect(jsonDecode(file.readAsStringSync())['apps'], ['photocraft']);
    });
  });
}
