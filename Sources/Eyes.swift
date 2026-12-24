import AppKit
import Accelerate
import ImageIO
import ScreenCaptureKit
import Vision

/// The live view of the screen. One ScreenCaptureKit stream of the display that holds the front app's window is
/// watched here on the Mac: the newest frame is always at hand, and what changed, where and when, is known without
/// asking. Claude gets pictures and text made from the newest frame.
///
/// Never kept: a frame that may show an app that holds passwords. Claude9's own windows are left out as well.
/// All frames are forgotten on stop(), on the emergency stop and when the screen locks. Nothing is written to disk.
///
/// All areas are in global screen points with the origin at the top left, as in Accessibility.
final class Eyes: NSObject, SCStreamOutput, SCStreamDelegate {
    static let shared = Eyes()

    /// starting also means: live, but there is no picture to give right now (an app that must not be seen just opened).
    enum State: Equatable { case off, starting, live, failed(String) }
    enum Pace: Int { case resting = 2, watching = 5, working = 15 }       // frames a second at most
    struct Words { let text: String; let frame: CGRect; let sure: Float }

    private struct Frame {
        let sample: CMSampleBuffer          // held so that macOS does not draw the next frame into this one
        let pixels: CVPixelBuffer
        let area: CGRect                    // the display
        let own: [CGRect]                   // Claude9's own windows that are in it, painted over in every picture
        var scale: CGFloat { CGFloat(CVPixelBufferGetWidth(pixels)) / area.width }
    }
    private struct Change { let at: UInt64; let seen: UInt64; let areas: [CGRect]; let first: Bool }     // drawn at, handled here at
    private struct Line { let words: Words; let raw: VNRecognizedText; let region: CGRect }

    // Shared by all threads, under `cond`. Nothing slow is done while it is held.
    private let cond = NSCondition()
    private var _state = State.off
    private var _onState: (() -> Void)?
    private var _onChange: (([CGRect], UInt64) -> Void)?
    private var _pace = Pace.watching
    private var wanted = false              // start() was called and nothing has ended it since
    private var waiters = 0                 // calls inside waitForChange: they need the quick pace
    private var quickAt: UInt64 = 0         // since when the stream runs at the quickest pace; 0: it does not
    private var stream: SCStream?           // frames of any other stream are ignored
    private var streamArea = CGRect.zero    // the display it shows
    private var newest: Frame?
    private var newestAt: UInt64 = 0        // when the screen last changed
    private var epoch = 0                   // goes up whenever everything is forgotten
    private var history: [Change] = []
    private var lines: [Line] = []          // text read so far, valid outside `stale`
    private var stale: [CGRect] = []
    private var owed: UInt64 = 0            // since when frames have been dropped with none kept after them; 0: none
    private var _ownAreas: (() -> [CGRect])?
    private var _counts = (kept: 0, dropped: 0)
    private var told: UInt64 = 0, untold: [CGRect] = [], telling = false       // onChange, at most 10 a second

    // Only on `q`.
    private let q = DispatchQueue(label: "claude9.eyes", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var run = 0                     // number of the current attempt: answers to earlier ones are ignored
    private var busy = false                // an attempt to start is under way
    private var begunAt: UInt64 = 0, liveAt: UInt64 = 0, nextTry: UInt64 = 0
    private var tries = 0
    private var chosen: CGDirectDisplayID = 0       // the front app's display; `display` is another one if macOS does not offer it
    private var display: CGDirectDisplayID = 0, displayArea = CGRect.zero, displayPixels = 0
    private var filtering = false, filterAgain = false, filteredAt: UInt64 = 0
    private var rate = 0, lowerAt: UInt64 = 0
    private var ticks = 0
    private var following = false

    // Which windows are on the screen, under `gate`.
    private let gate = NSLock()
    private var owners: [CGWindowID: (pid: pid_t, hide: Bool)] = [:]
    private var lastIds: [CGWindowID] = []
    private var leftOut = Set<pid_t>()      // the apps the filter in effect leaves out
    private var carriers = Set<pid_t>(), carriedAt: UInt64 = 0, idsAt: UInt64 = 0     // programs of macOS that may show something of an app the person keeps Claude9 out of
    private var hideOwn = true              // the filter should leave out Claude9's own windows
    private var smallSince: UInt64 = 0      // on q
    private var clearSince: UInt64? = 0     // nil: an app that must not be seen is on the screen and not yet left out

    private let frames = DispatchQueue(label: "claude9.eyes.frames", qos: .userInitiated)
    private let out = DispatchQueue(label: "claude9.eyes.out", qos: .userInitiated)
    private let reading = NSLock()          // one text reading at a time

    private static let keepNs: UInt64 = 60_000_000_000
    private static let ticksToNs: Double = {
        var t = mach_timebase_info(); mach_timebase_info(&t)
        return Double(t.numer) / Double(t.denom)
    }()

    // MARK: - state

    var state: State { cond.lock(); defer { cond.unlock() }; return _state == .live && owed != 0 ? .starting : _state }
    var onState: (() -> Void)? {
        get { cond.lock(); defer { cond.unlock() }; return _onState }
        set { cond.lock(); _onState = newValue; cond.unlock() }
    }
    var onChange: ((_ areas: [CGRect], _ at: UInt64) -> Void)? {
        get { cond.lock(); defer { cond.unlock() }; return _onChange }
        set { cond.lock(); _onChange = newValue; cond.unlock() }
    }

    /// Where Claude9 is showing something itself (the visible shapes, not the frames of its transparent panels). Asked
    /// on any thread, several times a second, so it must be quick. Without it, macOS leaves Claude9's windows out, which
    /// makes the window server draw the whole screen a second time whenever anything on it moves, the pet included:
    /// about a third of a processor core. With it, small areas are painted over here instead, at no cost. As soon as
    /// they add up to more than a twentieth of the display, macOS leaves the windows out after all.
    var ownAreas: (() -> [CGRect])? {
        get { cond.lock(); defer { cond.unlock() }; return _ownAreas }
        set { cond.lock(); _ownAreas = newValue; cond.unlock(); q.async { self.chooseOwn(); self.refilter() } }
    }

    /// It has run at its quickest pace for a moment: the picture it has is less than a tenth of a second old.
    var isQuick: Bool {
        cond.lock(); defer { cond.unlock() }
        return _state == .live && owed == 0 && newest != nil && quickAt != 0 && msSince(quickAt) > 150
    }
    /// Something of Claude9 itself is painted over somewhere in this area.
    func isPainted(_ a: CGRect) -> Bool {
        cond.lock(); let own = newest?.own ?? []; cond.unlock()
        return (own + shownOwn()).contains { $0.intersects(a) }
    }

    /// Frames kept and frames dropped because they might have shown an app that must not be seen.
    var counts: (kept: Int, dropped: Int) { cond.lock(); defer { cond.unlock() }; return _counts }

    private func tellState() { DispatchQueue.main.async { self.onState?() } }
    private func set(_ s: State) {
        cond.lock()
        if s == .starting, !wanted { cond.unlock(); return }        // stop() came first
        let was = _state; _state = s; cond.broadcast(); cond.unlock()
        if was != s { tellState() }
    }

    /// Nothing is watched or handed out while this is false.
    private var allowed: Bool { !Safety.shared.stopped && !ScreenLock.blocked }

    func start() {
        guard CGPreflightScreenCaptureAccess(), allowed else { return }
        cond.lock()
        let already = wanted
        wanted = true
        cond.unlock()
        if already { return }
        q.async { self.tries = 0; self.nextTry = 0; self.follow(); self.startTimer(); self.tick() }
    }

    /// Everything seen is forgotten before this returns.
    func stop() {
        cond.lock(); wanted = false; cond.unlock()
        forget()
        set(.off)
        q.async {
            self.cond.lock(); let again = self.wanted; self.cond.unlock()
            self.endStream()
            if !again { self.timer?.cancel(); self.timer = nil }
        }
    }

    func pace(_ p: Pace) {
        cond.lock(); let same = _pace == p; _pace = p; cond.unlock()
        if !same { q.async { self.applyPace() } }
    }

    /// Drops every frame, all text and all history, on whatever thread notices the reason.
    private func forget() {
        cond.lock()
        epoch += 1
        newest = nil; newestAt = 0; history = []; lines = []; stale = []; untold = []; owed = 0
        let old = stream
        stream = nil
        cond.broadcast()
        cond.unlock()
        old?.stopCapture { _ in }
    }

    // MARK: - starting and staying alive (on q)

    private func startTimer() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + 0.25, repeating: 0.25, leeway: .milliseconds(60))
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t
        t.resume()
    }

    private func follow() {
        guard !following else { return }
        following = true
        let nc = NSWorkspace.shared.notificationCenter
        // An app that must not be seen is left out as soon as it starts, before it has a window if macOS allows;
        // once it has quit, its process id may belong to another app.
        nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: nil) { [weak self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  Eyes.mustHide(app.processIdentifier) else { return }
            self?.q.async { self?.refilter() }
        }
        nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: nil) { [weak self] n in
            guard let self, let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self.gate.lock(); let was = self.leftOut.contains(app.processIdentifier); self.gate.unlock()
            if was { self.q.async { self.refilter() } }
        }
        // Forgets at once; the timer would notice within a quarter of a second.
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: nil) { [weak self] _ in
            self?.halt()
        }
    }

    /// An app must not be seen any more, or may be again: every picture is dropped, and the stream starts anew without it.
    func rulesChanged() {
        gate.lock(); owners = [:]; lastIds = []; clearSince = nil; gate.unlock()
        halt()
        q.async { self.tick() }
    }

    /// The screen cannot be watched for now (locked or asleep). It goes on by itself afterwards.
    private func halt() {
        forget()
        cond.lock(); let on = wanted; cond.unlock()
        if on { set(.off) }
        q.async { self.endStream() }
    }

    private func endStream() {
        run += 1; busy = false; filtering = false; filterAgain = false; rate = 0
        forget()
    }

    private func tick() {
        cond.lock(); let on = wanted, has = stream != nil, due = owed; cond.unlock()
        guard on else { return }
        if Safety.shared.stopped { stop(); return }             // the app starts it again when the person resumes
        if ScreenLock.blocked || CGDisplayIsAsleep(CGMainDisplayID()) != 0 {
            if has || busy || state != .off { halt() }
            tries = 0; nextTry = 0
            return
        }
        let now = nowNs()
        if !has {
            if busy {
                if now - begunAt > 10_000_000_000 { fail("macOS did not start the screen stream.") }
            } else if now >= nextTry { begin() }
            return
        }
        ticks &+= 1
        if liveAt == 0, due == 0, now - begunAt > 10_000_000_000 { fail("macOS sent no picture of the screen."); return }
        if liveAt != 0, now - liveAt > 30_000_000_000 { tries = 0 }
        chooseOwn()
        // Another resolution, another arrangement, or the front app moved to another display: a new stream.
        let moved = checkWindows()
        if CGDisplayBounds(display) != displayArea || CGDisplayPixelsWide(display) != displayPixels
            || ((moved || ticks % 4 == 0) && frontDisplay() != chosen) {
            endStream(); begin(); return
        }
        // Frames were dropped and none came after them, because the screen is still: a new stream starts with a full picture.
        // The same when macOS does not manage to leave the app out within ten seconds, or does not answer at all.
        gate.lock(); let clear = clearSince; gate.unlock()
        if due != 0, now - max(due, begunAt) > 10_000_000_000 { endStream(); begin(); return }
        if due != 0, !filtering {
            if clear == nil { if now - filteredAt > 1_000_000_000 { refilter() } }
            else if now - max(due, filteredAt, clear ?? 0) > 1_000_000_000 { endStream(); begin(); return }
        }
        applyPace()
    }

    /// Longer pauses each time, then it gives up.
    private func fail(_ why: String, final: Bool = false) {
        cond.lock(); let on = wanted; cond.unlock()
        guard on else { endStream(); return }
        endStream()
        tries += 1
        let pauses: [Double] = [0.5, 1, 2, 4, 8]
        if final || tries > pauses.count {
            audit("live view: given up (\(why))")
            cond.lock(); wanted = false; cond.unlock()
            timer?.cancel(); timer = nil
            set(.failed(why))
        } else {
            nextTry = nowNs() + UInt64(pauses[tries - 1] * 1e9)
            set(.starting)
        }
    }

    private func begin() {
        // Asking for the content of the screen without the permission would make macOS ask the person for it.
        guard CGPreflightScreenCaptureAccess() else { fail("Claude9 may no longer record the screen.", final: true); return }
        run += 1
        let me = run
        busy = true; begunAt = nowNs(); liveAt = 0
        set(.starting)
        chooseOwn()
        let id = frontDisplay()
        chosen = id
        content { [self] c, err in
            guard run == me else { return }
            guard let c, let d = c.displays.first(where: { $0.displayID == id }) ?? c.displays.first else {
                fail(err.map(Eyes.words) ?? "macOS reports no display.", final: Eyes.isFinal(err)); return
            }
            display = d.displayID; displayArea = CGDisplayBounds(d.displayID); displayPixels = CGDisplayPixelsWide(d.displayID)
            guard displayArea.width >= 1, displayArea.height >= 1 else { fail("The display reports no size."); return }
            let (filter, hidden) = self.filter(d, c)
            cond.lock(); rate = fps; quickAt = rate == Pace.working.rawValue ? nowNs() : 0; cond.unlock()
            let s = SCStream(filter: filter, configuration: configuration(filter), delegate: self)
            do { try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: frames) }
            catch { fail(Eyes.words(error)); return }
            setLeftOut(hidden)
            filteredAt = nowNs()
            cond.lock()
            // The person may have stopped everything while macOS was getting ready.
            guard wanted, !Safety.shared.stopped else { cond.unlock(); endStream(); return }
            stream = s; streamArea = displayArea
            cond.unlock()
            s.startCapture { [weak self] e in
                self?.q.async {
                    guard let self, self.run == me else { return }
                    self.busy = false
                    if let e { self.fail(Eyes.words(e), final: Eyes.isFinal(e)) }
                }
            }
        }
    }

    private func content(_ then: @escaping (SCShareableContent?, Error?) -> Void) {
        // Also the apps whose windows are hidden now: a password app is then left out before it shows a window.
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { [q] c, e in q.async { then(c, e) } }
    }

    /// Frames a second at most. Called with `cond` held.
    private var fps: Int { waiters > 0 ? Pace.working.rawValue : _pace.rawValue }

    private func configuration(_ f: SCContentFilter) -> SCStreamConfiguration {
        let c = SCStreamConfiguration(), k = max(1, CGFloat(f.pointPixelScale))
        c.width = Int((displayArea.width * k).rounded()); c.height = Int((displayArea.height * k).rounded())
        // A third of the memory of BGRA, quicker to scale down, and what JPEG stores anyway.
        c.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        c.colorMatrix = kCVImageBufferYCbCrMatrix_ITU_R_601_4
        c.colorSpaceName = CGColorSpace.sRGB
        c.showsCursor = false
        c.queueDepth = 4            // the newest frame, one being compared, one being turned into a picture, one to draw into
        c.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, rate)))
        lastFilter = f
        return c
    }
    private var lastFilter: SCContentFilter?

    private func applyPace() {
        cond.lock(); let want = fps, s = stream; cond.unlock()
        guard let s, let f = lastFilter, rate != 0, liveAt != 0 else { return }
        if want == rate { lowerAt = 0; return }
        if want < rate {            // slower only after a second, so that a row of short waits does not switch to and fro
            if lowerAt == 0 { lowerAt = nowNs() }
            if msSince(lowerAt) < 1000 { return }
        }
        lowerAt = 0; rate = want
        let quick = want == Pace.working.rawValue
        if !quick { cond.lock(); quickAt = 0; cond.unlock() }
        s.updateConfiguration(configuration(f)) { [self] _ in
            guard quick else { return }
            cond.lock(); if stream === s { quickAt = nowNs(); cond.broadcast() }; cond.unlock()
        }
    }

    private static func words(_ e: Error) -> String { "The screen stream ended: \(clean(e.localizedDescription, 160))" }
    /// The person said no, or ended the recording in the menu bar. That is an answer, not a fault to retry.
    private static func isFinal(_ e: Error?) -> Bool {
        guard let e = e as NSError?, e.domain == SCStreamErrorDomain else { return false }
        return e.code == SCStreamError.Code.userDeclined.rawValue || e.code == SCStreamError.Code.userStopped.rawValue
    }

    func stream(_ s: SCStream, didStopWithError e: Error) {
        q.async {
            self.cond.lock(); let mine = self.stream === s; self.cond.unlock()
            if mine { self.fail(Eyes.words(e), final: Eyes.isFinal(e)) }
        }
    }

    /// The display with the front app's frontmost ordinary window.
    private func frontDisplay() -> CGDirectDisplayID {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &n) == .success, n > 1 else { return CGMainDisplayID() }
        let front = Engine.shared.frontPid != 0 ? Engine.shared.frontPid : NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        guard let f = BG.windows(of: front).first(where: { $0.layer == 0 })?.frame else {
            return display != 0 && ids.prefix(Int(n)).contains(display) ? display : CGMainDisplayID()
        }
        func share(_ d: CGDirectDisplayID) -> CGFloat { let r = CGDisplayBounds(d).intersection(f); return r.isNull ? 0 : r.width * r.height }
        return ids.prefix(Int(n)).max { share($0) < share($1) } ?? CGMainDisplayID()
    }

    // MARK: - what must not be seen

    private static func mustHide(_ pid: pid_t, bundle: String = "", name: String = "") -> Bool {
        if pid == getpid() { return true }
        if case .blocked = cachedPolicy(pid) { return true }
        // Asked afresh as well: what is remembered may be from before macOS knew which app this process is.
        let bundle = bundle.isEmpty ? bundleId(pid) : bundle
        if case .blocked = appPolicy(bundle: bundle, name: name.isEmpty ? appName(pid) : name) { return true }
        // Before macOS 15 the saved passwords are a page of System Settings.
        if #available(macOS 15, *) { return false }
        return bundle == "com.apple.systempreferences"
    }

    /// What the app says it is showing. Areas that make no sense (not a number, endless) would stop Claude9 later on.
    private func askOwn() -> [CGRect]? {
        ownAreas?().filter { r in [r.minX, r.minY, r.width, r.height].allSatisfy { $0.isFinite && abs($0) < 1e6 } && r.width > 0 && r.height > 0 }
    }

    /// Claude9's own windows: left out by macOS, or painted over because they are small? On q.
    private func chooseOwn() {
        let all = askOwn().map { $0.reduce(0) { $0 + $1.width * $1.height } }
        let large = all.map { $0 > displayArea.width * displayArea.height / 20 } ?? true
        gate.lock(); let was = hideOwn; gate.unlock()
        // Back to painting only after two seconds, so that opening and closing the notch does not change the filter each time.
        if large { smallSince = 0 } else if smallSince == 0 { smallSince = nowNs() }
        let hide = large || (was && all != nil && displayArea.width > 0 && msSince(smallSince) < 2000)
        guard hide != was else { return }
        gate.lock(); hideOwn = hide; lastIds = []; gate.unlock()
        refilter()
    }

    /// The parts of the screen that show Claude9 itself and that the filter in effect does not leave out.
    private func shownOwn() -> [CGRect] {
        gate.lock(); let out = leftOut.contains(getpid()); gate.unlock()
        return out ? [] : askOwn() ?? []
    }

    private func filter(_ d: SCDisplay, _ c: SCShareableContent) -> (SCContentFilter, Set<pid_t>) {
        gate.lock(); let own = hideOwn; gate.unlock()
        let also = KeptOut.carriers()
        let hide = c.applications.filter { a in
            a.processID == getpid() ? own : also.contains(a.processID) || Eyes.mustHide(a.processID, bundle: a.bundleIdentifier, name: a.applicationName)
        }
        return (SCContentFilter(display: d, excludingApplications: hide, exceptingWindows: KeptOut.wallpaper(c, also)), Set(hide.map(\.processID)))
    }

    private func setLeftOut(_ pids: Set<pid_t>) {
        gate.lock(); leftOut = pids; lastIds = []; gate.unlock()
        checkWindows()
    }

    /// Compares the windows on the screen with what the filter leaves out. True when they changed since the last look.
    /// A list of numbers is all that is asked for as long as nothing changed.
    @discardableResult
    private func checkWindows() -> Bool {
        let painted = ownAreas != nil
        gate.lock()
        let first = Screen.ids()
        // A window takes a moment to arrive in the Dock: with an app on the person's list it is asked a few times more.
        if first == lastIds, !first.isEmpty, !KeptOut.some || msSince(idsAt) > 2500 || msSince(carriedAt) < 250 { gate.unlock(); return false }
        gate.unlock()
        // May ask the Dock: not under the lock, which the main thread takes too. (Stage Manager is in every filter as well, but no
        // frame is held back for it: it is not certain that macOS always lists it among what can be left out.)
        let asked = nowNs(), carry = KeptOut.carriers(strip: false)
        gate.lock()
        let ids = Screen.ids(), same = ids == lastIds && !ids.isEmpty
        if !same { idsAt = nowNs() }
        lastIds = ids
        let new = ids.filter { owners[$0] == nil }
        if !new.isEmpty {
            for w in Screen.owners(of: new) { owners[w.id] = (w.pid, Eyes.mustHide(w.pid, name: w.name)) }
            if owners.count > 2000 { let on = Set(ids); owners = owners.filter { on.contains($0.key) } }
        }
        var secret = false, own = false
        let me = getpid(), was = carriers
        if asked >= carriedAt { carriers = carry; carriedAt = asked }           // (another thread can have asked later and been quicker)
        // The Dock may be seen again once no such window lies in it any more.
        if !was.subtracting(carriers).isDisjoint(with: leftOut) { own = true }
        for id in ids {
            // A window that was gone again before its owner could be asked: nobody knows whose it was.
            guard let o = owners[id] else { secret = true; continue }
            guard o.hide || carriers.contains(o.pid), !leftOut.contains(o.pid) else { continue }
            if o.pid != me { secret = true } else if hideOwn { own = true; if !painted { secret = true } }      // nobody can paint over it
        }
        if ids.isEmpty { secret = true }
        if secret { clearSince = nil } else if clearSince == nil { clearSince = nowNs() }
        if ids.contains(where: { owners[$0] == nil }) { lastIds = [] }        // ask again next time
        gate.unlock()
        if secret || own { q.async { self.refilter() } }
        return !same
    }

    /// A frame may be kept when nothing on the screen had to be left out that was not, from before it was drawn until now.
    private func mayKeep(drawnAt t: UInt64) -> Bool {
        checkWindows()
        gate.lock(); defer { gate.unlock() }
        guard let c = clearSince else { return false }
        return t >= c
    }

    private func refilter() {
        cond.lock(); let s = stream; cond.unlock()
        guard let s else { return }
        if filtering { filterAgain = true; return }
        let since = msSince(filteredAt)
        if since < 300 {
            filtering = true
            let me = run
            q.asyncAfter(deadline: .now() + (300 - since) / 1000) { if self.run == me { self.filtering = false; self.refilter() } }
            return
        }
        filtering = true
        let me = run
        func done() {
            filtering = false; filteredAt = nowNs()
            if filterAgain { filterAgain = false; refilter() }
        }
        content { [self] c, _ in
            guard run == me else { return }
            guard let c, let d = c.displays.first(where: { $0.displayID == display }) else { done(); return }
            let (f, hidden) = self.filter(d, c)
            gate.lock(); let same = hidden == leftOut; gate.unlock()
            if same { done(); return }
            // From now on nobody knows whether these are still left out.
            gate.lock(); leftOut.formIntersection(hidden); gate.unlock()
            lastFilter = f
            s.updateContentFilter(f) { [weak self] e in
                self?.q.async {
                    guard let self, self.run == me else { return }
                    if e == nil { self.setLeftOut(hidden) }
                    done()
                }
            }
        }
    }

    // MARK: - frames

    func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              let info = (CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              info[.status] as? Int == SCFrameStatus.complete.rawValue,         // any other status brings no picture
              let px = CMSampleBufferGetImageBuffer(b) else { return }
        guard allowed else { forget(); q.async { self.tick() }; return }
        let now = nowNs()
        let at = min(now, (info[.displayTime] as? UInt64).map { UInt64(Double($0) * Eyes.ticksToNs) } ?? now)
        let keep = mayKeep(drawnAt: at)

        cond.lock()
        guard stream === s else { cond.unlock(); return }
        guard keep else {
            _counts.dropped += 1
            let news = owed == 0 && _state == .live
            if owed == 0 { owed = now }
            newest = nil; lines = []; stale = []        // what was there before is no longer what is on the screen
            epoch += 1
            cond.unlock()
            if news { tellState() }
            return
        }
        let old = newest, area = streamArea
        cond.unlock()

        let size = CGSize(width: CVPixelBufferGetWidth(px), height: CVPixelBufferGetHeight(px))
        guard area.width >= 1, size.width >= 1 else { return }
        let k = size.width / area.width
        // The areas macOS names (dirtyRects) are often too large and now and then leave a small change out. Comparing
        // the whole frame with the one before takes a third of a millisecond and is always right.
        let own = shownOwn(), covered = own + (old?.own ?? [])
        let first = old == nil || CVPixelBufferGetWidth(old!.pixels) != Int(size.width) || CVPixelBufferGetHeight(old!.pixels) != Int(size.height)
        let areas: [CGRect]
        if first { areas = [area] } else {
            areas = Eyes.differences(old!.pixels, px, except: covered.map {
                CGRect(x: ($0.minX - area.minX) * k, y: ($0.minY - area.minY) * k, width: $0.width * k, height: $0.height * k) })
                .map { CGRect(x: area.minX + $0.minX / k, y: area.minY + $0.minY / k, width: $0.width / k, height: $0.height / k).intersection(area) }
        }

        cond.lock()
        guard stream === s else { cond.unlock(); return }
        newest = Frame(sample: b, pixels: px, area: area, own: own)
        _counts.kept += 1
        let back = owed != 0 || _state != .live
        owed = 0; _state = .live
        if !areas.isEmpty {
            newestAt = at
            history.append(Change(at: at, seen: now, areas: areas, first: first))
            if let h = history.first, at > h.at, at - h.at > Eyes.keepNs + 5_000_000_000 {
                history.removeAll { at > $0.at && at - $0.at > Eyes.keepNs }
            }
            stale = first ? [area] : Eyes.merge(stale + areas)
            if first { lines = [] }
            cond.broadcast()
            tellLocked(areas)
        }
        // What Claude9 covered and covers no longer has to be read again, and the other way round.
        if !first, let old, old.own != own { stale = Eyes.merge(stale + covered.map { $0.intersection(area) }) }
        cond.unlock()
        if back {
            tellState()
            q.async { if self.liveAt == 0 { self.liveAt = nowNs(); self.applyPace() } }
        }
    }

    /// Called with `cond` held.
    private func tellLocked(_ areas: [CGRect]) {
        guard _onChange != nil else { untold = []; return }
        untold = Eyes.merge(untold + areas)
        guard !telling else { return }
        telling = true
        let gap = msSince(told)
        out.asyncAfter(deadline: .now() + max(0, 100 - gap) / 1000) { [self] in
            cond.lock()
            telling = false; told = nowNs()
            let a = untold, at = newestAt, f = wanted ? _onChange : nil
            untold = []
            cond.unlock()
            if !a.isEmpty, allowed { f?(a, at) }
        }
    }

    /// Where two frames differ, in pixels, in steps of 32, leaving out what Claude9 itself shows.
    private static func differences(_ a: CVPixelBuffer, _ b: CVPixelBuffer, except: [CGRect]) -> [CGRect] {
        let w = CVPixelBufferGetWidth(a), h = CVPixelBufferGetHeight(a), step = 32, all = [CGRect(x: 0, y: 0, width: w, height: h)]
        guard CVPixelBufferGetPlaneCount(a) == 2, CVPixelBufferGetPlaneCount(b) == 2,
              CVPixelBufferLockBaseAddress(a, .readOnly) == kCVReturnSuccess else { return all }
        defer { CVPixelBufferUnlockBaseAddress(a, .readOnly) }
        guard CVPixelBufferLockBaseAddress(b, .readOnly) == kCVReturnSuccess else { return all }
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let cols = (w + step - 1) / step, rows = (h + step - 1) / step
        var hit = [Bool](repeating: false, count: cols * rows)
        for plane in 0..<2 {        // brightness, then colour at half the height; both have w bytes in a row
            guard let pa = CVPixelBufferGetBaseAddressOfPlane(a, plane), let pb = CVPixelBufferGetBaseAddressOfPlane(b, plane) else { return all }
            let ra = CVPixelBufferGetBytesPerRowOfPlane(a, plane), rb = CVPixelBufferGetBytesPerRowOfPlane(b, plane)
            let high = step >> plane, planeH = CVPixelBufferGetHeightOfPlane(a, plane)
            for y in 0..<min(planeH, rows * high) {
                let la = pa + y * ra, lb = pb + y * rb
                // One comparison for the whole row: most rows are the same.
                if memcmp(la, lb, w) == 0 { continue }
                let t = y / high
                for c in 0..<cols where !hit[t * cols + c] {
                    let x = c * step
                    if memcmp(la + x, lb + x, min(step, w - x)) != 0 { hit[t * cols + c] = true }
                }
            }
        }
        for r in except where r.width > 0 && r.height > 0 {
            func steps(_ lo: CGFloat, _ hi: CGFloat, _ n: Int) -> Range<Int> {
                let a = min(n, max(0, Int(lo) / step))
                return a..<max(a, min(n, Int(hi) / step + 1))
            }
            for t in steps(r.minY, r.maxY, rows) { for c in steps(r.minX, r.maxX, cols) { hit[t * cols + c] = false } }
        }
        // Runs of steps in a row, joined with the same run in the row above.
        var out: [CGRect] = [], open: [Int: Int] = [:]
        for t in 0..<rows {
            var now: [Int: Int] = [:], c = 0
            while c < cols {
                guard hit[t * cols + c] else { c += 1; continue }
                let c0 = c
                while c < cols, hit[t * cols + c] { c += 1 }
                let key = c0 << 16 | c
                if let i = open[key] { out[i].size.height += CGFloat(step); now[key] = i } else {
                    now[key] = out.count
                    out.append(CGRect(x: c0 * step, y: t * step, width: (c - c0) * step, height: step))
                }
            }
            open = now
        }
        return merge(out, gap: CGFloat(step))
    }

    // MARK: - what is on the screen now

    /// How large the steps are in which two pictures are compared, in points.
    var step: CGFloat {
        cond.lock(); defer { cond.unlock() }
        return newest.map { 32 * $0.area.width / max(1, CGFloat(CVPixelBufferGetWidth($0.pixels))) } ?? 16
    }

    /// Seconds since something last changed. ScreenCaptureKit sends a frame only when something changed, so an old
    /// frame is still what is on the screen. Infinite when there is no frame.
    var frameAge: Double {
        cond.lock(); defer { cond.unlock() }
        guard newest != nil else { return .infinity }
        return max(0, msSince(min(newestAt, nowNs()))) / 1000
    }

    /// A JPEG from the newest frame, never larger than the screen's own pixels. `area` in the answer is what the
    /// picture shows: screen point = area origin + pixel × area width / width. Nil when there is no frame, or the
    /// area is not on the display being watched.
    func picture(of area: CGRect?, longSide: Int, quality: CGFloat) -> (jpeg: Data, area: CGRect, width: Int, height: Int)? {
        guard allowed else { return nil }
        cond.lock(); let f = newest, e = epoch; cond.unlock()
        guard let f, let (img, shown) = Eyes.image(f.pixels, scale: f.scale, display: f.area, area: area ?? f.area, own: f.own + shownOwn(), longSide: max(16, longSide)) else { return nil }
        let data = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, img, [kCGImageDestinationLossyCompressionQuality: min(max(quality, 0.05), 1)] as CFDictionary)
        guard CGImageDestinationFinalize(d), still(e) else { return nil }
        return (data as Data, shown, img.width, img.height)
    }

    /// Nothing was forgotten in the meantime, and it may still be shown.
    private func still(_ e: Int) -> Bool {
        guard allowed else { return false }
        cond.lock(); defer { cond.unlock() }
        return epoch == e
    }

    /// Cuts an area out of a frame and scales it. The brightness and colour planes are scaled before they become RGB:
    /// that is a good deal less work than the other way round. longSide nil: as it is, or twice as large when `double`.
    private static func image(_ px: CVPixelBuffer, scale k: CGFloat, display: CGRect, area: CGRect, own: [CGRect], longSide: Int?, double: Bool = false) -> (CGImage, CGRect)? {
        let a = area.standardized.intersection(display)
        guard !a.isNull, a.width >= 1, a.height >= 1, CVPixelBufferGetPlaneCount(px) == 2,
              CVPixelBufferLockBaseAddress(px, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(px, .readOnly) }
        let w = CVPixelBufferGetWidth(px), h = CVPixelBufferGetHeight(px)
        // Colour has one value for two by two pixels, so the cut lies on even pixels.
        let x0 = max(0, Int((a.minX - display.minX) * k)) & ~1, y0 = max(0, Int((a.minY - display.minY) * k)) & ~1
        let x1 = min(w, (Int(((a.maxX - display.minX) * k).rounded(.up)) + 1) & ~1), y1 = min(h, (Int(((a.maxY - display.minY) * k).rounded(.up)) + 1) & ~1)
        let cw = (x1 - x0) & ~1, ch = (y1 - y0) & ~1
        guard cw >= 2, ch >= 2, let yp = CVPixelBufferGetBaseAddressOfPlane(px, 0), let cp = CVPixelBufferGetBaseAddressOfPlane(px, 1) else { return nil }
        let f = longSide.map { min(1, CGFloat($0) / CGFloat(max(cw, ch))) } ?? (double ? 2 : 1)
        let tw = max(2, Int((CGFloat(cw) * f / 2).rounded()) * 2), th = max(2, Int((CGFloat(ch) * f / 2).rounded()) * 2)
        let ry = CVPixelBufferGetBytesPerRowOfPlane(px, 0), rc = CVPixelBufferGetBytesPerRowOfPlane(px, 1)
        var y = vImage_Buffer(data: yp + y0 * ry + x0, height: vImagePixelCount(ch), width: vImagePixelCount(cw), rowBytes: ry)
        var c = vImage_Buffer(data: cp + y0 / 2 * rc + x0, height: vImagePixelCount(ch / 2), width: vImagePixelCount(cw / 2), rowBytes: rc)
        var y2 = vImage_Buffer(), c2 = vImage_Buffer(), rgb = vImage_Buffer()
        defer { free(y2.data); free(c2.data) }
        if tw != cw || th != ch {
            guard vImageBuffer_Init(&y2, vImagePixelCount(th), vImagePixelCount(tw), 8, 0) == kvImageNoError,
                  vImageBuffer_Init(&c2, vImagePixelCount(th / 2), vImagePixelCount(tw / 2), 16, 0) == kvImageNoError,
                  vImageScale_Planar8(&y, &y2, nil, vImage_Flags(kvImageHighQualityResampling)) == kvImageNoError,
                  vImageScale_CbCr8(&c, &c2, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError else { return nil }
            y = y2; c = c2
        }
        guard vImageBuffer_Init(&rgb, vImagePixelCount(th), vImagePixelCount(tw), 32, 0) == kvImageNoError else { return nil }
        var info = toRGB, order: [UInt8] = [3, 2, 1, 0]
        let bytes = rgb.rowBytes * th, shown = CGRect(x: display.minX + CGFloat(x0) / k, y: display.minY + CGFloat(y0) / k, width: CGFloat(cw) / k, height: CGFloat(ch) / k)
        guard let mem = rgb.data, vImageConvert_420Yp8_CbCr8ToARGB8888(&y, &c, &rgb, &info, &order, 255, 0) == kvImageNoError,
              paintOver(own, in: rgb, shown),
              let from = CGDataProvider(dataInfo: nil, data: mem, size: bytes, releaseData: { _, p, _ in free(UnsafeMutableRawPointer(mutating: p)) }) else {
            free(rgb.data); return nil
        }
        guard let img = CGImage(width: tw, height: th, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rgb.rowBytes, space: sRGB,
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                provider: from, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        return (img, shown)
    }
    /// Plain grey where Claude9 itself is.
    private static func paintOver(_ own: [CGRect], in b: vImage_Buffer, _ shown: CGRect) -> Bool {
        let k = CGFloat(b.width) / shown.width
        for r in own {
            let i = r.intersection(shown)
            if i.isNull || i.isEmpty { continue }
            let x0 = max(0, Int((i.minX - shown.minX) * k)), x1 = min(Int(b.width), Int(((i.maxX - shown.minX) * k).rounded(.up)))
            let y0 = max(0, Int((i.minY - shown.minY) * k)), y1 = min(Int(b.height), Int(((i.maxY - shown.minY) * k).rounded(.up)))
            guard x0 < x1, y0 < y1 else { continue }
            for y in y0..<y1 { memset(b.data + y * b.rowBytes + x0 * 4, 0x80, (x1 - x0) * 4) }
        }
        return true
    }
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private static let toRGB: vImage_YpCbCrToARGB = {
        var info = vImage_YpCbCrToARGB()
        var r = vImage_YpCbCrPixelRange(Yp_bias: 0, CbCr_bias: 128, YpRangeMax: 255, CbCrRangeMax: 255, YpMax: 255, YpMin: 0, CbCrMax: 255, CbCrMin: 0)
        vImageConvert_YpCbCrToARGB_GenerateConversion(kvImage_YpCbCrToARGBMatrix_ITU_R_601_4, &r, &info, kvImage420Yp8_CbCr8, kvImageARGB8888, 0)
        return info
    }()

    // MARK: - what changed

    /// Areas that changed after `since` (nowNs), as far back as about a minute. The first frame of a stream counts as
    /// a change of the whole display, because nobody knows what was there before.
    func changed(since: UInt64) -> [CGRect] {
        guard allowed else { return [] }
        cond.lock(); let list = history; cond.unlock()
        var all: [CGRect] = []
        for h in list.reversed() {
            if h.at <= since { break }
            all = Eyes.merge(all + h.areas)
        }
        return all
    }

    /// Returns true once something in the area changed after `since` and has then been still for quietMs; false when
    /// the time runs out first, on cancel, and when the live view ends. After a false, changed(since:) tells whether
    /// nothing happened or it never came to rest. The view runs at its quickest pace meanwhile. "Still" is judged only
    /// from when that pace is reached, and never by less than 150 ms: something that moves 20 times a second comes in
    /// frames up to 110 ms apart.
    func waitForChange(in area: CGRect?, since: UInt64, quietMs: Int, timeoutMs: Int, cancelled: () -> Bool) -> Bool {
        let t0 = nowNs(), limit = Double(max(0, timeoutMs))
        let quiet = max(Double(quietMs), 150)
        cond.lock()
        waiters += 1
        q.async { self.applyPace() }
        defer { waiters -= 1; cond.unlock() }
        var at: UInt64 = 0, seen: UInt64 = 0        // the newest change that counts. Still since it was seen: frames can be late
        while true {
            cond.unlock()
            let end = cancelled() || !allowed
            cond.lock()
            if end || !wanted { return false }
            for h in history.reversed() {
                if h.at <= max(since, at) { break }
                if !h.first, area == nil || h.areas.contains(where: { $0.intersects(area!) }) { at = h.at; seen = h.seen; break }
            }
            let left = limit - msSince(t0)
            var nap = min(left, 50)
            if at != 0 {
                let rest = quickAt == 0 ? quiet : quiet - msSince(min(max(seen, quickAt), nowNs()))
                if rest <= 0 { return true }
                nap = min(nap, rest)
            }
            if left <= 0 { return false }
            cond.wait(until: Date().addingTimeInterval(max(nap, 1) / 1000))
        }
    }

    // MARK: - text

    /// The text in an area, in reading order. Only what changed since it was last read is read again, so the first
    /// call for a full screen takes half a second to a second and the next ones next to nothing. Never on the main thread.
    func words(in area: CGRect?) -> [Words] {
        let l = text(in: area)
        return Eyes.readingOrder(l.map(\.words.frame)).map { l[$0].words }
    }

    /// Best matches first: whole lines, then phrases inside a line (with the frame of just that phrase), then those
    /// that need a reading error to be forgiven. Numbers are never forgiven: "Item 12" does not find "Item 13".
    func find(_ text: String, in area: CGRect?) -> [Words] {
        let all = self.text(in: area)
        let l = Eyes.readingOrder(all.map(\.words.frame)).map { all[$0] }
        return Eyes.match(text, in: l.map(\.words.text)).map { m in
            let line = l[m.line]
            if m.whole { return line.words }
            return Words(text: String(line.words.text[m.range]), frame: Eyes.box(of: m.range, in: line), sure: line.words.sure)
        }
    }

    /// Text in a picture, on this Mac. Boxes are in pixels from the top left.
    static func read(_ image: CGImage) -> [(text: String, box: CGRect, sure: Float)] {
        let all = (recognize(image) ?? []).map { t, b, part in (text: t.string, box: place(b, part), sure: t.confidence) }
        return readingOrder(all.map(\.box)).map { all[$0] }
    }

    private static let languages: [String] = {
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate
        let can = (try? r.supportedRecognitionLanguages()) ?? ["en-US"]
        var out: [String] = []
        for l in Locale.preferredLanguages.prefix(3) {
            let hit = can.first { $0 == l } ?? can.first { $0.prefix(2) == l.prefix(2) }
            if let hit, !out.contains(hit) { out.append(hit) }
        }
        if !out.contains("en-US") { out.append("en-US") }
        return out
    }()

    /// Boxes as Vision gives them: parts of `part` (pixels of the picture, from the top left), origin at the bottom left.
    /// Nil when Vision failed, which is not the same as no text.
    private static func recognize(_ image: CGImage) -> [(VNRecognizedText, CGRect, part: CGRect)]? {
        let w = CGFloat(image.width), h = CGFloat(image.height), all = CGRect(x: 0, y: 0, width: w, height: h)
        func look(_ part: CGRect, _ level: VNRequestTextRecognitionLevel) -> [VNRecognizedTextObservation]? {
            guard let cut = part == all ? image : image.cropping(to: part) else { return nil }
            let r = VNRecognizeTextRequest()
            r.recognitionLevel = level
            r.usesLanguageCorrection = false        // twice as fast, and names, codes and buttons stay as they are written
            if level == .accurate { r.recognitionLanguages = languages }
            r.minimumTextHeight = 0                 // small print on a large screen too
            return autoreleasepool { (try? VNImageRequestHandler(cgImage: cut).perform([r])) != nil ? r.results ?? [] : nil }
        }
        var out: [(VNRecognizedText, CGRect, part: CGRect)] = [], taken: [CGRect] = []
        func known(_ b: CGRect) -> Bool {
            taken.contains { let i = $0.intersection(b); return !i.isNull && i.width * i.height > min($0.width * $0.height, b.width * b.height) / 2 }
        }
        func add(_ list: [VNRecognizedTextObservation], _ part: CGRect, from: CGFloat, to: CGFloat) {
            for o in list {
                guard let t = o.topCandidates(1).first else { continue }
                let b = place(o.boundingBox, part)
                if b.midY < from || b.midY >= to || known(b) { continue }
                taken.append(b); out.append((t, o.boundingBox, part))
            }
        }
        // In a picture wider than about 2000 pixels Vision overlooks lonely words, sometimes everything, and misspells
        // some. In parts below that it does not. Its quick reading finds all text but spells badly, so it only says
        // where text is: the parts are then cut where nothing is written.
        var seen: [CGRect] = [], cuts: [CGFloat] = [0]
        if w > 2000 {
            let over: CGFloat = 270, k = ((w - over) / 1600).rounded(.up), step = ((w - over) / k).rounded(.up)
            for i in 0..<Int(k) {
                let part = CGRect(x: CGFloat(i) * step, y: 0, width: step + over, height: h).intersection(all)
                guard let got = look(part, .fast) else { return nil }
                seen += got.map { place($0.boundingBox, part) }
            }
            while let from = cuts.last, w - from > 1900 {
                let free = stride(from: min(from + 1900, w - 600), to: from + 500, by: -8).first { x in !seen.contains { $0.minX - 10 < x && x < $0.maxX + 10 } }
                guard let free else { cuts = []; break }
                cuts.append(free.rounded())
            }
        }
        for (i, x) in cuts.enumerated() {
            let part = CGRect(x: x, y: 0, width: (i + 1 < cuts.count ? cuts[i + 1] : w) - x, height: h)
            guard let got = look(part, .accurate) else { return nil }
            add(got, part, from: -1, to: h + 1)
        }
        if cuts.isEmpty {
            // Text from edge to edge: bands of about 800 pixels that overlap. In one piece Vision would cut it up itself,
            // through the middle of lines.
            let n = Int((h / 850).rounded(.up))
            for i in 0..<n {
                let from = (h * CGFloat(i) / CGFloat(n)).rounded(), to = (h * CGFloat(i + 1) / CGFloat(n)).rounded()
                let part = CGRect(x: 0, y: from, width: w, height: to - from).insetBy(dx: 0, dy: -110).intersection(all)
                guard let got = look(part, .accurate) else { return nil }
                add(got, part, from: i == 0 ? -1 : from - 6, to: i == n - 1 ? h + 1 : to + 6)
            }
        }
        // Whatever is still missing is looked at once more by itself.
        for m in merge(seen.filter { !known($0) }, limit: 6, gap: 60) {
            let part = m.insetBy(dx: -max(120, (600 - m.width) / 2), dy: -max(60, (300 - m.height) / 2)).intersection(all).integral
            add(look(part, .accurate) ?? [], part, from: -1, to: h + 1)
        }
        return out
    }

    private static func place(_ b: CGRect, _ region: CGRect) -> CGRect {
        CGRect(x: region.minX + b.minX * region.width, y: region.minY + (1 - b.maxY) * region.height, width: b.width * region.width, height: b.height * region.height)
    }

    private static func box(of r: Range<String.Index>, in l: Line) -> CGRect {
        let f = l.words.frame
        // Vision knows where each word is. Within one word the place is worked out from the number of characters.
        let s = l.raw.string
        var a = r.lowerBound, b = r.upperBound
        while a > s.startIndex, !s[s.index(before: a)].isWhitespace { a = s.index(before: a) }
        while b < s.endIndex, !s[b].isWhitespace { b = s.index(after: b) }
        guard let o = try? l.raw.boundingBox(for: a..<b) else { return f }
        let w = place(o.boundingBox, l.region)
        let n = CGFloat(max(1, s.distance(from: a, to: b)))
        let from = CGFloat(s.distance(from: a, to: r.lowerBound)) / n, part = CGFloat(s.distance(from: r.lowerBound, to: r.upperBound)) / n
        return CGRect(x: w.minX + w.width * from, y: w.minY, width: w.width * part, height: w.height)
    }

    /// Lines in the area, read where needed. Not in order.
    private func text(in area: CGRect?) -> [Line] {
        reading.lock(); defer { reading.unlock() }
        guard allowed else { return [] }
        cond.lock()
        guard let f = newest else { cond.unlock(); return [] }
        let e = epoch, want = (area?.standardized ?? f.area).intersection(f.area)
        guard !want.isNull, want.width >= 1, want.height >= 1 else { cond.unlock(); return [] }
        // A changed area grows to the whole lines it touches: half a line cannot be read.
        func grow(_ r: CGRect) -> CGRect {
            var g = r
            for _ in 0..<2 { for l in lines where l.words.frame.insetBy(dx: -16, dy: 1).intersects(g) { g = g.union(l.words.frame) } }
            return g.intersection(f.area)
        }
        var todo: [CGRect] = []
        for r in Eyes.merge(stale.map { $0.intersection(want) }.filter { !$0.isNull && $0.width > 0 && $0.height > 0 }.map(grow), limit: 3, gap: 24) {
            // Two areas that touch the same line are read as one: each alone would cut it.
            var g = grow(r)
            while let i = todo.firstIndex(where: { let x = $0.intersection(g); return !x.isNull && x.width > 0 && x.height > 0 }) { g = grow(g.union(todo.remove(at: i))) }
            todo.append(g)
        }
        if todo.reduce(0, { $0 + $1.width * $1.height }) > want.width * want.height * 0.6 { todo = [grow(want)] }
        stale = todo.reduce(stale) { Eyes.subtract($1, from: $0) }
        cond.unlock()

        let own = f.own + shownOwn()
        /// Could not be read: that is not the same as empty, so it is read again next time.
        func unread(_ i: Int) -> [Line] {
            cond.lock(); if epoch == e { stale = Eyes.merge(stale + todo[i...]) }; cond.unlock()
            return []
        }
        for (n, core) in todo.enumerated() {
            // Read a little beyond it, but keep only what belongs to it: a line cut by the edge comes out as nonsense.
            // And never a wide low strip: Vision misses lines in those.
            let low = (core.width * f.scale > 2400 ? 560 : 240) / f.scale
            let region = core.insetBy(dx: -16, dy: -max(16, (low - core.height) / 2))
            guard still(e), let (img, shown) = Eyes.image(f.pixels, scale: f.scale, display: f.area, area: region, own: own, longSide: nil, double: f.scale < 1.5),
                  let found = Eyes.recognize(img) else { return unread(n) }
            let kx = shown.width / CGFloat(img.width), ky = shown.height / CGFloat(img.height)
            let got = found.map { t, b, part -> Line in
                let r = CGRect(x: shown.minX + part.minX * kx, y: shown.minY + part.minY * ky, width: part.width * kx, height: part.height * ky)
                return Line(words: Words(text: t.string, frame: Eyes.place(b, r), sure: t.confidence), raw: t, region: r)
            }
                .filter { core.contains(CGPoint(x: $0.words.frame.midX, y: $0.words.frame.midY)) }
            cond.lock()
            guard epoch == e else { cond.unlock(); return [] }
            lines.removeAll { l in
                let a = l.words.frame
                if core.contains(CGPoint(x: a.midX, y: a.midY)) { return true }
                return got.contains { let i = $0.words.frame.intersection(a); return !i.isNull && i.width * i.height > a.width * a.height / 2 }
            }
            lines += got
            cond.unlock()
        }
        guard still(e) else { return [] }
        cond.lock(); defer { cond.unlock() }
        guard epoch == e else { return [] }
        return lines.filter { l in
            let r = l.words.frame, i = r.intersection(want)
            if i.isNull { return false }
            // An area smaller than a line (one point on it, say) gets that line too.
            return want.contains(CGPoint(x: r.midX, y: r.midY)) || i.width * i.height > min(r.width * r.height, want.width * want.height) / 2
        }
    }

    // MARK: - geometry (pure)

    /// Joins areas that touch or lie closer than `gap`, then the pairs that waste the least, until `limit` are left.
    static func merge(_ list: [CGRect], limit: Int = 12, gap: CGFloat = 8) -> [CGRect] {
        var r: [CGRect] = []
        for new in list where !new.isNull && new.width > 0 && new.height > 0 {
            var a = new, i = 0
            if r.contains(where: { $0.contains(a) }) { continue }
            while i < r.count {
                let u = r[i].union(a)
                let sum = r[i].width * r[i].height + a.width * a.height
                // Near each other, and the joined area is not mostly something else.
                if r[i].insetBy(dx: -gap, dy: -gap).intersects(a), u.width * u.height <= sum * 1.5 || r[i].contains(a) || a.contains(r[i]) {
                    a = u; r.remove(at: i); i = 0
                } else { i += 1 }
            }
            r.append(a)
            while r.count > max(1, limit) {
                var best = (CGFloat.infinity, 0, 1)
                for i in 0..<r.count { for j in (i + 1)..<r.count {
                    let u = r[i].union(r[j]), waste = u.width * u.height - r[i].width * r[i].height - r[j].width * r[j].height
                    if waste < best.0 { best = (waste, i, j) }
                } }
                let u = r[best.1].union(r[best.2])
                r.remove(at: best.2); r.remove(at: best.1)
                r.append(u)
            }
        }
        return r
    }

    /// What is left of the areas without `cut`.
    static func subtract(_ cut: CGRect, from list: [CGRect]) -> [CGRect] {
        var out: [CGRect] = []
        for r in list {
            let i = r.intersection(cut)
            if i.isNull || i.width <= 0 || i.height <= 0 { out.append(r); continue }
            out.append(CGRect(x: r.minX, y: r.minY, width: r.width, height: i.minY - r.minY))
            out.append(CGRect(x: r.minX, y: i.maxY, width: r.width, height: r.maxY - i.maxY))
            out.append(CGRect(x: r.minX, y: i.minY, width: i.minX - r.minX, height: i.height))
            out.append(CGRect(x: i.maxX, y: i.minY, width: r.maxX - i.maxX, height: i.height))
        }
        return out.filter { $0.width >= 0.5 && $0.height >= 0.5 }
    }

    /// The order a person reads in, as positions in `boxes`: columns one after the other, rows of a table across.
    static func readingOrder(_ boxes: [CGRect]) -> [Int] {
        guard boxes.count > 1 else { return Array(boxes.indices) }
        let line = median(boxes.map(\.height))
        /// The widest empty strip between the boxes along one axis: its size, and where the second part begins.
        func gap(_ s: [Int], _ lo: (CGRect) -> CGFloat, _ hi: (CGRect) -> CGFloat) -> (size: CGFloat, at: Int, sorted: [Int]) {
            let o = s.sorted { lo(boxes[$0]) < lo(boxes[$1]) }
            var end = hi(boxes[o[0]]), best = (size: -CGFloat.infinity, at: 0)
            for i in 1..<o.count {
                let g = lo(boxes[o[i]]) - end
                if g > best.size { best = (g, i) }
                end = max(end, hi(boxes[o[i]]))
            }
            return (best.size, best.at, o)
        }
        /// Every box on one side sits in a row with one on the other: a table or a form, unless both sides are running text.
        func table(_ a: [Int], _ b: [Int]) -> Bool {
            let (few, many) = a.count < b.count ? (a, b) : (b, a)
            let paired = few.filter { i in many.contains { abs(boxes[$0].midY - boxes[i].midY) < line * 0.4 } }.count
            guard paired * 5 >= few.count * 4 else { return false }
            return min(median(a.map { boxes[$0].width }), median(b.map { boxes[$0].width })) < line * 9
        }
        func rows(_ s: [Int]) -> [Int] {
            var out: [Int] = [], row: [Int] = [], mid: CGFloat = 0
            for i in s.sorted(by: { boxes[$0].midY < boxes[$1].midY }) {
                if let f = row.first, abs(boxes[i].midY - mid) > min(boxes[i].height, boxes[f].height) * 0.6 {
                    out += row.sorted { boxes[$0].minX < boxes[$1].minX }; row = []
                }
                if row.isEmpty { mid = boxes[i].midY }
                row.append(i)
            }
            return out + row.sorted { boxes[$0].minX < boxes[$1].minX }
        }
        var out: [Int] = [], stack = [Array(boxes.indices)]
        while let s = stack.popLast() {
            if s.count < 2 { out += s; continue }
            let x = gap(s, { $0.minX }, { $0.maxX })
            if x.size > line * 1.2 {
                let a = Array(x.sorted[..<x.at]), b = Array(x.sorted[x.at...])
                if !table(a, b) { stack.append(b); stack.append(a); continue }
            }
            let y = gap(s, { $0.minY }, { $0.maxY })
            // Boxes that overlap in both directions, or plain rows: from the top down, each row from the left.
            if y.size < line * 0.8 { out += rows(s); continue }
            stack.append(Array(y.sorted[y.at...])); stack.append(Array(y.sorted[..<y.at]))
        }
        return out
    }
    private static func median(_ v: [CGFloat]) -> CGFloat { v.isEmpty ? 0 : v.sorted()[v.count / 2] }

    // MARK: - finding text (pure)

    struct Match { let line: Int; let range: Range<String.Index>; let whole: Bool; let cost: Double }

    /// Letters as they are compared: small, without accents, one kind of quote, dash and space. `at` leads back to the text.
    private struct Folded {
        var c: [UInt32] = [], at: [String.Index] = []
        let end: String.Index
        init(_ s: String) {
            end = s.endIndex
            c.reserveCapacity(s.utf8.count); at.reserveCapacity(s.utf8.count)
            for i in s.indices {
                let ch = s[i]
                if let a = ch.asciiValue {
                    let v = a == 9 || a == 10 || a == 13 ? 32 : UInt32(a)
                    if v == 32, c.last == 32 { continue }
                    c.append(v >= 65 && v <= 90 ? v + 32 : v); at.append(i); continue
                }
                var t = String(ch).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
                switch ch {
                case "‘", "’", "‚", "′", "`": t = "'"
                case "“", "”", "„", "«", "»": t = "\""
                case "–", "—", "−", "‐", "‑": t = "-"
                case "…": t = "..."
                case "ı": t = "i"
                default: if ch.isWhitespace { t = " " }
                }
                for u in t.unicodeScalars where !(u == " " && c.last == 32) { c.append(u.value); at.append(i) }
            }
            while c.last == 32 { c.removeLast(); at.removeLast() }
            while c.first == 32 { c.removeFirst(); at.removeFirst() }
        }
        func isWord(_ i: Int) -> Bool { i >= 0 && i < c.count && Folded.word(c[i]) }
        static func word(_ v: UInt32) -> Bool {
            if v < 128 { return (v >= 97 && v <= 122) || (v >= 48 && v <= 57) }
            return Unicode.Scalar(v)?.properties.isAlphabetic ?? false
        }
        /// Between two digits of one number.
        func inNumber(_ i: Int) -> Bool { i > 0 && i < c.count && Eyes.digit(c[i - 1]) && Eyes.digit(c[i]) }
        /// What it costs to leave a letter out. The mark in "1.50" belongs to the number: without it that is 150.
        func skip(_ i: Int) -> Double {
            if c[i] != 32, !isWord(i), i > 0, i + 1 < c.count, Eyes.digit(c[i - 1]), Eyes.digit(c[i + 1]) { return 100 }
            return c[i] == 32 ? 0.3 : Eyes.digit(c[i]) ? 100 : isWord(i) ? 1 : 0.4
        }
        /// Chinese, Japanese, Thai and the like are written without spaces: a word may begin anywhere.
        func edge(_ i: Int) -> Bool {
            guard isWord(i - 1), isWord(i) else { return true }
            return c[i] >= 0x2E80 || c[i - 1] >= 0x2E80 || (0x0E00...0x0EFF).contains(c[i])
        }
        func range(_ a: Int, _ b: Int, _ s: String) -> Range<String.Index> { at[a]..<s.index(after: at[b - 1]) }
    }

    /// Letters that readers of small print take for each other.
    private static let alike: [UInt32: Int] = {
        var m: [UInt32: Int] = [:]
        for (n, g) in ["1li|!", "0o", "5s", "8b", "2z", "9gq"].enumerated() { for u in g.unicodeScalars { m[u.value] = n } }
        return m
    }()
    private static func digit(_ v: UInt32) -> Bool { v >= 48 && v <= 57 }
    /// What it costs to take one letter for another.
    private static func swap(_ a: UInt32, _ b: UInt32) -> Double {
        if a == b { return 0 }
        if let x = alike[a], x == alike[b] { return 0.25 }
        if digit(a) || digit(b) { return 100 }
        return Folded.word(a) || Folded.word(b) ? 1 : 0.5
    }

    /// Where `query` is in the lines, best first. Costs below 1 are whole lines.
    static func match(_ query: String, in list: [String]) -> [Match] {
        let p = Folded(query)
        guard !p.c.isEmpty else { return [] }
        let letters = p.c.filter(Folded.word).count
        // How many errors are forgiven. In a word of four letters only look-alikes: "Save" is not "Same".
        let budget = letters < 3 ? 0 : letters <= 4 ? 0.5 : letters <= 8 ? 1 : letters <= 15 ? 2 : min(4, Double(letters) * 0.15)
        var out: [Match] = []
        for (n, s) in list.enumerated() {
            let t = Folded(s)
            guard !t.c.isEmpty else { continue }
            /// Nothing but signs and spaces around it: the whole line ("Save As" for "Save As…").
            func whole(_ a: Int, _ b: Int) -> Bool {
                letters == 0 ? a == 0 && b == t.c.count : !t.c[..<a].contains(where: Folded.word) && !t.c[b...].contains(where: Folded.word)
            }
            var exact = false, i = 0
            let m = p.c.count
            while i + m <= t.c.count {
                guard t.c[i] == p.c[0], t.c[i..<(i + m)].elementsEqual(p.c) else { i += 1; continue }
                let free = t.edge(i) && t.edge(i + m)
                // "OK" is not meant in "Book", and "Row 1" never in "Row 10".
                if free || (letters >= 4 && !t.inNumber(i) && !t.inNumber(i + m)) {
                    let w = whole(i, i + m)
                    out.append(Match(line: n, range: w ? s.startIndex..<s.endIndex : t.range(i, i + m, s), whole: w, cost: w ? 0 : free ? 1 : 1.5))
                    exact = true
                    i += m
                } else { i += 1 }
            }
            if exact || budget == 0 || Double(t.c.count) < Double(m) / 2 { continue }
            if let (a, b, cost) = nearly(p, t, budget) {
                let w = whole(a, b)
                out.append(Match(line: n, range: w ? s.startIndex..<s.endIndex : t.range(a, b, s), whole: w, cost: (w ? 0 : 1) + cost))
            }
        }
        // With a clean match at hand, the ones that need a wrong letter are more likely something else.
        let best = out.map { $0.cost - ($0.whole ? 0 : 1) }.min() ?? 0
        if best < 0.6 { out = out.filter { $0.cost - ($0.whole ? 0 : 1) < 1 } }
        return out.enumerated().sorted { ($0.element.cost, $0.offset) < ($1.element.cost, $1.offset) }.map(\.element)
    }

    /// The part of `t`, from the start of a word to the end of one, that is the least trouble to read as `p`.
    private static func nearly(_ q: Folded, _ t: Folded, _ budget: Double) -> (Int, Int, Double)? {
        let p = q.c, m = p.count, n = t.c.count, w = n + 1
        var d = [Double](repeating: 1000, count: (m + 1) * w), from = [Int](repeating: 0, count: (m + 1) * w)
        let extra = t.c.indices.map(t.skip)
        for j in 0...n where t.edge(j) { d[j] = 0; from[j] = j }
        for i in 1...m {
            let a = p[i - 1], without = q.skip(i - 1)
            var least = 1000.0
            for j in 0...n {
                let o = i * w + j
                var best = d[o - w] + without, f = from[o - w]
                func take(_ c: Double, _ k: Int) { if c < best { best = c; f = from[k] } }
                if j > 0 {
                    let b = t.c[j - 1]
                    take(d[o - w - 1] + swap(a, b), o - w - 1)
                    take(d[o - 1] + extra[j - 1], o - 1)
                    // rn for m, cl for d, vv for w; and two letters the wrong way round.
                    if i > 1, pair(p[i - 2], a, b) { take(d[o - 2 * w - 1] + 0.4, o - 2 * w - 1) }
                    if j > 1, pair(t.c[j - 2], b, a) { take(d[o - w - 2] + 0.4, o - w - 2) }
                    if i > 1, j > 1, a == t.c[j - 2], b == p[i - 2], !digit(a), !digit(b) { take(d[o - 2 * w - 2] + 1, o - 2 * w - 2) }
                }
                d[o] = best; from[o] = f
                if best < least { least = best }
            }
            if least > budget + 1 { return nil }
        }
        var hit: (Int, Int, Double)?
        for j in 1...n where t.edge(j) {
            let o = m * w + j
            if d[o] <= budget, d[o] < hit?.2 ?? 1000, from[o] < j { hit = (from[o], j, d[o]) }
        }
        guard var h = hit else { return nil }
        while h.0 < h.1, t.c[h.0] == 32 { h.0 += 1 }
        while h.1 > h.0, t.c[h.1 - 1] == 32 { h.1 -= 1 }
        return h.0 < h.1 ? h : nil
    }
    private static func pair(_ a: UInt32, _ b: UInt32, _ one: UInt32) -> Bool {
        (a == 114 && b == 110 && one == 109) || (a == 99 && b == 108 && one == 100) || (a == 118 && b == 118 && one == 119)
    }
}

private extension Screen {
    /// CGWindowListCreate, the quick way to ask for nothing but the numbers of the windows on the screen. It is a public
    /// function of CoreGraphics that Swift hides because of how it returns them, so it is looked up by name.
    private static let create: (@convention(c) (UInt32, UInt32) -> Unmanaged<CFArray>?)? = {
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreate") else { return nil }
        return unsafeBitCast(f, to: (@convention(c) (UInt32, UInt32) -> Unmanaged<CFArray>?).self)
    }()
    static func ids() -> [CGWindowID] {
        guard let create else {
            let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
            return all.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value }
        }
        guard let list = create(CGWindowListOption.optionOnScreenOnly.rawValue, kCGNullWindowID)?.takeRetainedValue() else { return [] }
        return (0..<CFArrayGetCount(list)).map { CGWindowID(truncatingIfNeeded: UInt(bitPattern: CFArrayGetValueAtIndex(list, $0))) }
    }

    /// Who owns these windows. Quicker than the full list when only a few are new.
    static func owners(of ids: [CGWindowID]) -> [(id: CGWindowID, pid: pid_t, name: String)] {
        var raw = ids.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        guard let arr = CFArrayCreate(nil, &raw, raw.count, nil),
              let list = CGWindowListCreateDescriptionFromArray(arr) as? [[String: Any]] else { return [] }
        return list.compactMap { w in
            guard let n = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let p = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value else { return nil }
            return (n, p, w[kCGWindowOwnerName as String] as? String ?? "")
        }
    }
}
