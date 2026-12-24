import AppKit
import ApplicationServices

// MARK: - small helpers

func nowNs() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
func msSince(_ t: UInt64) -> Double { Double(nowNs() - t) / 1_000_000 }

struct C9Error: Error { let msg: String; init(_ m: String) { msg = m } }

/// A frame as text for lists: "[x,y WxH]".
func frameText(_ f: CGRect) -> String { "[\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))]" }

/// False in --headless test runs: no windows, panels or hotkeys are created.
var uiEnabled = false

func axAttr(_ el: AXUIElement, _ name: String) -> AnyObject? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
}
func axString(_ el: AXUIElement, _ name: String) -> String? { axAttr(el, name) as? String }
func axBool(_ el: AXUIElement, _ name: String) -> Bool { (axAttr(el, name) as? NSNumber)?.boolValue ?? false }
func axElement(_ el: AXUIElement, _ name: String) -> AXUIElement? {
    guard let v = axAttr(el, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
    return (v as! AXUIElement)
}
/// Positions and sizes are reported by other apps. One that is not a number, or is absurdly large, counts as
/// no answer: turning it into a whole number would stop Claude9.
private func usable(_ a: CGFloat, _ b: CGFloat) -> Bool { a.isFinite && b.isFinite && abs(a) < 1e9 && abs(b) < 1e9 }
func axPoint(_ v: AnyObject?) -> CGPoint? {
    guard let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
    var p = CGPoint.zero
    return AXValueGetValue(v as! AXValue, .cgPoint, &p) && usable(p.x, p.y) ? p : nil
}
func axSize(_ v: AnyObject?) -> CGSize? {
    guard let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
    var s = CGSize.zero
    return AXValueGetValue(v as! AXValue, .cgSize, &s) && usable(s.width, s.height) && s.width >= 0 && s.height >= 0 ? s : nil
}
func axFrame(_ el: AXUIElement) -> CGRect? {
    guard let p = axPoint(axAttr(el, "AXPosition")), let s = axSize(axAttr(el, "AXSize")) else { return nil }
    return CGRect(origin: p, size: s)
}
func axPid(_ el: AXUIElement) -> pid_t { var p: pid_t = 0; AXUIElementGetPid(el, &p); return p }
func axActions(_ el: AXUIElement) -> [String] {
    var names: CFArray?
    AXUIElementCopyActionNames(el, &names)
    return names as? [String] ?? []
}
func axSettable(_ el: AXUIElement, _ name: String) -> Bool {
    var s: DarwinBoolean = false
    return AXUIElementIsAttributeSettable(el, name as CFString, &s) == .success && s.boolValue
}
@discardableResult func axSet(_ el: AXUIElement, _ name: String, _ value: AnyObject) -> Bool {
    actedSinceMark = true
    return AXUIElementSetAttributeValue(el, name as CFString, value) == .success
}
func appElement(_ pid: pid_t) -> AXUIElement {
    let a = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(a, 0.4)
    return a
}
func appName(_ pid: pid_t) -> String { NSRunningApplication(processIdentifier: pid)?.localizedName ?? "pid \(pid)" }
func bundleId(_ pid: pid_t) -> String { NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "" }

/// One line of plain text: line breaks become visible, and marks that turn the direction of the text around are left
/// out, so that a name on a page cannot hide or distort what stands after it.
func clean(_ s: String, _ max: Int = 100) -> String {
    var t = s
    // Looked for first, because this runs for every control that is read and most names hold nothing of the kind.
    if s.utf8.contains(where: { $0 < 0x20 || $0 == 0x22 || $0 == 0x7F || $0 == 0xC2 || $0 == 0xE2 }) {
        var u = String.UnicodeScalarView(), cr = false
        for c in s.unicodeScalars {
            switch c.value {
            case 0x22: u.append("'")
            case 0x0A where cr: break
            case 0x0A, 0x0B, 0x0C, 0x0D, 0x85, 0x2028, 0x2029: u.append("⏎")
            case 0..<0x20, 0x7F: u.append(" ")
            case 0x202A...0x202E, 0x2066...0x2069: break
            default: u.append(c)
            }
            cr = c.value == 0x0D
        }
        t = String(u)
    }
    if t.count > max { t = String(t.prefix(max)) + "…" }
    return t
}

// MARK: - reads that tell "there is none" from "the app did not answer"

/// An attribute read that keeps the error.
func axRead(_ el: AXUIElement, _ name: String) -> (AnyObject?, AXError) {
    var v: CFTypeRef?
    let e = AXUIElementCopyAttributeValue(el, name as CFString, &v)
    return (e == .success ? v : nil, e)
}

enum AXLookup {
    case element(AXUIElement)
    case none           // the app answered: there is no such element
    case unknown        // the app did not answer in time, or answered with an error
}

private func lookup(_ v: AnyObject?, _ e: AXError) -> AXLookup {
    switch e {
    case .success:
        if let v, CFGetTypeID(v) == AXUIElementGetTypeID() { return .element(v as! AXUIElement) }
        return .none
    case .noValue, .attributeUnsupported: return .none
    default: return .unknown
    }
}

func axLookup(_ el: AXUIElement, _ name: String) -> AXLookup {
    let (v, e) = axRead(el, name)
    return lookup(v, e)
}

/// What an app (or, for the system-wide element, the whole screen) reports at a screen point.
func axHit(_ root: AXUIElement, _ p: CGPoint) -> AXLookup {
    var hit: AXUIElement?
    let e = AXUIElementCopyElementAtPosition(root, Float(p.x), Float(p.y), &hit)
    return lookup(hit, e)
}

/// For the reads that a safety decision hangs on (is the keyboard in a password field, would Return send):
/// a longer wait than the 0.4 s of ordinary reads, and one retry, before the answer counts as unknown.
func safetyLookup(_ pid: pid_t, _ name: String) -> AXLookup {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 1.5)
    let first = axLookup(app, name)
    if case .unknown = first { return axLookup(app, name) }
    return first
}

struct AXKey: Hashable {
    let el: AXUIElement
    static func == (a: AXKey, b: AXKey) -> Bool { CFEqual(a.el, b.el) }
    func hash(into h: inout Hasher) { h.combine(CFHash(el)) }
}

struct Node {
    let id: Int
    let role: String
    let label: String           // as printed: cut to 100 characters
    let value: String           // as printed: cut to 80
    let fullLabel: String       // as read, for matching (a very long text keeps its start and its end)
    let fullValue: String
    let cut: Bool               // a text was too long to keep whole
    let frame: CGRect
    let enabled: Bool
}

/// What Claude9 remembers about a control it has listed.
struct IdMeta {
    var frame: CGRect           // where it was when last read
    var visible: CGRect         // the part of it that was not scrolled out of view
    let owner: pid_t            // the app whose window it was listed in
    let role: String
    var label = ""              // its name when last read, as printed
    var renamed = false         // it has had another name since it got this id
}

final class Snapshot {
    let pid: pid_t, app: String, window: String, scope: String
    let nodes: [Node], lines: [String]
    let builtAt: UInt64, buildMs: Double, truncated: Bool, hash: Int, visited: Int
    let windowElement: AXUIElement?, windowFrame: CGRect?
    /// The app did not answer, so this is not a picture of its window (an empty list would look like an empty window).
    let failed: Bool
    /// Part of the window did not answer: what is missing from the list may still be on screen.
    let incomplete: Bool
    /// Part of the window is drawn by an app that holds passwords and was left out.
    let withheld: Bool
    /// The part of the window that shows a web page: what stands around it are the app's own controls.
    let page: CGRect?
    /// A large part of the window is an empty frame: an app that draws everything itself, or a page that is not there yet.
    let hollow: Bool
    let text: String            // a newline, then all lines joined; built once
    let escaped: [UInt8]        // the same, ready to go inside a JSON string
    init(pid: pid_t, app: String, window: String, scope: String, nodes: [Node], lines: [String],
         builtAt: UInt64, buildMs: Double, truncated: Bool, visited: Int,
         windowElement: AXUIElement?, windowFrame: CGRect?, failed: Bool, incomplete: Bool, withheld: Bool, page: CGRect? = nil, hollow: Bool = false) {
        self.pid = pid; self.app = app; self.window = window; self.scope = scope
        self.nodes = nodes; self.lines = lines; self.builtAt = builtAt; self.buildMs = buildMs
        self.truncated = truncated; self.visited = visited
        self.windowElement = windowElement; self.windowFrame = windowFrame
        self.failed = failed; self.incomplete = incomplete; self.withheld = withheld; self.page = page; self.hollow = hollow
        var h = Hasher(); for l in lines { h.combine(l) }; hash = h.finalize()
        text = "\n" + lines.joined(separator: "\n")
        escaped = jsonEscapedBytes(text)
    }

    func node(id: Int) -> Node? { nodes.first { $0.id == id } }

    /// True when a control's name or value contains `q` (as read, not as printed).
    func contains(text q: String) -> Bool {
        nodes.contains { $0.fullLabel.range(of: q, options: .caseInsensitive) != nil
            || $0.fullValue.range(of: q, options: .caseInsensitive) != nil }
    }
}

/// Per-app state: one accessibility observer and one warm snapshot of the app's focused window.
final class AppWatch {
    let pid: pid_t
    let buildLock = NSLock()
    var observer: AXObserver?   // guarded by Engine.lock
    var removed = false         // no longer watched (guarded by Engine.lock)
    var snapshot: Snapshot?
    var seq = 0                 // bumped whenever the app's screen may have changed
    var builtSeq = -1           // seq the snapshot was built at
    var changeCount = 0
    var changeMarker = -1       // changeCount just before the last action on this app (-1: no action yet)
    var snapChange = -1         // changeCount the snapshot stands for
    var realChange = 0          // changeCount at the last change that was more than the echo of text Claude has put in
    var realBefore = 0          // realChange when the last action on this app began
    var echoUntil: UInt64 = 0   // notices up to then are the echo of text that Claude has just put in
    var wide: Snapshot?         // more of a big window than `snapshot` holds, read when a name was not in that
    var lastFound = 0           // the control that was last asked for by its name or number (text fields left out)
    var lastUsed: UInt64 = 0
    var lastBuilt: UInt64 = 0
    var lastBuildMs = 0.0
    var rebuildScheduled = false
    var lastReadBad = false             // the app did not answer the last read, or not all of it
    var nextObserverTry: UInt64 = 0     // when to try again to subscribe to the app's change notices
    var title: String?
    var woken = false                   // it has been asked to describe its pages (see Engine.wake)
    var wokenAt: UInt64 = 0             // … and has taken that, then
    init(pid: pid_t) { self.pid = pid }
}

private let attrNames = ["AXRole", "AXSubrole", "AXTitle", "AXDescription", "AXValue",
                         "AXPosition", "AXSize", "AXEnabled", "AXChildren"] as CFArray
private let liveAttrs = ["AXTitle", "AXDescription", "AXPosition", "AXSize"] as CFArray
private let liveValueAttrs = ["AXTitle", "AXDescription", "AXPosition", "AXSize", "AXValue"] as CFArray
private let actionable: Set<String> = [
    "AXButton", "AXTextField", "AXTextArea", "AXCheckBox", "AXRadioButton", "AXPopUpButton",
    "AXMenuButton", "AXComboBox", "AXSlider", "AXLink", "AXMenuItem", "AXMenuBarItem", "AXTab",
    "AXSearchField", "AXDisclosureTriangle", "AXIncrementor", "AXSecureTextField", "AXSwitch", "AXToggle",
]
let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField", "AXSecureTextField"]

private let watchedNotifications = [
    kAXFocusedWindowChangedNotification, kAXFocusedUIElementChangedNotification, kAXValueChangedNotification,
    kAXWindowCreatedNotification, kAXUIElementDestroyedNotification, kAXTitleChangedNotification,
    kAXMainWindowChangedNotification, kAXMenuOpenedNotification, kAXMenuClosedNotification,
    kAXSelectedChildrenChangedNotification, kAXLayoutChangedNotification, kAXCreatedNotification,
    kAXWindowMovedNotification, kAXWindowResizedNotification, kAXSelectedTextChangedNotification,
]

/// Claude itself has brought the app to the front.
private let broughtHere = "front"

private func observerCallback(_ o: AXObserver, _ el: AXUIElement, _ n: CFString, _ ref: UnsafeMutableRawPointer?) {
    Engine.shared.noteChange(pid_t(Int(bitPattern: ref)), n as String, el)
}

private var trustedUntil: UInt64 = 0
/// AXIsProcessTrusted, cached for 3 s once granted (the system call costs far more than a cached read).
func axTrusted() -> Bool {
    if nowNs() < trustedUntil { return true }
    if AXIsProcessTrusted() { trustedUntil = nowNs() + 3_000_000_000; return true }
    return false
}

/// A very long label or value (a text view can hold a whole document) is kept for matching by its start and by
/// its end, where new text arrives. The gap is marked with a character that no search text contains.
private func capped(_ s: String) -> (text: String, cut: Bool) {
    if s.utf16.count <= 6000 { return (s, false) }
    return (String(s.prefix(3000)) + "\u{0}" + String(s.suffix(3000)), true)
}

/// True when `q` stands in `s` as whole words. "OK" is not in "Bookmarks", and "Share" is not in "Shared with me".
/// (Text in a script that writes no spaces between words is searched as it is.) Both in lower case.
func namesPartly(_ s: String, _ q: String) -> Bool {
    if q.unicodeScalars.contains(where: { $0.value >= 0x2E80 || (0x0E00...0x109F).contains($0.value) || (0x1780...0x17FF).contains($0.value) }) {
        return s.contains(q)
    }
    var from = s.startIndex
    while let r = s.range(of: q, range: from..<s.endIndex) {
        func inWord(_ c: Character?) -> Bool { c.map { $0.isLetter || $0.isNumber } ?? false }
        let atStart = r.lowerBound == s.startIndex
        let before = atStart ? nil : s[s.index(before: r.lowerBound)]
        let after = r.upperBound == s.endIndex ? nil : s[r.upperBound]
        if !inWord(before), !inWord(after) { return true }
        from = s.index(after: r.lowerBound)
    }
    return false
}

/// The words are the beginning of a longer name, or at least a quarter of it. Both in lower case.
func namesMostly(_ s: String, _ q: String) -> Bool {
    func words(_ s: String) -> Int { s.split { !$0.isLetter && !$0.isNumber }.count }
    return s.hasPrefix(q) || words(q) * 4 >= words(s)
}

/// A name with the signs that a keyboard has, for comparing: the button says “Don’t Save…”, and Claude asks for "Don't Save...". A page
/// can also have spaces in it that do not break, and places where a word may be divided.
func plainSigns(_ s: String) -> String {
    guard s.utf8.contains(where: { $0 == 0x22 || $0 == 0x2E || $0 == 0xC2 || $0 == 0xE2 }) else { return s }
    var u = String.UnicodeScalarView()
    for c in s.replacingOccurrences(of: "...", with: "…").unicodeScalars {
        switch c.value {
        case 0x22, 0x2018...0x201F: u.append("'")
        case 0xA0, 0x2000...0x200A, 0x202F: u.append(" ")
        case 0x2010...0x2015: u.append("-")
        case 0xAD, 0x200B...0x200F, 0x2060: break
        default: u.append(c)
        }
    }
    return String(u)
}

// MARK: - Engine: warm accessibility cache for the frontmost app and the apps Claude works on

final class Engine {
    static let shared = Engine()

    private let lock = NSLock()
    private let buildQueue = DispatchQueue(label: "claude9.build", qos: .userInitiated)
    /// Accessibility observers are set up here, never on the main thread: an app that does not answer would
    /// otherwise hold up the menu, the command bar and the emergency-stop key.
    private let observerQueue = DispatchQueue(label: "claude9.observers", qos: .utility)
    private var idFor: [AXKey: Int] = [:]
    private var elFor: [Int: AXUIElement] = [:]
    private var metaFor: [Int: IdMeta] = [:]
    private var nextId = 1
    private var watches: [pid_t: AppWatch] = [:]
    private var actsIn: [pid_t: Int] = [:]
    private var _frontPid: pid_t = 0
    private var timer: DispatchSourceTimer?
    private var lastAgentAction: UInt64 = 0
    private var lastActivity: UInt64 = 0
    var hits = 0, misses = 0
    /// Keep the frontmost app's controls and the event feed current even when no Claude client is connected.
    var alwaysWatch = false
    /// Nobody has touched the Mac for two minutes and Claude is not using the app either: what is only being watched is
    /// then read every 15 s, not every second. The first movement brings it up to date again.
    private var away = false

    var frontPid: pid_t {
        lock.lock(); defer { lock.unlock() }
        guard let name = testFront else { return _frontPid }
        if _testPid == 0 || kill(_testPid, 0) != 0 { _testPid = NSWorkspace.shared.runningApplications.first { $0.localizedName == name }?.processIdentifier ?? 0 }
        return _testPid
    }
    /// Tests: the app of this name counts as the one in front, so that a test never works in the person's own app.
    private var testFront = testMode ? testSwitch("CLAUDE9_FRONT") : nil
    func pretend(front: String) { lock.lock(); testFront = front; _testPid = 0; lock.unlock() }
    private var _testPid: pid_t = 0
    private var inUseLocked: Bool { lastActivity != 0 && nowNs() - lastActivity < 300_000_000_000 }
    /// True while a Claude client has called a tool in the last 5 minutes.
    var inUse: Bool { lock.lock(); defer { lock.unlock() }; return inUseLocked }
    var watchedApps: [String] { lock.lock(); defer { lock.unlock() }; return watches.keys.map(appName) }

    /// Call once on the main thread.
    func start() {
        // No single Accessibility call waits longer than this (a press that opens a modal dialog does not return until then).
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1.5)
        let me = getpid()
        if let f = NSWorkspace.shared.frontmostApplication, f.processIdentifier != me { _frontPid = f.processIdentifier }
        KeptOut.turned(to: NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "")
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != me else { return }
            self.lock.lock()
            self._frontPid = app.processIdentifier
            let byAgent = nowNs() - self.lastAgentAction < 1_500_000_000
            let used = self.inUseLocked && self.watches[app.processIdentifier] != nil
            self.lock.unlock()
            KeptOut.turned(to: app.bundleIdentifier ?? "")
            if !testMode { TrailFeed.front(app.processIdentifier, byAgent: byAgent) }
            // While the person has paused the watching, only apps that Claude itself uses are followed.
            guard self.alwaysWatch || used || byAgent else { return }
            if !KeptOut.has(app.bundleIdentifier ?? "") { Journal.shared.add("app", "\(byAgent ? "" : "the user switched: ")front app is now \(app.localizedName ?? "?")") }
            if used || self.alwaysWatch { _ = self.watch(app.processIdentifier); self.noteChange(app.processIdentifier, byAgent ? broughtHere : "") }
        }
        nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = app.processIdentifier
            self.lock.lock(); let w = self.watches.removeValue(forKey: pid); self.lock.unlock()
            if let w { self.removeObserver(w); if !KeptOut.has(app.bundleIdentifier ?? "") { Journal.shared.add("app", "\(app.localizedName ?? "an app") quit") } }
            // Its process id can be given to another app later: nothing remembered under it may carry over.
            self.forget(pid: pid)
            forgetPolicy(pid); forgetChromium(pid)
        }
        nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            forgetPolicy(app.processIdentifier); forgetChromium(app.processIdentifier)
        }
        let t = DispatchSource.makeTimerSource(queue: buildQueue)
        t.schedule(deadline: .now() + 0.5, repeating: 0.5)
        t.setEventHandler { [weak self] in self?.warmTick() }
        t.resume(); timer = t
    }

    // MARK: watches

    private var wokenPids: Set<pid_t> = []
    /// Apps built on Electron describe what is in their windows only when something asks for it, and some then behave as for
    /// a person who cannot see the screen (VS Code says “Screen Reader Optimized”). So an app is asked when it is read or
    /// worked in, or when the command field opens over it, not for merely being in front; `sleepAgain` takes it back.
    /// True when it was asleep until now: its window needs a moment before there is something to read.
    @discardableResult
    func wake(_ pid: pid_t) -> Bool {
        guard pid != 0, pid != getpid(), axTrusted(), !Safety.shared.stopped else { return false }
        if case .blocked = cachedPolicy(pid) { return false }
        let w = watch(pid)
        lock.lock(); let known = w.woken || wokenPids.contains(pid); w.woken = true; lock.unlock()
        guard !known, AXUIElementSetAttributeValue(appElement(pid), "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success else { return false }
        lock.lock(); wokenPids.insert(pid); w.wokenAt = nowNs(); lock.unlock()
        return true
    }
    /// Claude9 quits: the apps that it has woken go back to how they were. An app that hangs does not hold this up for long.
    func sleepAgain() {
        lock.lock(); let all = Array(wokenPids); wokenPids = []; lock.unlock()
        guard !all.isEmpty else { return }
        let done = DispatchSemaphore(value: 0)
        for pid in all {
            DispatchQueue.global(qos: .userInitiated).async {
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.3)
                AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanFalse)
                done.signal()
            }
        }
        for _ in all { if done.wait(timeout: .now() + 0.4) == .timedOut { break } }
    }

    func watch(_ pid: pid_t) -> AppWatch {
        lock.lock()
        if let w = watches[pid] { lock.unlock(); return w }
        let w = AppWatch(pid: pid)
        w.nextObserverTry = nowNs() + 2_000_000_000
        watches[pid] = w
        var evicted: AppWatch?
        if watches.count > 4,        // keep the frontmost app and the three most recently used others
           let old = watches.values.filter({ $0.pid != _frontPid && $0.pid != pid }).min(by: { $0.lastUsed < $1.lastUsed }) {
            watches.removeValue(forKey: old.pid); evicted = old
        }
        lock.unlock()
        if let evicted { removeObserver(evicted) }
        observerQueue.async { self.installObserver(w) }
        return w
    }

    /// Subscribes to an app's change notices. When that does not work (the app is still starting, it is busy, the
    /// Accessibility permission came later) `warmTick` tries again every two seconds for as long as the app is in
    /// use; until then the heartbeat keeps the window current.
    private func installObserver(_ w: AppWatch) {      // observerQueue
        guard w.pid != getpid(), axTrusted() else { return }
        lock.lock(); let skip = w.removed || w.observer != nil; lock.unlock()
        if skip { return }
        if case .blocked = cachedPolicy(w.pid) { return }     // password managers are not subscribed to, or poked at all
        var created: AXObserver?
        guard AXObserverCreate(w.pid, observerCallback, &created) == .success, let o = created else { return }
        let app = appElement(w.pid)
        let ref = UnsafeMutableRawPointer(bitPattern: Int(w.pid))
        var added = 0
        for n in watchedNotifications {
            let r = AXObserverAddNotification(o, app, n as CFString, ref)
            if r == .success || r == .notificationAlreadyRegistered { added += 1 }
            else if r == .cannotComplete { return }     // the app is not answering: not half a subscription, all of it later
        }
        if added == 0 { return }
        DispatchQueue.main.async {
            self.lock.lock()
            let stale = w.removed || w.observer != nil
            if !stale { w.observer = o }
            self.lock.unlock()
            if !stale { CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes) }
        }
    }

    private func removeObserver(_ w: AppWatch) {
        lock.lock(); w.removed = true; let o = w.observer; w.observer = nil; lock.unlock()
        guard let o else { return }
        DispatchQueue.main.async { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes) }
    }

    /// The person has told Claude9 to keep out of an app, or has lifted that. What is known of it goes at once.
    func rulesChanged(for bundle: String) {         // main thread
        for a in NSWorkspace.shared.runningApplications where a.bundleIdentifier == bundle {
            let pid = a.processIdentifier
            lock.lock(); let w = watches.removeValue(forKey: pid); let front = pid == _frontPid; lock.unlock()
            if let w { removeObserver(w) }
            forget(pid: pid); forgetPolicy(pid)
            if front, alwaysWatch { _ = watch(pid); noteChange(pid) }
        }
    }

    /// Drops every control remembered for an app that has quit.
    private func forget(pid: pid_t) {
        lock.lock()
        for (id, m) in metaFor where m.owner == pid {
            if let el = elFor.removeValue(forKey: id) { idFor.removeValue(forKey: AXKey(el: el)) }
            metaFor.removeValue(forKey: id)
        }
        lock.unlock()
    }

    /// An app Claude touched in the last 30 s, or the frontmost app while a Claude client is at work and watching is on.
    private func isActiveLocked(_ w: AppWatch) -> Bool {
        (w.lastUsed != 0 && nowNs() - w.lastUsed < 30_000_000_000) || (w.pid == _frontPid && alwaysWatch && inUseLocked)
    }
    /// Kept warm: the active apps, and the frontmost app whenever "keep watching" is on.
    private func isWarmLocked(_ w: AppWatch) -> Bool {
        isActiveLocked(w) || (w.pid == _frontPid && alwaysWatch)
    }

    /// `kind`, `el`: what the app has reported, and of which control.
    func noteChange(_ pid: pid_t, _ kind: String = "", _ el: AXUIElement? = nil) {
        lock.lock()
        guard let w = watches[pid] else { lock.unlock(); return }
        w.seq += 1; w.changeCount += 1
        if nowNs() >= w.echoUntil, !isSmallLocked(w, kind, el) { w.realChange = w.changeCount }
        lock.unlock()
        scheduleRebuild(w)
    }
    /// No sign of something new in the window: the cursor has moved, the focus has gone to what was in the last picture, or
    /// a text or a bar in it shows something else. (A box that was ticked, or another tab, can bring up others.)
    private func isSmallLocked(_ w: AppWatch, _ kind: String, _ el: AXUIElement?) -> Bool {
        if kind == kAXSelectedTextChangedNotification || kind == broughtHere { return true }
        guard let el, let s = w.snapshot else { return false }
        let focus = [kAXFocusedUIElementChangedNotification, kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification].contains(kind)
        if focus, let own = s.windowElement, CFEqual(own, el) { return true }
        guard focus || kind == kAXValueChangedNotification, let id = idFor[AXKey(el: el)], let n = s.node(id: id) else { return false }
        return focus || textRoles.contains(n.role) || ["AXStaticText", "AXSlider", "AXProgressIndicator", "AXLevelIndicator", "AXBusyIndicator"].contains(n.role)
    }

    /// At most one background re-read per 150 ms per app (more for slow apps), however fast notifications arrive.
    /// When nobody is asking (watching only), once a second is enough.
    private func scheduleRebuild(_ w: AppWatch) {
        lock.lock()
        guard !w.rebuildScheduled, !w.removed, isWarmLocked(w), !away || isActiveLocked(w) else { lock.unlock(); return }
        w.rebuildScheduled = true
        let minGap = isActiveLocked(w) ? max(0.15, w.lastBuildMs * 4 / 1000) : max(1.0, w.lastBuildMs * 10 / 1000)
        let since = w.lastBuilt == 0 ? 10.0 : Double(nowNs() - w.lastBuilt) / 1e9
        let delay = max(0.02, minGap - since)
        lock.unlock()
        buildQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            let read = self.warmRebuild(w)
            self.lock.lock()
            w.rebuildScheduled = false
            // Something changed while the window was being read: once more, after the usual pause.
            let again = read && !w.lastReadBad && w.seq != w.builtSeq
            self.lock.unlock()
            if again { self.scheduleRebuild(w) }
        }
    }

    private func warmTick() {
        ScreenLock.refresh()
        let idle = Activity.anyAge
        lock.lock()
        let back = away && idle < 120
        away = idle >= 120
        let use = inUseLocked || alwaysWatch, front = _frontPid
        let needFront = alwaysWatch && front != 0 && watches[front] == nil
        let now = nowNs()
        // Heartbeat for apps that send no change notifications: 0.9 s while Claude is at work; when only watching, 3 s, and
        // up to 15 s the longer the person has not touched the Mac.
        let due = watches.values.filter { w in
            guard isWarmLocked(w), !w.rebuildScheduled else { return false }
            let age = now - w.lastBuilt
            if w.lastReadBad { return age > 3_000_000_000 }        // an app that does not answer is not asked twice a second
            if isActiveLocked(w) { return w.seq != w.builtSeq || age > 900_000_000 }
            // Nobody asks Claude, but suggestions and quick commands go by this picture. A slow window rests ten times as long as it took.
            let pause = away ? 15 : w.seq != w.builtSeq ? 1 : min(max(3, idle / 4), 15)
            return back || Double(age) > max(pause * 1e9, w.lastBuildMs * 1e7)
        }
        let unsubscribed = watches.values.filter { $0.observer == nil && isWarmLocked($0) && now >= $0.nextObserverTry }
        for w in unsubscribed { w.nextObserverTry = now + 2_000_000_000 }
        lock.unlock()
        if needFront { _ = watch(front) }
        for w in unsubscribed { observerQueue.async { self.installObserver(w) } }
        for w in due { warmRebuild(w) }
        if use { Activity.shared.tick(front: alwaysWatch ? front : 0) }
        if !testMode { TrailFeed.beat(idle: idle, front: front) }
    }

    /// True when the window was read.
    @discardableResult
    private func warmRebuild(_ w: AppWatch) -> Bool {
        guard axTrusted() else { return false }
        if ScreenLock.reallyLocked { return false }            // macOS shows nothing of the apps while the screen is locked
        if Safety.shared.stopped { return false }              // the emergency stop ends reading as well
        if case .blocked = cachedPolicy(w.pid) { return false }        // password managers are never read, not even to keep warm
        rebuild(w, scope: "window", maxNodes: 1500, orWithin: 900_000_000)
        return true
    }

    /// `orWithin`: a picture of the window as it is now, no older than this, will do. Another read may have finished
    /// while this one waited for its turn.
    @discardableResult
    private func rebuild(_ w: AppWatch, scope: String, maxNodes: Int, orWithin ns: UInt64 = 0) -> Snapshot {
        w.buildLock.lock(); defer { w.buildLock.unlock() }
        lock.lock(); let s0 = w.seq, c0 = w.changeCount
        if ns > 0, let c = w.snapshot, w.builtSeq == s0, nowNs() - c.builtAt < ns { lock.unlock(); return c }
        lock.unlock()
        let snap = buildSnapshot(pid: w.pid, scope: scope, maxNodes: maxNodes)
        // The person has shut the app while it was being read: nothing of that is kept, noted or handed on.
        if case .blocked = cachedPolicy(w.pid) { forget(pid: w.pid); return nothing(w.pid, scope) }
        var titleChange: String?
        lock.lock()
        if scope == "window" && maxNodes == 1500 {
            w.lastBuilt = nowNs(); w.lastBuildMs = snap.buildMs
            w.lastReadBad = snap.failed || snap.incomplete
            // A read the app did not answer, or only in part, is not kept: the last good picture stays, and it stays
            // marked as out of date.
            if !w.lastReadBad {
                // A difference found by reading counts as a change, for apps that send no notification for it
                // (when one was sent since this read began, it has been counted already).
                let quiet = w.changeCount == c0
                if let old = w.snapshot, old.hash != snap.hash, quiet { w.changeCount += 1 }
                w.snapChange = quiet ? w.changeCount : c0       // what was noticed during the read may be missing from it
                w.snapshot = snap; w.builtSeq = s0
                if let t = w.title, t != snap.window, !snap.window.isEmpty, alwaysWatch || (w.lastUsed != 0 && nowNs() - w.lastUsed < 30_000_000_000) { titleChange = snap.window }
                w.title = snap.window
            }
        }
        lock.unlock()
        if let titleChange { let t = "“\(clean(titleChange, 70))”"; if TheirOwn.has(bundleId(snap.pid)) { Journal.shared.add("window", "\(snap.app): another window", detail: t) } else { Journal.shared.add("window", "\(snap.app): window is now \(t)") } }
        if scope == "window", !testMode { TrailFeed.seen(snap) }
        return snap
    }

    /// One window of an app, whichever has the focus now. For a look in between: it is not kept.
    func read(window: AXUIElement, pid: pid_t) -> Snapshot {
        if case .blocked = cachedPolicy(pid) { return nothing(pid, "window") }
        let w = watch(pid)
        w.buildLock.lock(); defer { w.buildLock.unlock() }
        let s = buildSnapshot(pid: pid, scope: "window", maxNodes: 1500, window: window)
        if case .blocked = cachedPolicy(pid) { forget(pid: pid); return nothing(pid, "window") }
        return s
    }

    /// In place of a picture of an app that is not read (it holds passwords, or the person keeps Claude9 out of it): the app
    /// is asked nothing and nothing is noted. It counts as failed; `mayRead` says why.
    private func nothing(_ pid: pid_t, _ scope: String) -> Snapshot {
        Snapshot(pid: pid, app: appName(pid), window: "", scope: scope, nodes: [], lines: [], builtAt: nowNs(), buildMs: 0, truncated: false, visited: 0,
                 windowElement: nil, windowFrame: nil, failed: true, incomplete: false, withheld: true)
    }

    /// Returns the control tree. Served from the warm cache when nothing changed since it was built.
    /// Check `failed` on the result: it is set when the app did not answer, and when it is not read at all.
    func see(pid: pid_t, scope: String = "window", fresh: Bool = false, maxNodes: Int = 1500) -> (Snapshot, Bool) {
        // The last safety net: whoever forgets to ask gets nothing.
        if case .blocked = cachedPolicy(pid) { return (nothing(pid, scope), false) }
        let w = watch(pid)
        lock.lock(); let known = w.woken; lock.unlock()
        if !known { wake(pid) }
        lock.lock()
        // The picture in the cache may be from before it woke, or from right after that (the command field wakes the app in front when it opens).
        let slept = w.snapshot.map { $0.builtAt < w.wokenAt || $0.nodes.count < 15 && nowNs() - w.wokenAt < 800_000_000 } ?? (w.wokenAt > 0)
        w.lastUsed = nowNs(); lastActivity = w.lastUsed
        let old = w.snapshot
        if !fresh, !slept, scope == "window", maxNodes == 1500, let c = old, w.builtSeq == w.seq, !c.hollow,
           nowNs() - c.builtAt < 1_400_000_000 {
            hits += 1; lock.unlock(); return (c, true)
        }
        misses += 1
        if !fresh, !slept, scope == "window", maxNodes == 1500 {
            // A read of the window may be under way: its picture will do, if the app has reported nothing since it began.
            lock.unlock(); w.buildLock.lock(); w.buildLock.unlock(); lock.lock()
            if let c = w.snapshot, w.builtSeq == w.seq, !c.hollow, nowNs() - c.builtAt < 1_400_000_000 { lock.unlock(); return (c, true) }
        }
        lock.unlock()
        var s = rebuild(w, scope: scope, maxNodes: maxNodes)
        // It was asleep until now: its pages come within a moment. (A window that really has little in it costs this once.)
        let t0 = nowNs()
        while slept, s.nodes.count < 15, msSince(t0) < 800, !Safety.shared.stopped { usleep(80_000); s = rebuild(w, scope: scope, maxNodes: maxNodes) }
        // A web page is only put together when somebody asks for it: at the first look its frame is empty, a tenth of a second
        // later it is there. A frame that was empty before already belongs to an app that draws everything itself.
        let knew = old.map { o in o.hollow && o.windowElement.flatMap { a in s.windowElement.map { CFEqual(a, $0) } } ?? false } ?? false
        while s.hollow, !knew, msSince(t0) < 450, !Safety.shared.stopped { usleep(40_000); s = rebuild(w, scope: scope, maxNodes: maxNodes) }
        return (s, false)
    }

    /// Before the first action on an app: `wait` compares with how the window looked before it.
    func pictureBefore(_ pid: pid_t) {
        let w = watch(pid)
        lock.lock(); let none = w.snapshot == nil && !w.lastReadBad; lock.unlock()
        if none { _ = see(pid: pid) }
    }

    /// Any client call counts as use: keeps the frontmost app's controls warm.
    func touch() { lock.lock(); lastActivity = nowNs(); lock.unlock() }

    /// The list of an app's window as Claude9 last read it. Reads nothing.
    func latest(_ pid: pid_t) -> Snapshot? {
        lock.lock(); defer { lock.unlock() }
        guard let s = watches[pid]?.snapshot, !s.failed else { return nil }
        return s
    }

    /// What is known about an app's window right now, for Claude9's own display. Reads nothing and changes nothing.
    func peek(_ pid: pid_t) -> (title: String, controls: Int, age: Double, current: Bool)? {
        lock.lock(); defer { lock.unlock() }
        guard let w = watches[pid], let s = w.snapshot, !s.failed else { return nil }
        return (w.title ?? s.window, s.nodes.count, Double(nowNs() - s.builtAt) / 1e9, w.builtSeq == w.seq)
    }

    /// The window `see` reads: the focused one, else the main one, else the first.
    private func currentWindow(_ app: AXUIElement) -> AXUIElement? {
        axElement(app, "AXFocusedWindow") ?? axElement(app, "AXMainWindow") ?? (axAttr(app, "AXWindows") as? [AXUIElement])?.first
    }

    private func buildSnapshot(pid: pid_t, scope: String, maxNodes: Int, window: AXUIElement? = nil) -> Snapshot {
        let t0 = nowNs()
        let app = appElement(pid)
        var root = app
        var rootIsApp = true
        var winTitle = ""
        var winEl: AXUIElement?
        var failed = false
        if let window {
            root = window; rootIsApp = false; winEl = window; winTitle = axString(window, "AXTitle") ?? ""
        } else if scope == "window" {
            let (v, e) = axRead(app, "AXFocusedWindow")
            if e == .cannotComplete {
                failed = true           // busy or hung: an empty list would be taken for an empty window
            } else {
                var w: AXUIElement?
                if let v, CFGetTypeID(v) == AXUIElementGetTypeID() { w = (v as! AXUIElement) }
                if w == nil { w = axElement(app, "AXMainWindow") ?? (axAttr(app, "AXWindows") as? [AXUIElement])?.first }
                if let w { root = w; rootIsApp = false; winEl = w; winTitle = axString(w, "AXTitle") ?? "" }
            }
        } else if scope == "menubar", let m = axElement(app, "AXMenuBar") { root = m; rootIsApp = false }

        struct Raw {
            let el: AXUIElement; let role, label, value, fullLabel, fullValue: String
            let cut: Bool; let frame, visible: CGRect; let enabled: Bool
        }
        var raws: [Raw] = []; raws.reserveCapacity(256)
        let veiled = KeptOut.veiled(pid)         // the banners of an app that the person keeps Claude9 out of, say
        var seen = veiled
        // Each element carries the rectangle it can be seen in: the window, narrowed by every scrolling area on
        // the way down. What lies outside it is skipped together with everything inside it.
        let winFrame = winEl.flatMap(axFrame)
        var stack: [(AXUIElement, CGRect?)] = failed ? [] : [(root, winFrame?.insetBy(dx: -2, dy: -2))]
        var visited = 0, truncated = false, strikes = 0, timeouts = 0, incomplete = false, withheld = !veiled.isEmpty
        var helper: pid_t = 0           // the helper process whose content was last found to be readable
        var hollow = false, page: CGRect?
        while let (el, clip) = stack.popLast() {
            if raws.count >= maxNodes || visited >= maxNodes * 5 { truncated = true; break }
            guard seen.insert(AXKey(el: el)).inserted else { continue }
            // Content that another process draws inside this window follows that process's own rule too.
            let owner = axPid(el)
            if owner != pid, owner != helper {
                if case .blocked = cachedPolicy(owner) { withheld = true; continue }
                helper = owner
            }
            visited += 1
            var vals: CFArray?
            let err = AXUIElementCopyMultipleAttributeValues(el, attrNames, AXCopyMultipleAttributeOptions(rawValue: 0), &vals)
            if err == .cannotComplete {
                // Each such read costs the full timeout. Twice in a row: the app has stopped answering, and there is
                // no picture. Now and then: a part of the window (a busy web page, say) does not answer. What is
                // inside it is missing then, and the list says so; three of them are enough waiting.
                strikes += 1; timeouts += 1
                if strikes >= 2 || visited == 1 { failed = true; break }
                incomplete = true
                if timeouts >= 3 { break }
                continue
            }
            guard err == .success, let arr = vals as? [AnyObject], arr.count == 9 else { continue }
            strikes = 0
            var role = arr[0] as? String ?? ""
            // An application is never inside a window, a menu bar or another application. macOS answers that way
            // while the screen is locked (every request comes back as the application itself): that is no picture
            // of the window, and it must not replace the last real one.
            if role == "AXApplication" && !(rootIsApp && visited == 1) { failed = true; break }
            // macOS reports password fields as a text field with this subrole.
            if (arr[1] as? String) == "AXSecureTextField" { role = "AXSecureTextField" }
            var frame: CGRect?
            if let pos = axPoint(arr[5]), let size = axSize(arr[6]), size.width > 0, size.height > 0 { frame = CGRect(origin: pos, size: size) }
            let isMenu = role.hasPrefix("AXMenu")
            if let clip, let frame, !isMenu, visited > 1, !clip.intersects(frame) { continue }
            var inner = clip
            if isMenu { inner = nil }                           // menus reach outside their window
            else if role == "AXScrollArea" || role == "AXWebArea", let frame { inner = clip.map { $0.intersection(frame) } ?? frame }
            if role == "AXWebArea", let inner, inner.width * inner.height > (page.map { $0.width * $0.height } ?? 0) { page = inner }
            // Tables list every row (and every cell again per column): take only the rows on screen.
            var kids = arr[8] as? [AXUIElement]
            if role == "AXTable" || role == "AXOutline" {
                if let rows = axAttr(el, "AXVisibleRows") as? [AXUIElement] {
                    kids = rows
                    if let h = axElement(el, "AXHeader") { kids?.insert(h, at: 0) }
                }
            } else if role == "AXList", let vis = axAttr(el, "AXVisibleChildren") as? [AXUIElement], !vis.isEmpty {
                kids = vis
            }
            if let kids { for k in kids.reversed() { stack.append((k, inner)) } }
            let title = arr[2] as? String ?? ""
            let desc = arr[3] as? String ?? ""
            var value = ""
            if role == "AXSecureTextField" { value = "" }          // password fields are never read
            else if let s = arr[4] as? String { value = s } else if let n = arr[4] as? NSNumber { value = n.stringValue }
            var label = title.isEmpty ? desc : title
            if label.isEmpty && role == "AXStaticText" { label = value; value = "" }
            if kids?.isEmpty ?? true, label.isEmpty, value.isEmpty, ["AXGroup", "AXScrollArea", "AXWebArea", "AXUnknown"].contains(role), let frame, let winFrame {
                let v = frame.intersection(winFrame)
                if !v.isNull, v.width * v.height * 4 > winFrame.width * winFrame.height { hollow = true }
            }
            guard !label.isEmpty || !value.isEmpty || actionable.contains(role) else { continue }
            guard let frame else { continue }
            var visible = frame
            if let clip { let v = frame.intersection(clip); if !v.isNull && !v.isEmpty { visible = v } }
            let enabled = (arr[7] as? NSNumber)?.boolValue ?? true
            let l = capped(label), v = capped(value)
            raws.append(Raw(el: el, role: role, label: clean(l.text), value: clean(v.text, 80),
                            fullLabel: l.text, fullValue: v.text, cut: l.cut || v.cut,
                            frame: frame, visible: visible, enabled: enabled))
        }

        var nodes: [Node] = []; nodes.reserveCapacity(raws.count)
        var lines: [String] = []; lines.reserveCapacity(raws.count)
        if failed { raws.removeAll() }
        lock.lock()
        if elFor.count > 50_000 { elFor.removeAll(); idFor.removeAll(); metaFor.removeAll() }
        for r in raws {
            let key = AXKey(el: r.el)
            let id: Int
            if let e = idFor[key] { id = e } else { id = nextId; nextId += 1; idFor[key] = id; elFor[id] = r.el }
            let was = metaFor[id]
            metaFor[id] = IdMeta(frame: r.frame, visible: r.visible, owner: pid, role: r.role, label: r.label,
                                 renamed: was.map { $0.renamed || $0.label != r.label } ?? false)
            nodes.append(Node(id: id, role: r.role, label: r.label, value: r.value, fullLabel: r.fullLabel,
                              fullValue: r.fullValue, cut: r.cut, frame: r.frame, enabled: r.enabled))
        }
        lock.unlock()
        for n in nodes {
            var l = "\(n.id) \(n.role.dropFirst(2))"
            if !n.label.isEmpty { l += " \"\(n.label)\"" }
            if !n.value.isEmpty { l += " =\"\(n.value)\"" }
            l += " " + frameText(n.frame)
            if !n.enabled { l += " disabled" }
            lines.append(l)
        }
        return Snapshot(pid: pid, app: appName(pid), window: winTitle, scope: scope, nodes: nodes, lines: lines,
                        builtAt: nowNs(), buildMs: msSince(t0), truncated: truncated, visited: visited,
                        windowElement: winEl, windowFrame: winFrame, failed: failed,
                        incomplete: incomplete && !failed, withheld: withheld, page: page, hollow: hollow && !failed)
    }

    /// For `wait`: looks through the whole text of the controls whose text was too long to keep. One more read for
    /// each of them, so `see` does not do it.
    func containsInFull(_ s: Snapshot, _ q: String) -> Bool {
        for n in s.nodes where n.cut {
            guard let el = element(id: n.id) else { continue }
            for attr in ["AXValue", "AXTitle", "AXDescription"] {
                if let t = axString(el, attr), t.range(of: q, options: .caseInsensitive) != nil { return true }
            }
        }
        return false
    }

    // MARK: element lookup

    func element(id: Int) -> AXUIElement? { lock.lock(); defer { lock.unlock() }; return elFor[id] }
    /// A control was asked for by its number. When its name is asked for next, it may be another one that is meant (see `find`).
    func pointed(at id: Int) { lock.lock(); if let m = metaFor[id], !textRoles.contains(m.role) { watches[m.owner]?.lastFound = id }; lock.unlock() }
    /// What was noted about a control when it was last listed.
    func meta(id: Int) -> IdMeta? { lock.lock(); defer { lock.unlock() }; return metaFor[id] }

    /// Finds a control by its name in the app's window. Throws when the app does not answer, and when several
    /// controls in different places go by that name: acting on the first of them would be a guess.
    /// `told` gets the ones that the answer lists then. Also returned: how many were looked through, when the window has more.
    func find(text: String, role: String?, pid: pid_t, told: (Node) -> Void = { _ in }) throws -> (AXUIElement, Node, Int?)? {
        let q = text.lowercased()
        let wantRole = role.map { $0.lowercased() }.map { $0.hasPrefix("ax") ? String($0.dropFirst(2)) : $0 }
        func pool(_ s: Snapshot) -> [Node] { wantRole == nil ? s.nodes : s.nodes.filter { $0.role.lowercased().hasSuffix(wantRole!) } }
        func named(_ n: Node) -> Bool { n.label.lowercased() == q || n.fullLabel.lowercased() == q }
        /// The one control meant by a name. A name often belongs to a control and also to the text inside it: then
        /// the control counts.
        func pick(_ found: [Node]) throws -> Node? {
            guard found.count > 1 else { return found.first }
            var list = found
            func prefer(_ test: (Node) -> Bool) { let some = list.filter(test); if !some.isEmpty { list = some } }
            if let wantRole { prefer { $0.role.lowercased() == "ax" + wantRole } }
            prefer { actionable.contains($0.role) }
            prefer { $0.enabled }
            let first = list[0]
            func samePlace(_ a: CGRect, _ b: CGRect) -> Bool { a.insetBy(dx: -2, dy: -2).contains(b) || b.insetBy(dx: -2, dy: -2).contains(a) }
            if list.dropFirst().allSatisfy({ samePlace($0.frame, first.frame) }) { return first }
            let shown = list.prefix(8).map { n in
                told(n)
                return "\(n.id) \(n.role.dropFirst(2)) \"\(clean(n.label.isEmpty ? n.value : n.label, 60))\" \(frameText(n.frame))"
            }
            throw C9Error("Not done: \(list.count) controls in \(appName(pid)) match “\(clean(text, 60))”. Use the id of the one you mean:\n"
                + shown.joined(separator: "\n") + (list.count > 8 ? "\n… and \(list.count - 8) more" : ""))
        }
        // Fast path: Claude's own previous step may have changed the window since the last read, but the app has
        // reported nothing (or only the echo of typed text), and a control with exactly this label was in that read
        // moments ago. If the app still shows that same window, one call asks the control itself whether it is still
        // in the same place under that name, instead of reading the whole window again. One that has moved may have
        // scrolled out of view: then the window is read. It is also read once the app has reported a change: a panel
        // may have opened that has a control of the same name, and the old one would not know. What asks “Delete?” often
        // has a “Delete” of its own: for the control that was the last one, any notice at all will do. (And in a web page,
        // where much comes up without one, none is needed.)
        lock.lock()
        let w = watches[pid]
        let last = (w != nil && w!.builtSeq != w!.seq && standsLocked(w!)) ? w!.snapshot : nil
        let again = w?.lastFound ?? 0, silent = w.map { $0.snapChange >= $0.changeCount } ?? true
        lock.unlock()
        func found(_ n: Node, _ el: AXUIElement, in s: Snapshot) -> (AXUIElement, Node, Int?) {
            lock.lock(); defer { lock.unlock() }
            lastActivity = nowNs()
            if let w = watches[pid] { w.lastUsed = lastActivity; if !textRoles.contains(n.role) { w.lastFound = n.id } }
            return (el, n, s.truncated ? s.nodes.count : nil)
        }
        if let last, nowNs() - last.builtAt < 5_000_000_000, let lastWindow = last.windowElement,
           let n = try? pick(pool(last).filter(named)), n.id != again || silent && !isChromium(pid) && !isBrowser(pid), let el = element(id: n.id),
           let now = currentWindow(appElement(pid)), CFEqual(now, lastWindow) {
            var vals: CFArray?
            if AXUIElementCopyMultipleAttributeValues(el, liveAttrs, AXCopyMultipleAttributeOptions(rawValue: 0), &vals) == .success,
               let a = vals as? [AnyObject], a.count == 4, let p = axPoint(a[2]), let sz = axSize(a[3]), sz.width > 0, sz.height > 0 {
                let title = a[0] as? String ?? "", desc = a[1] as? String ?? ""
                let live = title.isEmpty ? desc : title
                if live.lowercased() == q || clean(live).lowercased() == q, meta(id: n.id)?.frame == CGRect(origin: p, size: sz) { return found(n, el, in: last) }
            }
        }
        func search(_ snap: Snapshot) throws -> Node? {
            if snap.failed { try mayRead(pid); throw C9Error("\(appName(pid)) is not answering Accessibility requests right now (it may be busy). Try again in a moment.") }
            let nodes = pool(snap)
            // By name: exact, then as part of a longer name. Last, by the value a control shows (the item a pop-up
            // button has selected, say) but never by what a text field happens to contain.
            if let n = try pick(nodes.filter(named)) { return n }
            let signs = plainSigns(q)
            if let n = try pick(nodes.filter { plainSigns($0.fullLabel.lowercased()) == signs }) { return n }
            // Where only part of the window was read, a longer name is no substitute: the exact one may be in the rest.
            if snap.truncated || snap.incomplete {
                throw C9Error("No control named exactly “\(clean(text, 80))” among the \(snap.nodes.count) that were read in \(appName(pid)), and "
                    + (snap.truncated ? "the window has more than that. Call see with query and a higher max_nodes, then use the id."
                                      : "part of its window did not answer. Call see again, then use the id."))
            }
            // A longer name is meant when it begins with the words, or when they are a good part of it. Otherwise they only happen
            // to stand in it (“… to continue your chat”): that is enough for the one control on a page that has them, but not for
            // a sentence, nor for one of the buttons that a browser has around its page.
            let part = nodes.filter { namesPartly($0.label.lowercased(), q) || namesPartly($0.fullLabel.lowercased(), q) }
            let near = part.filter { namesMostly($0.label.lowercased(), q) || namesMostly($0.fullLabel.lowercased(), q) }
            let some = near.isEmpty ? part.filter { n in actionable.contains(n.role) && snap.page.map { $0.contains(CGPoint(x: n.frame.midX, y: n.frame.midY)) } ?? true } : near
            // The page may have one of exactly that name further down. Then that is it, or Claude is asked which one it means.
            if !some.isEmpty, snap.page != nil, wantRole == nil, let far = Page.find(text, pid, secs: 0.3, controls: true) {
                if near.isEmpty { return nil }                  // (who looks for it goes on to look there)
                let role = axString(far, "AXRole") ?? "AXButton", id = number(far, pid, role, clean(text))
                throw C9Error("Not done: “\(clean(text, 60))” is a part of what stands in the window of \(appName(pid)), and the whole name of something further down on the page. Use the id of the one you mean:\n"
                    + near.prefix(5).map { "\($0.id) \($0.role.dropFirst(2)) \"\(clean($0.label.isEmpty ? $0.value : $0.label, 60))\" \(frameText($0.frame))" }.joined(separator: "\n")
                    + "\n\(id) \(role.dropFirst(2)) \"\(clean(text, 60))\" further down on the page")
            }
            return try pick(some)
                ?? pick(nodes.filter { !textRoles.contains($0.role) && namesPartly($0.fullValue.lowercased(), q) && namesMostly($0.fullValue.lowercased(), q) })
        }
        var (snap, kept) = see(pid: pid), reach = 1500
        // Claude is shown more of a big window than is kept warm: a name that is not in the warm part is looked for in all of that.
        if snap.truncated, try pick(pool(snap).filter(named)) == nil {
            reach = 4000
            lock.lock(); let wide = watches[pid]?.wide; lock.unlock()
            if kept, let wide, wide.builtAt > snap.builtAt { snap = wide }
            else { (snap, kept) = see(pid: pid, maxNodes: reach); lock.lock(); watches[pid]?.wide = snap; lock.unlock() }
        }
        var hit = try search(snap)
        // An app that sends no notices may use the same control for another item by now.
        if kept, let n = hit, let el = element(id: n.id), !isStill(n, el, by: q) { snap = see(pid: pid, fresh: true, maxNodes: reach).0; hit = try search(snap) }
        guard let n = hit, let el = element(id: n.id) else { return nil }
        return found(n, el, in: snap)
    }

    /// Asks a control whether it still goes by what the picture says of it, with one call. An app that does not answer
    /// in time counts as yes: the step itself will find out.
    private func isStill(_ n: Node, _ el: AXUIElement, by q: String) -> Bool {
        // Found by the value it shows (never so for a text field, whose value is not asked for here).
        let byValue = !textRoles.contains(n.role) && !namesPartly(n.fullLabel.lowercased(), q), text = n.role == "AXStaticText"
        var vals: CFArray?
        let err = AXUIElementCopyMultipleAttributeValues(el, byValue || text ? liveValueAttrs : liveAttrs, AXCopyMultipleAttributeOptions(rawValue: 0), &vals)
        if err == .cannotComplete { return true }
        guard err == .success, let a = vals as? [AnyObject], a.count >= 4 else { return false }
        let title = a[0] as? String ?? "", desc = a[1] as? String ?? ""
        let value = a.count < 5 ? "" : a[4] as? String ?? (a[4] as? NSNumber)?.stringValue ?? ""
        let name = title.isEmpty ? desc : title
        return capped(name.isEmpty && text ? value : name).text == n.fullLabel && (!byValue || text || capped(value).text == n.fullValue)
    }

    /// The number of a control that is in no list, because it is not in view.
    private func number(_ el: AXUIElement, _ pid: pid_t, _ role: String, _ label: String) -> Int {
        let f = axFrame(el) ?? .zero, key = AXKey(el: el)
        lock.lock(); defer { lock.unlock() }
        let id: Int
        if let e = idFor[key] { id = e } else { id = nextId; nextId += 1; idFor[key] = id; elFor[id] = el }
        if metaFor[id] == nil { metaFor[id] = IdMeta(frame: f, visible: f, owner: pid, role: role, label: label) }
        return id
    }

    // MARK: change tracking for wait

    func markAction(_ pid: pid_t) {
        let w = watch(pid)
        wake(pid)
        lock.lock()
        w.changeMarker = w.changeCount; w.lastUsed = nowNs(); lastActivity = w.lastUsed; lastAgentAction = w.lastUsed
        w.realBefore = w.realChange; w.echoUntil = 0
        lock.unlock()
    }
    func didAct(_ pid: pid_t) { lock.lock(); watches[pid]?.seq += 1; actsIn[pid, default: 0] += 1; lastAgentAction = nowNs(); lock.unlock() }
    /// Claude is about to bring an app to the front: what macOS reports next is not the person's doing.
    func willBring() {
        lock.lock(); lastAgentAction = nowNs(); lock.unlock()
        if uiEnabled { DispatchQueue.main.async { Island.shared.brings() } }
    }
    /// How often Claude has done something in this app. What the person does there does not count.
    func acts(_ pid: pid_t) -> Int { lock.lock(); defer { lock.unlock() }; return actsIn[pid] ?? 0 }
    /// The change count just before the last action on this app; with no action yet, the count as it is now.
    func marker(_ pid: pid_t) -> Int {
        lock.lock(); defer { lock.unlock() }
        guard let w = watches[pid] else { return 0 }
        return w.changeMarker < 0 ? w.changeCount : w.changeMarker
    }
    /// There was an action on this app, so "since the last action" means something.
    func hasMarker(_ pid: pid_t) -> Bool { lock.lock(); defer { lock.unlock() }; return (watches[pid]?.changeMarker ?? -1) >= 0 }
    func changes(_ pid: pid_t) -> Int { lock.lock(); defer { lock.unlock() }; return watches[pid]?.changeCount ?? 0 }
    func consumeChanges(_ pid: pid_t) { lock.lock(); if let w = watches[pid] { w.changeMarker = w.changeCount }; lock.unlock() }

    /// Said at the end of a step that has only put the cursor or text into a field. What the app has reported since the
    /// step began, and reports in the next moment, is the echo of that and not a new panel: filling in a form does not
    /// read the whole window again for every field.
    func onlyTyped(_ pid: pid_t) {
        lock.lock(); defer { lock.unlock() }
        if let w = watches[pid] { w.realChange = w.realBefore; w.echoUntil = nowNs() + 60_000_000 }
    }
    /// After a wait: what has come up meanwhile may be what was waited for, so every notice until now counts. `blind`: nobody
    /// has looked in that time. A web page often says nothing of what comes up in it: its picture is out of date then.
    func waited(blind: Bool) {
        lock.lock(); let used = watches.values.filter { w in w.realChange = w.changeCount; return blind && isActiveLocked(w) }; lock.unlock()
        for w in used where isChromium(w.pid) || isBrowser(w.pid) { lock.lock(); w.seq += 1; w.snapChange = -1; lock.unlock() }
    }
    /// The app has reported nothing new since its window was last read: small things, or the echo of what Claude has typed.
    private func standsLocked(_ w: AppWatch) -> Bool { w.snapChange >= w.realChange }
}
