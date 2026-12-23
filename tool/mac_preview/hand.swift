// The hand and the eye of the Mac preview: finds a text on the screen
// (Vision) and clicks it, types, presses keys. Only for a throwaway Mac of
// GitHub Actions, never for a person's computer.
import AppKit
import Vision

func screen() -> CGImage? {
    let path = NSTemporaryDirectory() + "hand.png"
    let shot = Process()
    shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    shot.arguments = ["-x", path]
    try? shot.run()
    shot.waitUntilExit()
    return NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
}

/// Every text on the screen with its box, in points from the top left.
func texts() -> [(String, CGRect)] {
    guard let image = screen() else { return [] }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["it-IT", "en-US"]
    request.usesLanguageCorrection = false
    try? VNImageRequestHandler(cgImage: image).perform([request])
    let size = CGDisplayBounds(CGMainDisplayID()).size
    return (request.results ?? []).compactMap { found in
        guard let best = found.topCandidates(1).first else { return nil }
        let box = found.boundingBox
        return (best.string, CGRect(x: box.minX * size.width, y: (1 - box.maxY) * size.height,
                                    width: box.width * size.width, height: box.height * size.height))
    }
}

/// Keeps [mode] for the whole login session, not only while this runs.
func keepMode(_ display: CGDirectDisplayID, _ mode: CGDisplayMode) {
    var config: CGDisplayConfigRef?
    CGBeginDisplayConfiguration(&config)
    CGConfigureDisplayWithDisplayMode(config, display, mode, nil)
    CGCompleteDisplayConfiguration(config, .forSession)
}

func click(_ point: CGPoint) {
    let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseUp]
    for type in types {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
            .post(tap: .cghidEventTap)
        usleep(120_000)
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "list":
    for (text, box) in texts() { print(Int(box.midX), Int(box.midY), text) }
case "click":
    // click <text> [which, from 0; -1 = the last]
    let wanted = arguments[1].lowercased()
    let found = texts().filter { $0.0.lowercased().contains(wanted) }
    let which = arguments.count > 2 ? Int(arguments[2])! : 0
    let index = which < 0 ? found.count + which : which
    guard found.indices.contains(index) else { print("not found:", arguments[1]); exit(1) }
    click(CGPoint(x: found[index].1.midX, y: found[index].1.midY))
    print("clicked", found[index].0, found[index].1)
case "at":
    click(CGPoint(x: Double(arguments[1])!, y: Double(arguments[2])!))
case "scroll":
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
            mouseCursorPosition: CGPoint(x: Double(arguments[1])!, y: Double(arguments[2])!),
            mouseButton: .left)?.post(tap: .cghidEventTap)
    for _ in 0..<abs(Int(arguments[3])!) {
        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                wheel1: Int(arguments[3])! > 0 ? -40 : 40, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
        usleep(25_000)
    }
case "type":
    for character in arguments[1] {
        let units = Array(String(character).utf16)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
            event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            event?.post(tap: .cghidEventTap)
        }
        usleep(35_000)
    }
case "key":
    // key <virtual code> [cmd]
    let command = arguments.contains("cmd")
    func press(_ code: CGKeyCode, _ down: Bool, _ flags: CGEventFlags) {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
        usleep(70_000)
    }
    if command { press(55, true, .maskCommand) }
    press(CGKeyCode(arguments[1])!, true, command ? .maskCommand : [])
    press(CGKeyCode(arguments[1])!, false, command ? .maskCommand : [])
    if command { press(55, false, []) }
case "widen":
    // The largest screen of this virtual Mac, up to 1920 points.
    let display = CGMainDisplayID()
    let all = CGDisplayCopyAllDisplayModes(display, nil) as? [CGDisplayMode] ?? []
    print(all.map { "\($0.width)x\($0.height)" }.joined(separator: " "))
    if let best = all.filter({ $0.width <= 1920 }).max(by: { $0.width * $0.height < $1.width * $1.height }) {
        print("chosen", best.width, best.height)
        keepMode(display, best)
    }
default:
    print("list | click | at | scroll | type | key | widen")
}
