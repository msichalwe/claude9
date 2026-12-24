import AppKit
import Carbon.HIToolbox

/// The person has pressed Esc or said “wait”: what Claude does on this Mac stands still where it is, until they let it go
/// on or stop it. Claude itself is not told. Its next step just takes longer, and it can read and think meanwhile.
enum Hold {
    private static let lock = NSLock()
    private static var _since: UInt64 = 0, _touched = false, _waiting = 0, _number = 0, _uses = 0, _still: UInt64 = 0, _handed: UInt64 = 0
    static var on: Bool { lock.lock(); defer { lock.unlock() }; return _since != 0 }
    /// For as long as the person is talking to Claude, its hands do not move either. That is no pause: nothing is shown of it,
    /// and it goes on by itself. (At most half a minute, whatever happens.)
    static func still(_ s: Bool) { lock.lock(); _still = s ? nowNs() : 0; lock.unlock() }
    /// Something new has just been said or written to Claude while it works: not one more step before it has the words.
    /// (AgentHub ends it the moment it does; otherwise it is over by itself.)
    static func handing() { lock.lock(); _handed = nowNs(); lock.unlock() }
    /// Nothing may move just now, for any of the three reasons.
    static var blocks: Bool { lock.lock(); defer { lock.unlock() }; return _since != 0 || _still != 0 && msSince(_still) < 30_000 || _handed != 0 && msSince(_handed) < 1_500 }
    static var isStill: Bool { lock.lock(); defer { lock.unlock() }; return _still != 0 && msSince(_still) < 30_000 }
    /// Some step stands still because of it.
    static var waits: Bool { lock.lock(); defer { lock.unlock() }; return _waiting > 0 }
    /// Which pause it is.
    static var number: Int { lock.lock(); defer { lock.unlock() }; return _number }
    /// The person does something on the Mac themselves meanwhile: Claude hears of it afterwards.
    static func touch() { lock.lock(); if _since != 0 { _touched = true; _uses += 1 }; lock.unlock() }
    /// Counts what the person does themselves while Claude is held. When it is another number than when Claude last saw the
    /// screen, the place where its next step would land need not be the same any more.
    static var uses: Int { lock.lock(); defer { lock.unlock() }; return _uses }

    /// Any thread. `why`: for the log.
    static func begin(_ why: String) {
        lock.lock(); let new = _since == 0; if new { _since = nowNs(); _touched = false; _number += 1 }; lock.unlock()
        guard new else { return }
        Journal.shared.add("stop", "the user paused Claude (\(why))")
        if uiEnabled { DispatchQueue.main.async { Island.shared.factsChanged() } }
    }
    /// Any thread. It goes on, or what was held is over. `only`: when it is still this pause.
    static func end(only n: Int? = nil) {
        lock.lock()
        let was = n == nil || n == _number ? _since : 0, touched = _touched
        if was != 0 { _since = 0 }
        if n == nil { _handed = 0 }
        lock.unlock()
        guard was != 0 else { return }
        let secs = msSince(was) / 1000
        if touched { Hands.used(for: secs) }
        Journal.shared.add("stop", "the pause is over after \(Int(secs)) s")
        if uiEnabled { DispatchQueue.main.async { Island.shared.factsChanged() } }
    }
    /// Any thread but the main one, before every step and in the middle of long ones.
    static func pass(_ cancelled: () -> Bool) throws {
        guard blocks else { return }
        let t0 = nowNs()
        lock.lock(); _waiting += 1; lock.unlock()
        defer { lock.lock(); _waiting -= 1; lock.unlock() }
        while blocks {
            if Safety.shared.stopped { throw C9Error(stopText) }
            if cancelled() { throw C9Error("cancelled") }
            if msSince(t0) > 1_800_000 { throw C9Error("Not done: the user has paused you for half an hour. Stop here, and say in one line how far you got.") }
            usleep(15_000)
        }
    }
}

/// While Claude works, two kinds of the person's own keys are not for the app in front: Esc, which makes Claude hold still,
/// and what they write while Claude9's field is open. Claude borrows the keyboard from that field for its steps; the
/// person need not know when. Their next letter brings the keyboard back, and that letter is not lost.
///
/// It looks at keys only while one of the two can happen. Nothing it sees is kept or written down.
enum KeyGate {
    enum Way: String { case pass, hold, field }

    /// What it goes by. All of it is known beforehand: a key never waits for an answer.
    struct State: Equatable {
        var working = false         // Claude is at work where the person can see it
        var armed = false           // the field is open, and what the person writes belongs in it
        var hasKeys = false         // it has the keyboard already
        var draft = false           // something is written in it
        var ownUse = false          // the person has been using the app in front themselves just now (looked up with each key)
        var twice = false           // it is Esc, and one has gone to the app in front a moment ago: this one is meant for Claude
        var held = false            // Claude stands still: whether they write something themselves meanwhile has to be known
        var quiet: Bool { !working && !held && !(armed && !hasKeys) }
    }
    struct Key {
        var code: Int, text: String, command = false, control = false, option = false, ours = false, again = false
    }

    /// With this key the person goes somewhere else: to another app, a search, the address line, a new window. What they
    /// write next belongs there, and not one letter of it to Claude.
    static func leaves(_ k: Key, _ s: State) -> Bool {
        guard s.armed, !k.ours else { return false }
        if k.control { return !k.command && !k.option && [kVK_LeftArrow, kVK_RightArrow].contains(k.code) }        // the next desktop
        if k.code == kVK_Space { return k.command || k.option }         // Spotlight, or another launcher
        if k.code == kVK_Tab { return k.command }
        return !s.hasKeys && k.command && !k.option && [kVK_ANSI_L, kVK_ANSI_T, kVK_ANSI_F, kVK_ANSI_N, kVK_ANSI_K, kVK_ANSI_O, kVK_ANSI_G, kVK_ANSI_P, kVK_ANSI_S, kVK_ANSI_J,
                                          kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_Comma, kVK_ANSI_Grave].contains(k.code)
    }

    static func way(_ k: Key, _ s: State) -> Way {
        if k.ours || s.hasKeys || leaves(k, s) { return .pass }
        if k.code == kVK_Escape {
            // Whoever is busy in the app in front means that app.
            guard s.working, !k.command, !k.control, !k.option, !k.again else { return .pass }
            return s.armed || !s.ownUse || s.twice ? .hold : .pass
        }
        guard s.armed else { return .pass }
        if k.command {
            // Pasting goes where the writing goes. The rest of the shortcuts belong to the app.
            guard !k.control, !k.option else { return .pass }
            return k.code == kVK_ANSI_V || (s.draft && ([kVK_ANSI_A, kVK_ANSI_C, kVK_ANSI_X, kVK_ANSI_Z] + moves).contains(k.code)) ? .field : .pass
        }
        if k.control { return .pass }
        if moves.contains(k.code) { return s.draft ? .field : .pass }
        guard let c = k.text.unicodeScalars.first, c.value >= 0x20, c.value != 0x7F, !(0xF700...0xF8FF).contains(c.value) else { return .pass }
        // A space by itself pauses films and turns pages; no sentence begins with one.
        return c == " " && !s.draft ? .pass : .field
    }

    /// Keys that only do something to what is written already.
    private static let moves = [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow, kVK_Delete, kVK_ForwardDelete, kVK_Return, kVK_ANSI_KeypadEnter, kVK_Home, kVK_End, kVK_Tab]

    // MARK: the keys themselves

    private static let lock = NSLock()
    private static func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
    private static var state = State()
    private static var tap: CFMachPort?, running = false, failed = false
    private static var caught: [CGEvent] = [], catching = false, held: Set<Int> = []     // `held`: keys whose press was taken; the app does not get their release either
    private static var passedAt: UInt64 = 0     // when the app in front last got a key of the person's
    private static var wroteAt: UInt64 = 0, escAt: UInt64 = 0       // … one other than Esc, and when Esc went there
    /// With the lock held: what is only known at the moment of a key.
    private static func looked(_ k: Key, _ clicked: Bool) -> State {
        var s = state
        s.ownUse = clicked || msSince(wroteAt) < 3000
        s.twice = k.code == kVK_Escape && escAt != 0 && msSince(escAt) < 1200
        return s
    }
    /// With the lock held: the app in front has got it. (Esc itself is no reason to give the next Esc to that app as well.)
    private static func passed(_ k: Key) {
        passedAt = nowNs()
        if k.code != kVK_Escape { wroteAt = passedAt; escAt = 0 } else if !k.again { escAt = passedAt }
    }

    /// The person has given keys to the app in front since then, and just now. (Moving the pointer is not that.)
    static func used(since t: UInt64) -> Bool { locked { passedAt > t && msSince(passedAt) < 5000 } }

    /// It can do its part. Test runs never touch the person's keyboard.
    static var works: Bool { testMode || locked { !failed } }

    /// Main thread: what is so now.
    static func set(_ s: State) {
        let (new, on) = locked { () -> (Bool, Bool) in let c = state != s; state = s; return (c, !s.quiet || catching) }
        guard new, !testMode else { return }
        if on { open() }
        if let t = locked({ tap }) { CGEvent.tapEnable(tap: t, enable: on) }
    }
    /// Main thread. Before Claude borrows the keyboard for the first time: whether the person's keys can be followed at all.
    static func prepare() {
        guard !testMode, locked({ tap == nil }) else { return }
        open()
        if let t = locked({ tap }) { CGEvent.tapEnable(tap: t, enable: !locked { state.quiet }) }
    }
    static var now: State { locked { state } }

    private static func open() {
        guard locked({ let go = tap == nil && !running; if go { running = true }; return go }) else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue)
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, e, _ in
            KeyGate.see(type, e) ? nil : Unmanaged.passUnretained(e)
        }, userInfo: nil) else {
            audit("the person's keys cannot be followed while Claude works (no permission): the field closes when Claude needs the keyboard")
            locked { failed = true; running = false }
            return
        }
        locked { tap = t; failed = false }
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
            CFRunLoopRun()
        }
        thread.name = "claude9.keys"; thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// On the tap's own thread. True: the app in front does not get this event.
    private static func see(_ type: CGEventType, _ e: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let t = locked({ tap }) { CGEvent.tapEnable(tap: t, enable: true) }
            return false
        }
        let ours = e.getIntegerValueField(.eventSourceUserData) == c9EventTag, code = Int(e.getIntegerValueField(.keyboardEventKeycode))
        if ours { return false }
        if type == .keyUp { return locked { held.remove(code) != nil } }
        var n = 0, u = [UniChar](repeating: 0, count: 8)
        e.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &n, unicodeString: &u)
        let f = e.flags
        let k = Key(code: code, text: String(utf16CodeUnits: u, count: n), command: f.contains(.maskCommand), control: f.contains(.maskControl),
                    option: f.contains(.maskAlternate), again: e.getIntegerValueField(.keyboardEventAutorepeat) != 0)
        let clicked = Activity.clickAge < 3
        lock.lock()
        let s = looked(k, clicked)
        // The letters after the first one follow it, until the field really has the keyboard.
        let way = catching && code != kVK_Escape ? .field : way(k, s)
        if leaves(k, s) {
            if !s.hasKeys { state.armed = false; passed(k) }
            lock.unlock()
            DispatchQueue.main.async { Island.shared.wentElsewhere() }
            return false
        }
        // (With the keyboard in Claude9's own field it is no app of the person's that gets it.)
        guard way != .pass else { let own = s.hasKeys; held.remove(code); if !own { passed(k) }; lock.unlock(); if !own { Hold.touch() }; return false }
        held.insert(code)
        if way == .hold { escAt = 0 }          // used: the next Esc is a new one
        if way == .field { caught.append(e.copy() ?? e); catching = true }
        lock.unlock()
        if way == .hold { DispatchQueue.main.async { Island.shared.holdPressed() }; return true }
        Island.takesKeys = true         // at once: not one more letter of Claude's goes out
        DispatchQueue.main.async { deliver() }
        return true
    }

    /// Main thread. The field gets the keyboard, and the keys that were pressed until then.
    private static func deliver() {
        while true {
            let l = locked { () -> [CGEvent] in let l = caught; caught = []; return l }
            if l.isEmpty { break }
            if Island.shared.takeBack(l.compactMap { NSEvent(cgEvent: $0) }) { continue }
            // The field has closed in this very moment: then they were for the app after all. (They come past here once more.)
            locked { catching = false }
            for e in l {
                e.setIntegerValueField(.eventSourceUserData, value: c9EventTag)
                e.post(tap: .cgSessionEventTap)
                if let up = e.copy() { up.type = .keyUp; up.post(tap: .cgSessionEventTap) }
            }
        }
        // The window server hears of the change a moment later: until then the next letters take the same way.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            locked { if caught.isEmpty { catching = false } }
            Island.shared.tellGate()
        }
    }

    /// Test runs: the same way for a key that nobody has pressed.
    static func test(_ code: Int, _ text: String, _ flags: NSEvent.ModifierFlags = []) -> String {
        let k = Key(code: code, text: text, command: flags.contains(.command), control: flags.contains(.control), option: flags.contains(.option))
        let s = locked { looked(k, false) }
        if leaves(k, s) { Island.shared.wentElsewhere(); return "leaves" }
        let w = way(k, s)
        switch w {
        case .pass: if !s.hasKeys { locked { passed(k) }; Hold.touch() }
        case .hold: locked { escAt = 0 }; Island.shared.holdPressed()
        case .field:
            Island.takesKeys = true
            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
                                        characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(code)) { _ = Island.shared.takeBack([e]) }
        }
        return w.rawValue
    }
}

/// A password field has the keyboard, or an app that keeps everything secret that is written in it (Terminal can). Nobody's
/// keys can be followed then, and what the person writes is nobody's business.
enum SecretField {
    /// Test runs: “front”, “other” (an app behind has it), or nothing.
    static var test = ""
    static var any: Bool { testMode ? !test.isEmpty : IsSecureEventInputEnabled() }
    /// It is in the app in front. (macOS says which program it is. When it does not, it is taken to be that one.)
    static var inFront: Bool {
        if testMode { return test == "front" }
        guard any else { return false }
        let who = (CGSessionCopyCurrentDictionary() as? [String: Any])?["kCGSSessionSecureInputPID"] as? NSNumber
        return who == nil || who?.int32Value == Engine.shared.frontPid
    }
}
