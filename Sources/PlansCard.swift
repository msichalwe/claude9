import AppKit

// The list of plans on a glass card, the answers to what is said about it, and the plans of an older Claude9.

extension PlanBook {
    /// The person’s own plans. The first look reads the file: not on the main thread, please.
    static let shared = PlanBook(file: Parts.own ? supportDir().appendingPathComponent("Workspace", isDirectory: true).appendingPathComponent("plans.json") : nil)
}

// MARK: - the card

final class PlansBody: GalleryBody {
    /// Pictures and tests: another list, another clock.
    static var book: PlanBook?, clock: () -> Date = Date.init
    /// “Run now”. Main thread. (The plan has not been begun yet.)
    static var run: (Plan) -> Void = { _ in }
    private static var list: PlanBook { book ?? .shared }
    private static let work = DispatchQueue(label: "claude9.plans.card", qos: .userInitiated)
    static let most = 7

    enum Mood: Equatable { case waiting, going, off, over }
    struct Line: Equatable {
        var id: Int, name: String, when: String, mood: Mood
        var result: String, bad: Bool, fine: Bool        // the last one, in a few words
        var skip: String?                                // what the menu can leave out
        var event = false
        var on = true                                    // one that is at work can be switched off already
    }
    /// `page`: seven at a time.
    struct Found: Equatable { var lines: [Line], more: Int, paused: String?, page = 0 }

    // MARK: parts

    /// On or off, as small as the words beside it. Claude’s own pointer does not press it.
    private final class Toggle: NSView, WidgetHand {
        var on = true { didSet { if on != oldValue { paint(true) } } }
        var name = "", action: () -> Void = {}
        private let track = CALayer(), knob = CALayer()
        private var hot = false, down = false
        override var isFlipped: Bool { true }
        override init(frame: NSRect) {
            super.init(frame: frame)
            layer = CALayer(); wantsLayer = true
            track.cornerRadius = 8.5; track.cornerCurve = .continuous; knob.cornerRadius = 6.5; knob.backgroundColor = NSColor.white.cgColor
            knob.shadowColor = NSColor.black.cgColor; knob.shadowOpacity = 0.35; knob.shadowRadius = 1.5; knob.shadowOffset = CGSize(width: 0, height: 0.5)
            layer?.addSublayer(track); layer?.addSublayer(knob)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
            paint(false)
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func hitTest(_ p: NSPoint) -> NSView? { super.hitTest(p) == nil ? nil : self }
        /// The track is 30 by 17; what can be pressed is larger.
        private func paint(_ moving: Bool) {
            CATransaction.begin()
            if moving, CardLook.moves { CATransaction.setAnimationDuration(0.18) } else { CATransaction.setDisableActions(true) }
            let r = NSRect(x: bounds.width - 30, y: (bounds.height - 17) / 2, width: 30, height: 17)
            track.frame = r; knob.frame = NSRect(x: on ? r.maxX - 15 : r.minX + 2, y: r.minY + 2, width: 13, height: 13)
            track.backgroundColor = (on ? (hot ? petAccent.blended(withFraction: 0.12, of: .white) ?? petAccent : petAccent) : CardLook.white(hot ? 0.3 : 0.22)).cgColor
            CATransaction.commit()
        }
        override func layout() { super.layout(); paint(false) }
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
        override func mouseEntered(with e: NSEvent) { hot = true; paint(true) }
        override func mouseExited(with e: NSEvent) { hot = false; paint(true) }
        override func viewDidHide() { hot = false; down = false; paint(false) }
        override func mouseDown(with e: NSEvent) { down = programBehind(e) != "Claude9" }
        override func mouseDragged(with e: NSEvent) {}
        override func mouseUp(with e: NSEvent) { let go = down && bounds.contains(convert(e.locationInWindow, from: nil)); down = false; if go { action() } }
        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityRole() -> NSAccessibility.Role? { .checkBox }
        override func accessibilitySubrole() -> NSAccessibility.Subrole? { .switch }
        override func accessibilityLabel() -> String? { name }
        override func accessibilityValue() -> Any? { NSNumber(value: on ? 1 : 0) }
        override func accessibilityPerformPress() -> Bool { guard !isHiddenOrHasHiddenAncestor else { return false }; action(); return true }
    }

    /// Lies behind a row and takes the right click only. With the left button the card is moved, as everywhere on it.
    private final class Ground: NSView, WidgetHand {
        var maker: () -> NSMenu? = { nil }
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
        private func open(_ e: NSEvent) { if programBehind(e) != "Claude9", let m = maker() { NSMenu.popUpContextMenu(m, with: e, for: self) } }
        override func rightMouseDown(with e: NSEvent) { open(e) }
        override func mouseDown(with e: NSEvent) { if e.modifierFlags.contains(.control) { open(e) } }
    }

    private final class Row: NSView {
        let ground = Ground(), name = islandLabel(13, .semibold), when = islandLabel(11.5, .regular, 0.66), sign = Glyph(), result = islandLabel(11.5, .regular, 0.66), toggle = Toggle()
        lazy var go = IslandButton("Run now") { [weak self] in self?.onRun() }
        var onRun: () -> Void = {}, line: Line?
        private var shown = Line(id: 0, name: "", when: "", mood: .waiting, result: "", bad: false, fine: false)
        override var isFlipped: Bool { true }
        override init(frame: NSRect) {
            super.init(frame: frame)
            for v in [ground, name, when, sign, result, toggle, go] as [NSView] { addSubview(v) }
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func hitTest(_ p: NSPoint) -> NSView? {
            guard let v = super.hitTest(p) else { return nil }
            let e = NSApp.currentEvent
            if e?.type == .rightMouseDown || e?.type == .leftMouseDown && e?.modifierFlags.contains(.control) == true { return ground }
            return v === ground ? nil : v
        }
        func set(_ l: Line) {
            let first = line == nil
            line = l
            let quiet = l.mood == .off || l.mood == .over
            name.textColor = CardLook.white(quiet ? 0.6 : 1)
            CardLook.words(name, l.name, !first)
            CardLook.words(when, l.when, !first)
            when.textColor = l.mood == .going ? petAccent.blended(withFraction: 0.35, of: .white) ?? petAccent : CardLook.white(quiet ? 0.55 : 0.66)
            CardLook.words(result, l.result, !first)
            result.textColor = l.bad ? CardLook.red.blended(withFraction: 0.35, of: .white) ?? CardLook.red : CardLook.white(quiet ? 0.55 : 0.66)
            sign.isHidden = l.result.isEmpty; result.isHidden = l.result.isEmpty
            sign.set(l.bad ? "exclamationmark.circle.fill" : l.fine ? "checkmark" : "minus", l.bad ? 10.5 : 9, .bold, l.bad ? CardLook.red : l.fine ? CardLook.green : CardLook.solid(0.55))
            toggle.on = l.on; toggle.isHidden = l.mood == .over; toggle.name = l.name
            go.isHidden = l.mood == .going
            go.setAccessibilityHelp(l.name)
            for v in [name, when, result] { v.toolTip = v.stringValue.isEmpty ? nil : v.stringValue }
        }
        func fit(_ w: CGFloat) -> CGFloat {
            let right = max(go.width, 44), text = w - right - 14
            name.frame = NSRect(x: -2, y: 0, width: text + 4, height: 17)
            when.frame = NSRect(x: -2, y: 18, width: text + 4, height: 15)
            toggle.frame = NSRect(x: w - 40, y: -3, width: 40, height: 23)
            go.frame = NSRect(x: w - go.width, y: 24, width: go.width, height: 22)
            sign.frame = NSRect(x: -1, y: 35, width: 13, height: 13)
            result.frame = NSRect(x: 13, y: 34, width: text - 11, height: 15)
            if toggle.isHidden { go.frame.origin.y = 5 }
            let h: CGFloat = line?.result.isEmpty == false ? 50 : go.isHidden || toggle.isHidden ? 34 : 46
            ground.frame = NSRect(x: -8, y: -6, width: w + 16, height: h + 12)
            return h
        }
    }

    private let none = islandLabel(13, .regular, 0.7, lines: 4), pause = islandLabel(12, .medium, 0.85, lines: 2), rule = NSView()
    private lazy var resume = IslandButton("Resume", look: .accent) { [weak self] in self?.edit { $0.paused = nil } }
    private lazy var rest = IslandButton("") { [weak self] in self?.turnPage() }
    private var page = 0
    private var rows: [Row] = [], found = Found(lines: [], more: 0, paused: nil), changing = 0

    override init(_ a: [String: Any]) {
        super.init(a)
        none.stringValue = "Nothing is planned yet. Just tell me, for example “every weekday at 8, summarise my unread mail”."
        rule.wantsLayer = true; rule.layer?.backgroundColor = CardLook.white(0.12).cgColor
        add(none, rest, pause, resume, rule)
        for v in [rest, pause, resume, rule] as [NSView] { v.isHidden = true }
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var wish: CGFloat { found.lines.isEmpty ? 300 : 344 }
    override var every: Double? { 2 }
    override var corner: String { let n = found.lines.count + found.more; return n > 1 ? "\(n)" : "" }
    override var said: String {
        if found.lines.isEmpty { return "nothing is planned" }
        let l = found.lines.map { "\($0.name): \($0.when)" + ($0.result.isEmpty ? "" : ". Last time: \($0.result)") }
        return (found.paused.map { [$0] } ?? []).appending(l).appending(found.more > 0 ? ["and \(found.more) more"] : []).joined(separator: "\n")
    }

    private let pages = NSLock()
    /// The ones that do not fit come next, and after them the first ones again.
    private func turnPage() { pages.lock(); page = found.page + 1; pages.unlock(); look() }
    override func fetch() throws -> Any? { pages.lock(); let n = page; pages.unlock(); return PlansBody.look(PlansBody.list, PlansBody.clock(), page: n) }
    override func show(_ f: Any?) {
        guard changing == 0, let f = f as? Found, f != found || rows.count != f.lines.count else { return }
        found = f
        draw()
    }
    private func draw() {
        while rows.count > found.lines.count { rows.removeLast().removeFromSuperview() }
        while rows.count < found.lines.count { let r = Row(); rows.append(r); add(r) }
        for (r, l) in zip(rows, found.lines) {
            r.set(l)
            r.onRun = { [weak self] in self?.start(l.id) }
            r.toggle.action = { [weak self] in self?.turn(l.id) }
            r.ground.maker = { [weak self] in self?.menu(l) }
            r.setAccessibilityCustomActions([
                NSAccessibilityCustomAction(name: "Leave out the next time") { [weak self] in self?.edit { b in b.skipNext(l.id) }; return true },
                NSAccessibilityCustomAction(name: "Delete") { [weak self] in self?.delete(l.id); return true }])
        }
        none.isHidden = !found.lines.isEmpty
        let n = found.lines.count + found.more, after = n - (found.page + 1) * PlansBody.most
        rest.title = after > 0 ? "Show the next \(min(after, PlansBody.most))" : "Back to the first"; rest.isHidden = found.more == 0
        pause.stringValue = found.paused ?? ""; pause.isHidden = found.paused == nil; resume.isHidden = found.paused == nil; rule.isHidden = found.paused == nil
        onChange()
    }
    override func place(_ w: CGFloat) -> CGFloat {
        guard !found.lines.isEmpty else { let h = fitHeight(none, w); none.frame = NSRect(x: -2, y: 0, width: w + 4, height: h); return h }
        var y: CGFloat = 0
        if !pause.isHidden {
            let h = fitHeight(pause, w - resume.width - 12)
            pause.frame = NSRect(x: -2, y: max(0, (24 - h) / 2), width: w - resume.width - 8, height: h); resume.frame = NSRect(x: w - resume.width, y: 0, width: resume.width, height: 24)
            y = max(24, h) + 10; rule.frame = NSRect(x: 0, y: y, width: w, height: 1); y += 13
        }
        for (n, r) in rows.enumerated() { if n > 0 { y += 13 }; let h = r.fit(w); r.frame = NSRect(x: 0, y: y, width: w, height: h); y += h }
        if found.more > 0 { rest.frame = NSRect(x: 0, y: y + 12, width: rest.width, height: 22); y += 34 }
        return y
    }

    // MARK: what the person does with it

    /// The list writes to the disk: not here. What is on show meanwhile stays.
    private func edit(_ f: @escaping (PlanBook) -> Void) {
        changing += 1
        let b = PlansBody.list
        PlansBody.work.async { [weak self] in f(b); DispatchQueue.main.async { guard let self else { return }; self.changing -= 1; self.look() } }
    }
    private func turn(_ id: Int) {
        guard let n = found.lines.firstIndex(where: { $0.id == id }) else { return }
        let on = !found.lines[n].on
        rows[n].toggle.on = on
        edit { $0.change(id) { $0.on = on } }
    }
    private func start(_ id: Int) {
        guard !Safety.shared.stopped, let p = PlansBody.list.plan(id), !p.going else { return }
        PlansBody.run(p); look()
    }
    private func delete(_ id: Int) {
        edit { b in
            guard let p = b.remove(id) else { return }
            Parts.canUndo("deleting the plan “\(clean(p.name, 50))”") { b.undo() }
            DispatchQueue.main.async { Bar.shared.nod("Deleted “\(clean(p.name, 30))”. “Undo that” brings it back") }
        }
    }
    private final class Item: NSMenuItem {
        let run: () -> Void
        init(_ title: String, _ symbol: String, _ run: @escaping () -> Void) {
            self.run = run
            super.init(title: title, action: #selector(go), keyEquivalent: "")
            target = self; image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        required init(coder: NSCoder) { fatalError("not used") }
        @objc private func go() { run() }
    }
    private func menu(_ l: Line) -> NSMenu {
        let m = NSMenu()
        if l.mood != .going { m.addItem(Item("Run Now", "play.fill") { [weak self] in self?.start(l.id) }) }
        if l.on, l.mood == .waiting || l.mood == .going, l.event || l.skip != nil { m.addItem(Item(l.skip.map { "Skip \($0)" } ?? "Skip the Next Time", "forward.end.fill") { [weak self] in self?.edit { b in b.skipNext(l.id) } }) }
        if l.mood != .over { m.addItem(Item(l.on ? "Pause" : "Switch On", l.on ? "pause.fill" : "power") { [weak self] in self?.turn(l.id) }) }
        m.addItem(.separator())
        m.addItem(Item("Delete", "trash") { [weak self] in self?.delete(l.id) })
        return m
    }

    // MARK: what it says

    /// Any thread.
    static func look(_ b: PlanBook, _ now: Date, page: Int = 0) -> Found {
        let c = b.calendar, pause = b.paused
        let all = b.all.map { p -> (Line, Double) in
            let next = b.next(p.id), over = b.isOver(p.id), last = p.runs.last
            let mood: Mood = p.going ? .going : over ? .over : p.on ? .waiting : .off
            var when = ""
            switch mood {
            case .going: when = "Working on it since " + Rhythm.time(PlanClock(c).minute(last?.at ?? now))
            case .over: when = (last?.state == "missed" ? "Missed · " : "Over · ") + p.rhythm.words(now: now, in: c)
            case .off: when = "Paused · " + p.rhythm.words(now: now, in: c)
            case .waiting:
                if p.rhythm.unit == .event { when = upper(p.rhythm.words(now: now, in: c)) + (p.skip == .distantFuture ? ", but not the next time" : p.left == 1 ? ", once" : "") }
                else if let next {
                    let far = Rhythm.say(max(next, now), now: now, in: c, short: true)
                    when = next <= now ? "Now" : upper(far)
                    // The hour has just been said: “Tomorrow 8:00 · every weekday”.
                    if p.rhythm.unit != .once { var w = p.rhythm.words(now: now, in: c); if p.rhythm.times.count <= 1, [.days, .weeks, .months].contains(p.rhythm.unit) { w = w.replacingOccurrences(of: " at " + Rhythm.time(p.rhythm.times.first ?? 540), with: "") }; when += " · " + w.replacingOccurrences(of: #" from (\d+:\d\d) to (\d+:\d\d)"#, with: ", $1–$2", options: .regularExpression) }
                } else { when = upper(p.rhythm.words(now: now, in: c)) }
            }
            var said = "", bad = false, fine = false
            // While it works, the time before that is of no interest.
            if mood != .going, let last, !(mood == .over && last.state == "missed") {
                let day = upper(Rhythm.say(last.at, now: now, in: c, short: true)), words = first(last.said)
                switch last.state {
                case "done": fine = true; said = words.isEmpty ? "\(day): done" : words
                case "failed": bad = true; said = words.isEmpty ? "\(day): it did not work" : words
                case "missed": said = "Missed: \(Rhythm.say(last.at, now: now, in: c, short: true))"
                case "skipped": said = "Left out: \(Rhythm.say(last.at, now: now, in: c, short: true))"
                default: break
                }
            }
            let order = mood == .going ? 0 : mood == .waiting ? next.map { $0.timeIntervalSince1970 } ?? 1e11 : mood == .off ? 2e11 + Double(p.id) : 3e11 + Double(p.id)
            return (Line(id: p.id, name: clean(p.name, 90), when: when, mood: mood, result: clean(said, 120), bad: bad, fine: fine, skip: p.rhythm.unit == .event ? nil : b.skippable(p.id).map { let t = Rhythm.say($0, now: now, in: c, short: true); return upper(t) }, event: p.rhythm.unit == .event, on: p.on), order)
        }.sorted { ($0.1, $0.0.id) < ($1.1, $1.0.id) }.map(\.0)
        let page = page * most < all.count ? page : 0, lines = Array(all.dropFirst(page * most).prefix(most))
        return Found(lines: lines, more: all.count - lines.count, paused: pause.map { $0 == .distantFuture ? "Everything is paused." : "Everything is paused until \(Rhythm.say($0, now: now, in: c, short: true).replacingOccurrences(of: " 0:00", with: ""))." }, page: page)
    }
    private static func upper(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
    /// The first sentence of what came of it.
    private static func first(_ s: String) -> String {
        let l = s.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        guard let r = l.range(of: "[.!?] ", options: .regularExpression), l.distance(from: l.startIndex, to: r.lowerBound) > 14 else { return l.hasSuffix(".") ? String(l.dropLast()) : l }
        return String(l[..<r.lowerBound])
    }
}
private extension Array { func appending(_ l: [Element]) -> [Element] { self + l } }

// MARK: - what is said about them, without Claude

enum PlanDesk {
    static let items: [GalleryItem] = [
        GalleryItem(name: "plans", title: "Plans", symbol: "calendar.badge.clock", about: "What Claude9 does by itself, when, and what came of it.",
                    words: ["my plans", "scheduled tasks", "planned tasks", "schedule of claude", "automations", "routines", "geplante aufgaben", "tareas programadas", "tâches planifiées"], make: { PlansBody($0) }),
    ]
    static func show() { if let i = items.first { Gallery.show(i) } }

    /// For `Local.own`, before the widgets. nil: it is not about plans, and not one.
    static func own(_ text: String, sure: Bool = true) -> Local.Own? {
        let b = PlanBook.shared, now = Date(), c = Calendar.current
        if let o = PlanWords.order(text, plans: b.all, now: now, in: c) { return own(o, text, b, now, c) }
        guard var f = PlanWords.plan(text, now: now, in: c), !PlanWords.points(f) else { return nil }
        f.rhythm = f.rhythm.eased
        let when = f.rhythm.words(now: now, in: c)
        return Local.Own(title: "Plan: " + when + ", “\(clean(f.name, 36))”", symbol: "calendar.badge.clock") {
            work {
                // Not surely the person's voice: then the plan allows nothing by itself, and sending or deleting is asked about.
                var p = PlanWords.make(f, now: Date()); if !sure { p.own = nil }
                p = try b.add(p)
                return ("Planned: " + when, "The user has planned with Claude9: \(when): “\(p.task)” (#\(p.id)). It is on the list; nothing is to be done now.", true)
            }(text)
        }
    }
    private static func own(_ o: PlanWords.Order, _ text: String, _ b: PlanBook, _ now: Date, _ c: Calendar) -> Local.Own? {
        func name(_ id: Int) -> String { "“\(clean(b.plan(id)?.name ?? "the plan", 36))”" }
        func it(_ title: String, _ symbol: String, _ f: @escaping () throws -> (String, String, Bool)) -> Local.Own { Local.Own(title: title, symbol: symbol) { work(f)(text) } }
        func day(_ d: Date?) -> String { d.map { $0 == .distantFuture ? "" : " until " + Rhythm.say($0.addingTimeInterval(1), now: now, in: c, short: true) } ?? "" }
        switch o {
        case .list: return Local.Own(title: "Show your plans", symbol: "calendar.badge.clock") { show(); Bar.shared.nod("Your plans"); AgentHub.shared.did(text, "The list of the user’s plans is on the screen.") }
        case .run(let id):
            guard let p = b.plan(id) else { return nil }
            return Local.Own(title: "Run \(name(id)) now", symbol: "play.fill") { DispatchQueue.main.async { PlansBody.run(p) } }
        case .pause(let id?, let u): return it("Pause \(name(id))\(day(u))", "pause.circle") { b.change(id) { if let u { $0.skip = u; $0.on = true } else { $0.on = false } }; return ("Paused\(day(u))", "\(name(id)) is paused\(day(u)).", false) }
        case .pause(nil, let u): return it("Pause all plans\(day(u))", "pause.circle") { b.paused = u ?? .distantFuture; return ("All plans are paused\(day(u))", "All plans are paused\(day(u)).", false) }
        case .resume(let id?): return it("Go on with \(name(id))", "play.circle") { b.change(id) { $0.on = true; $0.skip = nil }; return b.paused == nil ? ("It goes on", "\(name(id)) is on again.", false) : ("It is on, but all plans are paused. “Resume all plans” lets them go on", "\(name(id)) is on, but all plans are paused.", true) }
        case .resume(nil): return it("Go on with all plans", "play.circle") { b.paused = nil; return ("Your plans go on", "The plans go on.", false) }
        case .skip(let id): return it("Skip \(name(id)) once", "forward.end") { let d = b.skipNext(id).map { " " + Rhythm.say($0, now: now, in: c, short: true) } ?? " the next time"; return ("Left out" + d, "\(name(id)) is left out\(d).", false) }
        case .remove(let id): let n = name(id); return it("Delete \(n)", "trash") { b.remove(id); Parts.canUndo("deleting the plan \(n)") { b.undo() }; return ("Deleted \(n). “Undo that” brings it back", "The plan \(n) is deleted.", false) }
        case .time(let id, let r): let w = r.words(now: now, in: c); return it("\(name(id)): \(w)", "calendar.badge.clock") { b.change(id) { $0.rhythm = r.eased }; return ("From now on " + w, "\(name(id)) now comes \(w).", true) }
        case .what(let id):
            return Local.Own(title: "What came of \(name(id))", symbol: "text.magnifyingglass") {
                let l = b.plan(id)?.runs.last, when = l.map { Rhythm.say($0.at, now: now, in: c, short: true) } ?? ""
                let s = l.map { r in r.state == "going" ? "It is at work since \(when)." : r.state == "missed" ? "The last time, \(when), was missed: the Mac was off." : "\(when.prefix(1).uppercased() + when.dropFirst()): " + (r.said.isEmpty ? r.state : r.said) } ?? "It has not run yet." + (b.next(id).map { " The first time is \(Rhythm.say($0, now: now, in: c, short: true))." } ?? "")
                Bar.shared.tell(s); AgentHub.shared.did(text, s)
            }
        }
    }
    /// Away from the main thread: the list writes to the disk.
    private static func work(_ f: @escaping () throws -> (nod: String, told: String, card: Bool)) -> (String) -> Void {
        { text in
            DispatchQueue.global(qos: .userInitiated).async {
                do { let r = try f(); if r.card { show() }; Bar.shared.nod(r.nod); AgentHub.shared.did(text, r.told) }
                catch { Bar.shared.tell((error as? C9Error)?.msg ?? "\(error)", .error) }
            }
        }
    }

    /// The step {"plan": …} that Claude writes. `what`: the task in its words; `own`: the command of the person that it comes from.
    /// Returns what Claude is told.
    static func add(_ what: String, _ a: [String: Any], own: String? = nil, asked: Before? = nil, now: Date = Date(), in c: Calendar = .current, to b: PlanBook = .shared) throws -> String {
        let r = try Rhythm.read(a, now: now, in: c)
        var p = Plan(name: clean(a["name"] as? String ?? "", 60), task: what, rhythm: r.eased, missed: PlanWords.missed(what, r), made: now, own: own, asked: asked)
        try ways(&p, a)
        p = try b.add(p)
        return "Planned as plan \(p.id) “\(p.name)”: \(p.rhythm.words(now: now, in: c))" + (b.next(p.id).map { ", next \(Rhythm.stamp($0, c))" } ?? "")
            + (p.rhythm == r ? "" : " (more often is not possible: tell the user)") + ". Claude9 does it then by itself; the user sees it under “plans”."
    }
    private static func ways(_ p: inout Plan, _ a: [String: Any]) throws {
        if let h = a["how"] { guard let x = Plan.How(rawValue: h as? String ?? "") else { throw C9Error("“how” is auto, background or screen.") }; p.how = x }
        if let m = a["missed"] { guard let x = Plan.Missed(rawValue: m as? String ?? "") else { throw C9Error("“missed” is once (do it when the Mac is back) or skip.") }; p.missed = x }
        if let n = int(a["times"]) { p.left = n }
    }

    private static let when = ["at", "in", "every", "on", "from", "to", "until", "opens", "quits", "file", "back", "power", "battery", "display"]
    /// {"plan": 3, …}: Claude changes a plan that is there. `own`: the person's command, which counts for it from now on as well.
    static func change(_ id: Int, _ a: [String: Any], own: String? = nil, asked: Before? = nil, now: Date = Date(), in c: Calendar = .current, to b: PlanBook = .shared) throws -> String {
        guard let old = b.plan(id) else { throw C9Error("There is no plan \(id). " + (line ?? "Nothing is planned.")) }
        let name = "Plan \(id) “\(clean(old.name, 50))”"
        if let d = a["do"] {
            switch d as? String {
            case "delete": b.remove(id); Parts.canUndo("deleting the plan “\(clean(old.name, 50))”") { b.undo() }; return name + " is deleted. “Undo that” brings it back."
            case "pause": b.change(id) { $0.on = false }; return name + " is paused."
            case "resume": b.change(id) { $0.on = true; $0.skip = nil }; return name + " goes on."
            case "skip": let d = b.skipNext(id); return name + " is left out the next time" + (d.map { " (\(Rhythm.stamp($0, c)))" } ?? "") + "."
            case "run": DispatchQueue.main.async { PlansBody.run(old) }; return name + " begins as soon as you are done here: do not do it yourself."
            default: throw C9Error("“do” is delete, pause, resume, skip or run.")
            }
        }
        var p = old
        let timed = when.filter { a[$0] != nil }
        if timed == ["at"], [.days, .weeks, .months].contains(old.rhythm.unit), let t = (a["at"] as? String).flatMap({ PlanWords.strict($0.lowercased()) }) { p.rhythm.times = [t] }      // only the time of day
        else if !timed.isEmpty { p.rhythm = try Rhythm.read(a, now: now, in: c).eased }
        if let t = a["task"] as? String, !t.trimmingCharacters(in: .whitespaces).isEmpty { p.task = String(t.prefix(4000)) }
        if let n = a["name"] as? String, !n.trimmingCharacters(in: .whitespaces).isEmpty { p.name = clean(n, 60) }
        try ways(&p, a)
        guard p != old else { throw C9Error("Nothing about \(name) would change. Say “task”, “name”, a time, or “do”: delete, pause, resume, skip or run.") }
        // What it may do was allowed by the person's words. With another task, the words that brought the change count too.
        // (Empty: anybody may have said those. Then what the person had allowed was for the task as it was.)
        if p.task != old.task {
            p.own = own == "" ? nil : [old.own ?? "", own ?? ""].filter { !$0.isEmpty }.joined(separator: "\n"); if p.own == "" { p.own = nil }
            p.asked = p.own == nil ? nil : Before.both(old.asked, asked)
        }
        b.change(id) { $0 = p }
        return "Plan \(id) “\(clean(p.name, 50))” is now: \(p.rhythm.words(now: now, in: c)): \(clean(p.task, 200))" + (b.next(id).map { ". Next \(Rhythm.stamp($0, c))" } ?? "") + "."
    }
    /// For <now>: what is planned, in one line.
    static var line: String? {
        let b = PlanBook.shared, now = Date(), l = b.all.filter { !b.isOver($0.id) }
        return l.isEmpty ? nil : "Planned (they run by themselves; {\"plan\":number,…} changes one): " + l.prefix(8).map { "plan \($0.id) “\(clean($0.name, 50))” \($0.rhythm.words(now: now, in: .current))\($0.on ? "" : " (paused)")" }.joined(separator: "; ") + (l.count > 8 ? " and \(l.count - 8) more" : "")
    }

    // MARK: from the older list

    /// A plan out of what `Unfinished` had noted for later. nil: it stays there (it waits for words in a window, for Claude’s
    /// limit to end, or it is long past and the person has to be asked).
    static func carried(_ i: Unfinished.Item, now: Date = Date(), in c: Calendar = .current) -> Plan? {
        guard i.kind == .later, !i.going, i.why.isEmpty, i.until.isEmpty, i.gone.isEmpty else { return nil }
        let task = i.next.isEmpty ? i.what : i.next, k = PlanClock(c)
        var p = Plan(name: PlanWords.name(i.what), task: task, rhythm: Rhythm(unit: .once), made: now, own: i.own, asked: i.asked)
        // “At six, or when the file is there” is two things in one: that stays.
        guard [i.at != nil, i.file != nil, i.back].filter({ $0 }).count == 1 else { return nil }
        if let at = i.at {
            let m = [k.minute(at)], zone = c.timeZone.identifier
            switch i.every {
            case nil: guard at > now else { return nil }; p.rhythm = Rhythm(unit: .once, start: at, zone: zone)
            case "hour": p.rhythm = Rhythm(unit: .hours, start: at)
            case "day": p.rhythm = Rhythm(unit: .days, times: m, start: at, zone: zone)
            case "weekday": p.rhythm = Rhythm(unit: .days, weekdays: [2, 3, 4, 5, 6], times: m, start: at, zone: zone)
            case "week": p.rhythm = Rhythm(unit: .weeks, weekdays: [PlanClock.weekday(k.day(at))], times: m, start: at, zone: zone)
            default: return nil
            }
        } else if let f = i.file { p.rhythm = Rhythm(unit: .event, event: .init(kind: .file, what: (f as NSString).abbreviatingWithTildeInPath)) }
        else { p.rhythm = Rhythm(unit: .event, event: .init(kind: .back)) }
        if p.rhythm.unit == .event, i.every == nil { p.left = 1 }
        if let t = i.notBefore, t > now { p.skip = t.addingTimeInterval(-1) }
        p.missed = PlanWords.missed(task, p.rhythm)
        return p
    }
    /// At the start of Claude9, after `Unfinished.shared.start()`, on a background thread. First onto the new list, then off the
    /// old one: closed in between, one is on both, and is found by its task and time.
    static func carryOver(_ b: PlanBook = .shared) {
        for i in Unfinished.shared.all {
            guard let p = carried(i) else { continue }
            if b.all.contains(where: { $0.task == p.task.trimmingCharacters(in: .whitespacesAndNewlines) && $0.rhythm == p.rhythm }) || (try? b.add(p)) != nil { Unfinished.shared.drop(i.id) }
        }
    }
}
