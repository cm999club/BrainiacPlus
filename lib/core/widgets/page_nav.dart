import 'package:flutter/widgets.dart';

import '../navigation/go_home.dart';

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
