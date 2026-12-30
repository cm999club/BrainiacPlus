import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/dashboard/widgets/hud/hud_theme.dart';

/// One official logo ([asset], a raster image or an `.svg`) on an opaque
/// white rounded tile of [size]: a model's maker (`ModelMaker`) or a
/// service (`ServiceLogo`). [radius] defaults to the tiles' corner, 22 % of
/// [size].
///
/// Decorative for screen readers: the name is always in the text next to
/// it. When the image does not load, a tile with [label]'s initial takes
/// its place.
class LogoTile extends StatelessWidget {
  const LogoTile({
    super.key,
    required this.asset,
    required this.label,
    required this.size,
    this.radius,
    this.inset = 0,
  });

  final String asset;
  final String label;
  final double size;
  final BorderRadius? radius;

  /// White left around the image, for a drawing that fills its canvas.
  final double inset;

  @override
  Widget build(BuildContext context) {
    final size = this.size - inset * 2;
    final Widget image = asset.endsWith('.svg')
        // Never tinted: a trademark is not recoloured, and DwarfStar's
        // black symbol reads on the white tile in both themes. No
        // placeholder: while it loads, VectorGraphic's own box of [size]
        // shows the white tile, so nothing moves.
        ? SvgPicture.asset(
            asset,
            width: size,
            height: size,
            fit: BoxFit.contain,
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) => _Initial(label, size),
          )
        : Image.asset(
            asset,
            width: size,
            height: size,
            fit: BoxFit.cover,
            cacheWidth:
                (size * (MediaQuery.maybeDevicePixelRatioOf(context) ?? 1))
                    .round(),
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) => _Initial(label, size),
          );
    // An opaque white tile under the image: huihui-ai's avatar is a dark
    // blue mark on transparency, about 1.5:1 on the dark menu (review,
    // 2026-11-20). The other avatars are opaque and cover it.
    return ClipRRect(
      borderRadius: radius ?? BorderRadius.circular(this.size * 0.22),
      child: ColoredBox(
        color: Colors.white,
        child: inset == 0
            ? image
            : Padding(padding: EdgeInsets.all(inset), child: image),
      ),
    );
  }
}

/// The logo's initial on a tile, where its image does not load.
class _Initial extends StatelessWidget {
  final String label;
  final double size;

  const _Initial(this.label, this.size);

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        color: HudTheme.violet,
        child: Text(
          label.substring(0, 1).toUpperCase(),
          style: TextStyle(
            color: Colors.white,
            fontSize: size * 0.45,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
