import 'package:material_ui/material_ui.dart';

import 'window_chrome.dart';
import 'window_controls.dart';
import 'window_drag_area.dart';

export 'window_controls.dart' show WindowControls;

/// The first row of a page with no Isola (the first-run wizard): its own
/// [child], − ◾ × at the end, and everything a title bar does
/// ([WindowDragArea]). Every other page has an `IslandBar`.
///
/// Where the runner draws its own bar (tests, Android, detached windows)
/// there are no buttons and a drag moves nothing. On macOS the system keeps
/// its traffic lights at the left: no − ◾ ×, a gap for the lights.
class AppTitleBar extends StatelessWidget {
  final Widget child;

  /// The window behind the bar; [WindowChrome.instance] when null. A test
  /// seam.
  final WindowChrome? chrome;

  const AppTitleBar({super.key, required this.child, this.chrome});

  @override
  Widget build(BuildContext context) {
    final window = chrome ?? WindowChrome.instance;
    // The same tree with the bar on or off: the answer to [start] comes
    // after the first frame, and a header that changed place in the tree
    // would lose its state (an open menu, a picked target) right then.
    return WindowDragArea(
      chrome: window,
      child: Row(
        children: [
          // macOS: the traffic lights sit over the bar's left end.
          ValueListenableBuilder<WindowChromeState>(
            valueListenable: window.state,
            builder: (context, state, _) => SizedBox(
              key: const ValueKey('window.nativeInset'),
              width: state.custom && window.nativeControls
                  ? WindowChrome.nativeControlsInset
                  : 0,
            ),
          ),
          Expanded(child: child),
          ValueListenableBuilder<WindowChromeState>(
            valueListenable: window.state,
            builder: (context, state, _) =>
                state.custom && !window.nativeControls
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(4, 12, 12, 0),
                    child: WindowControls(
                      chrome: window,
                      maximized: state.maximized,
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}
