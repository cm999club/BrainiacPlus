import Cocoa
import FlutterMacOS

/// The main window. The app draws its own title bar (spec
/// docs/superpowers/specs/2026-11-06-app-title-bar-design.md, «macOS»):
/// Flutter paints under a transparent bar, and the native traffic lights
/// stay where macOS puts them, at the top left. The Dart bar
/// (lib/core/window/app_title_bar.dart) draws no − □ × here and leaves
/// room for the lights.
///
/// Written on Linux, never built or run: there is no Mac to try it on.
class MainFlutterWindow: NSWindow, NSWindowDelegate {
  /// `brainiac/window_chrome`, the same contract as the Linux runner
  /// (linux/runner/my_application.cc): state, startDrag, minimize,
  /// toggleMaximize, close; maximizedChanged back to Dart.
  private var chromeChannel: FlutterMethodChannel?

  /// Whether there is a network (NetworkState.swift).
  private var networkState: NetworkState?

  /// The Core on the desktop (CoreWindow.swift).
  private var coreWindow: CoreWindow?

  /// Last zoom state sent to Dart, so a resize only speaks on a change.
  private var lastZoomed = false

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    // Flutter draws under the bar; the traffic lights stay.
    self.titlebarAppearsTransparent = true
    self.titleVisibility = .hidden
    self.styleMask.insert(.fullSizeContentView)
    self.title = "BrainiacPlus"

    let channel = FlutterMethodChannel(
      name: "brainiac/window_chrome",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    chromeChannel = channel
    networkState = NetworkState(
      messenger: flutterViewController.engine.binaryMessenger)
    coreWindow = CoreWindow(
      messenger: flutterViewController.engine.binaryMessenger,
      mainWindow: self)
    self.delegate = self
    lastZoomed = self.isZoomed

    // Cannot be dragged smaller than 800x600 (below that the pages
    // overflow). Same numbers as linux/runner/my_application.cc and
    // kMinWindowWidth/Height in lib/core/window/window_chrome.dart.
    self.contentMinSize = NSSize(width: 800, height: 600)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }

  private func handle(_ call: FlutterMethodCall, result: FlutterResult) {
    switch call.method {
    case "state":
      result(["custom": true, "maximized": self.isZoomed])
    case "startDrag":
      // The Flutter view sits under the transparent bar and takes the
      // mouse-down, so macOS never starts a title bar drag by itself. The
      // event being handled when Dart asks is the drag that crossed the
      // slop: the window follows it until the button is released.
      guard let event = self.currentEvent ?? NSApp.currentEvent else {
        result(
          FlutterError(
            code: "no_press", message: "No mouse event to drag from",
            details: nil))
        return
      }
      self.performDrag(with: event)
      result(nil)
    case "minimize":
      self.miniaturize(nil)
      result(nil)
    case "toggleMaximize":
      // A double click on the bar: «zoom», as the green light does.
      self.zoom(nil)
      result(nil)
    case "close":
      result(nil)
      self.performClose(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func reportZoom() {
    let zoomed = self.isZoomed
    if zoomed == lastZoomed { return }
    lastZoomed = zoomed
    chromeChannel?.invokeMethod("maximizedChanged", arguments: zoomed)
  }

  /// The app ends with its last window: the Core must not be that one.
  func windowWillClose(_ notification: Notification) {
    coreWindow?.close()
  }

  func windowDidResize(_ notification: Notification) {
    reportZoom()
  }

  func windowDidEndLiveResize(_ notification: Notification) {
    reportZoom()
  }
}
