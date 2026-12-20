import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/brand_hub/brand_assets.dart';
import 'package:brainiac_plus/core/brand_hub/brand_assets_editor.dart';
import 'package:brainiac_plus/core/services/bookkeeping_io.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_memory_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Review merge-2, links-2, links-7: the temporary file is opened once and
/// never again by path; the brand kit and the identity never follow a link.
void main() {
  late String? Function() previousHome;
  late Directory base;
  late Directory home;
  late Directory project;
  late File key;
  const keyText = 'AGE-SECRET-KEY-FAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKE\n';

  int modeOf(String path) => File(path).statSync().mode & 0x1ff;

  setUp(() {
    base = Directory.systemTemp.createTempSync('bk_onefd');
    home = Directory('${base.path}/home')..createSync();
    previousHome = appHomeDir;
    appHomeDir = () => home.path;
    Directory('${home.path}/.brainiac/env_vault').createSync(recursive: true);
    key = File('${home.path}/.brainiac/env_vault/key.txt')
      ..writeAsStringSync(keyText);
    Process.runSync('chmod', ['600', key.path]);
    project = Directory('${home.path}/sviluppo/p')..createSync(recursive: true);
  });

  tearDown(() {
    debugBookkeepingAfterWrite = null;
    debugBookkeepingAfterOpen = null;
    debugBookkeepingAfterFolder = null;
    debugBookkeepingBeforeCleanup = null;
    debugBrandAfterSourceOpen = null;
    debugBrandAfterPickCheck = null;
    debugBookkeepingBeforeRename = null;
    debugBookkeepingBeforeOpen = null;
    debugBookkeepingBeforePin = null;
    debugBrandBeforeSourceOpen = null;
    appHomeDir = previousHome;
    base.deleteSync(recursive: true);
  });

  group('the temporary file is swapped for a link at the worst moment', () {
    test('the key is untouched, the save refused, memory.md no link', () {
      final memory = File('${project.path}/.brainiac/memory.md')
        ..createSync(recursive: true)
        ..writeAsStringSync('- old\n');
      Process.runSync('chmod', ['644', memory.path]);
      debugBookkeepingAfterWrite = (tmpPath) {
        File(tmpPath).deleteSync();
        Link(tmpPath).createSync(key.path);
      };
      expect(
        () => const ProjectMemoryService().append(project.path, 'fact'),
        throwsA(isA<ProjectFileWriteRefused>()),
      );
      expect(key.readAsStringSync(), keyText);
      expect(modeOf(key.path), 0x180);
      expect(
        FileSystemEntity.typeSync(memory.path, followLinks: false),
        FileSystemEntityType.file,
      );
      expect(memory.readAsStringSync(), '- old\n');
      final left = Directory(
        '${project.path}/.brainiac',
      ).listSync().map((e) => e.path.split('/').last).toList();
      expect(left, ['memory.md']);
    });
  });

  List<String> names(Directory d) =>
      d.listSync().map((e) => e.path.split('/').last).toList()..sort();

  void swapForKeyLink(String tmpPath) {
    File(tmpPath).deleteSync();
    Link(tmpPath).createSync(key.path);
  }

  group('the temporary file lives in a private folder, pinned at open', () {
    File memoryFile() => File('${project.path}/.brainiac/memory.md')
      ..createSync(recursive: true)
      ..writeAsStringSync('- old\n');

    test('a link planted at the temp name before the open is refused', () {
      final memory = memoryFile();
      debugBookkeepingAfterFolder = (tmpPath) =>
          Link(tmpPath).createSync(key.path);
      expect(
        () => writeBookkeepingFile(memory.path, 'NEW TEXT'),
        throwsA(isA<ProjectFileWriteRefused>()),
      );
      expect(key.readAsStringSync(), keyText);
      expect(modeOf(key.path), 0x180);
      expect(memory.readAsStringSync(), '- old\n');
      expect(names(memory.parent), ['memory.md']);
    });

    test('the cleanup does not walk into what a racer put in the folder', () {
      final memory = memoryFile();
      String? dir;
      debugBookkeepingBeforeCleanup = (d) {
        dir = d;
        File('$d/a/decoy')
          ..createSync(recursive: true)
          ..writeAsStringSync('racer');
      };
      writeBookkeepingFile(memory.path, 'NEW');
      expect(File('$dir/a/decoy').existsSync(), isTrue);
      Directory(dir!).deleteSync(recursive: true);
    });

    test('a link put in the private folder is never walked by the cleanup', () {
      final memory = memoryFile();
      final vault = key.parent;
      debugBookkeepingBeforeCleanup = (dir) =>
          Link('$dir/vault').createSync(vault.path);
      try {
        writeBookkeepingFile(memory.path, 'NEW');
      } on Object {
        // Finished or refused: either way the vault stays.
      }
      expect(key.existsSync(), isTrue);
      expect(key.readAsStringSync(), keyText);
    });

    test('a swap at the moment of creation never reaches the key', () {
      final memory = memoryFile();
      debugBookkeepingAfterOpen = swapForKeyLink;
      expect(
        () => writeBookkeepingFile(memory.path, 'NEW TEXT'),
        throwsA(isA<ProjectFileWriteRefused>()),
      );
      expect(key.readAsStringSync(), keyText);
      expect(memory.readAsStringSync(), '- old\n');
      expect(names(memory.parent), ['memory.md']);
    });

    test('a swap just before the rename is refused after it, no link left', () {
      final memory = memoryFile();
      debugBookkeepingBeforeRename = swapForKeyLink;
      expect(
        () => writeBookkeepingFile(memory.path, 'NEW TEXT'),
        throwsA(isA<ProjectFileWriteRefused>()),
      );
      expect(key.readAsStringSync(), keyText);
      expect(
        FileSystemEntity.typeSync(memory.path, followLinks: false),
        isNot(FileSystemEntityType.link),
      );
      expect(names(memory.parent), isNot(contains(startsWith('.bk-'))));
    });

    // Review merge-2-rename-redirect: after the write, a racer moves the
    // private folder into a secret folder and swaps `.brainiac` for a link
    // to it. A rename by path would land memory.md there and report success.
    test('.bk- moved and .brainiac linked after the write: nothing lands '
        'in the secret folder, the save is refused', () {
      memoryFile();
      final vault = key.parent;
      final brainiac = '${project.path}/.brainiac';
      debugBookkeepingBeforeRename = (tmpPath) {
        final bk = File(tmpPath).parent;
        bk.renameSync('${vault.path}/${bk.path.split('/').last}');
        Directory(brainiac).renameSync('$brainiac-moved');
        Link(brainiac).createSync(vault.path);
      };
      expect(
        () => const ProjectMemoryService().append(project.path, 'fatto'),
        throwsA(isA<ProjectFileWriteRefused>()),
      );
      expect(key.readAsStringSync(), keyText);
      expect(modeOf(key.path), 0x180);
      final inVault = vault
          .listSync(recursive: true, followLinks: false)
          .whereType<File>()
          .map((f) => f.path.split('/').last)
          .toList();
      expect(inVault, ['key.txt']);
      final kept = '$brainiac-moved/memory.md';
      expect(
        FileSystemEntity.typeSync(kept, followLinks: false),
        FileSystemEntityType.file,
      );
      expect(File(kept).readAsStringSync(), '- old\n');
      expect(
        FileSystemEntity.typeSync(
          '${vault.path}/memory.md',
          followLinks: false,
        ),
        FileSystemEntityType.notFound,
      );
    });

    test('.bk- moved elsewhere after the write: the file still lands in the '
        'project, never beside the moved folder', () {
      final memory = memoryFile();
      final outside = Directory('${home.path}/outside')..createSync();
      debugBookkeepingBeforeRename = (tmpPath) {
        final bk = File(tmpPath).parent;
        bk.renameSync('${outside.path}/${bk.path.split('/').last}');
      };
      writeBookkeepingFile(memory.path, 'NEW');
      expect(memory.readAsStringSync(), 'NEW');
      expect(
        outside.listSync(recursive: true, followLinks: false).whereType<File>(),
        isEmpty,
      );
    });

    test('the folder is 700 while it works and gone after, win or lose', () {
      final memory = memoryFile();
      int? mode;
      debugBookkeepingAfterWrite = (tmp) {
        mode = File(tmp).parent.statSync().mode & 0x1ff;
      };
      writeBookkeepingFile(memory.path, 'NEW');
      expect(mode, 0x1c0);
      expect(names(memory.parent), ['memory.md']);
      expect(memory.readAsStringSync(), 'NEW');

      debugBookkeepingAfterOpen = swapForKeyLink;
      expect(
        () => writeBookkeepingFile(memory.path, 'X'),
        throwsA(isA<ProjectFileWriteRefused>()),
      );
      expect(names(memory.parent), ['memory.md']);
    });

    test(
      'a folder swapped for a link before the open writes nothing there',
      () {
        final memory = memoryFile();
        final outside = Directory('${home.path}/outside')..createSync();
        debugBookkeepingBeforeOpen = (dir) {
          Directory(dir).renameSync('$dir-moved');
          Link(dir).createSync(outside.path);
        };
        expect(
          () => writeBookkeepingFile(memory.path, 'NEW'),
          throwsA(isA<ProjectFileWriteRefused>()),
        );
        expect(outside.listSync(), isEmpty);
      },
    );

    // Final review, M29: the folders up to `.brainiac` are checked before
    // anything is made; a `.brainiac` swapped for a link after that check is
    // caught when the folder's real place is pinned.
    test(
      '.brainiac swapped for a link before the pin writes nothing there',
      () {
        final claude = Directory('${home.path}/.claude')..createSync();
        Directory('${claude.path}/agents').createSync();
        final brainiac = '${project.path}/.brainiac';
        debugBookkeepingBeforePin = (_) {
          Directory(brainiac).renameSync('$brainiac-moved');
          Link(brainiac).createSync(claude.path);
        };
        expect(
          () => writeBookkeepingFile('$brainiac/agents/agente-uno.md', 'NEW'),
          throwsA(isA<ProjectFileWriteRefused>()),
        );
        expect(Directory('${claude.path}/agents').listSync(), isEmpty);
      },
    );

    test('the logo goes through the helper: a swap never reaches the key', () {
      final logo = File('${project.path}/.brainiac/identity/logo.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync([1, 2, 3]);
      debugBookkeepingAfterOpen = swapForKeyLink;
      final ok = ProjectIdentityStore.replaceFile(project.path, 'logo.png', [
        9,
        9,
        9,
      ], () => true);
      expect(ok, isFalse);
      expect(key.readAsStringSync(), keyText);
      expect(logo.readAsBytesSync(), [1, 2, 3]);
    });
  });

  group('the mode of the replaced file', () {
    test('a 600 memory.md is still 600 after remember', () {
      final memory = File('${project.path}/.brainiac/memory.md')
        ..createSync(recursive: true)
        ..writeAsStringSync('- old\n');
      Process.runSync('chmod', ['600', memory.path]);
      const ProjectMemoryService().append(project.path, 'fact');
      expect(modeOf(memory.path), 0x180);
      expect(memory.readAsStringSync(), contains('fact'));
    });

    test('a swapped temporary never changes the mode of another file', () {
      final memory = File('${project.path}/.brainiac/memory.md')
        ..createSync(recursive: true)
        ..writeAsStringSync('- old\n');
      Process.runSync('chmod', ['600', memory.path]);
      Process.runSync('chmod', ['644', key.path]);
      debugBookkeepingAfterWrite = (tmpPath) {
        File(tmpPath).deleteSync();
        Link(tmpPath).createSync(key.path);
      };
      expect(
        () => const ProjectMemoryService().append(project.path, 'fact'),
        throwsA(isA<ProjectFileWriteRefused>()),
      );
      expect(modeOf(key.path), 0x1a4);
    });
  });

  group('the brand kit', () {
    late File bashrc;
    setUp(() {
      bashrc = File('${base.path}/bashrc')..writeAsStringSync('# mine\n');
    });

    test('makePrimary refuses a destination linked outside', () async {
      final logos = Directory('${project.path}/.brainiac/identity/logos')
        ..createSync(recursive: true);
      File('${logos.path}/brand.svg').writeAsStringSync('<svg/>');
      Link(
        '${project.path}/.brainiac/identity/logo.svg',
      ).createSync(bashrc.path);
      await expectLater(
        BrandAssetsEditor.makePrimary(project.path, 'identity/logos/brand.svg'),
        throwsArgumentError,
      );
      expect(bashrc.readAsStringSync(), '# mine\n');
    });

    test('makePrimary refuses a source that is a link', () async {
      final logos = Directory('${project.path}/.brainiac/identity/logos')
        ..createSync(recursive: true);
      Link('${logos.path}/brand.svg').createSync(bashrc.path);
      await expectLater(
        BrandAssetsEditor.makePrimary(project.path, 'identity/logos/brand.svg'),
        throwsArgumentError,
      );
      expect(
        File('${project.path}/.brainiac/identity/logo.svg').existsSync(),
        isFalse,
      );
    });

    test('delete refuses a linked identity/logos folder', () async {
      final outside = Directory('${base.path}/out3')..createSync();
      final victim = File('${outside.path}/brand.svg')..writeAsStringSync('v');
      Directory(
        '${project.path}/.brainiac/identity',
      ).createSync(recursive: true);
      Link('${project.path}/.brainiac/identity/logos').createSync(outside.path);
      await expectLater(
        BrandAssetsEditor.delete(project.path, 'identity/logos/brand.svg'),
        throwsArgumentError,
      );
      expect(victim.existsSync(), isTrue);
    });

    test('a picked file inside the project swapped for a token link is '
        'refused', () async {
      final token = File('${base.path}/token')..writeAsStringSync('EAATOKEN');
      final pick = File('${project.path}/pick.svg')
        ..writeAsStringSync('<svg/>');
      debugBrandAfterPickCheck = (path) {
        pick.deleteSync();
        Link(path).createSync(token.path);
      };
      await expectLater(
        BrandAssetsEditor.import(
          projectPath: project.path,
          sourcePath: pick.path,
          kind: BrandAssetKind.logo,
        ),
        throwsArgumentError,
      );
      final logos = Directory('${project.path}/.brainiac/identity/logos');
      expect(
        !logos.existsSync() ||
            logos.listSync().every(
              (e) => (e as File).readAsStringSync() != 'EAATOKEN',
            ),
        isTrue,
      );
    });

    test(
      'a pick inside ~/.brainiac is refused wherever it comes from',
      () async {
        final inside = File('${home.path}/.brainiac/social/pick.svg')
          ..createSync(recursive: true)
          ..writeAsStringSync('EAATOKEN');
        await expectLater(
          BrandAssetsEditor.import(
            projectPath: project.path,
            sourcePath: inside.path,
            kind: BrandAssetKind.logo,
          ),
          throwsArgumentError,
        );
      },
    );

    test('a source swapped between open and read, then put back, is '
        'refused', () async {
      final token = File('${base.path}/token')..writeAsStringSync('EAATOKEN');
      final logos = Directory('${project.path}/.brainiac/identity/logos')
        ..createSync(recursive: true);
      File('${logos.path}/brand.svg').writeAsStringSync('<svg/>');
      debugBrandBeforeSourceOpen = (path) {
        File(path).renameSync('$path.real');
        Link(path).createSync(token.path);
      };
      debugBrandAfterSourceOpen = (path) {
        Link(path).deleteSync();
        File('$path.real').renameSync(path);
      };
      await expectLater(
        BrandAssetsEditor.makePrimary(project.path, 'identity/logos/brand.svg'),
        throwsArgumentError,
      );
      expect(
        File('${project.path}/.brainiac/identity/logo.svg').existsSync(),
        isFalse,
      );
    });

    test('a source swapped for a link to a token is refused', () async {
      final token = File('${base.path}/token')..writeAsStringSync('EAATOKEN');
      final logos = Directory('${project.path}/.brainiac/identity/logos')
        ..createSync(recursive: true);
      final svg = File('${logos.path}/brand.svg')..writeAsStringSync('<svg/>');
      debugBrandBeforeSourceOpen = (path) {
        svg.deleteSync();
        Link(path).createSync(token.path);
      };
      await expectLater(
        BrandAssetsEditor.makePrimary(project.path, 'identity/logos/brand.svg'),
        throwsArgumentError,
      );
      final logo = File('${project.path}/.brainiac/identity/logo.svg');
      expect(!logo.existsSync() || logo.readAsStringSync() != 'EAATOKEN', true);
      expect(logo.existsSync(), isFalse);
    });

    test('a source swapped for a link mid-copy is refused', () async {
      final logos = Directory('${project.path}/.brainiac/identity/logos')
        ..createSync(recursive: true);
      File('${logos.path}/brand.svg').writeAsStringSync('<svg/>');
      final outside = Directory('${base.path}/out4')..createSync();
      File('${outside.path}/brand.svg').writeAsStringSync('OUTSIDE');
      debugBrandBeforeSourceOpen = (_) {
        logos.renameSync('${logos.path}-moved');
        Link(logos.path).createSync(outside.path);
      };
      await expectLater(
        BrandAssetsEditor.makePrimary(project.path, 'identity/logos/brand.svg'),
        throwsArgumentError,
      );
      expect(
        File('${project.path}/.brainiac/identity/logo.svg').existsSync(),
        isFalse,
      );
    });

    test('makePrimary refuses a linked identity/logos folder', () async {
      final outside = Directory('${base.path}/out')..createSync();
      File('${outside.path}/brand.svg').writeAsStringSync('<svg/>');
      Directory(
        '${project.path}/.brainiac/identity',
      ).createSync(recursive: true);
      Link('${project.path}/.brainiac/identity/logos').createSync(outside.path);
      await expectLater(
        BrandAssetsEditor.makePrimary(project.path, 'identity/logos/brand.svg'),
        throwsArgumentError,
      );
      expect(
        File('${project.path}/.brainiac/identity/logo.svg').existsSync(),
        isFalse,
      );
    });

    test('import refuses an identity/graphics linked outside', () async {
      final outside = Directory('${base.path}/out2')..createSync();
      Directory(
        '${project.path}/.brainiac/identity',
      ).createSync(recursive: true);
      Link(
        '${project.path}/.brainiac/identity/graphics',
      ).createSync(outside.path);
      final src = File('${base.path}/pick.png')..writeAsBytesSync([1, 2, 3]);
      await expectLater(
        BrandAssetsEditor.import(
          projectPath: project.path,
          sourcePath: src.path,
          kind: BrandAssetKind.graphic,
        ),
        throwsArgumentError,
      );
      expect(outside.listSync(), isEmpty);
    });

    test(
      'import still takes the file the person picks, from anywhere',
      () async {
        final src = File('${base.path}/pick.png')..writeAsBytesSync([1, 2, 3]);
        final rel = await BrandAssetsEditor.import(
          projectPath: project.path,
          sourcePath: src.path,
          kind: BrandAssetKind.graphic,
        );
        expect(File('${project.path}/.brainiac/$rel').readAsBytesSync(), [
          1,
          2,
          3,
        ]);
      },
    );
  });

  group('the identity store', () {
    test('a fixed identity.json.tmp hard-linked to a token is left alone', () {
      final token = File('${base.path}/token')..writeAsStringSync('TOKEN');
      Directory('${project.path}/.brainiac').createSync(recursive: true);
      Process.runSync('ln', [
        token.path,
        '${project.path}/.brainiac/identity.json.tmp',
      ]);
      const service = ProjectIdentityService();
      expect(service.save(project.path, _identity()), isTrue);
      expect(token.readAsStringSync(), 'TOKEN');
    });

    test('it does not read an identity inside ~/.brainiac', () {
      final inside = Directory('${home.path}/.brainiac/proj')
        ..createSync(recursive: true);
      Directory('${inside.path}/.brainiac').createSync();
      File(
        '${inside.path}/.brainiac/identity.json',
      ).writeAsStringSync(_identityJson);
      expect(const ProjectIdentityService().load(inside.path), isNull);
    });
  });
}

const _identityJson = '''
{
  "schema": 1,
  "name": "Palestra Pro",
  "tagline": "Iscritti",
  "logo": { "png": "identity/logo.png", "svg": "identity/logo.svg", "width": 1024, "height": 1024 },
  "colors": {
    "primary": "#6366F1",
    "secondary": "#7C3AED",
    "accent": "#FB923C",
    "background": { "light": "#FFFFFF", "dark": "#1E1B4B" },
    "surface":    { "light": "#F4F4F5", "dark": "#2A2550" },
    "text":       { "light": "#111827", "dark": "#F4F4F5" }
  },
  "schemes": "both",
  "fonts": { "display": "Inter", "body": "Inter", "mono": null },
  "applied": {},
  "updatedAt": "2026-10-18T10:22:00Z"
}
''';

ProjectIdentity _identity() =>
    ProjectIdentity.tryFromJson(jsonDecode(_identityJson))!;
