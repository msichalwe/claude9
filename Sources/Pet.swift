import AppKit
import QuartzCore

// Nine: a small tadpole that lives in the notch. Curled up asleep it is the figure 9.
// It is drawn with Core Animation layers in a box of 100 × 100 units (y down). Every movement runs in the system's
// render server: while the pet rests, Claude9 itself does nothing for it.

let petAccent = NSColor(srgbRed: 0.878, green: 0.443, blue: 0.290, alpha: 1)
private let bodyTop = NSColor(srgbRed: 0.973, green: 0.655, blue: 0.510, alpha: 1)
private let bodyBottom = NSColor(srgbRed: 0.835, green: 0.384, blue: 0.231, alpha: 1)
private let greyTop = NSColor(srgbRed: 0.62, green: 0.60, blue: 0.59, alpha: 1)
private let greyBottom = NSColor(srgbRed: 0.40, green: 0.38, blue: 0.375, alpha: 1)
private let ink = NSColor(srgbRed: 0.165, green: 0.070, blue: 0.050, alpha: 1)

func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
func ellipse(_ c: CGPoint, _ rx: CGFloat, _ ry: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: c.x - rx, y: c.y - ry, width: rx * 2, height: ry * 2), transform: nil)
}

/// The tail: a tapering curve that leaves the body at `base` in direction `out` and arrives at `tip` in direction
/// `into` (degrees, 0 = right, 90 = down). Always the same number of points, so any pose can turn into any other.
struct TailPose {
    var base: CGPoint, out: CGFloat, tip: CGPoint, into: CGFloat, width: CGFloat = 9

    var path: CGPath {
        func dir(_ deg: CGFloat) -> CGPoint { pt(cos(deg * .pi / 180), sin(deg * .pi / 180)) }
        let d0 = dir(out), d1 = dir(into), len = hypot(tip.x - base.x, tip.y - base.y)
        let c1 = pt(base.x + d0.x * len * 0.45, base.y + d0.y * len * 0.45)
        let c2 = pt(tip.x - d1.x * len * 0.42, tip.y - d1.y * len * 0.42)
        let n0 = pt(-d0.y, d0.x), n1 = pt(-d1.y, d1.x)
        func off(_ p: CGPoint, _ n: CGPoint, _ w: CGFloat) -> CGPoint { pt(p.x + n.x * w, p.y + n.y * w) }
        let end: CGFloat = 1.7
        let p = CGMutablePath()
        p.move(to: off(base, n0, width))
        p.addCurve(to: off(tip, n1, end), control1: off(c1, n0, width * 0.80), control2: off(c2, n1, width * 0.42))
        let nose = pt(tip.x + d1.x * end * 1.3, tip.y + d1.y * end * 1.3)
        p.addCurve(to: off(tip, n1, -end), control1: off(nose, n1, end), control2: off(nose, n1, -end))
        p.addCurve(to: off(base, n0, -width), control1: off(c2, n1, -width * 0.42), control2: off(c1, n0, -width * 0.80))
        p.closeSubpath()
        return p
    }
}

final class PetLayer: CALayer {
    /// What the pet is up to. Each one is a still pose plus, for some, a movement that ends by itself.
    enum Mood: Equatable {
        case calm           // watching the screen
        case typing         // the user is typing: it looks down at the text
        case asleep         // nobody has touched the Mac for a while
        case blind          // it must not look (a password app), or watching is off, or the screen is locked
        case busy           // Claude is working
        case asking         // a question is waiting for the user
        case happy          // done
        case sorry          // it did not work
        case stopped        // emergency stop
    }

    private(set) var mood: Mood = .calm
    private let box = CALayer()                 // the whole creature: hops, squashes and tilts
    private let tail = CAShapeLayer()
    private let bodyFill = CAGradientLayer(), bodyShape = CAShapeLayer()
    private let shine = CAShapeLayer()
    private let rim = CALayer(), bodyRim = CAShapeLayer(), tailRim = CAShapeLayer()      // a white edge, for when it is out on the screen
    private(set) var pointer = false
    private let face = CALayer()                // moves a little when the head turns
    private var whites: [CAShapeLayer] = [], pupils: [CAShapeLayer] = [], lids: [CAShapeLayer] = []
    private let mouth = CAShapeLayer()
    private var cheeks: [CAShapeLayer] = []
    private let zzz = CALayer()
    private var gaze = CGPoint.zero
    private(set) var side: CGFloat = 28
    private var backing: CGFloat = 2

    private static let eyeAt = [pt(34.5, 45), pt(58.5, 45)]
    private static let tailUp = TailPose(base: pt(67, 63), out: 38, tip: pt(98, 57), into: -72)
    private static let tailMid = TailPose(base: pt(67, 63), out: 42, tip: pt(98, 69), into: -38)
    private static let tailDown = TailPose(base: pt(66, 66), out: 52, tip: pt(93, 86), into: 14)
    private static let tailNine = TailPose(base: pt(65, 40), out: 74, tip: pt(41, 95), into: 164, width: 9.5)
    private static let tailLimp = TailPose(base: pt(60, 72), out: 74, tip: pt(70, 97), into: 96, width: 8)

    static var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Where the tip is when the body is drawn out into a pointer (in the pet's own units).
    static let tip = pt(12.5, 16.5)

    /// The body: an ellipse whose upper left can be drawn out into a corner (`nose` 1), the tip of Claude's cursor.
    /// Always the same five curves, so the two shapes turn into each other.
    private static func bodyPath(_ c: CGPoint, _ rx: CGFloat, _ ry: CGFloat, nose n: CGFloat) -> CGPath {
        func on(_ deg: CGFloat) -> CGPoint { pt(c.x + rx * cos(deg * .pi / 180), c.y + ry * sin(deg * .pi / 180)) }
        func arc(_ a: CGFloat, _ b: CGFloat) -> (CGPoint, CGPoint, CGPoint, CGPoint) {
            let k = 4 / 3 * tan((b - a) * .pi / 720), p = on(a), q = on(b), ra = a * .pi / 180, rb = b * .pi / 180
            return (p, pt(p.x - k * rx * sin(ra), p.y + k * ry * cos(ra)), pt(q.x + k * rx * sin(rb), q.y - k * ry * cos(rb)), q)
        }
        func mix(_ a: CGPoint, _ b: CGPoint) -> CGPoint { pt(a.x + (b.x - a.x) * n, a.y + (b.y - a.y) * n) }
        func third(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint { pt(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t) }
        let corner = pt(c.x - rx, c.y - ry), top = on(270), left = on(180)
        let first = arc(225, 270), last = arc(180, 225)
        let p = CGMutablePath()
        p.move(to: mix(first.0, corner))
        p.addCurve(to: top, control1: mix(first.1, third(corner, top, 1 / 3)), control2: mix(first.2, third(corner, top, 2 / 3)))
        for (a, b) in [(270, 360), (0, 90), (90, 180)] as [(CGFloat, CGFloat)] {
            let s = arc(a, b)
            p.addCurve(to: s.3, control1: s.1, control2: s.2)
        }
        p.addCurve(to: mix(last.3, corner), control1: mix(last.1, third(left, corner, 1 / 3)), control2: mix(last.2, third(left, corner, 2 / 3)))
        p.closeSubpath()
        return p
    }

    override init() { super.init(); build() }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("not used") }

    private func build() {
        bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        // Hops and squashes are made about a point near its belly.
        box.bounds = bounds; box.anchorPoint = pt(0.5, 0.82); box.position = pt(50, 82)
        addSublayer(box)

        for l in [tailRim, bodyRim] {
            l.fillColor = NSColor.white.cgColor; l.strokeColor = NSColor.white.cgColor; l.lineWidth = 9; l.lineJoin = .round
            rim.addSublayer(l)
        }
        rim.frame = bounds; rim.opacity = 0
        rim.shadowOpacity = 0.35; rim.shadowRadius = 5; rim.shadowOffset = CGSize(width: 0, height: 3)
        box.addSublayer(rim)

        tail.path = PetLayer.tailUp.path; tailRim.path = tail.path
        tail.fillColor = bodyBottom.cgColor
        box.addSublayer(tail)

        bodyFill.frame = bounds
        bodyFill.colors = [bodyTop.cgColor, petAccent.cgColor, bodyBottom.cgColor]
        bodyFill.locations = [0.12, 0.5, 0.86]
        bodyFill.startPoint = pt(0.36, 0.0); bodyFill.endPoint = pt(0.60, 1.0)
        bodyShape.path = PetLayer.bodyPath(pt(46.5, 48), 34, 31.5, nose: 0); bodyRim.path = bodyShape.path
        bodyFill.mask = bodyShape
        box.addSublayer(bodyFill)

        shine.path = ellipse(.zero, 11, 4.6)
        shine.fillColor = NSColor.white.withAlphaComponent(0.34).cgColor
        shine.position = pt(33, 25.5)
        shine.transform = CATransform3DMakeRotation(-0.42, 0, 0, 1)
        box.addSublayer(shine)

        face.bounds = bounds; face.position = pt(50, 50)
        box.addSublayer(face)
        for c in PetLayer.eyeAt {
            let white = CAShapeLayer()
            white.path = ellipse(.zero, 10.6, 11.6); white.fillColor = NSColor.white.cgColor; white.position = c
            let pupil = CAShapeLayer()
            pupil.path = ellipse(.zero, 6.0, 6.8); pupil.fillColor = ink.cgColor
            let glint = CAShapeLayer()
            glint.path = ellipse(.zero, 2.0, 2.0); glint.fillColor = NSColor.white.cgColor; glint.position = pt(-2.0, -2.6)
            pupil.addSublayer(glint)
            white.addSublayer(pupil)
            face.addSublayer(white)
            let lid = CAShapeLayer()                    // a closed eye
            lid.path = PetLayer.lidPath(bend: 5); lid.position = c
            lid.fillColor = nil; lid.strokeColor = ink.cgColor; lid.lineWidth = 4; lid.lineCap = .round; lid.opacity = 0
            face.addSublayer(lid)
            whites.append(white); pupils.append(pupil); lids.append(lid)
        }
        mouth.path = PetLayer.mouthPath(3.2)
        mouth.position = pt(46.5, 63.5)
        mouth.fillColor = nil; mouth.strokeColor = ink.withAlphaComponent(0.85).cgColor; mouth.lineWidth = 2.4; mouth.lineCap = .round
        face.addSublayer(mouth)
        for x in [22.5, 70.5] as [CGFloat] {
            let k = CAShapeLayer()
            k.path = ellipse(.zero, 5, 3.4); k.position = pt(x, 58)
            k.fillColor = NSColor(srgbRed: 1, green: 0.45, blue: 0.38, alpha: 0.55).cgColor
            face.addSublayer(k); cheeks.append(k)
        }
        zzz.position = pt(80, 22); zzz.opacity = 0
        for i in 0..<2 {
            let z = CAShapeLayer(), s: CGFloat = i == 0 ? 6 : 8.5
            let p = CGMutablePath()
            p.move(to: pt(-s / 2, -s / 2)); p.addLine(to: pt(s / 2, -s / 2)); p.addLine(to: pt(-s / 2, s / 2)); p.addLine(to: pt(s / 2, s / 2))
            z.path = p; z.strokeColor = NSColor.white.withAlphaComponent(0.8).cgColor; z.fillColor = nil
            z.lineWidth = i == 0 ? 2 : 2.4; z.lineCap = .round; z.lineJoin = .round
            z.position = pt(CGFloat(i) * 11, CGFloat(i) * -12)
            zzz.addSublayer(z)
        }
        addSublayer(zzz)
        setSide(28)
    }

    private static func lidPath(bend: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: pt(-7.5, -bend / 3)); p.addQuadCurve(to: pt(7.5, -bend / 3), control: pt(0, bend))
        return p
    }
    private static func mouthPath(_ bend: CGFloat, half: CGFloat = 5) -> CGPath {
        let p = CGMutablePath()
        p.move(to: pt(-half, 0)); p.addQuadCurve(to: pt(half, 0), control: pt(0, bend * 1.7))
        return p
    }

    /// The size it is drawn at, in points. Shapes are rasterised for that size, so they stay sharp.
    func setSide(_ s: CGFloat, backing b: CGFloat? = nil) {
        side = s
        if let b { backing = b }
        let scale = backing * s / 100
        func each(_ l: CALayer) { l.contentsScale = max(0.5, scale); l.sublayers?.forEach(each); if let m = l.mask { each(m) } }
        each(self)
        // Too small to read below this size.
        let detail: Float = s >= 34 ? 1 : 0
        mouth.opacity = detail; cheeks.forEach { $0.opacity = mood == .stopped ? 0 : detail }
    }

    // MARK: moods

    func set(_ m: Mood, animated: Bool = true) {
        guard m != mood else { return }
        mood = m
        let quick = animated && !PetLayer.still ? 0.22 : 0
        CATransaction.begin()
        CATransaction.setAnimationDuration(quick)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        if quick == 0 { CATransaction.setDisableActions(true) }

        box.removeAnimation(forKey: "breathe"); box.removeAnimation(forKey: "sway")
        zzz.removeAllAnimations(); zzz.sublayers?.forEach { $0.removeAllAnimations() }

        // Eyes
        var open: CGFloat = 1, bend: CGFloat?
        switch m {
        case .calm, .busy, .typing: open = 1
        case .asking: open = 1.12
        case .asleep, .blind: bend = 5
        case .happy: bend = -6
        case .sorry: open = 0.82
        case .stopped: bend = 0.01
        }
        for i in 0..<2 {
            whites[i].opacity = bend == nil ? 1 : 0
            whites[i].transform = CATransform3DMakeScale(min(1.06, open), open, 1)
            lids[i].opacity = bend == nil ? 0 : 1
            if let bend { lids[i].path = PetLayer.lidPath(bend: bend) }
        }
        mouth.path = m == .asking ? PetLayer.mouthPath(0.6, half: 3) : m == .sorry ? PetLayer.mouthPath(-2.6) : m == .happy ? PetLayer.mouthPath(5, half: 6)
            : m == .stopped || m == .blind || m == .asleep ? PetLayer.mouthPath(0.4, half: 3.4) : PetLayer.mouthPath(3.2)

        // Body: grey when it is stopped, curled up when it sleeps
        bodyFill.colors = m == .stopped ? [greyTop.cgColor, greyBottom.cgColor, greyBottom.cgColor] : [bodyTop.cgColor, petAccent.cgColor, bodyBottom.cgColor]
        tail.fillColor = (m == .stopped ? greyBottom : bodyBottom).cgColor
        box.opacity = m == .asleep || m == .blind ? 0.86 : 1
        let curled = m == .asleep
        face.position = curled ? pt(51, 43) : m == .sorry ? pt(50, 53) : pt(50, 50)
        shine.position = curled ? pt(35, 20) : pt(33, m == .sorry ? 28.5 : 25.5)
        cheeks.forEach { $0.opacity = m == .stopped || side < 34 ? 0 : 1 }
        CATransaction.commit()
        shape(quick)
        applyGaze(0.18)
        if animated { live() }
    }

    private func shape(_ secs: Double) {
        let curled = mood == .asleep
        let body = PetLayer.bodyPath(curled ? pt(47, 40) : pt(46.5, mood == .sorry ? 51 : 48), curled ? 30 : 34, curled ? 28.5 : 31.5,
                                     nose: pointer && !curled ? 1 : 0)
        move(bodyShape, "path", to: body, secs); move(bodyRim, "path", to: body, secs)
        move(tail, "path", to: rest.path, secs); move(tailRim, "path", to: rest.path, secs)
    }

    /// Out on the screen it is Claude's cursor: the upper left of its body becomes the tip, and it gets a white edge.
    func setPointer(_ on: Bool, over secs: Double = 0.18) {
        guard on != pointer else { return }
        pointer = on
        CATransaction.begin(); CATransaction.setAnimationDuration(PetLayer.still ? 0 : secs)
        rim.opacity = on ? 1 : 0
        CATransaction.commit()
        shape(PetLayer.still ? 0 : secs)
    }

    private var rest: TailPose {
        switch mood {
        case .asleep: return PetLayer.tailNine
        case .stopped, .sorry: return PetLayer.tailLimp
        case .blind: return PetLayer.tailDown
        default: return PetLayer.tailUp
        }
    }

    private func move(_ l: CAShapeLayer, _ key: String, to v: CGPath, _ secs: Double) {
        if secs > 0 {
            let a = CABasicAnimation(keyPath: key)
            a.fromValue = l.presentation()?.path ?? l.path; a.toValue = v; a.duration = secs
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            l.add(a, forKey: key)
        }
        CATransaction.begin(); CATransaction.setDisableActions(true); l.path = v; CATransaction.commit()
    }

    /// The movement that goes with the mood. Loops are slow and few, and run in the render server.
    private func live() {
        tail.removeAnimation(forKey: "wag"); tailRim.removeAnimation(forKey: "wag")
        guard !PetLayer.still else { return }
        switch mood {
        case .busy: wag([PetLayer.tailUp, .init(base: pt(67, 63), out: 48, tip: pt(97, 80), into: 6)], every: 0.62, times: .infinity)
        case .asking: wag([PetLayer.tailUp, PetLayer.tailMid], every: 0.5, times: .infinity); hop(7)
        case .happy: wag([PetLayer.tailUp, PetLayer.tailDown], every: 0.24, times: 7); hop(12)
        case .typing: wag([PetLayer.tailUp, PetLayer.tailMid], every: 0.9, times: 3)
        case .sorry: tilt(-0.12, 1.6)
        case .asleep: breathe(4.2, 0.045, times: 40); snore()
        case .calm: wag([PetLayer.tailUp, PetLayer.tailMid], every: 1.5, times: 3); breathe(3.0, 0.03, times: 4)
        default: break
        }
    }

    // MARK: small movements

    func wag(_ poses: [TailPose], every secs: Double, times: Float) {
        guard !PetLayer.still else { return }
        let a = CAKeyframeAnimation(keyPath: "path")
        a.values = (poses + [poses[0]]).map(\.path)
        a.duration = secs; a.repeatCount = times
        a.timingFunctions = poses.map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 60, preferred: 30)
        tail.add(a, forKey: "wag"); tailRim.add(a, forKey: "wag")
    }

    private func breathe(_ secs: Double, _ depth: CGFloat, times: Float) {
        let a = CAKeyframeAnimation(keyPath: "transform")
        a.values = [CATransform3DIdentity, CATransform3DMakeScale(1 + depth * 0.6, 1 - depth, 1), CATransform3DIdentity].map { NSValue(caTransform3D: $0) }
        a.duration = secs; a.repeatCount = times
        a.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 20)
        box.add(a, forKey: "breathe")
    }

    /// A little jump with a squash before and after it.
    func hop(_ height: CGFloat = 9) {
        guard !PetLayer.still else { return }
        func t(_ dy: CGFloat, _ sx: CGFloat, _ sy: CGFloat) -> NSValue {
            NSValue(caTransform3D: CATransform3DScale(CATransform3DMakeTranslation(0, dy, 0), sx, sy, 1))
        }
        let a = CAKeyframeAnimation(keyPath: "transform")
        a.values = [t(0, 1, 1), t(0, 1.10, 0.88), t(-height, 0.94, 1.08), t(0, 1.08, 0.91), t(-height * 0.16, 0.99, 1.01), t(0, 1, 1)]
        a.keyTimes = [0, 0.16, 0.44, 0.70, 0.86, 1]
        a.duration = 0.52
        a.timingFunctions = (0..<5).map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }
        box.add(a, forKey: "hop")
    }

    func tilt(_ angle: CGFloat, _ secs: Double) {
        guard !PetLayer.still else { return }
        let a = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        a.values = [0, angle, angle, 0]; a.keyTimes = [0, 0.18, 0.8, 1]; a.duration = secs
        a.timingFunctions = (0..<3).map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }
        a.isAdditive = true
        box.add(a, forKey: "tilt")
    }

    /// Lands after a swim: comes in from the side of the screen it was on.
    func arrive(from dx: CGFloat) {
        guard !PetLayer.still else { return }
        let a = CASpringAnimation(perceptualDuration: 0.42, bounce: 0.35)
        a.keyPath = "transform"
        a.fromValue = NSValue(caTransform3D: CATransform3DScale(CATransform3DMakeTranslation(dx < 0 ? -14 : 14, 22, 0), 0.4, 0.4, 1))
        a.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        a.duration = a.settlingDuration
        box.add(a, forKey: "arrive")
    }

    func blink(twice: Bool = false) {
        guard whites[0].opacity > 0 else { return }
        for w in whites {
            let a = CAKeyframeAnimation(keyPath: "transform.scale.y")
            a.values = twice ? [1, 0.06, 1, 1, 0.06, 1] : [1, 0.06, 1]
            a.keyTimes = twice ? [0, 0.16, 0.36, 0.56, 0.74, 1] : [0, 0.42, 1]
            a.duration = twice ? 0.42 : 0.17
            w.add(a, forKey: "blink")
        }
    }

    /// Its eyes run over the screen, line by line: Claude is reading it.
    func scan() {
        guard whites[0].opacity > 0, !PetLayer.still, pupils[0].animation(forKey: "scan") == nil else { return }
        for p in pupils {
            let a = CAKeyframeAnimation(keyPath: "position")
            let row: [CGPoint] = [pt(0, 0), pt(-4.4, -2.6), pt(4.4, -2.6), pt(-4.4, 0.6), pt(4.4, 0.6), pt(-4.4, 3.4), pt(4.4, 3.4), pt(0, 0)]
            a.values = row.map { NSValue(point: $0) }
            a.keyTimes = [0, 0.10, 0.32, 0.40, 0.60, 0.68, 0.88, 1]
            a.duration = 0.95; a.isAdditive = true
            p.add(a, forKey: "scan")
        }
    }

    private func snore() {
        for (i, z) in (zzz.sublayers ?? []).enumerated() {
            let up = CABasicAnimation(keyPath: "transform.translation.y"); up.fromValue = 8; up.toValue = -6
            let fade = CAKeyframeAnimation(keyPath: "opacity"); fade.values = [0, 1, 0]; fade.keyTimes = [0, 0.45, 1]
            let g = CAAnimationGroup()
            g.animations = [up, fade]; g.duration = 2.8; g.repeatCount = 30; g.beginTime = CACurrentMediaTime() + Double(i) * 0.7
            g.fillMode = .backwards
            g.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 20)
            z.opacity = 0
            z.add(g, forKey: "snore")
        }
        zzz.opacity = 1
    }

    // MARK: eyes

    /// Where it looks: -1…1 to the left and right, up and down.
    func look(_ g: CGPoint, over secs: Double = 0.12) {
        let g = pt(max(-1, min(1, g.x)), max(-1, min(1, g.y)))
        if abs(g.x - gaze.x) < 0.02, abs(g.y - gaze.y) < 0.02 { return }
        gaze = g
        applyGaze(secs)
    }

    private func applyGaze(_ secs: Double) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(PetLayer.still ? 0 : secs)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        let g = mood == .typing ? pt(gaze.x * 0.3, 0.9) : gaze
        for p in pupils { p.position = pt(g.x * 4.2, g.y * 4.4) }
        if mood != .asleep, mood != .sorry { face.position = pt(50 + g.x * 2.6, 50 + g.y * 2.0) }
        CATransaction.commit()
    }

    /// Stops everything that moves (the screen went dark, or nobody can see the pet).
    func freeze() {
        func each(_ l: CALayer) { l.removeAllAnimations(); l.sublayers?.forEach(each); if let m = l.mask { each(m) } }
        each(self)
        CATransaction.begin(); CATransaction.setDisableActions(true); zzz.opacity = 0; CATransaction.commit()
    }
    func thaw() { live() }

    /// A short sign of life now and then; the island calls it every few seconds while someone is there.
    func fidget() {
        switch Int.random(in: 0..<10) {
        case 0: wag([PetLayer.tailUp, PetLayer.tailMid], every: 1.3, times: 2)
        case 1: blink(twice: true)
        case 2: blink(); tilt(.random(in: -0.10...0.10), 1.4)
        default: blink()
        }
    }
}
