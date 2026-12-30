import Cocoa
import FlutterMacOS

/// The Core on the desktop of the Mac: a transparent panel above every app
/// and on every Space, with a Flutter engine of its own (spec
/// docs/superpowers/specs/2026-12-29-one-core-design.md). It passes the
/// app's frames to that engine and what is asked there back to the app; all
/// it knows itself is where a window goes and what of it answers a click.
///
/// `brainiac/control_center`, the names of
/// lib/features/dashboard/control_center/control_center_wire.dart.
///
/// Written on Linux, never opened on a Mac.
final class CoreWindow: NSObject {
  /// kCoreWindowSize in lib/features/companion/window/core_window_layout.dart.
  private static let size = NSSize(width: 620, height: 460)
  private static let channelName = "brainiac/control_center"

  private let app: FlutterMethodChannel
  private weak var mainWindow: NSWindow?
  private var panel: CorePanel?
  private var core: FlutterMethodChannel?
  private var lastFrame: String?
  private var hits: [NSRect] = []
  private var grab: NSPoint?
  private var monitors: [Any] = []

  init(messenger: FlutterBinaryMessenger, mainWindow: NSWindow) {
    app = FlutterMethodChannel(
      name: CoreWindow.channelName, binaryMessenger: messenger)
    self.mainWindow = mainWindow
    super.init()
    app.setMethodCallHandler { [weak self] call, result in
      self?.fromApp(call, result: result)
    }
  }

  // MARK: The app

  private func fromApp(_ call: FlutterMethodCall, result: FlutterResult) {
    switch call.method {
    case "panelReady":
      result(nil)
      app.invokeMethod("panelHost", arguments: true)
    case "core":
      result(nil)
      if let frame = call.arguments as? String { show(frame) }
    case "showMain":
      result(nil)
      showMain()
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func show(_ frame: String) {
    lastFrame = frame
    // Written by jsonEncode in the same build: no spaces.
    let on = frame.contains("\"on\":true")
    if on && panel == nil { create() }
    core?.invokeMethod("core", arguments: frame)
    guard let panel = panel else { return }
    if on {
      if !panel.isVisible { panel.orderFrontRegardless() }
    } else {
      panel.orderOut(nil)
    }
  }

  private func showMain() {
    guard let window = mainWindow else { return }
    if window.isMiniaturized { window.deminiaturize(nil) }
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }

  // MARK: The panel

  private func create() {
    let project = FlutterDartProject()
    project.dartEntrypointArguments = [
      "multi_window", "core", "{\"panel\":\"core\"}",
    ]
    let controller = FlutterViewController(project: project)
    controller.backgroundColor = .clear

    let area = NSScreen.screens.first?.visibleFrame ?? .zero
    let panel = CorePanel(
      contentRect: NSRect(
        x: area.maxX - CoreWindow.size.width, y: area.minY,
        width: CoreWindow.size.width, height: CoreWindow.size.height),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = .floating
    panel.collectionBehavior = [
      .canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle,
    ]
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.isExcludedFromWindowsMenu = true
    panel.ignoresMouseEvents = true
    // Seen once Dart has said where it goes: no jump at the start.
    panel.alphaValue = 0
    panel.contentViewController = controller
    panel.setContentSize(CoreWindow.size)
    self.panel = panel

    let channel = FlutterMethodChannel(
      name: CoreWindow.channelName,
      binaryMessenger: controller.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.fromCore(call, result: result)
    }
    core = channel
    watchPointer()
    NotificationCenter.default.addObserver(
      self, selector: #selector(screensChanged),
      name: NSApplication.didChangeScreenParametersNotification, object: nil)
  }

  private func fromCore(_ call: FlutterMethodCall, result: FlutterResult) {
    switch call.method {
    case "panelReady":
      report()
      if let frame = lastFrame { core?.invokeMethod("core", arguments: frame) }
    case "panelAction":
      app.invokeMethod("panelAction", arguments: call.arguments)
    case "coreMove":
      if let to = call.arguments as? [String: Double], let x = to["x"],
        let y = to["y"]
      {
        move(x: x, y: y)
      }
    case "coreDrag":
      drag(call.arguments as? String)
    case "coreHit":
      setHits(call.arguments as? [Double] ?? [])
    case "coreKeyboard":
      let wish = call.arguments as? [String: Bool] ?? [:]
      keyboard(on: wish["on"] == true, now: wish["now"] == true)
    case "showMain":
      showMain()
    default:
      result(FlutterMethodNotImplemented)
      return
    }
    result(nil)
  }

  // MARK: Where it is. Dart counts from the top left of the work area,
  // macOS from the bottom left of the main screen.

  private var area: NSRect {
    (panel?.screen ?? NSScreen.screens.first)?.visibleFrame ?? .zero
  }

  private func move(x: Double, y: Double) {
    guard let panel = panel else { return }
    let area = self.area
    panel.setFrameOrigin(
      NSPoint(x: area.minX + x, y: area.maxY - y - panel.frame.height))
    panel.alphaValue = 1
  }

  private func report() {
    guard let panel = panel else { return }
    let area = self.area
    core?.invokeMethod(
      "coreScreen",
      arguments: [
        "x": Double(panel.frame.minX - area.minX),
        "y": Double(area.maxY - panel.frame.maxY),
        "width": Double(area.width),
        "height": Double(area.height),
      ])
  }

  private func drag(_ phase: String?) {
    guard let panel = panel else { return }
    let mouse = NSEvent.mouseLocation
    switch phase {
    case "start":
      grab = NSPoint(
        x: mouse.x - panel.frame.minX, y: mouse.y - panel.frame.minY)
    case "move":
      guard let grab = grab else { return }
      panel.setFrameOrigin(NSPoint(x: mouse.x - grab.x, y: mouse.y - grab.y))
    default:
      grab = nil
      report()
    }
  }

  @objc private func screensChanged() { report() }

  // MARK: What answers a click. A window either takes the pointer or lets
  // it through, whole: it takes it only while the pointer is on something
  // drawn, so the desktop around her stays usable.

  private func setHits(_ flat: [Double]) {
    var rects: [NSRect] = []
    var i = 0
    while i + 3 < flat.count {
      let left = flat[i]
      let top = flat[i + 1]
      let width: Double = flat[i + 2] - left
      let height: Double = flat[i + 3] - top
      rects.append(NSRect(x: left, y: top, width: width, height: height))
      i += 4
    }
    hits = rects
    pointerMoved()
  }

  private func watchPointer() {
    let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
    if let m = NSEvent.addGlobalMonitorForEvents(
      matching: events, handler: { [weak self] _ in self?.pointerMoved() })
    {
      monitors.append(m)
    }
    if let m = NSEvent.addLocalMonitorForEvents(
      matching: events,
      handler: { [weak self] event in
        self?.pointerMoved()
        return event
      })
    {
      monitors.append(m)
    }
  }

  private func pointerMoved() {
    guard let panel = panel, panel.isVisible, grab == nil else { return }
    let mouse = NSEvent.mouseLocation
    let at = NSPoint(
      x: mouse.x - panel.frame.minX, y: panel.frame.maxY - mouse.y)
    let through = !hits.contains { $0.contains(at) }
    if panel.ignoresMouseEvents != through {
      panel.ignoresMouseEvents = through
    }
  }

  // MARK: The keyboard

  private func keyboard(on: Bool, now: Bool) {
    guard let panel = panel else { return }
    panel.takesKeyboard = on
    if on && now {
      panel.makeKeyAndOrderFront(nil)
    } else if !on && panel.isKeyWindow {
      // The one way to give the keyboard back to the app in use.
      panel.orderOut(nil)
      panel.orderFrontRegardless()
    }
  }

  /// The app's window is closing, and the app with it.
  func close() {
    monitors.forEach { NSEvent.removeMonitor($0) }
    monitors = []
    NotificationCenter.default.removeObserver(self)
    panel?.orderOut(nil)
    panel?.close()
  }
}

/// Takes the keyboard only while its panel is open, and never the place of
/// the app in use.
final class CorePanel: NSPanel {
  var takesKeyboard = false
  override var canBecomeKey: Bool { takesKeyboard }
  override var canBecomeMain: Bool { false }
}
