import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import 'console_theme.dart';

/// One thing a menu of the console can do.
class ConsoleMenuItem {
  final IconData icon;
  final String label;

  /// The keys that do the same, as this system writes them.
  final String? keys;
  final Color color;
  final VoidCallback run;

  const ConsoleMenuItem(
    this.icon,
    this.label,
    this.run, {
    this.keys,
    this.color = ConsoleInk.violet,
  });
}

/// «Ctrl+C», or «⌘C» on a Mac.
String consoleKeys(String key) => Platform.isMacOS ? '⌘$key' : 'Ctrl+$key';

final _shape = RoundedRectangleBorder(
  borderRadius: BorderRadius.circular(12),
  side: BorderSide(color: ConsoleInk.violet.withValues(alpha: 0.4)),
);

class _ActionRow extends StatelessWidget {
  final ConsoleMenuItem action;
  const _ActionRow(this.action);

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(action.icon, size: 15, color: action.color),
      const SizedBox(width: 10),
      Expanded(
        child: Text(
          action.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: ConsoleInk.text, fontSize: 12.5),
        ),
      ),
      if (action.keys case final keys?) ...[
        const SizedBox(width: 12),
        Text(keys, style: const TextStyle(color: ConsoleInk.dim, fontSize: 11)),
      ],
    ],
  );
}

/// Opens [actions] where the mouse is ([at], on the whole screen). A null is
/// a line between two groups.
Future<void> showConsoleMenu(
  BuildContext context,
  Offset at,
  List<ConsoleMenuItem?> actions,
) async {
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final chosen = await showMenu<ConsoleMenuItem>(
    context: context,
    color: ConsoleInk.raised,
    shape: _shape,
    constraints: const BoxConstraints(minWidth: 220, maxWidth: 340),
    position: RelativeRect.fromRect(
      overlay.globalToLocal(at) & Size.zero,
      Offset.zero & overlay.size,
    ),
    items: [
      for (final a in actions)
        if (a == null)
          const PopupMenuDivider(height: 9, color: ConsoleInk.line)
        else
          PopupMenuItem(
            value: a,
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: _ActionRow(a),
          ),
    ],
  );
  chosen?.run();
}

/// The same menu for a text that is selected: the framework decides when it
/// opens and closes ([close]).
class ConsoleSelectionMenu extends StatefulWidget {
  /// Whether one is on the screen (there is never more than one).
  static bool shown = false;

  final TextSelectionToolbarAnchors anchors;
  final VoidCallback close;
  final List<ConsoleMenuItem?> actions;

  const ConsoleSelectionMenu({
    super.key,
    required this.anchors,
    required this.close,
    required this.actions,
  });

  @override
  State<ConsoleSelectionMenu> createState() => _ConsoleSelectionMenuState();
}

class _ConsoleSelectionMenuState extends State<ConsoleSelectionMenu> {
  @override
  void initState() {
    super.initState();
    ConsoleSelectionMenu.shown = true;
  }

  @override
  void dispose() {
    ConsoleSelectionMenu.shown = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomSingleChildLayout(
    delegate: DesktopTextSelectionToolbarLayoutDelegate(
      anchor: widget.anchors.primaryAnchor,
    ),
    child: SizedBox(
      width: 270,
      child: Material(
        color: ConsoleInk.raised,
        elevation: 10,
        shape: _shape,
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final a in widget.actions)
                if (a == null)
                  const Divider(height: 9, color: ConsoleInk.line)
                else
                  InkWell(
                    onTap: () {
                      widget.close();
                      a.run();
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      child: _ActionRow(a),
                    ),
                  ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// The menu of a text field of the console: cut, copy, paste, all.
Widget consoleFieldMenu(BuildContext context, EditableTextState field) {
  final t = context.l10n;
  final value = field.textEditingValue;
  final chosen = !value.selection.isCollapsed && value.selection.isValid;
  const cause = SelectionChangedCause.toolbar;
  return ConsoleSelectionMenu(
    anchors: field.contextMenuAnchors,
    close: field.hideToolbar,
    actions: [
      if (chosen) ...[
        ConsoleMenuItem(
          Icons.content_cut,
          t.conCut,
          () => field.cutSelection(cause),
          keys: consoleKeys('X'),
        ),
        ConsoleMenuItem(
          Icons.copy,
          t.conCopy,
          () => field.copySelection(cause),
          keys: consoleKeys('C'),
        ),
      ],
      ConsoleMenuItem(
        Icons.content_paste,
        t.conPaste,
        () => field.pasteText(cause),
        keys: consoleKeys('V'),
        color: ConsoleInk.orange,
      ),
      if (value.text.isNotEmpty)
        ConsoleMenuItem(
          Icons.select_all,
          t.conSelectAll,
          () => field.selectAll(cause),
          keys: consoleKeys('A'),
        ),
    ],
  );
}
