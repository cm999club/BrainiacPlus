import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/bar/bar_metrics.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/bar/island_bar.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';

/// The bar of the WhatsApp pages, as an `appBar`: the Isola with the title,
/// the page's [actions], then − ◾ × (as `_BackScaffold` in
/// `route_generator.dart`).
///
/// Opaque on purpose: the app's theme leaves Scaffold and AppBar
/// transparent and the Linux window is transparent too, so a plain AppBar
/// showed the desktop behind the window, and had no − □ × (user,
/// 2026-12-14).
class WhatsappPageBar extends StatelessWidget implements PreferredSizeWidget {
  const WhatsappPageBar({super.key, required this.title, this.actions});

  final String title;
  final List<Widget>? actions;

  @override
  Size get preferredSize => const Size.fromHeight(BarMetrics.rowHeight);

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      key: const ValueKey('wa.bar'),
      color: HudTheme.background,
      child: IslandBar(
        title: title,
        leading: const Icon(AppIcons.chat),
        actions: actions ?? const [],
      ),
    );
  }
}
