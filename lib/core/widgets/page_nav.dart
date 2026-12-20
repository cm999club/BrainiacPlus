import 'package:material_ui/material_ui.dart';

import '../navigation/go_home.dart';
import 'brand_home_button.dart';
import 'sidebar_button.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The left end of every page header: the hamburger, «Indietro» (when
/// there is somewhere to go back to) and the brand mark, which always
/// leads to the dashboard. Pages each had their own back arrow — some
/// without a label, none with a way home in one click.
///
/// The hamburger lives here because this one widget IS the header of ten
/// pushed pages (the knowledge graph, the activity log, the agent runs,
/// a project's detail, the four system details, and the two generated
/// scaffolds in `route_generator.dart`). Before it, reading the knowledge
/// graph you could only go back: no chat, no settings, no way to see
/// whether an agent was running.
class PageNavCluster extends StatelessWidget {
  final Color? color;

  /// Asked before the brand takes the page to the dashboard; false keeps the
  /// page. «Indietro» and Esc need no such hook — they pop through
  /// `maybePop`, which the page's own `PopScope` answers — but the way home
  /// pops every route above the shell at once, and a `PopScope` is not
  /// consulted for that. A page registered in `LeaveGuards` (the project
  /// page) needs none: `goToDashboard` asks those itself, also from a page
  /// pushed above it. Null goes at once.
  final Future<bool> Function()? canLeave;

  const PageNavCluster({super.key, this.color, this.canLeave});

  Future<void> _home(BuildContext context) async {
    final ask = canLeave;
    if (ask != null && !await ask()) return;
    if (context.mounted) await goToDashboard(context);
  }

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SidebarButton(color: color ?? Colors.white),
        if (canPop)
          IconButton(
            icon: Icon(Icons.arrow_back, color: color ?? Colors.white),
            tooltip: context.l10n.ctBackEsc,
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        BrandHomeButton(
          compact: true,
          onTap: canLeave == null ? null : () => _home(context),
        ),
      ],
    );
  }
}

/// Esc → back for a pushed page (text fields keep their own Esc). Pages
/// had no keyboard way back at all: a MaterialPageRoute ignores Esc.
class PageEscapeScope extends StatelessWidget {
  final Widget child;

  /// Asked first: true when Esc was used up on the page (it deselected,
  /// say), which then stays.
  final bool Function()? onEscape;

  const PageEscapeScope({super.key, required this.child, this.onEscape});

  @override
  Widget build(BuildContext context) => DashboardEscapeScope(
    onEscape: (context) {
      if (onEscape?.call() ?? false) return;
      Navigator.of(context).maybePop();
    },
    child: child,
  );
}
