import AppKit

// Joins the trail to the app. It has no timer and asks no app for anything: it takes the list of a window that the engine
// has just read for itself, and the half-second beat that the engine has anyway. (WIRING below says where it is called.)
//
// WIRING
//   Engine.rebuild       last line before `return snap`:             if scope == "window" { TrailFeed.seen(snap) }
//   Engine.warmTick      last line:                                  TrailFeed.beat(idle: idle, front: front)
//   Engine.start         in didActivate, after `self.lock.unlock()`: TrailFeed.front(app.processIdentifier, byAgent: byAgent)
//   App, on quitting:                                                Trail.shared.flush()

extension Trail {
    /// The person's own trail. A test never comes near it: it gets one that is kept in memory only.
    static let shared = Trail(folder: testMode ? nil : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude9/Trail.noindex"), calendar: .autoupdatingCurrent, hidden: KeptOut.has)
}

enum TrailFeed {
    /// Ask a document's window once, when its title has changed, which file it shows (one question, AXDocument). That is more
    /// than the engine reads by itself, so it is off: without it a document is known by its name and app, not by its path.
    static var asksForFile = false

    private static let lock = NSLock()
    private static var last: (pid: pid_t, hash: Int, title: String, page: String, file: String)?
    private static var titleAt: UInt64 = 0, lookedAt: UInt64 = 0, beatAt: UInt64 = 0
    private static var shut = true, hold = false, gone = false, keys = 0
    private static func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }

    private static var may: Bool { Engine.shared.alwaysWatch && !Safety.shared.stopped && !ScreenLock.blocked }
    /// Nothing of what is in front is noted, and nothing of it is remembered here either.
    private static func close(_ s: Trail.Scene = Trail.Scene(closed: true)) {
        if locked({ let was = shut && s.bundle.isEmpty; shut = true; last = nil; return was }) { return }
        Trail.shared.scene(s)
    }

    /// Another app has come to the front. Main thread. Its window follows with `seen`; an app that is never read (passwords)
    /// has no window here, so the one before has to end now.
    static func front(_ pid: pid_t, byAgent: Bool) {
        locked { hold = byAgent }
        guard may, !byAgent else { return close() }
        switch cachedPolicy(pid) { case .blocked, .readOnly: return close(); default: break }
        locked { shut = false; last = nil }
        Trail.shared.scene(Trail.Scene(app: appName(pid), bundle: bundleId(pid)))
    }

    /// The person keeps Claude9 out of the app in front: what was going on there ends here.
    static func rulesChanged() { if KeptOut.has(bundleId(Engine.shared.frontPid)) { close() } }

    /// The engine has read a window. Any thread; a window that is as it was costs one comparison.
    static func seen(_ s: Snapshot, bundle: String? = nil) {
        guard !s.failed, !s.incomplete, s.pid == Engine.shared.frontPid else { return }
        let now = nowNs()
        guard may else { return close() }
        let same: Bool? = locked {
            if hold { return nil }
            guard let l = last, l.pid == s.pid, l.title == s.window else { return false }
            // Typing changes the list every second. The same title is looked through again after three seconds.
            return l.hash == s.hash || now - lookedAt < 3_000_000_000 ? nil : true
        }
        guard let same else { return }
        switch cachedPolicy(s.pid) { case .blocked, .readOnly: return close(); default: break }
        let b = bundle ?? bundleId(s.pid), i = Ideas.scene(of: s, bundle: b)          // gone through once for the suggestions and for this
        locked { lookedAt = now }
        var out = Trail.Scene(app: s.app, bundle: b, title: s.window, place: i.place)
        if s.withheld || i.closed { out.page = i.site + i.path; out.closed = true; return close(out) }
        let old = locked { last }
        if !same, old.map({ $0.pid != s.pid || bare($0.title) != bare(s.window) }) ?? true { locked { titleAt = now } }
        if !i.site.isEmpty {
            // The address as it stands in its field, for small and capital letters matter in it.
            out.page = s.nodes.filter { textRoles.contains($0.role) && TrailClean.address($0.fullValue)?.host == i.site }.min { $0.frame.minY < $1.frame.minY }?.fullValue
                ?? i.site + (i.path.count > 1 ? i.path.prefix { !"?#;".contains($0) } + "?…" : "")          // only known in small letters: not an address to open
        }
        // An address that changes while the page keeps its name may be one that is just being typed. It counts only right after
        // the title has changed.
        if let o = old, o.pid == s.pid, bare(o.title) == bare(s.window), o.page != out.page, now - locked({ titleAt }) > 3_000_000_000 { out.page = o.page }
        if same { out.file = old?.file ?? "" }
        else if asksForFile, i.site.isEmpty, !isBrowser(s.pid), let w = s.windowElement, let f = axString(w, "AXDocument"), f.hasPrefix("file://") { out.file = f }
        let new = locked { () -> Bool in
            let n = shut || last.map { $0.pid != s.pid || $0.title != out.title || $0.page != out.page || $0.file != out.file } ?? true
            last = (s.pid, s.hash, out.title, out.page, out.file); shut = false
            return n
        }
        if new { Trail.shared.scene(out) }
    }
    private static func bare(_ t: String) -> String { t.filter { !$0.isNumber && !"()[]•● ".contains($0) } }

    /// Twice a second, from the engine's own beat, with what it knows already.
    static func beat(idle: Double, front: pid_t, keyAge: @autoclosure () -> Double = Activity.keyAge) {
        guard may else {
            close()
            if locked({ let g = gone; gone = true; return g }) == false { Trail.shared.away() }
            return
        }
        let now = nowNs()
        // A film or a call goes on without a key; the trail knows which it is.
        if idle >= 180 { if locked({ let g = gone; gone = true; return g }) == false { Trail.shared.idle() }; return }
        guard idle < 5, locked({ now - beatAt >= 5_000_000_000 }) else { return }
        // Claude has put this app in front. It is the person's as soon as they do something in it themselves.
        let mine = locked { () -> Bool in beatAt = now; if hold, idle < 1, !AgentHub.shared.running { hold = false; return true }; return false }
        // Watching may have been paused, or the screen locked, and nothing has changed in the window since.
        if mine || locked({ shut && !hold }) { if let s = Engine.shared.latest(front), Double(now - s.builtAt) < 20e9 { seen(s) } }
        // Keys in three beats in a row are writing; one is a shortcut or the space bar.
        let typing = keyAge() < 5 && !Island.takesKeys
        let wrote = locked { () -> Bool in keys = typing ? keys + 1 : 0; gone = false; return keys >= 3 }
        Trail.shared.input(wrote: wrote)
    }
}
