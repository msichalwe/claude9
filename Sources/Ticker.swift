import AppKit
import QuartzCore

// A small black list in the corner of the screen: what is being done on this Mac right now, one line per step, and how
// long each took. It comes with the first step and goes a few seconds after the last one. The word at its foot says who is
// at work: Claude9 by itself (no AI, at once), Claude, another program that is connected, or a bigger Claude in the background.

final class Ticker: NSObject {
    static let shared = Ticker()

    enum Level: Equatable {
        case instant, claude, session(String), job(String)
        var words: String {
            switch self {
            case .instant: return "Instant, without Claude"
            case .claude: let m = AgentHub.shared.model; return m.isEmpty ? "Claude" : "Claude · \(m.prefix(1).uppercased() + m.dropFirst())"
            case .session(let s): return s.isEmpty ? "A connected program" : s
            case .job(let s): return "Background · \(s)"
            }
        }
        var symbol: String {
            switch self { case .instant: return "bolt.fill"; case .claude: return "sparkle"; case .session: return "cable.connector"; case .job: return "hammer.fill" }
        }
        /// Lines of one row of work: the next one ends the one before.
        fileprivate var row: String { if case .job(let s) = self { return "job " + s }; return "screen" }
    }

    // MARK: any thread

    private static let lock = NSLock()
    private static var _from = Level.claude, _number = 0, _area = CGRect.zero, _shown = CGRect.zero
    /// Whose steps are running now. Set by the dispatcher, which runs them one at a time.
    static var from: Level { get { lock.lock(); defer { lock.unlock() }; return _from } set { lock.lock(); _from = newValue; lock.unlock() } }
    static var enabled: Bool {
        get { !offStage && !UserDefaults.standard.bool(forKey: "tickerOff") }
        set { UserDefaults.standard.set(!newValue, forKey: "tickerOff"); if !newValue { DispatchQueue.main.async { shared.leave() } } }
    }

    /// Something begins. `code`: it is a command, and looks like one.
    static func begin(_ text: String, code: Bool = false, as level: Level? = nil) {
        guard uiEnabled, enabled, !text.isEmpty else { return }
        let l = level ?? from, at = nowNs()
        DispatchQueue.main.async { shared.add(clean(text, 160), code, l, at) }
    }
    /// The step that has begun, said better.
    static func rename(_ text: String) {
        guard uiEnabled else { return }
        DispatchQueue.main.async { shared.rename(clean(text, 160)) }
    }
    /// The step on the screen has ended. Said twice, it counts once.
    static func end(_ ok: Bool, _ level: Level = .claude) {
        guard uiEnabled else { return }
        let at = nowNs()
        DispatchQueue.main.async { shared.finish(ok, level.row, at) }
    }

    /// Its window, for clicks that have to find what lies under it.
    static var windowNumbers: Set<Int> { lock.lock(); defer { lock.unlock() }; return _number == 0 ? [] : [_number] }
    /// The point (from the top left) is on it.
    static func covers(_ p: CGPoint) -> Bool { lock.lock(); defer { lock.unlock() }; return _area.contains(p) }
    /// Any thread: where it can be seen, also while it takes no clicks.
    static var areas: [CGRect] { lock.lock(); defer { lock.unlock() }; return [_shown] }
    /// Claude is about to click there: for a moment it takes no clicks and can hardly be seen.
    static func makeWay(at p: CGPoint) {
        guard covers(p) else { return }
        let work = { shared.stepAside() }
        if Thread.isMainThread { work() } else { DispatchQueue.main.sync(execute: work) }
    }

    // MARK: main thread

    private static let lineH: CGFloat = 19, foot: CGFloat = 20, side: CGFloat = 11, most = 4

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    /// An arc that goes round, a tick or a cross.
    private final class Mark: NSView {
        private let arc = CAShapeLayer(), sign = CAShapeLayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            layer = CALayer(); wantsLayer = true
            let p = CGMutablePath(); p.addArc(center: CGPoint(x: 6, y: 6), radius: 4.4, startAngle: 0, endAngle: .pi * 1.35, clockwise: false)
            arc.path = p; arc.strokeColor = petAccent.cgColor
            for l in [arc, sign] { l.frame = CGRect(x: 0, y: 0, width: 12, height: 12); l.fillColor = nil; l.lineWidth = 1.7; l.lineCap = .round; l.lineJoin = .round; layer?.addSublayer(l) }
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func viewDidMoveToWindow() {
            guard window != nil, CardLook.moves, !arc.isHidden else { return }
            let a = CABasicAnimation(keyPath: "transform.rotation.z")
            a.fromValue = 0; a.toValue = -CGFloat.pi * 2; a.duration = 0.8; a.repeatCount = .infinity
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            arc.add(a, forKey: "turn")
        }
        func done(_ ok: Bool) {
            CardLook.still {
                arc.isHidden = true; arc.removeAllAnimations()
                let p = CGMutablePath()
                if ok { p.move(to: CGPoint(x: 2, y: 6)); p.addLine(to: CGPoint(x: 4.8, y: 3.2)); p.addLine(to: CGPoint(x: 10.2, y: 9.4)) }
                else { p.move(to: CGPoint(x: 3, y: 3)); p.addLine(to: CGPoint(x: 9, y: 9)); p.move(to: CGPoint(x: 9, y: 3)); p.addLine(to: CGPoint(x: 3, y: 9)) }
                sign.path = p; sign.strokeColor = (ok ? CardLook.green : CardLook.red).cgColor
            }
            guard CardLook.moves else { return }
            let a = CABasicAnimation(keyPath: "strokeEnd"); a.fromValue = 0; a.duration = 0.2; a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            sign.add(a, forKey: "draw")
        }
    }

    private final class Line {
        let view = NSView(), mark = Mark(frame: NSRect(x: 0, y: 3, width: 12, height: 12)), label = islandLabel(11.5, .medium, 1), time = islandLabel(10.5, .regular, 0.45)
        let level: Level, began: UInt64
        var ended: UInt64 = 0
        var y: CGFloat = 0, v: CGFloat = 0, to: CGFloat = 0, a: CGFloat = 0, toA: CGFloat = 1
        init(_ text: String, _ code: Bool, _ l: Level, _ at: UInt64) {
            level = l; began = at
            view.wantsLayer = true
            time.font = CardLook.digits(10.5); time.alignment = .right
            for v in [mark, label, time] as [NSView] { view.addSubview(v) }
            say(text, code)
        }
        func say(_ s: String, _ code: Bool) {
            label.font = code ? NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular) : islandFont(11.5, .medium)
            label.stringValue = s; label.lineBreakMode = .byTruncatingTail; label.maximumNumberOfLines = 1
        }
        var wish: CGFloat { 18 + CardLook.width(label.stringValue, label.font!) + 10 + 38 }
        /// How long it has taken so far; nothing for what has only just begun.
        func clock(_ now: UInt64) {
            let s = Double((ended == 0 ? now : ended) &- began) / 1e9
            let t = ended == 0 && s < 1 ? "" : s < 0.0995 ? "\(max(1, Int((s * 1000).rounded()))) ms" : s < 10 ? String(format: "%.1f s", s) : s < 60 ? "\(Int(s)) s" : "\(Int(s) / 60):" + String(format: "%02d", Int(s) % 60)
            if time.stringValue != t { time.stringValue = t }
        }
    }

    /// Takes the pointer: hovering keeps it there, a click opens the workspace, a drag moves it.
    private final class Face: NSView {
        var onHover: (Bool) -> Void = { _ in }, onClick: () -> Void = {}, onDrag: (CGPoint?, Bool) -> Void = { _, _ in }, menuMaker: () -> NSMenu = { NSMenu() }
        private var from: CGPoint?, moved = false
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with e: NSEvent) { onHover(true) }
        override func mouseExited(with e: NSEvent) { onHover(false) }
        override func mouseDown(with e: NSEvent) { from = NSEvent.mouseLocation; moved = false }
        override func mouseDragged(with e: NSEvent) {
            guard let f = from else { return }
            let p = NSEvent.mouseLocation
            if !moved, hypot(p.x - f.x, p.y - f.y) < 4 { return }
            moved = true; onDrag(CGPoint(x: p.x - f.x, y: p.y - f.y), false); from = p
        }
        override func mouseUp(with e: NSEvent) { if moved { onDrag(nil, true) } else if from != nil { onClick() }; from = nil }
        override func menu(for e: NSEvent) -> NSMenu? { menuMaker() }
    }

    private var panel: Panel?, lines: [Line] = [], timer: Timer?
    private let face = Face(), sign = NSImageView(), who = islandLabel(10, .regular, 0.5)
    private var spot: CGPoint?                      // its lower left corner, once the person has put it somewhere
    private var w: CGFloat = 200, wv: CGFloat = 0, h: CGFloat = 0, hv: CGFloat = 0, a: CGFloat = 0
    private var up = false, hover = false, lastEnd: UInt64 = 0, asideUntil: UInt64 = 0
    /// What it shows, for the tests.
    var plain: String { up ? lines.filter { $0.toA > 0 }.map { ($0.ended == 0 ? "… " : "") + $0.label.stringValue }.joined(separator: "\n") + "\n" + who.stringValue : "(not there)" }

    private func make() -> Panel {
        if let panel { return panel }
        let p = Panel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 40), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        p.appearance = NSAppearance(named: .darkAqua)
        face.wantsLayer = true
        face.layer?.cornerRadius = 14; face.layer?.cornerCurve = .continuous; face.layer?.masksToBounds = true
        sign.contentTintColor = petAccent; sign.imageScaling = .scaleProportionallyDown
        face.addSubview(sign); face.addSubview(who)
        face.setAccessibilityElement(true); face.setAccessibilityRole(.group); face.setAccessibilityLabel("What Claude9 is doing")
        face.onHover = { [weak self] on in self?.hover = on; if !on { self?.lastEnd = nowNs() } }
        face.onClick = { Workspace.shared.show() }
        face.onDrag = { [weak self] by, done in self?.drag(by, done) }
        face.menuMaker = { [weak self] in
            let m = NSMenu()
            for (t, s) in [("Open the Workspace", #selector(Ticker.openAll)), ("Back to Its Corner", #selector(Ticker.goHome)), ("Do Not Show Steps Here", #selector(Ticker.turnOff))] { m.addItem(withTitle: t, action: s, keyEquivalent: "").target = self }
            return m
        }
        face.frame = NSRect(x: 0, y: 0, width: 200, height: 40)
        p.contentView = GlassPane(face, round: 14)
        if let s = UserDefaults.standard.string(forKey: "tickerSpot"), !testMode { spot = NSPointFromString(s) }
        panel = p
        return p
    }
    @objc private func openAll() { Workspace.shared.show() }
    @objc private func goHome() { spot = nil; UserDefaults.standard.removeObject(forKey: "tickerSpot"); run() }
    @objc private func turnOff() { Ticker.enabled = false; Bar.shared.append("Steps are no longer shown in the corner. The C9 menu brings them back.", .note) }

    private func add(_ text: String, _ code: Bool, _ level: Level, _ at: UInt64) {
        if Safety.shared.stopped { return }
        _ = make()
        finish(true, level.row, at)                         // the one before it is over
        if !up { lines.forEach { $0.view.removeFromSuperview() }; lines = []; h = 0; hv = 0; a = 0 }
        let l = Line(text, code, level, at)
        l.y = Ticker.foot - 9; l.view.alphaValue = 0
        face.addSubview(l.view, positioned: .below, relativeTo: sign)
        lines.append(l)
        let live = lines.filter { $0.toA > 0 }
        for old in live.dropLast(Ticker.most) { old.toA = 0 }
        foot(level)
        up = true
        run(); tock()
    }
    private func foot(_ l: Level) {
        guard who.stringValue != l.words else { return }
        if !who.stringValue.isEmpty { CardLook.soften(who) }
        who.stringValue = l.words
        sign.image = NSImage(systemSymbolName: l.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 8, weight: .semibold))
    }
    private func rename(_ text: String) {
        guard let l = lines.last(where: { $0.ended == 0 && $0.level.row == "screen" }), l.label.stringValue != text else { return }
        CardLook.soften(l.label); l.say(text, false); run()
    }
    private func finish(_ ok: Bool, _ row: String, _ at: UInt64) {
        for l in lines where l.ended == 0 && l.level.row == row {
            l.ended = max(at, l.began + 1); l.mark.done(ok); l.clock(at)
            l.label.textColor = CardLook.white(ok ? 0.72 : 1)
            lastEnd = nowNs()
        }
    }
    private func leave() { guard up else { return }; up = false; run() }

    /// The clocks of what is running, and the time to go.
    private func tock() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = nowNs(), going = self.lines.filter { $0.ended == 0 }
            going.forEach { $0.clock(now) }
            // Nobody says that it has ended, and nobody is at work any more.
            if !going.isEmpty, !AgentHub.shared.running, !Local.shared.running, going.allSatisfy({ $0.level.row == "screen" && msSince($0.began) > 6000 }) { self.finish(true, "screen", now) }
            if Safety.shared.stopped { going.forEach { self.finish(false, $0.level.row, now) } }
            if going.isEmpty, !self.hover, msSince(self.lastEnd) > 3400 { self.leave() }
            if !self.up { self.timer?.invalidate(); self.timer = nil }
        }
        RunLoop.main.add(t, forMode: .common); timer = t
    }

    // MARK: place and motion

    private func run() { Motion.shared.run(self) { [weak self] dt in self?.move(dt) ?? false }; if !Motion.on { _ = move(60) } }

    private func home(_ size: CGSize) -> CGPoint {
        let s = spot.flatMap { p in NSScreen.screens.first { $0.frame.insetBy(dx: -4, dy: -4).contains(p) } } ?? NSScreen.screens.first
        guard let f = s?.visibleFrame else { return .zero }
        let p = spot ?? CGPoint(x: f.minX + 16, y: f.minY + 16)
        return CGPoint(x: min(max(p.x, f.minX + 4), f.maxX - size.width - 4), y: min(max(p.y, f.minY + 4), f.maxY - size.height - 4))
    }

    private func move(_ dt: Double) -> Bool {
        guard let panel else { return false }
        let live = lines.filter { $0.toA > 0 }, T = Ticker.self
        for (k, l) in live.reversed().enumerated() { l.to = T.foot + CGFloat(k) * T.lineH }
        for l in lines where l.toA == 0 { l.to = T.foot + CGFloat(live.count) * T.lineH }
        let toW = min(max(live.map(\.wish).max() ?? 0, CardLook.width(who.stringValue, who.font!) + 18, 150), 320) + T.side * 2
        let toH = T.foot + CGFloat(max(live.count, 1)) * T.lineH + 7
        var busy = false
        func spring(_ x: inout CGFloat, _ v: inout CGFloat, _ to: CGFloat) {
            if !Motion.on || dt > 1 { x = to; v = 0; return }
            var left = CGFloat(dt)
            while left > 0 { let d = min(left, 1 / 240); v += ((to - x) * 560 - v * 42) * d; x += v * d; left -= d }
            if abs(to - x) < 0.2, abs(v) < 4 { x = to; v = 0 } else { busy = true }
        }
        func ease(_ x: inout CGFloat, _ to: CGFloat, _ speed: Double) {
            if !Motion.on || dt > 1 { x = to; return }
            x += (to - x) * CGFloat(1 - exp(-dt * speed))
            if abs(to - x) < 0.01 { x = to } else { busy = true }
        }
        if h == 0 { h = toH - 6; w = toW }                  // it opens nearly at its size
        spring(&w, &wv, toW); spring(&h, &hv, toH); ease(&a, up ? 1 : 0, up ? 26 : 11)
        CardLook.still {
            let size = CGSize(width: w.rounded(), height: h.rounded()), o = home(CGSize(width: toW, height: toH)), f = NSRect(origin: o, size: size)
            if panel.frame != f { panel.setFrame(f, display: false) }
            for l in lines {
                spring(&l.y, &l.v, l.to); ease(&l.a, l.toA, 16)
                let wide = size.width - T.side * 2
                l.view.frame = NSRect(x: T.side, y: l.y, width: wide, height: T.lineH)
                l.label.frame = NSRect(x: 17, y: 1, width: max(20, wide - 17 - 42), height: 16)
                l.time.frame = NSRect(x: wide - 46, y: 1.5, width: 48, height: 14)
                l.view.alphaValue = l.a
            }
            sign.frame = NSRect(x: T.side, y: 5.5, width: 12, height: 10); who.frame = NSRect(x: T.side + 15, y: 4, width: size.width - T.side * 2 - 15, height: 13)
        }
        lines.removeAll { l in let gone = l.toA == 0 && l.a == 0; if gone { l.view.removeFromSuperview() }; return gone }
        panel.alphaValue = nowNs() < asideUntil ? 0.12 : a
        if up, !panel.isVisible { if backstage { panel.level = .normal; panel.orderBack(nil) } else { panel.orderFrontRegardless() } }
        if !up, a == 0 { panel.orderOut(nil); lines.forEach { $0.view.removeFromSuperview() }; lines = []; who.stringValue = "" }
        if !busy { panel.invalidateShadow() }
        publish()
        return busy
    }

    private func publish() {
        guard let panel else { return }
        let top = NSScreen.screens.first?.frame.maxY ?? 0, f = panel.frame, on = panel.isVisible
        Ticker.lock.lock(); Ticker._number = on ? panel.windowNumber : 0
        Ticker._shown = on ? CGRect(x: f.minX, y: top - f.maxY, width: f.width, height: f.height) : .zero
        Ticker._area = panel.ignoresMouseEvents ? .zero : Ticker._shown
        Ticker.lock.unlock()
    }

    private func drag(_ by: CGPoint?, _ done: Bool) {
        guard let panel else { return }
        if let by { spot = CGPoint(x: panel.frame.minX + by.x, y: panel.frame.minY + by.y); panel.setFrameOrigin(spot!); publish() }
        if done, let s = spot, !testMode { UserDefaults.standard.set(NSStringFromPoint(s), forKey: "tickerSpot") }
    }

    private func stepAside() {
        guard let panel, panel.isVisible else { return }
        asideUntil = nowNs() + 1_500_000_000
        panel.ignoresMouseEvents = true; panel.alphaValue = 0.12; publish()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.55) { [weak self] in
            guard let self, nowNs() >= self.asideUntil else { return }
            panel.ignoresMouseEvents = false; panel.alphaValue = self.a; self.publish()
        }
    }

    /// Tests: draws what it shows into a picture file.
    func picture(_ path: String) -> Bool {
        guard let v = panel?.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return false }
        v.cacheDisplay(in: v.bounds, to: r)
        return (try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))) != nil
    }
}
