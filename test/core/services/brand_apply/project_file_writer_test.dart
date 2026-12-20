import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/services/brand_apply/brand_generator.dart';
import 'package:brainiac_plus/core/services/brand_apply/project_file_writer.dart';
import 'package:brainiac_plus/core/services/brand_apply/project_probe.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'brand_test_support.dart';

void main() {
  group('FileChange', () {
    test('text, bytes and delete are told apart', () {
      const t = FileChange.text('a.txt', 'x', previous: 'y');
      expect((t.isBinary, t.delete, t.previous), (false, false, 'y'));
      final b = FileChange.bytes('a.png', Uint8List.fromList([1, 2]));
      expect((b.isBinary, b.delete, b.previous), (true, false, null));
      const d = FileChange.delete('a.ico', previous: 'old');
      expect((d.isBinary, d.delete, d.previous), (false, true, 'old'));
    });

    test('existed: from previous for text, from the planner for binary', () {
      expect(const FileChange.text('a', 'x').existed, isFalse);
      expect(const FileChange.text('a', 'x', previous: '').existed, isTrue);
      final fresh = FileChange.bytes('a.png', Uint8List(1));
      expect(fresh.existed, isFalse);
      expect(
        FileChange.bytes('a.png', Uint8List(1), existed: true).existed,
        isTrue,
      );
      expect(const FileChange.delete('a').existed, isTrue);
    });
  });

  group('ProjectFileWriter', () {
    test(
      'writes text as UTF-8 and bytes as they are, creating folders',
      () async {
        final root = tempDir('writer');
        final outcome = await ProjectFileWriter(root.path).apply([
          const FileChange.text('lib/brand/brand_tokens.dart', 'perché — è\n'),
          FileChange.bytes(
            'web/icons/Icon-192.png',
            Uint8List.fromList([0, 255, 7]),
          ),
        ]);
        expect(outcome.written, [
          'lib/brand/brand_tokens.dart',
          'web/icons/Icon-192.png',
        ]);
        expect(outcome.failed, isEmpty);
        expect(
          File('${root.path}/lib/brand/brand_tokens.dart').readAsStringSync(),
          'perché — è\n',
        );
        expect(File('${root.path}/web/icons/Icon-192.png').readAsBytesSync(), [
          0,
          255,
          7,
        ]);
      },
    );

    test(
      'overwrites an existing file and leaves no temp file behind',
      () async {
        final root = tempDir('writer');
        File('${root.path}/README.md').writeAsStringSync('old');
        final outcome = await ProjectFileWriter(
          root.path,
        ).apply([const FileChange.text('README.md', 'new', previous: 'old')]);
        expect(outcome.written, ['README.md']);
        expect(File('${root.path}/README.md').readAsStringSync(), 'new');
        expect(root.listSync().map((e) => p.basename(e.path)), ['README.md']);
      },
    );

    test(
      'delete removes a file, and a file already gone counts as done',
      () async {
        final root = tempDir('writer');
        File('${root.path}/favicon.ico').writeAsStringSync('x');
        final outcome = await ProjectFileWriter(root.path).apply([
          const FileChange.delete('favicon.ico'),
          const FileChange.delete('never-there.ico'),
        ]);
        expect(outcome.written, ['favicon.ico', 'never-there.ico']);
        expect(outcome.failed, isEmpty);
        expect(File('${root.path}/favicon.ico').existsSync(), isFalse);
      },
    );

    test('delete never removes a folder', () async {
      final root = tempDir('writer');
      Directory('${root.path}/src').createSync();
      final outcome = await ProjectFileWriter(
        root.path,
      ).apply([const FileChange.delete('src')]);
      expect(outcome.failed, ['src']);
      expect(Directory('${root.path}/src').existsSync(), isTrue);
    });

    test(
      'refuses .., absolute paths and empty paths; writes the rest',
      () async {
        final outside = tempDir('outside');
        final root = tempDir('writer');
        final escape = '../${p.basename(outside.path)}/x';
        final outcome = await ProjectFileWriter(root.path).apply([
          const FileChange.text('../x', 'no'),
          FileChange.text(escape, 'no'),
          const FileChange.text('a/../../x', 'no'),
          const FileChange.text('/etc/x', 'no'),
          FileChange.text('${outside.path}/x', 'no'),
          const FileChange.text('', 'no'),
          const FileChange.text('.', 'no'),
          const FileChange.text('ok.txt', 'yes'),
        ]);
        expect(outcome.written, ['ok.txt']);
        expect(outcome.failed, [
          '../x',
          escape,
          'a/../../x',
          '/etc/x',
          '${outside.path}/x',
          '',
          '.',
        ]);
        expect(File('${outside.path}/x').existsSync(), isFalse);
        expect(File('${root.parent.path}/x').existsSync(), isFalse);
        expect(File('${root.path}/ok.txt').readAsStringSync(), 'yes');
      },
    );

    test(
      'refuses a symlinked folder inside the root, writes the rest',
      () async {
        final outside = tempDir('outside');
        final root = tempDir('writer');
        Link('${root.path}/web').createSync(outside.path);
        final outcome = await ProjectFileWriter(root.path).apply([
          const FileChange.text('web/favicon.txt', 'no'),
          const FileChange.text('web/icons/deep.txt', 'no'),
          const FileChange.text('lib/ok.dart', 'yes'),
        ]);
        expect(outcome.failed, ['web/favicon.txt', 'web/icons/deep.txt']);
        expect(outcome.written, ['lib/ok.dart']);
        expect(outside.listSync(), isEmpty);
      },
    );

    test(
      'refuses a file that is itself a symlink, to write or to delete',
      () async {
        final outside = tempDir('outside');
        final target = File('${outside.path}/precious.txt')
          ..writeAsStringSync('keep');
        final root = tempDir('writer');
        Link('${root.path}/README.md').createSync(target.path);
        Link('${root.path}/other.md').createSync(target.path);
        final outcome = await ProjectFileWriter(root.path).apply([
          const FileChange.text('README.md', 'overwritten'),
          const FileChange.delete('other.md'),
        ]);
        expect(outcome.failed, ['README.md', 'other.md']);
        expect(outcome.written, isEmpty);
        expect(target.readAsStringSync(), 'keep');
        expect(Link('${root.path}/other.md').existsSync(), isTrue);
      },
    );

    test(
      'a symlink on the root itself is the user\'s choice and works',
      () async {
        final real = tempDir('real');
        final holder = tempDir('holder');
        Link('${holder.path}/proj').createSync(real.path);
        final outcome = await ProjectFileWriter(
          '${holder.path}/proj',
        ).apply([const FileChange.text('a.txt', 'x')]);
        expect(outcome.written, ['a.txt']);
        expect(File('${real.path}/a.txt').readAsStringSync(), 'x');
      },
    );

    test('a failure does not stop the others', () async {
      final root = tempDir('writer');
      // A file where a folder is needed: the second write cannot succeed.
      File('${root.path}/lib').writeAsStringSync('i am a file');
      final outcome = await ProjectFileWriter(root.path).apply([
        const FileChange.text('first.txt', '1'),
        const FileChange.text('lib/brand.dart', '2'),
        const FileChange.text('last.txt', '3'),
      ]);
      expect(outcome.written, ['first.txt', 'last.txt']);
      expect(outcome.failed, ['lib/brand.dart']);
    });

    test(
      'a change with nothing to write fails instead of writing nothing',
      () async {
        final root = tempDir('writer');
        final outcome = await ProjectFileWriter(
          root.path,
        ).apply([const FileChange('empty.txt')]);
        expect(outcome.failed, ['empty.txt']);
        expect(File('${root.path}/empty.txt').existsSync(), isFalse);
      },
    );

    test(
      'a file where the target is a folder fails and leaves the folder',
      () async {
        final root = tempDir('writer');
        Directory('${root.path}/README.md').createSync();
        final outcome = await ProjectFileWriter(
          root.path,
        ).apply([const FileChange.text('README.md', 'x')]);
        expect(outcome.failed, ['README.md']);
        expect(Directory('${root.path}/README.md').existsSync(), isTrue);
        expect(root.listSync().length, 1);
      },
    );

    test(
      'a missing project folder is not created: every change fails',
      () async {
        final holder = tempDir('writer');
        final gone = '${holder.path}/gone/proj';
        final outcome = await ProjectFileWriter(gone).apply([
          const FileChange.text('a.txt', 'x'),
          FileChange.bytes('b.png', Uint8List(1)),
        ]);
        expect(outcome.written, isEmpty);
        expect(outcome.failed, ['a.txt', 'b.png']);
        expect(outcome.reasons['a.txt'], contains('cartella del progetto'));
        expect(Directory('${holder.path}/gone').existsSync(), isFalse);
      },
    );

    test('a path with a trailing slash or a NUL is refused', () async {
      final root = tempDir('writer');
      final nul = 'a${String.fromCharCode(0)}b.txt';
      final outcome = await ProjectFileWriter(root.path).apply([
        const FileChange.text('slash/', 'no'),
        const FileChange.text('lib/brand/', 'no'),
        FileChange.text(nul, 'no'),
      ]);
      expect(outcome.failed, ['slash/', 'lib/brand/', nul]);
      expect(root.listSync(), isEmpty);
    });

    test('outcome tells why, path by path', () async {
      final root = tempDir('writer');
      final outcome = await ProjectFileWriter(root.path).apply([
        const FileChange.text('../x', 'no'),
        const FileChange.text('ok.txt', 'yes'),
      ]);
      expect(outcome.ok, isFalse);
      expect(outcome.reasons.keys, ['../x']);
      expect(outcome.messages, ['../x: percorso non consentito']);
      expect(const WriteOutcome().ok, isTrue);
    });
  });

  group('ProjectFileWriter: the plan must still fit the disk', () {
    test('a text file edited after the plan is not overwritten', () async {
      final root = tempDir('stale');
      File(
        '${root.path}/README.md',
      ).writeAsStringSync('what the user typed since');
      final outcome = await ProjectFileWriter(root.path).apply([
        const FileChange.text(
          'README.md',
          'planned',
          previous: 'what was planned against',
        ),
      ]);
      expect(outcome.failed, ['README.md']);
      expect(
        outcome.reasons['README.md'],
        contains('modificato dopo la proposta'),
      );
      expect(outcome.messages.single, startsWith('README.md: '));
      expect(
        File('${root.path}/README.md').readAsStringSync(),
        'what the user typed since',
      );
    });

    test('a text file that is still as planned is replaced', () async {
      final root = tempDir('stale');
      File('${root.path}/README.md').writeAsStringSync('same');
      final outcome = await ProjectFileWriter(
        root.path,
      ).apply([const FileChange.text('README.md', 'new', previous: 'same')]);
      expect(outcome.written, ['README.md']);
      expect(File('${root.path}/README.md').readAsStringSync(), 'new');
    });

    test('a text file deleted after the plan is not recreated', () async {
      final root = tempDir('stale');
      final outcome = await ProjectFileWriter(
        root.path,
      ).apply([const FileChange.text('README.md', 'planned', previous: 'old')]);
      expect(outcome.failed, ['README.md']);
      expect(
        outcome.reasons['README.md'],
        contains('modificato dopo la proposta'),
      );
      expect(File('${root.path}/README.md').existsSync(), isFalse);
    });

    test(
      'a new text file whose name was taken after the plan is not overwritten',
      () async {
        final root = tempDir('stale');
        Directory('${root.path}/lib/brand').createSync(recursive: true);
        File(
          '${root.path}/lib/brand/brand_tokens.dart',
        ).writeAsStringSync('mine');
        final outcome = await ProjectFileWriter(root.path).apply([
          const FileChange.text('lib/brand/brand_tokens.dart', 'generated'),
        ]);
        expect(outcome.failed, ['lib/brand/brand_tokens.dart']);
        expect(
          outcome.reasons.values.single,
          contains('creato dopo la proposta'),
        );
        expect(
          File('${root.path}/lib/brand/brand_tokens.dart').readAsStringSync(),
          'mine',
        );
      },
    );

    test('a binary file deleted after the plan is not recreated', () async {
      final root = tempDir('stale');
      final outcome = await ProjectFileWriter(root.path).apply([
        FileChange.bytes(
          'web/favicon.png',
          Uint8List.fromList([1]),
          existed: true,
        ),
      ]);
      expect(outcome.failed, ['web/favicon.png']);
      expect(
        outcome.reasons['web/favicon.png'],
        contains('modificato dopo la proposta'),
      );
      expect(Directory('${root.path}/web').existsSync(), isFalse);
    });

    test('a binary file created after the plan is not overwritten', () async {
      final root = tempDir('stale');
      Directory('${root.path}/web').createSync();
      File('${root.path}/web/favicon.png').writeAsBytesSync([9, 9]);
      final outcome = await ProjectFileWriter(root.path).apply([
        FileChange.bytes('web/favicon.png', Uint8List.fromList([1])),
      ]);
      expect(outcome.failed, ['web/favicon.png']);
      expect(
        outcome.reasons['web/favicon.png'],
        contains('creato dopo la proposta'),
      );
      expect(File('${root.path}/web/favicon.png').readAsBytesSync(), [9, 9]);
    });

    test('a binary file is replaced when it was there and still is', () async {
      final root = tempDir('stale');
      Directory('${root.path}/web').createSync();
      File('${root.path}/web/favicon.png').writeAsBytesSync([9, 9]);
      final outcome = await ProjectFileWriter(root.path).apply([
        FileChange.bytes(
          'web/favicon.png',
          Uint8List.fromList([1]),
          existed: true,
        ),
      ]);
      expect(outcome.written, ['web/favicon.png']);
      expect(File('${root.path}/web/favicon.png').readAsBytesSync(), [1]);
    });

    test('a deletion planned against another text is refused', () async {
      final root = tempDir('stale');
      File('${root.path}/old.txt').writeAsStringSync('edited');
      final outcome = await ProjectFileWriter(root.path).apply([
        const FileChange.delete('old.txt', previous: 'planned'),
        const FileChange.delete('gone.txt', previous: 'planned'),
      ]);
      expect(outcome.failed, ['old.txt']);
      expect(outcome.written, ['gone.txt']);
      expect(File('${root.path}/old.txt').existsSync(), isTrue);
    });

    test('a refused change creates no folder', () async {
      final root = tempDir('stale');
      await ProjectFileWriter(root.path).apply([
        const FileChange.text('lib/brand/x.dart', 'x', previous: 'was here'),
      ]);
      expect(Directory('${root.path}/lib').existsSync(), isFalse);
    });

    test('text is compared with its byte order mark', () async {
      final root = tempDir('stale');
      File('${root.path}/README.md').writeAsBytesSync(withBom('# hi\n'));
      final ok = await ProjectFileWriter(root.path).apply([
        FileChange.text(
          'README.md',
          '${utf8Bom}new',
          previous: '$utf8Bom# hi\n',
        ),
      ]);
      expect(ok.written, ['README.md']);
      expect(File('${root.path}/README.md').readAsBytesSync(), withBom('new'));
      final without = await ProjectFileWriter(
        root.path,
      ).apply([const FileChange.text('README.md', 'x', previous: 'new')]);
      expect(without.failed, ['README.md']);
    });
  });

  group('ProjectFileWriter: the staging file', () {
    test('a <target>.kit-tmp left by an earlier run that stopped half way is '
        'removed and the write goes ahead', () async {
      final root = tempDir('tmp');
      final earlier = DateTime.now().subtract(const Duration(minutes: 5));
      // What a crash between the staging write and the rename leaves: half a
      // file, under the name the Kit stages with, from before this run.
      File('${root.path}/notes.txt.kit-tmp')
        ..writeAsStringSync('half of an ear')
        ..setLastModifiedSync(earlier);
      File('${root.path}/web/icons/Icon-192.png.kit-tmp')
        ..createSync(recursive: true)
        ..writeAsBytesSync([0x89, 0x50])
        ..setLastModifiedSync(earlier);
      final outcome = await ProjectFileWriter(root.path).apply([
        const FileChange.text('notes.txt', 'new'),
        FileChange.bytes('web/icons/Icon-192.png', Uint8List.fromList([1, 2])),
      ]);
      expect(outcome.failed, isEmpty, reason: outcome.messages.join('\n'));
      expect(outcome.written, ['notes.txt', 'web/icons/Icon-192.png']);
      expect(File('${root.path}/notes.txt').readAsStringSync(), 'new');
      expect(File('${root.path}/web/icons/Icon-192.png').readAsBytesSync(), [
        1,
        2,
      ]);
      expect(File('${root.path}/notes.txt.kit-tmp').existsSync(), isFalse);
      expect(
        File('${root.path}/web/icons/Icon-192.png.kit-tmp').existsSync(),
        isFalse,
      );
    });

    test('a <target>.kit-tmp newer than the run is not one it left: it '
        'stays, and the target is not written', () async {
      final root = tempDir('tmp');
      File('${root.path}/notes.txt.kit-tmp')
        ..writeAsStringSync('being written')
        ..setLastModifiedSync(DateTime.now().add(const Duration(hours: 1)));
      final outcome = await ProjectFileWriter(
        root.path,
      ).apply([const FileChange.text('notes.txt', 'new')]);
      expect(outcome.failed, ['notes.txt']);
      expect(outcome.reasons['notes.txt'], contains('notes.txt.kit-tmp'));
      expect(
        File('${root.path}/notes.txt.kit-tmp').readAsStringSync(),
        'being written',
      );
      expect(File('${root.path}/notes.txt').existsSync(), isFalse);
    });

    test('a leftover is cleared only for a change that is still good: a '
        'stale one touches nothing', () async {
      final root = tempDir('tmp');
      File('${root.path}/notes.txt').writeAsStringSync('edited since');
      File('${root.path}/notes.txt.kit-tmp')
        ..writeAsStringSync('half')
        ..setLastModifiedSync(
          DateTime.now().subtract(const Duration(minutes: 5)),
        );
      final outcome = await ProjectFileWriter(root.path).apply([
        const FileChange.text('notes.txt', 'new', previous: 'as planned'),
      ]);
      expect(outcome.failed, ['notes.txt']);
      expect(File('${root.path}/notes.txt.kit-tmp').readAsStringSync(), 'half');
      expect(File('${root.path}/notes.txt').readAsStringSync(), 'edited since');
    });

    test(
      'a folder in the staging place stays, and so does what is in it',
      () async {
        final root = tempDir('tmp');
        Directory('${root.path}/a.txt.kit-tmp').createSync();
        File('${root.path}/a.txt.kit-tmp/keep').writeAsStringSync('k');
        final outcome = await ProjectFileWriter(
          root.path,
        ).apply([const FileChange.text('a.txt', 'new')]);
        expect(outcome.failed, ['a.txt']);
        expect(File('${root.path}/a.txt.kit-tmp/keep').readAsStringSync(), 'k');
      },
    );

    test(
      'a link in the staging place is neither followed nor removed',
      () async {
        final outside = tempDir('outside');
        final victim = File('${outside.path}/victim.txt')
          ..writeAsStringSync('keep');
        final root = tempDir('tmp');
        Link('${root.path}/a.txt.kit-tmp').createSync(victim.path);
        Link(
          '${root.path}/b.txt.kit-tmp',
        ).createSync('${outside.path}/dangling');
        final outcome = await ProjectFileWriter(root.path).apply([
          const FileChange.text('a.txt', 'new'),
          const FileChange.text('b.txt', 'new'),
        ]);
        expect(outcome.failed, ['a.txt', 'b.txt']);
        expect(victim.readAsStringSync(), 'keep');
        expect(File('${outside.path}/dangling').existsSync(), isFalse);
        expect(Link('${root.path}/a.txt.kit-tmp').existsSync(), isTrue);
        expect(Link('${root.path}/b.txt.kit-tmp').existsSync(), isTrue);
      },
    );

    test('a successful write leaves no staging file', () async {
      final root = tempDir('tmp');
      await ProjectFileWriter(root.path).apply([
        const FileChange.text('a.txt', 'new'),
        FileChange.bytes('b.png', Uint8List(2)),
      ]);
      expect(root.listSync().map((e) => p.basename(e.path)).toList()..sort(), [
        'a.txt',
        'b.png',
      ]);
    });
  });
}
