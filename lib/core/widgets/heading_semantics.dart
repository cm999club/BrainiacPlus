import 'package:flutter/widgets.dart';

/// A title a screen reader can jump to: [child] is read as a heading of
/// [level] (1 the page, 2 a panel or a widget of the plancia).
///
/// The one place that writes a heading's semantics, because the platforms
/// read two different things: on Linux Orca hears only `header: true` (the
/// engine turns it into `ATK_ROLE_HEADING` and hands over the text), on
/// Android since Flutter 3.47 TalkBack hears only `headingLevel`. Set by
/// hand, one of the two is forgotten.
///
/// A node of its own: without that, under anything that gathers its texts
/// in one node (a `Focus` around the page does) the flag would land on the
/// whole of it, and the line beside the title would be read as part of the
/// heading. A [child] made of more texts (a name and the line under it) is
/// one heading that says them all.
class HeadingSemantics extends StatelessWidget {
  final int level;

  /// What the heading's node carries after its text, when there is more to
  /// say (the light of a widget of the plancia). On the heading's own node:
  /// a second `Semantics` around it would be a second node.
  ///
  /// Not heard on Linux: the GTK embedder hands ATK the label, the value,
  /// the flags and the actions of a node (`fl_view_accessible.cc`), never
  /// its hint, so Orca says the heading's text and nothing after it. What
  /// must be heard there goes in the text or in an explicit announcement.
  final String? hint;

  /// The heading is a live region: where the platform reads those, it
  /// announces itself when it changes. Linux does not (the flag never
  /// reaches ATK either).
  final bool liveRegion;

  final Widget child;
  final bool _ownNode;

  const HeadingSemantics({
    super.key,
    required this.level,
    required this.child,
    this.hint,
    this.liveRegion = false,
  }) : _ownNode = true,
       assert(level >= 1 && level <= 6, 'a heading level is 1 to 6');

  /// For a [child] that something above already flags as a header (a
  /// Material `AppBar` does it for its title, together with the name of the
  /// route): only the level is added to that node.
  ///
  /// Two header flags never merge — the framework counts them as a conflict
  /// — so the plain constructor there would leave two nodes: an empty
  /// heading around the real one.
  const HeadingSemantics.levelOnly({
    super.key,
    required this.level,
    required this.child,
  }) : _ownNode = false,
       hint = null,
       liveRegion = false,
       assert(level >= 1 && level <= 6, 'a heading level is 1 to 6');

  @override
  Widget build(BuildContext context) => _ownNode
      ? Semantics(
          container: true,
          header: true,
          headingLevel: level,
          hint: hint,
          liveRegion: liveRegion,
          child: child,
        )
      : Semantics(headingLevel: level, child: child);
}
