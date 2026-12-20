import 'dart:io';

import 'package:brainiac_plus/core/brand_hub/brand_site.dart';
import 'package:flutter_test/flutter_test.dart';

BrandSiteInput _input({
  String? logo,
  String? font,
  String name = 'Palestra Pro',
}) => BrandSiteInput(
  name: name,
  tagline: 'Iscritti, abbonamenti, tornello',
  primaryHex: '#6366F1',
  backgroundHex: '#1E1B4B',
  textHex: '#FFFFFF',
  fontFamily: font,
  logoPath: logo,
);

void main() {
  group('files', () {
    test('a landing: index, styles and a note, all generated', () {
      final files = BrandSite.files(_input());
      expect(files.keys, containsAll(['index.html', 'style.css', 'README.md']));
      expect(files['index.html'], startsWith('<!-- ${BrandSite.marker}'));
      expect(files['style.css'], startsWith('/* ${BrandSite.marker}'));
    });

    test('the name and tagline are in the page, escaped', () {
      final html = BrandSite.files(
        _input(name: 'Pro <script>x</script>'),
      )['index.html']!;
      expect(html, contains('Pro &lt;script&gt;x&lt;/script&gt;'));
      expect(html, isNot(contains('<script>x</script>')));
      expect(html, contains('Iscritti, abbonamenti, tornello'));
    });

    test(
      'the logo is the project\'s own file, one folder up; none when absent',
      () {
        expect(
          BrandSite.files(_input(logo: 'identity/logo.png'))['index.html'],
          contains('src="../identity/logo.png"'),
        );
        expect(
          BrandSite.files(_input())['index.html'],
          isNot(contains('<img')),
        );
      },
    );

    test('the brand colours are the page\'s variables', () {
      final css = BrandSite.files(_input())['style.css']!;
      expect(css, contains('--primary: #6366F1;'));
      expect(css, contains('--background: #1E1B4B;'));
      expect(css, contains('--text: #FFFFFF;'));
    });

    test('a colour that is not #RRGGBB falls back, it is not written raw', () {
      final css = BrandSite.files(
        BrandSiteInput(
          name: 'x',
          tagline: '',
          primaryHex: 'red; background: url(x)',
          backgroundHex: '#1E1B4B',
          textHex: '#FFFFFF',
        ),
      )['style.css']!;
      expect(css, contains('--primary: ${BrandSite.fallbackPrimary};'));
      expect(css, isNot(contains('url(x)')));
    });

    test('a loaded brand font is used, otherwise the system sans-serif', () {
      expect(
        BrandSite.files(_input(font: 'Inter'))['style.css'],
        contains("--font: 'Inter', sans-serif;"),
      );
      expect(
        BrandSite.files(_input())['style.css'],
        contains('--font: system-ui, sans-serif;'),
      );
    });
  });

  group('writer', () {
    late Directory project;
    setUp(() => project = Directory.systemTemp.createTempSync('brand_site'));
    tearDown(() => project.deleteSync(recursive: true));

    test(
      'writes the site in the site folder, and rewrites its own files',
      () async {
        final first = await BrandSiteWriter.write(project.path, _input());
        expect(first.written, containsAll(['index.html', 'style.css']));
        expect(File('${project.path}/site/index.html').existsSync(), isTrue);

        final second = await BrandSiteWriter.write(
          project.path,
          _input(name: 'Palestra Nuova'),
        );
        expect(second.written, contains('index.html'));
        expect(
          File('${project.path}/site/index.html').readAsStringSync(),
          contains('Palestra Nuova'),
        );
      },
    );

    test('a file the user wrote by hand is never overwritten', () async {
      Directory('${project.path}/site').createSync();
      File(
        '${project.path}/site/index.html',
      ).writeAsStringSync('<h1>Mia pagina</h1>');

      final result = await BrandSiteWriter.write(project.path, _input());
      expect(result.skipped, contains('index.html'));
      expect(
        File('${project.path}/site/index.html').readAsStringSync(),
        '<h1>Mia pagina</h1>',
      );
    });
  });
}
