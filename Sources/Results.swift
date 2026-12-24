import AppKit

/// What background jobs have made is put where people look for their files: Documents › Claude9. A job works in a folder of
/// its own, deep inside Library; nobody should ever have to go there, or be told to.
enum Results {
    struct Out {
        var files: [URL] = []           // what the person gets, the newest first
        var folder: URL?                // where it is
        var delivered = false           // copied to a place of theirs, or there from the start
        /// The one to open first.
        var main: URL? {
            let order = ["pdf", "xlsx", "xls", "numbers", "docx", "pages", "pptx", "key", "html", "png", "jpg", "jpeg", "svg", "mp4", "mov", "mp3", "wav", "csv", "md", "rtf", "txt", "app", "zip"]
            return files.min { a, b in (order.firstIndex(of: a.pathExtension.lowercased()) ?? 99) < (order.firstIndex(of: b.pathExtension.lowercased()) ?? 99) } ?? folder
        }
        /// "Documents › Claude9", the way Finder shows it.
        var place: String {
            guard let folder else { return "" }
            let p = folder.path, h = [MacFiles.home, URL(fileURLWithPath: MacFiles.home).resolvingSymlinksInPath().path, "/private" + MacFiles.home].first { p.hasPrefix($0 + "/") }
            return h.map { p.dropFirst($0.count + 1).split(separator: "/").joined(separator: " › ") } ?? p
        }
    }

    private static let lock = NSLock()
    private static var copies: [String: [String: Any]] = testMode ? [:] : UserDefaults.standard.dictionary(forKey: "delivered") as? [String: [String: Any]] ?? [:]

    /// The files as they lie in the job's own folder, before anything is copied.
    static func made(_ j: Jobs.Job) -> Out {
        Out(files: names(j).map { j.folder.appendingPathComponent($0) }.filter(MacFiles.exists), folder: j.folder)
    }

    /// Copies them to the person's Documents (Downloads, or the home folder, when macOS does not let Claude9 in there).
    /// It can wait for an answer to macOS's question, so not on the main thread.
    /// `key`: under this name, what the same plan made the time before is replaced, unless the person has changed it.
    static func deliver(_ j: Jobs.Job, key: String? = nil) -> Out {
        if Jobs.isAlone(j.folder) { tame(j.folder, links: Runner.links(j.folder)) }           // again: this is the moment before it is opened
        var out = made(j)
        guard inWorkspace(j.folder) else { out.delivered = true; return out }           // a folder of theirs: it is there already
        guard !out.files.isEmpty else { return out }
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default, home = URL(fileURLWithPath: MacFiles.home)
        let title = String(clean(j.title, 60).map { "/:\\".contains($0) ? "-" : $0 }).trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        for root in ["Documents/Claude9", "Downloads/Claude9", "Claude9"] {
            var dir = home.appendingPathComponent(root, isDirectory: true)
            if out.files.count > 3, !title.isEmpty { dir.appendPathComponent(title, isDirectory: true) }
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let put = try out.files.map { try copy($0, into: dir, key: "\(key ?? "\(j.id)")|\($0.lastPathComponent)") }
                if !testMode { UserDefaults.standard.set(copies, forKey: "delivered") }
                audit("put \(put.count) file\(put.count == 1 ? "" : "s") of job \(j.id) into \(root)")
                return Out(files: put, folder: dir, delivered: true)
            } catch { continue }
        }
        return out
    }

    /// A text Claude9 has made itself, put where the person looks for their files. nil: there was no place for it.
    static func put(_ text: String, _ name: String) -> URL? {
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default, home = URL(fileURLWithPath: MacFiles.home), plain = String(clean(name, 120).map { "/:\\".contains($0) ? "-" : $0 })
        let base = (plain as NSString).deletingPathExtension, ext = (plain as NSString).pathExtension
        for root in ["Documents/Claude9", "Downloads/Claude9", "Claude9"] {
            let dir = home.appendingPathComponent(root, isDirectory: true)
            guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil else { continue }
            for n in 1...50 {
                let u = dir.appendingPathComponent(n == 1 ? plain : "\(base) \(n).\(ext)")
                if (try? Data(text.utf8).write(to: u, options: .withoutOverwriting)) != nil { return u }
                if !fm.fileExists(atPath: u.path) { break }          // not because of its name
            }
        }
        return nil
    }

    static func inWorkspace(_ u: URL) -> Bool {
        let own = supportDir().appendingPathComponent("Workspace").resolvingSymlinksInPath().path, p = u.resolvingSymlinksInPath().path
        return p.hasPrefix(own + "/") || (testMode && p.contains("/Library/Application Support/Claude9/Workspace/"))
    }

    /// What is at the top of the folder and was made by the job. What it needed only for itself is in “work”.
    private static func names(_ j: Jobs.Job) -> [String] {
        guard inWorkspace(j.folder) else { return Array(j.files.prefix(20)) }
        if Jobs.isAlone(j.folder) { return ((try? FileManager.default.contentsOfDirectory(atPath: j.folder.path)) ?? []).filter { !$0.hasPrefix(".") && ["html", "htm", "txt"].contains(($0 as NSString).pathExtension.lowercased()) }.sorted() }
        var l: [String] = []
        for f in j.files {
            let top = String(f.split(separator: "/").first ?? "")
            if top.isEmpty || top.hasPrefix(".") || ["work", "node_modules", "claude.md"].contains(top.lowercased()) || l.contains(top) { continue }
            l.append(top)
        }
        return Array(l.prefix(40))
    }

    /// What unasked work has made may hold words of the person's documents and words of strangers: opened in the browser, a page
    /// could take the one to the other. So nothing stays in the folder but pages written anew by `PageCleaner`, and plain text.
    /// `links`: the only addresses a page may lead to. Twice does no harm.
    static func tame(_ dir: URL, links: [String]) {
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        for n in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where n != "work" {
            let u = dir.appendingPathComponent(n)
            var st = stat()
            guard lstat(u.path, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_nlink == 1, st.st_size < 20 << 20, !n.hasPrefix("."), let d = try? Data(contentsOf: u) else { try? fm.removeItem(at: u); continue }
            switch u.pathExtension.lowercased() {
            case "html", "htm":
                let old = String(decoding: d, as: UTF8.self), new = PageCleaner.clean(old, links: links)
                if new != old, !replace(u, Data(new.utf8)) { try? fm.removeItem(at: u) }
            case "txt": break
            case "md", "csv":           // read as text only: some apps load pictures or work out formulas in these
                try? fm.removeItem(at: u.appendingPathExtension("txt")); try? fm.moveItem(at: u, to: u.appendingPathExtension("txt"))
            default: try? fm.removeItem(at: u)
            }
        }
    }

    /// Beside it first, readable by the person only, and then in its place: never half a file.
    static func replace(_ u: URL, _ d: Data) -> Bool {
        let new = u.path + ".new"
        unlink(new)
        let fd = Darwin.open(new, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return false }
        let whole = d.withUnsafeBytes { b -> Bool in
            var at = 0
            while at < b.count, let p = b.baseAddress { let n = Darwin.write(fd, p + at, b.count - at); if n <= 0 { return false }; at += n }
            return true
        }
        Darwin.close(fd)
        if whole, rename(new, u.path) == 0 { return true }
        unlink(new); return false
    }

    /// An earlier copy of the same thing that nobody has changed since makes room for the new one. Anything else stays: the
    /// new one gets a number.
    private static func copy(_ from: URL, into dir: URL, key: String) throws -> URL {
        let fm = FileManager.default
        var to = dir.appendingPathComponent(from.lastPathComponent)
        if let c = copies[key], let old = c["path"] as? String, old == to.path || (old as NSString).deletingLastPathComponent == dir.path, let s = c["stamp"] as? String, s == stamp(old) {
            to = URL(fileURLWithPath: old)
            let new = dir.appendingPathComponent(".claude9-" + UUID().uuidString)
            defer { try? fm.removeItem(at: new) }
            try fm.copyItem(at: from, to: new)
            _ = try fm.replaceItemAt(to, withItemAt: new)
        } else {
            let e = to.pathExtension, stem = to.deletingPathExtension().lastPathComponent
            var n = 2
            while MacFiles.exists(to) { to = dir.appendingPathComponent(e.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(e)"); n += 1 }
            try fm.copyItem(at: from, to: to)
        }
        copies[key] = ["path": to.path, "stamp": stamp(to.path), "at": Date().timeIntervalSince1970]
        if copies.count > 300, let old = copies.min(by: { ($0.value["at"] as? Double ?? 0) < ($1.value["at"] as? Double ?? 0) }) { copies[old.key] = nil }
        return to
    }
    /// Changes as soon as anything in it has been changed, added or taken away.
    private static func stamp(_ path: String) -> String {
        var newest = 0.0, n = 0, size: Int64 = 0
        func add(_ p: String) {
            var st = stat(); guard lstat(p, &st) == 0 else { return }
            newest = max(newest, Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9); size += st.st_mode & S_IFMT == S_IFREG ? st.st_size : 0; n += 1
        }
        add(path)
        if let e = FileManager.default.enumerator(atPath: path) { while let f = e.nextObject() as? String, n < 20_000 { if !f.hasSuffix(".DS_Store") { add(path + "/" + f) } } }
        return "\(n) \(size) \(newest)"
    }
}

/// Writes a page anew with only what cannot load, send or start anything. Nothing is cut out of the old text: tags and
/// attributes that are known to be harmless are written again, and everything else is plain words, however it was put.
enum PageCleaner {
    private static let tags: Set<String> = ["html", "head", "title", "style", "body", "main", "section", "article", "header", "footer", "nav", "aside", "div", "p", "span", "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "li", "dl", "dt", "dd",
        "table", "caption", "colgroup", "col", "thead", "tbody", "tfoot", "tr", "th", "td", "b", "strong", "i", "em", "u", "s", "small", "sub", "sup", "mark", "code", "pre", "kbd", "samp", "var", "q", "blockquote", "cite", "abbr", "time", "br", "hr", "wbr",
        "img", "a", "figure", "figcaption", "details", "summary", "del", "ins", "address", "bdi", "center", "font"]
    /// Gone with all that is in them.
    private static let whole: Set<String> = ["script", "iframe", "object", "embed", "svg", "math", "template", "noscript", "noembed", "noframes", "frameset", "applet", "audio", "video", "canvas", "select", "textarea", "xmp", "portal"]
    private static let single: Set<String> = ["br", "hr", "wbr", "img", "col", "embed"]
    private static let plain: Set<String> = ["class", "id", "lang", "dir", "title", "alt", "width", "height", "colspan", "rowspan", "span", "scope", "align", "valign", "start", "value", "datetime", "open", "headers", "color", "bgcolor"]
    /// For the browser: load nothing, whatever is in here. It has to stand before everything else.
    static let policy = "default-src 'none'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'; form-action 'none'"

    static func clean(_ old: String, links: [String]) -> String {
        let c = Array(old.unicodeScalars), known = Dictionary(links.filter { $0.hasPrefix("https://") && !$0.contains("…") }.map { (same($0), $0) }, uniquingKeysWith: { a, _ in a })
        var out = "", title = "", styles = "", language = "", page = "", i = 0, anchors: [Bool] = []
        func at(_ k: Int) -> Unicode.Scalar { k < c.count ? c[k] : "\0" }
        func letter(_ s: Unicode.Scalar) -> Bool { ("a"..."z").contains(s) || ("A"..."Z").contains(s) }
        func text(_ from: Int, _ to: Int) -> String { var s = String.UnicodeScalarView(); s.append(contentsOf: c[min(from, c.count)..<min(max(from, to), c.count)]); return String(s) }
        /// Where “</name” begins, from here on.
        func end(_ name: String, _ from: Int) -> Int {
            let n = Array(name.unicodeScalars); var k = from
            while k < c.count {
                if c[k] == "<", at(k + 1) == "/", n.indices.allSatisfy({ at(k + 2 + $0).properties.lowercaseMapping == String(n[$0]) }), !letter(at(k + 2 + n.count)) { return k }
                k += 1
            }
            return c.count
        }
        while i < c.count {
            if c[i] != "<" { let from = i; while i < c.count, c[i] != "<" { i += 1 }; out += words(text(from, i)); continue }
            if at(i + 1) == "!" || at(i + 1) == "?" {
                if at(i + 2) == "-", at(i + 3) == "-" { i += 4; while i < c.count, !(c[i] == ">" && at(i - 1) == "-" && at(i - 2) == "-") { i += 1 } } else { while i < c.count, c[i] != ">" { i += 1 } }
                i += 1; continue
            }
            let close = at(i + 1) == "/"
            var k = i + (close ? 2 : 1)
            guard letter(at(k)) else { out += "&lt;"; i += 1; continue }
            var from = k
            while k < c.count, !" \t\n\r\u{0C}/>".unicodeScalars.contains(c[k]) { k += 1 }
            let name = text(from, k).lowercased()
            var has: [(String, String)] = []
            while k < c.count, c[k] != ">" {
                if " \t\n\r\u{0C}/=".unicodeScalars.contains(c[k]) { k += 1; continue }
                from = k
                while k < c.count, !" \t\n\r\u{0C}/>=".unicodeScalars.contains(c[k]) { k += 1 }
                let key = text(from, k).lowercased(); var value = "", l = k
                while l < c.count, c[l].properties.isWhitespace { l += 1 }
                if at(l) == "=" {
                    k = l + 1
                    while k < c.count, c[k].properties.isWhitespace { k += 1 }
                    let q = at(k)
                    if q == "\"" || q == "'" { from = k + 1; k = from; while k < c.count, c[k] != q { k += 1 }; value = text(from, k); k += 1 }
                    else { from = k; while k < c.count, !" \t\n\r\u{0C}>".unicodeScalars.contains(c[k]) { k += 1 }; value = text(from, k) }
                }
                if !has.contains(where: { $0.0 == key }) { has.append((key, value)) }
            }
            i = min(k + 1, c.count)
            if name == "title" || name == "style" {
                if close { continue }
                let e = end(name, i), inside = text(i, e)
                if name == "title" { if title.isEmpty { title = words(inside) } } else { styles += css(inside) + "\n" }
                i = e; continue
            }
            if whole.contains(name) { if !close, !single.contains(name) { i = end(name, i) }; continue }
            guard tags.contains(name) else { continue }
            if ["html", "head", "body"].contains(name) { if name == "html", !close, let l = has.first(where: { $0.0 == "lang" }) { language = quoted(l.1) }; if name != "body" || close { continue } }
            if close {
                if name == "a" { if anchors.popLast() == true { out += "</a>" } } else if !single.contains(name) { out += "</\(name)>" }
                continue
            }
            var a = "", leads = false
            for (key, value) in has {
                switch key {
                case "href" where name == "a":
                    let v = decoded(value).trimmingCharacters(in: .whitespacesAndNewlines)
                    if v.hasPrefix("#") { a += " href=\"\(quoted(value.trimmingCharacters(in: .whitespacesAndNewlines)))\""; leads = true }
                    // The address of the list, and not the one in the page: that could carry something along.
                    else if let u = known[same(v)] { a += " href=\"\(quoted(u.replacingOccurrences(of: "&", with: "&amp;")))\" rel=\"noreferrer noopener\""; leads = true }
                case "src" where name == "img": if picture(value) { a += " src=\"\(quoted(value.filter { !$0.isWhitespace }))\"" }
                case "style": let v = css(decoded(value)); if !v.isEmpty { a += " style=\"\(quoted(v))\"" }
                case _ where plain.contains(key): a += " \(key)=\"\(quoted(value))\""
                default: break
                }
            }
            if name == "a" { anchors.append(leads); if !leads { continue } }
            if name == "img", !a.contains(" src=") { continue }
            if name == "body" { if page.isEmpty { page = a } } else { out += "<\(name)\(a)>" }
        }
        out += String(repeating: "</a>", count: anchors.filter { $0 }.count)
        return "<!DOCTYPE html>\n<html\(language.isEmpty ? "" : " lang=\"\(language)\"")>\n<head>\n<meta charset=\"utf-8\">\n<meta http-equiv=\"Content-Security-Policy\" content=\"\(policy)\">\n<meta name=\"referrer\" content=\"no-referrer\">\n"
            + "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n<title>\(title.trimmingCharacters(in: .whitespacesAndNewlines))</title>\n<style>\n\(styles.trimmingCharacters(in: .whitespacesAndNewlines))\n</style>\n</head>\n<body\(page)>\n\(out.trimmingCharacters(in: .whitespacesAndNewlines))\n</body>\n</html>\n"
    }

    private static func words(_ s: String) -> String { s.replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
    private static func quoted(_ s: String) -> String { words(s).replacingOccurrences(of: "\"", with: "&quot;") }
    /// Two ways to write the address of the same page.
    private static func same(_ u: String) -> String {
        var s = Substring(u)
        for p in ["https://", "http://", "www."] where s.lowercased().hasPrefix(p) { s = s.dropFirst(p.count) }
        s = s.prefix { $0 != "#" }
        let host = s.prefix { $0 != "/" && $0 != "?" }
        s = Substring(host.lowercased() + s.dropFirst(host.count))
        return String(s.hasSuffix("/") ? s.dropLast() : s)
    }
    private static func picture(_ v: String) -> Bool { v.trimmingCharacters(in: .whitespacesAndNewlines).range(of: #"^data:image/(png|jpe?g|gif|webp);base64,[A-Za-z0-9+/=\s]*$"#, options: [.regularExpression, .caseInsensitive]) != nil }
    private static func decoded(_ s: String) -> String {
        guard s.contains("&"), let r = try? NSRegularExpression(pattern: "&(?:#x([0-9a-f]{1,6})|#([0-9]{1,7})|(amp|lt|gt|quot|apos|colon|sol|tab|newline|lpar|rpar|period|num|quest|equals));?", options: .caseInsensitive) else { return s }
        let names = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "colon": ":", "sol": "/", "tab": "", "newline": "", "lpar": "(", "rpar": ")", "period": ".", "num": "#", "quest": "?", "equals": "="], n = s as NSString
        var out = "", from = 0
        for m in r.matches(in: s, range: NSRange(location: 0, length: n.length)) {
            out += n.substring(with: NSRange(location: from, length: m.range.location - from)); from = NSMaxRange(m.range)
            func part(_ i: Int) -> String? { m.range(at: i).location == NSNotFound ? nil : n.substring(with: m.range(at: i)) }
            if let x = part(3) { out += names[x.lowercased()] ?? "" } else if let v = part(1).flatMap({ UInt32($0, radix: 16) }) ?? part(2).flatMap({ UInt32($0) }), let u = Unicode.Scalar(v) { out.unicodeScalars.append(u) }
        }
        return out + n.substring(from: from)
    }

    /// Colours and sizes stay. What names another place goes, and so does the way to write such a thing so that it is not seen.
    static func css(_ given: String) -> String {
        // First, not last: “u<rl(” without its “<” would be a “url(” that nobody has looked at.
        let text = given.replacingOccurrences(of: "[<&\\x00]", with: "", options: .regularExpression)
        var s = "", k = text.startIndex
        while k < text.endIndex {
            guard text[k] == "\\" else { s.append(text[k]); k = text.index(after: k); continue }
            k = text.index(after: k)
            let hex = text[k...].prefix(6).prefix { $0.isASCII && $0.isHexDigit }
            if hex.isEmpty { if k < text.endIndex { k = text.index(after: k) }; continue }
            k = hex.endIndex
            if k < text.endIndex, text[k].isWhitespace { k = text.index(after: k) }
            if let v = UInt32(hex, radix: 16), let u = Unicode.Scalar(v), !"\"'\\\n\r;{}<&".unicodeScalars.contains(u) { s.unicodeScalars.append(u) }
        }
        func cut(_ p: String, _ with: String) { s = s.replacingOccurrences(of: p, with: with, options: [.regularExpression, .caseInsensitive]) }
        cut(#"/\*[\s\S]*?(\*/|$)"#, " ")
        cut(#"@(import|namespace|charset|font-face|document|-moz-document)\b[^;{]*(;|\{[^}]*\}|$)"#, " ")
        cut(#"url\s*\(\s*(?!["']?\s*data:image/(png|jpe?g|gif|webp);base64,[A-Za-z0-9+/=\s]*["']?\s*\))("[^"]*"|'[^']*'|[^)"']*)[^)]*(\)|$)"#, "none")
        cut(#"(-[a-z]+-)?(image-set|cross-fade|element|paint|image|src|expression|attr)\s*\("#, "no(")
        cut(#"(-moz-binding|behavior)\s*:"#, "no:")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
