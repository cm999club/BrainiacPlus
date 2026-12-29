import 'dart:io';

import 'package:brainiac_plus/core/brand_hub/brand_assets.dart';
import 'package:brainiac_plus/core/brand_hub/brand_assets_editor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory project;
  late Directory elsewhere;

  setUp(() {
    project = Directory.systemTemp.createTempSync('brand_edit');
    elsewhere = Directory.systemTemp.createTempSync('brand_src');
  });
  tearDown(() {
    project.deleteSync(recursive: true);
    elsewhere.deleteSync(recursive: true);
  });

  String src(String name, [List<int> bytes = const [1, 2, 3]]) {
    final f = File('${elsewhere.path}/$name')..writeAsBytesSync(bytes);
    return f.path;
  }

  test('the main logo stays among the variants, once', () async {
    final id = Directory('${project.path}/.brainiac/identity')
      ..createSync(recursive: true);
    File('${id.path}/logo.png').writeAsBytesSync([1, 2, 3]);
    List<String> kept() => [
      for (final f in Directory('${id.path}/logos').listSync()) f.path,
    ];
    await BrandAssetsEditor.keepPrimary(project.path, 'identity/logo.png');
    expect(File(kept().single).readAsBytesSync(), [1, 2, 3]);
    await BrandAssetsEditor.keepPrimary(project.path, 'identity/logo.png');
    expect(kept(), hasLength(1));
  });

  group('import', () {
    test(
      'a graphic is copied into identity/graphics, under its own name',
      () async {
        final rel = await BrandAssetsEditor.import(
          projectPath: project.path,
          sourcePath: src('banner.webp'),
          kind: BrandAssetKind.graphic,
        );
        expect(rel, 'identity/graphics/banner.webp');
        expect(File('${project.path}/.brainiac/$rel').readAsBytesSync(), [
          1,
          2,
          3,
        ]);
      },
    );

    test(
      'a name already taken gets a number, nothing is overwritten',
      () async {
        await BrandAssetsEditor.import(
          projectPath: project.path,
          sourcePath: src('post.png', [9]),
          kind: BrandAssetKind.graphic,
        );
        final second = await BrandAssetsEditor.import(
          projectPath: project.path,
          sourcePath: src('post.png', [8]),
          kind: BrandAssetKind.graphic,
        );
        expect(second, 'identity/graphics/post-2.png');
        expect(
          File(
            '${project.path}/.brainiac/identity/graphics/post.png',
          ).readAsBytesSync(),
          [9],
        );
      },
    );

    test('a file of the wrong kind is refused, nothing is copied', () async {
      await expectLater(
        BrandAssetsEditor.import(
          projectPath: project.path,
          sourcePath: src('notes.txt'),
          kind: BrandAssetKind.graphic,
        ),
        throwsArgumentError,
      );
      expect(
        Directory('${project.path}/.brainiac/identity').existsSync(),
        isFalse,
      );
    });

    test('a symbolic link is refused: it could point anywhere', () async {
      final target = src('real.png');
      final link = '${elsewhere.path}/link.png';
      Link(link).createSync(target);
      await expectLater(
        BrandAssetsEditor.import(
          projectPath: project.path,
          sourcePath: link,
          kind: BrandAssetKind.graphic,
        ),
        throwsArgumentError,
      );
    });

    test('a name with odd characters is cleaned to a plain one', () async {
      final rel = await BrandAssetsEditor.import(
        projectPath: project.path,
        sourcePath: src('mio logo (2) ..x.png'),
        kind: BrandAssetKind.graphic,
      );
      expect(rel, 'identity/graphics/mio-logo-2-x.png');
    });
  });

  group('primary logo', () {
    test('making a variant primary copies it to logo.png, the old one kept '
        'as it was', () async {
      await BrandAssetsEditor.import(
        projectPath: project.path,
        sourcePath: src('logo.png', [5]),
        kind: BrandAssetKind.logo,
      );
      final variant = await BrandAssetsEditor.import(
        projectPath: project.path,
        sourcePath: src('mono.png', [7]),
        kind: BrandAssetKind.logo,
      );
      await BrandAssetsEditor.makePrimary(project.path, variant);
      expect(
        File('${project.path}/.brainiac/identity/logo.png').readAsBytesSync(),
        [7],
      );
      expect(variant, 'identity/logos/mono.png');
      expect(File('${project.path}/.brainiac/$variant').readAsBytesSync(), [7]);
    });

    test('only a logo variant can become the primary logo', () async {
      await expectLater(
        BrandAssetsEditor.makePrimary(
          project.path,
          'identity/graphics/banner.webp',
        ),
        throwsArgumentError,
      );
    });
  });

  group('delete', () {
    test('removes a brand file, and only a brand file', () async {
      final rel = await BrandAssetsEditor.import(
        projectPath: project.path,
        sourcePath: src('banner.webp'),
        kind: BrandAssetKind.graphic,
      );
      await BrandAssetsEditor.delete(project.path, rel);
      expect(File('${project.path}/.brainiac/$rel').existsSync(), isFalse);

      Directory('${project.path}/src').createSync();
      File('${project.path}/src/main.dart').writeAsStringSync('x');
      await expectLater(
        BrandAssetsEditor.delete(project.path, 'src/main.dart'),
        throwsArgumentError,
      );
      expect(File('${project.path}/src/main.dart').existsSync(), isTrue);
    });
  });
}
