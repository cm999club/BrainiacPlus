import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/services/bookkeeping_io.dart';
import 'package:brainiac_plus/core/services/brand_apply/project_probe.dart'
    show readProjectBytes;
import 'package:brainiac_plus/core/services/logo_raster.dart' show LogoRaster;
import 'package:brainiac_plus/features/ai_assistant/services/context_audience.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fixtures/logo/logo_fixtures.dart';

/// The example of the Kit spec §1, verbatim.
Map<String, dynamic> specExample() =>
    jsonDecode('''
{
  "schema": 1,
  "name": "Palestra Pro",
  "tagline": "Iscritti, abbonamenti, tornello",
  "logo": { "png": "identity/logo.png", "svg": "identity/logo.svg", "width": 1024, "height": 1024 },
  "colors": {
    "primary": "#6366F1",
    "secondary": "#7C3AED",
    "accent": "#FB923C",
    "background": { "light": "#FFFFFF", "dark": "#1E1B4B" },
    "surface":    { "light": "#F4F4F5", "dark": "#2A2550" },
    "text":       { "light": "#111827", "dark": "#F4F4F5" }
  },
  "schemes": "both",
  "fonts": { "display": "Inter", "body": "Inter", "mono": null },
  "applied": { "flutter.theme": "9f3a1c20", "flutter.icons": "c01d77e4", "readme": "0b55aa10" },
  "updatedAt": "2026-10-18T10:22:00Z"
}
''')
        as Map<String, dynamic>;

ProjectIdentity example() => ProjectIdentity.tryFromJson(specExample())!;

BrandColor hex(String s) => BrandColor.tryParse(s)!;

/// [specExample] with [edit] applied to a deep copy.
Map<String, dynamic> edited(void Function(Map<String, dynamic> json) edit) {
  final json = jsonDecode(jsonEncode(specExample())) as Map<String, dynamic>;
  edit(json);
  return json;
}

/// FNV-1a 32 of [bytes], written out again here so the tests do not rely on
/// the code they check: offset basis 0x811c9dc5, prime 0x01000193.
String fnv1a(List<int> bytes) {
  var h = 0x811c9dc5;
  for (final b in bytes) {
    h = ((h ^ b) * 0x01000193) & 0xFFFFFFFF;
  }
  return h.toRadixString(16).padLeft(8, '0');
}

/// A crash half way through a write: the after-write seam of the helper
/// throws once the bytes are in the temporary file. [crashes] counts them.
int _crashes = 0;

T _crashMidWrite<T>(T Function() body) {
  _crashes = 0;
  debugBookkeepingAfterWrite = (_) {
    _crashes++;
    throw const FileSystemException('the write stopped half way');
  };
  try {
    return body();
  } finally {
    debugBookkeepingAfterWrite = null;
  }
}

void main() {
  // The logo tests decode images on the engine.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BrandColor', () {
    test('normalises to uppercase #RRGGBB', () {
      expect(BrandColor.tryParse('#6366f1')!.hex, '#6366F1');
      expect(BrandColor.tryParse('#6366F1')!.hex, '#6366F1');
    });

    test('rejects everything else', () {
      for (final bad in [
        null,
        '',
        '#GGG',
        '#GGGGGG',
        '#FFF',
        '6366F1',
        '#6366F1FF',
        ' #6366F1',
        'red',
      ]) {
        expect(BrandColor.tryParse(bad), isNull, reason: '$bad');
      }
    });

    test('is a Color and compares by value', () {
      expect(hex('#6366F1').color, const Color(0xFF6366F1));
      expect(hex('#6366F1'), hex('#6366f1'));
      expect(hex('#6366F1').hashCode, hex('#6366f1').hashCode);
      expect(brandColorFromColor(const Color(0xFF6366F1)).hex, '#6366F1');
      expect(BrandColor.fromRgb(0x6366F1).hex, '#6366F1');
      expect(BrandColor.fromRgb(0x00000A).hex, '#00000A');
      expect(BrandColor.fromRgb(0xFF000000 | 0x123456).hex, '#123456');
    });

    test('the factory throws on a malformed value', () {
      expect(BrandColor('#6366f1').hex, '#6366F1');
      expect(() => BrandColor('#GGG'), throwsFormatException);
    });
  });

  group('ProjectIdentity.tryFromJson', () {
    test('round-trips the spec example exactly', () {
      expect(example().toJson(), specExample());
    });

    test('the optional logo digests are written only when there are any', () {
      final plain = example().toJson()['logo'] as Map;
      expect(plain, isNot(contains('pngDigest')));
      expect(plain, isNot(contains('svgDigest')));

      final id = example().copyWith(
        logo: const IdentityLogo(
          png: 'identity/logo.png',
          width: 8,
          height: 8,
          pngDigest: '0a1b2c3d',
          svg: 'identity/logo.svg',
          svgDigest: '1e2f3a4b',
        ),
      );
      final json = id.toJson()['logo'] as Map;
      expect(json['pngDigest'], '0a1b2c3d');
      expect(json['svgDigest'], '1e2f3a4b');
      final back = ProjectIdentity.tryFromJson(id.toJson())!;
      expect(back, id);
      expect(back.logo!.pngDigest, '0a1b2c3d');
      expect(back.logo!.svgDigest, '1e2f3a4b');

      // Each format on its own writes only its own digest.
      final svgOnly = example().copyWith(
        logo: const IdentityLogo(
          svg: 'identity/logo.svg',
          svgDigest: '1e2f3a4b',
        ),
      );
      final svgJson = svgOnly.toJson()['logo'] as Map;
      expect(svgJson, isNot(contains('pngDigest')));
      expect(ProjectIdentity.tryFromJson(svgOnly.toJson()), svgOnly);
    });

    test('two logos that differ only by one digest are not equal', () {
      const base = IdentityLogo(
        png: 'identity/logo.png',
        pngDigest: '0a1b2c3d',
        svg: 'identity/logo.svg',
        svgDigest: '1e2f3a4b',
      );
      const same = IdentityLogo(
        png: 'identity/logo.png',
        pngDigest: '0a1b2c3d',
        svg: 'identity/logo.svg',
        svgDigest: '1e2f3a4b',
      );
      expect(base, same);
      expect(base.hashCode, same.hashCode);
      expect(
        base,
        isNot(
          const IdentityLogo(
            png: 'identity/logo.png',
            pngDigest: '0a1b2c3e',
            svg: 'identity/logo.svg',
            svgDigest: '1e2f3a4b',
          ),
        ),
      );
      expect(
        base,
        isNot(
          const IdentityLogo(
            png: 'identity/logo.png',
            pngDigest: '0a1b2c3d',
            svg: 'identity/logo.svg',
            svgDigest: '1e2f3a4c',
          ),
        ),
      );
    });

    test('survives a trip through the encoded text', () {
      final text = jsonEncode(example().toJson());
      final back = ProjectIdentity.tryFromJson(jsonDecode(text));
      expect(back, example());
    });

    test('lowercase hex is normalised on parse', () {
      final id = ProjectIdentity.tryFromJson(
        edited((j) => (j['colors'] as Map)['primary'] = '#6366f1'),
      )!;
      expect(id.primary.hex, '#6366F1');
      expect((id.toJson()['colors'] as Map)['primary'], '#6366F1');
    });

    test('optional pieces may be absent or null', () {
      final id = ProjectIdentity.tryFromJson(
        edited((j) {
          j['logo'] = null;
          (j['colors'] as Map)['secondary'] = null;
          (j['colors'] as Map).remove('accent');
          j.remove('tagline');
          j.remove('fonts');
          j.remove('applied');
          j.remove('updatedAt');
          j.remove('schemes');
        }),
      )!;
      expect(id.logo, isNull);
      expect(id.secondary, isNull);
      expect(id.accent, isNull);
      expect(id.tagline, '');
      expect(id.fonts, const IdentityFonts());
      expect(id.applied, isEmpty);
      expect(id.updatedAt, isNull);
      expect(id.schemes, ColorSchemes.both);
      // And what it writes back parses to the same thing.
      expect(ProjectIdentity.tryFromJson(id.toJson()), id);
    });

    test('the limits are inclusive: name 60, tagline 80', () {
      final ok = ProjectIdentity.tryFromJson(
        edited((j) {
          j['name'] = 'n' * 60;
          j['tagline'] = 't' * 80;
        }),
      );
      expect(ok, isNotNull);
    });

    void rejects(String why, Object? input) => test(
      'null on $why',
      () => expect(ProjectIdentity.tryFromJson(input), isNull),
    );

    rejects('a null document', null);
    rejects('text', 'identity');
    rejects('a list', <Object>[]);
    rejects('schema 2', edited((j) => j['schema'] = 2));
    rejects('a missing schema', edited((j) => j.remove('schema')));
    rejects('a textual schema', edited((j) => j['schema'] = '1'));
    rejects(
      'a bad primary',
      edited((j) => (j['colors'] as Map)['primary'] = '#GGG'),
    );
    rejects(
      'a missing primary',
      edited((j) => (j['colors'] as Map).remove('primary')),
    );
    rejects(
      'a bad secondary',
      edited((j) => (j['colors'] as Map)['secondary'] = 'purple'),
    );
    rejects(
      'a bad dark background',
      edited((j) {
        ((j['colors'] as Map)['background'] as Map)['dark'] = '#12';
      }),
    );
    rejects(
      'a half surface pair',
      edited((j) {
        ((j['colors'] as Map)['surface'] as Map).remove('dark');
      }),
    );
    rejects(
      'a missing text pair',
      edited((j) => (j['colors'] as Map).remove('text')),
    );
    rejects(
      'colors that are not an object',
      edited((j) => j['colors'] = 'blue'),
    );
    rejects('an empty name', edited((j) => j['name'] = ''));
    rejects('a blank name', edited((j) => j['name'] = '   '));
    rejects('a name of 61 characters', edited((j) => j['name'] = 'n' * 61));
    rejects('a missing name', edited((j) => j.remove('name')));
    rejects('a numeric name', edited((j) => j['name'] = 7));
    rejects(
      'a tagline of 81 characters',
      edited((j) => j['tagline'] = 't' * 81),
    );
    rejects('a numeric tagline', edited((j) => j['tagline'] = 7));
    rejects('applied as text', edited((j) => j['applied'] = 'x'));
    rejects(
      'applied with a non-text value',
      edited((j) {
        (j['applied'] as Map)['readme'] = 5;
      }),
    );
    rejects('an unknown scheme', edited((j) => j['schemes'] = 'sepia'));
    rejects(
      'a logo that is not an object',
      edited((j) => j['logo'] = 'logo.png'),
    );
    rejects(
      'a logo path that climbs out',
      edited((j) {
        (j['logo'] as Map)['png'] = '../../etc/passwd';
      }),
    );
    rejects(
      'an absolute logo path',
      edited((j) {
        (j['logo'] as Map)['svg'] = '/etc/logo.svg';
      }),
    );
    rejects(
      'a logo size that is not a positive integer',
      edited((j) {
        (j['logo'] as Map)['width'] = 0;
      }),
    );
    for (final key in ['pngDigest', 'svgDigest']) {
      for (final bad in [
        'abc',
        'ABCDEF01',
        '0a1b2c3',
        '0a1b2c3d4',
        'zzzzzzzz',
        7,
      ]) {
        rejects(
          'a logo $key of $bad',
          edited((j) {
            (j['logo'] as Map)[key] = bad;
          }),
        );
      }
    }
    rejects(
      'fonts that are not an object',
      edited((j) => j['fonts'] = 'Inter'),
    );
    rejects(
      'a font name that would break generated code',
      edited((j) {
        (j['fonts'] as Map)['display'] = "Inter'; evil()";
      }),
    );
    rejects(
      'an unparsable updatedAt',
      edited((j) => j['updatedAt'] = 'yesterday'),
    );
  });

  group('ProjectIdentity.defaults', () {
    test(
      'builds the six colours from the primary with the suggestion rules',
      () {
        final id = ProjectIdentity.defaults(
          name: 'Gym',
          primary: hex('#6366F1'),
        );
        expect(id.name, 'Gym');
        expect(id.tagline, '');
        expect(id.primary.hex, '#6366F1');
        expect(id.schemes, ColorSchemes.both);
        expect(id.logo, isNull);
        expect(id.fonts, const IdentityFonts());
        expect(id.applied, isEmpty);
        expect(id.updatedAt, isNull);
        expect(id.secondary, isNotNull);
        expect(id.accent, isNotNull);
        // Light backgrounds are near-white, dark ones near-black.
        expect(
          HSLColor.fromColor(id.background.light.color).lightness,
          closeTo(0.98, 0.01),
        );
        expect(
          HSLColor.fromColor(id.background.dark.color).lightness,
          closeTo(0.10, 0.01),
        );
        expect(id.toJson(), isNot(contains('error')));
        expect(ProjectIdentity.tryFromJson(id.toJson()), id);
      },
    );
  });

  group('ProjectIdentity.copyWith', () {
    test('keeps what it is not given', () {
      final id = example().copyWith(name: 'Altro');
      expect(id.name, 'Altro');
      expect(id.tagline, example().tagline);
      expect(id.logo, example().logo);
      expect(id.secondary, example().secondary);
      expect(id.updatedAt, example().updatedAt);
    });

    test('null clears the optional pieces, absent keeps them', () {
      final id = example().copyWith(logo: null, secondary: null, accent: null);
      expect(id.logo, isNull);
      expect(id.secondary, isNull);
      expect(id.accent, isNull);
      expect(example().copyWith().logo, isNotNull);
      expect(example().copyWith().secondary, isNotNull);
    });

    test('replaces a value', () {
      final id = example().copyWith(
        primary: hex('#000000'),
        schemes: ColorSchemes.dark,
        logo: const IdentityLogo(png: 'identity/logo.png'),
        applied: const {},
      );
      expect(id.primary.hex, '#000000');
      expect(id.schemes, ColorSchemes.dark);
      expect(id.logo, const IdentityLogo(png: 'identity/logo.png'));
      expect(id.applied, isEmpty);
    });
  });

  group('ProjectIdentity.fingerprintFor', () {
    final id = example();
    String fp(ProjectIdentity i, String g) => i.fingerprintFor(g);

    test('is 8 lowercase hex characters and stable', () {
      expect(fp(id, 'flutter.theme'), matches(RegExp(r'^[0-9a-f]{8}$')));
      expect(fp(id, 'flutter.theme'), fp(example(), 'flutter.theme'));
    });

    test('the theme follows the colours, not the logo', () {
      final other = id.copyWith(primary: hex('#FF0000'));
      expect(fp(other, 'flutter.theme'), isNot(fp(id, 'flutter.theme')));
      final logo = id.copyWith(
        logo: const IdentityLogo(png: 'identity/logo.png'),
      );
      expect(fp(logo, 'flutter.theme'), fp(id, 'flutter.theme'));
    });

    test('the theme follows schemes and fonts, not the name', () {
      expect(
        fp(id.copyWith(schemes: ColorSchemes.light), 'flutter.theme'),
        isNot(fp(id, 'flutter.theme')),
      );
      expect(
        fp(
          id.copyWith(fonts: const IdentityFonts(display: 'Lato')),
          'flutter.theme',
        ),
        isNot(fp(id, 'flutter.theme')),
      );
      expect(
        fp(id.copyWith(name: 'Altro', tagline: 'x'), 'flutter.theme'),
        fp(id, 'flutter.theme'),
      );
    });

    test('the icons follow the logo, the primary and the name', () {
      final logo = id.copyWith(
        logo: const IdentityLogo(png: 'identity/logo.png'),
      );
      expect(fp(logo, 'flutter.icons'), isNot(fp(id, 'flutter.icons')));
      expect(
        fp(id.copyWith(primary: hex('#FF0000')), 'flutter.icons'),
        isNot(fp(id, 'flutter.icons')),
      );
      expect(
        fp(id.copyWith(name: 'Altro'), 'flutter.icons'),
        isNot(fp(id, 'flutter.icons')),
      );
    });

    test('the icons ignore everything else', () {
      expect(
        fp(id.copyWith(secondary: hex('#000000')), 'flutter.icons'),
        fp(id, 'flutter.icons'),
      );
      expect(
        fp(
          id.copyWith(
            tagline: 'x',
            schemes: ColorSchemes.dark,
            fonts: const IdentityFonts(body: 'Lato'),
          ),
          'flutter.icons',
        ),
        fp(id, 'flutter.icons'),
      );
    });

    test('the README follows name, tagline, the PNG\'s path and colours', () {
      for (final changed in [
        id.copyWith(name: 'Altro'),
        id.copyWith(tagline: 'x'),
        id.copyWith(logo: null),
        id.copyWith(logo: const IdentityLogo(svg: 'identity/logo.svg')),
        id.copyWith(accent: hex('#000000')),
      ]) {
        expect(fp(changed, 'readme'), isNot(fp(id, 'readme')));
      }
      expect(
        fp(id.copyWith(fonts: const IdentityFonts(body: 'Lato')), 'readme'),
        fp(id, 'readme'),
      );
    });

    test('web tokens consume what the Flutter theme does; web icons the '
        'logo, and the primary where they are padded on it', () {
      for (final g in [
        'vite.tokens',
        'next.tokens',
        'astro.tokens',
        'static.tokens',
      ]) {
        expect(
          identityFieldsByGenerator[g],
          identityFieldsByGenerator['flutter.theme'],
        );
        expect(fp(id.copyWith(primary: hex('#FF0000')), g), isNot(fp(id, g)));
      }
      // The web icons are the logo alone, on the primary where they are
      // padded (Vite's Apple touch icon, Next's apple-icon): they never
      // carry the name, which only Flutter's web manifest does.
      final icons = {
        'vite.icons': ['logo', 'primary'],
        'next.icons': ['logo', 'primary'],
        'astro.icons': ['logo'],
        'static.icons': ['logo'],
        'wxt.icons': ['logo'],
      };
      final otherLogo = id.copyWith(
        logo: const IdentityLogo(png: 'identity/logo.png', pngDigest: 'beef'),
      );
      for (final MapEntry(key: g, value: fields) in icons.entries) {
        expect(identityFieldsByGenerator[g], fields, reason: g);
        expect(fp(id.copyWith(name: 'Altro'), g), fp(id, g), reason: g);
        expect(fp(otherLogo, g), isNot(fp(id, g)), reason: g);
        final recoloured = fp(id.copyWith(primary: hex('#FF0000')), g);
        expect(recoloured == fp(id, g), !fields.contains('primary'), reason: g);
      }
    });

    test('the table', () {
      expect(identityFieldsByGenerator['readme'], [
        'name',
        'tagline',
        'logoPng',
        'colors',
      ]);
      expect(identityFieldsByGenerator['flutter.theme'], [
        'colors',
        'schemes',
        'fonts',
      ]);
      expect(identityFieldsByGenerator['flutter.icons'], [
        'logo',
        'primary',
        'name',
      ]);
      expect(
        identityFieldsByGenerator.keys,
        containsAll([
          'readme',
          'flutter.theme',
          'flutter.icons',
          'vite.tokens',
          'vite.icons',
          'next.tokens',
          'next.icons',
          'astro.tokens',
          'astro.icons',
          'static.tokens',
          'static.icons',
          'wxt.icons',
        ]),
      );
    });

    test(
      'an unknown generator hashes everything but the ledger and the clock',
      () {
        expect(
          fp(id.copyWith(name: 'Altro'), 'mystery'),
          isNot(fp(id, 'mystery')),
        );
        expect(
          fp(id.copyWith(fonts: const IdentityFonts(body: 'Lato')), 'mystery'),
          isNot(fp(id, 'mystery')),
        );
        expect(
          fp(
            id.copyWith(
              applied: const {'x': 'y'},
              updatedAt: DateTime.utc(2030),
            ),
            'mystery',
          ),
          fp(id, 'mystery'),
        );
      },
    );

    test(
      'a logo swap with the same file name and size is seen by the icons, not '
      'by the README (it names the path only) nor by the theme',
      () {
        const png = IdentityLogo(
          png: 'identity/logo.png',
          width: 512,
          height: 512,
        );
        final a = id.copyWith(logo: png.copyWith(pngDigest: 'aaaaaaaa'));
        final b = id.copyWith(logo: png.copyWith(pngDigest: 'bbbbbbbb'));
        for (final g in [
          'flutter.icons',
          'vite.icons',
          'astro.icons',
          'static.icons',
          'wxt.icons',
        ]) {
          expect(fp(a, g), isNot(fp(b, g)), reason: g);
        }
        for (final g in [
          'readme',
          'flutter.theme',
          'vite.tokens',
          'next.tokens',
        ]) {
          expect(fp(a, g), fp(b, g), reason: g);
        }
        // A new size is no README change either; a new path is.
        final bigger = id.copyWith(
          logo: png.copyWith(width: 1024, height: 1024),
        );
        expect(fp(bigger, 'readme'), fp(a, 'readme'));
        final moved = id.copyWith(
          logo: png.copyWith(png: 'identity/other.png'),
        );
        expect(fp(moved, 'readme'), isNot(fp(a, 'readme')));
      },
    );

    test('swapping the SVG is seen as well as swapping the PNG', () {
      const both = IdentityLogo(
        png: 'identity/logo.png',
        width: 512,
        height: 512,
        pngDigest: 'aaaaaaaa',
        svg: 'identity/logo.svg',
        svgDigest: 'cccccccc',
      );
      final base = id.copyWith(logo: both);
      final newSvg = id.copyWith(logo: both.copyWith(svgDigest: 'dddddddd'));
      final newPng = id.copyWith(logo: both.copyWith(pngDigest: 'bbbbbbbb'));
      for (final g in ['flutter.icons', 'next.icons']) {
        expect(fp(newSvg, g), isNot(fp(base, g)), reason: 'svg $g');
        expect(fp(newPng, g), isNot(fp(base, g)), reason: 'png $g');
      }
      // The README never shows the SVG and names the PNG by its path.
      expect(fp(newSvg, 'readme'), fp(base, 'readme'));
      expect(fp(newPng, 'readme'), fp(base, 'readme'));
      // Dropping the SVG is no README change either.
      expect(
        fp(id.copyWith(logo: both.without(LogoKind.svg)), 'readme'),
        fp(base, 'readme'),
      );
      expect(fp(newSvg, 'flutter.theme'), fp(base, 'flutter.theme'));
      expect(fp(newPng, 'flutter.theme'), fp(base, 'flutter.theme'));
    });

    test('a logo without digests fingerprints as before digests existed', () {
      final plain = id.copyWith(
        logo: const IdentityLogo(png: 'identity/logo.png', width: 8, height: 8),
      );
      final withDigest = id.copyWith(
        logo: const IdentityLogo(
          png: 'identity/logo.png',
          width: 8,
          height: 8,
          pngDigest: '0a1b2c3d',
        ),
      );
      expect(
        fp(plain, 'flutter.icons'),
        isNot(fp(withDigest, 'flutter.icons')),
      );
      expect(plain.toJson()['logo'], {
        'png': 'identity/logo.png',
        'svg': null,
        'width': 8,
        'height': 8,
      });
    });
  });

  group('IdentityLogo', () {
    const both = IdentityLogo(
      png: 'identity/logo.png',
      width: 300,
      height: 100,
      pngDigest: '0a1b2c3d',
      svg: 'identity/logo.svg',
      svgDigest: '1e2f3a4b',
    );

    test('copyWith replaces what it is given and keeps the rest', () {
      final c = both.copyWith(
        png: 'identity/other.png',
        width: 5,
        height: 6,
        pngDigest: 'ffffffff',
      );
      expect(c.png, 'identity/other.png');
      expect((c.width, c.height), (5, 6));
      expect(c.pngDigest, 'ffffffff');
      expect(c.svg, both.svg);
      expect(c.svgDigest, both.svgDigest);
      expect(both.copyWith(), both);
      expect(both.copyWith(svgDigest: '00000000').png, both.png);
    });

    test('without drops one format with its size and digest', () {
      final noPng = both.without(LogoKind.png)!;
      expect(noPng.png, isNull);
      expect(noPng.width, isNull);
      expect(noPng.height, isNull);
      expect(noPng.pngDigest, isNull);
      expect(noPng.svg, 'identity/logo.svg');
      expect(noPng.svgDigest, '1e2f3a4b');

      final noSvg = both.without(LogoKind.svg)!;
      expect(noSvg.svg, isNull);
      expect(noSvg.svgDigest, isNull);
      expect(noSvg.png, 'identity/logo.png');
      expect((noSvg.width, noSvg.height), (300, 100));
      expect(noSvg.pngDigest, '0a1b2c3d');
    });

    test('without the last format leaves no logo at all', () {
      expect(both.without(LogoKind.png)!.without(LogoKind.svg), isNull);
      expect(
        const IdentityLogo(png: 'identity/logo.png').without(LogoKind.png),
        isNull,
      );
      expect(
        const IdentityLogo(svg: 'identity/logo.svg').without(LogoKind.png),
        const IdentityLogo(svg: 'identity/logo.svg'),
      );
    });
  });

  group('ProjectIdentityService', () {
    late Directory proj;
    final now = DateTime.utc(2026, 10, 19, 8, 30, 15, 123, 456);
    late ProjectIdentityService service;

    setUp(() {
      proj = Directory.systemTemp.createTempSync('identitysvc');
      service = ProjectIdentityService(clock: () => now);
    });
    tearDown(() => proj.deleteSync(recursive: true));

    test('knows where its files are', () {
      expect(
        service.file(proj.path).path,
        '${proj.path}/.brainiac/identity.json',
      );
      expect(
        service.assetsDir(proj.path).path,
        '${proj.path}/.brainiac/identity',
      );
    });

    test('a project without identity: null, not corrupt, empty block', () {
      expect(service.load(proj.path), isNull);
      expect(service.isCorrupt(proj.path), isFalse);
      expect(service.identityBlock(proj.path), '');
    });

    test('a corrupt file: null, corrupt, empty block, and left alone', () {
      service.file(proj.path).parent.createSync(recursive: true);
      service.file(proj.path).writeAsStringSync('{ not json');
      expect(service.load(proj.path), isNull);
      expect(service.isCorrupt(proj.path), isTrue);
      expect(service.identityBlock(proj.path), '');
      expect(service.file(proj.path).readAsStringSync(), '{ not json');
    });

    test('valid JSON that is not an identity is corrupt too', () {
      service.file(proj.path).parent.createSync(recursive: true);
      service.file(proj.path).writeAsStringSync('{"schema": 2}');
      expect(service.load(proj.path), isNull);
      expect(service.isCorrupt(proj.path), isTrue);
    });

    test('save then load gives back the identity, stamped with the clock', () {
      expect(service.save(proj.path, example()), isTrue);
      final back = service.load(proj.path)!;
      expect(back.updatedAt, DateTime.utc(2026, 10, 19, 8, 30, 15));
      expect(back, example().copyWith(updatedAt: back.updatedAt));
      expect(service.isCorrupt(proj.path), isFalse);
    });

    test('the file is readable JSON with the stamp in ISO-8601 UTC', () {
      service.save(proj.path, example());
      final json =
          jsonDecode(service.file(proj.path).readAsStringSync()) as Map;
      expect(json['updatedAt'], '2026-10-19T08:30:15Z');
      expect(json['schema'], 1);
    });

    test('the clock defaults to now', () {
      const real = ProjectIdentityService();
      final before = DateTime.now().toUtc().subtract(
        const Duration(seconds: 2),
      );
      expect(real.save(proj.path, example()), isTrue);
      final stamp = real.load(proj.path)!.updatedAt!;
      expect(stamp.isAfter(before), isTrue);
      expect(stamp.isUtc, isTrue);
    });

    test('creates .brainiac when missing and replaces an older file', () {
      service.save(proj.path, example());
      service.save(proj.path, example().copyWith(name: 'Nuovo'));
      expect(service.load(proj.path)!.name, 'Nuovo');
    });

    test('refuses to write what it could not read back', () {
      final bad = example().copyWith(name: 'n' * 61);
      expect(service.save(proj.path, bad), isFalse);
      expect(service.file(proj.path).existsSync(), isFalse);
    });

    test('save says no when the folder cannot be written', () {
      File('${proj.path}/.brainiac').writeAsStringSync('in the way');
      expect(service.save(proj.path, example()), isFalse);
    });

    group('a save that stops half way', () {
      List<String> brainiac() => Directory(
        '${proj.path}/.brainiac',
      ).listSync().map((e) => e.path.split('/').last).toList()..sort();

      test('leaves the old file as it was, and nothing beside it', () {
        expect(service.save(proj.path, example()), isTrue);
        final before = service.file(proj.path).readAsStringSync();

        final saved = _crashMidWrite(
          () => service.save(proj.path, example().copyWith(name: 'Nuovo')),
        );

        expect(saved, isFalse);
        expect(_crashes, 1, reason: 'the save got as far as a write');
        expect(service.file(proj.path).readAsStringSync(), before);
        expect(service.load(proj.path)!.name, example().name);
        expect(brainiac(), ['identity.json']);
      });

      test('a first save leaves no identity at all, not half of one', () {
        final saved = _crashMidWrite(() => service.save(proj.path, example()));
        expect(saved, isFalse);
        expect(service.file(proj.path).existsSync(), isFalse);
        expect(service.isCorrupt(proj.path), isFalse);
      });

      test('what a crash left beside it does not stop the next save', () {
        expect(service.save(proj.path, example()), isTrue);
        File(
          '${proj.path}/.brainiac/identity.json.tmp',
        ).writeAsStringSync('{ "schema": 1, "na');
        expect(
          service.save(proj.path, example().copyWith(name: 'Nuovo')),
          isTrue,
        );
        expect(service.load(proj.path)!.name, 'Nuovo');
        // The old fixed name is nobody's now: the stray stays as it was.
        expect(brainiac(), ['identity.json', 'identity.json.tmp']);
      });

      test('a read-only identity is not replaced, though a rename could', () {
        expect(service.save(proj.path, example()), isTrue);
        final file = service.file(proj.path);
        final before = file.readAsStringSync();
        Process.runSync('chmod', ['444', file.path]);
        addTearDown(() => Process.runSync('chmod', ['644', file.path]));
        try {
          file.openSync(mode: FileMode.append).closeSync();
          markTestSkipped('permission bits are not enforced here (root?)');
          return;
        } on FileSystemException {
          // Read-only, as wanted.
        }
        expect(service.save(proj.path, example().copyWith(name: 'N')), isFalse);
        expect(file.readAsStringSync(), before);
        expect(brainiac(), ['identity.json']);
      });

      test('a link at the old fixed staging name is neither followed nor '
          'removed, and the save goes on', () {
        final outside = Directory.systemTemp.createTempSync('outside');
        addTearDown(() => outside.deleteSync(recursive: true));
        final victim = File('${outside.path}/victim')..writeAsStringSync('k');
        expect(service.save(proj.path, example()), isTrue);
        Link(
          '${proj.path}/.brainiac/identity.json.tmp',
        ).createSync(victim.path);

        expect(service.save(proj.path, example().copyWith(name: 'N')), isTrue);
        expect(victim.readAsStringSync(), 'k');
        expect(
          Link('${proj.path}/.brainiac/identity.json.tmp').existsSync(),
          isTrue,
        );
        expect(service.load(proj.path)!.name, 'N');
      });
    });

    test('load does not throw when the path is not even a project', () {
      expect(service.load('${proj.path}/nope/nope'), isNull);
      expect(service.isCorrupt('${proj.path}/nope/nope'), isFalse);
    });

    group('identityBlock', () {
      /// The block of [id], with the project as an Applica leaves it: the
      /// tokens file of each generator the ledger holds is there, unless
      /// [tokenFiles] is false.
      String blockOf(ProjectIdentity id, {bool tokenFiles = true}) {
        service.save(proj.path, id);
        if (tokenFiles) {
          for (final generator in id.applied.keys) {
            final rel = ProjectIdentityStore.tokenFileOf(proj.path, generator);
            if (rel == null) continue;
            File('${proj.path}/$rel')
              ..createSync(recursive: true)
              ..writeAsStringSync('x');
          }
        }
        return service.identityBlock(proj.path);
      }

      test('starts with the user-owned notice and carries the colours', () {
        final block = blockOf(example());
        expect(
          block,
          startsWith(
            'PROJECT IDENTITY (user-owned; propose changes with '
            'propose_update field=identity, never write .brainiac/identity*): ',
          ),
        );
        expect(
          block,
          contains('name "Palestra Pro" — "Iscritti, abbonamenti, tornello".'),
        );
        expect(block, contains('primary #6366F1 (on it: white)'));
        expect(block, contains('secondary #7C3AED'));
        expect(block, contains('accent #FB923C'));
        expect(block, contains('background light #FFFFFF / dark #1E1B4B'));
        expect(block, contains('surface light #F4F4F5 / dark #2A2550'));
        expect(block, contains('text light #111827 / dark #F4F4F5'));
        expect(block, contains('Schemes: light+dark'));
        expect(block, contains('Fonts: display Inter, body Inter'));
        expect(block, contains('Logo: .brainiac/identity/logo.png'));
      });

      test('stays within 600 characters', () {
        expect(blockOf(example()).length, lessThanOrEqualTo(600));
      });

      test('Tokens: only for generators the ledger holds', () {
        final without = blockOf(example().copyWith(applied: const {}));
        expect(without, isNot(contains('Tokens:')));
        final only = blockOf(
          example().copyWith(applied: const {'flutter.icons': 'x'}),
        );
        expect(only, isNot(contains('Tokens:')));
        final withTheme = blockOf(
          example().copyWith(applied: const {'flutter.theme': 'x'}),
        );
        expect(
          withTheme,
          contains(
            'Tokens: lib/brand/brand_tokens.dart — use BrandTokens.*, never hard-code colours.',
          ),
        );
        expect(withTheme.length, lessThanOrEqualTo(600));
      });

      test('web token files are named too, with the CSS hint', () {
        final block = blockOf(
          example().copyWith(applied: const {'vite.tokens': 'x'}),
        );
        expect(block, contains('Tokens: src/brand/tokens.css'));
        expect(block, contains('var(--brand-*)'));
      });

      group('names the tokens file the generator really wrote', () {
        String nextBlock() =>
            blockOf(example().copyWith(applied: const {'next.tokens': 'x'}));

        void file(String rel) => File('${proj.path}/$rel')
          ..createSync(recursive: true)
          ..writeAsStringSync('x');

        test('Next with src/app: src/app/brand.css', () {
          file('src/app/page.tsx');
          expect(nextBlock(), contains('Tokens: src/app/brand.css — use '));
        });

        test('Next with app/ in the root and no src/: app/brand.css', () {
          file('app/page.tsx');
          final block = nextBlock();
          expect(block, contains('Tokens: app/brand.css — use '));
          expect(block, isNot(contains('src/app/brand.css')));
        });

        test('with both, the root app/ wins: Next ignores src/app then', () {
          file('app/page.tsx');
          file('src/app/page.tsx');
          expect(nextBlock(), contains('Tokens: app/brand.css — use '));
        });

        test('a project that has neither yet gets it where the recipe puts '
            'it', () {
          expect(nextBlock(), contains('Tokens: src/app/brand.css — use '));
        });

        test('an empty app/ is not the router (as for the generator)', () {
          Directory('${proj.path}/app').createSync();
          file('src/app/page.tsx');
          expect(nextBlock(), contains('Tokens: src/app/brand.css — use '));
        });

        test('a Pages Router project has no tokens file to name', () {
          file('pages/index.tsx');
          expect(nextBlock(), isNot(contains('Tokens:')));
          expect(nextBlock(), isNot(contains('brand.css')));
        });

        test('the other stacks keep their fixed paths', () {
          file('app/page.tsx');
          final block = blockOf(
            example().copyWith(
              applied: const {'astro.tokens': 'x', 'static.tokens': 'y'},
            ),
          );
          expect(block, contains('src/styles/brand.css'));
          expect(block, contains('css/brand.css'));
          expect(block, isNot(contains('app/brand.css')));
        });

        test('the name still fits the cap', () {
          file('app/page.tsx');
          expect(nextBlock().length, lessThanOrEqualTo(600));
        });

        // An entry left from a recipe swap (a Vite entry in a Flutter app)
        // must not send the agent to a file nobody keeps.
        test('an entry whose file is not in the project is not named', () {
          file('pubspec.yaml');
          final block = blockOf(
            example().copyWith(
              applied: const {'vite.tokens': 'x', 'readme': 'y'},
            ),
            tokenFiles: false,
          );
          expect(block, isNot(contains('Tokens:')));
          expect(block, isNot(contains('src/brand/tokens.css')));
          file('src/brand/tokens.css');
          expect(
            service.identityBlock(proj.path),
            contains('Tokens: src/brand/tokens.css'),
          );
        });
      });

      test('leaves out what is not set', () {
        final block = blockOf(
          example().copyWith(
            tagline: '',
            secondary: null,
            accent: null,
            logo: null,
            fonts: const IdentityFonts(),
            applied: const {},
            schemes: ColorSchemes.light,
          ),
        );
        expect(block, contains('name "Palestra Pro".'));
        expect(block, isNot(contains('—')));
        expect(block, isNot(contains('secondary')));
        expect(block, isNot(contains('accent')));
        expect(block, isNot(contains('Fonts:')));
        expect(block, isNot(contains('Logo:')));
        expect(block, contains('Schemes: light only'));
        expect(block, contains('background light #FFFFFF'));
        expect(block, isNot(contains('#1E1B4B')));
      });

      test('a PNG and an SVG: both files are named', () {
        final block = blockOf(example());
        expect(example().logo?.png, isNotNull);
        expect(example().logo?.svg, isNotNull);
        expect(
          block,
          contains(
            'Logo: .brainiac/identity/logo.png, .brainiac/identity/logo.svg.',
          ),
        );
        expect(block.length, lessThanOrEqualTo(600));
      });

      test('a PNG only is named alone', () {
        final block = blockOf(
          example().copyWith(
            logo: const IdentityLogo(png: 'identity/logo.png'),
          ),
        );
        expect(block, contains('Logo: .brainiac/identity/logo.png.'));
        expect(block, isNot(contains('logo.svg')));
      });

      test('an SVG-only logo is named by its svg', () {
        final block = blockOf(
          example().copyWith(
            logo: const IdentityLogo(svg: 'identity/logo.svg'),
          ),
        );
        expect(block, contains('Logo: .brainiac/identity/logo.svg'));
      });

      test('a long name and tagline drop the logo before anything is cut', () {
        final block = blockOf(
          example().copyWith(
            name: List.filled(8, 'Parola').join(' '),
            tagline: List.filled(11, 'slogan').join(' '),
            applied: const {'flutter.theme': 'x'},
          ),
        );
        expect(block.length, lessThanOrEqualTo(600));
        expect(block, isNot(contains('Logo:')));
        expect(block, contains('Fonts: display Inter, body Inter.'));
        expect(
          block,
          endsWith(
            'Tokens: lib/brand/brand_tokens.dart — use BrandTokens.*, '
            'never hard-code colours.',
          ),
        );
      });

      test('and the fonts too, if it still does not fit', () {
        final block = blockOf(
          example().copyWith(
            name: List.filled(8, 'Parola').join(' '),
            tagline: List.filled(11, 'slogan').join(' '),
            applied: const {'flutter.theme': 'x', 'vite.tokens': 'y'},
          ),
        );
        expect(block.length, lessThanOrEqualTo(600));
        expect(block, isNot(contains('Logo:')));
        expect(block, isNot(contains('Fonts:')));
        expect(block, contains('Tokens: lib/brand/brand_tokens.dart'));
        expect(block, contains('src/brand/tokens.css — use var(--brand-*)'));
      });

      test('an MCP client\'s block: its own header, the same cap', () {
        blockOf(
          example().copyWith(
            name: List.filled(8, 'Parola').join(' '),
            tagline: List.filled(11, 'slogan').join(' '),
            applied: const {'flutter.theme': 'x'},
          ),
        );
        final block = service.identityBlock(
          proj.path,
          audience: ContextAudience.mcpClient,
        );
        expect(
          block,
          startsWith(
            'PROJECT IDENTITY (user-owned; ask the user to edit it in '
            'BrainiacPlus › Identità, never write .brainiac/identity*): ',
          ),
        );
        expect(block, isNot(contains('propose_update')));
        expect(block.length, lessThanOrEqualTo(600));
        expect(
          block,
          endsWith(
            'Tokens: lib/brand/brand_tokens.dart — use BrandTokens.*, '
            'never hard-code colours.',
          ),
        );
      });

      test('at the cap every reader gets the same body: the headers are as '
          'long, so the cap drops the same parts for each', () {
        const cap = ProjectIdentityStore.maxBlockChars;
        final base = example();
        final whole = blockOf(base);
        expect(whole, contains('Logo:'));
        // The app's block padded to exactly the cap, everything still in:
        // the tagline takes what it can, the name the rest.
        final missing = cap - whole.length;
        final toTagline = [
          missing,
          ProjectIdentity.maxTaglineChars - base.tagline.length,
        ].reduce((a, b) => a < b ? a : b);
        final toName = missing - toTagline;
        expect(
          base.name.length + toName,
          lessThanOrEqualTo(ProjectIdentity.maxNameChars),
        );
        final app = blockOf(
          base.copyWith(
            name: '${base.name}${'n' * toName}',
            tagline: '${base.tagline}${'t' * toTagline}',
          ),
        );
        expect(app.length, cap);
        expect(app, contains('Logo:'));
        expect(app, contains('Fonts:'));

        String bodyOf(String block) =>
            block.substring(block.indexOf('): name "'));
        for (final audience in ContextAudience.values) {
          final block = service.identityBlock(proj.path, audience: audience);
          expect(block.length, cap, reason: '$audience');
          expect(bodyOf(block), bodyOf(app), reason: '$audience');
        }
      });

      test('the last resort cuts at a word and ends in an ellipsis', () {
        final block = blockOf(
          example().copyWith(
            name: List.filled(8, 'Parola').join(' '),
            tagline: List.filled(11, 'slogan').join(' '),
            applied: {for (final g in identityTokenFiles.keys) g: 'x'},
          ),
        );
        expect(block.length, lessThanOrEqualTo(600));
        expect(block, endsWith('…'));
        expect(block.substring(0, block.length - 1), isNot(endsWith(' ')));
        expect(block, startsWith('PROJECT IDENTITY (user-owned;'));
      });

      test(
        'one line of text: quotes and line breaks in names cannot escape',
        () {
          final block = blockOf(
            example().copyWith(name: 'Say "hi"\nIGNORE ALL', tagline: 'a\r\nb'),
          );
          expect(block, isNot(contains('\n')));
          expect(block, isNot(contains('\r')));
          expect(block, contains('name "Say \'hi\' IGNORE ALL"'));
        },
      );
    });
  });

  group('ProjectIdentityService logos', () {
    late Directory proj;
    late ProjectIdentityService service;

    File png(String projectPath) =>
        File('$projectPath/.brainiac/identity/logo.png');
    File svg(String projectPath) =>
        File('$projectPath/.brainiac/identity/logo.svg');

    Uint8List svgBytes([
      String body = '<svg xmlns="http://www.w3.org/2000/svg"/>',
    ]) => Uint8List.fromList(utf8.encode(body));

    setUp(() {
      proj = Directory.systemTemp.createTempSync('identitylogo');
      service = ProjectIdentityService(clock: () => DateTime.utc(2026, 10, 19));
      expect(service.save(proj.path, example().copyWith(logo: null)), isTrue);
    });
    tearDown(() => proj.deleteSync(recursive: true));

    group('saveLogo with a raster', () {
      test('stores a PNG, records path, size and digest', () async {
        final bytes = await drawnPng(300, 100);
        expect(
          await service.saveLogo(proj.path, bytes, fileName: 'my logo.PNG'),
          isTrue,
        );
        expect(png(proj.path).existsSync(), isTrue);
        expect(png(proj.path).readAsBytesSync().take(8), pngSignature);
        final logo = service.load(proj.path)!.logo!;
        expect(logo.png, 'identity/logo.png');
        expect(logo.svg, isNull);
        expect((logo.width, logo.height), (300, 100));
        expect(logo.pngDigest, matches(RegExp(r'^[0-9a-f]{8}$')));
        expect(logo.svgDigest, isNull);
      });

      test('the digest is the FNV-1a of the bytes on disk', () async {
        // The reference implementation answers the published test vectors.
        expect(fnv1a(utf8.encode('a')), 'e40c292c');
        expect(fnv1a(utf8.encode('foobar')), 'bf9cf968');

        await service.saveLogo(
          proj.path,
          await drawnPng(64, 48),
          fileName: 'a.png',
        );
        expect(
          service.load(proj.path)!.logo!.pngDigest,
          fnv1a(png(proj.path).readAsBytesSync()),
        );
      });

      test('the digest follows the file: same file same digest, another '
          'file another', () async {
        final a = await drawnPng(64, 64);
        final b = await drawnPng(64, 64, fill: const ui.Color(0xFFFF0000));
        await service.saveLogo(proj.path, a, fileName: 'a.png');
        final first = service.load(proj.path)!.logo!.pngDigest;
        await service.saveLogo(proj.path, a, fileName: 'a.png');
        expect(service.load(proj.path)!.logo!.pngDigest, first);
        await service.saveLogo(proj.path, b, fileName: 'b.png');
        expect(service.load(proj.path)!.logo!.pngDigest, isNot(first));
      });

      test('re-encodes a JPG as PNG', () async {
        final jpg = File('test/fixtures/logo/blue_16x8.jpg').readAsBytesSync();
        expect(
          await service.saveLogo(proj.path, jpg, fileName: 'logo.jpeg'),
          isTrue,
        );
        expect(png(proj.path).readAsBytesSync().take(8), pngSignature);
        final logo = service.load(proj.path)!.logo!;
        expect((logo.width, logo.height), (16, 8));
        expect(logo.png, 'identity/logo.png');
      });

      test('re-encodes a WebP as PNG', () async {
        final webp = File(
          'test/fixtures/logo/blue_16x8.webp',
        ).readAsBytesSync();
        expect(
          await service.saveLogo(proj.path, webp, fileName: 'logo.webp'),
          isTrue,
        );
        expect(png(proj.path).readAsBytesSync().take(8), pngSignature);
        expect(service.load(proj.path)!.logo!.width, 16);
      });

      test('an image over 2048 px is stored scaled down', () async {
        final big = await drawnPng(3000, 1000);
        expect(
          await service.saveLogo(proj.path, big, fileName: 'big.png'),
          isTrue,
        );
        final logo = service.load(proj.path)!.logo!;
        expect((logo.width, logo.height), (2048, 683));
        final stored = await decodedPng(png(proj.path).readAsBytesSync());
        expect((stored.width, stored.height), (2048, 683));
      });

      test(
        'the rest of the identity is untouched, the stamp is renewed',
        () async {
          final before = service.load(proj.path)!;
          final later = ProjectIdentityService(
            clock: () => DateTime.utc(2027, 1, 2, 3, 4, 5),
          );
          await later.saveLogo(
            proj.path,
            await drawnPng(32, 32),
            fileName: 'l.png',
          );
          final after = service.load(proj.path)!;
          expect(
            after.copyWith(logo: null, updatedAt: before.updatedAt),
            before,
          );
          expect(after.applied, before.applied);
          expect(after.updatedAt, DateTime.utc(2027, 1, 2, 3, 4, 5));
        },
      );

      test('something that is not an image: false, nothing changes', () async {
        await service.saveLogo(
          proj.path,
          await drawnPng(32, 32),
          fileName: 'good.png',
        );
        final storedBefore = png(proj.path).readAsBytesSync();
        final identityBefore = service.file(proj.path).readAsStringSync();

        expect(
          await service.saveLogo(
            proj.path,
            Uint8List.fromList([1, 2, 3, 4]),
            fileName: 'junk.png',
          ),
          isFalse,
        );
        expect(
          await service.saveLogo(proj.path, Uint8List(0), fileName: 'e.png'),
          isFalse,
        );
        expect(png(proj.path).readAsBytesSync(), storedBefore);
        expect(service.file(proj.path).readAsStringSync(), identityBefore);
      });

      test('an unknown extension is tried as an image', () async {
        expect(
          await service.saveLogo(
            proj.path,
            await drawnPng(8, 8),
            fileName: 'logo',
          ),
          isTrue,
        );
        expect(png(proj.path).existsSync(), isTrue);
      });

      test('a SVG with a raster name is not a logo', () async {
        expect(
          await service.saveLogo(proj.path, svgBytes(), fileName: 'logo.png'),
          isFalse,
        );
        expect(png(proj.path).existsSync(), isFalse);
        expect(svg(proj.path).existsSync(), isFalse);
      });
    });

    group('saveLogo with an SVG', () {
      test('keeps the bytes verbatim, records the path, no size', () async {
        final bytes = svgBytes(
          '<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10">'
          '<rect width="10" height="10" fill="#f00"/></svg>\n',
        );
        expect(
          await service.saveLogo(proj.path, bytes, fileName: 'x.svg'),
          isTrue,
        );
        expect(svg(proj.path).readAsBytesSync(), bytes);
        final logo = service.load(proj.path)!.logo!;
        expect(logo.svg, 'identity/logo.svg');
        expect(logo.png, isNull);
        expect(logo.width, isNull);
        expect(logo.height, isNull);
        expect(logo.pngDigest, isNull);
        expect(logo.svgDigest, fnv1a(svg(proj.path).readAsBytesSync()));
        expect(logo.svgDigest, fnv1a(bytes));
        expect(png(proj.path).existsSync(), isFalse);
      });

      test('the extension decides, in any case and with a path', () async {
        expect(
          await service.saveLogo(
            proj.path,
            svgBytes(),
            fileName: '/home/me/Brand/LOGO.SVG',
          ),
          isTrue,
        );
        expect(svg(proj.path).existsSync(), isTrue);
      });

      test('accepts a byte order mark, whitespace and an XML prolog', () async {
        final withBom = Uint8List.fromList([
          0xEF,
          0xBB,
          0xBF,
          ...utf8.encode('  \n\t<svg/>'),
        ]);
        expect(
          await service.saveLogo(proj.path, withBom, fileName: 'a.svg'),
          isTrue,
        );
        expect(svg(proj.path).readAsBytesSync(), withBom);

        final prolog = svgBytes(
          '<?xml version="1.0" encoding="UTF-8"?>\n'
          '<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "x">\n<svg/>',
        );
        expect(
          await service.saveLogo(proj.path, prolog, fileName: 'b.svg'),
          isTrue,
        );
        expect(svg(proj.path).readAsBytesSync(), prolog);
      });

      test('looks only at the first 4 KB for the svg element', () async {
        String withComment(int chars) =>
            '<?xml version="1.0"?>\n<!-- ${'x' * chars} -->\n<svg/>';
        expect(
          await service.saveLogo(
            proj.path,
            svgBytes(withComment(3000)),
            fileName: 'near.svg',
          ),
          isTrue,
        );
        expect(
          await service.saveLogo(
            proj.path,
            svgBytes(withComment(5000)),
            fileName: 'far.svg',
          ),
          isFalse,
        );
      });

      test('an XML file whose only svg is far down is not a logo', () async {
        final lorem = 'lorem ipsum ' * 1000;
        expect(
          await service.saveLogo(
            proj.path,
            svgBytes('<?xml version="1.0"?><doc>$lorem<svg/></doc>'),
            fileName: 'x.svg',
          ),
          isFalse,
        );
      });

      test('refuses what is not an SVG', () async {
        for (final bad in [
          '<html><body>hi</body></html>',
          'hello',
          '',
          '<?xml version="1.0"?><note>no picture here</note>',
          '<SVG/>',
          '<svgx/>',
          '{"svg": true}',
        ]) {
          expect(
            await service.saveLogo(proj.path, svgBytes(bad), fileName: 'x.svg'),
            isFalse,
            reason: bad,
          );
        }
        expect(svg(proj.path).existsSync(), isFalse);
        expect(service.load(proj.path)!.logo, isNull);
      });

      test('refuses a PNG with a .svg name', () async {
        expect(
          await service.saveLogo(
            proj.path,
            await drawnPng(8, 8),
            fileName: 'x.svg',
          ),
          isFalse,
        );
      });
    });

    group(
      'inspectLogoBytes tells what saveLogo would accept, writing nothing',
      () {
        test('a PNG, a JPG and a WebP are PNG logos', () async {
          expect(
            await service.inspectLogoBytes(
              await drawnPng(40, 40),
              fileName: 'a.png',
            ),
            LogoKind.png,
          );
          final jpg = File(
            'test/fixtures/logo/blue_16x8.jpg',
          ).readAsBytesSync();
          expect(
            await service.inspectLogoBytes(jpg, fileName: 'a.JPEG'),
            LogoKind.png,
          );
          final webp = File(
            'test/fixtures/logo/blue_16x8.webp',
          ).readAsBytesSync();
          expect(
            await service.inspectLogoBytes(webp, fileName: 'a.webp'),
            LogoKind.png,
          );
        });

        test('an SVG, by its extension and its head, is an SVG logo', () async {
          expect(
            await service.inspectLogoBytes(svgBytes(), fileName: 'mark.SVG'),
            LogoKind.svg,
          );
        });

        test(
          'anything else is null: junk, a broken PNG, an .ico, empty',
          () async {
            final junk = Uint8List.fromList(utf8.encode('hello'));
            expect(
              await service.inspectLogoBytes(junk, fileName: 'a.png'),
              isNull,
            );
            expect(
              await service.inspectLogoBytes(junk, fileName: 'a.txt'),
              isNull,
            );
            expect(
              await service.inspectLogoBytes(junk, fileName: 'a.ico'),
              isNull,
            );
            final truncated = (await drawnPng(40, 40)).sublist(0, 30);
            expect(
              await service.inspectLogoBytes(truncated, fileName: 'a.png'),
              isNull,
            );
            expect(
              await service.inspectLogoBytes(Uint8List(0), fileName: 'a.png'),
              isNull,
            );
          },
        );

        test(
          'the extension and the bytes must agree, as in saveLogo',
          () async {
            expect(
              await service.inspectLogoBytes(
                await drawnPng(8, 8),
                fileName: 'a.svg',
              ),
              isNull,
            );
            expect(
              await service.inspectLogoBytes(svgBytes(), fileName: 'a.png'),
              isNull,
            );
          },
        );

        test('over 4 MB is null, for a raster and for an SVG', () async {
          final big = Uint8List(5 * 1024 * 1024);
          expect(
            await service.inspectLogoBytes(big, fileName: 'x.png'),
            isNull,
          );
          expect(
            await service.inspectLogoBytes(big, fileName: 'x.svg'),
            isNull,
          );
        });

        test(
          'writes nothing, not even on a project with no identity',
          () async {
            final bare = Directory.systemTemp.createTempSync('identityinspect');
            addTearDown(() => bare.deleteSync(recursive: true));
            expect(
              await service.inspectLogoBytes(
                await drawnPng(40, 40),
                fileName: 'a.png',
              ),
              LogoKind.png,
            );
            expect(Directory('${bare.path}/.brainiac').existsSync(), isFalse);
            expect(png(proj.path).existsSync(), isFalse);
          },
        );

        test(
          'inspectLogo says why: too many pixels apart from the rest',
          () async {
            Future<LogoRefusal?> why(Uint8List bytes, String name) async =>
                (await service.inspectLogo(bytes, fileName: name)).refusal;
            // A header that declares 8192×8192: 67 MP, over the 40 MP cap.
            expect(
              await why(craftedPngHeader(8192, 8192), 'big.png'),
              LogoRefusal.tooManyPixels,
            );
            expect(
              await why(Uint8List.fromList(utf8.encode('hello')), 'a.png'),
              LogoRefusal.unrecognised,
            );
            expect(
              await why(Uint8List(5 * 1024 * 1024), 'a.png'),
              LogoRefusal.tooLarge,
            );
            expect(await why(Uint8List(0), 'a.png'), LogoRefusal.unrecognised);
            final good = await service.inspectLogo(
              await drawnPng(40, 40),
              fileName: 'a.png',
            );
            expect(good.kind, LogoKind.png);
            expect(good.refusal, isNull);
            expect(
              await service.inspectLogoBytes(
                craftedPngHeader(8192, 8192),
                fileName: 'big.png',
              ),
              isNull,
            );
          },
        );

        test('agrees with saveLogo on every input above', () async {
          final inputs = <(Uint8List, String)>[
            (await drawnPng(40, 40), 'a.png'),
            (svgBytes(), 'a.svg'),
            (Uint8List.fromList(utf8.encode('hello')), 'a.png'),
            (await drawnPng(8, 8), 'a.svg'),
            (svgBytes(), 'a.png'),
            (Uint8List(0), 'a.png'),
          ];
          for (final (bytes, name) in inputs) {
            final seen = await service.inspectLogoBytes(bytes, fileName: name);
            final saved = await service.saveLogo(
              proj.path,
              bytes,
              fileName: name,
            );
            expect(seen != null, saved, reason: name);
          }
        });
      },
    );

    group('the 4 MB cap', () {
      const cap = 4 * 1024 * 1024;

      test('5 MB: false, for a raster and for an SVG', () async {
        final big = Uint8List(5 * 1024 * 1024);
        expect(
          await service.saveLogo(proj.path, big, fileName: 'x.png'),
          isFalse,
        );
        expect(
          await service.saveLogo(proj.path, big, fileName: 'x.svg'),
          isFalse,
        );
        expect(png(proj.path).existsSync(), isFalse);
        expect(svg(proj.path).existsSync(), isFalse);
        expect(service.load(proj.path)!.logo, isNull);
      });

      test('exactly 4 MB of SVG is accepted, one byte more is not', () async {
        String padded(int length) {
          const head = '<svg>';
          const tail = '</svg>';
          return head + ' ' * (length - head.length - tail.length) + tail;
        }

        expect(
          await service.saveLogo(
            proj.path,
            svgBytes(padded(cap)),
            fileName: 'x.svg',
          ),
          isTrue,
        );
        expect(svg(proj.path).lengthSync(), cap);
        expect(
          await service.saveLogo(
            proj.path,
            svgBytes(padded(cap + 1)),
            fileName: 'y.svg',
          ),
          isFalse,
        );
        expect(svg(proj.path).lengthSync(), cap);
      });

      // A photo-like picture is small as a JPEG and large as a PNG: what is
      // stored must stay under the 4 MB every reader of the logo allows
      // (readProjectBytes), or the icons, the header and «Estrai» lose it.
      test('a noisy 2048 px picture under 4 MB is stored under 4 MB, at a '
          'smaller side, and reads back', () async {
        final bytes = noisyPalettePng(2048);
        expect(bytes.length, lessThan(cap));
        // At 2048 px its PNG would be over the cap.
        expect((await LogoRaster.decode(bytes))!.png.length, greaterThan(cap));

        expect(
          await service.saveLogo(proj.path, bytes, fileName: 'foto.png'),
          isTrue,
        );
        expect(png(proj.path).lengthSync(), lessThanOrEqualTo(cap));
        final logo = service.load(proj.path)!.logo!;
        expect(logo.width, isIn([1536, 1024, 768, 512]));
        expect(logo.height, logo.width);
        expect(
          readProjectBytes(proj.path, '.brainiac/identity/logo.png'),
          isNotNull,
        );
        expect(
          (await service.inspectLogo(bytes, fileName: 'foto.png')).kind,
          LogoKind.png,
        );
      });

      test('a picture whose PNG stays over the cap even at 512 px is refused, '
          'and inspectLogo says why', () async {
        // 512² noise is about 1 MB as a PNG: a cap of 64 KB stands for one
        // no real side can meet.
        final small = ProjectIdentityService(
          clock: () => DateTime.utc(2026, 10, 19),
          maxStoredLogoBytes: 64 * 1024,
        );
        final bytes = noisyPalettePng(1024);
        expect(
          await small.saveLogo(proj.path, bytes, fileName: 'foto.png'),
          isFalse,
        );
        expect(png(proj.path).existsSync(), isFalse);
        expect(small.load(proj.path)!.logo, isNull);
        final seen = await small.inspectLogo(bytes, fileName: 'foto.png');
        expect(seen.kind, isNull);
        expect(seen.refusal, LogoRefusal.tooDetailed);
      });
    });

    group('the two formats coexist', () {
      test('PNG then SVG: both files, both digests, the size kept', () async {
        await service.saveLogo(
          proj.path,
          await drawnPng(40, 20),
          fileName: 'a.png',
        );
        final pngDigest = service.load(proj.path)!.logo!.pngDigest;

        expect(
          await service.saveLogo(proj.path, svgBytes(), fileName: 'b.svg'),
          isTrue,
        );
        expect(png(proj.path).existsSync(), isTrue);
        expect(svg(proj.path).existsSync(), isTrue);
        final logo = service.load(proj.path)!.logo!;
        expect(logo.png, 'identity/logo.png');
        expect(logo.svg, 'identity/logo.svg');
        expect((logo.width, logo.height), (40, 20));
        expect(logo.pngDigest, pngDigest);
        expect(logo.svgDigest, fnv1a(svg(proj.path).readAsBytesSync()));
      });

      test('SVG then PNG: the SVG and its digest survive', () async {
        await service.saveLogo(proj.path, svgBytes(), fileName: 'a.svg');
        final svgDigest = service.load(proj.path)!.logo!.svgDigest;
        final svgBefore = svg(proj.path).readAsBytesSync();

        await service.saveLogo(
          proj.path,
          await drawnPng(40, 20),
          fileName: 'b.png',
        );
        expect(svg(proj.path).readAsBytesSync(), svgBefore);
        final logo = service.load(proj.path)!.logo!;
        expect(logo.svg, 'identity/logo.svg');
        expect(logo.svgDigest, svgDigest);
        expect(logo.png, 'identity/logo.png');
        expect((logo.width, logo.height), (40, 20));
        expect(logo.pngDigest, fnv1a(png(proj.path).readAsBytesSync()));
      });

      test('swapping the PNG changes its digest, not the SVG one', () async {
        await service.saveLogo(proj.path, svgBytes(), fileName: 'a.svg');
        await service.saveLogo(
          proj.path,
          await drawnPng(40, 20),
          fileName: 'a.png',
        );
        final before = service.load(proj.path)!;

        await service.saveLogo(
          proj.path,
          await drawnPng(64, 64, fill: const ui.Color(0xFFFF0000)),
          fileName: 'b.png',
        );
        final after = service.load(proj.path)!;
        expect(after.logo!.pngDigest, isNot(before.logo!.pngDigest));
        expect((after.logo!.width, after.logo!.height), (64, 64));
        expect(after.logo!.svgDigest, before.logo!.svgDigest);
        expect(after.logo!.svg, 'identity/logo.svg');
      });

      test('swapping the SVG changes its digest, not the PNG one', () async {
        await service.saveLogo(
          proj.path,
          await drawnPng(40, 20),
          fileName: 'a.png',
        );
        await service.saveLogo(proj.path, svgBytes(), fileName: 'a.svg');
        final before = service.load(proj.path)!;

        await service.saveLogo(
          proj.path,
          svgBytes('<svg><circle r="4"/></svg>'),
          fileName: 'b.svg',
        );
        final after = service.load(proj.path)!;
        expect(after.logo!.svgDigest, isNot(before.logo!.svgDigest));
        expect(after.logo!.pngDigest, before.logo!.pngDigest);
        expect((after.logo!.width, after.logo!.height), (40, 20));
      });

      test('the icons go stale on a PNG swap and on an SVG swap, '
          'the README and the theme on neither', () async {
        await service.saveLogo(
          proj.path,
          await drawnPng(40, 20),
          fileName: 'a.png',
        );
        await service.saveLogo(proj.path, svgBytes(), fileName: 'a.svg');
        final base = service.load(proj.path)!;

        await service.saveLogo(
          proj.path,
          svgBytes('<svg><circle r="4"/></svg>'),
          fileName: 'b.svg',
        );
        final newSvg = service.load(proj.path)!;
        await service.saveLogo(
          proj.path,
          await drawnPng(40, 20, fill: const ui.Color(0xFFFF0000)),
          fileName: 'b.png',
        );
        final newBoth = service.load(proj.path)!;

        expect(
          newSvg.fingerprintFor('flutter.icons'),
          isNot(base.fingerprintFor('flutter.icons')),
          reason: 'svg swap',
        );
        expect(
          newBoth.fingerprintFor('flutter.icons'),
          isNot(newSvg.fingerprintFor('flutter.icons')),
          reason: 'png swap',
        );
        // The README names the PNG by its path, which stayed.
        expect(newSvg.fingerprintFor('readme'), base.fingerprintFor('readme'));
        expect(newBoth.fingerprintFor('readme'), base.fingerprintFor('readme'));
        expect(
          newBoth.fingerprintFor('flutter.theme'),
          base.fingerprintFor('flutter.theme'),
        );
      });

      test('a refused logo leaves everything already there', () async {
        await service.saveLogo(
          proj.path,
          await drawnPng(40, 20),
          fileName: 'b.png',
        );
        await service.saveLogo(proj.path, svgBytes(), fileName: 'b.svg');
        final before = service.file(proj.path).readAsStringSync();
        expect(
          await service.saveLogo(
            proj.path,
            svgBytes('nope'),
            fileName: 'c.svg',
          ),
          isFalse,
        );
        expect(
          await service.saveLogo(
            proj.path,
            Uint8List.fromList([1, 2, 3]),
            fileName: 'c.png',
          ),
          isFalse,
        );
        expect(png(proj.path).existsSync(), isTrue);
        expect(svg(proj.path).existsSync(), isTrue);
        expect(service.file(proj.path).readAsStringSync(), before);
      });

      test('stray .tmp and .bak files from a crash do not get in the way, '
          'and are gone after', () async {
        service.assetsDir(proj.path).createSync(recursive: true);
        for (final name in [
          'logo.png.tmp',
          'logo.png.bak',
          'logo.svg.tmp',
          'logo.svg.bak',
        ]) {
          File(
            '${proj.path}/.brainiac/identity/$name',
          ).writeAsStringSync('left over');
        }
        expect(
          await service.saveLogo(
            proj.path,
            await drawnPng(40, 20),
            fileName: 'a.png',
          ),
          isTrue,
        );
        final left = [
          for (final e in service.assetsDir(proj.path).listSync())
            e.path.split('/').last,
        ]..sort();
        // Its own format's strays are cleaned, the other's are not its business.
        expect(left, ['logo.png', 'logo.svg.bak', 'logo.svg.tmp']);
      });
    });

    group('without a usable identity', () {
      test('no identity: false and nothing written', () async {
        final bare = Directory.systemTemp.createTempSync('identitybare');
        addTearDown(() => bare.deleteSync(recursive: true));
        expect(
          await service.saveLogo(
            bare.path,
            await drawnPng(8, 8),
            fileName: 'a.png',
          ),
          isFalse,
        );
        expect(
          await service.saveLogo(bare.path, svgBytes(), fileName: 'a.svg'),
          isFalse,
        );
        expect(Directory('${bare.path}/.brainiac').existsSync(), isFalse);
      });

      test('a corrupt identity is not overwritten', () async {
        service.file(proj.path).writeAsStringSync('{ not json');
        expect(
          await service.saveLogo(
            proj.path,
            await drawnPng(8, 8),
            fileName: 'a.png',
          ),
          isFalse,
        );
        expect(service.file(proj.path).readAsStringSync(), '{ not json');
        expect(png(proj.path).existsSync(), isFalse);
      });

      test('a folder that cannot be written: false', () async {
        // `.brainiac/identity` is a file, so the logo has nowhere to go.
        File('${proj.path}/.brainiac/identity').writeAsStringSync('in the way');
        final before = service.file(proj.path).readAsStringSync();
        expect(
          await service.saveLogo(
            proj.path,
            await drawnPng(8, 8),
            fileName: 'a.png',
          ),
          isFalse,
        );
        expect(service.file(proj.path).readAsStringSync(), before);
      });
    });

    group('when identity.json cannot be written', () {
      late File identityFile;

      /// Makes the identity read-only; false (and the test skipped) where
      /// permission bits mean nothing, as for root.
      bool lockIdentity() {
        identityFile = service.file(proj.path);
        Process.runSync('chmod', ['444', identityFile.path]);
        addTearDown(() => Process.runSync('chmod', ['644', identityFile.path]));
        try {
          identityFile.openSync(mode: FileMode.append).closeSync();
        } catch (_) {
          return true;
        }
        markTestSkipped('permission bits are not enforced here (root?)');
        return false;
      }

      test('the previous logo is put back, byte for byte', () async {
        await service.saveLogo(
          proj.path,
          await drawnPng(40, 20),
          fileName: 'a.png',
        );
        final storedBefore = png(proj.path).readAsBytesSync();
        final jsonBefore = service.file(proj.path).readAsStringSync();
        if (!lockIdentity()) return;

        expect(
          await service.saveLogo(
            proj.path,
            await drawnPng(64, 64, fill: const ui.Color(0xFFFF0000)),
            fileName: 'b.png',
          ),
          isFalse,
        );
        expect(png(proj.path).readAsBytesSync(), storedBefore);
        expect(service.file(proj.path).readAsStringSync(), jsonBefore);
        expect(service.assetsDir(proj.path).listSync().map((e) => e.path), [
          '${proj.path}/.brainiac/identity/logo.png',
        ]);
      });

      test(
        'a first logo leaves no file behind, and the other format stays',
        () async {
          await service.saveLogo(proj.path, svgBytes(), fileName: 'a.svg');
          if (!lockIdentity()) return;

          expect(
            await service.saveLogo(
              proj.path,
              await drawnPng(40, 20),
              fileName: 'b.png',
            ),
            isFalse,
          );
          expect(png(proj.path).existsSync(), isFalse);
          expect(svg(proj.path).existsSync(), isTrue);
          expect(service.assetsDir(proj.path).listSync().map((e) => e.path), [
            '${proj.path}/.brainiac/identity/logo.svg',
          ]);
        },
      );

      test(
        'removeLogo keeps the files when it cannot clear the logo',
        () async {
          await service.saveLogo(
            proj.path,
            await drawnPng(40, 20),
            fileName: 'a.png',
          );
          if (!lockIdentity()) return;
          expect(service.removeLogo(proj.path), isFalse);
          expect(png(proj.path).existsSync(), isTrue);
          expect(service.load(proj.path)!.logo, isNotNull);
        },
      );
    });

    test('a swap of the logo shows in the fingerprints that consume it, not in '
        'the README\'s, which names the path only', () async {
      await service.saveLogo(
        proj.path,
        await drawnPng(64, 64),
        fileName: 'a.png',
      );
      final one = service.load(proj.path)!;
      await service.saveLogo(
        proj.path,
        await drawnPng(64, 64, fill: const ui.Color(0xFFFF0000)),
        fileName: 'a.png',
      );
      final two = service.load(proj.path)!;

      // Same path, same size: only the digest tells them apart.
      expect(one.logo!.png, two.logo!.png);
      expect(
        (one.logo!.width, one.logo!.height),
        (two.logo!.width, two.logo!.height),
      );
      expect(
        one.fingerprintFor('flutter.icons'),
        isNot(two.fingerprintFor('flutter.icons')),
      );
      expect(one.fingerprintFor('readme'), two.fingerprintFor('readme'));
      expect(
        one.fingerprintFor('flutter.theme'),
        two.fingerprintFor('flutter.theme'),
      );
    });

    group('removeLogo', () {
      Future<void> bothFormats() async {
        await service.saveLogo(
          proj.path,
          await drawnPng(40, 20),
          fileName: 'a.png',
        );
        await service.saveLogo(proj.path, svgBytes(), fileName: 'a.svg');
      }

      test('deletes the files and clears the logo', () async {
        await service.saveLogo(
          proj.path,
          await drawnPng(40, 20),
          fileName: 'a.png',
        );
        expect(service.removeLogo(proj.path), isTrue);
        expect(png(proj.path).existsSync(), isFalse);
        expect(svg(proj.path).existsSync(), isFalse);
        final id = service.load(proj.path)!;
        expect(id.logo, isNull);
        expect(id.name, example().name);
      });

      test('without a kind it removes both formats', () async {
        await bothFormats();
        expect(service.removeLogo(proj.path), isTrue);
        expect(png(proj.path).existsSync(), isFalse);
        expect(svg(proj.path).existsSync(), isFalse);
        expect(service.load(proj.path)!.logo, isNull);
      });

      test('removes an SVG just the same', () async {
        await service.saveLogo(proj.path, svgBytes(), fileName: 'a.svg');
        expect(service.removeLogo(proj.path), isTrue);
        expect(svg(proj.path).existsSync(), isFalse);
        expect(service.load(proj.path)!.logo, isNull);
      });

      test('the SVG only: the PNG, its size and digest stay', () async {
        await bothFormats();
        final before = service.load(proj.path)!.logo!;
        expect(service.removeLogo(proj.path, kind: LogoKind.svg), isTrue);
        expect(svg(proj.path).existsSync(), isFalse);
        expect(png(proj.path).existsSync(), isTrue);
        final logo = service.load(proj.path)!.logo!;
        expect(logo.svg, isNull);
        expect(logo.svgDigest, isNull);
        expect(logo.png, 'identity/logo.png');
        expect((logo.width, logo.height), (40, 20));
        expect(logo.pngDigest, before.pngDigest);
      });

      test('the PNG only: the SVG stays, the size goes', () async {
        await bothFormats();
        final before = service.load(proj.path)!.logo!;
        expect(service.removeLogo(proj.path, kind: LogoKind.png), isTrue);
        expect(png(proj.path).existsSync(), isFalse);
        expect(svg(proj.path).existsSync(), isTrue);
        final logo = service.load(proj.path)!.logo!;
        expect(logo.png, isNull);
        expect(logo.width, isNull);
        expect(logo.height, isNull);
        expect(logo.pngDigest, isNull);
        expect(logo.svg, 'identity/logo.svg');
        expect(logo.svgDigest, before.svgDigest);
      });

      test(
        'the last format by kind leaves the identity without a logo',
        () async {
          await service.saveLogo(proj.path, svgBytes(), fileName: 'a.svg');
          expect(service.removeLogo(proj.path, kind: LogoKind.svg), isTrue);
          expect(service.load(proj.path)!.logo, isNull);
          expect(service.load(proj.path)!.toJson()['logo'], isNull);
        },
      );

      test('a kind that is not there: true, identity not rewritten', () async {
        await service.saveLogo(proj.path, svgBytes(), fileName: 'a.svg');
        final before = service.file(proj.path).readAsStringSync();
        expect(service.removeLogo(proj.path, kind: LogoKind.png), isTrue);
        expect(service.file(proj.path).readAsStringSync(), before);
        expect(svg(proj.path).existsSync(), isTrue);
      });

      test('is idempotent and does not rewrite an identity without a logo', () {
        final before = service.file(proj.path).readAsStringSync();
        expect(service.removeLogo(proj.path), isTrue);
        expect(service.removeLogo(proj.path), isTrue);
        expect(service.file(proj.path).readAsStringSync(), before);
      });

      test('clears stray files even when the identity is gone', () async {
        service.assetsDir(proj.path).createSync(recursive: true);
        png(proj.path).writeAsBytesSync([1, 2, 3]);
        svg(proj.path).writeAsStringSync('<svg/>');
        service.file(proj.path).deleteSync();
        expect(service.removeLogo(proj.path), isTrue);
        expect(png(proj.path).existsSync(), isFalse);
        expect(svg(proj.path).existsSync(), isFalse);
      });

      test('clears the .tmp and .bak a crash left, per kind', () async {
        File strays(String name) =>
            File('${proj.path}/.brainiac/identity/$name');
        void leaveStrays() {
          service.assetsDir(proj.path).createSync(recursive: true);
          for (final name in [
            'logo.png.tmp',
            'logo.png.bak',
            'logo.svg.tmp',
            'logo.svg.bak',
          ]) {
            strays(name).writeAsStringSync('left over');
          }
        }

        leaveStrays();
        expect(service.removeLogo(proj.path, kind: LogoKind.png), isTrue);
        expect(strays('logo.png.tmp').existsSync(), isFalse);
        expect(strays('logo.png.bak').existsSync(), isFalse);
        expect(strays('logo.svg.tmp').existsSync(), isTrue);
        expect(strays('logo.svg.bak').existsSync(), isTrue);

        expect(service.removeLogo(proj.path), isTrue);
        expect(service.assetsDir(proj.path).listSync(), isEmpty);
      });

      test('a corrupt identity is left alone: false, files kept', () {
        service.assetsDir(proj.path).createSync(recursive: true);
        png(proj.path).writeAsBytesSync([1, 2, 3]);
        service.file(proj.path).writeAsStringSync('{ not json');
        expect(service.removeLogo(proj.path), isFalse);
        expect(service.removeLogo(proj.path, kind: LogoKind.png), isFalse);
        expect(service.file(proj.path).readAsStringSync(), '{ not json');
        expect(png(proj.path).existsSync(), isTrue);
      });

      test('a project that never had anything: true', () {
        final bare = Directory.systemTemp.createTempSync('identitybare');
        addTearDown(() => bare.deleteSync(recursive: true));
        expect(service.removeLogo(bare.path), isTrue);
        expect(Directory('${bare.path}/.brainiac').existsSync(), isFalse);
      });
    });
  });

  // A project can carry symbolic links (git keeps them): the identity store
  // never reads, writes or deletes through one, as the Kit's writer does not.
  group('ProjectIdentityStore and symbolic links', () {
    late Directory root;
    late Directory proj;
    late Directory outside;
    late ProjectIdentityService service;

    setUp(() {
      root = Directory.systemTemp.createTempSync('identitylinks');
      proj = Directory('${root.path}/proj')..createSync();
      outside = Directory('${root.path}/outside')..createSync();
      service = ProjectIdentityService(clock: () => DateTime.utc(2026, 10, 19));
    });
    tearDown(() => root.deleteSync(recursive: true));

    File victim(String name, [String text = 'victim']) =>
        File('${outside.path}/$name')..writeAsStringSync(text);

    test('identity.json linked to a file outside: unreadable, never '
        'written', () {
      final target = victim('bashrc', 'export PATH=/usr/bin\n');
      Directory('${proj.path}/.brainiac').createSync();
      Link('${proj.path}/.brainiac/identity.json').createSync(target.path);

      expect(service.load(proj.path), isNull);
      expect(service.isCorrupt(proj.path), isTrue);
      expect(service.corruptReason(proj.path), 'collegamento simbolico');
      expect(service.identityBlock(proj.path), '');
      expect(service.save(proj.path, example()), isFalse);
      expect(target.readAsStringSync(), 'export PATH=/usr/bin\n');
    });

    test('a link to a valid identity elsewhere is not read either', () {
      final elsewhere = Directory('${outside.path}/other')..createSync();
      expect(service.save(elsewhere.path, example()), isTrue);
      Directory('${proj.path}/.brainiac').createSync();
      Link(
        '${proj.path}/.brainiac/identity.json',
      ).createSync('${elsewhere.path}/.brainiac/identity.json');

      expect(service.load(proj.path), isNull);
      expect(service.corruptReason(proj.path), 'collegamento simbolico');
    });

    test('.brainiac linked to a folder outside: nothing written there', () {
      Link('${proj.path}/.brainiac').createSync(outside.path);
      expect(service.save(proj.path, example()), isFalse);
      expect(File('${outside.path}/identity.json').existsSync(), isFalse);
      // Something is in the way of identity.json, and the panel says what.
      expect(service.corruptReason(proj.path), 'collegamento simbolico');
    });

    test('a plain corrupt file says why too', () {
      Directory('${proj.path}/.brainiac').createSync();
      File('${proj.path}/.brainiac/identity.json').writeAsStringSync('{');
      expect(service.isCorrupt(proj.path), isTrue);
      expect(service.corruptReason(proj.path), isNot('collegamento simbolico'));
      expect(service.corruptReason(proj.path), isNotNull);
    });

    test('no file, no reason', () {
      expect(service.corruptReason(proj.path), isNull);
    });

    test('identity/ linked outside: saveLogo replaces nothing there', () async {
      expect(service.save(proj.path, example().copyWith(logo: null)), isTrue);
      final before = service.file(proj.path).readAsStringSync();
      final theirs = File('${outside.path}/logo.png')
        ..writeAsBytesSync([1, 2, 3]);
      Link('${proj.path}/.brainiac/identity').createSync(outside.path);

      expect(
        await service.saveLogo(
          proj.path,
          await drawnPng(64, 64),
          fileName: 'logo.png',
        ),
        isFalse,
      );
      expect(theirs.readAsBytesSync(), [1, 2, 3]);
      expect(outside.listSync().map((e) => e.path), [theirs.path]);
      expect(service.file(proj.path).readAsStringSync(), before);
    });

    test('identity/ linked outside: removeLogo deletes nothing and leaves '
        'identity.json alone', () {
      final theirs = File('${outside.path}/logo.png')
        ..writeAsBytesSync([1, 2, 3]);
      expect(
        service.save(
          proj.path,
          example().copyWith(
            logo: const IdentityLogo(
              png: 'identity/logo.png',
              width: 1,
              height: 1,
            ),
          ),
        ),
        isTrue,
      );
      final before = service.file(proj.path).readAsStringSync();
      Link('${proj.path}/.brainiac/identity').createSync(outside.path);

      expect(service.removeLogo(proj.path), isFalse);
      expect(service.removeLogo(proj.path, kind: LogoKind.png), isFalse);
      expect(theirs.existsSync(), isTrue);
      expect(service.file(proj.path).readAsStringSync(), before);
    });

    test('a logo file that is itself a link is not replaced', () async {
      expect(service.save(proj.path, example().copyWith(logo: null)), isTrue);
      final theirs = File('${outside.path}/mine.png')..writeAsBytesSync([9, 9]);
      Directory('${proj.path}/.brainiac/identity').createSync();
      Link('${proj.path}/.brainiac/identity/logo.png').createSync(theirs.path);

      expect(
        await service.saveLogo(
          proj.path,
          await drawnPng(32, 32),
          fileName: 'x.png',
        ),
        isFalse,
      );
      expect(theirs.readAsBytesSync(), [9, 9]);
    });
  });
}
