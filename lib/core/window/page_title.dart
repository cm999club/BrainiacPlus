import 'package:flutter/widgets.dart';

import '../widgets/heading_semantics.dart';

/// The title of a page, the one written in (or right under) its
/// `AppTitleBar`: a heading of level 1 for a screen reader, nothing more.
/// How it looks is still the page's: [child] is its own `Text`.
///
/// With Orca the person hears «Connessioni, intestazione» on reaching the
/// title, and can jump to it; it is not announced by itself on entering the
/// page (a title takes no focus, and on Linux route names do not reach
/// Orca).
///
/// `test/core/window/page_title_guard_test.dart` keeps every page with an
/// `AppTitleBar` on it.
class PageTitle extends StatelessWidget {
  final Widget child;
  final bool _inAppBar;

  const PageTitle({super.key, required this.child}) : _inAppBar = false;

  /// The `title:` of a Material `AppBar`, which flags it as a header by
  /// itself: this adds the level and leaves the flag to the bar, so the
  /// title stays one node (see [HeadingSemantics.levelOnly]).
  const PageTitle.inAppBar({super.key, required this.child}) : _inAppBar = true;

  @override
  Widget build(BuildContext context) => _inAppBar
      ? HeadingSemantics.levelOnly(level: 1, child: child)
      : HeadingSemantics(level: 1, child: child);
}
