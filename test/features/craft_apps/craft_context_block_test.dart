import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/services/project_context.dart';
import 'package:brainiac_plus/features/craft_apps/craft_context_block.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/project_craft_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const project = '/home/u/sviluppo/sito';
  const installed = {
    'photocraft': CraftInstall(version: '1.4.0', installation: 'user'),
  };

  group('craftContextBlock', () {
    test('no linked app, no block', () {
      expect(
        craftContextBlock(
          project,
          link: ProjectCraftLink.empty,
          installed: installed,
          agentServers: const {'photocraft'},
          roots: const ['/home/u/sviluppo'],
        ),
        '',
      );
    });

    test('one line per app, then where to save', () {
      final block = craftContextBlock(
        project,
        link: const ProjectCraftLink(apps: ['photocraft', 'vectorcraft']),
        installed: installed,
        agentServers: const {'photocraft'},
        roots: const ['/home/u/sviluppo'],
      );
      final photo = craftAppById('photocraft')!;
      final vector = craftAppById('vectorcraft')!;
      expect(
        block,
        'CRAFT APPS (linked to this project):\n'
        '- photocraft (${photo.name}, ${photo.labelIt}): installata 1.4.0; '
        'strumenti: attivi\n'
        '- vectorcraft (${vector.name}, ${vector.labelIt}): non installata; '
        'strumenti: spenti\n'
        'Files: save inside $project/assets/ or exports/.',
      );
    });

    test('an installed app whose server is off has its tools off', () {
      final block = craftContextBlock(
        project,
        link: const ProjectCraftLink(apps: ['photocraft']),
        installed: installed,
        agentServers: const {},
        roots: const ['/home/u/sviluppo'],
      );
      expect(block, contains('installata 1.4.0; strumenti: spenti'));
    });

    test('a project outside every granted folder says so', () {
      final block = craftContextBlock(
        '/opt/altrove/sito',
        link: const ProjectCraftLink(apps: ['photocraft']),
        installed: installed,
        agentServers: const {'photocraft'},
        roots: const ['/home/u/sviluppo'],
      );
      expect(block, contains('Attenzione: le app non vedono questa cartella'));
    });

    test('an app that is on brings the road to a finished file', () {
      String of({required bool on, String at = project}) => craftContextBlock(
        at,
        link: const ProjectCraftLink(apps: ['designcraft']),
        installed: const {
          'designcraft': CraftInstall(version: '0.23.0', installation: 'user'),
        },
        agentServers: {if (on) 'designcraft'},
        roots: const ['/home/u/sviluppo'],
      );
      expect(of(on: true), contains('file.exportPdf'));
      expect(of(on: true).length, lessThan(2200));
      expect(of(on: false), isNot(contains('file.exportPdf')));
      // Where the app can not see the folder, a saved file is lost.
      expect(
        of(on: true, at: '/opt/altrove/sito'),
        isNot(contains('file.exportPdf')),
      );
    });

    test('no known roots yet: no warning', () {
      final block = craftContextBlock(
        '/opt/altrove/sito',
        link: const ProjectCraftLink(apps: ['photocraft']),
        installed: installed,
        agentServers: const {'photocraft'},
        roots: const [],
      );
      expect(block, isNot(contains('Attenzione')));
    });

    test('twelve linked apps stay within 600 characters', () {
      var link = ProjectCraftLink.empty;
      for (final app in craftSuite) {
        link = link.withApp(app.id);
      }
      final block = craftContextBlock(
        project,
        link: link,
        installed: installed,
        agentServers: const {'photocraft'},
        roots: const ['/home/u/sviluppo'],
      );
      expect(block.length, lessThanOrEqualTo(kCraftContextMaxChars));
      expect(block, contains('…[altre app omesse]'));
      expect(block, startsWith('CRAFT APPS (linked to this project):'));
      expect(block, contains('Files: save inside'));
    });
  });

  group('in the project context', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('craft_ctx_'));
    tearDown(() {
      CraftContextSnapshot.current = CraftContextSnapshot.empty;
      dir.deleteSync(recursive: true);
    });

    test('a linked project tells the agent its apps, from the snapshot', () {
      const ProjectCraftLinkStore().write(
        dir.path,
        const ProjectCraftLink(apps: ['photocraft']),
      );
      CraftContextSnapshot.current = CraftContextSnapshot(
        installed: installed,
        agentServers: const {'photocraft'},
        roots: [dir.parent.path],
      );
      final context = projectAssistantContext(dir.path);
      expect(context, contains('CRAFT APPS (linked to this project):'));
      expect(context, contains('strumenti: attivi'));
    });

    test('before the first read of the suite, states are not claimed', () {
      // Il server MCP compone lo stesso contesto fuori dall'app: lì non c'è
      // nessuna lettura di flatpak, e «non installata» sarebbe falso.
      const ProjectCraftLinkStore().write(
        dir.path,
        const ProjectCraftLink(apps: ['photocraft']),
      );
      final context = projectAssistantContext(dir.path);
      expect(context, contains('- photocraft ('));
      expect(context, isNot(contains('non installata')));
      expect(context, isNot(contains('strumenti:')));
    });

    test('an unlinked project has no Craft block', () {
      expect(projectAssistantContext(dir.path), isNot(contains('CRAFT APPS')));
    });
  });
}
