import AppKit
import ApplicationServices
import Carbon.HIToolbox

let stopText = "Emergency stop is engaged: Claude9 neither reads the screen nor acts. Only the user can resume, in the notch or in the C9 menu. Do not retry; tell the user."
/// The same for the user themselves.
let stopNote = "Emergency stop is engaged. Press Resume in the notch or in the C9 menu first."

/// ~/Library/Application Support/Claude9, readable by the user only.
func supportDir() -> URL {
    let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude9")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    return dir
}

private let auditQueue = DispatchQueue(label: "claude9.audit", qos: .utility)
private let auditStamp = ISO8601DateFormatter()

private var auditLines = 0
/// Adds one line to ~/Library/Logs/Claude9/actions.log without holding up the caller. The file is only ever
/// added to, never rewritten. Typed text is never passed in. At 8 MB (months of work) it becomes actions.old.log, in the
/// place of the one before, and a new one begins.
func audit(_ s: String) {
    let at = Date()
    auditQueue.async {
        // What the tests do is not something that happened on this Mac for the person.
        let dir = testMode ? URL(fileURLWithPath: (socketPath as NSString).deletingLastPathComponent)
                           : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Claude9")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // One entry, one line: a control's label cannot start a line of its own.
        let body = Quiet.line(s).replacingOccurrences(of: "\n", with: "⏎").replacingOccurrences(of: "\r", with: "⏎")
        let line = Array("\(auditStamp.string(from: at)) \(body)\n".utf8)
        let file = dir.appendingPathComponent("actions.log").path
        if auditLines % 1000 == 0 {
            var st = stat()
            if lstat(file, &st) == 0, st.st_size > (testMode ? 100_000 : 8_000_000) { rename(file, dir.appendingPathComponent("actions.old.log").path) }
        }
        auditLines += 1
        let fd = open(file, O_WRONLY | O_APPEND | O_CREAT, 0o600)
        guard fd >= 0 else { return }
        _ = line.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        close(fd)
    }
}

final class ButtonTarget: NSObject {
    let fn: () -> Void
    init(_ fn: @escaping () -> Void) { self.fn = fn }
    @objc func fire() { fn() }
}

// MARK: - screen lock

/// Whether the Mac's screen is locked, or this login session is not the one on the screen. Nobody can watch or
/// stop Claude9 then, real key presses would go into the lock screen's password field, and macOS itself answers
/// Accessibility requests with empty placeholders instead of what apps show. So while the screen is locked
/// Claude9 neither reads nor acts. (status, events, listen and say go on working.)
enum ScreenLock {
    private static let lock = NSLock()
    private static var cached = false
    private static var readAt: UInt64 = 0
    private static var simulated = false

    static let refusal = "Not done: the Mac's screen is locked, so nobody can watch or stop what Claude9 does. It acts again once the user unlocks the screen. Do not retry in a loop; tell the user."
    static let unreadable = "Not available: the Mac's screen is locked. While it is locked macOS does not show the contents of apps to other apps, and Claude9 neither reads nor acts. Do not retry in a loop; events reports when the user unlocks the screen."

    private static func read() -> Bool {
        guard let d = CGSessionCopyCurrentDictionary() as? [String: Any] else { return true }      // no login session on a screen
        if (d["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue == true { return true }
        if let onConsole = d["kCGSSessionOnConsoleKey"] as? NSNumber, !onConsole.boolValue { return true }   // switched to another user
        return false
    }

    /// Keeps what the system said, and notes a change in the log and in the event feed.
    private static func record(_ v: Bool) {
        lock.lock(); let was = cached; cached = v; readAt = nowNs(); lock.unlock()
        guard v != was else { return }
        audit(v ? "screen locked: Claude9 will not read or act until it is unlocked" : "screen unlocked")
        Journal.shared.add("user", v ? "the screen was locked: Claude9 will not read or act until the user unlocks it" : "the user unlocked the screen")
    }

    /// Asked from the system at this moment. Used before every real pointer or keyboard event.
    static var lockedNow: Bool {
        lock.lock(); let sim = simulated; lock.unlock()
        if sim { return true }
        let v = read()
        record(v)
        return v
    }

    /// The real state as last recorded (never the test stand-in). It is refreshed twice a second and on the
    /// system's lock and unlock notices; if neither happened in the last two seconds it is asked again here.
    static var reallyLocked: Bool {
        lock.lock()
        let fresh = readAt != 0 && nowNs() - readAt < 2_000_000_000, v = cached
        lock.unlock()
        if fresh { return v }
        let r = read()
        record(r)
        return r
    }

    /// True while Claude9 must neither read nor act: the screen is locked, or a test stands in for that.
    /// There is no exception for test runs.
    static var blocked: Bool {
        lock.lock(); let sim = simulated; lock.unlock()
        return sim || reallyLocked
    }

    /// For what only listens and writes in the notch. A test copy on a stage outside the screen shows nothing there and has
    /// no microphone, so it need not wait for the screen to be unlocked. Reading and acting always go by `blocked`.
    static var hushed: Bool {
        guard offStage else { return blocked }
        lock.lock(); defer { lock.unlock() }
        return simulated
    }

    /// Called twice a second from the engine's timer, so that asking costs next to nothing on the way to an answer.
    static func refresh() { record(read()) }

    /// Main thread, once: learn the state now and follow the system's lock and unlock notices.
    static func start() {
        record(read())
        let dc = DistributedNotificationCenter.default()
        dc.addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in record(true) }
        // Unlocking is believed only from the system's own state, not from a notice any program can post.
        dc.addObserver(forName: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { _ in record(read()) }
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { _ in record(true) }
        nc.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { _ in record(read()) }
    }

    /// Test runs only: stands in for a locked screen.
    static func simulate(_ on: Bool) { lock.lock(); simulated = on; lock.unlock() }
}

// MARK: - emergency stop and confirmation

/// Emergency stop and human confirmation. Nothing here can be driven through MCP:
/// only the person at the Mac can resume after a stop or approve a risky action.
final class Safety {
    static let shared = Safety()
    private let lock = NSLock()
    private var _stopped = false
    private var _confirmAll = false
    private var _stopKeyLabel: String?              // nil: the hotkey is not registered
    private var _barKeyLabel = "not registered", _barKeyName: String?
    private var _muteKey: EventHotKeyRef?, _muteKeyLabel: String?

    /// Window number of the confirmation panel while one is showing (main thread).
    private(set) var confirmWindowNumber = 0
    private var stopKey: EventHotKeyRef?
    private var barKey: EventHotKeyRef?
    private var stopKeyCode: UInt32 = 0, stopKeyShift = false
    private var handlerInstalled = false
    var onChange: (() -> Void)?

    private static var stopFile: URL { supportDir().appendingPathComponent("stopped") }

    private init() {
        guard !testMode else { return }
        // Both outlast a crash or a restart: a stop is lifted by the person, not by starting Claude9 again.
        _stopped = FileManager.default.fileExists(atPath: Safety.stopFile.path)
        _confirmAll = UserDefaults.standard.bool(forKey: "confirmAll")
        if _stopped {
            audit("started with the emergency stop still engaged")
            Journal.shared.add("stop", "Claude9 started with the emergency stop still engaged. It neither reads nor acts until the user resumes it.")
        }
    }

    var stopped: Bool { lock.lock(); defer { lock.unlock() }; return _stopped }
    var confirmAll: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _confirmAll }
        set {
            lock.lock(); _confirmAll = newValue; lock.unlock()
            if !testMode { UserDefaults.standard.set(newValue, forKey: "confirmAll") }
        }
    }
    /// "⌃Space", or why there is none.
    var barKeyLabel: String { lock.lock(); defer { lock.unlock() }; return _barKeyLabel }
    /// Only the keys, without the reason. Nil: there are none.
    var barKeyName: String? { lock.lock(); defer { lock.unlock() }; return _barKeyName }
    /// "⌃⌥⌘.", or nil when the hotkey could not be registered (the menu still stops Claude9).
    var stopKeyLabel: String? { lock.lock(); defer { lock.unlock() }; return _stopKeyLabel }
    /// A few words for hints: how to stop everything.
    var stopHint: String { stopKeyLabel.map { "\($0) stops everything" } ?? "C9 menu › Emergency Stop stops everything" }

    func stop(_ why: String) {
        lock.lock(); _stopped = true; lock.unlock()
        if !testMode {
            FileManager.default.createFile(atPath: Safety.stopFile.path, contents: Data("stopped (\(why))\n".utf8),
                                           attributes: [.posixPermissions: 0o600])
        }
        audit("EMERGENCY STOP (\(why))")
        Journal.shared.add("stop", "EMERGENCY STOP by the user (\(why)). Claude9 neither reads nor acts until the user resumes it.")
        Journal.shared.wake()
        AgentHub.shared.stopAll(reason: "emergency stop")
        Parts.stopped()
        Hold.end()
        DispatchQueue.main.async { for a in self.line { self.answered(a, nil, .silent) }; self.onChange?() }
    }
    func resume() {
        lock.lock(); _stopped = false; lock.unlock()
        if !testMode { try? FileManager.default.removeItem(at: Safety.stopFile) }
        audit("resumed by user")
        Journal.shared.add("stop", "the user resumed Claude9")
        DispatchQueue.main.async { self.onChange?() }
    }

    // MARK: hotkeys (main thread)

    private let hotKeySignature = OSType(0x4339_4553)

    /// Global hotkeys: ⌃⌥⌘. stops everything, ⌃Space opens the command bar. They work whichever app is in
    /// front and need no permission. The stop key is the key that types a period in the active keyboard layout.
    func installHotKeys() {
        if !handlerInstalled {
            var spec = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                        EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
            let st = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var hk = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &hk)
                let down = event.map(GetEventKind) == UInt32(kEventHotKeyPressed)
                if hk.id == 1 { if down { Safety.shared.stop("hotkey") } }
                else if hk.id == 2 { DispatchQueue.main.async { if down { Senses.keyDown() } else { Senses.keyUp() } } }
                else if hk.id == 3, down { DispatchQueue.main.async { Senses.toggleMute() } }
                return noErr
            }, spec.count, &spec, nil, nil)
            handlerInstalled = st == noErr
            if st != noErr {
                NSLog("Claude9: the hotkey handler could not be installed (\(st))")
                audit("hotkeys are not available (handler error \(st)); the C9 menu still stops Claude9")
            }
        }
        KeyLayout.follow { [weak self] in
            self?.registerStopKey()
            self?.registerBarKey()
            self?.muteKey(on: Senses.always)
            self?.onChange?()
        }
        registerStopKey()
        registerBarKey()
        muteKey(on: Senses.always)
    }

    /// ⌃⌥M, only for as long as Claude9 listens the whole time: otherwise there is nothing to mute, and other apps keep it.
    func muteKey(on: Bool) {
        if let k = _muteKey { UnregisterEventHotKey(k); _muteKey = nil }
        var label: String?
        if on, handlerInstalled {
            var ref: EventHotKeyRef?
            if RegisterEventHotKey(UInt32(KeyLayout.key(typing: "m")?.code ?? CGKeyCode(kVK_ANSI_M)), UInt32(controlKey | optionKey), EventHotKeyID(signature: hotKeySignature, id: 3), GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
                _muteKey = ref; label = "⌃⌥M"
            }
        }
        lock.lock(); _muteKeyLabel = label; lock.unlock()
    }
    /// Nil: another app has the key, or there is nothing to mute.
    var muteKeyLabel: String? { lock.lock(); defer { lock.unlock() }; return _muteKeyLabel }

    private func registerStopKey() {
        let k = KeyLayout.stopKey
        let code = UInt32(k.code), shift = k.shift
        if stopKey != nil, code == stopKeyCode, shift == stopKeyShift { return }
        if let old = stopKey { UnregisterEventHotKey(old); stopKey = nil }
        stopKeyCode = code; stopKeyShift = shift
        var label: String?
        if handlerInstalled {
            let mods = UInt32(controlKey | optionKey | cmdKey | (shift ? shiftKey : 0))
            var ref: EventHotKeyRef?
            let st = RegisterEventHotKey(code, mods, EventHotKeyID(signature: hotKeySignature, id: 1), GetApplicationEventTarget(), 0, &ref)
            if st == noErr, let ref { stopKey = ref; label = shift ? "⌃⌥⇧⌘." : "⌃⌥⌘." }
            else {
                NSLog("Claude9: the emergency-stop hotkey could not be registered (\(st))")
                audit("the emergency-stop hotkey could not be registered (error \(st)); the C9 menu still stops Claude9")
            }
        }
        lock.lock(); _stopKeyLabel = label; lock.unlock()
    }

    /// The keys that open the notch: ⌃Space, or the next ones that are free.
    struct BarKey: Equatable {
        let name: String, mods: Int
        static let all = [BarKey(name: "⌃Space", mods: controlKey), BarKey(name: "⌃⌥Space", mods: controlKey | optionKey), BarKey(name: "⌃⇧Space", mods: controlKey | shiftKey)]
        /// macOS keeps its own shortcuts for itself: who registers one of them hears nothing of it, and is not even told. With two keyboard languages ⌃Space and
        /// ⌃⌥Space go to the next one. `own`: code, modifiers and whether it is switched on, from System Settings › Keyboard.
        static func free(_ own: [(code: Int, mods: Int, on: Bool)]) -> [BarKey] {
            let any = controlKey | optionKey | shiftKey | cmdKey
            return all.filter { k in !own.contains { $0.on && $0.code == kVK_Space && $0.mods & any == k.mods } }
        }
        static var macOwn: [(code: Int, mods: Int, on: Bool)] {
            var list: Unmanaged<CFArray>?
            guard CopySymbolicHotKeys(&list) == noErr, let l = list?.takeRetainedValue() as? [[String: Any]] else { return [] }
            return l.map { (($0[kHISymbolicHotKeyCode] as? NSNumber)?.intValue ?? -1, ($0[kHISymbolicHotKeyModifiers] as? NSNumber)?.intValue ?? 0, ($0[kHISymbolicHotKeyEnabled] as? NSNumber)?.boolValue ?? false) }
        }
        static func label(_ got: BarKey?, _ free: [BarKey]) -> String {
            guard let got else { return "not registered (macOS or another app has ⌃Space, ⌃⌥Space and ⌃⇧Space); use the C9 menu" }
            return got.name + (got == all[0] ? "" : free.contains(all[0]) ? " (⌃Space is taken by another app)" : " (macOS uses ⌃Space itself)")
        }
    }
    private var barKeysFree: [BarKey] = []
    /// Again whenever the languages may have changed, and when the menu opens: which keys macOS wants for itself can change at any time. (Main thread.)
    func registerBarKey() {
        guard handlerInstalled else { return }
        let free = BarKey.free(BarKey.macOwn)
        if barKey != nil, free == barKeysFree { return }
        if let old = barKey { UnregisterEventHotKey(old); barKey = nil }
        barKeysFree = free
        var got: BarKey?
        for k in free where got == nil {
            var ref: EventHotKeyRef?
            if RegisterEventHotKey(UInt32(kVK_Space), UInt32(k.mods), EventHotKeyID(signature: hotKeySignature, id: 2), GetApplicationEventTarget(), 0, &ref) == noErr, let ref { barKey = ref; got = k }
        }
        lock.lock(); _barKeyLabel = BarKey.label(got, free); _barKeyName = got?.name; lock.unlock()
    }

    // MARK: confirmation

    /// silent: nobody has answered in time.
    private enum Answer { case allowed, allowedForTask, denied, withdrawn, mine, silent }

    /// How much Claude9 asks. The person chooses it in the menu; nothing that comes in through MCP can change it.
    enum Asking: String, CaseIterable {
        case everything             // before every action
        case always                 // before sending, deleting and paying, always
        case sensible               // the same, but not for what the command itself told Claude to do
        case payments               // only before paying

        var words: String {
            switch self {
            case .everything: return "before every action"
            case .always: return "before sending, deleting and paying"
            case .sensible: return "before sending, deleting and paying, unless their own command said to"
            case .payments: return "only before paying"
            }
        }
    }
    var asking: Asking {
        get { confirmAll ? .everything : testMode ? Asking(rawValue: testSwitch("CLAUDE9_ASKING") ?? "") ?? .always : Asking(rawValue: UserDefaults.standard.string(forKey: "asking") ?? "") ?? .sensible }
        set {
            confirmAll = newValue == .everything
            if !testMode, newValue != .everything { UserDefaults.standard.set(newValue.rawValue, forKey: "asking") }
        }
    }

    /// The risks the person has to be asked about before this step.
    func open(_ risks: [Risk]) -> [Risk] {
        switch asking {
        case .everything: return risks.filter { !Permit.shared.granted($0) }
        // (The app's own question about what they have just allowed is not a second thing.)
        case .always: return risks.filter { !Permit.shared.granted($0) && !Permit.shared.goesWith($0) }
        case .sensible: return risks.filter { !Permit.shared.granted($0) && !Permit.shared.said($0) }
        case .payments:
            // That is what the person has chosen for their own commands. It holds for another program once they have let it in.
            let other = Caller.now.mine ? false : Caller.now.program.map { !Strangers.welcomed($0) } ?? true
            // (“Don't send it” holds at this setting as well.)
            return risks.filter { ($0.kind == .pay || (other ? !Permit.shared.follows($0) : Permit.shared.refuses($0) && !Permit.shared.goesWith($0))) && !Permit.shared.granted($0) }
        }
    }

    /// Throws when stopped, or when a step that needs the person's yes does not get it.
    /// `shown` is text the person should see in full before deciding (what will be typed); it is never logged.
    /// `cancelled` lets the request be withdrawn while the question is on screen.
    /// `inside`: whether a step without a risk happens in the very dialog in which an app asks back (see Permit.moved), `on`: whether on a web page.
    /// Returns whether time has passed, because the person was asked or their words had to be weighed first: then what the step is about is looked at again.
    @discardableResult
    func gate(_ action: String, risks all: [Risk], cancelled: (() -> Bool)? = nil, shown: String? = nil, inside: (() -> Bool)? = nil, on: (() -> Bool)? = nil, log: String? = nil) throws -> Bool {
        if stopped { throw C9Error(stopText) }
        let noted = log ?? action             // what the log says of it, where the question names somebody or something
        let t0 = nowNs(), risks = open(all), who = Caller.now, other = who.program, waited = msSince(t0) > 150 || who.waited
        who.waited = false
        if waited {
            try Hold.pass(cancelled ?? { false })           // (they may have paused Claude while their words were weighed)
            if stopped { throw C9Error(stopText) }
            if ScreenLock.blocked { throw C9Error(ScreenLock.refusal) }
            if let cancelled, cancelled() { throw C9Error("cancelled") }
        }
        if all.isEmpty { Permit.shared.moved(inside, on, action) }
        guard !risks.isEmpty || confirmAll else {
            for r in all { audit("not asked (\(r.kind), covered by \(other.map { "the user's yes to \($0.short)" } ?? "the user's command or their earlier yes")): \(noted)") }
            Permit.shared.use(all)
            return waited
        }
        // (Whom a message is for, which event is deleted: that is in the detail, for the one whose step it is.)
        Journal.shared.add("ask", "asking the user to confirm a step", detail: action, to: who.conn)
        let why = (other.map { "another program asks, not the Claude in the notch: \($0.name)" + (risks.isEmpty ? "" : "; also: ") } ?? "") + (risks.isEmpty ? other == nil ? "“Ask before every action” is on" : ""
            : risks.map { $0.why + $0.kind.note }.joined(separator: "; also: ") + (Permit.shared.doubt ? ". I couldn’t tell for sure that it was you who said so" : ""))
        // Paying is asked every time, and the person can also do it with their own hand.
        let pay = risks.contains { $0.kind == .pay }
        let answer = who.apart { ask(action: action, reason: why, shown: shown, task: !risks.isEmpty && !pay, mine: pay && who.mine, kinds: Set(risks.flatMap { [$0.kind, $0.kind.whole] }), from: other?.name, cancelled: cancelled) }
        if answer == .mine {
            audit("confirm: the user does it themselves: \(noted)")
            Journal.shared.add("ask", "the user does it themselves", detail: action, to: who.conn)
            if stopped { throw C9Error(stopText) }
            throw C9Error("The user wants to do this themselves (\(action)), so it was not done. Hand it over now: `do` with only {\"yours\":…}, saying what they do, the words that will show when it has worked in `until`, and what you do then in `next`.")
        }
        if answer == .withdrawn {
            audit("confirm WITHDRAWN (the request was cancelled before an answer): \(noted)")
            Journal.shared.add("ask", "the request was withdrawn before the user answered", detail: action, to: who.conn)
            throw C9Error("cancelled")
        }
        let ok = answer == .allowed || answer == .allowedForTask
        audit("confirm \(ok ? (answer == .allowed ? "ALLOWED" : other == nil ? "ALLOWED FOR THIS TASK" : "ALLOWED FOR 10 MINUTES") : answer == .silent ? "NOT ANSWERED" : "DENIED"): \(noted)" + (other.map { " (asked by \($0.name))" } ?? ""))
        Journal.shared.add("ask", ok ? "the user allowed it" : answer == .silent ? "the user has not answered: not done" : "the user did not allow it", detail: action, to: who.conn)
        if stopped { throw C9Error(stopText) }
        if !ok { Permit.shared.over(); throw C9Error("The user did not approve this action (\(action))\(answer == .silent && uiEnabled ? ": nobody answered" : ""). It was not performed. Do not retry it or try another route; ask the user.") }
        if answer == .allowedForTask { for r in risks { Permit.shared.grant(r) } }
        Permit.shared.use(all, asked: risks)
        // The answer can take up to a minute: meanwhile the user may have paused Claude, the screen been locked, or the request cancelled.
        try Hold.pass(cancelled ?? { false })
        if ScreenLock.blocked { throw C9Error(ScreenLock.refusal) }
        if let cancelled, cancelled() { throw C9Error("cancelled") }
        return true
    }

    /// Characters that cannot be seen, or that change the direction of the text, made visible: the person must read
    /// what will really be typed.
    static func visible(_ s: String) -> String {
        var u = String.UnicodeScalarView(), last: Unicode.Scalar = " "
        for c in s.unicodeScalars {
            let joiner = (c.value == 0x200D || c.value == 0x200C) && (last.properties.isEmoji || last.properties.isAlphabetic || last.value == 0xFE0F)
            let hidden = c.properties.generalCategory == .format && !joiner
                || [0x85, 0x034F, 0x115F, 0x1160, 0x2028, 0x2029, 0x2800, 0x3164, 0xFFA0].contains(c.value) || (c.value < 0x20 && c.value != 0x0A && c.value != 0x09)
            if hidden { u.append(contentsOf: "‹U+\(String(c.value, radix: 16, uppercase: true))›".unicodeScalars) } else { u.append(c) }
            last = c
        }
        return String(u)
    }

    /// The one question about another program (see Strangers).
    enum Word { case yes, no, silent }
    func letIn(_ p: Program, _ wants: String, shown: String?, cancelled: @escaping () -> Bool) throws -> Word {
        if stopped { throw C9Error(stopText) }
        let who = Caller.now, action = "let \(p.short) use your files, messages, calendar, contacts, camera and background jobs"
        let why = [p.place.isEmpty ? nil : p.place, "it wants to \(wants)", p.says.isEmpty || p.says == p.short ? nil : "it calls itself “\(p.says)”", "you can take this back in the C9 menu"].compactMap { $0 }.joined(separator: "; also: ")
        let text = [p.asks.map { "The command: \($0)" }, shown].compactMap { $0 }.joined(separator: "\n\n")
        Journal.shared.add("ask", "asking the user about a connected program", detail: action, to: who.conn)
        var seen = false
        let answer = who.apart { ask(action: action, reason: why, shown: text.isEmpty ? nil : text, task: false, kinds: [.program], from: p.name, cancelled: cancelled, seen: { seen = $0 }) }
        // (It was on show, and the program has gone away: that counts as a question that nobody has answered.)
        if answer == .withdrawn { audit("asked about a program, WITHDRAWN: \(p.name)"); if cancelled(), Strangers.stand(p) == .open, seen { return .silent }; throw C9Error("cancelled") }
        if stopped { throw C9Error(stopText) }
        let word: Word = answer == .allowed ? .yes : answer == .silent ? .silent : .no
        audit("asked about a program, \(word == .yes ? "ALLOWED" : word == .no ? "DENIED" : "NOT ANSWERED"): \(p.name), which wanted to \(wants)")
        Journal.shared.add("ask", word == .yes ? "the user has let the program in" : word == .no ? "the user has not let the program in" : "the user has not answered", detail: p.name, to: who.conn)
        if word == .yes, ScreenLock.blocked { throw C9Error(ScreenLock.refusal) }
        return word
    }

    /// A question that waits for its turn or is on show. (Main thread.)
    private final class Asked {
        let question: (_ answer: @escaping (Answer) -> Void) -> IslandQuestion, mine: Bool, done = DispatchSemaphore(value: 0)
        var shown = 0               // how often it has been put up: an old button or an old clock of it does nothing
        var out: Answer?
        init(mine: Bool, _ q: @escaping (@escaping (Answer) -> Void) -> IslandQuestion) { self.mine = mine; question = q }
    }
    private var line: [Asked] = [], up: Asked?          // main thread

    /// One question at a time. The person's own Claude comes first: another program's question that is up goes back into the line, and
    /// is there again afterwards, with its whole time.
    private func nextQuestion() {
        guard let a = line.first(where: \.mine) ?? line.first else { up = nil; confirmWindowNumber = 0; return }
        guard up !== a else { return }
        up?.shown += 1              // the clock and the buttons of the one that goes back into the line
        up = a; a.shown += 1
        let n = a.shown, q = a.question { [weak self, weak a] v in if let a { self?.answered(a, n, v) } }
        confirmWindowNumber = Island.shared.ask(q)
        if !testMode { NSSound(named: "Tink")?.play() }
        // No answer = no.
        DispatchQueue.main.asyncAfter(deadline: .now() + q.seconds) { [weak self, weak a] in if let a { self?.answered(a, n, .silent) } }
    }
    /// `n`: which showing of it was answered. nil: however often it was shown, it is over.
    private func answered(_ a: Asked, _ n: Int?, _ v: Answer) {
        guard a.out == nil, n == nil || n == a.shown else { return }
        a.out = v
        line.removeAll { $0 === a }
        if up === a {
            up = nil; confirmWindowNumber = 0
            Island.shared.endQuestion(allowed: v == .allowed || v == .allowedForTask)       // the notch is small again before the waiting step goes on
        }
        a.done.signal()
        if !line.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.nextQuestion() } }
    }

    private func ask(action: String, reason: String, shown: String?, task: Bool, mine: Bool = false, kinds: Set<Risk.Kind>, from: String?, cancelled: (() -> Bool)?, seen: (Bool) -> Void = { _ in }) -> Answer {
        guard uiEnabled else { return .silent }      // nobody to ask: the answer is no
        var text: String?
        if let shown {
            // The whole text, exactly as it would be typed, with every line break made visible.
            let cap = 20_000, all = Safety.visible(String(shown.prefix(cap))).replacingOccurrences(of: "\n", with: "⏎\n")
            text = shown.count > cap ? "(Only the first \(cap) of \(shown.count) characters are shown here.)\n\n" + all : all
        }
        // (Tests shorten the wait; they cannot answer.)
        let wait = Double(testSwitch("CLAUDE9_CONFIRM_SECONDS") ?? "") ?? 60
        // The buttons have no key equivalents: a Return the person was already typing must not answer for them.
        let a = Asked(mine: from == nil) { answer in
            IslandQuestion(action: action, reason: reason, shown: text, seconds: wait, answer: { answer($0 ? .allowed : .denied) }, forTask: task ? { answer(.allowedForTask) } : nil,
                           mine: mine ? { answer(.mine) } : nil, kinds: kinds, from: from)
        }
        DispatchQueue.main.async { self.line.append(a); if a.out == nil { self.nextQuestion() } }
        let t0 = nowNs()
        var over = false
        while a.done.wait(timeout: .now() + 0.1) == .timedOut {
            // Another program does not stand in line for ever.
            guard !over, let v: Answer = cancelled?() ?? false ? .withdrawn : from != nil && msSince(t0) > 300_000 ? .silent : nil else { continue }
            over = true
            DispatchQueue.main.async { self.answered(a, nil, v) }
        }
        seen(a.shown > 0)
        return a.out ?? .silent
    }
}

// MARK: - what needs the person's yes, and what they have said yes to already

struct Risk: Equatable {
    /// program: another program that is connected here wants what macOS has opened to Claude9 (see Strangers).
    /// public: sent, and others than the one it is for can read it. forever: deleted, and it cannot be brought back.
    enum Kind: String {
        case send, `public`, delete, forever, pay, power, shell, settings, unsure, program
        /// These two are a part of sending and of deleting. A yes for the part is one for the whole, but not the other way round.
        var wider: Kind? { self == .public ? .send : self == .forever ? .delete : nil }
        var narrower: Kind? { self == .send ? .public : self == .delete ? .forever : nil }
        var whole: Kind { wider ?? self }
        /// What a question adds to its reason.
        var note: String { self == .public ? " (a post that others can read)" : self == .forever ? " (this deletes for good)" : "" }
    }
    let kind: Kind
    let why: String
    var app: pid_t = 0
    /// The app itself asks here (“Delete 3 files?”). When the step that led to it was allowed, this is still the same one.
    var asksBack = false
    /// How many things go at once: 200 files for the Trash in one step are 200.
    var items = 1
    /// On a web page: what the control is called, whether it is the only one of that name, the address it is on, and the one it leads to (see
    /// Permit.goesOn). Not a part of the risk itself.
    var spot = (name: "", alone: false, page: "", link: "")
    static func == (a: Risk, b: Risk) -> Bool { a.kind == b.kind && a.why == b.why && a.app == b.app && a.asksBack == b.asksBack && a.items == b.items }

    /// The same deed, though its field may go by another name with the text in it. (What costs money is told in words.)
    func same(_ r: Risk) -> Bool { self == r || kind != .pay && kind == r.kind && app == r.app }

    /// A step can be judged in several ways (its name, the words in the picture, the app it is in), and it is one step all the same: of
    /// each kind one, the narrow ones together with their wide one. What an app asks back about comes last (see Permit.use).
    static func once(_ l: [Risk]) -> [Risk] {
        var out: [Risk] = []
        for r in l {
            guard let n = out.firstIndex(where: { $0.kind.whole == r.kind.whole }) else { out.append(r); continue }
            let a = out[n], b = r.kind.wider != nil ? r : a
            out[n] = Risk(kind: b.kind, why: b.why, app: a.app != 0 ? a.app : r.app, asksBack: a.asksBack || r.asksBack, items: max(a.items, r.items), spot: a.spot.name.isEmpty ? r.spot : a.spot)
        }
        let place = { (r: Risk) in r.kind == .shell || r.kind == .settings }
        return out.filter(place) + out.filter { !place($0) }
    }
}

/// What the person has allowed in the task that is running: by what they typed ("send it to Anna", "delete the
/// screenshots") or with "Allow for this task". It ends with the task, and it counts for that task's own Claude only.
final class Permit {
    /// What Claude9 carries out by itself has a permission of its own: Claude's stays what it is meanwhile.
    static var shared: Permit { Caller.now.permit ?? claude }
    static let claude = Permit()
    /// What is allowed right now, to go on with it later (see Unfinished): counts and presses, and words that have not been weighed
    /// yet, in the order in which they came. Never written to a file.
    struct State {
        fileprivate enum Part { case have([Risk.Kind: Int], Set<Risk.Kind>), said(Meant, sure: Bool), only(Meant), without([Risk.Kind]), back(Meant) }
        fileprivate var parts: [Part]
        fileprivate init(_ p: [Part]) { parts = p }
        /// The person has just asked for this once more, in words or by a press.
        init(for command: String, sure: Bool = true, earlier: (person: String, claude: String)? = nil) { parts = [.said(Meant(command, earlier: earlier), sure: sure)] }
        /// Something that the person has said since then about whatever: what it refuses is off here, too.
        func hearing(_ m: Meant) -> State { State(parts + [.back(m)]) }
        /// Of that, what a plan itself speaks of: “read my mail every morning” allows no deleting, whatever else the command
        /// did. A yes to a question was meant for that moment and does not go along either.
        func only(for plan: String) -> State { State(parts + [.only(Meant(plan))]) }
        /// Two commands that have become one task. What the newer one (this) refuses stays refused.
        func joined(with older: State) -> State { State(older.parts + parts) }
        func without(_ no: [Risk.Kind]) -> State { State(parts + [.without(no)]) }
        /// For the tests.
        var says: String { Permit.weigh(parts).0.map { "\($0.key.rawValue)×\($0.value)" }.sorted().joined(separator: " ") }
    }
    private let lock = NSLock()
    private var parts: [State.Part] = [], round = 0
    private var _doubt = false              // it was said, and whether by the person cannot be told
    private var last: Last?         // the risky step that was allowed last, until the app has asked back about it
    typealias Last = (kind: Risk.Kind, app: pid_t, conn: Int, at: UInt64)
    private var way: Way?           // the last deed on a web page, and the pages it has led over (see goesOn)
    typealias Way = (r: Risk, conn: Int, at: UInt64, pages: Set<String>)
    private var news = false                // something was said since that step
    private var taken: [(at: UInt64, by: UInt32, counts: [Risk.Kind: Int], last: Last?, way: Way?)] = []        // what the latest steps have used up, on which thread (see undone)

    private func change(_ f: (inout [State.Part]) -> Void) { lock.lock(); f(&parts); round += 1; lock.unlock() }
    /// A new task: what was allowed before is over. `sure`: the words are the person's own for certain. `earlier`: what was said
    /// just before. `plain`: an everyday phrase that is known word for word.
    @discardableResult
    func task(_ command: String, sure: Bool = true, earlier: (person: String, claude: String)? = nil, plain: Bool = false) -> Meant? {
        lock.lock(); parts = []; round += 1; _doubt = false; last = nil; way = nil; taken = []; news = false; lock.unlock()
        return add(command, sure: sure, earlier: earlier, plain: plain)
    }
    /// The person has typed something more while it runs. Words that anybody may have said can only take something back.
    @discardableResult
    func add(_ text: String, sure: Bool = true, earlier: (person: String, claude: String)? = nil, plain: Bool = false) -> Meant? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let m = Meant(text, earlier: earlier, plain: plain)
        change { $0.append(.said(m, sure: sure)); news = true }
        m.prepare()
        return m
    }
    /// One after the other, because later words win: how often each kind is allowed (0: refused or used up), what a press has allowed,
    /// and whether something was said that the person may not have said themselves. Can take a moment (see Meant).
    private static func weigh(_ parts: [State.Part]) -> ([Risk.Kind: Int], Set<Risk.Kind>, Bool) {
        var c: [Risk.Kind: Int] = [:], g = Set<Risk.Kind>(), doubt = false
        /// With deleting, deleting for good is off as well, unless just that is told: “don't delete the note, empty the Bin”.
        func refuse(_ no: Set<Risk.Kind>, told: [Risk.Kind: Int] = [:]) {
            for k in no { c[k] = 0; g.remove(k); if let k = k.narrower, (told[k] ?? 0) == 0 { c[k] = 0; g.remove(k) } }
        }
        // All of it is asked at once, and nobody waits longer for ten messages than for one.
        let end = Date(timeIntervalSinceNow: Meant.patience)
        for p in parts { switch p { case .said(let m, _), .only(let m), .back(let m): m.need(); default: break } }
        for p in parts {
            switch p {
            case .have(let counts, let presses):
                refuse(Set(counts.filter { $0.value == 0 }.keys))
                for (k, n) in counts where n > 0 { c[k] = (c[k] ?? 0) + n }
                g.formUnion(presses)
            case .back(let m): refuse(m.weigh(until: end).no)
            case .said(let m, let sure):
                let v = m.weigh(until: end)
                refuse(v.no, told: sure ? v.yes : [:])
                if !sure { if !v.yes.isEmpty { doubt = true }; continue }
                for (k, n) in v.yes where !v.no.contains(k) { c[k] = (c[k] ?? 0) + n }
            case .only(let m):
                let v = m.weigh(until: end)
                // (A plan that says “send” may mean the post of its command.)
                c = c.reduce(into: [:]) { o, x in if let n = v.yes[x.key] ?? x.key.wider.flatMap({ v.yes[$0] }) { o[x.key] = x.value >= either ? x.value : min(n, x.value) } }
                refuse(v.no, told: v.yes)
                g = []
            case .without(let no): refuse(Set(no))
            }
        }
        return (c, g, doubt)
    }
    /// What has been said is weighed when a risky step comes, outside of the lock. (Something may be said meanwhile: then once more.)
    private func settled() -> ([Risk.Kind: Int], Set<Risk.Kind>) {
        // Whoever is about to do something has to look again when this has taken a while, wherever in the step it was asked first.
        let t0 = nowNs(); defer { if msSince(t0) > 150 { Caller.now.waited = true } }
        while true {
            lock.lock(); let all = parts, n = round; lock.unlock()
            if all.isEmpty { return ([:], []) }
            if all.count == 1, case .have(let c, let g) = all[0] { return (c, g) }
            let (c, g, doubt) = Permit.weigh(all), off = Safety.shared.stopped
            lock.lock()
            let same = round == n
            // Where only the rules have read it because the small Claude was too slow, its answer can still take something back.
            if same, !off, Safety.shared.asking == .sensible { parts = [.have(c, g)] + all.compactMap { p in
                switch p { case .said(let m, _), .only(let m), .back(let m): return m.late ? .back(m) : nil; default: return nil }
            }; _doubt = _doubt || doubt }
            lock.unlock()
            if same { return (c, g) }
        }
    }
    /// The words would have allowed something, but the voice could have been anybody's.
    var doubt: Bool { guard Caller.now.mine else { return false }; lock.lock(); defer { lock.unlock() }; return _doubt }
    /// Some of the words are still to be weighed: what they allow is known only in a moment.
    var waits: Bool {
        guard Caller.now.mine else { return false }
        lock.lock(); let all = parts; lock.unlock()
        return all.contains { switch $0 { case .said(let m, _), .only(let m), .back(let m): return m.open; default: return false } }
    }
    var state: State { lock.lock(); defer { lock.unlock() }; return State(parts) }
    /// (Its words are weighed at once: the step that needs them would otherwise wait for it.)
    func restore(_ s: State) {
        change { taken = []; $0 = s.parts }
        for p in s.parts { switch p { case .said(let m, _), .only(let m), .back(let m): m.prepare(); default: break } }
    }

    /// The app asks back about a step that was allowed a moment ago (“Delete 3 files?”). That holds for one such question, not for a second.
    fileprivate func follows(_ r: Risk) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard r.asksBack, r.kind != .pay, r.app != 0, let l = last else { return false }
        return (l.kind == r.kind || l.kind.wider == r.kind) && l.app == r.app && l.conn == Caller.now.conn && msSince(l.at) < 30_000
    }
    /// A step without a risk: with it something else has begun, and what an app asks from now on is about that. Not when it happens in
    /// the very dialog that asks (“type the name to confirm”). `inside` nil: wherever the keyboard is.
    fileprivate func moved(_ inside: (() -> Bool)?, _ on: (() -> Bool)?, _ action: String) {
        let who = Caller.now.conn
        lock.lock(); let l = last, w = way; lock.unlock()
        if let w, w.conn == who, first(goesOnward, in: action) == nil || !(on?() ?? true) { lock.lock(); if way?.at == w.at { way = nil }; lock.unlock() }
        guard let l, l.conn == who, msSince(l.at) < 30_000 else { return }
        let stays = inside?() ?? keyboardInDialog(l.app)
        // (A dialog with several steps takes longer than one: its time begins anew with each.)
        lock.lock(); if last?.at == l.at { if stays { last?.at = nowNs() } else { last = nil } }; lock.unlock()
    }
    /// The person has said no: what comes now is no second half of anything.
    fileprivate func over() { lock.lock(); last = nil; way = nil; lock.unlock() }
    /// Many sites ask back with a page and not with a dialog: behind “Cancel subscription” lies a page with “Cancel subscription” on it, and
    /// behind “Publish” a “Publish now”. That is the same deed, as long as nothing else has been begun meanwhile (see moved). On a page that was
    /// there before, or beside others of its name, it would be the next one of a list; and what is gone for good is asked about once more,
    /// unless the first was only the link to this page.
    fileprivate func goesOn(_ r: Risk) -> Bool {
        lock.lock(); let w = way; lock.unlock()
        guard let w, w.conn == Caller.now.conn, w.r.app == r.app, msSince(w.at) < 180_000, r.kind == w.r.kind || r.kind == w.r.kind.wider, !Permit.words(r.spot.name).isDisjoint(with: Permit.words(w.r.spot.name)) else { return false }
        // (“Delete all now” is more than the “Delete” before it.)
        if first(confirming, in: r.spot.name) != nil, first(confirming, in: w.r.spot.name) == nil, first(everything, in: r.spot.name) == nil || first(everything, in: w.r.spot.name) != nil { return true }
        let to = w.r.spot.link
        guard !r.spot.page.isEmpty, !w.pages.contains(r.spot.page) else { return false }
        if to.contains("/"), !to.hasSuffix("/"), r.spot.page == to || r.spot.page.hasPrefix(to + "/") { return true }
        let host = { (s: String) in s.prefix { $0 != "/" } }
        return r.kind == .delete && r.spot.alone && first(hasPages, in: r.spot.name) != nil && w.pages.contains { host($0) == host(r.spot.page) }
    }
    /// The rest of what was allowed a moment ago: the app's question, or the next page. Not when they have said “no, don't” since.
    fileprivate func goesWith(_ r: Risk) -> Bool {
        guard r.kind != .pay, follows(r) || goesOn(r) else { return false }
        lock.lock(); let n = news; lock.unlock()
        return !n || !refuses(r)
    }
    private static func words(_ s: String) -> Set<String> { Set(s.lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count > 3 || $0.unicodeScalars.contains { $0.value > 0x2E80 } }) }
    /// Whether a second half may be coming in this app: only then the address of a page is looked up.
    fileprivate func onWay(_ app: pid_t) -> Bool { lock.lock(); defer { lock.unlock() }; return way.map { $0.r.app == app && msSince($0.at) < 180_000 } ?? false }
    // Whose step it is says the call itself (Caller): the person's words are for their own Claude and nobody else.
    func granted(_ r: Risk) -> Bool {
        let who = Caller.now
        if let p = who.program { return Strangers.granted(r.kind, p) }
        guard who.mine else { return false }
        let g = settled().1
        return g.contains(r.kind) || r.kind.narrower.map(g.contains) ?? false
    }
    func grant(_ r: Risk) {
        let who = Caller.now
        if let p = who.program { Strangers.grant(r.kind, p) } else if who.mine { change { $0.append(.have([:], [r.kind])) } }
    }
    /// The command itself told Claude to do this, or it is the app's own question about what has just been allowed. Never enough for a payment.
    func said(_ r: Risk) -> Bool {
        guard r.kind != .pay else { return false }
        if goesWith(r) { return true }
        guard Caller.now.mine, case let c = settled().0, var n = c[r.kind] else { return false }
        if n >= Permit.either { n = c[.send] ?? 0 }
        return n >= Permit.lots || n >= max(r.items, 1)
    }
    /// They have said not to.
    fileprivate func refuses(_ r: Risk) -> Bool { Caller.now.mine && settled().0[r.kind] == 0 }
    /// What “undo” brings back takes no yes for their own Claude, unless they have said not to or want to be asked each time.
    var undoable: Bool { Caller.now.mine && Safety.shared.asking == .sensible && settled().0[.delete] != 0 }
    /// The step is done now, by words that allow it or by the person's yes (`asked`: what that was about).
    func use(_ all: [Risk], asked: [Risk] = []) {
        let l = Risk.once(all), answers = l.map(follows), second = l.map(goesOn), mine = Caller.now.mine
        lock.lock(); defer { lock.unlock() }
        let was = last, before = way
        if !l.isEmpty { news = false }
        var gone: [Risk.Kind: Int] = [:]
        defer { taken = taken.suffix(7) + [(nowNs(), pthread_mach_thread_np(pthread_self()), gone, was, before)] }
        for ((r, same), on) in zip(zip(l, answers), second) {
            if !r.spot.name.isEmpty { way = (r, Caller.now.conn, nowNs(), (on ? before?.pages ?? [] : []).union([r.spot.page])) } else if same { way?.at = nowNs() } else { way = nil }
            // (The button of such a question answers it, and brings no other one. In a menu that is a dialog itself the question still comes.)
            last = same ? nil : (r.kind, r.app, Caller.now.conn, nowNs())
            guard mine, !same, !on, !asked.contains(where: { $0.kind.whole == r.kind.whole }), case .have(var c, let g)? = parts.first, !g.contains(r.kind), !(r.kind.narrower.map(g.contains) ?? false) else { continue }
            for k in [r.kind, r.kind.wider].compactMap({ $0 }) {
                guard let n = c[k], n > 0, n < Permit.either else { continue }
                c[k] = n >= Permit.lots ? n - 1 : n > max(r.items, 1) ? n - max(r.items, 1) : nil
                gone[k, default: 0] += n - (c[k] ?? 0)
            }
            parts[0] = .have(c, g); round += 1
        }
    }
    /// The step that began at `t0` was let through and then not done, because something had moved or it was stopped. What it has used up
    /// is there again: the next try is the same deed, and not a second one that nobody has told. (What was refused since then stays off,
    /// and in a terminal a part of the lines may have run.)
    func undone(since t0: UInt64) {
        lock.lock(); defer { lock.unlock() }
        let me = pthread_mach_thread_np(pthread_self()), l = taken.filter { $0.by == me && $0.at >= t0 }
        guard let first = l.first, !l.contains(where: { $0.counts[.shell] != nil }) else { return }
        taken.removeAll { $0.by == me && $0.at >= t0 }
        last = first.last; way = first.way
        guard case .have(var c, let g)? = parts.first else { return }
        for t in l { for (k, n) in t.counts where c[k] != 0 { c[k, default: 0] += n } }
        parts[0] = .have(c, g); round += 1
    }
    /// One and two are meant as they are said. From three on it is “several”: nobody counts along, and nobody is asked because of one too many.
    static func many(_ n: Int) -> Int { n > 2 ? 25 : n }
    private static let lots = 10            // so many are left of “several”: any number may go at once
    /// “Answer her” can mean a comment as well as a message. Then a post is one of the sendings that were told, and none besides.
    static let either = 1000

    private static func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive]) }
    private static let verbs: [(Risk.Kind, String)] = [
        (.send, "send|resend|reply|respond|post|publish|tweet|submit|forward|message|text|dm|comment|e-?mail (?:him|her|them|it)|share it"),
        (.delete, "delete|remove|erase|trash|bin|discard|clear|empty|uninstall|wipe|get rid of|throw (?:it|them|this|that)? ?(?:away|out)|clean (?:up|out)|cancel|unsubscribe|reset"),
    ]
    private static let manyRe = re("\\b(?:all|every|each|both|them|everyone|everybody|everything|\\d+|two|three|four|five|several|messages|emails|replies|files|photos|pictures|tabs|notes)\\b")
    private static let pluralRe = re("\\b(?:these|those|ones|rest|others|apps|pics|[a-z]{3,}[^\\Wsiu]s"
        + "|alle[sn]?|beiden?|zwei|drei|vier|fünf|sechs|einige|mehrere|(?:die|diese|meine|seine|ihre) (?:\\w{1,40}(?:en|er|s)|\\w{0,20}[äöü]\\w{0,20}e)|les|mes|ces|tou(?:s|t|tes)|deux|trois|quatre|plusieurs|los|las|mis|tod[oa]s?|dos|tres|cuatro|tudo|dois|duas|três|(?:os|as) \\w{2,40}s"
        + "|(?:elimin|cancell|rimuov|butt)\\w{1,10} (?:via )?(?:i|gli|le|quei|quelle|due|tre|tutt[ieo]|quest[ie])|(?:verwijder|wis|gooi)(?:en)? [^.,;!?]{0,30}?\\b(?:\\w{3,40}(?:en|s)|\\w{1,40}['’]s|alles?|twee|drie))\\b")

    /// A few words that take something back: “don’t send it after all”. In a longer command such words are about that command alone,
    /// and “why is there no reply from Bob” takes nothing back.
    static func refused(in text: String) -> [Risk.Kind] {
        guard text.split(whereSeparator: \.isWhitespace).count <= 10 else { return [] }
        return backRe.filter { $0.1.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil }.map(\.0)
    }
    /// It says so at its beginning or after a pause: “the mail to Anna, don’t send it”.
    private static let backRe = verbs.map { ($0.0, re("(?:^|[,.;:!–—]|\\b(?:but|and|so|please|ok|okay|no|wait|stop|actually|sorry|also|oh|nine|claude)\\b)\\W{0,20}(?:(?:i|we) )?"
        + "(?:do ?n[o’']?t|don[’']?t|dont|never|no need to|(?:you )?(?:need not|needn[’']?t))\\b(?!\\s+(?:forget|hesitate|worry|mind)\\b)(?:\\s+[\\w’']+){0,3}?\\s+(?:\($0.1)|sending|posting|publishing|deleting|removing|replying|submitting)\\b")) }
    /// What a command allows by itself, how often, and what it forbids. (Which words count: Orders.swift.)
    static func kinds(in text: String) -> (yes: [Risk.Kind: Int], no: [Risk.Kind]) {
        let text = Meant.ends(text), r = Orders.read(text)
        let times = manyRe.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil ? 25 : 1
        // (How many go away is looked at now, so a plural has to be heard: “the old screenshots”.)
        let several = times > 1 || r.yes[.delete] != nil && pluralRe.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil ? 25 : 1
        var yes: [Risk.Kind: Int] = [:]
        for (k, n) in r.yes { yes[k] = k == .shell || k == .settings ? 500 : max(many(n), k == .delete ? several : times) }
        return (yes, [.send, .public, .delete].filter(r.no.contains))
    }
}

// MARK: - apps Claude9 treats specially

enum AppPolicy {
    case normal
    case careful(Risk)       // typing and pressing buttons there is asked about, once per task
    case readOnly(String)    // can be read, never operated
    case blocked(String)     // neither read nor operated
}

private let secretApps: Set<String> = [
    "com.apple.keychainaccess", "com.1password.1password", "com.agilebits.onepassword7", "com.agilebits.onepassword-osx",
    "com.bitwarden.desktop", "com.lastpass.LastPass", "com.lastpass.lastpassmacdesktop", "com.dashlane.dashlanephonefinal",
    "com.dashlane.Dashlane", "org.keepassxc.keepassxc", "com.hicknhacksoftware.MacPass", "com.markmcguill.strongbox.mac",
    "in.sinew.Enpass-Desktop", "com.nordpass.macos.NordPass", "me.proton.pass.electron", "com.siber.roboform",
    "com.callpod.keepermac.lite", "com.authy.authy-mac", "com.outercorner.Secrets",
    "net.antelle.keeweb", "app.pwsafe.pwsafe-macos", "app76.pwSafe", "com.zetetic.Codebook", "com.msevensoftware.mSecure-Mac",
    "com.buttercup.desktop", "com.jedisct1.minisign",
]
/// Apps not on the list above are recognised by what they call themselves.
private let secretNames = ["password", "keepass", "bitwarden", "authenticator", "lastpass", "dashlane", "keychain",
                           "keeweb", "pwsafe", "codebook", "msecure", "enpass", "roboform", "nordpass"]
let systemPromptApps: Set<String> = [
    "com.apple.SecurityAgent", "com.apple.coreservices.uiagent", "com.apple.UserNotificationCenter",
    "com.apple.LocalAuthentication.UIAgent", "com.apple.AuthKitUIService", "com.apple.loginwindow",
    "com.apple.accessibility.universalAccessAuthWarn", "com.apple.CoreLocationAgent", "com.apple.ssinvitationagent",
    "com.apple.VNCGuestRequest", "com.apple.BluetoothUIServer", "com.apple.OBEXAgent", "com.apple.NetAuthAgent",
    "com.apple.wifi.WiFiAgent", "com.apple.security.Keychain-Circle-Notification",
]
private let terminalApps: Set<String> = [
    "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "dev.warp.Warp-Preview", "net.kovidgoyal.kitty",
    "io.alacritty", "org.alacritty", "com.mitchellh.ghostty", "com.github.wez.wezterm", "co.zeit.hyper",
    "org.tabby", "com.raphaelamorim.rio", "com.termius-dmg.mac",
]
/// Editors and automation tools with a built-in terminal or a "run" button.
private let shellHostApps: Set<String> = [
    "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.todesktop.230313mzl4w4u92", "com.apple.dt.Xcode",
    "com.apple.ScriptEditor2", "com.apple.Automator", "com.apple.shortcuts",
    "dev.zed.Zed", "dev.zed.Zed-Preview", "com.exafunction.windsurf", "com.vscodium", "com.google.android.studio",
    "com.panic.Nova", "com.sublimetext.4", "com.visualstudio.code.oss", "com.trae.app",
]

/// The rule for an app, from its bundle id and name (the app need not be running). For opening one: `handling`.
func appPolicy(bundle b: String, name: String) -> AppPolicy { KeptOut.holds(b, name) ? .blocked(KeptOut.why(name)) : basePolicy(bundle: b, name: name) }

/// The same without the person's own list: what holds for the app whether they keep Claude9 out of it or not.
func basePolicy(bundle b: String, name: String) -> AppPolicy {
    let lower = name.lowercased()
    // Any copy of Claude9, not only this process: one copy must never answer another copy's confirmation panel.
    if b == "local.claude9.app" || b == "local.claude9.test" || (b.isEmpty && name == "Claude9") {
        return .blocked("Claude9's own windows and menu cannot be read or operated through Claude9.")
    }
    if secretApps.contains(b) || b.hasPrefix("com.apple.Passwords") || secretNames.contains(where: { lower.contains($0) }) {
        return .blocked("\(name) holds passwords. Claude9 does not read or operate it.")
    }
    if systemPromptApps.contains(b) { return .readOnly("System password and permission prompts are answered by the person, not by Claude9.") }
    if terminalApps.contains(b) { return .careful(Risk(kind: .shell, why: "what is typed in a terminal can run commands")) }
    if shellHostApps.contains(b) || b.hasPrefix("com.jetbrains.") { return .careful(Risk(kind: .shell, why: "what is typed or run here can run commands")) }
    if b == "com.apple.systempreferences" { return .careful(Risk(kind: .settings, why: "changes in System Settings affect the whole Mac")) }
    return .normal
}

func appPolicy(_ pid: pid_t) -> AppPolicy {
    if pid == getpid() { return .blocked("Claude9's own windows and menu cannot be read or operated through Claude9.") }
    if let n = KeptOut.app(behind: pid) { return .blocked(KeptOut.why(n)) }
    return appPolicy(bundle: bundleId(pid), name: appName(pid))
}

private var policyCache: [pid_t: (policy: AppPolicy, at: UInt64)] = [:]
private var policyRound = 0             // goes up when a rule is forgotten: what was worked out before that is not kept
private let policyLock = NSLock()

/// appPolicy, remembered per process for a few seconds (it is asked on every call).
func cachedPolicy(_ pid: pid_t) -> AppPolicy {
    policyLock.lock()
    let now = nowNs()           // under the lock: a time taken before it can be older than the one stored meanwhile
    if let c = policyCache[pid], now - c.at < 5_000_000_000 { policyLock.unlock(); return c.policy }
    let round = policyRound
    policyLock.unlock()
    let p = appPolicy(pid)
    policyLock.lock()
    // The person has changed the rules in the meantime: asked again.
    guard round == policyRound else { policyLock.unlock(); return cachedPolicy(pid) }
    if policyCache.count > 300 { policyCache.removeAll() }
    policyCache[pid] = (p, now)
    policyLock.unlock()
    return p
}

private var terminalCache: [pid_t: (yes: Bool, at: UInt64)] = [:]

/// True when a command line is open inside this app: one of the processes it started has a terminal of its own.
/// Catches editors and tools with a built-in terminal that are not on the lists above. (A helper script that an
/// app runs has no terminal and does not count.) One system call, remembered for a few seconds; asked before
/// actions only.
func hostsTerminal(_ pid: pid_t) -> Bool {
    policyLock.lock()
    let now = nowNs()
    if let c = terminalCache[pid], now - c.at < 5_000_000_000 { policyLock.unlock(); return c.yes }
    policyLock.unlock()
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
    var size = 0
    var yes = false
    if sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 {
        size += size / 8        // processes that start in between
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride)
        if sysctl(&mib, 3, &procs, &size, nil, 0) == 0 {
            let list = procs.prefix(size / MemoryLayout<kinfo_proc>.stride)
            var children: [pid_t: [Int]] = [:]
            var own: dev_t = -1
            for (i, p) in list.enumerated() {
                children[p.kp_eproc.e_ppid, default: []].append(i)
                if p.kp_proc.p_pid == pid { own = p.kp_eproc.e_tdev }
            }
            var queue = [pid], seen = Set<pid_t>()
            while let next = queue.popLast(), !yes {
                guard seen.insert(next).inserted else { continue }
                for i in children[next] ?? [] {
                    let p = list[i]
                    if p.kp_eproc.e_tdev != -1, p.kp_eproc.e_tdev != own { yes = true; break }
                    queue.append(p.kp_proc.p_pid)
                }
            }
        }
    }
    policyLock.lock()
    if terminalCache.count > 300 { terminalCache.removeAll() }
    terminalCache[pid] = (yes, now)
    policyLock.unlock()
    return yes
}

/// A process id can be given to another app after its owner quits.
func forgetPolicy(_ pid: pid_t) {
    policyLock.lock(); policyRound += 1; policyCache.removeValue(forKey: pid); terminalCache.removeValue(forKey: pid); policyLock.unlock()
}
/// The person has changed the rules (see KeptOut).
func forgetPolicies() { policyLock.lock(); policyRound += 1; policyCache = [:]; policyLock.unlock() }

// MARK: - what counts as risky (sending, deleting, paying)

private func labelRe(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive]) }
private let anAccount = "account\\b(?! (entry|entries|statements?|groups?|names?|settings?|pictures?|photos?|details|numbers?|tab|page)\\b)"
/// “Save and send”
private let saves = "(save|sign|finish|update|approve|confirm|reply|close) ?(&|and|\\+) ?"
/// Names of controls that do the thing itself. One that ends in "…" only opens the next dialog.
private let riskyLabels: [(Risk.Kind, NSRegularExpression)] = [
    // (The narrow kinds stand before the wide ones, or they are never found.)
    (.public, labelRe("^(?!.*\\bpay\\b)(post$|post (now|all|reply|comment|tweet|story|to)\\b|publish\\b|tweet( all)?$|go live|\(saves)(re)?(post|publish)\\b)")),
    (.forever, labelRe("^(yes, ?)?(permanently (delete|remove|erase)\\b|(delete|remove|erase)( \\w+){0,2} (immediately|permanently|forever|for (good|every(one|body)))\\b|factory reset\\b|(permanently )?(delete|close) (my |your |the |this )?(\\w+ )?\(anAccount))|^empty (the )?(trash|(recycle )?bin)( now)?$|^(erase|wipe) (this |the |my |your )?(disk|drive|device|mac|volume|iphone|ipad|all content)\\b")),
    (.pay, labelRe("(?<!\\b(how|ways?|where|when|sick|holiday|equal|gross|net) (to )?)\\bpay\\b(?! (attention|slips?|stubs?|dates?|days?|grades?|scales?|gap)\\b)|\\bbuy( now| it| with|$)|^buy\\b|^purchase\\b(?! (history|orders?|dates?)\\b)|\\bplace (your |my |the )?order|^order now|^(complete|confirm|submit) (the |my |your )?(order|purchase|payment|booking|reservation)|^confirm and pay|^donate\\b|^(transfer|send|request) (money|funds)|^transfer( now)?$|^withdraw\\b|^sell( now)?$|^(book|reserve)( now)?$|^subscribe (now|for)|^start (my |your |the )?(free )?trial|^(upgrade|renew) (now|for)|^add (funds|money)|^top up|^checkout with|^check out with|apple pay|paypal")),
    (.send, labelRe("^(re)?send\\b(?! (to (back|front)|back|backward|feedback|a copy|to (ip|dev|kin)|diagnostic|usage))|^schedule send|^post$|^post (now|all|reply|comment|tweet|story|to)\\b|^publish\\b|^\(saves)(re)?(send|submit)\\b|^tweet( all)?$|^submit\\b|^share now|^go live|^(call|dial|facetime)( now)?$|^invite( \\w+)?$|^place call|^start call")),
    (.delete, labelRe("^(permanently |yes, ?)?delete\\b|^erase\\b|^move to (the )?(trash|bin)|^(empty|trash)( (the )?(trash|bin))?$|^uninstall\\b|^wipe\\b|^don.t save|^discard\\b|^remove\\b|^clear (history|all|data|browsing)|^factory reset|^reset (all|to|settings|this)|^deactivate\\b|^close account|^(revert|overwrite)\\b|^cancel (my |the |your )?(subscription|plan|membership|order|booking|account)|^leave (group|server|team)|^replace$")),
    (.power, labelRe("^(shut ?down|restart|log ?out)\\b")),
]
/// The page of a shop or a bank where Return may pay.
private let payingPage = labelRe("checkout|payment|place order|\\bbilling\\b|\\bpay\\b|zur kasse|\\bkassen?\\b|zahlung|bezahlen|bestellung|paiement|commande\\b|\\bcaisse\\b|finaliser (l.|mon |votre )?achat|\\bpag(o|ar|a\\b)|pedido|(finalizar|confirmar|completar|concluir|resum(en|o) d[aeo]) (la |a |tu |su |sua )?(compra|encomenda)"
    + "|pagamento|\\bcassa\\b|(completa|concludi|conferma|riepilogo) (del|l.|il |tuo )*(acquisto|ordine)|^acquisto$|betaling|betalen|betaal(methode|wijze)|afrekenen|bestelling|\\bkassan?\\b|支払|注文|購入手続|^レジ$|收银|收銀|支付|付款|结算|結算|结账|結帳|(确认|確認|提交|送出)(订单|訂單)|결제|주문서"
    + "|оплат|(оформ|подтвер)\\w+ заказ|دفع|(إتمام|إكمال|تأكيد|ملخص) (الطلب|الشراء)|ödeme|sipariş(i| özeti)|płatno|(podsumowanie|złóż) zamówieni|betala|betalning|(slutför|bekräfta|gennemfør|bekræft|fullfør|bekreft|din|ditt|dit) (köp|beställning|køb|kjøp|bestilling|ordre)\\b|maksu|(vahvista|viimeistele) tilaus|tilauksen yhteenveto"
    + "|сплат(ити|а)\\b|(оформ|підтвер)\\w+ замовлення|^platb[ay]\\b|(způsob|metod|možnost|potvrzen|podrobnost)\\w* (o )?platb[yě]\\b|platební (údaj|metod|bran)|fakturační údaj|zaplat(it|te)\\b|(?<!\\w)pokladna\\b|(dokonč|potvrz|souhrn|shrnut|rekapitul|odesl|odeslat)\\w* objednávk[yu]\\b|^(vaše )?objednávka$|^fizetés(?! kalk)|fizetési (mód|adat)|számlázási (cím|adat)|(?<!\\w)pénztár\\b|(?<!\\w)(meg)?rendelés (lead|véglegesít|összeg)|^pl[ăa]t[ăa]\\b|\\bde plat[ăa]\\b|(finaliz|confirm|plas|sumar)\\w* com(anda|andă|enzii)\\b"
    + "|^πληρωμ[ήη]\\b|(τρόπο[ις]|μέθοδο[ις]|στοιχεία|επιβεβαίωση|ολοκλήρωση|ασφαλής) πληρωμ[ήη]ς?\\b|(?<!\\w)ταμε[ίι]ο\\b|(ολοκλήρωση|επιβεβαίωση|σύνοψη|υποβολή|καταχώρ[ηι]ση) (της )?παραγγελ[ίι]ας\\b|(?<!ללא )(?<!בלי )(?<!\\w)[הל]?תשלום\\b|פרטי ה?חיוב|(?<!\\w)ה?קופה\\b|(סיום|אישור|השלמת|ביצוע) ה?(הזמנה|רכישה|קנייה)|भुगतान(?!कर्ता| किया| हो)|बिलिंग (जानकारी|विवरण)|चेकआउट|पेमेंट|ऑर्डर (की पुष्टि|का सारांश|दें)")
/// A field whose Return sends what is in it. (A German “Beschreibung” is none, a “Verantwortliche” neither, nor a French “Achat”.)
private let messageField = labelRe("message|reply|(?<![asuíýě])(?<!\\bne|[aoy]ne)chat|comment(?! (avez|as|est|sont|êtes|faire|puis|peut|pouvons|vous|nous|s.|ça)\\b)|\\bdm\\b|write (a|to)|say something|type here|(?<!\\w)schreib(?!gesch|schutz|tisch|weise|fehler|recht)|(?<!be)nachricht|(?<!ver)antwort|kommentar|kommentier|r[eé]pon[ds]|(?<!\\w)[eé]cri(re|vez|s )"
    + "|mensaje|respuesta|comentario|(?<!\\w)escrib|messaggio|rispo(sta|ndi)|commento|(?<!\\w)scriv(i|ere)|mensagem|resposta|^respond[ae]r?\\b|coment[aá]rio|(?<!\\w)escrev|^conversar (em|com)|(?<!\\w)bericht(en|je)?\\b|(?<!ver)antwoord|reactie|\\breage(er|ren)\\b|opmerking|(?<!\\w)schrijf"
    + "|メッセージ|返信|コメント|チャット|聊天|说点|說點|说些|채팅|消息|訊息|(输入|輸入|发送|键入|鍵入)(信息|文字|内容|內容)|(键入|鍵入|撰写|撰寫|写|寫)新?(邮件|郵件|信)|回复|回覆|回應|留言|评论|評論|메시지|답장|답글|댓글|сообщени|(?<!\\w)чат\\b|комментар|ответ(?!ств)|напи(ши|сать)|رسالة|رسالتك|مراسلة|تعليق|(?<!\\w)رد(ا|ك)?\\b|اكتب"
    + "|mesaj|yorum|yanıt|wiadomość|odpowied|komentarz|napisz|meddelande|(?<!\\w)svar(a|et)?\\b|(?<!\\w)skriv (ett|en|et|ditt?|din|något|noget|noe|h[äe]r)\\b|besked|melding(?!en)|viesti|vastau|(?<!\\w)vastaa\\b|kommentti|(?<!\\w)kirjoita"
    + "|повідомлення|коментар|(?<!\\w)відпові(сти|дь|ді|дайте)\\b|(?<!\\w)напи(сати|ши|шіть)\\b|zpráv[ayu]\\b|komentář|komentovat|(?<!\\w)odpově[dď](?!n)|(?<!\\w)(nap(iš(te)?|sat)|pište)\\b|üzenet|(?<!\\w)üzenj|hozzászól|(?<!\\w)komment(ek|et)?\\b|csevegés|(?<!\\w)válasz(?!t\\w)|megjegyzést? (ír|hozzá|fűz)|(?<!\\w)írj(on|a)?\\b|(?<!\\w)comenta(riu|riul|rii|ți)\\b|(?<!\\w)scrie(ți|ti)?\\b|r[ăa]spun(de|deți|deti|s|sul)\\b"
    + "|μ[ήη]ν[υύ]μα|σχ[όο]λ[ιί](ο|α|ου)\\b|συνομιλ[ίι]α\\b|απ[άα]ντ[ηή]σ|(?<!\\w)γρ[άα]ψ(τε|ε)\\b|הודע[הת]|תגוב[הת]|תשובה|(הוספת|הזנת|כתיבת) הערה|(?<!\\w)השבה?\\b|(?<!\\w)(כתוב|כתבו|כתבי)\\b|संदेश|सन्देश|मै?[सश]ेज|मेसेज|टिप्पणी|कमेंट|(?<!\\w)चैट|जवाब(?!दा)|उत्तर (दें|लिखें)|(कुछ|यहा[ँं]) लिखें")
/// A field whose Return only looks something up. (Not one for messages to somebody who is called “Task Force” or “Urlaub 2027”.)
private let searchField = labelRe("^(?!(envoyer un |send )?(message|nachricht|mensaje|messaggio|mensagem|bericht|meddelande|besked|melding|wiadomość|сообщение|رسالة|повідомлення|zpráva|üzenet|mesaj|μήνυμα|הודעה) ?(to |an |à |a |para |per |aan |till |til |do |для |в |إلى |pro |către |pentru |προς |για |אל |ל|[#@])).*?(search|find|filter|address|\\burl|go to|jump|look ?up|\\bask |\\bto:|recipient|name|title|subject"
    + "|(?<!\\w)(durch|nach)?such(e|en|st|begriff|wort|feld)\\b|empfänger|\\b(an|à|para|a|aan|till?|do|kime) ?:|recherche|chercher|destinat[aáà][ir]|busca(r|dor|ndo)?\\b|b[uú]squeda|\\bcerca(re|ndo)?\\b|ricerca|pesquis|\\bprocur(ar?|e|ando)\\b|(?<!\\w)(door|op)?zoek|ontvanger|adress?|direcci[oó]n|indirizzo|endere[cç]o|betreff|objet|asunto|oggetto|assunto|onderwerp"
    + "|\\bnom\\b|nombre|\\bnome\\b|naam|titt?el|titre|t[ií]tulo|titolo|検索|探す|宛先|件名|名前|氏名|タイトル|住所|(ファイル|フォルダ|ユーザー?|商品|会社)名|お探し|关键词|关键字|關鍵字|找什[么麼]|搜索|搜尋|查找|尋找|寻找|收件|主题|主題|主旨|名称|名稱|姓名|标题|標題|地址|검색|찾기|받는 ?사람|제목|이름|주소|찾으|поиск|найти|\\bискать\\b|ищете|\\bкому\\b|получател|\\bтема\\b|\\bимя\\b|назван|заголов|адрес"
    + "|بحث|إلى ?:|المستلم|موضوع|(?<!\\w)(ال)?اسم|عنوان|تبحث|\\bara(ma|y[ıi]n)?\\b|\\bkonu\\b|(?<!\\w)al[ıi]c[ıi]|^ad([ıi]n[ıi]z)? ?[:*]?$|(?<!\\w)ad[ıi]\\b|\\bar[ıi]yor|başl[ıi]k|szuka|znajd[źz]|(?<!\\w)temat|odbiorc|nazw|\\bimi[ęe]\\b|tytuł|(?<!\\w)(genom)?sök|mottag|ämne|namn\\b|rubrik|\\bletar\\b|leder du|\\bleter\\b|(?<!\\w)søg|modtag|\\bemne|navn\\b|overskrift|(?<!\\w)søk|mottak|\\b(hae|haku|etsit?)\\b|vastaanott|\\baihe\\b|nimi\\b|otsikko|osoite"
    + "|пошук|знайти|шука(ти|єте|й)|отримувач|одержувач|\\bім[ʼ’'я]|прізвищ|\\bназв[аиу]\\b|(?<!\\w)(vy)?hled|(?<!\\w)naj(ít|dě?te)\\b|\\bkomu\\b|předmět|jméno|název|příjemc|(?<!\\w)filtr|(?<!\\w)keres(?!ked|zt)|címzett|(?<!\\w)tárgy\\b|név\\b|\\bneve\\b|\\bcím(e|ed)?\\b|(?<!\\w)szűr[őéj]|(?<!\\w)c[ăa]ut[aăâ]|cauți\\b|găsește|^către\\b|\\bsubiect|\\b(pre)?nume(le)?\\b|\\btitlu"
    + "|αναζ[ήη]τ|ψάχνετε|(?<!\\w)βρε[ίι]τε|(?<!\\w)προς ?:|παραλ[ήη]πτ|(?<!\\w)θ[έε]μα\\b|(όνομα|ονομα|ώνυμο)|τ[ίι]τλος|διε[ύυ]θυνσ|φ[ίι]λτρ|חיפוש|חפש|מחפש|נמען|נמענים|נושא|(?<!\\w)ה?שם\\b|כותרת|כתובת|סינון|(?<!\\w)אל ?:|खोज|ढू[ँं]ढ|सर्च|प्राप्तकर्ता|विषय|(?<!\\w)नाम|शीर्षक|(?<!\\w)पता\\b)")
/// Pages where Return talks to an assistant, not to a person.
/// (Between the marks of a title: “Cat names - Claude”, but not “Claude Dupont | Messages”, and not “Claude | Messenger”.)
private let assistantPage = labelRe("(^\\W*|[-–—|:•/] ?)((chatgpt|(google )?gemini|(microsoft )?copilot|perplexity( ai)?|grok|deepseek|le chat|mistral( ai)?)(?=\\W*$| ?[-–—|:•/])|claude(?=\\W*$| [-–—] (google chrome|chromium|microsoft edge|brave|vivaldi|opera|arc|dia|comet|(mozilla )?firefox)))")
/// Its field and its button say so themselves, when the title of the page is only that of the conversation.
private let assistantField = labelRe("\\bprompts?\\b|chatgpt|\\bask (gemini|copilot|perplexity|grok|deepseek|le chat)\\b|\\bmessage (copilot|deepseek)\\b")

private func first(_ re: NSRegularExpression, in s: String) -> String? {
    guard !s.isEmpty, let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let r = Range(m.range, in: s) else { return nil }
    return String(s[r])
}
/// A page can call itself and its fields whatever it likes, and at any length: to look for many words in all of that takes seconds.
private func few(_ s: String) -> String { String(s.unicodeScalars.prefix(1000)) }

/// For the tests: what a field with this name is taken for.
func fieldKind(_ s: String) -> String { first(searchField, in: s) != nil ? "search" : first(messageField, in: s) != nil ? "message" : first(payingPage, in: s) != nil ? "paying" : "-" }

/// What pressing something with this name does, if it sends, deletes, pays or ends the session. `asked`: it is the question of a dialog.
func labelRisk(_ label: String, asked: Bool = false) -> (kind: Risk.Kind, word: String)? {
    let s = label.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.isEmpty || s.hasSuffix("…") || s.hasSuffix("...") || s.hasSuffix("⋯") { return nil }
    for (kind, re) in riskyLabels { if let w = first(re, in: s) {
        if !asked && onlySounds(kind, s) || Elsewhere.clears(s) { return nil }
        return (kind.whole == .send && Elsewhere.risk(s) == .pay ? .pay : kind, w)
    } }
    // (A word that no button uses is a thing of the person's: “Milch kaufen”. That matters in a list: onlyNames.)
    return Elsewhere.risk(s).flatMap { !asked && onlySounds($0, s) ? nil : ($0, Elsewhere.knows(s) ? s : "") }
}
/// A code for logging in comes to the person themselves, a filter that is taken off a list deletes nothing, and a quiz that begins again is not the Mac.
private func onlySounds(_ k: Risk.Kind, _ s: String) -> Bool {
    switch k {
    case .send: return first(codeForThem, in: s) != nil
    case .delete: return first(aFilter, in: s) != nil
    case .power: return first(noLoss, in: s) != nil
    case .pay: return first(appointment, in: s) != nil
    default: return false
    }
}
/// “5pm to 6pm, Pay rent, Ida Stone”: a calendar on the web makes a button of each appointment.
private let appointment = labelRe("^\\W*(all.day|ganztägig|\\d{1,2}([:.]\\d\\d)? ?([ap]\\.?m\\.?|uhr)?( ?(to|bis|until|[–-]) ?\\d{1,2}([:.]\\d\\d)? ?([ap]\\.?m\\.?|uhr)?)?), ")
private let codeForThem = labelRe("^(re)?send (me )?((a|an|the|my|new|another) )*((verification|security|sms|text|log.?in|sign.?in|one.?time|confirmation|access|activation|authentication) )*(code|otp|passcode)( (again|now|by|via|per)\\b.*| to (my|your|this) .*| to .*[@*•+\\d].*)?$"
    + "|^(re)?send (me )?((a|an|the|my|new|another) )*((password|magic|log.?in|sign.?in|reset|verification|activation) )+(link|e-?mail|instructions)( again)?$"
    + "|^((den|neuen|einen) )*([\\w-]*code|[\\w-]*tan)( \\w+){0,2} (senden|zusenden|schicken)$|^r?envoyer (le |un |moi |nouveau |à nouveau )*code\\b|^(re)?enviar (el |un |o |um |nuevo |novo )*c[óo]digo\\b|^(re)?invia (il |un |di nuovo |nuovo )*codice\\b|^(nieuwe )?code (opnieuw )?(verzenden|versturen|sturen)$")
private let aFilter = labelRe("^(?!(yes, ?)?(permanently |delete )|.*\\b(and|und|et|y|e|en|data|daten)\\b)(\\S+ ){0,3}(filters?|filtern|filtres?|filtros?|filtr[oi]|filtry|filtreler\\w*|\\S*(フィルタ|筛选|篩選|필터|фильтр)\\S*)\\b")

/// The deletions that are a deed of their own, also as the answer to a question: the Bin, an account, a disk, and with everybody.
private let ownDeed = labelRe("\\b(trash|bin|account)\\b|\\bfor every(one|body)\\b|^(yes, ?)?(erase|wipe|factory reset)\\b")
private let emptiesIt = labelRe("^empty\\b"), atOnce = labelRe("^delete immediately")
/// Of a name in another language Elsewhere tells only that it sends or deletes. These say which of them others can read, and what is gone for good:
/// the Bin emptied, for everybody, an account (always), and what calls itself final (not when an app asks back with it).
private let postsAbroad = labelRe("\\b(posten|veröffentlichen|twittern|tweeten|plaatsen|publiceren|yayınla|paylaş)$|^kommentieren$|^(publier|poster|tweeter|commenter|publicar|postear|postar|tuitear|twittear|tweetar|comentar|pubblica|twitta|commenta|publiceren|publiceer|plaatsen)\\b"
    + "|(投稿|公開|ツイート|ポスト)(する)?$|^(立即|全部|确认|確認)?(发布|发表|發佈|發布|發表)|(게시|게시하기|올리기)$|^опубликовать\\b|^نشر\\b|^(yayınla|paylaş|opublikuj|publicera|slå op|udgiv|publiser|julkaise)\\b")
private let goneAbroad = labelRe("^(?=.*(leer|vider|vide la|vaciar|vac[ií]a|esvazi|s?vuota|leeg|空に|清倒|清空|비우|очист|опустош|спорожн|فراغ|فريغ|boşalt|opróżni|wyczyść|töm|tøm|tyhjenn|vysyp|vyprázdn|ürít|gol[ie]|άδει|רוקן|ריקון|(ख\\u093C?|\\u0959)ाली))"
    + "(?=.*(papierkorb|corbeille|papelera|basur|lixeira|lixo|reciclagem|cestino|prullen|ゴミ箱|ごみ箱|废纸|廢紙|垃圾|回收|휴지통|корзин|смітник|кошик|سلة|çöp|geri dönüşüm|kosz(?!yk)|papperskorg|papirk|søppel|roskakori|koš(?!ík)|kuk[aá]|lomtár|coș|κάδ|פח|סל|אשפה|ट्रैश|रद्दी|कूड़े|कचरा))"
    + "|\\b(für alle|pour (tous|tout le monde)|para (todos|todo el mundo)|per tutti|voor iedereen|у вс[еі]х|для вс[еі]х|(dla|u) wszystkich|för alla|for alle|kaikilta|herkesten)\\b|全員|所有人|모두에게|모든 사람|للجميع|^prullen\\w+ legen"
    + "|^((mein|dein|ihr|das|dieses) )?(benutzer)?(konto|account)( (endgültig|dauerhaft|jetzt|wirklich))? (löschen|entfernen|kündigen|schließen)$|^(mijn )?account (verwijderen|opheffen|sluiten|opzeggen)$"
    + "|^(supprimer|clôturer|fermer|résilier|eliminar|borrar|cerrar|excluir|encerrar|apagar|elimina|cancella|chiudi|verwijder|sluit)( \\w+ment[eo]?)? (l.|((le|mon|ton|votre|la|mi|tu|su|a|o|minha|sua|il|il mio|il tuo|je|mijn|het|uw) )?)(compte(?! rendu)|cuenta|conta|account)\\b"
    + "|^アカウント(を)?(完全に)?(削除|閉鎖|解約)|^(删除|刪除|注销|註銷|关闭|關閉)(此|我的)?(账[号户]|帐[号户]|帳[號戶])|^계정 ?(을 ?)?(삭제|탈퇴|해지)|^(удалить|закрыть) (мой |этот )?(аккаунт|уч[её]тную запись)|^(حذف|إغلاق) (ال)?حساب|^hesab\\w*( \\w+)? (sil|kapat)|^(usuń|zamknij|radera|ta bort|stäng|slet|luk|slett|steng|avsluta|poista|sulje)( \\w+)? (kont[oa]|kontot|kontoen|tili(ni)?)\\b")
private let finalAbroad = labelRe("endgültig|unwiderruflich|dauerhaft|^sofort löschen|définitive|definitiv|definitief|permanent|^supprimer immédiatement|^eliminar inmediatamente|^elimina subito|für immer|pour toujours|para s(ie|e)mpre|per sempre|voorgoed|för alltid|for all?tid|完全に(削除|消去)|すぐに削除|永久|彻底|徹底|立即删除|立即刪除|영구|완전히|즉시 삭제|навсегда|немедленно|نهائي|kalıcı|hemen sil|trwale|na zawsze|natychmiast|omedelbart|med det samme|umiddelbart|pysyvästi|heti")
/// Where a name stands says more than the name alone. A “Post” in a chat or a mail app is a message like any other. An app that asks back
/// about a deletion often calls it final (“Delete permanently”), and that is no second one. And what the Finder empties and Disk Utility
/// erases is gone, however short the button says it.
func kindHere(_ k: Risk.Kind, _ label: String, bundle: String, asksBack: Bool) -> Risk.Kind {
    switch k {
    case .public, .send: return (k == .public || first(postsAbroad, in: label) != nil) && !chatApps.contains(bundle) && !mailApps.contains(bundle) ? .public : .send
    case .forever: return asksBack && first(ownDeed, in: label) == nil ? .delete : .forever
    case .delete:
        return bundle == "com.apple.DiskUtility" || bundle == "com.apple.finder" && first(emptiesIt, in: label) != nil || first(goneAbroad, in: label) != nil || !asksBack && first(finalAbroad, in: label) != nil ? .forever : .delete
    default: return k
    }
}

/// “Delete” in a dialog that asks “Delete your account?” is about the account, and that is more than a mere deletion.
private let bigger = labelRe("\\b(accounts?|trash|bin|konto|compte|cuenta|conta|kont[oa]|kontot|kontoen|tili|hesab\\w*)\\b|アカウント|[账帐帳][号户號戶]|계정|аккаунт|уч[её]тн|حساب")
func deedAsked(_ k: Risk.Kind, _ texts: @autoclosure () -> [String]) -> Risk.Kind {
    guard k == .delete, case let l = texts(), l.count < 9, let r = neutralRisk("OK", asked: l), r.kind == .forever, first(bigger, in: r.word) != nil else { return k }
    return .forever
}

/// Words from the picture are the name of what is pressed there. `l`: what stands there, and what it was called in the step.
func writtenRisk(_ l: [String], _ pid: pid_t, _ el: AXUIElement?) -> Risk? {
    guard let s = l.first(where: { labelRisk($0) != nil }), let r = labelRisk(s) else { return nil }
    let back = inDialog(el)
    let k = kindHere(r.kind, s, bundle: bundleId(pid), asksBack: back)
    return Risk(kind: back ? deedAsked(k, el.map(dialogTexts) ?? []) : k, why: "“\(clean(l[0], 60))” is written there", app: pid, asksBack: back)
}

private let neutralName = labelRe("^(ok(ay)?|yes|sure|(yes, )?(continue|proceed|confirm|go ahead)( anyway)?|yes, (i.m sure|do it|please)|i understand|ja|oui|s[ií]|sim|fortfahren|best[äa]tigen|continuer|confirmer|continuar|confirmar|aceptar|continua|conferma|doorgaan|bevestigen"
    + "|はい|続ける|続行|確認|是|是的|好|好的|确定|確定|确认|继续|繼續|예|네|확인|계속|да|ок|продолжить|подтвердить|نعم|موافق|متابعة|تأكيد|evet|tamam|devam( et)?|onayla|tak|kontynuuj|potwierdź|fortsätt|bekräfta|fortsæt|bekræft|fortsett|bekreft|kyllä|jatka|vahvista)[.!]?$")
private let aboutTo = labelRe("^you( are|.re) about to\\b")
private let wondering = labelRe("^(are you( really| absolutely| quite)? (sure|certain)( that)?( you( really| still)?( want|.d like| would like| wish)( me)? to)?|(do|did) you( really| still)? (want|wish|mean)( me)? to|would you like( me)? to|you( are|.re) about to|really|permanently|definitely|also|(möchten|wollen) sie|(möchtest|willst) du|sind sie sicher, dass sie|wirklich|voulez-vous( vraiment)?|(est[áa]s? segur[oa] de que )?(quieres?|deseas?)( realmente)?|vuoi( davvero)?|(tem certeza (de )?que )?(deseja|quer)( mesmo)?|wil je( echt)?"
    + "|czy( na pewno)? chcesz( na pewno)?|(är du säker på att )?(vill du|du vill)( verkligen)?|(er du sikker på,? at )?(vil du|du vil)( virkelig)?|haluatko( varmasti)?|(вы )?(уверены, что|действительно)( вы)?( хотите)?|(вы )?хотите( ли вы)?)\\b[\\s,:]*|^[您你]?(真的)?(确定|確定|确认|確認|是否)[要想]?|^هل (أنت متأكد (من )?(أنك )?)?تريد( حق[اً]+)?\\s*")
/// Where the question stands at the end: “…を削除しますか”, “… silmek istiyor musunuz”.
private let wondered = labelRe("(します|しても(よろしい|いい|よい|良い)です)か$|[吗嗎]$|(하시겠습니까|할까요|하겠습니까)$|m[ea]k ist(iyor|ediğiniz).*$")
/// What a question asks about in other words than a button has them.
private let alsoLost = labelRe("^move\\b.*\\bto (the )?(trash|bin)\\b|^(replace|overwrite)\\b|^clear\\b.*\\b(history|data|messages|chat|conversation|everything)\\b|^(about )?(delet|remov|eras|discard|empty|overwrit)ing\\b|\\bwithout saving\\b|\\blos(e|ing) (your|all|any|the|unsaved)\\b")
private let alsoSent = labelRe("^(reply|respond|forward|notify|call|dial)\\b(?! (me|us|it)\\b)")
private let alsoPosted = labelRe("^post (this|these|the|your|my|it)\\b|^share (this|these|it|(the|your|my) (posts?|photos?|pictures?|videos?|album|story|status|page|profile|list|article))\\b")
private let money = "([$€£¥₹]\\s?\\d|\\d[\\d.,]*\\s?([$€£¥₹]|(euros?|dollars?|pounds?|bucks|usd|eur|gbp|chf|francs?|yen)\\b))"
private let alsoPaid = labelRe("^(send|transfer|donate|give|pay|charge|withdraw|deposit|tip)( [\\w’']+)? \(money)|^(renew|upgrade|book|reserve|order|subscribe|rent|unlock|extend|(place (a |your |this )?)?bid)\\b.*\(money)(?![\\d.,]* (off|discount|credit))")
private let noLoss = labelRe("^send (me|us)\\b|^send (a |an |the |your )?(crash|error|bug|problem|anonymous|usage|diagnostic)|^restart (the |this |your )?(game|level|round|match|song|video|timer|quiz|tour|tutorial|lesson|download)")
/// The dialog says that it is gone for good (see ownDeed), however little its button says.
private let goneThen = labelRe("\\b(delet|eras|clos)\\w* (my |your |the |this )?(\\w+ )?\(anAccount)|\\baccount( and [\\w ,]+)? will be( \\w+)? (deleted|closed|erased)\\b|\\b(empty|erase)\\b.{0,30}\\b(trash|bin)\\b|\\bfor every(one|body)\\b")
/// “This will delete all messages. Continue?”
private let bareAsk = labelRe("^((yes|ok(ay)?|continue|proceed|go on|go ahead|confirm|is (that|this) ok(ay)?|are you( really| absolutely| quite)? (sure|certain))( anyway| now)?)?$")
private let leaving = labelRe("^(leave|close|quit|exit|go back|reload|refresh|navigate|start over|abandon)\\b")
private let announced = labelRe("\\b(this|that|it|you|we|continuing|proceeding|[\\w’']+ing (it|this|that))( will|.ll| is going to| are going to| is about to| are about to|.re about to)( also| now| permanently| irrevocably)* (delete|remove|erase|discard|overwrite|empty)\\b"
    + "|\\b(will|going to|about to) be( also| now| permanently| immediately| irrevocably)* (deleted|removed|erased|discarded|overwritten|emptied)\\b(?! (after|in|when|if|automatically)\\b)")
private let announcedAbroad = labelRe("\\b(wird|werden)\\b.{0,40}\\bgelöscht\\b|(sera|seront) (définitivement )?supprimé|\\bse eliminar[áa]n?\\b|verr(à|anno) eliminat|ser(á|ão) (excluíd|eliminad|apagad)|\\b(wordt|worden)\\b.{0,40}\\bverwijderd\\b|削除されます|将被删除|將被刪除|삭제됩니다|(будет|будут) удален|سيتم حذف|silinecek|(zostanie|zostaną) usunięt|kommer att (raderas|tas bort)|(vil blive|bliver|vil bli|blir) slettet|poistetaan")
private let charged = labelRe("\\b(you|your( [\\w ]{0,20})? (card|account)( ending( in)? \\d+)?|\(money))( will|.ll| are going to| is going to) be (charged|billed|debited|deducted)\\b|\\b(will|going to) (charge|bill|debit) (you|your)\\b")
private let chargedAbroad = labelRe("\\b(wird|werden)\\b.{0,40}\\b(berechnet|abgebucht|belastet)\\b|vous serez (débité|facturé)|\\bse (te |le )?cobrar|addebitat|ser(á|ão) cobrad|in rekening gebracht|afgeschreven|請求されます|扣款|청구됩니다|(будет|будут) списан|tahsil edilecek|obciążon|debiteras|belastes|veloitetaan")
private let willLose = labelRe("\\b(changes|edits|work|progress|data|drafts?|text)\\b.{0,30}\\b(will|would) (all )?be lost\\b|\\byou( will|.ll) lose (your|all|any|the)\\b")
private let unsaved = labelRe("\\bunsaved\\b|\\b(changes|edits|work|progress|data|drafts?|text)\\b.{0,30}\\b(may be lost|might be lost|(will|may|might) not be saved|(haven.t|have not|hasn.t|has not) been saved)\\b"
    + "|\\b(geh(en|t)|gaa[nt])\\b.{0,30}\\bverloren\\b|\\bverloren gehen\\b|(sera|seront) perdu|\\bse perder[áa]|andr(à|anno) pers|ser(á|ão) perdid|失われます|[将將会會].{0,6}丢失|[将將会會].{0,6}丟失|손실[됩될]|사라집니다|(будут|будет) (потерян|утерян)|не сохранятся|ستفقد|سيتم فقد|kaybolacak|(zostanie|zostaną) utracon|går (förlorade|tabt|tapt)|menetetään")
/// “Nothing will be deleted.”
private let spared = labelRe("\\b(nothing|none( of [\\w ]+)?|no( \\w+){1,3}) (will|is|are|would)\\b")
private let noWayBack = labelRe("\\b(can.t|cannot|can not) (be (undone|reversed|recovered|restored)|undo)\\b|\\birreversible\\b")
/// “Delete failed”: there it is over, and nothing is asked.
private let over = labelRe("\\b(fail(ed|ure)?|errors?|completed?|success\\w*|finished|done|not|cannot|can.t|couldn.t|unable|required|denied|unavailable|\\w+ed)\\b")
/// “OK” and “Yes” say nothing; the question in their dialog does: “Are you sure you want to delete all 300 contacts?” `texts`: what stands there.
func neutralRisk(_ label: String, asked texts: [String]) -> (kind: Risk.Kind, word: String)? {
    guard first(neutralName, in: label.trimmingCharacters(in: .whitespacesAndNewlines)) != nil else { return nil }
    func lost(_ s: String, _ k: Risk.Kind = .delete) -> (kind: Risk.Kind, word: String) { (k == .delete && first(goneThen, in: s) != nil ? .forever : k, s) }
    /// As a button has it, or with “the” for “this”: “Place this order”. (“How would you like to pay?” pays nothing yet.)
    func named(_ s: String) -> (kind: Risk.Kind, word: String)? {
        for t in s.contains(" this ") ? [s, s.replacingOccurrences(of: " this ", with: " the ")] : [s] {
            if let r = labelRisk(t, asked: true), r.kind != .pay || t.lowercased().hasPrefix(r.word.lowercased()) { return r }
        }
        return nil
    }
    let texts = texts.prefix(12).map { String($0.prefix(400)) }, asks = texts.contains { $0.contains { "?？؟".contains($0) } }
    for t in texts {
        // Every sentence that ends in “?”. (The full stop in “report.txt” ends none.) Where none does, it can still say what comes: “You are about to delete 3 events.”
        let parts = t.split(omittingEmptySubsequences: false, whereSeparator: { "?？؟".contains($0) })
        for s in asks ? parts.dropLast() : parts {
            let l = s.replacingOccurrences(of: "(?<=[.!:])\\s+|(?<=[。！])|\\n", with: "\u{1}", options: .regularExpression).split(separator: "\u{1}").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t¿\u{A0}\u{202F}")) }
            guard let last = asks ? l.last : l.first(where: { first(aboutTo, in: $0) != nil }) ?? "" else { continue }
            var q = last
            let whole = last + (asks ? "?" : "")
            for _ in 0..<3 { if let a = first(wondering, in: q) { q = String(q.dropFirst(a.count)) } }
            if let a = first(wondered, in: q) { q = String(q.dropLast(a.count)) }
            if first(noLoss, in: q) != nil { continue }
            if first(alsoLost, in: q) != nil { return lost(whole) }
            for (k, re) in [(Risk.Kind.pay, alsoPaid), (.send, alsoSent), (.public, alsoPosted)] where first(re, in: q) != nil { return (k, whole) }
            if let r = named(q) { return lost(whole, kindHere(r.kind, q, bundle: "", asksBack: true)) }
            // It asks about nothing by itself (“Continue?”), or about leaving. What else stands there?
            let bare = q.isEmpty || first(bareAsk, in: q) != nil || first(neutralName, in: q) != nil, told = l.dropLast() + texts
            func says(_ l: NSRegularExpression...) -> String? { told.first { s in l.contains { first($0, in: s) != nil } && first(spared, in: s) == nil } }
            if bare, let a = says(charged) ?? (asks ? says(chargedAbroad) : nil) { return (.pay, a) }
            if bare, let a = says(announced) ?? (asks ? says(announcedAbroad) : nil) { return lost(a) }
            if bare || first(leaving, in: q) != nil, let a = says(willLose) ?? (asks ? says(unsaved) : nil) { return (.delete, a) }
            // “Delete project”, and below that “Are you sure?” or “This can’t be undone.”
            if bare, asks || says(noWayBack) != nil { for a in told where a.count <= 80 && first(over, in: a) == nil {
                if let r = named(a) { return lost(a, kindHere(r.kind, a, bundle: "", asksBack: true)) }
            } }
        }
    }
    return nil
}
/// Return presses the default button. (What is in a sheet names the window below as its window, and it is the sheet that has the button.)
private func defaultRisk(_ win: AXUIElement?, _ focused: AXUIElement?, _ pid: pid_t) -> Risk? {
    guard let win else { return nil }
    let sheet = focused.flatMap { axElement($0, "AXTopLevelUIElement") } ?? (axAttr(win, "AXChildren") as? [AXUIElement] ?? []).prefix(60).first { axString($0, "AXRole") == "AXSheet" }
    guard let def = sheet.flatMap({ axElement($0, "AXDefaultButton") }) ?? axElement(win, "AXDefaultButton"), let t = axString(def, "AXTitle") else { return nil }
    let back = inDialog(win, focused)
    if let r = labelRisk(t), case let k = kindHere(r.kind, t, bundle: bundleId(pid), asksBack: back) { return Risk(kind: back ? deedAsked(k, dialogTexts(def)) : k, why: "Return presses the default button “\(clean(t, 50))”", app: pid, asksBack: back) }
    return answerRisk(def, t).map { Risk(kind: $0.kind, why: "Return presses the default button, and \($0.why)", app: pid, asksBack: true) }
}
/// What stands in the dialog that this control is in. Empty when it is in none.
private func dialogTexts(_ el: AXUIElement) -> [String] {
    var cur = el, root: AXUIElement?
    for _ in 0..<24 {
        guard root == nil, let p = axElement(cur, "AXParent"), let role = axString(p, "AXRole") else { break }
        if role == "AXSheet" || ["AXDialog", "AXSystemDialog", "AXApplicationDialog", "AXApplicationAlertDialog"].contains(axString(p, "AXSubrole") ?? "") { root = p }
        if role == "AXWindow" { break }
        cur = p
    }
    guard let root else { return [] }
    var out = [axString(root, "AXTitle"), axString(root, "AXDescription")].compactMap { $0 }.filter { !$0.isEmpty }, seen = 0
    // (A sentence can be in pieces: “Delete ”, “report.txt”, “?”.)
    func read(_ e: AXUIElement, _ depth: Int) {
        var line = ""
        for k in (axAttr(e, "AXChildren") as? [AXUIElement] ?? []).prefix(40) where seen < 120 && out.count < 12 {
            seen += 1
            let i = elInfo(k)
            if i.role == "AXStaticText" { line += (line.isEmpty ? "" : " ") + (i.value.isEmpty ? i.label : i.value) }
            else if depth < 8, !textRoles.contains(i.role), !pressedByName.contains(i.role) { read(k, depth + 1) }
        }
        if !line.isEmpty { out.append(line) }
    }
    read(root, 0)
    return out
}
private func answerRisk(_ el: AXUIElement, _ label: String) -> Risk? {
    guard first(neutralName, in: label.trimmingCharacters(in: .whitespacesAndNewlines)) != nil, let r = neutralRisk(label, asked: dialogTexts(el)) else { return nil }
    return Risk(kind: kindHere(r.kind, r.word, bundle: bundleId(hostPid(el)), asksBack: true), why: "“\(clean(label, 30))” answers “\(clean(r.word, 100))”", app: hostPid(el), asksBack: true)
}
/// “Comment” often only opens the box for one. With something written in the box it sends that.
let commentName = labelRe("^(comment|commenter|kommentieren|comentar|commenta|reageren|kommentera|kommentér|kommenter|kommentoi|skomentuj|yorum yap|コメント(する)?|评论|評論|댓글( ?달기)?|(про)?комментировать|تعليق)$")
private func writtenNear(_ el: AXUIElement) -> Bool {
    var cur = el
    for _ in 0..<6 {
        guard let p = axElement(cur, "AXParent"), !["AXWindow", "AXWebArea", "AXApplication"].contains(axString(p, "AXRole") ?? "AXWindow") else { return false }
        cur = p
        var queue = [p], seen = 0
        while !queue.isEmpty, seen < 40 {
            let e = queue.removeFirst(); seen += 1
            if textRoles.contains(axString(e, "AXRole") ?? "") { return !(axString(e, "AXValue") ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            queue += (axAttr(e, "AXChildren") as? [AXUIElement] ?? []).prefix(20)
        }
    }
    return false
}

/// The commands in a text, each as its words, roughly as a shell reads them.
private func shellWords(_ text: String) -> [[String]] {
    var out: [[String]] = [], cur: [String] = [], word = "", some = false, quote: Character?, slash = false
    func space() { if some { cur.append(word) }; word = ""; some = false }
    func stop() { space(); if !cur.isEmpty { out.append(cur) }; cur = [] }
    for c in text {
        if slash { slash = false; if !c.isNewline { word.append(c); some = true }; continue }          // (at the end of a line it goes on in the next)
        if c == "\\", quote != "'" { slash = true; continue }
        if let q = quote { if c == q { quote = nil } else { word.append(c) }; continue }
        switch c {
        case "'", "\"": quote = c; some = true
        case " ", "\t": space()
        case ";", "&", "|", "(", ")", "{", "}", "`": stop()
        default: if c.isNewline { stop() } else { word.append(c); some = true }
        }
    }
    stop()
    return out
}
/// What a program makes anew whenever it is wanted: nobody misses it.
private let madeAnew = labelRe("^(\\./)?([\\w.@-]+/)*(build|dist|out|target|node_modules|\\.build|\\.next|\\.nuxt|\\.turbo|\\.cache|\\.parcel-cache|\\.pytest_cache|\\.gradle|\\.venv|venv|__pycache__|coverage|Pods|DerivedData|tmp|temp)(/\\*?)?$"
    + "|^(/private)?/tmp/|^\\$TMPDIR|/DerivedData(/|$)|/Library/Caches/[^/.*]|^(\\./)?([\\w.@-]+/)*(package-lock\\.json|yarn\\.lock|pnpm-lock\\.yaml|Podfile\\.lock)$|^(\\.DS_Store|\\*?\\.(pyc|o|class))$")
private let scriptEmpties = labelRe("\\bempty( the)? trash\\b"), scriptDeletes = labelRe("\\bdelete\\b|\\bdo shell script\\b.*\\brm\\b"), scriptEnds = labelRe("\\bto (restart|shut ?down|log ?out|sleep)\\b")
private let codeDeletes = labelRe("\\b(rmtree|unlink(sync)?|rm(dir)?sync|removedirs)\\b|\\bos\\.(remove|rmdir)\\b|\\bfileutils\\.(rm|remove)|\\b(file|dir)\\.delete\\b|\\brm -")
private let hereText = labelRe("^\\s*(?:cat|tee)\\b[^|]*<<-?\\s*['\"]?(\\w+)[^|]*$")
/// What is only written into a file runs nothing yet: the lines from “cat > x <<END” to “END”. (Line by line: one pattern for all of it takes seconds.)
private func withoutHereText(_ text: String) -> String {
    let l = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
    var out: [String] = [], n = 0
    while n < l.count {
        if l[n].contains("<<"), let m = hereText.firstMatch(in: l[n], range: NSRange(l[n].startIndex..., in: l[n])), let r = Range(m.range(at: 1), in: l[n]) {
            let end = l[n][r]
            guard let k = l[(n + 1)...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == end }) else { return (out + l[n...]).joined(separator: "\n") }
            n = k + 1
        } else { out.append(l[n]); n += 1 }
    }
    return out.joined(separator: "\n")
}
/// A yes for the terminal is none for deleting: what a command does besides running, and the words that say so.
private func commandKinds(_ text: String, _ depth: Int = 0) -> [(kind: Risk.Kind, word: String)] {
    var out: [(kind: Risk.Kind, word: String)] = []
    func anew(_ s: String) -> Bool { first(madeAnew, in: s) != nil && s.range(of: "[^./]/\\.\\.(/|$)", options: .regularExpression) == nil }     // (“/tmp/../Users” is not in /tmp)
    func inner(_ s: String) { if depth < 3 { out += commandKinds(s, depth + 1) } }
    for all in shellWords(depth == 0 ? withoutHereText(text) : text) {
        var w = all[...], listed = false
        while let f = w.first {             // what can stand before the command itself
            if ["sudo", "doas", "env", "time", "nohup", "nice", "exec", "command", "builtin", "caffeinate", "then", "do", "else", "if", "while", "until", "!", "xargs"].contains(f) {
                listed = listed || f == "xargs"; w = w.dropFirst()
                let valued = f == "xargs" ? ["-n", "-I", "-P", "-L", "-s"] : f == "nice" ? ["-n"] : ["-u", "-g", "-p"]
                while let o = w.first, o.hasPrefix("-") { w = w.dropFirst(valued.contains(o) ? 2 : 1) }
            } else if f.range(of: "^\\w+=", options: .regularExpression) != nil { w = w.dropFirst() } else { break }
        }
        guard let f = w.first else { continue }
        let name = (f as NSString).lastPathComponent.lowercased(), rest = w.dropFirst(), things = rest.filter { !$0.hasPrefix("-") }
        func add(_ k: Risk.Kind) { out.append((k, w.joined(separator: " "))) }
        func option(_ l: ArraySlice<String>, _ long: String, _ short: Character) -> Bool { l.contains { $0 == long || $0.hasPrefix("-") && !$0.hasPrefix("--") && $0.contains(short) } }
        switch name {
        case "rm", "rmdir", "unlink", "shred", "srm", "trash":
            if things.contains(where: { $0.contains(".Trash") }) { add(.forever) } else if listed || things.contains(where: { !anew($0) }) { add(.delete) }
        case "find":
            func after(_ o: Set<String>) -> [String] { rest.indices.filter { o.contains(rest[$0]) && $0 + 1 < rest.endIndex }.map { rest[$0 + 1] } }
            let runs = after(["-exec", "-execdir", "-ok"]).contains { ["rm", "rmdir", "unlink", "shred"].contains(($0 as NSString).lastPathComponent) }, named = after(["-name", "-iname"])
            if rest.contains("-delete") || runs, named.isEmpty || named.contains(where: { !anew($0) }) { add(.delete) }
        case "git":
            var g = rest
            while let o = g.first, o.hasPrefix("-") { g = g.dropFirst(["-C", "-c"].contains(o) ? 2 : 1) }
            if let does = g.first, case let o = g.dropFirst(), does == "clean" && !option(o, "--dry-run", "n") || does == "reset" && o.contains("--hard") || does == "push" && (option(o, "--force", "f") || option(o, "--delete", "d") || o.contains { $0.hasPrefix("+") || $0.hasPrefix(":") }) { add(.delete) }
        case "diskutil":
            let a = things.map { $0.lowercased() }
            if let v = a.first, v.hasPrefix("erase") || ["reformat", "partitiondisk", "secureerase", "zerodisk", "randomdisk"].contains(v) || v == "apfs" && a.count > 1 && (a[1].hasPrefix("delete") || a[1].hasPrefix("erase")) { add(.forever) }
        case "dd": if things.contains(where: { $0.hasPrefix("of=/dev/") && !["of=/dev/null", "of=/dev/stdout"].contains($0) }) { add(.forever) }
        case "shutdown", "reboot", "halt": add(.power)
        case "sh", "bash", "zsh", "dash", "ksh", "fish": if let k = rest.firstIndex(where: { $0.hasPrefix("-") && !$0.hasPrefix("--") && $0.hasSuffix("c") }), k + 1 < rest.endIndex { inner(rest[k + 1]) }
        case "eval": inner(rest.joined(separator: " "))
        case "rsync": if rest.contains(where: { $0.hasPrefix("--del") }), !option(rest, "--dry-run", "n") { add(.delete) }
        case "osascript", "python", "python3", "node", "ruby", "perl", "php":      // a script in one line (what stands in a file cannot be known)
            let s = rest.joined(separator: " ")
            if name == "osascript" {
                if first(scriptEmpties, in: s) != nil { add(.forever) } else if first(scriptDeletes, in: s) != nil { add(.delete) } else if first(scriptEnds, in: s) != nil { add(.power) }
            } else if rest.contains("-c") || rest.contains("-e") || rest.contains("-r"), first(codeDeletes, in: s) != nil { add(.delete) }
        case "ssh":
            var h = rest
            while let o = h.first, o.hasPrefix("-") { h = h.dropFirst(o.count == 2 && "bcDeFIiJLlmopQRSwW".contains(o.last ?? " ") ? 2 : 1) }
            inner(h.dropFirst().joined(separator: " "))
        default: if name.hasPrefix("mkfs") || name.hasPrefix("newfs") { add(.forever) }
        }
    }
    return out
}
/// For a text that goes where commands run. `field`: the name of the control. An editor is a terminal only in the part that is one; when
/// that cannot be told, one line may be a command, and several are code that nothing runs yet.
func commandRisks(_ text: String, app: pid_t = 0, field: String = "") -> [Risk] {
    if app != 0, !terminalApps.contains(bundleId(app)), field.range(of: "terminal|console|shell", options: [.regularExpression, .caseInsensitive]) == nil, !field.isEmpty || text.contains("\n") { return [] }
    return commandKinds(String(text.prefix(20_000))).reduce(into: []) { out, r in
        if !out.contains(where: { $0.kind == r.kind }) { out.append(Risk(kind: r.kind, why: "the command says “\(clean(r.word, 60))”", app: app)) }
    }
}
/// What is pasted there runs like what is typed, as far as Claude9 may look at the clipboard.
func pastedRisks(_ pid: pid_t) -> [Risk] {
    guard appRisk(pid, .type, nil)?.kind == .shell, let t = clipboardPreview() else { return [] }
    return commandRisks(t, app: pid)
}

/// Role, labels and parent of a control, fetched in one Accessibility round trip.
struct ElInfo {
    /// False when the control did not answer: it no longer exists, or its app is busy.
    let ok: Bool
    /// The app is busy: it did not answer in time.
    var timedOut = false
    let role, subrole, title, desc, help: String
    /// The text of a static text element (other values are not kept).
    let value: String
    let parent: AXUIElement?
    var label: String {
        if !title.isEmpty { return title }
        if !desc.isEmpty { return desc }
        return value
    }
    /// False when the app shows it greyed out.
    var enabled = true
    /// A password field (macOS reports it as a text field with a secure subrole).
    var secure: Bool { role == "AXSecureTextField" || subrole == "AXSecureTextField" }
    /// The role as `see` lists it.
    var listedRole: String { secure ? "AXSecureTextField" : role }
}
private let infoAttrs = ["AXRole", "AXSubrole", "AXTitle", "AXDescription", "AXHelp", "AXParent", "AXValue", "AXEnabled"] as CFArray

func elInfo(_ el: AXUIElement) -> ElInfo {
    var vals: CFArray?
    let err = AXUIElementCopyMultipleAttributeValues(el, infoAttrs, AXCopyMultipleAttributeOptions(rawValue: 0), &vals)
    guard err == .success, let a = vals as? [AnyObject], a.count == 8, let role = a[0] as? String, !role.isEmpty else {
        return ElInfo(ok: false, timedOut: err == .cannotComplete, role: "", subrole: "", title: "", desc: "", help: "", value: "", parent: nil)
    }
    let parent: AXUIElement? = CFGetTypeID(a[5]) == AXUIElementGetTypeID() ? (a[5] as! AXUIElement) : nil
    var value = ""
    if role == "AXStaticText", let s = a[6] as? String { value = s.count > 300 ? String(s.prefix(300)) : s }
    return ElInfo(ok: true, role: role, subrole: a[1] as? String ?? "", title: a[2] as? String ?? "",
                  desc: a[3] as? String ?? "", help: a[4] as? String ?? "", value: value, parent: parent,
                  enabled: (a[7] as? NSNumber)?.boolValue ?? true)
}

/// The words of the list row a control sits in: ten “Delete” buttons differ only in that. Empty when it is in none.
func rowText(_ el: AXUIElement) -> String {
    var cur = el
    for _ in 0..<6 {
        guard let p = axElement(cur, "AXParent"), let role = axString(p, "AXRole"), !["AXWindow", "AXApplication", "AXWebArea"].contains(role) else { return "" }
        if role == "AXRow" || role == "AXCell" {
            var out: [String] = []
            func collect(_ e: AXUIElement, _ depth: Int) {
                for k in (axAttr(e, "AXChildren") as? [AXUIElement] ?? []).prefix(12) where out.count < 4 {
                    if axString(k, "AXRole") == "AXStaticText", let s = axString(k, "AXValue") ?? axString(k, "AXTitle"), !s.isEmpty { out.append(clean(s, 60)) }
                    else if depth < 3 { collect(k, depth + 1) }
                }
            }
            collect(p, 0)
            if !out.isEmpty { return out.joined(separator: ", ") }
        }
        cur = p
    }
    return ""
}

func describe(_ info: ElInfo, pid: pid_t) -> String {
    let kind = info.secure ? "Password field" : (info.role.isEmpty ? "Element" : String(info.role.dropFirst(2)))
    return "\(kind) “\(clean(info.label, 60))” in \(appName(pid))"
}

/// Controls that are pressed: their name says what that does.
let pressedByName: Set<String> = ["AXButton", "AXMenuItem", "AXMenuBarItem", "AXLink", "AXCheckBox", "AXRadioButton", "AXTab",
                                          "AXPopUpButton", "AXMenuButton", "AXSwitch", "AXToggle"]

/// A control is risky when its own name, or that of the control it sits in, says that pressing it sends, deletes or pays.
func elementRisk(_ el: AXUIElement, _ first: ElInfo) -> Risk? {
    var info = first, at = el, bin = false
    // A notification that asks for a permission. (Its “Allow” is not pressed at all: ClaudeApps.mayPress.)
    if ["ok", "options"].contains(first.label.lowercased()), bundleId(axPid(el)) == "com.apple.notificationcenterui" {
        return Risk(kind: .settings, why: "it answers a question of macOS")
    }
    for depth in 0..<3 {
        if ["AXWindow", "AXApplication", "AXScrollArea", "AXWebArea"].contains(info.role) || textRoles.contains(info.role) { break }
        let pressed = pressedByName.contains(info.role)
        // A link with a long name leads somewhere; a text says something. Only short ones are taken for a button, and what the law wants the last
        // button of a shop to say.
        let limit = info.role == "AXLink" || !pressed ? 24 : 200, does = info.role == "AXButton" || info.role == "AXMenuItem"
        for s in [info.title, info.desc, info.help, info.value] where !s.isEmpty && (s.count <= limit || lastWord(s)) {
            // A mailbox or a link called “Trash” is opened. Only as a button does it throw something away.
            if s.lowercased() == "trash", !does { bin = true; continue }
            if let r = labelRisk(s), info.role != "AXPopUpButton", !onlyOpens(at), !(r.kind == .send && ["send", "submit"].contains { r.word.lowercased().hasPrefix($0) } && toAssistant(el, s)) {
                let win = axElement(el, "AXWindow"), app = win.map(axPid) ?? hostPid(el), back = inDialog(win, el), k = kindHere(r.kind, s, bundle: bundleId(app), asksBack: back)
                if onlyNames(at, info, k, s, r.word.count == s.count, app, back) { continue }
                var r = Risk(kind: back ? deedAsked(k, dialogTexts(el)) : k, why: "the control is called “\(clean(s, 60))”", app: app, asksBack: back)
                if !back, isBrowser(app) { r.spot = spot(at, info, s, app) }
                return r
            }
        }
        if pressed, let r = moreRisk(el, info, bin: bin && does) { return r }
        // A control with a name of its own says what it does; a text or an image is judged with the button around it.
        if pressed, !info.label.isEmpty { break }
        guard depth < 2, let p = info.parent else { break }
        info = elInfo(p); at = p
        if !info.ok { break }
    }
    return nil
}
private func lastWord(_ s: String) -> Bool { s.count < 45 && first(orderByLaw, in: s) != nil }
private let orderByLaw = labelRe("^\\W*((jetzt )?(zahlungs|kosten)pflichtig \\S+|(commander?|pedido|ordine|encomenda|bestelling|order) (avec|con|com|met|with) (obligation|obligaci[oó]n|obbligo|obrigação|betalingsverplichting)( \\S+){0,2})\\W*$")
/// It is the name of something and no command: what is ticked or chosen (“Send me offers”, a browser's tab “Delete your account - Help”), and what
/// stands in a list (a note “Buy milk”, a mail from “PayPal”). There only the bare command counts: “Send”, “Publish now”. `whole`: all of the name
/// is what a button says (“Place order”).
private func onlyNames(_ el: AXUIElement, _ i: ElInfo, _ k: Risk.Kind, _ s: String, _ whole: Bool, _ app: pid_t, _ asked: Bool) -> Bool {
    let ticked = ["AXCheckBox", "AXRadioButton", "AXTab", "AXSwitch", "AXToggle"].contains(i.role), payer = first(aPayer, in: s) != nil
    guard ticked || !pressedByName.contains(i.role), first(bareCommand, in: s) == nil || payer else { return false }
    // (“Delete all files as well”, in a dialog that deletes, is a part of it. And a switch that publishes does it at once.)
    if ticked { return !(asked && (k.whole == .delete || k == .power) || k == .public && i.subrole == "AXSwitch") }
    let bundle = bundleId(app), things = ownThings.contains(bundle), theirs = things || mailApps.contains(bundle), web = isBrowser(app) || isChromium(app)
    guard things || i.role != "AXImage", theirs || k == .pay || k.whole == .send else { return false }
    var at = el, name = theirs || payer || !whole && first(madeOfText, in: s) == nil
    for _ in 0..<8 {
        guard let p = axElement(at, "AXParent"), let r = axString(p, "AXRole"), r != "AXWebArea" else { return false }
        // (A link with a long name leads somewhere: the subject and the first words of a mail in Gmail.)
        if pressedByName.contains(r) { guard r == "AXLink", elInfo(p).label.count > 24 else { return false }; name = true }
        if r == "AXRow" || r == "AXCell" || r == "AXWindow" && things { return name }
        // (The menu of a web page can be a list of texts.)
        if r == "AXList" || r == "AXOutline" || r == "AXTable" { return name && (k == .pay || !web) }
        at = p
    }
    return false
}
private let bareCommand = labelRe("^\\W*(go live|\\S+)( (now|all|it|this|them|anyway|jetzt|sofort|alles?|maintenant|tout|ahora|todo|adesso|tutto|agora|nu))?\\W*$")
private let aPayer = labelRe("^\\W*(paypal|apple pay)\\W*$")
/// A text or a picture is always a thing of the person's here. (What can be pressed is a button or the item of a menu.)
private let ownThings: Set<String> = ["com.apple.finder", "com.apple.iCal", "com.apple.Notes", "com.apple.reminders", "com.apple.Music"]
/// Elsewhere a text in a list can be all that there is of a button: “Pay invoice”, “Pay $20”, “Send message”.
private let madeOfText = labelRe("\\d|[$€£¥]|^\\W*(\\S+ ){1,3}(pay|orders?|purchases?|payments?|bookings?|reservations?|invoices?|bills?|balance|fees?|fines?|tickets?|items?|credits|coins|tokens|shares|premium|pro|plan|trial|funds|money|here|online|again"
    + "|messages?|e?-?mails?|requests?|forms?|reminders?|invitations?|invites?|reviews?|answers?|repl(y|ies)|comments?|applications?|posts?|articles?|pages?|(web)?site|links?|files?|reports?|location|paypal|apple pay|factures?|facturas?|fattur[ae]|faturas?|factuur|commandes?|pedidos?|ordin[ei]|billets?|entradas?|boletos?|bigliett[io]|ingressos?|demandes?|solicitud(es)?|richiest[ae]|formulaires?|formularios?|formulários?|modul[oi])\\W*$|^\\W*(\\S+ )?(tickets?|karten?|coins|münzen|credits|gutscheine?|anfragen?|antrag|anträge|formulare?|bewerbung|kaartjes?|munten|aanvraag|formulier) \\S+\\W*$")
/// A page says of it that it opens a panel, a menu or a dialog (aria-haspopup). Like a name that ends in “…”, it does nothing by itself yet, and
/// neither does a pop-up button (“Erase deleted messages: Never”).
private func onlyOpens(_ el: AXUIElement) -> Bool {
    if axBool(el, "AXHasPopup") { return true }
    // (A browser answers the question for its state with “no” for every control, and lists it only where the page has said it.)
    var l: CFArray?
    return AXUIElementCopyAttributeNames(el, &l) == .success && (l as? [String] ?? []).contains("AXExpanded")
}
/// Where on the web a control is. (What takes a look at the page is left out when nothing can come of it.)
private func spot(_ el: AXUIElement, _ info: ElInfo, _ name: String, _ app: pid_t) -> (name: String, alone: Bool, page: String, link: String) {
    // (An address with something behind “?” can do the deed itself.)
    let to = info.role == "AXLink" ? (axAttr(el, "AXURL") as? URL).flatMap { $0.query == nil ? place($0) : nil } ?? "" : ""
    let second = Permit.shared.onWay(app)
    return (name, second && isAlone(info, app), second || !to.isEmpty || first(hasPages, in: name) != nil ? pageOf(el) : "", to)
}
/// An address without what follows “?” or “#”: a list says there that something in it has changed.
private func place(_ u: URL) -> String { u.scheme?.hasPrefix("http") ?? false ? (u.host ?? "") + (u.path.hasSuffix("/") ? String(u.path.dropLast()) : u.path) : "" }
func pageOf(_ el: AXUIElement) -> String {
    var at = el
    for _ in 0..<80 {
        if axString(at, "AXRole") == "AXWebArea" { return (axAttr(at, "AXURL") as? URL).map(place) ?? "" }
        guard let p = axElement(at, "AXParent") else { break }
        at = p
    }
    return ""
}
/// The second half of a deed that a site asks for on a page of its own: what it is called there, and what is cancelled in that way. (Not a photo or a
/// message: behind the one that was deleted comes the next one, with the same button.)
private let confirming = labelRe("\\b(now|yes|confirm|finish|complete|anyway|jetzt|ja|sofort|trotzdem|bestätigen|oui|maintenant|confirmer|sí|sì|sim|ahora|agora|confirmar|adesso|conferma|nu|bevestigen)\\b|^(はい|是|确认|確認|네|예)|^да\\b")
private let hasPages = labelRe("\\b(subscription|membership|plan|order|booking|reservation|\\w*abo|\\w*abonnement|mitgliedschaft|\\w*vertrag|buchung|bestellung|reservierung|adhésion|commande|réservation|suscripción|membresía|pedido|reserva|assinatura|abbonamento|iscrizione|ordine|prenotazione|lidmaatschap|bestelling|boeking|reservering)\\b")
private let everything = labelRe("\\b(all|every\\w*|alle[ns]?|tous|toutes|tout|tod[oa]s?|tutt[eio]|allemaal|tudo)\\b|すべて|全部|所有|모두|все")
/// A step on the way to it: a reason is chosen, something is written, “Continue”. (With Return an address can have been typed.)
private let goesOnward = labelRe("^(type|replace)\\b(?!.*press Return)|^scroll\\b|^(click|press) (radiobutton|checkbox|popupbutton|combobox|textfield|textarea|menuitem) "
    + "|^(click|press) \\w+ “(next|skip|proceed|(yes, |no, )?(continue|(i )?still want)( (to|and) cancel\\w*( .*)?| anyway)?|no,? thanks|weiter( zur kündigung)?|fortfahren|überspringen|nein,? danke|continuer|suivant|non,? merci|continuar|siguiente|no,? gracias|continua|avanti|no,? grazie|doorgaan|volgende|nee,? bedankt|avançar|próximo|não,? obrigad[oa]|続ける|続行|次へ|继续|繼續|下一步|계속|다음|далее|продолжить)”")
/// What Claude or another assistant is sent reaches no person.
private func toAssistant(_ el: AXUIElement, _ label: String) -> Bool {
    if first(assistantField, in: label) != nil || ClaudeApps.its(axPid(el)) { return true }
    guard let w = axElement(el, "AXWindow"), isBrowser(axPid(w)) else { return false }
    return first(assistantPage, in: few(axString(w, "AXTitle") ?? "")) != nil
}

/// What the name alone does not tell: an answer to a question, a comment that is written already, a button around a picture of a bin, and
/// what the Finder calls “Delete Immediately…”. (The button of the question that follows on that says only “Delete”.)
private func moreRisk(_ el: AXUIElement, _ info: ElInfo, bin: Bool) -> Risk? {
    if let r = answerRisk(el, info.label) { return r }
    let app = axPid(el), bundle = bundleId(app), name = info.label.lowercased()
    if bin { return Risk(kind: .delete, why: "the control is called “Trash”", app: hostPid(el), asksBack: inDialog(el)) }
    if info.role == "AXButton", first(commentName, in: name) != nil, writtenNear(el) { return Risk(kind: kindHere(.public, name, bundle: bundle, asksBack: false), why: "“\(clean(info.label, 30))” sends what is written there", app: hostPid(el), asksBack: inDialog(el)) }
    if bundle == "com.apple.finder", first(atOnce, in: name) != nil { return Risk(kind: .forever, why: "“Delete Immediately” does not put it into the Bin", app: app) }
    return nil
}

// MARK: - where the keyboard focus is

enum Focus {
    case element(AXUIElement, ElInfo)
    case none               // the app says nothing has the keyboard focus
    case unknown            // the app did not answer
}

func focusOf(_ pid: pid_t) -> Focus {
    switch safetyLookup(pid, "AXFocusedUIElement") {
    case .element(let el):
        let info = elInfo(el)
        return info.ok ? .element(el, info) : .unknown
    case .none: return .none
    case .unknown: return .unknown
    }
}

/// Throws when keys sent to `pid` now would go into a password field, or when that cannot be ruled out.
/// Returns the control that has the keyboard focus, if the app names one.
@discardableResult
func requireNonSecureFocus(_ pid: pid_t) throws -> (AXUIElement, ElInfo)? {
    switch focusOf(pid) {
    case .element(let el, let info):
        if info.secure {
            throw C9Error("Not done: the keyboard focus is in a password field. Claude9 does not type passwords; ask the user to type it themselves.")
        }
        return (el, info)
    case .none: return nil
    case .unknown:
        throw C9Error("Not done: \(appName(pid)) did not answer when asked where the keyboard focus is, so a password field cannot be ruled out. Try again, or name the control by id or label.")
    }
}

// MARK: - keys that can send, delete or log out

/// Apps for talking to people, where Return in the text box sends.
let chatApps: Set<String> = [
    "com.apple.MobileSMS", "com.tinyspeck.slackmacgap", "com.hnc.Discord", "net.whatsapp.WhatsApp", "ru.keepcoder.Telegram",
    "org.telegram.desktop", "com.microsoft.teams2", "com.microsoft.teams", "us.zoom.xos", "com.facebook.archon",
    "org.whispersystems.signal-desktop", "com.tencent.xinWeChat", "jp.naver.line.mac", "com.viber.osx", "im.riot.app",
    "Mattermost.Desktop", "com.skype.skype", "com.automattic.beeper.desktop", "com.kakao.KakaoTalkMac", "com.rocketchat.desktop",
    "com.webex.meetingmanager", "Cisco-Systems.Spark",
]
/// Mail apps: Return is a new line there, ⌘Return and ⇧⌘D send.
let mailApps: Set<String> = ["com.apple.mail", "com.microsoft.Outlook", "com.readdle.smartemail-Mac", "com.readdle.SparkDesktop", "com.mimestream.Mimestream"]
private let browsers: Set<String> = chromiumBundles.union([
    "com.apple.Safari", "com.apple.SafariTechnologyPreview", "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition",
    "org.mozilla.nightly", "com.kagi.kagimacOS", "app.zen-browser.zen",
])

func isBrowser(_ pid: pid_t) -> Bool { browsers.contains(bundleId(pid)) }
func isChatApp(_ pid: pid_t) -> Bool { chatApps.contains(bundleId(pid)) }

/// What is pressed or typed here belongs to the question of that dialog.
func inDialog(_ el: AXUIElement?) -> Bool { el.map { inDialog(axElement($0, "AXWindow"), $0) } ?? false }
func keyboardInDialog(_ pid: pid_t) -> Bool {
    guard pid != 0 else { return false }
    let app = appElement(pid), f = axElement(app, "AXFocusedUIElement")
    return inDialog(f.flatMap { axElement($0, "AXWindow") } ?? axElement(app, "AXFocusedWindow"), f)
}

/// A save or confirmation dialog: a sheet, a dialog window, or a dialog of a web page.
private func inDialog(_ win: AXUIElement?, _ focused: AXUIElement?) -> Bool {
    if let win {
        let sub = axString(win, "AXSubrole")
        if axString(win, "AXRole") == "AXSheet" || sub == "AXDialog" || sub == "AXSystemDialog" { return true }
        for k in (axAttr(win, "AXChildren") as? [AXUIElement] ?? []).prefix(60) where axString(k, "AXRole") == "AXSheet" { return true }
    }
    var cur = focused
    for _ in 0..<24 {
        guard let e = cur, let role = axString(e, "AXRole"), role != "AXWindow" else { break }
        if role == "AXSheet" || role == "AXGroup" && ["AXApplicationDialog", "AXApplicationAlertDialog"].contains(axString(e, "AXSubrole") ?? "") { return true }
        cur = axElement(e, "AXParent")
    }
    return false
}

private let documentApps: Set<String> = [
    "com.microsoft.Excel", "com.microsoft.Word", "com.microsoft.Powerpoint", "com.apple.iWork.Numbers", "com.apple.iWork.Pages", "com.apple.iWork.Keynote",
    "com.apple.Numbers", "com.apple.Pages", "com.apple.Keynote", "com.apple.freeform", "com.apple.TextEdit", "org.libreoffice.script", "com.figma.Desktop", "com.bohemiancoding.sketch3",
]

/// Some keys send, delete, press a button or end the login session, depending on where the keyboard focus is.
/// `target` is the control the key is meant for, when the caller named one; otherwise the app's focused control. `times`: how often it is pressed.
func keyRisk(code: CGKeyCode, flags: CGEventFlags, name: String, pid: pid_t, target: AXUIElement? = nil, times: Int = 1) -> Risk? {
    let cmd = flags.contains(.maskCommand), shift = flags.contains(.maskShift)
    let opt = flags.contains(.maskAlternate), ctrl = flags.contains(.maskControl)
    let isReturn = code == 36 || code == 76, isDelete = code == 51 || code == 117
    let isSpace = code == 49 && !cmd && !ctrl && !opt
    let bundle = bundleId(pid)
    // Shortcuts that sit in the Apple menu of every app.
    if name == "q" && cmd && shift { return Risk(kind: .power, why: opt ? "⌥⇧⌘Q logs out of this Mac at once" : "⇧⌘Q logs out of this Mac") }
    if name == "q" && cmd && ctrl { return Risk(kind: .power, why: "⌃⌘Q locks the screen") }
    if code == 53 && cmd && opt { return Risk(kind: .delete, why: "⌥⌘Esc opens Force Quit") }          // (what is not saved there is lost: see Meant)
    if name == "d" && cmd && shift && mailApps.contains(bundle) { return Risk(kind: .send, why: "⇧⌘D sends the message in mail apps", app: pid) }
    let cmdD = name == "d" && cmd && !shift && !opt && !ctrl
    guard isReturn || isDelete || isSpace || cmdD else { return nil }

    // Where the key would land.
    var focused: AXUIElement?, info: ElInfo?
    if let target {
        let i = elInfo(target)
        if i.ok { focused = target; info = i }
    } else if case .element(let el, let i) = focusOf(pid) { focused = el; info = i }
    let app = appElement(pid)
    let win = focused.flatMap { axElement($0, "AXWindow") } ?? axElement(app, "AXFocusedWindow") ?? axElement(app, "AXMainWindow")
    let role = info?.role ?? "", inText = textRoles.contains(role)

    if cmdD { return inDialog(win, focused) ? Risk(kind: .delete, why: "⌘D chooses Don’t Save or Delete in a save dialog") : nil }
    if isDelete {
        // The Finder has more than one Command-Delete, and only the plain one puts something into the Bin.
        let finder = bundle == "com.apple.finder"
        if cmd, shift, finder { return Risk(kind: .forever, why: "⇧⌘Delete empties the Bin", app: pid) }
        // In a web page it goes back or does nothing; in a text field it deletes text, which can be undone.
        if inText || browsers.contains(bundle) || role == "AXWebArea" { return nil }
        // In a sheet, a document or a drawing it empties cells or takes out a shape: ⌘Z brings that back.
        if documentApps.contains(bundle), !inDialog(win, focused) { return nil }
        // (Each press can take one more. Without a control that has the keyboard it may as well be text that is deleted letter by letter.)
        let items = finder || !role.isEmpty ? times : 1
        if cmd, opt, finder { return Risk(kind: .forever, why: "⌥⌘Delete deletes it at once, not into the Bin", app: pid, items: items) }
        return Risk(kind: .delete, why: cmd ? "⌘Delete deletes or trashes the selected item" : "Delete pressed outside a text field can delete the selected item", app: pid, items: items)
    }
    // Space or Return on a control that is not a text field presses it.
    if let focused, let info, !inText, role != "AXWebArea", let r = elementRisk(focused, info) {
        return Risk(kind: r.kind, why: "\(isSpace ? "Space" : "Return") presses the focused control, and \(r.why)", app: r.app, asksBack: r.asksBack, items: times)
    }
    if isSpace { return nil }
    let label = few([info?.title, info?.desc, info?.help].compactMap { $0 }.joined(separator: " ")
        + (focused.flatMap { axString($0, "AXPlaceholderValue") }.map { " " + $0 } ?? ""))
    let page = few(win.flatMap { axString($0, "AXTitle") } ?? "")
    let looksUp = role == "AXSearchField" || info?.subrole == "AXSearchField" || (role != "AXTextArea" && first(searchField, in: label) != nil)
    if cmd {
        if mailApps.contains(bundle) || chatApps.contains(bundle) { return Risk(kind: .send, why: "⌘Return sends the message in this app", app: pid) }
        if browsers.contains(bundle), inText, !looksUp, first(assistantPage, in: page) == nil, first(assistantField, in: label) == nil { return Risk(kind: .send, why: "⌘Return sends what is written in many web pages", app: pid) }
        return nil
    }
    if shift || opt || ctrl { return nil }                  // a new line, or nothing
    if chatApps.contains(bundle) {
        if looksUp { return nil }
        // No readable focus counts too: these apps send on Return wherever their own text box is.
        if role == "AXTextArea" || !inText || first(messageField, in: label) != nil { return Risk(kind: .send, why: "Return sends the message in this app", app: pid) }
        return nil
    }
    if browsers.contains(bundle) {
        if inDialog(win, nil), let r = defaultRisk(win, focused, pid) { return r }
        if looksUp || first(assistantPage, in: page) != nil || first(assistantField, in: label) != nil { return nil }
        if first(payingPage, in: page) != nil { return Risk(kind: .pay, why: "Return on the page “\(clean(page, 50))” may pay or place an order") }
        // The body of a web mail is a text too, but Return only makes a new line in it.
        if role == "AXTextArea" || role == "AXTextField" || role == "AXComboBox", first(messageField, in: label) != nil,
           label.range(of: "message body", options: .caseInsensitive) == nil {
            return Risk(kind: .send, why: "Return in the field “\(clean(label, 40))” may send it", app: pid)
        }
        return nil
    }
    if role == "AXTextArea" { return nil }                  // a new line
    return defaultRisk(win, focused, pid)
}
