import 'dart:math' as math;

/// WCAG 2.1 contrast arithmetic on plain `0xRRGGBB` integers, with no
/// `dart:ui` and no Flutter: the part of `contrast.dart` that runs in the MCP
/// server too, which composes the same identity block as the app (it has to
/// say whether white or black goes on the brand colour). `contrast.dart` keeps
/// the `Color` API and delegates here, so there is one arithmetic.
///
/// Opaque colours only: anything above the low 24 bits is ignored.

/// Below this, white text on a background stops being a reasonable default:
/// 3:1 is WCAG's floor for large text and for interface components.
const double minWhiteOnColorRatio = 3.0;

double _linear(int channel) {
  final c = channel / 255;
  return c <= 0.03928
      ? c / 12.92
      : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
}

/// Relative luminance of [rgb], from 0 (black) to 1 (white), as WCAG 2.1
/// defines it.
double relativeLuminanceRgb(int rgb) {
  final r = _linear((rgb >> 16) & 0xFF);
  final g = _linear((rgb >> 8) & 0xFF);
  final b = _linear(rgb & 0xFF);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

/// Contrast ratio between [a] and [b], from 1 (identical) to 21 (black on
/// white). Symmetric.
double contrastRatioRgb(int a, int b) {
  final la = relativeLuminanceRgb(a);
  final lb = relativeLuminanceRgb(b);
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

/// Whether white (and not black) is the colour to put on [background].
///
/// White is the convention on brand colours, so it is preferred for as long
/// as it still reads at 3:1; past that, black. This is deliberately not
/// "whichever has the higher ratio": the indigo `#6366F1` gives white 4.47:1
/// and black 4.70:1, and every design system would still put white on it.
bool prefersWhiteOnRgb(int background) =>
    contrastRatioRgb(0xFFFFFF, background) >= minWhiteOnColorRatio;
