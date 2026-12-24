import AppKit
import ApplicationServices

/// All that is written on the page or in the document in front, from the first line to the last, without scrolling. (`see`
/// tells what stands on the screen right now and can be pressed; most of a page is further down.) A browser gives a whole
/// page in some 50 ms, so Claude reads it in one go instead of scrolling through it picture by picture.
///
/// The text is put together the way it stands on the page: what is in one line there is in one line here, and the parts of
/// a row are divided by " | ". That way a table made of nothing but boxes still reads like a table.
enum Page {
    /// As many characters as go to Claude in one answer.
    static let most = 24_000

    struct Text {
        var app = "", title = "", address = "", lines: [String] = []
        var web = false                 // a page in a browser, or an app built like one
        var cut = false                 // the end was not reached: too long, or out of time
        var holes = false               // a part of it did not answer
        var withheld = false            // a part of it belongs to an app that holds passwords
        var failed = false, loading = false
        var seen = 0, ms = 0.0
        var count: Int { lines.reduce(0) { $0 + $1.count + 1 } }
    }

    // MARK: lines

    /// Puts pieces of text together to lines.
    struct Lines {
        private(set) var done: [String] = []
        /// Where the words of the line that is being put together, or was the last one, really stand.
        private(set) var extent: CGRect?
        private var line = "", at: CGRect?, block = -1, space = false, sort = Sort.text, label = ""
        enum Sort { case text, link, picture, control }

        /// `f`: where it stands. `b`: the box it is written in (words, links and bold parts of one paragraph share it).
        /// `name`: what a control is called, which often stands beside it as well.
        mutating func add(_ raw: String, _ f: CGRect?, _ b: Int, _ k: Sort = .text, name: String = "") {
            let s = Page.tidy(raw), near = space || raw.first?.isWhitespace ?? false || k == .link && sort == .link || k == .control || sort == .control
            guard !s.isEmpty else { space = space || !raw.isEmpty; return }
            if k == .text, !label.isEmpty, s.lowercased() == label { label = ""; return }                 // the words beside a tick box are its name
            label = name.lowercased()
            if !name.isEmpty, block == b || line == name, line.lowercased().hasSuffix(label) { line = String(line.dropLast(name.count)).trimmingCharacters(in: .whitespaces) }
            // Chrome squeezes what is scrolled away to a strip of 0 or 1 points at the edge: only what has a size has a place.
            // (One that is a dot both ways holds words for people who listen to the page.)
            let dot = f.map { $0.width <= 2 && $0.height <= 2 } ?? false, gap = near || dot, f = f.flatMap { $0.width > 2 && $0.height > 2 ? $0 : nil }
            defer {
                if line.isEmpty { extent = nil }
                if let f { extent = extent?.union(f) ?? f }
                line += s; at = f; block = b; sort = k; space = dot || raw.last?.isWhitespace ?? false
            }
            guard !line.isEmpty else { return }
            guard let p = at, let f else { if b == block { line += gap ? " " : "" } else { close() }; return }
            // How far they are beside each other: a line of a paragraph and the link in it share the height of that line.
            let over = min(p.maxY, f.maxY) - max(p.minY, f.minY), low = min(p.height, f.height)
            let apart = max(f.minX - p.maxX, p.minX - f.maxX)           // the free space between them; negative when they lie over each other
            // A picture of some size begins something new.
            if k == .picture, f.height > 34, b != block || over < low * 0.5 { close(); return }
            if b == block, over > min(3, low * 0.4) {
                // (Two words that lie over each other are not neighbours: one of them is hidden.)
                line += apart > max(24, low * 1.6) ? " | " : gap || apart > 1.5 || apart < -4 && max(p.height, f.height) < low * 1.6 ? " " : ""
            } else if b == block, f.minY - p.maxY < low * 0.6, f.minY > p.minY, gap || p.height > f.height * 1.6 && abs(f.minX - p.minX) < 4
                        || f.minX < p.minX - 20 && abs(f.midX - p.midX) > 30 && abs(f.maxX - p.maxX) > 4 {
                line += " "                                             // the same paragraph, from the start of its next line
            } else if over > low * 0.5, apart > -4, sort != .picture || p.height < 34 || over > low * 0.9 {
                line += apart > max(9, low * 0.6) ? " | " : " "
            } else { close() }
        }
        /// The line ends here.
        mutating func close() {
            let s = line.trimmingCharacters(in: .whitespaces)
            if !s.isEmpty { done.append(s) }
            line = ""; at = nil; block = -1; space = false; sort = .text; label = ""
        }
        /// Whole lines.
        mutating func put(_ l: [String]) { close(); done += l.filter { !$0.isEmpty }; extent = nil }
    }

    /// A card, a row made of boxes, a small menu: a few short pieces that belong together stand in one line. A heading begins
    /// with as many \u{1} as its level, until `settle` writes them as #.
    fileprivate static func together(_ l: [String]) -> [String] {
        guard (2...8).contains(l.count), l.reduce(0, { $0 + $1.count }) <= 220 else { return l }
        var rows = 0, points = 0, heads = 0
        for s in l {
            let level = s.prefix { $0 == "\u{1}" }.count
            if level == 1 || level == 2 || s.count > 64 { return l }
            if level > 0 { heads += 1 }
            if s.contains(" | ") { rows += 1 }
            if s.hasPrefix("- ") || s.range(of: #"^\d+[.)] "#, options: .regularExpression) != nil { points += 1 }
        }
        return rows < 2 && points < 2 && heads < 2 ? [l.map(plain).joined(separator: " | ")] : l
    }
    /// Many pictures are called like their file. That says nothing.
    fileprivate static func isFile(_ s: String) -> Bool {
        s.range(of: #"\d{2,}\s?[x×]\s?\d{2,}|\.(jpe?g|png|webp|gif|svg|avif)\b|\bRGB\b|^(image|img|photo|icon|logo|avatar|picture|spacer)?[\s_-]*\d*$|[0-9a-f]{12,}"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Without line breaks, double spaces and marks that turn the direction of the text around.
    static func tidy(_ s: String) -> String {
        var u = String.UnicodeScalarView(), gap = false
        for c in s.unicodeScalars {
            switch c.value {
            case 0x20, 0x09...0x0D, 0xA0, 0x2028, 0x2029, 0x2000...0x200A, 0x202F, 0x3000: gap = !u.isEmpty
            case 0...0x1F, 0x7F...0x9F, 0x200B, 0x200E, 0x200F, 0x202A...0x202E, 0x2060, 0x2066...0x2069, 0xFEFF, 0xFFFC, 0xE000...0xF8FF: continue     // (the last ones are drawn signs of a font of its own)
            default: if gap { u.append(" "); gap = false }; u.append(c)
            }
        }
        return String(u)
    }

    // MARK: walking through it

    private static let names = ["AXRole", "AXSubrole", "AXTitle", "AXDescription", "AXValue", "AXPosition", "AXSize", "AXChildren"] as CFArray
    private static let inline: Set<String> = ["AXEmphasisStyleGroup", "AXStrongStyleGroup", "AXCodeStyleGroup", "AXMarkStyleGroup", "AXInsertStyleGroup", "AXDeleteStyleGroup",
                                              "AXSuperscriptStyleGroup", "AXSubscriptStyleGroup", "AXTimeGroup", "AXDefinition", "AXTerm"]
    /// Parts of a window that hold nothing to read.
    private static let empty: Set<String> = ["AXScrollBar", "AXSplitter", "AXGrowArea", "AXToolbar", "AXMenuBar", "AXValueIndicator", "AXBusyIndicator", "AXRuler", "AXMatte", "AXLayoutItem"]

    private struct Element {
        let role, sub, title, desc: String, value: AnyObject?, frame: CGRect?, kids: [AXUIElement]
        var label: String { title.isEmpty ? desc : title }
        var words: String { value as? String ?? "" }
    }

    /// One way through a window. `whole`: nothing is shortened, because something is being looked for in it.
    private final class Walk {
        let pid: pid_t, whole: Bool, end: UInt64, most: Int
        var cut = false, holes = false, withheld = false, failed = false, count = 0
        var page: AXUIElement?                      // the outermost page that it has come through
        private var seen: Set<AXKey>, strikes = 0, helper: pid_t = 0, chars = 0
        init(_ pid: pid_t, whole: Bool, most: Int, secs: Double) {
            self.pid = pid; self.whole = whole; self.most = most; end = nowNs() + UInt64(secs * 1e9)
            seen = KeptOut.veiled(pid)              // as if it had been there already: what another app shows in this window, which they keep Claude9 out of
            withheld = !seen.isEmpty
        }

        private func get(_ el: AXUIElement) -> Element? {
            guard !cut, !failed else { return nil }
            guard count < 60_000, nowNs() < end, !Safety.shared.stopped else { cut = true; return nil }
            guard seen.insert(AXKey(el: el)).inserted else { return nil }
            // What another process draws in this window follows the rule of that process too.
            let owner = axPid(el)
            if owner != pid, owner != helper {
                if case .blocked = cachedPolicy(owner) { withheld = true; return nil }
                helper = owner
            }
            count += 1
            var v: CFArray?
            let e = AXUIElementCopyMultipleAttributeValues(el, Page.names, AXCopyMultipleAttributeOptions(rawValue: 0), &v)
            if e == .cannotComplete { strikes += 1; holes = true; if count == 1 || strikes >= 3 { failed = count == 1; cut = true }; return nil }
            guard e == .success, let a = v as? [AnyObject], a.count == 8 else { return nil }
            let role = a[0] as? String ?? "", sub = a[1] as? String ?? ""
            // macOS answers with the application itself while the screen is locked.
            if role == "AXApplication" { failed = true; return nil }
            var f: CGRect?
            if let p = axPoint(a[5]), let s = axSize(a[6]), s.width > 0, s.height > 0 { f = CGRect(origin: p, size: s) }
            return Element(role: sub == "AXSecureTextField" ? sub : role, sub: sub, title: a[2] as? String ?? "", desc: a[3] as? String ?? "", value: a[4], frame: f, kids: a[7] as? [AXUIElement] ?? [])
        }

        /// What is in a box, as lines of its own.
        private func box(_ kids: [AXUIElement], _ depth: Int) -> (lines: [String], at: CGRect?) {
            var l = Lines(); let id = count
            for k in kids { go(k, id, &l, depth + 1) }
            l.close()
            return (Page.together(l.done), l.extent)
        }
        /// The same, in one line.
        private func inside(_ kids: [AXUIElement], _ depth: Int) -> String {
            var l = Lines(); let id = count
            for k in kids { go(k, id, &l, depth + 1) }
            l.close()
            return l.done.map(Page.plain).joined(separator: " ")
        }

        func go(_ el: AXUIElement, _ block: Int, _ out: inout Lines, _ depth: Int = 0) {
            guard depth < 200, let e = get(el) else { return }
            let id = count
            func say(_ s: String, _ k: Lines.Sort = .text, name: String = "", at: CGRect? = nil) {
                chars += s.count + 1
                if !whole, chars > most { cut = true }
                out.add(s, at ?? e.frame, block, k, name: name)
            }
            switch e.role {
            case "AXStaticText": say(e.words.isEmpty ? e.label : e.words)
            case "AXListMarker":
                let s = Page.tidy(e.words.isEmpty ? e.label : e.words)
                say(["•", "◦", "▪", "‣", "·", "●", "○", "■", "–", ""].contains(s) ? "- " : s.allSatisfy(\.isNumber) ? s + ". " : s + " ")
            case "AXSecureTextField": say("[password field]", .control)               // never what is in it
            case "AXHeading":
                let s = inside(e.kids, depth), t = s.isEmpty ? Page.tidy(e.label) : s, n = min(max((e.value as? NSNumber)?.intValue ?? 2, 1), 6)
                if !t.isEmpty { chars += t.count + 1; out.put([String(repeating: "\u{1}", count: n) + t]) }
            case "AXImage":
                let s = Page.tidy(e.label)
                if s.count <= 2 { say(s) } else if s.count < 200, !Page.isFile(s) { say(" (picture: \(s)) ", .picture) }
            case "AXLink":
                // A whole card that can be pressed (picture, name, price) is one thing and stands in lines of its own.
                let l = box(e.kids, depth)
                if l.lines.count > 1 || l.lines.first?.contains(" | ") ?? false { out.put(l.lines) }
                else if let t = l.lines.first { say(Page.plain(t), .link, at: l.at) } else if !Page.isFile(e.label) { say(e.label, .link) }
            case "AXButton", "AXMenuButton", "AXDisclosureTriangle", "AXMenuItem", "AXPopUpButton":
                var s = Page.tidy(e.label); if s.isEmpty { s = inside(e.kids, depth) }
                let v = Page.tidy(e.words)
                if !s.isEmpty || !v.isEmpty { say("[" + (v.isEmpty || v == s ? s : s.isEmpty ? v : "\(s): \(v)") + "]", .control, name: v.isEmpty ? "" : s) }
            case "AXCheckBox", "AXRadioButton", "AXSwitch", "AXToggle":
                var s = Page.tidy(e.label); if s.isEmpty { s = inside(e.kids, depth) }
                let on = (e.value as? NSNumber)?.intValue ?? 0
                if !s.isEmpty { say(e.sub == "AXTabButton" ? "[\(s)\(on == 1 ? ", open" : "")]" : (on == 1 ? "[x] " : on == 2 ? "[-] " : "[ ] ") + s, .control, name: s) }
            case "AXTextField", "AXSearchField", "AXComboBox", "AXTextArea", "AXDateField", "AXTimeField":
                let v = e.words, s = Page.tidy(e.label)
                if v.count > 120 || v.contains("\n") {          // the document itself, or a long field
                    if !s.isEmpty { out.put([s + ":"]) }
                    let l = v.prefix(400_000).split(whereSeparator: \.isNewline).map { Page.tidy(String($0)) }
                    chars += v.count; out.put(l)
                } else {
                    let t = Page.tidy(v)
                    if !s.isEmpty || !t.isEmpty { say("[" + (s.isEmpty ? t : t.isEmpty ? "\(s): empty" : "\(s): \(t)") + "]", .control, name: s) }
                }
            case "AXSlider", "AXIncrementor", "AXProgressIndicator", "AXLevelIndicator":
                let v = e.words.isEmpty ? (e.value as? NSNumber)?.stringValue ?? "" : e.words, s = Page.tidy(e.label)
                if !v.isEmpty, !s.isEmpty { say("[\(s): \(Page.tidy(v))]", .control, name: s) }
            case "AXTable", "AXOutline", "AXGrid":
                out.close()
                let rows = axAttr(el, "AXRows") as? [AXUIElement] ?? []
                if rows.isEmpty { out.put(box(e.kids, depth).lines) }
                else {
                    if let h = axElement(el, "AXHeader"), let g = get(h) { row(g, &out, depth) }
                    for r in rows { if cut || failed { break }; if let g = get(r) { row(g, &out, depth) } }
                }
            case "AXRow": row(e, &out, depth)
            case _ where Page.empty.contains(e.role): return
            case _ where !whole && (e.sub == "AXLandmarkNavigation" || e.sub == "AXLandmarkContentInfo"):
                // The menu of a site and its last lines are the same on every page: in short.
                var l = Lines()
                for k in e.kids { go(k, id, &l, depth + 1) }
                l.close()
                let all = l.done.map(Page.plain).joined(separator: " · ")
                if !all.isEmpty { out.put(["(\(e.sub == "AXLandmarkNavigation" ? "menu" : "end of the page"): " + (all.count > 420 ? all.prefix(400) + " …" : all) + ")"]) }
            case _ where Page.inline.contains(e.sub): for k in e.kids { go(k, block, &out, depth + 1) }
            default:
                if e.kids.isEmpty {
                    // A box that only says what it is, or a drawn part with a name.
                    let s = Page.tidy(e.words.isEmpty ? e.label : e.words)
                    if s.count > 1, e.role != "AXGroup" || e.frame != nil { out.add(s, e.frame, id); chars += s.count + 1 }
                    return
                }
                if page == nil, e.role == "AXWebArea" { page = el }
                // What fills one line may stand beside something else; the rest has lines of its own.
                let l = box(e.kids, depth)
                if l.lines.count == 1, !l.lines[0].hasPrefix("\u{1}"), !l.lines[0].contains(" | ") { out.add(l.lines[0], l.at ?? e.frame, id) } else { out.put(l.lines) }
            }
        }

        /// A row of a table in one line, its cells divided by " | ". Cells that hold whole paragraphs stand one after the other.
        private func row(_ e: Element, _ out: inout Lines, _ depth: Int) {
            let cells = e.kids.map { k -> [String] in var l = Lines(); let id = count; go(k, id, &l, depth + 1); l.close(); return l.done }
            let flat = cells.map { $0.map(Page.plain).joined(separator: " ").replacingOccurrences(of: " | ", with: " ") }
            guard flat.contains(where: { !$0.isEmpty }) else { return }
            if cells.allSatisfy({ $0.count <= 4 }), flat.reduce(0, { $0 + $1.count }) < 600 {
                var f = flat; while f.last?.isEmpty ?? false { f.removeLast() }
                out.put([f.joined(separator: " | ")])
            } else { for c in cells { out.put(c) } }
        }
    }

    /// Without the sign of a heading.
    fileprivate static func plain(_ s: String) -> String { s.hasPrefix("\u{1}") ? String(s.drop { $0 == "\u{1}" }) : s }

    /// The pages in a window, the outermost of each: more than one when something is open beside it.
    private static func areas(_ win: AXUIElement) -> [(el: AXUIElement, frame: CGRect)] {
        var out: [(AXUIElement, CGRect)] = [], todo = [win], n = 0
        let end = nowNs() + 700_000_000
        while n < todo.count, n < 1500, nowNs() < end {
            let el = todo[n]; n += 1
            var v: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(el, ["AXRole", "AXChildren"] as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &v) == .success, let a = v as? [AnyObject], a.count == 2 else { continue }
            let role = a[0] as? String ?? ""
            if role == "AXWebArea" { out.append((el, axFrame(el) ?? .zero)); continue }
            // What a table or a text holds is not looked through for a page.
            if ["AXTable", "AXOutline", "AXTextArea", "AXStaticText", "AXMenuBar", "AXBrowser"].contains(role) { continue }
            todo += (a[1] as? [AXUIElement] ?? []).prefix(400)
        }
        return out
    }
    private static func window(_ pid: pid_t) -> AXUIElement? {
        let app = appElement(pid)
        return axElement(app, "AXFocusedWindow") ?? axElement(app, "AXMainWindow") ?? (axAttr(app, "AXWindows") as? [AXUIElement])?.first
    }
    private static func page(_ win: AXUIElement) -> AXUIElement? { areas(win).max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }?.el }

    /// Everything that is written in the window in front of an app. `whole`: to look something up in it.
    static func gather(_ pid: pid_t, whole: Bool = false, most: Int = most * 5, secs: Double = 4) -> Text {
        let t0 = nowNs()
        var t = Text()
        t.app = appName(pid)
        if case .blocked = cachedPolicy(pid) { t.failed = true; return t }
        guard !ScreenLock.blocked, !Safety.shared.stopped, let win = window(pid) else { t.failed = true; return t }
        t.title = axString(win, "AXTitle") ?? ""
        let w = Walk(pid, whole: whole, most: most, secs: secs)
        var l = Lines()
        w.go(page(win) ?? win, 0, &l)
        l.close()
        if let p = w.page {
            t.web = true
            if let s = axString(p, "AXTitle"), !s.isEmpty { t.title = s }
            if let u = axAttr(p, "AXURL") as? URL { t.address = short(u) }
            t.loading = (axAttr(p, "AXLoaded") as? NSNumber)?.boolValue == false
        } else if let s = axString(win, "AXDocument"), let u = URL(string: s), u.isFileURL { t.address = u.path }
        t.lines = settle(l.done); t.cut = w.cut && !w.failed; t.holes = w.holes; t.withheld = w.withheld; t.failed = w.failed; t.seen = w.count; t.ms = msSince(t0)
        return t
    }
    /// An address without what stands behind it: that can hold a key to an account.
    private static func short(_ u: URL) -> String {
        guard var c = URLComponents(url: u, resolvingAgainstBaseURL: true) else { return "" }
        c.query = nil; c.fragment = nil; c.user = nil; c.password = nil
        return clean(c.string ?? "", 200)
    }

    /// Lines that say the same twice, and pictures whose name stands beside them anyway.
    private static func settle(_ all: [String]) -> [String] {
        func words(_ s: String) -> Set<String> { Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)) }
        var out: [String] = []; out.reserveCapacity(all.count)
        for (i, raw) in all.enumerated() {
            let level = raw.prefix { $0 == "\u{1}" }.count
            var s = String(raw.dropFirst(level)), from = s.startIndex
            while let r = s.range(of: #"\(picture: [^()]*(\([^()]*\))?[^()]*\)"#, options: .regularExpression, range: from..<s.endIndex) {
                let name = words(String(s[r].dropFirst(10)))
                var rest = s; rest.removeSubrange(r)
                var near = words(rest)
                if i > 0 { near.formUnion(words(all[i - 1])) }
                for k in i + 1..<i + 3 where k < all.count && !all[k].contains("(picture: ") { near.formUnion(words(all[k])) }
                if name.isSubset(of: near) { let k = s.distance(from: s.startIndex, to: r.lowerBound); s = rest; from = s.index(s.startIndex, offsetBy: k) } else { from = r.upperBound }
            }
            s = s.split(separator: " ").joined(separator: " ")
            while s.hasPrefix("| ") || s.hasPrefix("· ") { s = String(s.dropFirst(2)) }
            while s.hasSuffix(" |") || s.hasSuffix(" ·") { s = String(s.dropLast(2)) }
            if level > 0, !s.isEmpty { s = String(repeating: "#", count: level) + " " + s }
            if s.isEmpty || s == "|" || s == "-" || s == "·" || s == out.last { continue }
            out.append(s)
        }
        return out
    }

    // MARK: for Claude

    /// Everything that is written there, for Claude. `find`: only the lines with these words, and what stands around them.
    /// `from`: goes on where an earlier answer ended.
    /// `opened`: the address that has just been opened, and where the browser was before: it is waited for. `moving`:
    /// something has just been done there, so it may still be on its way.
    static func read(_ pid: pid_t, find: String = "", from: Int = 0, opened: (url: URL, was: String)? = nil, moving: Bool = true, _ c: Ctx) throws -> String {
        try mayRead(pid)
        if ScreenLock.lockedNow { throw C9Error(ScreenLock.unreadable) }
        if Safety.shared.stopped { throw C9Error(stopText) }
        try needAX("see")
        Island.read()
        if let o = opened { arrive(pid, o.url, o.was, c) }
        let want = tidy(find).lowercased().split(separator: " ").map { String($0).folding(options: .diacriticInsensitive, locale: nil) }
        let slept = Engine.shared.wake(pid)
        let most = Page.most + from + 4000
        func walk() -> Text { gather(pid, whole: !want.isEmpty, most: most) }
        var glance = Glance(pid), t = Text()
        if let g = glance.look() {
            // Most pages can say in one question what is written on them: they are watched that way until they stand still.
            if opened != nil || slept || moving || g.loading || g.count < 300 { _ = calm(g, opened: opened != nil, rough: true, want, c) { glance.look() ?? Text() } }
            t = walk()
        } else {
            t = walk()
            if opened != nil || slept || t.web && (moving || t.loading || t.count < 300) || !t.web && isBrowser(pid) { t = calm(t, opened: opened != nil, want, c, walk) }
        }
        try mayRead(pid)            // they may have shut it in the meantime
        if t.failed { throw C9Error("\(t.app) does not answer right now. Try again in a moment, or look.") }
        return words(t, want, from)
    }

    /// For tests: how much text a glance finds, whether the page is loading, and how long the glance took.
    static func glance(_ pid: pid_t) -> String { var g = Glance(pid); return g.look().map { "\($0.count) \($0.loading ? 1 : 0) \(String(format: "%.1f", $0.ms))" } ?? "none" }

    /// The bare text of a page, all of it in one question: two thousandths of a second instead of some hundred for the way
    /// through it. What stands in which line or cell is not to be had from it, so it only tells when a page has changed.
    private struct Glance {
        let pid: pid_t
        private var page: AXUIElement?
        init(_ pid: pid_t) { self.pid = pid; page = Page.window(pid).flatMap(Page.page) }
        /// nil: there is no page, or one that cannot do this.
        mutating func look() -> Text? {
            if case .blocked = cachedPolicy(pid) { return nil }
            for again in [false, true] {
                // (A page that leads on to another one takes its element with it.)
                if again { page = Page.window(pid).flatMap(Page.page) }
                guard let p = page else { continue }
                let t0 = nowNs()
                var r: CFTypeRef?, s: CFTypeRef?
                guard AXUIElementCopyParameterizedAttributeValue(p, "AXTextMarkerRangeForUIElement" as CFString, p, &r) == .success, let r,
                      AXUIElementCopyParameterizedAttributeValue(p, "AXStringForTextMarkerRange" as CFString, r, &s) == .success, let words = s as? String else { continue }
                var t = Text()
                t.web = true; t.lines = words.split(whereSeparator: \.isNewline).map(String.init)
                t.loading = (axAttr(p, "AXLoaded") as? NSNumber)?.boolValue == false; t.address = (axAttr(p, "AXURL") as? URL)?.path.lowercased() ?? ""; t.ms = msSince(t0)
                return t
            }
            return nil
        }
    }

    /// A page puts itself together bit by bit, and most of them say that they are loaded long after everything there is to
    /// read is there: the text stands after half a second to three seconds, "loaded" comes after three to nine. So a page
    /// counts as there when its text has not changed for a moment.
    private static func calm(_ first: Text, opened: Bool, rough: Bool = false, _ want: [String], _ c: Ctx, _ look: () -> Text) -> Text {
        var t = first, still = nowNs(), last: UInt64 = 0, gap = 0.0       // the longest pause between two pieces so far
        let t0 = still
        while !c.cancelled(), !Safety.shared.stopped {
            // (A glance also counts what is hidden on the page.)
            let little = t.count < (t.loading ? rough ? 1500 : 1000 : opened ? 1000 : 300), missing = !want.isEmpty && !t.lines.contains { holds($0, want) }
            if msSince(t0) > (!opened ? 3000 : little || missing ? 8000 : 4500) { break }
            // (Next to nothing: often a page that only checks the browser and then makes room for the real one.)
            let nothing = opened && t.count < 200 && !(t.address.hasSuffix(".pdf"))
            if msSince(still) >= (nothing ? 3500 : little ? t.loading ? 3000 : 1200 : missing ? t.loading ? 2000 : 600 : t.loading ? 900 : max(opened ? 350 : 120, min(gap * 1.7, 900))) { break }
            // (Every look keeps the page itself from working for that long.)
            usleep(UInt32(min(max(t.ms * (rough ? 3 : 1), 50), 250) * 1000))
            let n = look()
            if differs(t, n) {
                still = nowNs()
                if last != 0 { gap = max(gap, Double(still - last) / 1e6) }
                last = still
            }
            t = n
        }
        return t
    }
    /// More than a clock, an advertisement or a line of news that changes by itself.
    private static func differs(_ a: Text, _ b: Text) -> Bool {
        if abs(a.count - b.count) > max(60, a.count / 50) { return true }
        if a.lines.count == b.lines.count { return zip(a.lines, b.lines).reduce(0) { $0 + ($1.0 == $1.1 ? 0 : 1) } > max(2, a.lines.count / 20) }
        return Set(a.lines).symmetricDifference(b.lines).count > max(4, a.lines.count / 10)
    }
    /// Whether these words stand in a line, whatever their accents.
    private static func holds(_ line: String, _ want: [String]) -> Bool {
        let l = line.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        return want.allSatisfy(l.contains)
    }

    /// Where the browser is that would open this address. "": nowhere, or in one that is not read. `other`: this one opens it.
    static func place(for u: URL, in other: String? = nil) -> String {
        let front = Engine.shared.frontPid
        let app = other != nil ? NSRunningApplication.runningApplications(withBundleIdentifier: other!).first?.processIdentifier ?? 0 : isBrowser(front) ? front : NSWorkspace.shared.urlForApplication(toOpen: u).flatMap { Bundle(url: $0)?.bundleIdentifier }.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first?.processIdentifier } ?? 0
        if case .blocked = cachedPolicy(app) { return "" }
        guard app != 0, let w = window(app), let p = page(w) else { return "" }
        return (axAttr(p, "AXURL") as? URL)?.absoluteString ?? ""
    }
    /// Until the page that was opened is there: for a moment the old one still is, or an empty one. At most six seconds.
    private static func arrive(_ pid: pid_t, _ u: URL, _ was: String, _ c: Ctx) {
        func plain(_ u: URL) -> String { ((u.host ?? "").replacingOccurrences(of: "www.", with: "") + u.path).trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased() }
        let t0 = nowNs()
        while msSince(t0) < 6000, !c.cancelled(), !Safety.shared.stopped {
            if case .blocked = cachedPolicy(pid) { return }
            if let w = window(pid), let p = page(w), let at = axAttr(p, "AXURL") as? URL, at.isFileURL || at.scheme?.hasPrefix("http") ?? false {
                // (An address often leads on to another one.)
                if plain(at) == plain(u) || at.absoluteString != was || msSince(t0) > 2500 { return }
            }
            usleep(40_000)
        }
    }

    static func words(_ t: Text, _ want: [String], _ from: Int) -> String {
        var head = (t.web ? "All that is written on the page" : "All that is written in the window") + " “\(clean(t.title, 120))”" + (t.address.isEmpty ? "" : ", \(clean(t.address, 220))")
        var notes: [String] = []
        if t.holes { notes.append("A part of it did not answer and is missing here.") }
        if t.withheld { notes.append("A part of it belongs to an app that holds passwords\(KeptOut.some ? ", or that the user keeps Claude9 out of," : "") and is left out.") }
        if t.loading { notes.append(t.count < 1000 ? "It was still loading: read it again if this is not all." : "Something on it was still loading, mostly pictures or advertisements. Read it again only if what you need is missing.") }
        guard !t.lines.isEmpty else {
            return head + ": nothing that can be read. It draws its content itself, or shows a picture: look at it instead." + (t.address.hasPrefix("/") ? " Or open the file with {\"mac\":\"view\"}." : "")
        }
        if !want.isEmpty {
            var keep = Set<Int>()
            for (i, l) in t.lines.enumerated() where holds(l, want) {
                keep.formUnion(max(0, i - 1)...min(i + 2, t.lines.count - 1))
                if let h = t.lines[...i].lastIndex(where: { $0.hasPrefix("#") }) { keep.insert(h) }
            }
            guard !keep.isEmpty else { return head + ": none of its \(t.lines.count) lines has these words." + (t.cut ? " (It is very long; only the first \(t.count) characters were looked through.)" : "") }
            var out: [String] = [], used = 0, last = -1
            for i in keep.sorted() {
                if last >= 0, i > last + 1 { out.append("…") }
                last = i; used += t.lines[i].count + 1
                if used > most { notes.append("There is more: use words that fit fewer lines."); break }
                out.append(t.lines[i])
            }
            return head + ", the lines with these words and what is around them:\n" + out.joined(separator: "\n") + (notes.isEmpty ? "" : "\n(" + notes.joined(separator: " ") + ")")
        }
        // The part that begins at `from`, at the start of a line.
        var at = 0, out: [String] = [], used = 0, end = 0
        for l in t.lines {
            let n = l.count + 1
            if at + n <= from { at += n; continue }
            if used + n > most, !out.isEmpty { break }
            // One line can be longer than the whole answer: a file without line breaks.
            out.append(l.count > most ? l.prefix(most) + " …" : l); used += n; at += n; end = at
        }
        guard !out.isEmpty else { return head + ": it ends before character \(from)." }
        let total = t.count, more = end < total || t.cut
        if total < 90, !t.cut { notes.append("Nothing else can be read there. If you expect more, it is drawn or a picture: look at it.") }
        if from > 0 { head += ", from character \(from)" }
        if more { notes.append("There is more: this ends at character \(end)\(t.cut ? "" : " of \(total)"). {\"read\":true,\"from\":\(end)} goes on there; {\"read\":\"words\"} gives only the lines with those words.") }
        return head + ":\n" + out.joined(separator: "\n") + (notes.isEmpty ? "" : "\n(" + notes.joined(separator: " ") + ")")
    }

    // MARK: pointing

    /// The same as `find`, and the page is scrolled to it. Works in a window that stands behind others too.
    static func show(_ label: String, _ pid: pid_t, controls: Bool = false) -> AXUIElement? {
        guard let el = find(label, pid, controls: controls) else { return nil }
        if axActions(el).contains("AXScrollToVisible") {
            let was = axFrame(el), t0 = nowNs()
            _ = perform(el, "AXScrollToVisible")
            while msSince(t0) < 260, axFrame(el) == was { usleep(8000) }
            if axFrame(el) != was { usleep(60_000) }
        }
        return el
    }

    /// Something with that name that is not on the screen but further down on the page. What can be pressed comes before text.
    /// `controls`: only what can be pressed, and only under exactly that name.
    static func find(_ label: String, _ pid: pid_t, secs: Double = 0.9, controls: Bool = false) -> AXUIElement? {
        let want = tidy(label).lowercased()
        guard want.count > 1, !ScreenLock.blocked, !Safety.shared.stopped, let win = window(pid), let top = page(win) else { return nil }
        let end = nowNs() + UInt64(secs * 1e9)
        var stack = [top], n = 0, text: AXUIElement?, near: AXUIElement?
        while let el = stack.popLast(), n < 20_000, nowNs() < end {
            n += 1
            let owner = axPid(el)
            if owner != pid, case .blocked = cachedPolicy(owner) { continue }                 // a part that belongs to an app that holds passwords
            var v: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(el, names, AXCopyMultipleAttributeOptions(rawValue: 0), &v) == .success, let a = v as? [AnyObject], a.count == 8 else { continue }
            let role = a[0] as? String ?? ""
            if (a[1] as? String) == "AXSecureTextField" { continue }
            let own = [a[2] as? String ?? "", a[3] as? String ?? "", role == "AXStaticText" ? a[4] as? String ?? "" : ""].map { tidy($0).lowercased() }
            if own.contains(want) {
                if role != "AXStaticText", role != "AXGroup", role != "AXImage", role != "AXHeading" { return el }
                if text == nil { text = el }
            } else if near == nil, want.count > 7, role == "AXLink", own.contains(where: { $0.count < 160 && namesPartly($0, want) }) { near = el }     // (a button has to be named exactly)
            stack += (a[7] as? [AXUIElement] ?? []).reversed()
        }
        return controls ? nil : text ?? near
    }
}
