import 'dart:ui' show Color;

import 'contrast_math.dart';

/// WCAG 2.1 colour contrast: relative luminance, the contrast ratio between
/// two colours, the conformance level a ratio reaches, and which of white or
/// black to put on a given background.
///
/// Pure arithmetic on opaque colours (alpha is ignored). The Kit never stores
/// these numbers — they are computed wherever they are shown, so they cannot
/// go stale against the colour they describe. The arithmetic itself is in
/// `contrast_math.dart`, on integers, for code that has no `dart:ui`; this
/// file is its `Color` face.

/// Contrast at which text meets WCAG AA (normal size).
const double wcagAaRatio = 4.5;

/// Contrast at which text meets WCAG AAA (normal size).
const double wcagAaaRatio = 7.0;

const Color _white = Color(0xFFFFFFFF);
const Color _black = Color(0xFF000000);

/// Relative luminance of [c], from 0 (black) to 1 (white), as WCAG 2.1
/// defines it.
double relativeLuminance(Color c) => relativeLuminanceRgb(c.toARGB32());

/// Contrast ratio between [a] and [b], from 1 (identical) to 21 (black on
/// white). Symmetric.
double contrastRatio(Color a, Color b) =>
    contrastRatioRgb(a.toARGB32(), b.toARGB32());

enum WcagLevel { fail, aa, aaa }

/// The WCAG level a contrast [ratio] reaches for normal-size text.
WcagLevel wcagLevel(double ratio) {
  if (ratio >= wcagAaaRatio) return WcagLevel.aaa;
  if (ratio >= wcagAaRatio) return WcagLevel.aa;
  return WcagLevel.fail;
}

/// White or black — the colour to put on [background].
///
/// White is the convention on brand colours, so it is preferred for as long
/// as it still reads at 3:1; past that, black. This is deliberately not
/// "whichever has the higher ratio": the indigo `#6366F1` gives white 4.47:1
/// and black 4.70:1, and every design system would still put white on it.
/// The contrast badge next to the colour shows the real number either way.
Color onColor(Color background) =>
    prefersWhiteOnRgb(background.toARGB32()) ? _white : _black;
