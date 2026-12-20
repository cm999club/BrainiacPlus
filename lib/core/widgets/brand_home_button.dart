import 'package:material_ui/material_ui.dart';

import '../navigation/go_home.dart';
import '../theme/brand.dart';
import '../theme/colors.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The mark and «BRAINIAC PLUS», as a button that always leads to the
/// dashboard. Sits at the left of every top bar so the way home is in the
/// same place on every page. [compact] keeps only the mark, for narrow
/// windows; [onTap] overrides the destination (the dashboard itself uses
/// it to close the chat and show the plancia).
class BrandHomeButton extends StatelessWidget {
  final bool compact;
  final VoidCallback? onTap;

  const BrandHomeButton({super.key, this.compact = false, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: context.l10n.ctBackToBoard,
      child: Semantics(
        button: true,
        label: context.l10n.ctBrandBack,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap ?? () => goToDashboard(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const ExcludeSemantics(child: BrandMark(size: 26)),
                if (!compact) ...[
                  const SizedBox(width: 8),
                  const ExcludeSemantics(child: BrandWordmark()),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// «BRAINIAC» bold white + «PLUS» light coral, the wordmark of the brand
/// lockup, in text so it stays sharp at any size.
class BrandWordmark extends StatelessWidget {
  final double fontSize;

  const BrandWordmark({super.key, this.fontSize = 13});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'BRAINIAC',
          style: TextStyle(
            color: Colors.white,
            fontSize: fontSize,
            fontWeight: FontWeight.w800,
            letterSpacing: fontSize * 0.2,
          ),
        ),
        SizedBox(width: fontSize * 0.3),
        Text(
          'PLUS',
          style: TextStyle(
            color: AppColors.brandCoral,
            fontSize: fontSize,
            fontWeight: FontWeight.w300,
            letterSpacing: fontSize * 0.2,
          ),
        ),
      ],
    );
  }
}
