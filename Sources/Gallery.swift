import AppKit
import QuartzCore

// The widgets the pet can bring: a clock, the battery, a note… Each is a card like the ones Claude shows, only that it
// draws itself and lives on: it looks again by itself while it can be seen, and rests while it cannot.

// MARK: - what a gallery widget is

struct GalleryItem {
    /// Its name for Claude and for the store: small letters, words joined with "-".
    let name: String
    let title: String, symbol: String
    /// One plain sentence for the person.
    let about: String
    /// What people call it ("battery", "how much power"): lower case, any language.
    let words: [String]
    /// What it can be told, for Claude: `city`, `minutes`. Empty: nothing.
    var takes: [String: String] = [:]
    let make: ([String: Any]) -> GalleryBody
}

enum Gallery {
    static let all: [GalleryItem] = GalleryTime.items + GalleryMac.items + GalleryDesk.items + Unfinished.items + PlanDesk.items + AtWork.items + Answers.items
    static func item(_ name: String) -> GalleryItem? { all.first { $0.name == name } }

    /// The widget that some words mean, best first. Only whole words count.
    static func match(_ text: String) -> [GalleryItem] {
        let t = " " + text.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : " " }.joined().split(separator: " ").joined(separator: " ") + " "
        return all.compactMap { i -> (GalleryItem, Int)? in
            let hits = ([i.name.replacingOccurrences(of: "-", with: " "), i.title.lowercased()] + i.words).filter { t.contains(" " + $0 + " ") }
            return hits.map(\.count).max().map { (i, $0) }
        }.sorted { $0.1 > $1.1 }.map(\.0)
    }

    /// Every note with a name of its own is a card of its own.
    static func id(_ item: GalleryItem, _ args: [String: Any]) -> String {
        guard item.name == "note", let n = args["name"] as? String, !n.trimmingCharacters(in: .whitespaces).isEmpty else { return "gallery." + item.name }
        return "gallery.note." + clean(n, 60).lowercased()
    }

    /// Puts a widget on the screen. The same one again: it comes back with the new wishes. Any thread.
    static func show(_ item: GalleryItem, _ args: [String: Any] = [:], id: String? = nil, near: CGRect? = nil) {
        // With wishes it is made at once: a timer starts, a task is added. Only the newest state of a card is drawn, so of
        // three timers in a row the first two would never come to be.
        guard args.isEmpty || Thread.isMainThread else { DispatchQueue.main.async { show(item, args, id: id, near: near) }; return }
        final class Seen { weak var body: GalleryBody?; var ready: GalleryBody? }
        let seen = Seen(), again = item.name == "timer" ? [:] : args
        if !args.isEmpty, uiEnabled || Widgets.offstage, !Safety.shared.stopped { seen.ready = item.make(args) }
        let fresh = seen.ready != nil
        let maker = WidgetMaker(item.name) { let b = seen.ready ?? item.make(fresh ? again : args); seen.ready = nil; seen.body = b; return b }
        maker.words = { seen.body?.said ?? "" }
        maker.given = args
        Widgets.shared.show(Widget(id: id ?? Gallery.id(item, args), kind: .custom(maker), title: (args["title"] as? String).map { clean($0, 60) } ?? item.title, symbol: item.symbol, near: near,
                                   seconds: (item.name == "timer" ? nil : args["seconds"] as? NSNumber).map { min(max($0.doubleValue, 0), 86_400) }))
    }
}

// MARK: - the inside of one

/// While the card can be seen, every `every` seconds: `fetch` away from the main thread, then `show` on it. A widget
/// that needs no reading overrides `tick` instead.
class GalleryBody: WidgetBody {
    let args: [String: Any]
    init(_ args: [String: Any] = [:]) { self.args = args; super.init(frame: .zero); problem.isHidden = true; addSubview(problem) }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Seconds from one look to the next. nil: once is enough.
    var every: Double? { nil }
    /// On a background thread. Throw a C9Error with a sentence for the person when there is nothing to show.
    func fetch() throws -> Any? { nil }
    /// On the main thread, with what `fetch` brought.
    func show(_ found: Any?) {}
    /// On the main thread, before each `fetch`.
    func tick() {}
    /// What it says, in words, for Copy and VoiceOver.
    var said: String { "" }

    private let problem = islandLabel(12.5, .regular, 0.66, lines: 4)
    /// Why it cannot show anything. The parts it would have are hidden meanwhile.
    private(set) var trouble: String? {
        didSet {
            guard trouble != oldValue else { return }
            problem.stringValue = trouble ?? ""; problem.isHidden = trouble == nil
            // What the card had hidden itself stays hidden afterwards.
            if trouble == nil { covered.forEach { $0.isHidden = false }; covered = [] }
            else if oldValue == nil { covered = subviews.filter { $0 !== problem && !$0.isHidden }; covered.forEach { $0.isHidden = true } }
            onChange()
        }
    }
    private var covered: [NSView] = []
    func say(trouble t: String?) { trouble = t }

    private var timer: Timer?, busy = false, again = false, round = 0
    private(set) var isOn = false
    private static let work = DispatchQueue(label: "claude9.gallery", qos: .utility, attributes: .concurrent)

    override func live(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on; round += 1; busy = false; again = false
        timer?.invalidate(); timer = nil
        guard on else { return }
        look()
        if let every {
            let t = Timer(timeInterval: every, repeats: true) { [weak self] _ in self?.look(late: false) }
            t.tolerance = every < 1 ? 0 : min(every * 0.1, 5)
            RunLoop.main.add(t, forMode: .common); timer = t
        }
    }
    /// Looks now, without waiting for the next time.
    func look() { look(late: true) }
    /// `late`: something was changed. A reading that began before that would show how it was, so another one follows it.
    private func look(late: Bool) {
        guard isOn, !Safety.shared.stopped, Widgets.offstage || !ScreenLock.blocked else { return }
        tick()
        guard !busy else { if late { again = true }; return }
        busy = true
        let mine = round
        GalleryBody.work.async { [weak self] in
            guard let self else { return }
            let r = Result { try self.fetch() }
            DispatchQueue.main.async { [self] in
                // The card may have been closed meanwhile: whoever lets go of it last has to be the main thread.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { withExtendedLifetime(self) {} }
                guard self.round == mine else { return }
                self.busy = false
                if self.again { self.again = false; return self.look(late: false) }
                switch r {
                case .success(let v): self.trouble = nil; self.show(v)
                case .failure(let e): self.trouble = (e as? C9Error)?.msg ?? "\(e.localizedDescription)"
                }
            }
        }
    }

    /// Places the parts for a width and says how tall they are. Override this, not `fit`.
    func place(_ w: CGFloat) -> CGFloat { 0 }
    final override func fit(_ w: CGFloat) -> CGFloat {
        guard trouble != nil else { return place(w) }
        let h = fitHeight(problem, w)
        problem.frame = NSRect(x: -2, y: 0, width: w + 4, height: h)
        return h
    }
    func add(_ v: NSView...) { v.forEach(addSubview) }
}

// MARK: - what it remembers

/// What a widget keeps between starts (the words of a note, the days of a habit): one small file each, readable only
/// by the person. Any thread.
enum GalleryStore {
    private static let lock = NSLock()
    private static var kept: [String: Data] = [:]
    static var folder: URL { supportDir().appendingPathComponent("Gallery", isDirectory: true) }

    static func load<T: Decodable>(_ name: String, _ type: T.Type) -> T? {
        lock.lock(); defer { lock.unlock() }
        guard let d = kept[name] ?? (testMode ? nil : try? Data(contentsOf: folder.appendingPathComponent(name + ".json"))) else { return nil }
        kept[name] = d
        return try? JSONDecoder().decode(type, from: d)
    }
    static func save<T: Encodable>(_ name: String, _ v: T) {
        guard let d = try? JSONEncoder().encode(v) else { return }
        lock.lock(); defer { lock.unlock() }
        guard kept[name] != d else { return }
        kept[name] = d
        guard !testMode else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let f = folder.appendingPathComponent(name + ".json")
        try? d.write(to: f, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f.path)
    }
}

// MARK: - parts

/// A ring that fills clockwise from the top, for a share of something.
final class CardRing: NSView {
    private let track = CAShapeLayer(), arc = CAShapeLayer()
    let thick: CGFloat
    var ink: NSColor = petAccent { didSet { CardLook.still { arc.strokeColor = ink.cgColor } } }
    private(set) var value = 0.0
    private var drawn = CGSize.zero
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    init(_ thick: CGFloat = 7) {
        self.thick = thick
        super.init(frame: .zero)
        layer = CALayer(); wantsLayer = true
        for l in [track, arc] { l.fillColor = nil; l.lineWidth = thick; l.lineCap = .round; layer?.addSublayer(l) }
        track.strokeColor = CardLook.white(0.13).cgColor; arc.strokeColor = ink.cgColor; arc.strokeEnd = 0
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    /// 0 to 1.
    func set(_ v: Double, _ animated: Bool = true) {
        let v = v.isFinite ? min(max(v, 0), 1) : 0
        guard v != value else { return }
        let from = arc.presentation()?.strokeEnd ?? arc.strokeEnd
        value = v
        CardLook.still { arc.strokeEnd = v; arc.isHidden = v <= 0 }
        if animated, CardLook.moves { arc.add(CardLook.springy("strokeEnd", from, v, 0.6), forKey: "fill") }
    }
    override func layout() {
        super.layout()
        guard bounds.size != drawn else { return }
        drawn = bounds.size
        let r = min(bounds.width, bounds.height) / 2 - thick / 2, c = CGPoint(x: bounds.midX, y: bounds.midY), p = CGMutablePath()
        p.addArc(center: c, radius: max(r, 1), startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: false)
        CardLook.still { track.path = p; arc.path = p; track.frame = bounds; arc.frame = bounds; arc.isHidden = value <= 0 }
    }
}

/// Rows with a picture or a symbol, a name, a small line under it and a value at the right. A row with an action can be
/// pressed.
final class CardList: NSView {
    struct Row {
        var image: NSImage? = nil, symbol: String? = nil
        var title: String, detail: String? = nil, value: String? = nil
        var ink: NSColor? = nil             // of the value and the symbol
        var struck = false                  // done: grey and crossed out
        var action: (() -> Void)? = nil
    }
    private final class RowView: NSView, WidgetHand {
        let pic = NSImageView(), glyph = Glyph(), title = islandLabel(12.5, .medium, 1), detail = islandLabel(11, .regular, 0.52), value = islandLabel(12.5, .medium, 0.8)
        var action: (() -> Void)?
        private var hot = false, down = false
        override var isFlipped: Bool { true }
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true; layer?.cornerRadius = 8; layer?.cornerCurve = .continuous
            value.alignment = .right; value.font = CardLook.digits(12.5, .medium)
            pic.imageScaling = .scaleProportionallyUpOrDown
            for v in [pic, glyph, title, detail, value] as [NSView] { addSubview(v) }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func hitTest(_ p: NSPoint) -> NSView? { action != nil && super.hitTest(p) != nil ? self : nil }
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
        private func light() { layer?.backgroundColor = CardLook.white(action == nil ? 0 : down ? 0.18 : hot ? 0.09 : 0).cgColor }
        override func mouseEntered(with e: NSEvent) { hot = true; light() }
        override func mouseExited(with e: NSEvent) { hot = false; light() }
        override func viewDidHide() { hot = false; down = false; light() }
        override func mouseDown(with e: NSEvent) { down = programBehind(e) != "Claude9"; light() }
        override func mouseDragged(with e: NSEvent) {}
        override func mouseUp(with e: NSEvent) { let go = down && bounds.contains(convert(e.locationInWindow, from: nil)); down = false; light(); if go { action?() } }
        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityRole() -> NSAccessibility.Role? { action == nil ? .staticText : .button }
        override func accessibilityLabel() -> String? { [title.stringValue, detail.stringValue, value.stringValue].filter { !$0.isEmpty }.joined(separator: ", ") }
        override func accessibilityPerformPress() -> Bool { guard let action else { return false }; action(); return true }
    }
    private var views: [RowView] = []
    private(set) var rows: [Row] = []
    override var isFlipped: Bool { true }

    func set(_ new: [Row]) {
        while views.count > new.count { views.removeLast().removeFromSuperview() }
        for (i, r) in new.enumerated() {
            let fresh = i >= views.count
            if fresh { let v = RowView(frame: .zero); views.append(v); addSubview(v) }
            let v = views[i]
            v.pic.image = r.image; v.pic.isHidden = r.image == nil
            v.glyph.isHidden = r.symbol == nil || r.image != nil
            if r.symbol != rows[safe: i]?.symbol || r.ink != rows[safe: i]?.ink || fresh { v.glyph.set(r.symbol, 13, .medium, r.ink ?? CardLook.solid(0.7)) }
            if r.struck { v.title.attributedStringValue = NSAttributedString(string: r.title, attributes: [.font: islandFont(12.5, .medium), .foregroundColor: CardLook.white(0.42), .strikethroughStyle: NSUnderlineStyle.single.rawValue, .strikethroughColor: CardLook.white(0.42)]) }
            else { v.title.font = islandFont(12.5, .medium); v.title.textColor = CardLook.white(1); v.title.stringValue = r.title }
            CardLook.words(v.detail, r.detail ?? "", !fresh)
            CardLook.words(v.value, r.value ?? "", !fresh)
            v.value.textColor = r.ink ?? CardLook.white(0.8)
            v.action = r.action
        }
        rows = new
    }
    func fit(_ w: CGFloat) -> CGFloat {
        var y: CGFloat = 0
        for (v, r) in zip(views, rows) {
            let h: CGFloat = r.detail == nil ? 28 : 38, lead: CGFloat = r.image != nil || r.symbol != nil ? 28 : 0
            // A row that can be pressed has its light around it, a little wider than the text column.
            v.frame = NSRect(x: -8, y: y, width: w + 16, height: h)
            v.pic.frame = NSRect(x: 8, y: (h - 20) / 2, width: 20, height: 20)
            v.glyph.frame = NSRect(x: 7, y: (h - 20) / 2, width: 20, height: 20)
            let vw = v.value.stringValue.isEmpty ? 0 : min(CardLook.width(v.value.stringValue, v.value.font!), w * 0.6)
            v.title.frame = NSRect(x: 6 + lead, y: r.detail == nil ? 6 : 4, width: w + 2 - lead - (vw > 0 ? vw + 8 : 0), height: 17)
            v.detail.isHidden = r.detail == nil
            v.detail.frame = NSRect(x: 6 + lead, y: 20, width: w + 2 - lead - (vw > 0 ? vw + 8 : 0), height: 15)
            v.value.frame = NSRect(x: w + 10 - vw, y: (h - 17) / 2, width: vw, height: 17)
            y += h
        }
        frame.size = CGSize(width: w, height: y)
        return y
    }
}
extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }

/// A slider: a capsule that fills up to where the pointer is.
final class CardSlider: NSView, WidgetHand {
    /// While it is being moved (0 to 1), and once more when it is let go.
    var onMove: (_ v: Double, _ done: Bool) -> Void = { _, _ in }
    private(set) var held = false
    private(set) var value = 0.0
    private let bar = CALayer(), fill = CALayer()
    private let name: String
    override var isFlipped: Bool { true }
    init(_ name: String) {
        self.name = name
        super.init(frame: .zero)
        layer = CALayer(); wantsLayer = true
        bar.backgroundColor = CardLook.white(0.13).cgColor; fill.backgroundColor = petAccent.cgColor; bar.masksToBounds = true
        layer?.addSublayer(bar); bar.addSublayer(fill)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    /// Ignored while the person is moving it.
    func set(_ v: Double, _ animated: Bool = true) { guard !held else { return }; value = min(max(v, 0), 1); draw(animated) }
    override func layout() { super.layout(); draw(false) }
    private func draw(_ animated: Bool) {
        guard bounds.width > 0 else { return }
        let from = fill.presentation()?.bounds.width ?? fill.bounds.width
        CardLook.still {
            bar.frame = bounds; bar.cornerRadius = bounds.height / 2; bar.cornerCurve = .continuous
            fill.anchorPoint = .zero; fill.position = .zero; fill.bounds = CGRect(x: 0, y: 0, width: bounds.width * value, height: bounds.height)
        }
        if animated, CardLook.moves { fill.add(CardLook.springy("bounds.size.width", from, fill.bounds.width, 0.35), forKey: "fill") }
    }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    private func follow(_ e: NSEvent, done: Bool) {
        value = min(max(Double(convert(e.locationInWindow, from: nil).x / max(bounds.width, 1)), 0), 1)
        draw(false); onMove(value, done)
    }
    override func mouseDown(with e: NSEvent) { guard programBehind(e) != "Claude9" else { return }; held = true; follow(e, done: false) }
    override func mouseDragged(with e: NSEvent) { if held { follow(e, done: false) } }
    override func mouseUp(with e: NSEvent) { if held { held = false; follow(e, done: true) } }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    override func accessibilityLabel() -> String? { name }
    override func accessibilityValue() -> Any? { "\(Int((value * 100).rounded())) %" }
    override func accessibilityPerformIncrement() -> Bool { step(0.05) }
    override func accessibilityPerformDecrement() -> Bool { step(-0.05) }
    private func step(_ d: Double) -> Bool { value = min(max(value + d, 0), 1); draw(true); onMove(value, true); return true }
}

// MARK: - writing on a card

/// Only while the person writes on a card does its window have the keyboard. Claude9 never becomes the active app.
enum CardKeys {
    private static let lock = NSLock()
    private static var _held = false
    /// Any thread. A card has the keyboard: what Claude types with real keys must wait.
    static var held: Bool { lock.lock(); defer { lock.unlock() }; return _held }
    private static func set(_ v: Bool) { lock.lock(); _held = v; lock.unlock() }
    private static var watch: NSObjectProtocol?
    private static weak var writer: IslandPanel?         // the card that is written on
    private static let sink: IslandPanel = { let p = IslandPanel(size: CGSize(width: 1, height: 1)); p.wantsKey = true; p.alphaValue = 0; return p }()

    static func take(_ w: NSWindow?) {
        guard let p = w as? IslandPanel, !Safety.shared.stopped else { return }
        set(true)
        p.wantsKey = true; writer = p
        p.onEscape = { [weak p] in release(p) }
        if let watch { NotificationCenter.default.removeObserver(watch) }
        watch = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: p, queue: nil) { [weak p] _ in done(p) }
        p.makeKey()
    }
    private static func done(_ p: IslandPanel?) {
        if let watch { NotificationCenter.default.removeObserver(watch) }
        watch = nil
        set(false)
        p?.wantsKey = false
        p?.makeFirstResponder(nil)
    }
    /// Gives the keyboard back to the app in front.
    static func release(_ w: NSWindow?) {
        guard let p = w as? IslandPanel, p.isKeyWindow else {
            // (A card that lets go of a keyboard it does not have must not take it from the one that is written on.)
            if writer == nil || writer === w || writer?.isKeyWindow != true { done(w as? IslandPanel) }
            return
        }
        done(p)
        // As in the notch: the keyboard moves to an invisible window, and when that one goes macOS returns it.
        sink.setFrameOrigin(p.frame.origin); sink.makeKeyAndOrderFront(nil); sink.orderOut(nil)
    }
}

/// One line to write in, on a card.
final class CardField: NSTextField, WidgetHand, NSTextFieldDelegate {
    var onReturn: (String) -> Void = { _ in }, onEdit: (String) -> Void = { _ in }
    /// Return keeps the keyboard here, for the next line of a list.
    var staysOpen = false
    init(_ hint: String, size: CGFloat = 13) {
        super.init(frame: .zero)
        isBordered = false; drawsBackground = false; focusRingType = .none
        font = islandFont(size, .regular); textColor = CardLook.white(1)
        placeholderAttributedString = NSAttributedString(string: hint, attributes: [.font: islandFont(size, .regular), .foregroundColor: CardLook.white(0.5)])
        cell?.isScrollable = true; cell?.wraps = false; lineBreakMode = .byTruncatingTail
        delegate = self
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { guard programBehind(e) != "Claude9" else { return }; CardKeys.take(window); super.mouseDown(with: e) }
    func controlTextDidChange(_ n: Notification) { onEdit(stringValue) }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        switch s {
        case #selector(NSResponder.insertNewline(_:)): onReturn(stringValue); if !staysOpen { CardKeys.release(window) }; return true
        case #selector(NSResponder.cancelOperation(_:)): CardKeys.release(window); return true
        default: return false
        }
    }
}

/// Several lines to write in, on a card.
final class CardText: NSTextView, WidgetHand {
    var onEdit: (String) -> Void = { _ in }
    static func make(size: CGFloat = 13) -> CardText {
        let t = CardText(frame: NSRect(x: 0, y: 0, width: 268, height: 80))
        t.isRichText = false; t.drawsBackground = false; t.allowsUndo = true
        t.font = islandFont(size, .regular); t.textColor = CardLook.white(0.95); t.insertionPointColor = petAccent
        t.textContainerInset = .zero; t.textContainer?.lineFragmentPadding = 0; t.textContainer?.widthTracksTextView = true
        t.isVerticallyResizable = false; t.isAutomaticQuoteSubstitutionEnabled = false; t.isAutomaticDashSubstitutionEnabled = false
        return t
    }
    /// How tall its words are at a width.
    func height(_ w: CGFloat) -> CGFloat {
        guard let c = textContainer, let m = layoutManager else { return 20 }
        c.containerSize = CGSize(width: w, height: .greatestFiniteMagnitude)
        m.ensureLayout(for: c)
        return max(ceil(m.usedRect(for: c).height), 17)
    }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { guard programBehind(e) != "Claude9" else { return }; CardKeys.take(window); super.mouseDown(with: e) }
    override func didChangeText() { super.didChangeText(); onEdit(string) }
    override func cancelOperation(_ s: Any?) { CardKeys.release(window) }
}
