import AppKit
import QuartzCore

// The one small sign beside the notch: three beads that are there in every state and only change their places.
// Listening: drawn out into bars, as tall as the voice is loud. Waiting: three grey dots in a row, like the "…" of a
// sentence that is not finished. Working: they go round, slowly. Muted: the middle one is a stroke through the row.
// Shape and brightness tell the states apart, colour only adds to it. Every movement runs in the system's render
// server; while nothing changes, Claude9 does nothing for it, and only "working" moves at all.

final class EarSign: CALayer {
    enum Show: Equatable { case off, listening, waiting, working, muted }

    static let side: CGFloat = 18
    /// How long a change glides.
    private static let glide = 0.25
    /// How long a state stays at least, and how long listening goes on before it is seen to rest. A pause for breath, or a
    /// decision that is taken back within this time, is never seen.
    private static let holds = 0.5

    private var beads = [CALayer(), CALayer(), CALayer()]       // from left to right, except while they go round
    private(set) var shown = Show.off           // what can be seen
    private var wanted = Show.off               // what it was told last
    private var turn = 0                        // counts the changes: one that was held back is dropped when another came
    private var since: UInt64 = 0               // when `shown` last changed
    private var tall = (mid: CGFloat(0), sides: CGFloat(0)), before: CGFloat = 0, room: Float = 0
    private var frozen = false, awake = true

    private static let grey = NSColor(white: 1, alpha: 0.62).cgColor, faint = NSColor(white: 1, alpha: 0.42).cgColor
    private static let quiet: (mid: CGFloat, sides: CGFloat) = (11, 6), loud: (mid: CGFloat, sides: CGFloat) = (18, 14)

    override init() { super.init(); build() }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("not used") }

    private func build() {
        bounds = CGRect(x: 0, y: 0, width: EarSign.side, height: EarSign.side)
        for b in beads { b.opacity = 0; b.allowsEdgeAntialiasing = true; addSublayer(b) }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(motionChanged),
                                                          name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    // MARK: what it shows

    /// Main thread. Can be called as often as one likes, also with what is shown already.
    func show(_ s: Show) {
        guard s != wanted else { return }
        wanted = s; turn += 1
        let n = turn, late = delay(s)
        if late <= 0 { change(); return }
        // The only thing that ever waits here: one call, for one change that came too soon after another.
        DispatchQueue.main.asyncAfter(deadline: .now() + late) { [weak self] in if let self, self.turn == n { self.change() } }
    }

    private func delay(_ s: Show) -> Double {
        // Whether the microphone is on is never told late.
        if s == shown || s == .off || s == .muted || shown == .off || shown == .muted || PetLayer.still && s != .waiting { return 0 }
        let left = EarSign.holds - msSince(since) / 1000
        return s == .waiting && shown == .listening ? EarSign.holds : left
    }

    private func change() {
        guard wanted != shown else { return }
        let was = shown
        shown = wanted; since = nowNs(); tall = EarSign.quiet; before = 0
        guard awake else { return }             // nobody sees it: it is put right when it comes back
        if was == .working { settle() }
        place(from: was, PetLayer.still ? 0 : EarSign.glide)
    }

    /// Puts every bead where it belongs in this state.
    private func place(from was: Show, _ secs: Double) {
        guard shown != .off else { for b in beads { move(b, "opacity", 0, secs) }; return }
        for (i, b) in beads.enumerated() {
            let mid = i == 1
            var at = pt(4 + CGFloat(i) * 5, 9), size = CGSize(width: 3.4, height: 3.4), color = EarSign.grey, turned: CGFloat = 0
            switch shown {
            case .listening: size.height = mid ? tall.mid : tall.sides; color = petAccent.cgColor
            case .working: at = EarSign.onRing(i); size = CGSize(width: 4.2, height: 4.2); color = petAccent.cgColor
            case .muted: if mid { size = CGSize(width: 2, height: 17); turned = -.pi / 4 } else { color = EarSign.faint }
            case .waiting, .off: break
            }
            let t = was == .off ? 0 : secs      // out of nothing it only fades in, already in its shape
            move(b, "position", NSValue(point: at), t)
            move(b, "bounds.size", NSValue(size: size), t)
            move(b, "cornerRadius", size.width / 2, t)
            move(b, "backgroundColor", color, t)
            move(b, "transform.rotation.z", turned, t)
            move(b, "opacity", 1, secs)
        }
        if shown == .working, !PetLayer.still { goRound(after: secs) }
    }

    /// Left, top, right: from the row each one has a short way there.
    private static let angles: [CGFloat] = [5 * .pi / 6, -.pi / 2, .pi / 6]
    private static func onRing(_ i: Int) -> CGPoint { pt(9 + 5.4 * cos(angles[i]), 9 + 5.4 * sin(angles[i])) }

    /// The one endless movement: a turn in three seconds, always at the same pace.
    private func goRound(after secs: Double) {
        for (i, b) in beads.enumerated() {
            let p = CGMutablePath(), a = EarSign.angles[i]
            p.addArc(center: pt(9, 9), radius: 5.4, startAngle: a, endAngle: a + 2 * .pi, clockwise: false)
            let r = CAKeyframeAnimation(keyPath: "position")
            r.path = p; r.calculationMode = .paced; r.duration = 3; r.repeatCount = .infinity
            r.beginTime = b.convertTime(CACurrentMediaTime(), from: nil) + secs
            r.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
            b.add(r, forKey: "round")
        }
    }

    /// Ends the going round where the beads just are, and names them from left to right again, so that none has to cross another.
    private func settle() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for b in beads { let p = b.presentation()?.position ?? b.position; b.removeAnimation(forKey: "round"); b.removeAnimation(forKey: "position"); b.position = p }
        CATransaction.commit()
        beads.sort { $0.position.x < $1.position.x }
    }

    /// From wherever it is just now, also in the middle of another change.
    private func move(_ b: CALayer, _ key: String, _ to: Any, _ secs: Double) {
        let from = (b.presentation() ?? b).value(forKeyPath: key)
        CATransaction.begin(); CATransaction.setDisableActions(true); b.setValue(to, forKeyPath: key); CATransaction.commit()
        guard secs > 0, let from, !(from as AnyObject).isEqual(to) else { b.removeAnimation(forKey: key); return }
        let a = CABasicAnimation(keyPath: key)
        a.fromValue = from; a.toValue = to; a.duration = secs
        a.timingFunction = CAMediaTimingFunction(name: secs < 0.2 ? .easeOut : .easeInEaseOut)
        b.add(a, forKey: key)
    }

    // MARK: the voice

    /// Main thread, up to 20 times a second. In a quiet room this is a few comparisons and nothing is drawn.
    func level(_ v: Float) {
        guard shown == .listening, awake, !PetLayer.still else { return }
        // A fan or music is not a voice: what is there all the time counts as silence after a few seconds.
        let v = max(0, min(1, v.isFinite ? v : 0))
        room = min(v, room + 0.001, 0.35)
        let l = CGFloat(max(0, min(1, (v - room - 0.08) / 0.5)))
        let q = EarSign.quiet, f = EarSign.loud
        // The outer two follow one step behind, as if the sound spread from the middle.
        let to = (mid: q.mid + (f.mid - q.mid) * l, sides: q.sides + (f.sides - q.sides) * (l == 0 ? 0 : before))
        before = l
        if abs(to.mid - tall.mid) >= 0.5 || l == 0 && tall.mid != q.mid { tall.mid = to.mid; stretch(beads[1], to.mid) }
        if abs(to.sides - tall.sides) >= 0.5 || l == 0 && tall.sides != q.sides { tall.sides = to.sides; stretch(beads[0], to.sides); stretch(beads[2], to.sides) }
    }
    private func stretch(_ b: CALayer, _ h: CGFloat) { move(b, "bounds.size", NSValue(size: CGSize(width: 3.4, height: h)), 0.1) }

    // MARK: only while somebody can see it

    override var isHidden: Bool { didSet { look() } }
    override var opacity: Float { didSet { look() } }
    /// Put into a window again: Core Animation forgets endless movements when a layer leaves it.
    override func action(forKey event: String) -> CAAction? {
        if event == kCAOnOrderIn, awake, shown == .working { place(from: .off, 0) }
        return super.action(forKey: event)
    }
    /// As with the pet: the screen is locked or dark, nothing may move.
    func freeze() { frozen = true; look() }
    func thaw() { frozen = false; look() }

    private func look() {
        let now = !frozen && !isHidden && opacity > 0
        guard now != awake else { return }
        awake = now
        if awake { beads.sort { $0.position.x < $1.position.x }; place(from: .off, 0); return }
        // They stop where they are, so that nothing jumps while the island fades the sign out.
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for b in beads { let p = b.presentation()?.position ?? b.position; b.removeAllAnimations(); b.position = p }
        CATransaction.commit()
    }

    @objc private func motionChanged() { if awake, shown == .working { settle(); place(from: .off, 0) } }
}
