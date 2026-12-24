import AppKit
import Carbon.HIToolbox
import QuartzCore

// The parts the island is made of: its shape, its window, its buttons, and one card for each thing it can show.

/// Where the notch is on a screen, or where one would be.
/// Test copies only: everything of theirs stands far outside the screen and never takes the person's keyboard.
let offStage = testMode && testSwitch("CLAUDE9_STAGE") == "off"
/// Where a window of such a copy really stands. What the app reckons with stays the same.
func onStage(_ r: NSRect) -> NSRect { offStage && r.minX > -15_000 ? r.offsetBy(dx: -30_000, dy: 0) : r }
/// Opens a page, a file or a pane of System Settings: not for such a copy.
@discardableResult func openForThem(_ u: URL) -> Bool { offStage || NSWorkspace.shared.open(u) }
/// For pictures: windows come up behind all others and never take the keyboard.
var backstage = false

struct NotchPlace: Equatable {
    let frame: CGRect           // the whole screen, in AppKit's coordinates (y up)
    let mid: CGFloat            // the middle of the notch
    let width: CGFloat          // 0: this screen has no notch
    let height: CGFloat         // of the notch, or of the menu bar
    let scale: CGFloat
    let bar: Bool               // a menu bar stands there all the time (beside a notch always)
    var real: Bool { width > 0 }

    init(_ s: NSScreen) {
        let aside: CGFloat = offStage ? -30_000 : 0
        frame = s.frame.offsetBy(dx: aside, dy: 0); scale = s.backingScaleFactor
        if s.safeAreaInsets.top > 0, !NotchPlace.pretendsNone, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea, l.width + r.width < s.frame.width - 20 {
            width = s.frame.width - l.width - r.width
            mid = s.frame.minX + l.width + width / 2 + aside
            height = s.safeAreaInsets.top; bar = true
        } else {
            width = 0; mid = s.frame.midX + aside
            let b = s.frame.maxY - s.visibleFrame.maxY
            height = min(max(b, 22), 28); bar = b > 5
        }
    }

    /// Nowhere: the Mac has no display at the moment.
    static let nowhere = NotchPlace(frame: .zero, mid: 0, width: 0, height: 24, scale: 2)
    private init(frame: CGRect, mid: CGFloat, width: CGFloat, height: CGFloat, scale: CGFloat) {
        self.frame = frame; self.mid = mid; self.width = width; self.height = height; self.scale = scale; bar = false
    }

    /// (A test run can look at how it is on a display without a notch.)
    private static let pretendsNone = testMode && testSwitch("CLAUDE9_NOTCH") == "none"
    static var home: NSScreen? { NSScreen.screens.first { NotchPlace($0).real } ?? NSScreen.screens.first }
    static var underPointer: NSScreen? { NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } }
}

/// The black shape: it hangs from the top edge, its upper corners flare outwards like the notch's own.
/// Always the same curves, so any size can turn into any other.
func islandPath(from l: CGFloat, to r: CGFloat, height h: CGFloat, flare t: CGFloat, round b: CGFloat) -> CGPath {
    let p = CGMutablePath(), k: CGFloat = 0.5523
    p.move(to: pt(l - t, 0))
    p.addCurve(to: pt(l, t), control1: pt(l - t + t * k, 0), control2: pt(l, t - t * k))
    p.addLine(to: pt(l, h - b))
    p.addCurve(to: pt(l + b, h), control1: pt(l, h - b + b * k), control2: pt(l + b - b * k, h))
    p.addLine(to: pt(r - b, h))
    p.addCurve(to: pt(r, h - b), control1: pt(r - b + b * k, h), control2: pt(r, h - b + b * k))
    p.addLine(to: pt(r, t))
    p.addCurve(to: pt(r + t, 0), control1: pt(r, t - t * k), control2: pt(r + t - t * k, 0))
    p.closeSubpath()
    return p
}

/// A window that reaches up over the menu bar and takes the keyboard only while a command is being typed,
/// without ever making Claude9 the active app.
final class IslandPanel: NSPanel {
    var wantsKey = false
    var onEscape: () -> Void = {}
    override var canBecomeKey: Bool { wantsKey }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
    override func cancelOperation(_ sender: Any?) { onEscape() }

    // A test copy (`offStage`) stands outside the screen, and only believes that it has the keyboard.
    private static weak var believed: IslandPanel?
    override func setFrame(_ r: NSRect, display d: Bool) { super.setFrame(onStage(r), display: d) }
    override func setFrameOrigin(_ p: NSPoint) { super.setFrameOrigin(onStage(NSRect(origin: p, size: frame.size)).origin) }
    override func orderFrontRegardless() {
        if offStage { super.setFrame(onStage(frame), display: false) }
        super.orderFrontRegardless()
    }
    override var isKeyWindow: Bool { offStage ? IslandPanel.believed === self : super.isKeyWindow }
    override func makeKey() {
        guard offStage else { super.makeKey(); return }
        guard canBecomeKey, IslandPanel.believed !== self else { return }
        let old = IslandPanel.believed
        IslandPanel.believed = self
        if let old { NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: old) }
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: self)
    }
    override func makeKeyAndOrderFront(_ s: Any?) {
        guard offStage else { super.makeKeyAndOrderFront(s); return }
        orderFrontRegardless(); makeKey()
    }
    override func orderOut(_ s: Any?) {
        super.orderOut(s)
        guard offStage, IslandPanel.believed === self else { return }
        IslandPanel.believed = nil
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: self)
    }

    init(size: CGSize) {
        super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        hidesOnDeactivate = false; canHide = false; isMovable = false; animationBehavior = .none
        appearance = NSAppearance(named: .darkAqua)
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        allowsToolTipsWhenApplicationIsInactive = true
        title = "Claude9"
    }
}

// MARK: - small parts

func islandFont(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
    let f = NSFont.systemFont(ofSize: size, weight: weight)
    return f.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? f
}
private func white(_ a: CGFloat) -> NSColor { NSColor.white.withAlphaComponent(a) }

func islandLabel(_ size: CGFloat, _ weight: NSFont.Weight = .regular, _ alpha: CGFloat = 1, lines: Int = 1) -> NSTextField {
    let l = lines == 1 ? NSTextField(labelWithString: "") : NSTextField(wrappingLabelWithString: "")
    l.font = islandFont(size, weight); l.textColor = white(ink(alpha)); l.isSelectable = false
    l.maximumNumberOfLines = lines
    if lines == 1 { l.lineBreakMode = .byTruncatingTail } else { l.lineBreakMode = .byWordWrapping; l.cell?.truncatesLastVisibleLine = true }
    return l
}
/// The height a label's text needs at a width.
func fitHeight(_ l: NSTextField, _ w: CGFloat) -> CGFloat {
    l.stringValue.isEmpty ? 0 : ceil(l.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: w, height: 10_000)).height ?? 0)
}
/// The newest words of a text that is still growing: as many from its end as have room. `ruler`: a label with the same
/// font as the one they go into, but without a limit to its lines.
private func newest(_ s: String, _ w: CGFloat, _ h: CGFloat, _ ruler: NSTextField) -> String {
    let all = Array(s.suffix(500).trimmingCharacters(in: .whitespacesAndNewlines)), cut = s.count > 500      // no card has room for more
    func from(_ i: Int) -> String { (i > 0 || cut ? "…" : "") + String(all[i...]) }
    func fits(_ i: Int) -> Bool { ruler.stringValue = from(i); return fitHeight(ruler, w) <= h }
    if all.isEmpty || fits(0) { return from(0) }
    var no = 0, yes = all.count
    while yes - no > 1 { let m = (no + yes) / 2; if fits(m) { yes = m } else { no = m } }
    // On to the next whole word. Chinese, for one, has no spaces: there a character is as good.
    if let gap = all[yes...].prefix(20).firstIndex(where: \.isWhitespace), gap + 1 < all.count { yes = gap + 1 }
    return from(yes)
}

/// Every character that draws nothing or turns the text around, written out as ‹U+202E›: whoever answers a question must
/// read what will really be typed. (A joiner inside an emoji or a word of another script belongs there.)
func inSight(_ s: String) -> String {
    let blank: Set<UInt32> = [0x7F, 0x85, 0x034F, 0x115F, 0x1160, 0x2028, 0x2029, 0x2800, 0x3164, 0xFFA0]
    var out = String.UnicodeScalarView(), last: Unicode.Scalar = " "
    for c in s.unicodeScalars {
        let joins = (c.value == 0x200C || c.value == 0x200D) && last.value >= 0x590
        let hidden = c.properties.generalCategory == .format && !joins || blank.contains(c.value) || (c.value < 0x20 && c != "\n" && c != "\t")
        if hidden { out.append(contentsOf: "‹U+\(String(c.value, radix: 16, uppercase: true))›".unicodeScalars) } else { out.append(c) }
        last = c
    }
    return String(out)
}

/// The program that made an input event, or nil when it was the person: what comes from a mouse, trackpad or keyboard
/// carries no process number. macOS's own helpers that pass a person's input on (Screen Sharing, Universal Control, the
/// on-screen keyboard and pointer) count as the person.
func programBehind(_ e: NSEvent) -> String? {
    if testMode, pressedByTest { return nil }
    guard let c = e.cgEvent else { return nil }             // not an input event at all
    let pid = pid_t(truncatingIfNeeded: c.getIntegerValueField(.eventSourceUnixProcessID))
    // An event can claim to come from hardware. When it really does, macOS has just counted a press there.
    if pid == 0 { return Activity.pressAge < 1 ? nil : "a program" }
    if pid == getpid() { return "Claude9" }
    var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return "a program" }
    let path = String(cString: buf)
    let helpers = ["RemoteManagement/", "UniversalControl.app/", "UniversalAccessControl.app/", "VoiceOver.app/", "AccessibilityUIServer.app/",
                   "KeyboardAccessAgent.app/", "Dwell Control.app/"].map { "/System/Library/CoreServices/" + $0 }
        + ["/System/Library/Input Methods/Assistive Control.app/"]
    if helpers.contains(where: path.hasPrefix) { return nil }
    return clean((path as NSString).lastPathComponent, 30)
}
/// Test runs only (main thread): what is pressed right now stands for the person's own press.
var pressedByTest = false
/// A pointer or key event that Claude9 has made itself: each of them carries its mark.
func madeHere(_ e: NSEvent) -> Bool { e.cgEvent?.getIntegerValueField(.eventSourceUserData) == c9EventTag }
/// True while VoiceOver, Switch Control, Voice Control or Full Keyboard Access is on.
var pressedForPeople: Bool {
    let ws = NSWorkspace.shared
    if ws.isVoiceOverEnabled || ws.isSwitchControlEnabled { return true }
    let d = UserDefaults(suiteName: "com.apple.Accessibility")
    return d?.bool(forKey: "CommandAndControlEnabled") == true || d?.bool(forKey: "FullKeyboardAccessEnabled") == true
}
/// Who else made the press that is just carried out, or nil when it was the person: for what only they may do. A menu item or a
/// field that another program presses through Accessibility comes with no input event of its own. Main thread.
func stranger(_ e: NSEvent?) -> String? {
    let input: [NSEvent.EventType] = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .keyDown, .keyUp]
    if let who = e.flatMap({ input.contains($0.type) ? programBehind($0) : nil }) { return who }
    return testMode && pressedByTest || Activity.pressAge <= 1.5 || pressedForPeople ? nil : "another program"
}
/// Dark letters on the orange: white ones are too faint there.
private let onAccent = NSColor(srgbRed: 0.13, green: 0.05, blue: 0.03, alpha: 1)

final class IslandButton: NSView {
    enum Look { case pill, accent, disc, plain }
    /// Clicks before this moment are ignored: a card that has just appeared must not take a click meant for what was there before.
    static var armedAt: UInt64 = 0
    static func arm(after seconds: Double) { armedAt = nowNs() + UInt64(seconds * 1e9) }

    var title: String { didSet { if title != oldValue { needsDisplay = true } } }
    var symbol: String? { didSet { if symbol != oldValue { needsDisplay = true } } }
    var look: Look { didSet { if look != oldValue { needsDisplay = true } } }
    var dim = false { didSet { if dim != oldValue { needsDisplay = true } } }
    var ring = false { didSet { if ring != oldValue { needsDisplay = true } } }     // the keyboard is on it
    var lit = false { didSet { if lit != oldValue { needsDisplay = true } } }       // something is switched on with it: its symbol is orange
    /// It cannot be seen at the moment: a click goes past it. (VoiceOver finds it all the same.)
    var asleep = false
    override func hitTest(_ p: NSPoint) -> NSView? { asleep ? nil : super.hitTest(p) }
    /// "Allow once" and "Resume": only the person's own hand presses them, no program.
    var personOnly = false
    var action: () -> Void
    private var hot = false, down = false, downAt: UInt64 = 0
    private let font = islandFont(12, .medium)

    init(_ title: String, symbol: String? = nil, look: Look = .pill, action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.look = look; self.action = action
        super.init(frame: .zero)
        wantsLayer = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    var width: CGFloat {
        if look == .disc { return 28 }                  // (the folded card gives it a smaller frame)
        return ceil((title as NSString).size(withAttributes: [.font: font]).width) + (symbol != nil ? 17 : 0) + (look == .plain ? 12 : 24)
    }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with e: NSEvent) { hot = true; needsDisplay = true }
    override func mouseExited(with e: NSEvent) { hot = false; needsDisplay = true }
    override func viewDidHide() { hot = false; down = false }
    /// Claude9's own real-pointer steps never press a button of Claude9's own; the two special buttons take nothing but
    /// the person's own input.
    private func counts(_ e: NSEvent) -> Bool {
        guard let who = programBehind(e), personOnly || who == "Claude9" else { return true }
        if e.type != .leftMouseUp { Island.shared.refused(title, by: who) }
        return false
    }
    override func mouseDown(with e: NSEvent) { downAt = nowNs(); down = downAt >= IslandButton.armedAt && counts(e); needsDisplay = true }
    override func mouseUp(with e: NSEvent) {
        // Not when the press began before what is on show now: it was meant for the question before this one.
        let go = down && downAt >= IslandButton.armedAt && counts(e) && bounds.contains(convert(e.locationInWindow, from: nil))
        down = false; needsDisplay = true
        if go { action() }
    }
    /// Pressed with a key, on the card that has the keyboard.
    func press(with e: NSEvent) { if counts(e) { action() } }
    override func mouseDragged(with e: NSEvent) {}

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { title.isEmpty ? super.accessibilityLabel() : title }
    override func accessibilityPerformPress() -> Bool {
        guard nowNs() >= IslandButton.armedAt, !isHiddenOrHasHiddenAncestor else { return false }
        // Any program can press a button this way, and macOS does not say which one did. For the two special buttons it
        // counts only while one of the macOS features is on that press buttons like this for the person.
        if personOnly, !pressedForPeople {
            Island.shared.refused(title, by: "another program"); return false
        }
        action(); return true
    }

    override func draw(_ dirty: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5), c = r.height / 2
        let fill: NSColor
        switch look {
        case .pill: fill = white(down ? 0.26 : hot ? 0.20 : 0.12)
        case .accent: fill = down ? petAccent.blended(withFraction: 0.18, of: .black)! : hot ? petAccent.blended(withFraction: 0.12, of: .white)! : petAccent
        case .disc: fill = dim ? white(0.10) : down ? petAccent.blended(withFraction: 0.18, of: .black)! : hot ? petAccent.blended(withFraction: 0.12, of: .white)! : petAccent
        case .plain: fill = white(down ? 0.18 : hot ? 0.12 : 0)
        }
        fill.setFill()
        NSBezierPath(roundedRect: r, xRadius: c, yRadius: c).fill()
        if ring {
            let o = NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: c - 1, yRadius: c - 1)
            o.lineWidth = 2.5; NSColor.white.setStroke(); o.stroke()
        }
        let orange = look == .accent || (look == .disc && !dim)
        let ink = orange ? onAccent : lit ? petAccent : white(look == .plain ? (hot ? 0.95 : 0.6) : dim ? 0.5 : 1)
        let text = title as NSString, attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink]
        let ts = look == .disc ? .zero : text.size(withAttributes: attrs)
        var img: NSImage?
        if let symbol {
            let cfg = NSImage.SymbolConfiguration(pointSize: look == .disc ? bounds.height * 0.44 : title.isEmpty ? 11.5 : 10.5, weight: title.isEmpty && look == .plain ? .semibold : .bold).applying(.init(paletteColors: [ink]))
            img = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?.withSymbolConfiguration(cfg)
        }
        let iw = img?.size.width ?? 0, gap: CGFloat = img != nil && ts.width > 0 ? 5 : 0
        var x = r.midX - (iw + gap + ts.width) / 2
        if let img { img.draw(in: NSRect(x: x, y: r.midY - img.size.height / 2, width: iw, height: img.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil) }
        x += iw + gap
        if ts.width > 0 { text.draw(at: NSPoint(x: x, y: r.midY - ts.height / 2), withAttributes: attrs) }
    }
}

/// Text to read. Whoever has selected something in it and types on means the field above it.
final class ReadText: NSTextView {
    var typed: ((NSEvent) -> Void)?
    /// A plain click on it, with nothing selected: what a click beside it would do.
    var clicked: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) {
        if madeHere(e) { return }
        let at = nowNs(), had = selectedRange().length > 0
        super.mouseDown(with: e)                    // (comes back when the button is up again)
        if e.clickCount == 1, !had, selectedRange().length == 0, at >= IslandButton.armedAt { clicked?() }
    }
    override func keyDown(with e: NSEvent) {
        if madeHere(e) { return }
        if let typed, e.modifierFlags.intersection([.command, .control]).isEmpty { typed(e) } else { super.keyDown(with: e) }
    }
}

extension NSScrollView {
    /// The knob of a long text must not stay beside a short one while it fades out.
    func knob(_ needed: Bool) { if let s = verticalScroller, (s.alphaValue > 0.5) != needed { s.alphaValue = needed ? 1 : 0 } }
}

/// Text that can be longer than its place: it scrolls.
final class TextBox: NSScrollView {
    let text: ReadText
    private let storage: NSTextStorage          // nothing else keeps it alive
    init(storage given: NSTextStorage? = nil) {
        storage = given ?? NSTextStorage()
        let container = NSTextContainer(size: NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true; container.lineFragmentPadding = 2
        let layout = NSLayoutManager()
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        text = ReadText(frame: NSRect(x: 0, y: 0, width: 300, height: 20), textContainer: container)
        super.init(frame: .zero)
        text.isEditable = false; text.isSelectable = true; text.drawsBackground = false
        text.textContainerInset = NSSize(width: 0, height: 2)
        text.isVerticallyResizable = true; text.isHorizontallyResizable = false; text.autoresizingMask = [.width]
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.selectedTextAttributes = [.backgroundColor: petAccent.withAlphaComponent(0.45)]
        documentView = text
        drawsBackground = false; borderType = .noBorder
        hasVerticalScroller = true; scrollerStyle = .overlay; autohidesScrollers = true; scrollerKnobStyle = .light
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    func height(at w: CGFloat) -> CGFloat {
        guard let s = text.textStorage, s.length > 0, let lm = text.layoutManager, let c = text.textContainer else { return 0 }
        if text.frame.width != w { text.setFrameSize(NSSize(width: w, height: text.frame.height)) }
        lm.ensureLayout(for: c)
        return ceil(lm.usedRect(for: c).height) + 4
    }
    var follows = false                     // its newest part stays in view when its place changes size
    var fades = false                       // it is read from its beginning: only what goes on below fades
    var from: Int?                          // where the newest part begins: when there is no room for all of it, it is read from there
    private(set) var moved = false          // the person has scrolled: from then on it stays where they are
    override func setFrameSize(_ n: NSSize) {
        super.setFrameSize(n)
        if follows { tile(); settle(); edges() } else if fades { tile(); edges() }
    }
    /// Where the text goes on out of sight it fades instead of being cut off.
    private lazy var fade = EdgeFade(self)
    override func reflectScrolledClipView(_ c: NSClipView) { super.reflectScrolledClipView(c); knob(text.frame.height > c.bounds.height + 1); if follows || fades { edges() } }
    private func edges() {
        let v = contentView.bounds, above = moved ? v.minY > 3 : v.minY > start + 3
        fade.set(above ? 16 : 0, below > 6 ? 22 : 0)
    }
    /// How much of the text goes on below what is in view. (The view it lies in may be taller than its text.)
    var below: CGFloat {
        guard let lm = text.layoutManager, let c = text.textContainer, text.textStorage?.length ?? 0 > 0 else { return 0 }
        lm.ensureLayout(for: c)
        return ceil(lm.usedRect(for: c).height) + 4 - contentView.bounds.maxY
    }
    override func scrollWheel(with e: NSEvent) { if follows, e.scrollingDeltaY != 0 { moved = true }; super.scrollWheel(with: e) }
    /// How far down the newest part begins.
    private var start: CGFloat {
        guard let from, let s = text.textStorage, from > 0, from < s.length, let lm = text.layoutManager, let c = text.textContainer else { return 0 }
        lm.ensureLayout(for: c)
        return lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: from), effectiveRange: nil).minY
    }
    /// The height that its newest part needs, or all of it once the person has scrolled.
    func newest(at w: CGFloat) -> CGFloat { let all = height(at: w); return moved ? all : all - start }
    func settle() {
        guard !moved else { return }
        if let lm = text.layoutManager, let c = text.textContainer { lm.ensureLayout(for: c) }
        let y = max(0, min(start, text.frame.height - contentView.bounds.height))
        contentView.scroll(to: NSPoint(x: 0, y: y)); reflectScrolledClipView(contentView)
    }
    /// A new exchange, or the field has just been opened: what the person had scrolled to is over.
    func anew() { moved = false; settle() }
    func toEnd() {
        if let lm = text.layoutManager, let c = text.textContainer { lm.ensureLayout(for: c) }
        contentView.scroll(to: NSPoint(x: 0, y: max(0, text.frame.height - contentView.bounds.height))); reflectScrolledClipView(contentView)
    }
    func toStart() { contentView.scroll(to: .zero); reflectScrolledClipView(contentView) }
    func scroll(by dy: CGFloat) {
        if follows { moved = true }
        let y = contentView.bounds.minY + dy
        contentView.scroll(to: NSPoint(x: 0, y: max(0, min(y, text.frame.height - contentView.bounds.height)))); reflectScrolledClipView(contentView)
    }
    /// The words that are in view (test runs look at them).
    var seen: String {
        guard let lm = text.layoutManager, let c = text.textContainer, let s = text.textStorage, s.length > 0 else { return "" }
        let r = contentView.bounds.offsetBy(dx: 0, dy: -text.textContainerInset.height).insetBy(dx: 0, dy: 5)
        return (s.string as NSString).substring(with: lm.characterRange(forGlyphRange: lm.glyphRange(forBoundingRect: r, in: c), actualGlyphRange: nil))
    }
    /// Which of its lines, as they are wrapped here, are in view, and how many there are.
    var lines: (from: Int, to: Int, of: Int) {
        guard let lm = text.layoutManager, let c = text.textContainer else { return (0, 0, 0) }
        let v = contentView.bounds, off = text.textContainerInset.height
        var n = 0, a = 0, b = 0
        lm.enumerateLineFragments(forGlyphRange: lm.glyphRange(for: c)) { r, _, _, _, _ in
            n += 1
            let mid = r.midY + off
            if mid > v.minY, a == 0 { a = n }
            if mid < v.maxY { b = n }
        }
        return (a, max(a, b), n)
    }
}

/// Where a command is written: as many lines as the text needs. Return sends it, ⇧Return and ⌥Return begin a new line.
/// A longer text gets smaller letters, and from a certain height on it scrolls.
final class WriteBox: NSScrollView {
    final class Page: NSTextView {
        var ghost = ""                      // what stands there while it is empty
        /// What stands behind the words, faintly: what Return would do with them, or that they are waiting for more.
        var tail = "" { didSet { if tail != oldValue { needsDisplay = true; setAccessibilityHelp(tail.isEmpty ? nil : tail) } } }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func didChangeText() { super.didChangeText(); if !tail.isEmpty { needsDisplay = true } }
        var send: () -> Void = {}
        var pick: (NSEvent) -> Bool = { _ in false }        // ⌥1 to ⌥3 take a suggestion
        var option: (Bool) -> Void = { _ in }               // ⌥ goes down or up
        /// (What Claude presses is never meant for its own field: the end of a step may still be on its way when the person
        /// takes the keyboard back.)
        override func keyDown(with e: NSEvent) { if madeHere(e) || string.isEmpty && !hasMarkedText() && pick(e) { return }; super.keyDown(with: e) }
        override func flagsChanged(with e: NSEvent) { option(e.modifierFlags.contains(.option)); super.flagsChanged(with: e) }
        /// Claude has borrowed the keyboard. The caret stays, so that it is clear where the next letter goes: here.
        var lent = false { didSet { if lent != oldValue { needsDisplay = true } } }
        /// A click brings the keyboard here first.
        override func mouseDown(with e: NSEvent) {
            if window?.isKeyWindow != true { if !madeHere(e), Island.shared.shows(e) { Island.shared.clicked() }; return }
            if !madeHere(e) { Senses.typed() }
            super.mouseDown(with: e)
        }
        private var caretRect: NSRect {
            let f = font ?? islandFont(17, .medium), h = ceil(f.ascender - f.descender), pad = textContainer?.lineFragmentPadding ?? 0
            let n = (string as NSString).length, i = selectedRange().location, top = textContainerInset.height
            guard n > 0, let lm = layoutManager, let c = textContainer else { return NSRect(x: pad - 1, y: top + 1, width: 2, height: h) }
            if i >= n, lm.extraLineFragmentTextContainer != nil { return NSRect(x: pad - 1, y: lm.extraLineFragmentRect.minY + top + 1, width: 2, height: h) }
            let g = lm.glyphIndexForCharacter(at: min(i, n - 1)), r = lm.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: c)
            return NSRect(x: (i >= n ? r.maxX : r.minX) - 1, y: r.minY + top + 1, width: 2, height: h)
        }
        override func draw(_ dirty: NSRect) {
            super.draw(dirty)
            if lent { petAccent.withAlphaComponent(0.6).setFill(); NSBezierPath(roundedRect: caretRect, xRadius: 1, yRadius: 1).fill() }
            guard !hasMarkedText() else { return }
            let f = font ?? islandFont(17, .medium), style = NSMutableParagraphStyle(); style.lineBreakMode = .byTruncatingTail
            func faint(_ s: String, _ x: CGFloat, _ y: CGFloat, _ a: CGFloat) {
                (s as NSString).draw(with: NSRect(x: x, y: y, width: bounds.width - x - 2, height: ceil(f.ascender - f.descender + f.leading) + 2),
                                     options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [.font: f, .foregroundColor: white(a), .paragraphStyle: style])
            }
            if string.isEmpty {
                faint(ghost, textContainerInset.width + (textContainer?.lineFragmentPadding ?? 0) + (lent ? 4 : 0), textContainerInset.height, 0.5)
            } else if !tail.isEmpty, let lm = layoutManager {
                // Behind the last line, or under it when they have no room there.
                guard lm.extraLineFragmentTextContainer == nil, let r = last(lm) else { return }
                if tailFits { faint(tail, r.maxX, r.minY + textContainerInset.height, 0.42) }
                else if tail.count > 3 { faint(String(tail.drop { $0 == " " }), textContainerInset.width + (textContainer?.lineFragmentPadding ?? 0), r.maxY + textContainerInset.height, 0.42) }
            }
        }
        /// The last line as far as it is written. (By the line, not by its last letter: in Hebrew that one is on the left.)
        private func last(_ lm: NSLayoutManager) -> NSRect? {
            let n = (string as NSString).length
            return n > 0 ? lm.lineFragmentUsedRect(forGlyphAt: lm.glyphIndexForCharacter(at: n - 1), effectiveRange: nil) : nil
        }
        /// Is there room for the faint words behind the text? (An ellipsis alone never needs a line of its own.)
        var tailFits: Bool {
            guard !tail.isEmpty, let lm = layoutManager, lm.extraLineFragmentTextContainer == nil, let r = last(lm) else { return true }
            return bounds.width - r.maxX - 4 > ceil((tail as NSString).size(withAttributes: [.font: font ?? islandFont(17, .medium)]).width)
        }
        /// Letters without their looks. A file comes in as its place on the disk, which is what Claude needs.
        override func paste(_ sender: Any?) {
            let b = NSPasteboard.general
            if let t = Page.paths(b) { insertText(t, replacementRange: selectedRange()) } else { pasteAsPlainText(sender) }
        }
        fileprivate static func paths(_ b: NSPasteboard) -> String? {
            guard let u = b.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !u.isEmpty else { return nil }
            return u.prefix(20).map { $0.path.contains(" ") ? "“\($0.path)”" : $0.path }.joined(separator: " ") + " "
        }
        override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [.fileURL, .string] }
        override func draggingEntered(_ i: NSDraggingInfo) -> NSDragOperation { Page.paths(i.draggingPasteboard) != nil ? .copy : super.draggingEntered(i) }
        override func draggingUpdated(_ i: NSDraggingInfo) -> NSDragOperation { Page.paths(i.draggingPasteboard) != nil ? .copy : super.draggingUpdated(i) }
        override func performDragOperation(_ i: NSDraggingInfo) -> Bool {
            guard let t = Page.paths(i.draggingPasteboard) else { return super.performDragOperation(i) }
            insertText(t, replacementRange: selectedRange()); Island.shared.clicked(); return true
        }
        override func performKeyEquivalent(with e: NSEvent) -> Bool {
            if e.type == .keyDown, window?.firstResponder === self, [kVK_Return, kVK_ANSI_KeypadEnter].contains(Int(e.keyCode)),
               e.modifierFlags.intersection([.command, .control, .option, .shift]) == .command { send(); return true }
            return super.performKeyEquivalent(with: e)
        }
    }
    let page: Page
    private let storage = NSTextStorage()   // nothing else keeps it alive
    static let tallest: CGFloat = 190
    private static let steps: [(size: CGFloat, lines: CGFloat)] = [(17, 2), (15, 4), (13.5, .greatestFiniteMagnitude)]
    private var measured: (text: String, tail: String, w: CGFloat, h: CGFloat) = ("\u{0}", "", 0, 0)
    private var under: (length: Int, lines: CGFloat)?       // the faint words have had a line of their own since the text was this long

    init(ghost: String) {
        let container = NSTextContainer(size: NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true; container.lineFragmentPadding = 2
        let layout = NSLayoutManager()
        layout.addTextContainer(container); storage.addLayoutManager(layout)
        page = Page(frame: NSRect(x: 0, y: 0, width: 400, height: 26), textContainer: container)
        super.init(frame: .zero)
        page.ghost = ghost
        page.isRichText = false; page.importsGraphics = false; page.allowsUndo = true; page.usesFontPanel = false; page.usesFindBar = false
        // What is typed is a command: file names and the like stay as they were typed.
        page.isAutomaticQuoteSubstitutionEnabled = false; page.isAutomaticDashSubstitutionEnabled = false; page.isAutomaticTextReplacementEnabled = false
        page.isAutomaticSpellingCorrectionEnabled = false; page.isContinuousSpellCheckingEnabled = false; page.isAutomaticLinkDetectionEnabled = false
        page.isAutomaticDataDetectionEnabled = false; page.smartInsertDeleteEnabled = false
        page.drawsBackground = false; page.focusRingType = .none
        page.textColor = .white; page.insertionPointColor = petAccent; page.font = islandFont(17, .medium)
        page.textContainerInset = NSSize(width: 0, height: 2)
        page.isVerticallyResizable = true; page.isHorizontallyResizable = false; page.autoresizingMask = [.width]
        page.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        page.selectedTextAttributes = [.backgroundColor: petAccent.withAlphaComponent(0.45)]
        page.setAccessibilityLabel("Command for Claude")
        page.updateDragTypeRegistration()
        documentView = page
        drawsBackground = false; borderType = .noBorder
        hasVerticalScroller = true; scrollerStyle = .overlay; autohidesScrollers = true; scrollerKnobStyle = .light
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Where a long text goes on out of sight it fades instead of being cut off.
    private lazy var fade = EdgeFade(self)
    override func reflectScrolledClipView(_ c: NSClipView) {
        super.reflectScrolledClipView(c); knob(page.frame.height > c.bounds.height + 1)
        let v = contentView.bounds
        fade.set(v.minY > 3 ? 14 : 0, page.frame.height - v.maxY > 6 ? 14 : 0)
    }

    /// Setting it is one step that ⌘Z takes back, and leaves the caret at the end.
    var string: String {
        get { page.string }
        set {
            guard newValue != page.string else { return }
            page.breakUndoCoalescing()
            let all = NSRange(location: 0, length: (page.string as NSString).length)
            if page.shouldChangeText(in: all, replacementString: newValue) { page.replaceCharacters(in: all, with: newValue); page.didChangeText() }
            page.breakUndoCoalescing()
            toEnd()
        }
    }
    /// A text that wants a wider card (told by the text alone, so that the width does not go back and forth).
    var long: Bool { let t = page.string as NSString; return t.length > 110 || t.components(separatedBy: "\n").count > 2 }

    /// How high it is at this width, with letters as large as the length of the text allows.
    func need(_ w: CGFloat) -> CGFloat {
        let t = page.string
        if measured.text == t, measured.tail == page.tail, measured.w == w, !page.hasMarkedText() { return measured.h }
        guard let lm = page.layoutManager, let c = page.textContainer else { return 26 }
        if page.frame.width != w { page.setFrameSize(NSSize(width: w, height: page.frame.height)) }
        var used: CGFloat = 22
        for s in WriteBox.steps {
            // (While letters are being put together with an input method nothing is changed about them.)
            if page.font?.pointSize != s.size, !page.hasMarkedText() { page.font = islandFont(s.size, .medium) }
            lm.ensureLayout(for: c)
            let line = lm.defaultLineHeight(for: page.font ?? islandFont(s.size, .medium))
            used = max(lm.usedRect(for: c).height, line)
            if used <= line * s.lines + 1 || page.hasMarkedText() { break }
        }
        // The faint words get a line of their own when they need one. It stays while the person writes on, until the text
        // needs it itself: the card must not go up and down with every letter.
        let line = lm.defaultLineHeight(for: page.font ?? islandFont(17, .medium)), lines = (used / line).rounded(), length = (t as NSString).length
        if let u = under, length < u.length || lines != u.lines { under = nil }
        if under == nil, page.tail.count > 3, !page.tailFits { under = (length, lines) }
        let h = min(ceil(used + (under == nil ? 0 : line)) + 4, WriteBox.tallest)
        measured = (t, page.tail, w, h)
        if page.minSize.height != h { page.minSize = NSSize(width: 0, height: h); page.sizeToFit() }       // (what is drawn under the text is still on the page)
        return h
    }
    func toEnd() {
        let end = NSRange(location: (page.string as NSString).length, length: 0)
        page.setSelectedRange(end); page.scrollRangeToVisible(end)
    }
    /// The caret is on the first line (up) or the last one, as the lines are wrapped here: from there the arrow keys go through earlier commands.
    func atEdge(up: Bool) -> Bool {
        let r = page.selectedRange(), n = (page.string as NSString).length
        guard n > 0, let lm = page.layoutManager else { return true }
        func y(_ i: Int) -> CGFloat {
            if i >= n, lm.extraLineFragmentTextContainer != nil { return lm.extraLineFragmentRect.minY }
            return lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: min(i, n - 1)), effectiveRange: nil).minY
        }
        return up ? y(r.location) <= y(0) + 1 : y(NSMaxRange(r)) >= y(n) - 1
    }
    /// Where the caret is, in this view.
    var caret: CGPoint {
        guard let lm = page.layoutManager, let c = page.textContainer else { return .zero }
        let n = (page.string as NSString).length, i = page.selectedRange().location
        guard n > 0 else { return CGPoint(x: 4, y: 13) }
        let r = i >= n && lm.extraLineFragmentTextContainer != nil ? lm.extraLineFragmentRect
            : lm.boundingRect(forGlyphRange: NSRange(location: lm.glyphIndexForCharacter(at: min(max(i - 1, 0), n - 1)), length: 1), in: c)
        return convert(CGPoint(x: i >= n && lm.extraLineFragmentTextContainer != nil ? 0 : r.maxX, y: r.midY + page.textContainerInset.height), from: page)
    }
    /// What it shows right now, as a picture.
    func picture() -> CGImage? {
        guard bounds.width > 0, let rep = bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        cacheDisplay(in: bounds, to: rep)
        return rep.cgImage
    }
}

/// A light that sweeps over dim text while Claude works.
final class ShimmerLabel: NSView {
    let label = islandLabel(13.5, .semibold)
    private let light = CAGradientLayer()
    var on = false { didSet { if on != oldValue { apply() } } }
    var flows = false                       // it changes many times a second now: no fade
    var string: String {
        get { label.stringValue }
        set {
            guard newValue != label.stringValue else { return }
            if !label.stringValue.isEmpty, !flows, !PetLayer.still {
                let t = CATransition(); t.type = .fade; t.duration = 0.16; label.layer?.add(t, forKey: "text")
            }
            label.stringValue = newValue
        }
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true; label.wantsLayer = true
        addSubview(label)
        light.startPoint = CGPoint(x: 0, y: 0.5); light.endPoint = CGPoint(x: 1, y: 0.5)
        light.colors = [white(0.55).cgColor, white(1).cgColor, white(0.55).cgColor]
        light.locations = [-0.4, -0.2, 0]
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override func layout() {
        super.layout()
        label.frame = bounds
        CATransaction.begin(); CATransaction.setDisableActions(true); light.frame = bounds; CATransaction.commit()
    }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }          // (it lies over the field)
    private func apply() {
        light.removeAllAnimations()
        guard on, !PetLayer.still else { layer?.mask = nil; return }
        light.frame = bounds
        layer?.mask = light
        let a = CABasicAnimation(keyPath: "locations")
        a.fromValue = [-0.4, -0.2, 0]; a.toValue = [1, 1.2, 1.4]; a.duration = 1.8; a.repeatCount = .infinity
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 60, preferred: 30)
        light.add(a, forKey: "sweep")
    }
}

// MARK: - cards

/// How every open card is laid out: the pet at the left, one column of words beside it, and at the end of the first row
/// one button at most. Nothing else stands there by itself. What is needed only now and then (copy, pin, close) comes up
/// beside the notch while the pointer is on the card, without moving anything.
enum Row {
    static let x: CGFloat = 66, top: CGFloat = 7, height: CGFloat = 28, end: CGFloat = 20, foot: CGFloat = 12, pet: CGFloat = 38
    static let mid = top + height / 2       // of the pet, of the first line of words and of the button
}

/// One thing the island can show. `fit` places its parts for a width and says how tall it is then.
class IslandCard: NSView {
    static let tallest: CGFloat = 450       // the island's window is only a little taller
    var strip: CGFloat = 32                 // the notch is up there: nothing goes in the middle of it
    var live = false                        // it is the one on show: only then does it take clicks
    override func hitTest(_ p: NSPoint) -> NSView? { live ? super.hitTest(p) : nil }
    override var isFlipped: Bool { true }
    func fit(_ w: CGFloat) -> CGFloat { strip }
    fileprivate func add(_ v: NSView...) { v.forEach(addSubview) }
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Small buttons beside the notch. They are there only while the pointer is on the card.
    fileprivate var tools: [IslandButton] = [] { didSet { for b in tools { b.alphaValue = 0; b.asleep = true; addSubview(b) } } }
    /// Who has written this, when it was not Claude9's own Claude. It comes with them.
    let origin = islandLabel(11, .regular, 0.55)
    private var pointedNo = 0
    var pointed = false {
        didSet {
            guard pointed != oldValue else { return }
            pointedNo += 1
            let n = pointedNo, on = pointed
            if !on { for b in tools { b.asleep = true } }
            // Not before it can be seen: a quick click is meant for the card.
            else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { if n == self.pointedNo { for b in self.tools { b.asleep = false } } } }
            NSAnimationContext.runAnimationGroup { c in
                c.duration = PetLayer.still ? 0 : on ? 0.16 : 0.24
                for v in tools + [origin] as [NSView] { v.animator().alphaValue = on ? 1 : 0 }
            }
        }
    }
    fileprivate func placeTools(_ w: CGFloat) {
        let h: CGFloat = min(22, max(16, strip - 2)), y = max(0, (strip - h) / 2)
        var x = w - 14
        for b in tools.reversed() where !b.isHidden { x -= 26; b.frame = NSRect(x: x, y: y, width: 26, height: h) }
        if origin.superview == nil { origin.alphaValue = pointed ? 1 : 0; addSubview(origin) }
        origin.frame = NSRect(x: 18, y: y + (h - 14) / 2, width: max(0, w / 2 - 112), height: 14)
    }
    /// Which of them can be pressed now (test runs look at them).
    var toolNames: String { tools.filter { !$0.isHidden && !$0.asleep }.map { $0.accessibilityLabel() ?? "" }.joined(separator: ", ") }
    fileprivate static func tool(_ name: String, _ symbol: String, _ tip: String, _ action: @escaping () -> Void) -> IslandButton {
        let b = IslandButton("", symbol: symbol, look: .plain, action: action)
        b.setAccessibilityLabel(name); b.toolTip = tip
        return b
    }
}

/// Pointer over the notch: what the pet is watching. (A click on it opens the field.)
final class GlanceCard: IslandCard {
    let title = islandLabel(14, .semibold), sub = islandLabel(12, .regular, 0.64, lines: 2)
    let mic = IslandCard.tool("Listen to me", "mic", "Listen to me") { Senses.toggleListening() }
    let watch = IslandCard.tool("Pause watching", "eye", "Pause watching") { Island.shared.toggleWatching() }
    let stop = IslandCard.tool("Stop", "hand.raised.fill", "Stop everything") { Safety.shared.stop("the notch") }
    let resume = IslandButton("Resume", symbol: "play.fill", look: .accent) { Safety.shared.resume() }
    let permit = IslandButton("Open Settings", look: .accent) { Island.openPermission() }
    override init(frame: NSRect) {
        super.init(frame: frame)
        resume.personOnly = true
        add(title, sub, mic, watch, stop, resume, permit)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    private var buttons: CGFloat {
        [resume, permit].filter { !$0.isHidden }.reduce(0) { $0 + $1.width + 10 } + CGFloat([mic, watch, stop].filter { !$0.isHidden }.count) * 28 + 6
    }
    /// As wide as its words, within limits.
    var needed: CGFloat {
        let t = ceil(title.cell?.cellSize.width ?? 0) + buttons + Row.end, s = ceil(sub.cell?.cellSize.width ?? 0) + 24
        return min(max(Row.x + max(t, s), 300), 400)
    }
    override func fit(_ w: CGFloat) -> CGFloat {
        let mid = strip + Row.mid, two = !sub.stringValue.isEmpty
        var right = w - Row.end
        for b in [permit, resume] where !b.isHidden { right -= b.width; b.frame = NSRect(x: right, y: mid - 13, width: b.width, height: 26); right -= 10 }
        for b in [stop, watch, mic] where !b.isHidden { right -= 26; b.frame = NSRect(x: right, y: mid - 13, width: 26, height: 26); right -= 2 }
        title.frame = NSRect(x: Row.x, y: mid - 9, width: max(0, right - 6 - Row.x), height: 18)
        sub.isHidden = !two
        let sh = max(16, fitHeight(sub, w - Row.x - Row.end))
        sub.frame = NSRect(x: Row.x, y: mid + 11, width: w - Row.x - Row.end, height: sh)
        return mid + 14 + (two ? sh - 3 : 0) + Row.foot
    }
}

/// Something that Nine offers by himself: one line and one button. Nothing else, unless the pointer is on it or a yes needs to
/// know more. It goes by itself, and a dot on the notch stays (see Offers).
final class OfferCard: IslandCard {
    let line = islandLabel(14, .semibold, lines: 2), why = islandLabel(12, .regular, 0.64, lines: 4)
    let go = IslandButton("Yes", look: .accent) { Island.shared.takeOffer() }
    let close = IslandCard.tool("Not now", "xmark", "Not now") { Island.shared.closeOffer() }
    var told = false { didSet { if told != oldValue { why.alphaValue = 1 } } }
    override init(frame: NSRect) {
        super.init(frame: frame)
        go.personOnly = true
        add(line, why, go)
        tools = [close]
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    /// (What has to be read before a yes gets more room, so that it is three lines and not five.)
    var needed: CGFloat { min(max(Row.x + ceil(line.cell?.cellSize.width ?? 0) + 16 + go.width + Row.end, told && !why.stringValue.isEmpty ? 460 : 340), 500) }
    override func fit(_ w: CGFloat) -> CGFloat {
        let mid = strip + Row.mid, lw = w - Row.x - Row.end - go.width - 14, lh = max(18, fitHeight(line, lw))
        go.frame = NSRect(x: w - Row.end - go.width, y: mid - 13, width: go.width, height: 26)
        line.frame = NSRect(x: Row.x, y: lh > 20 ? mid - 12 : mid - 9, width: lw, height: lh)
        var y = max(mid + 14, line.frame.maxY)
        why.isHidden = why.stringValue.isEmpty || !(told || pointed)
        if !why.isHidden {
            let ww = told ? w - Row.x - 24 : lw, h = max(16, fitHeight(why, ww))
            if !told { y = line.frame.maxY }
            why.frame = NSRect(x: Row.x, y: y + 1, width: ww, height: h); y += h + 2
        }
        placeTools(w)
        return max(y, mid + 14) + Row.foot
    }
}

/// ⌃Space: tell Claude what to do. One row: the field and one round button. What Claude is doing stands in the field's own
/// line until something is written there, and its newest words stand under it. It stays open after every answer and while
/// Claude works.
final class CommandCard: IslandCard {
    let field = WriteBox(ghost: "What should Claude do?")
    let box: TextBox
    let send = IslandButton("Send", symbol: "arrow.up", look: .disc) { Island.shared.sendPressed() }
    let copy = IslandCard.tool("Copy the answer", "doc.on.doc", "Copy the answer") { Island.shared.copyAnswer() }
    let pin = IslandCard.tool("Keep open", "pin", "Keep it open while you work in other apps") { Island.shared.togglePin() }
    let close = IslandCard.tool("Close", "xmark", "Close (esc)") { Island.shared.closeAnswer() }
    let doing = ShimmerLabel()
    let row = IdeaRow(frame: .zero)         // what could be done now, under the empty field
    var working = false                     // Claude is at it
    var held = false                        // it is paused
    var talking = false                     // the voice has opened it: the words that are being said, and the answer they may be about
    var talk = false                        // Claude's newest words stand under the field
    var answers = false                     // nothing but those words: they came while the field was closed
    var tallest: CGFloat = 210              // how much room they get
    var lent = false { didSet { field.page.lent = lent } }
    /// Only the one row, because Claude is at work in the window below.
    var slim: Bool { (working || held || talking && !talk) && !field.long }
    var offering: Bool { !row.ideas.isEmpty && field.string.isEmpty && !working && !talking && !talk }
    private var goals: [ObjectIdentifier: NSRect] = [:]
    init(storage: NSTextStorage) {
        box = TextBox(storage: storage)
        super.init(frame: .zero)
        field.page.send = { Island.shared.submit() }
        doing.label.font = islandFont(15, .medium)
        box.follows = true
        box.text.typed = { Island.shared.typedOver($0) }
        box.text.clicked = { Island.shared.clicked() }
        add(box, field, doing, row, send)
        tools = [copy, pin, close]
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    /// A part that only has to make room, because the text has grown by a line, glides along with the island's edge.
    private func put(_ v: NSView, _ r: NSRect) {
        let id = ObjectIdentifier(v), was = goals[id]
        if was == r { return }
        goals[id] = r
        guard live, window != nil, !PetLayer.still, let was, was.width > 0, !v.isHidden else { v.frame = r; return }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.26; c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            v.animator().frame = r
        }
    }
    override func fit(_ w: CGFloat) -> CGFloat {
        let x = Row.x, tw = w - x - 24
        var y = strip + Row.top
        field.isHidden = answers; send.isHidden = answers
        doing.isHidden = answers || !working || !field.string.isEmpty || !field.page.ghost.isEmpty; doing.on = !doing.isHidden
        if !answers {
            let fw = w - x - Row.end - 28 - 10, fh = field.need(fw), rh = max(Row.height, fh + 2)
            let f = NSRect(x: x, y: y + ((rh - fh) / 2).rounded(), width: fw, height: fh)
            if field.frame != f {
                field.frame = f
                field.page.scrollRangeToVisible(field.page.selectedRange())
            }
            put(send, NSRect(x: w - Row.end - 28, y: y + rh - 28, width: 28, height: 28))
            put(doing, NSRect(x: x + 4, y: y + 5, width: fw - 4, height: 19))
            y += rh
        }
        row.isHidden = !offering
        row.frame = NSRect(x: x - 8, y: y + 3, width: w - x - 12, height: IdeaRow.height)       // the width decides how many fit
        if offering { y += 3 + IdeaRow.height - 4 }
        let gap: CGFloat = answers ? 4 : 5
        let h = !talk ? 0 : max(0, min(box.newest(at: tw), tallest, IslandCard.tallest - y - gap - Row.foot))
        box.isHidden = h < 16
        if !box.isHidden {
            put(box, NSRect(x: x, y: y + gap, width: tw, height: h))
            box.settle()                    // also when the new words need exactly as much room as the last ones did
            y += gap + h
        }
        placeTools(w)
        return max(y, strip + Row.top + Row.height) + Row.foot
    }
}

/// Something has just changed in Claude's work: one line right under the notch for a moment, so that the window below
/// stays in view.
final class RunCard: IslandCard {
    let caption = ShimmerLabel()
    let stop = IslandButton("Stop", symbol: "stop.fill", look: .disc) { Island.shared.stopOrGoOn() }
    var lead: CGFloat = 14                  // more when the pet has to sit in this line too
    var words = ""                          // Claude is writing: the newest of its words stand in the line
    private let ruler = islandLabel(11.5, .medium, lines: 0)
    override init(frame: NSRect) { super.init(frame: frame); caption.label.font = islandFont(11.5, .medium); add(caption, stop) }
    required init?(coder: NSCoder) { fatalError("not used") }
    var needed: CGFloat { words.isEmpty ? lead + ceil(caption.label.cell?.cellSize.width ?? 0) + 8 + 20 + 9 : 330 }
    override func fit(_ w: CGFloat) -> CGFloat {
        stop.frame = NSRect(x: w - 29, y: strip + 2, width: 20, height: 20)
        caption.frame = NSRect(x: lead, y: strip + 4, width: max(0, w - lead - 37), height: 16)
        caption.flows = !words.isEmpty
        if !words.isEmpty { caption.string = newest(words.replacingOccurrences(of: "\n", with: " "), caption.frame.width, 20, ruler) }
        return strip + 27
    }
}

/// The pointer is on the notch while Claude works: what it is doing right now, the last of what it said, and a way to stop it.
final class WorkingCard: IslandCard {
    let caption = ShimmerLabel(), detail = islandLabel(12.5, .regular, 0.7, lines: 2)
    var words = ""                          // what Claude has written; the newest of it that has room is shown
    private let ruler = islandLabel(12.5, lines: 0)
    let stop = IslandButton("Stop", symbol: "stop.fill", look: .disc) { Island.shared.stopPressed() }
    override init(frame: NSRect) { super.init(frame: frame); caption.label.font = islandFont(14, .semibold); add(caption, detail, stop) }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func fit(_ w: CGFloat) -> CGFloat {
        let mid = strip + Row.mid, tw = w - Row.x - 24
        detail.stringValue = newest(words, tw, 32, ruler)
        let dh = min(fitHeight(detail, tw), 34)
        caption.frame = NSRect(x: Row.x, y: mid - 9, width: w - Row.x - Row.end - 38, height: 18)
        stop.frame = NSRect(x: w - Row.end - 28, y: mid - 14, width: 28, height: 28)
        detail.isHidden = dh == 0
        detail.frame = NSRect(x: Row.x, y: mid + 12, width: tw, height: dh)
        return mid + 14 + dh + Row.foot
    }
}

/// Something the user should know, or what another session has written. It goes away by itself.
final class ResultCard: IslandCard {
    let box = TextBox(), note = islandLabel(11.5, .regular, 0.62)
    let more = IslandCard.tool("Reply", "arrowshape.turn.up.left", "Reply to that session") { Island.shared.reply() }
    let copy = IslandCard.tool("Copy", "doc.on.doc", "Copy") { Island.shared.copyResult() }
    let close = IslandCard.tool("Close", "xmark", "Close") { Island.shared.closeResult() }
    let resume = IslandButton("Resume", symbol: "play.fill", look: .accent) { Safety.shared.resume() }
    override init(frame: NSRect) {
        super.init(frame: frame)
        resume.personOnly = true
        box.fades = true
        box.text.clicked = { Island.shared.clicked() }
        add(box, note, resume)
        tools = [more, copy, close]
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func fit(_ w: CGFloat) -> CGFloat {
        let mid = strip + Row.mid, tw = w - Row.x - (resume.isHidden ? 24 : Row.end + resume.width + 12)
        let h = min(max(box.height(at: tw), 20), 230)
        box.frame = NSRect(x: Row.x, y: mid - 10, width: tw, height: h)
        resume.frame = NSRect(x: w - Row.end - resume.width, y: mid - 13, width: resume.width, height: 26)
        var y = max(mid + 14, mid - 10 + h)
        note.isHidden = note.stringValue.isEmpty
        if !note.isHidden { note.frame = NSRect(x: Row.x, y: y - 1, width: w - Row.x - 24, height: 16); y += 15 }
        placeTools(w)
        return y + Row.foot
    }
}

/// Claude wants to do something that needs the user's yes: what exactly, and the answers. More only when there is more to know.
final class QuestionCard: IslandCard {
    let action = TextBox(), reason = islandLabel(12, .regular, 0.64, lines: 7), shown = TextBox()
    let left = islandLabel(11, .regular, 0.6), more = islandLabel(11, .medium, 0.8), note = islandLabel(11.5, .regular, 0.72)
    let deny = IslandButton("Don’t allow") {}, task = IslandButton("Allow in this task") {}, allow = IslandButton("Allow", look: .accent) {}
    var offersTask = false
    private let frameView = NSView()
    override init(frame: NSRect) {
        super.init(frame: frame)
        allow.personOnly = true; task.personOnly = true
        frameView.wantsLayer = true
        frameView.layer?.backgroundColor = white(0.08).cgColor; frameView.layer?.cornerRadius = 9
        reason.baseWritingDirection = .leftToRight
        action.fades = true             // (a question that goes on out of sight can be seen to)
        add(action, reason, frameView, shown, more, left, deny, task, allow, note)
        shown.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: shown.contentView, queue: nil) { [weak self] _ in self?.tellMore() }
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    /// What is out of sight is said in words: the first lines of a text must not be taken for all of it.
    private func tellMore() {
        let n = shown.lines, below = n.of - n.to
        more.stringValue = below > 0 ? "↓ \(below) more line\(below == 1 ? "" : "s"): scroll to read all of it" : "Lines \(n.from) to \(n.to) of \(n.of): this is the end"
    }
    override func fit(_ w: CGFloat) -> CGFloat {
        let x = Row.x, tw = w - x - 22
        var y = strip + Row.mid - 10
        let rh = fitHeight(reason, tw)
        let ah = min(max(action.height(at: tw), 20), rh > 50 ? 80 : 116)
        action.frame = NSRect(x: x, y: y, width: tw, height: ah); y += ah
        reason.isHidden = rh == 0
        reason.frame = NSRect(x: x, y: y, width: tw, height: rh); y += rh + 8
        let has = (shown.text.textStorage?.length ?? 0) > 0
        shown.isHidden = !has; frameView.isHidden = !has
        if has {
            let fw = w - x - 20, need = shown.height(at: fw - 22), room = IslandCard.tallest - y - 14 - 10 - 16 - 42
            let sh = min(max(need, 18), max(80, min(room, 200)))
            frameView.frame = NSRect(x: x, y: y, width: fw, height: sh + 14)
            shown.frame = NSRect(x: x + 11, y: y + 7, width: fw - 22, height: sh); y += sh + 14 + 10
            more.isHidden = need <= sh
            if need > sh { more.frame = NSRect(x: x + 11, y: y - 6, width: fw - 22, height: 15); y += 16; tellMore() }
        } else { more.isHidden = true }
        allow.frame = NSRect(x: w - Row.end - allow.width, y: y, width: allow.width, height: 26)
        task.isHidden = !offersTask
        task.frame = NSRect(x: allow.frame.minX - 7 - task.width, y: y, width: task.width, height: 26)
        deny.frame = NSRect(x: (offersTask ? task : allow).frame.minX - 7 - deny.width, y: y, width: deny.width, height: 26)
        left.frame = NSRect(x: x, y: y + 6, width: max(0, deny.frame.minX - x - 8), height: 15)
        // That a press did not count stands below everything: no button may move under the pointer.
        note.isHidden = note.stringValue.isEmpty
        note.frame = NSRect(x: x, y: y + 33, width: w - x - 20, height: 16)
        return y + 26 + (note.isHidden ? 0 : 20) + Row.foot + 2
    }

    /// The button the keyboard is on. Nil: no key answers, whatever the person is typing.
    var chosen: IslandButton? { didSet { for b in [deny, task, allow] { b.ring = chosen === b } } }
    override var acceptsFirstResponder: Bool { chosen != nil }
    override func keyDown(with e: NSEvent) {
        if chosen != nil, [kVK_UpArrow, kVK_DownArrow].contains(Int(e.keyCode)) { shown.scroll(by: Int(e.keyCode) == kVK_UpArrow ? -56 : 56) }
        guard chosen != nil, !e.isARepeat, nowNs() >= IslandButton.armedAt else { return }
        switch Int(e.keyCode) {
        case kVK_LeftArrow, kVK_RightArrow, kVK_Tab:
            let row = offersTask ? [deny, task, allow] : [deny, allow], i = row.firstIndex { $0 === chosen } ?? 0
            chosen = row[(i + (Int(e.keyCode) == kVK_LeftArrow ? row.count - 1 : 1)) % row.count]
        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Space: chosen?.press(with: e)
        case kVK_Escape: deny.action()
        default: break
        }
    }
}
