import Foundation

// MARK: - the words that keep Claude9 out of an app, or let it in again

/// Only a sentence that says this and nothing else counts, never a part of a longer command. What is not certain goes to
/// Claude like any other command, and there the person learns the sentence that is.
extension KeptOut {
    struct App: Hashable { let id: String, name: String }
    enum Order: Equatable { case out([App]), back([App]) }
    /// An app of this Mac: the name it shows and the one of its file (“Code” is Visual Studio Code.app).
    typealias Known = (id: String, name: String, file: String)

    /// Without marks that nobody sees: WhatsApp's own name begins with one.
    static func plain(_ name: String) -> String { clean(visible(name).trimmingCharacters(in: .whitespacesAndNewlines), 60) }
    private static func visible(_ s: String) -> String { String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.properties.generalCategory != .format })) }
    /// "WhatsApp", "WhatsApp and Mail", "WhatsApp, Mail and Notes"
    static func names(_ l: [App]) -> String {
        let n = l.map(\.name).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }          // (two can share a name)
        return n.count < 2 ? n.first ?? "" : n.dropLast().joined(separator: ", ") + " and " + n[n.count - 1]
    }

    // MARK: the sentence

    /// Any thread, at every key: only cheap looks, and the apps are asked for once a sentence fits. `busy`: Claude is at work
    /// or waits for an answer. Then “don't open WhatsApp” is about that, and only what cannot mean anything else counts.
    static func read(_ text: String, busy: Bool = false, kept: [(id: String, name: String)] = list, front: @escaping () -> App? = inFront, apps: @escaping () -> [Known] = MacApps.named) -> Order? {
        guard text.utf8.count <= 240, !text.contains(where: \.isNewline) else { return nil }
        var t = visible(text).replacingOccurrences(of: "[’‘´`]", with: "'", options: .regularExpression).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        t = t.replacingOccurrences(of: #"[, ]+(?:ok|okay|alright|please|bitte|right|ja|will you|would you)\?+$"#, with: "", options: [.regularExpression, .caseInsensitive])
        while let c = t.last, ".!?…\"”“ ".contains(c) { if c == "?", !polite.hits(t) { return nil }; t.removeLast() }
        let whole = t
        while let m = lead.cut(t) { t = m }
        let no = correction.cut(t)          // “no, don't open WhatsApp” is an answer to Claude; “no, keep out of WhatsApp” is more than that
        if let no { t = no; while let m = lead.cut(t) { t = m } }
        guard t.count > 5, worthIt.hits(t) else { return nil }          // most commands end here
        if let (x, _) = address.first(t) { t = x }
        let uncut = whole.hasPrefix(t)

        // Those on the list first: their names are the ones the person was told. Only now, because it takes a moment.
        var known: (all: [String: App], kept: [String: App], mail: [App])?
        func lists() -> (all: [String: App], kept: [String: App], mail: [App]) {
            if let k = known { return k }
            let ids = Set(kept.map(\.id)), found = apps(), mine = kept.map { ($0.id, $0.name, "") } + found.filter { ids.contains($0.id) }
            let all = index(mine + found), k = (all: all, kept: index(mine), mail: mails.compactMap { id in all.values.first { $0.id == id } })
            known = k
            return k
        }
        func object(_ x: String, _ at: Int, german: Bool, strict: Bool, _ find: @escaping (String) -> App?) -> Object {
            Object(german: german, caps: !german && capitals(whole, but: x), strict: strict, start: at == 0 && uncut, find: find, front: front, mail: { lists().mail })
        }

        var ends = Set<End>()
        for _ in 0..<7 {
            if !kept.isEmpty {
                for p in lifts where !p.again || ends.contains(.again) {
                    guard let (x, at) = p.rx.first(t), let l = object(x, at, german: p.german, strict: p.bare && (p.again || !ends.contains(.again)), { lists().kept[$0] ?? lists().all[$0] }).apps(x) else { continue }
                    let on = l.filter { a in kept.contains { $0.id == a.id } }
                    if !on.isEmpty { return .back(on) }
                }
                // Word for word what the answer has told them, whatever signs the name holds.
                if let a = kept.first(where: { MacArgs.key(t) == MacArgs.key("you may use " + $0.name) }) { return .back([App(id: a.id, name: plain(a.name))]) }
            }
            for p in shuts {
                let strong = p.strong || ends.contains(.always)
                guard strong || !(busy || no != nil || ends.contains(.now)), let (x, at) = p.rx.first(t), p.strong || !windows.hits(x) else { continue }
                if let l = object(x, at, german: p.german, strict: true, { lists().all[$0] }).apps(x) { return .out(l) }
            }
            guard let (rest, end) = tail(t) else { return nil }
            t = rest; ends.insert(end)
        }
        return nil
    }

    // MARK: what a sentence can end with

    private enum End { case filler, always, again, now }
    private static let tails: [(rx: Rule, end: End)] = [
        (Rule(#"(.+?)[,;]? (?:any ?more|any ?longer|from (?:now|here|this moment) on(?:wards)?|for good|for ?ever|ever|in (?:the )?future|going forward|permanently|ab jetzt|ab sofort|für immer|in zukunft|künftig|von (?:nun|jetzt) an)"#), .always),
        (Rule(#"(.+?)[,;]? (?:again|wieder)"#), .again),
        (Rule(#"(.+?)[,;:]? (?:please|pls|plz|thanks|thank you|thx|ok|okay|alright|will you|would you|claude ?9?|nine|at all|completely|entirely|altogether|totally|for now|for the moment|for the time being|too|as well|also|then|bitte|danke|vorerst|erst ?mal|auch|komplett|überhaupt)"#), .filler),
        (Rule(#"(.+?)[,;]? (?:right now|now|at once|immediately|jetzt|sofort)"#), .now)]
    private static func tail(_ t: String) -> (String, End)? {
        for r in tails { if let (x, _) = r.rx.first(t) { return (x, r.end) } }
        return nil
    }

    // MARK: how it can be said

    /// The whole of a sentence, whatever the case of its letters. The first group is what it is about.
    private struct Rule {
        let rx: NSRegularExpression
        init(_ p: String, whole: Bool = true) { rx = try! NSRegularExpression(pattern: whole ? "^(?:" + p + ")$" : p, options: .caseInsensitive) }       // fixed patterns, all of them tried in the tests
        private func match(_ t: String) -> NSTextCheckingResult? { rx.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) }
        func hits(_ t: String) -> Bool { match(t) != nil }
        func first(_ t: String) -> (String, at: Int)? {
            guard let m = match(t) else { return nil }
            for i in 1..<max(1, m.numberOfRanges) { if let r = Range(m.range(at: i), in: t) { return (String(t[r]), m.range(at: i).location) } }
            return nil
        }
        /// What is left behind a beginning.
        func cut(_ t: String) -> String? { match(t).flatMap { Range($0.range, in: t) }.map { String(t[$0.upperBound...]) } }
    }
    private static let polite = Rule(#"^(?:(?:hey|hi|ok|okay|so|and|also|please|bitte|und|claude ?9?|nine)[,:]? )*(?:(?:can|could|would|will) you|(?:kannst|könntest|würdest) du) "#, whole: false)
    private static let lead = Rule(#"^(?:hey|hi|hello|hallo|ok|okay|alright|all right|well|so|also|and|und|now|just|please|pls|listen|bitte|claude ?9?(?! ist? )|nine(?! is )|from now on|starting now|ab jetzt|ab sofort|von (?:jetzt|nun) an)[,:;.!]* "#, whole: false)
    private static let correction = Rule(#"^(?:no|nope|nein|nee|ne)(?:[,:;.!]+ | (?=keep |stay |leave |don't |do not |never |you |halte? |bleibe? |lasse? ))"#, whole: false)
    private static let address = Rule(#"(.+), (?:claude ?9?|nine)"#)
    private static let windows = Rule(".+(?:windows?|fenster)")           // “stop opening Finder windows” is about these
    private static let worthIt = Rule(#"\b(?:out of|away from|clear of|off|don'?t|not|never|nor|no|stop|quit|leave|taboo|forbidden|none of|longer|aren't|isn't|mustn't|shouldn't|didn't|needn't|may|can|could|should|might|allowed|free|welcome|permitted|permission|permit|again|unblock|unlock|unban|allow|enable|re-?enable|okay|ok|fine|list|let|nicht|nie|niemals|keine?n?|aus|von|vom|weg|finger|hände|tabu|verboten|gesperrt|ruhe|auf|darfst|kannst|sollst|wieder|erlaubt|erlaube?|frei|entsperre?|ordnung|musst|brauchst)\b"#, whole: false)

    private static let you = "(?:you|claude ?9?|nine)"
    private static let verb = "(?:read|use|open|launch|start|touch|access|enter|check|control|operate|look (?:at|into|in|inside|through)|go (?:back )?(?:into|in|inside|to|near|onto|on|through)|get into|peek (?:at|into|in|inside)|snoop (?:around )?(?:in|on)|poke around in|work (?:in|with)|mess (?:around )?with|interact with|spy on)"
    private static let using = "(?:reading|using|opening|launching|starting|touching|accessing|entering|checking|controlling|operating|looking (?:at|into|in|inside|through)|going (?:back )?(?:into|in|inside|to|near|onto|on|through)|getting into|peeking (?:at|into|in|inside)|snooping (?:around )?(?:in|on)|poking around in|working (?:in|with)|messing (?:around )?with|interacting with|spying on)"
    private static let out = "(?: yourself| claude ?9?| nine| completely| entirely| totally| well| far| the hell| the heck)* (?:out of|away from|clear of|off of|off)"
    /// “you should …”, “I want you to …”, “can you …”
    private static let should = "(?:(?:can|could|would|will) you|you (?:should|must|have to|need to|had better|better|can|will|are to|ought to)|you'(?:d better|re to|ll)|i (?:want|need|would like|would prefer) you to|i'd (?:like|prefer) you to|i(?:'d| would) rather you|i(?:'ve| have)? (?:already |just )?(?:told|asked) you to|i said(?: to)?|(?:make|be) sure (?:that )?(?:you|to)|try to|remember to|let's|let us) (?:please |just |always |also |now )*"
    private static let limits = "(?:off[- ]limits|taboo|forbidden|none of your (?:business|concern)|a no[- ]go(?: area| zone)?)"

    private static let mal = "(?: bitte| ab jetzt| ab sofort| jetzt| künftig| in zukunft| von (?:nun|jetzt) an| auch| einfach| immer| mal| doch| komplett| ganz| völlig| endlich| gefälligst| überhaupt| für dich)*"
    private static let nieDe = "(?:nicht mehr|nie wieder|nie mehr|niemals wieder|niemals|nie|nicht länger|nicht weiter)"
    private static let lesen = "(?:lesen|mitlesen|benutzen|nutzen|verwenden|öffnen|starten|anfassen|anrühren|ansehen|anschauen|angucken|durchsuchen|bedienen|steuern)"
    private static let lies = "(?:lies|lese|les|benutze?|nutze?|verwende?|öffne?|starte?|bediene?|steuere?|durchsuche?)"
    private static let liest = "(?:liest|mitliest|benutzt|nutzt|verwendest|öffnest|startest|anfasst|anrührst|ansiehst|anschaust|durchsuchst|bedienst|steuerst)"
    private static let schauen = "(?:schauen|gucken|gehen|sehen|reinschauen|reingucken|reingehen)"
    private static let raus = "(?:raus|heraus|draußen|draussen|fern|weg|zurück)"

    /// What shuts an app. `strong`: it is said for good, also while Claude is at work.
    private static let shuts: [(rx: Rule, strong: Bool, german: Bool)] = {
        let en: [(String, Bool)] = [
            ("(?:\(should))?(?:always |also |just )*(?:keep|stay|remain)\(out) (.+)", true),
            ("would you mind (?:please )?(?:keeping|staying)\(out) (.+)", true),
            ("(?:(?:keep|take|get) )?(?:your )?(?:hands|fingers|nose|eyes|paws) (?:off of|off|out of|away from):? (.+)", true),
            ("(.+?)(?:'s| is| are| stays?| should be| must be) (?:strictly |completely |totally |absolutely |now |also )*\(limits)(?: (?:for|to) you)?", true),
            ("(?:consider|treat|make) (.+?) (?:as )?\(limits)", true),
            ("(?:\(you) )?(?:may not|must not|mustn't|(?:may|must|should|shall) never|shall not|(?:may|must|should|can) no longer|(?:are|is) (?:not|never|no longer) (?:allowed |permitted )?to|(?:aren't|isn't) (?:allowed |permitted )?to) (?:ever |even )?\(verb) (.+)", true),
            ("you're (?:not|never|no longer) (?:allowed |permitted )?to (?:ever |even )?\(verb) (.+)", true),
            ("(?:\(you) (?:are|is)|you're) (?:not|never|no longer) (?:allowed|permitted) (?:into|inside|in|on|near) (.+)", true),
            ("(?:make sure (?:that )?you |make sure to )?(?:never|(?:don't|dont|do not) (?:you )?(?:ever|dare)|no longer)(?: to| ever| again| even)* \(verb) (.+)", true),
            ("no more \(using) (.+)", true),
            ("i (?:don't|do not|never) (?:ever )?want \(you) (?:\(using)|into|inside|in|on|near|around|anywhere near) (.+)", true),
            ("i want \(you) out of (.+)", true),
            ("(?:(?:make|be) sure (?:that )?you |remember,? )?(?:don't|dont|do not)(?: even| also| just| please)* \(verb) (.+)", false),
            ("(?:make sure|be sure|try|remember) not to \(verb) (.+)", false),
            ("\(you) (?:shouldn't|should not) \(verb) (.+)", false),
            ("(?:\(should))?(?:stop|quit) \(using) (.+)", false),
            ("(?:\(should))?leave (.+?) (?:alone|be|in peace)", false),
            ("no \(using) (.+)", false), ("(?:don't|dont|do not) keep \(using) (.+)", false),
            ("i (?:don't|do not) want \(you) to (?:ever )?\(verb) (.+)", false),
            ("i(?:'d| would) (?:rather|prefer(?: it)?(?: if)?) \(you) (?:didn't|did not|don't|not to) \(verb) (.+)", false),
            ("(?:can|could|would|will) you please (?:not|don't) \(verb) (.+)", false)]
        func de(_ not: String, _ strong: Bool) -> [(String, Bool)] {
            let mal = strong ? mal : mal.replacingOccurrences(of: "| jetzt", with: "")         // “öffne Slack jetzt nicht” is about this moment
            return [("du sollst\(mal) (.+?)\(mal) \(not)\(mal) \(lesen)", strong), ("du sollst\(mal) \(not)\(mal) (.+?) \(lesen)", strong),
             ("du sollst\(mal) \(not)\(mal) (?:ins?|im|aufs?|ans?) (.+?) \(schauen)", strong), ("du sollst\(mal) (?:ins?|im|aufs?|ans?) (.+?)\(mal) \(not)\(mal) \(schauen)", strong),
             ("\(lies)\(mal) (.+?)\(mal) \(not)", strong), ("\(lies)\(mal) \(not)\(mal) (.+)", strong),
             ("(?:schaue?|gucke?|gehe?|sieh)\(mal) \(not)\(mal) (?:ins?|im|aufs?|nach|ans?) (.+?)(?: rein| hinein| ran)?", strong),
             ("(?:schaue?|gucke?|gehe?|sieh)\(mal) (?:ins?|im|aufs?|nach|ans?) (.+?)\(mal) \(not)(?: rein| hinein| ran)?", strong),
             ("(?:sieh|schaue?|gucke?) dir\(mal) (.+?)\(mal) \(not)\(mal) an", strong), ("(?:fasse?|rühre?)\(mal) (.+?)\(mal) \(not)\(mal) an", strong),
             ("(.+?)\(mal) \(not)\(mal) \(lesen)", strong), ("\(not)\(mal) (?:ins?|im|aufs?|ans?) (.+?) \(schauen)", strong), ("\(not)\(mal) (.+?) \(lesen)", strong)]
        }
        let germans: [(String, Bool)] = [
            ("halte? dich\(mal) (?:aus|vo[nm]|vor) (.+?)\(mal) \(raus)", true), ("halte? dich\(mal) \(raus)\(mal) (?:aus|vo[nm]) (.+)", true),
            ("(?:(?:kannst|könntest|würdest) du|du (?:sollst|musst|solltest)) dich\(mal) (?:aus|vo[nm]) (.+?)\(mal) (?:raushalten|heraushalten|fernhalten)", true),
            ("ich (?:will|möchte|hätte gern),? dass du dich\(mal) (?:aus|vo[nm]) (.+?)\(mal) (?:raushältst|heraushältst|fernhältst)", true),
            ("bleibe?\(mal) \(raus)\(mal) (?:vo[nm]|aus) (.+)", true), ("bleibe?\(mal) (?:vo[nm]|aus) (.+?)\(mal) \(raus)", true),
            ("(?:die |deine )?(?:finger|hände|pfoten) weg vo[nm] (.+)", true), ("lasse?\(mal) (?:die|deine) (?:finger|hände) (?:weg )?vo[nm] (.+)", true),
            ("(.+?) (?:ist|sind)(?: absolut| ab jetzt| ab sofort| jetzt| auch| für dich)* (?:tabu|verboten|(?<=ab jetzt |ab sofort |für dich )gesperrt|gesperrt(?= für dich))(?: für dich)?", true),       // (“Slack ist gesperrt” is a complaint)
            ("du darfst\(mal) (.+?)\(mal) (?:\(nieDe)|nicht)\(mal) \(lesen)", true), ("du darfst\(mal) (?:\(nieDe)|nicht)\(mal) (.+?) \(lesen)", true),
            ("du darfst\(mal) (?:\(nieDe)|nicht)\(mal) (?:ins?|im|aufs?|ans?) (.+?) \(schauen)", true), ("du darfst\(mal) (?:ins?|im|aufs?|ans?) (.+?)\(mal) (?:\(nieDe)|nicht)\(mal) \(schauen)", true),
            ("(.+?) (?:darfst|sollst) du\(mal) (?:\(nieDe)|nicht)\(mal) \(lesen)", true), ("\(lies)\(mal) keine?n? (?!.*fenster)(.+?) mehr", true)]
            + de(nieDe, true) + de("nicht", false) + [
            ("höre? (?:bitte |endlich )?auf,? (.+?) zu \(lesen)", false), ("höre? (?:bitte |endlich )?auf,? ins? (.+?) zu \(schauen)", false), ("höre? (?:bitte |endlich )?auf,? (.+?) (?:anzusehen|anzuschauen|anzufassen|anzurühren)", false),
            ("lasse?\(mal) (.+?)\(mal) in ruhe", false),
            ("ich (?:will|möchte) (?:nicht mehr|nie wieder),? dass du\(mal) (?:ins? )?(.+?)\(mal) (?:\(liest)|schaust|guckst|gehst)", true),
            ("ich (?:will|möchte) nicht,? dass du\(mal) (?:ins? )?(.+?)\(mal) (?:\(liest)|schaust|guckst|gehst)", false)]
        return en.map { (Rule($0.0), $0.1, false) } + germans.map { (Rule($0.0), $0.1, true) }
    }()

    /// What lets it in again. This counts only for an app that is on the list: “read Safari again” is otherwise a task.
    /// `again`: only with that word at the end. `bare`: the same words are a task or a remark as well.
    private static let lifts: [(rx: Rule, again: Bool, bare: Bool, german: Bool)] = {
        let look = verb.replacingOccurrences(of: "|open|launch|start|", with: "|").replacingOccurrences(of: "|to|", with: "|")         // it opens such an app anyway: “you can open it now” and “go back to it” are tasks
        let en: [(String, Bool, Bool)] = [
            ("(?:(?:\(you) )?(?:may|are (?:now |again )?(?:allowed|free|welcome|permitted) to|have (?:my )?permission to)|you're (?:now |again )?(?:allowed|free|welcome|permitted) to|i (?:now )?(?:allow|permit) you to|it(?:'s| is) (?:ok|okay|fine|all right|alright) (?:for you |again )?to|it(?:'s| is) (?:ok|okay|fine|all right|alright) (?:again )?if you)(?: now| again| also)* \(verb) (.+)", false, false),
            ("\(you) (?:can|could|should|might)(?: now| again| also)* \(look) (.+)", false, true),
            ("(?:can|could|would|will) you (?:please |now )*\(look) (.+)", true, true),
            ("(?:look (?:at|into|in)|read|use|go (?:back )?(?:into|in)|work (?:in|with)) (.+)", true, true),
            ("(?:unblock|unlock|unban|allow|permit|enable|re-?enable) (.+)", false, false),
            ("(?:(?:\(should)|you may ))?(?:stop|quit) (?:keeping|staying)\(out) (.+)", false, false),
            ("(?:you )?(?:don't|do not|no longer|needn't) (?:(?:have|need) to )?(?:keep|stay)\(out) (.+)", false, false), ("(?:there(?:'s| is) )?no need to (?:keep|stay)\(out) (.+)", false, false),
            ("(.+?)(?:'s| is| are) (?:now |again |back )*(?:allowed|permitted|no longer \(limits)|not \(limits))(?: (?:for|to) you| again| now)*", false, false),
            ("(?!the |my |our )(.+?)(?:'s| is| are) (?:now |again |back )*(?:ok|okay|fine|all right|alright)(?: (?:for|to) you| again| now)*", false, true),        // (“the music is fine”)
            ("(?:take|remove) (.+?) (?:off|from|out of) (?:the|your|that|this) (?:(?:keep[- ]out|blocked|block|black) ?)?list", false, false),
            ("let (?:claude ?9?|nine|yourself) (?:back )?(?:into|in|\(verb)) (.+)", false, false)]
        let wieder = "(?: wieder| jetzt| nun| auch| ruhig| gerne?| bitte)*", ansehen = lesen.replacingOccurrences(of: "|öffnen|starten|", with: "|")
        let de: [(String, Bool)] = [
            ("(?:du|claude ?9?) darfst\(wieder) (.+?)\(wieder) \(lesen)", false), ("(?:du|claude ?9?) (?:kannst|sollst)\(wieder) (.+?)\(wieder) \(ansehen)", true), ("(?:du|claude ?9?) (?:darfst|kannst)\(wieder) (?:ins?|im|aufs?|ans?) (.+?)\(wieder) \(schauen)", false),
            ("(?:kannst|könntest|darfst) du(?: bitte| jetzt)* (.+?)(?: bitte| jetzt)* wieder \(ansehen)", false), ("(?:benutze?|nutze?|verwende?|lies|lese|les)\(wieder) (.+?)(?: bitte| ruhig| jetzt)* wieder", true),
            ("(.+?) (?:ist|sind)(?: jetzt| wieder| nun| für dich)* (?:erlaubt|freigegeben|nicht mehr (?:tabu|verboten|gesperrt))(?: für dich)?", false),
            ("(?!(?:der|die|das|mein|meine|unser|unsere) )(.+?) (?:ist|sind)(?: jetzt| wieder| nun| für dich)* (?:ok|okay|in ordnung)(?: für dich)?", true),
            ("gib (.+?)\(wieder) frei", false), ("(?:entsperre?|erlaube?) (.+)", false),
            ("du (?:musst|brauchst) dich (?:nicht mehr|nicht länger|nicht) (?:aus|vo[nm]) (.+?)(?: mehr)? (?:raushalten|heraushalten|fernhalten|rauszuhalten|herauszuhalten|fernzuhalten)", false)]
        return en.map { (Rule($0.0), $0.1, $0.2, false) } + de.map { (Rule($0.0), false, $0.1, true) }
    }()

    // MARK: the apps in it

    /// By every name an app has, without spaces and signs: the one it shows first, then its file's, then the short forms.
    private static func index(_ l: [Known]) -> [String: App] {
        var out: [String: App] = [:], shown: [String: String] = [:]
        for a in l where shown[a.id] == nil { shown[a.id] = plain(a.name) }
        for form in 0..<4 {
            for a in l {
                let n = form % 2 == 0 ? a.name : a.file, k = MacArgs.key(form < 2 ? n : short(n))
                if !k.isEmpty, out[k] == nil { out[k] = App(id: a.id, name: shown[a.id] ?? "") }
            }
        }
        return out
    }
    /// The app of that name, whatever its capitals, spaces and signs.
    static func app(_ name: String, in l: [Known]) -> App? {
        let i = index(l), k = MacArgs.key(name)
        return k.isEmpty ? nil : i[k] ?? i[MacArgs.key(MacApps.nickname(name))]
    }
    /// Whether a text names it, as a word of its own and in its own spelling: “Notes”, but not “notes” or “Notesheet”.
    static func named(_ name: String, in text: String) -> Bool {
        var rest = text[...]
        while name.count > 1, let r = rest.range(of: name) {
            let before = r.lowerBound == text.startIndex ? " " : text[text.index(before: r.lowerBound)], after = r.upperBound == text.endIndex ? " " : text[r.upperBound]
            if !(before.isLetter || before.isNumber || after.isLetter || after.isNumber) { return true }
            rest = text[r.upperBound...]
        }
        return false
    }
    /// “Word” for Microsoft Word, “zoom” for zoom.us
    private static func short(_ name: String) -> String {
        let n = Trail.short(plain(name))
        guard !n.contains(" "), let dot = n.lastIndex(of: "."), dot > n.startIndex, (3...4).contains(n[dot...].count) else { return n }
        return String(n[..<dot])
    }
    /// Whether a capital letter tells anything: not in a title, not in capitals throughout.
    private static func capitals(_ t: String, but x: String) -> Bool {
        t.replacingOccurrences(of: x, with: " ").split(separator: " ").dropFirst().contains { $0.first?.isLowercase == true } || t.replacingOccurrences(of: x, with: " ").first?.isLowercase == true
    }

    /// Names that are everyday words. “Stay away from music” and “don't read the news again” are no wish about an app: it takes
    /// “my”, the word app, a capital letter, or an unmistakable app in the same sentence.
    private static let everyday: Set<String> = ["home", "news", "stocks", "music", "maps", "numbers", "pages", "books", "photos", "notes", "clock", "tips", "games", "preview", "weather",
                                                "podcasts", "journal", "phone", "chess", "shortcuts", "calculator", "dictionary", "screenshot", "console", "focus", "motion", "paste", "drafts", "sketch"]
    private static let everydayGerman: Set<String> = ["home", "news", "musik", "fotos", "karten", "uhr", "wetter", "aktien", "bücher", "vorschau", "nachrichten", "notizen", "spiele", "games", "tipps", "erinnerungen", "telefon", "rechner", "lexikon", "kurzbefehle", "schach", "zahlen", "seiten", "podcasts"]
    /// Here “my” does not help either: “don't touch my code again”.
    private static let things: Set<String> = ["tv", "things", "code", "words", "line", "lines", "files", "docs", "sheets", "slides", "drive", "apps", "cursor", "color", "timer", "session", "live", "one", "dateien", "programme"]
    /// These are the app unless “the” stands before them.
    private static let bare: Set<String> = ["settings", "texts", "sms", "word", "teams"]
    /// Said with “the”, only these are surely an app: “don't touch the cursor again”.
    private static let withThe: Set<String> = ["calendar", "messages", "textmessages", "mail", "reminders", "contacts", "finder", "terminal"]
    private static let pointers: Set<String> = ["it", "this", "that", "them", "these", "those", "here", "there", "me", "you", "us", "everything", "anything", "something", "nothing", "all", "das", "es", "dies", "alles", "sie", "ihn", "nichts"]
    /// What people call them, and what they are called on a Mac that speaks German.
    private static let called = ["textmessages": "messages", "texts": "messages", "sms": "messages", "imessages": "messages", "imessage": "messages", "nachrichten": "messages", "kalender": "calendar", "erinnerungen": "reminders", "kontakte": "contacts",
                                 "notizen": "notes", "musik": "music", "fotos": "photos", "karten": "maps", "einstellungen": "systemsettings", "systemeinstellungen": "systemsettings", "uhr": "clock", "wetter": "weather", "aktien": "stocks",
                                 "bücher": "books", "vorschau": "preview", "rechner": "calculator", "telefon": "phone", "sprachmemos": "voicememos", "kurzbefehle": "shortcuts", "schach": "chess"]
    /// “My email” is every mail app there is.
    private static let mailWords: Set<String> = ["email", "emails", "mails", "inbox", "posteingang"]
    private static let mails = ["com.apple.mail", "com.microsoft.Outlook", "com.readdle.smartemail-Mac", "com.readdle.SparkDesktop", "com.mimestream.Mimestream", "org.mozilla.thunderbird", "it.bloop.airmail2", "com.superhuman.electron"]

    private struct Object {
        let german, caps, strict, start: Bool, find: (String) -> App?, front: () -> App?, mail: () -> [App]
        private static let mine = Rule(#"^(?:any of |some of )?(?:my|our|mein(?:e[nmrs]?)?|unser(?:e[nmrs]?)?) "#, whole: false), the = Rule(#"^(?:any of the|the|that|this|these|those|der|die|das|den|dem|des) "#, whole: false), any = Rule("^any (?:of )?", whole: false), both = Rule("^(?:both|either|neither|beide) ", whole: false)
        private static let app = Rule(#"(.+?)[- ](?:app|apps|application|program|programm|anwendung)"#)
        private static let titled = Rule("^(?:app|application|program|programm|anwendung) (?:called |named |namens )?", whole: false)
        private static let inside = Rule(#"(.+?)[- ](?:chats?|messages?|conversations?|windows?|account|browser|groups?|content|data|nachrichten|unterhaltungen|fenster|konto|daten)"#)
        private static let inFront = Rule("(?:this|that|the current|the front|the frontmost|the open|diese[rmns]?|die aktuelle|der aktuellen) (?:app|application|program|programm|anwendung)|(?:the )?(?:app|program) (?:in front|that is open|i have open)|die app im vordergrund")
        private static let between = Rule(#"[,;] ?(?:and |or |und |oder |& )?| (?:and|or|nor|und|oder|&|\+|sowie) "#, whole: false)

        /// All of them; nil when one of the names is no app, or none of them surely one.
        func apps(_ said: String) -> [App]? {
            guard let l = parts(said, depth: 0), l.contains(where: \.sure) else { return nil }
            var out: [App] = []
            for a in l.flatMap(\.apps) where !out.contains(where: { $0.id == a.id }) && a.id != Bundle.main.bundleIdentifier { out.append(a) }
            return out.isEmpty ? nil : out
        }
        private func parts(_ said: String, depth: Int) -> [(apps: [App], sure: Bool)]? {
            let x = said.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-–\"“”„'"))
            if x.isEmpty || depth > 8 { return nil }
            if let a = one(x) { return [a] }
            // An “and” can belong to a name: each place where the first one could end is tried.
            let n = x as NSString
            for m in Object.between.rx.matches(in: x, range: NSRange(location: 0, length: n.length)) where m.range.location > 0 {
                if let a = one(n.substring(to: m.range.location)), let b = parts(n.substring(from: NSMaxRange(m.range)), depth: depth + 1) { return [a] + b }
            }
            return nil
        }
        /// One name, and whether it can only be the app.
        private func one(_ said: String) -> (apps: [App], sure: Bool)? {
            if Object.inFront.hits(said) { return front().map { ([$0], true) } }
            guard said.range(of: "[.;:!?] ", options: .regularExpression) == nil else { return nil }
            var x = Object.both.cut(said) ?? said, my = false, article = false, program = false
            if x.contains(" "), let a = find(MacArgs.key(x)) { return ([a], true) }          // also a name that begins with “The” or “My”
            if let m = Object.mine.cut(x) { x = m; my = true } else if let m = Object.the.cut(x) { x = m; article = true } else if let m = Object.any.cut(x) { x = m }
            if let m = Object.titled.cut(x) { x = m; program = true }
            for _ in 0..<3 {
                let k = MacArgs.key(x)
                if k.isEmpty || KeptOut.pointers.contains(k) { return nil }
                if KeptOut.mailWords.contains(k) { let l = mail(); return l.isEmpty ? nil : (l, my || !article || german) }
                if let a = find(k) ?? find(MacArgs.key(MacApps.nickname(x))) ?? find(MacArgs.key(MacApps.nickname(k))) ?? KeptOut.called[k].flatMap(find) { return ([a], sure(x, k, my: my, article: article, program: program)) }
                if k.hasPrefix("apple"), let a = find(String(k.dropFirst(5))), a.id.hasPrefix("com.apple.") { return ([a], true) }
                if let (y, _) = Object.app.first(x) { x = y; program = true } else if let (y, _) = Object.inside.first(x) { x = y } else { return nil }
            }
            return nil
        }
        private func sure(_ x: String, _ k: String, my: Bool, article: Bool, program: Bool) -> Bool {
            if program || !strict { return true }
            let capital = caps && !start && x.first?.isUppercase == true
            if KeptOut.things.contains(k) { return capital && k != "tv" }
            if (german ? KeptOut.everydayGerman : KeptOut.everyday).contains(k) { return my || capital }
            if KeptOut.bare.contains(k) { return my || !article || capital }
            return my || capital || !article || german || x.contains(" ") || KeptOut.withThe.contains(k)
        }
    }
}
