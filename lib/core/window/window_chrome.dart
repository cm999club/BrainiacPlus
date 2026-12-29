import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The smallest the desktop window can be dragged to, in logical pixels:
/// below that the pages overflow. The runners enforce it
/// (linux/runner/my_application.cc, macos/Runner/MainFlutterWindow.swift,
/// windows/runner/win32_window.cpp). The numbers are repeated there, and
/// test/core/window/min_window_size_guard_test.dart keeps them equal.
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

  /// The desktop keeps the window's buttons at the left (GNOME's
  /// `button-layout`): − ◾ × follow it. Linux only.
  final bool buttonsLeft;

  const WindowChromeState({
    required this.custom,
    required this.maximized,
    this.buttonsLeft = false,
  });

  static const off = WindowChromeState(custom: false, maximized: false);

  WindowChromeState copyWith({
    bool? custom,
    bool? maximized,
    bool? buttonsLeft,
  }) => WindowChromeState(
    custom: custom ?? this.custom,
    maximized: maximized ?? this.maximized,
    buttonsLeft: buttonsLeft ?? this.buttonsLeft,
  );

  @override
  bool operator ==(Object other) =>
      other is WindowChromeState &&
      other.custom == custom &&
      other.maximized == maximized &&
      other.buttonsLeft == buttonsLeft;

  @override
  int get hashCode => Object.hash(custom, maximized, buttonsLeft);
}

/// The window behind the app's own title bar, over `brainiac/window_chrome`
/// (linux/runner/my_application.cc, macos/Runner/MainFlutterWindow.swift,
/// windows/runner/window_chrome.cpp; specs 2026-11-06-app-title-bar-design.md
/// and 2026-12-29-barra-unica-design.md).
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

  /// The app rounds the corners of its window by itself on Linux, where the
  /// runner makes the window transparent; macOS and Windows round their own.
  bool get roundsCorners => platform == TargetPlatform.linux;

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
        buttonsLeft: reply['buttonsLeft'] == true,
      );
      // Said before the runner answered: it did not hear.
      final lights = _lights;
      if (lights != null) _sendLights(lights);
      final zone = _zone;
      if (zone != null) _sendZone(zone);
    } on MissingPluginException {
      // No runner behind the channel: the bar stays off.
    } on PlatformException {
      // Same: a runner that cannot answer draws its own bar.
    }
  }

  Future<void> _handle(MethodCall call) async {
    switch (call.method) {
      case 'maximizedChanged':
        state.value = state.value.copyWith(maximized: call.arguments == true);
      case 'buttonsLeftChanged':
        state.value = state.value.copyWith(buttonsLeft: call.arguments == true);
      case 'maximizeHovered':
        maximizeHovered.value = call.arguments == true;
    }
  }

  /// Hands the pointer to the window manager, which moves the window until
  /// the button is released. Call it while the button is still down.
  Future<void> startDrag() => _call('startDrag');

  Future<void> minimize() => _call('minimize');

  Future<void> toggleMaximize() => _call('toggleMaximize');

  /// A double click on the empty stretch of the bar: what the person chose
  /// for every title bar in the settings of macOS or of the Linux desktop
  /// (zoom, minimize, nothing); maximize or restore on Windows.
  Future<void> doubleClick() => _call('titleDoubleClick');

  /// The window's own menu under the pointer, as a secondary click on a
  /// title bar opens it (GNOME, Windows). Nothing on macOS, which has none.
  Future<void> showWindowMenu() async {
    if (!nativeControls) await _call('showWindowMenu');
  }

  /// Windows opens its layouts when the pointer rests on the maximize
  /// button, only if the window says that the point is that button: the
  /// runner has to know where the app draws it.
  bool get wantsMaximizeZone => platform == TargetPlatform.windows;

  /// The pointer is on the square. On Windows the system keeps the pointer
  /// for itself there, so the runner tells: the button lights from this.
  final ValueNotifier<bool> maximizeHovered = ValueNotifier(false);

  Object? _zoneOwner;
  Rect? _zone;

  /// [owner] draws the square at [zone] (logical pixels of the window), or
  /// no longer does (null). The last one to draw it wins: a page pushed
  /// above says its own before the one below takes its away.
  void maximizeZone(Object owner, Rect? zone) {
    if (zone == null) {
      if (!identical(owner, _zoneOwner)) return;
      _zoneOwner = null;
    } else {
      _zoneOwner = owner;
    }
    if (zone == _zone) return;
    _zone = zone;
    if (zone == null) maximizeHovered.value = false;
    _sendZone(zone);
  }

  void _sendZone(Rect? zone) => _call(
    'maximizeZone',
    zone == null ? null : [zone.left, zone.top, zone.width, zone.height],
  );

  Offset? _lights;

  /// Where the traffic lights of a Mac go: the centre of the first one, in
  /// logical pixels of the window; null puts them back where macOS wants
  /// them. The Binario keeps them at its top.
  void placeLights(Offset? at) {
    if (!nativeControls || at == _lights) return;
    _lights = at;
    _sendLights(at);
  }

  void _sendLights(Offset? at) =>
      _call('placeLights', at == null ? null : [at.dx, at.dy]);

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

  Future<void> _call(String method, [Object? arguments]) async {
    if (!state.value.custom) return;
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on PlatformException {
      // A drag with no press to start from, say: nothing moves, nothing
      // breaks. The next press starts over.
    } on MissingPluginException {
      // The runner went away under the bar.
    }
  }
}
