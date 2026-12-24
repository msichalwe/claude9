import AppKit

// Works a spreadsheet in Microsoft Excel through Excel's own scripting dictionary: many things in one go, without the
// pointer. Claude sends plain JSON. Everything in it is checked here first, and this file alone writes the script:
// a text from Claude reaches it only through SheetText.quote, every other word comes out of a table in this file.
//
//   Sheet.check    JSON → operations, or one message that says what to write instead
//   Sheet.run      operations → scripts → Excel → a short answer
//   SheetDesign    what is a header, a total, a date? Works on values alone and can be tested without Excel
//   Sheet.scene    what is in the workbook in front, for Claude

// MARK: - texts, names and numbers

enum SheetText {
    /// The only way for a text into a script. Inside an AppleScript string only \ and " mean anything.
    /// Characters that no cell can hold are left out, and every kind of line break becomes the one Excel uses.
    static func quote(_ s: String) -> String {
        var u = String.UnicodeScalarView(), cr = false
        u.append("\"")
        for c in s.unicodeScalars {
            switch c.value {
            case 0x22: u.append("\\"); u.append("\"")
            case 0x5C: u.append("\\"); u.append("\\")
            case 0x0A where cr: break
            case 0x0A, 0x0B, 0x0C, 0x0D, 0x85, 0x2028, 0x2029: u.append("\\"); u.append("n")
            case 0x09: u.append("\\"); u.append("t")
            case 0..<0x20, 0x7F, 0xFEFF, 0xFFFE, 0xFFFF: break
            default: u.append(c)
            }
            cr = c.value == 0x0D
        }
        u.append("\"")
        return String(u)
    }
    /// A number as AppleScript reads it, wherever the Mac is.
    static func number(_ d: Double) -> String {
        guard d.isFinite else { return "0" }
        if d == d.rounded(), abs(d) < 536_870_911 { return String(Int(d)) }
        return "\(d)"
    }
    /// A number for people: no needless digits.
    static func plain(_ d: Double) -> String {
        if d == d.rounded(), abs(d) < 1e15 { return String(Int(d)) }
        var s = String(format: "%.10g", d)
        if s.contains("e") { s = "\(d)" }
        return s
    }
    static func matches(_ s: String, _ pattern: String) -> Bool { s.range(of: pattern, options: .regularExpression) != nil }

    /// Whether Excel would make something else of this text: a number, a date, a formula, TRUE. Then it is written with
    /// Excel's own mark for text (a leading ', which nobody sees). Better once too often than a phone number without its zero.
    static func needsMark(_ s: String) -> Bool {
        guard let f = s.unicodeScalars.first(where: { $0 != " " }) else { return false }
        if !f.properties.isAlphabetic { return true }
        let t = s.trimmingCharacters(in: .whitespaces).uppercased()
        if ["TRUE", "FALSE", "WAHR", "FALSCH", "VRAI", "FAUX", "VERDADERO", "FALSO", "VERO"].contains(t) { return true }
        return t.count <= 40 && matches(t, #"^\p{L}{3,10}[ .\-/,]{0,3}\d{1,4}([ .\-/,:]{1,3}\d{1,4})*$|^\p{L}{1,3}[. ]{0,2}\d[\d.,]*$"#)      // "Mar 5", "Mai 2024"; "K45" is an amount in some countries
    }

    // Days since the beginning of 1900 as Excel counts them.
    static func serial(_ y: Int, _ m: Int, _ d: Int) -> Double? {
        guard (1900...9999).contains(y), (1...12).contains(m), d >= 1, d <= days(y, m) else { return nil }
        let yy = m <= 2 ? y - 1 : y, era = yy / 400, yoe = yy - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1, doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let n = era * 146_097 + doe - 693_899           // 1899-12-30 is day 0
        return n < 61 ? Double(n - 1) : Double(n)       // Excel believes in a 29 February 1900
    }
    static func days(_ y: Int, _ m: Int) -> Int { m == 2 ? (y % 4 == 0 && (y % 100 != 0 || y % 400 == 0) ? 29 : 28) : [4, 6, 9, 11].contains(m) ? 30 : 31 }
    static func date(_ serial: Double) -> (y: Int, m: Int, d: Int)? {
        guard serial >= 61, serial < 2_958_466 else { return nil }
        let z = Int(serial) + 693_899, era = z / 146_097, doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365, doy = doe - (365 * yoe + yoe / 4 - yoe / 100), mp = (5 * doy + 2) / 153
        let m = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, doy - (153 * mp + 2) / 5 + 1)
    }
    static func iso(_ serial: Double) -> String? {
        guard let d = date(serial) else { return nil }
        let mins = Int(((serial - serial.rounded(.down)) * 1440).rounded())
        return String(format: "%04d-%02d-%02d", d.y, d.m, d.d) + (mins > 0 && mins < 1440 ? String(format: " %02d:%02d", mins / 60, mins % 60) : "")
    }
    /// "2026-03-01", "2026-03-01 14:30". Nothing else: 3/4/2026 is two different days, depending on who reads it.
    static func isoDate(_ s: String) -> (serial: Double, time: Bool)? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard let m = groups(#"^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{1,2}):(\d{2})(?::(\d{2}))?Z?)?$"#, t), let y = Int(m[1]), let mo = Int(m[2]), let d = Int(m[3]), let n = serial(y, mo, d) else { return nil }
        guard !m[4].isEmpty else { return (n, false) }
        guard let h = Int(m[4]), let mi = Int(m[5]), h < 24, mi < 60 else { return nil }
        return (n + (Double(h) * 3600 + Double(mi) * 60 + Double(min(Int(m[6]) ?? 0, 59))) / 86_400, true)
    }
    static func groups(_ pattern: String, _ s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern), let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } ?? "" }
    }
    /// "1,234.50", "1.234,50", "1234.5", "12 %", "€ 5": what a number written as text says. nil: it is not one.
    static func numeric(_ s: String) -> Double? {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= 40, t.unicodeScalars.contains(where: { $0.value >= 0x30 && $0.value <= 0x39 }) else { return nil }
        var sign = 1.0, part = 1.0
        if t.hasPrefix("("), t.hasSuffix(")") { t = String(t.dropFirst().dropLast()); sign = -1 }
        if t.hasSuffix("%") { t = String(t.dropLast()).trimmingCharacters(in: .whitespaces); part = 0.01 }
        for c in ["€", "$", "£", "¥", "₹", "CHF", "EUR", "GBP", "USD", "ZAR", "ZMW"] {
            if t.hasPrefix(c) { t = String(t.dropFirst(c.count)); break }
            if t.hasSuffix(c) { t = String(t.dropLast(c.count)); break }
        }
        // The letters for rand, shilling and kwacha only in front of what is clearly an amount: "K 1,200", "R45.10", not the code "K45".
        if matches(t, #"^(K|KSh|R|ZK) ?(\d{1,3}(,\d{3})+(\.\d+)?|\d+\.\d\d)$"#) { t = String(t.drop { !$0.isNumber }) }
        t = t.replacingOccurrences(of: "\u{A0}", with: " ").trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("-") || t.hasPrefix("−") { sign = -sign; t = String(t.dropFirst()) } else if t.hasPrefix("+") { t = String(t.dropFirst()) }
        let plain: String
        if matches(t, #"^\d+(\.\d+)?$|^\.\d+$"#) { plain = t }
        else if matches(t, #"^\d{1,3}([, ']\d{3})+(\.\d+)?$"#) { plain = t.filter { $0 != "," && $0 != " " && $0 != "'" } }
        else if matches(t, #"^\d{1,3}([. ]\d{3})+(,\d+)?$|^\d+,\d+$"#) { plain = t.filter { $0 != "." && $0 != " " }.replacingOccurrences(of: ",", with: ".") }
        else { return nil }
        return Double(plain).map { $0 * sign * part }
    }
}

// MARK: - places

/// Rows and columns, counted from 1, both ends included.
struct SheetRect: Hashable {
    static let maxRow = 1_048_576, maxCol = 16_384
    var r1: Int, c1: Int, r2: Int, c2: Int
    init(_ r1: Int, _ c1: Int, _ r2: Int, _ c2: Int) { self.r1 = min(r1, r2); self.c1 = min(c1, c2); self.r2 = max(r1, r2); self.c2 = max(c1, c2) }
    var wholeColumns: Bool { r1 == 1 && r2 == SheetRect.maxRow }
    var wholeRows: Bool { c1 == 1 && c2 == SheetRect.maxCol }
    var rows: Int { r2 - r1 + 1 }
    var cols: Int { c2 - c1 + 1 }
    var count: Int { rows * cols }
    var address: String {
        if wholeColumns { return "\(SheetRect.letters(c1)):\(SheetRect.letters(c2))" }
        if wholeRows { return "\(r1):\(r2)" }
        let a = "\(SheetRect.letters(c1))\(r1)"
        return r1 == r2 && c1 == c2 ? a : a + ":\(SheetRect.letters(c2))\(r2)"
    }
    var fixed: String { "$\(SheetRect.letters(c1))$\(r1):$\(SheetRect.letters(c2))$\(r2)" }
    static func letters(_ n: Int) -> String {
        var n = n, s = ""
        while n > 0 { s = String(UnicodeScalar(UInt8(65 + (n - 1) % 26))) + s; n = (n - 1) / 26 }
        return s
    }
    static func column(_ s: String) -> Int? {
        guard (1...3).contains(s.utf8.count) else { return nil }
        var n = 0
        for b in s.uppercased().utf8 { guard b >= 65, b <= 90 else { return nil }; n = n * 26 + Int(b) - 64 }
        return n <= maxCol ? n : nil
    }
    /// "B2", "B2:D9", "$B$2", "B:D", "B", "3:5", "3".
    static func parse(_ s: String) -> SheetRect? {
        let t = s.replacingOccurrences(of: "$", with: "").trimmingCharacters(in: .whitespaces).uppercased()
        func cell(_ x: String) -> (Int?, Int?)? {
            guard let g = SheetText.groups(#"^([A-Z]{0,3})([0-9]{0,7})$"#, x), !(g[1].isEmpty && g[2].isEmpty) else { return nil }
            var c: Int?, r: Int?
            if !g[1].isEmpty { c = column(g[1]); if c == nil { return nil } }
            if !g[2].isEmpty { r = Int(g[2]); guard let r, (1...maxRow).contains(r) else { return nil } }
            return (r, c)
        }
        let p = t.components(separatedBy: ":").map { $0.trimmingCharacters(in: .whitespaces) }
        guard p.count <= 2, let a = cell(p[0]), let b = cell(p.count == 2 ? p[1] : p[0]) else { return nil }
        switch (a, b) {
        case let ((r1?, c1?), (r2?, c2?)): return SheetRect(r1, c1, r2, c2)
        case let ((nil, c1?), (nil, c2?)): return SheetRect(1, c1, maxRow, c2)
        case let ((r1?, nil), (r2?, nil)): return SheetRect(r1, 1, r2, maxCol)
        default: return nil
        }
    }
}

enum SheetArea: Equatable {
    case cells([SheetRect])
    case open(c1: Int, r1: Int, c2: Int)        // "C2:C": down to the last row in use
    case selection, used, table                 // table: the rows and columns of data, found by looking

    var single: SheetRect? { if case .cells(let l) = self, l.count == 1 { return l[0] }; return nil }
    var words: String {
        switch self {
        case .cells(let l): return clean(l.map(\.address).joined(separator: ","), 40)
        case .open(let a, let r, let b): return "\(SheetRect.letters(a))\(r):\(SheetRect.letters(b))"
        case .selection: return "the selection"
        case .used: return "the used cells"
        case .table: return "the table"
        }
    }

    /// Excel takes at most 255 characters for a place, so a long list of places is handed over in parts.
    static func addresses(_ l: [SheetRect]) -> [String] {
        var out: [String] = [], cur = ""
        for r in l {
            let a = r.address
            if cur.isEmpty { cur = a } else if cur.count + a.count + 1 > 240 { out.append(cur); cur = a } else { cur += "," + a }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }
    /// A sheet's name, or what is wrong with it.
    static func sheetName(_ s: String) throws -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= 31, !t.hasPrefix("'"), !t.hasSuffix("'"), t.rangeOfCharacter(from: CharacterSet(charactersIn: "\\/?*[]:").union(.controlCharacters)) == nil else {
            throw C9Error("“\(clean(s, 40))” cannot be a sheet's name (1 to 31 characters, none of \\ / ? * [ ] :)")
        }
        return t
    }
    /// "B2:D9", "Sales!A1", "'My sheet'!B:D", "A1:B2,D4", "selection", "used", "table".
    static func parse(_ v: Any) throws -> (sheet: String?, area: SheetArea) {
        if let n = int(v), !(v is String) { guard (1...SheetRect.maxRow).contains(n) else { throw C9Error("row \(n) does not exist") }; return (nil, .cells([SheetRect(n, 1, n, SheetRect.maxCol)])) }
        if let l = v as? [Any], !l.isEmpty, l.allSatisfy({ $0 is String }) { return try parse(l.compactMap { $0 as? String }.joined(separator: ",")) }
        guard let raw = v as? String else { throw C9Error("a place is a text like \"B2:D9\"") }
        guard raw.count <= 1000 else { throw C9Error("the place is too long: give one range") }
        var sheet: String?, rest = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if rest.hasPrefix("=") { rest = String(rest.dropFirst()) }
        var found: [SheetRect] = [], open: SheetArea?
        // Cut at commas that are not inside a quoted sheet name.
        var parts: [String] = [""], inName = false
        for c in rest { if c == "'" { inName.toggle() }; if (c == "," || c == ";") && !inName { parts.append("") } else { parts[parts.count - 1].append(c) } }
        for p in parts {
            var a = p.trimmingCharacters(in: .whitespaces)
            if let i = a.range(of: "!", options: .backwards) {
                var n = String(a[..<i.lowerBound]); a = String(a[i.upperBound...])
                if n.hasPrefix("'"), n.hasSuffix("'"), n.count > 2 { n = String(n.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'") }
                n = try sheetName(n)
                if let s = sheet, s.lowercased() != n.lowercased() { throw C9Error("one operation works on one sheet: give “\(s)” and “\(n)” an operation each") }
                sheet = n
            }
            switch a.lowercased().filter({ $0.isLetter }) {
            case "selection", "selected", "selectedcells", "currentselection": open = .selection; continue
            case "used", "usedrange", "all", "sheet", "everything", "wholesheet", "activesheet": open = .used; continue
            case "table", "data", "thetable", "list", "auto": open = .table; continue
            default: break
            }
            if let g = SheetText.groups(#"^\$?([A-Za-z]{1,3})\$?(\d{1,7}):\$?([A-Za-z]{1,3})$"#, a), let c1 = SheetRect.column(g[1]), let c2 = SheetRect.column(g[3]), let r = Int(g[2]), (1...SheetRect.maxRow).contains(r) {
                open = .open(c1: min(c1, c2), r1: r, c2: max(c1, c2)); continue
            }
            // "Jan", "Tax" and "May" are columns too, but nobody means those.
            if SheetText.matches(a, "^[A-Za-z]{3}$"), SheetRect.column(a) != nil { throw C9Error("“\(a)” alone is not clear: write \"\(a)!A1:F20\" for cells on the sheet “\(a)”, or \"\(a.uppercased()):\(a.uppercased())\" for the column") }
            guard let r = SheetRect.parse(a) else { throw C9Error("“\(clean(p, 40))” is not a place: write \"B2:D9\", \"B:D\", \"3:5\", \"Sales!A1\", \"selection\" or \"used\"") }
            found.append(r)
        }
        if let open { guard parts.count == 1 else { throw C9Error("“\(clean(raw, 40))” cannot be joined with other places: give it an operation of its own") }; return (sheet, open) }
        guard found.count <= 60 else { throw C9Error("at most 60 places in one operation") }
        return (sheet, .cells(found))
    }
}

// MARK: - colours, number formats and Excel's words

struct SheetColor: Equatable {
    var r: Int, g: Int, b: Int
    init(_ r: Int, _ g: Int, _ b: Int) { self.r = min(max(r, 0), 255); self.g = min(max(g, 0), 255); self.b = min(max(b, 0), 255) }
    init(hex: Int) { self.init(hex >> 16 & 255, hex >> 8 & 255, hex & 255) }
    var code: String { "{\(r), \(g), \(b)}" }
    func mix(_ o: SheetColor, _ part: Double) -> SheetColor {
        func m(_ a: Int, _ b: Int) -> Int { Int((Double(a) + (Double(b) - Double(a)) * part).rounded()) }
        return SheetColor(m(r, o.r), m(g, o.g), m(b, o.b))
    }
    static let white = SheetColor(255, 255, 255), black = SheetColor(0, 0, 0)
    var light: Double {
        func l(_ v: Int) -> Double { let x = Double(v) / 255; return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * l(r) + 0.7152 * l(g) + 0.0722 * l(b)
    }
    func contrast(_ o: SheetColor) -> Double { let a = light, b = o.light; return (max(a, b) + 0.05) / (min(a, b) + 0.05) }
    /// Dark enough for white text on it.
    var forWhiteText: SheetColor { var c = self, i = 0; while c.contrast(.white) < 4.6, i < 40 { c = c.mix(.black, 0.06); i += 1 }; return c }

    private static let names: [String: Int] = [
        "white": 0xFFFFFF, "black": 0x000000, "gray": 0x808080, "grey": 0x808080, "silver": 0xC0C0C0, "red": 0xD93025, "green": 0x2E8B57, "blue": 0x2F6DB5,
        "navy": 0x1F3864, "teal": 0x1F7A7A, "cyan": 0x25A9C9, "turquoise": 0x2AB7A9, "orange": 0xE8822E, "yellow": 0xFFD84D, "gold": 0xC9A227, "amber": 0xF2A93B,
        "purple": 0x7A4FB5, "violet": 0x7A4FB5, "pink": 0xE57BA5, "magenta": 0xC2378F, "brown": 0x8A5A35, "beige": 0xF3E9D8, "cream": 0xFBF5E9, "maroon": 0x7B2433,
        "burgundy": 0x7B2433, "lime": 0x9ACD32, "olive": 0x7A7A2E, "indigo": 0x3F4AA8, "coral": 0xF07F63, "slate": 0x3E4C5E, "charcoal": 0x2B323B, "mint": 0xBFE8D4, "lavender": 0xDCD3F0,
    ]
    /// "#1F4E78", "1F4E78", "#fff", "blue", "light green", "rgb(31, 78, 120)", [31, 78, 120]. `none` for "none"; nil: not a colour.
    static func parse(_ v: Any) -> (color: SheetColor?, ok: Bool) {
        if let l = v as? [Any] {
            let n = l.compactMap { int($0) }
            return n.count == 3 && l.count == 3 && n.allSatisfy({ (0...255).contains($0) }) ? (SheetColor(n[0], n[1], n[2]), true) : (nil, false)
        }
        if let b = v as? NSNumber, !(v is String) { return (nil, CFGetTypeID(b) == CFBooleanGetTypeID() && !b.boolValue) }
        guard var s = (v as? String)?.lowercased().trimmingCharacters(in: .whitespaces), s.count <= 40 else { return (nil, false) }
        if ["none", "no", "clear", "automatic", "auto", "transparent", "default", ""].contains(s) { return (nil, true) }
        if let g = SheetText.groups(#"^rgb\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})\s*\)$"#, s), let r = Int(g[1]), let gg = Int(g[2]), let b = Int(g[3]), max(r, gg, b) < 256 { return (SheetColor(r, gg, b), true) }
        if s.hasPrefix("#") { s = String(s.dropFirst()) }
        if SheetText.matches(s, "^[0-9a-f]{6}$"), let h = Int(s, radix: 16) { return (SheetColor(hex: h), true) }
        if SheetText.matches(s, "^[0-9a-f]{3}$"), let h = Int(s, radix: 16) { return (SheetColor((h >> 8 & 15) * 17, (h >> 4 & 15) * 17, (h & 15) * 17), true) }
        var w = s.replacingOccurrences(of: "-", with: " ").split(separator: " ").map(String.init)
        if w.count == 1, let one = w.first { for p in ["light", "dark", "pale", "bright"] where one.hasPrefix(p) && one.count > p.count { w = [p, String(one.dropFirst(p.count))] } }
        guard let base = w.last.flatMap({ names[$0] }) else { return (nil, false) }
        let c = SheetColor(hex: base)
        switch w.count == 2 ? w[0] : w.count == 1 ? "" : "?" {
        case "": return (c, true)
        case "light": return (c.mix(.white, c.r == c.g && c.g == c.b ? 0.72 : 0.75), true)
        case "pale", "soft": return (c.mix(.white, 0.88), true)
        case "dark", "deep": return (c.mix(.black, 0.42), true)
        case "bright", "medium": return (c, true)
        default: return (nil, false)
        }
    }
}

enum SheetWords {
    static let date = "d mmm yyyy", dateTime = "d mmm yyyy hh:mm"
    /// The money of this Mac's region, as a number format is asked for; "money" where it has no name here.
    static let home: String = {
        let c = (Locale.current.currency?.identifier ?? "").lowercased()
        return ["chf", "eur", "gbp", "inr", "jpy", "kes", "ngn", "usd", "zar", "zmw"].contains(c) ? c : "money"
    }()

    /// A number format by its name or as Excel writes it.
    static func format(_ raw: String, decimals: Int?) -> String? {
        let k = raw.lowercased().filter { $0.isLetter || $0.isNumber }
        func n(_ d: Int) -> String { let d = min(max(decimals ?? d, 0), 10); return d == 0 ? "" : "." + String(repeating: "0", count: d) }
        func money(_ sign: String) -> String { "\(sign)#,##0\(n(2))" }
        switch k {
        case "general", "none", "standard", "automatic": return "General"
        case "integer", "whole", "int": return "0"
        case "thousands", "number", "separator", "comma", "thousand": return "#,##0\(n(k == "number" ? 2 : 0))"
        case "decimal", "decimals": return "#,##0\(n(2))"
        case "euro", "eur", "euros": return money("[$€-2] ")
        case "dollar", "usd", "dollars": return money("[$$-409]")
        case "kwacha", "zmw": return money("[$K]")
        case "pound", "gbp", "pounds": return money("[$£-809]")
        case "rand", "zar": return money("[$R] ")
        case "yen", "jpy": return "[$¥-411]#,##0\(n(0))"
        case "rupee", "inr": return money("[$₹]")
        case "franc", "chf": return money("[$CHF] ")
        case "naira", "ngn": return money("[$₦]")
        case "shilling", "kes": return money("[$KSh] ")
        case "money", "currency", "price": return "#,##0\(n(2))"
        case "accounting": return "#,##0\(n(2))_);(#,##0\(n(2)));\"–\"_)"
        case "percent", "percentage", "pct": return "0\(n(decimals == nil ? 0 : 0))%"
        case "date": return date
        case "isodate", "dateiso": return "yyyy-mm-dd"
        case "shortdate": return "dd/mm/yyyy"
        case "longdate": return "d mmmm yyyy"
        case "datetime", "timestamp": return dateTime
        case "time": return "hh:mm"
        case "duration", "hours": return "[h]:mm"
        case "month": return "mmm yyyy"
        case "weekday", "day": return "ddd"
        case "year": return "0"
        case "text": return "@"
        case "scientific": return "0.00E+00"
        case "fraction": return "# ?/?"
        default: break
        }
        // As Excel writes it. It may only hold what a format can hold, with quotes and brackets closed.
        guard raw.count <= 200, raw.rangeOfCharacter(from: .controlCharacters) == nil, raw.filter({ $0 == "\"" }).count % 2 == 0,
              raw.filter({ $0 == "[" }).count == raw.filter({ $0 == "]" }).count, raw.contains(where: { "0#?@yYmMdDhHsS".contains($0) }) else { return nil }
        var bare = raw.replacingOccurrences(of: #""[^"]*"|\[[^\]]*\]|\\.|_.|\*."#, with: "", options: .regularExpression)
        bare = bare.replacingOccurrences(of: #"(?i)am/pm|a/p|general|e[+-]"#, with: "", options: .regularExpression)
        return bare.allSatisfy { "0123456789#?@yYmMdDhHsS.,;:/%-+() $€£¥₹₦'!".contains($0) } ? raw : nil
    }

    // What goes into a script, and what Excel answers with: only words of these tables.
    static let align = ["left": "horizontal align left", "center": "horizontal align center", "centre": "horizontal align center", "middle": "horizontal align center", "right": "horizontal align right",
                        "justify": "horizontal align justify", "general": "horizontal align general", "none": "horizontal align general", "acrossselection": "horizontal align center across selection",
                        "centeracross": "horizontal align center across selection", "fill": "horizontal align fill"]
    static let valign = ["top": "vertical alignment top", "center": "vertical alignment center", "centre": "vertical alignment center", "middle": "vertical alignment center", "bottom": "vertical alignment bottom"]
    static let underline = ["single": "underline style single", "double": "underline style double", "none": "underline style none"]
    static let edges = ["top": "edge top", "bottom": "edge bottom", "left": "edge left", "right": "edge right", "insidehorizontal": "inside horizontal", "insidevertical": "inside vertical"]
    static let lines = ["solid": "continuous", "continuous": "continuous", "dash": "dash", "dashed": "dash", "dot": "dot", "dotted": "dot", "double": "double"]
    static let weights = ["hairline": "border weight hairline", "hair": "border weight hairline", "thin": "border weight thin", "medium": "border weight medium", "thick": "border weight thick"]
    /// Every word Excel may answer with that may go back into a script when something is undone.
    static let known: Set<String> = Set(align.values).union(valign.values).union(underline.values).union(lines.values).union(weights.values)
        .union(["horizontal align distributed", "vertical alignment justify", "vertical alignment distributed", "dash dot", "dash dot dot", "slant dash dot", "line style none",
                "landscape", "portrait", "underline style double accounting", "underline style single accounting"])
}

// MARK: - one thing to set on cells

enum SheetProp: Equatable {
    case bold(Bool), italic(Bool), strike(Bool), underline(String), size(Double), font(String), color(SheetColor?), fill(SheetColor?)
    case align(String), valign(String), wrap(Bool), indent(Int), number(String), rotate(Int)
    case rowHeight(Double), colWidth(Double), fitRows, fitCols
    case airRows                    // as tall as the text needs, and a little air
    case border(edge: String, line: String?, weight: String, color: SheetColor?)       // line nil: takes it away

    var name: String {
        switch self {
        case .bold: return "bold"
        case .italic: return "italic"
        case .strike: return "strikethrough"
        case .underline: return "underline"
        case .size: return "font size"
        case .font: return "font"
        case .color: return "text colour"
        case .fill: return "fill"
        case .align: return "alignment"
        case .valign: return "vertical alignment"
        case .wrap: return "wrapping"
        case .indent: return "indent"
        case .number: return "number format"
        case .rotate: return "rotation"
        case .rowHeight, .fitRows, .airRows: return "row height"
        case .colWidth, .fitCols: return "column width"
        case .border: return "border"
        }
    }
    /// The property as Excel calls it, and the value as AppleScript writes it.
    var code: (prop: String, value: String)? {
        switch self {
        case .bold(let v): return ("bold of font object", "\(v)")
        case .italic(let v): return ("italic of font object", "\(v)")
        case .strike(let v): return ("strikethrough of font object", "\(v)")
        case .underline(let w): return ("underline of font object", w)
        case .size(let v): return ("font size of font object", SheetText.number(v))
        case .font(let s): return ("name of font object", SheetText.quote(s))
        case .color(let c?): return ("color of font object", c.code)
        case .color(nil): return ("font color index of font object", "color index automatic")
        case .fill(let c?): return ("color of interior object", c.code)
        case .fill(nil): return ("color index of interior object", "color index none")
        case .align(let w): return ("horizontal alignment", w)
        case .valign(let w): return ("vertical alignment", w)
        case .wrap(let v): return ("wrap text", "\(v)")
        case .indent(let n): return ("indent level", "\(n)")
        case .number(let s): return ("number format", SheetText.quote(s))
        case .rotate(let n): return ("text orientation", "\(n)")
        case .rowHeight(let v): return ("row height", SheetText.number(v))
        case .colWidth(let v): return ("column width", SheetText.number(v))
        case .fitRows, .fitCols, .airRows, .border: return nil
        }
    }
}

/// One property on one place. `at` nil: the place of the operation itself.
struct SheetSet: Equatable {
    var at: String?, prop: SheetProp
    init(_ at: String?, _ prop: SheetProp) { self.at = at; self.prop = prop }
}

// MARK: - operations

enum SheetValue: Equatable {
    case empty, bool(Bool), number(Double, format: String?), text(String), formula(String), date(Double, time: Bool, format: String?)
}

struct SheetRule: Equatable {
    enum Test: Equatable {
        case scale([SheetColor]), bars(SheetColor)
        case compare(String, SheetValue, SheetValue?)       // Excel's operator word
        case contains(String), formula(String), duplicates, blank, top(Int), clear
    }
    var test: Test, fill: SheetColor?, color: SheetColor?, bold: Bool?
}
struct SheetChart: Equatable {
    var type: String, title: String?, x: String?, y: [String], at: SheetRect?, size: (Double, Double)?, colors: [SheetColor], legend: Bool?, labels: Bool, xTitle: String?, yTitle: String?
    static func == (a: SheetChart, b: SheetChart) -> Bool { a.type == b.type && a.title == b.title && a.x == b.x && a.y == b.y && a.at == b.at && a.colors == b.colors }
}
struct SheetPage: Equatable { var landscape: Bool?, wide: Int?, tall: Int?, rows: String?, cols: String?, area: String?, center: Bool?, header: String?, footer: String?, margin: Double? }
struct SheetStyle: Equatable { var look = "clean", accent: SheetColor?, header: Int?, bands: Bool?, freeze = true, title: Bool = true }

struct SheetOp: Equatable {
    enum Clear { case contents, formats, all }
    enum Shift { case rows, columns, down, right, up, left }
    enum Kind: Equatable {
        case write([[SheetValue]]), formula(String), clear(Clear), insert(Shift), delete(Shift)
        case sort([(String, Bool)], Bool?), filter(String?, [String], Bool), unfilter
        case replace(String, String, whole: Bool, matchCase: Bool, wild: Bool), autofill(from: SheetRect?, type: String)
        case format([SheetProp], merge: Bool?, across: Bool, force: Bool), rule(SheetRule), choices([String], from: String?, off: Bool)
        case table(name: String?, style: String), freeze(rows: Int, cols: Int), view(grid: Bool?, zoom: Int?, headings: Bool?), page(SheetPage), chart(SheetChart)
        case addSheet(String), renameSheet(String, String), copySheet(String, String?), moveSheet(String, before: String?, after: String?), deleteSheet(String), goto, tabColor(SheetColor?)
        case design(SheetStyle), read, undo

        static func == (a: Kind, b: Kind) -> Bool { "\(a)" == "\(b)" }
    }
    var kind: Kind, sheet: String?, area: SheetArea?
    var notes: [String] = []        // what Claude should know about how its words were taken
    var also: String?               // goto: the place, read as the name of a sheet

    /// The operation's name as Claude writes it.
    var verb: String {
        switch kind {
        case .write: return "write"
        case .formula: return "formula"
        case .clear: return "clear"
        case .insert: return "insert"
        case .delete: return "delete"
        case .sort: return "sort"
        case .filter, .unfilter: return "filter"
        case .replace: return "replace"
        case .autofill: return "autofill"
        case .format: return "format"
        case .rule: return "rule"
        case .choices: return "choices"
        case .table: return "table"
        case .freeze: return "freeze"
        case .view: return "view"
        case .page: return "page"
        case .chart: return "chart"
        case .addSheet: return "addSheet"
        case .renameSheet: return "renameSheet"
        case .copySheet: return "copySheet"
        case .moveSheet: return "moveSheet"
        case .deleteSheet: return "deleteSheet"
        case .goto: return "goto"
        case .tabColor: return "tabColor"
        case .design: return "design"
        case .read: return "read"
        case .undo: return "undo"
        }
    }
    /// For the log and the notch: never what is written into cells.
    var words: String { verb + (area.map { " " + $0.words } ?? "") + (sheet.map { " on “\(clean($0, 31))”" } ?? "") }
    /// For the person, while it happens.
    var doing: String {
        let on = area.map { " \($0.words)" } ?? ""
        switch kind {
        case .write(let m): let n = m.count * (m.first?.count ?? 0); return "Writing \(n) cell\(n == 1 ? "" : "s")"
        case .formula: return "Filling in formulas"
        case .clear: return "Clearing\(on)"
        case .insert(let s): return s == .columns ? "Inserting columns" : "Inserting rows"
        case .delete(let s): return s == .columns ? "Deleting columns" : "Deleting rows"
        case .sort: return "Sorting"
        case .filter: return "Filtering"
        case .unfilter: return "Showing all rows"
        case .replace: return "Replacing words"
        case .autofill: return "Filling\(on)"
        case .format: return "Formatting\(on)"
        case .rule: return "Adding colour rules"
        case .choices: return "Adding a choice list"
        case .table: return "Making a table"
        case .freeze: return "Keeping the header in view"
        case .view: return "Tidying the view"
        case .page: return "Setting up the page"
        case .chart(let c): return "Drawing a \(c.type) chart"
        case .addSheet(let n): return "Adding the sheet “\(clean(n, 24))”"
        case .renameSheet(_, let n): return "Renaming a sheet to “\(clean(n, 24))”"
        case .copySheet: return "Copying a sheet"
        case .moveSheet: return "Moving a sheet"
        case .deleteSheet(let n): return "Deleting the sheet “\(clean(n, 24))”"
        case .goto: return "Going there"
        case .tabColor: return "Colouring the tab"
        case .design: return "Making it look good"
        case .read: return "Reading\(on)"
        case .undo: return "Putting it back"
        }
    }
    /// Needs a look at the cells before it can be planned.
    var looksFirst: Bool {
        switch kind {
        case .design, .sort, .filter, .table, .chart: return true
        default: return area == .table
        }
    }
    /// After it the cells, or the sheet that is meant, are not what they were.
    var changesCells: Bool {
        switch kind {
        case .write, .formula, .clear, .insert, .delete, .replace, .autofill, .addSheet, .renameSheet, .copySheet, .moveSheet, .deleteSheet, .goto, .undo: return true
        default: return false
        }
    }
    /// The name of the sheet it makes. When that fails because the person has one of that name, nothing after it may touch theirs.
    var adds: String? {
        switch kind { case .addSheet(let n): return n; case .copySheet(_, let n): return n; default: return nil }
    }
    /// Later operations without a sheet of their own mean the sheet this one goes to.
    var movesOn: Bool {
        switch kind { case .addSheet, .copySheet, .goto: return true; default: return false }
    }
}

// MARK: - from Claude's JSON to operations

private final class SheetArgs {
    private var d: [String: (name: String, value: Any)] = [:]
    let verb: String
    init(_ raw: [String: Any], _ verb: String) {
        self.verb = verb
        for (k, v) in raw where !(v is NSNull) { d[SheetArgs.key(k)] = (k, v) }
    }
    static func key(_ s: String) -> String { String(s.lowercased().unicodeScalars.filter { $0.properties.isAlphabetic || ($0.value >= 48 && $0.value <= 57) }) }
    static func isBool(_ v: Any) -> Bool { (v as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false }

    func put(_ k: String, _ v: Any) { if d[k] == nil { d[k] = (k, v) } }
    /// Takes these words out, for an operation of their own.
    func part(_ names: Set<String>) -> [String: Any] {
        var out: [String: Any] = [:]
        for (k, v) in d where names.contains(k) { out[k] = v.value; d.removeValue(forKey: k) }
        return out
    }
    func take(_ names: String...) -> Any? { for n in names { if let v = d.removeValue(forKey: n) { return v.value } }; return nil }
    func bad(_ name: String, _ want: String) -> C9Error { C9Error("“\(name)” must be \(want)") }

    func text(_ names: String..., most: Int = 255) throws -> String? {
        for n in names { if let v = d.removeValue(forKey: n) {
            if let s = v.value as? String { guard s.count <= most else { throw bad(v.name, "at most \(most) characters") }; return s }
            if let x = num(v.value), !SheetArgs.isBool(v.value) { return SheetText.plain(x) }
            throw bad(v.name, "a text")
        } }
        return nil
    }
    func bool(_ names: String...) throws -> Bool? {
        for n in names { if let v = d.removeValue(forKey: n) { return try SheetArgs.bool(v.value, v.name) } }
        return nil
    }
    static func bool(_ v: Any, _ name: String) throws -> Bool {
        if isBool(v) { return flag(v) }
        switch (v as? String)?.lowercased() ?? (v as? NSNumber)?.stringValue ?? "" {
        case "true", "yes", "on", "1": return true
        case "false", "no", "off", "0", "none": return false
        default: throw C9Error("“\(name)” must be true or false")
        }
    }
    func number(_ names: String..., in range: ClosedRange<Double>) throws -> Double? {
        for n in names { if let v = d.removeValue(forKey: n) {
            guard !SheetArgs.isBool(v.value), let x = num(v.value) ?? (v.value as? String).flatMap({ Double($0.trimmingCharacters(in: CharacterSet(charactersIn: " %pt"))) }), range.contains(x) else {
                throw bad(v.name, "a number from \(SheetText.plain(range.lowerBound)) to \(SheetText.plain(range.upperBound))")
            }
            return x
        } }
        return nil
    }
    /// .some(nil): "none".
    func color(_ names: String...) throws -> SheetColor?? {
        for n in names { if let v = d.removeValue(forKey: n) { return .some(try SheetArgs.color(v.value, v.name)) } }
        return nil
    }
    static func color(_ v: Any, _ name: String) throws -> SheetColor? {
        let c = SheetColor.parse(v)
        guard c.ok else { throw C9Error("“\(name)”: \(clean("\(v)", 30)) is not a colour. Write \"#1F4E78\", \"blue\", \"light green\" or \"none\"") }
        return c.color
    }
    func word<T>(_ names: String..., of table: [String: T]) throws -> T? {
        for n in names { if let v = d.removeValue(forKey: n) {
            let k = SheetArgs.isBool(v.value) ? (flag(v.value) ? "true" : "none") : SheetArgs.key(v.value as? String ?? "?")
            guard let w = table[k] else { throw bad(v.name, "one of " + table.keys.sorted().joined(separator: ", ")) }
            return w
        } }
        return nil
    }
    func place(_ names: [String] = ["range", "at", "in", "cells", "cell", "on", "target", "area", "where"]) -> Any? {
        for n in names { if let v = d.removeValue(forKey: n) { return v.value } }
        return nil
    }
    /// Nothing is passed over in silence: a word nobody reads is a wish nobody grants.
    func end(_ knows: String) throws {
        for k in ["note", "comment", "why", "reason", "description", "id", "step"] { d.removeValue(forKey: k) }
        if let x = d.values.map(\.name).sorted().first { throw C9Error("it does not know “\(clean(x, 30))”. It knows: \(knows)") }
    }
}

enum SheetParse {
    static let most = 60, mostCells = 10_000

    /// In this order, because some names are also what another operation is told.
    private static let verbs: [(String, [String])] = [
        ("design", ["design", "beautify", "makebeautiful", "polish"]), ("chart", ["chart", "graph", "plot", "addchart"]), ("rule", ["rule", "conditional", "conditionalformat", "conditionalformatting", "highlight"]),
        ("choices", ["choices", "dropdown", "validation", "datavalidation"]), ("table", ["table", "maketable", "listobject"]), ("write", ["write", "setvalues", "put"]), ("series", ["series", "fillseries"]),
        ("autofill", ["autofill", "filldown", "fillright"]), ("insert", ["insert", "insertrows", "insertrow", "insertcolumns", "insertcolumn"]), ("delete", ["delete", "deleterows", "deleterow", "deletecolumns", "deletecolumn"]),
        ("sort", ["sort"]), ("filter", ["filter", "autofilter"]), ("replace", ["replace", "find", "findreplace"]), ("clear", ["clear", "empty"]),
        ("addSheet", ["addsheet", "newsheet", "createsheet"]), ("renameSheet", ["renamesheet"]), ("copySheet", ["copysheet", "duplicatesheet"]), ("moveSheet", ["movesheet"]), ("deleteSheet", ["deletesheet", "removesheet"]),
        ("goto", ["goto", "select", "activate"]), ("tabColor", ["tabcolor", "tabcolour"]), ("page", ["page", "pagesetup", "print"]), ("freeze", ["freeze", "freezepanes"]), ("format", ["format", "formatcells"]),
        ("read", ["read", "get"]), ("formula", ["formula", "formulas"]), ("undo", ["undo"]), ("view", ["view", "gridlines", "zoom", "headings"]), ("format", ["autofit", "merge", "unmerge"]),
    ]
    /// Words that only a format has: {"range":"A1:F1","bold":true} says enough, and so does "bold" on something written.
    private static let looks: Set<String> = ["bold", "italic", "italics", "underline", "strike", "strikethrough", "size", "fontsize", "font", "fontname", "color", "colour", "textcolor", "textcolour", "fontcolor", "fill", "background", "backgroundcolor", "fillcolor", "bg",
        "align", "alignment", "horizontalalignment", "halign", "valign", "verticalalignment", "wrap", "wraptext", "number", "numberformat", "format", "decimals", "border", "borders", "bordercolor", "indent", "rotate", "width", "columnwidth", "height", "rowheight", "autofit"]
    private static let all = "write, formula, clear, insert, delete, sort, filter, replace, series, autofill, format, rule, choices, table, freeze, view, page, chart, addSheet, renameSheet, copySheet, moveSheet, deleteSheet, goto, tabColor, design, read, undo"

    static func list(_ v: Any) throws -> [SheetOp] {
        var v = v
        if let s = v as? String { guard let o = try? JSONSerialization.jsonObject(with: Data(s.utf8)) else { throw C9Error("Nothing was done: sheet takes a list like [{\"write\":\"A1\",\"rows\":[[\"Item\",\"Price\"]]}].") }; v = o }
        if let d = v as? [String: Any] {
            for k in ["ops", "operations", "steps", "sheet"] { if let l = d[k] as? [Any], !l.isEmpty { v = l; break } }
            if v is [String: Any] { v = [d] }
        }
        guard let l = v as? [Any], !l.isEmpty else { throw C9Error("Nothing was done: sheet needs a list of operations, like [{\"design\":\"used\"}].") }
        guard l.count <= most else { throw C9Error("Nothing was done: at most \(most) sheet operations in one go.") }
        var out: [SheetOp] = []
        for (i, x) in l.enumerated() {
            guard let d = x as? [String: Any] else { throw C9Error("Nothing was done: sheet operation \(i + 1) is not an object like {\"design\":\"used\"}.") }
            var name = ""
            do {
                let (verb, args, first) = try verb(d); name = verb
                out += try one(verb, args, first)
            } catch let e as C9Error { throw C9Error("Nothing was done: sheet operation \(i + 1)\(name.isEmpty ? "" : " (\(name))"): \(e.msg).") }
        }
        if out.count > 1, out.contains(where: { $0.verb == "undo" }) { throw C9Error("Nothing was done: undo stands alone, as {\"undo\":true}.") }
        let cells = out.reduce(0) { n, o in if case .write(let m) = o.kind { return n + m.count * (m.first?.count ?? 0) }; return n }
        guard cells <= 2 * mostCells else { throw C9Error("Nothing was done: that is \(cells) cells to write. At most \(2 * mostCells) in one go.") }
        return out
    }

    private static func verb(_ d: [String: Any]) throws -> (String, SheetArgs, Any?) {
        var keys: [String: String] = [:]
        for k in d.keys { keys[SheetArgs.key(k)] = k }
        /// `name`: how the operation was called; `first`: what stood behind it.
        func made(_ v: String, _ name: String, _ given: [String: Any], _ value: Any?) -> (String, SheetArgs, Any?) {
            var rest = given, first = value
            // {"chart":{"type":"pie","range":"A1:B5"}}: what is inside belongs to the operation.
            if let o = first as? [String: Any], !["format", "page", "view"].contains(v) { rest.merge(o) { $1 }; first = nil }
            // {"insertColumns":2}, {"op":"deleteRows","at":3}: the name says rows or columns, so a bare number is not left to guessing.
            if v == "insert" || v == "delete", name != v {
                let which = name.contains("row") ? "rows" : "columns"
                if let f = first, !SheetArgs.isBool(f) { rest[which] = f; first = nil } else { first = which }
            }
            if ["autofit", "merge", "unmerge"].contains(name), let f = first {
                if !SheetArgs.isBool(f), (try? SheetArea.parse(f)) != nil { rest[name] = true } else { rest[name] = f; first = nil }
            }
            return (v, SheetArgs(rest, v), first)
        }
        func called(_ k: String, strict: Bool) throws -> (String, SheetArgs, Any?)? {
            guard let key = keys[k], let s = d[key] as? String else { return nil }
            let n = SheetArgs.key(s)
            guard let v = verbs.first(where: { $0.1.contains(n) }) else { if !strict { return nil }; throw C9Error("there is no “\(clean(s, 30))”. There are: \(all)") }
            var rest = d; rest.removeValue(forKey: key)
            return made(v.0, n, rest, nil)
        }
        for k in ["op", "operation", "action", "do"] { if let x = try called(k, strict: true) { return x } }
        for (v, names) in verbs {
            for n in names { if let k = keys[n] {
                if v == "view" { return (v, SheetArgs(d, v), nil) }
                var rest = d; rest.removeValue(forKey: k)
                // {"type":"table","table":"A1:D9"} says it twice.
                if let key = keys["type"], let s = d[key] as? String, SheetArgs.key(s) == n { rest.removeValue(forKey: key) }
                return made(v, n, rest, d[k])
            } }
        }
        if let x = try called("type", strict: false) { return x }
        if keys["rows"] != nil || keys["values"] != nil || keys["value"] != nil { return ("write", SheetArgs(d, "write"), nil) }
        if keys.keys.contains(where: { looks.contains($0) }) { return ("format", SheetArgs(d, "format"), nil) }
        throw C9Error("it names nothing to do. There are: \(all)")
    }

    private static func area(_ v: Any?, _ a: SheetArgs, or fallback: SheetArea? = nil) throws -> (String?, SheetArea) {
        let named = try a.text("sheet", "worksheet", "tab").map(SheetArea.sheetName)
        var v = v ?? a.place()
        if let b = v, SheetArgs.isBool(b), flag(b) { v = nil }
        guard let v else {
            guard let f = fallback else { throw C9Error("it needs a place, like {\"\(a.verb)\":\"B2:D9\"}") }
            return (named, f)
        }
        let p = try SheetArea.parse(v)
        return (p.sheet ?? named, p.area)
    }

    private static func one(_ verb: String, _ a: SheetArgs, _ first: Any?) throws -> [SheetOp] {
        func op(_ k: SheetOp.Kind, _ p: (String?, SheetArea)?, _ notes: [String] = []) -> [SheetOp] { [SheetOp(kind: k, sheet: p?.0, area: p?.1, notes: notes)] }
        func sheetOnly() throws -> String? { try a.text("sheet", "worksheet", "tab").map(SheetArea.sheetName) }
        switch verb {
        case "write": return try write(a, first)
        case "series": return try series(a, first)
        case "formula":
            var f = first, place: Any?
            if let s = first as? String, !s.trimmingCharacters(in: .whitespaces).hasPrefix("="), (try? SheetArea.parse(s)) != nil { place = s; f = a.take("is", "value", "text", "formula", "formulas") }
            f = f ?? a.take("formula", "formulas", "is", "value", "text")
            let p = try area(place ?? a.take("in", "at", "range", "cells", "to", "cell"), a)
            try a.end("in, sheet")
            if let l = f as? [Any] {
                // One for each cell: written like values.
                let across = p.1.single.map { $0.cols > 1 && $0.rows == 1 } ?? false
                let rows: [[Any]] = l.first is [Any] ? l.compactMap { $0 as? [Any] } : across ? [l] : l.map { [$0] }
                guard let r = p.1.single, r.count <= mostCells || r.count == 0 else { throw C9Error("“in” must be one range like \"D2:D9\" for a list of formulas") }
                let m = try rows.map { try $0.map { v -> SheetValue in guard let s = v as? String else { throw C9Error("a formula is a text like \"=B2*C2\"") }; return .formula(try formula(s)) } }
                return op(.write(try even(m)), (p.0, .cells([SheetRect(r.r1, r.c1, r.r1, r.c1)])))
            }
            guard let s = f as? String else { throw C9Error("it needs the formula and where: {\"formula\":\"=B2*C2\",\"in\":\"D2:D9\"}") }
            switch p.1 {
            case .cells(let l): guard l.reduce(0, { $0 + $1.count }) <= 200_000 else { throw C9Error("give the rows too: \"D2:D200\" instead of the whole column") }
            case .open, .selection: break
            default: throw C9Error("say which cells get the formula, like \"D2:D9\"")
            }
            return op(.formula(try formula(s)), p)
        case "clear":
            let p = try area(first, a)
            let w = try a.word("what", "kind", "only", of: ["contents": SheetOp.Clear.contents, "values": .contents, "content": .contents, "formats": .formats, "format": .formats, "formatting": .formats, "all": .all, "everything": .all, "both": .all]) ?? .contents
            try a.end("what (contents, formats, all), sheet")
            return op(.clear(w), p)
        case "insert", "delete": return try lines(verb, a, first)
        case "sort":
            let p = try area(first, a, or: .table)
            guard let by = a.take("by", "keys", "key", "column", "columns", "orderby") else { throw C9Error("say by what: \"by\":[\"Region\",\"-Amount\"] (a minus: largest first)") }
            let down = try a.word("order", "direction", of: orders) ?? !(try a.bool("ascending", "asc") ?? !(try a.bool("descending", "desc") ?? false))
            let head = try a.bool("header", "hasheader", "headers")
            try a.end("by, order, header, sheet")
            var keys: [(String, Bool)] = []
            for k in by as? [Any] ?? [by] {
                if let d = k as? [String: Any] {
                    let x = SheetArgs(d, "sort")
                    guard let c = try x.text("column", "by", "key", "name", "field") else { throw C9Error("a key is {\"column\":\"Amount\",\"order\":\"desc\"}") }
                    let o = try x.word("order", "direction", of: orders) ?? !(try x.bool("ascending", "asc") ?? !(try x.bool("descending", "desc") ?? false))
                    try x.end("column, order"); keys.append((c, o))
                } else if let s = k as? String, !s.isEmpty {
                    var t = s, d = down
                    if t.hasPrefix("-") { t = String(t.dropFirst()); d = true } else if t.hasPrefix("+") { t = String(t.dropFirst()); d = false }
                    if let g = SheetText.groups(#"(?i)^(.+?)\s+(asc|ascending|desc|descending)$"#, t) { t = g[1]; d = g[2].lowercased().hasPrefix("d") }
                    keys.append((t.trimmingCharacters(in: .whitespaces), d))
                } else if let n = int(k), !SheetArgs.isBool(k) { keys.append(("#\(abs(n))", n < 0 || down)) } else { throw C9Error("a key is a column's name or letter") }
            }
            guard (1...9).contains(keys.count), keys.allSatisfy({ !$0.0.isEmpty }) else { throw C9Error("sort by 1 to 9 columns") }
            return op(.sort(keys, head), p)
        case "filter": return try filter(a, first)
        case "replace":
            // {"replace":"old","with":"new"}, {"find":"old","replace":"new"}, {"replace":"A1:F20","what":"old","with":"new"}
            let what = try a.text("find", "what", "old", "search", "from", "text"), with = try a.text("with", "new", "replacement", "to", "by"), own = try a.text("replace") ?? first as? String
            if let what, let with { return try replace(a, what, try area(own, a, or: .used), with) }
            if let what, let own { return try replace(a, what, try area(nil, a, or: .used), own) }
            guard let own else { throw C9Error("write {\"replace\":\"old\",\"with\":\"new\",\"in\":\"A1:F20\"}") }
            guard let with else { throw C9Error("“with” is missing: the new words (\"\" to take them out)") }
            return try replace(a, own, try area(nil, a, or: .used), with)
        case "autofill":
            let p = try area(first ?? a.take("to"), a)
            let types = ["series": "fill series", "copy": "fill copy", "days": "fill days", "weekdays": "fill weekdays", "months": "fill months", "years": "fill years", "default": "fill default",
                         "values": "fill values", "formats": "fill formats", "linear": "linear trend", "growth": "growth trend"]
            let t = try a.word("type", "kind", "as", of: types) ?? "fill series"
            let from = try a.take("from", "source").map { try SheetArea.parse($0).area }
            try a.end("from, type (series, copy, days, weekdays, months, years), sheet")
            guard let to = p.1.single, !to.wholeColumns, !to.wholeRows, to.count > 1 else { throw C9Error("give the whole stretch to fill, first cells included, like \"A2:A13\"") }
            if let from { guard let f = from.single, f.r1 == to.r1, f.c1 == to.c1, f.r2 <= to.r2, f.c2 <= to.c2, f != to else { throw C9Error("“from” must be the first cells of \(to.address)") } }
            return op(.autofill(from: from?.single, type: t), p)
        case "format": return try format(a, first)
        case "rule": return try rule(a, first)
        case "choices":
            var l = first as? [Any], place: Any? = first is [Any] ? nil : first
            if let v = a.take("choices", "values", "list", "options", "items") { l = v as? [Any] ?? (v as? String).map { $0.components(separatedBy: ",") } }
            if let s = place as? String, l == nil, s.contains(","), (try? SheetArea.parse(s)) == nil { l = s.components(separatedBy: ","); place = nil }
            let from = try a.take("from", "source").map { try SheetArea.parse($0) }
            let off = try a.bool("off", "remove", "clear") ?? (first.map { SheetArgs.isBool($0) && !flag($0) } ?? false)
            if first.map({ SheetArgs.isBool($0) }) ?? false { place = nil }
            let p = try area(place, a)
            if let k = a.take("type") as? String, SheetArgs.key(k) != "list" { throw C9Error("only a list of choices can be made: {\"choices\":[\"Open\",\"Done\"],\"in\":\"D2:D20\"}") }
            try a.end("in, from (a range with the choices), sheet")
            if off { return op(.choices([], from: nil, off: true), p) }
            if let f = from {
                guard let r = f.area.single else { throw C9Error("“from” must be one range like \"Lists!A2:A9\"") }
                return op(.choices([], from: "=" + (f.sheet.map { "'" + $0.replacingOccurrences(of: "'", with: "''") + "'!" } ?? "") + r.fixed, off: false), p)
            }
            let words = (l ?? []).compactMap { v in (v as? String) ?? num(v).map { SheetText.plain($0) } }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            guard !words.isEmpty else { throw C9Error("write {\"choices\":[\"Open\",\"Done\"],\"in\":\"D2:D20\"}") }
            guard !words.contains(where: { $0.contains(",") }), words.joined(separator: ",").count <= 255, words[0].hasPrefix("=") == false else { throw C9Error("a list holds at most 255 characters and no commas inside a choice. Write the choices into cells and give \"from\":\"Lists!A2:A9\"") }
            return op(.choices(words, from: nil, off: false), p)
        case "table":
            let p = try area(first, a, or: .table)
            var style = "TableStyleMedium2"
            if let s = try a.text("style", "look") {
                guard let g = SheetText.groups(#"(?i)^(?:tablestyle)?\s*(light|medium|dark)\s*(\d{1,2})$"#, s), let n = Int(g[2]), n >= 1, n <= (g[1].lowercased() == "light" ? 21 : g[1].lowercased() == "medium" ? 28 : 11) else { throw C9Error("“style” must be like \"medium 2\" (light 1-21, medium 1-28, dark 1-11)") }
                style = "TableStyle" + g[1].capitalized + "\(n)"
            }
            let name = try a.text("name")
            if let name, !SheetText.matches(name, #"^[\p{L}_][\p{L}\p{N}_.]{0,60}$"#) || SheetRect.parse(name) != nil { throw C9Error("a table's name has letters, digits and _ only, like \"Sales\"") }
            _ = try a.bool("header", "headers")
            try a.end("style, name, sheet")
            return op(.table(name: name, style: style), p)
        case "freeze":
            var rows = 0, cols = 0
            let sheet: String?
            var off = false, given = first ?? a.place()
            if let g = given, SheetArgs.isBool(g) { off = !flag(g); if !off { rows = 1 }; given = nil } else if let g = given, let n = int(g) { rows = n; given = nil }
            if let r = try a.number("rows", "row", in: 0...200) { rows = Int(r) }
            if let c = try a.number("columns", "cols", "column", in: 0...50) { cols = Int(c) }
            if let s = given as? String {
                switch SheetArgs.key(s) {
                case "toprow", "top", "row", "firstrow", "header", "headerrow": rows = 1
                case "firstcolumn", "column", "left": cols = 1
                case "both": rows = 1; cols = 1
                case "off", "none", "no": off = true
                default:
                    let p = try SheetArea.parse(s)
                    guard let r = p.area.single else { throw C9Error("name the first cell that scrolls: \"B2\" keeps row 1 and column A in view") }
                    if r.wholeRows { rows = r.r2 } else if r.wholeColumns { cols = r.c2 } else { rows = r.r1 - 1; cols = r.c1 - 1 }
                    if let n = p.sheet { var out = op(.freeze(rows: rows, cols: cols), (n, .used)); out[0].area = nil; return try out + view(a, n) }
                }
            }
            sheet = try sheetOnly()
            guard off || rows + cols > 0 else { throw C9Error("name the first cell that scrolls: \"B2\" keeps row 1 and column A in view") }
            guard (0...200).contains(rows), cols <= 50 else { throw C9Error("that is too much to keep in view: at most 200 rows and 50 columns") }
            return try [SheetOp(kind: .freeze(rows: off ? 0 : rows, cols: off ? 0 : cols), sheet: sheet, area: nil)] + view(a, sheet)
        case "view":
            if let d = a.take("view") as? [String: Any] { let x = SheetArgs(d, "view"); let s = try sheetOnly(); try a.end("gridlines, zoom, headings"); return try view(x, s, must: true) }
            return try view(a, try sheetOnly(), must: true)
        case "page":
            let sheet = try sheetOnly()
            var x = a
            if let d = first as? [String: Any] { try a.end("sheet"); x = SheetArgs(d, "page") }
            var p = SheetPage()
            if let s = first as? String { p.landscape = try pageWay(s) }
            if let v = x.take("landscape") { p.landscape = try SheetArgs.bool(v, "landscape") }
            if let s = try x.text("orientation") { p.landscape = try pageWay(s) }
            if try x.bool("portrait") == true { p.landscape = false }
            if let v = x.take("fitwide", "fitcolumns", "fittowidth", "fit", "wide") { p.wide = SheetArgs.isBool(v) ? (flag(v) ? 1 : nil) : v is String ? 1 : min(max(int(v) ?? 1, 1), 50) }
            if let v = x.take("fittall", "tall", "fittoheight") { p.tall = SheetArgs.isBool(v) ? (flag(v) ? 1 : nil) : min(max(int(v) ?? 1, 0), 200) }
            func lines(_ v: Any?, rows: Bool) throws -> String? {
                guard let v else { return nil }
                if SheetArgs.isBool(v) { return flag(v) ? (rows ? "$1:$1" : "$A:$A") : "" }
                guard let r = try SheetArea.parse(v).area.single else { throw C9Error("give the rows to repeat, like \"1:1\"") }
                if rows { return "$\(r.r1):$\(r.wholeColumns ? r.r1 : r.r2)" }
                return "$\(SheetRect.letters(r.c1)):$\(SheetRect.letters(r.wholeRows ? r.c1 : r.c2))"
            }
            p.rows = try lines(x.take("repeatrows", "repeatheader", "repeat", "titlerows", "repeatrow", "repeatheaderrow", "headerrow"), rows: true)
            p.cols = try lines(x.take("repeatcolumns", "repeatcols", "titlecolumns"), rows: false)
            if let v = x.take("area", "printarea", "range") { guard let r = try SheetArea.parse(v).area.single else { throw C9Error("“area” must be one range") }; p.area = r.fixed }
            p.center = try x.bool("center", "centre", "centerhorizontally")
            p.header = try x.text("header", "centerheader", most: 200); p.footer = try x.text("footer", "centerfooter", most: 200)
            if let v = x.take("margins", "margin") {
                guard let m = ["narrow": 18.0, "normal": 50.0, "wide": 72.0][(v as? String)?.lowercased() ?? ""] ?? num(v), (0...200).contains(m) else { throw C9Error("“margins” must be narrow, normal or wide") }
                p.margin = m
            }
            try x.end("landscape, fitWide (pages), fitTall, repeatRows, repeatColumns, area, center, header, footer, margins, sheet")
            guard p != SheetPage() else { throw C9Error("write {\"page\":{\"landscape\":true,\"fitWide\":1,\"repeatRows\":\"1:1\"}}") }
            return [SheetOp(kind: .page(p), sheet: sheet, area: nil)]
        case "chart": return try chart(a, first)
        case "addSheet":
            guard let n = try (first as? String) ?? a.text("name", "sheet", "title") else { throw C9Error("write {\"addSheet\":\"Summary\"}") }
            let name = try SheetArea.sheetName(n), before = try a.text("before").map(SheetArea.sheetName), after = try a.text("after").map(SheetArea.sheetName)
            try a.end("before, after")
            let add = SheetOp(kind: .addSheet(name), sheet: nil, area: nil)
            return before == nil && after == nil ? [add] : [add, SheetOp(kind: .moveSheet(name, before: before, after: after), sheet: nil, area: nil)]
        case "renameSheet":
            var old = try first as? String ?? a.text("from", "old", "sheet"), new = try a.text("to", "name", "new", "newname", "as")
            if new == nil, old != nil { new = old; old = nil }
            try a.end("to")
            guard let new else { throw C9Error("write {\"renameSheet\":\"Sheet1\",\"to\":\"Sales\"}") }
            return [SheetOp(kind: .renameSheet(try old.map { $0.isEmpty ? "" : try SheetArea.sheetName($0) } ?? "", try SheetArea.sheetName(new)), sheet: nil, area: nil)]
        case "copySheet":
            let old = try first as? String ?? a.text("from", "sheet") ?? "", new = try a.text("to", "name", "as", "newname").map(SheetArea.sheetName)
            try a.end("to")
            return [SheetOp(kind: .copySheet(old.isEmpty ? "" : try SheetArea.sheetName(old), new), sheet: nil, area: nil)]
        case "moveSheet":
            let n = try first as? String ?? a.text("sheet", "name") ?? "", b = try a.text("before").map(SheetArea.sheetName), f = try a.text("after").map(SheetArea.sheetName)
            try a.end("before, after")
            guard (b == nil) != (f == nil) else { throw C9Error("write {\"moveSheet\":\"Data\",\"before\":\"Summary\"} or \"after\"") }
            return [SheetOp(kind: .moveSheet(n.isEmpty ? "" : try SheetArea.sheetName(n), before: b, after: f), sheet: nil, area: nil)]
        case "deleteSheet":
            guard let n = try first as? String ?? a.text("sheet", "name") else { throw C9Error("write {\"deleteSheet\":\"Old\"}") }
            try a.end("nothing more")
            return [SheetOp(kind: .deleteSheet(try SheetArea.sheetName(n)), sheet: nil, area: nil)]
        case "goto":
            var sheet = try sheetOnly(), place: SheetArea?, also: String?
            if let s = first as? String ?? (a.place() as? String) {
                // "Jan", "HR" and "Q1" are names of sheets much more often than places. A single letter and a cell may be either: Excel is asked.
                let word = SheetText.matches(s, "^[A-Za-z]{2,3}$")
                if !word, let p = try? SheetArea.parse(s), p.area != .table { sheet = p.sheet ?? sheet; place = p.area; if sheet == nil { also = try? SheetArea.sheetName(s) } } else { sheet = try SheetArea.sheetName(s) }
            }
            try a.end("sheet")
            guard sheet != nil || place != nil else { throw C9Error("write {\"goto\":\"Sales!A1\"}") }
            return [SheetOp(kind: .goto, sheet: sheet, area: place, also: also)]
        case "tabColor":
            guard let v = first ?? a.take("color", "colour") else { throw C9Error("write {\"tabColor\":\"blue\",\"sheet\":\"Sales\"}") }
            let c = try SheetArgs.color(v, "tabColor"), s = try sheetOnly()
            try a.end("sheet")
            return [SheetOp(kind: .tabColor(c), sheet: s, area: nil)]
        case "design":
            var s = SheetStyle(), place = first
            if let t = first as? String, SheetLook.named(t) != nil { s.look = SheetArgs.key(t); place = nil }
            let p = try area(place, a, or: .used)
            if let l = try a.text("look", "style", "theme") {
                if SheetLook.named(l) != nil { s.look = SheetArgs.key(l) }
                else if let c = SheetColor.parse(l).color { s.accent = c }
                else { throw C9Error("“look” must be one of " + SheetLook.names.joined(separator: ", ") + ", or a colour in “accent”") }
            }
            if let c = try a.color("accent", "color", "colour") { s.accent = c }
            if let h = a.take("header", "headerrows", "headers") { s.header = SheetArgs.isBool(h) ? (flag(h) ? 1 : 0) : ["none", "no", "false", "off"].contains((h as? String)?.lowercased() ?? "") ? 0 : min(max(int(h) ?? (h as? String).flatMap { Int($0) } ?? 1, 0), 5) }
            s.bands = try a.bool("bands", "banding", "banded", "stripes"); s.freeze = try a.bool("freeze") ?? true; s.title = try a.bool("title") ?? true
            try a.end("look (\(SheetLook.names.joined(separator: ", "))), accent, bands, header (rows), freeze, sheet")
            if case .cells(let l) = p.1, l.count > 1 { throw C9Error("design one range at a time") }
            return op(.design(s), p)
        case "read":
            let p = try area(first, a, or: .used)
            for k in ["formulas", "formula", "values", "value", "formats", "format", "what", "include"] { _ = a.take(k) }       // it tells all of that anyway
            try a.end("sheet")
            return op(.read, p)
        case "undo": return [SheetOp(kind: .undo, sheet: nil, area: nil)]
        default: throw C9Error("there is no such operation. There are: \(all)")
        }
    }
    private static let orders = ["asc": false, "ascending": false, "up": false, "az": false, "smallestfirst": false, "desc": true, "descending": true, "down": true, "za": true, "largestfirst": true]
    private static func pageWay(_ s: String) throws -> Bool {
        switch s.lowercased() { case "landscape", "wide": return true; case "portrait", "tall": return false; default: throw C9Error("the page is \"landscape\" or \"portrait\"") }
    }
    private static func view(_ a: SheetArgs, _ sheet: String?, must: Bool = false) throws -> [SheetOp] {
        let g = try a.bool("gridlines", "grid", "showgridlines"), z = try a.number("zoom", in: 10...400), h = try a.bool("headings")
        try a.end("gridlines, zoom, headings, sheet")
        if g == nil, z == nil, h == nil { if must { throw C9Error("write {\"gridlines\":false,\"zoom\":120}") }; return [] }
        return [SheetOp(kind: .view(grid: g, zoom: z.map { Int($0) }, headings: h), sheet: sheet, area: nil)]
    }

    // MARK: formulas and values

    /// A formula in English. Looked at for what Excel would only answer with "error".
    static func formula(_ raw: String) throws -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.hasPrefix("=") { s = "=" + s }
        guard s.count > 1, s.count <= 8192 else { throw C9Error("a formula has 1 to 8192 characters") }
        guard s.rangeOfCharacter(from: CharacterSet.controlCharacters.subtracting(.newlines)) == nil else { throw C9Error("the formula holds a character that cannot be in one") }
        var depth = 0, braces = 0, inText = false, inName = false, bare = ""
        for c in s {
            if c == "\"" && !inName { inText.toggle(); continue }
            if c == "'" && !inText { inName.toggle(); continue }
            if inText || inName { continue }
            switch c {
            case "(": depth += 1
            case ")": depth -= 1
            case "{": braces += 1
            case "}": braces -= 1
            case ";" where braces == 0: throw C9Error("write formulas in English with commas: =IF(A1>0,\"yes\",\"no\")")
            case "|": throw C9Error("this kind of formula reaches outside Excel and is not written")
            default: break
            }
            if depth < 0 { break }
            bare.append(c)
        }
        guard depth == 0, !inText, !inName else { throw C9Error("the formula \(clean(s, 60)) is not closed: count the brackets and quotes") }
        if SheetText.matches(bareNames(bare), #"(^|[^A-Z0-9_.])(CALL|REGISTER|REGISTER\.ID|EXEC|EVALUATE|RUN|RTD|SQL\.REQUEST)\s*\("#) { throw C9Error("this kind of formula reaches outside Excel and is not written") }
        return s
    }
    /// Formulas that ask a server on the net, and so could carry what is in the sheet out of the house.
    static func callsOut(_ f: String) -> Bool {
        if SheetText.matches(f, #"'[^']*(://|\\\\)[^']*'!"#) { return true }           // a workbook on a server
        return SheetText.matches(bareNames(f), #"(^|[^A-Z0-9_.])(WEBSERVICE|IMAGE|HYPERLINK|COPILOT|PY|TRANSLATE|DETECTLANGUAGE|IMPORTTEXT|IMPORTCSV)\s*\("#) && !SheetText.matches(f, #"(?i)^=\s*hyperlink\(\s*"[^"]*"\s*(,\s*"[^"]*"\s*)?\)$"#)
    }
    /// Upper case, and without what Excel puts before the names of newer functions: _xlfn.WEBSERVICE is WEBSERVICE.
    private static func bareNames(_ f: String) -> String { f.uppercased().replacingOccurrences(of: #"_XL(FN|WS|UDF|PM)\."#, with: "", options: .regularExpression) }
    /// New words for old ones reach into formulas as well.
    static func turnsOut(_ with: String) -> Bool { callsOut(with) || SheetText.matches(with.uppercased(), "WEBSERVICE|HYPERLINK|COPILOT|IMPORTCSV") }

    static func value(_ v: Any, parse: Bool) throws -> SheetValue {
        if v is NSNull { return .empty }
        if SheetArgs.isBool(v) { return .bool(flag(v)) }
        if let n = num(v) { return .number(n, format: nil) }
        if let s = v as? String {
            guard s.count <= 32_767 else { throw C9Error("a cell holds at most 32767 characters") }
            if s.isEmpty { return .empty }
            guard parse else { return .text(s) }
            let t = s.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("="), t.count > 1 { return .formula(try formula(t)) }
            if let d = SheetText.isoDate(t) { return .date(d.serial, time: d.time, format: nil) }
            if SheetText.matches(t, #"^[+-]?\d+(\.\d+)? ?%$"#), let n = Double(t.dropLast().trimmingCharacters(in: .whitespaces)) { return .number(n / 100, format: n == n.rounded() ? "0%" : "0.0%") }
            // A leading zero is part of a phone number or a code.
            if SheetText.matches(t, #"^-?(0|[1-9]\d{0,14})(\.\d+)?$"#), let n = Double(t) { return .number(n, format: nil) }
            if SheetText.matches(t, #"^-?[1-9]\d{0,2}(,\d{3})+(\.\d+)?$"#), let n = Double(t.filter { $0 != "," }) { return .number(n, format: nil) }
            return .text(s)
        }
        if let d = v as? [String: Any] {
            let a = SheetArgs(d, "write")
            let f = try a.text("format", "number", "numberformat").map { n -> String in guard let f = SheetWords.format(n, decimals: nil) else { throw C9Error("“\(clean(n, 30))” is not a number format") }; return f }
            if let s = a.take("formula") as? String { return .formula(try formula(s)) }
            if let s = a.take("date") as? String { guard let x = SheetText.isoDate(s) else { throw C9Error("a date is {\"date\":\"2026-03-01\"}") }; return .date(x.serial, time: x.time, format: f) }
            if let s = try a.text("text", most: 32_767) { return .text(s) }
            if let x = a.take("value", "number") {
                if let n = num(x), !SheetArgs.isBool(x) { return .number(n, format: f) }
                return try value(x, parse: parse)
            }
        }
        throw C9Error("a cell is a text, a number, true, null, {\"date\":\"2026-03-01\"} or {\"formula\":\"=B2*2\"}")
    }
    private static func even(_ m: [[SheetValue]]) throws -> [[SheetValue]] {
        let w = m.map(\.count).max() ?? 0
        guard !m.isEmpty, w > 0 else { throw C9Error("there is nothing to write") }
        guard m.count * w <= mostCells else { throw C9Error("\(m.count * w) cells are too many for one operation: at most \(mostCells)") }
        return m.map { $0 + Array(repeating: .empty, count: w - $0.count) }
    }

    private static func write(_ a: SheetArgs, _ first: Any?) throws -> [SheetOp] {
        var data = a.take("rows", "values", "value", "data", "row", "text", "formulas"), place = first
        let column = a.take("column", "col"), look = a.part(looks)
        if data == nil, column == nil, first is [Any] { data = first; place = nil }
        if data == nil, column == nil, let f = a.take("formula") as? String { return try one("formula", a, f).map { var o = $0; if o.area == nil { o.area = .selection }; return o } }
        let p = try area(place, a), parse = try a.bool("parse", "dates", "auto") ?? false
        try a.end("rows (a list of rows), value, column, parse (true: \"2026-03-01\", \"12%\" and \"=A1*2\" become date, percent and formula), sheet")
        var rows: [[Any]]
        if let c = column as? [Any] { rows = c.map { [$0] } }
        else if let l = data as? [Any] {
            if l.contains(where: { $0 is [String: Any] && ($0 as! [String: Any]).keys.allSatisfy { !["date", "formula", "text", "value"].contains($0) } }) { throw C9Error("“rows” is a list of rows, each a list of cells: [[\"Item\",\"Price\"],[\"Tea\",12]]") }
            if l.contains(where: { $0 is [Any] }) { rows = l.map { $0 as? [Any] ?? [$0] } }
            else if let r = p.1.single, r.cols == 1, r.rows > 1 { rows = l.map { [$0] } }      // a flat list for a column
            else { rows = [l] }
        } else if let v = data { rows = [[v]] } else { throw C9Error("write {\"write\":\"A1\",\"rows\":[[\"Item\",\"Price\"],[\"Tea\",12]]}") }
        var m = try even(try rows.map { try $0.map { try value($0, parse: parse) } })
        var notes: [String] = []
        // One value for many cells fills them; otherwise only the first cell counts, and the rows say how far it goes.
        if m.count == 1, m[0].count == 1, let r = p.1.single, r.count > 1 {
            guard r.count <= mostCells else { throw C9Error("that is \(r.count) cells: give a smaller range") }
            if case .formula(let f) = m[0][0] { return try [SheetOp(kind: .formula(f), sheet: p.0, area: p.1)] + (look.isEmpty ? [] : format(SheetArgs(look, "format"), r.address).map { var f = $0; f.sheet = p.0; return f }) }
            m = Array(repeating: Array(repeating: m[0][0], count: r.cols), count: r.rows)
        }
        let at: SheetArea
        switch p.1 {
        case .cells(let l):
            guard l.count == 1 else { throw C9Error("write to one place, named by its first cell") }
            let r = l[0]
            if r.count > 1, !r.wholeRows, !r.wholeColumns, r.rows != m.count || r.cols != m[0].count { notes.append("the rows are \(m.count) x \(m[0].count) cells, so they went to \(SheetRect(r.r1, r.c1, r.r1 + m.count - 1, r.c1 + m[0].count - 1).address), not \(r.address)") }
            guard r.r1 + m.count - 1 <= SheetRect.maxRow, r.c1 + m[0].count - 1 <= SheetRect.maxCol else { throw C9Error("the rows do not fit on the sheet from \(r.address)") }
            at = .cells([SheetRect(r.r1, r.c1, r.r1, r.c1)])
        case .selection: at = .selection
        case .open(let c, let r, _): at = .cells([SheetRect(r, c, r, c)])
        default: throw C9Error("name the first cell to write to, like \"A1\"")
        }
        if !parse {
            let f = m.joined().filter { if case .text(let s) = $0 { return s.hasPrefix("=") }; return false }.count
            let d = m.joined().filter { if case .text(let s) = $0 { return SheetText.isoDate(s) != nil }; return false }.count
            if f > 0 { notes.append("\(f) text\(f == 1 ? "" : "s") beginning with = went in as text, not as formulas: add \"parse\":true for formulas") }
            if d > 0 { notes.append("\(d) date\(d == 1 ? "" : "s") went in as text: add \"parse\":true for real dates") }
        }
        let done = SheetOp(kind: .write(m), sheet: p.0, area: at, notes: notes)
        guard !look.isEmpty else { return [done] }
        // {"write":"A1","rows":[…],"bold":true}: the look goes on what was written.
        guard let r = at.single else { throw C9Error("give the look an operation of its own, like {\"format\":\"selection\",\"bold\":true}") }
        let on = SheetRect(r.r1, r.c1, r.r1 + m.count - 1, r.c1 + m[0].count - 1)
        return try [done] + format(SheetArgs(look, "format"), on.address).map { var f = $0; f.sheet = p.0; return f }
    }

    /// Counted here, not by Excel, so that it comes out the same in every language.
    private static func series(_ a: SheetArgs, _ first: Any?) throws -> [SheetOp] {
        let p = try area(first, a)
        guard let r = p.1.single, !r.wholeColumns, !r.wholeRows, r.rows == 1 || r.cols == 1, r.count <= mostCells else { throw C9Error("give one row or column of cells, like \"A2:A13\"") }
        guard let s = a.take("start", "from", "first") else { throw C9Error("write {\"series\":\"A2:A13\",\"start\":1,\"step\":1} or \"start\":\"2026-01-01\",\"unit\":\"month\"") }
        let step = try a.number("step", "by", "increment", in: -1e9...1e9) ?? 1
        let unit = try a.word("unit", "every", of: ["day": "day", "days": "day", "week": "week", "weeks": "week", "month": "month", "months": "month", "quarter": "quarter", "year": "year", "years": "year", "weekday": "weekday", "weekdays": "weekday"])
        let f = try a.text("format", "number").map { n -> String in guard let x = SheetWords.format(n, decimals: nil) else { throw C9Error("“\(clean(n, 30))” is not a number format") }; return x }
        try a.end("start, step, unit (day, weekday, week, month, quarter, year), format, sheet")
        var out: [SheetValue] = []
        if let n = num(s) { out = (0..<r.count).map { .number(((n + step * Double($0)) * 1e10).rounded() / 1e10, format: f) } }
        else if let t = s as? String, let d = SheetText.isoDate(t), let c = SheetText.date(d.serial) {
            var day = d.serial, k = step == step.rounded() ? Int(step) : 1; if k == 0 { k = 1 }
            k = min(max(k, -10_000), 10_000)
            for i in 0..<r.count {
                switch unit ?? "day" {
                case "week": day = d.serial + Double(7 * k * i)
                case "month", "quarter", "year":
                    let months = c.y * 12 + c.m - 1 + i * k * (unit == "year" ? 12 : unit == "quarter" ? 3 : 1), y = months / 12, m = months % 12 + 1
                    guard let x = SheetText.serial(y, m, min(c.d, SheetText.days(max(y, 1), m))) else { throw C9Error("the dates run out of what Excel knows") }
                    day = x
                case "weekday": if i > 0 { var left = abs(k); while left > 0 { day += k > 0 ? 1 : -1; if ![0, 1].contains(Int(day) % 7) { left -= 1 } } }     // 0: Saturday, 1: Sunday
                default: day = d.serial + Double(k * i)
                }
                guard day >= 61, day < 2_958_466 else { throw C9Error("the dates run out of what Excel knows") }
                out.append(.date(day, time: false, format: f))
            }
        } else { throw C9Error("“start” must be a number or a date like \"2026-01-01\"") }
        return [SheetOp(kind: .write(r.cols == 1 ? out.map { [$0] } : [out]), sheet: p.0, area: .cells([SheetRect(r.r1, r.c1, r.r1, r.c1)]))]
    }

    // MARK: rows, columns, filters

    private static func lines(_ verb: String, _ a: SheetArgs, _ first: Any?) throws -> [SheetOp] {
        var place = first
        for (k, isRow) in [("rows", true), ("row", true), ("columns", false), ("column", false)] {       // {"insert":"rows","at":3,"count":2}
            if let s = first as? String, SheetArgs.key(s) == k { place = nil } else if let v = a.take(k) { place = v } else { continue }
            let v = place ?? a.place(["at", "before", "from", "range", "start"])
            let n = try a.number("count", "howmany", "number", in: 1...10_000) ?? 1
            guard let v else { throw C9Error("say which: {\"\(verb)\":\"\(isRow ? "3:5" : "B:C")\"}") }
            if isRow, let r = int(v) ?? (v as? String).flatMap({ Int($0) }) { place = "\(r):\(r + Int(n) - 1)" }
            else if !isRow, let s = v as? String, let c = SheetRect.column(s) ?? SheetRect.parse(s)?.c1, !s.contains(":") { place = "\(SheetRect.letters(c)):\(SheetRect.letters(c + Int(n) - 1))" }
            else if !isRow, let c = int(v), c > 0, c < SheetRect.maxCol { place = "\(SheetRect.letters(c)):\(SheetRect.letters(c + Int(n) - 1))" }
            else { place = v }
            break
        }
        let p = try area(place, a)
        guard case .cells(let l) = p.1, l.count == 1, let r = l.first else { throw C9Error("give rows like \"3:5\" or columns like \"B:C\", one stretch at a time") }
        let shift = try a.text("shift", "move").map { SheetArgs.key($0) }
        try a.end("count, shift (for single cells), sheet")
        guard r.count > 0, !(r.wholeRows && r.rows > 50_000), !(r.wholeColumns && r.cols > 2_000) else { throw C9Error("that is too much at once") }
        let kind: SheetOp.Shift
        if r.wholeRows { kind = .rows } else if r.wholeColumns { kind = .columns } else {
            switch (verb, shift) {
            case ("insert", "down"?): kind = .down
            case ("insert", "right"?): kind = .right
            case ("delete", "up"?): kind = .up
            case ("delete", "left"?): kind = .left
            default: throw C9Error("\(r.address) is a block of cells. For whole rows write \"\(r.r1):\(r.r2)\", for columns \"\(SheetRect.letters(r.c1)):\(SheetRect.letters(r.c2))\"; to move only the neighbours add \"shift\":\"\(verb == "insert" ? "down" : "up")\"" + (verb == "delete" ? "; to empty the cells use clear" : ""))
            }
        }
        return [SheetOp(kind: verb == "insert" ? .insert(kind) : .delete(kind), sheet: p.0, area: p.1)]
    }

    private static func filter(_ a: SheetArgs, _ first: Any?) throws -> [SheetOp] {
        let off = try a.bool("off", "clear", "remove") ?? (first.map { SheetArgs.isBool($0) && !flag($0) } ?? false) || ["off", "none", "clear", "remove"].contains((first as? String)?.lowercased() ?? "")
        if off { let s = try a.text("sheet").map(SheetArea.sheetName); return [SheetOp(kind: .unfilter, sheet: s, area: nil)] }
        let col = try a.text("column", "by", "field", "where", "key"), p = try area(first, a, or: .table)
        func t(_ v: Any) throws -> String {
            guard let s = (v as? String) ?? num(v).map({ SheetText.plain($0) }), s.count <= 200 else { throw C9Error("what to filter for must be a text or a number") }
            return s
        }
        func calm(_ s: String) -> String { s.replacingOccurrences(of: "~", with: "~~").replacingOccurrences(of: "*", with: "~*").replacingOccurrences(of: "?", with: "~?") }
        var c: [String] = [], many = false
        if let v = a.take("is", "equals", "value", "values", "equal") {
            if let l = v as? [Any] { c = try l.map(t); many = c.count > 1; if c.count == 1 { c = ["=" + calm(c[0])] } } else { c = ["=" + calm(try t(v))] }
        } else if let v = a.take("isnot", "not", "except") { c = ["<>" + calm(try t(v))] }
        else if let v = a.take("contains", "has") { c = ["=*" + calm(try t(v)) + "*"] }
        else if let v = a.take("startswith", "beginswith") { c = ["=" + calm(try t(v)) + "*"] }
        else if let l = a.take("between") as? [Any], l.count == 2 { c = [">=" + (try t(l[0])), "<=" + (try t(l[1]))] }
        else if let v = a.take("above", "greaterthan", "over", "after") { c = [">" + (try t(v))] }
        else if let v = a.take("below", "lessthan", "under", "before") { c = ["<" + (try t(v))] }
        else if let v = a.take("atleast", "min") { c = [">=" + (try t(v))] }
        else if let v = a.take("atmost", "max") { c = ["<=" + (try t(v))] }
        else if try a.bool("blank", "empty") == true { c = ["="] } else if try a.bool("notblank", "filled") == true { c = ["<>"] }
        // Excel compares dates by their number.
        c = c.map { x in
            guard let g = SheetText.groups(#"^(<>|>=|<=|=|>|<)(\d{4}-\d{2}-\d{2})$"#, x), let d = SheetText.isoDate(g[2]) else { return x }
            return g[1] + SheetText.plain(d.serial)
        }
        try a.end("column, is, isNot, contains, startsWith, above, below, atLeast, atMost, between, blank, off, sheet")
        guard c.isEmpty || col != nil else { throw C9Error("say which column: \"column\":\"Region\"") }
        guard !c.isEmpty || col == nil else { throw C9Error("say what to show: \"is\":\"North\" or \"above\":100") }
        return [SheetOp(kind: .filter(col, c, many), sheet: p.0, area: p.1)]
    }

    private static func replace(_ a: SheetArgs, _ what: String, _ p: (String?, SheetArea), _ with: String) throws -> [SheetOp] {
        let whole = try a.bool("whole", "wholecell", "exact") ?? false, m = try a.bool("matchcase", "case", "casesensitive") ?? false, wild = try a.bool("wildcards", "wild") ?? false
        try a.end("with, in, whole, matchCase, wildcards, sheet")
        guard !what.isEmpty, what.rangeOfCharacter(from: .controlCharacters) == nil else { throw C9Error("say which words to replace") }
        if with.hasPrefix("=") { _ = try formula(with) }
        return [SheetOp(kind: .replace(what, with, whole: whole, matchCase: m, wild: wild), sheet: p.0, area: p.1)]
    }

    // MARK: format

    private static let formatKnows = "bold, italic, underline, strike, size, font, color, fill, align, valign, wrap, number, decimals, borders, indent, rotate, merge, height, width, autofit, sheet"
    private static func format(_ a: SheetArgs, _ first: Any?) throws -> [SheetOp] {
        var place = first
        if first is [String: Any] { place = nil }
        let x: SheetArgs
        if let d = first as? [String: Any] { x = SheetArgs(d.merging(["range": a.place() as Any? ?? NSNull(), "sheet": a.take("sheet") ?? NSNull()]) { l, _ in l }, "format"); try a.end(formatKnows) } else { x = a }
        let p = try area(place, x)
        var s: [SheetProp] = []
        if let v = try x.bool("bold") { s.append(.bold(v)) }
        if let v = try x.bool("italic", "italics") { s.append(.italic(v)) }
        if let v = try x.word("underline", of: SheetWords.underline.merging(["true": "underline style single"]) { l, _ in l }) { s.append(.underline(v)) }
        if let v = try x.bool("strike", "strikethrough") { s.append(.strike(v)) }
        if let v = try x.number("size", "fontsize", in: 1...409) { s.append(.size(v)) }
        if let v = try x.text("font", "fontname", "fontfamily", most: 60) { guard SheetText.matches(v, #"^[\p{L}\p{N} .\-_+&()]{1,60}$"#) else { throw C9Error("“font” must be a font's name") }; s.append(.font(v)) }
        if let c = try x.color("color", "colour", "textcolor", "fontcolor", "textcolour") { s.append(.color(c)) }
        if let c = try x.color("fill", "background", "backgroundcolor", "fillcolor", "bg") { s.append(.fill(c)) }
        if let v = try x.word("align", "alignment", "horizontal", "halign", "horizontalalignment", of: SheetWords.align) { s.append(.align(v)) }
        if let v = try x.word("valign", "vertical", "verticalalign", "verticalalignment", of: SheetWords.valign) { s.append(.valign(v)) }
        if let v = try x.bool("wrap", "wraptext") { s.append(.wrap(v)) }
        if let v = try x.number("indent", in: 0...15) { s.append(.indent(Int(v))) }
        if let v = try x.number("rotate", "rotation", "orientation", in: -90...90) { s.append(.rotate(Int(v))) }
        let dec = try x.number("decimals", "decimalplaces", in: 0...10).map { Int($0) }
        if let v = try x.text("number", "numberformat", "format", most: 200) {
            guard let f = SheetWords.format(v, decimals: dec) else { throw C9Error("“\(clean(v, 40))” is not a number format. Names: euro, dollar, pound, yen, rupee, rand, kwacha, naira, money, thousands, decimal, integer, percent, date, datetime, time, month, text, accounting, general; or as Excel writes it: \"#,##0.00\"") }
            s.append(.number(f))
        } else if let dec { s.append(.number(SheetWords.format("decimal", decimals: dec)!)) }
        if let v = x.take("borders", "border") { s += try borders(v, x) }
        if let v = try x.number("height", "rowheight", in: 0...409) { s.append(.rowHeight(v)) }
        if let v = x.take("width", "columnwidth", "colwidth") {
            if let n = num(v), !SheetArgs.isBool(v) { guard (0...255).contains(n) else { throw C9Error("“width” must be 0 to 255 (characters)") }; s.append(.colWidth(n)) }
            else if ["auto", "fit", "autofit"].contains((v as? String)?.lowercased() ?? "") { s.append(.fitCols) } else { throw C9Error("“width” must be a number of characters or \"auto\"") }
        }
        if let v = x.take("autofit", "autosize") {
            switch SheetArgs.isBool(v) ? (flag(v) ? "columns" : "") : (v as? String)?.lowercased() ?? "columns" {
            case "": break
            case "rows", "row", "height": s.append(.fitRows)
            case "both", "all": s += [.fitCols, .fitRows]
            default: s.append(.fitCols)
            }
        }
        var merge: Bool?, across = false
        if let v = x.take("merge") { if let t = v as? String, t.lowercased() == "across" { merge = true; across = true } else { merge = try SheetArgs.bool(v, "merge") } }
        if let v = try x.bool("unmerge"), v { merge = false }
        let force = try x.bool("force") ?? false
        try x.end(formatKnows)
        guard !s.isEmpty || merge != nil else { throw C9Error("say what to change: {\"format\":\"A1:F1\",\"bold\":true,\"fill\":\"blue\",\"color\":\"white\"}") }
        return [SheetOp(kind: .format(s, merge: merge, across: across, force: force), sheet: p.0, area: p.1)]
    }

    private static func borders(_ v: Any, _ a: SheetArgs) throws -> [SheetProp] {
        var sides: [String] = [], color = try a.color("bordercolor", "bordercolour") ?? SheetColor(hex: 0xBFC5CD), weight = try a.word("borderweight", of: SheetWords.weights), style = try a.word("borderstyle", of: SheetWords.lines)
        func add(_ w: Any) throws {
            if SheetArgs.isBool(w) { sides += flag(w) ? ["all"] : ["none"]; return }
            if let s = w as? String, s.contains(" "), let c = SheetColor.parse(s).color { color = c; return }
            for s in (w as? String)?.components(separatedBy: CharacterSet(charactersIn: ", +")).map({ SheetArgs.key($0) }).filter({ !$0.isEmpty }) ?? ["?"] {
                if let x = SheetWords.weights[s] { weight = x; continue }
                if let x = SheetWords.lines[s] { style = x; continue }
                if s != "none", let c = SheetColor.parse(s).color { color = c; continue }
                sides.append(s)
            }
        }
        if let d = v as? [String: Any] {
            let b = SheetArgs(d, "borders")
            if let w = b.take("sides", "side", "where", "edges", "type") { for x in w as? [Any] ?? [w] { try add(x) } }
            if let c = try b.color("color", "colour") { color = c }
            if let w = try b.word("weight", "width", "thickness", of: SheetWords.weights) { weight = w }
            if let w = try b.word("style", "line", of: SheetWords.lines) { style = w }
            for k in ["all", "outline", "inside", "top", "bottom", "left", "right", "none"] { if let on = try b.bool(k), on { sides.append(k) } }
            try b.end("sides (all, outline, inside, top, bottom, left, right, none), weight (thin, medium, thick), style (solid, dash, dot, double), color")
        } else { for x in v as? [Any] ?? [v] { try add(x) } }
        if sides.isEmpty { sides = ["all"] }
        var edges: [String] = []
        for s in sides {
            switch s {
            case "all", "grid", "box and inside", "true": edges += ["edge top", "edge bottom", "edge left", "edge right", "inside horizontal", "inside vertical"]
            case "outline", "outside", "box", "around": edges += ["edge top", "edge bottom", "edge left", "edge right"]
            case "inside", "inner": edges += ["inside horizontal", "inside vertical"]
            case "horizontal", "rows": edges += ["inside horizontal"]
            case "vertical", "columns": edges += ["inside vertical"]
            case "none", "off", "no": return ["edge top", "edge bottom", "edge left", "edge right", "inside horizontal", "inside vertical"].map { .border(edge: $0, line: nil, weight: "", color: nil) }
            default: guard let e = SheetWords.edges[s] else { throw C9Error("“borders” must be all, outline, inside, top, bottom, left, right or none, not “\(clean(s, 20))”") }; edges.append(e)
            }
        }
        var seen = Set<String>()
        return edges.filter { seen.insert($0).inserted }.map { .border(edge: $0, line: style ?? "continuous", weight: weight ?? "border weight thin", color: color) }
    }

    // MARK: rules and charts

    private static func rule(_ a: SheetArgs, _ first: Any?) throws -> [SheetOp] {
        let p = try area(first, a)
        if case .cells(let l) = p.1, l.count > 1 { throw C9Error("one range for each rule") }
        for k in ["type", "operator", "test"] {
            guard let v = a.take(k) else { continue }
            guard let s = v as? String, let to = ruleWords[s.trimmingCharacters(in: .whitespaces)] ?? ruleWords[SheetArgs.key(s)] else { throw a.bad(k, "one of above, below, atLeast, atMost, between, equals, isNot, contains, duplicates, blank, top, scale, bars, formula") }
            var x = to == "scale" ? a.take("colors", "colours", "value") : a.take("value", "values", "text", "formula", "to")
            if to == "between", !(x is [Any]), let lo = x ?? a.take("min", "from"), let hi = a.take("value2", "and", "max") { x = [lo, hi] }
            a.put(to, x ?? (to == "top" ? 10 : true))
        }
        var t: SheetRule.Test?, fill = try a.color("fill", "background"), color = try a.color("color", "colour", "textcolor"), bold = try a.bool("bold")
        func v(_ x: Any) throws -> SheetValue {
            if let n = num(x), !SheetArgs.isBool(x) { return .number(n, format: nil) }
            guard let s = x as? String, s.count <= 200 else { throw C9Error("a rule compares with a number, a text or a formula like \"=$B$1\"") }
            if s.hasPrefix("=") { return .formula(try formula(s)) }
            if let d = SheetText.isoDate(s) { return .date(d.serial, time: d.time, format: nil) }
            return .text(s)
        }
        if let s = a.take("scale", "colorscale", "colourscale") {
            var c: [SheetColor] = []
            if let w = s as? String {
                let parts = w.lowercased().components(separatedBy: CharacterSet(charactersIn: "-, ")).filter { !$0.isEmpty && $0 != "to" }
                let soft: [String: SheetColor] = ["red": SheetColor(hex: 0xF8696B), "yellow": SheetColor(hex: 0xFFEB84), "green": SheetColor(hex: 0x63BE7B), "blue": SheetColor(hex: 0x5A8AC6), "white": .white, "orange": SheetColor(hex: 0xF4B183)]
                c = try parts.map { if let x = soft[$0] { return x }; guard let x = SheetColor.parse($0).color else { throw C9Error("“scale” is like \"red-yellow-green\" (lowest first)") }; return x }
            } else if let l = s as? [Any] { c = try l.map { guard let x = try SheetArgs.color($0, "scale") else { throw C9Error("“scale” needs colours") }; return x } }
            if c.isEmpty { c = [SheetColor(hex: 0xF8696B), SheetColor(hex: 0xFFEB84), SheetColor(hex: 0x63BE7B)] }
            if c.count == 1 { c = [.white, c[0]] }
            guard c.count <= 3 else { throw C9Error("“scale” takes 2 or 3 colours, lowest first") }
            t = .scale(c)
        } else if let b = a.take("bars", "databar", "databars") { t = .bars(SheetArgs.isBool(b) ? SheetColor(hex: 0x6FA8DC) : try SheetArgs.color(b, "bars") ?? SheetColor(hex: 0x6FA8DC)) }
        else if let x = a.take("above", "greaterthan", "over", "greater") { t = .compare("operator greater", try v(x), nil) }
        else if let x = a.take("below", "lessthan", "under", "less") { t = .compare("operator less", try v(x), nil) }
        else if let x = a.take("atleast") { t = .compare("operator greater equal", try v(x), nil) }
        else if let x = a.take("atmost") { t = .compare("operator less equal", try v(x), nil) }
        else if let l = a.take("between") { guard let l = l as? [Any], l.count == 2 else { throw C9Error("“between” is [10, 20]") }; t = .compare("operator between", try v(l[0]), try v(l[1])) }
        else if let x = a.take("equals", "is", "equal") { t = .compare("operator equal", try v(x), nil) }
        else if let x = a.take("isnot", "notequals") { t = .compare("operator not equal", try v(x), nil) }
        else if let x = try a.text("contains", "has", most: 200) { t = .contains(x) }
        else if let x = try a.text("formula", "when", "if", most: 1000) { t = .formula(try formula(x)) }
        else if try a.bool("duplicates", "duplicate") == true { t = .duplicates } else if try a.bool("blank", "empty", "blanks") == true { t = .blank }
        else if let n = try a.number("top", in: 1...1000) { t = .top(Int(n)) } else if try a.bool("clear", "remove", "off") == true { t = .clear }
        if let s = try a.word("style", "look", "as", of: ["good": 0, "green": 0, "bad": 1, "red": 1, "neutral": 2, "yellow": 2, "warning": 2]) {
            fill = fill ?? .some([SheetColor(hex: 0xC6EFCE), SheetColor(hex: 0xFFC7CE), SheetColor(hex: 0xFFEB9C)][s]); color = color ?? .some([SheetColor(hex: 0x006100), SheetColor(hex: 0x9C0006), SheetColor(hex: 0x7F5A00)][s])
        }
        let knows = "scale, bars, above, below, atLeast, atMost, between, equals, isNot, contains, duplicates, blank, top, formula, clear; and fill, color, bold or style (good, bad, neutral)"
        try a.end(knows)
        guard let t else { throw C9Error("say when it applies. It knows: \(knows)") }
        if fill == nil, color == nil, bold == nil { fill = .some(SheetColor(hex: 0xFFEB9C)); color = .some(SheetColor(hex: 0x7F5A00)); bold = nil }
        return [SheetOp(kind: .rule(SheetRule(test: t, fill: fill ?? nil, color: color ?? nil, bold: bold)), sheet: p.0, area: p.1)]
    }

    private static let ruleWords = [">": "above", "<": "below", ">=": "atleast", "<=": "atmost", "=": "equals", "==": "equals", "<>": "isnot", "!=": "isnot",
        "above": "above", "greaterthan": "above", "greater": "above", "over": "above", "below": "below", "lessthan": "below", "less": "below", "under": "below",
        "atleast": "atleast", "greaterthanorequal": "atleast", "greaterthanorequalto": "atleast", "greaterorequal": "atleast", "atmost": "atmost", "lessthanorequal": "atmost", "lessthanorequalto": "atmost", "lessorequal": "atmost",
        "between": "between", "equals": "equals", "equal": "equals", "equalto": "equals", "isnot": "isnot", "notequal": "isnot", "notequals": "isnot", "contains": "contains", "containstext": "contains", "text": "contains", "textcontains": "contains",
        "duplicates": "duplicates", "duplicate": "duplicates", "duplicatevalues": "duplicates", "blank": "blank", "blanks": "blank", "empty": "blank", "top": "top", "topn": "top", "top10": "top",
        "scale": "scale", "colorscale": "scale", "colourscale": "scale", "bars": "bars", "databar": "bars", "databars": "bars", "formula": "formula", "expression": "formula", "custom": "formula"]
    static let chartTypes = ["column": "column clustered", "columns": "column clustered", "stackedcolumn": "column stacked", "columnstacked": "column stacked", "bar": "bar clustered", "bars": "bar clustered", "stackedbar": "bar stacked", "barstacked": "bar stacked",
                             "line": "line chart", "lines": "line chart", "linemarkers": "line markers", "pie": "pie chart", "doughnut": "doughnut", "donut": "doughnut", "area": "area chart", "stackedarea": "area stacked", "scatter": "xyscatter", "xy": "xyscatter"]
    private static func chart(_ a: SheetArgs, _ first: Any?) throws -> [SheetOp] {
        var type = "column", place: Any?
        if let s = first as? String { if chartTypes[SheetArgs.key(s)] != nil { type = SheetArgs.key(s) } else { place = s } }
        if let s = try a.text("type", "kind", "charttype") { guard chartTypes[SheetArgs.key(s)] != nil else { throw C9Error("a chart is column, bar, line, pie, doughnut, area, scatter, stacked column or stacked bar") }; type = SheetArgs.key(s) }
        if first is String, place != nil, (try? SheetArea.parse(place!)) == nil { throw C9Error("a chart is column, bar, line, pie, doughnut, area, scatter, stacked column or stacked bar") }
        place = place ?? a.take("of", "data", "source", "range", "from")
        let at = try a.take("at", "place", "position", "to").map { v -> SheetRect in guard let r = try SheetArea.parse(v).area.single else { throw C9Error("“at” is the cell for its top left corner") }; return r }
        let p = try area(place, a, or: .table)
        let title = try a.text("title", "name"), x = try a.text("x", "labelsfrom", "categories", "category")
        var y: [String] = []
        if let v = a.take("y", "values", "series", "columns") { for k in v as? [Any] ?? [v] { guard let s = (k as? String) ?? int(k).map({ "#\($0)" }) else { throw C9Error("“y” names columns: [\"Revenue\",\"Cost\"]") }; y.append(s) } }
        var size: (Double, Double)?
        if let v = a.take("size") {
            if let l = v as? [Any], l.count == 2, let w = num(l[0]), let h = num(l[1]) { size = (w, h) } else if let s = v as? String, let z = ["small": (360.0, 220.0), "medium": (480.0, 288.0), "large": (680.0, 400.0)][s.lowercased()] { size = z } else { throw C9Error("“size” is [width, height] in points, or small, medium, large") }
        }
        if let w = try a.number("width", in: 100...2000) { size = (w, size?.1 ?? w * 0.6) }
        if let h = try a.number("height", in: 80...2000) { size = (size?.0 ?? h / 0.6, h) }
        if let s = size { guard (100...2000).contains(s.0), (80...2000).contains(s.1) else { throw C9Error("“size” is [width, height] in points, 100 to 2000") } }
        var colors: [SheetColor] = []
        if let v = a.take("colors", "colours", "color", "colour", "accent") { for c in (v as? [Any]).map({ $0.first is NSNumber ? [v] : $0 }) ?? [v] { if let k = try SheetArgs.color(c, "colors") { colors.append(k) } } }
        let legend = try a.bool("legend"), labels = try a.bool("labels", "datalabels", "showvalues") ?? false, xt = try a.text("xtitle", "xaxis"), yt = try a.text("ytitle", "yaxis")
        try a.end("of (range), x, y (column names), title, at (cell), size, colors, legend, labels, xTitle, yTitle, sheet")
        if case .cells(let l) = p.1, l.contains(where: { $0.wholeRows }) { throw C9Error("give the chart its cells, like \"A1:C13\"") }
        return [SheetOp(kind: .chart(SheetChart(type: type, title: title, x: x, y: Array(y.prefix(12)), at: at, size: size, colors: Array(colors.prefix(12)), legend: legend, labels: labels, xTitle: xt, yTitle: yt)), sheet: p.0, area: p.1)]
    }
}

// MARK: - what is on a sheet

struct SheetCell: Equatable {
    enum Kind { case empty, text, number, bool, error }
    var kind: Kind = .empty, text = "", number = 0.0, formula: String?
    static let empty = SheetCell()
    init() {}
    init(_ s: String) { if !s.isEmpty { kind = .text; text = s } }
    init(_ n: Double, _ f: String? = nil) { kind = .number; number = n; formula = f }
    var filled: Bool { kind != .empty }
    var isText: Bool { kind == .text }
}

/// The number format of a column: the same everywhere, or what its middle and its last cell have.
struct SheetColFormat: Equatable { var all: String?, top = "", bottom = ""; init(_ all: String?, _ top: String = "", _ bottom: String = "") { self.all = all; self.top = top; self.bottom = bottom } }

/// The cells of a range as they were read: the first rows, the last few, and how large it is altogether.
struct SheetGrid {
    var sheet = "", row = 1, col = 1, rows = 0, cols = 0
    var head: [[SheetCell]] = [], tail: [[SheetCell]] = []
    var formats: [SheetColFormat] = []

    var width: Int { head.first?.count ?? 0 }
    var isEmpty: Bool { !head.contains { $0.contains { $0.filled } } && !tail.contains { $0.contains { $0.filled } } }
    /// nil: a row that was not read.
    func line(_ r: Int) -> [SheetCell]? { r < 0 || r >= rows ? nil : r < head.count ? head[r] : r >= rows - tail.count ? tail[r - (rows - tail.count)] : nil }
    var known: [Int] { Array(0..<min(head.count, rows)) + (tail.isEmpty ? [] : Array(rows - tail.count..<rows)) }
    func rect(_ r1: Int, _ c1: Int, _ r2: Int, _ c2: Int) -> SheetRect { SheetRect(row + r1, col + c1, row + r2, col + c2) }

    /// For tests and for plans without Excel.
    init() {}
    init(_ l: [[SheetCell]], row: Int = 1, col: Int = 1, formats: [SheetColFormat] = []) {
        let w = l.map(\.count).max() ?? 0
        head = l.map { $0 + Array(repeating: .empty, count: w - $0.count) }; rows = l.count; cols = w; self.row = row; self.col = col
        self.formats = formats.isEmpty ? Array(repeating: SheetColFormat("General"), count: w) : formats
    }
}

// MARK: - the looks

struct SheetLook {
    var accent: SheetColor, band: SheetColor, line: SheetColor, total: SheetColor, bands: Bool
    var dark = false, brackets = false, doubleTotal = false

    private static let all: [String: SheetLook] = [
        "clean": SheetLook(accent: SheetColor(hex: 0x334155), band: SheetColor(hex: 0xF8FAFC), line: SheetColor(hex: 0xE2E8F0), total: SheetColor(hex: 0xF1F5F9), bands: false),
        "blue": SheetLook(accent: SheetColor(hex: 0x1F4E79), band: SheetColor(hex: 0xF3F7FB), line: SheetColor(hex: 0xD6E3F0), total: SheetColor(hex: 0xE3EDF7), bands: true),
        "green": SheetLook(accent: SheetColor(hex: 0x1E6B4F), band: SheetColor(hex: 0xF2F9F5), line: SheetColor(hex: 0xD3E8DD), total: SheetColor(hex: 0xE0F1E8), bands: true),
        "dark": SheetLook(accent: SheetColor(hex: 0x0F172A), band: SheetColor(hex: 0x273244), line: SheetColor(hex: 0x3B475A), total: SheetColor(hex: 0x111A2B), bands: true, dark: true),
        "warm": SheetLook(accent: SheetColor(hex: 0x9A4A2C), band: SheetColor(hex: 0xFCF7F1), line: SheetColor(hex: 0xEFDFD0), total: SheetColor(hex: 0xF7E9DB), bands: true),
        "finance": SheetLook(accent: SheetColor(hex: 0x14213D), band: SheetColor(hex: 0xF7F8FA), line: SheetColor(hex: 0xE3E6EB), total: SheetColor(hex: 0xFFFFFF), bands: false, brackets: true, doubleTotal: true),
    ]
    static let names = ["clean", "blue", "green", "dark", "warm", "finance"]
    static func named(_ s: String) -> SheetLook? { all[s.lowercased().trimmingCharacters(in: .whitespaces)] }
    static func of(_ s: SheetStyle) -> SheetLook {
        var l = named(s.look) ?? all["clean"]!
        if let a = s.accent {
            l.accent = a.forWhiteText
            if !l.dark { l.band = l.accent.mix(.white, 0.96); l.line = l.accent.mix(.white, 0.84); l.total = l.doubleTotal ? .white : l.accent.mix(.white, 0.90) }
        }
        if let b = s.bands { l.bands = b }
        return l
    }
    var body: SheetColor? { dark ? SheetColor(hex: 0x1E293B) : nil }
    var bodyText: SheetColor? { dark ? SheetColor(hex: 0xE8EDF4) : nil }
    var totalText: SheetColor? { dark ? .white : accent.mix(.black, 0.15) }
}

// MARK: - design: the decisions

enum SheetColKind { case empty, text, long, integer, decimal, money, percent, date, dateTime, time, year, code, flag, numberText, mixed
    var isNumber: Bool { switch self { case .integer, .decimal, .money, .percent, .numberText, .mixed: return true; default: return false } }
}
struct SheetCol { var index: Int, kind: SheetColKind, format: String?, width: Double, wrap: Bool, name: String
    var decimals: Int?              // of a column of plain numbers whose format is decided here; nil: it keeps its own
}

/// One table on the sheet, with what belongs to it. Rows and columns are counted from 0 inside the grid.
struct SheetBlock {
    var left = 0, right = 0
    var titles: [Int] = [], headers: [Int] = [], first = 0, last = 0        // first...last: everything below the header
    var totals: [Int] = [], sections: [Int] = [], notes: [Int] = []
    var sums: Int?                  // from this row on it is totals, taxes and the like: not sorted, not charted
    var percentRows: [Int] = []
    var form = false                // "Invoice no | 2026-014", "Date | 1 Mar 2026": names and what belongs to them, no table
    var cols: [SheetCol] = []
    var hasBody: Bool { first <= last }
    /// The rows of data alone.
    var dataLast: Int { sums.map { $0 - 1 } ?? last }
}

enum SheetDesign {
    private static let totalWords = #"^(grand |sub ?-?|net |overall )?total\b|^(sub)?totals?$|^sum( of)?\b|^summe\b|^gesamt|^insgesamt|^zwischensumme|^endsumme|^endbetrag|^saldo\b|^balance( due)?$|^closing balance|^net (profit|income|loss|pay|amount)|^gross (profit|total)|^(average|mean|durchschnitt|mittelwert|median)\b|^ergebnis\b"#
    private static let headWords: Set<String> = ["name", "item", "description", "date", "email", "e-mail", "phone", "address", "city", "country", "status", "type", "category", "notes", "note", "task", "owner", "due", "id", "no", "no.", "number", "product",
        "customer", "client", "company", "department", "role", "title", "first name", "last name", "surname", "region", "price", "amount", "qty", "quantity", "total", "comment", "priority", "start", "end", "location", "supplier", "month", "year", "week", "day",
        "artikel", "beschreibung", "datum", "telefon", "adresse", "ort", "stadt", "land", "typ", "kategorie", "bemerkung", "aufgabe", "nr", "nr.", "nummer", "produkt", "kunde", "firma", "abteilung", "vorname", "nachname", "preis", "betrag", "menge", "summe", "priorität", "beginn", "ende", "monat", "jahr"]

    static func isTotal(_ s: String) -> Bool { SheetText.matches(s.trimmingCharacters(in: CharacterSet(charactersIn: " :*").union(.whitespacesAndNewlines)).lowercased(), totalWords) }
    private static func year(_ c: SheetCell) -> Bool { c.kind == .number && c.number == c.number.rounded() && (1900...2100).contains(c.number) || c.isText && SheetText.matches(c.text, #"^(FY ?|Q[1-4] ?)?(19|20)\d\d$"#) }
    private static func amount(_ c: SheetCell) -> Double? { c.kind == .number ? c.number : c.isText ? SheetText.numeric(c.text) : nil }

    // MARK: finding the tables

    static func blocks(_ g: SheetGrid, header: Int? = nil) -> [SheetBlock] {
        let known = g.known, w = g.width
        guard w > 0, !known.isEmpty else { return [] }
        func filled(_ r: Int) -> [Int] { guard let l = g.line(r) else { return Array(0..<w) }; return (0..<w).filter { l[$0].filled } }

        // 1. Stretches of rows without an empty one between them. Rows that were not read count as filled.
        var runs: [(Int, Int)] = [], from: Int?
        for r in known {
            if filled(r).isEmpty { if let f = from { runs.append((f, r - 1)); from = nil } } else if from == nil { from = r }
        }
        if let f = from { runs.append((f, g.rows - 1)) }

        // 2. Each is a table, or words that belong to one.
        var out: [SheetBlock] = [], loose: [Int] = []
        for (a, z) in runs {
            let rows = known.filter { $0 >= a && $0 <= z }
            if w > 1, rows.allSatisfy({ r in filled(r).count <= 1 && (filled(r).first.map { c in g.line(r)![c].isText } ?? true) }), rows.count <= 6 {
                if let i = out.indices.last, loose.isEmpty, a - out[i].last <= 4, runs.last! == (a, z) || rows.count == 1 && !titleLike(g, rows[0], runs, z) { out[i].notes += rows } else { loose += rows }
                continue
            }
            // Side by side: an empty column with a table on each side.
            var parts: [(Int, Int)] = [], l: Int?
            for c in 0..<w {
                let used = rows.contains { g.line($0).map { $0[c].filled } ?? false }
                if used { if l == nil { l = c } } else if let b = l { parts.append((b, c - 1)); l = nil }
            }
            if let b = l { parts.append((b, w - 1)) }
            if parts.count > 1, !parts.allSatisfy({ p in p.1 > p.0 && rows.contains { r in (p.0...p.1).allSatisfy { c in g.line(r).map { $0[c].isText } ?? false } } }) { parts = [(parts.first!.0, parts.last!.1)] }
            for (i, p) in parts.enumerated() {
                var b = table(g, a, z, p.0, p.1, header: header)
                if i == 0 {
                    // An empty row inside a table does not end it.
                    if parts.count == 1, let k = out.indices.last, loose.isEmpty, b.headers.isEmpty, b.titles.isEmpty, !out[k].headers.isEmpty, a - out[k].last <= 3, p.0 >= out[k].left, p.1 <= out[k].right {
                        let t = out[k]
                        out[k] = table(g, t.headers.first!, z, t.left, t.right, header: t.headers.count); out[k].titles = t.titles
                        continue
                    }
                    b.titles = loose + b.titles; loose = []
                }
                out.append(b)
            }
        }
        if out.isEmpty, !loose.isEmpty { var b = SheetBlock(); b.right = w - 1; b.titles = loose; b.first = 1; b.last = 0; b.cols = []; out = [b] }
        else if !loose.isEmpty { out[out.count - 1].notes += loose }
        return out
    }
    private static func titleLike(_ g: SheetGrid, _ r: Int, _ runs: [(Int, Int)], _ z: Int) -> Bool {
        // The words before the next table are its title when they stand closer to it.
        guard let next = runs.first(where: { $0.0 > z }), let t = g.line(r)?.first(where: { $0.filled })?.text else { return false }
        return next.0 - z <= 2 && t.count < 60 && !t.hasSuffix(".")
    }

    private static let formWords = #"^(invoice|order|quote|quotation|receipt|account|contract|ref|reference|customer|po|tax|vat|tpin|id)?\.? ?(no|nr|number|id|#)?\.?$|^(invoice |due |issue |start |end |order |delivery )?(date|due)$|^(bill|ship|invoice|sold) to$|^(to|from|attn|customer|client|supplier|vendor|project|period|phone|tel|telephone|mobile|e-?mail|website|address|name|full name|first name|last name|company|department|author|version|currency|exchange rate|payment terms|terms|contact|contact person|location|venue|month|year|week|subject|title|position|manager|bank|branch|owner|status)$|^(prepared|approved|checked|created|requested) (by|for|on)$|^(rechnung|kunde|auftrag|angebot)s?-?(nr|nummer)?\.?$|^(rechnungs|liefer|bestell)?datum$|^(projekt|zeitraum|firma|adresse|fällig|fällig am|ansprechpartner|telefon|erstellt von|betreff|währung)$"#
    /// Two columns, most of the first being the names of single facts.
    private static func isForm(_ rows: [[SheetCell]]) -> Bool {
        guard (2...14).contains(rows.count), let w = rows.first?.count, w == 2, rows.allSatisfy({ $0[0].isText && $0[0].text.count <= 32 }) else { return false }
        func bare(_ c: SheetCell) -> String { c.text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " :*").union(.whitespacesAndNewlines)) }
        if rows[0][1].isText, headWords.contains(bare(rows[0][1])) { return false }
        let l = rows.map { bare($0[0]) }
        return Set(l).count == l.count && zip(rows, l).filter { $0[0].text.trimmingCharacters(in: .whitespaces).hasSuffix(":") || !$1.isEmpty && SheetText.matches($1, formWords) }.count * 3 >= rows.count * 2
    }

    /// The table in rows a...z and columns l...m.
    private static func table(_ g: SheetGrid, _ a: Int, _ z: Int, _ l: Int, _ m: Int, header: Int?) -> SheetBlock {
        var b = SheetBlock(); b.left = l; b.right = m
        let rows = g.known.filter { $0 >= a && $0 <= z }, w = m - l + 1
        func cells(_ r: Int) -> [SheetCell] { g.line(r).map { Array($0[l...m]) } ?? [] }
        func filled(_ r: Int) -> [Int] { cells(r).indices.filter { cells(r)[$0].filled } }
        let most = rows.map { filled($0).count }.max() ?? 0

        // Titles above the header: one filled cell, or "Prepared by | Anna" over something much wider.
        var s = 0
        while s < rows.count - 1, w > 1, most > 1 {
            let f = filled(rows[s]), c = cells(rows[s])
            if f.count == 1, c[f[0]].isText || c[f[0]].kind == .number && s > 0, !isTotal(c[f[0]].text) { s += 1; continue }
            if w >= 5, most >= 4, f.count == 2, f[0] == 0, c[0].isText, !rows[(s + 1)...].prefix(1).allSatisfy({ filled($0).count == 2 }), rows[s...].prefix(5).contains(where: { Double(filled($0).count) >= Double(most) * 0.6 }) { s += 1; continue }
            break
        }
        // A section's name on the first row of a table without a header is no title. (Only when something else is one too.)
        b.titles = Array(rows[..<s])
        let rest = Array(rows[s...])

        if header == nil, isForm(rest.map(cells)) {
            b.form = true; b.first = rest.first!; b.last = z; b.cols = columns(g, b, rest)
            return b
        }
        // Which columns hold numbers, judged below the first rows.
        func numeric(_ c: Int, from k: Int) -> Bool {
            var n = 0, t = 0
            for r in rest.dropFirst(k) { let x = cells(r)[c]; if amount(x) != nil || x.kind == .error { n += 1 } else if x.isText, x.text.count > 1 { t += 1 } }
            return n > 0 && n * 10 >= (n + t) * 6
        }
        var heads = 0
        if let h = header { heads = min(h, max(rest.count - 1, 0)) } else if rest.count > 1 {
            let nums = (0..<w).filter { numeric($0, from: 1) }
            func years(_ c: Int, after k: Int) -> Bool { let b = rest.dropFirst(k + 1).map { cells($0)[c] }.filter(\.filled); return !b.isEmpty && b.allSatisfy(year) }
            func isHead(_ k: Int) -> Bool {
                let c = cells(rest[k]), on = nums.filter { c[$0].filled }
                guard !on.isEmpty else { return false }
                return on.allSatisfy { c[$0].isText && (SheetText.numeric(c[$0].text) == nil || year(c[$0])) || year(c[$0]) && !years($0, after: k) }
            }
            if !nums.isEmpty {
                while heads < min(3, rest.count - 1), isHead(heads) { heads += 1 }
                // Names of groups over the real header may leave the number columns free.
                if heads == 0, rest.count > 2, filled(rest[0]).count > 1, cells(rest[0]).allSatisfy({ !$0.filled || $0.isText }), isHead(1) { heads = 2; while heads < min(3, rest.count - 1), isHead(heads) { heads += 1 } }
                // "Total | n/a | n/a" is no header.
                if heads > 0, let t = cells(rest[heads - 1]).first(where: { $0.filled })?.text, heads > 1, isTotal(t) { heads -= 1 }
            } else {
                // Words only. The first row is a header when it says so, or when the rows below follow a pattern that it does not.
                let h = cells(rest[0]), words = h.filter(\.filled).map { $0.text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " :*")) }
                let whole = words.count * 10 >= most * 8 && Set(words).count == words.count && h.allSatisfy { !$0.filled || $0.isText && $0.text.count <= 40 }
                let pattern = (0..<w).contains { c in
                    let below = rest.dropFirst().map { cells($0)[c] }.filter(\.isText).map(\.text)
                    guard !below.isEmpty, h[c].filled else { return false }
                    func all(_ p: String) -> Bool { below.allSatisfy { SheetText.matches($0, p) } && !SheetText.matches(h[c].text, p) }
                    return all("@") || all(#"\d"#) || below.count > 3 && Set(below).count <= 3 && !below.contains(h[c].text)
                }
                if whole, words.contains(where: { headWords.contains($0) }) || pattern { heads = 1 }
            }
        }
        b.headers = Array(rest.prefix(heads))
        let body = Array(rest.dropFirst(heads))
        b.first = body.first ?? z + 1; b.last = body.isEmpty ? z : z
        guard !body.isEmpty else { b.last = b.first - 1; b.cols = columns(g, b, []); return b }

        // Totals: by their words, or because the last row adds up what is above it.
        let nums = (0..<w).filter { c in body.contains { amount(cells($0)[c]) != nil } }
        func sums(_ r: Int) -> Bool {
            let c = cells(r)
            let n = nums.filter { i in c[i].formula.map { f in
                guard let m = SheetText.groups(#"^=\+?(?:SUM|SUBTOTAL|AVERAGE)\((?:\d+,)?\$?([A-Z]{1,3})\$?(\d+):\$?([A-Z]{1,3})\$?(\d+)\)$"#, f.uppercased()), let k = Int(m[4]) else { return false }
                return m[1] == m[3] && SheetRect.column(m[1]) == g.col + l + i && k < g.row + r
            } ?? false }.count
            return n > 0 && n * 2 >= nums.filter { c[$0].filled }.count
        }
        for (i, r) in body.enumerated() {
            let c = cells(r), words = c.prefix(3).filter(\.isText).map(\.text)
            let has = nums.isEmpty || nums.contains { c[$0].filled }
            if has, words.contains(where: isTotal) || sums(r), i > 0 || body.count > 2 && i > 0 { b.totals.append(r) }
            else if filled(r).count == 1, c[0].isText, !nums.isEmpty, nums.contains(where: { $0 > 0 }), r != body.last { b.sections.append(r) }
        }
        if let last = b.totals.last, last >= z - 1 || last == body.last {
            // "Subtotal, VAT, Total" at the end belong together.
            b.sums = b.totals.first { t in t > z - 5 && t > b.first && (t...z).contains(last) } ?? last
            if let s = b.sums, s <= b.first { b.sums = nil }
        }
        let labels = (0..<w).first { !nums.contains($0) }
        if let k = labels { b.percentRows = body.filter { r in
            let c = cells(r), v = nums.compactMap { c[$0].kind == .number ? c[$0].number : nil }
            return c[k].isText && SheetText.matches(c[k].text.lowercased(), #"%|\bpercent|\bmargin\b|\bmarge\b|\bgrowth\b|\brate\b|\bquote\b|anteil"#) && !v.isEmpty && v.allSatisfy { abs($0) <= 1.5 } && v.contains { $0 != $0.rounded() }
        } }
        b.cols = columns(g, b, body)
        return b
    }

    // MARK: what a column holds

    private static func has(_ s: String, _ words: String) -> Bool { SheetText.matches(s, #"(^|[^\p{L}])("# + words + #")($|[^\p{L}])"#) }
    enum FormatClass { case general, number, percent, money, date, dateTime, time, text, other }
    static func classOf(_ f: String) -> FormatClass {
        if f.isEmpty || f.lowercased() == "general" || f.lowercased() == "standard" { return .general }
        if f == "@" { return .text }
        // What stands in quotes or brackets is not part of the pattern.
        let sign = SheetText.matches(f, #"\[\$[^\]\-]+|[$€£¥₹₦]|"[^"]*(€|K|R|CHF|USD|EUR|ZMW|kr)[^"]*""#)
        let bare = f.replacingOccurrences(of: #""[^"]*"|\[[^\]]*\]|\\.|_.|\*."#, with: "", options: .regularExpression).lowercased()
        if bare.contains("%") { return .percent }
        let day = bare.contains("d") || bare.contains("y"), clock = bare.contains("h") || bare.contains("s")
        if day { return clock ? .dateTime : .date }
        if clock { return .time }
        if bare.contains("m") { return .date }
        if sign { return .money }
        if SheetText.matches(bare, #"^[#,0?]+(\.[0#?]+)?$"#) { return .number }
        return .other
    }
    /// How many decimals a column needs so that every number reads the same.
    static func decimals(_ v: [Double]) -> Int {
        var most = 0
        for x in v where x != x.rounded() {
            var d = 1
            while d < 6, abs((x * pow(10, Double(d))).rounded() / pow(10, Double(d)) - x) > 1e-9 * max(1, abs(x)) { d += 1 }
            most = max(most, d)
        }
        if most <= 2 { return most }
        return v.contains { abs($0) >= 1 } ? 2 : min(most, 4)
    }
    private static func zeros(_ d: Int) -> String { d == 0 ? "" : "." + String(repeating: "0", count: d) }

    private static func columns(_ g: SheetGrid, _ b: SheetBlock, _ body: [Int]) -> [SheetCol] {
        alike((b.left...b.right).map { c in
            let head = b.headers.compactMap { g.line($0)?[c] }.filter(\.filled).map { $0.isText ? $0.text : SheetText.plain($0.number) }
            let name = head.joined(separator: " "), h = name.lowercased()
            let rows = body.filter { !b.sections.contains($0) && !b.percentRows.contains($0) }
            let data = rows.filter { r in b.sums.map { r < $0 } ?? true }.compactMap { g.line($0)?[c] }.filter(\.filled)
            let all = rows.compactMap { g.line($0)?[c] }.filter(\.filled)
            let nums = data.filter { $0.kind == .number }.map(\.number), texts = data.filter(\.isText)
            let f = c < g.formats.count ? g.formats[c] : SheetColFormat("General")
            let same = f.all ?? (f.top == f.bottom ? f.top : nil), kinds = [classOf(f.all ?? f.top), classOf(f.all ?? f.bottom)]
            var col = SheetCol(index: c, kind: .empty, format: nil, width: 9, wrap: false, name: name)
            defer { _ = col }

            if data.isEmpty { col.kind = all.contains { $0.kind == .number } ? .integer : .empty }
            else if nums.count * 10 >= data.count * 6 {
                let whole = nums.allSatisfy { $0 == $0.rounded() }, d = decimals(nums)
                let small = nums.allSatisfy { abs($0) <= 1.5 } && !whole
                switch kinds[1] == .general || kinds[1] == .other ? kinds[0] : kinds[1] {
                case .date where !kinds.contains(.number): col.kind = .date; if same == nil || kinds[0] != kinds[1] { col.format = SheetWords.date }
                case .dateTime: col.kind = .dateTime; if same == nil { col.format = SheetWords.dateTime }
                case .time: col.kind = .time
                case .percent:
                    col.kind = .percent
                    col.format = "0" + zeros(min(1, decimals(nums.map { $0 * 100 }))) + "%"
                case .money: col.kind = .money; if same == nil { col.format = classOf(f.top) == .money ? f.top : f.bottom }
                case .text: col.kind = .code
                case .other where same != nil: col.kind = d == 0 ? .integer : .decimal
                default:
                    guard same != nil || kinds.allSatisfy({ $0 == .general || $0 == .number }) else { col.kind = .mixed; break }       // several sorts of numbers: left as they are
                    let money = has(h, "price|cost|costs|amount|total|revenue|sales|income|expense|expenses|budget|salary|salaries|pay|paid|balance|fee|fees|spend|profit|value|turnover|rent|debit|credit|tax|vat|net|gross|preis|betrag|kosten|umsatz|summe|gehalt|einnahmen|ausgaben|gewinn|saldo|netto|brutto|miete|steuer|wert|planned|actual|difference|variance|spent|owed|due amount|plan|ist|soll|allowance|allowances|paye|napsa|nhima|deduction|deductions|bonus|advance|loan|deposit|payment|payments|refund|discount amount")
                    if whole, has(h, "year|jahr|fy") || (nums.count > 1 && !money && nums.allSatisfy { (1990...2060).contains($0) } && !has(h, "qty|quantity|units|count|menge|anzahl|stück")) { col.kind = .year; col.format = kinds[0] == .number ? "0" : nil }
                    else if whole, nums.allSatisfy({ (32_874...73_050).contains($0) }), has(h, "date|datum|due|deadline|day|start|end|from|until|fällig|beginn|ende|born|birthday|geburtstag|joined") { col.kind = .date; col.format = SheetWords.date }
                    else if whole, !money, SheetText.matches(h, #"(^|[^\p{L}])(id|code|sku|plz|zip|postcode|phone|tel|telefon|mobile|handy|iban|konto|kontonummer|account|ref|reference|invoice|rechnung|rechnungsnr|nrc|tpin|serial|barcode|order)($|[^\p{L}])|(^|[^\p{L}])(no|nr|number|nummer)\.?$|#$|^#"#) { col.kind = .code }
                    else if small, nums.contains(where: { $0 > 0 && $0 < 1 }) || nums.contains(where: { $0 < 0 }), h.contains("%") || has(h, "percent|percentage|rate|margin|share|growth|change|discount|vat|tax|prozent|anteil|marge|quote|wachstum|rabatt|mwst|utilisation|utilization|completion|progress|done") {
                        col.kind = .percent; col.format = "0" + zeros(min(1, decimals(nums.map { $0 * 100 }))) + "%"
                    } else {
                        col.kind = money ? .money : d == 0 ? .integer : .decimal
                        let short = nums.allSatisfy { abs($0) < 1000 } && d == 0
                        let want = "#,##0" + zeros(money && d > 0 ? 2 : d)
                        // A plain column of small whole numbers needs nothing.
                        col.format = short && kinds[0] == .general && !money ? nil : want
                        col.decimals = money && d > 0 ? 2 : d
                    }
                }
                if texts.count * 5 > data.count, !b.totals.isEmpty || texts.count > 1, col.kind == .year { col.kind = .mixed; col.format = nil }
            } else if texts.count > 0, texts.filter({ SheetText.numeric($0.text) != nil }).count * 10 >= texts.count * 9 {
                // Zeros in front, or numbers without order: codes. The rest are amounts that somebody pasted as text.
                col.kind = texts.contains { SheetText.matches($0.text.trimmingCharacters(in: .whitespaces), #"^0\d|^\+?\d{9,}$"#) } || has(h, "id|code|phone|tel|telefon|plz|zip|mobile|nr|no|konto|account|handy") ? .code : .numberText
            } else if data.contains(where: { $0.kind == .bool }) && texts.isEmpty { col.kind = .flag }
            else {
                let long = texts.map(\.text.count).max() ?? 0
                col.kind = long > 46 ? .long : .text
            }

            // Width: what the longest entry needs, within limits. Characters of the standard font.
            func shown(_ x: SheetCell) -> Double {
                switch x.kind {
                case .number:
                    if col.kind == .date { return 11 }
                    if col.kind == .dateTime { return 17 }
                    if col.kind == .percent { return 6 }
                    if col.kind == .year || col.kind == .code { return Double(SheetText.plain(x.number).count) }
                    let n = Double(String(format: "%.0f", abs(x.number)).count), d = decimals(nums), dd = col.format.map { $0.components(separatedBy: ".").dropFirst().first.map { $0.prefix { $0 == "0" }.count } ?? 0 } ?? (col.kind == .money ? 2 : d)
                    return n + ((n - 1) / 3).rounded(.down) + (dd > 0 ? Double(dd) + 1 : 0) + (x.number < 0 ? 1 : 0) + (col.kind == .money && classOf(f.all ?? f.top) == .money ? 2 : 0)
                case .text: return Double(x.text.split(whereSeparator: \.isNewline).map(\.count).max() ?? 0)
                default: return 6
                }
            }
            let sizes = (all.map(shown) + (all.isEmpty ? [6] : [])).sorted(), longest = sizes.last ?? 6
            let big = b.totals.isEmpty ? 0 : 1.5            // totals are bold
            let words = name.split(separator: " ").map(\.count).max() ?? 0
            // A long header breaks into two lines instead of making a narrow column wide.
            let need = Double(name.count) <= 14 ? Double(name.count) * 1.12 : max(Double(words) * 1.15, Double(name.count) * 0.62)
            var w = max(longest + big, need) + (col.kind.isNumber || b.form ? 3 : 4)
            if col.kind == .long {
                let usual = sizes[sizes.count * 3 / 4]
                w = min(max(usual + 3, 34), longest > 120 ? 60 : 46); col.wrap = true
            }
            col.width = min(max(w, c == b.left && !col.kind.isNumber ? 14 : col.kind == .empty ? 6 : 9), 60).rounded()
            return col
        })
    }
    /// Columns of money, and months or years side by side, get the same decimals: 8,500 next to 3,510.50 looks careless.
    private static func alike(_ given: [SheetCol]) -> [SheetCol] {
        var cols = given
        func series(_ s: String) -> Bool { SheetText.matches(s.lowercased(), #"^(jan|feb|m[aä]r|apr|ma[iy]|jun|jul|aug|sep|o[ck]t|nov|de[cz])\p{L}*\.?( ?'?\d{2,4})?$|^(q|h|week|wk|kw|day|year|month|fy) ?\d+|^(19|20)\d\d$|^(mon|tue|wed|thu|fri|sat|sun)\p{L}*$"#) }
        let on = cols.indices.filter { cols[$0].decimals != nil && (cols[$0].kind == .money || series(cols[$0].name)) }
        guard on.count > 1, let most = on.compactMap({ cols[$0].decimals }).max(), most > 0 else { return cols }
        for i in on where cols[i].decimals! < most {
            cols[i].width = min(cols[i].width + Double(most - cols[i].decimals! + (cols[i].decimals! == 0 ? 1 : 0)), 60)
            cols[i].decimals = most; cols[i].format = "#,##0" + zeros(most)
        }
        return cols
    }

    // MARK: the plan

    struct Plan { var sets: [SheetSet] = [], freeze: (rows: Int, cols: Int)?, words = "", advice: [String] = [], done = 0 }

    /// What to set where, for the whole range. Values and formulas are never part of it.
    static func plan(_ g: SheetGrid, _ style: SheetStyle) -> Plan {
        var p = Plan(), told: [String] = []
        let look = SheetLook.of(style), list = blocks(g, header: style.header)
        func put(_ r: [SheetRect], _ props: SheetProp...) { for a in SheetArea.addresses(r) { for x in props { p.sets.append(SheetSet(a, x)) } } }
        func rows(_ l: [Int], _ b: SheetBlock) -> [SheetRect] { l.map { g.rect($0, b.left, $0, b.right) } }
        func tall(_ l: [Int]) -> [SheetRect] { l.map { SheetRect(g.row + $0, 1, g.row + $0, SheetRect.maxCol) } }
        var widths: [Int: Double] = [:]

        for (i, b) in list.enumerated() {
            if style.title, !b.titles.isEmpty {
                let first = b.titles[0], more = Array(b.titles.dropFirst()), big = i == 0 && first <= 2
                func cell(_ r: Int) -> SheetRect { let c = g.line(r)?.firstIndex(where: \.filled) ?? 0; return g.rect(r, c, r, c) }
                put([cell(first)], .bold(true), .size(big ? 18 : 14), .color(look.dark ? SheetColor(hex: 0x0F172A) : look.accent), .wrap(false), .valign("vertical alignment center"))
                put(tall([first]), .rowHeight(big ? 32 : 26))
                if !more.isEmpty { put(more.map(cell), .size(11), .color(SheetColor(hex: 0x6B7280)), .wrap(false), .valign("vertical alignment center")); put(tall(more), .rowHeight(20)) }
                told.append("title in row \(g.row + first)")
            }
            if !b.notes.isEmpty { put(rows(b.notes, b), .italic(true), .color(SheetColor(hex: 0x6B7280))) }
            guard !b.cols.isEmpty else { continue }
            p.done += 1
            if b.form {
                // Names in grey, and what belongs to them close by. Its formats stay: each line is something else.
                let names = g.rect(b.first, b.left, b.last, b.left), facts = g.rect(b.first, b.right, b.last, b.right)
                put([names], .color(SheetColor(hex: 0x6B7280)), .align("horizontal align left"), .indent(1)); put([facts], .bold(true), .align("horizontal align left"))
                put([names, facts], .valign("vertical alignment center")); put([SheetRect(g.row + b.first, 1, g.row + b.last, SheetRect.maxCol)], .rowHeight(20))
                for c in b.cols { widths[c.index] = max(widths[c.index] ?? 0, min(c.width + (c.index == b.right ? 2 : 0), 30)) }
                told.append("details in rows \(g.row + b.first) to \(g.row + b.last)")
                continue
            }

            if !b.headers.isEmpty {
                let h = g.rect(b.headers.first!, b.left, b.headers.last!, b.right)
                put([h], .fill(look.accent), .color(.white), .bold(true), .valign("vertical alignment center"), .wrap(true))
                let two = b.cols.contains { Double($0.name.count) * 1.12 + 2 > $0.width && b.headers.count == 1 }
                put(tall(b.headers), .rowHeight(two ? 36 : b.headers.count > 1 ? 22 : 26))
                told.append("header in row \(g.row + b.headers.first!)" + (b.headers.count > 1 ? " to \(g.row + b.headers.last!)" : ""))
            }
            let top = b.headers.last ?? b.first
            if b.hasBody {
                let all = g.rect(b.first, b.left, b.last, b.right), count = b.last - b.first + 1
                put([all], .fill(look.body), .valign("vertical alignment center"))
                if let t = look.bodyText { put([all], .color(t)) }
                // Bands are painted rows. In a long table fine lines do the same and survive sorting.
                let bands = look.bands && count > 3 && count <= 300
                if bands {
                    // Counted anew after each section's name, which stands on plain ground.
                    var n = 0, on: [Int] = []
                    for r in b.first...b.last { if b.sections.contains(r) { n = 0; continue }; if n % 2 == 1, !b.totals.contains(r) { on.append(r) }; n += 1 }
                    put(rows(on, b), .fill(look.band))
                }
                if count > 1 { put([all], .border(edge: "inside horizontal", line: "continuous", weight: "border weight thin", color: look.line)) }
                put([all], .border(edge: "edge bottom", line: "continuous", weight: "border weight thin", color: b.totals.last == b.last ? look.accent : look.line))

                // Columns: those that are treated alike in one go.
                func body(_ c: Int) -> SheetRect { g.rect(b.first, c, b.last, c) }
                func whole(_ c: Int) -> SheetRect { g.rect(b.headers.first ?? b.first, c, b.last, c) }
                let right = b.cols.filter { $0.kind.isNumber }.map(\.index), middle = b.cols.filter { [.date, .dateTime, .time, .year, .flag].contains($0.kind) }.map(\.index)
                let left = b.cols.map(\.index).filter { !right.contains($0) && !middle.contains($0) }
                if !right.isEmpty { put(right.map(whole), .align("horizontal align right"), .indent(1)) }
                if !middle.isEmpty { put(middle.map(whole), .align("horizontal align center")) }
                if !left.isEmpty { put(left.map(whole), .align("horizontal align left"), .indent(1)) }
                var formats: [String: [Int]] = [:]
                for c in b.cols { if var f = c.format { if look.brackets, c.kind != .percent, c.kind != .date, c.kind != .dateTime, c.kind != .year, f.hasPrefix("#,##0") { f = "\(f)_);(\(f));\"–\"_)" }; formats[f, default: []].append(c.index) } }
                for (f, c) in formats.sorted(by: { $0.key < $1.key }) { put(c.map(body), .number(f)) }
                // An average may need decimals that the whole numbers above it do not.
                for r in Set(b.totals).union(b.sums.map { Set($0...b.last) } ?? []).subtracting(b.percentRows).sorted() {
                    guard let l = g.line(r) else { continue }
                    let plain = b.cols.filter { $0.decimals == 0 && l[$0.index].kind == .number }, d = decimals(plain.map { l[$0.index].number })
                    if d > 0 { put(plain.map { g.rect(r, $0.index, r, $0.index) }, .number("#,##0" + zeros(l.contains { $0.isText && SheetText.matches($0.text.lowercased(), "average|mean|median|durchschnitt|mittelwert|schnitt") } ? 1 : min(d, 2)))) }
                }
                if !b.percentRows.isEmpty, !right.isEmpty { put(b.percentRows.flatMap { r in right.map { g.rect(r, $0, r, $0) } }, .number("0.0%")) }
                let wrap = b.cols.filter(\.wrap).map(\.index)
                let tallRows = SheetRect(g.row + b.first, 1, g.row + b.last, SheetRect.maxCol)
                for c in b.cols { widths[c.index] = max(widths[c.index] ?? 0, c.width) }
                // Rows with long texts get the height the text needs, once the columns have their width.
                if wrap.isEmpty { put([tallRows], .rowHeight(20)) } else { put(wrap.map(body), .wrap(true)) }

                if !b.sections.isEmpty { put(rows(b.sections, b), .bold(true)); if let t = look.totalText { put(rows(b.sections, b), .color(t)) } }
                if !b.totals.isEmpty {
                    let t = rows(b.totals, b)
                    put(t, .bold(true), .fill(look.total == .white ? nil : look.total))
                    if let c = look.totalText { put(t, .color(c)) }
                    for r in t { put([r], .border(edge: "edge top", line: "continuous", weight: "border weight thin", color: look.dark ? .white : look.accent)) }
                    if look.doubleTotal, let l = t.last { put([l], .border(edge: "edge bottom", line: "double", weight: "border weight thick", color: look.accent)) }
                    told.append("total\(t.count == 1 ? "" : "s") in row \(b.totals.map { "\(g.row + $0)" }.joined(separator: ", "))")
                }
                for c in b.cols where c.kind == .numberText { p.advice.append("column \(SheetRect.letters(g.col + c.index)) holds numbers written as text, so Excel does not add them up") }
            }
            if list.first(where: { !$0.form })?.first == b.first, style.freeze, !b.headers.isEmpty, g.row + top <= 12, b.last - top >= 8 || b.right - b.left > 8 {
                p.freeze = (g.row + top, b.right - b.left > 8 && g.col + b.left <= 2 && !(b.cols.first?.kind.isNumber ?? true) ? g.col + b.left : 0)
            }
        }
        for (c, w) in widths.sorted(by: { $0.key < $1.key }) { p.sets.append(SheetSet("\(SheetRect.letters(g.col + c)):\(SheetRect.letters(g.col + c))", .colWidth(w))) }
        for b in list where b.hasBody && !b.form && b.cols.contains(where: \.wrap) { p.sets.append(SheetSet(SheetRect(g.row + b.first, 1, g.row + b.last, SheetRect.maxCol).address, .airRows)) }

        if let b = list.filter({ $0.hasBody && !$0.form }).max(by: { $0.last - $0.first < $1.last - $1.first }) {
            func n(_ k: [SheetColKind], _ w: String) -> String? { let c = b.cols.filter { k.contains($0.kind) }.map { SheetRect.letters(g.col + $0.index) }; return c.isEmpty ? nil : "\(w) \(c.joined(separator: ","))" }
            told.append([n([.money], "money"), n([.percent], "percent"), n([.date, .dateTime], "dates"), n([.integer, .decimal, .mixed], "numbers")].compactMap { $0 }.joined(separator: ", "))
        }
        if list.count > 1 { told.append("\(p.done) tables") }
        p.words = told.filter { !$0.isEmpty }.joined(separator: "; ")
        return p
    }

    /// The table that sorting, filtering or a chart means when no range is given: the one with the most rows.
    static func main(_ g: SheetGrid, header: Bool? = nil) -> SheetBlock? {
        blocks(g, header: header.map { $0 ? 1 : 0 }).filter { $0.hasBody && !$0.cols.isEmpty && !$0.form }.max { ($0.last - $0.first) * ($0.right - $0.left + 1) < ($1.last - $1.first) * ($1.right - $1.left + 1) }
    }
    /// A column by its header, its letter, or "#3".
    static func column(_ key: String, _ g: SheetGrid, _ b: SheetBlock) throws -> Int {
        let k = key.trimmingCharacters(in: .whitespaces).lowercased()
        if k.hasPrefix("#"), let n = Int(k.dropFirst()), n >= 1, b.left + n - 1 <= b.right { return b.left + n - 1 }
        func same(_ c: SheetCol) -> [String] { [c.name.lowercased()] + b.headers.compactMap { g.line($0)?[c.index].text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) } }
        if let c = b.cols.first(where: { same($0).contains(k) }) { return c.index }
        if let n = SheetRect.column(k), n - g.col >= b.left, n - g.col <= b.right { return n - g.col }
        let near = b.cols.filter { $0.name.lowercased().hasPrefix(k) || k.count > 2 && $0.name.lowercased().contains(k) }
        if near.count == 1 { return near[0].index }
        let names = b.cols.map { $0.name.isEmpty ? SheetRect.letters(g.col + $0.index) : clean($0.name, 24) }
        throw C9Error("there is no column “\(clean(key, 30))”. The columns are \(clean(names.joined(separator: ", "), 300))")
    }
}

// MARK: - the script

/// What puts one thing back.
enum SheetBack {
    case cells(sheet: String, at: SheetRect, old: [SheetRaw])
    case code(sheet: String, String)        // written here, never by Excel or Claude
    case note(String)
}
/// A cell as the script handed it over: its formula or text, and whether Excel holds it as text (t), number (n), yes/no (b) or error (e).
struct SheetRaw: Equatable { var text: String, type: Character }

/// Collects the lines of a script. Every place, word and text in them was checked or quoted before.
final class SheetScript {
    /// Something the script reports before it changes it; `back` turns that report into what undoes the change.
    struct Slot { let op: Int; let what: String; let back: (_ said: [String], _ sheet: String, _ address: String) -> SheetBack? }
    private(set) var lines: [String] = []
    private(set) var slots: [Slot] = []
    var sets: [Int: Int] = [:]         // operation → how many properties it sets
    func add(_ l: String...) { lines += l }
    func add(contentsOf l: [String]) { lines += l }
    fileprivate func adopt(_ s: [Slot], _ n: Int) { slots = s; values = n }
    func slot(_ op: Int, _ what: String, _ back: @escaping ([String], String, String) -> SheetBack?) -> Int { slots.append(Slot(op: op, what: what, back: back)); return slots.count - 1 }

    fileprivate var values = 0
    /// Rows of cells for `m`, ready for Excel: written out while they are few, as one packed text when they are many.
    func rows(_ m: [[SheetValue]]) {
        let n = m.count * (m.first?.count ?? 0)
        if values + n <= 1500 {
            values += n
            add("set m to {" + m.map { "{" + $0.map(SheetScript.code).joined(separator: ", ") + "}" }.joined(separator: ", ") + "}")
        } else {
            add("set m to my c9rows(" + SheetText.quote(m.map { $0.map(SheetScript.packed).joined(separator: "\u{E001}") }.joined(separator: "\u{E001}")) + ", \(m.first?.count ?? 1))")
        }
    }
    private static func marked(_ s: String) -> String { SheetText.needsMark(s) ? "'" + s : s }
    static func code(_ v: SheetValue) -> String {
        switch v {
        case .empty: return "\"\""
        case .formula(let f): return SheetText.quote(f)
        case .bool(let b): return "\(b)"
        case .number(let d, _): return SheetText.number(d)
        case .text(let s): return SheetText.quote(marked(s))
        case .date(let d, _, _): return "(\(SheetText.number(d)) - (my c9d04))"
        }
    }
    private static func packed(_ v: SheetValue) -> String {
        switch v {
        case .empty: return ""
        case .formula(let f): return "t" + f.replacingOccurrences(of: "\u{E001}", with: "")
        case .bool(let b): return b ? "b1" : "b0"
        case .number(let d, _): return "n" + SheetText.number(d)
        case .text(let s): return "t" + marked(s).replacingOccurrences(of: "\u{E001}", with: "")
        case .date(let d, _, _): return "d" + SheetText.number(d)
        }
    }

    /// `say` lines that must not end the operation when they fail.
    func attempt(_ n: Int, _ what: String, _ l: [String]) {
        add("try"); lines += l; add("on error e number x", "my c9oops(\(n), \(SheetText.quote(what)), x, e)", "end try")
    }
    func quietly(_ l: String...) { add("try"); lines += l; add("end try") }

    /// One property on one place: the old value is reported first, then the new one is set.
    func set(_ n: Int, _ s: SheetSet) {
        sets[n, default: 0] += 1
        let t = s.at.map { "range \(SheetText.quote($0)) of ws" } ?? "range ad of ws", p = s.prop
        func place(_ a: String) -> String { "range \(SheetText.quote(s.at ?? a)) of ws" }
        let what = p.name + (s.at.map { " of \(clean($0, 40))" } ?? "")
        switch p {
        case .border(let edge, let line, let weight, let color):
            let k = slot(n, what) { v, sheet, a in
                guard v.count >= 3, SheetWords.known.contains(v[0]) else { return .note("mixed borders") }
                let b = "get border (\(place(a))) which border \(edge)"
                if v[0] == "line style none" { return .code(sheet: sheet, "set line style of (\(b)) to line style none") }
                var l = "set line style of (\(b)) to \(v[0])"
                if SheetWords.known.contains(v[1]) { l += "\nset weight of (\(b)) to \(v[1])" }
                if let c = SheetScript.rgb(v[2]) { l += "\nset color of (\(b)) to \(c.code)" }
                return .code(sheet: sheet, l)
            }
            // Lines inside do not exist in a single row or column: that is no failure.
            let inside = edge.hasPrefix("inside")
            var l = ["set b to get border (\(t)) which border \(edge)"]
            if let line { l += ["set line style of b to \(line)", "set weight of b to \(line == "double" ? "border weight thick" : weight)"]; if let color { l.append("set color of b to \(color.code)") } } else { l.append("set line style of b to line style none") }
            quietly("set b to get border (\(t)) which border \(edge)", "my c9edge(\(k), (line style of b) as text, (weight of b) as text, color of b)")
            if inside { add("try"); lines += l; add("end try") } else { attempt(n, what, l) }
        case .fitCols, .fitRows, .airRows, .colWidth, .rowHeight:
            var isCol = false; if case .fitCols = p { isCol = true }; if case .colWidth = p { isCol = true }
            let k = slot(n, what) { v, sheet, _ in SheetScript.sizes(v, sheet, isCol) }
            quietly("my c9sizes(\(k), shn, \(s.at.map(SheetText.quote) ?? "ad"), \(isCol))")
            if let c = p.code { attempt(n, what, ["set \(c.prop) of (\(t)) to \(c.value)"]) } else { attempt(n, what, ["autofit (entire \(isCol ? "column" : "row") of (\(t)))"]) }
            if p == .airRows { quietly("my c9air(shn, \(s.at.map(SheetText.quote) ?? "ad"))") }
        case .fill:
            let k = slot(n, what) { v, sheet, a in
                guard let x = v.first else { return nil }
                if x == "each" { return SheetScript.fills(Array(v.dropFirst())).map { .code(sheet: sheet, $0) } ?? .note("mixed fills") }
                if x == "none" { return .code(sheet: sheet, "set color index of interior object of (\(place(a))) to color index none") }
                return SheetScript.rgb(x).map { .code(sheet: sheet, "set color of interior object of (\(place(a))) to \($0.code)") } ?? .note("mixed fills")
            }
            quietly("my c9fill(\(k), shn, \(s.at.map(SheetText.quote) ?? "ad"))")
            let c = p.code!; attempt(n, what, ["set \(c.prop) of (\(t)) to \(c.value)"])
        default:
            guard let c = p.code else { return }
            var prop = c.prop, asWord = false
            switch p { case .underline, .align, .valign: asWord = true; case .color: prop = "color of font object"; default: break }
            let k = slot(n, what) { v, sheet, a in
                guard let val = SheetScript.back(v, word: asWord, isNumber: { if case .number = p { return false }; if case .font = p { return false }; return true }()) else { return .note("mixed \(p.name)") }
                return .code(sheet: sheet, "set \(prop) of (\(place(a))) to \(val)")
            }
            quietly("my c9keep(\(k), \(asWord ? "(\(prop) of (\(t))) as text" : "\(prop) of (\(t))"))")
            attempt(n, what, ["set \(c.prop) of (\(t)) to \(c.value)"])
        }
    }
    /// A window or page property, given as code.
    func setting(_ n: Int, _ what: String, _ obj: String, _ prop: String, _ value: String, word: Bool = false, backObj: String? = nil) {
        sets[n, default: 0] += 1
        let k = slot(n, what) { v, sheet, _ in SheetScript.back(v, word: word, isNumber: false).map { .code(sheet: sheet, "set \(prop) of (\(backObj ?? obj)) to \($0)") } }
        quietly("my c9keep(\(k), \(word ? "(\(prop) of (\(obj))) as text" : "\(prop) of (\(obj))"))")
        attempt(n, what, ["set \(prop) of (\(obj)) to \(value)"])
    }

    /// "B4:B4=255,255,0" and the like, as lines that paint them again: cells of one colour together.
    private static func fills(_ l: [String]) -> String? {
        var by: [String: [SheetRect]] = [:], order: [String] = []
        for x in l {
            let p = x.components(separatedBy: "=")
            guard p.count == 2, let r = SheetRect.parse(p[0]) else { return nil }
            guard let v = p[1] == "none" ? "none" : rgb(p[1])?.code else { return nil }
            if by[v] == nil { order.append(v) }
            by[v, default: []].append(r)
        }
        guard !order.isEmpty else { return nil }
        return order.flatMap { v in SheetArea.addresses(by[v]!).map { v == "none" ? "set color index of interior object of (range \(SheetText.quote($0)) of ws) to color index none" : "set color of interior object of (range \(SheetText.quote($0)) of ws) to \(v)" } }.joined(separator: "\n")
    }
    static func rgb(_ s: String) -> SheetColor? {
        let p = s.components(separatedBy: ","); let n = p.compactMap { SheetAnswer.number($0).flatMap { abs($0) < 1e9 ? Int($0) : nil } }
        if p.count == 1, let x = n.first, x >= 0, x <= 0xFFFFFF { return SheetColor(x & 255, x >> 8 & 255, x >> 16 & 255) }       // some versions answer with one number, blue first
        return p.count == 3 && n.count == 3 && n.allSatisfy { (0...255).contains($0) } ? SheetColor(n[0], n[1], n[2]) : nil
    }
    /// A value Excel reported, as code again. Nothing that is not a number, yes/no, a colour, a known word or a quoted text comes through.
    static func back(_ v: [String], word: Bool, isNumber: Bool) -> String? {
        guard v.count >= 2 else { return nil }
        switch v[0] {
        case "b": return v[1] == "true" ? "true" : v[1] == "false" ? "false" : nil
        case "n": return SheetAnswer.number(v[1]).map(SheetText.number)
        case "l": return rgb(v[1])?.code
        case "t": if word { return SheetWords.known.contains(v[1]) ? v[1] : nil }; return isNumber || v[1].count > 255 ? nil : SheetText.quote(v[1])
        default: return nil
        }
    }
    private static func sizes(_ v: [String], _ sheet: String, _ isCol: Bool) -> SheetBack? {
        guard v.count >= 3, let first = Int(v[1]), first >= 1 else { return .note(isCol ? "mixed column widths" : "mixed row heights") }
        func place(_ a: Int, _ b: Int) -> String { isCol ? SheetRect(1, a, SheetRect.maxRow, b).address : SheetRect(a, 1, b, SheetRect.maxCol).address }
        let prop = isCol ? "column width" : "row height"
        if v[0] == "same", v.count >= 4, let n = Int(v[2]), n >= 1, let x = SheetAnswer.number(v[3]) { return .code(sheet: sheet, "set \(prop) of range \"\(place(first, min(first + n - 1, isCol ? SheetRect.maxCol : SheetRect.maxRow)))\" of ws to \(SheetText.number(x))") }
        if v[0] == "each" {
            var l: [String] = []
            for (i, s) in v[2...].enumerated() { if let x = SheetAnswer.number(s) { l.append("set \(prop) of range \"\(place(first + i, first + i))\" of ws to \(SheetText.number(x))") } }
            return .code(sheet: sheet, l.joined(separator: "\n"))
        }
        return .note(isCol ? "column widths" : "row heights")
    }

    /// The whole text: the helpers, then the lines with everything around them that must happen in any case.
    func text(flagFile: String, book: String, sheet: String, lost: Bool = false, deny: [String] = [], seconds: Int = 40, quiet: Bool = true, areas: [(String, String)] = [], after: Bool = false) -> String {
        SheetScript.helpers(flagFile) + """

        tell application id "com.microsoft.Excel"
        with timeout of 5 seconds
        my c9begin(\(SheetText.quote(book)), \(SheetText.quote(sheet)), \(lost))
        end timeout
        with timeout of \(seconds) seconds
        set wb to workbook (my c9book)
        \(deny.map { "set end of my c9deny to \(SheetText.quote($0))" }.joined(separator: "\n"))
        \(areas.map { "set end of my c9areas to {\(SheetText.quote($0.0)), \(SheetText.quote($0.1))}" }.joined(separator: "\n"))
        \(quiet ? "try\nset screen updating to false\nset display alerts to false\nend try" : "")
        try
        \(lines.joined(separator: "\n"))
        on error e number x
        my c9rec({"x", x, my c9plain(e)})
        end try
        \(after ? "my c9after()" : "")
        \(quiet ? "my c9home()\ntry\nset display alerts to true\nend try\ntry\nset screen updating to true\nend try" : "")
        end timeout
        end tell
        return my c9finish()

        """
    }

    /// Handlers the generated lines call. They stand outside the tell block, so that plain AppleScript work stays plain.
    /// What goes back is one text: records parted by character 30, their fields by 31.
    static func helpers(_ flagFile: String) -> String {
        """
        if application id "com.microsoft.Excel" is not running then error "Excel is not open" number -600
        property c9out : {}
        property c9areas : {}
        property fs : character id 31
        property rs : character id 30
        property c9dec : "."
        property c9book : ""
        property c9cur : ""
        property c9first : ""
        property c9lost : false
        property c9deny : {}
        property c9sel : ""
        property c9selSheet : ""
        property c9d04 : 0
        property c9flag : \(SheetText.quote(flagFile))

        """ + #"""
        on c9join(l, d)
        set AppleScript's text item delimiters to d
        set s to l as text
        set AppleScript's text item delimiters to ""
        return s
        end c9join
        on c9rec(l)
        set end of my c9out to my c9join(l, my fs)
        end c9rec
        on c9finish()
        return my c9join(my c9out, my rs)
        end c9finish
        on c9plain(s)
        if s contains (my fs) or s contains (my rs) then
        set AppleScript's text item delimiters to {my fs, my rs}
        set p to text items of s
        set AppleScript's text item delimiters to " "
        set s to p as text
        set AppleScript's text item delimiters to ""
        end if
        return s
        end c9plain
        on c9str(z)
        if class of z is text then return my c9plain(z)
        return ""
        end c9str

        -- One cell: its sort in one letter, then what it holds.
        on c9enc(c)
        if c is missing value then return "e"
        set k to class of c
        if k is text then return "t" & my c9plain(c)
        if k is real or k is integer then return "n" & (c as text)
        if k is boolean then
        if c then return "b1"
        return "b0"
        end if
        if k is date then return "d" & (year of c) & "-" & ((month of c) as integer) & "-" & (day of c) & "-" & (time of c)
        return "e"
        end c9enc
        -- A list of rows as one text. The list sits in a script object, which keeps long lists fast.
        on c9pack(v)
        script o
        property l : {}
        property z : {}
        end script
        if class of v is not list then set v to {{v}}
        set o's l to v
        set o's z to {}
        repeat with i from 1 to count of o's l
        set w to item i of o's l
        if class of w is not list then set w to {w}
        repeat with j from 1 to count of w
        set end of o's z to my c9enc(item j of w)
        end repeat
        end repeat
        return my c9join(o's z, my fs)
        end c9pack
        on c9kinds(v)
        script o
        property l : {}
        property z : {}
        end script
        if class of v is not list then set v to {{v}}
        set o's l to v
        set o's z to {}
        repeat with i from 1 to count of o's l
        set w to item i of o's l
        if class of w is not list then set w to {w}
        repeat with j from 1 to count of w
        set c to item j of w
        set k to class of c
        if k is text then
        if c starts with "=" then
        set end of o's z to "q"
        else
        set end of o's z to "t"
        end if
        else if k is real or k is integer then
        set end of o's z to "n"
        else if k is boolean then
        set end of o's z to "b"
        else
        set end of o's z to "e"
        end if
        end repeat
        end repeat
        return my c9join(o's z, "")
        end c9kinds

        on c9col(n)
        set s to ""
        repeat while n > 0
        set s to (character id (65 + ((n - 1) mod 26))) & s
        set n to (n - 1) div 26
        end repeat
        return s
        end c9col
        on c9adr(a, b, c, d)
        return (my c9col(b)) & a & ":" & (my c9col(d)) & c
        end c9adr
        on c9parts(a)
        set AppleScript's text item delimiters to ","
        set p to text items of a
        set AppleScript's text item delimiters to ""
        return p
        end c9parts

        on c9begin(bk, shq, gone)
        set my c9dec to character 2 of (1.5 as text)
        set my c9lost to gone
        set ro to "false"
        tell application id "com.microsoft.Excel"
        if (count of workbooks) is 0 then error "no workbook is open" number 9001
        set act to name of active workbook
        if bk is "" then
        set my c9book to act
        else
        set l to name of every workbook
        if l does not contain bk then error "the workbook is not open any more" number 9002
        set my c9book to bk
        end if
        set q to name of active sheet of workbook (my c9book)
        set my c9first to q
        set my c9cur to q
        if shq is not "" then set my c9cur to shq
        if act is my c9book then
        try
        set z to get address (selection) row absolute false column absolute false
        set my c9sel to z
        set my c9selSheet to q
        end try
        end if
        try
        if date 1904 of workbook (my c9book) then set my c9d04 to 1462
        end try
        try
        if read only of workbook (my c9book) then set ro to "true"
        end try
        end tell
        my c9rec({"h", my c9dec, my c9plain(my c9book), my c9plain(q), ro, my c9sel})
        end c9begin

        -- Before each operation: a file that has appeared means stop, and what is done so far is still reported.
        on c9go(n)
        set gone to false
        try
        set f to (POSIX file (my c9flag)) as alias
        set gone to true
        end try
        if gone then
        my c9rec({"r", n, "skip"})
        return false
        end if
        log "C9 start " & n
        return true
        end c9go
        on c9ok(n)
        my c9rec({"r", n, "ok"})
        log "C9 ok " & n
        end c9ok
        on c9lock(shn)
        try
        tell application id "com.microsoft.Excel"
        if protect contents of sheet shn of workbook (my c9book) then return "true"
        end tell
        end try
        return "false"
        end c9lock
        on c9bad(n, x, e, shn)
        my c9rec({"r", n, "bad", x, my c9plain(e), my c9lock(shn)})
        log "C9 bad " & n
        end c9bad
        on c9oops(n, w, x, e)
        my c9rec({"p", n, w, x, my c9plain(e)})
        end c9oops

        on c9names()
        tell application id "com.microsoft.Excel"
        return name of every sheet of workbook (my c9book)
        end tell
        end c9names
        on c9pick(q)
        if q is "" then
        if my c9lost then error "left out, because the sheet it was meant for is not there" number 9103
        return my c9cur
        end if
        if my c9deny contains q then error "left out, because the sheet “" & q & "” was there before and could not be made anew" number 9103
        set l to my c9names()
        if l does not contain q then error "there is no sheet “" & q & "”. There are: " & my c9join(l, ", ") number 9102
        return q
        end c9pick
        on c9new(l)
        repeat with q in my c9names()
        if l does not contain (q as text) then return q as text
        end repeat
        error "Excel did not add the sheet" number 9106
        end c9new
        on c9front(shn)
        tell application id "com.microsoft.Excel"
        if name of active workbook is not my c9book then activate object workbook (my c9book)
        if name of active sheet is not shn then activate object sheet shn of workbook (my c9book)
        if name of active workbook is not my c9book then error "the workbook could not be brought to the front" number 9107
        end tell
        end c9front
        on c9home()
        try
        my c9front(my c9cur)
        end try
        end c9home
        on c9where(shn)
        if my c9sel is "" then error "no cells are selected" number 9104
        if shn is not my c9selSheet then error "the selection is on the sheet “" & my c9selSheet & "”" number 9104
        return my c9sel
        end c9where
        on c9used(shn)
        tell application id "com.microsoft.Excel"
        set u to used range of sheet shn of workbook (my c9book)
        return get address u row absolute false column absolute false
        end tell
        end c9used
        on c9last(shn)
        tell application id "com.microsoft.Excel"
        set u to used range of sheet shn of workbook (my c9book)
        set a to first row index of u
        set b to count of rows of u
        return (a + b - 1)
        end tell
        end c9last

        -- The part of a place that is in use: whole rows or columns would be millions of cells. "" when there is none.
        on c9trim(shn, q)
        tell application id "com.microsoft.Excel"
        set ws to sheet shn of workbook (my c9book)
        set r to range q of ws
        if (count of rows of r) > 100000 or (count of columns of r) > 10000 then
        set u to missing value
        try
        set u to intersect range1 r range2 (used range of ws)
        end try
        if u is missing value then return ""
        set r to u
        end if
        return get address r row absolute false column absolute false
        end tell
        end c9trim
        -- The last row that holds anything. Empty rows that only have a format count as used in Excel, but a table ends before them.
        on c9end(shn, q, a, b)
        tell application id "com.microsoft.Excel"
        try
        set c to find (range q of sheet shn of workbook (my c9book)) what "*" look in formulas look at part search order by rows search direction search previous
        set z to first row index of c
        if z ≥ a and z ≤ b then return z
        end try
        end tell
        return b
        end c9end

        -- Formulas as Excel keeps them today; older versions know only the other property.
        on c9f(r)
        tell application id "com.microsoft.Excel"
        try
        return formula2 of r
        on error
        return formula of r
        end try
        end tell
        end c9f
        -- What an undo needs: the formulas of a place, area by area.
        on c9snap(n, shn, ad, lim)
        repeat with p in my c9parts(ad)
        set q to my c9trim(shn, p as text)
        if q is not "" then
        tell application id "com.microsoft.Excel"
        set ws to sheet shn of workbook (my c9book)
        set r to range q of ws
        set nr to count of rows of r
        set nc to count of columns of r
        if (nr * nc) > lim then
        my c9rec({"u", n, "big", shn, q, nr, nc})
        else
        set r0 to first row index of r
        set c0 to first column index of r
        set f to my c9f(r)
        set v to missing value
        try
        set v to value2 of r
        on error
        set v to value of r
        end try
        my c9rec({"u", n, "cells", shn, q, r0, c0, nr, nc, my c9kinds(v), my c9pack(f)})
        set end of my c9areas to {shn, q}
        end if
        end tell
        end if
        end repeat
        end c9snap
        on c9after()
        repeat with p in my c9areas
        try
        set shn to item 1 of p
        set q to my c9trim(shn, item 2 of p)
        if q is not "" then
        tell application id "com.microsoft.Excel"
        set r to range q of sheet shn of workbook (my c9book)
        set k to (count of rows of r) * (count of columns of r)
        end tell
        if k ≤ 200000 then my c9rec({"z", shn, q, my c9pack(my c9f(r))})
        end if
        end try
        end repeat
        end c9after

        on c9keep(k, v)
        if v is missing value then
        my c9rec({"k", k, "m"})
        return
        end if
        set c to class of v
        if c is boolean then
        if v then
        my c9rec({"k", k, "b", "true"})
        else
        my c9rec({"k", k, "b", "false"})
        end if
        else if c is real or c is integer then
        my c9rec({"k", k, "n", v})
        else if c is list then
        my c9rec({"k", k, "l", my c9join(v, ",")})
        else if c is text then
        my c9rec({"k", k, "t", my c9plain(v)})
        else
        my c9rec({"k", k, "m"})
        end if
        end c9keep
        on c9edge(k, a, b, c)
        set d to ""
        if class of c is list then set d to my c9join(c, ",")
        my c9rec({"k", k, a, b, d})
        end c9edge
        on c9one(shn, q)
        tell application id "com.microsoft.Excel"
        set i to interior object of range q of sheet shn of workbook (my c9book)
        set z to color index of i
        if z is color index none or z is -4142 then return "none"
        if z is missing value then return "mixed"
        set c to color of i
        end tell
        return my c9join(c, ",")
        end c9one
        -- Cells that somebody marked by hand are remembered one by one, so that undoing brings them back.
        on c9fill(k, shn, ad)
        set s to my c9one(shn, ad)
        if s is not "mixed" then
        my c9rec({"k", k, s})
        return
        end if
        set l to {"k", k, "each"}
        set f to 0
        repeat with p in my c9parts(ad)
        tell application id "com.microsoft.Excel"
        set r to range (p as text) of sheet shn of workbook (my c9book)
        set a to first row index of r
        set b to first column index of r
        set n to count of rows of r
        set m to count of columns of r
        end tell
        set f to f + n * m
        if f > 800 then
        my c9rec({"k", k, "mixed"})
        return
        end if
        repeat with i from a to a + n - 1
        set q to my c9adr(i, b, i, b + m - 1)
        set s to my c9one(shn, q)
        if s is "mixed" and m > 1 then
        repeat with j from b to b + m - 1
        set q to my c9adr(i, j, i, j)
        set end of l to q & "=" & (my c9one(shn, q))
        end repeat
        else
        set end of l to q & "=" & s
        end if
        end repeat
        end repeat
        my c9rec(l)
        end c9fill
        on c9sizes(k, shn, ad, isCol)
        tell application id "com.microsoft.Excel"
        set r to range ad of sheet shn of workbook (my c9book)
        if isCol then
        set a to first column index of r
        set n to count of columns of r
        set z to column width of r
        else
        set a to first row index of r
        set n to count of rows of r
        set z to row height of r
        end if
        end tell
        if class of z is real or class of z is integer then
        my c9rec({"k", k, "same", a, n, z})
        return
        end if
        if n > 60 then
        my c9rec({"k", k, "mixed"})
        return
        end if
        set l to {}
        repeat with i from a to a + n - 1
        tell application id "com.microsoft.Excel"
        set ws to sheet shn of workbook (my c9book)
        if isCol then
        set end of l to column width of range (my c9adr(1, i, 1, i)) of ws
        else
        set end of l to row height of range (my c9adr(i, 1, i, 1)) of ws
        end if
        end tell
        end repeat
        my c9rec({"k", k, "each", a, my c9join(l, my fs)})
        end c9sizes

        -- A little air for rows that Excel has made just tall enough; in a long table the time is better spent otherwise.
        on c9air(shn, ad)
        tell application id "com.microsoft.Excel"
        set ws to sheet shn of workbook (my c9book)
        set r to range ad of ws
        set a to first row index of r
        set n to count of rows of r
        if n > 150 then return
        repeat with i from a to a + n - 1
        set w to range ("" & i & ":" & i) of ws
        set h to (row height of w) + 5
        if h < 20 then set h to 20
        if h < 409 then set row height of w to h
        end repeat
        end tell
        end c9air

        -- The number format of a column between two rows; when it is not one, those of a cell in the middle and of the last.
        on c9fmt(shn, c, a, b)
        tell application id "com.microsoft.Excel"
        set ws to sheet shn of workbook (my c9book)
        set z to ""
        try
        set z to number format of range (my c9adr(a, c, b, c)) of ws
        end try
        end tell
        set u to my c9str(z)
        if u is not "" then return {u, "", ""}
        set m to (a + b) div 2
        tell application id "com.microsoft.Excel"
        set x to number format of range (my c9adr(m, c, m, c)) of ws
        set y to number format of range (my c9adr(b, c, b, c)) of ws
        end tell
        return {"", my c9str(x), my c9str(y)}
        end c9fmt
        on c9maybeDate(v, j)
        if class of v is not list then return false
        repeat with w in v
        if class of w is list then
        set x to item j of w
        if class of x is real or class of x is integer then
        if x > 20000 and x < 80000 then return true
        end if
        end if
        end repeat
        return false
        end c9maybeDate
        -- Reads a place: at most hm rows from the top, tm from the end, km columns. fm: 0 no formats, 1 all, 2 where dates may be.
        on c9grab(n, k, shn, ad, hm, tm, km, fm)
        set ad to my c9trim(shn, ad)
        if ad is "" then error "there is nothing in those cells" number 9108
        tell application id "com.microsoft.Excel"
        set ws to sheet shn of workbook (my c9book)
        set r to range ad of ws
        set nr to count of rows of r
        set nc to count of columns of r
        set r0 to first row index of r
        set c0 to first column index of r
        end tell
        if nr > (hm + tm) then set nr to (my c9end(shn, ad, r0, r0 + nr - 1)) - r0 + 1
        tell application id "com.microsoft.Excel"
        set kk to nc
        if kk > km then set kk to km
        set h to nr
        if h > hm then set h to hm
        set t to nr - h
        if t > tm then set t to tm
        set a to range (my c9adr(r0, c0, r0 + h - 1, c0 + kk - 1)) of ws
        try
        set v to value2 of a
        on error
        set v to value of a
        end try
        set f to my c9f(a)
        set v2 to {}
        set f2 to {}
        if t > 0 then
        set a to range (my c9adr(r0 + nr - t, c0, r0 + nr - 1, c0 + kk - 1)) of ws
        try
        set v2 to value2 of a
        on error
        set v2 to value of a
        end try
        set f2 to my c9f(a)
        end if
        end tell
        set fl to {}
        repeat with j from 1 to kk
        set q to {"", "", ""}
        if fm is 1 or (fm is 2 and my c9maybeDate(v, j)) then
        set b to r0
        if nr > 1 then set b to r0 + 1
        try
        set q to my c9fmt(shn, c0 + j - 1, b, r0 + nr - 1)
        end try
        end if
        set fl to fl & q
        end repeat
        set l to {"g", n, k, my c9plain(shn), r0, c0, nr, nc, h, t, kk, my c9join(fl, my fs), my c9pack(v), my c9pack(f)}
        if t > 0 then set l to l & {my c9pack(v2), my c9pack(f2)}
        my c9rec(l)
        end c9grab

        -- Many cells come as one text: AppleScript cannot hold more than some thousand single values in a script.
        on c9rows(s, k)
        script o
        property z : {}
        end script
        set AppleScript's text item delimiters to character id 57345
        set o's z to text items of s
        set AppleScript's text item delimiters to ""
        set l to {}
        set w to {}
        repeat with i from 1 to count of o's z
        set x to item i of o's z
        set v to ""
        if (count of x) > 0 then
        set a to character 1 of x
        if (count of x) > 1 then set v to text 2 thru -1 of x
        if a is "n" then
        set v to (my c9num(v)) as number
        else if a is "d" then
        set v to ((my c9num(v)) as number) - (my c9d04)
        else if a is "b" then
        set v to (v is "1")
        end if
        end if
        set end of w to v
        if (count of w) is k then
        set end of l to w
        set w to {}
        end if
        end repeat
        return l
        end c9rows
        -- When Excel refuses a whole block of cells, they go in one by one.
        on c9slow(shn, r0, c0, m, isF)
        repeat with i from 1 to count of m
        set w to item i of m
        repeat with j from 1 to count of w
        set x to item j of w
        set q to my c9adr(r0 + i - 1, c0 + j - 1, r0 + i - 1, c0 + j - 1)
        tell application id "com.microsoft.Excel"
        set c to range q of sheet shn of workbook (my c9book)
        if isF then
        try
        set formula2 of c to x
        on error
        set formula of c to x
        end try
        else
        set value of c to x
        end if
        end tell
        end repeat
        end repeat
        end c9slow
        -- After formulas: which of them show an error.
        on c9errs(n, shn, ad)
        tell application id "com.microsoft.Excel"
        set r to range ad of sheet shn of workbook (my c9book)
        if ((count of rows of r) * (count of columns of r)) > 3000 then return
        try
        set v to value2 of r
        on error
        set v to value of r
        end try
        end tell
        my c9rec({"e", n, my c9pack(v)})
        end c9errs
        on c9filled(shn, ad)
        tell application id "com.microsoft.Excel" to set v to formula of range ad of sheet shn of workbook (my c9book)
        if class of v is not list then set v to {{v}}
        set n to 0
        repeat with w in v
        if class of w is not list then set w to {w}
        repeat with c in w
        if (c as text) is not "" then set n to n + 1
        end repeat
        end repeat
        return n
        end c9filled
        on c9num(s)
        if my c9dec is "." then return s
        set AppleScript's text item delimiters to "."
        set p to text items of s
        set AppleScript's text item delimiters to my c9dec
        set s to p as text
        set AppleScript's text item delimiters to ""
        return s
        end c9num

        """#
    }
}

// MARK: - operations as script lines

enum SheetWriter {
    static let keepCells = 10_000

    private static func target(_ o: SheetOp) -> [String] {
        switch o.area {
        case .cells(let l)?: return ["set ad to \(SheetText.quote(l.map(\.address).joined(separator: ",")))"]
        case .open(let a, let r, let b)?: return ["set ad to \"\(SheetRect.letters(a))\(r):\(SheetRect.letters(b))\" & (my c9last(shn))"]
        case .selection?: return ["set ad to my c9where(shn)"]
        case .used?, .table?: return ["set ad to my c9used(shn)"]
        case nil: return ["set ad to \"\""]
        }
    }

    /// "table" for an operation that only needs a place: the cells of the largest table, with header and totals.
    static func settled(_ o: SheetOp, _ grid: SheetGrid?) throws -> SheetOp {
        guard o.area == .table else { return o }
        switch o.kind { case .design, .sort, .filter, .table, .chart: return o; default: break }
        guard let g = grid, let b = SheetDesign.main(g) else { throw C9Error("no table was found: name its range, like \"A1:D9\"") }
        var p = o; p.area = .cells([g.rect(b.headers.first ?? b.first, b.left, b.last, b.right)]); return p
    }

    /// One operation with everything around it: it starts, it fails or works by itself, and says so.
    static func write(_ raw: SheetOp, _ n: Int, _ grid: SheetGrid?, into s: SheetScript) throws -> (words: String, advice: [String]) {
        var words = "", advice: [String] = []
        let o = try settled(raw, grid)
        let sheet = grid?.sheet ?? o.sheet ?? ""
        s.add("set shn to \"\"", "if my c9go(\(n)) then", "try")
        if case .deleteSheet = o.kind {} else if case .renameSheet = o.kind {} else if case .copySheet = o.kind {} else if case .moveSheet = o.kind {} else if case .addSheet = o.kind {} else {
            s.add("set shn to my c9pick(\(SheetText.quote(sheet)))", "set ws to sheet shn of wb")
            var p = o; if o.looksFirst { p.area = nil }
            target(p).forEach { s.add($0) }
            if case .goto = o.kind, sheet.isEmpty, let name = o.also { let q = SheetText.quote(name); s.add("if (my c9names()) contains \(q) then", "set shn to \(q)", "set ws to sheet shn of wb", "set ad to \"\"", "end if") }
            s.add("my c9rec({\"a\", \(n), shn, ad, my c9lock(shn)})")
        }
        (words, advice) = try body(o, n, grid, s)
        s.add("my c9ok(\(n))", "on error e number x", "my c9bad(\(n), x, e, shn)")
        if o.movesOn { s.add("set my c9lost to true") }
        if let name = o.adds { s.add("set end of my c9deny to \(SheetText.quote(name))") }
        s.add("end try", "end if")
        return (words, advice)
    }

    private static func body(_ o: SheetOp, _ n: Int, _ grid: SheetGrid?, _ s: SheetScript) throws -> (String, [String]) {
        func snap(_ ad: String = "ad") { s.add("my c9snap(\(n), shn, \(ad), \(keepCells))") }
        func look() throws -> (SheetGrid, SheetBlock) {
            guard let g = grid, let b = SheetDesign.main(g, header: { if case .sort(_, let h) = o.kind { return h }; return nil }()) else { throw C9Error("there is no table there: at least two rows of cells are needed") }
            return (g, b)
        }
        let q = SheetText.quote
        switch o.kind {
        case .write(let m):
            let rows = m.count, cols = m[0].count
            if case .selection? = o.area {
                // Where that is only shows inside Excel: the first selected cell, and the size of the rows from there.
                s.add("set r to range (item 1 of my c9parts(ad)) of ws", "set r0 to first row index of r", "set c0 to first column index of r")
            } else if let r = o.area?.single { s.add("set r0 to \(r.r1)", "set c0 to \(r.c1)") } else { throw C9Error("name the first cell") }
            s.add("set ad to my c9adr(r0, c0, r0 + \(rows - 1), c0 + \(cols - 1))", "my c9rec({\"a\", \(n), shn, ad})")
            snap()
            func place(_ r1: Int, _ c1: Int, _ r2: Int, _ c2: Int) -> String {
                if let r = o.area?.single { return q(SheetRect(r.r1 + r1, r.c1 + c1, r.r1 + r2, r.c1 + c2).address) }
                return "(my c9adr(r0 + \(r1), c0 + \(c1), r0 + \(r2), c0 + \(c2)))"
            }
            var formats: [String: [(Int, Int, Int)]] = [:], formulas: [(Int, Int, [String])] = []        // column, first row, …
            for c in 0..<cols {
                var run: (Int, [String])?, fmt: (String, Int)?
                for r in 0...rows {
                    let v = r < rows ? m[r][c] : .empty
                    if case .formula(let f) = v { if run == nil { run = (r, []) }; run!.1.append(f) } else if let k = run { formulas.append((c, k.0, k.1)); run = nil }
                    var f: String?
                    switch v { case .number(_, let x): f = x; case .date(_, let t, let x): f = x ?? (t ? SheetWords.dateTime : SheetWords.date); default: break }
                    if let k = fmt, k.0 != f { formats[k.0, default: []].append((c, k.1, r - 1)); fmt = nil }
                    if let f, fmt == nil { fmt = (f, r) }
                }
            }
            // Dates get their look first, so that Excel never shows a bare number.
            for (f, l) in formats.sorted(by: { $0.key < $1.key }) { for (c, a, b) in l { if let r = o.area?.single { s.set(n, SheetSet(SheetRect(r.r1 + a, r.c1 + c, r.r1 + b, r.c1 + c).address, .number(f))) } else { s.attempt(n, "number format", ["set number format of range \(place(a, c, b, c)) of ws to \(q(f))"]) } } }
            s.sets[n] = nil         // the cells count, not their look
            let step = max(1, 400 / cols)
            for a in stride(from: 0, to: rows, by: step) {
                let part = m[a..<min(a + step, rows)]
                s.rows(part.map { $0.map { if case .formula = $0 { return .empty }; return $0 } })
                s.add("try", "set value of range \(place(a, 0, a + part.count - 1, cols - 1)) of ws to m", "on error", "my c9slow(shn, r0 + \(a), c0, m, false)", "end try")
            }
            for (c, a, l) in formulas {
                for k in stride(from: 0, to: l.count, by: 200) {
                    let part = Array(l[k..<min(k + 200, l.count)])
                    s.rows(part.map { [.formula($0)] })
                    s.add("try", "set formula2 of range \(place(a + k, c, a + k + part.count - 1, c)) of ws to m", "on error", "my c9slow(shn, r0 + \(a + k), c0 + \(c), m, true)", "end try")
                }
            }
            if !formulas.isEmpty { s.add("my c9errs(\(n), shn, ad)") }
            return ("wrote \(rows) x \(cols) cells", [])
        case .formula(let f):
            snap()
            s.add("try", "set formula2 of range ad of ws to \(q(f))", "on error", "set formula of range ad of ws to \(q(f))", "end try", "my c9errs(\(n), shn, ad)")
            return ("filled in", [])
        case .clear(let w):
            if w != .formats { snap() }
            for p in areas(o) { s.add(w == .contents ? "clear contents (range \(p) of ws)" : w == .formats ? "clear range formats (range \(p) of ws)" : "clear range (range \(p) of ws)") }
            if w != .contents { note(s, n, "the formats that were cleared") }
            return ("cleared", [])
        case .insert(let k), .delete(let k):
            guard let r = o.area?.single else { throw C9Error("one stretch at a time") }
            let insert: Bool; if case .insert = o.kind { insert = true } else { insert = false }
            let down = k == .rows || k == .down || k == .up, there = "range \(q(r.address)) of ws"
            // What stood in the rest of the sheet pointed here too: after a deletion the whole sheet's formulas are put back.
            if !insert { snap("(my c9used(shn))") }
            let add = "insert into range (\(there)) shift \(down ? "shift down" : "shift to right")", take = "delete range (\(there)) shift \(down ? "shift up" : "shift to left")"
            let slot = s.slot(n, insert ? "insert" : "delete") { _, sh, _ in .code(sheet: sh, insert ? take : add) }
            s.add(insert ? add : take, "my c9rec({\"k\", \(slot)})")
            if insert { s.add("set end of my c9areas to {shn, \(q(r.address))}") } else { note(s, n, "the formats of what was deleted, and formulas on other sheets that pointed there") }
            return (insert ? "inserted" : "deleted", [])
        case .sort(let keys, _):
            let (g, b) = try look()
            guard b.dataLast > b.first else { throw C9Error("there is only one row to sort") }
            let r = g.rect(b.first, b.left, b.dataLast, b.right), cols = try keys.map { (try SheetDesign.column($0.0, g, b), $0.1) }
            s.add("set ad to \(q(r.address))", "my c9rec({\"a\", \(n), shn, ad})"); snap()
            // Excel takes three keys at a time and keeps the order of equals, so more of them go in from the back.
            for part in stride(from: 0, to: cols.count, by: 3).reversed().map({ Array(cols[$0..<min($0 + 3, cols.count)]) }) {
                s.add("sort (range ad of ws)" + part.enumerated().map { i, k in " key\(i + 1) (range \(q(g.rect(b.first, k.0, b.first, k.0).address)) of ws) order\(i + 1) \(k.1 ? "sort descending" : "sort ascending")" }.joined() + " header header no match case false orientation sort columns")
            }
            note(s, n, "row colours and other formats that moved with the rows")
            let kept = b.sums.map { "; the total\(b.last > $0 ? "s" : "") in row \(g.row + $0)\(b.last > $0 ? " and below" : "") stayed in place" } ?? ""
            return ("sorted \(r.address) by " + zip(keys, cols).map { k, c in clean(b.cols.first { $0.index == c.0 }.map { $0.name.isEmpty ? SheetRect.letters(g.col + c.0) : $0.name } ?? k.0, 24) + (k.1 ? " (largest first)" : "") }.joined(separator: ", ") + kept, [])
        case .filter(let col, let c, let many):
            let (g, b) = try look()
            guard !b.headers.isEmpty else { throw C9Error("a filter needs a header row above the data") }
            let r = g.rect(b.headers.last!, b.left, b.dataLast, b.right)
            let field = try col.map { try SheetDesign.column($0, g, b) - b.left + 1 }
            var l = "autofilter range (range \(q(r.address)) of ws)"
            if let field { l += " field \(field)" }
            if many { l += " criteria1 {\(c.map(q).joined(separator: ", "))} operator filter by value" } else if c.count == 2 { l += " criteria1 \(q(c[0])) operator autofilter and criteria2 \(q(c[1]))" } else if c.count == 1 { l += " criteria1 \(q(c[0]))" }
            let slot = s.slot(n, "filter") { v, sh, _ in v.first == "false" ? .code(sheet: sh, "set autofilter mode of ws to false") : .note("the filter as it was before") }
            s.quietly("set z to autofilter mode of ws", "if z then", "my c9rec({\"k\", \(slot), \"true\"})", "else", "my c9rec({\"k\", \(slot), \"false\"})", "end if")
            if field == nil { s.add("if autofilter mode of ws then set autofilter mode of ws to false") }
            s.add(l)
            return (field == nil ? "filter buttons on \(r.address)" : "showing only the rows where \(clean(col ?? "", 24)) fits", [])
        case .unfilter:
            s.quietly("if filter mode of ws then show all data ws"); s.quietly("set autofilter mode of ws to false")
            note(s, n, "the filter")
            return ("all rows shown", [])
        case .replace(let what, let with, let whole, let m, let wild):
            snap()
            let find = wild ? what : what.replacingOccurrences(of: "~", with: "~~").replacingOccurrences(of: "*", with: "~*").replacingOccurrences(of: "?", with: "~?")
            s.add("replace (range ad of ws) what \(q(find)) replacement \(q(with)) look at \(whole ? "whole" : "part") search order by rows match case \(m)")
            return ("replaced", [])
        case .autofill(let from, let type):
            guard let to = o.area?.single else { throw C9Error("give the whole stretch to fill") }
            snap()
            let f = from ?? (to.cols == 1 ? SheetRect(to.r1, to.c1, to.r1, to.c1) : to.rows == 1 ? SheetRect(to.r1, to.c1, to.r1, to.c1) : SheetRect(to.r1, to.c1, to.r1, to.c2))
            s.add("autofill (range \(q(f.address)) of ws) destination (range \(q(to.address)) of ws) type \(type)")
            return ("filled", [])
        case .format(let props, let merge, let across, let force):
            // A list of places longer than Excel takes goes in parts.
            let at: [String?]
            if case .cells(let l)? = o.area, l.count > 1 { at = SheetArea.addresses(l) } else { at = [nil] }
            for a in at { for p in props { s.set(n, SheetSet(a, p)) } }
            if let merge {
                for p in areas(o) {
                    if merge {
                        if !force, !across { s.add("if (my c9filled(shn, \(p))) > 1 then error \"merging would lose all values but the first: clear them, or give force:true\" number 9110") }
                        s.add("my c9snap(\(n), shn, \(p), \(keepCells))")
                    }
                    let k = s.slot(n, merge ? "merge" : "unmerge") { v, sh, a in v.first.flatMap { SheetWriter.safe($0) }.map { .code(sheet: sh, merge ? "unmerge (range \(q($0)) of ws)" : "merge (range \(q($0)) of ws)") } }
                    s.add(merge ? "merge (range \(p) of ws) across \(across)" : "unmerge (range \(p) of ws)", "my c9rec({\"k\", \(k), \(p)})")
                }
            }
            return ("formatted", [])
        case .rule(let r): rule(r, o, n, s); return ("rule added", [])
        case .choices(let l, let from, let off):
            let slot = s.slot(n, "choices") { v, sh, a in SheetWriter.safe(a).map { .code(sheet: sh, "delete validation of (range \(q($0)) of ws)") } }
            for p in areas(o) {
                s.quietly("delete validation of (range \(p) of ws)")
                if off { continue }
                s.add("add data validation (validation of (range \(p) of ws)) type validate list alert style valid alert stop operator operator between formula1 \(q(from ?? l.joined(separator: ",")))")
                s.quietly("set ignore blank of validation of (range \(p) of ws) to true", "set in cell dropdown of validation of (range \(p) of ws) to true")
            }
            if off { note(s, n, "the choice list") } else { s.add("my c9rec({\"k\", \(slot)})") }
            return (off ? "choice list removed" : "choice list added", [])
        case .table(let name, let style):
            let (g, b) = try look()
            guard !b.headers.isEmpty else { throw C9Error("a table needs a header row above the data") }
            let r = g.rect(b.headers.last!, b.left, b.dataLast, b.right)
            s.quietly("if autofilter mode of ws then set autofilter mode of ws to false")
            s.add("set lo to make new list object at ws with properties {range object:(range \(q(r.address)) of ws), show headers:true}")
            let k = s.slot(n, "table") { v, sh, _ in v.first.map { .code(sheet: sh, "convert to range (list object \(q($0)) of ws)") } }
            if let name { s.attempt(n, "table name", ["set name of lo to \(q(name))"]) }
            s.attempt(n, "table style", ["set table style of lo to \(q(style))"])
            s.quietly("my c9rec({\"k\", \(k), my c9plain(name of lo)})")
            return ("table on \(r.address)", [])
        case .freeze(let rows, let cols): freeze(rows, cols, n, s); return (rows + cols == 0 ? "nothing is held in view any more" : "held in view: " + [rows > 0 ? "\(rows) row\(rows == 1 ? "" : "s")" : "", cols > 0 ? "\(cols) column\(cols == 1 ? "" : "s")" : ""].filter { !$0.isEmpty }.joined(separator: " and "), [])
        case .view(let grid, let zoom, let head):
            s.add("my c9front(shn)")
            if let grid { window(s, n, "gridlines", "display gridlines", "\(grid)") }
            if let zoom { window(s, n, "zoom", "zoom", "\(zoom)") }
            if let head { window(s, n, "headings", "display headings", "\(head)") }
            return ("view set", [])
        case .page(let p): page(p, n, s); return ("page set up", [])
        case .chart(let c): return (try chart(c, try look(), o, n, s), [])
        case .addSheet(let name):
            s.add("set l to my c9names()", "if l contains \(q(name)) then error \"there is a sheet “\" & \(q(name)) & \"” already: use goto, or another name\" number 9105",
                  "make new worksheet at end of wb", "set nn to my c9new(l)", "set name of sheet nn of wb to \(q(name))", "set my c9cur to \(q(name))", "set my c9lost to false")
            let k = s.slot(n, "sheet") { _, _, _ in .code(sheet: name, "if (my c9filled(shn, my c9used(shn))) is 0 then\ndelete ws\nelse\nerror \"it holds something now\" number 9111\nend if") }
            s.add("my c9rec({\"a\", \(n), \(q(name)), \"\"})", "my c9rec({\"k\", \(k)})", "my c9front(\(q(name)))")
            return ("sheet “\(clean(name, 31))” added", [])
        case .renameSheet(let old, let new):
            s.add("set shn to my c9pick(\(q(old)))", "set ow to shn", "if (my c9names()) contains \(q(new)) and shn is not \(q(new)) then error \"there is a sheet “\" & \(q(new)) & \"” already\" number 9105", "set name of sheet shn of wb to \(q(new))")
            let k = s.slot(n, "name") { v, _, _ in v.first.flatMap { try? SheetArea.sheetName($0) }.map { .code(sheet: new, "set name of ws to \(q($0))") } }
            s.add("if my c9cur is ow then set my c9cur to \(q(new))", "my c9rec({\"k\", \(k), my c9plain(ow)})")
            return ("renamed to “\(clean(new, 31))”", [])
        case .copySheet(let old, let new):
            s.add("set shn to my c9pick(\(q(old)))", "set l to my c9names()")
            if let new { s.add("if l contains \(q(new)) then error \"there is a sheet “\" & \(q(new)) & \"” already\" number 9105") }
            s.add("copy worksheet (sheet shn of wb) after (sheet shn of wb)", "set nn to my c9new(l)")
            if let new { s.add("set name of sheet nn of wb to \(q(new))", "set nn to \(q(new))") }
            s.add("set my c9cur to nn", "set my c9lost to false", "my c9rec({\"a\", \(n), my c9plain(nn), \"\"})")
            note(s, n, "the copied sheet: it stays")
            return ("sheet copied" + (new.map { " as “\(clean($0, 31))”" } ?? ""), [])
        case .moveSheet(let name, let before, let after):
            let to = before ?? after ?? ""
            s.add("set shn to my c9pick(\(q(name)))", "set tt to my c9pick(\(q(to)))", "move (sheet shn of wb) to \(before != nil ? "before" : "after") (sheet tt of wb)",
                  "set l to my c9names()", "set a to 0", "set b to 0", "repeat with i from 1 to count of l", "if item i of l is shn then set a to i", "if item i of l is tt then set b to i", "end repeat",
                  "if a is not b \(before != nil ? "- 1" : "+ 1") then error \"Excel did not move the sheet: drag its tab instead\" number 9112")
            note(s, n, "the order of the sheets")
            return ("sheet moved", [])
        case .deleteSheet(let name):
            s.add("set shn to my c9pick(\(q(name)))", "if (count of (my c9names())) < 2 then error \"a workbook needs at least one sheet\" number 9113", "set display alerts to false", "delete sheet shn of wb",
                  "if (my c9names()) contains shn then error \"Excel did not delete the sheet\" number 9114", "if my c9cur is shn then set my c9cur to name of active sheet of wb")
            note(s, n, "the deleted sheet “\(clean(name, 31))”")
            return ("sheet “\(clean(name, 31))” deleted", [])
        case .goto:
            s.add("my c9front(shn)", "set my c9cur to shn", "set my c9lost to false")
            if o.area != nil { s.add("if ad is not \"\" then select (range ad of ws)"); s.quietly("if ad is not \"\" then set scroll row of active window to (first row index of (range ad of ws))") }
            return ("there", [])
        case .tabColor(let c):
            s.sets[n] = nil
            if let c { s.setting(n, "tab colour", "sheet tab of ws", "color", c.code) } else { s.attempt(n, "tab colour", ["set color index of sheet tab of ws to color index none"]) }
            return ("tab coloured", [])
        case .design(let style):
            guard let g = grid, !g.isEmpty else { throw C9Error("the cells are empty: there is nothing to design") }
            let p = SheetDesign.plan(g, style)
            guard !p.sets.isEmpty else { throw C9Error("there is nothing to design") }
            for x in p.sets { s.set(n, x) }
            s.add("my c9front(shn)")
            window(s, n, "gridlines", "display gridlines", "false")
            if let f = p.freeze { freeze(f.rows, f.cols, n, s) }
            return ("\(style.accent == nil ? style.look : "own colour") look: " + p.words, p.advice)
        case .read: break
        case .undo: throw C9Error("undo stands alone")
        }
        return ("", [])
    }

    private static func note(_ s: SheetScript, _ n: Int, _ what: String) { let k = s.slot(n, what) { _, _, _ in .note(what) }; s.add("my c9rec({\"k\", \(k)})") }
    /// The places of an operation as code: written out where they are known, or whatever `ad` turns out to be.
    private static func areas(_ o: SheetOp) -> [String] {
        if case .cells(let l)? = o.area { return SheetArea.addresses(l).map(SheetText.quote) }
        return ["ad"]
    }
    /// An address that Excel gave, checked like one of Claude's.
    static func safe(_ a: String) -> String? {
        guard a.count <= 255, case .cells(let l)? = try? SheetArea.parse(a).area else { return nil }
        return l.map(\.address).joined(separator: ",")
    }
    private static func window(_ s: SheetScript, _ n: Int, _ what: String, _ prop: String, _ value: String) { s.setting(n, what, "active window", prop, value) }

    private static func freeze(_ rows: Int, _ cols: Int, _ n: Int, _ s: SheetScript) {
        s.add("my c9front(shn)")
        let k = s.slot(n, "frozen rows") { v, sh, _ in
            guard v.count >= 3, let r = SheetAnswer.number(v[1]), let c = SheetAnswer.number(v[2]) else { return nil }
            let off = "set freeze panes of active window to false"
            return .code(sheet: sh, v[0] != "true" ? off + "\nset split row of active window to 0\nset split column of active window to 0" : off + "\nset split row of active window to \(Int(min(max(r, 0), 500)))\nset split column of active window to \(Int(min(max(c, 0), 500)))\nset freeze panes of active window to true")
        }
        s.quietly("set z to \"false\"", "if freeze panes of active window then set z to \"true\"", "my c9rec({\"k\", \(k), z, split row of active window, split column of active window})")
        s.sets[n, default: 0] += 1
        var l = ["set freeze panes of active window to false", "set scroll row of active window to 1", "set scroll column of active window to 1", "set split row of active window to \(rows)", "set split column of active window to \(cols)"]
        if rows + cols > 0 { l.append("set freeze panes of active window to true") }
        s.attempt(n, "frozen rows", l)
    }

    private static func page(_ p: SheetPage, _ n: Int, _ s: SheetScript) {
        let ps = "page setup object of ws", q = SheetText.quote
        if let v = p.landscape { s.setting(n, "orientation", ps, "page orientation", v ? "landscape" : "portrait", word: true) }
        if p.wide != nil || p.tall != nil {
            s.setting(n, "fitting to pages", ps, "zoom", "false")
            s.setting(n, "pages wide", ps, "fit to pages wide", "\(p.wide ?? 1)")
            if let t = p.tall, t > 0 { s.setting(n, "pages tall", ps, "fit to pages tall", "\(t)") }
            else { s.sets[n, default: 0] += 1; s.attempt(n, "pages tall", ["try", "set fit to pages tall of \(ps) to false", "on error", "set fit to pages tall of \(ps) to 999", "end try"]) }      // as many pages as it takes
        }
        if let v = p.rows { s.setting(n, "repeated rows", ps, "print title rows", q(v)) }
        if let v = p.cols { s.setting(n, "repeated columns", ps, "print title columns", q(v)) }
        if let v = p.area { s.setting(n, "print area", ps, "print area", q(v)) }
        if let v = p.center { s.setting(n, "centring", ps, "center horizontally", "\(v)") }
        if let v = p.header { s.setting(n, "page header", ps, "center header", q(v)) }
        if let v = p.footer { s.setting(n, "page footer", ps, "center footer", q(v)) }
        if let m = p.margin { for k in ["left margin", "right margin", "top margin", "bottom margin"] { s.setting(n, k, ps, k, SheetText.number(m)) } }
    }

    // MARK: colour rules

    private static func rule(_ r: SheetRule, _ o: SheetOp, _ n: Int, _ s: SheetScript) {
        let q = SheetText.quote
        s.add("set ad to item 1 of my c9parts(ad)", "set r to range ad of ws")
        if case .clear = r.test {
            s.add("repeat while (count of format conditions of r) > 0", "set z to count of format conditions of r", "delete format condition 1 of r", "if (count of format conditions of r) is z then exit repeat", "end repeat")
            note(s, n, "the colour rules that were removed"); return
        }
        s.add("set nc to 0"); s.quietly("set nc to count of format conditions of r")
        let slot = s.slot(n, "colour rule") { v, sh, a in
            guard let k = v.first.flatMap({ Int($0) }), let a = SheetWriter.safe(v.count > 1 ? v[1] : a) else { return nil }
            return .code(sheet: sh, "repeat while (count of format conditions of (range \(q(a)) of ws)) > \(k)\nset z to count of format conditions of (range \(q(a)) of ws)\ndelete format condition z of (range \(q(a)) of ws)\nif (count of format conditions of (range \(q(a)) of ws)) is z then exit repeat\nend repeat")
        }
        var look: [String] = []
        if let c = r.fill { look.append("set color of interior object of fc to \(c.code)") }
        if let c = r.color { look.append("set color of font object of fc to \(c.code)") }
        if let b = r.bold { look.append("set bold of font object of fc to \(b)") }
        /// The same place with $ signs, so that a formula means these cells wherever the rule is looked at.
        s.add("set r1 to first row index of r", "set c1 to first column index of r", "set r2 to r1 + (count of rows of r) - 1", "set c2 to c1 + (count of columns of r) - 1",
              "set dd to \"$\" & (my c9col(c1)) & \"$\" & r1 & \":$\" & (my c9col(c2)) & \"$\" & r2", "set d1 to (my c9col(c1)) & r1")
        func value(_ v: SheetValue) -> String {
            switch v {
            case .number(let d, _): return "(my c9num(\(q(SheetText.plain(d)))))"
            case .date(let d, _, _): return "((\(SheetText.number(d)) - (my c9d04)) as text)"
            case .formula(let f): return q(f)
            case .text(let t): return q("=\"" + t.replacingOccurrences(of: "\"", with: "\"\"") + "\"")
            case .bool(let b): return q("=\(b ? "TRUE" : "FALSE")")
            case .empty: return q("=\"\"")
            }
        }
        func compare(_ op: String, _ a: String, _ b: String?) { s.add("set fc to make new format condition at r with properties {format condition type:cell value, condition operator:\(op), formula 1:\(a)\(b.map { ", formula 2:\($0)" } ?? "")}"); s.add(contentsOf: look) }
        /// A rule with a formula counts from the active cell, so the first cell of the range is chosen while it is made.
        func formula(_ f: String) {
            s.add("my c9front(shn)", "set sl to \"\""); s.quietly("set sl to get address (selection) row absolute false column absolute false")
            s.add("select (range d1 of ws)", "set fc to make new format condition at r with properties {format condition type:expression, formula 1:\(f)}"); s.add(contentsOf: look)
            s.quietly("if sl is not \"\" then select (range sl of ws)")
        }
        func steps(_ c: [SheetColor]) {
            // Five shades by rank, with rules every version of Excel takes.
            func shade(_ x: Double) -> SheetColor { if c.count == 2 { return c[0].mix(c[1], x) }; return x < 0.5 ? c[0].mix(c[1], x * 2) : c[1].mix(c[2], x * 2 - 1) }
            for k in [4, 3, 2, 1] { s.add("set fc to make new format condition at r with properties {format condition type:cell value, condition operator:operator greater equal, formula 1:\"=PERCENTILE(\" & dd & \",\(k)/5)\"}", "set color of interior object of fc to \(shade(Double(k) / 4).code)", "try", "set stop if true of fc to true", "end try") }
            s.add("set fc to make new format condition at r with properties {format condition type:cell value, condition operator:operator less, formula 1:\"=PERCENTILE(\" & dd & \",1/5)\"}", "set color of interior object of fc to \(shade(0).code)")
        }
        switch r.test {
        case .scale(let c):
            // The real colour scale first; when this Excel does not make one by script, five shades look nearly the same.
            s.add("try", "set fc to make new color scale format condition at r with properties {color scale type:\(c.count)}")
            for (i, x) in c.enumerated() { s.add("set color of format color of color scale criterion \(i + 1) of color scale criteria of fc to \(x.code)") }
            s.add("on error")
            s.quietly("repeat while (count of format conditions of r) > nc", "delete format condition (count of format conditions of r) of r", "end repeat")
            steps(c); s.add("end try")
        case .bars(let c):
            s.add("try", "set fc to make new databar format condition at r", "set color of databar bar color of fc to \(c.code)", "on error")
            steps([c.mix(.white, 0.9), c.mix(.white, 0.35)])
            s.add("my c9rec({\"p\", \(n), \"bars\", 9115, \"this Excel makes no bars by script, so it got five shades instead\"})", "end try")
        case .compare(let op, let a, let b): compare(op, value(a), b.map(value))
        case .contains(let t): formula("\"=ISNUMBER(SEARCH(\" & \(q("\"" + t.replacingOccurrences(of: "~", with: "~~").replacingOccurrences(of: "*", with: "~*").replacingOccurrences(of: "?", with: "~?").replacingOccurrences(of: "\"", with: "\"\"") + "\"")) & \",\" & d1 & \"))\"")
        case .formula(let f): formula(q(f))
        case .duplicates: formula("\"=AND(\" & d1 & \"<>\" & \(q("\"\"")) & \",COUNTIF(\" & dd & \",\" & d1 & \")>1)\"")
        case .blank: formula("\"=LEN(TRIM(\" & d1 & \"))=0\"")
        case .top(let k): compare("operator greater equal", "\"=LARGE(\" & dd & \",MIN(\(k),COUNT(\" & dd & \")))\"", nil)
        case .clear: break
        }
        s.add("my c9rec({\"k\", \(slot), nc, ad})")
    }

    // MARK: charts

    static let palette = [0x2F6DB5, 0xE07B39, 0x3A9D7C, 0x8E6BBF, 0xC9A227, 0x5B6770, 0xC25B6E, 0x3FA7C4].map { SheetColor(hex: $0) }

    private static func chart(_ c: SheetChart, _ t: (SheetGrid, SheetBlock), _ o: SheetOp, _ n: Int, _ s: SheetScript) throws -> String {
        let (g, b) = t, q = SheetText.quote, pie = ["pie", "doughnut", "donut"].contains(c.type), dots = ["scatter", "xy"].contains(c.type), lines = ["line", "lines", "linemarkers"].contains(c.type)
        let given = o.area?.single.map { !$0.wholeColumns } ?? false
        // An explicit range is taken as it is; the table that Claude9 found goes without its totals.
        let last = given && b.sums == nil ? b.last : b.dataLast, top = b.headers.last
        func column(_ i: Int, header: Bool = true) -> SheetRect { g.rect(header ? top ?? b.first : b.first, i, last, i) }
        func isLabel(_ k: SheetCol) -> Bool { !k.kind.isNumber && k.kind != .empty }
        let x: Int? = try c.x.map { try SheetDesign.column($0, g, b) } ?? (dots ? b.cols.first { $0.kind.isNumber || $0.kind == .year }?.index : b.cols.first(where: isLabel)?.index)
        var y: [Int]
        if !c.y.isEmpty { y = try c.y.map { try SheetDesign.column($0, g, b) } } else {
            var k = b.cols.filter { $0.kind.isNumber && $0.index != x }
            // Percentages next to money would lie flat on the ground.
            if k.contains(where: { $0.kind == .percent }), k.contains(where: { $0.kind != .percent }) { k.removeAll { $0.kind == .percent } }
            // A column that adds up the others would dwarf them.
            if k.count > 2, let l = k.last, SheetDesign.isTotal(l.name) { k.removeLast() }
            y = Array(k.map(\.index).prefix(pie ? 1 : 8))
        }
        guard !y.isEmpty else { throw C9Error("there is no column of numbers to draw") }
        // Excel draws the columns in the order of the sheet, whatever order they were named in: the colours go along.
        let paint = c.colors.isEmpty ? palette : c.colors + palette.filter { !c.colors.contains($0) }
        var once = Set<Int>(), colors = paint
        let order = y.enumerated().filter { once.insert($0.element).inserted }.sorted { $0.element < $1.element }
        y = order.map(\.element); if !pie { colors = order.map { paint[$0.offset % paint.count] } }
        guard last >= b.first else { throw C9Error("there are no rows to draw") }

        let size = c.size ?? (480, 288)
        s.add("set cw to \(SheetText.number(size.0))", "set hh to \(SheetText.number(size.1))")
        if let at = c.at { s.add("set z to range \(q(SheetRect(at.r1, at.c1, at.r1, at.c1).address)) of ws", "set lx to left position of z", "set ty to top of z") }
        else {
            // Right of what is on the sheet, and below the charts that stand there already.
            let from = g.rect(b.headers.first ?? b.first, b.left, b.headers.first ?? b.first, b.left)
            s.add("set u to used range of ws", "set z1 to left position of u", "set z2 to width of u", "set lx to z1 + z2 + 24", "set ty to top of (range \(q(from.address)) of ws)")
            s.quietly("repeat with i from 1 to count of chart objects of ws", "set z to chart object i of ws", "set z1 to (left position of z) + (width of z)", "set z2 to (top of z) + (height of z)", "if z1 > lx and z2 > ty then set ty to z2 + 16", "end repeat")
        }
        let k = s.slot(n, "chart") { v, sh, _ in v.first.map { .code(sheet: sh, "delete chart object \(q($0)) of ws") } }
        s.add("make new chart object at ws with properties {left position:lx, top:ty, width:cw, height:hh}", "set co to chart object (count of chart objects of ws) of ws", "my c9rec({\"k\", \(k), my c9plain(name of co)})", "set ch to chart of co")
        // Numbers as labels (years) would become a column of their own, so they are handed over apart.
        // The same when they stand to the right of the numbers, because Excel takes the first column for them.
        let apart = x.map { i in i > y[0] || !dots && (b.cols.first { $0.index == i }.map { $0.kind == .year || $0.kind == .code || $0.kind.isNumber || $0.kind == .date } ?? false) } ?? false
        let source = (x.map { apart ? [] : [$0] } ?? []) + y
        s.add("set source data ch source (range \(q(joined(source.map { column($0) }))) of ws) plot by by columns", "set chart type of ch to \(SheetParse.chartTypes[c.type] ?? "column clustered")")
        if apart, let x { s.attempt(n, "names under the chart", y.indices.map { "set xvalues of series \($0 + 1) of ch to range \(q(column(x, header: false).address)) of ws" }) }
        s.add("if (count of series of ch) is 0 then error \"Excel made an empty chart\" number 9116")
        let names = b.cols.filter { y.contains($0.index) }.map(\.name), title = c.title ?? (y.count == 1 && !(names.first ?? "").isEmpty ? names[0] + (x.flatMap { i in b.cols.first { $0.index == i }?.name }.map { $0.isEmpty ? "" : " by " + $0.lowercased() } ?? "") : "")
        if title.isEmpty { s.quietly("set has title of ch to false") } else {
            s.attempt(n, "chart title", ["set has title of ch to true", "set caption of chart title of ch to \(q(title))"])
            s.quietly("set font size of font object of chart title of ch to 14", "set bold of font object of chart title of ch to true", "set color of font object of chart title of ch to {51, 65, 85}")
        }
        let legend = c.legend ?? (pie || y.count > 1)
        s.quietly("set has legend of ch to \(legend)"); if legend { s.quietly("set position of legend object of ch to legend position bottom") }
        if pie {
            s.quietly("repeat with i from 1 to count of series points of series 1 of ch", "if i > \(colors.count) then exit repeat", "set fore color of fill format of chart format of series point i of series 1 of ch to item i of {\(colors.map(\.code).joined(separator: ", "))}", "end repeat")
            s.quietly("apply data labels series 1 of ch type data labels show percent")
        } else {
            for i in y.indices {
                let col = colors[i % colors.count].code
                if lines { s.quietly("set fore color of line format of chart format of series \(i + 1) of ch to \(col)", "set weight of line format of chart format of series \(i + 1) of ch to 2.25") }
                else if dots { s.quietly("set marker background color of series \(i + 1) of ch to \(col)", "set marker foreground color of series \(i + 1) of ch to \(col)") }
                else { s.add("try", "set fore color of fill format of chart format of series \(i + 1) of ch to \(col)", "on error", "try", "set color of interior object of series \(i + 1) of ch to \(col)", "end try", "end try") }
                if c.labels { s.quietly("apply data labels series \(i + 1) of ch type data labels show value") }
            }
            if !lines, !dots { s.quietly("set gap width of chart group 1 of ch to \(y.count > 2 ? 80 : 60)") }
            s.quietly("set ax to get axis ch axis type value axis which axis primary axis", "set has major gridlines of ax to true", "set color of border of major gridlines of ax to {226, 232, 240}")
            if c.type.contains("bar"), !c.type.contains("column") { s.quietly("set ax to get axis ch axis type category axis which axis primary axis", "set reverse plot order of ax to true", "set crosses of ax to axis crosses maximum") }     // first row on top, as in the table; the numbers stay below
        }
        for (t, w) in [(c.xTitle, "category axis"), (c.yTitle, "value axis")] { if let t { s.quietly("set ax to get axis ch axis type \(w) which axis primary axis", "set has title of ax to true", "set caption of axis title of ax to \(q(t))") } }
        return "\(c.type) chart of " + clean(names.filter { !$0.isEmpty }.joined(separator: ", "), 80) + (c.at == nil ? ", beside the cells" : "")
    }
    /// Neighbouring columns as one range: "A1:C9" instead of three.
    private static func joined(_ l: [SheetRect]) -> String {
        var out: [SheetRect] = []
        for r in l.sorted(by: { $0.c1 < $1.c1 }) { if let k = out.last, k.c2 + 1 == r.c1, k.r1 == r.r1, k.r2 == r.r2 { out[out.count - 1].c2 = r.c2 } else { out.append(r) } }
        return out.map(\.address).joined(separator: ",")
    }
}

// MARK: - the script's answer

enum SheetAnswer {
    static func records(_ s: String) -> [[String]] {
        var t = Substring(s); if t.hasSuffix("\n") { t = t.dropLast() }
        return t.components(separatedBy: "\u{1E}").filter { !$0.isEmpty }.map { $0.components(separatedBy: "\u{1F}") }
    }
    /// AppleScript writes numbers the way the Mac's region does: 1.5, 1,5 or 1.234E+6.
    static func number(_ s: String) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard let d = Double(t.contains(".") ? t : t.replacingOccurrences(of: ",", with: ".")), d.isFinite else { return nil }
        return d
    }
    /// A count or an error's number. What no count can be is cut, never trapped on.
    static func whole(_ s: String) -> Int? { number(s).map { Int(min(max($0, -2e9), 2e9)) } }
    private static let errors: Set<String> = ["#DIV/0!", "#N/A", "#NAME?", "#NULL!", "#NUM!", "#REF!", "#VALUE!", "#SPILL!", "#CALC!", "#GETTING_DATA", "#FIELD!", "#BUSY!", "#CONNECT!", "#BLOCKED!", "#UNKNOWN!"]
    static func cell(_ v: String, _ f: String) -> SheetCell {
        var c = SheetCell(), rest = String(v.dropFirst()); let form = String(f.dropFirst())
        switch v.first {
        case "t":
            if errors.contains(rest) { c.kind = .error; c.text = rest } else if !rest.isEmpty { c.kind = .text; c.text = rest }
        case "n": if let d = number(rest) { c.kind = .number; c.number = d }
        case "b": c.kind = .bool; c.number = rest == "1" ? 1 : 0; c.text = rest == "1" ? "TRUE" : "FALSE"
        case "d":
            let p = rest.components(separatedBy: "-").compactMap { Int($0) }
            if p.count == 4, let d = SheetText.serial(p[0], p[1], p[2]) { c.kind = .number; c.number = d + Double(p[3]) / 86_400 }
        default: if !form.isEmpty { c.kind = .error; rest = "#error"; c.text = rest }
        }
        if form.hasPrefix("="), !(c.kind == .text && c.text == form) { c.formula = form }
        return c
    }
    /// "g": a place that was read.
    static func grid(_ r: [String]) -> (op: Int, key: String, grid: SheetGrid)? {
        guard r.count >= 12, let op = Int(r[1]) else { return nil }
        let n = r[4...10].map { whole($0) ?? -1 }, h = n[4], t = n[5], w = n[6]
        guard n.allSatisfy({ $0 >= 0 }), n[0] > 0, n[1] > 0, n[2] <= SheetRect.maxRow, n[3] <= SheetRect.maxCol, h > 0, w > 0, n[2] >= h + t, n[3] >= w, h <= 5000, w <= 500, t <= 500, r.count >= 11 + 3 * w + 2 * h * w + 2 * t * w else { return nil }
        var g = SheetGrid(); g.sheet = r[3]; g.row = n[0]; g.col = n[1]; g.rows = n[2]; g.cols = n[3]
        var i = 11
        g.formats = (0..<w).map { k in SheetColFormat(r[i + 3 * k].isEmpty ? nil : r[i + 3 * k], r[i + 3 * k + 1], r[i + 3 * k + 2]) }
        i += 3 * w
        func block(_ rows: Int) -> [[SheetCell]] { defer { i += 2 * rows * w }; return (0..<rows).map { y in (0..<w).map { x in cell(r[i + y * w + x], r[i + rows * w + y * w + x]) } } }
        g.head = block(h); if t > 0 { g.tail = block(t) }
        return (op, r[2], g)
    }
    /// "u … cells": what an undo needs.
    static func old(_ r: [String]) -> (sheet: String, address: String, at: SheetRect, cells: [SheetRaw])? {
        guard r.count >= 11, r[2] == "cells" else { return nil }
        let n = r[5...8].map { whole($0) ?? 0 }
        guard n.allSatisfy({ $0 > 0 }), n[2] * n[3] <= 200_000, r.count >= 10 + n[2] * n[3] else { return nil }
        let k = Array(r[9]), count = n[2] * n[3]
        guard k.count == count else { return nil }
        return (r[3], r[4], SheetRect(n[0], n[1], n[0] + n[2] - 1, n[1] + n[3] - 1), (0..<count).map { SheetRaw(text: String(r[10 + $0].dropFirst()), type: r[10 + $0].hasPrefix("n") ? "n" : k[$0]) })
    }
    /// An error in words that help. `sheet`: whether the sheet is protected.
    static func why(_ number: Int, _ text: String, locked: Bool = false) -> String {
        if (9001...9199).contains(number) { return clean(text, 300) }
        if locked { return "the sheet is protected. Only the user can lift that: Review › Unprotect Sheet" }
        switch number {
        case -1743: return "Claude9 is not allowed to control Microsoft Excel. The user can switch it on in System Settings › Privacy & Security › Automation, under Claude9"
        case -600, -609, -10810: return "Excel is not open. Open it with a workbook first"
        case -1712: return "Excel did not answer. Most often a cell is still being edited or a dialog is open: press Return or Escape there, then try again"
        case -1728, -1719: return "Excel does not have that (\(clean(text, 140)))"
        case -50, -10000, -10006, -2700, -1708: return "Excel refused (\(clean(text, 140))). Perhaps a cell is being edited (press Return or Escape), cells are merged or locked, or the values do not fit there"
        default: return "\(clean(text, 180)) (\(number))"
        }
    }
    /// What osascript itself says when the whole script failed.
    static func failure(_ err: String) -> String {
        let l = err.components(separatedBy: "\n").last { $0.contains("rror") } ?? err
        let n = SheetText.groups(#"\((-?\d+)\)\s*$"#, l).flatMap { Int($0[1]) } ?? 0
        return why(n, l.replacingOccurrences(of: #"^.*?(execution error|error): "#, with: "", options: .regularExpression).replacingOccurrences(of: #"\s*\(-?\d+\)\s*$"#, with: "", options: .regularExpression))
    }
}

// MARK: - the child process

enum SheetRunner {
    enum End { case done, late, cancelled }
    struct Out { let end: End; let status: Int32; let text: String; let error: String; let killed: Bool }
    /// Tests put a stand-in here. The real app always takes macOS's own.
    static var standIn: String?
    private static var program: String { testMode ? standIn ?? "/usr/bin/false" : "/usr/bin/osascript" }

    /// The file that tells a running script to stop after the operation it is at.
    static func flagFile() -> String { (testMode ? NSHomeDirectory() + "/" : NSTemporaryDirectory()) + "claude9-sheet-" + UUID().uuidString }

    /// `grace`: how long a script that is told to stop may take to end by itself. One that only reads needs none.
    static func run(_ script: String, flag file: String, seconds: Double, grace: Double = 2.5, line: @escaping (String) -> Void = { _ in }, stop: () -> Bool) throws -> Out {
        let p = Process(), out = Pipe(), err = Pipe(), inp = Pipe()
        p.executableURL = URL(fileURLWithPath: program); p.arguments = ["-"]
        p.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(), "USER": NSUserName(), "LANG": "en_US.UTF-8", "TMPDIR": NSTemporaryDirectory()]
        p.currentDirectoryURL = URL(fileURLWithPath: "/")
        p.standardInput = inp; p.standardOutput = out; p.standardError = err
        final class Got { let lock = NSLock(); var out = Data(), err = Data(), seen = 0, lines: [String] = [] }
        let got = Got(), ended = DispatchSemaphore(value: 0), drained = DispatchGroup(), q = DispatchQueue.global(qos: .userInitiated)
        p.terminationHandler = { _ in ended.signal() }
        do { try p.run() } catch { throw C9Error("The step for Excel could not be started: \(error.localizedDescription)") }
        defer { unlink(file) }
        // A script that has ended early must not take the app along when the rest of its text is written.
        _ = fcntl(inp.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        q.async(group: drained) { let d = (try? out.fileHandleForReading.readToEnd()) ?? Data(); got.lock.lock(); got.out = d; got.lock.unlock() }
        // What the script logs comes line by line while it works.
        q.async(group: drained) {
            let h = err.fileHandleForReading
            while true {
                let d = h.availableData
                if d.isEmpty { break }
                got.lock.lock(); got.err.append(d)
                while let i = got.err[(got.err.startIndex + got.seen)...].firstIndex(of: 0x0A) { got.lines.append(String(decoding: got.err[(got.err.startIndex + got.seen)..<i], as: UTF8.self)); got.seen = i - got.err.startIndex + 1 }
                got.lock.unlock()
            }
        }
        q.async { try? inp.fileHandleForWriting.write(contentsOf: Data(script.utf8)); try? inp.fileHandleForWriting.close() }
        func tell() { got.lock.lock(); let l = got.lines; got.lines = []; got.lock.unlock(); l.forEach(line) }

        let t0 = nowNs()
        var end = End.done, over: UInt64?, killed = false
        while ended.wait(timeout: .now() + 0.015) == .timedOut {
            tell()
            if over == nil {
                if stop() || Safety.shared.stopped || ScreenLock.blocked { end = .cancelled } else if msSince(t0) > seconds * 1000 { end = .late } else { continue }
                // It stops by itself after the operation it is at, and still says what it has done.
                let h = open(file, O_CREAT | O_WRONLY | O_NOFOLLOW, 0o600); if h >= 0 { close(h) }
                over = nowNs()
            } else if msSince(over!) > min(grace * 1000, Safety.shared.stopped ? 700 : .infinity) {
                killed = true; p.terminate()
                if ended.wait(timeout: .now() + 0.3) == .timedOut { kill(p.processIdentifier, SIGKILL); _ = ended.wait(timeout: .now() + 0.5) }
                break
            }
        }
        _ = drained.wait(timeout: .now() + 2)
        tell()
        got.lock.lock(); defer { got.lock.unlock() }
        return Out(end: end, status: p.isRunning ? -1 : p.terminationStatus, text: String(decoding: got.out, as: UTF8.self), error: String(decoding: got.err, as: UTF8.self), killed: killed)
    }
}

// MARK: - what the app calls

enum Sheet {
    static let bundle = "com.microsoft.Excel"

    /// For Claude's tool description.
    static let help = """
    {"sheet":[…]} works Microsoft Excel directly: many operations in one step, far quicker and cleaner than clicking and typing. Use it for everything in Excel. Places: "B2:D9", "B:D", "3:5", "Sales!A1", "selection", "used". Without a sheet: the one in front, or the last one added or gone to. Each operation is one of:
    {"write":"A1","rows":[["Item","Due","Total"],["Rent","2026-03-01","=B2*2"]],"parse":true} parse: dates, 12% and =formulas in texts become real; without it text stays text
    {"formula":"=B2*C2","in":"D2:D9"} English, fills down
    {"series":"A2:A13","start":"2026-01-01","unit":"month"} or "start":1,"step":1
    {"design":"used","look":"blue"} makes a whole table look professional: header, number formats, widths, totals, frozen header. Looks: clean, blue, green, dark, warm, finance; or "accent":"#7A1F3D". Prefer it to many formats.
    {"format":"C2:C9","bold":true,"color":"white","fill":"blue","number":"\(SheetWords.home)","decimals":0,"align":"right","borders":"outline","width":14,"wrap":true,"merge":true,"autofit":true}
    {"sort":"table","by":["Region","-Amount"]} {"filter":"table","column":"Region","is":"North"} (contains, above, below, between; "off":true) {"replace":"old","with":"new"}
    {"rule":"C2:C9","above":100,"style":"good"} (scale, bars, below, between, equals, contains, duplicates, top) {"choices":["Open","Done"],"in":"D2:D9"} {"table":"A1:D9"}
    {"chart":"column","x":"Month","y":["Sales"],"title":"…","at":"F2"} bar, line, pie, area, scatter
    {"insert":"3:5"} {"delete":"B:B"} {"clear":"A1:B9"} {"freeze":"B2"} {"gridlines":false,"zoom":120} {"page":{"landscape":true,"fitWide":1,"repeatRows":"1:1"}}
    {"addSheet":"Summary"} renameSheet/copySheet (to), moveSheet (before/after), deleteSheet, goto, tabColor
    {"read":"A1:F40"} {"undo":true} undoes the last sheet step
    """

    /// Looks at the whole list first. Throws one sentence that says what to write instead; then nothing was done.
    static func check(_ v: Any) throws -> [SheetOp] { try SheetParse.list(v) }

    static func risks(_ ops: [SheetOp]) -> [Risk] {
        var out: [Risk] = [], sheets = 0, cells = false
        func add(_ k: Risk.Kind, _ why: String) { if !out.contains(where: { $0.kind == k && $0.why == why }) { out.append(Risk(kind: k, why: why)) } }
        // What the same list has just added is Claude's own work. (When adding fails because there is such a sheet already,
        // the script leaves out everything that names it: see c9deny.)
        var own: Set<String> = [], here = false
        let net = "the formula contacts a web address, which could pass on what is in the sheet"
        for o in ops {
            let mine = here && o.sheet == nil || o.sheet.map { own.contains($0.lowercased()) } ?? false
            switch o.kind {
            case .addSheet(let n): own.insert(n.lowercased()); here = true
            case .goto: here = (o.sheet ?? o.also).map { own.contains($0.lowercased()) } ?? here        // "Q1" may turn out to be a sheet of the person's
            case .copySheet(_, let n): if let n { own.insert(n.lowercased()) }; here = true
            case .renameSheet(let a, let b): if own.remove(a.lowercased()) != nil || a.isEmpty && here { own.insert(b.lowercased()) } else { own.remove(b.lowercased()) }
            case .deleteSheet(let n):
                if own.remove(n.lowercased()) == nil { sheets += 1; add(.delete, "it deletes the sheet “\(clean(n, 31))”, which cannot be undone") }
                here = false                // whichever sheet comes to the front now is the person's
            case .delete(let s): if !mine { cells = true; add(.delete, "it deletes \(s == .rows ? "rows" : s == .columns ? "columns" : "cells") (\(o.area?.words ?? ""))") }
            case .clear(let w): if !mine, w != .formats { cells = true; add(.delete, "it empties cells (\(o.area?.words ?? ""))") }
            case .formula(let f): if SheetParse.callsOut(f) { add(.send, net) }
            case .write(let m): if m.contains(where: { $0.contains { if case .formula(let f) = $0 { return SheetParse.callsOut(f) }; return false } }) { add(.send, net) }
            case .replace(_, let with, _, _, _): if SheetParse.turnsOut(with) { add(.send, net) }
            case .rule(let r): if case .formula(let f) = r.test, SheetParse.callsOut(f) { add(.send, net) }
            default: break
            }
        }
        // Every sheet counts by itself. What is emptied inside of one can be undone, and is one thing however many steps it takes.
        for i in out.indices where out[i].kind == .delete { out[i].items = sheets + (cells ? 1 : 0) }
        return out
    }

    /// For the log: which operations, never what is written.
    static func words(_ ops: [SheetOp]) -> String { "sheet: " + clean(ops.prefix(12).map(\.words).joined(separator: ", "), 300) + (ops.count > 12 ? " and \(ops.count - 12) more" : "") }

    struct Outcome { var text: String, done = 0, failed = 0 }

    static func run(_ ops: [SheetOp], progress: @escaping (String) -> Void, cancelled: @escaping () -> Bool) throws -> String {
        try outcome(ops, progress: progress, cancelled: cancelled).text
    }

    // One step at a time; reading for Claude waits outside.
    private static let turn = NSLock()
    /// How many steps are waiting for their turn. Reading for Claude ends at once when one comes.
    private static let queue = NSLock()
    private static var waiting = 0
    private static func wait(_ n: Int) { queue.lock(); waiting += n; queue.unlock() }
    private static var awaited: Bool { queue.lock(); defer { queue.unlock() }; return waiting > 0 }

    /// Like run, and also says how many operations worked. Throws only when nothing was done.
    static func outcome(_ ops: [SheetOp], progress: @escaping (String) -> Void, cancelled: @escaping () -> Bool) throws -> Outcome {
        guard !Thread.isMainThread else { throw C9Error("Sheet.run must not run on the main thread.") }
        guard !ops.isEmpty else { throw C9Error("Nothing was done: there is no operation.") }
        let t0 = nowNs()
        wait(1); defer { wait(-1) }
        while !turn.lock(before: Date().addingTimeInterval(0.05)) {
            if cancelled() || Safety.shared.stopped { throw C9Error("cancelled") }
            if msSince(t0) > 20_000 { throw C9Error("Another step is still working in Excel.") }
        }
        defer { turn.unlock() }
        let extra = try ready()
        if ops.count == 1, case .undo = ops[0].kind { return try undo(progress: progress, cancelled: cancelled, extra: extra) }
        return try work(ops, book: "", progress: progress, cancelled: cancelled, extra: extra).0
    }

    /// Stopped, locked, not open, not allowed: said before anything is started. The answer: how much longer a person may
    /// need to answer macOS's question.
    private static func ready() throws -> Double {
        if Safety.shared.stopped { throw C9Error(stopText) }
        if ScreenLock.blocked { throw C9Error(ScreenLock.refusal) }
        if testMode { return 0 }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { throw C9Error("Excel is not open. Open it first: {\"open\":\"Microsoft Excel\"}, or the file itself.") }
        switch cachedPolicy(app.processIdentifier) {
        case .blocked: throw C9Error("Excel is on the user's list of private apps: Claude9 neither reads nor operates it.")
        case .readOnly: throw C9Error("The user lets Claude9 read Excel but not operate it.")
        default: break
        }
        return max(0, try MacAccess.automation(bundle) - 10)
    }

    /// The lines that read an operation's cells. For a look, one cell alone means the table around it.
    private static func scan(_ o: SheetOp, _ n: Int, _ key: String, _ size: (Int, Int, Int, Int), done: Bool) -> [String] {
        var l = ["set shn to \"\"", "if my c9go(\(n)) then", "try", "set shn to my c9pick(\(SheetText.quote(o.sheet ?? "")))"], places: [String]
        switch o.area {
        case .cells(let r)? where done || r.count == 1 && r[0].rows * r[0].cols > 1: places = r.prefix(8).map { SheetText.quote($0.address) }
        case .selection?: places = ["item 1 of my c9parts(my c9where(shn))"]
        case .open(let a, let r, let b)?: places = ["\"\(SheetRect.letters(a))\(r):\(SheetRect.letters(b))\" & (my c9last(shn))"]
        default: places = ["my c9used(shn)"]
        }
        for p in places {
            l.append("set ad to \(p)")
            if o.area == .selection, !done { l.append("if (ad does not contain \":\") then set ad to my c9used(shn)") }
            l.append("my c9grab(\(n), \"\(key)\", shn, ad, \(size.0), \(size.1), \(size.2), \(size.3))")
        }
        return l + (done ? ["my c9ok(\(n))"] : []) + ["on error e number x", "my c9bad(\(n), x, e, shn)", "end try", "end if"]
    }

    /// Does the operations. Where one has to know what is on the sheet (design, sort, chart…), a first script looks, and a
    /// second one acts on it. Everything else goes in one.
    static func work(_ ops: [SheetOp], book given: String, progress: @escaping (String) -> Void, cancelled: @escaping () -> Bool, extra: Double = 0) throws -> (Outcome, [Int: [SheetGrid]]) {
        var i = 0, grids: [Int: SheetGrid] = [:], book = given, sheet = "", lost = false, readOnly = false
        var state: [Int: (ok: Bool, words: String)] = [:], plans: [Int: (words: String, advice: [String])] = [:], parts: [Int: [String]] = [:], partCount: [Int: Int] = [:], setCount: [Int: Int] = [:]
        var reads: [Int: [SheetGrid]] = [:], locked = Set<Int>(), extras: [Int: [String]] = [:], end = SheetRunner.End.done, stoppedBy: String?, denied: [String] = []
        let step = Step()
        let t0 = nowNs(), limit = min(180, 25 + 6 * Double(ops.count)) + extra

        phases: while i < ops.count {
            let s = SheetScript()
            var done: [Int] = [], j = i, looks: [Int] = []
            while j < ops.count, !(ops[j].looksFirst && grids[j] == nil && state[j] == nil) {
                if state[j] == nil {
                    if case .read = ops[j].kind {
                        do {
                            let o = try SheetWriter.settled(ops[j], grids[j]); s.add(contentsOf: scan(o, j, "read", (200, 0, 30, 1), done: true))
                        } catch let e as C9Error { state[j] = (false, e.msg) }
                    } else {
                        let piece = SheetScript(); piece.join(s)
                        do { plans[j] = try SheetWriter.write(ops[j], j, grids[j], into: piece); s.take(piece) }
                        catch let e as C9Error { state[j] = (false, e.msg); if ops[j].movesOn { s.add("set my c9lost to true") } }
                    }
                    done.append(j)
                }
                j += 1
            }
            // Look ahead for all that can be seen now, before something changes the cells again.
            var k = j
            while k < ops.count {
                if ops[k].looksFirst, grids[k] == nil, state[k] == nil {
                    var formats = 0; if case .design = ops[k].kind { formats = 1 }; if case .chart = ops[k].kind { formats = 2 }
                    s.add(contentsOf: scan(ops[k], k, "look", (200, 6, 60, formats), done: false))
                    looks.append(k)
                }
                if ops[k].changesCells { break }
                k += 1
            }
            if s.lines.isEmpty { i = j; continue }
            let last = looks.isEmpty
            var quiet = false; for n in done where state[n] == nil { if case .read = ops[n].kind { continue }; quiet = true }
            let left = limit - msSince(t0) / 1000
            guard left > 1 else { end = .late; break }
            let file = SheetRunner.flagFile(), text = s.text(flagFile: file, book: book, sheet: sheet, lost: lost, deny: denied, seconds: Int(min(60, max(10, left))), quiet: quiet, areas: last ? step.areas : [], after: last && (step.hasCells || done.contains { ops[$0].changesCells }))
            var running = -1
            let r = try SheetRunner.run(text, flag: file, seconds: left, line: { l in
                guard let g = SheetText.groups(#"C9 (start|ok|bad) (\d+)"#, l), let n = Int(g[2]), n < ops.count else { return }
                if g[1] == "start" { running = n; progress(ops[n].doing) } else if state[n] == nil, g[1] == "ok" { state[n] = (true, "") }
            }, stop: cancelled)
            if r.killed { rescue() }
            let l = SheetAnswer.records(r.text)
            if l.first?.first != "h" {
                // Nothing came back: it was ended by force, or Excel refused at the first question.
                if r.killed || r.end != .done { if running >= 0 { state[running] = (false, "Excel did not finish it"); step.add(.note("the operation that was cut off"), 0) }; end = r.end; break }
                if i == 0, state.values.allSatisfy({ !$0.ok }) { throw C9Error("Nothing was done in Excel: \(SheetAnswer.failure(r.error)).") }
                stoppedBy = SheetAnswer.failure(r.error); break
            }
            // What was reported on the way is told again here, with more to it.
            var places: [Int: (String, String)] = [:]
            for f in l {
                switch f.first {
                case "h": if f.count >= 6 { if book.isEmpty { book = f[2]; sheet = f[3] }; readOnly = f[4] == "true"; step.book = book }
                case "a": if f.count >= 4, let n = Int(f[1]) { places[n] = (f[2], f[3]); if f.count >= 5, f[4] == "true" { locked.insert(n) } }
                case "r":
                    guard f.count >= 3, let n = Int(f[1]) else { break }
                    if f[2] == "ok" { state[n] = (true, "") } else if f[2] == "bad", f.count >= 6 {
                        state[n] = (false, SheetAnswer.why(SheetAnswer.whole(f[3]) ?? 0, f[4], locked: f[5] == "true"))
                        if n < ops.count, ops[n].movesOn { lost = true }
                        if n < ops.count, let name = ops[n].adds { denied.append(name) }
                    } else if f[2] == "skip" { state[n] = nil }
                case "p": if f.count >= 5, let n = Int(f[1]) { partCount[n, default: 0] += 1; if parts[n, default: []].count < 4 { parts[n, default: []].append(f[2] + ": " + SheetAnswer.why(SheetAnswer.whole(f[3]) ?? 0, f[4], locked: locked.contains(n))) } }
                case "u":
                    guard f.count >= 3, let n = Int(f[1]) else { break }
                    if let o = SheetAnswer.old(f) {
                        step.add(.cells(sheet: o.sheet, at: o.at, old: o.cells), n); step.areas.append((o.sheet, o.address)); step.before["\(n)|\(o.sheet)|\(o.address)"] = o.cells
                        let filled = o.cells.filter { !$0.text.isEmpty }.count
                        if filled > 0 { switch ops[n].kind { case .write, .formula, .autofill: extras[n, default: []].append("replaced \(filled) filled cell\(filled == 1 ? "" : "s")"); default: break } }
                    } else if f[2] == "big" { step.add(.note("\(f.count > 4 ? clean(f[4], 30) : "a range") (too many cells to keep)"), n); extras[n, default: []].append("too large to undo") }
                case "k":
                    guard f.count >= 2, let k = Int(f[1]), k < s.slots.count else { break }
                    let slot = s.slots[k], at = places[slot.op] ?? ("", "")
                    if let b = slot.back(Array(f.dropFirst(2)), at.0, SheetWriter.safe(at.1) ?? "") { step.add(b, slot.op) }
                case "e":
                    guard f.count >= 3, let n = Int(f[1]) else { break }
                    let c = f.dropFirst(2).map { x in SheetAnswer.cell(x, "t=") }, bad = c.filter { $0.kind == .error }
                    if let b = bad.first { extras[n, default: []].append("\(bad.count) of \(c.count) cells show an error (\(b.text))") }
                case "g": if let g = SheetAnswer.grid(f) { if g.key == "read" { reads[g.op, default: []].append(g.grid) } else if g.grid.isEmpty { state[g.op] = (false, "the cells are empty") } else { grids[g.op] = g.grid } }
                case "z": if f.count >= 4 { step.after["\(f[1])|\(f[2])"] = f.dropFirst(3).map { String($0.dropFirst()) } }
                case "x": if f.count >= 3 { stoppedBy = SheetAnswer.why(SheetAnswer.whole(f[1]) ?? 0, f[2]) }
                default: break
                }
            }
            for (n, c) in s.sets { setCount[n] = c }
            // A goto or a new sheet counts for the next script too.
            for n in done where state[n]?.ok == true { switch ops[n].kind { case .addSheet(let x): sheet = x; lost = false; case .renameSheet(let a, let x): if a.isEmpty || a.lowercased() == sheet.lowercased() { sheet = x }; case .goto, .copySheet: if let p = places[n] { sheet = p.0; lost = false }; case .deleteSheet(let x): if x.lowercased() == sheet.lowercased() { sheet = "" }; default: break } }
            for n in looks where grids[n] == nil && state[n] == nil && r.end == .done && stoppedBy == nil { state[n] = (false, "the cells could not be read") }
            if r.end != .done { end = r.end; break }
            if stoppedBy != nil { break }
            i = j
        }

        // What to tell.
        for (n, c) in partCount where c >= setCount[n, default: 1_000_000] && state[n]?.ok == true { state[n] = (false, parts[n]?.first ?? "Excel refused") }
        if step.hasAny { keep(step) }
        var good: [String] = [], bad: [String] = [], more: [String] = [], out = Outcome(text: "")
        for (n, o) in ops.enumerated() {
            guard let x = state[n] else { continue }
            guard x.ok else { out.failed += 1; bad.append("\(n + 1) \(o.words): \(x.words)"); continue }
            out.done += 1
            if let g = reads[n] { more += g.map { describe($0, chars: 14_000 / g.count) }; continue }
            var t = o.verb
            if let a = o.area?.words, !a.isEmpty, !o.looksFirst { t += " \(a)" } else if case .design = o.kind, let g = grids[n] { t += " " + g.rect(0, 0, g.rows - 1, g.cols - 1).address }
            var tail: [String] = []
            if o.looksFirst, let w = plans[n]?.words, !w.isEmpty { tail.append(w) }
            if case .replace = o.kind { let c = changed(step, n); if let c { tail.append(c == 0 ? "nothing found" : "\(c) cell\(c == 1 ? "" : "s") changed") } }
            tail += (extras[n] ?? []) + o.notes + (plans[n]?.advice ?? [])
            if let p = parts[n] { tail.append("except \(p.joined(separator: "; "))" + (partCount[n, default: 0] > p.count ? "; and \(partCount[n]! - p.count) more" : "")) }
            good.append(t + (tail.isEmpty ? "" : " (" + tail.joined(separator: "; ") + ")"))
        }
        var t = ""
        if !good.isEmpty { t = "Done in Excel, “\(clean(book, 60))”: " + good.joined(separator: ", ") + "." }
        if !bad.isEmpty { t += (t.isEmpty ? "" : "\n") + "Not done: " + bad.joined(separator: ". ") + "." }
        let open = ops.count - out.done - out.failed
        if out.done + out.failed == 0, end == .cancelled { throw C9Error(Safety.shared.stopped ? stopText : ScreenLock.blocked ? ScreenLock.refusal : "cancelled") }
        if open > 0 {
            t += (t.isEmpty ? "" : "\n") + (stoppedBy.map { "Excel stopped: \($0). " } ?? (end == .late ? "Excel took too long. " : Safety.shared.stopped ? "The user stopped everything. " : ScreenLock.blocked ? "The screen was locked. " : end == .done ? "Excel's answer broke off. " : "Stopped there. ")) + "\(open) operation\(open == 1 ? " was" : "s were") not done (from number \((ops.indices.first { state[$0] == nil } ?? 0) + 1))."
            out.failed += open
        }
        if readOnly, out.done > reads.count { t += "\nThe file is open read-only: to keep the changes it must be saved under another name." }
        if !more.isEmpty { t += (t.isEmpty ? "" : "\n") + more.joined(separator: "\n") }
        out.text = t
        audit("\(words(ops)): \(out.done) done, \(out.failed) not, in \(Int(msSince(t0))) ms")
        return (out, reads)
    }
    /// How many cells an operation changed, when both readings are there.
    private static func changed(_ s: Step, _ n: Int) -> Int? {
        var c = 0, seen = false
        for (k, old) in s.before where k.hasPrefix("\(n)|") { guard let now = s.after[String(k.dropFirst("\(n)|".count))], now.count == old.count else { return nil }; seen = true; c += zip(old, now).filter { $0.text != $1 }.count }
        return seen ? c : nil
    }

    /// A script that was ended by force has left Excel's window standing still.
    private static func rescue() {
        // While everything is stopped nothing may be sent to an app, not even this: it waits until the person lifts the stop.
        if Safety.shared.stopped || ScreenLock.blocked {
            DispatchQueue.global(qos: .utility).async { for _ in 0..<1200 { usleep(500_000); if !Safety.shared.stopped, !ScreenLock.blocked { rescue(); return } } }
            return
        }
        let l = "if application id \"\(bundle)\" is running then\ntell application id \"\(bundle)\"\nwith timeout of 4 seconds\ntry\nset display alerts to true\nend try\nset screen updating to true\nend timeout\nend tell\nend if\n"
        let t0 = nowNs()
        let p = Process(); p.executableURL = URL(fileURLWithPath: testMode ? SheetRunner.standIn ?? "/usr/bin/false" : "/usr/bin/osascript"); p.arguments = ["-"]
        let i = Pipe(); p.standardInput = i; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return }
        _ = fcntl(i.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try? i.fileHandleForWriting.write(contentsOf: Data(l.utf8)); try? i.fileHandleForWriting.close()
        while p.isRunning, msSince(t0) < 5000 { usleep(20_000) }
        if p.isRunning { p.terminate() }
    }

    // MARK: undo

    /// One step as it can be put back, newest last.
    final class Step {
        var book = "", entries: [(back: SheetBack, op: Int)] = [], areas: [(String, String)] = [], before: [String: [SheetRaw]] = [:], after: [String: [String]] = [:]
        func add(_ b: SheetBack, _ n: Int) { entries.append((b, n)) }
        var hasCells: Bool { !areas.isEmpty }
        var hasAny: Bool { entries.contains { if case .note = $0.back { return false }; return true } }
        var size: Int { entries.reduce(0) { if case .cells(_, _, let o) = $1.back { return $0 + o.count }; return $0 + 1 } }
    }
    private static let shelf = NSLock()
    private static var steps: [Step] = []
    private static func keep(_ s: Step) { shelf.lock(); steps.append(s); while steps.count > 8 || steps.reduce(0, { $0 + $1.size }) > 60_000, steps.count > 1 { steps.removeFirst() }; shelf.unlock() }
    static var canUndo: Bool { shelf.lock(); defer { shelf.unlock() }; return !steps.isEmpty }
    /// Forgets what was kept (the person clears the history, tests).
    static func forget() { shelf.lock(); steps = []; shelf.unlock() }

    private static func undo(progress: @escaping (String) -> Void, cancelled: @escaping () -> Bool, extra: Double) throws -> Outcome {
        shelf.lock(); let top = steps.last; shelf.unlock()
        guard let s = top else { throw C9Error("There is no sheet step to undo. Excel's own undo (cmd+z) may still know what was typed by hand.") }
        progress("Putting it back")
        // Has somebody changed these cells since? Then their work stays.
        var theirs: [(String, SheetRect, SheetRaw)] = []
        if s.hasCells, !s.after.isEmpty {
            let q = SheetScript(); var asked = Set<String>(), n = 0
            for (sh, a) in s.areas where asked.insert("\(sh)|\(a)").inserted { q.add("try", "my c9snap(\(n), \(SheetText.quote(sh)), \(SheetText.quote(a)), 200000)", "end try"); n += 1 }
            let f = SheetRunner.flagFile(), r = try SheetRunner.run(q.text(flagFile: f, book: s.book, sheet: "", quiet: false), flag: f, seconds: 25 + extra, stop: cancelled)
            guard r.end == .done, r.status == 0 else { throw C9Error(r.end == .cancelled ? "cancelled" : "Nothing was undone: \(SheetAnswer.failure(r.error)).") }
            var all = 0
            for x in SheetAnswer.records(r.text) {
                guard let o = SheetAnswer.old(x), let was = s.after["\(o.sheet)|\(o.address)"], was.count == o.cells.count else { continue }
                all += was.count
                for (i, c) in o.cells.enumerated() where c.text != was[i] { let w = o.at.cols; theirs.append((o.sheet, SheetRect(o.at.r1 + i / w, o.at.c1 + i % w, o.at.r1 + i / w, o.at.c1 + i % w), c)) }
            }
            let moved = s.entries.contains { if case .code(_, let c) = $0.back { return c.hasPrefix("insert into") || c.hasPrefix("delete range") }; return false }
            if !theirs.isEmpty, moved || theirs.count * 4 > all || theirs.count > 200 { throw C9Error("Not undone: \(theirs.count) of these cells have been changed since, and undoing would overwrite that. Tell the user.") }
        }
        let w = SheetScript(); var notes: [String] = [], n = 0
        func put(_ sheet: String, _ code: [String], cells c: (SheetRect, [SheetRaw])? = nil) {
            w.add("if my c9go(\(n)) then", "try", "set shn to my c9pick(\(SheetText.quote(sheet)))", "set ws to sheet shn of wb"); code.forEach { w.add($0) }
            if let c { cells(c.0, c.1, w) }
            w.add("my c9ok(\(n))", "on error e number x", "my c9bad(\(n), x, e, shn)", "end try", "end if"); n += 1
        }
        var front = ""
        for e in s.entries.reversed() {
            switch e.back {
            case .note(let t): if !notes.contains(t) { notes.append(t) }
            case .code(let sh, let c):
                guard !c.isEmpty else { continue }
                if c.contains("active window"), front != sh { put(sh, ["my c9front(shn)", c]); front = sh } else { put(sh, [c]); if !c.contains("active window") { front = "" } }
            case .cells(let sh, let at, let old):
                put(sh, [], cells: (at, old))
            }
        }
        for (sh, r, c) in theirs { put(sh, [], cells: (r, [c])) }
        guard n > 0 else { throw C9Error("The last sheet step cannot be undone.") }
        let f = SheetRunner.flagFile(), r = try SheetRunner.run(w.text(flagFile: f, book: s.book, sheet: ""), flag: f, seconds: min(120, 25 + Double(n) * 0.5) + extra, stop: cancelled)
        if r.killed { rescue() }
        let l = SheetAnswer.records(r.text)
        guard l.first?.first == "h" else { throw C9Error("Nothing was undone: \(SheetAnswer.failure(r.error)).") }
        let bad = l.filter { x in x.first == "r" && x.count >= 5 && x[2] == "bad" }, ok = l.filter { $0.first == "r" && $0.count >= 3 && $0[2] == "ok" }.count
        guard ok > 0 else { throw C9Error("Nothing was undone: \(bad.first.map { SheetAnswer.why(SheetAnswer.whole($0[3]) ?? 0, $0[4], locked: $0.last == "true") } ?? "Excel did not answer").") }
        shelf.lock(); if steps.last === s { steps.removeLast() }; shelf.unlock()
        var t = "Undid the last sheet step in “\(clean(s.book, 60))”"
        if ok < n { t += ", except \(n - ok) of \(n) changes" + (bad.first.map { " (\(SheetAnswer.why(SheetAnswer.whole($0[3]) ?? 0, $0[4], locked: $0.last == "true")))" } ?? "") }
        t += "."
        if !theirs.isEmpty { t += " \(theirs.count) cell\(theirs.count == 1 ? "" : "s") that somebody changed since stayed as \(theirs.count == 1 ? "it is" : "they are")." }
        if !notes.isEmpty { t += " Not put back: " + clean(notes.joined(separator: "; "), 400) + "." }
        audit("sheet: undo, \(ok) of \(n) put back")
        return Outcome(text: t, done: ok, failed: n - ok)
    }
    /// Old cells as script lines: in blocks, one by one when Excel refuses a block.
    private static func cells(_ at: SheetRect, _ old: [SheetRaw], _ s: SheetScript) {
        let w = at.cols, step = max(1, 400 / w)
        for a in stride(from: 0, to: at.rows, by: step) {
            let z = min(a + step, at.rows)
            s.rows((a..<z).map { r in (0..<w).map { raw(old[r * w + $0]) } })
            s.add("try", "set formula2 of range \(SheetText.quote(SheetRect(at.r1 + a, at.c1, at.r1 + z - 1, at.c2).address)) of ws to m", "on error", "my c9slow(shn, \(at.r1 + a), \(at.c1), m, true)", "end try")
        }
    }
    /// A formula and a plain number go back as Excel gave them; a text that looks like a number was marked as text before, and is again.
    private static func raw(_ c: SheetRaw) -> SheetValue {
        if c.text.isEmpty { return .empty }
        if c.type == "n", let d = SheetAnswer.number(c.text), c.text.contains("E") || c.text.contains(",") { return .number(d, format: nil) }
        // q: a text that begins with = and is no formula.
        return c.type == "q" || c.type == "t" && !c.text.hasPrefix("=") ? .text(c.text) : .formula(c.text)
    }

    // MARK: for tests

    /// The text for a list of operations. Tables that would be looked at first are taken from `grid`.
    static func script(for ops: [SheetOp]) -> String { script(for: ops, grid: nil) }
    static func script(for ops: [SheetOp], grid: SheetGrid?) -> String {
        var g = SheetGrid([[SheetCell("Region"), SheetCell("Month"), SheetCell("Amount"), SheetCell("Share")], [SheetCell("North"), SheetCell("Jan"), SheetCell(1200), SheetCell(0.4)], [SheetCell("South"), SheetCell("Feb"), SheetCell(1800.5), SheetCell(0.6)], [SheetCell("Total"), .empty, SheetCell(3000.5, "=SUM(C2:C3)"), SheetCell(1)]])
        if let x = grid { g = x }
        let s = SheetScript()
        for (i, o) in ops.enumerated() {
            if case .read = o.kind { if let p = try? SheetWriter.settled(o, g) { s.add(contentsOf: scan(p, i, "read", (200, 0, 30, 1), done: true)) }; continue }
            if case .undo = o.kind { continue }
            let piece = SheetScript(); piece.join(s)
            do { _ = try SheetWriter.write(o, i, o.looksFirst ? g : nil, into: piece); s.take(piece) } catch let e as C9Error { s.add("-- \(i + 1): \(clean(e.msg, 200))") } catch {}
        }
        return s.text(flagFile: "/tmp/claude9-sheet-test", book: "", sheet: "", after: true)
    }
}

extension SheetScript {
    /// A piece of script that is only kept when all of it could be written: it goes on counting where the whole stands.
    func join(_ whole: SheetScript) { adopt(whole.slots, whole.values) }
    func take(_ piece: SheetScript) { add(contentsOf: piece.lines); adopt(piece.slots, piece.values); sets.merge(piece.sets) { $1 } }
}

// MARK: - reading for Claude

extension Sheet {
    /// Whether a number under this format is a date.
    private static func isDate(_ f: String) -> Bool { let c = SheetDesign.classOf(f); return c == .date || c == .dateTime }
    private static func format(_ g: SheetGrid, _ c: Int) -> String { guard c < g.formats.count else { return "" }; let f = g.formats[c]; return f.all ?? (f.bottom.isEmpty ? f.top : f.bottom) }

    static func shown(_ x: SheetCell, _ f: String, most: Int) -> String {
        var t: String
        switch x.kind {
        case .empty: return ""
        case .number: t = isDate(f) && x.number >= 61 ? SheetText.iso(x.number) ?? SheetText.plain(x.number) : SheetText.plain(x.number)
        default: t = clean(x.text, 4000).replacingOccurrences(of: "|", with: "¦")
        }
        if t.count > most { t = String(t.prefix(most - 1)) + "…" }
        return t
    }

    /// A formula told from where it stands, so that "=B2*C2" and "=B3*C3" below it are the same.
    static func relative(_ f: String, row: Int, col: Int) -> String {
        guard let re = try? NSRegularExpression(pattern: #"(?<![A-Za-z0-9_.$'!\]])(\$?)([A-Za-z]{1,3})(\$?)([0-9]{1,7})(?![A-Za-z0-9_(.])|(?<=!)(\$?)([A-Za-z]{1,3})(\$?)([0-9]{1,7})(?![A-Za-z0-9_(.])"#) else { return f }
        let n = f as NSString; var out = "", at = 0
        for m in re.matches(in: f, range: NSRange(location: 0, length: n.length)) {
            let k = m.range(at: 1).location == NSNotFound ? 5 : 1
            guard let c = SheetRect.column(n.substring(with: m.range(at: k + 1))), let r = Int(n.substring(with: m.range(at: k + 3))) else { continue }
            out += n.substring(with: NSRange(location: at, length: m.range.location - at))
            out += (m.range(at: k).length > 0 ? "C\(c)" : "C[\(c - col)]") + (m.range(at: k + 2).length > 0 ? "R\(r)" : "R[\(r - row)]")
            at = m.range.location + m.range.length
        }
        return out + n.substring(from: at)
    }
    /// "D2:D9 =B2*C2; D10 =SUM(D2:D9)": alike ones below each other are told once.
    static func formulas(_ g: SheetGrid, most: Int) -> String {
        var out: [String] = [], left = 0
        for c in 0..<g.width {
            var run: (from: Int, to: Int, key: String, f: String)?
            func close() { if let r = run { if out.count < most { out.append(g.rect(r.from, c, r.to, c).address + " " + clean(r.f, 90)) } else { left += 1 } }; run = nil }
            for r in g.known {
                guard let f = g.line(r)?[c].formula else { close(); continue }
                let k = relative(f, row: g.row + r, col: g.col + c)
                if let x = run, x.key == k, x.to == r - 1 || r == g.rows - g.tail.count { run!.to = r } else { close(); run = (r, r, k, f) }
            }
            close()
        }
        return out.joined(separator: "; ") + (left > 0 ? "; and \(left) more" : "")
    }

    /// A range as text: a line with the column letters, then one for each row.
    static func table(_ g: SheetGrid, chars: Int, cell most: Int = 40) -> String {
        guard g.width > 0 else { return "(empty)" }
        // Columns that hold nothing at the right edge say nothing.
        let known = g.known, last = (0..<g.width).last { c in known.contains { g.line($0)![c].filled } } ?? 0
        var out = ["   " + (0...last).map { SheetRect.letters(g.col + $0) }.joined(separator: " | ")], used = out[0].count, skipped = 0, before = -1
        for (i, r) in known.enumerated() {
            let l = g.line(r)!
            var cells = (0...last).map { shown(l[$0], format(g, $0), most: most) }
            while cells.last == "" { cells.removeLast() }
            if cells.isEmpty { continue }
            if r > before + 1, before >= 0, r >= g.rows - g.tail.count, g.rows > known.count { out.append("…"); used += 2 }
            before = r
            let t = "\(g.row + r) " + cells.joined(separator: " | ")
            if used + t.count + 1 > chars { skipped = known.count - i; break }
            used += t.count + 1; out.append(t)
        }
        let more = g.rows - known.count + skipped
        if more > 0, g.tail.isEmpty || skipped > 0 { out.append("(\(more) more row\(more == 1 ? "" : "s"))") }
        if g.cols > g.width { out.append("(\(g.cols - g.width) more columns)") }
        return out.joined(separator: "\n")
    }

    static func describe(_ g: SheetGrid, chars: Int) -> String {
        var t = "“\(clean(g.sheet, 31))” \(g.rect(0, 0, g.rows - 1, g.cols - 1).address):\n"
        if g.isEmpty { return t + "(empty)" }
        let f = formulas(g, most: 24)
        var formats: [String] = []
        for c in 0..<g.width { let x = c < g.formats.count ? g.formats[c] : SheetColFormat("General"); if let a = x.all { if a != "General" { formats.append("\(SheetRect.letters(g.col + c)) \(clean(a, 40))") } } else if !x.top.isEmpty, g.known.contains(where: { g.line($0)![c].filled }) { formats.append("\(SheetRect.letters(g.col + c)) mixed") } }
        t += table(g, chars: max(400, chars - f.count - 300))
        if !f.isEmpty { t += "\nFormulas: " + f }
        if !formats.isEmpty { t += "\nNumber formats: " + clean(formats.joined(separator: ", "), 600) }
        return t
    }

    /// What is in the workbook in front, for Claude, in one quick question to Excel: name, sheets, selection, the first rows.
    /// nil when Excel is not open, does not answer at once (a cell is being edited), or may not be asked. It never makes
    /// macOS put up a question. Not on the main thread. `chars`: about how long the answer may be.
    static func scene(chars: Int) -> String? {
        guard !Thread.isMainThread, !Safety.shared.stopped, !ScreenLock.blocked else { return nil }
        if !testMode {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { return nil }
            if case .blocked = cachedPolicy(app.processIdentifier) { return nil }
            guard let d = NSAppleEventDescriptor(bundleIdentifier: bundle).aeDesc, AEDeterminePermissionToAutomateTarget(d, typeWildCard, typeWildCard, false) == noErr else { return nil }
        }
        // While a step works in Excel its cells are half done, and the step tells about them itself.
        guard !awaited, turn.try() else { return nil }
        defer { turn.unlock() }
        let f = SheetRunner.flagFile()
        guard let r = try? SheetRunner.run(sceneScript(f), flag: f, seconds: 2.5, grace: 0, stop: { awaited }), r.end == .done, r.status == 0 else { return nil }
        return scene(from: r.text, chars: chars)
    }
    static func sceneScript(_ flagFile: String) -> String {
        let s = SheetScript()
        s.add("my c9rec({\"n\", my c9join(name of every sheet of wb, my fs)})", "set shn to my c9cur", "set ad to my c9used(shn)", "my c9grab(0, \"top\", shn, ad, 12, 0, 16, 2)")
        // The selected cells, when they are not among those rows.
        s.quietly("if my c9sel is not \"\" and my c9selSheet is shn then", "set q to item 1 of my c9parts(my c9sel)", "set z to first row index of (range q of ws0)", "if z > 12 then my c9grab(1, \"selected\", shn, q, 4, 0, 16, 2)", "end if")
        return s.text(flagFile: flagFile, book: "", sheet: "", seconds: 2, quiet: false).replacingOccurrences(of: "set wb to workbook (my c9book)", with: "set wb to workbook (my c9book)\nset ws0 to sheet (my c9cur) of wb")
    }
    static func scene(from text: String, chars: Int) -> String? {
        let l = SheetAnswer.records(text)
        guard let h = l.first, h.first == "h", h.count >= 6 else { return nil }
        let names = l.first { $0.first == "n" }.map { Array($0.dropFirst()) } ?? []
        var t = "Excel, workbook “\(clean(h[2], 80))”" + (h[4] == "true" ? " (read-only)" : "")
        if !names.isEmpty { t += ", sheets: " + names.prefix(20).map { clean($0, 31) + ($0 == h[3] ? " (in front)" : "") }.joined(separator: ", ") + (names.count > 20 ? " and \(names.count - 20) more" : "") }
        if !h[5].isEmpty { t += ". Selected: \(clean(h[5], 60))" }
        let grids = l.compactMap(SheetAnswer.grid)
        guard let g = grids.first(where: { $0.key == "top" })?.grid, !g.isEmpty else { return t + ". The sheet in front is empty." }
        t += ". Used: \(g.rect(0, 0, g.rows - 1, g.cols - 1).address)\n"
        let f = formulas(g, most: 10), sel = grids.first { $0.key == "selected" }.map { "\nSelected cells:\n" + table($0.grid, chars: 500, cell: 40) } ?? ""
        let room = chars - t.count - min(f.count, 700) - sel.count - 12
        t += table(g, chars: max(200, room), cell: g.width > 8 ? 18 : 28)
        if !f.isEmpty { t += "\nFormulas: " + clean(f, 700) }
        return t + sel
    }
}

// MARK: - the trial, which the person starts once

extension Sheet {
    private static var trialOps: [[String: Any]] {
        [
            ["renameSheet": "", "to": "Trial"],
            ["write": "A1", "rows": [["Shop sales, invented"], [], ["Region", "Month", "Units", "Price", "Amount", "Share", "Due", "Code"],
                                     ["North", "Jan", 12, 9.5, "=C4*D4", 0.25, "2026-01-31", "n"], ["South", "Feb", 30, 12.25, "=C5*D5", 0.4, "2026-02-28", "00123"],
                                     ["East", "Mar", 7, 101, "=C6*D6", 0.1, "2026-03-31", "a \"quoted\" \\ text"], ["West", "Apr", 21, 8, "=C7*D7", 0.25, "2026-04-30", "x & (do shell script \"x\") & y"],
                                     ["Total", NSNull(), NSNull(), NSNull(), "=SUM(E4:E7)"]], "parse": true],
            ["write": "H4", "rows": [["=notes"], ["00123"]]],
            ["sort": "table", "by": ["-Amount"]], ["design": "used", "look": "blue"],
            ["rule": "C4:C7", "above": 20, "style": "good"], ["rule": "E4:E7", "bars": "blue"], ["rule": "D4:D7", "scale": "white-green"], ["rule": "A4:A7", "contains": "st", "bold": true], ["rule": "B4:B7", "duplicates": true],
            ["choices": ["Open", "Done"], "in": "I4:I7"], ["chart": "column", "x": "Region", "y": ["Amount"], "title": "Amount by region", "at": "K3"], ["chart": "pie", "x": "Region", "y": ["Units"]], ["chart": "line", "x": "Month", "y": ["Units"], "at": "K40"],
            ["format": "I3:J3", "bold": true, "italic": true, "underline": true, "size": 13, "color": "white", "fill": "#7A1F3D", "align": "center", "valign": "middle", "wrap": true, "borders": ["sides": "all", "weight": "thin", "color": "gray"]],
            ["format": "J4:J7", "number": "pound", "indent": 1, "width": 16], ["formula": "=E4*2", "in": "J4:J7"], ["format": "A20:C20", "merge": true, "height": 24],
            ["zoom": 110], ["page": ["landscape": true, "fitWide": 1, "repeatRows": "3:3", "footer": "Page &P"]],
            ["addSheet": "Second"], ["tabColor": "green"], ["series": "A1:A6", "start": "2026-01-31", "unit": "month"], ["write": "B1", "column": [1, 2]], ["autofill": "B1:B6", "from": "B1:B2"],
            ["write": "D1", "rows": [["Name", "Town"], ["Anna", "Oslo"], ["Ben", "Bergen"], ["Cleo", "Turin"]]], ["replace": "Bergen", "with": "Lisbon", "in": "D1:E4"], ["table": "D1:E4", "style": "medium 2", "name": "People"],
            ["insert": "2:3"], ["delete": "2:3"], ["clear": "B6"], ["freeze": "B2"], ["addSheet": "Third"], ["write": "A1", "rows": [["Kind", "Count"], ["a", 1], ["b", 2], ["a", 3]]], ["filter": "table", "column": "Kind", "is": "a"],
            ["copySheet": "Third", "to": "Fourth"], ["moveSheet": "Fourth", "before": "Third"], ["deleteSheet": "Third"], ["goto": "Trial!A1"],
        ]
    }
    /// Sheet, what to ask Excel, and what it should answer.
    private static let trialProbes: [(String, String, String, String)] = [
        ("Trial", "a formula adds up", "my c9enc(value2 of range \"E8\" of ws)", "n1356.5"), ("Trial", "the largest came first", "my c9enc(value2 of range \"A4\" of ws)", "tEast|tSouth"),
        ("Trial", "quotes and backslashes arrive", "my c9enc(value2 of range \"H4\" of ws) & my c9enc(value2 of range \"H5\" of ws) & my c9enc(value2 of range \"H6\" of ws) & my c9enc(value2 of range \"H7\" of ws)", "?quoted"),
        ("Trial", "the header is bold", "(bold of font object of range \"A3\" of ws) as text", "true"), ("Trial", "the header is filled", "my c9join(color of interior object of range \"A3\" of ws, \",\")", "31,78,121"),
        ("Trial", "dates are dates", "my c9str(number format of range \"G4\" of ws)", "d mmm yyyy"), ("Trial", "shares are percent", "my c9str(number format of range \"F4\" of ws)", "0%"),
        ("Trial", "the header row is repeated in print", "my c9str(print title rows of page setup object of ws)", "$3:$3"), ("Trial", "charts are there", "(count of chart objects of ws) as text", "3"),
        ("Trial", "colour rules are there", "((count of format conditions of range \"C4:C7\" of ws) > 0) as text", "true"), ("Trial", "cells are merged", "(merge cells of range \"A20\" of ws) as text", "true"),
        ("Second", "month ends are counted", "my c9enc(value2 of range \"A2\" of ws)", "n46081"), ("Second", "filling goes on counting", "my c9enc(value2 of range \"B5\" of ws)", "n5"), ("Second", "words are replaced", "my c9enc(value2 of range \"E3\" of ws)", "tLisbon"),
        ("Second", "a table was made", "(count of list objects of ws) as text", "1"), ("Fourth", "the copied sheet has its cells", "my c9enc(value2 of range \"B2\" of ws)", "n1"),
    ]
    static var trialList: [SheetOp] { (try? check(trialOps)) ?? [] }
    static func trialProbeScript(book: String) -> String {
        let s = SheetScript()
        for (i, p) in trialProbes.enumerated() { s.add("try", "set ws to sheet \(SheetText.quote(p.0)) of wb", "set z to \(p.2)", "my c9rec({\"q\", \(i), z})", "on error e number x", "my c9rec({\"q\", \(i), \"!\" & my c9plain(e)})", "end try") }
        return s.text(flagFile: SheetRunner.flagFile(), book: book, sheet: "", quiet: false)
    }
    static func trialNewScript() -> String {
        // Its own workbook, known by a name that was not there before.
        "if application id \"\(bundle)\" is not running then error \"Excel is not open\" number -600\ntell application id \"\(bundle)\"\nwith timeout of 20 seconds\nset l to name of every workbook\nmake new workbook\nset q to name of active workbook\nif l contains q then error \"Excel made no new workbook\" number 9120\nif (path of workbook q) is not \"\" then error \"Excel made no new workbook\" number 9120\nreturn q\nend timeout\nend tell\n"
    }

    /// Makes a new empty workbook, does every operation once on invented data, reads it back and compares. The person starts
    /// it; it touches no other workbook. Takes about half a minute. Not on the main thread.
    static func trial() -> String {
        guard !Thread.isMainThread else { return "The trial must not run on the main thread." }
        guard turn.lock(before: Date().addingTimeInterval(5)) else { return "Another step is still working in Excel. Try again when it is done." }
        defer { turn.unlock() }
        do {
            let extra = try ready(), f = SheetRunner.flagFile(), t0 = nowNs()
            let new = try SheetRunner.run(trialNewScript(), flag: f, seconds: 25 + extra, stop: { false })
            let book = new.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard new.status == 0, !book.isEmpty else { return "The trial could not start: \(SheetAnswer.failure(new.error))." }
            let ops = try check(trialOps), first = msSince(t0), t1 = nowNs()
            let r = try work(ops, book: book, progress: { _ in }, cancelled: { false }), took = msSince(t1)
            shelf.lock(); let mine = steps.last?.book == book; shelf.unlock()
            let p = SheetAnswer.records(try SheetRunner.run(trialProbeScript(book: book), flag: f, seconds: 30, stop: { false }).text)
            var good = 0, bad: [String] = []
            for (i, x) in trialProbes.enumerated() {
                let got = p.first { $0.first == "q" && $0.count >= 3 && $0[1] == "\(i)" }?[2] ?? "no answer"
                let fits = x.3.hasPrefix("?") ? got.contains(x.3.dropFirst()) : x.3.components(separatedBy: "|").contains(got) || SheetAnswer.number(String(got.dropFirst())) == SheetAnswer.number(String(x.3.dropFirst())) && x.3.hasPrefix("n") && got.hasPrefix("n")
                if fits { good += 1 } else { bad.append("- \(x.1): expected \(x.3), got \(clean(got, 80))") }
            }
            let t2 = nowNs(), quick = try SheetRunner.run(sceneScript(f), flag: f, seconds: 5, stop: { false }), scene = msSince(t2)
            let seen = Sheet.scene(from: quick.text, chars: 1500) != nil
            // Last: does an undo bring back what one small step changed?
            var back = "not tried"
            if mine {
                forget()
                _ = try work(try check([["write": "Trial!A4", "rows": [["changed"]]]]), book: book, progress: { _ in }, cancelled: { false })
                let u = try undo(progress: { _ in }, cancelled: { false }, extra: 0)
                let a = try SheetRunner.run(trialProbeScript(book: book), flag: f, seconds: 30, stop: { false })
                back = SheetAnswer.records(a.text).first { $0.first == "q" && $0.count >= 3 && $0[1] == "1" }?[2] == "tchanged" ? "failed" : u.failed == 0 ? "works" : u.text
                forget()
            }
            return """
            Excel trial in the new workbook “\(clean(book, 40))”. Close it without saving when you have looked at it.
            Operations: \(r.0.done) of \(ops.count) worked, in \(String(format: "%.1f", took / 1000)) s. The new workbook took \(String(format: "%.1f", first / 1000)) s.
            Read back: \(good) of \(trialProbes.count) as expected.
            Undo: \(back). Looking at the sheet for Claude: \(seen ? "\(Int(scene)) ms" : "failed (\(SheetAnswer.failure(quick.error)))").
            """ + (bad.isEmpty ? "" : "\nNot as expected:\n" + bad.joined(separator: "\n")) + (r.0.failed > 0 || r.0.text.contains("except") ? "\nWhat Excel said:\n" + r.0.text : "")
        } catch let e as C9Error { return "The trial stopped: \(e.msg)" } catch { return "The trial stopped: \(error.localizedDescription)" }
    }
}
