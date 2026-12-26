import 'dart:io';

import 'package:brainiac_plus/core/project_recipes/sculta3d_files.dart'
    show scultaScene;
import 'package:brainiac_plus/features/dashboard/services/work_files.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('work_files'));
  tearDown(() => dir.deleteSync(recursive: true));

  File write(String rel, [DateTime? when]) {
    final f = File(p.joinAll([dir.path, ...rel.split('/')]));
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(rel);
    if (when != null) f.setLastModifiedSync(when);
    return f;
  }

  List<String> names(List<WorkFile> files) => [for (final f in files) f.name];

  test('a folder with nothing of the kind is empty, not an error', () async {
    final none = await readWorkFiles(dir.path);
    expect(none.isEmpty, isTrue);
    expect(none.brief, isNull);
    final gone = await readWorkFiles(p.join(dir.path, 'non-c-e'));
    expect(gone.isEmpty, isTrue);
  });

  test('finished, in progress and brought, the newest first', () async {
    write('exports/vecchio.mp4', DateTime(2026, 1, 2));
    write('exports/nuovo.mp4', DateTime(2026, 5, 2));
    write('assets/filmcraft/scene/montaggio.fcraft');
    write('inbox/foto.jpg');
    write('brief.md');
    write('altro/non-qui.png');
    final files = await readWorkFiles(dir.path);
    expect(names(files.done), ['nuovo.mp4', 'vecchio.mp4']);
    expect(names(files.inProgress), ['montaggio.fcraft']);
    expect(names(files.given), ['foto.jpg']);
    expect(files.brief, p.join(dir.path, 'brief.md'));
    expect(files.isEmpty, isFalse);
  });

  test('hidden files are left out', () async {
    write('exports/.gitkeep');
    write('inbox/.gitignore');
    write('assets/.cache/miniatura.png');
    expect((await readWorkFiles(dir.path)).isEmpty, isTrue);
  });

  test('links are neither shown nor followed', () async {
    final outside = Directory.systemTemp.createTempSync('work_outside');
    addTearDown(() => outside.deleteSync(recursive: true));
    File(p.join(outside.path, 'privato.txt')).writeAsStringSync('x');
    Link(p.join(dir.path, 'inbox')).createSync(outside.path);
    Directory(p.join(dir.path, 'exports')).createSync();
    Link(
      p.join(dir.path, 'exports', 'porta'),
    ).createSync(p.join(outside.path, 'privato.txt'));
    Link(p.join(dir.path, 'exports', 'fuori')).createSync(outside.path);
    expect((await readWorkFiles(dir.path)).isEmpty, isTrue);
  }, skip: Platform.isWindows ? 'links need a privilege there' : null);

  test('the signature moves with every change of a file', () async {
    final f = write('exports/a.png', DateTime(2026, 1, 1));
    final first = (await readWorkFiles(dir.path)).signature;
    expect((await readWorkFiles(dir.path)).signature, first);
    f.setLastModifiedSync(DateTime(2026, 1, 2));
    final second = (await readWorkFiles(dir.path)).signature;
    expect(second, isNot(first));
    write('inbox/b.png');
    expect((await readWorkFiles(dir.path)).signature, isNot(second));
  });

  group('what the 3D flow leaves in exports/', () {
    test('a trial is in progress, the video is finished', () async {
      write('exports/anteprima-modello.png', DateTime(2026, 1, 1));
      write('exports/prova.png', DateTime(2026, 1, 3));
      write('exports/video.mp4', DateTime(2026, 1, 2));
      write('assets/filmcraft/montaggio.fcraft', DateTime(2026, 1, 2));
      write('modelli/scena.sculta');
      final files = await readWorkFiles(dir.path);
      expect(names(files.done), ['video.mp4']);
      expect(names(files.inProgress), [
        'prova.png',
        'montaggio.fcraft',
        'anteprima-modello.png',
      ]);
    });

    test('the model a project is born with is nobody\'s work', () async {
      write('exports/anteprima-modello.png');
      write('modelli/scena.sculta').writeAsStringSync(scultaScene);
      expect((await readWorkFiles(dir.path)).isEmpty, isTrue);
    });
  });
}
