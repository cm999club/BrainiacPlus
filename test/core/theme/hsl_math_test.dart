import 'dart:math' as math;

import 'package:brainiac_plus/core/theme/hsl_math.dart';
import 'package:flutter/painting.dart' show Color, HSLColor;
import 'package:flutter_test/flutter_test.dart';

/// The Kit derives a whole palette from the primary in HSL, and
/// `ProjectIdentity.defaults` does it where `dart:ui` does not exist (the MCP
/// server). `hsl_math.dart` is that arithmetic written out; Flutter's
/// `HSLColor` is the reference, and the two must agree on every colour.
void main() {
  Color flutterColor(int rgb) => Color(0xFF000000 | rgb);

  test('rgbToHsl agrees with HSLColor.fromColor on a sweep of colours', () {
    final random = math.Random(7);
    final colours = <int>[
      0x000000,
      0xFFFFFF,
      0x808080,
      0xFF0000,
      0x00FF00,
      0x0000FF,
      0xFFFF00,
      0x00FFFF,
      0xFF00FF,
      0x6366F1,
      0xFB923C,
      0x1E1B4B,
      0x010203,
      for (var i = 0; i < 3000; i++) random.nextInt(0x1000000),
    ];
    for (final rgb in colours) {
      final mine = rgbToHsl(rgb);
      final theirs = HSLColor.fromColor(flutterColor(rgb));
      final reason = '#${rgb.toRadixString(16).padLeft(6, '0')}';
      expect(mine.hue, closeTo(theirs.hue, 1e-9), reason: reason);
      expect(
        mine.saturation,
        closeTo(theirs.saturation, 1e-12),
        reason: reason,
      );
      expect(mine.lightness, closeTo(theirs.lightness, 1e-12), reason: reason);
    }
  });

  test('hslToRgb agrees with HSLColor.toColor, sector edges included', () {
    var checked = 0;
    final hues = <double>[
      for (var h = 0; h < 360; h += 7) h.toDouble(),
      0,
      59.999,
      60,
      119.999,
      120,
      179.999,
      180,
      239.999,
      240,
      299.999,
      300,
      359.999,
      17.3,
      211.9,
    ];
    for (final h in hues) {
      for (final s in const [0.0, 0.05, 0.25, 0.5, 0.87, 1.0]) {
        for (final l in const [0.0, 0.1, 0.15, 0.5, 0.96, 0.98, 1.0]) {
          final expected =
              HSLColor.fromAHSL(1, h, s, l).toColor().toARGB32() & 0xFFFFFF;
          expect(hslToRgb(h, s, l), expected, reason: 'h=$h s=$s l=$l');
          checked++;
        }
      }
    }
    expect(checked, greaterThan(1500));
  });

  test('a round trip stays within one step per channel', () {
    for (final rgb in const [0x6366F1, 0xFB923C, 0x1E1B4B, 0x10B981]) {
      final hsl = rgbToHsl(rgb);
      final back = hslToRgb(hsl.hue, hsl.saturation, hsl.lightness);
      for (final shift in const [16, 8, 0]) {
        expect(
          ((back >> shift) & 0xFF) - ((rgb >> shift) & 0xFF),
          inInclusiveRange(-1, 1),
        );
      }
    }
  });
}
