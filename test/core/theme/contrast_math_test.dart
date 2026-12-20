import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/core/theme/contrast_math.dart';
import 'package:flutter/painting.dart' show Color;
import 'package:flutter_test/flutter_test.dart';

/// The same arithmetic as `contrast.dart`, on plain `0xRRGGBB` integers: what
/// the MCP server (no `dart:ui`) uses to say which of white or black goes on
/// the brand colour. The `Color` API delegates here, so the two cannot drift.
void main() {
  group('on 0xRRGGBB integers', () {
    test('white is 1 and black is 0', () {
      expect(relativeLuminanceRgb(0xFFFFFF), closeTo(1.0, 1e-9));
      expect(relativeLuminanceRgb(0x000000), closeTo(0.0, 1e-9));
    });

    test('white on black is 21:1, in either order', () {
      expect(contrastRatioRgb(0xFFFFFF, 0x000000), closeTo(21.0, 0.01));
      expect(contrastRatioRgb(0x000000, 0xFFFFFF), closeTo(21.0, 0.01));
    });

    test('ignores an alpha byte above the colour', () {
      expect(relativeLuminanceRgb(0xFF6366F1), relativeLuminanceRgb(0x6366F1));
    });

    test('white goes on the indigo, black on yellow and on near-white', () {
      expect(prefersWhiteOnRgb(0x6366F1), isTrue);
      expect(prefersWhiteOnRgb(0xFFFF00), isFalse);
      expect(prefersWhiteOnRgb(0xF4F4F5), isFalse);
      expect(prefersWhiteOnRgb(0x000000), isTrue);
    });
  });

  test('the Color API gives the same answers as the integer one', () {
    var checked = 0;
    for (var r = 0; r < 256; r += 51) {
      for (var g = 0; g < 256; g += 51) {
        for (var b = 0; b < 256; b += 51) {
          final rgb = (r << 16) | (g << 8) | b;
          final color = Color(0xFF000000 | rgb);
          expect(relativeLuminance(color), relativeLuminanceRgb(rgb));
          expect(
            contrastRatio(color, const Color(0xFFFFFFFF)),
            contrastRatioRgb(rgb, 0xFFFFFF),
          );
          expect(
            onColor(color) == const Color(0xFFFFFFFF),
            prefersWhiteOnRgb(rgb),
            reason: rgb.toRadixString(16),
          );
          checked++;
        }
      }
    }
    expect(checked, 216);
  });
}
