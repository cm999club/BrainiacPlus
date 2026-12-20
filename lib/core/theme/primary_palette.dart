import 'dart:math' as math;

import 'hsl_math.dart';

/// Neutrals (backgrounds, surfaces, text) take the primary's hue and a
/// saturation of `min(S, this)`: an absolute ceiling on HSL saturation, not a
/// fraction of the primary's own, so a tint and not a second brand colour.
const double _neutralSaturationCap = 0.25;

/// The colours «Suggerisci dal primario» derives, as `0xRRGGBB`.
typedef DerivedPalette = ({
  int secondary,
  int accent,
  int backgroundLight,
  int backgroundDark,
  int surfaceLight,
  int surfaceDark,
  int textLight,
  int textDark,
});

/// The palette rule on plain integers, with no model and no `dart:ui`: the
/// identity model uses it for its defaults and `suggestFromPrimary` for the
/// button, so the two can never disagree and neither has to import the other.
///
/// HSL, from the primary's hue H, saturation S and lightness L:
///  - light: background L98, surface L95, text L10;
///  - dark: background L10, surface L15, text L96
///    (neutrals at H, S capped at [_neutralSaturationCap]);
///  - secondary: H+30, accent: H+180, both with the primary's S and L.
DerivedPalette derivePrimaryPalette(int primaryRgb) {
  final p = rgbToHsl(primaryRgb);
  final neutralSaturation = math.min(p.saturation, _neutralSaturationCap);

  int neutral(double lightness) =>
      hslToRgb(p.hue, neutralSaturation, lightness);
  int rotated(double degrees) =>
      hslToRgb((p.hue + degrees) % 360, p.saturation, p.lightness);

  return (
    secondary: rotated(30),
    accent: rotated(180),
    backgroundLight: neutral(0.98),
    backgroundDark: neutral(0.10),
    surfaceLight: neutral(0.95),
    surfaceDark: neutral(0.15),
    textLight: neutral(0.10),
    textDark: neutral(0.96),
  );
}
