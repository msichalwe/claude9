import AppKit
import CoreAudio

/// Commands that need no Claude. What the words mean is read while they are typed (`Instant`); Return carries them out
/// at once, with the same steps and by the same rules as Claude's own. Whatever it is not sure of is for Claude, and so
/// is a command that it could not carry out.
final class Local {
    static let shared = Local()
    /// Tests hand their commands to a stand-in for Claude, unless they are about this. (“own”: only what is said about
    /// Claude9 itself, or about a step that is the person's, is taken here. Nothing of that does anything on the Mac.)
    private static let test = testMode ? testSwitch("CLAUDE9_LOCAL") ?? "" : "1"
    static let off = test != "1" && test != "own"
    private static let ownOnly = test == "own"

    /// What Return will do, for the command field.
    struct Hint { let title: String, symbol: String, sure: Bool, target: CGRect? }
    /// Something Claude9 itself does, rather than a step in an app. `log`: what the activity log says when a name stands in the title.
    struct Own { let title: String, symbol: String; var log: String? = nil; let run: () -> Void
        var quiet: String { log ?? Quiet.title(title) }
    }

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "claude9.local", qos: .userInteractive)
    private let conn: Conn = { let c = Conn(fd: -1, id: -1); _ = c.greet(role: "agent", aside: false); return c }()
    private var recent: [String] = []                   // what was typed, newest first
    private var apps: [(name: String, bundle: String, running: Bool)] = [], bundles: [URL: String] = [:]
    private var selected = "", selectedIn: pid_t = 0
    private var controls: (of: Snapshot, list: [InstantControl])?
    private var turn = 0, left = 0                      // `turn` goes up when what is running has to end; `left`: runs not done yet

    private func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }

    /// A command is being carried out here.
    var running: Bool { locked { left > 0 } }
    /// Ends what is going on. False when there was nothing.
    @discardableResult
    func stop() -> Bool { locked { turn += 1; return left > 0 } }
    /// Waits until the commands typed before have been carried out, so that Claude finds the screen they leave behind.
    func finish() { queue.sync {} }

    // MARK: what it knows

    /// At the start of Claude9. Any thread.
    func prepare() { DispatchQueue.global(qos: .utility).async { Instant.prepare(); self.lookAround() } }
    /// The command field opens: what is selected, and which apps there are, is looked up now and not while someone types.
    func opened() { DispatchQueue.global(qos: .userInitiated).async { Engine.shared.wake(Engine.shared.frontPid); self.lookAround() } }

    private func lookAround() {
        guard !Local.off else { return }
        let ws = NSWorkspace.shared, on = Set(ws.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.bundleIdentifier))
        var known = locked { bundles }, list: [(name: String, bundle: String, running: Bool)] = []
        for a in MacApps.installed() {
            let id = known[a.url] ?? Bundle(url: a.url)?.bundleIdentifier ?? ""
            known[a.url] = id
            if case .blocked = handling(bundle: id, name: a.name) { continue }
            list.append((a.name, id, on.contains(id)))
        }
        // An app the person keeps Claude9 out of is known by its name on their list as well: no web page and no other app is taken for it.
        for a in KeptOut.list where !list.contains(where: { $0.bundle == a.id && MacArgs.key($0.name) == MacArgs.key(a.name) }) {
            if case .blocked = handling(bundle: a.id, name: a.name) { continue }
            list.append((KeptOut.bare(a.name), a.id, on.contains(a.id)))
        }
        _ = MacApps.named()         // for “keep out of …”, which is looked for at every key
        let pid = Engine.shared.frontPid
        var text = ""
        if pid != 0, readable(pid), case .element(let e, let i) = focusOf(pid), !i.secure { text = axString(e, "AXSelectedText") ?? "" }
        locked { bundles = known; apps = list; selected = String(text.prefix(4000)); selectedIn = pid }
    }

    private func readable(_ pid: pid_t) -> Bool {
        if Safety.shared.stopped || ScreenLock.blocked { return false }
        if case .blocked = cachedPolicy(pid) { return false }
        return true
    }

    /// From what Claude9 holds already: nothing is read while someone types.
    private func context() -> InstantContext {
        let pid = Engine.shared.frontPid, open = pid != 0 && readable(pid), s = open ? Engine.shared.latest(pid) : nil
        lock.lock(); defer { lock.unlock() }
        if let s, controls?.of !== s {
            controls = (s, s.nodes.filter { $0.enabled && !$0.label.isEmpty }.map { InstantControl(id: $0.id, role: $0.role, label: $0.label, frame: $0.frame) })
        }
        return InstantContext(frontApp: open ? appName(pid) : "", frontBundle: open ? NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "" : "",
                              window: s?.window ?? "", controls: s == nil ? [] : controls?.list ?? [], apps: apps, recent: recent,
                              selected: open && selectedIn == pid ? selected : "", now: Date())
    }

    private func phrase(_ t: String) -> Phrases.Found? { Phrases.find(t, apps: locked { apps }.map(\.name)) }

    // MARK: while it is typed (main thread)

    func hint(_ text: String) -> Hint? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !Local.off, !t.isEmpty, !t.hasPrefix("/"), !Safety.shared.stopped else { return nil }
        if let o = own(t) { return Hint(title: o.title, symbol: o.symbol, sure: true, target: nil) }
        if Local.ownOnly { return nil }
        if let p = phrase(t) { return Hint(title: p.title, symbol: p.symbol, sure: AgentHub.shared.free, target: nil) }
        guard let g = Instant.guesses(t, context()).first else { return idle(t).map { Hint(title: $0.title, symbol: $0.symbol, sure: true, target: nil) } }
        return Hint(title: g.title, symbol: g.symbol, sure: g.sure >= Instant.enough && AgentHub.shared.free, target: g.target?.frame)
    }

    /// For tests.
    func explain(_ text: String) -> String {
        if let o = own(text) { return "Claude9: \(o.title)" }
        if let p = phrase(text) { return "the Mac: \(p.title) | \(p.action) \(p.with.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: " "))" }
        let l = Instant.guesses(text, context())
        return l.isEmpty ? "for Claude" : l.map { g in
            "\(g.title) | \(String(format: "%.2f", g.sure)) | " + (g.answer ?? g.steps.map { "\($0.tool) \($0.args.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))" }.joined(separator: "; "))
        }.joined(separator: "\n")
    }

    // MARK: Return

    /// Does the command itself when it is one of these. False: it is for Claude. `anyway`: the person has chosen the
    /// guess that was shown (Tab), so it need not be sure.
    func take(_ text: String, anyway: Bool = false, sure: Bool = true) -> Bool {
        if Local.off { return false }
        let c = context()
        locked { recent.removeAll { $0 == text }; recent.insert(text, at: 0); if recent.count > 40 { recent.removeLast() } }
        if let o = own(text, sure: sure) {
            audit("a typed command was done by Claude9 itself: \(clean(o.quiet, 60))")
            Journal.shared.add("agent", "without Claude: \(clean(o.quiet, 60))")
            o.run()
            return true
        }
        if Local.ownOnly { return false }
        if anyway || AgentHub.shared.free, let p = phrase(text) {
            start(p.title, [["mac": p.action, "with": p.with]], text, sure)
            return true
        }
        guard anyway || AgentHub.shared.free else { return false }
        guard let g = Instant.guesses(text, c).first else { if let o = idle(text) { o.run(); return true }; return false }
        guard anyway || g.sure >= Instant.enough else { return false }
        if let a = g.answer {
            Journal.shared.add("agent", "without Claude: answered", detail: clean(a, 200))
            Bar.shared.append(a, .agent); Bar.shared.setRunning(false, "")
            AgentHub.shared.did(text, a)
            return true
        }
        guard let steps = Local.steps(g) else { return false }
        start(g.title, steps, text, sure)
        return true
    }

    /// “Stop”, and nothing is going on: Claude need not be asked what to do with that.
    private func idle(_ text: String) -> Own? {
        let w = Local.words(text), core = w.filter { !Local.polite.contains($0) }.joined(separator: " ")
        guard AgentHub.shared.free, Local.ending.contains(core) || Local.ending.contains(w.joined(separator: " ")) else { return nil }
        return Own(title: "Nothing is running", symbol: "checkmark.circle") { Bar.shared.nod("Nothing is running") }
    }

    private func start(_ title: String, _ steps: [[String: Any]], _ typed: String, _ sure: Bool) {
        let mine = locked { () -> Int in left += 1; return turn }
        let may = Permit()
        may.task(typed, sure: sure, plain: true)
        Bar.shared.setRunning(true, title)
        queue.async {
            let t0 = nowNs(), over = { self.locked { self.turn != mine } }
            let c = Ctx(conn: self.conn, cancelled: over)
            self.conn.select(nil, "")
            if let s = Engine.shared.latest(Engine.shared.frontPid) { self.conn.didShow(s) }        // the ids in the steps come from this list
            let r = over() ? ToolResult(text: "cancelled", isError: true) : Caller.with(self.conn, may) { Steps.call("do", ["steps": steps, "quick": true], c) }
            self.locked { self.left -= 1 }
            let ms = Int(msSince(t0))
            audit("a typed command was \(r.isError ? "tried" : "done") without Claude in \(ms) ms")
            Journal.shared.add("agent", "without Claude: \(r.isError ? "did not work" : "done"), \(ms) ms", detail: clean(title, 60))
            if !r.isError {
                AgentHub.shared.did(typed, title)
                // What a Mac action answers is worth reading; that a click was a click is not.
                if let said = r.said, !said.isEmpty { Bar.shared.append(said, .agent); Bar.shared.setRunning(false, "") } else { Bar.shared.nod(title) }
            } else if Safety.shared.stopped || over() {
                Bar.shared.append("Stopped.", .note); Bar.shared.setRunning(false, "")
            } else if r.text.contains("did not approve") {
                Bar.shared.append("All right, not done.", .agent); Bar.shared.setRunning(false, "")
                AgentHub.shared.did(typed, "The user was asked and said no.")
            } else {
                AgentHub.shared.hand(typed, why: "Claude9 tried this by itself first (\(title)), and it did not work: \(clean(r.text, 500))", sure: sure)
            }
        }
    }

    /// Something everyday that a plan is to do at its time, such as opening an app or showing a widget: Claude is not needed.
    struct Able {
        enum End { case done(String), stopped, failed(String) }
        /// It is to be seen in front: the person is told a moment before.
        let shows: Bool
        let run: (Permit.State?, @escaping (End) -> Void) -> Void
    }
    /// nil: that is for Claude. Any thread. What happens to be in front when it comes plays no part.
    func able(_ task: String) -> Able? {
        guard !Local.off, !Local.ownOnly, task.count < 120, !task.contains("\n") else { return nil }
        if let p = phrase(task) { return able(p.title, [["mac": p.action, "with": p.with]], task) }
        if let o = widget(Local.words(task)) { return Able(shows: false) { _, then in o.run(); then(.done("")) } }
        let c = InstantContext(frontApp: "", frontBundle: "", window: "", controls: [], apps: locked { apps }, recent: [], selected: "", now: Date())
        guard let g = Instant.guesses(task, c).first, g.sure >= Instant.enough, g.answer == nil, let l = Local.steps(g), !l.contains(where: { $0["click"] != nil || $0["into"] != nil }) else { return nil }
        return able(g.title, l, task)
    }
    private func able(_ title: String, _ steps: [[String: Any]], _ task: String) -> Able {
        Able(shows: steps.contains(where: Stage.needs)) { permit, then in
            let mine = self.locked { () -> Int in self.left += 1; return self.turn }
            let may = Permit()
            if let permit { may.restore(permit) }
            Bar.shared.setRunning(true, title)
            self.queue.async {
                let over = { self.locked { self.turn != mine } }, c = Ctx(conn: self.conn, cancelled: over)
                self.conn.select(nil, "")
                if let s = Engine.shared.latest(Engine.shared.frontPid) { self.conn.didShow(s) }
                let r = over() ? ToolResult(text: "cancelled", isError: true) : Caller.with(self.conn, may) { Steps.call("do", ["steps": steps, "quick": true], c) }
                self.locked { self.left -= 1 }
                Journal.shared.add("agent", "planned, without Claude: \(r.isError ? "did not work" : "done")", detail: clean(title, 60))
                if !r.isError {
                    if let said = r.said, !said.isEmpty { Bar.shared.append(said, .agent); Bar.shared.setRunning(false, "") } else { Bar.shared.nod(title) }
                    AgentHub.shared.did("(plan) " + task, title)
                    then(.done(r.said ?? ""))
                } else if Safety.shared.stopped || over() || r.text.contains("did not approve") {
                    Bar.shared.append("Stopped.", .note); Bar.shared.setRunning(false, "")
                    then(.stopped)
                } else { then(.failed(r.text)) }
            }
        }
    }

    /// The steps of a guess, the way `do` takes them.
    private static func steps(_ g: Guess) -> [[String: Any]]? {
        var out: [[String: Any]] = []
        for (tool, a) in g.steps {
            let app = a["app"] as? String
            switch tool {
            case "open_app": out.append(["open": a["name"] ?? ""])
            case "url":
                if let app { out.append(["open": app]) }
                out.append(["open": a["url"] ?? ""])
            case "key":
                let keys = a["keys"] as? String ?? ""
                // Quitting or hiding an app does not bring it to the front first.
                if let app, let how = ["cmd+q": "quit", "cmd+h": "hide"][keys] { out.append(["mac": how, "with": ["app": app]]); continue }
                // One that they keep Claude9 out of gets no keys. It is still hidden, quit and put away for them.
                let front = Engine.shared.frontPid
                if app == nil, KeptOut.has(pid: front) {
                    if let how = ["cmd+q": "quit", "cmd+h": "hide"][keys] { out.append(["mac": how, "with": ["app": appName(front)]]); continue }
                    if keys == "cmd+m" { out.append(["mac": "place", "with": ["to": "minimise"]]); continue }
                }
                if let app { out.append(["open": app]) }
                out.append(["key": keys, "times": a["repeat"] ?? 1])
            case "type":
                var s: [String: Any] = ["type": a["text"] ?? "", "enter": flag(a["enter"]), "replace": flag(a["replace"])]
                if let to = a["id"] ?? a["label"] { s["into"] = to }
                if let app { out.append(["open": app]) }
                out.append(s)
            case "click": out.append(["click": a["id"] ?? "", "double": int(a["count"]) == 2, "right": a["button"] as? String == "right"])
            case "scroll":
                if let app { out.append(["open": app]) }
                var s: [String: Any] = ["scroll": a["direction"] ?? "down"]
                if let n = a["amount"] { s["lines"] = n } else { s["pages"] = a["pages"] ?? 1 }
                out.append(s)
            case "wait": out.append(["wait": num(a["timeout_ms"]) ?? 300])
            case "timer": out.append(["mac": "timer", "with": (a["label"].map { ["title": $0] } ?? [:]).merging(["seconds": a["seconds"] ?? 60]) { $1 }])
            case "media":
                switch a["action"] as? String {
                case "next": out.append(["mac": "media keys", "with": ["press": "next"]])
                case "previous": out.append(["mac": "media keys", "with": ["press": "previous"]])
                case "volume_up": out.append(["mac": "volume", "with": ["by": 10]])
                case "volume_down": out.append(["mac": "volume", "with": ["by": -10]])
                case "mute": out.append(["mac": "volume", "with": ["mute": !MacSound.muted()]])
                case "playpause":
                    // The key only switches over: when nothing is to be heard, "pause" would start something.
                    if g.title == "Pause", !sounding { return nil }
                    out.append(["mac": "media keys", "with": ["press": "toggle"]])
                default: return nil
                }
            default: return nil
            }
        }
        return out.isEmpty ? nil : out
    }

    /// Whether anything is using the speakers right now. Needs no permission. When it cannot be known: yes.
    private static var sounding: Bool {
        var dev = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &dev) == noErr else { return true }
        var on: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        a.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        return AudioObjectGetPropertyData(dev, &a, 0, nil, &size, &on) != noErr || on != 0
    }

    // MARK: what Claude9 itself does

    static func words(_ s: String) -> [String] {
        s.lowercased().replacingOccurrences(of: "’", with: "'").split { !($0.isLetter || $0.isNumber || $0 == "'") }.map(String.init)
    }
    private static let polite: Set<String> = ["please", "pls", "hey", "nine", "claude", "claude9", "ok", "okay", "now", "the", "my", "your", "a", "up"]
    static let ending: Set<String> = ["stop", "cancel", "stop it", "stop that", "cancel that", "cancel it", "abort", "never mind", "nevermind", "forget it", "halt", "enough", "leave it"]

    /// `sure`: false when it was said, and perhaps not by the person. (A plan made of it may then send or delete nothing by itself.)
    private func own(_ text: String, sure: Bool = true) -> Own? {
        let w = Local.words(text), t = w.joined(separator: " "), core = w.filter { !Local.polite.contains($0) }.joined(separator: " ")
        guard !w.isEmpty else { return nil }
        if let o = Lookout.own(text, sure: sure) { return o }
        if let o = Rounds.own(text, sure: sure) { return o }             // “anything for me?”
        if AgentHub.shared.running || running, Local.ending.contains(t) || Local.ending.contains(core) {
            // “Stop” can be taken up again with “continue”. “Never mind” cannot: it is not wanted any more.
            let drop = Unfinished.noWords.contains(t) || Unfinished.noWords.contains(core)
            return Own(title: "Stop what is going on", symbol: "stop.circle") { if drop { Unfinished.shared.forgetRunning() }; AgentHub.shared.stopAll(reason: "the user typed “\(core)”") }
        }
        // Of two that wait for a word, “leave it” and “go ahead” are for the one that came up last.
        let newer = Offers.came(after: Unfinished.shared.all.filter { !$0.going && $0.kind != .later }.map(\.since).max())
        if let o = (newer ? Offers.own(text, sure: sure) : nil) ?? Unfinished.shared.own(core, text, sure: sure) ?? Offers.own(text, sure: sure) ?? AtWork.own(text) ?? PlanDesk.own(text, sure: sure) ?? Runner.own(text, sure: sure) { return o }
        switch core {
        case "new conversation", "start over", "fresh start", "start new conversation": return Own(title: "Start a new conversation", symbol: "plus.bubble") { AgentHub.shared.newConversation() }
        case "workspace", "open workspace", "show workspace", "show me workspace", "go to workspace":
            return Own(title: "Open the workspace", symbol: "macwindow") { DispatchQueue.main.async { Workspace.shared.show(); Bar.shared.nod("The workspace is open") } }
        case "close workspace", "hide workspace":
            return Own(title: "Close the workspace", symbol: "macwindow") { DispatchQueue.main.async { Workspace.shared.hide(); Bar.shared.nod("The workspace is closed") } }
        default: break
        }
        if let o = Senses.own(core) ?? Parts.own(text, w, sure: sure, harmless: Local.ownOnly) ?? (Local.ownOnly ? nil : widget(w)) { return o }
        // What they did, or had open: only when nothing else knows these words (“what do I have on today” is about the calendar).
        if let o = TrailDesk.own(text, sure: sure), phrase(text) == nil { return o }
        if Local.ownOnly { return nil }
        // "who is Cole Palmer": the card is there at once. A name from the person's own life is for Claude, and so is one
        // that Wikipedia does not have.
        guard let t = Answers.topic(in: text), let i = Answers.items.first, !Parts.knows(t) else { return nil }
        return Own(title: "Look up \(t)", symbol: i.symbol, log: "look something up") {
            let then: (Bool) -> Void = { found in
                if found { AgentHub.shared.did(text, "A card about \(t) from Wikipedia is on the screen."); return }
                Widgets.shared.close("gallery." + i.name)
                AgentHub.shared.hand(text, why: "Claude9 has looked for “\(t)” in Wikipedia first and found nothing.", sure: sure)
            }
            Gallery.show(i, ["topic": t, "title": t, "then": then]); Bar.shared.nod(t)
        }
    }

    private static let around: Set<String> = ["show", "me", "open", "bring", "up", "put", "add", "a", "an", "the", "my", "please", "on", "screen", "to", "i", "want", "need", "give", "display", "can",
                                              "you", "see", "start", "here", "now", "all", "every", "back", "get", "of", "our", "desktop", "nine", "claude", "hey"]
    private static let closers: Set<String> = ["close", "hide", "remove", "dismiss", "clear", "delete", "kill", "away"]
    private static let card: Set<String> = ["widget", "widgets", "card", "cards"]

    private static let verbs: Set<String> = ["open", "launch", "start", "run", "go", "switch", "click", "press", "type", "search", "find", "close", "quit", "hide", "add", "new", "make", "create", "write", "delete"]
    private static let lead: Set<String> = ["show", "me", "the", "my", "a", "an", "please", "hey", "nine", "claude", "give", "bring", "up", "put", "i", "want", "need", "to", "see", "what", "whats", "is", "are", "how",
                                            "hows", "s", "check", "look", "at", "display", "today", "get", "pull", "tell"]
    private static let tail: Set<String> = ["please", "now", "today", "right", "like", "outside", "here", "on", "the", "screen", "up"]

    private static func show(_ i: GalleryItem, _ said: String) -> Own {
        Own(title: "Show the widget \(i.title)", symbol: i.symbol) { Gallery.show(i); Bar.shared.nod(i.title); AgentHub.shared.did(said, "The widget \(i.title) is on the screen.") }
    }
    /// What a widget is called, without the word widget: "weather", "show my agenda", "how is my mac". "Open calendar" is the
    /// app, and "what time is it" is answered in words.
    private func bare(_ w: [String]) -> Own? {
        var l = w.flatMap { $0.split(separator: "'").map(String.init) }
        guard let first = l.first, l.count <= 9, !Local.verbs.contains(first) else { return nil }
        let asked = first.hasPrefix("what") || l.contains("time") || l.contains("date") || l.contains("day")
        func hit() -> GalleryItem? {
            let t = l.joined(separator: " ")
            return Gallery.all.first { i in (i.name.replacingOccurrences(of: "-", with: " ") == t || i.title.lowercased() == t || i.words.contains(t)) && !(asked && ["clock", "month"].contains(i.name)) }
        }
        // Without the words around it, the longest rest first. (“Volume up” is no wish to see the volume.)
        let all = l, front = l.prefix { Local.lead.contains($0) }.count, back = l.reversed().prefix { $0 != "up" && Local.tail.contains($0) }.count
        for n in 0...(front + back) {
            for a in max(0, n - back)...min(front, n) where n < all.count {
                l = Array(all[a..<(all.count - (n - a))])
                if let i = hit() { return Local.show(i, w.joined(separator: " ")) }
            }
        }
        return nil
    }

    /// "show me the battery widget", "close all widgets", "widgets", and a widget's name alone.
    private func widget(_ w: [String]) -> Own? {
        guard w.contains(where: Local.card.contains) else { return bare(w) }
        let closing = w.contains(where: Local.closers.contains)
        let rest = w.filter { !Local.around.contains($0) && !Local.closers.contains($0) && !Local.card.contains($0) }.joined(separator: " ")
        /// The words of a widget's name that `rest` can have too: “now playing” without “now”.
        func core(_ s: String) -> String {
            Local.words(s).flatMap { $0.split(separator: "'").map(String.init) }.filter { !Local.around.contains($0) && !Local.closers.contains($0) && !Local.card.contains($0) }.joined(separator: " ")
        }
        func item() -> GalleryItem? {
            let r = core(rest)
            guard !r.isEmpty else { return nil }
            return Gallery.all.first { core($0.name) == r || core($0.title) == r } ?? Gallery.all.first { $0.words.contains { core($0) == r } }
        }
        if closing {
            if rest.isEmpty { return Own(title: "Close the widgets", symbol: "xmark.square") { Widgets.shared.closeAll(); Bar.shared.nod("Closed, except what you pinned") } }
            return item().map { i in Own(title: "Close the widget \(i.title)", symbol: "xmark.square") { Widgets.shared.close("gallery." + i.name); Bar.shared.nod("Closed \(i.title)") } }
        }
        if ["", "gallery", "list", "which", "what", "do have"].contains(rest) {
            return Gallery.all.isEmpty ? nil : Own(title: "Show all \(Gallery.all.count) widgets", symbol: "square.grid.2x2") { DispatchQueue.main.async { Parts.showGallery(); Bar.shared.nod("Pick one") } }
        }
        // Anything more ("weather widget for Lisbon") is filled in by Claude.
        return item().map { Local.show($0, w.joined(separator: " ")) }
    }
}

// MARK: - the ring

/// A thin ring around the control that Return would press, while the command is typed. Clicks go through it.
final class TargetRing {
    static let shared = TargetRing()
    private var panel: NSPanel?, line = CAShapeLayer(), at: CGRect?
    private static let lock = NSLock()
    private static var _number = 0
    /// Its window, for clicks that have to find what is under it. Any thread.
    static var number: Int { lock.lock(); defer { lock.unlock() }; return _number }

    /// Main thread. `r`: global points from the top left; nil takes it away.
    func show(_ r: CGRect?) {
        guard uiEnabled, r != at else { return }
        at = r
        guard let r, r.width > 3, r.height > 3, let top = NSScreen.screens.first?.frame.maxY else {
            guard let p = panel, p.isVisible else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.12; p.animator().alphaValue = 0 }, completionHandler: { if self.at == nil { p.orderOut(nil) } })
            return
        }
        let p = panel ?? make()
        let f = NSRect(x: r.minX - 8, y: top - r.maxY - 8, width: r.width + 16, height: r.height + 16)
        let fresh = !p.isVisible
        p.setFrame(onStage(f), display: true)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        line.frame = CGRect(origin: .zero, size: f.size)
        line.path = CGPath(roundedRect: CGRect(x: 4, y: 4, width: f.width - 8, height: f.height - 8), cornerWidth: min(10, f.height / 3), cornerHeight: min(10, f.height / 3), transform: nil)
        CATransaction.commit()
        if fresh { p.alphaValue = 0; p.orderFrontRegardless(); Self.lock.lock(); Self._number = p.windowNumber; Self.lock.unlock() }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; p.animator().alphaValue = 1 }
    }

    private func make() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.ignoresMouseEvents = true
        p.level = NSWindow.Level(rawValue: 26); p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false
        let v = NSView(); v.wantsLayer = true
        line.fillColor = nil; line.lineWidth = 2.5
        let orange = NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1).cgColor
        line.strokeColor = orange; line.shadowColor = orange; line.shadowOpacity = 0.7; line.shadowRadius = 4; line.shadowOffset = .zero
        v.layer?.addSublayer(line)
        p.contentView = v; panel = p
        return p
    }
}
