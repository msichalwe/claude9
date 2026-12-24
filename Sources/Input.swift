import AppKit
import ApplicationServices
import Darwin

/// Carried by every event Claude9 creates.
let c9EventTag: Int64 = 0x4339

/// Set by everything that changes something outside Claude9: an Accessibility action or attribute, a pointer
/// or key event, opening an app. The tool dispatcher clears and reads it while it holds the action lock, to
/// know whether a step that failed had already done part of its work.
var actedSinceMark = false

/// Text that goes out as key events must be plain text: a Tab would move the keyboard focus to the next
/// control, and a control character would be pressed as a key. Returns what is wrong, or nil.
func keyTextProblem(_ s: String) -> String? {
    for u in s.unicodeScalars {
        if u.value == 0x09 { return "a Tab" }
        if u.value == 0x0A || u.value == 0x0D { return "a line break" }
        if u.value < 0x20 || u.value == 0x7F || (0xF700...0xF7FF).contains(u.value) {      // the last range: arrow and function keys
            return "the control character U+" + String(u.value, radix: 16, uppercase: true)
        }
    }
    return nil
}

private func plainKeyText(_ s: String) throws {
    if let p = keyTextProblem(s) {
        throw C9Error("Not typed: the text contains \(p), which would be pressed as a key here. Use the key tool for Tab, Return and other keys.")
    }
}

// MARK: - HID: the real pointer and keyboard. Used only when a call asks for foreground.

enum HID {
    private static let src: CGEventSource? = CGEventSource(stateID: .combinedSessionState)

    private static func post(_ e: CGEvent?) {
        actedSinceMark = true
        guard let e else { return }
        // A ⌘ or ⇧ that the person happens to hold must not turn a click into a ⌘-click. Keys carry their own.
        if e.type != .keyDown && e.type != .keyUp { e.flags = [] }
        e.setIntegerValueField(.eventSourceUserData, value: c9EventTag)
        Activity.own(e.type)
        e.post(tap: .cghidEventTap)
    }

    /// Real input goes to whatever has the screen and the keyboard at that moment. Checked before the first
    /// event of every call: the emergency stop, and the screen lock (asked from the system directly, because
    /// keys typed at a locked Mac go into its password field).
    private static func ready() throws {
        if Safety.shared.stopped { throw C9Error(stopText) }
        if ScreenLock.lockedNow { throw C9Error(ScreenLock.refusal) }
    }

    static var pointer: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    /// How long the pointer takes for a way of this length: quick, but the eye can follow it.
    static func time(for distance: CGFloat) -> Double { PetLayer.still ? 0.03 : min(0.16, 0.045 + Double(distance) / 9500) }

    /// Moves the real pointer to `p` along a slightly bent way, as a hand would. False when the person is moving it
    /// too: then it stops where it is, and they have it.
    static func glide(to p: CGPoint) throws -> Bool {
        try ready()
        let from = pointer, dx = p.x - from.x, dy = p.y - from.y, far = hypot(dx, dy)
        func move(_ q: CGPoint) { post(CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: q, mouseButton: .left)) }
        guard far > 2 else { move(p); usleep(1500); return true }
        let secs = time(for: far), start = nowNs(), bend = min(36, far * 0.07) * (dx >= 0 ? 1 : -1)
        var last = from, off: CGFloat = 0
        while true {
            let t = min(1, msSince(start) / 1000 / secs)
            let k = CGFloat(t * t * t * (10 - 15 * t + 6 * t * t)), side = 4 * k * (1 - k) * bend        // smooth start and end
            let q = CGPoint(x: from.x + dx * k - dy / far * side, y: from.y + dy * k + dx / far * side)
            let here = pointer
            off += max(0, hypot(here.x - last.x, here.y - last.y) - 1.5)
            if off > 60 { return false }
            move(q); last = q
            if t >= 1 { break }
            usleep(7500)
            if Safety.shared.stopped { throw C9Error(stopText) }
        }
        usleep(1500)
        return true
    }

    static func click(at p: CGPoint, button: String, count: Int) throws {
        try ready()
        let (down, up, btn): (CGEventType, CGEventType, CGMouseButton) =
            button == "right" ? (.rightMouseDown, .rightMouseUp, .right) : (.leftMouseDown, .leftMouseUp, .left)
        post(CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left))
        usleep(1500)
        for i in 1...max(1, count) {
            let d = CGEvent(mouseEventSource: src, mouseType: down, mouseCursorPosition: p, mouseButton: btn)
            d?.setIntegerValueField(.mouseEventClickState, value: Int64(i)); post(d)
            usleep(4000)
            // The release always follows its press, stop or not: a button left down would drag whatever moves next.
            let u = CGEvent(mouseEventSource: src, mouseType: up, mouseCursorPosition: p, mouseButton: btn)
            u?.setIntegerValueField(.mouseEventClickState, value: Int64(i)); post(u)
            if i < count { usleep(4000) }
        }
    }

    /// `paused`: looked at before every few characters. While it is true (the person writes in the notch, or has pressed
    /// Esc) nothing is typed; `again` then gets the keyboard back. `halt`: says why the rest must not be typed, when that
    /// is so (the keyboard is somewhere else now).
    static func type(_ s: String, halt: () -> String?, paused: () -> Bool = { false }, again: () throws -> Void = {}) throws {
        try plainKeyText(s)
        try ready()
        let units = Array(s.utf16), chunkSize = units.count > 400 ? 12 : 4
        var i = 0
        while i < units.count {
            if Safety.shared.stopped { throw C9Error("Emergency stop engaged while typing.") }
            if paused() {
                let p0 = nowNs()
                while paused() {
                    if msSince(p0) > (Hold.on ? 1_800_000 : 180_000) { throw C9Error("Stopped typing after \(i) of \(units.count) characters: the user is writing in Claude9's own field, or has paused you.") }
                    if Safety.shared.stopped { throw C9Error("Emergency stop engaged while typing.") }
                    if halt() == "cancelled" { if i > 0 { Hands.partly(i, of: units.count) }; throw C9Error("cancelled") }
                    usleep(15_000)
                }
                try again()
            }
            if let why = halt() {
                if why == "cancelled", i > 0 { Hands.partly(i, of: units.count) }
                throw C9Error(why == "cancelled" ? why : "Stopped typing after \(i) of \(units.count) characters: \(why)")
            }
            var j = min(i + chunkSize, units.count)
            if j < units.count, UTF16.isLeadSurrogate(units[j - 1]) { j -= 1 }   // do not split a surrogate pair
            var chunk = Array(units[i..<j])
            let d = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: true)
            d?.flags = []
            d?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk); post(d)
            let u = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: false)
            u?.flags = []
            u?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk); post(u)
            usleep(2500)
            i = j
        }
    }

    static func key(code: CGKeyCode, flags: CGEventFlags) throws {
        try ready()
        let d = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true); d?.flags = flags; post(d)
        let u = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false); u?.flags = flags; post(u)
        usleep(1000)
    }

    /// Turns the wheel where the pointer is. `dx` and `dy` are points on screen, spread over a few quick turns.
    static func scroll(dx: Int32, dy: Int32) throws {
        try ready()
        let far = Double(max(abs(dx), abs(dy))), n = max(1, min(14, Int(far / 60)))
        var sent = (x: Int32(0), y: Int32(0))
        for i in 1...n {
            if Safety.shared.stopped { throw C9Error(stopText) }
            let x = Int32((Double(dx) * Double(i) / Double(n)).rounded()), y = Int32((Double(dy) * Double(i) / Double(n)).rounded())
            post(CGEvent(scrollWheelEvent2Source: src, units: .pixel, wheelCount: 2, wheel1: y - sent.y, wheel2: x - sent.x, wheel3: 0))
            sent = (x, y)
            if i < n { usleep(9000) }
        }
    }

    /// Presses at the first point, moves along the others and lets go at the last one.
    static func drag(_ points: [CGPoint]) throws {
        try ready()
        guard let first = points.first, points.count > 1 else { return }
        func send(_ t: CGEventType, _ p: CGPoint) {
            let e = CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: p, mouseButton: .left)
            e?.setIntegerValueField(.mouseEventClickState, value: 1); post(e)
        }
        send(.leftMouseDown, first); usleep(60_000)
        var at = first
        // The button is let go whatever happens on the way.
        defer { send(.leftMouseUp, at); usleep(20_000) }
        for next in points.dropFirst() {
            let far = hypot(next.x - at.x, next.y - at.y), n = max(2, min(60, Int(far / 14))), from = at
            for i in 1...n {
                if Safety.shared.stopped { throw C9Error(stopText) }
                let k = CGFloat(i) / CGFloat(n)
                at = CGPoint(x: from.x + (next.x - from.x) * k, y: from.y + (next.y - from.y) * k)
                send(.leftMouseDragged, at); usleep(7000)
            }
        }
        usleep(80_000)          // a drop target needs a moment to notice
    }
}

// MARK: - what is really on screen at a point

/// The window list of the whole screen, for the one question a real click depends on: whose window is on top
/// at this point. (Asking the target app what it has there says nothing about what covers it.)
enum Screen {
    struct Win { let id: CGWindowID; let pid: pid_t; let owner: String; let layer: Int; let frame: CGRect }

    /// Every window on screen, front to back, desktop included.
    static func windows() -> [Win] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap(win)
    }
    private static func win(_ w: [String: Any]) -> Win? {
        guard let pid = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
              let b = w[kCGWindowBounds as String] as? NSDictionary,
              let r = CGRect(dictionaryRepresentation: b as CFDictionary), r.width > 1, r.height > 1,
              let n = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { return nil }
        return Win(id: n, pid: pid, owner: w[kCGWindowOwnerName as String] as? String ?? "pid \(pid)",
                   layer: (w[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0, frame: r)
    }

    /// The window that a click at `p` reaches, as macOS itself decides it: windows that let clicks through (overlays of
    /// other apps, Claude9's own cursor) are not in the way, invisible ones that take clicks are. `skip`: own windows
    /// that are about to let it through. Any thread; takes about 0.05 ms.
    static func top(at p: CGPoint, skipping skip: Set<Int> = []) -> Win? {
        let q = NSPoint(x: p.x, y: CGDisplayBounds(CGMainDisplayID()).height - p.y)       // AppKit counts from the bottom
        var above = 0
        for _ in 0..<16 {
            let n = NSWindow.windowNumber(at: q, belowWindowWithWindowNumber: above)
            guard n > 0, n != above else { return nil }
            if !skip.contains(n) {
                if let l = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(n)) as? [[String: Any]], let w = l.compactMap(win).first { return w }
            }
            above = n
        }
        return nil
    }

    /// True for the parts of macOS that draw over or under every app (the menu bar, the desktop layers).
    /// Decided by where the program file is, which only Apple can write to, not by its name.
    static func isSystemComponent(_ pid: pid_t) -> Bool {
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return false }
        return String(cString: buf).hasPrefix("/System/")
    }
}

// MARK: - BG: events delivered to one app, addressed to one of its windows.
// The pointer does not move and the app does not come to the front.
// The event layout (window-local location through NSEvent, window id in the two "window under pointer"
// fields, delivery with postToPid) follows the technique documented by the MIT-licensed OpenSkydive project.

enum BG {
    struct Win { let id: CGWindowID; let frame: CGRect; let layer: Int }

    static func windows(of pid: pid_t) -> [Win] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        var out: [Win] = []
        for w in list {
            guard (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b as CFDictionary), r.width > 1, r.height > 1,
                  let n = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { continue }
            if let alpha = w[kCGWindowAlpha as String] as? NSNumber, alpha.doubleValue == 0 { continue }       // nothing to see there
            out.append(Win(id: n, frame: r, layer: (w[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0))
        }
        return out      // front to back
    }

    /// The app's topmost window under a screen point, on any layer: a panel or a dialog above the ordinary window
    /// is what a click there would reach.
    static func window(pid: pid_t, at p: CGPoint) -> Win? { windows(of: pid).first { $0.frame.contains(p) } }

    private static var idCache: [AXKey: CGWindowID] = [:]
    private static let idLock = NSLock()

    /// The window-server id of an Accessibility window. A window keeps its id for as long as it exists,
    /// so it is looked up once (by matching its frame) and remembered.
    static func windowID(pid: pid_t, of window: AXUIElement?) -> CGWindowID {
        guard let window else { return self.window(pid: pid, matching: nil)?.id ?? 0 }
        let key = AXKey(el: window)
        idLock.lock(); let hit = idCache[key]; idLock.unlock()
        if let hit { return hit }
        guard let f = axFrame(window), let w = self.window(pid: pid, matching: f) else { return 0 }
        idLock.lock()
        if idCache.count > 200 { idCache.removeAll() }
        idCache[key] = w.id
        idLock.unlock()
        return w.id
    }

    /// The window whose bounds equal an Accessibility window frame, on any layer (a popover or a panel sits
    /// above the ordinary windows). Without a frame: the app's frontmost ordinary window. A frame that matches
    /// no window gives nil: an event addressed to "the nearest" window could land in the wrong one.
    static func window(pid: pid_t, matching f: CGRect?) -> Win? {
        let all = windows(of: pid)
        guard let f else { return all.first { $0.layer == 0 } }
        var best: Win?, bestOff = CGFloat.greatestFiniteMagnitude
        for w in all {      // front to back: of two windows with the same bounds the one in front wins
            let off = abs(w.frame.minX - f.minX) + abs(w.frame.minY - f.minY) + abs(w.frame.width - f.width) + abs(w.frame.height - f.height)
            if off < bestOff { best = w; bestOff = off }
        }
        return bestOff <= 8 ? best : nil
    }

    private static var eventNumber = 1000
    private static let numberLock = NSLock()
    private static func nextNumber() -> Int { numberLock.lock(); defer { numberLock.unlock() }; eventNumber += 1; return eventNumber }

    private static func mouseEvent(_ type: NSEvent.EventType, pid: pid_t, win: Win, at p: CGPoint,
                                   number: Int, clicks: Int, pressure: Float, flags: CGEventFlags) -> CGEvent? {
        // Location is window-local with a top-left origin, flipped against the main display height.
        let h = CGDisplayBounds(CGMainDisplayID()).height
        let loc = NSPoint(x: p.x - win.frame.minX, y: h - (p.y - win.frame.minY))
        guard let ns = NSEvent.mouseEvent(with: type, location: loc, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: Int(win.id), context: nil, eventNumber: number, clickCount: clicks, pressure: pressure),
              let cg = ns.cgEvent else { return nil }
        cg.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(pid))
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(win.id))
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(win.id))
        cg.setIntegerValueField(.eventSourceUserData, value: c9EventTag)
        if !flags.isEmpty, type != .mouseMoved { cg.flags = flags }
        return cg
    }

    /// How long the button stays down. Short presses can be dropped by apps that time them.
    static var holdUs: useconds_t = 12_000

    static func click(pid: pid_t, win: Win, at p: CGPoint, button: String, count: Int, flags: CGEventFlags = []) throws -> Bool {
        if Safety.shared.stopped { throw C9Error(stopText) }
        actedSinceMark = true
        let (down, up): (NSEvent.EventType, NSEvent.EventType) =
            button == "right" ? (.rightMouseDown, .rightMouseUp) : (.leftMouseDown, .leftMouseUp)
        if let mv = mouseEvent(.mouseMoved, pid: pid, win: win, at: p, number: 0, clicks: 0, pressure: 0, flags: []) {
            mv.postToPid(pid); usleep(4000)
        }
        for i in 1...max(1, count) {
            let n = nextNumber()
            guard let d = mouseEvent(down, pid: pid, win: win, at: p, number: n, clicks: i, pressure: 1, flags: flags) else { return false }
            d.postToPid(pid)
            usleep(holdUs)
            // Created after the hold so that its timestamp is later than the press. A press is always released.
            guard let u = mouseEvent(up, pid: pid, win: win, at: p, number: n, clicks: i, pressure: 0, flags: flags) else { return false }
            u.postToPid(pid)
            if i < count { usleep(40_000) }
        }
        return true
    }

    private static func nsFlags(_ f: CGEventFlags) -> NSEvent.ModifierFlags {
        var out: NSEvent.ModifierFlags = []
        if f.contains(.maskCommand) { out.insert(.command) }
        if f.contains(.maskControl) { out.insert(.control) }
        if f.contains(.maskAlternate) { out.insert(.option) }
        if f.contains(.maskShift) { out.insert(.shift) }
        if f.contains(.maskSecondaryFn) { out.insert(.function) }
        return out
    }

    private static func keyEvent(down: Bool, winID: CGWindowID, code: CGKeyCode, flags: CGEventFlags,
                                 chars: String, charsIgnoring: String) -> CGEvent? {
        var ev: CGEvent?
        if winID != 0 {
            ev = NSEvent.keyEvent(with: down ? .keyDown : .keyUp, location: .zero, modifierFlags: nsFlags(flags),
                                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: Int(winID), context: nil,
                                  characters: chars, charactersIgnoringModifiers: charsIgnoring, isARepeat: false, keyCode: code)?.cgEvent
        }
        if ev == nil { ev = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) }
        ev?.flags = flags
        ev?.setIntegerValueField(.eventSourceUserData, value: c9EventTag)
        return ev
    }

    /// One key press delivered to `pid`.
    static func key(pid: pid_t, winID: CGWindowID, code: CGKeyCode, flags: CGEventFlags, chars: String, charsIgnoring: String,
                    paceUs: useconds_t = 3000) throws {
        if Safety.shared.stopped { throw C9Error(stopText) }
        actedSinceMark = true
        keyEvent(down: true, winID: winID, code: code, flags: flags, chars: chars, charsIgnoring: charsIgnoring)?.postToPid(pid)
        usleep(paceUs)
        keyEvent(down: false, winID: winID, code: code, flags: flags, chars: chars, charsIgnoring: charsIgnoring)?.postToPid(pid)
        usleep(paceUs)
    }

    /// Text as key events carrying up to 16 characters each (used when a control takes no Accessibility text).
    static func typeKeys(pid: pid_t, winID: CGWindowID, text: String, paceUs: useconds_t = 4000, cancelled: (() -> Bool)? = nil) throws {
        try plainKeyText(text)
        let units = Array(text.utf16)
        var i = 0
        while i < units.count {
            if Safety.shared.stopped { throw C9Error("Emergency stop engaged while typing.") }
            if let cancelled, cancelled() { throw C9Error("cancelled") }
            actedSinceMark = true
            var j = min(i + 16, units.count)
            if j < units.count, UTF16.isLeadSurrogate(units[j - 1]) { j -= 1 }
            var chunk = Array(units[i..<j])
            let s = String(utf16CodeUnits: chunk, count: chunk.count)
            // A single character goes out as its real key in the active layout, for apps that look at key codes.
            var code: CGKeyCode = 0, flags: CGEventFlags = []
            if chunk.count == 1 {
                if let k = KeyLayout.key(typing: s) { code = k.code; if k.shift { flags = .maskShift } }
                else if !KeyLayout.loaded, let ch = s.first, let k = asciiKeys[ch] { code = k.0; if k.1 { flags = .maskShift } }
            }
            for down in [true, false] {
                let e = keyEvent(down: down, winID: winID, code: code, flags: flags, chars: s, charsIgnoring: s)
                e?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
                e?.postToPid(pid)
                usleep(paceUs)
            }
            i = j
        }
    }

    /// Apps send key events to their main window. Makes `window` the main one for the duration of `body`
    /// (inside the app only: nothing comes to the front) and puts the previous one back afterwards.
    static func withMainWindow<T>(pid: pid_t, window: AXUIElement?, _ body: () throws -> T) rethrows -> T {
        guard let window else { return try body() }
        let prev = axElement(appElement(pid), "AXMainWindow")
        if let prev, CFEqual(prev, window) { return try body() }
        let switched = axSet(window, "AXMain", kCFBooleanTrue)
        defer { if switched, let prev { axSet(prev, "AXMain", kCFBooleanTrue) } }
        return try body()
    }
}

// MARK: - which apps ignore background pointer events

private var chromiumCache: [pid_t: Bool] = [:]
private let chromiumLock = NSLock()
let chromiumBundles: Set<String> = [
    "com.google.Chrome", "com.google.Chrome.canary", "com.google.Chrome.beta", "com.google.Chrome.dev", "com.microsoft.edgemac",
    "com.brave.Browser", "company.thebrowser.Browser", "com.vivaldi.Vivaldi", "com.operasoftware.Opera", "org.chromium.Chromium",
    "company.thebrowser.dia",
]

/// Chromium and Electron apps drop pointer events that are delivered while they are not in front.
func isChromium(_ pid: pid_t) -> Bool {
    chromiumLock.lock(); defer { chromiumLock.unlock() }
    if let c = chromiumCache[pid] { return c }
    var r = false
    if let app = NSRunningApplication(processIdentifier: pid) {
        if chromiumBundles.contains(app.bundleIdentifier ?? "") { r = true }
        else if let fw = app.bundleURL?.appendingPathComponent("Contents/Frameworks").path,
                let names = try? FileManager.default.contentsOfDirectory(atPath: fw) {
            r = names.contains { $0.hasPrefix("Electron Framework") || $0.hasPrefix("Chromium Embedded Framework") }
        }
    }
    if chromiumCache.count > 200 { chromiumCache.removeAll() }
    chromiumCache[pid] = r
    return r
}

/// A process id can be given to another app after its owner quits.
func forgetChromium(_ pid: pid_t) {
    chromiumLock.lock(); chromiumCache.removeValue(forKey: pid); chromiumLock.unlock()
}

// MARK: - bringing an app to the front

enum Foreground {
    /// Makes `pid` the frontmost app, once the person has let go of the keyboard and the pointer.
    static func bring(_ pid: pid_t, cancelled: @escaping () -> Bool = { false }) throws {
        try Hands.waitForWheel(cancelled)
        if Engine.shared.frontPid == pid { return }
        guard let app = NSRunningApplication(processIdentifier: pid) else { throw C9Error("That app is no longer running.") }
        Engine.shared.willBring()
        if app.isHidden { app.unhide() }
        axSet(appElement(pid), "AXFrontmost", kCFBooleanTrue)
        func inFront(_ ms: Double) -> Bool {
            let t0 = nowNs()
            while Engine.shared.frontPid != pid && msSince(t0) < ms { usleep(5_000) }
            return Engine.shared.frontPid == pid
        }
        if !inFront(400) {
            if Safety.shared.stopped { throw C9Error(stopText) }
            Engine.shared.willBring()
            app.activate(options: [.activateAllWindows])
            if !inFront(1200) { throw C9Error("Could not bring \(appName(pid)) to the front.") }
        }
        Journal.shared.add("act", "brought \(appName(pid)) to the front")
        usleep(30_000)
        if Safety.shared.stopped { throw C9Error(stopText) }
    }
}
