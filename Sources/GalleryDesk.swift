import AppKit
import AVFoundation
import CoreImage
import CoreServices
import NaturalLanguage
import QuartzCore
import Translation
import UniformTypeIdentifiers

// The widgets for a desk: things to write on, to keep files in, to count, convert and look up with, and Nine itself.
//
// What the person writes or copies stays on this Mac. Files, the clipboard and the camera are only touched when the
// person has opened the widget for them, and where macOS would ask for a permission, a button comes first.

enum GalleryDesk {
    static let items: [GalleryItem] = [
        GalleryItem(name: "note", title: "Note", symbol: "note.text", about: "A sticky note that keeps what you write on it.",
                    words: ["sticky note", "sticky notes", "my notes", "notepad", "scratchpad", "jot down", "notiz", "notizzettel", "nota adhesiva", "pense bête"],
                    takes: ["name": "Which note; every name is a note of its own.", "text": "Words to add at the end of it."], make: { DeskNote($0) }),
        GalleryItem(name: "to-do", title: "To-do", symbol: "checklist", about: "A short list to tick off.",
                    words: ["todo", "todos", "todo list", "to do list", "task list", "checklist", "my tasks", "aufgabenliste", "liste de tâches", "lista de tareas"],
                    takes: ["add": "One thing to do, or a list of them."], make: { DeskTodo($0) }),
        GalleryItem(name: "clipboard", title: "Clipboard", symbol: "doc.on.clipboard", about: "The last things you copied, to copy them again.",
                    words: ["clipboard history", "copy history", "last copied", "what did i copy", "zwischenablage", "presse papiers", "portapapeles"], make: { DeskClips($0) }),
        GalleryItem(name: "recent-files", title: "Recent files", symbol: "clock.arrow.circlepath", about: "The files you opened last.",
                    words: ["recent documents", "recently opened", "last opened files", "last files", "latest files", "recent file", "zuletzt geöffnet", "letzte dateien", "fichiers récents", "archivos recientes"],
                    takes: ["kind": "Only pdf, image, video, music, document, spreadsheet, presentation, code, archive or folder; or the end of a name, like psd.", "count": "How many, 1 to 8."], make: { DeskRecent($0) }),
        GalleryItem(name: "downloads", title: "Downloads", symbol: "arrow.down.circle", about: "Your newest downloads, to open or drag somewhere.",
                    words: ["latest download", "last download", "newest download", "recent download", "heruntergeladen", "téléchargements", "descargas"],
                    takes: ["count": "How many, 1 to 8."], make: { DeskDownloads($0) }),
        GalleryItem(name: "shelf", title: "Shelf", symbol: "tray", about: "Put files here for a while and drag them out again.",
                    words: ["file shelf", "drop zone", "dropzone", "drop shelf", "keep these files", "park files", "dateiablage"],
                    takes: ["files": "Paths of files to put on it."], make: { DeskShelf($0) }),
        GalleryItem(name: "calculator", title: "Calculator", symbol: "plus.forwardslash.minus", about: "A calculator with a tape of what you worked out.",
                    words: ["calc", "pocket calculator", "taschenrechner", "calculatrice", "calculadora", "calcolatrice"],
                    takes: ["expression": "Something to work out, like 12 * (3 + 4), 200 + 10 % or sqrt(2). 1.5 is one and a half."], make: { DeskCalculator($0) }),
        GalleryItem(name: "units", title: "Units", symbol: "ruler", about: "Turns lengths, weights, temperatures and more into other units.",
                    words: ["unit converter", "unit conversion", "convert units", "cm to inches", "inches to cm", "einheiten", "einheitenrechner", "unités de mesure", "unidades de medida"],
                    takes: ["text": "The whole wish as the person said it, like 12 inches in cm.", "value": "Or the number; 1.5 is one and a half.", "from": "Its unit.", "to": "The unit it is turned into.",
                            "kind": "Only to choose what is shown: length, weight, temperature, volume, speed, area, data or time."], make: { DeskUnits($0) }),
        GalleryItem(name: "currency", title: "Currency", symbol: "dollarsign.arrow.circlepath", about: "Turns money into another currency at today's rate.",
                    words: ["currency converter", "exchange rate", "exchange rates", "convert currency", "dollar to euro", "usd to eur", "währungsrechner", "wechselkurs", "taux de change", "tipo de cambio"],
                    takes: ["amount": "How much; 1.5 is one and a half.", "from": "The currency it is in: USD, €, yen.", "to": "The currency it is turned into.", "text": "Or the whole wish as the person said it, like 100 dollars in yen."], make: { DeskCurrency($0) }),
        GalleryItem(name: "colour", title: DeskInk.title, symbol: "eyedropper", about: "Picks a colour anywhere on the screen and gives its codes.",
                    words: ["color", "color picker", "colour picker", "pick color", "pick colour", "eyedropper", "hex code", "farbwähler", "pipette"],
                    takes: ["hex": "A colour to show, like #E0714A."], make: { DeskColour($0) }),
        GalleryItem(name: "dictionary", title: "Dictionary", symbol: "character.book.closed", about: "What a word means, from the dictionaries in macOS.",
                    words: ["definition", "look up a word", "look up word", "word meaning", "wörterbuch", "dictionnaire", "diccionario", "dizionario"],
                    takes: ["word": "The word to look up."], make: { DeskDictionary($0) }),
        GalleryItem(name: "translator", title: "Translator", symbol: "character.bubble", about: "Puts text into another language, on this Mac.",
                    words: ["translate", "translation", "translate text", "übersetzer", "übersetzen", "traducteur", "traduire", "traductor", "traducir", "traduttore"],
                    takes: ["text": "What to translate.", "to": "The language to translate into: German, fr, Japanese."], make: { DeskTranslator($0) }),
        GalleryItem(name: "mirror", title: "Mirror", symbol: "person.crop.rectangle", about: "Your camera as a mirror, for a last look before a call.",
                    words: ["selfie mirror", "camera mirror", "webcam mirror", "how do i look", "check my hair", "kameraspiegel", "miroir", "espejo", "specchio"], make: { DeskMirror($0) }),
        GalleryItem(name: "dice", title: "Dice", symbol: "die.face.5", about: "Rolls dice, flips a coin, or picks one of your things.",
                    words: ["roll dice", "roll the dice", "roll a die", "flip a coin", "toss a coin", "heads or tails", "würfeln", "münze werfen", "pile ou face", "cara o cruz"],
                    takes: ["sides": "How many sides a die has, 6 if not said.", "count": "How many dice, 1 to 12.", "choices": "Things to pick one of.", "mode": "coin, to flip one; dice; or pick."], make: { DeskDice($0) }),
        GalleryItem(name: "qr", title: "QR code", symbol: "qrcode", about: "Makes a QR code of a link or some text.",
                    words: ["qrcode", "qr codes", "qr generator", "make a qr", "qr code generator", "código qr", "codigo qr"],
                    takes: ["text": "The link or the words."], make: { DeskCode($0) }),
        GalleryItem(name: "jobs", title: "Jobs", symbol: "gearshape.2", about: "What Claude is working on in the background.",
                    words: ["background jobs", "background work", "background tasks", "running jobs", "what is running in the background", "hintergrundaufgaben"], make: { DeskJobs($0) }),
        GalleryItem(name: "buddy", title: "Nine, your pet", symbol: "pawprint", about: "Nine itself, large, to look after and to pet.",
                    words: ["my pet", "my buddy", "pet nine", "where is nine", "how is nine", "virtual pet", "mein haustier", "mon animal", "mi mascota", "tamagotchi"], make: { DeskBuddy($0) }),
    ]
}

// MARK: - what these cards share

private func white(_ a: CGFloat) -> NSColor { CardLook.white(a) }

/// A label's words begin two points inside its frame. This puts the words themselves at x.
private func lay(_ l: NSTextField, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { l.frame = NSRect(x: x - 2, y: y, width: max(w, 0) + 4, height: h) }

/// Springs a view from where it is seen now to its new place.
private func glide(_ v: NSView, to f: NSRect, _ animated: Bool) {
    guard animated, CardLook.moves, let l = v.layer, v.frame.width > 0, v.frame.origin != f.origin else { v.frame = f; return }
    let from = l.presentation()?.position ?? l.position
    v.frame = f
    if l.position != from { l.add(CardLook.springy("position", NSValue(point: from), NSValue(point: l.position), 0.45), forKey: "glide") }
}
private func appear(_ v: NSView) {
    guard CardLook.moves else { return }
    v.wantsLayer = true
    let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.duration = 0.28
    v.layer?.add(a, forKey: "appear")
}
/// Fades out and is gone.
private func vanish(_ v: NSView) {
    guard CardLook.moves, v.window != nil else { v.removeFromSuperview(); return }
    NSAnimationContext.runAnimationGroup({ $0.duration = 0.16; v.animator().alphaValue = 0 }, completionHandler: { v.removeFromSuperview() })
}

/// Gives the keyboard back if this card has it. (Another card may be the one that is written on.)
private func rest(_ w: NSWindow?) { if w?.isKeyWindow == true { CardKeys.release(w) } }

/// What Claude passes may be a word, a number or a list of either.
private func word(_ v: Any?, _ most: Int = 200) -> String? {
    let s = (v as? String) ?? (v as? NSNumber).map { "\($0)" }
    return s.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(most)) }.flatMap { $0.isEmpty ? nil : $0 }
}
private func wordList(_ v: Any?, _ most: Int = 200) -> [String] {
    if let a = v as? [Any] { return a.compactMap { word($0, most) } }
    return (word(v, 20_000) ?? "").components(separatedBy: .newlines).compactMap { word($0, most) }
}
/// A number from Claude. It writes 1.5 in every country; what comes from the person is read as the person writes.
private func amount(_ v: Any?) -> Decimal? {
    if let n = v as? NSNumber { return n.doubleValue.isFinite && abs(n.doubleValue) < 1e30 ? Decimal(string: "\(n)", locale: DeskNumber.posix) : nil }
    return (v as? String).flatMap { DeskNumber.read($0, as: DeskNumber.claude) }
}
private func number(_ v: Any?) -> Double? { (v as? NSNumber).map(\.doubleValue).flatMap { $0.isFinite ? $0 : nil } ?? amount(v).map { NSDecimalNumber(decimal: $0).doubleValue } }

/// A whole number within limits, however large the one that was given is.
private func whole(_ v: Any?, _ r: ClosedRange<Int>) -> Int? { number(v).map { Int(min(max($0, Double(r.lowerBound)), Double(r.upperBound))) } }

/// What the person sets in motion with a press on a card goes no further while Claude9 is stopped.
private enum DeskDo {
    static var may: Bool { !Safety.shared.stopped && !testMode }
    static func open(_ u: URL) { if may, !NSWorkspace.shared.open(u) { NSSound.beep() } }
    static func reveal(_ u: URL) { if may { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
    static func copy(_ s: String) { guard !testMode else { return }; let p = NSPasteboard.general; p.clearContents(); p.setString(s, forType: .string) }
}

/// A card can be closed while it is still looking something up. Views may only end on the main thread, so the one that
/// looks does not hold the last hand on it.
private func hold(_ b: GalleryBody) { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { _ = b } }

/// Shortened at the end to what fits: Chinese and Japanese letters are twice as wide as Latin ones, so counting them is no help.
private func fitting(_ s: String, _ width: CGFloat, _ font: NSFont) -> String {
    var t = clean(s, 60)
    guard CardLook.width(t, font) > width else { return t }
    if t.hasSuffix("…") { t.removeLast() }
    while !t.isEmpty, CardLook.width(t + "…", font) > width { t.removeLast() }
    return t.trimmingCharacters(in: .whitespaces) + "…"
}

/// Hebrew, Arabic and their kin begin at the right: so does a paragraph whose first letter is one of theirs.
private func fromRight(_ s: String) -> Bool {
    for u in s.unicodeScalars.prefix(300) where u.properties.isAlphabetic {
        switch u.value { case 0x590...0x8FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: return true; default: return false }
    }
    return false
}

/// Rows and small buttons stand out a little on both sides, so that their words line up with the title above. AppKit
/// presses nothing outside a view's own frame, so whatever stands out is asked for here.
class DeskBody: GalleryBody {
    override func hitTest(_ p: NSPoint) -> NSView? {
        if let v = super.hitTest(p), v !== self { return v }
        guard !isHidden, let up = superview else { return nil }
        let q = convert(p, from: up)
        guard bounds.insetBy(dx: -12, dy: -6).contains(q) else { return nil }
        for v in subviews.reversed() where !v.isHidden { if let h = v.hitTest(q) { return h } }
        return bounds.contains(q) ? self : nil
    }
}

/// Saves in the order things were changed, away from the main thread: a note is saved with every letter.
private enum DeskKeep {
    private static let q: DispatchQueue = {
        let q = DispatchQueue(label: "claude9.desk", qos: .userInitiated)
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in q.sync {} }
        return q
    }()
    static func save<T: Encodable>(_ name: String, _ v: T) { q.async { GalleryStore.save(name, v) } }
    static func load<T: Decodable>(_ name: String, _ t: T.Type) -> T? { q.sync { GalleryStore.load(name, t) } }
}

/// A colour, read and written as people do.
enum DeskInk {
    static let title = Locale.current.region?.identifier == "US" ? "Color" : "Colour"
    /// "#E0714A", "#fa0", "rgb(224, 113, 74)", "hsl(16, 71%, 58%)"; `loose` also without the #. nil: no colour.
    static func read(_ raw: String, loose: Bool = false) -> NSColor? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard s.count < 40 else { return nil }
        if let head = s.range(of: "^(rgb|hsl)a?\\s*\\(", options: .regularExpression), s.hasSuffix(")") {
            let n = s[head.upperBound...].dropLast().split { " ,/".contains($0) }.map { $0.replacingOccurrences(of: "deg", with: "") }
            /// A share ("50%") is one of `full`.
            func num(_ i: Int, _ full: Double) -> Double? {
                let share = n[i].hasSuffix("%")
                return Double(share ? String(n[i].dropLast()) : n[i]).flatMap { $0.isFinite ? share ? $0 / 100 * full : $0 : nil }
            }
            guard n.count == 3 || n.count == 4 else { return nil }
            if s.hasPrefix("rgb") {
                guard let r = num(0, 255), let g = num(1, 255), let b = num(2, 255), [r, g, b].allSatisfy({ (0...255).contains($0) }) else { return nil }
                return NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1)
            }
            guard let turn = num(0, 360), let q = num(1, 100).map({ min(max($0, 0), 100) / 100 }), let l = num(2, 100).map({ min(max($0, 0), 100) / 100 }) else { return nil }
            let round = turn.truncatingRemainder(dividingBy: 360), h = (round < 0 ? round + 360 : round) / 60
            let c = (1 - abs(2 * l - 1)) * q, x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1)), m = l - c / 2
            let (r, g, b) = [(c, x, 0), (x, c, 0), (0, c, x), (0, x, c), (x, 0, c), (c, 0, x)][min(Int(h), 5)]
            return NSColor(srgbRed: r + m, green: g + m, blue: b + m, alpha: 1)
        }
        guard s.hasPrefix("#") || loose else { return nil }
        var h = s.hasPrefix("#") ? String(s.dropFirst()) : s
        if h.count == 3 || (h.count == 4 && s.hasPrefix("#")) { h = h.prefix(3).map { "\($0)\($0)" }.joined() } else if h.count == 8 { h = String(h.prefix(6)) }
        guard h.count == 6, h.allSatisfy(\.isHexDigit), let v = UInt32(h, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
    static func rgb(_ c: NSColor) -> [Int] {
        let c = c.usingColorSpace(.sRGB) ?? .black
        return [c.redComponent, c.greenComponent, c.blueComponent].map { Int((min(max($0, 0), 1) * 255).rounded()) }
    }
    static func hex(_ c: NSColor) -> String { "#" + rgb(c).map { String(format: "%02X", $0) }.joined() }
    static func hsl(_ c: NSColor) -> [Int] {
        let v = rgb(c).map { Double($0) / 255 }, hi = v.max()!, lo = v.min()!, d = hi - lo, l = (hi + lo) / 2
        guard d > 0 else { return [0, 0, Int((l * 100).rounded())] }
        let h = hi == v[0] ? (v[1] - v[2]) / d : hi == v[1] ? (v[2] - v[0]) / d + 2 : (v[0] - v[1]) / d + 4
        return [(Int((h * 60).rounded()) + 360) % 360, Int((d / (1 - abs(2 * l - 1)) * 100).rounded()), Int((l * 100).rounded())]
    }
}

/// Numbers as the person writes and reads them.
enum DeskNumber {
    static var locale = Locale.autoupdatingCurrent
    static let posix = Locale(identifier: "en_US_POSIX"), claude = Locale(identifier: "en_US")
    static var point: String { locale.decimalSeparator ?? "." }

    /// Digits and marks of other scripts as 0 to 9 and a point: "١٬٢٣٤٫٥" is 1234.5.
    static func plain(_ s: String) -> String {
        guard !s.allSatisfy(\.isASCII) else { return s }
        return String(s.compactMap { c -> Character? in
            if c == "٬" { return nil }
            if c == "٫" { return "." }
            return c.isASCII || c.unicodeScalars.first?.properties.generalCategory != .decimalNumber ? c : c.wholeNumberValue.map { Character("\($0)") } ?? c
        })
    }
    /// And back: 0 to 9 as the person's language writes them.
    static func own(_ s: String) -> String {
        let f = NumberFormatter(); f.locale = locale
        guard let zero = f.string(from: 0), zero != "0" else { return s }
        return s.map { $0.isASCII && $0.isNumber ? f.string(from: NSNumber(value: $0.wholeNumberValue ?? 0)) ?? String($0) : String($0) }.joined()
    }

    /// A sum runs from left to right on these cards. With Arabic digits macOS would put its parts the other way round, and
    /// a power of ten on the wrong number: these two marks, which nobody sees, keep them in order.
    static func order(_ s: String) -> String { s.unicodeScalars.contains { (0x660...0x669).contains($0.value) } ? "\u{202D}" + s + "\u{202C}" : s }
    /// Without such marks. macOS sets some of its own around numbers in Arabic, Hebrew and Persian, and they turn an English
    /// sentence round that begins with one.
    static func unmarked(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.filter { ![0x61C, 0x200E, 0x200F, 0x202C, 0x202D].contains($0.value) }))
    }

    /// "1.234,5", "1,234.5", "1 234,5" and "0.5" alike. nil: not one number.
    static func read(_ raw: String, as who: Locale? = nil) -> Decimal? {
        let locale = who ?? DeskNumber.locale, point = locale.decimalSeparator ?? "."
        /// "1.234.567", and "12,34,567" as in India: groups of three, or of two before a last one of three.
        func grouped(_ s: Substring, by m: Character) -> Bool {
            let g = s.split(separator: m, omittingEmptySubsequences: false).map(\.count)
            return g.count < 2 || ((1...3).contains(g[0]) && g.last == 3 && (g.dropFirst().allSatisfy { $0 == 3 } || (g[0] < 3 && g.dropFirst().dropLast().allSatisfy { $0 == 2 })))
        }
        var s = plain(raw).trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "−", with: "-")
        for c in [" ", "\u{A0}", "\u{202F}", "\u{2009}", "'", "’"] { s = s.replacingOccurrences(of: c, with: "") }
        s = unmarked(s)
        if let g = locale.groupingSeparator, !g.isEmpty, g != ".", g != "," { s = s.replacingOccurrences(of: g, with: "") }
        var minus = false
        if s.hasPrefix("-") { minus = true; s.removeFirst() } else if s.hasPrefix("+") { s.removeFirst() }
        let marks = s.filter { $0 == "." || $0 == "," }
        if Set(marks).count == 2, let last = marks.last, let i = s.firstIndex(of: last) {
            let group: Character = last == "." ? "," : "."
            guard marks.filter({ $0 == last }).count == 1, grouped(s[..<i], by: group) else { return nil }
            s = s.filter { $0 != group }
        } else if marks.count > 1, let m = marks.first {
            guard grouped(s[...], by: m) else { return nil }
            s = s.filter { $0 != m }
        } else if let m = marks.first, let i = s.firstIndex(of: m) {
            // One mark alone: a thousands mark only where the person's own language uses it as one and three digits follow.
            let before = s.distance(from: s.startIndex, to: i), after = s.distance(from: i, to: s.endIndex) - 1
            if String(m) != point, String(m) == locale.groupingSeparator, after == 3, (1...3).contains(before), !s.hasPrefix("0") { s.remove(at: i) }
        }
        s = s.replacingOccurrences(of: ",", with: ".")
        if s.hasPrefix(".") { s = "0" + s }
        if s.hasSuffix(".") { s.removeLast() }
        guard s.count <= 40, raw.contains(where: \.isNumber), s.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }), let d = Decimal(string: s, locale: posix) else { return nil }
        return minus ? -d : d
    }

    /// The place of its first digit: 0 for 5, 2 for 123, -3 for 0.004.
    private static func place(_ d: Decimal) -> Int { "\(abs(d).significand)".count - 1 + d.exponent }

    /// With the person's own marks, rounded to so many digits that matter; one with more than `full` digits before the
    /// point, or a very small one, as a power of ten.
    static func text(_ d: Decimal, digits: Int = 12, least: Int = 0, most: Int? = nil, full: Int = 15) -> String {
        guard !d.isNaN else { return "–" }
        if d == 0 && least == 0 { return own("0") }
        let at = d == 0 ? 0 : place(d)
        if at >= full || at < -9 {
            var e = at, m = Decimal(sign: d.sign, exponent: -at, significand: abs(d)), r = Decimal()
            // 9.9999999999 is 10 when it is rounded.
            NSDecimalRound(&r, &m, min(digits, 9) - 1, .plain)
            if abs(r) >= 10 { m = r / 10; e += 1 }
            let raised = String("\(e)".map { ["-": "⁻", "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹"][$0] ?? $0 })
            return order(text(m, digits: min(digits, 9)) + " × " + own("10") + raised)
        }
        let whole = max(at + 1, 0), lead = max(-at - 1, 0)        // zeros right after the point do not count
        let f = NumberFormatter()
        f.locale = locale; f.numberStyle = .decimal; f.usesGroupingSeparator = true; f.roundingMode = .halfUp
        f.maximumFractionDigits = min(max(digits - whole + lead, 0), most ?? 40, 20)
        f.minimumFractionDigits = min(least, f.maximumFractionDigits)
        var x = d, r = Decimal(); NSDecimalRound(&r, &x, f.maximumFractionDigits, .plain)       // (so that no "-0" is left over)
        return unmarked(f.string(from: NSDecimalNumber(decimal: r)) ?? "\(r)").replacingOccurrences(of: "-", with: "−")
    }
    /// How many of something.
    static func count(_ n: Int) -> String { text(Decimal(n)) }
    static func percent(_ v: Double) -> String {
        let f = NumberFormatter(); f.numberStyle = .percent; f.locale = locale
        return unmarked(f.string(from: NSNumber(value: v.rounded() / 100)) ?? "")
    }
    /// For other programs: every digit, without groups, with a plain minus sign.
    static func bare(_ d: Decimal) -> String {
        guard d != 0 else { return "0" }
        var x = d, r = Decimal(); NSDecimalRound(&r, &x, 33 - place(d), .plain)                  // the last few digits are not certain
        return "\(r)".replacingOccurrences(of: ".", with: own("0") == "0" ? point : ".")
    }
    /// The digits before the point, in groups.
    static func whole(_ digits: String) -> String {
        let f = NumberFormatter()
        f.locale = locale; f.numberStyle = .decimal; f.maximumFractionDigits = 0
        return f.string(from: NSDecimalNumber(string: digits)) ?? digits
    }
}

private enum DeskTime {
    static let ago: RelativeDateTimeFormatter = { let f = RelativeDateTimeFormatter(); f.unitsStyle = .short; f.dateTimeStyle = .named; return f }()
    /// "5 min. ago", "yesterday", in the person's language. Days are those of the calendar: 40 hours ago can be the day before
    /// yesterday.
    static func since(_ d: Date, now: Date = Date()) -> String {
        let s = now.timeIntervalSince(d), c = Calendar.current
        guard s >= 45 else { return "just now" }
        let days = c.dateComponents([.day], from: c.startOfDay(for: d), to: c.startOfDay(for: now)).day ?? 0
        return s > 43_200 && (1...6).contains(days) ? ago.localizedString(from: DateComponents(day: -days)) : ago.localizedString(for: d, relativeTo: now)
    }
}

// MARK: parts

/// A part of a card that is pressed: it lights up under the pointer. Claude's own pointer does not press it.
class DeskPress: NSView, WidgetHand {
    var action: (() -> Void)?
    /// For VoiceOver.
    var name = "", role = NSAccessibility.Role.button
    /// Tests are given the list that a control would open. Nothing appears on the screen then.
    static var onMenu: (NSMenu) -> Void = { _ in }
    /// How light it is: left alone, under the pointer, pressed.
    var shades: (CGFloat, CGFloat, CGFloat) = (0, 0.09, 0.18) { didSet { light() } }
    var round: CGFloat = 8 { didSet { layer?.cornerRadius = round } }
    private(set) var hot = false, down = false
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true; layer?.cornerRadius = 8; layer?.cornerCurve = .continuous
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// All of it is one control, except where a smaller one lies on it.
    override func hitTest(_ p: NSPoint) -> NSView? {
        guard let v = super.hitTest(p) else { return nil }
        var u: NSView? = v
        while let x = u, x !== self { if x is WidgetHand || x is IslandButton { return v }; u = x.superview }
        return action == nil ? nil : self
    }
    func light() { layer?.backgroundColor = white(down ? shades.2 : hot ? shades.1 : shades.0).cgColor }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseEntered(with e: NSEvent) { hot = true; light() }
    override func mouseExited(with e: NSEvent) { hot = false; light() }
    override func viewDidHide() { hot = false; down = false; light() }
    override func mouseDown(with e: NSEvent) { down = programBehind(e) != "Claude9"; light() }
    override func mouseDragged(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) {
        let go = down && bounds.contains(convert(e.locationInWindow, from: nil))
        letGo()
        if go { action?() }
    }
    /// It is no press any more (a drag has begun).
    func letGo() { down = false; light() }
    func forget() { hot = false; letGo() }
    override func isAccessibilityElement() -> Bool { action != nil }
    override func accessibilityRole() -> NSAccessibility.Role? { role }
    override func accessibilityLabel() -> String? { name }
    override func accessibilityPerformPress() -> Bool { guard let action, !isHiddenOrHasHiddenAncestor else { return false }; action(); return true }
}

/// Only a symbol, with a light disc behind it while the pointer is on it.
private final class DeskIcon: DeskPress {
    private let glyph = Glyph()
    private var symbol = "", size: CGFloat = 11, ink: CGFloat = 0.66, tint: NSColor?
    init(_ symbol: String, _ name: String, size: CGFloat = 11, ink: CGFloat = 0.66, action: (() -> Void)? = nil) {
        super.init(frame: .zero)
        self.symbol = symbol; self.size = size; self.ink = ink; self.name = name; self.action = action
        shades = (0, 0.14, 0.24); toolTip = name
        addSubview(glyph)
        light()
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    func set(_ s: String, _ name: String? = nil, tint: NSColor? = nil) { symbol = s; self.tint = tint; if let name { self.name = name; toolTip = name }; light() }
    override func light() { super.light(); glyph.set(symbol, size, .semibold, tint ?? CardLook.solid(hot ? 1 : ink)) }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); round = min(s.width, s.height) / 2; glyph.frame = bounds }
}

/// A line of a menu that knows what it does.
private final class DeskEntry: NSMenuItem {
    private let go: () -> Void
    init(_ title: String, on: Bool = false, _ go: @escaping () -> Void) {
        self.go = go
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self; state = on ? .on : .off
    }
    required init(coder: NSCoder) { fatalError("not used") }
    /// Claude's own pointer and keys choose nothing here either.
    @objc private func fire() {
        let input: [NSEvent.EventType] = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .keyDown, .keyUp]
        if let e = NSApp.currentEvent, input.contains(e.type), programBehind(e) == "Claude9" { return }
        go()
    }
}

/// A word with a small chevron: it opens a list to choose from.
private final class DeskChoice: DeskPress {
    private let label: NSTextField, arrow = Glyph(), edge: CGFloat
    /// Asked for when it opens.
    var list: () -> [NSMenuItem] = { [] }
    var title: String { get { label.stringValue } set { CardLook.words(label, newValue); name = what.isEmpty ? newValue : "\(what), \(newValue)" } }
    /// What is chosen with it, for VoiceOver.
    var what = ""
    init(_ title: String = "", size: CGFloat = 12.5, ink: CGFloat = 1, filled: Bool = true) {
        label = islandLabel(size, .medium, ink); edge = filled ? 11 : 7
        super.init(frame: .zero)
        role = .popUpButton
        shades = filled ? (0.12, 0.20, 0.26) : (0, 0.12, 0.18)
        label.stringValue = title; name = title
        arrow.set("chevron.down", 8.5, .bold, CardLook.solid(ink * 0.66))
        addSubview(label); addSubview(arrow)
        action = { [weak self] in self?.open() }
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    var width: CGFloat { CardLook.width(label.stringValue, label.font!) + edge * 2 + 9 }
    /// How far its words stand inside: a pill without a background is moved out by as much, to line up with the rest.
    var inset: CGFloat { edge }
    private func open() {
        let m = NSMenu()
        m.autoenablesItems = false
        list().forEach(m.addItem)
        guard m.numberOfItems > 0 else { return }
        if testMode { DeskPress.onMenu(m); return }
        m.popUp(positioning: m.items.first { $0.state == .on }, at: NSPoint(x: 0, y: bounds.maxY + 5), in: self)
        forget()                // the pointer has left meanwhile, and nobody has told
    }
    /// The list stays open for as long as the person looks at it: whoever presses this for them must not wait for it.
    override func accessibilityPerformPress() -> Bool { DispatchQueue.main.async { [weak self] in self?.open() }; return !isHiddenOrHasHiddenAncestor }
    override func setFrameSize(_ s: NSSize) {
        super.setFrameSize(s)
        round = s.height / 2
        lay(label, edge, ((s.height - 17) / 2).rounded(), s.width - edge * 2 - 11, 17)
        arrow.frame = NSRect(x: s.width - edge - 10, y: -0.5, width: 11, height: s.height)
    }
}

/// Shows as much as there is room for. The rest is scrolled to, and an edge fades while there is more behind it. What
/// fades is the content itself: nothing is painted over it, for the card may be glass and have no colour of its own.
private final class DeskScroll: NSView {
    private let area = NSScrollView(), fade = CAGradientLayer()
    let inside: NSView
    override var isFlipped: Bool { true }
    init(_ inside: NSView) {
        self.inside = inside
        super.init(frame: .zero)
        wantsLayer = true
        area.drawsBackground = false; area.borderType = .noBorder; area.hasVerticalScroller = true; area.scrollerStyle = .overlay
        area.autohidesScrollers = true; area.scrollerKnobStyle = .light; area.automaticallyAdjustsContentInsets = false
        area.contentView.drawsBackground = false
        area.documentView = inside
        area.contentView.postsBoundsChangedNotifications = true
        addSubview(area)
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: area.contentView)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    /// Takes its place and says how tall it is.
    @discardableResult func fit(x: CGFloat, y: CGFloat, width w: CGFloat, need: CGFloat, most: CGFloat) -> CGFloat {
        let h = min(need, most)
        frame = NSRect(x: x, y: y, width: w, height: h)
        area.frame = bounds
        inside.setFrameSize(NSSize(width: w, height: max(need, h)))
        area.verticalScrollElasticity = need > h ? .automatic : .none
        moved()
        return h
    }
    func wheel(_ e: NSEvent) { area.scrollWheel(with: e) }
    /// Brings a part of what is inside into the middle.
    func reveal(_ r: NSRect) {
        let y = min(max(r.midY - bounds.height / 2, 0), max(inside.frame.height - bounds.height, 0))
        area.contentView.scroll(to: NSPoint(x: 0, y: y)); area.reflectScrolledClipView(area.contentView); moved()
    }
    /// The line that is written on stays in view while the text grows.
    func follow(_ t: NSTextView) {
        guard inside.frame.height > bounds.height, let m = t.layoutManager, let c = t.textContainer else { return }
        m.ensureLayout(for: c)
        let at = t.selectedRange().upperBound, end = at >= (t.string as NSString).length
        var r = end ? m.extraLineFragmentRect : .zero
        if r.height == 0, m.numberOfGlyphs > 0 { r = m.lineFragmentRect(forGlyphAt: min(m.glyphIndexForCharacter(at: at), m.numberOfGlyphs - 1), effectiveRange: nil) }
        let seen = area.documentVisibleRect
        if r.minY < seen.minY + 2 || r.maxY > seen.maxY - 2 {
            let y = r.minY < seen.minY + 2 ? r.minY : r.maxY - bounds.height
            area.contentView.scroll(to: NSPoint(x: 0, y: min(max(y, 0), inside.frame.height - bounds.height))); area.reflectScrolledClipView(area.contentView)
        }
        moved()
    }
    func toTop() { area.contentView.scroll(to: .zero); area.reflectScrolledClipView(area.contentView); moved() }
    @objc private func moved() {
        let v = area.documentVisibleRect, h = bounds.height, below = v.maxY < inside.frame.maxY - 4, above = v.minY > 3
        CardLook.still {
            guard h > 0, below || above, let l = layer else { layer?.mask = nil; return }
            let on = NSColor.black.cgColor, off = NSColor.clear.cgColor
            fade.frame = l.bounds
            fade.colors = [above ? off : on, on, on, below ? off : on]
            fade.locations = [0, min(18 / h, 0.5), max(1 - 26 / h, 0.5), 1].map { NSNumber(value: Double($0)) }
            // From the top down, whichever way the layer counts.
            fade.startPoint = CGPoint(x: 0.5, y: l.contentsAreFlipped() ? 0 : 1); fade.endPoint = CGPoint(x: 0.5, y: l.contentsAreFlipped() ? 1 : 0)
            l.mask = fade
        }
    }
}

// MARK: - 1 note

final class DeskNote: DeskBody, NSTextStorageDelegate {
    struct Note: Codable, Equatable { var text = ""; var edited = Date() }
    static var sample: [String: Note] = ["Note": Note(text: "Saturday\nCall Mum about the train\nBring the blue umbrella back\nTable for six, ask for the window", edited: Date().addingTimeInterval(-3000)),
                                         "Books to read": Note(text: "The Wall\nStoner", edited: Date().addingTimeInterval(-90_000))]
    private static let file = "desk-notes", plain = "Note", most = 320 as CGFloat, changed = Notification.Name("claude9.desk.notes")
    /// All notes, once for all cards (main thread): with a copy each, two cards would undo what was written on the other.
    private static var book: [String: Note] = [:]
    private var notes: [String: Note] { get { DeskNote.book } set { DeskNote.book = newValue } }

    private let text = CardText.make(size: 14.5), hint = islandLabel(14.5, .regular, 0.36), when = islandLabel(11, .regular, 0.52), pick = DeskChoice("Notes", size: 11, ink: 0.66, filled: false)
    private lazy var scroll = DeskScroll(text)
    private lazy var back = IslandButton("Undo", look: .plain) { [weak self] in self?.undelete() }
    private var name: String, gone: (String, Note)?, wrote = false

    override init(_ a: [String: Any]) {
        let kept = DeskKeep.load(DeskNote.file, [String: Note].self) ?? (testMode ? DeskNote.sample : [:])
        DeskNote.book = kept
        // The same name in other letters is the same note. Without one: the note that was written on last.
        name = word(a["name"], 120).map { n in kept.keys.first { $0.lowercased() == n.lowercased() } ?? n } ?? kept.max { $0.value.edited < $1.value.edited }?.key ?? DeskNote.plain
        super.init(a)
        text.selectedTextAttributes = [.backgroundColor: petAccent.withAlphaComponent(0.45)]
        text.textStorage?.delegate = self
        text.setAccessibilityLabel("Note")
        hint.stringValue = "Write something"
        when.lineBreakMode = .byTruncatingTail
        back.isHidden = true
        add(hint, scroll, when, back, pick)             // (the words of the empty note lie under it: they take no press)
        if let more = word(a["text"], 20_000) {
            let old = notes[name]?.text ?? ""
            // Shown again with the same words: they are there already.
            if old != more, !old.hasSuffix("\n" + more) { notes[name] = Note(text: old.isEmpty ? more : old + "\n" + more, edited: Date()); save() }
        }
        text.onEdit = { [weak self] s in self?.wrote(s) }
        pick.list = { [weak self] in self?.menu() ?? [] }
        NotificationCenter.default.addObserver(self, selector: #selector(others), name: DeskNote.changed, object: nil)
        fill()
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    private func save() {
        DeskKeep.save(DeskNote.file, notes.filter { !$0.value.text.isEmpty })
        NotificationCenter.default.post(name: DeskNote.changed, object: self)
    }
    /// Another card was written on. It may show the same note. (While this one is hidden it waits.)
    @objc private func others(_ n: Notification) { if isOn, n.object as? DeskNote !== self { follow() } }
    private func follow() {
        if let g = gone, !(notes[g.0]?.text ?? "").isEmpty { gone = nil }               // there is a new one in its place
        if !(text.string as NSString).isEqual(to: notes[name]?.text ?? "") { fill() } else { state() }      // (many times quicker than != with a long text)
        onChange()
    }
    /// Without a name of its own: "Note", "Note 2".
    private static func nameless(_ n: String) -> Bool { n.range(of: "^\(plain)( \\d+)?$", options: .regularExpression) != nil }
    private func fill() { text.string = notes[name]?.text ?? ""; dress(); state() }
    private func wrote(_ s: String) {
        notes[name] = Note(text: s, edited: Date())
        gone = nil
        save(); dress(typed: true); state()
        wrote = true; onChange()
    }
    /// Which letters are new since the note was dressed last. The text itself tells: they were typed, pasted over something,
    /// dropped, or taken back in a place where the caret is not.
    private var fresh: Range<Int>?
    func textStorage(_ t: NSTextStorage, didProcessEditing what: NSTextStorageEditActions, range r: NSRange, changeInLength d: Int) {
        guard what.contains(.editedCharacters) else { return }
        guard let f = fresh else { fresh = r.lowerBound..<r.upperBound; return }
        // What was new before has moved when it stood behind this.
        fresh = min(f.lowerBound, r.lowerBound)..<max(f.upperBound >= r.upperBound - d ? f.upperBound + d : f.upperBound, r.upperBound)
    }
    /// The first line stands out when more follows, and a line in Arabic or Hebrew begins at the right. After typing only the
    /// lines with new letters are looked at, and what has its looks already is not touched: macOS lays out everything behind
    /// a change again, which takes long in a long note.
    private func dress(typed: Bool = false) {
        guard let t = text.textStorage, !text.hasMarkedText() else { return }       // not in the middle of an accent or a sign
        let words = t.string as NSString, n = words.length, head = words.lineRange(for: NSRange(location: 0, length: 0))
        let left = NSMutableParagraphStyle(), right = NSMutableParagraphStyle()
        left.lineSpacing = 3; right.lineSpacing = 3; right.alignment = .right; right.baseWritingDirection = .rightToLeft
        let plain: [NSAttributedString.Key: Any] = [.font: islandFont(14.5, .regular), .foregroundColor: white(0.92), .paragraphStyle: left]
        func line(_ at: NSRange) {
            var look = plain
            if at.location == 0, at.length < 60, at.length < n { look[.font] = islandFont(14.5, .semibold); look[.foregroundColor] = white(1) }
            if fromRight(words.substring(with: NSRange(location: at.location, length: min(at.length, 300)))) { look[.paragraphStyle] = right }
            t.enumerateAttributes(in: at) { old, part, _ in
                var old = old
                if let f = old.removeValue(forKey: .init("NSOriginalFont")) { old[.font] = f }       // a letter that the font does not have was given another
                if !NSDictionary(dictionary: old).isEqual(to: look) { t.setAttributes(look, range: part) }
            }
        }
        func lines(_ at: NSRange) { words.enumerateSubstrings(in: at, options: [.byParagraphs, .substringNotRequired]) { _, _, whole, _ in line(whole) } }
        t.beginEditing()
        if typed {
            // One letter more on both sides: a line that was cut in two, or put together with the next, has changed as well.
            if let f = fresh { let from = max(min(f.lowerBound, n) - 1, 0); lines(words.lineRange(for: NSRange(location: from, length: min(f.upperBound + 1, n) - from))) }
        } else {
            t.setAttributes(plain, range: NSRange(location: 0, length: n))
            if t.string.unicodeScalars.contains(where: { $0.value >= 0x590 && ($0.value < 0x900 || $0.value >= 0xFB1D) }) { lines(NSRange(location: 0, length: n)) }
        }
        line(head)
        t.endEditing()
        fresh = nil
        if n == 0 { text.typingAttributes = plain }
    }
    private func state() {
        let n = notes[name]
        hint.isHidden = !text.string.isEmpty
        CardLook.words(when, gone != nil ? "Deleted" : n.map { $0.text.isEmpty ? "" : "Edited " + Widget.moment($0.edited) } ?? "")
        back.isHidden = gone == nil
    }
    override var corner: String { DeskNote.nameless(name) ? "" : fitting(name, 140, CardLook.digits(11.5, .medium)) }

    private func title(_ n: String) -> String {
        guard DeskNote.nameless(n) else { return clean(n, 40) }
        let first = (notes[n]?.text ?? "").split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return first.isEmpty ? "Empty note" : clean(first, 40)
    }
    private func menu() -> [NSMenuItem] {
        let all = Set(notes.filter { !$0.value.text.isEmpty }.keys).union([name]).sorted { (notes[$0]?.edited ?? .distantFuture) > (notes[$1]?.edited ?? .distantFuture) }
        var m: [NSMenuItem] = all.prefix(300).map { n in DeskEntry(title(n), on: n == name) { [weak self] in self?.turn(to: n) } }
        m.append(.separator())
        m.append(DeskEntry("New note") { [weak self] in
            guard let self else { return }
            self.turn(to: self.notes[DeskNote.plain]?.text.isEmpty ?? true ? DeskNote.plain : (2...).lazy.map { "\(DeskNote.plain) \($0)" }.first { self.notes[$0]?.text.isEmpty ?? true }!)
        })
        if !text.string.isEmpty { m.append(DeskEntry("Delete this note") { [weak self] in self?.delete() }) }
        return m
    }
    private func turn(to n: String) {
        rest(window)
        gone = nil; name = n
        CardLook.soften(scroll)
        fill(); scroll.toTop(); onChange()
    }
    private func delete() {
        guard let n = notes.removeValue(forKey: name) else { return }
        rest(window)
        gone = (name, n)
        save(); CardLook.soften(scroll); fill(); onChange()
    }
    private func undelete() {
        guard let (n, note) = gone else { return }
        gone = nil; name = n; notes[n] = note
        save(); CardLook.soften(scroll); fill(); onChange()
    }

    /// "Edited 14:05" is yesterday's after midnight.
    override var every: Double? { 60 }
    override func tick() { let was = when.stringValue; state(); if when.stringValue != was { onChange() } }
    override func live(_ on: Bool) { let was = isOn; super.live(on); if !on { rest(window) } else if !was { follow() } }
    override func wheel(_ e: NSEvent) { scroll.wheel(e) }
    override func place(_ w: CGFloat) -> CGFloat {
        let h = scroll.fit(x: 0, y: 0, width: w, need: max(text.height(w), 62), most: DeskNote.most)
        if wrote { wrote = false; scroll.follow(text) }
        lay(hint, 0, 0, w, 20)
        state()
        let y = h + 10, pw = pick.width, ww = CardLook.width(when.stringValue, when.font!)
        pick.frame = NSRect(x: w - pw + pick.inset, y: y, width: pw, height: 22)
        lay(when, 0, y + 4, min(ww, w - pw - 6), 15)
        back.frame = NSRect(x: ww - 4, y: y - 1, width: back.width, height: 24)
        return y + 20
    }
    override var said: String { text.string.isEmpty ? "The note is empty." : text.string }
}

// MARK: - 2 to-do

final class DeskTodo: DeskBody {
    struct Item: Codable, Equatable { var id = UUID(); var text: String; var done = false; var at = Date() }
    static var sample = [Item(text: "Send the invoice to Dana"), Item(text: "Water the plants on the balcony before the weekend and move the lemon tree inside"), Item(text: "Buy bread", done: true)]
    private static let file = "desk-todo"

    /// One thing to do. The whole row ticks it off.
    private final class Row: DeskPress {
        private let host = HostView(frame: NSRect(x: 0, y: 0, width: 20, height: 20)), ring = CAShapeLayer(), disc = CAShapeLayer(), tick = CAShapeLayer()
        let label = islandLabel(13.5, .regular, 1, lines: 3), away = DeskIcon("xmark", "Remove", size: 9.5)
        private var done: Bool?, words = ""
        override init(frame: NSRect) {
            super.init(frame: frame)
            role = .checkBox
            for l in [ring, disc] { l.path = ellipse(pt(10, 10), 8.25, 8.25); l.frame = host.bounds; host.layer?.addSublayer(l) }
            ring.fillColor = nil; ring.lineWidth = 1.5; ring.strokeColor = white(0.4).cgColor; disc.fillColor = CardLook.green.cgColor
            let p = CGMutablePath(); p.move(to: pt(6.2, 10.4)); p.addLine(to: pt(8.9, 13)); p.addLine(to: pt(13.8, 7.4))
            tick.path = p; tick.fillColor = nil; tick.lineWidth = 1.9; tick.lineCap = .round; tick.lineJoin = .round; tick.strokeColor = CardLook.black.cgColor; tick.frame = host.bounds
            host.layer?.addSublayer(tick)
            for v in [host, label, away] as [NSView] { addSubview(v) }
            away.isHidden = true
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func light() { super.light(); away.isHidden = !hot; CardLook.still { ring.strokeColor = white(hot ? 0.7 : 0.4).cgColor } }
        func set(_ i: Item, _ animated: Bool) {
            guard i.done != done || i.text != words else { return }
            let first = done == nil
            done = i.done; words = i.text; tall.w = 0; name = i.text; toolTip = i.text.count > 80 ? i.text : nil
            CardLook.still { ring.isHidden = i.done; disc.isHidden = !i.done; tick.isHidden = !i.done }
            if i.done, animated, !first, CardLook.moves {
                disc.add(CardLook.springy("transform", NSValue(caTransform3D: CATransform3DTranslate(CATransform3DMakeScale(0.2, 0.2, 1), 40, 40, 0)), NSValue(caTransform3D: CATransform3DIdentity), 0.35), forKey: "pop")
                let a = CABasicAnimation(keyPath: "strokeEnd"); a.fromValue = 0; a.duration = 0.28; a.timingFunction = CAMediaTimingFunction(name: .easeOut)
                tick.add(a, forKey: "draw")
            }
            if animated, !first { CardLook.soften(label) }
            var look: [NSAttributedString.Key: Any] = [.font: label.font!, .foregroundColor: white(i.done ? 0.42 : 1)]
            if i.done { look[.strikethroughStyle] = NSUnderlineStyle.single.rawValue; look[.strikethroughColor] = white(0.42) }
            label.attributedStringValue = NSAttributedString(string: i.text, attributes: look)
        }
        override func accessibilityValue() -> Any? { done == true ? 1 : 0 }
        private var tall: (w: CGFloat, h: CGFloat) = (0, 0)
        func height(_ w: CGFloat) -> CGFloat { if tall.w != w { tall = (w, max(fitHeight(label, w - 8 - 28 - 26), 17) + 13) }; return tall.h }
        override func setFrameSize(_ s: NSSize) {
            super.setFrameSize(s)
            host.frame = NSRect(x: 7, y: 5, width: 20, height: 20)
            label.frame = NSRect(x: 34, y: 6.5, width: s.width - 34 - 26, height: s.height - 13)
            away.frame = NSRect(x: s.width - 26, y: 4.5, width: 21, height: 21)
        }
    }

    private var items: [Item], order: [UUID] = [], rows: [UUID: Row] = [:], moving = false
    private let list = FlippedView(), plus = Glyph(), field = CardField("Add something to do", size: 13.5), none = islandLabel(13, .regular, 0.66)
    private lazy var scroll = DeskScroll(list)
    private lazy var clear = IslandButton("Clear done", look: .plain) { [weak self] in self?.sweep() }
    private lazy var back = IslandButton("Undo", look: .plain) { [weak self] in self?.undo() }
    /// The list as it was before something was taken off it.
    private var before: [Item]?
    /// What is typed and not yet on the list stays when the card is closed, or brought again by Claude.
    private static var draft = ""
    private var ticked = 0

    override init(_ a: [String: Any]) {
        items = DeskKeep.load(DeskTodo.file, [Item].self) ?? (testMode ? DeskTodo.sample : [])
        super.init(a)
        // What is on the list already is not put there twice when the card is shown again.
        for t in wordList(a["add"], 1000) where !items.contains(where: { !$0.done && $0.text.lowercased() == t.lowercased() }) { items.append(Item(text: t)) }
        if a["add"] != nil { save() }
        plus.set("plus", 12, .semibold, petAccent)
        none.stringValue = "Nothing to do."
        field.staysOpen = true
        field.onReturn = { [weak self] s in self?.new(s) }
        field.onEdit = { DeskTodo.draft = $0 }; field.stringValue = DeskTodo.draft
        add(none, scroll, plus, field, clear, back)
        order = sorted; refresh(false)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    private func save() { DeskKeep.save(DeskTodo.file, items) }
    /// What is open in its own order, then what is done, the latest first.
    private var sorted: [UUID] { items.filter { !$0.done }.map(\.id) + items.filter(\.done).sorted { $0.at > $1.at }.map(\.id) }
    private var left: Int { items.filter { !$0.done }.count }
    override var corner: String { items.isEmpty ? "" : left == 0 ? "all done" : DeskNumber.count(left) + " left" }

    private func refresh(_ animated: Bool = true) {
        let now = Set(items.map(\.id))
        for (id, r) in rows where !now.contains(id) { rows[id] = nil; vanish(r) }
        order.removeAll { !now.contains($0) }
        var placed = Set(order)
        for i in items {
            let fresh = rows[i.id] == nil, r = rows[i.id] ?? Row(frame: .zero)
            if fresh {
                r.action = { [weak self] in self?.toggle(i.id) }
                r.away.action = { [weak self] in self?.remove(i.id) }
                rows[i.id] = r; list.addSubview(r)
                if animated { appear(r) }
                if placed.insert(i.id).inserted { order.append(i.id) }
            }
            r.set(i, animated)
        }
        moving = animated
        onChange()
        moving = false
    }
    /// (Several lines that were pasted are several things to do.)
    private func new(_ s: String) {
        let l = wordList(s, 1000)
        guard !l.isEmpty else { rest(window); return }
        items += l.map { Item(text: $0) }; field.stringValue = ""; DeskTodo.draft = ""; before = nil
        order = sorted
        save(); refresh()
    }
    private func toggle(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].done.toggle(); items[i].at = Date(); before = nil
        save(); refresh()
        // The tick is seen first, then the row goes to its new place: not under the pointer of who ticks off one after the other.
        ticked += 1
        let mine = ticked
        DispatchQueue.main.asyncAfter(deadline: .now() + (CardLook.moves ? 0.55 : 0)) { [weak self] in
            guard let self, self.ticked == mine, self.order != self.sorted else { return }
            self.order = self.sorted; self.refresh()
        }
    }
    private func remove(_ id: UUID) { take { $0.id == id } }
    private func sweep() { take(\.done) }
    private func take(_ which: (Item) -> Bool) {
        let old = items
        before = old; items.removeAll(where: which)
        save(); refresh()
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in if self?.before == old { self?.before = nil; self?.onChange() } }
    }
    private func undo() {
        guard let b = before else { return }
        before = nil; items = b; order = sorted
        save(); refresh()
    }

    override func live(_ on: Bool) { super.live(on); if !on { rest(window) } }
    override func wheel(_ e: NSEvent) { scroll.wheel(e) }
    override func place(_ w: CGFloat) -> CGFloat {
        var y: CGFloat = 0
        for r in order.compactMap({ rows[$0] }) {
            let h = r.height(w + 16)
            glide(r, to: NSRect(x: 0, y: y, width: w + 16, height: h), moving)
            y += h
        }
        none.isHidden = !items.isEmpty; scroll.isHidden = items.isEmpty; back.isHidden = before == nil; clear.isHidden = left == items.count || before != nil
        if items.isEmpty { lay(none, 0, 0, w, 18); y = 24 } else { y = scroll.fit(x: -8, y: -4, width: w + 16, need: y, most: 330) - 4 }
        y += 6
        let cw = !back.isHidden ? back.width : clear.isHidden ? 0 : clear.width
        plus.frame = NSRect(x: 0, y: y + 1, width: 18, height: 20)
        lay(field, 27, y + 2, w - 27 - cw, 19)
        for b in [clear, back] { b.frame = NSRect(x: w - cw + 6, y: y - 1, width: cw, height: 24) }
        return y + 22
    }
    override var said: String {
        let by = Dictionary(items.map { ($0.id, $0) }) { a, _ in a }
        return items.isEmpty ? "Nothing to do." : sorted.compactMap { by[$0] }.map { ($0.done ? "[x] " : "[ ] ") + $0.text }.joined(separator: "\n")
    }
}

// MARK: - 3 clipboard

/// What was copied since the widget was first opened. It lives in memory only and is never written down.
final class DeskClips: DeskBody {
    struct Clip: Equatable {
        enum What: Equatable { case text(String), files([URL]), picture(Data, NSPasteboard.PasteboardType, CGSize) }
        let id: Int, what: What
        var app: String?, at = Date(), small: NSImage?, letters = 0, from = ""      // (the bundle id of the app it was copied in)
        static func == (a: Clip, b: Clip) -> Bool { a.id == b.id && a.at == b.at }
    }
    enum Access { case open, asks, closed }
    struct State: Equatable { var clips: [Clip] = [], left = 0, access = Access.open }
    static var sample = State(clips: [
        Clip(id: 4, what: .text("https://en.wikipedia.org/wiki/Tadpole"), app: "Safari", at: Date().addingTimeInterval(-60)),
        Clip(id: 3, what: .text("The meeting moved to Thursday at half past two. Please bring the printed plans, the ones with the red line."), app: "Mail", at: Date().addingTimeInterval(-400)),
        Clip(id: 2, what: .text("#E0714A"), app: "Figma", at: Date().addingTimeInterval(-2000)),
        Clip(id: 1, what: .files([URL(fileURLWithPath: "/Users/Shared/Holiday plan.pdf"), URL(fileURLWithPath: "/Users/Shared/Map.png")]), app: "Finder", at: Date().addingTimeInterval(-8000)),
    ], left: 1)

    private enum Memory {
        static let lock = NSLock(), reading = NSLock()
        static var clips: [Clip] = [], seen: Int?, at: UInt64 = 0, left = 0, next = 1, free = false
        static var front: pid_t?, shut = false                 // the app in front at the last look, and whether it is a private one
        static let most = 25, bytes = 60_000_000
    }
    /// What apps mark as secret, and what they put there only for a moment or by themselves.
    fileprivate static let hidden: Set<String> = ["org.nspasteboard.ConcealedType", "com.agilebits.onepassword", "com.apple.is-sensitive"]
    private static let brief: Set<String> = ["org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType", "de.petermaurer.TransientPasteboardType", "com.typeit4me.clipping", "Pasteboard generator type"]

    private static var access: Access {
        // From macOS 15.4 on, macOS can ask the person each time an app looks at what another one copied.
        guard #available(macOS 15.4, *) else { return .open }
        switch NSPasteboard.general.accessBehavior {
        case .alwaysAllow: return .open
        case .alwaysDeny: return .closed
        default: return Memory.free ? .open : .asks
        }
    }
    /// Background thread. Reads the clipboard only when something new was put there, and only if macOS does not ask for it.
    static func look(pressed: Bool = false, at pb: NSPasteboard = .general) -> State {
        func locked<T>(_ f: () -> T) -> T { Memory.lock.lock(); defer { Memory.lock.unlock() }; return f() }
        func state() -> State { let a = access; return locked { State(clips: Memory.clips.filter { !KeptOut.has($0.from) }, left: Memory.left, access: a) } }
        // One look at a time. The list itself is not locked meanwhile: macOS's question can take a minute.
        guard Memory.reading.try() else { return state() }
        defer { Memory.reading.unlock() }
        let now = pb.changeCount
        guard access == .open || pressed else { return state() }
        let app = NSWorkspace.shared.frontmostApplication, pid = app?.processIdentifier
        var shut = false
        if let pid, case .blocked = cachedPolicy(pid) { shut = true }
        let (seen, gap, same, was) = locked { () -> (Int?, Bool, Bool, Bool) in
            defer { Memory.seen = now; Memory.at = nowNs(); Memory.front = pid; Memory.shut = shut }
            return (Memory.seen, msSince(Memory.at) > 3000, Memory.front == pid, Memory.shut)
        }
        // What was there before the widget came is not its business. (After a press it is read, to bring up macOS's question once.)
        guard pressed || (seen != nil && now != seen) else { return state() }
        // A private app is in front, or was at the last look (whoever copies there soon goes elsewhere): as if nothing had happened.
        if shut || (was && !gap) { return state() }
        let from = pb.name == .general ? KeptOut.origin(number: now) : ""
        if KeptOut.has(from) { return state() }
        // Who copied it can only be told while the card has been watching and the same app stayed in front.
        let front = gap || !same ? nil : app
        let types = Set((pb.types ?? []).map(\.rawValue))
        if !hidden.isDisjoint(with: types) { locked { Memory.left += 1 }; return state() }
        if !brief.isDisjoint(with: types) { return state() }
        let t = nowNs(), quick: Bool
        var small: NSImage?, letters = 0, hush = false, found = read(pb)
        quick = msSince(t) < 400
        // Something else was put there in the meantime, perhaps a secret: only the old one was asked about its marks. The next look takes it.
        if pb.changeCount != now { found = nil }
        switch found { case .picture(let d, _, _): small = DeskClips.small(d); case .text(let s): hush = secret(s); letters = s.count; default: break }
        locked {
            if pressed { Memory.free = quick }           // nobody answers a question that fast: macOS did not ask
            guard let w = found else { return }
            if hush { Memory.left += 1 } else { keep(w, front?.localizedName, small, letters, from) }
        }
        return state()
    }
    private static func read(_ pb: NSPasteboard) -> Clip.What? {
        if let f = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !f.isEmpty { return .files(Array(f.prefix(200))) }
        if let s = pb.string(forType: .string), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return s.utf8.count < 2_000_000 ? .text(s) : nil }
        for t in [NSPasteboard.PasteboardType.png, .tiff] {
            guard let d = pb.data(forType: t), d.count < 25_000_000, let s = CGImageSourceCreateWithData(d as CFData, nil),
                  let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any], let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { continue }
            return .picture(d, t, CGSize(width: w, height: h))
        }
        return nil
    }
    private static func keep(_ w: Clip.What, _ app: String?, _ small: NSImage?, _ letters: Int, _ from: String) {
        let id = Memory.clips.first { $0.what == w }?.id ?? Memory.next
        if id == Memory.next { Memory.next += 1 }
        Memory.clips.removeAll { $0.id == id }
        Memory.clips.insert(Clip(id: id, what: w, app: app, small: small, letters: letters, from: from), at: 0)
        if Memory.clips.count > Memory.most { Memory.clips.removeLast() }
        var sum = 0
        Memory.clips.removeAll { c in if case .picture(let d, _, _) = c.what { sum += d.count }; return sum > Memory.bytes && c.id != id }
    }

    /// The person has shut this app, and a minute has passed (until then it is only not shown): what was copied in it is not kept. Any thread.
    static func forget(_ bundle: String) { Memory.lock.lock(); Memory.clips.removeAll { $0.from == bundle }; Memory.lock.unlock() }

    /// A password, a key or a one-time code, by its looks. In doubt it counts as one: it is only not shown.
    static func secret(_ raw: String) -> Bool {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count < 5000 else { return false }
        func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        if has("-----BEGIN [A-Z ]*PRIVATE KEY") || MacMessages.holdsCode(t) { return true }
        if has("^([A-Z]{1,3}-)?\\d{4,8}$") || has("^\\d{3}[ -]\\d{3}$") { return true }                                        // a code by itself
        if has("(?i)(^|[^a-zäöü])(passwords?|passwort|kennwort|passcode|passphrase|mot de passe|contraseña|wachtwoord|api[ _-]?key|secret|token)[\"']?\\s*(:|=|is |ist |lautet )\\s*\\S") { return true }
        if has("^\\S{6}-\\S{6}-\\S{6}$") { return true }                                                                        // as macOS makes them up
        let digits = t.filter { !" -".contains($0) }
        if (13...19).contains(digits.count), digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber), luhn(digits) { return true }          // a payment card
        guard !t.contains(where: \.isWhitespace), (6...512).contains(t.count) else { return false }
        if has("^(sk|pk|rk|ghp|gho|ghs|github_pat|glpat|xox[a-z]|AKIA|ASIA|AIza|eyJ)[A-Za-z0-9_-]{12,}") { return true }        // keys of well-known services
        // An address, a path, a colour, an identifier with its dashes: not secret.
        if DeskInk.read(t) != nil || has("(?i)^(https?|ftp|mailto|file|tel)[:/]") || has("^[~/]") || has("^[^@\\s]+@[^@\\s]+\\.[A-Za-z]{2,}$") || has("(?i)^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$") { return false }
        if has("(?i)(passw|kennw|geheim|secret)"), has("\\d") { return true }                                                       // mypassword123
        // Letters, digits and one of the signs that passwords ask for, in one word: "Sommer2026!".
        if t.count <= 64, has("\\p{L}"), has("\\d"), has("[!$%^&*?#@~§]"), DeskInk.read(t) == nil, !has("[<>(){}\\[\\]=;]") { return true }
        // What nobody would think up: its small and large letters, digits and signs change all the time.
        func odd<S: StringProtocol>(_ p: S, _ least: Int, _ much: Double) -> Bool {
            let k = p.map { $0.isLowercase ? 0 : $0.isUppercase ? 1 : $0.isNumber ? 2 : 3 }, jumps = Double(zip(k, k.dropFirst()).filter { $0 != $1 }.count) / Double(max(k.count - 1, 1)), kinds = Set(k)
            return (k.count >= least && kinds.count >= 3 && jumps >= much) || (k.count >= 24 && kinds.contains(2) && kinds.count >= 2 && jumps >= 0.25)
                || (k.count >= 16 && kinds == [0, 1] && jumps >= 0.4 && p.range(of: "^[a-z]*([A-Z][a-z]+)+$", options: .regularExpression) == nil)      // (getElementsByTagName)
        }
        let parts = t.split { "-_./:,;()[]{}=&?".contains($0) }
        if parts.count > 1, parts.count < 8, odd(parts.joined(), 10, 0.6) { return true }                                     // xQ7-kP2z-9LmW
        // (iPhone17Pro is a name.)
        return parts.contains { odd($0, 7, 0.4) && $0.range(of: "^[a-z]{0,2}([A-Z][a-z]{2,})+\\d{1,4}([A-Z][a-z]+)*$", options: .regularExpression) == nil }
    }
    private static func luhn(_ s: String) -> Bool {
        s.reversed().enumerated().reduce(0) { sum, x in let d = x.element.wholeNumberValue ?? 0; return sum + (x.offset % 2 == 0 ? d : d * 2 > 9 ? d * 2 - 9 : d * 2) } % 10 == 0
    }

    // MARK: the card

    private final class Row: DeskPress {
        let glyph = Glyph(), pic = NSImageView(), dot = NSView(), title = islandLabel(12.5, .regular, 0.95, lines: 2), detail = islandLabel(11, .regular, 0.52)
        private var symbol = "", clip: Clip?, day = 0
        override init(frame: NSRect) {
            super.init(frame: frame)
            pic.imageScaling = .scaleProportionallyUpOrDown; pic.wantsLayer = true; pic.layer?.cornerRadius = 4; pic.layer?.masksToBounds = true
            dot.wantsLayer = true; dot.layer?.cornerRadius = 8
            for v in [glyph, pic, dot, title, detail] as [NSView] { addSubview(v) }
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        func set(_ c: Clip, _ today: Int) {
            guard c != clip || today != day else { return }
            clip = c; day = today
            pic.isHidden = true; dot.isHidden = true
            var more = [c.app.map { fitting($0, 130, islandFont(11, .regular)) }, Widget.moment(c.at)].compactMap { $0 }
            switch c.what {
            case .text(let s):
                let one = String(s.prefix(400)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
                title.stringValue = one; symbol = "text.alignleft"
                if s.utf8.count < 3000, one == s.trimmingCharacters(in: .whitespacesAndNewlines), one.range(of: "^(?i)https?://\\S+$", options: .regularExpression) != nil {
                    symbol = "link"
                    title.stringValue = one.replacingOccurrences(of: "^(?i)https?://(www\\.)?", with: "", options: .regularExpression)
                } else if let ink = DeskInk.read(one) { symbol = ""; dot.isHidden = false; dot.layer?.backgroundColor = ink.cgColor; dot.layer?.borderWidth = 1; dot.layer?.borderColor = white(0.25).cgColor }
                if s.utf8.count > 400 { let n = c.letters > 0 ? c.letters : s.count; if n > 400 { more.append(DeskNumber.count(n) + " characters") } }
            case .files(let f):
                title.stringValue = f.map(\.lastPathComponent).prefix(3).joined(separator: ", ")
                symbol = f.count == 1 ? "doc" : "doc.on.doc"
                if f.count > 1 { more.append(DeskNumber.count(f.count) + " files") }
            case .picture(let d, _, let size):
                title.stringValue = "Picture, \(Int(size.width)) × \(Int(size.height))"; symbol = ""
                pic.isHidden = false; pic.image = c.small ?? DeskClips.small(d)
            }
            detail.stringValue = more.joined(separator: ", ")
            glyph.set(symbol.isEmpty ? nil : symbol, 12, .medium, CardLook.solid(0.6))
            name = "Copy " + title.stringValue
        }
        /// It is on the clipboard again.
        func done() {
            pic.isHidden = true; dot.isHidden = true
            CardLook.soften(glyph)
            glyph.set("checkmark", 12, .bold, CardLook.green)
        }
        func height(_ w: CGFloat) -> CGFloat { min(fitHeight(title, w - 44), 32) + 29 }
        override func setFrameSize(_ s: NSSize) {
            super.setFrameSize(s)
            for v in [glyph, pic] as [NSView] { v.frame = NSRect(x: 7, y: 4, width: 22, height: 20) }
            dot.frame = NSRect(x: 10, y: 6, width: 16, height: 16)
            title.frame = NSRect(x: 34, y: 6, width: s.width - 40, height: s.height - 28)
            detail.frame = NSRect(x: 34, y: s.height - 21, width: s.width - 40, height: 15)
        }
    }
    private static func small(_ d: Data) -> NSImage? {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil),
              let i = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 88] as CFDictionary) else { return nil }
        return NSImage(cgImage: i, size: NSSize(width: Double(i.width) / 2, height: Double(i.height) / 2))
    }

    private let list = FlippedView(), empty = islandLabel(13, .regular, 0.66, lines: 5), note = islandLabel(11, .regular, 0.52)
    private lazy var scroll = DeskScroll(list)
    private lazy var clear = IslandButton("Clear", look: .plain) { [weak self] in self?.forget() }
    private lazy var ask = IslandButton("Start", look: .accent) { [weak self] in self?.askForIt() }
    private var rows: [Int: Row] = [:], state = State(), moving = false, known = false, asked = false, day = 0

    override init(_ a: [String: Any]) { super.init(a); ask.personOnly = true; add(empty, scroll, note, clear, ask) }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var every: Double? { 0.6 }
    override func fetch() throws -> Any? { defer { hold(self) }; return testMode ? DeskClips.sample : DeskClips.look() }
    override func show(_ found: Any?) {
        let today = Calendar.current.component(.day, from: Date())             // (a time of day needs its date tomorrow)
        guard let s = found as? State, s != state || !known || today != day else { return }
        let first = !known
        state = s; known = true; day = today
        for (id, r) in rows where !s.clips.contains(where: { $0.id == id }) { rows[id] = nil; vanish(r) }
        for c in s.clips {
            let fresh = rows[c.id] == nil, r = rows[c.id] ?? Row(frame: .zero)
            r.set(c, today)
            r.action = { [weak self] in self?.again(c) }
            if fresh { rows[c.id] = r; list.addSubview(r); if !first { appear(r) } }
        }
        switch s.access {
        case .open: empty.stringValue = "Copy something and it stays here, ready to be copied again."
        case .asks: empty.stringValue = asked ? "macOS asks every time. To let the clipboard be remembered, set Claude9 to Allow in System Settings › Privacy & Security › Paste from Other Apps."
                                              : "macOS may ask whether Claude9 can see what you copy. Say yes, and the last things you copied stay here."
        case .closed: empty.stringValue = "macOS keeps the clipboard from Claude9. You can allow it in System Settings › Privacy & Security › Paste from Other Apps."
        }
        ask.title = s.access == .closed || asked ? "Open Settings" : "Start"
        CardLook.words(note, s.left > 0 ? DeskNumber.count(s.left) + " left out: looked like a password or code" : "In memory only, never saved")
        moving = !first; onChange(); moving = false
    }
    private func askForIt() {
        guard DeskDo.may else { return }
        if state.access == .closed || asked { DeskDo.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Pasteboard")!); return }
        // macOS's question holds up whoever asks, so not the main thread.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let s = DeskClips.look(pressed: true)
            DispatchQueue.main.async { self?.asked = s.access != .open; self?.known = false; self?.show(s) }
        }
    }
    private func again(_ c: Clip) {
        rows[c.id]?.done()
        guard !testMode else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        switch c.what {
        case .text(let s): pb.setString(s, forType: .string)
        case .files(let f): pb.writeObjects(f as [NSURL])
        case .picture(let d, let t, _): pb.setData(d, forType: t)
        }
        Memory.lock.lock(); Memory.seen = pb.changeCount; Memory.lock.unlock()       // that was the person, but not something new
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            Memory.lock.lock()
            if let i = Memory.clips.firstIndex(where: { $0.id == c.id }) { var x = Memory.clips.remove(at: i); x.at = Date(); Memory.clips.insert(x, at: 0) }
            Memory.lock.unlock()
            self?.look()
        }
    }
    private func forget() {
        if testMode { DeskClips.sample = State() } else { Memory.lock.lock(); Memory.clips = []; Memory.left = 0; Memory.lock.unlock() }
        look()
    }

    override func wheel(_ e: NSEvent) { scroll.wheel(e) }
    override func place(_ w: CGFloat) -> CGFloat {
        var y: CGFloat = 0
        for r in state.clips.compactMap({ rows[$0.id] }) {
            let h = r.height(w + 16)
            glide(r, to: NSRect(x: 0, y: y, width: w + 16, height: h), moving)
            y += h
        }
        let none = state.clips.isEmpty
        scroll.isHidden = none; empty.isHidden = !none; clear.isHidden = none; ask.isHidden = !none || state.access == .open
        note.isHidden = none && state.access != .open
        if none {
            let h = fitHeight(empty, w)
            empty.frame = NSRect(x: -2, y: 0, width: w + 4, height: h); y = h + 10
            if !ask.isHidden { ask.frame = NSRect(x: 0, y: y + 2, width: ask.width, height: 28); return y + 30 }
        } else { y = scroll.fit(x: -8, y: -4, width: w + 16, need: y, most: 300) + 4 }
        let cw = clear.isHidden ? 0 : clear.width
        lay(note, 0, y + 4, w - cw, 15)
        clear.frame = NSRect(x: w - cw + 6, y: y, width: cw, height: 24)
        return y + 20
    }
    override var said: String {
        if state.clips.isEmpty { return empty.stringValue }
        return state.clips.compactMap { rows[$0.id]?.title.stringValue }.joined(separator: "\n")
    }
}

// MARK: - 4 to 6 files

/// A file, or several: a press opens it, dragging takes it along.
class DeskFile: DeskPress, NSDraggingSource {
    /// Endings of what is still being loaded.
    static let half: Set<String> = ["download", "crdownload", "part", "partial", "opdownload"]
    var urls: [URL] = [], pictures: [NSImage] = []
    private var from: NSPoint?
    override func mouseDown(with e: NSEvent) { super.mouseDown(with: e); from = down ? e.locationInWindow : nil }
    override func mouseUp(with e: NSEvent) { from = nil; super.mouseUp(with: e) }
    override func mouseDragged(with e: NSEvent) {
        guard let p = from, !urls.isEmpty, hypot(e.locationInWindow.x - p.x, e.locationInWindow.y - p.y) > 4 else { return }
        from = nil; letGo()
        let at = convert(p, from: nil)
        let all = urls.enumerated().map { i, u -> NSDraggingItem in
            let d = NSDraggingItem(pasteboardWriter: u as NSURL), k = CGFloat(min(i, 4)) * 4
            d.setDraggingFrame(NSRect(x: at.x - 20 + k, y: at.y - 20 + k, width: 40, height: 40), contents: pictures[safe: i] ?? DeskFile.icon(u, folder: false))
            return d
        }
        beginDraggingSession(with: all, event: e, source: self)
    }
    /// The app it is dropped on decides, as with a file from the Finder. Not thrown away: the Trash gets nothing from here.
    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { c == .outsideApplication ? [.copy, .move, .link, .generic] : .copy }

    /// The folder a file is in, as people say it: "Documents › Trip".
    static func place(_ u: URL) -> String {
        let home = MacFiles.home.split(separator: "/").map(String.init)
        var parts = u.deletingLastPathComponent().path.split(separator: "/").map(String.init)
        if parts.starts(with: home) {
            parts.removeFirst(home.count)
            if parts.isEmpty { return "Home folder" }
            if parts.starts(with: ["Library", "Mobile Documents"]) { parts = ["iCloud Drive"] + parts.dropFirst(3) }        // its real name says nothing
        } else if parts.first == "Volumes" || parts.starts(with: ["Users", "Shared"]) { parts.removeFirst() }
        return parts.isEmpty ? "This Mac" : parts.suffix(2).joined(separator: " › ")
    }
    /// By its kind. The file itself is not looked at, so macOS has nothing to ask about.
    static func icon(_ u: URL, folder: Bool) -> NSImage {
        let e = half.contains(u.pathExtension.lowercased()) ? u.deletingPathExtension().pathExtension : u.pathExtension
        return NSWorkspace.shared.icon(for: folder || (e.isEmpty && u.hasDirectoryPath) ? .folder : e.isEmpty ? .data : UTType(filenameExtension: e) ?? .data)
    }
}

/// A file in a list: its picture, its name, a small line, and how long ago. Under the pointer the time makes way for a
/// button that shows it in the Finder.
private final class DeskFileRow: DeskFile {
    let pic = NSImageView(), title = islandLabel(13, .medium, 1), detail = islandLabel(11, .regular, 0.52), age = islandLabel(11, .regular, 0.52)
    let find = DeskIcon("magnifyingglass", "Show in Finder")
    /// The first of a list can be larger; the others keep to its column then.
    var large = false, wide = false
    override init(frame: NSRect) {
        super.init(frame: frame)
        pic.imageScaling = .scaleProportionallyUpOrDown; age.alignment = .right; age.font = CardLook.digits(11)
        find.isHidden = true
        for v in [pic, title, detail, age, find] as [NSView] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func light() { super.light(); find.isHidden = !hot || urls.isEmpty; age.isHidden = !find.isHidden }
    func set(_ u: URL, folder: Bool, detail d: String, age a: String) {
        if urls != [u] {
            letGo()                 // the list has moved on under the pointer: what was pressed is another file now
            urls = [u]; pic.image = DeskFile.icon(u, folder: folder); pictures = pic.image.map { [$0] } ?? []
        }
        title.stringValue = u.lastPathComponent; detail.stringValue = d; age.stringValue = a
        name = "Open \(u.lastPathComponent), \(d), \(a)"; toolTip = u.lastPathComponent
        action = { DeskDo.open(u) }; find.action = { DeskDo.reveal(u) }
    }
    var height: CGFloat { large ? 58 : 40 }
    override func setFrameSize(_ s: NSSize) {
        super.setFrameSize(s)
        let k: CGFloat = large ? 42 : 27, col: CGFloat = wide ? 40 : 27, x: CGFloat = 7 + col + 10, aw = CardLook.width(age.stringValue, age.font!)
        title.font = islandFont(large ? 14.5 : 13, large ? .semibold : .medium)
        pic.frame = NSRect(x: 7 + (col - k) / 2, y: (s.height - k) / 2, width: k, height: k)
        let side: CGFloat = large ? 0 : max(aw, 24) + 6
        lay(title, x, large ? 11 : 4, s.width - x - 10 - side, 19)
        lay(detail, x, large ? 30 : 21, s.width - x - 10 - side, 15)
        age.frame = NSRect(x: s.width - 6 - aw, y: (s.height - 15) / 2, width: aw, height: 15)
        find.frame = NSRect(x: s.width - 30, y: (s.height - 24) / 2, width: 24, height: 24)
    }
}

/// The rows of both lists of files.
private final class DeskFileList: NSView {
    private(set) var rows: [DeskFileRow] = []
    override var isFlipped: Bool { true }
    func set(_ n: Int, firstLarge: Bool, _ fill: (DeskFileRow, Int) -> Void) {
        while rows.count > n { rows.removeLast().removeFromSuperview() }
        while rows.count < n { let r = DeskFileRow(frame: .zero); rows.append(r); addSubview(r) }
        for (i, r) in rows.enumerated() { r.wide = firstLarge; r.large = firstLarge && i == 0; fill(r, i) }
    }
    func fit(_ w: CGFloat) -> CGFloat {
        var y: CGFloat = 0
        for r in rows { r.frame = .zero; r.frame = NSRect(x: 0, y: y, width: w + 16, height: r.height); y += r.height }
        frame = NSRect(x: -8, y: -4, width: w + 16, height: y)
        return y - 6
    }
}

final class DeskRecent: DeskBody {
    static var sample: [MacFiles.Found] = [("Documents/Trip/Itinerary Lisbon.pdf", 240, 88_000), ("Desktop/Budget 2027 with a rather long name for a file.xlsx", 4000, 52_000), ("Pictures/Garden.heic", 90_000, 3_200_000),
                                           ("Documents/Letter to the landlord.docx", 200_000, 31_000), ("Movies/First steps.mov", 700_000, 412_000_000)]
        .map { .init(url: URL(fileURLWithPath: MacFiles.home + "/" + $0.0), date: Date().addingTimeInterval(-$0.1), size: Int64($0.2)) }
    private let list = DeskFileList(), kind: String?, ending: String?, count: Int
    private var files: [MacFiles.Found] = []
    /// As it is said of one of them, and in the corner of the card.
    private static let names = ["pdf": ("PDF", "PDF"), "image": ("picture", "Pictures"), "video": ("video", "Videos"), "music": ("music", "Music"), "document": ("document", "Documents"), "text": ("text", "Texts"),
                                "spreadsheet": ("spreadsheet", "Spreadsheets"), "presentation": ("presentation", "Presentations"), "code": ("code", "Code"), "archive": ("archive", "Archives"), "folder": ("folder", "Folders")]
    override init(_ a: [String: Any]) {
        func known(_ w: String) -> String? { MacFiles.kinds.map { $0.components(separatedBy: "/") }.first { $0.contains(w) || (w.hasSuffix("s") && $0.contains(String(w.dropLast()))) }?.first }
        // "pdf", "word documents", "psd files": a kind that is known, or else the end of a name (one that macOS knows, or with its dot).
        func bare(_ w: String) -> String { w.trimmingCharacters(in: CharacterSet(charactersIn: ".*,")) }
        let said = (word(a["kind"], 40)?.lowercased() ?? "").split(separator: " ").map(String.init).filter { !bare($0).isEmpty && known(bare($0)) != "any" }
        kind = said.lazy.compactMap { known(bare($0)) }.first
        let end = kind == nil && said.count == 1 ? bare(said[0]) : ""
        ending = end.range(of: "^[\\p{L}\\d]{1,12}$", options: .regularExpression) != nil && (said[0] != end || UTType(filenameExtension: end)?.isDynamic == false) ? end : nil
        count = whole(a["count"], 1...8) ?? 5
        super.init(a)
        add(list)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var every: Double? { 20 }
    override func fetch() throws -> Any? {
        defer { hold(self) }
        if testMode { return Array(DeskRecent.sample.prefix(count)) }
        // Apps, and folders unless they were asked for, are not what "files" means.
        let q = MacFiles.question(name: nil, kind: kind, words: nil, since: Date().addingTimeInterval(-90 * 86_400), until: nil, opened: true)
            + (kind == "folder" ? "" : " && kMDItemContentType != \"public.folder\"") + " && kMDItemContentType != \"com.apple.application-bundle\"" + (ending.map { " && kMDItemFSName == \"*.\($0)\"c" } ?? "")
        let f = try MacFiles.spotlight(q, in: [MacFiles.home], limit: count, opened: true)
        guard !f.isEmpty else { throw C9Error(ending.map { "No file that ends in .\($0) was opened in the last three months." } ?? kind.map { "No \(DeskRecent.names[$0]?.0 ?? $0) was opened in the last three months." }
            ?? "Nothing was opened in the last three months, or Spotlight is switched off.") }
        return f
    }
    override func show(_ found: Any?) {
        files = found as? [MacFiles.Found] ?? []
        list.set(files.count, firstLarge: false) { r, i in
            let f = files[i]
            r.set(f.url, folder: kind == "folder", detail: DeskFile.place(f.url), age: f.date.map { DeskTime.since($0) } ?? "")
        }
        onChange()
    }
    override var corner: String { ending.map { fitting("." + $0, 110, CardLook.digits(11.5, .medium)) } ?? kind.map { DeskRecent.names[$0]?.1 ?? $0 } ?? "" }
    override func place(_ w: CGFloat) -> CGFloat { list.fit(w) }
    override var said: String { trouble ?? files.map { f in f.url.lastPathComponent + (f.date.map { ", " + DeskTime.since($0) } ?? "") }.joined(separator: "\n") }
}

final class DeskDownloads: DeskBody {
    struct Load: Equatable { let url: URL, date: Date, size: Int64, folder: Bool }
    static var sample: [Load] = [("Boarding pass.pdf", 130, 214_000), ("Archive of the summer photos 2026.zip", 5200, 1_840_000_000), ("Installer.dmg", 88_000, 96_000_000), ("song.m4a.crdownload", 20, 3_000_000)]
        .map { .init(url: URL(fileURLWithPath: MacFiles.home + "/Downloads/" + $0.0), date: Date().addingTimeInterval(-$0.1), size: Int64($0.2), folder: false) }
    private static var folder: URL { FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: MacFiles.home + "/Downloads") }
    private let list = DeskFileList(), count: Int, none = islandLabel(13, .regular, 0.66, lines: 3)
    private lazy var open = IslandButton("Look in the folder") { [weak self] in self?.direct = true; self?.look() }
    private var files: [Load] = [], direct = false, asked = false          // asked: whether the last look was into the folder itself

    override init(_ a: [String: Any]) {
        count = whole(a["count"], 1...8) ?? 4
        super.init(a)
        none.stringValue = "Spotlight knows of no downloads. macOS may ask before Claude9 looks into the folder itself."
        open.personOnly = true          // it can bring up a question of macOS
        add(list, none, open)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var every: Double? { 4 }
    override func fetch() throws -> Any? {
        defer { hold(self) }
        if testMode { return DeskDownloads.sample.sorted { $0.date > $1.date } }
        let inside = DispatchQueue.main.sync { asked = direct; return direct }
        return inside ? try DeskDownloads.inside(DeskDownloads.folder, count) : DeskDownloads.known(DeskDownloads.folder, count)
    }
    /// What Spotlight knows. It is asked first: it tells about the folder without macOS having to ask the person.
    static func known(_ folder: URL, _ count: Int) -> [Load] {
        let by = kMDItemDateAdded as CFString, path = folder.path
        guard let q = MDQueryCreate(kCFAllocatorDefault, "kMDItemDateAdded >= $time.today(-365)" as CFString, nil, [by] as CFArray) else { return [] }
        MDQuerySetSearchScope(q, [path] as CFArray, 0)
        MDQuerySetSortOptionFlagsForAttribute(q, by, UInt32(kMDQueryReverseSortOrderFlag.rawValue))
        guard MDQueryExecute(q, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        MDQueryDisableUpdates(q)
        var out: [Load] = []
        for i in 0..<MDQueryGetResultCount(q) where out.count < count {
            guard let p = MDQueryGetResultAtIndex(q, i) else { continue }
            let m = unsafeBitCast(p, to: MDItem.self)
            guard let at = MDItemCopyAttribute(m, kMDItemPath) as? String, (at as NSString).deletingLastPathComponent == path, MacFiles.refusal(at) == nil, let d = MDItemCopyAttribute(m, by) as? Date else { continue }
            let folder = (MDItemCopyAttribute(m, kMDItemContentType) as? String) == "public.folder"
            out.append(Load(url: URL(fileURLWithPath: at, isDirectory: folder), date: d, size: (MDItemCopyAttribute(m, kMDItemFSSize) as? NSNumber)?.int64Value ?? 0, folder: folder))
        }
        return out
    }
    /// What is in the folder itself.
    static func inside(_ folder: URL, _ count: Int) throws -> [Load] {
        let keys: Set<URLResourceKey> = [.addedToDirectoryDateKey, .contentModificationDateKey, .fileSizeKey, .isDirectoryKey, .isPackageKey]
        guard let l = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles) else { throw MacFiles.noAccess(folder.appendingPathComponent("x")) }
        return Array(l.filter { MacFiles.refusal($0.path) == nil }.compactMap { u -> Load? in
            guard let v = try? u.resourceValues(forKeys: keys) else { return nil }
            return Load(url: u, date: v.addedToDirectoryDate ?? v.contentModificationDate ?? .distantPast, size: Int64(v.fileSize ?? 0), folder: v.isDirectory == true && v.isPackage != true)
        }.sorted { $0.date > $1.date }.prefix(count))
    }
    override func show(_ found: Any?) {
        if direct, !asked, !testMode { look(); return }         // the button was pressed while Spotlight was being asked
        files = Array((found as? [Load] ?? []).prefix(count))
        list.set(files.count, firstLarge: true) { r, i in
            let f = files[i], loading = DeskFile.half.contains(f.url.pathExtension.lowercased())
            let size = f.folder ? "Folder" : f.size > 0 ? MacLoad.size(f.size) : "", age = DeskTime.since(f.date)
            r.set(f.url, folder: f.folder, detail: loading ? "Still loading" : i == 0 ? [size, age].filter { !$0.isEmpty }.joined(separator: ", ") : size, age: loading || i == 0 ? "" : age)
            if loading { r.title.stringValue = f.url.deletingPathExtension().lastPathComponent }
        }
        onChange()
    }
    override func place(_ w: CGFloat) -> CGFloat {
        let empty = files.isEmpty
        list.isHidden = empty; none.isHidden = !empty; open.isHidden = !empty || direct
        guard empty else { return list.fit(w) }
        if direct { none.stringValue = "There are no downloads." }
        let h = fitHeight(none, w)
        none.frame = NSRect(x: -2, y: 0, width: w + 4, height: h)
        open.frame = NSRect(x: 0, y: h + 11, width: open.width, height: 28)
        return direct ? h : h + 39
    }
    override var said: String { trouble != nil || files.isEmpty ? trouble ?? none.stringValue : files.map { f in
        DeskFile.half.contains(f.url.pathExtension.lowercased()) ? "\(f.url.deletingPathExtension().lastPathComponent), still loading"
            : [f.url.lastPathComponent, f.folder ? "folder" : f.size > 0 ? MacLoad.size(f.size) : "", DeskTime.since(f.date)].filter { !$0.isEmpty }.joined(separator: ", ")
    }.joined(separator: "\n") }
}

final class DeskShelf: DeskBody {
    /// Where a file is. The bookmark finds it again when it was moved or renamed; the file itself is never touched.
    struct Entry: Codable, Equatable { var path: String; var mark: Data?; var added = Date() }
    struct Thing: Equatable { let entry: Entry, url: URL, there: Bool, folder: Bool, size: Int64 }
    static var sample = ["Contract.pdf", "Holiday photos", "Presentation for Monday morning.key", "logo.svg", "notes.txt"].map { Entry(path: "/Users/Shared/" + $0, mark: nil) }
    private static let file = "desk-shelf", most = 40

    /// One file: its picture and its name under it.
    private final class Tile: DeskFile {
        let pic = NSImageView(), label = islandLabel(11, .regular, 0.8, lines: 2), away = DeskIcon("xmark", "Take off the shelf", size: 8, ink: 0.9)
        override init(frame: NSRect) {
            super.init(frame: frame)
            pic.imageScaling = .scaleProportionallyUpOrDown; label.alignment = .center
            away.shades = (0.28, 0.38, 0.48); away.isHidden = true
            for v in [pic, label, away] as [NSView] { addSubview(v) }
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func light() { super.light(); away.isHidden = !hot }
        func set(_ t: Thing) {
            urls = t.there ? [t.url] : []
            pic.image = DeskFile.icon(t.url, folder: t.folder); pictures = pic.image.map { [$0] } ?? []
            pic.alphaValue = t.there ? 1 : 0.35; label.textColor = white(t.there ? 0.8 : 0.42)
            label.stringValue = t.url.lastPathComponent
            name = t.there ? "Open \(t.url.lastPathComponent)" : "\(t.url.lastPathComponent) is no longer there"; toolTip = t.there ? t.url.lastPathComponent : name
            action = { if t.there { DeskDo.open(t.url) } }
        }
        override func setFrameSize(_ s: NSSize) {
            super.setFrameSize(s)
            pic.frame = NSRect(x: (s.width - 44) / 2, y: 6, width: 44, height: 44)
            label.frame = NSRect(x: 3, y: 53, width: s.width - 6, height: s.height - 58)
            away.frame = NSRect(x: s.width - 21, y: 4, width: 17, height: 17)
        }
        func height(_ w: CGFloat) -> CGFloat { 58 + min(fitHeight(label, w - 6), 28) }
    }
    /// Takes files that are dropped anywhere on the card's middle.
    private final class Zone: NSView, WidgetHand {
        var onDrop: ([URL]) -> Void = { _ in }
        private let line = CAShapeLayer()
        var bare = true { didSet { draw() } }
        private var over = false { didSet { if over != oldValue { draw() } } }
        override var isFlipped: Bool { true }
        override init(frame: NSRect) {
            super.init(frame: frame)
            layer = CALayer(); wantsLayer = true
            line.lineWidth = 1.5; line.lineDashPattern = [5, 4]; line.lineCap = .round
            layer?.addSublayer(line)
            registerForDraggedTypes([.fileURL])
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func layout() { super.layout(); draw() }
        private func draw() {
            CardLook.still {
                line.frame = bounds
                line.path = CGPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), cornerWidth: 12, cornerHeight: 12, transform: nil)
                line.strokeColor = (over ? petAccent : white(0.26)).cgColor; line.fillColor = white(over ? 0.06 : 0).cgColor
                line.isHidden = !bare && !over
            }
        }
        private func takes(_ i: NSDraggingInfo) -> Bool {
            // Not what comes from the shelf itself.
            if let s = i.draggingSource as? NSView, s.isDescendant(of: self) { return false }
            return i.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        }
        /// One of those that the other side allows: a file that comes from the downloads can only be copied, says its card.
        private func how(_ i: NSDraggingInfo) -> NSDragOperation {
            let may = i.draggingSourceOperationMask
            return over ? [.generic, .link, .copy, .move].first(where: may.contains) ?? [] : []
        }
        override func draggingEntered(_ i: NSDraggingInfo) -> NSDragOperation { over = takes(i); return how(i) }
        override func draggingUpdated(_ i: NSDraggingInfo) -> NSDragOperation { how(i) }
        override func draggingExited(_ i: NSDraggingInfo?) { over = false }
        override func draggingEnded(_ i: NSDraggingInfo) { over = false }
        override func performDragOperation(_ i: NSDraggingInfo) -> Bool {
            let f = takes(i) ? i.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [] : []
            over = false; onDrop(f); return !f.isEmpty
        }
        // (A press beside the files goes on to the card, which is dragged by it.)
    }

    private var entries: [Entry], things: [Thing] = [], tiles: [String: Tile] = [:], moving = false, given: [String] = [], news: String?
    private let grid = FlippedView(), zone = Zone(frame: .zero), glyph = Glyph(), hint = islandLabel(12.5, .regular, 0.66), sum = islandLabel(11, .regular, 0.52)
    private lazy var scroll = DeskScroll(grid)
    private lazy var clear = IslandButton("Clear", look: .plain) { [weak self] in self?.change { $0 = [] } }
    private let all = DeskFile(frame: .zero), allLabel = islandLabel(11, .medium, 0.66), allGlyph = Glyph()

    override init(_ a: [String: Any]) {
        var known = Set<String>()
        entries = (DeskKeep.load(DeskShelf.file, [Entry].self) ?? (testMode ? DeskShelf.sample : [])).reversed().filter { known.insert($0.path).inserted }.reversed()
        super.init(a)
        given = wordList(a["files"], 1000)
        hint.stringValue = "Drop files here"; hint.alignment = .center
        glyph.set("tray.and.arrow.down", 20, .regular, CardLook.solid(0.52))
        allLabel.stringValue = "Drag all"; allGlyph.set("square.on.square", 10, .semibold, CardLook.solid(0.66))
        all.addSubview(allGlyph); all.addSubview(allLabel); all.name = "Drag all files"; all.action = {}; all.shades = (0, 0.12, 0.18); all.round = 11
        zone.onDrop = { [weak self] f in
            guard let self, !f.isEmpty else { return }
            self.take(f); self.look()
        }
        zone.addSubview(scroll); zone.addSubview(glyph); zone.addSubview(hint)
        add(zone, sum, all, clear)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    private func save() { DeskKeep.save(DeskShelf.file, entries) }
    private func take(_ f: [URL], missing: Int = 0) {
        news = missing == 1 ? "1 file was not found" : missing > 1 ? DeskNumber.count(missing) + " files were not found" : nil
        f.suffix(DeskShelf.most).forEach(put)
        let over = entries.count - DeskShelf.most
        if over > 0 { entries.removeFirst(over) }
        if over > 0 || f.count > DeskShelf.most { news = "It holds \(DeskNumber.count(DeskShelf.most)) files" }
        hint.stringValue = missing == 1 ? "That file was not found. Drop it here." : missing > 1 ? "Those files were not found. Drop them here." : "Drop files here"
        save(); count()
    }
    private func put(_ u: URL) {
        // Also the one that lay there under its old name.
        let moved = things.filter { $0.url.path == u.path }.map(\.entry.path)
        entries.removeAll { $0.path == u.path || moved.contains($0.path) }
        entries.append(Entry(path: u.path, mark: nil))
    }
    /// Seen at once; it does not wait for the next look at the files.
    private func change(_ f: (inout [Entry]) -> Void) { f(&entries); news = nil; hint.stringValue = "Drop files here"; save(); show(things) }
    /// What Claude puts there. `place` opens what ends in .key to see whether it is a secret key, and macOS could ask about its
    /// folder then, without a press. So such a file goes by its size: no presentation is that small.
    static func placed(_ p: String) -> URL? {
        guard p.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/").union(.whitespacesAndNewlines)).hasSuffix(".key") else { return try? MacFiles.place(p, .read) }
        guard let u = try? MacFiles.place(p, .new) else { return nil }
        var st = stat()
        return lstat(u.path, &st) == 0 && (st.st_mode & S_IFMT != S_IFREG || st.st_size > 20_000) ? u : nil
    }
    private func wanted(_ t: Thing) -> Bool { entries.contains { $0.path == t.entry.path } }

    override var every: Double? { 3 }
    /// Which files are still there, and where. Only names and sizes are asked for.
    override func fetch() throws -> Any? {
        defer { hold(self) }
        let new: [String] = DispatchQueue.main.sync { defer { given = [] }; return given }, found = new.compactMap(DeskShelf.placed)
        let now: [Entry] = DispatchQueue.main.sync { if !new.isEmpty { take(found, missing: new.count - found.count) }; return entries }
        if testMode { return now.map { Thing(entry: $0, url: URL(fileURLWithPath: $0.path), there: !$0.path.hasSuffix("notes.txt"), folder: ($0.path as NSString).pathExtension.isEmpty, size: 240_000) } }
        return now.map(DeskShelf.find)
    }
    static func find(_ was: Entry) -> Thing {
        var e = was, u = URL(fileURLWithPath: e.path), stale = false
        if MacFiles.exists(u) { if e.mark == nil { e.mark = try? u.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) } }
        else if let m = e.mark, let moved = try? URL(resolvingBookmarkData: m, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale) { u = moved }
        let v = try? u.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey, .isPackageKey])
        return Thing(entry: e, url: u, there: v != nil && !u.path.contains("/.Trash/"), folder: v?.isDirectory == true && v?.isPackage != true, size: Int64(v?.fileSize ?? 0))
    }
    override func show(_ found: Any?) {
        guard var t = found as? [Thing] else { return }
        // Two that have become one and the same file (renamed, then dropped again): the later one stays.
        var seen = Set<String>()
        let twice = Set(t.reversed().filter { !seen.insert($0.url.path).inserted }.map(\.entry.path))
        var other = !twice.isEmpty
        entries.removeAll { twice.contains($0.path) }
        for (i, e) in entries.enumerated() where e.mark == nil { if let m = t.first(where: { $0.entry.path == e.path })?.entry.mark { entries[i].mark = m; other = true } }
        if other { save() }
        // While the files were looked at, one may have been taken off, or put on.
        t = t.filter(wanted)
        if t.count < entries.count { DispatchQueue.main.async { [weak self] in self?.look() } }
        guard t != things || t.isEmpty else { return }
        let first = things.isEmpty && tiles.isEmpty
        things = t
        for (p, v) in tiles where !t.contains(where: { $0.entry.path == p }) { tiles[p] = nil; vanish(v) }
        for x in t {
            let p = x.entry.path, fresh = tiles[p] == nil, v = tiles[p] ?? Tile(frame: .zero)
            v.set(x)
            v.away.action = { [weak self] in self?.change { $0.removeAll { $0.path == p } } }
            if fresh { tiles[p] = v; grid.addSubview(v); if !first { appear(v) } }
        }
        let there = t.filter(\.there)
        all.urls = there.map(\.url); all.pictures = there.map { DeskFile.icon($0.url, folder: $0.folder) }
        count()
        moving = !first; onChange(); moving = false
    }
    private func count() {
        let bytes = things.filter { $0.there && !$0.folder }.reduce(Int64(0)) { $0 + $1.size }
        sum.stringValue = news ?? DeskNumber.count(things.count) + (things.count == 1 ? " file" : " files") + (bytes > 0 ? ", " + MacLoad.size(bytes) : "")
    }
    override func wheel(_ e: NSEvent) { scroll.wheel(e) }
    override func place(_ w: CGFloat) -> CGFloat {
        let none = things.isEmpty
        for v in [glyph, hint] as [NSView] { v.isHidden = !none }
        for v in [scroll, sum, clear] as [NSView] { v.isHidden = none }
        all.isHidden = all.urls.count < 2
        zone.bare = none
        guard !none else {
            zone.frame = NSRect(x: 0, y: 2, width: w, height: 104)
            glyph.frame = NSRect(x: 0, y: 24, width: w, height: 28); lay(hint, 0, 60, w, 18)
            return 106
        }
        let tw = floor((w + 12) / 3), all3 = things.compactMap { tiles[$0.entry.path] }
        var need: CGFloat = 0
        for i in stride(from: 0, to: all3.count, by: 3) {
            let row = all3[i..<min(i + 3, all3.count)], h = row.map { $0.height(tw) }.max() ?? 0
            for (k, v) in row.enumerated() { glide(v, to: NSRect(x: CGFloat(k) * tw, y: need, width: tw, height: h), moving) }
            need += h + 2
        }
        zone.frame = NSRect(x: -6, y: -4, width: w + 12, height: min(need, 280))
        scroll.fit(x: 0, y: 0, width: w + 12, need: need, most: 280)
        let y = zone.frame.maxY + 8, cw = clear.width, aw = CardLook.width(allLabel.stringValue, allLabel.font!) + 34
        lay(sum, 0, y + 4, w - cw - (all.isHidden ? 0 : aw), 15)
        clear.frame = NSRect(x: w - cw + 6, y: y, width: cw, height: 24)
        all.frame = NSRect(x: w - cw + 2 - aw, y: y + 1, width: aw, height: 22)
        allGlyph.frame = NSRect(x: 8, y: 3, width: 16, height: 16); lay(allLabel, 28, 3.5, aw - 34, 15)
        return y + 20
    }
    override var said: String {
        let all = things.isEmpty ? ["The shelf is empty. Drop files on it."] : things.map { $0.url.lastPathComponent + ($0.there ? "" : " (no longer there)") }
        return (all + [news].compactMap { $0 }).joined(separator: "\n")
    }
}

// MARK: - 7 calculator

/// Works out what was typed, with all its digits. What the person writes never reaches anything that runs code.
struct DeskSum {
    enum Part: Equatable { case number(Decimal), sign(Character) }
    private let p: [Part]
    private var i = 0, depth = 0
    private init(_ p: [Part]) { self.p = p }

    /// nil: there is nothing to work out yet. What hangs loose at the end does not count, what is still open is closed.
    static func value(_ parts: [Part]) throws -> Decimal? {
        var q = parts
        while case .sign(let c)? = q.last, c != ")", c != "%" { q.removeLast() }
        guard !q.isEmpty else { return nil }
        var s = DeskSum(q)
        let v = try s.sum()
        guard s.i == q.count else { throw C9Error("A bracket is missing.") }
        return v
    }
    /// "12*(3+4)", "what is 15% of 80", "1.200,50 € x 3". nil: there is more in it than numbers and signs.
    static func read(_ text: String, as who: Locale? = nil) -> [Part]? {
        var t = DeskNumber.plain(text).lowercased().replacingOccurrences(of: "^\\s*(what is|what's|how much is|calculate|compute|work out|wie ?viel ist|was ist|berechne|combien font|calcule|cuánto es|calcula|quanto fa|calcola)\\s+", with: "", options: .regularExpression)
        for (w, s) in [("**", "^"), (" of ", "*"), (" von ", "*"), (" de ", "*"), (" plus ", "+"), (" minus ", "-"), (" times ", "*"), (" mal ", "*"), (" divided by ", "/"), (" geteilt durch ", "/"), ("percent", "%"), ("prozent", "%"), ("sqrt", "√")] { t = t.replacingOccurrences(of: w, with: s) }
        let c = Array(t)
        let same: [Character: Character] = ["+": "+", "-": "−", "−": "−", "–": "−", "*": "×", "x": "×", "×": "×", "·": "×", "/": "÷", "÷": "÷", ":": "÷", "^": "^", "√": "√", "(": "(", "[": "(", ")": ")", "]": ")", "%": "%"]
        var out: [Part] = [], i = 0
        while i < c.count, out.count < 400 {
            if c[i].isNumber || ((c[i] == "." || c[i] == ",") && i + 1 < c.count && c[i + 1].isNumber) {
                var j = i
                while j < c.count, c[j].isNumber || (".,'’\u{A0}\u{202F}".contains(c[j]) && j + 1 < c.count && c[j + 1].isNumber) { j += 1 }
                guard let n = DeskNumber.read(String(c[i..<j]), as: who) else { return nil }
                out.append(.number(n)); i = j
            } else if let s = same[c[i]] { out.append(.sign(s)); i += 1 }
            else if c[i].isWhitespace || c[i].isCurrencySymbol || c[i] == "=" || c[i] == "?" { i += 1 }
            else { return nil }
        }
        return out.isEmpty ? nil : out
    }

    private var sign: Character? { if i < p.count, case .sign(let c) = p[i] { return c }; return nil }
    private mutating func sum() throws -> Decimal {
        var v = try product().0
        while let c = sign, c == "+" || c == "−" {
            i += 1
            let (r, percent) = try product()
            v = try DeskSum.work(v, c, percent ? DeskSum.work(v, "×", r) : r)           // 200 + 10 % is 220
        }
        return v
    }
    /// The second value says that it was nothing but a percentage.
    private mutating func product() throws -> (Decimal, Bool) {
        var v = try signed(), alone = p[i - 1] == .sign("%")
        while i < p.count {
            if let c = sign {
                if c == "×" || c == "÷" { i += 1; v = try DeskSum.work(v, c, signed()) } else if c == "(" || c == "√" { v = try DeskSum.work(v, "×", signed()) } else { break }
            } else { v = try DeskSum.work(v, "×", signed()) }                             // 2(3 + 4)
            alone = false
        }
        return (v, alone)
    }
    private mutating func signed() throws -> Decimal {
        depth += 1; defer { depth -= 1 }
        guard depth < 100 else { throw C9Error("Too many brackets.") }
        if sign == "−" { i += 1; return -(try signed()) }
        if sign == "+" { i += 1; return try signed() }
        if sign == "√" { i += 1; return try DeskSum.raise(signed(), 0.5) }
        var v = try atom()
        while sign == "%" { i += 1; v = try DeskSum.work(v, "÷", 100) }
        guard sign == "^" else { return v }
        i += 1
        return try DeskSum.raise(v, signed())
    }
    private mutating func atom() throws -> Decimal {
        guard i < p.count else { throw C9Error("Something is missing at the end.") }
        if case .number(let n) = p[i] { i += 1; return n }
        guard sign == "(" else { throw C9Error("A number is missing.") }
        i += 1
        let v = try sum()
        if i < p.count { guard sign == ")" else { throw C9Error("A bracket is missing.") }; i += 1 }
        return v
    }
    static func work(_ a: Decimal, _ c: Character, _ b: Decimal) throws -> Decimal {
        var r = Decimal(), x = a, y = b
        switch c {
        case "+": NSDecimalAdd(&r, &x, &y, .plain)
        case "−": NSDecimalSubtract(&r, &x, &y, .plain)
        case "×":
            guard a != 0, b != 0 else { return 0 }
            try fits(size(a) + size(b))
            NSDecimalMultiply(&r, &x, &y, .plain)
        default:
            guard b != 0 else { throw C9Error("Nothing can be divided by 0.") }
            guard a != 0 else { return 0 }
            try fits(size(a) - size(b))
            // Not NSDecimalDivide: with a long divisor it gives wrong digits, at times from the fifth one on. Here every
            // round adds the fifteen digits that a Double has, worked out from what is still left over.
            var left = a
            for _ in 0..<6 where left != 0 {
                guard let more = decimal(double(left) / double(b), 16) else { break }          // smaller than anything it can hold
                r += more
                var back = Decimal(); NSDecimalMultiply(&back, &r, &y, .plain); left = a - back
            }
        }
        guard !r.isNaN else { throw C9Error("That number is too large.") }
        if r != 0 { try fits(size(r)) }
        return r
    }
    /// Far outside of what it can hold, Decimal gives wrong numbers and says nothing. So the size is looked at first.
    private static func fits(_ size: Double) throws {
        if size > 120 { throw C9Error("That number is too large.") }
        if size < -100.001 { throw C9Error("That number is too small.") }
    }
    private static func double(_ d: Decimal) -> Double { NSDecimalNumber(decimal: d).doubleValue }
    private static func size(_ d: Decimal) -> Double { log10(abs(double(d))) }
    private static func decimal(_ v: Double, _ digits: Int) -> Decimal? {
        v.isFinite ? Decimal(string: String(format: "%.\(digits - 1)e", v), locale: DeskNumber.posix).flatMap { $0.isNaN ? nil : $0 } : nil
    }
    private static func raise(_ b: Decimal, _ e: Decimal) throws -> Decimal {
        let n = double(e)
        guard b != 0 else { return n == 0 ? 1 : n < 0 ? try work(1, "÷", 0) : 0 }
        try fits(size(b) * n)
        if n == n.rounded(), abs(n) <= 10_000 {
            if n < 0 { return size(b) < 0 ? try raise(work(1, "÷", b), -e) : try work(1, "÷", raise(b, -e)) }
            var r = Decimal(1), x = b, k = Int(n)
            while k > 0 {
                if k & 1 == 1 { r = try work(r, "×", x) }
                k >>= 1
                if k > 0 { x = try work(x, "×", x) }
            }
            return r
        }
        // Not a whole power: as many digits as the processor has. What comes out round loses the noise at its end.
        let v = pow(double(b), n)
        guard !v.isNaN else { throw C9Error("That has no answer among ordinary numbers.") }
        guard let near = decimal(v, 15), let exact = decimal(v, 17) else { throw C9Error("That number is too large.") }
        return "\(abs(near).significand)".count <= 12 ? near : exact
    }
}

final class DeskCalculator: DeskBody {
    struct Past: Codable, Equatable { var sum: String; var value: String }
    static var sample = [Past(sum: "18.50 + 24 + 7.90", value: "50.4"), Past(sum: "50.4 + 15%", value: "57.96")]
    private enum Bit: Equatable { case typed(String), value(Decimal), sign(Character) }
    private static let file = "desk-calculator", posix = DeskNumber.posix
    /// A result, with as many digits as fit on the card.
    private static func write(_ v: Decimal) -> String { DeskNumber.text(v, digits: 15, full: 18) }

    private final class Key: DeskPress {
        private let label = islandLabel(19, .medium, 1), glyph = Glyph(), strong: Bool
        init(_ title: String, _ symbol: String?, _ name: String, look: Int) {
            strong = look == 2
            super.init(frame: .zero)
            self.name = name
            label.font = CardLook.digits(19, .medium); label.stringValue = title; label.alignment = .center
            glyph.set(symbol, look == 2 ? 17 : 14.5, .semibold, look == 2 ? CardLook.black : .white)
            shades = look == 0 ? (0.10, 0.17, 0.28) : (0.19, 0.26, 0.36)
            addSubview(label); addSubview(glyph)
            light()
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func light() {
            guard strong else { super.light(); return }
            layer?.backgroundColor = (down ? petAccent.blended(withFraction: 0.18, of: .black)! : hot ? petAccent.blended(withFraction: 0.12, of: .white)! : petAccent).cgColor
        }
        /// It was struck on the keyboard.
        func flash() {
            guard CardLook.moves, let l = layer else { return }
            let a = CABasicAnimation(keyPath: "backgroundColor"); a.fromValue = strong ? petAccent.blended(withFraction: 0.3, of: .white)!.cgColor : white(shades.2).cgColor; a.duration = 0.25
            l.add(a, forKey: "flash")
        }
        override func setFrameSize(_ s: NSSize) {
            super.setFrameSize(s)
            round = s.height / 2
            label.frame = NSRect(x: 0, y: ((s.height - 24) / 2).rounded() - 0.5, width: s.width, height: 24); glyph.frame = bounds
        }
    }
    /// The number: a click gives it the keyboard.
    private final class Pad: DeskPress {
        var onKey: (NSEvent) -> Bool = { _ in false }, onCopy: () -> Void = {}, onPaste: () -> Void = {}
        let big = islandLabel(38, .semibold, 1), caret = CALayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            shades = (0, 0, 0); role = .textField
            big.alignment = .right; big.lineBreakMode = .byTruncatingHead
            addSubview(big)
            caret.backgroundColor = petAccent.cgColor; caret.cornerRadius = 1; caret.isHidden = true
            layer?.addSublayer(caret)
            action = { [weak self] in guard let self else { return }; CardKeys.take(self.window); self.window?.makeFirstResponder(self) }
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override var acceptsFirstResponder: Bool { true }
        private func show(_ on: Bool) {
            CardLook.still { caret.isHidden = !on }
            caret.removeAllAnimations()
            guard on, CardLook.moves else { return }
            let a = CAKeyframeAnimation(keyPath: "opacity"); a.values = [1, 1, 0, 0]; a.keyTimes = [0, 0.5, 0.6, 1]; a.duration = 1.06; a.repeatCount = .infinity
            caret.add(a, forKey: "blink")
        }
        override func becomeFirstResponder() -> Bool { show(true); return true }
        override func resignFirstResponder() -> Bool { show(false); return true }
        override func keyDown(with e: NSEvent) {
            if e.keyCode == 53 { rest(window) } else if e.modifierFlags.intersection([.command, .control]).isEmpty, onKey(e) {} else { super.keyDown(with: e) }
        }
        @objc func copy(_ s: Any?) { onCopy() }
        @objc func paste(_ s: Any?) { onPaste() }
        override func accessibilityValue() -> Any? { big.stringValue }
        override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); CardLook.still { caret.frame = CGRect(x: s.width + 1.5, y: 8, width: 2, height: s.height - 14) } }
    }

    private let pad = Pad(frame: .zero), soon = islandLabel(12.5, .regular, 0.52, lines: 1), keys: [(Character, Key)]
    private var bits: [Bit] = [], fresh = false, wrong: String?, past: [Past], tape: [DeskPress] = [], moving = false

    override init(_ a: [String: Any]) {
        past = DeskKeep.load(DeskCalculator.file, [Past].self) ?? (testMode ? DeskCalculator.sample : [])
        keys = [("c", "C", nil, "Clear", 1), ("b", "( )", nil, "Brackets", 1), ("%", "", "percent", "Percent", 1), ("÷", "", "divide", "Divided by", 1),
                ("7", "7", nil, "7", 0), ("8", "8", nil, "8", 0), ("9", "9", nil, "9", 0), ("×", "", "multiply", "Times", 1),
                ("4", "4", nil, "4", 0), ("5", "5", nil, "5", 0), ("6", "6", nil, "6", 0), ("−", "", "minus", "Minus", 1),
                ("1", "1", nil, "1", 0), ("2", "2", nil, "2", 0), ("3", "3", nil, "3", 0), ("+", "", "plus", "Plus", 1),
                ("0", "0", nil, "0", 0), (".", DeskNumber.point, nil, "Point", 0), ("<", "", "delete.left", "Delete", 0), ("=", "", "equal", "Equals", 2)]
            .map { (k: Character, t: String, s: String?, n: String, l: Int) in (k, Key(DeskNumber.own(t), s, n, look: l)) }
        super.init(a)
        soon.alignment = .right; soon.lineBreakMode = .byTruncatingHead
        pad.name = "Calculation"; pad.toolTip = "Click to type"
        pad.onKey = { [weak self] e in self?.typed(e) ?? false }
        pad.onCopy = { [weak self] in guard let self, let v = try? DeskSum.value(self.parts(self.bits)) else { return }; DeskDo.copy(DeskNumber.bare(v)) }
        pad.onPaste = { [weak self] in if !testMode { self?.paste(NSPasteboard.general.string(forType: .string) ?? "") } }
        add(pad, soon)
        for (k, v) in keys { v.action = { [weak self] in self?.press(k) }; addSubview(v) }
        if let e = word(a["expression"], 400) {
            if let p = DeskSum.read(e, as: DeskNumber.claude) { take(p); press("=") } else { wrong = "That is nothing to work out." }
        }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var wish: CGFloat { 276 }

    // MARK: what is typed

    private func parts(_ b: [Bit]) -> [DeskSum.Part] {
        b.map { x in
            switch x {
            case .typed(let t): return .number(Decimal(string: t.hasSuffix(".") ? String(t.dropLast()) : t, locale: DeskCalculator.posix) ?? 0)
            case .value(let v): return .number(v)
            case .sign(let c): return .sign(c)
            }
        }
    }
    /// It ends with something that has a value.
    private var full: Bool {
        switch bits.last { case nil: return false; case .sign(let c)?: return c == ")" || c == "%"; default: return true }
    }
    private func text(_ b: [Bit]) -> String {
        var s = ""
        for (i, x) in b.enumerated() {
            switch x {
            case .typed(let t):
                let p = t.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                s += DeskNumber.whole(p[0]) + (p.count > 1 ? DeskNumber.point + DeskNumber.own(p[1]) : "")
            case .value(let v):
                let t = DeskCalculator.write(v)
                s += v < 0 && b[safe: i + 1] == .sign("^") ? "(\(t))" : t
            case .sign(let c):
                let first: Bool
                switch i == 0 ? nil : b[i - 1] { case nil: first = true; case .sign(let l)?: first = l != ")" && l != "%"; default: first = false }
                s += "()%^√".contains(c) || first ? String(c) : " \(c) "
            }
        }
        return s
    }
    func press(_ k: Character) {
        wrong = nil
        var bound = false
        func close() { if case .typed(let t)? = bits.last, t.hasSuffix(".") { bits[bits.count - 1] = .typed(String(t.dropLast())) } }
        switch k {
        case "0"..."9", ".":
            if fresh { bits = [] }
            if case .typed(var t)? = bits.last {
                if k == "." { if !t.contains(".") { t += "." } } else if t == "0" { t = String(k) } else if t.count < 24 { t.append(k) }
                bits[bits.count - 1] = .typed(t)
            } else {
                if full { bits.append(.sign("×")) }
                bits.append(.typed(k == "." ? "0." : String(k)))
            }
        case "+", "−", "×", "÷", "^":
            close()
            if full { bits.append(.sign(k)) }
            else if k == "−", bits.isEmpty || [.sign("("), .sign("×"), .sign("÷"), .sign("^")].contains(bits.last!) { bits.append(.sign(k)) }
            else {
                // Another sign instead of the last one.
                while case .sign(let c)? = bits.last, c != "(", !full { bits.removeLast() }
                if full { bits.append(.sign(k)) }
            }
        case "%": close(); if full { bits.append(.sign("%")) }
        case "(", ")", "b":
            close()
            if fresh, k != ")" { bits = [] }
            let open = bits.filter { $0 == .sign("(") }.count - bits.filter { $0 == .sign(")") }.count
            if k != "(", open > 0, full { bits.append(.sign(")")) } else if k != ")" { if full { bits.append(.sign("×")) }; bits.append(.sign("(")) }
        case "<":
            if fresh { bits = [] } else if case .typed(let t)? = bits.last, t.count > 1 { bits[bits.count - 1] = .typed(String(t.dropLast())) } else { _ = bits.popLast() }
        case "c":
            if bits.isEmpty { past = []; DeskKeep.save(DeskCalculator.file, past); bound = true }
            bits = []
        case "=":
            close()
            do {
                guard let v = try DeskSum.value(parts(bits)) else { break }
                while case .sign(let c)? = bits.last, c != ")", c != "%" { bits.removeLast() }
                // A number alone is no sum. It stays, and the next digit begins a new one.
                guard bits.count > 1 else { fresh = true; refresh(); return }
                let open = bits.filter { $0 == .sign("(") }.count - bits.filter { $0 == .sign(")") }.count
                bits += Array(repeating: .sign(")"), count: max(open, 0))
                past = Array((past + [Past(sum: text(bits), value: "\(v)")]).suffix(20))
                DeskKeep.save(DeskCalculator.file, past)
                bits = [.value(v)]; bound = true
                fresh = true; refresh(bound); return
            } catch { wrong = (error as? C9Error)?.msg }
        default: return
        }
        fresh = false
        refresh(bound)
    }
    private func typed(_ e: NSEvent) -> Bool {
        var k: Character
        switch e.keyCode {
        case 36, 76: k = "="
        case 51, 117: k = "<"
        case 71: k = "c"
        default:
            guard let c = e.characters.map({ DeskNumber.plain($0).lowercased() })?.first else { return false }
            k = ["*": "×", "x": "×", "·": "×", "/": "÷", ":": "÷", "-": "−", "–": "−", ",": ".", "[": "(", "]": ")"][c] ?? c
        }
        guard "0123456789.+−×÷^%()=<c".contains(k) else { return false }
        keys.first { $0.0 == k || ($0.0 == "b" && "()".contains(k)) }?.1.flash()
        press(k)
        return true
    }
    /// Takes in a whole calculation, or a number.
    private func take(_ p: [DeskSum.Part]) {
        let signFirst: Bool
        switch p.first { case .sign(let c)?: signFirst = "+−×÷^%)".contains(c); default: signFirst = false }
        if fresh, !signFirst { bits = [] }
        if full, !signFirst { bits.append(.sign("×")) }
        bits += p.map { x in switch x { case .number(let n): return .value(n); case .sign(let c): return .sign(c) } }
        fresh = false; wrong = nil
        refresh()
    }

    private func paste(_ s: String) { if s.count < 2000, let p = DeskSum.read(s) { take(p) } else { NSSound.beep() } }

    // MARK: what is seen

    private func refresh(_ bound: Bool = false) {
        pad.big.stringValue = bits.isEmpty ? DeskNumber.own("0") : DeskNumber.order(text(bits))
        let simple = bits.count < 2 || bits == [.sign("("), bits[1]]
        let v = simple ? nil : try? DeskSum.value(parts(bits))
        soon.stringValue = wrong ?? v.map { DeskNumber.order("= " + DeskCalculator.write($0)) } ?? ""
        soon.textColor = wrong != nil ? CardLook.red : white(0.66)
        if bound || tape.isEmpty { roll(bound) }
        moving = bound; onChange(); moving = false
    }
    /// The last three lines of the tape. A press takes the result into what is typed now.
    private func roll(_ animated: Bool) {
        tape.forEach { $0.removeFromSuperview() }
        tape = past.suffix(3).map { p in
            let r = DeskPress(frame: .zero), l = islandLabel(12, .regular, 0.52), v = Decimal(string: p.value, locale: DeskCalculator.posix) ?? 0
            let result = DeskCalculator.write(v), all = DeskNumber.order(p.sum + " = " + result)
            let t = NSMutableAttributedString(string: all, attributes: [.font: CardLook.digits(12), .foregroundColor: white(0.52)])
            t.addAttributes([.font: CardLook.digits(12, .medium), .foregroundColor: white(0.8)], range: (all as NSString).range(of: result, options: .backwards))
            let q = NSMutableParagraphStyle(); q.alignment = .right; q.lineBreakMode = .byTruncatingHead
            t.addAttribute(.paragraphStyle, value: q, range: NSRange(location: 0, length: t.length))
            l.attributedStringValue = t
            r.name = "Use " + result; r.addSubview(l); r.round = 6
            r.action = { [weak self] in
                guard let self else { return }
                if self.fresh || self.full { self.bits = [] }
                self.bits.append(.value(v)); self.fresh = false; self.wrong = nil; self.refresh()
            }
            addSubview(r)
            return r
        }
        if animated, let r = tape.last { appear(r); CardLook.soften(pad.big) }
    }
    override func live(_ on: Bool) { super.live(on); if !on { rest(window) } }
    override func place(_ w: CGFloat) -> CGFloat {
        var y: CGFloat = 0
        for r in tape {
            r.frame = NSRect(x: -7, y: y, width: w + 14, height: 20)
            if let l = r.subviews.first { l.frame = NSRect(x: 5, y: 2, width: w + 4, height: 16) }
            y += 20
        }
        if !tape.isEmpty { y += 3 }
        if moving, CardLook.moves, let l = tape.last?.layer { l.add(CardLook.springy("transform.translation.y", 20, 0, 0.4), forKey: "up") }
        var size: CGFloat = 38
        // A sum that is still being typed may lose its beginning; a number is always shown whole.
        while size > (bits.count > 1 ? 19 : 10), CardLook.width(pad.big.stringValue, CardLook.digits(size, .semibold)) > w { size -= 1 }
        pad.big.font = CardLook.digits(size, .semibold)
        pad.frame = NSRect(x: 0, y: y, width: w, height: 46)
        let h = ceil(size * 1.22)
        pad.big.frame = NSRect(x: -2, y: 46 - h - 1, width: w + 4, height: h)
        y += 47
        lay(soon, 0, y, w, 17)
        y += 27
        let gap: CGFloat = 8, kw = floor((w - gap * 3) / 4), kh: CGFloat = 40
        for (i, k) in keys.enumerated() { k.1.frame = NSRect(x: CGFloat(i % 4) * (kw + gap), y: y + CGFloat(i / 4) * (kh + gap), width: kw, height: kh) }
        return y + 5 * kh + 4 * gap
    }
    override var said: String {
        // The result on show is the last line of the tape already.
        var bound = false
        if fresh, bits.count == 1, case .value(let v)? = bits.first { bound = past.last?.value == "\(v)" }
        let now = bits.isEmpty || bound ? [] : [pad.big.stringValue + (soon.stringValue.isEmpty || wrong != nil ? "" : " " + soon.stringValue)]
        let all = past.suffix(3).map { DeskNumber.order("\($0.sum) = \(DeskCalculator.write(Decimal(string: $0.value, locale: DeskCalculator.posix) ?? 0))") } + now
        return all.isEmpty ? "Nothing worked out yet." : all.joined(separator: "\n")
    }
}

// MARK: - 8 units, 9 currency

/// A wish in words, taken apart into its numbers and its words: "how many cm in 5 ft 3 in", "1 1/2 cups", "€1'200.50 to
/// yen", "minus five", "two and a half miles".
enum DeskTok: Equatable {
    case num(Decimal), word(String)

    static func split(_ text: String) -> [DeskTok] {
        var t = DeskNumber.plain(text)
        for (a, b) in [("′", "'"), ("’", "'"), ("″", "\""), ("''", "\""), ("”", "\""), ("^2", "²"), ("^3", "³"), ("º", "°")] { t = t.replacingOccurrences(of: a, with: b) }
        let c = Array(t.prefix(300)), halves: [Character: Decimal] = ["½": 0.5, "¼": 0.25, "¾": 0.75]
        var out: [DeskTok] = [], i = 0
        func digit(_ k: Int) -> Bool { c[safe: k].map { $0.isASCII && $0.isNumber } ?? false }
        func add(_ part: Decimal) { if case .num(let n)? = out.last { out[out.count - 1] = .num(n + part) } else { out.append(.num(part)) } }
        while i < c.count {
            let ch = c[i]
            if let h = halves[ch] { add(h); i += 1 }
            else if digit(i) || ((ch == "." || ch == ",") && digit(i + 1)) || ("-−".contains(ch) && (i == 0 || c[i - 1].isWhitespace) && (digit(i + 1) || c[safe: i + 1] == ".")) {
                var j = i + 1
                // Three digits after a mark or a narrow space still belong to the number.
                func group(_ k: Int) -> Bool { digit(k + 1) && digit(k + 2) && digit(k + 3) && !digit(k + 4) }
                while digit(j) || (j < c.count && ((".,".contains(c[j]) && digit(j + 1)) || (" '\u{A0}\u{202F}".contains(c[j]) && group(j) && digit(j - 1)))) { j += 1 }
                guard var n = DeskNumber.read(String(c[i..<j]).replacingOccurrences(of: "'", with: "")) else { out.append(.word(String(c[i..<j]))); i = j; continue }
                func until(_ k: Int) -> Int { var k = k; while digit(k) { k += 1 }; return k }
                if c[safe: j] == "/", digit(j + 1) {                                        // 1/2, or 1 1/2
                    let k = until(j + 1)
                    if let d = DeskNumber.read(String(c[(j + 1)..<k])), d != 0 { j = k; if case .num? = out.last { add(n / d); i = j; continue }; n /= d }
                } else if let e = c[safe: j], "eE".contains(e) {                             // 1e3
                    let s = c[safe: j + 1].map { "+-−".contains($0) } ?? false, from = j + (s ? 2 : 1), k = until(from)
                    if k > from, k - from < 3, !(c[safe: k]?.isLetter ?? false), let p = Int(String(c[from..<k])), p <= 30 { n = Decimal(sign: n.sign, exponent: s && c[j + 1] != "+" ? -p : p, significand: abs(n)); j = k }
                }
                out.append(.num(n)); i = j
            } else if ch == "'" || ch == "\"" || ch.isCurrencySymbol { out.append(.word(String(ch))); i += 1 }
            else if ch.isLetter || ch == "°" || ch == "µ" {
                var j = i + 1
                while j < c.count, c[j].isLetter || "°²³/".contains(c[j]) || (digit(j) && !digit(j + 1) && "23".contains(c[j])) { j += 1 }
                out.append(.word(String(c[i..<j]))); i = j
            } else { i += 1 }
        }
        return spelled(out)
    }

    /// 0 to 999 as they are written in words, in English and in the person's language, without what stands between them:
    /// "twentyfive", "fünfundzwanzig".
    private static let words: [String: Int] = {
        var out: [String: Int] = [:]
        for l in Set(["en", Locale.current.language.languageCode?.identifier ?? "en"]) {
            let f = NumberFormatter(); f.locale = Locale(identifier: l); f.numberStyle = .spellOut
            for n in 0..<1000 { if let s = f.string(from: NSNumber(value: n)) { out[s.lowercased().filter(\.isLetter)] = n } }
        }
        // These are other things as well: a cent, an ounce of a cent, "in", and "one" of something needs no number.
        for w in ["cent", "un", "une", "um", "uma", "uno", "una", "ein", "eine", "en", "een", "et", "e"] { out[w] = nil }
        return out
    }()
    private static let parts: [String: Decimal] = ["half": 0.5, "halb": 0.5, "halbe": 0.5, "halben": 0.5, "halber": 0.5, "halbes": 0.5, "einhalb": 0.5, "demi": 0.5, "demie": 0.5, "medio": 0.5, "media": 0.5, "mezzo": 0.5, "mezza": 0.5, "quarter": 0.25, "viertel": 0.25, "dreiviertel": 0.75]
    private static let whole: [String: Decimal] = ["eineinhalb": 1.5, "anderthalb": 1.5, "zweieinhalb": 2.5, "dreieinhalb": 3.5]
    private static let times: [String: Decimal] = ["dozen": 12, "dutzend": 12, "hundred": 100, "hundert": 100, "thousand": 1e3, "tausend": 1e3, "lakh": 1e5, "crore": 1e7, "million": 1e6, "millions": 1e6, "millionen": 1e6, "millones": 1e6, "milioni": 1e6, "billion": 1e9, "billions": 1e9,
                                                   "milliard": 1e9, "milliards": 1e9, "milliarde": 1e9, "milliarden": 1e9, "miliardi": 1e9, "trillion": 1e12, "billionen": 1e12]
    private static func spelled(_ t: [DeskTok]) -> [DeskTok] {
        var out: [DeskTok] = [], k = 0, minus = false
        func word(_ i: Int) -> String? { if case .word(let w)? = t[safe: i] { return w.lowercased() }; return nil }
        func put(_ n: Decimal) { out.append(.num(minus ? -n : n)); minus = false }
        /// "Two and a half", "1 and 1/2": the words between do not count.
        func add(_ p: Decimal) {
            var o = out
            while case .word(let x)? = o.last, ["and", "a", "und", "et", "y", "e", "ein", "eine"].contains(x.lowercased()) { o.removeLast() }
            if case .num(let n)? = o.last, n == n.whole { o[o.count - 1] = .num(n < 0 ? n - p : n + p); out = o } else { put(p) }
        }
        while k < t.count {
            guard let w = word(k) else {
                if case .num(let n) = t[k] { if n > 0, n < 1, !minus { add(n) } else { put(n) } }
                k += 1; continue
            }
            if let p = parts[w] { add(p); k += 1; continue }
            if w == "quarters", case .num(let n)? = out.last { out[out.count - 1] = .num(n / 4); k += 1; continue }
            if let v = whole[w] { put(v); k += 1; continue }
            if let m = times[w] { if case .num(let n)? = out.last { out[out.count - 1] = .num(n * m) } else { put(m) }; k += 1; continue }
            if ["minus", "negative", "moins", "menos", "meno"].contains(w), k + 1 < t.count { minus = true; k += 1; continue }
            // The longest run of words that is a number: "one hundred and twenty five".
            var run = "", used = 0, best: (Int, Int)?
            while used < 7, let x = word(k + used) { used += 1; if x != "and" || used == 1 { run += x }; if let n = DeskTok.words[run], x != "and" { best = (n, used) } }
            if let (n, l) = best { put(Decimal(n)); k += l } else { minus = false; out.append(t[k]); k += 1 }
        }
        return out
    }
}
private extension Decimal { var whole: Decimal { var r = Decimal(), x = self; NSDecimalRound(&r, &x, 0, .plain); return r } }

/// A large number to write over: a press selects all of it.
private final class DeskBig: NSView {
    let field: CardField
    private let cover = DeskPress(frame: .zero)
    private let most: CGFloat
    /// The light under the pointer begins this much before the number.
    static let edge: CGFloat = 7
    var onEnd: () -> Void = {}
    override var isFlipped: Bool { true }
    init(_ name: String, size: CGFloat = 32) {
        most = size
        field = CardField("0", size: size)
        super.init(frame: .zero)
        field.font = CardLook.digits(size, .semibold); field.setAccessibilityLabel(name)
        cover.name = "Change \(name.lowercased())"; cover.shades = (0, 0.08, 0.14)
        cover.action = { [weak self] in
            guard let self, let w = self.window else { return }
            CardKeys.take(w)
            if w.makeFirstResponder(self.field) { self.cover.isHidden = true; self.field.currentEditor()?.selectAll(nil) }
        }
        addSubview(field); addSubview(cover)
        NotificationCenter.default.addObserver(self, selector: #selector(ended), name: NSControl.textDidEndEditingNotification, object: field)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    var writing: Bool { cover.isHidden }
    @objc private func ended() { cover.isHidden = false; onEnd() }
    func set(_ s: String, _ ink: NSColor) {
        field.textColor = ink
        guard !writing else { return }
        field.stringValue = s; shrink()
    }
    /// A long number is written smaller, not cut off.
    private func shrink() {
        guard bounds.width > 0 else { return }
        let w = bounds.width - DeskBig.edge
        // While it is written in only its width follows: the button beside it can grow with another unit.
        if writing { if field.frame.width != w + 2 { field.setFrameSize(NSSize(width: w + 2, height: field.frame.height)) }; return }
        var s = most
        while s > 15, CardLook.width(field.stringValue, CardLook.digits(s, .semibold)) + 4 > w { s -= 1 }
        if field.font?.pointSize != s { field.font = CardLook.digits(s, .semibold) }
        let h = ceil(s * 1.24)
        field.frame = NSRect(x: DeskBig.edge - 2, y: ((bounds.height - h) / 2).rounded(), width: w + 2, height: h)
    }
    override func setFrameSize(_ s: NSSize) {
        super.setFrameSize(s)
        cover.frame = NSRect(x: 0, y: 0, width: s.width, height: s.height)
        shrink()
    }
}

/// Two numbers and what each is counted in. Whichever was written last gives the other one.
class DeskConvert: DeskBody {
    private let nums = [DeskBig("Upper number"), DeskBig("Lower number")], picks = [DeskChoice(size: 13), DeskChoice(size: 13)], rule = NSView()
    fileprivate let line = islandLabel(12, .regular, 0.66, lines: 2)
    private lazy var turn = DeskIcon("arrow.up.arrow.down", "Swap", size: 11) { [weak self] in
        guard let self else { return }
        self.ids.reverse(); self.given = 0; self.missed = nil; self.changed(); self.refresh(); self.nums.forEach(CardLook.soften)
    }
    /// What the upper and the lower number are counted in, which one the person gave, and how much it is.
    var ids = ["", ""], given = 0, value = Decimal(1)
    /// What was wished for and cannot be done. It stands in the small line until the person changes something.
    var missed: String?
    /// What stands in the field is no number yet: the other one waits.
    private var half = false

    func convert(_ v: Decimal, _ from: String, _ to: String) -> Decimal? { nil }
    /// `asked`: it is the number the person gave.
    func words(_ v: Decimal, _ id: String, asked: Bool) -> String { DeskNumber.text(v) }
    func sign(_ id: String) -> String { id }
    func long(_ id: String) -> String? { nil }
    fileprivate func menu(_ side: Int) -> [NSMenuItem] { [] }
    /// The small line below.
    func note() -> String { "" }
    /// The person has changed something: it can be kept.
    func changed() {}

    override init(_ a: [String: Any]) {
        super.init(a)
        rule.wantsLayer = true; rule.layer?.backgroundColor = white(0.08).cgColor
        for i in 0..<2 {
            nums[i].field.onEdit = { [weak self] s in
                guard let self else { return }
                let v = DeskNumber.read(s)
                self.half = v == nil; self.given = i; self.missed = nil
                if let v { self.value = v }
                self.refresh()
            }
            nums[i].onEnd = { [weak self] in self?.half = false; self?.changed(); self?.refresh() }
            picks[i].list = { [weak self] in self?.menu(i) ?? [] }
            picks[i].what = i == 0 ? "Upper unit" : "Lower unit"
            addSubview(nums[i]); addSubview(picks[i])
        }
        add(rule, line, turn)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// The other unit when both would be the same: they change places.
    func choose(_ side: Int, _ id: String) {
        if ids[1 - side] == id { ids[1 - side] = ids[side] }
        ids[side] = id
        missed = nil; changed(); refresh(); CardLook.soften(nums[1 - given])
    }
    func refresh() {
        let out = half ? nil : convert(value, ids[given], ids[1 - given])
        nums[given].set(words(value, ids[given], asked: true), white(1))
        nums[1 - given].set(out.map { words($0, ids[1 - given], asked: false) } ?? "–", petAccent)
        for i in 0..<2 { picks[i].title = sign(ids[i]); picks[i].toolTip = long(ids[i]) }
        line.stringValue = missed ?? note()
        onChange()
    }
    /// Places the two rows and the line, and says how far down they go.
    func pair(_ w: CGFloat, hidden: Bool = false) -> CGFloat {
        for v in nums + picks + [rule, line, turn] as [NSView] { v.isHidden = hidden }
        guard !hidden else { return 0 }
        let pw = min(max(picks.map(\.width).max() ?? 0, 58), 120), rh: CGFloat = 46
        for i in 0..<2 {
            let y = CGFloat(i) * (rh + 7) - 2
            nums[i].frame = NSRect(x: -DeskBig.edge, y: y, width: w - pw - 10 + DeskBig.edge, height: rh)
            picks[i].frame = NSRect(x: w - pw, y: y + 9, width: pw, height: 28)
        }
        rule.frame = NSRect(x: 0, y: rh + 1, width: w, height: 1)
        let y = rh * 2 + 12
        turn.frame = NSRect(x: w - 25, y: y - 4, width: 25, height: 25)
        let h = max(min(fitHeight(line, w - 34), 32), 17)
        lay(line, 0, y, w - 34, h)
        return y + h
    }
    override func live(_ on: Bool) { super.live(on); if !on { rest(window) } }
    override var said: String {
        guard let out = convert(value, ids[given], ids[1 - given]) else { return missed ?? note() }
        return (missed.map { $0 + "\n" } ?? "") + "\(words(value, ids[given], asked: true)) \(sign(ids[given])) = \(words(out, ids[1 - given], asked: false)) \(sign(ids[1 - given]))"
    }
}

/// Units, by what they measure. The factors are exact, so 12 inches are 30.48 cm and nothing else.
enum DeskMeasure {
    struct Unit {
        let id: String, kind: Int, num: Decimal, den: Decimal
        var shift: Decimal = 0              // added before the factor: temperatures do not begin at the same zero
        let other: String                   // what it is usually turned into
        let words: [String]
    }
    static let kinds: [(id: String, title: String, symbol: String)] = [
        ("length", "Length", "ruler"), ("weight", "Weight", "scalemass"), ("temperature", "Temperature", "thermometer.medium"), ("volume", "Volume", "drop"),
        ("speed", "Speed", "speedometer"), ("area", "Area", "square.dashed"), ("data", "Data", "internaldrive"), ("time", "Time", "clock")]

    // Its sign, its factor to the first unit of its kind, what it is usually turned into, and what people call it.
    private static let table = [
        """
        m;1;ft;meter,meters,metre,metres,metro,metros,metri
        mm;1/1000;in;millimeter,millimeters,millimetre,millimetres,milimetro,milimetros,millimetri
        cm;1/100;in;centimeter,centimeters,centimetre,centimetres,zentimeter,centimetro,centimetros,centimetri
        km;1000;mi;kilometer,kilometers,kilometre,kilometres,kilometro,kilometros,chilometri,kms,k
        µm;1/1000000;mm;micrometer,micrometers,micrometre,micrometres,mikrometer,micron,microns
        in;0.0254;cm;inch,inches,zoll,pouce,pouces,pulgada,pulgadas,pollice,pollici,"
        ft;0.3048;m;foot,feet,fuss,pied,pieds,pie,pies,piedi,'
        yd;0.9144;m;yard,yards,yds
        mi;1609.344;km;mile,miles,meile,meilen,mille,milles,milla,millas,miglia
        nmi;1852;km;nautical mile,nautical miles,seemeile,seemeilen,sea miles
        """, """
        kg;1;lb;kilogram,kilograms,kilogramm,kilogramme,kilogrammes,kilo,kilos,kilogramo,kilogramos,chili
        g;1/1000;oz;gram,grams,gramm,gramme,grammes,gramo,gramos,grammi
        mg;1/1000000;g;milligram,milligrams,milligramm,milligramme,milligrammes,miligramo,miligramos
        µg;1/1000000000;mg;microgram,micrograms,mikrogramm,microgramme,microgrammes
        t;1000;lb;ton,tons,tonne,tonnes,tonnen,tonelada,toneladas,metric ton,metric tons
        US ton;907.18474;t;ton,tons,short ton,short tons,us tons
        lb;0.45359237;kg;pound,pounds,lbs,pfund,livre,livres,libra,libras,libbre
        oz;0.028349523125;g;ounce,ounces,unze,unzen,once,onces,onza,onzas
        st;6.35029318;kg;stone,stones
        """, """
        °C;1+273.15;°F;c,celsius,centigrade,grad celsius,degrees celsius,degree celsius,degrees c,grad
        °F;5/9+459.67;°C;f,fahrenheit,degrees fahrenheit,degree fahrenheit,grad fahrenheit,degrees f
        K;1;°C;kelvin,k
        """, """
        l;1;gal;liter,liters,litre,litres,litro,litros,litri
        ml;1/1000;fl oz;milliliter,milliliters,millilitre,millilitres,mililitro,mililitros
        cl;1/100;fl oz;centiliter,centiliters,centilitre,centilitres,zentiliter
        dl;1/10;cup;deciliter,deciliters,decilitre,decilitres,deziliter
        m³;1000;l;cubic meter,cubic meters,cubic metre,cubic metres,kubikmeter,m3,cbm
        tsp;0.00492892159375;ml;teaspoon,teaspoons,teeloffel,tl
        tbsp;0.01478676478125;ml;tablespoon,tablespoons,essloffel,el
        fl oz;0.0295735295625;ml;fluid ounce,fluid ounces,floz,us fl oz
        cup;0.2365882365;ml;cups,c,tasse,tassen,taza,tazas
        pt;0.473176473;ml;pint,pints,us pint,us pints
        qt;0.946352946;l;quart,quarts,us quarts
        gal;3.785411784;l;gallon,gallons,gallone,gallonen,galon,galones,us gallon,us gallons
        UK fl oz;0.0284130625;ml;fl oz,fluid ounce,fluid ounces,floz,imperial fluid ounces
        UK pt;0.56826125;ml;pt,pint,pints,uk pint,uk pints,british pints,imperial pint,imperial pints
        UK qt;1.1365225;l;qt,quart,quarts,uk quarts,imperial quarts
        UK gal;4.54609;l;gal,gallon,gallons,uk gallon,uk gallons,imperial gallon,imperial gallons
        in³;0.016387064;ml;cubic inch,cubic inches,in3,cu in
        ft³;28.316846592;l;cubic foot,cubic feet,ft3,cu ft
        """, """
        m/s;1;km/h;mps,meters per second,metres per second,meter per second,meter pro sekunde
        km/h;1000/3600;mph;kmh,kph,kmph,kilometers per hour,kilometres per hour,kilometer per hour,stundenkilometer,kilometer pro stunde
        mph;0.44704;km/h;miles per hour,mile per hour,mi/h
        kn;1852/3600;km/h;knot,knots,knoten,kt,kts,noeuds,nudos
        ft/s;0.3048;m/s;feet per second,foot per second,fps
        """, """
        m²;1;ft²;square meter,square meters,square metre,square metres,quadratmeter,qm,m2,sqm,sq m,metros cuadrados,metres carres
        cm²;1/10000;in²;square centimeter,square centimeters,square centimetre,square centimetres,quadratzentimeter,cm2,sq cm
        km²;1000000;mi²;square kilometer,square kilometers,square kilometre,square kilometres,quadratkilometer,km2,sq km
        ha;10000;ac;hectare,hectares,hektar,hectarea,hectareas
        in²;0.00064516;cm²;square inch,square inches,in2,sq in
        ft²;0.09290304;m²;square foot,square feet,ft2,sqft,sq ft,quadratfuss
        yd²;0.83612736;m²;square yard,square yards,yd2,sq yd
        ac;4046.8564224;ha;acre,acres
        mi²;2589988.110336;km²;square mile,square miles,mi2,sq mi,quadratmeilen
        """, """
        MB;1000000;GB;megabyte,megabytes
        B;1;KB;byte,bytes
        KB;1000;MB;kilobyte,kilobytes
        GB;1000000000;MB;gigabyte,gigabytes,gigs
        TB;1000000000000;GB;terabyte,terabytes
        PB;1000000000000000;TB;petabyte,petabytes
        KiB;1024;KB;kibibyte,kibibytes
        MiB;1048576;MB;mebibyte,mebibytes
        GiB;1073741824;GB;gibibyte,gibibytes
        TiB;1099511627776;TB;tebibyte,tebibytes
        Kbit;125;KB;kilobit,kilobits
        Mbit;125000;MB;megabit,megabits
        Gbit;125000000;GB;gigabit,gigabits
        """, """
        h;3600;min;hour,hours,hr,hrs,stunde,stunden,std,heure,heures,hora,horas,ore
        ms;1/1000;s;millisecond,milliseconds,millisekunde,millisekunden
        s;1;min;second,seconds,sec,secs,sekunde,sekunden,seconde,secondes,segundo,segundos
        min;60;h;minute,minutes,mins,minuten,minuto,minutos
        d;86400;h;day,days,tag,tage,jour,jours,dia,dias
        wk;604800;d;week,weeks,wks,woche,wochen,semaine,semaines,semana,semanas
        mo;2629746;d;month,months,monat,monate,mois,mes,meses
        yr;31556952;d;year,years,yrs,jahr,jahre,annee,annees,ans,ano,anos
        """]

    static let units: [Unit] = table.enumerated().flatMap { k, t in
        t.split(separator: "\n").compactMap { l -> Unit? in
            let c = l.split(separator: ";", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard c.count == 4 else { return nil }
            let plus = c[1].split(separator: "+").map(String.init), f = plus[0].split(separator: "/").map { Decimal(string: String($0), locale: DeskNumber.posix) ?? 1 }
            return Unit(id: c[0], kind: k, num: f[0], den: f.count > 1 ? f[1] : 1, shift: plus.count > 1 ? Decimal(string: plus[1], locale: DeskNumber.posix) ?? 0 : 0, other: c[2],
                        words: [fold(c[0])] + c[3].split(separator: ",").map(String.init))
        }
    }
    static func unit(_ id: String) -> Unit? { units.first { $0.id == id } }
    static var system = Locale.current.measurementSystem
    /// The units that a word stands for. Where these are two, the person's own comes first: a pint is larger in Britain,
    /// a ton is smaller in America.
    static func named(_ raw: String) -> [Unit] {
        let w = fold(raw)
        func rank(_ u: Unit) -> Int { (system == .uk && u.id.hasPrefix("UK ")) || (system == .us && u.id.hasPrefix("US ")) ? 0 : fold(u.id) == w ? 1 : 2 }
        return units.enumerated().filter { $0.element.words.contains(w) }.sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }
    static func of(_ kind: Int) -> [Unit] {
        // In the order of their size.
        units.filter { $0.kind == kind }.sorted { $0.num / $0.den < $1.num / $1.den }
    }
    static func turn(_ v: Decimal, _ a: Unit, _ b: Unit) -> Decimal? {
        guard a.kind == b.kind else { return nil }
        let r = (v + a.shift) * a.num * b.den / (a.den * b.num) - b.shift
        return r.isNaN ? nil : r
    }

    /// Its name in the person's language, where macOS knows it.
    static func name(_ u: Unit) -> String {
        let f: Foundation.Unit?
        switch u.id.hasPrefix("UK ") ? String(u.id.dropFirst(3)) : u.id {             // whose they are, their sign says
        case "mm": f = UnitLength.millimeters; case "cm": f = UnitLength.centimeters; case "m": f = UnitLength.meters; case "km": f = UnitLength.kilometers
        case "µm": f = UnitLength.micrometers; case "µg": f = UnitMass.micrograms; case "US ton": f = UnitMass.shortTons
        case "in": f = UnitLength.inches; case "ft": f = UnitLength.feet; case "yd": f = UnitLength.yards; case "mi": f = UnitLength.miles; case "nmi": f = UnitLength.nauticalMiles
        case "mg": f = UnitMass.milligrams; case "g": f = UnitMass.grams; case "kg": f = UnitMass.kilograms; case "t": f = UnitMass.metricTons
        case "lb": f = UnitMass.pounds; case "oz": f = UnitMass.ounces; case "st": f = UnitMass.stones
        case "°C": f = UnitTemperature.celsius; case "°F": f = UnitTemperature.fahrenheit; case "K": f = UnitTemperature.kelvin
        case "ml": f = UnitVolume.milliliters; case "cl": f = UnitVolume.centiliters; case "l": f = UnitVolume.liters; case "m³": f = UnitVolume.cubicMeters
        case "tsp": f = UnitVolume.teaspoons; case "tbsp": f = UnitVolume.tablespoons; case "fl oz": f = UnitVolume.fluidOunces; case "cup": f = UnitVolume.cups
        case "pt": f = UnitVolume.pints; case "qt": f = UnitVolume.quarts; case "gal": f = UnitVolume.gallons
        case "dl": f = UnitVolume.deciliters; case "in³": f = UnitVolume.cubicInches; case "ft³": f = UnitVolume.cubicFeet
        case "m/s": f = UnitSpeed.metersPerSecond; case "km/h": f = UnitSpeed.kilometersPerHour; case "mph": f = UnitSpeed.milesPerHour; case "kn": f = UnitSpeed.knots
        case "cm²": f = UnitArea.squareCentimeters; case "m²": f = UnitArea.squareMeters; case "km²": f = UnitArea.squareKilometers; case "ha": f = UnitArea.hectares
        case "in²": f = UnitArea.squareInches; case "ft²": f = UnitArea.squareFeet; case "yd²": f = UnitArea.squareYards; case "ac": f = UnitArea.acres; case "mi²": f = UnitArea.squareMiles
        case "B": f = UnitInformationStorage.bytes; case "KB": f = UnitInformationStorage.kilobytes; case "MB": f = UnitInformationStorage.megabytes
        case "GB": f = UnitInformationStorage.gigabytes; case "TB": f = UnitInformationStorage.terabytes; case "PB": f = UnitInformationStorage.petabytes
        case "ms": f = UnitDuration.milliseconds; case "s": f = UnitDuration.seconds; case "min": f = UnitDuration.minutes; case "h": f = UnitDuration.hours
        default: f = nil
        }
        var s = ""
        if let f { let m = MeasurementFormatter(); m.unitStyle = .long; s = m.string(from: f) }
        else if let part = ["d": DateComponents(day: 2), "wk": DateComponents(weekOfMonth: 2), "mo": DateComponents(month: 2), "yr": DateComponents(year: 2)][u.id] {
            // macOS names these only together with a number.
            let d = DateComponentsFormatter(); d.unitsStyle = .full; d.allowedUnits = [.day, .weekOfMonth, .month, .year]
            s = (d.string(from: part) ?? "").filter { !$0.isNumber }.trimmingCharacters(in: .whitespaces)
        }
        if s.isEmpty || s == u.id { s = u.words.dropFirst().first { ($0.count > 2 && $0.hasSuffix("s")) || $0.contains(" per ") } ?? u.words.dropFirst().first ?? u.id }
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    static func fold(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "ß", with: "ss").replacingOccurrences(of: "ł", with: "l").replacingOccurrences(of: "ø", with: "o").folding(options: .diacriticInsensitive, locale: nil) }
    /// "12 inches in cm", "how many cm in 5 ft 3 in", "72°F to C", "1/2 cup in ml". nil: no unit in it. `odd` is what it
    /// was to become when that is not possible: kilograms are no length.
    static func read(_ text: String) -> (value: Decimal?, from: Unit, to: Unit?, odd: Unit?)? {
        let toks = DeskTok.split(text), into: Set<String> = ["in", "to", "into"]
        func word(_ i: Int) -> String { if case .word(let w)? = toks[safe: i] { return fold(w) }; return "" }
        // The longest name counts: "miles per hour" is not a mile.
        var given: [(Decimal, [Unit])] = [], bare: [[Unit]] = [], n: Decimal?, near = false, turned = false, i = 0
        while i < toks.count {
            if case .num(let v) = toks[i] { n = v; near = true; i += 1; continue }
            var hit: [Unit] = [], used = 1
            for len in [3, 2, 1] where hit.isEmpty {
                let w = (i..<(i + len)).map(word)
                if !w.contains("") { hit = named(w.joined(separator: " ")); used = len }
            }
            // "in" is an inch right after a number, and at an end where another "in" or "to" is next to it.
            if word(i) == "in", used == 1, !near, !(i == 0 && into.contains(word(1))), !(i == toks.count - 1 && (into.contains(word(i - 1)) || (bare.isEmpty && !given.isEmpty))) { hit = [] }
            if hit.isEmpty { used = 1 } else if let v = n { given.append((v, hit)); n = nil } else {
                // "How many inches in a foot": what is asked for comes first.
                if bare.isEmpty { turned = ["many", "much", "viele", "viel", "wieviel", "wieviele", "combien", "cuantos", "cuantas", "quanti", "quante", "quantos", "quantas"].contains(word(i - 1)) || (word(i - 1) == "de" && word(i - 2) == "combien") }
                bare.append(hit)
            }
            near = false; i += used
        }
        if given.count == 1, let v = n, (0..<12).contains(v), given[0].1.contains(where: { $0.id == "ft" }), let inch = unit("in") { given.append((v, [inch])) }        // 6'2
        if given.isEmpty, turned, bare.count > 1 { bare.swapAt(0, 1) }
        guard let first = given.first?.1 ?? bare.first else { return nil }
        let goals = given.isEmpty ? Array(bare.dropFirst()) : bare
        // One word can stand for two units (c: Celsius, cup). The one that fits the other is meant.
        var from = first[0], to: Unit?
        outer: for a in first { for g in goals { if let b = g.first(where: { $0.kind == a.kind && $0.id != a.id }) { from = a; to = b; break outer } } }
        let odd = to == nil ? goals.first?.first { $0.id != from.id } : nil
        guard !given.isEmpty else { return (nil, from, to, odd) }
        var v = given[0].0, fine = from
        if from.kind != 2 {
            for (x, u) in given.dropFirst() {
                guard let same = u.first(where: { $0.kind == from.kind }), let y = turn(x, same, from) else { continue }
                v += y
                if same.num / same.den < fine.num / fine.den { fine = same }
            }
        }
        // 5 ft 3 in are 5.25 ft, but 5 ft 11 in are better said as 71 in.
        func rounded(_ d: Decimal, _ n: Int) -> Decimal { var r = Decimal(), x = d; NSDecimalRound(&r, &x, n, .plain); return r }
        if fine.id != from.id, rounded(v, 3) != rounded(v, 12), fine.id != to?.id, let small = turn(v, from, fine) { return (rounded(small, 9), fine, to, odd) }
        return (fine.id == from.id ? v : rounded(v, 9), from, to, odd)
    }
}

final class DeskUnits: DeskConvert {
    private struct Last: Codable { var from: String, to: String, value: String }
    private static let file = "desk-units", posix = DeskNumber.posix
    private var kind = 0
    private lazy var tabs: [DeskIcon] = DeskMeasure.kinds.enumerated().map { i, k in DeskIcon(k.symbol, k.title, size: 14, ink: 0.52) { [weak self] in self?.turn(to: i) } }

    override init(_ a: [String: Any]) {
        super.init(a)
        tabs.forEach(addSubview)
        var strange: String?
        func find(_ v: Any?) -> [DeskMeasure.Unit] {
            guard let w = word(v, 40) else { return [] }
            let u = DeskMeasure.named(w)
            if u.isEmpty { strange = w }
            return u
        }
        func last() {
            guard let l = DeskKeep.load(DeskUnits.file, Last.self), let f = DeskMeasure.unit(l.from), let t = DeskMeasure.unit(l.to), f.kind == t.kind else { start(0); return }
            set(f, t); value = Decimal(string: l.value, locale: DeskUnits.posix) ?? 1
        }
        let wanted = word(a["kind"], 30)?.lowercased(), from = find(a["from"]), to = find(a["to"]), text = word(a["text"], 300)
        if let t = text, let r = DeskMeasure.read(t) {
            set(r.from, r.to); value = r.value ?? 1
            if let o = r.odd { missed = "\(sign(r.from.id)) cannot be turned into \(sign(o.id))." }
        } else if let f = from.first(where: { x in to.contains { $0.kind == x.kind } }) ?? from.first {
            let t = to.first { $0.kind == f.kind }
            set(f, t); value = 1
            if t == nil, let o = to.first { missed = "\(sign(f.id)) cannot be turned into \(sign(o.id))." }
        } else if let t = to.first { ids = [t.other, t.id]; kind = t.kind }
        else if let k = DeskMeasure.kinds.firstIndex(where: { k in wanted.map { k.id.hasPrefix($0) || $0.hasPrefix(k.id) || (k.id == "weight" && $0 == "mass") } ?? false }) { start(k) }
        else { last(); if text != nil { strange = text } }
        if let v = amount(a["value"]) { value = v }
        if let s = strange { missed = "Not understood here: “\(clean(s, 40))”" }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    private func set(_ f: DeskMeasure.Unit, _ t: DeskMeasure.Unit?) { ids = [f.id, t.flatMap { $0.id == f.id ? nil : $0.id } ?? f.other]; kind = f.kind; given = 0 }
    /// From what is foreign to the person to what is not.
    private func start(_ k: Int) {
        let metric = DeskMeasure.system != .us
        let far = metric ? ["in", "lb", "°F", DeskMeasure.system == .uk ? "UK pt" : "gal", "mph", "ft²", "GB", "h"] : ["cm", "kg", "°C", "l", "km/h", "m²", "GB", "h"]
        if let u = DeskMeasure.unit(far[k]) { set(u, nil) }
        value = k == 2 ? (metric ? 72 : 20) : 1
    }
    private func turn(to k: Int) { guard k != kind else { return }; rest(window); start(k); missed = nil; changed(); refresh() }
    override func changed() { DeskKeep.save(DeskUnits.file, Last(from: ids[given], to: ids[1 - given], value: "\(value)")) }
    override func convert(_ v: Decimal, _ from: String, _ to: String) -> Decimal? { DeskMeasure.unit(from).flatMap { a in DeskMeasure.unit(to).flatMap { DeskMeasure.turn(v, a, $0) } } }
    override func long(_ id: String) -> String? { DeskMeasure.unit(id).map(DeskMeasure.name) }
    /// A gallon that is not the person's own says whose it is.
    override func sign(_ id: String) -> String { DeskMeasure.system != .us && ["fl oz", "pt", "qt", "gal"].contains(id) ? "US " + id : id }
    override func words(_ v: Decimal, _ id: String, asked: Bool) -> String { DeskNumber.text(v, digits: asked ? 15 : kind == 2 ? 6 : 7, most: kind == 2 && !asked ? 2 : nil) }
    override fileprivate func menu(_ side: Int) -> [NSMenuItem] {
        DeskMeasure.of(kind).map { u in DeskEntry("\(DeskMeasure.name(u)) (\(sign(u.id)))", on: u.id == ids[side]) { [weak self] in self?.choose(side, u.id) } }
    }
    /// What one of them is; and feet, hours and stones as people say them.
    override func note() -> String {
        let to = ids[1 - given], out = convert(value, ids[given], to)
        if let small = ["ft": ("in", 12.0), "h": ("min", 60.0), "st": ("lb", 14.0)][to], let v = out, v > 1, v < 100_000 {
            let n = NSDecimalNumber(decimal: v).doubleValue
            var whole = floor(n), rest = ((n - whole) * small.1 * 10).rounded() / 10
            if rest >= small.1 { whole += 1; rest = 0 }
            if rest > 0 { return "\(DeskNumber.text(Decimal(whole))) \(to) \(DeskNumber.text(Decimal(string: String(format: "%.1f", rest), locale: DeskUnits.posix) ?? 0)) \(small.0)" }
        }
        // A temperature: where water freezes. What stands large above is not said again: then the other way round.
        let a = kind != 2 && value == 1 && given == 0 ? 1 : 0, one = kind != 2 ? 1 : convert(0, "°C", ids[0]) ?? 0
        return convert(one, ids[a], ids[1 - a]).map { "\(DeskNumber.text(one)) \(sign(ids[a])) = \(DeskNumber.text($0, digits: 7)) \(sign(ids[1 - a]))" } ?? ""
    }
    override var corner: String { DeskMeasure.kinds[kind].title }
    override func place(_ w: CGFloat) -> CGFloat {
        let y = pair(w) + 13, s: CGFloat = 28, gap = (w + 12 - s * CGFloat(tabs.count)) / CGFloat(tabs.count - 1)
        for (i, t) in tabs.enumerated() {
            t.shades = i == kind ? (0.16, 0.2, 0.26) : (0, 0.12, 0.2); t.set(DeskMeasure.kinds[i].symbol, tint: i == kind ? .white : nil)
            t.frame = NSRect(x: -6 + CGFloat(i) * (s + gap), y: y, width: s, height: s)
        }
        return y + s - 4
    }
}

/// What one US dollar is in every currency, from ExchangeRate-API's open access. Only the list is asked for: neither the
/// amount nor the currencies leave the Mac.
struct DeskRates: Codable, Equatable {
    var rates: [String: Double], of: Date, got: Date
    /// When the service has new ones, by its own word.
    var next: Date?
    private static let file = "desk-currency", address = "https://open.er-api.com/v6/latest/USD"
    private static let lock = NSLock()

    /// {"result":"success","time_last_update_unix":…,"base_code":"USD","rates":{"USD":1,"EUR":0.92,…}}, or
    /// {"result":"error","error-type":"…"}.
    static func read(_ d: Data, now: Date = Date()) throws -> DeskRates {
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw C9Error("The exchange rates came in a form that Claude9 does not know.") }
        if let r = j["result"] as? String, r != "success" { throw C9Error("ExchangeRate-API gave no rates (\(clean(j["error-type"] as? String ?? r, 60))).") }
        var r: [String: Double] = [:]
        for (k, v) in j["rates"] as? [String: Any] ?? j["conversion_rates"] as? [String: Any] ?? [:] {
            if let n = (v as? NSNumber)?.doubleValue ?? (v as? String).flatMap(Double.init), n > 0, n.isFinite, k.count == 3 { r[k.uppercased()] = n }
        }
        let base = (j["base_code"] as? String ?? j["base"] as? String ?? "USD").uppercased()
        guard r.count > 1, base == "USD" || r["USD"] != nil else { throw C9Error("ExchangeRate-API sent no rates.") }
        if r[base] == nil { r[base] = 1 }
        func at(_ k: String) -> Date? { (j[k] as? NSNumber).flatMap { $0.doubleValue > 1e9 ? Date(timeIntervalSince1970: $0.doubleValue) : nil } }
        return DeskRates(rates: r, of: at("time_last_update_unix") ?? now, got: now, next: at("time_next_update_unix"))
    }
    /// They hold until the service has new ones, for a day at most. It is not asked more than once an hour.
    func fresh(_ now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(got)
        return age >= 0 && age < min(max(next?.timeIntervalSince(got) ?? 86_400, 3600), 86_400)
    }
    /// What was fetched last, however old.
    static var kept: DeskRates? { GalleryStore.load(file, DeskRates.self) }
    /// Background thread. Without a network the old ones do.
    static func now() throws -> DeskRates {
        lock.lock(); defer { lock.unlock() }
        let old = kept
        if let old, old.fresh() { return old }
        do {
            let c = URLSessionConfiguration.ephemeral
            c.timeoutIntervalForRequest = 8; c.timeoutIntervalForResource = 15; c.httpShouldSetCookies = false
            let s = URLSession(configuration: c), done = DispatchSemaphore(value: 0)
            defer { s.finishTasksAndInvalidate() }
            var data: Data?, code = 0
            s.dataTask(with: URL(string: address)!) { d, r, _ in data = d; code = (r as? HTTPURLResponse)?.statusCode ?? 0; done.signal() }.resume()
            guard done.wait(timeout: .now() + 16) == .success, let data, code != 0 else { throw C9Error("The exchange rates could not be fetched: there is no connection to open.er-api.com.") }
            guard code == 200 || !data.isEmpty, code != 429 else { throw C9Error(code == 429 ? "ExchangeRate-API was asked too often. It answers again in about 20 minutes." : "ExchangeRate-API did not answer (\(code)).") }
            let new = try read(data)
            GalleryStore.save(file, new)
            return new
        } catch { if let old { return old }; throw error }
    }
    func turn(_ v: Decimal, _ from: String, _ to: String) -> Decimal? {
        guard let a = rates[from], let b = rates[to], a > 0 else { return nil }
        func exact(_ d: Double) -> Decimal { Decimal(string: "\(d)", locale: DeskNumber.posix) ?? Decimal(d) }
        return try? DeskSum.work(DeskSum.work(v, "×", exact(b)), "÷", exact(a))
    }
}

final class DeskCurrency: DeskConvert {
    /// Made up, in the form of the real answer.
    static var sample: Data? = testMode ? Data("""
        {"result":"success","provider":"https://www.exchangerate-api.com","documentation":"https://www.exchangerate-api.com/docs/free","terms_of_use":"https://www.exchangerate-api.com/terms",
        "time_last_update_unix":1797897601,"time_last_update_utc":"Tue, 22 Dec 2026 00:00:01 +0000","time_next_update_unix":1797985001,"time_next_update_utc":"Wed, 23 Dec 2026 00:16:41 +0000","time_eol_unix":0,
        "base_code":"USD","rates":{"USD":1,"EUR":0.8512,"GBP":0.7431,"JPY":151.37,"CHF":0.7912,"CAD":1.3725,"AUD":1.5128,"CNY":7.0512,"INR":88.214,"ZMW":23.418,"KWD":0.3071,"KRW":1432.55,"VND":26310.4}}
        """.utf8) : nil
    private static let pairFile = "desk-currency-pair", usual = ["USD", "EUR", "GBP", "JPY", "CHF", "CAD", "AUD", "CNY", "INR"]
    private var rates = DeskRates.kept, why: String?, plain = false, tried = false
    private let nothing = islandLabel(13, .regular, 0.66, lines: 4)
    private lazy var retry = IslandButton("Try again", look: .accent) { [weak self] in self?.look() }
    private let source = DeskPress(frame: .zero), credit = islandLabel(11, .regular, 0.52), aged = islandLabel(11, .regular, 0.52, lines: 2)

    override init(_ a: [String: Any]) {
        super.init(a)
        source.addSubview(credit); source.round = 5; source.name = "Rates by ExchangeRate-API"
        source.action = { DeskDo.open(URL(string: "https://www.exchangerate-api.com")!) }
        aged.stringValue = "Newer ones could not be fetched."
        add(nothing, retry, source, aged)
        let mine = DeskCurrency.mine, other = mine == "USD" ? "EUR" : "USD"
        var strange: String?
        func find(_ v: Any?) -> String? { word(v, 40).flatMap { w in DeskCurrency.code(w) ?? DeskCurrency.read(w).from ?? { strange = w; return nil }() } }
        var from = find(a["from"]), to = find(a["to"]), much = amount(a["amount"])
        if let t = word(a["text"], 200) {
            let r = DeskCurrency.read(t)
            much = much ?? r.value; strange = strange ?? r.odd
            // (It says so itself where one of the two was named already.)
            if from == nil { from = r.from }; if to == nil { to = r.to }
        }
        // Not another currency in the place of one that is not known here: that would be a wrong answer.
        if let s = strange { missed = "No currency is known here as “\(clean(s, 30))”."; from = nil; to = nil; much = nil }
        value = much ?? 1
        let last = DeskKeep.load(DeskCurrency.pairFile, [String].self) ?? []
        if from == nil, to == nil, last.count == 2 { (from, to) = (last[0], last[1]) }
        plain = from == nil && to == nil
        if let f = from, to == nil || to == f { to = f == mine ? other : mine } else if from == nil, let t = to { from = t == mine ? other : mine }
        // From what is foreign to the person to what is not; a few are asked about the other way round.
        ids = [from ?? (["USD", "EUR", "GBP", "CHF"].contains(mine) ? mine : other), to ?? (["USD", "EUR", "GBP", "CHF"].contains(mine) ? other : mine)]
        nothing.stringValue = "Fetching the rates of today…"
        common(); refresh()
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    static var mine: String { Locale.current.currency.map(\.identifier).flatMap { Locale.commonISOCurrencyCodes.contains($0) ? $0 : nil } ?? "USD" }

    /// What stands for one currency alone, and the usual one where a sign or a word stands for several.
    private static let signs: [String: String] = ["$": "USD", "€": "EUR", "£": "GBP", "¥": "JPY", "￥": "JPY", "円": "JPY", "ドル": "USD", "ユーロ": "EUR", "元": "CNY", "美元": "USD", "欧元": "EUR", "₹": "INR", "₩": "KRW", "₽": "RUB", "₺": "TRY", "₫": "VND", "₴": "UAH", "₪": "ILS", "₦": "NGN", "₵": "GHS", "₱": "PHP",
        "₭": "LAK", "₮": "MNT", "₸": "KZT", "₾": "GEL", "₼": "AZN", "₡": "CRC", "₲": "PYG", "৳": "BDT", "៛": "KHR", "฿": "THB", "zl": "PLN", "zł": "PLN", "fr": "CHF", "sfr": "CHF", "kr": "SEK", "kc": "CZK", "rs": "INR", "rm": "MYR", "rmb": "CNY", "ft": "HUF",
        "us$": "USD", "a$": "AUD", "au$": "AUD", "c$": "CAD", "ca$": "CAD", "nz$": "NZD", "hk$": "HKD", "s$": "SGD", "nt$": "TWD", "r$": "BRL", "mx$": "MXN", "cn¥": "CNY"]
    private static let usualFor: [String: String] = ["dollar": "USD", "buck": "USD", "american dollar": "USD", "aussie dollar": "AUD", "kiwi dollar": "NZD", "euro": "EUR", "pound": "GBP", "quid": "GBP", "sterling": "GBP", "pound sterling": "GBP", "livre": "GBP", "libra": "GBP", "yen": "JPY", "franc": "CHF",
        "yuan": "CNY", "renminbi": "CNY", "rupee": "INR", "won": "KRW", "peso": "MXN", "real": "BRL", "ruble": "RUB", "lira": "TRY", "zloty": "PLN", "krona": "SEK", "krone": "NOK", "koruna": "CZK", "crown": "CZK", "dong": "VND", "baht": "THB", "shekel": "ILS", "dirham": "AED",
        "rand": "ZAR", "hryvnia": "UAH", "forint": "HUF", "shilling": "KES", "dinar": "KWD", "rial": "IRR", "riyal": "SAR", "kwacha": "ZMW", "leu": "RON", "lev": "BGN", "som": "UZS", "manat": "AZN", "sol": "PEN", "cfa franc": "XOF", "cfa": "XOF"]
    /// "dollars", "Dólares" and "dollari" are all a dollar.
    private static let same: [String: String] = ["dolare": "dollar", "dolar": "dollar", "dollari": "dollar", "dollaro": "dollar", "pfund": "pound", "sterline": "pound", "franken": "franc", "francos": "franc", "franco": "franc", "franchi": "franc", "rupie": "rupee", "rupien": "rupee", "rubel": "ruble", "rouble": "ruble", "rublo": "ruble",
        "kroner": "krone", "kronen": "krone", "kronor": "krona", "kronur": "krona", "reai": "real", "reales": "real", "zlotych": "zloty", "zlote": "zloty", "lei": "leu", "leva": "lev", "lire": "lira", "shekalim": "shekel", "soles": "sol", "cruzeiro": "real"]
    private static func one(_ w: String) -> String { let s = w.count > 3 && w.hasSuffix("s") ? String(w.dropLast()) : w; return same[w] ?? same[s] ?? s }
    /// Every currency by its name in English and in the person's language, and by the last word of the English one.
    private static let named: (whole: [String: String], last: [String: [String]]) = {
        var whole: [String: String] = [:], last: [String: [String]] = [:]
        for l in [Locale(identifier: "en"), Locale.current] {
            for c in usual + Locale.commonISOCurrencyCodes {
                guard let n = l.localizedString(forCurrencyCode: c) else { continue }
                let w = DeskMeasure.fold(n).split { !$0.isLetter }.map { one(String($0)) }
                if whole[w.joined(separator: " ")] == nil { whole[w.joined(separator: " ")] = c }
                if l.identifier == "en", let e = w.last, !(last[e]?.contains(c) ?? false) { last[e, default: []].append(c) }
            }
        }
        return (whole, last)
    }()
    /// "€", "usd", "Dollar", "Swiss francs", "naira": its three letters. A dollar is the person's own dollar.
    static func code(_ raw: String) -> String? {
        let t = DeskMeasure.fold(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        if t.count == 3, Locale.commonISOCurrencyCodes.contains(t.uppercased()) { return t.uppercased() }
        let mine = DeskCurrency.mine
        if t == "$" || t == "¥" || t == "￥" || t == "kr" { let own = ["$": "dollar", "kr": "krone"][t] ?? "yuan"; if named.last[own]?.contains(mine) ?? false || (own == "krone" && ["SEK", "ISK"].contains(mine)) { return mine } }
        if let c = signs[t] ?? signs[raw.lowercased()] { return c }
        if let s = Locale.current.currencySymbol, DeskMeasure.fold(s) == t { return mine }
        let w = t.split { !$0.isLetter }.map { one(String($0)) }, all = w.joined(separator: " ")
        guard !all.isEmpty else { return nil }
        if w.count == 1, let l = named.last[all] { return l.contains(mine) ? mine : usualFor[all] ?? l[0] }
        return usualFor[all] ?? named.whole[all]
    }

    /// Their three letters, or their name, are ordinary words as well. In a sentence they count in capitals, or where a
    /// currency is to be expected: "try 100 euros in dollars" is not about Turkey, "100 try in euros" is.
    private static let ordinary: Set<String> = ["all", "top", "try", "cup", "pen", "mad", "cop", "gel", "bob", "sos", "ron", "bam", "mop", "lak", "ang", "dop", "real", "won", "sol", "som", "crown", "buck", "fr", "ft", "rm", "rs", "kr"]
    private static let into: Set<String> = ["in", "to", "into", "nach", "en", "a", "vers", "auf", "zu", "naar", "na", "i", "per", "for"]
    /// (Those that are written out are numbers already.)
    private static let times: [String: Decimal] = ["k": 1e3, "mille": 1e3, "mil": 1e3, "m": 1e6, "mn": 1e6, "mio": 1e6, "milhoes": 1e6, "bn": 1e9, "b": 1e9, "mrd": 1e9, "tn": 1e12]
    /// "100 usd in eur", "€50 to yen", "how many yen is 5 dollars and 50 cents", "2.5m pesos". `odd` is a word that stands
    /// where a currency should and is none that is known here.
    static func read(_ raw: String) -> (value: Decimal?, from: String?, to: String?, odd: String?) {
        // A$, US$ and their like are one sign.
        var t = raw
        for m in ["us", "a", "au", "c", "ca", "nz", "hk", "s", "nt", "r", "mx"] {
            t = t.replacingOccurrences(of: "(?i)(?<![\\p{L}])\(m)\\$", with: " \(signs[m + "$"] ?? "USD") ", options: .regularExpression)
        }
        let toks = DeskTok.split(t.replacingOccurrences(of: "/", with: " to ")), loud = raw == raw.uppercased()
        func word(_ i: Int) -> String { if case .word(let w)? = toks[safe: i] { return w }; return "" }
        func low(_ i: Int) -> String { DeskMeasure.fold(word(i)) }
        func isNumber(_ i: Int) -> Bool { if case .num? = toks[safe: i] { return true }; return false }
        /// The currency that begins here, and how many words it takes. (Hong Kong dollars are no dollars.)
        func currency(_ i: Int, expected: Bool) -> (String, Int)? {
            for len in [4, 3, 2] where (i..<(i + len)).allSatisfy({ !word($0).isEmpty }) {
                if !into.contains(low(i)), let c = code((i..<(i + len)).map(word).joined(separator: " ")) { return (c, len) }
            }
            guard !word(i).isEmpty, !into.contains(low(i)) || (word(i).count == 1 && expected && isNumber(i + 1)), let c = code(word(i)) else { return nil }
            return ordinary.contains(low(i)) && !expected && !(word(i) == word(i).uppercased() && !loud) ? nil : (c, 1)
        }
        var value: Decimal?, from: String?, others: [String] = [], odd: String?, asked = false, i = 0
        while i < toks.count {
            if case .num(let n) = toks[i] {
                // The sign or the letters can stand before the number, too: €50, USD 50, K 50.
                if value != nil {
                    // "5 dollars and 50 cents", "5 dollars 50"
                    if let v = value, from != nil, (0..<100).contains(n), others.isEmpty, low(i + 1).hasPrefix("cent") || low(i + 1) == "pence" || !into.contains(low(i - 1)) { value = v + n / 100 }
                    i += 1; continue
                }
                var v = n, j = i + 1
                while let x = times[low(j)] { v *= x; j += 1 }
                if low(j) == "of" || low(j) == "de" { j += 1 }
                value = v
                if let (c, used) = currency(j, expected: true) {
                    from = c; j += used
                    if i > 0, currency(i - 1, expected: true)?.0 == others.last { _ = others.popLast() }        // "Try 100 dollars" is no lira
                }
                else if ["cent", "cents", "pence", "ct"].contains(low(j)) { value = v / 100; from = low(j) == "pence" ? "GBP" : mine == "USD" || mine == "EUR" ? mine : "USD"; j += 1 }
                else if i > 0, let c = others.last, currency(i - 1, expected: true)?.0 == c { from = c; others.removeLast() }
                else if !low(j).isEmpty, !into.contains(low(j)), odd == nil { odd = word(j); j += 1 }
                i = j; continue
            }
            // "Mil pesos", "cent euros": a number, where money follows.
            if value == nil, let n = ["mil": 1000, "mille": 1000, "cent": 100, "cien": 100][low(i)], let (c, used) = currency(i + 1, expected: true) { value = Decimal(n); from = c; i += 1 + used; continue }
            if word(i).count == 6, let a = code(String(word(i).prefix(3))), let b = code(String(word(i).suffix(3))), word(i) == word(i).uppercased(), a != b { others += [a, b]; i += 1; continue }      // EURUSD
            if let (c, used) = currency(i, expected: (into.contains(low(i - 1)) && low(i - 1) != "a") || isNumber(i + 1)) {
                if others.isEmpty, value == nil, ["many", "much", "viele", "viel", "wieviel", "wieviele", "combien", "cuantos", "cuantas", "quanti", "quante"].contains(low(i - 1)) || (low(i - 1) == "de" && low(i - 2) == "combien") { asked = true }
                others.append(c); i += used
            } else {
                // After "in" stands what it is turned into.
                if into.contains(low(i - 1)), others.isEmpty || from == nil, !into.contains(low(i)), !["the", "a", "an", "my", "is", "die", "der", "das"].contains(low(i)), value != nil, odd == nil { odd = word(i) }
                i += 1
            }
        }
        if from == nil, value == nil || others.count > 1 { if asked, others.count > 1 { others.swapAt(0, 1) }; if !others.isEmpty { from = others.removeFirst() } }
        let to = others.first { $0 != from }
        return (value, from, to, to != nil && from != nil ? nil : odd)
    }

    /// Nobody asked for a currency that has no rate: then the two that everybody knows.
    private func common() { if plain, let r = rates, ids.contains(where: { r.rates[$0] == nil }) { ids = ["USD", "EUR"] } }

    override var every: Double? { 1800 }
    override func fetch() throws -> Any? {
        defer { hold(self) }
        do {
            if testMode { guard let d = DeskCurrency.sample else { throw C9Error("The exchange rates could not be fetched: there is no connection to open.er-api.com.") }; return try DeskRates.read(d) }
            return try DeskRates.now()
        } catch { return (error as? C9Error)?.msg ?? error.localizedDescription }
    }
    override func show(_ found: Any?) {
        tried = true
        if let r = found as? DeskRates {
            if rates == r { onChange(); return }
            rates = r; why = nil; common()
        } else { why = found as? String }
        nothing.stringValue = why ?? ""
        refresh()
    }
    override func changed() { DeskKeep.save(DeskCurrency.pairFile, ids) }
    override func long(_ id: String) -> String? { name(id) }
    override func convert(_ v: Decimal, _ from: String, _ to: String) -> Decimal? { rates?.turn(v, from, to) }
    /// As much after the point as the currency has: two digits for euros, none for yen.
    override func words(_ v: Decimal, _ id: String, asked: Bool) -> String {
        let f = NumberFormatter(); f.numberStyle = .currency; f.currencyCode = id
        let n = f.maximumFractionDigits
        if asked { return DeskNumber.text(v, digits: 15) }
        // (A few yen are not rounded to whole ones.)
        return v != 0 && abs(v) < 1 ? DeskNumber.text(v, digits: 4) : n == 0 && abs(v) < 100 ? DeskNumber.text(v, digits: 15, most: 2) : DeskNumber.text(v, digits: 15, least: n, most: n)
    }
    private func name(_ c: String) -> String { Locale.current.localizedString(forCurrencyCode: c) ?? c }
    override fileprivate func menu(_ side: Int) -> [NSMenuItem] {
        let have = rates?.rates ?? [:], mine = Locale.current.currency?.identifier
        func entry(_ c: String) -> NSMenuItem { DeskEntry("\(name(c)) (\(c))", on: c == ids[side]) { [weak self] in self?.choose(side, c) } }
        let top = ([mine].compactMap { $0 } + DeskCurrency.usual.filter { $0 != mine }).filter { have[$0] != nil }
        let rest = have.keys.filter { !top.contains($0) && name($0) != $0 }.sorted { name($0).localizedCompare(name($1)) == .orderedAscending }
        return top.map(entry) + (rest.isEmpty ? [] : [.separator()]) + rest.map(entry)
    }
    override func note() -> String {
        // What stands large above is not said again: then the other way round.
        let a = value == 1 && given == 0 ? 1 : 0
        guard let one = convert(1, ids[a], ids[1 - a]) else { return rates == nil ? "" : "There is no rate for \(rates?.rates[ids[0]] == nil ? ids[0] : ids[1])." }
        return "\(DeskNumber.text(1)) \(ids[a]) = \(DeskNumber.text(one, digits: 5)) \(ids[1 - a])"
    }
    override func place(_ w: CGFloat) -> CGFloat {
        let none = rates == nil
        nothing.isHidden = !none; retry.isHidden = !none || why == nil; source.isHidden = none; aged.isHidden = true
        guard let r = rates else {
            _ = pair(w, hidden: true)
            let h = fitHeight(nothing, w)
            nothing.frame = NSRect(x: -2, y: 0, width: w + 4, height: h)
            retry.frame = NSRect(x: 0, y: h + 11, width: retry.width, height: 28)
            return why == nil ? h : h + 39
        }
        let y = pair(w) + 5
        aged.isHidden = !tried || -r.of.timeIntervalSinceNow < 2.2 * 86_400
        // Their day begins at midnight in Greenwich. In America that is still the evening before.
        credit.stringValue = "Rates by ExchangeRate-API, " + r.of.formatted(Date.FormatStyle(timeZone: .gmt).day().month(.abbreviated).year())
        let sw = min(CardLook.width(credit.stringValue, credit.font!) + 8, w + 10)
        source.frame = NSRect(x: -5, y: y, width: sw, height: 19)
        lay(credit, 5, 2, sw - 10, 15)
        if aged.isHidden { return y + 18 }
        let h = fitHeight(aged, w)
        aged.frame = NSRect(x: -2, y: y + 18, width: w + 4, height: h)
        return y + 18 + h
    }
    override var said: String { rates == nil ? nothing.stringValue : super.said + "\n" + credit.stringValue + (aged.isHidden ? "" : "\n" + aged.stringValue) }
}

// MARK: - 10 colour

final class DeskColour: DeskBody {
    static var sample = ["#E0714A", "#2E6F95", "#F4F1DE", "#81B29A", "#3D405B", "#101010"]
    private static let file = "desk-colours", most = 8

    /// One way to write the colour. A press copies it.
    private final class Code: DeskPress {
        let kind = islandLabel(11.5, .medium, 0.52), value = islandLabel(12.5, .medium, 0.92), tick = Glyph()
        private let large: Bool
        init(_ k: String, large: Bool = false) {
            self.large = large
            super.init(frame: .zero)
            round = 7
            kind.stringValue = k; value.font = CardLook.digits(large ? 24 : 12.5, large ? .semibold : .medium)
            if large { value.textColor = white(1) }
            tick.isHidden = true
            for v in [kind, value, tick] as [NSView] { addSubview(v) }
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        func set(_ s: String) { value.stringValue = s; name = "Copy \(s)"; toolTip = name; action = { [weak self] in DeskDo.copy(s); self?.done() } }
        private func done() {
            tick.set("checkmark", large ? 13 : 10.5, .bold, CardLook.green); tick.isHidden = false; appear(tick)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self.map { CardLook.soften($0.tick); $0.tick.isHidden = true } }
        }
        override func setFrameSize(_ s: NSSize) {
            super.setFrameSize(s)
            let x: CGFloat = kind.stringValue.isEmpty ? 7 : 40, vw = CardLook.width(value.stringValue, value.font!), h: CGFloat = large ? 30 : 17
            lay(kind, 7, (s.height - 15) / 2, 34, 15); lay(value, x, (s.height - h) / 2, s.width - x - 8, h)
            tick.frame = NSRect(x: min(x + vw + 2, s.width - 18), y: 0, width: 16, height: s.height)
        }
    }
    private final class Disc: DeskPress {
        private let ring = CALayer(), dot = CALayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            shades = (0, 0, 0)
            dot.borderWidth = 1; dot.borderColor = white(0.18).cgColor; ring.borderColor = white(0.9).cgColor; ring.borderWidth = 1.5
            layer?.addSublayer(dot); layer?.addSublayer(ring)
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        func set(_ c: NSColor, on: Bool) { CardLook.still { dot.backgroundColor = c.cgColor; ring.isHidden = !on } }
        override func setFrameSize(_ s: NSSize) {
            super.setFrameSize(s)
            CardLook.still { ring.frame = bounds; ring.cornerRadius = s.height / 2; dot.frame = bounds.insetBy(dx: 3.5, dy: 3.5); dot.cornerRadius = dot.frame.height / 2 }
        }
    }

    private let patch = HostView(frame: .zero), hex = Code("", large: true), rgb = Code("RGB"), hsl = Code("HSL"), called = islandLabel(12, .regular, 0.66)
    private let hint = islandLabel(13, .regular, 0.66, lines: 3)
    private lazy var pick = IslandButton("Pick a \(DeskInk.title.lowercased())", symbol: "eyedropper", look: .accent) { [weak self] in self?.sample() }
    private var kept: [String], now: String?, discs: [Disc] = [], sampler: NSColorSampler?

    override init(_ a: [String: Any]) {
        let old = DeskKeep.load(DeskColour.file, [String].self) ?? (testMode ? DeskColour.sample : [])
        kept = old
        let said = word(a["hex"] ?? a["colour"] ?? a["color"], 40), asked = said.flatMap { DeskInk.read($0, loose: true) }.map(DeskInk.hex)
        now = said == nil ? old.first : asked          // (not another one in the place of one that is not understood)
        super.init(a)
        hint.stringValue = said.map { "“\(clean($0, 30))” is not understood here. A \(DeskInk.title.lowercased()) is written like #E0714A, or picked from the screen." }
            ?? "Take a \(DeskInk.title.lowercased()) from anywhere on the screen. A press on one of its codes copies it."
        patch.layer?.cornerRadius = 14; patch.layer?.cornerCurve = .continuous; patch.layer?.borderWidth = 1; patch.layer?.borderColor = white(0.14).cgColor
        add(patch, called, hex, rgb, hsl, hint, pick)
        fill()
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// macOS shows its own magnifier and gives back the one colour the person clicks on; Claude9 does not see the screen.
    private func sample() {
        guard DeskDo.may, sampler == nil else { return }
        let s = NSColorSampler(); sampler = s
        s.show { [weak self] c in
            guard let self else { return }
            self.sampler = nil
            guard let c else { return }
            let h = DeskInk.hex(c)
            self.kept.removeAll { $0 == h }
            self.kept = Array(([h] + self.kept).prefix(DeskColour.most)); self.now = h
            DeskKeep.save(DeskColour.file, self.kept)
            self.fill(); CardLook.soften(self.patch)
        }
    }
    private func fill() {
        if let n = now, let c = DeskInk.read(n) {
            CardLook.still { patch.layer?.backgroundColor = c.cgColor }
            let r = DeskInk.rgb(c), h = DeskInk.hsl(c)
            hex.set(n); rgb.set(r.map(String.init).joined(separator: ", ")); hsl.set("\(h[0])°, \(h[1])%, \(h[2])%")
            let s = c.accessibilityName
            called.stringValue = s.prefix(1).uppercased() + s.dropFirst()
        }
        discs.forEach { $0.removeFromSuperview() }
        discs = kept.map { k in
            let d = Disc(frame: .zero), c = DeskInk.read(k) ?? .black
            d.set(c, on: k == now); d.name = "\(c.accessibilityName), \(k)"; d.toolTip = k
            d.action = { [weak self] in guard let self else { return }; self.now = k; self.fill(); CardLook.soften(self.patch) }
            addSubview(d)
            return d
        }
        onChange()
    }
    override func place(_ w: CGFloat) -> CGFloat {
        let none = now == nil
        for v in [patch, called, hex, rgb, hsl] as [NSView] { v.isHidden = none }
        hint.isHidden = !none
        var y: CGFloat = 0
        if none {
            let h = fitHeight(hint, w)
            hint.frame = NSRect(x: -2, y: 0, width: w + 4, height: h); y = h + 13
        } else {
            let k: CGFloat = 96, x = k + 9
            patch.frame = NSRect(x: 0, y: 3, width: k, height: k)
            lay(called, x + 7, 2, w - x - 7, 16)
            hex.frame = NSRect(x: x, y: 18, width: w - x + 4, height: 34)
            rgb.frame = NSRect(x: x, y: 54, width: w - x + 4, height: 23)
            hsl.frame = NSRect(x: x, y: 77, width: w - x + 4, height: 23)
            y = k + 17
        }
        let s: CGFloat = 26, gap = (w + 7 - s * 8) / 7
        for (i, d) in discs.enumerated() { d.frame = NSRect(x: (CGFloat(i) * (s + gap)).rounded() - 3.5, y: y, width: s, height: s) }
        if !discs.isEmpty { y += s + 12 }
        pick.frame = NSRect(x: 0, y: y, width: pick.width + 6, height: 30)
        return y + 30
    }
    override var said: String { now == nil ? hint.stringValue : "\(called.stringValue), \(hex.value.stringValue), RGB \(rgb.value.stringValue), HSL \(hsl.value.stringValue)" }
}

// MARK: - 11 dictionary

/// An entry of macOS's dictionaries, taken apart. They come as one run of plain text: "word | sound | noun 1 meaning:
/// example | example. • finer meaning. 2 …  ORIGIN …".
struct DeskMeaning {
    struct Sense { var number: Int?, marks = "", text = "", examples: [String] = [], fine = false }
    struct Part { var kind = "", forms = "", senses: [Sense] = [] }
    var head = "", beats = "", sound = "", parts: [Part] = [], origin = ""

    private static let kinds = "plural noun|proper noun|mass noun|modal verb|auxiliary verb|combining form|cardinal number|ordinal number|possessive determiner|possessive pronoun|relative pronoun|relative adverb|interrogative adverb|interrogative pronoun|noun|verb|adjective|adverb|preposition|conjunction|pronoun|exclamation|interjection|determiner|predeterminer|abbreviation|prefix|suffix|contraction|symbol|article|numeral|number"
    /// What is said about the use of a word before its meaning: "informal", "mainly British English", "Cricket". Some of
    /// them count only before a new beginning, for a meaning can start with such a word too: "formal and dignified".
    private static let uses = "^(?:(?:(?:chiefly|mainly|especially|usually) )?(?:British|North American|US|Australian|New Zealand|Canadian|Scottish|Irish|Northern Irish|Indian|South African|West Indian)(?: English)?"
        + "|informal|archaic|dated|vulgar slang|derogatory|humorous|dialect|trademark|euphemistic|ironic|Music|Baseball|Basketball|Cricket|Tennis|Sport|Sports|Football|American Football|Soccer|Rugby|Golf|Boxing|Bowling|Ice [Hh]ockey|Chess|Bridge"
        + "|Computing|Printing|Sailing|Nautical|Military|Medicine|Anatomy|Physiology|Surgery|Law|Grammar|Linguistics|Phonetics|Prosody|Rhetoric|Physics|Chemistry|Biochemistry|Biology|Genetics|Ecology|Zoology|Botany|Geology|Meteorology"
        + "|Astronomy|Astrology|Mathematics|Statistics|Geometry|Logic|Philosophy|Psychology|Psychoanalysis|Finance|Economics|Commerce|Stock Market|Architecture|Archaeology|Engineering|Electronics|Telecommunications|Mining|Photography|Heraldry"
        + "|Theater|Theatre|Ballet|Theology|Christian Church|Roman Catholic Church|Judaism|Islam|Hinduism|Buddhism|Horticulture"
        + "|(?:formal|literary|technical|historical|rare|offensive|figurative|poetic)(?=(?:, [A-Za-z]+)? (?:(?:an?|the|used|be|become) |[(‘“])))(?:, | )(?!(?:and|or|to|in|but|of|as) )(?=\\S)"
    private static func cut(_ s: String, _ p: String) -> [NSTextCheckingResult] { (try? NSRegularExpression(pattern: p))?.matches(in: s, range: NSRange(location: 0, length: (s as NSString).length)) ?? [] }

    static func read(_ raw: String) -> DeskMeaning {
        var m = DeskMeaning()
        var all = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // "mouse noun (plural mice | mīs |) | mous | 1 …": in the order of all the others.
        if let r = cut(all, "^([^|(]{1,60}?) (\(kinds)) (\\((?:[^()]|\\([^()]*\\))*\\)(?: \\[[^\\]]*\\])*) \\| ([^|]+) \\| ").first {
            let a = all as NSString, g = (1...4).map { a.substring(with: r.range(at: $0)) }
            all = "\(g[0]) | \(g[3]) | \(g[1]) \(g[2]) " + a.substring(from: NSMaxRange(r.range))
        }
        let t = all.components(separatedBy: " | ")
        guard t.count > 2, t[0].count < 90, t[1].count < 120 else {
            // Another dictionary with another form: its words as they are.
            let first = all.split(separator: " ").first.map(String.init) ?? all
            m.head = first; m.parts = [Part(senses: [Sense(text: String(all.dropFirst(first.count)).trimmingCharacters(in: .whitespaces))])]
            return m
        }
        // "serendipity ser·en·dip·i·ty", "light 1", "second 1 sec·ond", "ice cream ice cream"
        var h = t[0].split(separator: " ").map(String.init)
        if let i = h.indices.dropFirst().last(where: { Int(h[$0]).map { $0 < 30 } ?? false }) { h.remove(at: i) }
        // "record rec·ordnoun": the kind of word sticks to it.
        var stuck = ""
        if h.count == 2, let k = cut(h[1], "(\(kinds))$").first {
            let b = (h[1] as NSString).substring(to: k.range.location)
            if b.replacingOccurrences(of: "·", with: "") == h[0] { stuck = (h[1] as NSString).substring(from: k.range.location) + " "; h[1] = b }
        }
        if h.count > 1, h.count % 2 == 0 {
            let a = h.prefix(h.count / 2).joined(separator: " "), b = h.suffix(h.count / 2).joined(separator: " ")
            if b.replacingOccurrences(of: "·", with: "") == a { h = Array(h.prefix(h.count / 2)); if b != a { m.beats = b } }
        }
        m.head = h.joined(separator: " "); m.sound = t[1].trimmingCharacters(in: .whitespaces)
        var rest = stuck + t.dropFirst(2).joined(separator: " | ")
        // What follows the meanings stands under headings in capitals.
        var ends: [(String, NSRange)] = cut(rest, "(?<=[.!?’”)\\]] )(PHRASES|PHRASAL VERBS|DERIVATIVES|USAGE|ORIGIN)(?= )").map { ((rest as NSString).substring(with: $0.range), $0.range) }
        if ends.isEmpty { ends = cut(rest, "^(ORIGIN)(?= )").map { ("ORIGIN", $0.range) } }
        if let o = ends.first(where: { $0.0 == "ORIGIN" }) { m.origin = sentences((rest as NSString).substring(from: NSMaxRange(o.1)).trimmingCharacters(in: .whitespaces), 260) }
        if let f = ends.first { rest = (rest as NSString).substring(to: f.1.location) }

        let heads = cut(rest, "(?:^|(?<=[.!?’”] )|(?<=[.!?]\\. )|(?<=\\) ))(\(kinds))(?= [\\[(\\p{Ll}\\p{Lu}1•])")
        let s = rest as NSString
        // What stands before the first of them is not lost.
        if heads.isEmpty || heads[0].range.location > 25 { m.parts = [Part(senses: senses(s.substring(to: heads.first?.range.location ?? s.length)))] }
        for (i, k) in heads.enumerated() {
            let to = i + 1 < heads.count ? heads[i + 1].range.location : s.length, from = NSMaxRange(k.range)
            var body = s.substring(with: NSRange(location: from, length: to - from)).trimmingCharacters(in: .whitespaces)
            var p = Part(kind: s.substring(with: k.range))
            // "(runs) (, running | ˈrəniNG |) (past; ran | ran |)": its forms, if they are that and not a note on its use.
            var forms: [String] = []
            while let e = body.range(of: "^\\((?:[^()]|\\([^()]*\\))*\\)", options: .regularExpression) {
                let inner = body[e].dropFirst().dropLast()
                if ["the ", "of ", "also ", "especially ", "in "].contains(where: inner.hasPrefix) || inner.count > 140 { break }
                let bare = inner.replacingOccurrences(of: "\\|[^|]*\\|", with: "", options: .regularExpression)
                    .replacingOccurrences(of: "(participle|past|present|plural|singular|comparative|superlative); ?", with: "$1 ", options: .regularExpression).replacingOccurrences(of: ";", with: ",")
                    .split(separator: " ").joined(separator: " ").replacingOccurrences(of: " ,", with: ",").trimmingCharacters(in: CharacterSet(charactersIn: ", "))
                if let r = bare.range(of: "^(past and past participle |past participle |past |plural )?or ", options: .regularExpression), let l = forms.popLast() { forms.append(l + " or " + bare[r.upperBound...]) }
                else if !bare.isEmpty { forms.append(bare) }
                body = body[e.upperBound...].trimmingCharacters(in: .whitespaces)
            }
            // "[no object] | mous | 1 …": said once more, for a verb that sounds the same or not.
            body = body.replacingOccurrences(of: "^((?:\\[[^\\]]*\\] )*)\\| [^|]{1,60} \\| ", with: "$1", options: .regularExpression)
            // "[with object] 1 …" holds for all that follow.
            if let r = body.range(of: "^(\\[[^\\]]*\\] )+(?=1 )", options: .regularExpression) { forms.append(body[r].filter { !"[]".contains($0) }.trimmingCharacters(in: .whitespaces)); body = String(body[r.upperBound...]) }
            p.forms = forms.joined(separator: ", ")
            p.senses = senses(body)
            if !p.senses.isEmpty { m.parts.append(p) }
        }
        return m
    }
    private static func senses(_ raw: String) -> [Sense] {
        var out: [Sense] = [], body = raw.trimmingCharacters(in: .whitespaces), n = 1
        var pieces: [(Int?, String)] = []
        if body.hasPrefix("1 ") {
            body.removeFirst(2)
            while true {
                // The next number, best after the end of a sentence: numbers stand in the meanings as well.
                let s = body as NSString, all = cut(body, "(?<=\\S )\(n + 1)(?= [\\[(\\p{L}])")
                func after(_ r: NSTextCheckingResult) -> Bool { ".!?)’”:".contains(s.substring(with: NSRange(location: r.range.location - 2, length: 1))) }
                func bracket(_ r: NSTextCheckingResult) -> Bool { "[(".contains(s.substring(with: NSRange(location: NSMaxRange(r.range) + 1, length: 1))) }
                func used(_ r: NSTextCheckingResult) -> Bool { s.substring(from: NSMaxRange(r.range) + 1).range(of: uses, options: .regularExpression) != nil }
                guard let hit = all.first(where: after) ?? all.first(where: bracket) ?? all.first(where: used) else { pieces.append((n, body)); break }
                pieces.append((n, s.substring(to: hit.range.location))); body = s.substring(from: NSMaxRange(hit.range)); n += 1
            }
        } else { pieces = [(nil, body)] }
        for (k, p) in pieces {
            for (i, q) in p.components(separatedBy: "• ").enumerated() {
                var x = Sense(number: i == 0 ? k : nil, fine: i > 0), t = q.trimmingCharacters(in: .whitespaces)
                while t.hasPrefix("["), let e = t.range(of: "]") {
                    x.marks += (x.marks.isEmpty ? "" : ", ") + t[t.index(after: t.startIndex)..<e.lowerBound]
                    t = t[e.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " :"))
                }
                while let r = t.range(of: uses, options: .regularExpression) { x.marks += (x.marks.isEmpty ? "" : ", ") + t[r].trimmingCharacters(in: CharacterSet(charactersIn: ", ")); t = String(t[r.upperBound...]) }
                // The names of science after an animal or a plant are small print.
                if let r = t.range(of: "(?<=[.)]) (Genus|Genera|Family|Families|Order|Suborder|Infraorder|Superfamily|Subfamily|Class|Subclass|Phylum|Subphylum|Division|Tribe) \\p{Lu}", options: .regularExpression) { t = String(t[..<r.lowerBound]) }
                if let c = t.range(of: ": ") {
                    x.examples = t[c.upperBound...].components(separatedBy: " | ").map { e in
                        // Longer notes follow some of the examples: only the example itself.
                        sentences(e.replacingOccurrences(of: "^(\\[[^\\]]*\\] ?:? ?)+", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces), 0)
                    }.filter { !$0.isEmpty }
                    t = String(t[..<c.lowerBound])
                }
                x.text = sentences(t, 160)
                if !x.text.isEmpty || !x.examples.isEmpty { out.append(x) }
            }
        }
        return out
    }
    /// The first sentence, and more of them up to so many letters.
    private static func sentences(_ s: String, _ most: Int) -> String {
        var end = s.count
        for r in cut(s, "[.!?][’”)]? (?=[\\p{Lu}‘“])") where r.range.location >= most / 2 { end = r.range.location + r.range.length - 1; break }
        return (s as NSString).substring(to: min(end, (s as NSString).length)).trimmingCharacters(in: CharacterSet(charactersIn: " .;"))
    }
}

final class DeskDictionary: DeskBody {
    struct Found: Equatable { let asked: String, text: String? }
    /// Made up, in the form of macOS's dictionaries.
    static var sample: [String: String]? = testMode ? [
        "tadpole": "tadpole tad·pole | ˈtadˌpōl | noun the young of a frog or toad, living in water and breathing through gills: the pond was full of tadpoles | [as modifier] : a tadpole tail. • informal a small child who will not leave the bath. • British a pet that sleeps in the notch of a screen. ORIGIN late Middle English: from a word for a toad and a word for a round head.",
        "draw": "draw | drô | verb (draws) (, drawing | ˈdrôiNG |) (past; drew | dro͞o |) (past participle; drawn | drôn |) 1 [with object] make a picture of (something) with lines: she drew a map on the back of the ticket | [no object] : he draws every evening. • [with object] trace (a line) on a surface. 2 [with object] pull (something) along behind: a cart drawn by two horses. 3 [no object, with adverbial] come nearer in time or space: the evening drew to a close. noun 1 a game that ends with both sides level: the match ended in a draw. 2 a person or thing that many people come to see: the penguins are the biggest draw. PHRASES draw the line set a limit. ORIGIN Old English, of Germanic origin.",
    ] : nil
    private static let lock = NSLock()

    private let glass = Glyph(), field = CardField("Look up a word", size: 24), cover = DeskPress(frame: .zero), sound = islandLabel(12.5, .regular, 0.66), book = NSTextField(wrappingLabelWithString: "")
    private lazy var scroll = DeskScroll(book)
    private let none = islandLabel(13, .regular, 0.66, lines: 4)
    private lazy var more = IslandButton("Open in Dictionary", look: .plain) { [weak self] in
        if let w = self?.asked.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed), let u = URL(string: "dict://" + w) { DeskDo.open(u) }
    }
    private var asked: String, entry: DeskMeaning?, missing = false, near: [IslandButton] = []

    override init(_ a: [String: Any]) {
        asked = word(a["word"] ?? a["text"], 200).map(DeskDictionary.wanted) ?? (testMode && a["word"] == nil ? "tadpole" : "")
        super.init(a)
        field.font = islandFont(24, .semibold); field.stringValue = asked
        field.onReturn = { [weak self] s in self?.ask(s) }
        cover.shades = (0, 0.08, 0.14); cover.name = "Look up a word"
        cover.action = { [weak self] in
            guard let self, let w = self.window else { return }
            CardKeys.take(w)
            if w.makeFirstResponder(self.field) { self.cover.isHidden = true; self.field.currentEditor()?.selectAll(nil) }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(left), name: NSControl.textDidEndEditingNotification, object: field)
        book.isSelectable = false
        glass.set("magnifyingglass", 15, .semibold, CardLook.solid(0.52))
        add(glass, field, cover, sound, scroll, none, more)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    /// "define serendipity", "what does ‘tadpole’ mean?": the word that is asked for.
    static func wanted(_ s: String) -> String {
        let bare = s.trimmingCharacters(in: CharacterSet(charactersIn: " ?!.,:;\"'“”„‘’«»"))
        for p in ["^(?:please )?(?:define|look up|definition of|define the word|(?:what is |what’s |what's )?the (?:meaning|definition) of|meaning of|was bedeutet|définition de|qué significa|que significa)(?: the word| the term| das wort)? (.+)$",
                  "^what (?:does|do) (?:the word )?(.+?) mean$", "^(.+?) (?:definition|meaning)$"] {
            if let r = try? NSRegularExpression(pattern: p, options: .caseInsensitive), let m = r.firstMatch(in: bare, range: NSRange(bare.startIndex..., in: bare)), let g = Range(m.range(at: 1), in: bare) {
                return String(bare[g].trimmingCharacters(in: CharacterSet(charactersIn: " \"'“”„‘’«»")).prefix(60))
            }
        }
        return String((bare.isEmpty ? s : bare).prefix(60))
    }
    @objc private func left() {
        cover.isHidden = false
        guard let s = word(field.stringValue, 60) else { field.stringValue = entry?.head ?? asked; return }          // emptied: the old word again
        if s.lowercased() != (entry?.head ?? asked).lowercased(), s != asked { ask(s) }
    }
    private func ask(_ s: String) {
        guard let w = word(s, 60) else { return }
        asked = w; look()
    }

    override func fetch() throws -> Any? {
        defer { hold(self) }
        let w: String = DispatchQueue.main.sync { asked }
        guard !w.isEmpty else { return nil }
        if let s = DeskDictionary.sample { return Found(asked: w, text: s[w.lowercased()]) }
        DeskDictionary.lock.lock(); defer { DeskDictionary.lock.unlock() }
        // As it was written, then without its capitals ("Tadpole" at the beginning of a sentence), and as Americans write
        // it: they find "unicolor" for "colour". What begins with another letter is only taken when there is nothing else.
        var far: String?
        for t in [w, w.lowercased(), w.lowercased().replacingOccurrences(of: "our", with: "or")] {
            guard let d = DCSCopyTextDefinition(nil, t as CFString, CFRange(location: 0, length: (t as NSString).length))?.takeRetainedValue() as String?, let a = d.first, let b = t.first else { continue }
            if DeskMeasure.fold(String(a)) == DeskMeasure.fold(String(b)) { return Found(asked: w, text: d) }
            far = far ?? d
        }
        return Found(asked: w, text: far)
    }
    override func show(_ found: Any?) {
        guard let f = found as? Found else { onChange(); return }
        guard f.asked == asked else { look(); return }          // another word meanwhile
        near.forEach { $0.removeFromSuperview() }; near = []
        missing = f.text == nil
        entry = f.text.map(DeskMeaning.read)
        if let e = entry {
            if cover.isHidden == false { field.stringValue = e.head }
            sound.stringValue = [e.beats, e.sound.isEmpty ? "" : "| \(e.sound) |"].filter { !$0.isEmpty }.joined(separator: "   ")
            book.attributedStringValue = DeskDictionary.page(e)
            CardLook.soften(book); scroll.toTop()
        } else {
            none.stringValue = "“\(clean(asked, 26))” is not in the dictionaries that are switched on. Others can be added in the settings of the Dictionary app."
            // (macOS's spelling, on this Mac as well.)
            let r = NSRange(location: 0, length: (asked as NSString).length)
            for g in (testMode ? ["tadpole"] : NSSpellChecker.shared.guesses(forWordRange: r, in: asked, language: nil, inSpellDocumentWithTag: 0) ?? []).prefix(3) {
                let b = IslandButton(g) { [weak self] in self?.field.stringValue = g; self?.ask(g) }
                near.append(b); addSubview(b)
            }
        }
        onChange()
    }

    private static func page(_ e: DeskMeaning) -> NSAttributedString {
        let out = NSMutableAttributedString()
        func add(_ runs: [(String, NSFont, CGFloat)], before: CGFloat, indent: CGFloat = 0, first: CGFloat? = nil) {
            let p = NSMutableParagraphStyle()
            p.paragraphSpacingBefore = out.length == 0 ? 0 : before; p.lineSpacing = 2; p.headIndent = indent; p.firstLineHeadIndent = first ?? indent
            p.tabStops = [NSTextTab(textAlignment: .left, location: indent)]
            if out.length > 0 { out.append(NSAttributedString(string: "\n")) }
            for (s, f, a) in runs where !s.isEmpty { out.append(NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: white(a), .paragraphStyle: p])) }
        }
        let plain = islandFont(13.5), small = islandFont(12.5), bold = islandFont(12.5, .semibold)
        var lines = 0
        for p in e.parts {
            guard lines < 60 else { break }
            if !p.kind.isEmpty { add([(p.kind, bold, 0.66), (p.forms.isEmpty ? "" : "   " + p.forms, islandFont(12), 0.52)], before: 13) }
            let numbered = p.senses.contains { $0.number != nil }, side: CGFloat = numbered ? 19 : 0
            for s in p.senses {
                guard lines < 60 else { break }
                lines += 1
                let mark = s.marks.isEmpty ? "" : s.marks + "  "
                if s.fine { add([("•\t", plain, 0.52), (mark, small, 0.52), (s.text, plain, 0.92)], before: 5, indent: side + 12, first: side) }
                else if let n = s.number { add([("\(n)\t", CardLook.digits(13.5, .semibold), 0.66), (mark, small, 0.52), (s.text, plain, 0.92)], before: lines == 1 ? 5 : 9, indent: side, first: 0) }
                else { add([(mark, small, 0.52), (s.text, plain, 0.92)], before: 5) }
                for x in s.examples.prefix(s.fine ? 1 : 2) { add([(x, small, 0.52)], before: 2, indent: side + (s.fine ? 12 : 0)) }
            }
        }
        if !e.origin.isEmpty { add([("Origin", bold, 0.66)], before: 13); add([(e.origin, small, 0.66)], before: 4) }
        return out
    }

    override func live(_ on: Bool) { super.live(on); if !on { rest(window) } }
    override func wheel(_ e: NSEvent) { scroll.wheel(e) }
    override func place(_ w: CGFloat) -> CGFloat {
        let blank = entry == nil && !missing
        glass.isHidden = !blank; sound.isHidden = entry == nil || sound.stringValue.isEmpty; scroll.isHidden = entry == nil; none.isHidden = !missing; more.isHidden = blank
        let x: CGFloat = blank ? 25 : 0
        glass.frame = NSRect(x: 0, y: 4, width: 18, height: 24)
        lay(field, x, 0, w - x, 31)
        cover.frame = NSRect(x: -7, y: 0, width: w + 14, height: 32)
        var y: CGFloat = 32
        if blank { return y }
        if missing {
            let h = fitHeight(none, w)
            none.frame = NSRect(x: -2, y: y + 5, width: w + 4, height: h); y += h + 15
            var bx: CGFloat = 0
            for b in near { b.isHidden = bx + b.width > w; b.frame = NSRect(x: bx, y: y, width: b.width, height: 27); bx += b.width + 7 }
            if !near.isEmpty { y += 27 }
            more.isHidden = true
            return y
        }
        if !sound.isHidden { lay(sound, 0, y + 1, w, 17); y += 19 }
        y += 11
        let need = ceil(book.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: w + 4, height: 100_000)).height ?? 0)
        y += scroll.fit(x: -2, y: y, width: w + 4, need: need, most: 300) + 9
        more.frame = NSRect(x: -6, y: y, width: more.width, height: 24)
        return y + 20
    }
    override var said: String {
        guard let e = entry else { return missing ? none.stringValue : "Type a word to look it up." }
        return "\(e.head)\n" + book.stringValue
    }
}

// MARK: - 12 translator

/// The languages macOS translates, by its own list once it was asked.
private enum DeskTongues {
    private static let lock = NSLock()
    private static var known = ["ar", "de", "en", "es", "fr", "hi", "id", "it", "ja", "ko", "nl", "pl", "pt", "ru", "th", "tr", "uk", "vi", "zh", "zh-TW"], asked = false
    static var all: [String] { lock.withLock { known } }
    static var open: Bool { lock.withLock { !asked } }
    /// One of each: the translator makes no difference between the English of ten countries.
    static func take(_ l: [String]) {
        let few = l.filter { i in !i.contains("-") || i == "zh-TW" || !l.contains(String(i.prefix(2))) }
        if !few.isEmpty { lock.withLock { known = few; asked = true } }
    }
}

/// Apple's translator on this Mac. No word of it goes to a server.
final class DeskTranslator: DeskBody {
    enum Answer: Equatable {
        case nothing, done(String, from: String), same(String), absent(from: String, to: String), cannot(from: String, to: String), old, silent
    }
    private struct Reply { let text: String, to: String, answer: Answer }
    /// What it would answer, for pictures and tests.
    static var sample: ((_ text: String, _ to: String) -> Answer)? = testMode ? { t, to in
        if t.isEmpty { return .nothing }
        return [ "de": "Der Zug kommt um zehn vor sieben an. Können wir uns am Haupteingang treffen?", "fr": "Le train arrive à sept heures moins dix. On se retrouve à l’entrée principale ?",
                 "es": "El tren llega a las siete menos diez. ¿Quedamos en la entrada principal?"][to].map { .done($0, from: "en") } ?? .absent(from: "en", to: to)
    } : nil
    private static let file = "desk-translator", most = 10_000, settings = "x-apple.systempreferences:com.apple.Localization-Settings.extension"

    private let input = CardText.make(size: 14.5), hint = islandLabel(14.5, .regular, 0.36), rule = NSView(), from = islandLabel(12, .regular, 0.66), arrow = Glyph(), to = DeskChoice(size: 12.5)
    private let answer = DeskPress(frame: .zero), words = islandLabel(16, .medium, 1, lines: 0), tick = Glyph(), note = islandLabel(12.5, .regular, 0.66, lines: 5)
    private lazy var upper = DeskScroll(input)
    private lazy var lower = DeskScroll(answer)
    private lazy var open = IslandButton("Open Settings", look: .accent) { DeskDo.open(URL(string: DeskTranslator.settings)!) }
    private var goal: String, last = Answer.nothing, wait: DispatchWorkItem?, working = false, wrote = false, strange: String?

    override init(_ a: [String: Any]) {
        let own = Locale.preferredLanguages.map { Locale.Language(identifier: $0).minimalIdentifier }
        let first = own.first ?? "en"
        let wish = word(a["text"], 200_000).map(DeskTranslator.wish)
        goal = word(a["to"], 40).flatMap(DeskTranslator.language) ?? wish?.to ?? DeskKeep.load(DeskTranslator.file, String.self) ?? own.dropFirst().first { !$0.hasPrefix(first.prefix(2)) } ?? (first.hasPrefix("en") ? "es" : "en")
        super.init(a)
        if let t = word(a["to"], 40), DeskTranslator.language(t) == nil { strange = t }
        input.string = wish?.text ?? (testMode && a["text"] == nil ? "The train arrives at ten to seven. Can we meet at the main entrance?" : "")
        input.selectedTextAttributes = [.backgroundColor: petAccent.withAlphaComponent(0.45)]
        input.setAccessibilityLabel("Text to translate")
        input.onEdit = { [weak self] _ in self?.edited() }
        hint.stringValue = "Type or paste something"
        rule.wantsLayer = true; rule.layer?.backgroundColor = white(0.08).cgColor
        arrow.set("arrow.right", 10.5, .semibold, CardLook.solid(0.52))
        answer.addSubview(words); answer.addSubview(tick); answer.round = 10; tick.isHidden = true
        to.list = { [weak self] in self?.menu() ?? [] }; to.what = "Into"
        add(hint, upper, rule, from, arrow, to, lower, note, open)
        fill()
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// "translate good morning into German" is a wish with a text in it; everything else is the text itself.
    static func wish(_ s: String) -> (text: String, to: String?) {
        guard let r = try? NSRegularExpression(pattern: "^(?:please )?(?:translate|übersetze|übersetz|traduis|traduce) (.+?) (?:into|to|in|ins|auf|en|al)(?: das| the)? (\\p{L}+(?: \\p{L}+)?)[.!]?$", options: [.caseInsensitive, .dotMatchesLineSeparators]),
              let m = r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let t = Range(m.range(at: 1), in: s), let l = Range(m.range(at: 2), in: s), let to = language(String(s[l])) else { return (s, nil) }
        return (s[t].trimmingCharacters(in: CharacterSet(charactersIn: " :\"“”„«»")), to)
    }
    static func name(_ id: String) -> String {
        let s = Locale.current.localizedString(forIdentifier: id) ?? Locale.current.localizedString(forLanguageCode: id) ?? id
        return s.prefix(1).uppercased() + s.dropFirst()
    }
    /// "German", "de", "deutsch", "pt-BR".
    static func language(_ raw: String) -> String? {
        let s = DeskMeasure.fold(raw.trimmingCharacters(in: .whitespacesAndNewlines)), ids = DeskTongues.all
        if let i = ids.first(where: { $0.lowercased() == s.replacingOccurrences(of: "_", with: "-") }) { return i }
        if s.count == 5, s.contains("-") || s.contains("_") { return language(String(s.prefix(2))) }
        let all = ids + Locale.LanguageCode.isoLanguageCodes.map(\.identifier).filter { $0.count == 2 }
        for l in [Locale.current, Locale(identifier: "en"), Locale(identifier: "de"), Locale(identifier: "fr"), Locale(identifier: "es")] {
            if let i = all.first(where: { (l.localizedString(forLanguageCode: $0)).map(DeskMeasure.fold) == s }) { return i }
        }
        return all.first { i in (Locale(identifier: i).localizedString(forLanguageCode: i)).map(DeskMeasure.fold) == s }
    }
    private func menu() -> [NSMenuItem] {
        let ids = DeskTongues.all
        return (ids.contains(goal) ? ids : ids + [goal]).map { ($0, DeskTranslator.name($0)) }.sorted { $0.1.localizedCompare($1.1) == .orderedAscending }
            .map { i, n in DeskEntry(n, on: i == goal) { [weak self] in self?.aim(i) } }
    }
    private func aim(_ id: String) { goal = id; strange = nil; DeskKeep.save(DeskTranslator.file, id); last = .nothing; fill(); start() }
    private func edited() {
        wrote = true; fill()
        wait?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.start() }
        wait = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }
    private func start() { working = !input.string.isEmpty; fill(); look() }
    private var source: String { word(input.string, DeskTranslator.most) ?? "" }

    /// It looks again by itself while a language is missing (the person may be loading it just now), or when there was no answer.
    override var every: Double? { 5 }
    private var asked = Date.distantPast
    private var settled: Bool {
        guard !working, asked != .distantPast else { return false }
        switch last { case .absent: return false; case .silent: return -asked.timeIntervalSinceNow < 30; default: return true }
    }
    override func fetch() throws -> Any? {
        defer { hold(self) }
        let (text, goal, rest): (String, String, Bool) = DispatchQueue.main.sync {
            let r = settled
            if !r { asked = Date() }
            return (source, self.goal, r)
        }
        if rest { return nil }
        if let s = DeskTranslator.sample { return Reply(text: text, to: goal, answer: s(text, goal)) }
        guard #available(macOS 26.0, *) else { return Reply(text: text, to: goal, answer: .old) }
        return Reply(text: text, to: goal, answer: DeskTranslator.ask(text, goal))
    }
    /// The language of a text. One or two words look like several: then rather one that the person speaks and that is not the
    /// one to translate into.
    static func tongue(_ text: String, not goal: String) -> String? {
        func id(_ l: NLLanguage) -> String { ["zh-Hans": "zh", "zh-Hant": "zh-TW"][l.rawValue] ?? l.rawValue }
        let r = NLLanguageRecognizer()
        r.processString(String(text.prefix(1000)))
        let all = r.languageHypotheses(withMaximum: 40), known = DeskTongues.all, own = Locale.preferredLanguages.map { Locale.Language(identifier: $0).minimalIdentifier }
        guard let best = all.max(by: { $0.value < $1.value }) else { return nil }
        if (best.value > 0.9 && known.contains(id(best.key))) || text.count > 60 { return id(best.key) }
        // (Less than three words in a language that the translator does not know are most likely in another one.)
        let mine = all.filter { known.contains(id($0.key)) }
        return (text.split(whereSeparator: \.isWhitespace).count < 3 && !mine.isEmpty ? mine : all).map { l, p in (id(l), p * (own.contains(id(l)) ? 4 : 1) * (known.contains(id(l)) ? 3 : 1) * (id(l) == goal ? 0.3 : id(l) == "zh-TW" ? 0.8 : 1)) }.max { $0.1 < $1.1 }?.0
    }
    /// Background thread; it waits for an answer at most a quarter of a minute.
    @available(macOS 26.0, *) private static func ask(_ text: String, _ goal: String) -> Answer {
        final class Box { let lock = NSLock(); var answer: Answer?; func put(_ a: Answer) { lock.withLock { if answer == nil { answer = a } } } }
        let box = Box(), done = DispatchSemaphore(value: 0), from = tongue(text, not: goal) ?? ""
        let task = Task.detached(priority: .userInitiated) {
            defer { done.signal() }
            let a = LanguageAvailability()
            if DeskTongues.open { DeskTongues.take(await a.supportedLanguages.map(\.minimalIdentifier)) }
            guard !text.isEmpty else { box.put(.nothing); return }
            guard !from.isEmpty else { box.put(.cannot(from: "", to: goal)); return }
            guard from.prefix(2) != goal.prefix(2) || from.hasPrefix("zh") && from != goal else { box.put(.same(goal)); return }
            let s = Locale.Language(identifier: from), t = Locale.Language(identifier: goal)
            switch await a.status(from: s, to: t) {
            case .unsupported: box.put(.cannot(from: from, to: goal))
            case .supported: box.put(.absent(from: from, to: goal))
            default:
                do { box.put(.done(try await TranslationSession(installedSource: s, target: t).translate(text).targetText, from: from)) }
                catch { box.put(TranslationError.notInstalled ~= error ? .absent(from: from, to: goal) : TranslationError.unsupportedLanguagePairing ~= error ? .cannot(from: from, to: goal) : .silent) }
            }
        }
        if done.wait(timeout: .now() + 15) == .timedOut { task.cancel(); return .silent }
        return box.lock.withLock { box.answer } ?? .silent
    }
    override func show(_ found: Any?) {
        guard let r = found as? Reply else { return }
        guard r.text == source, r.to == goal else { look(); return }         // more was written meanwhile
        let new = last != r.answer || working
        working = false; last = r.answer
        guard new else { return }
        fill()
        if case .done = r.answer { CardLook.soften(words); lower.toTop() }
    }
    private func fill() {
        hint.isHidden = !input.string.isEmpty
        let r = fromRight(input.string)
        if (input.alignment == .right) != r { input.alignment = r ? .right : .left; input.baseWritingDirection = r ? .rightToLeft : .natural }
        to.title = DeskTranslator.name(goal)
        var source = "", says = ""
        switch last {
        case .nothing: break
        case .done(let t, let f):
            words.stringValue = t; source = f
            words.alignment = fromRight(t) ? .right : .left; words.baseWritingDirection = fromRight(t) ? .rightToLeft : .natural
            if input.string.count > DeskTranslator.most + 50 { says = "Only the first \(DeskNumber.count(DeskTranslator.most)) letters were translated." }
        case .same(let l): source = l; says = "This is \(DeskTranslator.name(l)) already. Choose another language above."
        case .absent(let f, let t):
            source = f
            says = "macOS does not have \(DeskTranslator.name(f)) and \(DeskTranslator.name(t)) for translating yet. Both can be loaded in System Settings › General › Language & Region › Translation Languages."
        case .cannot(let f, let t): says = f.isEmpty ? "macOS does not recognise the language." : "macOS cannot translate from \(DeskTranslator.name(f)) into \(DeskTranslator.name(t))."
        case .old: says = "Translating here needs macOS 26 or later. Until then: select the text in any app, then Control-click it and choose Translate."
        case .silent: says = "macOS’s translator did not answer. Try again in a moment."
        }
        if input.string.isEmpty, last != .old { says = "" }
        if says.isEmpty, let strange { says = "No language is known here as “\(clean(strange, 30))”. Choose one above." }
        note.stringValue = says
        arrow.isHidden = input.string.isEmpty || source.isEmpty
        from.stringValue = arrow.isHidden ? (working ? "Translating into" : "Into") : DeskTranslator.name(source)
        words.alphaValue = working ? 0.5 : 1
        if case .done(let t, _) = last { answer.name = "Copy the translation"; answer.toolTip = "Copy"; answer.action = { [weak self] in DeskDo.copy(t); self?.copied() } }
        onChange()
    }
    private func copied() {
        tick.set("checkmark", 12, .bold, CardLook.green); tick.isHidden = false; appear(tick)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self.map { CardLook.soften($0.tick); $0.tick.isHidden = true } }
    }
    override func live(_ on: Bool) { super.live(on); if !on { wait?.cancel(); rest(window) } }
    override func wheel(_ e: NSEvent) { (convert(e.locationInWindow, from: nil).y < rule.frame.minY ? upper : lower).wheel(e) }
    override func place(_ w: CGFloat) -> CGFloat {
        let h = upper.fit(x: 0, y: 0, width: w, need: max(input.height(w), 38), most: 130)
        if wrote { wrote = false; upper.follow(input) }
        lay(hint, 0, 0, w, 20)
        var y = h + 11
        rule.frame = NSRect(x: 0, y: y, width: w, height: 1); y += 11
        let fw = min(CardLook.width(from.stringValue, from.font!), w * 0.42), known = !arrow.isHidden
        lay(from, 0, y + 5, fw, 16); arrow.frame = NSRect(x: fw + 1, y: y, width: 18, height: 26)
        let tx = known ? fw + 26 : fw + 5
        to.frame = NSRect(x: tx, y: y, width: min(to.width, w - tx), height: 26)
        y += 26
        var shown = false
        if case .done = last, !input.string.isEmpty { shown = true }
        lower.isHidden = !shown; note.isHidden = note.stringValue.isEmpty
        var ask = false
        if case .absent = last, !note.isHidden { ask = true }
        open.isHidden = !ask
        if shown {
            let need = fitHeight(words, w)
            y += 7 + lower.fit(x: -8, y: y + 7, width: w + 16, need: need + 12, most: 190)
            words.frame = NSRect(x: 6, y: 5, width: w + 4, height: need)
            tick.frame = NSRect(x: w - 4, y: 7, width: 16, height: 16)
            y -= 5
        }
        if !note.isHidden {
            let n = fitHeight(note, w)
            note.frame = NSRect(x: -2, y: y + 11, width: w + 4, height: n); y += 11 + n
            if ask { open.frame = NSRect(x: 0, y: y + 11, width: open.width, height: 28); y += 39 }
        }
        return y
    }
    override var said: String {
        if case .done(let t, _) = last, !input.string.isEmpty { return strange == nil ? t : t + "\n" + note.stringValue }
        return !note.stringValue.isEmpty ? note.stringValue : input.string.isEmpty ? "Type something to translate." : "Translating…"
    }
}

// MARK: - 13 mirror

/// The camera as a mirror: on only after the person's press, and only while they see the card. No picture of it is kept.
final class DeskMirror: DeskBody {
    /// Shown in place of the camera, for pictures of the card.
    static var sample: CGImage?
    private enum Mode: Equatable { case off, asking, starting, on, refused(String, settings: Bool) }

    /// The camera while it is on. Everything about it happens on one queue, so that turning it off always comes after a
    /// turning on that was still under way.
    private final class Eye {
        let session = AVCaptureSession(), view: AVCaptureVideoPreviewLayer
        private let q = DispatchQueue(label: "claude9.mirror", qos: .userInitiated)
        private var closed = false, camera: AVCaptureDevice?
        /// It was unplugged, or macOS took it away.
        var lost: Bool { !session.isRunning || camera?.isConnected == false }
        init() { view = AVCaptureVideoPreviewLayer(session: session); view.videoGravity = .resizeAspectFill }

        func open(_ done: @escaping (String?) -> Void) {
            q.async { [self] in
                guard !closed else { return }
                var why: String?
                // The camera in the Mac, or one that is connected. An iPhone only when there is no other.
                // (An iPhone calls itself built in, unless the app's Info.plist has the key for a kind of its own.)
                let phones: [AVCaptureDevice.DeviceType] = Bundle.main.object(forInfoDictionaryKey: "NSCameraUseContinuityCameraDeviceType") as? Bool == true ? [.continuityCamera] : []
                let all = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external] + phones, mediaType: .video, position: .unspecified).devices.filter { !$0.isSuspended }
                let own = all.filter { !$0.isContinuityCamera }
                if let d = own.first(where: { $0.deviceType == .builtInWideAngleCamera }) ?? own.first ?? all.first {
                    camera = d
                    do {
                        let i = try AVCaptureDeviceInput(device: d)
                        session.beginConfiguration()
                        session.sessionPreset = session.canSetSessionPreset(.high) ? .high : .medium
                        if session.canAddInput(i) { session.addInput(i) } else { why = "The camera did not start." }
                        session.commitConfiguration()
                        if why == nil { session.startRunning(); if !session.isRunning { why = "The camera did not start." } }
                    } catch { why = "The camera did not start: \(clean(error.localizedDescription, 120))" }
                } else { why = "There is no camera here. Connect one, or open the lid of the Mac, then try again." }
                DispatchQueue.main.async { done(why) }
            }
        }
        func close() {
            q.async { [self] in
                closed = true
                if session.isRunning { session.stopRunning() }
                session.inputs.forEach(session.removeInput)
                DispatchQueue.main.async { withExtendedLifetime(self) {} }           // its layer ends where layers live
            }
        }
    }

    private let pane = HostView(frame: .zero), still = CALayer(), light = CALayer(), glyph = Glyph(), text = islandLabel(12.5, .regular, 0.66, lines: 4), small = islandLabel(11.5, .regular, 0.52)
    private lazy var key = IslandButton("Turn on", look: .accent) { [weak self] in self?.pressed() }
    private var mode = Mode.off { didSet { if mode != oldValue { dress() } } }
    private var eye: Eye?, guardian: Timer?

    override init(_ a: [String: Any]) {
        super.init(a)
        pane.layer?.backgroundColor = white(0.06).cgColor; pane.layer?.cornerRadius = 16; pane.layer?.cornerCurve = .continuous; pane.layer?.masksToBounds = true
        still.contentsGravity = .resizeAspectFill; still.isHidden = true
        light.backgroundColor = CardLook.green.cgColor; light.cornerRadius = 4; light.borderWidth = 0; light.isHidden = true
        light.shadowColor = CardLook.green.cgColor; light.shadowOpacity = 0.8; light.shadowRadius = 4; light.shadowOffset = .zero
        pane.layer?.addSublayer(still); pane.layer?.addSublayer(light)
        glyph.set("person.crop.circle", 40, .light, CardLook.solid(0.42))
        text.alignment = .center
        small.stringValue = "Nothing is recorded."
        key.personOnly = true           // no program turns the camera on
        add(pane, glyph, text, key, small)
        dress()
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    private func pressed() {
        switch mode {
        case .on, .starting, .asking: turnOff()
        case .refused(_, settings: true): DeskDo.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
        default: turnOn()
        }
    }
    private func turnOn() {
        if testMode { if let s = DeskMirror.sample { still.contents = s; mode = .on }; return }          // never the real one
        guard isOn, !Safety.shared.stopped, !ScreenLock.blocked else { return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: begin()
        case .notDetermined:
            // macOS ends an app that asks for the camera without a reason in its Info.plist.
            do { try MacAccess.mayAsk(.camera) } catch { mode = .refused((error as? C9Error)?.msg ?? error.localizedDescription, settings: false); return }
            mode = .asking
            AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
                DispatchQueue.main.async {
                    guard let self, self.mode == .asking else { return }            // closed or thought better of it meanwhile
                    if ok { self.begin() } else { self.mode = .refused(MacAccess.refused(.camera).msg, settings: true) }
                }
            }
        default: mode = .refused(MacAccess.refused(.camera).msg, settings: true)
        }
    }
    private func begin() {
        guard isOn, !Safety.shared.stopped, !ScreenLock.blocked else { mode = .off; return }
        let e = Eye()
        eye = e; mode = .starting
        // The emergency stop and the lock screen turn it off as well, and so does a display that goes to sleep.
        let t = Timer(timeInterval: 0.3, repeats: true) { [weak self] _ in
            guard let self else { return }
            if Safety.shared.stopped || ScreenLock.blocked || CGDisplayIsAsleep(CGMainDisplayID()) != 0 { self.turnOff() }
            else if self.mode == .on, self.eye?.lost == true { self.turnOff(); self.mode = .refused("The camera went away. Connect it again, then try once more.", settings: false) }
        }
        RunLoop.main.add(t, forMode: .common); guardian = t
        e.open { [weak self] why in
            guard let self, self.eye === e else { e.close(); return }
            if let why { self.turnOff(); self.mode = .refused(why, settings: false); return }
            if let c = e.view.connection, c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = true }
            self.pane.layer?.insertSublayer(e.view, below: self.light)
            self.mode = .on
            if CardLook.moves { let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.duration = 0.35; e.view.add(a, forKey: "appear") }
        }
    }
    private func turnOff() {
        guardian?.invalidate(); guardian = nil
        eye?.close(); eye?.view.removeFromSuperlayer(); eye = nil
        still.contents = nil
        mode = .off
    }
    override func live(_ on: Bool) { if !on { turnOff() }; super.live(on) }

    private func dress() {
        let on = mode == .on
        CardLook.still { light.isHidden = !on; still.isHidden = !on || still.contents == nil }
        glyph.isHidden = on; text.isHidden = on
        key.look = on || mode == .asking || mode == .starting ? .pill : .accent
        switch mode {
        case .off: text.stringValue = "Your camera as a mirror."; key.title = "Turn on"
        case .asking: text.stringValue = "macOS is asking whether Claude9 may use the camera."; key.title = "Cancel"
        case .starting: text.stringValue = "The camera is starting…"; key.title = "Cancel"
        case .on: text.stringValue = ""; key.title = "Turn off"
        case .refused(let s, let settings): text.stringValue = s; key.title = settings ? "Open Settings" : "Try again"
        }
        onChange()
    }
    override func place(_ w: CGFloat) -> CGFloat {
        let h = (w * 0.75).rounded(), th = fitHeight(text, w - 40), top = (h - 48 - 12 - th) / 2
        pane.frame = NSRect(x: 0, y: 2, width: w, height: h)
        CardLook.still { eye?.view.frame = pane.bounds; still.frame = pane.bounds; light.frame = CGRect(x: w - 20, y: 12, width: 8, height: 8) }
        glyph.frame = NSRect(x: 0, y: 2 + top, width: w, height: 48)
        text.frame = NSRect(x: 20, y: 2 + top + 60, width: w - 40, height: th)
        let y = h + 14
        key.frame = NSRect(x: 0, y: y, width: key.width, height: 28)
        lay(small, key.width + 11, y + 6, w - key.width - 11, 16)
        return y + 28
    }
    override var said: String { mode == .on ? "The camera is on as a mirror. Nothing is recorded." : text.stringValue }
}

// MARK: - 14 dice

final class DeskDice: DeskBody {
    private enum Mode: Int { case dice, coin, pick }
    private static let file = "desk-choices"
    static var sample = ["Pizza", "Sushi", "The new place by the river with the long name", "Cook something"]

    /// One die, as layers in a box of its own size.
    private final class Die: CALayer {
        private let body = CAShapeLayer(), pips = CAShapeLayer(), number = CATextLayer()
        private var sides = 0, k: CGFloat = 0
        override init() {
            super.init()
            body.fillColor = CardLook.solid(0.95).cgColor; body.strokeColor = body.fillColor; body.lineJoin = .round; pips.fillColor = CardLook.black.cgColor
            number.alignmentMode = .center; number.foregroundColor = CardLook.black.cgColor
            [body, pips, number].forEach(addSublayer)
        }
        override init(layer: Any) { super.init(layer: layer) }
        required init?(coder: NSCoder) { fatalError("not used") }
        /// Whether it has got another form (and shows nothing yet).
        func shape(_ n: Int, _ size: CGFloat, sharp: CGFloat) -> Bool {
            guard n != sides || size != k else { return false }
            sides = n; k = size
            bounds = CGRect(x: 0, y: 0, width: k, height: k)
            for l in [body, pips, number] { l.frame = bounds; l.contentsScale = sharp }
            func corners(_ c: [(CGFloat, CGFloat)]) -> CGPath { let p = CGMutablePath(); p.addLines(between: c.map { pt($0.0 * size, $0.1 * size) }); p.closeSubpath(); return p }
            func ring(_ n: Int, _ r: CGFloat, _ turn: CGFloat) -> CGPath { corners((0..<n).map { i in let a = CGFloat(i) / CGFloat(n) * 2 * .pi + turn; return (0.5 + r * cos(a), 0.5 + r * sin(a)) }) }
            body.lineWidth = n == 6 ? 0 : size * 0.12
            switch n {
            case 4: body.path = corners([(0.5, 0.1), (0.94, 0.86), (0.06, 0.86)])
            case 6: body.path = CGPath(roundedRect: bounds.insetBy(dx: size * 0.03, dy: size * 0.03), cornerWidth: size * 0.22, cornerHeight: size * 0.22, transform: nil)
            case 8: body.path = ring(4, 0.45, 0)
            case 10, 100: body.path = corners([(0.5, 0.04), (0.9, 0.64), (0.5, 0.93), (0.1, 0.64)])
            case 12: body.path = ring(5, 0.44, -.pi / 2)
            case 20: body.path = ring(6, 0.44, -.pi / 2)
            default: body.path = ellipse(pt(size / 2, size / 2), size * 0.43, size * 0.43)
            }
            return true
        }
        func show(_ v: Int) {
            pips.isHidden = sides != 6; number.isHidden = sides == 6
            if sides == 6 {
                let p = CGMutablePath(), a: CGFloat = 0.27, b: CGFloat = 0.5, c: CGFloat = 0.73
                let at: [(CGFloat, CGFloat)] = v == 1 ? [(b, b)] : v == 2 ? [(a, c), (c, a)] : v == 3 ? [(a, c), (b, b), (c, a)] : v == 4 ? [(a, a), (a, c), (c, a), (c, c)]
                    : v == 5 ? [(a, a), (a, c), (b, b), (c, a), (c, c)] : [(a, a), (a, b), (a, c), (c, a), (c, b), (c, c)]
                for (x, y) in at { p.addPath(ellipse(pt(x * k, y * k), k * 0.088, k * 0.088)) }
                pips.path = p
            } else {
                let s = DeskNumber.own("\(v)"), f = CardLook.digits(k * (s.count > 3 ? 0.24 : s.count == 3 ? 0.31 : 0.4), .bold), h = f.ascender - f.descender
                number.font = f; number.fontSize = f.pointSize; number.string = s
                number.frame = CGRect(x: 0, y: k * (sides == 4 ? 0.6 : sides == 10 || sides == 100 ? 0.55 : 0.5) - h / 2, width: k, height: h + 2)
            }
        }
    }
    /// One of the things to choose from.
    private final class Choice: DeskPress {
        let label = islandLabel(14.5, .medium, 1), away = DeskIcon("xmark", "Remove", size: 9)
        override init(frame: NSRect) {
            super.init(frame: frame)
            shades = (0, 0.06, 0.06); round = 10; away.isHidden = true
            addSubview(label); addSubview(away)
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        var lit = false { didSet { light() } }
        override func hitTest(_ p: NSPoint) -> NSView? { let v = super.hitTest(p); return v ?? (NSPointInRect(convert(p, from: superview), bounds) ? self : nil) }
        override func light() { super.light(); away.isHidden = !hot; if lit { layer?.backgroundColor = white(0.12).cgColor } }
        override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); lay(label, 10, (s.height - 19) / 2, s.width - 40, 19); away.frame = NSRect(x: s.width - 26, y: (s.height - 20) / 2, width: 20, height: 20) }
    }

    private var mode = Mode.dice, count = 2, sides = 6, faces: [Int] = [], heads = true, chosen: Int?, choices: [String]
    /// What was drawn by lot while the card still plays it.
    private var drawn: (faces: [Int], heads: Bool, chosen: Int?)?
    private var before: [Int] = [], flips = (heads: 0, tails: 0), rolling = false, rolled = false, turns: [CGFloat] = []
    private let table = DeskPress(frame: .zero), host = HostView(frame: .zero), result = islandLabel(30, .semibold, 1), detail = islandLabel(12, .regular, 0.52)
    private var dice: [Die] = [], rows: [Choice] = []
    private let coin = CALayer(), front = CALayer(), back = CALayer(), pet = PetLayer()
    private let list = FlippedView(), plus = Glyph(), field = CardField("Add something to choose from", size: 13)
    private lazy var scroll = DeskScroll(list)
    private lazy var go = IslandButton("Roll", look: .accent) { [weak self] in self?.roll() }
    private let many = DeskChoice(size: 12), kind = DeskChoice(size: 12)
    private var tabs: [(DeskPress, NSTextField)] = []

    override init(_ a: [String: Any]) {
        choices = DeskKeep.load(DeskDice.file, [String].self) ?? (testMode ? DeskDice.sample : [])
        super.init(a)
        let said = word(a["text"], 300)?.lowercased() ?? "", wish = word(a["mode"], 20)?.lowercased() ?? ""
        let asked = DeskDice.wanted(said)
        count = asked.count ?? count; sides = asked.sides ?? sides
        count = min(max(whole(a["count"], 1...12) ?? count, 1), 12)
        sides = min(max(whole(a["sides"], 2...1000) ?? sides, 2), 1000)
        let given = (a["choices"] as? [Any]).map { $0.compactMap { word($0) } } ?? word(a["choices"], 2000).map { DeskDice.split($0) } ?? []
        if given.count > 1 { choices = Array(given.prefix(50)); mode = .pick; DeskKeep.save(DeskDice.file, choices) }
        else if wish.hasPrefix("pick") || wish.hasPrefix("choos") || wish.hasPrefix("choice") || given.count == 1 {
            mode = .pick
            if let g = given.first, !choices.contains(g) { choices = Array(([g] + choices).prefix(50)); DeskKeep.save(DeskDice.file, choices) }
        }
        else if wish.hasPrefix("coin") || (a["coin"] as? Bool) == true || number(a["sides"]) == 2 || ["coin", "heads or tails", "münze", "kopf oder zahl", "pile ou face", "cara o cruz"].contains(where: said.contains) { mode = .coin }

        table.shades = (0, 0, 0); table.action = { [weak self] in self?.roll() }; table.addSubview(host)
        result.font = CardLook.digits(30, .semibold); detail.alignment = .right; detail.font = CardLook.digits(12)
        coin.bounds = CGRect(x: 0, y: 0, width: 104, height: 104)
        for f in [front, back] {
            f.frame = coin.bounds; f.backgroundColor = CardLook.solid(0.95).cgColor; f.cornerRadius = 52
            let rim = CALayer(); rim.frame = f.bounds.insetBy(dx: 5, dy: 5); rim.cornerRadius = 47; rim.borderWidth = 1.5; rim.borderColor = CardLook.black.withAlphaComponent(0.16).cgColor
            f.addSublayer(rim); coin.addSublayer(f)
        }
        // Heads is Nine's face. Tails is Nine from behind: its tail is on the other side then, and nearer than its body.
        pet.setSide(76, backing: 2); pet.set(.happy, animated: false); pet.position = pt(51, 53); pet.transform = CATransform3DMakeScale(0.76, 0.76, 1); front.addSublayer(pet)
        let round = CAGradientLayer(), tail = CAGradientLayer(), shine = CAShapeLayer(), root = pt(57, 63)
        let top = NSColor(srgbRed: 0.965, green: 0.655, blue: 0.525, alpha: 1), deep = NSColor(srgbRed: 0.79, green: 0.37, blue: 0.235, alpha: 1)
        for (l, form) in [(round, ellipse(pt(57, 51), 26, 24)), (tail, TailPose(base: root, out: 158, tip: pt(20, 46), into: -112, width: 7).path.union(ellipse(root, 7, 7)))] {
            let m = CAShapeLayer(); m.path = form; m.frame = back.bounds; l.frame = back.bounds; l.mask = m
        }
        round.colors = [top.cgColor, petAccent.cgColor, petAccent.cgColor]; round.locations = [0.26, 0.5, 1]
        tail.colors = [deep.cgColor, petAccent.cgColor]; tail.startPoint = pt(0.32, 0.5); tail.endPoint = pt(0.6, 0.5)
        shine.path = ellipse(.zero, 8.4, 3.6); shine.fillColor = NSColor.white.withAlphaComponent(0.34).cgColor; shine.position = pt(66.5, 34); shine.transform = CATransform3DMakeRotation(0.42, 0, 0, 1)
        for l in [round, shine, tail] as [CALayer] { back.addSublayer(l) }
        host.layer?.addSublayer(coin)

        many.what = "How many"; kind.what = "Which"
        many.list = { [weak self] in (1...12).map { n in DeskEntry(DeskDice.many(n), on: n == self?.count) { self?.count = n; self?.fresh() } } }
        kind.list = { [weak self] in
            let own = self?.sides ?? 6, usual = [4, 6, 8, 10, 12, 20, 100]
            return (usual.contains(own) ? usual : (usual + [own]).sorted()).map { n in DeskEntry(DeskNumber.count(n) + " sides", on: n == own) { self?.sides = n; self?.fresh() } }
        }
        plus.set("plus", 11.5, .semibold, CardLook.solid(0.66))
        field.staysOpen = true
        field.onReturn = { [weak self] s in
            guard let self else { return }
            let new = DeskDice.split(s).filter { !self.choices.contains($0) }
            guard !new.isEmpty else { rest(self.window); return }
            self.choices = Array((self.choices + new).prefix(50)); self.field.stringValue = ""; self.chosen = nil; self.kept()
        }
        add(table, scroll, result, detail, go, many, kind, plus, field)
        for (i, n) in ["Dice", "Coin", "Pick"].enumerated() {
            let t = DeskPress(frame: .zero), l = islandLabel(12, .medium, 1)
            l.stringValue = n; l.alignment = .center; t.addSubview(l); t.name = n; t.role = .radioButton
            t.action = { [weak self] in self?.turn(to: Mode(rawValue: i) ?? .dice) }
            tabs.append((t, l)); addSubview(t)
        }
        build()
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// "2d20", "d6", "three dice", "a 20-sided die", said by Claude or by the person.
    static func wanted(_ s: String) -> (count: Int?, sides: Int?) {
        if let r = s.range(of: "(?<![\\p{L}\\d])\\d{0,2} ?[dw]\\d{1,3}(?![\\p{L}\\d])", options: .regularExpression) {
            let p = s[r].split(omittingEmptySubsequences: false, whereSeparator: { "dw ".contains($0) }).filter { !$0.isEmpty }.compactMap { Int($0) }
            return (p.count > 1 ? p[0] : 1, p.last)
        }
        let t = DeskTok.split(s)
        func word(_ i: Int) -> String { if case .word(let w)? = t[safe: i] { return w.trimmingCharacters(in: CharacterSet(charactersIn: "- ")) }; return "" }
        func sided(_ i: Int) -> Bool { ["side", "sided", "sides", "seitig", "seitige", "seitiger", "seitigen", "seiten", "faces", "caras"].contains(word(i)) }
        var count: Int?, sides: Int?
        for (i, x) in t.enumerated() {
            guard case .num(let d) = x, d >= 1, d <= 1000, d == d.whole else { continue }
            let n = NSDecimalNumber(decimal: d).intValue
            if sided(i + 1) || (t[safe: i + 1] == .word("-") && sided(i + 2)) { sides = n }
            else if count == nil, (1...4).contains(where: { ["dice", "die", "würfel", "würfeln", "dés", "dados", "dadi"].contains(word(i + $0)) }) { count = n }
        }
        // One of them, without a number.
        if count == nil, sides != nil || s.range(of: "\\b(a|one|an|another|single) (\\S+ ){0,2}die\\b|\\bein(en)? (\\S+ ){0,2}würfel\\b|\\bun (dé|dado)\\b", options: .regularExpression) != nil {
            count = s.range(of: "\\bdice\\b", options: .regularExpression) == nil ? 1 : nil
        }
        return (count, sides)
    }
    private static func many(_ n: Int) -> String { DeskNumber.count(n) + (n == 1 ? " die" : " dice") }
    /// "pizza, sushi or pasta"
    private static func split(_ s: String) -> [String] {
        s.replacingOccurrences(of: "(?i),? (or|oder|ou|o) ", with: ",", options: .regularExpression).components(separatedBy: CharacterSet(charactersIn: ",;\n")).compactMap { word($0) }
    }
    private func kept() { DeskKeep.save(DeskDice.file, choices); build() }
    private func turn(to m: Mode) { guard m != mode else { return }; finish(); rest(window); mode = m; build(); if m == .pick ? choices.count > 1 : true { roll() } }
    private func fresh() { finish(); before = []; build(); roll() }
    /// Makes what is needed for what is chosen now.
    private func build() {
        many.title = DeskDice.many(count); kind.title = DeskNumber.count(sides) + " sides"
        go.title = [.dice: "Roll", .coin: "Flip", .pick: "Pick one"][mode] ?? "Roll"
        table.name = mode == .coin ? "Flip the coin" : "Roll the dice"
        while dice.count > count { dice.removeLast().removeFromSuperlayer() }
        while dice.count < count { let d = Die(); dice.append(d); host.layer?.addSublayer(d) }
        while turns.count < 12 { turns.append(.random(in: -0.2...0.2)) }
        if faces.count != count || faces.contains(where: { $0 > sides }) { faces = Array(repeating: min(sides, 6), count: count) }
        rows.forEach { $0.removeFromSuperview() }
        rows = mode == .pick ? choices.enumerated().map { i, c in
            let r = Choice(frame: .zero)
            r.label.stringValue = c; r.toolTip = c
            r.away.action = { [weak self] in guard let self, self.choices[safe: i] == c else { return }; self.finish(); self.choices.remove(at: i); self.chosen = nil; self.kept() }
            list.addSubview(r)
            return r
        } : []
        words(); onChange()
    }
    private func words() {
        var big = "", small = ""
        switch mode {
        case .dice:
            big = rolling || !rolled ? " " : DeskNumber.count(faces.reduce(0, +))
            small = before.isEmpty ? "" : "before: " + DeskNumber.order(before.prefix(4).map(DeskNumber.count).joined(separator: ", "))
        case .coin:
            big = rolling || !rolled ? " " : heads ? "Heads" : "Tails"
            small = flips.heads + flips.tails < 2 ? "" : "\(DeskNumber.count(flips.heads)) heads, \(DeskNumber.count(flips.tails)) tails"
        case .pick: break
        }
        result.stringValue = big; CardLook.words(detail, small)
        for (i, r) in rows.enumerated() { let on = i == chosen; r.lit = on; r.label.textColor = white(on || chosen == nil ? 1 : 0.52) }
    }

    // MARK: chance

    private var settle: () -> Void = {}, round = 0
    /// Whatever is still moving is where it was going.
    private func finish() { guard rolling else { return }; Motion.shared.stop(self); settle() }
    /// The clock of the movement is the display's, and a display that sleeps has none. The result comes all the same.
    private func finish(after secs: Double) {
        round += 1
        let mine = round
        DispatchQueue.main.asyncAfter(deadline: .now() + secs) { [weak self] in if self?.round == mine { self?.finish() } }
    }
    private func roll() {
        finish()
        guard mode != .pick || choices.count > 1 else { return }
        rolling = true
        let was = rolled
        rolled = true
        var chance = SystemRandomNumberGenerator()
        switch mode {
        case .dice:
            if was { before.insert(faces.reduce(0, +), at: 0); before = Array(before.prefix(4)) }
            let new = (0..<count).map { _ in Int.random(in: 1...sides, using: &chance) }
            drawn = (new, heads, nil)
            turns = turns.map { _ in .random(in: -0.2...0.2) }
            settle = { [weak self] in
                guard let self else { return }
                self.rolling = false; self.drawn = nil; self.faces = new
                CardLook.still { for (d, v) in zip(self.dice, new) { d.show(v) } }
                self.words(); if CardLook.moves { appear(self.result) }
            }
            throwDice(new)
        case .coin:
            let up = Bool.random(using: &chance), from = heads
            drawn = (faces, up, nil)
            settle = { [weak self] in
                guard let self else { return }
                self.rolling = false; self.drawn = nil; self.heads = up
                if up { self.flips.heads += 1 } else { self.flips.tails += 1 }
                self.stand(0, up)
                self.words(); if CardLook.moves { appear(self.result) }
            }
            flip(from, up)
        case .pick:
            let hit = Int.random(in: 0..<choices.count, using: &chance), n = choices.count
            drawn = (faces, heads, hit)
            settle = { [weak self] in
                guard let self else { return }
                self.rolling = false; self.drawn = nil; self.chosen = hit; self.words()
                self.seen(hit)
            }
            // It runs through all of them, slower and slower, and stops at the one that was drawn before.
            let steps = max(n * 2, 14) / n * n, first = hit, whole = 1.4
            guard CardLook.moves else { settle(); break }
            finish(after: whole + 0.3)
            var t = 0.0
            Motion.shared.run(self) { [weak self] dt in
                guard let self else { return false }
                t += dt
                let k = Int(Double(steps) * (1 - pow(1 - min(t / whole, 1), 2.2)))
                if t >= whole { self.settle(); return false }
                let i = (first + k) % n
                if i != self.chosen { self.chosen = i; self.words(); self.seen(i) }
                return true
            }
        }
        words()
    }
    private func seen(_ i: Int) { if let r = rows[safe: i] { scroll.reveal(r.frame) } }
    private func throwDice(_ new: [Int]) {
        guard CardLook.moves else { settle(); return }
        for (i, d) in dice.enumerated() {
            let secs = 0.55 + Double(i) * 0.05, from = CGFloat.random(in: 3.5...7) * (i % 2 == 0 ? 1 : -1)
            let spin = CASpringAnimation(perceptualDuration: secs, bounce: 0.18)
            spin.keyPath = "transform.rotation.z"; spin.fromValue = turns[i] + from; spin.toValue = turns[i]; spin.duration = spin.settlingDuration
            let fall = CASpringAnimation(perceptualDuration: secs * 0.8, bounce: 0.42)
            fall.keyPath = "position"; fall.fromValue = NSValue(point: CGPoint(x: d.position.x + .random(in: -40...40), y: d.position.y - 46)); fall.toValue = NSValue(point: d.position); fall.duration = fall.settlingDuration
            // They come from above the table, where the card's title is.
            let come = CABasicAnimation(keyPath: "opacity"); come.fromValue = 0; come.duration = 0.16
            d.add(spin, forKey: "spin"); d.add(fall, forKey: "fall"); d.add(come, forKey: "come")
        }
        CardLook.still { for (i, d) in dice.enumerated() { d.transform = CATransform3DMakeRotation(turns[i], 0, 0, 1) } }
        var t = 0.0, next = 0.0
        let ends = new.indices.map { 0.42 + Double($0) * 0.06 }
        finish(after: (ends.last ?? 0) + 0.3)
        Motion.shared.run(self) { [weak self] dt in
            guard let self else { return false }
            t += dt
            if t >= (ends.last ?? 0) { self.settle(); return false }
            if t >= next {
                next = t + 0.045 + t * 0.12                     // the faces change slower and slower
                CardLook.still { for (i, d) in self.dice.enumerated() where i < new.count { d.show(t >= ends[i] ? new[i] : Int.random(in: 1...self.sides)) } }
            }
            return true
        }
    }
    /// The coin at an angle: seen from the front it only gets flatter and shows its other side.
    private func stand(_ angle: Double, _ first: Bool, up y: CGFloat = 0) {
        let c = cos(angle), front = (c >= 0) == first
        CardLook.still {
            self.front.isHidden = !front; back.isHidden = front
            coin.transform = CATransform3DScale(CATransform3DMakeTranslation(0, -y, 0), 1, max(abs(c), 0.05), 1)
        }
    }
    private func flip(_ from: Bool, _ to: Bool) {
        guard CardLook.moves else { settle(); return }
        let whole = Double.pi * (from == to ? 6 : 7), secs = 0.95
        finish(after: secs + 0.3)
        var t = 0.0
        Motion.shared.run(self) { [weak self] dt in
            guard let self else { return false }
            t += dt
            let k = min(t / secs, 1)
            if k >= 1 { self.settle(); return false }
            self.stand(whole * (1 - pow(1 - k, 1.7)), from, up: 34 * 4 * k * (1 - k))
            return true
        }
    }

    override func live(_ on: Bool) {
        super.live(on)
        if on { if !rolled, mode != .pick || choices.count > 1 { DispatchQueue.main.async { [weak self] in if self?.isOn == true { self?.roll() } } } } else { finish(); rest(window) }
    }
    override func wheel(_ e: NSEvent) { if mode == .pick { scroll.wheel(e) } }
    override func place(_ w: CGFloat) -> CGFloat {
        let pick = mode == .pick, sharp = window?.backingScaleFactor ?? 2
        table.isHidden = pick; result.isHidden = pick; detail.isHidden = pick; scroll.isHidden = !pick || rows.isEmpty; field.isHidden = !pick; plus.isHidden = !pick
        many.isHidden = mode != .dice; kind.isHidden = mode != .dice
        CardLook.still { coin.isHidden = mode != .coin; dice.forEach { $0.isHidden = mode != .dice } }
        var y: CGFloat = 0
        switch mode {
        case .dice:
            let per = count <= 4 ? count : (count + 1) / 2, lines = (count + per - 1) / per, gap: CGFloat = count <= 4 ? 18 : 14
            let s = min(count <= 2 ? 72 : count <= 4 ? 52 : 46, floor((w - 8 - gap * CGFloat(per - 1)) / CGFloat(per))), h = CGFloat(lines) * (s + gap) + 14
            table.frame = NSRect(x: 0, y: 0, width: w, height: h); host.frame = table.bounds
            CardLook.still {
                for (i, d) in dice.enumerated() {
                    let row = i / per, here = min(per, count - row * per), line = CGFloat(here) * s + CGFloat(here - 1) * gap
                    let new = d.shape(sides, s, sharp: sharp * 1.5)
                    d.position = pt((w - line) / 2 + s / 2 + CGFloat(i % per) * (s + gap), 7 + gap / 2 + s / 2 + CGFloat(row) * (s + gap))
                    if !rolling { d.show(faces[safe: i] ?? 1); d.transform = CATransform3DMakeRotation(turns[i], 0, 0, 1) } else if new { d.show(.random(in: 1...sides)) }
                }
            }
            y = h
        case .coin:
            table.frame = NSRect(x: 0, y: 0, width: w, height: 124); host.frame = table.bounds
            CardLook.still { coin.position = pt(w / 2, 64) }
            if !rolling { stand(0, heads) }
            y = 124
        case .pick:
            for (i, r) in rows.enumerated() { r.frame = NSRect(x: 0, y: CGFloat(i) * 31, width: w + 20, height: 30) }
            if !rows.isEmpty { y = scroll.fit(x: -10, y: -2, width: w + 20, need: CGFloat(rows.count) * 31, most: 232) + 6 }
            plus.frame = NSRect(x: 0, y: y + 1, width: 16, height: 18); lay(field, 22, y, w - 22, 19)
            y += 31
        }
        if !pick {
            let rw = CardLook.width(result.stringValue, result.font!)
            lay(result, 0, y, min(rw, w), 37); lay(detail, rw + 8, y + 13, w - rw - 8, 16)
            y += 45
        }
        go.isHidden = pick && choices.count < 2           // one thing is no choice
        go.frame = NSRect(x: 0, y: y, width: go.width + 6, height: 28)
        many.frame = NSRect(x: go.frame.maxX + 8, y: y, width: many.width, height: 28)
        kind.frame = NSRect(x: many.frame.maxX + 6, y: y, width: kind.width, height: 28)
        y += go.isHidden ? 6 : 28 + 13
        let tw = floor((w - 8) / 3), tg = floor((w - tw * 3) / 2)
        for (i, (t, l)) in tabs.enumerated() {
            let on = i == mode.rawValue
            t.shades = on ? (0.16, 0.2, 0.26) : (0, 0.1, 0.18); t.light(); l.textColor = white(on ? 1 : 0.52); t.round = 13
            t.frame = NSRect(x: CGFloat(i) * (tw + tg), y: y, width: tw, height: 26); l.frame = NSRect(x: 0, y: 5, width: tw, height: 16)
        }
        return y + 24
    }
    override var said: String {
        let faces = drawn?.faces ?? faces, picked = drawn == nil ? chosen : drawn?.chosen
        switch mode {
        case .dice:
            guard rolled else { return "Not rolled yet." }
            let sum = DeskNumber.order(faces.map(DeskNumber.count).joined(separator: " + ") + " = " + DeskNumber.count(faces.reduce(0, +))), of = DeskNumber.count(sides) + " sides"
            return faces.count == 1 ? "\(DeskNumber.count(faces[0])), from \(of)" : "\(sum), with \(DeskDice.many(count)) of \(of)"
        case .coin: return !rolled ? "Not flipped yet." : drawn?.heads ?? heads ? "Heads" : "Tails"
        case .pick: return picked.flatMap { choices[safe: $0] }.map { "\($0), out of \(choices.joined(separator: ", "))" } ?? "Nothing picked yet."
        }
    }
}

// MARK: - 15 QR code

final class DeskCode: DeskBody {
    static var sample: String? = testMode ? "https://en.wikipedia.org/wiki/Tadpole" : nil
    private let tile = DeskPress(frame: .zero), code = CALayer(), glyph = Glyph(), done = CALayer(), tick = Glyph(), empty = islandLabel(12.5, .regular, 0.66, lines: 3)
    private let field = CardField("A link or any text", size: 13.5), rule = NSView(), note = islandLabel(11, .regular, 0.52)
    private lazy var paste = IslandButton("From the clipboard", symbol: "doc.on.clipboard") { [weak self] in self?.fromClipboard() }
    private var text = "", why: String?, squares: CGImage?, drawn: (CGImage, Int)?

    override init(_ a: [String: Any]) {
        super.init(a)
        tile.round = 14; tile.shades = (0.06, 0.06, 0.06)
        code.isHidden = true
        glyph.set("qrcode", 44, .light, CardLook.solid(0.32)); empty.alignment = .center
        done.backgroundColor = CardLook.black.cgColor; done.cornerRadius = 27; done.isHidden = true
        tick.set("checkmark", 22, .bold, CardLook.green); tick.isHidden = true
        let host = HostView(frame: .zero); host.layer?.addSublayer(code); host.layer?.addSublayer(done); host.identifier = .init("host")
        for v in [host, glyph, empty, tick] as [NSView] { tile.addSubview(v) }
        rule.wantsLayer = true; rule.layer?.backgroundColor = white(0.08).cgColor
        field.onEdit = { [weak self] s in self?.make(s) }
        paste.personOnly = true          // macOS may ask before it lets an app read what another one copied
        add(tile, field, rule, note, paste)
        let t = word(a["text"] ?? a["link"] ?? a["url"], 4000) ?? DeskCode.sample ?? ""
        field.stringValue = t; make(t)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var wish: CGFloat { 252 }

    /// What goes into the code: "example.com" as a link, so that a phone opens it. Everything else as it is.
    static func content(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.contains(where: \.isWhitespace), !s.contains("@"), !s.contains("://"), s.contains("."), let d = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue),
              let m = d.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)), m.range.length == (s as NSString).length, m.url?.scheme?.hasPrefix("http") == true else { return s }
        return "https://" + s
    }
    /// What fits into the largest code there is.
    static let most = 2953
    private static let painter = CIContext(options: [.useSoftwareRenderer: true])
    /// One pixel per square, with the empty edge that readers need. nil: too much for a code.
    static func draw(_ s: String) -> CGImage? {
        let d = Data(s.utf8)
        guard !d.isEmpty, d.count <= most else { return nil }
        for level in ["M", "L"] {
            guard let f = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": d, "inputCorrectionLevel": level]), let i = f.outputImage, i.extent.width > 10 else { continue }
            let n = Int(i.extent.width), edge = 3                   // Apple leaves one free square, four are asked for
            guard let dark = painter.createCGImage(i, from: i.extent),
                  let c = CGContext(data: nil, width: n + edge * 2, height: n + edge * 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { continue }
            c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: n + edge * 2, height: n + edge * 2))
            c.interpolationQuality = .none; c.draw(dark, in: CGRect(x: edge, y: edge, width: n, height: n))
            return c.makeImage()
        }
        return nil
    }
    /// Large enough to print, every square a whole number of pixels.
    static func large(_ i: CGImage) -> Data? {
        let n = i.width * max(1024 / i.width, 4)
        guard let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        c.interpolationQuality = .none; c.draw(i, in: CGRect(x: 0, y: 0, width: n, height: n))
        return c.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }
    /// For the card: only the dark squares, each k pixels wide. What is light is the tile behind them.
    private static func dots(_ i: CGImage, _ k: Int) -> CGImage? {
        let n = i.width
        guard let g = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let c = CGContext(data: nil, width: n * k, height: n * k, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        g.interpolationQuality = .none; g.draw(i, in: CGRect(x: 0, y: 0, width: n, height: n))
        guard let p = g.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        c.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        for y in 0..<n { for x in 0..<n where p[y * n + x] < 128 { c.fill(CGRect(x: x * k, y: (n - 1 - y) * k, width: k, height: k)) } }
        return c.makeImage()
    }
    private static let bench = DispatchQueue(label: "claude9.desk.qr", qos: .userInitiated)
    private var turn = 0
    /// Drawn in the background: Core Image takes its time when it starts. Until the new code is there the last one stands, or
    /// the bare tile.
    private func make(_ s: String) {
        text = DeskCode.content(s); turn += 1
        let t = text, mine = turn
        why = t.utf8.count > DeskCode.most ? "That is too much for one code. It holds about \(DeskNumber.count(DeskCode.most)) letters." : nil
        guard !t.isEmpty, why == nil else { put(nil, s); return }
        put(squares, s, coming: true)
        DeskCode.bench.async { [weak self] in
            let i = DeskCode.draw(t)
            DispatchQueue.main.async {
                guard let self, self.turn == mine else { return }
                self.why = i == nil ? "macOS did not draw the code." : nil
                if self.squares == nil || i == nil { CardLook.soften(self.tile) }
                self.put(i, s)
            }
        }
    }
    private func put(_ i: CGImage?, _ s: String, coming: Bool = false) {
        let good = i != nil || coming
        squares = i
        CardLook.still { code.isHidden = i == nil }
        glyph.isHidden = good; empty.isHidden = good
        empty.stringValue = why ?? "Write below what the code should hold."
        tile.shades = good ? (1, 1, 0.86) : (0.06, 0.06, 0.06); tile.light()
        tile.name = "Copy the QR code"; tile.toolTip = good ? "Press to copy it as a picture" : nil
        tile.action = i.map { i in { [weak self] in self?.copy(i) } }
        note.stringValue = !good ? "" : text != s.trimmingCharacters(in: .whitespacesAndNewlines) ? text : "Press the code to copy it"
        onChange()
    }
    private func copy(_ i: CGImage) {
        if !testMode, let d = DeskCode.large(i) { let pb = NSPasteboard.general; pb.clearContents(); pb.setData(d, forType: .png) }
        CardLook.still { done.isHidden = false }; tick.isHidden = false
        if CardLook.moves { done.add(CardLook.springy("transform.scale", 0.6, 1, 0.3), forKey: "pop"); appear(tick) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in guard let self else { return }; CardLook.soften(self.tile); CardLook.still { self.done.isHidden = true }; self.tick.isHidden = true }
    }
    private func fromClipboard() {
        guard DeskDo.may else { return }
        // Away from the main thread: macOS may ask the person first.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let pb = NSPasteboard.general, secret = !DeskClips.hidden.isDisjoint(with: Set((pb.types ?? []).map(\.rawValue)))
            let s = secret ? nil : pb.string(forType: .URL) ?? pb.string(forType: .string)
            DispatchQueue.main.async {
                guard let self else { return }
                if let s = word(s, 4000) { self.field.stringValue = s; self.make(s) } else { self.note.stringValue = secret ? "Left alone: it is marked as secret" : "There is no text on the clipboard"; self.onChange() }
            }
        }
    }
    override func live(_ on: Bool) { super.live(on); if !on { rest(window) } }
    override func place(_ w: CGFloat) -> CGFloat {
        tile.frame = NSRect(x: 0, y: 2, width: w, height: w)
        let host = tile.subviews.first { $0.identifier?.rawValue == "host" }
        host?.frame = tile.bounds
        CardLook.still {
            done.frame = CGRect(x: w / 2 - 27, y: w / 2 - 27, width: 54, height: 54)
            // Every square is a whole number of the screen's pixels, so that the code is sharp.
            if let i = squares {
                let s = window?.backingScaleFactor ?? 2, k = max(Int(w * s) / i.width, 1), side = CGFloat(i.width * k) / s, at = ((w - side) / 2 * s).rounded() / s
                if drawn?.0 !== i || drawn?.1 != k { drawn = (i, k); code.contents = DeskCode.dots(i, k); code.contentsScale = s }
                code.frame = CGRect(x: at, y: at, width: side, height: side)
            }
        }
        tick.frame = NSRect(x: w / 2 - 27, y: w / 2 - 27, width: 54, height: 54)
        glyph.frame = NSRect(x: 0, y: w / 2 - 62, width: w, height: 60)
        let eh = fitHeight(empty, w - 40)
        empty.frame = NSRect(x: 20, y: w / 2 + 10, width: w - 40, height: eh)
        var y = w + 13
        lay(field, 0, y, w, 20); y += 25
        rule.frame = NSRect(x: 0, y: y, width: w, height: 1); y += 9
        note.isHidden = note.stringValue.isEmpty
        if !note.isHidden { lay(note, 0, y, w, 15); y += 24 } else { y += 3 }
        paste.frame = NSRect(x: 0, y: y, width: paste.width, height: 28)
        return y + 28
    }
    override var said: String { text.isEmpty ? "No code yet." : why ?? "A QR code of \(text)" }
}

// MARK: - 16 jobs

/// What Claude does in the background. (The list of jobs lives in the menu bar app; here it is only shown.)
final class DeskJobs: DeskBody {
    static var sample: [Jobs.Job]? = testMode ? {
        func job(_ id: Int, _ title: String, _ state: Jobs.State, _ from: Double, _ to: Double?, _ doing: String, _ steps: [(String, Int)], _ files: [String] = []) -> Jobs.Job {
            Jobs.Job(id: id, title: title, brief: "", folder: URL(fileURLWithPath: "/Users/Shared"), model: "", state: state, startedAt: Date().addingTimeInterval(-from), endedAt: to.map { Date().addingTimeInterval(-$0) },
                     doing: doing, steps: steps.map { Jobs.Step(text: $0.0, state: $0.1) }, said: "", result: nil, files: files, session: "")
        }
        return [job(4, "Website for the bakery", .working, 312, nil, "Writing the page with the opening hours", [("Plan", 2), ("Pictures", 2), ("Pages", 1), ("Check on a phone", 0), ("Put it together", 0)]),
                job(3, "Compare the three offers for the kitchen and write down what each of them leaves out", .starting, 4, nil, "", []),
                job(2, "Rename the holiday photos", .done, 2400, 1900, "", [], ["photos/001.jpg"]), job(1, "Read the old tax letters", .failed("It could not open two of the files."), 9000, 8800, "", [])]
    }() : nil

    private final class Row: DeskPress {
        let mark = Glyph(), spin = CAShapeLayer(), host = HostView(frame: NSRect(x: 0, y: 0, width: 18, height: 18)), title = islandLabel(13.5, .semibold, 1, lines: 2), line = islandLabel(12, .regular, 0.66, lines: 2), time = islandLabel(11.5, .regular, 0.52), bar = HostView(frame: .zero)
        lazy var stop = IslandButton("Stop") { [weak self] in self?.onStop() }
        var onStop: () -> Void = {}
        private var steps: [Int] = [], busy = false
        override init(frame: NSRect) {
            super.init(frame: frame)
            let p = CGMutablePath(); p.addArc(center: pt(9, 9), radius: 6.5, startAngle: 0, endAngle: .pi * 1.5, clockwise: false)
            spin.path = p; spin.fillColor = nil; spin.strokeColor = petAccent.cgColor; spin.lineWidth = 2; spin.lineCap = .round; spin.frame = host.bounds
            host.layer?.addSublayer(spin); time.font = CardLook.digits(11.5); time.alignment = .right
            for v in [host, mark, title, line, time, bar, stop] as [NSView] { addSubview(v) }
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        func set(_ j: Jobs.Job, stopping: Bool) {
            var says = ""
            switch j.state {
            case .starting: says = "Starting…"
            case .working: says = j.doing.isEmpty ? "Working…" : j.doing
            case .done: mark.set("checkmark.circle.fill", 14, .semibold, CardLook.green); says = j.files.isEmpty ? "Done" : j.files.count == 1 ? "Done, 1 file" : "Done, \(DeskNumber.count(j.files.count)) files"
            case .failed(let w): mark.set("exclamationmark.circle.fill", 14, .semibold, CardLook.red); says = w.isEmpty ? "It did not work." : w
            case .stopped: mark.set("stop.circle", 14, .semibold, CardLook.solid(0.52)); says = "Stopped"
            }
            let on = DeskJobs.runs(j)
            CardLook.still { spin.isHidden = !on }; mark.isHidden = on; stop.isHidden = !on || stopping
            if on != busy { busy = on; turn(on) }
            CardLook.words(title, clean(j.title, 120)); CardLook.words(line, stopping ? "Stopping…" : clean(says, 200))
            title.textColor = white(on ? 1 : 0.8)
            time.stringValue = on ? DeskJobs.span(-j.startedAt.timeIntervalSinceNow) : DeskTime.since(j.endedAt ?? j.startedAt)
            let new = on ? j.steps.prefix(24).map(\.state) : []
            if new != steps { steps = new; needsLayout = true }
            name = clean(j.title, 120)
        }
        func turn(_ on: Bool) {
            spin.removeAllAnimations()
            guard on, CardLook.moves else { return }
            let a = CABasicAnimation(keyPath: "transform.rotation.z"); a.fromValue = 0; a.toValue = 2 * Double.pi; a.duration = 1; a.repeatCount = .infinity
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 60, preferred: 30)
            spin.add(a, forKey: "turn")
        }
        func rest() { turn(false) }
        func wake() { turn(busy) }
        func fit(_ w: CGFloat) -> CGFloat {
            // How long it has been running stands beside its title, when it ended beside what came of it.
            let x: CGFloat = 26, tw = CardLook.width(time.stringValue, time.font!), th = fitHeight(title, w - x - (busy ? tw + 8 : 0)), side = stop.isHidden ? (busy ? 0 : tw + 10) : stop.width + 10, lh = fitHeight(line, w - x - side)
            host.frame = NSRect(x: 0, y: 1, width: 18, height: 18); mark.frame = host.frame
            title.frame = NSRect(x: x - 2, y: 1, width: w - x - (busy ? tw + 4 : -4), height: th)
            var y = th + 4
            time.frame = NSRect(x: w - tw, y: busy ? 3 : y + 0.5, width: tw, height: 15)
            line.frame = NSRect(x: x - 2, y: y, width: w - x - side + 4, height: lh)
            stop.frame = NSRect(x: w - stop.width, y: y, width: stop.width, height: 24)
            y += stop.isHidden ? lh : max(lh, 24)
            // The steps of the job: done, under way, still to come.
            bar.isHidden = steps.isEmpty
            if !steps.isEmpty {
                y += 8
                bar.frame = NSRect(x: x, y: y, width: w - x, height: 4)
                CardLook.still {
                    let n = CGFloat(steps.count), gap: CGFloat = 3, sw = (w - x - gap * (n - 1)) / n
                    while (bar.layer?.sublayers?.count ?? 0) < steps.count { let l = CALayer(); l.cornerRadius = 2; bar.layer?.addSublayer(l) }
                    for (i, l) in (bar.layer?.sublayers ?? []).enumerated() {
                        l.isHidden = i >= steps.count
                        guard i < steps.count else { continue }
                        l.frame = CGRect(x: CGFloat(i) * (sw + gap), y: 0, width: sw, height: 4)
                        l.backgroundColor = (steps[i] == 2 ? white(0.62) : steps[i] == 1 ? petAccent : white(0.14)).cgColor
                    }
                }
                y += 4
            }
            return y
        }
    }

    private var jobs: [Jobs.Job] = [], rows: [Int: Row] = [:], stopping: [Int: Date] = [:], known = false
    private let none = islandLabel(13, .regular, 0.66, lines: 4), list = FlippedView()
    private lazy var scroll = DeskScroll(list)

    override init(_ a: [String: Any]) {
        super.init(a)
        none.stringValue = "Claude is not working on anything in the background. Ask for something bigger, and you can watch it here while you do other things."
        add(none, scroll)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    static func runs(_ j: Jobs.Job) -> Bool { j.state == .starting || j.state == .working }
    static func span(_ s: TimeInterval) -> String {
        let f = DateComponentsFormatter(); f.unitsStyle = .abbreviated; f.maximumUnitCount = 2; f.allowedUnits = s < 60 ? [.second] : [.day, .hour, .minute]
        return f.string(from: max(s, 0)) ?? ""
    }
    override var every: Double? { 1 }
    override func fetch() throws -> Any? {
        defer { hold(self) }
        let all = DeskJobs.sample ?? (testMode ? [] : Jobs.shared.all)
        // What runs, then what ended lately.
        return all.filter(DeskJobs.runs) + all.filter { !DeskJobs.runs($0) && -($0.endedAt ?? $0.startedAt).timeIntervalSinceNow < 86_400 }.prefix(3)
    }
    override func show(_ found: Any?) {
        jobs = found as? [Jobs.Job] ?? []
        // One that goes on all the same can be stopped again.
        stopping = stopping.filter { id, at in -at.timeIntervalSinceNow < 20 && jobs.contains { $0.id == id && DeskJobs.runs($0) } }
        for (id, r) in rows where !jobs.contains(where: { $0.id == id }) { rows[id] = nil; vanish(r) }
        for j in jobs {
            let fresh = rows[j.id] == nil, r = rows[j.id] ?? Row(frame: .zero)
            if fresh {
                rows[j.id] = r; list.addSubview(r); if known { appear(r) }
                r.shades = (0, 0, 0)
                r.onStop = { [weak self] in
                    self?.stopping[j.id] = Date(); self?.look()
                    if !testMode { DispatchQueue.global(qos: .userInitiated).async { Jobs.shared.stop(j.id) } }
                }
            }
            r.set(j, stopping: stopping[j.id] != nil)
            // What is finished can be looked at.
            let files = !DeskJobs.runs(j) && !j.files.isEmpty
            r.action = files ? { DeskDo.reveal(j.folder.appendingPathComponent(j.files[0])) } : nil
            r.toolTip = files ? "Show the files" : clean(j.title, 300)
        }
        known = true
        onChange()
    }
    override func live(_ on: Bool) { super.live(on); rows.values.forEach { on ? $0.wake() : $0.rest() } }
    override var corner: String { let n = jobs.filter(DeskJobs.runs).count; return n == 0 ? "" : DeskNumber.count(n) + " running" }
    override func wheel(_ e: NSEvent) { scroll.wheel(e) }
    override func place(_ w: CGFloat) -> CGFloat {
        none.isHidden = !jobs.isEmpty; scroll.isHidden = jobs.isEmpty
        guard !jobs.isEmpty else {
            let h = fitHeight(none, w)
            none.frame = NSRect(x: -2, y: 0, width: w + 4, height: h)
            return h
        }
        var y: CGFloat = 0
        for j in jobs {
            guard let r = rows[j.id] else { continue }
            let h = r.fit(w)
            r.frame = NSRect(x: 0, y: y, width: w + 4, height: h); y += h + 15
        }
        return scroll.fit(x: 0, y: 1, width: w + 4, need: y - 13, most: 340)
    }
    override var said: String {
        jobs.isEmpty ? none.stringValue : jobs.map { j in "\(j.title): \(rows[j.id]?.line.stringValue ?? "")" + (DeskJobs.runs(j) ? ", for \(DeskJobs.span(-j.startedAt.timeIntervalSinceNow))" : "") }.joined(separator: "\n")
    }
}

// MARK: - 17 buddy

/// Nine itself. How it feels comes from the Mac and the time of day; nothing it says is made up.
final class DeskBuddy: DeskBody {
    struct Day: Equatable { var hour = 11, weekday = 4, idle = 2.0, load: Double?, battery: Int?, plugged = true, charging = false, done: String? }
    enum Feeling: Equatable { case fine, sleepy, asleep, hot, hungry, eating, glad }
    private struct Life: Codable { var since: Date, pets: Int }
    static var sample: Day? = testMode ? Day(load: 12, battery: 81) : nil
    private static let file = "desk-buddy"

    private let hand = DeskPress(frame: .zero), host = HostView(frame: .zero), pet = PetLayer(), floor = CAShapeLayer(), drop = CAShapeLayer(), thought = CALayer(), bolt = Glyph()
    private let line = islandLabel(15, .semibold, 1, lines: 3), days = islandLabel(11.5, .regular, 0.52)
    private var life: Life, feeling = Feeling.fine, says = "", warm = 0, petted: Date?, timer: Timer?, pointer = CGPoint.zero, blink = Date(), stopped = false
    /// Late at night its eyes fall shut now and then.
    private var nods = !CardLook.moves || testMode, nod = Date().addingTimeInterval(3)
    private static let side: CGFloat = 150

    override init(_ a: [String: Any]) {
        // It has lived here since Claude9 made its folder.
        let born = (try? FileManager.default.attributesOfItem(atPath: supportDir().path)[.creationDate]) as? Date ?? Date()
        life = DeskKeep.load(DeskBuddy.file, Life.self) ?? Life(since: testMode ? Date().addingTimeInterval(-11 * 86_400) : born, pets: testMode ? 34 : 0)
        super.init(a)
        floor.fillColor = white(0.055).cgColor
        drop.fillColor = NSColor(srgbRed: 0.62, green: 0.84, blue: 1, alpha: 1).cgColor; drop.isHidden = true
        let d = CGMutablePath(); d.move(to: pt(0, -9)); d.addCurve(to: pt(0, 6), control1: pt(3, -4), control2: pt(8.5, 6)); d.addCurve(to: pt(0, -9), control1: pt(-8.5, 6), control2: pt(-3, -4)); drop.path = d
        // A thought: two small bubbles and one with what it thinks of.
        for (x, y, r) in [(4.0, 41.0, 3.0), (13.0, 33.0, 4.5)] as [(CGFloat, CGFloat, CGFloat)] { let b = CAShapeLayer(); b.path = ellipse(pt(x, y), r, r); b.fillColor = white(0.16).cgColor; thought.addSublayer(b) }
        let b = CALayer(); b.frame = CGRect(x: 18, y: 0, width: 38, height: 32); b.cornerRadius = 16; b.backgroundColor = white(0.16).cgColor; thought.addSublayer(b)
        thought.isHidden = true; bolt.isHidden = true
        for l in [floor, pet, drop, thought] as [CALayer] { host.layer?.addSublayer(l) }
        hand.shades = (0, 0, 0); hand.name = "Pet Nine"; hand.toolTip = "Pet Nine"; hand.action = { [weak self] in self?.pat() }
        hand.addSubview(host); hand.addSubview(bolt)
        line.alignment = .center; days.alignment = .center
        add(hand, line, days)
        feel(DeskBuddy.sample ?? Day(hour: Calendar.current.component(.hour, from: Date()), weekday: Calendar.current.component(.weekday, from: Date())), first: true)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var wish: CGFloat { 260 }
    override var every: Double? { 4 }

    override func fetch() throws -> Any? {
        defer { hold(self) }
        if testMode { return DeskBuddy.sample }
        let now = Calendar.current.dateComponents([.hour, .weekday], from: Date()), b = MacPower.battery()
        var d = Day(hour: now.hour ?? 12, weekday: now.weekday ?? 2, idle: Activity.anyAge, load: MacLoad.processor(), battery: b?.percent, plugged: b?.plugged ?? true, charging: b?.charging ?? false)
        d.done = Jobs.shared.all.first { $0.state == .done && -($0.endedAt ?? .distantPast).timeIntervalSinceNow < 180 }?.title
        return d
    }
    override func show(_ found: Any?) { if let d = found as? Day { feel(d); count() } }

    /// What moves it most comes first.
    static func feeling(_ d: Day, warm: Bool) -> Feeling {
        if d.done != nil { return .glad }
        if let b = d.battery, b <= 20, !d.plugged { return .hungry }
        if warm { return .hot }
        let night = d.hour >= 23 || d.hour < 6
        if d.idle > (night ? 45 : 240) { return .asleep }
        if d.charging, let b = d.battery, b < 80 { return .eating }
        return night ? .sleepy : .fine
    }
    /// One of several lines for each feeling. It keeps to it for the hour.
    static func words(_ f: Feeling, _ d: Day, turn: Int) -> String {
        let power = d.battery.map { DeskNumber.percent(Double($0)) } ?? "", load = DeskNumber.percent(d.load ?? 0), weekend = d.weekday == 1 || d.weekday == 7, did = clean(d.done ?? "", 60)
        let l: [String]
        switch f {
        case .glad: l = ["All done: " + did + (did.last.map { ".!?…".contains($0) } ?? true ? "" : ".")]
        case .hungry: l = ["I’m hungry. Only \(power) left.", "\(power) left. Is there a cable around?"]
        case .hot: l = ["Phew, it’s warm in here. The processor is at \(load).", "The Mac is working hard: \(load)."]
        case .asleep: l = ["Shh. Nine is asleep.", "Zzz."]
        case .eating: l = ["Ah, fresh power. \(power) already.", "Charging, \(power). Much better."]
        case .sleepy: l = d.hour < 6 && d.hour >= 3 ? ["You’re up early. Or still?", "It’s very early."] : ["It’s late. We can go on tomorrow.", "I can hardly keep my eyes open."]
        case .fine:
            switch d.hour {
            case ..<10: l = weekend ? ["Good morning. No hurry today.", "A slow morning suits me."] : ["Good morning. What comes first?", "A new day. I’m awake."]
            case ..<12: l = ["What are we up to?", "I’m right here if you need me.", "Going well so far?"]
            case ..<14: l = ["Have you eaten yet?", "Time for a break?"]
            case ..<18: l = weekend ? ["A quiet afternoon. I like it.", "Anything fun planned?"] : ["We’re getting on well.", "Shall I take something off your hands?", "Stretch a little. I just did."]
            default: l = ["Nice evening. What’s left for today?", "Winding down?", "I like it when it gets quiet."]
            }
        }
        return l[turn % l.count]
    }
    private func feel(_ d: Day, first: Bool = false) {
        // Warm only when it stays busy, and cool again only when it is calm for a while.
        warm = min(max(warm + ((d.load ?? 0) > 75 ? 1 : (d.load ?? 0) < 55 ? -1 : 0), 0), 4)
        if testMode, (d.load ?? 0) > 75 { warm = 4 }
        let was = feeling
        feeling = DeskBuddy.feeling(d, warm: warm >= 3 || (was == .hot && warm > 0))
        let c = Calendar.current.dateComponents([.day, .hour], from: Date())
        let new = DeskBuddy.words(feeling, d, turn: (c.day ?? 0) * 24 + (c.hour ?? 0))
        if petted == nil { say(new) } else { says = new }
        if first || was != feeling { dress(!first) }
    }
    private func say(_ s: String) {
        says = s
        guard line.stringValue != s else { return }
        CardLook.words(line, s); onChange()
    }
    private var mood: PetLayer.Mood {
        if stopped { return .stopped }
        if petted != nil { return .happy }
        switch feeling { case .fine: return .calm; case .sleepy: return nods ? .blind : .calm; case .asleep: return .asleep; case .hot: return .busy; case .hungry: return .sorry; case .eating, .glad: return .happy }
    }
    private func dress(_ animated: Bool = true) {
        pet.set(mood, animated: animated && isOn)
        let hot = feeling == .hot && !stopped, hungry = feeling == .hungry && !stopped
        CardLook.still { drop.isHidden = !hot; thought.isHidden = !hungry }
        bolt.isHidden = !hungry
        bolt.set("bolt.fill", 14, .bold, petAccent)
        drop.removeAllAnimations()
        if hot, isOn, CardLook.moves {
            let y = CABasicAnimation(keyPath: "transform.translation.y"); y.fromValue = -6; y.toValue = 16
            let o = CAKeyframeAnimation(keyPath: "opacity"); o.values = [0, 1, 1, 0]; o.keyTimes = [0, 0.2, 0.75, 1]
            let g = CAAnimationGroup(); g.animations = [y, o]; g.duration = 1.9; g.repeatCount = .infinity
            drop.add(g, forKey: "drip")
        }
        if hungry, animated, isOn, CardLook.moves { thought.add(CardLook.springy("transform.scale", 0.5, 1, 0.4), forKey: "pop"); appear(bolt) }
    }
    private func pat() {
        guard !stopped else { return }
        life.pets += 1
        DeskKeep.save(DeskBuddy.file, life)
        let mine = Date()
        petted = mine
        pet.set(.happy, animated: isOn); pet.hop(feeling == .asleep ? 5 : 11)
        let keep = says
        CardLook.words(line, ["That’s nice.", "Once more?", "Right there.", "That tickles.", "I like you too."][life.pets % 5]); says = keep
        count(); onChange()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { [weak self] in
            guard let self, self.petted == mine else { return }
            self.petted = nil; self.dress(); self.say(self.says)
        }
    }
    private func count() {
        let n = max((Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: life.since), to: Date()).day ?? 0) + 1, 1)
        days.stringValue = (n == 1 ? "First day here" : "Day \(DeskNumber.count(n)) here") + (life.pets == 0 ? "" : life.pets == 1 ? ", petted once" : ", petted \(DeskNumber.count(life.pets)) times")
    }

    /// Its eyes follow the pointer, and now and then it blinks. Only while it is seen.
    private func watch() {
        let off = Safety.shared.stopped
        if off != stopped { stopped = off; dress() }
        guard !off, !ScreenLock.blocked, let w = window else { return }
        let p = NSEvent.mouseLocation
        if p != pointer {
            pointer = p
            let c = w.convertPoint(toScreen: host.convert(NSPoint(x: host.bounds.midX, y: host.bounds.midY), to: nil))
            pet.look(CGPoint(x: (p.x - c.x) / 260, y: (c.y - p.y) / 260), over: 0.16)
        }
        if feeling == .sleepy, petted == nil, CardLook.moves, Date() > nod {
            nods.toggle(); nod = Date().addingTimeInterval(nods ? .random(in: 1.6...3) : .random(in: 4...9))
            pet.set(mood, animated: true)
        }
        if Date() > blink { blink = Date().addingTimeInterval(.random(in: 2.8...7)); if mood == .calm || mood == .busy { pet.fidget() } }
    }
    override func live(_ on: Bool) {
        super.live(on)
        timer?.invalidate(); timer = nil
        guard on else { pet.freeze(); drop.removeAllAnimations(); petted = nil; return }
        if DeskKeep.load(DeskBuddy.file, Life.self) == nil { DeskKeep.save(DeskBuddy.file, life) }
        count(); pet.thaw(); dress()
        if testMode { pet.look(pt(-0.5, 0.2), over: 0); return }
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.watch() }
        t.tolerance = 0.03
        RunLoop.main.add(t, forMode: .common); timer = t
    }
    override func place(_ w: CGFloat) -> CGFloat {
        let s = DeskBuddy.side, x = (w - s) / 2
        hand.frame = NSRect(x: x - 14, y: 0, width: s + 28, height: s + 8)
        host.frame = hand.bounds
        CardLook.still {
            // Its round body in the middle; the tail sticks out to the right.
            let cx = hand.bounds.midX - 3
            pet.setSide(s, backing: window?.backingScaleFactor ?? 2)
            pet.position = CGPoint(x: cx, y: s / 2 + 4); pet.transform = CATransform3DMakeScale(s / 100, s / 100, 1)
            floor.path = ellipse(pt(cx - 2, s * 0.86 + 6), s * 0.36, 6.5)
            drop.position = pt(cx - s * 0.32, s * 0.24); thought.frame = CGRect(x: cx + s * 0.22, y: 2, width: 60, height: 48)
        }
        bolt.frame = NSRect(x: thought.frame.minX + 18, y: thought.frame.minY, width: 38, height: 32)
        var y = s + 14
        let h = fitHeight(line, w - 8)
        line.frame = NSRect(x: 4, y: y, width: w - 8, height: h); y += h + 6
        days.frame = NSRect(x: 0, y: y, width: w, height: 16)
        return y + 15
    }
    override var said: String { [line.stringValue, days.stringValue].filter { !$0.isEmpty }.joined(separator: "\n") }
}
