import 'dart:io';

import 'package:brainiac_plus/core/brand_hub/brand_assets_scanner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory project;

  setUp(() => project = Directory.systemTemp.createTempSync('brand_scan'));
  tearDown(() => project.deleteSync(recursive: true));

  void touch(String rel) {
    final f = File('${project.path}/.brainiac/$rel')
      ..parent.createSync(recursive: true);
    f.writeAsBytesSync(const [0]);
  }

  test('a project without an identity folder has no assets', () async {
    final assets = await BrandAssetsScanner.scan(project.path);
    expect(assets.logos, isEmpty);
    expect(assets.graphics, isEmpty);
    expect(assets.fonts, isEmpty);
    expect(assets.primaryLogo, isNull);
  });

  test(
    'finds logos, graphics and fonts, with project-relative paths',
    () async {
      touch('identity/logo.png');
      touch('identity/logos/mono.svg');
      touch('identity/graphics/banner.webp');
      touch('identity/graphics/notes.txt');
      touch('identity/fonts/Inter.woff2');
      touch('src/main.dart');

      final assets = await BrandAssetsScanner.scan(project.path);
      expect(assets.primaryLogo, 'identity/logo.png');
      expect(assets.logos, ['identity/logo.png', 'identity/logos/mono.svg']);
      expect(assets.graphics, ['identity/graphics/banner.webp']);
      expect(assets.fonts, ['identity/fonts/Inter.woff2']);
    },
  );

  test('symbolic links are not followed: they could point outside', () async {
    final outside = Directory.systemTemp.createTempSync('brand_outside');
    addTearDown(() => outside.deleteSync(recursive: true));
    File('${outside.path}/secret.png').writeAsBytesSync(const [0]);
    Directory(
      '${project.path}/.brainiac/identity/graphics',
    ).createSync(recursive: true);
    Link(
      '${project.path}/.brainiac/identity/graphics/link.png',
    ).createSync('${outside.path}/secret.png');

    final assets = await BrandAssetsScanner.scan(project.path);
    expect(assets.graphics, isEmpty);
  });

  test(
    'an identity folder that is a link is not read: it could point anywhere',
    () async {
      final outside = Directory.systemTemp.createTempSync('brand_link_target');
      addTearDown(() => outside.deleteSync(recursive: true));
      File('${outside.path}/logo.png').writeAsBytesSync(const [0]);
      Directory('${project.path}/.brainiac').createSync();
      Link('${project.path}/.brainiac/identity').createSync(outside.path);

      final assets = await BrandAssetsScanner.scan(project.path);
      expect(assets.logos, isEmpty);
      expect(BrandAssetsScanner.linkedReason(project.path), isNotNull);
    },
  );
}
