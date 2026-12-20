import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/page_nav.dart';
import '../../../core/window/app_title_bar.dart';
import '../../../core/window/page_title.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';

/// The bar of the WhatsApp pages, which is also the window's title bar:
/// ☰ ← and the brand, the title, the page's [actions], then − □ × (as
/// `_BackScaffold` in `route_generator.dart`).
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
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      key: const ValueKey('wa.bar'),
      color: HudTheme.background,
      child: AppTitleBar(
        child: AppBar(
          leading: const PageNavCluster(),
          leadingWidth: 144,
          title: PageTitle.inAppBar(child: Text(title)),
          actions: actions,
          backgroundColor: HudTheme.background,
          foregroundColor: Colors.white,
          elevation: 0,
        ),
      ),
    );
  }
}
