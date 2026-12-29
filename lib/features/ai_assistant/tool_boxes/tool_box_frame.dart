import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/colors.dart';

/// The frame of every box under an answer: who answered, what in one line,
/// the content, and an honest foot when something is missing. The same for
/// Google, WhatsApp, the database and the rest, on the computer and on the
/// phone, so the chat reads as one thing.
class ToolBoxFrame extends StatelessWidget {
  const ToolBoxFrame({
    super.key,
    required this.name,
    required this.mark,
    required this.headline,
    this.child,
    this.action,
    this.more = false,
    this.status,
  });

  /// Who answered: «Gmail», «WhatsApp».
  final String name;

  /// Its logo, 34 wide.
  final Widget mark;
  final String headline;

  /// A button at the end of the header.
  final Widget? action;

  /// Not everything is here.
  final bool more;

  /// How it went, before the headline.
  final (IconData, Color)? status;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final light = Theme.of(context).brightness == Brightness.light;
    final quiet = TextStyle(
      color: Colors.white.withValues(alpha: 0.66),
      fontSize: 11.5,
      height: 1.45,
    );
    return Semantics(
      container: true,
      label: '$name: $headline',
      child: Theme(
        data: AppTheme.darkTheme,
        child: Material(
          // White text on both themes: with the light one the box brings
          // its own night.
          color: light
              ? AppColors.gradientDarkStart
              : Colors.white.withValues(alpha: 0.05),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
          ),
          clipBehavior: Clip.antiAlias,
          child: DefaultTextStyle.merge(
            style: const TextStyle(color: Colors.white),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                  child: Row(
                    children: [
                      mark,
                      const SizedBox(width: 11),
                      Expanded(
                        child: ExcludeSemantics(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(name, style: quiet),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (status case (final sign, final tone)) ...[
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Icon(sign, size: 16, color: tone),
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                  Flexible(
                                    child: Text(
                                      headline,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        height: 1.35,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      ?action,
                    ],
                  ),
                ),
                if (child case final body?) ...[
                  Divider(
                    height: 1,
                    thickness: 1,
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                  body,
                ],
                if (more)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
                    child: Text(context.l10n.ggrMore, style: quiet),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
