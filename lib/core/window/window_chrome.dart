import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The smallest the desktop window can be dragged to, in logical pixels:
/// below that the pages overflow. The runners enforce it
/// (linux/runner/my_application.cc, macos/Runner/MainFlutterWindow.swift);
/// there is no Windows runner. The numbers are repeated there, and
/// test/core/window/min_window_size_guard_test.dart keeps the three equal.
const double kMinWindowWidth = 800;
const double kMinWindowHeight = 600;

/// What the title bar the app draws needs to know about its window.
@immutable
class WindowChromeState {
  /// The runner hid GTK's bar: the app's first row is the window's title
  /// bar, and − □ × are drawn there. False in tests, on Android and in the
  /// detached panel windows, which keep their own bar.
  final bool custom;

  /// The window fills the screen: the middle button restores it.
  final bool maximized;

  const WindowChromeState({required this.custom, required this.maximized});

  static const off = WindowChromeState(custom: false, maximized: false);

  WindowChromeState copyWith({bool? custom, bool? maximized}) =>
      WindowChromeState(
        custom: custom ?? this.custom,
        maximized: maximized ?? this.maximized,
      );

  @override
  bool operator ==(Object other) =>
      other is WindowChromeState &&
      other.custom == custom &&
      other.maximized == maximized;

  @override
  int get hashCode => Object.hash(custom, maximized);
}

/// The window behind the app's own title bar, over `brainiac/window_chrome`
/// (linux/runner/my_application.cc, macos/Runner/MainFlutterWindow.swift;
/// spec 2026-11-06-app-title-bar-design.md).
///
/// **Without Riverpod, on purpose**, like `SidebarButton`: the bar is the
/// header of every page, and the tests of those pages mount a bare
/// `MaterialApp` with no `ProviderScope`. One instance for the app
/// ([instance]); a test makes its own with a mocked channel.
///
/// [start] asks the runner once, the first time a bar is built. With no
/// runner to answer (tests, Android, a detached window's engine) the state
/// stays [WindowChromeState.off] and no bar draws a button.
class WindowChrome {
  final MethodChannel _channel;

  /// Whose window this is: on macOS the system keeps its traffic lights
  /// (macos/Runner/MainFlutterWindow.swift), anywhere else the bar draws
  /// − □ ×. Injected so a test covers both; the app reads
  /// [defaultTargetPlatform].
  final TargetPlatform platform;

  WindowChrome({MethodChannel? channel, TargetPlatform? platform})
    : _channel = channel ?? const MethodChannel('brainiac/window_chrome'),
      platform = platform ?? defaultTargetPlatform;

  /// macOS draws the window's buttons itself, at the left of the bar: the
  /// app draws none and leaves them [nativeControlsInset].
  bool get nativeControls => platform == TargetPlatform.macOS;

  /// Room for the traffic lights: three 12 px lights, their gaps and the
  /// margin macOS gives them, ≈ 70 px.
  static const double nativeControlsInset = 72;

  static WindowChrome instance = WindowChrome();

  final ValueNotifier<WindowChromeState> state = ValueNotifier(
    WindowChromeState.off,
  );

  Future<void>? _started;

  /// Asks the runner how the window is drawn. Idempotent: every bar calls
  /// it, one question goes out.
  Future<void> start() => _started ??= _start();

  Future<void> _start() async {
    _channel.setMethodCallHandler(_handle);
    try {
      final reply = await _channel.invokeMapMethod<String, Object?>('state');
      if (reply == null) return;
      state.value = WindowChromeState(
        custom: reply['custom'] == true,
        maximized: reply['maximized'] == true,
      );
    } on MissingPluginException {
      // No runner behind the channel: the bar stays off.
    } on PlatformException {
      // Same: a runner that cannot answer draws its own bar.
    }
  }

  Future<void> _handle(MethodCall call) async {
    if (call.method == 'maximizedChanged') {
      state.value = state.value.copyWith(maximized: call.arguments == true);
    }
  }

  /// Hands the pointer to the window manager, which moves the window until
  /// the button is released. Call it while the button is still down.
  Future<void> startDrag() => _call('startDrag');

  Future<void> minimize() => _call('minimize');

  Future<void> toggleMaximize() => _call('toggleMaximize');

  /// The same road as the window manager's X: the «Chiudere BrainiacPlus?»
  /// dialog when there is a tray, a plain close without.
  Future<void> close() => _call('close');

  /// Puts the app on the left half of its screen and the web window
  /// [browserHandle] (the `GtkWindow*` from `desktop_webview_window`) on the
  /// right half, then brings the web window forward. False when the runner
  /// cannot (no custom chrome, an unknown window, another platform). On
  /// Wayland the compositor places the windows: they only take the sizes.
  Future<bool> tileWithBrowser(int browserHandle) async {
    if (!state.value.custom || browserHandle == 0) return false;
    try {
      final tiled = await _channel.invokeMethod<bool>('tileWithBrowser', {
        'browser': browserHandle,
      });
      return tiled ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> _call(String method) async {
    if (!state.value.custom) return;
    try {
      await _channel.invokeMethod<void>(method);
    } on PlatformException {
      // A drag with no press to start from, say: nothing moves, nothing
      // breaks. The next press starts over.
    } on MissingPluginException {
      // The runner went away under the bar.
    }
  }
}
