import Cocoa
import FlutterMacOS

/// The main window. The app draws its own title bar (spec
/// docs/superpowers/specs/2026-12-29-barra-unica-design.md): Flutter paints
/// under a transparent bar, and the traffic lights are macOS' own, with the
/// menu that opens when the pointer rests on the green one. The Dart side
/// (lib/core/window/) draws no − ◾ × here and only says where the lights go:
/// at the top of the Binario.
class MainFlutterWindow: NSWindow, NSWindowDelegate {
  /// `brainiac/window_chrome`, the same contract as the Linux runner
  /// (linux/runner/my_application.cc): state, startDrag, titleDoubleClick,
  /// minimize, toggleMaximize, close; maximizedChanged back to Dart. Of the
  /// Mac alone: placeLights.
  private var chromeChannel: FlutterMethodChannel?

  /// Whether there is a network (NetworkState.swift).
  private var networkState: NetworkState?

  /// The Core on the desktop (CoreWindow.swift).
  private var coreWindow: CoreWindow?

  /// Last zoom state sent to Dart, so a resize only speaks on a change.
  private var lastZoomed = false

  /// Centre of the yellow light, the middle one, from the window's top left
  /// corner; nil leaves the lights where macOS puts them. The space between
  /// them is macOS' own: 20 points up to macOS 15, 23 from macOS 26.
  private var lights: NSPoint?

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
      self.zoom(nil)
      result(nil)
    case "titleDoubleClick":
      titleDoubleClick()
      result(nil)
    case "placeLights":
      if let at = call.arguments as? [Double], at.count == 2 {
        lights = NSPoint(x: at[0], y: at[1])
      } else {
        lights = nil
      }
      placeLights()
      result(nil)
    case "close":
      result(nil)
      self.performClose(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// What System Settings, Desktop & Dock, say a double click on a title bar
  /// does: zoom (the default, and «Fill» of the newer systems), minimize, or
  /// nothing.
  private func titleDoubleClick() {
    switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
    case "None": break
    case "Minimize": self.miniaturize(nil)
    default: self.zoom(nil)
    }
  }

  /// Moves the three lights: macOS keeps them in a strip of its own at the
  /// top of the window, which grows until their middle is where the Binario
  /// wants it. macOS lays that strip out again at every resize, so this runs
  /// again too. In full screen the strip is the system's.
  private func placeLights() {
    guard !self.styleMask.contains(.fullScreen),
      let red = self.standardWindowButton(.closeButton),
      let yellow = self.standardWindowButton(.miniaturizeButton),
      let green = self.standardWindowButton(.zoomButton),
      let strip = red.superview?.superview
    else { return }
    guard let at = lights else { return }
    let step = yellow.frame.minX - red.frame.minX
    let height = 2 * at.y
    var room = strip.frame
    room.size.height = height
    room.origin.y = self.frame.height - height
    strip.frame = room
    var x = at.x - step - red.frame.width / 2
    for light in [red, yellow, green] {
      light.setFrameOrigin(
        NSPoint(x: x, y: (height - light.frame.height) / 2))
      x += step
    }
  }

  func windowDidExitFullScreen(_ notification: Notification) {
    placeLights()
  }

  func windowDidBecomeKey(_ notification: Notification) {
    placeLights()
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
    placeLights()
    reportZoom()
  }

  func windowDidEndLiveResize(_ notification: Notification) {
    reportZoom()
  }
}
