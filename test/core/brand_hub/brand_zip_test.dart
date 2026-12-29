import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/brand_hub/brand_assets_scanner.dart';
import 'package:brainiac_plus/core/brand_hub/brand_zip.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory project;
  setUp(() => project = Directory.systemTemp.createTempSync('brand_zip'));
  tearDown(() => project.deleteSync(recursive: true));

  void put(String rel, String text) => File('${project.path}/.brainiac/$rel')
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(text);

  BrandZipResult build() => BrandZip.build(
    projectPath: project.path,
    assets: BrandAssetsScanner.scanNow(project.path),
    identity: {
      'name': 'Aurora',
      'applied': {'readme': 'x'},
      'updatedAt': '2026-12-28',
    },
  );

  test('has the files in folders with plain names, and what the Kit keeps for '
      'itself stays out', () {
    put('identity/logo.png', 'logo');
    put('identity/logos/scuro.png', 'scuro');
    put('identity/graphics/post.png', 'post');
    final zip = build();
    final text = latin1.decode(zip.bytes);
    for (final name in [
      'logo/logo.png',
      'logo/variants/scuro.png',
      'graphics/post.png',
      'brand.json',
      'colors.css',
    ]) {
      expect(text, contains(name));
    }
    expect(text, contains('Aurora'));
    expect(text, isNot(contains('updatedAt')));
    expect(text, isNot(contains('applied')));
    expect(zip.skipped, isEmpty);
  });

  test('a linked file is left out, and said', () {
    final secret = File('${project.path}/segreto.png')
      ..writeAsStringSync('segreto');
    final link = Link('${project.path}/.brainiac/identity/graphics/a.png');
    link.parent.createSync(recursive: true);
    link.createSync(secret.path);
    expect(latin1.decode(build().bytes), isNot(contains('segreto')));
  }, skip: Platform.isWindows ? 'links need a privilege there' : false);

  test('opens with another program', () {
    put('identity/logo.png', 'logo');
    final file = File('${project.path}/a.zip')..writeAsBytesSync(build().bytes);
    final r = Process.runSync('python3', [
      '-I',
      '-c',
      'import sys,zipfile;z=zipfile.ZipFile(sys.argv[1]);'
          'assert z.testzip() is None;print(z.read("logo/logo.png").decode())',
      file.path,
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    expect('${r.stdout}'.trim(), 'logo');
  }, skip: Platform.isWindows ? 'no python3 by that name' : false);

  test('its name comes from the brand\'s', () {
    expect(BrandZip.fileNameOf('Palestra Pro'), 'palestra-pro-brand.zip');
    expect(BrandZip.fileNameOf('../..'), 'progetto-brand.zip');
    expect(BrandZip.fileNameOf('Caffè'), 'caffè-brand.zip');
  });
}
