import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/heading_semantics.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';

/// The words of the consumption page.
abstract final class UsageInk {
  static final Color strong = Colors.white.withValues(alpha: 0.92);
  static final Color soft = Colors.white.withValues(alpha: 0.7);

  static const figures = [FontFeature.tabularFigures()];

  static final TextStyle body = TextStyle(
    color: strong,
    fontSize: 13,
    height: 1.4,
    fontFeatures: figures,
  );
  static final TextStyle note = TextStyle(
    color: soft,
    fontSize: 12,
    height: 1.4,
    fontFeatures: figures,
  );
}

/// The page is dark whatever the system says, so it starts from the dark
/// theme: with the light one its dialogs, fields and calendar came out black
/// on dark. Quiet outlines, so that the figures stay the brightest thing.
ThemeData usageTheme(TargetPlatform platform) {
  final line = BorderSide(color: Colors.white.withValues(alpha: 0.24));
  return AppTheme.darkTheme.copyWith(
    platform: platform,
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: UsageInk.strong,
        side: line,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: HudTheme.violetSoft),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      enabledBorder: OutlineInputBorder(borderSide: line),
      focusedBorder: const OutlineInputBorder(
        borderSide: BorderSide(color: HudTheme.violetSoft, width: 2),
      ),
    ),
  );
}

/// The glass every part of the page sits on: a title in a plain sentence,
/// what it can switch on the right, the content.
class UsagePanel extends StatelessWidget {
  const UsagePanel({
    super.key,
    this.title,
    this.icon,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(20, 16, 20, 20),
    required this.child,
  });

  final String? title;
  final IconData? icon;
  final Widget? trailing;
  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final name = title;
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: HudTheme.panel.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
      ),
      child: name == null
          ? child
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (icon != null) ...[
                          Icon(icon, size: 16, color: UsageInk.soft),
                          const SizedBox(width: 8),
                        ],
                        Flexible(
                          child: HeadingSemantics(
                            level: 2,
                            child: Text(
                              name,
                              style: TextStyle(
                                color: UsageInk.strong,
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    ?trailing,
                  ],
                ),
                const SizedBox(height: 14),
                child,
              ],
            ),
    );
  }
}

/// One choice among few, side by side: the period, the chart's measure, the
/// breakdown. Goes on more lines when the words do not fit.
class UsageSwitch<T> extends StatelessWidget {
  const UsageSwitch({
    super.key,
    required this.values,
    required this.selected,
    required this.label,
    required this.onSelected,
    this.large = false,
  });

  final List<T> values;
  final T selected;
  final String Function(T value) label;
  final ValueChanged<T> onSelected;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(large ? 12 : 9);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.28),
        borderRadius: BorderRadius.circular(large ? 15 : 12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Wrap(
          children: [
            for (final v in values)
              Semantics(
                button: true,
                inMutuallyExclusiveGroup: true,
                selected: v == selected,
                child: InkWell(
                  key: ValueKey('usage.switch.$v'),
                  borderRadius: radius,
                  onTap: () => onSelected(v),
                  child: Ink(
                    padding: EdgeInsets.symmetric(
                      horizontal: large ? 16 : 12,
                      vertical: large ? 9 : 6,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: radius,
                      color: v == selected
                          ? HudTheme.accent.withValues(alpha: 0.32)
                          : null,
                    ),
                    child: Text(
                      label(v),
                      style: TextStyle(
                        fontSize: large ? 13 : 12,
                        fontWeight: v == selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: v == selected ? Colors.white : UsageInk.soft,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// How much of a whole: a thin bar on its track. [mark] puts a notch on it
/// (the 80 % of a cap).
class UsageBar extends StatelessWidget {
  const UsageBar({
    super.key,
    required this.share,
    required this.color,
    this.height = 6,
    this.mark,
  });

  final double share;
  final Color color;
  final double height;
  final double? mark;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(height / 2),
    child: SizedBox(
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: Colors.white.withValues(alpha: 0.09)),
          FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: share.isFinite ? share.clamp(0.0, 1.0) : 0,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(height / 2),
              ),
            ),
          ),
          if (mark != null)
            Align(
              alignment: Alignment(mark! * 2 - 1, 0),
              child: Container(
                width: 2,
                color: Colors.white.withValues(alpha: 0.55),
              ),
            ),
        ],
      ),
    ),
  );
}
