import 'dart:io';

import 'package:brainiac_plus/core/web_images/image_credits.dart';
import 'package:brainiac_plus/core/web_images/web_image.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory project;
  setUp(() => project = Directory.systemTemp.createTempSync('credits-'));
  tearDown(() => project.deleteSync(recursive: true));

  ImageCredit saved(String name, ImageRights rights) {
    final file = File(p.join(project.path, name))..writeAsStringSync(name);
    return ImageCredit(
      file: name,
      sha256: '${sha256.convert(file.readAsBytesSync())}',
      rights: rights,
      page: 'https://inn.example',
    );
  }

  test('drafts count while the file is there, and is that one', () {
    addImageCredits(project.path, [
      saved('a.jpg', ImageRights.draft),
      saved('b.jpg', ImageRights.draft),
    ]);
    addImageCredits(project.path, [
      saved('c.jpg', ImageRights.draft),
      saved('d.jpg', ImageRights.free),
    ]);
    List<String> drafts() => [
      for (final d in draftImages(project.path)) d.file,
    ];
    expect(drafts(), ['a.jpg', 'b.jpg', 'c.jpg']);
    File(p.join(project.path, 'a.jpg')).deleteSync();
    File(p.join(project.path, 'b.jpg')).writeAsStringSync('my own photo');
    expect(drafts(), ['c.jpg']);
    expect(draftImagesNote(draftImages(project.path)), contains('1 immagine'));
    addImageCredits(project.path, [saved('c.jpg', ImageRights.free)]);
    expect(drafts(), isEmpty);
    expect(draftImagesNote(const []), isEmpty);
  });

  test('a file nobody can read is no credit; odd rights are a draft', () {
    expect(readImageCredits(project.path), isEmpty);
    final file = File(p.join(project.path, '.brainiac', 'images.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync('{');
    expect(readImageCredits(project.path), isEmpty);
    file.writeAsStringSync('{"images":[{"file":"x.jpg","rights":"mine"},3]}');
    expect(readImageCredits(project.path).single.rights, ImageRights.draft);
  });

  test('a name outside the project is not looked at', () {
    writeImageCredits(project.path, const [
      ImageCredit(file: '../x', sha256: '', rights: ImageRights.draft),
    ]);
    expect(draftImages(project.path), isEmpty);
  });
}
