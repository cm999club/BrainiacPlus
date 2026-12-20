import 'package:material_ui/material_ui.dart';

import '../theme/app_icons.dart';
import 'app_sidebar.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// L'hamburger: la stessa porta alla sidebar dell'app, nello stesso posto
/// su ogni pagina.
///
/// **Senza provider, deliberatamente.** Vive dentro `PageNavCluster`, che è
/// l'intestazione di dieci schermate, e i test di quelle intestazioni
/// montano un `MaterialApp` nudo senza `ProviderScope`
/// (`test/core/widgets/page_nav_test.dart`): un `ConsumerWidget` qui li
/// farebbe cadere tutti. Lo stato vive dentro la sidebar, che si apre solo
/// quando la chiedi.
class SidebarButton extends StatelessWidget {
  /// Più piccolo dentro un'intestazione di pagina, dove accanto c'è già la
  /// freccia «Indietro»; grande sulla riga alta della plancia.
  final double size;

  final Color? color;

  const SidebarButton({super.key, this.size = 20, this.color});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: Icon(AppIcons.menu, size: size),
      color: color ?? Colors.white.withValues(alpha: 0.8),
      // Niente scorciatoia nel tooltip: le scorciatoie della plancia sono
      // legate dentro la plancia, non valgono sulle pagine spinte. Un
      // tooltip che promette un tasto morto è peggio di nessun tooltip.
      tooltip: context.l10n.ctOpenMenu,
      onPressed: () => showAppSidebar(context),
    );
  }
}
