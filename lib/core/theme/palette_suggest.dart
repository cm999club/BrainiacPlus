import 'dart:math' as math;
import 'dart:typed_data';

import '../../features/ai_assistant/services/project_identity_model.dart';
import 'primary_palette.dart';

/// «Suggerisci dal primario»: the five colours the user did not have to
/// choose, derived from `base.primary` by [derivePrimaryPalette]. Everything
/// that is not a colour (name, tagline, logo, fonts, schemes, ledger) is kept;
/// secondary, accent and the three pairs are replaced — it is what the button
/// is for.
ProjectIdentity suggestFromPrimary(ProjectIdentity base) {
  final p = derivePrimaryPalette(base.primary.rgb);
  return base.copyWith(
    secondary: BrandColor.fromRgb(p.secondary),
    accent: BrandColor.fromRgb(p.accent),
    background: SchemePair(
      light: BrandColor.fromRgb(p.backgroundLight),
      dark: BrandColor.fromRgb(p.backgroundDark),
    ),
    surface: SchemePair(
      light: BrandColor.fromRgb(p.surfaceLight),
      dark: BrandColor.fromRgb(p.surfaceDark),
    ),
    text: SchemePair(
      light: BrandColor.fromRgb(p.textLight),
      dark: BrandColor.fromRgb(p.textDark),
    ),
  );
}

/// «Estrai dal logo»: the [top] most frequent colours of an RGBA image,
/// most frequent first.
///
/// [rgba] must have **straight** (not premultiplied) alpha, as
/// `ImageByteFormat.rawStraightRgba` gives: with premultiplied bytes a faint
/// pixel's colour is darkened by its own transparency and lands in the wrong
/// bucket.
///
/// Pixels with alpha below 128 are ignored. The rest are bucketed by their
/// top 4 bits per channel (4096 buckets), and each bucket reports the
/// average of the pixels in it, so a solid red logo answers `#FF0000`, not
/// the bucket's centre. Equal counts are ordered by bucket, so the answer
/// never depends on hash order. A buffer shorter than
/// `width * height * 4` is read as far as it goes.
List<BrandColor> dominantColors(
  Uint8List rgba,
  int width,
  int height, {
  int top = 3,
}) {
  if (width <= 0 || height <= 0 || top <= 0) return const [];
  final pixels = math.min(width * height, rgba.length ~/ 4);

  final buckets = <int, _Bucket>{};
  for (var i = 0; i < pixels; i++) {
    final at = i * 4;
    if (rgba[at + 3] < 128) continue;
    final r = rgba[at];
    final g = rgba[at + 1];
    final b = rgba[at + 2];
    final key = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4);
    (buckets[key] ??= _Bucket()).add(r, g, b);
  }

  final keys = buckets.keys.toList()
    ..sort((a, b) {
      final byCount = buckets[b]!.count.compareTo(buckets[a]!.count);
      return byCount != 0 ? byCount : a.compareTo(b);
    });

  return [for (final key in keys.take(top)) buckets[key]!.average()];
}

class _Bucket {
  int count = 0;
  int r = 0;
  int g = 0;
  int b = 0;

  void add(int red, int green, int blue) {
    count++;
    r += red;
    g += green;
    b += blue;
  }

  BrandColor average() {
    String h(int sum) =>
        (sum / count).round().toRadixString(16).toUpperCase().padLeft(2, '0');
    return BrandColor('#${h(r)}${h(g)}${h(b)}');
  }
}
