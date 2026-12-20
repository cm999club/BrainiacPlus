import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';

import '../../features/dashboard/widgets/hud/hud_theme.dart';
import '../theme/app_icons.dart';
import 'window_chrome.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// A page's header that is also the window's title bar (spec
/// 2026-11-06-app-title-bar-design.md).
///
/// On Linux the runner hides GTK's bar: the first row of every page is the
/// title bar, VS Code style. This widget wraps that row ([child], the
/// page's own: ☰ ←, its title, its actions) and adds − □ × at its end. A
/// drag on a point of the row where nothing is interactive moves the
/// window; a double click there maximizes or restores it.
///
/// «Nothing interactive» = nothing in the row under the pointer listens to
/// it: a button, a menu, a text field, a tooltip do; a title or an empty
/// stretch of the row does not. The pages mark nothing.
///
/// Where the runner draws its own bar (tests, Android, detached windows)
/// there are no buttons and a drag moves nothing. On macOS the system keeps
/// its traffic lights at the left: no − □ ×, a gap for the lights, and the
/// drag and double click as on Linux.
class AppTitleBar extends StatefulWidget {
  final Widget child;

  /// The window behind the bar; [WindowChrome.instance] when null. A test
  /// seam.
  final WindowChrome? chrome;

  const AppTitleBar({super.key, required this.child, this.chrome});

  /// How far the pointer moves, button down, before the window follows.
  static const double dragSlop = 4;

  /// Two clicks closer than this in time and space are a double click.
  static const Duration doubleClickTime = Duration(milliseconds: 400);
  static const double doubleClickSlop = 8;

  @override
  State<AppTitleBar> createState() => _AppTitleBarState();
}

class _AppTitleBarState extends State<AppTitleBar> {
  WindowChrome get _chrome => widget.chrome ?? WindowChrome.instance;

  /// The press that may become a drag or a click; null when the press was
  /// on something interactive, or not the primary button.
  int? _pointer;
  Offset? _downAt;
  bool _dragging = false;

  /// The last click on the bar, for the double click.
  Duration? _lastClickTime;
  Offset? _lastClickAt;

  @override
  void initState() {
    super.initState();
    _chrome.start();
  }

  /// The bar's own listener, where the search for something interactive
  /// stops: what is above it (the page, the app) is not in the bar.
  final _listenerKey = GlobalKey();

  /// Something inside the bar listens to the pointer at [position]: a
  /// button, a menu, a text field, a tooltip. A title does not. (The mouse
  /// cursor cannot tell: on desktop a Material button keeps the basic
  /// arrow, `WidgetStateMouseCursor.adaptiveClickable`.)
  bool _interactiveAt(Offset position) {
    final bar = _listenerKey.currentContext?.findRenderObject();
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(
      result,
      position,
      View.of(context).viewId,
    );
    // Deepest first: everything before the bar's listener is in the bar.
    for (final entry in result.path) {
      final target = entry.target;
      if (identical(target, bar)) return false;
      if (target is RenderPointerListener || target is RenderEditable) {
        return true;
      }
    }
    return false;
  }

  void _onDown(PointerDownEvent event) {
    _pointer = null;
    if (event.kind != PointerDeviceKind.mouse ||
        event.buttons != kPrimaryMouseButton ||
        _interactiveAt(event.position)) {
      return;
    }
    _pointer = event.pointer;
    _downAt = event.position;
    _dragging = false;
  }

  void _onMove(PointerMoveEvent event) {
    final downAt = _downAt;
    if (event.pointer != _pointer || downAt == null || _dragging) return;
    if ((event.position - downAt).distance < AppTitleBar.dragSlop) return;
    _dragging = true;
    // The window manager moves the window from here to the release; the
    // runner hands Flutter the release first.
    _chrome.startDrag();
  }

  void _onUp(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    if (_dragging) {
      _dragging = false;
      _lastClickTime = null;
      return;
    }
    final lastTime = _lastClickTime;
    final lastAt = _lastClickAt;
    if (lastTime != null &&
        lastAt != null &&
        event.timeStamp - lastTime <= AppTitleBar.doubleClickTime &&
        (event.position - lastAt).distance <= AppTitleBar.doubleClickSlop) {
      _lastClickTime = null;
      _chrome.toggleMaximize();
      return;
    }
    _lastClickTime = event.timeStamp;
    _lastClickAt = event.position;
  }

  void _onCancel(PointerCancelEvent event) {
    if (event.pointer == _pointer) _pointer = null;
    _dragging = false;
  }

  @override
  Widget build(BuildContext context) {
    // The same tree with the bar on or off: the answer to [start] comes
    // after the first frame, and a header that changed place in the tree
    // would lose its state (an open menu, a picked target) right then.
    return Listener(
      key: _listenerKey,
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) {
        if (_chrome.state.value.custom) _onDown(e);
      },
      onPointerMove: _onMove,
      onPointerUp: _onUp,
      onPointerCancel: _onCancel,
      child: Row(
        children: [
          // macOS: the traffic lights sit over the bar's left end.
          ValueListenableBuilder<WindowChromeState>(
            valueListenable: _chrome.state,
            builder: (context, state, _) => SizedBox(
              key: const ValueKey('window.nativeInset'),
              width: state.custom && _chrome.nativeControls
                  ? WindowChrome.nativeControlsInset
                  : 0,
            ),
          ),
          Expanded(child: widget.child),
          ValueListenableBuilder<WindowChromeState>(
            valueListenable: _chrome.state,
            builder: (context, state, _) =>
                state.custom && !_chrome.nativeControls
                ? WindowControls(chrome: _chrome, maximized: state.maximized)
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

/// − □ ×, at the right end of the title bar. Each one a single node for a
/// screen reader, with its name written out: Orca on Linux reads labels,
/// not icons.
class WindowControls extends StatelessWidget {
  final WindowChrome chrome;
  final bool maximized;

  const WindowControls({
    super.key,
    required this.chrome,
    required this.maximized,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, right: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _WindowButton(
            key: const ValueKey('window.minimize'),
            icon: AppIcons.windowMinimize,
            label: context.l10n.ctMinimize,
            onPressed: chrome.minimize,
          ),
          _WindowButton(
            key: const ValueKey('window.maximize'),
            icon: maximized ? AppIcons.windowRestore : AppIcons.windowMaximize,
            label: maximized ? context.l10n.ctRestore : context.l10n.ctMaximize,
            onPressed: chrome.toggleMaximize,
          ),
          _WindowButton(
            key: const ValueKey('window.close'),
            icon: AppIcons.windowClose,
            label: context.l10n.ctCloseWindow,
            onPressed: chrome.close,
            danger: true,
          ),
        ],
      ),
    );
  }
}

class _WindowButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  /// The close button turns red under the pointer, as on every desktop.
  final bool danger;

  const _WindowButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.danger = false,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      button: true,
      label: label,
      onTap: onPressed,
      excludeSemantics: true,
      child: IconButton(
        onPressed: onPressed,
        tooltip: label,
        icon: Icon(icon, size: 15),
        constraints: const BoxConstraints.tightFor(width: 40, height: 32),
        padding: EdgeInsets.zero,
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => danger && states.contains(WidgetState.hovered)
                ? Colors.white
                : Colors.white.withValues(alpha: 0.75),
          ),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (!states.contains(WidgetState.hovered) &&
                !states.contains(WidgetState.pressed)) {
              return Colors.transparent;
            }
            return danger
                ? HudTheme.danger.withValues(alpha: 0.85)
                : Colors.white.withValues(alpha: 0.10);
          }),
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        ),
      ),
    );
  }
}
