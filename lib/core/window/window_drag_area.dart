import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'window_chrome.dart';

/// The stretch of a page that behaves like the title bar of its window
/// (spec 2026-12-29-barra-unica-design.md).
///
/// On a point where nothing is interactive: a drag moves the window, a
/// double click does what the system does with a double click on a title bar
/// (Linux and Windows maximize or restore, macOS what its settings say), the
/// secondary button opens the window menu where the system has one.
///
/// «Nothing interactive» = nothing under the pointer listens to it: a
/// button, a menu, a text field, a tooltip do; a title or an empty stretch
/// does not. The pages mark nothing. The one exception is the Isola, which
/// is a button and a handle at once: [WindowDragThrough].
class WindowDragArea extends StatefulWidget {
  final Widget child;
  final WindowChrome chrome;

  const WindowDragArea({super.key, required this.child, required this.chrome});

  /// How far the pointer moves, button down, before the window follows.
  static const double dragSlop = 4;

  /// Two clicks closer than this in time and space are a double click.
  static const Duration doubleClickTime = Duration(milliseconds: 400);
  static const double doubleClickSlop = 8;

  @override
  State<WindowDragArea> createState() => _WindowDragAreaState();
}

/// What a press landed on.
enum _Under { bar, handle, control }

class _WindowDragAreaState extends State<WindowDragArea> {
  WindowChrome get _chrome => widget.chrome;

  /// The press that may become a drag or a click; null when the press was
  /// on something interactive, or not the primary button.
  int? _pointer;
  Offset? _downAt;
  bool _dragging = false;

  /// The press is on a [WindowDragThrough]: it may drag, its clicks are its
  /// own.
  bool _onHandle = false;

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

  /// What is under the pointer at [position]: something that listens to it
  /// (a button, a menu, a text field, a tooltip), a [WindowDragThrough], or
  /// the bare bar. (The mouse cursor cannot tell: on desktop a Material
  /// button keeps the basic arrow, `WidgetStateMouseCursor.adaptiveClickable`.)
  _Under _underAt(Offset position) {
    final bar = _listenerKey.currentContext?.findRenderObject();
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(
      result,
      position,
      View.of(context).viewId,
    );
    var listens = false;
    // Deepest first: everything before the bar's listener is in the bar.
    for (final entry in result.path) {
      final target = entry.target;
      if (identical(target, bar)) break;
      // What listens inside the handle is the handle itself.
      if (target is RenderWindowDragThrough) return _Under.handle;
      if (target is RenderPointerListener || target is RenderEditable) {
        listens = true;
      }
    }
    return listens ? _Under.control : _Under.bar;
  }

  void _onDown(PointerDownEvent event) {
    _pointer = null;
    if (event.kind != PointerDeviceKind.mouse) return;
    if (event.buttons == kSecondaryMouseButton) {
      if (_underAt(event.position) != _Under.control) _chrome.showWindowMenu();
      return;
    }
    if (event.buttons != kPrimaryMouseButton) return;
    final under = _underAt(event.position);
    if (under == _Under.control) return;
    _pointer = event.pointer;
    _downAt = event.position;
    _onHandle = under == _Under.handle;
    _dragging = false;
  }

  void _onMove(PointerMoveEvent event) {
    final downAt = _downAt;
    if (event.pointer != _pointer || downAt == null || _dragging) return;
    if ((event.position - downAt).distance < WindowDragArea.dragSlop) return;
    _dragging = true;
    // The window manager moves the window from here to the release; the
    // runner hands Flutter the release first.
    _chrome.startDrag();
  }

  void _onUp(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    if (_dragging || _onHandle) {
      _dragging = false;
      _lastClickTime = null;
      return;
    }
    final lastTime = _lastClickTime;
    final lastAt = _lastClickAt;
    if (lastTime != null &&
        lastAt != null &&
        event.timeStamp - lastTime <= WindowDragArea.doubleClickTime &&
        (event.position - lastAt).distance <= WindowDragArea.doubleClickSlop) {
      _lastClickTime = null;
      _chrome.doubleClick();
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
  Widget build(BuildContext context) => Listener(
    key: _listenerKey,
    behavior: HitTestBehavior.translucent,
    onPointerDown: (e) {
      if (_chrome.state.value.custom) _onDown(e);
    },
    onPointerMove: _onMove,
    onPointerUp: _onUp,
    onPointerCancel: _onCancel,
    child: widget.child,
  );
}

/// A button the window can be dragged by: pressed and moved, the window
/// follows; pressed and released in place, the click is the button's. The
/// button must drop the click of a press that moved more than
/// [WindowDragArea.dragSlop].
class WindowDragThrough extends SingleChildRenderObjectWidget {
  const WindowDragThrough({super.key, required super.child});

  @override
  RenderWindowDragThrough createRenderObject(BuildContext context) =>
      RenderWindowDragThrough();
}

class RenderWindowDragThrough extends RenderProxyBox {}
