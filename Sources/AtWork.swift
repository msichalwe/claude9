import AppKit

// “What are you doing?”, “anything for me?”: one card about all that Nine is at, has for the person, is watching and has done.
// Every part of it lives somewhere else (jobs, offers, plans, pending things …). Here is only the list, and what its buttons do.

enum AtWork {
    enum Part: String, CaseIterable { case now = "Now", you = "For you", watching = "Watching", done = "Done today" }
    struct Line: Equatable {
        var part: Part
        var key: String                 // "job.3", "offer.auto": what a press is about
        var symbol: String, title: String, says: String
        var go: String?                 // on its button
        var away: String?               // what the small x does, said in a word
    }
    /// What other parts add. `press` is asked when a key begins with the prefix; it says whether the x was meant.
    static var others: [(prefix: String, lines: () -> [Line], press: (_ key: String, _ away: Bool) -> Void)] = []
    static var sample: [Line]?          // pictures and tests

    /// Main thread, every second and a half while the card is there: only cheap looks.
    static func lines() -> [Line] {
        if let s = sample { return s }
        let jobs = Parts.own ? Jobs.shared.all : [], cal = Calendar.current, items = Unfinished.shared.all.filter { !Unfinished.shared.begun($0.id) }
        var now: [Line] = [], you: [Line] = [], watching: [Line] = [], done: [Line] = []
        // Now
        if AgentHub.shared.running {
            let t = AgentHub.shared.current.task
            now.append(Line(part: .now, key: "run", symbol: "cursorarrow.rays", title: t.isEmpty ? "What you asked for" : clean(t, 100), says: "On the screen", away: "Stop"))
        }
        for j in jobs where j.state == .working || j.state == .starting {
            now.append(Line(part: .now, key: "job.\(j.id)", symbol: "gearshape.2", title: clean(j.title, 90), says: j.doing.isEmpty ? "In the background" : clean(j.doing, 90), away: "Stop"))
        }
        if let l = First.line { now.append(Line(part: .now, key: "learn", symbol: "brain", title: "Getting to know you", says: l.contains(": ") ? clean(l.components(separatedBy: ": ")[1], 80).capitalizedFirst : "In the background", away: "Stop")) }
        // For you
        for i in items where i.kind == .yours {
            you.append(Line(part: .you, key: "item.\(i.id)", symbol: "hand.point.up.left.fill", title: clean(i.what, 100), says: i.going ? "I’m looking at it" : "Your turn" + (i.app.isEmpty ? "" : " in \(i.app)"), go: i.going ? nil : "I’m done", away: "Drop"))
        }
        let offers = Offers.all
        for o in offers { you.append(Line(part: .you, key: "offer." + o.id, symbol: o.symbol, title: o.line, says: o.why, go: o.button, away: "Not now")) }
        if Parts.own { for r in PendingBody.ready() where !offers.contains(where: { $0.id == "auto.done.\(r.id)" }) { you.append(Line(part: .you, key: "ready.\(r.id)", symbol: "sparkles", title: r.title, says: "Prepared by itself", go: "Open")) } }
        let taken = Parts.own ? Runner.entries : []          // (something is at work on these)
        for i in items where i.kind == .cut && !taken.contains(i.id) { you.append(Line(part: .you, key: "item.\(i.id)", symbol: "arrow.uturn.forward", title: clean(i.what, 100), says: i.going ? "It goes on as soon as I’m free" : i.why, go: i.going ? nil : "Continue", away: "Drop")) }
        // What did not come to its end, unless they have stopped it themselves. Of work that nobody has said yes to nothing is said.
        for j in jobs where (j.endedAt ?? j.startedAt).timeIntervalSinceNow > -43_200 {
            let alone = Jobs.isAlone(j.folder), says: String
            switch j.state {
            case .failed(let why): says = why.isEmpty ? "It did not work" : clean(Jobs.forPerson(why), 110)
            case .stopped where j.cut != nil || alone: says = "Stopped before it was done"
            default: continue
            }
            guard !alone || Runner.owes(j) else { continue }
            you.append(Line(part: .you, key: "job.\(j.id)", symbol: "exclamationmark.circle", title: clean(j.title, 90), says: says, go: "Continue", away: alone || j.state == .stopped ? "Drop" : nil))
        }
        // Watching
        for o in others { for l in o.lines() { switch l.part { case .now: now.append(l); case .you: you.append(l); case .watching: watching.append(l); case .done: done.append(l) } } }
        for i in items where i.kind == .later { watching.append(Line(part: .watching, key: "item.\(i.id)", symbol: "clock", title: clean(i.what, 100), says: Unfinished.when(i).capitalizedFirst, go: nil, away: "Drop")) }
        if Parts.own {
            let book = PlanBook.shared, next = book.all.filter { $0.on && $0.watch == nil && !book.isOver($0.id) }.map { ($0, book.next($0.id)) }.sorted { ($0.1 ?? .distantFuture) < ($1.1 ?? .distantFuture) }
            for (p, at) in next.prefix(2) { watching.append(Line(part: .watching, key: "plans", symbol: "calendar.badge.clock", title: p.name, says: at.map(time) ?? "When it happens")) }
            if next.count > 2 { watching.append(Line(part: .watching, key: "plans", symbol: "calendar.badge.clock", title: next.count == 3 ? "One more plan" : "\(next.count - 2) more plans", says: "", go: "Show")) }
            // Done today
            for j in jobs.reversed() where j.state == .done && cal.isDateInToday(j.endedAt ?? .distantPast) && !you.contains(where: { $0.key == "ready.\(j.id)" || $0.key == "offer.auto.done.\(j.id)" }) && !Runner.hides(j) {
                done.append(Line(part: .done, key: "job.\(j.id)", symbol: "checkmark.circle", title: clean(j.title, 90), says: time(j.endedAt ?? j.startedAt), go: !j.files.isEmpty ? "Open" : Runner.reads(j) ? "Show me" : nil))
            }
            for p in book.all { for r in p.runs where r.state == "done" && cal.isDateInToday(r.at) && r.said != "Nothing new." { done.append(Line(part: .done, key: "plans", symbol: "checkmark.circle", title: p.name, says: time(r.at) + (r.said.isEmpty ? "" : ": " + clean(r.said, 80)))) } }
        }
        return now.prefix(3) + you.prefix(5) + watching.prefix(4) + done.suffix(3).reversed()
    }
    private static func time(_ d: Date) -> String {
        let f = DateFormatter(), c = Calendar.current
        f.setLocalizedDateFormatFromTemplate(c.isDateInToday(d) || c.isDateInTomorrow(d) ? "jmm" : "EEEjmm")
        return (c.isDateInTomorrow(d) ? "Tomorrow " : "") + f.string(from: d)
    }

    /// A press on the card. `title`: what stands there. Main thread.
    static func press(_ key: String, _ title: String? = nil, away: Bool) {
        if let o = others.first(where: { key.hasPrefix($0.prefix) }) { return o.press(key, away) }
        let n = Int(key.drop { $0 != "." }.dropFirst())
        switch key.prefix(while: { $0 != "." }) {
        case "run": Island.shared.stopPressed()
        case "learn": First.stop("Stop learning")
        case "offer":
            let id = String(key.dropFirst(6))
            // (It would come to nothing now, and the offer would be gone.)
            if !away, Safety.shared.stopped { return Bar.shared.append(stopNote, .error) }
            if let l = title ?? Offers.all.first(where: { $0.id == id })?.line { Offers.answer(id, l, !away) }
        case "item":
            guard let n, let i = Unfinished.shared.all.first(where: { $0.id == n }) else { return }
            if away { Unfinished.shared.giveUp(n) } else { Unfinished.shared.resume(n, i.kind == .yours ? "The user says that they are done." : "The user has pressed “Continue”.") }
        case "ready": if let n { Runner.open(n) }
        case "job":
            guard let n, let j = Jobs.shared.job(n) else { return }
            if away { Jobs.shared.stop(n); Runner.letGo(n) }
            else if case .done = j.state, Runner.reads(j) { Runner.read(j) }
            else if case .done = j.state { DispatchQueue.global(qos: .userInitiated).async { if let u = Results.deliver(j).main, !testMode { NSWorkspace.shared.open(u) } } }
            else { PendingBody.again(n) }
        case "plans": if let i = Gallery.item("plans") { Gallery.show(i) }
        default: break
        }
    }

    /// Tests: what is on the card, and a press on it.
    static func hook(_ a: [String: Any]) -> String {
        DispatchQueue.main.sync {
            if let k = a["key"] as? String { press(k, away: flag(a["away"])); return "ok" }
            if let t = a["ask"] as? String { return own(t)?.title ?? "" }
            return lines().map { "\($0.part.rawValue) | \($0.key) | \($0.title) | \($0.says) | \($0.go ?? "") | \($0.away ?? "")" }.joined(separator: "\n")
        }
    }

    // MARK: in words

    /// “1 at work, 2 for you”.
    static func summary(_ l: [Line]) -> String {
        func n(_ p: Part) -> Int { l.filter { $0.part == p }.count }
        let s = [(n(.now), "# at work"), (n(.you), "# for you"), (n(.watching), "watching #"), (n(.done), "# done today")].filter { $0.0 > 0 }.map { $0.1.replacingOccurrences(of: "#", with: "\($0.0)") }
        return s.isEmpty ? "Nothing at the moment. I’m here when you need me." : s.prefix(3).joined(separator: ", ")
    }
    static func told(_ l: [Line]) -> String {
        Part.allCases.compactMap { p in let m = l.filter { $0.part == p }; return m.isEmpty ? nil : p.rawValue + ": " + m.map { $0.title + ($0.says.isEmpty ? "" : " (\($0.says))") }.joined(separator: "; ") }.joined(separator: ". ")
    }
    private static let asks: Set<String> = [
        "what are you doing", "what are you up to", "what are you working on", "what's going on", "whats going on", "what is going on", "show activity", "your activity",
        "what do you have for me", "what have you got for me", "anything for me", "do you have anything for me", "is there anything for me", "anything new for me", "what's new for me", "whats new for me", "what is new for me",
        "what have you done", "what have you done today", "what did you do", "what did you do today", "what have you been doing", "what have you been up to", "what are you watching", "what are you keeping an eye on",
        "was machst du", "was machst du gerade", "was hast du für mich", "gibt es was neues für mich", "gibt es etwas neues für mich", "was hast du gemacht", "was hast du heute gemacht", "que fais-tu", "que fais tu", "qué estás haciendo", "que estas haciendo", "qué haces",
    ]
    /// These can be about what Claude has just done for them, too: then he knows the answer, and the card only when it has something of that kind.
    private static let either: [String: Part] = ["what have you done": .done, "what have you done today": .done, "what did you do": .done, "what did you do today": .done, "what have you been doing": .done, "what have you been up to": .done,
                                                 "was hast du gemacht": .done, "was hast du heute gemacht": .done, "what's going on": .now, "whats going on": .now, "what is going on": .now]
    /// Main thread.
    static func own(_ text: String) -> Local.Own? {
        let t = Local.words(text).filter { !["hey", "nine", "claude", "claude9", "please", "ok", "okay", "so", "right", "now"].contains($0) }.joined(separator: " ")
        guard asks.contains(t) else { return nil }
        if let p = either[t], AgentHub.shared.talked, !lines().contains(where: { $0.part == p }) { return nil }
        return Local.Own(title: "What I’m doing", symbol: "sparkles") {
            DispatchQueue.main.async {
                let l = lines()
                guard !l.isEmpty, let i = Gallery.item("activity") else { Bar.shared.tell(summary(l)); AgentHub.shared.did(text, "Nothing is going on, and nothing waits for the user."); return }
                Gallery.show(i); Bar.shared.nod(summary(l)); AgentHub.shared.did(text, Runner.report("A card about it is on the screen.", told(l)))
            }
        }
    }
    static let items: [GalleryItem] = [
        GalleryItem(name: "activity", title: "What I’m doing", symbol: "sparkles", about: "What Nine is working on, what he has for you, and what he is watching.", words: ["what are you working on", "nine's activity", "what nine is doing"], make: { AtWorkBody($0) }),
    ]
}

extension String {
    /// The first letter large, the rest as it is.
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

// MARK: - the card

final class AtWorkBody: GalleryBody {
    private final class Row: NSView, WidgetHand {
        let mark = Glyph(), title = islandLabel(13, .medium, 1, lines: 2), says = islandLabel(11.5, .regular, 0.62, lines: 2)
        lazy var go = IslandButton("") { [weak self] in self?.press(false) }
        lazy var away = IslandButton("", symbol: "xmark", look: .disc) { [weak self] in self?.press(true) }
        private var key = "", line = ""
        override var isFlipped: Bool { true }
        override init(frame: NSRect) {
            super.init(frame: frame)
            for v in [mark, title, says, go, away] as [NSView] { addSubview(v) }
            // The x is there when the pointer is, as in the notch. VoiceOver finds it all the same.
            away.alphaValue = 0; away.asleep = true
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func mouseEntered(with e: NSEvent) { show(true) }
        override func mouseExited(with e: NSEvent) { show(false) }
        override func viewDidHide() { show(false) }
        private func show(_ on: Bool) { away.asleep = !on; NSAnimationContext.runAnimationGroup { $0.duration = CardLook.moves ? 0.14 : 0; away.animator().alphaValue = on ? 1 : 0 } }
        private func press(_ x: Bool) { AtWork.press(key, line, away: x) }
        func set(_ l: AtWork.Line, first: Bool) {
            key = l.key; line = l.title
            mark.set(l.symbol, 13, .semibold, l.part == .now || first ? petAccent : CardLook.solid(0.62))
            CardLook.words(title, l.title); CardLook.words(says, l.says)
            go.title = l.go ?? ""; go.isHidden = l.go == nil; go.look = first ? .accent : .pill
            away.isHidden = l.away == nil; away.setAccessibilityLabel(l.away ?? ""); away.toolTip = l.away
        }
        /// The button stands beside short words. Where there is an x as well, or the words need the room, it goes below them.
        func fit(_ w: CGFloat) -> CGFloat {
            let x: CGFloat = 25, xs: CGFloat = away.isHidden ? 0 : 24, beside = w - x - go.width - 10
            let below = !go.isHidden && (!away.isHidden || fitHeight(title, beside + 4) > fitHeight(title, w - x + 4) || beside < 150)
            let tw = go.isHidden || below ? w - x - xs : beside
            let th = fitHeight(title, tw + 4), sh = fitHeight(says, tw + 4), words = th + (sh > 0 ? sh + 1.5 : 0)
            mark.frame = NSRect(x: 0, y: 0, width: 17, height: 17)
            title.frame = NSRect(x: x - 2, y: 0, width: tw + 4, height: th)
            says.frame = NSRect(x: x - 2, y: th + 1.5, width: tw + 4, height: sh); says.isHidden = sh == 0
            let h = below ? words + 8 + 24 : max(words, go.isHidden ? 0 : 24)
            go.frame = below ? NSRect(x: x, y: words + 8, width: go.width, height: 24) : NSRect(x: w - go.width, y: (h - 24) / 2, width: go.width, height: 24)
            away.frame = NSRect(x: w - 18, y: below ? 0 : (h - 18) / 2, width: 18, height: 18)
            return h
        }
    }

    private let none = islandLabel(13, .regular, 0.66, lines: 3)
    private var lines: [AtWork.Line] = [], rows: [Row] = [], heads: [(part: AtWork.Part, label: NSTextField)] = []
    override init(_ a: [String: Any]) {
        super.init(a)
        none.stringValue = "Nothing at the moment. What I work on, prepare for you or keep an eye on shows up here."; add(none)
        heads = AtWork.Part.allCases.map { p in let l = islandLabel(11, .semibold, 0.5); l.stringValue = p.rawValue; l.isHidden = true; add(l); return (p, l) }
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override var every: Double? { 1.5 }
    override var said: String { lines.isEmpty ? "Nothing at the moment." : AtWork.told(lines) }
    override func tick() {
        let new = AtWork.lines()
        guard new != lines else { return }
        // A press that is on its way was meant for what stood there before. (A question that has just come up has a longer pause.)
        if !lines.isEmpty, IslandButton.armedAt < nowNs() + 350_000_000, new.map({ $0.key + $0.title }) != lines.map({ $0.key + $0.title }) { IslandButton.arm(after: 0.35) }
        lines = new
        while rows.count > new.count { rows.removeLast().removeFromSuperview() }
        while rows.count < new.count { let r = Row(); rows.append(r); add(r) }
        let first = new.firstIndex { $0.part == .you && $0.go != nil }
        for (i, r) in rows.enumerated() { r.set(new[i], first: i == first) }
        none.isHidden = !new.isEmpty
        onChange()
    }
    override func place(_ w: CGFloat) -> CGFloat {
        guard !lines.isEmpty else { for h in heads { h.label.isHidden = true }; let h = fitHeight(none, w + 4); none.frame = NSRect(x: -2, y: 0, width: w + 4, height: h); return h }
        var y: CGFloat = 0
        for h in heads {
            let l = zip(lines, rows).filter { $0.0.part == h.part }
            h.label.isHidden = l.isEmpty
            guard !l.isEmpty else { continue }
            if y > 0 { y += 14 }
            h.label.frame = NSRect(x: -2, y: y, width: w + 4, height: 15); y += 21
            for (i, (_, r)) in l.enumerated() { if i > 0 { y += 11 }; let rh = r.fit(w); r.frame = NSRect(x: 0, y: y, width: w, height: rh); y += rh }
        }
        return y
    }
}
