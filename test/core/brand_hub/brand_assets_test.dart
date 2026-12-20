import 'package:brainiac_plus/core/brand_hub/brand_assets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('classify', () {
    test('logos: the primary files and the extra variants', () {
      expect(BrandAssets.classify('identity/logo.png'), BrandAssetKind.logo);
      expect(BrandAssets.classify('identity/logo.svg'), BrandAssetKind.logo);
      expect(
        BrandAssets.classify('identity/logos/mono.svg'),
        BrandAssetKind.logo,
      );
    });

    test('graphics are images under identity/graphics', () {
      expect(
        BrandAssets.classify('identity/graphics/banner.webp'),
        BrandAssetKind.graphic,
      );
      expect(
        BrandAssets.classify('identity/graphics/post.jpeg'),
        BrandAssetKind.graphic,
      );
    });

    test('fonts are font files under identity/fonts', () {
      expect(
        BrandAssets.classify('identity/fonts/Inter.woff2'),
        BrandAssetKind.font,
      );
      expect(
        BrandAssets.classify('identity/fonts/Mono.ttf'),
        BrandAssetKind.font,
      );
    });

    test(
      'anything else, or a wrong extension in the right folder, is other',
      () {
        expect(BrandAssets.classify('README.md'), BrandAssetKind.other);
        expect(
          BrandAssets.classify('identity/logos/notes.txt'),
          BrandAssetKind.other,
        );
        expect(
          BrandAssets.classify('identity/graphics/script.js'),
          BrandAssetKind.other,
        );
        expect(
          BrandAssets.classify('identity/fonts/logo.png'),
          BrandAssetKind.other,
        );
      },
    );

    test('paths that climb out or are absolute are other', () {
      expect(
        BrandAssets.classify('identity/logos/../../x.png'),
        BrandAssetKind.other,
      );
      expect(
        BrandAssets.classify('/etc/identity/logos/x.png'),
        BrandAssetKind.other,
      );
      expect(
        BrandAssets.classify('identity\\logos\\x.png'),
        BrandAssetKind.other,
      );
    });
  });

  group('fromPaths', () {
    test('groups the files, sorted, without duplicates or other files', () {
      final assets = BrandAssets.fromPaths([
        'identity/graphics/b.png',
        'identity/graphics/a.png',
        'identity/graphics/a.png',
        'identity/logos/mono.svg',
        'identity/logo.png',
        'identity/fonts/Inter.woff2',
        'docs/readme.md',
      ]);
      expect(assets.graphics, [
        'identity/graphics/a.png',
        'identity/graphics/b.png',
      ]);
      expect(assets.logos, ['identity/logo.png', 'identity/logos/mono.svg']);
      expect(assets.fonts, ['identity/fonts/Inter.woff2']);
    });

    test('the primary logo is logo.png, else logo.svg, else none', () {
      expect(
        BrandAssets.fromPaths([
          'identity/logo.svg',
          'identity/logo.png',
        ]).primaryLogo,
        'identity/logo.png',
      );
      expect(
        BrandAssets.fromPaths(['identity/logo.svg']).primaryLogo,
        'identity/logo.svg',
      );
      expect(
        BrandAssets.fromPaths(['identity/logos/mono.svg']).primaryLogo,
        isNull,
      );
    });
  });

  group('BrandFont', () {
    test('a Google Fonts family needs no file', () {
      final font = BrandFont.tryParse({'family': 'Inter', 'source': 'google'});
      expect(font, isNotNull);
      expect(font!.source, FontSource.google);
      expect(font.file, isNull);
    });

    test('an uploaded font needs a file inside identity/fonts', () {
      expect(
        BrandFont.tryParse({
          'family': 'Brand Sans',
          'source': 'uploaded',
          'file': 'identity/fonts/BrandSans.woff2',
        })?.file,
        'identity/fonts/BrandSans.woff2',
      );
      expect(
        BrandFont.tryParse({'family': 'Brand Sans', 'source': 'uploaded'}),
        isNull,
      );
      expect(
        BrandFont.tryParse({
          'family': 'Brand Sans',
          'source': 'uploaded',
          'file': 'identity/graphics/x.woff2',
        }),
        isNull,
      );
    });

    test('a system font is a family the machine already has', () {
      expect(
        BrandFont.tryParse({
          'family': 'DejaVu Sans',
          'source': 'system',
        })?.source,
        FontSource.system,
      );
    });

    test('a broken entry is dropped, not guessed', () {
      expect(BrandFont.tryParse({'family': '', 'source': 'google'}), isNull);
      expect(BrandFont.tryParse({'family': 'X', 'source': 'cdn'}), isNull);
      expect(BrandFont.tryParse({'source': 'google'}), isNull);
      expect(BrandFont.tryParse('Inter'), isNull);
      expect(
        BrandFont.tryParse({'family': 'X' * 61, 'source': 'google'}),
        isNull,
      );
    });

    test('toJson round-trips through tryParse', () {
      const font = BrandFont(
        family: 'Brand Sans',
        source: FontSource.uploaded,
        file: 'identity/fonts/BrandSans.woff2',
      );
      expect(BrandFont.tryParse(font.toJson()), font);
    });
  });
}
