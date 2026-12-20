import 'package:material_ui/material_ui.dart';

import '../../features/dashboard/widgets/hud/hud_theme.dart';
import '../services/model_brand.dart';
import '../services/model_maker.dart';
import 'logo_tile.dart';

/// The smallest logo that carries the remaker's corner badge: below it the
/// badge is a dot nobody can read.
const double kModelLogoBadgeMinSize = 24;

/// The logo of the model called [model] — its maker from [modelBrandOf] —
/// for every place that names a model. A name with no known maker draws
/// [fallback] (the icon the place had before), or nothing: a doubtful name
/// gets no logo rather than a wrong one. [gap] is the space after the mark,
/// left out when nothing is drawn, so the name beside it does not move.
class ModelMark extends StatelessWidget {
  final ModelBrand? brand;
  final double size;
  final double gap;
  final Widget? fallback;

  ModelMark({
    super.key,
    required String? model,
    this.size = 16,
    this.gap = 0,
    this.fallback,
  }) : brand = modelBrandOf(model);

  /// For a place that already knows the brand (an engine, a price preset).
  const ModelMark.brand({
    super.key,
    required this.brand,
    this.size = 16,
    this.gap = 0,
    this.fallback,
  });

  @override
  Widget build(BuildContext context) {
    final b = brand;
    final drawn = b == null
        ? fallback
        : ModelLogo(
            maker: b.maker,
            size: size,
            badge: size >= kModelLogoBadgeMinSize ? b.remaker : null,
          );
    if (drawn == null) return const SizedBox.shrink();
    if (gap <= 0) return drawn;
    return Padding(
      padding: EdgeInsetsDirectional.only(end: gap),
      child: drawn,
    );
  }
}

/// A model's official logo ([ModelMaker]), with an optional [badge]: the
/// maker of a variant drawn small on the bottom-right corner (huihui-ai on
/// the Qwen it abliterated).
///
/// Decorative for screen readers: the maker's name is always in the text
/// next to it, and a second «Qwen» before it would only be noise. When the
/// image does not load, a tile with the maker's initial takes its place.
class ModelLogo extends StatelessWidget {
  final ModelMaker maker;
  final double size;
  final ModelMaker? badge;

  const ModelLogo({super.key, required this.maker, this.size = 44, this.badge});

  @override
  Widget build(BuildContext context) {
    final logo = _image(maker, size, BorderRadius.circular(size * 0.22));
    final mark = badge;
    if (mark == null) return logo;
    final badgeSize = size * 0.42;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          logo,
          Positioned(
            right: -badgeSize * 0.2,
            bottom: -badgeSize * 0.2,
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: HudTheme.panel, width: 2),
              ),
              child: _image(
                mark,
                badgeSize,
                BorderRadius.circular(badgeSize / 2),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The maker's logo on its white tile ([LogoTile]).
  static Widget _image(ModelMaker maker, double size, BorderRadius radius) =>
      LogoTile(
        asset: maker.asset,
        label: maker.label,
        size: size,
        radius: radius,
      );
}
