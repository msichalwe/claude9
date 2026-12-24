import AppKit
import Carbon.HIToolbox

/// What was said right before the person's words. It is kept beside them wherever they are kept for later, because “yes, every day”
/// means nothing without Claude's question. By itself it allows nothing (see Meant).
struct Before: Codable, Equatable {
    var person: String, claude: String
    init?(_ b: (person: String, claude: String)?) {
        guard let b else { return nil }
        person = clean(b.person, 300); claude = String(b.claude.suffix(400))
    }
    var pair: (person: String, claude: String) { (person, claude) }
    /// Two commands that have become one, or something that was added to one.
    static func both(_ a: Before?, _ b: Before?) -> Before? {
        guard let a, let b, a != b else { return a ?? b }
        return Before(person: a.person.isEmpty ? b.person : a.person, claude: a.claude.suffix(400) + "\n" + b.claude)
    }
    private init(person: String, claude: String) { self.person = person; self.claude = claude }
}

/// What is not finished yet, and how it goes on by itself:
/// - `yours`: a step that only the person can do (paying, signing in, a code). Claude9 watches the window meanwhile and
///   goes on as soon as it is done, without being told.
/// - `later`: something to do at a time, when words show up, when a file has arrived, or when the person is back.
/// - `cut`: a command that was stopped, failed, or was cut off because Claude9 was closed. "Continue" takes it up again.
/// The list outlives Claude9. What the person allowed with their command is kept in memory only: after a restart it asks again.
///
/// An entry stays on the list until Claude has really begun with it. So nothing is lost when Claude9 is closed or stopped
/// in between, and nothing runs that the person has dropped in between.
final class Unfinished {
    static let shared = Unfinished()

    enum Kind: String, Codable { case yours, later, cut }
    /// (What has come later is optional: a list written by an older Claude9 has to stay readable.)
    struct Item: Codable, Equatable {
        var id: Int, kind: Kind
        var what: String                        // one line for the person: what they do, or what is to be done
        var next = ""                           // what Claude means to do afterwards, in its own words
        var task = ""                           // the command that it began with
        var until: [String] = [], gone: [String] = []
        var bundle = "", app = "", window = ""  // where
        var at: Date?, every: String?           // later: when, and how often
        var file: String?                       // later: a file that arrives, `*` for any part of its name
        var back = false                        // later: when the person is at the Mac again
        var since = Date()
        var tries = 0                           // how often Claude has looked and it was not done yet
        var guessed = false                     // Claude only said it in its answer: nobody told what to look for
        var going = false                       // Claude has it: a command that is being worked on, or an entry that it is woken for
        var why = ""                            // cut: what ended it
        var own: String?                        // of `task`, what the person has written themselves: only that can allow something
        var asked: Before?                      // what stood before `own`: “yes, every day” means nothing without it
        var of: Int?                            // cut: the step of the person that this command goes on with, or has just handed over
        var notBefore: Date?                    // later: they have put it off
        var plan: Int?, planAt: Date?           // one time of a plan (see Runner): later: it waits for its moment; cut: what was left of it
        var byHand: Bool?                       // “Run now”: it goes on whatever becomes of the plan's times
        /// It has not begun yet, and the plan brings it.
        var planned: Bool { plan != nil && kind == .later && why.isEmpty }
    }

    // MARK: what the decision is made from. Plain values, so that it can be tested.

    /// A window at one moment.
    struct Look: Equatable {
        var open = true                         // the window that was handed over is still there
        var quit = false                        // it is not, because its app has ended
        var elsewhere = false                   // it is, but another window of the app is in front of it
        var title = "", page = ""               // its title and, in a browser, the address
        var text = ""                           // everything written in the window in front, without what is in its fields
        var names: Set<String> = []
        var fields: Set<String> = []            // what is there for the person alone: a password, a card, a code
        var tabs: [String] = []                 // the other tabs
        var silent = false                      // the app did not answer
        var partial = false                     // it did not answer for all of it: what is missing may be there all the same
    }
    /// Seconds: since the person pressed anything, since the window last changed, since Claude last had a look, and since
    /// the words that were to go have been missing.
    struct Pace { var idle: Double, rest: Double, since: Double, missing = 0.0 }
    /// What speaks for it that they are done. `words`: those that were to show. `left`: those that were to go.
    enum Sign: Equatable { case nothing, words(String), left(String), change(String, How) }
    enum How { case plain, word, phrase, closed }
    enum Verdict: Equatable { case wait, look(String), done(String) }

    static func plain(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "’", with: "'").split { $0.isWhitespace }.joined(separator: " ")
    }
    /// "(3) Checkout – Shop" and "Checkout – Shop" are the same page.
    private static func name(_ title: String) -> String {
        var t = plain(title)
        while let r = t.range(of: "^(\\(\\d+\\+?\\)|[•●*])\\s*", options: .regularExpression), !r.isEmpty { t.removeSubrange(r) }
        return t
    }

    /// What pages say when something has worked. These say it by themselves …
    private static let phrase = re("\\b(?:thank you|thanks for|payment (?:was |is |has been )?(?:successful|received|complete|completed|approved|accepted|confirmed)|order (?:is |was |has been )?(?:confirmed|placed|complete|completed|number)|you(?:'ve| have) paid|you(?:'re| are) (?:now )?(?:signed|logged) in|(?<!stay )(?<!me )(?<!you )(?<!remain )(?<!are )(?<!'re )(?<!not )(?<!be )(?:signed in|logged in)|booking reference|transaction (?:id|complete|successful)|"
        + "merci|paiement (?:accepté|réussi|effectué)|commande confirmée|vielen dank|zahlung erfolgreich|gracias|pago (?:realizado|completado|aprobado)|obrigad[oa]|pagamento (?:aprovado|confirmado|concluído|riuscito|completato)|grazie)\\b")
    /// … and these may stand on any page of a bank ("Verified by Visa").
    private static let word = re("\\b(?:success(?:ful|fully)?|confirmation|confirmed|receipt|paid|approved|verified|welcome back|you're in|all set|confirmée?|bezahlt|bestätigt|erfolgreich|confirmado|confermato)\\b")
    private static let polite = ["thank", "merci", "vielen", "gracias", "obrigad", "grazie"]
    /// "was not successful", "could not be approved", "nicht bestätigt"
    private static let not = re("\\b(?:not|never|no|cannot|can't|couldn't|wasn't|isn't|hasn't|haven't|didn't|aren't|unable|failed|declined|without|nicht|keine?|non|pas|não|n'a|n'est)\\b")
    private static func has(_ re: NSRegularExpression, _ s: String) -> Bool { re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }

    /// `sure`: only what says it by itself.
    static func success(in now: String, before: String, sure: Bool = false) -> (words: String, sure: Bool)? {
        let all = NSRange(now.startIndex..., in: now)
        for (re, certain) in sure ? [(phrase, true)] : [(phrase, true), (word, false)] {
            for m in re.matches(in: now, range: all).prefix(40) {
                guard let x = Range(m.range, in: now) else { continue }
                let w = String(now[x]).lowercased()
                if before.contains(w) { continue }
                if !polite.contains(where: { w.hasPrefix($0) }) {
                    let front = now[..<x.lowerBound].suffix(60), end = front.lastIndex { ".!?:;".contains($0) }
                    if has(not, (end.map { front[front.index(after: $0)...] } ?? front).split(separator: " ").suffix(4).joined(separator: " ")) { continue }
                }
                return (w, certain)
            }
        }
        return nil
    }

    /// Another tab or another window is in front: what was handed over is still open, and looks as it did.
    private static func away(_ base: Look, _ now: Look) -> Bool {
        let same = name(base.title), here = name(now.title)
        return now.elsewhere ? here == same : !same.isEmpty && here != same && now.tabs.contains { let t = name($0); return !t.isEmpty && (same.hasPrefix(t) || t.hasPrefix(same)) }
    }

    /// What the window says now that it did not say when it was handed over. (A few milliseconds for a long page.)
    static func sign(_ i: Item, _ base: Look, _ now: Look) -> Sign {
        guard !now.silent else { return .nothing }
        let title = plain(now.title), before = plain(base.title)
        func had(_ w: String) -> Bool { base.text.contains(w) || before.contains(w) }
        func has(_ w: String) -> Bool { now.text.contains(w) || title.contains(w) }
        if let hit = i.until.first(where: { let w = plain($0); return !w.isEmpty && !had(w) && has(w) }) { return .words("“\(clean(hit, 80))” is on the screen now") }
        if away(base, now) { return .nothing }

        let words = i.gone.map(plain).filter { !$0.isEmpty && had($0) }
        // A window that closes when it is done (a copy, an export) is what was waited for. An app that has ended says nothing.
        if !words.isEmpty, !now.elsewhere, !now.quit, !now.partial, words.allSatisfy({ !has($0) }) { return .left("“\(clean(i.gone.first ?? "", 80))” is no longer on the screen") }

        let same = name(base.title), here = name(now.title)
        let web = !base.page.isEmpty && !now.page.isEmpty, moved = web ? base.page != now.page : here != same
        let filled = !base.fields.isEmpty && now.fields.isEmpty && !now.elsewhere && !now.partial
        // How much of it is still the same. Not for pages: there, scrolling is enough to change it.
        let both = base.names.union(now.names).count, other = !web && !now.partial && both > 0 && Double(base.names.intersection(now.names).count) / Double(both) < 0.45
        let worked = success(in: now.text, before: base.text, sure: !now.fields.isEmpty)
        guard !now.open || moved || filled || worked != nil || other else { return .nothing }
        if let worked { return .change("the window says “\(worked.words)”", worked.sure ? .phrase : .word) }
        if !now.open { return .change(now.quit ? "\(i.app.isEmpty ? "the app" : i.app) was quit" : "its window was closed", .closed) }
        // The next page wants something from them again: the bank's code after the card, the code after the password.
        if !now.fields.isEmpty { return .nothing }
        return .change(moved ? "another page is open there now" : filled ? "the field for \(base.fields.sorted().joined(separator: " and ")) is gone" : "the window looks different now", .plain)
    }

    /// Is the person done? `done`: what Claude said would show has shown. `look`: it may be, and Claude decides. Never in the
    /// middle of what they are doing, and less and less often when it was not done the times before.
    static func judge(_ s: Sign, tries: Int, _ p: Pace) -> Verdict {
        switch s {
        case .nothing: return .wait
        case .words(let why): return p.idle > 0.6 && (p.rest > 0.35 || p.idle > 2.5) ? .done(why) : .wait
        case .left(let why): return p.idle > 0.6 && p.missing > 1.3 ? .done(why) : .wait          // a page that loads anew is empty for a moment
        case .change(let why, let how):
            if how == .word || how == .phrase, p.idle > 1, p.rest > 0.7, p.since > (tries == 0 ? 2 : 6) { return .look(why) }
            let pause = [4.0, 10, 20, 40, 90, 180][min(tries, 5)]
            return p.idle > (how == .closed ? 1.5 : 2.5) && p.rest > 1.2 && p.since > pause && tries < 14 ? .look(why) : .wait
        }
    }

    private static let theirs: [(String, NSRegularExpression)] = [
        ("the password", "password|passcode|passphrase|passwort|mot de passe|contraseña|senha"), ("the card", "card ?number|credit card|debit card|cvv|cvc|security code|expir(?:y|ation)|name on card|kartennummer|numéro de carte|número de (?:la )?tarjeta|número do cartão"),
        ("the code", "one[- ]time|otp|verification code|authentication code|6[- ]digit|security pin|\\bpin\\b|sms code|code (?:we )?sent"), ("the proof that they are human", "captcha|not a robot|are (?:you )?human"),
    ].map { ($0.0, re($0.1)) }

    static func look(_ s: Snapshot, page: String = "") -> (Look, fields: [Int]) {
        var l = Look(title: s.window, page: page, silent: s.failed, partial: s.incomplete && !s.failed), text = "", ids: [Int] = []
        for n in s.nodes {
            let field = textRoles.contains(n.role), label = n.fullLabel
            if n.role == "AXSecureTextField" { l.fields.insert("the password"); ids.append(n.id) }
            else if n.enabled, field || n.role == "AXCheckBox" || n.role == "AXButton" && label.count < 40 && label.lowercased().contains("robot") {
                for (name, re) in theirs where has(re, label) { l.fields.insert(name); ids.append(n.id) }
            }
            if n.role == "AXRadioButton" || n.role == "AXTab" || n.role == "AXTabButton", n.value != "1", !label.isEmpty { l.tabs.append(label) }
            // Without its figures: a clock or a countdown that goes on is no change.
            if !label.isEmpty { l.names.insert(String(label.prefix(80).filter { !$0.isNumber })); if text.utf8.count < 300_000 { text += " " + label } }
            if !field, !n.fullValue.isEmpty, text.utf8.count < 300_000 { text += " " + n.fullValue }
        }
        l.text = plain(text)
        return (l, ids)
    }

    // MARK: the list

    /// What goes with an entry only as long as Claude9 runs.
    private final class Live {
        var pid: pid_t = 0, window: AXUIElement?, base = Look(), blind = false
        var fields: [AXUIElement] = []          // the fields in it that are for the person alone
        var holders: [String: [AXUIElement]] = [:]      // where the words that are to go were read last
        var painted: Set<String> = []           // those of them that are only in the picture of the window
        var dialog = false                      // macOS itself was asking something
        var permit: Permit.State?
        var asked = nowNs()                     // when it was handed over, or Claude last had a look
        var seen = -1, movedAt = nowNs(), readAt: UInt64 = 0
        var last: Look? { didSet { sign = nil } }
        var sign: Sign?                         // what comes of `base` and `last`
        var missing: UInt64 = 0                 // since when the words that were to go are missing
        var acts = 0                            // how much had been done in that app by Claude, not by the person, when `base` was made
        var due = false                         // a card says that it is about to begin …
        var held = false                        // … and the person has closed it
        var files: Set<String>?, arrived: (path: String, key: String, size: Int64, at: UInt64)?
        var wasAway = false, here = false       // the person has been away, and is back
        var hushed = false                      // the page has changed right after the handover, before they had touched anything: perhaps that was it already
        var disturbed = false                   // they have typed something else while Claude was having a look
        var made = 0, run = 0                   // the turn of Claude in which it was handed over, and the one that began with it
        var front: pid_t = 0, told: Look?       // what was in front when Claude was woken for it, and how the window was then
        var sought: UInt64 = 0, listed: UInt64 = 0      // when its app, and the files, were last looked for
        var loud = false                        // a plan that is to be seen on the screen: it is announced
        func rebase(_ l: Look) { base = l; sign = nil }
    }

    private let q = DispatchQueue(label: "claude9.unfinished", qos: .userInitiated)
    private var items: [Item] = [], live: [Int: Live] = [:], counter = 0, timer: DispatchSourceTimer?, loaded = false
    private var running: [Int: Int] = [:]       // the entry of the command that is being worked on, by the number of its turn
    private static let lock = NSLock()
    private static var _all: [Item] = [], _fresh: Int?, _begun: Set<Int> = []
    /// Any thread.
    var all: [Item] { Unfinished.lock.withLock { Unfinished._all } }
    /// What the person has in hand now.
    var yours: Item? { all.last { $0.kind == .yours && !$0.going } }
    /// Claude9 waits for them to do it: the notch shows that for half an hour, then it is only on the list.
    var waits: Bool { yours.map { $0.since.timeIntervalSinceNow > -1800 } ?? false }
    /// The newest command that ended before it was done.
    var cut: Item? { all.last { $0.kind == .cut && !$0.going && $0.since.timeIntervalSinceNow > -86_400 } }
    /// It is the very last thing that happened: then a mere “go ahead” means it.
    private var fresh: Int? { get { Unfinished.lock.withLock { Unfinished._fresh } } set { Unfinished.lock.withLock { Unfinished._fresh = newValue } } }
    /// Claude is at work on it, and not only about to.
    func begun(_ id: Int) -> Bool { Unfinished.lock.withLock { Unfinished._begun.contains(id) } }
    /// Claude has handed something over in this turn.
    func handed(in run: Int) -> Bool { q.sync { items.contains { $0.kind == .yours && live[$0.id]?.made == run } } }
    /// The step of the person that Claude is having a look at in this turn. (Not while holding a lock that this list may ask for.)
    func woken(in run: Int) -> Item? { q.sync { items.last { $0.kind == .yours && $0.going && live[$0.id]?.run == run } } }
    /// What has been noted so far is in the file when this returns, unless a window is being read that does not answer.
    func flush() { let done = DispatchSemaphore(value: 0); q.async { done.signal() }; _ = done.wait(timeout: .now() + 0.8) }

    private static var file: URL { supportDir().appendingPathComponent("Workspace", isDirectory: true).appendingPathComponent("unfinished.json") }
    private static func card(_ i: Item) -> String { (i.kind == .yours ? "yours." : "unfinished.") + "\(i.id)" }
    private func index(_ id: Int) -> Int? { items.firstIndex { $0.id == id } }

    /// Every change ends here (on q).
    private func changed() {
        let list = items, begun = Set(running.values)
        Unfinished.lock.withLock { Unfinished._all = list; Unfinished._begun = begun }
        for id in live.keys where !list.contains(where: { $0.id == id }) { live[id] = nil }
        list.contains { $0.kind != .cut } ? wake() : sleep()
        DispatchQueue.main.async { Island.shared.signChanged() }
        guard Parts.own, let d = try? JSONEncoder().encode(list) else { return }
        try? FileManager.default.createDirectory(at: Unfinished.file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? d.write(to: Unfinished.file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Unfinished.file.path)
    }

    /// At the start of Claude9: what was left the last time.
    func start() {
        q.async { [self] in
            guard !loaded else { return }
            loaded = true
            if Parts.own, let d = try? Data(contentsOf: Unfinished.file), let l = try? JSONDecoder().decode([Item].self, from: d) {
                // What a plan had brought, and nobody had begun, is brought again by the plan.
                items = l.filter { !$0.planned && ($0.kind != .cut || $0.since.timeIntervalSinceNow > -86_400) }.map { var i = $0; i.what = clean(i.what, 200); return i }
            }
            counter = max(items.map(\.id).max() ?? 0, 2)
            // A step of the person and the command that it belongs to: one of the two stands for both. Claude was already
            // going on with it: the command. It had only just been handed over: the step.
            let begun = Set(items.filter { $0.kind == .cut && $0.going }.compactMap(\.of))
            items.removeAll { $0.kind == .yours && $0.going && begun.contains($0.id) }
            let waiting = Set(items.filter { $0.kind == .yours && !$0.going }.map(\.id))
            items.removeAll { i in i.kind == .cut && i.going && (i.of.map(waiting.contains) ?? false) }
            var broken: Item?
            for n in items.indices where items[n].going {
                items[n].going = false
                // Its time had come already, and what had set it off may be gone by now. (A file that has arrived is found again.)
                if items[n].kind == .later, items[n].at == nil, items[n].file == nil { items[n].at = Date() }
                if items[n].kind == .cut { items[n].why = "Claude9 was closed in the middle of it."; broken = items[n] }
            }
            for i in items { live[i.id] = watched(i, NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == i.bundle && !i.bundle.isEmpty }?.processIdentifier ?? 0, nil, again: true) }
            changed()
            let open = items.filter { $0.kind == .yours }
            for y in open { card(y) }
            if open.isEmpty, let broken { ask(about: broken) }
        }
    }

    /// Onto the list, or in the place of the entry that has its number.
    private func put(_ i: inout Item, _ l: Live) {
        if i.id == 0 { counter += 1; i.id = counter }
        if let n = index(i.id) { items[n] = i } else { items.append(i) }
        live[i.id] = l
        while items.filter({ $0.kind == .cut }).count > 4, let n = items.firstIndex(where: { $0.kind == .cut && !$0.going }) { items.remove(at: n) }
        while items.count > 40 { leave(items[0].id, "Too much was waiting already."); items.removeFirst() }
        changed()
    }

    func drop(_ id: Int) { q.async { self.leave(id, "Taken off the list."); self.remove(id) } }
    /// One time of a plan that is not wanted: the plan has to know, or it would bring it again.
    private func leave(_ id: Int, _ said: String) {
        guard let i = items.first(where: { $0.id == id }), let p = i.plan else { return }
        if i.planned { Runner.left(p, i.planAt ?? Date(), PlanBook.arrived(i.next), said) }
        else if asleep(i) { Runner.did(p, "You stopped it.", "") }          // the plan had got as far as their step
    }
    /// A step of the person that no run of Claude is at: nobody else would end the plan that it belongs to. (It may be queued: “I’m done” was pressed, and Claude has not begun.)
    private func asleep(_ i: Item) -> Bool { i.kind == .yours && (!i.going || live[i.id]?.run ?? 0 == 0) }
    /// The person does not want it any more. Claude hears of it when that was their own part of something.
    func giveUp(_ id: Int, _ typed: String = "") {
        q.async { [self] in
            guard let i = items.first(where: { $0.id == id }) else { return }
            leave(id, "You left it out.")
            remove(id)
            if i.kind == .yours { AgentHub.shared.did(typed, "The user no longer wants to do “\(clean(i.what, 80))”. What depended on it is off.") }
        }
    }
    /// “Never mind”: what is being worked on is not wanted any more.
    func forgetRunning() {
        q.async { [self] in for i in items where running.values.contains(i.id) || i.kind == .yours && i.going && running[live[i.id]?.run ?? 0] != nil { remove(i.id) } }
    }
    /// What was handed over in this turn is not theirs after all: they have typed something new meanwhile.
    func takeBack(_ run: Int) { q.sync { for i in items where i.kind == .yours && !i.going && live[i.id]?.made == run { if let p = i.plan { Runner.goesOn(p) }; remove(i.id) } } }
    private func remove(_ id: Int) {
        guard let n = index(id) else { return }
        let i = items.remove(at: n)
        running = running.filter { $0.value != id }
        AgentHub.shared.withdraw(id)
        Widgets.shared.close(Unfinished.card(i))
        changed()
    }
    /// On a fresh start nothing waits for the person any more. What was planned for later stays.
    func forgetConversation() {
        q.async { [self] in
            for i in items where i.kind != .later {
                if asleep(i), let p = i.plan { Runner.did(p, "You left your step in it open.", "") }
                remove(i.id)
            }
            for i in items { planned(i.id) }
        }
    }
    /// As it was before its time had come: it comes again when Claude9 may go on.
    private func planned(_ id: Int) {
        guard let n = index(id), items[n].kind == .later else { return }
        items[n].going = false; live[id]?.due = false; live[id]?.held = false
        Widgets.shared.close(Unfinished.card(items[n]))
        changed()
    }
    /// It becomes something that was not finished, and that “continue” takes up.
    private func cut(_ id: Int, _ why: String) {
        guard let n = index(id) else { return }
        Widgets.shared.close(Unfinished.card(items[n]))
        if items[n].kind == .yours {
            if items[n].task.isEmpty { items[n].task = items[n].next.isEmpty ? items[n].what : items[n].next }
            items[n].what = clean(items[n].task, 200)
        }
        items[n].kind = .cut; items[n].going = false; items[n].why = clean(why, 200); items[n].since = Date()
        live[id]?.due = false
        fresh = id
        changed()
    }
    /// A plan that comes back has had its turn: what set it off does not do so again, and its time moves on.
    private func used(_ id: Int) {
        guard let n = index(id), let l = live[id] else { return }
        if let a = l.arrived { l.files?.insert(a.key) }
        l.arrived = nil; l.wasAway = false; l.here = false; l.due = false; l.held = false
        if let x = l.last { l.rebase(x) }
        items[n].going = false; items[n].notBefore = nil
        if items[n].file != nil { items[n].since = Date() }         // what lies there now is known after a restart, too
        if let at = items[n].at, let e = items[n].every, at <= Date() { items[n].at = Unfinished.following(at, e) }
        changed()
    }

    // MARK: 1. the person's turn

    /// Claude hands a step to the person. Returns what Claude is told. `run`: the turn of Claude that this happens in.
    /// `facing`: the app in which Claude's own steps have ended. What the person has turned to since then is not the place.
    func hand(_ what: String, until: [String] = [], gone: [String] = [], next: String = "", task: String, own: String = "", asked: Before? = nil, permit: Permit.State?, guessed: Bool = false, run: Int = 0,
              facing: pid_t = 0, cancelled: () -> Bool = { false }) throws -> String {
        try q.sync {
            // The stop may have come while this was waiting here.
            guard !Safety.shared.stopped, !cancelled() else { throw C9Error("cancelled") }
            var i = Item(id: 0, kind: .yours, what: clean(what, 200), next: clean(next, 600), task: clean(task, 1500), until: until.map { clean($0, 120) }, gone: gone.map { clean($0, 120) })
            i.guessed = guessed; i.own = own; i.asked = asked
            // A plan has got as far as this: it goes on when they are done.
            if run != 0, let r = running[run], let n = index(r), let p = items[n].plan { i.plan = p; i.planAt = items[n].planAt; i.byHand = items[n].byHand }
            var pid = Unfinished.runs(facing) ? facing : Engine.shared.frontPid, permit = permit
            // The step that Claude was woken for in this turn. Is something else in front that the person has opened themselves? The place is still the old one.
            let back = items.last { $0.kind == .yours && $0.going && run != 0 && live[$0.id]?.run == run }, woken = back.flatMap { live[$0.id] }
            if let woken, woken.front == pid, woken.pid != pid, Unfinished.runs(woken.pid) { pid = woken.pid }
            let same = back.map { Unfinished.plain($0.what) == Unfinished.plain(i.what) || !i.until.isEmpty && $0.until == i.until } ?? false
            if let back, let woken {
                i.id = back.id
                if same || guessed {
                    i.tries = back.tries + 1; i.since = back.since
                    // A Claude that was started anew since then does not know what was looked for.
                    if i.next.isEmpty { i.next = back.next }
                    if i.until.isEmpty, i.gone.isEmpty, woken.pid == pid { i.until = back.until; i.gone = back.gone }
                }
            }
            i.bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""; i.app = appName(pid)
            var l = watched(i, pid, permit)
            func shows(_ w: String, _ x: Look) -> Bool { let p = Unfinished.plain(w); return !p.isEmpty && (x.text.contains(p) || Unfinished.plain(x.title).contains(p)) }
            if let woken, woken.pid == pid, let told = woken.told {
                // Meanwhile the person has turned to another tab or window of the same app, for the code in their mail. The place is the page that it was about.
                if Engine.shared.acts(pid) == woken.acts, Unfinished.away(told, l.base) || Unfinished.behind(woken.window, l.window, told) {
                    l.rebase(told); l.window = woken.window; l.fields = woken.fields; l.holders = woken.holders; l.painted = woken.painted
                }
                // It has been done while Claude was looking.
                if let hit = i.until.first(where: { !shows($0, told) && shows($0, l.base) }) ?? (same || guessed ? Unfinished.success(in: l.base.text, before: told.text, sure: true)?.words : nil) {
                    if guessed { l.rebase(told) }           // nobody would read what is thrown here: the next look at the window finds it
                    else {
                        woken.told = l.base
                        throw C9Error("Not handed over: “\(clean(hit, 80))” has come up on the screen since you were woken. If that means it is done, go on with their task. If not, hand it over with words that are not there yet.")
                    }
                }
            }
            if back == nil, let o = items.last(where: { o in
                // Put right in the same turn; or the person has asked something in between, and Claude hands the same step over anew.
                guard o.kind == .yours, !o.going, let old = live[o.id] else { return false }
                return run != 0 && old.made == run || old.pid == pid && (o.task == i.task || Unfinished.same(old.window, l.window) && !Unfinished.away(old.base, l.base))
            }), let old = live[o.id] {
                if guessed { return "" }        // that one says better what to look for
                i.id = o.id; i.since = o.since
                if i.plan == nil { i.plan = o.plan; i.planAt = o.planAt; i.byHand = o.byHand }          // it is still the step of that plan
                if i.next.isEmpty { i.next = o.next }
                if i.until.isEmpty, i.gone.isEmpty { i.until = o.until; i.gone = o.gone; l = watched(i, pid, permit) }
                if old.made != run, o.task != i.task {
                    i.task = clean(o.task + "\n" + i.task, 1500); i.own = [o.own ?? "", own].filter { !$0.isEmpty }.joined(separator: "\n"); i.asked = Before.both(o.asked, asked)
                    if let p = old.permit { permit = permit?.joined(with: p) ?? p }
                }
            }
            l.permit = permit; l.made = run
            i.window = l.base.title
            if i.id == 0 { counter += 1; i.id = counter }
            if let r = running[run], let n = index(r) { items[n].of = i.id }        // the command goes on in it
            // (Not sooner: a step that is not handed over after all would keep the plan at work for ever.)
            if let p = i.plan { Runner.waits(p) }
            put(&i, l); card(i)
            Journal.shared.add("ask", "it is the user's turn", detail: clean(i.what, 100))
            let early = i.until.filter { shows($0, l.base) }
            return "The user has it now: a card tells them what to do. " + (l.blind ? "Claude9 may not look into that app, so they press “I’m done” there." : "Claude9 watches the window and wakes you when it is done.")
                + (early.isEmpty ? "" : " (“\(early[0])” is on the screen already, so it cannot tell when they are done.)") + " End your turn now with just “.”."
        }
    }
    private static func same(_ a: AXUIElement?, _ b: AXUIElement?) -> Bool { if let a, let b { return CFEqual(a, b) }; return false }
    /// Another window of the app is in front, and the one that it was about still shows the same page.
    private static func behind(_ w: AXUIElement?, _ front: AXUIElement?, _ told: Look) -> Bool {
        guard let w, let front, !CFEqual(w, front), let t = axString(w, "AXTitle") else { return false }
        return name(t) == name(told.title)
    }
    private static func runs(_ pid: pid_t) -> Bool { pid != 0 && NSRunningApplication(processIdentifier: pid)?.isTerminated == false }

    /// `looking`: Claude is having a look whether it is done. The card stays where it is meanwhile.
    private func card(_ i: Item, looking: Bool = false) {
        let blind = live[i.id]?.blind ?? false
        let how = blind ? "Press “I’m done” afterwards, and I’ll carry on." : "I’m watching, and I’ll carry on by myself when you’re done."
        Widgets.shared.show(Widget(id: Unfinished.card(i), kind: looking ? .text(i.what + "\nHaving a look whether that is done…") : .choices(question: i.what + "\n" + how, answers: ["I’m done", "Stop waiting"]),
                                   title: "Your turn", symbol: "hand.point.up.left.fill", footer: [i.app, i.guessed ? "" : clean(i.window, 40)].filter { !$0.isEmpty }.joined(separator: " · "), seconds: 0))
    }

    // MARK: 2. later

    /// `a`: the step as Claude wrote it. Returns what Claude is told.
    func later(_ what: String, _ a: [String: Any], task: String, own: String = "", asked: Before? = nil, permit: Permit.State?, facing: pid_t = 0) throws -> String {
        func list(_ v: Any?) -> [String] { (v as? [Any] ?? v.map { [$0] } ?? []).compactMap { $0 as? String }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map { clean($0, 120) } }
        var i = Item(id: 0, kind: .later, what: clean(what, 200), task: clean(task, 1500))
        i.next = String(what.prefix(1500)); i.own = own; i.asked = asked
        i.until = list(a["until"]); i.gone = list(a["gone"]); i.back = flag(a["back"])
        if let m = num(a["in"]) { guard m > 0, m < 60 * 24 * 60 else { throw C9Error("“in” is a number of minutes.") }; i.at = Date().addingTimeInterval(m * 60) }
        else if let t = a["at"] as? String { guard let d = Unfinished.time(t) else { throw C9Error("“\(clean(t, 30))” is not a time: write 17:30 or 2026-12-31 09:00.") }; i.at = d }
        if let e = a["every"] as? String {
            guard Unfinished.spans[e.lowercased()] != nil else { throw C9Error("“every” is one of hour, day, weekday, week.") }
            guard let at = i.at else { throw C9Error("“every” needs “at”: the first time.") }
            i.every = e.lowercased()
            if i.every == "weekday", Calendar.current.isDateInWeekend(at) { i.at = Unfinished.following(at, "weekday", now: at) }
        }
        if let f = a["file"] as? String { i.file = try Unfinished.pattern(f) }
        guard i.at != nil || !i.until.isEmpty || !i.gone.isEmpty || i.file != nil || i.back else { throw C9Error("Say when: “at” a time, “in” minutes, “until” words show up in “app”, a “file” that arrives, or “back” true.") }
        return try q.sync {
            var pid = Unfinished.runs(facing) ? facing : Engine.shared.frontPid
            if let n = a["app"] as? String { guard let p = findApp(n)?.processIdentifier else { throw C9Error("“\(clean(n, 40))” is not open, so nothing can be watched in it.") }; pid = p }
            i.bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""; i.app = appName(pid)
            if KeptOut.has(i.bundle), !(i.until.isEmpty && i.gone.isEmpty) { throw C9Error("Not done: \(KeptOut.why(i.app)).") }
            // What they have allowed goes along only as far as the plan itself speaks of it: a plan that reads mail every morning may not delete any because the command did.
            let l = watched(i, pid, permit?.only(for: what))
            i.window = l.base.title
            func shows(_ w: String) -> Bool { let p = Unfinished.plain(w); return l.base.text.contains(p) || Unfinished.plain(l.base.title).contains(p) }
            // Between the command and this moment Claude has thought for some seconds: a small download is there by now.
            if let f = i.file, i.at == nil {
                let typed = AgentHub.shared.typedAt
                if let new = (Unfinished.files(f) ?? []).filter({ $0.whole && $0.changed > typed }).max(by: { $0.changed < $1.changed }) {
                    throw C9Error("“\((new.path as NSString).lastPathComponent)” has arrived already: \(new.path). Do it now, or name another file.")
                }
            }
            if i.at == nil, i.file == nil, !i.back {
                guard may(pid) else { throw C9Error("Claude9 may not look into \(i.app) (watching is switched off in its menu, or it is a private app), so it cannot see words there. Tell the user, or plan it for a time.") }
                if let w = i.until.first(where: shows) { throw C9Error("“\(w)” is on the screen already. Do it now, or name words that are not there yet.") }
                if i.until.isEmpty, let w = i.gone.first, !i.gone.contains(where: shows) { throw C9Error("“\(w)” is not on the screen in \(i.app), so Claude9 cannot see it go. Name words that are there now.") }
            }
            put(&i, l)
            Widgets.shared.show(Widget(id: Unfinished.card(i), kind: .choices(question: i.what, answers: ["OK", "Drop it"]), title: "Later: " + Unfinished.when(i), symbol: "clock.badge", seconds: 9))
            Journal.shared.add("agent", "something was planned for later (\(Unfinished.when(i)))", detail: clean(i.what, 80))
            return "Noted as #\(i.id): \(Unfinished.when(i)). Claude9 wakes you then; the user sees it under “pending”."
        }
    }
    /// The time of a plan has come (see Runner): from here on it waits for its moment, like everything on this list.
    /// `loud`: it is to be seen on the screen, so the person is told a few seconds before. `byHand`: they have pressed “Run now”.
    func plan(_ p: Plan, _ at: Date, byHand: Bool, loud: Bool) {
        let since = AgentHub.shared.stops
        q.async { [self] in
            if let old = items.first(where: { $0.plan == p.id && ($0.planned || $0.going) }) {
                if byHand { if old.planned, !old.going { go(old, "The user has pressed “Run now”.", .person, since: since) } else { Bar.shared.nod("That is running already") } }
                else { Runner.later(p.id, at, PlanBook.arrived(p.task), 60) }
                return
            }
            // Every file is work of its own: what was left of the one before, or the person's step in it, is not over because of the next one.
            if !byHand, let f = PlanBook.arrived(p.task), items.contains(where: { $0.plan == p.id && ($0.kind == .yours || $0.kind == .later) }) { return Runner.later(p.id, at, f, 60) }
            // What was left of an earlier time makes room for the new one.
            for i in items where i.plan == p.id {
                if i.kind == .yours { Runner.did(p.id, "Your step in it was still open when it came again.", "") }
                remove(i.id)
            }
            var i = Item(id: 0, kind: .later, what: clean(p.name, 200), next: p.task, task: clean(p.task, 1500), at: Date())
            i.own = p.own ?? ""; i.asked = p.asked; i.plan = p.id; i.planAt = at; i.byHand = byHand ? true : nil
            let l = Live()
            l.loud = loud
            put(&i, l)
            if byHand { go(i, "The user has pressed “Run now”.", .person, since: since) }
        }
    }
    private static let spans: [String: Double] = ["hour": 3600, "day": 86_400, "weekday": 86_400, "week": 604_800]

    static func time(_ s: String, now: Date = Date()) -> Date? {
        let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "T", with: " "), f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for p in ["yyyy-MM-dd HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd H:mm"] { f.dateFormat = p; if let d = f.date(from: t) { return d > now ? d : nil } }
        for p in ["HH:mm", "H:mm", "h:mm a", "h a", "ha", "h:mma"] {
            f.dateFormat = p
            guard let d = f.date(from: t.uppercased()) else { continue }
            let c = Calendar.current.dateComponents([.hour, .minute], from: d)
            return Calendar.current.nextDate(after: now, matching: c, matchingPolicy: .nextTime)
        }
        return nil
    }
    /// The next time of something that comes back, after now.
    static func following(_ d: Date, _ every: String, now: Date = Date()) -> Date {
        let c = Calendar.current
        var n = d, guardrail = 0
        repeat {
            n = c.date(byAdding: every == "hour" ? .hour : .day, value: every == "week" ? 7 : 1, to: n) ?? n.addingTimeInterval(spans[every] ?? 86_400)
            guardrail += 1
        } while (n <= now || every == "weekday" && c.isDateInWeekend(n)) && guardrail < 100_000
        return n
    }
    static func when(_ i: Item) -> String {
        var l: [String] = []
        if i.planned { return "as soon as there is a quiet moment" }
        if let t = i.notBefore, t > Date() { let f = DateFormatter(); f.dateFormat = "HH:mm"; return "put off until " + f.string(from: t) }
        if let at = i.at {
            let f = DateFormatter(), c = Calendar.current
            f.dateFormat = c.isDateInToday(at) ? "HH:mm" : c.isDateInTomorrow(at) ? "'tomorrow' HH:mm" : "EEE d MMM HH:mm"
            l.append((i.every.map { "every \($0), next " } ?? "") + f.string(from: at))
        }
        if let u = i.until.first { l.append("when “\(clean(u, 40))” shows in \(i.app)") }
        if i.until.isEmpty, let g = i.gone.first { l.append("when “\(clean(g, 40))” is gone in \(i.app)") }
        if let f = i.file {
            let name = (f as NSString).lastPathComponent, end = name.dropFirst(2)
            let what = name == "*" || name == "*.*" ? "a file" : name.hasPrefix("*.") && !end.contains("*") ? "a \(end.uppercased()) file" : name.replacingOccurrences(of: "*", with: "…")
            l.append("when \(what) has arrived in \(((f as NSString).deletingLastPathComponent as NSString).lastPathComponent)")
        }
        if i.back { l.append("when you’re back") }
        return l.joined(separator: ", or ")
    }

    /// Only in the person's own folders, and only one folder at a time.
    private static func pattern(_ s: String) throws -> String {
        let p = ((s.contains("/") ? s : "~/Downloads/" + s) as NSString).expandingTildeInPath, home = NSHomeDirectory() + "/"
        let dir = (p as NSString).deletingLastPathComponent, name = (p as NSString).lastPathComponent
        guard p.hasPrefix(home), !p.contains("/../"), !dir.contains("*"), !p.dropFirst(home.count).hasPrefix("Library"), !p.dropFirst(home.count).hasPrefix("."), !name.isEmpty else { throw C9Error("“file” is a name in one of the user’s folders, such as ~/Downloads/*.zip.") }
        return p
    }
    /// The files that fit, with the time in the name of the entry: one that is written anew counts as new. `changed`: when it was
    /// written, or came into this folder (a copy keeps the old date of the file). nil: the folder cannot be read now, which is not the same as empty.
    static func files(_ pattern: String) -> [FolderFile]? {
        let dir = (pattern as NSString).deletingLastPathComponent, name = (pattern as NSString).lastPathComponent
        guard let l = try? FileManager.default.contentsOfDirectory(atPath: dir) else {
            // Not there yet: then there is nothing in it. (A link into a disk that is not connected is there.)
            var s = stat()
            return lstat(dir, &s) != 0 && errno == ENOENT && stat((dir as NSString).deletingLastPathComponent, &s) == 0 ? [] : nil
        }
        let all = Set(l)
        return l.filter { !FolderFile.ignored($0) && FolderFile.fits(name, $0) }.compactMap { n in
            let p = dir + "/" + n
            guard let a = try? FileManager.default.attributesOfItem(atPath: p) else { return nil }
            let written = a[.modificationDate] as? Date ?? .distantPast, came = added(p) ?? written, made = a[.creationDate] as? Date ?? came, size = (a[.size] as? NSNumber)?.int64Value ?? 0
            return FolderFile(path: p, key: "\(n)|\(written.timeIntervalSince1970)", size: size, changed: max(written, came),
                              same: ["#\((a[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0)", "\(n)|made \(made.timeIntervalSince1970)", "\(n)|came \(came.timeIntervalSince1970)"],
                              made: made, written: written, came: came, whole: size > 0 && !FolderFile.loading(n, all) { (try? FileManager.default.attributesOfItem(atPath: dir + "/" + $0))?[.modificationDate] as? Date })
        }
    }
    private static func added(_ path: String) -> Date? {
        var want = attrlist(bitmapcount: u_short(ATTR_BIT_MAP_COUNT), reserved: 0, commonattr: attrgroup_t(ATTR_CMN_ADDEDTIME), volattr: 0, dirattr: 0, fileattr: 0, forkattr: 0)
        var got = [UInt8](repeating: 0, count: 4 + MemoryLayout<timespec>.size)
        guard getattrlist(path, &want, &got, got.count, 0) == 0 else { return nil }
        let t = got.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: timespec.self) }
        return Date(timeIntervalSince1970: Double(t.tv_sec) + Double(t.tv_nsec) / 1e9)
    }

    // MARK: 3. cut off

    /// The person's command is being worked on, in the turn `run`. `from`: the entry that it goes on with. `more`: they have
    /// added something to it. `after`: the turn before, which had given its answer already and goes over into this one.
    /// `said`: that answer.
    func began(_ task: String, own: String, asked: Before? = nil, run: Int, from: Int? = nil, more: Bool = false, after: Int? = nil, said: String = "") {
        q.async { [self] in
            if more { for i in items where i.kind == .yours && i.going && live[i.id]?.run == run { live[i.id]?.disturbed = true } }
            if more, let r = running[run], let n = index(r) { items[n].task = clean(task, 1500); if items[n].plan == nil { items[n].what = clean(task, 200) }; items[n].own = own; items[n].asked = asked; changed(); return }
            if let after { clear(after); Runner.over(after, nil, said); if let r = running.removeValue(forKey: after) { remove(r) } }
            fresh = nil
            let old = from.flatMap { id in items.first { $0.id == id } }
            if let old {
                switch old.kind {
                case .yours: live[old.id]?.run = run                   // it stays until Claude has seen that it is done (`settled`), or hands it out again
                case .later where old.every != nil: used(old.id)
                default: items.removeAll { $0.id == old.id }; Widgets.shared.close(Unfinished.card(old)); changed()
                }
            }
            guard Parts.own || testMode else { return }
            var i = Item(id: 0, kind: .cut, what: clean(task, 200), task: clean(task, 1500))
            i.going = true; i.own = own; i.asked = asked
            if let old { i.next = old.next; if old.kind != .yours { i.what = old.what } else { i.of = old.id } }
            if let old, let p = old.plan { i.plan = p; i.planAt = old.planAt; i.byHand = old.byHand; Runner.began(p, old.planAt ?? Date(), run: run, what: PlanBook.arrived(old.next)) }
            counter += 1; i.id = counter; running[run] = i.id
            put(&i, Live())
        }
    }
    /// The turn is over. `why` nil: it is done.
    /// `said`: what Claude has answered.
    func ended(_ why: String?, run: Int, permit: Permit.State? = nil, said: String = "") {
        q.async { [self] in
            Runner.over(run, why, said)
            guard let r = running.removeValue(forKey: run) else { return }
            guard let why, let n = index(r) else { remove(r); return }
            // Claude has handed the rest of it to the person, and only its last words have failed: the task lives on in that.
            if items.contains(where: { $0.kind == .yours && live[$0.id]?.made == run }) { remove(r); return }
            cut(r, why)
            live[r]?.permit = permit
            // Claude's limit is used up until a certain time: then it goes on by itself.
            if let at = Unfinished.resets(why) {
                items[n].kind = .later; items[n].at = at
                if items[n].next.isEmpty { items[n].next = items[n].task }
                changed()
                Widgets.shared.show(Widget(id: "unfinished.\(r)", kind: .choices(question: "“\(clean(items[n].what, 160))”\nYour Claude limit is used up. I’ll carry on by myself when it resets.", answers: ["OK", "Drop it"]), title: "Later: " + Unfinished.when(items[n]), symbol: "clock.badge", seconds: 20))
            }
        }
    }
    /// The turn is over: a handover that Claude had been woken for, and has not handed out again, is done.
    /// `stopped`: the person has ended this turn, and with it what it had only just handed over. (The command itself is kept.)
    func settled(_ run: Int, stopped: Bool = false) { q.async { self.clear(run, stopped) } }
    private func clear(_ run: Int, _ stopped: Bool = false) {
        for i in items where i.kind == .yours {
            guard let l = live[i.id], let n = index(i.id) else { continue }
            if i.going, l.run == run {
                // They have typed something else while Claude was having a look, and it has done nothing there since: then nobody has said that it is over.
                guard l.disturbed, !stopped, Engine.shared.acts(l.pid) == l.acts else { remove(i.id); continue }
                items[n].going = false
                l.disturbed = false; l.run = 0; l.made = run; l.asked = nowNs()
                card(items[n]); changed()
            } else if stopped, l.made == run { if let p = i.plan { Runner.goesOn(p) }; remove(i.id) }        // the end of the turn is the end of the plan's, too
        }
    }
    /// They were to go on, and the person has pressed stop before it came to that, or Claude cannot be asked: they stay on the list.
    /// `plans`: what was planned stays planned.
    func keep(_ ids: [Int], _ why: String, plans: Bool = false) {
        q.async { [self] in
            for id in ids {
                guard let i = items.first(where: { $0.id == id }) else { continue }
                if i.kind == .later, plans { planned(id) } else if i.planned, let p = i.plan {
                    // They have stopped what was going on, not this: it was only the next in the row.
                    let at = i.planAt ?? Date(), what = PlanBook.arrived(i.next)
                    if why == "You stopped it." { Runner.later(p, at, what, 120) } else { Runner.left(p, at, what, why, failed: true) }
                    remove(id)
                } else if i.every != nil { used(id) } else { if i.kind == .yours, let p = i.plan { Runner.did(p, why, "") }; cut(id, why) }
            }
        }
    }
    /// The emergency stop: nothing goes on by itself that the person has just stopped. What was planned stays planned.
    func halt() {
        q.async { [self] in
            for i in items {
                switch i.kind {
                case .yours:
                    if asleep(i), let p = i.plan { Runner.did(p, "You stopped everything.", "") }
                    if items.contains(where: { $0.kind == .cut && ($0.of == i.id || $0.task == i.task) }) { remove(i.id) } else { cut(i.id, "You stopped everything.") }
                case .later: planned(i.id)
                case .cut: break
                }
            }
        }
    }
    /// The person has just said that they do not want something: that holds for what waits as well, whatever its command allowed.
    func forbid(_ no: [Risk.Kind], _ text: String, sure: Bool) {
        q.async { [self] in
            // A plan speaks for itself. A command that waits for Claude's limit to end is none.
            for n in items.indices where (items[n].kind != .later || !items[n].why.isEmpty) && !running.values.contains(items[n].id) {
                let l = live[items[n].id]
                l?.permit = l?.permit?.without(no)
                items[n].own = (items[n].own ?? "") + "\n" + Unfinished.refusal(no, text, sure: sure)
                if items[n].kind == .yours { items[n].task = clean(items[n].task + "\nSince then they have said: " + text, 1800) }
            }
            changed()
        }
    }
    /// What of it becomes the person's own words: all of it, or only the no in it when anybody may have said it (“don’t send it to her, send it to me”).
    static func refusal(_ no: [Risk.Kind], _ text: String, sure: Bool) -> String { sure ? clean(text, 400) : no.map { "Don’t \(verbs[$0] ?? $0.rawValue + " it")." }.joined(separator: " ") }
    private static let verbs: [Risk.Kind: String] = [.public: "post it", .forever: "delete it for good", .power: "restart the Mac", .shell: "run a command", .settings: "change a setting"]

    func hears(_ m: Meant) {
        q.async { [self] in
            for n in items.indices where (items[n].kind != .later || !items[n].why.isEmpty) && !running.values.contains(items[n].id) { let l = live[items[n].id]; l?.permit = l?.permit?.hearing(m) }
        }
    }

    /// "You've hit your limit · resets 5pm", "… resets Dec 24, 9am"
    static func resets(_ why: String, now: Date = Date()) -> Date? {
        guard why.lowercased().contains("limit"), let r = why.range(of: "resets?(?: at| on)? [^·()\\n]{1,24}?[ap]m", options: [.regularExpression, .caseInsensitive]) else { return nil }
        let t = why[r].replacingOccurrences(of: "^resets?(?: at| on)? ", with: "", options: [.regularExpression, .caseInsensitive]).replacingOccurrences(of: " at ", with: ", ")
        if let d = time(t, now: now) { return d.addingTimeInterval(60) }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.defaultDate = Calendar.current.startOfDay(for: now)
        for p in ["MMM d, ha", "MMM d, h:mma", "MMM d, h a", "MMM d, h:mm a"] {
            f.dateFormat = p
            if var d = f.date(from: t) { if d < now { d = Calendar.current.date(byAdding: .year, value: 1, to: d) ?? d }; return d.timeIntervalSince(now) < 86_400 * 40 ? d.addingTimeInterval(60) : nil }
        }
        return nil
    }
    private func ask(about i: Item) {
        Widgets.shared.show(Widget(id: "unfinished.\(i.id)", kind: .choices(question: "“\(clean(i.what, 160))”\n\(i.why)", answers: ["Continue", "Drop it"]), title: "Not finished yet", symbol: "arrow.uturn.forward", seconds: 90))
    }
    /// Something went wrong that is not the person's doing: they can take it up again with one press.
    func offer(_ why: String) { q.async { if let i = self.items.last(where: { $0.kind == .cut && !$0.going }), i.why == clean(why, 200) { self.ask(about: i) } } }

    // MARK: going on

    /// A button of a card (main thread).
    func chosen(_ card: String, _ answer: String) {
        let since = AgentHub.shared.stops
        q.async { [self] in
            let id = card == "yours" ? items.last { $0.kind == .yours && !$0.going }?.id : Int(card.split(separator: ".").last ?? "")
            guard let id, let n = index(id) else { Widgets.shared.close(card); return }
            let i = items[n]
            switch answer {
            case "I’m done": go(i, "The user says that they are done.", .person, since: since)
            case "Continue", "Start now", "Do it now": go(i, "The user has pressed “\(answer)”.", .person, since: since)
            case "Skip this time": Widgets.shared.close(card); used(id)
            case "Not this time": leave(id, "You left it out."); remove(id); Bar.shared.nod("Not this time")
            case "In 10 minutes" where i.planned: Runner.later(i.plan ?? 0, i.planAt ?? Date(), PlanBook.arrived(i.next), 600); remove(id); Bar.shared.nod("In 10 minutes")
            case "In 10 minutes":
                Widgets.shared.close(card)
                let then = Date().addingTimeInterval(600)
                if i.at != nil { items[n].at = then }
                items[n].notBefore = then; live[id]?.due = false; live[id]?.held = false
                changed()
            case "Stop waiting", "Drop it": giveUp(id); Bar.shared.nod(answer == "Drop it" ? "Dropped" : "I’m not waiting any more")
            default: Widgets.shared.close(card)
            }
        }
    }
    /// The person has closed a card with its x (main thread). “Starting in a moment”: then not now.
    func closed(_ card: String) {
        guard card.hasPrefix("unfinished."), let id = Int(card.dropFirst("unfinished.".count)) else { return }
        q.async { [self] in
            guard let i = items.first(where: { $0.id == id }), i.kind == .later, !i.going, let l = live[id], l.due, !l.held else { return }
            if i.planned { leave(id, "You left it out."); remove(id); Bar.shared.nod("Not this time") }
            else if i.every != nil { used(id); Bar.shared.nod("Not this time") } else { l.held = true; Bar.shared.nod("Put off. It is under “pending”") }
        }
    }
    /// The person continues an entry with words or from the list. `adding`: what they want besides (“I've paid, now send it to Anna”).
    func resume(_ id: Int, _ says: String, adding: String = "", sure: Bool = true) {
        let since = AgentHub.shared.stops
        q.async { if let i = self.items.first(where: { $0.id == id }) { self.go(i, says, .person, adding: adding, since: since, sure: sure) } }
    }

    /// Who says that it goes on: what was waited for has come, Claude is to have a look, or the person themselves. Then their own words count again.
    private enum Voice { case sure, look, person }

    /// On to Claude. On q. The entry stays on the list until Claude has begun with it (see `began`).
    private func go(_ entry: Item, _ why: String, _ voice: Voice, check: Bool = false, adding: String = "", since: Int? = nil, sure: Bool = true) {
        guard let l = live[entry.id], let n = index(entry.id), !items[n].going else { return }        // once is enough
        let since = since ?? AgentHub.shared.stops
        guard !Safety.shared.stopped else {
            l.due = false; l.held = false
            if voice == .person { Bar.shared.append("Not done: emergency stop is engaged. Press Resume in the notch first.", .error) }
            return
        }
        l.due = false; l.held = false; l.hushed = false; l.disturbed = false; l.asked = nowNs()
        l.front = Engine.shared.frontPid; l.told = l.last ?? l.base
        items[n].going = true; items[n].notBefore = nil
        // Its words may have been changed while it waited.
        if items[n].planned, let p = PlanBook.shared.current(items[n].plan ?? 0, PlanBook.arrived(items[n].next)), p.task != items[n].next {
            items[n].what = clean(p.name, 200); items[n].next = p.task; items[n].task = clean(p.task, 1500); items[n].own = p.own ?? ""; items[n].asked = p.asked
        }
        if !adding.isEmpty {
            items[n].task = clean(items[n].task + "\n" + adding, 1800)
            if sure { items[n].own = [items[n].own ?? "", adding].filter { !$0.isEmpty }.joined(separator: "\n") }
        }
        // A plan is about what it says, and not about whatever else stood in the command that it came from.
        let i = items[n], plan = i.kind == .later && i.why.isEmpty, ago = Unfinished.span(-i.since.timeIntervalSinceNow)
        let room = i.task.isEmpty || plan && i.task == clean(i.next, 1500) ? "" : plan ? "\n\nIt came from this command, whose other parts are not meant now: “\(i.task)”" : "\n\nTheir task was: “\(i.task)”"
        // They had stopped it: then only they bring back what they had allowed for it, and not a voice that may be anybody's.
        let ended = !sure && i.kind == .cut && i.why.hasPrefix("You stopped"), kept = ended ? nil : l.permit, before = i.asked?.pair
        var permit = kept
        if permit == nil, voice == .person, let own = i.own, !own.isEmpty { permit = Permit.State(for: own, sure: !ended, earlier: before); if i.kind == .later { permit = permit?.only(for: i.next) } }
        // (After a restart, what they have just added stands in `own` already. What anybody may have added does not, and can only take something back.)
        if !adding.isEmpty, kept != nil || !sure { let more = Permit.State(for: adding, sure: sure); permit = permit.map { more.joined(with: $0) } ?? more }
        if i.planned, permit == nil, let own = i.own, !own.isEmpty { permit = Permit.State(for: own, earlier: before).only(for: i.next) }
        // An everyday thing, such as opening an app: Claude9 does that itself, and Claude is only asked when it does not work.
        if i.planned, adding.isEmpty, !AgentHub.shared.running, let able = Local.shared.able(i.next) {
            Runner.began(i.plan ?? 0, i.planAt ?? Date(), run: nil, what: PlanBook.arrived(i.next))
            Widgets.shared.close(Unfinished.card(i))
            changed()
            able.run(permit) { how in self.q.async { self.byItself(i, how, permit, voice, since) } }
            return
        }
        let text: String, title: String
        switch i.kind {
        case .later where i.planned:
            title = clean(i.what, 60)
            text = Runner.text(i.plan ?? 0, i.next, at: i.planAt ?? Date(), byHand: voice == .person)
        case .yours:
            title = voice == .look ? "Having a look…" : "Thanks, carrying on…"
            let words = i.until.map { "“\($0)” to show" } + i.gone.map { "“\($0)” to go" }
            text = "<handback>You had handed this to the user \(ago) ago (\(i.app)\(i.window.isEmpty ? "" : ", “\(clean(i.window, 80))”")): “\(i.what)”\(words.isEmpty ? "" : " (and waited for \(words.joined(separator: ", ")))"). \(why)"
                + (i.next.isEmpty ? "" : " What comes next, as you put it then: \(i.next)") + room + "</handback>\n"
                + (KeptOut.has(i.bundle) ? "You cannot look into \(i.app): the user keeps Claude9 out of it." : l.pid == 0 || l.front == l.pid || l.front == 0 ? "Look at <now>." : "In front now is \(appName(l.front)), so <now> does not show it: read \(i.app) with `see` and app “\(i.app)” before you decide.")
                + " If it is done, go on with their task at once, to its end. What you have done of it since then, do not do again; if nothing is left to do, end with “.”."
                + (voice == .person
                   ? " They say that it is done: believe them. If the screen does not show it, the page may be old: load it again, or look where it would stand, unless that would send something twice. Only if it is certainly not done, hand it over again with the same {\"yours\":…}, and say in one sentence in `say` what is still missing."
                   : " If it is not done yet, hand it over again with the same {\"yours\":…} and write nothing.")
                + " If it did not work and they can try again (declined, a wrong code), hand it over again as well, with one sentence about it in `say`. Only if they have given it up, say so in a sentence and end."
        case .later where !i.why.isEmpty: fallthrough
        case .cut:
            title = "Going on with it…"
            text = "<unfinished>This was not finished \(ago) ago (\(i.why)).\(room)\(i.next.isEmpty || clean(i.next, 1500) == i.task ? "" : "\nWhat was to be done then: \(i.next)")</unfinished>\nSee in <now> and in the conversation how far it got, and go on from there to its end. Do not begin again with what is done already."
        case .later:
            title = clean(i.what, 60)
            text = "<later>Planned \(ago) ago, and it is time now (\(why)): \(i.next)\(room)</later>\n"
                + (check ? "See first that it is really so\(l.front == l.pid ? "" : " (`see` with app “\(i.app)”)"). If it is, do it now. If it is not, \(i.every == nil ? "plan it again with the same {\"later\":…} and " : "")write nothing." : "Do it now.")
        }
        if voice == .look { card(i, looking: true) } else { Widgets.shared.close(Unfinished.card(i)) }
        changed()
        AgentHub.shared.goOn(text, title: title, task: plan ? i.next : i.task, own: plan && !i.planned ? "" : i.own ?? "", asked: plan && !i.planned ? nil : i.asked, item: i.id, permit: permit,
                             quiet: i.planned && voice != .person && !l.loud ? title : nil, since: since)
    }
    /// Claude9 has done a plan itself, or tried to. On q.
    private func byItself(_ i: Item, _ how: Local.Able.End, _ permit: Permit.State?, _ voice: Voice, _ since: Int) {
        guard items.contains(where: { $0.id == i.id }), let p = i.plan else { return }
        switch how {
        case .done(let said): Runner.did(p, nil, said); remove(i.id)
        case .stopped: Runner.did(p, "You stopped it.", ""); remove(i.id)
        case .failed(let why):
            AgentHub.shared.goOn(Runner.text(p, i.next, at: i.planAt ?? Date(), byHand: voice == .person) + "\nClaude9 has just tried this by itself, and it did not work: \(clean(why, 400))",
                                 title: clean(i.what, 60), task: i.next, own: i.own ?? "", asked: i.asked, item: i.id, permit: permit,
                                 quiet: voice != .person && live[i.id]?.loud != true ? clean(i.what, 60) : nil, since: since)
        }
    }
    /// It waits for its moment, and meanwhile the plan was changed, switched off or paused, or this time was left out: then it does not begin.
    private func dropped(_ i: Item) -> Bool {
        guard i.kind == .later, let p = i.plan else { return false }
        if i.planned, i.byHand != true {
            guard let why = PlanBook.shared.unwanted(p, i.planAt ?? Date(), PlanBook.arrived(i.next)) else { return false }
            leave(i.id, why)
        } else if let plan = PlanBook.shared.plan(p), plan.on || i.byHand == true { return false }        // what Claude's limit has cut off goes on, as long as there is a plan that wants it
        remove(i.id)
        return true
    }
    private func resting(_ i: Item) -> Bool { i.plan != nil && !i.planned && i.byHand != true && PlanBook.shared.paused != nil }

    static func span(_ s: Double) -> String { s < 90 ? "\(max(Int(s), 1)) s" : s < 5400 ? "\(Int(s / 60)) min" : s < 172_800 ? "\(Int(s / 3600)) h" : "\(Int(s / 86_400)) days" }

    // MARK: watching

    /// What goes with an entry from now on. `again`: after a restart of Claude9.
    private func watched(_ i: Item, _ pid: pid_t, _ permit: Permit.State?, again: Bool = false) -> Live {
        let l = Live()
        l.permit = permit
        // After a restart: what has come since it was planned has arrived, although nobody saw it come.
        if let f = i.file { l.files = Unfinished.files(f).map { Set($0.filter { !again || $0.changed <= i.since }.map(\.key)) } }
        l.wasAway = again && i.back             // whoever has started Claude9 anew is there
        l.dialog = i.kind == .yours && !again && Unfinished.macAsks
        watch(i, l, pid, again: again)
        return l
    }
    /// The window as it is now is what everything later is compared with. `again`: nobody knows what has happened to it in between.
    private func watch(_ i: Item, _ l: Live, _ pid: pid_t, again: Bool) {
        l.pid = pid; l.window = nil; l.fields = []; l.holders = [:]; l.painted = []; l.last = nil; l.seen = -1; l.blind = false
        l.base = Look(title: i.window)
        guard i.kind != .cut, i.kind == .yours || !i.until.isEmpty || !i.gone.isEmpty else { return }
        guard pid != 0, may(pid) else { l.blind = i.kind == .yours && !l.dialog; return }
        let (s, _) = Engine.shared.see(pid: pid)
        l.window = s.windowElement
        var (look, fields) = Unfinished.look(s, page: Unfinished.address(s))
        l.fields = fields.compactMap { Engine.shared.element(id: $0) }
        look.text += drawn(i, l, s)
        l.acts = Engine.shared.acts(pid)
        l.seen = Engine.shared.changes(pid)
        l.base = look
        _ = scrolled(i, l, s, look.text)        // what holds the words that are to go, while they are still in view
        guard again else { return }
        // Words that show count, whether they have come since or not: Claude looks before it goes on. Another page is new altogether.
        let there = i.gone.map(Unfinished.plain).filter { !$0.isEmpty && look.text.contains($0) }
        if Unfinished.name(i.window) != Unfinished.name(look.title) { l.base = Look(title: i.window) }
        for w in i.until.map(Unfinished.plain) where !w.isEmpty { l.base.text = l.base.text.replacingOccurrences(of: w, with: " "); if Unfinished.plain(l.base.title).contains(w) { l.base.title = "" } }
        l.base.text += there.map { " " + $0 }.joined()
    }

    /// Whether that window may be read at all: not in private apps, and not while the person has switched watching off.
    private func may(_ pid: pid_t) -> Bool { if case .blocked = cachedPolicy(pid) { return false }; return Engine.shared.alwaysWatch || testMode }
    /// macOS itself is asking something: for a password, a permission. (Its windows are never read, only that they are there.)
    private static var macAsks: Bool {
        Screen.windows().contains { $0.frame.width > 180 && $0.frame.height > 80 && systemPromptApps.contains(NSRunningApplication(processIdentifier: $0.pid)?.bundleIdentifier ?? "") }
    }

    /// The address of the page in a browser window, without the part behind #.
    private static func address(_ s: Snapshot) -> String {
        guard isBrowser(s.pid), !s.nodes.isEmpty else { return "" }
        for part in [2, 3, 4] {
            guard var e = Engine.shared.element(id: s.nodes[s.nodes.count * (part - 1) / part].id) else { continue }
            var found = ""
            for _ in 0..<40 {
                if axString(e, "AXRole") == "AXWebArea", let u = axAttr(e, "AXURL") as? URL { found = u.absoluteString.components(separatedBy: "#")[0] }      // the outermost one is the page
                guard let p = axElement(e, "AXParent") else { break }
                e = p
            }
            if !found.isEmpty { return found }
        }
        return ""
    }

    /// In a window that draws its own content the words are in the picture only. Is there no picture now (it is covered),
    /// the words that were to go are still where they were.
    private func drawn(_ i: Item, _ l: Live, _ s: Snapshot) -> String {
        guard !(i.until.isEmpty && i.gone.isEmpty), Senses.isPoor(s) else { return "" }
        var out = i.until.filter { Senses.shows($0, s) ?? false }.map(Unfinished.plain)
        for w in i.gone {
            let p = Unfinished.plain(w), seen = Senses.shows(w, s)
            if seen == true { l.painted.insert(p) } else if seen == false { l.painted.remove(p) }
            if l.painted.contains(p) { out.append(p) }
        }
        return out.map { " " + $0 }.joined()
    }
    /// The list holds only what is in view. Words that were to go, and are missing in it: does what held them still say them?
    private func scrolled(_ i: Item, _ l: Live, _ s: Snapshot, _ text: String) -> String {
        var out = ""
        for w in i.gone.map(Unfinished.plain) where !w.isEmpty {
            if text.contains(w) {
                l.holders[w] = s.nodes.lazy.filter { Unfinished.plain($0.fullLabel + " " + $0.fullValue).contains(w) }.prefix(4).compactMap { Engine.shared.element(id: $0.id) }
            } else if l.holders[w]?.contains(where: { e in ["AXValue", "AXTitle", "AXDescription"].contains { Unfinished.plain(axString(e, $0) ?? "").contains(w) } }) ?? false { out += " " + w }
        }
        return out
    }

    private func wake() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + 0.4, repeating: 0.4, leeway: .milliseconds(80))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume(); timer = t
    }
    private func sleep() { timer?.cancel(); timer = nil }

    /// Seconds since the person pressed something. In tests nobody does, unless the test says so: whoever uses the Mac meanwhile does not count.
    private static var idle: Double { testMode ? touched == 0 ? 1e6 : msSince(touched) / 1000 : Activity.buttonHeld ? 0 : Activity.pressAge }
    private static var touched: UInt64 = 0

    private func tick() {
        guard !Safety.shared.stopped else { return }
        if ScreenLock.blocked {                 // whoever locks the Mac goes away
            for i in items where i.back && !i.going { live[i.id]?.wasAway = true; live[i.id]?.here = false }
            return
        }
        let busy = AgentHub.shared.running, idle = Unfinished.idle, calm = self.calm
        for i in items where i.kind != .cut && !i.going {
            guard let l = live[i.id], !l.due else { continue }
            if let t = i.notBefore, t.timeIntervalSinceNow > 0 { continue }
            if i.kind == .later, let why = come(i, l) {
                if dropped(i) || resting(i) { continue }
                // A plan that needs no screen disturbs nobody. It only stays out of a conversation that is going on.
                // One after the other, also when Claude9 does it alone: what one of them may do is not for the next.
                if i.planned, !l.loud { if !busy, AgentHub.shared.free, !Island.writing, !items.contains(where: { $0.planned && $0.going }) { go(i, why, .sure); return }; continue }
                // Nobody is interrupted in the middle of a word.
                if !busy, idle > calm { announce(i, l, why) }
                continue
            }
            // While Claude works, nothing is concluded from what the window does.
            guard !busy, i.kind == .yours || !i.until.isEmpty || !i.gone.isEmpty else { continue }
            let since = msSince(l.asked) / 1000
            if l.dialog {
                guard since > 1, !Unfinished.macAsks else { continue }
                l.dialog = false
                go(i, "Claude9 has noticed: the question of macOS is no longer open.", .look)
                continue
            }
            find(i, l)
            guard !l.blind, l.pid != 0, may(l.pid), let now = read(l, i) else { continue }
            // Words that are to go count from the moment that they have been seen. In a plan that comes back, words that are to show count anew once they are gone.
            for w in i.gone.map(Unfinished.plain) where !w.isEmpty && !l.base.text.contains(w) && now.text.contains(w) { l.base.text += " " + w; l.sign = nil }
            if i.every != nil { for w in i.until.map(Unfinished.plain) where !w.isEmpty && l.base.text.contains(w) && !now.text.contains(w) && !now.partial { l.base.text = l.base.text.replacingOccurrences(of: w, with: " "); l.sign = nil } }
            let sign = l.sign ?? Unfinished.sign(i, l.base, now)
            l.sign = sign
            if case .left = sign { if l.missing == 0 { l.missing = nowNs() } } else { l.missing = 0 }
            // Claude itself has worked in that app: a window that looks different then says nothing about the person. Words that were waited for do, whoever has brought them up.
            let acts = Engine.shared.acts(l.pid)
            if acts != l.acts {
                switch sign {
                case .words: l.acts = acts
                case .left:
                    guard !now.open || Unfinished.name(now.title) == Unfinished.name(l.base.title) || !now.page.isEmpty && now.page == l.base.page else { continue }      // Claude has turned the page: until it is in front again
                    l.acts = acts
                default:
                    l.acts = acts
                    if !Unfinished.away(l.base, now) { l.rebase(now) }
                    continue
                }
            }
            // What still happens right after the handover, before they have touched anything, is Claude's own last click at work.
            if i.kind == .yours, i.tries == 0, since < (testMode ? 1.5 : 6), idle > since {
                switch sign {
                case .words: break                                  // except for what was waited for: they may do it on their phone, or with a finger
                case .left, .change(_, .phrase): continue           // looked at when that time is over
                default:
                    if case .change = sign { l.hushed = true }
                    l.rebase(now); continue
                }
            }
            // It may have been their finger all the same, on a page that says so in words nobody has thought of. One look finds out.
            if !now.fields.isEmpty { l.hushed = false }
            if l.hushed, sign == .nothing, i.kind == .yours, since > (testMode ? 3 : 15), idle > 2.5, msSince(l.movedAt) > 1200, now.open, !Unfinished.away(l.base, now), ready(l) {
                l.hushed = false
                go(i, "The window changed right after you had handed it over, and it asks for nothing any more\(now.title.isEmpty ? "" : " (“\(clean(now.title, 80))”)"). Claude9 cannot tell whether that was it.", .look)
                continue
            }
            switch Unfinished.judge(sign, tries: i.tries, Pace(idle: idle, rest: msSince(l.movedAt) / 1000, since: since, missing: l.missing == 0 ? 0 : msSince(l.missing) / 1000)) {
            case .wait: break
            case .done(let why):
                if i.kind == .later { if idle > calm { announce(i, l, why, check: true) } } else if ready(l) { go(i, "Claude9 has noticed: \(why).", .sure) }
            case .look(let why):
                if i.kind == .yours, ready(l) { go(i, "It may be done: \(why)\(now.title.isEmpty ? "" : " (“\(clean(now.title, 80))”)"). Claude9 cannot tell for certain.", .look) }
            }
        }
    }
    /// Is this a moment to take the screen? (Not on this queue.)
    var isCalm: Bool { let c = q.sync { calm }; return Unfinished.idle >= c && !Island.writing }
    /// Nobody has been at the Mac for a while.
    static var alone: Bool { idle >= 120 }
    /// How long nobody may have touched anything before a plan takes the screen. With their own part of something in front of
    /// them, they may just be waiting for the code from their bank.
    private var calm: Double {
        let front = Engine.shared.frontPid
        return items.contains { $0.kind == .yours && !$0.going && live[$0.id]?.pid == front } ? 60 : 2.5
    }
    /// They have gone on to something else in another app: it waits for a longer pause before it takes the screen.
    private func ready(_ l: Live) -> Bool { Engine.shared.frontPid == l.pid || Unfinished.idle > 3.5 }

    /// The app was not running when Claude9 started, or has been opened anew since: then what is watched for may show in the one that runs now.
    private func find(_ i: Item, _ l: Live) {
        guard !i.bundle.isEmpty, l.pid == 0 || i.kind == .later && !Unfinished.runs(l.pid), msSince(l.sought) > (testMode ? 500 : 3000) else { return }
        l.sought = nowNs()
        if let p = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == i.bundle && !$0.isTerminated }) { watch(i, l, p.processIdentifier, again: true) }
    }

    /// The window as it is now, read only when something in it has changed, or every few seconds.
    private func read(_ l: Live, _ i: Item) -> Look? {
        let n = Engine.shared.changes(l.pid), old = -i.since.timeIntervalSinceNow > 1800
        if n == l.seen, let last = l.last, msSince(l.readAt) < (old ? 8000 : 2500) { return last }
        guard msSince(l.readAt) > (old ? 2500 : Engine.shared.frontPid == l.pid ? 350 : 900) else { return l.last }
        l.seen = n; l.readAt = nowNs()
        guard Unfinished.runs(l.pid) else { let gone = Look(open: false, quit: true); if l.last != gone { l.last = gone; l.movedAt = nowNs() }; return gone }
        let (s, _) = Engine.shared.see(pid: l.pid)
        var now = Unfinished.look(s, page: Unfinished.address(s)).0
        if let w = l.window, s.windowElement.map({ !CFEqual(w, $0) }) ?? true {
            if let t = axString(w, "AXTitle") { now.elsewhere = s.windowElement != nil; if now.elsewhere { now.title = t; now.page = "" } } else { now.open = false }
        }
        // Scrolled out of sight is not gone. Hidden by the app is: it still answers then, but its parent no longer counts it.
        if !l.base.fields.isEmpty, now.fields.isEmpty, now.open, l.fields.contains(where: { f in
            guard axString(f, "AXRole") != nil else { return false }
            guard let p = axElement(f, "AXParent"), let all = axAttr(p, "AXChildren") as? [AXUIElement] else { return true }
            return all.contains { CFEqual($0, f) }
        }) { now.fields = l.base.fields }
        now.text += drawn(i, l, s)
        now.text += scrolled(i, l, s, now.text)
        if now != l.last {
            if let last = l.last, last.names != now.names || last.title != now.title || last.page != now.page || last.open != now.open { l.movedAt = nowNs() }
            l.last = now
        }
        return now
    }

    /// Is it time? nil: not yet.
    private func come(_ i: Item, _ l: Live) -> String? {
        if let at = i.at, at.timeIntervalSinceNow <= 0 {
            let only = i.file == nil && !i.back && i.until.isEmpty && i.gone.isEmpty
            return only ? "it is \(Unfinished.when(Item(id: 0, kind: .later, what: "", at: at)))" : "its time has come"
        }
        if i.back {
            let away = testMode ? Unfinished.idle : Activity.anyAge
            if away > 120 { l.wasAway = true; l.here = false } else if l.wasAway, away < 3 { l.here = true }
            if l.here { return "the user is back" }             // from then on, until there is a moment for it
        }
        if let f = i.file, msSince(l.listed) > 900 {
            l.listed = nowNs()
            guard let all = Unfinished.files(f) else { return nil }
            // The first look that has worked: what is older than the plan has not arrived.
            let known = l.files ?? Set(all.filter { $0.changed <= i.since }.map(\.key)); l.files = known
            guard let new = all.first(where: { $0.whole && !known.contains($0.key) }) else { l.arrived = nil; return nil }
            if let a = l.arrived, a.path == new.path, a.size == new.size { if msSince(a.at) > 1600 { l.arrived = (new.path, new.key, new.size, a.at); return "\((new.path as NSString).lastPathComponent) has arrived: \(new.path)" } }
            else { l.arrived = (new.path, new.key, new.size, nowNs()) }
        }
        return nil
    }

    /// It is time for something that was planned. The person sees it coming, and can put it off.
    private func announce(_ i: Item, _ l: Live, _ why: String, check: Bool = false) {
        l.due = true; l.held = false
        // (Whether it still makes sense hours later was decided when the plan was made.)
        let late = !i.planned && i.at.map { -$0.timeIntervalSinceNow > 900 } ?? false
        var once = i; once.every = nil; once.notBefore = nil
        Widgets.shared.show(Widget(id: Unfinished.card(i), kind: .choices(question: i.what, answers: [late ? "Do it now" : "Start now", i.every == nil ? "In 10 minutes" : "Skip this time", i.planned ? "Not this time" : "Drop it"]),
                                   title: late ? "This was planned for \(Unfinished.when(once))" : "Starting in a moment", symbol: "clock.badge", seconds: 0))
        guard !late else {                      // hours too late: not without asking
            if i.every != nil { used(i.id) }    // whatever becomes of the card, the next time comes
            return
        }
        begin(i, why, check, in: testMode ? 0.5 : 6)
    }
    /// After the few seconds in which the person can put it off, and not while they are writing or clicking.
    private func begin(_ i: Item, _ why: String, _ check: Bool, in s: Double) {
        q.asyncAfter(deadline: .now() + s) { [weak self] in
            guard let self, let now = self.items.first(where: { $0.id == i.id }), let l = self.live[i.id], l.due, !l.held, !now.going, now.at == i.at else { return }
            if self.dropped(now) { return }
            if self.resting(now) { return self.planned(now.id) }        // it is announced again when the plans go on
            // These seconds are for the file, too: is it still being written, it has not arrived.
            if let a = l.arrived, let f = now.file, !(Unfinished.files(f) ?? []).contains(where: { $0.path == a.path && $0.key == a.key && $0.size == a.size }) {
                l.due = false; l.arrived = nil; Widgets.shared.close(Unfinished.card(now)); return
            }
            if Unfinished.idle < max(2, self.calm - 0.5) { self.begin(i, why, check, in: 0.7) } else { self.go(now, why, .sure, check: check) }
        }
    }

    /// The person has shut this app, or opened it again (any thread). Their own step in it is no longer watched, or is again.
    /// What was to begin with words in it cannot begin that way any more, and they hear which that was.
    func rulesChanged(_ bundle: String, out: Bool) {
        q.async { [self] in
            var said: [String] = []
            for i in items where i.bundle == bundle {
                guard let n = index(i.id) else { continue }
                if out { items[n].window = "" }
                guard let l = live[i.id], i.kind != .cut else { continue }
                if i.kind == .yours {
                    l.told = nil; l.missing = 0; l.hushed = false; l.asked = nowNs()
                    let pid = Unfinished.runs(l.pid) ? l.pid : NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.processIdentifier ?? 0
                    watch(items[n], l, pid, again: !out)
                    if !i.going { card(items[n]) }
                } else if out, !(i.until.isEmpty && i.gone.isEmpty) {
                    let ends = i.at == nil && i.file == nil && !i.back
                    said.append(Unfinished.noLonger(i, ends: ends))
                    if ends { remove(i.id); continue }
                    items[n].until = []; items[n].gone = []
                    l.holders = [:]; l.painted = []; l.last = nil; l.rebase(Look())
                    if l.due, !l.held, !i.going { planned(i.id) }           // its other sign brings it anew
                }
            }
            changed()
            if !said.isEmpty { Bar.shared.append(said.joined(separator: "\n"), .note) }
        }
    }
    static func noLonger(_ i: Item, ends: Bool) -> String {
        var rest = i
        rest.until = []; rest.gone = []
        return "I no longer wait for \((i.until + i.gone).map { "“\(clean($0, 40))”" }.joined(separator: ", ")) in \(i.app): “\(clean(i.what, 80))” " + (ends ? "is off the list." : "stays on the list (\(when(rest))).")
    }

    // MARK: for others

    /// Another program that uses Claude9 waits for the person right here, up to `seconds`.
    func here(_ what: String, until: [String], gone: [String], pid: pid_t, seconds: Double, cancelled: () -> Bool) throws -> String {
        let l = Live(), i = Item(id: 0, kind: .yours, what: clean(what, 200), until: until, gone: gone, app: appName(pid))
        l.pid = pid
        let (s, _) = Engine.shared.see(pid: pid), t0 = nowNs()
        l.window = s.windowElement; l.base = Unfinished.look(s, page: Unfinished.address(s)).0; l.base.text += drawn(i, l, s); l.seen = Engine.shared.changes(pid)
        // One card for each program that waits, with its name: “I’m done” is for that one.
        let who = Caller.now, card = "yours.here.\(who.conn)"
        Unfinished.lock.withLock { Unfinished.pressed[card] = nil }
        Widgets.shared.show(Widget(id: card, kind: .choices(question: i.what, answers: ["I’m done", "Not now"]), title: "Your turn", symbol: "hand.point.up.left.fill",
                                   footer: [who.program.map { "for \(clean($0.short, 30))" } ?? "", i.app].filter { !$0.isEmpty }.joined(separator: " · "), seconds: 0))
        defer { Widgets.shared.close(card) }
        while msSince(t0) < seconds * 1000 {
            if cancelled() || Safety.shared.stopped { return "Stopped waiting." }
            try mayRead(pid)            // the person can shut the app in the middle of it
            if let p = Unfinished.lock.withLock({ Unfinished.pressed[card] }) { return p == "I’m done" ? "The user says that they are done." : "The user does not want to do it now." }
            if !ScreenLock.blocked, let now = q.sync(execute: { read(l, i) }) {
                switch Unfinished.judge(Unfinished.sign(i, l.base, now), tries: 0, Pace(idle: Unfinished.idle, rest: msSince(l.movedAt) / 1000, since: msSince(l.asked) / 1000)) {
                case .wait: break
                case .done(let why): return "Done: \(why)."
                case .look(let why): return "It may be done: \(why). Look, and wait again if it is not."
                }
            }
            usleep(200_000)
        }
        return "Still waiting for the user after \(Int(seconds)) s. Call this again to go on waiting."
    }
    private static var pressed: [String: String] = [:]
    static func press(_ card: String, _ answer: String) { lock.withLock { pressed[card] = answer } }

    /// For <now>: what Claude should know is still open.
    var line: String? {
        let l = all.filter { !$0.going && !$0.planned }.suffix(8).map { i -> String in
            switch i.kind {
            case .yours: return "#\(i.id) the user’s turn: “\(clean(i.what, 80))” (if that is over, or you go on with it now: {\"drop\":\(i.id)})"
            case .later: return "#\(i.id) \(Unfinished.when(i)): “\(clean(i.what, 80))”"
            case .cut: return "#\(i.id) not finished (\(clean(i.why, 60))): “\(clean(i.what, 80))”"
            }
        }
        return l.isEmpty ? nil : "Still open: " + l.joined(separator: "; ")
    }

    // MARK: words

    private static let doneWords: Set<String> = ["done", "finished", "i'm done", "im done", "i am done", "all done", "it's done", "its done", "that's done", "thats done", "paid", "i paid", "i've paid", "ive paid", "i have paid", "payment done",
        "payment is done", "payment made", "signed in", "i'm signed in", "logged in", "i'm logged in", "i'm in", "im in", "i did it", "did it", "i've done it", "ive done it", "i have done it", "ready", "i'm ready", "that's it", "you can continue", "you can go on", "you can carry on", "fertig", "erledigt", "listo", "ya está", "fini", "c'est fait", "pronto", "feito", "fatto"]
    private static let onWords: Set<String> = ["continue", "go on", "carry on", "keep going", "go ahead", "proceed", "resume", "continue it", "continue that", "continue this", "continue task", "continue with it", "continue with that", "go on with it", "go on with that", "carry on with it", "finish it", "finish that", "finish this", "finish task",
        "pick where you left off", "pick it where you left off", "continue where you left off", "carry on where you left off", "where were we", "where did we stop", "try again", "weiter", "mach weiter", "continúa", "sigue", "continua", "continuez", "vas-y"]
    /// “I've paid, now send it to Anna”: they are done, and say more. A single word has to stand for itself: “paid and unpaid bills” is something else.
    private static func doneAnd(_ typed: String) -> Bool {
        let t = plain(typed)
        return doneWords.contains { w in
            guard t.hasPrefix(w), let next = t.dropFirst(w.count).first else { return false }
            if ",.;:!–—".contains(next) { return true }
            return next == " " && w.contains(" ") && ["and", "now", "so", "then", "please", "-", "–", "—"].contains(String(t.dropFirst(w.count + 1).prefix { $0 != " " && $0 != "," }))
        }
    }
    static let noWords: Set<String> = ["stop waiting", "never mind", "nevermind", "forget it", "cancel", "cancel it", "cancel that", "drop it", "not any more", "not anymore", "leave it"]

    /// They fit many a question as well: only right after something has ended do they mean it.
    private static let looseWords: Set<String> = ["go ahead", "go on", "carry on", "proceed", "try again", "sigue", "vas-y"]
    /// These end the waiting even when Claude has just asked something.
    private static let stopWords: Set<String> = ["stop", "stop it", "stop that", "stop waiting", "halt", "abort", "enough"]
    /// What the suggestion under the empty field types.
    private static func goOn(_ i: Item) -> String { "continue “\(clean(i.what, 48))”" }

    /// "done", "continue", "never mind": when something waits for exactly that. `core`: the command without its polite words.
    /// When Claude has just asked the person something, “go ahead” and “never mind” are the answer to that, and go to Claude.
    func own(_ core: String, _ typed: String, sure: Bool = true) -> Local.Own? {
        let open = all.filter { $0.kind == .yours && !$0.going }, free = AgentHub.shared.free, atWork = AgentHub.shared.running
        // They are done, and want something more: one task, with what both of these allow.
        if let y = open.last, !Unfinished.doneWords.contains(core), Unfinished.doneAnd(typed) {
            return Local.Own(title: open.count > 1 ? "Carry on with “\(clean(y.what, 36))”" : "Carry on", symbol: "play.circle") {
                Bar.shared.nod("Carrying on"); self.resume(y.id, "The user says: “\(clean(typed, 400))”.", adding: typed, sure: sure)
            }
        }
        // Claude is busy with something else: what waits is next.
        if let y = open.last, atWork, Unfinished.doneWords.contains(core) {
            return Local.Own(title: "Carry on with “\(clean(y.what, 36))”", symbol: "play.circle") { Bar.shared.nod("That comes next"); self.resume(y.id, "The user says: “\(clean(typed, 80))”.", sure: sure) }
        }
        guard !atWork else { return nil }
        if let c = cut, typed == Unfinished.goOn(c) { return Local.Own(title: "Go on with “\(clean(c.what, 36))”", symbol: "arrow.uturn.forward") { self.resume(c.id, "", sure: sure) } }
        if let y = open.last {
            if Unfinished.doneWords.contains(core) || free && Unfinished.onWords.contains(core) {
                return Local.Own(title: open.count > 1 ? "Carry on with “\(clean(y.what, 36))”" : "Carry on", symbol: "play.circle") { Bar.shared.nod("Carrying on"); self.resume(y.id, "The user says: “\(clean(typed, 80))”.", sure: sure) }
            }
            if Unfinished.stopWords.contains(core) || free && (Unfinished.noWords.contains(core) || Local.ending.contains(core)) {
                return Local.Own(title: open.count > 1 ? "Stop waiting for “\(clean(y.what, 36))”" : "Stop waiting", symbol: "xmark.circle") {
                    self.giveUp(y.id, typed); Bar.shared.nod("I’m not waiting any more")
                }
            }
            return nil
        }
        if let c = cut, free, Unfinished.onWords.contains(core), !Unfinished.looseWords.contains(core) || fresh == c.id {
            return Local.Own(title: "Go on with “\(clean(c.what, 36))”", symbol: "arrow.uturn.forward") { self.resume(c.id, "", sure: sure) }
        }
        return nil
    }

    /// First in the row under the empty field.
    func ideas() -> [Idea] {
        if yours != nil { return [Idea(kind: "continue", title: "I’m done, carry on", symbol: "play.circle", command: "done")] }
        guard let c = cut, c.since.timeIntervalSinceNow > -7200 else { return [] }
        return [Idea(kind: "continue", title: "Continue “\(clean(c.what, 24))”", symbol: "arrow.uturn.forward", command: Unfinished.goOn(c))]
    }

    /// Claude ends its turn with "pay, and then I will go on" but has not handed it over: the sentence that says what they are to do.
    static func handover(in answer: String) -> String? {
        let t = answer.replacingOccurrences(of: "’", with: "'")
        var l: [String] = [], one = ""
        for c in t { if c == "\n" { l.append(one); one = "" } else { one.append(c); if ".!?".contains(c) { l.append(one); one = "" } } }
        l = (l + [one]).map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count > 2 }
        guard let n = l.lastIndex(where: { s in promise.contains { has($0, s) } && !has(offer, s) }), n >= l.count - 2, !l[n].hasSuffix("?"), l.last?.hasSuffix("?") != true else { return nil }
        // They do it ("once you've paid"), or it is about what they were told just before ("Pay with your card. When that's done, …").
        // "I've started the job. I'll open it when it's done" is about something else that has to finish.
        let before = n > 0 && !has(offer, l[n - 1]) ? l[n - 1] : nil, own = has(yourPart, l[n]), ready = has(done, l[n]), telling = has(tells, l[n])
        let told = before.flatMap { has(tells, $0) && has(part, $0) ? $0 : nil }
        guard own || told != nil && (ready || has(that, l[n])) || telling && (has(that, l[n]) || has(part, l[n])) || ready && (has(part, l[n]) || before.map { has(part, $0) || has(tells, $0) } ?? false) else { return nil }
        let say = (told ?? (own && !ready || telling ? l[n] : before ?? l[n])).trimmingCharacters(in: CharacterSet(charactersIn: " .!–—-•*"))
        return say.prefix(1).uppercased() + say.dropFirst()
    }
    /// It tells the person to do something.
    private static let tells = re("^(?:(?:ok|okay|now|then|so|just|please|next|first)[, ]+)*(?:pay|sign|log|enter|type|confirm|approve|scan|unlock|allow|accept|verify|choose|pick|select|fill|finish|connect|insert|try|use|put|check|press|tap|touch|click|complete|open|add|plug|look|have a|give|let(?! me\\b))\\b"
        + "|\\b(?:please|you(?:'ll)? (?:need to|have to|can|should|must|just|only)|needs? (?:your|you)\\b|need you\\b|your turn|up to you|only you can|waiting for you)")
    private static func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive]) }
    private static let promise = ["\\b(?:let me know|tell me|just say|say (?:so|done|\\S{1,3}done\\S{1,3}|it)|ping me|message me)\\b.{0,30}\\b(?:when|once|after|as soon as)\\b", "\\b(?:once|when|after|as soon as)\\b.{0,80}\\b(?:i'll|i will|i can|i'm going to|we can|we'll)\\b(?! (?:remind|tell|let you|notify|be able))",
        "\\b(?:i'll|i will|i can|we can|we'll)\\b(?! (?:remind|tell|let you|notify|be able)).{0,70}\\b(?:once|when|after|as soon as)\\b",
        "(?:^(?:after that|afterwards),?|\\bthen) (?:i'll|i will|i can|we can|we'll)\\b", "\\band (?:then )?(?:i'll|i will) (?:carry on|go on|continue|finish|do the rest|take it from there|take care of the rest)\\b"].map(re)
    /// Something that they could wish for, not something that is waited for.
    private static let offer = re("\\bif you(?:'d| would)? (?:want|like|need|prefer)\\b|\\b(?:when|whenever) you (?:like|want|need)\\b|\\bfeel free\\b|\\banything else\\b")
    private static let that = re("\\b(?:that|this|it)(?:'s| is| has been| was)? (?:done|finished|complete|completed|through|sorted|paid|gone|closed|approved|in)\\b|\\bthen\\b|\\bafter(?: that|wards)\\b")
    private static let done = re("\\byou(?:'re| are|'ve| have) (?:done|finished|through|ready)\\b(?! (?:to|for))")
    /// What only the person can do.
    private static let parts = "(?:pay|paid|paying|payment|check ?out|sign(?:ed)?[ -]?(?:in|up)|log(?:ged)?[ -]?(?:in|on)|password|passcode|passkey|code|pin|card|captcha|robot|verif(?:y|ied|ication)|confirm(?:ed)?|approv(?:e|ed|al)|touch id|face id|fingerprint|allow(?:ed)?|permission|enter(?:ed)?|fill(?:ed)?|choose|chosen|pick(?:ed)?|select(?:ed)?|sign(?:ed)?|signature|scan(?:ned)?|plug(?:ged)?|unlock(?:ed)?|finish(?:ed)?|connect(?:ed)?|insert(?:ed)?|accept(?:ed)?)"
    private static let part = re("\\b\(parts)\\b")
    /// "once you've paid", "after your payment": it is they who do it. Not "when it's finished, I'll open it for you".
    private static let yourPart = re("(?<!\\bfor )(?<!\\bto )\\byou(?:'ve|'re|'ll|r)?\\b\\W+(?:(?!(?:it|that|this|the|when|once|if|and|or|as|i)\\b)[\\w']+\\W+){0,2}?\(parts)\\b")

    // MARK: for tests

    func hook(_ a: [String: Any]) -> String {
        func look(_ v: Any?) -> Look {
            let d = v as? [String: Any] ?? [:], text = Unfinished.plain(d["text"] as? String ?? "")
            return Look(open: d["open"] as? Bool ?? true, quit: flag(d["quit"]), elsewhere: flag(d["elsewhere"]), title: d["title"] as? String ?? "", page: d["page"] as? String ?? "", text: text,
                        names: Set((d["names"] as? [String]) ?? text.split(separator: " ").map(String.init)), fields: Set(d["fields"] as? [String] ?? []), tabs: d["tabs"] as? [String] ?? [], silent: flag(d["silent"]), partial: flag(d["partial"]))
        }
        switch a["do"] as? String ?? "" {
        case "judge":
            let i = Item(id: 1, kind: .yours, what: "", until: a["until"] as? [String] ?? [], gone: a["gone"] as? [String] ?? [], tries: int(a["tries"]) ?? 0)
            switch Unfinished.judge(Unfinished.sign(i, look(a["base"]), look(a["now"])), tries: i.tries, Pace(idle: num(a["idle"]) ?? 10, rest: num(a["rest"]) ?? 10, since: num(a["since"]) ?? 1000, missing: num(a["missing"]) ?? 10)) {
            case .wait: return "wait"
            case .done(let w): return "done: \(w)"
            case .look(let w): return "look: \(w)"
            }
        case "asks": return Unfinished.handover(in: a["text"] as? String ?? "") ?? "nothing"
        case "time": return Unfinished.time(a["text"] as? String ?? "", now: Date(timeIntervalSince1970: num(a["now"]) ?? 0)).map { "\(Int($0.timeIntervalSince1970))" } ?? "no time"
        case "resets": return Unfinished.resets(a["text"] as? String ?? "", now: Date(timeIntervalSince1970: num(a["now"]) ?? 0)).map { "\(Int($0.timeIntervalSince1970))" } ?? "no time"
        case "next": return Unfinished.time(a["at"] as? String ?? "", now: Date(timeIntervalSince1970: num(a["now"]) ?? 0)).map { d in
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EEE HH:mm"
            return f.string(from: Unfinished.following(d, a["every"] as? String ?? "day", now: d.addingTimeInterval(num(a["after"]) ?? 1)))
        } ?? "no time"
        case "press": Unfinished.touched = nowNs(); return "ok"
        case "worked": return Unfinished.success(in: Unfinished.plain(a["text"] as? String ?? ""), before: "").map { "\($0.words) \($0.sure)" } ?? "nothing"
        case "closed": closed(a["card"] as? String ?? ""); return "ok"
        case "acted": Engine.shared.didAct(Engine.shared.frontPid); return "ok"
        case "front": Engine.shared.pretend(front: a["app"] as? String ?? ""); return appName(Engine.shared.frontPid)
        case "chosen": chosen(a["card"] as? String ?? "yours", a["text"] as? String ?? ""); return "ok"
        case "asked": let t = a["text"] as? String ?? ""; DispatchQueue.main.async { AgentHub.shared.pressed(t) }; return "ok"
        case "looks": return q.sync { items.compactMap { i in live[i.id].map { l in
            let n = l.last ?? l.base
            return "#\(i.id) “\(l.base.title)” now “\(n.title)” fields \(n.fields.sorted()) open \(n.open) hushed \(l.hushed) blind \(l.blind) sign \(l.sign.map { "\($0)" } ?? "none") acts \(l.acts)/\(Engine.shared.acts(l.pid)) asked \(Int(msSince(l.asked))) moved \(Int(msSince(l.movedAt))) idle \(Int(Unfinished.idle))"
        } }.joined(separator: "\n") }
        case "busy": return AgentHub.shared.running ? "yes" : "no"
        case "lock": ScreenLock.simulate(flag(a["on"])); return "ok"
        case "lag": Now.lag = num(a["ms"]) ?? 0; return "ok"
        case "may": return Permit.shared.state.says                     // what the running task may do without a question
        case "refused": return Permit.refused(in: a["text"] as? String ?? "").map(\.rawValue).joined(separator: " ")
        case "allowed": return q.sync { items.map { "“\($0.what)” \(live[$0.id]?.permit?.says ?? "nothing noted")" }.joined(separator: "\n") }
        case "due": return q.sync { items.filter { live[$0.id]?.due ?? false }.map(\.what).joined(separator: "\n") }
        case "planned": return q.sync { items.filter { $0.plan != nil }.map { "plan \($0.plan ?? 0) \($0.kind.rawValue)\($0.going ? " going" : "") “\($0.what)” \($0.why)" }.joined(separator: "\n") }
        case "list":
            return all.map { "#\($0.id) \($0.kind.rawValue)\($0.going ? " going" : "") “\($0.what)” tries \($0.tries)\($0.kind == .yours && $0.app.isEmpty ? "" : $0.kind == .yours ? " in \($0.app)" : "")\($0.why.isEmpty ? "" : " why \($0.why)")\($0.kind == .later ? " \(Unfinished.when($0))" : "")" }.joined(separator: "\n")
        default: return "unknown"
        }
    }
}

// MARK: - the card with everything that is open

extension Unfinished {
    static let items: [GalleryItem] = [
        GalleryItem(name: "pending", title: "Pending", symbol: "hourglass.circle", about: "What waits for you, what is planned for later, and what was not finished.",
                    words: ["pending tasks", "pending task", "whats pending", "what is pending", "what's pending", "unfinished", "unfinished tasks", "open tasks", "whats open", "what is open", "what's left", "what is left", "whats left", "what are you waiting for", "handoffs", "offene aufgaben", "tareas pendientes", "tâches en cours"],
                    make: { PendingBody($0) }),
    ]
}

final class PendingBody: GalleryBody {
    struct Line: Equatable { var id: Int, symbol: String, title: String, says: String, go: String?, job = false }
    static var sample: [Line]?          // pictures and tests

    private final class Row: NSView {
        let mark = Glyph(), title = islandLabel(13, .semibold, 1, lines: 2), says = islandLabel(11.5, .regular, 0.62, lines: 2)
        lazy var go = IslandButton("Continue", look: .accent) { [weak self] in self?.onGo() }
        lazy var drop = IslandButton("Drop") { [weak self] in self?.onDrop() }
        var onGo: () -> Void = {}, onDrop: () -> Void = {}
        override var isFlipped: Bool { true }
        override init(frame: NSRect) { super.init(frame: frame); for v in [mark, title, says, go, drop] as [NSView] { addSubview(v) } }
        required init?(coder: NSCoder) { fatalError("not used") }
        func set(_ l: Line) {
            mark.set(l.symbol, 14, .semibold, l.go == "I’m done" ? petAccent : CardLook.solid(0.7))
            CardLook.words(title, l.title); CardLook.words(says, l.says)
            go.title = l.go ?? ""; go.isHidden = l.go == nil; drop.isHidden = l.job
        }
        func fit(_ w: CGFloat) -> CGFloat {
            let x: CGFloat = 26, th = fitHeight(title, w - x)
            mark.frame = NSRect(x: 0, y: 0, width: 18, height: 18)
            title.frame = NSRect(x: x - 2, y: 0, width: w - x + 4, height: th)
            var y = th + 2
            let sh = fitHeight(says, w - x)
            says.frame = NSRect(x: x - 2, y: y, width: w - x + 4, height: sh); y += sh
            guard !go.isHidden || !drop.isHidden else { return y }
            y += 7
            var bx = x
            if !go.isHidden { go.frame = NSRect(x: bx, y: y, width: go.width, height: 24); bx += go.width + 8 }
            if !drop.isHidden { drop.frame = NSRect(x: bx, y: y, width: drop.width, height: 24) }
            return y + 24
        }
    }

    private let none = islandLabel(13, .regular, 0.66, lines: 3)
    private var lines: [Line] = [], rows: [Row] = []
    override init(_ a: [String: Any]) { super.init(a); none.stringValue = "Nothing is open. What waits for you, what is planned for later and what was cut off shows up here."; add(none) }
    required init?(coder: NSCoder) { fatalError("not used") }

    override var every: Double? { 1.5 }
    override var said: String { lines.isEmpty ? "nothing is open" : lines.map { "\($0.title) (\($0.says))" }.joined(separator: "; ") }
    override func tick() {
        let new = PendingBody.sample ?? PendingBody.now()
        guard new != lines else { return }
        lines = new
        while rows.count > new.count { rows.removeLast().removeFromSuperview() }
        while rows.count < new.count { let r = Row(); rows.append(r); add(r) }
        for (r, l) in zip(rows, new) {
            r.set(l)
            r.onGo = { l.job ? (l.go == "Open" ? Runner.open(l.id) : PendingBody.again(l.id)) : Unfinished.shared.resume(l.id, l.go == "I’m done" ? "The user says that they are done." : "The user has pressed “\(l.go ?? "")”.") }
            r.onDrop = { Unfinished.shared.giveUp(l.id) }
        }
        none.isHidden = !new.isEmpty
        onChange()
    }
    override func place(_ w: CGFloat) -> CGFloat {
        guard !lines.isEmpty else { let h = fitHeight(none, w); none.frame = NSRect(x: -2, y: 0, width: w + 4, height: h); return h }
        var y: CGFloat = 0
        for r in rows { if y > 0 { y += 14 }; let h = r.fit(w); r.frame = NSRect(x: 0, y: y, width: w, height: h); y += h }
        return y
    }

    /// What it has prepared by itself and nobody has looked at. That reads small files: not at every look.
    static func ready() -> [(id: Int, title: String)] {
        if kept.at.timeIntervalSinceNow < -6 { kept = (Date(), Runner.waiting) }
        return kept.l
    }
    private static var kept: (at: Date, l: [(id: Int, title: String)]) = (.distantPast, [])
    /// They have just opened it, or sent it away. Main thread.
    static func looked(at id: Int) { kept.l.removeAll { $0.id == id } }
    private static func now() -> [Line] {
        var l: [Line] = []
        for i in Unfinished.shared.all.reversed() where !Unfinished.shared.begun(i.id) {
            switch i.kind {
            case .yours: l.insert(Line(id: i.id, symbol: "hand.point.up.left.fill", title: i.what, says: i.going ? "Claude is looking at it" : "Waiting for you" + (i.app.isEmpty ? "" : " in \(i.app)"), go: i.going ? nil : "I’m done"), at: 0)
            case .later: l.append(Line(id: i.id, symbol: "clock", title: i.what, says: i.going ? "Begins as soon as Claude is free" : Unfinished.when(i).prefix(1).uppercased() + Unfinished.when(i).dropFirst(), go: i.going ? nil : "Now"))
            case .cut: l.append(Line(id: i.id, symbol: "arrow.uturn.forward", title: i.what, says: i.going ? "Goes on as soon as Claude is free" : i.why, go: i.going ? nil : "Continue"))
            }
        }
        guard Parts.own else { return Array(l.prefix(7)) }
        let made = ready()
        for j in Jobs.shared.all.prefix(8) {
            switch j.state {
            case .starting, .working: l.append(Line(id: j.id, symbol: "gearshape.2", title: clean(j.title, 90), says: "In the background: " + clean(j.doing.isEmpty ? "working" : j.doing, 90), go: nil, job: true))
            case .failed(let w): if (j.endedAt ?? j.startedAt).timeIntervalSinceNow > -86_400 { l.append(Line(id: j.id, symbol: "exclamationmark.circle", title: clean(j.title, 90), says: clean(w.isEmpty ? "It did not work" : Jobs.forPerson(w), 110), go: "Continue", job: true)) }
            case .stopped: if (j.endedAt ?? j.startedAt).timeIntervalSinceNow > -43_200 { l.append(Line(id: j.id, symbol: "stop.circle", title: clean(j.title, 90), says: "Stopped", go: "Continue", job: true)) }
            case .done: if let r = made.first(where: { $0.id == j.id }) { l.append(Line(id: j.id, symbol: "sparkles", title: r.title, says: "Prepared by itself", go: "Open", job: true)) }
            }
        }
        return Array(l.prefix(7))
    }
    static func again(_ id: Int) {
        if Safety.shared.stopped { return Bar.shared.append(stopNote, .error) }
        do { try Jobs.shared.tell(id, "Go on where you stopped, to the end."); Bar.shared.nod("Going on with it") } catch { Bar.shared.append((error as? C9Error)?.msg ?? "\(error)", .error) }
    }
}
