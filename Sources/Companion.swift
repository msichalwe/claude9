import AppKit
import QuartzCore

/// The pet swims out of the notch to each control Claude acts on, and home again afterwards. When Claude works with
/// the real pointer, the pet swims along beside it; in the background it is Claude's own cursor and the real pointer
/// stays where the person left it. It is drawn by Claude9 only, on a window that every click passes through.
final class Companion {
    static let shared = Companion()
    private static let side: CGFloat = 36

    private var panel: IslandPanel?
    private let sea = HostView(frame: .zero)
    private let swimmer = CALayer()             // sits exactly at the point Claude acts on
    private let pet = PetLayer()
    private let bubble = CALayer(), bubbleText = CATextLayer()
    private var screen = CGRect.zero            // the screen it is on, in AppKit's coordinates
    private var out = false
    private var generation = 0
    private let font = islandFont(11.5, .semibold)

    private let lock = NSLock()
    private var _windowNumber = 0
    /// Any thread. Window number of the overlay (0 until first shown), so that hit tests can look past it.
    private(set) var windowNumber: Int {
        get { lock.lock(); defer { lock.unlock() }; return _windowNumber }
        set { lock.lock(); _windowNumber = newValue; lock.unlock() }
    }

    private var _seen: (from: CGRect, to: CGRect, until: UInt64) = (.null, .null, 0)
    /// Any thread: where it can be seen, on its way the whole way (points from the top left).
    var areas: [CGRect] { lock.lock(); defer { lock.unlock() }; return [nowNs() < _seen.until ? _seen.from.union(_seen.to) : _seen.to] }
    private func goes(to r: CGRect, over secs: Double) { lock.lock(); _seen = (_seen.to, r, nowNs() + UInt64(max(0, secs) * 1e9)); lock.unlock() }

    /// True when the cursor will actually be drawn (callers skip the lookups that only feed it otherwise).
    var active: Bool { uiEnabled && enabled }

    var enabled: Bool {
        get { testMode || !UserDefaults.standard.bool(forKey: "companionOff") }
        set {
            UserDefaults.standard.set(!newValue, forKey: "companionOff")
            if !newValue { DispatchQueue.main.async { self.generation += 1; self.goHome() } }
        }
    }

    /// Swims to a screen point (top-left origin) and shows a caption. Returns at once; the action does not wait for it.
    /// `pid`: the app it belongs to. When another app's window covers that place, the pet would seem to touch that
    /// window, so it stays at home.
    func show(at p: CGPoint, _ caption: String, in pid: pid_t = 0) {
        if pid != 0 { Parts.acting(pid, p, caption) }
        guard uiEnabled, enabled else { return }
        DispatchQueue.main.async {
            if pid != 0 {
                Island.shared.works(in: pid)
                if let top = Screen.top(at: p, skipping: Island.through(p)), top.pid != pid, !Screen.isSystemComponent(top.pid) {
                    if self.out { self.generation += 1; self.goHome() }
                    Island.shared.look(towards: p)
                    return
                }
            }
            self.showMain(p, caption)
        }
    }

    /// Swims along with the real pointer, which takes `secs` to get to `p`.
    func ride(to p: CGPoint, _ caption: String, over secs: Double) {
        guard uiEnabled, enabled else { return }
        DispatchQueue.main.async { self.showMain(p, caption, riding: secs) }
    }
    /// The real pointer has pressed there.
    func tap(at p: CGPoint) {
        guard uiEnabled, enabled else { return }
        DispatchQueue.main.async {
            guard self.out else { return }
            let top = NSScreen.screens.first?.frame.maxY ?? 0
            self.ripple(at: CGPoint(x: p.x - self.screen.minX, y: self.screen.maxY - (top - p.y)))
            self.pet.hop(5)
        }
    }

    private func build() -> IslandPanel {
        let p = IslandPanel(size: CGSize(width: 100, height: 100))
        p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)
        p.contentView = sea
        pet.anchorPoint = CGPoint(x: PetLayer.tip.x / 100, y: PetLayer.tip.y / 100)
        pet.position = .zero
        pet.transform = CATransform3DMakeScale(Companion.side / 100, Companion.side / 100, 1)
        pet.set(.busy, animated: false)
        pet.setPointer(true, over: 0)
        bubble.backgroundColor = NSColor(white: 0.07, alpha: 0.92).cgColor
        bubble.cornerRadius = 11; bubble.borderWidth = 1; bubble.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        bubble.shadowOpacity = 0.3; bubble.shadowRadius = 5; bubble.shadowOffset = CGSize(width: 0, height: 2)
        bubble.anchorPoint = .zero
        bubbleText.font = font; bubbleText.fontSize = 11.5; bubbleText.foregroundColor = NSColor.white.cgColor
        bubbleText.truncationMode = .end; bubbleText.anchorPoint = .zero
        bubble.addSublayer(bubbleText)
        swimmer.addSublayer(bubble); swimmer.addSublayer(pet)
        sea.layer?.addSublayer(swimmer)
        panel = p
        return p
    }

    private func quietly(_ f: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); f(); CATransaction.commit() }

    private func showMain(_ p: CGPoint, _ caption: String, riding: Double? = nil) {
        let panel = self.panel ?? build()
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let at = CGPoint(x: p.x, y: top - p.y)              // AppKit's coordinates
        guard let s = NSScreen.screens.first(where: { NSMouseInRect(at, $0.frame, false) }) ?? NSScreen.screens.first else { return }
        generation += 1
        let g = generation
        var from = swimmer.presentation()?.position ?? swimmer.position
        if !out || s.frame != screen {
            // It starts from the notch, or from the top of the screen when the notch is on another one.
            screen = s.frame
            panel.setFrame(s.frame, display: false)
            sea.frame = CGRect(origin: .zero, size: s.frame.size)
            let home = Island.shared.petOnScreen
            from = NSMouseInRect(home, s.frame, false) ? CGPoint(x: home.x - s.frame.minX - 10, y: s.frame.maxY - home.y - 10) : CGPoint(x: s.frame.width / 2, y: -30)
            quietly {
                swimmer.removeAllAnimations()
                swimmer.position = from; swimmer.opacity = 1
                pet.setSide(Companion.side, backing: s.backingScaleFactor)
                bubbleText.contentsScale = s.backingScaleFactor; bubble.contentsScale = s.backingScaleFactor
            }
            panel.orderFrontRegardless()
            windowNumber = panel.windowNumber
            if !out, !PetLayer.still {
                let grow = CASpringAnimation(perceptualDuration: 0.3, bounce: 0.3)
                grow.keyPath = "transform.scale"; grow.fromValue = 0.3; grow.toValue = Companion.side / 100; grow.duration = grow.settlingDuration
                pet.add(grow, forKey: "grow")
            }
            out = true
            Island.shared.pet(isOut: true)
        }
        var to = CGPoint(x: at.x - s.frame.minX, y: s.frame.maxY - at.y)
        if riding != nil { to.x += 13; to.y += 15 }         // beside the real pointer, not on top of it
        label(caption, at: to, in: s.frame.size)
        let d = swim(from: from, to: to, over: riding.map { $0 + 0.04 })
        var box = CGRect(x: 0, y: 0, width: Companion.side, height: Companion.side)
        if bubble.opacity > 0 { box = box.union(CGRect(origin: bubble.position, size: bubble.bounds.size)) }
        goes(to: box.insetBy(dx: -8, dy: -8).offsetBy(dx: p.x + to.x - (at.x - s.frame.minX), dy: p.y + to.y - (s.frame.maxY - at.y)), over: d + 0.1)
        pet.look(CGPoint(x: -0.9, y: -0.9), over: 0.1)
        if riding == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + d) { if self.generation == g { self.ripple(at: to); self.pet.hop(5) } }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) { if self.generation == g { self.goHome() } }
    }

    /// A curved way to the target. Returns how long it takes.
    private func swim(from: CGPoint, to: CGPoint, over secs: Double? = nil) -> Double {
        let dx = to.x - from.x, dy = to.y - from.y, dist = hypot(dx, dy)
        guard dist > 2, !PetLayer.still else { quietly { swimmer.position = to }; return 0.02 }
        let d = secs ?? min(0.44, 0.15 + Double(dist) / 4200)
        let bend = min(70, dist * 0.16) * (dx >= 0 ? 1 : -1)
        let path = CGMutablePath()
        path.move(to: from)
        path.addQuadCurve(to: to, control: CGPoint(x: (from.x + to.x) / 2 - dy / dist * bend, y: (from.y + to.y) / 2 + dx / dist * bend))
        let a = CAKeyframeAnimation(keyPath: "position")
        a.path = path; a.duration = d; a.calculationMode = .cubicPaced
        a.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0.05, 0.2, 1)
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        swimmer.add(a, forKey: "swim")
        quietly { swimmer.position = to }
        // It leans into the way it goes.
        let lean = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        lean.values = [0, max(-0.35, min(0.35, dx / 900)), 0]; lean.duration = d; lean.isAdditive = true
        pet.add(lean, forKey: "lean")
        return d
    }

    private func label(_ text: String, at p: CGPoint, in size: CGSize) {
        guard !text.isEmpty else { quietly { bubble.opacity = 0 }; return }
        let w = min(ceil((text as NSString).size(withAttributes: [.font: font]).width), 260), h: CGFloat = 22
        let full = w + 20
        // Right of the pet; on its left when it would leave the screen.
        let x = p.x + Companion.side + full + 8 > size.width ? -full - 6 : Companion.side * 0.92
        let y = p.y + Companion.side + h > size.height ? -h - 4 : Companion.side * 0.72
        quietly {
            bubble.opacity = 1
            bubble.bounds = CGRect(x: 0, y: 0, width: full, height: h); bubble.position = CGPoint(x: x, y: y)
            bubbleText.string = text
            bubbleText.frame = CGRect(x: 10, y: 3.5, width: w + 1, height: 16)
        }
    }

    /// A ring spreads from the point it has just reached.
    private func ripple(at p: CGPoint) {
        guard !PetLayer.still else { return }
        let ring = CAShapeLayer()
        ring.path = ellipse(.zero, 16, 16); ring.position = p
        ring.fillColor = petAccent.withAlphaComponent(0.18).cgColor; ring.strokeColor = petAccent.cgColor; ring.lineWidth = 2.5
        ring.opacity = 0
        sea.layer?.insertSublayer(ring, below: swimmer)
        let grow = CABasicAnimation(keyPath: "transform.scale"); grow.fromValue = 0.25; grow.toValue = 1.7
        let fade = CAKeyframeAnimation(keyPath: "opacity"); fade.values = [0.95, 0.7, 0]
        let g = CAAnimationGroup(); g.animations = [grow, fade]; g.duration = 0.5
        g.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ring.add(g, forKey: "ring")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { ring.removeFromSuperlayer() }
    }

    private func goHome() {
        guard out, let panel else { return }
        let g = generation
        let home = Island.shared.petOnScreen, from = swimmer.presentation()?.position ?? swimmer.position
        let near = NSMouseInRect(home, screen, false)
        let to = near ? CGPoint(x: home.x - screen.minX - 10, y: screen.maxY - home.y - 10) : CGPoint(x: screen.width / 2, y: -40)
        quietly { bubble.opacity = 0 }
        let d = swim(from: from, to: to)
        goes(to: .null, over: d + 0.1)
        if !PetLayer.still {
            let shrink = CABasicAnimation(keyPath: "transform.scale")
            shrink.fromValue = Companion.side / 100; shrink.toValue = 0.16; shrink.duration = d; shrink.fillMode = .forwards
            shrink.timingFunction = CAMediaTimingFunction(name: .easeIn)
            pet.add(shrink, forKey: "grow")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.02, d - 0.02)) {
            guard self.generation == g else { return }
            self.out = false
            panel.orderOut(nil)
            Island.shared.pet(isOut: false, from: from.x - to.x)
        }
    }
}

extension CGRect { var center: CGPoint { CGPoint(x: midX, y: midY) } }
