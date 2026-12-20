import 'package:flutter/widgets.dart';

import 'screen_capture.dart';
import 'window_chrome.dart';

/// Rounds the corners of the window the app draws itself (Linux, GTK bar
/// hidden by the runner): clips the whole app to a [radius] px rounded
/// rectangle. The runner makes the toplevel transparent
/// (linux/runner/my_application.cc, guarded by
/// test/linux/runner_window_chrome_test.dart), so the clipped corners show
/// the desktop.
///
/// No clip when the window keeps its system bar ([WindowChromeState.custom]
/// false: tests, Android, panel windows) or fills the screen
/// ([WindowChromeState.maximized]): a maximized window has square corners.
///
/// Inside the clip sits [AppScreenCapture]: the picture of the app a paired
/// computer may ask the phone for (`phone.screen`).
class WindowCorners extends StatelessWidget {
  final Widget child;

  /// Defaults to [WindowChrome.instance]; a test passes its own.
  final WindowChrome? chrome;

  /// Corner radius in logical pixels.
  static const double radius = 12;

  const WindowCorners({super.key, required this.child, this.chrome});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<WindowChromeState>(
      valueListenable: (chrome ?? WindowChrome.instance).state,
      builder: (context, s, child) {
        if (!s.custom || s.maximized) return child!;
        return ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: child,
        );
      },
      child: AppScreenCapture(child: child),
    );
  }
}
