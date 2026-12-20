import 'dart:io';

import 'package:brainiac_plus/features/craft_apps/project_craft_link.dart';
import 'package:brainiac_plus/features/craft_apps/providers/project_craft_provider.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const store = ProjectCraftLinkStore();
  late Directory project;
  late List<String> enabled;

  setUp(() {
    project = Directory.systemTemp.createTempSync('craft_ctrl_');
    enabled = [];
  });
  tearDown(() => project.deleteSync(recursive: true));

  ProjectCraftController controller({Future<void> Function(String)? enable}) =>
      ProjectCraftController(
        project.path,
        enable: enable ?? (id) async => enabled.add(id),
      );

  /// `.brainiac` as a FILE: the folder cannot be created, so the write
  /// fails even for root (no chmod needed).
  void breakDisk() {
    final dir = Directory('${project.path}/.brainiac');
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    File('${project.path}/.brainiac').writeAsStringSync('not a folder');
  }

  group('when .brainiac/craft.json cannot be written', () {
    test('link leaves the state alone, says false, enables nothing', () async {
      breakDisk();
      final c = controller();
      expect(await c.link('photocraft'), isFalse);
      expect(c.state.apps, isEmpty);
      expect(enabled, isEmpty);
    });

    test('unlink leaves the state alone and says false', () async {
      store.write(project.path, const ProjectCraftLink(apps: ['photocraft']));
      final c = controller();
      expect(c.state.apps, ['photocraft']);
      breakDisk();
      expect(await c.unlink('photocraft'), isFalse);
      expect(c.state.apps, ['photocraft']);
    });
  });

  group('when the disk says yes', () {
    test('link updates state and file, then enables the app', () async {
      final c = controller();
      expect(await c.link('photocraft'), isTrue);
      expect(c.state.apps, ['photocraft']);
      expect(store.read(project.path).apps, ['photocraft']);
      expect(enabled, ['photocraft']);
    });

    test('an already linked app writes nothing and still enables', () async {
      store.write(project.path, const ProjectCraftLink(apps: ['photocraft']));
      final c = controller();
      breakDisk();
      expect(await c.link('photocraft'), isTrue);
      expect(enabled, ['photocraft']);
    });

    test('unlink of an app not linked writes nothing, says true', () async {
      store.write(project.path, const ProjectCraftLink(apps: ['vectorcraft']));
      final c = controller();
      breakDisk();
      expect(await c.unlink('photocraft'), isTrue);
      expect(c.state.apps, ['vectorcraft']);
    });

    test('unlink updates state and file', () async {
      store.write(
        project.path,
        const ProjectCraftLink(apps: ['photocraft', 'vectorcraft']),
      );
      final c = controller();
      expect(await c.unlink('photocraft'), isTrue);
      expect(c.state.apps, ['vectorcraft']);
      expect(store.read(project.path).apps, ['vectorcraft']);
    });

    test('an enable error still reaches the caller, link kept', () async {
      final c = controller(enable: (_) async => throw StateError('spento'));
      await expectLater(c.link('photocraft'), throwsStateError);
      expect(c.state.apps, ['photocraft']);
      expect(store.read(project.path).apps, ['photocraft']);
    });
  });
}
