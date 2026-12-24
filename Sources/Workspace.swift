import AppKit
import Carbon.HIToolbox
import QuartzCore

// Claude9's own window: the conversation on the left, what Claude sees and its background jobs on the right.
// It looks like the island: near black, round, SF Rounded, one orange. Nothing in here is written to disk except the
// window's place. While nobody can see the window it only takes notes; everything is laid out when it is seen again.

final class Workspace: NSObject, NSWindowDelegate {
    static let shared = Workspace()
    enum Who { case person, claude, step, note, error }

    // Main thread.
    var onSend: ((String) -> Void)?             // the person typed something here; the window does not add it itself
    var onStopJob: ((Int) -> Void)?
    var onTellJob: ((Int, String) -> Void)?
    var onOpenFolder: ((URL) -> Void)?          // a job's folder, or one file in it: to be shown in the Finder, not opened
    /// Whether the window can be seen right now (not closed, in the Dock or fully covered). The live view needs pictures only then.
    var onVisible: ((Bool) -> Void)?

    private(set) var window: NSWindow?
    private(set) lazy var root: WorkRoot = {
        let r = WorkRoot(frame: NSRect(x: 0, y: 0, width: 980, height: 640))
        r.talk.onChange = { [weak r] in r?.talkChanged() }
        r.field.onText = { [weak self] t in
            guard let send = self?.onSend else { return false }
            self?.root.talk.follow = true               // whoever writes wants to see what comes back
            send(t); return true
        }
        r.jobs.onStop = { [weak self] id in
            guard let stop = self?.onStopJob else { return false }
            stop(id); return true
        }
        r.jobs.onTell = { [weak self] id, t in
            guard let tell = self?.onTellJob else { return false }
            tell(id, t); return true
        }
        r.jobs.onFile = { [weak self] in self?.onOpenFolder?($0) }
        return r
    }()

    // MARK: the window (main thread)

    var isOpen: Bool { window.map { $0.isVisible || $0.isMiniaturized } ?? false }

    func show() {
        guard uiEnabled else { return }
        let w = makeWindow()
        if w.isMiniaturized { w.deminiaturize(nil) }
        seen(true)                                      // first, so that it does not come up with what it showed last time
        if offStage { w.setFrame(onStage(w.frame), display: false); w.orderFrontRegardless() } else {
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
        }
        w.makeFirstResponder(root.field.text)
        root.greet()
    }

    func hide() {
        window?.orderOut(nil)
        seen(false)
    }

    /// The window as it is, without bringing it to the screen (the tests use it like this).
    func makeWindow() -> NSWindow {
        if let window { return window }
        let w = WorkWindow(contentRect: root.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                           backing: .buffered, defer: true)
        w.title = "Claude9"; w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true
        w.appearance = NSAppearance(named: .darkAqua); w.backgroundColor = workBack
        w.contentMinSize = NSSize(width: 720, height: 460)
        w.isReleasedWhenClosed = false; w.tabbingMode = .disallowed
        w.isRestorable = false                          // or macOS keeps a picture and the state of this window on disk
        w.collectionBehavior = [.moveToActiveSpace, .fullScreenPrimary]
        w.contentView = root
        w.initialFirstResponder = root.field.text
        w.autorecalculatesKeyViewLoop = true
        w.center()
        if !testMode { w.setFrameAutosaveName("Workspace") }
        w.delegate = self
        window = w
        return w
    }

    func windowWillClose(_ n: Notification) { seen(false) }
    func windowDidChangeOcclusionState(_ n: Notification) {
        guard let w = window else { return }
        seen(w.isVisible && w.occlusionState.contains(.visible))
    }
    private var wasSeen = false
    private func seen(_ on: Bool) {
        root.wake(on)
        guard on != wasSeen else { return }
        wasSeen = on
        onVisible?(on)
    }

    // MARK: news

    private enum News { case entry(String, Who, Date), more(String) }
    private let lock = NSLock()
    private var inbox: [News] = [], due = false

    /// Any thread.
    func add(_ text: String, _ who: Who, at: Date = Date()) { take(.entry(text, who, at)) }

    /// Any thread: more text for Claude's last entry. Without one since the person last spoke, it starts one.
    func stream(_ piece: String) { take(.more(piece)) }

    /// Text that comes in quickly is shown about 20 times a second.
    private func take(_ n: News) {
        guard uiEnabled else { return }
        lock.lock(); defer { lock.unlock() }
        if case .more(let b) = n, case .more(let a)? = inbox.last { inbox[inbox.count - 1] = .more(a + b) } else { inbox.append(n) }
        if due { return }
        due = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.flush() }
    }

    /// Main thread.
    func flush() {
        lock.lock(); let all = inbox; inbox = []; due = false; lock.unlock()
        guard !all.isEmpty else { return }
        root.talk.edit { t in
            for n in all {
                switch n {
                case .entry(let s, let who, let at): t.add(workPlain(s), who, at)
                case .more(let s): t.more(workPlain(s))
                }
            }
        }
        for case .entry(let s, .error, _) in all.suffix(5) { say(s) }
    }

    /// Main thread: a background job has news.
    func changed(_ job: Jobs.Job) {
        guard uiEnabled else { return }
        if root.jobs.changed(job) { say("\(job.title): \(WorkJobHead.line(job))") }
    }

    /// Main thread: the newest small picture of the screen, nil when it is off.
    func picture(_ image: CGImage?) {
        guard uiEnabled else { return }
        root.live.image = image
        root.tickIfNeeded()
    }

    /// Tells a VoiceOver user what others see happen.
    private func say(_ s: String) {
        guard wasSeen, let window, NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested,
                             userInfo: [.announcement: s, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
}

/// The app has no Window menu, so the two keys that every window knows are handled here.
private final class WorkWindow: NSWindow {
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { offStage ? r : super.constrainFrameRect(r, to: screen) }
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if e.modifierFlags.intersection([.command, .shift, .option, .control]) == .command {
            switch e.charactersIgnoringModifiers {
            case "w": performClose(nil); return true
            case "m": performMiniaturize(nil); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: e)
    }
}

// MARK: - colours and small helpers

private let workBack = NSColor(srgbRed: 0.043, green: 0.041, blue: 0.045, alpha: 1)
private let workGreen = NSColor(srgbRed: 0.373, green: 0.827, blue: 0.553, alpha: 1)
private let workRed = NSColor(srgbRed: 1, green: 0.52, blue: 0.49, alpha: 1)
private let workLink = NSColor(srgbRed: 0.973, green: 0.655, blue: 0.510, alpha: 1)
private let workDark = NSColor(srgbRed: 0.13, green: 0.05, blue: 0.03, alpha: 1)       // letters on the orange
private func white(_ a: CGFloat) -> NSColor { NSColor.white.withAlphaComponent(a) }
/// Fine print. Fainter than this it is hard to read, and some people ask macOS for more contrast.
private func dim(_ a: CGFloat) -> NSColor { white(NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? max(a, 0.82) : a) }

/// Without control characters and the ones that turn the reading direction round: text here can come from any app or page.
private func workPlain(_ s: String) -> String {
    func bad(_ u: Unicode.Scalar) -> Bool {
        (u.value < 32 && u != "\n" && u != "\t") || u.value == 127 || (0x202A...0x202E).contains(u.value) || (0x2066...0x2069).contains(u.value)
    }
    guard s.unicodeScalars.contains(where: bad) else { return s }
    var out = String.UnicodeScalarView()
    // A line end as Windows writes it is one line end.
    for u in s.replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars where !bad(u) { out.append(u) }
    return String(out)
}
private func workLine(_ s: String) -> String { workPlain(s).split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces) }

/// Cut by its real length: one letter can carry any number of marks.
private func workCut(_ s: String, _ most: Int) -> String {
    let n = s as NSString
    return n.length <= most ? s : n.substring(to: n.rangeOfComposedCharacterSequence(at: most).location)
}

private func workSymbol(_ name: String, _ size: CGFloat, _ color: NSColor, _ weight: NSFont.Weight = .semibold, on disc: NSColor? = nil) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(.init(paletteColors: [color] + (disc.map { [$0] } ?? []))))
}
private func place(_ i: NSImage?, _ c: NSPoint) {
    guard let i else { return }
    i.draw(in: NSRect(x: c.x - i.size.width / 2, y: c.y - i.size.height / 2, width: i.size.width, height: i.size.height),
           from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
}
/// One line of text, cut at the end where there is no room.
private func write(_ s: String, _ f: NSFont, _ c: NSColor, _ r: NSRect, _ align: NSTextAlignment = .left) {
    let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail; p.alignment = align
    (s as NSString).draw(with: r, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [.font: f, .foregroundColor: c, .paragraphStyle: p])
}
private func wide(_ s: String, _ f: NSFont) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: f]).width) }

// MARK: - text

private extension NSAttributedString.Key {
    static let workBox = NSAttributedString.Key("c9.box")          // the line belongs to a block of code
    static let workCode = NSAttributedString.Key("c9.code")        // code between other words
}

/// What Claude writes, with the little formatting it uses: headings, lists, bold, code, tables, links.
/// The text that comes before a line never depends on what follows it, so a text that is still growing stays put.
private func workMarkdown(_ s: String, _ size: CGFloat, _ ink: NSColor) -> NSMutableAttributedString {
    let out = NSMutableAttributedString(), body = islandFont(size)
    let mono = NSFont.monospacedSystemFont(ofSize: size - 1.5, weight: .regular)
    func para(_ first: CGFloat = 0, _ rest: CGFloat = 0, gap: CGFloat = 0, spacing: CGFloat = 3) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.firstLineHeadIndent = first; p.headIndent = rest; p.lineSpacing = spacing; p.paragraphSpacing = gap
        p.tabStops = [NSTextTab(textAlignment: .left, location: rest)]
        return p
    }
    var boxed = false
    func line(_ a: NSAttributedString, _ p: NSParagraphStyle, box: Bool = false) {
        let m = NSMutableAttributedString(attributedString: a)
        m.append(NSAttributedString(string: "\n", attributes: [.font: body]))
        var p = p
        if box { m.addAttribute(.workBox, value: "box", range: NSRange(location: 0, length: m.length)) }
        if box != boxed, let q = p.mutableCopy() as? NSMutableParagraphStyle { q.paragraphSpacingBefore = 11; p = q }      // room for its edge
        boxed = box
        m.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: m.length))
        out.append(m)
    }
    func inline(_ t: String, _ f: NSFont, _ c: NSColor) -> NSAttributedString {
        let a = NSMutableAttributedString(), u = Array(t)
        var plain = "", i = 0, missing: [Character: Int] = [:]
        func put(_ s: String, _ extra: [NSAttributedString.Key: Any] = [:]) {
            a.append(NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: c].merging(extra) { $1 }))
        }
        func flush() { if !plain.isEmpty { put(plain); plain = "" } }
        /// Where `n` times `c` comes next, on or after `from`. What is not there is looked for only once: a line can be very long.
        func find(_ c: Character, _ n: Int, _ from: Int) -> Int? {
            if let m = missing[c], n >= m { return nil }
            var j = from
            while j + n <= u.count { if (0..<n).allSatisfy({ u[j + $0] == c }) { return j }; j += 1 }
            missing[c] = n
            return nil
        }
        /// The end of the words in [words](address) and of the address, when a link starts at `i`.
        func ends(_ i: Int) -> (Int, Int)? {
            var m = i + 1, depth = 0
            while m < u.count, u[m] != "]", u[m] != "[" { m += 1 }
            guard m + 1 < u.count, u[m] == "]", u[m + 1] == "(" else { return nil }
            var e = m + 2
            while e < u.count, !u[e].isWhitespace, u[e] != "[" {
                if u[e] == "(" { depth += 1 } else if u[e] == ")" { if depth == 0 { return (m, e) }; depth -= 1 }
                e += 1
            }
            return nil
        }
        func link(_ words: String, _ to: String) -> Bool {
            guard let url = URL(string: to), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return false }
            flush(); put(words, [.link: url, .toolTip: to]); return true
        }
        while i < u.count {
            let ch = u[i]
            if ch == "`" {
                let n = u[i...].prefix { $0 == "`" }.count
                if let e = find("`", n, i + n) { flush(); put(String(u[i + n..<e]), [.font: mono, .workCode: "code"]); i = e + n }
                else { plain += String(repeating: "`", count: n); i += n }
                continue
            }
            if ch == "*", i + 2 < u.count, u[i + 1] == "*", u[i + 2] != " ", let e = find("*", 2, i + 3), u[e - 1] != " " {
                flush(); a.append(inline(String(u[i + 2..<e]), islandFont(size, .semibold), c)); i = e + 2; continue
            }
            if ch == "*", i + 1 < u.count, u[i + 1] != " ", u[i + 1] != "*", i == 0 || !(u[i - 1].isLetter || u[i - 1].isNumber),
               let e = find("*", 1, i + 2), u[e - 1] != " " {
                flush(); put(String(u[i + 1..<e]), [.obliqueness: 0.16]); i = e + 1; continue
            }
            if ch == "[", let (m, e) = ends(i), link(String(u[i + 1..<m]), String(u[m + 2..<e])) { i = e + 1; continue }
            if ch == "h", i == 0 || !u[i - 1].isLetter, case let w = String(u[i..<min(u.count, i + 8)]), w == "https://" || w.hasPrefix("http://") {
                var e = i
                while e < u.count, !u[e].isWhitespace, !"<>\"”’|".contains(u[e]) { e += 1 }
                while e > i, ".,;:!?]}'*".contains(u[e - 1]) || (u[e - 1] == ")" && !u[i..<e].contains("(")) { e -= 1 }
                let l = String(u[i..<e])
                if link(l, l) { i = e; continue }
            }
            plain.append(ch); i += 1
        }
        flush()
        return a
    }

    let lines = s.components(separatedBy: "\n")
    var i = 0, fence = false, gapped = true
    while i < lines.count {
        let l = lines[i], t = l.trimmingCharacters(in: .whitespaces)
        i += 1
        if t.hasPrefix("```"), fence || !t.dropFirst(3).contains("`") { fence.toggle(); gapped = false; continue }
        if fence {
            line(NSAttributedString(string: l.replacingOccurrences(of: "\t", with: "    "), attributes: [.font: mono, .foregroundColor: ink]), para(12, 12, spacing: 2), box: true)
            continue
        }
        // An empty line stays one in what is copied, but takes little room.
        if t.isEmpty { if !gapped { line(NSAttributedString(string: "", attributes: [:]), para()); gapped = true
            out.addAttribute(.font, value: islandFont(size * 0.5), range: NSRange(location: out.length - 1, length: 1)) }; continue }
        gapped = false
        if t.count >= 3, Set(t).count == 1, "-*_".contains(t.first!) { continue }
        if t.hasPrefix("|") {
            var rows = [t]
            while i < lines.count, case let n = lines[i].trimmingCharacters(in: .whitespaces), n.hasPrefix("|") { rows.append(n); i += 1 }
            let cells = rows.map { r in r.trimmingCharacters(in: CharacterSet(charactersIn: "| ")).components(separatedBy: "|").map {
                $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "") } }
                .filter { !$0.allSatisfy { c in !c.isEmpty && c.allSatisfy { "-: ".contains($0) } } }
            let n = cells.map(\.count).max() ?? 0
            let w = (0..<n).map { c in cells.map { c < $0.count ? $0[c].count : 0 }.max() ?? 0 }
            for (k, r) in cells.enumerated() {
                let row = r.enumerated().map { $1 + String(repeating: " ", count: $0 + 1 < r.count ? w[$0] - $1.count + 2 : 0) }.joined()
                line(NSAttributedString(string: row, attributes: [.font: k == 0 ? NSFont.monospacedSystemFont(ofSize: size - 1.5, weight: .semibold) : mono,
                                                                  .foregroundColor: ink]), para(12, 12, spacing: 3), box: true)
            }
            continue
        }
        let hashes = t.prefix { $0 == "#" }.count
        if hashes > 0, hashes < 7, t.dropFirst(hashes).first == " " {
            line(inline(String(t.dropFirst(hashes + 1)), islandFont(size + (hashes == 1 ? 2 : 1), .semibold), white(1)), para(gap: 2)); continue
        }
        let level = CGFloat(min(4, l.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2)) * 16
        if t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("+ ") || t.hasPrefix("• ") {
            let a = NSMutableAttributedString(string: "•\t", attributes: [.font: body, .foregroundColor: dim(0.55)])
            a.append(inline(String(t.dropFirst(2)), body, ink)); line(a, para(level + 2, level + 16, gap: 2)); continue
        }
        let digits = t.prefix { $0.isNumber }.count
        if (1...3).contains(digits), [". ", ") "].contains(String(t.dropFirst(digits).prefix(2))) {
            let a = NSMutableAttributedString(string: t.prefix(digits) + ".\t", attributes: [.font: body, .foregroundColor: dim(0.62)])
            let w = max(20, wide(t.prefix(digits) + ".", body) + 7)
            a.append(inline(String(t.dropFirst(digits + 2)), body, ink)); line(a, para(level, level + w, gap: 2)); continue
        }
        if t.hasPrefix("> ") { line(inline(String(t.dropFirst(2)), body, dim(0.66)), para(14, 14)); continue }
        line(inline(t, body, ink), para())
    }
    return out
}

/// Text that can be selected and copied. It never scrolls by itself: whoever holds it gives it the height it needs.
final class WorkText: NSTextView {
    private let storage = NSTextStorage()       // nothing else keeps it alive
    var gutter: CGFloat = 0
    var decorate: ((NSRect) -> Void)?

    init(_ label: String) {
        let c = NSTextContainer(size: NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude)), l = NSLayoutManager()
        c.lineFragmentPadding = 0; c.widthTracksTextView = false
        l.backgroundLayoutEnabled = false
        l.addTextContainer(c); storage.addLayoutManager(l)
        super.init(frame: NSRect(x: 0, y: 0, width: 300, height: 10), textContainer: c)
        isEditable = false; isSelectable = true; drawsBackground = false; textContainerInset = .zero
        isVerticallyResizable = false; isHorizontallyResizable = false
        selectedTextAttributes = [.backgroundColor: petAccent.withAlphaComponent(0.45)]
        linkTextAttributes = [.foregroundColor: workLink, .cursor: NSCursor.pointingHand]
        setAccessibilityLabel(label)
    }
    override init(frame: NSRect, textContainer: NSTextContainer?) { super.init(frame: frame, textContainer: textContainer) }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var textContainerOrigin: NSPoint { NSPoint(x: gutter, y: 0) }

    /// Lays the text out for a width and says how tall it is.
    func height(at w: CGFloat) -> CGFloat {
        guard let l = layoutManager, let c = textContainer else { return 0 }
        if c.size.width != w - gutter { c.size = NSSize(width: w - gutter, height: .greatestFiniteMagnitude) }
        guard storage.length > 0 else { return 0 }
        l.ensureLayout(for: c)
        // The empty line after the last line end is not text.
        return ceil(l.usedRect(for: c).height - l.extraLineFragmentRect.height)
    }
    /// Replaces the text only when it is another one, so a selection survives news that change nothing.
    func set(_ a: NSAttributedString) { if !storage.isEqual(to: a) { storage.setAttributedString(a) } }

    override func draw(_ r: NSRect) {
        if let l = layoutManager, let c = textContainer, storage.length > 0 {
            let seen = l.characterRange(forGlyphRange: l.glyphRange(forBoundingRect: r.offsetBy(dx: -gutter, dy: 0), in: c), actualGlyphRange: nil)
            storage.enumerateAttribute(.workBox, in: seen) { v, range, _ in
                guard v != nil else { return }
                var all = NSRange()                 // the whole block, also where it is scrolled out of sight
                _ = storage.attribute(.workBox, at: range.location, longestEffectiveRange: &all, in: NSRange(location: 0, length: storage.length))
                let top = l.lineFragmentUsedRect(forGlyphAt: l.glyphIndexForCharacter(at: all.location), effectiveRange: nil)
                let end = l.lineFragmentUsedRect(forGlyphAt: l.glyphIndexForCharacter(at: NSMaxRange(all) - 1), effectiveRange: nil)
                white(0.065).setFill()
                NSBezierPath(roundedRect: NSRect(x: gutter, y: top.minY - 7, width: c.size.width, height: end.maxY - top.minY + 12), xRadius: 9, yRadius: 9).fill()
            }
            storage.enumerateAttribute(.workCode, in: seen) { v, range, _ in
                guard v != nil else { return }
                let g = l.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                l.enumerateEnclosingRects(forGlyphRange: g, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: c) { q, _ in
                    white(0.11).setFill()
                    NSBezierPath(roundedRect: NSRect(x: self.gutter + q.minX - 2, y: q.minY + 0.5, width: q.width + 4, height: min(q.height, 18)), xRadius: 4.5, yRadius: 4.5).fill()
                }
            }
        }
        decorate?(r)
        super.draw(r)
    }
    override func keyDown(with e: NSEvent) {
        if Int(e.keyCode) == kVK_Tab { workTab(self, e) } else { super.keyDown(with: e) }
    }
    /// A click elsewhere takes the mark away: two selections in one window are confusing.
    override func resignFirstResponder() -> Bool {
        if NSApp.currentEvent?.type == .leftMouseDown { setSelectedRange(NSRange(location: 0, length: 0)) }
        return super.resignFirstResponder()
    }
}
private func workTab(_ v: NSView, _ e: NSEvent) {
    if e.modifierFlags.contains(.shift) { v.window?.selectKeyView(preceding: v) } else { v.window?.selectKeyView(following: v) }
}

// MARK: - things to press

/// Something that can be pressed with the pointer, the keyboard and VoiceOver.
class WorkPress: NSView {
    var action: () -> Void = {}
    var label = "" { didSet { if label != oldValue { toolTip = tip ? label : nil } } }
    var tip = false
    var expanded: Bool? { didSet { if expanded != oldValue { needsDisplay = true } } }
    fileprivate var hot = false, down = false
    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    /// A click does not take the keyboard away from the field.
    override var acceptsFirstResponder: Bool { NSApp.currentEvent?.type != .leftMouseDown }
    override var canBecomeKeyView: Bool { !isHiddenOrHasHiddenAncestor }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; scrollToVisible(bounds.insetBy(dx: 0, dy: -8)); return true }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return true }
    fileprivate var ring: Bool { window?.firstResponder === self }
    override func mouseEntered(with e: NSEvent) { hot = true; needsDisplay = true }
    override func mouseExited(with e: NSEvent) { hot = false; needsDisplay = true }
    override func viewDidHide() { hot = false; down = false }
    override func mouseDown(with e: NSEvent) { down = workByPerson(e); needsDisplay = true }
    override func mouseDragged(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) {
        let go = down && bounds.contains(convert(e.locationInWindow, from: nil))
        down = false; needsDisplay = true
        if go { action() }
    }
    override func keyDown(with e: NSEvent) {
        switch Int(e.keyCode) {
        case kVK_Space, kVK_Return, kVK_ANSI_KeypadEnter: if !e.isARepeat, workByPerson(e) { action() }
        case kVK_Tab: workTab(self, e)
        default: super.keyDown(with: e)
        }
    }
    override func accessibilityLabel() -> String? { label }
    override func accessibilityPerformPress() -> Bool { if isHiddenOrHasHiddenAncestor { return false }; action(); return true }
    override func isAccessibilityExpanded() -> Bool { expanded ?? false }
    override func isAccessibilityEnabled() -> Bool { true }
    /// Only what folds is "expanded" or "collapsed".
    override func isAccessibilitySelectorAllowed(_ s: Selector) -> Bool {
        s == #selector(isAccessibilityExpanded) ? expanded != nil : super.isAccessibilitySelectorAllowed(s)
    }
    fileprivate func drawRing(_ r: NSRect, _ c: CGFloat) {
        guard ring else { return }
        let p = NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: c - 1, yRadius: c - 1)
        p.lineWidth = 2; NSColor.white.setStroke(); p.stroke()
    }
}
/// Claude's own real-pointer and real-key steps never press anything in Claude9 itself.
private func workByPerson(_ e: NSEvent) -> Bool { programBehind(e) != "Claude9" }

final class WorkButton: WorkPress {
    enum Look { case pill, disc, quiet, float }
    let look: Look, symbol: String?
    var title: String { didSet { if title != oldValue { needsDisplay = true } } }
    var off = false { didSet { if off != oldValue { needsDisplay = true } } }
    private let font = islandFont(12, .medium)
    init(_ title: String, _ symbol: String? = nil, _ look: Look = .pill, _ action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.look = look
        super.init(frame: .zero)
        label = title; self.action = action
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func isAccessibilityEnabled() -> Bool { !off }
    var width: CGFloat { wide(title, font) + (symbol == nil ? 0 : 17) + (look == .quiet ? 14 : 24) }
    override func draw(_ d: NSRect) {
        let r = bounds, c = r.height / 2, orange = look == .disc && !off
        let fill: NSColor = orange ? (down ? petAccent.blended(withFraction: 0.18, of: .black)! : hot ? petAccent.blended(withFraction: 0.12, of: .white)! : petAccent)
            : white(down ? 0.24 : hot && !off ? 0.18 : look == .quiet ? 0 : 0.11)
        if look == .float {
            NSColor(white: down ? 0.30 : hot ? 0.26 : 0.20, alpha: 1).setFill()
            let p = NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5)); p.fill(); white(0.16).setStroke(); p.stroke()
        } else { fill.setFill(); NSBezierPath(roundedRect: r, xRadius: c, yRadius: c).fill() }
        let ink = orange ? workDark : look == .quiet ? dim(hot ? 0.95 : 0.66) : dim(off ? 0.5 : 1)
        if look == .disc || look == .float { place(symbol.flatMap { workSymbol($0, r.height * 0.44, ink, .bold) }, NSPoint(x: r.midX, y: r.midY)) }
        else {
            var x = r.midX - (width - (look == .quiet ? 14 : 24)) / 2
            if let symbol { place(workSymbol(symbol, 10, ink, .bold), NSPoint(x: x + 6, y: r.midY)); x += 17 }
            write(title, font, ink, NSRect(x: x, y: r.midY - 7.5, width: r.width - x, height: 16))
        }
        drawRing(r, c)
    }
}

/// The line that stands for all steps of one task. The words are part of the text behind it; this adds the arrow and takes the click.
private final class WorkFold: WorkPress {
    override func draw(_ d: NSRect) {
        if hot || down { white(0.07).setFill(); NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill() }
        place(workSymbol(expanded == true ? "chevron.down" : "chevron.right", 9, dim(hot ? 0.9 : 0.55), .bold), NSPoint(x: 11, y: bounds.midY))
        drawRing(bounds, 7)
    }
}

// MARK: - a field that grows

final class WorkFieldText: NSTextView {
    var placeholder = "" { didSet { needsDisplay = true } }
    var onReturn: () -> Void = {}
    var onFocus: () -> Void = {}
    /// Its own history: what was sent is gone from it, and another field's words never come back here.
    private let steps = UndoManager()
    override var undoManager: UndoManager? { steps }
    override func keyDown(with e: NSEvent) {
        // While an input method composes a word, the keys belong to it.
        guard !hasMarkedText() else { super.keyDown(with: e); return }
        switch Int(e.keyCode) {
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if !e.modifierFlags.intersection([.shift, .option]).isEmpty { insertText("\n", replacementRange: selectedRange()) }
            else if !e.isARepeat, workByPerson(e) { onReturn() }
        case kVK_Tab: workTab(self, e)
        default: super.keyDown(with: e)
        }
    }
    override func becomeFirstResponder() -> Bool { let ok = super.becomeFirstResponder(); onFocus(); return ok }
    override func resignFirstResponder() -> Bool { let ok = super.resignFirstResponder(); DispatchQueue.main.async { self.onFocus() }; return ok }
    override func draw(_ r: NSRect) {
        super.draw(r)
        if string.isEmpty, let font { write(placeholder, font, dim(0.5), NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height)) }
    }
}

final class WorkField: NSView, NSTextViewDelegate {
    let text: WorkFieldText
    let send = WorkButton("Send", "arrow.up", .disc) {}
    private let scroll = NSScrollView(), storage = NSTextStorage()
    private let small: Bool, most: CGFloat
    var onText: (String) -> Bool = { _ in false }       // false: it could not be taken, so the words stay
    var onGrow: () -> Void = {}

    /// `lines`: how far it grows before it scrolls.
    init(_ placeholder: String, _ label: String, small: Bool, lines: CGFloat) {
        self.small = small; most = lines
        let c = NSTextContainer(size: NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude)), l = NSLayoutManager()
        c.lineFragmentPadding = 0; c.widthTracksTextView = true
        l.addTextContainer(c); storage.addLayoutManager(l)
        text = WorkFieldText(frame: NSRect(x: 0, y: 0, width: 300, height: 18), textContainer: c)
        super.init(frame: .zero)
        text.font = islandFont(small ? 12.5 : 14.5); text.textColor = .white; text.insertionPointColor = petAccent
        text.typingAttributes = [.font: islandFont(small ? 12.5 : 14.5), .foregroundColor: NSColor.white]
        text.isRichText = false; text.importsGraphics = false; text.drawsBackground = false; text.allowsUndo = true
        text.isAutomaticQuoteSubstitutionEnabled = false; text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false; text.isAutomaticSpellingCorrectionEnabled = false
        text.textContainerInset = .zero; text.isVerticallyResizable = true; text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]; text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        text.selectedTextAttributes = [.backgroundColor: petAccent.withAlphaComponent(0.45)]
        text.placeholder = placeholder; text.setAccessibilityLabel(label)
        text.delegate = self
        text.onReturn = { [weak self] in self?.go() }
        text.onFocus = { [weak self] in self?.needsDisplay = true }
        send.action = { [weak self] in self?.go() }
        send.label = "Send"; send.off = true
        scroll.documentView = text; scroll.drawsBackground = false; scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true; scroll.scrollerStyle = .overlay; scroll.autohidesScrollers = true; scroll.scrollerKnobStyle = .light
        scroll.verticalScrollElasticity = .none
        addSubview(scroll); addSubview(send)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }

    private var line: CGFloat { ceil(text.layoutManager?.defaultLineHeight(for: islandFont(small ? 12.5 : 14.5)) ?? 18) }
    private var pad: CGFloat { small ? 7 : 13 }
    private var disc: CGFloat { small ? 22 : 30 }

    /// Places its parts for a width; the height grows with the text.
    func fit(_ w: CGFloat) -> CGFloat {
        let tw = w - pad - (small ? 5 : 4) - disc - 16
        if text.frame.width != tw { text.setFrameSize(NSSize(width: tw, height: text.frame.height)) }
        if let l = text.layoutManager, let c = text.textContainer { l.ensureLayout(for: c) }
        let used = text.layoutManager.flatMap { l in text.textContainer.map { ceil(l.usedRect(for: $0).height) } } ?? line
        let h = min(max(used, line), line * most), all = h + pad * 2
        scroll.frame = NSRect(x: pad + 4, y: pad, width: tw, height: h)
        send.frame = NSRect(x: w - disc - (all <= line + pad * 2 ? (line + pad * 2 - disc) / 2 : 7), y: all - disc - min(7, (line + pad * 2 - disc) / 2), width: disc, height: disc)
        return all
    }
    func textDidChange(_ n: Notification) {
        let empty = text.string.allSatisfy(\.isWhitespace)
        send.off = empty
        if fit(bounds.width) != bounds.height { onGrow() }
        text.scrollRangeToVisible(text.selectedRange())
        text.needsDisplay = true
    }
    private func go() {
        let t = text.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, onText(t) else { return }
        text.string = ""
        text.undoManager?.removeAllActions()            // they would refer to text that is no longer there
        textDidChange(Notification(name: NSText.didChangeNotification))
    }
    override func mouseDown(with e: NSEvent) { window?.makeFirstResponder(text) }
    override func draw(_ d: NSRect) {
        let r = bounds.insetBy(dx: 0.75, dy: 0.75), c = min(r.height / 2, small ? 13 : 22), on = window?.firstResponder === text
        let p = NSBezierPath(roundedRect: r, xRadius: c, yRadius: c)
        white(0.075).setFill(); p.fill()
        p.lineWidth = on ? 1.5 : 1; (on ? petAccent.withAlphaComponent(0.75) : white(0.13)).setStroke(); p.stroke()
    }
}

// MARK: - the conversation

final class WorkTalk: NSScrollView {
    private struct Block {
        let id: Int, who: Workspace.Who, at: Date
        var text = "", steps: [String] = [], count = 0, open = false
        var length = 0                      // in the text on show
        var cut = false                     // it is as long as it may get
        var weight: Int { who == .step ? steps.count : 1 }
    }
    private static let most = 400, longest = 40_000, all = 400_000
    private var blocks: [Block] = [], nextId = 0
    private var stepIsNews = false          // the last thing that happened was a step: its words stand beside the count
    private let text = WorkText("Conversation")
    private let page = FlippedView()
    private var folds: [Int: WorkFold] = [:]
    private var laidOut: CGFloat = 0
    var awake = false
    var follow = true                       // stay at the end while text comes in
    var onChange: () -> Void = {}
    var isEmpty: Bool { blocks.isEmpty }
    /// How much there is below what can be seen.
    var below: CGFloat { max(0, page.frame.height - contentView.bounds.maxY) }

    static let gutter: CGFloat = 26
    /// Where the words stand: in the middle, and never wider than is comfortable to read.
    static func column(_ w: CGFloat) -> (x: CGFloat, w: CGFloat) {
        let c = min(w - 50 - 30, 680)
        return (max(50, (w - c) / 2 + 10), c)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        text.gutter = WorkTalk.gutter
        text.decorate = { [weak self] in self?.marks($0) }
        page.addSubview(text)
        documentView = page
        drawsBackground = false; borderType = .noBorder
        hasVerticalScroller = true; scrollerStyle = .overlay; autohidesScrollers = true; scrollerKnobStyle = .light
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: contentView)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    private var moving = false              // Claude9 itself moves the page: that says nothing about the person
    @objc private func scrolled() { if !moving { follow = below < 24 }; onChange() }
    func toEnd() {
        follow = true; moving = true
        contentView.scroll(to: NSPoint(x: 0, y: max(0, page.frame.height - contentView.bounds.height)))
        reflectScrolledClipView(contentView); moving = false
        onChange()
    }

    // MARK: what happened

    private var turn: Int { blocks.lastIndex { $0.who == .person } ?? 0 }
    private func last(_ who: Workspace.Who) -> Int? { blocks.indices.last { $0 >= turn && blocks[$0].who == who } }

    /// All changes go through here: the text is laid out once, after the last of them.
    func edit(_ f: (WorkTalk) -> Void) {
        text.textStorage?.beginEditing()
        f(self)
        trim()
        text.textStorage?.endEditing()
        relayout()
        onChange()
    }

    func add(_ s: String, _ who: Workspace.Who, _ at: Date) {
        let news = stepIsNews
        stepIsNews = who == .step
        if who == .step {
            let s = workLine(s)
            guard !s.isEmpty else { stepIsNews = news; return }
            let i = last(.step) ?? new(.step, at)
            blocks[i].steps.append(workCut(s, 300)); blocks[i].count += 1
            paint(i); return
        }
        if news, let i = last(.step) { paint(i) }
        // An empty entry of Claude's is a beginning: its words come through `more`.
        guard who == .claude || !s.allSatisfy(\.isWhitespace) else { return }
        let i = new(who, at)
        put(s, i)
    }
    func more(_ s: String) {
        let news = stepIsNews
        if !s.allSatisfy(\.isWhitespace) { stepIsNews = false }
        if news != stepIsNews, let i = last(.step) { paint(i) }
        put(s, last(.claude) ?? new(.claude, Date()))
    }
    private func new(_ who: Workspace.Who, _ at: Date) -> Int {
        nextId += 1
        blocks.append(Block(id: nextId, who: who, at: at))
        return blocks.count - 1
    }
    private func put(_ s: String, _ i: Int) {
        guard !blocks[i].cut else { return }
        blocks[i].text += s
        if blocks[i].text.utf16.count > WorkTalk.longest {
            blocks[i].text = workCut(blocks[i].text, WorkTalk.longest) + "\n\n… (the rest is too long to keep here)"
            blocks[i].cut = true
        }
        paint(i)
    }

    /// Only the newest entries are kept. In one endless task its oldest steps go first, not what the person asked for.
    private func trim() {
        var n = blocks.reduce(0) { $0 + $1.weight }
        while blocks.count > 1 || n > WorkTalk.most, n > WorkTalk.most || (text.textStorage?.length ?? 0) > WorkTalk.all {
            if n > WorkTalk.most, blocks.filter({ $0.who == .person }).count < 2, let i = last(.step), blocks[i].steps.count > 1 {
                let extra = min(n - WorkTalk.most, blocks[i].steps.count - 1)
                blocks[i].steps.removeFirst(extra); n -= extra
                paint(i); continue
            }
            let b = blocks.removeFirst()
            n -= b.weight
            text.textStorage?.deleteCharacters(in: NSRange(location: 0, length: b.length))
            folds.removeValue(forKey: b.id)?.removeFromSuperview()
            if blocks.first?.who == .person { paint(0) }        // nothing above it now, so no gap either
        }
    }

    // MARK: how it looks

    private func style(before: CGFloat, spacing: CGFloat = 3, tail: CGFloat = 0, one: Bool = false) -> NSMutableParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.paragraphSpacingBefore = before; p.lineSpacing = spacing; p.tailIndent = tail
        if one { p.lineBreakMode = .byTruncatingTail }
        return p
    }

    private func look(_ b: Block) -> NSAttributedString {
        let s = b.text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch b.who {
        case .step:
            let a = NSMutableAttributedString(string: b.count == 1 ? "1 step" : "\(b.count) steps",
                                              attributes: [.font: islandFont(12, .medium), .foregroundColor: dim(0.62), .paragraphStyle: style(before: 10, one: true)])
            if stepIsNews, !b.open, b.id == last(.step).map({ blocks[$0].id }), let now = b.steps.last {
                a.append(NSAttributedString(string: "    " + now, attributes: [.font: islandFont(12), .foregroundColor: dim(0.5), .paragraphStyle: style(before: 10, one: true)]))
            }
            a.append(NSAttributedString(string: "\n", attributes: [.font: islandFont(12), .paragraphStyle: style(before: 10, one: true)]))
            guard b.open else { return a }
            // The same step again and again is one line.
            var i = 0, first = true
            while i < b.steps.count {
                var n = 1
                while i + n < b.steps.count, b.steps[i + n] == b.steps[i] { n += 1 }
                a.append(NSAttributedString(string: b.steps[i] + (n > 1 ? "  (\(n) times)" : "") + "\n",
                                            attributes: [.font: islandFont(12), .foregroundColor: dim(0.58), .paragraphStyle: style(before: first ? 5 : 2, spacing: 1)]))
                i += n; first = false
            }
            return a
        case .claude:
            let a = workMarkdown(s, 14, white(0.9))
            if a.length > 0 { lead(a, 10) }
            return s.isEmpty ? NSAttributedString() : a
        case .person:
            let long = s.count > 280
            return NSAttributedString(string: s + "\n", attributes: [.font: islandFont(long ? 14 : 15.5, long ? .medium : .semibold), .foregroundColor: NSColor.white,
                                                                     .paragraphStyle: style(before: 0, tail: -58)])
        case .note:
            return NSAttributedString(string: s + "\n", attributes: [.font: islandFont(12.5), .foregroundColor: dim(0.62), .paragraphStyle: style(before: 0)])
        case .error:
            return NSAttributedString(string: s + "\n", attributes: [.font: islandFont(13.5, .medium), .foregroundColor: workRed, .paragraphStyle: style(before: 0)])
        }
    }
    /// Room above the first line of an entry.
    private func lead(_ a: NSMutableAttributedString, _ gap: CGFloat) {
        let r = (a.string as NSString).paragraphRange(for: NSRange(location: 0, length: 0))
        guard r.length > 0, let p = (a.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle else { return }
        p.paragraphSpacingBefore = gap
        a.addAttribute(.paragraphStyle, value: p, range: r)
    }

    private func start(_ i: Int) -> Int { blocks[..<i].reduce(0) { $0 + $1.length } }

    /// Brings one entry up to date in the text. Only what is different is replaced, so a growing answer costs little
    /// and a selection further up stays.
    private func paint(_ i: Int) {
        guard let st = text.textStorage else { return }
        let new = NSMutableAttributedString(attributedString: look(blocks[i])), at = start(i)
        if new.length > 0, [.person, .note, .error].contains(blocks[i].who) { lead(new, blocks[i].who == .person ? (i == 0 ? 0 : 46) : 10) }
        let old = NSRange(location: at, length: blocks[i].length)
        var same = 0
        if blocks[i].who == .claude, old.length > 0, new.length > 0 {
            let s = new.string as NSString
            same = (st.string as NSString).substring(with: old).commonPrefix(with: new.string, options: .literal).utf16.count
            same = s.paragraphRange(for: NSRange(location: min(same, s.length - 1), length: 0)).location
            if same > 0 { same = s.paragraphRange(for: NSRange(location: same - 1, length: 0)).location }
        }
        st.replaceCharacters(in: NSRange(location: at + same, length: old.length - same), with: new.attributedSubstring(from: NSRange(location: same, length: new.length - same)))
        blocks[i].length = new.length
    }

    private func toggle(_ id: Int) {
        guard let i = blocks.firstIndex(where: { $0.id == id }) else { return }
        blocks[i].open.toggle()
        let stay = follow; follow = false           // the line that was clicked stays where it is
        paint(i); relayout()
        follow = stay && below < 24
        onChange()
    }

    override func layout() { super.layout(); if laidOut != contentSize.width { relayout() } }

    func relayout() {
        guard awake, contentSize.width > 100 else { return }
        let w = contentSize.width, col = WorkTalk.column(w)
        laidOut = w
        let h = text.height(at: col.w + WorkTalk.gutter)
        text.frame = NSRect(x: col.x - WorkTalk.gutter, y: 10, width: col.w + WorkTalk.gutter, height: h + 4)
        moving = true
        page.frame = NSRect(x: 0, y: 0, width: w, height: max(contentSize.height, h + 34))
        if let l = text.layoutManager, let c = text.textContainer {
            var at = 0
            for b in blocks {
                defer { at += b.length }
                guard b.who == .step, b.length > 0 else { continue }
                let f = folds[b.id] ?? {
                    let f = WorkFold(frame: .zero), id = b.id
                    f.action = { [weak self] in self?.toggle(id) }
                    page.addSubview(f); folds[id] = f
                    return f
                }()
                let line = (text.string as NSString).lineRange(for: NSRange(location: at, length: 0))
                let r = l.boundingRect(forGlyphRange: l.glyphRange(forCharacterRange: NSRange(location: at, length: line.length - 1), actualCharacterRange: nil), in: c)
                let used = l.lineFragmentUsedRect(forGlyphAt: l.glyphIndexForCharacter(at: at), effectiveRange: nil)
                f.frame = NSRect(x: text.frame.minX, y: text.frame.minY + used.maxY - 20, width: WorkTalk.gutter + min(r.width, c.size.width) + 9, height: 21)
                f.expanded = b.open
                f.label = (b.count == 1 ? "1 step" : "\(b.count) steps") + (b.open ? ", hide them" : ", show them")
            }
        }
        text.needsDisplay = true
        moving = false
        if follow { toEnd() }
    }

    private static let clock: DateFormatter = { let f = DateFormatter(); f.timeStyle = .short; f.dateStyle = .none; return f }()
    private static let day: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEEdMMM"); return f }()

    /// The signs beside the text: who speaks, when, and a line down the side of the opened steps.
    private func marks(_ dirty: NSRect) {
        guard let l = text.layoutManager, let c = text.textContainer, !blocks.isEmpty else { return }
        let seen = l.characterRange(forGlyphRange: l.glyphRange(forBoundingRect: dirty.insetBy(dx: 0, dy: -60), in: c), actualGlyphRange: nil)
        var at = 0
        var day = Date()                            // the day of the entries so far
        for b in blocks {
            defer { at += b.length }
            let other = b.who == .person && !Calendar.current.isDate(b.at, inSameDayAs: day)
            if b.who == .person { day = b.at }
            guard b.length > 0, at <= NSMaxRange(seen), at + b.length >= seen.location else { continue }
            let g = l.glyphIndexForCharacter(at: at)
            let frame = l.lineFragmentRect(forGlyphAt: g, effectiveRange: nil), used = l.lineFragmentUsedRect(forGlyphAt: g, effectiveRange: nil)
            let base = frame.minY + l.location(forGlyphAt: g).y
            switch b.who {
            case .person:
                place(workSymbol("chevron.right", 11, petAccent, .heavy), NSPoint(x: 10.5, y: base - 5.5))
                write(WorkTalk.clock.string(from: b.at), islandFont(11), dim(0.5), NSRect(x: text.bounds.width - 70, y: base - 11, width: 70, height: 14), .right)
                if at > 0 { white(0.09).setFill(); NSRect(x: WorkTalk.gutter, y: used.maxY - used.height - 24, width: c.size.width, height: 1).fill() }
                if other, at > 0 {
                    let s = WorkTalk.day.string(from: b.at), f = islandFont(11, .medium), w = wide(s, f) + 20, y = used.maxY - used.height - 24
                    workBack.setFill(); NSRect(x: WorkTalk.gutter + (c.size.width - w) / 2, y: y - 2, width: w, height: 5).fill()
                    write(s, f, dim(0.58), NSRect(x: WorkTalk.gutter + (c.size.width - w) / 2, y: y - 7, width: w, height: 14), .center)
                }
            case .error: place(workSymbol("exclamationmark.circle.fill", 12.5, workBack, .bold, on: workRed), NSPoint(x: 10.5, y: base - 4.5))
            case .step where b.open:
                let e = l.lineFragmentUsedRect(forGlyphAt: l.glyphIndexForCharacter(at: at + b.length - 1), effectiveRange: nil)
                white(0.16).setFill(); NSBezierPath(roundedRect: NSRect(x: 10, y: used.maxY + 6, width: 1.5, height: max(0, e.maxY - used.maxY - 8)), xRadius: 0.75, yRadius: 0.75).fill()
            default: break
            }
        }
    }

    /// For the tests: the text on show, and the entries that are kept.
    var shown: String { text.string }
    var kept: Int { blocks.reduce(0) { $0 + $1.weight } }
    var foldViews: [WorkPress] { blocks.compactMap { folds[$0.id] } }
    var textView: NSTextView { text }
}

// MARK: - what Claude sees

final class WorkLive: NSView {
    private let shot = CALayer()
    private let words = islandLabel(12, .regular, 0.66, lines: 3)
    private let mark = WorkMark()
    var awake = false { didSet { refresh() } }
    var image: CGImage? { didSet { refresh() } }
    /// Stopped or locked, nothing is shown, whatever was sent last. Out of sight nothing stays on the glass either, or the
    /// window would come back with an old picture.
    private(set) var on = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor; layer?.cornerRadius = 13; layer?.cornerCurve = .continuous; layer?.masksToBounds = true
        layer?.borderWidth = 1; layer?.borderColor = white(0.12).cgColor
        let host = HostView(frame: bounds); host.autoresizingMask = [.width, .height]
        shot.contentsGravity = .resizeAspect; shot.minificationFilter = .trilinear
        host.layer?.addSublayer(shot)
        words.alignment = .center
        addSubview(host); addSubview(words); addSubview(mark)
        setAccessibilityElement(true); setAccessibilityRole(.image)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true); shot.frame = bounds; CATransaction.commit()
        let w = min(bounds.width - 40, 240), h = fitHeight(words, w)
        words.frame = NSRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2 + 24, width: w, height: h)
        mark.frame = NSRect(x: 9, y: 9, width: mark.on ? 49 : 43, height: 20)
    }
    func refresh() {
        if image != nil, Safety.shared.stopped || ScreenLock.blocked { image = nil; return }      // (which comes back here)
        on = awake && image != nil
        CATransaction.begin(); CATransaction.setDisableActions(true); shot.contents = on ? image : nil; CATransaction.commit()
        words.isHidden = on
        words.stringValue = "When Claude looks at your screen, you see here what it sees."
        if mark.on != on { mark.on = on }
        setAccessibilityLabel(on ? "Live view of the screen, as Claude sees it" : "Live view, off. " + words.stringValue)
        needsLayout = true; needsDisplay = true
    }
    override func draw(_ d: NSRect) {
        if !on { place(workSymbol("eye.slash", 21, dim(0.42), .medium), NSPoint(x: bounds.midX, y: bounds.midY - 14)) }
    }
}
private final class WorkMark: NSView {
    var on = false { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func isAccessibilityElement() -> Bool { false }
    override func draw(_ d: NSRect) {
        (on ? NSColor.black.withAlphaComponent(0.72) : white(0.12)).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
        (on ? petAccent : white(0.45)).setFill()
        NSBezierPath(ovalIn: NSRect(x: 8, y: bounds.midY - 3.5, width: 7, height: 7)).fill()
        write(on ? "Live" : "Off", islandFont(11, .semibold), dim(on ? 1 : 0.7), NSRect(x: 20, y: bounds.midY - 7, width: 40, height: 14))
    }
}

// MARK: - the jobs

private func running(_ s: Jobs.State) -> Bool { s == .starting || s == .working }

/// The part of a job that is always on show. A click opens the rest.
final class WorkJobHead: WorkPress {
    var job: Jobs.Job { didSet { refresh() } }
    var stopping = false { didSet { if stopping != oldValue { refresh() } } }
    init(_ j: Jobs.Job) { job = j; super.init(frame: .zero); expanded = false; refresh() }
    required init?(coder: NSCoder) { fatalError("not used") }

    private var parts: [Int] { job.steps.map { min(max($0.state, 0), 2) } }
    private var showsSteps: Bool { running(job.state) && !job.steps.isEmpty }
    var height: CGFloat { showsSteps ? 66 : 54 }

    /// What it is doing, or how it ended.
    static func line(_ j: Jobs.Job) -> String {
        switch j.state {
        case .starting: return j.doing.isEmpty ? "Getting started" : workLine(j.doing)
        case .working: return j.doing.isEmpty ? "Working" : workLine(j.doing)
        case .done: return "Done" + (j.files.isEmpty ? "" : ", " + (j.files.count == 1 ? "1 file" : "\(j.files.count) files"))
        case .failed(let why): return why.isEmpty ? "It didn’t work" : "It didn’t work: " + workLine(why)
        case .stopped: return "Stopped"
        }
    }
    private var secs: Int { max(0, Int((job.endedAt ?? Date()).timeIntervalSince(job.startedAt))) }
    private var clock: String {
        let s = secs
        return s < 60 ? "\(s) s" : s < 3600 ? "\(s / 60):" + String(format: "%02d", s % 60) : "\(s / 3600) h \(s / 60 % 60) min"
    }
    private func refresh() {
        let n = parts.filter { $0 == 2 }.count, t = secs < 60 ? secs : secs / 60, unit = secs < 60 ? "second" : "minute"
        label = [workLine(job.title), stopping ? "Stopping" : WorkJobHead.line(job), showsSteps ? "\(n) of \(parts.count) steps done" : nil,
                 t == 1 ? "1 \(unit)" : "\(t) \(unit)s"].compactMap { $0 }.joined(separator: ", ")
        toolTip = workLine(job.title)
        needsDisplay = true
    }
    override func accessibilityLabel() -> String? { refresh(); return label }        // with the time as it is now
    /// Once a second while it runs: only the time is drawn again.
    func tick() { setNeedsDisplay(NSRect(x: bounds.width - 110, y: 8, width: 110, height: 22)) }

    override func draw(_ d: NSRect) {
        let w = bounds.width
        if hot || down { white(0.04).setFill(); NSBezierPath(roundedRect: bounds, xRadius: 13, yRadius: 13).fill() }
        let dot = NSPoint(x: 19, y: 20)
        switch job.state {
        case .starting, .working:
            petAccent.withAlphaComponent(0.28).setFill(); NSBezierPath(ovalIn: NSRect(x: dot.x - 7, y: dot.y - 7, width: 14, height: 14)).fill()
            petAccent.setFill(); NSBezierPath(ovalIn: NSRect(x: dot.x - 3.5, y: dot.y - 3.5, width: 7, height: 7)).fill()
        case .done: place(workSymbol("checkmark.circle.fill", 13.5, workBack, .bold, on: workGreen), dot)
        case .failed: place(workSymbol("xmark.circle.fill", 13.5, workBack, .bold, on: workRed), dot)
        case .stopped: place(workSymbol("stop.circle.fill", 13.5, workBack, .bold, on: white(0.6)), dot)
        }
        let digits = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular), time = clock, tw = wide(time, digits)
        place(workSymbol(expanded == true ? "chevron.down" : "chevron.right", 8.5, dim(hot ? 0.9 : 0.5), .bold), NSPoint(x: w - 16, y: dot.y))
        write(time, digits, dim(0.6), NSRect(x: w - 28 - tw, y: 13, width: tw + 2, height: 14))
        write(workLine(job.title), islandFont(13, .semibold), white(0.96), NSRect(x: 34, y: 11.5, width: w - 34 - 28 - tw - 8, height: 18))
        var bad = false
        if case .failed = job.state { bad = true }
        write(stopping && running(job.state) ? "Stopping" : WorkJobHead.line(job), islandFont(12), bad ? workRed : dim(0.7), NSRect(x: 34, y: 30, width: w - 34 - 14, height: 16))
        if showsSteps {
            // One piece per step; with very many of them one bar.
            let n = parts.count, y: CGFloat = 53, x0: CGFloat = 34, all = w - x0 - 14
            if n <= 24 {
                let gap: CGFloat = 3, sw = (all - gap * CGFloat(n - 1)) / CGFloat(n)
                for (i, p) in parts.enumerated() {
                    (p == 2 ? petAccent : p == 1 ? petAccent.withAlphaComponent(0.45) : white(0.14)).setFill()
                    NSBezierPath(roundedRect: NSRect(x: x0 + CGFloat(i) * (sw + gap), y: y, width: sw, height: 3), xRadius: 1.5, yRadius: 1.5).fill()
                }
            } else {
                white(0.14).setFill(); NSBezierPath(roundedRect: NSRect(x: x0, y: y, width: all, height: 3), xRadius: 1.5, yRadius: 1.5).fill()
                petAccent.setFill(); NSBezierPath(roundedRect: NSRect(x: x0, y: y, width: all * CGFloat(parts.filter { $0 == 2 }.count) / CGFloat(n), height: 3), xRadius: 1.5, yRadius: 1.5).fill()
            }
        }
        drawRing(bounds, 13)
    }
}

private final class WorkFile: WorkPress {
    let path: String
    init(_ p: String) {
        path = p; super.init(frame: .zero)
        label = "Show \(workLine(p)) in the Finder"; toolTip = workLine(p)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func draw(_ d: NSRect) {
        if hot || down { white(down ? 0.14 : 0.08).setFill(); NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill() }
        let p = workLine(path) as NSString, name = p.lastPathComponent, dir = p.deletingLastPathComponent, f = islandFont(12)
        place(workSymbol("doc", 10, dim(0.55), .medium), NSPoint(x: 11, y: bounds.midY))
        let nw = min(wide(name, f) + 1, bounds.width - 30)
        write(name, f, white(hot ? 1 : 0.86), NSRect(x: 23, y: bounds.midY - 8, width: nw, height: 16))
        if !dir.isEmpty, bounds.width - 23 - nw > 46 { write(dir, islandFont(11), dim(0.5), NSRect(x: 23 + nw + 7, y: bounds.midY - 7, width: bounds.width - 23 - nw - 13, height: 14)) }
        drawRing(bounds, 6)
    }
}

final class WorkJobRow: NSView {
    let head: WorkJobHead
    private(set) var open = false
    private var job: Jobs.Job { head.job }
    private let list = WorkText("Steps"), report = WorkText("Report")
    private var files: [WorkFile] = [], shownFiles: [String] = [], allFiles = false
    private let more = WorkButton("", nil, .quiet) {}
    let tell: WorkField
    let stop = WorkButton("Stop", "stop.fill") {}, folder = WorkButton("Show folder", "folder", .quiet) {}
    var onFile: (URL) -> Void = { _ in }
    var onSize: () -> Void = {}

    init(_ j: Jobs.Job) {
        head = WorkJobHead(j)
        tell = WorkField("Tell it more", "More instructions for \(workLine(j.title))", small: true, lines: 4)
        super.init(frame: .zero)
        head.action = { [weak self] in
            guard let s = self else { return }
            s.setOpen(!s.open)
            s.scrollToVisible(NSRect(x: 0, y: 0, width: 1, height: min(s.bounds.height, s.enclosingScrollView?.contentSize.height ?? 0)))
        }
        more.action = { [weak self] in self?.allFiles.toggle(); self?.refresh(); self?.onSize() }
        folder.action = { [weak self] in guard let s = self else { return }; s.onFile(s.job.folder) }
        folder.label = "Show the folder of this job in the Finder"
        tell.onGrow = { [weak self] in self?.onSize() }
        addSubview(head)
        for v in [list, report, more, tell, stop, folder] as [NSView] { v.isHidden = true; addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override func draw(_ d: NSRect) {
        white(0.06).setFill(); NSBezierPath(roundedRect: bounds, xRadius: 13, yRadius: 13).fill()
    }

    func setOpen(_ on: Bool) {
        guard on != open else { return }
        // The keyboard does not stay on something that is no longer there.
        if !on, let f = window?.firstResponder as? NSView, f.isDescendant(of: self) { window?.makeFirstResponder(head) }
        open = on; head.expanded = on
        refresh(); onSize()
    }

    /// Brings the opened part up to date. What has not changed keeps its place and its selection.
    func refresh() {
        guard open else { files.forEach { $0.isHidden = true }; [list, report, more, tell, stop, folder].forEach { $0.isHidden = true }; return }
        let a = NSMutableAttributedString()
        for s in job.steps {
            let p = NSMutableParagraphStyle(); p.headIndent = 17; p.tabStops = [NSTextTab(textAlignment: .left, location: 17)]; p.paragraphSpacing = 3
            let mark = s.state >= 2 ? "✓" : s.state == 1 ? "›" : "·"
            a.append(NSAttributedString(string: mark + "\t", attributes: [.font: islandFont(12, .bold), .foregroundColor: s.state == 0 ? dim(0.5) : petAccent, .paragraphStyle: p]))
            a.append(NSAttributedString(string: workLine(s.text) + "\n", attributes: [.font: islandFont(12, s.state == 1 ? .semibold : .regular),
                                                                                       .foregroundColor: s.state == 1 ? white(0.96) : dim(0.62), .paragraphStyle: p]))
        }
        list.set(a); list.isHidden = a.length == 0
        var words = running(job.state) ? job.said : job.result ?? job.said
        if case .failed(let why) = job.state { words = why + "\n\n" + words }        // the line above has no room for a long reason
        words = workPlain(words).trimmingCharacters(in: .whitespacesAndNewlines)
        report.set(words.isEmpty ? NSAttributedString() : workMarkdown(words.utf16.count > 12_000 ? workCut(words, 12_000) + " …" : words, 12.5, white(running(job.state) ? 0.76 : 0.9)))
        report.isHidden = words.isEmpty
        let few = 5, want = Array(job.files.prefix(allFiles ? 200 : few))
        if want != shownFiles {
            let had = (window?.firstResponder as? WorkFile).flatMap { f in files.contains(f) ? f.path : nil }
            files.forEach { $0.removeFromSuperview() }
            shownFiles = want
            files = want.map { p in
                let f = WorkFile(p)
                f.action = { [weak self] in guard let s = self else { return }; s.onFile(s.job.folder.appendingPathComponent(p)) }
                addSubview(f, positioned: .below, relativeTo: more); return f
            }
            if let had { window?.makeFirstResponder(files.first { $0.path == had } ?? head) }
        }
        files.forEach { $0.isHidden = false }
        more.isHidden = job.files.count <= few
        more.title = allFiles ? "Show fewer" : "Show all \(job.files.count) files"; more.label = more.title
        tell.isHidden = false; stop.isHidden = !running(job.state); folder.isHidden = false
        stop.off = head.stopping
        stop.title = head.stopping ? "Stopping" : "Stop"; stop.label = stop.title + " " + workLine(job.title)
        tell.text.placeholder = running(job.state) ? "Tell it more" : "Ask it to go on"
    }

    func fit(_ w: CGFloat) -> CGFloat {
        head.frame = NSRect(x: 0, y: 0, width: w, height: head.height)
        guard open else { return head.height }
        let x: CGFloat = 14, iw = w - x * 2
        // Stop comes first, so that it never has to be looked for below a long report.
        var y = head.height + 2, bx: CGFloat = 34
        if !stop.isHidden { stop.frame = NSRect(x: bx, y: y, width: stop.width, height: 26); bx += stop.width + 6 } else { bx -= 7 }
        folder.frame = NSRect(x: bx, y: y, width: folder.width, height: 26); y += 26 + 12
        for t in [list, report] where !t.isHidden {
            let h = t.height(at: iw)
            t.frame = NSRect(x: x, y: y, width: iw, height: h + 6); y += h + 12
        }
        if !files.isEmpty {
            for f in files { f.frame = NSRect(x: x - 5, y: y, width: iw + 10, height: 23); y += 23 }
            if !more.isHidden { more.frame = NSRect(x: x - 3, y: y + 1, width: more.width, height: 22); y += 24 }
            y += 8
        }
        let th = tell.fit(iw)
        tell.frame = NSRect(x: x, y: y, width: iw, height: th)
        return y + th + 14
    }
}

final class WorkJobs: NSView {
    private(set) var rows: [Int: WorkJobRow] = [:]
    private(set) var order: [Int] = []
    private let scroll = NSScrollView(), page = FlippedView()
    private let title = islandLabel(13, .semibold, 0.96), count = islandLabel(11.5, .regular, 0.62), empty = islandLabel(12, .regular, 0.66, lines: 5)
    private var stale: Set<Int> = []
    var awake = false { didSet { if awake, !oldValue { catchUp() } } }
    var onStop: (Int) -> Bool = { _ in false }, onTell: (Int, String) -> Bool = { _, _ in false }, onFile: (URL) -> Void = { _ in }
    var onRunning: () -> Void = {}
    var anyRunning: Bool { rows.values.contains { running($0.head.job.state) } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        title.stringValue = "Jobs"; count.alignment = .right
        empty.stringValue = "Bigger work, like building a website, runs here on the side while you keep using your Mac."
        scroll.documentView = page; scroll.drawsBackground = false; scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true; scroll.scrollerStyle = .overlay; scroll.autohidesScrollers = true; scroll.scrollerKnobStyle = .light
        scroll.wantsLayer = true; scroll.layer?.cornerRadius = 13; scroll.layer?.masksToBounds = true
        for v in [title, count, scroll, empty] as [NSView] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }

    /// The person wants it to be forgotten: its row goes too.
    private func forget(_ id: Int) {
        rows.removeValue(forKey: id)?.removeFromSuperview(); order.removeAll { $0 == id }; stale.remove(id)
        place(); onRunning()
    }
    /// True when it has just ended.
    func changed(_ j: Jobs.Job) -> Bool {
        if j.brief.isEmpty, j.title == "Forgotten" { forget(j.id); return false }
        let was = rows[j.id]?.head.job.state
        if let r = rows[j.id] {
            r.head.job = j
            if !running(j.state) { r.head.stopping = false }
        } else {
            let r = WorkJobRow(j), id = j.id
            r.onSize = { [weak self] in self?.place() }
            r.onFile = { [weak self] in self?.onFile($0) }
            r.stop.action = { [weak self, weak r] in
                guard let r, !r.head.stopping, self?.onStop(id) == true, running(r.head.job.state) else { return }
                r.head.stopping = true; r.refresh()
                // When nothing came of it, it can be pressed again.
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak r] in if let r, r.head.stopping { r.head.stopping = false; r.refresh() } }
            }
            r.tell.onText = { [weak self, weak r] in
                guard self?.onTell(id, $0) == true else { return false }
                r?.head.stopping = false; r?.refresh()          // it goes on
                return true
            }
            rows[id] = r; page.addSubview(r)
            order = rows.keys.sorted { a, b in
                let x = rows[a]!.head.job.startedAt, y = rows[b]!.head.job.startedAt
                return x == y ? a > b : x > y
            }
            // The oldest finished ones go when there are very many.
            while order.count > 60, let old = order.last(where: { !running(rows[$0]!.head.job.state) }) {
                rows.removeValue(forKey: old)?.removeFromSuperview(); order.removeAll { $0 == old }
            }
        }
        stale.insert(j.id)
        if awake { catchUp() }
        onRunning()
        return was.map(running) == true && !running(j.state)
    }
    private func catchUp() {
        for id in stale { rows[id]?.refresh() }
        stale = []
        place()
    }
    func tick() { for r in rows.values where running(r.head.job.state) { r.head.tick() } }

    override func layout() { super.layout(); place() }
    private func place() {
        guard awake, bounds.width > 60 else { return }
        let w = bounds.width, n = rows.values.filter { running($0.head.job.state) }.count
        title.frame = NSRect(x: 4, y: 0, width: 80, height: 18)
        count.stringValue = n > 0 ? "\(n) working" : ""
        count.frame = NSRect(x: w - 124, y: 1, width: 120, height: 16)
        empty.isHidden = !rows.isEmpty; scroll.isHidden = rows.isEmpty
        empty.frame = NSRect(x: 4, y: 25, width: w - 8, height: fitHeight(empty, w - 8))
        scroll.frame = NSRect(x: 0, y: 27, width: w, height: max(0, bounds.height - 27))
        var y: CGFloat = 0
        for id in order {
            guard let r = rows[id] else { continue }
            let h = r.fit(w)
            if r.frame != NSRect(x: 0, y: y, width: w, height: h) { r.frame = NSRect(x: 0, y: y, width: w, height: h); r.needsDisplay = true }
            y += h + 7
        }
        page.frame = NSRect(x: 0, y: 0, width: w, height: max(y + 6, 1))
    }
}

// MARK: - all of it together

/// Text that scrolls away does not end at a hard edge.
private final class WorkFade: NSView {
    private let up: Bool
    init(up: Bool) { self.up = up; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func draw(_ d: NSRect) { NSGradient(starting: workBack, ending: workBack.withAlphaComponent(0))?.draw(in: bounds, angle: up ? -90 : 90) }
}

final class WorkRoot: NSView {
    let talk = WorkTalk(frame: .zero), live = WorkLive(frame: .zero), jobs = WorkJobs(frame: .zero)
    let field = WorkField("What should Claude do?", "Message for Claude", small: false, lines: 6)
    let down = WorkButton("", "arrow.down", .float) {}
    private let fade = WorkFade(up: false), foot = WorkFade(up: true), name = islandLabel(12.5, .semibold, 0.62)
    private let hello = NSView(), host = HostView(), pet = PetLayer()
    private let hi = islandLabel(20, .semibold, 0.96), how = islandLabel(13.5, .regular, 0.7, lines: 4)
    private var side = NSRect.zero, timer: Timer?, awake = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true; layer?.backgroundColor = workBack.cgColor
        name.stringValue = "Claude9"; name.alignment = .center
        hi.stringValue = "Hi, I’m Nine"; hi.alignment = .center
        how.stringValue = "Tell me what you need, in your own words. Claude’s answers and steps show up here."; how.alignment = .center
        down.label = "Go to the newest"; down.tip = true
        down.action = { [weak self] in self?.talk.toEnd() }
        field.onGrow = { [weak self] in self?.needsLayout = true; self?.layoutSubtreeIfNeeded() }
        jobs.onRunning = { [weak self] in self?.tickIfNeeded() }
        host.layer?.addSublayer(pet)
        for v in [host, hi, how] as [NSView] { hello.addSubview(v) }
        for v in [talk, hello, fade, foot, name, field, down, live, jobs] as [NSView] { addSubview(v) }
        talkChanged()
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }

    override func draw(_ d: NSRect) {
        white(0.045).setFill(); NSBezierPath(roundedRect: side, xRadius: 18, yRadius: 18).fill()
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        let sw = min(max((w / 3).rounded(), 272), 420), left = w - sw - 10
        side = NSRect(x: left, y: 10, width: sw, height: h - 20)
        let iw = sw - 24
        live.frame = NSRect(x: left + 12, y: 22, width: iw, height: (iw / 1.6).rounded())
        jobs.frame = NSRect(x: left + 12, y: live.frame.maxY + 16, width: iw, height: max(0, side.maxY - live.frame.maxY - 16 - 8))
        name.frame = NSRect(x: 90, y: 12, width: max(0, left - 180), height: 17)
        let col = WorkTalk.column(left), fx = col.x - WorkTalk.gutter, fw = col.w + WorkTalk.gutter + 6, fh = field.fit(fw)
        field.frame = NSRect(x: fx, y: h - 18 - fh, width: fw, height: fh); field.needsDisplay = true
        talk.frame = NSRect(x: 0, y: 38, width: left, height: max(0, field.frame.minY - 38 - 8))
        fade.frame = NSRect(x: 0, y: 38, width: left - 14, height: 14)
        foot.frame = NSRect(x: 0, y: talk.frame.maxY - 18, width: left - 14, height: 18)
        down.frame = NSRect(x: field.frame.midX - 15, y: field.frame.minY - 46, width: 30, height: 30)
        talk.layoutSubtreeIfNeeded()
        if talk.follow { talk.toEnd() }

        hello.frame = talk.frame
        let hw = min(left - 60, 380), ph: CGFloat = 92, th = fitHeight(how, hw), all = ph + 14 + 26 + 6 + th
        let y = max(0, (hello.bounds.height - all) / 2 - 6), top = hello.bounds.height - y      // `hello` counts from below
        host.frame = NSRect(x: (left - ph) / 2, y: top - ph, width: ph, height: ph)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        pet.setSide(ph, backing: window?.backingScaleFactor ?? 2)
        pet.position = CGPoint(x: ph / 2 + 2, y: ph / 2); pet.transform = CATransform3DMakeScale(ph / 100, ph / 100, 1)
        CATransaction.commit()
        hi.frame = NSRect(x: 0, y: top - ph - 14 - 26, width: left, height: 26)
        how.frame = NSRect(x: (left - hw) / 2, y: top - all, width: hw, height: th)
        needsDisplay = true
    }

    func talkChanged() {
        if hello.isHidden == talk.isEmpty { hello.isHidden = !talk.isEmpty }
        let far = !talk.follow && talk.below > 40
        if down.isHidden == far { down.isHidden = !far }
        let cut = talk.contentView.bounds.minY < 4
        if fade.isHidden != cut { fade.isHidden = cut }
        let end = talk.below < 4
        if foot.isHidden != end { foot.isHidden = end }
    }

    /// Nine says hello when the window opens and there is nothing else to see.
    func greet() { if talk.isEmpty { pet.hop(9); pet.blink() } }

    /// Whether anybody can see it. If not, nothing is laid out or drawn, and no clock runs.
    func wake(_ on: Bool) {
        guard on != awake else { return }
        awake = on
        talk.awake = on; live.awake = on; jobs.awake = on
        if on { talk.relayout(); talkChanged(); needsLayout = true } else { pet.freeze() }
        tickIfNeeded()
    }

    /// One look a second, and only while something changes by itself: a job's time, or a live picture that has to go
    /// when Claude9 is stopped or the screen is locked.
    func tickIfNeeded() {
        let need = awake && (jobs.anyRunning || live.on)
        if need, timer == nil {
            let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
            t.tolerance = 0.15
            RunLoop.main.add(t, forMode: .common); timer = t
        } else if !need, let t = timer { t.invalidate(); timer = nil }
    }
    var ticking: Bool { timer != nil }
    private func tick() {
        jobs.tick()
        if live.on, Safety.shared.stopped || ScreenLock.blocked { live.refresh(); tickIfNeeded() }
    }
}
