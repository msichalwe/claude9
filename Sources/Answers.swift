import AppKit
import ImageIO
import NaturalLanguage
import QuartzCore
import UniformTypeIdentifiers

// Cards that answer a question: a list (a squad, a menu, search results), a table, a chart, pictures, a page, and
// "about" a person, a place, a club or a work. Claude gives the content as JSON; each card draws itself and stands in
// the stack like the widgets of the gallery (see Gallery.swift).
//
// What a card shows may come from a web page. So nothing in it acts by itself: a row or a button opens a page or asks
// Claude only when the person's own hand presses it. Pictures come over https alone, without cookies, and nothing goes
// along that says who asks.

enum Answers {
    static let kinds = ["list", "table", "chart", "pictures", "link", "about"]
    /// The fields of each kind, without those that every card has (id, title, symbol, footer, near, seconds).
    static let fields: [String: [String]] = [
        "list": ["sections", "rows", "subtitle", "picture", "columns", "ask", "source"],
        "table": ["head", "rows", "mark", "note", "source"],
        "chart": ["labels", "values", "series", "style", "unit", "note", "source"],
        "pictures": ["pictures", "caption", "source"],
        "link": ["open", "text", "picture", "site"],
        "about": ["topic", "text", "facts", "picture", "open", "ask"],
    ]

    /// Only what Widget.schema does not have yet; `text`, `facts` and `caption` are there already.
    static let schema: [String: Any] = {
        func s(_ d: String? = nil) -> [String: Any] { d.map { ["type": "string", "description": $0] } ?? ["type": "string"] }
        func n(_ d: String) -> [String: Any] { ["type": "integer", "description": d] }
        func list(_ item: [String: Any], _ d: String? = nil) -> [String: Any] {
            var l: [String: Any] = ["type": "array", "items": item]; l["description"] = d; return l
        }
        func object(_ p: [String: Any], _ need: String) -> [String: Any] { ["type": "object", "properties": p, "required": [need]] }
        return [
            "columns": n("list: 1 or 2. With more than 8 short rows give 2, before the rows"),
            "rows": s("list, table: one text, a line for each row, its parts divided by \" | \". The user sees the rows while you write them, so write only what counts. list, up to 120: number or time | name | small words under it | words at the right. Leave out the parts there is nothing for (Milk | | 2 l); \"# Goalkeepers\" begins a section; a part https://… is what a press on the row opens; a part wiki:Name is its picture. table: the cells in the order of head"),
            "subtitle": s("list"),
            "source": s("e.g. chelseafc.com"),
            "picture": s("https address, file path, SF Symbol, or wiki:Name (picture of that Wikipedia article; public people, places, clubs, works only)"),
            "head": s("table: the names of the columns, divided by \" | \""),
            "mark": n("table: the row to highlight, from 1"),
            "note": s("table, chart: line under it"),
            "style": ["type": "string", "enum": ["bars", "line"], "description": "chart"],
            "labels": list(s(), "chart"),
            "values": list(["type": "number"], "chart: one per label"),
            "series": list(object(["name": s(), "values": list(["type": "number"])], "values"), "chart, instead of values: 1 or 2"),
            "unit": s("chart, e.g. km"),
            "pictures": list([:], "1 to 9, each like picture, or {picture, caption}"),
            "open": s("https address, mailto: or file path. link: the page"),
            "site": s("link: the site's name"),
            "topic": s("about: the name; Wikipedia gives picture and text, yours win"),
            "ask": s("list: what a press on a row sends you, {} stands for its name, e.g. \"Tell me about {}\". about: what Ask sends you"),
        ]
    }()

    /// Main thread. The person has pressed something that opens a page, a file or a new mail.
    static var onOpen: ((URL) -> Void)?
    /// Main thread. The person has pressed something that asks Claude this.
    static var onAsk: ((String) -> Void)?
    /// Tests press with events of their own. Without effect in the app.
    static var byHand: ((NSEvent) -> Bool)?

    static let items: [GalleryItem] = [
        GalleryItem(name: "about", title: "About", symbol: "text.book.closed", about: "A person, a place, a club, an animal or a film, in a few sentences from Wikipedia.",
                    words: ["who is", "who was", "encyclopedia", "wer ist", "wer war", "lexikon", "qui est", "quién es", "quem é", "chi è"],
                    takes: ["topic": "the name, e.g. Cole Palmer"], make: { AnswerAbout($0) }),
    ]

    /// Checks everything and makes the middle of the card. Any thread. It throws a C9Error with one sentence for Claude.
    static func maker(_ kind: String, _ j: [String: Any]) throws -> WidgetMaker {
        if let f = fields[kind] { try AnswerRead.only(j, f, Set(["id", "kind", "title", "symbol", "footer", "near", "seconds", "close", CardDraft.sign]).union(AnswerRead.also[kind] ?? []), "") }
        let said: String, make: () -> AnswerBody, begun = j[CardDraft.sign] != nil
        switch kind {
        case "list": let d = try AnswerList(j); said = d.words; make = { AnswerListBody(d) }
        case "table": let d = try AnswerTable(j); said = d.words; make = { AnswerTableBody(d) }
        case "chart": let d = try AnswerChart(j); said = d.words; make = { AnswerChartBody(d) }
        case "pictures": let d = try AnswerPictures(j); said = d.words; make = { AnswerPicturesBody(d) }
        case "link": let d = try AnswerLink(j); said = d.words; make = { AnswerLinkBody(d) }
        case "about":
            let d = try AnswerTopic(j), told = AnswerTold(d.words)
            let m = WidgetMaker(kind) { let b = AnswerAbout(d); b.told = told; return b }
            m.words = { told.words }
            return m
        default: throw C9Error("“kind” must be one of \(kinds.joined(separator: ", ")).")
        }
        let m = WidgetMaker(kind) { let b = make(); b.begun = begun; return b }
        m.words = { said }
        return m
    }

    /// A title for a card that came without one. nil: Claude has to give it.
    static func title(_ kind: String, _ j: [String: Any]) -> String? {
        switch kind {
        case "about": return AnswerRead.first(j, ["topic", "name"], 80)
        case "link": return AnswerRead.first(j, ["heading", "site"], 80) ?? (try? AnswerRead.open(AnswerRead.any(j, "open", "url", "link"), "open")).flatMap { $0.map(AnswerRead.site) }
        case "list": return AnswerRead.first(j, ["subtitle"], 80) ?? "List"
        case "pictures": return AnswerRead.first(j, ["caption"], 60) ?? "Pictures"
        case "table": return "Table"
        case "chart": return "Chart"
        default: return nil
        }
    }

    /// For an update in place: gives the new content to the body that is on show, which keeps its place in the list, its
    /// pictures and what the person has opened. False: it is of another kind, and a new body is needed. Main thread.
    static func update(_ body: WidgetBody, _ m: WidgetMaker) -> Bool { (body as? AnswerBody)?.take(m) ?? false }

    /// "who is Cole Palmer" → "Cole Palmer". Only questions that a name alone answers; nil for all others ("who is
    /// winning", "who is my boss"). Any thread.
    static func topic(in said: String) -> String? {
        let t = said.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "?!.¿¡"))).folding(options: [], locale: nil)
        guard t.count <= 70 else { return nil }
        let low = t.lowercased()
        guard let lead = ["who is ", "who was ", "who's ", "who’s ", "whos ", "wer ist ", "wer war ", "qui est ", "qui était ", "quién es ", "quien es ", "quién fue ", "quem é ", "quem foi ", "chi è ", "chi era "].first(where: low.hasPrefix) else { return nil }
        let name = String(t.dropFirst(lead.count)).trimmingCharacters(in: .whitespaces), words = name.lowercased().split(separator: " ").map(String.init)
        guard (1...4).contains(words.count), name.count >= 3, name.allSatisfy({ $0.isLetter || " .'’-".contains($0) }) else { return nil }
        let never: Set<String> = ["the", "a", "an", "my", "your", "our", "his", "her", "their", "this", "that", "these", "those", "he", "she", "it", "they", "we", "you", "i", "me", "there", "here", "in", "on", "at", "to", "for", "with", "from",
                                  "who", "what", "next", "first", "last", "best", "new", "current", "better", "right", "free", "online", "home", "asking", "calling", "speaking", "winning", "leading", "playing", "coming", "going", "talking", "behind", "responsible",
                                  "der", "die", "das", "ein", "eine", "mein", "meine", "dein", "er", "sie", "es", "wir", "ihr", "da", "dran", "le", "la", "les", "mon", "ma", "ce", "il", "elle", "el", "los", "mi", "tu", "o", "os", "meu", "minha", "il", "lo", "mio"]
        // "Maria da Silva" and "Lil Wayne" are names all the same: only the first word decides, and any that asks for more.
        if never.contains(words[0]) { return nil }
        if words.dropFirst().contains(where: { ["and", "or", "now", "today", "right", "to", "in", "at", "for", "with", "winning", "playing", "calling", "my", "your", "the", "than", "most"].contains($0) }) && !words.contains("the") { return nil }
        // "who is elected", "who is Ann dating", "who was king of France": what somebody does or is, not a name.
        let role: Set<String> = ["president", "king", "queen", "prime", "minister", "mayor", "ceo", "head", "coach", "manager", "captain", "leader", "founder", "owner", "chancellor", "pope", "author", "winner"], done: Set<String> = ["elected", "arrested", "killed", "born", "married", "dating", "dead", "alive", "injured", "fired", "hired", "involved", "invited", "yesterday", "tonight", "tomorrow", "online", "single", "seeing", "marrying"]
        if words.contains(where: done.contains) || words.count == 2 && words.allSatisfy(role.contains) || (role.contains(words[0]) && (words.contains("of") || words.count == 1 && words[0] != "queen")) { return nil }
        if words.count == 1, words[0].count > 5, words[0].hasSuffix("ing") { return nil }
        return AnswerRead.named(name)
    }

    fileprivate static func open(_ u: URL) {
        // The card may have stood there for hours: what lies at the path now decides.
        guard !Safety.shared.stopped, !u.isFileURL || FileManager.default.fileExists(atPath: u.path) && !AnswerRead.runs(u) else { return }
        onOpen?(u)
    }
    fileprivate static func ask(_ s: String) { if !Safety.shared.stopped { onAsk?(s) } }
}

/// The words of a card whose content is still being looked up. Any thread.
private final class AnswerTold {
    private let lock = NSLock()
    private var said: String
    init(_ s: String) { said = s }
    var words: String { get { lock.lock(); defer { lock.unlock() }; return said } set { lock.lock(); said = newValue; lock.unlock() } }
}

// MARK: - reading what Claude gives

/// Forgiving where the meaning is clear, and one plain sentence where it is not.
private enum AnswerRead {
    static func has(_ v: Any?) -> Bool { v != nil && !(v is NSNull) }
    /// The first of these fields that is there.
    static func any(_ j: [String: Any], _ keys: String...) -> Any? { keys.lazy.compactMap { j[$0] }.first { has($0) } }
    static func isBool(_ v: Any?) -> Bool { (v as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false }

    /// Without control characters, without those that turn the reading direction round, and without those that show nothing:
    /// all of them could make a text look like another one.
    static func tidy(_ s: String, lines: Bool = false) -> String {
        var out = String.UnicodeScalarView(), marks = 0, flag = false
        for u in s.replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars.prefix(40_000) {
            if u == "\n" || u == "\r" || u == "\u{2028}" || u == "\u{2029}" { out.append(lines ? "\n" : " "); continue }
            if u == "\t" { out.append(" "); continue }
            let v = u.value
            if v < 32 || (127..<160).contains(v) || (0x202A...0x202E).contains(v) || (0x2060...0x206F).contains(v) || [0xAD, 0x34F, 0x61C, 0x115F, 0x1160, 0x180E, 0x200B, 0x200E, 0x200F, 0x2800, 0x3164, 0xFEFF, 0xFFA0].contains(v) || (0xE0100...0xE01EF).contains(v) || (0xFFF0...0xFFFB).contains(v) { continue }
            // Letters of the tag block draw nothing, but Claude reads them: only the flags of England, Scotland and Wales use them.
            if (0xE0000...0xE007F).contains(v) { if flag, out.count < 60_000 { out.append(u) }; continue }
            flag = v == 0x1F3F4
            // No script puts more than a few marks on one letter. A heap of them would paint over the rows above.
            if u.properties.generalCategory == .nonspacingMark || u.properties.generalCategory == .enclosingMark { marks += 1; if marks > 4 { continue } } else { marks = 0 }
            out.append(u)
        }
        return String(out).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// Text, or a number as people write it. Too much of it ends with "…". nil: nothing there, or not text at all.
    static func text(_ v: Any?, _ most: Int, lines: Bool = false) -> String? {
        var s: String
        if let t = v as? String { s = tidy(t, lines: lines) }
        else if isBool(v) { return (v as? NSNumber)?.boolValue == true ? "✓" : "–" }
        else if let n = v as? NSNumber, n.doubleValue.isFinite { s = AnswerNumber.text(n.doubleValue) }
        else { return nil }
        if s.count > most { s = s.prefix(most - 1).trimmingCharacters(in: .whitespaces) + "…" }
        return s.isEmpty ? nil : s
    }
    /// "1 | Robert Sánchez | Spain" → its parts. An empty one is kept; the lines around a whole row are not parts.
    static func parts(_ s: String) -> [String] {
        var p = s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        if p.count > 2, p[0].isEmpty, p[p.count - 1].isEmpty { p.removeFirst(); p.removeLast() }
        return p
    }
    static func first(_ j: [String: Any], _ keys: [String], _ most: Int, lines: Bool = false) -> String? {
        for k in keys { if let s = text(j[k], most, lines: lines) { return s } }
        return nil
    }
    /// "cole palmer" → "Cole Palmer"; names that have a capital anywhere stay as they are.
    static func named(_ s: String) -> String {
        guard s == s.lowercased() else { return s }
        let small: Set<String> = ["de", "da", "do", "dos", "van", "von", "der", "den", "di", "of", "the", "al", "bin", "la", "le", "y", "e"]
        return s.split(separator: " ").enumerated().map { i, w in i > 0 && small.contains(String(w)) ? String(w) : w.prefix(1).uppercased() + w.dropFirst() }.joined(separator: " ")
    }
    static func number(_ v: Any?) -> Double? {
        if isBool(v) { return nil }
        if let n = v as? NSNumber { return n.doubleValue.isFinite ? n.doubleValue : nil }
        return (v as? String).flatMap(AnswerNumber.read)
    }

    /// An address that may be asked for a picture or opened: https, of a host with a real name, without a login in it.
    static func isPublic(_ u: URL) -> Bool {
        guard u.scheme?.lowercased() == "https", let h = u.host?.lowercased(), u.user == nil, u.password == nil, u.port == nil || u.port == 443 else { return false }
        let parts = h.split(separator: ".", omittingEmptySubsequences: false)
        // A name ends with letters; an address of numbers, whichever way it is written, does not.
        guard parts.count > 1, let last = parts.last, let c = last.first, c.isLetter, !h.contains(":"), !parts.contains("") else { return false }
        return !["local", "localhost", "internal", "lan", "home", "arpa", "test", "invalid"].contains(String(last))
    }
    static func https(_ raw: String) -> URL? {
        var s = raw
        if s.hasPrefix("//") { s = "https:" + s }
        if s.lowercased().hasPrefix("http://") { s = "https://" + s.dropFirst(7) }
        guard s.lowercased().hasPrefix("https://"), let u = URL(string: s), isPublic(u) else { return nil }
        return u
    }
    private static func path(_ s: String) -> String? {
        if s.lowercased().hasPrefix("file:") { return URL(string: s).flatMap { $0.isFileURL ? $0.path : nil } }
        return s.hasPrefix("/") || s.hasPrefix("~/") ? (s as NSString).expandingTildeInPath : nil
    }

    static func picture(_ v: Any?, _ at: String) throws -> AnswerPic? {
        guard has(v) else { return nil }
        if let o = v as? [String: Any] { return try picture(any(o, "picture", "image", "url", "path", "src"), at) }
        guard let raw = v as? String else { throw C9Error("“\(at)” must be text: an https address, a file path, wiki:Name or an SF Symbol.") }
        let s = tidy(raw)
        if s.isEmpty { return nil }
        if s.lowercased().hasPrefix("wiki:") {
            var n = s.dropFirst(5).trimmingCharacters(in: .whitespaces), lang: String?
            if let r = n.range(of: "^[a-z]{2,3}:", options: .regularExpression) { lang = String(n[r].dropLast()); n = n[r.upperBound...].trimmingCharacters(in: .whitespaces) }
            guard !n.isEmpty, n.utf8.count <= 250 else { throw C9Error("“\(at)” needs the article's name after wiki:, e.g. wiki:Chelsea F.C.") }
            return .wiki(n.replacingOccurrences(of: "_", with: " "), lang)
        }
        if s.lowercased().hasPrefix("data:") { throw C9Error("“\(at)” takes no picture data; give an https address, a file path or wiki:Name.") }
        if s.lowercased().hasPrefix("http:") || s.lowercased().hasPrefix("https:") || s.hasPrefix("//") {
            guard s.count <= 600 else { throw C9Error("“\(at)” is an address of \(s.count) characters; at most 600 are taken. Give a shorter one or wiki:Name.") }
            guard let u = https(s) else { throw C9Error("“\(at)” must be an https address of a public site, without a login or a port in it.") }
            return .web(u)
        }
        if let p = path(s) {
            let kinds = ["jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "avif", "tif", "tiff", "bmp"], ext = (p as NSString).pathExtension.lowercased()
            guard kinds.contains(ext) else { throw C9Error("“\(at)” must be a picture file (\(kinds.prefix(7).joined(separator: ", "))…), not “\(clean((p as NSString).lastPathComponent, 60))”.") }
            var dir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: p, isDirectory: &dir), !dir.boolValue else { throw C9Error("There is no picture at “\(clean(p, 160))”. Give the full path of a file that exists.") }
            return .file(URL(fileURLWithPath: p))
        }
        if s.count <= 2, s.unicodeScalars.contains(where: { $0.properties.isEmoji && $0.value > 0xFF }) { return .sign(s) }
        if s.count <= 60, NSImage(systemSymbolName: s, accessibilityDescription: nil) != nil { return .symbol(s) }
        throw C9Error("“\(at)” is “\(clean(s, 40))”, which is no https address, file path or SF Symbol. For the picture of a public person, place, club or work write wiki:\(clean(s, 40)).")
    }

    /// Whether opening this file would start something. Where a link or an alias leads is what counts, not how it is called.
    static func runs(_ u: URL) -> Bool {
        var u = u.resolvingSymlinksInPath()
        for _ in 0..<4 {
            guard (try? u.resourceValues(forKeys: [.isAliasFileKey]))?.isAliasFile == true else { break }
            guard let to = try? URL(resolvingAliasFileAt: u, options: [.withoutUI, .withoutMounting]), to != u else { return true }       // nobody knows where it leads
            u = to.resolvingSymlinksInPath()
        }
        guard let r = try? u.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .contentTypeKey, .isExecutableKey]) else { return true }
        let ext = u.pathExtension.lowercased(), folder = r.isDirectory == true && r.isPackage != true
        return ["app", "command", "tool", "sh", "zsh", "bash", "csh", "ksh", "tcsh", "fish", "scpt", "scptd", "applescript", "workflow", "action", "pkg", "mpkg", "terminal", "jar", "jnlp", "py", "pyw", "rb", "pl", "dmg", "iso", "xip", "prefpane", "saver", "qlgenerator", "plugin", "bundle", "kext", "osax",
                "mobileconfig", "provisionprofile", "shortcut", "inetloc", "fileloc", "afploc", "ftploc", "mailloc", "webloc", "url"].contains(ext)
            || [UTType.executable, .application, .script, .systemPreferencesPane, .diskImage].contains { r.contentType?.conforms(to: $0) == true } || (!folder && r.isDirectory != true && r.isExecutable == true && ext.isEmpty)
    }

    /// What a press may open: a page, a new mail, a document. Never a program: a row that says "Invoice" must not start one.
    static func open(_ v: Any?, _ at: String) throws -> URL? {
        guard has(v) else { return nil }
        guard let raw = v as? String else { throw C9Error("“\(at)” must be text: an https address, mailto: or a file path.") }
        let s = tidy(raw)
        if s.isEmpty { return nil }
        guard s.count <= 2000 else { throw C9Error("“\(at)” is \(s.count) characters long; an address may have at most 2000.") }
        if s.lowercased().hasPrefix("mailto:") {
            guard s.count > 9, s.contains("@"), var c = URLComponents(string: s) else { throw C9Error("“\(at)” needs an address after mailto:, e.g. mailto:ann@example.com.") }
            // Only what the person sees in the new mail at once: some mail programs attach files or add hidden readers.
            c.percentEncodedQueryItems = c.percentEncodedQueryItems?.filter { ["subject", "body", "cc"].contains($0.name.lowercased()) }
            if c.percentEncodedQueryItems?.isEmpty == true { c.percentEncodedQueryItems = nil }
            return c.url
        }
        if let p = path(s) {
            let u = URL(fileURLWithPath: p)
            guard FileManager.default.fileExists(atPath: p) else { throw C9Error("There is no file at “\(clean(p, 160))”.") }
            guard !runs(u) else { throw C9Error("“\(at)” is a program or an installer; a card opens only pages, mails, documents and folders.") }
            return u
        }
        // "report.pdf" is a file without its folder, although .zip and .md are domains too.
        if !s.contains("/"), let e = s.split(separator: ".").last?.lowercased(), s.contains("."), ["pdf", "zip", "md", "txt", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "csv", "json", "html", "jpg", "jpeg", "png", "gif", "heic", "mov", "mp4", "mp3", "sh", "py", "rs", "js", "ts", "swift", "pages", "numbers", "key", "app"].contains(e) {
            throw C9Error("“\(at)” is “\(clean(s, 60))”, a file's name without its folder. Give the full path, or an https address.")
        }
        var web = s
        if !s.contains("://"), !s.contains(" "), s.range(of: "^[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+([/?#].*)?$", options: .regularExpression) != nil { web = "https://" + s }
        guard let u = https(web) else { throw C9Error("“\(at)” must be an https address of a public site, mailto: or a file path, not “\(clean(s, 60))”.") }
        return u
    }
    /// "chelseafc.com": how people call the site of an address.
    static func site(_ u: URL) -> String {
        if u.isFileURL { return u.lastPathComponent }
        if u.scheme?.lowercased() == "mailto" { return String(u.absoluteString.dropFirst(7).prefix { $0 != "?" }) }
        let h = u.host ?? ""
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }
    /// Without a slash in front: "/stop" and "/new" are for the person's own keyboard.
    static func ask(_ v: Any?) -> String? {
        guard let t = text(v, 400) else { return nil }
        let q = String(t.drop { $0 == "/" || $0 == " " })
        return q.isEmpty ? nil : q
    }

    static func source(_ v: Any?) -> (String, URL?)? {
        guard let s = text(v, 200) else { return nil }
        let u = (try? open(s, "source")).flatMap { $0 }.flatMap { $0.isFileURL || $0.scheme?.lowercased() == "mailto" ? nil : $0 }
        return (u != nil && s.contains("/") ? site(u!) : clean(s, 90), u)
    }

    /// Other names that a card's own fields are given.
    static let also: [String: Set<String>] = [
        "list": ["items"], "table": [], "chart": ["type", "points", "data"], "pictures": ["images", "picture"],
        "link": ["url", "link", "image", "description", "detail", "heading", "source"], "about": ["name", "url", "description"],
    ]
    /// Only these fields, some of them under another name too.
    static func only(_ j: [String: Any], _ allowed: [String], _ also: Set<String>, _ at: String) throws {
        for k in j.keys.sorted() where !allowed.contains(k) && !also.contains(k) && has(j[k]) {
            throw C9Error("Unknown field “\(at)\(clean(k, 40))”. Fields here: \(allowed.joined(separator: ", ")).")
        }
    }
}

/// Numbers as the person reads them.
private enum AnswerNumber {
    static func text(_ d: Double, places: Int? = nil, group: Bool = false) -> String {
        if d == 0 { return places.map { (0.0).formatted(.number.precision(.fractionLength($0))) } ?? "0" }
        let size = abs(d)
        if size >= 1e15 || size < 1e-6 { return d.formatted(.number.notation(.scientific).precision(.significantDigits(1...4))).replacingOccurrences(of: "-", with: "−") }
        let p = places ?? (size >= 1000 ? 2 : size >= 1 ? 3 : 6)
        // A year is not grouped, and neither is a house number: groups begin with five digits.
        let s = d.formatted(.number.precision(.fractionLength((places ?? 0)...p)).grouping(group || size >= 10_000 ? .automatic : .never))
        return s.replacingOccurrences(of: "-", with: "−")
    }
    /// Short, for an axis: 1.2M, 40K.
    static func short(_ d: Double, _ step: Double) -> String {
        if d == 0 { return "0" }
        let size = abs(d)
        if size >= 1e15 { return d.formatted(.number.notation(.scientific).precision(.significantDigits(1...3))).replacingOccurrences(of: "-", with: "−") }
        if size < 10_000, step < 1000 || size < 1000 {
            let p = step >= 1 && step == step.rounded() ? 0 : min(max(Int(ceil(-log10(step) - 1e-9)) + (String(format: "%.0e", step).hasPrefix("2") && abs(step / pow(10, floor(log10(step))) - 2.5) < 0.01 ? 1 : 0), 1), 8)
            return d.formatted(.number.precision(.fractionLength(p)).grouping(.never)).replacingOccurrences(of: "-", with: "−")
        }
        return d.formatted(.number.notation(.compactName).precision(.significantDigits(1...3))).replacingOccurrences(of: "-", with: "−")
    }
    static func unit(_ s: String, _ u: String) -> String {
        guard !u.isEmpty else { return s }
        if ["$", "€", "£", "¥", "₹", "₩", "₽", "₺", "₦", "K$", "US$", "R", "R$", "CHF", "K", "ZK"].contains(u), !["€", "₽", "₺", "CHF"].contains(u) || Locale.current.language.languageCode?.identifier == "en" {
            let gap = u.count > 1 && u.last?.isLetter == true ? "\u{A0}" : ""
            return s.hasPrefix("−") ? "−" + u + gap + s.dropFirst() : u + gap + s
        }
        return ["%", "°", "°C", "°F", "×"].contains(u) ? s + u : s + "\u{A0}" + u
    }
    /// "1,234.5", "1.234,5", "12 %", "$3", "−4", "1.2M", as a number; nil when it is something else.
    static func read(_ raw: String) -> Double? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "–", with: "-")
        guard s.count <= 40, s.contains(where: \.isNumber) else { return nil }
        var minus = false
        if s.hasPrefix("-") { minus = true; s.removeFirst() } else if s.hasPrefix("+") { s.removeFirst() }
        // A small m is a million only of money; otherwise it is metres or minutes.
        let money = s.contains { "$€£¥₹₩₽₺".contains($0) }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "$€£¥₹₩₽₺%° \u{A0}\u{202F}"))
        if s.hasPrefix("-"), !minus { minus = true; s.removeFirst() }
        var k = 1.0
        if let l = s.last, let m: Double = ["k": 1e3, "K": 1e3, "M": 1e6, "m": money ? 1e6 : nil, "B": 1e9, "b": 1e9, "T": 1e12][l] ?? nil { k = m; s.removeLast() }
        s = String(s.compactMap { c -> Character? in " '’\u{A0}\u{202F}\u{2009}_".contains(c) ? nil : c.isNumber ? c.wholeNumberValue.flatMap { (0...9).contains($0) ? Character("\($0)") : nil } ?? "x" : c == "٫" ? "." : c == "٬" ? nil : c })
        let dots = s.filter { $0 == "." }.count, commas = s.filter { $0 == "," }.count
        func groups(_ c: Character) -> Bool { let p = s.split(separator: c, omittingEmptySubsequences: false); return (1...3).contains(p[0].count) && p[0] != "0" && p.dropFirst().allSatisfy { $0.prefix { $0.isNumber }.count == 3 } }
        if dots > 0, commas > 0 {
            let last = s.last { $0 == "." || $0 == "," }!, other: Character = last == "." ? "," : "."
            guard s.filter({ $0 == last }).count == 1 else { return nil }
            s = s.replacingOccurrences(of: String(other), with: "")
        } else if commas > 1 || (commas == 1 && groups(",")) { guard groups(",") else { return nil }; s = s.replacingOccurrences(of: ",", with: "") }
        else if dots > 1 { guard groups(".") else { return nil }; s = s.replacingOccurrences(of: ".", with: "") }
        s = s.replacingOccurrences(of: ",", with: ".")
        guard !s.isEmpty, s.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }), let d = Double(s), d.isFinite else { return nil }
        return (minus ? -d : d) * k
    }
    /// Whether a cell reads as a number, for lining it up: "16", "+12", "€3.40", "67 %", "2:1", "–".
    static func like(_ s: String) -> Bool {
        if ["–", "-", "—", "✓", "n/a"].contains(s) { return true }
        if s.count <= 14, s.range(of: "^[A-Z]{1,3}[ \u{A0}][0-9][0-9.,' \u{A0}]*$", options: .regularExpression) != nil { return true }      // K 28,900
        guard s.count <= 14, let c = s.first(where: { !"+-−–±~<>≈ ".contains($0) }), c.isNumber || "$€£¥₹₩₽₺".contains(c) else { return false }
        return s.filter(\.isNumber).count * 2 >= s.filter { !" .,:'’%+-−–\u{A0}\u{202F}".contains($0) }.count
    }
}

/// Where a picture comes from.
enum AnswerPic: Hashable {
    case file(URL), web(URL), wiki(String, String?), symbol(String), sign(String)
    fileprivate var key: String {
        switch self {
        case .file(let u): return "f" + u.path
        case .web(let u): return "w" + u.absoluteString
        case .wiki(let n, let l): return "a" + (l ?? "") + ":" + n
        case .symbol(let s): return "s" + s
        case .sign(let s): return "e" + s
        }
    }
}

// MARK: - what each kind holds

private struct AnswerRow {
    var lead: String?, text = "", detail: String?, trail: String?, pic: AnswerPic?, open: URL?, ask: String?
    static let fields = ["lead", "text", "detail", "trail", "picture", "open", "ask"]
    private static let names: [String: [String]] = [
        "lead": ["lead", "number", "no", "nr", "rank", "time", "when", "#"], "text": ["text", "name", "title", "label", "item", "what"],
        "detail": ["detail", "subtitle", "description", "note", "info", "nationality", "country", "where", "place", "team", "role"],
        "trail": ["trail", "value", "price", "amount", "age", "score", "points", "quantity", "qty", "rating"],
        "picture": ["picture", "image", "photo", "icon", "symbol", "avatar"], "open": ["open", "url", "link", "href"], "ask": ["ask", "question", "prompt"]]
    private static let known = Set(names.values.flatMap { $0 } + ["position", "pos"])

    init() {}
    init(_ v: Any, _ at: String) throws {
        if let a = v as? [Any], !a.isEmpty, a.count <= 4 {              // ["1", "Robert Sánchez", "Spain"]
            let c = a.map { AnswerRead.text($0, 140) }
            if a.count > 1, let f = c[0], f.count <= 5, AnswerNumber.like(f), let t = c[1] { lead = f; text = t; detail = c[safe: 2] ?? nil; trail = c[safe: 3] ?? nil }
            else if let t = c[0] { text = t; detail = c[safe: 1] ?? nil; trail = c[safe: 2] ?? nil }
            if !text.isEmpty { return }
        }
        guard var o = v as? [String: Any] else {
            guard let t = AnswerRead.text(v, 140), !AnswerRead.isBool(v) else { throw C9Error("“\(at)” must be a text or an object with \(AnswerRow.fields.joined(separator: ", ")).") }
            text = t; return
        }
        try AnswerRead.only(o, AnswerRow.fields, AnswerRow.known, at + ".")
        // One field may stand under several names ({"name":…,"role":…,"country":…}): the first fills the place, the
        // others of the same place join the small line.
        var extra: [String] = []
        func take(_ k: String, _ most: Int) -> String? {
            let all = AnswerRow.names[k]!.compactMap { AnswerRead.text(o[$0], most) }
            if k == "text" || k == "detail" || k == "trail" || k == "lead" { extra += all.dropFirst() }
            return all.first
        }
        for k in ["position", "pos"] { if let p = AnswerRead.text(o[k], 40) { if o["lead"] == nil, AnswerNumber.like(p) { o["lead"] = p } else { extra.append(p) } } }
        text = take("text", 140) ?? ""; lead = take("lead", 40); trail = take("trail", 40); detail = take("detail", 220)
        if text.isEmpty {
            guard let t = detail ?? lead ?? trail else { throw C9Error("“\(at)” has no “text”: write what the row is, e.g. {\"text\":\"Robert Sánchez\"}.") }
            if detail != nil { detail = nil } else if lead != nil { lead = nil } else { trail = nil }
            text = t
        }
        if let l = lead, l.count > 12 { extra.insert(l, at: 0); lead = nil }
        if !extra.isEmpty { detail = ([detail].compactMap { $0 } + extra).joined(separator: " · ") }
        pic = try AnswerRead.picture(AnswerRow.names["picture"]!.lazy.compactMap { o[$0] }.first { AnswerRead.has($0) }, at + ".picture")
        open = try AnswerRead.open(AnswerRow.names["open"]!.lazy.compactMap { o[$0] }.first { AnswerRead.has($0) }, at + ".open")
        ask = AnswerRow.names["ask"]!.lazy.compactMap { AnswerRead.ask(o[$0]) }.first
    }
    var words: String { [lead, text, detail.map { "(\($0))" }, trail.map { "– " + $0 }].compactMap { $0 }.joined(separator: " ") }

    /// Whether these names are of people. Only then the pictures are round.
    static func people(_ all: [AnswerRow]) -> Bool {
        let things: Set<String> = ["fc", "f.c.", "afc", "cf", "sc", "ac", "as", "club", "city", "united", "town", "county", "inc", "inc.", "gmbh", "ltd", "llc", "ag", "co", "company", "museum", "park", "street", "road", "river", "mount", "mountain", "lake", "island", "islands", "sea",
                                   "university", "school", "hotel", "restaurant", "cafe", "café", "bar", "pizza", "salad", "soup", "airport", "station", "bridge", "tower", "church", "cathedral", "castle", "palace", "stadium", "national", "north", "south", "east", "west", "new", "san", "santa", "são", "los", "las", "el", "real", "saint", "st.", "the", "republic", "kingdom", "states", "bank", "airlines", "pro", "max", "mini", "plus", "movie", "film", "book"]
        let small: Set<String> = ["de", "da", "do", "dos", "van", "von", "der", "den", "di", "bin", "al", "la", "le", "y", "e", "ter", "ten"]
        let shown = all.filter { $0.pic != nil }
        guard !shown.isEmpty else { return false }
        let like = shown.filter { r in
            let w = r.text.split(separator: " ").map(String.init)
            guard (2...5).contains(w.count), !r.text.contains(where: { $0.isNumber || ",:&/()+".contains($0) }) else { return false }
            return !w.contains { things.contains($0.lowercased()) } && w.allSatisfy { small.contains($0.lowercased()) || $0.first?.isUppercase == true || $0.first?.isCased == false }
        }.count
        return Double(like) >= Double(shown.count) * 0.6
    }
}

private struct AnswerList {
    struct Section { var title: String? = nil, rows: [AnswerRow] }
    var subtitle: String?, pic: AnswerPic?, sections: [Section] = [], columns: Int?, source: String?, sourceURL: URL?, people = false
    static let most = 120
    var rows: [AnswerRow] { sections.flatMap(\.rows) }

    /// Rows written as lines: "1 | Robert Sánchez | Spain", "# Goalkeepers" begins a section.
    private static func lines(_ s: String) throws -> [Section] {
        var out: [Section] = [], all: [(at: Int, parts: [String], open: URL?, pic: AnswerPic?)] = []
        for raw in s.split(whereSeparator: \.isNewline) {
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.isEmpty { continue }
            if let r = l.range(of: #"^#{1,4}\s+"#, options: .regularExpression) { out.append(Section(title: AnswerRead.text(String(l[r.upperBound...]), 60), rows: [])); continue }
            if out.isEmpty { out.append(Section(rows: [])) }
            var p: [String] = [], open: URL?, pic: AnswerPic?
            for c in AnswerRead.parts(l) {
                let low = c.lowercased(), n = all.count + 1
                if low.hasPrefix("https://") || low.hasPrefix("http://") || low.hasPrefix("mailto:") {
                    if low.range(of: #"\.(jpe?g|png|webp|gif|avif)($|\?)"#, options: .regularExpression) != nil { pic = try AnswerRead.picture(c, "rows, line \(n)") } else { open = try AnswerRead.open(c, "rows, line \(n)") }
                } else if low.hasPrefix("wiki:") { pic = try AnswerRead.picture(c, "rows, line \(n)") }
                else { p.append(c) }
            }
            if p.contains(where: { !$0.isEmpty }) { all.append((out.count - 1, p, open, pic)) }
        }
        guard all.count <= most else { throw C9Error("“rows” has \(all.count) rows; a card takes at most \(most). Give the ones that matter most.") }
        // Whether the rows begin with a number or a time is decided for all of them together: "1984 | George Orwell" is a book.
        func like(_ p: [String]) -> Bool { p.count > 1 && (p[0].isEmpty || p[0].count <= 8 && AnswerNumber.like(p[0]) || p[0].count <= 11 && p[0].range(of: #"^\d{1,2}[:.]\d{2}"#, options: .regularExpression) != nil) }
        let lead = all.filter { like($0.parts) }.count * 3 >= all.count * 2
        for a in all {
            var r = AnswerRow(), p = a.parts
            if lead, p.count > 1, like(p) || p[0].count <= 5 { r.lead = AnswerRead.text(p.removeFirst(), 40) } else if p.count > 1, p[0].isEmpty { p.removeFirst() }
            r.text = AnswerRead.text(p[0], 140) ?? ""
            if r.text.isEmpty { guard let t = p.first(where: { !$0.isEmpty }) ?? r.lead else { continue }; r.text = AnswerRead.text(t, 140) ?? "" }
            // More parts than places: the last one stands at the right, the others under the name.
            if p.count > 3 { r.detail = AnswerRead.text(p[1..<(p.count - 1)].filter { !$0.isEmpty }.joined(separator: " · "), 220); r.trail = AnswerRead.text(p[p.count - 1], 40) }
            else { r.detail = p[safe: 1].flatMap { AnswerRead.text($0, 220) }; r.trail = p[safe: 2].flatMap { AnswerRead.text($0, 40) } }
            r.open = a.open; r.pic = a.pic
            out[a.at].rows.append(r)
        }
        return out
    }

    init(_ j: [String: Any]) throws {
        func list(_ v: Any?, _ at: String) throws -> [AnswerRow] {
            guard let a = v as? [Any] else { throw C9Error("“\(at)” must be a list of rows, e.g. [{\"text\":\"Robert Sánchez\",\"detail\":\"Spain\"}].") }
            guard a.count <= AnswerList.most else { throw C9Error("“\(at)” has \(a.count) rows; a card takes at most \(AnswerList.most). Give the ones that matter most.") }
            return try a.enumerated().filter { AnswerRead.has($0.element) }.map { try AnswerRow($0.element, "\(at)[\($0.offset)]") }
        }
        func within(_ o: [String: Any]) -> Any? { AnswerRead.any(o, "rows", "items", "entries", "players") }
        if AnswerRead.has(j["sections"]) {
            guard let a = j["sections"] as? [Any] else { throw C9Error("“sections” must be a list like [{\"title\":\"Goalkeepers\",\"rows\":[…]}].") }
            if !a.isEmpty, a.allSatisfy({ ($0 as? [String: Any]).map { within($0) == nil && ($0["text"] != nil || $0["name"] != nil) } ?? ($0 is String) }) {
                sections = [Section(rows: try list(a, "sections"))]         // rows straight away
            } else {
                for (i, v) in a.enumerated() {
                    if let inner = v as? [Any] { sections.append(Section(rows: try list(inner, "sections[\(i)]"))); continue }
                    guard let o = v as? [String: Any] else { throw C9Error("“sections[\(i)]” must be an object with title and rows.") }
                    try AnswerRead.only(o, ["title", "rows"], ["name", "items", "entries", "players"], "sections[\(i)].")
                    guard let r = within(o) else { throw C9Error("“sections[\(i)].rows” is missing: give the rows of this section as a list.") }
                    sections.append(Section(title: AnswerRead.first(o, ["title", "name"], 60), rows: try list(r, "sections[\(i)].rows")))
                }
            }
        }
        if let r = AnswerRead.any(j, "rows", "items") { if let s = r as? String { sections += try AnswerList.lines(s) } else { sections.append(Section(rows: try list(r, "rows"))) } }
        sections.removeAll { $0.rows.isEmpty }
        if let q = AnswerRead.ask(j["ask"]) {
            for i in sections.indices { for k in sections[i].rows.indices where sections[i].rows[k].ask == nil && sections[i].rows[k].open == nil {
                let t = sections[i].rows[k].text
                sections[i].rows[k].ask = q.contains("{}") ? q.replacingOccurrences(of: "{}", with: t) : q + ": " + t
            } }
        }
        let n = rows.count
        guard n > 0 else { throw C9Error("A list needs “rows”, a line for each, e.g. \"rows\":\"# Goalkeepers\\n1 | Robert Sánchez | Spain\\n12 | Filip Jörgensen | Denmark\".") }
        guard n <= AnswerList.most else { throw C9Error("The list has \(n) rows; a card takes at most \(AnswerList.most). Give the ones that matter most.") }
        subtitle = AnswerRead.first(j, ["subtitle"], 120)
        pic = try AnswerRead.picture(j["picture"], "picture")
        if AnswerRead.has(j["columns"]) {
            guard let c = AnswerRead.number(j["columns"]), c == 1 || c == 2 else { throw C9Error("“columns” must be 1 or 2.") }
            columns = Int(c)
        }
        if let (s, u) = AnswerRead.source(j["source"]) { source = s; sourceURL = u }
        people = AnswerRow.people(rows)
    }
    var words: String {
        var l = [subtitle].compactMap { $0 }
        for s in sections { if let t = s.title { l.append(t + ":") }; l += s.rows.map { (s.title == nil ? "" : "  ") + $0.words } }
        if let source { l.append(source) }
        return l.joined(separator: "\n")
    }
}

private struct AnswerTable {
    var head: [String] = [], rows: [[String]] = [], mark: Int?, note: String?, source: String?, sourceURL: URL?
    var numeric: [Bool] = []
    /// Which column holds the names: the second when the first one only counts the rows.
    var main = 0

    init(_ j: [String: Any]) throws {
        if AnswerRead.has(j["head"]) {
            guard let h = (j["head"] as? String).map({ AnswerRead.parts($0) as [Any] }) ?? j["head"] as? [Any], h.count <= 10 else { throw C9Error("“head” must be at most 10 column names, e.g. \"Club | P | W | Pts\".") }
            head = h.map { AnswerRead.text($0, 40) ?? "" }
        }
        var written: [Any]?
        if let s = j["rows"] as? String {
            // Lines of cells. A table as people write it in text files has a line of dashes under its head.
            var l = s.split(whereSeparator: \.isNewline).map { AnswerRead.parts(String($0)) }.filter { !$0.allSatisfy(\.isEmpty) }
            let rule = l.firstIndex { $0.allSatisfy { !$0.isEmpty && $0.allSatisfy { "-:–—".contains($0) } } }
            if let r = rule { l.remove(at: r); if r == 1, head.isEmpty { head = l.removeFirst().map { AnswerRead.text($0, 40) ?? "" } } }
            if let f = l.first, !head.isEmpty, f == head { l.removeFirst() }
            written = l
        }
        guard let raw = written ?? j["rows"] as? [Any], !raw.isEmpty else { throw C9Error("A table needs “rows”, a line for each with its cells in the order of head, e.g. \"rows\":\"Arsenal | 16 | 39\\nChelsea | 16 | 34\".") }
        guard raw.count <= 100 else { throw C9Error("“rows” has \(raw.count) rows; a card takes at most 100. Give the ones that matter most.") }
        var cells: [[Any?]] = []
        for (i, v) in raw.enumerated() {
            if let a = v as? [Any] { cells.append(a.map { $0 is NSNull ? nil : $0 }) }
            else if let o = v as? [String: Any] {
                if let c = o["cells"] as? [Any] ?? o["values"] as? [Any] { cells.append(c.map { $0 is NSNull ? nil : $0 }); continue }
                guard !head.isEmpty, o.keys.contains(where: head.contains) else { throw C9Error("“rows[\(i)]” must be a list of cells in the order of head, e.g. [\"Arsenal\",16,39].") }
                cells.append(head.map { o[$0] is NSNull ? nil : o[$0] })
            } else { throw C9Error("“rows[\(i)]” must be a list of cells, e.g. [\"Arsenal\",16,39].") }
        }
        let n = max(cells.map(\.count).max() ?? 0, head.count)
        guard (1...10).contains(n) else { throw C9Error("The table has \(n) columns; a card takes 1 to 10.") }
        // A head that leaves out the names' column, as people write it.
        if head.count == n - 1, n > 1, cells.allSatisfy({ $0.count == n }), let f = cells.first?[0], f is String { head.insert("", at: 0) }
        head += [String](repeating: "", count: n - head.count)
        // Numbers of one column get the same number of places, so that their digits stand under each other.
        let places: [Int?] = (0..<n).map { c in
            let v = cells.compactMap { r -> Double? in guard c < r.count, let x = r[c] as? NSNumber, !AnswerRead.isBool(x) else { return nil }; return x.doubleValue }
            guard v.contains(where: { $0 != $0.rounded() }) else { return nil }
            // All that was given, as in rates of exchange, but no more than four; of large numbers two.
            func exact(_ d: Double) -> Int { let most = abs(d) >= 1000 ? 2 : 4; return (0...most).first { abs(d * pow(10, Double($0)) - (d * pow(10, Double($0))).rounded()) < 1e-6 } ?? (abs(d) < 1 ? 4 : 2) }
            return max(v.map(exact).max() ?? 1, 1)
        }
        let large = (0..<n).map { c in cells.contains { c < $0.count && ($0[c] as? NSNumber).map { abs($0.doubleValue) >= 10_000 } ?? false } }
        for (i, r) in cells.enumerated() {
            rows.append(try (0..<n).map { c in
                guard c < r.count, let v = r[c] else { return "" }
                if let d = v as? NSNumber, !AnswerRead.isBool(d), d.doubleValue.isFinite { return AnswerNumber.text(d.doubleValue, places: places[c], group: large[c]) }
                if let o = v as? [String: Any] { return AnswerRead.first(o, ["text", "value", "name"], 90) ?? "" }
                guard v is String || v is NSNumber else { throw C9Error("“rows[\(i)][\(c)]” must be a text or a number.") }
                return AnswerRead.text(v, 90) ?? ""
            })
        }
        guard rows.contains(where: { $0.contains { !$0.isEmpty } }) else { throw C9Error("All cells of the table are empty. Give each row as a list of texts and numbers.") }
        numeric = (0..<n).map { c in
            let some = rows.map { $0[c] }.filter { !$0.isEmpty }
            return !some.isEmpty && some.filter(AnswerNumber.like).count * 10 >= some.count * 7
        }
        // Among columns of words one that also has a word in it is read like them.
        if numeric.filter({ $0 }).count * 2 <= n - 1 { for c in 0..<n where numeric[c] && !rows.allSatisfy({ $0[c].isEmpty || AnswerNumber.like($0[c]) }) { numeric[c] = false } }
        if n > 1, numeric[0], !numeric[1] { main = 1 } else { numeric[0] = false }
        if AnswerRead.has(j["mark"]) {
            if let d = AnswerRead.number(j["mark"]) {
                guard d == d.rounded(), d >= 1, d <= Double(rows.count) else { throw C9Error("“mark” must be the number of a row, from 1 to \(rows.count).") }
                mark = Int(d) - 1
            } else if let s = AnswerRead.text(j["mark"], 90), let i = rows.firstIndex(where: { $0[main].localizedCaseInsensitiveCompare(s) == .orderedSame }) { mark = i }
            else { throw C9Error("“mark” must be the number of a row, counted from 1, or the text of its first cell.") }
        }
        note = AnswerRead.text(j["note"], 240)
        if let (s, u) = AnswerRead.source(j["source"]) { source = s; sourceURL = u }
    }
    var words: String {
        let l = (head.contains { !$0.isEmpty } ? [head] : []) + rows
        return (l.map { $0.joined(separator: "\t") } + [note, source].compactMap { $0 }).joined(separator: "\n")
    }
}

private struct AnswerChart {
    struct Series { var name: String? = nil, values: [Double?] }
    var line = false, labels: [String] = [], series: [Series] = [], unit = "", note: String?, source: String?, sourceURL: URL?
    static let most = 24

    init(_ j: [String: Any]) throws {
        switch AnswerRead.first(j, ["style", "type"], 20)?.lowercased() {
        case nil, "bars", "bar", "column", "columns": break
        case "line", "lines", "area", "curve": line = true
        case let s?: throw C9Error("“style” must be bars or line, not “\(clean(s, 30))”.")
        }
        func numbers(_ v: Any?, _ at: String) throws -> [Double?] {
            guard let a = v as? [Any] else { throw C9Error("“\(at)” must be a list of numbers.") }
            return try a.enumerated().map { i, x in
                if x is NSNull { return nil }
                guard let d = AnswerRead.number(x) else { throw C9Error("“\(at)[\(i)]” must be a number; put the unit in “unit”.") }
                guard abs(d) < 1e18 else { throw C9Error("“\(at)[\(i)]” is too large to draw; count in millions or billions and say so in “unit”.") }
                return d
            }
        }
        func pairs(_ a: [Any], _ at: String) throws {
            for (i, v) in a.enumerated() {
                var l: String?, x: Any?
                if let p = v as? [Any], p.count == 2 { l = AnswerRead.text(p[0], 40); x = p[1] }
                else if let o = v as? [String: Any] { l = AnswerRead.first(o, ["label", "name", "x", "text"], 40); x = o["value"] ?? o["y"] ?? o["amount"] }
                guard let x, x is NSNull || AnswerRead.number(x) != nil else { throw C9Error("“\(at)[\(i)]” must be a number, or a pair like [\"March\",12].") }
                labels.append(l ?? "\(i + 1)"); series[0].values.append(try numbers([x], at)[0])
            }
        }
        if AnswerRead.has(j["labels"]) {
            guard let a = j["labels"] as? [Any] else { throw C9Error("“labels” must be a list of texts, one for each value.") }
            labels = a.map { AnswerRead.text($0, 40) ?? "" }
        }
        if AnswerRead.has(j["series"]) {
            guard let a = j["series"] as? [Any], !a.isEmpty else { throw C9Error("“series” must be a list like [{\"name\":\"2026\",\"values\":[3,5,8]}].") }
            if a.allSatisfy({ AnswerRead.number($0) != nil || $0 is NSNull }) { series = [Series(values: try numbers(a, "series"))] }
            else {
                guard a.count <= 2 else { throw C9Error("“series” has \(a.count) rows of values; a card shows one or two. Choose them, or make a table.") }
                series = try a.enumerated().map { i, v in
                    if v is [Any] { return Series(values: try numbers(v, "series[\(i)]")) }
                    guard let o = v as? [String: Any] else { throw C9Error("“series[\(i)]” must be an object with name and values.") }
                    try AnswerRead.only(o, ["name", "values"], ["label", "title", "data"], "series[\(i)].")
                    return Series(name: AnswerRead.first(o, ["name", "label", "title"], 40), values: try numbers(AnswerRead.any(o, "values", "data"), "series[\(i)].values"))
                }
            }
        } else if let v = AnswerRead.any(j, "values", "points", "data") {
            if let o = v as? [String: Any] {
                guard !labels.isEmpty, labels.allSatisfy({ o[$0] != nil }) else { throw C9Error("“values” must be a list of numbers in the order of “labels”.") }
                series = [Series(values: try numbers(labels.map { o[$0]! }, "values"))]
            } else if let a = v as? [Any], labels.isEmpty, a.contains(where: { $0 is [Any] || $0 is [String: Any] }) { series = [Series(values: [])]; try pairs(a, "values") }
            else { series = [Series(values: try numbers(v, "values"))] }
        } else { throw C9Error("A chart needs “labels” and “values”, e.g. \"labels\":[\"Jan\",\"Feb\"],\"values\":[12,15].") }
        let n = series.map(\.values.count).max() ?? 0
        guard series.allSatisfy({ $0.values.count == n }) else { throw C9Error("Both series must have the same number of values.") }
        if labels.isEmpty { labels = (1...max(n, 1)).map(String.init) }
        guard labels.count == n else { throw C9Error("There are \(labels.count) labels for \(n) values; give one label for each value.") }
        guard (1...AnswerChart.most).contains(n) else { throw C9Error("The chart has \(n) points; a card takes 1 to \(AnswerChart.most). Put days together as weeks, or months as years.") }
        guard series.contains(where: { $0.values.contains { $0 != nil } }) else { throw C9Error("The chart has no numbers. Give “values” as a list of numbers.") }
        if n == 1 { line = false }
        unit = AnswerRead.text(j["unit"], 16) ?? ""
        places = AnswerChart.exact(series.flatMap(\.values).compactMap { $0 }, unit)
        note = AnswerRead.text(j["note"], 240)
        if let (s, u) = AnswerRead.source(j["source"]) { source = s; sourceURL = u }
    }
    /// As many places as the most exact value has; money has two or none.
    private var places = 0
    static func exact(_ all: [Double], _ unit: String) -> Int {
        let some = all.filter { abs($0) < 1e12 && $0 != $0.rounded() }
        if some.isEmpty { return 0 }
        if ["$", "€", "£", "US$", "CHF", "K", "ZK"].contains(unit), all.contains(where: { abs($0) >= 1 }) { return 2 }
        return (1...6).first { p in some.allSatisfy { let k = pow(10, Double(p)); return abs(($0 * k).rounded() - $0 * k) < 1e-6 * k } } ?? 3
    }
    func value(_ d: Double?) -> String { d.map { AnswerNumber.unit(AnswerNumber.text($0, places: abs($0) < 1e12 ? min(places, abs($0) >= 1000 ? 2 : 6) : nil, group: true), unit) } ?? "–" }
    var words: String {
        var l: [String] = []
        for (i, n) in labels.enumerated() {
            l.append("\(n): " + series.enumerated().map { k, s in (series.count > 1 ? "\(s.name ?? "\(k + 1)") " : "") + value(s.values[i]) }.joined(separator: ", "))
        }
        return (l + [note, source].compactMap { $0 }).joined(separator: "\n")
    }
}

private struct AnswerPictures {
    var all: [(pic: AnswerPic, caption: String?, shape: CGFloat?)] = [], caption: String?, source: String?, sourceURL: URL?
    init(_ j: [String: Any]) throws {
        let v = AnswerRead.any(j, "pictures", "images", "picture")
        guard let a = v as? [Any] ?? v.map({ [$0] }), !a.isEmpty else { throw C9Error("“pictures” is missing: give 1 to 9 https addresses, file paths or wiki:Name.") }
        guard a.count <= 9 else { throw C9Error("“pictures” has \(a.count) pictures; a card takes at most 9. Choose the best.") }
        for (i, x) in a.enumerated() {
            guard let p = try AnswerRead.picture(x, "pictures[\(i)]") else { throw C9Error("“pictures[\(i)]” is empty: give an https address, a file path or wiki:Name.") }
            if case .sign = p { throw C9Error("“pictures[\(i)]” must be a picture: an https address, a file path or wiki:Name.") }
            if case .symbol = p { throw C9Error("“pictures[\(i)]” must be a picture, not a symbol: an https address, a file path or wiki:Name.") }
            var shape: CGFloat?
            if case .file(let u) = p { shape = AnswerLoader.shape(u) }          // read now, so that nothing moves later
            all.append((p, (x as? [String: Any]).flatMap { AnswerRead.first($0, ["caption", "text", "title"], 200) }, shape))
        }
        caption = AnswerRead.text(j["caption"], 240)
        if let (s, u) = AnswerRead.source(j["source"]) { source = s; sourceURL = u }
    }
    var words: String { ([caption] + all.map(\.caption) + [source]).compactMap { $0 }.joined(separator: "\n") }
}

private struct AnswerLink {
    var url: URL, heading: String?, text: String?, site: String, pic: AnswerPic?
    init(_ j: [String: Any]) throws {
        guard let u = try AnswerRead.open(AnswerRead.any(j, "open", "url", "link"), "open") else { throw C9Error("A link needs “open”: the https address of the page.") }
        url = u
        heading = AnswerRead.first(j, ["heading", "title"], 140); text = AnswerRead.first(j, ["text", "detail", "description"], 300)
        let real = AnswerRead.site(u)
        site = AnswerRead.first(j, ["site", "source"], 60).map { AnswerLink.fits($0, real) ? $0 : $0 + " · " + real } ?? real
        pic = try AnswerRead.picture(AnswerRead.any(j, "picture", "image"), "picture")
        // The picture of a Wikipedia article is known where it comes from.
        if pic == nil, let h = u.host, h.hasSuffix(".wikipedia.org"), u.pathComponents.count > 2, u.pathComponents[1] == "wiki" { pic = .wiki(u.lastPathComponent.replacingOccurrences(of: "_", with: " "), h.split(separator: ".").first.map(String.init)) }
    }
    /// "The Guardian" and theguardian.com belong together. A name that has nothing of the address gets the address beside it.
    private static func fits(_ name: String, _ real: String) -> Bool {
        let n = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en"))
        if n.lowercased() == real.lowercased() { return true }
        // What somebody has registered: "bbc" of news.bbc.co.uk, "example" of apple.example.com.
        let own = real.lowercased().split(separator: ".").dropLast().last { !["co", "com", "org", "net", "gov", "ac", "edu", "or", "ne"].contains($0) }.map(String.init) ?? ""
        let w = n.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return !own.isEmpty && (w.joined().contains(own.filter { $0 != "-" }) || w.contains { $0.count >= 3 && !["the", "www", "news", "online", "shop"].contains($0) && own.contains($0) })
    }
    var words: String { [text, site, url.absoluteString].compactMap { $0 }.joined(separator: "\n") }
}

private struct AnswerTopic {
    var topic = "", text: String?, facts: [(String, String)] = [], pic: AnswerPic?, open: URL?, ask: String?
    init() {}
    init(_ j: [String: Any], lenient: Bool = false) throws {
        guard let t = AnswerRead.first(j, ["topic", "name", "title"], 120) else {
            if lenient { return }
            throw C9Error("“topic” is missing: the name of a person, place, club, animal, film or company, e.g. Cole Palmer.")
        }
        topic = t
        text = AnswerRead.first(j, ["text", "description"], 900, lines: true)
        if let o = j["facts"] as? [String: Any] { facts = o.keys.sorted().compactMap { k in AnswerRead.text(o[k], 90).map { (AnswerRead.text(k, 40) ?? "–", $0) } } }
        else if AnswerRead.has(j["facts"]) {
            guard let a = j["facts"] as? [Any] else { throw C9Error("“facts” must be a list like [{\"label\":\"Born\",\"value\":\"6 May 2002\"}].") }
            facts = try a.enumerated().map { i, v in
                if let p = v as? [Any], p.count == 2, let l = AnswerRead.text(p[0], 40), let x = AnswerRead.text(p[1], 90) { return (l, x) }
                guard let o = v as? [String: Any], let l = AnswerRead.first(o, ["label", "name", "title"], 40), let x = AnswerRead.first(o, ["value", "text"], 90) else { throw C9Error("“facts[\(i)]” must be an object with label and value.") }
                return (l, x)
            }
        }
        guard facts.count <= 8 else { throw C9Error("“facts” has \(facts.count) facts; a card takes at most 8.") }
        pic = try AnswerRead.picture(j["picture"], "picture")
        open = try AnswerRead.open(AnswerRead.any(j, "open", "url"), "open")
        ask = AnswerRead.ask(j["ask"])
    }
    var words: String { ([topic, text].compactMap { $0 } + facts.map { "\($0.0): \($0.1)" }).joined(separator: "\n") }
}

// MARK: - asking the web

/// One small request at a time and per caller, on a background thread. No cookies, nothing on the disk, https alone, and a
/// limit on size and time.
final class AnswerNet: NSObject, URLSessionDataDelegate {
    static let shared = AnswerNet()
    /// Tests answer instead of the web: an address, and what it gives (nil: not found). In a test nothing else is ever asked.
    static var feed: ((URL) -> Data?)?
    /// Tests of the session itself: the protocol class that stands in for the web.
    static var standIn: AnyClass?
    static let agent = "Claude9/0.8 (personal Mac assistant)"

    enum Trouble: Error { case missing, off, refused }
    private final class Job { var data = Data(), error: Error?, code = 0, hops = 0; let most: Int, end = DispatchSemaphore(value: 0); init(_ m: Int) { most = m } }
    private let lock = NSLock()
    private var jobs: [Int: Job] = [:]
    private func job(_ t: URLSessionTask) -> Job? { lock.lock(); defer { lock.unlock() }; return jobs[t.taskIdentifier] }

    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8; c.timeoutIntervalForResource = 8
        c.httpShouldSetCookies = false; c.httpCookieAcceptPolicy = .never; c.httpCookieStorage = nil
        c.urlCache = nil; c.requestCachePolicy = .reloadIgnoringLocalCacheData; c.urlCredentialStorage = nil
        c.httpMaximumConnectionsPerHost = 4
        // macOS would add the languages of the person by itself.
        c.httpAdditionalHeaders = ["User-Agent": AnswerNet.agent, "Accept-Language": "*"]
        if let s = AnswerNet.standIn { c.protocolClasses = [s] }
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    /// Background thread, up to 8 seconds.
    static func get(_ u: URL, most: Int) throws -> Data {
        guard !Safety.shared.stopped, Widgets.offstage || !ScreenLock.blocked, AnswerRead.isPublic(u) else { throw Trouble.refused }
        if let feed { guard let d = feed(u), d.count <= most else { throw Trouble.missing }; return d }
        guard !testMode || standIn != nil else { throw Trouble.off }
        return try shared.fetch(u, most)
    }
    private func fetch(_ u: URL, _ most: Int) throws -> Data {
        let j = Job(most)
        lock.lock()                                         // before it can answer
        let t = session.dataTask(with: u)
        jobs[t.taskIdentifier] = j
        lock.unlock()
        defer { lock.lock(); jobs[t.taskIdentifier] = nil; lock.unlock() }
        t.resume()
        guard j.end.wait(timeout: .now() + 9) == .success else { t.cancel(); throw Trouble.off }
        if j.code == 404 || j.code == 410 { throw Trouble.missing }
        if j.error != nil, j.code == 0 { throw Trouble.off }
        guard j.error == nil, j.code == 200, !j.data.isEmpty else { throw Trouble.refused }
        return j.data
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest, completionHandler go: @escaping (URLRequest?) -> Void) {
        guard let j = job(task) else { go(nil); return }
        j.hops += 1                                         // (the callbacks of one task come one after the other)
        guard let u = newRequest.url, AnswerRead.isPublic(u), !Safety.shared.stopped, j.hops <= 5 else { j.code = r.statusCode; go(nil); task.cancel(); return }
        var next = URLRequest(url: u); next.timeoutInterval = 8         // without a word about where it comes from
        go(next)
    }
    func urlSession(_ s: URLSession, dataTask t: URLSessionDataTask, didReceive r: URLResponse, completionHandler go: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let j = job(t), let h = r as? HTTPURLResponse else { go(.cancel); return }
        j.code = h.statusCode
        go(h.statusCode == 200 && r.expectedContentLength <= Int64(j.most) ? .allow : .cancel)
    }
    func urlSession(_ s: URLSession, dataTask t: URLSessionDataTask, didReceive d: Data) {
        guard let j = job(t) else { return }
        if j.data.count + d.count > j.most || Safety.shared.stopped { j.data = Data(); t.cancel() } else { j.data.append(d) }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) {
        guard let j = job(task) else { return }
        j.error = e; j.end.signal()
    }
    /// A site that wants a name and a password gets none.
    func urlSession(_ s: URLSession, task: URLSessionTask, didReceive c: URLAuthenticationChallenge, completionHandler go: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        go(c.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
    }
}

// MARK: - pictures

/// A picture made small, and what it needs to be seen on a dark card.
final class AnswerImage {
    let cg: CGImage
    /// It has see-through corners (a crest, a logo): it is shown whole and without a background…
    let cut: Bool
    /// …and on a light plate when it is so dark that it would vanish.
    let dark: Bool
    var shape: CGFloat { CGFloat(cg.width) / CGFloat(max(cg.height, 1)) }
    init(_ i: CGImage) {
        cg = i
        var c = false, d = false
        if ![.none, .noneSkipLast, .noneSkipFirst].contains(i.alphaInfo) {
            let n = 24
            var px = [UInt8](repeating: 0, count: n * n * 4)
            px.withUnsafeMutableBytes { b in
                guard let x = CGContext(data: b.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
                x.interpolationQuality = .medium
                x.draw(i, in: CGRect(x: 0, y: 0, width: n, height: n))
            }
            c = [0, n - 1, n * (n - 1), n * n - 1].filter { px[$0 * 4 + 3] < 128 }.count >= 2
            var light = 0.0, all = 0.0
            for p in 0..<n * n { let a = Double(px[p * 4 + 3]); light += 0.3 * Double(px[p * 4]) + 0.59 * Double(px[p * 4 + 1]) + 0.11 * Double(px[p * 4 + 2]); all += a }
            d = c && all > 0 && light / all < 0.24
        }
        cut = c; dark = d
    }
}

/// Brings pictures from files, the web and Wikipedia: four at a time, each only once, and small ones only. What was seen
/// a moment ago is kept in memory, never on the disk.
enum AnswerLoader {
    static let most = 6_000_000
    private static let types: Set<String> = ["public.jpeg", "public.png", "com.compuserve.gif", "org.webmproject.webp", "public.heic", "public.heif", "public.avif"]
    private static let fileTypes = types.union(["public.tiff", "com.microsoft.bmp"])

    /// Somebody who waits for a picture. Main thread.
    final class Ticket { fileprivate var then: ((AnswerImage?) -> Void)?; func cancel() { then = nil } }
    private static let line: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 4; q.qualityOfService = .userInitiated; q.name = "claude9.answers"; return q }()
    private static let kept: NSCache<NSString, AnswerImage> = { let c = NSCache<NSString, AnswerImage>(); c.totalCostLimit = 48_000_000; c.countLimit = 240; return c }()
    private static var waiting: [String: [Ticket]] = [:], failed: [String: Date] = [:]           // main thread

    private static func place(_ p: AnswerPic, _ side: Int) -> (Int, String) { let s = [128, 300, 640, 1000].first { $0 >= side } ?? 1000; return (s, "\(s) " + p.key) }
    /// Main thread. It was looked for a moment ago, and there is none.
    static func isLost(_ p: AnswerPic, side: Int) -> Bool { failed[place(p, side).1].map { $0.timeIntervalSinceNow > -60 } ?? false }

    /// Main thread. `side`: the longer one, in pixels. A picture that is there already is given at once, before this returns.
    static func get(_ p: AnswerPic, side: Int, then: @escaping (AnswerImage?) -> Void) -> Ticket? {
        let (side, key) = place(p, side)
        if let i = kept.object(forKey: key as NSString) { then(i); return nil }
        if let f = failed[key], f.timeIntervalSinceNow > -60 { then(nil); return nil }
        let t = Ticket(); t.then = then
        if waiting[key] != nil { waiting[key]!.append(t); return t }
        waiting[key] = [t]
        line.addOperation {
            // The card may have been closed while this one stood in the line.
            guard DispatchQueue.main.sync(execute: { () -> Bool in
                if waiting[key]?.contains(where: { $0.then != nil }) == true { return true }
                waiting[key] = nil; return false
            }) else { return }
            var again = false
            let i: AnswerImage? = autoreleasepool {
                do { return try bring(p, side) } catch { if case AnswerNet.Trouble.off = error { again = true }; return nil }
            }
            // Not its fault: there was no way to the web, or nothing may be read now.
            if i == nil, Safety.shared.stopped || (!Widgets.offstage && ScreenLock.blocked) { again = true }
            if let i { kept.setObject(i, forKey: key as NSString, cost: i.cg.bytesPerRow * i.cg.height) }
            DispatchQueue.main.async {
                if i == nil, !again { failed[key] = Date(); if failed.count > 400 { failed = [:] } }
                let all = waiting.removeValue(forKey: key) ?? []
                for t in all { t.then?(i) }
            }
        }
        return t
    }
    /// Tests begin afresh.
    static func forget() { kept.removeAllObjects(); failed = [:] }

    /// Background thread.
    static func bring(_ p: AnswerPic, _ side: Int) throws -> AnswerImage? {
        switch p {
        case .symbol, .sign: return nil
        case .file(let u):
            guard !Safety.shared.stopped, Widgets.offstage || !ScreenLock.blocked, let s = source(u) else { return nil }
            return small(s, side, fileTypes).map(AnswerImage.init)
        case .web(let u): return decode(try AnswerNet.get(u, most: most), side)
        case .wiki(let name, let lang):
            guard let page = try AnswerWiki.page(name, lang.map { [$0] } ?? ["en", AnswerWiki.own], sure: true) else { return nil }
            // The small one is made for cards; the original only where the card is larger, and if it is not a giant.
            if side > 400, let o = page.original, let d = try? AnswerNet.get(o, most: most), let i = decode(d, side) { return i }
            guard let t = page.thumb else { return nil }
            return decode(try AnswerNet.get(t, most: most), side)
        }
    }
    static func decode(_ d: Data, _ side: Int) -> AnswerImage? {
        guard d.count <= most, let s = CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return small(s, side, types).map(AnswerImage.init)
    }
    private static func source(_ u: URL) -> CGImageSource? {
        guard let r = try? u.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), r.isRegularFile == true, (r.fileSize ?? .max) <= 120_000_000 else { return nil }
        return CGImageSourceCreateWithURL(u as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
    }
    /// The size is read before anything is unpacked, and what the bytes are is taken from the bytes.
    private static func measure(_ s: CGImageSource, _ allowed: Set<String>) -> (Int, CGSize)? {
        guard let type = CGImageSourceGetType(s) as String?, allowed.contains(type), CGImageSourceGetCount(s) > 0 else { return nil }
        let at = type.hasPrefix("public.he") ? CGImageSourceGetPrimaryImageIndex(s) : 0
        guard let p = CGImageSourceCopyPropertiesAtIndex(s, at, nil) as? [CFString: Any], let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w < 60_000, h < 60_000, w * h <= 50_000_000 else { return nil }
        let turned = ((p[kCGImagePropertyOrientation] as? Int) ?? 1) > 4
        return (at, turned ? CGSize(width: h, height: w) : CGSize(width: w, height: h))
    }
    private static func small(_ s: CGImageSource, _ side: Int, _ allowed: Set<String>) -> CGImage? {
        guard let (at, _) = measure(s, allowed) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, at, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                           kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary)
    }
    /// Width by height of a file's picture. Any thread.
    static func shape(_ u: URL) -> CGFloat? { source(u).flatMap { measure($0, fileTypes) }.map { $0.1.width / $0.1.height } }
}

// MARK: - Wikipedia

/// Asks Wikipedia for the summary of an article. It learns the name that was asked for, and nothing about the person.
enum AnswerWiki {
    struct Page {
        var title = "", what: String?, text = "", thumb: URL?, original: URL?, url: URL?, lang = "en"
    }
    /// The person's language as Wikipedia writes it.
    static var own: String = {
        let c = Locale(identifier: Locale.preferredLanguages.first ?? "en").language.languageCode?.identifier ?? "en"
        let l = ["nb": "no", "fil": "tl", "yue": "zh-yue"][c] ?? c
        return l.range(of: "^[a-z]{2,3}(-[a-z]+)?$", options: .regularExpression) != nil ? l : "en"
    }()
    private static let lock = NSLock()
    private static var kept: [String: Page?] = [:]
    static func forget() { lock.lock(); kept = [:]; lock.unlock() }

    static func address(_ lang: String, _ path: String, _ q: [(String, String)] = []) -> URL? {
        var c = URLComponents(); c.scheme = "https"; c.host = lang + ".wikipedia.org"; c.percentEncodedPath = path
        if !q.isEmpty { c.queryItems = q.map { URLQueryItem(name: $0.0, value: $0.1) }; c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B") }
        return c.url
    }
    static func summary(_ title: String, _ lang: String) -> URL? {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~()',!:")       // also not "/", which would be another path
        guard let t = title.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: safe) else { return nil }
        return address(lang, "/api/rest_v1/page/summary/" + t)
    }
    static func search(_ q: String, _ lang: String) -> URL? { address(lang, "/w/rest.php/v1/search/page", [("q", q), ("limit", "3")]) }

    /// Background thread. The article that a name means, in the first of these languages that has one. nil: there is none.
    /// It throws when Wikipedia could not be asked.
    /// `sure`: only the article of exactly this name, for a picture that will stand beside it.
    static func page(_ name: String, _ langs: [String] = [own, "en"], sure: Bool = false) throws -> Page? {
        var tried = Set<String>(), trouble: Error?
        for l in langs where tried.insert(l).inserted {
            let key = l + (sure ? "! " : " ") + name.lowercased()
            lock.lock(); let was = kept[key]; lock.unlock()
            if let was { if let was { return was }; continue }
            do {
                let p = try find(name, l, sure)
                lock.lock(); if kept.count > 200 { kept = [:] }; kept[key] = .some(p); lock.unlock()
                if let p { return p }
            } catch { trouble = trouble ?? error }
        }
        if let trouble { throw trouble }
        return nil
    }
    private static func find(_ name: String, _ lang: String, _ sure: Bool) throws -> Page? {
        var many = false                                    // the name belongs to several people or things
        func ask(_ title: String) throws -> Page? {
            guard let u = summary(title, lang) else { return nil }
            do { let d = try AnswerNet.get(u, most: 1_000_000), p = read(d, lang); if p == nil { many = many || lists(d) }; return p } catch AnswerNet.Trouble.missing { return nil }
        }
        // Straight to the article; also when the name was typed in small letters.
        for t in [name, AnswerRead.named(name)].reduce(into: [String](), { if !$0.contains($1) { $0.append($1) } }) { if let p = try ask(t) { return p } }
        guard !(sure && many), let u = search(String(name.prefix(200)), lang) else { return nil }
        let d: Data
        do { d = try AnswerNet.get(u, most: 1_000_000) } catch AnswerNet.Trouble.missing { return nil }
        for h in hits(d) where sure ? exactly(name, h) : alike(name, h) { if let p = try ask(h.key) { return p } }
        return nil
    }
    /// nil: not an article (a page that only lists what a word can mean, for one).
    static func read(_ d: Data, _ lang: String) -> Page? {
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        guard let title = AnswerRead.text(j["title"], 160), let type = j["type"] as? String, type == "standard" else { return nil }
        func web(_ v: Any?) -> URL? { ((v as? [String: Any])?["source"] as? String).flatMap(AnswerRead.https) }
        var p = Page(title: title, what: AnswerRead.text(j["description"], 160), text: AnswerRead.text(j["extract"], 4000) ?? "", thumb: web(j["thumbnail"]), lang: lang)
        if let o = j["originalimage"] as? [String: Any], let w = AnswerRead.number(o["width"]), let h = AnswerRead.number(o["height"]), w * h <= 9_000_000, let u = web(o), !["svg", "tif", "tiff"].contains(u.pathExtension.lowercased()) { p.original = u }
        p.url = (((j["content_urls"] as? [String: Any])?["desktop"] as? [String: Any])?["page"] as? String).flatMap(AnswerRead.https)
            ?? title.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed).flatMap { address(lang, "/wiki/" + $0) }
        if p.what == nil && p.text.isEmpty { return nil }
        return p
    }
    struct Hit { var key: String, names: [String] }
    static func hits(_ d: Data) -> [Hit] {
        ((try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["pages"] as? [[String: Any]] ?? []).prefix(3).compactMap { p in
            guard let k = p["key"] as? String ?? p["title"] as? String else { return nil }
            return Hit(key: k.replacingOccurrences(of: "_", with: " "), names: [p["title"] as? String, p["matched_title"] as? String].compactMap { $0 })
        }
    }
    /// The page only says which articles have this name.
    private static func lists(_ d: Data) -> Bool { (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["type"] as? String == "disambiguation" }
    /// The same name but for accents, capitals, dots and what stands in brackets.
    static func exactly(_ name: String, _ h: Hit) -> Bool {
        func bare(_ s: String) -> String { String((s.firstIndex(of: "(").map { s[..<$0] } ?? s[...]).folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }) }
        let want = bare(name)
        return !want.isEmpty && (h.names + [h.key]).contains { bare($0) == want }
    }
    /// Whether an article that the search found is what was meant. Another person with half the name is worse than nothing.
    static func alike(_ name: String, _ h: Hit) -> Bool {
        func words(_ s: String) -> [String] {
            s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }
        let small: Set<String> = ["the", "of", "a", "an", "de", "da", "la", "le", "der", "die", "das", "and", "fc"], want = words(name).filter { !small.contains($0) }
        guard !want.isEmpty else { return true }
        return (h.names + [h.key]).contains { n in
            let got = words(n)
            // Without spaces (Japanese, Chinese, Thai) the whole name has to be in there.
            if want.count == 1, got.count == 1, got[0].contains(want[0]) || want[0].contains(got[0]) && got[0].count > 2 { return true }
            let hit = want.filter { w in got.contains { $0 == w || near(w, $0) } }.count
            return hit * 3 >= want.count * 2
        }
    }
    /// One slip in a word of four letters or more, two in a long one.
    private static func near(_ a: String, _ b: String) -> Bool {
        let x = Array(a), y = Array(b), most = max(x.count, y.count) >= 8 ? 2 : 1
        // In a word of three letters another letter is another name (Tim, Tom); a missing one is a slip (Col, Cole).
        guard x.count >= 3, y.count >= 3, min(x.count, y.count) > 3 || x.count != y.count, abs(x.count - y.count) <= most, x.count <= 40, y.count <= 40 else { return false }
        var row = Array(0...y.count)
        for i in 1...x.count {
            var last = row[0]; row[0] = i
            for k in 1...y.count { let was = row[k]; row[k] = min(row[k] + 1, row[k - 1] + 1, last + (x[i - 1] == y[k - 1] ? 0 : 1)); last = was }
        }
        return row[y.count] <= most
    }
    /// The first two or three sentences, as many as make a good paragraph.
    static func opening(_ s: String) -> String {
        let t = NLTokenizer(unit: .sentence); t.string = s
        var out = "", n = 0
        t.enumerateTokens(in: s.startIndex..<s.endIndex) { r, _ in
            let one = s[r].trimmingCharacters(in: .whitespacesAndNewlines)
            if n > 0, out.count + one.count > 420 { return false }
            out += (out.isEmpty ? "" : " ") + one; n += 1
            return n < 3 && !(n == 2 && out.count > 240)
        }
        guard out.count > 520 else { return out }
        let cut = out.prefix(500)
        return cut[..<(cut.lastIndex(of: " ") ?? cut.endIndex)].trimmingCharacters(in: CharacterSet(charactersIn: " ,;:")) + "…"
    }
}

// MARK: - parts

/// A label that asks for its colour each time the card is laid out.
private final class AnswerLabel: NSTextField {
    var ink: CGFloat = 1
    static func make(_ size: CGFloat, _ weight: NSFont.Weight = .regular, _ ink: CGFloat = 1, lines: Int = 1, digits: Bool = false) -> AnswerLabel {
        let l = lines == 1 ? AnswerLabel(labelWithString: "") : AnswerLabel(wrappingLabelWithString: "")
        l.font = digits ? CardLook.digits(size, weight) : islandFont(size, weight)
        l.isSelectable = false; l.ink = ink; l.textColor = CardLook.white(ink)
        l.limit(lines)
        l.allowsDefaultTighteningForTruncation = true
        return l
    }
    func limit(_ lines: Int) {
        maximumNumberOfLines = lines
        cell?.wraps = lines != 1
        lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
        cell?.truncatesLastVisibleLine = true
    }
    func tone() { let c = CardLook.white(ink); if textColor != c { textColor = c } }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    /// The width its words need on one line.
    var need: CGFloat { stringValue.isEmpty ? 0 : ceil((stringValue as NSString).size(withAttributes: [.font: font!]).width) + 1 }
    /// Its height at a width; letters of some scripts are taller than others.
    func tall(_ w: CGFloat) -> CGFloat {
        // The marks of these scripts reach below the line that the font reports.
        let deep = stringValue.unicodeScalars.contains { (0x0F00...0x109F).contains($0.value) || (0x1780...0x17FF).contains($0.value) }
        return fitHeight(self, w + 4) + (deep ? 6 : 0)
    }
    /// Its letters begin at x (its frame keeps two points free at each side) and its first line at y.
    @discardableResult func put(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat? = nil, _ side: NSTextAlignment = .left) -> CGFloat {
        let h = h ?? tall(w)
        alignment = side
        frame = NSRect(x: x - 2, y: y, width: max(w, 0) + 4, height: h)
        return h
    }
}

enum AnswerLook {
    /// Mostly letters that are read from the right.
    static func isRight(_ all: [String]) -> Bool {
        var r = 0, l = 0
        for s in all.prefix(60) { for u in s.unicodeScalars.prefix(80) where u.properties.isAlphabetic { if (0x590...0x8FF).contains(u.value) || (0xFB1D...0xFEFC).contains(u.value) { r += 1 } else { l += 1 } } }
        return r > l
    }
    /// The same place seen in a mirror.
    static func flip(_ v: NSView, in w: CGFloat) { v.frame.origin.x = w - v.frame.maxX }
    /// Comes in softly, a little later than the one before.
    static func arrive(_ v: NSView, _ i: Int, rise: CGFloat = 7) {
        guard CardLook.moves else { return }
        v.wantsLayer = true
        guard let l = v.layer else { return }
        let at = CACurrentMediaTime() + Double(min(i, 12)) * 0.02
        let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.duration = 0.22
        let b = CardLook.springy("transform.translation.y", rise, 0, 0.4)
        for x in [a, b] { x.beginTime = at; x.fillMode = .backwards }
        l.add(a, forKey: "arrive"); l.add(b, forKey: "rise")
    }
}

/// A thin line between two parts.
private final class AnswerRule: NSView {
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; tone() }
    required init?(coder: NSCoder) { fatalError("not used") }
    func tone() { layer?.backgroundColor = CardLook.white(0.10).cgColor }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
}

/// A part of a card that the person's own hand presses, and no program: what it does counts as their word. It lights up
/// under the pointer.
private class AnswerPress: NSView, WidgetHand {
    var action: (() -> Void)?
    var name = ""
    var shades: (CGFloat, CGFloat, CGFloat) = (0, 0.09, 0.17)
    /// How far the light stands inside the frame, which may reach further to be hit easily.
    var round: CGFloat = 9
    private(set) var hot = false, down = false
    private func counts(_ e: NSEvent) -> Bool {
        if testMode, let f = Answers.byHand { return f(e) }
        guard let who = programBehind(e) else { return true }
        if e.type != .leftMouseUp, who != "Claude9" { Island.shared.refused(name, by: who) }
        return false
    }
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true; layer?.cornerRadius = round; layer?.cornerCurve = .continuous
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    /// All of it is one control, except where a smaller one lies on it. Without an action the card behind is dragged by it.
    override func hitTest(_ p: NSPoint) -> NSView? {
        guard let v = super.hitTest(p) else { return nil }
        var u: NSView? = v
        while let x = u, x !== self { if x is WidgetHand { return v }; u = x.superview }
        return action == nil ? nil : self
    }
    func light() { layer?.cornerRadius = round; layer?.backgroundColor = CardLook.white(action == nil ? 0 : down ? shades.2 : hot ? shades.1 : shades.0).cgColor }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseEntered(with e: NSEvent) { hot = true; light() }
    override func mouseExited(with e: NSEvent) { hot = false; light() }
    override func viewDidHide() { hot = false; down = false; light() }
    override func mouseDown(with e: NSEvent) { down = counts(e); light() }
    override func mouseDragged(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) {
        let go = down && counts(e) && bounds.contains(convert(e.locationInWindow, from: nil))
        down = false; light()
        if go, !Safety.shared.stopped { action?() }
    }
    override func isAccessibilityElement() -> Bool { action != nil }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { name }
    /// Any program can press this way. It counts while one of the features of macOS is on that press for people.
    override func accessibilityPerformPress() -> Bool {
        guard let action, !isHiddenOrHasHiddenAncestor, !Safety.shared.stopped, pressedForPeople || (testMode && Answers.byHand != nil) else { return false }
        action(); return true
    }
}

/// Only a symbol, with a light disc behind it while the pointer is on it.
private final class AnswerKey: AnswerPress {
    private let glyph = Glyph()
    var symbol: String { didSet { light() } }
    private let size: CGFloat, ink: CGFloat
    init(_ symbol: String, _ name: String, size: CGFloat = 11, ink: CGFloat = 0.66, action: (() -> Void)? = nil) {
        self.symbol = symbol; self.size = size; self.ink = ink
        super.init(frame: .zero)
        self.name = name; self.action = action; toolTip = name; shades = (0, 0.14, 0.24)
        addSubview(glyph); light()
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func light() { round = min(bounds.width, bounds.height) / 2; super.light(); glyph.set(symbol, size, .semibold, CardLook.solid(hot ? 1 : ink)) }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); glyph.frame = bounds; light() }
}

/// The place of a picture: quiet letters or a symbol until it is there, and for good when it does not come.
private final class AnswerFrame: NSView {
    private let plate = CALayer(), front = CALayer(), letters = AnswerLabel.make(10, .semibold, 0.66), glyph = Glyph()
    private var ticket: AnswerLoader.Ticket?, asked: AnswerPic?, image: AnswerImage?, tries = 0
    /// It has come, or it did not when it was looked for.
    private(set) var over = false
    private(set) var pic: AnswerPic?
    var circle = false { didSet { if circle != oldValue { needsLayout = true } } }
    var round: CGFloat = 7
    /// Stands there instead of letters until the picture comes: for pictures that have no name.
    var still: String?
    /// A large picture shows the whole of itself; a small one fills its place.
    var whole = false
    var pixels = 128
    /// It has come: its shape is known now.
    var onImage: (AnswerImage) -> Void = { _ in }
    /// It has come or it never will.
    var onEnd: () -> Void = {}
    var shape: CGFloat? { image?.shape }
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = CALayer(); wantsLayer = true
        for l in [plate, front] { l.masksToBounds = true; l.cornerCurve = .continuous; layer?.addSublayer(l) }
        front.minificationFilter = .trilinear; front.contentsGravity = .resizeAspect
        letters.alignment = .center
        addSubview(letters); addSubview(glyph)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func set(_ p: AnswerPic?, for words: String) {
        letters.stringValue = AnswerFrame.initials(words)
        guard p != pic else { return }
        pic = p; ticket?.cancel(); ticket = nil; asked = nil; over = false; tries = 0
        if image != nil { image = nil; CardLook.still { front.contents = nil } }
        if case .sign(let s)? = p { letters.stringValue = s }
        needsLayout = true
    }
    /// Main thread. Looks for the picture; again after the card was folded away, if it had not come by then.
    func start() {
        guard let p = pic, image == nil, asked != p else { return }
        if case .symbol = p { return }; if case .sign = p { return }
        asked = p
        var now = true
        ticket = AnswerLoader.get(p, side: pixels) { [weak self] i in
            guard let self, self.pic == p else { return }
            self.ticket = nil; self.over = true
            guard let i else {
                if self.tries < 6, !AnswerLoader.isLost(p, side: self.pixels) { self.tries += 1; self.asked = nil }         // `start` may ask once more
                self.onEnd(); return
            }
            self.image = i
            if !now, CardLook.moves, self.window != nil { let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.duration = 0.35; self.front.add(a, forKey: "come"); CardLook.soften(self.letters) }
            self.arrange()
            self.onImage(i); self.onEnd()
        }
        now = false
    }
    func stop() { ticket?.cancel(); ticket = nil; if image == nil { asked = nil } }
    override func layout() { super.layout(); arrange() }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); arrange() }

    func arrange() {
        let b = bounds
        guard b.width > 0, b.height > 0 else { return }
        let r = circle ? min(b.width, b.height) / 2 : min(round, b.height / 3)
        var name: String?, sign = false
        if case .symbol(let s)? = pic { name = s } else if case .sign? = pic { sign = true } else { name = still }
        let cut = image?.cut == true, dark = image?.dark == true
        CardLook.still {
            plate.frame = b; plate.cornerRadius = r
            plate.backgroundColor = CardLook.white(sign ? 0 : cut ? (dark ? 0.92 : 0) : 0.10).cgColor
            front.frame = cut ? b.insetBy(dx: dark ? b.width * 0.12 : 0, dy: dark ? b.height * 0.12 : 0) : b
            front.cornerRadius = cut ? 0 : r
            front.contents = image.flatMap { cut || whole ? $0.cg : AnswerFrame.crop($0.cg, to: b.width / b.height, face: circle) }
        }
        letters.isHidden = image != nil || name != nil; glyph.isHidden = name == nil || image != nil
        if let name { glyph.set(name, still == nil ? max(b.height * 0.44, 9) : 20, .medium, CardLook.solid(still == nil ? 0.7 : 0.4)); glyph.frame = b }
        let f = sign ? b.height * 0.82 : min(max(b.height * 0.36, 9), 26)
        letters.ink = 0.52; letters.tone()
        if letters.font?.pointSize != f { letters.font = islandFont(f, .semibold) }
        let h = ceil(letters.intrinsicContentSize.height)
        letters.frame = NSRect(x: -4, y: ((b.height - h) / 2).rounded(), width: b.width + 8, height: h); letters.alignment = .center
    }
    /// The part of a picture that fills a shape. Of an upright one the upper part, because that is where faces are.
    static func crop(_ i: CGImage, to shape: CGFloat, face: Bool) -> CGImage {
        let w = CGFloat(i.width), h = CGFloat(i.height), is_ = w / h
        guard shape.isFinite, shape > 0, abs(is_ - shape) > 0.01 else { return i }
        let r = is_ > shape ? CGRect(x: (w - h * shape) / 2, y: 0, width: h * shape, height: h)
                            : CGRect(x: 0, y: (h - w / shape) * (face ? 0.06 : is_ < 0.9 ? 0.2 : 0.4), width: w, height: w / shape)
        return i.cropping(to: r.integral) ?? i
    }
    /// "Robert Sánchez" → "RS"; one sign where the script has no capitals.
    static func initials(_ s: String) -> String {
        let w = s.split { !$0.isLetter && !$0.isNumber }
        guard let a = w.first?.first else { return String(s.prefix(1)) }
        guard a.isCased, w.count > 1, let b = w.last?.first, b.isCased else { return String(a).uppercased() }
        return (String(a) + String(b)).uppercased()
    }
}

/// As much as there is room for; the rest is scrolled to. Where more lies behind an edge, the rows fade out there (through a
/// mask, so that whatever the card is made of shows). Parts in `lids` stay on top and do not scroll.
private final class AnswerScroll: NSView {
    private final class Flat: NSView {
        override var isFlipped: Bool { true }
        /// Its views are for the eye only.
        var quiet = false
        override func hitTest(_ p: NSPoint) -> NSView? { quiet ? nil : super.hitTest(p) }
    }
    private let hold = Flat(), area = NSScrollView(), veil = CAGradientLayer(), above = CAGradientLayer()
    let inside: NSView
    private let top = Flat()
    var lids: NSView { top }
    /// The height at the top that belongs to what stays there.
    var lid: CGFloat = 0
    /// How far it is scrolled now.
    var onScroll: (CGFloat) -> Void = { _ in }
    override var isFlipped: Bool { true }
    init(_ inside: NSView) {
        self.inside = inside
        super.init(frame: .zero)
        wantsLayer = true; hold.wantsLayer = true; top.wantsLayer = true; top.quiet = true; top.layer?.masksToBounds = true
        area.drawsBackground = false; area.borderType = .noBorder; area.hasVerticalScroller = true; area.scrollerStyle = .overlay
        area.autohidesScrollers = true; area.scrollerKnobStyle = .light; area.automaticallyAdjustsContentInsets = false
        area.contentView.drawsBackground = false
        area.documentView = inside
        area.contentView.postsBoundsChangedNotifications = true
        addSubview(hold); hold.addSubview(area); addSubview(top)
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: area.contentView)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    private(set) var more = false
    func fit(_ r: NSRect, need: CGFloat) {
        frame = r; hold.frame = bounds; area.frame = bounds; top.frame = bounds
        more = need > r.height + 0.5
        inside.setFrameSize(NSSize(width: r.width, height: max(need, r.height)))
        area.verticalScrollElasticity = more ? .automatic : .none
        area.hasVerticalScroller = more
        area.scrollerInsets = NSEdgeInsets(top: lid + 2, left: 0, bottom: 6, right: 0)
        let most = max(need - r.height, 0)
        if area.contentView.bounds.minY > most { scroll(to: most) }
        moved()
    }
    func wheel(_ e: NSEvent) { if more { area.scrollWheel(with: e) } }
    func scroll(to y: CGFloat) { area.contentView.scroll(to: NSPoint(x: 0, y: min(max(y, 0), max(inside.frame.height - bounds.height, 0)))); area.reflectScrolledClipView(area.contentView) }
    @objc private func moved() {
        let y = area.contentView.bounds.minY, h = max(bounds.height, 1), left = inside.frame.height - h - y
        onScroll(max(y, 0))
        CardLook.still {
            guard more else { hold.layer?.mask = nil; top.layer?.mask = nil; return }
            let clear = NSColor.black.withAlphaComponent(0).cgColor, full = NSColor.black.cgColor       // a mask knows only how solid
            let head = lid, up = min(max(y, 0), 14), low = min(max(left, 0), 30)
            for (m, l) in [(veil, hold.layer), (above, top.layer)] {
                m.frame = bounds; m.startPoint = CGPoint(x: 0.5, y: 0); m.endPoint = CGPoint(x: 0.5, y: 1)
                if l?.mask !== m { l?.mask = m }
            }
            veil.colors = [y > 0.5 ? clear : full, y > 0.5 ? clear : full, full, full, low > 0.5 ? clear : full]
            veil.locations = [0, (max(head - 3, 0)) / h, (max(head - 3, 0) + max(up, 0.01)) / h, 1 - low / h, 1].map { NSNumber(value: Double(min(max($0, 0), 1))) }
            above.colors = [full, full, low > 0.5 ? clear : full]
            above.locations = [0, NSNumber(value: Double(1 - low / h)), 1]
        }
    }
}

// MARK: - the body they share

/// Its content can be exchanged while it is on show (Answers.update), and its pictures are looked for only then.
private class AnswerBody: GalleryBody {
    var told: AnswerTold?
    var fresh = true                                    // nothing of it has been seen yet
    var begun = false                                   // it came while Claude was still writing it, and grew
    var frames: [AnswerFrame] { [] }
    let tail = AnswerLabel.make(11, .regular, 0.52), tailPress = AnswerPress(frame: .zero)
    private var tailURL: URL?
    /// Mostly right to left: the card is laid out in a mirror.
    var right = false

    override init(_ args: [String: Any] = [:]) {
        super.init(args)
        tailPress.addSubview(tail); tailPress.round = 6; add(tailPress)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    func absorb(_ other: AnswerBody) -> Bool { false }
    func take(_ m: WidgetMaker) -> Bool {
        guard m.name == nameOfKind, let other = m.make() as? AnswerBody, type(of: other) == type(of: self), absorb(other) else { return false }
        if let t = other.told { told = t }
        if isOn { frames.forEach { $0.start() } }
        onChange()
        return true
    }
    var nameOfKind: String { "" }
    /// Pictures that could not come (no network, the emergency stop) are looked for again.
    override var every: Double? { frames.contains { $0.pic != nil } ? 20 : nil }
    override func tick() { frames.forEach { $0.start() } }
    override func live(_ on: Bool) {
        super.live(on)
        if on { frames.forEach { $0.start() } } else { frames.forEach { $0.stop() } }
    }
    func setTail(_ s: String?, _ u: URL?) {
        tail.stringValue = s ?? ""; tailURL = u; tailPress.isHidden = s == nil
        tailPress.name = s.map { "Open \($0)" } ?? ""; tailPress.toolTip = u?.absoluteString
        tailPress.action = u == nil ? nil : { [weak self] in if let u = self?.tailURL { Answers.open(u) } }
    }
    /// The small line with the source. Says how much height it takes.
    func placeTail(_ y: CGFloat, _ w: CGFloat) -> CGFloat {
        guard !tailPress.isHidden else { return 0 }
        let tw = min(tail.need, w), h = tail.tall(tw)
        tailPress.frame = NSRect(x: right ? w - tw - 6 : -6, y: y - 2, width: tw + 12, height: h + 4)
        tail.put(6, 2, tw, h)
        return h
    }
    private func tone(_ v: NSView) { for s in v.subviews { if let l = s as? AnswerLabel { l.tone() } else if let r = s as? AnswerRule { r.tone() } else { tone(s) } } }
    func arrange(_ w: CGFloat) -> CGFloat { 0 }
    final override func place(_ w: CGFloat) -> CGFloat { tone(self); return arrange(w) }
    /// The title that the card shows above.
    var above: String { (superview as? WidgetCard)?.widget.title ?? "" }
    static func same(_ a: String, _ b: String) -> Bool {
        func f(_ s: String) -> String { String(s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }) }
        return f(a) == f(b)
    }
}

// MARK: - list

private final class AnswerRowView: AnswerPress {
    let lead = AnswerLabel.make(12, .regular, 0.52, digits: true), text = AnswerLabel.make(13, .regular, 1), detail = AnswerLabel.make(11.5, .regular, 0.66), trail = AnswerLabel.make(12.5, .medium, 0.66, digits: true)
    let pic = AnswerFrame(), sign = Glyph()
    private var page: AnswerKey?
    private(set) var row = AnswerRow()
    /// The columns that all rows of the list share.
    struct Grid { var lead: CGFloat = 0, leadRight = true, trail: CGFloat = 0, pic: CGFloat = 0, low = false, wrap = false, right = false; var before: CGFloat { (lead > 0 ? lead + 9 : 0) + (pic > 0 ? pic + 10 : 0) } }
    static let gutter: CGFloat = 18                      // to the right of the words: the light reaches there, and the sign stands in it

    override init(frame: NSRect) {
        super.init(frame: frame)
        round = 10
        for v in [lead, pic, text, detail, trail, sign] as [NSView] { addSubview(v) }
        sign.isHidden = true
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func set(_ r: AnswerRow, people: Bool, pics: Bool) {
        row = r
        lead.stringValue = r.lead ?? ""; text.stringValue = r.text; detail.stringValue = r.detail ?? ""; trail.stringValue = r.trail ?? ""
        pic.circle = people; pic.set(r.pic, for: r.text); pic.isHidden = !pics
        // The row asks Claude; a page beside that has a small key of its own.
        let both = r.open != nil && r.ask != nil
        action = r.ask.map { q in { Answers.ask(q) } } ?? r.open.map { u in { Answers.open(u) } }
        name = [r.lead, r.text, r.detail, r.trail].compactMap { $0 }.joined(separator: ", ")
        toolTip = r.ask ?? r.open.map { $0.isFileURL ? $0.path : $0.absoluteString }
        page?.removeFromSuperview(); page = nil
        if both, let u = r.open { let k = AnswerKey("arrow.up.right", "Open \(AnswerRead.site(u))", size: 9) { Answers.open(u) }; k.isHidden = true; page = k; addSubview(k) }
        light()
    }
    override func light() {
        super.light()
        let on = hot && action != nil
        sign.isHidden = !on || page != nil; page?.isHidden = !on
        if on, page == nil { sign.set(row.ask != nil ? "bubble.left.fill" : "arrow.up.right", 8.5, .bold, CardLook.solid(0.66)) }
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { action == nil ? .staticText : .button }

    private var trailNeed: CGFloat { trail.need }
    /// The width that shows all of it on its lines.
    func natural(_ g: Grid) -> CGFloat {
        let t = trailNeed
        return g.before + (g.low && !detail.stringValue.isEmpty ? max(text.need, detail.need + (t > 0 ? t + 10 : 0)) : max(text.need, detail.need) + (t > 0 ? t + 12 : 0))
    }
    /// Places its parts for a width of the words, and says how tall it is.
    func fit(_ w: CGFloat, _ g: Grid) -> CGFloat {
        let o: CGFloat = 8, x = o + g.before, t = min(trailNeed > 0 ? max(trailNeed, g.trail) : 0, w * 0.45), hasDetail = !detail.stringValue.isEmpty
        let low = g.low && hasDetail                    // the value stands in the second line, so that the name gets the whole first one
        let tw = max(w - g.before - (t > 0 && !low ? t + 12 : 0), 30), dw = max(w - g.before - (t > 0 ? t + (low ? 10 : 12) : 0), 30)
        let lines = g.wrap && text.need > tw ? 2 : 1, dl = g.wrap && detail.need > dw ? 2 : 1
        if text.maximumNumberOfLines != lines { text.limit(lines) }; if detail.maximumNumberOfLines != dl { detail.limit(dl) }
        let th = text.tall(tw), dh = hasDetail ? detail.tall(dw) : 0
        let words = th + (hasDetail ? dh + 1 : 0), h = ceil(max(words + (hasDetail ? 9 : 12), g.pic > 0 ? g.pic + (hasDetail ? 10 : 8) : 0))
        let y = ((h - words) / 2).rounded(), a: NSTextAlignment = g.right ? .right : .left, z: NSTextAlignment = g.right && g.trail == 0 ? .left : .right
        text.put(x, y, tw, th, a)
        detail.isHidden = !hasDetail; detail.put(x, y + th + 1, dw, dh, a)
        text.toolTip = lines == 1 && text.need > tw + 1 ? text.stringValue : nil
        let first = lines > 1 || dl > 1 || (g.wrap && g.pic == 0) ? y : (h - 16) / 2         // a time or a price belongs to the first line; beside a picture to its middle
        let lh = lead.tall(g.lead); lead.isHidden = g.lead == 0
        lead.put(o, (first + (16 - lh) / 2).rounded(), g.lead, lh, g.leadRight || g.right ? .right : .left)
        pic.frame = NSRect(x: o + (g.lead > 0 ? g.lead + 9 : 0), y: ((h - g.pic) / 2).rounded(), width: g.pic, height: g.pic)
        let zh = trail.tall(t)
        trail.put(o + w - t, low ? y + th + 1 + ((dh - zh) / 2).rounded() : (first + (16 - zh) / 2).rounded(), t, zh, z)
        sign.frame = NSRect(x: o + w + 4, y: ((h - 12) / 2).rounded(), width: 12, height: 12)
        page?.frame = NSRect(x: o + w - 1, y: ((h - 18) / 2).rounded(), width: 18, height: 18)
        frame.size = NSSize(width: o + w + AnswerRowView.gutter, height: h)
        if g.right { for v in subviews { AnswerLook.flip(v, in: frame.width) } }
        return h
    }
}

private final class AnswerListBody: AnswerBody {
    private final class Part { let title = AnswerLabel.make(11.5, .semibold, 0.66); var rows: [AnswerRowView] = [], at: CGFloat = 0 }
    private final class Page: NSView { override var isFlipped: Bool { true } }
    private var d: AnswerList, parts: [Part] = []
    private let page = Page(), scroll: AnswerScroll, crest = AnswerFrame(), sub = AnswerLabel.make(12.5, .regular, 0.66, lines: 2)
    private var grid = AnswerRowView.Grid(), two = false, keys = false, wide: CGFloat = 300, added: [AnswerRowView] = []
    private static let most: CGFloat = 420, gap: CGFloat = 26, titled: CGFloat = 19
    private static let twoDigits: CGFloat = { let v = AnswerRowView(frame: .zero); v.lead.stringValue = "00"; return v.lead.need }()

    init(_ d: AnswerList) {
        self.d = d; scroll = AnswerScroll(page)
        super.init()
        page.wantsLayer = true
        crest.round = 9; crest.pixels = 128
        add(crest, sub, scroll)
        scroll.onScroll = { [weak self] y in self?.pin(y) }
        fill()
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var nameOfKind: String { "list" }
    override var frames: [AnswerFrame] { [crest] + parts.flatMap { $0.rows.map(\.pic) } }
    override func absorb(_ o: AnswerBody) -> Bool {
        guard let o = o as? AnswerListBody else { return false }
        // One that grows keeps every row where it stands, also when it is complete; only the new ones come in softly.
        let was = two
        begun = begun || o.begun; d = o.d
        if !begun { CardLook.soften(page) }
        fill()
        if begun, two != was { CardLook.soften(page) }
        return true
    }
    private func fill() {
        right = AnswerLook.isRight(d.rows.map(\.text))
        let pics = d.rows.contains { $0.pic != nil }
        while parts.count > d.sections.count { let p = parts.removeLast(); p.title.removeFromSuperview(); p.rows.forEach { $0.pic.stop(); $0.removeFromSuperview() } }
        while parts.count < d.sections.count { let p = Part(); parts.append(p); scroll.lids.addSubview(p.title) }
        for (p, s) in zip(parts, d.sections) {
            p.title.stringValue = s.title ?? ""
            while p.rows.count > s.rows.count { let v = p.rows.removeLast(); v.pic.stop(); v.removeFromSuperview() }
            while p.rows.count < s.rows.count { let v = AnswerRowView(frame: .zero); p.rows.append(v); page.addSubview(v); added.append(v) }
            for (v, r) in zip(p.rows, s.rows) { v.pic.pixels = 128; v.set(r, people: d.people, pics: pics) }
        }
        crest.set(d.pic, for: d.subtitle ?? ""); crest.isHidden = d.pic == nil
        sub.stringValue = d.subtitle ?? ""; sub.isHidden = d.subtitle == nil
        setTail(d.source, d.sourceURL)
        measure(pics)
    }
    private func measure(_ pics: Bool) {
        let rows = parts.flatMap(\.rows), detail = d.rows.contains { $0.detail != nil }, leads = d.rows.compactMap(\.lead)
        var g = AnswerRowView.Grid()
        g.lead = min(rows.map(\.lead.need).max() ?? 0, 74); g.leadRight = leads.allSatisfy { AnswerNumber.like($0) && $0.count <= 4 }
        // (After 9 comes 10: the rows that are there already should not have to move for it.)
        if begun, g.lead > 0, g.leadRight { g.lead = max(g.lead, AnswerListBody.twoDigits) }
        g.pic = pics ? (detail ? 28 : 22) : 0; g.right = right
        // Read from the right, values stand at the left edge; numbers among them get one width, so that their digits line up.
        if right, d.rows.allSatisfy({ $0.trail.map(AnswerNumber.like) ?? true }) { g.trail = min(rows.map(\.trail.need).max() ?? 0, 90) }
        // Two columns when they are wanted or worth it, and only when nearly every row can be read in full that way.
        var narrow = g; narrow.low = detail
        keys = d.rows.contains { $0.open != nil || $0.ask != nil }
        let half = (AnswerListBody.most - CardLook.edge * 2 - AnswerListBody.gap - (keys ? 8 : 0)) / 2
        let needs = rows.map { $0.natural(narrow) }, cut = needs.filter { $0 > half + 0.5 }.count
        two = d.columns != 1 && rows.count >= (d.columns == 2 ? begun ? 1 : 2 : 9) && cut * 8 <= rows.count && (needs.max() ?? 0) < half * 1.45
        if two { grid = narrow; wide = AnswerListBody.most; return }
        g.wrap = true; grid = g
        let need = max(rows.map { $0.natural(g) }.max() ?? 0, sub.need + (d.pic == nil ? 0 : 52), parts.map(\.title.need).max() ?? 0)
        wide = min(max(need + CardLook.edge * 2 + (keys ? 8 : 0), 300), AnswerListBody.most)
    }
    override var wish: CGFloat { wide }

    override func arrange(_ w: CGFloat) -> CGFloat {
        var y: CGFloat = 0
        if d.pic != nil {
            if !above.isEmpty { crest.set(d.pic, for: above) }
            crest.frame = NSRect(x: right ? w - 38 : 0, y: 0, width: 38, height: 38)
            let h = sub.tall(w - 50); sub.put(right ? 0 : 50, ((38 - h) / 2).rounded(), w - 50, h, right ? .right : .left)
            y = 50
        } else if d.subtitle != nil { y = sub.put(0, -7, w, nil, right ? .right : .left) + (scroll.lids.subviews.isEmpty ? 1 : 3) }
        // The rows.
        let free = keys ? w - 8 : w                 // so that the light of a row, with its sign, stays off the card's edge
        let colW = two ? (free - AnswerListBody.gap) / 2 : free
        var at: CGFloat = 0
        for (i, p) in parts.enumerated() {
            let has = !p.title.stringValue.isEmpty
            if i > 0 { at += has ? 15 : 8 }
            p.at = at
            if has { at += AnswerListBody.titled }
            let n = p.rows.count, cols = two && n > 1 ? 2 : 1, lines = (n + cols - 1) / cols
            let hs = p.rows.map { $0.fit(colW, grid) }
            // Down one column and then the other, as people read a list, unless the part is too long to be seen at once.
            // (While rows are being added each one keeps its place only when they go from side to side.)
            let down = !begun && CGFloat(lines) * (hs.max() ?? 30) < 330
            for l in 0..<lines {
                let mine = (0..<cols).map { down ? $0 * lines + l : l * cols + $0 }.filter { $0 < n }, h = mine.map { hs[$0] }.max() ?? 0
                for (c, k) in mine.enumerated() {
                    let v = p.rows[k], col = right ? cols - 1 - c : c
                    // The light reaches out of the column of words, to the left and for the sign to the right.
                    let left: CGFloat = right ? AnswerRowView.gutter : 8
                    v.frame.origin = NSPoint(x: 16 + (right ? w - free : 0) + (two && right && cols == 1 ? colW + AnswerListBody.gap : CGFloat(col) * (colW + AnswerListBody.gap)) - left, y: at + ((h - v.frame.height) / 2).rounded())
                }
                at += h
            }
        }
        let need = at + 2, h = min(need, AnswerListBody.most - (y > 30 ? 40 : 0))
        scroll.lid = parts.contains { !$0.title.stringValue.isEmpty } ? AnswerListBody.titled : 0
        // To both edges of the card: the light of the rows and the scroller stand outside the words.
        scroll.fit(NSRect(x: -16, y: y, width: w + 32, height: h), need: need)
        y += h
        if !tailPress.isHidden { y += 9; y += placeTail(y, w) } else { y -= 5 }
        if fresh, window != nil {
            fresh = false
            for (i, v) in parts.flatMap(\.rows).sorted(by: { $0.frame.minY < $1.frame.minY }).enumerated() { AnswerLook.arrive(v, i) }
        } else if begun, window != nil { for (i, v) in added.enumerated() { AnswerLook.arrive(v, i) } }
        added = []
        return y
    }
    /// Each part's title goes along with its rows and stays at the top until the next one takes its place.
    private func pin(_ y: CGFloat) {
        let w = scroll.bounds.width - 32
        for (i, p) in parts.enumerated() where !p.title.stringValue.isEmpty {
            var t = max(p.at - y, 0)
            if let n = parts[safe: i + 1], !n.title.stringValue.isEmpty || n.at - y < 0 { t = min(t, n.at - y - AnswerListBody.titled) }
            p.title.isHidden = t < -AnswerListBody.titled || t > scroll.bounds.height
            p.title.alphaValue = t < 0 ? max(1 + t / 9, 0) : 1             // gone before the edge would cut it
            p.title.put(16, t + 1, w, nil, right ? .right : .left)
        }
    }
    override func wheel(_ e: NSEvent) { scroll.wheel(e) }
    override var said: String { d.words }
}

// MARK: - table

private final class AnswerTableBody: AnswerBody {
    /// Draws the cells itself: a hundred rows of ten would be a thousand labels.
    private final class Cells: NSView {
        var d: AnswerTable?, widths: [CGFloat] = [], space = AnswerTableBody.space, right = false, isHead = false
        var inset: CGFloat = 16
        static let row: CGFloat = 27
        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func draw(_ dirty: NSRect) {
            guard let d else { return }
            let rows = isHead ? [d.head] : d.rows, total = widths.reduce(0, +) + CGFloat(max(widths.count - 1, 0)) * space
            for (i, r) in rows.enumerated() {
                let y = CGFloat(i) * Cells.row
                guard y + Cells.row >= dirty.minY, y <= dirty.maxY else { continue }
                let on = !isHead && i == d.mark
                if on {
                    petAccent.withAlphaComponent(0.24).setFill()
                    NSBezierPath(roundedRect: NSRect(x: inset - 8, y: y + 1, width: total + 16, height: Cells.row - 2), xRadius: 8, yRadius: 8).fill()
                }
                var x = inset
                for (c, s) in r.enumerated() where c < widths.count {
                    defer { x += widths[c] + space }
                    guard !s.isEmpty else { continue }
                    let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail
                    p.alignment = d.numeric[c] || (c == 0 && d.main == 1) || right ? .right : .left        // ones stand under ones in every script
                    let a = AnswerTableBody.style(d, c, head: isHead, on: on).merging([.paragraphStyle: p]) { $1 }, w = widths[c]
                    var t = NSAttributedString(string: s, attributes: a)
                    // Half a number is a wrong number: one that does not fit gets smaller instead.
                    let need = t.size().width
                    if need > w + 1, !isHead, AnswerNumber.like(s), let f = a[.font] as? NSFont { t = NSAttributedString(string: s, attributes: a.merging([.font: CardLook.digits(max(f.pointSize * w / need, 8))]) { $1 }) }
                    let h = ceil(t.size().height), at = right ? bounds.width - x - w : x
                    t.draw(with: NSRect(x: at, y: y + ((Cells.row - h) / 2).rounded(), width: w + 1, height: h), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
                }
            }
        }
    }
    static let space: CGFloat = 16
    static func style(_ d: AnswerTable, _ c: Int, head: Bool, on: Bool = false) -> [NSAttributedString.Key: Any] {
        if head { return [.font: islandFont(11.5, .medium), .foregroundColor: CardLook.white(0.52)] }
        let last = c == d.numeric.count - 1 && d.numeric.filter { $0 }.count > 3 && d.numeric[c]        // what many numbers come to stands in the last column
        let ink: CGFloat = on ? 1 : c == d.main || last ? 1 : c < d.main ? 0.52 : 0.66
        return [.font: d.numeric[c] || c < d.main ? CardLook.digits(13, on || last ? .semibold : .regular) : islandFont(13, on ? .semibold : .regular), .foregroundColor: CardLook.white(ink)]
    }
    private var d: AnswerTable
    private let head = Cells(), cells = Cells(), scroll: AnswerScroll, rule = AnswerRule(), note = AnswerLabel.make(11.5, .regular, 0.66, lines: 4)
    private var widths: [CGFloat] = [], wide: CGFloat = 300

    init(_ d: AnswerTable) {
        self.d = d; scroll = AnswerScroll(cells)
        super.init()
        head.isHead = true
        add(head, scroll, rule, note)
        fill()
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var nameOfKind: String { "table" }
    override func absorb(_ o: AnswerBody) -> Bool {
        guard let o = o as? AnswerTableBody else { return false }
        begun = begun || o.begun; d = o.d
        if !begun { CardLook.soften(cells) }
        fill(); return true
    }
    private func fill() {
        right = AnswerLook.isRight(d.rows.map { $0[d.main] })
        for v in [head, cells] { v.d = d; v.right = right; v.needsDisplay = true }
        note.stringValue = d.note ?? ""; note.isHidden = d.note == nil
        setTail(d.source, d.sourceURL)
        widths = d.head.indices.map { c in
            let h = ceil(NSAttributedString(string: d.head[c], attributes: AnswerTableBody.style(d, c, head: true)).size().width)
            return max(h, d.rows.enumerated().map { ceil(NSAttributedString(string: $0.element[c], attributes: AnswerTableBody.style(d, c, head: false, on: $0.offset == d.mark)).size().width) }.max() ?? 0, 10) + 1
        }
        wide = min(max(widths.reduce(0, +) + CGFloat(widths.count - 1) * AnswerTableBody.space + CardLook.edge * 2, 300), 420)
    }
    override var wish: CGFloat { wide }
    override func arrange(_ w: CGFloat) -> CGFloat {
        var col = widths
        // Many columns: when not even short names would leave room for the numbers, the columns move together, down to 10 points.
        let gaps = CGFloat(col.count - 1), least = col.indices.reduce(0) { $0 + (d.numeric[$1] ? col[$1] : min(col[$1], 110)) }
        let space = gaps == 0 ? 0 : min(max((w - least) / gaps, 10), AnswerTableBody.space).rounded(.down)
        var over = col.reduce(0, +) - (w - gaps * space)
        // Then the longest words give way, numbers never before them.
        for (words, least) in [(true, 56), (true, 34), (false, 24)] as [(Bool, CGFloat)] {
            while over > 0.5 {
                let can = col.indices.filter { (d.numeric[$0] != words) && col[$0] > least }
                guard let long = can.max(by: { col[$0] < col[$1] }) else { break }
                let next = can.filter { $0 != long }.map { col[$0] }.max() ?? 0, cut = min(over, max(col[long] - max(next, least), 2))
                col[long] -= cut; over -= cut
            }
        }
        // Room to spare goes to the names, so that the numbers stand at the edge.
        if over < 0 {
            if d.numeric.dropFirst(d.main + 1).contains(true) || col.count <= 2 { col[d.main] += -over } else { let e = -over / CGFloat(col.count - d.main); for c in d.main..<col.count { col[c] += e } }
        }
        for v in [head, cells] where v.widths != col || v.space != space { v.widths = col; v.space = space; v.needsDisplay = true }
        var y: CGFloat = 0
        let has = d.head.contains { !$0.isEmpty }
        head.isHidden = !has; rule.isHidden = !has
        if has { head.frame = NSRect(x: -16, y: -6, width: w + 32, height: Cells.row); rule.frame = NSRect(x: 0, y: 20, width: w, height: 1); y = 24 }
        let need = CGFloat(d.rows.count) * Cells.row, h = min(need, 400)
        scroll.fit(NSRect(x: -16, y: y, width: w + 32, height: h), need: need)
        y += h + 3
        if d.note != nil { y += 5; y += note.put(0, y, w, nil, right ? .right : .left) }
        if !tailPress.isHidden { y += 6; y += placeTail(y, w) }
        if d.note == nil && tailPress.isHidden { y -= 7 }
        if fresh, window != nil {
            fresh = false; AnswerLook.arrive(scroll, 1)
            // What is marked is in sight from the start.
            if let m = d.mark, CGFloat(m + 2) * Cells.row > h { scroll.scroll(to: CGFloat(m) * Cells.row - h / 2) }
        }
        return y
    }
    override func wheel(_ e: NSEvent) { scroll.wheel(e) }
    override var said: String { d.words }
    override func accessibilityChildren() -> [Any]? { nil }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityLabel() -> String? { d.words }
}

// MARK: - chart

/// Bars or a line. The first series has the accent, the second a quiet white.
private final class AnswerPlot: NSView {
    private final class Marks: NSView { override var isFlipped: Bool { true }; override func hitTest(_ p: NSPoint) -> NSView? { nil } }
    private enum Mode { case bars, rows, line }
    private(set) var d: AnswerChart
    private let marks = Marks(), bubble = AnswerLabel.make(12, .regular, 1)
    private var shapes: [[CAShapeLayer]] = [], glow = CAGradientLayer(), under = CAShapeLayer(), dots: [CAShapeLayer] = [], lines: [(Int, CAShapeLayer)] = [], guide = CALayer()
    private var mode = Mode.bars, direct = false, ticks: [Double] = [], step = 1.0, low = 0.0, high = 1.0, area = NSRect.zero, slot: CGFloat = 10, every = 1, names: CGFloat = 0, values: CGFloat = 0
    private var points: [[CGPoint?]] = [], drawn = NSSize.zero
    private(set) var pick: Int?
    private static let ends: CGFloat = 17, small: CGFloat = 11
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }

    init(_ d: AnswerChart) {
        self.d = d
        super.init(frame: .zero)
        wantsLayer = true
        marks.layer = CALayer(); marks.wantsLayer = true
        addSubview(marks); addSubview(bubble); bubble.isHidden = true
        under.fillColor = NSColor.black.cgColor; glow.mask = under; glow.startPoint = CGPoint(x: 0.5, y: 0); glow.endPoint = CGPoint(x: 0.5, y: 1)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    func set(_ n: AnswerChart) { show(nil); d = n; drawn = .zero; needsDisplay = true }

    // MARK: how it is laid out

    private func wide(_ s: String, _ size: CGFloat = AnswerPlot.small) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: CardLook.digits(size)]).width) + 1 }
    /// Decides the form for a width and says how tall it is.
    func plan(_ w: CGFloat) -> CGFloat {
        let all = d.series.flatMap(\.values).compactMap { $0 }, n = d.labels.count, lo = all.min() ?? 0, hi = all.max() ?? 1, label = d.labels.map { wide($0) }.max() ?? 0
        mode = d.line ? .line : .bars
        let texts = d.series.count == 1 ? d.series[0].values.map { $0 == nil ? "" : d.value($0) } : [], most = texts.map { wide($0) }.max() ?? 0, free = w / CGFloat(n)
        direct = mode == .bars && d.series.count == 1 && n <= 10 && most <= free - 5
        // Names too long to stand under a bar: the bars lie, and the names stand beside them.
        if mode == .bars, n <= 12, label > (direct ? free : (w - 40) / CGFloat(n)) - 3, n <= 6 || label > 84 {
            mode = .rows; direct = true
            names = min(label + 2, w * 0.45); values = d.series.flatMap(\.values).map { wide(d.value($0), 12) }.max() ?? 0
            low = min(lo, 0); high = max(hi, 0); if high == low { high = 1 }
            slot = d.series.count == 2 ? 40 : 29
            area = NSRect(x: names + 12, y: 0, width: max(w - names - values - 22, 30), height: slot * CGFloat(n))
            return area.maxY
        }
        // From zero, unless a line would then only be a flat stroke at the top.
        var from = min(lo, 0), to = max(hi, 0)
        if mode == .line, lo > 0, lo > hi * 0.4 { from = lo; to = hi } else if mode == .line, hi < 0, hi < lo * 0.4 { from = lo; to = hi }
        if to == from { if to == 0 { to = 1 } else { let e = abs(to) * 0.1; if mode == .line { from -= e; to += e } else if to > 0 { from = 0 } else { to = 0 } } }
        step = AnswerPlot.round((to - from) / 3.2)
        low = (from / step + 1e-9).rounded(.down) * step; high = (to / step - 1e-9).rounded(.up) * step
        if high <= low { high = low + step }
        ticks = stride(from: 0, through: ((high - low) / step).rounded(), by: 1).map { low + $0 * step }.map { abs($0) < step * 1e-6 ? 0 : $0 }
        let axis = direct ? 0 : (ticks.map { wide(tick($0), 10.5) }.max() ?? 0) + 9
        if direct { low = min(lo, 0); high = max(hi, 0); if high == low { high = 1 } }
        area = NSRect(x: axis, y: 20, width: w - axis, height: 132)
        if mode == .line { area.size.width -= max(min(wide(d.labels[n - 1]), 84) / 2 - 1, 4) }
        if direct, low < 0 { area.size.height += 16 }              // the values of bars that go down stand under them
        slot = mode == .line ? area.width / CGFloat(max(n - 1, 1)) : area.width / CGFloat(n)
        every = max(Int(ceil((min(label, 84) + 4) / slot)), 1)
        return area.maxY + AnswerPlot.ends + 4
    }
    /// 1, 2, 2.5 or 5 times a power of ten: the steps in which people count.
    static func round(_ raw: Double) -> Double {
        guard raw > 0, raw.isFinite else { return 1 }
        let p = pow(10, floor(log10(raw))), f = raw / p
        return (f <= 1 ? 1 : f <= 2 ? 2 : f <= 2.5 ? 2.5 : f <= 5 ? 5 : 10) * p
    }
    private var short: Bool { ["%", "°", "°C", "°F", "$", "€", "£", "¥", "₹"].contains(d.unit) }
    private func tick(_ v: Double) -> String { let s = AnswerNumber.short(v, step); return short ? AnswerNumber.unit(s, d.unit) : s }
    private func y(_ v: Double) -> CGFloat {
        let down: CGFloat = direct && low < 0 ? 16 : 0
        return area.maxY - down - (area.height - down) * CGFloat((v - low) / (high - low))
    }
    private func x(_ i: Int) -> CGFloat { mode == .line ? area.minX + (d.labels.count == 1 ? area.width / 2 : slot * CGFloat(i)) : area.minX + slot * (CGFloat(i) + 0.5) }

    /// A bar that is round only at its far end. Always the same number of points, so that one can grow into another.
    private static func bar(_ r: CGRect, _ way: CGVector) -> CGPath {
        let p = CGMutablePath(), k = min(4, r.width / 2, r.height / 2)
        if way.dy != 0 {
            let base = way.dy < 0 ? r.maxY : r.minY, end = way.dy < 0 ? r.minY : r.maxY, q = min(k, abs(end - base)) * way.dy
            p.move(to: pt(r.minX, base)); p.addLine(to: pt(r.minX, end - q)); p.addQuadCurve(to: pt(r.minX + k, end), control: pt(r.minX, end))
            p.addLine(to: pt(r.maxX - k, end)); p.addQuadCurve(to: pt(r.maxX, end - q), control: pt(r.maxX, end)); p.addLine(to: pt(r.maxX, base))
        } else {
            let base = way.dx > 0 ? r.minX : r.maxX, end = way.dx > 0 ? r.maxX : r.minX, q = min(k, abs(end - base)) * way.dx
            p.move(to: pt(base, r.minY)); p.addLine(to: pt(end - q, r.minY)); p.addQuadCurve(to: pt(end, r.minY + k), control: pt(end, r.minY))
            p.addLine(to: pt(end, r.maxY - k)); p.addQuadCurve(to: pt(end - q, r.maxY), control: pt(end, r.maxY)); p.addLine(to: pt(base, r.maxY))
        }
        p.closeSubpath()
        return p
    }
    private func ink(_ s: Int) -> CGColor { s == 0 ? petAccent.cgColor : CardLook.white(0.52).cgColor }

    /// The marks for the present size. `grow`: they rise from the line at zero.
    func build(grow: Bool) {
        guard bounds.width > 20 else { return }
        drawn = bounds.size
        marks.frame = bounds
        let old = shapes
        guard let host = marks.layer else { return }
        let n = d.labels.count, k = d.series.count
        CardLook.still { host.sublayers?.forEach { $0.removeFromSuperlayer() }; host.addSublayer(guide); guide.isHidden = true; guide.backgroundColor = CardLook.white(0.2).cgColor }
        dots = []; lines = []
        func grown(_ l: CAShapeLayer, _ from: CGPath, _ i: Int) {
            guard CardLook.moves else { return }
            let a = CardLook.springy("path", from, l.path, 0.5); a.beginTime = CACurrentMediaTime() + (grow ? Double(min(i, 12)) * 0.02 : 0); a.fillMode = .backwards
            l.add(a, forKey: "path")
        }
        if mode == .line {
            points = d.series.map { s in s.values.enumerated().map { i, v in v.map { pt(x(i), y($0)) } } }
            shapes = []
            for s in (0..<k).reversed() {
                let p = CGMutablePath(); var last: CGPoint?
                for q in points[s] { if let q { if last == nil { p.move(to: q) } else { p.addLine(to: q) } }; last = q }
                let l = CAShapeLayer(); l.fillColor = nil; l.strokeColor = ink(s); l.lineWidth = s == 0 ? 2.2 : 1.8; l.lineJoin = .round; l.lineCap = .round; l.path = p
                if s == 0, points[0].allSatisfy({ $0 != nil }), let a = points[0].first ?? nil, let z = points[0].last ?? nil {
                    let f = CGMutablePath(); f.addPath(p); let base = min(max(y(0), area.minY), area.maxY); f.addLine(to: pt(z.x, base)); f.addLine(to: pt(a.x, base)); f.closeSubpath()
                    CardLook.still { glow.frame = bounds; under.frame = bounds; under.path = f; glow.colors = [petAccent.withAlphaComponent(0.32).cgColor, petAccent.withAlphaComponent(0.02).cgColor] }
                    host.insertSublayer(glow, at: 0)
                    if grow, CardLook.moves { let b = CABasicAnimation(keyPath: "opacity"); b.fromValue = 0; b.duration = 0.4; b.beginTime = CACurrentMediaTime() + 0.3; b.fillMode = .backwards; glow.add(b, forKey: "show") }
                }
                host.addSublayer(l); lines.append((s, l))
                if grow, CardLook.moves { let a = CABasicAnimation(keyPath: "strokeEnd"); a.fromValue = 0; a.duration = 0.6; a.timingFunction = CAMediaTimingFunction(name: .easeOut); l.add(a, forKey: "draw") }
                // One point alone between two gaps would not be seen, and the newest one matters.
                for (i, q) in points[s].enumerated() { if let q, (points[s][safe: i - 1] ?? nil) == nil && (points[s][safe: i + 1] ?? nil) == nil || (i == n - 1 && s == 0) { let c = CAShapeLayer(); c.path = ellipse(q, 3, 3); c.fillColor = ink(s); host.addSublayer(c); lines.append((s, c)) } }
            }
            for s in 0..<k { let c = CAShapeLayer(); c.fillColor = s == 0 ? petAccent.cgColor : CardLook.white(1).cgColor; c.isHidden = true; host.addSublayer(c); dots.append(c) }
            return
        }
        points = []
        var new: [[CAShapeLayer]] = []
        for s in 0..<k {
            var row: [CAShapeLayer] = []
            for i in 0..<n {
                let l = CAShapeLayer(), v = d.series[s].values[i] ?? 0
                l.fillColor = ink(s)
                let path: CGPath, flat: CGPath
                if mode == .rows {
                    let zero = area.minX + area.width * CGFloat(-low / (high - low)), end = area.minX + area.width * CGFloat((v - low) / (high - low)), t: CGFloat = k == 2 ? 9 : 11
                    let top = slot * CGFloat(i) + (slot - t * CGFloat(k) - CGFloat(k - 1) * 3) / 2 + CGFloat(s) * (t + 3), way = CGVector(dx: v < 0 ? -1 : 1, dy: 0)
                    let long = v == 0 ? 0 : max(abs(end - zero), 2)
                    path = AnswerPlot.bar(CGRect(x: v < 0 ? zero - long : zero, y: top, width: long, height: t), way); flat = AnswerPlot.bar(CGRect(x: zero, y: top, width: 0, height: t), way)
                } else {
                    let t = k == 2 ? min(slot * 0.37, 20) : min(slot * 0.64, 40), left = x(i) - (k == 2 ? t + 1 : t / 2) + CGFloat(s) * (t + 2), zero = y(0), way = CGVector(dx: 0, dy: v < 0 ? 1 : -1)
                    let long = v == 0 ? 0 : max(abs(y(v) - zero), 1.5)
                    path = AnswerPlot.bar(CGRect(x: left, y: v < 0 ? zero : zero - long, width: t, height: long), way); flat = AnswerPlot.bar(CGRect(x: left, y: zero, width: t, height: 0), way)
                }
                l.path = path; l.isHidden = d.series[s].values[i] == nil
                host.addSublayer(l); row.append(l)
                if grow { grown(l, flat, i) } else if let was = old[safe: s]?[safe: i]?.path, old[s].count == n { grown(l, was, i) }
            }
            new.append(row)
        }
        shapes = new
    }
    /// The colours as they are now: the card may stand on another ground than when the marks were made.
    func tint() {
        CardLook.still {
            for (s, row) in shapes.enumerated() { row.forEach { $0.fillColor = ink(s) } }
            for (s, l) in lines { if l.fillColor == nil { l.strokeColor = ink(s) } else { l.fillColor = ink(s) } }
            guide.backgroundColor = CardLook.white(0.2).cgColor
        }
    }
    override func layout() { super.layout(); if bounds.size != drawn { build(grow: false); needsDisplay = true } }

    // MARK: words and lines

    override func draw(_ dirty: NSRect) {
        func write(_ s: String, _ size: CGFloat, _ a: CGFloat, _ at: NSRect, _ side: NSTextAlignment, _ weight: NSFont.Weight = .regular) {
            let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail; p.alignment = side
            let t = NSAttributedString(string: s, attributes: [.font: CardLook.digits(size, weight), .foregroundColor: CardLook.white(a), .paragraphStyle: p]), h = ceil(t.size().height)
            t.draw(with: NSRect(x: at.minX, y: at.midY - h / 2, width: at.width, height: h), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        func rule(_ y: CGFloat, _ a: CGFloat) { CardLook.white(a).setFill(); NSRect(x: area.minX, y: (y * 2).rounded() / 2 - 0.5, width: bounds.maxX - area.minX, height: 1).fill() }
        if mode == .rows {
            for (i, l) in d.labels.enumerated() {
                let r = NSRect(x: 0, y: slot * CGFloat(i), width: names, height: slot), dim: CGFloat = pick == nil || pick == i ? 1 : 0.52
                write(l, 12, dim == 1 ? 1 : 0.52, r, AnswerLook.isRight([l]) ? .right : .left)
                for (s, v) in d.series.enumerated() {
                    let t = slot / CGFloat(d.series.count) * 0.72, off = d.series.count == 2 ? (CGFloat(s) - 0.5) * 12 : 0
                    write(d.value(v.values[i]), 12, dim < 1 ? 0.52 : s == 0 ? 1 : 0.66, NSRect(x: bounds.maxX - values, y: r.midY + off - t / 2, width: values, height: t), .right, s == 0 ? .medium : .regular)
                }
            }
            if low < 0 { let z = area.minX + area.width * CGFloat(-low / (high - low)); CardLook.white(0.2).setFill(); NSRect(x: z.rounded() - 0.5, y: 2, width: 1, height: area.height - 4).fill() }
            return
        }
        if direct {
            rule(y(0), 0.2)
            for (i, v) in d.series[0].values.enumerated() {
                guard let v else { continue }
                let e = y(v), r = NSRect(x: x(i) - slot / 2, y: v < 0 ? max(e, y(0) + 2) + 1 : min(e, y(0)) - 17, width: slot, height: 16)
                write(d.value(v), 11, pick == nil || pick == i ? 1 : 0.52, r, .center, .medium)
            }
        } else {
            // A longer unit is said once, in the corner, where the value under the pointer stands later.
            if pick == nil, !short, !d.unit.isEmpty { write(d.unit, 10.5, 0.52, NSRect(x: 0, y: 0, width: bounds.width, height: 14), .right) }
            for t in ticks {
                rule(y(t), t == 0 && (low < 0 || mode == .bars) ? 0.24 : 0.10)
                write(tick(t), 10.5, 0.52, NSRect(x: 0, y: y(t) - 8, width: area.minX - 9, height: 16), .right)
            }
        }
        // Every name if there is room, otherwise every second, third…; the last one of a line always.
        let n = d.labels.count
        var free = CGFloat.greatestFiniteMagnitude
        for i in (0..<n).reversed() where mode == .line ? (n - 1 - i) % every == 0 : i % every == 0 {
            let room = slot * CGFloat(every) - 4, w = min(wide(d.labels[i]) + 2, max(room, 12))
            var r = NSRect(x: x(i) - w / 2, y: area.maxY + 5, width: w, height: AnswerPlot.ends)
            r.origin.x = min(max(r.minX, 0), bounds.maxX - w)
            guard r.maxX < free - 3 else { continue }
            free = r.minX
            write(d.labels[i], AnswerPlot.small, pick == i ? 1 : 0.52, r, .center)
        }
    }

    // MARK: the pointer

    override func mouseMoved(with e: NSEvent) { point(at: convert(e.locationInWindow, from: nil)) }
    override func mouseEntered(with e: NSEvent) { mouseMoved(with: e) }
    override func mouseExited(with e: NSEvent) { show(nil) }
    override func viewDidHide() { show(nil) }
    func point(at p: NSPoint) {
        let n = d.labels.count, i: Int
        switch mode {
        case .rows: i = Int(floor(p.y / slot))
        case .line: i = Int(((p.x - area.minX) / slot).rounded())
        case .bars: i = Int(floor((p.x - area.minX) / slot))
        }
        show(bounds.contains(p) && (0..<n).contains(i) ? i : nil)
    }
    func show(_ i: Int?) {
        guard i != pick else { return }
        pick = i
        needsDisplay = true
        CATransaction.begin(); CATransaction.setAnimationDuration(CardLook.moves ? 0.12 : 0)
        for row in shapes { for (k, l) in row.enumerated() { l.opacity = i == nil || k == i ? 1 : 0.4 } }
        CATransaction.commit()
        CardLook.still {
            guide.isHidden = i == nil || mode != .line
            if let i { guide.frame = CGRect(x: x(i) - 0.5, y: area.minY, width: 1, height: area.height) }
            for (s, c) in dots.enumerated() { let q = i.flatMap { points[safe: s]?[safe: $0] ?? nil }; c.isHidden = q == nil; if let q { c.path = ellipse(q, 4, 4) } }
        }
        bubble.isHidden = i == nil || direct
        guard let i, !direct else { return }
        let t = NSMutableAttributedString(string: d.labels[i], attributes: [.font: islandFont(12), .foregroundColor: CardLook.white(0.66)])
        for (s, v) in d.series.enumerated() {
            if d.series.count == 2 { t.append(NSAttributedString(string: "   ●\u{2009}", attributes: [.font: islandFont(8), .baselineOffset: 1.5, .foregroundColor: NSColor(cgColor: ink(s)) ?? .white])) } else { t.append(NSAttributedString(string: "  ", attributes: [.font: islandFont(12)])) }
            t.append(NSAttributedString(string: d.value(v.values[i]), attributes: [.font: CardLook.digits(12, .semibold), .foregroundColor: CardLook.white(1)]))
        }
        bubble.attributedStringValue = t
        let w = min(ceil(t.size().width) + 6, bounds.width)
        bubble.frame = NSRect(x: min(max(x(i) - w / 2, 0), bounds.maxX - w), y: 0, width: w, height: 17)
    }
}

private final class AnswerChartBody: AnswerBody {
    private var d: AnswerChart
    private let plot: AnswerPlot, note = AnswerLabel.make(11.5, .regular, 0.66, lines: 4), legend = AnswerLabel.make(11.5, .regular, 0.66)
    init(_ d: AnswerChart) {
        self.d = d; plot = AnswerPlot(d)
        super.init()
        add(legend, plot, note)
        fill()
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var nameOfKind: String { "chart" }
    override func absorb(_ o: AnswerBody) -> Bool { guard let o = o as? AnswerChartBody else { return false }; d = o.d; plot.set(d); fill(); again = true; return true }
    private var again = false
    private func fill() {
        note.stringValue = d.note ?? ""; note.isHidden = d.note == nil
        let named = d.series.contains { $0.name != nil } || d.series.count == 2
        legend.isHidden = !named
        write()
        setTail(d.source, d.sourceURL)
    }
    private func write() {
        let named = !legend.isHidden
        let t = NSMutableAttributedString()
        for (i, s) in d.series.enumerated() where named {
            if d.series.count == 2 { t.append(NSAttributedString(string: (i > 0 ? "     " : "") + "●\u{2009} ", attributes: [.font: islandFont(9), .baselineOffset: 0.8, .foregroundColor: i == 0 ? petAccent : CardLook.white(0.52)])) }
            t.append(NSAttributedString(string: s.name ?? "\(i + 1)", attributes: [.font: islandFont(11.5), .foregroundColor: CardLook.white(0.66)]))
        }
        legend.attributedStringValue = t
    }
    override var wish: CGFloat { d.labels.count > 7 || (d.labels.map(\.count).max() ?? 0) > 16 ? 420 : 360 }
    override func arrange(_ w: CGFloat) -> CGFloat {
        var y: CGFloat = 0
        if !legend.isHidden { write(); legend.frame = NSRect(x: -2, y: -4, width: w + 4, height: 16); y = 20 }
        let h = plot.plan(w)
        let first = CGFloat(legend.isHidden ? 6 : 0)
        plot.frame = NSRect(x: 0, y: y - first, width: w, height: h)
        if fresh, window != nil { fresh = false; plot.build(grow: true) } else if again { again = false; plot.build(grow: false) } else { plot.needsLayout = true }
        plot.tint(); plot.needsDisplay = true
        y += h - first
        if d.note != nil { y += 9; y += note.put(0, y, w) }
        if !tailPress.isHidden { y += 7; y += placeTail(y, w) }
        return y
    }
    override var said: String { d.words }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .image }
    override func accessibilityLabel() -> String? { d.words }
}

// MARK: - pictures

private final class AnswerPicturesBody: AnswerBody {
    private final class Tile: AnswerPress { let pic = AnswerFrame(); override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); pic.frame = bounds } }
    private var d: AnswerPictures, tiles: [Tile] = [], open: Int?
    private let caption = AnswerLabel.make(12.5, .regular, 0.66, lines: 4), count = AnswerLabel.make(11.5, .regular, 0.52, digits: true)
    private let back = AnswerKey("chevron.left", "Previous picture"), next = AnswerKey("chevron.right", "Next picture"), all = AnswerKey("square.grid.2x2", "All pictures")
    init(_ d: AnswerPictures) {
        self.d = d
        super.init()
        add(caption, count, back, next, all)
        back.action = { [weak self] in self?.turn(-1) }; next.action = { [weak self] in self?.turn(1) }; all.action = { [weak self] in self?.show(nil) }
        fill()
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var nameOfKind: String { "pictures" }
    override var frames: [AnswerFrame] { tiles.map(\.pic) }
    override func absorb(_ o: AnswerBody) -> Bool {
        guard let o = o as? AnswerPicturesBody else { return false }
        d = o.d; if let i = open, i >= d.all.count { open = nil }
        fill(); return true
    }
    private func fill() {
        while tiles.count > d.all.count { let t = tiles.removeLast(); t.pic.stop(); t.removeFromSuperview() }
        while tiles.count < d.all.count {
            let t = Tile(frame: .zero), i = tiles.count
            t.addSubview(t.pic); t.pic.still = "photo"; t.pic.round = 10; t.round = 10; t.shades = (0, 0, 0)
            t.pic.onEnd = { [weak self] in self?.came() }
            tiles.append(t); addSubview(t)
            t.action = { [weak self] in guard let self, self.tiles.count > 1 else { return }; self.show(self.open == i ? nil : i) }
        }
        for (i, (t, p)) in zip(tiles, d.all).enumerated() {
            t.pic.pixels = 1000; t.pic.set(p.pic, for: p.caption ?? "")
            t.name = p.caption ?? "Picture \(i + 1) of \(tiles.count)"; t.toolTip = p.caption
        }
        if tiles.count == 1 { tiles[0].action = nil }
        setTail(d.source, d.sourceURL)
        settled = nil
    }
    /// The shapes that the mosaic is built from. They change once, when the last picture has come, not with each of them.
    private var settled: [CGFloat]?
    private func shapes() -> [CGFloat] {
        if let s = settled, s.count == tiles.count { return s }
        let s = zip(tiles, d.all).map { min(max($0.pic.shape ?? $1.shape ?? 4 / 3, 0.5), 2.6) }
        settled = s; return s
    }
    private func came() {
        guard tiles.allSatisfy({ $0.pic.over }) else { return }
        let was = settled; settled = nil
        if shapes() != was { onChange() }
    }
    private func show(_ i: Int?) { open = i; onChange() }
    private func turn(_ by: Int) { if let i = open { show((i + by + tiles.count) % tiles.count) } }
    override var wish: CGFloat { tiles.count == 1 ? (shapes()[0] < 1 ? 320 : 400) : tiles.count == 2 && shapes().allSatisfy({ $0 < 0.9 }) ? 360 : 420 }

    /// Rows of pictures of one height each, broken so that all of them are about as tall as they should be.
    static func mosaic(_ s: [CGFloat], _ w: CGFloat) -> [CGRect] {
        let n = s.count, gap: CGFloat = 6
        guard n > 1 else { return [] }
        let goal: CGFloat = n == 2 ? 150 : n <= 4 ? 134 : n <= 6 ? 118 : 104
        var best: (CGFloat, [[Int]]) = (.greatestFiniteMagnitude, [])
        for m in 0..<(1 << (n - 1)) {
            var rows = [[0]]
            for i in 1..<n { if m >> (i - 1) & 1 == 1 { rows.append([i]) } else { rows[rows.count - 1].append(i) } }
            guard rows.count <= 4 else { continue }
            let hs = rows.map { r in (w - gap * CGFloat(r.count - 1)) / r.map { s[$0] }.reduce(0, +) }
            // One picture alone in a row, much larger than the rest, says that it matters more, which nobody has said.
            let cost = hs.map { pow(log($0 / goal), 2) }.reduce(0, +) / CGFloat(hs.count) + (n > 3 ? CGFloat(rows.filter { $0.count == 1 }.count) * 0.12 : 0) + pow(log((hs.max() ?? 1) / (hs.min() ?? 1)), 2) * 0.25
            if cost < best.0 { best = (cost, rows) }
        }
        var out = [CGRect](repeating: .zero, count: n), y: CGFloat = 0
        for r in best.1 {
            let sum = r.map { s[$0] }.reduce(0, +), free = w - gap * CGFloat(r.count - 1), h = min(max(free / sum, 64), n == 2 ? 230 : 190).rounded()
            var x: CGFloat = 0
            for (k, i) in r.enumerated() { let one = k == r.count - 1 ? w - x : (free * s[i] / sum).rounded(); out[i] = CGRect(x: x, y: y, width: one, height: h); x += one + gap }
            y += h + gap
        }
        return out
    }
    override func arrange(_ w: CGFloat) -> CGFloat {
        let s = shapes(), one = tiles.count == 1 ? 0 : open
        var y: CGFloat
        var goal = AnswerPicturesBody.mosaic(s, w)
        func large(_ i: Int) -> CGRect {
            let r = min(max(tiles[i].pic.shape ?? d.all[i].shape ?? s[i], 0.2), 8), h = min((w / r).rounded(), 360), full = min((h * r).rounded(), w)
            return CGRect(x: ((w - full) / 2).rounded(), y: 0, width: full, height: max(h, 40))
        }
        if let i = one {
            if goal.isEmpty { goal = [large(0)] } else { goal[i] = large(i) }
            y = goal[i].maxY
        } else { y = goal.map(\.maxY).max() ?? 0 }
        for (i, t) in tiles.enumerated() {
            let was = t.frame, seen = t.alphaValue, off = one != nil && one != i
            t.pic.whole = one == i; t.frame = goal[i]; t.pic.arrange()
            t.alphaValue = off ? 0 : 1; t.isHidden = off
            if one == i { addSubview(t, positioned: .above, relativeTo: nil) }
            guard !fresh, CardLook.moves, let l = t.layer else { continue }
            if !off, seen == 0 { CardLook.soften(t) }
            else if was != goal[i], was.width > 1, !off {
                let m = CATransform3DScale(CATransform3DMakeTranslation(was.minX - goal[i].minX, was.minY - goal[i].minY, 0), was.width / goal[i].width, was.height / goal[i].height, 1)
                l.add(CardLook.springy("transform", NSValue(caTransform3D: m), NSValue(caTransform3D: CATransform3DIdentity), 0.4), forKey: "move")
            }
        }
        let turns = tiles.count > 1 && open != nil
        for k in [back, next, all] { k.isHidden = !turns }; count.isHidden = !turns
        var words = d.caption ?? ""
        if let i = one, let c = d.all[i].caption { words = tiles.count == 1 && !words.isEmpty ? words + "\n" + c : c }
        caption.stringValue = words; caption.isHidden = words.isEmpty
        if turns, let i = open {
            y += 8
            back.frame = NSRect(x: -6, y: y, width: 24, height: 24); next.frame = NSRect(x: 18, y: y, width: 24, height: 24); all.frame = NSRect(x: w - 18, y: y, width: 24, height: 24)
            count.stringValue = "\(i + 1) / \(tiles.count)"; count.put(48, y + 4, 60, 16)
            y += 24
            if !words.isEmpty { y += 5 }
        } else if !words.isEmpty { y += 10 }
        if !words.isEmpty { y += caption.put(0, y, w, nil, AnswerLook.isRight([words]) ? .right : .left) }
        if !tailPress.isHidden { y += 7; y += placeTail(y, w) }
        if fresh, window != nil { fresh = false; for (i, t) in tiles.enumerated() { AnswerLook.arrive(t, i * 2) } }
        return y
    }
    override var said: String { d.words }
}

// MARK: - link

private final class AnswerLinkBody: AnswerBody {
    private var d: AnswerLink
    private let press = AnswerPress(frame: .zero), pic = AnswerFrame(), heading = AnswerLabel.make(14, .semibold, 1, lines: 2), text = AnswerLabel.make(12.5, .regular, 0.66, lines: 3), site = AnswerLabel.make(11.5, .regular, 0.52), arrow = Glyph()
    private var gone = false
    init(_ d: AnswerLink) {
        self.d = d
        super.init()
        for v in [pic, heading, text, site, arrow] as [NSView] { press.addSubview(v) }
        press.round = 14; press.shades = (0, 0.07, 0.14); add(press)
        pic.round = 10; pic.pixels = 1000; pic.still = "photo"
        pic.onImage = { [weak self] _ in self?.gone = false; self?.onChange() }
        pic.onEnd = { [weak self] in guard let self, self.pic.shape == nil else { return }; self.gone = true; self.onChange() }
        press.action = { [weak self] in if let u = self?.d.url { Answers.open(u) } }
        fill()
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var nameOfKind: String { "link" }
    override var frames: [AnswerFrame] { [pic] }
    override func absorb(_ o: AnswerBody) -> Bool { guard let o = o as? AnswerLinkBody else { return false }; if o.d.pic != d.pic { gone = false }; d = o.d; CardLook.soften(press); fill(); return true }
    private func fill() {
        pic.set(d.pic, for: d.site); pic.isHidden = d.pic == nil
        text.stringValue = d.text ?? ""; text.isHidden = d.text == nil
        site.stringValue = d.site; press.name = "Open \(d.site)"; press.toolTip = d.url.isFileURL ? d.url.path : d.url.absoluteString
        right = AnswerLook.isRight([d.heading, d.text].compactMap { $0 })
        setTail(nil, nil)
    }
    override var wish: CGFloat { 360 }
    override func arrange(_ w: CGFloat) -> CGFloat {
        let o: CGFloat = 8, a: NSTextAlignment = right ? .right : .left, shape = pic.shape
        // The card's own title is not said twice.
        heading.stringValue = d.heading.map { AnswerBody.same($0, above) ? "" : $0 } ?? ""; heading.isHidden = heading.stringValue.isEmpty
        var y: CGFloat = o, x = o, tw = w, least: CGFloat = 0
        var symbol = false
        if case .symbol? = d.pic { symbol = true }; if case .sign? = d.pic { symbol = true }
        if d.pic != nil, !gone || symbol {
            if !symbol, (shape ?? 1.9) >= 1.25 {
                let h = min(max((w / min(max(shape ?? 1.9, 1.25), 2.4)).rounded(), 100), 184)
                pic.frame = NSRect(x: o, y: y, width: w, height: h); y += h + 11
            } else {
                // Upright or square: small, beside the words.
                let s: CGFloat = symbol ? 44 : 84, h = symbol ? s : min(s / min(max(shape ?? 1, 0.7), 1.25), 112).rounded()
                pic.frame = NSRect(x: right ? o + w - s : o, y: y, width: s, height: h)
                tw = w - s - 13; x = right ? o : o + s + 13; least = y + h
            }
        }
        pic.isHidden = d.pic == nil || (gone && !symbol)
        if !heading.isHidden { y += heading.put(x, y - 1, tw, nil, a) + 2 }
        if d.text != nil { y += text.put(x, y, tw, nil, a) + 6 }
        let sw = min(site.need, tw - 18), h = site.tall(sw)
        site.put(right ? x + tw - sw : x, y, sw, h, a)
        arrow.set("arrow.up.right", 8.5, .bold, CardLook.solid(0.52)); arrow.frame = NSRect(x: right ? x + tw - sw - 17 : x + sw + 5, y: y + (h - 12) / 2, width: 12, height: 12)
        y = max(y + h, least)
        press.frame = NSRect(x: -o, y: -o, width: w + o * 2, height: y + o)
        press.light()
        return y - o
    }
    override var said: String { d.words }
}

// MARK: - about

private final class AnswerAbout: AnswerBody {
    private var d: AnswerTopic, page: AnswerWiki.Page?, looked = false, reached = true
    private let pic = AnswerFrame(), name = AnswerLabel.make(17, .semibold, 1, lines: 2), what = AnswerLabel.make(12.5, .regular, 0.66, lines: 3), text = AnswerLabel.make(13, .regular, 1, lines: 14), from = AnswerLabel.make(11, .regular, 0.52)
    private var facts: [(AnswerLabel, AnswerLabel, AnswerRule)] = []
    private var read = IslandButton("Read more") {}, ask = IslandButton("Ask") {}
    private let field = CardField("A person, a place, a film…"), underline = AnswerRule()
    private var gone = false
    private var then: ((Bool) -> Void)?             // told once, whether there is an article

    override convenience init(_ args: [String: Any] = [:]) {
        self.init((try? AnswerTopic(args.filter { $0.key != "then" }, lenient: true)) ?? AnswerTopic.blank(AnswerRead.first(args, ["topic", "name"], 120)))
        then = args["then"] as? (Bool) -> Void
    }
    init(_ d: AnswerTopic) {
        self.d = d
        super.init()
        add(pic, name, what, text, from, read, ask, field, underline)
        pic.round = 12; pic.pixels = 300
        pic.onImage = { [weak self] _ in self?.gone = false; self?.onChange() }
        pic.onEnd = { [weak self] in guard let self, self.pic.shape == nil else { return }; self.gone = true; self.onChange() }
        for b in [read, ask] { b.personOnly = true }
        read.action = { [weak self] in if let u = self?.address { Answers.open(u) } }
        ask.action = { [weak self] in if let q = self?.question { Answers.ask(q) } }
        field.onReturn = { [weak self] s in self?.look(up: s) }
        fill()
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var nameOfKind: String { "about" }
    override var frames: [AnswerFrame] { [pic] }
    override func absorb(_ o: AnswerBody) -> Bool {
        // One from the gallery says its words itself, and this one is thrown away: it has to be a new body.
        guard let o = o as? AnswerAbout, o.told != nil else { return false }
        if !AnswerBody.same(o.d.topic, d.topic) { page = nil; looked = false; gone = false }
        if o.d.pic != d.pic { gone = false }
        d = o.d; CardLook.soften(self); told = o.told; fill()
        if isOn { look() }
        return true
    }
    private func look(up s: String) {
        guard let t = AnswerRead.text(s, 120) else { return }
        d = AnswerTopic.blank(AnswerRead.named(t)); page = nil; looked = false; gone = false
        fill(); onChange(); look()
        if isOn { frames.forEach { $0.start() } }
    }
    private var address: URL? { d.open ?? page?.url }
    private var question: String { d.ask ?? "Tell me more about \(page?.title ?? d.topic)." }

    // MARK: Wikipedia

    /// What Claude has said in full needs no look at Wikipedia.
    private var done: Bool { d.topic.isEmpty || looked || (d.text != nil && d.pic != nil) }
    private let lock = NSLock()
    private var _want: String?                      // for the other thread
    override var every: Double? { 20 }              // again only until there is an answer
    override func tick() { super.tick(); lock.lock(); _want = done ? nil : d.topic; lock.unlock() }
    private struct Found { var topic: String, page: AnswerWiki.Page?, reached: Bool }
    override func fetch() throws -> Any? {
        lock.lock(); let want = _want; lock.unlock()
        guard let want else { return nil }
        guard AnswerNet.feed != nil || AnswerNet.standIn != nil || !testMode else { return nil }
        do { return Found(topic: want, page: try AnswerWiki.page(want), reached: true) } catch { return Found(topic: want, page: nil, reached: false) }
    }
    override func show(_ found: Any?) {
        guard let f = found as? Found, f.topic == d.topic else { if (found as? Found) != nil { DispatchQueue.main.async { [weak self] in self?.look() } }; return }
        reached = f.reached; looked = f.reached; page = f.page
        if let t = then { then = nil; t(page != nil) }
        CardLook.soften(self)
        fill(); onChange()
        if isOn { frames.forEach { $0.start() } }
    }
    private var line: String {
        if d.topic.isEmpty { return "" }
        if looked { return page == nil && d.text == nil ? "Wikipedia has no article with this name. Claude may know more." : "" }
        if !reached { return d.text == nil ? "Wikipedia cannot be reached. Nine tries again." : "" }
        return d.text == nil ? "Looking it up…" : ""
    }

    // MARK: on the card

    private func fill() {
        let empty = d.topic.isEmpty
        field.isHidden = !empty; underline.isHidden = !empty
        name.stringValue = page?.title ?? AnswerRead.named(d.topic)
        what.stringValue = page?.what.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? ""
        let l = line
        text.stringValue = d.text ?? page.map { AnswerWiki.opening($0.text) } ?? l
        text.ink = d.text == nil && page == nil ? 0.52 : 1
        var p = d.pic
        if p == nil, let t = page?.thumb { p = .web(t) }
        if p != pic.pic { gone = false }
        pic.set(p, for: name.stringValue)
        while facts.count > d.facts.count { let f = facts.removeLast(); f.0.removeFromSuperview(); f.1.removeFromSuperview(); f.2.removeFromSuperview() }
        while facts.count < d.facts.count { let f = (AnswerLabel.make(12, .regular, 0.66), AnswerLabel.make(12, .medium, 1, lines: 2, digits: true), AnswerRule()); facts.append(f); add(f.0, f.1, f.2) }
        for (f, v) in zip(facts, d.facts) { f.0.stringValue = v.0; f.1.stringValue = v.1 }
        from.stringValue = page != nil ? "Wikipedia" : ""
        read.isHidden = address == nil || empty; ask.isHidden = empty
        read.title = d.open != nil && d.open?.host?.hasSuffix("wikipedia.org") != true ? "Open page" : "Read more"
        read.toolTip = address?.absoluteString; ask.toolTip = question
        right = AnswerLook.isRight([name.stringValue, text.stringValue])
        setTail(nil, nil)
        told?.words = said
    }
    override var wish: CGFloat { 360 }
    override func arrange(_ w: CGFloat) -> CGFloat {
        if d.topic.isEmpty {
            field.frame = NSRect(x: -2, y: 0, width: w + 4, height: 20); underline.frame = NSRect(x: 0, y: 25, width: w, height: 1)
            for v in [pic, name, what, text, from] as [NSView] { v.isHidden = true }
            return 26
        }
        let a: NSTextAlignment = right ? .right : .left
        let titled = AnswerBody.same(name.stringValue, above)
        name.isHidden = titled; text.isHidden = text.stringValue.isEmpty; what.isHidden = what.stringValue.isEmpty; from.isHidden = from.stringValue.isEmpty
        let has = pic.pic != nil && !gone, shape = pic.shape
        pic.isHidden = !has
        var y: CGFloat = 0, x: CGFloat = 0, tw = w, end: CGFloat = 0
        if has {
            // As the picture is: a portrait upright, a landscape lying.
            let s = min(max(shape ?? 0.8, 0.7), 1.6), pw: CGFloat = s > 1.1 ? 128 : 88, h = (pw / s).rounded()
            pic.frame = NSRect(x: right ? w - pw : 0, y: 2, width: pw, height: h)
            x = right ? 0 : pw + 14; tw = w - pw - 14; end = h + 2
        }
        if !titled { y += name.put(x, y - 3, tw, nil, a) }
        if !what.isHidden { y += what.put(x, y, tw, nil, a) + (titled ? 5 : 6) }
        // The words stand beside the picture when they end about where it does; otherwise they run under it, in full width.
        if !text.isHidden {
            if has {
                let beside = text.tall(tw), room = end - y
                if beside <= room + 24 || room > 64 && beside <= 150 { y += text.put(x, y, tw, beside, a) }
                else { y = max(y, end) + 10; y += text.put(0, y, w, nil, a) }
            } else { y += text.put(0, y, w, nil, a) }
        }
        y = max(y, end)
        if !facts.isEmpty { y += 7 }
        for (l, v, r) in facts {
            r.frame = NSRect(x: 0, y: y + 3, width: w, height: 1); y += 11
            let lw = min(l.need, w * 0.45), vw = w - lw - 14, h = v.tall(vw)
            l.put(right ? w - lw : 0, y, lw, nil, a); v.put(right ? 0 : lw + 14, y, vw, h, right ? .left : .right)
            y += max(h, 16)
        }
        y += 13
        var at: CGFloat = 0
        for b in [read, ask] where !b.isHidden { let bw = b.width + 4; b.frame = NSRect(x: right ? w - at - bw : at, y: y, width: bw, height: 28); at += bw + 8 }
        if !from.isHidden { let n = from.need; from.put(right ? 0 : w - n, y + 7, n, 15, .right) }
        y += 28
        if fresh, window != nil { fresh = false; for (i, v) in [pic, name, what, text].enumerated() { AnswerLook.arrive(v, i * 2) } }
        return y
    }
    override var said: String {
        if d.topic.isEmpty { return "" }
        let l = [AnswerRead.named(d.topic) == name.stringValue ? nil : name.stringValue, what.stringValue, text.stringValue].compactMap { $0 }.filter { !$0.isEmpty }
        return (l + d.facts.map { "\($0.0): \($0.1)" } + [address?.absoluteString].compactMap { $0 }).joined(separator: "\n")
    }
}
private extension AnswerTopic {
    static func blank(_ t: String?) -> AnswerTopic { var a = AnswerTopic(); a.topic = t ?? ""; return a }
}
