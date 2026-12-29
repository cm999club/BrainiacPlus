import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../services/service_logo.dart';
import 'logo_tile.dart';

/// One or more services' logos ([ServiceLogo]) shown as one mark of
/// [size]: Personalizzato's Claude, ChatGPT and Google, or a single
/// service. [gap] is the space after the mark.
///
/// Every logo is a whole tile ([LogoTile]); each starts 62 % of a tile
/// after the one before ([stepOf]), so neighbours overlap by 38 %. The
/// middle one (ChatGPT, in Personalizzato's order) is drawn whole, on top:
/// its knot has no part that survives a cut, while Claude's spark and
/// Google's G still read with their inner edge covered (review,
/// 2026-11-20: with the first on top, 41 % of the knot was gone at 24 px).
/// Every other tile is cut around its neighbour toward the middle by a
/// transparent band ([cutOf]), so the surface under the mark shows through
/// in both themes, where a coloured ring would draw an outline on any
/// surface but its own. Readable from 20 px: below that, the knot becomes a
/// smudge.
///
/// Decorative for screen readers: the engine's name is always in the text
/// next to it.
class ServiceMark extends StatelessWidget {
  const ServiceMark({
    super.key,
    required this.logos,
    this.size = 16,
    this.gap = 0,
    this.stagger = 0,
  });

  final List<ServiceLogo> logos;
  final double size;
  final double gap;

  /// How much lower the logo on top sits than its neighbours, in [size]s:
  /// 0 keeps them on one line, for a line of text; a card's title and its
  /// watermark stagger them (the user's request of 2026-12-29).
  final double stagger;

  /// How far each logo starts after the one before.
  static double stepOf(double size) => size * 0.62;

  /// The transparent band around the tile above: 6 % of [size], between 1
  /// and 2.5 px.
  static double cutOf(double size) => math.min(2.5, math.max(1.0, size * 0.06));

  /// The width of [count] logos of [size], without the gap.
  static double widthOf(int count, double size) =>
      count <= 0 ? 0 : size + (count - 1) * stepOf(size);

  /// The height of [count] logos of [size]: one alone is never staggered.
  static double heightOf(int count, double size, {double stagger = 0}) =>
      count <= 1 ? size : size * (1 + stagger);

  @override
  Widget build(BuildContext context) {
    final n = logos.length;
    if (n == 0) return const SizedBox.shrink();
    final step = stepOf(size);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final top = n ~/ 2;
    final drop = n > 1 ? size * stagger : 0.0;

    Widget tile(int i) {
      final logo = logos[i];
      final drawn = LogoTile(asset: logo.asset, label: logo.label, size: size);
      if (i == top) return drawn;
      // The tile above is the neighbour toward the middle: after this one
      // in reading order when it comes before the middle, before it after.
      final toward = (i < top) == rtl ? -step : step;
      return ClipPath(
        clipper: _Cut(
          above: Rect.fromLTWH(toward, drop, size, size),
          radius: size * 0.22,
          cut: cutOf(size),
        ),
        child: drawn,
      );
    }

    // Painted from the ends toward the middle, which goes last, on top. The
    // fixed box gives exact intrinsic sizes to the rows that measure it.
    final order = [
      for (var i = 0; i < top; i++) i,
      for (var i = n - 1; i > top; i--) i,
      top,
    ];
    final Widget mark = ExcludeSemantics(
      child: SizedBox(
        width: widthOf(n, size),
        height: heightOf(n, size, stagger: stagger),
        child: Stack(
          children: [
            for (final i in order)
              PositionedDirectional(
                start: i * step,
                top: i == top ? drop : 0,
                width: size,
                height: size,
                child: tile(i),
              ),
          ],
        ),
      ),
    );
    if (gap <= 0) return mark;
    return Padding(
      padding: EdgeInsetsDirectional.only(end: gap),
      child: mark,
    );
  }
}

/// A tile's own rounded square, less the tile [above] it grown by [cut]:
/// the even-odd rule leaves out the overlap and the band around it.
class _Cut extends CustomClipper<Path> {
  const _Cut({required this.above, required this.radius, required this.cut});

  /// The tile above, in this tile's coordinates.
  final Rect above;
  final double radius;
  final double cut;

  @override
  Path getClip(Size size) => Path()
    ..fillType = PathFillType.evenOdd
    ..addRRect(
      RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)),
    )
    ..addRRect(
      RRect.fromRectAndRadius(
        above.inflate(cut),
        Radius.circular(radius + cut),
      ),
    );

  @override
  bool shouldReclip(_Cut oldClipper) =>
      oldClipper.above != above ||
      oldClipper.radius != radius ||
      oldClipper.cut != cut;
}
