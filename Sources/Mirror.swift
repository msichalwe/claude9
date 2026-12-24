import AppKit
import QuartzCore
import ScreenCaptureKit

// A small floating window with a live miniature of the window Claude works in, for as long as another app is in front.
// It drops out of the notch into a corner of the screen and shrinks back into it. The picture comes from one
// ScreenCaptureKit stream of that single window; frames go to a layer as they are, nothing is copied, kept or written.
//
// (Inside this module `Mirror` is this class. The one that looks into Swift values is `Swift.Mirror`.)

private func white(_ a: CGFloat) -> NSColor { NSColor.white.withAlphaComponent(ink(a)) }
private func quietly(_ f: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); f(); CATransaction.commit() }
/// A label shows only the first line of a text, so there is only one.
private func oneLine(_ s: String, _ most: Int) -> String { clean(s.prefix(most * 4).split(whereSeparator: \.isNewline).joined(separator: " "), most) }
/// Nothing is watched or shown while this is false.
private var allowed: Bool { !Safety.shared.stopped && !ScreenLock.blocked }

// MARK: - the picture

/// Watches one window. All its work is done on its own queue; what it finds out is told on the main thread.
private final class MirrorSource: NSObject, SCStreamOutput, SCStreamDelegate {
    struct Picture {
        let sample: CMSampleBuffer          // held so that macOS does not draw the next frame into this one
        let surface: IOSurface
        let part: CGRect                    // where in the surface the window is, 0 to 1
        let aspect: CGFloat
        let at: UInt64                      // when macOS drew it
        let turn: Int                       // which call of follow it belongs to
        let window: CGWindowID
    }
    /// Why there is no live picture. `elsewhere` may still be one: macOS goes on drawing some windows on other desktops.
    enum Away: Equatable { case minimized, hidden, elsewhere, closed, none, quit, secret, ended }

    var onPicture: (Picture) -> Void = { _ in }
    var onShape: (CGFloat, Int) -> Void = { _, _ in }       // width / height of the window, before its first picture is there
    var onAway: (Away?, Int) -> Void = { _, _ in }
    var onHalt: () -> Void = {}                             // stopped or locked: everything seen has been forgotten

    private let q = DispatchQueue(label: "claude9.mirror", qos: .userInitiated)
    private let frames = DispatchQueue(label: "claude9.mirror.frames", qos: .userInitiated)

    // Shared with the frames' queue
    private let lock = NSLock()
    private var stream: SCStream?           // frames of any other stream are ignored
    private var streamTurn = 0, streamWindow: CGWindowID = 0
    private var newest: Picture?, due = false
    private var before: CVPixelBuffer?      // the last picture that was handed on
    private var changedAt: UInt64 = 0, content = CGSize.zero        // content: what is in the picture, in points
    private var spaceAt: UInt64 = 0         // when the person last went to another desktop
    private var _counts = (frames: 0, calls: 0)
    var counts: (frames: Int, calls: Int) { lock.lock(); defer { lock.unlock() }; return _counts }

    // Only on `q`
    private var pid: pid_t = 0, window: CGWindowID = 0, turn = 0
    private var asked: CGWindowID = 0       // the window Claude named; 0: the app's front window
    private var rate: Int32 = 10, pacedAt: UInt64 = 0, seenAt: UInt64 = 0
    private var room = CGSize(width: 648, height: 600)      // pixels there are for the picture
    private var frame = CGRect.zero, filter: SCContentFilter?, set = CGSize.zero
    private var run = 0, busy = false, begunAt: UInt64 = 0, liveAt: UInt64 = 0, nextTry: UInt64 = 0, tries = 0
    private var away: Away?, goneAt: UInt64 = 0
    private var timer: DispatchSourceTimer?
    private var checkedAt: UInt64 = 0, secret = false

    func follow(_ p: pid_t, _ w: CGWindowID?, turn t: Int) {
        q.async { [self] in
            let next = w ?? 0
            turn = t
            if p == pid, timer != nil, next == asked || next == window || next == 0 {
                // The same window, perhaps named in another way: its stream goes on.
                asked = next
                lock.lock(); streamTurn = t; lock.unlock()
                let a = away
                DispatchQueue.main.async { self.onAway(a, t) }          // what was said to an earlier turn may not have been heard
                look()
                return
            }
            endStream()
            pid = p; asked = next; window = next; frame = .zero; seenAt = 0
            away = nil; goneAt = 0; tries = 0; nextTry = 0; checkedAt = 0; secret = false
            DispatchQueue.main.async { self.onAway(nil, t) }
            if timer == nil {
                let t = DispatchSource.makeTimerSource(queue: q)
                t.schedule(deadline: .now() + 0.5, repeating: 0.5, leeway: .milliseconds(100))
                t.setEventHandler { [weak self] in self?.look() }
                timer = t; t.resume()
            }
            look()
        }
    }
    func stop() {
        forget()
        q.async { [self] in endStream(); timer?.cancel(); timer = nil; pid = 0; window = 0 }
    }
    /// How large the picture is shown at most, in pixels.
    func fit(_ size: CGSize) { q.async { [self] in if size != room { room = size; configure() } } }

    /// Claude has just done something in the app: part of its window may belong to an app that holds passwords now.
    /// (On the way to an action the engine has just read that window, so asking it costs next to nothing.)
    func stir() {
        q.async { [self] in
            guard pid != 0 else { return }
            pace(10)
            if msSince(checkedAt) > 5000 { checkedAt = 0; look() }
        }
    }
    func otherDesktop() { lock.lock(); spaceAt = nowNs(); lock.unlock(); q.async { self.look() } }
    /// The person has shut an app, or lets it be used again: whether this one may be shown is asked anew, not in a few seconds.
    func rulesChanged() { q.async { [self] in if pid != 0 { checkedAt = 0; look() } } }

    /// Where a point of the screen is in the window, 0 to 1 from its upper left. Nil if it is not in it.
    func place(_ p: CGPoint, _ then: @escaping (CGPoint, CGWindowID) -> Void) {
        q.async { [self] in
            guard window != 0, var f = MirrorSource.info(window)?.frame else { return }
            lock.lock(); let c = content; lock.unlock()
            // A popover that sticks out of its window is in the picture too, which is then of both together.
            if c.width > f.width + 2 || c.height > f.height + 2 {
                for o in BG.windows(of: pid) where o.id != window {
                    let u = f.union(o.frame)
                    if u.width <= c.width + 2, u.height <= c.height + 2 { f = u }
                }
            }
            guard f.width > 1, f.height > 1, f.insetBy(dx: -12, dy: -12).contains(p) else { return }
            let r = CGPoint(x: min(max((p.x - f.minX) / f.width, 0), 1), y: min(max((p.y - f.minY) / f.height, 0), 1)), w = window
            DispatchQueue.main.async { then(r, w) }
        }
    }

    /// Drops the picture that waits to be shown, and lets no other through. Any thread.
    private func forget() {
        lock.lock(); let old = stream; stream = nil; newest = nil; before = nil; content = .zero; lock.unlock()
        old?.stopCapture { _ in }
    }
    private func endStream() { run += 1; busy = false; liveAt = 0; rate = 10; filter = nil; set = .zero; forget() }
    private func tell(_ a: Away?) {
        guard a != away else { return }
        away = a
        let t = turn
        DispatchQueue.main.async { self.onAway(a, t) }
    }

    // MARK: the window (on q)

    private static func info(_ w: CGWindowID) -> (pid: pid_t, frame: CGRect, shown: Bool)? {
        var id = UnsafeRawPointer(bitPattern: UInt(w))
        guard let ids = CFArrayCreate(nil, &id, 1, nil),
              let d = (CGWindowListCreateDescriptionFromArray(ids) as? [[String: Any]])?.first,
              let pid = (d[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, let b = d[kCGWindowBounds as String] as? NSDictionary,
              let r = CGRect(dictionaryRepresentation: b as CFDictionary) else { return nil }
        return (pid, r, (d[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false)
    }
    private func frontWindow() -> CGWindowID? { BG.windows(of: pid).first { $0.layer == 0 && $0.frame.width >= 80 && $0.frame.height >= 50 }?.id }

    /// Twice a second: is the window still there, and is the stream well?
    private func look() {
        guard pid != 0 else { return }
        guard allowed else {
            endStream(); timer?.cancel(); timer = nil; pid = 0; window = 0
            DispatchQueue.main.async { self.onHalt() }
            return
        }
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 { endStream(); tries = 0; nextTry = 0; return }
        guard kill(pid, 0) == 0 || errno == EPERM else { endStream(); tell(.quit); return }
        if away == .ended { return }
        // The window Claude named comes first. If it has been closed, the app's front window is where the work goes on.
        var want = window
        if asked != 0, asked != window, let i = MirrorSource.info(asked), i.pid == pid, i.shown { want = asked }
        else if asked == 0 || asked != window || (goneAt != 0 && msSince(goneAt) > 1200) { want = frontWindow() ?? window }
        if want != window { endStream(); window = want; goneAt = 0; seenAt = 0; tries = 0; nextTry = 0; checkedAt = 0 }
        let found = window == 0 ? nil : MirrorSource.info(window)
        guard let i = found, i.pid == pid, i.shown else {
            var why = window == 0 ? Away.none : .closed
            if let i = found, i.pid == pid {
                // Asked again for a moment, because the notice of a change of desktop can come after the window has gone.
                why = away == nil || goneAt != 0 && msSince(goneAt) < 1200 ? reason(i.frame) : away ?? .elsewhere
            }
            if why == .closed { if goneAt == 0 { goneAt = nowNs() } } else if why != .elsewhere || away != nil { goneAt = 0 }
            if why != .elsewhere { endStream() }
            tell(why)
            return
        }
        goneAt = 0; seenAt = nowNs()
        if checkedAt == 0 { checkedAt = nowNs(); secret = holdsSecrets() }
        if secret { endStream(); tell(.secret); checkedAt = msSince(checkedAt) > 3000 ? 0 : checkedAt; return }
        // Back from another desktop: a new stream begins with a full picture.
        if away != nil { endStream(); tries = 0; nextTry = 0; tell(nil) }
        lock.lock(); let has = stream != nil; lock.unlock()
        let now = nowNs()
        if i.frame.size != frame.size, i.frame.width > 1, i.frame.height > 1 {
            let shape = i.frame.width / i.frame.height, t = turn
            frame = i.frame
            DispatchQueue.main.async { self.onShape(shape, t) }
            if has { configure() }
        }
        if has, liveAt != 0, now - liveAt > 30_000_000_000 { tries = 0 }
        lock.lock(); let still = msSince(changedAt); lock.unlock()
        if has, liveAt != 0, still > 3000 { pace(4) }
        if busy || (has && liveAt == 0) {
            if now - begunAt > 6_000_000_000 { fail(nil) }
        } else if !has, now >= nextTry { begin() }
    }

    private func reason(_ f: CGRect) -> Away {
        if NSRunningApplication(processIdentifier: pid)?.isHidden == true { return .hidden }
        // Many apps keep a closed window, out of sight. What tells it from one on another desktop is that the person has
        // not changed desktops since it was last seen.
        lock.lock(); let went = spaceAt; lock.unlock()
        let rest = seenAt == 0 || went + 300_000_000 > seenAt ? Away.elsewhere : .closed
        guard AXIsProcessTrusted() else { return rest }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        for w in axAttr(app, "AXWindows") as? [AXUIElement] ?? [] {
            AXUIElementSetMessagingTimeout(w, 0.25)
            if (axAttr(w, "AXMinimized") as? Bool) == true, let r = axFrame(w), abs(r.width - f.width) < 9, abs(r.height - f.height) < 9 { return .minimized }
        }
        return rest
    }
    /// True when no picture of this app may be shown: the same rule as for screenshots.
    private func holdsSecrets() -> Bool {
        if case .blocked = appPolicy(pid) { return true }
        if KeptOut.shares(pid) { return true }
        // Before macOS 15 the saved passwords are a page of System Settings.
        if #unavailable(macOS 15), bundleId(pid) == "com.apple.systempreferences" { return true }
        return AXIsProcessTrusted() && Engine.shared.see(pid: pid).0.withheld
    }

    // MARK: the stream (on q)

    private func begin() {
        run += 1; busy = true; begunAt = nowNs()
        let me = run, id = window
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { [self] c, e in
            q.async { [self] in
                guard run == me else { return }
                guard let w = c?.windows.first(where: { $0.windowID == id && $0.owningApplication?.processID == pid }) else { fail(e); return }
                let f = SCContentFilter(desktopIndependentWindow: w)
                filter = f
                guard let cfg = configuration(f) else { fail(nil); return }
                let s = SCStream(filter: f, configuration: cfg, delegate: self)
                do { try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: frames) } catch { fail(error); return }
                // The person may have stopped everything while macOS was getting ready.
                guard allowed else { look(); return }
                lock.lock(); stream = s; streamTurn = turn; streamWindow = id; lock.unlock()
                s.startCapture { [weak self] e in
                    self?.q.async {
                        // Ended while it was starting: macOS may not have taken the first word.
                        guard let self, self.run == me else { s.stopCapture { _ in }; return }
                        self.busy = false
                        if let e { self.fail(e) }
                    }
                }
            }
        }
    }

    /// Exactly as many pixels as are shown, and never more than the window has.
    private func configuration(_ f: SCContentFilter) -> SCStreamConfiguration? {
        let own = frame.width > 1 && frame.height > 1 ? frame.size : f.contentRect.size
        guard own.width >= 1, own.height >= 1, room.width >= 1, room.height >= 1 else { return nil }
        let k = min(room.width / own.width, room.height / own.height, max(1, CGFloat(f.pointPixelScale)))
        let c = SCStreamConfiguration()
        c.width = max(16, Int((own.width * k).rounded())); c.height = max(16, Int((own.height * k).rounded()))
        set = CGSize(width: c.width, height: c.height)
        c.pixelFormat = kCVPixelFormatType_32BGRA           // what a layer shows as it is, with the window's round corners
        c.colorSpaceName = CGColorSpace.sRGB
        c.backgroundColor = .clear
        c.ignoreShadowsSingleWindow = true
        c.showsCursor = false
        c.captureResolution = .best
        c.queueDepth = 4            // the one on show, the one before it, the one that waits, and one to draw into
        c.minimumFrameInterval = CMTime(value: 1, timescale: rate)
        return c
    }
    private func configure() {
        guard let f = filter else { return }
        let was = set
        lock.lock(); let s = stream; lock.unlock()
        guard let s, let c = configuration(f), set != was else { return }
        s.updateConfiguration(c) { _ in }
    }

    /// Looks less often at a window that keeps still.
    private func pace(_ n: Int32) {
        guard n != rate, let f = filter else { return }
        lock.lock(); let s = stream; if n == 10 { changedAt = nowNs() }; lock.unlock()
        guard let s, liveAt != 0 else { return }
        rate = n; pacedAt = nowNs()             // the first picture after this can differ by itself
        if let c = configuration(f) { s.updateConfiguration(c) { _ in } }
    }

    /// Tries again after 0.5, 1, 2, 4, 8 and then every 15 seconds.
    private func fail(_ e: Error?) {
        endStream()
        if let e = e as NSError?, e.domain == SCStreamErrorDomain,
           e.code == SCStreamError.Code.userDeclined.rawValue || e.code == SCStreamError.Code.userStopped.rawValue {
            tell(.ended); return            // the person's own answer, not a fault to retry
        }
        tries += 1
        if tries == 1 || tries == 6 { audit("live miniature: the stream ended (\(e.map { clean($0.localizedDescription, 120) } ?? "no picture")), trying again") }
        nextTry = nowNs() + UInt64(min(15, 0.5 * pow(2, Double(tries - 1))) * 1e9)
    }
    func stream(_ s: SCStream, didStopWithError e: Error) {
        q.async { [self] in
            lock.lock(); let mine = stream === s; lock.unlock()
            if mine { fail(e); look() }
        }
    }

    // MARK: frames

    private static let ticksToNs: Double = { var t = mach_timebase_info(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) }()

    func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
        lock.lock(); _counts.calls += 1; lock.unlock()
        guard type == .screen,
              let info = (CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              info[.status] as? Int == SCFrameStatus.complete.rawValue,         // any other status brings no picture
              let px = CMSampleBufferGetImageBuffer(b), let io = CVPixelBufferGetIOSurface(px)?.takeUnretainedValue() else { return }
        guard allowed else { forget(); q.async { self.look() }; return }
        let w = CGFloat(CVPixelBufferGetWidth(px)), h = CGFloat(CVPixelBufferGetHeight(px))
        var part = CGRect(x: 0, y: 0, width: 1, height: 1)
        // While the window is being resized its picture fills only part of the surface.
        if let d = info[.contentRect], CFGetTypeID(d as CFTypeRef) == CFDictionaryGetTypeID(), let r = CGRect(dictionaryRepresentation: d as! CFDictionary) {
            let k = (info[.scaleFactor] as? NSNumber).map { CGFloat($0.doubleValue) } ?? 1
            let u = CGRect(x: r.minX * k / w, y: r.minY * k / h, width: r.width * k / w, height: r.height * k / h)
            if u.width > 0.05, u.height > 0.05, u.maxX < 1.02, u.maxY < 1.02 { part = u.intersection(part) }
        }
        let now = nowNs()
        let at = min(now, (info[.displayTime] as? UInt64).map { UInt64(Double($0) * MirrorSource.ticksToNs) } ?? now)
        // macOS sends a picture whenever anything on the screen changes. If this one is like the one before it, nothing is done.
        lock.lock(); let was = stream === s ? before : nil; lock.unlock()
        if let was, MirrorSource.equal(was, px) { return }
        let z = (info[.contentScale] as? NSNumber).map { CGFloat($0.doubleValue) } ?? 1, k = (info[.scaleFactor] as? NSNumber).map { CGFloat($0.doubleValue) } ?? 1
        lock.lock()
        guard stream === s else { lock.unlock(); return }
        _counts.frames += 1
        before = px; changedAt = now
        content = z > 0 && k > 0 ? CGSize(width: part.width * w / k / z, height: part.height * h / k / z) : .zero
        newest = Picture(sample: b, surface: unsafeBitCast(io, to: IOSurface.self), part: part, aspect: part.width * w / max(part.height * h, 1), at: at, turn: streamTurn, window: streamWindow)
        let first = !due; due = true
        lock.unlock()
        // If the main thread is busy, only the newest frame waits for it.
        guard first else { return }
        DispatchQueue.main.async { [self] in
            lock.lock(); let p = newest; newest = nil; due = false; lock.unlock()
            if let p { onPicture(p) }
        }
        q.async { if self.liveAt == 0 { self.liveAt = nowNs() }; if msSince(self.pacedAt) > 500 { self.pace(10) } }
    }

    private static func equal(_ a: CVPixelBuffer, _ b: CVPixelBuffer) -> Bool {
        let h = CVPixelBufferGetHeight(a), n = CVPixelBufferGetWidth(a) * 4
        guard h == CVPixelBufferGetHeight(b), n == CVPixelBufferGetWidth(b) * 4,
              CVPixelBufferLockBaseAddress(a, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(a, .readOnly) }
        guard CVPixelBufferLockBaseAddress(b, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let p = CVPixelBufferGetBaseAddress(a), let q = CVPixelBufferGetBaseAddress(b) else { return false }
        let s = CVPixelBufferGetBytesPerRow(a), t = CVPixelBufferGetBytesPerRow(b)
        for y in 0..<h where memcmp(p + y * s, q + y * t, n) != 0 { return false }
        return true
    }
}

// MARK: - the card

/// Turns while Claude is doing something, and rests a few seconds after the last thing it did.
private final class MirrorMark: NSView {
    enum Look: Equatable { case busy, waiting, done, failed, over }
    private let ring = CAShapeLayer(), arc = CAShapeLayer(), sign = CAShapeLayer()
    private(set) var look = Look.over
    private var rest: DispatchWorkItem?
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = CALayer(); wantsLayer = true
        let box = CGRect(x: 0, y: 0, width: 14, height: 14)
        ring.path = CGPath(ellipseIn: box.insetBy(dx: 2, dy: 2), transform: nil)
        let p = CGMutablePath(); p.addArc(center: pt(7, 7), radius: 5, startAngle: -.pi / 2, endAngle: .pi * 0.4, clockwise: false)
        arc.path = p
        for l in [ring, arc, sign] { l.frame = box; l.fillColor = nil; l.lineCap = .round; l.lineJoin = .round; layer?.addSublayer(l) }
        ring.lineWidth = 1.5; arc.lineWidth = 2; sign.lineWidth = 2
        arc.strokeColor = petAccent.cgColor
        set(.busy)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func set(_ l: Look) {
        guard l != look else { return }
        look = l
        rest?.cancel(); arc.removeAllAnimations()
        quietly {
            ring.isHidden = l == .done || l == .failed
            ring.strokeColor = white(l == .busy ? 0.16 : 0.32).cgColor
            arc.isHidden = l != .busy
            sign.isHidden = l == .busy || l == .over
            let p = CGMutablePath()
            switch l {
            case .failed: p.move(to: pt(3.6, 3.6)); p.addLine(to: pt(10.4, 10.4)); p.move(to: pt(10.4, 3.6)); p.addLine(to: pt(3.6, 10.4))
            case .waiting: p.move(to: pt(5.6, 5.4)); p.addLine(to: pt(5.6, 8.6)); p.move(to: pt(8.4, 5.4)); p.addLine(to: pt(8.4, 8.6))
            default: p.move(to: pt(2.6, 7.6)); p.addLine(to: pt(5.6, 10.6)); p.addLine(to: pt(11.4, 3.8))
            }
            sign.path = p
            sign.lineWidth = l == .waiting ? 1.5 : 2
            sign.strokeColor = (l == .failed ? NSColor(srgbRed: 1, green: 0.42, blue: 0.42, alpha: 1)
                                : l == .done ? NSColor(srgbRed: 0.373, green: 0.827, blue: 0.553, alpha: 1) : white(0.5)).cgColor
        }
        if l == .done, !Mirror.calm, !PetLayer.still {
            let a = CABasicAnimation(keyPath: "strokeEnd"); a.fromValue = 0; a.duration = 0.32
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            sign.add(a, forKey: "draw")
        }
    }
    /// Something has happened: it turns for the next seconds. After that nothing on the card moves.
    func turn() {
        guard look == .busy, window != nil, !Mirror.calm, !PetLayer.still else { return }
        rest?.cancel()
        if arc.animation(forKey: "turn") == nil {
            let a = CABasicAnimation(keyPath: "transform.rotation.z")
            a.fromValue = 0; a.toValue = CGFloat.pi * 2; a.duration = 1; a.repeatCount = .infinity
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 60, preferred: 30)
            arc.add(a, forKey: "turn")
        }
        let w = DispatchWorkItem { [weak self] in self?.arc.removeAllAnimations() }
        rest = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: w)
    }
    func still() { rest?.cancel(); arc.removeAllAnimations() }
}

/// Close: only a symbol, with a light disc behind it while the pointer is on it. Claude's own pointer does not press it.
private final class MirrorKey: NSView {
    var action: () -> Void = {}
    private var hot = false, down = false
    override init(frame: NSRect) {
        super.init(frame: frame)
        toolTip = "Close"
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
    override func accessibilityLabel() -> String? { "Close" }
    override func accessibilityPerformPress() -> Bool { action(); return true }
    override func draw(_ dirty: NSRect) {
        if hot || down { white(down ? 0.24 : 0.14).setFill(); NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill() }
        let p = NSBezierPath(), c = CGPoint(x: bounds.midX, y: bounds.midY), r: CGFloat = 3.7
        p.move(to: CGPoint(x: c.x - r, y: c.y - r)); p.line(to: CGPoint(x: c.x + r, y: c.y + r))
        p.move(to: CGPoint(x: c.x - r, y: c.y + r)); p.line(to: CGPoint(x: c.x + r, y: c.y - r))
        p.lineWidth = 1.7; p.lineCapStyle = .round
        (hot ? NSColor.white : white(0.72)).setStroke(); p.stroke()
    }
}

/// The whole card: the app's name, the picture, the present step. Corners are numbered 0 upper left, 1 upper right,
/// 2 lower left, 3 lower right.
final class MirrorCard: NSView {
    static let round: CGFloat = 18, side: CGFloat = 8, head: CGFloat = 35, foot: CGFloat = 35
    static let widths: ClosedRange<CGFloat> = 240...720

    private let icon = NSImageView(), title = islandLabel(12.5, .semibold), line = islandLabel(12, .regular, 0.85)
    private let mark = MirrorMark(frame: NSRect(x: 0, y: 0, width: 14, height: 14)), close = MirrorKey(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
    private let show = IslandButton("Show") {}, stop = IslandButton("Stop", look: .accent) {}
    private let box = HostView(frame: .zero), empty = CALayer(), edge = CAShapeLayer(), grip = CAShapeLayer()
    private var picture: CALayer?, held: [Any] = []
    private let finger = CALayer(), halo = CAShapeLayer(), ringLine = CAShapeLayer(), glyph = CAShapeLayer()
    private var fingerAt: CGPoint?, fingerGone: DispatchWorkItem?

    private(set) var aspect: CGFloat = 1.6
    var empties: Bool { picture == nil }
    private(set) var hovering = false
    private(set) var dimmed = false
    var gripCorner = 0 { didSet { if gripCorner != oldValue { needsLayout = true } } }
    private var armedAt: UInt64 = 0
    var onClose: () -> Void = {}, onShow: () -> Void = {}, onStop: () -> Void = {}
    var onHand: (_ corner: Int?, _ phase: Int) -> Void = { _, _ in }        // a drag: 0 begins, 1 goes on, 2 is over

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        if let l = layer {
            l.cornerRadius = MirrorCard.round; l.cornerCurve = .continuous; l.masksToBounds = true
        }
        icon.imageScaling = .scaleProportionallyUpOrDown
        for v in [icon, title, line, mark, box, show, stop, close] as [NSView] { addSubview(v) }
        for v in [show, stop, close] as [NSView] { v.isHidden = true }
        if let l = box.layer {
            l.masksToBounds = true; l.cornerRadius = MirrorCard.round - MirrorCard.side; l.cornerCurve = .continuous
            empty.contentsGravity = .resizeAspect; empty.opacity = 0.55
            edge.fillColor = nil; edge.strokeColor = white(0.10).cgColor; edge.lineWidth = 1
            finger.opacity = 0; finger.bounds = CGRect(x: 0, y: 0, width: 30, height: 30)
            for s in [halo, ringLine, glyph] { s.frame = finger.bounds; s.fillColor = nil; s.lineCap = .round; s.lineJoin = .round; finger.addSublayer(s) }
            // A dark edge under the orange, so that it shows on any window.
            halo.strokeColor = NSColor.black.withAlphaComponent(0.45).cgColor; halo.lineWidth = 4
            ringLine.strokeColor = petAccent.cgColor; ringLine.lineWidth = 2.2; ringLine.fillColor = petAccent.withAlphaComponent(0.45).cgColor
            for s in [empty, edge, finger] { l.addSublayer(s) }
        }
        grip.fillColor = nil; grip.strokeColor = white(0.55).cgColor; grip.lineWidth = 2.2; grip.lineCap = .round; grip.isHidden = true
        layer?.addSublayer(grip)
        close.action = { [weak self] in self?.onClose() }
        show.action = { [weak self] in self?.onShow() }
        stop.action = { [weak self] in if let self, self.stop.alphaValue == 1 { self.onStop() } }
        show.toolTip = "Bring the app to the front"; stop.toolTip = "Stop Claude"
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }

    // MARK: size

    /// The picture is as wide as the card allows, unless the window is so tall that it would fill the screen.
    static func room(_ w: CGFloat, most: CGFloat) -> CGSize {
        let inner = w - side * 2
        return CGSize(width: inner, height: max(80, min(inner * 0.95, most - head - foot)))
    }
    static func size(_ w: CGFloat, _ aspect: CGFloat, most: CGFloat) -> CGSize {
        let r = room(w, most: most)
        return CGSize(width: w, height: head + min(max((r.width / max(aspect, 0.01)).rounded(), 72), r.height) + foot)
    }
    private var spot: CGRect {
        let b = box.bounds
        guard b.width > 0, b.height > 0 else { return b }
        // A pixel or two of difference in shape is filled out; it would show as a dark line.
        if abs(b.width / b.height / aspect - 1) < 0.015 { return b }
        let w = min(b.width, b.height * aspect), h = min(b.height, b.width / aspect)
        return CGRect(x: ((b.width - w) / 2).rounded(), y: ((b.height - h) / 2).rounded(), width: w, height: h)
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        icon.frame = NSRect(x: 13, y: 9, width: 18, height: 18)
        title.frame = NSRect(x: 35, y: 10, width: max(0, w - 35 - (hovering ? 38 : 12)), height: 17)
        close.frame = NSRect(x: w - 32, y: 6, width: 24, height: 24)
        box.frame = NSRect(x: MirrorCard.side, y: MirrorCard.head, width: w - MirrorCard.side * 2, height: max(0, h - MirrorCard.head - MirrorCard.foot))
        let y = h - MirrorCard.foot
        mark.frame = NSRect(x: 14, y: y + 10.5, width: 14, height: 14)
        stop.frame = NSRect(x: w - 11 - stop.width, y: y + 6, width: stop.width, height: 23)
        show.frame = NSRect(x: stop.frame.minX - 6 - show.width, y: y + 6, width: show.width, height: 23)
        line.frame = NSRect(x: 33, y: y + 9, width: max(0, (hovering ? show.frame.minX - 8 : w - 12) - 33), height: 17)
        quietly {
            let k = window?.backingScaleFactor ?? 2, s = spot
            for l in [edge, grip, halo, ringLine, glyph] { l.contentsScale = k }
            picture?.frame = s
            let e = min(44, box.bounds.height * 0.5)
            empty.frame = CGRect(x: box.bounds.midX - e / 2, y: box.bounds.midY - e / 2, width: e, height: e)
            edge.frame = box.bounds
            // Round the picture only: beside a tall window the card stays plain black.
            edge.path = CGPath(roundedRect: s.insetBy(dx: 0.5, dy: 0.5), cornerWidth: min(9.5, s.width / 2), cornerHeight: min(9.5, s.height / 2), transform: nil)
            if let f = fingerAt, finger.animation(forKey: "glide") == nil { finger.position = pt(s.minX + f.x * s.width, s.minY + f.y * s.height) }
            let r = MirrorCard.round, q: CGFloat = 4.5, x0 = gripCorner % 2 == 0, y0 = gripCorner < 2
            let c = pt(x0 ? r : w - r, y0 ? r : h - r), a: CGFloat = x0 ? (y0 ? 1.25 : 0.75) : (y0 ? 1.75 : 0.25)
            let p = CGMutablePath(); p.addArc(center: c, radius: r - q, startAngle: (a - 0.17) * .pi, endAngle: (a + 0.17) * .pi, clockwise: false)
            grip.frame = bounds; grip.path = p
        }
    }

    // MARK: words

    private func fade(_ v: NSView) {
        guard window != nil, !Mirror.calm, !PetLayer.still else { return }
        v.wantsLayer = true
        let t = CATransition(); t.type = .fade; t.duration = 0.16
        v.layer?.add(t, forKey: "words")
    }
    /// The app's name, and in grey what the window is called, if that says more.
    func name(_ app: String, _ window: String, _ image: NSImage?) {
        let s = NSMutableAttributedString(string: app, attributes: [.font: islandFont(12.5, .semibold), .foregroundColor: NSColor.white])
        if !window.isEmpty, window != app { s.append(NSAttributedString(string: "  " + window, attributes: [.font: islandFont(12, .regular), .foregroundColor: white(0.55)])) }
        let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail
        s.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: s.length))
        if s != title.attributedStringValue { fade(title); title.attributedStringValue = s }
        if image !== icon.image { fade(icon); icon.image = image; quietly { empty.contents = image?.layerContents(forContentsScale: 2) } }
        setAccessibilityLabel("Claude in \(app)")
    }
    private(set) var words = ""
    fileprivate func say(_ s: String, _ l: MirrorMark.Look) {
        mark.set(l)
        // When it is over there is nothing to stop. The button stays where it is, so that no other one slides under the pointer.
        stop.alphaValue = l == .busy || l == .waiting ? 1 : 0.35
        guard s != words else { return }
        words = s
        fade(line); line.stringValue = s
        line.textColor = white(l == .busy || l == .done ? 0.85 : l == .failed ? 0.9 : 0.62)
    }
    func working() { mark.turn() }
    /// On its way out: nothing turns, and the hand that held it holds nothing.
    func rest() { mark.still(); dragging = false; mine = false }
    /// For pictures: how the step line looks. 0 working, 1 waiting, 2 done, 3 did not work, 4 over.
    func say(_ s: String, look: Int) { say(s, [.busy, .waiting, .done, .failed, .over][look]) }

    // MARK: the picture

    /// `keep` is whatever must live as long as the picture is on show. `slide`: it is another window.
    func put(_ contents: Any, part: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1), keep: Any? = nil, slide: Bool = false) {
        let moving = window != nil && !Mirror.calm && !PetLayer.still
        if slide || picture == nil {
            let old = picture, l = CALayer()
            l.contentsGravity = .resize; l.minificationFilter = .linear
            l.contentsRect = part; l.contents = contents
            quietly { l.frame = spot; l.opacity = dimmed ? 0.4 : 1; box.layer?.insertSublayer(l, below: edge) }
            picture = l
            if moving, let old {
                let w = box.bounds.width + 12
                func go(_ l: CALayer, _ a: CGFloat, _ b: CGFloat) {
                    let s = CASpringAnimation(perceptualDuration: 0.42, bounce: 0.08)
                    s.keyPath = "transform.translation.x"; s.fromValue = a; s.toValue = b; s.duration = s.settlingDuration
                    s.fillMode = .forwards; s.isRemovedOnCompletion = b == 0
                    l.add(s, forKey: "slide")
                }
                go(l, w, 0); go(old, 0, -w)
                let kept = held                 // the old picture is still seen while it leaves
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { old.removeFromSuperlayer(); _ = kept }
            } else {
                old?.removeFromSuperlayer()
                if moving { let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.duration = 0.2; l.add(a, forKey: "show") }
            }
            forgetFinger(); held = []
        } else if let l = picture {
            quietly { l.contentsRect = part; l.contents = contents }
        }
        quietly { empty.isHidden = true }
        // The last two are held: the one before may still be on its way to the display.
        held = Array((held + [keep ?? 0]).suffix(2))
    }
    /// Another shape of the window. True if the card needs another height now.
    func shape(_ a: CGFloat) -> Bool {
        guard a.isFinite, a > 0.01, abs(a / aspect - 1) > 0.008 else { return false }
        aspect = a; needsLayout = true
        return true
    }
    /// For tests: where the ring is, 0 to 1.
    var finger01: CGPoint? { fingerAt }
    func dim(_ on: Bool) {
        guard on != dimmed else { return }
        dimmed = on
        if on { forgetFinger() }
        CATransaction.begin(); CATransaction.setAnimationDuration(Mirror.calm || PetLayer.still || window == nil ? 0 : 0.3)
        picture?.opacity = on ? 0.4 : 1
        CATransaction.commit()
    }
    /// Nothing that was seen stays.
    func clear() {
        quietly { picture?.contents = nil; picture?.removeFromSuperlayer(); picture = nil; empty.isHidden = false }
        for l in box.layer?.sublayers ?? [] where l !== empty && l !== edge && l !== finger { l.contents = nil; l.removeFromSuperlayer() }
        held = []; dimmed = false
        forgetFinger()
    }

    private func forgetFinger() { fingerGone?.cancel(); fingerAt = nil; finger.removeAllAnimations(); quietly { finger.opacity = 0 } }

    /// Where Claude is acting, 0 to 1 from the picture's upper left. The ring glides from place to place and fades.
    func touch(_ p: CGPoint, _ kind: Mirror.Kind) {
        guard picture != nil, !dimmed else { return }
        let s = spot, to = pt(s.minX + p.x * s.width, s.minY + p.y * s.height)
        let seen = fingerAt != nil, moving = window != nil && !Mirror.calm && !PetLayer.still
        fingerAt = p
        fingerGone?.cancel()
        let c = pt(15, 15), g = CGMutablePath()
        switch kind {
        case .click: g.addEllipse(in: CGRect(x: 13.4, y: 13.4, width: 3.2, height: 3.2))
        case .type: g.move(to: pt(15, 11.4)); g.addLine(to: pt(15, 18.6)); g.move(to: pt(13.3, 11.4)); g.addLine(to: pt(16.7, 11.4)); g.move(to: pt(13.3, 18.6)); g.addLine(to: pt(16.7, 18.6))
        case .scroll: g.move(to: pt(12.6, 13.4)); g.addLine(to: pt(15, 11.2)); g.addLine(to: pt(17.4, 13.4)); g.move(to: pt(12.6, 16.6)); g.addLine(to: pt(15, 18.8)); g.addLine(to: pt(17.4, 16.6))
        }
        func circle(_ r: CGFloat) -> CGPath { CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2), transform: nil) }
        let from = finger.presentation()?.position ?? finger.position
        quietly {
            glyph.path = g; glyph.strokeColor = NSColor.white.cgColor; glyph.lineWidth = 1.5; glyph.fillColor = kind == .click ? NSColor.white.cgColor : nil
            ringLine.path = circle(9); halo.path = circle(9)
            finger.position = to; finger.opacity = 1
        }
        finger.removeAnimation(forKey: "gone")
        if moving {
            if seen, hypot(from.x - to.x, from.y - to.y) > 2 {
                let a = CASpringAnimation(perceptualDuration: 0.26, bounce: 0.1)
                a.keyPath = "position"; a.fromValue = NSValue(point: from); a.toValue = NSValue(point: to); a.duration = a.settlingDuration
                finger.add(a, forKey: "glide")
            }
            let z = CASpringAnimation(perceptualDuration: 0.3, bounce: 0.35)
            z.keyPath = "transform.scale"; z.fromValue = seen ? 1.35 : 0.3; z.toValue = 1; z.duration = z.settlingDuration
            finger.add(z, forKey: "press")
        }
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.fingerAt = nil
            CATransaction.begin(); CATransaction.setAnimationDuration(PetLayer.still ? 0 : 0.35); self.finger.opacity = 0; CATransaction.commit()
        }
        fingerGone = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.7, execute: w)
    }

    // MARK: the person's hand

    func arm(after s: Double) { armedAt = nowNs() + UInt64(s * 1e9) }
    func hover(_ on: Bool) {
        guard on != hovering else { return }
        hovering = on
        for v in [show, stop, close] as [NSView] { v.isHidden = !on; if on { fade(v) } }
        quietly { grip.isHidden = !on }
        needsLayout = true
    }
    override func mouseEntered(with e: NSEvent) { hover(true) }
    override func mouseExited(with e: NSEvent) { if !dragging { hover(false) } }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    /// The buttons get their own clicks; everything else is one surface to drag, with a corner to resize it by.
    override func hitTest(_ p: NSPoint) -> NSView? {
        guard let v = super.hitTest(p) else { return nil }
        return v === show || v === stop && stop.alphaValue == 1 || v === close ? (nowNs() >= armedAt ? v : self) : self
    }
    func corner(at p: CGPoint) -> Int? {
        let z: CGFloat = 18, l = p.x < z, r = p.x > bounds.width - z, t = p.y < z, b = p.y > bounds.height - z
        return t && l ? 0 : t && r ? 1 : b && l ? 2 : b && r ? 3 : nil
    }
    private var dragging = false, mine = false, began = CGPoint.zero, pulled: Int?
    override func mouseDown(with e: NSEvent) {
        mine = programBehind(e) == nil && nowNs() >= armedAt
        began = NSEvent.mouseLocation; pulled = corner(at: convert(e.locationInWindow, from: nil))
    }
    override func mouseDragged(with e: NSEvent) {
        guard mine else { return }
        let m = NSEvent.mouseLocation
        if !dragging {
            guard hypot(m.x - began.x, m.y - began.y) > 3 else { return }
            dragging = true; onHand(pulled, 0)
        }
        onHand(pulled, 1)
    }
    override func mouseUp(with e: NSEvent) {
        guard mine else { return }
        mine = false
        if dragging {
            dragging = false; onHand(pulled, 2)
            if !bounds.contains(convert(e.locationInWindow, from: nil)) { hover(false) }
        } else if e.clickCount == 2, box.frame.contains(convert(e.locationInWindow, from: nil)) { onShow() }
    }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
}

// MARK: - the window

/// Where the person has put it: how far from which corner of which display, and how wide. Kept between starts.
struct MirrorSpot: Equatable {
    var corner = 3                          // as on the card: 0 upper left, 1 upper right, 2 lower left, 3 lower right
    var dx: CGFloat = 0, dy: CGFloat = 0    // from that corner towards the middle; 0, 0: in the corner
    var width: CGFloat = 340
    var display: UInt32 = 0                 // 0: the one with the notch

    private static let key = "mirrorSpot"
    private static var kept: [String: Any]?         // tests do not write the user's settings
    static func load() -> MirrorSpot {
        var s = MirrorSpot()
        guard let d = testMode ? kept : UserDefaults.standard.dictionary(forKey: key) else { return s }
        func n(_ k: String) -> Double? { (d[k] as? NSNumber).map(\.doubleValue).flatMap { $0.isFinite ? $0 : nil } }
        s.corner = min(max(Int(min(max(n("corner") ?? 3, 0), 3)), 0), 3)
        s.dx = CGFloat(min(max(n("dx") ?? 0, 0), 20_000)); s.dy = CGFloat(min(max(n("dy") ?? 0, 0), 20_000))
        s.width = min(max(CGFloat(n("width") ?? 340), MirrorCard.widths.lowerBound), MirrorCard.widths.upperBound)
        s.display = UInt32(min(max(n("display") ?? 0, 0), Double(UInt32.max)))
        return s
    }
    func save() {
        let d: [String: Any] = ["corner": corner, "dx": Double(dx), "dy": Double(dy), "width": Double(width), "display": Double(display)]
        if testMode { MirrorSpot.kept = d } else { UserDefaults.standard.set(d, forKey: MirrorSpot.key) }
    }

    /// AppKit's coordinates, y up. Always wholly inside `a`.
    func rect(_ size: CGSize, in a: CGRect) -> CGRect {
        let x = corner % 2 == 0 ? a.minX + dx : a.maxX - dx - size.width
        let y = corner < 2 ? a.maxY - dy - size.height : a.minY + dy
        return CGRect(x: max(a.minX, min(x, a.maxX - size.width)), y: max(a.minY, min(y, a.maxY - size.height)), width: size.width, height: size.height)
    }
    /// The nearest corner for a place, and the way from there.
    mutating func set(_ r: CGRect, in a: CGRect) {
        let left = r.midX < a.midX, top = r.midY > a.midY
        corner = (top ? 0 : 2) + (left ? 0 : 1)
        dx = max(0, left ? r.minX - a.minX : a.maxX - r.maxX); dy = max(0, top ? a.maxY - r.maxY : r.minY - a.minY)
    }
    /// Let go near a corner, or thrown towards one, it goes there; near an edge it goes to the edge; else it stays.
    mutating func letGo(_ r: CGRect, speed: CGVector, in a: CGRect) {
        let thrown = r.offsetBy(dx: max(-500, min(500, speed.dx * 0.14)), dy: max(-500, min(500, speed.dy * 0.14)))
        var s = self
        s.set(thrown, in: a)
        if hypot(s.dx, s.dy) < 110 { corner = s.corner; dx = 0; dy = 0; return }
        set(r, in: a)
        if dx < 24 { dx = 0 }
        if dy < 24 { dy = 0 }
    }
}

/// The card's window, the window of its shadow behind it, and the springs that carry both.
private final class MirrorFloat: NSObject {
    private final class Stage: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { let v = super.hitTest(p); return v === self ? nil : v }
    }
    struct Spring {
        var x = 0.0, v = 0.0, goal = 0.0
        /// `t`: about how long it takes; `z`: 1 without overshoot, less with.
        mutating func step(_ dt: Double, _ t: Double, _ z: Double) {
            let o = 2 * Double.pi / t, n = 6, h = dt / Double(n)
            for _ in 0..<n { v += (-o * o * (x - goal) - 2 * z * o * v) * h; x += v * h }
        }
        func resting(_ e: Double) -> Bool { abs(x - goal) < e && abs(v) < e * 30 }
        mutating func land() { x = goal; v = 0 }
    }
    let card: MirrorCard
    let front = IslandPanel(size: CGSize(width: 340, height: 280)), back = IslandPanel(size: CGSize(width: 340, height: 280))
    private let stage = Stage(), pane: GlassPane, shade = GlassShade(round: MirrorCard.round, margin: MirrorFloat.margin)
    private var cx = Spring(), cy = Spring(), w = Spring(), h = Spring(), s = Spring()
    private enum Move { case arrive, leave, settle, snap }
    private var move = Move.settle
    private var link: CADisplayLink?, last: CFTimeInterval = 0
    private(set) var shown = false, leaving = false
    var asideUntil: UInt64 = 0
    var onMove: () -> Void = {}, onGone: () -> Void = {}
    private static let margin: CGFloat = 46

    init(_ c: MirrorCard) {
        card = c
        c.frame = CGRect(x: 0, y: 0, width: 340, height: 280)
        pane = GlassPane(c, round: MirrorCard.round)
        super.init()
        // Above every app's windows; under the Dock, the menu bar, macOS's own notices and the notch it comes out of.
        for p in [front, back] {
            p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
            p.sharingType = .none                       // in no screenshot and in no recording
        }
        front.title = "Claude9 live view"
        stage.wantsLayer = true
        stage.addSubview(pane)
        front.contentView = stage
        back.contentView = shade
    }

    /// Where it is now (as large as it is drawn), and where it is going.
    var rect: CGRect { CGRect(x: cx.x - w.x * s.x / 2, y: cy.x - h.x * s.x / 2, width: w.x * s.x, height: h.x * s.x) }
    var target: CGRect { CGRect(x: cx.goal - w.goal / 2, y: cy.goal - h.goal / 2, width: w.goal, height: h.goal) }

    private func aim(_ r: CGRect) { cx.goal = r.midX; cy.goal = r.midY; w.goal = r.width; h.goal = r.height }
    private func land() { cx.land(); cy.land(); w.land(); h.land(); s.land() }

    /// Out of the notch, small, and into its place.
    func arrive(from p: NotchPlace, to r: CGRect) {
        let again = shown
        shown = true; leaving = false
        move = .arrive
        if !again {
            w.x = r.width; h.x = r.height; cx.x = p.mid; cy.x = p.frame.maxY - p.height / 2
            s.x = min(0.12, p.height / r.height)
            for k in [\MirrorFloat.cx, \.cy, \.w, \.h, \.s] { self[keyPath: k].v = 0 }
            cy.v = -900                                 // it drops first, then swings over to its corner
        }
        aim(r); s.goal = 1
        card.arm(after: 0.6)
        run()
        if !again, !Mirror.offstage {
            front.orderFrontRegardless()
            back.order(.below, relativeTo: front.windowNumber)
        }
    }
    /// Back into the notch.
    func leave(to p: NotchPlace) {
        guard shown, !leaving else { return }
        leaving = true; move = .leave
        cx.goal = p.mid; cy.goal = p.frame.maxY - p.height / 2; s.goal = 0
        card.rest()
        run()
    }
    func gone() {
        guard shown else { return }
        shown = false; leaving = false
        link?.invalidate(); link = nil
        front.orderOut(nil); back.orderOut(nil)
        card.hover(false); card.rest()
        onGone()
    }
    func go(to r: CGRect, bounce: Bool) {
        guard shown, !leaving else { return }
        let was = target
        aim(r)
        guard was != r || rect != r else { return }
        if move != .arrive || link == nil { move = bounce ? .snap : .settle }
        run()
    }
    /// Under the person's hand: no spring.
    func hold(_ r: CGRect) { guard shown, !leaving else { return }; aim(r); s.goal = 1; land(); link?.invalidate(); link = nil; put() }

    private func run() {
        guard !Mirror.calm, !PetLayer.still, let scr = NSScreen.main ?? NSScreen.screens.first else {
            if leaving { gone() } else { land(); put() }
            return
        }
        put()
        guard link == nil, !Mirror.offstage else { return }
        let l = scr.displayLink(target: self, selector: #selector(tick))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        last = 0; link = l
        l.add(to: .main, forMode: .common)
    }
    @objc private func tick(_ l: CADisplayLink) {
        let dt = last == 0 ? 1.0 / 120 : min(max(l.timestamp - last, 0.001), 0.05)
        last = l.timestamp
        if !step(dt) { link?.invalidate(); link = nil }
    }
    /// One step of the movement; false when it is over.
    @discardableResult func step(_ dt: Double) -> Bool {
        switch move {
        case .arrive: cx.step(dt, 0.62, 0.80); cy.step(dt, 0.52, 0.82); s.step(dt, 0.50, 1); w.step(dt, 0.42, 1); h.step(dt, 0.42, 1)
        case .leave: cx.step(dt, 0.40, 1); cy.step(dt, 0.46, 1); s.step(dt, 0.44, 1)
        // The same spring for the middle and the size: the corner it stands in does not move while it grows.
        case .settle: cx.step(dt, 0.42, 1); cy.step(dt, 0.42, 1); w.step(dt, 0.42, 1); h.step(dt, 0.42, 1); s.step(dt, 0.42, 1)
        case .snap: cx.step(dt, 0.45, 0.78); cy.step(dt, 0.45, 0.78); w.step(dt, 0.42, 1); h.step(dt, 0.42, 1); s.step(dt, 0.42, 1)
        }
        if leaving, s.x < 0.09 { gone(); return false }
        if !leaving, cx.resting(0.25), cy.resting(0.25), w.resting(0.25), h.resting(0.25), s.resting(0.002) { land(); put(); return false }
        put()
        return true
    }

    private func put() {
        let k = front.backingScaleFactor, m = MirrorFloat.margin
        func snap(_ v: Double) -> CGFloat { (CGFloat(v) * k).rounded() / k }
        // The far edge is rounded too, so that the corner it stands in is quite still.
        let x0 = snap(cx.x - w.x / 2), x1 = snap(cx.x + w.x / 2), y0 = snap(cy.x - h.x / 2), y1 = snap(cy.x + h.x / 2)
        let f = CGRect(x: x0, y: y0, width: max(1, x1 - x0), height: max(1, y1 - y0))
        if f.size != front.frame.size || card.frame.size != f.size {
            front.setFrame(f, display: false)
            back.setFrame(f.insetBy(dx: -m, dy: -m), display: false)
            pane.frame = CGRect(origin: .zero, size: f.size)
            card.needsLayout = true; card.layoutSubtreeIfNeeded()
            shade.fit(f.size)
        } else if f.origin != front.frame.origin {
            front.setFrameOrigin(f.origin); back.setFrameOrigin(CGPoint(x: f.minX - m, y: f.minY - m))
        }
        let z = CGFloat(min(max(s.x, 0.01), 1))
        quietly {
            // About the middle of the window. A view's own layer has its anchor in a corner, whichever one that is.
            func scaled(_ v: NSView) -> CATransform3D {
                guard z < 0.999, let l = v.layer else { return CATransform3DIdentity }
                let c = pt((0.5 - l.anchorPoint.x) * v.bounds.width, (0.5 - l.anchorPoint.y) * v.bounds.height)
                return CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(c.x, c.y, 0), z, z, 1), -c.x, -c.y, 0)
            }
            stage.layer?.sublayerTransform = scaled(stage); shade.layer?.sublayerTransform = scaled(shade)
        }
        let a = min(max((z - 0.10) / 0.18, 0), 1) * (nowNs() < asideUntil ? 0.12 : 1)
        if front.alphaValue != a { front.alphaValue = a; back.alphaValue = a }
        // On its way the window is larger than what is seen of it, so clicks go through until it is nearly there.
        let through = leaving || z < 0.97 || nowNs() < asideUntil
        if front.ignoresMouseEvents != through { front.ignoresMouseEvents = through }
        onMove()
    }
    func refresh() { if shown { put() } }
    /// The displays have changed: a link to one that is gone never calls again.
    func relink() { if link != nil { link?.invalidate(); link = nil; run() } }
}

// MARK: - the live miniature

final class Mirror: NSObject {
    static let shared = Mirror()
    enum Kind { case click, type, scroll }
    /// Tests and pictures: the windows are made but never put on the screen; and nothing moves by itself.
    static var offstage = false, calm = false

    /// Main thread. The person double-clicked the picture or pressed Show: the app is to come to the front.
    var onOpen: ((pid_t) -> Void)?
    /// Main thread. The person pressed Stop.
    var onStop: (() -> Void)?
    /// For tests: each picture as it is shown, with the time macOS drew it.
    var onFrame: ((IOSurface, UInt64) -> Void)?

    // Known to all threads
    private static let lock = NSLock()
    private static var _frames: [CGRect] = [], _aside = false, _numbers: Set<Int> = []      // frames: global points, origin at the top left
    private struct Wish: Equatable { let pid: pid_t; let window: CGWindowID?; let title: String }
    private var wish: Wish?                 // what the app asked for last; nil: nothing, or it has ended
    private var turn = 0                    // changes with every new wish
    private var elsewhere = false           // Claude is in an app that is not shown: what it does there is not told here
    private var muted = false               // the person closed it or pressed Stop: it stays away until this piece of work is over
    private var lastCall: UInt64 = 0
    private var _open = false

    /// Every call from the app goes through here, so that they keep their order and none of them waits for macOS.
    private let calls = DispatchQueue(label: "claude9.mirror.calls", qos: .userInitiated)

    // Main thread only
    private let source = MirrorSource()
    private var card: MirrorCard?, float: MirrorFloat?
    private var pid: pid_t = 0, shownPid: pid_t = 0, now = 0, seen = 0, window: CGWindowID = 0
    private var stepText = "", away: MirrorSource.Away?, awayAt: UInt64 = 0, over = false
    private var nextStep: DispatchWorkItem?, steppedAt: UInt64 = 0
    private var spot = MirrorSpot.load()
    private var following = false, clock: Timer?

    var isOpen: Bool { Mirror.lock.lock(); defer { Mirror.lock.unlock() }; return _open }
    /// True if the card is at this point, or about to be there.
    static func covers(_ p: CGPoint) -> Bool { lock.lock(); defer { lock.unlock() }; return !_aside && _frames.contains { $0.contains(p) } }
    static var windowNumbers: Set<Int> { lock.lock(); defer { lock.unlock() }; return _numbers }
    static var areas: [CGRect] { lock.lock(); defer { lock.unlock() }; return _frames }
    /// Pictures shown so far, and how often macOS called.
    var counts: (frames: Int, calls: Int) { source.counts }

    /// Main thread.
    func rulesChanged() { source.rulesChanged() }

    // MARK: any thread

    /// Shows this window live in miniature (nil: the app's front window, whichever that is at the time). While that app
    /// is itself in front the miniature waits, and appears when the person turns to another app.
    func follow(pid: pid_t, window: CGWindowID?, title: String) {
        guard uiEnabled || Mirror.offstage, pid > 0, allowed else { return }
        let w = Wish(pid: pid, window: window == 0 ? nil : window, title: oneLine(title, 80))
        Mirror.lock.lock()
        let t = nowNs()
        // Closed by the person, and then nothing for a minute: this is another piece of work.
        if muted, t - lastCall > 60_000_000_000 { muted = false; wish = nil }
        lastCall = t
        if muted || wish == w { elsewhere = false; Mirror.lock.unlock(); return }
        Mirror.lock.unlock()
        // For a private app, and for a process that is no app, the miniature stays as it is.
        var may = pid != getpid() && NSRunningApplication(processIdentifier: pid) != nil
        if case .blocked = cachedPolicy(pid) { may = false }
        Mirror.lock.lock()
        elsewhere = !may
        guard may, !muted else { Mirror.lock.unlock(); return }
        wish = w; turn += 1
        let n = turn
        Mirror.lock.unlock()
        calls.async { [self] in
            guard latest(n) else { return }             // the check takes about 10 ms: only for the newest
            if CGPreflightScreenCaptureAccess() { DispatchQueue.main.async { self.take(w, n) }; return }     // asks macOS, never the person
            Mirror.lock.lock(); if turn == n { wish = nil }; Mirror.lock.unlock()       // it may be allowed the next time
        }
    }

    /// The present step, in the line under the picture.
    func step(_ text: String) {
        guard news() else { return }
        let s = oneLine(text, 160)
        calls.async { DispatchQueue.main.async { self.next(s) }; self.source.stir() }
    }

    /// Where Claude clicks, types or scrolls (global points, origin at the top left).
    func touch(at p: CGPoint, _ kind: Kind) {
        guard news() else { return }
        calls.async { DispatchQueue.main.async { self.source.place(p) { r, w in
            guard !self.over else { return }
            // The first click in a window often comes before its first picture.
            self.held = (r, kind, w, nowNs())
            self.point()
        } } }
    }

    /// The last line (nil: the present one stays), then it leaves. `worked`: a tick or a cross in front of that line.
    func end(_ text: String?, after seconds: Double, worked: Bool? = nil) {
        Mirror.lock.lock()
        wish = nil; muted = false; turn += 1
        let n = turn
        Mirror.lock.unlock()
        let s = text.map { oneLine($0, 160) }
        calls.async { DispatchQueue.main.async { self.finish(s, max(0, seconds.isFinite ? seconds : 0), worked, n) } }
    }

    /// Any thread. Before a real click or scroll by Claude at `p`: if the card is there it turns almost invisible and
    /// lets it pass for 1.5 s. Afterwards `covers(p)` is false.
    static func makeWay(at p: CGPoint) {
        // Also while it has made way already: for this click it has to stay out of the way as long again.
        lock.lock(); let there = _frames.contains { $0.contains(p) }; lock.unlock()
        guard there else { return }
        let work = { shared.stepAside() }
        if Thread.isMainThread { work() } else { DispatchQueue.main.sync(execute: work) }
    }

    private func news() -> Bool {
        Mirror.lock.lock(); defer { Mirror.lock.unlock() }
        guard wish != nil, !muted, !elsewhere else { return false }
        lastCall = nowNs()
        return true
    }
    private func latest(_ n: Int) -> Bool { Mirror.lock.lock(); defer { Mirror.lock.unlock() }; return n == turn }

    // MARK: main thread

    private func take(_ w: Wish, _ n: Int) {
        guard latest(n), allowed else { return }
        build()
        if over || pid != w.pid { nextStep?.cancel(); stepText = "" }       // the last word of other work
        if pid != w.pid { away = nil }
        now = n; over = false
        pid = w.pid
        label = (w.title, w.pid)
        tellLine()
        decide()
    }
    private var held: (at: CGPoint, kind: Kind, window: CGWindowID, when: UInt64)?
    private func point() {
        guard let h = held, h.window == window, let float, float.shown, !float.leaving else { return }
        held = nil
        if msSince(h.when) < 1500 { card?.touch(h.at, h.kind); card?.working() }
    }
    private var label = (title: "", pid: pid_t(0))
    private func rename() {
        guard let card else { return }
        card.name(oneLine(appName(label.pid), 60), label.title, NSRunningApplication(processIdentifier: label.pid)?.icon)
        tellLine()
    }

    /// Whether it is to be on the screen, worked out from the facts.
    private func decide() {
        guard pid != 0, let float else { return }
        Mirror.lock.lock(); let w = muted ? nil : wish; Mirror.lock.unlock()
        guard let w, w.pid == pid, allowed else { return }          // another app: take() is on its way
        watch()
        let front = Mirror.offstage ? 0 : NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        if front == pid { source.stop(); if float.shown { fold() }; return }
        source.fit(pixels)
        source.follow(pid, w.window, turn: now)
        if float.shown, !float.leaving {
            if window != 0, shownPid == pid, w.window == nil || w.window == window { rename(); return }
            // The name changes together with the picture; if none comes, a moment later. The picture of another app
            // does not stay under it.
            let n = now
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                guard self.now == n, self.seen != n, !self.over else { return }
                if self.shownPid != self.pid { self.card?.clear(); self.card?.dim(self.away != nil); self.window = 0; self.shownPid = self.pid }
                self.rename()
            }
        } else {
            // It opens with the first picture. Without one it opens all the same, and says why.
            let n = now
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { if self.now == n, !self.over { self.open() } }
        }
    }

    private var home: NSScreen? {
        NSScreen.screens.first { spot.display != 0 && ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == spot.display } ?? NotchPlace.home
    }
    private static func area(_ s: NSScreen) -> CGRect {
        let v = s.visibleFrame, bar = max(s.frame.maxY - v.maxY, s.safeAreaInsets.top)
        return CGRect(x: v.minX, y: v.minY, width: v.width, height: s.frame.maxY - bar - v.minY).insetBy(dx: 12, dy: 11)
    }
    private func size(_ a: CGRect) -> CGSize { MirrorCard.size(min(spot.width, a.width), card?.aspect ?? 1.6, most: a.height) }
    private var pixels: CGSize {
        guard let s = home else { return CGSize(width: 648, height: 600) }
        let a = Mirror.area(s), r = MirrorCard.room(min(spot.width, a.width), most: a.height), k = s.backingScaleFactor
        return CGSize(width: r.width * k, height: r.height * k)
    }

    private func open() {
        guard let float, let card, let s = home, pid != 0, allowed else { return }
        Mirror.lock.lock(); let on = wish != nil && !muted; Mirror.lock.unlock()
        guard on, !float.shown || float.leaving else { return }
        guard Mirror.offstage || NSWorkspace.shared.frontmostApplication?.processIdentifier != pid else { return }
        rename()
        shownPid = pid; grab = nil
        card.gripCorner = 3 - spot.corner
        let a = Mirror.area(s)
        float.arrive(from: NotchPlace(s), to: spot.rect(size(a), in: a))
        card.working()
        publish()
    }
    /// Back into the notch, until there is a reason to come out again.
    private func fold() {
        guard let float, float.shown else { return }
        float.leave(to: (home ?? NSScreen.screens.first).map(NotchPlace.init) ?? .nowhere)
        publish()
    }

    private func build() {
        guard card == nil else { return }
        let c = MirrorCard(frame: .zero), f = MirrorFloat(c)
        card = c; float = f
        c.onClose = { [weak self] in
            guard let self else { return }
            Mirror.lock.lock(); self.muted = self.wish != nil; Mirror.lock.unlock()
            self.source.stop(); self.fold()
        }
        c.onShow = { [weak self] in if let self, self.shownPid != 0, !Safety.shared.stopped { self.onOpen?(self.shownPid) } }
        c.onStop = { [weak self] in
            guard let self else { return }
            audit("the user pressed Stop on the live miniature")
            // What the task still does until it has stopped does not bring it back.
            self.nextStep?.cancel(); self.over = true
            self.card?.say("Stopping", look: 4)
            Mirror.lock.lock(); self.wish = nil; self.muted = true; self.turn += 1; let n = self.turn; Mirror.lock.unlock()
            self.leave(after: 2, n)
            self.onStop?()                  // an end() from there has the last word
        }
        c.onHand = { [weak self] corner, phase in self?.hand(corner, phase, NSEvent.mouseLocation) }
        f.onMove = { [weak self] in self?.publish() }
        f.onGone = { [weak self] in
            guard let self else { return }
            self.card?.clear(); self.publish()
            self.window = 0
        }
        source.onPicture = { [weak self] p in self?.picture(p) }
        // Once there is a picture its own shape counts: another window's shape would only squeeze the old one.
        source.onShape = { [weak self] a, n in if let self, n == self.now, self.card?.empties == true { self.shape(a) } }
        source.onAway = { [weak self] a, n in if let self, n == self.now { self.gone(a) } }
        source.onHalt = { [weak self] in self?.vanish() }
        follow()
    }

    private func picture(_ p: MirrorSource.Picture) {
        // A late one of the window on show counts too: if that window now keeps still, no other follows.
        guard let card, let float, pid != 0, p.turn == now || p.window == window else { return }
        guard allowed else { vanish(); return }
        // The window is not to be seen: only pictures that come well after it left are of something that still moves there.
        if away != nil {
            guard away == .elsewhere, msSince(awayAt) > 800 else { return }
            card.dim(false)
        }
        let other = window != 0 && window != p.window && float.shown, current = p.turn == now, first = current && seen != now
        if current { seen = now }
        window = p.window
        shape(p.aspect)
        card.put(p.surface, part: p.part, keep: p.sample, slide: other)
        if first { rename(); shownPid = pid }
        if !float.shown || float.leaving, current, !over { open() }
        point()
        onFrame?(p.surface, p.at)
    }
    private func shape(_ a: CGFloat) {
        guard let card, let float, card.shape(a) else { return }
        place(float, bounce: false)
    }
    private func place(_ f: MirrorFloat, bounce: Bool) {
        guard f.shown, !f.leaving, grab == nil, let s = home else { return }
        let a = Mirror.area(s)
        f.go(to: spot.rect(size(a), in: a), bounce: bounce)
    }

    private func gone(_ a: MirrorSource.Away?) {
        away = a; awayAt = nowNs()
        if a == .ended {            // the person ended the recording in the menu bar: as if they had pressed Close
            Mirror.lock.lock(); muted = wish != nil; Mirror.lock.unlock()
            source.stop(); fold(); return
        }
        if a == .secret { card?.clear() }
        card?.dim(a != nil)
        tellLine()
        if a == .quit {
            let n = now
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { if n == self.now, self.away == .quit { self.end(nil, after: 0) } }
        }
    }

    // MARK: the line

    /// Every step can be read: it stays at least a third of a second, and of several only the newest follows.
    private func next(_ s: String) {
        guard !over else { return }
        nextStep?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, !self.over else { return }
            self.steppedAt = nowNs(); self.stepText = s
            self.tellLine(); self.card?.working()
        }
        nextStep = w
        let wait = steppedAt == 0 ? 0 : max(0, 350 - msSince(steppedAt)) / 1000
        if wait == 0 { w.perform() } else { DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: w) }
    }
    private func tellLine() {
        guard let card, !over else { return }
        guard let away else { card.say(stepText.isEmpty ? "Working" : stepText, look: 0); return }
        let why: String
        switch away {
        case .minimized: why = "Minimized"
        case .hidden: why = "Hidden"
        case .elsewhere: why = "Not on this desktop"
        case .closed: why = "Window closed"
        case .none: why = "No window yet"
        case .quit: why = "The app has quit"
        case .secret: why = "Private, not shown"
        case .ended: why = "Picture ended"
        }
        card.say(stepText.isEmpty || away == .quit ? why : "\(why) · \(stepText)", look: 1)
    }

    private func finish(_ s: String?, _ secs: Double, _ worked: Bool?, _ n: Int) {
        nextStep?.cancel()
        guard let float, float.shown, !float.leaving else { now = n; pid = 0; source.stop(); return }
        over = true
        card?.say(s ?? (stepText.isEmpty ? "Working" : stepText), look: worked == nil ? 4 : worked == true ? 2 : 3)
        leave(after: secs, n)
    }
    private func leave(after secs: Double, _ n: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + secs) { [self] in
            guard latest(n) else { return }                     // it has something new to show
            // Not from under the pointer. (Asked where it is: a window that lets clicks through is not told that it has left.)
            if card?.hovering == true, let float, float.shown, float.target.contains(NSEvent.mouseLocation) { leave(after: 0.5, n); return }
            now = n; pid = 0; stepText = ""; source.stop(); fold()
        }
    }

    /// Main thread. Stopped or locked: at once, without a movement, and nothing that was seen is kept. It is noticed here
    /// within half a second; called from Safety's onChange it happens immediately.
    func vanish() {
        Mirror.lock.lock(); wish = nil; turn += 1; now = turn; Mirror.lock.unlock()
        nextStep?.cancel()
        source.stop(); pid = 0; stepText = ""; away = nil
        card?.clear(); float?.gone(); publish()
    }

    // MARK: the person's hand

    private var grab: (rect: CGRect, at: CGPoint, trail: [(CGPoint, UInt64)])?

    /// `corner` nil: the card is moved; else it is resized by that corner. `m`: the pointer, AppKit's coordinates.
    func hand(_ corner: Int?, _ phase: Int, _ m: CGPoint) {
        guard let float, float.shown, !float.leaving else { grab = nil; return }
        if phase == 0 { grab = (float.target, m, []) }
        guard var g = grab else { return }
        let dx = m.x - g.at.x, dy = m.y - g.at.y
        g.trail = Array((g.trail + [(m, nowNs())]).suffix(6))
        var r = g.rect.offsetBy(dx: dx, dy: dy)
        let mid = CGPoint(x: r.midX, y: r.midY)
        let scr = corner == nil ? NSScreen.screens.first { $0.frame.contains(mid) } ?? home : home
        guard let s = scr else { return }
        let a = Mirror.area(s)
        if let c = corner {
            // Along the diagonal, with the opposite corner held.
            let sx: CGFloat = c % 2 == 0 ? -1 : 1, sy: CGFloat = c < 2 ? 1 : -1
            let most = MirrorCard.widths.upperBound, slope = (MirrorCard.size(g.rect.width + 10, card?.aspect ?? 1.6, most: a.height).height - g.rect.height) / 10
            let w = min(max(g.rect.width + (dx * sx + dy * sy * slope) / (1 + slope * slope), MirrorCard.widths.lowerBound), most, a.width).rounded()
            let size = MirrorCard.size(w, card?.aspect ?? 1.6, most: a.height)
            r = CGRect(x: c % 2 == 0 ? g.rect.maxX - size.width : g.rect.minX, y: c < 2 ? g.rect.minY : g.rect.maxY - size.height, width: size.width, height: size.height)
            spot.width = size.width
        }
        if phase < 2 { grab = g; float.hold(r); return }
        grab = nil
        spot.display = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        if corner != nil { spot.set(r, in: a) } else {
            // The speed of the last tenth of a second; a hand that has come to rest throws nothing.
            var v = CGVector.zero
            if let b = g.trail.last, let f = g.trail.first(where: { b.1 - $0.1 < 100_000_000 }), b.1 > f.1 {
                let t = max(Double(b.1 - f.1) / 1e9, 0.02)
                v = CGVector(dx: (b.0.x - f.0.x) / t, dy: (b.0.y - f.0.y) / t)
            }
            spot.letGo(r, speed: v, in: a)
        }
        spot.save()
        card?.gripCorner = 3 - spot.corner
        place(float, bounce: corner == nil)
        source.fit(pixels)
    }

    // MARK: for the other parts of the app

    private func publish() {
        var f: [CGRect] = [], n: Set<Int> = [], on = false, aside = false
        if let float, float.shown {
            n = [float.front.windowNumber, float.back.windowNumber]
            on = !float.leaving
            aside = nowNs() < float.asideUntil
            let top = NSScreen.screens.first?.frame.maxY ?? 0
            for r in float.leaving ? [float.rect] : [float.rect, float.target] { f.append(CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height)) }
        }
        Mirror.lock.lock(); Mirror._frames = f; Mirror._aside = aside; Mirror._numbers = n; _open = on; Mirror.lock.unlock()
    }
    private func stepAside() {
        guard let float, float.shown else { return }
        float.asideUntil = nowNs() + 1_500_000_000
        float.refresh()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.55) { [weak self] in
            guard let self, let f = self.float else { return }
            f.refresh()
            if self.card?.hovering == true, !f.rect.contains(NSEvent.mouseLocation) { self.card?.hover(false) }
        }
        publish()
    }

    /// Follows the app in front and the displays.
    private func follow() {
        guard !following else { return }
        following = true
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            // Apps sometimes come forward for a moment only.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if let self, !self.over { self.decide() } }
        }
        nc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: nil) { [weak self] _ in self?.source.otherDesktop() }
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in self?.vanish() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            // macOS moves windows about by itself at first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                guard let self, let f = self.float else { return }
                self.grab = nil; f.relink()
                self.place(f, bounce: false); self.source.fit(self.pixels)
            }
        }
    }
    /// If nobody ends it: five minutes after the last word from the app it leaves.
    private func watch() {
        guard clock == nil else { return }
        let t = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            guard let self else { return }
            Mirror.lock.lock(); let on = self.wish != nil, idle = nowNs() - self.lastCall; Mirror.lock.unlock()
            if !on { self.clock?.invalidate(); self.clock = nil } else if idle > 300_000_000_000 { self.end(nil, after: 0) }
        }
        t.tolerance = 2
        RunLoop.main.add(t, forMode: .common); clock = t
    }

    // MARK: for tests

    var view: MirrorCard? { card }
    /// AppKit's coordinates: where it is and where it is going. Nil: not on show.
    var frames: (now: CGRect, goal: CGRect)? { float.flatMap { $0.shown ? ($0.rect, $0.target) : nil } }
    @discardableResult func pass(_ dt: Double) -> Bool { float?.step(dt) ?? false }
}
