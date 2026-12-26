import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/services/service_logo.dart';
import '../widgets/hud/hud_theme.dart';

/// The look of a project's database: Supabase's own (user, 2026-12-26: «si
/// deve capire che è integrato al 100% con Supabase»). The green, the dark
/// and the light are the three of https://supabase.com/brand-assets, read on
/// 2026-12-26; the greys between them are ours.
abstract final class SupabaseLook {
  static const green = Color(0xFF3ECF8E);
  static const dark = Color(0xFF1C1C1C);
  static const light = Color(0xFFF8F8F8);

  /// Under the cards, and the lines around them.
  static const page = Color(0xFF141414);
  static const line = Color(0xFF333333);
  static const muted = Color(0xFFB4B4B4);

  /// The mark of the real database, the customers' one.
  static const production = HudTheme.amber;

  static ThemeData theme(ThemeData base) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
    );
    return base.copyWith(
      colorScheme: base.colorScheme.copyWith(
        primary: green,
        onPrimary: dark,
        surface: dark,
        onSurface: light,
      ),
      dividerColor: line,
      dividerTheme: const DividerThemeData(color: line),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: green),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: green,
          foregroundColor: dark,
          shape: shape,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: light,
          side: const BorderSide(color: Color(0xFF4A4A4A)),
          shape: shape,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: green, shape: shape),
      ),
    );
  }
}

/// Supabase's name as Supabase draws it.
class SupabaseWordmark extends StatelessWidget {
  const SupabaseWordmark({super.key, this.height = 20});
  final double height;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    supabaseWordmark,
    height: height,
    width: height * 581 / 113,
    semanticsLabel: ServiceLogo.supabase.label,
  );
}

/// Its symbol alone, without a tile: it is drawn for dark backgrounds too.
class SupabaseSymbol extends StatelessWidget {
  const SupabaseSymbol({super.key, this.size = 20});
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SvgPicture.asset(
      ServiceLogo.supabase.asset,
      width: size,
      height: size,
    ),
  );
}

class DbText extends StatelessWidget {
  const DbText(this.text, {super.key, this.color, this.dim = false});
  final String text;
  final Color? color;
  final bool dim;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      color: color ?? (dim ? SupabaseLook.muted : SupabaseLook.light),
      fontSize: dim ? 12.5 : 13.5,
      height: 1.45,
    ),
  );
}

class DbCard extends StatelessWidget {
  const DbCard({
    super.key,
    required this.child,
    this.border,
    this.padding = const EdgeInsets.all(16),
  });

  final Widget child;
  final Color? border;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: SupabaseLook.dark,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: border ?? SupabaseLook.line),
    ),
    child: child,
  );
}

/// A title inside the page.
class DbHeading extends StatelessWidget {
  const DbHeading(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      text,
      style: const TextStyle(
        color: SupabaseLook.light,
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

/// A word in a coloured pill: a state.
class DbPill extends StatelessWidget {
  const DbPill(this.text, {super.key, required this.color, this.icon});
  final String text;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: color.withValues(alpha: 0.45)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 5),
        ],
        Flexible(
          child: Text(
            text,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: color,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );
}

/// Something to know, with the button that deals with it.
class DbNotice extends StatelessWidget {
  const DbNotice({
    super.key,
    required this.color,
    required this.text,
    this.action,
    this.onAction,
  });

  final Color color;
  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: color.withValues(alpha: 0.4)),
    ),
    child: Row(
      children: [
        Expanded(child: DbText(text)),
        if (action != null) ...[
          const SizedBox(width: 8),
          TextButton(onPressed: onAction, child: Text(action!)),
        ],
      ],
    ),
  );
}
