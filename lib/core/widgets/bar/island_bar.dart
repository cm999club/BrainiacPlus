import 'dart:math' as math;

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/app_icons.dart';
import '../../window/page_title.dart';
import '../../window/window_chrome.dart';
import '../../window/window_controls.dart';
import '../../window/window_drag_area.dart';
import 'bar_glass.dart';
import 'bar_metrics.dart';
import 'bar_panel.dart';
import 'island_menu.dart';
import 'rail_frame.dart';

/// Something to do on this page, written in the open Isola: a project's
/// «Compila», «Test», «Apri nel browser».
class IslandCommand {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// The one that matters now: lit.
  final bool primary;

  const IslandCommand({
    required this.icon,
    required this.label,
    required this.onTap,
    this.primary = false,
  });
}

/// The first row of every page: the Isola, which says where you are and what
/// you can do here; the page's own [actions] in a piece of glass beside it;
/// − ◾ × in the corner. What is left of the row moves the window
/// ([WindowDragArea]).
///
/// The Isola opens downwards ([showIslandMenu]) with every section of the
/// app and the page's [commands]: it is what the hamburger was. Where you go
/// is the Binario's (`AppRail`), at the left of the page.
///
/// **Without Riverpod, on purpose**: it is the header of every page, and the
/// tests of those pages mount a bare `MaterialApp` with no `ProviderScope`.
class IslandBar extends StatefulWidget {
  /// The page's name, in the words of the menu: it is the page's heading
  /// ([PageTitle]).
  final String title;

  /// Drawn in place of [title], which stays what a screen reader hears.
  final Widget? titleFace;

  /// A second line, quieter: what kind of project, which computer.
  final String? subtitle;

  /// What a screen reader and the pointer get in place of [subtitle], where
  /// the line is a short form.
  final String? subtitleSpoken;

  /// Beside the title, after a thin line: «1 agente aspetta te».
  final Widget? status;

  /// The sign of the page: its icon, the project's logo.
  final Widget? leading;

  /// Inside the Isola, before the arrow: «Avvia», «Ferma».
  final List<Widget> inside;

  /// In their own piece of glass, at the right.
  final List<Widget> actions;

  final List<IslandCommand> commands;

  /// ‹. Null: back to the page under this one, when there is one.
  final VoidCallback? onBack;

  /// The window behind the bar; [WindowChrome.instance] when null. A test
  /// seam.
  final WindowChrome? chrome;

  const IslandBar({
    super.key,
    required this.title,
    this.titleFace,
    this.subtitle,
    this.subtitleSpoken,
    this.status,
    this.leading,
    this.inside = const [],
    this.actions = const [],
    this.commands = const [],
    this.onBack,
    this.chrome,
  });

  /// Opens the Isola of the page on screen, with its own commands: Ctrl+B,
  /// a command from outside. With no Isola on screen it opens alone.
  static Future<void> openCurrent(BuildContext context) {
    for (final state in _IslandBarState._mounted.reversed) {
      if (state.mounted && (ModalRoute.isCurrentOf(state.context) ?? true)) {
        return state._open();
      }
    }
    return showIslandMenu(context);
  }

  @override
  State<IslandBar> createState() => _IslandBarState();
}

class _IslandBarState extends State<IslandBar> {
  static final List<_IslandBarState> _mounted = [];

  WindowChrome get _chrome => widget.chrome ?? WindowChrome.instance;

  /// The bar as the page last built it: the open Isola follows it.
  late final _live = ValueNotifier<IslandBar>(widget);

  @override
  void initState() {
    super.initState();
    _mounted.add(this);
  }

  @override
  void didUpdateWidget(IslandBar old) {
    super.didUpdateWidget(old);
    // After the frame: the open Isola is in another route, and may not
    // rebuild while this one builds.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _live.value = widget;
    });
  }

  @override
  void dispose() {
    _mounted.remove(this);
    super.dispose();
  }

  Future<void> _open() => showIslandMenu(context, bar: _live, chrome: _chrome);

  @override
  Widget build(BuildContext context) {
    final railed = RailFrame.isShown(context);
    return WindowDragArea(
      chrome: _chrome,
      child: ValueListenableBuilder<WindowChromeState>(
        valueListenable: _chrome.state,
        // The room of the Binario, for a page that hands the bar to its
        // `Scaffold`; inside the page's own SafeArea it is already gone.
        builder: (context, window, _) => SafeArea(
          bottom: false,
          child: _BarLayout(
            // A Mac's lights sit at the top of the Binario; with no Binario,
            // over the left end of this row.
            leftInset: window.custom && _chrome.nativeControls && !railed
                ? WindowChrome.nativeControlsInset
                : 0,
            windowAtLeft: window.buttonsLeft,
            children: [
              Island(bar: widget, onToggle: _open),
              widget.actions.isEmpty
                  ? const SizedBox.shrink()
                  : BarGlass(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: widget.actions,
                        ),
                      ),
                    ),
              window.custom && !_chrome.nativeControls
                  ? WindowControls(
                      chrome: _chrome,
                      maximized: window.maximized,
                      left: window.buttonsLeft,
                    )
                  : const SizedBox.shrink(),
            ],
          ),
        ),
      ),
    );
  }
}

/// The capsule itself, closed or as the head of the open menu.
class Island extends StatefulWidget {
  final IslandBar bar;
  final VoidCallback onToggle;

  /// The head of the open Isola: the arrow points up, no glass of its own.
  final bool open;

  const Island({
    super.key,
    required this.bar,
    required this.onToggle,
    this.open = false,
  });

  @override
  State<Island> createState() => _IslandState();
}

class _IslandState extends State<Island> {
  bool _hovered = false;
  bool _focused = false;
  final _node = FocusNode(debugLabel: 'island');

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  Offset? _downAt;

  static const _title = TextStyle(
    color: Colors.white,
    fontSize: 15,
    fontWeight: FontWeight.w700,
    height: 1.2,
  );

  /// Heard on its own, like the page's name: the button around it says only
  /// what it opens.
  Widget _line(String line, String? spoken) {
    final text = Text(
      line,
      key: const ValueKey('island.line'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      semanticsLabel: spoken,
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.78),
        fontSize: 11.5,
        height: 1.3,
      ),
    );
    return Semantics(
      container: true,
      child: spoken == null
          ? text
          : Tooltip(message: spoken, excludeFromSemantics: true, child: text),
    );
  }

  /// Opens the Isola where a press stays, and leaves one that moves to the
  /// window ([WindowDragThrough]).
  Widget _pressable(Widget child) => WindowDragThrough(
    child: Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) =>
          _downAt = e.buttons == kPrimaryButton ? e.position : null,
      onPointerUp: (e) {
        final at = _downAt;
        _downAt = null;
        if (at != null &&
            (e.position - at).distance < WindowDragArea.dragSlop) {
          widget.onToggle();
        }
      },
      onPointerCancel: (_) => _downAt = null,
      child: child,
    ),
  );

  Widget _name(BuildContext context) {
    final bar = widget.bar;
    final face =
        bar.titleFace ??
        Text(
          bar.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _title,
        );
    // The page's heading is the closed one; the open Isola is a menu.
    return widget.open ? face : PageTitle(child: face);
  }

  @override
  Widget build(BuildContext context) {
    final bar = widget.bar;
    final t = context.l10n;
    final canPop = ModalRoute.of(context)?.canPop ?? false;
    final back = widget.open
        ? null
        : bar.onBack ??
              (canPop ? () => Navigator.of(context).maybePop() : null);

    // The name is the button that opens the Isola, and a handle of the
    // window: a press that moves drags, one that stays opens.
    final handle = FocusableActionDetector(
      focusNode: _node,
      mouseCursor: SystemMouseCursors.click,
      onShowHoverHighlight: (on) => setState(() => _hovered = on),
      onShowFocusHighlight: (on) => setState(() => _focused = on),
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onToggle();
            return null;
          },
        ),
      },
      child: Semantics(
        container: true,
        button: true,
        expanded: widget.open,
        label: widget.open ? t.barCloseIsland : t.barOpenIsland,
        onTap: widget.onToggle,
        child: _pressable(
          Container(
            constraints: const BoxConstraints(minHeight: 48),
            // Closed, the whole piece lights up; open, the name does.
            foregroundDecoration: widget.open && _focused
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(
                      BarMetrics.buttonRadius,
                    ),
                    border: Border.all(color: Colors.white, width: 2),
                  )
                : null,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (bar.leading case final leading?) ...[
                  IconTheme.merge(
                    data: const IconThemeData(
                      size: 20,
                      color: Color(0xFFC9B5FF),
                    ),
                    child: leading,
                  ),
                  const SizedBox(width: 10),
                ],
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _name(context),
                      if (bar.subtitle case final line? when line.isNotEmpty)
                        _line(line, bar.subtitleSpoken),
                    ],
                  ),
                ),
                if (bar.status case final status?) ...[
                  Container(
                    width: 1,
                    height: 18,
                    margin: const EdgeInsets.symmetric(horizontal: 12),
                    color: Colors.white.withValues(alpha: 0.2),
                  ),
                  Flexible(child: status),
                ],
              ],
            ),
          ),
        ),
      ),
    );

    // What says where you are at the left, what does something at the right:
    // the room the minimum width leaves goes between them.
    final where = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (back != null)
          BarIconButton(
            name: t.ctBackEsc,
            onPressed: back,
            icon: const Icon(AppIcons.chevronLeft, size: 20),
            style: _round,
          )
        else
          const SizedBox(width: 14),
        Flexible(child: handle),
        const SizedBox(width: 10),
      ],
    );
    final row = Row(
      mainAxisSize: widget.open ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(child: where),
        for (final w in bar.inside) ...[w, const SizedBox(width: 6)],
        // For the mouse: the name beside it is the same button, and it is
        // the one the keyboard and a screen reader stop at.
        ExcludeSemantics(
          child: ExcludeFocus(
            child: IconButton(
              key: const ValueKey('island.toggle'),
              tooltip: widget.open ? t.barCloseIsland : t.barOpenIsland,
              onPressed: widget.onToggle,
              icon: Icon(
                widget.open ? AppIcons.chevronUp : AppIcons.chevronDown,
                size: 18,
              ),
              color: Colors.white,
              style: _round,
            ),
          ),
        ),
      ],
    );
    // The bare glass between the name and the arrow opens it too: to the hand
    // the whole piece is one button.
    final whole = Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            child: _pressable(const SizedBox.expand()),
          ),
        ),
        row,
      ],
    );
    if (widget.open) return whole;
    return BarGlass(
      padding: const EdgeInsets.all(4),
      bright: _hovered || _focused,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 212),
        child: whole,
      ),
    );
  }

  static final _round = ButtonStyle(
    fixedSize: const WidgetStatePropertyAll(Size.square(44)),
    padding: const WidgetStatePropertyAll(EdgeInsets.zero),
    visualDensity: VisualDensity.standard,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(BarMetrics.buttonRadius),
      ),
    ),
    overlayColor: WidgetStatePropertyAll(Colors.white.withValues(alpha: 0.12)),
  );
}

/// Places the three pieces: the window's buttons in their corner, the
/// actions beside them, the Isola in the middle of the room between the
/// Binario and the buttons, moved only as much as the actions ask. Where the
/// actions would squeeze the Isola under [minIsland] they go on a line of
/// their own.
class _BarLayout extends MultiChildRenderObjectWidget {
  const _BarLayout({
    required super.children,
    required this.leftInset,
    required this.windowAtLeft,
  }) : assert(children.length == 3);

  final double leftInset;
  final bool windowAtLeft;

  @override
  RenderIslandBar createRenderObject(BuildContext context) =>
      RenderIslandBar(leftInset: leftInset, windowAtLeft: windowAtLeft);

  @override
  void updateRenderObject(BuildContext context, RenderIslandBar renderObject) =>
      renderObject
        ..leftInset = leftInset
        ..windowAtLeft = windowAtLeft;
}

class _Slot extends ContainerBoxParentData<RenderBox> {}

class RenderIslandBar extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _Slot>,
        RenderBoxContainerDefaultsMixin<RenderBox, _Slot> {
  RenderIslandBar({required double leftInset, required bool windowAtLeft})
    : _leftInset = leftInset,
      _windowAtLeft = windowAtLeft;

  /// The Isola is never squeezed below this beside the actions.
  static const double minIsland = 280;

  double _leftInset;
  set leftInset(double value) {
    if (value == _leftInset) return;
    _leftInset = value;
    markNeedsLayout();
  }

  bool _windowAtLeft;
  set windowAtLeft(bool value) {
    if (value == _windowAtLeft) return;
    _windowAtLeft = value;
    markNeedsLayout();
  }

  /// True after a layout that kept the actions on the first line.
  bool get oneLine => _oneLine;
  bool _oneLine = true;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _Slot) child.parentData = _Slot();
  }

  @override
  void performLayout() {
    const m = BarMetrics.margin;
    const h = BarMetrics.height;
    final island = firstChild!;
    final actions = childAfter(island)!;
    final window = childAfter(actions)!;
    void put(RenderBox box, double x, double y) =>
        (box.parentData! as _Slot).offset = Offset(x, y);

    final width = constraints.maxWidth;
    var left = m + _leftInset;
    var right = width - m;
    window.layout(const BoxConstraints(), parentUsesSize: true);
    if (window.size.width > 0) {
      if (_windowAtLeft) {
        put(window, left, m);
        left += window.size.width + m;
      } else {
        put(window, right - window.size.width, m);
        right -= window.size.width + m;
      }
    } else {
      put(window, 0, 0);
    }

    actions.layout(
      BoxConstraints(maxWidth: math.max(0, width - 2 * m)),
      parentUsesSize: true,
    );
    final aside = actions.size.width > 0 ? actions.size.width + m : 0.0;
    _oneLine = aside == 0 || right - left - aside >= minIsland;
    final room = math.max(0.0, right - left - (_oneLine ? aside : 0));
    island.layout(BoxConstraints(maxWidth: room), parentUsesSize: true);
    final x = ((left + right - island.size.width) / 2).clamp(
      left,
      math.max(left, left + room - island.size.width),
    );
    put(island, x.toDouble(), m + (h - island.size.height) / 2);

    var height = m + h;
    if (_oneLine) {
      put(
        actions,
        right - actions.size.width,
        m + (h - actions.size.height) / 2,
      );
    } else {
      put(actions, (width - actions.size.width) / 2, height + 8);
      height += 8 + actions.size.height;
    }
    size = constraints.constrain(
      Size(width, height + BarMetrics.rowHeight - m - h),
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
}
