import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Working where the person can see it: the app comes to the front, the real pointer goes to the control and presses
/// it, the real keyboard types. Typed commands work this way unless the person has switched it off; other MCP clients
/// ask for it with foreground: true.
///
/// The person always comes first: while they use the keyboard or the pointer Claude waits, and goes on when they stop.
enum Hands {
    /// The person's switch ("Work Where I Can See It" in the menu).
    static var visible: Bool {
        get { !UserDefaults.standard.bool(forKey: "workHidden") }
        set { UserDefaults.standard.set(!newValue, forKey: "workHidden") }
    }
    private static let forced = testSwitch("CLAUDE9_HANDS")

    /// Whether this call works with the real pointer and keyboard.
    static func on(_ a: [String: Any], _ c: Ctx) -> Bool {
        if a["foreground"] != nil { return flag(a["foreground"]) }
        guard c.conn.role == "agent" || c.conn.isListener else { return false }
        if let forced { return forced == "1" }
        return !testMode && visible
    }

    // MARK: who has the wheel

    private static let lock = NSLock()
    private static var left: CGPoint?               // where Claude left the pointer
    private static var _takeover: String?

    /// The pointer is not where Claude left it: the person has moved it.
    static var pointerTaken: Bool {
        lock.lock(); let p = left; lock.unlock()
        guard let p else { return true }
        let q = HID.pointer
        return hypot(p.x - q.x, p.y - q.y) > 8
    }
    private static func leave(_ p: CGPoint?) { lock.lock(); left = p; lock.unlock() }

    /// What Claude should know about the person having taken over since it was last told. Asked once.
    static func takeover() -> String? { lock.lock(); defer { _takeover = nil; lock.unlock() }; return _takeover }

    /// How much of a text was there when the person interrupted its typing. Asked once.
    static func partly() -> String? { lock.lock(); defer { _partly = nil; lock.unlock() }; return _partly }
    static func partly(_ i: Int, of n: Int) { lock.lock(); _partly = "\(i) of the \(n) characters of that text had been typed by then."; lock.unlock() }
    private static var _partly: String?

    /// The person has used the Mac while Claude was held.
    static func used(for secs: Double) {
        lock.lock(); _takeover = "The user paused you for \(max(1, Int(secs))) s and used the Mac themselves in between."; lock.unlock()
    }

    /// Waits until the person is not using the keyboard or the pointer.
    static func waitForWheel(_ cancelled: () -> Bool) throws {
        try Hold.pass(cancelled)
        let t0 = nowNs(), front = Engine.shared.frontPid, secret = IsSecureEventInputEnabled()
        var told = false, wrote = false
        while true {
            if Safety.shared.stopped { throw C9Error(stopText) }
            if ScreenLock.lockedNow { throw C9Error(ScreenLock.refusal) }
            if cancelled() { throw C9Error("cancelled") }
            // Whoever is writing in Claude9's own field keeps the keyboard until the words are sent: an app that came to
            // the front now would get the rest of them.
            let writing = uiEnabled && Island.writing
            // The longer they have been at it, the longer a pause has to be before it means that they are done. A password
            // field that they have just gone into is theirs until they leave it.
            let used = msSince(t0) / 1000, pause = !told || wrote ? 0.3 : used < 4 ? 1.0 : used < 15 ? 1.8 : 3.0
            if !writing, Activity.takenAge > pause, !Activity.buttonHeld, secret || used > 180 || !IsSecureEventInputEnabled() { break }
            if used > (writing ? 180 : 900) {
                throw C9Error(writing ? "Not done: the user is writing in Claude9's own field right now, and this step would have taken their keyboard away. What they write reaches you when they send it; go on then."
                                      : "Not done: the user has been using the Mac themselves for a quarter of an hour. Hand over with {\"yours\":…} if they are doing something you wait for; otherwise ask whether to go on.")
            }
            if !told, msSince(t0) > 200 { told = true; wrote = writing; Island.step(writing ? "You’re writing. I’ll wait…" : "You have it. I’ll carry on when you pause…") }
            usleep(12_000)
        }
        guard told else { return }
        leave(nil)
        if wrote { return }         // they only wrote to Claude: nothing on the screen has changed by it
        let now = Engine.shared.frontPid
        lock.lock()
        _takeover = "The user used the Mac themselves for \(max(1, Int(msSince(t0) / 1000))) s in between"
            + (now != front ? " and switched to \(appName(now))" : "") + "."
        lock.unlock()
    }

    // MARK: finding

    /// What a step points at. A control named by its words may still be on its way (a page is loading, a window
    /// opens): it is looked for again for a moment before the answer is "there is none". `look`: nothing will be done to it.
    static func find(_ a: [String: Any], base: pid_t, _ c: Ctx, look: Bool = false) throws -> Resolved? {
        // The person finishes first: what is looked up after that is not changed by them any more.
        if !look, ["id", "label", "x"].contains(where: { a[$0] != nil }) { try waitForWheel(c.cancelled) }
        let t0 = nowNs(), patience = num(a["patience_ms"]) ?? 2500
        var looked = false
        while true {
            do { return try resolve(a, base: base, c) }
            catch let e as C9Error {
                guard let label = a["label"] as? String, e.msg.hasPrefix("No control") || e.msg.contains("not answering") else { throw e }
                if let hit = menuItem(label, base) { return hit }
                // No control has that name. It may be written in the picture: apps that draw their own content name nothing.
                if !looked, msSince(t0) > 250 {
                    looked = true
                    // (When only a part of the window was read, nothing but that very name will do: “Save” is also written in “Save as Draft”.)
                    let part = e.msg.hasPrefix("No control named exactly")
                    if let el = Page.find(label, base, controls: part) { return Resolved(el: el, id: nil, point: nil, host: base) }       // further down on the page: it is scrolled to
                    if !part, let w = try Senses.find(label, base) { return Resolved(el: nil, id: nil, point: w.at, host: base, words: w.words) }
                }
                if msSince(t0) > patience { throw C9Error(e.msg + similar(to: label, base, c)) }
                try stillAllowed(c)
                usleep(60_000)
            }
        }
    }

    /// The menus along the top of the screen belong to the app but not to its window.
    private static func menuItem(_ label: String, _ pid: pid_t) -> Resolved? {
        guard let bar = axElement(appElement(pid), "AXMenuBar"), let items = axAttr(bar, "AXChildren") as? [AXUIElement] else { return nil }
        for i in items where axString(i, "AXTitle")?.lowercased() == label.lowercased() { return Resolved(el: i, id: nil, point: nil, host: pid) }
        return nil
    }

    /// Names on the screen that come close to one that was not found.
    private static func similar(to label: String, _ pid: pid_t, _ c: Ctx) -> String {
        let words = Set(label.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 })
        guard !words.isEmpty else { return "" }
        let s = Engine.shared.see(pid: pid).0
        let near = s.nodes.filter { n in !n.label.isEmpty && words.contains { n.fullLabel.lowercased().contains($0) } }.prefix(5)
        near.forEach { c.conn.didShow($0) }         // their numbers are good from now on
        return near.isEmpty ? "" : " Close to it: " + near.map { "\($0.id) “\(clean($0.label, 50))”" }.joined(separator: ", ") + "."
    }

    /// The app that has the keyboard: the one in front, or a panel over it such as Spotlight.
    private static func keyboardPid(_ base: pid_t) -> pid_t {
        if case .element(let app) = axLookup(systemWide, "AXFocusedApplication") {
            let p = axPid(app)
            if p != 0, p != getpid() { return p }
        }
        return base
    }

    private static func bring(_ pid: pid_t, _ c: Ctx) throws {
        try mayAct(pid)                 // the person may have shut it since the step began, while a question was open
        // Menu bar items and panels of macOS belong to programs that cannot come to the front, and need not.
        if isRegularApp(pid) { try Foreground.bring(pid, cancelled: c.cancelled) } else { try waitForWheel(c.cancelled) }
    }
    /// The same for keys that go to whatever has the keyboard: when the person has the Mac just now, that must be the same afterwards.
    private static func bringKeys(_ pid: pid_t, _ c: Ctx, _ nothing: String) throws {
        let theirs = Hold.blocks || uiEnabled && Island.writing || Activity.takenAge < 0.3 || Activity.buttonHeld
        let was = theirs ? focusOf(pid) : .none
        try bring(pid, c)
        if case .element(let e, let i) = was, case .element(let now, let j) = focusOf(pid), !CFEqual(now, e) || j.label != i.label {
            throw C9Error("Not done: the user has used the Mac in between, and the keyboard is somewhere else now. \(nothing) Look before you go on.")
        }
    }
    /// In the middle of a step that presses keys: waits while the person holds Claude or writes to it, and then the keyboard
    /// goes back to `pid`. When they have used a pause for something of their own, the step ends: the keys would land somewhere else.
    private static func goOn(_ pid: pid_t, _ uses: Int, _ sofar: String, _ c: Ctx) throws {
        guard Hold.blocks || uiEnabled && Island.takesKeys || Hold.uses != uses else { return }
        try Hold.pass(c.cancelled)
        if Hold.uses != uses { throw C9Error("Stopped: the user paused you here and used the Mac themselves in between. \(sofar) Look before you go on.") }
        try bring(pid, c)
        try realKeyboardReady(pid, c, sofar)
    }

    // MARK: getting to a control

    /// The part of a control that can be seen.
    private static func seen(_ el: AXUIElement, _ id: Int?) -> CGRect? {
        guard let f = axFrame(el), f.width > 0, f.height > 0 else { return nil }
        if let id, let m = Engine.shared.meta(id: id), m.frame == f, m.visible.width >= 3, m.visible.height >= 3 { return onScreen(m.visible) }
        var r = f, cur = el
        for _ in 0..<40 {
            guard let p = axElement(cur, "AXParent") else { break }
            let role = axString(p, "AXRole") ?? ""
            if role == "AXApplication" { break }
            if role == "AXScrollArea" || role == "AXWebArea" || role == "AXWindow" || role == "AXSheet", let pf = axFrame(p) {
                r = r.intersection(pf)
                if r.isNull { return .zero }
            }
            if role == "AXWindow" { break }
            cur = p
        }
        return onScreen(r)
    }

    private static func onScreen(_ r: CGRect) -> CGRect {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &n) == .success, n > 0 else { return r }
        let parts = ids.prefix(Int(n)).map { CGDisplayBounds($0).intersection(r) }.filter { !$0.isNull }
        return parts.max { $0.width * $0.height < $1.width * $1.height } ?? .zero
    }

    /// The frame of `el` once it stands still: a page may glide for half a second to what it was asked to show.
    @discardableResult
    private static func atRest(_ el: AXUIElement) -> CGRect? {
        var was = axFrame(el)
        for _ in 0..<12 {
            usleep(70_000)
            let now = axFrame(el)
            guard let a = was, let b = now, abs(a.minX - b.minX) + abs(a.minY - b.minY) > 2 else { return now }
            was = now
        }
        return was
    }

    /// Brings a control into view when it is scrolled away, and says where it can be seen.
    private static func reveal(_ el: AXUIElement, _ id: Int?, _ pid: pid_t, _ c: Ctx) throws -> CGRect {
        guard var r = seen(el, id) else { throw gone(pid) }
        func enough(_ r: CGRect) -> Bool { r.width >= 3 && r.height >= 3 }
        if enough(r) { return r }
        if axActions(el).contains("AXScrollToVisible") {
            let was = axFrame(el)
            _ = perform(el, "AXScrollToVisible")
            let t0 = nowNs()
            while msSince(t0) < 260, axFrame(el) == was { usleep(8000) }
            atRest(el)
            try bring(pid, c)           // (the person may have taken the pointer in the meantime)
            r = seen(el, nil) ?? r
            if enough(r) { return r }
        }
        for _ in 0..<5 {        // by the wheel, as a person would
            try stillAllowed(c)
            guard let area = scrollArea(from: el), let af = seen(area, nil), enough(af), let f = axFrame(el) else { break }
            let dy = f.midY < af.minY ? af.midY - f.midY : f.midY > af.maxY ? af.midY - f.midY : 0
            let dx = f.midX < af.minX ? af.midX - f.midX : f.midX > af.maxX ? af.midX - f.midX : 0
            if dx == 0 && dy == 0 { break }
            guard try move(to: af.center, "scrolling", pid, c) else { continue }
            try clear(af.center)
            try HID.scroll(dx: Int32(max(-4000, min(4000, dx))), dy: Int32(max(-4000, min(4000, dy))))
            usleep(70_000)
            atRest(el)
            r = seen(el, nil) ?? r
            if enough(r) { return r }
        }
        throw C9Error("Not done: that control is not visible and could not be scrolled into view. Look at the screen again.")
    }

    /// The pointer goes to `p`, the pet with it. False when the person took the pointer on the way, or made Claude hold still.
    static func move(to p: CGPoint, _ caption: String, _ pid: pid_t, _ c: Ctx) throws -> Bool {
        Island.letPass(p)           // whatever comes next there: a click, the wheel, the start of a drag
        let from = HID.pointer
        Companion.shared.ride(to: p, caption, over: HID.time(for: hypot(p.x - from.x, p.y - from.y)))
        DispatchQueue.main.async { if pid != 0 { Island.shared.works(in: pid) } }
        if try HID.glide(to: p), !Hold.blocks { leave(p); return true }
        leave(nil)
        try waitForWheel(c.cancelled)
        return false
    }

    /// Goes there and clicks, starting again when the person takes the pointer on the way.
    private static let pressLock = NSLock()
    private static var _press: CGPoint?, _pressAt: UInt64 = 0
    /// Where the pointer has last clicked, and when.
    static var lastPress: CGPoint? {
        get { pressLock.lock(); defer { pressLock.unlock() }; return _press }
        set { pressLock.lock(); _press = newValue; _pressAt = nowNs(); pressLock.unlock() }
    }
    static var pressedAt: UInt64 { pressLock.lock(); defer { pressLock.unlock() }; return _pressAt }

    /// Right before the pointer does something at `p`: nothing goes through a question or the field that the person has open.
    private static func clear(_ p: CGPoint) throws {
        if Island.blocks(p) { throw C9Error("Not done: the field that the user has open (or a question to them) is over that point. Take a place below it, or try again later.") }
    }

    /// After a wait: what the pointer meets at `p` is still `el` (nil: nothing had a name there, and no button has come up).
    private static func stands(_ el: AXUIElement?, at p: CGPoint, _ pid: pid_t) throws {
        guard case .element(let h) = try frontHit(p, pid) else { return }
        if el.map({ !sameControl(h, $0) }) ?? buttonRoles.contains(elInfo(h).role) { throw C9Error("Not done: \(describe(elInfo(h), pid: pid)) is at that place now. Look again.") }
    }

    /// The control that was judged, and what was judged. When the person was asked about it: the words of its row, and whether it `isAlone`.
    private typealias Judged = (el: AXUIElement, info: ElInfo, risks: [Risk], row: String?, alone: Bool)

    /// The pointer takes a moment to get to `p`, and a list can move up meanwhile, or a dialog open: another button than the one that
    /// was judged does not get the click. `met`: what was there before, `own`: the button around that. Returns what the answer has to add.
    private static func landed(at p: CGPoint, on met: AXUIElement?, _ was: Judged?, _ own: (el: AXUIElement, info: ElInfo)?, _ pid: pid_t) throws -> String {
        guard case .element(let h) = try frontHit(p, pid) else { return "" }
        let same = met.map { CFEqual(h, $0) } ?? false, aim = own ?? was.map { ($0.el, $0.info) }
        guard let (e, b) = same ? aim.map({ ($0.el, elInfo($0.el)) }) : button(around: h), b.ok else { return "" }
        let renamed = b.label != was?.info.label && b.label != aim?.info.label, it = same || !renamed && aim.map { sameControl(h, $0.el) } ?? false
        // A card can show a button of its own as soon as the pointer is over it: “Play” on the cover of an album.
        if renamed, !same, let was, innerButton(h, in: own?.el ?? (["AXImage", "AXStaticText"].contains(was.info.role) ? was.info.parent : nil) ?? was.el) != nil,
           innerRisk(e, b, pid, judged: was.risks) == nil {
            try ClaudeApps.mayPress(pid, e, b)
            return ", but on \(describe(b, pid: pid)), which has just come up there"
        }
        // The same button can be another one by now as well: “Next” is “Pay now” on the next page.
        var other = renamed && (!same || buttonRoles.contains(b.role) && labelRisk(b.label) != nil)
        // (One of the same name is as a rule the one that was judged, made anew by the page; in a dialog that has just opened it is not.)
        if !renamed, !it, let a = aim.flatMap({ axElement($0.el, "AXTopLevelUIElement") }), let t = axElement(h, "AXTopLevelUIElement") { other = !alike(a, t) }
        guard other || was?.row.map({ rowText(h) != $0 || !it && $0.isEmpty && was?.alone != true }) ?? false else { return "" }
        throw C9Error("Not done: \(renamed ? "" : "another ")\(describe(b, pid: pid)) has just come up at that place. Look again.")
    }

    /// `still`: throws when what was judged is not there any more. The person may have scrolled, or gone somewhere else.
    @discardableResult
    private static func press(at p: CGPoint, _ caption: String, button: String, count: Int, _ pid: pid_t, _ c: Ctx,
                              met: AXUIElement?, _ was: Judged?, from: CGRect? = nil, still: () throws -> Void) throws -> String {
        // (Looked for now: a picture in a button can be made anew as soon as the pointer is there.)
        let own = was.map { buttonRoles.contains($0.info.role) } ?? true ? nil : met.flatMap { Self.button(around: $0) }
        var p = p, at = from ?? was.flatMap { axFrame($0.el) }, why = "the user kept moving the pointer", waited = false
        for _ in 0..<4 {
            if try move(to: p, caption, pid, c) {
                // A list that still glides, or a page that is still being laid out, has taken it away from under the pointer: after it.
                if let was, let old = at, old.contains(p), let f = axFrame(was.el), !f.contains(p) || !waited && abs(f.minX - old.minX) + abs(f.minY - old.minY) > 10 {
                    let now = atRest(was.el) ?? f, t0 = nowNs()
                    try bring(pid, c)           // the person may have taken the pointer, or made Claude hold still, while it waited
                    if msSince(t0) > 50 { try still() }
                    if !now.contains(p), now.size == old.size {
                        p.x += now.minX - old.minX; p.y += now.minY - old.minY
                        if case .element(let h) = try frontHit(p, pid), !sameControl(h, was.el) { throw C9Error("Not done: \(describe(was.info, pid: pid)) has just moved away, and something else lies there. Look again.") }
                    }
                    at = now; waited = true; why = "\(describe(was.info, pid: pid)) kept moving"
                    continue
                }
                try clear(p)
                let note = try landed(at: p, on: met, was, own, pid)
                lastPress = p
                Engine.shared.markAction(pid)           // what the app showed while it came to the front is not what this click does
                try HID.click(at: p, button: button, count: count)
                Engine.shared.willBring()           // (it may open a window, perhaps on another desktop)
                Companion.shared.tap(at: p)
                return note
            }
            try bring(pid, c)
            try still()
        }
        throw C9Error("Not done: \(why).")
    }

    // MARK: click

    static func click(_ a: [String: Any], _ c: Ctx) throws -> String {
        let base = try targetPid(a, c)
        try mayRead(base)
        guard let t = try find(a, base: base, c) else { throw C9Error("click needs id, label, or x and y.") }
        let button = (a["button"] as? String) == "right" ? "right" : "left", count = min(max(int(a["count"]) ?? 1, 1), 3)
        let pid = t.host
        try begin(pid, a)
        defer { Engine.shared.didAct(pid) }
        let verb = count >= 2 ? "double-clicked" : button == "right" ? "right-clicked" : "clicked"

        var el = t.el, info: ElInfo?
        if el == nil, let p = t.point {
            // A point from a picture: whatever the screen shows there.
            if isRegularApp(pid) { try bring(pid, c) }
            if case .element(let h) = try frontHit(p, pid) { el = h }
        }
        if let e = el {
            let i = elInfo(e)
            if i.ok { info = i } else if t.point == nil { throw gone(pid) } else { el = nil }
        }
        if let id = t.id, a["id"] != nil, let info { try checkSame(id, info, c) }
        if let e = el, let i = info, !i.enabled, t.point == nil, pressedByName.contains(i.role) {
            // It may come alive in a moment, once what was typed has been looked at.
            let t0 = nowNs()
            while msSince(t0) < 900, !elInfo(e).enabled { try stillAllowed(c); usleep(40_000) }
            let now = elInfo(e)
            if !now.enabled { throw C9Error("Not done: \(describe(i, pid: pid)) is greyed out right now. Something it needs is still missing. (If it does not look grey in a picture, click it there with [x,y].)") }
            if now.role != i.role || now.label != i.label { throw C9Error("Not done: \(describe(i, pid: pid)) was greyed out, and in its place is \(describe(now, pid: pid)) now. Go by the new list.") }
        }
        let what = t.words.map { "the words “\(clean($0, 50))” in \(appName(pid))" } ?? info.map { describe($0, pid: pid) } ?? "a spot in \(appName(pid))"
        try ClaudeApps.mayPress(pid, el, info)
        var risks: [Risk] = [], paste = false
        // Words from the picture are the name of what is pressed there: a drawn “Send” sends as well as a real one.
        if let w = t.words, let r = writtenRisk([w, a["label"] as? String ?? ""], pid, el) { risks.append(r) }
        if let el, let info {
            if pastes(el, info) { try requireNonSecureFocus(pid); try KeptOut.mayTake(c, pasting: true); paste = true }
            if let r = elementRisk(el, info) { risks.append(r) }
            if let r = try foreignRisk(el, host: pid) { risks.append(r) }
        }
        if let r = appRisk(pid, .press, info) { risks.append(r) }
        if paste { risks += pastedRisks(pid) }
        // (While their words are weighed a list can move on just as well as while a question is open.)
        let early = !risks.isEmpty && Permit.shared.waits ? el.map(rowText) ?? "" : nil
        let willAsk = !Safety.shared.open(risks).isEmpty || Safety.shared.confirmAll, rows = willAsk || early != nil
        let row = early ?? (willAsk ? el.map(rowText) ?? "" : ""), clip = NSPasteboard.general.changeCount
        /// The answer may have taken a while, or the person has used the Mac in between: it is still the same thing, or nothing is done.
        func same() throws {
            try stillWritten(t, base)
            if let e = el, let was = info {
                let now = elInfo(e)
                guard now.ok else { throw gone(pid) }
                if now.role != was.role || now.label != was.label || now.value != was.value || rows && rowText(e) != row { throw C9Error("Not done: that control has changed in the meantime. Go by the new list.") }
                // Not sameControl here: a button that came up inside the group that was judged would pass for it.
                if let p = t.point, case .element(let h) = try frontHit(p, pid), !alike(e, h) || rows && rowText(h) != row { throw C9Error("Not done: something else is at that point now. Go by the new list.") }
            } else if let p = t.point { try stands(nil, at: p, pid) }
        }
        let asked = try Safety.shared.gate("click \(what)\(row.isEmpty ? "" : ", in the row “\(row)”")", risks: risks, cancelled: c.cancelled, shown: paste && willAsk ? clipboardPreview() : nil, inside: { inDialog(el) }, on: { el.map(pageOf) ?? "" != "" })
        let t0 = nowNs()
        try bring(pid, c)
        if asked || msSince(t0) > 300 { try same() }
        if asked, paste {
            try requireNonSecureFocus(pid)
            if NSPasteboard.general.changeCount != clip { throw C9Error("Not done: the clipboard changed while the question was open.") }
        }

        let caption = (a["what"] as? String).map { clean($0, 30) } ?? shortCaption("click", info)
        let judged: Judged? = el.flatMap { e in info.map { (e, $0, risks, rows ? row : nil, rows && isAlone($0, pid)) } }
        if let p = t.point {
            let note = try press(at: p, caption, button: button, count: count, pid, c, met: el, judged, still: same)
            return done("\(verb) \(what)\(note)")
        }
        guard let el, let info else { throw gone(pid) }
        let r = try reveal(el, t.id, pid, c), all = axFrame(el)
        if msSince(t0) > 300 { try same() }
        // The middle first. Where something lies over it, another part of the control may be free.
        var aim: CGPoint?, met: AXUIElement?, over: (AXUIElement, ElInfo)?, inside: (ElInfo, Risk)?, inner = ""
        for k in [(0.5, 0.5), (0.2, 0.5), (0.8, 0.5), (0.5, 0.22), (0.5, 0.78)] {
            let q = CGPoint(x: r.minX + r.width * k.0, y: r.minY + r.height * k.1)
            guard let hit = try? frontHit(q, pid) else { continue }          // another app's window is on top there
            if case .element(let h) = hit {
                if sameControl(h, el) {
                    // "Delete" in the middle of a comment would get the click, and nobody has asked for that: another spot.
                    if let (b, i) = innerButton(h, in: el) {
                        try ClaudeApps.mayPress(pid, b, i)
                        if let r = innerRisk(b, i, pid, judged: risks) { inside = (i, r); continue }
                        inner = ", but on \(describe(i, pid: pid)) inside it"
                    }
                    aim = q; met = h; break
                }
                if over == nil { over = (h, elInfo(h)) }
            } else { aim = q; break }                                        // the app does not say: its window is on top there
        }
        if let aim {
            let note = try press(at: aim, caption, button: button, count: count, pid, c, met: met, judged, from: all) {
                try same()
                if case .element(let h) = try frontHit(aim, pid), met.map({ !alike($0, h) }) ?? !sameControl(h, el) { throw C9Error("Not done: \(what) is not at its place any more. Look again.") }
            }
            return done("\(verb) \(what)\(note.isEmpty ? inner : note)") + t.note
        }
        if let (i, r) = inside { throw C9Error("Not done: \(describe(i, pid: pid)) lies in the middle of \(what), and \(r.why). Click that one by its own name or number if you mean it.") }
        // Covered: the control's own action reaches it all the same.
        if try !move(to: r.center, caption, pid, c) { try same() }
        try stillAllowed(c)
        if let how = axClick(el, info, button: button, count: count) {
            Companion.shared.tap(at: r.center)
            return done("\(how) \(what)") + t.note
        }
        guard let (h, i) = over, i.ok else { throw C9Error("Not done: another window lies over \(what). Move or close it first.") }
        if let r = elementRisk(h, i) { throw C9Error("Not done: \(describe(i, pid: pid)) lies over \(what), and \(r.why).") }
        func on() throws { guard case .element(let now) = try frontHit(r.center, pid), alike(now, h) else { throw C9Error("Not done: something else is at that point now. Look again.") } }
        try on()                // (it may have been met at another part of the control only)
        try press(at: r.center, caption, button: button, count: count, pid, c, met: h, (el, info, risks, nil, false), still: on)
        return done("\(verb) at \(what), where \(describe(i, pid: pid)) lies on top")
    }

    // MARK: type

    /// The button that a click on `h` would press: itself, or one that it sits in. (In a field a click only sets the cursor.)
    private static func button(around h: AXUIElement) -> (el: AXUIElement, info: ElInfo)? {
        var cur = h, found: (AXUIElement, ElInfo)?
        for _ in 0..<12 {
            let i = elInfo(cur)
            if textRoles.contains(i.role) { return nil }
            if found == nil, buttonRoles.contains(i.role) { found = (cur, i) }
            guard let p = i.parent else { break }
            cur = p
        }
        return found
    }

    /// Pages that are one large text or drawing surface: the keyboard goes to the page itself, not to a field.
    private static let pageEditors = ["google docs", "google sheets", "google slides", "docs.google", "figma", "notion", "canva", "miro", "excalidraw",
                                      "tldraw", "word", "excel", "powerpoint", "onenote", "overleaf", "vscode", "codespace", "replit"]

    static func type(_ a: [String: Any], _ c: Ctx) throws -> String {
        guard let raw = a["text"] as? String else { throw C9Error("type needs text.") }
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\t", with: "    ")
        if let p = keyTextProblem(text.replacingOccurrences(of: "\n", with: "")) { throw C9Error("Not typed: the text contains \(p). Use key for keys.") }
        let enter = flag(a["enter"]), replace = flag(a["replace"])
        let base = try targetPid(a, c)
        try mayRead(base)
        let t = try find(a, base: base, c)
        var pid = t?.host ?? base
        if t == nil, a["app"] == nil { pid = keyboardPid(base) }
        try begin(pid, a)
        defer { Engine.shared.didAct(pid) }
        let password = C9Error("Not done: this is a password field. Claude9 does not type passwords; ask the user to type it themselves.")

        // 1. The cursor goes where the text is to go.
        var named: ElInfo?
        if let t {
            var el = t.el, spot = t.point, all: CGRect?
            if el == nil, let p = t.point { try bring(pid, c); if case .element(let h) = try frontHit(p, pid) { el = h } }
            if let e = el {
                let i = elInfo(e)
                guard i.ok else { throw gone(pid) }
                if i.secure { throw password }
                if let id = t.id, a["id"] != nil { try checkSame(id, i, c) }
                if buttonRoles.contains(i.role), i.role != "AXPopUpButton" { throw C9Error("Not done: \(describe(i, pid: pid)) is not a text field. Click it instead.") }
                named = i
                func same() throws { if elInfo(e).label != i.label { throw C9Error("Not done: \(describe(i, pid: pid)) has become something else in the meantime. Nothing was typed. Look again.") } }
                let t0 = nowNs()
                try bring(pid, c)
                if spot == nil { spot = try reveal(e, t.id, pid, c).center; all = axFrame(e) }
                if msSince(t0) > 300 { try same() }
                let has = textRoles.contains(i.role) && axBool(e, "AXFocused")
                if !has, let p = spot {
                    let hit = try? frontHit(p, pid), had = focusOf(pid)
                    var kept = false, met: AXUIElement?, covered = hit == nil         // (nil: another app's window is on top there)
                    if case .element(let h)? = hit { met = h; covered = !sameControl(h, e) || innerButton(h, in: e) != nil }
                    if covered, textRoles.contains(i.role), axSet(e, "AXFocused", kCFBooleanTrue) {
                        kept = true
                        _ = try move(to: p, "type", pid, c)          // covered: it takes the keyboard without a click
                    } else {
                        if hit == nil { _ = try frontHit(p, pid) }
                        // The click is only to put the cursor there: it must not press a button inside a group, or around a text.
                        if case .element(let h)? = hit, let b = button(around: h)?.info, b.role != "AXPopUpButton" { throw C9Error("Not done: \(describe(b, pid: pid)) is there, not a text field. Click it instead.") }
                        try press(at: p, shortCaption("type in", i), button: "left", count: 1, pid, c, met: met, (e, i, [], nil, false), from: all) { try same(); try stands(e, at: p, pid) }
                    }
                    let t0 = nowNs()
                    while msSince(t0) < 500, textRoles.contains(i.role), !axBool(e, "AXFocused") { usleep(8000) }
                    // It did not take the keyboard (it is greyed out, or a dialog lies over it) and another field has kept it: the text would go there.
                    if textRoles.contains(i.role), case .element(let f, let j) = focusOf(pid), textRoles.contains(j.role), !sameControl(f, e) {
                        if case .element(let was, _) = had, CFEqual(was, f) { kept = true }
                        if kept { throw C9Error("Not done: \(describe(i, pid: pid)) did not take the keyboard, which is in \(describe(j, pid: pid)) still. Nothing was typed. Look again.") }
                    }
                    // Added text goes at the end of what is there. An address or search field replaces it, as it does for a person.
                    let look = (i.label + " " + (axString(e, "AXPlaceholderValue") ?? "")).lowercased()
                    if !replace, textRoles.contains(i.role), !["address", "search", "url", "location"].contains(where: look.contains) { caretToEnd(e, onlyIfAllSelected: false) }
                }
            } else if let p = spot {
                try bring(pid, c)
                try press(at: p, "type here", button: "left", count: 1, pid, c, met: nil, nil) { try stands(nil, at: p, pid) }
                usleep(120_000)
            }
        } else { try bringKeys(pid, c, "Nothing was typed.") }

        // 2. Where the keyboard really is now decides what may happen.
        if IsSecureEventInputEnabled() { throw C9Error(secureInputRefusal) }
        try realKeyboardReady(pid, c)
        if IsSecureEventInputEnabled() { throw C9Error(secureInputRefusal) }
        let uses = Hold.uses
        let focus = try requireNonSecureFocus(pid)
        let page = windowOf(focus?.0, pid: pid).flatMap { axString($0, "AXTitle") } ?? ""
        if let (_, f) = focus, !textRoles.contains(f.role) {
            if buttonRoles.contains(f.role) { throw C9Error("Not done: the keyboard is on \(describe(f, pid: pid)), not in a text field. Nothing was typed. Say which field with into.") }
            if isBrowser(pid), f.role == "AXWebArea" || named != nil, text.count > 1, !pageEditors.contains(where: page.lowercased().contains) {
                throw C9Error("Not done: no text field on the page has the keyboard, so letters would act as the page's shortcuts. Nothing was typed. Say which field with into, or look.")
            }
        }
        let field = focus?.0, fieldInfo = focus?.1
        let place = fieldInfo.map { describe($0, pid: pid) } ?? appName(pid)
        try ClaudeApps.mayType(pid)
        var risks: [Risk] = []
        if enter, let r = keyRisk(code: 36, flags: [], name: "return", pid: pid, target: field) { risks.append(r) }
        if let field, let r = try foreignRisk(field, host: pid) { risks.append(r) }
        if let r = appRisk(pid, .type, fieldInfo) { risks.append(r); if r.kind == .shell { risks += commandRisks(text, app: pid, field: fieldInfo?.label ?? "") } }
        // (With Return all of the field goes out, also what the person writes there while their words are weighed or a question is open.)
        let had = enter && !replace && !risks.isEmpty && (Permit.shared.waits || Safety.shared.confirmAll || !Safety.shared.open(risks).isEmpty) ? field.flatMap { axString($0, "AXValue") } : nil
        // Whoever says yes has to know that what is there now goes away.
        let willAsk = !Safety.shared.open(risks).isEmpty || Safety.shared.confirmAll
        let size = willAsk && replace ? field.flatMap { axString($0, "AXValue") }.map { " (now \($0.count) characters)" } ?? "" : ""
        let waited = try Safety.shared.gate("\(!replace ? "type into" : text.isEmpty ? "delete all text in" : "replace all text in") \(place)\(size)\(enter ? " and press Return" : "")", risks: risks, cancelled: c.cancelled, shown: text, inside: { inDialog(field) })
        try bring(pid, c)
        try realKeyboardReady(pid, c)
        // (In a chat the same field can belong to somebody else by now, and says so.)
        if let field, let (now, i) = try requireNonSecureFocus(pid), !sameControl(now, field) || CFEqual(now, field) && i.label != fieldInfo?.label { throw C9Error("Not done: the keyboard moved to another field meanwhile. Nothing was typed.") }
        if waited, let had, let field, axString(field, "AXValue") ?? had != had { throw C9Error("Not done: \(place) holds another text now than when this step began. Nothing was typed. Look again.") }
        Engine.shared.markAction(pid)           // what came up until now is not the echo of the text

        // 3. The text.
        if t == nil, let f = field.flatMap(axFrame), f.height < 400 { Companion.shared.show(at: CGPoint(x: min(f.midX, f.minX + 160), y: f.midY), "typing", in: pid) }
        let before = field.flatMap { axString($0, "AXValue") }
        let isText = fieldInfo.map { textRoles.contains($0.role) } ?? false
        if replace, isText || named != nil {
            try HID.key(code: KeyLayout.selectAllKey, flags: .maskCommand)
            if text.isEmpty { try HID.key(code: 51, flags: []) } else { usleep(15_000) }
        }
        var typed = false, home = isText ? focus : nil, broke = false
        /// Another text field that has the keyboard now, and not the text. (A line break can open one: a paragraph, the next cell.)
        func elsewhere() -> ElInfo? {
            guard let (f, was) = home, case .element(let now, let i) = focusOf(pid), strayed(now, i, from: f, was, text, pid) else { return nil }
            if broke { home = (now, i); broke = false; return nil }
            return i
        }
        // A long text goes in at once. The app may show it a moment later: typed as well, it would be there twice.
        if text.count > 1500, isText, let field, axSettable(field, "AXSelectedText"), axSet(field, "AXSelectedText", text as CFString),
           soon(within: 500, { let now = axString(field, "AXValue"); return now != before || replace && now == text }) { typed = true }
        if !typed {
            // Return sends in chats, and in many web pages: a line break inside the text is ⇧Return there.
            let soft: CGEventFlags = isChatApp(pid) || isBrowser(pid) ? .maskShift : []
            let front = Engine.shared.frontPid, keys = keyboardPid(pid)
            var looked = nowNs()
            func halt() -> String? {
                if c.cancelled() || c.conn.closed { return "cancelled" }
                if case .blocked(let why) = cachedPolicy(pid) { return why }
                if Engine.shared.frontPid != front { return "the user switched to \(appName(Engine.shared.frontPid)). Part of the text is there; look before you go on." }
                if IsSecureEventInputEnabled() { return "a password field has the keyboard now." }
                if msSince(looked) > 100 {
                    looked = nowNs()
                    if keyboardPid(pid) != keys { return "the keyboard went to another app. Part of the text is there; look before you go on." }
                    if let i = elsewhere() { return "the keyboard is in \(describe(i, pid: pid)) now. Part of the text is there; look before you go on." }
                }
                return nil
            }
            /// After the person has written in Claude9's own field, or held it: the keyboard goes back to where the text is.
            func again() throws {
                try goOn(pid, uses, "Part of the text is there.", c)
                try realKeyboardReady(pid, c, "Part of the text is there; look before you go on.")
                if let field, let (now, _) = try requireNonSecureFocus(pid), !sameControl(now, field) { throw C9Error("Stopped typing: the keyboard moved to another field meanwhile. Part of the text is there; look before you go on.") }
            }
            for (i, part) in text.components(separatedBy: "\n").enumerated() {
                if i > 0 {
                    if let why = halt() { throw C9Error(why == "cancelled" ? why : "Stopped typing: \(why)") }
                    if Hold.blocks || uiEnabled && Island.takesKeys { try again() }
                    try HID.key(code: 36, flags: soft); usleep(6000); broke = soft.isEmpty; partDone = partDone || broke
                }
                if !part.isEmpty { try HID.type(part, halt: halt, paused: { Hold.blocks || Island.writing }, again: again) }
            }
        }
        if !text.isEmpty, let field, let before, isText {
            let t0 = nowNs()
            var now = axString(field, "AXValue")
            while msSince(t0) < 400, now == before { usleep(8000); now = axString(field, "AXValue") }
            if now == before, before != text, !(replace && before == text) {
                // A cell of a sheet shows what is typed into it only after Return or Tab.
                if fieldInfo?.role == "AXCell" || NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.microsoft.Excel" {
                    return done("typed \(text.count) characters into \(place); a cell takes them over with Return or Tab")
                }
                return done("typed \(text.count) characters into \(place), but the field still shows what it did before")
            }
        }
        if !enter, !text.contains("\n") { Engine.shared.onlyTyped(pid) }          // the next step need not read the window again for it
        if enter {
            usleep(40_000)          // a list of suggestions opens or closes first
            try stillAllowed(c)
            try mayAct(pid)
            try goOn(pid, uses, "The text was typed; Return was not pressed.", c)
            try realKeyboardReady(pid, c, "The text was typed; Return was not pressed.")
            try ClaudeApps.mayType(pid, code: 36)
            let risk = keyRisk(code: 36, flags: [], name: "return", pid: pid)
            if risk != nil || !risks.isEmpty, let i = elsewhere() { throw C9Error("Return was not pressed: the keyboard is in \(describe(i, pid: pid)) now. The text was typed; look where it is.") }
            if let r = risk, !risks.contains(where: r.same) {
                let stays = keyboardStays(pid, sends: r.kind.whole == .send)
                try Safety.shared.gate("press Return in \(appName(pid))", risks: [r], cancelled: c.cancelled, shown: text)
                try bring(pid, c)
                try realKeyboardReady(pid, c, "The text was typed; Return was not pressed.")
                // What the person said yes to is still so, or nothing is pressed.
                if let now = keyRisk(code: 36, flags: [], name: "return", pid: pid), now != r, !risks.contains(now) { throw C9Error("Return was not pressed: \(now.why), which was not so when the question was asked. The text was typed.") }
                if !stays() { throw C9Error("Return was not pressed: \(keyboardChanged) The text was typed.") }
            }
            try HID.key(code: 36, flags: [])
        }
        return done("typed \(text.count) characters into \(place)\(enter ? " and pressed Return" : "")"
            + (focus == nil ? ", but \(place) names no control with the keyboard, so look whether the text is there" : ""))
    }

    // MARK: key

    static func key(_ a: [String: Any], _ c: Ctx) throws -> String {
        guard let combo = a["keys"] as? String else { throw C9Error("key needs keys.") }
        let (code, flags, name) = try parseCombo(combo)
        let n = min(max(int(a["repeat"]) ?? 1, 1), 100)
        let base = try targetPid(a, c)
        let pid = a["app"] == nil && c.conn.target == 0 ? keyboardPid(base) : base
        try begin(pid, a)
        defer { Engine.shared.didAct(pid) }
        let cmd = flags.contains(.maskCommand), ctrl = flags.contains(.maskControl), opt = flags.contains(.maskAlternate)
        try notOwnShortcut(code: code, combo, cmd: cmd, ctrl: ctrl, opt: opt)
        let printable = (name.count == 1 || name == "space") && !cmd && !ctrl
        let paste = isPaste(code: code, name: name, cmd: cmd, ctrl: ctrl)
        let shownKey = printable ? "a character key" : combo, times = n > 1 ? " ×\(n)" : ""
        try ClaudeApps.mayType(pid, code: code, name: name, flags: flags)
        try bringKeys(pid, c, "Nothing was pressed.")
        if printable || paste, IsSecureEventInputEnabled() { throw C9Error(secureInputRefusal) }
        try realKeyboardReady(pid, c, "Nothing was pressed.")
        let uses = Hold.uses
        if printable || paste {
            if IsSecureEventInputEnabled() { throw C9Error(secureInputRefusal) }
            try requireNonSecureFocus(pid)
            if paste { try KeptOut.mayTake(c, pasting: true) }
        }
        var risks: [Risk] = []
        if let r = keyRisk(code: code, flags: flags, name: name, pid: pid, times: n) { risks.append(r) }
        if printable || paste || code == 36 || code == 76, let r = appRisk(pid, .type, nil) { risks.append(r) }
        if paste { risks += pastedRisks(pid) }
        let stays = risks.isEmpty && !Safety.shared.confirmAll ? { true } : keyboardStays(pid, sends: risks.contains { $0.kind.whole == .send })
        let clip = NSPasteboard.general.changeCount
        let asked = try Safety.shared.gate("press \(shownKey)\(times) in \(appName(pid))", risks: risks, cancelled: c.cancelled,
                                           shown: Safety.shared.open(risks).isEmpty ? nil : printable ? "the key: \(combo)" : paste ? clipboardPreview() : nil)
        if asked {
            try bring(pid, c)
            try realKeyboardReady(pid, c, "Nothing was pressed.")
            // What the person said yes to is still so, or nothing is pressed.
            if let r = keyRisk(code: code, flags: flags, name: name, pid: pid, times: n), !risks.contains(r) { throw C9Error("Not done: \(r.why), which was not so when the question was asked. Nothing was pressed.") }
            if !stays() { throw C9Error("Not done: \(keyboardChanged) Nothing was pressed. Look again.") }
            if paste, NSPasteboard.general.changeCount != clip { throw C9Error("Not done: the clipboard changed while the question was open.") }
        }
        // Return, Space and Delete act on whatever has the keyboard, and one press can change what that is.
        let judged = n > 1 && [36, 76, 49, 51, 117].contains(Int(code))
        let typed = KeyLayout.text(for: name, flags)            // a character that the active layout has no key for
        Engine.shared.markAction(pid)
        for i in 0..<n {
            if i > 0 {
                partDone = true
                usleep(judged ? 30_000 : 9_000)
                try stillAllowed(c)
                try mayAct(pid)
                try goOn(pid, uses, "\(i) of \(n) presses were made.", c)
                if judged, let r = keyRisk(code: code, flags: flags, name: name, pid: pid, times: n), !risks.contains(r) {
                    throw C9Error("Stopped after \(i) of \(n) presses: \(r.why), which was not so when this step began.")
                }
            }
            if let typed { try HID.type(typed, halt: { nil }) } else { try HID.key(code: code, flags: flags) }
        }
        return done("pressed \(shownKey)\(times) in \(appName(pid))")
    }

    // MARK: scroll

    static func scroll(_ a: [String: Any], _ c: Ctx) throws -> String {
        guard let dir = a["direction"] as? String, ["up", "down", "left", "right"].contains(dir) else { throw C9Error("scroll needs direction: up, down, left or right.") }
        let base = try targetPid(a, c)
        try mayRead(base)
        let t = try find(a, base: base, c), pid = t?.host ?? base
        try begin(pid, a)
        defer { Engine.shared.didAct(pid) }
        try Safety.shared.gate("scroll \(dir) in \(appName(pid))", risks: [], cancelled: c.cancelled, inside: { inDialog(t?.el) || keyboardInDialog(pid) })
        try bring(pid, c)
        let across = dir == "left" || dir == "right"
        // The place to turn the wheel: what was named, else the largest scrolling part of the window.
        var area = scrollArea(from: t?.el)
        if area == nil, t?.point == nil { area = windowOf(t?.el, pid: pid).flatMap(mainScrollArea) }
        let view = area.flatMap { seen($0, nil) }.flatMap { $0.width > 20 && $0.height > 20 ? $0 : nil } ?? windowOf(t?.el, pid: pid).flatMap(axFrame).map(onScreen)
        guard var p = t?.point ?? t?.el.flatMap({ seen($0, t?.id) })?.center ?? view?.center else { throw C9Error("Not done: \(appName(pid)) shows no window to scroll.") }
        // Another part of the app can lie over the one that was named (an inspector, a side bar): the wheel would turn that.
        if let e = t?.el, t?.point == nil, let area, let v = seen(area, nil) {
            func free(_ q: CGPoint) -> Bool {
                guard let hit = try? frontHit(q, pid) else { return false }
                if case .element(let h) = hit { return sameControl(h, e) || sameControl(h, area) }
                return true
            }
            let spots = [p] + [(0.5, 0.5), (0.15, 0.5), (0.85, 0.5), (0.5, 0.15), (0.5, 0.85)].map { CGPoint(x: v.minX + v.width * $0.0, y: v.minY + v.height * $0.1) }
            guard let q = spots.first(where: free) else { throw C9Error("Not done: something else lies over that part of \(appName(pid)). Move or close it first.") }
            p = q
        }
        let here = HID.pointer
        if t == nil, let view, view.insetBy(dx: 12, dy: 12).contains(here), !Island.contains(here) { p = here }      // it is there already
        let visible = Double((across ? view?.width : view?.height) ?? 600)
        let far = num(a["pages"]).map { min(max($0, 0.05), 50) * visible * 0.86 } ?? Double(min(max(int(a["amount"]) ?? 5, 1), 400)) * 40
        let v = Int32(min(far, 60_000)) * (dir == "down" || dir == "right" ? -1 : 1)
        for _ in 0..<4 {
            guard try move(to: p, "scroll \(dir)", pid, c) else { try bring(pid, c); continue }
            try clear(p)
            Engine.shared.markAction(pid)
            try HID.scroll(dx: across ? v : 0, dy: across ? 0 : v)
            return done("scrolled \(dir) in \(appName(pid))")
        }
        throw C9Error("Not done: the user kept moving the pointer.")
    }

    // MARK: drag

    /// Picks something up at one place and lets go of it at another.
    static func drag(_ from: [String: Any], _ to: [String: Any], _ c: Ctx) throws -> String {
        let base = try targetPid(from, c)
        try mayRead(base)
        guard let a = try find(from, base: base, c), let b = try find(to, base: base, c) else { throw C9Error("drag needs a start and an end.") }
        try begin(a.host, from)
        defer { Engine.shared.didAct(a.host); Engine.shared.didAct(b.host) }
        try mayAct(b.host)
        try bring(a.host, c)
        func spot(_ r: Resolved) throws -> CGPoint { if let p = r.point { return p }; guard let e = r.el else { throw gone(r.host) }; return try reveal(e, r.id, r.host, c).center }
        let q = try spot(b), p = try spot(a)
        /// What was named, or what the app shows at the point.
        func thing(_ r: Resolved, _ at: CGPoint) -> ElInfo? {
            if let e = r.el { return elInfo(e) }
            if case .element(let h)? = try? frontHit(at, r.host) { return elInfo(h) }
            return nil
        }
        for (r, at) in [(a, p), (b, q)] where r.el != nil { _ = try frontHit(at, r.host) }       // not in a window of another app that lies there
        let item = thing(a, p), goal = thing(b, q)
        for (r, given, i) in [(a, from, item), (b, to, goal)] { if let id = r.id, given["id"] != nil, let i { try checkSame(id, i, c) } }
        for (r, at) in [(a, p), (b, q)] where KeptOut.shares(r.host) {          // a banner of an app that they keep Claude9 out of
            var e = r.el
            if e == nil, case .element(let h)? = try? frontHit(at, r.host) { e = h }
            try KeptOut.mayTouch(r.host, e)
        }
        let what = item.map { describe($0, pid: a.host) } ?? "something in \(appName(a.host))"
        /// Right before it is picked up: the same things are at the same places, or nothing is dragged. A list can move up while the pointer
        /// is on its way, and what shows the one end can scroll the other away. (An item may rise a little under the pointer.)
        func same() throws {
            for (r, at, was) in [(a, p, item), (b, q, goal)] {
                let now = r.point ?? r.el.flatMap { seen($0, r.id) }?.center ?? .zero
                guard hypot(now.x - at.x, now.y - at.y) < 8, thing(r, at)?.label == was?.label else { throw C9Error("Not done: things have moved in the meantime, or both places cannot be seen at once. Look again.") }
                if r.el != nil { _ = try frontHit(at, r.host) }         // another app's window may lie there by now
            }
        }
        var risks: [Risk] = []
        if let g = goal, g.label.range(of: "^(trash|bin)$", options: [.regularExpression, .caseInsensitive]) != nil { risks.append(Risk(kind: .delete, why: "it would be dropped on the Trash")) }
        if try Safety.shared.gate("drag \(what)", risks: risks, cancelled: c.cancelled) { try bring(a.host, c); try same() }
        for _ in 0..<4 {
            guard try move(to: p, "drag", a.host, c) else { try bring(a.host, c); try same(); continue }
            try same()
            Island.letPass(q)
            try clear(p)                // (its end may lie under the field: the window that got the press gets the rest)
            Companion.shared.ride(to: q, "drag", over: 0.4)
            Engine.shared.markAction(a.host)
            try HID.drag([p, q])
            leave(q)
            return done("dragged \(what)")
        }
        throw C9Error("Not done: the user kept moving the pointer.")
    }
}
