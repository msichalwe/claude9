import AppKit

/// What Nine brings by himself: one line in the notch with one button, at a good moment, and never two at a time. Whoever has
/// something to offer puts it here. When it comes up is decided in Runner (see `Auto.mayShow`), how it looks in Island. What
/// nobody has looked at is not lost: a dot stays on the notch, it is the first suggestion under the field, and “for you” lists it.
struct Offer {
    let id: String                              // the same id again replaces the one before
    var kind: String                            // "reply", "meeting", "ready" …: what is not wanted comes less often
    var line: String                            // one line, at most 64 characters: “Ana has been waiting since Monday”
    var button: String                          // at most 16: “Draft a reply”
    var pill = ""                               // the same without the line before it, at most 28: “Reply to Ana”
    var why = ""                                // one or two sentences more, for whoever puts the pointer on it
    var told = false                            // … or always under the line: only where a yes needs it (what is read, where it goes)
    var secs = 12.0                             // so long it stays when nobody touches it
    var symbol = "sparkles"
    var until: Date                             // of no use after that
    var weight = 0.5                            // 0…1. From 0.8 on it does not wait for the next quiet half hour
    var asked = false                           // they have asked for it themselves: it comes even when nothing else may come by itself
    var bare = ""                               // the same without a name. While others may be looking (Runner.watched) it comes up so, and its button brings it with the name
    var forGood = false                         // a yes to it holds from now on: an “okay” in passing is not enough for that
    var nameless = false                        // it says nothing about their things: it may stand there while others are looking, too
    fileprivate(set) var number = 0             // another one in its place has another number
    var still: () -> Bool = { true }            // is it still so? Asked just before it comes up, never on the main thread
    var shown: () -> Void = {}                  // it is on the screen for the first time
    var yes: () -> Void = {}                    // main thread
    var no: (_ closed: Bool) -> Void = { _ in } // main thread. Closed by the person, or (false) gone without an answer
    var over: (_ seen: Bool) -> Void = { _ in } // nobody has answered, and now its time is up or something newer takes its place. `seen`: somebody was there when it was on the screen. Any thread
}

/// Any thread.
enum Offers {
    enum End { case yes, closed, alone }        // alone: it went by itself, and nobody has answered
    /// `was`: it has been on the screen. `empty`: and nobody was there. `again`: so it has come a second time.
    /// `bare`: it is, or was last, on the screen without its name.
    private struct Kept { var o: Offer; let at: Date; var was = false, empty = false, again = false, bare = false; var seen: Bool { was && !empty } }
    private static let lock = NSLock()
    private static var list: [Kept] = [], up: String?, count = 0
    private static var lately: (id: String, at: UInt64, commands: Int)?         // it came up last, after so many commands, and has had no answer yet
    private static func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
    private static let most = 12

    /// `now`: the person has just asked for something, or starts Claude9 for the first time. It does not wait for a good moment.
    /// `was`: it had come up already before Claude9 was started again. Then it only waits.
    static func put(_ o: Offer, now: Bool = false, was: Bool = false) {
        var o = o
        o.line = short(o.line, 64); o.button = short(o.button, 16); o.pill = short(o.pill.isEmpty ? o.line : o.pill, 28); o.why = short(o.why, 230)
        if now { o.asked = true }
        guard !o.line.isEmpty, !o.button.isEmpty, o.until > Date() else { return }
        locked {
            let i = list.firstIndex { $0.o.id == o.id }
            // (A “yes” to what came up is not for another one in its place.)
            if let i, list[i].o.line == o.line { o.number = list[i].o.number } else { count += 1; o.number = count; if lately?.id == o.id { lately = nil } }
            // The same thing again, only fresher: it does not come up a second time for that.
            if let i { list[i].o = o } else { list.append(Kept(o: o, at: Date(), was: was)) }
            if list.count > most { list = Array(sorted(Date()).prefix(most)) }
        }
        changed()
        if now { bring(o.id) }
    }
    /// It comes out of the notch now, if it still is so and nothing else is open there. Any thread.
    static func bring(_ id: String) { DispatchQueue.global(qos: .utility).async { bring(id, 0) } }
    private static func bring(_ id: String, _ tries: Int) {
        guard let o = locked({ list.first { $0.o.id == id }?.o }) else { return }
        guard o.until > Date(), o.still() else { return drop(id) }
        DispatchQueue.main.async {
            guard has(id) else { return }
            let bare = !o.bare.isEmpty && Runner.watched
            var s = o
            if bare { s.line = short(o.bare, 64); s.button = "Show me"; s.why = ""; s.told = false }
            Island.shared.bring(s)
            // Something else is open there. What they have asked for tries again in a moment, the rest waits for its next turn.
            let new = locked { list.contains { $0.o.id == id && !$0.was } && (tries > 0 || trying.insert(id).inserted) }
            guard o.asked, new, tries < 12 else { if tries > 0 { locked { _ = trying.remove(id) } }; return }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) { bring(id, tries + 1) }
        }
    }
    private static var trying: Set<String> = []
    /// Something newer takes its place, or Claude9 is closed.
    static func leave(_ id: String) { if let k = locked({ list.first { $0.o.id == id } }) { drop(id); k.o.over(k.seen) } }
    static func quit() { for k in locked({ list }) where !k.seen { k.o.over(false) } }
    /// No longer true, or done in some other way. Nobody is asked, and it does not count as a no.
    static func drop(_ id: String) { drop { $0.id == id } }
    static func drop(where f: (Offer) -> Bool) {
        let gone = locked { () -> [String] in let g = list.filter { f($0.o) }.map(\.o.id); list.removeAll { g.contains($0.o.id) }; return g }
        guard !gone.isEmpty else { return }
        changed()
        DispatchQueue.main.async { for id in gone { Island.shared.withdraw(id) } }
    }

    private static func short(_ s: String, _ n: Int) -> String { clean(s.split(whereSeparator: \.isNewline).joined(separator: " "), n) }
    /// The most pressing first, of two alike the newer one. With the lock held.
    private static func sorted(_ now: Date) -> [Kept] {
        let late = list.filter { $0.o.until <= now && $0.o.id != up }
        if !late.isEmpty {
            list.removeAll { $0.o.until <= now && $0.o.id != up }
            changed()         // (the dot and the suggestion go with it)
            DispatchQueue.global(qos: .utility).async { for k in late { k.o.over(k.seen) } }
        }
        return list.sorted { $0.o.weight != $1.o.weight ? $0.o.weight > $1.o.weight : $0.at > $1.at }
    }
    static var all: [Offer] { locked { sorted(Date()).map(\.o) } }
    /// The next one that nobody has seen yet. `asked`: only of what they have asked for.
    static func next(asked: Bool = false) -> Offer? { locked { up == nil ? sorted(Date()).first { !$0.was && (!asked || $0.o.asked) }?.o : nil } }
    /// It was on the screen and nobody has answered: the dot on the notch stands for it, and it is there again under the pointer.
    static var left: Offer? { locked { sorted(Date()).first { $0.was && $0.o.id != up }?.o } }
    /// That one for the pointer: while others are looking only what names nothing.
    static var shows: Offer? { let w = Runner.watched; return locked { sorted(Date()).first { $0.was && $0.o.id != up && (!w || $0.o.nameless) }?.o } }
    static func isUp(_ id: String) -> Bool { locked { up == id } }
    /// How it stands on the screen just now: without its name? nil: it is not there.
    private static func up(_ id: String) -> Bool? { locked { up == id ? list.first { $0.o.id == id }?.bare : nil } }
    /// They have been told of it in some other way: it counts as seen, and stays on the list without coming up by itself.
    static func seen(_ id: String) { locked { if let i = list.firstIndex(where: { $0.o.id == id }) { list[i].was = true } }; changed() }
    static func has(_ id: String) -> Bool { locked { list.contains { $0.o.id == id } } }
    /// One of these has not come up yet, or is on the screen right now.
    static func waits(_ f: (Offer) -> Bool) -> Bool { locked { sorted(Date()).contains { f($0.o) && (!$0.was || $0.o.id == up) } } }

    /// It is on the screen now.
    static func began(_ id: String, bare: Bool = false) {
        let n = AgentHub.shared.commands
        let first = locked { () -> Kept? in
            up = id; lately = (id, nowNs(), n)
            guard let i = list.firstIndex(where: { $0.o.id == id }) else { return nil }
            let k = list[i]
            list[i].was = true; list[i].empty = false; list[i].bare = bare
            return k.was ? nil : k
        }
        guard let first else { return }
        DispatchQueue.global(qos: .utility).async { if Parts.own { Auto.shared.came() }; if !first.again { first.o.shown() } }
    }
    /// It has folded away, and nobody has touched the Mac all the while: that may have been an empty chair.
    static func unseen(_ id: String) { locked { if let i = list.firstIndex(where: { $0.o.id == id }) { list[i].empty = true } } }
    /// It was: they have only now come back. Then it comes once more. False: there is no such one.
    static func back() -> Bool { locked { let l = list.indices.filter { list[$0].empty && !list[$0].again }; for i in l { list[i].again = true; list[i].was = false }; return !l.isEmpty } }
    /// Main thread. What the person has answered is over. What went alone stays on the list until its time is up.
    /// `number`: the one they have read. Another one may have taken its place in that moment, and that is not answered.
    static func ended(_ id: String, _ how: End, number: Int? = nil) {
        let k = locked { () -> Kept? in
            if up == id { up = nil }
            guard let i = list.firstIndex(where: { $0.o.id == id }) else { return nil }
            let k = list[i]
            if let number, list[i].o.number != number { return nil }
            if how != .alone { list.remove(at: i); if lately?.id == id { lately = nil } }
            return k
        }
        changed()
        guard let k else { return }
        var o = k.o
        // Others may have been looking, so it had no name. Now they want to see what it is.
        if k.bare, how == .yes { o.bare = ""; return put(o, now: true) }
        switch how {
        case .yes: o.yes()
        case .closed: o.no(true)
        case .alone: o.no(false)
        }
    }
    /// The same in words or on the card, wherever it stands now.
    static func answer(_ id: String, _ line: String, _ yes: Bool) {
        guard let o = all.first(where: { $0.id == id && $0.line == line }) else { return }
        if !Island.shared.answer(id, yes) { ended(id, yes ? .yes : .closed, number: o.number) }
    }
    private static func changed() { DispatchQueue.main.async { Island.shared.offersChanged() } }

    // MARK: yes and no in words

    private static let yes: Set<String> = ["yes", "yes please", "yeah", "yep", "yup", "sure", "ok", "okay", "go ahead", "yes go ahead", "do it", "yes do it", "do that", "yes do that", "go for it", "please do", "sounds good", "ja", "ja bitte", "gerne", "ja gerne", "mach das",
                                           "yes thanks", "yes thank you", "yes please do", "yes sure", "yeah sure", "sure go ahead", "ok do it", "okay do it", "ok go ahead", "okay go ahead", "just do it", "why not", "ja klar", "klar", "d'accord", "vale", "va bene", "sim por favor",
                                           "oui", "oui s'il te plaît", "vas y", "sí", "si", "sí por favor", "dale", "sì", "sim"]
    private static let no: Set<String> = ["no", "no thanks", "no thank you", "nope", "not now", "nah", "later", "maybe later", "not today", "leave it", "nein", "nein danke", "jetzt nicht", "nicht jetzt", "später", "non", "non merci", "plus tard", "no gracias", "ahora no", "no grazie", "não", "não obrigado", "não obrigada"]
    /// Said in passing all day long: no yes to something that holds from now on.
    private static let passing: Set<String> = ["ok", "okay", "sure", "yeah", "yep", "yup", "klar", "gerne", "vale", "va bene", "d'accord", "sounds good", "why not"]
    /// It came up after that, and is still to be answered.
    static func came(after d: Date?) -> Bool { guard let d, let l = locked({ lately }) else { return false }; return d.timeIntervalSinceNow < -msSince(l.at) / 1000 }
    /// “Yes please”: that is for what has just come out of the notch, unless they have said something else since, or Claude has. Main thread.
    /// `sure`: false when it was said, and perhaps by somebody else. Then the line comes once more, and only the button counts.
    static func own(_ text: String, sure: Bool = true) -> Local.Own? {
        let t = Local.words(text).filter { !["hey", "nine", "claude", "claude9"].contains($0) }.joined(separator: " ")
        guard yes.contains(t) || no.contains(t), let l = locked({ lately }), msSince(l.at) < 120_000, l.commands == AgentHub.shared.commands, Island.shared.askedLast < l.at, let o = all.first(where: { $0.id == l.id }) else { return nil }
        let y = yes.contains(t), bare = up(l.id) == true || !o.bare.isEmpty && Runner.watched
        if o.forGood, passing.contains(t) { return nil }
        // (Nobody has to think about it: the notch is free again at once.)
        func over() { if !AgentHub.shared.isWorking { Bar.shared.setRunning(false, "") } }
        guard sure || !y else { return Local.Own(title: bare && !o.bare.isEmpty ? o.bare : o.line, symbol: o.symbol, log: "an offer comes up once more") { over(); bring(o.id) } }
        return Local.Own(title: y ? (bare ? "Show me" : o.pill) : "Not now", symbol: y ? o.symbol : "xmark", log: "\(y ? "yes" : "no") to an offer") { over(); DispatchQueue.main.async { answer(o.id, o.line, y) } }
    }

    /// Under the empty field: the first two that wait, as suggestions. While others are looking only what names nothing.
    static var ideas: [Idea] {
        let w = Runner.watched
        return locked { sorted(Date()).filter { !w || $0.o.nameless }.prefix(2).map { Idea(kind: prefix + $0.o.id, title: $0.o.pill, symbol: $0.o.symbol, command: $0.o.pill) } }
    }
    static let prefix = "offer:"
    /// Taken there. False: it is not one of these.
    static func taken(_ i: Idea) -> Bool {
        guard i.kind.hasPrefix(prefix) else { return false }
        // (The pills may be a moment behind the list.)
        if let o = all.first(where: { prefix + $0.id == i.kind && $0.pill == i.title }) { ended(o.id, .yes, number: o.number) }
        return true
    }
}
