import 'package:material_ui/material_ui.dart';

import '../services/stack_logo.dart';
import '../theme/app_icons.dart';
import 'logo_tile.dart';

/// The official logo of a stack or a program ([LogoFile]) on its white tile
/// of [size]; without one, a quiet box of the same size, so the names in a
/// list stay in line. Decorative: the name is always beside it.
class StackMark extends StatelessWidget {
  const StackMark(this.logo, {super.key, this.size = 28});

  final LogoFile? logo;
  final double size;

  @override
  Widget build(BuildContext context) {
    final logo = this.logo;
    if (logo != null) {
      return LogoTile(
        asset: logo.asset,
        label: logo.label,
        size: size,
        inset: logo.asset.endsWith('.svg') ? size * 0.1 : 0,
      );
    }
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(size * 0.22),
        ),
        child: Icon(
          AppIcons.apps,
          size: size * 0.55,
          color: Colors.white.withValues(alpha: 0.6),
        ),
      ),
    );
  }
}
