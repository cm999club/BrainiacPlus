import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'navigation_service.dart';

/// Back to the dashboard from anywhere in the main window: closes pushed
/// routes, sheets and dialogs above the shell, then selects the dashboard
/// tab. The one destination every page must be able to reach — Settings is
/// a tab of the shell, not a route, so a plain «back» never got there. A
/// page with unsaved edits is asked first (`LeaveGuards`).
Future<void> goToDashboard(BuildContext context) =>
    NavigationService().goHome(context);

/// Esc → [goToDashboard] for a whole page.
///
/// In a text field Esc only leaves the field: going home from there threw
/// away what was being typed (the settings fields save on «Salva»). A
/// second Esc goes home. The scope takes focus once the page is on screen,
/// because an autofocus request is dropped while the page it replaces still
/// holds focus during the switch animation — and then Esc reached nothing.
class DashboardEscapeScope extends StatefulWidget {
  final Widget child;

  /// What Esc does outside a text field. Default: [goToDashboard]. Pushed
  /// pages pass a pop, so Esc is «back» there.
  final void Function(BuildContext context)? onEscape;

  const DashboardEscapeScope({super.key, required this.child, this.onEscape});

  @override
  State<DashboardEscapeScope> createState() => _DashboardEscapeScopeState();
}

class _DashboardEscapeScopeState extends State<DashboardEscapeScope> {
  final FocusNode _node = FocusNode(debugLabel: 'DashboardEscapeScope');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final focused = FocusManager.instance.primaryFocus;
      // Leave a field the page focused on purpose alone.
      if (focused == null || !_isInside(focused)) _node.requestFocus();
    });
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  bool _isInside(FocusNode focused) =>
      focused == _node || focused.ancestors.contains(_node);

  void _onEscape() {
    final focused = FocusManager.instance.primaryFocus;
    final inField =
        focused?.context?.findAncestorWidgetOfExactType<EditableText>() !=
            null ||
        focused?.context?.widget is EditableText;
    if (inField) {
      _node.requestFocus();
      return;
    }
    (widget.onEscape ?? goToDashboard)(context);
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _onEscape},
      child: Focus(focusNode: _node, child: widget.child),
    );
  }
}
