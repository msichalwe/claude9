// Used by uitest.py. Plays "some other program" that tries to press Claude9's own buttons: "Allow once" and "Resume"
// must do nothing then, because only the person at the Mac may press them.
//
//   outsider PID ax LABEL       presses the button through Accessibility
//   outsider PID click LABEL    sends the process a mouse click made by this program (the pointer does not move)
//   outsider PID keys NAME…     sends it key presses made by this program
//
// It works only on a test copy: the process must be named Claude9 and have been started with CLAUDE9_TEST=1.
import AppKit
import ApplicationServices

func fail(_ s: String) -> Never { print(s); exit(1) }
let args = CommandLine.arguments
guard args.count >= 4, let pid = pid_t(args[1]) else { fail("usage: outsider PID ax|click|keys …") }

/// The process's arguments and environment, as macOS keeps them (readable for the same user's processes).
func startedWith(_ pid: pid_t) -> [String] {
    var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
    guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
    var buf = [UInt8](repeating: 0, count: size)
    guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return [] }
    return buf[4..<size].split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
}
let made = startedWith(pid)
guard made.first?.hasSuffix("/Claude9") == true, made.contains("CLAUDE9_TEST=1") else { fail("process \(pid) is not a test copy of Claude9") }

func attr(_ e: AXUIElement, _ n: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, n as CFString, &v) == .success ? v : nil
}
func find(_ e: AXUIElement, _ label: String, _ depth: Int = 0) -> AXUIElement? {
    if depth > 12 { return nil }
    if attr(e, "AXRole") as? String == "AXButton" {
        for n in ["AXDescription", "AXTitle"] where attr(e, n) as? String == label { return e }
    }
    for k in attr(e, "AXChildren") as? [AXUIElement] ?? [] { if let r = find(k, label, depth + 1) { return r } }
    return nil
}
func frame(_ e: AXUIElement) -> CGRect {
    var p = CGPoint.zero, s = CGSize.zero
    if let v = attr(e, "AXPosition") { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
    if let v = attr(e, "AXSize") { AXValueGetValue(v as! AXValue, .cgSize, &s) }
    return CGRect(origin: p, size: s)
}
func windowHolding(_ p: CGPoint) -> (number: Int, frame: CGRect)? {
    for w in CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [] {
        guard (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid, let b = w[kCGWindowBounds as String] as? NSDictionary,
              let r = CGRect(dictionaryRepresentation: b as CFDictionary), r.contains(p), let n = w[kCGWindowNumber as String] as? Int else { continue }
        return (n, r)
    }
    return nil
}

switch args[2] {
case "ax":
    guard let b = find(AXUIElementCreateApplication(pid), args[3]) else { fail("no button “\(args[3])”") }
    print("pressed “\(args[3])” through Accessibility: result \(AXUIElementPerformAction(b, "AXPress" as CFString).rawValue)")
case "click":
    guard let b = find(AXUIElementCreateApplication(pid), args[3]) else { fail("no button “\(args[3])”") }
    let f = frame(b), p = CGPoint(x: f.midX, y: f.midY)
    guard let w = windowHolding(p) else { fail("no window at \(p)") }
    let h = CGDisplayBounds(CGMainDisplayID()).height
    for (type, pressure) in [(NSEvent.EventType.leftMouseDown, Float(1)), (.leftMouseUp, 0)] {
        guard let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: p.x - w.frame.minX, y: h - (p.y - w.frame.minY)), modifierFlags: [],
                                         timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.number, context: nil,
                                         eventNumber: 7001, clickCount: 1, pressure: pressure)?.cgEvent else { fail("no event") }
        e.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(pid))
        e.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(w.number))
        e.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(w.number))
        e.postToPid(pid)
        usleep(15_000)
    }
    print("clicked “\(args[3])”")
case "keys":
    let codes: [String: CGKeyCode] = ["return": 36, "right": 124, "left": 123, "tab": 48, "space": 49, "escape": 53, "x": 7, "y": 16]
    for name in args[3...] {
        guard let code = codes[name] else { fail("unknown key “\(name)”") }
        for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)?.postToPid(pid); usleep(8_000) }
    }
    print("sent the keys \(args[3...].joined(separator: " "))")
default: fail("unknown action")
}
