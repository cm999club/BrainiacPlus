import 'dart:io';

import 'package:brainiac_plus/core/platform/file_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  late Directory folder;
  final service = FileService();

  setUp(() {
    root = Directory.systemTemp.createTempSync('fm_names_');
    folder = Directory('${root.path}/inside')..createSync();
  });
  tearDown(() => root.deleteSync(recursive: true));

  group('invalidEntryName', () {
    test('accepts plain names, spaces and leading dots', () {
      for (final ok in ['a.txt', 'Nuova cartella', '.config', '...', 'a..b']) {
        expect(invalidEntryName(ok), isNull, reason: ok);
      }
    });

    test('refuses empty, dot names, slashes and NUL', () {
      for (final bad in [
        '',
        '   ',
        '.',
        '..',
        '../x',
        'a/b',
        '/etc',
        'a\u0000b',
      ]) {
        expect(invalidEntryName(bad), isNotNull, reason: bad);
      }
    });
  });

  group('rename', () {
    test('a path in the new name does not move the file out', () async {
      final file = File('${folder.path}/a.txt')..writeAsStringSync('a');
      await expectLater(
        service.rename(file.path, '../escaped.txt'),
        throwsA(isA<FileSystemException>()),
      );
      expect(file.existsSync(), isTrue);
      expect(File('${root.path}/escaped.txt').existsSync(), isFalse);
    });

    test('a name already taken is refused, the other file survives', () async {
      final a = File('${folder.path}/a.txt')..writeAsStringSync('a');
      final b = File('${folder.path}/b.txt')..writeAsStringSync('keep me');
      await expectLater(
        service.rename(a.path, 'b.txt'),
        throwsA(isA<FileSystemException>()),
      );
      expect(b.readAsStringSync(), 'keep me');
      expect(a.existsSync(), isTrue);
    });

    test('a free name renames as before', () async {
      final a = File('${folder.path}/a.txt')..writeAsStringSync('a');
      await service.rename(a.path, 'c.txt');
      expect(File('${folder.path}/c.txt').readAsStringSync(), 'a');
      expect(a.existsSync(), isFalse);
    });
  });
}
