import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../window/window_chrome.dart';
import '../../window/window_controls.dart';
import '../glass/glass_kit.dart' show glassTheme;
import 'bar_glass.dart';
import 'bar_metrics.dart';
import 'rail_frame.dart';

/// The free part of the window, between the Binario and − ◾ ×.
typedef BarRoom = ({double left, double right, double bottom, Size window});

/// Opens a piece of the bar over the page: the Isola's menu, the Core. The
/// page behind goes dim, but the Binario and − ◾ × stay lit and at hand:
/// nothing the bar opens ever covers them.
///
/// A route pushed on the navigator, not an overlay: from here one opens
/// dialogs, and Esc and a click outside close it like every dialog.
Future<void> showBarPanel(
  BuildContext context, {
  required String label,
  required ModalRoute<dynamic>? page,
  required Positioned Function(BuildContext context, BarRoom room) builder,
  Alignment growsFrom = Alignment.topCenter,
  WindowChrome? chrome,
  String? name,
}) {
  final window = chrome ?? WindowChrome.instance;
  final railed = RailFrame.isShown(context);
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: label,
    barrierColor: const Color(0x8F07040F),
    routeSettings: RouteSettings(name: name),
    transitionDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200),
    pageBuilder: (context, animation, _) => ValueListenableBuilder(
      valueListenable: window.state,
      builder: (context, state, _) {
        const m = BarMetrics.margin;
        final size = MediaQuery.sizeOf(context);
        final buttons = state.custom && !window.nativeControls;
        final beside = buttons ? WindowControls.width + m : 0.0;
        final lights = state.custom && window.nativeControls && !railed
            ? WindowChrome.nativeControlsInset
            : 0.0;
        final start = m + (railed ? BarMetrics.railInset : 0) + lights;
        final panel = builder(context, (
          left: start + (state.buttonsLeft ? beside : 0),
          right: size.width - m - (state.buttonsLeft ? 0 : beside),
          bottom: size.height - m,
          window: size,
        ));
        return Stack(
          children: [
            Positioned(
              left: panel.left,
              top: panel.top,
              right: panel.right,
              bottom: panel.bottom,
              width: panel.width,
              height: panel.height,
              child: ScaleTransition(
                alignment: growsFrom,
                scale: animation.drive(
                  Tween(
                    begin: .94,
                    end: 1.0,
                  ).chain(CurveTween(curve: Curves.easeOutCubic)),
                ),
                child: panel.child,
              ),
            ),
            if (railed) RailPlace(route: page),
            if (buttons)
              Positioned(
                top: m + (BarMetrics.height - WindowControls.height) / 2,
                left: state.buttonsLeft ? start : null,
                right: state.buttonsLeft ? null : m,
                child: WindowControls(
                  chrome: window,
                  maximized: state.maximized,
                  left: state.buttonsLeft,
                ),
              ),
          ],
        );
      },
    ),
    transitionBuilder: (context, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
  );
}

/// The glass a panel of the bar is made of: darker than the closed pieces,
/// because it is read. The focus stays inside it, or the keyboard would go
/// on driving the page behind.
class BarSheet extends StatelessWidget {
  final double radius;
  final EdgeInsets padding;
  final Widget child;

  const BarSheet({
    super.key,
    required this.child,
    this.radius = BarMetrics.panelRadius,
    this.padding = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) => FocusScope(
    autofocus: true,
    child: Theme(
      data: glassTheme(Theme.of(context)),
      child: BarGlass(
        radius: radius,
        depth: 7,
        night: .97,
        padding: padding,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(math.max(0, radius - 4)),
          child: Material(type: MaterialType.transparency, child: child),
        ),
      ),
    ),
  );
}

/// A heading inside a panel of the bar.
class BarLabel extends StatelessWidget {
  final String text;

  const BarLabel(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        color: Color(0xFFC9B5FF),
        fontSize: 12.5,
        height: 1.3,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

/// A field of a panel of the bar: dark, round, with its sign in front and
/// what sends it at the end.
class BarField extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hint;
  final IconData? icon;
  final Widget? trailing;
  final ValueChanged<String>? onChanged;
  final VoidCallback onSubmitted;
  final int maxLines;

  const BarField({
    super.key,
    required this.controller,
    required this.hint,
    required this.onSubmitted,
    this.focusNode,
    this.icon,
    this.trailing,
    this.onChanged,
    this.maxLines = 1,
  });

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 48),
    padding: EdgeInsets.only(left: icon == null ? 18 : 14, right: 4),
    decoration: BoxDecoration(
      color: const Color(0xB80A041C),
      borderRadius: BorderRadius.circular(BarMetrics.cardRadius),
      border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
    ),
    child: Row(
      children: [
        if (icon case final icon?) ...[
          Icon(icon, size: 18, color: const Color(0xFFC9B5FF)),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.enter): onSubmitted,
              const SingleActivator(LogicalKeyboardKey.numpadEnter):
                  onSubmitted,
            },
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              onChanged: onChanged,
              minLines: 1,
              maxLines: maxLines,
              cursorColor: Colors.white,
              style: const TextStyle(color: Colors.white, fontSize: 14.5),
              decoration: InputDecoration(
                hintText: hint,
                hintMaxLines: 1,
                hintStyle: TextStyle(
                  color: Colors.white.withValues(alpha: 0.72),
                  fontSize: 14.5,
                ),
                filled: false,
                isDense: true,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 13),
              ),
            ),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

/// An icon button of the bar with its name in the label: on Linux Orca reads
/// labels, not tooltips.
class BarIconButton extends StatelessWidget {
  final String name;
  final Widget icon;
  final VoidCallback? onPressed;
  final ButtonStyle? style;

  const BarIconButton({
    super.key,
    required this.name,
    required this.icon,
    required this.onPressed,
    this.style,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    enabled: onPressed != null,
    label: name,
    onTap: onPressed,
    excludeSemantics: true,
    child: IconButton(
      tooltip: name,
      onPressed: onPressed,
      icon: icon,
      color: Colors.white,
      style: style,
    ),
  );
}
