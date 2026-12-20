// The image engine's files (spec 2026-11-23-image-engine-deck, §10.1 and
// §18): on a temp folder of the test, never ~/.brainiac.
import 'dart:io';

import 'package:brainiac_plus/core/image_engine/io/image_engine_cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  late String root;
  late ImageEngineCache cache;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('image_engine_cache_test-');
    root = p.join(tmp.path, 'image_engine');
    cache = ImageEngineCache(root: root);
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  /// The permission bits of [path], without following a link.
  int modeOf(String path) => FileStat.statSync(path).mode & 0x1ff;

  /// Everything below [dir], by its path from [dir], links not followed.
  List<String> under(String dir) => [
    for (final e in Directory(dir).listSync(recursive: true))
      p.relative(e.path, from: dir),
  ]..sort();

  group('read and write', () {
    test('a write then a read round-trips', () async {
      await cache.write('templates/0.11.114/index.json', '[«Z-Image»]');
      expect(await cache.read('templates/0.11.114/index.json'), '[«Z-Image»]');
    });

    test(
      'the cache makes its folders only this user can enter (0700)',
      () async {
        expect(Directory(root).existsSync(), isFalse);
        await cache.write('templates/0.11.114/index.json', '[]');
        expect(modeOf(root), 0x1c0);
        expect(modeOf(p.join(root, 'templates')), 0x1c0);
        expect(modeOf(p.join(root, 'templates', '0.11.114')), 0x1c0);
      },
    );

    test(
      'a second write replaces the first and leaves no temporary file',
      () async {
        await cache.write('suggestions.json', 'prima');
        await cache.write('suggestions.json', 'dopo');
        expect(await cache.read('suggestions.json'), 'dopo');
        expect(under(root), ['suggestions.json']);
      },
    );

    test(
      'what was never written reads null, and a read creates nothing',
      () async {
        expect(await cache.read('templates/0.11.114/index.json'), isNull);
        expect(Directory(root).existsSync(), isFalse);
        await cache.write('templates/0.11.114/index.json', '[]');
        expect(await cache.read('templates/0.11.114/z.json'), isNull);
        expect(await cache.read('templates/0.12.0/index.json'), isNull);
      },
    );

    test('a folder where a file should be reads null', () async {
      await cache.write('templates/0.11.114/index.json', '[]');
      expect(await cache.read('templates/0.11.114'), isNull);
    });

    test('a file over the cap reads null', () async {
      await cache.write('suggestions.json', '');
      File(
        p.join(root, 'suggestions.json'),
      ).writeAsBytesSync(List.filled(ImageEngineCache.maxReadBytes + 1, 0x20));
      expect(await cache.read('suggestions.json'), isNull);
    });

    test('a file that is not UTF-8 reads null', () async {
      await cache.write('suggestions.json', '');
      File(
        p.join(root, 'suggestions.json'),
      ).writeAsBytesSync([0x7b, 0xff, 0xfe, 0x7d]);
      expect(await cache.read('suggestions.json'), isNull);
    });
  });

  group('a path that leaves the cache', () {
    for (final rel in [
      '../x',
      '/abs',
      'templates/../../x',
      'templates/./index.json',
      'templates//index.json',
      'templates/',
      '',
      r'templates\..\x',
    ]) {
      test('«$rel» is refused before the disk is touched', () async {
        await expectLater(cache.write(rel, 'x'), throwsArgumentError);
        await expectLater(cache.read(rel), throwsArgumentError);
        expect(Directory(root).existsSync(), isFalse);
        expect(under(tmp.path), isEmpty);
      });
    }
  });

  group('links', () {
    test(
      'a link at templates: write throws and writes nothing through it',
      () async {
        final elsewhere = Directory(p.join(tmp.path, 'elsewhere'))
          ..createSync();
        Directory(root).createSync();
        Link(p.join(root, 'templates')).createSync(elsewhere.path);
        await expectLater(
          cache.write('templates/0.11.114/index.json', '[]'),
          throwsA(isA<FileSystemException>()),
        );
        expect(elsewhere.listSync(), isEmpty);
      },
    );

    test('a link at templates is never read through', () async {
      final elsewhere = Directory(p.join(tmp.path, 'elsewhere'))..createSync();
      File(p.join(elsewhere.path, '0.11.114', 'index.json'))
        ..createSync(recursive: true)
        ..writeAsStringSync('[«da fuori»]');
      Directory(root).createSync();
      Link(p.join(root, 'templates')).createSync(elsewhere.path);
      expect(await cache.read('templates/0.11.114/index.json'), isNull);
      expect(await cache.versions(), isEmpty);
    });

    test('a link at the cache folder itself: refused both ways', () async {
      final elsewhere = Directory(p.join(tmp.path, 'elsewhere'))..createSync();
      File(p.join(elsewhere.path, 'suggestions.json')).writeAsStringSync('x');
      Link(root).createSync(elsewhere.path);
      await expectLater(
        cache.write('templates/0.11.114/index.json', '[]'),
        throwsA(isA<FileSystemException>()),
      );
      expect(await cache.read('suggestions.json'), isNull);
      expect(under(elsewhere.path), ['suggestions.json']);
    });

    test(
      'a link at the file: refused, and its target keeps its text',
      () async {
        final target = File(p.join(tmp.path, 'target.txt'))
          ..writeAsStringSync('intatto');
        await cache.write('templates/0.11.114/index.json', '[]');
        final at = p.join(root, 'templates', '0.11.114', 'z.json');
        Link(at).createSync(target.path);
        await expectLater(
          cache.write('templates/0.11.114/z.json', '{}'),
          throwsA(isA<FileSystemException>()),
        );
        expect(target.readAsStringSync(), 'intatto');
        expect(await cache.read('templates/0.11.114/z.json'), isNull);
      },
    );

    test('a file where a folder should be: write throws', () async {
      Directory(root).createSync();
      File(p.join(root, 'templates')).writeAsStringSync('non una cartella');
      await expectLater(
        cache.write('templates/0.11.114/index.json', '[]'),
        throwsA(isA<FileSystemException>()),
      );
    });
  });

  group('versions', () {
    test('the folders under templates/: never files, links or the cache\'s '
        'own temporary folders', () async {
      expect(await cache.versions(), isEmpty);
      await cache.write('templates/0.12.0/index.json', '[]');
      await cache.write('templates/0.11.114/index.json', '[]');
      final templates = p.join(root, 'templates');
      File(p.join(templates, 'stray.json')).writeAsStringSync('{}');
      Directory(p.join(templates, '.0.13.0-abc123')).createSync();
      final elsewhere = Directory(p.join(tmp.path, 'elsewhere'))..createSync();
      Link(p.join(templates, '0.14.0')).createSync(elsewhere.path);
      expect(await cache.versions(), ['0.11.114', '0.12.0']);
    });
  });

  group('removeVersion', () {
    test('the folder of one templates version goes with all it holds; a '
        'link in it goes as a link, its target stays', () async {
      final outside = Directory(p.join(tmp.path, 'outside'))..createSync();
      File(p.join(outside.path, 'keep.txt')).writeAsStringSync('intatto');
      await cache.write('templates/0.10.0/index.json', '[]');
      await cache.write('templates/0.10.0/z.json', '{}');
      await cache.write('templates/0.11.0/index.json', '[]');
      await cache.write('suggestions.json', '{}');
      Link(
        p.join(root, 'templates', '0.10.0', 'escape'),
      ).createSync(outside.path);

      await cache.removeVersion('0.10.0');

      expect(await cache.versions(), ['0.11.0']);
      expect(await cache.read('templates/0.11.0/index.json'), '[]');
      expect(await cache.read('suggestions.json'), '{}');
      expect(under(outside.path), ['keep.txt']);
      expect(
        File(p.join(outside.path, 'keep.txt')).readAsStringSync(),
        'intatto',
      );
    });

    test('a version that is not there: nothing happens', () async {
      await cache.removeVersion('0.10.0');
      expect(Directory(root).existsSync(), isFalse);
      await cache.write('templates/0.11.0/index.json', '[]');
      await cache.removeVersion('0.10.0');
      expect(await cache.versions(), ['0.11.0']);
    });

    for (final version in ['../x', '..', '.', '', 'a/b', r'a\b', '/abs']) {
      test(
        '«$version» is no version: refused before the disk is touched',
        () async {
          await cache.write('templates/0.11.0/index.json', '[]');
          await expectLater(cache.removeVersion(version), throwsArgumentError);
          expect(await cache.versions(), ['0.11.0']);
          expect(
            under(tmp.path),
            contains('image_engine/templates/0.11.0/index.json'),
          );
        },
      );
    }

    test('a link at templates: nothing is removed through it', () async {
      final elsewhere = Directory(p.join(tmp.path, 'elsewhere'))..createSync();
      File(p.join(elsewhere.path, '0.10.0', 'index.json'))
        ..createSync(recursive: true)
        ..writeAsStringSync('[]');
      Directory(root).createSync();
      Link(p.join(root, 'templates')).createSync(elsewhere.path);
      await expectLater(
        cache.removeVersion('0.10.0'),
        throwsA(isA<FileSystemException>()),
      );
      expect(under(elsewhere.path), ['0.10.0', '0.10.0/index.json']);
    });

    test('a link where the version folder should be: refused, its target '
        'stays', () async {
      final elsewhere = Directory(p.join(tmp.path, 'elsewhere'))..createSync();
      File(p.join(elsewhere.path, 'index.json')).writeAsStringSync('[]');
      await cache.write('templates/0.11.0/index.json', '[]');
      Link(p.join(root, 'templates', '0.10.0')).createSync(elsewhere.path);
      await expectLater(
        cache.removeVersion('0.10.0'),
        throwsA(isA<FileSystemException>()),
      );
      expect(under(elsewhere.path), ['index.json']);
      expect(
        FileSystemEntity.typeSync(
          p.join(root, 'templates', '0.10.0'),
          followLinks: false,
        ),
        FileSystemEntityType.link,
      );
    });
  });

  test('by default the cache is ~/.brainiac/image_engine', () {
    final home = Platform.environment['HOME'] ?? '/';
    expect(ImageEngineCache().root, p.join(home, '.brainiac', 'image_engine'));
  });
}
