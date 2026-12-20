import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const white = Color(0xFFFFFFFF);
  const black = Color(0xFF000000);
  const indigo = Color(0xFF6366F1);
  const yellow = Color(0xFFFFFF00);

  group('relativeLuminance', () {
    test('white is 1 and black is 0', () {
      expect(relativeLuminance(white), closeTo(1.0, 1e-9));
      expect(relativeLuminance(black), closeTo(0.0, 1e-9));
    });

    test('follows the WCAG 2.1 weights (green carries the most light)', () {
      expect(relativeLuminance(const Color(0xFFFF0000)), closeTo(0.2126, 1e-4));
      expect(relativeLuminance(const Color(0xFF00FF00)), closeTo(0.7152, 1e-4));
      expect(relativeLuminance(const Color(0xFF0000FF)), closeTo(0.0722, 1e-4));
    });
  });

  group('contrastRatio', () {
    test('white on black is 21:1, in either order', () {
      expect(contrastRatio(white, black), closeTo(21.0, 0.01));
      expect(contrastRatio(black, white), closeTo(21.0, 0.01));
    });

    test('a colour against itself is 1:1', () {
      expect(contrastRatio(indigo, indigo), closeTo(1.0, 1e-9));
    });

    test('white on the indigo brand colour is 4.47:1', () {
      expect(contrastRatio(white, indigo), closeTo(4.47, 0.01));
    });
  });

  group('wcagLevel', () {
    test('AA starts at 4.5 and AAA at 7', () {
      expect(wcagLevel(4.5), WcagLevel.aa);
      expect(wcagLevel(6.99), WcagLevel.aa);
      expect(wcagLevel(7.0), WcagLevel.aaa);
      expect(wcagLevel(21.0), WcagLevel.aaa);
    });

    test('anything below 4.5 fails', () {
      expect(wcagLevel(4.49), WcagLevel.fail);
      expect(wcagLevel(1.0), WcagLevel.fail);
    });
  });

  group('onColor', () {
    test('white on the indigo brand colour, black on yellow', () {
      expect(onColor(indigo), white);
      expect(onColor(yellow), black);
    });

    test('the extremes', () {
      expect(onColor(black), white);
      expect(onColor(white), black);
    });

    test('prefers white while it still reads at 3:1, black beyond that', () {
      // Indigo: white 4.47 vs black 4.70 — black is "better" on paper but
      // white is the convention and still above the 3:1 UI floor.
      expect(contrastRatio(white, indigo), greaterThan(3.0));
      // Green 500: white only 2.28:1, black 9.2:1.
      expect(onColor(const Color(0xFF22C55E)), black);
      // Orange 500: white 2.8:1 — below the floor, so black.
      expect(onColor(const Color(0xFFF97316)), black);
      // Red 500: white 3.76:1 — above it.
      expect(onColor(const Color(0xFFEF4444)), white);
    });
  });
}
