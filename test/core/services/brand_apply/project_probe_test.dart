import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/brand_apply/project_probe.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'brand_test_support.dart';

void main() {
  group('InMemoryProbe', () {
    final probe = InMemoryProbe({
      'README.md': '# hi',
      'lib/main.dart': 'void main() {}',
      'lib/brand/brand_tokens.dart': '// tokens',
      'web/manifest.json': '{}',
    });

    test('a file exists, and so does every folder above it', () {
      expect(probe.exists('README.md'), isTrue);
      expect(probe.exists('lib/brand/brand_tokens.dart'), isTrue);
      expect(probe.exists('lib/brand'), isTrue);
      expect(probe.exists('lib'), isTrue);
      expect(probe.exists('web/icons'), isFalse);
      expect(probe.exists('lib/bran'), isFalse);
      expect(probe.exists('missing.txt'), isFalse);
    });

    test('a trailing slash is nothing, as on a real folder', () {
      expect(probe.exists('lib/brand/'), isFalse);
      expect(probe.read('README.md/'), isNull);
      expect(probe.list('lib/'), isEmpty);
    });

    test('there are no links', () {
      expect(probe.isLink('lib'), isFalse);
    });

    test('a folder is a path with a file under it, never a file', () {
      expect(probe.isDirectory('lib'), isTrue);
      expect(probe.isDirectory('lib/brand'), isTrue);
      expect(probe.isDirectory('README.md'), isFalse);
      expect(probe.isDirectory('lib/brand/brand_tokens.dart'), isFalse);
      expect(probe.isDirectory('missing'), isFalse);
      expect(probe.isDirectory('lib/'), isFalse);
      expect(probe.isDirectory(''), isFalse);
    });

    test('read gives a file and nothing for a folder or a missing file', () {
      expect(probe.read('README.md'), '# hi');
      expect(probe.read('lib'), isNull);
      expect(probe.read('nope'), isNull);
    });

    test('list gives the names directly inside, sorted, files and folders', () {
      expect(probe.list(''), ['README.md', 'lib', 'web']);
      expect(probe.list('lib'), ['brand', 'main.dart']);
      expect(probe.list('lib/brand'), ['brand_tokens.dart']);
      expect(probe.list('missing'), isEmpty);
      expect(probe.list('README.md'), isEmpty);
    });
  });

  group('readBytes', () {
    test('in memory: the UTF-8 bytes of the text, nothing for a folder, a '
        'missing file or a link', () {
      final probe = LinkProbe({'a.svg': '<svg/>', 'l/b.svg': '<svg/>'}, {'l'});
      expect(probe.readBytes('a.svg'), utf8.encode('<svg/>'));
      expect(probe.readBytes('l/b.svg'), isNull);
      expect(probe.readBytes('l'), isNull);
      expect(probe.readBytes('nope'), isNull);
    });

    test('on a real folder: every byte, any encoding, up to 4 MB, never '
        'through a link', () {
      final root = tempDir('bytes');
      final outside = tempDir('outside');
      final odd = [0x3C, 0x73, 0x76, 0x67, 0xE8, 0xFF, 0x00, 0x3E];
      File('${root.path}/odd.svg').writeAsBytesSync(odd);
      final big = List<int>.filled(600 * 1024, 0x20);
      File('${root.path}/big.svg').writeAsBytesSync(big);
      File(
        '${root.path}/huge.svg',
      ).writeAsBytesSync(List<int>.filled(4 * 1024 * 1024 + 1, 0x20));
      File('${outside.path}/theirs.svg').writeAsBytesSync(odd);
      Link('${root.path}/link.svg').createSync('${outside.path}/theirs.svg');
      Directory('${root.path}/dir').createSync();
      final probe = FileProbe(root.path);

      expect(probe.readBytes('odd.svg'), odd);
      expect(probe.read('odd.svg'), isNull, reason: 'not UTF-8 text');
      expect(probe.readBytes('big.svg'), hasLength(600 * 1024));
      expect(probe.readBytes('huge.svg'), isNull);
      expect(probe.readBytes('link.svg'), isNull);
      expect(probe.readBytes('dir'), isNull);
      expect(probe.readBytes('../x'), isNull);
    });
  });

  group('FileProbe', () {
    test('reads, tests and lists the real folder', () {
      final root = tempDir('probe');
      File('${root.path}/README.md').writeAsStringSync('# hi');
      Directory('${root.path}/lib').createSync();
      File('${root.path}/lib/a.dart').writeAsStringSync('a');
      final probe = FileProbe(root.path);

      expect(probe.exists('README.md'), isTrue);
      expect(probe.exists('lib'), isTrue);
      expect(probe.exists('nope'), isFalse);
      expect(probe.read('README.md'), '# hi');
      expect(probe.read('lib'), isNull);
      expect(probe.read('nope'), isNull);
      expect(probe.list(''), ['README.md', 'lib']);
      expect(probe.list('lib'), ['a.dart']);
      expect(probe.list('nope'), isEmpty);
    });

    test('isDirectory tells a folder, an empty one too, from a file', () {
      final root = tempDir('probe');
      Directory('${root.path}/empty').createSync();
      Directory('${root.path}/full').createSync();
      File('${root.path}/full/a.txt').writeAsStringSync('a');
      File('${root.path}/file.txt').writeAsStringSync('f');
      final probe = FileProbe(root.path);

      expect(probe.isDirectory('empty'), isTrue);
      expect(probe.isDirectory('full'), isTrue);
      expect(probe.isDirectory('file.txt'), isFalse);
      expect(probe.isDirectory('full/a.txt'), isFalse);
      expect(probe.isDirectory('nope'), isFalse);
      expect(probe.isDirectory('full/'), isFalse);
      expect(probe.isDirectory('../full'), isFalse);
      expect(probe.isDirectory(''), isFalse);
    });

    test('a link to a folder is a link, not a folder', () {
      final outside = tempDir('outside');
      final root = tempDir('probe');
      Link('${root.path}/linked').createSync(outside.path);
      Link('${root.path}/dangling').createSync('${root.path}/nowhere');
      final probe = FileProbe(root.path);

      expect(probe.isDirectory('linked'), isFalse);
      expect(probe.isDirectory('dangling'), isFalse);
      expect(probe.isDirectory('linked/anything'), isFalse);
    });

    test('a file that is not UTF-8 text reads as null but exists', () {
      final root = tempDir('probe');
      File('${root.path}/icon.png').writeAsBytesSync([0x89, 0x50, 0xFF, 0xFE]);
      final probe = FileProbe(root.path);
      expect(probe.exists('icon.png'), isTrue);
      expect(probe.read('icon.png'), isNull);
    });

    test('a huge file is not read', () {
      final root = tempDir('probe');
      File('${root.path}/big.txt').writeAsStringSync('a' * (600 * 1024));
      expect(FileProbe(root.path).read('big.txt'), isNull);
    });

    test('accents survive', () {
      final root = tempDir('probe');
      File('${root.path}/a.md').writeAsBytesSync(utf8.encode('perché — è'));
      expect(FileProbe(root.path).read('a.md'), 'perché — è');
    });

    test('a byte order mark is kept as the first character', () {
      final root = tempDir('probe');
      File('${root.path}/bom.md').writeAsBytesSync(withBom('# perché\r\n'));
      File('${root.path}/plain.md').writeAsStringSync('# perché\r\n');
      final probe = FileProbe(root.path);
      expect(probe.read('bom.md'), '$utf8Bom# perché\r\n');
      expect(probe.read('plain.md'), '# perché\r\n');
    });

    test('a trailing slash is refused', () {
      final root = tempDir('probe');
      Directory('${root.path}/lib').createSync();
      File('${root.path}/a.md').writeAsStringSync('a');
      final probe = FileProbe(root.path);
      expect(probe.exists('lib/'), isFalse);
      expect(probe.list('lib/'), isEmpty);
      expect(probe.read('a.md/'), isNull);
      expect(probe.exists('lib'), isTrue);
    });

    test('a link exists as a link and is never followed', () {
      final outside = tempDir('outside');
      File('${outside.path}/secret.txt').writeAsStringSync('secret');
      final root = tempDir('probe');
      Directory('${root.path}/real').createSync();
      Link('${root.path}/linked').createSync(outside.path);
      Link('${root.path}/file-link').createSync('${outside.path}/secret.txt');
      Link('${root.path}/dangling').createSync('${root.path}/nowhere');
      final probe = FileProbe(root.path);

      expect(probe.exists('linked'), isTrue);
      expect(probe.exists('file-link'), isTrue);
      expect(probe.exists('dangling'), isTrue);
      expect(probe.exists('linked/secret.txt'), isFalse);

      expect(probe.isLink('linked'), isTrue);
      expect(probe.isLink('linked/secret.txt'), isTrue);
      expect(probe.isLink('linked/not/there'), isTrue);
      expect(probe.isLink('file-link'), isTrue);
      expect(probe.isLink('dangling'), isTrue);
      expect(probe.isLink('real'), isFalse);
      expect(probe.isLink('real/x.txt'), isFalse);
      expect(probe.isLink('missing'), isFalse);
      expect(probe.isLink('../x'), isFalse);
      expect(probe.isLink('/etc/passwd'), isFalse);
    });

    test('nothing outside the root: .., absolute paths, symlinks', () {
      final outside = tempDir('outside');
      File('${outside.path}/secret.txt').writeAsStringSync('secret');
      final root = tempDir('probe');
      Link('${root.path}/linked').createSync(outside.path);
      Link('${root.path}/file-link').createSync('${outside.path}/secret.txt');
      final probe = FileProbe(root.path);

      expect(probe.read('../${p.basename(outside.path)}/secret.txt'), isNull);
      expect(probe.read('${outside.path}/secret.txt'), isNull);
      expect(probe.exists('${outside.path}/secret.txt'), isFalse);
      expect(probe.exists('..'), isFalse);
      expect(probe.read('linked/secret.txt'), isNull);
      expect(probe.exists('linked/secret.txt'), isFalse);
      expect(probe.list('linked'), isEmpty);
      expect(probe.read('file-link'), isNull);
    });
  });

  group('readProjectBytes', () {
    test('the bytes of a file inside the root, binary included', () {
      final root = tempDir('bytes');
      File('${root.path}/a.png')
        ..createSync()
        ..writeAsBytesSync([0, 255, 1, 2]);
      File('${root.path}/sub/b.txt')
        ..createSync(recursive: true)
        ..writeAsStringSync('hi');
      expect(readProjectBytes(root.path, 'a.png'), [0, 255, 1, 2]);
      expect(readProjectBytes(root.path, 'sub/b.txt'), utf8.encode('hi'));
    });

    test('a missing file, a folder, an empty path: null', () {
      final root = tempDir('bytes');
      Directory('${root.path}/dir').createSync();
      expect(readProjectBytes(root.path, 'nope.png'), isNull);
      expect(readProjectBytes(root.path, 'dir'), isNull);
      expect(readProjectBytes(root.path, ''), isNull);
    });

    test('nothing outside the root: .., absolute paths, symlinks', () {
      final outside = tempDir('outside');
      File('${outside.path}/secret.bin').writeAsBytesSync([1, 2, 3]);
      final root = tempDir('bytes');
      Link('${root.path}/linked').createSync(outside.path);
      Link('${root.path}/file-link').createSync('${outside.path}/secret.bin');
      expect(
        readProjectBytes(
          root.path,
          '../${p.basename(outside.path)}/secret.bin',
        ),
        isNull,
      );
      expect(readProjectBytes(root.path, '${outside.path}/secret.bin'), isNull);
      expect(readProjectBytes(root.path, 'linked/secret.bin'), isNull);
      expect(readProjectBytes(root.path, 'file-link'), isNull);
    });

    test('a file over the cap is not read', () {
      final root = tempDir('bytes');
      File('${root.path}/big.bin').writeAsBytesSync(List.filled(100, 7));
      expect(readProjectBytes(root.path, 'big.bin', maxBytes: 99), isNull);
      expect(
        readProjectBytes(root.path, 'big.bin', maxBytes: 100),
        hasLength(100),
      );
    });
  });
}
