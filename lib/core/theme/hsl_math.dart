import 'dart:math' as math;

/// HSL conversion on plain `0xRRGGBB` integers, with no `dart:ui` and no
/// Flutter. It is Flutter's `HSLColor` arithmetic written out, because the
/// identity's default palette (`ProjectIdentity.defaults`) is derived from the
/// primary in HSL where Flutter does not exist (the MCP server). A test checks
/// it against `HSLColor` over a sweep of colours; the two must agree.

/// A colour in hue / saturation / lightness: hue 0–360, the others 0–1.
typedef Hsl = ({double hue, double saturation, double lightness});

/// [rgb] (`0xRRGGBB`, anything above the low 24 bits ignored) in HSL.
Hsl rgbToHsl(int rgb) {
  final red = ((rgb >> 16) & 0xFF) / 0xFF;
  final green = ((rgb >> 8) & 0xFF) / 0xFF;
  final blue = (rgb & 0xFF) / 0xFF;

  final max = math.max(red, math.max(green, blue));
  final min = math.min(red, math.min(green, blue));
  final delta = max - min;

  final lightness = (max + min) / 2.0;
  // Saturation can exceed 1.0 with rounding errors, so clamp it.
  final saturation = min == max
      ? 0.0
      : (delta / (1.0 - (2.0 * lightness - 1.0).abs())).clamp(0.0, 1.0);
  return (
    hue: _hue(red, green, blue, max, delta),
    saturation: saturation.toDouble(),
    lightness: lightness,
  );
}

double _hue(double red, double green, double blue, double max, double delta) {
  var hue = 0.0;
  if (max == 0.0) {
    hue = 0.0;
  } else if (max == red) {
    hue = 60.0 * (((green - blue) / delta) % 6);
  } else if (max == green) {
    hue = 60.0 * (((blue - red) / delta) + 2);
  } else if (max == blue) {
    hue = 60.0 * (((red - green) / delta) + 4);
  }
  // red == green == blue: no hue.
  return hue.isNaN ? 0.0 : hue;
}

/// The `0xRRGGBB` colour with [hue] (0–360), [saturation] and [lightness]
/// (0–1).
int hslToRgb(double hue, double saturation, double lightness) {
  final chroma = (1.0 - (2.0 * lightness - 1.0).abs()) * saturation;
  final secondary = chroma * (1.0 - (((hue / 60.0) % 2.0) - 1.0).abs());
  final match = lightness - chroma / 2.0;

  final (double red, double green, double blue) = switch (hue) {
    < 60.0 => (chroma, secondary, 0.0),
    < 120.0 => (secondary, chroma, 0.0),
    < 180.0 => (0.0, chroma, secondary),
    < 240.0 => (0.0, secondary, chroma),
    < 300.0 => (secondary, 0.0, chroma),
    _ => (chroma, 0.0, secondary),
  };
  int channel(double v) => ((v + match) * 0xFF).round() & 0xFF;
  return (channel(red) << 16) | (channel(green) << 8) | channel(blue);
}
