import AppKit
import QuartzCore

// What everything that floats is made of: Apple's glass, with enough dark in it that white words can be read on it whatever
// lies behind. The notch stays black: it is part of the Mac.
//
//     under    black, partly see-through: what shines through is dimmed before the glass takes it up
//     glass    NSGlassEffectView; before macOS 26 a blurred view
//     veil     a little more black, and a sheen from above
//     content  what the card shows
//     rim      a thin edge of light
//
// Measured on pictures of cards over white, a page of text, a sheet, colours and night: titles not below 10 to 1, the
// faintest words not below 5.5 to 1. White is the hardest ground.

/// Words are never fainter than can be read on glass: from 0.5 up a strength is raised a little, fills and hairlines stay.
func ink(_ a: CGFloat) -> CGFloat { a <= 0.3 || a >= 1 ? a : a + (1 - a) * 0.2 * min(1, (a - 0.3) / 0.2) }

final class GlassPane: NSView {
    let content: NSView, round: CGFloat
    private let under = GlassPart(), veil = GlassPart(), rim = GlassPart()
    private var glass: NSView?
    private let sheen = CAGradientLayer(), edge = CAGradientLayer(), line = CALayer()

    /// Pictures drawn without a screen: nothing lies behind them that could shine through.
    static var drawn = false
    /// The person wants no transparency, so everything stands on one dark colour.
    static var solid: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    static let night = NSColor(srgbRed: 0.043, green: 0.043, blue: 0.047, alpha: 1)

    init(_ content: NSView, round: CGFloat) {
        self.content = content; self.round = round
        super.init(frame: content.frame)
        wantsLayer = true
        autoresizesSubviews = true
        let box = NSRect(origin: .zero, size: frame.size)
        for v in [under, veil, content, rim] as [NSView] { v.frame = box; v.autoresizingMask = [.width, .height]; addSubview(v) }
        for v in [under, veil] {
            v.wantsLayer = true
            v.layer?.cornerRadius = round; v.layer?.cornerCurve = .continuous; v.layer?.masksToBounds = true
        }
        rim.wantsLayer = true
        sheen.locations = [0, 1]
        line.cornerRadius = round; line.cornerCurve = .continuous; line.borderColor = NSColor.black.cgColor
        edge.mask = line
        veil.layer?.addSublayer(sheen); rim.layer?.addSublayer(edge)
        veil.onSize = { [weak self] in self?.place() }
        dress()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(dress), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? {
        let v = super.hitTest(p)
        return v === self || v === glass ? nil : v
    }

    @objc private func dress() {
        glass?.removeFromSuperview(); glass = nil
        let solid = GlassPane.solid, strong = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        func black(_ a: CGFloat) -> CGColor { NSColor.black.withAlphaComponent(a).cgColor }
        func white(_ a: CGFloat) -> CGColor { NSColor.white.withAlphaComponent(a).cgColor }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit(); place() }
        if solid || GlassPane.drawn {
            under.layer?.backgroundColor = solid ? GlassPane.night.cgColor : NSColor(srgbRed: 0.165, green: 0.168, blue: 0.18, alpha: 1).cgColor
            veil.layer?.backgroundColor = nil
        } else {
            let box = NSRect(origin: .zero, size: frame.size), g: NSView
            if #available(macOS 26, *) {
                let v = NSGlassEffectView(frame: box)
                v.style = .regular; v.cornerRadius = round; v.contentView = NSView(frame: box)
                g = v
                under.layer?.backgroundColor = black(0.35); veil.layer?.backgroundColor = black(0.17)
            } else {
                let v = NSVisualEffectView(frame: box)
                v.material = .hudWindow; v.blendingMode = .behindWindow; v.state = .active; v.maskImage = GlassPane.stencil(round)
                g = v
                under.layer?.backgroundColor = nil; veil.layer?.backgroundColor = black(0.5)
            }
            g.appearance = NSAppearance(named: .darkAqua)
            g.autoresizingMask = [.width, .height]
            addSubview(g, positioned: .above, relativeTo: under)
            glass = g
        }
        sheen.colors = solid ? [white(0), white(0)] : [white(0.075), white(0)]
        edge.colors = strong ? [white(0.7), white(0.7)] : solid ? [white(0.14), white(0.14)] : [white(0.52), white(0.13), white(0.08), white(0.30)]
        edge.locations = edge.colors?.count == 4 ? [0, 0.34, 0.68, 1] : [0, 1]
        line.borderWidth = strong ? 1.5 : 1
    }

    /// The light falls from the upper left.
    private func place() {
        let b = NSRect(origin: .zero, size: frame.size)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let up = rim.layer?.contentsAreFlipped() ?? true
        sheen.frame = CGRect(x: 0, y: up ? 0 : b.height - min(64, b.height), width: b.width, height: min(64, b.height))
        sheen.startPoint = CGPoint(x: 0.5, y: up ? 0 : 1); sheen.endPoint = CGPoint(x: 0.5, y: up ? 1 : 0)
        edge.frame = b; line.frame = b
        edge.startPoint = CGPoint(x: 0.12, y: up ? 0 : 1); edge.endPoint = CGPoint(x: 0.88, y: up ? 1 : 0)
        CATransaction.commit()
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); place() }

    /// A black shape with that corner, stretched to any size: what lies outside it is not blurred.
    private static func stencil(_ r: CGFloat) -> NSImage {
        let i = NSImage(size: NSSize(width: r * 2 + 1, height: r * 2 + 1), flipped: false) { NSColor.black.setFill(); NSBezierPath(roundedRect: $0, xRadius: r, yRadius: r).fill(); return true }
        i.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r); i.resizingMode = .stretch
        return i
    }
}

/// A layer of the pane: never in the way of the pointer.
private final class GlassPart: NSView {
    var onSize: () -> Void = {}
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); onSize() }
    override func isAccessibilityElement() -> Bool { false }
}

/// The soft shadow of a pane, in a window below it. It is left out under the pane itself, where it would show through.
final class GlassShade: NSView {
    private let whole = CALayer(), shade = CALayer(), hole = CAShapeLayer()
    private let round: CGFloat, margin: CGFloat
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    init(round: CGFloat, margin: CGFloat, strength: Float = 0.38, blur: CGFloat = 17, down: CGFloat = 7) {
        self.round = round; self.margin = margin
        super.init(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        layer = CALayer(); wantsLayer = true
        shade.shadowColor = NSColor.black.cgColor; shade.shadowOpacity = strength; shade.shadowRadius = blur; shade.shadowOffset = CGSize(width: 0, height: down)
        hole.fillRule = .evenOdd; hole.fillColor = NSColor.black.cgColor
        whole.addSublayer(shade); whole.mask = hole; layer?.addSublayer(whole)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    /// `size`: that of the pane.
    func fit(_ size: CGSize) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let all = CGRect(x: 0, y: 0, width: size.width + margin * 2, height: size.height + margin * 2)
        shade.frame = CGRect(x: margin, y: margin, width: size.width, height: size.height)
        let r = min(round, size.width / 2, size.height / 2)
        shade.shadowPath = CGPath(roundedRect: shade.bounds, cornerWidth: r, cornerHeight: r, transform: nil)
        let p = CGMutablePath(); p.addRect(all); p.addRoundedRect(in: shade.frame.insetBy(dx: 0.5, dy: 0.5), cornerWidth: max(r - 0.5, 0), cornerHeight: max(r - 0.5, 0))
        whole.frame = all; hole.frame = all; hole.path = p
        CATransaction.commit()
    }
}

/// Lets a view fade out towards its edges. On glass nothing can be painted over it for that: the ground has no one colour.
final class EdgeFade {
    private let mask = CAGradientLayer()
    private weak var view: NSView?
    private var last: (CGFloat, CGFloat, Bool, CGSize) = (-1, -1, false, .zero)
    init(_ v: NSView) { view = v; v.wantsLayer = true }
    /// How many points fade at the beginning (top or left) and at the end (bottom or right). After that nothing at all for
    /// `gone` points.
    func set(_ from: CGFloat, _ to: CGFloat, sideways: Bool = false, gone: CGFloat = 0) {
        guard let v = view, let l = v.layer else { return }
        let size = v.bounds.size, long = sideways ? size.width : size.height
        guard (from, to + gone * 1000, sideways, size) != last else { return }
        last = (from, to + gone * 1000, sideways, size)
        guard from > 0 || to > 0 || gone > 0, long > 1 else { l.mask = nil; return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let up = l.contentsAreFlipped(), clear = NSColor.clear.cgColor, full = NSColor.black.cgColor
        let a = min(from / long, 0.5), c = max(0, 1 - gone / long), b = max(a, c - to / long)
        mask.colors = [from > 0 ? clear : full, full, full, to > 0 ? clear : full, gone > 0 ? clear : (to > 0 ? clear : full)]
        mask.locations = [0, a, b, c, 1].map { NSNumber(value: Double($0)) }
        mask.startPoint = sideways ? CGPoint(x: 0, y: 0.5) : CGPoint(x: 0.5, y: up ? 0 : 1)
        mask.endPoint = sideways ? CGPoint(x: 1, y: 0.5) : CGPoint(x: 0.5, y: up ? 1 : 0)
        mask.frame = l.bounds
        l.mask = mask
        CATransaction.commit()
    }
}
