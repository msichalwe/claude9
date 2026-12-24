import AppKit

// Simple commands, understood on this Mac while they are being typed: no model, no network, nothing read from the
// screen here (the caller hands in what it already knows). What it is sure of can run the moment Return is
// pressed. Everything else is for Claude, and being wrong is much worse than passing a command on: words that were
// not used, a "but", an "it" or a name that fits two things all take the sureness away.

/// A control on the screen. `role` as Accessibility names it, "AXButton".
struct InstantControl { let id: Int; let role: String; let label: String; let frame: CGRect }

/// What the caller knows at this moment. `recent`: commands typed earlier, newest first.
struct InstantContext {
    var frontApp: String
    var frontBundle: String
    var window: String
    var controls: [InstantControl]
    var apps: [(name: String, bundle: String, running: Bool)]
    var recent: [String]
    var selected: String
    var now: Date
}

struct Guess {
    let title: String           // what Return will do: "Open Google Chrome"
    let symbol: String          // an SF Symbol
    let sure: Double            // 0...1; Instant.enough or more: Return runs it without Claude
    let steps: [(tool: String, args: [String: Any])]
    let target: InstantControl? // the control it means, for the ring on the screen
    let answer: String?         // the answer itself, when the command was a question like "15% of 240"
}

enum Instant {
    /// From here on a guess runs without Claude.
    static let enough = 0.9

    /// At most four, best first. Empty when the command is for Claude. Safe on any thread; keeps nothing.
    static func guesses(_ text: String, _ c: InstantContext) -> [Guess] {
        guard !text.isEmpty, text.utf8.count <= 240, !text.utf8.contains(10), !text.utf8.contains(13) else { return [] }
        let w = splitWords(text)
        guard !w.isEmpty else { return [] }
        let r = Reader(text: text, c: c)
        var found = r.settle(r.line(w, State(c)))
        // A command typed before that starts the same way: offered, never sure (the person has not said all of it).
        if found.first.map({ $0.g.sure < enough }) ?? true, text.utf8.count >= 3, !c.recent.isEmpty { found += r.fromRecent(w) }
        return r.settle(found).prefix(4).map(\.g)
    }

    /// Builds the word lists ahead of the first call (about 15 ms once). Call it off the main thread at start.
    static func prepare() { _ = Lists.phrases.count + Lists.vocabulary.count + Lists.cities.count + Lists.units.count + Lists.siteNames.count + Lists.nickNames.count + Lists.uses24h.hashValue }
}

// MARK: - words

/// One word as typed. `s` is lower case without apostrophes and outer punctuation, `fix` the command word it was
/// probably meant to be ("clixk" → "click"). Names of apps and controls are looked up by `s`, never by `fix`.
private struct Word {
    var s: String
    var fix: String
    var from: String.Index, to: String.Index
    var comma = false, ask = false, quoted = false, open = false
    var typo: Bool { fix != s }
}

private let quoteEnds: [Character: Character] = ["\"": "\"", "“": "”", "„": "“", "«": "»", "'": "'", "‘": "’"]

private func splitWords(_ t: String) -> [Word] {
    var out: [Word] = []
    var i = t.startIndex
    let end = t.endIndex
    func space(_ ch: Character) -> Bool { ch == " " || ch == "\t" || ch == "\u{a0}" }
    while i < end {
        if space(t[i]) { i = t.index(after: i); continue }
        if let close = quoteEnds[t[i]] {
            let a = t.index(after: i)
            // A quote ends where a space, punctuation or the end follows, so the apostrophe in 'don't stop' is not an end.
            var j = a, hit: String.Index?
            while j < end {
                if t[j] == close || (close == "”" && t[j] == "\"") {
                    let n = t.index(after: j)
                    if n == end || space(t[n]) || ",.!?;".contains(t[n]) { hit = j; break }
                }
                j = t.index(after: j)
            }
            if let hit, hit > a {
                let s = String(t[a..<hit])
                out.append(Word(s: s, fix: s, from: a, to: hit, quoted: true))
                i = t.index(after: hit)
                continue
            }
            if a < end, hit == nil, close != "'" && close != "’" || !out.isEmpty {     // still being typed
                let s = String(t[a...])
                out.append(Word(s: s, fix: s, from: a, to: end, quoted: true, open: true))
                break
            }
        }
        var j = i, comma = false
        while j < end, !space(t[j]) {
            if t[j] == "," {
                let n = t.index(after: j)
                let digits = j > i && n < end && t[t.index(before: j)].isNumber && t[n].isNumber
                if !digits { comma = true; break }
            }
            j = t.index(after: j)
        }
        var a = i, b = j, ask = false
        i = comma ? t.index(after: j) : j
        while a < b, "([".contains(t[a]), t.distance(from: a, to: b) > 1 { a = t.index(after: a) }
        while a < b, t.distance(from: a, to: b) > 1, ".!?;:)]\"”".contains(t[t.index(before: b)]) {
            if t[t.index(before: b)] == ")", t[a..<b].contains("(") { break }      // ".../Mercury_(planet)": it is part of the address
            b = t.index(before: b)
            if t[b] == "?" { ask = true }
        }
        if a == b || (t.distance(from: a, to: b) == 1 && ".!?;:\"'“”‘’".contains(t[a])) {
            if !out.isEmpty { out[out.count - 1].comma = out[out.count - 1].comma || comma; if a < b, t[a] == "?" { out[out.count - 1].ask = true } }
            continue
        }
        var s = t[a..<b].lowercased()
        if s.utf8.contains(39) || !s.utf8.allSatisfy({ $0 < 128 }) { s.removeAll { $0 == "'" || $0 == "’" || $0 == "‘" || $0 == "\u{200e}" } }
        if let known = Lists.slips[s] { s = known }
        guard !s.isEmpty else { continue }
        out.append(Word(s: s, fix: s, from: a, to: b, comma: comma, ask: ask))
    }
    // Only a short command, or the start of a long one, can hold a mistyped command word.
    for k in out.indices.prefix(8) where !out[k].quoted { out[k].fix = Lists.corrected(out[k].s, last: k == out.count - 1) }
    return out
}

// MARK: - comparing names

/// Lower-case letters and digits with single spaces: "Google Chrome…" → "google chrome". Accents of western
/// European letters are dropped, Russian capitals are lowered, everything else is kept as it is.
private func fold(_ text: String, into out: inout [UInt8], limit: Int = 120) {
    out.removeAll(keepingCapacity: true)
    var s = text
    s.withUTF8 { u in
        var i = 0, gap = false
        func put(_ b: UInt8) { if gap, !out.isEmpty { out.append(32) }; gap = false; out.append(b) }
        while i < u.count, out.count < limit {
            let b = u[i]
            switch b {
            case 97...122, 48...57: put(b)
            case 65...90: put(b + 32)
            case 39: break
            case 0..<128: gap = true
            case 0xC2: gap = true; i += 1
            case 0xC3 where i + 1 < u.count:
                i += 1
                let k = Int(u[i] | 0x20) - 0xA0          // capital and small letters differ by 0x20
                let base = Array("aaaaaaaceeeeiiiidnooooo ouuuuyty".utf8)
                if k >= 0, k < base.count, base[k] != 32 { put(base[k]) } else { gap = true }
            case 0xD0 where i + 1 < u.count:
                i += 1
                let k = u[i]
                if k >= 0x90, k <= 0x9F { put(0xD0); out.append(k + 0x20) }
                else if k >= 0xA0, k <= 0xAF { put(0xD1); out.append(k - 0x20) }
                else { put(0xD0); out.append(k) }
            case 0xE2 where i + 2 < u.count:
                // Curly apostrophes and invisible direction marks (WhatsApp's name starts with one) vanish. The rest
                // are signs, not letters: "Next →" is Next.
                if u[i + 1] != 0x80 || ![0x98, 0x99, 0x8E, 0x8F, 0x8B].contains(u[i + 2]) { gap = true }
                i += 2
            default: put(b)
            }
            i += 1
        }
    }
}

private typealias Bytes = UnsafeBufferPointer<UInt8>

private struct Name {
    let b: [UInt8]              // folded
    let tight: [UInt8]          // without spaces
    let parts: [Range<Int>]     // its words
    let spaced: Bool            // may be compared without its spaces: "face time", not "message s"
    let real: Bool              // an ordinary word, so not a mistyped name
    init(_ s: String) {
        var f: [UInt8] = []
        fold(s, into: &f)
        b = f; tight = f.filter { $0 != 32 }
        var p: [Range<Int>] = [], a = 0
        for i in 0...f.count where i == f.count || f[i] == 32 { if i > a { p.append(a..<i) }; a = i + 1 }
        parts = p
        spaced = p.allSatisfy { $0.count > 1 }
        real = f.count < 4 || Lists.real.contains(String(decoding: f, as: UTF8.self))
    }
}

/// Many names folded once, end to end in one block, so that looking through hundreds of them takes microseconds.
private final class Folded {
    private var all: [UInt8] = [], ends: [Int] = []
    init(_ n: Int, limit: Int, _ name: (Int) -> String) {
        all.reserveCapacity(n * 24); ends.reserveCapacity(n)
        var one: [UInt8] = []
        one.reserveCapacity(limit + 8)
        for i in 0..<n { fold(name(i), into: &one, limit: limit); all += one; ends.append(all.count) }
    }
    func each(_ body: (Int, Bytes) -> Void) {
        all.withUnsafeBufferPointer { u in
            var a = 0
            for (i, e) in ends.enumerated() { if e > a { body(i, Bytes(rebasing: u[a..<e])) }; a = e }
        }
    }
}

private enum Fit: Int { case exact, start, inside, typo }

/// How `q` fits the folded name `n`: the whole name, its start, the start of a later word in it.
private func fit(_ q: Name, _ n: Bytes) -> Fit? {
    q.b.withUnsafeBufferPointer { b -> Fit? in
        guard let first = b.first, n.count > 0 else { return nil }
        let last = n.count - b.count
        if n[0] == first, last >= 0, n.count <= q.tight.count + 6 {
            if last == 0, memcmp(n.baseAddress, b.baseAddress, b.count) == 0 { return .exact }
        }
        if q.spaced, n[0] == first, n.count >= q.tight.count, n.count <= q.tight.count + 6 {
            var k = 0, same = true
            for x in n where x != 32 { if k >= q.tight.count || q.tight[k] != x { same = false; break }; k += 1 }
            if same, k == q.tight.count { return .exact }
        }
        guard last >= 0 else { return nil }
        var i = 0, start = true
        while i <= last {
            if start, n[i] == first, memcmp(n.baseAddress! + i, b.baseAddress, b.count) == 0 { return i == 0 ? .start : .inside }
            start = n[i] == 32
            i += 1
        }
        return nil
    }
}
private func fit(_ q: Name, _ n: [UInt8]) -> Fit? { n.withUnsafeBufferPointer { fit(q, $0) } }

/// Whether one can be turned into the other with one slip: a letter missing, extra, wrong, or two swapped.
private func near(_ a: Bytes, _ b: Bytes) -> Bool {
    if abs(a.count - b.count) > 1 { return false }
    var i = 0, x = a.count, y = b.count
    while i < x, i < y, a[i] == b[i] { i += 1 }
    while x > i, y > i, a[x - 1] == b[y - 1] { x -= 1; y -= 1 }
    // What is left in the middle: nothing, one letter on one side, one on both, or two that are swapped.
    if x - i <= 1, y - i <= 1 { return true }
    return x - i == 2 && y - i == 2 && a[i] == b[i + 1] && a[i + 1] == b[i]
}
private func near(_ a: [UInt8], _ b: [UInt8]) -> Bool { a.withUnsafeBufferPointer { x in b.withUnsafeBufferPointer { near(x, $0) } } }

/// A mistyped name: every word of it there, each right but for one slip. A long word may also be one of several
/// ("calculater"), a short one not: "timer" is not Time Machine.
private func slipped(_ q: Name, _ n: Bytes) -> Bool {
    if q.real || q.b.count < 4 || n.count + q.parts.count < q.b.count { return false }
    return q.b.withUnsafeBufferPointer { b in
        var at = 0
        while at < n.count {
            var from = at, slips = 0, ok = true
            for p in q.parts {
                var to = from
                while to < n.count, n[to] != 32 { to += 1 }
                let len = to - from
                guard len > 0, n[from] == b[p.lowerBound], abs(len - p.count) <= 1 else { ok = false; break }
                if len != p.count || memcmp(n.baseAddress! + from, b.baseAddress! + p.lowerBound, len) != 0 {
                    guard len >= 4, p.count >= 4, near(Bytes(rebasing: b[p]), Bytes(rebasing: n[from..<to])) else { ok = false; break }
                    slips += 1
                }
                from = to + 1
            }
            if ok, slips > 0, slips <= 2, q.b.count >= 7 || (at == 0 && from > n.count) { return true }
            while at < n.count, n[at] != 32 { at += 1 }
            at += 1
        }
        return false
    }
}
private func slipped(_ q: Name, _ n: [UInt8]) -> Bool { n.withUnsafeBufferPointer { slipped(q, $0) } }

// MARK: - word lists

private struct Site {
    let title: String, keys: [String], home: String
    var search: String? = nil
}

private enum Sym {      // every symbol used here, in one place, so a test can check that they exist
    static let app = "arrow.up.forward.app", quit = "xmark.circle", hide = "eye.slash", web = "globe", search = "magnifyingglass"
    static let click = "cursorarrow.click", key = "keyboard", type = "character.cursor.ibeam", timer = "timer", sum = "equal"
    static let clock = "clock", date = "calendar", unit = "ruler", tab = "plus.square.on.square", tabs = "square.on.square"
    static let close = "xmark.square", reopen = "arrow.uturn.backward.square", back = "chevron.left", forward = "chevron.right"
    static let reload = "arrow.clockwise", bigger = "plus.magnifyingglass", smaller = "minus.magnifyingglass"
    static let minimise = "minus.square", full = "arrow.up.left.and.arrow.down.right", window = "macwindow"
    static let down = "arrow.down", up = "arrow.up", left = "arrow.left", right = "arrow.right"
    static let copy = "doc.on.doc", paste = "doc.on.clipboard", cut = "scissors", undo = "arrow.uturn.backward"
    static let redo = "arrow.uturn.forward", all = "selection.pin.in.out", save = "square.and.arrow.down", print = "printer"
    static let play = "playpause", next = "forward.end", previous = "backward.end"
    static let louder = "speaker.wave.3", quieter = "speaker.wave.1", mute = "speaker.slash", find = "text.magnifyingglass"
}

/// What a fixed phrase does. The order is the order in which they are offered while a phrase is half typed.
private enum Act: Int {
    case newTab, closeTab, closeWindow, reopenTab, nextTab, previousTab, back, forward, reload
    case scrollDown, scrollUp, downBit, upBit, downLot, upLot, downPage, upPage, top, bottom, scrollLeft, scrollRight, justDown, justUp
    case copy, copyThis, paste, cut, undo, redo, selectAll, save, saveAs, print
    case play, playSome, pause, next, skip, previous, louder, quieter, mute
    case minimise, fullScreen, maximise, newWindow, privateWindow, hide, hideOthers
    case zoomIn, zoomOut, zoomReset, findOnPage
    case time, date, day
}

private enum Lists {
    /// Slips that are too short to be found by comparing.
    static let slips: [String: String] = ["teh": "the", "hte": "the", "adn": "and", "nad": "and", "&": "and", "thne": "then", "tehn": "then",
                                          "pls": "please", "plz": "please", "plese": "please", "pleas": "please", "plase": "please", "u": "you", "opn": "open", "tpye": "type", "timr": "timer", "tiemr": "timer"]

    static let articles: Set<String> = ["a", "an", "the"]
    /// Words that point at something only a look at the screen (or at what was said before) can tell.
    static let vague: Set<String> = [
        "it", "this", "that", "them", "these", "those", "one", "ones", "thing", "things", "stuff", "something", "anything", "everything", "here", "there",
        "he", "she", "him", "her", "his", "they", "their", "first", "second", "third", "fourth", "fifth", "sixth", "1st", "2nd", "3rd", "4th", "5th", "last", "next",
        "previous", "other", "another", "same", "any", "some", "each", "both", "every", "all", "again", "top", "bottom", "best", "latest", "newest", "recent", "whatever", "which", "what", "your", "our",
    ]
    static let fillers: Set<String> = ["please", "ok", "okay", "okey", "hey", "hi", "hello", "yo", "claude", "now", "just", "so", "alright", "well", "um", "uh", "kindly", "quickly", "then", "also", "and", "bro", "mate"]
    static let openers: [[String]] = [  // ways to begin that say nothing about what is wanted
        ["can", "you"], ["could", "you"], ["would", "you"], ["will", "you"], ["i", "want", "you", "to"], ["i", "want", "to"], ["i", "wanna"], ["i", "need", "you", "to"],
        ["i", "need", "to"], ["id", "like", "you", "to"], ["id", "like", "to"], ["i", "would", "like", "to"], ["lets"], ["let", "us"], ["go", "ahead", "and"], ["you", "can"],
    ]
    static let endings: [[String]] = [["right", "now"], ["for", "me"], ["real", "quick"], ["thank", "you"], ["please"], ["now"], ["thanks"], ["thx"], ["quickly"], ["quick"], ["ok"], ["okay"], ["mate"], ["bro"], ["asap"]]
    static let politeEndings: Set<String> = ["please", "thanks", "thx"]

    /// Words that start a new order. In free text ("search for lofi and play the first one") they show that more was
    /// asked for than a search.
    static let orders: Set<String> = [
        "open", "play", "click", "send", "tell", "write", "delete", "make", "reply", "ask", "email", "message", "text", "call", "buy", "order", "pay", "book", "post",
        "share", "download", "save", "copy", "paste", "press", "type", "scroll", "close", "quit", "switch", "go", "show", "find", "search", "check", "read", "summarize",
        "summarise", "summary", "compare", "pick", "choose", "select", "give", "let", "put", "move", "add", "remove", "create", "start", "stop", "pause", "turn", "set", "tap",
        "hit", "watch", "listen", "look", "see", "count", "translate", "explain", "get", "take", "upload", "submit", "sign", "change", "fix", "do", "use", "run", "launch",
        "minimise", "minimize", "mute", "skip", "remind", "wait", "dont", "note", "draft", "forward", "print", "bring", "keep", "sort", "rename", "leave", "come", "then",
        "tidy", "clean", "cut", "undo", "enter", "try", "help", "say", "think", "analyse", "analyze", "report", "return", "loop", "repeat", "like", "subscribe", "comment", "follow",
        "apply", "join", "register", "log", "login", "attach", "answer", "convert", "calculate", "hide", "reserve", "rent", "contact",
    ]
    /// Words in something to search for that point at the screen, at a person or at what was said before.
    static let pointing: Set<String> = ["this", "these", "those", "her", "his", "him", "them", "their", "something", "anything", "else", "same", "similar", "thats"]
    static let places: Set<String> = ["in", "on", "at", "to", "from", "with", "without", "using", "by", "under", "over", "into", "above", "below"]
    static let turns: Set<String> = ["but", "dont", "otherwise", "instead", "unless", "except", "however"]
    static let conditions: Set<String> = ["if", "when", "until", "till", "while", "once", "because", "whenever"]
    static let dangling: Set<String> = ["and", "then", "or", "for", "on", "in", "with", "to", "of", "the", "a", "an", "at", "by", "from", "but", "my", "into", "about", "using", "i", "is", "bu", "fo", "th"]
    /// Words for one's own things: searching those is not a web search.
    static let ownThings: Set<String> = [
        "my", "this", "that", "here", "these", "those", "email", "emails", "mail", "mails", "file", "files", "folder", "folders", "document", "documents", "downloads", "desktop",
        "calendar", "photos", "pictures", "messages", "chat", "chats", "inbox", "contacts", "page", "doc", "docs", "spreadsheet", "sheet", "notes", "drive", "mac", "computer", "laptop", "app", "window", "tab", "tabs", "history", "bookmarks", "settings", "trash", "the",
    ]
    /// Names of things, not of an app, however well they fit the start of one ("open the file" is not FileZilla).
    static let generic: Set<String> = [
        "file", "folder", "document", "doc", "docs", "window", "tab", "page", "link", "image", "picture", "pictures", "video", "videos", "song", "email", "message", "photo", "project", "app",
        "apps", "browser", "website", "site", "menu", "chat", "conversation", "letter", "game", "book", "note", "time", "screen", "print", "system", "computer", "bin", "trash",
        "home", "start", "new", "old", "more", "contact", "contract", "invoice", "report", "list", "number", "map", "calendar event", "reminder", "tip", "stock", "voice", "remote", "audio", "sound", "music video", "disk", "font", "color", "text", "you", "the", "door", "web", "internet", "mic", "camera", "display", "keyboard", "mouse", "data", "error", "problem", "meeting", "call", "team", "channel", "account", "profile", "download", "desktop", "shop", "store", "bank", "work", "school", "article", "thread", "post", "comment", "dictation", "launch", "activity", "image", "shortcut", "microsoft", "google", "apple",
    ]
    /// "con" may become "contract" as well as "Contacts".
    static func startsGeneric(_ s: String) -> Bool { generic.contains(s) || (s.utf8.count < 8 && generic.contains { $0.hasPrefix(s) }) }
    /// App names that are also ordinary words: typed alone they may be the start of a sentence.
    static let bareGeneric: Set<String> = ["mail", "word", "google", "home", "code", "time", "preview", "clock", "tips", "weather", "news", "stocks", "music", "messages", "phone", "calendar", "maps", "photos", "books", "games", "notes", "contacts", "reminders", "journal", "numbers", "pages", "teams", "drive", "docs", "sheets", "slides", "translate", "claude", "settings", "preferences", "shortcuts", "siri", "summer", "steam", "apps", "chess", "dictionary", "magnifier", "screenshot", "console", "amazon", "slack", "signal", "zoom", "notion", "meet", "library", "tv", "facetime", "whatsapp", "telegram", "imessage", "imessages", "files", "cal", "calc", "wiki", "x"]
    /// App names that a page or window often uses for a control of its own.
    static let sharedNames: Set<String> = ["settings", "preferences", "home", "games", "books", "news", "music", "contacts", "photos", "maps", "shortcuts", "tips", "calendar", "messages", "notes", "reminders"]

    /// What people call apps: the bundle ids and names it can stand for.
    static let nicknames: [String: [String]] = {
        var m: [String: [String]] = [:]
        func add(_ keys: String, _ ids: String...) { for k in keys.split(separator: "|") { m[String(k)] = ids } }
        add("chrome|google chrome|chrome browser", "com.google.Chrome", "Google Chrome")
        add("vs code|vscode|vsc|code|visual studio|visual code", "com.microsoft.VSCode", "Visual Studio Code", "Code")
        add("word|ms word", "com.microsoft.Word", "Microsoft Word")
        add("excel|ms excel", "com.microsoft.Excel", "Microsoft Excel")
        add("powerpoint|power point|ppt", "com.microsoft.Powerpoint", "Microsoft PowerPoint")
        add("outlook|ms outlook", "com.microsoft.Outlook", "Microsoft Outlook")
        add("teams|ms teams", "com.microsoft.teams2", "com.microsoft.teams", "Microsoft Teams")
        add("onenote|one note", "com.microsoft.onenote.mac", "Microsoft OneNote")
        add("edge", "com.microsoft.edgemac", "Microsoft Edge")
        add("firefox", "org.mozilla.firefox", "Firefox")
        add("brave", "com.brave.Browser", "Brave Browser")
        add("whatsapp|whats app|whatsap|watsapp|whattsapp", "net.whatsapp.WhatsApp", "WhatsApp")
        add("settings|system settings|system preferences|preferences|mac settings", "com.apple.systempreferences", "System Settings", "System Preferences")
        add("finder|files", "com.apple.finder", "Finder")
        add("terminal", "com.apple.Terminal", "Terminal")
        add("iterm", "com.googlecode.iterm2", "iTerm")
        add("imessage|imessages|messages", "com.apple.MobileSMS", "Messages")
        add("mail|apple mail", "com.apple.mail", "Mail")
        add("calc", "com.apple.calculator", "Calculator")
        add("photoshop", "com.adobe.Photoshop", "Adobe Photoshop")
        add("quicktime", "com.apple.QuickTimePlayerX", "QuickTime Player")
        add("task manager|activity monitor", "com.apple.ActivityMonitor", "Activity Monitor")
        add("voice memos|voice recorder", "com.apple.VoiceMemos", "VoiceMemos", "Voice Memos")
        add("find my", "com.apple.findmy", "FindMy", "Find My")
        add("zoom", "us.zoom.xos", "zoom.us", "Zoom")
        add("telegram", "ru.keepcoder.Telegram", "org.telegram.desktop", "Telegram")
        add("discord", "com.hnc.Discord", "Discord")
        add("slack", "com.tinyspeck.slackmacgap", "Slack")
        add("chatgpt|chat gpt", "com.openai.chat", "ChatGPT")
        return m
    }()

    static let sites: [Site] = [
        Site(title: "YouTube", keys: ["youtube", "you tube", "yt"], home: "https://www.youtube.com", search: "https://www.youtube.com/results?search_query="),
        Site(title: "Google", keys: ["google", "google search"], home: "https://www.google.com", search: "https://www.google.com/search?q="),
        Site(title: "Wikipedia", keys: ["wikipedia", "wiki"], home: "https://www.wikipedia.org", search: "https://en.wikipedia.org/w/index.php?search="),
        Site(title: "Google Maps", keys: ["google maps", "maps"], home: "https://www.google.com/maps", search: "https://www.google.com/maps/search/?api=1&query="),
        Site(title: "Amazon", keys: ["amazon"], home: "https://www.amazon.com", search: "https://www.amazon.com/s?k="),
        Site(title: "Gmail", keys: ["gmail", "google mail"], home: "https://mail.google.com"),
        Site(title: "GitHub", keys: ["github", "git hub"], home: "https://github.com", search: "https://github.com/search?q="),
        Site(title: "Reddit", keys: ["reddit"], home: "https://www.reddit.com", search: "https://www.reddit.com/search/?q="),
        Site(title: "eBay", keys: ["ebay"], home: "https://www.ebay.com", search: "https://www.ebay.com/sch/i.html?_nkw="),
        Site(title: "Google Drive", keys: ["google drive", "drive"], home: "https://drive.google.com"),
        Site(title: "Google Docs", keys: ["google docs"], home: "https://docs.google.com/document"),
        Site(title: "Google Sheets", keys: ["google sheets"], home: "https://docs.google.com/spreadsheets"),
        Site(title: "Google Slides", keys: ["google slides"], home: "https://docs.google.com/presentation"),
        Site(title: "Google Calendar", keys: ["google calendar"], home: "https://calendar.google.com"),
        Site(title: "Google Photos", keys: ["google photos"], home: "https://photos.google.com"),
        Site(title: "Google Translate", keys: ["google translate"], home: "https://translate.google.com"),
        Site(title: "Google Meet", keys: ["google meet"], home: "https://meet.google.com"),
        Site(title: "Google Images", keys: ["google images"], home: "https://images.google.com", search: "https://www.google.com/search?tbm=isch&q="),
        Site(title: "YouTube Studio", keys: ["youtube studio"], home: "https://studio.youtube.com"),
        Site(title: "YouTube Music", keys: ["youtube music"], home: "https://music.youtube.com", search: "https://music.youtube.com/search?q="),
        Site(title: "YouTube Shorts", keys: ["youtube shorts"], home: "https://www.youtube.com/shorts"),
        Site(title: "Facebook", keys: ["facebook"], home: "https://www.facebook.com"),
        Site(title: "Instagram", keys: ["instagram", "insta"], home: "https://www.instagram.com"),
        Site(title: "X", keys: ["twitter", "x"], home: "https://x.com"),
        Site(title: "LinkedIn", keys: ["linkedin", "linked in"], home: "https://www.linkedin.com"),
        Site(title: "TikTok", keys: ["tiktok", "tik tok"], home: "https://www.tiktok.com"),
        Site(title: "Netflix", keys: ["netflix"], home: "https://www.netflix.com"),
        Site(title: "Twitch", keys: ["twitch"], home: "https://www.twitch.tv"),
        Site(title: "Pinterest", keys: ["pinterest"], home: "https://www.pinterest.com"),
        Site(title: "WhatsApp Web", keys: ["whatsapp web", "whatsapp"], home: "https://web.whatsapp.com"),
        Site(title: "ChatGPT", keys: ["chatgpt", "chat gpt"], home: "https://chatgpt.com"),
        Site(title: "Claude", keys: ["claude", "claude ai"], home: "https://claude.ai"),
        Site(title: "Spotify", keys: ["spotify"], home: "https://open.spotify.com"),
        Site(title: "Notion", keys: ["notion"], home: "https://www.notion.so"),
        Site(title: "Figma", keys: ["figma"], home: "https://www.figma.com"),
        Site(title: "Canva", keys: ["canva"], home: "https://www.canva.com"),
        Site(title: "iCloud", keys: ["icloud"], home: "https://www.icloud.com"),
        Site(title: "Stack Overflow", keys: ["stack overflow", "stackoverflow"], home: "https://stackoverflow.com", search: "https://stackoverflow.com/search?q="),
        Site(title: "Hacker News", keys: ["hacker news"], home: "https://news.ycombinator.com"),
        Site(title: "BBC", keys: ["bbc", "bbc news"], home: "https://www.bbc.com"),
        Site(title: "CNN", keys: ["cnn"], home: "https://www.cnn.com"),
    ]
    static let siteFor: [String: Int] = {
        var m: [String: Int] = [:]
        for (i, s) in sites.enumerated() { for k in s.keys { m[k] = i } }
        return m
    }()
    static let siteNames: [(name: Name, key: String, site: Int)] = sites.enumerated().flatMap { i, s in s.keys.map { (Name($0), $0, i) } }
    static let nickNames: [(name: Name, key: String)] = nicknames.keys.sorted().map { (Name($0), $0) }

    /// Endings of web addresses. Those that are also endings of files (.md, .ai, .zip, .app, .sh) are left out:
    /// they count only after "www." or "http".
    static let domains: Set<String> = ["com", "org", "net", "io", "dev", "edu", "gov", "uk", "de", "fr", "es", "it", "nl", "eg", "ae", "sa", "us", "ca", "au", "nz", "ie", "ch", "at", "be", "se", "no", "dk", "fi", "pt", "gr", "tr", "za", "ng", "ke", "gh", "jp", "kr", "cn", "br", "mx", "ar", "eu", "tv", "fm", "gg", "me", "info", "biz", "online", "site", "shop", "store", "tech", "xyz", "blog", "news", "cloud", "in", "co", "so", "pro", "live"]

    /// Apps that hold no work of the person's that quitting could lose. All others are for Claude or the person.
    static let safeToQuit: Set<String> = ["com.spotify.client", "com.apple.Music", "com.apple.podcasts", "com.apple.TV", "com.apple.calculator", "com.apple.systempreferences", "com.apple.AppStore", "com.apple.weather", "com.apple.Photos", "com.apple.Maps", "com.apple.news", "com.apple.stocks", "com.apple.clock", "com.apple.Dictionary", "com.apple.ActivityMonitor", "com.apple.Chess", "com.apple.iBooksX", "com.apple.findmy", "com.apple.tips", "org.videolan.vlc"]

    /// Words on a control that sends, deletes, pays, agrees or cannot be taken back. Never pressed without Claude
    /// (or the person) looking first. A few in other languages, for apps that are not in English.
    static let risky: Set<String> = [
        "send", "resend", "post", "publish", "submit", "reply", "tweet", "share", "delete", "remove", "erase", "trash", "bin", "discard", "empty", "uninstall", "wipe", "reset", "clear",
        "pay", "payment", "paypal", "buy", "purchase", "order", "checkout", "subscribe", "unsubscribe", "subscription", "donate", "transfer", "withdraw", "sell", "book", "reserve", "confirm", "sign", "log", "logout",
        "signout", "dont", "shut", "restart", "replace", "overwrite", "revert", "deactivate", "accept", "agree", "allow", "approve", "authorize", "authorise", "ok", "yes", "continue", "proceed", "install",
        "update", "upgrade", "call", "join", "leave", "block", "report", "follow", "unfollow", "like", "invite", "add", "merge", "push", "deploy", "archive", "spam", "quit", "bid", "apply", "place", "forward", "comment", "retweet", "repost", "react", "unfriend", "ban", "kick", "grant", "revoke", "disable", "account", "trade", "eject", "format", "finish", "done", "complete", "schedule", "record", "end", "hang", "answer", "decline",
        "get", "claim", "redeem", "renew", "rent", "refund", "register", "enable", "connect", "pair", "commit", "vote", "bet", "swap", "terminate", "kill", "power", "trial", "sending", "sharing", "unpublish", "enrol", "enroll", "dial",
        "enviar", "eliminar", "borrar", "pagar", "comprar", "envoyer", "supprimer", "payer", "acheter", "senden", "loschen", "bezahlen", "kaufen", "invia", "elimina", "paga",
    ]
    static let clickable: Set<String> = ["AXButton", "AXLink", "AXTab", "AXRadioButton", "AXCheckBox", "AXMenuItem", "AXMenuBarItem", "AXMenuButton", "AXPopUpButton", "AXDisclosureTriangle"]
    static let fields: Set<String> = ["AXTextField", "AXSearchField", "AXComboBox", "AXTextArea"]
    static let kinds: [String: Set<String>] = [
        "button": ["AXButton", "AXMenuButton", "AXPopUpButton", "AXRadioButton", "AXCheckBox"], "link": ["AXLink"], "tab": ["AXTab", "AXRadioButton", "AXButton", "AXLink"],
        "menu": ["AXMenuBarItem", "AXMenuButton", "AXPopUpButton", "AXMenuItem", "AXButton"], "icon": clickable.union(["AXImage"]), "checkbox": ["AXCheckBox"],
        "field": fields, "box": fields.union(["AXCheckBox"]), "bar": fields, "input": fields, "option": clickable,
    ]

    /// Ordinary words that are one slip away from a command word or an app's name. They are what they say.
    static let real: Set<String> = Set("""
        a able about above across after again age all also always am among an and answer any are art as ask at away back bad bag bank bar base be bear beat bed been before begin being best better
        big bill bit black blank blink block blog blue board boat body bold book boot boots both bottom box boy break bring brown build bus but buy by cake calm came can card care case cash cast cat cause
        cell chair change chart chat cheap cheese chest chick child choice chose city class clean clear climb clip clock clone closed cloth cloud club coat code coffee cold come contact contacts contract contracts cook cool cope
        copies core corner cost could count course cover crop cross cup cute cuts dad dark data date dates dawn day deal dear debt decide deck deep delete did die dinner do does dog done door double down draft draw dream dress drink drive drop
        dry each early earth east easy eat edge edit eight else email end enemy enjoy even ever every excel expel eye face fact fail fall family far farm fast fat fear feel few field fight fill film final finds fine finer fire first fish five fix flat
        flight flow food foot for form found four free friend from front fruit full fun fund game gave get gift girl give glad glass go goal god gold good got great green grey group grow guess guide hair half hall hand happen happy hard hat hate have
        he head hear heart heat held hello help her here high hike hill him hire his hit hold hole holiday home hope horse hot hotel hour house how huge hurt ice idea if in inside into iron is it item job john join joke jump june just keep kept key kick kid kill
        kind king kiss knew know lack land large last late lately laugh law lay lead learn least leather leave left leg less let letter level lie life lift light like line link lips list little live load lock locks long look looks lose loss lost lot loud love low luck
        lunch made maid main make male mall man many map march mark mass massage massages mate may me meal mean meat meet men message met middle mike mile milk mind mine minor miss mix model mom moment money month mood moon more most mother mouse mouth move movie much mum must my name near neck need
        never new next nice night nine no noise none nose not note noted notice now number nurse of off offer office often oil old on once one only opened opens opera or order other our out over own pack page paid pain paint pair paper part party pass past path pay peace pen people perhaps
        person phone photo pick piece pink place plan plane plant plate please pocket point poor pop post pound power present price pretty price print prize problem proud pull pure push put quest question quick quiet quit quite race rain raise ran rate reach read ready real reason red relay reply report rest rich ride
        ring rise river road rock role roll room round rule run sad safe said sail sale salt same sand sat saved saw say school science score sea season seat second see seed seem sell send sense sent serve set seven shade shake shall shape share sharp she sheet ship shirt shoe shop short shot should shoulder shout show shower shut sick side sign
        silver simple since sing sir sister sit site six size skin sky sleep slick slip slow small smile smoke snow so soap sock socks soft sold some son song soon sorry sort soul sound soup south space speak speed spell spend spot spring stage stamp stand star start state station stay stem step steps still stitch stock stocks stone stood stop
        store storm story strange stream street strong study such sugar suit sum summer sun sure sweet swim switch table tables tabs tail take talk tall tap tape taste tax tea teach team teams tell ten term terms test than that the their them then there these they thick thin thing think this three through throw time times tips tire to today together told tone too took
        top total touch tour town toy track trade train travel tree trip trips true trust try tune turn twice two type under until up upon us use used very view visit voice volume vote votes wait walk wall want war warm was wash waste watch water way we wear weather week weight well went were west wet what wheel when where whether which while whip white who whole why
        wide wife wild will win wind windows wine winter wish with woman wonder wood word words work works world worry worst would write written wrong year yellow yes yet you young your zero zone recent decent rode node mode undone unload upload reader reads pasted pastes typed types tapes tested texts finder folder holder older order orders border minor minimal maximum minute minutes mint pasta pastor toast roast coast closet clothes flick brick trick treats tablet tablets label table's cable cables title titles vision version
        timer timers seconds setting search android remote mutes muted cuter cutting saves saving opening closing clicks clicked quits hides hidden hiding reopened reloads refresher refreshed plays played player pages pauses paused stops stopped redone rude undoes searches searched previous preview previews
        """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))

    // MARK: fixed phrases

    /// One line per way of saying it. a|b: either; a trailing ? makes the group optional; _ joins two words.
    /// Articles ("a", "the") are left out here and ignored in what is typed.
    static let patterns: [(Act, [String])] = [
        (.newTab, ["open|open_up|make|create|start|add|give_me|get_me|do? new|another|fresh browser? tab", "open|add|create tab", "newtab"]),
        (.closeTab, ["close|shut this|current|that? browser? tab"]),
        (.closeWindow, ["close|shut this|current? window"]),
        (.reopenTab, ["reopen|restore|unclose|bring_back last|closed|last_closed|recently_closed|just_closed|that|previous tab", "open closed|last_closed|recently_closed|just_closed tab", "reopen tab", "undo close|closed|closing tab", "reopen tab i just? closed"]),
        (.nextTab, ["go_to|switch_to|move_to|show? next tab", "switch tab|tabs"]),
        (.previousTab, ["go_to|switch_to|move_to|show|go_back_to? previous|prev tab", "go back one|1 tab", "go back tab"]),
        (.back, ["go|take_me|move? back|backwards", "go? back one|1? page", "go_to|go_back_to? previous|prev page", "go_back_to last page"]),
        (.forward, ["go|take_me|move forward|forwards", "forwards", "go? forward one|1? page"]),
        (.reload, ["reload|refresh this|current? page|tab|site|website|browser?", "reload|refresh this"]),
        (.scrollDown, ["scroll|keep_scrolling down|downwards", "scroll down more|further|again|some_more", "scroll more|further", "go|move down", "scroll page down", "scroll down page|this_page"]),
        (.scrollUp, ["scroll|keep_scrolling up|upwards", "scroll up more|further|again|some_more", "go|move up", "scroll back up", "scroll page up", "scroll up page|this_page"]),
        (.downBit, ["scroll|go down bit|little|little_bit|slightly", "scroll little|bit|little_bit"]),
        (.upBit, ["scroll|go up bit|little|little_bit|slightly"]),
        (.downLot, ["scroll|go down lot|far|loads|way_more"]),
        (.upLot, ["scroll|go up lot|far|loads|way_more"]),
        (.downPage, ["page down", "scroll|go down one|1 page|screen"]),
        (.upPage, ["page up", "scroll|go up one|1 page|screen"]),
        (.top, ["scroll|go|jump|scroll_up|go_back|scroll_back|scroll_all_way|scroll_all_way_up|go_all_way_up to? top", "scroll|go|jump|go_back to top of page|this_page", "back to top"]),
        (.bottom, ["scroll|go|jump|scroll_down|scroll_all_way|scroll_all_way_down|go_all_way_down to? bottom|end", "scroll|go|jump to bottom|end of page|this_page"]),
        (.scrollLeft, ["scroll left"]), (.scrollRight, ["scroll right"]),
        (.justDown, ["down", "scroll"]), (.justUp, ["up"]),
        (.copy, ["copy", "copy selection|selected_text|selected|highlighted_text"]),
        (.copyThis, ["copy this|that|it|text|this_text|that_text"]),
        (.paste, ["paste", "paste here", "paste text|clipboard here?"]),
        (.cut, ["cut", "cut selection|selected_text"]),
        (.undo, ["undo", "undo last? change|action|step|edit", "undo last"]),
        (.redo, ["redo", "redo last? change|action|step|edit"]),
        (.selectAll, ["select|highlight all|everything", "select|highlight all text"]),
        (.save, ["save", "save this|my? file|document|doc|changes|work"]),
        (.saveAs, ["save as"]),
        (.print, ["print", "print this? page|document|file"]),
        (.play, ["play", "resume|unpause", "resume|unpause|continue|play song|playback|video|track|playing", "resume|unpause music"]),
        (.playSome, ["play some? music"]),
        (.pause, ["pause", "pause|stop this? music|song|video|playback|track|audio|podcast|playing"]),
        (.next, ["next|skip song|track", "skip this|current song|track", "play|skip_to|go_to next song|track", "next video"]),
        (.skip, ["skip", "next"]),
        (.previous, ["previous|prev|last song|track", "play|go_to|go_back_to previous|prev|last song|track", "go back one? song|track"]),
        (.louder, ["volume up", "turn volume|sound|it|music|audio up", "turn up volume|sound|music|audio", "louder", "make it louder", "increase|raise volume", "sound up"]),
        (.quieter, ["volume down", "turn volume|sound|it|music|audio down", "turn down volume|sound|music|audio", "quieter|softer", "make it quieter|softer", "decrease|lower|reduce volume", "sound down"]),
        (.mute, ["mute|unmute sound|volume|audio|mac|computer|music?", "turn sound|volume|audio off|on", "turn off|on sound|volume|audio", "sound off|on"]),
        (.minimise, ["minimise|minimize this|current? window|app?", "minimise|minimize it|this"]),
        (.fullScreen, ["go|enter|exit|leave|toggle|make_it|make_this|make_window|make_this_window|get_out_of|come_out_of? fullscreen|full_screen|full_screen_mode", "fullscreen|full_screen this? window"]),
        (.maximise, ["maximise|maximize this|current|it? window?"]),
        (.newWindow, ["open|open_up|make|create|start? new|another browser|finder|terminal? window"]),
        (.privateWindow, ["open|open_up|start? new? incognito|private|private_browsing window|tab|mode", "open? incognito"]),
        (.hide, ["hide", "hide this|current? window|app"]),
        (.hideOthers, ["hide others|everything_else|other_windows|other_apps|all_others|all_other_windows"]),
        (.zoomIn, ["zoom in bit|little|little_bit|more?", "make page|text|this_page bigger|larger"]),
        (.zoomOut, ["zoom out bit|little|little_bit|more?", "make page|text|this_page smaller"]),
        (.zoomReset, ["reset zoom", "zoom reset", "zoom to? 100%|100|normal", "actual size"]),
        (.findOnPage, ["find|search on|in this|current? page"]),
        (.time, ["what|tell_me time is it|now?", "what time is it right_now|now", "whats time|current_time|time_now|time_right_now", "what is time|current_time|time_now|time_right_now", "tell me time", "time|current_time|time_now"]),
        (.date, ["what date is it|today|it_today", "whats date|todays_date|date_today|current_date", "what is date|todays_date|date_today|current_date", "todays date", "date|date_today"]),
        (.day, ["what|which day is it|today|it_today", "whats today|day_today", "what is today"]),
    ]

    static let phraseActs: [String: Act] = {
        var m: [String: Act] = [:]
        func grow(_ groups: ArraySlice<Substring>, _ sofar: String, _ act: Act) {
            guard var g = groups.first else { if !sofar.isEmpty, m[sofar] == nil { m[sofar] = act }; return }
            let rest = groups.dropFirst()
            if g.last == "?" { g = g.dropLast(); grow(rest, sofar, act) }
            for o in g.split(separator: "|") {
                let word = o.replacingOccurrences(of: "_", with: " ")
                grow(rest, sofar.isEmpty ? word : sofar + " " + word, act)
            }
        }
        for (act, lines) in patterns { for l in lines { grow(l.split(separator: " ")[...], "", act) } }
        return m
    }()
    static let phrases: [(text: String, act: Act)] = phraseActs.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }

    /// Command words, for finding slips. Grouped by first letter: a slip in the very first letter is rare, and
    /// leaving it out keeps "send" from becoming "end".
    static let vocabulary: [UInt8: [[UInt8]]] = {
        var all = Set(phrases.flatMap { $0.text.split(separator: " ").map(String.init) })
        all.formUnion(["open", "launch", "start", "switch", "quit", "close", "search", "google", "look", "click", "press", "type", "scroll", "timer", "remind", "minutes", "hide", "visit", "double", "right", "button", "find", "seconds", "hours", "command", "control", "option", "shift", "return", "enter", "escape", "arrow"])
        var m: [UInt8: [[UInt8]]] = [:]
        for w in all where w.utf8.count >= 4 { let b = Array(w.utf8); m[b[0], default: []].append(b) }
        return m
    }()

    /// `last`: the word may only be unfinished.
    static func corrected(_ s: String, last: Bool) -> String {
        let n = s.utf8.count
        guard n >= 4, n <= 12, s.utf8.allSatisfy({ $0 >= 97 && $0 <= 122 }), !real.contains(s), !orders.contains(s) else { return s }
        let b = Array(s.utf8)
        // Two swapped letters at the very start ("poen") are the one slip in the first letter that is looked for.
        var hit: [UInt8]?, swapped = false
        if last, vocabulary[b[0]]?.contains(where: { $0.starts(with: b) }) ?? false { return s }
        for first in b[0] == b[1] ? [b[0]] : [b[0], b[1]] {
            for v in vocabulary[first] ?? [] where abs(v.count - n) <= 1 {
                if v == b { return s }
                if first != b[0], v.count != n || v[1] != b[0] { continue }
                // "tabs" and "closed" are words of their own.
                if n == v.count + 1, b.starts(with: v), [115, 100].contains(b[n - 1]) { continue }
                guard near(b, v) else { continue }
                // Two swapped letters ("pasue") are more likely than a wrong one ("paste").
                let swap = v.count == n && v.sorted() == b.sorted()
                if hit != nil, hit != v { if swap == swapped { return s }; if swapped { continue } }
                hit = v; swapped = swap
            }
        }
        return hit.map { String(decoding: $0, as: UTF8.self) } ?? s
    }

    // MARK: numbers, units, places

    static let numbers: [String: Double] = ["zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90]

    struct Unit { let dim: Int, factor: Double, name: String }
    static let units: [String: Unit] = {
        var m: [String: Unit] = [:]
        func add(_ d: Int, _ f: Double, _ name: String, _ keys: String) { for k in keys.split(separator: " ") { m[String(k)] = Unit(dim: d, factor: f, name: name) } }
        add(0, 1, "m", "m meter meters metre metres"); add(0, 1000, "km", "km kms kilometer kilometers kilometre kilometres"); add(0, 0.01, "cm", "cm centimeter centimeters centimetre centimetres")
        add(0, 0.001, "mm", "mm millimeter millimeters millimetre millimetres"); add(0, 1609.344, "miles", "mi mile miles"); add(0, 0.9144, "yards", "yd yard yards")
        add(0, 0.3048, "ft", "ft foot feet"); add(0, 0.0254, "in", "in inch inches")
        add(1, 1, "g", "g gram grams"); add(1, 1000, "kg", "kg kgs kilo kilos kilogram kilograms"); add(1, 453.59237, "lb", "lb lbs pound pounds"); add(1, 28.349523125, "oz", "oz ounce ounces"); add(1, 6350.29318, "stone", "stone")
        add(2, 1, "l", "l liter liters litre litres"); add(2, 0.001, "ml", "ml milliliter milliliters millilitre millilitres"); add(2, 3.785411784, "US gallons", "gallon gallons gal"); add(2, 0.2365882365, "US cups", "cup cups")
        add(3, 1, "s", "s sec secs second seconds"); add(3, 60, "min", "min mins minute minutes"); add(3, 3600, "hours", "h hr hrs hour hours"); add(3, 86400, "days", "day days"); add(3, 604800, "weeks", "week weeks")
        add(4, 1, "km/h", "km/h kmh kph"); add(4, 1.609344, "mph", "mph")
        add(5, 1, "MB", "mb megabyte megabytes"); add(5, 1000, "GB", "gb gigabyte gigabytes"); add(5, 1_000_000, "TB", "tb terabyte terabytes"); add(5, 0.001, "KB", "kb kilobyte kilobytes")
        add(9, 0, "°C", "c °c celsius centigrade"); add(9, 1, "°F", "f °f fahrenheit"); add(9, 2, "K", "kelvin")
        return m
    }()

    static let cities: [String: String] = {
        var m: [String: String] = [:]
        for id in TimeZone.knownTimeZoneIdentifiers where id.contains("/") {
            if let last = id.split(separator: "/").last { m[last.replacingOccurrences(of: "_", with: " ").lowercased()] = id }
        }
        let more = ["uk": "Europe/London", "england": "Europe/London", "nyc": "America/New_York", "new york city": "America/New_York", "la": "America/Los_Angeles", "san francisco": "America/Los_Angeles", "california": "America/Los_Angeles",
                    "seattle": "America/Los_Angeles", "boston": "America/New_York", "miami": "America/New_York", "washington": "America/New_York", "texas": "America/Chicago", "egypt": "Africa/Cairo", "france": "Europe/Paris", "germany": "Europe/Berlin", "munich": "Europe/Berlin",
                    "spain": "Europe/Madrid", "barcelona": "Europe/Madrid", "italy": "Europe/Rome", "milan": "Europe/Rome", "greece": "Europe/Athens", "japan": "Asia/Tokyo", "china": "Asia/Shanghai", "beijing": "Asia/Shanghai", "india": "Asia/Kolkata", "mumbai": "Asia/Kolkata", "delhi": "Asia/Kolkata",
                    "abu dhabi": "Asia/Dubai", "uae": "Asia/Dubai", "saudi arabia": "Asia/Riyadh", "turkey": "Europe/Istanbul", "nigeria": "Africa/Lagos", "kenya": "Africa/Nairobi", "south africa": "Africa/Johannesburg", "cape town": "Africa/Johannesburg", "geneva": "Europe/Zurich", "utc": "Etc/UTC", "gmt": "Etc/GMT"]
        for (k, v) in more { m[k] = v }
        return m
    }()
    static let uses24h: Bool = !(DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "HH").contains("a")
}

// MARK: - what is known, and how it changes from one part of a command to the next

private enum FrontKind { case browser, finder, terminal, editor, messaging, call, other }

private struct State {
    var app: String, bundle: String, window: String
    var controls: [InstantControl]
    var selected: String
    var kind: FrontKind
    var site: Int?              // the page an earlier part opened
    var newTab = false          // an earlier part opened an empty tab
    var moving = false          // an earlier part opened something that is still loading
    var changed = false         // an earlier part pressed a key or scrolled: what is in front may be another page
    var typed = false           // an earlier part typed something, so Return in a web page would submit it
    var hidden = false          // an earlier part opened a private window
    var allSelected = false     // an earlier part selected everything
    var opening = false         // the part before was "open …", so a bare name is the next thing to open

    init(_ c: InstantContext) {
        app = c.frontApp; bundle = c.frontBundle; window = c.window; controls = c.controls; selected = c.selected
        kind = State.kind(c.frontApp, c.frontBundle)
    }

    static func kind(_ app: String, _ bundle: String) -> FrontKind {
        let b = bundle.lowercased(), n = app.lowercased()
        func has(_ l: [String], _ s: String) -> Bool { l.contains { s.hasPrefix($0) } }
        if has(["com.google.chrome", "com.apple.safari", "org.mozilla.", "com.microsoft.edgemac", "com.brave.browser", "company.thebrowser.", "com.operasoftware.", "com.vivaldi.", "org.chromium.", "app.zen-browser", "com.kagi."], b)
            || (b.isEmpty && ["google chrome", "safari", "firefox", "microsoft edge", "arc", "brave browser", "opera", "vivaldi"].contains(n)) { return .browser }
        if b == "com.apple.finder" || (b.isEmpty && n == "finder") { return .finder }
        if has(["com.apple.terminal", "com.googlecode.iterm2", "dev.warp.", "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "org.alacritty"], b) || (b.isEmpty && n == "terminal") { return .terminal }
        if has(["com.microsoft.vscode", "com.todesktop.230313mzl4w4u92", "com.apple.dt.xcode", "com.jetbrains.", "com.google.android.studio", "com.sublimetext."], b) || (b.isEmpty && ["code", "visual studio code", "xcode", "cursor"].contains(n)) { return .editor }
        if has(["us.zoom.", "com.microsoft.teams", "com.apple.facetime", "com.webex.", "cisco-systems.", "com.skype."], b) { return .call }
        if has(["com.apple.mobilesms", "com.apple.mail", "com.tinyspeck.slackmacgap", "com.hnc.discord", "net.whatsapp.", "ru.keepcoder.telegram", "org.telegram.", "com.microsoft.outlook", "com.facebook.", "org.whispersystems.", "com.tencent.xinwechat", "jp.naver.line", "com.viber.", "im.riot.", "mattermost.", "com.automattic.beeper", "com.readdle.", "com.mimestream.", "com.anthropic.", "com.openai."], b)
            || ["messages", "mail", "slack", "discord", "whatsapp", "telegram", "microsoft outlook", "signal", "messenger"].contains(n) { return .messaging }
        return .other
    }
    /// Return in such an app, or on such a page, can send what is in the text box.
    var returnSends: Bool {
        if kind == .messaging || kind == .call || app.isEmpty { return true }
        // An editor has a command line and often a chat inside it, and an app that is not known here may be a chat too.
        if kind == .other { let b = bundle.lowercased(); return !["com.apple.notes", "com.apple.textedit", "com.apple.iwork.", "com.apple.freeform", "com.microsoft.word", "com.microsoft.excel", "com.microsoft.powerpoint", "com.microsoft.onenote"].contains { b.hasPrefix($0) } }
        guard kind == .browser else { return kind != .finder || typed }
        if typed { return true }
        let t = window.lowercased()
        return ["mail", "messag", "messenger", "chat", "slack", "discord", "whatsapp", "telegram", "compose", "inbox", "checkout", "pay", "cart", "bank", "order", "claude", "gemini", "linkedin", "instagram", "facebook", "teams"].contains { t.contains($0) }
    }
}

/// `find`: a search on one of the known sites; `url`: a page that is only opened.
private enum Kind { case open(Int), url(Int?), find(Int), tab, other, click, free, answer, media }

private struct Cand {
    var g: Guess
    var whole: Bool             // every word was typed out and fits; false: completed or corrected
    var kind: Kind = .other
    func capped(_ m: Double) -> Cand {
        g.sure <= m ? self : Cand(g: Guess(title: g.title, symbol: g.symbol, sure: m, steps: g.steps, target: g.target, answer: g.answer), whole: whole, kind: kind)
    }
}

private func cand(_ title: String, _ symbol: String, _ sure: Double, _ steps: [(tool: String, args: [String: Any])], target: InstantControl? = nil,
                  answer: String? = nil, whole: Bool = true, kind: Kind = .other) -> Cand {
    Cand(g: Guess(title: title, symbol: symbol, sure: sure, steps: steps, target: target, answer: answer), whole: whole, kind: kind)
}
/// For a title: one line, not too long.
private func short(_ s: String, _ n: Int = 48) -> String {
    let line = s.contains(where: \.isNewline) ? s.split(whereSeparator: \.isNewline).joined(separator: " ") : s
    return line.count > n ? String(line.prefix(n)) + "…" : line
}

// MARK: - reading a command

private struct Reader {
    let text: String
    let c: InstantContext
    let folded = Cache()

    /// The names of all apps and controls, folded when they are first needed. Lives for one call, on one thread.
    final class Cache { var apps: Folded?, controls: Folded? }
    private var appNames: Folded {
        if let f = folded.apps { return f }
        let f = Folded(c.apps.count, limit: 60) { c.apps[$0].name }
        folded.apps = f
        return f
    }
    /// The controls that were on the screen when the call began; a later part of a command has none (State.controls).
    private var labels: Folded {
        if let f = folded.controls { return f }
        let f = Folded(c.controls.count, limit: 120) { c.controls[$0].label }
        folded.controls = f
        return f
    }

    // MARK: order and doubt

    /// Best first, no repeats. A completed or corrected reading is not sure while another one is close.
    func settle(_ all: [Cand]) -> [Cand] {
        var out: [Cand] = []
        for x in all.enumerated().sorted(by: { $0.element.g.sure != $1.element.g.sure ? $0.element.g.sure > $1.element.g.sure : $0.offset < $1.offset }).map(\.element)
        where !out.contains(where: { $0.g.title == x.g.title && $0.g.target?.id == x.g.target?.id }) { out.append(x) }
        if let top = out.first, top.g.sure >= Instant.enough {
            if !top.whole, out.count > 1, out[1].g.sure >= 0.7 { out[0] = top.capped(0.85) }
            else if out.count > 1, out[1].whole, out[1].g.sure >= Instant.enough { out[0] = top.capped(0.85); out[1] = out[1].capped(0.85) }
        }
        return out
    }

    func fromRecent(_ w: [Word]) -> [Cand] {
        let typed = text.lowercased().trimmingCharacters(in: .whitespaces)
        for r in c.recent.prefix(20).lazy.filter({ $0.count > typed.count && $0.count < 120 && $0.lowercased().hasPrefix(typed) }).prefix(2) {
            let words = splitWords(r)
            guard !words.isEmpty else { continue }
            let again = Reader(text: r, c: c)
            if let best = again.settle(again.line(words, State(c))).first, best.g.sure >= Instant.enough { return [Cand(g: best.g, whole: false, kind: best.kind).capped(0.8)] }
        }
        return []
    }

    /// A whole line: one command, or two or three joined by "and", "then" or a comma.
    func line(_ w: [Word], _ st: State) -> [Cand] {
        var one = part(w, st)
        if w.last?.comma ?? false { one = one.map { $0.capped(0.8) } }       // more is coming
        if let best = settle(one).first, best.g.sure >= Instant.enough { return one }
        if !(w.last?.comma ?? false), let chain = chain(w, st, 3) {
            // One part that is not sure makes the whole not sure.
            let least = chain.map(\.g.sure).min() ?? 0
            return [joined(chain, least >= Instant.enough ? max(Instant.enough, least - 0.01) : min(least, 0.8))]
        }
        return one
    }

    private func isJoint(_ w: Word) -> Bool { !w.quoted && (w.s == "and" || w.s == "then") }

    private func chain(_ w: [Word], _ st: State, _ depth: Int) -> [Cand]? {
        let one = settle(part(w, st)).first
        if let one, one.g.sure >= Instant.enough { return [one] }
        guard depth > 1 else { return nil }
        var fallback: [Cand]?, tried = 0
        for i in w.indices where (w[i].comma && !isJoint(w[i])) || (i > 0 && isJoint(w[i])) {
            tried += 1
            if tried > 4 { break }
            let left = Array(w[...(isJoint(w[i]) ? i - 1 : i)])
            var j = i + 1
            while j < w.count, isJoint(w[j]) { j += 1 }
            guard let l = settle(part(left, st)).first, l.g.sure >= Instant.enough else { continue }
            if j >= w.count { fallback = fallback ?? [l.capped(0.6)]; continue }        // "open mail and": more is coming
            let right = Array(w[j...])
            guard var r = chain(right, after(l, st), depth - 1) else { continue }
            // "search for copy and paste": the second word belongs to the first part as much as it is an order.
            if right.count == 1 { switch l.kind { case .free, .find: r[0] = r[0].capped(0.8); default: break } }
            let whole = [l] + r
            if r.allSatisfy({ $0.g.sure >= Instant.enough }) { return whole }
            fallback = fallback ?? whole
        }
        return fallback
    }

    private func after(_ x: Cand, _ st: State) -> State {
        var n = st
        n.opening = false
        switch x.kind {
        case .open(let i):
            n = State(InstantContext(frontApp: c.apps[i].name, frontBundle: c.apps[i].bundle, window: "", controls: [], apps: [], recent: [], selected: "", now: c.now))
            n.moving = true; n.opening = true
        case .find: n = after(Cand(g: x.g, whole: true, kind: .url(nil)), st)
        case .url(let site): n.site = site; n.window = ""; n.controls = []; n.selected = ""; n.newTab = false; n.moving = true; n.kind = .browser
        case .tab: n.newTab = true; n.site = nil; n.window = ""; n.controls = []; n.selected = ""
        case .click:            // the screen is a different one now, unless it was a click into a text field
            n.controls = []; n.selected = ""
            if Lists.fields.contains(x.g.target?.role ?? "") { n.typed = true } else { n.moving = true }
        case .answer, .media: break
        case .free: n.controls = []; n.selected = ""; n.typed = true
        // A key or a scroll can put something else on the screen: "go back and click next" is not about this page's Next.
        default:
            n.controls = []; n.selected = ""; n.changed = true
            let keys = x.g.steps.first?.args["keys"] as? String
            n.allSelected = keys == "cmd+a" || (st.allSelected && keys == "cmd+c")
            if st.kind == .browser, keys == "cmd+shift+n" || keys == "cmd+shift+p" { n.hidden = true; n.window = "" }
        }
        return n
    }

    private func joined(_ parts: [Cand], _ sure: Double) -> Cand {
        var steps: [(tool: String, args: [String: Any])] = [], titles: [String] = []
        for (i, p) in parts.enumerated() {
            var add = p.g.steps
            if i > 0 {
                // Opening an address makes its own tab, and a search on a site opens that site.
                if add.first?.tool == "url" {
                    if case .tab = parts[i - 1].kind { steps.removeLast() }
                    if case .find(let here) = p.kind, case .url(let before?) = parts[i - 1].kind, here == before { steps.removeLast() }
                    // A browser that was named is the one to use, whatever the default browser is.
                    if case .open(let a) = parts[i - 1].kind { add[0].args["app"] = c.apps[a].name }
                }
                if case .open(let a) = parts[i - 1].kind, !c.apps[a].running, ["key", "type", "scroll"].contains(add.first?.tool ?? "") {
                    steps.append(("wait", ["timeout_ms": 1500]))
                }
            }
            steps += add
            titles.append(i == 0 ? p.g.title : p.g.title.prefix(1).lowercased() + p.g.title.dropFirst())
        }
        let title = titles.count == 3 ? "\(titles[0]), \(titles[1]) and \(titles[2])" : titles.joined(separator: " and ")
        return Cand(g: Guess(title: title, symbol: parts[0].g.symbol, sure: sure, steps: steps, target: parts.compactMap(\.g.target).first, answer: nil),
                    whole: parts.allSatisfy(\.whole), kind: .other)
    }

    // MARK: one part

    private func strip(_ w: [Word]) -> (words: [Word], polite: Bool, more: Bool) {
        var i = 0, polite = false, more = false
        outer: while i < w.count {
            if w[i].quoted { break }
            if Lists.fillers.contains(w[i].s) { if ["also", "then", "and", "now", "so"].contains(w[i].s) { more = true }; i += 1; continue }
            for o in Lists.openers where w.count - i > o.count && zip(o, w[i...]).allSatisfy({ $0 == $1.s }) { i += o.count; polite = true; continue outer }
            break
        }
        return (Array(w[i...]), polite, more)
    }
    private func trimEnd(_ w: [Word]) -> [Word] {
        var w = w
        outer: while w.count > 1, !w[w.count - 1].quoted {
            for e in Lists.endings where w.count > e.count && zip(e, w.suffix(e.count)).allSatisfy({ $0 == $1.s }) { w.removeLast(e.count); continue outer }
            break
        }
        return w
    }

    func part(_ all: [Word], _ st: State) -> [Cand] {
        let (w, polite, more) = strip(all)
        guard let v = w.first else {
            // Only an app's name was typed that is also a greeting ("claude").
            return all.count == 1 ? bare(all, st, more: false) : []
        }
        let core = trimEnd(w)
        if let a = answer(core) { return [a] }
        if let t = timer(core) { return [t] }
        var out: [Cand] = []
        if !v.quoted {
            let f = fixed(core, st)
            // A phrase said in full is what it says, even when a button has the same name.
            if f.said, let x = f.found.first, x.g.sure >= Instant.enough, polite || !w.contains(where: { $0.ask }) || x.g.answer != nil {
                if case .answer = x.kind { return [x] }
                return [after(st, x)]
            }
            out += f.found
            out += open(core, st)
            out += quitOrHide(core, st)
            out += scrollOrTab(core, st)
            out += search(w, st)
            out += press(core, st)
            out += click(core, st)
            out += type(w, st)
        }
        if out.isEmpty || !out.contains(where: { $0.g.sure >= 0.7 }) { out += bare(core, st, more: more) }
        // "open mail?" is asking something, "can you open mail?" is not.
        if !polite, w.contains(where: { $0.ask }) { out = out.map { switch $0.kind { case .free, .find, .answer: return $0; default: return $0.capped(0.85) } } }
        return out.map { after(st, $0) }
    }

    /// What an earlier part of the command takes away from the sureness of this one.
    private func after(_ st: State, _ x: Cand) -> Cand {
        let step = x.g.steps.first, keys = step?.args["keys"] as? String
        if st.allSelected, step?.tool == "type" || keys == "cmd+v" || keys == "cmd+x" || keys.map({ !$0.contains("cmd") }) ?? false { return x.capped(0.8) }     // it would replace everything
        guard st.moving || st.hidden else { return x }
        switch x.kind {
        case .url, .find: return st.hidden ? x.capped(0.8) : x          // an address may open in an ordinary window, not in the private one
        case .open, .tab, .answer: return x
        // Which player hears "play" is not settled while an app is still opening; the volume is the Mac's.
        case .media: return ["playpause", "next", "previous"].contains(step?.args["action"] as? String ?? "") && st.moving ? x.capped(0.85) : x
        default: return st.moving ? x.capped(0.85) : x
        }
    }

    /// What is left when the line starts with these words, and how many slips they had. nil when it does not.
    private func rest(_ w: [Word], _ head: [String]) -> (words: [Word], slips: Int)? {
        guard w.count >= head.count else { return nil }
        var slips = 0
        for (i, h) in head.enumerated() {
            guard !w[i].quoted, w[i].fix == h || w[i].s == h else { return nil }
            if w[i].s != h { slips += 1 }
        }
        return (Array(w[head.count...]), slips)
    }
    private func firstRest(_ w: [Word], _ heads: [[String]]) -> (words: [Word], slips: Int, head: [String])? {
        for h in heads { if let r = rest(w, h) { return (r.words, r.slips, h) } }
        return nil
    }
    private func raw(_ w: [Word]) -> String {
        guard let a = w.first, let b = w.last else { return "" }
        return String(text[a.from..<b.to])
    }
    private func dropArticles(_ w: [Word], my: Bool = false) -> [Word] {
        var w = w
        while let f = w.first, !f.quoted, Lists.articles.contains(f.s) || (my && f.s == "my") { w.removeFirst() }
        return w
    }

    // MARK: fixed phrases

    /// `said`: every word of the phrase is there (a slip in one is all right), it is not only the start of one.
    private func fixed(_ w: [Word], _ st: State) -> (found: [Cand], said: Bool) {
        guard w.count <= 9, !w.contains(where: { $0.quoted }) else { return ([], false) }
        var w = w, named = false
        // "new tab in chrome" while Chrome is in front
        if w.count > 2, ["in", "on"].contains(w[w.count - 2].s), !st.app.isEmpty, let n = Optional(Name(w[w.count - 1].s)) {
            if let ids = Lists.nicknames[w[w.count - 1].s] { if ids.contains(st.bundle) || ids.contains(st.app) { w.removeLast(2); named = true } }
            else { var b: [UInt8] = []; fold(st.app, into: &b); if fit(n, b) == .exact { w.removeLast(2); named = true } }
        }
        let kept = w.filter { !Lists.articles.contains($0.s) }
        guard !kept.isEmpty else { return ([], false) }
        // "new finder window" is not about the browser that is in front.
        for x in kept where kept.count > 1 { if let k = ["finder": FrontKind.finder, "terminal": .terminal, "browser": .browser][x.s], k != st.kind { return ([], false) } }
        /// Said in full, but still open to a second reading.
        func open(_ a: Act, _ x: Cand) -> Cand {
            if named, case .media = x.kind { return x.capped(0.8) }                                        // "mute in chrome": the page, not the Mac
            if a == .play, w.contains(where: { $0.s == "a" || $0.s == "an" }) { return x.capped(0.8) }     // "play a song": any song, not the one that was paused
            if a == .newTab, w.contains(where: { $0.s == "the" }) { return x.capped(0.8) }                 // "open the tab": one that is there
            return x
        }
        let typed = kept.map(\.s).joined(separator: " ")
        // "pause the music a": the article at the end starts something that is still to come.
        if kept.count < w.count, let l = w.last, Lists.articles.contains(l.s) {
            return (Lists.phraseActs[typed].flatMap { act($0, st) }.map { [$0.capped(0.7)] } ?? [], false)
        }
        if let a = Lists.phraseActs[typed], let x = act(a, st) { return ([open(a, x)], true) }
        let fixes = kept.map(\.fix).joined(separator: " ")
        let slips = kept.filter(\.typo).count
        if slips > 0, let a = Lists.phraseActs[fixes], let x = act(a, st) {
            var y = open(a, x.capped(x.g.sure - 0.03 * Double(slips))); y.whole = false
            return ([y], true)
        }
        guard typed.utf8.count >= 2 else { return ([], false) }
        // Half typed: every phrase that starts like this.
        for start in slips > 0 ? [typed, fixes] : [typed] {
            var acts: [Act] = [], endsHere: Set<Int> = [], longer = false, missing = 99
            let piece = kept[kept.count - 1].s
            let list = Lists.phrases
            var lo = 0, hi = list.count
            while lo < hi { let m = (lo + hi) / 2; if list[m].text < start { lo = m + 1 } else { hi = m } }
            let n = start.utf8.count
            while lo < list.count, list[lo].text.hasPrefix(start) {
                let p = list[lo].text, a = list[lo].act; lo += 1
                if !acts.contains(a) { acts.append(a) }
                // Does finishing this one word finish the phrase?
                if !p.utf8.dropFirst(n).contains(32) { endsHere.insert(a.rawValue); missing = min(missing, p.utf8.count - n) }
                else if !longer {
                    let cut = p.utf8.dropFirst(n).firstIndex(of: 32) ?? p.endIndex
                    if Lists.phraseActs[String(p[..<cut])] == nil { longer = true }
                }
            }
            if acts.isEmpty { continue }
            if endsHere.count == 1, !longer, let a = Act(rawValue: endsHere.first ?? -1), let x = act(a, st) {
                // Enough of the last word has to be there: "make it s" is as much the start of "make it shorter" as of
                // "make it softer". And "past" is a word, not only the start of "paste".
                let clear = n >= 4 && (piece.utf8.count >= 3 || missing <= 2) && piece.utf8.count >= 2 && !Lists.real.contains(piece)
                var y = open(a, x).capped(clear ? x.g.sure - 0.03 - 0.03 * Double(start == typed ? 0 : slips) : 0.75); y.whole = false
                return ([y], false)
            }
            return (acts.sorted { $0.rawValue < $1.rawValue }.compactMap { act($0, st) }.prefix(3).map { x in var y = x.capped(n < 3 ? 0.5 : 0.7); y.whole = false; return y }, false)
        }
        return ([], false)
    }

    private func key(_ title: String, _ symbol: String, _ keys: String, _ sure: Double = 0.97, _ kind: Kind = .other) -> Cand {
        cand(title, symbol, sure, [("key", ["keys": keys])], kind: kind)
    }
    private func roll(_ title: String, _ dir: String, _ args: [String: Any], _ sure: Double = 0.97) -> Cand {
        cand(title, dir == "down" ? Sym.down : dir == "up" ? Sym.up : dir == "left" ? Sym.left : Sym.right, sure, [("scroll", args.merging(["direction": dir]) { a, _ in a })])
    }
    private func media(_ title: String, _ symbol: String, _ action: String, _ sure: Double = 0.97) -> Cand {
        cand(title, symbol, sure, [("media", ["action": action])], kind: .media)
    }

    /// What a phrase means in the app that is in front. nil when it means nothing there.
    private func act(_ a: Act, _ st: State) -> Cand? {
        let browser = st.kind == .browser, tabs = browser || st.kind == .finder || st.kind == .terminal
        switch a {
        case .newTab:
            if tabs { return key("Open a new tab", Sym.tab, "cmd+t", 0.97, .tab) }
            let running = c.apps.enumerated().filter { $0.element.running && State.kind($0.element.name, $0.element.bundle) == .browser }
            guard let b = running.first else { return nil }
            // Not in a browser: the one that is open is meant, unless this app has tabs of its own or several are open.
            return cand("Open a new tab in \(b.element.name)", Sym.tab, running.count == 1 && st.kind != .editor ? 0.92 : 0.8, [("open_app", ["name": b.element.name]), ("key", ["keys": "cmd+t"])], kind: .tab)
        case .closeTab: return browser || st.kind == .finder ? key("Close this tab", Sym.close, "cmd+w") : key("Close this tab", Sym.close, "cmd+w", 0.75)
        case .closeWindow:
            if browser { return key("Close this window", Sym.close, "cmd+shift+w", 0.93) }
            // In Finder ⇧⌘W is there only while a window has several tabs.
            return key("Close this window", Sym.close, "cmd+w", st.kind == .other || st.kind == .finder || st.kind == .messaging ? 0.92 : 0.7)      // a terminal ends what runs in it, an editor closes a file
        case .reopenTab: return browser ? key("Reopen the last closed tab", Sym.reopen, "cmd+shift+t") : nil
        case .nextTab: return tabs ? key("Go to the next tab", Sym.tabs, "ctrl+tab") : nil
        case .previousTab: return tabs ? key("Go to the previous tab", Sym.tabs, "ctrl+shift+tab") : nil
        case .back: return browser || st.kind == .finder ? key("Go back", Sym.back, "cmd+[") : nil
        case .forward: return browser || st.kind == .finder ? key("Go forward", Sym.forward, "cmd+]") : nil
        case .reload: return browser ? key("Reload the page", Sym.reload, "cmd+r") : nil
        case .scrollDown: return roll("Scroll down", "down", ["amount": 12])
        case .scrollUp: return roll("Scroll up", "up", ["amount": 12])
        case .downBit: return roll("Scroll down a little", "down", ["amount": 5])
        case .upBit: return roll("Scroll up a little", "up", ["amount": 5])
        case .downLot: return roll("Scroll down a lot", "down", ["amount": 50])
        case .upLot: return roll("Scroll up a lot", "up", ["amount": 50])
        case .downPage: return roll("Scroll down one page", "down", ["pages": 1])
        case .upPage: return roll("Scroll up one page", "up", ["pages": 1])
        // Not ⌘↑ and ⌘↓: in Finder those leave the folder or open what is selected.
        case .top: return roll("Scroll to the top", "up", ["pages": 50], 0.95)
        case .bottom: return roll("Scroll to the bottom", "down", ["pages": 50], 0.95)
        case .scrollLeft: return roll("Scroll left", "left", ["amount": 12])
        case .scrollRight: return roll("Scroll right", "right", ["amount": 12])
        case .justDown: return roll("Scroll down", "down", ["amount": 12], 0.85)
        case .justUp: return roll("Scroll up", "up", ["amount": 12], 0.85)
        case .copy: return key("Copy", Sym.copy, "cmd+c")
        case .copyThis: return key("Copy the selection", Sym.copy, "cmd+c", st.selected.isEmpty ? 0.7 : 0.93)
        case .paste: return key("Paste", Sym.paste, "cmd+v")
        case .cut: return key("Cut", Sym.cut, "cmd+x", 0.93)
        case .undo: return key("Undo", Sym.undo, "cmd+z")
        case .redo: return key("Redo", Sym.redo, "cmd+shift+z")
        case .selectAll: return key("Select all", Sym.all, "cmd+a")
        case .save: return key("Save", Sym.save, "cmd+s", browser ? 0.8 : 0.97)          // in a browser it would save the web page as a file
        case .saveAs: return key("Save as", Sym.save, "cmd+shift+s", 0.8)
        case .print: return key("Open the print dialog", Sym.print, "cmd+p", st.kind == .editor || st.kind == .terminal ? 0.7 : 0.92)
        case .play: return media("Play", Sym.play, "playpause", 0.95)
        case .playSome: return media("Play music", Sym.play, "playpause", 0.85)
        case .pause: return media("Pause", Sym.play, "playpause", 0.95)
        case .next: return media("Next track", Sym.next, "next", 0.95)
        case .skip: return media("Next track", Sym.next, "next", 0.8)
        case .previous: return media("Previous track", Sym.previous, "previous", 0.95)
        case .louder: return media("Turn the volume up", Sym.louder, "volume_up")
        case .quieter: return media("Turn the volume down", Sym.quieter, "volume_down")
        case .mute: return media("Mute or unmute the sound", Sym.mute, "mute", st.kind == .call ? 0.75 : 0.95)     // in a call it means the microphone
        case .minimise: return key("Minimise this window", Sym.minimise, "cmd+m")
        case .fullScreen:
            // On a page with a video it is the video that should fill the screen.
            let t = st.window.lowercased()
            let video = browser && ["youtube", "netflix", "twitch", "vimeo", "prime video", "disney"].contains { t.contains($0) }
            return key("Turn full screen on or off", Sym.full, "ctrl+cmd+f", video ? 0.7 : 0.94)
        case .maximise: return key("Turn full screen on or off", Sym.full, "ctrl+cmd+f", 0.75)
        case .newWindow:
            if tabs { return key("Open a new window", Sym.window, "cmd+n") }
            return st.kind == .editor ? key("Open a new window", Sym.window, "cmd+shift+n", st.bundle.lowercased().hasPrefix("com.microsoft.vscode") ? 0.93 : 0.6) : nil
        case .privateWindow:
            guard browser else { return nil }
            return key("Open a private window", Sym.window, st.bundle.hasPrefix("org.mozilla") ? "cmd+shift+p" : "cmd+shift+n", 0.95)
        case .hide: return key(st.app.isEmpty ? "Hide this app" : "Hide \(st.app)", Sym.hide, "cmd+h", 0.93)
        case .hideOthers: return key("Hide the other apps", Sym.hide, "cmd+alt+h", 0.92)
        case .zoomIn: return key("Zoom in", Sym.bigger, "cmd+=", browser ? 0.97 : 0.8)
        case .zoomOut: return key("Zoom out", Sym.smaller, "cmd+-", browser ? 0.97 : 0.8)
        case .zoomReset: return key("Reset the zoom", Sym.search, "cmd+0", browser ? 0.95 : 0.7)
        case .findOnPage: return browser ? key("Find on this page", Sym.find, "cmd+f", 0.95) : nil
        case .time: return told("It is \(clockTime(.current))", clockTime(.current), Sym.clock)
        case .date, .day: return told("It is \(dayText(.current))", dayText(.current), Sym.date)
        }
    }

    private func told(_ title: String, _ answer: String, _ symbol: String, _ sure: Double = 0.97) -> Cand {
        cand(title, symbol, sure, [("answer", ["text": title])], answer: answer, kind: .answer)
    }
    private func clockTime(_ z: TimeZone) -> String {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = z
        let d = cal.dateComponents([.hour, .minute], from: c.now)
        let h = d.hour ?? 0, m = d.minute ?? 0, mm = m < 10 ? "0\(m)" : "\(m)"
        return Lists.uses24h ? "\(h < 10 ? "0" : "")\(h):\(mm)" : "\((h + 11) % 12 + 1):\(mm) \(h < 12 ? "AM" : "PM")"
    }
    private func dayText(_ z: TimeZone) -> String {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = z
        let d = cal.dateComponents([.weekday, .day, .month, .year], from: c.now)
        let days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        return "\(days[((d.weekday ?? 1) - 1) % 7]) \(d.day ?? 1) \(months[((d.month ?? 1) - 1) % 12]) \(d.year ?? 0)"
    }

    // MARK: apps and sites

    private struct Found { var i: Int; var sure: Double; var whole: Bool }

    /// The apps a name can mean. One entry: it is that one. Several: it could be any of them.
    private func apps(_ w: [Word], running: Bool = false, slips: Bool = true) -> (found: [Found], exact: Bool) {
        let s = w.map(\.s).joined(separator: " ")
        let q = Name(s)
        guard !q.b.isEmpty else { return ([], false) }
        func allowed(_ i: Int) -> Bool { !running || c.apps[i].running }
        // The same app can be listed twice, as installed and as running.
        func merged(_ l: [Found]) -> [Found] {
            var out: [Found] = []
            for f in l {
                if let k = out.firstIndex(where: { let a = c.apps[$0.i], b = c.apps[f.i]; return a.bundle.isEmpty || b.bundle.isEmpty ? a.name == b.name : a.bundle == b.bundle }) {
                    if c.apps[f.i].running, !c.apps[out[k].i].running { out[k].i = f.i }
                } else { out.append(f) }
            }
            return out
        }
        func byNickname(_ key: String) -> Int? {
            for id in Lists.nicknames[key] ?? [] {
                if let i = c.apps.firstIndex(where: { ($0.running || !running) && ($0.bundle == id || $0.name == id) }) { return i }
            }
            return nil
        }
        if let i = byNickname(s) { return ([Found(i: i, sure: 0.97, whole: true)], true) }
        var exact: [Found] = [], partial: [(f: Found, rank: Int)] = []
        appNames.each { i, n in
            guard let f = fit(q, n), allowed(i) else { return }
            if f == .exact { exact.append(Found(i: i, sure: 0.96, whole: true)) }
            else { partial.append((Found(i: i, sure: 0.92, whole: false), f == .start ? 0 : 1)) }
        }
        exact = merged(exact)
        if !exact.isEmpty { return (exact, true) }
        if q.b.count >= 3, !Lists.generic.contains(s) {
            for n in Lists.nickNames where n.name.b.count >= 4 && fit(q, n.name.b) == .start { if let i = byNickname(n.key) { partial.append((Found(i: i, sure: 0.92, whole: false), 0)) } }
        }
        // Open apps first, then those whose name starts with it.
        partial.sort { a, b in
            let ra = c.apps[a.f.i].running, rb = c.apps[b.f.i].running
            return ra != rb ? ra : a.rank != b.rank ? a.rank < b.rank : c.apps[a.f.i].name.utf8.count < c.apps[b.f.i].name.utf8.count
        }
        var near = merged(partial.prefix(12).map(\.f))         // one letter fits half of all apps
        if near.isEmpty, slips, !q.real {
            appNames.each { i, n in if slipped(q, n), allowed(i) { near.append(Found(i: i, sure: 0.91, whole: false)) } }
            for n in Lists.nickNames where slipped(q, n.name.b) { if let i = byNickname(n.key) { near.append(Found(i: i, sure: 0.91, whole: false)) } }
            near = merged(near)
        }
        if q.b.count < 3 || Lists.startsGeneric(s) { near = near.map { Found(i: $0.i, sure: q.b.count < 2 ? 0.45 : 0.6, whole: false) } }
        else if near.count > 1 { near = near.map { Found(i: $0.i, sure: 0.8, whole: false) } }
        return (near, false)
    }

    /// The web address of a typed domain, with https in front. nil when it is a file name, an e-mail address or a word.
    private func address(_ w: Word) -> (url: String, done: Bool)? {
        guard !w.quoted, w.s.utf8.count >= 4, w.s.utf8.contains(46) else { return nil }
        var typed = String(text[w.from..<w.to]), sure = false
        let low = typed.lowercased()
        for p in ["https://", "http://"] where low.hasPrefix(p) { typed = String(typed.dropFirst(p.count)); sure = true }
        guard !typed.contains("@"), !typed.contains("\\"), !typed.contains(":") else { return nil }
        let host = typed.prefix { $0 != "/" && $0 != "?" && $0 != "#" }.lowercased()
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, let end = labels.last, labels.allSatisfy({ !$0.isEmpty && $0.utf8.count < 64 && $0.first != "-" && $0.last != "-" && $0.utf8.allSatisfy { ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 45 } }) else { return nil }
        if labels[0] == "www" { sure = true; if labels.count < 3 { return nil } }
        guard end.utf8.count >= 2, end.utf8.allSatisfy({ $0 >= 97 }), sure || Lists.domains.contains(String(end)) else { return nil }
        // ".co" is mostly the start of ".com" or ".co.uk".
        return ((low.hasPrefix("http://") ? "http://" : "https://") + typed, end != "co" || typed.contains("/"))
    }

    private func goTo(_ url: String, _ title: String, _ sure: Double, whole: Bool = true, site: Int? = nil) -> Cand {
        cand(title, Sym.web, sure, [("url", ["url": url])], whole: whole, kind: .url(site))
    }

    private static let openWords: [[String]] = [["open", "up"], ["open"], ["launch"], ["start", "up"], ["start"], ["run"], ["fire", "up"], ["bring", "up"], ["pull", "up"], ["switch", "over", "to"], ["switch", "to"], ["switch"], ["go", "to"], ["goto"],
                                                ["jump", "to"], ["take", "me", "to"], ["head", "to"], ["navigate", "to"], ["visit"], ["load"], ["show", "me"], ["show"], ["focus", "on"], ["focus"], ["activate"]]

    private func open(_ w: [Word], _ st: State) -> [Cand] {
        guard let (r, slips, head) = firstRest(w, Reader.openWords) else { return [] }
        let less = 0.03 * Double(slips), top = ["show", "load"].contains(head[0]) ? 0.85 : 1.0
        var name = dropArticles(r, my: true)
        // "open youtube in a new tab" is what opening it does anyway
        for tail in [["in", "a", "new", "tab"], ["in", "new", "tab"]] where name.count > tail.count && zip(tail, name.suffix(tail.count)).allSatisfy({ $0 == $1.s }) { name.removeLast(tail.count) }
        if name.isEmpty {
            guard r.isEmpty, head == ["open"] || head == ["switch", "to"] || head == ["launch"] else { return [] }
            return c.apps.indices.lazy.filter { c.apps[$0].running && c.apps[$0].name != st.app }.prefix(3).map { openApp($0, "Open", 0.4, whole: false) }
        }
        guard name.count <= 6 else { return [] }
        // "open youtube in chrome": the browser that was named, then the page
        if name.count >= 3, let k = name.lastIndex(where: { $0.s == "in" || $0.s == "with" }), k > 0, k < name.count - 1 {
            let b = apps(Array(name[(k + 1)...]))
            if b.exact, b.found.count == 1, State.kind(c.apps[b.found[0].i].name, c.apps[b.found[0].i].bundle) == .browser,
               let page = pages(Array(name[..<k])).first, page.g.sure >= Instant.enough {
                return [joined([openApp(b.found[0].i, "Open", 0.97, whole: true), page], min(page.g.sure, 0.94) - less)]
            }
            return []
        }
        if name.contains(where: { $0.comma }) && name.last?.comma != true { return [] }
        let verb = head[0] == "switch" || head[0] == "focus" ? "Switch to" : "Open"
        func look(_ n: [Word]) -> [Cand] {
            let s = n.map(\.s).joined(separator: " ")
            let a = apps(n), p = pages(n)
            var out: [Cand] = []
            if a.exact {
                out = a.found.map { openApp($0.i, verb, a.found.count > 1 ? 0.8 : $0.sure, whole: true) }
                // "settings" can also be the button on this page
                if Lists.sharedNames.contains(s), let b = control(n, st).first, b.fit == .exact { out = out.map { $0.capped(0.85) } + [press(b.c, 0.8)] }
                // "go to settings" is a place, and "start the music" is not the app.
                if head == ["go", "to"] || head == ["start"], Lists.sharedNames.contains(s) { out = out.map { $0.capped(0.85) } }
                return out + p.map { $0.capped(0.6) }
            }
            if let site = p.first, site.whole {
                // GitHub the site, or GitHub Desktop the app? Google Chrome is not what "google" means.
                let rival = a.found.filter { $0.sure >= 0.8 }
                let same = rival.first { c.apps[$0.i].name == site.g.title.dropFirst(5) }
                if let same { return [openApp(same.i, verb, 0.95, whole: true), site.capped(0.6)] }
                return s != "google" && !rival.isEmpty ? [site.capped(0.85)] + rival.map { openApp($0.i, verb, 0.8, whole: false) } : [site]
            }
            out = a.found.map { openApp($0.i, verb, head == ["go", "to"] ? min($0.sure, 0.85) : $0.sure, whole: false) } + p
            if let x = out.first, x.g.sure >= Instant.enough, let b = control(n, st).first, b.fit == .start || b.fit == .exact, Lists.clickable.contains(b.c.role) { out[0] = x.capped(0.85); out.append(press(b.c, 0.7, whole: false)) }
            return out
        }
        var out = look(name)
        if out.isEmpty, name.count > 1, ["app", "application", "website", "site", "program", "homepage"].contains(name.last?.s ?? "") { out = look(Array(name.dropLast())) }
        let vague = name.contains { Lists.vague.contains($0.s) && !$0.quoted }
        // Not after "switch", "start" or "run": "switch back" is not the button called Back.
        if out.isEmpty || vague, [["open"], ["open", "up"], ["go", "to"], ["goto"], ["switch", "to"], ["jump", "to"], ["show"], ["show", "me"]].contains(head) {
            // Something on the screen with exactly this name: a link, a tab, a menu.
            let b = control(name, st).filter { $0.fit == .exact }
            if b.count == 1, Lists.clickable.contains(b[0].c.role) { out.append(press(b[0].c, vague || top < 1 ? 0.8 : 0.91)) }
            out = vague ? out.map { $0.capped(0.8) } : out
        }
        return out.map { $0.capped(min(top, $0.g.sure - less)) }
    }

    private func openApp(_ i: Int, _ verb: String, _ sure: Double, whole: Bool) -> Cand {
        cand("\(verb) \(c.apps[i].name)", Sym.app, sure, [("open_app", ["name": c.apps[i].name])], whole: whole, kind: .open(i))
    }

    /// Sites and web addresses a name can mean.
    private func pages(_ n: [Word]) -> [Cand] {
        if n.count == 1, let a = address(n[0]) {
            // "Safari.app" and a site can look alike: an installed app of that name wins elsewhere.
            return [goTo(a.url, "Open \(short(a.url.replacingOccurrences(of: "https://", with: ""), 60))", a.done ? 0.96 : 0.85, site: Lists.sites.firstIndex { $0.home == a.url || $0.home == a.url.replacingOccurrences(of: "https://", with: "https://www.") })]
        }
        let s = n.map(\.s).joined(separator: " ")
        // One letter ("x") is also how the names of apps start.
        if let i = Lists.siteFor[s] { return [goTo(Lists.sites[i].home, "Open \(Lists.sites[i].title)", s.utf8.count == 1 ? 0.8 : 0.95, site: i)] }
        let q = Name(s)
        guard q.b.count >= 3 else { return [] }
        var hits: [Int] = [], sure = 0.92
        for x in Lists.siteNames where x.name.b.count > 3 && !hits.contains(x.site) && fit(q, x.name.b) == .start { hits.append(x.site) }
        if hits.isEmpty { sure = 0.91; for x in Lists.siteNames where !hits.contains(x.site) && x.name.b.count >= 5 && slipped(q, x.name.b) && x.name.parts.count == q.parts.count { hits.append(x.site) } }
        if hits.count > 1 { sure = 0.75 }
        if Lists.startsGeneric(s) { sure = min(sure, 0.6) }
        return hits.prefix(3).map { goTo(Lists.sites[$0].home, "Open \(Lists.sites[$0].title)", sure, whole: false, site: $0) }
    }

    private func quitOrHide(_ w: [Word], _ st: State) -> [Cand] {
        guard let (r, slips, head) = firstRest(w, [["quit"], ["exit"], ["close"], ["hide"], ["minimise"], ["minimize"]]) else { return [] }
        var name = dropArticles(r)
        if name.count > 1, name.last?.s == "app" { name.removeLast() }
        guard !name.isEmpty, name.count <= 5, !name.contains(where: { Lists.vague.contains($0.s) }) else { return [] }
        if Lists.generic.contains(name.map(\.s).joined(separator: " ")) { return [] }
        let a = apps(name, running: true)
        return a.found.prefix(3).map { f in
            let app = c.apps[f.i], sure = (a.exact && a.found.count > 1 ? 0.8 : f.sure) - 0.03 * Double(slips)
            func make(_ verb: String, _ symbol: String, _ keys: String, _ most: Double) -> Cand {
                cand("\(verb) \(app.name)", symbol, min(sure, most), [("key", ["keys": keys, "app": app.name])], whole: a.exact)
            }
            switch head[0] {
            case "hide": return make("Hide", Sym.hide, "cmd+h", 0.95)
            case "minimise", "minimize": return make("Minimise", Sym.minimise, "cmd+m", app.name == st.app ? 0.94 : 0.8)
            // Only apps that hold no work of the person's are quit without a second look.
            default: return make("Quit", Sym.quit, "cmd+q", Lists.safeToQuit.contains(app.bundle) ? 0.94 : 0.65)
            }
        }
    }

    // MARK: scrolling by a number, tabs by number

    private func scrollOrTab(_ w: [Word], _ st: State) -> [Cand] {
        if let (r, slips, h) = firstRest(w, [["scroll", "down"], ["scroll", "up"]]), r.count == 2, let n = number(r[0].s), n >= 1, n <= 50, n == n.rounded() {
            let unit = r[1].s, dir = h[1]
            let args: [String: Any]
            if ["page", "pages", "screens", "screen"].contains(unit) { args = ["pages": Int(n)] }
            else if ["line", "lines"].contains(unit) { args = ["amount": Int(n)] }
            else if ["time", "times"].contains(unit) { args = ["amount": Int(n) * 12] }
            else { return [] }
            return [roll("Scroll \(dir) \(Int(n)) \(unit)", dir, args, 0.95 - 0.03 * Double(slips))]
        }
        if st.kind == .browser, let (r, _, _) = firstRest(w, [["go", "to", "tab"], ["switch", "to", "tab"], ["open", "tab"], ["tab"]]), r.count == 1, let n = Int(r[0].s), n >= 1, n <= 8 {
            return [key("Go to tab \(n)", Sym.tabs, "cmd+\(n)", 0.94)]
        }
        return []
    }

    // MARK: searching

    /// How far free text can be trusted to be only that. 0: it holds another order, or a "but".
    private func plainness(_ q: [Word], explicit: Bool) -> Double {
        if q.isEmpty { return 0 }
        if q.count == 1, q[0].quoted { return q[0].open ? 0.85 : 1 }
        if q.allSatisfy({ Lists.vague.contains($0.s) || Lists.articles.contains($0.s) }) { return 0 }
        var sure = 1.0
        for (i, x) in q.enumerated() {
            if x.quoted { continue }
            if Lists.turns.contains(x.s) { return 0 }
            if !explicit, Lists.conditions.contains(x.s) { return 0 }
            if x.comma || x.s == "and" || x.s == "then" {
                var j = i + 1
                if x.s == "then" || (j < q.count && q[j].s == "then") { sure = min(sure, 0.8) }
                while j < q.count, Lists.fillers.contains(q[j].s) || q[j].s == "or" { j += 1 }
                if j < q.count {
                    if Lists.orders.contains(q[j].s) || Lists.orders.contains(q[j].fix) { return 0 }
                    // "… and pl": it may become "play"
                    if j == q.count - 1, Lists.orders.contains(where: { $0.hasPrefix(q[j].s) }) { sure = min(sure, 0.8) }
                } else if x.comma, i < q.count - 1 { sure = min(sure, 0.7) }
            }
            // Run-on orders without an "and": "… play it muted", "… open the first one"
            if i + 1 < q.count, i > 0, Lists.orders.contains(x.s) || Lists.orders.contains(x.fix) {
                let n = q[i + 1].s
                if ["it", "them", "this", "that", "me", "him", "her", "one", "first", "second", "third"].contains(n) { return 0 }
                if n == "the", i + 2 < q.count, ["first", "second", "third", "last", "top", "one", "result", "results", "next"].contains(q[i + 2].s) { return 0 }
            }
        }
        if let l = q.last, !l.quoted, Lists.dangling.contains(l.s) { sure = min(sure, 0.6) }
        return sure
    }

    /// Whether the words are what to search for, not a pointer to it ("this error", "her number", "in safari for cats").
    private func clearness(_ q: [Word]) -> Double {
        guard let f = q.first, let l = q.last else { return 0 }
        if !f.quoted, f.s == "that" || Lists.places.contains(f.s) { return 0.8 }
        if !l.quoted, l.s == "that" || l.s == "it" && q.count < 3 { return 0.8 }
        for (i, x) in q.enumerated() where !x.quoted { if Lists.pointing.contains(x.s) || (i > 0 && x.s == "which") { return 0.8 } }
        return 1
    }

    private func engine(_ w: ArraySlice<Word>) -> (site: Int, used: Int)? {
        for n in [2, 1] where w.count >= n {
            if w.prefix(n).contains(where: { $0.quoted }) { continue }
            let s = w.prefix(n).map(\.s).joined(separator: " ")
            if let i = Lists.siteFor[s], Lists.sites[i].search != nil { return (i, n) }
            if ["web", "internet", "online"].contains(s) { return (1, n) }
            // One slip in a long name: "yotube"
            if n == 1, s.utf8.count >= 5 {
                let q = Name(s)
                if let x = Lists.siteNames.first(where: { $0.name.b.count >= 6 && $0.name.parts.count == 1 && Lists.sites[$0.site].search != nil && slipped(q, $0.name.b) }) { return (x.site, 1) }
            }
        }
        return nil
    }

    private func onSite(_ i: Int, _ query: [Word], _ sure: Double, whole: Bool = true) -> [Cand] {
        var q = query
        while q.count > 1, let l = q.last, !l.quoted, Lists.politeEndings.contains(l.s) { q.removeLast() }
        var plain = min(plainness(q, explicit: true), clearness(q))
        if q.first?.s == "my" { plain = min(plain, 0.85) }
        guard plain > 0, let base = Lists.sites[i].search else { return [] }
        // "search google for the invoice in my email" is not for Google.
        for (k, x) in q.enumerated() where x.s == "my" && !x.quoted { if k + 1 < q.count, Lists.ownThings.contains(q[k + 1].s) { return [] } }
        let t = raw(q)
        let coded = t.addingPercentEncoding(withAllowedCharacters: Reader.queryChars) ?? ""
        guard !coded.isEmpty else { return [] }
        return [cand("Search \(Lists.sites[i].title) for \(short(t))", Sym.search, min(sure, plain), [("url", ["url": base + coded])], whole: whole, kind: .find(i))]
    }
    private static let queryChars = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")

    /// The site the front page belongs to, by the window's title ("lofi - YouTube - Google Chrome").
    private func siteInTitle(_ st: State) -> Int? {
        guard st.kind == .browser, !st.window.isEmpty else { return nil }
        let t = st.window.replacingOccurrences(of: " — ", with: " - ").replacingOccurrences(of: " – ", with: " - ").replacingOccurrences(of: " | ", with: " - ")
        for seg in t.components(separatedBy: " - ").reversed().prefix(4) {
            let s = seg.lowercased().trimmingCharacters(in: .whitespaces)
            if let i = Lists.siteFor[s], s != "x" { return i }
        }
        return nil
    }

    private func search(_ all: [Word], _ st: State) -> [Cand] {
        // "google …" and "youtube …"
        if let e = engine(all[...]), all.count > e.used {
            var q = Array(all[e.used...])
            if q[0].s == "for" { q.removeFirst() }
            if e.site == 1, all[0].s == "google" {
                // "google ma": it may become "google maps"
                let s = all.map(\.s).joined(separator: " ")
                let becoming = Lists.siteNames.contains { $0.key.hasPrefix(s) && $0.key.count > 6 }
                return onSite(1, q, becoming ? 0.7 : 0.96)
            }
            return onSite(e.site, q, 0.8).filter { _ in !["maps", "drive", "wiki"].contains(all[0].s) }
        }
        guard let (r, slips, head) = firstRest(all, [["search", "up"], ["search"], ["look", "up"], ["lookup"], ["look", "for"], ["find"]]) else {
            return directions(all)
        }
        let less = 0.03 * Double(slips)
        var w = r
        // Where to search, said first: "search (on) youtube for lofi"
        var h = w[...]
        while let f = h.first, ["on", "in", "the", "through", "across"].contains(f.s), !f.quoted { h = h.dropFirst() }
        if head != ["look", "for"], let e = engine(h) {
            let q = Array(h.dropFirst(e.used))
            if q.isEmpty { return [] }
            if q[0].s == "for" { return q.count > 1 ? onSite(e.site, Array(q.dropFirst()), 0.96 - less) : [] }
            if h.count == w.count, "for".hasPrefix(q[0].s), q.count == 1 { return [] }
            if h.count == w.count || ["web", "internet"].contains(h.first?.s ?? "") { return onSite(e.site, q, (e.site == 0 ? 0.92 : 0.8) - less) }
        }
        let said = w.first?.s == "for"
        var unclear = false
        if said { w.removeFirst() }
        while w.count > 1, let l = w.last, !l.quoted, Lists.politeEndings.contains(l.s) { w.removeLast() }
        if w.count > 2, w[w.count - 1].s == "me", w[w.count - 2].s == "for" { w.removeLast(2) }
        // "find me a video on youtube": it is Claude who should pick one.
        guard let first = w.first, first.quoted || first.s != "me" else { return [] }
        if !said {
            // "search spotify for drake", "search downloads": in an app or in one's own things, not on the web
            if w.allSatisfy({ Lists.ownThings.contains($0.s) }) { return [] }
            if let k = w.firstIndex(where: { $0.s == "for" && !$0.quoted }), k > 0, k <= 3 { return [] }
            // … and these may still become that: "search in yout", "search finder", "search dow"
            if w.count == 1, !w[0].quoted, !apps(w, slips: false).found.isEmpty || Lists.ownThings.contains(where: { $0.hasPrefix(w[0].s) }) || Lists.vague.contains(where: { $0.hasPrefix(w[0].s) }) { unclear = true }
        }

        // "search for lofi on youtube play the first one": what follows the site is another order.
        for k in w.indices.dropLast() where k > 0 && !w[k].quoted && ["on", "in"].contains(w[k].s) {
            if let e = engine(w[(k + 1)...]), k + 1 + e.used < w.count, Lists.siteFor[w[k + 1].s] != nil { return [] }
        }
        // Where to search, said last: "search for lofi on youtube"
        if w.count >= 3, let k = w.lastIndex(where: { !$0.quoted && ["on", "in", "at", "using", "with", "from", "inside", "within"].contains($0.s) }), k > 0, k < w.count - 1 {
            var tail = w[(k + 1)...]
            while tail.count > 1, let f = tail.first, Lists.articles.contains(f.s) { tail = tail.dropFirst() }
            let query = Array(w[..<k])
            if let e = engine(tail), e.used == tail.count { return onSite(e.site, query, 0.95 - less) }
            if tail.last?.s == "page", tail.count == 1 || (tail.count == 2 && ["this", "current"].contains(tail.first?.s ?? "")) { return findHere(query, st, less) }
            if tail.count == 1, let t = tail.first, w[k].s == "on" {
                // A site that is still being typed: "… on yout"
                let q = Name(t.s)
                let hits = Set(Lists.siteNames.filter { Lists.sites[$0.site].search != nil && $0.name.b.count > 3 && fit(q, $0.name.b) == .start }.map(\.site))
                if let i = hits.first { return onSite(i, query, hits.count == 1 && q.b.count >= 3 ? 0.91 : 0.7, whole: false) }
            }
            // In the person's own things, or in an app: not a web search.
            if Lists.ownThings.contains(w[k + 1].s) || tail.contains(where: { Lists.ownThings.contains($0.s) && $0.s != "the" }) { return [] }
            let place = apps(Array(tail), slips: false)
            if place.exact { return [] }
            // "in ma": it may become "in mail"
            if tail.count == 1, let t = tail.first?.s, !place.found.isEmpty || Lists.ownThings.contains(where: { $0.hasPrefix(t) }) { unclear = true }
        }
        guard head != ["find"], head != ["look", "for"], !isJoint(w[0]) else { return [] }
        if w.contains(where: { $0.s == "my" && !$0.quoted }) { return [] }
        let plain = plainness(w, explicit: false)
        guard plain > 0 else { return [] }
        let t = raw(w), s = w.map(\.s).joined(separator: " ")
        var most = 0.94 - less
        // "search you": the name of the site is still being typed, and "search youtube" waits for what to look for.
        if !said {
            let q = Name(s), bare = s.hasPrefix("the ") ? String(s.dropFirst(4)) : s
            if "for".hasPrefix(s) || ["web", "internet"].contains(where: { $0.hasPrefix(bare) }) || Lists.siteNames.contains(where: { $0.key.hasPrefix(s) || (q.parts.count == 1 && q.b.count > 2 && near(q.b, Array($0.name.b.prefix(q.b.count)))) }) { most = min(most, 0.7) }
        }
        // "the invoice" is one the person has, "the best pizza" is not.
        if w.count > 1, w[0].s == "the", !["best", "nearest", "closest", "cheapest", "latest", "most", "biggest", "weather", "news"].contains(w[1].s),
           w.count < 3 || !["meaning", "definition", "population", "capital", "price"].contains(w[1].s) { most = min(most, 0.8) }
        if w.count > 1, let l = w.last, !l.quoted, l.s.utf8.count == 1, l.s.utf8.first.map({ $0 >= 97 }) ?? false { most = min(most, 0.85) }
        if w.count > 12 || unclear { most = min(most, 0.8) }
        most = min(most, plain, clearness(w))

        if let i = st.site, Lists.sites[i].search != nil { return onSite(i, w, most) }
        if st.newTab { return onSite(1, w, most) }
        // "open gmail and search for acme" means Gmail, and how to search there is not known here.
        if st.moving, !st.opening { return onSite(1, w, min(most, 0.6)) }
        if st.changed { most = min(most, 0.8) }
        if st.moving, st.kind != .browser { return [] }
        let site = siteInTitle(st)
        if site == nil || site != 1, let f = searchField(st) {
            let here = site.map { Lists.sites[$0].title } ?? (st.kind == .browser ? "this site" : st.app.isEmpty ? "here" : st.app)
            var args: [String: Any] = ["id": f.id, "text": t, "replace": true]
            if !(st.kind == .messaging || st.kind == .call) { args["enter"] = true }       // Return there can open or send
            return [cand("Search \(here) for \(short(t))", Sym.search, min(most, 0.92), [("type", args)], target: f, kind: .free)]
                + onSite(1, w, 0.6)
        }
        if let site, Lists.sites[site].search != nil { return onSite(site, w, most) }
        if let site, site != 1 { return onSite(1, w, min(most, 0.8)) }
        // Outside a browser "search for" may mean this app's own things.
        return onSite(1, w, st.kind == .browser ? most : min(most, 0.85))
    }

    private func directions(_ w: [Word]) -> [Cand] {
        guard let (r, slips, _) = firstRest(w, [["directions", "to"], ["get", "directions", "to"], ["show", "me", "directions", "to"]]), !r.isEmpty else { return [] }
        let plain = plainness(r, explicit: false), t = raw(r)
        guard plain > 0, !r.contains(where: { ["my", "from", "home", "work"].contains($0.s) }), let q = t.addingPercentEncoding(withAllowedCharacters: Reader.queryChars) else { return [] }
        return [cand("Get directions to \(short(t))", Sym.web, min(plain, 0.92 - 0.03 * Double(slips)), [("url", ["url": "https://www.google.com/maps/dir/?api=1&destination=" + q])], kind: .url(nil))]
    }

    private func findHere(_ q: [Word], _ st: State, _ less: Double) -> [Cand] {
        let plain = plainness(q, explicit: true), t = raw(q)
        guard plain > 0, st.kind == .browser else { return [] }
        return [cand("Find “\(short(t))” on this page", Sym.find, min(plain, 0.93 - less), [("key", ["keys": "cmd+f"]), ("wait", ["timeout_ms": 400]), ("type", ["text": t])], kind: .free)]
    }

    private static let searchWord = Name("search")
    private func searchField(_ st: State) -> InstantControl? {
        guard !st.controls.isEmpty else { return nil }
        var hit: InstantControl?
        var several = false
        labels.each { i, n in
            guard fit(Reader.searchWord, n) != nil else { return }
            let x = c.controls[i], l = x.label.lowercased()
            // Not the address bar: "Address and search bar", in Safari "smart search field", "Search or enter website name".
            guard Lists.fields.contains(x.role), x.role != "AXTextArea", solid(x.frame), !l.contains("address"), !l.contains("smart search"), !l.contains("or type"), !l.contains("or enter"), !l.contains("replace") else { return }
            if let h = hit { if !same(h, x) { several = true } } else { hit = x }
        }
        return several ? nil : hit
    }

    // MARK: controls on the screen

    private struct Hit { let c: InstantControl; let fit: Fit }

    /// Two entries for one thing on the screen: a link and the text inside it.
    private func same(_ a: InstantControl, _ b: InstantControl) -> Bool {
        a.id == b.id || a.frame.insetBy(dx: -2, dy: -2).contains(b.frame) || b.frame.insetBy(dx: -2, dy: -2).contains(a.frame)
    }

    /// A frame a ring can be drawn around. Web pages also report empty, endless and broken ones.
    private func solid(_ f: CGRect) -> Bool { f.width >= 1 && f.height >= 1 && f.width < 1e5 && f.height < 1e5 && f.minX.isFinite && f.minY.isFinite }

    /// The controls a name fits, only those of the best kind of fit.
    private func control(_ w: [Word], _ st: State, roles: Set<String>? = nil) -> [Hit] {
        let q = Name(w.map(\.s).joined(separator: " "))
        guard !q.b.isEmpty, !st.controls.isEmpty else { return [] }
        var hits: [Hit] = [], best = Fit.typo.rawValue
        func consider(_ x: InstantControl, _ f: Fit) {
            if f.rawValue < best { hits.removeAll(); best = f.rawValue }
            guard f.rawValue == best, hits.count < 40 else { return }
            if let k = hits.firstIndex(where: { same($0.c, x) }) {
                if Lists.clickable.contains(x.role), !Lists.clickable.contains(hits[k].c.role) { hits[k] = Hit(c: x, fit: f) }
            } else { hits.append(Hit(c: x, fit: f)) }
        }
        func usable(_ x: InstantControl) -> Bool { !x.label.isEmpty && solid(x.frame) && x.role != "AXSecureTextField" && (roles?.contains(x.role) ?? !(x.role == "AXWindow" || x.role == "AXWebArea" || x.role == "AXGroup")) }
        labels.each { i, n in if let f = fit(q, n), f.rawValue <= best, usable(c.controls[i]) { consider(c.controls[i], f) } }
        if hits.isEmpty, !q.real { labels.each { i, n in if n.count <= 60, slipped(q, n), usable(c.controls[i]) { consider(c.controls[i], .typo) } } }
        return hits
    }

    private func risky(_ label: String) -> Bool {
        var b: [UInt8] = []
        fold(label, into: &b, limit: 200)
        // Greek, Russian, Hebrew, Arabic, Indian and East Asian letters: the list below cannot tell what such a button does.
        if b.contains(where: { (0xCE...0xE1).contains($0) || (0xE3...0xED).contains($0) }) { return true }
        return b.split(separator: 32).contains { Lists.risky.contains(String(decoding: $0, as: UTF8.self)) }
    }

    private func press(_ x: InstantControl, _ sure: Double, whole: Bool = true, verb: String = "Click", extra: [String: Any] = [:], spoken: Bool = false) -> Cand {
        let args = extra.merging(["id": x.id]) { a, _ in a }
        return cand("\(verb) \(short(x.label, 40))", Sym.click, risky(x.label) && !spoken ? min(sure, 0.8) : sure, [("click", args)], target: x, whole: whole, kind: .click)
    }

    private func click(_ w: [Word], _ st: State) -> [Cand] {
        let heads: [[String]] = [["double", "click", "on"], ["double", "click"], ["doubleclick"], ["right", "click", "on"], ["right", "click"], ["click", "on"], ["click"], ["press", "on"], ["press"], ["tap", "on"], ["tap"], ["hit"], ["push"], ["select"], ["choose"]]
        guard let (r, slips, head) = firstRest(w, heads) else { return [] }
        let name = dropArticles(r)
        guard !name.isEmpty, name.count <= 9 else { return [] }
        var verb = "Click", extra: [String: Any] = [:]
        if head[0].hasPrefix("double") { verb = "Double-click"; extra = ["count": 2] }
        if head[0] == "right" { verb = "Right-click"; extra = ["button": "right"] }
        let less = 0.03 * Double(slips)
        // "press com" is on its way to "press command s"
        let maybeKey = ["press", "hit", "push", "tap"].contains(head[0]) && name.count == 1 && (Reader.modifiers.keys.contains { $0.hasPrefix(name[0].s) } || Reader.named.keys.contains { $0.hasPrefix(name[0].s) })
        var most = maybeKey ? 0.8 : head[0] == "select" || head[0] == "choose" ? 0.88 : 1.0
        let letters = name.reduce(0) { $0 + $1.s.utf8.count }
        var hits = control(name, st)
        // "the search button": Search, but only among buttons
        if hits.first?.fit != .exact, name.count > 1, let kind = name.last, !kind.quoted, let roles = Lists.kinds[kind.s] ?? Lists.kinds[kind.fix] {
            var k = Array(name.dropLast())
            if k.count > 1, ["text", "input"].contains(k.last?.s ?? "") { k.removeLast() }
            let typed = control(k, st, roles: roles)
            if !typed.isEmpty { hits = typed }
            else if hits.isEmpty { hits = control(k, st); most = min(most, 0.85) }
        }
        if hits.count > 1, hits[0].fit == .exact || (hits[0].fit == .start && letters >= 3) {
            // A button and a text that both fit: the button is meant.
            let pressable = hits.filter { Lists.clickable.contains($0.c.role) }
            if pressable.count == 1, hits.allSatisfy({ Lists.clickable.contains($0.c.role) || $0.c.role == "AXStaticText" || $0.c.role == "AXImage" }) { hits = pressable }
        }
        // "the third one", "3": what that is depends on how one counts
        let plainName = name.count == 1 && ["next", "previous", "all", "here", "top"].contains(name[0].s) && hits.first?.fit == .exact
        if !plainName, name.contains(where: { !$0.quoted && (Lists.vague.contains($0.s) || Double($0.s) != nil) }) { most = min(most, 0.8); if hits.first?.fit != .exact { return [] } }
        let sorted = hits.sorted { a, b in
            let pa = Lists.clickable.contains(a.c.role), pb = Lists.clickable.contains(b.c.role)
            return pa != pb ? pa : a.c.label.utf8.count < b.c.label.utf8.count
        }
        return sorted.prefix(4).map { h in
            var s: Double
            switch h.fit { case .exact: s = 0.97; case .start: s = letters >= 3 ? 0.93 : 0.6; case .inside: s = 0.85; case .typo: s = 0.91 }
            if hits.count > 1 { s = min(s, 0.75) }
            // A long text that only starts like this is probably not a button's name.
            if h.fit == .start, h.c.label.utf8.count > 60 { s = min(s, 0.85) }
            // "click delete item", and that is what the button is called: nothing is left to guess. What needs a yes is asked for as always.
            return press(h.c, min(s, most) - less, whole: h.fit == .exact, verb: verb, extra: extra, spoken: h.fit == .exact && slips == 0)
        }
    }

    // MARK: keys

    private static let modifiers: [String: String] = ["cmd": "cmd", "command": "cmd", "comand": "cmd", "⌘": "cmd", "shift": "shift", "⇧": "shift", "alt": "alt", "option": "alt", "opt": "alt", "⌥": "alt", "ctrl": "ctrl", "control": "ctrl", "ctl": "ctrl", "⌃": "ctrl", "fn": "fn"]
    private static let named: [String: String] = {
        var m = ["enter": "return", "return": "return", "esc": "escape", "escape": "escape", "tab": "tab", "space": "space", "spacebar": "space", "delete": "delete", "backspace": "delete", "del": "delete",
                 "up": "up", "down": "down", "left": "left", "right": "right", "home": "home", "end": "end", "pageup": "pageup", "pagedown": "pagedown", "plus": "=", "minus": "-", "comma": ",", "period": ".", "slash": "/"]
        for i in 1...12 { m["f\(i)"] = "f\(i)" }
        return m
    }()

    /// "cmd shift t", "cmd+s", "up arrow", "tab 3 times" as a key of the app's `key` step.
    private func combo(_ w: [Word]) -> (keys: String, name: String, times: Int, single: Bool, modified: Bool)? {
        var t: [String] = []
        for x in w {
            if x.quoted { return nil }
            let s = x.fix
            if s.utf8.count > 1, s.contains("+") || (s.contains("-") && Reader.modifiers[String(s.prefix { $0 != "-" })] != nil) {
                let p = s.split(omittingEmptySubsequences: true) { $0 == "+" || $0 == "-" }.map(String.init)
                t += p
                if s.hasSuffix("++") { t.append("plus") } else if s.hasSuffix("+") { return nil } else if s.hasSuffix("+-") { t.append("minus") }
            } else { t.append(s) }
        }
        var times = 1, spelled = false
        if t.count > 2, ["times", "time"].contains(t[t.count - 1]), let n = number(t[t.count - 2]), n >= 1, n <= 20 { times = Int(n); t.removeLast(2) }
        else if t.count > 1, t.last == "twice" { times = 2; t.removeLast() }
        if t.count > 1, t.last == "key" || t.last == "button" || t.last == "keys" { t.removeLast(); spelled = true }
        if t.count > 1, t.last == "arrow" { t.removeLast(); guard ["up", "down", "left", "right"].contains(t.last ?? "") else { return nil } }
        if t.count > 1, t[t.count - 2] == "arrow" { t.remove(at: t.count - 2) }
        if t.count > 1, t[t.count - 2] == "page", ["up", "down"].contains(t[t.count - 1]) { let d = t.removeLast(); t[t.count - 1] = "page" + d }
        if t.count > 1, t[t.count - 2] == "space", t.last == "bar" { t.removeLast() }
        guard let last = t.popLast(), t.count <= 3 else { return nil }
        var mods: [String] = []
        for m in t { guard let k = Reader.modifiers[m], !mods.contains(k) else { return nil }; mods.append(k) }
        let key: String
        if let k = Reader.named[last] { key = k } else if last.count == 1, last.utf8.first.map({ $0 > 32 && $0 < 127 }) ?? false { key = last } else { return nil }
        let order = ["ctrl", "alt", "shift", "cmd"].filter(mods.contains) + (mods.contains("fn") ? ["fn"] : [])
        let nice = (order + [key]).map { ["cmd": "⌘", "shift": "⇧", "alt": "⌥", "ctrl": "⌃"][$0] ?? ($0.count == 1 ? $0.uppercased() : $0.prefix(1).uppercased() + $0.dropFirst()) }
        return ((order + [key]).joined(separator: "+"), nice.joined(separator: order.isEmpty ? "" : " "), times, Reader.named[last] == nil && mods.isEmpty && !spelled, !mods.isEmpty)
    }

    /// Keys that can send, delete, quit, log out, or that belong to Claude9 itself.
    private func keySure(_ k: String, _ st: State) -> Double {
        let p = Set(k.split(separator: "+").map(String.init))
        if p.contains("delete") || p.contains("forwarddelete") { return 0.7 }
        if p.contains("return") { return p.count > 1 || st.returnSends ? 0.75 : 0.93 }
        if p.contains("cmd"), p.contains("q") || p.contains("escape") { return 0.7 }
        if p.contains("cmd"), p.contains("shift"), p.contains("d") { return 0.7 }
        if p.contains("cmd"), p.contains("w"), p.count > 2 { return 0.7 }       // every tab, or every window
        if p.contains("cmd"), p.contains("d") || p.contains(".") || p.contains("e") || p.contains("space") { return 0.8 }
        if p.contains("ctrl"), p.contains("space") || (st.kind == .terminal) { return 0.7 }
        if p.contains("cmd"), p.contains("w"), st.kind == .terminal || st.kind == .editor { return 0.8 }
        return 0.95
    }

    private func press(_ w: [Word], _ st: State) -> [Cand] {
        let h = firstRest(w, [["press", "on"], ["press"], ["hit"], ["push"], ["tap"]])
        let r = h.map { dropArticles($0.words) } ?? w
        guard !r.isEmpty, r.count <= 7 else { return [] }
        if h != nil, r.count == 1, ["play", "pause"].contains(r[0].fix), control(r, st).first?.fit != .exact { return [media(r[0].fix == "play" ? "Play" : "Pause", Sym.play, "playpause", 0.92)] }
        guard let k = combo(r), h != nil || k.modified else { return [] }
        var sure = min(keySure(k.keys, st), 0.96 - 0.03 * Double(h?.slips ?? 0))
        // "press s" is how "press send" starts; and a button on the screen may be called Home or Tab.
        if k.single || (r.count == 1 && Reader.modifiers.keys.contains { $0.count > r[0].s.count && $0.hasPrefix(r[0].s) }) { sure = min(sure, 0.8) }
        if !k.modified, control(r, st).first?.fit == .exact { sure = min(sure, 0.8) }
        var args: [String: Any] = ["keys": k.keys]
        if k.times > 1 { args["repeat"] = k.times }
        return [cand("Press \(k.name)" + (k.times > 1 ? " \(k.times) times" : ""), Sym.key, sure, [("key", args)])]
    }

    // MARK: typing

    private static let notLiteral: Set<String> = ["a", "an", "up", "out", "me", "my", "it", "this", "that", "in", "into", "as", "about", "something", "anything", "some", "your", "his", "her", "their", "our", "the", "all", "everything", "whatever", "what", "another", "same", "down", "for", "to", "of", "like", "back", "again", "faster", "over", "exactly", "numbers", "alphabet", "today", "todays", "date", "name"]
    private static let creative: Set<String> = ["poem", "email", "mail", "letter", "essay", "story", "message", "reply", "response", "summary", "paragraph", "article", "note", "list", "answer", "password", "passcode", "pin", "cvv", "code", "address", "report", "script", "blog", "caption", "tweet", "post", "song", "lyrics", "speech", "joke", "bio", "text",
                                                "paragraphs", "sentence", "sentences", "instructions", "steps", "html", "css", "json", "sql", "python", "javascript", "function", "query", "formula", "title", "headline", "heading", "subject", "spelling", "translation", "wishes", "notes", "ideas", "greeting",
                                                "signature", "description", "intro", "introduction", "conclusion", "explanation", "definition", "question", "questions", "comment", "line", "lines", "word", "words", "letters", "characters", "digits", "emails", "stories", "jokes", "date", "time", "number", "username",
                                                "phone", "lorem", "placeholder", "dummy", "random", "sample", "example", "current", "tomorrows", "yesterdays", "correct", "correction", "better", "version", "total", "result", "link", "url", "command", "quote", "recipe", "review", "invitation", "translated"]
    /// Words after the text that can say where or how to type it, or that another key should follow.
    private static let manner: Set<String> = Lists.places.union(["after", "before", "behind", "next", "instead", "for", "about", "of", "backwards", "slowly", "quickly", "enter", "return", "submit", "press", "hit", "send", "click", "tab", "caps", "uppercase", "lowercase", "capitals", "bold", "italics", "twice", "times"])

    private func type(_ w: [Word], _ st: State) -> [Cand] {
        guard let (r, slips, head) = firstRest(w, [["type", "in"], ["type"], ["write"], ["enter"], ["input"], ["type", "out"]]), !r.isEmpty else { return [] }
        let less = 0.03 * Double(slips)
        func into(_ q: String, _ f: InstantControl?, _ sure: Double) -> Cand {
            var args: [String: Any] = ["text": q]
            if let f { args["id"] = f.id; args["label"] = f.label }
            return cand("Type “\(short(q))”" + (f.map { " in \(short($0.label, 30))" } ?? ""), Sym.type, sure - less, [("type", args)], target: f, kind: .free)
        }
        func field(_ t: ArraySlice<Word>) -> InstantControl? {
            var n = dropArticles(Array(t))
            // "the search field": Search. But a field may be called "Address Field".
            if n.count > 1, n.count <= 5, case let whole = control(n, st, roles: Lists.fields), whole.count == 1, whole[0].fit == .exact { return whole[0].c }
            if n.count > 1, ["box", "field", "bar", "input"].contains(n.last?.s ?? "") { n.removeLast() }
            guard !n.isEmpty, n.count <= 5 else { return nil }
            let hits = control(n, st, roles: Lists.fields)
            return hits.count == 1 && hits[0].fit != .inside ? hits[0].c : nil
        }
        // Digits as long as a card number are not typed from here.
        if raw(r).filter(\.isNumber).count >= 12 { return [] }
        if r[0].quoted {
            let q = r[0].s
            if r.count == 1 { return [into(q, nil, r[0].open ? 0.8 : 0.97)] }
            guard ["in", "into"].contains(r[1].s), let f = field(r[2...]) else { return [] }
            return [into(q, f, 0.95)]
        }
        guard head[0] == "type", head.count == 1 else { return [] }       // "write hello" may ask for something to be written
        // "type hello in the search box"
        if let k = r.lastIndex(where: { ["in", "into"].contains($0.s) }), k > 0, k < r.count - 1 {
            let words = Array(r[..<k])
            if let f = field(r[(k + 1)...]), literal(words) > 0 { return [into(raw(words), f, min(0.93, literal(words)))] }
            if k + 1 < r.count, ["the", "my", "this", "that", "a", "here"].contains(r[k + 1].s) { return [] }
        }
        let sure = literal(r)
        return sure > 0 ? [into(raw(r), nil, min(0.95, sure))] : []
    }

    /// Whether the words after "type" are the text itself, not a description of it.
    private func literal(_ r: [Word]) -> Double {
        if r.isEmpty || Reader.notLiteral.contains(r[0].s) || r.contains(where: { Reader.creative.contains($0.s) && !$0.quoted }) { return 0 }
        var sure = plainness(r, explicit: false)
        if sure == 0 { return 0 }
        if r.dropFirst().contains(where: { !$0.quoted && Reader.manner.contains($0.s) }) { sure = min(sure, 0.85) }
        let digits = raw(r).filter(\.isNumber).count
        if let l = r.last?.s, l == "times" || l == "twice" || l == "again" { return 0 }
        // "type hi in whatsapp": the text is "hi", and it goes to another app
        for k in r.indices.dropFirst().dropLast() where ["in", "into", "on"].contains(r[k].s) && r.count - k <= 4 {
            let a = apps(Array(r[(k + 1)...]), slips: false)
            if a.exact { return 0 }
            if !a.found.isEmpty { sure = min(sure, 0.8) }
        }
        // "type hi to john": the text is "hi", and it is for somebody
        if r.count >= 2, ["to", "for", "with", "at"].contains(r[r.count - 2].s) { return 0 }
        if let l = r.last, Lists.politeEndings.contains(l.s) || ["now", "here", "there"].contains(l.s) && r.count > 2 { sure = min(sure, 0.85) }
        if r.count > 25 || digits >= 8 { sure = min(sure, 0.85) }
        // Words that are still being typed: "hello in t", "som", "u"
        if let l = r.last?.s {
            if l.utf8.count == 1, l.utf8.first.map({ $0 >= 97 }) ?? false { sure = min(sure, 0.85) }
            if r.count >= 2, ["in", "into", "on"].contains(r[r.count - 2].s), l.utf8.count <= 3 { sure = min(sure, 0.8) }
            if r.count == 1, l.utf8.count >= 2, Reader.notLiteral.contains(where: { $0.hasPrefix(l) }) || Reader.creative.contains(where: { $0.hasPrefix(l) }) { sure = min(sure, 0.8) }
        }
        return sure
    }

    // MARK: only a name

    /// The command before this one was for Claude, so a name alone may be the answer to a question or a correction
    /// ("write an email to anna", then "outlook").
    private var talking: Bool {
        guard let last = c.recent.first else { return false }
        var e = c
        e.recent = []
        return (Instant.guesses(last, e).first?.sure ?? 0) < Instant.enough
    }

    /// `more`: it began with "also", "now" or "then", so it goes on from what was said before.
    private func bare(_ w: [Word], _ st: State, more: Bool) -> [Cand] {
        let out = names(w, st)
        return !st.opening && out.contains(where: { $0.g.sure >= Instant.enough }) && (more || talking) ? out.map { $0.capped(0.85) } : out
    }

    private func names(_ w: [Word], _ st: State) -> [Cand] {
        guard w.count <= 4, !w.contains(where: { $0.quoted || ($0.comma && w.count > 1) }), !w.isEmpty else { return [] }
        let s = w.map(\.s).joined(separator: " ")
        guard s.utf8.count >= 2, !(w.count == 1 && (Lists.vague.contains(s) || s == "no" || s == "yes")) else { return [] }
        if w.count == 1, let a = address(w[0]) {
            // "stop.it", "thanks.so": two sentences without a space between them.
            let word = ["it", "so", "me", "in", "no", "at", "be", "us"].contains { w[0].s.hasSuffix("." + $0) } && !w[0].s.hasPrefix("www.") && !w[0].s.contains("/")
            return [goTo(a.url, "Open \(short(a.url.replacingOccurrences(of: "https://", with: ""), 60))", a.done && !word ? 0.95 : 0.8)]
        }
        var out: [Cand] = []
        let a = apps(w)
        for f in a.found.prefix(3) {
            let sure = a.exact && a.found.count == 1 ? (Lists.bareGeneric.contains(s) && !st.opening ? 0.85 : 0.93) : 0.6
            if a.exact || s.utf8.count >= 2, !Lists.real.contains(s) || a.exact { out.append(openApp(f.i, "Open", sure, whole: a.exact)) }
        }
        if !a.exact { for p in pages(w).prefix(2) where p.whole || (s.utf8.count >= 3 && !Lists.real.contains(s)) { out.append(p.capped(p.whole ? (Lists.bareGeneric.contains(s) ? 0.85 : 0.92) : 0.6)) } }
        // The name of something on the screen: shown with its ring, but a name is not yet an order.
        if s.utf8.count >= 3, !a.exact, let b = Optional(control(w, st)), b.count == 1, b[0].fit == .exact || (b[0].fit == .start && Lists.clickable.contains(b[0].c.role)) {
            out.append(press(b[0].c, b[0].fit == .exact ? 0.8 : 0.65, whole: false))
        }
        return out
    }

    // MARK: timers

    private func number(_ s: String) -> Double? {
        if let f = s.utf8.first, (f >= 48 && f <= 57) || f == 46 { return s.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || $0 == 46 } ? Double(s) : nil }
        return Lists.numbers[s]
    }
    private func seconds(_ unit: String) -> Double? {
        if unit.isEmpty { return nil }
        if "minutes".hasPrefix(unit) || unit == "mins" || unit == "minuets" || unit == "minuts" { return 60 }
        if "seconds".hasPrefix(unit) || unit == "secs" { return 1 }
        if "hours".hasPrefix(unit) || unit == "hr" || unit == "hrs" { return 3600 }
        return nil
    }

    /// A length of time from word `i` on: "10 min", "1h30", "an hour and a half", "twenty five minutes".
    private func duration(_ w: [Word], _ start: Int) -> (seconds: Double, next: Int, unit: Bool)? {
        var i = start, total = 0.0, last = 0.0, any = false, unitSeen = false      // last: the unit before, and the next one must be smaller
        while i < w.count {
            var j = i
            if any, w[j].s == "and", j + 1 < w.count { j += 1 }
            if any, w[j].s == "a", j + 1 < w.count, w[j + 1].s == "half", last > 0 { total += last / 2; i = j + 2; continue }
            if w[j].s == "half", j + 2 < w.count, ["a", "an"].contains(w[j + 1].s), let u = seconds(w[j + 2].fix) { total += u / 2; i = j + 3; any = true; unitSeen = true; last = 0; continue }
            let s = w[j].s
            // "1h30", "90s", "10min"
            if let f = s.utf8.first, f >= 48, f <= 57, s.utf8.contains(where: { $0 >= 97 }) {
                var num = "", unit = "", sum = 0.0, u = 0.0
                for ch in s + " " {
                    if ch.isNumber || ch == "." {
                        if !unit.isEmpty { guard let k = seconds(unit), let n = Double(num) else { return any ? (total, i, unitSeen) : nil }; sum += n * k; u = k; num = ""; unit = "" }
                        num.append(ch)
                    } else if ch != " " { unit.append(ch) }
                }
                if let n = Double(num) {
                    if unit.isEmpty, u > 1 { sum += n * u / 60 } else if let k = seconds(unit) { sum += n * k; u = k } else { return any ? (total, i, unitSeen) : nil }
                }
                if any, last > 0, u >= last { return nil }
                total += sum; last = u; any = true; unitSeen = true; i = j + 1; continue
            }
            var n: Double, k = j + 1
            if s == "a" || s == "an" { n = 1 } else if let v = number(s) { n = v } else { break }
            if n > 1e7 { return nil }
            if n >= 20, Int(n) % 10 == 0, Lists.numbers[s] != nil, k < w.count, let v = Lists.numbers[w[k].s], v >= 1, v < 10 { n += v; k += 1 }
            if k < w.count, let u = seconds(w[k].fix) ?? seconds(w[k].s), (s != "a" && s != "an") || w[k].s.utf8.count >= 3 {
                if any, last > 0, u >= last { return nil }          // "5 min 10 min": which one?
                total += n * u; last = u; any = true; unitSeen = true; i = k + 1; continue
            }
            if any || s == "a" || s == "an" { break }
            return (n * 60, k, false)           // "timer 10": minutes, but it was not said
        }
        return any ? (total, i, unitSeen) : nil
    }

    private func spoken(_ t: Int) -> String {
        let h = t / 3600, m = t % 3600 / 60, s = t % 60
        func u(_ n: Int, _ w: String) -> String? { n == 0 ? nil : "\(n) \(w)\(n == 1 ? "" : "s")" }
        return [u(h, "hour"), u(m, "minute"), u(s, "second")].compactMap { $0 }.joined(separator: " ")
    }

    private func timer(_ all: [Word]) -> Cand? {
        guard all.count <= 20, !all.contains(where: { $0.quoted }) else { return nil }
        func make(_ d: (seconds: Double, next: Int, unit: Bool), _ label: [Word], _ slips: Int) -> Cand? {
            guard d.seconds >= 1, d.seconds <= 86_400 else { return nil }
            var sure = (d.unit ? 0.95 : 0.8) - 0.03 * Double(slips)
            if !label.isEmpty { sure = min(sure, plainness(label, explicit: false)); if sure == 0 { return nil } }
            let t = Int(d.seconds.rounded()), name = label.isEmpty ? "Timer" : raw(label)
            return cand("Start a timer for \(spoken(t))" + (label.isEmpty ? "" : ": \(short(name, 40))"), Sym.timer, sure, [("timer", ["seconds": t, "label": name])], kind: .answer)
        }
        // "remind me in 10 minutes to check the oven", "remind me to check the oven in 10 minutes"
        if let (r, slips, head) = firstRest(all, [["remind", "me"], ["wake", "me", "up"], ["wake", "me"], ["alert", "me"], ["ping", "me"]]) {
            if r.first?.s == "in", let d = duration(r, 1), d.unit {
                var l = Array(r[d.next...])
                if let f = l.first { guard ["to", "that", "about", "for"].contains(f.s) else { return nil }; l.removeFirst(); if l.isEmpty { return make(d, [], slips)?.capped(0.7) } }
                return make(d, l, slips)
            }
            if head[0] == "remind", r.first?.s == "to", let k = r.lastIndex(where: { $0.s == "in" }), k > 1, let d = duration(r, k + 1), d.unit, d.next == r.count { return make(d, Array(r[1..<k]), slips) }
            return nil
        }
        var w = all, slips = 0
        if let (r, s, _) = firstRest(w, [["set", "up"], ["set"], ["start"], ["make"], ["create"], ["put", "on"], ["put"], ["give", "me"], ["run"], ["begin"]]) { w = r; slips = s }
        w = dropArticles(w)
        if w.count > 1, ["new", "another", "my"].contains(w[0].s) { w.removeFirst() }
        guard let k = w.firstIndex(where: { $0.fix == "timer" || $0.s == "countdown" }) else { return nil }
        if w[k].typo { slips += 1 }
        if k > 0 {
            if let d = duration(w, 0) {                       // "10 minute timer (for pasta)"
                guard d.next == k else { return nil }
                var l = Array(w[(k + 1)...])
                if let f = l.first { guard ["for", "called", "named"].contains(f.s) else { return nil }; l.removeFirst() }
                return make(d, l, slips)
            }
            // "pasta timer 5 min" has a name, "pause timer 5 min" is about one that is running.
            guard k <= 3, !Lists.orders.contains(w[0].s), !Lists.vague.contains(w[0].s), !["extend", "cancel", "resume", "restart", "reset", "end", "clear", "kill", "increase", "reduce", "shorten", "lengthen", "continue", "running", "old"].contains(w[0].s) else { return nil }
        }
        var i = k + 1
        if i < w.count, ["for", "of", "to", "at", "on"].contains(w[i].s) { if ["at", "on"].contains(w[i].s) { return nil }; i += 1 }
        guard let d = duration(w, i) else { return nil }
        var l = Array(w[d.next...])
        if let f = l.first { guard ["for", "called", "named", "to"].contains(f.s), k == 0 else { return nil }; l.removeFirst(); if l.isEmpty { return make(d, [], slips)?.capped(0.7) } }
        return make(d, k > 0 ? Array(w[..<k]) : l, slips)
    }

    // MARK: sums, units, time elsewhere

    private func answer(_ all: [Word]) -> Cand? {
        guard all.count <= 16, !all.contains(where: { $0.quoted }) else { return nil }
        var w = all, asked = false
        if let (r, _, _) = firstRest(w, [["what", "is"], ["whats"], ["how", "much", "is"], ["calculate"], ["calc"], ["compute"], ["convert"], ["work", "out"]]) { w = r; asked = true }
        guard let first = w.first else { return nil }
        // Time in a city
        if let (r, _, _) = firstRest(all, [["what", "time", "is", "it", "in"], ["whats", "the", "time", "in"], ["what", "is", "the", "time", "in"], ["time", "in"], ["current", "time", "in"]]), !r.isEmpty, r.count <= 3 {
            let city = r.map(\.s).joined(separator: " ")
            if let id = Lists.cities[city], let z = TimeZone(identifier: id) {
                let t = clockTime(z), nice = city.count <= 3 ? city.uppercased() : city.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
                return told("It is \(t) in \(nice)", t, Sym.clock)
            }
            return nil
        }
        if let u = units(w, all) { return u }
        // Anything else starts with a number, a bracket or one of these words.
        let b = first.s.utf8.first ?? 0
        guard (b >= 48 && b <= 57) || "(-.$£€√".contains(first.s.first ?? "x") || text[first.from...].hasPrefix("(") || ["square", "sqrt", "half", "third", "quarter", "a"].contains(first.s) || (asked && Lists.numbers[first.s] != nil) || (first.from > text.startIndex && text[text.index(before: first.from)] == "(")
        else { return nil }
        var from = first.from
        while from > text.startIndex, text[text.index(before: from)] == "(" { from = text.index(before: from) }
        var to = w[w.count - 1].to
        while to < text.endIndex, text[to] == ")" { to = text.index(after: to) }
        var src = String(text[from..<to])
        var doubt = false
        while src.hasSuffix("=") || src.hasSuffix(" ") { src.removeLast() }
        // A date, a phone number, "24/7": digits with dashes or slashes and no spaces are rarely a sum.
        if w.count == 1 {
            let marks = src.filter { $0 == "-" || $0 == "/" }.count
            if marks > 0, marks == src.filter({ !$0.isNumber && $0 != "." }).count, marks > 1 || src == "24/7" || (src.contains("-") && src.count > 6) { return nil }
            doubt = marks > 0 && !asked && src.allSatisfy { $0.isNumber || "-/.".contains($0) } && src.first != "-"       // "555-12" may be the start of a phone number, "10/12" a day
        }
        guard let r = Sum.value(src) else { return nil }
        let money = src.first { "$£€".contains($0) }.map(String.init) ?? ""
        let v = (r < 0 ? "-" : "") + money + Sum.shown(abs(r))
        return told("\(short(src, 40)) = \(v)", v, Sym.sum, doubt ? 0.85 : 0.97)
    }

    private func units(_ w: [Word], _ all: [Word]) -> Cand? {
        func value(_ i: Int) -> (n: Double, unit: Lists.Unit, next: Int)? {
            guard i < w.count else { return nil }
            let s = w[i].s
            if let n = s == "a" || s == "an" ? 1 : number(Sum.plain(s)) {
                if i + 1 < w.count, let u = Lists.units[w[i + 1].s] { return (n, u, i + 2) }
                if i + 2 < w.count, ["degrees", "degree"].contains(w[i + 1].s), let u = Lists.units[w[i + 2].s] { return (n, u, i + 3) }
                return nil
            }
            let d = s.prefix { $0.isNumber || $0 == "." || $0 == "-" }
            guard !d.isEmpty, d.count < s.count, let n = Double(d), let u = Lists.units[String(s.dropFirst(d.count))] else { return nil }
            return (n, u, i + 1)
        }
        func reply(_ n: Double, _ a: Lists.Unit, _ b: Lists.Unit) -> Cand? {
            guard a.dim == b.dim, a.name != b.name, n >= 0 || a.dim == 9 else { return nil }
            var r = n * a.factor / b.factor
            if a.dim == 9 {
                let k = a.factor == 0 ? n : a.factor == 1 ? (n - 32) / 1.8 : n - 273.15
                r = b.factor == 0 ? k : b.factor == 1 ? k * 1.8 + 32 : k + 273.15
            }
            guard r.isFinite else { return nil }
            // Four digits that matter are enough for a length or a weight.
            let size = r == 0 ? 0 : Int(floor(log10(abs(r))))
            let p = pow(10.0, Double(max(0, 3 - size)))
            let gap = { (u: Lists.Unit) in u.name.hasPrefix("°") ? "" : " " }
            // "1 day", not "1 days"
            let named = { (u: Lists.Unit, n: Double) in n == 1 && u.name.count > 3 && u.name.hasSuffix("s") ? String(u.name.dropLast()) : u.name }
            let shown = (r * p).rounded() / p, v = Sum.shown(shown) + gap(b) + named(b, shown)
            return told("\(Sum.shown(n))\(gap(a))\(named(a, n)) = \(v)", v, Sym.unit)
        }
        if let v = value(0), v.next + 2 == w.count, ["in", "to", "into", "as"].contains(w[v.next].s), let b = Lists.units[w[v.next + 1].s] { return reply(v.n, v.unit, b) }
        // "how many cm in 3 feet", "how many miles is 10 km"
        if w.count >= 5, w[0].s == "how", w[1].s == "many", let b = Lists.units[w[2].s], ["in", "is", "are", "are_in"].contains(w[3].s), let v = value(w[4].s == "in" ? 5 : 4), v.next == w.count { return reply(v.n, v.unit, b) }
        return nil
    }
}

// MARK: - sums

/// A small calculator: + - * / ^ ( ), percentages, and the words people use for them.
private struct Sum {
    private enum T: Equatable { case n(Double), op(Character), percent, of, off, root, square, cube }
    private var t: [T], i = 0, bad = false, ops = 0

    static func shown(_ v: Double) -> String {
        if abs(v) >= 1e15 || (v != 0 && abs(v) < 1e-6) { return String(format: "%.6g", locale: Locale(identifier: "en_US_POSIX"), v) }
        var s = String(format: "%.8f", locale: Locale(identifier: "en_US_POSIX"), v)
        // Floating point leaves dust far to the right: keep 12 digits that matter.
        let whole = s.prefix { $0 != "." }.filter(\.isNumber).count
        s = String(format: "%.\(max(0, min(8, 12 - whole)))f", locale: Locale(identifier: "en_US_POSIX"), v)
        if s.contains(".") { while s.hasSuffix("0") { s.removeLast() }; if s.hasSuffix(".") { s.removeLast() } }
        let neg = s.hasPrefix("-"), body = neg ? String(s.dropFirst()) : s
        let int = String(body.prefix { $0 != "." }), frac = body.dropFirst(int.count)
        var out = ""
        for (k, ch) in int.enumerated() { if k > 0, (int.count - k) % 3 == 0 { out.append(",") }; out.append(ch) }
        let r = out + frac
        return r == "0" ? "0" : (neg ? "-" : "") + r
    }

    static func value(_ s: String) -> Double? {
        guard let t = lex(s), t.count >= 2, t.count <= 60 else { return nil }
        var p = Sum(t: t)
        let v = p.sum()
        guard !p.bad, p.i == t.count, p.ops > 0, v.isFinite else { return nil }
        return v
    }
    private init(t: [T]) { self.t = t }

    /// A number without the commas between its thousands. "1,5" keeps its comma, and so is not read as 15.
    static func plain(_ s: String) -> String {
        let p = s.split(separator: ",", omittingEmptySubsequences: false)
        guard p.count > 1, (1...3).contains(p[0].count) else { return s }
        for (i, x) in p.enumerated().dropFirst() where (i == p.count - 1 ? x.prefix { $0 != "." } : x).count != 3 { return s }
        return p.joined()
    }

    private static func lex(_ s: String) -> [T]? {
        var out: [T] = []
        let c = Array(s.lowercased())
        var i = 0
        func isNumber(_ k: Int) -> Bool { k < c.count && c[k].isASCII && c[k].isNumber }
        while i < c.count {
            let ch = c[i]
            if ch == " " || ch == "=" && i == c.count - 1 || "$£€".contains(ch) { i += 1; continue }
            if isNumber(i) || (ch == "." && isNumber(i + 1)) {
                var num = ""
                while i < c.count, isNumber(i) || c[i] == "." || (c[i] == "," && isNumber(i + 1)) { num.append(c[i]); i += 1 }
                num = plain(num)
                guard let v = Double(num), !(num.count > 1 && num.first == "0" && !num.contains(".")) else { return nil }
                if case .n? = out.last { return nil }
                out.append(.n(v)); continue
            }
            if "+-*/^()".contains(ch) { if ch == "*", i + 1 < c.count, c[i + 1] == "*" { out.append(.op("^")); i += 2 } else { out.append(.op(ch)); i += 1 }; continue }
            if ch == "×" || ch == "·" { out.append(.op("*")); i += 1; continue }
            if ch == "÷" { out.append(.op("/")); i += 1; continue }
            if ch == "−" || ch == "–" { out.append(.op("-")); i += 1; continue }
            if ch == "%" { out.append(.percent); i += 1; continue }
            if ch == "√" { out.append(.root); i += 1; continue }
            guard ch.isLetter else { return nil }
            var word = ""
            while i < c.count, c[i].isLetter { word.append(c[i]); i += 1 }
            @discardableResult func skip(_ next: String) -> Bool { while i < c.count, c[i] == " " { i += 1 }; if String(c[i...].prefix(next.count)) == next { i += next.count; return true }; return false }
            switch word {
            case "x", "times": out.append(.op("*"))
            case "multiplied": skip("by"); out.append(.op("*"))
            case "plus": out.append(.op("+"))
            case "minus": out.append(.op("-"))
            case "divided": skip("by"); out.append(.op("/"))
            case "over": out.append(.op("/"))
            case "percent", "pct": out.append(.percent)
            case "of": out.append(.of)
            case "off": out.append(.off)
            case "square": guard skip("root") else { return nil }; skip("of"); out.append(.root)
            case "sqrt": skip("of"); out.append(.root)
            case "squared": out.append(.square)
            case "cubed": out.append(.cube)
            case "half": out.append(.n(50)); out.append(.percent)
            case "quarter": out.append(.n(25)); out.append(.percent)
            case "a" where out.isEmpty: break
            case "to": guard skip("the") else { return nil }; skip("power"); skip("of"); out.append(.op("^"))       // "10 to 12" is not a power
            default: guard let v = Lists.numbers[word] else { return nil }; if case .n? = out.last { return nil }; out.append(.n(v))
            }
        }
        return out
    }

    private var next: T? { i < t.count ? t[i] : nil }

    private mutating func sum() -> Double {
        var v = product().value
        while !bad, case .op(let o)? = next, o == "+" || o == "-" {
            i += 1; ops += 1
            let r = product()
            let by = r.percent ? v * r.value : r.value       // 240 + 15%
            v = o == "+" ? v + by : v - by
        }
        return v
    }
    private mutating func product() -> (value: Double, percent: Bool) {
        var (v, percent) = power()
        while !bad {
            if case .op(let o)? = next, o == "*" || o == "/" {
                i += 1; ops += 1
                let r = power().value
                if o == "/", r == 0 { bad = true; return (0, false) }
                v = o == "*" ? v * r : v / r; percent = false
            } else if percent, next == .of || next == .off {
                let off = next == .off
                i += 1; ops += 1
                let r = power().value
                v = off ? r * (1 - v) : r * v; percent = false
            } else { break }
        }
        return (v, percent)
    }
    private mutating func power() -> (value: Double, percent: Bool) {
        if next == .op("-") { i += 1; let r = power(); return (-r.value, r.percent) }      // -2^2 is -4
        var v = atom()
        while !bad {
            if next == .square { i += 1; ops += 1; v = v * v } else if next == .cube { i += 1; ops += 1; v = v * v * v } else { break }
        }
        if next == .op("^") { i += 1; ops += 1; v = pow(v, power().value) }
        if next == .percent { i += 1; return (v / 100, true) }
        return (v, false)
    }
    private mutating func atom() -> Double {
        guard !bad, let x = next else { bad = true; return 0 }
        i += 1
        switch x {
        case .n(let v): return v
        case .op("("):
            let v = sum()
            guard next == .op(")") else { bad = true; return 0 }
            i += 1
            return v
        case .root:
            ops += 1
            let v = atom()
            if v < 0 { bad = true }
            return sqrt(max(0, v))
        default: bad = true; return 0
        }
    }
}
