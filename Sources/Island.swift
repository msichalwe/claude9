import AppKit
import Carbon.HIToolbox
import QuartzCore

/// A question only the person at the Mac can answer.
struct IslandQuestion {
    let action: String, reason: String
    let shown: String?          // text to look at in full before deciding; never logged
    let seconds: Double         // no answer in this time means no
    let answer: (Bool) -> Void
    var forTask: (() -> Void)? = nil        // yes, and to the same kind of step until this task is done
    var mine: (() -> Void)? = nil           // the person does it with their own hand
    var kinds: Set<Risk.Kind> = []          // what it is about: sending, deleting …
    var from: String? = nil                 // another program asks, not Claude9's own Claude
}

/// Claude9's whole interface: a black shape that grows out of the Mac's notch and goes back into it.
/// At rest it is as tall as the menu bar and only a little wider than the notch: the pet sits in the left wing, the
/// icon of the app it is watching in the right one. ⌃Space, a question, a running command or the pointer make it grow.
///
/// What it shows is always worked out from a few facts (`wanted`), never set directly. So nothing can close a question
/// that is waiting, and no old state can stay behind. Everything here runs on the main thread, except what says so.
final class Island: NSObject, NSTextViewDelegate, NSWindowDelegate {
    private var awake = false                               // for tests: the pet stays awake although nobody is at the Mac
    static let shared = Island()
    enum Surface: String { case rest, glance, command, working, run, result, question, offer }
    enum NoticeKind { case answer, note, error, stopped }

    // MARK: facts

    private var question: IslandQuestion?, questionEnds = Date.distantPast
    private var commandOpen = false { didSet { if oldValue, !commandOpen { putBack() } } }      // the field is open. It stays so after every answer and while Claude works, until the person turns to something else
    private var armed = false                   // what the person writes belongs in it, also while Claude has the keyboard for a step (see KeyGate)
    private var pinned = !testMode && UserDefaults.standard.bool(forKey: "fieldPinned")     // it stays open even when the person goes on in another app
    private var talkShown = false, saidAt: UInt64 = 0       // Claude's newest words stand under the field, and when they came
    private var between: (until: Date, was: Int?)?          // Claude9 itself has said something there while Claude was at work
    private var anchor: Int?                    // where in the conversation they begin
    private var lastAnswer = ""                 // the last whole answer, for Copy
    private var theirTurn = false               // Claude has just handed over: the person needs the keyboard in the app
    private var word: (text: String, ends: Date)?       // a word in the line of the field for a moment ("Muted")
    private var pretends = false                // on a stage outside the screen: what the keyboard would do
    private var lending = false, lentAt: UInt64 = 0     // the keyboard is just being given to the app in front, and when it last was
    private var steppedAt: UInt64 = 0, broughtAt: UInt64 = 0, freshAt: UInt64 = 0
    private var given: NSEvent?                 // a key that was caught for the field
    private var wroteBefore = false             // the keyboard was in the field when the question came up
    private var hint: Local.Hint?               // what Return would do by itself with the words in the field
    private var awaiting = false                // a typed command is with Claude and its result has not come yet
    private var awaitingSince = Date.distantPast
    private var lastAct: UInt64 = 0             // when Claude last did something on this Mac (0: not lately)
    private var unfolded = Date.distantPast     // until then the line with Claude's step is open; then it folds into the notch
    private var runWidth: CGFloat = 0
    private var refusal = "", refusalEnds = Date.distantPast    // a press that did not count, and why
    private var notice: (text: String, foot: String, kind: NoticeKind, stays: Double)?
    private var noticeNo = 0, noticeShown = 0.0 // which one it is, and for how many seconds it has really been on show
    private var noticeSeen = false              // someone was at the Mac meanwhile
    private var noticeAt: UInt64 = 0            // when its card came up (0: it was opened, or already open, under the pointer)
    private var noticeInStop = false            // it was put up while Claude9 is stopped
    private var noticeFrom = (conn: 0, answers: true)    // the connection that wrote it (0: Claude9 itself), and whether that one can be answered
    private var replyTo = 0                     // what is written in the field answers this connection
    /// Any thread. When a program other than Claude9's own Claude last did something on this Mac.
    static var othersAt: UInt64 { get { lock.lock(); defer { lock.unlock() }; return _others } set { lock.lock(); _others = newValue; lock.unlock() } }
    private static var _others: UInt64 = 0
    private var missed: (text: String, kind: NoticeKind, from: (conn: Int, answers: Bool))?   // one that nobody can have seen: a dot in the notch remembers it
    private var glanceOpen = false
    private var bid: Offer?, bidShown = 0.0, bidAt: UInt64 = 0      // what Nine offers by himself just now, for how long it has been on show, and since when
    private var bidSeen = false, bidLooked = false                  // somebody was at the Mac meanwhile; it was only opened again by the pointer
    private var pointerIn = false, hoverMark = 0, overStop = false
    private var fullScreen = false
    private var moodFlash: (mood: PetLayer.Mood, ends: Date)?
    private var petOut = false                  // it is out on the screen as Claude's cursor
    private var started = false, shownOnce = false, waitingForScreen = false
    private var wasStopped = false, asleepNow = false, frozen = false

    // what the working card says
    private var caption = "" { didSet { talking = false; unfold() } }      // the newest step
    private var detail = ""                     // what Claude writes
    private var talking = false                 // that is newer than the step
    private var answer = ""                     // the last thing Claude wrote for this command
    private var unshown = false                 // it has not been on a card of its own yet
    private var inText = false                  // the conversation ends with Claude's words: the next piece goes on there
    private var closing = ""                    // the notes about it, shown when it ends
    private var acted = false, lastWorked = false       // whether this run really did something, and its last step worked
    private var stepApp: pid_t = 0              // the app Claude last did something in
    private var stepAt: NSRange?                // the last step in the conversation, while nothing has followed it
    private var history: [String] = [], historyAt = 0, draft = ""       // draft: what stood in the field before going back

    // MARK: windows and layers

    private static let canvas = CGSize(width: 660, height: 480)
    private var panel: IslandPanel!, sink: IslandPanel!
    private var view: IslandView!
    private let shape = CAShapeLayer(), mask = CAShapeLayer()
    private let cardsView = FlippedView(), topView = HostView(), shapeView = HostView()
    let pet = PetLayer()
    private let badge = CALayer()               // the right wing: the app it is watching
    private let sign = EarSign()                // or whether it listens, waits, works or is muted: the one sign for all of that
    private let dot = CALayer()                 // there is an answer that nobody can have seen
    private let transcript = NSTextStorage()
    private lazy var command: CommandCard = CommandCard(storage: self.transcript)
    private lazy var glance = GlanceCard()
    private lazy var offering = OfferCard()
    private lazy var working = WorkingCard()
    private lazy var run = RunCard()
    private lazy var result = ResultCard()
    private lazy var ask = QuestionCard()
    private var card: IslandCard?
    private var place = NotchPlace.nowhere
    private var current: (s: Surface, l: CGFloat, r: CGFloat, h: CGFloat)?
    private var wingL: CGFloat = 0, wingR: CGFloat = 0
    private var wingsFor: pid_t = 0, measured = 0, measuredAt: UInt64 = 0      // the app they were measured for, how often, and when last
    private var badgeKey = ""
    private var questionNo = 0, filled = (result: 0, question: 0)       // which one is asked, and which ones the cards hold
    private var timer: Timer?, lastTick = nowNs(), trusted = true
    private var updateDue = false
    private var aims: [CGPoint] = [], aimed: UInt64 = 0     // where Claude's pointer is about to click or has just clicked, and since when
    private var passing = false                 // that click is still to come: the whole window lets it through
    private var holdEnds: UInt64 = 0, holdNo = 0        // until then the island stays out of its way
    private var sentAt: UInt64 = 0              // when a command was last sent from here
    private var sendSince: UInt64 = 0, sendWas = ""     // since when the round button does what it does now, and what it did before
    private var lastHit = ""                    // (test runs)
    private var hasWords: Bool { !command.field.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var fading = CGRect.null, fadingEnds: UInt64 = 0    // where a card was until a moment ago
    private var lastLook: UInt64 = 0, nextFidget = Date.distantPast, scanned: UInt64 = 0
    /// The right-click menu (the same as the one in the menu bar).
    var menu: NSMenu?

    var windowNumber: Int { started ? panel.windowNumber : 0 }

    // MARK: where it is, for other threads

    private static let lock = NSLock()
    private static var _hit = CGRect.null       // the visible part, in screen coordinates with the origin at the top left
    private static var _number = 0
    private static var _lastRead: UInt64 = 0
    private static var _takesKeys = false, _keysSince: UInt64 = 0, _menus = 0, _draft = false
    private static var _typed: UInt64 = 0       // (outside the screen, where nobody's real keys arrive: when a test last wrote in the field)
    private static var _asks = false, _open = false     // a question is up; the field is open
    private static var _left: [(area: CGRect, at: UInt64)] = []     // where it was visible until a moment ago

    /// Any thread. The person has opened the field (or a question) with the keyboard: real key presses wait. Set before
    /// the keyboard really moves, so that not one letter of what Claude types ends up in it.
    static var takesKeys: Bool {
        get { if CardKeys.held { return true }; lock.lock(); defer { lock.unlock() }; return _takesKeys || _menus > 0 }
        set { lock.lock(); if newValue, !_takesKeys { _keysSince = nowNs() }; _takesKeys = newValue; lock.unlock() }
    }
    /// Any thread. The person opened the field or typed in it a moment ago, and may still be thinking how to go on: Claude
    /// leaves them the keyboard. (An empty field is not waited for so long: the first letter gets the keyboard back anyway.)
    /// What came before the Return that sent a command does not count: Claude may begin at once.
    static var writing: Bool {
        if CardKeys.held { return Activity.keyAge < 8 }
        lock.lock(); let on = _takesKeys, since = _keysSince, menu = _menus > 0, draft = _draft, typed = _typed; lock.unlock()
        if menu { return Activity.anyAge < 8 }
        let age = min(offStage ? msSince(typed) / 1000 : Activity.keyAge, msSince(since) / 1000)
        return on && age < (draft ? 8 : 2.5) && age < Activity.sinceHandOver
    }
    /// Any thread. A question is up, or the person is writing: nothing is ever clicked through that. An open field that
    /// nobody is writing in makes way for Claude's pointer like any other card.
    private static var isSolid: Bool { lock.lock(); let q = _asks, o = _open; lock.unlock(); return q || (o && writing) }
    /// Main thread. One of Claude9's own menus is open (+1) or closed again (-1): keys pressed now would work in it.
    static var menuOpen: Bool { lock.lock(); defer { lock.unlock() }; return _menus > 0 }
    static func menus(_ by: Int) { lock.lock(); _menus = max(0, _menus + by); lock.unlock() }
    /// Any thread. Where the island can be seen, with where it was until its shape has got to its new place.
    static var areas: [CGRect] {
        lock.lock(); defer { lock.unlock() }
        return [_hit] + _left.filter { msSince($0.at) < 600 }.map(\.area)
    }
    /// Any thread. The point is on the visible part of the island.
    static func contains(_ p: CGPoint) -> Bool { lock.lock(); defer { lock.unlock() }; return _hit.contains(p) }
    /// Any thread but the main one. A question to the person or the field they have open is at `p`: what Claude does there
    /// stays on it. macOS does not say so, as this window ignores the mouse while the pointer is elsewhere.
    static func blocks(_ p: CGPoint) -> Bool {
        uiEnabled && DispatchQueue.main.sync { shared.started && shared.solid && shared.hit.contains(p) }
    }

    /// Any thread. Claude9's own windows that are not in the way of a click at `p`: Claude's cursor always, and the
    /// island's window (which is much larger than what can be seen of it) unless the point is on an open question or the
    /// open command field. Every other card makes way (see letPass).
    static func through(_ p: CGPoint) -> Set<Int> {
        var s: Set<Int> = [Companion.shared.windowNumber, TargetRing.number]
        if !Widgets.covers(p) { s.formUnion(Widgets.windowNumbers) }
        if !Mirror.covers(p) { s.formUnion(Mirror.windowNumbers) }
        if !Ticker.covers(p) { s.formUnion(Ticker.windowNumbers) }
        let solid = isSolid
        lock.lock(); defer { lock.unlock() }
        if !solid || !_hit.contains(p) { s.insert(_number) }
        return s
    }

    /// Any thread but the main one. Right before the real pointer goes to `p` to click, drag or scroll there: a card that is
    /// in the way folds up at once, and the island stays out of the way until a moment after the click.
    static func letPass(_ p: CGPoint) {
        guard uiEnabled else { return }
        DispatchQueue.main.sync { shared.passThrough(at: CGPoint(x: p.x, y: shared.flip(p.y))) }
        Widgets.makeWay(at: p)
        Mirror.makeWay(at: p)
        Ticker.makeWay(at: p)
    }

    private var solid: Bool { question != nil || (commandOpen && Island.writing) }
    private var holding: Bool { nowNs() < holdEnds }
    private func passThrough(at p: CGPoint) {
        guard started, panel.frame.insetBy(dx: 0, dy: -1).contains(p) else { return }       // (with the topmost row of the screen)
        let q = CGPoint(x: p.x, y: flip(p.y)), on = hit.contains(q)
        if solid, on { endHold(); return }      // (nor does it, when an earlier point beside it was to be let through)
        if !holding { aims = [] }
        aims.append(q); aimed = nowNs(); passing = true; fadingEnds = 0
        // The pointer that comes now is Claude's. Nobody is hovering there any more.
        if on { glanceOpen = false; pointerIn = false; hoverMark += 1 }
        // Long enough to get there and click or drag. The click itself then sets the real end (see pointerMoved).
        hold(for: 1.5)
        update()
        panel.ignoresMouseEvents = true
    }
    private func hold(for secs: Double) {
        holdEnds = nowNs() + UInt64(secs * 1e9); holdNo += 1
        let n = holdNo
        DispatchQueue.main.asyncAfter(deadline: .now() + secs + 0.01) { if self.holdNo == n { self.endHold(); self.update() } }
    }
    private func endHold() { holdEnds = 0; holdNo += 1; aims = []; passing = false }

    private func flip(_ y: CGFloat) -> CGFloat { (NSScreen.screens.first?.frame.maxY ?? 0) - y }

    // MARK: start

    func start() {
        guard uiEnabled, !started else { return }
        guard let home = NotchPlace.home else {
            // No display right now (the lid is closed, say): as soon as there is one.
            if !waitingForScreen {
                waitingForScreen = true
                NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.start() }
            }
            return
        }
        started = true
        place = NotchPlace(home)
        panel = IslandPanel(size: Island.canvas); sink = IslandPanel(size: CGSize(width: 1, height: 1))
        sink.wantsKey = true; sink.alphaValue = 0
        panel.delegate = self
        panel.acceptsMouseMovedEvents = true
        panel.onEscape = { [weak self] in self?.escape() }
        let bounds = CGRect(origin: .zero, size: Island.canvas)
        view = IslandView(frame: bounds)
        for v in [shapeView, cardsView, topView] as [NSView] { v.frame = bounds; view.addSubview(v) }
        shape.fillColor = NSColor.black.cgColor
        shape.shadowColor = NSColor.black.cgColor; shape.shadowOpacity = 0; shape.shadowRadius = 16; shape.shadowOffset = CGSize(width: 0, height: 6)
        shape.frame = bounds; shapeView.layer?.addSublayer(shape)
        cardsView.wantsLayer = true
        mask.frame = bounds; cardsView.layer?.mask = mask
        badge.bounds = CGRect(x: 0, y: 0, width: 18, height: 18); badge.contentsGravity = .resizeAspect
        topView.layer?.addSublayer(badge)
        topView.layer?.addSublayer(sign)
        topView.layer?.addSublayer(pet)
        dot.bounds = CGRect(x: 0, y: 0, width: 9, height: 9); dot.cornerRadius = 4.5; dot.backgroundColor = .black; dot.opacity = 0
        let inner = CALayer(); inner.frame = dot.bounds.insetBy(dx: 1.5, dy: 1.5); inner.cornerRadius = 3; inner.backgroundColor = petAccent.cgColor
        dot.addSublayer(inner)
        topView.layer?.addSublayer(dot)
        for c in [glance, command, working, run, result, ask, offering] as [IslandCard] { c.isHidden = true; cardsView.addSubview(c) }
        command.field.page.delegate = self
        command.row.press = { [weak self] in self?.take($0) }
        command.field.page.pick = { [weak self] e in
            guard let self, self.command.offering, let i = self.command.row.idea(for: e), programBehind(e) == nil else { return false }
            self.take(i); return true
        }
        command.field.page.option = { [weak self] on in self?.command.row.numbers = on }
        Ideas.onLate = { [weak self] in self?.offer() }
        panel.contentView = view

        // Starts as the bare notch; the wings come out a moment later.
        let n = notchSpan
        shape.path = islandPath(from: n.l, to: n.r, height: place.height, flare: 5, round: 9); mask.path = shape.path
        shape.opacity = place.real ? 1 : 0
        pet.position = CGPoint(x: Island.canvas.width / 2, y: place.height / 2)
        pet.transform = CATransform3DMakeScale(place.real ? 0.05 : 0.001, place.real ? 0.05 : 0.001, 1)
        panel.setFrameOrigin(origin(place))
        panel.orderFrontRegardless()
        setNumber()
        trusted = axTrusted()

        follow()
        measureWings()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            self.shownOnce = true
            self.flash(.happy, 2.2)
            self.update()
            self.pet.hop(11)
        }
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.15
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func setNumber() { Island.lock.lock(); Island._number = panel.windowNumber; Island.lock.unlock() }

    private func origin(_ p: NotchPlace) -> CGPoint { CGPoint(x: p.mid - Island.canvas.width / 2, y: p.frame.maxY - Island.canvas.height) }
    private var notchSpan: (l: CGFloat, r: CGFloat) { (Island.canvas.width / 2 - place.width / 2, Island.canvas.width / 2 + place.width / 2) }
    /// The notch with its wings.
    private var wingSpan: (l: CGFloat, r: CGFloat) { let n = notchSpan; return hideWings ? n : (n.l - wingL, n.r + wingR) }
    /// The resting shape. Where the wings have no room, the dot for an answer hangs from the notch, or from the screen's edge.
    private var restShape: (l: CGFloat, r: CGFloat, h: CGFloat) {
        let (l, r) = wingSpan
        guard missed != nil, wingless else { return (l, r, place.height) }
        return place.real ? (l, r, place.height + 9) : (l - 13, r + 13, 13)
    }
    private var wingless: Bool { hideWings || max(wingL, wingR) < 24 }

    /// Follows the pointer, the app in front, the displays and full screen.
    private func follow() {
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .leftMouseUp, .rightMouseUp]
        NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] e in self?.pointerMoved(e) }
        // (Only clicks on other apps come this way.)
        // (A test run beside the screen has nothing to do with what the person really clicks.)
        if !offStage { NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in if !madeHere(e) { self?.wentElsewhere() } } }
        NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] e in self?.pointerMoved(e); return e }
        for (n, by) in [(NSMenu.didBeginTrackingNotification, 1), (NSMenu.didEndTrackingNotification, -1)] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: nil) { _ in Island.menus(by) }
        }
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            // The engine hears of it at the same time; what is shown is read a moment later.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self?.frontChanged() }
        }
        nc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                guard let self else { return }
                // The person's own swipe to another space. (Not the one to which macOS goes when Claude opens an app.)
                if !offStage, msSince(self.steppedAt) > 1500, msSince(self.broughtAt) > 3000 { self.wentElsewhere() }
                self.frontChanged()
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.move(to: NotchPlace.home); self?.measureWings() }
        }
        // Another window of Claude9 has the keyboard now, the workspace or the line on a card: what is written there stays there.
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: nil) { [weak self] n in
            guard let self, let w = n.object as? NSWindow, w !== self.panel, w !== self.sink, w.alphaValue > 0 else { return }
            self.keysIn(w)
        }
    }

    // MARK: what to show

    private var stopped: Bool { Safety.shared.stopped }
    /// Claude has answered while the field was closed: it opens with the answer, so that the conversation can go on right
    /// there. It does not take the keyboard, and goes by itself. (What another session has written keeps a card of its own.)
    private var offered: Bool { !commandOpen && notice?.kind == .answer && noticeFrom.conn == 0 }
    private var isWorking: Bool {
        if stopped { return false }
        return awaiting || Hold.on || AgentHub.shared.running || (lastAct != 0 && Double(nowNs() - lastAct) < 3.2e9)
    }

    private var wanted: Surface {
        if question != nil { return .question }
        if commandOpen { return .command }
        if offered { return .command }
        if notice != nil { return .result }
        // While Claude works the notch is as small as at rest, only the pet is busy. The line with its newest step is there
        // for a moment, and a card under the pointer. Over a film or a game no line appears for what another program does.
        if isWorking {
            if glanceOpen { return .working }
            // On Stop, or on its way there: the line does not go now. It does under a pointer that was only left there.
            if Hold.on || pointerIn && current?.s == .run && (onStop || Activity.pointerAge < 1) { return .run }
            return Date() < unfolded && (awaiting || AgentHub.shared.running || !fullScreen) ? .run : .rest
        }
        if bid != nil { return .offer }
        if glanceOpen { return .glance }
        return .rest
    }

    /// Asks for an update soon. Text that streams in quickly is shown at most 25 times a second.
    private func updateSoon() {
        if updateDue { return }
        updateDue = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { self.updateDue = false; self.update() }
    }

    /// Something has changed: the line with it is open for about 2.5 seconds, then it folds back by itself (see tick).
    private func unfold() { unfolded = Date().addingTimeInterval(2.4) }

    /// Something that other parts of Claude9 know has changed (the stop, a running task). Main thread.
    func factsChanged() {
        guard started else { return }
        if stopped != wasStopped {
            wasStopped = stopped
            if stopped {
                awaiting = false; lastAct = 0
                // How to go on is what matters now. What was being written is kept.
                if commandOpen { closeCommand() }
                show(notice: Island.stoppedText, foot: "", .stopped, stays: 25)
                pet.tilt(0.14, 0.5)
            } else {
                if notice?.kind == .stopped || noticeInStop { notice = nil }
                flash(.happy, 1.6)
            }
            // The item in the menu bar has another title now and moves the ones beside it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.measureWings() }
        }
        update()
    }

    private static let stoppedText = "Stopped until you resume"

    private func width(_ s: Surface) -> CGFloat {
        switch s {
        case .rest, .run: return 0
        case .glance: return glance.needed
        case .offer: return offering.needed
        // (Always the same, so that nothing moves when work begins or ends.)
        case .command: return command.field.long && !command.answers ? 600 : 500
        case .working: return 400
        case .result: return stopped ? 380 : 440
        case .question: return 460
        }
    }
    /// How far down an open card has to keep clear of the notch. Without one there is only room for the small buttons.
    private var strip: CGFloat { place.real ? place.height : 14 }

    private func cardFor(_ s: Surface) -> IslandCard? {
        switch s {
        case .rest: return nil
        case .glance: return glance
        case .command: return command
        case .working: return working
        case .run: return run
        case .result: return result
        case .question: return ask
        case .offer: return offering
        }
    }

    private func update() {
        guard started, shownOnce else { return }
        var s = wanted
        let mid = Island.canvas.width / 2
        fill(s)
        var l: CGFloat, r: CGFloat, h: CGFloat
        var next = cardFor(s)
        if s == .run {
            // As wide as at rest, so it covers no menu and no icon. Without a notch, or without menus, there is room for the whole line.
            let n = wingSpan
            run.strip = bare ? 8 : place.height; run.lead = wingless ? 36 : 14
            runWidth = place.real && !hideWings ? 0 : min(max(runWidth, run.needed), 330)
            l = min(n.l, mid - runWidth / 2); r = max(n.r, mid + runWidth / 2)
            h = run.fit(r - l)
            run.frame = CGRect(x: l, y: 0, width: r - l, height: h)
        } else if let next {
            runWidth = 0
            let w = width(s)
            next.strip = strip
            next.pointed = pointerIn                // (some have a line more under the pointer)
            h = min(next.fit(w), Island.canvas.height - 30)
            l = mid - w / 2; r = mid + w / 2
            next.frame = CGRect(x: l, y: 0, width: w, height: h)
        } else {
            runWidth = 0
            (l, r, h) = restShape
        }
        // Claude is clicking there, or has just clicked: out of the way, and not back for the same step.
        if holding, !solid, next != nil, aims.contains(where: onScreen(CGRect(x: l, y: 0, width: r - l, height: h)).contains) {
            s = .rest; next = nil; unfolded = .distantPast
            (l, r, h) = restShape
        }
        for c in [glance, command, working, result, ask, offering] as [IslandCard] { c.pointed = c === next && pointerIn }
        working.caption.on = s == .working; run.caption.on = s == .run
        if s != .command { command.doing.on = false }
        if !isWorking { stepApp = 0 }
        let changed = current?.s != s || current?.l != l || current?.r != r || current?.h != h
        if current?.s != s {
            IslandButton.arm(after: s == .question ? 0.6 : 0.3)
            swapCard(to: next)
        }
        if changed {
            let opening = (r - l) * h > (current.map { ($0.r - $0.l) * $0.h } ?? 0), was = hit
            current = (s, l, r, h)
            morph(l, r, h, s, opening)
            setHit(unseen(s) ? .null : CGRect(x: l, y: 0, width: r - l, height: h))
            // The second click of a double click on a button that has just gone must not land in the app below.
            if !holding, !was.isNull, !hit.contains(was), Activity.pressAge < 0.6 {
                fading = was; fadingEnds = nowNs() + 400_000_000
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) { self.takeMouse(at: NSEvent.mouseLocation) }
            }
        } else { tellOpen() }
        placePet(s, l, r, h)
        placeBadge(s)
        placeDot(s)
        pet.set(mood)
        takeMouse(at: NSEvent.mouseLocation)
        tellGate()
    }

    private var hideWings: Bool { fullScreen || !place.bar }
    /// Neither a notch nor room in the menu bar: at rest there is nothing to see of it.
    private var bare: Bool { !place.real && wingless }
    private func unseen(_ s: Surface) -> Bool { s == .rest && bare && missed == nil && !waits }

    /// From the window's coordinates to the screen's, with the origin at the top left.
    private func onScreen(_ r: CGRect) -> CGRect {
        let o = panel.frame.origin
        return CGRect(x: o.x + r.minX, y: flip(o.y + Island.canvas.height - r.minY), width: r.width, height: r.height)
    }
    /// Records the visible part: from here on the island takes clicks there, and only there.
    private func setHit(_ r: CGRect) {
        let hit = r.isNull ? r : onScreen(r)
        tellOpen()
        Island.lock.lock()
        if !Island._hit.isNull, Island._hit != hit { Island._left = Island._left.filter { msSince($0.at) < 600 } + [(Island._hit, nowNs())] }
        Island._hit = hit
        Island.lock.unlock()
    }
    /// What other threads have to know about the field and a question.
    private func tellOpen() {
        let draft = !command.field.string.isEmpty
        Island.lock.lock(); Island._asks = question != nil; Island._open = commandOpen; Island._draft = draft; Island.lock.unlock()
    }
    /// What the person's next key means.
    func tellGate() {
        guard started else { return }
        // (While a password is being typed somewhere, nobody can follow the keys. The field waits and does not say it is ready.)
        let mine = commandOpen && armed && !byVoice && question == nil && (hasKeyboard || !SecretField.any)
        // Esc is for Claude only where Claude is at work in front of the person, or while the field is open. (Words that are
        // on show although nobody meant them go with Esc, too.)
        // (While Claude is held, the person uses their apps themselves: an Esc there belongs to those.)
        let seen = !stopped && question == nil && (byVoice && base != nil || isWorking && (mine || !Hold.on && stepApp != 0 && stepApp == Engine.shared.frontPid))
        KeyGate.set(KeyGate.State(working: seen, armed: mine, hasKeys: hasKeyboard || ask.chosen != nil, draft: !command.field.string.isEmpty, held: Hold.on && !stopped))
        command.lent = mine && !hasKeyboard
        // Where their keys cannot be followed, nothing may look as if it were ready for them.
        if command.lent, !KeyGate.works { command.lent = false; armed = false; if !pinned { DispatchQueue.main.async { self.closeCommand() } } }
    }
    private var hit: CGRect { Island.lock.lock(); defer { Island.lock.unlock() }; return Island._hit }

    /// The island takes the pointer only where it can be seen. Not switched in the middle of a click or a drag.
    private func takeMouse(at p: CGPoint) {
        guard started else { return }
        if holding, passing { if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }; return }
        // (Except for a file that is dragged onto the open field.)
        guard NSEvent.pressedMouseButtons == 0 || commandOpen else { return }
        let q = CGPoint(x: p.x, y: flip(p.y)), inside = hit.contains(q) || (nowNs() < fadingEnds && fading.contains(q))
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
    }
    /// The event is on the part of the island that can be seen.
    func shows(_ e: NSEvent) -> Bool {
        let o = panel.frame.origin, p = e.locationInWindow
        return hit.contains(CGPoint(x: o.x + p.x, y: flip(o.y + p.y)))
    }

    // MARK: motion

    private func morph(_ l: CGFloat, _ r: CGFloat, _ h: CGFloat, _ s: Surface, _ opening: Bool) {
        let small = s == .rest || s == .run
        let path = islandPath(from: l, to: r, height: h, flare: small ? 5 : 12, round: s == .rest ? 10 : s == .run ? 13 : 24)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for layer in [shape, mask] {
            if !PetLayer.still {
                let a = CASpringAnimation(perceptualDuration: opening ? 0.42 : holding ? 0.2 : 0.36, bounce: opening ? 0.20 : 0)
                a.keyPath = "path"
                a.fromValue = layer.presentation()?.path ?? layer.path; a.toValue = path
                a.duration = a.settlingDuration
                a.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
                layer.add(a, forKey: "path")
            }
            layer.path = path
        }
        let dark: Float = s == .rest ? 0 : s == .run ? 0.3 : 0.45
        if shape.shadowOpacity != dark {
            let a = CABasicAnimation(keyPath: "shadowOpacity")
            a.fromValue = shape.presentation()?.shadowOpacity ?? shape.shadowOpacity; a.toValue = dark; a.duration = 0.25
            shape.add(a, forKey: "shadow"); shape.shadowOpacity = dark
        }
        let there: Float = unseen(s) ? 0 : 1
        if shape.opacity != there {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = shape.presentation()?.opacity ?? shape.opacity; a.toValue = there; a.duration = there == 0 ? 0.3 : 0.06
            shape.add(a, forKey: "there"); shape.opacity = there
        }
        CATransaction.commit()
    }

    private func swapCard(to next: IslandCard?) {
        let old = card
        card = next
        if let old, old !== next {
            old.live = false
            NSAnimationContext.runAnimationGroup({ c in c.duration = PetLayer.still ? 0 : 0.11; old.animator().alphaValue = 0 },
                                                 completionHandler: {
                // Under a question an open command field stays in the window, unseen, so that it keeps the keyboard.
                if self.card !== old, !(old === self.command && self.commandOpen) { old.isHidden = true }
            })
        }
        guard let next else { return }
        next.live = true
        next.isHidden = false
        next.alphaValue = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + (old == nil ? 0.06 : 0.03)) {
            guard self.card === next else { return }
            NSAnimationContext.runAnimationGroup { c in
                c.duration = PetLayer.still ? 0 : 0.24
                c.timingFunction = CAMediaTimingFunction(name: .easeOut)
                next.animator().alphaValue = 1
            }
            guard !PetLayer.still, let layer = next.layer else { return }
            let up = CASpringAnimation(perceptualDuration: 0.38, bounce: 0.18)
            up.keyPath = "transform.translation.y"; up.fromValue = -10; up.toValue = 0; up.duration = up.settlingDuration
            layer.add(up, forKey: "rise")
        }
    }

    private var petSpot: (c: CGPoint, side: CGFloat, on: Bool) = (.zero, 0, false)

    private func placePet(_ s: Surface, _ l: CGFloat, _ r: CGFloat, _ h: CGFloat) {
        var c: CGPoint, side: CGFloat, on = true
        switch s {
        case .rest, .run:
            let n = notchSpan
            side = min(30, place.height - 2)
            if wingL >= 24 { c = CGPoint(x: n.l - wingL / 2 - 0.5, y: place.height / 2 + 0.5); side = min(side, wingL) }
            else if wingR >= 24 { c = CGPoint(x: n.r + wingR / 2 + 0.5, y: place.height / 2 + 0.5); side = min(side, wingR) }
            else { c = CGPoint(x: Island.canvas.width / 2, y: place.height / 2); on = false }
            if hideWings { on = false }
            if s == .run, !on { c = CGPoint(x: l + 20, y: run.strip + 12); side = 25; on = true }     // in the line itself
        // In every open card at the same place, so that it does not jump from one to the next.
        case .glance, .command, .working, .result, .question, .offer: c = CGPoint(x: l + 37, y: strip + Row.mid); side = Row.pet
        }
        let was = petSpot
        guard was.c != c || was.side != side || was.on != on else { return }
        petSpot = (c, side, on)
        pet.setSide(side, backing: place.scale)
        let k = on ? side / 100 : place.real ? 0.03 : 0.001, to = CATransform3DMakeScale(k, k, 1)      // behind the notch, or nothing at all
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if !PetLayer.still {
            for (key, from, value) in [("position", (pet.presentation()?.position ?? pet.position) as Any, c as Any),
                                       ("transform", NSValue(caTransform3D: pet.presentation()?.transform ?? pet.transform) as Any, NSValue(caTransform3D: to) as Any)] {
                let a = CASpringAnimation(perceptualDuration: 0.46, bounce: side > was.side ? 0.30 : 0.12)
                a.keyPath = key; a.fromValue = from; a.toValue = value; a.duration = a.settlingDuration
                a.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
                pet.add(a, forKey: "place-" + key)
            }
        }
        pet.position = c; pet.transform = to
        CATransaction.commit()
    }

    /// Where the pet is on the screen (AppKit's coordinates), for its way out and back.
    var petOnScreen: CGPoint {
        guard started else { return .zero }
        let o = panel.frame.origin
        return CGPoint(x: o.x + petSpot.c.x, y: o.y + Island.canvas.height - petSpot.c.y)
    }

    /// The pet has swum out as Claude's cursor, or is back. Its place in the notch stays faintly visible.
    func pet(isOut out: Bool, from dx: CGFloat = 0) {
        guard started, out != petOut else { return }
        petOut = out
        CATransaction.begin(); CATransaction.setAnimationDuration(out ? 0.12 : 0.05)
        pet.opacity = out ? 0.16 : 1
        CATransaction.commit()
        if !out { pet.arrive(from: dx) }
    }

    // MARK: the right wing

    private func placeBadge(_ s: Surface) {
        // The sign for listening, waiting, working or muted, as long as one of these is so; otherwise what the pet is watching.
        // Beside a notch there is room for the sign above an open card, too. Elsewhere it is smaller, in the strip above the line.
        // The icon of the app keeps its place there as well: that is how an open card says what Claude looks at.
        let small = s == .rest || s == .run, room = !hideWings && wingR >= 24 && wingL >= 24, there = !small || room, tiny = !small && !place.real
        // (A step that is the person's shows at rest only: an open card says it in words.)
        let ear = stopped ? EarSign.Show.off : Senses.sign, says = ear == .off && s == .rest && !stopped && Unfinished.shared.waits ? .waiting : ear, signed = says != .off && there, show = there && !signed && s != .question
        let at = tiny ? CGPoint(x: Island.canvas.width / 2, y: 9) : CGPoint(x: notchSpan.r + (room ? wingR : 34) / 2 + 0.5, y: place.height / 2 + 0.5)
        let size = CATransform3DMakeScale(tiny ? 0.72 : 1, tiny ? 0.72 : 1, 1)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        badge.position = at; sign.position = at; badge.transform = size; sign.transform = size
        badge.contentsScale = place.scale
        CATransaction.commit()
        sign.show(signed ? says : .off)
        if (badge.opacity > 0) != show {
            CATransaction.begin(); CATransaction.setAnimationDuration(show ? 0.3 : 0.1); badge.opacity = show ? 1 : 0; CATransaction.commit()
        }
        guard show else { return }
        let front = Engine.shared.frontPid, key = stopped ? "stop" : blind ? "blind" : "app \(front)"
        guard key != badgeKey else { return }
        badgeKey = key
        let img: NSImage?
        if stopped { img = Island.symbol("hand.raised.fill", .systemRed) }
        else if blind { img = Island.symbol("eye.slash.fill", NSColor.white.withAlphaComponent(0.6)) }
        else { img = NSRunningApplication(processIdentifier: front)?.icon }
        var box = CGRect(x: 0, y: 0, width: 18 * place.scale, height: 18 * place.scale)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        badge.contents = img?.cgImage(forProposedRect: &box, context: nil, hints: nil)
        CATransaction.commit()
        if !PetLayer.still {
            let a = CASpringAnimation(perceptualDuration: 0.36, bounce: 0.4)
            a.keyPath = "transform.scale"; a.fromValue = tiny ? 0.3 : 0.4; a.toValue = tiny ? 0.72 : 1; a.duration = a.settlingDuration
            badge.add(a, forKey: "pop")
        }
    }

    /// The dot for an answer nobody can have seen: at the corner of the icon or of the pet, or just below the notch.
    private func placeDot(_ s: Surface) {
        let show = s == .rest && (missed != nil || waits), n = notchSpan, y = place.height / 2
        if (dot.opacity > 0) != show {
            CATransaction.begin(); CATransaction.setAnimationDuration(show ? 0.3 : 0.1); dot.opacity = show ? 1 : 0; CATransaction.commit()
        }
        guard show else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        dot.position = wingless ? CGPoint(x: Island.canvas.width / 2, y: place.real ? place.height + 3.5 : 6.5)
            : min(wingL, wingR) >= 24 ? CGPoint(x: n.r + wingR / 2 + 9, y: y - 8) : CGPoint(x: petSpot.c.x + 12, y: y - 10)
        CATransaction.commit()
    }

    private static func symbol(_ name: String, _ color: NSColor) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .semibold).applying(.init(paletteColors: [color])))
    }

    /// How much room there is beside the notch: between the front app's menus and the status items. Asking the app
    /// for its menus can take a while, so it is done off the main thread. `tries`: how often it has not answered in a row.
    private func measureWings(_ tries: Int = 0) {
        guard started else { return }
        // A display looks different in full screen, or once its menu bar hides itself, and nothing says so.
        if !solid, let s = NSScreen.screens.first(where: { $0.frame == place.frame }), NotchPlace(s) != place { move(to: s); return }
        let p = place, front = Engine.shared.frontPid != 0 ? Engine.shared.frontPid : NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        measured += 1; measuredAt = nowNs()
        let n = measured, main = NSScreen.screens.first?.frame.maxY ?? p.frame.maxY
        DispatchQueue.global(qos: .utility).async {
            let left = p.mid - p.width / 2, right = p.mid + p.width / 2, top = main - p.frame.maxY
            var from = p.frame.minX, to = p.frame.maxX, sure = true         // what is free around the middle
            // An app with many menus goes on with them on the right of the notch, and some menu bars run from right to left.
            func taken(_ a: CGFloat, _ b: CGFloat) { if a < p.mid { from = max(from, b) }; if b > p.mid { to = min(to, a) } }
            for w in Screen.windows() where w.layer == 25 && abs(w.frame.minY - top) < 6 && w.frame.height < 60 && w.frame.width < 400
                && w.frame.midX > p.frame.minX && w.frame.midX < p.frame.maxX { taken(w.frame.minX, w.frame.maxX) }
            if front != 0, front != getpid(), axTrusted() {
                switch axLookup(appElement(front), "AXMenuBar") {
                case .element(let bar):
                    // With several displays the menus are reported for one of them. They stand in the same order on each.
                    let kids = axAttr(bar, "AXChildren") as? [AXUIElement] ?? [], shift = p.frame.minX - (axFrame(bar)?.minX ?? p.frame.minX)
                    for k in kids { if let f = axFrame(k) { taken(f.minX + shift, f.maxX + shift) } }
                    sure = kids.count > 1           // only the Apple menu: the app is still starting
                case .unknown: sure = false
                case .none: break
                }
            }
            // The flared corner takes 5 points, and one is left free.
            let l = left - from - 6, r = to - right - 6
            var wings: (CGFloat, CGFloat) = (l >= 24 ? min(l, 36) : 0, r >= 24 ? min(r, 34) : 0)
            if !p.real, l < 36 || r < 34 { wings = (0, 0) }                 // there both wings are one piece: all of it or nothing
            DispatchQueue.main.async {
                guard n == self.measured, p == self.place else { return }   // a newer one is on its way
                if sure { self.wingsFor = front; self.set(wings: wings); return }
                // No answer does not mean no menus. The wings stay in until there is one.
                if self.wingsFor != front { self.set(wings: (0, 0)) }
                guard tries < 3 else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + [0.5, 1, 2][tries]) { if n == self.measured { self.measureWings(tries + 1) } }
            }
        }
    }
    private func set(wings: (CGFloat, CGFloat)) {
        guard wings.0 != wingL || wings.1 != wingR else { return }
        (wingL, wingR) = wings
        badgeKey = ""
        update()
    }

    // MARK: awareness

    private var blind: Bool {
        if !Engine.shared.alwaysWatch || !trusted || ScreenLock.blocked { return true }
        if case .blocked = cachedPolicy(Engine.shared.frontPid) { return true }
        return false
    }

    private var mood: PetLayer.Mood {
        if stopped { return .stopped }
        if question != nil { return .asking }
        if let f = moodFlash { if f.ends > Date() { return f.mood }; moodFlash = nil }
        if Hold.on { return .calm }
        if isWorking { return .busy }
        if commandOpen { return .calm }
        if let n = notice { return n.kind == .error ? .sorry : n.kind == .answer && acted && lastWorked ? .happy : .calm }
        if blind { return .blind }
        if asleepNow { return .asleep }
        return Activity.keyAge < 1.2 && Activity.keyAge < Activity.pointerAge ? .typing : .calm
    }

    private func flash(_ m: PetLayer.Mood, _ secs: Double) {
        moodFlash = (m, Date().addingTimeInterval(secs))
        DispatchQueue.main.asyncAfter(deadline: .now() + secs + 0.05) { if self.started { self.update() } }
    }

    private func frontChanged() {
        fullScreen = NSApp.currentSystemPresentationOptions.contains(.fullScreen)
        measureWings()
        update()
        offer()
        if commandOpen { Local.shared.opened(); if hasWords { guess(); update() } }
        // It looks over at the new app's window.
        if mood == .calm { pet.look(CGPoint(x: CGFloat.random(in: -0.4...0.4), y: 0.8), over: 0.2); lastLook = nowNs() + 700_000_000 }
    }

    private func tick() {
        let now = nowNs(), secs = min(1, Double(now - lastTick) / 1e9)
        lastTick = now
        let locked = ScreenLock.hushed
        if locked != frozen { frozen = locked; if locked { pet.freeze(); sign.freeze() } else { pet.thaw(); sign.thaw() } }
        if locked { pet.set(mood, animated: false); return }
        trusted = axTrusted()
        let idle = awake ? 0 : Activity.anyAge, sleepy = idle > 150
        if sleepy != asleepNow { asleepNow = sleepy; if !sleepy { pet.blink(twice: true) } }
        let full = NSApp.currentSystemPresentationOptions.contains(.fullScreen)
        if full != fullScreen { fullScreen = full }
        // Two minutes without a sign of life from the session that has the command: it is not shown as running any more.
        if awaiting, Date().timeIntervalSince(awaitingSince) > 120, !AgentHub.shared.running {
            awaiting = false
            add("No word from your Claude session for 2 minutes. It may still be working: look in its window.", .note, newline: true, progress: false)
        }
        // The voice has opened it, and there is nothing to show any more.
        if byVoice, commandOpen, !hasKeyboard, base == nil { closeCommand() }
        // Claude only borrows the keyboard. It comes back when the work is over, unless the person has begun to use the app
        // themselves: then nobody's keys end up here any more.
        if commandOpen, armed, !byVoice, !hasKeyboard, !isWorking, question == nil {
            if !offStage, Activity.takenAge * 1000 < msSince(lentAt) { wentElsewhere() } else { keysBack() }
        }
        if commandOpen, armed, !byVoice, !hasKeyboard, command.lent == SecretField.any { update() }
        // Words on the way have been read by now: the field makes itself small again for the work below.
        if commandOpen, talkShown, isWorking, !talking, between.map({ $0.until < Date() }) ?? (msSince(saidAt) > Island.reading(detail) * 1000) {
            talkShown = false
            if let b = between { anchor = b.was; between = nil }       // what Claude writes next begins where it would have
        }
        // Kept open with the pin while the person works elsewhere: an answer does not lie over their window for good.
        if commandOpen, talkShown, !isWorking, !hasKeyboard, !pointerIn, msSince(saidAt) > max(20, Island.reading(lastAnswer) * 1.5) * 1000 { talkShown = false }
        // Nobody is held any more: another program's step has gone, say.
        if Hold.on, !Hold.waits, !awaiting, !AgentHub.shared.running, !Local.shared.running, msSince(lastAct) > 60_000 { Hold.end() }
        // The time of a card runs only while it can really be seen.
        if let n = notice, current?.s == .result || (current?.s == .command && !commandOpen) {
            noticeShown += secs
            if idle < 45 { noticeSeen = true }
            if noticeShown >= n.stays {
                let p = NSEvent.mouseLocation
                // Being read: the person has moved the pointer on it or turned the wheel since it came up. A pointer that
                // only happens to lie there does not keep it.
                if hit.contains(CGPoint(x: p.x, y: flip(p.y))), Activity.pointerAge * 1000 < msSince(noticeAt) { noticeShown = n.stays - 3 }
                else {
                    if !noticeSeen, n.kind != .stopped { missed = (n.text, n.kind, noticeFrom) }
                    notice = nil
                }
            }
        }
        timeOffer(secs, idle)
        // A card can get smaller, or go, under a pointer that lies still. No event says then that it is not on it any more.
        let at = NSEvent.mouseLocation
        if pointerIn, !pointTest, !hit.contains(CGPoint(x: at.x, y: flip(at.y))) { pointerIn = false; hover(false) }
        update()
        // Back from the display where a command was typed or a question answered, once that is over.
        if NSScreen.screens.count > 1 { goHome() }
        // Menus and status items come and go without a notice.
        if current?.s == .rest, idle < 4, msSince(measuredAt) > 4000 { measureWings() }
        if !sleepy, !petOut, !hideWings, Date() > nextFidget {
            nextFidget = Date().addingTimeInterval(.random(in: 3.5...9))
            if mood == .calm || mood == .typing || mood == .busy { pet.fidget() }
        }
    }

    private func pointerMoved(_ e: NSEvent) {
        let p = NSEvent.mouseLocation, own = madeHere(e)
        if passing {
            // Claude has clicked: what can be seen of the island takes the mouse again, and in a moment a card may come back.
            // (An open field stays away a little longer: Claude's next click is often near the last one.)
            if own, e.type == .leftMouseUp || e.type == .rightMouseUp { passing = false; hold(for: commandOpen || notice != nil ? 2 : 0.8) }
            // Or it has only turned the wheel, and the person has the pointer again.
            else if !own, msSince(aimed) > 300 { passing = false }
        }
        takeMouse(at: p)
        // Claude's pointer opens nothing, neither on its way nor where it is left.
        let inside = pointTest || !own && hit.contains(CGPoint(x: p.x, y: flip(p.y))) && Hands.pointerTaken
        let off = overStop && !onStop       // from the line's Stop button on to the rest of the line
        overStop = inside && onStop
        if inside != pointerIn || (inside && off) { pointerIn = inside; hover(inside); card?.pointed = inside }
        let now = nowNs()
        guard now > lastLook, now - lastLook > 60_000_000 else { return }
        lastLook = now
        if asleepNow { asleepNow = false; update() }
        let o = petOnScreen
        let dx = p.x - o.x, dy = o.y - p.y
        pet.look(CGPoint(x: dx / (180 + abs(dx) * 0.6), y: dy / (150 + abs(dy) * 0.7)))
    }

    /// The pointer came onto the island or left it: it opens after a short rest there, and closes a little after.
    private func hover(_ on: Bool) {
        hoverMark += 1
        let m = hoverMark
        if on {
            switch wanted {
            case .rest: if fullScreen, !isWorking, missed == nil, !waits { return }
            case .run, .working: break
            case .offer:            // why he offers it, and the x: after a moment, so that a pointer passing by changes nothing
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { if self.hoverMark == m, self.pointerIn { self.update() } }
                return
            default: return
            }
            if !PetLayer.still { pet.hop(6) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                // Nor when the field, a question or an answer has opened meanwhile. (Over a point that Claude has just
                // clicked the card opens a moment later: see update.)
                guard self.hoverMark == m, self.pointerIn, !self.onStop, NSEvent.pressedMouseButtons == 0, [.rest, .run].contains(self.wanted) else { return }
                self.glanceOpen = true
                if let old = self.missed, !self.isWorking {
                    self.show(notice: old.text, foot: "", old.kind, stays: Island.reading(old.text))
                    self.noticeFrom = old.from
                    if self.offered { self.talkShown = true; self.saidAt = nowNs() }
                } else if !self.isWorking, self.trusted, !self.stopped, let o = Offers.shows {
                    // What he had offered while nobody looked is there again, and goes with the pointer.
                    self.glanceOpen = false; self.open(o, looked: true)
                }
                self.update()
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        } else if glanceOpen || bid != nil && bidLooked {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
                guard self.hoverMark == m, !self.pointerIn else { return }
                self.glanceOpen = false
                if self.bidLooked { self.endOffer(.alone) }
                self.update()
            }
        } else if bid != nil { updateSoon() }
    }

    // MARK: what Nine offers by himself

    /// One that was on the screen is still waiting: the dot. (Looked up at most once a second: this is asked at every change.)
    private var waits: Bool { stopped ? false : waiting }
    private var waiting = false

    /// It comes out of the notch, unless something else is there: then it stays the first suggestion under the field.
    func bring(_ o: Offer) {
        start()
        guard started, shownOnce, !stopped, !ScreenLock.hushed, bid?.id != o.id, wanted == .rest || wanted == .glance, !holding else { return }
        glanceOpen = false
        move(to: NotchPlace.underPointer)
        open(o, looked: false)
        update()
        pet.hop(12); flash(.happy, 1.2)
        announce(o.line + (o.line.hasSuffix("?") ? " " : ". ") + o.button)
    }
    private func open(_ o: Offer, looked: Bool) {
        if bid != nil { endOffer(.alone) }
        bid = o; bidShown = 0; bidSeen = false; bidLooked = looked; bidAt = nowNs()
        Offers.began(o.id, bare: !o.bare.isEmpty && o.line == o.bare); Senses.offered(for: o.secs, forGood: o.forGood)
        waiting = Offers.left != nil
    }
    /// The button. `takes`: that one is on show.
    func takeOffer() {
        guard bid != nil, !stopped else { return }
        flash(.happy, 1.4)
        endOffer(.yes)
        update(); goHome()
    }
    func closeOffer() { endOffer(.closed); update(); goHome() }
    /// Answered in words. False: it is not on the screen any more.
    func answer(_ id: String, _ yes: Bool) -> Bool {
        guard bid?.id == id else { return false }
        if yes { takeOffer() } else { closeOffer() }
        return true
    }
    /// When Claude last said something, or it was opened again. A yes after that is for Claude.
    private(set) var askedLast: UInt64 = 0
    private func endOffer(_ how: Offers.End) {
        guard let o = bid else { return }
        bid = nil; bidLooked = false
        Senses.withdrawn(left: how == .alone)
        Offers.ended(o.id, how, number: o.number)
    }
    /// It is no longer so.
    func withdraw(_ id: String) { if bid?.id == id { endOffer(.alone); update(); goHome() } }
    /// The list has changed. Main thread.
    func offersChanged() {
        guard started else { return }
        waiting = Offers.left != nil
        if commandOpen { offer() }
        updateSoon()
    }
    private func timeOffer(_ secs: Double, _ idle: Double) {
        guard let o = bid else { return }
        if idle < 10 || idle * 1000 < msSince(bidAt) { bidSeen = true }         // (a pause looks just like getting up: a touch since then does not)
        // Something else has opened: the offer is not held against it, and waits under the field.
        guard wanted == .offer, !stopped else { if !bidSeen, !bidLooked { Offers.unseen(o.id) }; endOffer(.alone); return }
        guard current?.s == .offer, !bidLooked else { return }
        bidShown += secs
        guard bidShown >= o.secs else { return }
        // Being read, or about to be pressed. (A pointer that only happens to lie there does not keep it.)
        if pointerIn, pointTest || Activity.pointerAge * 1000 < msSince(bidAt) { bidShown = o.secs - 3; return }
        if !bidSeen { Offers.unseen(o.id) }
        endOffer(.alone); goHome()
    }

    /// The pointer is on the Stop button of the line: that must not move away from under it.
    private var onStop: Bool {
        guard current?.s == .run else { return false }
        let p = NSEvent.mouseLocation, o = panel.frame.origin
        return run.stop.frame.insetBy(dx: -6, dy: -4).offsetBy(dx: run.frame.minX, dy: 0).contains(CGPoint(x: p.x - o.x, y: Island.canvas.height - (p.y - o.y)))
    }

    /// To the screen the person is on, when something opens there; home again afterwards.
    private func move(to s: NSScreen?) {
        guard let s else { return }
        let p = NotchPlace(s)
        guard p != place else { return }
        place = p
        setHit(.null)
        panel.setFrameOrigin(origin(p))
        wingL = 0; wingR = 0; wingsFor = 0
        measureWings()
        current = nil; petSpot = (.zero, 0, false); badgeKey = ""
        update()
    }
    /// Not while something is open, on show, just sent or running: it stays on the display where the person is looking.
    private func goHome() { if solid || commandOpen || notice != nil || glanceOpen || bid != nil || isWorking || msSince(sentAt) < 1000 { return }; move(to: NotchPlace.home) }

    // MARK: filling the cards

    private func fill(_ s: Surface) {
        switch s {
        case .rest: break
        case .glance:
            let app = appName(Engine.shared.frontPid), off = !Engine.shared.alwaysWatch, turn = stopped || !trusted ? nil : Unfinished.shared.yours
            glance.title.stringValue = stopped ? Island.stoppedText : !trusted ? "I can’t see yet" : turn != nil ? "Your turn" : off ? "Not watching" : blind ? "Eyes closed" : "Watching \(app)"
            // A second line only when there is something to know.
            glance.sub.stringValue = refusalText ?? (stopped ? "" : !trusted ? "Turn on Claude9 under Accessibility"
                : turn.map { "\($0.what.prefix(1).uppercased() + $0.what.dropFirst()). Then I carry on" } ?? Senses.inWords ?? (off ? "I look only when Claude asks me to" : blind ? "\(app) is private" : ""))
            glance.resume.isHidden = !stopped; glance.permit.isHidden = stopped || trusted
            glance.watch.isHidden = stopped || !trusted
            glance.watch.symbol = off ? "eye.slash" : "eye"; glance.watch.toolTip = off ? "Watch again" : "Pause watching"; glance.watch.setAccessibilityLabel(glance.watch.toolTip)
            // Stopping everything has its place here only while a program has been doing something on this Mac. (⌃⌥⌘. and the menus always do it.)
            glance.stop.isHidden = stopped || !trusted || Island.othersAt == 0 || msSince(Island.othersAt) > 180_000
            glance.mic.isHidden = stopped || !Senses.allowed
            let m = Senses.micLook
            glance.mic.symbol = m.symbol; glance.mic.lit = !m.dim; glance.mic.toolTip = m.title; glance.mic.setAccessibilityLabel(m.title)
        case .command:
            let keys = hasKeyboard, written = hasWords
            let held = Hold.on && !stopped, on = isWorking && !stopped && !held, ear = Senses.ear
            if let w = word, w.ends < Date() { word = nil }
            command.answers = offered
            command.working = on; command.held = held
            command.talking = Senses.isHeld || byVoice
            command.talk = talkShown && transcript.length > 0
            command.box.from = anchor
            command.doing.string = caption.isEmpty ? "Thinking…" : caption
            // One line says it all: a word for a moment, what Claude is doing, or what can be written here.
            let away = !keys && !command.talking && (!armed || SecretField.any)
            let ghost = word?.text ?? (on ? "" : held ? (Senses.listens && !keys ? "Paused. Say “go on”, or what should change" : "Paused. What should change?")
                : ear == .starting ? "One moment…" : command.talking && ear == .listening ? "I’m listening…"
                : away ? (Safety.shared.barKeyName.map { "\($0) or a click to go on" } ?? "Click to go on")
                : replyTo != 0 ? "Your answer to that session" : !trusted ? "I can’t see the screen yet" : command.talk ? "Reply" : ear == .listening ? "I’m listening…" : "What should Claude do?")
            // Behind the words, faintly: what Return would do with them by itself, or that they wait for more.
            let tail = !written || stopped ? "" : word.map { "  \($0.text)" } ?? (command.talking && Senses.keptBack ? "  “go on” sends it" : command.talking && Senses.openEnded ? " …"
                : hint.map { h in keys || armed ? (h.sure ? " — " : " — ⇥ ") + h.title : "" } ?? "")
            let page = command.field.page
            if page.ghost != ghost { page.ghost = ghost; page.needsDisplay = true }
            page.tail = tail
            page.setAccessibilityPlaceholderValue(on ? command.doing.string : ghost)
            // One round button, too. It sends what is written. With nothing written it stops Claude or lets it go on, and
            // otherwise it is the microphone.
            let m = Senses.micLook, open = Senses.allowed && !stopped
            let act: (name: String, symbol: String, tip: String, dim: Bool) = written ? ("Send", "arrow.up", "Send (⏎). ⇧⏎ begins a new line", false)
                : held ? ("Go on", "play.fill", "Go on (⏎). Esc stops", false) : on ? ("Stop", "stop.fill", "Stop. Esc only pauses", false)
                : !trusted ? ("Open Settings", "gearshape.fill", "Allow Claude9 to see the screen", false)
                : open ? (m.title, m.symbol, m.dim ? "Talk instead of typing" : m.title, m.dim) : ("Send", "arrow.up", "Send (⏎)", true)
            if command.send.title != act.name { sendWas = command.send.title; sendSince = nowNs() }
            command.send.title = act.name; command.send.symbol = act.symbol; command.send.toolTip = act.tip; command.send.dim = act.dim
            command.close.toolTip = keys && !on && !held ? "Close (esc)" : "Close"      // (while Claude works Esc pauses, and without the keyboard it is for the app in front)
            command.pin.symbol = pinned ? "pin.fill" : "pin"; command.pin.isHidden = offered
            command.copy.isHidden = !command.talk || lastAnswer.isEmpty || on
        case .offer:
            guard let o = bid else { break }
            offering.line.stringValue = o.line; offering.go.title = o.button; offering.told = o.told
            offering.why.stringValue = refusalText ?? o.why
        case .working:
            working.caption.string = caption.isEmpty ? "Thinking…" : caption
            working.words = detail
        case .run:
            run.words = talking && !Hold.on ? detail : ""
            if run.words.isEmpty { run.caption.string = Hold.on ? (Senses.listens ? "Paused: say “go on”" : "Paused") : caption.isEmpty ? "Thinking…" : caption }
            run.stop.symbol = Hold.on ? "play.fill" : "stop.fill"; run.stop.title = Hold.on ? "Go on" : "Stop"
        case .result:
            guard let n = notice else { break }
            let ink = n.kind == .error ? NSColor(srgbRed: 1, green: 0.62, blue: 0.56, alpha: 1) : NSColor.white.withAlphaComponent(0.95)
            // Each text begins at its start, however far the one before it was scrolled.
            if filled.result != noticeNo {
                filled.result = noticeNo
                result.box.text.textStorage?.setAttributedString(NSAttributedString(string: n.text, attributes: [.font: islandFont(13.5, n.kind == .stopped ? .semibold : .regular), .foregroundColor: ink]))
                result.box.toStart()
            }
            let other = noticeFrom.conn != 0
            result.note.stringValue = refusalText == nil ? "" : "Only your own click counts"
            result.origin.stringValue = other ? "Another session" : ""
            result.resume.isHidden = !stopped; result.more.isHidden = stopped || !other || !noticeFrom.answers; result.copy.isHidden = n.kind == .stopped
        case .question:
            guard let q = question else { break }
            if filled.question != questionNo {
                filled.question = questionNo
                // Always from left to right, as it will be typed, even when it begins with a Hebrew or Arabic letter.
                let para = NSMutableParagraphStyle(); para.baseWritingDirection = .leftToRight
                ask.action.text.textStorage?.setAttributedString(NSAttributedString(string: Island.asking(q.action), attributes: [.font: islandFont(14, .semibold), .foregroundColor: NSColor.white, .paragraphStyle: para]))
                ask.shown.text.textStorage?.setAttributedString(NSAttributedString(string: q.shown ?? "", attributes: [.font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular), .foregroundColor: NSColor.white.withAlphaComponent(0.92), .paragraphStyle: para]))
                ask.action.toStart(); ask.shown.toStart()
            }
            ask.note.stringValue = refusalText ?? ""
            ask.reason.stringValue = Island.why(q.reason, hidden: (q.shown ?? "").components(separatedBy: "‹U+").count - 1, in: q.action)
            // It counts as a no when nobody answers. That is said when it is about to happen.
            let secs = max(0, Int(questionEnds.timeIntervalSinceNow.rounded(.up)))
            ask.left.stringValue = secs <= 10 ? "No in \(secs) s" : ask.chosen != nil ? "← →  ⏎" : ""
        }
    }

    /// “click “Send” in Mail” → “Click “Send” in Mail?”
    static func asking(_ action: String) -> String { action.prefix(1).uppercased() + action.dropFirst() + "?" }
    /// Why the person is asked, unless the question says it already: that a button is called “Send” stands in it.
    static func why(_ reason: String, hidden: Int, in action: String) -> String {
        let doubt = ". I couldn’t tell for sure that it was you who said so", unsure = reason.hasSuffix(doubt)
        var l = (unsure ? String(reason.dropLast(doubt.count)) : reason).components(separatedBy: "; also: ")
        // (The word can stand in its help text, too, or on the button around it: then the question does not say it.)
        let called = "the control is called “"
        l.removeAll { $0.hasPrefix(called) && action.contains("“" + $0.dropFirst(called.count)) }
        // What concerns the whole step comes first, before a list that may be long.
        if hidden > 0 { l.insert("\(hidden) hidden character\(hidden == 1 ? "" : "s") in the text, written out here as ‹U+…›", at: 0) }
        if unsure { l.insert("I couldn’t tell for sure that it was you who said so", at: 0) }
        return l.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: ". ")
    }

    private var refusalText: String? { refusal.isEmpty || Date() > refusalEnds ? nil : refusal }

    /// Someone other than the person pressed a button that only the person may press. It does nothing, and says so.
    func refused(_ button: String, by who: String) {
        audit("ignored a press of “\(button)” that \(who) made, not the person at the Mac")
        refusal = "That was \(who), not you. Only your own click counts."; refusalEnds = Date().addingTimeInterval(6)
        updateSoon()
    }

    private static func ago(_ secs: Double) -> String { secs < 1.5 ? "just now" : secs < 90 ? "\(Int(secs)) s ago" : "\(Int(secs / 60)) min ago" }

    // MARK: the keyboard

    func toggleCommand() {
        if question != nil { answerWithKeys() } else if commandOpen, hasKeyboard { closeCommand() } else { openCommand() }
    }

    /// ⌃Space while a question waits: from here on the arrow keys choose and Return answers, beginning on "Don’t allow".
    /// Until then no key does anything to it, so nothing the person happens to be typing can answer.
    private func answerWithKeys() {
        guard question != nil, ask.chosen == nil else { return }
        IslandButton.arm(after: 0.35)
        ask.chosen = ask.deny
        Island.takesKeys = true
        panel.wantsKey = true
        if !panel.isKeyWindow, !offStage { panel.makeKeyAndOrderFront(nil) }
        panel.makeFirstResponder(ask)
        update()
    }

    func openCommand() {
        start()
        guard started, question == nil else { return }
        shownOnce = true
        endHold()
        // Nothing can be asked of Claude now, and how to go on is on that card.
        if stopped { if notice?.kind != .stopped { show(notice: Island.stoppedText, foot: "", .stopped, stays: 25) }; noticeShown = 0; pet.hop(8); update(); return }
        if !commandOpen {
            move(to: NotchPlace.underPointer)
            replyTo = 0
            // The last answer is still there for a while, and the conversation goes on under it. Later the field is empty.
            // (One that nobody has seen yet is not too old.)
            if let m = missed, m.kind == .answer, m.from.conn == 0 { saidAt = nowNs() }
            talkShown = transcript.length > 0 && anchor != nil && saidAt != 0 && msSince(saidAt) < 600_000
            // That is what stands there now, and what a “yes” is for. But over an offer that has just come out by itself only a question of his goes.
            if talkShown, Talk.question(in: lastAnswer) != nil || (bid == nil || bidLooked) && msSince(saidAt) < 120_000 { askedLast = nowNs() }
            if !offered { command.box.anew() }
        }
        glanceOpen = false; notice = nil; missed = nil
        commandOpen = true; byVoice = false
        historyAt = history.count
        freshen()
        KeyGate.prepare()
        guess()
        update()
        takeKeyboard()
        command.field.toEnd()
        update()
        offer()
        pet.look(CGPoint(x: 0.9, y: 0.1), over: 0.15); lastLook = nowNs() + 600_000_000
    }
    /// The keyboard comes to the field. (Other threads hear of it first: not one more letter that Claude types may land here.)
    private func takeKeyboard() {
        armed = true
        Island.takesKeys = true
        panel.wantsKey = true
        if offStage { pretends = true } else { panel.makeKeyAndOrderFront(nil) }
        panel.makeFirstResponder(command.field.page)
    }
    /// Claude is done, and the keyboard comes back to the open field. Not from a password field in the app in front: the
    /// person is just writing in it, or is about to.
    private func keysBack() {
        guard commandOpen, armed, !byVoice, !hasKeyboard, question == nil else { return }
        if theirKeys { letGo() } else { takeKeyboard() }
    }
    /// The app in front needs the keys that Claude had borrowed: the person is at a password there, or goes through a list or
    /// a page with the arrow keys just now.
    private var theirKeys: Bool { commandOpen && armed && !byVoice && !hasKeyboard && (SecretField.inFront || KeyGate.used(since: lentAt)) }
    /// The keyboard is needed in the app in front: the field does not wait for it any more. (With the pin it stays in sight.)
    private func letGo() {
        armed = false
        if hasKeyboard { releaseKey() }
        if !pinned { commandOpen = false; endOffers(passed: false) }
    }
    /// The keyboard has gone to another window of Claude9: the person has opened it, or clicked into it.
    private func keysIn(_ w: NSWindow) {
        guard started, commandOpen, !byVoice, question == nil else { return }
        armed = false
        // Not in the middle of AppKit's own switch of the key window.
        DispatchQueue.main.async { if !self.armed { self.wentElsewhere(own: true) } }
    }
    /// Any app comes to the front now because of Claude, perhaps on another space.
    func brings() { broughtAt = nowNs() }
    /// What is selected in the app in front, and Claude itself, are made ready before they are needed.
    private func freshen() { freshAt = nowNs(); Local.shared.opened(); AgentHub.shared.warm() }

    /// The person writes on while Claude has the keyboard: it comes back to the field, with the keys pressed until then.
    /// False: the field is not open any more.
    func takeBack(_ keys: [NSEvent]) -> Bool {
        guard started, commandOpen, question == nil else { if !hasKeyboard { Island.takesKeys = false }; return false }
        endHold()
        if !hasKeyboard { takeKeyboard() }
        for e in keys { write(key: e) }
        update()
        return true
    }
    private func write(key e: NSEvent) {
        let page = command.field.page
        func plain() {
            given = e; defer { given = nil }
            if offStage, let t = e.characters, let c = t.unicodeScalars.first, c.value >= 32, c.value != 127, c.value < 0xF700 { page.insertText(t, replacementRange: page.selectedRange()) } else { page.keyDown(with: e) }
        }
        guard e.modifierFlags.contains(.command) else { plain(); return }
        switch Int(e.keyCode) {
        case kVK_ANSI_V: page.paste(nil)
        case kVK_ANSI_A: page.selectAll(nil)
        case kVK_ANSI_C: page.copy(nil)
        case kVK_ANSI_X: page.cut(nil)
        case kVK_ANSI_Z: if e.modifierFlags.contains(.shift) { page.undoManager?.redo() } else { page.undoManager?.undo() }
        case kVK_Return, kVK_ANSI_KeypadEnter: submit()
        case kVK_Delete: page.deleteToBeginningOfLine(nil)
        case kVK_ForwardDelete: page.deleteToEndOfLine(nil)
        default: plain()
        }
    }
    /// They had marked something in the answer and write on: that is meant for the field.
    func typedOver(_ e: NSEvent) {
        guard commandOpen else { return }
        panel.makeFirstResponder(command.field.page)
        command.field.toEnd()
        write(key: e)
    }

    /// The person has turned to something else: a click in another app, ⌘Tab, another space. What they write next belongs
    /// there, and the field goes back into the notch, unless it is pinned.
    func wentElsewhere(own: Bool = false) {
        if !own { Hold.touch() }
        guard started, commandOpen, !byVoice, question == nil else { return }
        armed = false
        // What they are just saying is still for Claude: it stays on show, and the field goes when that is sent.
        if !hasKeyboard, !pinned, base == "" { byVoice = true; update(); return }
        // (With the keyboard still here, macOS is about to take it away: see windowDidResignKey.)
        if !hasKeyboard, !pinned { closeCommand() } else { update() }
    }

    // MARK: pausing

    /// Esc while Claude works, or “wait”: it holds still where it is, and the field is there for what should change.
    /// Once more, and the task is stopped.
    func holdPressed() {
        guard started, question == nil, !stopped else { return }
        // Something is on show that was said, but not to Claude: that goes first.
        if byVoice, base != nil, Senses.takeBack() { return }
        if Hold.on { stopHeld(); return }
        guard isWorking else { return }
        Hold.begin("esc")
        pet.tilt(0.12, 0.4)
        if commandOpen, hasKeyboard { update() } else { openCommand() }
    }
    /// Claude goes on where it was held.
    func goOn() {
        guard Hold.on else { return }
        Activity.handOver()
        Hold.end()
        pet.hop(8)
        update()
    }
    private func stopHeld() {
        // (Another program can only be stopped the hard way.)
        guard AgentHub.shared.running else { Safety.shared.stop("esc, pressed twice"); return }
        awaiting = false; unshown = false; closing = ""
        AgentHub.shared.stopAll(reason: "stopped with esc")
        Hold.end()
        update()
    }
    private static let onward = try! NSRegularExpression(pattern: "^(?:(?:ok(?:ay)?|yes|yep|alright|all right|right)[,.! ]*)?(?:go on|go ahead|carry on|continue|resume|proceed|keep going|you can go on|go)?[ ,]*(?:please|now|then)?[.! ]*$", options: .caseInsensitive)
    /// Nothing but “go on”.
    static func goesOn(_ t: String) -> Bool { t.count < 40 && t.contains(where: \.isLetter) && onward.firstMatch(in: t, range: NSRange(location: 0, length: (t as NSString).length)) != nil }

    private static let halt = try! NSRegularExpression(pattern: "^(?:(?:ok(?:ay)?|no|hey|nine|claude|please)[,.! ]+)*(?:pause|wait|hold on|hold it|hold|(?:one|just a) (?:moment|second|sec)|not yet)(?: (?:a|one) (?:moment|second|sec|minute|bit))?(?: (?:it|that|this|everything|all|there))?[ ,]*(?:please|now|nine|claude|for now)?[.! ]*$", options: .caseInsensitive)
    /// Nothing but “wait”.
    static func waits(_ t: String) -> Bool { t.count < 40 && halt.firstMatch(in: t, range: NSRange(location: 0, length: (t as NSString).length)) != nil }

    /// The round button at the end of the field.
    func sendPressed() {
        // The words have only just been heard, and the press was meant for Stop.
        if sendWas == "Stop", base != nil, isWorking, msSince(sendSince) < 700 { _ = Senses.takeBack(); stopPressed(); return }
        if hasWords { submit(); return }
        // The second click of a double click that has just sent something, or a press that was meant for what the button
        // did a moment ago: neither may stop Claude or switch on the microphone.
        guard msSince(sentAt) > 900, msSince(sendSince) > 450 else { return }
        // It does what it shows. When that is over already, the press does nothing.
        let shown = command.send.title
        fill(.command)
        guard command.send.title == shown else { update(); return }
        if Hold.on { goOn() }
        else if isWorking { stopPressed() }
        else if !trusted { Island.openPermission() }
        else if Senses.allowed, !stopped { Senses.toggleListening() }
    }
    static func openPermission() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(u) }
    }
    func stopOrGoOn() { if Hold.on { goOn() } else { stopPressed() } }

    fileprivate func replyOrOpen() { if !stopped, noticeFrom.conn != 0, noticeFrom.answers { reply() } else { openCommand() } }
    /// Reply on a card: the answer goes to whoever wrote it.
    func reply() {
        let to = notice == nil ? 0 : noticeFrom.conn
        openCommand()
        replyTo = to
        if to != 0 { update() }
    }

    // MARK: suggestions under the empty field

    private var offers = !testMode              // (a test run shows them only when the test asks for them)
    private var pointTest = false               // (a test says where the pointer is)
    private var offerNo = 0, taken = false, rowAt: UInt64 = 0
    /// What could be done with what is on the screen now. Worked out beside the main thread: the field never waits for it.
    private func offer() {
        guard offers, commandOpen, !byVoice, !stopped, !talkShown, command.field.string.isEmpty else { return }
        offerNo += 1
        let n = offerNo
        DispatchQueue.global(qos: .userInteractive).async {
            // (More than two is a menu. And what waits leaves a place for what is in front of them now.)
            let mine = Offers.ideas, more = (Runner.watched ? [] : Unfinished.shared.ideas()) + (Ideas.scene().map { Ideas.list($0) } ?? [])
            let l = Array((mine.prefix(more.isEmpty ? 2 : 1) + more).prefix(2))
            DispatchQueue.main.async { if n == self.offerNo, self.commandOpen { self.offer(l) } }
        }
    }
    private func offer(_ l: [Idea]) {
        guard l != command.row.ideas else { return }
        if !command.row.ideas.isEmpty { rowAt = nowNs() }
        command.row.show(l)
        update()
    }
    /// `passed`: the person has seen them and did something else.
    private func endOffers(passed: Bool) {
        offerNo += 1
        let l = command.row.ideas
        guard !l.isEmpty else { return }
        if passed { Ideas.passed(l.filter { !$0.kind.hasPrefix(Offers.prefix) }) }
        command.row.show([], animated: false)
    }
    /// Tab, ⌥1, ⌥2 or a click: it goes to Claude like something typed. (Right after the row has changed it was meant for what stood there before.)
    private func take(_ i: Idea) {
        guard commandOpen, question == nil, !stopped, msSince(rowAt) > 350 else { return }
        command.row.nod(i)
        if Offers.taken(i) { return offer() }
        Ideas.used(i)
        taken = true; defer { taken = false }
        command.field.string = i.command
        submit()
    }

    /// The pin: the field stays open even when the person goes on in another app.
    func togglePin() {
        pinned.toggle()
        if !testMode { UserDefaults.standard.set(pinned, forKey: "fieldPinned") }
        if !pinned, !armed { closeCommand() } else { update() }
    }

    /// Back into the notch. What was typed but not sent stays for the next time.
    func closeCommand() {
        guard started else { return }
        let said = base != nil
        commandOpen = false; armed = false; byVoice = false
        if said { Senses.dropped() }
        endOffers(passed: true)
        guess()
        releaseKey()
        update()
        goHome()
    }

    func escape() {
        // (One long press is one press.)
        if let e = NSApp.currentEvent, e.type == .keyDown, e.isARepeat { return }
        if question != nil {                    // "no" is always a safe answer
            if nowNs() >= IslandButton.armedAt { ask.deny.action() }
            return
        }
        guard commandOpen else { if notice != nil { closeResult() }; return }
        // What was said, but not meant, goes first; what was typed before it stays.
        if base != nil, Senses.takeBack() { return }
        // While Claude is at it, Esc holds it, and once more stops it. Otherwise it closes the field.
        if Hold.on { stopHeld() } else if isWorking { holdPressed() } else { closeCommand() }
    }

    var hasKeyboard: Bool { started && (offStage ? pretends : panel.isKeyWindow) }
    /// The person is writing in it, or still thinking what to write. (Words that were left standing there a while ago stay
    /// there when the keyboard goes.)
    var hasDraft: Bool { started && Island.writing }

    /// Gives the keyboard to the app in front, at once. True when the island had it. The field stays open and ready:
    /// Claude only borrows the keyboard from it (see KeyGate).
    func releaseKeyboard() -> Bool {
        guard hasKeyboard else { return false }
        if !KeyGate.works { armed = false; if !pinned { commandOpen = false; endOffers(passed: false) } }
        lentAt = nowNs()
        releaseKey()
        guess()
        update()
        goHome()
        return true
    }

    // MARK: the voice

    private var byVoice = false                 // the voice has opened the field: the keyboard stays where it is
    private var base: String?                   // what is written in the field before the words that are on show there
    private var aside = ""                      // what was left written in it when the voice opened it: back once it closes
    private var fillingIn = false               // the text in the field changes, and nobody is typing

    var fieldOpen: Bool { started && commandOpen }
    var fieldText: String { command.field.string }
    var canTalk: Bool { started && question == nil }
    var asks: Bool { started && question != nil }
    var isWorkingNow: Bool { started && isWorking }
    /// What the person has written with their hands and not sent yet.
    var typedText: String { fieldOpen ? base ?? command.field.string : "" }
    /// Claude is at work, or somebody is about to ask something: then the live view has to be quick. (Not all the time that
    /// the field merely stands open.)
    var isBusy: Bool { started && (isWorking || (commandOpen && (byVoice || (hasKeyboard && Activity.anyAge < 30)))) }

    private func fillIn(_ t: String) { fillingIn = true; command.field.string = t; fillingIn = false }
    /// The field has closed: what stands there of somebody's words goes, and what was written before is back.
    private func putBack() {
        if let b = base { base = nil; fillIn(b) }
        if !aside.isEmpty { if command.field.string.isEmpty { fillIn(aside) }; aside = "" }
    }

    /// Somebody talks to Claude: the field opens to show what is heard. The keyboard stays where it is, and an answer that
    /// is on show stays in sight.
    private func openForVoice() {
        let answer = offered
        shownOnce = true
        endHold()
        move(to: NotchPlace.underPointer)
        if !answer { talkShown = false }
        glanceOpen = false; notice = nil; missed = nil; replyTo = 0
        aside = command.field.string
        if !aside.isEmpty { fillIn("") }
        commandOpen = true; byVoice = true; armed = false
        historyAt = history.count
        freshen()
        pet.hop(10); pet.blink(twice: true)
    }

    /// The words for Claude so far, a few times a second. They go after what is typed in the field already.
    func spoken(_ text: String) {
        start()
        guard started, question == nil, !stopped else { return }
        if !commandOpen { openForVoice() }
        if base == nil { base = command.field.string }
        fillIn(Island.join(base ?? "", text))
        if !hasKeyboard { command.field.page.needsDisplay = true }
        update()
    }
    private static func join(_ typed: String, _ said: String) -> String {
        if said.isEmpty { return typed }
        return typed.isEmpty ? said.prefix(1).uppercased() + said.dropFirst() : typed + (typed.last?.isWhitespace == true ? "" : " ") + said
    }
    /// They were not for Claude after all, or have been sent.
    func spokenGone() {
        guard started, let b = base else { return }
        base = nil; fillIn(b)
        if byVoice, !hasKeyboard { closeCommand() } else { update() }
    }
    /// They stay, as if they had been typed.
    func spokenStays() { base = nil; if started { update() } }
    /// Complete: off they go.
    /// `sure`: all of it was said by the person, as far as a voice can tell, or while they held the keys.
    func submitSpoken(_ text: String, _ how: Talk.How, sure: Bool) {
        start()
        guard started, !stopped else { return }
        // A yes to the question that is up, only longer: “yes, please send the email”.
        if let q = question, Island.agrees(text, to: q.kinds) { saidYes(); if base != nil { spokenGone() }; return }
        let t = Island.join(base ?? "", text), hub = AgentHub.shared
        // (While a question is up, no spoken word allows what it asks. That takes their hand.)
        hub.spoken = true; hub.how = how; hub.sure = sure && question == nil
        submit(saying: t)
        hub.spoken = false; hub.how = .new; hub.sure = true
    }
    /// Nothing but a yes to a question about `kinds`: “yes send it”, “go ahead and delete them”. With a wish of its own in it
    /// (“yes, but change the subject first”) it is more than that, and Claude has to hear it.
    static func agrees(_ text: String, to kinds: Set<Risk.Kind>) -> Bool {
        var w = Talk.plain(text)[...]
        guard w.count < 10, !w.contains(where: ["but", "then", "also", "first", "instead", "only", "before", "after", "except", "without", "not", "don't", "dont", "no", "change", "wait", "another", "other", "too", "as"].contains) else { return false }
        var said = false
        while let f = w.first {
            if ["yes", "yeah", "yep", "yup", "sure", "ok", "okay", "alright", "fine", "definitely", "absolutely", "course", "certainly", "ahead"].contains(f) { said = true }
            else if !["please", "of", "go", "and", "you", "can", "may", "should", "just", "now", "that's", "it's"].contains(f) { break }
            w = w.dropFirst()
        }
        let rest = w.joined(separator: " ")
        if rest.isEmpty { return said }
        if ["do it", "do that", "do so", "allow it", "allow that", "allow", "good", "right", "correct", "confirm", "confirm it", "i allow it", "i agree", "i confirm"].contains(rest) { return true }
        let about = Permit.kinds(in: rest).yes.keys
        guard kinds.isEmpty ? !about.isEmpty : about.contains(where: kinds.contains) else { return false }
        return said || w.count < 5 && ["it", "them", "that", "this", "now", "please"].contains(w.last ?? "")
    }
    /// “Wait”: Claude holds still, and the keyboard stays where it is.
    func holdSpoken() {
        guard started, question == nil, !stopped, !Hold.on, isWorking else { return }
        Hold.begin("said")
        pet.tilt(0.12, 0.4)
        update()
    }
    /// “Thanks.”
    func nodded() { guard started else { return }; flash(.happy, 1.4); pet.hop(9); update() }

    /// “No”, to the question that is up.
    func saidNo() { if question != nil { ask.deny.action() } }
    /// “Yes” is not enough: it could be anybody's voice, or a film.
    func saidYes() {
        guard question != nil else { return }
        refusal = "A yes takes a click\(Safety.shared.barKeyName.map { ", or \($0), ← and ⏎" } ?? "")"; refusalEnds = Date().addingTimeInterval(6)
        pet.hop(8)
        updateSoon()
    }

    /// It listens now, waits, works or is muted.
    func signChanged() { if started, shownOnce { updateSoon() } }
    /// The microphone was switched on or off, or could not be.
    func earChanged() {
        guard started else { return }
        if !Senses.listens { earLevel(0) }
        update()
    }
    /// How loud it is, 20 times a second.
    func earLevel(_ v: Float) {
        guard started else { return }
        sign.level(v)
    }
    /// For people who cannot see the sign.
    func tellListeners(_ s: String) { announce(s) }

    private func releaseKey() {
        let had = hasKeyboard
        panel.wantsKey = false; pretends = false
        // Not before the keyboard has really gone back, or the next letter that Claude types would still land here.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { if !self.panel.wantsKey { Island.takesKeys = false } }
        guard had, !offStage else { return }
        lending = true; defer { lending = false }
        // The keyboard moves to an invisible window; when that one goes, macOS gives it back to the app in front.
        sink.setFrameOrigin(CGPoint(x: place.mid, y: place.frame.maxY - 1))
        sink.makeKeyAndOrderFront(nil)
        sink.orderOut(nil)
        if panel.isKeyWindow || sink.isKeyWindow { panel.orderOut(nil); panel.orderFrontRegardless() }
    }

    func windowDidResignKey(_ n: Notification) {
        guard !lending, commandOpen || ask.chosen != nil else { return }
        // Claude has brought another app to the front: it only borrows the keyboard. Otherwise it was the person, or
        // something else that they have to look at now.
        if !(armed && isWorking && KeyGate.works && (offStage || !Activity.wentAway)) {
            armed = false
            if !pinned { commandOpen = false; endOffers(passed: true) }
        }
        lentAt = nowNs()
        command.row.numbers = false
        Island.takesKeys = false; panel.wantsKey = false; ask.chosen = nil; wroteBefore = false
        guess()
        // A command field that was waiting unseen under a question is not left behind in the window.
        if card !== command { command.isHidden = true }
        // Not in the middle of AppKit's own switch of the key window.
        DispatchQueue.main.async { self.update(); self.goHome() }
    }

    func textView(_ view: NSTextView, doCommandBy sel: Selector) -> Bool {
        let f = command.field
        switch sel {
        case #selector(NSResponder.insertNewline(_:)):
            // ⇧Return begins a new line, as ⌥Return does.
            if let e = given ?? NSApp.currentEvent, e.type == .keyDown, e.modifierFlags.contains(.shift) { view.insertNewlineIgnoringFieldEditor(nil); return true }
            submit(); return true
        case #selector(NSResponder.insertLineBreak(_:)): view.insertNewlineIgnoringFieldEditor(nil); return true
        case #selector(NSResponder.insertTab(_:)):
            if hint != nil { submit(anyway: true) } else if command.offering, let i = command.row.idea(0) { take(i) }
            return true
        case #selector(NSResponder.insertBacktab(_:)): return true
        case #selector(NSResponder.cancelOperation(_:)): escape(); return true
        // Within several lines the arrows move as anywhere; from the first or the last one they go through earlier commands.
        case #selector(NSResponder.moveUp(_:)): if f.atEdge(up: true) { recall(-1); return true }; return false
        case #selector(NSResponder.moveDown(_:)): if f.atEdge(up: false) { recall(1); return true }; return false
        case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)):
            if !talkShown { talkShown = true; saidAt = nowNs() }
            command.box.scroll(by: -150); update(); return true
        case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)): command.box.scroll(by: 150); return true
        default: return false
        }
    }
    func textDidChange(_ n: Notification) {
        if offStage, !fillingIn { Island.lock.lock(); Island._typed = nowNs(); Island.lock.unlock() }
        if !fillingIn, commandOpen { Senses.typed() }
        guess()
        // It may have been open for a long time.
        if commandOpen, msSince(freshAt) > 45_000 { freshen() }
        if commandOpen, hasKeyboard, !fillingIn { armed = true }
        if commandOpen { update(); followCaret() }
        if commandOpen, !taken, command.field.string.isEmpty, command.row.ideas.isEmpty { offer() }
    }
    func textViewDidChangeSelection(_ n: Notification) { if commandOpen, hasKeyboard { followCaret() } }

    /// The pet reads along while the person writes.
    private func followCaret() {
        guard !petOut, card === command else { return }
        let p = command.field.convert(command.field.caret, to: view), dx = p.x - petSpot.c.x, dy = p.y - petSpot.c.y
        pet.look(CGPoint(x: dx / (90 + abs(dx)), y: dy / (40 + abs(dy))), over: 0.1)
        lastLook = nowNs() + 700_000_000
    }

    /// What Return would do by itself, looked up again with every letter: it stands under the field, and what it would
    /// press has a ring around it on the screen.
    private func guess() {
        let h = commandOpen && !stopped ? looked(command.field.string) : nil
        hint = h
        fill(.command)
        TargetRing.shared.show(hasKeyboard && h?.sure ?? false ? h?.target : nil)
    }

    /// (A long text is never one of the everyday phrases.)
    private func looked(_ t: String) -> Local.Hint? { t.utf8.count > 160 || t.contains("\n") ? nil : Local.shared.hint(t) }

    private func recall(_ step: Int) {
        let to = min(max(historyAt + step, 0), history.count)
        guard to != historyAt else { return }
        if historyAt == history.count { draft = command.field.string }             // back again on the way down
        historyAt = to
        command.field.string = historyAt < history.count ? history[historyAt] : draft
    }

    /// `saying`: it was said, not typed. The words need not stand in the field, and a question that is up does not keep them
    /// back: they are about what it asks, and the step that asks ends with them.
    func submit(anyway: Bool = false, saying: String? = nil) {
        // A question has come up over the field: the command stays there and can be sent afterwards.
        if saying == nil, question != nil { pet.hop(8); return }
        let hand = saying == nil ? stranger(given ?? NSApp.currentEvent) == nil : AgentHub.shared.sure
        let shown = saying == nil || base != nil, t = (saying ?? command.field.string).trimmingCharacters(in: .whitespacesAndNewlines)
        // Paused: Return by itself lets Claude go on, and so do the words for it.
        if Hold.on, t.isEmpty || Island.goesOn(t) { if shown { base = nil; fillIn("") }; if saying == nil { Senses.sent() }; goOn(); return }
        guard !t.isEmpty else { return }
        // “Wait” and “pause everything”, typed while Claude works: the same as Esc. (Said, it has been heard long before.)
        if saying == nil, isWorking, !stopped, Island.waits(t) {
            if history.last != t { history.append(t) }
            historyAt = history.count; draft = ""; base = nil; fillIn(""); Senses.sent()
            if Hold.on { update() } else { holdPressed() }
            return
        }
        let words = PetLayer.still || card !== command || !shown ? nil : command.field.picture(), from = command.field.convert(command.field.bounds, to: view)
        if shown { base = nil; fillIn("") }
        if saying == nil { Senses.sent() }
        if history.last != t { history.append(t); if history.count > 50 { history.removeFirst() } }
        if !taken { Ideas.asked(t) }
        endOffers(passed: !taken)
        AgentHub.shared.picked = taken
        if t == "/stop" || t == "/new" { unshown = false; closing = "" }       // no half answer as the result
        if t == "/new" { awaiting = false }
        sentAt = nowNs(); pointerIn = false     // (the notch it may still lie on opens again as soon as it moves)
        Activity.handOver()                 // the Return that sent it does not make Claude wait
        historyAt = history.count; draft = ""
        // The field stays open and ready for whatever comes next. (One that the voice has opened goes back into the notch.)
        if byVoice { closeCommand() } else { if commandOpen, saying == nil { armed = true }; talkShown = false; word = nil; command.box.anew(); update() }
        swallow(words, from)
        // A small thing that was held is not finished after a new command.
        if Hold.on, Local.shared.running { Local.shared.stop() }
        AgentHub.shared.answersTo = replyTo; replyTo = 0
        if AgentHub.shared.running { Hold.handing() }
        AgentHub.shared.byHand = hand
        AgentHub.shared.submit(t, anyway: anyway)
        // Whoever was held goes on with these words. Claude9's own Claude does so the moment it has them (see AgentHub.run).
        if Hold.on { let n = Hold.number; DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { Hold.end(only: n) } }
    }

    /// What was written flies into the pet.
    private func swallow(_ words: CGImage?, _ from: CGRect) {
        guard let words, let top = topView.layer, !petOut else { pet.hop(12); return }
        let l = CALayer(), to = petSpot.c, secs = 0.34
        l.contents = words; l.contentsGravity = .topLeft; l.contentsScale = place.scale
        l.frame = from; l.masksToBounds = true
        CATransaction.begin(); CATransaction.setDisableActions(true); top.insertSublayer(l, below: pet)
        CATransaction.setCompletionBlock { l.removeFromSuperlayer(); self.pet.hop(12) }
        let way = CGMutablePath(), start = l.position
        way.move(to: start); way.addQuadCurve(to: to, control: CGPoint(x: (start.x + to.x) / 2, y: max(start.y, to.y) + 26))
        let move = CAKeyframeAnimation(keyPath: "position"); move.path = way
        let small = CABasicAnimation(keyPath: "transform.scale"); small.fromValue = 1; small.toValue = 0.05
        let fade = CAKeyframeAnimation(keyPath: "opacity"); fade.values = [1, 0.9, 0]; fade.keyTimes = [0, 0.7, 1]
        let all = CAAnimationGroup(); all.animations = [move, small, fade]; all.duration = secs
        all.timingFunction = CAMediaTimingFunction(name: .easeIn); all.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.opacity = 0; l.add(all, forKey: "fly")
        CATransaction.commit()
    }

    // MARK: buttons

    func stopPressed() {
        // Claude9's own run can be ended by itself. Anything else that acts on this Mac is stopped the hard way.
        // (Another program that was at work just now would go on: then the full stop is the right one.)
        if Rounds.asking, !AgentHub.shared.running, msSince(Island.othersAt) > 3000 || Island.othersAt == 0 { return Rounds.quit() }      // only a look at what is new
        if AgentHub.shared.running, msSince(Island.othersAt) > 3000 || Island.othersAt == 0 { awaiting = false; unshown = false; closing = ""; AgentHub.shared.stopAll(reason: "stopped from the notch"); Hold.end(); update() }
        else { Safety.shared.stop("the notch") }
    }
    func toggleWatching() {
        Engine.shared.alwaysWatch.toggle()
        UserDefaults.standard.set(!Engine.shared.alwaysWatch, forKey: "watchOff")
        badgeKey = ""
        update()
    }
    func closeResult() { notice = nil; update(); goHome() }
    func closeAnswer() { if commandOpen { closeCommand() } else { closeResult() } }
    func copyAnswer() {
        guard !lastAnswer.isEmpty else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(lastAnswer, forType: .string)
        copied(command.copy)
    }
    private func copied(_ b: IslandButton) {
        b.symbol = "checkmark"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { b.symbol = "doc.on.doc" }
    }
    /// A word in the line of the field, for a moment.
    private func say(word t: String, _ secs: Double = 2) {
        word = (t, Date().addingTimeInterval(secs))
        update()
        DispatchQueue.main.asyncAfter(deadline: .now() + secs + 0.05) { self.update() }
    }
    func copyResult() {
        guard let n = notice else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(n.text, forType: .string)
        copied(result.copy)
    }

    // MARK: the question

    /// Shows a question and returns the window it is in. Nothing but an answer, the stop or its own time closes it.
    func ask(_ q: IslandQuestion) -> Int {
        start()
        guard started else { return 0 }
        shownOnce = true
        endHold()
        // Someone who is writing a command keeps the keyboard, and what they type still goes into that command. Handing
        // it back now would drop the rest of their words, and their Return, into the app in front. No key answers the
        // question (see answerWithKeys).
        let writing = commandOpen && hasKeyboard
        wroteBefore = writing
        // (A field that Claude has only borrowed the keyboard from is back after the question.)
        if !writing { if !pinned, !armed { commandOpen = false }; releaseKey() }
        // Whoever answers must read what will really happen: no character may hide, or turn the ones around it.
        let q = IslandQuestion(action: inSight(q.action), reason: inSight(q.reason), shown: q.shown.map(inSight), seconds: q.seconds, answer: q.answer, forTask: q.forTask, mine: q.mine, kinds: q.kinds, from: q.from.map(inSight))
        question = q; questionNo += 1; questionEnds = Date().addingTimeInterval(q.seconds)
        refusal = ""; glanceOpen = false        // (a card that was open under the pointer is not back when this is answered)
        ask.chosen = nil
        ask.deny.action = { q.answer(false) }
        ask.allow.action = { q.answer(true) }
        ask.task.action = { (q.forTask ?? q.mine)?() }
        ask.task.title = q.forTask == nil ? "I’ll do it" : q.from == nil ? "Allow in this task" : "Allow for 10 minutes"
        ask.offersTask = q.forTask != nil || q.mine != nil
        if !writing { move(to: NotchPlace.underPointer) }
        update()
        IslandButton.arm(after: 0.6)            // also when it follows another question directly
        panel.orderFrontRegardless()
        pet.hop(14)
        announce("\(q.from ?? "Claude") wants to \(q.action). \(q.reason).")
        return panel.windowNumber
    }

    /// Answered. The island has already let go of its place on the screen when this returns, so the step that was
    /// waiting does not find it in the way.
    func endQuestion(allowed: Bool) {
        guard question != nil else { return }
        question = nil
        if allowed { lastAct = nowNs(); unfolded = .distantPast }
        else { caption = "Not done" }
        let byKeys = ask.chosen != nil
        ask.chosen = nil
        update()
        if commandOpen, wroteBefore {
            // Back to the command that was being written.
            if byKeys { panel.makeFirstResponder(command.field.page) }
        } else { releaseKey() }
        goHome()
    }

    // MARK: what Claude says and does

    /// Another text is added to the card that is up, because that has not been read yet or matters more.
    private func joins(_ kind: NoticeKind) -> Bool {
        guard let old = notice, old.kind != .stopped, kind == .note || kind == .error else { return false }
        return noticeShown < 6 || (old.kind == .error && kind == .note)
    }
    private func show(notice text: String, foot: String, _ kind: NoticeKind, stays: Double) {
        var text = text, kind = kind, stays = stays
        let joined = joins(kind)
        if joined, let old = notice {
            // What stands there has not been read yet, or matters more: both are shown.
            text = old.text.hasSuffix(text) ? old.text : old.text + "\n\n" + text
            stays = max(old.stays, stays, Island.reading(text))
            if old.kind == .error || kind == .note { kind = old.kind }
        }
        if stopped, notice?.kind == .stopped, kind != .stopped, kind != .error { return }      // how to go on is what matters then
        // A card that is open under the pointer turns into this one, and is not back when this one closes.
        if notice == nil { noticeAt = glanceOpen ? 0 : nowNs(); glanceOpen = false }
        notice = (text, foot, kind, stays)
        if !joined { noticeFrom = (0, true) }       // (a note that joins an answer leaves it the answer of whoever wrote it)
        noticeNo += 1; noticeShown = 0; noticeSeen = false; noticeInStop = stopped; missed = nil
        if kind != .note { announce(text) }
    }
    /// How long someone needs to notice a text and to read it. (By its bytes: a Chinese character takes as long as three letters.)
    private static func reading(_ s: String) -> Double { min(60, max(6, 4 + Double(s.utf8.count) / 18)) }

    /// A card that opens by itself goes unnoticed by someone who listens to the screen, so VoiceOver says it.
    private func announce(_ s: String) {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: s, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func write(_ s: String, _ color: NSColor, _ font: NSFont, newline: Bool) {
        var text = s
        stepAt = nil; inText = false
        if newline, transcript.length > 0, !transcript.string.hasSuffix("\n") { text = "\n" + text }
        let para = NSMutableParagraphStyle(); para.paragraphSpacing = 3
        transcript.append(NSAttributedString(string: text, attributes: [.foregroundColor: color, .font: font, .paragraphStyle: para]))
        if transcript.length > 40_000 {
            let n = transcript.length - 30_000
            transcript.deleteCharacters(in: NSRange(location: 0, length: n))
            anchor = anchor.map { max(0, $0 - n) }
            if let b = between { between = (b.until, b.was.map { max(0, $0 - n) }) }
        }
        command.box.from = anchor
        if commandOpen || offered { command.box.settle() }
    }
    /// The words that come now are what stands under the field, from their first line on.
    private func begins(_ here: Bool) {
        saidAt = nowNs(); talkShown = true
        if here || anchor == nil { anchor = transcript.length + (transcript.length > 0 && !transcript.string.hasSuffix("\n") ? 1 : 0) }
    }

    /// A step goes into the conversation as a dim line. `again`: the same step, now that Claude9 knows its target's name.
    private func write(step: String, again: Bool) {
        let look: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.white.withAlphaComponent(0.5), .font: islandFont(11.5)]
        if again, let r = stepAt, NSMaxRange(r) == transcript.length {
            transcript.replaceCharacters(in: r, with: NSAttributedString(string: "·  " + step, attributes: look))
            stepAt = NSRange(location: r.location, length: transcript.length - r.location)
            return
        }
        write("·  " + step, NSColor.white.withAlphaComponent(0.5), islandFont(11.5), newline: true)
        let n = ("·  " + step as NSString).length
        stepAt = NSRange(location: transcript.length - n, length: n)
    }

    /// Text for the person (main thread). Steps go to the caption, everything else also into the conversation.
    func add(_ s: String, _ style: Bar.Style, newline: Bool, progress: Bool) {
        Parts.said(s, style, newline)
        start()
        guard started else { return }
        let w = NSColor.white
        switch style {
        case .user:
            write((transcript.length > 0 ? "\n" : "") + "› " + s, w, islandFont(13.5, .semibold), newline: true)
            anchor = nil; between = nil; talkShown = false; word = nil; command.box.anew()
            // Typed while Claude works, it belongs to what is going on: what Claude has written so far stays.
            if !awaiting { answer = ""; detail = ""; closing = ""; unshown = false; acted = false; lastWorked = false }
            caption = "Thinking…"
            notice = nil; missed = nil; awaiting = true; awaitingSince = Date()
            update()
        case .agent:
            if newline { between = nil }            // a text of its own, and with its own time to be read in
            begins(newline)
            write(s, w.withAlphaComponent(0.9), islandFont(13.5), newline: newline || !inText)
            inText = true
            // What a session says on its way is not its answer.
            if progress { detail = newline ? s : detail + s }
            else { answer = newline ? s : answer + s; detail = answer; unshown = true; closing = "" }
            if let b = between { between = (max(b.until, Date().addingTimeInterval(Island.reading(detail))), b.was) }       // it goes on below what Claude9 has said, and is read after that
            talking = true
            awaitingSince = Date()
            unfold()
        case .tool:
            caption = s
        case .note:
            // Two or three words stand in the line of the field for a moment. What has to be read gets room.
            let short = commandOpen && s.utf8.count <= 40 && !s.contains("\n")
            if commandOpen, !short { begins(!awaiting) } else if !commandOpen, !awaiting { begins(!joins(.note)) }
            if !awaiting, !short { lastAnswer = s }
            write(s, w.withAlphaComponent(0.55), islandFont(12), newline: newline)
            if short { say(word: s, 3.5) }
            if awaiting { caption = s; if !closing.hasSuffix(s) { closing += (closing.isEmpty ? "" : "\n") + s } }
            else if !commandOpen { show(notice: s, foot: "", .note, stays: Island.reading(s)) }
        case .error:
            begins(commandOpen || !joins(.error)); lastAnswer = s; between = nil
            write(s, NSColor(srgbRed: 1, green: 0.55, blue: 0.5, alpha: 1), islandFont(12.5, .medium), newline: newline)
            awaiting = false; unshown = false; closing = ""
            if !commandOpen { show(notice: s, foot: "", .error, stays: 45) }
        }
        updateSoon()
    }

    /// A command is running, or it has ended (main thread).
    func setWorking(_ on: Bool, _ text: String, from: Int = 0, answers: Bool = true) {
        start()
        guard started else { return }
        if on {
            // A run that starts by itself (news of a job, say) begins with nothing of the last one. A typed command has
            // put that away already.
            if !awaiting { answer = ""; detail = ""; acted = false; lastWorked = false }
            awaiting = true; awaitingSince = Date(); caption = text.isEmpty ? caption : text
        }
        else {
            awaiting = false; lastAct = 0
            // Only what has not had its card yet: an older answer must not stand there as the result of this command.
            let t = unshown ? answer.trimmingCharacters(in: .whitespacesAndNewlines) : ""
            unshown = false
            if let b = between { anchor = b.was ?? anchor; between = nil }          // from now on all of the answer stands there, also what came before Claude9's own words
            if !t.isEmpty { lastAnswer = t; askedLast = nowNs(); if from == 0 { talkShown = true; saidAt = nowNs() } }
            Hold.end()
            Senses.answered(t.isEmpty ? closing : t)
            // It is their turn in the app, or they are at a password there: the keyboard is needed there.
            if theirTurn || theirKeys { theirTurn = false; letGo() }
            defer { offer() }
            if commandOpen {
                if !t.isEmpty { if acted && lastWorked { flash(.happy, 2.4) }; pet.hop(12); announce(t) }
                // Ready for whatever comes next, without a click.
                keysBack()
            } else if notice?.kind != .stopped {
                if !t.isEmpty, closing.isEmpty {
                    show(notice: t, foot: text, .answer, stays: Island.reading(t))
                    noticeFrom = (from, answers)
                    if acted && lastWorked { flash(.happy, 2.4) }
                    pet.hop(12)
                } else if !closing.isEmpty {
                    let all = t.isEmpty ? closing : t + "\n\n" + closing
                    show(notice: all, foot: "", .note, stays: Island.reading(all))
                }
            }
            closing = ""
        }
        if commandOpen, hasWords { guess() }
        update()
    }
    func setCaption(_ text: String) { guard started else { return }; caption = text; updateSoon() }
    /// Claude has forgotten what was said: it does not stand under the field any more either.
    func fresh() { talkShown = false; saidAt = 0; anchor = nil; between = nil; lastAnswer = "" }
    /// What ends now has handed a step to the person.
    func yourTurn() { theirTurn = true }
    /// Done at once and without Claude: a word that it worked, and out of the way again.
    func nod(_ s: String) {
        start()
        guard started else { return }
        // (Two or three words stand in the line of the field. A sentence gets its place under it.)
        let long = commandOpen ? (s as NSString).size(withAttributes: [.font: islandFont(17, .medium)]).width > command.field.frame.width - 6 : s.utf8.count > 40
        // Claude is at work on something else: that is not over.
        if AgentHub.shared.isWorking {
            if long { return tell(s, .note) }
            write(s, NSColor.white.withAlphaComponent(0.55), islandFont(12), newline: true)
            if commandOpen { say(word: s, 2.6) } else { show(notice: s, foot: "", .note, stays: 1.8) }
            return update()
        }
        if long { begins(true); lastAnswer = s }
        write(s, NSColor.white.withAlphaComponent(long ? 0.8 : 0.55), islandFont(long ? 13.5 : 12), newline: true)
        awaiting = false; lastAct = 0; closing = ""
        flash(.happy, 1.2)
        if theirKeys { letGo() }
        if commandOpen { if !long { say(word: s, 2.6) }; keysBack() }
        else { show(notice: s, foot: "", .note, stays: long ? Island.reading(s) : 1.8) }
        update()
    }

    /// What Claude9 says by itself, without Claude: the answer to “keep out of WhatsApp”, say. Claude may be at work on
    /// something else meanwhile. That goes on, and what Claude has written for it so far stays its answer.
    func tell(_ s: String, _ style: Bar.Style) {
        guard AgentHub.shared.isWorking else {
            add(s, style, newline: true, progress: false)
            return setWorking(false, "")
        }
        Parts.said(s, style, true)
        start()
        guard started else { return }
        let was = between == nil ? anchor : between?.was
        begins(true)
        between = (Date().addingTimeInterval(Island.reading(s)), was)
        write(s, style == .error ? NSColor(srgbRed: 1, green: 0.55, blue: 0.5, alpha: 1) : NSColor.white.withAlphaComponent(0.8), islandFont(13), newline: true)
        if !commandOpen { show(notice: s, foot: "", style == .error ? .error : .note, stays: Island.reading(s)) }
        updateSoon()
    }

    // MARK: steps (any thread)

    /// Claude is about to do something on this Mac, or has just done it, whichever program it came through.
    static func step(_ text: String, again: Bool = false) {
        guard uiEnabled else { return }
        if again { Ticker.rename(text) } else { Ticker.begin(text) }
        DispatchQueue.main.async {
            let i = shared
            guard i.started, !i.stopped else { return }
            i.lastAct = nowNs(); i.steppedAt = i.lastAct; i.awaitingSince = Date()
            i.caption = text
            if !i.awaiting, !AgentHub.shared.running { i.detail = ""; i.answer = "" } else { i.write(step: text, again: again) }
            if !again { Parts.stepped(text) }
            i.updateSoon()
        }
    }

    /// Any thread. An action has ended.
    static func did(_ worked: Bool) {
        Ticker.end(worked)
        DispatchQueue.main.async { shared.lastWorked = worked; if worked { shared.acted = true } }
    }

    /// The app Claude is doing something in: its icon is on the right wing meanwhile (main thread).
    func works(in pid: pid_t) { if stepApp != pid { stepApp = pid; updateSoon() } }

    /// The pet stays at home but looks that way (a screen point with the origin at the top left; main thread).
    func look(towards p: CGPoint) {
        guard started, !petOut else { return }
        let o = petOnScreen, dx = p.x - o.x, dy = p.y - flip(o.y)
        pet.look(CGPoint(x: dx / (180 + abs(dx) * 0.6), y: dy / (150 + abs(dy) * 0.7)), over: 0.16)
        lastLook = nowNs() + 1_200_000_000
    }

    /// When Claude was last shown the screen (0: not since Claude9 started).
    static var lastLooked: UInt64 { lock.lock(); defer { lock.unlock() }; return _lastRead }

    /// Claude has read the screen: the pet's eyes run over it. Called for every read, so it does next to nothing.
    static func read() {
        guard uiEnabled else { return }
        lock.lock()
        let now = nowNs()           // under the lock: a time taken before it can be older than the one stored meanwhile
        let due = now - _lastRead > 1_100_000_000
        if due { _lastRead = now }
        lock.unlock()
        if due { DispatchQueue.main.async { if shared.started, !shared.petOut { shared.pet.scan() } } }
    }

    // MARK: tests and pictures

    /// Test runs only: opens a surface as a person would, and says what is on show.
    func test(_ what: String, _ text: String) -> String {
        start(); shownOnce = true
        pressedByTest = true; defer { pressedByTest = false }
        switch what {
        case "open": openCommand(); command.field.string = text
        case "ideas":                   // invented ones; "live": what fits the app in front
            offers = text == "live"
            if offers { offer() } else { offer(["Draft a reply|arrowshape.turn.up.left|Draft a reply to this mail", "Sum up this mail|text.line.first.and.arrowtriangle.forward|Sum up this mail", "What is on today?|calendar|What is on today?"]
                .prefix(text == "none" ? 0 : 2).map { let p = $0.components(separatedBy: "|"); return Idea(kind: p[0], title: p[0], symbol: p[1], command: p[2]) }) }
        case "offer":                   // “line|button|why|always|seconds|without a name”, invented; “yes”, “close”, “look” (the pointer rests on the notch), “gone”
            switch text {
            case "yes": takeOffer()
            case "close": closeOffer()
            case "look": if let o = Offers.left { open(o, looked: true); update() }
            case "gone": Offers.drop { _ in true }
            case "why": return bid.map { "\($0.line) — \($0.why)" } ?? "no offer"
            case let b where b.hasPrefix("bring "): Offers.bring(String(b.dropFirst(6)))
            default:
                let l = text.components(separatedBy: "|"), id = "test.\(l[0])"
                var o = Offer(id: id, kind: "test", line: l[0], button: l.count > 1 ? l[1] : "Yes, please", why: l.count > 2 ? l[2] : "", told: l.count > 3 && l[3] == "always", secs: l.count > 4 ? Double(l[4]) ?? 12 : 12, until: Date().addingTimeInterval(600))
                o.bare = l.count > 5 ? l[5] : ""
                o.yes = { self.lastHit = "offer yes" }; o.no = { self.lastHit = $0 ? "offer closed" : "offer left" }
                Offers.put(o, now: true)
            }
        case "click": clicked()
        case "elsewhere": wentElsewhere(); if hasKeyboard { pretends = false; windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification)) }     // the person clicks in another app
        case "lend": _ = releaseKeyboard()                      // Claude needs the keyboard
        case "works": works(in: Engine.shared.frontPid)         // Claude does something in the app in front
        case "taken": pretends = false; windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))        // another app has come to the front
        case "key":                                             // a key of the person's, while Claude may have the keyboard
            // (“cmd+l”, “opt+space”: with others held down.)
            var t = text, flags: NSEvent.ModifierFlags = []
            for (n, f) in [("cmd+", NSEvent.ModifierFlags.command), ("opt+", .option), ("ctrl+", .control)] where t.hasPrefix(n) { flags.insert(f); t = String(t.dropFirst(n.count)) }
            let named = ["esc": (kVK_Escape, "\u{1b}"), "return": (kVK_Return, "\r"), "space": (kVK_Space, " "), "tab": (kVK_Tab, "\t"), "delete": (kVK_Delete, "\u{7f}"), "left": (kVK_LeftArrow, "\u{F702}"), "right": (kVK_RightArrow, "\u{F703}"), "up": (kVK_UpArrow, "\u{F700}"), "down": (kVK_DownArrow, "\u{F701}"),
                         "l": (kVK_ANSI_L, "l"), "t": (kVK_ANSI_T, "t"), "f": (kVK_ANSI_F, "f"), "c": (kVK_ANSI_C, "c"), "v": (kVK_ANSI_V, "v"), "r": (kVK_ANSI_R, "r")]
            let k = named[t] ?? (kVK_ANSI_A, t)
            if !flags.isEmpty { return KeyGate.test(k.0, k.1, flags) }
            if hasKeyboard { if text == "esc" { escape() } else if text == "return" { submit() } else { command.field.page.insertText(k.1, replacementRange: command.field.page.selectedRange()) }; return "here" }
            return KeyGate.test(k.0, k.1)
        case "secret": SecretField.test = text                  // a password field has the keyboard: “front”, “other” or nothing
        case "own": pretends = false; keysIn(sink)                                // another window of Claude9 has got the keyboard
        case "ask":                                             // (“what || why”; a yes would do nothing)
            let l = text.components(separatedBy: " || ")
            _ = ask(IslandQuestion(action: l[0], reason: l.count > 1 ? l[1] : "this is a test", shown: l.count > 2 ? l[2] : nil, seconds: 30, answer: { self.lastHit = "answered \($0)" }))
        case "answer": ([("left", kVK_LeftArrow, "\u{F702}"), ("right", kVK_RightArrow, "\u{F703}"), ("return", kVK_Return, "\r")] as [(String, Int, String)]).filter { $0.0 == text }.forEach {
            // (With the keys, on the question itself.)
            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: $0.2, charactersIgnoringModifiers: $0.2, isARepeat: false, keyCode: UInt16($0.1)) { pressedByTest = true; self.ask.keyDown(with: e); pressedByTest = false }
        }
        case "error": add(text, .error, newline: true, progress: false)
        case "note": add(text, .note, newline: true, progress: false)
        case "nod": nod(text)
        case "yes": saidYes()                                   // it was said, and that is not enough
        case "step": Island.step(text)                          // another program does something
        case "unask": endQuestion(allowed: false)
        case "press-send": sendPressed()
        case "option": if let i = command.row.idea((Int(text) ?? 1) - 1), command.offering { take(i) }
        case "pin": if pinned != (text != "off") { togglePin() }
        case "close": closeCommand()
        case "glance": glanceOpen = text != "off"; pointerIn = false; update()       // (no pointer is on it: see tick)
        case "point": pointTest = text != "off"; pointerIn = pointTest; update()        // the pointer is on the card
        case "hit": lastHit = hit(on: text)
        case "typed": command.field.string = text; submit()
        case "wings": wingL = 36; wingR = 30; update()
        case "hotkey": toggleCommand()
        case "write": command.field.page.insertText(text, replacementRange: command.field.page.selectedRange())
        case "press":
            let page = command.field.page
            if text == "shift-return" { page.insertNewlineIgnoringFieldEditor(nil); break }
            let keys: [String: Selector] = ["return": #selector(NSResponder.insertNewline(_:)), "option-return": #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)),
                "up": #selector(NSResponder.moveUp(_:)), "down": #selector(NSResponder.moveDown(_:)), "left": #selector(NSResponder.moveLeft(_:)), "tab": #selector(NSResponder.insertTab(_:)),
                "escape": #selector(NSResponder.cancelOperation(_:)), "delete": #selector(NSResponder.deleteBackward(_:)), "start": #selector(NSResponder.moveToBeginningOfDocument(_:)), "all": #selector(NSResponder.selectAll(_:))]
            if text == "undo" { page.undoManager?.undo() } else if let k = keys[text], !textView(page, doCommandBy: k) { page.doCommand(by: k) }
        case "log": return transcript.string
        case "picture", "frame": return picture(text, moving: what == "frame") ? "saved" : "no picture"      // “frame”: in the middle of a movement
        case "awake": awake = text != "off"                     // (somebody is at the Mac)
        default: break
        }
        // An undo step ends with the event it came from. A test's calls are no events, so an empty one follows each.
        if let e = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(e, atStart: false) }
        let c = current ?? (.rest, 0, 0, 0)
        return "surface \(c.s.rawValue) size \(Int(c.r - c.l))x\(Int(c.h)) wings \(Int(wingL)),\(Int(wingR)) mood \(pet.mood) key \(panel.isKeyWindow) window \(panel.windowNumber) at \(hit.isNull ? 0 : Int(hit.minX)),\(hit.isNull ? 0 : Int(hit.minY)) through \(panel.ignoresMouseEvents) mark \(missed != nil) swimming \(petOut) chosen \(ask.chosen?.title ?? "-") field \(Int(command.field.frame.width))x\(Int(command.field.frame.height)) caret \(command.field.page.selectedRange().location) under “\(command.field.page.ghost.isEmpty ? command.doing.string : command.field.page.ghost) | \(command.field.page.tail)” line “\(current?.s == .run ? run.caption.string : working.caption.string)” draft “\(command.field.string)” letters \(command.field.page.font?.pointSize ?? 0) pinned \(pinned) sign \(sign.shown) voice \(byVoice)"
            + "\nideas “\(command.offering ? command.row.ideas.map(\.title).joined(separator: " | ") : "")”"
            + "\nopen \(commandOpen) armed \(armed) keys \(hasKeyboard) lent \(command.lent) held \(Hold.on) slim \(command.slim) offered \(offered) button \(command.send.title) ghost “\(command.field.page.ghost)” tools “\(card?.toolNames ?? "")” small “\(glance.title.stringValue) | \(glance.sub.stringValue)” asks “\(ask.action.text.string) | \(ask.reason.stringValue) | \(ask.left.stringValue)” shown “\(command.box.isHidden ? "" : transcript.attributedSubstring(from: NSRange(location: min(anchor ?? 0, transcript.length), length: transcript.length - min(anchor ?? 0, transcript.length))).string)” at \(Int(command.box.contentView.bounds.minY)) talk \(Int(command.box.frame.height)) below \(Int(command.box.below)) sees “\(command.box.isHidden ? "" : command.box.seen)”"
            + "\nhit \(lastHit) tip “\(card === result ? result.close.toolTip ?? "" : command.close.toolTip ?? "")” sign \(sign.shown) at \(Int(sign.position.x)),\(Int(sign.position.y))"
            + "\noffer “\(bid?.line ?? "")” waiting \(waiting) dot \(dot.opacity > 0) all \(Offers.all.map(\.id).joined(separator: ","))"
    }
}

extension Island {
    /// Test runs only: a click in the middle of `what`, brought to the window as macOS brings one. What it lands on is told.
    fileprivate func hit(on what: String) -> String {
        let named: [String: NSView] = ["send": command.send, "words": command.box.text, "field": command.field.page, "result": result.box.text, "title": glance.title, "allow": ask.allow, "deny": ask.deny, "offer": offering.go, "later": offering.close]
        guard let v = what.hasPrefix("pill") ? command.row.pill((Int(what.suffix(1)) ?? 1) - 1) : named[what], !v.isHiddenOrHasHiddenAncestor, let root = panel.contentView else { return "nothing" }
        let b: NSView = (v as? NSTextView)?.enclosingScrollView ?? v, p = b.convert(CGPoint(x: b.bounds.midX, y: b.bounds.midY), to: nil)
        let l = [NSEvent.EventType.leftMouseDown, .leftMouseUp].compactMap {
            NSEvent.mouseEvent(with: $0, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        pressedByTest = true; defer { pressedByTest = false }
        let under = root.hitTest(root.superview?.convert(p, from: nil) ?? p)
        // (A text waits for the button to come up again, so that event has to be there already.)
        if under is NSTextView { NSApp.postEvent(l[1], atStart: false); panel.sendEvent(l[0]) } else { l.forEach(panel.sendEvent) }
        return under.map { String(describing: type(of: $0)) + ($0 === v || $0.isDescendant(of: v) ? "" : " instead, at \(Int(p.x)),\(Int(p.y)) for \(v.convert(v.bounds, to: nil))") } ?? "nothing"
    }
    /// Test runs only: what the island looks like now, drawn into a file without the screen (the stage may be outside it).
    /// Awake for a picture, also when nobody has touched the Mac for a while. Tests only.
    fileprivate func picture(_ path: String, moving: Bool = false) -> Bool {
        let k: CGFloat = 2, size = Island.canvas
        guard let shape = (moving ? shape.presentation()?.path : nil) ?? shape.path, let ctx = CGContext(data: nil, width: Int(size.width * k), height: Int(size.height * k), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.setFillColor(CGColor(srgbRed: 0.55, green: 0.6, blue: 0.66, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: size.width * k, height: size.height * k))
        ctx.scaleBy(x: k, y: k); ctx.translateBy(x: 0, y: size.height); ctx.scaleBy(x: 1, y: -1)       // y down, as in the island
        ctx.addPath(shape); ctx.setFillColor(.black); ctx.fillPath()
        ctx.saveGState(); ctx.addPath(shape); ctx.clip()
        // (The light that runs over a caption is a mask, and those are not drawn into pictures.)
        let lit = [command.doing, working.caption, run.caption].filter(\.on)
        lit.forEach { $0.on = false }; defer { lit.forEach { $0.on = true } }
        if let rep = cardsView.bitmapImageRepForCachingDisplay(in: cardsView.bounds) {
            cardsView.cacheDisplay(in: cardsView.bounds, to: rep)
            let now = moving ? card?.layer?.presentation() : nil
            if let i = rep.cgImage { ctx.saveGState(); ctx.setAlpha(CGFloat(now?.opacity ?? 1)); ctx.translateBy(x: 0, y: size.height + (now?.transform.m42 ?? 0)); ctx.scaleBy(x: 1, y: -1); ctx.draw(i, in: CGRect(origin: .zero, size: size)); ctx.restoreGState() }
        }
        ctx.restoreGState()
        for model in topView.layer?.sublayers ?? [] where !model.isHidden && model.opacity > 0 {
            let l = moving ? model.presentation() ?? model : model
            ctx.saveGState(); ctx.translateBy(x: l.position.x, y: l.position.y); ctx.concatenate(l.affineTransform())
            ctx.translateBy(x: -l.bounds.width * l.anchorPoint.x, y: -l.bounds.height * l.anchorPoint.y); l.render(in: ctx); ctx.restoreGState()
        }
        guard let i = ctx.makeImage(), let png = NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: URL(fileURLWithPath: path))) != nil
    }
}

// MARK: - views

final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// Holds layers only, with y pointing down; clicks go past it.
final class HostView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = CALayer(); wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }           // AppKit turns the layer to match
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
}

final class IslandView: NSView {
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// Buttons, the text field and scrolling text get their own clicks; everything else on the island is one surface.
    override func hitTest(_ p: NSPoint) -> NSView? {
        guard let v = super.hitTest(p) else { return nil }
        if v is IslandButton || v is IdeaPill || v is NSText || v is NSScroller || (v as? NSTextField)?.isEditable == true { return v }
        return self
    }
    /// The window is larger than what can be seen of it, and Claude's own clicks are never meant for the island.
    private func counts(_ e: NSEvent) -> Bool { !madeHere(e) && Island.shared.shows(e) }
    override func mouseDown(with e: NSEvent) { downAt = counts(e) ? nowNs() : 0 }
    override func mouseUp(with e: NSEvent) {
        // Not when the click began before what is on show now.
        if downAt != 0, downAt >= IslandButton.armedAt { Island.shared.clicked() }
        downAt = 0
    }
    private var downAt: UInt64 = 0
    override func rightMouseDown(with e: NSEvent) {
        if counts(e), let m = Island.shared.menu { NSMenu.popUpContextMenu(m, with: e, for: self) }
    }
}

extension Island {
    /// A click on the pet or on the island's empty parts.
    func clicked() {
        switch surfaceNow {
        case .result: replyOrOpen()
        case .offer: openCommand(); endOffer(.alone)        // (it is the first suggestion there, and a “yes” is for it)
        case .rest, .glance, .working, .run: openCommand()
        case .command:
            Senses.typed()          // words that are on show there are theirs to correct now, and only Return sends them
            if commandOpen, hasKeyboard { panel.makeFirstResponder(command.field.page) } else { openCommand() }
        case .question: pet.hop(10)
        }
    }
    var surfaceNow: Surface { current?.s ?? .rest }
}

// MARK: - the names the rest of Claude9 uses

/// The command bar, now part of the island. Any thread, except where it says main thread.
final class Bar {
    static let shared = Bar()
    enum Style { case user, agent, tool, note, error }

    /// Main thread.
    func toggle() { Island.shared.toggleCommand() }
    func show(takeKeyboard: Bool = true) { if takeKeyboard { Island.shared.openCommand() } else { Island.shared.start() } }
    func hide() { Island.shared.closeCommand(); Island.shared.closeResult() }
    var windowNumber: Int { Island.shared.windowNumber }
    var hasKeyboard: Bool { Island.shared.hasKeyboard }
    var hasDraft: Bool { Island.shared.hasDraft }
    func releaseKeyboard() -> Bool { Island.shared.releaseKeyboard() }

    /// Adds text to the conversation. `newline` starts a fresh line first; streamed answer text passes false.
    func append(_ s: String, _ style: Style, newline: Bool = true, progress: Bool = false) {
        guard uiEnabled else { return }
        DispatchQueue.main.async { Island.shared.add(s, style, newline: newline, progress: progress) }
    }
    /// When it ends (`on` false), `text` is the small line under the answer. `from`: the connection that wrote the answer,
    /// when it was not Claude9's own Claude, and whether it can be answered.
    func setRunning(_ on: Bool, _ text: String, from: Int = 0, answers: Bool = true) {
        guard uiEnabled else { return }
        DispatchQueue.main.async { Island.shared.setWorking(on, text, from: from, answers: answers) }
    }
    func nod(_ text: String) {
        guard uiEnabled else { return }
        DispatchQueue.main.async { Island.shared.nod(text) }
    }
    /// What Claude9 says by itself, without Claude (who may be at work on something else meanwhile).
    func tell(_ text: String, _ style: Style = .agent) {
        guard uiEnabled else { return }
        DispatchQueue.main.async { Island.shared.tell(text, style) }
    }
    func yourTurn() {
        guard uiEnabled else { return }
        DispatchQueue.main.async { Island.shared.yourTurn() }
    }
    func fresh() {
        guard uiEnabled else { return }
        DispatchQueue.main.async { Island.shared.fresh() }
    }
    func setStatus(_ text: String) {
        guard uiEnabled else { return }
        DispatchQueue.main.async { Island.shared.setCaption(text) }
    }
}
