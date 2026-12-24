import Foundation

/// Takes the steps out of a `do` call while Claude is still writing it, byte by byte. A step comes out as soon as its
/// closing brace is there.
struct StepScanner {
    private var depth = 0, inString = false, escaped = false, inSteps = false
    private var word: [UInt8] = [], name: [UInt8] = [], item: [UInt8] = []

    mutating func feed(_ s: String) -> [[String: Any]] {
        var out: [[String: Any]] = []
        for b in s.utf8 {
            if inSteps, depth >= 3 { item.append(b) }
            if inString {
                if escaped { escaped = false } else if b == 0x5C { escaped = true } else if b == 0x22 { inString = false; continue }
                if depth == 1 { word.append(b) }
                continue
            }
            switch b {
            case 0x22: inString = true; if depth == 1 { word = [] }
            case 0x3A: if depth == 1 { name = word }                                    // :
            case 0x7B, 0x5B:                                                            // { [
                depth += 1
                if depth == 2 { inSteps = b == 0x5B && name == Array("steps".utf8) }
                if inSteps, depth == 3 { item = [b] }
            case 0x7D, 0x5D:                                                            // } ]
                if inSteps, depth == 3, let o = try? JSONSerialization.jsonObject(with: Data(item)) as? [String: Any] { out.append(o) }
                depth -= 1
                if depth <= 1 { inSteps = false }
            default: break
            }
        }
        return out
    }
}

/// One `do` call being carried out. Claude writes a call step by step, and each step is done as soon as it is written. The
/// call itself arrives a second or more later: it finds the first steps done and goes on from there.
final class Round {
    private let cond = NSCondition()
    private var steps: [[String: Any]] = [], complete = false, dead = false
    let id: String
    private(set) var ahead = false              // it began before the call was there
    private(set) var began: UInt64 = 0

    // What came of it. Written by the thread that does the steps; read when that is done.
    var problem: String?, notes: [String] = [], told: [String] = [], image: String?
    var still = false, touched = false, over = false, took = 0.0
    /// How many steps are done.
    var count: Int { get { cond.lock(); defer { cond.unlock() }; return finished } set { cond.lock(); finished = newValue; cond.unlock() } }
    private var finished = 0
    var handed: (what: String, text: String)?   // it is the person's turn: what they do, and what Claude is told about it
    var little = false                          // the last click has changed something small in the picture, and nothing that can be read
    var pages: [String] = [], readLast = false  // what it has read of pages as a whole; the last step was such a reading
    var say = ""                                // the closing sentence, when it was written into a card

    init(_ id: String = "", _ all: [[String: Any]]? = nil) { self.id = id; if let all { steps = all; complete = true } }

    var total: Int { cond.lock(); defer { cond.unlock() }; return steps.count }
    var abandoned: Bool { cond.lock(); defer { cond.unlock() }; return dead }
    func begin(ahead: Bool) { self.ahead = ahead; began = nowNs() }
    func add(_ s: [String: Any]) { cond.lock(); if !complete { steps.append(s) }; cond.broadcast(); cond.unlock() }
    /// Everything has been written. `all`: the call has come, and this is what it says.
    func whole(_ all: [[String: Any]]? = nil) {
        cond.lock()
        if let all, all.count > steps.count { steps += all[steps.count...] }
        complete = true; cond.broadcast(); cond.unlock()
    }
    /// The call will not come: the turn has ended.
    func abandon() { cond.lock(); dead = true; complete = true; cond.broadcast(); cond.unlock() }
    /// Whether nothing comes after step `i`. nil: not known yet.
    func isLast(_ i: Int) -> Bool? { cond.lock(); defer { cond.unlock() }; return steps.count > i + 1 ? false : complete ? true : nil }
    /// Step `i`, waited for while it is being written. nil: there is none. `stop` is asked without the lock: it may look at this round itself.
    func next(_ i: Int, _ stop: () -> Bool) -> [String: Any]? {
        let t0 = nowNs()
        while true {
            cond.lock()
            if i >= steps.count, !complete { cond.wait(until: Date().addingTimeInterval(0.05)) }
            let there = i < steps.count, end = complete || dead
            let s = there && !dead ? steps[i] : nil
            cond.unlock()
            if there || end { return s }
            if stop() || msSince(t0) > 45_000 { return nil }
        }
    }

    // MARK: the rounds that have begun and whose call is still to come

    private static let lock = NSLock()
    private static var open: [String: Round] = [:], scan: (id: String, StepScanner)?
    /// Claude has begun to write a `do` call (all of these come from the thread that reads Claude's output).
    static func opened(_ id: String) { lock.lock(); scan = id.isEmpty ? nil : (id, StepScanner()); lock.unlock() }
    /// More of it.
    static func written(_ json: String) {
        lock.lock()
        guard var s = scan else { lock.unlock(); return }
        let new = s.1.feed(json); scan = s
        lock.unlock()
        for step in new { found(step, s.id) }
    }
    private static func found(_ step: [String: Any], _ id: String) {
        lock.lock()
        if let r = open[id] { lock.unlock(); r.add(step); return }
        lock.unlock()
        // The person has just typed something else, or everything is stopped: nothing new is begun.
        guard let c = Conns.agent, !c.closed, !AgentHub.shared.interrupted, !Safety.shared.stopped else { lock.lock(); scan = nil; lock.unlock(); return }
        let r = Round(id)
        r.add(step); r.begin(ahead: true)
        lock.lock(); open[id] = r; lock.unlock()
        c.enqueue { c.during { Caller.with(c) { Steps.carryOut(r, Ctx(conn: c, cancelled: { r.abandoned || c.closed || AgentHub.shared.interrupted })) } } }
    }
    /// Claude has written the last of it.
    static func closed() { lock.lock(); let r = scan.flatMap { open[$0.id] }; scan = nil; lock.unlock(); r?.whole() }
    /// The turn is over: what has no call by now gets none.
    static func ended() { lock.lock(); let all = open; open = [:]; scan = nil; lock.unlock(); all.values.forEach { $0.abandon() }; CardDraft.ended() }
    /// Whether the first `n` steps of the call that is being written are done.
    static func through(_ id: String, _ n: Int) -> Bool { if n == 0 { return true }; lock.lock(); let r = open[id]; lock.unlock(); return (r?.count ?? 0) >= n }
    /// The call has come (it may still have to wait its turn).
    static func arrived(_ id: String, _ steps: [[String: Any]]?) { lock.lock(); let r = open[id]; lock.unlock(); r?.whole(steps) }
    static func take(_ id: String) -> Round? { lock.lock(); defer { lock.unlock() }; return id.isEmpty ? nil : open.removeValue(forKey: id) }
}
