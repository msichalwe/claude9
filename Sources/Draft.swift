import Foundation

/// Follows a call while Claude is writing it, byte by byte, and knows up to where the card in it can be shown already:
/// after a finished field, after a finished element of a list, after a finished line of the rows, after a word of a text.
struct DraftScanner {
    /// The call itself is the card. Otherwise a card may stand among the steps of a `do` call.
    let whole: Bool
    init(whole: Bool) { self.whole = whole }

    private var depth = 0, inString = false, escaped = false, after = false, inSteps = false
    private var word: [UInt8] = [], value = false           // the string that is being read, and whether it is a value and not a name
    private var card: [UInt8] = [], open: [UInt8] = []      // the card from its brace on, and what is open in it, the outermost first
    private var field: [UInt8] = []                         // the card's own field that is being written
    private var cut = 0, close: [UInt8] = []
    /// Goes up with every place where more can be shown.
    private(set) var mark = 0
    /// How many steps stand before the one that is being written.
    private(set) var before = 0

    /// The card as far as it can be shown.
    var draft: [String: Any]? {
        guard cut > 0 else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(card[0..<cut] + close))) as? [String: Any]
    }

    mutating func feed(_ s: String) {
        for b in s.utf8 {
            if !open.isEmpty { card.append(b) }
            if inString {
                if escaped {
                    escaped = false
                    if b == 0x6E, open.count == 1, value { ends(card.count - 2, quote: true) }          // \n
                } else if b == 0x5C { escaped = true }
                else if b == 0x22 { inString = false }
                else {
                    if !value { word.append(b) }
                    if b == 0x20, open.count == 1, value, field == Array("text".utf8) { ends(card.count - 1, quote: true) }
                }
                continue
            }
            switch b {
            case 0x22: inString = true; value = after; if !after { word = [] }
            case 0x3A: after = true; if open.count == 1 { field = word }                                 // :
            case 0x2C:                                                                                   // ,
                // After a field, or an element of a list that is the card's own (or that of the rows of a section): one inside an
                // element belongs to something that is not complete.
                if open.count == 1 || open.count == 2 && open[1] == 0x5B || open.count == 4 && open[3] == 0x5B && field == Array("sections".utf8) { ends(card.count - 1) }
                after = open.last == 0x5B
            case 0x7B, 0x5B:                                                                             // { [
                depth += 1
                if !open.isEmpty { open.append(b) }
                else if whole ? depth == 1 : inSteps && depth == 4 && b == 0x7B && word == Array("card".utf8) { open = [b]; card = [b]; field = []; cut = 0 }
                else if !whole, depth == 2 { inSteps = b == 0x5B && word == Array("steps".utf8) }
                after = b == 0x5B
            case 0x7D, 0x5D:                                                                             // } ]
                depth -= 1
                // The card is complete: the call, or the step, brings it now.
                if !open.isEmpty { open.removeLast(); if open.isEmpty { cut = 0 } }
                if !whole { if inSteps, depth == 2 { before += 1 }; if depth <= 1 { inSteps = false } }
                after = false
            default: break
            }
        }
    }

    /// Up to `n` it can be shown. `quote`: in the middle of a string.
    private mutating func ends(_ n: Int, quote: Bool = false) {
        if quote, field != Array("rows".utf8), field != Array("text".utf8) { return }
        cut = n; mark += 1
        close = (quote ? [0x22] : []) + open.reversed().map { $0 == 0x7B ? 0x7D : 0x5D }
    }
}

/// A card that fills while Claude is still writing it. The first rows of a long list stand there seconds before the last one
/// has been written.
enum CardDraft {
    /// Said by a card whose rows are still coming (see Answers.maker).
    static let sign = "\u{1}begun"
    private static let kinds: Set<String> = ["list", "table", "facts", "steps", "text"]
    private static let lock = NSLock()
    private static var scan: DraftScanner?, call = "", turn = 0, mark = 0, at: UInt64 = 0
    /// Cards that have only been begun and stand there; cards that are complete; cards that the person has closed meanwhile.
    private static var begun = Set<String>(), done = Set<String>(), shut = Set<String>()
    /// Tests: how often a card has been shown before it was complete.
    static private(set) var shown = 0

    /// Claude has begun to write a call (this and the next two come from the thread that reads Claude's output). `whole`: the
    /// call is a card.
    static func opened(_ id: String, whole: Bool) {
        lock.lock(); scan = DraftScanner(whole: whole); call = id; turn += 1; mark = 0; at = 0; done = []; lock.unlock()
    }
    static func written(_ json: String) {
        lock.lock()
        guard scan != nil else { lock.unlock(); return }
        scan!.feed(json)
        let s = scan!, n = turn, id = call
        guard s.mark != mark, msSince(at) > 120 else { lock.unlock(); return }
        mark = s.mark; at = nowNs()
        lock.unlock()
        // What a step before it still has to do may go wrong, and then the card would say something that is not so.
        guard uiEnabled || Widgets.offstage, s.whole || Round.through(id, s.before), !Safety.shared.stopped, !AgentHub.shared.interrupted, !Hold.on, var j = s.draft,
              let kind = j["kind"] as? String, kinds.contains(kind), !(j["title"] as? String ?? "").isEmpty, !(j["id"] as? String ?? "").isEmpty else { return }
        j["seconds"] = 0; j["say"] = nil
        if Answers.kinds.contains(kind) { j[sign] = true }
        // Bold words that have only begun would show their asterisks.
        if let t = j["text"] as? String, t.components(separatedBy: "**").count % 2 == 0, let r = t.range(of: "**", options: .backwards) { j["text"] = t.replacingCharacters(in: r, with: "") }
        var w = try? Widget.parse(j)
        if w == nil, j["mark"] != nil { j["mark"] = nil; w = try? Widget.parse(j) }         // the row that is to be highlighted is still to come
        guard let w else { return }
        DispatchQueue.main.async { put(w, n) }
    }
    static func closed() { lock.lock(); scan = nil; lock.unlock() }

    /// Main thread.
    private static func put(_ w: Widget, _ n: Int) {
        let there = Widgets.shared.isShown(w.id)
        lock.lock(); defer { lock.unlock() }
        guard n == turn, !done.contains(w.id), !shut.contains(w.id) else { return }
        if begun.contains(w.id) {
            // The person has closed it: it stays away.
            if !there { begun.remove(w.id); shut.insert(w.id); return }
        } else {
            // One that is complete and only gets something new is not taken apart for it.
            if there { done.insert(w.id); return }
            begun.insert(w.id)
        }
        shown += 1
        Widgets.shared.show(w)
    }

    /// The whole card has come. False: the person has closed it while it was being written.
    static func whole(_ id: String) -> Bool {
        lock.lock(); let was = begun.contains(id); lock.unlock()
        // (Asked without the lock: it waits for the main thread, and that may be waiting for the lock.)
        let gone = was && !Widgets.shared.isShown(id)
        lock.lock(); defer { lock.unlock() }
        begun.remove(id); done.insert(id)
        return shut.remove(id) == nil && !gone
    }

    /// The turn is over. What has only been begun goes: nobody will finish it.
    static func ended() {
        lock.lock(); let left = begun; begun = []; done = []; shut = []; scan = nil; turn += 1; lock.unlock()
        left.forEach { Widgets.shared.close($0) }
    }
}
