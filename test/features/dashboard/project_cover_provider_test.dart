import 'dart:io';

import 'package:brainiac_plus/features/dashboard/providers/project_cover_provider.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('cover'));
  tearDown(() => root.deleteSync(recursive: true));

  /// `exports/<name>`, written [day] October.
  String done(String name, int day) {
    final f = File('${root.path}/exports/$name')
      ..createSync(recursive: true)
      ..writeAsStringSync('x')
      ..setLastModifiedSync(DateTime(2026, 10, day));
    return f.path;
  }

  Future<String?> noStill(String path) async => null;

  test('nothing finished: no cover', () async {
    expect(await coverOf(root.path, stillOf: noStill), isNull);
    done('nota.txt', 1);
    expect(await coverOf(root.path, stillOf: noStill), isNull);
  });

  test('the newest picture, with the moment it was made', () async {
    done('uno.png', 1);
    final last = done('due.png', 2);
    done('tre.svg', 3);
    final cover = await coverOf(root.path, stillOf: noStill);
    expect(cover?.path, last);
    expect(cover?.modified, DateTime(2026, 10, 2));
  });

  test(
    'a newer video gives its first frame; without one, the picture',
    () async {
      final picture = done('uno.png', 1);
      done('due.mp4', 2);
      final still = File('${root.path}/fermo.png')..writeAsStringSync('x');

      final cover = await coverOf(root.path, stillOf: (_) async => still.path);
      expect(cover?.path, still.path);
      expect((await coverOf(root.path, stillOf: noStill))?.path, picture);
    },
  );

  test('a trial of the 3D flow is not the cover', () async {
    final picture = done('uno.png', 1);
    done('prova.png', 3);
    done('anteprima-modello.png', 4);
    expect((await coverOf(root.path, stillOf: noStill))?.path, picture);
  });
}
