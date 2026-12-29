import AppKit
let a = Array(CommandLine.arguments.dropFirst())
func n(_ i: Int) -> Double { Double(a[i])! }
func post(_ t: CGEventType, _ p: CGPoint, _ b: CGMouseButton = .left, clicks: Int64 = 1, dx: Double = 0, dy: Double = 0) {
  let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: b)
  e?.setIntegerValueField(.mouseEventClickState, value: clicks)
  e?.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx))
  e?.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy))
  e?.post(tap: .cghidEventTap)
}
switch a.first {
case "window":
  // the app's largest window on screen: x y w h
  let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
  var best = CGRect.zero
  for w in list where (w[kCGWindowOwnerName as String] as? String ?? "").lowercased().contains("brainiac") {
    guard let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b) else { continue }
    if r.width * r.height > best.width * best.height { best = r }
  }
  print(Int(best.minX), Int(best.minY), Int(best.width), Int(best.height))
case "all":
  let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
  for w in list { print(w[kCGWindowOwnerName as String] ?? "?", w[kCGWindowLayer as String] ?? "", (w[kCGWindowBounds as String] as? NSDictionary)?.description.replacingOccurrences(of: "\n", with: "") ?? "") }
case "move": post(.mouseMoved, CGPoint(x: n(1), y: n(2) + 3)); usleep(90_000); post(.mouseMoved, CGPoint(x: n(1), y: n(2)))
case "click", "double":
  let p = CGPoint(x: n(1), y: n(2))
  post(.mouseMoved, p); usleep(120_000)
  post(.leftMouseDown, p); usleep(40_000); post(.leftMouseUp, p)
  if a[0] == "double" { usleep(80_000); post(.leftMouseDown, p, clicks: 2); usleep(40_000); post(.leftMouseUp, p, clicks: 2) }
case "right":
  let p = CGPoint(x: n(1), y: n(2))
  post(.mouseMoved, p); usleep(120_000); post(.rightMouseDown, p, .right); usleep(60_000); post(.rightMouseUp, p, .right)
case "drag":
  let p = CGPoint(x: n(1), y: n(2)), q = CGPoint(x: n(3), y: n(4))
  post(.mouseMoved, p); usleep(150_000); post(.leftMouseDown, p); usleep(120_000)
  for i in 1...40 {
    let t = Double(i) / 40
    post(.leftMouseDragged, CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t), dx: (q.x - p.x) / 40, dy: (q.y - p.y) / 40)
    usleep(25_000)
  }
  usleep(300_000); post(.leftMouseUp, q)
case "esc":
  for d in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: d)?.post(tap: .cghidEventTap); usleep(60_000) }
default: print("?")
}
