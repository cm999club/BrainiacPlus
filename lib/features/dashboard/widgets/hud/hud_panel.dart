import 'package:material_ui/material_ui.dart';

import 'hud_theme.dart';

/// A titled HUD panel: an uppercase cyan section header with a hairline rule,
/// framed like the rest of the command interface. The shared container for the
/// dashboard's projects section.
class HudPanel extends StatelessWidget {
  final String title;
  final IconData icon;
  final Widget child;
  final Widget? trailing;

  /// Drawn in place of [icon] when given: an official logo, such as Git's
  /// on the GIT card (the user's request of 2026-12-06).
  final Widget? leading;

  /// When true, the child fills the panel's remaining height via Expanded —
  /// safe inside a bounded parent, unlike a SizedBox(height: infinity).
  final bool expandChild;

  /// A tighter frame — less padding, less air around the rule — for a panel
  /// that has to stay short (the Kit card when the rail has little room).
  final bool dense;

  /// The title row alone: no rule and no [child] (the Kit card when the rail
  /// has no room even for its compact form).
  final bool titleOnly;

  const HudPanel({
    super.key,
    required this.title,
    required this.icon,
    required this.child,
    this.trailing,
    this.leading,
    this.expandChild = false,
    this.dense = false,
    this.titleOnly = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: dense
          ? const EdgeInsets.fromLTRB(12, 8, 12, 10)
          : const EdgeInsets.fromLTRB(18, 14, 18, 16),
      decoration: BoxDecoration(
        color: HudTheme.panel.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HudTheme.accent.withValues(alpha: 0.14)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              leading ??
                  Icon(
                    icon,
                    color: HudTheme.accent.withValues(alpha: 0.8),
                    size: 15,
                  ),
              const SizedBox(width: 8),
              // Expanded (not a fixed Text + Spacer) so the header never
              // overflows in a narrow panel — the title ellipsizes instead.
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: HudTheme.accent,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 2,
                  ),
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 8),
                // Natural size (not Flexible): the title Expanded above yields
                // and ellipsizes, while a small trailing (icon actions) keeps
                // its full width instead of being squeezed into an overflow.
                trailing!,
              ],
            ],
          ),
          if (!titleOnly) ...[
            SizedBox(height: dense ? 4 : 8),
            Divider(color: HudTheme.accent.withValues(alpha: 0.1), height: 1),
            SizedBox(height: dense ? 6 : 14),
            if (expandChild) Expanded(child: child) else child,
          ],
        ],
      ),
    );
  }
}
