import AppKit

/// `detail`: what is the person's own (what they typed for Claude, what they were told, whom a message was for). Only the
/// connection `to` gets to see it, because it is about a step or a command of its own.
struct JEvent { let seq: Int; let at: Date; let kind: String; let text: String; var detail: String? = nil, to: Int? = nil }

/// A running record of what happens on the Mac while Claude9 is in use: app switches, window changes,
/// the person's own activity (timing only, never what they type), Claude's actions, stops and confirmations.
/// Claude reads it with the `events` tool, which can wait for the next event.
final class Journal {
    static let shared = Journal()
    private let cond = NSCondition()
    private var items: [JEvent] = []
    private var nextSeq = 1
    private let fmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f }()

    func add(_ kind: String, _ text: String, detail: String? = nil, to: Int? = nil) {
        // During an emergency stop nothing about the person or their windows is noted, so nothing can be read back later.
        if ["user", "app", "window"].contains(kind), Safety.shared.stopped { return }
        cond.lock()
        items.append(JEvent(seq: nextSeq, at: Date(), kind: kind, text: text, detail: detail, to: to))
        nextSeq += 1
        if items.count > 600 { items.removeFirst(items.count - 500) }
        cond.broadcast()
        cond.unlock()
    }

    /// The person has shut an app that goes by these names: every line that speaks of it goes, with what stood in its windows and
    /// on its buttons.
    func forget(_ names: [String]) {
        cond.lock(); items.removeAll { KeptOut.names(names, in: $0.text + " " + ($0.detail ?? "")) }; cond.unlock()
    }

    var cursor: Int { cond.lock(); defer { cond.unlock() }; return nextSeq - 1 }

    private func sinceLocked(_ c: Int, _ kinds: Set<String>?) -> [JEvent] {
        items.filter { $0.seq > c && (kinds == nil || kinds!.contains($0.kind)) }
    }

    /// Events newer than `c`, and the number of the newest event that existed when they were read. The two are
    /// taken together: an event of another kind that arrives a moment later is then not skipped by a caller
    /// that continues from `last`.
    func since(_ c: Int, kinds: Set<String>? = nil) -> (events: [JEvent], last: Int) {
        cond.lock(); defer { cond.unlock() }
        return (sinceLocked(c, kinds), nextSeq - 1)
    }

    /// Waits until an event newer than `c` exists, the time runs out, or the caller cancels.
    func wait(after c: Int, kinds: Set<String>?, timeoutMs: Double, cancelled: () -> Bool) -> (events: [JEvent], last: Int) {
        let deadline = Date().addingTimeInterval(timeoutMs / 1000)
        cond.lock(); defer { cond.unlock() }
        while true {
            let r = sinceLocked(c, kinds)
            if !r.isEmpty || Date() >= deadline || cancelled() { return (r, nextSeq - 1) }
            cond.wait(until: min(deadline, Date().addingTimeInterval(0.2)))
        }
    }

    /// Wakes every waiter (used on emergency stop).
    func wake() { cond.lock(); cond.broadcast(); cond.unlock() }

    func line(_ e: JEvent) -> String { "\(e.seq) \(fmt.string(from: e.at)) \(e.kind): \(e.text)" }
    func fullLine(_ e: JEvent) -> String { line(e) + (e.detail.map { ": " + $0 } ?? "") }
}

/// When the person last used the keyboard or pointer. Reads only the system's "seconds since the last event"
/// counters: no event tap, no key contents, no permission needed. Real pointer and key events that Claude9 itself
/// makes move the same counters, so it notes each of them (`own`) and leaves them out here.
final class Activity {
    static let shared = Activity()
    private var active = false

    private static let lock = NSLock()
    private static var ownAt: [UInt32: UInt64] = [:], personAt: [UInt32: UInt64] = [:]
    private static var handedOver: UInt64 = 0

    /// Seconds since the person's own last event of this kind.
    private static func age(_ t: CGEventType) -> Double {
        let raw = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: t), now = nowNs()
        lock.lock(); defer { lock.unlock() }
        let ago = UInt64(min(max(raw, 0), 1e8) * 1e9), at = now > ago ? now - ago : 0
        if let own = ownAt[t.rawValue], at <= own + 25_000_000 {
            guard let p = personAt[t.rawValue] else { return max(raw, 60) }
            return Double(now - min(p, now)) / 1e9
        }
        personAt[t.rawValue] = at
        return raw
    }
    /// Claude9 is about to make a real event of this kind.
    static func own(_ t: CGEventType) {
        _ = age(t)              // keeps what the person did just before
        lock.lock(); ownAt[t.rawValue] = nowNs(); lock.unlock()
    }
    /// The person has just given Claude a command: what they did up to now (the Return that sent it) is not "being busy".
    /// (With the moment in which that key comes up again.)
    static func handOver() { lock.lock(); handedOver = nowNs() + 160_000_000; lock.unlock() }
    /// Seconds since they last sent a command (a very long time when they have not).
    static var sinceHandOver: Double { lock.lock(); let h = handedOver; lock.unlock(); let now = nowNs(); return h == 0 ? 1e9 : h >= now ? 0 : Double(now - h) / 1e9 }
    /// Seconds since the person last did something, not counting what came before they handed over.
    static var takenAge: Double {
        let a = min(pressAge, age(.scrollWheel), Hands.pointerTaken ? pointerAge : 1e6)
        lock.lock(); let h = handedOver; lock.unlock()
        let now = nowNs()
        if h > now { return 1e6 }
        return h != 0 && a >= Double(now - h) / 1e9 ? 1e6 : a
    }

    static var keyAge: Double { age(.keyDown) }
    /// Seconds since the person last pressed a mouse button.
    static var clickAge: Double { min(age(.leftMouseDown), age(.rightMouseDown), age(.otherMouseDown)) }
    /// The person has just turned to something else: clicked, or switched with ⌘Tab, Spotlight and the like. What came
    /// before they handed over does not count.
    static var wentAway: Bool {
        let switched = CGEventSource.flagsState(.hidSystemState).contains(.maskCommand) ? 0 : age(.flagsChanged)
        return min(clickAge, switched) < min(0.7, sinceHandOver)
    }
    static var pointerAge: Double {
        min(min(age(.mouseMoved), age(.leftMouseDown), age(.rightMouseDown), age(.scrollWheel), age(.leftMouseDragged)),
            min(age(.leftMouseUp), age(.rightMouseUp), age(.rightMouseDragged), age(.otherMouseDown), age(.otherMouseUp), age(.otherMouseDragged)))
    }
    /// The person is holding a mouse button, moving or not: they are in the middle of a drag.
    static var buttonHeld: Bool { [CGMouseButton.left, .right, .center].contains { CGEventSource.buttonState(.hidSystemState, button: $0) } }
    static var anyAge: Double { min(keyAge, pointerAge) }
    /// Since a key or a button was last pressed or let go, on real hardware.
    static var pressAge: Double {
        min(age(.leftMouseDown), age(.leftMouseUp), age(.rightMouseDown), age(.rightMouseUp), age(.keyDown), age(.keyUp))
    }

    /// Called twice a second while Claude9 is in use.
    func tick(front: pid_t) {
        let k = Activity.keyAge, p = Activity.pointerAge
        let any = min(k, p)
        if !active && any < 1.0 {
            // What the person does in an app that they keep Claude9 out of is not noted. (Writing to Claude9 over it is something else.)
            if !(k < p && Island.takesKeys), KeptOut.has(pid: front) { return }
            active = true
            let place = k < p && Island.takesKeys ? " in Claude9’s command field" : front == 0 ? "" : " in \(appName(front))"     // (0: the person has paused the watching)
            Journal.shared.add("user", "the user is \(k < p ? "typing" : "using the pointer")\(place)")
        } else if active && any > 4 {
            active = false
            Journal.shared.add("user", "the user has been idle for \(Int(any)) s")
        }
    }

    static func waitIdle(quietMs: Double, maxMs: Double) -> Bool {
        let t0 = nowNs()
        while buttonHeld || anyAge * 1000 < quietMs {
            if msSince(t0) > maxMs { return false }
            usleep(20_000)
        }
        return true
    }

    static func waitKeyboardIdle(quietMs: Double, maxMs: Double) -> Bool {
        let t0 = nowNs()
        while keyAge * 1000 < quietMs {
            if msSince(t0) > maxMs { return false }
            usleep(20_000)
        }
        return true
    }

    static var summary: String {
        let k = keyAge, p = pointerAge
        if min(k, p) > 3 { return "idle for \(Int(min(k, p))) s" }
        return k < p ? String(format: "typing (last key %.1f s ago)", k) : String(format: "using the pointer (%.1f s ago)", p)
    }
}
