import Foundation

/// A conversation, kept track of: who is being talked to, whether a sentence is over, and what it is meant to do.
///
/// Two questions are kept apart. Is it for Claude9? Is it finished? Only when both are answered with yes does anything
/// happen, and in doubt the answer is no: a sentence that was wrongly left alone costs the person one word (“Claude”),
/// one that was wrongly taken does something nobody asked for.
///
/// What is not for Claude9 is not shown, not sent, not written down, and forgotten after a few seconds.
///
/// There is no microphone, no window and no clock in here: Senses feeds it, the notch shows what it decides, and a test
/// can play a whole evening in a second. Everything happens on one thread (in the app: the main thread).
final class Talk {
    enum Sign: String { case off, listening, waiting, working, muted }
    /// What a message is: something new, an addition to what Claude is doing, or a change of course.
    enum How: String { case new, more, change }

    /// How things are on the Mac just now. Looked up whenever something is weighed.
    struct Scene {
        var working = false         // Claude is at work for the person
        var held = false            // … and holds still, because they said so
        var stopped = false         // the emergency stop, or a locked screen
        var call = false            // another app is using the microphone
        var sound = false           // the Mac plays something: a film, a song
        var labels: [String] = []   // names that are on the screen
        var typed = ""              // what the person has written in the field with their hands
        var aloud = ""              // what Claude9 is reading out just now, or was a moment ago
        var turn = false            // Claude has handed them a step, and waits to hear that it is done
    }
    /// Some words in one voice.
    struct Part {
        var text: String
        var who = 0                 // which of the voices in this stretch of speech
        var other: Double? = nil    // 0 the person's voice … 0.5 cannot tell … 1 surely somebody else's; nil: their voice is not known yet
        var far = 0.0               // by how many decibels it is quieter than the person usually is: further away, or turned away
        var from = 0.0, to = 0.0    // when it was said
        var drawn = false           // the last word was drawn out, as by someone who is thinking
        var mark = 0                // for `learn`
    }

    // MARK: what it decides

    /// The words for Claude9 so far. Empty: it was called, and nothing was asked for yet.
    var show: (String) -> Void = { _ in }
    /// They go again: sent, dropped, or not meant for Claude9 after all.
    var clear: () -> Void = {}
    /// They stay in the field as if they had been typed: only Return sends them now.
    var keep: () -> Void = {}
    var send: (String, How) -> Void = { _, _ in }
    var stop: () -> Void = {}
    var hold: () -> Void = {}
    var goOn: () -> Void = {}
    /// Claude's hands keep still for as long as the person is talking to it. Nothing is shown of that.
    var still: (Bool) -> Void = { _ in }
    /// No more reading out.
    var hush: () -> Void = {}
    /// “Thanks”, “perfect”: there is nothing to do, but it was heard.
    var nod: () -> Void = {}
    var sign: (Sign) -> Void = { _ in }
    /// This voice was surely the person's.
    var learn: (_ mark: Int, _ anew: Bool) -> Void = { _, _ in }

    var scene: () -> Scene = { Scene() }
    /// Seconds of quiet after a sentence that is complete.
    var pause = 0.9
    /// Tests: why the last sentence was taken or not.
    private(set) var why = ""
    /// With `send`: all of it was said in the person's own voice, or while they held the keys down. Otherwise it is meant for
    /// Claude9, but whose words they are nobody can say. They allow nothing that has to be asked for.
    private(set) var certain = false

    private let now: () -> Double
    init(now: @escaping () -> Double) { self.now = now }

    // MARK: what it knows

    private(set) var on = false, muted = false, holding = false

    private(set) var draft = ""         // said to Claude9 and not sent yet
    private var open = false            // … and clearly not finished
    private var draftNamed = false      // … and said with the name
    private var draftSure = false       // … and surely by the person
    private var draftAt = -1e9          // when its last word ended
    private var due: Double?            // when it goes out by itself
    private var change = false          // it corrects what Claude is doing
    private var hidden = false          // it is kept, but not on show: people are talking, or it was left standing for long
    private var back = false            // it is complete, but “wait” has kept it back

    private var live = ""               // what is being said just now
    private var liveFrom = -1e9, liveAt = -1e9, liveOther: Double?      // since when, when it last changed, and in whose voice
    private var showing = false         // … and it is on show, because it is for Claude9
    private var used: [String] = []     // its first words, which have been acted on already
    private var void = false            // … and so is the rest of it: they have taken it back while it was being said
    private var voidAt = -1e9, reached: [String] = []
    private var early: [String]?        // what was being said when the keys went down
    private var cueAt: Double?          // a word like “stop” was heard; it counts at this moment, unless more follows
    private var voiceOn = false, voiceAt = -1e9
    private var stilled = false

    /// When the two last had to do with each other: from when, and until when it takes to read an answer.
    private var exchanges: [(from: Double, until: Double)] = []
    private var sentAt = -1e9, sentText = ""
    private var typing = -1e9
    private var called = -1e9           // its name was said, and nothing else yet
    private var crowd = -1e9            // when people were last talking with each other
    private var others = -1e9           // when somebody else last stopped speaking
    private var strange = -1e9          // when its name was last said in a strange voice
    private var waited = -1e9           // when somebody last said “wait”
    private var letGo = -1e9            // when the keys were last let go
    private var asked = "", askedAt = -1e9, patience = 150.0        // what Claude has asked, since when, and for how long that counts
    private var aside: (text: String, score: Double, at: Double, mark: Int)?        // not taken; it may still turn out to be for Claude9
    private var asideAt = -1e9
    private var told = Sign.off

    /// Whether it hears anything at all.
    var hears: Bool { on && !muted || holding }
    /// Somebody is speaking, whoever it is for.
    var speaking: Bool { !live.isEmpty }
    /// Half a sentence is on show, and nothing is being said: it waits for the rest.
    var waitsForMore: Bool { open && !back && !draft.isEmpty && !hidden && !showing }
    /// “Wait” has kept back what was about to go out.
    var keepsBack: Bool { back && !draft.isEmpty && !hidden }
    /// What is there is no more than half a sentence.
    private var half: Bool { !draft.isEmpty && (open && !back || (holding || back) && Turns.end(draft) == .open) }
    private func noDraft() { draft = ""; open = false; due = nil; change = false; hidden = false; back = false }
    /// There is something it could forget.
    var busy: Bool { speaking || !draft.isEmpty || called > -1e8 }

    private func met(for reading: Double = 0) { exchanges.append((now(), now() + reading)); if exchanges.count > 4 { exchanges.removeFirst() } }
    /// How long before `t` that was. What somebody was saying already when it happened has nothing to do with it.
    private func since(_ t: Double) -> Double { exchanges.filter { $0.from <= t + 0.2 }.map { t - $0.until }.min() ?? 1e9 }

    // MARK: switched on and off

    /// `justNow`: the person has done it this moment, so what they say next is for Claude9.
    func turn(on o: Bool, justNow: Bool = false) {
        guard o != on || muted else { return }
        on = o; muted = false
        if !o { forget() } else if justNow { met() }
        tell()
    }
    func mute(_ m: Bool) {
        guard on, m != muted else { return }
        muted = m
        if m { forget() } else { met() }
        tell()
    }
    /// The keys go down. Whether they are held shows a moment later, but what is said counts from here.
    func reach() { early = showing ? [] : Talk.plain(live); reached = used }
    /// The keys are held down: everything that is said is for Claude9, until they are let go.
    /// (What was being said to somebody else before that is not. What was on show already is.)
    func press() {
        // (Unless it has been listening all along, this is a new recording: nothing of the last one is in it.)
        if !on || muted { used = []; live = ""; showing = false; early = nil; void = false }
        holding = true; cueAt = nil
        if void { void = false; used = reached }
        if !showing { used += early ?? Talk.plain(live); live = "" }
        early = nil
        if hidden { hidden = false; if !showing { show(draft) } }
        tell()
    }
    /// They were let go, and the last words are here.
    func release() {
        guard holding else { return }
        // The last words have not come through for good: then what was on show counts.
        // (They still do, when it goes on listening: they are not to be taken twice.)
        if showing, !live.isEmpty { let r = name(live, scene())?.rest ?? live; if !r.isEmpty { used += Talk.plain(live); _ = accept(r, Part(text: r, from: liveFrom, to: liveAt), nil, scene()) } }
        if !on || muted { used = []; void = false }
        // Only its name so far: the rest is still to come, or nothing is.
        if draft.isEmpty, showing || called > -1e8 { if on, !muted { called = now() } else { called = -1e9; clear() } }
        holding = false; live = ""; showing = false; cueAt = nil; letGo = now()
        // (Half a sentence waits for its other half. What was typed before it goes along.)
        if !draft.isEmpty { if back || scene().typed.isEmpty && Turns.end(draft) == .open { open = true; due = nil; draftAt = letGo } else { flush() } }
        settle()
        tell()
    }
    /// The person takes back what they are saying. What is still on its way of it does not come back either: until they pause
    /// for a moment, nothing counts. (Unless they hold the keys down.)
    func drop() {
        let more = !live.isEmpty || void, u = used
        forget()
        if more { void = true; voidAt = now(); used = u }
    }
    /// Everything that was said is dropped.
    func forget() {
        let any = !draft.isEmpty && !hidden || showing || now() - called < 12
        noDraft(); void = false
        live = ""; showing = false; used = []; cueAt = nil; aside = nil; asideAt = -1e9; called = -1e9; voiceOn = false
        settle()
        if any { clear() }
    }

    // MARK: what happens besides

    /// The person writes in the field, or clicks into it: from now on it is theirs, and only Return sends it.
    func typed() {
        typing = now()
        // (Also when only its name was said, or “um”: the field was open for what comes next, and that is typed now.)
        guard !draft.isEmpty && !hidden || showing || now() - called < 12 else { return }
        noDraft(); showing = false; called = -1e9
        used += Talk.plain(live); live = ""
        keep()
        settle()
        tell()
    }
    /// They have sent something with Return.
    func sent() {
        if !hidden { noDraft() }
        showing = false; used += Talk.plain(live); live = ""; met(); sentAt = now(); sentText = ""; asked = ""; called = -1e9
        settle()
        tell()
    }
    /// Claude has answered. Whoever reads needs a moment before they say something about it.
    func answered(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines), read = min(20, Double(t.split(whereSeparator: \.isWhitespace).count) / 3.5)
        met(for: read)
        // (“Shall I send it? The draft is ready in Mail.” is a question as well, but not for as long.)
        let q = Talk.question(in: t)
        asked = q?.text ?? ""; askedAt = now() + min(read, 8); patience = q?.last ?? true ? 150 : 60
        tell()
    }
    /// A line of its own has come out of the notch. A yes or a no fits that, for as long as it stands there; other words do not.
    /// (What was said before anybody can have read it is for somebody else.) `forGood`: an “okay” in passing is not enough for it.
    func offered(for secs: Double, forGood: Bool = false) {
        if !asking || offers { asked = forGood ? Talk.lasting : Talk.offer; askedAt = now() + 0.5; patience = secs + 15 }
    }
    /// It has gone again. `left`: nobody has answered it, and a word that comes just then still counts.
    func withdrawn(left: Bool) { if offers { if left { patience = min(patience, now() - askedAt + 1.5) } else { asked = "" } } }
    private static let offer = "Shall I do it?", lasting = "Shall I do it from now on?"
    private var offers: Bool { asked == Talk.offer || asked == Talk.lasting }
    /// How it is with Claude has changed: at work, held, done.
    func changed() { tell() }

    // MARK: what is heard

    /// Somebody begins or stops making a sound that could be speech. Nothing is sent while they are still at it.
    func voice(_ v: Bool) {
        guard v != voiceOn else { return }
        voiceOn = v; voiceAt = now()
        guard !v else { return }
        // A word that has just ended takes a moment to come through.
        if live.isEmpty, let d = due { due = max(d, now() + 0.6) }
        if let c = cueAt { cueAt = min(c, now() + 0.05) }
    }

    /// The words so far, a few times a second while somebody speaks.
    func hear(_ text: String, other: Double? = nil) {
        guard hears else { return }
        let s = scene()
        guard !s.stopped else { return }
        if void {
            if now() - voidAt < 4 { voidAt = now(); used = Talk.plain(text); return }
            void = false; used = []         // (that was another recording)
        }
        let t = Talk.mended(Talk.after(used, s.aloud.isEmpty ? text : Talk.own(text, besides: s.aloud)))
        guard t != live else { return }
        if live.isEmpty { liveFrom = voiceOn ? min(voiceAt, now()) : now() - 0.4 }
        live = t; liveAt = now(); liveOther = other; cueAt = nil
        guard !t.isEmpty else { return }
        defer { settle(); tell() }
        let n = name(t, s), rest = n?.rest ?? t, p = Part(text: t, other: other, from: liveFrom, to: now()), cue = Talk.cue(rest)
        if steers(cue, rest, p, n, s) {
            // Claude's hands stop at the first word. What was meant shows a moment later: “wait for the page to load” is something else.
            if case .correction = cue {} else { cueAt = now() + (voiceOn ? 0.6 : 0.15) }
            quiet()
        }
        if !holding, n == nil {
            // On show only when it is clear, and not while people are talking with each other: what is taken back again was seen.
            let count = Talk.plain(rest).count, w = weigh(rest, p, n, s)
            let clear = showing ? w >= 0.5 : w >= 0.8 && now() - crowd > 15 && !Turns.mayCall(rest, labels: s.labels) && (count > 2 || count == 2 && since(liveFrom) < 8)
            guard clear else {
                if showing { showing = false; unshow() }
                if s.aloud.isEmpty, count > 3 { asideAt = now() }
                return
            }
        } else if !holding, let n, !n.sure, weigh(rest, p, n, s) < 0.8 { return }
        showing = true
        if !s.aloud.isEmpty { hush() }
        if !rest.isEmpty { quiet() }
        if !draft.isEmpty, holding || s.typed.isEmpty && !again(rest) { hidden = false; show(Turns.join(draft, rest)) } else { show(rest) }
    }

    /// Somebody has stopped speaking for a moment, and these were the words.
    func heard(_ parts: [Part]) {
        let was = showing, before = used
        defer { settle(); tell() }
        guard hears else { return }
        let s = scene()
        guard !s.stopped else { return }
        live = ""; cueAt = nil; showing = false; used = []
        if void { void = false; if was { unshow() }; return }
        var parts = parts
        let several = Set(parts.map(\.who)).count > 1
        // When nobody's voice is known yet, the one that says the name is the person's; without a name, the first one.
        var mine: Int?
        if several, !parts.contains(where: { $0.other != nil }) { mine = (parts.first { name($0.text, s) != nil } ?? parts.first)?.who }
        // (While the keys are held, whatever is said counts. But when the person speaks, what others say in between does not.)
        let me = holding && several && parts.contains { $0.other ?? 1 <= 0.45 }
        if several { for i in parts.indices { parts[i].text = Talk.after(mixed: before, parts[i].text) } } else if let f = parts.first { parts[0].text = Talk.after(before, f.text) }
        if !s.aloud.isEmpty { for i in parts.indices { parts[i].text = Talk.own(parts[i].text, besides: s.aloud) } }
        for i in parts.indices { parts[i].text = Talk.mended(parts[i].text) }
        parts.removeAll { Talk.plain($0.text).isEmpty }
        var taken = false
        for p in parts {
            if let mine, p.who != mine { crowd = max(crowd, p.to); others = max(others, p.to); asideAt = now(); continue }
            if me, p.other ?? 0 >= 0.8 { others = max(others, p.to); continue }
            if one(p, s) { taken = true }
        }
        if was, !taken { unshow() }
    }
    /// What was on show was not for Claude9 after all.
    private func unshow() { if draft.isEmpty || hidden { clear() } else { show(draft) } }

    /// One stretch of words in one voice. True when it was for Claude9.
    private func one(_ p: Part, _ s: Scene) -> Bool {
        let n = name(p.text, s), rest = n?.rest ?? p.text, cue = Talk.cue(rest), theirs = p.other ?? 0 >= 0.8 && n == nil && !holding
        if steers(cue, rest, p, n, s) {
            if !s.aloud.isEmpty { hush() }
            if act(cue, rest, p.to, s) { why = "steers"; learned(p, n); return true }
        }
        if !theirs {
            // Nothing is there to be stopped, held or cheered on: then it was said for nothing, or to somebody else.
            switch cue {
            // (With the name or the keys it is said to Claude9 all the same: “Claude, never mind”. Only a “wait” by itself is
            // no more than a moment to think.)
            case .wait where Talk.plain(rest).first != "pause" || !holding && n?.sure != true: why = "nothing to steer"; if n?.sure == true { met() }; return false
            case .stop where !holding && n?.sure != true, .scrap where !holding && n?.sure != true: why = "nothing to steer"; return false
            case .goOn where s.working && !s.held: why = "it is going on"; return false
            // (Half a sentence cannot be carried out, and “go on” is not the rest of it.)
            case .goOn where half && !s.held: why = "half a sentence"; return false
            default: break
            }
            if Turns.nods(rest), !asking(p, named: n != nil) || asked == Talk.lasting && !Talk.plain(rest).contains("yes"), !holding, !(s.turn && Talk.isOver(rest)) {
                why = "a nod"
                if n != nil || since(p.from) < 12 && now() - crowd > 15 { nod() }
                return false
            }
            if rest.isEmpty || Turns.thinking(rest) {
                // Thinking out loud ends nothing and says nothing. With the name it is an opening: what is wanted comes next.
                if let d = due { due = max(d, p.to + longer) }
                guard n != nil || holding else { why = "thinking"; return !draft.isEmpty }
                guard n == nil || welcome(p) else { return refuse(rest, 0, p, s) }
                if let a = aside, now() - a.at < 8, a.score >= 0.35, rest.isEmpty {
                    learned(p, n)
                    return accept(a.text, Part(text: a.text, from: a.at, to: a.at, mark: a.mark), n, s)         // “… Claude, I meant you”
                }
                called = now(); met()
                if draft.isEmpty { show("") } else if hidden { hidden = false; show(draft) }
                learned(p, n)
                return true
            }
        }
        // “When does the film start?” – “At eight, I think.” Somebody has answered: then people are talking with each other.
        if !holding, n == nil, !draft.isEmpty, s.typed.isEmpty, cue == .none, Talk.replies(rest, to: draft) {
            why = "an answer to what was asked"
            crowd = now(); others = max(others, p.to); asideAt = now(); aside = nil
            if !draftNamed { noDraft(); clear() }
            return false
        }
        let w = weigh(rest, p, n, s)
        guard w >= 0.75 else { return refuse(rest, w, p, s) }
        if !s.aloud.isEmpty { hush() }
        learned(p, n)
        // “Could you open the … settings please, Claude”: the name at the end is for what was said before it as well.
        if let a = aside, n?.sure == true, p.from - a.at < 5, Talk.names.contains(Talk.plain(p.text).last ?? ""), Turns.end(a.text) != .finished, Turns.goesOn(rest, after: a.text) {
            return accept(Turns.join(a.text, rest), p, n, s)
        }
        // “No, I meant the blue one” while Claude is at it: the task goes on, on another course.
        if case .correction(let r) = cue, s.working || s.held { change = true; quiet(); return accept(rest, p, n, s, judged: r) }
        return accept(rest, p, n, s)
    }

    // MARK: for Claude9

    /// The pause after words that may not be all.
    private var longer: Double { pause + 1 }

    private func accept(_ t: String, _ p: Part, _ n: Turns.Named?, _ s: Scene, judged: String? = nil) -> Bool {
        called = -1e9; aside = nil; asideAt = -1e9
        met()
        // Called by name: the person has turned to Claude9, and what people said to each other before that is over.
        if n?.sure == true { others = -1e9; crowd = min(crowd, now() - 16) }
        if !s.typed.isEmpty, !holding { show(t); draft = t; hidden = false; handOver(); return true }
        if !draft.isEmpty, !joins(t, n) { if open || again(t) { draft = "" } else { flush() } }       // left standing: replaced. Complete: it goes first
        draftNamed = n?.sure == true || holding || !draft.isEmpty && draftNamed
        draftSure = (holding && p.other ?? 0 < 0.8 || p.other ?? 1 <= 0.45) && (draft.isEmpty || draftSure)       // (while they hold the keys, somebody else can speak)
        draft = draft.isEmpty ? t : Turns.join(draft, t)
        draftAt = p.to; hidden = false
        show(draft)
        back = false
        guard !holding else { due = nil; return true }
        open = false
        switch judged.map({ $0.isEmpty ? .open : Turns.end($0) }) ?? Turns.end(draft) {
        case .open:
            open = true; due = nil
            // “Make it bold, no, wait”: that goes for what Claude is doing as well.
            if s.working, !s.held, Turns.thinksAgain(draft) == true { waited = now(); hold() }
        case .unsure where fits(t, p) < 0.5: due = p.to + longer
        case .finished where !asking(p) && (p.drawn || Turns.dictates(draft)): due = p.to + longer
        default: due = p.to + pause
        }
        return true
    }
    /// The same said once more from the beginning: “write to Lena that the … write to Lena that the party is on Sunday”.
    private func again(_ t: String) -> Bool {
        let a = Talk.plain(t), b = Talk.plain(draft)
        guard b.count > 2, !a.isEmpty else { return false }
        // (“Turn off the wifi … turn off the bluetooth” are two things, and the first was complete.)
        if !half { return a.starts(with: b) }
        return a.count < 3 ? b.starts(with: a) && b.count > a.count : b.prefix(3) == a.prefix(3)
    }
    /// Whether these words go on with what is there already.
    private func joins(_ t: String, _ n: Turns.Named?) -> Bool {
        // (What was left standing long before these keys went down is only gone on with when it fits.)
        if holding { return half && again(t) ? false : draftAt > letGo || !open || now() - draftAt < 10 || Turns.goesOn(t, after: draft) }
        if again(t) { return false }
        if open { return now() - draftAt < 180 && Turns.goesOn(t, after: draft) }
        return n == nil || Turns.goesOn(t, after: draft)
    }
    /// The words are the field's now.
    private func handOver() { noDraft(); keep() }

    private func flush() {
        let t = draft, s = scene(), c = change
        noDraft(); called = -1e9
        guard !t.isEmpty else { return }
        met(); sentAt = now(); sentText = t; asked = ""; certain = draftSure
        send(t, s.working || s.held ? (c ? .change : .more) : .new)
        clear()
    }

    // MARK: not for Claude9

    private func refuse(_ t: String, _ w: Double, _ p: Part, _ s: Scene) -> Bool {
        asideAt = now()
        let theirs = p.other ?? 0 >= 0.8 || p.other ?? 0 > 0.52 && p.to - p.from >= 1.2 && trust >= 0.6, talks = theirs || Turns.calls(t, labels: s.labels) || Turns.towards(t, labels: s.labels) < -0.3
        // Whoever it was: the next words within a moment belong to the same talk.
        if talks || p.from - others < 3 { crowd = now(); others = max(others, p.to) }
        aside = theirs || talks ? nil : (t, w, p.to, p.mark)
        // Half a sentence is not left standing there for others to read.
        if talks, !draft.isEmpty, open, !hidden { hidden = true; clear() }
        return false
    }

    // MARK: stop, wait, go on

    /// Whether this steers something, said by somebody who may.
    private func steers(_ c: Turns.Cue, _ rest: String, _ p: Part, _ n: Turns.Named?, _ s: Scene) -> Bool {
        if c == .none { return false }
        guard s.working || s.held || !draft.isEmpty || !s.aloud.isEmpty else { return false }
        // “Be quiet” is meant for the voice that reads out, or for the children. The work goes on.
        if s.aloud.isEmpty, Talk.quiets.contains(Talk.core(rest)) { return false }
        if n != nil || holding { return true }
        if p.other ?? 0 >= 0.8 || Turns.calls(p.text, labels: s.labels) { return false }
        // The end of what was being said when the keys were let go: “… and then stop” is not about Claude.
        if p.from < letGo, p.other ?? 1 > 0.45 { return false }
        // “Wait a second, I’m nearly done”, right after somebody has asked something.
        if p.from - others < 3, c == .wait || c == .goOn, Talk.plain(rest).count > 2 { return false }
        // To the other end of a call one says all of these. Only a plain “stop” counts there; for the rest there are the name
        // and the keys. And “never mind”, just after somebody else has spoken, is an answer to them.
        if s.call, c != .stop || !Set(Talk.plain(rest)).isSubset(of: ["stop", "please", "now", "no"]) { return false }
        if c == .scrap, draft.isEmpty, p.from - max(crowd, others) < 6 { return false }
        // What stands still goes on only for the person: in their voice, with the name, or with the keys. (When somebody has
        // just said “wait”, a voice of which that cannot be told may say this as well, unless others can be heard.)
        if c == .goOn { return p.other ?? 0.5 <= 0.45 || p.other ?? 0.5 <= 0.6 && now() - waited < 120 && !s.call && !s.sound && p.from - crowd > 8 }
        // Among other people, or in a call, the voice has to be the person's for certain. (A “stop” too many does no harm.)
        if !s.call, c == .stop, s.working { return p.other ?? 0.5 <= 0.6 }
        return !(s.call || p.from - crowd < 6) || p.other ?? 1 <= 0.45
    }
    /// False: here it is an ordinary sentence.
    private func act(_ c: Turns.Cue, _ rest: String, _ ended: Double, _ s: Scene) -> Bool {
        let busy = s.working || s.held
        switch c {
        case .none: return false
        case .stop, .scrap:
            // “Scratch that” is about the sentence first; “stop” about what Claude is doing. What has not gone out yet does not
            // go out after either of them.
            if !Talk.quiets.contains(Talk.core(rest)) {
                if busy, c == .stop || draft.isEmpty { stop() }
                noDraft()
            }
            met(); aside = nil
            unshow()
        case .wait:
            if busy { waited = now(); hold() }
            // What was about to go out waits with it.
            if !draft.isEmpty { open = true; due = nil; back = true }
            met()
            unshow()
        case .goOn:
            guard s.held || !draft.isEmpty && !hidden && !half else { return false }
            if s.held { goOn() }
            // “No, that’s wrong … ah, go on.”
            if change, half { noDraft() } else if !draft.isEmpty, !hidden, !half { flush() }
            met()
            if draft.isEmpty { clear() }
        case .correction(let r):
            // Something is wrong, and what is right comes next: until then nothing more is done.
            guard busy, r.isEmpty, draft.isEmpty || hidden else { return false }
            waited = now(); hold()
            noDraft(); change = true; draft = rest; open = true; draftAt = ended; met()
            show(draft)
        }
        return true
    }
    /// Claude keeps still while it is being talked to.
    private func quiet() {
        let s = scene()
        guard s.working, !s.held, !stilled else { return }
        stilled = true; still(true)
    }
    /// … and goes on, unless there is still something to come.
    private func settle() {
        guard stilled, !showing, cueAt == nil, draft.isEmpty || hidden || open && now() - draftAt > 2.5 else { return }
        stilled = false; still(false)
    }

    // MARK: who is meant

    /// An answer, and not the rest of the question.
    static func replies(_ t: String, to question: String) -> Bool {
        let a = plain(t)
        var q = plain(question)[...]
        while let f = q.first, ["and", "so", "okay", "but", "hey", "then", "oh", "well"].contains(f) { q = q.dropFirst() }
        guard let f = q.first, let b = a.first, q.count > 1, a.count < 12 else { return false }
        let l = " " + a.joined(separator: " ") + " ", asks = ["who", "what", "when", "where", "why", "how", "which", "whose"].contains(f)
        let either = ["is", "are", "am", "was", "were", "do", "does", "did", "can", "could", "will", "would", "has", "have", "had", "should", "shall", "isn't", "aren't", "don't", "didn't", "can't", "won't"].contains(f)
        guard asks || either else { return false }
        if [" i think ", " i guess ", " i don't know ", " no idea ", " not sure ", " i suppose ", " i believe ", " i have no "].contains(where: { l.contains($0) }) { return true }
        if either { return ["yes", "no", "yeah", "yep", "nope", "sure", "nah", "maybe", "probably", "absolutely", "definitely", "certainly"].contains(b) || l.hasPrefix(" of course ") }
        guard Turns.answers(t, to: question) >= 0.7 else { return false }
        func number(_ x: String) -> Bool { x.first?.isNumber == true || ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "twenty", "thirty", "forty", "fifty", "noon", "midnight", "half", "quarter"].contains(x) }
        let clock = a.count < 6 && a.contains(where: number) && !["for", "to", "with", "from"].contains(b)
        switch f {
        case "when": return clock
        case "what" where q.dropFirst().first == "time": return clock
        case "where": return ["over", "there", "here", "upstairs", "downstairs", "outside", "inside"].contains(b) || a.count > 2 && ["in", "on", "at", "under", "behind", "next"].contains(b) && a.dropFirst().prefix(2).contains(where: { ["the", "my", "your", "our", "his", "her"].contains($0) })
        case "how": return a.count < 6 && (number(b) || a.count > 1 && ["about", "around", "maybe", "only", "just", "roughly", "almost"].contains(b) && number(a[1]))
        default: return false
        }
    }

    private static let names: Set<String> = ["claude", "claud", "claude's", "clawed", "klaude", "claude9"]

    /// Called by name: at the beginning, at the end, or where the person turns from somebody else to Claude9.
    private func name(_ t: String, _ s: Scene) -> Turns.Named? {
        if let n = Turns.named(t) { return n }
        let w = t.split(whereSeparator: \.isWhitespace)
        guard w.count > 2, let i = w.lastIndex(where: { Talk.names.contains($0.lowercased().trimmingCharacters(in: .punctuationCharacters)) }), i > 0,
              let n = Turns.named(w[i...].joined(separator: " ")), n.sure, !n.rest.isEmpty, Turns.towards(n.rest, labels: s.labels) > 0.3 else { return nil }
        return n
    }

    /// A strange voice that says the name is asked twice: it can be the person with a cold.
    private func welcome(_ p: Part) -> Bool {
        guard !holding, p.other ?? 0 >= 0.8 else { return true }
        let again = p.from - strange < 20 && p.from - strange > 0.8
        strange = p.to
        return again
    }
    private func learned(_ p: Part, _ n: Turns.Named?) {
        let anew = p.other ?? 0 >= 0.8
        if n?.sure == true, let o = p.other { known = anew ? [] : known.suffix(7) + [o] }
        // (Learned from what is surely the person’s: with the name, or with the keys held down. An answer to a question can come from anybody.)
        guard p.mark != 0, n?.sure == true || holding && p.other ?? 0 <= 0.6 || fits(p.text, p) > 0.7 && p.other ?? 1 <= 0.45 else { return }
        learn(p.mark, anew)
    }

    /// Claude9 has asked something, and waits for the answer.
    private var asking: Bool { !asked.isEmpty && now() - askedAt < patience }
    /// A line of its own is answered by what is said while it stands there, however long it takes to come through. With his
    /// name also when it has folded away.
    private func asking(_ p: Part, named: Bool = false) -> Bool { offers ? p.from >= askedAt && p.from < askedAt + (named ? 110 : patience) : asking }
    private func fits(_ t: String, _ p: Part) -> Double { asking(p) ? Turns.answers(t, to: asked) : 0 }

    /// How sure it is that this is meant for Claude9, from 0 to 1. Every sign by itself is wrong too often; together they
    /// are not. (The numbers are weights of evidence: 1.1 in all is three to one.)
    /// How far the voice check can be relied on in this room and with this person: whether it knows them when they say the name.
    private var trust: Double { known.isEmpty ? 0.8 : Double(known.filter { $0 <= 0.52 }.count) / Double(known.count) }
    private var known: [Double] = []

    private func weigh(_ t: String, _ p: Part, _ n: Turns.Named?, _ s: Scene) -> Double {
        if holding { return 1 }
        func fade(_ x: Double, _ a: Double, _ b: Double, _ y: Double, _ z: Double) -> Double { x <= a ? y : x >= b ? z : y + (z - y) * (x - a) / (b - a) }
        var words = t.isEmpty ? 0 : Turns.towards(t, labels: s.labels) * 3.2
        let ago = since(p.from), other = p.other ?? 0
        // “Stop listening”, and “done” when Claude waits for it: nobody has to have talked to it just before.
        let itself = Talk.aboutItself(t)
        if itself || s.turn && Talk.isOver(t) { words = 4.5 }
        var l: [(String, Double)] = []
        if let n {
            if other >= 0.8, p.from - strange > 20 || p.from - strange < 0.8 { why = "the name in a strange voice"; return 0 }
            l.append(("name", n.sure ? 3.5 : 0.2))
            l.append(("words", n.sure ? words / 3 : words))
            if !n.sure { l.append(("lately", ago < 30 ? 1 : 0)) }
            if offers, asking(p, named: true) { l.append(("answer", Turns.answers(t, to: asked) * 3)) }
        } else {
            if other >= 0.8 { why = "another voice"; return 0 }
            if s.call, !itself || p.other ?? 1 > 0.45 { why = "a call"; return 0 }
            if Turns.calls(p.text, labels: s.labels) { why = "somebody else’s name"; return 0 }
            let people = fade(p.from - crowd, 8, 25, 1, 0), back = Turns.leansBack(t), fit = fits(t, p)
            var lately = ago <= 8 ? 1.6 : ago <= 30 ? fade(ago, 8, 30, 1.6, -0.4) : fade(ago, 30, 120, -0.4, -2.4)
            if s.working { lately = max(lately, 0.9) }
            if s.held { lately = max(lately, 1.2) }
            // What goes on with a sentence, or leans on the last one, need not sound like a request.
            let mine = s.typed.isEmpty ? draft : s.typed, on = !mine.isEmpty && (Turns.goesOn(t, after: mine) || !draft.isEmpty && p.from - draftAt < longer + 0.3 && Turns.dictates(draft))
            if words < 0, on || back && ago < 12 { words *= 0.3 }
            // They have just been writing to Claude9, and these words finish the sentence.
            if on, !s.typed.isEmpty, p.from - typing < 20 { lately = max(lately, 0.6) }
            l.append(("lately", lately))
            l.append(("words", words))
            if p.from - called < 12 { l.append(("just called", 2.5)) }
            // Their own voice, and nobody else has been heard for a while. Or a voice that nobody knows yet.
            if let o = p.other { l.append(("voice", o <= 0.3 ? (p.from - crowd > 120 ? 0.8 : 0.3) : o <= 0.52 ? 0 : -trust * (p.to - p.from >= 1.2 ? 2.2 + (o - 0.5) * 4 : 0.9 + (o - 0.5) * 3))) } else { l.append(("unknown voice", -0.8)) }      // (too short to tell, or nobody is known yet)
            if p.far > 6 { l.append(("from far away", max(-2, -0.25 * (p.far - 6)))) }
            l.append(("people", -1.8 * people))
            if s.sound { l.append(("the Mac plays something", -0.8)) }
            // Whoever has just been spoken to answers.
            if p.from - others < 3 { l.append(("answers somebody", (back ? -2.6 : -2) * (fit > 0.8 ? 0.3 : 1))) }
            if asking(p) { l.append(("answer", fit * 3 * fade(p.from - askedAt, 60, 150, 1, 0.4))) }
            if s.working, Turns.asksHow(t) { l.append(("about the work", 1.8)) }
            if !s.typed.isEmpty { l.append(("goes on", on ? (p.from - typing < 20 ? 3.4 : 1.5) : -1)) }
            else if !draft.isEmpty {
                l.append(("goes on", (on ? 2.2 : due != nil ? 0.8 : 0.2) * fade(p.from - draftAt, 30, 180, 1, 0)))
                if on, open, Talk.completes(draft, t) { l.append(("the very word that was missing", 2 * fade(p.from - draftAt, 20, 60, 1, 0))) }
            }
            else if back, ago < 10, p.from - others > 3 { l.append(("leans back", 1)) }
            if p.from - sentAt < 4, !sentText.isEmpty {
                var more = Turns.dictates(sentText) || Turns.goesOn(t, after: sentText)
                if case .correction = Turns.cue(t) { more = true }
                if more { l.append(("just sent", 1.5)) }
            }
        }
        let sum = l.reduce(0) { $0 + $1.1 }
        why = l.map { "\($0.0) \(String(format: "%+.1f", $0.1))" }.joined(separator: ", ") + String(format: " = %.2f", 1 / (1 + exp(-sum)))
        return 1 / (1 + exp(-sum))
    }

    // MARK: time

    /// Nothing goes out while the person is still speaking: it may be the rest of it. (A room that is never quiet does
    /// not hold it back for long.)
    private func free(_ d: Double) -> Double {
        if showing { return max(d, liveAt + 4) }
        if !live.isEmpty { return max(d, min(liveFrom + 1.6, d + 1.6)) }
        return voiceOn ? max(d, min(voiceAt + 1.2, d + 1.2)) : d
    }
    /// When something is due next, whatever happens until then.
    var wake: Double? {
        var l: [Double] = []
        if let c = cueAt { l.append(c) }
        if let d = due { l.append(free(d)) }
        if asideAt > now() - 8 { l.append(asideAt + 8) }
        if called > now() - 12 { l.append(called + 12) }
        if open, !holding, !draft.isEmpty { l.append(draftAt + (hidden ? 180 : 45)); if stilled, !showing, cueAt == nil { l.append(draftAt + 2.55) } }
        return l.min().map { max($0, now() + 0.005) }
    }

    func tick() {
        let t = now()
        defer { settle(); tell() }
        if let c = cueAt, t >= c {
            cueAt = nil
            let s = scene(), n = name(live, s), rest = n?.rest ?? live, cue = Talk.cue(rest)
            if steers(cue, rest, Part(text: live, other: liveOther, from: liveFrom, to: t), n, s) {
                if !s.aloud.isEmpty { hush() }
                if act(cue, rest, t, s) { used += Talk.plain(live); live = ""; showing = false; why = "steers at once" }
            }
        }
        if let d = due, t >= free(d) { flush() }
        if called > -1e8, t - called >= 12 { called = -1e9; if draft.isEmpty, !showing { clear() } }
        if let a = aside, t - a.at >= 8 { aside = nil }
        guard !holding else { return }
        // Left standing in the middle of a sentence: the words are kept for a while, but not in the way.
        // (What was kept back stays in sight for as long as Claude is held.)
        if open, !hidden, !draft.isEmpty, t - draftAt >= 45 { if back, scene().held { draftAt = t } else { hidden = true; clear() } }
        if hidden, t - draftAt >= 180 { noDraft() }
    }

    var signNow: Sign {
        let s = scene(), t = now()
        if s.stopped { return .off }
        if !hears { return muted ? .muted : s.working ? .working : .off }
        if showing || holding || t - called < 12 && draft.isEmpty { return .listening }
        if s.held { return .waiting }
        if s.working { return .working }
        if t - asideAt < 8 || open && !draft.isEmpty && !hidden { return .waiting }
        return .listening
    }
    private func tell() { let s = signNow; if s != told { told = s; sign(s) } }

    // MARK: words

    /// “Open the” sounds just like “opened the”, and the recogniser often writes the second. Where a request begins, it is one.
    static func mended(_ t: String) -> String {
        var t = t
        // “write to Lena that duh”: this is how a “the” looks at which somebody has stopped.
        if let r = t.range(of: #"\b(duh|dah|da|tha)[.,]?$"#, options: [.regularExpression, .caseInsensitive]), plain(t).count > 2 { t.replaceSubrange(r, with: "the") }
        guard t.contains("ed th") || t.contains("ed, th") else { return t }
        var w = t.split(separator: " ", omittingEmptySubsequences: false).map(String.init), hit = false
        let p = w.map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) }
        guard !p.contains(where: { ["yesterday", "ago", "already", "earlier", "once", "when", "last"].contains($0) }) else { return t }        // told, not asked for
        let lead: Set<String> = ["", "hey", "hi", "hello", "ok", "okay", "so", "now", "please", "and", "then", "also", "just", "first", "next", "can", "could", "would", "will", "you", "um", "uh", "yes", "no", "wait", "actually", "nine"]
        for i in w.indices.dropLast() {
            guard let v = past[p[i]], ["the", "that", "this", "these", "those", "them"].contains(p[i + 1]) else { continue }
            let before = p[..<i]
            guard before.allSatisfy({ lead.contains($0) || names.contains($0) })
                    || ["then", "and"].contains(before.last ?? "") && Turns.towards(before.dropLast(before.dropLast().last == "and" ? 2 : 1).joined(separator: " "), labels: []) > 0.5 else { continue }
            let old = w[i], cut = old.trimmingCharacters(in: .punctuationCharacters)
            w[i] = old.replacingOccurrences(of: cut, with: cut.first?.isUppercase == true ? v.prefix(1).uppercased() + v.dropFirst() : v); hit = true
        }
        return hit ? w.joined(separator: " ") : t
    }
    private static let past: [String: String] = {
        var d: [String: String] = [:]
        for v in ["open", "play", "turn", "show", "start", "click", "check", "pick", "search", "scroll", "zoom", "call", "email", "answer", "finish", "explain", "fill", "follow", "mail", "clean", "sign", "launch", "return", "press", "enter"] { d[v + "ed"] = v }
        for v in ["close", "type", "save", "move", "rename", "change", "remove", "pause", "use", "continue", "share", "summarise", "summarize", "organise", "organize", "resize", "resume", "like", "place", "increase", "decrease", "minimise", "minimize", "make", "prepare", "schedule"] { d[v + "d"] = v }
        for (a, b) in [("stopped", "stop"), ("dragged", "drag"), ("dropped", "drop"), ("copied", "copy"), ("tried", "try"), ("tapped", "tap"), ("swapped", "swap"), ("zipped", "zip"), ("planned", "plan")] { d[a] = b }
        return d
    }()
    /// “write to Lena that the” … “party is on Sunday”: nothing else in the room would have begun like that.
    static func completes(_ draft: String, _ t: String) -> Bool {
        let d = plain(draft), w = plain(t)
        guard let l = d.last, let f = w.first, w.count > 1, ["the", "a", "an", "my", "your", "our", "his", "her", "their", "this", "these", "those", "every", "each", "another", "next"].contains(l) else { return false }
        let own: Set<String> = ["the", "a", "an", "my", "your", "our", "his", "her", "their", "this", "that", "these", "those", "i", "you", "he", "she", "it", "we", "they", "i'm", "you're", "it's", "he's", "she's", "we're", "they're", "i'll", "i've", "i'd", "that's", "there", "here", "there's",
            "what", "where", "when", "why", "who", "how", "which", "is", "are", "was", "were", "am", "be", "do", "does", "did", "don't", "didn't", "can", "can't", "could", "will", "won't", "would", "should", "shall", "may", "might", "must", "have", "has", "had", "let", "let's", "not",
            "yes", "yeah", "yep", "no", "nope", "ok", "okay", "sure", "right", "fine", "great", "nice", "good", "cool", "perfect", "lovely", "awesome", "thanks", "thank", "sorry", "please", "wow", "oh", "ah", "well", "alright", "really", "maybe", "perhaps", "coming", "wait", "stop", "come", "go", "hey", "hi", "hello",
            "in", "on", "at", "to", "from", "for", "with", "by", "of", "about", "after", "before", "and", "or", "but", "so", "because", "if", "then", "just", "almost", "nearly", "not", "always", "never"]
        return !own.contains(f)
    }
    static func plain(_ t: String) -> [String] {
        t.lowercased().split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: .punctuationCharacters) }.filter { !$0.isEmpty }
    }
    /// The last sentence of a text.
    static func last(_ t: String) -> String {
        let end = t.dropLast(), i = end.lastIndex { ".!?\n".contains($0) }
        return i.map { String(t[t.index(after: $0)...]).trimmingCharacters(in: .whitespaces) } ?? t
    }
    /// The last question in an answer, when it is not further up than its last three sentences. `last`: nothing comes after it.
    static func question(in t: String) -> (text: String, last: Bool)? {
        var l: [String] = [], one = "", over = false
        for c in t {
            if over, c.isWhitespace { l.append(one); one = ""; over = false; continue }
            one.append(c)
            if c == "\n" { l.append(one); one = "" } else { over = ".!?".contains(c) || over && "\"”’')*_".contains(c) }
        }
        l = (l + [one]).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.contains(where: \.isLetter) }
        guard let i = l.lastIndex(where: { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"”’')*_")).hasSuffix("?") }), i >= l.count - 3 else { return nil }
        return (l[i], i == l.count - 1)
    }

    /// What is left of `t` without its first words, which were there before. The recogniser may have thought better of some
    /// of them by now (“we will” has become “we’ll”), so the place where they end is looked for.
    static func after(_ before: [String], _ t: String) -> String {
        let n = before.count
        guard n > 0 else { return t }
        let w = t.split(whereSeparator: \.isWhitespace)
        var p: [String] = [], at: [Int] = []
        for (i, x) in w.enumerated() { if let y = plain(String(x)).first { p.append(y); at.append(i) } }
        func cut(_ k: Int) -> String { k < p.count ? w[at[k]...].joined(separator: " ") : "" }
        if p.starts(with: before) { return cut(n) }
        if n == 1 { return p.count < 2 ? "" : t }
        // How many words have to change to make the one out of the other.
        var row = Array(0...p.count)
        for i in 1...n {
            var last = row[0]; row[0] = i
            for j in p.indices { let x = min(row[j + 1] + 1, row[j] + 1, last + (before[i - 1] == p[j] ? 0 : 1)); last = row[j + 1]; row[j + 1] = x }
        }
        func worse(_ j: Int) -> (Int, Int, Int) { (row[j], j > 0 && p[j - 1] == before[n - 1] ? 0 : 1, abs(j - n)) }
        let k = (max(0, n - 3)...max(max(0, n - 3), min(p.count, n + 3))).filter { $0 <= p.count }.min { worse($0) < worse($1) } ?? p.count
        if row[k] <= max(1, (n + 1) / 3) { return cut(k) }
        return n > 3 ? cut(n) : t           // (a long stretch is as long as it was; two or three words may have been something else)
    }
    /// The same for one of several voices: `before` are the words of all of them.
    static func after(mixed before: [String], _ t: String) -> String {
        guard !before.isEmpty else { return t }
        let w = t.split(whereSeparator: \.isWhitespace)
        var p: [String] = [], at: [Int] = []
        for (i, x) in w.enumerated() { if let y = plain(String(x)).first { p.append(y); at.append(i) } }
        var n = 0, i = 0
        search: while n < p.count, i < before.count {
            if let j = before[i...].firstIndex(of: p[n]), j - i < 40 { n += 1; i = j + 1; continue }
            // A word that was written differently before: the two after it are the same again.
            for skip in 1...2 where n + skip + 1 < p.count {
                if let j = before.indices.dropLast().first(where: { $0 >= i && before[$0] == p[n + skip] && before[$0 + 1] == p[n + skip + 1] }) { n += skip + 2; i = j + 2; continue search }
            }
            break
        }
        return n < p.count ? w[at[n]...].joined(separator: " ") : ""
    }

    // MARK: what is said about the listening itself

    /// Orders to Claude9 about its own ears and voice, without the small words in between. (See Senses.own.)
    static let off: Set<String> = ["stop listening", "dont listen", "don't listen", "mic off", "microphone off", "turn off mic", "turn mic off", "turn off microphone", "turn microphone off",
                                   "switch off mic", "switch mic off", "switch off microphone", "switch microphone off", "stop listening to me",
                                   "push to talk", "only listen when i hold keys", "only listen while i hold keys", "listen only when i hold keys", "listen only while i hold keys"]
    static let mutes: Set<String> = ["mute mic", "mute microphone", "mute yourself", "stop listening for moment", "stop listening for now", "dont listen for moment", "don't listen for moment", "dont listen for now", "don't listen for now"]
    static let waitsLonger: Set<String> = ["wait longer", "wait longer when i pause", "dont cut me off", "don't cut me off", "stop cutting me off", "longer pause", "wait until i finish", "wait until im finished", "wait until i'm finished"]
    static let waitsLess: Set<String> = ["answer faster", "shorter pause", "dont wait so long", "don't wait so long", "wait less", "wait less when i pause", "react faster"]
    static let quiets: Set<String> = ["stop talking", "be quiet", "quiet", "shut up", "stop speaking", "silence", "stop reading", "stop reading out loud"]
    private static let small: Set<String> = ["please", "the", "my", "your", "a", "now", "ok", "okay", "hey", "claude", "claude9", "nine", "up"]
    static func core(_ t: String) -> String {
        let w = plain(t.replacingOccurrences(of: "’", with: "'"))
        return w.joined(separator: " ") == "shut up" ? "shut up" : w.filter { !small.contains($0) }.joined(separator: " ")
    }
    static func aboutItself(_ t: String) -> Bool { let c = core(t); return off.contains(c) || mutes.contains(c) || waitsLonger.contains(c) || waitsLess.contains(c) }
    /// What steers in these words. “Stop listening” does not: that is an order like any other.
    private static func cue(_ t: String) -> Turns.Cue { aboutItself(t) ? .none : Turns.cue(t) }

    /// “Done”, “I’ve paid, now send it to Anna”: said when Claude has handed over a step.
    static func isOver(_ t: String) -> Bool {
        let c = core(t)
        if overs.contains(c) { return true }
        return overs.contains { o in
            guard o.contains(" "), c.hasPrefix(o + " ") else { return false }
            return ["and", "so", "then", "you", "send", "carry", "go", "continue"].contains(String(c.dropFirst(o.count + 1).prefix { $0 != " " }))
        }
    }
    static let overs: Set<String> = ["done", "finished", "i'm done", "im done", "i am done", "all done", "it's done", "its done", "that's done", "thats done", "i'm finished", "im finished", "paid", "i paid", "i've paid", "i have paid",
        "it's paid", "payment done", "payment is done", "signed in", "i'm signed in", "logged in", "i'm logged in", "i'm in", "i did it", "did it", "i've done it", "ready", "i'm ready", "that's it",
        "you can continue", "you can go on", "you can carry on", "continue", "go on", "carry on", "go ahead", "keep going"]

    /// The microphone hears Claude9's own voice as well. What is left of `t` without the words that are being read out:
    /// the ones after them, or, when it is a short order, the ones before.
    static func own(_ t: String, besides aloud: String) -> String {
        let w = t.split(whereSeparator: \.isWhitespace).map(String.init), a = plain(t), b = plain(aloud)
        guard a.count == w.count, !b.isEmpty else { return t }
        var from: Int?, to = 0, i = 0
        while i < a.count {
            var best = 0
            for j in b.indices where b[j] == a[i] {
                var n = 1
                while i + n < a.count, j + n < b.count, a[i + n] == b[j + n] { n += 1 }
                best = max(best, n)
            }
            if best > 1 || best == 1 && (a.count == 1 || from != nil && i == to) { if from == nil { from = i }; to = i + best; i += best } else { i += 1 }
        }
        guard let from else { return t }
        let after = w[to...].joined(separator: " "), before = w[..<from].joined(separator: " ")
        return after.isEmpty && Turns.cue(before) != .none ? before : after
    }
}
