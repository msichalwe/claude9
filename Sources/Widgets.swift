import AppKit
import ImageIO
import QuartzCore

// Small floating cards with which Claude gives feedback. They come out of the notch, stand in a tidy stack at the right
// edge (or beside the thing they are about), and go away by themselves or when the person closes them.
//
// Each card is a window of exactly the card's size, so it takes clicks there and nowhere else. Its shadow is a second
// window underneath that never takes any. No card can take the keyboard or make Claude9 the active app.

// MARK: - what a card says

struct Widget: Equatable {
    enum State: String, CaseIterable { case waiting, running, done, failed }
    enum Direction: String, CaseIterable { case up, down, flat }
    struct Step: Equatable { var label: String; var state: State }
    struct Fact: Equatable {
        var label: String, value: String
        var change: String?
        var direction: Direction = .flat
        var good: Bool?                 // green or red; nil: neither, because "up" is not always good news
        var spark: [Double] = []
    }
    enum Kind: Equatable {
        case text(String)
        case steps([Step])
        case progress(Double?, detail: String?)             // nil: how far it is cannot be known
        case facts([Fact])
        case choices(question: String, answers: [String])   // the first answer is the one Claude suggests
        case image(Data, caption: String?)
        case timer(until: Date, from: Date, note: String?)
        case custom(WidgetMaker)                            // draws itself: the widgets of the gallery
        var name: String {
            switch self {
            case .custom(let m): return m.name
            case .text: return "text"
            case .steps: return "steps"
            case .progress: return "progress"
            case .facts: return "facts"
            case .choices: return "choices"
            case .image: return "image"
            case .timer: return "timer"
            }
        }
    }
    var id: String
    var kind: Kind
    var title: String
    var symbol: String?
    var footer: String?
    var near: CGRect?                   // global points, origin at the top left
    var seconds: Double?                // 0: until somebody closes it; nil: as long as its kind deserves

    init(id: String, kind: Kind, title: String, symbol: String? = nil, footer: String? = nil, near: CGRect? = nil, seconds: Double? = nil) {
        self.id = id; self.kind = kind; self.title = title; self.symbol = symbol; self.footer = footer; self.near = near; self.seconds = seconds
    }

    /// How long it stands: long enough to be read twice, then it makes room by itself. nil: until it is closed. What is
    /// still going on, waits for an answer or was put there by the person stays.
    var lasts: Double? {
        if let seconds { return seconds > 0 ? seconds : nil }
        func read(_ least: Double, _ most: Double) -> Double { min(max(least, Double(plain.count) / 7), most) }
        let own: Double?
        switch kind {
        case .text: own = read(28, 180)
        case .facts: own = read(75, 180)
        case .image: own = 90
        case .steps(let s): own = s.allSatisfy { $0.state == .done || $0.state == .failed } ? read(25, 60) : nil
        case .progress(let p, _): own = p == 1 ? 15 : nil
        case .choices, .timer: own = nil
        case .custom(let m): own = m.lasts
        }
        guard let own, let f = Widget.stay.factor else { return nil }
        return own * f
    }
    /// The person's own choice, in the menu.
    enum Stay: String, CaseIterable {
        case short, usual, long, always
        var factor: Double? { switch self { case .short: return 0.5; case .usual: return 1; case .long: return 3; case .always: return nil } }
        var name: String { switch self { case .short: return "Briefly"; case .usual: return "Long Enough to Read"; case .long: return "Three Times as Long"; case .always: return "Until I Close Them" } }
    }
    static var stay: Stay {
        get { testMode ? .usual : UserDefaults.standard.string(forKey: "cardsStay").flatMap(Stay.init(rawValue:)) ?? .usual }
        set { if !testMode { UserDefaults.standard.set(newValue.rawValue, forKey: "cardsStay") } }
    }

    /// The card's words, for Copy and for VoiceOver.
    var plain: String {
        var l = [title]
        switch kind {
        case .text(let t): l.append(t.replacingOccurrences(of: "**", with: ""))
        case .steps(let s): l += s.map { ["waiting": "[ ] ", "running": "[…] ", "done": "[x] ", "failed": "[!] "][$0.state.rawValue, default: ""] + $0.label }
        case .progress(let p, let d): l += [p.map { "\(Widget.percent($0)) %" }, d].compactMap { $0 }
        case .facts(let f): l += f.map { "\($0.label): \($0.value)" + ($0.change.map { " (\($0))" } ?? "") }
        case .choices(let q, let a): l += [q] + a.map { "- " + $0 }
        case .image(_, let c): l += [c].compactMap { $0 }
        case .timer(let u, _, let n): l += ["until " + Widget.moment(u), n].compactMap { $0 }
        case .custom(let m): l += [m.words()].filter { !$0.isEmpty }
        }
        if let footer { l.append(footer) }
        return l.joined(separator: "\n")
    }
    /// What it asks. An answer that is pressed means nothing without that, and is one of several words that somebody else has written.
    var asks: String? {
        guard case .choices(let q, let a) = kind else { return nil }
        return "[a card with the answers \(a.map { "“\($0)”" }.joined(separator: ", "))] \(title.isEmpty ? "" : title + ": ")\(q)"
    }
    /// Never "100 %" before it is.
    static func percent(_ p: Double) -> Int { p >= 1 ? 100 : min(99, Int((p * 100).rounded())) }
    private static let clock: DateFormatter = { let f = DateFormatter(); f.timeStyle = .short; f.dateStyle = .none; return f }()
    private static let day: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEEdMMMjmm"); return f }()
    /// "14:30", with its day unless that is today.
    static func moment(_ d: Date) -> String { (Calendar.current.isDateInToday(d) ? clock : day).string(from: d) }
}

/// Makes the middle of a card that draws itself. Another maker, another card, even when the name is the same.
final class WidgetMaker: Equatable {
    let name: String, make: () -> WidgetBody
    /// How long a card of this kind stands by itself. nil: until it is closed.
    var lasts: Double?
    /// What it says, in words (main thread).
    var words: () -> String = { "" }
    /// What it was told when it was opened.
    var given: [String: Any] = [:]
    init(_ name: String, _ make: @escaping () -> WidgetBody) { self.name = name; self.make = make }
    static func == (a: WidgetMaker, b: WidgetMaker) -> Bool { a === b }
}

// MARK: - from a tool call

extension Widget {
    private static let common: Set<String> = ["id", "kind", "title", "symbol", "footer", "near", "seconds"]
    private static let own: [String: [String]] = [
        "text": ["text"], "steps": ["steps"], "progress": ["progress", "detail"], "facts": ["facts"],
        "choices": ["question", "answers"], "image": ["image", "caption"], "timer": ["in_seconds", "until", "detail"],
    ]
    private static let order = ["text", "steps", "progress", "facts", "choices", "image", "timer"]

    static let schema: [String: Any] = {
        func s(_ d: String, _ max: Int) -> [String: Any] { ["type": "string", "maxLength": max, "description": d] }
        func n(_ d: String) -> [String: Any] { ["type": "number", "description": d] }
        func list(_ d: String, _ min: Int, _ max: Int, _ item: [String: Any]) -> [String: Any] {
            ["type": "array", "minItems": min, "maxItems": max, "description": d, "items": item]
        }
        func object(_ p: [String: Any], _ req: [String]) -> [String: Any] {
            ["type": "object", "properties": p, "required": req, "additionalProperties": false]
        }
        return object([
            "id": s("Your name for the card. The same id again updates it in place.", 40),
            "kind": ["type": "string", "enum": order + Answers.kinds, "description": "What the card shows; give that kind's own fields too."],
            "title": s("A few words.", 80),
            "symbol": s("SF Symbol name beside the title.", 60),
            "footer": s("One small line at the bottom, e.g. a source or a time.", 90),
            "near": object(["x": n("left"), "y": n("top"), "width": n("width"), "height": n("height")], ["x", "y", "width", "height"])
                .merging(["description": "Put the card beside this part of the screen (points, origin top left) without covering it. Default: a stack at the right edge."]) { a, _ in a },
            "seconds": n("Fades after this long (2 to 3600, counted while the user is at the Mac); 0: stays until closed. Leave it out: an answer goes when it has been read, what still runs or asks stays."),
            "text": s("kind text: the message. **bold**, lists with \"- \" or \"1. \", line breaks. Kinds link and about: a few sentences.", 1500),
            "steps": list("kind steps.", 1, 12, object(["label": s("A few words.", 120),
                                                        "state": ["type": "string", "enum": State.allCases.map(\.rawValue)]], ["label", "state"])),
            "progress": n("kind progress: 0 to 1. Leave it out while it cannot be known."),
            "detail": s("kinds progress and timer: a few more words, e.g. \"112 of 180 files\".", 120),
            "facts": list("kinds facts and about.", 1, 8, object([
                "label": s("What it is.", 60), "value": s("As it should be read, with its unit.", 120),
                "change": s("E.g. \"+12 %\".", 16),
                "direction": ["type": "string", "enum": Direction.allCases.map(\.rawValue), "description": "Default: from the sign of change."],
                "good": ["type": "boolean", "description": "Colours the change green or red. Leave out when it is neither."],
                "spark": list("Small line chart, oldest first.", 2, 60, ["type": "number"])], ["label", "value"])),
            "question": s("kind choices.", 240),
            "answers": list("kind choices. The first one is highlighted as your suggestion.", 2, 4, ["type": "string", "maxLength": 36]),
            "image": ["type": "string", "description": "kind image: a JPEG or PNG in base64, up to 8 MB."],
            "caption": s("kinds image and pictures.", 200),
            "in_seconds": n("kind timer: rings after this many seconds (1 to 604800)."),
            "until": s("kind timer, instead of in_seconds: the moment, e.g. 2026-12-22T14:30:00+01:00.", 40),
        ].merging(Answers.schema) { a, _ in a }, ["id", "kind", "title"])
    }()

    /// Reads one JSON object and remembers which fields nobody asked for.
    private struct Reader {
        let j: [String: Any], at: String
        func name(_ k: String) -> String { "“\(at)\(k)”" }
        func has(_ k: String) -> Bool { j[k] != nil && !(j[k] is NSNull) }
        func string(_ k: String, _ max: Int, lines: Bool = false) throws -> String? {
            guard has(k) else { return nil }
            guard let raw = j[k] as? String else { throw C9Error("\(name(k)) must be text.") }
            let s = Widget.tidy(raw, lines: lines)
            guard s.count <= max else { throw C9Error("\(name(k)) is \(s.count) characters long; a card takes at most \(max). Say it more briefly.") }
            guard s.unicodeScalars.count <= max * 4 + 20 else { throw C9Error("\(name(k)) has too many accents or joined characters.") }
            return s.isEmpty ? nil : s
        }
        func needed(_ k: String, _ max: Int, lines: Bool = false) throws -> String {
            guard let s = try string(k, max, lines: lines) else { throw C9Error("\(name(k)) is missing or empty.") }
            return s
        }
        func number(_ k: String, _ r: ClosedRange<Double>, _ hint: String = "") throws -> Double? {
            guard has(k) else { return nil }
            guard let d = Widget.number(j[k]) else { throw C9Error("\(name(k)) must be a number.") }
            guard r.contains(d) else { throw C9Error("\(name(k)) must be between \(Widget.short(r.lowerBound)) and \(Widget.short(r.upperBound)), not \(Widget.short(d)).\(hint)") }
            return d
        }
        func list(_ k: String, _ r: ClosedRange<Int>, _ what: String) throws -> [Any] {
            guard has(k) else { throw C9Error("\(name(k)) is missing: give \(r.lowerBound) to \(r.upperBound) \(what).") }
            guard let a = j[k] as? [Any] else { throw C9Error("\(name(k)) must be a list.") }
            guard r.contains(a.count) else { throw C9Error("\(name(k)) has \(a.count) \(what); a card takes \(r.lowerBound) to \(r.upperBound).") }
            return a
        }
        func only(_ allowed: Set<String>, _ hint: (String) -> String?) throws {
            for k in j.keys.sorted() where !allowed.contains(k) {
                throw C9Error(hint(k) ?? "Unknown field \(name(String(k.prefix(40)))). Fields here: \(allowed.sorted().joined(separator: ", ")).")
            }
        }
    }

    /// Without control characters, without those that turn the reading direction round, and without those that show
    /// nothing at all: all of them could make a text look like another one. (Joiners stay: emoji and some scripts need them.)
    private static func tidy(_ s: String, lines: Bool) -> String {
        var out = String.UnicodeScalarView()
        for u in s.replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars {
            if u == "\n" || u == "\r" { out.append(lines ? "\n" : " "); continue }
            if u == "\t" { out.append(" "); continue }
            let v = u.value
            if v < 32 || (127..<160).contains(v) || (0x202A...0x202E).contains(v) || (0x2066...0x2069).contains(v) || [0xAD, 0x61C, 0x200B, 0x200E, 0x200F, 0x2028, 0x2029, 0xFEFF].contains(v) || (0x2060...0x2064).contains(v) { continue }
            out.append(u)
        }
        return String(out).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static func number(_ v: Any?) -> Double? {
        // true and false are numbers to Foundation, but not to anyone who writes a tool call.
        guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
        return n.doubleValue
    }
    private static func short(_ d: Double) -> String { d == d.rounded() && abs(d) < 1e15 ? String(Int(d)) : String(format: "%g", d) }

    static func parse(_ json: [String: Any]) throws -> Widget {
        let r = Reader(j: json, at: "")
        guard let kindName = try r.string("kind", 20), let fields = own[kindName] ?? Answers.fields[kindName] else {
            throw C9Error("“kind” must be one of \((order + Answers.kinds).joined(separator: ", ")).")
        }
        // (The cards of Answers.swift check their fields themselves: they know other names for them too.)
        if own[kindName] != nil { try r.only(common.union(fields)) { k in
            guard let home = order.first(where: { own[$0]?.contains(k) == true }) ?? Answers.kinds.first(where: { Answers.fields[$0]?.contains(k) == true }) else { return nil }
            return "“\(k)” belongs to kind \(home), but this card is kind \(kindName), which takes \(fields.joined(separator: ", "))."
        } }
        let title = try r.string("title", 80) ?? Answers.title(kindName, json) ?? r.needed("title", 80)
        let id = try r.string("id", 40) ?? (own[kindName] == nil ? String(title.prefix(40)) : r.needed("id", 40))
        let symbol = try r.string("symbol", 60)
        if let symbol, NSImage(systemSymbolName: symbol, accessibilityDescription: nil) == nil {
            throw C9Error("“\(symbol)” is not an SF Symbol on this Mac. Leave symbol out, or use one like envelope, calendar, folder or chart.bar.")
        }
        var near: CGRect?
        if r.has("near") {
            guard let n = json["near"] as? [String: Any] else { throw C9Error("“near” must be an object with x, y, width and height.") }
            let q = Reader(j: n, at: "near.")
            try q.only(["x", "y", "width", "height"]) { _ in nil }
            func side(_ k: String, _ low: Double) throws -> Double {
                guard let v = try q.number(k, low...50_000) else { throw C9Error("“near.\(k)” is missing.") }
                return v
            }
            near = CGRect(x: try side("x", -50_000), y: try side("y", -50_000), width: try side("width", 0), height: try side("height", 0))
        }
        return Widget(id: id, kind: try content(kindName, r), title: title, symbol: symbol, footer: try r.string("footer", 90), near: near,
                      seconds: try r.number("seconds", 0...3600).map { $0 > 0 ? max($0, 2) : 0 })
    }

    private static func content(_ kind: String, _ r: Reader) throws -> Kind {
        func objects(_ k: String, _ n: ClosedRange<Int>, _ what: String, _ allowed: Set<String>) throws -> [Reader] {
            try r.list(k, n, what).enumerated().map { i, v in
                guard let o = v as? [String: Any] else { throw C9Error("“\(k)[\(i)]” must be an object with \(allowed.sorted().joined(separator: ", ")).") }
                let q = Reader(j: o, at: "\(k)[\(i)].")
                try q.only(allowed) { _ in nil }
                return q
            }
        }
        if Answers.kinds.contains(kind) { return .custom(try Answers.maker(kind, r.j)) }
        switch kind {
        case "text": return .text(try r.needed("text", 1500, lines: true))
        case "steps":
            return .steps(try objects("steps", 1...12, "steps", ["label", "state"]).map { q in
                guard let s = State(rawValue: try q.needed("state", 20)) else { throw C9Error("\(q.name("state")) must be waiting, running, done or failed.") }
                return Step(label: try q.needed("label", 120), state: s)
            })
        case "progress":
            return .progress(try r.number("progress", 0...1, " For 64 % write 0.64."), detail: try r.string("detail", 120))
        case "facts":
            return .facts(try objects("facts", 1...8, "facts", ["label", "value", "change", "direction", "good", "spark"]).map { q in
                var f = Fact(label: try q.needed("label", 60), value: try q.needed("value", 120), change: try q.string("change", 16))
                if let c = f.change { f.direction = c.hasPrefix("+") ? .up : c.hasPrefix("-") || c.hasPrefix("−") || c.hasPrefix("–") ? .down : .flat }
                if let d = try q.string("direction", 10) {
                    guard let v = Direction(rawValue: d) else { throw C9Error("\(q.name("direction")) must be up, down or flat.") }
                    f.direction = v
                }
                if q.has("good") {
                    guard let g = q.j["good"] as? NSNumber, CFGetTypeID(g) == CFBooleanGetTypeID() else { throw C9Error("\(q.name("good")) must be true or false.") }
                    f.good = g.boolValue
                }
                if q.has("spark") {
                    f.spark = try q.list("spark", 2...60, "numbers").map {
                        guard let d = number($0), abs(d) < 1e15 else { throw C9Error("\(q.name("spark")) must hold numbers only.") }
                        return d
                    }
                }
                return f
            })
        case "choices":
            let a: [String] = try r.list("answers", 2...4, "answers").enumerated().map { i, v in
                guard let s = v as? String else { throw C9Error("“answers[\(i)]” must be text.") }
                let t = tidy(s, lines: false)
                guard !t.isEmpty, t.count <= 36, t.unicodeScalars.count <= 164 else { throw C9Error("“answers[\(i)]” must have 1 to 36 characters: it is a button.") }
                return t
            }
            guard Set(a).count == a.count else { throw C9Error("Two of the “answers” are the same.") }
            return .choices(question: try r.needed("question", 240, lines: true), answers: a)
        case "image":
            guard let s = r.j["image"] as? String, !s.isEmpty else { throw C9Error("“image” is missing: give a JPEG or PNG in base64.") }
            guard s.utf8.count <= 11_200_000 else { throw C9Error("“image” is too large; a card takes up to 8 MB. Make the picture smaller.") }
            var code = s[...]
            if s.hasPrefix("data:"), let comma = s.firstIndex(of: ",") { code = s[s.index(after: comma)...] }
            guard let d = Data(base64Encoded: String(code), options: .ignoreUnknownCharacters), picture(d, 8) != nil else {
                throw C9Error("“image” is not a readable JPEG or PNG in base64 (up to 50 megapixels).")
            }
            return .image(d, caption: try r.string("caption", 200))
        default:
            let now = Date(), secs = try r.number("in_seconds", 1...604_800), note = try r.string("detail", 120)
            if let secs {
                guard !r.has("until") else { throw C9Error("Give either “in_seconds” or “until”, not both.") }
                return .timer(until: now.addingTimeInterval(secs), from: now, note: note)
            }
            guard let u = try r.string("until", 40) else { throw C9Error("A timer needs “in_seconds” or “until”.") }
            let f = ISO8601DateFormatter(), g = ISO8601DateFormatter()
            g.formatOptions.insert(.withFractionalSeconds)
            guard let d = f.date(from: u) ?? g.date(from: u) else { throw C9Error("“until” must be a moment like 2026-12-22T14:30:00+01:00, with its time zone.") }
            guard d > now, d < now.addingTimeInterval(604_800) else { throw C9Error("“until” must lie within the next 7 days.") }
            return .timer(until: d, from: now, note: note)
        }
    }

    /// A JPEG or PNG made small enough for a card, or nil. Any thread. The size is read before anything is unpacked.
    static func picture(_ d: Data, _ side: Int = 1000) -> CGImage? {
        guard let s = CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(s) as String?, ["public.jpeg", "public.png"].contains(type),
              let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w < 60_000, h < 60_000, w * h <= 50_000_000 else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                          kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary)
    }
}

// MARK: - the look

private func white(_ a: CGFloat) -> NSColor { NSColor.white.withAlphaComponent(ink(a)) }
private let cardBlack = NSColor(srgbRed: 0.043, green: 0.043, blue: 0.047, alpha: 1)
private let doneGreen = NSColor(srgbRed: 0.373, green: 0.827, blue: 0.553, alpha: 1)
private let failRed = NSColor(srgbRed: 1, green: 0.42, blue: 0.42, alpha: 1)
private let pad: CGFloat = 16
/// Rounded digits that are all equally wide, so that a number that counts does not shake.
private func digitFont(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
    let f = islandFont(size, weight)
    let d = f.fontDescriptor.addingAttributes([.featureSettings: [[NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                                                                   NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector]]])
    return NSFont(descriptor: d, size: size) ?? f
}
private func quietly(_ f: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); f(); CATransaction.commit() }
private func textWidth(_ s: String, _ f: NSFont) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: f]).width) + 5 }
/// The same as white at that strength on a card, for symbols: they come out too faint with a see-through colour.
private func grey(_ a: CGFloat) -> NSColor { cardBlack.blended(withFraction: ink(a), of: .white) ?? .white }

/// Draws an SF Symbol in one colour in the middle of a frame, as sharp as the display allows. (Coloured as a palette, a
/// symbol made of several parts would lose the ones that lie on top, the "!" in a warning sign for one.)
private func drawSymbol(_ image: NSImage, _ color: NSColor, in b: NSRect) {
    guard let c = NSGraphicsContext.current?.cgContext else { return }
    let s = image.size, r = NSRect(x: b.midX - s.width / 2, y: b.midY - s.height / 2, width: s.width, height: s.height)
    c.beginTransparencyLayer(auxiliaryInfo: nil)
    image.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    color.setFill(); b.fill(using: .sourceAtop)
    c.endTransparencyLayer()
}

final class Glyph: NSView {
    private var image: NSImage?, color = NSColor.white
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    func set(_ name: String?, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) {
        image = name.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: weight))
        self.color = color
        needsDisplay = true
    }
    override func draw(_ dirty: NSRect) { if let image { drawSymbol(image, color, in: bounds) } }
}

/// Close, pin and copy: only a symbol, with a light disc behind it while the pointer is on it. Claude's own pointer
/// does not press them.
private final class CardKey: NSView {
    var symbol: String { didSet { if symbol != oldValue { needsDisplay = true } } }
    var name: String
    var action: () -> Void = {}
    private var hot = false, down = false
    init(_ symbol: String, _ name: String) {
        self.symbol = symbol; self.name = name
        super.init(frame: .zero)
        toolTip = name
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseEntered(with e: NSEvent) { hot = true; needsDisplay = true }
    override func mouseExited(with e: NSEvent) { hot = false; needsDisplay = true }
    override func viewDidHide() { hot = false; down = false }
    override func mouseDown(with e: NSEvent) { down = programBehind(e) != "Claude9"; needsDisplay = true }
    override func mouseDragged(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) {
        let go = down && bounds.contains(convert(e.locationInWindow, from: nil))
        down = false; needsDisplay = true
        if go { action() }
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { name }
    override func accessibilityPerformPress() -> Bool { action(); return true }
    override func draw(_ dirty: NSRect) {
        if hot || down { white(down ? 0.24 : 0.14).setFill(); NSBezierPath(ovalIn: bounds.insetBy(dx: 1.5, dy: 1.5)).fill() }
        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        guard let i = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else { return }
        drawSymbol(i, hot ? .white : grey(0.66), in: bounds)
    }
}
private func fade(_ v: NSView, _ secs: Double = 0.18) {
    guard Motion.on else { return }
    v.wantsLayer = true
    let t = CATransition(); t.type = .fade; t.duration = secs
    v.layer?.add(t, forKey: "words")
}
/// Changes a label's words, softly if they are on show already.
private func say(_ l: NSTextField, _ s: String, _ animated: Bool) {
    guard l.stringValue != s else { return }
    if animated { fade(l) }
    l.stringValue = s
}
private func spring(_ key: String, _ from: Any?, _ to: Any?, _ secs: Double = 0.45, bounce: Double = 0) -> CASpringAnimation {
    let a = CASpringAnimation(perceptualDuration: secs, bounce: bounce)
    a.keyPath = key; a.fromValue = from; a.toValue = to; a.duration = a.settlingDuration
    return a
}

/// One clock for everything that this file moves itself (windows and counting numbers). It runs with the display, and
/// only while something moves.
final class Motion: NSObject {
    static let shared = Motion()
    static var on: Bool { !PetLayer.still && !Widgets.calm }
    private var link: CADisplayLink?
    private var jobs: [ObjectIdentifier: (Double) -> Bool] = [:]
    private var last: CFTimeInterval = 0
    private override init() {
        super.init()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.finish() }
    }

    /// `step` gets the seconds since the last frame and says whether it wants another one.
    func run(_ owner: AnyObject, _ step: @escaping (Double) -> Bool) {
        jobs[ObjectIdentifier(owner)] = step
        guard link == nil else { return }
        // A display that sleeps draws no frames: nothing would ever arrive where it is going.
        guard let s = NSScreen.main ?? NSScreen.screens.first, CGDisplayIsAsleep(CGMainDisplayID()) == 0 else { finish(); return }
        let l = s.displayLink(target: self, selector: #selector(tick))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        last = 0; link = l
        l.add(to: .main, forMode: .common)
    }
    func stop(_ owner: AnyObject) { jobs[ObjectIdentifier(owner)] = nil }
    /// No display: everything is where it was going.
    func finish() { let all = jobs; jobs = [:]; for j in all.values { _ = j(60) }; link?.invalidate(); link = nil }

    @objc private func tick(_ l: CADisplayLink) {
        let dt = last == 0 ? 1.0 / 120 : min(max(l.timestamp - last, 0.001), 0.05)
        last = l.timestamp
        for (k, j) in jobs where !j(dt) { jobs[k] = nil }
        if jobs.isEmpty { link?.invalidate(); link = nil }
    }
}

/// A number inside a text ("€ 1,284.50"), taken apart so that it can count to the next one.
struct CountingText {
    let head: String, tail: String, value: Double, decimals: Int, group: Character?, point: Character

    init?(_ s: String) {
        let seps: Set<Character> = [".", ",", " ", "\u{202F}", "\u{A0}", "'", "’"]
        func digit(_ c: Character) -> Bool { c.isASCII && c.isNumber }
        guard s.count <= 40, let a = s.firstIndex(where: digit), let b = s.lastIndex(where: digit) else { return nil }
        let token = s[a...b], used = token.filter { !digit($0) }
        guard used.allSatisfy(seps.contains), token.filter(digit).count <= 13 else { return nil }
        let kinds = Set(used)
        var g: Character?, p: Character = ".", d = 0
        if let last = used.last {
            let after = token.distance(from: token.lastIndex(of: last)!, to: token.endIndex) - 1
            if kinds.count > 2 { return nil }
            if kinds.count == 2 { p = last; d = after; g = kinds.first { $0 != last } }
            else if used.count > 1 || after == 3 || !(last == "." || last == ",") { g = last }
            else { p = last; d = after }
        }
        let raw = String(token.filter { digit($0) || (d > 0 && $0 == p) }.map { $0 == p && d > 0 ? "." : $0 })
        guard let v = Double(raw) else { return nil }
        head = String(s[..<a]); tail = String(s[s.index(after: b)...]); value = v; decimals = d; group = g; point = p
        // What is not a plain number (a time, a version, a phone number) does not come out the same, and does not count.
        guard text(v) == s else { return nil }
    }
    func text(_ v: Double) -> String {
        let parts = String(format: "%.\(decimals)f", v).split(separator: ".")
        var whole = ""
        for (i, c) in parts[0].enumerated() {
            if let group, i > 0, (parts[0].count - i) % 3 == 0 { whole.append(group) }
            whole.append(c)
        }
        return head + whole + (parts.count > 1 ? String(point) + parts[1] : "") + tail
    }
}

/// A label whose number counts to its new value.
final class CountLabel: NSTextField {
    private(set) var goal = ""
    private var shown = 0.0
    var style: (String) -> NSAttributedString = { NSAttributedString(string: $0) }

    func set(_ s: String, animated: Bool, fromZero: Bool = false) {
        guard s != goal else { return }
        let old = CountingText(goal), new = CountingText(s), first = goal.isEmpty, was = goal.count
        goal = s
        Motion.shared.stop(self)
        // (A shorter number would be too narrow a place for the ones on the way to it.)
        guard animated, Motion.on, let new, s.count >= (old == nil ? 0 : was), (first && fromZero) || (old.map { $0.head == new.head && $0.tail == new.tail } ?? false) else {
            if animated, !first { fade(self) }
            shown = new?.value ?? 0
            attributedStringValue = style(s)
            return
        }
        let from = first ? 0 : shown, to = new.value
        var t = 0.0
        attributedStringValue = style(new.text(from))
        Motion.shared.run(self) { [weak self] dt in
            guard let self else { return false }
            t = min(t + dt / 0.6, 1)
            self.shown = from + (to - from) * (1 - pow(1 - t, 4))
            self.attributedStringValue = self.style(t < 1 ? new.text(self.shown) : s)
            return t < 1
        }
    }
    var width: CGFloat { goal.isEmpty ? 0 : ceil(style(goal).size().width) + 5 }
    static func make() -> CountLabel {
        let l = CountLabel(labelWithString: ""); l.isSelectable = false; l.lineBreakMode = .byTruncatingTail; l.maximumNumberOfLines = 1
        return l
    }
}

/// A part of a card that takes the pointer itself (a slider, a field). The rest of a card is one surface to drag it by.
protocol WidgetHand: NSView {}

/// The look of the cards, for the widgets in other files.
enum CardLook {
    static let green = doneGreen, red = failRed, edge = pad
    /// Dark on something light, and the thin dark gap around a mark. The ground itself is glass, not this colour.
    static var black: NSColor { GlassPane.solid ? cardBlack : NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1) }
    static func white(_ a: CGFloat) -> NSColor { NSColor.white.withAlphaComponent(ink(a)) }
    static func solid(_ a: CGFloat) -> NSColor { grey(a) }
    static func digits(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont { digitFont(size, weight) }
    static func width(_ s: String, _ f: NSFont) -> CGFloat { textWidth(s, f) }
    static func still(_ f: () -> Void) { quietly(f) }
    static func soften(_ v: NSView) { fade(v) }
    static func words(_ l: NSTextField, _ s: String, _ animated: Bool = true) { say(l, s, animated) }
    static func springy(_ key: String, _ from: Any?, _ to: Any?, _ secs: Double = 0.45) -> CASpringAnimation { spring(key, from, to, secs) }
    static func symbol(_ image: NSImage, _ color: NSColor, in b: NSRect) { drawSymbol(image, color, in: b) }
    /// Whether anything may move (the person has not asked for less motion).
    static var moves: Bool { Motion.on }
}

// MARK: - what each kind draws

/// The middle of a card. `fit` places its parts for a width and says how tall it is then.
class WidgetBody: NSView {
    override var isFlipped: Bool { true }
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
    required init?(coder: NSCoder) { fatalError("not used") }
    func set(_ k: Widget.Kind, animated: Bool) {}
    /// How wide the card would like to be.
    var wish: CGFloat { 300 }
    func fit(_ w: CGFloat) -> CGFloat { 0 }
    /// Small words at the right end of the title.
    var corner: String { "" }
    /// Told when the card comes on show, and when it is folded away, closed or replaced. It works only in between.
    func live(_ on: Bool) {}
    /// To be called when its height, its wish or its corner has changed: the card is measured again.
    var onChange: () -> Void = {}
    /// The wheel was turned over the card.
    func wheel(_ e: NSEvent) {}
    fileprivate func add(_ v: NSView...) { v.forEach(addSubview) }
    fileprivate func appear(_ v: NSView, _ animated: Bool) {
        guard animated, Motion.on else { return }
        v.wantsLayer = true
        let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.duration = 0.28
        v.layer?.add(a, forKey: "appear")
    }
}

private final class TextBody: WidgetBody {
    let box = TextBox()
    /// Tells the person that there is more to scroll to.
    private lazy var ends = EdgeFade(box)
    private var said = ""
    override init(frame: NSRect) {
        super.init(frame: frame)
        box.text.isSelectable = false
        add(box)
        box.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: box.contentView)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// **bold**, `code`, lists and line breaks.
    static func rich(_ s: String, _ size: CGFloat = 13) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let plain = islandFont(size), bold = islandFont(size, .semibold), mono = NSFont.monospacedSystemFont(ofSize: size - 1, weight: .regular)
        var gap = false
        let lines = s.components(separatedBy: "\n")
        for (i, raw) in lines.enumerated() {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { gap = true; continue }
            let para = NSMutableParagraphStyle()
            para.lineSpacing = 2.5
            para.paragraphSpacingBefore = out.length == 0 ? 0 : gap ? 9 : 3
            gap = false
            var mark = "", heading = false
            if let m = ["- ", "* ", "• ", "– "].first(where: line.hasPrefix) { mark = "•"; line.removeFirst(m.count) }
            else if let r = line.range(of: #"^\d{1,2}[.)] "#, options: .regularExpression) { mark = line[r].trimmingCharacters(in: .whitespaces); line.removeSubrange(r) }
            else if let r = line.range(of: #"^#{1,4} "#, options: .regularExpression) { line.removeSubrange(r); heading = true }
            if !mark.isEmpty {
                let indent: CGFloat = mark == "•" ? 13 : 20
                para.headIndent = indent; para.tabStops = [NSTextTab(textAlignment: .left, location: indent)]
                out.append(NSAttributedString(string: mark + "\t", attributes: [.font: plain, .foregroundColor: white(0.5), .paragraphStyle: para]))
            }
            let bolds = line.components(separatedBy: "**"), paired = bolds.count % 2 == 1
            for (k, part) in (paired ? bolds : [line]).enumerated() {
                let codes = part.components(separatedBy: "`"), coded = codes.count % 2 == 1
                for (c, bit) in (coded ? codes : [part]).enumerated() where !bit.isEmpty {
                    let strong = heading || k % 2 == 1
                    out.append(NSAttributedString(string: bit, attributes: [.font: c % 2 == 1 ? mono : strong ? bold : plain,
                                                                            .foregroundColor: white(strong ? 1 : 0.82), .paragraphStyle: para]))
                }
            }
            if i < lines.count - 1 { out.append(NSAttributedString(string: "\n", attributes: [.font: plain, .paragraphStyle: para])) }
        }
        while out.string.hasSuffix("\n") { out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1)) }
        return out
    }
    override func set(_ k: Widget.Kind, animated: Bool) {
        guard case .text(let t) = k, t != said else { return }
        // Words that are added to the end just appear there; others change softly.
        if animated, !t.hasPrefix(said) { fade(box) }
        said = t
        box.text.textStorage?.setAttributedString(TextBody.rich(t))
    }
    override func fit(_ w: CGFloat) -> CGFloat {
        let need = box.height(at: w + 4), h = min(need, 300)
        box.frame = NSRect(x: -2, y: -2, width: w + 4, height: h)
        box.verticalScrollElasticity = need > h ? .automatic : .none
        scrolled()
        return h - 4
    }
    @objc private func scrolled() {
        let v = box.documentVisibleRect
        ends.set(v.minY > 6 ? 18 : 0, v.maxY < box.text.frame.maxY - 6 ? 30 : 0)
    }
}

private final class StepsBody: WidgetBody {
    /// The mark in front of a step: a ring, an arc that goes round, a tick or a cross. The last two draw themselves.
    final class Mark: NSView {
        private let ring = CAShapeLayer(), arc = CAShapeLayer(), sign = CAShapeLayer()
        private(set) var state: Widget.State?
        override var isFlipped: Bool { true }
        override init(frame: NSRect) {
            super.init(frame: frame)
            layer = CALayer(); wantsLayer = true
            let box = CGRect(x: 0, y: 0, width: 16, height: 16)
            ring.path = CGPath(ellipseIn: box.insetBy(dx: 2, dy: 2), transform: nil)
            let p = CGMutablePath(); p.addArc(center: pt(8, 8), radius: 6, startAngle: -.pi / 2, endAngle: .pi * 0.5, clockwise: false)
            arc.path = p
            for l in [ring, arc, sign] { l.frame = box; l.fillColor = nil; l.lineCap = .round; l.lineJoin = .round; layer?.addSublayer(l) }
            ring.lineWidth = 1.5; arc.lineWidth = 2; sign.lineWidth = 2
            arc.strokeColor = petAccent.cgColor
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func viewDidMoveToWindow() { if state == .running { turn() } }
        private func turn() {
            guard Motion.on else { return }
            let a = CABasicAnimation(keyPath: "transform.rotation.z")
            a.fromValue = 0; a.toValue = CGFloat.pi * 2; a.duration = 1; a.repeatCount = .infinity
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            arc.add(a, forKey: "turn")
        }
        func set(_ s: Widget.State, _ animated: Bool) {
            guard s != state else { return }
            state = s
            quietly {
                ring.strokeColor = white(s == .running ? 0.14 : 0.26).cgColor
                ring.isHidden = s == .done || s == .failed
                arc.isHidden = s != .running
                sign.isHidden = !(s == .done || s == .failed)
                let p = CGMutablePath()
                if s == .failed { p.move(to: pt(4.5, 4.5)); p.addLine(to: pt(11.5, 11.5)); p.move(to: pt(11.5, 4.5)); p.addLine(to: pt(4.5, 11.5)) }
                else { p.move(to: pt(3.2, 8.6)); p.addLine(to: pt(6.6, 12)); p.addLine(to: pt(13, 4.6)) }
                sign.path = p
                sign.strokeColor = (s == .failed ? failRed : doneGreen).cgColor
            }
            arc.removeAllAnimations()
            if s == .running { turn() }
            if animated, Motion.on, !sign.isHidden {
                let a = CABasicAnimation(keyPath: "strokeEnd"); a.fromValue = 0; a.duration = 0.32
                a.timingFunction = CAMediaTimingFunction(name: .easeOut)
                sign.add(a, forKey: "draw")
            }
        }
    }
    private var rows: [(mark: Mark, label: NSTextField)] = []
    private var steps: [Widget.Step] = []
    override var corner: String { steps.count > 2 ? "\(steps.filter { $0.state == .done }.count) of \(steps.count)" : "" }

    override func set(_ k: Widget.Kind, animated: Bool) {
        guard case .steps(let s) = k else { return }
        while rows.count > s.count { let r = rows.removeLast(); r.mark.removeFromSuperview(); r.label.removeFromSuperview() }
        for (i, step) in s.enumerated() {
            let new = i >= rows.count
            if new {
                let r = (mark: Mark(frame: NSRect(x: 0, y: 0, width: 16, height: 16)), label: islandLabel(13, .regular, 1, lines: 3))
                rows.append(r); add(r.mark, r.label)
                appear(r.mark, animated); appear(r.label, animated)
            }
            let r = rows[i], was = new ? nil : steps[i].state
            r.mark.set(step.state, animated)
            say(r.label, step.label, animated && !new)
            if was != step.state {
                if !new, animated { fade(r.label) }
                r.label.font = islandFont(13, step.state == .running ? .semibold : .regular)
                r.label.textColor = white([.waiting: 0.55, .running: 1, .done: 0.72, .failed: 1][step.state] ?? 1)
            }
        }
        steps = s
    }
    override func fit(_ w: CGFloat) -> CGFloat {
        var y: CGFloat = 0
        for r in rows {
            let h = fitHeight(r.label, w - 26)
            r.mark.frame = NSRect(x: 0, y: y, width: 16, height: 16)
            r.label.frame = NSRect(x: 24, y: y - 0.5, width: w - 24, height: h)
            y += max(h, 16) + 8
        }
        return max(y - 8, 0)
    }
}

/// A capsule that fills from the left, or a light that goes to and fro while nobody knows how far it is.
final class BarView: NSView {
    private let track = CALayer(), fill = CALayer()
    private var value: Double?, known = false
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = CALayer(); wantsLayer = true
        layer?.masksToBounds = true
        track.backgroundColor = white(0.13).cgColor; fill.backgroundColor = petAccent.cgColor
        layer?.addSublayer(track); layer?.addSublayer(fill)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func viewDidMoveToWindow() { if window != nil { place(false) } }
    func set(_ v: Double?, _ animated: Bool) {
        guard v != value || !known else { return }
        value = v; known = true
        place(animated)
    }
    override func layout() { super.layout(); if track.frame != bounds { place(false) } }
    private func place(_ animated: Bool) {
        let w = bounds.width, h = bounds.height
        guard w > 0 else { return }
        let from = fill.presentation()?.frame ?? fill.frame
        quietly {
            layer?.cornerRadius = h / 2
            track.frame = bounds; fill.cornerRadius = h / 2; fill.anchorPoint = .zero
            fill.opacity = value == nil && !Motion.on ? 0.45 : 1
            fill.bounds = CGRect(x: 0, y: 0, width: value.map { $0 <= 0 ? 0 : max(h, w * $0) } ?? (Motion.on ? w * 0.32 : w), height: h)
            fill.position = .zero
        }
        if value == nil {
            guard Motion.on else { return }
            let a = CABasicAnimation(keyPath: "position.x")
            a.fromValue = -w * 0.1; a.toValue = w * 0.78; a.duration = 1.05; a.autoreverses = true; a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            fill.add(a, forKey: "glide")
        } else {
            fill.removeAnimation(forKey: "glide")
            if animated, Motion.on { fill.add(spring("bounds.size.width", from.width, fill.bounds.width, 0.55), forKey: "grow") }
        }
    }
}

private final class ProgressBody: WidgetBody {
    private let number = CountLabel.make(), detail = islandLabel(12.5, .regular, 0.66, lines: 2), bar = BarView()
    override init(frame: NSRect) {
        super.init(frame: frame)
        number.style = { s in
            let a = NSMutableAttributedString(string: s, attributes: [.font: digitFont(30, .semibold), .foregroundColor: white(1), .kern: -0.4])
            if s.hasSuffix("%") { a.addAttributes([.font: digitFont(17, .semibold), .foregroundColor: white(0.55), .kern: 0], range: NSRange(location: a.length - 1, length: 1)) }
            return a
        }
        add(number, detail, bar)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func set(_ k: Widget.Kind, animated: Bool) {
        guard case .progress(let v, let d) = k else { return }
        number.set(v.map { "\(Widget.percent($0))%" } ?? "", animated: animated, fromZero: true)
        say(detail, d ?? "", animated)
        bar.set(v, animated)
    }
    override func fit(_ w: CGFloat) -> CGFloat {
        let nw = number.width, dw = textWidth(detail.stringValue, detail.font!), has = !detail.stringValue.isEmpty
        number.isHidden = nw == 0; detail.isHidden = !has
        var y: CGFloat = 0
        let beside = has && nw > 0 && dw <= w - nw - 14
        detail.alignment = beside ? .right : .left
        if nw > 0 {
            number.frame = NSRect(x: -2, y: -4, width: max(nw + 6, 90), height: 37); y = 35
            if beside { detail.frame = NSRect(x: w - dw, y: 13, width: dw + 2, height: 17) }
        } else if has {
            let h = fitHeight(detail, w); detail.frame = NSRect(x: -2, y: 0, width: w + 4, height: h); y = h + 9
        }
        bar.frame = NSRect(x: 0, y: y + (nw > 0 ? 4 : 2), width: w, height: 6)
        y = bar.frame.maxY
        if has, nw > 0, !beside { let h = fitHeight(detail, w); detail.frame = NSRect(x: -2, y: y + 8, width: w + 4, height: h); y += 8 + h }
        return y
    }
}

/// A small line chart: the shape of the last few values, with a dot on the newest one.
final class SparkView: NSView {
    private let line = CAShapeLayer(), dot = CAShapeLayer(), glow = CAGradientLayer(), under = CAShapeLayer()
    private let large: Bool
    private var values: [Double] = [], drawn = CGSize.zero
    override var isFlipped: Bool { true }
    init(large: Bool) {
        self.large = large
        super.init(frame: .zero)
        layer = CALayer(); wantsLayer = true
        line.fillColor = nil; line.lineCap = .round; line.lineJoin = .round
        line.lineWidth = large ? 2 : 1.5
        line.strokeColor = (large ? petAccent : white(0.5)).cgColor
        dot.fillColor = (large ? petAccent : white(0.95)).cgColor
        glow.colors = [petAccent.withAlphaComponent(0.30).cgColor, petAccent.withAlphaComponent(0).cgColor]
        glow.startPoint = CGPoint(x: 0.5, y: 0); glow.endPoint = CGPoint(x: 0.5, y: 1)
        glow.mask = under; glow.isHidden = !large
        for l in [glow, line, dot] { layer?.addSublayer(l) }
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    func set(_ all: [Double], _ animated: Bool) { let v = all.filter(\.isFinite); if v != values { let first = values.isEmpty; let same = v.count == values.count; values = v; draw(animated, first, same) } }
    override func layout() { super.layout(); if bounds.size != drawn { draw(false, false, false) } }

    private func draw(_ animated: Bool, _ first: Bool, _ same: Bool) {
        drawn = bounds.size
        guard bounds.width > 8, values.count > 1, let lo = values.min(), let hi = values.max() else { return }
        let r = large ? CGFloat(3) : 2, area = bounds.insetBy(dx: r + 0.5, dy: r + 0.5)
        let points = values.enumerated().map { i, v in
            pt(area.minX + area.width * CGFloat(i) / CGFloat(values.count - 1), hi > lo ? area.maxY - area.height * CGFloat((v - lo) / (hi - lo)) : area.midY)
        }
        let p = CGMutablePath(); p.addLines(between: points)
        let f = CGMutablePath(); f.addLines(between: points); f.addLine(to: pt(area.maxX, bounds.maxY)); f.addLine(to: pt(area.minX, bounds.maxY)); f.closeSubpath()
        let d = ellipse(points[points.count - 1], r, r)
        if animated, Motion.on {
            if same { for (l, new) in [(line, p as CGPath), (under, f), (dot, d)] { l.add(spring("path", l.path, new), forKey: "path") } }
            else if first {
                let a = CABasicAnimation(keyPath: "strokeEnd"); a.fromValue = 0; a.duration = 0.6; a.timingFunction = CAMediaTimingFunction(name: .easeOut)
                line.add(a, forKey: "draw")
                let b = CABasicAnimation(keyPath: "opacity"); b.fromValue = 0; b.duration = 0.3; b.beginTime = CACurrentMediaTime() + 0.45; b.fillMode = .backwards
                dot.add(b, forKey: "show"); glow.add(b, forKey: "show")
            } else { fade(self) }
        }
        quietly { glow.frame = bounds; under.frame = bounds; line.path = p; under.path = f; dot.path = d }
    }
}

private final class FactsBody: WidgetBody {
    private final class Row {
        let label = islandLabel(12.5, .regular, 0.66, lines: 2), value = CountLabel.make(), change = NSTextField(labelWithString: ""), rule = NSView()
        var spark: SparkView?
        var fact: Widget.Fact?
        var views: [NSView] { [label, value, change, rule] + (spark.map { [$0] } ?? []) }
    }
    private var rows: [Row] = [], alone = false
    private var facts: [Widget.Fact] { rows.compactMap(\.fact) }

    private static func big(_ s: String) -> NSAttributedString { NSAttributedString(string: s, attributes: [.font: digitFont(30, .semibold), .foregroundColor: white(1), .kern: -0.4]) }
    private static func words(_ f: Widget.Fact, _ size: CGFloat) -> NSAttributedString {
        guard let c = f.change else { return NSAttributedString() }
        let ink = f.good.map { $0 ? doneGreen : failRed } ?? white(0.66)
        let out = NSMutableAttributedString()
        if f.direction != .flat {
            out.append(NSAttributedString(string: f.direction == .up ? "↗\u{FE0E}\u{2009}" : "↘\u{FE0E}\u{2009}", attributes: [.font: digitFont(size, .semibold), .foregroundColor: ink]))
        }
        out.append(NSAttributedString(string: c, attributes: [.font: digitFont(size, .medium), .foregroundColor: ink]))
        return out
    }
    override func set(_ k: Widget.Kind, animated: Bool) {
        guard case .facts(let f) = k else { return }
        // One fact stands there large, if it can be read in full that way.
        let one = f.count == 1 && FactsBody.big(f[0].value).size().width + (f[0].change == nil ? 0 : FactsBody.words(f[0], 13).size().width + 13) < 318
        if alone != one || rows.isEmpty { rows.forEach { $0.views.forEach { $0.removeFromSuperview() } }; rows = []; alone = one }
        while rows.count > f.count { rows.removeLast().views.forEach { $0.removeFromSuperview() } }
        for (i, fact) in f.enumerated() {
            let new = i >= rows.count
            if new {
                let r = Row()
                r.rule.wantsLayer = true; r.rule.layer?.backgroundColor = white(0.08).cgColor; r.rule.isHidden = i == 0
                r.value.style = alone ? FactsBody.big : { NSAttributedString(string: $0, attributes: [.font: digitFont(13.5, .semibold), .foregroundColor: white(1)]) }
                rows.append(r); r.views.forEach { add($0); appear($0, animated) }
            }
            let r = rows[i], was = r.fact
            guard was != fact else { continue }
            say(r.label, fact.label, animated && !new)
            r.value.set(fact.value, animated: animated, fromZero: alone)
            if was?.change != fact.change || was?.direction != fact.direction || was?.good != fact.good {
                if animated, !new { fade(r.change) }
                r.change.attributedStringValue = FactsBody.words(fact, alone ? 13 : 11.5)
            }
            if fact.spark.isEmpty { r.spark?.removeFromSuperview(); r.spark = nil }
            else {
                if r.spark == nil { let s = SparkView(large: alone); r.spark = s; add(s) }
                r.spark?.set(fact.spark, animated)
            }
            r.fact = fact
        }
    }

    private func changeWidth(_ r: Row) -> CGFloat { r.fact?.change == nil ? 0 : ceil(r.change.attributedStringValue.size().width) + 5 }
    private var changeColumn: CGFloat { rows.map(changeWidth).max() ?? 0 }
    private let sparkWidth: CGFloat = 54
    /// The small charts stand in one column, so the widest value beside one decides for all.
    private var sparkColumn: CGFloat { rows.filter { $0.spark != nil && $0.value.width < 130 }.map(\.value.width).max() ?? 0 }
    /// The width a row needs to stand on one line.
    private func natural(_ r: Row) -> CGFloat {
        textWidth(r.label.stringValue, r.label.font!) + 14 + (r.spark != nil ? sparkWidth + 12 : 0) + (r.spark != nil ? max(sparkColumn, r.value.width) : r.value.width) + (changeColumn > 0 ? changeColumn + 8 : 0)
    }
    override var wish: CGFloat {
        if alone { return rows[0].value.width + changeWidth(rows[0]) + 10 > 268 ? 360 : 300 }
        return (rows.map(natural).max() ?? 0) > 300 - pad * 2 ? 360 : 300
    }
    override func fit(_ w: CGFloat) -> CGFloat {
        guard let first = rows.first else { return 0 }
        if alone {
            let cw = changeWidth(first), vw = min(first.value.width + 6, w - (cw > 0 ? cw + 8 : 0))
            first.value.frame = NSRect(x: -2, y: -4, width: vw, height: 37)
            first.change.frame = NSRect(x: vw + 2, y: 13, width: cw, height: 17)
            let h = fitHeight(first.label, w)
            first.label.frame = NSRect(x: -2, y: 34, width: w + 4, height: h)
            var y = 34 + h
            if let s = first.spark { s.frame = NSRect(x: 0, y: y + 10, width: w, height: 48); y += 58 }
            return y
        }
        let cc = changeColumn, right = w - (cc > 0 ? cc + 8 : 0)
        var y: CGFloat = 0
        for (i, r) in rows.enumerated() {
            if i > 0 { r.rule.frame = NSRect(x: 0, y: y + 7, width: w, height: 1); y += 15 }
            let vw = r.value.width, cw = changeWidth(r)
            if natural(r) <= w {
                r.label.frame = NSRect(x: -2, y: y + 0.5, width: w - 14 - vw, height: 17)
                r.value.maximumNumberOfLines = 1; r.value.alignment = .right
                r.value.frame = NSRect(x: right - vw + 3, y: y - 0.5, width: vw, height: 18)
                r.change.frame = NSRect(x: w - cw + 3, y: y + 1.5, width: cw, height: 16)
                r.spark?.frame = NSRect(x: right - max(sparkColumn, vw) - 10 - sparkWidth, y: y, width: sparkWidth, height: 17)
                y += 17
            } else {
                // Too long for one line: the value gets lines of its own under its label.
                let top = w - (cw > 0 ? cw + 8 : 0) - (r.spark != nil ? sparkWidth + 10 : 0)
                let lh = fitHeight(r.label, top)
                r.label.frame = NSRect(x: -2, y: y, width: top, height: lh)
                r.change.frame = NSRect(x: w - cw + 3, y: y, width: cw, height: 16)
                r.spark?.frame = NSRect(x: w - (cw > 0 ? cw + 8 : 0) - sparkWidth, y: y, width: sparkWidth, height: 17)
                r.value.maximumNumberOfLines = 4; r.value.alignment = .left
                r.value.lineBreakMode = .byWordWrapping; r.value.cell?.wraps = true; r.value.cell?.truncatesLastVisibleLine = true
                let vh = min(ceil(r.value.style(r.value.goal).boundingRect(with: NSSize(width: w - 1, height: 900), options: [.usesLineFragmentOrigin]).height), 70)
                r.value.frame = NSRect(x: -2, y: y + lh + 2, width: w + 4, height: vh)
                y += lh + 2 + vh
            }
        }
        return y
    }
}

private final class ChoicesBody: WidgetBody {
    private let question = islandLabel(13, .regular, 0.9, lines: 8)
    private(set) var buttons: [IslandButton] = []
    private var answers: [String] = []
    var chosen: String? { didSet { mark() } }
    var onAnswer: (String) -> Void = { _ in }
    override init(frame: NSRect) { super.init(frame: frame); add(question) }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func set(_ k: Widget.Kind, animated: Bool) {
        guard case .choices(let q, let a) = k else { return }
        if chosen != nil { chosen = nil }           // shown again is asked again, also with the same words
        say(question, q, animated)
        guard a != answers else { return }
        answers = a
        buttons.forEach { $0.removeFromSuperview() }
        buttons = a.enumerated().map { i, s in
            let b = IslandButton(s, look: i == 0 ? .accent : .pill) { [weak self] in self?.onAnswer(s) }
            b.personOnly = true
            add(b); appear(b, animated)
            return b
        }
    }
    private func mark() {
        for (i, b) in buttons.enumerated() where i < answers.count {
            let mine = answers[i] == chosen
            b.symbol = mine ? "checkmark" : nil
            b.look = chosen == nil ? (i == 0 ? .accent : .pill) : mine ? .accent : .pill
            b.alphaValue = chosen == nil || mine ? 1 : 0.35
        }
    }
    override func fit(_ w: CGFloat) -> CGFloat {
        let h = fitHeight(question, w)
        question.frame = NSRect(x: -2, y: 0, width: w + 4, height: h)
        var y = h + 13
        let n = CGFloat(buttons.count), each = floor((w - 8 * (n - 1)) / n)
        // Side by side when every answer fits with room for its tick; otherwise one under the other.
        if (buttons.map(\.width).max() ?? 0) <= each - (n == 2 ? 14 : 2) {
            for (i, b) in buttons.enumerated() { b.frame = NSRect(x: CGFloat(i) * (each + 8), y: y, width: i == buttons.count - 1 ? w - CGFloat(i) * (each + 8) : each, height: 30) }
            return y + 30
        }
        for (i, b) in buttons.enumerated() {
            var t = answers[i]
            let font = islandFont(12, .medium)
            while t.count > 4, textWidth(t, font) > w - 40 { t = String(t.dropLast(t.hasSuffix("…") ? 2 : 1)) + "…" }
            b.title = t; b.setAccessibilityLabel(answers[i])
            b.frame = NSRect(x: 0, y: y, width: w, height: 30); y += 37
        }
        return y - 7
    }
}

private final class ImageBody: WidgetBody {
    private let frameView = NSView(), caption = islandLabel(12, .regular, 0.7, lines: 4)
    private var size = CGSize(width: 1, height: 1)
    override init(frame: NSRect) {
        super.init(frame: frame)
        frameView.layer = CALayer(); frameView.wantsLayer = true
        if let l = frameView.layer {
            l.cornerRadius = 10; l.cornerCurve = .continuous; l.masksToBounds = true
            l.backgroundColor = white(0.06).cgColor; l.borderColor = white(0.12).cgColor; l.borderWidth = 1
            l.contentsGravity = .resizeAspect; l.minificationFilter = .trilinear
        }
        add(frameView, caption)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    func set(_ img: CGImage?, animated: Bool) {
        if animated { fade(frameView, 0.25) }
        size = img.map { CGSize(width: $0.width, height: $0.height) } ?? CGSize(width: 16, height: 9)
        quietly { frameView.layer?.contents = img }
    }
    override func set(_ k: Widget.Kind, animated: Bool) { if case .image(_, let c) = k { say(caption, c ?? "", animated) } }
    override var wish: CGFloat { size.width > size.height ? 360 : 300 }
    override func fit(_ w: CGFloat) -> CGFloat {
        // The picture reaches further out than the words, so that its corners follow the card's. An upright one keeps its
        // shape and stands in the middle, and so does a small one: enlarged it would only be blurred.
        let full = min(w + 12, max(size.width, 48)), h = min(max((full * size.height / size.width).rounded(), 48), 280)
        let fw = min(full, max((h * size.width / size.height).rounded(), 48))
        frameView.frame = NSRect(x: ((w - fw) / 2).rounded(), y: 0, width: fw, height: h)
        let c = fitHeight(caption, w)
        caption.frame = NSRect(x: -2, y: h + 10, width: w + 4, height: c)
        return h + (c > 0 ? 10 + c : 0)
    }
}

private final class TimerBody: WidgetBody {
    private let time = CountLabel.make(), note = islandLabel(12, .regular, 0.62, lines: 2)
    private let ring = CAShapeLayer(), track = CAShapeLayer(), host = HostView(frame: NSRect(x: 0, y: 0, width: 48, height: 48)), bell = Glyph()
    private var until = Date(), from = Date(), words: String?, ticker: Timer?, empty = 0.0
    private(set) var over = false
    var onEnd: () -> Void = {}
    override init(frame: NSRect) {
        super.init(frame: frame)
        time.style = { s in
            NSAttributedString(string: s, attributes: [.font: digitFont(s.first?.isNumber == true ? 38 : 26, .semibold), .foregroundColor: white(1), .kern: -0.4])
        }
        let p = CGMutablePath(); p.addArc(center: pt(24, 24), radius: 20, startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: false)
        for l in [track, ring] { l.path = p; l.fillColor = nil; l.lineWidth = 5; l.lineCap = .round; l.frame = host.bounds; host.layer?.addSublayer(l) }
        track.strokeColor = white(0.13).cgColor; ring.strokeColor = petAccent.cgColor
        add(time, note, host, bell)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    deinit { ticker?.invalidate() }

    override func set(_ k: Widget.Kind, animated: Bool) {
        guard case .timer(let u, let f, let n) = k else { return }
        words = n
        if abs(u.timeIntervalSince(until)) > 0.5 || ticker == nil { until = u; from = f; over = false; start() }
        show(animated)
    }
    private var left: Double { until.timeIntervalSinceNow }
    static func text(_ secs: Int) -> String {
        secs >= 86_400 ? "\(secs / 86_400) d \(secs % 86_400 / 3600) h" : secs >= 3600 ? String(format: "%d:%02d:%02d", secs / 3600, secs % 3600 / 60, secs % 60) : String(format: "%d:%02d", secs / 60, secs % 60)
    }
    private func start() {
        ticker?.invalidate()
        let r = left
        guard r > 0 else { end(); return }
        // On the beat: the number changes when a whole second is over.
        let t = Timer(fire: Date().addingTimeInterval(r - floor(r) + 0.005), interval: 1, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.02
        RunLoop.main.add(t, forMode: .common)
        ticker = t
        sweep()
    }
    override func viewDidMoveToWindow() { if window != nil, !over { sweep() } }
    /// The ring empties in the render server: Claude9 does nothing for it.
    private func sweep() {
        let r = max(left, 0), total = max(until.timeIntervalSince(from), 1), gone = min(max(1 - r / total, 0), 1)
        quietly { ring.strokeStart = gone }
        ring.removeAllAnimations()
        empty = CACurrentMediaTime() + r
        guard Motion.on, r > 0 else { return }
        let a = CABasicAnimation(keyPath: "strokeStart"); a.fromValue = gone; a.toValue = 1; a.duration = r
        a.fillMode = .forwards; a.isRemovedOnCompletion = false
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 30, preferred: 20)
        ring.add(a, forKey: "sweep")
    }
    /// (The ring's clock stands still while the Mac sleeps: it is set right after that.)
    private func tick() {
        if left <= 0.02 { end() } else { if !Motion.on || abs(CACurrentMediaTime() + left - empty) > 1 { sweep() }; show(false) }
    }
    private func end() {
        ticker?.invalidate()
        guard !over else { return }
        over = true
        quietly { ring.strokeStart = 0 }
        ring.removeAllAnimations()
        if Motion.on {
            let a = CABasicAnimation(keyPath: "strokeEnd"); a.fromValue = 0; a.duration = 0.5; a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ring.add(a, forKey: "full")
        }
        show(true)
        onEnd()
    }
    private func show(_ animated: Bool) {
        let s = over ? "Time’s up" : TimerBody.text(Int(ceil(left - 0.02)))
        time.set(s, animated: over && animated)
        bell.set(over ? "bell.fill" : nil, 15, .semibold, petAccent)
        let at = (over ? "since " : "until ") + Widget.moment(until)
        say(note, words ?? at, animated)
    }
    override func fit(_ w: CGFloat) -> CGFloat {
        let tw = w - 62
        time.frame = NSRect(x: -2, y: over ? 0 : -5, width: tw, height: over ? 34 : 46)
        let h = fitHeight(note, tw)
        note.frame = NSRect(x: -2, y: over ? 34 : 38, width: tw, height: h)
        let all = max(note.frame.maxY, 52)
        host.frame = NSRect(x: w - 48, y: ((all - 48) / 2).rounded(), width: 48, height: 48)
        bell.frame = host.frame
        return all
    }
}

// MARK: - the card

/// One card: title, middle, footer, and the three small buttons that show while the pointer is on it. It is the whole
/// content of its window.
final class WidgetCard: NSView {
    private(set) var widget: Widget
    private let title = islandLabel(13.5, .semibold, 1, lines: 2), corner = CountLabel.make(), icon = Glyph(), footer = islandLabel(11, .regular, 0.52, lines: 2)
    private var content = WidgetBody()
    private let tools = Tools()
    private let closeKey = CardKey("xmark", "Close"), pinKey = CardKey("pin", "Pin"), copyKey = CardKey("doc.on.doc", "Copy")
    private(set) var hovering = false
    var pinned = false { didSet { pinKey.symbol = pinned ? "pin.fill" : "pin"; pinKey.name = pinned ? "Unpin" : "Pin"; pinKey.toolTip = pinKey.name; showTools() } }
    /// Until then no button on this card takes a click: it may have been meant for what was there before.
    private var armedAt: UInt64 = 0
    var onClose: () -> Void = {}, onPin: () -> Void = {}, onAnswer: (String) -> Void = { _ in }, onTimeUp: () -> Void = {}
    var onHover: (Bool) -> Void = { _ in }
    var onDrag: (_ done: Bool) -> Void = { _ in }               // the pointer has moved, or (done) let go

    private final class Tools: NSView { override var isFlipped: Bool { true } }
    /// A long title fades out before the buttons.
    private lazy var titleEnd = EdgeFade(title)

    init(_ w: Widget, picture: CGImage? = nil) {
        widget = w
        super.init(frame: .zero)
        wantsLayer = true
        if let l = layer {
            l.cornerRadius = WidgetCard.round; l.cornerCurve = .continuous; l.masksToBounds = true
        }
        corner.style = { NSAttributedString(string: $0, attributes: [.font: digitFont(11.5, .medium), .foregroundColor: white(0.55)]) }
        corner.alignment = .right
        closeKey.action = { [weak self] in self?.onClose() }
        pinKey.action = { [weak self] in self?.onPin() }
        copyKey.action = { [weak self] in self?.copy() }
        for b in [copyKey, pinKey, closeKey] { tools.addSubview(b) }
        tools.wantsLayer = true; tools.isHidden = true
        for v in [title, corner, icon, footer, content, tools] as [NSView] { addSubview(v) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        apply(w, picture: picture, animated: false, first: true)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    static let round: CGFloat = 20

    /// The last seconds of a card: a thin line at its lower edge that runs out. nil: none to be seen.
    private let ebbing = CALayer()
    private(set) var ebb: CGFloat?
    func ebb(_ part: Double?, _ secs: Double = 0) {
        let p = part.map { CGFloat(min(max($0, 0), 1)) }
        guard p != ebb else { return }
        let came = ebb == nil
        ebb = p
        if ebbing.superlayer == nil { ebbing.backgroundColor = white(0.3).cgColor; ebbing.cornerRadius = 1; ebbing.opacity = 0; layer?.addSublayer(ebbing) }
        if let p {
            if came { quietly { ebbing.frame = ebbLine(1) } }
            CATransaction.begin(); CATransaction.setAnimationDuration(Motion.on ? secs : 0); CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
            ebbing.frame = ebbLine(p); CATransaction.commit()
        }
        CATransaction.begin(); CATransaction.setAnimationDuration(Motion.on ? 0.3 : 0); ebbing.opacity = p == nil ? 0 : 1; CATransaction.commit()
    }
    private func ebbLine(_ p: CGFloat) -> CGRect {
        let flipped = layer?.contentsAreFlipped() ?? true, w = max(0, bounds.width - 44)
        return CGRect(x: 22, y: flipped ? bounds.height - 5 : 3, width: w * p, height: 2)
    }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { widget.title }

    private static func body(for k: Widget.Kind) -> WidgetBody {
        switch k {
        case .text: return TextBody()
        case .steps: return StepsBody()
        case .progress: return ProgressBody()
        case .facts: return FactsBody()
        case .choices: return ChoicesBody()
        case .image: return ImageBody()
        case .timer: return TimerBody()
        case .custom(let m): return m.make()
        }
    }
    /// The card is on show, or it is not (folded away, closed): what draws itself works only then.
    private var isLive = false
    func live(_ on: Bool) { if on != isLive { isLive = on; content.live(on) } }
    /// The content has another height, or other words in the corner.
    var onResize: () -> Void = {}

    func apply(_ w: Widget, picture: CGImage?, animated: Bool, first: Bool = false) {
        let old = widget
        widget = w
        var other = first || old.kind.name != w.kind.name
        if !first, case .custom(let m) = w.kind, Answers.update(content, m) { other = false }       // the same kind of answer: in place
        else if case .custom = w.kind, old.kind != w.kind { other = true }
        if other {
            let gone = content, fresh = WidgetCard.body(for: w.kind)
            if isLive { gone.live(false) }
            gone.onChange = {}
            fresh.onChange = { [weak self] in
                guard let self else { return }
                self.corner.set(self.content.corner, animated: true)
                self.onResize()
            }
            (gone as? TimerBody)?.onEnd = {}             // it is still there while it fades, but rings no more
            addSubview(fresh, positioned: .below, relativeTo: tools)
            content = fresh
            if first || !animated || !Motion.on { gone.removeFromSuperview() }
            else {
                NSAnimationContext.runAnimationGroup({ $0.duration = 0.12; gone.animator().alphaValue = 0 }, completionHandler: { gone.removeFromSuperview() })
                fresh.appear(fresh, true)
            }
            (fresh as? ChoicesBody)?.onAnswer = { [weak self] a in self?.answered(a) }
            (fresh as? TimerBody)?.onEnd = { [weak self] in self?.onTimeUp() }
            if isLive { fresh.live(true) }
        }
        if case .image(let d, _) = w.kind {
            var same = false
            if !first, case .image(let was, _) = old.kind { same = was == d }
            if !same { (content as? ImageBody)?.set(picture, animated: animated && !first) }
        }
        // On its first show the content starts from nothing: bars fill, ticks draw, numbers count up.
        content.set(w.kind, animated: animated || first)
        say(title, w.title, animated)
        say(footer, w.footer ?? "", animated)
        corner.set(content.corner, animated: animated)
        if first || old.symbol != w.symbol || old.kind.name != w.kind.name {
            // The orange belongs to the one thing that matters. A card of words has nothing else that could carry it.
            var ink = grey(0.66)
            switch w.kind { case .text, .image, .custom: ink = petAccent; default: break }
            icon.set(w.symbol, 13, .semibold, ink)
        }
    }

    /// Places everything and says how large the card is then.
    func fit() -> CGSize {
        let w = content.wish, inner = w - pad * 2
        let ix: CGFloat = widget.symbol == nil ? 0 : 24, cw = corner.width
        icon.isHidden = ix == 0
        icon.frame = NSRect(x: pad - 1.5, y: 14, width: 20, height: 17)
        let tw = inner - ix - (cw > 0 ? cw + 8 : 0) - (pinned ? 22 : 0), th = min(fitHeight(title, tw + 4), 36)
        title.frame = NSRect(x: pad + ix - 2, y: 14, width: tw + 4, height: th)
        title.alignment = AnswerLook.isRight([title.stringValue]) ? .right : .left        // Arabic and Hebrew begin at the right
        footer.alignment = AnswerLook.isRight([footer.stringValue]) ? .right : .left
        var y = 14 + th + gap
        content.frame = NSRect(x: pad, y: y, width: inner, height: 10)
        let h = content.fit(inner)
        content.frame.size.height = h
        y += h
        let fh = fitHeight(footer, inner)
        footer.isHidden = fh == 0
        if fh > 0 { footer.frame = NSRect(x: pad - 2, y: y + 11, width: inner + 4, height: fh); y += 11 + fh }
        full = w
        placeTools()
        sharpen()
        // A picture without words under it is as far from the lower edge as from the sides.
        var bottom: CGFloat = fh > 0 ? 13 : pad
        if case .image(_, nil) = widget.kind, fh == 0 { bottom = 10 }
        return CGSize(width: w, height: y + bottom)
    }
    /// Drawn shapes do not learn by themselves how fine the display is; text and symbols do.
    private func sharpen() {
        guard let k = window?.backingScaleFactor, let l = layer else { return }
        func go(_ l: CALayer) {
            if l is CAShapeLayer { l.contentsScale = k }
            if let m = l.mask { m.contentsScale = k }
            l.sublayers?.forEach(go)
        }
        quietly { go(l) }
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); sharpen() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); sharpen() }

    private var gap: CGFloat {
        switch widget.kind {
        case .text: return 7
        case .steps, .image, .facts: return 11
        case .choices: return 5
        case .progress(let p, _): return p == nil ? 6 : 8
        case .timer: return 8
        case .custom: return 10
        }
    }

    var over: Bool { (content as? TimerBody)?.over ?? true }
    /// It waits for the person: an open question, or a timer that has rung.
    var calls: Bool {
        if let c = content as? ChoicesBody { return c.chosen == nil }
        return (content as? TimerBody)?.over == true
    }

    // MARK: the person's hand

    func arm(after secs: Double) { armedAt = nowNs() + UInt64(secs * 1e9) }
    private var armed: Bool { nowNs() >= armedAt }
    private var ready: Bool { armed && !Safety.shared.stopped }

    private func answered(_ a: String) {
        guard ready, let c = content as? ChoicesBody, c.chosen == nil else { return }
        c.chosen = a
        onAnswer(a)
    }
    private func copy() {
        let p = NSPasteboard.general
        p.clearContents()
        if case .image(let d, _) = widget.kind, let i = NSImage(data: d) { p.writeObjects([i]) } else { p.setString(widget.plain, forType: .string) }
        copyKey.symbol = "checkmark"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.copyKey.symbol = "doc.on.doc" }
    }

    /// Buttons get their own clicks; everything else on the card is one surface that can be dragged.
    override func hitTest(_ p: NSPoint) -> NSView? {
        guard let v = super.hitTest(p) else { return nil }
        if v is NSScroller { return v }
        if v is IslandButton || v is CardKey { return armed ? v : self }
        // A field that is being written in has views of its own inside.
        var up: NSView? = v
        while let u = up, u !== content, u !== self { if u is WidgetHand { return armed ? v : self }; up = u.superview }
        return self
    }
    private var held = false
    override func mouseDown(with e: NSEvent) { held = programBehind(e) == nil }
    override func mouseDragged(with e: NSEvent) { if held { onDrag(false) } }
    override func mouseUp(with e: NSEvent) { if held { held = false; onDrag(true) } }
    override func scrollWheel(with e: NSEvent) { if let t = content as? TextBody { t.box.scrollWheel(with: e) } else { content.wheel(e) } }
    override func mouseEntered(with e: NSEvent) { hover(true) }
    override func mouseExited(with e: NSEvent) { hover(false) }
    func hover(_ on: Bool) { guard on != hovering else { return }; hovering = on; showTools(); onHover(on) }

    /// A pinned card keeps its pin in sight, in the corner, so that it is clear why it stays. It has no Close then: the pin
    /// stands where that would be, and is let go first.
    private func showTools() {
        copyKey.isHidden = !hovering; closeKey.isHidden = !hovering || pinned
        let on = hovering || pinned, came = tools.isHidden && on
        tools.isHidden = !on
        placeTools()
        if came { content.appear(tools, true) }
    }
    private func placeTools() {
        let keys = [copyKey, pinKey, closeKey].filter { !$0.isHidden || (!hovering && !pinned) }
        let lead: CGFloat = hovering ? 22 : 4, room = CGFloat(keys.count) * 26 + lead
        tools.frame = NSRect(x: full - 8 - room, y: 8, width: room, height: 28)
        let over = title.frame.maxX - tools.frame.minX
        titleEnd.set(0, tools.isHidden || over <= 0 ? 0 : 20, sideways: true, gone: tools.isHidden ? 0 : max(0, over - 14))
        for (i, b) in keys.enumerated() { b.frame = NSRect(x: lead + CGFloat(i) * 26, y: 1, width: 26, height: 26) }
        let cw = corner.width
        corner.isHidden = cw == 0 || hovering
        corner.frame = NSRect(x: full - pad - cw + 3 - (pinned ? 24 : 0), y: 15.5, width: cw, height: 16)
    }
    private var full: CGFloat = 300
}

// MARK: - where cards stand

/// A window of one card, with its shadow, and the spring that carries it.
private final class Host {
    let card: WidgetCard
    let front = IslandPanel(size: CGSize(width: 300, height: 100)), back = IslandPanel(size: CGSize(width: 300, height: 100))
    private let pane: GlassPane, shade = GlassShade(round: WidgetCard.round, margin: Host.margin)
    var seq: Int
    var size = CGSize.zero
    var hand: CGPoint?                  // where the person put its top left corner (AppKit's coordinates)
    var side: Int?                      // on which side of `near` it stands
    var pinned = false, folded = false, shown = false
    var left: Double?                   // seconds until it fades
    var total = 0.0
    func start(_ secs: Double?) { left = secs; total = secs ?? 0; card.ebb(nil) }
    var asideUntil: UInt64 = 0
    private(set) var rect = CGRect.zero, target = CGRect.zero
    private var speed = (x: 0.0, y: 0.0, w: 0.0, h: 0.0)
    var onMove: () -> Void = {}
    var widget: Widget { card.widget }

    static let margin: CGFloat = 44
    init(_ c: WidgetCard, seq: Int) {
        card = c; self.seq = seq
        c.frame = CGRect(x: 0, y: 0, width: 300, height: 100)
        pane = GlassPane(c, round: WidgetCard.round)
        // Above every app's windows; under the Dock, the menu bar, macOS's own notices and the notch it comes out of.
        for p in [front, back] { p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1) }
        front.ignoresMouseEvents = false            // said outright, it holds for see-through places too
        front.contentView = pane
        back.contentView = shade
    }

    func put(_ r: CGRect) {
        let resized = r.size != rect.size
        rect = r
        let k = front.backingScaleFactor
        func snap(_ v: CGFloat) -> CGFloat { (v * k).rounded() / k }
        let f = CGRect(x: snap(r.minX), y: snap(r.minY), width: snap(r.width), height: snap(r.height)), m = Host.margin
        if resized {
            front.setFrame(f, display: true)
            back.setFrame(f.insetBy(dx: -m, dy: -m), display: false)
            shade.fit(f.size)
        } else {
            front.setFrameOrigin(f.origin); back.setFrameOrigin(CGPoint(x: f.minX - m, y: f.minY - m))
        }
        onMove()
    }

    /// Springs to a place from wherever it is, keeping its speed. The upper edge leads, so a card grows downwards.
    func go(to r: CGRect, animated: Bool) {
        target = r
        guard animated, Motion.on, shown else { Motion.shared.stop(self); speed = (0, 0, 0, 0); put(r); return }
        guard rect != r else { return }
        let omega = 2 * Double.pi / 0.45, damp = 0.80
        Motion.shared.run(self) { [weak self] dt in
            guard let self else { return false }
            let t = self.target
            var v = [Double(self.rect.minX), Double(self.rect.maxY), Double(self.rect.width), Double(self.rect.height)]
            var s = [self.speed.x, self.speed.y, self.speed.w, self.speed.h]
            let goal = [Double(t.minX), Double(t.maxY), Double(t.width), Double(t.height)]
            var still = true
            if dt < 1 {
                let n = 6, h = dt / Double(n)
                for i in 0..<4 {
                    // The size does not overshoot: the words would show the bottom of the card for a moment.
                    let z = i < 2 ? damp : 1
                    for _ in 0..<n { s[i] += (-omega * omega * (v[i] - goal[i]) - 2 * z * omega * s[i]) * h; v[i] += s[i] * h }
                    if abs(v[i] - goal[i]) > 0.2 || abs(s[i]) > 4 { still = false }
                }
            }
            if still { self.speed = (0, 0, 0, 0); self.put(t); return false }
            self.speed = (s[0], s[1], s[2], s[3])
            self.put(CGRect(x: v[0], y: v[1] - v[3], width: v[2], height: v[3]))
            return true
        }
    }
    func follow(_ r: CGRect) { Motion.shared.stop(self); speed = (0, 0, 0, 0); target = r; put(r) }

    private func scaled(_ s: CGFloat, _ size: CGSize) -> CATransform3D {
        let c = pt(size.width / 2, size.height / 2)
        return CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(c.x, c.y, 0), s, s, 1), -c.x, -c.y, 0)
    }
    /// The size springs in the layers. The light is the windows' own: glass in a layer that is itself see-through has nothing
    /// behind it to show.
    private func play(_ s0: CGFloat, _ s1: CGFloat, _ o0: CGFloat, _ o1: CGFloat, secs: Double, stay: Bool) {
        for l in [pane.layer, shade.layer].compactMap({ $0 }) {
            let size = l.bounds.size, from = NSValue(caTransform3D: scaled(s0, size)), to = NSValue(caTransform3D: scaled(s1, size))
            let a: CABasicAnimation = stay ? CABasicAnimation(keyPath: "transform") : spring("transform", from, to, secs)
            a.fromValue = from; a.toValue = to
            if stay { a.duration = secs; a.fillMode = .forwards; a.isRemovedOnCompletion = false; a.timingFunction = CAMediaTimingFunction(name: .easeIn) }
            l.add(a, forKey: "size")
        }
        for w in [front, back] {
            w.alphaValue = o0
            NSAnimationContext.runAnimationGroup {
                $0.duration = stay ? secs : 0.16
                $0.timingFunction = CAMediaTimingFunction(name: stay ? .easeIn : .easeOut)
                w.animator().alphaValue = o1
            }
        }
    }
    /// Comes on screen small at `from` (the middle of the notch, say) and springs to `r`.
    func enter(from: CGPoint, small: CGSize, to r: CGRect) {
        pane.layer?.removeAllAnimations(); shade.layer?.removeAllAnimations()
        shown = true
        target = r
        let fly = Motion.on
        put(fly ? CGRect(x: from.x - r.width / 2, y: from.y - r.height / 2, width: r.width, height: r.height) : r)
        if fly { play(min(small.width / r.width, small.height / r.height, 0.5), 1, 0, 1, secs: 0.45, stay: false) }
        else { front.alphaValue = 1; back.alphaValue = 1 }
        if backstage { for w in [front, back] { w.level = .normal; w.orderBack(nil) } }
        else if !Widgets.offstage {
            front.orderFrontRegardless()
            back.order(.below, relativeTo: front.windowNumber)
        }
        go(to: r, animated: fly)
    }
    func leave(_ then: @escaping () -> Void) {
        shown = false
        Motion.shared.stop(self); speed = (0, 0, 0, 0)
        front.ignoresMouseEvents = true
        guard Motion.on else { off(); then(); return }
        play(1, 0.94, 1, 0, secs: 0.18, stay: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.17) { if !self.shown { self.off() }; then() }
    }
    private func off() { front.orderOut(nil); back.orderOut(nil); card.hover(false) }
    func takesClicks() { front.ignoresMouseEvents = nowNs() < asideUntil }
}

/// Pure sums about places, in AppKit's coordinates (y up), so that they can be checked without a screen.
enum WidgetPlaces {
    static let gap: CGFloat = 10, edge: CGFloat = 12

    /// How many cards of a stack, newest first, stand in `room` points of height; the rest folds into a line of `line` points.
    static func fits(_ heights: [CGFloat], room: CGFloat, most: Int, line: CGFloat) -> Int {
        var y: CGFloat = 0, n = 0
        for (i, h) in heights.enumerated() {
            guard n < most else { break }
            let rest = heights.count > i + 1 ? (i + 1 < most && heights[(i + 1)...].reduce(0) { $0 + $1 + gap } + y + h <= room ? 0 : gap + line) : 0
            if n > 0, y + h + rest > room { break }
            y += h + gap; n += 1
        }
        return n
    }

    /// A place beside `near` (right, left, below, above) that covers neither it nor `others`. nil: there is no room on any
    /// side. `side` is tried first, so a card that grows does not jump across.
    static func beside(_ near: CGRect, _ size: CGSize, in area: CGRect, others: [CGRect], side: Int?) -> (CGRect, Int)? {
        for s in ([side].compactMap { $0 } + [0, 1, 2, 3]) {
            var r = CGRect(origin: .zero, size: size)
            switch s {
            case 0: r.origin = CGPoint(x: near.maxX + gap, y: near.maxY - size.height)
            case 1: r.origin = CGPoint(x: near.minX - gap - size.width, y: near.maxY - size.height)
            case 2: r.origin = CGPoint(x: near.midX - size.width / 2, y: near.minY - gap - size.height)
            default: r.origin = CGPoint(x: near.midX - size.width / 2, y: near.maxY + gap)
            }
            r = keep(r, in: area)
            // Slides along that side until it is clear of the other cards.
            var tries = [r]
            for o in others {
                if s < 2 { tries += [CGRect(x: r.minX, y: o.minY - gap - r.height, width: r.width, height: r.height), CGRect(x: r.minX, y: o.maxY + gap, width: r.width, height: r.height)] }
                else { tries += [CGRect(x: o.minX - gap - r.width, y: r.minY, width: r.width, height: r.height), CGRect(x: o.maxX + gap, y: r.minY, width: r.width, height: r.height)] }
            }
            let ok = tries.filter { t in
                area.contains(t) && !t.insetBy(dx: 1, dy: 1).intersects(near) && !others.contains { $0.insetBy(dx: 1, dy: 1).intersects(t) }
                    && (s < 2 ? t.maxY > near.minY - 60 && t.minY < near.maxY + 60 : t.maxX > near.minX - 60 && t.minX < near.maxX + 60)
            }
            if let best = ok.min(by: { hypot($0.minX - r.minX, $0.minY - r.minY) < hypot($1.minX - r.minX, $1.minY - r.minY) }) { return (best, s) }
        }
        return nil
    }

    /// Moved as little as needed to be inside; the upper left corner wins when it is too large.
    static func keep(_ r: CGRect, in a: CGRect) -> CGRect {
        CGRect(x: max(min(r.minX, a.maxX - r.width), a.minX), y: r.height > a.height ? a.maxY - r.height : min(max(r.minY, a.minY), a.maxY - r.height), width: r.width, height: r.height)
    }
}

/// "2 more": the older cards of the stack. A click shows them all, another one folds them again.
private final class FoldLine: NSView {
    private let words = islandLabel(11.5, .medium, 0.78), arrow = Glyph()
    private var down = false
    var onClick: () -> Void = {}
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 14; layer?.masksToBounds = true
        addSubview(words); addSubview(arrow)
        setAccessibilityElement(true); setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    func set(_ more: Int, open: Bool) -> CGSize {
        words.stringValue = !open ? "\(more) more" : more > 0 ? "Show fewer (\(more) do not fit)" : "Show fewer"
        arrow.set(open ? "chevron.up" : "chevron.down", 9, .bold, grey(0.6))
        setAccessibilityLabel(words.stringValue)
        let w = textWidth(words.stringValue, words.font!)
        words.frame = NSRect(x: 12, y: 6.5, width: w, height: 16)
        arrow.frame = NSRect(x: 12 + w + 2, y: 7, width: 14, height: 14)
        return CGSize(width: 12 + w + 2 + 14 + 10, height: 28)
    }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { super.hitTest(p) == nil ? nil : self }
    override func mouseDown(with e: NSEvent) { down = programBehind(e) == nil }
    override func mouseUp(with e: NSEvent) { if down { onClick() }; down = false }
    override func accessibilityPerformPress() -> Bool { onClick(); return true }
}

// MARK: - all cards

final class Widgets {
    static let shared = Widgets()
    /// Tests and pictures: windows are made but never put on the screen; and nothing moves, everything is simply there.
    static var offstage = false, calm = false

    /// Main thread. The person has pressed an answer; no program can.
    var onChoice: ((_ id: String, _ answer: String) -> Void)?
    /// Main thread. The person has closed a card with its x. (Not when it runs out, or has to make room.)
    var onClosed: ((_ id: String) -> Void)?

    // Known to other threads
    private static let lock = NSLock()
    private static var _frames: [CGRect] = []       // global points, origin at the top left
    private static var _numbers: Set<Int> = []
    private var waiting: [(id: String?, Widget?, CGImage?)] = [], due = false       // no id: all cards

    // Main thread only
    private var hosts: [Host] = []
    private var seq = 0
    private var open = false                        // the folded cards are shown too
    private var fold: (front: IslandPanel, back: IslandPanel, line: FoldLine, shade: GlassShade)?, foldFrame: CGRect?, foldAside: UInt64 = 0
    private var fading: Set<Int> = []               // windows of cards on their way out
    private var clock: Timer?, following = false
    private var grab: (host: Host, offset: CGPoint, start: CGPoint, moved: Bool)?
    static let most = 4
    private static let foldHeight: CGFloat = 28, limit = 24

    // MARK: any thread

    /// Shows a card, or updates the one with the same id. While Claude is stopped it shows nothing.
    func show(_ w: Widget) {
        guard uiEnabled || Widgets.offstage, !Safety.shared.stopped else { return }
        var w = w, pic: CGImage?
        // Sums that went wrong (nothing divided by nothing) must not reach the drawing.
        if case .progress(let p?, let d) = w.kind, !(0...1).contains(p) { w.kind = .progress(p.isFinite ? min(max(p, 0), 1) : nil, detail: d) }
        if let n = w.near, ![n.origin.x, n.origin.y, n.size.width, n.size.height].allSatisfy(\.isFinite) { w.near = nil }
        if case .image(let d, _) = w.kind { pic = Widget.picture(d) }       // unpacked here, not on the main thread
        queue(w.id, w, pic)
    }
    func close(_ id: String) { queue(id, nil, nil) }
    /// Closes every card but those the person has pinned.
    func closeAll() { queue(nil, nil, nil) }

    /// Many updates in a short time end in one: only the newest state of a card is drawn.
    private func queue(_ id: String?, _ w: Widget?, _ pic: CGImage?) {
        Widgets.lock.lock()
        waiting.removeAll { $0.id == id }
        waiting.append((id, w, pic))
        let first = !due; due = true
        Widgets.lock.unlock()
        if first { DispatchQueue.main.async { self.drain() } }
    }

    /// One line per card.
    /// Main thread.
    func isShown(_ id: String) -> Bool { drain(); return hosts.contains { $0.widget.id == id } }
    /// Tests: every card that is on show, with its words.
    func words() -> String { drain(); return hosts.map { "\($0.widget.id): “\($0.widget.title)” \($0.widget.plain)" }.joined(separator: "\n") }
    /// What this card asks. Main thread.
    func asks(_ id: String) -> String? { drain(); return hosts.first { $0.widget.id == id }?.widget.asks }
    /// Tests: what a card says in plain words, and its size.
    func says(_ id: String) -> String? { drain(); return hosts.first { $0.widget.id == id }.map { "\(Int($0.size.width))x\(Int($0.size.height)) \($0.widget.plain)" } }

    func list() -> String {
        if !Thread.isMainThread { return DispatchQueue.main.sync { self.list() } }
        drain()
        if hosts.isEmpty { return "No cards." }
        return hosts.sorted { $0.seq > $1.seq }.map { h in
            let w = h.widget
            var l = "\(w.id): \(w.kind.name) “\(clean(w.title, 60))”"
            switch w.kind {
            case .steps(let s): l += ", \(s.filter { $0.state == .done }.count) of \(s.count) done"
            case .progress(let p?, _): l += ", \(Widget.percent(p)) %"
            case .timer(let u, _, _): l += h.card.over ? ", time is up" : ", \(max(0, Int(ceil(u.timeIntervalSinceNow)))) s left"
            case .choices: l += h.card.calls ? ", waiting for an answer" : ", answered"
            default: break
            }
            if h.pinned { l += ", pinned by the user" }
            if h.hand != nil { l += ", moved by the user" }
            return l + (h.folded ? ", folded away" : " " + frameText(flip(h.target)))
        }.joined(separator: "\n")
    }

    static func covers(_ p: CGPoint) -> Bool { lock.lock(); defer { lock.unlock() }; return _frames.contains { $0.contains(p) } }
    /// Any thread: where its cards are.
    static var areas: [CGRect] { lock.lock(); defer { lock.unlock() }; return _frames }
    static var windowNumbers: Set<Int> { lock.lock(); defer { lock.unlock() }; return _numbers }

    /// Any thread but the main one. Before a real click or scroll by Claude at `p`: a card there turns almost invisible
    /// and lets it pass for 1.5 s. Afterwards `covers(p)` is false.
    static func makeWay(at p: CGPoint) {
        guard covers(p) else { return }
        let work = { shared.stepAside(p) }
        if Thread.isMainThread { work() } else { DispatchQueue.main.sync(execute: work) }
    }

    // MARK: main thread

    private func drain() {
        Widgets.lock.lock()
        let todo = waiting; waiting = []; due = false
        Widgets.lock.unlock()
        guard !todo.isEmpty else { return }
        follow()
        // The person may have stopped Claude since show() was called.
        let stopped = Safety.shared.stopped
        for (id, w, pic) in todo {
            if let w { if !stopped { put(w, pic) } } else { hosts.filter { h in id.map { h.widget.id == $0 || $0.hasPrefix("gallery.") && h.widget.id.hasPrefix($0 + ".") } ?? !h.pinned }.forEach(remove) }
        }
        arrange()
    }

    private func put(_ w: Widget, _ pic: CGImage?) {
        seq += 1
        if let h = hosts.first(where: { $0.widget.id == w.id }) {
            if h.widget.near != w.near { h.side = nil }
            var asks = false
            if case .choices = w.kind { asks = !h.card.calls || h.widget.kind != w.kind }
            h.card.apply(w, picture: pic, animated: true)
            h.start(w.lasts)
            h.size = h.card.fit()
            if asks { h.card.arm(after: 0.5) }
            return
        }
        let card = WidgetCard(w, picture: pic), h = Host(card, seq: seq)
        h.size = card.fit(); h.start(w.lasts)
        h.onMove = { [weak self] in self?.publish() }
        card.onResize = { [weak self, weak h] in
            guard let self, let h, self.hosts.contains(where: { $0 === h }) else { return }
            let s = h.card.fit()
            if s != h.size { h.size = s; self.arrange() }
        }
        card.onClose = { [weak self, weak h] in if let h { let id = h.widget.id; self?.remove(h); self?.arrange(); self?.onClosed?(id) } }
        card.onPin = { [weak self, weak h] in
            guard let self, let h else { return }
            h.pinned.toggle(); h.card.pinned = h.pinned
            h.size = h.card.fit()
            h.card.arm(after: 0.4)              // Close has just taken the pin's place, or the other way round
            self.arrange()
        }
        // Whoever looks at a card has not finished with it.
        card.onHover = { [weak h] on in if let h, let l = h.left { h.card.ebb(nil); if !on { h.left = max(l, min(h.total, 14)) } } }
        card.onDrag = { [weak self, weak h] done in if let h { self?.drag(h, NSEvent.mouseLocation, done) } }
        card.onAnswer = { [weak self, weak h] a in
            guard let self, let h else { return }
            // (What it prepared by itself can be forgotten again, and this line could not.)
            audit("the user answered “\(clean(a, 40))” on the card " + (h.widget.id.hasPrefix("auto") || h.widget.id == "trail" ? "about work of its own" : "“\(clean(h.widget.title, 60))”"))
            self.onChoice?(h.widget.id, a)
            // Long enough to see the tick. If Claude has given the card something new by then, it stays.
            let asked = h.widget.kind
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [weak h] in
                if let h, h.widget.kind == asked, !h.card.calls, !h.pinned { self.remove(h); self.arrange() }
            }
        }
        card.onTimeUp = { [weak self, weak h] in
            guard let self, let h else { return }
            h.size = h.card.fit()
            self.seq += 1; h.seq = self.seq             // to the top, so that it cannot be missed
            h.start(h.widget.lasts)
            self.arrange()
            self.ring()
        }
        hosts.append(h)
        while hosts.count > Widgets.limit, let old = hosts.filter({ !$0.pinned && $0 !== h }).min(by: { $0.seq < $1.seq }) { remove(old) }
        if NSWorkspace.shared.isVoiceOverEnabled, !Widgets.offstage, !ScreenLock.blocked {
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: w.plain, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
    }

    private(set) var rung = 0                       // for tests
    private func ring() {
        rung += 1
        guard !Widgets.offstage, !testMode, !Safety.shared.stopped, let s = NSSound(named: "Glass") else { return }
        s.volume = 0.35; s.play()
    }

    private func remove(_ h: Host) {
        guard let i = hosts.firstIndex(where: { $0 === h }) else { return }
        hosts.remove(at: i)
        h.card.live(false)
        hide(h)
        publish()
    }
    private func hide(_ h: Host) {
        if grab?.host === h { grab = nil }          // it went away under the person's hand
        guard h.shown else { return }
        // Until it has faded its windows are on the screen, and Claude's clicks have to know them.
        let n: Set<Int> = [h.front.windowNumber, h.back.windowNumber]
        fading.formUnion(n)
        h.leave { [weak self] in self?.fading.subtract(n); self?.publish() }
    }

    private func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - r.maxY, width: r.width, height: r.height) }
    private static func area(_ s: NSScreen) -> CGRect {
        let v = s.visibleFrame, bar = max(s.frame.maxY - v.maxY, s.safeAreaInsets.top)
        return CGRect(x: v.minX, y: v.minY, width: v.width, height: s.frame.maxY - bar - v.minY).insetBy(dx: WidgetPlaces.edge, dy: WidgetPlaces.gap)
    }
    private static func screen(for r: CGRect) -> NSScreen? {
        func part(_ s: NSScreen) -> CGFloat { let i = s.frame.intersection(r); return i.isNull ? -hypot(s.frame.midX - r.midX, s.frame.midY - r.midY) : i.width * i.height + 1 }
        return NSScreen.screens.max { part($0) < part($1) }
    }

    /// A card as the person had left it: it stays, at the place they had given it.
    func pin(_ id: String, at p: CGPoint?) {
        drain()
        guard let h = hosts.first(where: { $0.widget.id == id }) else { return }
        h.pinned = true; h.card.pinned = true; h.hand = p
        h.size = h.card.fit()
        arrange()
    }

    /// Works out every card's place from the facts and sends it there.
    private func arrange(animated: Bool = true) {
        Pinned.keep(hosts.filter(\.pinned).sorted { $0.seq < $1.seq }.compactMap { h in if case .custom(let m) = h.widget.kind { (m, h.hand) } else { nil } })
        guard let home = NotchPlace.home else { return }            // no display: when there is one again
        let area = Widgets.area(home)
        let byAge = hosts.sorted { $0.seq > $1.seq }
        // The person's own places come first.
        var hands: [ObjectIdentifier: (CGRect, NSScreen)] = [:]
        for h in hosts { if let p = h.hand {
            let r = CGRect(x: p.x, y: p.y - h.size.height, width: h.size.width, height: h.size.height)
            let s = Widgets.screen(for: r) ?? home
            hands[ObjectIdentifier(h)] = (WidgetPlaces.keep(r, in: Widgets.area(s).insetBy(dx: -8, dy: -6)), s)
        } }
        // Pinned cards and those that wait for the person are the last to be folded.
        func keeps(_ h: Host) -> Bool { h.pinned || h.card.calls }
        var beside = Array(byAge.filter { $0.hand == nil && $0.widget.near != nil }.prefix(Widgets.most))
        var goals = hands, more = 0, corner = CGPoint.zero
        // A card that finds no free place beside its thing joins the stack, and everything is worked out once more.
        again: while true {
            goals = hands
            let stack = byAge.filter { h in h.hand == nil && !beside.contains { $0 === h } }
            let free = stack.filter(keeps) + stack.filter { !keeps($0) }
            let n = WidgetPlaces.fits(free.map(\.size.height), room: area.height, most: open ? .max : Widgets.most, line: Widgets.foldHeight)
            let visible = Set(free.prefix(n).map(ObjectIdentifier.init))
            if stack.count <= Widgets.most, n == stack.count { open = false }
            var y = area.maxY
            for h in stack where visible.contains(ObjectIdentifier(h)) {
                goals[ObjectIdentifier(h)] = (CGRect(x: area.maxX - h.size.width, y: y - h.size.height, width: h.size.width, height: h.size.height), home)
                y -= h.size.height + WidgetPlaces.gap
            }
            more = stack.count - n; corner = CGPoint(x: area.maxX, y: max(y, area.minY + Widgets.foldHeight))
            var taken = goals.values.map(\.0)
            if more > 0 || open { taken.append(CGRect(x: corner.x - 200, y: corner.y - Widgets.foldHeight, width: 200, height: Widgets.foldHeight)) }
            for (i, h) in beside.enumerated() {
                guard let near = h.widget.near.map(flip), let s = Widgets.screen(for: near),
                      let (r, side) = WidgetPlaces.beside(near, h.size, in: Widgets.area(s), others: taken, side: h.side) else { beside.remove(at: i); continue again }
                h.side = side; goals[ObjectIdentifier(h)] = (r, s); taken.append(r)
            }
            break
        }
        line(more, at: more > 0 || open ? corner : nil)
        // Newest last, so that it lies on top if two ever overlap.
        for h in byAge.reversed() {
            guard let (r, s) = goals[ObjectIdentifier(h)] else {
                h.folded = true
                hide(h)
                continue
            }
            if h.shown {
                if h.target != r { h.card.arm(after: 0.35) }
                h.go(to: r, animated: animated)
            } else {
                let place = NotchPlace(s), fromFold = h.folded && foldFrame != nil
                h.takesClicks(); h.card.arm(after: 0.5)
                h.enter(from: fromFold ? CGPoint(x: r.midX, y: foldFrame!.midY) : CGPoint(x: place.mid, y: s.frame.maxY - place.height / 2),
                        small: fromFold ? CGSize(width: r.width * 0.5, height: r.height) : CGSize(width: max(place.width, 120), height: place.height), to: r)
            }
            h.folded = false
        }
        publish()
        watchTime()
    }

    /// For tests and pictures: what is on show, and where.
    var pieces: [(view: NSView, frame: CGRect, id: String)] {
        hosts.filter(\.shown).map { ($0.card, $0.rect, $0.widget.id) } + (foldFrame.flatMap { f in fold.map { [($0.line, f, "fold")] } } ?? [])
    }

    private func line(_ more: Int, at corner: CGPoint?) {
        guard let corner, nowNs() >= foldAside else { fold?.front.orderOut(nil); fold?.back.orderOut(nil); foldFrame = nil; return }
        if fold == nil {
            let l = FoldLine(), f = IslandPanel(size: CGSize(width: 90, height: 28)), b = IslandPanel(size: CGSize(width: 90, height: 28))
            for p in [f, b] { p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1) }
            l.frame = NSRect(x: 0, y: 0, width: 90, height: 28)
            f.ignoresMouseEvents = false; f.contentView = GlassPane(l, round: 14)
            let v = GlassShade(round: 14, margin: 30, strength: 0.32, blur: 10, down: 4)
            b.contentView = v
            l.onClick = { [weak self] in guard let self else { return }; self.open.toggle(); self.arrange() }
            fold = (f, b, l, v)
        }
        guard let fold else { return }
        let size = fold.line.set(more, open: open), r = CGRect(x: corner.x - size.width, y: corner.y - size.height, width: size.width, height: size.height)
        let new = foldFrame == nil
        foldFrame = r
        fold.front.setFrame(r, display: true); fold.back.setFrame(r.insetBy(dx: -30, dy: -30), display: false)
        fold.shade.fit(r.size)
        guard !Widgets.offstage else { return }
        fold.front.orderFrontRegardless(); fold.back.order(.below, relativeTo: fold.front.windowNumber)
        if new, Motion.on {
            for w in [fold.front, fold.back] { w.alphaValue = 0; NSAnimationContext.runAnimationGroup { $0.duration = 0.3; w.animator().alphaValue = 1 } }
        }
    }

    /// Tells the other threads where cards are: where each one is now, and where it is going.
    private func publish() {
        var f: [CGRect] = [], n = fading
        let now = nowNs()
        for h in hosts { h.card.live(h.shown) }
        for h in hosts where h.shown {
            n.insert(h.front.windowNumber); n.insert(h.back.windowNumber)
            if now >= h.asideUntil { f.append(flip(h.rect)); if h.target != h.rect { f.append(flip(h.target)) } }
        }
        if let r = foldFrame, let fold { f.append(flip(r)); n.insert(fold.front.windowNumber); n.insert(fold.back.windowNumber) }
        Widgets.lock.lock(); Widgets._frames = f; Widgets._numbers = n; Widgets.lock.unlock()
    }

    private func stepAside(_ p: CGPoint) {
        for h in hosts where h.shown && (flip(h.rect).contains(p) || flip(h.target).contains(p)) {
            h.asideUntil = nowNs() + 1_500_000_000
            h.takesClicks()
            for w in [h.front, h.back] { w.alphaValue = 0.12 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.55) { [weak self, weak h] in
                guard let h, nowNs() >= h.asideUntil else { return }
                for w in [h.front, h.back] { w.alphaValue = 1 }
                if h.shown { h.takesClicks() }
                self?.publish()
            }
        }
        if let r = foldFrame, let fold, flip(r).contains(p) {
            foldAside = nowNs() + 1_500_000_000
            fold.front.orderOut(nil); fold.back.orderOut(nil); foldFrame = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.55) { [weak self] in self?.arrange() }
        }
        publish()
    }

    // MARK: the person's hand

    /// For tests: as if the person had taken the card with the pointer at `a` and let it go at `b`.
    func drag(_ id: String, from a: CGPoint, to b: CGPoint) {
        guard let h = hosts.first(where: { $0.widget.id == id }) else { return }
        drag(h, a, false); drag(h, b, false); drag(h, b, true)
    }
    private func drag(_ h: Host, _ m: CGPoint, _ done: Bool) {
        if grab?.host !== h {
            guard !done else { return }
            grab = (h, CGPoint(x: m.x - h.rect.minX, y: m.y - h.rect.maxY), m, false)
        }
        guard var g = grab else { return }
        if !g.moved, hypot(m.x - g.start.x, m.y - g.start.y) > 3 {
            g.moved = true
            if !Widgets.offstage { h.front.orderFrontRegardless(); h.back.order(.below, relativeTo: h.front.windowNumber) }
        }
        grab = done ? nil : g
        guard g.moved else { return }
        let top = CGPoint(x: m.x - g.offset.x, y: m.y - g.offset.y)
        h.hand = top
        h.follow(CGRect(x: top.x, y: top.y - h.size.height, width: h.size.width, height: h.size.height))
        // Let go: it stays there (moved inside if part of it is off the display), and the stack closes the gap.
        if done { arrange() }
    }

    // MARK: time and displays

    /// Runs only while a card is waiting to fade.
    private func watchTime() {
        let needed = hosts.contains { $0.left != nil }
        if !needed { clock?.invalidate(); clock = nil; return }
        guard clock == nil else { return }
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.pass(0.5) }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common); clock = t
    }
    /// Time counts only while someone can see the card: not while nobody has touched the Mac for 45 s, not while the
    /// screen is locked or Claude is stopped, and not for a folded card, a pinned one or the one under the pointer.
    func pass(_ secs: Double, present: Bool? = nil) {
        guard !Safety.shared.stopped, !ScreenLock.blocked, present ?? (Activity.anyAge < 45) else { return }
        let m = NSEvent.mouseLocation
        var gone = false
        for h in hosts {
            guard let l = h.left, h.shown, !h.pinned, h.card.over, !h.card.hovering, Widgets.offstage || !h.rect.contains(m), grab == nil else { continue }
            h.left = l - secs
            if l - secs <= 0 { remove(h); gone = true } else if h.total > 5 { h.card.ebb(l - secs <= 10 ? (l - secs * 2) / min(10, h.total) : nil, secs) }
        }
        if gone { arrange() }
    }

    private func follow() {
        guard !following else { return }
        following = true
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Motion.shared.finish()          // its clock may belong to a display that is gone, and would never tick again
            // macOS moves windows about by itself at first; once it has settled every card goes back to its place.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.arrange(animated: false) }
        }
    }
}
