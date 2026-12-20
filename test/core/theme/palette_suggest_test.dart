import 'dart:typed_data';

import 'package:brainiac_plus/core/theme/palette_suggest.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

BrandColor hex(String s) => BrandColor.tryParse(s)!;

double _hue(BrandColor c) => HSLColor.fromColor(c.color).hue;
double _light(BrandColor c) => HSLColor.fromColor(c.color).lightness;
double _sat(BrandColor c) => HSLColor.fromColor(c.color).saturation;

/// Hue distance on the circle.
double _hueGap(double a, double b) {
  final d = (a - b).abs() % 360;
  return d > 180 ? 360 - d : d;
}

/// A w×h RGBA buffer, [pixels] given as (r, g, b, a) in row-major order.
Uint8List _rgba(List<(int, int, int, int)> pixels) {
  final out = Uint8List(pixels.length * 4);
  for (var i = 0; i < pixels.length; i++) {
    final (r, g, b, a) = pixels[i];
    out[i * 4] = r;
    out[i * 4 + 1] = g;
    out[i * 4 + 2] = b;
    out[i * 4 + 3] = a;
  }
  return out;
}

void main() {
  group('suggestFromPrimary', () {
    final base = ProjectIdentity.defaults(name: 'Gym', primary: hex('#6366F1'))
        .copyWith(
          tagline: 'Iscritti',
          fonts: const IdentityFonts(display: 'Inter'),
          schemes: ColorSchemes.light,
          applied: const {'readme': 'abc'},
        );

    test('light surfaces sit at L98 / L95 and the text at L10', () {
      final s = suggestFromPrimary(base);
      expect(_light(s.background.light), closeTo(0.98, 0.01));
      expect(_light(s.surface.light), closeTo(0.95, 0.01));
      expect(_light(s.text.light), closeTo(0.10, 0.01));
    });

    test('dark surfaces sit at L10 / L15 and the text at L96', () {
      final s = suggestFromPrimary(base);
      expect(_light(s.background.dark), closeTo(0.10, 0.01));
      expect(_light(s.surface.dark), closeTo(0.15, 0.01));
      expect(_light(s.text.dark), closeTo(0.96, 0.01));
    });

    test('neutrals lean towards the primary hue, softly', () {
      final s = suggestFromPrimary(base);
      expect(_hueGap(_hue(s.background.dark), _hue(base.primary)), lessThan(8));
      expect(_sat(s.background.dark), lessThanOrEqualTo(0.30));
    });

    test('secondary is hue+30 and accent hue+180, S and L of the primary', () {
      final s = suggestFromPrimary(base);
      final p = HSLColor.fromColor(base.primary.color);
      expect(_hueGap(_hue(s.secondary!), p.hue + 30), lessThan(2));
      expect(_hueGap(_hue(s.accent!), p.hue + 180), lessThan(2));
      expect(_sat(s.secondary!), closeTo(p.saturation, 0.02));
      expect(_light(s.accent!), closeTo(p.lightness, 0.02));
    });

    test('the hue wraps around 360', () {
      final s = suggestFromPrimary(
        ProjectIdentity.defaults(name: 'Red', primary: hex('#F43F5E')),
      );
      final p = HSLColor.fromColor(hex('#F43F5E').color).hue;
      expect(p, greaterThan(330));
      expect(_hueGap(_hue(s.secondary!), (p + 30) % 360), lessThan(2));
    });

    test('a grey primary gives grey neutrals', () {
      final s = suggestFromPrimary(
        ProjectIdentity.defaults(name: 'Grey', primary: hex('#808080')),
      );
      expect(_sat(s.background.dark), lessThan(0.02));
      expect(s.secondary!.hex, '#808080');
    });

    test('keeps everything that is not a colour suggestion', () {
      final s = suggestFromPrimary(base);
      expect(s.primary, base.primary);
      expect(s.name, 'Gym');
      expect(s.tagline, 'Iscritti');
      expect(s.fonts.display, 'Inter');
      expect(s.schemes, ColorSchemes.light);
      expect(s.applied, {'readme': 'abc'});
    });

    test('replaces colours already chosen: it is what the button is for', () {
      final custom = base.copyWith(secondary: hex('#123456'));
      expect(suggestFromPrimary(custom).secondary, isNot(hex('#123456')));
    });
  });

  // The defaults of a new identity and the button's rule are one palette:
  // suggesting over the defaults changes none of the five colours.
  test('defaults already hold the suggested palette', () {
    for (final primary in ['#6366F1', '#F43F5E', '#808080', '#000000']) {
      final fresh = ProjectIdentity.defaults(
        name: 'Gym',
        primary: hex(primary),
      );
      final again = suggestFromPrimary(fresh);
      expect(again.secondary, fresh.secondary, reason: primary);
      expect(again.accent, fresh.accent, reason: primary);
      expect(again.background.light, fresh.background.light, reason: primary);
      expect(again.background.dark, fresh.background.dark, reason: primary);
      expect(again.surface.light, fresh.surface.light, reason: primary);
      expect(again.surface.dark, fresh.surface.dark, reason: primary);
      expect(again.text.light, fresh.text.light, reason: primary);
      expect(again.text.dark, fresh.text.dark, reason: primary);
    }
  });

  group('dominantColors', () {
    const red = (255, 0, 0, 255);
    const clear = (0, 0, 0, 0);

    test('12 red pixels and 4 transparent ones give just red', () {
      final rgba = _rgba([...List.filled(12, red), ...List.filled(4, clear)]);
      expect(dominantColors(rgba, 4, 4).map((c) => c.hex), ['#FF0000']);
    });

    test('most frequent first, limited to top', () {
      final rgba = _rgba([
        ...List.filled(8, red),
        ...List.filled(5, (0, 0, 255, 255)),
        ...List.filled(3, (0, 255, 0, 255)),
        ...List.filled(1, (255, 255, 0, 255)),
      ]);
      expect(dominantColors(rgba, 17, 1).map((c) => c.hex), [
        '#FF0000',
        '#0000FF',
        '#00FF00',
      ]);
      expect(dominantColors(rgba, 17, 1, top: 2).map((c) => c.hex), [
        '#FF0000',
        '#0000FF',
      ]);
    });

    test('alpha 128 counts, 127 does not', () {
      final rgba = _rgba([
        ...List.filled(3, (255, 0, 0, 127)),
        ...List.filled(1, (0, 0, 255, 128)),
      ]);
      expect(dominantColors(rgba, 4, 1).map((c) => c.hex), ['#0000FF']);
    });

    test('close shades share a bucket and report their average', () {
      final rgba = _rgba([
        (200, 16, 16, 255),
        (202, 18, 18, 255),
        (204, 20, 20, 255),
      ]);
      final out = dominantColors(rgba, 3, 1);
      expect(out, hasLength(1));
      expect(out.single.hex, '#CA1212');
    });

    test('ties are broken the same way every time', () {
      final rgba = _rgba([(0, 0, 255, 255), (255, 0, 0, 255)]);
      final first = dominantColors(rgba, 2, 1).map((c) => c.hex).toList();
      expect(first, ['#0000FF', '#FF0000']);
      expect(dominantColors(rgba, 2, 1).map((c) => c.hex), first);
    });

    test('nothing opaque, nothing to say', () {
      expect(dominantColors(_rgba(List.filled(4, clear)), 2, 2), isEmpty);
      expect(dominantColors(Uint8List(0), 0, 0), isEmpty);
    });

    test('a buffer shorter than width*height*4 is read as far as it goes', () {
      final rgba = _rgba(List.filled(2, red));
      expect(dominantColors(rgba, 10, 10).map((c) => c.hex), ['#FF0000']);
    });
  });
}
