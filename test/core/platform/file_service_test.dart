import 'dart:io';

import 'package:brainiac_plus/core/platform/file_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  final service = FileService();

  setUp(() => root = Directory.systemTemp.createTempSync('fm_service_'));
  tearDown(() => root.deleteSync(recursive: true));

  File file(String name, String content) =>
      File('${root.path}/$name')..writeAsStringSync(content);

  /// A folder with one file inside, to tell two folders apart.
  Directory folder(String name, String marker) {
    final dir = Directory('${root.path}/$name')..createSync();
    File('${dir.path}/$marker.txt').writeAsStringSync(marker);
    return dir;
  }

  List<String> namesIn(Directory dir) =>
      dir.listSync().map((e) => e.path.split('/').last).toList()..sort();

  final operations = <String, Future<void> Function(String, String)>{
    'move': service.move,
    'copy': service.copy,
  };

  for (final entry in operations.entries) {
    final op = entry.value;

    group('${entry.key} onto a taken destination', () {
      test('file onto file: refused, both intact', () async {
        final a = file('a.txt', 'source');
        final b = file('b.txt', 'keep me');
        await expectLater(
          op(a.path, b.path),
          throwsA(isA<FileSystemException>()),
        );
        expect(a.readAsStringSync(), 'source');
        expect(b.readAsStringSync(), 'keep me');
      });

      test('folder onto folder: refused, both intact', () async {
        final src = folder('src', 'from_src');
        final dst = folder('dst', 'from_dst');
        await expectLater(
          op(src.path, dst.path),
          throwsA(isA<FileSystemException>()),
        );
        expect(namesIn(src), ['from_src.txt']);
        expect(namesIn(dst), ['from_dst.txt']);
      });

      test('folder onto an empty folder: refused', () async {
        final src = folder('src', 'from_src');
        final dst = Directory('${root.path}/dst')..createSync();
        await expectLater(
          op(src.path, dst.path),
          throwsA(isA<FileSystemException>()),
        );
        expect(namesIn(src), ['from_src.txt']);
        expect(namesIn(dst), isEmpty);
      });

      test('file onto a broken link: refused, link untouched', () async {
        final a = file('a.txt', 'source');
        final link = Link('${root.path}/dangling')
          ..createSync('${root.path}/missing');
        await expectLater(
          op(a.path, link.path),
          throwsA(isA<FileSystemException>()),
        );
        expect(a.readAsStringSync(), 'source');
        expect(
          FileSystemEntity.typeSync(link.path, followLinks: false),
          FileSystemEntityType.link,
        );
        expect(link.targetSync(), '${root.path}/missing');
        expect(File('${root.path}/missing').existsSync(), isFalse);
      });
    });

    test('${entry.key} of a missing source still fails', () async {
      await expectLater(
        op('${root.path}/nope.txt', '${root.path}/out.txt'),
        throwsA(isA<FileSystemException>()),
      );
      expect(File('${root.path}/out.txt').existsSync(), isFalse);
    });
  }

  test('move onto its own path is a no-op, as in rename', () async {
    final a = file('a.txt', 'same');
    await service.move(a.path, a.path);
    expect(a.readAsStringSync(), 'same');
  });

  test('copy onto its own path is refused and the file stays', () async {
    final a = file('a.txt', 'same');
    await expectLater(
      service.copy(a.path, a.path),
      throwsA(isA<FileSystemException>()),
    );
    expect(a.readAsStringSync(), 'same');
  });

  group('free destination works as before', () {
    test('move of a file: the source is gone', () async {
      final a = file('a.txt', 'source');
      await service.move(a.path, '${root.path}/b.txt');
      expect(a.existsSync(), isFalse);
      expect(File('${root.path}/b.txt').readAsStringSync(), 'source');
    });

    test('move of a folder: the source is gone', () async {
      final src = folder('src', 'from_src');
      await service.move(src.path, '${root.path}/dst');
      expect(src.existsSync(), isFalse);
      expect(namesIn(Directory('${root.path}/dst')), ['from_src.txt']);
    });

    test('copy of a file: both exist', () async {
      final a = file('a.txt', 'source');
      await service.copy(a.path, '${root.path}/b.txt');
      expect(a.readAsStringSync(), 'source');
      expect(File('${root.path}/b.txt').readAsStringSync(), 'source');
    });

    test('copy of a folder copies its subfolders', () async {
      final src = folder('src', 'top');
      final sub = Directory('${src.path}/sub/deeper')
        ..createSync(recursive: true);
      File('${sub.path}/leaf.txt').writeAsStringSync('leaf');
      await service.copy(src.path, '${root.path}/dst');
      expect(File('${root.path}/dst/top.txt').readAsStringSync(), 'top');
      expect(
        File('${root.path}/dst/sub/deeper/leaf.txt').readAsStringSync(),
        'leaf',
      );
      expect(File('${src.path}/sub/deeper/leaf.txt').existsSync(), isTrue);
    });
  });
}
