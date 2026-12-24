import AppKit
import CoreServices
import CryptoKit
import Network
import Security

// The first launch: the person presses one button, and Nine gets to know them by himself.
// - What this Mac tells every program anyway (their name, languages, the apps in the Dock) is noted at once, on this Mac only.
// - Everything else begins with one yes. Then macOS asks for what it guards, Claude sums up what was read, and it goes on by
//   itself over stops, a locked screen, restarts and days without a connection, until it is through or says why it is not.
// `FirstPlan` decides (dates and facts in, the next step out, nothing else), `First` does it, `FirstMac` looks at this Mac.

// MARK: - what is remembered between two starts

/// Dates, ids of sources and fingerprints. No words of the person's.
struct FirstState: Codable, Equatable {
    /// A question that Nine brings by himself.
    struct Ask: Codable, Equatable { var at: [Date] = [], done = false }
    var asks: [String: Ask] = [:]
    var yes: Date?                              // the last yes to learning. macOS's own questions come only shortly after one
    var looks = false                           // … and to looking a few times a day for what needs them
    var read: [String] = [], more: [String] = []// sources that have been gone through once, and those that had more than one run could take
    var asked: [String: Int] = [:]              // how often macOS was made to ask about one
    var good: Date?, extra = 0, bad = 0         // the last run that worked, runs because there was more, runs in a row that did not work
    var next: Date?, quiet: Date?               // no run and no question before that
    var fresh: Date?, here: Date?               // so long macOS may ask them things, and so long they are waiting for what comes of their yes
    var owes = false                            // they have said yes to reading, and have not heard yet what came of it
    var due: String?                            // … and to which question, until a run for it has come to its end
    var off = false                             // “stop learning”: nothing by itself until they say “learn me”
    var over = false                            // “forget everything”: not even what this Mac tells everybody
    var mac: [String: [String]] = [:], macAt: Date?      // what was noted about this Mac: the sentence and how it was kept

    subscript(_ w: FirstPlan.Which) -> Ask { get { asks[w.rawValue] ?? Ask() } set { asks[w.rawValue] = newValue } }

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ e: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: k)) ?? nil) ?? e }
        asks = v(.asks, [:]); yes = v(.yes, nil); looks = v(.looks, false); read = v(.read, []); more = v(.more, []); asked = v(.asked, [:]); good = v(.good, nil)
        extra = v(.extra, 0); bad = v(.bad, 0); next = v(.next, nil); quiet = v(.quiet, nil); fresh = v(.fresh, nil); here = v(.here, nil); owes = v(.owes, false); due = v(.due, nil); off = v(.off, false); over = v(.over, false); mac = v(.mac, [:]); macAt = v(.macAt, nil)
    }
}

// MARK: - what comes next

enum FirstPlan {
    typealias Need = Mind.Source.Need
    enum Which: String, CaseIterable {
        case ask                    // shall I get to know you?
        case rest                   // … from what macOS has not asked about yet
        case disk                   // … from what needs Full Disk Access
        case switched               // they have opened that list, and macOS has not restarted me: is it on now?
        case start                  // … from what it only gives to a Claude9 that was not started by another program
        case show                   // I know so many things about you now
        case looks                  // shall I keep an eye on things for you? (they have said “learn me” before the first question came)
        case plan                   // a short brief every morning?
        case others                 // shall I ask ChatGPT and Claude what they know?
    }
    enum Step: Equatable { case wait, excuse, offer(Which, [String]), run([String]), still([String]), giveUp }
    enum Outcome: Equatable { case good(more: Bool), nothing, stopped, locked, failed, limit, signedOut, busy }

    struct Now {
        var now = Date(), calendar = Calendar.current
        var signedIn: Bool? = true
        var offline = false                     // no connection at all: nothing is tried then, and that is no failure
        var shut = false                        // stopped, locked, or still busy with being set up
        var learning = false, asking = false    // a run goes on; a question of ours is up or waits for its moment
        var sources: [(id: String, need: Need)] = []
        var facts = 0
        var ours = true                         // macOS takes this for a program of its own …
        var lasting = true                      // … and would know it again after an update
        var opened = false                      // they have opened the list for Full Disk Access, and this program still is the same
        var hasPlan = false, others = 0
        func have(_ k: Need...) -> [String] { sources.filter { k.contains($0.need) }.map(\.id) }
    }

    /// So long after a yes macOS may ask. A question of macOS that comes out of the blue looks like something bad.
    static let fresh = 600.0
    /// After so many runs in a row that did not work it says so and leaves it.
    static let most = 10
    /// So many questions of its own in a day, not more.
    static let daily = 4
    /// macOS's questions about these frighten more than what is learned from them is worth: they come only after “learn me”.
    static let later: Set<String> = ["photos", "notes"]

    static func next(_ s: FirstState, _ n: Now) -> Step {
        guard !s.over, !s.off, !n.shut else { return .wait }
        let today = s.asks.values.flatMap(\.at).filter { abs(n.now.timeIntervalSince($0)) < 72_000 }.count
        func offer(_ w: Which, _ l: [String] = [], waits: Bool = true) -> Step? { !n.asking && (today < daily || !waits) && !(waits && before(s.quiet, n.now)) && may(s[w], w, n) ? .offer(w, l) : nil }
        guard s.yes != nil else {
            guard n.signedIn == true, !n.offline, !n.have(.ready, .asks, .disk, .start).isEmpty else { return .wait }
            return offer(.ask) ?? .wait
        }
        guard !n.learning else { return .wait }

        // 1. Read what can be read.
        // (He has told them that it begins by itself as soon as it can: then macOS may ask later, too.)
        let now = before(s.fresh, n.now) || s.due != nil && s.here == nil && n.now.timeIntervalSince(s.fresh ?? .distantPast) < 72_000, open = n.have(.asks)
        var ids = n.have(.ready).filter { !s.read.contains($0) }
        if now { ids += open.filter { s.asked[$0, default: 0] < (s.due == nil ? 1 : 2) } }     // (once more when Claude9 was quit in the middle of it)
        if ids.isEmpty { ids = n.have(.ready).filter(s.more.contains) }
        if !ids.isEmpty {
            // (Without Claude nothing can begin, and to ask for more would be too early.)
            guard n.signedIn != false, !n.offline else { return s.owes && before(s.here, n.now) ? .excuse : .wait }
            if s.bad >= most { return .giveUp }
            return before(s.next, n.now) ? .wait : .run(ids)
        }
        // 2. Say what came of it, and then what more there could be.
        // (They are waiting for that one: it needs no pause before it.)
        if s.good != nil, n.facts >= 3, let o = offer(.show, waits: !before(s.here, n.now)) { return o }
        if n.ours {
            let l = n.have(.disk)
            // They have opened that list or had me restarted, and macOS says no all the same. (Only a yes to that has no `fresh`.)
            if !l.isEmpty, s.owes, s.fresh == nil, !n.opened { return .still(l) }
            if !l.isEmpty, let o = offer(.disk, l) ?? (n.opened ? offer(.switched, l) : nil) { return o }
            // (When they have just left macOS's own question unanswered: not again on the same day. But a yes may have come to nothing: the Mac was locked, or Claude9 quit.)
            if !now, !open.isEmpty, s.due != nil || open.contains(where: { s.asked[$0, default: 0] == 0 }) || n.now.timeIntervalSince(s.good ?? s.yes ?? n.now) > 72_000, let o = offer(.rest, open) { return o }
        } else if n.lasting {
            let l = n.have(.start)
            if !l.isEmpty, let o = offer(.start, l) { return o }
        }
        // 3. Some use of it, when they have had time to see what it is.
        guard let good = s.good else { return .wait }
        if !s.looks, let o = offer(.looks) { return o }
        if !n.hasPlan, n.now.timeIntervalSince(good) > 3600, let o = offer(.plan) { return o }
        if n.others > 0, n.now.timeIntervalSince(good) > 72_000, let o = offer(.others) { return o }
        return .wait
    }
    /// Once, and when nobody has said anything, once more on another day. (The first question comes again after “not now”, too.)
    private static func may(_ a: FirstState.Ask, _ w: Which, _ n: Now) -> Bool {
        guard !a.done else { return false }
        guard let l = a.at.last else { return true }
        return a.at.count == 1 && ![.show, .plan, .others].contains(w) && n.now.timeIntervalSince(l) > 12 * 3600 && !n.calendar.isDate(l, inSameDayAs: n.now)
    }
    /// Not yet. (Further off than a day it cannot be: then the clock has been changed.)
    static func before(_ t: Date?, _ now: Date) -> Bool { t.map { $0 > now && $0.timeIntervalSince(now) < 90_000 } ?? false }
    /// Nothing more will come of itself, whatever happens.
    static func through(_ s: FirstState) -> Bool { s.over || s.off || s.yes == nil && (s[.ask].done || s[.ask].at.count > 1) }

    // MARK: what happened

    static func shown(_ s: inout FirstState, _ w: Which, _ now: Date) { s[w].at.append(now) }
    static func answered(_ s: inout FirstState, _ w: Which, _ how: Offers.End, _ now: Date) {
        switch how {
        case .yes:
            s[w].done = true; s.quiet = now.addingTimeInterval(w == .show ? 180 : 20)       // (they are looking at the card)
            if [.ask, .rest, .disk, .switched, .start].contains(w) {
                s.next = nil; s.bad = 0; s.fresh = now.addingTimeInterval(fresh); s.here = now.addingTimeInterval(900); s.owes = true
            }
            switch w {
            case .ask: s.yes = now; s.looks = true; s.off = false; s.due = w.rawValue
            case .rest: s.asked = [:]; s.due = w.rawValue; s[w] = FirstState.Ask()              // (done with when a run for it is)
            case .disk, .switched: s.fresh = nil; s.quiet = now.addingTimeInterval(600)     // the list in the settings is open now: nothing on top of it
            case .looks: s.looks = true
            case .start: s.due = w.rawValue
            case .show, .plan, .others: break
            }
        case .closed:
            s.quiet = now.addingTimeInterval(3 * 3600)
            // (Also in the list, before it ever came up. On another day it is the second no.)
            let l = s[w].at, new = l.last.map { abs(now.timeIntervalSince($0)) > 12 * 3600 } ?? true
            s[w].at = (new ? l : l.dropLast()) + [now]
            if w != .ask || s[w].at.count > 1 { s[w].done = true }
            if w == .ask { s[.looks].done = true }              // that was in it, too
            if w == .switched { s.owes = false }                // they have left it off
        case .alone: s.quiet = now.addingTimeInterval(600)
        }
    }
    /// “Learn me”: an order, so nothing is asked before it. (To looking a few times a day it says nothing.)
    static func again(_ s: inout FirstState, _ now: Date) {
        s.over = false; s.off = false; s.bad = 0; s.extra = 0; s.next = nil; s.quiet = nil; s.read = []; s.more = []; s.asked = [:]
        for w in [Which.rest, .disk, .switched, .start, .show] { s[w] = FirstState.Ask() }
        s.yes = s.yes ?? now; s.fresh = now.addingTimeInterval(fresh); s.here = now.addingTimeInterval(900); s.owes = true; s.due = Which.ask.rawValue
    }
    /// They had used “learn me” before and were only asked about looking. Their yes is for that: nothing is read now, and nothing that they have not let it read then.
    static func knew(_ s: inout FirstState, _ l: [(id: String, need: Need)], _ now: Date) {
        s.read = l.filter { $0.need == .ready }.map(\.id); s.good = now; s.fresh = nil; s.here = nil; s.owes = false; s.due = nil; s.quiet = now.addingTimeInterval(3 * 3600); s[.show].done = true
    }
    /// A run begins, and macOS will ask about these. (Said before it does: switching something on in its settings can end this program.)
    static func begins(_ s: inout FirstState, asks: [String]) { for i in asks { s.asked[i, default: 0] += 1 } }
    /// A run is over. `asks`: about these macOS had not asked before. `after`: how the sources are now.
    static func ended(_ s: inout FirstState, _ ids: [String], asks: [String], after: [(id: String, need: Need)], _ how: Outcome, _ now: Date) {
        // Cut off before they could answer macOS: that does not count.
        if [.busy, .locked, .stopped].contains(how) { for i in asks where after.contains(where: { $0.id == i && $0.need == .asks }) { s.asked[i] = 0 } }
        else { if s.due == Which.rest.rawValue { s[.rest].done = true }; s.due = nil }
        switch how {
        case .good(let more):
            let ready = after.filter { $0.need == .ready && ids.contains($0.id) }.map(\.id)
            s.read += ready.filter { !s.read.contains($0) }
            s.good = now; s.bad = 0; s.next = nil; s.more = []
            // The rest comes with what it learns once a day.
            if more, s.extra < 2 { s.extra += 1; s.more = ready; s.next = now.addingTimeInterval(900) }
        case .locked: s.next = now.addingTimeInterval(30)
        case .busy: s.next = now.addingTimeInterval(120)
        case .stopped: s.next = now.addingTimeInterval(1800)          // they have stopped everything: not at once again
        case .nothing, .failed, .signedOut, .limit:
            // (A limit can last for a week, and all else works then: it never makes it give up.)
            s.bad = how == .limit ? min(s.bad + 1, 4) : s.bad + 1
            s.next = now.addingTimeInterval((how == .limit ? [3600, 10_800, 28_800, 86_400] : [300, 1800, 10_800, 28_800])[min(s.bad, 4) - 1])
        }
    }
    /// What they hear when a run is over, so that a yes never ends in silence. nil: the line in the notch says it, or it goes on in a moment, or nobody is
    /// waiting for it any more. `why`: the reason in Claude's words. `kept`: what macOS keeps from it, in a sentence.
    static func word(_ s: inout FirstState, _ how: Outcome, waited: Bool, gained: Int, facts: Int, why: String, kept: String, _ now: Date) -> String? {
        let can = kept.isEmpty ? "" : " " + kept
        var t: String
        switch how {
        case .stopped, .locked, .busy: return nil
        case .good:
            guard s.owes, gained > 0 || waited else { return nil }
            s.owes = false
            // However late it is, and also when they had closed that line for an earlier yes.
            if gained > 0, facts >= 3 { s[.show] = FirstState.Ask(); if waited { s.here = now.addingTimeInterval(120) }; return nil }
            t = (gained > 0 ? "I learned \(gained == 1 ? "one thing" : "\(gained) things") about you." : "I looked and found nothing new\(facts > 0 ? "; I know \(facts) thing\(facts == 1 ? "" : "s") about you" : "").") + can
        case .signedOut: t = signIn
        case .nothing: t = "There is nothing here that I may read yet." + can
        case .limit: t = "Your Claude has reached its limit for now. I go on by myself when it has room again."
        case .failed: t = "That did not work: \(why). I’ll try again by myself later."
        }
        guard waited else { return nil }
        s.here = nil            // said once; from here on it goes on quietly
        return t
    }
    static let signIn = "Your Claude is not signed in. Open Terminal, run “claude” and type /login; then I go on by myself."
    /// They have said yes, and it cannot begin yet. Said once.
    static func wait(offline: Bool, signedIn: Bool?) -> String? { offline ? "You’re offline just now. I begin as soon as there is a connection." : signedIn == false ? signIn : nil }

    // MARK: words

    /// Mind says in a sentence how a run went.
    static func outcome(_ report: String, stopped: Bool, locked: Bool) -> Outcome {
        if report.hasPrefix("Claude9 is learning already") { return .busy }
        if report.hasPrefix("Stopped") || stopped || locked { return stopped || !locked ? .stopped : .locked }
        if report.hasPrefix("None of the chosen sources is ready") { return .nothing }
        // Claude did not answer everything. Something learned all the same: the rest comes in the next run.
        let gaps = report.range(of: #"questions in a row failed|\d questions? failed \(|answers? made no sense"#, options: .regularExpression) != nil
        if gaps, !report.hasPrefix("I learned") {
            if report.contains("is not signed in") { return .signedOut }
            return report.range(of: #"\blimit\b"#, options: [.regularExpression, .caseInsensitive]) != nil ? .limit : .failed
        }
        return .good(more: gaps || report.contains("There is more to read"))
    }
    /// Why it did not work, without the rest of the report.
    static func reason(_ report: String) -> String {
        guard let a = report.range(of: "failed (", options: .backwards) else { return clean(report, 160) }
        var t = String(report[a.upperBound...]); if let e = t.range(of: ")", options: .backwards) { t = String(t[..<e.lowerBound]) }
        return clean(t, 160).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    }
    static func list(_ l: [String]) -> String { l.count < 2 ? l.first ?? "" : l.dropLast().joined(separator: ", ") + " and " + (l.last ?? "") }

    typealias Words = (line: String, button: String, pill: String, why: String)
    /// The names, as many as there is room for.
    static func some(_ l: [String], _ room: Int) -> String {
        var l = l
        while list(l).count > room, l.count > 1 { l = Array(l.dropLast(l.last == "more" ? 2 : 1)) + ["more"] }
        return list(l)
    }
    /// The one question. `names`: the sources there are; `asks`: for so many of them macOS wants a yes. `before`: they have used “learn me” in an earlier version.
    static func asking(_ names: [String], before: Bool, asks: Int) -> Words {
        if before {
            let l = names.filter { ["Messages", "Mail", "Calendar"].contains($0) }
            return ("Shall I keep an eye on things for you?", "Yes, go ahead", "Keep an eye on things",
                    "A few times a day I’d look at what is new in \(l.isEmpty ? "what you let me read" : list(l)) and tell you only what needs you. Short pieces go to your Claude, as with “learn me”. I send and delete nothing by myself.")
        }
        let head = "I’d read \(some(names, 76))\(asks == 0 ? "" : asks < names.count ? "; macOS asks first for some" : "; macOS asks first"). Short pieces go to your Claude", daily = "Then I learn more once a day, and look a few times a day for what needs you."
        let long = ["\(head) to sum up; what I learn stays on this Mac. \(daily)", "\(head); what I learn stays on this Mac. \(daily)"]
        let why = long.first { $0.count <= 230 } ?? "\(head); what I learn stays on this Mac. Every day I learn more and look for what needs you."
        return ("Shall I get to know you?", "Yes, go ahead", "Get to know me", why)
    }
    /// The other ones. `names`: the sources it is about. `kept`: what macOS keeps from it, in a sentence.
    static func words(_ w: Which, _ names: [String], facts: Int = 0, at: String = "", helpers: [String] = [], kept: String = "", lasting: Bool = true) -> Words {
        let it = names.count == 1 ? "it" : "them", n = some(names, 38)
        switch w {
        case .ask: return asking(names, before: false, asks: names.count)
        case .looks: return asking(names, before: true, asks: 0)
        case .rest: return ("Shall I learn from \(n) too?", "Yes, go ahead", "Learn from the rest too", "macOS asks you once for \(names.count == 1 ? "it" : "each of them"). Choose Allow, and I do the rest by myself.")
        case .disk: return ("Shall I read \(n) too?", "Open Settings", n.count < 19 ? "Read \(n) too" : "Read the rest too",
                            "macOS keeps \(it) locked until you switch Claude9 on in the list that opens. Choose “Quit & Reopen” there, and I go on by myself. I only read; I never answer or delete by myself.")
        case .switched: return ("Did you switch Claude9 on in the settings?", "Yes, restart", "Restart to read more", "macOS lets me read \(n) only after a restart. It takes a few seconds, and nothing is lost. If you left it off, close this, and I won’t ask again.")
        case .start: return ("Shall I restart, to read \(some(names, 32)) too?", "Restart", "Restart to read more",
                             "Another program has started me, so macOS keeps \(it) from me. After the restart it asks you once\(names.count == 1 ? "" : " for each")\(lasting ? "" : ", and again after each update of a copy that was built here"). Nothing is lost.")
        case .show: return ("I know \(facts) things about you now", "Show me", "What you know about me", kept.isEmpty ? "It is all in plain text files on this Mac that you can read and change." : kept)
        case .plan: return ("Shall I give you a short brief every morning at \(at)?", "Yes, please", "A brief every morning", "Your calendar, what is due, and who has written to you. I only read for it. “Show my plans” changes the time.")
        case .others: return ("Shall I ask \(list(helpers)) what \(helpers.count > 1 ? "they know" : "it knows") about you?", "Yes, ask", "Ask \(helpers.first ?? "others") about me",
                              "I open the app, ask once in a new chat and keep what fits you here on this Mac.")
        }
    }
    /// How a step of the run reads in the list of what Nine is doing.
    static func line(_ step: String) -> String {
        let t = "Getting to know you: "
        if step.hasPrefix("Learning from ") { return t + step.dropFirst(14) }
        if step.hasPrefix("Reading ") { return t + "reading " + step.dropFirst(8) }
        return "Getting to know you"
    }
    /// When a morning brief is of use: a little after they usually begin. `starts`: minutes after midnight, one for each of the last days.
    static func morning(_ starts: [Int]) -> String {
        let l = starts.sorted(), m = l.count < 3 ? 480 : min(max((l[l.count / 2] + 14) / 15 * 15, 360), 660)
        return String(format: "%d:%02d", m / 60, m % 60)
    }
}

// MARK: - doing it

/// All of it on one quiet queue; any thread may call.
enum First {
    private static let q = DispatchQueue(label: "claude9.first", qos: .utility), lock = NSLock()
    private static func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
    private static var _s = FirstState(), _line: String?, on = false
    private static var s: FirstState { get { locked { _s } } set { locked { _s = newValue }; save(newValue) } }

    /// What it is doing just now, for the list of what Nine is at.
    static var line: String? { locked { _line } }
    /// They have agreed to it that Nine looks a few times a day for what needs them.
    static var looks: Bool {
        get { locked { _s.looks } }
        set { q.async { if s.looks != newValue { s.looks = newValue } } }
    }

    /// `names`: what macOS will ask about. `seen`: they are waiting for it. `agreed`: what they had let it read before.
    private struct Run { let ids: [String], asks: [String], names: [String]; var typed: String?; let facts: Int; var seen: Bool; let agreed: Set<String> }

    // On q.
    private static var timer: DispatchSourceTimer?, began = Date(), new = false
    private static var quickly = Date.distantPast                       // until then it looks every few seconds
    private static var run: Run?, typed: String?, hidden = false
    private static var net: NWPathMonitor?, offline = false, opened = false, checking = false, waits = false          // (waits: for a moment to restart)
    private static var mine: (which: FirstPlan.Which, seen: Bool, now: Bool)?, why = "", signed = Date.distantPast
    private static var skew = 0.0, signedFor: Bool?, heard = ""        // tests
    private static var now: Date { Date().addingTimeInterval(skew) }

    /// Main thread, once, when the app has started. `new`: for the first time on this Mac.
    static func begin(new n: Bool) {
        guard Parts.own, !testMode || testSwitch("CLAUDE9_FIRST") == "1" else { return }
        q.async {
            guard !on else { return }
            on = true; new = n || testMode && !FileManager.default.fileExists(atPath: file.path); began = now
            if let d = try? Data(contentsOf: file), let l = try? JSONDecoder().decode(FirstState.self, from: d) { locked { _s = l } }
            quickly = now.addingTimeInterval(180)
            // What this Mac tells everybody, once a week: it is no news that waits.
            q.asyncAfter(deadline: .now() + (testMode ? 0.2 : 8)) {
                guard !s.over, !s.off, !Safety.shared.stopped, s.macAt.map({ abs(now.timeIntervalSince($0)) > 6 * 86_400 }) ?? true, !testMode else { return }
                note(FirstMac.look())
            }
            // An app that they keep Claude9 out of from now on: its name goes, too.
            _ = NotificationCenter.default.addObserver(forName: KeptOut.changed, object: nil, queue: nil) { _ in q.async { if s.macAt != nil, !s.over, !s.off, !testMode { note(FirstMac.look()) } } }
            if !testMode {
                let m = NWPathMonitor(); net = m
                m.pathUpdateHandler = { line($0.status == .unsatisfied) }; m.start(queue: q)
            }
            // (Whether there is a connection it hears a moment after this.)
            if testMode { tick() } else { q.asyncAfter(deadline: .now() + 1) { tick() } }
        }
    }
    private static func line(_ off: Bool) {
        guard off != offline else { return }
        offline = off
        if !off, on { quickly = max(quickly, now.addingTimeInterval(120)); tick() }
    }
    private static func note(_ l: FirstMac.Look) { var t = s; FirstMac.note(&t, l); t.macAt = now; s = t }

    private static var file: URL { Mind.folder.appendingPathComponent("first.json") }
    private static func save(_ t: FirstState) {
        guard on, let d = try? JSONEncoder().encode(t) else { return }
        // (Without it the next start would ask them again what they have answered already.)
        if !Results.replace(file, d) { audit("getting to know the person: first.json could not be written") }
    }

    private static func tick() {
        timer?.cancel(); timer = nil
        guard on else { return }
        let n = look()
        switch FirstPlan.next(s, n) {
        case .wait: break
        case .offer(let w, let l): offer(w, l)
        case .run(let ids): learn(ids, n)
        case .excuse:
            s.here = nil
            if let x = FirstPlan.wait(offline: n.offline, signedIn: n.signedIn) { if let t = typed { say(t, x) } else { tell(x) } }
        case .still(let ids):
            s.owes = false
            tell("macOS still keeps \(FirstPlan.list(Mind.shared.sources().filter { ids.contains($0.id) }.map(\.name))) from me. The switch is under System Settings › Privacy & Security › Full Disk Access.")
        case .giveUp:
            s.off = true
            Bar.shared.append("I could not get further with getting to know you\(why.isEmpty ? "" : ": \(clean(why, 160))"). “Learn me” tries it again.", .note)
        }
        guard !FirstPlan.through(s) else { return }
        // It came at a bad moment: the greeting is still up, or a card is open.
        if let m = mine, m.now, !m.seen { Offers.bring(id(m.which)) }
        let t = DispatchSource.makeTimerSource(queue: q), soon = [s.next, s.quiet].compactMap { $0?.timeIntervalSince(now) }.filter { $0 > 0 }.min()
        // Soon after something has happened they may be waiting for it. Once it has worked there is no hurry.
        t.schedule(deadline: .now() + (now < quickly || typed != nil && s.here != nil ? 3 : min(s.good == nil ? 60 : 600, max(soon ?? 600, 5))), leeway: .seconds(1)); t.setEventHandler { tick() }; t.resume()
        timer = t
    }

    /// How things are just now.
    private static func look() -> FirstPlan.Now {
        var n = FirstPlan.Now()
        n.now = now; n.learning = run != nil || Mind.shared.learning
        // (What has gone by itself, or has become useless, asks nothing any more.)
        if let m = mine, !Offers.has(id(m.which)) { mine = nil }
        n.asking = mine != nil
        n.shut = Safety.shared.stopped || ScreenLock.blocked || !testMode && new && s.yes == nil && !AXIsProcessTrusted() && now.timeIntervalSince(began) < 900
        guard !n.shut, !s.over, !s.off, !n.learning else { return n }
        n.signedIn = signedFor ?? signedIn(); n.offline = offline; n.opened = opened
        guard n.signedIn == true || s.yes != nil else { return n }
        n.sources = Mind.shared.sources().filter { ($0.onByDefault || s.more.contains($0.id)) && (typed != nil || byItself($0)) }.map { ($0.id, $0.need) }
        n.facts = Mind.shared.facts.count
        n.ours = Mind.ours; n.lasting = signature || typed != nil || FirstPlan.before(s.here, now)       // (they are waiting for it: then it is worth it all the same)
        n.hasPlan = PlanBook.shared.all.contains { ($0.name + " " + $0.task).range(of: #"morning|overview|\bbrief|my day|überblick|good day"#, options: [.regularExpression, .caseInsensitive]) != nil }
        n.others = helpers.count
        return n
    }
    /// What it reads without “learn me”.
    private static func byItself(_ x: Mind.Source) -> Bool { x.need == .ready || !FirstPlan.later.contains(x.id) }
    /// Asked again now and then while it is missing: they may be signing in right now.
    private static func signedIn() -> Bool? {
        if ClaudeSignIn.known == true { return true }
        guard now.timeIntervalSince(signed) > (now.timeIntervalSince(began) < 1800 ? 60 : 900) else { return ClaudeSignIn.known }
        signed = now
        let was = ClaudeSignIn.known, v = check()
        if v == true, was == false { AgentHub.shared.warm() }
        return v
    }
    /// Claude Code can hang, and what it has started can keep its output open even after it was ended. Then this queue goes on after ten seconds, and a run tells what is wrong.
    private static func check() -> Bool? {
        guard !checking else { return ClaudeSignIn.known }
        final class Box { var v: Bool? }                // written before the signal, read after it
        let b = Box(), done = DispatchSemaphore(value: 0)
        checking = true
        Thread.detachNewThread { b.v = ClaudeSignIn.check(); done.signal(); q.async { checking = false } }
        return done.wait(timeout: .now() + 10) == .success ? b.v : nil
    }
    /// Signed by somebody, so that macOS knows the next version again. A copy that was only built here loses what was allowed with every update.
    static let signature: Bool = {
        var c: SecCode?, st: SecStaticCode?, i: CFDictionary?
        guard SecCodeCopySelf([], &c) == errSecSuccess, let c, SecCodeCopyStaticCode(c, [], &st) == errSecSuccess, let st,
              SecCodeCopySigningInformation(st, SecCSFlags(rawValue: kSecCSSigningInformation), &i) == errSecSuccess, let d = i as? [String: Any] else { return false }
        return !((d[kSecCodeInfoCertificates as String] as? [Any]) ?? []).isEmpty
    }()

    // MARK: a run

    private static func learn(_ ids: [String], _ n: FirstPlan.Now) {
        let all = Mind.shared.sources(), asks = n.have(.asks).filter(ids.contains)
        // They are waiting for it, or have just done something for it. Later it goes on without a card.
        run = Run(ids: ids, asks: asks, names: all.filter { asks.contains($0.id) }.map(\.name), typed: typed, facts: Mind.shared.facts.count, seen: typed != nil || s.due != nil || FirstPlan.before(s.here, now), agreed: Set(Mind.shared.growsFrom))
        typed = nil; hidden = false
        locked { _line = FirstPlan.line("") }
        audit("getting to know the person: \(ids.count) sources")
        var t = s; FirstPlan.begins(&t, asks: asks); s = t
        Mind.shared.learn(ids.sorted { a, b in (all.firstIndex { $0.id == a } ?? 0) < (all.firstIndex { $0.id == b } ?? 0) }, days: 120, think: Parts.think, progress: { step, part in
            locked { _line = FirstPlan.line(step) }
            q.async {
                guard let r = run, r.seen, !hidden, uiEnabled else { return }
                // A window of macOS comes up now, or is up already: that it is wanted, the card says.
                let ask = r.names.contains { step == "Reading " + $0 }
                Widgets.shared.show(Widget(id: "learn", kind: .progress(part, detail: clean(ask ? "\(step): if macOS asks you, choose Allow" : step, 110)), title: "Getting to know you", symbol: "brain", footer: "Short pieces go to your Claude. “Stop learning” ends it"))
            }
        }, done: { report in q.async { ended(report) } })
    }
    private static func ended(_ report: String) {
        guard let r = run else { return }
        run = nil
        locked { _line = nil }
        if uiEnabled { Widgets.shared.close("learn") }
        let how = FirstPlan.outcome(report, stopped: Safety.shared.stopped, locked: ScreenLock.blocked), l = Mind.shared.sources(), n = Mind.shared.facts.count
        if how != .busy { why = FirstPlan.reason(report) }
        var t = s
        // (Everything may have been forgotten, or learning stopped, in the meantime.)
        if !t.over {
            FirstPlan.ended(&t, r.ids, asks: r.asks, after: l.map { ($0.id, $0.need) }, how, now)
            // They asked for it, or have just said yes: it ends with a word. (That there is something new, the line in the notch says.)
            let w = t.off ? nil : FirstPlan.word(&t, how, waited: r.seen, gained: report.hasPrefix("I learned") ? max(n - r.facts, 1) : 0, facts: n, why: why, kept: kept(l), now)
            s = t
            // (A run only knows its own sources.)
            Mind.shared.grows(from: r.agreed.union(r.ids.filter { i in l.contains { $0.id == i && $0.need == .ready } }).sorted())
            if case .good = how, w == nil { AgentHub.shared.did(r.typed ?? "(getting to know the user)", report) }
            if let w { say(r.typed ?? "(getting to know the user)", w) }
        }
        quickly = max(quickly, now.addingTimeInterval(120))
        tick()
    }
    /// What it could not look at, and what helps.
    private static func kept(_ l: [Mind.Source]) -> String {
        let no = l.filter { $0.onByDefault && $0.need == .refused }.map(\.name)
        if !no.isEmpty { return "macOS keeps me out of \(FirstPlan.list(no)): System Settings › Privacy & Security changes that." }
        if l.contains(where: { $0.id == "mail" && $0.need == .gone && $0.help == nil }) { return "Your mail is not on this Mac. Add the account under System Settings › Internet Accounts, and I can read it too." }
        return ""
    }
    private static func say(_ typed: String, _ text: String) { tell(text); AgentHub.shared.did(typed, text) }
    private static func tell(_ text: String) { if testMode { heard += "| " + text }; Bar.shared.tell(text) }

    // MARK: the questions

    private static func id(_ w: FirstPlan.Which) -> String { "first." + w.rawValue }

    private static func offer(_ w: FirstPlan.Which, _ ids: [String]) {
        let all = Mind.shared.sources(), i = id(w)
        // Just now they have said yes, or this is the first start: they are here, and know what it is about.
        let here = typed != nil || w == .ask && new && s[.ask].at.isEmpty || FirstPlan.before(s.here, now)
        guard here || Auto.shared.level != .off else { return }         // “only when I ask”
        let known = w == .looks || Mind.shared.hasLearned, there = all.filter { $0.onByDefault && byItself($0) && (known ? $0.need == .ready : ![.gone, .refused, .closed].contains($0.need)) }
        let t = w == .ask || w == .looks ? FirstPlan.asking(there.map(\.name), before: known, asks: there.filter { $0.need != .ready }.count)
            : FirstPlan.words(w, all.filter { ids.contains($0.id) }.map(\.name), facts: Mind.shared.facts.count, at: w == .plan ? morning() : "", helpers: helpers, kept: kept(all), lasting: signature)
        var o = Offer(id: i, kind: "first", line: t.line, button: t.button, pill: t.pill, why: t.why, symbol: "brain", until: Date().addingTimeInterval(3 * 86_400), weight: 0.85)
        o.told = true; o.secs = 45
        switch w {
        case .ask: o.weight = 0.95; o.secs = 90; o.still = { s.yes == nil }
        case .rest, .disk, .switched, .start: break
        case .looks: o.weight = 0.7; o.symbol = "eyes"
        case .show: o.told = false; o.secs = 20; o.weight = 0.7
        case .plan: o.secs = 25; o.weight = 0.6; o.symbol = "sun.max"
        case .others: o.secs = 20; o.weight = 0.4; o.symbol = "bubble.left.and.bubble.right"
        }
        if [.rest, .disk, .switched, .start].contains(w) {          // they may have seen to it themselves
            let need: Mind.Source.Need = w == .rest ? .asks : w == .start ? .start : .disk
            o.still = { Mind.shared.sources().contains { ids.contains($0.id) && $0.need == need } }
        }
        o.shown = { q.async { if mine?.which == w { mine?.seen = true }; var t = s; FirstPlan.shown(&t, w, now); s = t } }
        o.no = { closed in q.async { answered(w, closed ? .closed : .alone) } }
        o.yes = { q.async { answered(w, .yes) } }
        mine = (w, false, here)
        if Offers.has(i) { Offers.drop(i) }            // from yesterday: the same once more
        Offers.put(o, now: here)
    }
    private static func answered(_ w: FirstPlan.Which, _ how: Offers.End) {
        if mine?.which == w { mine = nil }
        if how != .yes { typed = nil }
        let before = w == .ask && how == .yes && Mind.shared.hasLearned
        var t = s
        FirstPlan.answered(&t, w, how, now)
        if before { FirstPlan.knew(&t, Mind.shared.sources().map { ($0.id, $0.need) }, now) }
        s = t
        guard how == .yes else { return }
        quickly = max(quickly, now.addingTimeInterval(600))
        switch w {
        case .ask where before, .looks: Bar.shared.nod("I’ll keep an eye on things")
        case .ask, .rest: if !Mind.shared.growing { Mind.shared.growing = true }
        case .disk:
            opened = true
            DispatchQueue.main.async {
                if !testMode, let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(u) }
                Bar.shared.tell("Switch Claude9 on in the list and choose “Quit & Reopen”. After that I go on by myself.")
            }
        case .switched, .start: restart()
        case .show: Parts.showFacts()
        case .plan: brief()
        case .others: Parts.askOthers(helpers)
        }
        tick()
    }

    /// ChatGPT and the Claude app, when they are here and Claude9 may use them.
    private static var helpers: [String] {
        [("ChatGPT", "com.openai.chat"), ("Claude", "com.anthropic.claudefordesktop")].filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.1) != nil && !KeptOut.has($0.1) }.map(\.0)
    }

    private static func morning() -> String {
        let c = Calendar.current, today = c.startOfDay(for: now)
        return FirstPlan.morning((1...10).compactMap { d in
            guard let day = c.date(byAdding: .day, value: -d, to: today), let four = c.date(bySettingHour: 4, minute: 0, second: 0, of: day),
                  let b = Trail.shared.blocks(from: four, to: four.addingTimeInterval(20 * 3600)).first else { return nil }
            return c.component(.hour, from: b.from) * 60 + c.component(.minute, from: b.from)
        })
    }
    private static func brief() {
        let at = morning()
        do {
            _ = try PlanDesk.add("morning brief", ["every": "day", "at": at, "name": "Morning brief"], own: "a short brief of my day every morning at \(at)")
            Bar.shared.nod("Every morning at \(at)")
            AgentHub.shared.did("(an offer of Claude9)", "The user has said yes to a morning brief: it is planned for every day at \(at). Nothing is to be done now.")
        } catch { Bar.shared.append((error as? C9Error)?.msg ?? "\(error)", .error) }
    }

    /// Main thread. The same for a newer build (Renewal).
    static func renew() { q.async { restart() } }
    /// Ends Claude9 and has macOS open it again: then it is a program of its own, whoever had started it before.
    private static func restart() {
        guard !AgentHub.shared.running, !Jobs.shared.all.contains(where: { $0.state == .working || $0.state == .starting }) else {
            if quickly < now.addingTimeInterval(590) { quickly = now.addingTimeInterval(600) }
            if !waits { Bar.shared.nod("As soon as I’m done here"); waits = true; q.asyncAfter(deadline: .now() + 5) { waits = false; restart() } }
            return
        }
        guard !testMode else { Bar.shared.nod("(restart)"); return }
        var a: posix_spawnattr_t?, pid: pid_t = 0
        posix_spawnattr_init(&a); defer { posix_spawnattr_destroy(&a) }
        posix_spawnattr_setflags(&a, Int16(POSIX_SPAWN_SETSID))         // it has to outlive this program and whoever started it
        let args = ["/bin/sh", "-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; exec /usr/bin/open \"$2\"", "sh", "\(getpid())", Bundle.main.bundlePath]
        var c = args.map { strdup($0) } + [nil]; defer { c.forEach { free($0) } }
        guard posix_spawn(&pid, "/bin/sh", nil, &a, &c, environ) == 0 else { Bar.shared.append("I could not restart myself. Quit Claude9 in the C9 menu and open it again.", .error); return }
        audit("restarts")
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }

    // MARK: what the person says

    /// “Learn me”, and the item in the menu.
    static func again(_ text: String) {
        q.async {
            guard on else { return Bar.shared.tell("Not in tests.") }
            if Safety.shared.stopped { return tell("I’m stopped. Press Resume first, then I can get to know you.") }       // (from the menu)
            if run != nil {         // now they want to see it, and to hear how it ends
                run?.seen = true; if run?.typed == nil { run?.typed = text }; hidden = false
                return tell("I’m at it already. The small card shows how far I am.")
            }
            if (signedFor ?? check()) == false { return Bar.shared.tell(ClaudeSignIn.howTo, .error) }
            for w in FirstPlan.Which.allCases { Offers.drop(id(w)) }
            mine = nil; typed = text
            if !Mind.shared.growing { Mind.shared.growing = true }
            var t = s
            FirstPlan.again(&t, now); s = t
            quickly = now.addingTimeInterval(600)
            let n = look(), step = FirstPlan.next(t, n)
            // Nothing at all may be there for it. Then that is the answer. (While it looks at what is new, as it does each day, this waits its turn.)
            if !n.learning, !n.shut, step == .wait { typed = nil; say(text, "There is nothing here that I may read yet. \(kept(Mind.shared.sources()))".trimmingCharacters(in: .whitespaces)) }
            else if step != .excuse { Bar.shared.nod("I’m on it") }
            tick()
        }
    }
    /// “Stop learning”. While it is at it, that ends it, and it does not begin by itself again. Otherwise nothing more is learned each day.
    /// `all`: it does not look for what needs them either.
    static func stop(_ text: String, all: Bool = false) {
        q.async {
            let at = run != nil || Mind.shared.learning
            Mind.shared.stopLearning()
            for w in FirstPlan.Which.allCases { Offers.drop(id(w)) }        // (nor any of its questions)
            mine = nil; typed = nil
            var t = s; t.off = true; if all { t.looks = false; t[.looks].done = true }; s = t
            Mind.shared.growing = false
            say(text, (at ? "Stopped. What I’ve learned stays; “learn me” goes on from there." : "I learn nothing new by myself any more. “Learn me” begins again.")
                + (t.looks ? " I still look a few times a day for what needs you; “stop reading my things” ends that, too." : ""))
        }
    }
    /// After “forget everything”: nothing by itself any more, and no questions either.
    static func forgotten() {
        q.async {
            for w in FirstPlan.Which.allCases { Offers.drop(id(w)) }
            mine = nil; typed = nil
            var t = FirstState(); t.over = true; s = t
            Mind.shared.grows(from: [])         // (a run may just have ended)
        }
    }
    /// They have closed the small card: it does not come back for this run.
    static func closed(_ id: String) { if id == "learn" { q.async { hidden = true } } }

    private static let stops: Set<String> = ["stop learning", "stop learning about me", "stop getting to know me", "stop reading my things", "do not learn", "don't learn any more", "dont learn any more",
                                             "do not learn about me", "don't learn about me", "dont learn about me", "learn nothing more", "hör auf zu lernen", "nicht mehr lernen", "lern nichts mehr"]
    static func own(_ text: String, _ words: [String]) -> Local.Own? {
        let t = words.filter { !["please", "nine", "claude", "hey", "ok", "okay", "now", "bitte"].contains($0) }.joined(separator: " ").replacingOccurrences(of: "’", with: "'")
        guard stops.contains(t) else { return nil }
        let all = t == "stop reading my things"
        return Local.Own(title: all ? "Stop reading your things" : "Stop learning about you", symbol: "brain") { stop(text, all: all) }
    }

    // MARK: tests

    /// {"do": state | signed | offline | again | stop | later | mac}
    static func hook(_ a: [String: Any]) -> String {
        q.sync {
            switch a["do"] as? String {
            case "signed": signedFor = a["yes"] as? Bool; quickly = now.addingTimeInterval(120); tick()
            case "offline": line(a["yes"] as? Bool ?? true)
            case "again": q.async { again(a["text"] as? String ?? "learn me") }
            case "stop": q.async { stop("stop learning") }
            case "later": skew += (a["secs"] as? NSNumber)?.doubleValue ?? 0; tick()
            case "mac":
                var l = FirstMac.Look()
                l.name = a["name"] as? String ?? ""; l.account = a["account"] as? String ?? ""; l.languages = a["languages"] as? [String] ?? []; l.region = a["region"] as? String ?? ""
                l.clock24 = a["clock24"] as? Bool; l.browser = a["browser"] as? String ?? ""; l.mail = a["mail"] as? String ?? ""
                l.dock = a["dock"] as? [String] ?? []; l.used = a["used"] as? [String] ?? []; l.code = a["code"] as? [String] ?? []; l.codeAt = a["at"] as? String ?? ""
                note(l)
            default: break
            }
            let n = look()
            return "yes \(s.yes != nil), looks \(s.looks), read \(s.read.joined(separator: "+")), bad \(s.bad), off \(s.off), over \(s.over), at \(line ?? "-"), up \(mine.map { $0.which.rawValue + ($0.seen ? " seen" : "") } ?? "-"), next \(FirstPlan.next(s, n)), facts \(Mind.shared.facts.count), said \(heard.isEmpty ? "-" : heard)"
        }
    }
}

// MARK: - what this Mac tells every program

/// Nothing here makes macOS ask, and nothing of it is sent anywhere now. (What it writes down goes to Claude with commands later, like the rest of the memory.)
enum FirstMac {
    struct Look { var name = "", account = "", languages: [String] = [], region = "", clock24: Bool?, browser = "", mail = "", dock: [String] = [], used: [String] = [], code: [String] = [], codeAt = "" }

    static func sentences(_ l: Look) -> [(kind: String, text: String, topic: Mind.Topic)] {
        var o: [(kind: String, text: String, topic: Mind.Topic)] = []
        func list(_ a: [String], _ most: Int, _ room: Int) -> String {
            var b: [String] = []
            for x in a where !b.contains(x) && b.count < most && b.joined(separator: ", ").count + x.count < room { b.append(x) }
            return FirstPlan.list(b)
        }
        let name = l.name.trimmingCharacters(in: .whitespacesAndNewlines), bare = name.lowercased()
        // Many accounts are only called something.
        if name.count >= 2, name.count <= 60, bare != l.account.lowercased() || name.contains(" "), !name.contains(where: \.isNumber), name.allSatisfy({ $0.isLetter || " .-'’".contains($0) }),
           !["admin", "administrator", "user", "owner", "guest", "test", "root", "apple", "home", "family", "office", "macbook", "my mac", "mac user", "local admin"].contains(bare) { o.append(("name", "My name is \(name)", .me)) }
        if let f = l.languages.first { o.append(("languages", "My Mac is set to \(f)" + (l.languages.count > 1 ? " first, then \(list(Array(l.languages.dropFirst()), 3, 60))" : ""), .me)) }
        if !l.region.isEmpty { o.append(("region", "My Mac shows dates as in \(l.region)" + (l.clock24.map { $0 ? ", with a 24-hour clock" : ", with a 12-hour clock" } ?? ""), .tools)) }
        if !l.browser.isEmpty { o.append(("browser", "My browser is \(l.browser)", .tools)) }
        if !l.mail.isEmpty { o.append(("mail", "My mail app is \(l.mail)", .tools)) }
        if !l.used.isEmpty { o.append(("used", "The apps I use most are \(list(l.used, 6, 120))", .tools)) }
        let dock = l.dock.filter { !l.used.contains($0) }
        if !dock.isEmpty { o.append(("dock", "In my Dock I also keep \(list(dock, 7, 120))", .tools)) }
        if !l.code.isEmpty { o.append(("code", "My code projects in \(l.codeAt.isEmpty ? "my home folder" : l.codeAt) are \(list(l.code, 6, 110))", .projects)) }
        return o
    }

    private static func mark(_ t: String) -> String { SHA256.hash(data: Data(t.utf8)).prefix(9).map { String(format: "%02x", $0) }.joined() }

    /// What is new or has changed goes into the memory. What they have taken out of it, or changed there, stays as they want it.
    static func note(_ s: inout FirstState, _ l: Look, in m: Mind = .shared) {
        let new = sentences(l)
        func old(_ k: String) -> Mind.Fact? { s.mac[k].flatMap { p in p.count > 1 && !p[1].isEmpty ? m.facts.first { $0.source.lowercased() == "this mac" && mark($0.text) == p[1] } : nil } }
        for (kind, text, topic) in new {
            let h = mark(text)
            if s.mac[kind]?.first == h { continue }
            if s.mac[kind] != nil {
                guard let f = old(kind) else { s.mac[kind] = [h, ""]; continue }
                m.forget("#\(f.id)")
            } else {        // first.json was lost: what an earlier start has noted of this kind makes room. (Three words tell the kinds apart.)
                let a = text.split(separator: " ").prefix(3).joined(separator: " ") + " ", t = Mind.tidy(text, own: false)
                for f in m.facts where f.source.lowercased() == "this mac" && f.text.hasPrefix(a) && f.text != t { m.forget("#\(f.id)") }
            }
            // (On a full disk it is in the memory all the same, and is written later.)
            _ = try? m.remember(text, topic: topic, source: "this Mac")
            let kept = mark(Mind.tidy(text, own: false))
            s.mac[kind] = [h, m.facts.contains { mark($0.text) == kept } ? kept : ""]
        }
        for k in Array(s.mac.keys) where !new.contains(where: { $0.kind == k }) {
            // (What they have taken out stays out, also when this Mac has it again one day.)
            if let f = old(k) { m.forget("#\(f.id)"); s.mac[k] = nil }
        }
    }

    // MARK: looking

    /// Takes a moment; not on the main thread.
    static func look() -> Look {
        var l = Look()
        let en = Locale(identifier: "en")
        l.name = NSFullUserName(); l.account = NSUserName()
        for i in Locale.preferredLanguages.prefix(6) {
            if let c = Locale(identifier: i).language.languageCode?.identifier, let n = en.localizedString(forLanguageCode: c), !l.languages.contains(n), l.languages.count < 3 { l.languages.append(n) }
        }
        l.region = Locale.current.region.flatMap { en.localizedString(forRegionCode: $0.identifier) } ?? ""
        l.clock24 = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current).map { !$0.contains("a") }
        l.browser = opens("https://example.com"); l.mail = opens("mailto:someone@example.com")
        for t in CFPreferencesCopyAppValue("persistent-apps" as CFString, "com.apple.dock" as CFString) as? [[String: Any]] ?? [] {
            guard let d = t["tile-data"] as? [String: Any], let n = d["file-label"] as? String else { continue }
            if let a = known(n, d["bundle-identifier"] as? String ?? "", at: ((d["file-data"] as? [String: Any])?["_CFURLString"] as? String).flatMap { URL(string: $0) }) { l.dock.append(a) }
        }
        l.used = used()
        (l.code, l.codeAt) = code()
        return l
    }
    private static func opens(_ u: String) -> String {
        guard let u = URL(string: u), let a = NSWorkspace.shared.urlForApplication(toOpen: u) else { return "" }
        return known(name(a), near(a) ? Bundle(url: a)?.bundleIdentifier ?? "" : "") ?? ""       // (what it is for is clear here)
    }
    private static func name(_ a: URL) -> String { let n = near(a) ? FileManager.default.displayName(atPath: a.path) : a.lastPathComponent; return n.hasSuffix(".app") ? String(n.dropLast(4)) : n }

    /// Belongs to every Mac and says nothing about anybody.
    private static let common: Set<String> = ["finder", "system settings", "app store", "launchpad", "apps", "installer", "mission control", "siri", "claude9", "migration assistant", "activity monitor", "time machine"]
    /// The name of an app or a folder can say what is nobody's business: illness, love, faith, money, a quarrel, what somebody hides.
    private static let shy = try? NSRegularExpression(pattern: #"\b(?:tinder|bumble|grindr|hinge|badoo|ok ?cupid|feeld|lovoo|parship|elite ?partner|eharmony|scruff|happn|taimi|jdate|tantan|coffee meets bagel|plenty of fish|ashley madison|christian mingle|dating|\w*singles|hookups?|girlfriend|boyfriend|escorts?|"#
        + #"porn\w*|sex\w*|adult|nsfw|xxx|xhamster|xvideos|xnxx|only ?fans|fansly|chaturbate|stripchat|hentai|nutaku|lovense|f95\w*|erotic\w*|fetish\w*|kink\w*|rule ?34|bonga\w*|nudes?|"#
        + #"flo|clue|ovia|period(?: track\w*| calendar| diary| log\w*|$)|natural cycles|ovulat\w*|fertil\w*|pregnan\w*|abortion\w*|baby|health\w*|medi(?:cal|cine|cation|safe)\w*|doctor\w*|zocdoc|doctolib|webmd|my ?chart|good ?rx|\w*clinic\w*|patients?|\w*therap\w*|talkspace|better ?help|headspace|woebot|wysa|daylio|"#
        + #"mood(?:path|fit| tracker| diary| journal)?|mental\w*|anxiety|depress\w*|suicid\w*|burn ?out|adhd|adhs|autis\w*|noom|weight (?:watchers|loss)|lose it|diet\w*|calorie\w*|quit (?:genius|smoking|drinking)|smoke ?free|sober|rehab|addict\w*|alcohol\w*|12 step|aa meetings?|recovery record|"#
        + #"diabet\w*|my ?sugr|dexcom|freestyle libre|libre ?view|insulin|glucose|kardia|pill\w*|hospital\w*|teladoc|hiv|aids|cancer|migraine|ptsd|n? ?ocd|gesundheit\w*|kranken\w*|apotheke\w*|zyklus\w*|schwanger\w*|partnersuche|bibel|bible|qur ?an|koran|pray(?:ers?)?|muslim|islam\w*|jesus|gospel|catholic|jewish|church|kirche\w*|mosque|synagogue|hallow|torah|rosary|"#
        + #"\w*casino\w*|\w*poker\w*|bet(?:s|ting|way|fair|\d+)?|gambl\w*|lott\w+|draft ?kings|fan ?duel|bwin|william hill|slotomania|tipico|trading|traders?|crypto|coinbase|binance|ledger|wallet|electrum|trezor|metamask|\w*coins?|coin ?tracker|webull|chase mobile|\w*bank\w*|\w*sparkasse\w*|paypal|venmo|revolut|robinhood|klarna|afterpay|monzo|"#
        + #"n ?26|quicken|ynab|etoro|fidelity|schwab|vanguard|thinkorswim|brokers?|scalable capital|trade republic|money\w*|cash|credit|kredit\w*|tax(?:es|fix|act)?|steuer\w*|elster\w*|loans?|debts?|payday|pay ?roll|pay ?slips?|salary|gehalt\w*|lohn\w*|schulden\w*|bankrupt\w*|invest(?:ment|ing|or)?s?|sofi|"#
        + #"tor browser|onion|\w*vpn|\w*torrent\w*|popcorn time|soulseek|jdownloader|(?:m|flexi)?spy(?:ware|ing)?|key ?logg\w*|vera ?crypt|cryptomator|hide my|crack(?:er|ed|ing)|malware|ransomware|surfshark|deluge|vuze|pass\w*|otp|\w*vault\w*|authenticator|authy|2 ?fas|ente auth|yubi ?key|buttercup|"#
        + #"padloc|step two|keychain|secrets?|credentials?|private|seed phrases?|divorce\w*|custody|family wizard|will maker|last will|funeral\w*|job (?:hunt|search)\w*|resign\w*|asylum|lawsuits?)\b"#, options: [.caseInsensitive])
    /// The same for apps whose whole name is a word like any other.
    private static let only: Set<String> = ["match", "her", "ro", "hims", "hers", "wise", "calm", "peanut", "raya", "chase", "affirm", "seeking", "muzz", "glorify", "exodus", "kraken", "kraken pro", "transmission", "current", "chime", "dave", "cleo", "stash", "acorns", "mint", "loop", "glow", "aura", "finch", "stoic",
                                            "reframe", "lasting", "paired", "pure", "thursday", "inner circle", "the league"]
    /// … and for folders: what a firm keeps to itself.
    private static let firm = try? NSRegularExpression(pattern: #"\b(?:confidential\w*|classified|ndas?|internal|stealth|unreleased|unannounced|leak(?:ed|s)|acquisitions?|mergers?|takeover|layoffs?|severance|restructur\w*|whistle ?blow\w*|embargo\w*|proprietary|geheim\w*|vertraulich\w*|(?:labou?r|trade) union|union organi[sz]\w*)\b"#, options: [.caseInsensitive])
    /// “PokerStars” and “my_bank-app” are made of words, too. (A list that is broken shuts everything.)
    static func shuts(_ n: String, folder: Bool = false) -> Bool {
        let w = n.replacingOccurrences(of: #"(?<=\p{Ll})(?=\p{Lu})|(?<=\d)(?=\p{L})|(?<=\p{L})(?=\d)|[_.-]+"#, with: " ", options: .regularExpression)
        func hits(_ r: NSRegularExpression?) -> Bool { r.map { r in [n, w].contains { r.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil } } ?? true }
        return hits(shy) || (folder ? hits(firm) : only.contains(n.lowercased()))
    }
    /// Whether an app says itself that it is a tool, or is known as one by its maker. No list of names knows every app for illness, love or money, so
    /// one that says nothing is left out. So is what is made for the phone (it has a wrapper): nearly everything from banks, doctors and for dates is.
    static func tool(_ a: URL, _ bundle: String) -> Bool {
        guard near(a), !FileManager.default.fileExists(atPath: a.path + "/Wrapper") else { return false }
        let k = (Bundle(url: a)?.infoDictionary?["LSApplicationCategoryType"] as? String ?? "").lowercased().replacingOccurrences(of: "public.app-category.", with: "")
        return makers.contains { bundle.hasPrefix($0) } || kinds.contains(k) || k.hasSuffix("-games") && k != "casino-games"
    }
    private static let kinds: Set<String> = ["productivity", "developer-tools", "graphics-design", "photography", "video", "music", "utilities", "business", "education", "reference", "entertainment", "news", "games", "travel", "weather", "social-networking"]
    private static let makers = ["com.apple.", "com.google.", "com.microsoft.", "org.mozilla.", "com.brave.", "company.thebrowser.", "com.vivaldi.", "com.operasoftware.", "com.adobe.", "com.jetbrains.", "org.blenderfoundation.", "com.spotify.", "us.zoom.", "com.figma.", "com.tinyspeck.", "com.hnc.Discord", "notion.id",
                                 "md.obsidian", "com.docker.", "com.github.", "com.sublimetext.", "org.videolan.", "com.obsproject.", "com.unity3d.", "com.googlecode.iterm2", "net.kovidgoyal.", "com.mitchellh.", "dev.warp.", "dev.zed.", "com.todesktop.230313mzl4w4u92", "com.anthropic.", "com.openai.", "org.libreoffice.",
                                 "org.audacityteam.", "com.valvesoftware.", "com.ableton.", "com.autodesk.", "com.mathworks.", "org.rstudio.", "org.zotero.", "net.whatsapp.", "ru.keepcoder.", "org.telegram.", "com.raycast.", "com.linear", "com.postmanlabs.", "com.axosoft.gitkraken", "com.blackmagic-design.", "com.sketchup.", "net.ankiweb."]
    /// Whether one can look into an app. When it lies in Downloads or on another disk, macOS would ask.
    static func near(_ a: URL, _ home: String = NSHomeDirectory()) -> Bool { ["/Applications/", "/System/", home + "/Applications/"].contains { a.path.hasPrefix($0) } }
    /// The name of an app as it can stand in a sentence, or nil when it is to be left out.
    static func known(_ n: String, _ bundle: String, at a: URL? = nil) -> String? {
        let n = n.unicodeScalars.filter { $0.properties.generalCategory != .format && $0.properties.generalCategory != .control }.reduce(into: "") { $0.unicodeScalars.append($1) }.trimmingCharacters(in: .whitespaces)
        guard n.count >= 2, n.count <= 32, !common.contains(n.lowercased()), n.contains(where: \.isLetter), n.allSatisfy({ $0.isLetter || $0.isNumber || " .-_&+!'’()".contains($0) }) else { return nil }
        if shuts(n) || a.map({ !tool($0, bundle) }) ?? false || KeptOut.has(bundle) || TrailClean.seen(Trail.Scene(app: n, bundle: bundle)) == nil { return nil }
        return Mind.refuses("I use \(n)", .tools) ? nil : n
    }

    /// The apps with the most days on which they were used lately, as Spotlight knows them.
    private static func used() -> [String] {
        let f = FileManager.default, from = Date().addingTimeInterval(-60 * 86_400)
        var l: [(days: Int, last: Date, name: String)] = []
        func take(_ dir: URL, _ deep: Bool) {
            for u in (try? f.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [] {
                guard u.pathExtension == "app" else { if deep, u.hasDirectoryPath { take(u, false) }; continue }
                guard let i = MDItemCreateWithURL(nil, u as CFURL), let days = MDItemCopyAttribute(i, "kMDItemUsedDates" as CFString) as? [Date] else { continue }
                let d = days.filter { $0 > from }
                if d.count >= 4, let last = d.max(), let n = known(name(u), Bundle(url: u)?.bundleIdentifier ?? "", at: u) { l.append((d.count, last, n)) }
            }
        }
        for p in ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"] { take(URL(fileURLWithPath: p, isDirectory: true), p != "/System/Applications") }
        return l.sorted { ($0.days, $0.last) > ($1.days, $1.last) }.prefix(6).map(\.name)
    }

    /// Folders with code, from the places in the home folder where macOS does not ask before one looks.
    /// (Other disks and servers can hang in there, too.)
    static func code(_ home: String = NSHomeDirectory(), disks: [String] = (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil) ?? []).map(\.path)) -> ([String], String) {
        let f = FileManager.default, shut = (["Desktop", "Documents", "Downloads", "Library", "Pictures", "Music", "Movies"].map { home + "/" + $0 } + disks.filter { $0.hasPrefix(home + "/") }).map { $0.lowercased() }
        var best: (names: [String], at: String) = ([], ""), seen: Set<String> = []
        for d in ["Developer", "Projects", "Code", "dev", "src", "repos", "git", "workspace", "Sites"] {
            // (A link may lead to where macOS does ask, or to another disk.)
            let at = URL(fileURLWithPath: home + "/" + d).resolvingSymlinksInPath().path
            let low = at.lowercased()               // the same folder to macOS
            guard at.hasPrefix(home + "/"), !shut.contains(where: { low == $0 || low.hasPrefix($0 + "/") }), seen.insert(low).inserted, let l = try? f.contentsOfDirectory(atPath: at) else { continue }
            let own = l.prefix(400).compactMap { n -> (String, Date)? in
                guard !n.hasPrefix("."), n.count >= 2, n.count <= 30, n.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || " ._-".contains($0)) }), n.contains(where: \.isLetter), !TrailClean.random(n), !shuts(n, folder: true) else { return nil }
                let a = try? f.attributesOfItem(atPath: at + "/" + n)
                guard a?[.type] as? FileAttributeType == .typeDirectory, [.typeDirectory, .typeRegular].contains((try? f.attributesOfItem(atPath: at + "/" + n + "/.git"))?[.type] as? FileAttributeType), !Mind.refuses("I work on \(n)", .projects) else { return nil }
                let when = ["logs/HEAD", "index", "HEAD"].compactMap { (try? f.attributesOfItem(atPath: at + "/" + n + "/.git/" + $0))?[.modificationDate] as? Date }.max() ?? .distantPast
                return (n, when)
            }.sorted { $0.1 > $1.1 }.prefix(6).map(\.0)
            if own.count > best.names.count { best = (Array(own), "~/" + (at.dropFirst(home.count + 1))) }
        }
        return best
    }
}
