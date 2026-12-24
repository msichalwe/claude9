import AppKit
import EventKit
import Network
import QuartzCore

// Widgets about time: clocks and calendars, timers, the sun, the moon and the weather, and small daily habits. Each is
// a card that draws itself (see Gallery.swift).
//
// What has to go on while its card is folded away or closed (a timer, a round of work) is kept as a moment in the
// store. Nothing runs for it in the meantime: there is one wake-up call when it is due (TimeBell).

enum GalleryTime {
    static let items: [GalleryItem] = {
        // (Should `wake` not have been called, this is late, but better than never. Only the app itself: other processes
        // of Claude9 read this list too.)
        if uiEnabled { DispatchQueue.main.async { wake() } }
        return list
    }()
    private static let list: [GalleryItem] = [
        GalleryItem(name: "clock", title: "Clock", symbol: "clock", about: "The time, on a round face or in large digits.",
                    words: ["what time is it", "what s the time", "whats the time", "current time", "time now", "uhrzeit", "wie spät ist es", "quelle heure est il", "qué hora es", "que horas são"],
                    takes: ["style": "analogue (default) or digital", "city": "the time in that city instead of here"], make: { TimeClock($0) }),
        GalleryItem(name: "world-clock", title: "World clock", symbol: "globe", about: "Other cities: their time, and whether it is day there.",
                    words: ["world clocks", "world time", "time zones", "time zone", "timezones", "time difference", "weltuhr", "zeitzonen", "horloge mondiale", "reloj mundial"],
                    takes: ["cities": "list of city names, e.g. [\"Tokyo\", \"New York\"]; default: the person's own list"], make: { TimeWorld($0) }),
        GalleryItem(name: "month", title: "Calendar", symbol: "calendar", about: "The month as a calendar, with today marked.",
                    words: ["what day is it", "what is the date", "what s the date", "today s date", "date today", "kalender", "monatskalender", "calendrier", "calendario", "calendário"],
                    takes: ["month": "another month, e.g. 2027-03"], make: { TimeMonthBody($0) }),
        GalleryItem(name: "countdown", title: "Countdown", symbol: "hourglass", about: "How many days until a date that matters to you.",
                    words: ["days until", "days till", "days left until", "days to go", "count the days", "tage bis", "jours avant", "compte à rebours", "cuenta atrás", "contagem regressiva"],
                    takes: ["date": "the day, e.g. 2027-03-14", "label": "what happens then"], make: { TimeCountdown($0) }),
        GalleryItem(name: "sun", title: "Sun", symbol: "sun.max", about: "Sunrise, sunset and the length of today.",
                    words: ["sunrise", "sunset", "daylight", "day length", "sonnenaufgang", "sonnenuntergang", "lever du soleil", "coucher du soleil", "amanecer", "atardecer"],
                    takes: ["city": "another city; default: where the person is, judged by the time zone"], make: { TimeSunBody($0) }),
        GalleryItem(name: "moon", title: "Moon", symbol: "moon", about: "The moon tonight, and when it is full or new.",
                    words: ["moon phase", "full moon", "new moon", "mond", "mondphase", "vollmond", "pleine lune", "luna llena", "fase lunar", "lua cheia"],
                    make: { TimeMoonBody($0) }),
        GalleryItem(name: "next-event", title: "Next event", symbol: "calendar.badge.clock", about: "What is next in your calendar, and how soon.",
                    words: ["next meeting", "next appointment", "upcoming meeting", "upcoming events", "join meeting", "join the meeting", "join my meeting", "nächster termin", "prochain rendez vous", "próxima cita"], make: { TimeNext($0) }),
        GalleryItem(name: "agenda", title: "Agenda", symbol: "list.bullet.below.rectangle", about: "Today’s events, one after the other.",
                    words: ["my schedule", "schedule today", "today s schedule", "events today", "today s events", "meetings today", "today s meetings", "my day look like", "termine heute", "tagesplan"], make: { TimeAgenda($0) }),
        GalleryItem(name: "reminders", title: "Reminders", symbol: "list.bullet", about: "Your open reminders. A press ticks one off.",
                    words: ["my reminders", "reminders today", "what s due", "whats due", "due today", "erinnerungen", "rappels", "recordatorios", "lembretes", "promemoria"], make: { TimeTodos($0) }),
        GalleryItem(name: "weather", title: "Weather", symbol: "cloud.sun", about: "The weather now, in the next hours and days.",
                    words: ["weather forecast", "temperature outside", "wettervorhersage", "will it rain", "is it raining", "wetter", "météo", "meteo", "qué tiempo hace", "previsão do tempo"],
                    takes: ["city": "another place; default: where the person is, judged by the time zone"], make: { TimeWeather($0) }),
        // ("seconds" is read as well, but not offered: Gallery.show takes that word for how long a card stays.)
        GalleryItem(name: "timer", title: "Timer", symbol: "timer", about: "Counts down and rings, even when it is folded away.",
                    words: ["timers", "set a timer", "countdown timer", "kitchen timer", "egg timer", "eieruhr", "küchenwecker", "minuteur", "minuterie", "temporizador"],
                    takes: ["minutes": "how long, up to 1440, also like 1:30 or 90 s; it starts at once", "label": "what it is for; the same label again sets that timer anew"], make: { TimeTimerBody($0) }),
        GalleryItem(name: "stopwatch", title: "Stopwatch", symbol: "stopwatch", about: "Measures how long something takes, with laps.",
                    words: ["stop watch", "lap timer", "lap times", "chronometer", "stoppuhr", "chronomètre", "chronometre", "cronómetro", "cronometro"], make: { TimeStopwatch($0) }),
        GalleryItem(name: "pomodoro", title: "Pomodoro", symbol: "circle.dashed", about: "25 minutes of work, 5 of rest, in rounds of four.",
                    words: ["pomodoro timer", "focus timer", "focus session", "work timer", "tomato timer", "fokus timer"],
                    takes: ["work": "minutes of work (25)", "break": "minutes of rest (5)"], make: { TimePomodoro($0) }),
        GalleryItem(name: "eye-break", title: "Eye break", symbol: "eye", about: "Every 20 minutes: look far away for 20 seconds.",
                    words: ["eye breaks", "20 20 20", "rest my eyes", "eye strain", "eye rest", "screen break", "tired eyes", "augenpause", "bildschirmpause", "pause des yeux"], make: { TimeEyes($0) }),
        GalleryItem(name: "breathing", title: "Breathing", symbol: "wind", about: "A calm circle to breathe with.",
                    words: ["breathing exercise", "breathe", "deep breath", "deep breaths", "4 7 8", "calm me down", "help me calm down", "atemübung", "respiration guidée", "respirar"],
                    takes: ["pattern": "\"4-7-8\" (default), \"box\", or seconds to breathe in, hold and out, e.g. \"5-0-5\""], make: { TimeBreath($0) }),
        GalleryItem(name: "water", title: "Water", symbol: "drop", about: "The glasses of water you drank today, towards a goal.",
                    words: ["drink water", "water tracker", "hydration", "hydrate", "stay hydrated", "wasser trinken", "boire de l eau", "beber agua", "tomar agua", "beber água"],
                    takes: ["goal": "glasses a day (8)"], make: { TimeWater($0) }),
        GalleryItem(name: "habits", title: "Habits", symbol: "checkmark.circle", about: "A few habits, their last seven days and your streak.",
                    words: ["habit", "habit tracker", "my streak", "habit streak", "gewohnheiten", "habitudes", "hábitos", "abitudini"],
                    takes: ["habits": "names to add when they are not on the list yet"], make: { TimeHabits($0) }),
    ]

    /// Once after the start of Claude9, on the main thread: a timer or a round of work that was running then goes on, and
    /// still rings.
    static func wake() { TimeTimers.arm(); TimePomodoro.arm() }
}

// MARK: - small helpers

private func white(_ a: CGFloat) -> NSColor { CardLook.white(a) }
/// Dark letters on the orange, as on the island's buttons.
private let onAccent = NSColor(srgbRed: 0.13, green: 0.05, blue: 0.03, alpha: 1)

/// Dates, times and spans as the person writes them. Any thread.
private enum TimeText {
    private static let lock = NSLock()
    private static var made: [String: DateFormatter] = [:]
    /// A date in Arabic or Hebrew in the middle of an English line keeps its order to itself.
    static func apart(_ s: String) -> String { Locale.current.language.characterDirection == .rightToLeft ? "\u{2068}" + s + "\u{2069}" : s }
    static func text(_ d: Date, _ template: String, _ zone: TimeZone = .current) -> String {
        let l = Locale.current, key = "\(template)|\(zone.identifier)|\(l.identifier)|\(l.hourCycle.rawValue)"
        lock.lock(); defer { lock.unlock() }
        if let f = made[key] { return apart(f.string(from: d)) }
        if made.count > 90 { made = [:] }
        let f = DateFormatter()
        f.timeZone = zone
        // The months here are the ones that most of the world shares, also where macOS counts in others.
        if ![.gregorian, .buddhist, .japanese, .republicOfChina].contains(l.calendar.identifier) { f.calendar = Calendar(identifier: .gregorian) }
        if template == "clock" { f.timeStyle = .short; f.dateStyle = .none } else { f.setLocalizedDateFormatFromTemplate(template) }
        // English of one country with the region of another: macOS then writes "24 December 2026" but "Dec 24". Here the
        // region's order holds for all.
        if let p = f.dateFormat, p.contains("M d"), let full = DateFormatter.dateFormat(fromTemplate: "dMMMMy", options: 0, locale: l), let d = full.firstIndex(of: "d"), let m = full.firstIndex(of: "M"), d < m {
            f.dateFormat = p.replacingOccurrences(of: "(M+) (d+)", with: "$2 $1", options: .regularExpression)
        }
        made[key] = f
        return apart(f.string(from: d))
    }
    /// "14:30" or "2:30 PM".
    static func clock(_ d: Date, _ zone: TimeZone = .current) -> String { text(d, "clock", zone) }

    /// "2 hr 5 min". Never more than two units, and rounded to the second of them: else "4 days, 0 hr" would come out.
    static func span(_ seconds: Double, _ units: Set<Duration.UnitsFormatStyle.Unit> = [.days, .hours, .minutes], wide: Bool = false) -> String {
        let s = seconds.isFinite ? min(max(seconds, 0), 1e10) : 0
        let sizes = ([(.days, 86_400), (.hours, 3600), (.minutes, 60), (.seconds, 1)] as [(Duration.UnitsFormatStyle.Unit, Double)]).filter { units.contains($0.0) }.map(\.1)
        let fine = sizes.isEmpty ? 1 : sizes[min((sizes.firstIndex { s >= $0 } ?? sizes.count) + 1, sizes.count - 1)]
        return apart(Duration.seconds((s / fine).rounded() * fine).formatted(.units(allowed: units, width: wide ? .wide : .condensedAbbreviated, maximumUnitCount: 2)))
    }
    /// For people: whole minutes, rounded up as a countdown is, and seconds only in the last minute.
    static func left(_ seconds: Double) -> String { seconds < 59.5 ? span(max(seconds, 0), [.seconds]) : span((seconds / 60).rounded(.up) * 60) }
    static func number(_ n: Int) -> String { n.formatted(.number) }
    static func percent(_ share: Double) -> String { apart(share.formatted(.percent.precision(.fractionLength(0)))) }

    /// A number with its unit on one line: digits large, words small and dimmer.
    static func big(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight = .semibold, small: CGFloat? = nil, ink: NSColor = .white, dim: CGFloat = 0.6) -> NSAttributedString {
        let out = NSMutableAttributedString(), c = Array(s), tight: Set<Character> = [":", ".", ",", "'", "’", "/", "\u{202F}", "\u{A0}"]
        func digit(_ i: Int) -> Bool { c.indices.contains(i) && c[i].isNumber }
        for i in c.indices {
            let large = digit(i) || c[i] == "−" || c[i] == "-" || c[i] == "°" || (tight.contains(c[i]) && digit(i - 1) && digit(i + 1))
            out.append(NSAttributedString(string: String(c[i]), attributes: large
                ? [.font: CardLook.digits(size, weight), .foregroundColor: ink, .kern: size > 24 ? -size * 0.012 : 0]
                : [.font: islandFont(small ?? max((size * 0.5).rounded(), 11), .medium), .foregroundColor: ink.withAlphaComponent(ink.alphaComponent * dim)]))
        }
        return out
    }
}

private extension NSTextField {
    /// Puts a label so that its letters begin at `x` (or end at `x + w`, or stand in the middle) on the line `y`. Its frame
    /// keeps 2 points free at each side.
    func stand(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ side: NSTextAlignment = .left) {
        let w = max(w, 0), n = side == .left ? w : min(need, w), at = side == .right ? x + w - n : side == .center ? x + ((w - n) / 2).rounded() : x
        frame = NSRect(x: at - 2, y: 0, width: n + 4, height: ceil(intrinsicContentSize.height))
        frame.origin.y = y - firstBaselineOffsetFromTop
    }
    /// Several lines, whose letters begin at `x` and whose top is `y`. Says how tall they are.
    @discardableResult func flow(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat) -> CGFloat {
        let h = fitHeight(self, w + 4)
        frame = NSRect(x: x - 2, y: y, width: w + 4, height: h)
        return h
    }
    /// The width its words need.
    var need: CGFloat { stringValue.isEmpty ? 0 : ceil(attributedStringValue.size().width) + 1 }
}

/// What somebody has typed, in a sentence: shortened, but with no space before the dots, so that they never stand alone in a line.
private func quoted(_ s: String, _ most: Int = 30) -> String {
    let t = clean(s, most).trimmingCharacters(in: .whitespaces)
    return "“" + (t.hasSuffix("…") ? t.dropLast().trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-–(")) + "…" : t) + "”"
}
/// The digits of every script as the ones that are looked for here, and the wide marks between them: "٢٠٢٧" is 2027, "１：３０"
/// is 1:30. All other words stay as they were written. (Whoever reads a number out of a text begins with this: Swift's Int and
/// Double know only 0 to 9, but \d and isNumber know them all.)
private func western(_ s: String) -> String {
    guard !s.utf8.allSatisfy({ $0 < 128 }) else { return s }
    let marks: [Character: String] = ["：": ":", "．": ".", "／": "/", "－": "-", "٫": "."]
    var out = "", digit = false
    for c in s {
        if c.unicodeScalars.count == 1, c.unicodeScalars.first?.properties.generalCategory == .decimalNumber, let n = c.wholeNumberValue { out += "\(n)"; digit = true; continue }
        if digit, let m = marks[c] { out += m } else { out.append(c) }
        digit = false
    }
    return out
}
/// The commas of every script as one: "東京、大阪" are two.
private func commas(_ s: String) -> String { String(s.map { "、，،".contains($0) ? "," : "；؛".contains($0) ? ";" : $0 }) }

/// For attributed text that can be too long: it ends with "…" (the label's own setting counts only for plain text).
private let shortened: NSParagraphStyle = { let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail; return p }()
private func plainLabel() -> NSTextField { islandLabel(13) }
/// One full stop is enough behind "5:00 p.m." or "20 Min.".
private func stops(_ s: String) -> String { s.replacingOccurrences(of: #"(?<!\.)\.\.(?!\.)"#, with: ".", options: .regularExpression) }

/// What the widgets here share. Their beat runs only while the card is on show.
private class TimeBody: GalleryBody {
    private var timer: Timer?, again: (() -> Void)?, watches: [(NotificationCenter, NSObjectProtocol)] = []
    private let shift: Double               // tests only: as if it were another moment
    var now: Date { shift == 0 ? Date() : Date().addingTimeInterval(shift) }

    override init(_ args: [String: Any] = [:]) {
        shift = testMode ? (args["now"] as? String).flatMap { ISO8601DateFormatter().date(from: $0)?.timeIntervalSinceNow } ?? 0 : 0
        super.init(args)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    // What Claude passes, read forgivingly.
    func words(_ keys: String...) -> String? {
        keys.lazy.compactMap { k in (self.args[k] as? String).map { clean($0, 80).trimmingCharacters(in: .whitespaces) } }.first { !$0.isEmpty }
    }
    func number(_ keys: String...) -> Double? {
        keys.lazy.compactMap { k in num(self.args[k]) ?? (self.args[k] as? String).flatMap { Double(western($0).trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) } }.first { $0.isFinite }
    }

    /// A length in seconds: so many `unit`s, or in words. 5, "5", "5 min" and "1:30" are all understood.
    func seconds(_ unit: Double, _ keys: String...) -> Double? {
        keys.lazy.compactMap { k in self.number(k).map { $0 * unit } ?? self.words(k).flatMap(TimeTimers.read)?.seconds }.first
    }

    /// What a card says, for Copy and VoiceOver. One full stop is enough behind "5:00 p.m." or "20 Min.".
    final override var said: String { stops(tells) }
    var tells: String { "" }
    /// With the sentence under it, when there is one: they get all that can be seen.
    func with(_ note: String, _ s: String) -> String { [s, note].filter { !$0.isEmpty }.joined(separator: "\n") }

    /// The card has come on show, or is no longer there to be seen.
    func arrive() {}
    func rest() {}
    /// The Mac was asleep, or its clock or time zone was set. Its timers do not notice that by themselves.
    func woke() { again?() }
    override func live(_ on: Bool) {
        let was = isOn
        super.live(on)
        guard isOn != was else { return }
        unwatch()
        guard on else { quiet(); rest(); return }
        for (c, n) in [(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification), (.default, .NSSystemClockDidChange), (.default, .NSSystemTimeZoneDidChange)] as [(NotificationCenter, Notification.Name)] {
            watches.append((c, c.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.woke() }))
        }
        arrive()
    }
    private func unwatch() { for (c, o) in watches { c.removeObserver(o) }; watches = [] }
    deinit { unwatch() }

    /// Calls `f` now and then at every full `s` seconds after `origin`.
    func beat(_ s: Double, from origin: Date = Date(timeIntervalSinceReferenceDate: 0), _ f: @escaping () -> Void) {
        timer?.invalidate()
        again = { [weak self] in if let self, self.isOn { self.beat(s, from: origin, f) } }
        guard s >= 0.2 else {
            let t = Timer(timeInterval: s, repeats: true) { [weak self] _ in if let self, self.isOn { f() } }
            RunLoop.main.add(t, forMode: .common); timer = t
            f(); return
        }
        // A moment after the full second (or minute): what is read then belongs to the new one.
        let gone = Date().timeIntervalSince(origin)
        let t = Timer(fire: origin.addingTimeInterval((floor(gone / s) + 1) * s + 0.015), interval: 0, repeats: false) { [weak self] _ in
            guard let self, self.isOn else { return }
            self.beat(s, from: origin, f)
        }
        RunLoop.main.add(t, forMode: .common); timer = t
        f()
    }
    func quiet() { timer?.invalidate(); timer = nil; again = nil }

    /// To the top of the stack, also when it was folded away. (To show a card that is there already would not move it: this
    /// is the way of the base's own timer, which rings once with it.) False: there is no card, or it is just being closed.
    @discardableResult func rise() -> Bool { guard let c = superview as? WidgetCard else { return false }; c.onTimeUp(); return isOn }

    /// The base keeps the card for as long as this takes, on another thread: a view must not go away there.
    override func fetch() throws -> Any? { stay(); return nil }
    func stay() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { withExtendedLifetime(self) {} } }

    /// Some symbols and rows stand out of the column a little, so that what is drawn in them is in line with the words.
    /// AppKit looks for nothing out there: they are asked for at the edge, and count when the point is really theirs.
    override func hitTest(_ p: NSPoint) -> NSView? {
        if let v = super.hitTest(p) { return v }
        guard let up = superview, !isHidden, frame.insetBy(dx: -9, dy: -9).contains(p) else { return nil }
        let q = convert(p, from: up), edge = NSPoint(x: min(max(q.x, 0.5), bounds.width - 0.5), y: min(max(q.y, 0.5), bounds.height - 0.5))
        guard let v = super.hitTest(convert(edge, to: up)), v !== self, v.bounds.contains(v.convert(p, from: up)) else { return nil }
        return v
    }
}

/// A part of a card that the person can press. Claude9's own pointer cannot.
private class TimeKey: NSView, WidgetHand {
    var action: (() -> Void)?
    var name = ""
    private(set) var hot = false, down = false
    /// It looks different now: the pointer has come or gone, or it is being pressed.
    func light() { needsDisplay = true }
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func hitTest(_ p: NSPoint) -> NSView? { action != nil && super.hitTest(p) != nil ? self : nil }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseEntered(with e: NSEvent) { hot = true; light() }
    override func mouseExited(with e: NSEvent) { hot = false; light() }
    override func viewDidHide() { hot = false; down = false; light() }
    override func mouseDown(with e: NSEvent) { down = programBehind(e) != "Claude9"; light() }
    override func mouseDragged(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) {
        let go = down && bounds.contains(convert(e.locationInWindow, from: nil))
        down = false; light()
        if go { action?() }
    }
    override func isAccessibilityElement() -> Bool { action != nil }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { name }
    override func accessibilityPerformPress() -> Bool { guard let action, !isHiddenOrHasHiddenAncestor else { return false }; action(); return true }
}

/// A small button that is only a symbol, like the ones at the top of the card.
private final class TimeIcon: TimeKey {
    var symbol: String { didSet { if symbol != oldValue { needsDisplay = true } } }
    private let size: CGFloat
    init(_ symbol: String, _ name: String, _ size: CGFloat = 11.5, _ action: @escaping () -> Void = {}) {
        self.symbol = symbol; self.size = size
        super.init(frame: .zero)
        self.name = name; toolTip = name; self.action = action
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func draw(_ dirty: NSRect) {
        if hot || down { white(down ? 0.24 : 0.14).setFill(); NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill() }
        guard let i = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .semibold)) else { return }
        CardLook.symbol(i, hot ? .white : CardLook.solid(0.62), in: bounds)
    }
}

/// Two or three choices beside each other, one of them taken.
private final class TimeChoice: NSView {
    private final class Part: TimeKey {
        var on = false { didSet { if on != oldValue { needsDisplay = true } } }
        override func draw(_ dirty: NSRect) {
            if on || hot { white(down ? 0.26 : on ? 0.19 : 0.08).setFill(); NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill() }
            let s = NSAttributedString(string: name, attributes: [.font: islandFont(12, on ? .semibold : .medium), .foregroundColor: white(on ? 1 : 0.62)]), z = s.size()
            s.draw(at: NSPoint(x: bounds.midX - z.width / 2, y: bounds.midY - z.height / 2))
        }
        override func accessibilityRole() -> NSAccessibility.Role? { .radioButton }
        override func accessibilityValue() -> Any? { on ? 1 : 0 }
    }
    private let parts: [Part]
    var onPick: (Int) -> Void = { _ in }
    var picked = 0 { didSet { for (i, p) in parts.enumerated() { p.on = i == picked } } }
    override var isFlipped: Bool { true }
    init(_ names: [String]) {
        parts = names.map { n in let p = Part(frame: .zero); p.name = n; return p }
        super.init(frame: .zero)
        wantsLayer = true; layer?.backgroundColor = white(0.08).cgColor
        for (i, p) in parts.enumerated() { p.on = i == 0; p.action = { [weak self] in self?.picked = i; self?.onPick(i) }; addSubview(p) }
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
        let w = (bounds.width - 4) / CGFloat(parts.count)
        for (i, p) in parts.enumerated() { p.frame = NSRect(x: 2 + w * CGFloat(i), y: 2, width: w, height: bounds.height - 4) }
    }
}

// MARK: - places

/// A city: where it is, and the clock it goes by. Nobody is ever asked where they are: the time zone names a city.
private struct TimePlace: Codable, Equatable {
    var name: String, zone: String, lat: Double, lon: Double
    var clock: TimeZone { TimeZone(identifier: zone) ?? .current }
    /// Its name as the person's language has it, where macOS knows one: it does for the main city of each time zone.
    var shown: String {
        guard TimePlace.plain(TimePlace.last(zone)) == TimePlace.plain(name) else { return name }
        let f = DateFormatter(); f.timeZone = clock; f.dateFormat = "VVV"
        let s = f.string(from: Date())
        return s.isEmpty || s.contains("GMT") ? name : s.replacingOccurrences(of: "\u{AD}", with: "")       // ("Reyk-ja-vík" can come with hidden hyphens)
    }

    // Country, names (the first is the one shown; "=NY" is the state), time zone (when it has another last part than the
    // name), place.
    private static let table = """
    CI Abidjan;Africa;5.35;-4.02|GH Accra;Africa;5.6;-0.19|ET Addis Ababa;Africa;9.01;38.75|DZ Algiers,Alger,Algier;Africa;36.75;3.06|CD Kinshasa;Africa;-4.32;15.31|CD Lubumbashi;Africa;-11.66;27.48
    EG Cairo,Kairo,Le Caire;Africa;30.04;31.24|MA Casablanca;Africa;33.57;-7.59|MA Marrakesh,Marrakech;Africa/Casablanca;31.63;-7.99|SN Dakar;Africa;14.72;-17.47|TZ Dar es Salaam;Africa;-6.79;39.21
    BW Gaborone;Africa;-24.65;25.91|ZW Harare;Africa;-17.83;31.05|ZW Bulawayo;Africa/Harare;-20.15;28.58|ZA Johannesburg,Joburg;Africa;-26.2;28.05|ZA Cape Town,Kapstadt;Africa/Johannesburg;-33.92;18.42|ZA Durban;Africa/Johannesburg;-29.86;31.02|ZA Pretoria;Africa/Johannesburg;-25.75;28.19
    UG Kampala;Africa;0.35;32.58|SD Khartoum,Khartum;Africa;15.5;32.56|RW Kigali;Africa;-1.95;30.06|NG Lagos;Africa;6.52;3.38|NG Abuja;Africa/Lagos;9.06;7.49|AO Luanda;Africa;-8.84;13.23
    ZM Lusaka;Africa;-15.39;28.32|ZM Livingstone;Africa/Lusaka;-17.85;25.86|ZM Kitwe;Africa/Lusaka;-12.8;28.21|ZM Ndola;Africa/Lusaka;-12.97;28.64|MZ Maputo;Africa;-25.97;32.57|MW Lilongwe;Africa/Blantyre;-13.96;33.79|MW Blantyre;Africa;-15.79;35.0
    KE Nairobi;Africa;-1.29;36.82|KE Mombasa;Africa/Nairobi;-4.04;39.67|NA Windhoek;Africa;-22.56;17.08|TN Tunis;Africa;36.81;10.18|LY Tripoli;Africa;32.89;13.19|CM Douala;Africa;4.05;9.7|MU Port Louis,Mauritius;Indian/Mauritius;-20.16;57.5|MG Antananarivo;Indian;-18.88;47.51
    NL Amsterdam;Europe;52.37;4.9|GR Athens,Athen,Athina;Europe;37.98;23.73|RS Belgrade,Beograd,Belgrad;Europe;44.79;20.45|DE Berlin;Europe;52.52;13.4|DE Munich,München;Europe/Berlin;48.14;11.58|DE Hamburg;Europe/Berlin;53.55;9.99|DE Frankfurt,Frankfurt am Main;Europe/Berlin;50.11;8.68|DE Cologne,Köln;Europe/Berlin;50.94;6.96
    DE Stuttgart;Europe/Berlin;48.78;9.18|DE Düsseldorf;Europe/Berlin;51.23;6.78|DE Leipzig;Europe/Berlin;51.34;12.37|DE Dresden;Europe/Berlin;51.05;13.74|DE Hanover,Hannover;Europe/Berlin;52.37;9.73|DE Nuremberg,Nürnberg;Europe/Berlin;49.45;11.08|DE Bremen;Europe/Berlin;53.08;8.8
    SK Bratislava;Europe;48.15;17.11|BE Brussels,Bruxelles,Brüssel;Europe;50.85;4.35|RO Bucharest,București,Bukarest;Europe;44.43;26.1|HU Budapest;Europe;47.5;19.04|DK Copenhagen,København,Kopenhagen;Europe;55.68;12.57|IE Dublin;Europe;53.35;-6.26|FI Helsinki;Europe;60.17;24.94
    TR Istanbul;Europe;41.01;28.98|TR Ankara;Europe/Istanbul;39.93;32.86|UA Kyiv,Kiev,Kiew;Europe;50.45;30.52|PT Lisbon,Lisboa,Lissabon;Europe;38.72;-9.14|PT Porto;Europe/Lisbon;41.15;-8.61|SI Ljubljana;Europe;46.06;14.51|GB London,Londres;Europe;51.51;-0.13|GB Edinburgh;Europe/London;55.95;-3.19|GB Manchester;Europe/London;53.48;-2.24
    LU Luxembourg,Luxemburg;Europe;49.61;6.13|ES Madrid;Europe;40.42;-3.7|ES Barcelona;Europe/Madrid;41.39;2.17|ES Valencia;Europe/Madrid;39.47;-0.38|ES Seville,Sevilla;Europe/Madrid;37.39;-5.98|ES Palma,Mallorca;Europe/Madrid;39.57;2.65|MT Valletta,Malta;Europe/Malta;35.9;14.51|BY Minsk;Europe;53.9;27.57|RU Moscow,Moskau,Moskva;Europe;55.76;37.62|RU Saint Petersburg,St Petersburg;Europe/Moscow;59.93;30.34
    NO Oslo;Europe;59.91;10.75|NO Bergen;Europe/Oslo;60.39;5.32|NO Tromsø;Europe/Oslo;69.65;18.96|FR Paris;Europe;48.86;2.35|FR Lyon;Europe/Paris;45.76;4.84|FR Marseille;Europe/Paris;43.3;5.37|FR Nice;Europe/Paris;43.7;7.27|CZ Prague,Praha,Prag;Europe;50.08;14.44|LV Riga;Europe;56.95;24.11
    IT Rome,Roma,Rom;Europe;41.9;12.5|IT Milan,Milano,Mailand;Europe/Rome;45.46;9.19|IT Naples,Napoli,Neapel;Europe/Rome;40.85;14.27|IT Venice,Venezia,Venedig;Europe/Rome;45.44;12.32|IT Florence,Firenze,Florenz;Europe/Rome;43.77;11.26|BA Sarajevo;Europe;43.86;18.41|BG Sofia;Europe;42.7;23.32|SE Stockholm;Europe;59.33;18.07|SE Gothenburg,Göteborg;Europe/Stockholm;57.71;11.97
    EE Tallinn;Europe;59.44;24.75|AL Tirana,Tirane;Europe/Tirane;41.33;19.82|AT Vienna,Wien;Europe;48.21;16.37|AT Salzburg;Europe/Vienna;47.81;13.04|LT Vilnius;Europe;54.69;25.28|PL Warsaw,Warszawa,Warschau;Europe;52.23;21.01|PL Kraków,Krakau;Europe/Warsaw;50.06;19.94|HR Zagreb;Europe;45.81;15.98|CH Zurich,Zürich;Europe;47.38;8.54|CH Geneva,Genève,Genf;Europe/Zurich;46.2;6.14|CH Bern;Europe/Zurich;46.95;7.45|CH Basel;Europe/Zurich;47.56;7.59
    IS Reykjavik,Reykjavík;Atlantic;64.15;-21.94|PT Azores,Ponta Delgada;Atlantic;37.74;-25.68|ES Las Palmas,Canary Islands,Gran Canaria,Tenerife;Atlantic/Canary;28.12;-15.43|MD Chișinău,Chisinau;Europe/Chisinau;47.01;28.86|MK Skopje;Europe;42.0;21.43|ME Podgorica;Europe;42.44;19.26|MC Monaco;Europe;43.73;7.42
    AE Dubai;Asia;25.2;55.27|AE Abu Dhabi;Asia/Dubai;24.45;54.38|JO Amman;Asia;31.95;35.93|IQ Baghdad;Asia;33.31;44.37|AZ Baku;Asia;40.41;49.87|TH Bangkok;Asia;13.76;100.5|TH Phuket;Asia/Bangkok;7.88;98.39|LB Beirut;Asia;33.89;35.5|LK Colombo;Asia;6.93;79.86|SY Damascus;Asia;33.51;36.28|BD Dhaka;Asia;23.81;90.41
    VN Ho Chi Minh City,Ho Chi Minh,Saigon;Asia/Ho_Chi_Minh;10.82;106.63|VN Hanoi;Asia/Ho_Chi_Minh;21.03;105.85|HK Hong Kong;Asia;22.32;114.17|ID Jakarta;Asia;-6.21;106.85|ID Bali,Denpasar;Asia/Makassar;-8.65;115.22|IL Jerusalem;Asia;31.77;35.21|IL Tel Aviv;Asia/Jerusalem;32.09;34.78|AF Kabul;Asia;34.56;69.21
    PK Karachi;Asia;24.86;67.01|PK Lahore;Asia/Karachi;31.55;74.34|PK Islamabad;Asia/Karachi;33.68;73.05|NP Kathmandu;Asia;27.72;85.32|IN New Delhi,Delhi;Asia/Kolkata;28.61;77.21|IN Mumbai,Bombay;Asia/Kolkata;19.08;72.88|IN Kolkata,Calcutta,Kalkutta;Asia;22.57;88.36|IN Bengaluru,Bangalore;Asia/Kolkata;12.97;77.59|IN Chennai,Madras;Asia/Kolkata;13.08;80.27|IN Hyderabad;Asia/Kolkata;17.39;78.49|IN Pune;Asia/Kolkata;18.52;73.86
    MY Kuala Lumpur,KL;Asia;3.14;101.69|KW Kuwait City,Kuwait;Asia/Kuwait;29.38;47.99|PH Manila;Asia;14.6;120.98|OM Muscat;Asia;23.59;58.41|CY Nicosia;Asia;35.19;33.38|KH Phnom Penh;Asia;11.56;104.92|QA Doha;Asia/Qatar;25.29;51.53|MM Yangon,Rangoon;Asia;16.87;96.2|SA Riyadh,Riad;Asia;24.71;46.68|SA Jeddah;Asia/Riyadh;21.49;39.19|SA Mecca,Makkah,Mekka;Asia/Riyadh;21.39;39.86
    KR Seoul;Asia;37.57;126.98|KR Busan;Asia/Seoul;35.18;129.08|CN Beijing,Peking;Asia/Shanghai;39.9;116.41|CN Shanghai;Asia;31.23;121.47|CN Shenzhen;Asia/Shanghai;22.54;114.06|CN Guangzhou;Asia/Shanghai;23.13;113.26|SG Singapore,Singapur;Asia;1.35;103.82|TW Taipei;Asia;25.03;121.57|UZ Tashkent;Asia;41.3;69.24|GE Tbilisi,Tiflis;Asia;41.72;44.79|IR Tehran,Teheran;Asia;35.69;51.39
    JP Tokyo,Tokio;Asia;35.68;139.69|JP Osaka;Asia/Tokyo;34.69;135.5|JP Kyoto;Asia/Tokyo;35.01;135.77|JP Sapporo;Asia/Tokyo;43.06;141.35|AM Yerevan;Asia;40.18;44.51|KZ Almaty;Asia;43.24;76.89|MN Ulaanbaatar;Asia;47.89;106.91|MO Macau;Asia;22.2;113.54|BH Manama,Bahrain;Asia/Bahrain;26.23;50.59|LA Vientiane;Asia;17.98;102.63|MV Malé,Maldives;Indian/Maldives;4.18;73.51
    RU Yekaterinburg;Asia;56.84;60.61|RU Omsk;Asia;54.99;73.37|RU Novosibirsk;Asia;55.03;82.92|RU Krasnoyarsk;Asia;56.01;92.85|RU Irkutsk;Asia;52.29;104.3|RU Vladivostok;Asia;43.12;131.89|RU Samara;Europe;53.2;50.15|RU Kaliningrad;Europe;54.71;20.51
    US New York,New York City,NYC,Manhattan,Brooklyn,=NY;America;40.71;-74.01|US Washington,Washington DC,Washington D.C.,=DC;America/New_York;38.91;-77.04|US Boston,=MA;America/New_York;42.36;-71.06|US Miami,=FL;America/New_York;25.76;-80.19|US Atlanta,=GA;America/New_York;33.75;-84.39|US Philadelphia,=PA;America/New_York;39.95;-75.17|US Orlando,=FL;America/New_York;28.54;-81.38|US Detroit,=MI;America;42.33;-83.05
    US Chicago,=IL;America;41.88;-87.63|US Houston,=TX;America/Chicago;29.76;-95.37|US Dallas,=TX;America/Chicago;32.78;-96.8|US Austin,=TX;America/Chicago;30.27;-97.74|US New Orleans,=LA;America/Chicago;29.95;-90.07|US Minneapolis,=MN;America/Chicago;44.98;-93.27|US Denver,=CO;America;39.74;-104.99|US Salt Lake City,=UT;America/Denver;40.76;-111.89|US Phoenix,=AZ;America;33.45;-112.07|US Indianapolis,=IN;America/Indiana/Indianapolis;39.77;-86.16
    US Los Angeles,LA,=CA;America;34.05;-118.24|US San Francisco,SF,=CA;America/Los_Angeles;37.77;-122.42|US Seattle,=WA;America/Los_Angeles;47.61;-122.33|US San Diego,=CA;America/Los_Angeles;32.72;-117.16|US Las Vegas,=NV;America/Los_Angeles;36.17;-115.14|US Portland,=OR;America/Los_Angeles;45.52;-122.68|US San Jose,=CA;America/Los_Angeles;37.34;-121.89|US Anchorage,=AK;America;61.22;-149.9|US Honolulu,Hawaii,=HI;Pacific;21.31;-157.86|US Juneau,=AK;America;58.3;-134.42|US Boise,=ID;America;43.62;-116.2|US Louisville,=KY;America/Kentucky/Louisville;38.25;-85.76|PR San Juan;America/Puerto_Rico;18.47;-66.11
    CA Toronto;America;43.65;-79.38|CA Montréal;America/Toronto;45.5;-73.57|CA Ottawa;America/Toronto;45.42;-75.7|CA Vancouver;America;49.28;-123.12|CA Calgary;America/Edmonton;51.05;-114.07|CA Edmonton;America;53.55;-113.49|CA Winnipeg;America;49.9;-97.14|CA Regina;America;50.45;-104.62|CA Halifax;America;44.65;-63.58|CA St. John's;America/St_Johns;47.56;-52.71
    MX Mexico City,CDMX,Ciudad de México,Mexiko-Stadt;America;19.43;-99.13|MX Cancún;America/Cancun;21.16;-86.85|MX Tijuana;America;32.51;-117.04|MX Monterrey;America;25.69;-100.32|GT Guatemala City,Guatemala;America/Guatemala;14.63;-90.51|CR San José;America/Costa_Rica;9.93;-84.08|PA Panama City,Panama;America/Panama;8.98;-79.52|CU Havana,La Habana;America;23.11;-82.37|JM Kingston,Jamaica;America/Jamaica;18.02;-76.8|DO Santo Domingo;America;18.49;-69.93
    CO Bogotá;America/Bogota;4.71;-74.07|CO Medellín;America/Bogota;6.24;-75.58|EC Quito;America/Guayaquil;-0.18;-78.47|EC Guayaquil;America;-2.19;-79.89|PE Lima;America;-12.05;-77.04|BO La Paz;America;-16.49;-68.12|CL Santiago;America;-33.45;-70.67|PY Asunción;America/Asuncion;-25.26;-57.58|UY Montevideo;America;-34.9;-56.16|AR Buenos Aires;America/Argentina/Buenos_Aires;-34.6;-58.38|VE Caracas;America;10.48;-66.9
    BR São Paulo;America/Sao_Paulo;-23.55;-46.63|BR Rio de Janeiro,Rio;America/Sao_Paulo;-22.91;-43.17|BR Brasília;America/Sao_Paulo;-15.79;-47.88|BR Salvador;America/Bahia;-12.97;-38.5|BR Fortaleza;America;-3.73;-38.53|BR Recife;America;-8.05;-34.88|BR Manaus;America;-3.12;-60.02|SV San Salvador;America/El_Salvador;13.69;-89.22|HN Tegucigalpa;America;14.07;-87.19|NI Managua;America;12.11;-86.24|TT Port of Spain;America;10.66;-61.51|BB Bridgetown,Barbados;America/Barbados;13.1;-59.61|GL Nuuk;America;64.18;-51.72
    AU Sydney;Australia;-33.87;151.21|AU Melbourne;Australia;-37.81;144.96|AU Canberra;Australia/Sydney;-35.28;149.13|AU Brisbane;Australia;-27.47;153.03|AU Perth;Australia;-31.95;115.86|AU Adelaide;Australia;-34.93;138.6|AU Darwin;Australia;-12.46;130.84|AU Hobart;Australia;-42.88;147.33|NZ Auckland;Pacific;-36.85;174.76|NZ Wellington;Pacific/Auckland;-41.29;174.78|NZ Christchurch;Pacific/Auckland;-43.53;172.64
    GB Birmingham;Europe/London;52.48;-1.9|GB Glasgow;Europe/London;55.86;-4.25|GB Liverpool;Europe/London;53.41;-2.98|GB Leeds;Europe/London;53.8;-1.55|GB Bristol;Europe/London;51.45;-2.59|GB Cardiff;Europe/London;51.48;-3.18|GB Belfast;Europe/London;54.6;-5.93|IE Cork;Europe/Dublin;51.9;-8.47|NL Rotterdam;Europe/Amsterdam;51.92;4.48|NL The Hague,Den Haag;Europe/Amsterdam;52.08;4.31|BE Antwerp,Antwerpen,Anvers;Europe/Brussels;51.22;4.4
    FR Toulouse;Europe/Paris;43.6;1.44|FR Bordeaux;Europe/Paris;44.84;-0.58|FR Strasbourg,Straßburg;Europe/Paris;48.57;7.75|FR Lille;Europe/Paris;50.63;3.06|FR Nantes;Europe/Paris;47.22;-1.55|DE Dortmund;Europe/Berlin;51.51;7.47|AT Graz;Europe/Vienna;47.07;15.44|AT Linz;Europe/Vienna;48.31;14.29|AT Innsbruck;Europe/Vienna;47.27;11.39|CH Lausanne;Europe/Zurich;46.52;6.63|CH Lucerne,Luzern;Europe/Zurich;47.05;8.31
    IT Turin,Torino;Europe/Rome;45.07;7.69|IT Bologna;Europe/Rome;44.49;11.34|IT Palermo;Europe/Rome;38.12;13.36|ES Málaga;Europe/Madrid;36.72;-4.42|ES Bilbao;Europe/Madrid;43.26;-2.93|ES Zaragoza;Europe/Madrid;41.65;-0.89|PL Gdańsk,Danzig;Europe/Warsaw;54.35;18.65|PL Wrocław,Breslau;Europe/Warsaw;51.11;17.04|CZ Brno;Europe/Prague;49.2;16.61|RO Cluj-Napoca,Cluj;Europe/Bucharest;46.77;23.6|GR Thessaloniki;Europe/Athens;40.64;22.94
    TR Izmir;Europe/Istanbul;38.42;27.14|TR Antalya;Europe/Istanbul;36.89;30.7|UA Lviv,Lemberg;Europe/Kyiv;49.84;24.03|UA Odesa,Odessa;Europe/Kyiv;46.48;30.73|UA Kharkiv;Europe/Kyiv;49.99;36.23|RU Kazan;Europe/Moscow;55.8;49.11|EG Alexandria;Africa/Cairo;31.2;29.92|MA Rabat;Africa/Casablanca;34.02;-6.84|NG Kano;Africa/Lagos;12.0;8.52|NG Ibadan;Africa/Lagos;7.38;3.95|GH Kumasi;Africa/Accra;6.69;-1.62|TZ Zanzibar;Africa/Dar_es_Salaam;-6.17;39.2
    JP Yokohama;Asia/Tokyo;35.44;139.64|JP Nagoya;Asia/Tokyo;35.18;136.91|JP Fukuoka;Asia/Tokyo;33.59;130.4|JP Hiroshima;Asia/Tokyo;34.39;132.45|KR Incheon;Asia/Seoul;37.46;126.71|CN Chengdu;Asia/Shanghai;30.57;104.07|CN Chongqing;Asia/Shanghai;29.56;106.55|CN Wuhan;Asia/Shanghai;30.59;114.3|CN Hangzhou;Asia/Shanghai;30.27;120.16|CN Xi’an,Xian;Asia/Shanghai;34.34;108.94|CN Nanjing;Asia/Shanghai;32.06;118.8|CN Tianjin;Asia/Shanghai;39.13;117.2
    IN Ahmedabad;Asia/Kolkata;23.02;72.57|IN Jaipur;Asia/Kolkata;26.91;75.79|IN Goa,Panaji;Asia/Kolkata;15.49;73.83|PH Cebu,Cebu City;Asia/Manila;10.32;123.89|ID Surabaya;Asia/Jakarta;-7.26;112.75|VN Da Nang;Asia/Ho_Chi_Minh;16.05;108.2|TH Chiang Mai;Asia/Bangkok;18.79;98.98|IL Haifa;Asia/Jerusalem;32.79;34.99
    US San Antonio,=TX;America/Chicago;29.42;-98.49|US Fort Worth,=TX;America/Chicago;32.76;-97.33|US Nashville,=TN;America/Chicago;36.16;-86.78|US Memphis,=TN;America/Chicago;35.15;-90.05|US St. Louis,Saint Louis,=MO;America/Chicago;38.63;-90.2|US Kansas City,=MO;America/Chicago;39.1;-94.58|US Milwaukee,=WI;America/Chicago;43.04;-87.91|US Oklahoma City,=OK;America/Chicago;35.47;-97.52|US Charlotte,=NC;America/New_York;35.23;-80.84|US Raleigh,=NC;America/New_York;35.78;-78.64
    US Pittsburgh,=PA;America/New_York;40.44;-80.0|US Cleveland,=OH;America/New_York;41.5;-81.69|US Columbus,=OH;America/New_York;39.96;-83.0|US Cincinnati,=OH;America/New_York;39.1;-84.51|US Baltimore,=MD;America/New_York;39.29;-76.61|US Tampa,=FL;America/New_York;27.95;-82.46|US Jacksonville,=FL;America/New_York;30.33;-81.66|US Buffalo,=NY;America/New_York;42.89;-78.88|US Sacramento,=CA;America/Los_Angeles;38.58;-121.49|US Tucson,=AZ;America/Phoenix;32.22;-110.97|US Albuquerque,=NM;America/Denver;35.08;-106.65
    CA Québec,Quebec City,Ville de Québec;America/Toronto;46.81;-71.21|MX Guadalajara;America/Mexico_City;20.67;-103.35|MX Puebla;America/Mexico_City;19.04;-98.2|BR Belo Horizonte;America/Sao_Paulo;-19.92;-43.94|BR Porto Alegre;America/Sao_Paulo;-30.03;-51.23|BR Curitiba;America/Sao_Paulo;-25.43;-49.27|CO Cali;America/Bogota;3.45;-76.53|PE Cusco,Cuzco;America/Lima;-13.53;-71.97|AU Gold Coast;Australia/Brisbane;-28.0;153.43|AU Cairns;Australia/Brisbane;-16.92;145.77|NZ Queenstown;Pacific/Auckland;-45.03;168.66
    FJ Suva,Fiji;Pacific/Fiji;-18.14;178.44|PF Papeete,Tahiti;Pacific/Tahiti;-17.54;-149.57|PG Port Moresby;Pacific;-9.44;147.18|GU Guam;Pacific;13.44;144.79|WS Apia,Samoa;Pacific;-13.83;-171.76|NC Nouméa;Pacific/Noumea;-22.26;166.46|KI Kiritimati;Pacific;1.87;-157.43
    """
    private struct Known {
        let place: TimePlace, land: String, state: String?, names: [String]
        func called(_ q: [String]) -> Bool { q.contains(where: names.contains) }
        func lies(_ lands: Set<String>) -> Bool { lands.contains(land) || state.map { lands.contains("US-" + $0) } ?? false }
    }
    private static let listed: [Known] = table.split(whereSeparator: { $0 == "|" || $0 == "\n" }).compactMap { e in
        let p = e.trimmingCharacters(in: .whitespaces).components(separatedBy: ";")
        guard p.count == 4, let lat = Double(p[2]), let lon = Double(p[3]) else { return nil }
        let all = p[0].dropFirst(3).components(separatedBy: ","), names = all.filter { !$0.hasPrefix("=") }
        let zone = p[1].contains("/") ? p[1] : p[1] + "/" + names[0].replacingOccurrences(of: " ", with: "_")
        return Known(place: TimePlace(name: names[0], zone: zone, lat: lat, lon: lon), land: String(p[0].prefix(2)), state: all.first { $0.hasPrefix("=") }.map { String($0.dropFirst()) }, names: names.map(plain))
    }
    /// The main cities of all other time zones, as macOS has them: "HT  +1832-07220  America/Port-au-Prince".
    private static let others: [Known] = {
        func angle(_ s: Substring, _ whole: Int) -> Double? {
            let d = s.dropFirst()
            guard d.count >= whole + 2, let deg = Double(d.prefix(whole)), let min = Double(d.dropFirst(whole).prefix(2)) else { return nil }
            return (s.hasPrefix("-") ? -1 : 1) * (deg + min / 60)
        }
        let there = Dictionary(grouping: listed) { $0.place.zone }
        return ((try? String(contentsOfFile: "/usr/share/zoneinfo/zone.tab", encoding: .utf8)) ?? "").split(separator: "\n").compactMap { l in
            let p = l.components(separatedBy: "\t")
            guard !l.hasPrefix("#"), p.count > 2, let cut = p[1].dropFirst().firstIndex(where: { $0 == "+" || $0 == "-" }), let lat = angle(p[1][..<cut], 2), let lon = angle(p[1][cut...], 3),
                  // (The same city under another spelling, like Tirane, is there already.)
                  there[p[2]]?.contains(where: { abs($0.place.lat - lat) < 0.3 && abs($0.place.lon - lon) < 0.3 }) != true else { return nil }
            let name = last(p[2]), q = plain(name)
            return Known(place: TimePlace(name: name, zone: p[2], lat: lat, lon: lon), land: p[0], state: nil, names: p[0] == "AQ" || vague.contains(q) ? [] : [q])
        }
    }()
    /// Under these names most people know another place, or none: they count only as the city of their time zone.
    private static let vague = Set("center,chatham,christmas,cordoba,easter,knox,la rioja,lindeman,macquarie,marengo,merida,midway,monticello,norfolk,oral,petersburg,san luis,santarem,vevay,vincennes,wake,winamac".components(separatedBy: ","))
    private static let known = listed + others
    private static func last(_ zone: String) -> String { zone.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? zone }
    /// Their names in the person's language.
    private static let ours = known.map { k in let s = plain(k.place.shown); return vague.contains(s) ? "" : s }
    static let states = "AL Alabama|AK Alaska|AZ Arizona|AR Arkansas|CA California|CO Colorado|CT Connecticut|DE Delaware|FL Florida|GA Georgia|HI Hawaii|ID Idaho|IL Illinois|IN Indiana|IA Iowa|KS Kansas|KY Kentucky|LA Louisiana|ME Maine|MD Maryland|MA Massachusetts|MI Michigan|MN Minnesota|MS Mississippi|MO Missouri|MT Montana|NE Nebraska|NV Nevada|NH New Hampshire|NJ New Jersey|NM New Mexico|NY New York|NC North Carolina|ND North Dakota|OH Ohio|OK Oklahoma|OR Oregon|PA Pennsylvania|RI Rhode Island|SC South Carolina|SD South Dakota|TN Tennessee|TX Texas|UT Utah|VT Vermont|VA Virginia|WA Washington|WV West Virginia|WI Wisconsin|WY Wyoming|DC District of Columbia"
        .components(separatedBy: "|").map { (code: String($0.prefix(2)), name: plain(String($0.dropFirst(3)))) }
    // What people write for a country, and the parts of two that share many names of cities with others.
    private static let short: [String: String] = Dictionary("US usa,us,america,united states of america|GB uk,england,scotland,wales,great britain,britain,northern ireland|AE uae,emirates|KR korea|NL holland|CZ czech republic|TR turkey|CA ontario,on,quebec,qc,british columbia,bc,alberta,ab,manitoba,mb,saskatchewan,sk,nova scotia,ns,new brunswick,nb,newfoundland,nl|AU nsw,new south wales,victoria,vic,queensland,qld,western australia,wa,south australia,sa,tasmania,tas"
        .components(separatedBy: "|").flatMap { l in l.dropFirst(3).components(separatedBy: ",").map { ($0, String(l.prefix(2))) } }, uniquingKeysWith: { a, _ in a })
    /// All countries by their names, in the person's language and in English. (Made once, when it is needed: there are 250.)
    private static let countries: [String: Set<String>] = {
        var out: [String: Set<String>] = [:]
        for r in Locale.Region.isoRegions.map(\.identifier) where r.count == 2 {
            for l in [Locale.current, Locale(identifier: "en")] { if let n = l.localizedString(forRegionCode: r) { out[plain(n), default: []].insert(r) } }
        }
        return out
    }()
    /// What the words after a city's name can stand for: countries ("ZM"), states ("US-TX"), or nothing that is known here.
    static func lands(_ s: String) -> Set<String> {
        let q = plain(s)
        guard !q.isEmpty else { return [] }
        var out = countries[q] ?? []
        if q.count == 2, Locale.Region(q.uppercased()).isISORegion { out.insert(q.uppercased()) }
        if let l = short[q] { out.insert(l) }
        for s in states where s.code.lowercased() == q || s.name == q { out.insert("US-" + s.code) }
        return out
    }
    /// Old names of time zones that macOS still uses here and there.
    private static let renamed = ["Asia/Calcutta": "Asia/Kolkata", "Asia/Katmandu": "Asia/Kathmandu", "Asia/Rangoon": "Asia/Yangon", "Asia/Saigon": "Asia/Ho_Chi_Minh", "Europe/Kiev": "Europe/Kyiv",
                                  "America/Buenos_Aires": "America/Argentina/Buenos_Aires", "America/Godthab": "America/Nuuk", "America/Indianapolis": "America/Indiana/Indianapolis", "Asia/Istanbul": "Europe/Istanbul",
                                  "US/Eastern": "America/New_York", "US/Central": "America/Chicago", "US/Mountain": "America/Denver", "US/Pacific": "America/Los_Angeles", "US/Alaska": "America/Anchorage", "US/Hawaii": "Pacific/Honolulu", "GB": "Europe/London"]

    /// As it was written, and with an umlaut written out: "Muenchen", "Koeln".
    private static func forms(_ q: String) -> [String] { let o = q.replacingOccurrences(of: "([aou])e", with: "$1", options: .regularExpression); return o == q ? [q] : [q, o] }
    /// Small letters without accents and punctuation, so that "sao paulo" finds São Paulo and "st johns" St. John's.
    static func plain(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).replacingOccurrences(of: "ø", with: "o").replacingOccurrences(of: "ł", with: "l").replacingOccurrences(of: "ı", with: "i").replacingOccurrences(of: "ß", with: "ss").replacingOccurrences(of: "&", with: " and ")
            .map { $0.isLetter || $0.isNumber ? String($0) : "'’‘ʻʼ`´".contains($0) ? "" : " " }.joined().split(separator: " ").joined(separator: " ")
    }

    /// The city someone means: its name in English, in its own language or in the person's, or a country. Never a guess
    /// that shares only a few letters.
    static func find(_ text: String) -> TimePlace? {
        let text = commas(String(text.prefix(120))), q = plain(text), qs = forms(q)
        guard q.count > 1 else { return nil }
        if let k = known.first(where: { $0.names.contains(q) }) ?? known.first(where: { $0.called(qs) }) { return k.place }
        if let i = ours.firstIndex(of: q) { return known[i].place }
        if let p = learned.first(where: { plain($0.name) == q }) { return p }
        if let l = countries[q], let k = known.first(where: { l.contains($0.land) }) { return k.place }
        // "Tokyo, Japan", "Boston MA". But "Paris, Texas" is not the Paris that is known here.
        if let c = text.firstIndex(of: ",") {
            let city = forms(plain(String(text[..<c]))), l = lands(String(text[c...]))
            return known.first { $0.called(city) && (l.isEmpty || $0.lies(l)) }?.place
        }
        if let k = known.first(where: { k in k.names.contains { n in q.hasPrefix(n + " ") && k.lies(lands(String(q.dropFirst(n.count + 1)))) } }) { return k.place }
        if let l = short[q], l != "CA", l != "AU", let k = known.first(where: { $0.land == l }) { return k.place }
        // The beginning of a name, when only one begins like that.
        let like = q.count > 2 ? listed.filter { $0.names.contains { $0.hasPrefix(q) } } : []
        return like.count == 1 ? like[0].place : nil
    }

    /// Cities that the weather service has found for the person: the sun can use them too.
    private(set) static var learned: [TimePlace] {
        get { GalleryStore.load("time-places", [TimePlace].self) ?? [] }
        set { GalleryStore.save("time-places", Array(newValue.suffix(30))) }
    }
    static func learn(_ p: TimePlace) { if !learned.contains(p) { learned = learned.filter { plain($0.name) != plain(p.name) } + [p] } }

    /// The city that stands for a time zone.
    static func main(of zone: String) -> TimePlace? {
        let z = renamed[zone] ?? zone, own = plain(last(z)), all = known.filter { $0.place.zone == z }
        // (An old name, like America/Montreal, still says which city.)
        return (all.first { plain($0.place.name) == own } ?? all.first)?.place ?? (all.isEmpty && z.contains("/") ? find(last(z)) : nil)
    }

    /// The city the person has chosen on a card. It counts as long as the Mac keeps to that time zone: on a journey the
    /// new time zone's own city is right.
    private struct Home: Codable { var place: TimePlace, zone: String }
    static func setHome(_ p: TimePlace) { GalleryStore.save("time-home", Home(place: p, zone: TimeZone.current.identifier)) }
    /// Where the person is, as the Mac's own clock tells it. (The city they chose can be one far away that they care about.)
    static var clockHere: TimePlace? {
        let n = Date()
        if let h = here, h.clock.secondsFromGMT(for: n) == TimeZone.current.secondsFromGMT(for: n) { return h }
        return main(of: TimeZone.current.identifier)
    }
    static var here: TimePlace? {
        if let h = GalleryStore.load("time-home", Home.self), h.zone == TimeZone.current.identifier { return h.place }
        return main(of: TimeZone.current.identifier)
    }
}

// MARK: - the sun and the moon

private extension Double {
    var rad: Double { self * .pi / 180 }
    var deg: Double { self * 180 / .pi }
    /// Between 0 and 360.
    var turn: Double { let r = truncatingRemainder(dividingBy: 360); return r < 0 ? r + 360 : r }
}

/// Where the sun stands: the formulas of NOAA's solar calculator. Good to a minute between the polar circles.
private enum TimeSun {
    private static func facts(_ d: Date) -> (declination: Double, equation: Double) {
        let t = (d.timeIntervalSince1970 / 86_400 + 2_440_587.5 - 2_451_545) / 36_525
        let l = (280.46646 + t * (36_000.76983 + t * 0.0003032)).turn, m = 357.52911 + t * (35_999.05029 - 0.0001537 * t)
        let e = 0.016708634 - t * (0.000042037 + 0.0000001267 * t)
        let c = sin(m.rad) * (1.914602 - t * (0.004817 + 0.000014 * t)) + sin((2 * m).rad) * (0.019993 - 0.000101 * t) + sin((3 * m).rad) * 0.000289
        let om = 125.04 - 1934.136 * t, app = l + c - 0.00569 - 0.00478 * sin(om.rad)
        let ob = 23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60 + 0.00256 * cos(om.rad)
        let y = pow(tan((ob / 2).rad), 2)
        let eq = 4 * (y * sin((2 * l).rad) - 2 * e * sin(m.rad) + 4 * e * y * sin(m.rad) * cos((2 * l).rad) - 0.5 * y * y * sin((4 * l).rad) - 1.25 * e * e * sin((2 * m).rad)).deg
        return (asin(sin(ob.rad) * sin(app.rad)).deg, eq)
    }
    /// Degrees above the horizon.
    static func height(_ d: Date, _ p: TimePlace) -> Double {
        let f = facts(d), minutes = (d.timeIntervalSince1970 / 60).truncatingRemainder(dividingBy: 1440)
        let hour = ((minutes + f.equation + 4 * p.lon) / 4 - 180).turn
        return asin(max(-1, min(1, sin(p.lat.rad) * sin(f.declination.rad) + cos(p.lat.rad) * cos(f.declination.rad) * cos(hour.rad)))).deg
    }
    /// The upper edge of the sun is on the horizon at this height, because air bends light.
    static let edge = -0.833
    static func isDay(_ d: Date, _ p: TimePlace) -> Bool { height(d, p) > edge }

    struct Day { let noon: Date, rise: Date?, set: Date?; var length: Double }
    /// The day that has its noon on the same date as `d` in that city. No rise and set: the sun stays up, or down.
    static func day(_ d: Date, _ p: TimePlace) -> Day {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = p.clock
        let mid = cal.date(bySettingHour: 12, minute: 0, second: 0, of: d) ?? d
        let utc = floor(mid.timeIntervalSince1970 / 86_400) * 86_400
        func noon(_ near: Date) -> Date { Date(timeIntervalSince1970: utc + (720 - 4 * p.lon - facts(near).equation) * 60) }
        var n = noon(noon(mid))
        // Far from Greenwich the date there can be another one than the date in UTC.
        while n.timeIntervalSince(mid) > 43_200 { n = n.addingTimeInterval(-86_400) }
        while n.timeIntervalSince(mid) < -43_200 { n = n.addingTimeInterval(86_400) }
        func cross(_ sign: Double) -> Date? {
            var t = n
            for _ in 0..<4 {
                let f = facts(t), c = cos((90 - edge).rad) / (cos(p.lat.rad) * cos(f.declination.rad)) - tan(p.lat.rad) * tan(f.declination.rad)
                guard abs(c) <= 1 else { return nil }
                t = n.addingTimeInterval(sign * acos(c).deg * 240 + (facts(n).equation - f.equation) * 60)
            }
            return t
        }
        guard let r = cross(-1), let s = cross(1) else { return Day(noon: n, rise: nil, set: nil, length: isDay(n, p) ? 86_400 : 0) }
        return Day(noon: n, rise: r, set: s, length: s.timeIntervalSince(r))
    }
}

/// The moon, after Meeus (“Astronomical Algorithms”, chapters 48 and 49): how much is lit to half a percent, new and full
/// moon to a few minutes.
private enum TimeMoon {
    /// How far it has gone round from the sun: 0 new, 90 first quarter, 180 full, 270 last quarter.
    static func angle(_ d: Date) -> Double {
        let t = (d.timeIntervalSince1970 / 86_400 + 2_440_587.5 + 69.0 / 86_400 - 2_451_545) / 36_525
        let D = (297.8501921 + t * (445_267.1114034 - t * 0.0018819)).turn, M = (357.5291092 + t * 35_999.0502909).turn
        let N = (134.9633964 + t * (477_198.8675055 + t * 0.0087414)).turn, F = (93.272095 + t * (483_202.0175233 - t * 0.0036539)).turn
        // The moon's longitude less the sun's, with the largest terms of both.
        let moon = 6.288774 * sin(N.rad) + 1.274027 * sin((2 * D - N).rad) + 0.658314 * sin((2 * D).rad) + 0.213618 * sin((2 * N).rad) - 0.185116 * sin(M.rad) - 0.114332 * sin((2 * F).rad)
            + 0.058793 * sin((2 * D - 2 * N).rad) + 0.057066 * sin((2 * D - M - N).rad) + 0.053322 * sin((2 * D + N).rad) + 0.045758 * sin((2 * D - M).rad) - 0.040923 * sin((M - N).rad) - 0.03472 * sin(D.rad) - 0.030383 * sin((M + N).rad)
        let sun = 1.914602 * sin(M.rad) + 0.019993 * sin((2 * M).rad)
        return (D + moon - sun).turn
    }
    /// The share of its face that is lit.
    static func lit(_ angle: Double) -> Double { (1 - cos(angle.rad)) / 2 }

    /// The first new (or full) moon after a moment.
    static func next(full: Bool, after d: Date) -> Date {
        let years = 2000 + (d.timeIntervalSince1970 / 86_400 + 2_440_587.5 - 2_451_545) / 365.25
        var k = floor((years - 2000) * 12.3685) - 1 + (full ? 0.5 : 0)
        while true { let m = moment(k, full); if m > d { return m }; k += 1 }
    }
    private static func moment(_ k: Double, _ full: Bool) -> Date {
        let t = k / 1236.85, e = 1 - t * (0.002516 + 0.0000074 * t)
        let m = 2.5534 + 29.1053567 * k, n = 201.5643 + 385.81693528 * k + 0.0107582 * t * t, f = 160.7108 + 390.67050284 * k - 0.0016118 * t * t, om = 124.7746 - 1.56375588 * k
        func s(_ x: Double) -> Double { sin(x.rad) }
        var j = 2_451_550.09766 + 29.530588861 * k + 0.00015437 * t * t
        j += full ? -0.40614 * s(n) + 0.17302 * e * s(m) + 0.01614 * s(2 * n) + 0.01043 * s(2 * f) + 0.00734 * e * s(n - m) - 0.00515 * e * s(n + m) + 0.00209 * e * e * s(2 * m)
            : -0.4072 * s(n) + 0.17241 * e * s(m) + 0.01608 * s(2 * n) + 0.01039 * s(2 * f) + 0.00739 * e * s(n - m) - 0.00514 * e * s(n + m) + 0.00208 * e * e * s(2 * m)
        j += -0.00111 * s(n - 2 * f) - 0.00057 * s(n + 2 * f) + 0.00056 * e * s(2 * n + m) - 0.00042 * s(3 * n) + 0.00042 * e * s(m + 2 * f) + 0.00038 * e * s(m - 2 * f) - 0.00024 * e * s(2 * n - m) - 0.00017 * s(om)
        return Date(timeIntervalSince1970: (j - 2_440_587.5) * 86_400 - 69)
    }
}

// MARK: - clock

/// The face of a clock. Its hands are layers of their own: nothing is drawn again while they turn.
private final class TimeDial: NSView {
    private let host = HostView(frame: .zero), hour = CAShapeLayer(), minute = CAShapeLayer(), second = CAShapeLayer(), cap = CAShapeLayer()
    private var made: CGFloat = 0, swept: (media: Double, wall: Double)?
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        addSubview(host)
        for l in [hour, minute] { l.fillColor = NSColor.white.cgColor; l.strokeColor = CardLook.black.cgColor; l.lineWidth = 1.5 }
        second.fillColor = petAccent.cgColor; cap.fillColor = petAccent.cgColor; cap.strokeColor = CardLook.black.cgColor; cap.lineWidth = 1.5
        for l in [hour, minute, second, cap] { host.layer?.addSublayer(l) }
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        guard bounds.width != made else { return }
        made = bounds.width
        host.frame = bounds
        let r = made / 2, c = pt(r, r)
        func hand(_ from: CGFloat, _ to: CGFloat, _ w: CGFloat) -> CGPath { CGPath(roundedRect: CGRect(x: -w / 2, y: -to, width: w, height: to - from), cornerWidth: w / 2, cornerHeight: w / 2, transform: nil) }
        CardLook.still {
            for l in [hour, minute, second, cap] { l.position = c; l.bounds = .zero }
            hour.path = hand(-r * 0.05, r * 0.50, 7.5); minute.path = hand(-r * 0.05, r * 0.79, 6)
            second.path = hand(-r * 0.20, r * 0.86, 2.2); cap.path = ellipse(.zero, 5.2, 5.2)
        }
        needsDisplay = true
    }
    /// Where the hands belong. Between two calls the second hand goes on by itself, if things may move.
    func set(_ d: Date, _ zone: TimeZone, smooth: Bool) {
        let t = d.timeIntervalSinceReferenceDate + Double(zone.secondsFromGMT(for: d)), wall = t
        func turn(_ l: CALayer, _ period: Double) -> CGFloat {
            let a = CGFloat((t.truncatingRemainder(dividingBy: period)) / period * 2 * .pi)
            l.transform = CATransform3DMakeRotation(a, 0, 0, 1)
            return a
        }
        CardLook.still {
            _ = turn(hour, 43_200); _ = turn(minute, 3600)
            let a = turn(second, 60), m = CACurrentMediaTime()
            guard smooth else { second.removeAllAnimations(); swept = nil; return }
            // (The animation's own time stands still while the Mac sleeps.)
            if let s = swept, abs((wall - s.wall) - (m - s.media)) < 0.2, second.animation(forKey: "sweep") != nil { return }
            let go = CABasicAnimation(keyPath: "transform.rotation.z")
            go.fromValue = a; go.toValue = a + 2 * .pi; go.duration = 60; go.repeatCount = .infinity
            go.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 60, preferred: 30)
            second.add(go, forKey: "sweep")
            swept = (m, wall)
        }
    }
    func stop() { second.removeAllAnimations(); swept = nil }

    override func draw(_ dirty: NSRect) {
        let r = bounds.width / 2, c = pt(r, r)
        white(0.055).setFill(); NSBezierPath(ovalIn: bounds).fill()
        for i in 0..<60 {
            let a = Double(i) * .pi / 30, big = i % 5 == 0, p = NSBezierPath(), out = r - 7, len: CGFloat = big ? 8 : 4
            p.move(to: pt(c.x + sin(a) * out, c.y - cos(a) * out)); p.line(to: pt(c.x + sin(a) * (out - len), c.y - cos(a) * (out - len)))
            p.lineWidth = big ? 2.4 : 1.2; p.lineCapStyle = .round
            white(big ? 0.75 : 0.28).setStroke(); p.stroke()
        }
        for h in 1...12 {
            let a = Double(h) * .pi / 6, s = NSAttributedString(string: h.formatted(.number), attributes: [.font: islandFont(r * 0.17, .semibold), .foregroundColor: white(0.92)])
            let z = s.size(), at = pt(c.x + sin(a) * r * 0.70, c.y - cos(a) * r * 0.70)
            s.draw(at: NSPoint(x: at.x - z.width / 2, y: at.y - z.height / 2))
        }
    }
}

private final class TimeClock: TimeBody {
    private let dial = TimeDial(), time = plainLabel(), side = plainLabel(), beside = plainLabel()
    private let day = islandLabel(13.5, .semibold), date = islandLabel(12, .regular, 0.66)
    private let digital: Bool, place: TimePlace?, notice = islandLabel(11.5, .regular, 0.66, lines: 3)
    private var zone: TimeZone { place?.clock ?? .current }
    override var wish: CGFloat { digital ? 300 : 240 }
    override var corner: String { place.map { clean($0.shown, 18) } ?? "" }

    override init(_ args: [String: Any]) {
        digital = ["d", "l"].contains(((args["style"] as? String) ?? "").lowercased().prefix(1))       // "digital", "LED"
        place = ["city", "place", "location"].lazy.compactMap { args[$0] as? String }.first.flatMap(TimePlace.find)
        super.init(args)
        add(dial, time, side, beside, day, date, notice)
        dial.isHidden = digital
        if place == nil, let c = words("city", "place", "location") { notice.stringValue = "\(quoted(c, 40)) is not on Nine’s list. This is the time here." }
        turn()
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func arrive() { beat(1) { [weak self] in self?.turn() } }
    override func rest() { dial.stop() }

    private func turn() {
        let n = now
        if !digital { dial.set(n, zone, smooth: isOn && CardLook.moves) }
        let s = TimeText.clock(n, zone)
        if digital {
            // The time large, from its first digit to its last ("10:09", "10 h 09"); the seconds, which are what moves, in the
            // accent above "AM", "a.m." or "午前", wherever that stands.
            let bare = s.filter { !"\u{2068}\u{2069}".contains($0) }, a = bare.firstIndex(where: \.isNumber) ?? bare.startIndex, z = bare.lastIndex(where: \.isNumber) ?? a
            let digits = bare.isEmpty ? "" : String(bare[a...z]), rest = bare.isEmpty ? "" : String(bare[..<a] + bare[bare.index(after: z)...]).trimmingCharacters(in: .whitespaces)
            side.attributedStringValue = NSAttributedString(string: rest, attributes: [.font: islandFont(15, .semibold), .foregroundColor: white(0.52)])
            beside.attributedStringValue = NSAttributedString(string: Calendar.current.component(.second, from: n).formatted(.number.precision(.integerLength(2))), attributes: [.font: CardLook.digits(24, .semibold), .foregroundColor: petAccent])
            func large(_ z: CGFloat) -> NSAttributedString { NSAttributedString(string: digits, attributes: [.font: CardLook.digits(z, .semibold), .foregroundColor: white(1), .kern: -z * 0.0235]) }
            let room = wish - CardLook.edge * 2 - max(side.need, 34) - 6, whole = large(68), need = whole.size().width
            time.attributedStringValue = need <= room ? whole : large((68 * room / need).rounded(.down))
        } else { time.attributedStringValue = TimeText.big(s, 21, small: 12) }
        CardLook.words(day, TimeText.text(n, "EEEE", zone)); CardLook.words(date, TimeText.text(n, digital ? "dMMMMy" : "dMMMM", zone))
        if digital { needsLayout = true }
    }
    override func place(_ w: CGFloat) -> CGFloat {
        if digital {
            time.stand(-3, 50, min(time.need + 4, w)); let x = min(time.need + 6, w - max(side.need, 34))
            beside.stand(x, side.stringValue.isEmpty ? 50 : 24, w - x); side.stand(x, 50, w - x)
            day.stand(0, 77, day.need); date.stand(day.need + 6, 77, w - day.need - 6)
            return under(82, w)
        }
        dial.frame = NSRect(x: 0, y: 0, width: w, height: w)
        let tw = time.need
        day.stand(0, w + 24, w - tw - 8); date.stand(0, w + 41, w - tw - 8)
        time.stand(w - tw, w + 37, tw, .right)
        return under(w + 45, w)
    }
    private func under(_ y: CGFloat, _ w: CGFloat) -> CGFloat { let h = notice.flow(0, y + 6, w); return h > 0 ? y + 6 + h : y }
    override var tells: String { (place.map { $0.shown + ": " } ?? "") + TimeText.clock(now, zone) + ", " + TimeText.text(now, "EEEEdMMMMy", zone) + (notice.stringValue.isEmpty ? "" : ". " + notice.stringValue) }
}

// MARK: - world clock

/// A small clock: light where it is day, dark where it is night.
private final class TimeFace: NSView {
    var minute = 0 { didSet { if minute != oldValue { needsDisplay = true } } }
    var day = true { didSet { if day != oldValue { CardLook.soften(self); needsDisplay = true } } }
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func draw(_ dirty: NSRect) {
        let r = bounds.width / 2, c = pt(r, r), ink = day ? CardLook.black : NSColor.white
        (day ? white(0.94) : white(0.15)).setFill(); NSBezierPath(ovalIn: bounds).fill()
        for i in 0..<12 {
            let a = Double(i) * .pi / 6, p = ellipse(pt(c.x + sin(a) * r * 0.80, c.y - cos(a) * r * 0.80), i % 3 == 0 ? 0.95 : 0.6, i % 3 == 0 ? 0.95 : 0.6)
            ink.withAlphaComponent(i % 3 == 0 ? 0.7 : 0.35).setFill(); NSBezierPath(cgPath: p).fill()
        }
        func hand(_ turn: Double, _ len: CGFloat, _ w: CGFloat) {
            let p = NSBezierPath(), a = turn * 2 * .pi
            p.move(to: c); p.line(to: pt(c.x + sin(a) * len, c.y - cos(a) * len)); p.lineWidth = w; p.lineCapStyle = .round; ink.setStroke(); p.stroke()
        }
        hand(Double(minute) / 720, r * 0.46, 2.2); hand(Double(minute % 60) / 60, r * 0.70, 1.7)
    }
}

/// One line of a list that can be shortened: while the pointer is on it, a small cross at its end takes it off.
private class TimeLine: NSView {
    private(set) var hot = false
    let cross: TimeIcon
    var removable = true
    /// What VoiceOver reads for the whole line.
    var words: String { "" }
    override var isFlipped: Bool { true }
    init(_ remove: String, _ action: @escaping () -> Void) {
        cross = TimeIcon("xmark", remove, 10, action)
        super.init(frame: .zero)
        // Without a pointer: an action of the line itself.
        setAccessibilityCustomActions([NSAccessibilityCustomAction(name: remove) { action(); return true }])
        wantsLayer = true; layer?.cornerRadius = 9; layer?.cornerCurve = .continuous
        cross.isHidden = true; addSubview(cross)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func mouseEntered(with e: NSEvent) { heat(true) }
    override func mouseExited(with e: NSEvent) { heat(false) }
    override func viewDidHide() { heat(false) }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { words }
    func heat(_ on: Bool) {
        guard hot != on else { return }
        hot = on
        cross.isHidden = !(on && removable)
        CardLook.still { layer?.backgroundColor = white(on ? 0.07 : 0).cgColor }
        arrange()
    }
    /// Places its parts; `hot` says whether the cross needs room.
    func arrange() {}
    /// The light around a line reaches 8 points further than its words.
    var inner: CGRect { CGRect(x: 8, y: 0, width: max(bounds.width - 16, 0), height: bounds.height) }
    var room: CGFloat { hot && removable ? 22 : 0 }
}

private final class TimeWorld: TimeBody {
    private final class City: TimeLine {
        let place: TimePlace, face = TimeFace(), name = islandLabel(14, .medium), note = islandLabel(11.5, .regular, 0.52), time = plainLabel()
        init(_ p: TimePlace, _ remove: @escaping () -> Void) {
            place = p
            super.init("Remove \(p.shown)", remove)
            for v in [face, name, note, time] as [NSView] { addSubview(v) }
            name.stringValue = p.shown
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override var words: String { "\(place.shown): \(time.stringValue), \(note.stringValue), \(face.day ? "day" : "night")" }
        func set(_ d: Date, home: TimeZone) {
            let z = place.clock
            var c = Calendar(identifier: .gregorian); c.timeZone = z
            let p = c.dateComponents([.hour, .minute], from: d)
            face.minute = ((p.hour ?? 0) % 12) * 60 + (p.minute ?? 0); face.day = TimeSun.isDay(d, place)
            time.attributedStringValue = TimeText.big(TimeText.clock(d, z), 20, .medium, small: 11)
            CardLook.words(note, TimeWorld.difference(d, z, home))
            arrange()
        }
        override func arrange() {
            let b = inner, tw = time.need, right = b.maxX - room
            face.frame = NSRect(x: b.minX, y: (b.height - 32) / 2, width: 32, height: 32)
            name.stand(b.minX + 43, b.midY - 1.5, right - tw - 8 - b.minX - 43); note.stand(b.minX + 43, b.midY + 13.5, right - tw - 8 - b.minX - 43)
            time.stand(right - tw, b.midY + 7, tw, .right)
            cross.frame = NSRect(x: b.maxX - 16, y: b.midY - 11, width: 22, height: 22)
        }
    }
    private var cities: [TimePlace], rows: [City] = [], kept: Bool
    private let field = CardField("Add a city", size: 12.5), plus = Glyph(), notice = islandLabel(11.5, .regular, 0.66, lines: 2)
    private static let most = 8

    override init(_ args: [String: Any]) {
        let found = TimeWorld.names(args["cities"] ?? args["city"] ?? args["places"]).map { ($0, TimePlace.find($0)) }, here = TimePlace.clockHere
        // What Claude asks for is shown, but does not change the person's own list.
        kept = found.isEmpty
        var seen: [TimePlace] = kept ? GalleryStore.load("time-cities", [TimePlace].self) ?? TimeWorld.usual(here) : (here.map { [$0] } ?? []) + found.compactMap(\.1)
        seen = seen.enumerated().filter { i, p in !seen[..<i].contains(p) }.map(\.element)
        cities = Array(seen.prefix(TimeWorld.most))
        super.init(args)
        plus.set("plus", 10.5, .semibold, CardLook.solid(0.52))
        add(plus, field, notice)
        field.staysOpen = true          // a name that was not understood can be put right at once
        field.onReturn = { [weak self] s in self?.include(s) }
        field.onEdit = { [weak self] _ in self?.tell("") }
        let lost = found.filter { $0.1 == nil }.map { quoted($0.0) }.filter { $0.count > 2 }
        if !lost.isEmpty { notice.stringValue = "Not on Nine’s list: " + lost.joined(separator: ", ") + "." }
        rebuild()
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func arrive() { beat(60) { [weak self] in self?.turn() } }

    /// A list, or one line: "London; Boston, MA", "Tokyo, Boston, MA and Paris".
    private static func names(_ v: Any?) -> [String] {
        if let a = v as? [Any] { return a.prefix(20).compactMap { $0 as? String }.map { String($0.prefix(80)) } }
        guard let s = (v as? String).map({ commas(String($0.prefix(400))) }) else { return [] }
        func trim(_ a: [String]) -> [String] { a.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        var out: [String] = []
        for part in trim(s.components(separatedBy: CharacterSet(charactersIn: ";\n"))) {
            // ("Trinidad and Tobago" is one.)
            let p = trim(part.components(separatedBy: ",")).flatMap { TimePlace.find($0) != nil ? [$0] : trim($0.replacingOccurrences(of: " & ", with: " and ").components(separatedBy: " and ")) }
            var i = 0
            while i < p.count {
                // "MA" and "Spain" belong to the city before them, if it lies there.
                if i + 1 < p.count, !TimePlace.lands(p[i + 1]).isEmpty, TimePlace.find(p[i] + ", " + p[i + 1]) != nil { out.append(p[i] + ", " + p[i + 1]); i += 2 } else { out.append(p[i]); i += 1 }
            }
        }
        return out
    }
    /// The person's own city, and three of the world's that are far enough apart to tell something.
    private static func usual(_ here: TimePlace?) -> [TimePlace] {
        let now = Date()
        var out = here.map { [$0] } ?? []
        for n in ["London", "New York", "Los Angeles", "Tokyo", "Dubai", "Sydney"] where out.count < 4 {
            guard let p = TimePlace.find(n) else { continue }
            if !out.contains(where: { abs($0.clock.secondsFromGMT(for: now) - p.clock.secondsFromGMT(for: now)) < 7200 }) { out.append(p) }
        }
        return out
    }
    /// "Tomorrow, +7 hr", seen from the Mac's own time zone.
    static func difference(_ d: Date, _ z: TimeZone, _ home: TimeZone) -> String {
        let gap = z.secondsFromGMT(for: d) - home.secondsFromGMT(for: d)
        func day(_ z: TimeZone) -> Int { Int(floor((d.timeIntervalSince1970 + Double(z.secondsFromGMT(for: d))) / 86_400)) }
        // (Between Kiritimati and Midway there can be two days.)
        let shift = day(z) - day(home), word = abs(shift) > 1 ? TimeText.text(d, "EEEE", z) : shift > 0 ? "Tomorrow" : shift < 0 ? "Yesterday" : "Today"
        return gap == 0 ? "Same time" : "\(word), \(gap > 0 ? "+" : "−")\(TimeText.span(Double(abs(gap)), [.hours, .minutes]))"
    }
    private func include(_ s: String) {
        let s = clean(s, 40).trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { CardKeys.release(window); return }
        guard let p = TimePlace.find(s) else { tell("\(quoted(s, 40)) is not on Nine’s list. Try the nearest large city."); return }
        field.stringValue = ""
        if cities.contains(p) { tell("\(p.shown) is there already."); return }
        if cities.count >= TimeWorld.most { tell("\(TimeText.number(TimeWorld.most)) cities fit on this card. Take one off first."); return }
        cities.append(p); keep(); CardKeys.release(window)
    }
    private func keep() {
        if kept { GalleryStore.save("time-cities", cities) }
        tell(""); rebuild(); onChange()
    }
    private func tell(_ s: String) { guard notice.stringValue != s else { return }; notice.stringValue = s; onChange() }
    private func rebuild() {
        rows = cities.map { p in
            if let r = rows.first(where: { $0.place == p }) { return r }
            let r = City(p) { [weak self] in guard let self else { return }; self.cities.removeAll { $0 == p }; self.keep() }
            addSubview(r)
            return r
        }
        for v in subviews { if let c = v as? City, !rows.contains(c) { c.removeFromSuperview() } }
        turn()
    }
    private func turn() { for r in rows { r.set(now, home: .current) } }

    override func place(_ w: CGFloat) -> CGFloat {
        var y: CGFloat = -4
        for r in rows { r.frame = NSRect(x: -8, y: y, width: w + 16, height: 46); r.arrange(); y += 46 }
        y += 6
        plus.frame = NSRect(x: 6, y: y + 1, width: 20, height: 20)
        field.frame = NSRect(x: 41, y: y + 2, width: w - 41, height: 18)
        y += 22
        let h = notice.flow(43, y + 2, w - 43)
        return y + (h > 0 ? h + 4 : 0)
    }
    override var tells: String { with(notice.stringValue, rows.map(\.words).joined(separator: "\n")) }
}

// MARK: - days

/// A day of the calendar without a time of day: the same day in every time zone. Kept as "2026-12-24".
private struct TimeDate: Codable, Equatable, Comparable {
    var y: Int, m: Int, d: Int
    init(_ y: Int, _ m: Int, _ d: Int) { self.y = y; self.m = m; self.d = d }
    private static var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = .current; return c }
    init(_ at: Date) { let c = TimeDate.cal.dateComponents([.year, .month, .day], from: at); (y, m, d) = (c.year ?? 2000, c.month ?? 1, c.day ?? 1) }
    init(from c: Decoder) throws {
        let p = try c.singleValueContainer().decode(String.self).split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { throw C9Error("not a day") }
        (y, m, d) = (p[0], p[1], p[2])
    }
    func encode(to e: Encoder) throws { var c = e.singleValueContainer(); try c.encode(key) }
    var key: String { String(format: "%04d-%02d-%02d", y, m, d) }
    /// Its noon: far from every change of the clocks.
    var noon: Date { TimeDate.cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12)) ?? Date() }
    func days(to o: TimeDate) -> Int { Int((o.noon.timeIntervalSince(noon) / 86_400).rounded()) }
    func plus(_ n: Int) -> TimeDate { TimeDate(TimeDate.cal.date(byAdding: .day, value: n, to: noon) ?? noon) }
    static func < (a: TimeDate, b: TimeDate) -> Bool { (a.y, a.m, a.d) < (b.y, b.m, b.d) }

    /// Without the marks for the direction of writing, which cannot be seen and stand in every Arabic date.
    private static func seen(_ s: String) -> String {
        western(String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.properties.generalCategory != .format }))).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// "2027-03-14", "14 March", "in 10 days", "next friday". Without a year it is the next one.
    static func read(_ s: String, now: Date) -> TimeDate? {
        let s = seen(s), today = TimeDate(now)
        if let r = s.range(of: #"^\d{4}-\d{1,2}-\d{1,2}"#, options: .regularExpression) {
            let p = s[r].split(separator: "-").compactMap { Int($0) }
            guard p.count == 3 else { return nil }
            let day = TimeDate(p[0], p[1], p[2])
            // (30 February is no day, and not 2 March.)
            guard day.real else { return nil }
            // With a time and a zone after it, it is a moment; that falls on a day here.
            return s.count > 10 ? MacTime.parse(s, now: now).map { TimeDate($0.date) } ?? day : day
        }
        if let known = plainly(s.lowercased(), today) { return known }
        if let m = MacTime.parse(s, now: now) { return TimeDate(m.date) }
        guard let f = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue), let d = f.firstMatch(in: s, range: NSRange(s.startIndex..., in: s))?.date else { return nil }
        let day = TimeDate(d), year = s.range(of: #"(?<!\d)\d{4}(?!\d)"#, options: .regularExpression) != nil
        return year || day >= today ? day : TimeDate(day.y + 1, day.m, day.d)
    }
    /// A day that the calendar has.
    var real: Bool { (1...9999).contains(y) && (1...12).contains(m) && (1...31).contains(d) && plus(0) == self }
    /// "29 Feb", "March 14th, 2027", "14.3.", "3/14/27" and "in 2 months": what is only a day and a month, or a distance. A
    /// day without a year is the next one, and 29 February the next there is. nil: it says something else. (nil inside: there
    /// is no such day, like 31 April.)
    private static func plainly(_ s: String, _ today: TimeDate) -> TimeDate?? {
        let words = s.split { !$0.isLetter && !$0.isNumber }.map(String.init), n = s.split { !$0.isNumber }.compactMap { Int($0) }
        let units: [(String, Calendar.Component)] = [("day", .day), ("week", .weekOfYear), ("month", .month), ("year", .year)]
        if let w = words.last, let u = units.first(where: { w.hasPrefix($0.0) })?.1, words.count == 2 && words[0] == "next" || words.count == 3 && words[0] == "in",
           let k = words.count == 2 || ["a", "an", "one"].contains(words[1]) ? 1 : Int(words[1]), (0...4000).contains(k) {
            return .some(cal.date(byAdding: u, value: k, to: today.noon).map { TimeDate($0) })
        }
        func day(_ d: Int, _ m: Int, _ y: Int?) -> TimeDate? {
            if let y { let t = TimeDate(y < 100 ? 2000 + y : y, m, d); return t.real ? t : nil }
            return (0...8).map { TimeDate(today.y + $0, m, d) }.first { $0.real && $0 >= today }
        }
        if n.count > 1, s.range(of: #"^\d{1,2}([./-])\s?\d{1,2}(\1\s?(\d{4}|\d{2})?)?$"#, options: .regularExpression) != nil {
            // Which of the two is the day: as the person's region writes it; with full stops always the first.
            let form = DateFormatter.dateFormat(fromTemplate: "dM", options: 0, locale: .current) ?? "d/M"
            let first = s.contains(".") || n[0] > 12 || (n[1] <= 12 && (form.firstIndex(of: "d") ?? form.startIndex) < (form.firstIndex(of: "M") ?? form.endIndex))
            return .some(first ? day(n[0], n[1], n[safe: 2]) : day(n[1], n[0], n[safe: 2]))
        }
        // "2027年3月14日", "3월 14일".
        if n.count > 1, s.range(of: #"^(\d{4}\s?[年년]\s?)?\d{1,2}\s?[月월]\s?\d{1,2}\s?[日일号號]$"#, options: .regularExpression) != nil { return .some(day(n[n.count - 1], n[n.count - 2], n.count > 2 ? n[0] : nil)) }
        // With a name there may be nothing beside the day and the year: "5 pm on 14 March" is for others to read.
        let year = n.first { (1000...9999).contains($0) }, rest = n.filter { $0 != year }
        guard rest.count == 1, n.count <= 2, let m = named(s), let d = rest.first, !s.contains(":") else { return nil }
        return .some(day(d, m, year))
    }
    /// The month whose name stands in some words, in the person's language or in English.
    private static func named(_ low: String) -> Int? {
        let parts = low.split { !$0.isLetter && !$0.unicodeScalars.contains { $0.properties.generalCategory == .nonspacingMark || $0.properties.generalCategory == .spacingMark } }.map(String.init)
        for l in [Locale.current, Locale(identifier: "en_US_POSIX")] {
            var c = Calendar(identifier: .gregorian); c.locale = l
            for names in [c.monthSymbols, c.standaloneMonthSymbols, c.shortMonthSymbols, c.shortStandaloneMonthSymbols] {
                if let i = names.firstIndex(where: { parts.contains($0.lowercased().trimmingCharacters(in: .punctuationCharacters)) }) { return i + 1 }
            }
            // "Sept": the beginning of one name only.
            let like = c.monthSymbols.enumerated().filter { _, n in parts.contains { $0.count > 2 && n.lowercased().hasPrefix($0) } }
            if like.count == 1 { return like[0].offset + 1 }
        }
        return nil
    }
    /// "2027-03", "3/2027", "March", "mars 2027", "next month". Without a year it is the next one of that name.
    static func month(_ s: String, now: Date) -> (y: Int, m: Int)? {
        let low = seen(s).lowercased(), today = TimeDate(now), n = low.split { !$0.isNumber }.compactMap { Int($0) }, year = n.first { (1000...9999).contains($0) }
        func next(_ m: Int) -> (y: Int, m: Int) { (year ?? (m >= today.m ? today.y : today.y + 1), m) }
        if let m = n.first(where: { (1...12).contains($0) }), n.count < 3 || n[0] == year, !low.contains(where: { $0.isLetter && !"年月년월".contains($0) }) { return next(m) }
        if let year, n.count == 1, !low.contains(where: \.isLetter) { return (year, 1) }
        if let m = named(low) { return next(m) }
        if let step = ["next month": 1, "last month": -1, "previous month": -1].first(where: { low.contains($0.key) })?.value { let k = today.y * 12 + today.m - 1 + step; return (k / 12, k % 12 + 1) }
        return read(s, now: now).map { ($0.y, $0.m) }
    }
}

/// A month as a grid of days. The week starts as the person's region has it.
private final class TimeGrid: NSView, WidgetHand {
    private(set) var month: (y: Int, m: Int) = (2000, 1)
    var today = TimeDate(Date()) { didSet { if today != oldValue { needsDisplay = true } } }
    /// Only then can its days be pressed.
    var onPick: ((TimeDate) -> Void)?
    var picked: TimeDate? { didSet { if picked != oldValue { needsDisplay = true } } }
    private var hot: Int? { didSet { if hot != oldValue { needsDisplay = true } } }
    private var down: Int?
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.locale = .current; c.firstWeekday = Calendar.current.firstWeekday; c.timeZone = .current; return c }
    static let head: CGFloat = 25, line: CGFloat = 30
    static let height = head + 6 * line - 3
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true; layer?.masksToBounds = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ y: Int, _ m: Int, animated: Bool = true) {
        guard (y, m) != month else { return }
        let later = (y, m) > month
        month = (y, m); hot = nil; needsDisplay = true
        guard animated, CardLook.moves else { return }
        let t = CATransition(); t.type = .push; t.subtype = later ? .fromRight : .fromLeft; t.duration = 0.28
        t.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer?.add(t, forKey: "month")
    }
    func step(_ n: Int) { let k = month.y * 12 + month.m - 1 + n; show(k / 12, k % 12 + 1) }

    /// The first day in the grid. Six weeks are always there, so that the card keeps its size.
    private var first: TimeDate {
        let one = TimeDate(month.y, month.m, 1), w = cal.component(.weekday, from: one.noon)
        return one.plus(-((w - cal.firstWeekday + 7) % 7))
    }
    private func center(_ i: Int) -> CGPoint { pt(15 + (bounds.width - 30) / 6 * CGFloat(i % 7), TimeGrid.head + TimeGrid.line * CGFloat(i / 7) + 13.5) }
    private func at(_ e: NSEvent) -> Int? {
        let p = convert(e.locationInWindow, from: nil)
        return (0..<42).first { let c = center($0); return abs(c.x - p.x) <= (bounds.width - 30) / 12 && abs(c.y - p.y) <= TimeGrid.line / 2 }
    }
    override func draw(_ dirty: NSRect) {
        let names = cal.veryShortStandaloneWeekdaySymbols, start = first
        func write(_ s: String, _ f: NSFont, _ ink: NSColor, _ c: CGPoint) {
            let t = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: ink]), z = t.size()
            t.draw(at: NSPoint(x: c.x - z.width / 2, y: c.y - z.height / 2))
        }
        for i in 0..<7 { write(names[(cal.firstWeekday - 1 + i) % 7], islandFont(11, .semibold), white(0.52), pt(center(i).x, 8)) }
        for i in 0..<42 {
            let d = start.plus(i), c = center(i), mine = d.m == month.m, chosen = d == picked
            let disc = NSBezierPath(cgPath: ellipse(c, 13.5, 13.5))
            var ink = white(!mine ? 0.20 : cal.isDateInWeekend(d.noon) ? 0.52 : 0.95)
            if chosen { petAccent.setFill(); disc.fill(); ink = onAccent }
            else if d == today {
                // While a day is being picked, the orange is for that one.
                if onPick == nil { petAccent.setFill(); disc.fill(); ink = onAccent } else { let o = NSBezierPath(cgPath: ellipse(c, 12.7, 12.7)); o.lineWidth = 1.5; white(0.5).setStroke(); o.stroke() }
            } else if i == hot { white(down == i ? 0.22 : 0.12).setFill(); disc.fill() }
            write(d.d.formatted(.number), CardLook.digits(13, d == today || chosen ? .bold : .medium), ink, c)
        }
    }
    override func hitTest(_ p: NSPoint) -> NSView? { onPick == nil ? nil : super.hitTest(p) }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseMoved(with e: NSEvent) { if onPick != nil { hot = at(e) } }
    override func mouseExited(with e: NSEvent) { hot = nil }
    override func mouseDown(with e: NSEvent) { down = programBehind(e) == "Claude9" ? nil : at(e); needsDisplay = true }
    override func mouseDragged(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) {
        let i = down; down = nil; needsDisplay = true
        if let i, at(e) == i { pick(first.plus(i)) }
    }
    private func pick(_ d: TimeDate) {
        guard let onPick else { return }
        picked = d
        if d.m != month.m { show(d.y, d.m) }
        onPick(d)
    }

    // For VoiceOver the days are a list: buttons when one can be picked, else only today counts.
    override func isAccessibilityElement() -> Bool { onPick == nil }
    override func accessibilityRole() -> NSAccessibility.Role? { onPick == nil ? .staticText : .group }
    override func accessibilityLabel() -> String? { TimeText.text(TimeDate(month.y, month.m, 1).noon, "MMMMy") + (today.m == month.m && today.y == month.y ? ", today is \(TimeText.text(today.noon, "EEEEdMMMM"))" : "") }
    private final class DayElement: NSAccessibilityElement {
        var press: () -> Void = {}
        override func accessibilityPerformPress() -> Bool { press(); return true }
    }
    override func accessibilityChildren() -> [Any]? {
        guard onPick != nil else { return nil }
        return (0..<42).compactMap { i -> DayElement? in
            let d = first.plus(i), c = center(i)
            guard d.m == month.m else { return nil }
            let e = DayElement()
            e.setAccessibilityRole(.button); e.setAccessibilityParent(self)
            e.setAccessibilityLabel(TimeText.text(d.noon, "EEEEdMMMMy") + (d == picked ? ", chosen" : ""))
            e.setAccessibilityFrameInParentSpace(NSRect(x: c.x - 14, y: bounds.height - c.y - 14, width: 28, height: 28))
            e.press = { [weak self] in self?.pick(d) }
            return e
        }
    }
}

/// "December 2026" with its arrows: above the grid of the calendar, and of the countdown.
private final class TimeMonthHead: NSView {
    private let title = plainLabel()
    private let today: IslandButton, back: TimeIcon, on: TimeIcon
    private let grid: TimeGrid
    var onStep: () -> Void = {}
    override var isFlipped: Bool { true }
    init(_ g: TimeGrid) {
        grid = g
        today = IslandButton("Today", look: .plain) {}; back = TimeIcon("chevron.left", "Previous month", 12); on = TimeIcon("chevron.right", "Next month", 12)
        super.init(frame: .zero)
        today.action = { [weak self] in guard let self else { return }; self.grid.show(self.grid.today.y, self.grid.today.m); self.onStep() }
        back.action = { [weak self] in self?.grid.step(-1); self?.onStep() }
        on.action = { [weak self] in self?.grid.step(1); self?.onStep() }
        for v in [title, today, back, on] as [NSView] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    func set(_ size: CGFloat) {
        let d = TimeDate(grid.month.y, grid.month.m, 1).noon, s = TimeText.text(d, "MMMMy"), year = TimeText.text(d, "y")
        func made(_ size: CGFloat) -> NSAttributedString {
            let t = NSMutableAttributedString(string: s, attributes: [.font: islandFont(size, .semibold), .foregroundColor: white(1)])
            if let r = s.range(of: year.filter(\.isNumber)) { t.addAttributes([.font: islandFont(size, .regular), .foregroundColor: white(0.52)], range: NSRange(r, in: s)) }
            return t
        }
        let w = bounds.width, away = (grid.today.y, grid.today.m) != grid.month, room = w - 56 - (away ? today.width + 4 : 0), whole = made(size), need = whole.size().width + 1
        // ("septiembre de 2027" is longer than the space beside "Today".)
        title.attributedStringValue = need <= room ? whole : made(max((size * room / need).rounded(.down), 11))
        today.isHidden = !away
        on.frame = NSRect(x: w - 21, y: 1, width: 26, height: 26); back.frame = NSRect(x: w - 49, y: 1, width: 26, height: 26)
        today.frame = NSRect(x: w - 52 - today.width, y: 2, width: today.width, height: 24)
        title.stand(0, 20, room)
    }
}

private final class TimeMonthBody: TimeBody {
    private let grid = TimeGrid(frame: .zero), head: TimeMonthHead
    private var wheeled = 0.0, lastTurn = 0.0
    /// The week of today: not beside another month, where it would be taken for that one's.
    private var week: String {
        let own = Calendar.current
        var c = Calendar(identifier: .gregorian); c.firstWeekday = own.firstWeekday; c.minimumDaysInFirstWeek = own.minimumDaysInFirstWeek; c.timeZone = .current
        return "Week \(TimeText.number(c.component(.weekOfYear, from: now)))"
    }
    override var corner: String { grid.month == (grid.today.y, grid.today.m) ? week : "" }
    override init(_ args: [String: Any]) {
        head = TimeMonthHead(grid)
        super.init(args)
        add(head, grid)
        grid.today = TimeDate(now)
        // (Also as numbers: {"month": 3, "year": 2027}.)
        func whole(_ k: String, _ r: ClosedRange<Double>) -> String? { number(k).flatMap { r.contains($0) ? String(Int($0)) : nil } }
        let year = whole("year", 1000...9999), asked = [year, words("month", "date") ?? whole("month", 1...12)].compactMap { $0 }.joined(separator: "-")
        let m = TimeDate.month(asked, now: now) ?? (grid.today.y, grid.today.m)
        grid.show(m.y, m.m, animated: false)
        head.onStep = { [weak self] in self?.leaf() }
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    private func leaf() { head.set(20); onChange() }
    override func arrive() {
        beat(60) { [weak self] in
            guard let self, TimeDate(self.now) != self.grid.today else { return }
            // Midnight: the mark moves on, and with it the month, unless another one is being looked at.
            let was = self.grid.today
            self.grid.today = TimeDate(self.now)
            if self.grid.month == (was.y, was.m) { self.grid.show(self.grid.today.y, self.grid.today.m) }
            self.leaf()
        }
    }
    override func place(_ w: CGFloat) -> CGFloat {
        head.frame = NSRect(x: 0, y: -2, width: w, height: 28); head.set(20)
        grid.frame = NSRect(x: 0, y: 36, width: w, height: TimeGrid.height)
        return 36 + TimeGrid.height
    }
    /// Two fingers sideways or up and down: one month for each clear movement, not one for every little turn.
    override func wheel(_ e: NSEvent) {
        guard e.momentumPhase == [] else { return }
        if e.phase == .began { wheeled = 0 }
        wheeled += abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY
        guard abs(wheeled) > (e.hasPreciseScrollingDeltas ? 50 : 0.5), e.timestamp - lastTurn > 0.35 else { return }
        grid.step(wheeled > 0 ? -1 : 1); leaf()
        wheeled = 0; lastTurn = e.timestamp
    }
    override var tells: String {
        let today = TimeText.text(now, "EEEEdMMMMy") + ", " + week.lowercased(), m = grid.month
        guard m != (grid.today.y, grid.today.m) else { return today }
        let one = TimeDate(m.y, m.m, 1).noon
        return "\(TimeText.text(one, "MMMMy")) begins on a \(TimeText.text(one, "EEEE")). Today is \(today)."
    }
}

// MARK: - countdown

private struct TimeGoal: Codable, Equatable { var label: String, day: TimeDate }

private final class TimeCountdown: TimeBody {
    private let days = CountLabel.make(), unit = islandLabel(17, .medium, 0.66), label = islandLabel(16, .semibold, 1, lines: 2), date = islandLabel(12, .regular, 0.52)
    private let list = CardList(), edit = TimeIcon("pencil", "Change it", 12.5), more = TimeIcon("plus", "Add a date", 12.5), under = NSView()
    private let grid = TimeGrid(frame: .zero), head: TimeMonthHead, field = CardField("What are you looking forward to?", size: 15)
    private let done = IslandButton("Done", look: .accent) {}, drop = IslandButton("Delete", look: .pill) {}
    private var goals: [TimeGoal], top = 0, editing = false, fresh = false
    private var shown: TimeGoal { goals[safe: top] ?? TimeCountdown.newYear(TimeDate(now)) }
    private static let most = 8

    /// There is always one day that everybody counts to.
    static func newYear(_ d: TimeDate) -> TimeGoal { TimeGoal(label: "New Year", day: TimeDate(d.y + 1, 1, 1)) }
    private static let feasts: [(String, Int, Int)] = [("new year's eve", 12, 31), ("silvester", 12, 31), ("new year", 1, 1), ("neujahr", 1, 1), ("valentine", 2, 14), ("halloween", 10, 31), ("christmas eve", 12, 24), ("heiligabend", 12, 24), ("christmas", 12, 25), ("weihnacht", 12, 25), ("xmas", 12, 25), ("noël", 12, 25), ("navidad", 12, 25)]

    /// "Christmas", "days until Christmas 2027", "New Year’s Eve party". (The Chinese new year is another one: there the
    /// person picks the day.)
    static func feast(_ s: String, _ today: TimeDate) -> TimeDate? {
        let n = western(s).lowercased().replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: #"^(?:.*\b(?:until|till|bis|before|(?:count(?:ing)?down|days|weeks) to)\s+)?(?:(?:the|my|our|happy|merry|frohe|fröhliche|joyeux|feliz)\s+)*"#, with: "", options: .regularExpression)
        guard let f = feasts.first(where: { n.hasPrefix($0.0) }) else { return nil }
        let year = n.split { !$0.isNumber }.compactMap { Int($0) }.first { (1000...9999).contains($0) }, d = TimeDate(year ?? today.y, f.1, f.2)
        return year == nil && d < today ? TimeDate(d.y + 1, d.m, d.d) : d
    }

    override init(_ args: [String: Any]) {
        head = TimeMonthHead(grid)
        goals = GalleryStore.load("time-goals", [TimeGoal].self) ?? []
        super.init(args)
        let today = TimeDate(now)
        let name = words("label", "name", "event", "title"), when = words("date", "day", "until", "when")
        var day = when.flatMap { TimeDate.read($0, now: now) }
        if day == nil { day = [when, name].lazy.compactMap { $0 }.compactMap { TimeCountdown.feast($0, today) }.first }
        if let n = name, let i = goals.firstIndex(where: { $0.label.lowercased() == n.lowercased() }) { if let day { goals[i].day = day }; top = i }
        else if let day {
            // A day that Claude was asked about stands on top; the others stay, all of them: the list grows for it.
            if goals.count < TimeCountdown.most * 2 { goals.insert(TimeGoal(label: name ?? TimeText.text(day.noon, "dMMMM"), day: day), at: 0) }
        } else { top = goals.indices.filter { goals[$0].day >= today }.min { goals[$0].day < goals[$1].day } ?? 0 }
        if day != nil { GalleryStore.save("time-goals", goals) }

        under.wantsLayer = true; under.layer?.backgroundColor = white(0.16).cgColor
        add(label, days, unit, date, list, edit, more, head, grid, field, under, done, drop)
        edit.action = { [weak self] in self?.change(fresh: false) }
        more.action = { [weak self] in self?.change(fresh: true) }
        done.action = { [weak self] in self?.finish() }
        drop.action = { [weak self] in self?.remove() }
        head.onStep = { [weak self] in self?.head.set(15) }
        field.onReturn = { [weak self] _ in self?.finish() }
        draw(false)
        // Claude knows what for, but not when: the person picks the day.
        if day == nil, let n = name, !goals.contains(where: { $0.label.lowercased() == n.lowercased() }), goals.count < TimeCountdown.most { change(fresh: true); field.stringValue = clean(n, 60) }
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func arrive() { beat(60) { [weak self] in self?.turn() } }

    /// The number, the word after it, for a distance in days.
    private static func words(_ n: Int) -> (String, String) { n == 0 ? ("Today", "") : (TimeText.number(abs(n)), (abs(n) == 1 ? "day" : "days") + (n < 0 ? " ago" : "")) }
    /// As large as fits beside the word after it and the two buttons.
    private func size(_ w: (String, String)) -> CGFloat {
        guard !w.1.isEmpty else { return 40 }
        let room = (bounds.width > 0 ? bounds.width : wish - 32) - 64 - CardLook.width(w.1, islandFont(17, .medium))
        return [56, 48, 40, 34].first { TimeText.big(w.0, $0).size().width <= room } ?? 28
    }
    private var wide: CGFloat = 56, drawnOn: TimeDate?
    private func turn() { if drawnOn != TimeDate(now) { draw(true); onChange() } }
    private func draw(_ animated: Bool) {
        let today = TimeDate(now), g = shown, w = TimeCountdown.words(today.days(to: g.day))
        let wide = size(w)
        self.wide = wide; drawnOn = today
        days.style = { s in s == "Today" ? NSAttributedString(string: s, attributes: [.font: islandFont(wide, .semibold), .foregroundColor: petAccent]) : TimeText.big(s, wide) }
        days.set(w.0, animated: animated && isOn, fromZero: false)
        CardLook.words(unit, w.1, animated); CardLook.words(label, g.label, animated)
        CardLook.words(date, TimeText.text(g.day.noon, "EEEEdMMMMy"), animated)
        let rest = goals.indices.filter { $0 != top }.sorted { goals[$0].day < goals[$1].day }
        list.set(rest.map { i in
            let d = TimeCountdown.words(today.days(to: goals[i].day))
            return CardList.Row(title: goals[i].label, value: d.0 + (d.1.isEmpty ? "" : " " + d.1), action: { [weak self] in self?.top = i; self?.draw(true); self?.onChange() })
        })
    }
    private func change(fresh: Bool) {
        if fresh, goals.count >= TimeCountdown.most { return }
        editing = true; self.fresh = fresh || goals.isEmpty
        let g = shown
        field.stringValue = fresh || goals.isEmpty ? "" : g.label
        grid.today = TimeDate(now); grid.onPick = { [weak self] _ in self?.head.set(15); self?.ready() }
        grid.picked = fresh || goals.isEmpty ? nil : g.day
        let m = grid.picked ?? grid.today
        grid.show(m.y, m.m, animated: false)
        ready()
        onChange()
        CardKeys.take(window); window?.makeFirstResponder(field)
    }
    /// There is nothing to keep before a day is chosen.
    private func ready() { done.look = grid.picked == nil ? .pill : .accent; done.title = grid.picked == nil ? "Choose a day" : "Done"; done.alphaValue = grid.picked == nil ? 0.5 : 1 }
    private func finish() {
        guard editing, grid.picked != nil else { return }
        if let d = grid.picked {
            let typed = clean(field.stringValue, 60).trimmingCharacters(in: .whitespaces), g = TimeGoal(label: typed.isEmpty ? TimeText.text(d.noon, "dMMMM") : typed, day: d)
            if fresh { goals.append(g); top = goals.count - 1 } else if goals.indices.contains(top) { goals[top] = g }
            GalleryStore.save("time-goals", goals)
        }
        close()
    }
    private func remove() {
        if !fresh, goals.indices.contains(top) { goals.remove(at: top); top = 0; GalleryStore.save("time-goals", goals) }
        close()
    }
    private func close() { editing = false; CardKeys.release(window); draw(false); if CardLook.moves { CardLook.soften(self) }; onChange() }

    override func place(_ w: CGFloat) -> CGFloat {
        for v in [head, grid, field, under, done, drop] as [NSView] { v.isHidden = !editing }
        for v in [label, days, unit, date, list, edit, more] as [NSView] { v.isHidden = editing }
        if editing {
            field.frame = NSRect(x: -2, y: 0, width: w + 4, height: 22); under.frame = NSRect(x: 0, y: 26, width: w, height: 1)
            head.frame = NSRect(x: 0, y: 36, width: w, height: 28); head.set(15)
            grid.frame = NSRect(x: 0, y: 70, width: w, height: TimeGrid.height)
            let y = 70 + TimeGrid.height + 12, each = (w - 8) / 2
            drop.title = fresh ? "Cancel" : "Delete"
            drop.frame = NSRect(x: 0, y: y, width: each, height: 30); done.frame = NSRect(x: each + 8, y: y, width: each, height: 30)
            return y + 30
        }
        // The number first, then what it is for.
        let nw = days.width
        days.stand(-2, wide * 0.76, nw + 8); unit.stand(nw - 1, wide * 0.76, w - nw + 1 - 60)
        edit.frame = NSRect(x: w - 21, y: 0, width: 26, height: 26); more.frame = NSRect(x: w - 49, y: 0, width: 26, height: 26)
        more.isHidden = goals.isEmpty || goals.count >= TimeCountdown.most
        var y = wide * 0.76 + 14
        y += label.flow(0, y, w) + 2
        date.stand(0, y + 11, w); y += 16
        guard goals.count > 1 else { list.frame.size.height = 0; return y }
        y += 8; list.frame.origin = NSPoint(x: 0, y: y)
        return y + list.fit(w) - 4
    }
    override var tells: String {
        let today = TimeDate(now)
        return ([shown] + goals.enumerated().filter { $0.offset != top }.map(\.element)).map { g in
            let w = TimeCountdown.words(today.days(to: g.day)); return "\(g.label): \([w.0, w.1].filter { !$0.isEmpty }.joined(separator: " ")) (\(TimeText.text(g.day.noon, "dMMMMy")))"
        }.joined(separator: "\n")
    }
}

// MARK: - sun

/// The city a card is about. After a press on it another one can be typed.
private final class TimeWhere: NSView {
    private let key = IslandButton("", look: .plain) {}, field = CardField("Which city?", size: 12.5), pin = Glyph()
    private(set) var open = false
    /// Gets what was typed. The answer is a sentence when that is no city it knows.
    var onCity: (String) -> String? = { _ in nil }
    var onChange: () -> Void = {}
    private(set) var problem = ""
    private var watch: NSObjectProtocol?, name = ""
    override var isFlipped: Bool { true }
    init() {
        super.init(frame: .zero)
        pin.set("magnifyingglass", 11, .medium, CardLook.solid(0.52))
        for v in [key, field, pin] as [NSView] { addSubview(v) }
        key.action = { [weak self] in
            guard let self else { return }
            self.turn(true)
            CardKeys.take(self.window); self.window?.makeFirstResponder(self.field)
        }
        field.onEdit = { [weak self] _ in self?.tell("") }
        field.staysOpen = true          // a name that was not understood can be put right at once
        field.onReturn = { [weak self] s in
            guard let self else { return }
            let s = clean(s, 60).trimmingCharacters(in: .whitespaces)
            if let why = s.isEmpty ? nil : self.onCity(s) { self.tell(why) } else { self.close() }
        }
        // Escape, or a press somewhere else.
        watch = NotificationCenter.default.addObserver(forName: NSControl.textDidEndEditingNotification, object: field, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { if let self, self.open { self.turn(false) } }
        }
        turn(false)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    deinit { if let watch { NotificationCenter.default.removeObserver(watch) } }
    private func tell(_ s: String) { if s != problem { problem = s; onChange() } }
    private func close() { turn(false); CardKeys.release(window) }
    /// For an answer that took a while: nil closes the field, a sentence stays under it.
    func finish(_ why: String?) { if let why { tell(why) } else { close() } }
    func turn(_ on: Bool) {
        open = on; key.isHidden = on; field.isHidden = !on; pin.isHidden = !on
        if !on { field.stringValue = ""; problem = "" }
        onChange()
    }
    func set(_ n: String) { name = clean(n, 60); key.title = name; key.toolTip = "\(name). Press for another city." }
    /// Right-aligned on a line of `w` points, no wider than `free`; open, it takes the whole line.
    func fit(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, left: Bool = false, free: CGFloat = 1000) {
        frame = NSRect(x: x, y: y, width: w, height: 24)
        var short = name
        key.title = name
        while key.width - 12 > min(free, w), short.count > 3 { short.removeLast(); key.title = short.trimmingCharacters(in: .whitespaces) + "…" }
        let kw = key.width
        // (Its words end where the card's column ends: the light around them reaches further.)
        key.frame = NSRect(x: left ? -6 : w - kw + 6, y: 0, width: kw, height: 24)
        pin.frame = NSRect(x: 0, y: 2, width: 16, height: 20); field.frame = NSRect(x: 22, y: 3, width: w - 22, height: 18)
    }
}

/// The way of the sun through one day, with the horizon where it belongs: low in summer, high in winter. (Drawn is the
/// sine of its height, which makes a round arc everywhere on earth.)
private final class TimeArc: NSView {
    private let host = HostView(frame: .zero), sun = CAShapeLayer(), halo = CAShapeLayer()
    private var heights: [Double] = [], at = 0.0, up = true, came = false
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true; addSubview(host)
        for l in [halo, sun] { host.layer?.addSublayer(l) }
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    /// `at`: how much of the day is over, 0 to 1.
    func set(_ h: [Double], _ at: Double, up: Bool) { heights = h; self.at = at; self.up = up; needsDisplay = true; move() }
    override func layout() { super.layout(); host.frame = bounds; move() }

    private var top: Double { heights.max() ?? 1 }
    private var low: Double { heights.min() ?? -1 }
    private func y(_ h: Double) -> CGFloat { 9 + (bounds.height - 18) * CGFloat((top - h) / max(top - low, 0.01)) }
    private func point(_ t: Double) -> CGPoint {
        let k = min(max(t, 0), 1) * Double(heights.count - 1), i = min(Int(k), heights.count - 2), f = k - Double(i)
        return pt(bounds.width * CGFloat(t), y(heights[i] + (heights[i + 1] - heights[i]) * f))
    }
    private func move() {
        guard heights.count > 1, bounds.width > 0 else { return }
        let p = point(at)
        CardLook.still {
            for l in [sun, halo] { l.position = p }
            sun.path = ellipse(.zero, up ? 7 : 5, up ? 7 : 5); halo.path = ellipse(.zero, 13, 13)
            sun.fillColor = up ? petAccent.cgColor : CardLook.black.cgColor
            sun.strokeColor = up ? nil : white(0.6).cgColor; sun.lineWidth = up ? 0 : 1.8
            halo.fillColor = petAccent.withAlphaComponent(0.22).cgColor; halo.isHidden = !up
        }
        // The first time it comes along its way from the left edge.
        guard !came, window != nil else { return }
        came = true
        guard CardLook.moves, at > 0.02 else { return }
        let way = CGMutablePath(); way.move(to: point(0))
        for i in 1...60 { way.addLine(to: point(at * Double(i) / 60)) }
        for l in [sun, halo] {
            let a = CAKeyframeAnimation(keyPath: "position"); a.path = way; a.duration = 1.1; a.calculationMode = .paced
            a.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.1, 1)
            l.add(a, forKey: "come")
        }
    }
    override func draw(_ dirty: NSRect) {
        guard heights.count > 1 else { return }
        let line = NSBezierPath(), n = heights.count - 1, here = bounds.width * CGFloat(at)
        for i in 0...n { let p = pt(bounds.width * CGFloat(i) / CGFloat(n), y(heights[i])); if i == 0 { line.move(to: p) } else { line.line(to: p) } }
        line.lineWidth = 2.5; line.lineJoinStyle = .round; line.lineCapStyle = .round
        let edge = min(max(y(sin(TimeSun.edge.rad)), 0), bounds.height), above = NSRect(x: -4, y: -4, width: bounds.width + 8, height: edge + 4)
        func clipped(_ r: NSRect, _ f: () -> Void) { NSGraphicsContext.saveGraphicsState(); r.clip(); f(); NSGraphicsContext.restoreGraphicsState() }
        // Night, the day that is still to come, and what is over of it.
        clipped(NSRect(x: -4, y: edge, width: bounds.width + 8, height: bounds.height - edge + 4)) { white(0.16).setStroke(); line.stroke() }
        let body = line.copy() as! NSBezierPath; body.line(to: pt(bounds.width, bounds.height + 9)); body.line(to: pt(0, bounds.height + 9)); body.close()
        clipped(above) { white(0.05).setFill(); body.fill(); white(0.42).setStroke(); line.stroke() }
        clipped(above.intersection(NSRect(x: -4, y: -4, width: here + 4, height: 1000))) { petAccent.setStroke(); line.stroke() }
        if edge > 0, edge < bounds.height { white(0.22).setFill(); NSRect(x: 0, y: edge - 0.5, width: bounds.width, height: 1).fill() }
    }
}

private final class TimeSunBody: TimeBody {
    private let big = plainLabel(), what = islandLabel(12.5, .regular, 0.66), arc = TimeArc(frame: .zero), city = TimeWhere()
    private let rise = plainLabel(), length = plainLabel(), set = plainLabel(), riseWord = islandLabel(11, .regular, 0.52), lengthWord = islandLabel(11, .regular, 0.52), setWord = islandLabel(11, .regular, 0.52)
    private let notice = islandLabel(11.5, .regular, 0.66, lines: 3)
    private var spot: TimePlace?, lost: String?, coming = false, own = false
    private var missing: String { lost.map { "\(quoted($0)) is not on Nine’s list. Choose a large city nearby." } ?? "The time zone of this Mac belongs to no city. Choose one, and the sun has a place to rise." }

    override init(_ args: [String: Any]) {
        super.init(args)
        if let c = words("city", "place", "location") { spot = TimePlace.find(c); if spot == nil { lost = c } } else { own = true }
        add(big, what, arc, city, rise, length, set, riseWord, lengthWord, setWord, notice)
        city.onCity = { [weak self] s in
            guard let p = TimePlace.find(s) else { return "\(quoted(s)) is not on Nine’s list. Try the nearest large city." }
            self?.spot = p; self?.lost = nil; TimePlace.setHome(p); self?.turn(); return nil
        }
        city.onChange = { [weak self] in self?.onChange() }
        turn()
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func arrive() { beat(60) { [weak self] in self?.turn() } }

    private func turn() {
        if own { spot = TimePlace.here }            // on a journey it is another one
        guard let p = spot else { city.set("Choose a city"); notice.stringValue = missing; return }
        let n = now, today = TimeSun.day(n, p)
        var cal = Calendar(identifier: .gregorian); cal.timeZone = p.clock
        let start = cal.startOfDay(for: n), next = cal.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400), all = next.timeIntervalSince(start)
        arc.set((0...96).map { sin(TimeSun.height(start.addingTimeInterval(all * Double($0) / 96), p).rad) }, n.timeIntervalSince(start) / all, up: TimeSun.isDay(n, p))
        city.set(p.shown); notice.stringValue = ""
        let tomorrow = TimeSun.day(next.addingTimeInterval(3600), p), yesterday = TimeSun.day(start.addingTimeInterval(-3600), p)
        // What comes next: the end of the day, or the end of the night.
        let coming = [(today.rise, "until sunrise"), (today.set, "until sunset"), (tomorrow.rise, "until sunrise"), (tomorrow.set, "until sunset")].first { ($0.0 ?? .distantPast) > n }
        self.coming = coming != nil
        if let c = coming, let at = c.0 {
            big.attributedStringValue = TimeText.big(TimeText.left(at.timeIntervalSince(n)), 30); CardLook.words(what, c.1)
        } else {
            big.attributedStringValue = NSAttributedString(string: today.length > 0 ? "Midnight sun" : "Polar night", attributes: [.font: islandFont(24, .semibold), .foregroundColor: white(1)])
            CardLook.words(what, today.length > 0 ? "The sun does not set today." : "The sun does not rise today.")
        }
        func value(_ s: String) -> NSAttributedString { TimeText.big(s, 15, small: 11) }
        func minute(_ d: Date) -> Date { Date(timeIntervalSince1970: (d.timeIntervalSince1970 / 60).rounded() * 60) }
        rise.attributedStringValue = value(today.rise.map { TimeText.clock(minute($0), p.clock) } ?? ""); set.attributedStringValue = value(today.set.map { TimeText.clock(minute($0), p.clock) } ?? "")
        riseWord.stringValue = "Sunrise"; setWord.stringValue = "Sunset"
        if today.rise == nil {
            // Beyond the polar circles: the day on which that ends.
            riseWord.stringValue = ""; setWord.stringValue = ""
            for i in 1..<200 {
                guard let d = cal.date(byAdding: .day, value: i, to: start.addingTimeInterval(43_200)) else { break }
                let t = TimeSun.day(d, p)
                if t.rise != nil { let day = value(TimeText.text(d, "dMMM", p.clock)); if today.length > 0 { set.attributedStringValue = day; setWord.stringValue = "Next sunset" } else { rise.attributedStringValue = day; riseWord.stringValue = "Next sunrise" }; break }
            }
        }
        length.attributedStringValue = value(TimeText.span((today.length / 60).rounded() * 60, [.hours, .minutes]))
        // Longer or shorter than yesterday: the seconds count only while there are no minutes.
        let more = today.length - yesterday.length, size = abs(more) < 60 ? TimeText.span(abs(more), [.seconds]) : TimeText.span((abs(more) / 60).rounded() * 60, [.minutes])
        CardLook.words(lengthWord, today.rise == nil ? "of daylight" : abs(more) < 1 ? "as yesterday" : more > 0 ? "\(size) longer" : "\(size) shorter")
    }
    override func place(_ w: CGFloat) -> CGFloat {
        let some = spot != nil
        for v in [big, what, arc, rise, length, set, riseWord, lengthWord, setWord] as [NSView] { v.isHidden = !some }
        guard some else {
            city.fit(0, -4, w, left: true)
            notice.isHidden = false; notice.stringValue = city.problem.isEmpty ? missing : city.problem
            return 26 + notice.flow(0, 26, w)
        }
        notice.stringValue = city.problem; notice.isHidden = city.problem.isEmpty
        big.isHidden = city.open; what.isHidden = city.open
        city.fit(0, 0, w, free: max(w - big.need - 14, 70))
        big.stand(0, 23, w - 70); what.stand(0, 41, w)
        let top = max(54, 34 + notice.flow(0, 26, w))
        arc.frame = NSRect(x: 0, y: top, width: w, height: 92)
        let y = top + 92 + 22
        rise.stand(0, y, 90); riseWord.stand(0, y + 15, 90)
        set.stand(w - 90, y, 90, .right); setWord.stand(w - 90, y + 15, 90, .right)
        length.stand(w / 2 - 70, y, 140, .center); lengthWord.stand(w / 2 - 70, y + 15, 140, .center)
        return y + 19
    }
    override var tells: String {
        guard let spot else { return notice.stringValue }
        func ends(_ word: (String) -> String) -> String { [(riseWord, rise), (setWord, set)].filter { !$0.0.stringValue.isEmpty }.map { "\(word($0.0.stringValue)) \($0.1.stringValue)" }.joined(separator: ", ") }
        // (Where the sun stays up, or down, there is only the day on which that ends.)
        return with(city.problem, "\(spot.shown): \(big.stringValue)" + (coming ? " \(what.stringValue); \(ends { $0.lowercased() }), day \(length.stringValue) (\(lengthWord.stringValue))" : ". \(what.stringValue) \(ends { $0 })"))
    }
}

// MARK: - moon

/// The moon as it looks tonight: its real seas, and the edge between light and dark where it runs today.
private final class TimeDisc: NSView {
    var angle = 0.0 { didSet { if abs(angle - oldValue) > 0.05 { needsDisplay = true } } }
    var south = false { didSet { if south != oldValue { needsDisplay = true } } }
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    // Seas and craters in the moon's own square, -1 to 1, north up: middle, half axes, how dark (light when negative).
    private static let marks: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
        (-0.30, -0.48, 0.30, 0.25, 0.20), (0.27, -0.42, 0.19, 0.17, 0.20), (0.44, -0.14, 0.23, 0.18, 0.22), (0.74, -0.28, 0.095, 0.12, 0.22), (0.63, 0.10, 0.14, 0.18, 0.17), (0.42, 0.24, 0.10, 0.10, 0.15),
        (-0.62, -0.18, 0.24, 0.40, 0.17), (-0.36, 0.02, 0.22, 0.16, 0.13), (-0.18, 0.32, 0.22, 0.18, 0.16), (-0.54, 0.40, 0.12, 0.12, 0.18), (0.02, -0.16, 0.12, 0.08, 0.11), (-0.06, -0.74, 0.34, 0.07, 0.05),
        (-0.12, 0.72, 0.05, 0.05, -0.35), (-0.33, -0.16, 0.045, 0.045, -0.30), (-0.62, -0.12, 0.03, 0.03, -0.28),
    ]
    private func ball(_ c: CGPoint, _ r: CGFloat) {
        NSColor(srgbRed: 0.93, green: 0.92, blue: 0.895, alpha: 1).setFill()
        NSBezierPath(cgPath: ellipse(c, r, r)).fill()
        for m in TimeDisc.marks {
            // With soft edges.
            guard let g = NSGraphicsContext.current?.cgContext else { return }
            let ink = m.4 > 0 ? NSColor(srgbRed: 0.24, green: 0.24, blue: 0.27, alpha: 1) : .white
            let fade = [1, 0.85, 0].map { ink.withAlphaComponent(abs(m.4) * 1.9 * $0).cgColor } as CFArray
            guard let paint = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: fade, locations: [0, 0.5, 1]) else { return }
            g.saveGState()
            g.translateBy(x: c.x + m.0 * r, y: c.y + m.1 * r); g.scaleBy(x: m.2 * r * 1.35, y: m.3 * r * 1.35)
            g.drawRadialGradient(paint, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
            g.restoreGState()
        }
    }
    override func draw(_ dirty: NSRect) {
        let r = bounds.width / 2 - 1, c = pt(bounds.midX, bounds.midY)
        guard let g = NSGraphicsContext.current?.cgContext else { return }
        g.saveGState()
        // Seen from the southern half of the earth everything stands on its head.
        if south { g.translateBy(x: c.x, y: c.y); g.rotate(by: .pi); g.translateBy(x: -c.x, y: -c.y) }
        g.addPath(ellipse(c, r, r)); g.clip()
        g.saveGState(); g.setAlpha(0.13); g.beginTransparencyLayer(auxiliaryInfo: nil); ball(c, r); g.endTransparencyLayer(); g.restoreGState()
        // The lit part: from the limb on the sun's side to a half ellipse. While it grows that is the right side (north).
        let side: CGFloat = angle < 180 ? 1 : -1, inner = CGFloat(cos(angle.rad)), p = CGMutablePath()
        for i in 0...90 { let a = -CGFloat.pi / 2 + .pi * CGFloat(i) / 90; let q = pt(c.x + side * r * cos(a), c.y + r * sin(a)); if i == 0 { p.move(to: q) } else { p.addLine(to: q) } }
        for i in 0...90 { let a = CGFloat.pi / 2 - .pi * CGFloat(i) / 90; p.addLine(to: pt(c.x + side * r * inner * cos(a), c.y + r * sin(a))) }
        p.closeSubpath()
        g.setShadow(offset: .zero, blur: 5, color: NSColor(srgbRed: 0.93, green: 0.92, blue: 0.895, alpha: 0.55).cgColor)      // the edge is not sharp on the real one
        g.beginTransparencyLayer(auxiliaryInfo: nil)
        g.addPath(p); g.clip(); ball(c, r)
        g.endTransparencyLayer()
        g.restoreGState()
    }
}

private final class TimeMoonBody: TimeBody {
    private let disc = TimeDisc(), name = islandLabel(17, .semibold, 1, lines: 2), lit = plainLabel(), age = islandLabel(12, .regular, 0.52, lines: 2)
    private let rule = NSView(), a = islandLabel(11, .regular, 0.52), b = islandLabel(11, .regular, 0.52), first = islandLabel(13, .medium), second = islandLabel(13, .medium), firstIn = islandLabel(11.5, .regular, 0.52), secondIn = islandLabel(11.5, .regular, 0.52)
    private var facts: [(String, Date)] = []

    override init(_ args: [String: Any]) {
        super.init(args)
        rule.wantsLayer = true; rule.layer?.backgroundColor = white(0.1).cgColor
        add(disc, name, lit, age, rule, a, b, first, second, firstIn, secondIn)
        turn()
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func arrive() { beat(300) { [weak self] in self?.turn(); self?.onChange() } }

    static func name(_ angle: Double) -> String {
        // New, half and full last a day: half of what the moon goes in one, on each side.
        let near = 6.1
        if angle < near || angle > 360 - near { return "New moon" }
        if abs(angle - 90) < near { return "First quarter" }
        if abs(angle - 180) < near { return "Full moon" }
        if abs(angle - 270) < near { return "Last quarter" }
        return angle < 90 ? "Waxing crescent" : angle < 180 ? "Waxing gibbous" : angle < 270 ? "Waning gibbous" : "Waning crescent"
    }
    private func turn() {
        let n = now, k = TimeMoon.angle(n)
        disc.angle = k; disc.south = (TimePlace.clockHere?.lat ?? 50) < 0
        CardLook.words(name, TimeMoonBody.name(k))
        let share = TimeMoon.lit(k)
        lit.attributedStringValue = TimeText.big(TimeText.percent(share) + " lit", 15, small: 12.5)
        let phase = TimeMoonBody.name(k)
        CardLook.words(age, phase == "Full moon" ? "As bright as it gets" : phase == "New moon" ? "Not to be seen tonight" : k < 180 ? "Growing every night" : "Shrinking every night")
        let full = TimeMoon.next(full: true, after: n), new = TimeMoon.next(full: false, after: n)
        facts = [("Full moon", full), ("New moon", new)].sorted { $0.1 < $1.1 }
        for (i, l) in [(a, first, firstIn), (b, second, secondIn)].enumerated() {
            let f = facts[i], d = TimeDate(n).days(to: TimeDate(f.1))
            CardLook.words(l.0, f.0); CardLook.words(l.1, TimeText.text(f.1, "EEEdMMM"))
            CardLook.words(l.2, d == 0 ? "today, \(TimeText.clock(f.1))" : d == 1 ? "tomorrow, \(TimeText.clock(f.1))" : "in \(TimeText.number(d)) days")
        }
    }
    override func place(_ w: CGFloat) -> CGFloat {
        disc.frame = NSRect(x: -1, y: 0, width: 104, height: 104)
        let x: CGFloat = 121, h = fitHeight(name, w - x + 4), top = ((104 - h - 42) / 2).rounded()
        name.flow(x, top, w - x)
        lit.stand(x, top + h + 19, w - x); age.stand(x, top + h + 37, w - x)
        rule.frame = NSRect(x: 0, y: 118, width: w, height: 1)
        let half = w / 2 + 4
        a.stand(0, 140, half - 12); first.stand(0, 158, half - 12); firstIn.stand(0, 174, half - 12)
        b.stand(half, 140, w - half); second.stand(half, 158, w - half); secondIn.stand(half, 174, w - half)
        return 178
    }
    override var tells: String { "\(name.stringValue), \(lit.stringValue). " + facts.map { "\($0.0): \(TimeText.text($0.1, "EEEEdMMMM")), \(TimeText.clock($0.1))" }.joined(separator: ". ") }
}

// MARK: - calls and rings

/// One call by name at a moment, also while the card is folded away or closed. Nothing runs until then. Main thread.
private enum TimeBell {
    private static var calls: [String: (at: Date, run: () -> Void)] = [:], timers: [String: Timer] = [:], watching = false
    static func set(_ name: String, _ at: Date?, _ run: @escaping () -> Void = {}) {
        timers[name]?.invalidate(); timers[name] = nil; calls[name] = nil
        guard let at else { return }
        calls[name] = (at, run)
        arm(name)
        guard !watching else { return }
        watching = true
        // A timer's own clock stands still while the Mac sleeps, and does not notice when the time is set anew.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in calls.keys.forEach(arm) }
        NotificationCenter.default.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main) { _ in calls.keys.forEach(arm) }
    }
    private static func arm(_ name: String) {
        timers[name]?.invalidate()
        guard let c = calls[name] else { return }
        let t = Timer(fire: max(c.at, Date()), interval: 0, repeats: false) { _ in
            guard let c = calls[name] else { return }
            if c.at.timeIntervalSinceNow > 0.5 { arm(name); return }
            calls[name] = nil; timers[name] = nil
            c.run()
        }
        RunLoop.main.add(t, forMode: .common); timers[name] = t
    }

    private static var strokes = 0
    private(set) static var rung = 0            // for tests
    /// "Glass", as often as said, until someone answers (`hush`). Never in a test, and not while Claude9 is stopped.
    /// `begun`: the card has struck once by itself (TimeBody.rise).
    static func ring(_ times: Int = 1, _ volume: Float = 0.5, begun: Bool = false) { strokes = times; round += 1; strike(volume, round, silent: begun) }
    static func hush() { strokes = 0 }
    private static var round = 0
    private static func strike(_ volume: Float, _ mine: Int, silent: Bool = false) {
        guard strokes > 0, mine == round else { return }
        strokes -= 1; rung += 1
        if !silent, !testMode, !Safety.shared.stopped, let s = NSSound(named: "Glass")?.copy() as? NSSound { s.volume = volume; s.play() }
        if strokes > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { strike(volume, mine) } }
    }
}

/// A ring that empties clockwise. While it runs the system moves it: Claude9 does nothing for it.
private final class TimeRing: NSView {
    private let track = CAShapeLayer(), arc = CAShapeLayer()
    private let thick: CGFloat
    private var drawn = CGSize.zero, state: (gone: Double, left: Double?, at: Double, wall: Date) = (0, nil, 0, Date())
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    init(_ thick: CGFloat) {
        self.thick = thick
        super.init(frame: .zero)
        layer = CALayer(); wantsLayer = true
        for l in [track, arc] { l.fillColor = nil; l.lineWidth = thick; l.lineCap = .round; layer?.addSublayer(l) }
        track.strokeColor = white(0.13).cgColor; arc.strokeColor = petAccent.cgColor
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    var ink: NSColor = petAccent { didSet { CardLook.still { arc.strokeColor = ink.cgColor } } }
    override func layout() {
        super.layout()
        guard bounds.size != drawn else { return }
        drawn = bounds.size
        let r = min(bounds.width, bounds.height) / 2 - thick / 2, p = CGMutablePath()
        p.addArc(center: pt(bounds.midX, bounds.midY), radius: max(r, 1), startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: false)
        CardLook.still { for l in [track, arc] { l.path = p; l.frame = bounds } }
    }
    /// `gone`: the share that is empty now. `left`: the seconds until the rest is; nil: it stands still.
    func set(_ gone: Double, _ left: Double?, animated: Bool = true) {
        let gone = min(max(gone, 0), 1), now = CACurrentMediaTime()
        let runs = CardLook.moves ? left : nil
        // It is on its way there already. (Its own clock stands still while the Mac sleeps.)
        if let l = runs, let was = state.left, arc.animation(forKey: "sweep") != nil, abs((state.at + was) - (now + l)) < 0.3 { CardLook.still { arc.strokeStart = gone }; return }
        if runs == nil, state.left == nil, abs(state.gone - gone) < 0.0005 { return }
        let from = arc.presentation()?.strokeStart ?? arc.strokeStart
        state = (gone, runs, now, Date())
        CardLook.still { arc.strokeStart = gone; arc.isHidden = gone >= 0.9995 }
        arc.removeAllAnimations()
        if let l = runs, l > 0 {
            let a = CABasicAnimation(keyPath: "strokeStart"); a.fromValue = gone; a.toValue = 1; a.duration = l
            a.fillMode = .forwards; a.isRemovedOnCompletion = false
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 30, preferred: 20)
            arc.add(a, forKey: "sweep")
            // A minute more: it springs there while it goes on.
            if animated, window != nil, abs(from - gone) > 0.004 { let j = CardLook.springy("strokeStart", from - gone, 0, 0.5); j.isAdditive = true; arc.add(j, forKey: "jump") }
        } else if animated, CardLook.moves, window != nil, abs(from - gone) > 0.004 { arc.add(CardLook.springy("strokeStart", from, gone, 0.5), forKey: "fill") }
    }
    /// The card was away: what the system had started is gone.
    func forget() { arc.removeAllAnimations(); state.left = nil; state.gone = -1 }
}

/// "8:45", "1:02:03".
private func clockText(_ seconds: Double) -> String {
    let s = Duration.seconds(max(seconds, 0).rounded(.up))
    return s.formatted(.time(pattern: seconds.rounded(.up) >= 3600 ? .hourMinuteSecond : .minuteSecond))
}

/// The time in the middle of a ring, as large as it fits: "8:45" or "10:05:00".
private func ringTime(_ seconds: Double, _ size: CGFloat, _ room: CGFloat) -> NSAttributedString {
    let s = clockText(seconds)
    func made(_ z: CGFloat) -> NSAttributedString { NSAttributedString(string: s, attributes: [.font: CardLook.digits(z, .semibold), .foregroundColor: white(1), .kern: -0.6]) }
    let whole = made(size), w = whole.size().width
    return w <= room ? whole : made((size * room / w).rounded(.down))
}

// MARK: - timer

private struct TimeTimer: Codable, Equatable {
    var label = "", length = 300.0
    var end: Date?                      // it runs until then
    var left = 300.0                    // it stands, with so much left
    var over: Date?                     // it has rung
    func rest(_ now: Date) -> Double { over != nil ? 0 : max(end.map { $0.timeIntervalSince(now) } ?? left, 0) }
}

/// The timers themselves. They are moments in the store: a card only shows them. Main thread.
private enum TimeTimers {
    static let most = 10
    static var all: [TimeTimer] { GalleryStore.load("time-timers", [TimeTimer].self) ?? [] }
    static func set(_ t: [TimeTimer]) { GalleryStore.save("time-timers", t); arm() }
    /// Starts one, and says under which name. The same name again sets that timer anew; one without a name is told from
    /// another one without by its length. nil: there are so many that one of them would be lost for it.
    static func start(_ seconds: Double, _ label: String) -> String? {
        let s = min(max(seconds.rounded(), 1), 86_400), now = Date()
        // One that has rung makes room, unless it has a name and that was just now.
        let others = all.filter { t in t.over.map { !t.label.isEmpty && now.timeIntervalSince($0) < 600 } ?? true }
        func taken(_ n: String) -> Bool { others.contains { $0.label.lowercased() == n.lowercased() } }
        var name = label
        if name.isEmpty, taken("") {
            let long = TimeText.span(s, [.hours, .minutes, .seconds])
            name = long
            for i in 2...99 where taken(name) { name = "\(long) (\(TimeText.number(i)))" }
        }
        let rest = others.filter { $0.label.lowercased() != name.lowercased() }
        guard rest.count < TimeTimers.most else { return nil }
        TimeBell.hush()
        set([TimeTimer(label: name, length: s, end: now.addingTimeInterval(s), left: s)] + rest)
        return name
    }
    static var full: String { "\(TimeText.number(most)) timers are running. Cancel one of them first." }
    static func change(_ label: String, _ f: (inout TimeTimer) -> Void) {
        var a = all
        guard let i = a.firstIndex(where: { $0.label == label }) else { return }
        f(&a[i]); set(a)
    }
    static func remove(_ label: String) { TimeBell.hush(); set(all.filter { $0.label != label }) }

    /// Sets the call for the timer that ends first. After a start of Claude9 it is called once (GalleryTime.wake).
    static func arm() { TimeBell.set("timer", all.compactMap(\.end).min(), ring) }
    private static func ring() {
        var a = all, rang: TimeTimer?
        let now = Date()
        for i in a.indices { if let e = a[i].end, e <= now.addingTimeInterval(0.05) { a[i].end = nil; a[i].left = 0; a[i].over = e; rang = a[i] } }
        // One that ended half a day ago, while the Mac slept or Claude9 was not running, has nothing to say any more.
        a.removeAll { ($0.over ?? now).timeIntervalSince(now) < -43_200 }
        set(a)
        if let rang, a.contains(rang) { announce(rang.label) }
    }
    /// While Claude9 is stopped it brings no card and makes no sound: that waits until the person lets it go on.
    private static func announce(_ label: String) {
        guard !Safety.shared.stopped else { TimeBell.set("timer is up", Date().addingTimeInterval(2)) { announce(label) }; return }
        guard let over = all.first(where: { $0.label == label })?.over else { return }          // the person has seen to it
        let came = TimeTimerBody.called(label)
        // Long over, it is shown, but there is nothing to hurry to.
        if Date().timeIntervalSince(over) < 3600 { TimeBell.ring(3, begun: came) }
    }

    // What people write for hours, minutes and seconds. (A day is the most that a timer runs.)
    private static let units: [String: Double] = Dictionary([
        (3600, "h hr hrs hour hours std stunde stunden heure heures hora horas ora ore uur час часа часов ч godz godzina godziny godzin saat ساعة ساعات שעה שעות 時間 小时 小時 时 시간"),
        (60, "m min mins minute minutes minuten minuto minutos minuti minut minuta minuty minuter minutter dakika мин минута минуту минуты минут دقيقة دقائق דקה דקות 分 分钟 分鐘 分間 분"),
        (1, "s sec secs second seconds sek sekunde sekunden seconde secondes segundo segundos secondi seconden sekund sekunder saniye сек секунда секунду секунды секунд ثانية ثوان ثواني שנייה שניות 秒 초"),
        (86_400, "d day days tag tage tagen jour jours día días dia dias giorno giorni"), (604_800, "week weeks woche wochen semaine semaines semana semanas"),
    ].flatMap { u in u.1.split(separator: " ").map { (String($0), u.0 as Double) } }, uniquingKeysWith: { a, _ in a })
    /// In Chinese, Japanese and Korean nothing stands between the unit and what follows. The longest first.
    private static let joined = units.keys.filter { $0.unicodeScalars.first!.value > 0x3000 }.sorted { $0.count > $1.count }
    private static let spoken: [(String, String)] = [
        (#"\b(?:an|one|1) hour and a half\b|\b(?:one|1) and a half hours?\b|\banderthalb stunden\b"#, "90 min"), (#"\b(?:a )?half (?:an )?hour\b|\b(?:eine )?halbe stunde\b|\b(?:une )?demi[- ]?heure\b|\bmedia hora\b|\bmeia hora\b|\bmezz['’]?ora\b"#, "30 min"),
        (#"\b(?:a )?quarter (?:of an )?hour\b|\b(?:eine )?viertelstunde\b|\bquart d['’]heure\b|\bcuarto de hora\b"#, "15 min"), (#"\b(?:an|one) hour\b|\beine stunde\b|\bune heure\b|\buna hora\b|\bun['’]ora\b"#, "1 h"),
        (#"\b(?:a|one) minute\b|\beine minute\b|\bune minute\b|\bun minuto\b"#, "1 min"),
    ]
    /// "7", "1:30", "2 h", "90 s", "1 h 20 min", "1h30", "half an hour", and what it is for, behind it or before it: "12 pasta",
    /// "tea for 5 minutes".
    static func read(_ s: String) -> (seconds: Double, label: String)? {
        var t = western(String(s.prefix(200)))
        func swap(_ x: inout String, _ a: String, _ b: String) { x = x.replacingOccurrences(of: a, with: b, options: [.regularExpression, .caseInsensitive]) }
        for (a, b) in spoken { swap(&t, a, b) }
        // "1½ h", "2 and a half hours".
        for (a, b) in [("½", "5"), ("¼", "25"), ("¾", "75")] { swap(&t, #"(\d)\s?"# + a, "$1." + b); swap(&t, a, "0." + b) }
        swap(&t, #"\b(\d+) and a half\b"#, "$1.5")
        // "Set a timer for": that is clear.
        swap(&t, #"^\s*(?:please\s+)?(?:(?:set|start)\s+)?(?:(?:me|a|an|the|new)\s+)*(?:timer|countdown)\b[\s:,-]*"#, ""); swap(&t, #"^\s*(?:for|in|für|pour|para)\s+"#, "")
        t = t.trimmingCharacters(in: .whitespaces)
        func tidy(_ x: Substring) -> String {
            var l = String(x)
            swap(&l, #"^['’′″]{1,2}"#, "")         // "5'"
            for _ in 0..<2 { swap(&l, #"^[\s,;:.–、，：،-]*(?:(?:timer\b\s*)?(?:for|für|pour|para|per)\s+|timer\b)?|(?:\s(?:for|in|für|pour|para|per)|\btimer)?[\s,;:–、，：،-]*$"#, "") }
            return l.prefix(1).uppercased() + l.dropFirst()
        }
        var got = amount(t[...]).map { ($0.sum, tidy($0.rest)) }
        if got == nil {
            // What it is for comes first; then the time has to be all that follows.
            for i in t.indices where t[i].isNumber && i > t.startIndex && t[t.index(before: i)].isWhitespace {
                if let a = amount(t[i...]), tidy(a.rest).isEmpty { got = (a.sum, tidy(t[..<i])); break }
            }
        }
        guard let got, got.0 >= 1, got.0 <= 86_400 else { return nil }
        return got
    }
    /// The time at the beginning of some words, and what is left of them.
    private static func amount(_ t: Substring) -> (sum: Double, rest: Substring)? {
        if let r = t.range(of: #"^\d{1,4}:\d{1,2}(?::\d{1,2})?(?![\d:])"#, options: .regularExpression) { return (t[r].split(separator: ":").compactMap { Double($0) }.reduce(0) { $0 * 60 + $1 }, t[r.upperBound...]) }
        var rest = t, sum = 0.0, unit: Double?
        while let r = rest.range(of: #"^[\s,]*(?:(?:and|und|et|y|e)\s+)?\d{1,5}(?:[.,]\d+)?"#, options: .regularExpression) {
            // (From the first digit on: the comma of "1 h, 20 min" is no decimal one.)
            let digits = rest[r].drop { !$0.isNumber }.replacingOccurrences(of: ",", with: "."), after = rest[r.upperBound...]
            guard let n = Double(digits) else { break }
            let tail = after.drop { $0.isWhitespace || $0 == "-" }, word = joined.first { tail.hasPrefix($0) } ?? String(tail.prefix { $0.isLetter })
            if let u = units[word.lowercased()] {
                sum += n * u; unit = u; rest = tail.dropFirst(word.count)
                if rest.first == "." { rest.removeFirst() }
                continue
            }
            // A number alone is minutes. ("10-15 min" is no time to count down from.)
            guard let u = unit else { return after.range(of: #"^\s*[-–]\s*\d"#, options: .regularExpression) == nil ? (n * 60, after) : nil }
            // "1h30", "1 h 30", "1 min 30": the next smaller unit. But in "10 min 7 up" the number belongs to the name.
            if u == 3600 || u == 60, n < 60, rest.first?.isNumber == true || tail.isEmpty || (u == 3600 && digits.count == 2) { sum += n * u / 60; rest = after }
            break
        }
        return unit == nil ? nil : (sum, rest)
    }
}

private final class TimeTimerBody: TimeBody {
    private static let living = NSHashTable<TimeTimerBody>.weakObjects()
    private let ring = TimeRing(9), time = plainLabel(), name = islandLabel(13, .medium, 0.66), until = islandLabel(12, .regular, 0.52), bell = Glyph()
    private let main = IslandButton("Pause", look: .accent) {}, more = IslandButton("+" + TimeText.span(60, [.minutes]), look: .pill) {}, stop = IslandButton("Cancel", look: .pill) {}, another = TimeIcon("plus", "Another timer", 12.5)
    private let list = CardList(), field = CardField("Or type “7 tea” or “1:30”", size: 12.5), glass = Glyph(), notice = islandLabel(11.5, .regular, 0.66, lines: 2)
    private var presets: [IslandButton] = []
    private var label: String?          // the timer on show; nil: one is being chosen
    private var mine: TimeTimer? { label.flatMap { l in TimeTimers.all.first { $0.label == l } } }

    override init(_ args: [String: Any]) {
        super.init(args)
        let secs = (seconds(60, "minutes", "minute", "min") ?? 0) + (seconds(1, "seconds", "second", "sec") ?? 0) + (seconds(3600, "hours", "hour") ?? 0)
        let given = words("label", "name", "for", "title").map { clean($0, 60) } ?? ""
        let asked = secs >= 1 ? (secs, given) : words("duration", "length", "time").flatMap(TimeTimers.read).map { ($0.seconds, given.isEmpty ? $0.label : given) }
        if let a = asked { label = TimeTimers.start(a.0, a.1); if label == nil { notice.stringValue = TimeTimers.full } }
        else { label = TimeTimerBody.first(TimeTimers.all) }

        presets = [1, 3, 5, 10, 15, 20, 30, 60].map { m in
            IslandButton(TimeText.span(Double(m) * 60, [.minutes]), look: .pill) { [weak self] in self?.begin(Double(m) * 60, "") }
        }
        presets.forEach { add($0) }
        add(ring, name, time, until, bell, main, more, stop, another, list, field, glass, notice)
        glass.set("keyboard", 11, .medium, CardLook.solid(0.52))
        main.action = { [weak self] in self?.press() }
        more.action = { [weak self] in self?.extend() }
        stop.action = { [weak self] in self?.cancel() }
        another.action = { [weak self] in self?.turn(to: nil) }
        field.staysOpen = true
        field.onReturn = { [weak self] s in
            guard let self else { return }
            guard !s.trimmingCharacters(in: .whitespaces).isEmpty else { CardKeys.release(self.window); return }
            guard let t = TimeTimers.read(clean(s, 60)) else { self.notice.stringValue = "Write how long, like “7”, “1:30” or “2 h”. A day is the most."; self.onChange(); return }
            self.field.stringValue = ""; CardKeys.release(self.window); self.begin(t.seconds, t.label)
        }
        field.onEdit = { [weak self] _ in if let self, !self.notice.stringValue.isEmpty { self.notice.stringValue = ""; self.onChange() } }
        TimeTimerBody.living.add(self)
        TimeTimers.arm()
        show(false)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func arrive() { ring.forget(); tempo() }
    /// (Closed while it rings: that is an answer too.)
    override func rest() { ring.forget(); if mine?.over != nil { TimeBell.hush() } }

    /// One that has rung comes first, then the one that ends next.
    private static func first(_ a: [TimeTimer]) -> String? { (a.filter { $0.over != nil }.first ?? a.min { $0.rest(Date()) < $1.rest(Date()) })?.label }
    /// A timer has rung: its card comes to the top, or back. True: the card itself has struck the bell once.
    static func called(_ label: String) -> Bool {
        // The card on show before one that is folded away; one that is being closed is still there for a moment, but stays away.
        func rank(_ b: TimeTimerBody) -> Int { (b.isOn ? 0 : 2) + (b.label == label ? 0 : 1) }
        let cards = living.allObjects.filter { $0.superview != nil }.sorted { rank($0) < rank($1) }
        for b in cards.dropFirst() where b.label == label { b.turn(to: label) }
        for b in cards { b.turn(to: label); if b.rise() { return true } }
        if uiEnabled, let i = Gallery.item("timer") { Gallery.show(i) }
        return false
    }

    private func begin(_ s: Double, _ l: String) {
        guard let n = TimeTimers.start(s, l) else { notice.stringValue = TimeTimers.full; onChange(); return }
        notice.stringValue = ""; turn(to: n)
    }
    private func turn(to l: String?) { label = l; if isOn { tempo() } else { show(false) } }
    private func press() {
        guard let t = mine else { return }
        if t.over != nil { TimeTimers.remove(t.label); turn(to: TimeTimerBody.first(TimeTimers.all)); return }
        TimeTimers.change(t.label) { x in if let e = x.end { x.left = max(e.timeIntervalSinceNow, 0); x.end = nil } else { x.end = Date().addingTimeInterval(x.left) } }
        tempo()
    }
    private func extend() {
        guard let t = mine else { return }
        TimeBell.hush()
        TimeTimers.change(t.label) { x in
            if x.over != nil { x.length = 60; x.over = nil; x.end = Date().addingTimeInterval(60); return }
            x.length = min(x.length + 60, 86_400)
            if let e = x.end { x.end = min(e.addingTimeInterval(60), Date().addingTimeInterval(86_400)) } else { x.left = min(x.left + 60, 86_400) }
        }
        tempo()
    }
    private func cancel() {
        guard let t = mine else { return }
        if t.over != nil { begin(t.length, t.label); return }           // "Again"
        TimeTimers.remove(t.label); turn(to: TimeTimerBody.first(TimeTimers.all))
    }

    /// The whole state, from the store.
    private var drawn: [String] = []
    private func show(_ animated: Bool) {
        let t = mine, now = Date()
        if t == nil, label != nil { label = nil }
        let others = TimeTimers.all.filter { $0.label != t?.label }
        list.set(others.map { o in
            CardList.Row(symbol: o.over != nil ? "bell.fill" : o.end == nil ? "pause.fill" : "timer", title: o.label.isEmpty ? "Timer" : o.label, value: o.over != nil ? "Time’s up" : clockText(o.rest(now)),
                         ink: o.over != nil ? petAccent : nil, action: { [weak self] in self?.turn(to: o.label) })
        })
        if let t {
            time.attributedStringValue = ringTime(t.rest(now) - 0.02, 42, 116)
            CardLook.words(name, t.over != nil ? "Time’s up" : t.label, animated && isOn)
            name.textColor = white(t.over != nil ? 1 : 0.66); name.font = islandFont(t.over != nil ? 17 : 13, t.over != nil ? .semibold : .medium)
            let since = now.timeIntervalSince(t.over ?? now)
            CardLook.words(until, t.over != nil ? (t.label.isEmpty ? "" : t.label + ", ") + (since < 60 ? "just now" : TimeText.span(since) + " ago") : t.end.map { "until " + TimeText.clock($0) } ?? "paused", animated && isOn)
            bell.set(t.over != nil ? "bell.fill" : nil, 30, .semibold, petAccent)
            main.title = t.over != nil ? "Done" : t.end == nil ? "Resume" : "Pause"; stop.title = t.over != nil ? "Again" : "Cancel"
            ring.set(t.over != nil ? 0 : 1 - t.rest(now) / max(t.length, 1), t.over == nil && t.end != nil && isOn ? t.rest(now) : nil, animated: animated)
        }
        let look = [t == nil ? "choose" : "\(t!.over != nil)", others.map(\.label).joined(separator: "|"), "\(others.count)"]
        if look != drawn { drawn = look; if animated, isOn { CardLook.soften(self) }; onChange() } else if bounds.width > 0 { _ = place(bounds.width) }
    }
    /// A beat only while something counts, on the full seconds of the timer on show.
    private func tempo() {
        guard isOn else { return }
        if let e = mine?.end ?? TimeTimers.all.compactMap(\.end).min() { beat(1, from: e) { [weak self] in self?.show(true) } }
        else if let o = mine?.over { beat(30, from: o) { [weak self] in self?.show(true) } }
        else { quiet(); show(true) }
    }

    override func place(_ w: CGFloat) -> CGFloat {
        let t = mine, some = t != nil, over = t?.over != nil
        for v in [ring, name, until, main, more, stop] as [NSView] { v.isHidden = !some }
        time.isHidden = !some || over; bell.isHidden = !over; another.isHidden = !some || TimeTimers.all.count >= TimeTimers.most
        for v in presets { v.isHidden = some }
        for v in [field, glass, notice] as [NSView] { v.isHidden = some }
        var y: CGFloat
        if some {
            let d: CGFloat = 156, x = ((w - d) / 2).rounded()
            ring.frame = NSRect(x: x, y: 0, width: d, height: d)
            another.frame = NSRect(x: w - 21, y: -2, width: 26, height: 26)
            if over {
                bell.frame = NSRect(x: x, y: 34, width: d, height: 36)
                name.stand(x + 14, 94, d - 28, .center); until.stand(x + 26, 113, d - 52, .center)
            } else {
                time.stand(x + 10, d / 2 + 14, d - 20, .center)
                name.stand(x + 28, d / 2 - 26, d - 56, .center); until.stand(x + 20, d / 2 + 36, d - 40, .center)
            }
            y = d + 14
            let each = ((w - 16) / 3).rounded(.down)
            for (i, b) in [stop, main, more].enumerated() { b.frame = NSRect(x: CGFloat(i) * (each + 8), y: y, width: i == 2 ? w - 2 * (each + 8) : each, height: 32) }
            y += 32
        } else {
            let each = ((w - 24) / 4).rounded(.down)
            for (i, b) in presets.enumerated() { b.frame = NSRect(x: CGFloat(i % 4) * (each + 8), y: CGFloat(i / 4) * 40, width: i % 4 == 3 ? w - 3 * (each + 8) : each, height: 32) }
            glass.frame = NSRect(x: 0, y: 84, width: 18, height: 20); field.frame = NSRect(x: 26, y: 85, width: w - 26, height: 18)
            let h = notice.flow(28, 106, w - 28)
            y = 104 + (h > 0 ? h + 4 : 0)
        }
        list.isHidden = list.rows.isEmpty
        guard !list.rows.isEmpty else { return y }
        list.frame.origin = NSPoint(x: 0, y: y + 8)
        return y + 8 + list.fit(w) - 4
    }
    override var tells: String {
        let a = TimeTimers.all, now = Date()
        // Seconds only in the last hour.
        func left(_ s: Double) -> String { s > 3599.5 ? TimeText.span((s / 60).rounded(.up) * 60, [.hours, .minutes]) : TimeText.span(s, [.minutes, .seconds]) }
        return with(mine == nil ? notice.stringValue : "", a.isEmpty ? "No timer is running." : a.map { t in (t.label.isEmpty ? "Timer" : t.label) + ": " + (t.over != nil ? "time is up" : left(t.rest(now)) + (t.end == nil ? " left, paused" : " left, until " + TimeText.clock(t.end!))) }.joined(separator: "\n"))
    }
}

// MARK: - stopwatch

private struct TimeRun: Codable, Equatable {
    var start: Date?, before = 0.0              // running since, and what was measured before that
    var laps: [Double] = []                     // the whole time at the end of each lap
    func total(_ now: Date) -> Double { before + (start.map { now.timeIntervalSince($0) } ?? 0) }
}

private final class TimeStopwatch: TimeBody {
    private final class Lap: NSView {
        let name = islandLabel(12.5, .regular, 0.66), lap = plainLabel(), all = plainLabel()
        var column: CGFloat = 84            // of the whole time; the same in every line
        override var isFlipped: Bool { true }
        init() { super.init(frame: .zero); for v in [name, lap, all] { addSubview(v) } }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func layout() {
            super.layout()
            let x = bounds.width - column, n = min(name.need, 80)
            name.stand(0, 15, 80); lap.stand(n + 8, 15, x - n - 16, .right); all.stand(x, 15, column, .right)
        }
    }
    private let time = plainLabel(), main = IslandButton("Start", look: .accent) {}, other = IslandButton("Lap", look: .pill) {}, rest = islandLabel(11.5, .regular, 0.52), rule = NSView()
    private var rows: [Lap] = [], run: TimeRun, still = 0.0
    private static let most = 5

    override init(_ args: [String: Any]) {
        run = GalleryStore.load("time-stopwatch", TimeRun.self) ?? TimeRun()
        super.init(args)
        rule.wantsLayer = true; rule.layer?.backgroundColor = white(0.1).cgColor
        add(time, main, other, rule, rest)
        main.action = { [weak self] in
            guard let self else { return }
            let n = Date()
            if self.run.start != nil { self.run.before = max(self.run.total(n), 0); self.run.start = nil } else { self.run.start = n }
            self.keep()
        }
        other.action = { [weak self] in
            guard let self else { return }
            if self.run.start != nil { self.run.laps.append(self.run.total(Date())) } else { self.run = TimeRun() }
            self.keep()
        }
        lapsDrawn()
        tick()
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func arrive() { go() }
    private func keep() { GalleryStore.save("time-stopwatch", run); lapsDrawn(); go(); onChange() }
    /// Thirty times a second, but only while it runs; once a second for those who want less motion.
    private func go() {
        guard isOn, let s = run.start else { quiet(); tick(); return }
        if CardLook.moves { beat(1.0 / 30) { [weak self] in self?.tick() } } else { beat(1, from: s.addingTimeInterval(-run.before)) { [weak self] in self?.tick() } }
    }
    /// "1:02.34"; without the hundredths where nothing is to flicker.
    private static func text(_ s: Double, _ fine: Bool = true) -> String {
        let d = Duration.milliseconds(Int64((max(s, 0) * 1000 + 0.001).rounded(.down))), f = fine ? 2 : 0
        return d.formatted(.time(pattern: s >= 3600 ? .hourMinuteSecond(padHourToLength: 1, fractionalSecondsLength: f, roundFractionalSeconds: .down) : .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: f, roundFractionalSeconds: .down)))
    }
    /// A lap from one moment to another, in the hundredths that are shown for both: then the numbers on the card add up.
    private static func lap(_ a: Double, _ b: Double) -> Double {
        func cents(_ s: Double) -> Double { (max(s, 0) * 100 + 0.0001).rounded(.down) }
        return max(cents(b) - cents(a), 0) / 100
    }
    private var laps: [Double] { run.laps.enumerated().map { TimeStopwatch.lap($0 == 0 ? 0 : run.laps[$0 - 1], $1) } }
    override func tick() {
        let t = run.total(Date()), fine = CardLook.moves || run.start == nil, s = TimeStopwatch.text(t, fine), a = NSMutableAttributedString(string: s, attributes: [.font: CardLook.digits(t >= 3600 ? 40 : 52, .semibold), .foregroundColor: white(1), .kern: -0.8])
        // The hundredths are there to be exact, not to be read: smaller and dimmer.
        if fine, let p = s.lastIndex(where: { !$0.isNumber }) { a.addAttributes([.font: CardLook.digits(t >= 3600 ? 26 : 32, .medium), .foregroundColor: white(0.52)], range: NSRange(p..., in: s)) }
        time.attributedStringValue = a
        if let l = rows.first, run.start != nil, !run.laps.isEmpty { l.lap.attributedStringValue = TimeStopwatch.cell(TimeStopwatch.lap(run.laps.last ?? 0, t), white(1), fine); l.all.attributedStringValue = TimeStopwatch.cell(t, white(0.52), fine); l.needsLayout = true; level() }
    }
    /// The lap that is running, or was when it was stopped: nobody has pressed "Lap" at its end, but it counts.
    private func open(_ now: Date) -> Double? { run.laps.last.map { TimeStopwatch.lap($0, run.total(now)) }.flatMap { run.start != nil || $0 > 0 ? $0 : nil } }
    private func level() { let c = max(84, rows.map(\.all.need).max() ?? 0); for r in rows where abs(r.column - c) > 0.5 { r.column = c; r.needsLayout = true } }
    private static func cell(_ s: Double, _ ink: NSColor, _ fine: Bool = true) -> NSAttributedString { NSAttributedString(string: text(s, fine), attributes: [.font: CardLook.digits(12.5, .medium), .foregroundColor: ink]) }

    /// The newest lap on top. The fastest is green and the slowest red, once there are enough to compare.
    private func lapsDrawn() {
        let each = laps
        var lines: [(Int, Double, Double, NSColor)] = each.enumerated().map { i, d in
            (i + 1, d, run.laps[i], each.count < 3 ? white(1) : d == each.min() ? CardLook.green : d == each.max() ? CardLook.red : white(1))
        }
        if let o = open(Date()) { lines.append((run.laps.count + 1, o, run.total(Date()), white(1))) }
        let shown = lines.suffix(TimeStopwatch.most).reversed()
        while rows.count > shown.count { rows.removeLast().removeFromSuperview() }
        while rows.count < shown.count { let r = Lap(); rows.append(r); addSubview(r) }
        for (r, l) in zip(rows, shown) {
            r.name.stringValue = "Lap \(TimeText.number(l.0))"
            r.lap.attributedStringValue = TimeStopwatch.cell(l.1, l.3); r.all.attributedStringValue = TimeStopwatch.cell(l.2, white(0.52)); r.needsLayout = true
        }
        level()
        let more = lines.count - shown.count
        rest.stringValue = more > 0 ? "\(TimeText.number(more)) earlier" : ""
        main.title = run.start != nil ? "Stop" : run.before > 0 ? "Resume" : "Start"
        other.title = run.start == nil && run.before > 0 ? "Reset" : "Lap"
        other.alphaValue = run.start == nil && run.before == 0 ? 0.4 : 1
    }
    override func place(_ w: CGFloat) -> CGFloat {
        time.stand(-1, 42, w + 2)
        let each = (w - 8) / 2
        other.frame = NSRect(x: 0, y: 60, width: each, height: 32); main.frame = NSRect(x: each + 8, y: 60, width: each, height: 32)
        rule.isHidden = rows.isEmpty; rest.isHidden = rest.stringValue.isEmpty
        guard !rows.isEmpty else { return 92 }
        rule.frame = NSRect(x: 0, y: 105, width: w, height: 1)
        var y: CGFloat = 112
        for r in rows { r.frame = NSRect(x: 0, y: y, width: w, height: 22); y += 22 }
        if !rest.isHidden { rest.stand(0, y + 13, w); y += 18 }
        return y
    }
    override var tells: String {
        let n = Date()
        return TimeStopwatch.text(run.total(n)) + (run.start != nil ? ", running" : "") + laps.enumerated().map { "\nLap \(TimeText.number($0 + 1)): \(TimeStopwatch.text($1))" }.joined()
            + (open(n).map { "\nLap \(TimeText.number(run.laps.count + 1))\(run.start != nil ? " so far" : ""): \(TimeStopwatch.text($0))" } ?? "")
    }
}

// MARK: - pomodoro

/// Work and breaks in turn. The break begins by itself; the next round waits for the person, so that only rounds they
/// really began are counted.
private struct TimePomo: Codable, Equatable {
    var work = 25.0, pause = 5.0            // minutes
    var resting = false, round = 0          // rounds finished in this set of four
    var whole = 1500.0, left = 1500.0       // of the part that is on: all its seconds, and those left while it stands
    var end: Date?                          // it runs until then
    var day = "", done = 0, minutes = 0.0   // finished today
    var long: Bool { resting && round >= 4 }
    var fresh: Bool { end == nil && left > whole - 0.5 }
    func rest(_ now: Date) -> Double { max(end.map { $0.timeIntervalSince(now) } ?? left, 0) }

    /// Work or a break, from the beginning. Every fourth break is three times as long. `at`: it runs from then on.
    mutating func begin(resting r: Bool, at: Date?) {
        resting = r
        whole = (r ? round >= 4 ? pause * 3 : pause : work) * 60; left = whole
        end = at?.addingTimeInterval(whole)
    }
    /// The part that runs was over at that moment.
    mutating func next(_ at: Date) {
        if resting { if long { round = 0 }; begin(resting: false, at: nil); return }
        let d = TimeDate(at).key
        if day != d { day = d; done = 0; minutes = 0 }
        done += 1; minutes += whole / 60; round = min(round + 1, 4)
        begin(resting: true, at: at)
    }
}

private final class TimePomodoro: TimeBody {
    private static let living = NSHashTable<TimePomodoro>.weakObjects()
    private static var state: TimePomo {
        get { GalleryStore.load("time-pomodoro", TimePomo.self) ?? TimePomo() }
        set { GalleryStore.save("time-pomodoro", newValue); arm() }
    }
    /// After a start of Claude9 it is called once (GalleryTime.wake).
    static func arm() { TimeBell.set("pomodoro", state.end, called) }
    private static func called() {
        var s = state, late = 0.0, rang = false
        while let e = s.end, e <= Date().addingTimeInterval(0.05) { late = -e.timeIntervalSinceNow; s.next(e); rang = true }
        guard rang else { arm(); return }
        state = s
        for b in living.allObjects { b.tempo() }
        // What ended long ago, while the Mac slept, is only written down.
        if late < 120 { announce(Date()) }
    }
    /// While Claude9 is stopped it brings no card and makes no sound: that waits until the person lets it go on.
    private static func announce(_ since: Date) {
        guard Date().timeIntervalSince(since) < 120 else { return }
        guard !Safety.shared.stopped else { TimeBell.set("pomodoro is up", Date().addingTimeInterval(2)) { announce(since) }; return }
        // (One that is being closed is still there for a moment, but does not come back.)
        let came = living.allObjects.filter { $0.superview != nil }.sorted { $0.isOn && !$1.isOn }.contains { $0.rise() }
        TimeBell.ring(state.resting ? 2 : 1, begun: came)
        if !came, uiEnabled, let i = Gallery.item("pomodoro") { Gallery.show(i) }
    }

    private let ring = TimeRing(9), time = plainLabel(), phase = islandLabel(13, .semibold), what = islandLabel(12, .regular, 0.52), today = islandLabel(12, .regular, 0.52), dots = HostView(frame: .zero)
    private let main = IslandButton("Start", look: .accent) {}, skip = IslandButton("Skip", look: .pill) {}, reset = IslandButton("Reset", look: .pill) {}

    override init(_ args: [String: Any]) {
        super.init(args)
        var s = TimePomodoro.state
        let least = testMode ? 0.01 : 1, w = seconds(60, "work", "focus", "minutes").map { min(max($0 / 60, least), 180) }, p = seconds(60, "break", "rest", "pause").map { min(max($0 / 60, least), 60) }
        // Other lengths hold for what has not begun yet.
        if (w ?? s.work) != s.work || (p ?? s.pause) != s.pause { let f = s.fresh; s.work = w ?? s.work; s.pause = p ?? s.pause; if f { s.begin(resting: s.resting, at: nil) }; TimePomodoro.state = s }
        for _ in 0..<4 { let l = CALayer(); l.cornerRadius = 3; dots.layer?.addSublayer(l) }
        add(ring, time, phase, what, dots, today, main, skip, reset)
        main.action = { [weak self] in
            var s = TimePomodoro.state
            TimeBell.hush()
            if let e = s.end { s.left = max(e.timeIntervalSinceNow, 0); s.end = nil } else { s.end = Date().addingTimeInterval(s.left) }
            TimePomodoro.state = s; self?.tempo()
        }
        skip.action = { [weak self] in
            var s = TimePomodoro.state
            TimeBell.hush()
            // A break that is skipped leads to the next round, a round that is skipped does not count.
            if s.resting { s.next(Date()) } else { s.begin(resting: true, at: Date()) }
            TimePomodoro.state = s; self?.tempo()
        }
        reset.action = { [weak self] in
            var s = TimePomodoro.state
            TimeBell.hush()
            s.round = 0; s.begin(resting: false, at: nil)
            TimePomodoro.state = s; self?.tempo()
        }
        TimePomodoro.living.add(self)
        TimePomodoro.arm()
        show(false)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func arrive() { ring.forget(); tempo() }
    override func rest() { ring.forget() }
    private func tempo() {
        guard isOn else { show(false); return }
        if let e = TimePomodoro.state.end { beat(1, from: e) { [weak self] in self?.show(true) } } else { quiet(); show(true) }
    }
    private func show(_ animated: Bool) {
        let s = TimePomodoro.state, n = Date(), a = animated && isOn
        time.attributedStringValue = ringTime(s.rest(n) - 0.02, 40, 116)
        CardLook.words(phase, s.resting ? s.long ? "Long break" : "Break" : "Focus", a)
        CardLook.words(what, s.end.map { "until " + TimeText.clock($0) } ?? (!s.fresh ? "paused" : s.resting ? "ready" : "round \(TimeText.number(s.round + 1)) of \(TimeText.number(4))"), a)
        // The orange is for work. A break is white and quiet.
        ring.ink = s.resting ? white(0.75) : petAccent
        ring.set(1 - s.rest(n) / max(s.whole, 1), s.end != nil && isOn ? s.rest(n) : nil, animated: animated)
        CardLook.still {
            for (i, l) in (dots.layer?.sublayers ?? []).enumerated() { l.backgroundColor = (i < s.round ? petAccent : i == s.round && !s.resting ? white(0.5) : white(0.16)).cgColor }
        }
        main.title = s.end != nil ? "Pause" : s.fresh ? "Start" : "Resume"
        CardLook.words(today, s.day == TimeDate(n).key && s.done > 0 ? "\(TimeText.number(s.done)) \(s.done == 1 ? "round" : "rounds") today, \(TimeText.span(s.minutes * 60, [.hours, .minutes]))" : "\(TimeText.span(s.work * 60, [.minutes])) of work, \(TimeText.span(s.pause * 60, [.minutes])) of rest", a)
        if bounds.width > 0 { _ = place(bounds.width) }
    }
    override func place(_ w: CGFloat) -> CGFloat {
        let d: CGFloat = 156, x = ((w - d) / 2).rounded()
        ring.frame = NSRect(x: x, y: 0, width: d, height: d)
        phase.stand(x + 28, d / 2 - 26, d - 56, .center); time.stand(x + 10, d / 2 + 14, d - 20, .center); what.stand(x + 20, d / 2 + 36, d - 40, .center)
        let y = d + 13, all: CGFloat = 4 * 22 + 3 * 6
        dots.frame = NSRect(x: ((w - all) / 2).rounded(), y: y, width: all, height: 6)
        CardLook.still { for (i, l) in (dots.layer?.sublayers ?? []).enumerated() { l.frame = CGRect(x: CGFloat(i) * 28, y: 0, width: 22, height: 6) } }
        today.stand(0, y + 25, w, .center)
        let each = ((w - 16) / 3).rounded(.down)
        for (i, b) in [reset, main, skip].enumerated() { b.frame = NSRect(x: CGFloat(i) * (each + 8), y: y + 41, width: i == 2 ? w - 2 * (each + 8) : each, height: 32) }
        return y + 73
    }
    override var tells: String {
        let s = TimePomodoro.state, n = Date()
        return "\(phase.stringValue), \(TimeText.span(s.rest(n), [.minutes, .seconds])) left, \(what.stringValue). \(today.stringValue)."
    }
}

// MARK: - rest for the eyes

/// Twenty minutes at the screen, then twenty seconds of looking far away. Closing the card ends it.
private final class TimeEyes: TimeBody {
    private static weak var last: TimeEyes?
    private static var owner: ObjectIdentifier?
    private enum Phase { case working, resting, paused, away }
    private static let work = 1200.0, look = 20.0, awayAfter = 300.0
    private struct Kept: Codable { var due: Date?, left: Double, day: String, breaks: Int }

    private let ring = TimeRing(7), big = plainLabel(), small = islandLabel(11, .medium, 0.6), head = islandLabel(15, .semibold, 1, lines: 2), note = islandLabel(12, .regular, 0.52, lines: 3)
    private let main = IslandButton("Rest now", look: .pill) {}, other = IslandButton("Pause", look: .pill) {}
    private var phase = Phase.working, due = Date(), left = TimeEyes.work, day = "", breaks = 0, begun = (wall: Date(), awake: clock_gettime_nsec_np(CLOCK_UPTIME_RAW))

    override init(_ args: [String: Any]) {
        super.init(args)
        due = Date().addingTimeInterval(TimeEyes.work)
        if let k = GalleryStore.load("time-eyes", Kept.self) {
            (day, breaks) = (k.day, k.breaks)
            // Shown again, or after a restart: it goes on where it was, if that is not long ago.
            if let d = k.due, d > Date(), d < Date().addingTimeInterval(TimeEyes.work + 1) { due = d } else if k.due == nil { phase = .paused; left = min(max(k.left, 1), TimeEyes.work) }
        }
        add(ring, big, small, head, note, main, other)
        main.action = { [weak self] in
            guard let self else { return }
            switch self.phase { case .resting: self.turn(.working); case .paused: self.resume(); default: self.turn(.resting) }
        }
        other.action = { [weak self] in
            guard let self else { return }
            if self.phase == .paused { self.turn(.resting) } else { self.left = max(self.due.timeIntervalSinceNow, 1); self.turn(.paused) }
        }
        TimeEyes.last = self; TimeEyes.owner = ObjectIdentifier(self)
        keep()
        show(false)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    /// The card was closed: no more calls. (Shown again, there is another one by now that wants them.)
    deinit { if TimeEyes.owner == ObjectIdentifier(self) { TimeEyes.owner = nil; DispatchQueue.main.async { if TimeEyes.owner == nil { TimeBell.set("eyes", nil) } } } }

    /// Seconds that the Mac has slept since it began to count: a rest for the eyes too.
    private var slept: Double { Date().timeIntervalSince(begun.wall) - Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - begun.awake) / 1e9 }
    /// Seconds since the person last did something. ("idle" is for tests.)
    private var idle: Double { testMode ? number("idle") ?? 0 : ScreenLock.blocked ? 1e6 : Activity.anyAge }
    private func keep() {
        GalleryStore.save("time-eyes", Kept(due: phase == .paused ? nil : due, left: left, day: day, breaks: breaks))
        // Folded away, the card still has to come up when the time is over, and the twenty seconds have to end.
        TimeBell.set("eyes", phase == .paused ? nil : due) { TimeEyes.last?.called() }
    }
    private func called() {
        if phase == .resting { pass(); return }
        guard phase == .working || phase == .away else { return }
        if slept > TimeEyes.awayAfter { turn(.working); return }
        if idle > TimeEyes.awayAfter { phase = .away; due = Date().addingTimeInterval(TimeEyes.awayAfter); keep(); return }      // nobody is there: look again later
        if phase == .away { turn(.working); return }                    // back meanwhile, with rested eyes
        // While Claude9 is stopped it does not call anybody.
        if Safety.shared.stopped { due = Date().addingTimeInterval(60); keep(); tempo(); return }
        let came = isOn ? false : rise()            // folded away: to the top, with one stroke of the bell
        turn(.resting, quietly: came)
    }
    private func turn(_ p: Phase, quietly: Bool = false) {
        let was = phase
        phase = p
        switch p {
        case .resting: due = Date().addingTimeInterval(TimeEyes.look); TimeBell.ring(1, 0.25, begun: quietly)
        case .working: due = Date().addingTimeInterval(TimeEyes.work); begun = (Date(), clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
        default: break
        }
        if was == .resting, p != .resting { ring.forget() }
        keep(); tempo()
    }
    private func resume() {
        phase = .working; due = Date().addingTimeInterval(left); begun = (Date(), clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
        keep(); tempo()
    }
    override func arrive() { ring.forget(); tempo() }
    override func rest() { ring.forget() }
    private func tempo() {
        guard isOn else { show(false); return }
        beat(1, from: due) { [weak self] in self?.pass() }
    }
    private func pass() {
        let gone = due.timeIntervalSinceNow <= 0.05
        switch phase {
        case .resting where gone:
            let d = TimeDate(Date()).key
            if day != d { day = d; breaks = 0 }
            breaks += 1
            TimeBell.ring(1, 0.25)          // the person is looking somewhere else
            turn(.working); return
        case .working where idle > TimeEyes.awayAfter: phase = .away; keep()
        case .working where slept > TimeEyes.awayAfter: turn(.working); return
        case .away where idle < 10: turn(.working); return              // back: the eyes have rested meanwhile
        default: break
        }
        show(true)
    }
    private func show(_ animated: Bool) {
        let n = Date(), a = animated && isOn, t = phase == .paused ? left : phase == .away ? TimeEyes.work : max(due.timeIntervalSince(n), 0)
        let secs = phase == .resting || t < 59.5, value = secs ? Int((t - 0.02).rounded(.up)) : Int((t / 60 - 0.0005).rounded(.up))
        big.attributedStringValue = NSAttributedString(string: TimeText.number(max(value, 0)), attributes: [.font: CardLook.digits(32, .semibold), .foregroundColor: white(1), .kern: -0.4])
        CardLook.words(small, TimeText.span(Double(value) * (secs ? 1 : 60), [secs ? .seconds : .minutes]).filter { !$0.isNumber }.trimmingCharacters(in: CharacterSet.whitespaces.union(.controlCharacters)), a)
        let feet = Locale.current.measurementSystem == .us, far = Measurement(value: feet ? 20 : 6, unit: feet ? UnitLength.feet : .meters).formatted(.measurement(width: .wide, usage: .asProvided)).replacingOccurrences(of: " ", with: "\u{A0}")
        switch phase {
        case .working: CardLook.words(head, "Next rest for your eyes", a); CardLook.words(note, "at \(TimeText.clock(due))" + (day == TimeDate(n).key && breaks > 0 ? ", \(TimeText.number(breaks)) \(breaks == 1 ? "rest" : "rests") today" : ""), a)
        case .resting: CardLook.words(head, "Look far away", a); CardLook.words(note, "At something at least \(TimeText.apart(far)) from you, until you hear the bell.", a)
        case .paused: CardLook.words(head, "Paused", a); CardLook.words(note, "Your eyes will thank you for going on.", a)
        case .away: CardLook.words(head, "You are resting", a); CardLook.words(note, "The twenty minutes begin when you are back.", a)
        }
        main.title = phase == .resting ? "Skip" : phase == .paused ? "Resume" : "Rest now"; other.title = phase == .paused ? "Rest now" : "Pause"
        main.look = phase == .paused ? .accent : .pill
        other.isHidden = phase == .resting
        let all = phase == .resting ? TimeEyes.look : TimeEyes.work
        ring.set(1 - t / all, isOn && (phase == .working || phase == .resting) ? t : nil, animated: animated)
        if bounds.width > 0 { let h = place(bounds.width); if abs(h - bounds.height) > 0.5 { onChange() } }
    }
    override func place(_ w: CGFloat) -> CGFloat {
        let d: CGFloat = 92, x = d + 18, hh = fitHeight(head, w - x + 4), nh = fitHeight(note, w - x + 4), top = max(((d - hh - nh - 3) / 2).rounded(), 0)
        ring.frame = NSRect(x: 0, y: 0, width: d, height: d)
        big.stand(0, d / 2 + 7, d, .center); small.stand(0, d / 2 + 22, d, .center)
        head.flow(x, top, w - x); note.flow(x, top + hh + 3, w - x)
        let y = d + 14, each = other.isHidden ? w : (w - 8) / 2
        main.frame = NSRect(x: other.isHidden ? 0 : each + 8, y: y, width: each, height: 32); other.frame = NSRect(x: 0, y: y, width: (w - 8) / 2, height: 32)
        return y + 32
    }
    override var tells: String {
        let n = note.stringValue
        return "\(head.stringValue): \(big.stringValue) \(small.stringValue)" + (n.isEmpty ? "" : (n.first?.isLowercase == true ? ", " : ". ") + n)
    }
}

// MARK: - breathing

/// A circle to breathe with. It lives only while it can be seen.
private final class TimeBreath: TimeBody {
    private struct Pattern { let name: String, parts: [(word: String, secs: Double, size: CGFloat)]; var all: Double { parts.reduce(0) { $0 + $1.secs } } }
    private static func pattern(_ name: String, _ s: [Double]) -> Pattern {
        let w = ["Breathe in", "Hold", "Breathe out", "Hold"], z: [CGFloat] = [1, 1, 0, 0]
        return Pattern(name: name, parts: zip(zip(w, s), z).map { ($0.0, $0.1, $1) }.filter { $0.1 > 0 })
    }
    private static let small: CGFloat = 0.42
    private let host = HostView(frame: .zero), discs = [CALayer(), CALayer(), CALayer()], orbit = CAShapeLayer(), dot = CALayer(), carrier = CALayer()
    private let word = islandLabel(17, .semibold), count = plainLabel(), choice: TimeChoice
    private var arcs: [CAShapeLayer] = [], patterns = [pattern("4-7-8", [4, 7, 8]), pattern("Box", [4, 4, 4, 4])], begun = Date(), drawn = CGSize.zero, breaths = 1
    private var chosen: Pattern { patterns[choice.picked] }
    override var corner: String { "Breath \(TimeText.number(breaths))" }

    override init(_ args: [String: Any]) {
        var first = 0
        // (Also as a list: [4, 7, 8].)
        let asked = args["pattern"] ?? args["style"]
        if let s = (asked as? String ?? (asked as? [Any])?.prefix(8).map { "\($0)" }.joined(separator: "-")).map({ western(String($0.prefix(80))).lowercased() }) {
            // In half seconds, which is as fine as the words can follow. ("5,5-0-5,5" is how some write it.)
            let n = (s.contains("-") ? s.replacingOccurrences(of: ",", with: ".") : s).components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).compactMap(Double.init).filter { (0...30).contains($0) }.map { ($0 * 2).rounded() / 2 }
            if s.contains("box") || s.contains("square") || n == [4, 4, 4, 4] { first = 1 }
            else if n.count >= 2, n != [4, 7, 8], n.reduce(0, +) > 3 {
                // Only two numbers: in and out, without holding.
                patterns.append(TimeBreath.pattern(n.map { $0.formatted(.number) }.joined(separator: "-"), n.count == 2 ? [n[0], 0, n[1]] : Array(n.prefix(4)))); first = 2
            }
        }
        choice = TimeChoice(patterns.map(\.name))
        super.init(args)
        choice.picked = first
        orbit.isHidden = true
        for (i, d) in discs.enumerated() { d.backgroundColor = petAccent.withAlphaComponent([0.16, 0.22, 0.55][i]).cgColor; host.layer?.addSublayer(d) }
        carrier.addSublayer(dot); dot.backgroundColor = NSColor.white.cgColor
        host.layer?.addSublayer(carrier)
        add(host, word, count, choice)
        choice.onPick = { [weak self] _ in guard let self else { return }; self.draw(); if self.isOn { self.arrive() } }
        tell()
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func arrive() {
        begun = Date()
        draw(); move()
        beat(chosen.parts.allSatisfy { $0.secs == $0.secs.rounded() } ? 1 : 0.5, from: begun) { [weak self] in self?.tell() }
    }
    override func rest() { still() }
    override func woke() { if isOn { arrive() } }           // words and circle have different clocks
    private func still() { for l in discs + [carrier] { l.removeAllAnimations() } }

    /// The parts of a breath as arcs around the circle, each as long as it lasts.
    private func draw() {
        let d = host.bounds.width, c = pt(d / 2, d / 2), p = chosen
        guard d > 0 else { return }
        CardLook.still {
            arcs.forEach { $0.removeFromSuperlayer() }
            var at = 0.0
            arcs = p.parts.map { part in
                let l = CAShapeLayer(), path = CGMutablePath(), gap = 0.055, a = -Double.pi / 2 + at / p.all * 2 * .pi, b = a + part.secs / p.all * 2 * .pi
                path.addArc(center: c, radius: d / 2 - 3, startAngle: a + gap, endAngle: b - gap, clockwise: false)
                l.path = path; l.fillColor = nil; l.lineWidth = 3; l.lineCap = .round; l.strokeColor = white(0.16).cgColor
                host.layer?.insertSublayer(l, below: carrier)
                at += part.secs
                return l
            }
            for (i, l) in discs.enumerated() {
                let s = (d - 34) * [1, 0.80, 0.60][i]
                l.bounds = CGRect(x: 0, y: 0, width: s, height: s); l.cornerRadius = s / 2; l.position = c
            }
            carrier.bounds = CGRect(x: 0, y: 0, width: d, height: d); carrier.position = c
            dot.frame = CGRect(x: d / 2 - 4.5, y: -1.5, width: 9, height: 9); dot.cornerRadius = 4.5
            pose()
        }
    }
    /// Where everything stands at this moment, for when nothing may move, and under the movement.
    private func pose() {
        let p = chosen, t = isOn ? max(Date().timeIntervalSince(begun), 0).truncatingRemainder(dividingBy: p.all) : 0
        var at = 0.0, from: CGFloat = 0, size: CGFloat = 0, which = 0
        for (i, part) in p.parts.enumerated() {
            if t >= at { which = i; let f = CGFloat(min((t - at) / part.secs, 1)); size = from + (part.size - from) * f * f * (3 - 2 * f) }
            at += part.secs; from = part.size
        }
        CardLook.still {
            let s = CardLook.moves ? TimeBreath.small + (1 - TimeBreath.small) * size : 0.72
            for l in discs { l.transform = CATransform3DMakeScale(s, s, 1) }
            carrier.transform = CATransform3DMakeRotation(CGFloat(t / p.all) * 2 * .pi, 0, 0, 1)
            carrier.isHidden = !CardLook.moves
            for (i, l) in arcs.enumerated() { l.strokeColor = white(i == which ? 0.55 : 0.16).cgColor }
        }
    }
    private func move() {
        still()
        guard CardLook.moves else { return }
        let p = chosen, small = TimeBreath.small
        var values: [CGFloat] = [small], times: [NSNumber] = [0], at = 0.0
        for part in p.parts { at += part.secs; values.append(small + (1 - small) * part.size); times.append(NSNumber(value: at / p.all)) }
        let a = CAKeyframeAnimation(keyPath: "transform.scale")
        a.values = values; a.keyTimes = times; a.duration = p.all; a.repeatCount = .infinity
        a.timingFunctions = p.parts.map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        for l in discs { l.add(a, forKey: "breathe") }
        let r = CABasicAnimation(keyPath: "transform.rotation.z"); r.fromValue = 0; r.toValue = 2 * CGFloat.pi; r.duration = p.all; r.repeatCount = .infinity
        r.preferredFrameRateRange = a.preferredFrameRateRange
        carrier.add(r, forKey: "round")
    }
    private func tell() {
        let p = chosen, gone = isOn ? max(Date().timeIntervalSince(begun), 0) + 0.03 : 0, t = gone.truncatingRemainder(dividingBy: p.all)
        var at = 0.0
        for part in p.parts {
            if t < at + part.secs {
                CardLook.words(word, part.word)
                count.attributedStringValue = NSAttributedString(string: TimeText.number(Int((at + part.secs - t).rounded(.up))), attributes: [.font: CardLook.digits(24, .semibold), .foregroundColor: white(1)])
                break
            }
            at += part.secs
        }
        pose()
        if bounds.width > 0 { labels() }
        let n = Int(gone / p.all) + 1
        if n != breaths { breaths = n; onChange() }
    }
    private func labels() {
        let c = host.frame
        count.stand(c.minX, c.midY + 9, c.width, .center); word.stand(0, c.maxY + 28, bounds.width, .center)
    }
    override func place(_ w: CGFloat) -> CGFloat {
        let d: CGFloat = 196
        host.frame = NSRect(x: ((w - d) / 2).rounded(), y: 2, width: d, height: d)
        if drawn != host.frame.size { drawn = host.frame.size; draw(); if isOn { move() } }
        labels()
        let cw = min(w, CGFloat(patterns.count) * 88)
        choice.frame = NSRect(x: ((w - cw) / 2).rounded(), y: d + 46, width: cw, height: 30)
        return d + 76
    }
    override var tells: String { "\(chosen.name): " + chosen.parts.map { "\($0.word.lowercased()) for \($0.secs.formatted(.number))" }.joined(separator: ", ") + ". \(word.stringValue)." }
}

// MARK: - the calendar and the reminders

/// An event, as the cards need it.
private struct TimeEvent: Equatable {
    var title: String, start: Date, end: Date, allDay = false, place = "", call: TimeCall? = nil
    func on(_ now: Date) -> Bool { start <= now && end > now }
}
private struct TimeTodo: Equatable { var id: String, title: String, due: Date? = nil, timed = false, list = "", urgent = false }

/// A video call, found in an event. An invitation can come from anybody, so only links to the known services count.
private struct TimeCall: Equatable {
    let url: URL, service: String
    // The service's own address, its name, and what the way to a room begins with (there are other pages too: help, dial-in numbers).
    private static let known: [(host: String, name: String, ways: [String])] = [
        ("zoom.us", "Zoom", ["/j/", "/my/", "/s/", "/w/", "/wc/"]), ("zoomgov.com", "Zoom", ["/j/", "/my/", "/s/", "/w/"]), ("meet.google.com", "Google Meet", ["/"]),
        ("teams.microsoft.com", "Teams", ["/l/meetup-join", "/meet/"]), ("teams.live.com", "Teams", ["/meet/", "/l/"]), ("teams.cloud.microsoft", "Teams", ["/l/meetup-join", "/meet/"]),
        ("webex.com", "Webex", ["/"]), ("facetime.apple.com", "FaceTime", ["/join"]), ("whereby.com", "Whereby", ["/"]), ("meet.jit.si", "Jitsi", ["/"]), ("8x8.vc", "8x8", ["/"]),
        ("meet.goto.com", "GoTo", ["/"]), ("gotomeeting.com", "GoTo", ["/"]), ("bluejeans.com", "BlueJeans", ["/"]), ("chime.aws", "Chime", ["/"]), ("meetings.dialpad.com", "Dialpad", ["/"]),
        ("meeting.zoho.com", "Zoho", ["/"]), ("app.gather.town", "Gather", ["/"]), ("meeting.tencent.com", "Tencent Meeting", ["/"]), ("vc.feishu.cn", "Feishu", ["/j/"]), ("vc.larksuite.com", "Lark", ["/j/"]),
    ]
    init?(_ u: URL) {
        guard var c = URLComponents(url: u, resolvingAgainstBaseURL: false), let host = c.host?.lowercased() else { return nil }
        // Outlook and Google wrap links in one of their own.
        if host.hasSuffix(".safelinks.protection.outlook.com") || (host == "www.google.com" && c.path == "/url"),
           let inner = c.queryItems?.first(where: { $0.name == "url" || $0.name == "q" })?.value.flatMap(URL.init(string:)), inner.host?.lowercased() != host {
            guard let t = TimeCall(inner) else { return nil }
            self = t; return
        }
        // ("zoom.us/j/123", as people write it, is found as an old http link. All of these services have https.)
        let bare = c.scheme?.lowercased() == "http"
        guard bare || c.scheme?.lowercased() == "https", c.user == nil, c.port == nil, c.path.count > 1,
              let k = TimeCall.known.first(where: { k in (host == k.host || host.hasSuffix("." + k.host)) && k.ways.contains { c.path.hasPrefix($0) } }) else { return nil }
        c.scheme = "https"
        url = bare ? c.url ?? u : u; service = k.name
    }
    /// The first one in some texts: the place, the link, the notes.
    static func find(_ texts: [String?]) -> TimeCall? {
        guard let f = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for t in texts.compactMap({ $0 }) where t.contains("://") || t.contains(".") {
            let s = String(t.prefix(20_000))
            for m in f.matches(in: s, range: NSRange(s.startIndex..., in: s)) { if let u = m.url, let c = TimeCall(u) { return c } }
        }
        return nil
    }
    /// Only after a press.
    func open() { if !testMode, !Safety.shared.stopped { NSWorkspace.shared.open(url) } }
}

/// Reads the calendar and the reminders, once it may. All of it stays on this Mac. (MacCalendar leaves out the notes, where
/// most invitations have their link, and what is over today.)
private enum TimeBook {
    enum Kind { case events, reminders }
    static let store = EKEventStore()
    private static let lock = NSLock()

    /// The app they keep Claude9 out of; then its appointments or reminders are not looked at in another way either.
    static func shut(_ k: Kind) -> String? { KeptOut.has(k == .events ? "com.apple.iCal" : "com.apple.reminders") ? "You keep me out of \(k == .events ? "Calendar" : "Reminders")." : nil }
    static func status(_ k: Kind) -> EKAuthorizationStatus { EKEventStore.authorizationStatus(for: k == .events ? .event : .reminder) }
    private static var free: Bool { !Safety.shared.stopped && !ScreenLock.blocked }

    /// Background thread.
    static func events(_ a: Date, _ b: Date) -> [TimeEvent] {
        if shut(.events) != nil { return [] }
        if testMode { return TimeBook.sample.filter { $0.end > a && $0.start < b } }
        guard status(.events) == .fullAccess, free else { return [] }
        lock.lock(); defer { lock.unlock() }
        return store.events(matching: store.predicateForEvents(withStart: a, end: b, calendars: nil)).compactMap { e in
            // What was called off, or turned down by the person, is not on their day.
            guard e.status != .canceled, !(e.attendees ?? []).contains(where: { $0.isCurrentUser && $0.participantStatus == .declined }) else { return nil }
            let call = TimeCall.find([e.url?.absoluteString, e.location, e.notes]), name = clean(e.title ?? "", 200).trimmingCharacters(in: .whitespaces)
            return TimeEvent(title: name.isEmpty ? "Without a title" : name, start: e.startDate, end: max(e.endDate, e.startDate), allDay: e.isAllDay, place: TimeBook.place(e.location, call), call: call)
        }.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
    }
    /// The first line of a place; never a naked link.
    static func place(_ s: String?, _ call: TimeCall?) -> String {
        let l = (s ?? "").split(whereSeparator: \.isNewline).map { clean(String($0), 120).trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty && !$0.contains("://") }
        return l ?? call?.service ?? ""
    }
    /// Background thread: up to a few seconds.
    static func todos() throws -> [TimeTodo] {
        if shut(.reminders) != nil { return [] }
        if testMode { return TimeBook.sampleTodos }
        guard status(.reminders) == .fullAccess, free else { return [] }
        final class Box { var r: [EKReminder]? }
        let box = Box(), sem = DispatchSemaphore(value: 0)
        lock.lock(); defer { lock.unlock() }
        let id = store.fetchReminders(matching: store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)) { box.r = $0; sem.signal() }
        guard sem.wait(timeout: .now() + 8) == .success else { store.cancelFetchRequest(id); throw C9Error("The reminders did not answer. Nine looks again in a minute.") }
        return (box.r ?? []).filter { !$0.isCompleted }.map { r in
            let c = r.dueDateComponents, name = clean(r.title ?? "", 200).trimmingCharacters(in: .whitespaces)
            return TimeTodo(id: r.calendarItemIdentifier, title: name.isEmpty ? "Without a title" : name, due: c.flatMap { ($0.calendar ?? .current).date(from: $0) }, timed: c?.hour != nil, list: clean(r.calendar?.title ?? "", 60), urgent: (1...4).contains(r.priority))
        }
    }
    /// Ticks one off, or takes the tick back. Only after the person's press. Background thread.
    static func tick(_ id: String, _ done: Bool) throws {
        if let why = shut(.reminders) { throw C9Error(why) }
        if testMode { if id == "stuck" { throw C9Error("This list cannot be changed.") }; return }
        guard status(.reminders) == .fullAccess, free else { throw C9Error("Nine cannot reach the reminders now.") }
        lock.lock(); defer { lock.unlock() }
        guard let r = store.calendarItem(withIdentifier: id) as? EKReminder else { throw C9Error("This reminder is not there any more.") }
        r.isCompleted = done
        do { try store.save(r, commit: true) } catch { r.reset(); throw C9Error("Reminders did not take it: \(error.localizedDescription)") }
    }
    /// Only after a press: then macOS asks the person, once. The answer is nil, or a sentence why not.
    static func ask(_ k: Kind, _ then: @escaping (String?) -> Void) {
        guard !Safety.shared.stopped else { then("Claude9 is stopped."); return }
        do { try MacAccess.mayAsk(k == .events ? .calendar : .reminders) } catch { then((error as? C9Error)?.msg ?? error.localizedDescription); return }
        let done: (Bool, Error?) -> Void = { ok, _ in DispatchQueue.main.async { store.reset(); then(ok ? nil : "") } }
        if k == .events { store.requestFullAccessToEvents(completion: done) } else { store.requestFullAccessToReminders(completion: done) }
    }

    // Tests only: invented days. "sample" can bring others: [{"t": title, "h": hours after midnight, "len": hours, "p": place,
    // "u": link, "all": whole day}], and for reminders [{"t", "h", "timed", "l": list}].
    static func feed(_ k: Kind, _ a: [[String: Any]]) {
        let day = Calendar.current.startOfDay(for: Date())
        func at(_ j: [String: Any], _ add: Double = 0) -> Date { day.addingTimeInterval(((num(j["h"]) ?? 0) + add) * 3600) }
        func s(_ v: Any?) -> String { v as? String ?? "" }
        if k == .events { sample = a.map { j in TimeEvent(title: s(j["t"]), start: at(j), end: at(j, num(j["len"]) ?? 1), allDay: flag(j["all"]), place: s(j["p"]), call: TimeCall.find([s(j["u"])])) }.sorted { ($0.start, $0.end) < ($1.start, $1.end) } }
        else { sampleTodos = a.enumerated().map { i, j in TimeTodo(id: "n\(i)", title: s(j["t"]), due: j["h"] == nil ? nil : at(j), timed: flag(j["timed"]), list: s(j["l"])) } }
    }
    static var sample: [TimeEvent] = testMode ? made() : []
    static var sampleTodos: [TimeTodo] = testMode ? madeTodos() : []
    private static func made() -> [TimeEvent] {
        let day = Calendar.current.startOfDay(for: Date())
        func at(_ h: Double) -> Date { day.addingTimeInterval(h * 3600) }
        return [TimeEvent(title: "Mum’s birthday", start: at(0), end: at(24), allDay: true), TimeEvent(title: "Stand-up", start: at(9), end: at(9.25)),
                TimeEvent(title: "Design review: new cards", start: at(10.5), end: at(11.5), place: "Room 4.12"), TimeEvent(title: "Lunch with Noor", start: at(12.5), end: at(13.5), place: "Kaffeehaus Wieden, Margaretenstraße 11"),
                TimeEvent(title: "Planning for spring", start: at(15), end: at(16), place: "Zoom", call: URL(string: "https://zoom.us/j/123456789").flatMap(TimeCall.init)), TimeEvent(title: "Dentist", start: at(17), end: at(17.75), place: "Dr. Okafor"),
                TimeEvent(title: "Stand-up", start: at(33), end: at(33.25)), TimeEvent(title: "Train to Graz", start: at(35), end: at(37.6), place: "Platform 7")]
    }
    private static func madeTodos() -> [TimeTodo] {
        let day = Calendar.current.startOfDay(for: Date())
        func at(_ h: Double) -> Date { day.addingTimeInterval(h * 3600) }
        return [TimeTodo(id: "1", title: "Send the invoice", due: at(-7), timed: true, list: "Work", urgent: true), TimeTodo(id: "2", title: "Call the plumber", due: at(0), list: "Home"),
                TimeTodo(id: "3", title: "Water the plants", due: at(23.5), timed: true, list: "Home"), TimeTodo(id: "4", title: "Renew the passport", due: at(24 * 9), list: "Personal"),
                TimeTodo(id: "stuck", title: "Olive oil, lemons, rice", list: "Groceries"), TimeTodo(id: "6", title: "Read the chapter about tides", list: "Reading")]
    }
}

/// A card that shows something private. While there is no permission it says so, and a button lets macOS ask.
private class TimeDiary: TimeBody {
    private let kind: TimeBook.Kind, reason = islandLabel(13, .regular, 0.75, lines: 5), key = IslandButton("", look: .accent) {}
    private(set) var shut = false
    private var ready = false, watch: [NSObjectProtocol] = [], refusal: String?
    init(_ args: [String: Any], _ k: TimeBook.Kind) {
        kind = k
        super.init(args)
        if testMode, let a = args["sample"] as? [[String: Any]] { TimeBook.feed(k, a) }
        add(reason, key)
        key.action = { [weak self] in self?.ask() }
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// What there is, read away from the main thread, and drawn on it.
    func read() throws -> Any { () }
    func draw(_ found: Any) {}
    func lay(_ w: CGFloat) -> CGFloat { 0 }
    var told: String { "" }

    // (In a test: "test": "ask" or "refused" shows how it looks without permission.)
    private var status: EKAuthorizationStatus { testMode ? ["ask": .notDetermined, "refused": .denied][args["test"] as? String ?? ""] ?? .fullAccess : TimeBook.status(kind) }
    final override var every: Double? { 60 }
    final override func fetch() throws -> Any? {
        defer { stay() }
        return status == .fullAccess && TimeBook.shut(kind) == nil ? try read() : nil
    }
    final override func show(_ found: Any?) {
        let was = shut
        shut = found == nil
        if let found { ready = true; refusal = nil; draw(found) }
        if shut || was { gate(); onChange() }
    }
    override func arrive() {
        if status != .fullAccess || TimeBook.shut(kind) != nil { shut = true; gate(); onChange() }
        // Something was changed in Calendar, or on another device; or they keep Claude9 out of it from now on.
        watch = [testMode ? nil : Notification.Name.EKEventStoreChanged, KeptOut.changed].compactMap { $0 }.map { n in
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.look() }
        }
    }
    override func rest() { watch.forEach(NotificationCenter.default.removeObserver); watch = [] }
    override func woke() { super.woke(); look() }

    private func gate() {
        let what = kind == .events ? "calendar" : "reminders", asked = status != .notDetermined
        reason.stringValue = TimeBook.shut(kind) ?? refusal ?? (asked ? MacAccess.refused(kind == .events ? .calendar : .reminders).msg : "Nine has not looked into your \(what) yet. macOS asks you first. What it reads stays on this Mac.")
        key.title = asked ? "Open Settings" : kind == .events ? "Allow calendar" : "Allow reminders"
    }
    private func ask() {
        if TimeBook.shut(kind) != nil { return }
        if status != .notDetermined {
            // There it is only the person who can change it.
            if !testMode, let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + (kind == .events ? "Calendars" : "Reminders")) { NSWorkspace.shared.open(u) }
            return
        }
        TimeBook.ask(kind) { [weak self] why in
            guard let self else { return }
            self.refusal = why.flatMap { $0.isEmpty ? nil : $0 }
            self.gate(); self.onChange(); self.look()
        }
    }
    final override func place(_ w: CGFloat) -> CGFloat {
        for v in subviews { if v === reason || v === key { v.isHidden = !shut } else if shut { v.isHidden = true } }
        guard shut else { return lay(w) }
        let h = reason.flow(0, 0, w)
        if TimeBook.shut(kind) != nil { key.isHidden = true; return h }          // nothing here to press: only they lift that, with a sentence or in the menu
        key.frame = NSRect(x: 0, y: h + 11, width: key.width + 8, height: 30)
        return h + 41
    }
    final override var tells: String { shut ? reason.stringValue : ready ? told : "" }
}

/// "2:00 – 3:00 PM", with the day in front when that is not today.
private func timeRange(_ e: TimeEvent, _ now: Date) -> String {
    let c = Calendar.current, day = c.isDate(e.start, inSameDayAs: now) ? "" : (TimeDate(now).days(to: TimeDate(e.start)) == 1 ? "Tomorrow" : TimeText.text(e.start, "EEEdMMM")) + ", "
    // It ends on another day. (Midnight belongs to the evening before it.)
    guard c.isDate(e.start, inSameDayAs: e.end) else {
        let late = c.isDate(e.start, inSameDayAs: e.end.addingTimeInterval(-1))
        return day + TimeText.clock(e.start) + " – " + (late ? "" : TimeText.text(e.end, "EEEdMMM") + ", ") + TimeText.clock(e.end)
    }
    guard e.end > e.start else { return day + TimeText.clock(e.start) }
    let f = DateIntervalFormatter(); f.dateStyle = .none; f.timeStyle = .short
    // Some languages have another way to write a time in a range ("15 h 00 – 16 h 00" next to "17:00"): one card, one way.
    func bare(_ s: String) -> String { s.filter { $0.isNumber || $0 == ":" || $0 == "." } }
    let both = f.string(from: e.start, to: e.end), end = TimeText.clock(e.end)
    return day + (bare(both).contains(bare(end)) ? TimeText.apart(both) : TimeText.clock(e.start) + " – " + end)
}

/// A sentence with a title in it, which is shortened until all of it fits: what stands behind the title ("until 9:30") counts
/// more than its last words.
private func fitted(_ a: String, _ title: String, _ b: String, _ size: CGFloat, _ w: CGFloat) -> String {
    let f = islandFont(size)
    guard title.count > 120 || CardLook.width(a + title + b, f) > w else { return a + title + b }
    var t = String(title.prefix(120))
    while t.count > 3, CardLook.width(a + t + "…" + b, f) > w { t.removeLast() }
    return a + t.trimmingCharacters(in: .whitespaces) + "…" + b
}

// MARK: - next event

private final class TimeNext: TimeDiary {
    private let big = plainLabel(), title = islandLabel(16, .semibold, 1, lines: 2), when = islandLabel(12.5, .regular, 0.66, lines: 2), spot = islandLabel(12.5, .regular, 0.66), pin = Glyph(), join = IslandButton("Join", look: .pill) {}
    private let rule = NSView(), then = islandLabel(12, .regular, 0.52)
    private var after = ""              // what `then` says, in full
    private var all: [TimeEvent] = [], whole: [TimeEvent] = [], main: TimeEvent?, soon = false

    init(_ args: [String: Any]) {
        super.init(args, .events)
        rule.wantsLayer = true; rule.layer?.backgroundColor = white(0.1).cgColor
        pin.set("mappin.and.ellipse", 11, .medium, CardLook.solid(0.6))
        add(big, title, when, pin, spot, join, rule, then)
        join.action = { [weak self] in self?.main?.call?.open() }
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func read() -> Any { TimeBook.events(now, now.addingTimeInterval(7 * 86_400)) }
    override func draw(_ found: Any) { let f = found as? [TimeEvent] ?? []; all = f.filter { !$0.allDay }; whole = f.filter(\.allDay); choose() }

    /// Which one: the next. But one that has just begun stays for ten minutes, because that is when people look for the link.
    private func choose() {
        let n = now, left = all.filter { $0.end > n }, on = left.last { $0.on(n) }, next = left.first { $0.start > n }
        if let o = on, next == nil || (n.timeIntervalSince(o.start) < min(600, o.end.timeIntervalSince(o.start) / 2) && next!.start.timeIntervalSince(n) > 300) { main = o } else { main = next }
        let m = main
        if let m {
            // The seconds count only at the very end.
            let close = m.start > n && m.start.timeIntervalSince(n) < 61
            beat(close ? 1 : 60, from: m.start > n ? m.start.addingTimeInterval(-60) : m.start) { [weak self] in self?.turn() }
        } else { turn(); beat(60) {} }
    }
    private func turn() {
        let n = now
        guard let m = main else {
            big.attributedStringValue = NSAttributedString(string: "Free", attributes: [.font: islandFont(34, .semibold), .foregroundColor: white(1)])
            title.stringValue = ""; spot.stringValue = ""; join.isHidden = true
            // A holiday is nothing to hurry to, but it is not nothing either.
            let day = whole.first { $0.end > n }
            when.stringValue = (day == nil ? "Nothing in your calendar for the next " : "No appointments in the next ") + TimeText.number(7) + " days."
            after = day.map { d in let k = TimeDate(n).days(to: TimeDate(d.start)); return "All day \(k <= 0 ? "today" : k == 1 ? "tomorrow" : TimeText.text(d.start, "EEEE")): \(d.title)" } ?? ""
            then.stringValue = after; onChange(); return
        }
        // Its moment has come, or it is time for the next one.
        let gap = m.start.timeIntervalSince(n), on = gap <= 0.02
        if (on && m.end <= n) || (gap < 61 && !soon && !on) || (on && soon) || (on && n.timeIntervalSince(m.start) > 600 && all.contains { $0.start > n }) { soon = gap < 61 && !on; choose(); return }
        soon = gap < 61 && !on
        big.attributedStringValue = on ? NSAttributedString(string: "Now", attributes: [.font: islandFont(38, .semibold), .foregroundColor: petAccent]) : TimeText.big("in " + TimeText.left(gap), 38)
        CardLook.words(title, m.title)
        let times = timeRange(m, n) + (on ? ", \(TimeText.left(m.end.timeIntervalSince(n))) left" : "")
        // Two days with their dates and times can be longer than the line: then the second day begins a new one.
        CardLook.words(when, CardLook.width(times, islandFont(12.5)) <= wish - CardLook.edge * 2 ? times : times.replacingOccurrences(of: " – ", with: " –\n")); CardLook.words(spot, m.place == m.call?.service ? "" : m.place)          // (the button names the service)
        // Orange when it is time to press it.
        join.title = m.call.map { "Join on \($0.service)" } ?? ""; join.look = gap < 600 ? .accent : .pill
        let other = on ? all.first { $0.start > n } : all.last { $0.on(n) }, later = all.first { $0.start >= m.start && $0 != m && $0.end > n }
        let line = other.map { o in on ? ("Then ", o.title, ", " + hour(o, n)) : ("Now ", o.title, ", until " + TimeText.clock(o.end)) } ?? later.map { ("Then ", $0.title, ", " + hour($0, n)) }
        after = line.map { $0.0 + $0.1 + $0.2 } ?? ""
        CardLook.words(then, line.map { fitted($0.0, $0.1, $0.2, 12, wish - CardLook.edge * 2) } ?? "")
        onChange()
    }
    private func hour(_ e: TimeEvent, _ n: Date) -> String { (Calendar.current.isDate(e.start, inSameDayAs: n) ? "" : TimeDate(n).days(to: TimeDate(e.start)) == 1 ? "tomorrow " : TimeText.text(e.start, "EEE") + " ") + TimeText.clock(e.start) }

    override func lay(_ w: CGFloat) -> CGFloat {
        for v in [big, when] as [NSView] { v.isHidden = false }
        title.isHidden = main == nil; spot.isHidden = spot.stringValue.isEmpty; pin.isHidden = spot.isHidden
        join.isHidden = main?.call == nil; then.isHidden = then.stringValue.isEmpty; rule.isHidden = then.isHidden
        guard big.need > 0 else { return 96 }                   // it is still being read
        big.stand(-1, 30, w)
        var y: CGFloat = 41
        if main == nil { y = 53 } else { y += title.flow(0, y, w) + 15 }
        if when.need <= w, !when.stringValue.contains("\n") { when.stand(0, y, w); y += 4 } else { y += when.flow(0, y - 12, w) - 11 }
        if !spot.isHidden { pin.frame = NSRect(x: -2, y: y + 3, width: 16, height: 16); spot.stand(17, y + 15, w - 17); y += 19 }
        if !join.isHidden { join.frame = NSRect(x: 0, y: y + 11, width: w, height: 32); y += 43 }
        if !then.isHidden { rule.frame = NSRect(x: 0, y: y + 12, width: w, height: 1); then.stand(0, y + 30, w); y += 34 }
        return y
    }
    override var told: String {
        guard let m = main else { return when.stringValue + (after.isEmpty ? "" : " \(after).") }
        return "\(m.title): \(big.stringValue), \(when.stringValue.replacingOccurrences(of: "\n", with: " "))" + (m.place.isEmpty ? "" : ", \(m.place)") + (after.isEmpty ? "." : ". \(after).")
    }
}

// MARK: - agenda

private final class TimeAgenda: TimeDiary {
    /// One line of the day: when, a dot on the line of time, what and where.
    private final class Line: NSView {
        enum Look { case past, on, ahead, now }
        let time = islandLabel(12, .medium, 0.52), title = islandLabel(13.5, .medium), note = islandLabel(12, .regular, 0.52), call: TimeIcon
        var look = Look.ahead, first = false, last = false, column: CGFloat = 50, url: TimeCall?
        override var isFlipped: Bool { true }
        init() {
            call = TimeIcon("video.fill", "Join", 11.5)
            super.init(frame: .zero)
            wantsLayer = true
            time.font = CardLook.digits(12, .medium)
            for v in [time, title, note, call] as [NSView] { addSubview(v) }
            call.action = { [weak self] in self?.url?.open() }
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        static func tall(_ l: Look, _ note: Bool) -> CGFloat { l == .now ? 22 : l == .past || !note ? 28 : 43 }
        func arrange() {
            let w = bounds.width, x = column + 27, room = call.isHidden ? 0 : 30
            time.textColor = look == .now ? petAccent : white(look == .past ? 0.52 : look == .on ? 1 : 0.66)
            title.textColor = white(look == .past ? 0.52 : 1); title.font = islandFont(13.5, look == .on ? .semibold : .medium)
            note.textColor = white(look == .on ? 0.75 : 0.52)
            note.isHidden = look == .past || look == .now; title.isHidden = look == .now
            time.stand(0, 14, column, .right)
            title.stand(x, 14, w - x - CGFloat(room)); note.stand(x, 30.5, w - x - CGFloat(room))
            call.frame = NSRect(x: w - 22, y: 0, width: 26, height: 26)
            needsDisplay = true
        }
        override func draw(_ dirty: NSRect) {
            let x = column + 12.5, c = pt(x, 9.5)
            // The line leaves room for the dot: nothing is painted over, whatever a card stands on.
            let gap: CGFloat = look == .past ? 5.5 : look == .ahead ? 7 : look == .on ? 8 : 0
            white(0.16).setFill()
            if !first { NSRect(x: x - 0.75, y: 0, width: 1.5, height: c.y - gap).fill() }
            if !last { NSRect(x: x - 0.75, y: c.y + gap, width: 1.5, height: bounds.height - c.y - gap).fill() }
            func disc(_ r: CGFloat, _ ink: NSColor) { ink.setFill(); NSBezierPath(cgPath: ellipse(c, r, r)).fill() }
            switch look {
            case .past: disc(3.5, CardLook.solid(0.34))
            case .ahead: let ring = NSBezierPath(cgPath: ellipse(c, 3.6, 3.6)); ring.lineWidth = 1.8; CardLook.solid(0.8).setStroke(); ring.stroke()
            case .on: disc(8, petAccent.withAlphaComponent(0.26)); disc(4.7, petAccent)
            case .now: petAccent.setFill(); NSRect(x: x, y: c.y - 0.75, width: bounds.width - x, height: 1.5).fill(); disc(4, petAccent)
            }
        }
        override func isAccessibilityElement() -> Bool { look != .now }
        override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
        override func accessibilityLabel() -> String? { [time.stringValue, title.stringValue, note.stringValue].filter { !$0.isEmpty }.joined(separator: ", ") }
    }
    private let head = plainLabel(), whole = islandLabel(12.5, .regular, 0.66, lines: 2), more = islandLabel(12, .regular, 0.52), rule = NSView(), later = islandLabel(12, .regular, 0.52)
    private var lines: [Line] = [], all: [TimeEvent] = [], known = false
    private static let most = 6
    override var corner: String { shut ? "" : TimeText.text(now, "EEEdMMM") }

    init(_ args: [String: Any]) {
        super.init(args, .events)
        rule.wantsLayer = true; rule.layer?.backgroundColor = white(0.1).cgColor
        add(head, whole, more, rule, later)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func read() -> Any {
        let day = Calendar.current.startOfDay(for: now)
        return TimeBook.events(day, Calendar.current.date(byAdding: .day, value: 2, to: day) ?? day.addingTimeInterval(2 * 86_400))
    }
    override func draw(_ found: Any) { all = found as? [TimeEvent] ?? []; known = true; beat(60) { [weak self] in self?.turn() } }

    private func turn() {
        let n = now, cal = Calendar.current, day = cal.startOfDay(for: n), night = cal.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
        let mine = all.filter { $0.start < night && $0.end > day && !$0.allDay }, tomorrow = all.filter { $0.start >= night && !$0.allDay } + all.filter { $0.allDay && $0.end > night.addingTimeInterval(3600) }, days = all.filter { $0.allDay && $0.start < night && $0.end > day }
        let on = mine.filter { $0.on(n) }, ahead = mine.filter { $0.start > n }

        // The one thing people want to know: free or not, and until when. Events that touch are one busy time.
        var free = n
        for e in mine where e.end > n { if e.start <= free.addingTimeInterval(60) { free = max(free, e.end) } }
        func big(_ a: String, _ b: String) -> NSAttributedString {
            let s = NSMutableAttributedString(string: a, attributes: [.font: islandFont(20, .semibold), .foregroundColor: white(1)])
            s.append(NSAttributedString(string: b, attributes: [.font: islandFont(20, .regular), .foregroundColor: white(0.6)]))
            s.addAttribute(.paragraphStyle, value: shortened, range: NSRange(location: 0, length: s.length)); return s
        }
        head.attributedStringValue = !on.isEmpty ? big("Busy", " until \(free >= night ? "tonight" : TimeText.clock(free))") : ahead.first.map { big("Free", " until \(TimeText.clock($0.start))") } ?? (!mine.isEmpty ? big("Free", " for the rest of today") : days.first.map { big($0.title, "") } ?? big("Nothing today", ""))
        let alone = mine.isEmpty && !days.isEmpty, names = (alone ? Array(days.dropFirst()) : days).map(\.title).joined(separator: ", ")
        CardLook.words(whole, alone ? (names.isEmpty ? "All day. Nothing else today." : "All day. Also " + names + ".") : names.isEmpty ? "" : "All day: " + names)

        // What is over goes first when there is no room for everything.
        let gone = mine.filter { $0.end <= n }, live = mine.filter { $0.end > n }, kept = gone.suffix(max(0, min(TimeAgenda.most - live.count, 2))) + live.prefix(TimeAgenda.most)
        var rows: [(Line.Look, TimeEvent?)] = kept.map { ($0.end <= n ? .past : $0.on(n) ? .on : .ahead, $0) }
        // Between two events, or before the first: the line of now.
        if on.isEmpty, !rows.isEmpty { rows.insert((.now, nil), at: rows.firstIndex { $0.0 == .ahead } ?? rows.count) }
        while lines.count > rows.count { lines.removeLast().removeFromSuperview() }
        while lines.count < rows.count { let l = Line(); lines.append(l); addSubview(l) }
        for (i, r) in rows.enumerated() {
            let l = lines[i], e = r.1
            l.look = r.0; l.first = i == 0; l.last = i == rows.count - 1
            l.time.stringValue = e.map { $0.start >= day ? TimeText.clock($0.start) : $0.end < night ? "– " + TimeText.clock($0.end) : "" } ?? TimeText.clock(n)
            l.title.stringValue = e?.title ?? ""
            l.note.stringValue = e.map { e in [r.0 == .on ? "\(TimeText.left(e.end.timeIntervalSince(n))) left" : e.end > e.start ? TimeText.span(e.end.timeIntervalSince(e.start)) : "", e.place].filter { !$0.isEmpty }.joined(separator: ", ") } ?? ""
            l.url = r.0 == .past ? nil : e?.call; l.call.isHidden = l.url == nil
        }
        let hidden = live.count - TimeAgenda.most
        CardLook.words(more, hidden > 0 ? "\(TimeText.number(hidden)) more later today" : "")
        CardLook.words(later, !ahead.isEmpty ? "" : tomorrow.first.map { fitted("Tomorrow \($0.allDay ? "all day" : TimeText.clock($0.start)): ", $0.title, tomorrow.count > 1 ? ", and \(TimeText.number(tomorrow.count - 1)) more" : "", 12, wish - CardLook.edge * 2) } ?? (!mine.isEmpty ? "" : days.isEmpty ? "Nothing tomorrow either." : "Nothing tomorrow."))
        onChange()
    }
    override func lay(_ w: CGFloat) -> CGFloat {
        guard known else { return 96 }
        head.isHidden = false; whole.isHidden = whole.stringValue.isEmpty; more.isHidden = more.stringValue.isEmpty; later.isHidden = later.stringValue.isEmpty; rule.isHidden = later.isHidden
        head.stand(0, 17, w)
        var y: CGFloat = 23
        if !whole.isHidden { y += whole.flow(0, y + 1, w) + 1 }
        if !lines.isEmpty { y += 12 }
        let column = lines.map(\.time.need).max() ?? 40
        for l in lines { l.isHidden = false; l.column = column; let h = Line.tall(l.look, !l.note.stringValue.isEmpty); l.frame = NSRect(x: 0, y: y, width: w, height: h); l.arrange(); y += h }
        if !more.isHidden { more.stand(column + 27, y + 10, w - column - 27); y += 14 } else if lines.last.map({ $0.look != .now && $0.look != .past && !$0.note.stringValue.isEmpty }) ?? false { y -= 8 }
        if !later.isHidden { rule.frame = NSRect(x: 0, y: y + 8, width: w, height: 1); later.stand(0, y + 27, w); y += 31 }
        return y
    }
    override var told: String {
        ([head.stringValue + ".", whole.stringValue] + lines.filter { $0.look != .now }.map { [$0.time.stringValue, $0.title.stringValue].filter { !$0.isEmpty }.joined(separator: " ") + ($0.note.stringValue.isEmpty || $0.look == .past ? "" : " (\($0.note.stringValue))") } + [more.stringValue, later.stringValue]).filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

// MARK: - reminders

private final class TimeTodos: TimeDiary {
    /// A reminder. A press ticks it off, another one within a few seconds takes that back.
    private final class Line: TimeKey {
        let title = plainLabel(), note = plainLabel(), box = HostView(frame: .zero), circle = CAShapeLayer(), tick = CAShapeLayer()
        var todo: TimeTodo, done = false
        init(_ t: TimeTodo) {
            todo = t
            super.init(frame: .zero)
            layer?.cornerRadius = 9; layer?.cornerCurve = .continuous
            for v in [box, title, note] as [NSView] { addSubview(v) }
            let r = CGRect(x: 1, y: 1, width: 18, height: 18), p = CGMutablePath()
            circle.path = CGPath(ellipseIn: r, transform: nil); circle.lineWidth = 1.6
            p.move(to: pt(5.8, 10.4)); p.addLine(to: pt(8.8, 13.4)); p.addLine(to: pt(14.3, 7.2))
            tick.path = p; tick.fillColor = nil; tick.strokeColor = onAccent.cgColor; tick.lineWidth = 2; tick.lineCap = .round; tick.lineJoin = .round
            for l in [circle, tick] { box.layer?.addSublayer(l) }
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func light() { layer?.backgroundColor = white(down ? 0.15 : hot ? 0.07 : 0).cgColor }
        override func accessibilityRole() -> NSAccessibility.Role? { .checkBox }
        override func accessibilityValue() -> Any? { done ? 1 : 0 }
        func set(_ d: Bool, _ detail: String, late: Bool, animated: Bool) {
            let was = done
            done = d
            name = todo.title + (detail.isEmpty ? "" : ", " + detail)
            title.attributedStringValue = NSAttributedString(string: todo.title, attributes: [.font: islandFont(13.5, .medium), .paragraphStyle: shortened, .foregroundColor: white(d ? 0.52 : 1), .strikethroughStyle: d ? NSUnderlineStyle.single.rawValue : 0, .strikethroughColor: white(0.52)])
            note.attributedStringValue = NSAttributedString(string: detail, attributes: [.font: islandFont(12), .paragraphStyle: shortened, .foregroundColor: late && !d ? CardLook.red : white(0.52)])
            CardLook.still {
                circle.fillColor = CardLook.green.withAlphaComponent(d ? 1 : 0).cgColor; circle.strokeColor = d ? CardLook.green.cgColor : white(0.45).cgColor
                tick.strokeEnd = d ? 1 : 0; tick.isHidden = !d
            }
            if animated, d, !was, CardLook.moves { tick.add(CardLook.springy("strokeEnd", 0, 1, 0.35), forKey: "tick") }
        }
        func arrange() {
            let one = note.stringValue.isEmpty
            box.frame = NSRect(x: 8, y: ((bounds.height - 20) / 2).rounded(), width: 20, height: 20)
            title.stand(38, one ? bounds.midY + 4.5 : 17, bounds.width - 46); note.stand(38, 32.5, bounds.width - 46)
        }
    }
    private let head = plainLabel(), sub = islandLabel(12.5, .regular, 0.66), more = islandLabel(12, .regular, 0.52), notice = islandLabel(12, .regular, 0.66, lines: 2)
    private var lines: [Line] = [], all: [TimeTodo] = [], ticked: [String: (todo: TimeTodo, at: Date)] = [:], known = false
    private static let most = 6, work = DispatchQueue(label: "claude9.reminders")

    init(_ args: [String: Any]) { super.init(args, .reminders); add(head, sub, more, notice) }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func read() throws -> Any { try TimeBook.todos() }
    override func draw(_ found: Any) {
        let n = now
        // The most urgent first; those without a date last, the important ones of them before the others.
        all = (found as? [TimeTodo] ?? []).enumerated().sorted { a, b in
            (a.element.due ?? .distantFuture, a.element.urgent ? 0 : 1, a.offset) < (b.element.due ?? .distantFuture, b.element.urgent ? 0 : 1, b.offset)
        }.map(\.element)
        known = true
        for (id, t) in ticked where n.timeIntervalSince(t.at) > 4 { ticked[id] = nil }
        turn()
        beat(60) { [weak self] in self?.turn() }
    }
    /// "Yesterday", "Today, 5:00 PM", "Friday".
    private func when(_ t: TimeTodo) -> String {
        guard let d = t.due else { return "" }
        let n = TimeDate(now).days(to: TimeDate(d)), day = n == 0 ? "Today" : n == 1 ? "Tomorrow" : n == -1 ? "Yesterday" : (2...6).contains(n) ? TimeText.text(d, "EEEE") : TimeText.text(d, TimeDate(d).y == TimeDate(now).y ? "dMMM" : "dMMMy")
        return day + (t.timed ? ", " + TimeText.clock(d) : "")
    }
    private func turn() {
        // One that has just been ticked off keeps its place for a moment, so that it can be taken back.
        var list = all.filter { ticked[$0.id] == nil } + ticked.values.map(\.todo)
        let n = now, day = Calendar.current.startOfDay(for: n), night = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
        func late(_ t: TimeTodo) -> Bool { t.due.map { $0 < (t.timed ? n : day) } ?? false }
        let place = Dictionary(all.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a }), was = order
        func rank(_ t: TimeTodo) -> Int { was[t.id] ?? 1_000_000 + (place[t.id] ?? 0) }
        list.sort { rank($0) < rank($1) }
        let shown = Array(list.prefix(TimeTodos.most)), open = all.filter { ticked[$0.id] == nil }
        order = Dictionary(shown.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        for l in lines where !shown.contains(where: { $0.id == l.todo.id }) { l.removeFromSuperview() }
        lines = shown.map { t in
            let l = lines.first { $0.todo.id == t.id } ?? { let l = Line(t); addSubview(l); return l }()
            l.todo = t
            l.action = { [weak self] in self?.press(t) }
            l.set(ticked[t.id] != nil, [when(t), t.list].filter { !$0.isEmpty }.joined(separator: ", "), late: late(t), animated: isOn)
            return l
        }
        let due = open.filter { ($0.due ?? .distantFuture) < night }.count, over = open.filter(late).count
        head.attributedStringValue = open.isEmpty ? NSAttributedString(string: "All done", attributes: [.font: islandFont(24, .semibold), .foregroundColor: white(1)]) : TimeText.big("\(TimeText.number(due > 0 ? due : open.count)) \(due > 0 ? "for today" : "open")", 34, small: 17)
        CardLook.words(sub, open.isEmpty ? "No open reminders." : over > 0 ? "\(TimeText.number(over)) overdue, \(TimeText.number(open.count)) open in all" : due > 0 ? "\(TimeText.number(open.count)) open in all" : "Nothing is due today.")
        CardLook.words(more, list.count > shown.count ? "\(TimeText.number(list.count - shown.count)) more in Reminders" : "")
        onChange()
    }
    private var order: [String: Int] = [:]
    private func press(_ t: TimeTodo) {
        let done = ticked[t.id] == nil
        notice.stringValue = ""
        ticked[t.id] = done ? (t, now) : nil
        if !done, !all.contains(where: { $0.id == t.id }) { all.append(t) }
        turn()
        TimeTodos.work.async { [weak self] in
            var why: String?
            do { try TimeBook.tick(t.id, done) } catch { why = (error as? C9Error)?.msg ?? error.localizedDescription }
            DispatchQueue.main.async {
                guard let self else { return }
                if let why { self.ticked[t.id] = nil; self.notice.stringValue = why; self.turn(); return }
                guard done else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 4.2) { [weak self] in
                    guard let self, let k = self.ticked[t.id], self.now.timeIntervalSince(k.at) > 4 else { return }
                    self.ticked[t.id] = nil; self.all.removeAll { $0.id == t.id }
                    if self.isOn { CardLook.soften(self) }
                    self.turn()
                }
            }
        }
    }
    override func lay(_ w: CGFloat) -> CGFloat {
        guard known else { return 96 }
        for v in [head, sub] as [NSView] { v.isHidden = false }
        more.isHidden = more.stringValue.isEmpty; notice.isHidden = notice.stringValue.isEmpty
        head.stand(0, 27, w); sub.stand(0, 46, w)
        var y: CGFloat = 50
        if !lines.isEmpty { y += 9 }
        for l in lines { l.isHidden = false; let h: CGFloat = l.note.stringValue.isEmpty ? 34 : 42; l.frame = NSRect(x: -8, y: y, width: w + 16, height: h); l.arrange(); y += h }
        if !lines.isEmpty { y -= 5 }
        if !more.isHidden { more.stand(30, y + 17, w - 30); y += 21 }
        if !notice.isHidden { y += notice.flow(0, y + 8, w) + 8 }
        return y
    }
    override var told: String { with(notice.stringValue, "\(head.stringValue). \(sub.stringValue)" + lines.map { "\n\($0.done ? "Done: " : "")\($0.name)" }.joined() + (more.stringValue.isEmpty ? "" : "\n\(more.stringValue)")) }
}

// MARK: - weather

/// What Open-Meteo says about one place, in degrees Celsius and km/h.
private struct TimeSky {
    struct Hour { var at: Date, temp: Double, code: Int, day: Bool }
    struct Day { var noon: Date, low: Double, high: Double, code: Int, rain: Double? }
    var temp: Double, feels: Double?, code: Int, day: Bool, wind: Double?, damp: Double?, hours: [Hour] = [], days: [Day] = [], zone: TimeZone?, got: Date

    /// The answer of https://api.open-meteo.com/v1/forecast. What is missing or odd is left out, not guessed.
    init(_ d: Data, now: Date) throws {
        guard let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { throw C9Error("The weather service sent something Nine cannot read.") }
        if let r = j["reason"] as? String { throw C9Error("The weather service says: \(clean(r, 120))") }
        // Only what can be: a slip of the service must not show nonsense, or stop Claude9.
        func number(_ v: Any?, _ most: Double = 1000) -> Double? { (num(v) ?? (v as? String).flatMap(Double.init)).flatMap { abs($0) <= most ? $0 : nil } }
        func degrees(_ v: Any?) -> Double? { number(v, 100) }
        let away = number(j["utc_offset_seconds"], 64_800), shift = away ?? 0
        let iso = DateFormatter(); iso.locale = Locale(identifier: "en_US_POSIX"); iso.timeZone = TimeZone(secondsFromGMT: 0)
        // Seconds since 1970, or the time on the clocks there ("2026-12-22T14:00", "2026-12-22").
        func moment(_ v: Any?) -> Date? { instant(v).flatMap { abs($0.timeIntervalSince(now)) < 40 * 86_400 ? $0 : nil } }
        func instant(_ v: Any?) -> Date? {
            if let n = num(v) { return Date(timeIntervalSince1970: n) }
            guard let s = v as? String else { return nil }
            if let n = Double(s) { return Date(timeIntervalSince1970: n) }
            for f in ["yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd"] { iso.dateFormat = f; if let d = iso.date(from: s) { return d.addingTimeInterval(-shift) } }
            return nil
        }
        func table(_ k: String) -> (row: (Int, String) -> Any?, count: Int) {
            let t = j[k] as? [String: Any] ?? [:]
            return ({ i, c in (t[c] as? [Any])?[safe: i] }, min((t["time"] as? [Any])?.count ?? 0, 400))
        }
        let h = table("hourly"), y = table("daily"), c = j["current"] as? [String: Any] ?? [:]
        hours = (0..<h.count).compactMap { i in
            guard let at = moment(h.row(i, "time")), let t = degrees(h.row(i, "temperature_2m")) else { return nil }
            return Hour(at: at, temp: t, code: number(h.row(i, "weather_code")).map { Int($0) } ?? -1, day: number(h.row(i, "is_day")).map { $0 > 0 } ?? true)
        }.sorted { $0.at < $1.at }
        days = (0..<y.count).compactMap { i in
            guard let at = moment(y.row(i, "time")), let a = degrees(y.row(i, "temperature_2m_min")), let b = degrees(y.row(i, "temperature_2m_max")) else { return nil }
            // (A day is told by its midnight there. Should that ever be the one of Greenwich, it is still the same day.)
            let greenwich = Int(at.timeIntervalSince1970) % 86_400 == 0
            return Day(noon: at.addingTimeInterval(43_200 - (greenwich ? shift : 0)), low: min(a, b), high: max(a, b), code: number(y.row(i, "weather_code")).map { Int($0) } ?? -1, rain: number(y.row(i, "precipitation_probability_max"), 100))
        }.sorted { $0.noon < $1.noon }
        // Without "current", the hour that is on.
        let here = hours.last { $0.at <= now }
        guard let t = degrees(c["temperature_2m"]) ?? here?.temp else { throw C9Error("The weather service had no temperature for this place.") }
        temp = t; feels = degrees(c["apparent_temperature"]); wind = number(c["wind_speed_10m"]); damp = number(c["relative_humidity_2m"], 100)
        code = number(c["weather_code"]).map { Int($0) } ?? here?.code ?? -1; day = number(c["is_day"]).map { $0 > 0 } ?? here?.day ?? true
        // The clock there. (A zone that is newer than this macOS has at least its distance from Greenwich.)
        zone = (j["timezone"] as? String).flatMap(TimeZone.init(identifier:)) ?? away.flatMap { TimeZone(secondsFromGMT: Int($0)) }; got = now
    }

    /// The WMO's numbers for weather, as Open-Meteo lists them.
    static func words(_ code: Int) -> String {
        switch code {
        case 0: return "Clear"
        case 1: return "Mostly clear"
        case 2: return "Partly cloudy"
        case 3: return "Overcast"
        case 45, 48: return "Fog"
        case 51, 53, 55: return "Drizzle"
        case 56, 57: return "Freezing drizzle"
        case 61: return "Light rain"
        case 63: return "Rain"
        case 65: return "Heavy rain"
        case 66, 67: return "Freezing rain"
        case 71: return "Light snow"
        case 73: return "Snow"
        case 75: return "Heavy snow"
        case 77: return "Snow grains"
        case 80, 81: return "Showers"
        case 82: return "Heavy showers"
        case 85, 86: return "Snow showers"
        case 95: return "Thunderstorm"
        case 96, 99: return "Thunderstorm with hail"
        default: return ""
        }
    }
    static func symbol(_ code: Int, _ day: Bool) -> String {
        switch code {
        case 0, 1: return day ? "sun.max.fill" : "moon.stars.fill"
        case 2: return day ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55: return "cloud.drizzle.fill"
        case 56, 57, 66, 67: return "cloud.sleet.fill"
        case 61, 63: return "cloud.rain.fill"
        case 65, 82: return "cloud.heavyrain.fill"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow.fill"
        case 80, 81: return day ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill"
        case 95: return "cloud.bolt.rain.fill"
        case 96, 99: return "cloud.hail.fill"
        default: return "thermometer.medium"
        }
    }
}

/// Asks Open-Meteo (free, without a key). It learns which place, to about a kilometre, and nothing about the person.
private enum TimeNet {
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 12; c.timeoutIntervalForResource = 20; c.httpShouldSetCookies = false; c.httpCookieAcceptPolicy = .never; c.urlCache = nil
        return URLSession(configuration: c)
    }()
    static func address(_ host: String, _ path: String, _ q: [(String, String)]) -> URL? {
        var c = URLComponents(); c.scheme = "https"; c.host = host; c.path = path; c.queryItems = q.map { URLQueryItem(name: $0.0, value: $0.1) }
        return c.url
    }
    /// Background thread, up to half a minute. One more try when it did not work.
    static func get(_ u: URL, _ once: (URL) throws -> Data = TimeNet.once) throws -> Data {
        do { return try once(u) } catch {
            Thread.sleep(forTimeInterval: testMode ? 0.05 : 3)
            guard !Safety.shared.stopped else { throw C9Error("Claude9 is stopped.") }
            return try once(u)
        }
    }
    static func once(_ u: URL) throws -> Data {
        guard !testMode else { throw URLError(.notConnectedToInternet) }        // never in a test
        guard !Safety.shared.stopped, !ScreenLock.blocked else { throw C9Error("Nine looks up nothing while Claude9 is stopped or the screen is locked.") }
        final class Box { var d: Data?, r: URLResponse?, e: Error? }
        let box = Box(), sem = DispatchSemaphore(value: 0)
        let t = session.dataTask(with: u) { box.d = $0; box.r = $1; box.e = $2; sem.signal() }
        t.resume()
        guard sem.wait(timeout: .now() + 22) == .success else { t.cancel(); throw URLError(.timedOut) }
        if let e = box.e { throw e }
        let code = (box.r as? HTTPURLResponse)?.statusCode ?? 0
        // (400 comes with the reason in it.)
        guard let d = box.d, d.count < 3_000_000, code == 200 || code == 400 else { throw C9Error(code == 429 ? "The weather service is busy." : "The weather service has a problem (\(code)).") }
        return d
    }
    static func offline(_ e: Error) -> Bool { [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .cannotFindHost, .dnsLookupFailed].contains((e as? URLError)?.code) }
    static func words(_ e: Error) -> String {
        if let c = e as? C9Error { return c.msg }
        switch (e as? URLError)?.code {
        case .notConnectedToInternet?, .networkConnectionLost?, .dataNotAllowed?, .internationalRoamingOff?: return "This Mac is offline."
        case .timedOut?, .cannotFindHost?, .cannotConnectToHost?, .dnsLookupFailed?: return "The weather service cannot be reached."
        case .appTransportSecurityRequiresSecureConnection?, .secureConnectionFailed?, .serverCertificateUntrusted?: return "Something on this network is in the way of the weather service."
        default: return "The weather could not be loaded."
        }
    }
    static func forecast(_ p: TimePlace) -> URL? {
        address("api.open-meteo.com", "/v1/forecast", [
            ("latitude", String(format: "%.2f", p.lat)), ("longitude", String(format: "%.2f", p.lon)),
            ("current", "temperature_2m,apparent_temperature,relative_humidity_2m,is_day,weather_code,wind_speed_10m"), ("hourly", "temperature_2m,weather_code,is_day"),
            ("daily", "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"), ("timezone", "auto"), ("timeformat", "unixtime"), ("forecast_days", "6"),
        ])
    }
    static func search(_ name: String) -> URL? {
        address("geocoding-api.open-meteo.com", "/v1/search", [("name", name), ("count", "10"), ("language", Locale.current.language.languageCode?.identifier ?? "en"), ("format", "json")])
    }
    /// Looks a name up. Background thread.
    static func find(_ text: String, _ once: (URL) throws -> Data) throws -> TimePlace? {
        let p = text.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let name = p.first, name.count > 1, let u = search(name) else { return nil }
        return try place(try get(u, once), p[safe: 1] ?? "")
    }
    /// The answer of the search: the best known place of that name, in the country or state that `tail` names; nil when
    /// there is none.
    static func place(_ d: Data, _ tail: String = "") throws -> TimePlace? {
        guard let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { throw C9Error("The weather service sent something Nine cannot read.") }
        if let r = j["reason"] as? String { throw C9Error("The weather service says: \(clean(r, 120))") }
        let want = TimePlace.lands(tail), t = TimePlace.plain(tail)
        func region(_ r: [String: Any]) -> String { TimePlace.plain(r["admin1"] as? String ?? "") }
        let all = (j["results"] as? [[String: Any]] ?? []).compactMap { r -> (TimePlace, Bool)? in
            guard let n = r["name"] as? String, let lat = num(r["latitude"]), let lon = num(r["longitude"]), abs(lat) <= 90, abs(lon) <= 180 else { return nil }
            let land = (r["country_code"] as? String ?? "").uppercased(), state = land == "US" ? TimePlace.states.first { $0.name == region(r) }?.code : nil
            let there = want.contains(land) || state.map { want.contains("US-" + $0) } ?? false || [region(r), TimePlace.plain(r["country"] as? String ?? "")].contains(t)
            // Two towns of one name are kept apart by what was written behind it.
            let part = tail.isEmpty ? "" : (land == "US" ? r["admin1"] : r["country"]) as? String ?? ""
            return (TimePlace(name: clean(n, 60) + (part.isEmpty ? "" : ", " + clean(part, 40)), zone: (r["timezone"] as? String).flatMap { TimeZone(identifier: $0) != nil ? $0 : nil } ?? TimeZone.current.identifier, lat: lat, lon: lon), there)
        }
        return t.isEmpty ? all.first?.0 : all.first { $0.1 }?.0 ?? (want.isEmpty ? all.first?.0 : nil)
    }

    // Tests only: made-up answers in the documented form.
    static func made(_ how: String) -> (URL) throws -> Data {
        var calls = 0
        return { u in
            calls += 1
            if how == "offline" || (how == "flaky" && calls % 2 == 1) { throw URLError(.notConnectedToInternet) }
            if how == "broken" { return Data("<html>".utf8) }
            if how == "absurd" {
                let n = Date().timeIntervalSince1970
                return Data(#"{"utc_offset_seconds":1e300,"timezone":7,"current":{"time":1e300,"temperature_2m":1e300,"weather_code":1e300,"wind_speed_10m":-1e300,"relative_humidity_2m":"61"},"hourly":{"time":[\#(n - 600),1e300,"\#(n + 3000)","soon",null,\#(n + 6600)],"temperature_2m":[21.4,3,"1e999","22.5",5,22.9],"weather_code":[1e300,2],"is_day":["1"]},"daily":{"time":[1e300,\#(n - 3600)],"temperature_2m_max":[1,24],"temperature_2m_min":[0,"14.2"],"weather_code":{"no":"list"},"precipitation_probability_max":[1,1e300]}}"#.utf8)
            }
            if how == "refused" { return Data(#"{"error":true,"reason":"Latitude must be in range of -90 to 90°. Given: 123.0."}"#.utf8) }
            let q = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if u.path == "/v1/search" {
                if q.first(where: { $0.name == "name" })?.value?.lowercased() == "paris" {
                    return Data(#"{"results":[{"id":2988507,"name":"Paris","latitude":48.85341,"longitude":2.3488,"country_code":"FR","timezone":"Europe/Paris","population":2138551,"country":"France","admin1":"Île-de-France"},{"id":4717560,"name":"Paris","latitude":33.66094,"longitude":-95.55551,"country_code":"US","timezone":"America/Chicago","population":24782,"country":"United States","admin1":"Texas","admin2":"Lamar"}],"generationtime_ms":0.7}"#.utf8)
                }
                guard q.first(where: { $0.name == "name" })?.value?.lowercased() == "hallstatt" else { return Data(#"{"generationtime_ms":0.4}"#.utf8) }
                return Data(#"{"results":[{"id":2776794,"name":"Hallstatt","latitude":47.56,"longitude":13.65,"elevation":511.0,"feature_code":"PPL","country_code":"AT","timezone":"Europe/Vienna","country":"Austria"}],"generationtime_ms":0.9}"#.utf8)
            }
            let cold = (q.first { $0.name == "latitude" }?.value).flatMap(Double.init).map { $0 > 30 } ?? false
            let start = floor(Date().timeIntervalSince1970 / 86_400) * 86_400 - 7200, base = cold ? -2.0 : 23.0
            func t(_ h: Int) -> Double { ((base + 6 * sin(Double(h % 24 - 9) / 24 * 2 * .pi) - Double(h / 24) * 0.6) * 10).rounded() / 10 }
            func code(_ h: Int) -> Int { cold ? [3, 71, 73, 3, 2][h / 5 % 5] : [0, 2, 3, 80, 95, 1][h / 4 % 6] }
            let hours = Array(0..<144), days = Array(0..<6), n = Int((Date().timeIntervalSince1970 - start) / 3600)
            var j: [String: Any] = ["latitude": 0.0, "longitude": 30.0, "generationtime_ms": 0.12, "utc_offset_seconds": 7200, "timezone": "Etc/GMT-2", "timezone_abbreviation": "GMT+2", "elevation": 1277.0]
            j["current"] = ["time": start + Double(n) * 3600, "interval": 900, "temperature_2m": t(n), "apparent_temperature": t(n) + 1.6, "relative_humidity_2m": 61, "is_day": (6..<19).contains(n % 24) ? 1 : 0, "weather_code": code(n), "wind_speed_10m": 11.9]
            j["hourly"] = ["time": hours.map { start + Double($0) * 3600 }, "temperature_2m": hours.map { $0 == 30 ? NSNull() : t($0) as Any }, "weather_code": hours.map(code), "is_day": hours.map { (6..<19).contains($0 % 24) ? 1 : 0 }]
            j["daily"] = ["time": days.map { start + Double($0) * 86_400 }, "weather_code": days.map { code($0 * 24 + 15) }, "temperature_2m_max": days.map { t($0 * 24 + 15) }, "temperature_2m_min": days.map { t($0 * 24 + 3) }, "precipitation_probability_max": [15, 60, 85, 5, 0, 30]]
            return try JSONSerialization.data(withJSONObject: j)
        }
    }
}

private final class TimeWeather: TimeBody {
    /// The span between a day's lowest and highest temperature, within that of all the days on show.
    private final class Span: NSView {
        var from = 0.0, to = 1.0, dot: Double?
        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func draw(_ dirty: NSRect) {
            let h: CGFloat = 4, y = bounds.midY - h / 2
            func bar(_ a: CGFloat, _ b: CGFloat, _ ink: NSColor) { ink.setFill(); NSBezierPath(roundedRect: NSRect(x: a, y: y, width: max(b - a, h), height: h), xRadius: h / 2, yRadius: h / 2).fill() }
            let w = bounds.width
            bar(0, w, white(0.10)); bar(w * CGFloat(from), w * CGFloat(to), white(0.62))
            guard let dot else { return }
            // Now, in orange.
            let c = pt(min(max(w * CGFloat(dot), 4.5), w - 4.5), bounds.midY)
            CardLook.black.setFill(); NSBezierPath(cgPath: ellipse(c, 6, 6)).fill(); petAccent.setFill(); NSBezierPath(cgPath: ellipse(c, 4, 4)).fill()
        }
    }
    private struct Column { let name = islandLabel(11.5, .medium, 0.52), pic = Glyph(), temp = plainLabel() }
    private struct Row { let name = islandLabel(13, .medium), pic = Glyph(), rain = islandLabel(11.5, .medium, 0.66), low = plainLabel(), high = plainLabel(), span = Span() }
    private let temp = plainLabel(), pic = Glyph(), what = islandLabel(15, .semibold), more = islandLabel(12.5, .regular, 0.6), today = islandLabel(12.5, .medium, 0.66), city = TimeWhere(), notice = islandLabel(12.5, .regular, 0.75, lines: 3), again = IslandButton("Try again", look: .pill) {}
    private let rules = [NSView(), NSView()], source = islandLabel(11, .regular, 0.52)
    private var widest: CGFloat = 0     // of the names of hours, in the person's language
    private let columns = (0..<8).map { _ in Column() }, rows = (0..<5).map { _ in Row() }
    private var sky: TimeSky?, why = "", later = "", line = "", waiting = true, own = false, path: NWPathMonitor?
    override var wish: CGFloat { 360 }
    override var every: Double? { 1200 }

    // Read by `fetch` on its own thread.
    private let lock = NSLock()
    private var _spot: TimePlace?, _name: String?, _fresh = false
    private var spot: TimePlace? { get { lock.lock(); defer { lock.unlock() }; return _spot } set { lock.lock(); _spot = newValue; lock.unlock() } }
    private var name: String? { get { lock.lock(); defer { lock.unlock() }; return _name } set { lock.lock(); _name = newValue; lock.unlock() } }
    /// The last answers, so that a card that comes back has something to show and does not ask again at once. Main thread.
    private static var kept: [String: TimeSky] = [:]
    private static func key(_ p: TimePlace) -> String { String(format: "%.2f,%.2f", p.lat, p.lon) }
    private let load: (URL) throws -> Data

    /// `later`: when it tries again by itself.
    private struct Answer { var place: TimePlace?, sky: TimeSky?, problem: String?, later = "", offline = false }

    override init(_ args: [String: Any]) {
        load = testMode ? TimeNet.made(args["test"] as? String ?? "") : TimeNet.once
        super.init(args)
        if let c = words("city", "place", "location") { spot = TimePlace.find(c); if spot == nil { name = c } } else { own = true; spot = TimePlace.here }
        for r in rules { r.wantsLayer = true; r.layer?.backgroundColor = white(0.1).cgColor }
        add(temp, pic, what, more, today, city, notice, again, rules[0], rules[1], source)
        for c in columns { add(c.name, c.pic, c.temp) }
        for r in rows { add(r.name, r.pic, r.rain, r.low, r.high, r.span) }
        again.action = { [weak self] in self?.hurry() }
        city.onCity = { [weak self] s in
            guard let self else { return nil }
            if let p = TimePlace.find(s) { self.choose(p); return nil }
            self.seek(s)
            return "Looking for \(quoted(s))…"
        }
        city.onChange = { [weak self] in self?.onChange() }
        sky = spot.flatMap { TimeWeather.kept[TimeWeather.key($0)] }
        waiting = sky == nil
        draw()
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func arrive() { beat(300) { [weak self] in guard let self else { return }; self.draw(); if !self.later.isEmpty { self.look() } } }
    override func rest() { listen(false) }
    override func woke() {
        super.woke()
        // Perhaps in another time zone.
        if own, let p = TimePlace.here, p != spot { adopt(p); restart() } else { look() }
    }
    /// Offline: it looks again as soon as there is a network.
    private func listen(_ on: Bool) {
        guard on, isOn, !testMode else { path?.cancel(); path = nil; return }
        guard path == nil else { return }
        let m = NWPathMonitor(); var was = NWPath.Status.satisfied
        m.pathUpdateHandler = { [weak self] p in
            defer { was = p.status }
            guard was != .satisfied, p.status == .satisfied else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if let self, self.path != nil { self.look() } }
        }
        m.start(queue: .main); path = m
    }

    // MARK: asking

    private func adopt(_ p: TimePlace) { spot = p; name = nil; sky = TimeWeather.kept[TimeWeather.key(p)]; why = ""; waiting = sky == nil; draw(); onChange() }
    private func choose(_ p: TimePlace) { TimePlace.setHome(p); own = true; adopt(p); restart() }
    private func hurry() { lock.lock(); _fresh = true; lock.unlock(); why = ""; waiting = sky == nil; draw(); onChange(); restart() }
    /// The base looks again only when the last look is over: being switched off and on begins a new one.
    private func restart() { if isOn { live(false); live(true) } }
    /// A place that is not on Nine's own list: the service knows villages too.
    private func seek(_ s: String) {
        let load = load
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var found: TimePlace?, why: String?
            do { found = try TimeNet.find(s, load) } catch { why = TimeNet.words(error) }
            DispatchQueue.main.async {
                guard let self, self.city.open else { return }
                if let p = found { TimePlace.learn(p); self.city.finish(nil); self.choose(p) } else { self.city.finish(why ?? "No place called \(quoted(s)) was found.") }
            }
        }
    }
    override func fetch() throws -> Any? {
        defer { stay() }
        lock.lock(); let fresh = _fresh; _fresh = false; lock.unlock()
        do {
            var p = spot
            if p == nil, let n = name {
                p = try TimeNet.find(n, load)
                guard p != nil else { return Answer(problem: "No place called \(quoted(n)) was found.") }
            }
            guard let p else { return Answer(problem: "Choose a city, and Nine looks up the weather there.") }
            let old = DispatchQueue.main.sync { TimeWeather.kept[TimeWeather.key(p)] }
            if !fresh, let old, now.timeIntervalSince(old.got) < 600, now >= old.got { return Answer(place: p, sky: old) }
            guard let u = TimeNet.forecast(p) else { return Answer(place: p, problem: "Nine could not ask for this place.") }
            return Answer(place: p, sky: try TimeSky(try TimeNet.get(u, load), now: now))
        } catch {
            let off = TimeNet.offline(error)
            return Answer(place: spot, problem: TimeNet.words(error), later: off ? "Nine looks again when it is back online." : "Nine looks again in a few minutes.", offline: off)
        }
    }
    override func show(_ found: Any?) {
        guard let a = found as? Answer else { return }
        waiting = false
        if let p = a.place { if spot == nil { TimePlace.learn(p) }; spot = p; name = nil }
        if let s = a.sky, let p = a.place { sky = s; TimeWeather.kept[TimeWeather.key(p)] = s; if TimeWeather.kept.count > 12 { TimeWeather.kept = [TimeWeather.key(p): s] } }
        // An old answer is better than none for half a day; then it is none.
        if let s = sky, now.timeIntervalSince(s.got) > 43_200 { sky = nil }
        why = a.problem ?? ""; later = a.later
        listen(a.offline)
        draw(); onChange()
    }

    // MARK: showing

    private static let unit = UnitTemperature(forLocale: .current, usage: .weather)
    private static func degrees(_ c: Double) -> String {
        let v = Measurement(value: c, unit: UnitTemperature.celsius).converted(to: unit).value.rounded()
        return TimeText.number(Int(v == 0 ? 0 : v)).replacingOccurrences(of: "-", with: "−") + "°"
    }
    private func draw() {
        let n = now
        city.set(spot?.shown ?? (name.map { clean($0, 60) } ?? "Choose a city"))
        line = !why.isEmpty ? [why, sky.map { stops("This is from \(TimeText.clock($0.got)).") } ?? later].filter { !$0.isEmpty }.joined(separator: " ") : waiting ? "Looking at the sky…" : ""
        guard let s = sky else { return }
        let zone = s.zone ?? spot?.clock ?? .current
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        func number(_ c: Double, _ size: CGFloat, _ ink: CGFloat = 1, _ weight: NSFont.Weight = .medium) -> NSAttributedString { NSAttributedString(string: TimeWeather.degrees(c), attributes: [.font: CardLook.digits(size, weight), .foregroundColor: white(ink), .kern: size > 24 ? -1 : 0]) }
        // An answer from some hours ago still knows about this hour.
        let old = n.timeIntervalSince(s.got) > 2700, here = s.hours.last { $0.at <= n }, t = old ? here?.temp ?? s.temp : s.temp, code = old ? here?.code ?? s.code : s.code, day = old ? here?.day ?? s.day : s.day
        temp.attributedStringValue = number(t, 54, 1, .semibold)
        pic.set(TimeSky.symbol(code, day), 32, .medium, CardLook.solid(0.92))
        CardLook.words(what, TimeSky.words(code))
        let wind = s.wind.map { "wind " + TimeText.apart(Measurement(value: $0, unit: UnitSpeed.kilometersPerHour).formatted(.measurement(width: .abbreviated, usage: .wind, numberFormatStyle: .number.precision(.fractionLength(0))))) }
        let facts = [s.feels.map { "Feels like \(TimeWeather.degrees($0))" }, wind, s.damp.map { "humidity " + TimeText.percent($0 / 100) }].compactMap { $0 }.joined(separator: ", ")
        CardLook.words(more, old ? "" : facts.prefix(1).uppercased() + facts.dropFirst())

        let night = cal.startOfDay(for: n)
        widest = [0, 10, 12, 22].map { CardLook.width(TimeText.text(night.addingTimeInterval($0 * 3600), "j", zone), islandFont(11.5, .medium)) }.max() ?? 0
        let next = [nil] + s.hours.filter { $0.at > n }.prefix(columns.count - 1).map { Optional($0) }
        for (i, c) in columns.enumerated() {
            let h = next[safe: i] ?? nil, first = i == 0, some = first || h != nil
            c.name.stringValue = first ? "Now" : h.map { TimeText.text($0.at, "j", zone) } ?? ""; c.name.textColor = white(first ? 1 : 0.52)
            c.pic.set(some ? TimeSky.symbol(first ? code : h!.code, first ? day : h!.day) : nil, 14, .medium, CardLook.solid(0.85))
            c.temp.attributedStringValue = some ? number(first ? t : h!.temp, 14) : NSAttributedString()
        }
        let days = Array(s.days.filter { cal.startOfDay(for: $0.noon) >= cal.startOfDay(for: n) }.prefix(rows.count)), low = days.map(\.low).min() ?? 0, high = max(days.map(\.high).max() ?? 1, low + 1)
        CardLook.words(today, days.first.flatMap { cal.isDate($0.noon, inSameDayAs: n) ? "\(TimeText.apart(TimeWeather.degrees($0.low))) to \(TimeText.apart(TimeWeather.degrees($0.high)))" : nil } ?? "")
        for (i, r) in rows.enumerated() {
            guard let d = days[safe: i] else { r.name.stringValue = ""; continue }
            let now = cal.isDate(d.noon, inSameDayAs: n)
            r.name.stringValue = now ? "Today" : TimeText.text(d.noon, "EEE", zone)
            r.pic.set(TimeSky.symbol(d.code, true), 13, .medium, CardLook.solid(0.85))
            r.rain.stringValue = d.rain.map { $0 >= 10 ? TimeText.percent($0 / 100) : "" } ?? ""; r.rain.toolTip = [71, 73, 75, 77, 85, 86].contains(d.code) ? "Chance of snow" : "Chance of rain"
            r.low.attributedStringValue = number(d.low, 13, 0.6); r.high.attributedStringValue = number(d.high, 13)
            r.span.from = (d.low - low) / (high - low); r.span.to = (d.high - low) / (high - low); r.span.dot = now ? min(max((t - low) / (high - low), 0), 1) : nil
            r.span.needsDisplay = true
        }
        source.stringValue = "Open-Meteo.com, \(TimeText.clock(s.got))"
    }
    override func place(_ w: CGFloat) -> CGFloat {
        let some = sky != nil, open = city.open
        for v in [temp, pic, what, more, today] as [NSView] { v.isHidden = !some || open }
        for v in rules + [source] { v.isHidden = !some }
        for c in columns { for v in [c.name, c.pic, c.temp] as [NSView] { v.isHidden = !some } }
        for r in rows { for v in [r.name, r.pic, r.rain, r.low, r.high, r.span] as [NSView] { v.isHidden = !some || r.name.stringValue.isEmpty } }
        // (While a city is being typed, the sentence is about that.)
        notice.stringValue = open ? city.problem : line
        notice.isHidden = notice.stringValue.isEmpty; again.isHidden = why.isEmpty || open || spot == nil
        city.fit(0, some ? 0 : -4, w, left: !some && !open, free: some ? w - temp.need - 66 : w)
        guard some else {
            var y = 26 + notice.flow(0, 26, w)
            if !again.isHidden { again.frame = NSRect(x: 0, y: y + 10, width: again.width + 6, height: 30); y += 40 }
            return max(y, 60)
        }
        temp.stand(-2, 43, 150)
        pic.frame = NSRect(x: temp.need + 8, y: 2, width: 52, height: 44)
        today.stand(w - 130, 43, 130, .right)
        let up: CGFloat = what.stringValue.isEmpty ? 18 : 0         // the service did not say what sort of weather it is
        what.stand(0, 68, w); more.stand(0, 86 - up, w)
        var y: CGFloat = (more.stringValue.isEmpty ? 74 : 92) - up
        if open { notice.flow(0, 26, w) } else if !notice.isHidden {
            y += notice.flow(0, y + 4, w - (again.isHidden ? 0 : again.width + 10)) + 4
            again.frame = NSRect(x: w - again.width, y: y - 25, width: again.width, height: 26)
        }
        rules[0].frame = NSRect(x: 0, y: y + 9, width: w, height: 1); y += 10
        // Where hours have long names ("下午3時") fewer of them stand here. The widest of the day counts, so that nothing jumps
        // as the day goes on.
        let edge = max(18, (widest / 2).rounded(.up)), fit = min(columns.count, max(4, Int((w - edge * 2) / (widest + 3)) + 1)), step = (w - edge * 2) / CGFloat(fit - 1)
        for (i, c) in columns.enumerated() {
            let x = edge + step * CGFloat(i)
            if i >= fit { for v in [c.name, c.pic, c.temp] as [NSView] { v.isHidden = true } }
            c.name.stand(x - step / 2, y + 20, step, .center); c.pic.frame = NSRect(x: x - 15, y: y + 26, width: 30, height: 24); c.temp.stand(x - 23, y + 66, 48, .center)
        }
        y += 74
        rules[1].frame = NSRect(x: 0, y: y + 5, width: w, height: 1); y += 11
        for r in rows where !r.name.stringValue.isEmpty {
            r.name.stand(0, y + 17.5, 58); r.pic.frame = NSRect(x: 58, y: y + 2, width: 30, height: 22); r.rain.stand(90, y + 17, 40)
            r.low.stand(128, y + 17.5, 36, .right); r.high.stand(w - 36, y + 17.5, 36, .right)
            r.span.frame = NSRect(x: 176, y: y + 6, width: w - 176 - 44, height: 14)
            y += 26
        }
        source.stand(0, y + 16, w)
        return y + 18
    }
    override var tells: String {
        let typed = city.open ? city.problem : ""
        guard sky != nil else { return typed.isEmpty ? line : typed }
        let head = "\(spot?.shown ?? ""): \(temp.stringValue)" + (what.stringValue.isEmpty ? "" : ", \(what.stringValue)") + (more.stringValue.isEmpty ? "" : ". \(more.stringValue)")
        let hours = columns.dropFirst().filter { !$0.name.stringValue.isEmpty }.map { "\($0.name.stringValue): \($0.temp.stringValue)" }.joined(separator: ", ")
        return with(typed, ([head + (line.isEmpty ? "" : ". " + line), hours] + rows.filter { !$0.name.stringValue.isEmpty }.map { "\($0.name.stringValue): \($0.low.stringValue) to \($0.high.stringValue)" + ($0.rain.stringValue.isEmpty ? "" : ", \(($0.rain.toolTip ?? "").lowercased()) \($0.rain.stringValue)") }).joined(separator: "\n"))
    }
}

// MARK: - water

private final class TimeWater: TimeBody {
    /// (before: the glasses ahead of the last one, so that a press by mistake can be taken back with its time.)
    private struct Kept: Codable, Equatable { var day = "", count = 0, goal = 8, last: Date?, before: [Date]? }
    /// A drop that fills up.
    private final class Drop: NSView {
        private let host = HostView(frame: .zero), body = CALayer(), shape = CAShapeLayer(), water = CALayer(), rim = CAShapeLayer()
        private var share = 0.0, made = CGSize.zero
        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true; addSubview(host)
            body.mask = shape; body.backgroundColor = white(0.09).cgColor
            water.backgroundColor = CardLook.solid(0.94).cgColor; water.anchorPoint = CGPoint(x: 0, y: 1); body.addSublayer(water)
            rim.fillColor = nil; rim.strokeColor = white(0.22).cgColor; rim.lineWidth = 1.5
            host.layer?.addSublayer(body); host.layer?.addSublayer(rim)
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        /// A drop as tall as its box: a tip above a round belly.
        private static func path(_ b: CGRect) -> CGPath {
            let r = b.width / 2, c = pt(b.midX, b.maxY - r), p = CGMutablePath(), a = 0.52
            let left = pt(c.x - r * cos(a), c.y - r * sin(a)), right = pt(c.x + r * cos(a), left.y)
            p.move(to: pt(b.midX, b.minY + 1.5))
            p.addCurve(to: right, control1: pt(b.midX + r * 0.16, b.minY + b.height * 0.13), control2: pt(right.x - r * 0.40, right.y - r * 0.62))
            p.addArc(center: c, radius: r, startAngle: -a, endAngle: .pi + a, clockwise: false)
            p.addCurve(to: pt(b.midX, b.minY + 1.5), control1: pt(left.x + r * 0.40, left.y - r * 0.62), control2: pt(b.midX - r * 0.16, b.minY + b.height * 0.13))
            p.closeSubpath()
            return p
        }
        func set(_ v: Double, animated: Bool) {
            let v = min(max(v, 0), 1), from = water.presentation()?.bounds.height ?? water.bounds.height
            share = v; pour()
            if animated, CardLook.moves { water.add(CardLook.springy("bounds.size.height", from, water.bounds.height, 0.7), forKey: "pour") }
        }
        private func pour() { CardLook.still { water.position = CGPoint(x: 0, y: bounds.height); water.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height * CGFloat(share)) } }
        override func layout() {
            super.layout()
            guard bounds.size != made, bounds.width > 0 else { return }
            made = bounds.size; host.frame = bounds
            let p = Drop.path(bounds.insetBy(dx: 1, dy: 1))
            CardLook.still { for l in [body, shape, rim] as [CALayer] { l.frame = bounds }; shape.path = p; rim.path = p }
            pour()
        }
    }
    private let drop = Drop(frame: .zero), big = plainLabel(), what = islandLabel(12.5, .regular, 0.66), last = islandLabel(12.5, .regular, 0.66, lines: 2)
    private let main = IslandButton("One glass", symbol: "plus", look: .accent) {}, less = IslandButton("", symbol: "minus", look: .pill) {}, plus = IslandButton("", symbol: "plus", look: .pill) {}, goal = IslandButton("Goal", look: .plain) {}
    private var kept: Kept, setting = false

    override init(_ args: [String: Any]) {
        kept = GalleryStore.load("time-water", Kept.self) ?? Kept()
        super.init(args)
        if testMode, let n = number("test") { kept = Kept(day: TimeDate(now).key, count: Int(n), goal: kept.goal, last: n < 1 ? nil : now.addingTimeInterval(-60 * (number("ago") ?? 40))) }
        if let g = number("goal"), (1...30).contains(g) { kept.goal = Int(g); GalleryStore.save("time-water", kept) }
        add(drop, big, what, last, less, plus, main, goal)
        less.setAccessibilityLabel("One less"); plus.setAccessibilityLabel("One more")
        main.action = { [weak self] in
            guard let self else { return }
            if self.setting { self.setting = false; self.draw(true); return }
            self.today(); self.kept.before = ((self.kept.before ?? []) + [self.kept.last].compactMap { $0 }).suffix(99)
            self.kept.count += 1; self.kept.last = self.now; self.keep()
        }
        less.action = { [weak self] in
            guard let self else { return }
            self.today()
            if self.setting { self.kept.goal = max(self.kept.goal - 1, 1) } else {
                self.kept.count = max(self.kept.count - 1, 0)
                if self.kept.count == 0 { self.kept.last = nil; self.kept.before = nil } else if let l = self.kept.before?.popLast() { self.kept.last = l }
            }
            self.keep()
        }
        plus.action = { [weak self] in guard let self else { return }; self.kept.goal = min(self.kept.goal + 1, 30); self.keep() }
        goal.action = { [weak self] in guard let self else { return }; self.setting.toggle(); self.draw(true) }
        draw(false)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func arrive() { beat(60) { [weak self] in self?.draw(true) } }
    private func keep() { GalleryStore.save("time-water", kept); draw(true) }
    /// Every day begins with an empty drop.
    private func today() { let d = TimeDate(now).key; if kept.day != d { kept.day = d; kept.count = 0; kept.last = nil; kept.before = nil } }
    private func draw(_ animated: Bool) {
        today()
        let n = kept.count, g = kept.goal, a = animated && isOn, hour = Calendar.current.component(.hour, from: now)
        drop.set(Double(n) / Double(g), animated: a)
        big.attributedStringValue = TimeText.big(setting ? TimeText.number(g) : "\(TimeText.number(n)) of \(TimeText.number(g))", 40, small: 17)
        if !setting, let r = big.stringValue.range(of: " of ") {
            // The goal is not the news: only the glasses are large.
            let s = NSMutableAttributedString(attributedString: big.attributedStringValue), at = NSRange(r.lowerBound..., in: big.stringValue)
            s.addAttributes([.font: islandFont(20, .medium), .foregroundColor: white(0.6), .kern: 0], range: at); big.attributedStringValue = s
        }
        CardLook.words(what, setting ? "glasses a day" : n == 1 && g == 1 ? "glass today" : "glasses today", a)
        let ago = kept.last.map { now.timeIntervalSince($0) }
        CardLook.words(last, setting ? "That is your goal." : n >= g ? "That is all for today. Well done." : ago.map { t in
            t < 90 ? "The last one just now." : "The last one \(TimeText.span(t, [.hours, .minutes])) ago." + (t > 5400 && (7..<22).contains(hour) ? " Time for another?" : "")
        } ?? (hour < 12 ? "A glass is a good beginning." : "Time for the first one?"), a)
        main.title = setting ? "Done" : "One glass"; main.symbol = setting ? nil : "plus"
        goal.isHidden = setting; plus.isHidden = !setting
        less.alphaValue = !setting && n == 0 ? 0.4 : 1
        if bounds.width > 0 { _ = place(bounds.width) }
    }
    override func place(_ w: CGFloat) -> CGFloat {
        let x: CGFloat = 100, d: CGFloat = 74, h: CGFloat = 98
        drop.frame = NSRect(x: 2, y: 0, width: d, height: h); drop.layoutSubtreeIfNeeded()
        big.stand(x - 1, 35, w - x); what.stand(x, 54, w - x); last.flow(x, 62, w - x)
        goal.frame = NSRect(x: w - goal.width + 6, y: -3, width: goal.width, height: 24)
        let y = h + 15, side: CGFloat = 44
        less.frame = NSRect(x: 0, y: y, width: side, height: 32); plus.frame = NSRect(x: side + 8, y: y, width: side, height: 32)
        let from = side + 8 + (setting ? side + 8 : 0)
        main.frame = NSRect(x: from, y: y, width: w - from, height: 32)
        return y + 32
    }
    override var tells: String { "\(TimeText.number(kept.count)) of \(TimeText.number(kept.goal)) glasses of water today. \(last.stringValue)" }
}

// MARK: - habits

private struct TimeHabit: Codable, Equatable {
    var name: String, days: [String] = []               // the days it was done, "2026-12-22"
    func done(_ d: TimeDate) -> Bool { days.contains(d.key) }
    /// Days in a row up to today. Today counts once it is done, and breaks nothing before.
    func streak(_ today: TimeDate) -> Int {
        let all = Set(days)
        var d = all.contains(today.key) ? today : today.plus(-1), n = 0
        while all.contains(d.key) { n += 1; d = d.plus(-1) }
        return n
    }
}

private final class TimeHabits: TimeBody {
    /// The last seven days as dots, today at the right. Neighbours that are done grow together.
    private final class Dots: NSView, WidgetHand {
        static let step: CGFloat = 23, r: CGFloat = 7.5
        var done = [Bool](repeating: false, count: 7) { didSet { if done != oldValue { needsDisplay = true } } }
        var name: (Int) -> String = { _ in "" }
        var onPress: (Int) -> Void = { _ in }
        private var hot: Int? { didSet { if hot != oldValue { needsDisplay = true } } }
        private var down: Int?
        override var isFlipped: Bool { true }
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        private func center(_ i: Int) -> CGPoint { pt(Dots.step * (CGFloat(i) + 0.5), bounds.midY) }
        override func draw(_ dirty: NSRect) {
            let r = Dots.r
            for i in 0..<6 where done[i] && done[i + 1] { petAccent.withAlphaComponent(0.34).setFill(); NSRect(x: center(i).x, y: bounds.midY - r, width: Dots.step, height: r * 2).fill() }
            for i in 0..<7 {
                let c = center(i)
                func disc(_ r: CGFloat, _ ink: NSColor) { ink.setFill(); NSBezierPath(cgPath: ellipse(c, r, r)).fill() }
                if done[i] { disc(r, down == i ? petAccent.blended(withFraction: 0.18, of: .black) ?? petAccent : petAccent) }
                else if i == 6 { let o = NSBezierPath(cgPath: ellipse(c, r - 0.8, r - 0.8)); o.lineWidth = 1.6; if hot == i { white(0.18).setFill(); o.fill() }; white(0.55).setStroke(); o.stroke() }
                else { disc(hot == i ? r : 3, white(hot == i ? 0.20 : 0.22)) }
            }
        }
        private func at(_ e: NSEvent) -> Int? { let p = convert(e.locationInWindow, from: nil); return bounds.contains(p) ? min(max(Int(p.x / Dots.step), 0), 6) : nil }
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
        override func mouseMoved(with e: NSEvent) { hot = at(e) }
        override func mouseExited(with e: NSEvent) { hot = nil }
        override func mouseDown(with e: NSEvent) { down = programBehind(e) == "Claude9" ? nil : at(e); needsDisplay = true }
        override func mouseDragged(with e: NSEvent) {}
        override func mouseUp(with e: NSEvent) { let i = down; down = nil; needsDisplay = true; if let i, at(e) == i { onPress(i) } }
        private final class Day: NSAccessibilityElement { var press: () -> Void = {}; override func accessibilityPerformPress() -> Bool { press(); return true } }
        override func isAccessibilityElement() -> Bool { false }
        override func accessibilityChildren() -> [Any]? {
            (0..<7).map { i in
                let e = Day(); e.setAccessibilityRole(.checkBox); e.setAccessibilityParent(self); e.setAccessibilityLabel(name(i)); e.setAccessibilityValue(done[i] ? 1 : 0)
                e.setAccessibilityFrameInParentSpace(NSRect(x: Dots.step * CGFloat(i), y: 0, width: Dots.step, height: bounds.height))
                e.press = { [weak self] in self?.onPress(i) }
                return e
            }
        }
    }
    private final class Line: TimeLine {
        let habit: String, name = islandLabel(13.5, .medium), dots = Dots(frame: .zero), streak = plainLabel()
        override init(_ h: String, _ remove: @escaping () -> Void) {
            habit = h
            super.init("Remove \(h)", remove)
            for v in [name, dots, streak] as [NSView] { addSubview(v) }
            name.stringValue = h; name.toolTip = h
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override var words: String { "\(habit), \(streak.stringValue.isEmpty ? "no streak yet" : "streak \(streak.stringValue)")" }
        override func arrange() {
            let b = inner, dw = Dots.step * 7, dx = b.maxX - TimeHabits.tail - dw
            name.stand(b.minX, b.midY + 4.5, dx - 10 - b.minX)
            dots.frame = NSRect(x: dx, y: 0, width: dw, height: b.height)
            streak.stand(b.maxX - TimeHabits.tail, b.midY + 5, TimeHabits.tail, .right); streak.isHidden = hot
            cross.frame = NSRect(x: b.maxX - 16, y: b.midY - 11, width: 22, height: 22)
        }
    }
    static let tail: CGFloat = 36
    private static let most = 8, ideas = ["Read", "Move", "Stretch", "Meditate", "Early to bed"]
    private let head = plainLabel(), week = (0..<7).map { _ in islandLabel(11, .semibold, 0.52) }, flame = Glyph(), field = CardField("Add a habit", size: 12.5), plus = Glyph(), notice = islandLabel(12.5, .regular, 0.66, lines: 3)
    private let undo = IslandButton("Undo", look: .plain) {}
    private var habits: [TimeHabit], lines: [Line] = [], pills: [IslandButton] = [], today: TimeDate
    private var lost: (habit: TimeHabit, at: Int, id: Int)?, losses = 0
    override var wish: CGFloat { 360 }

    override init(_ args: [String: Any]) {
        habits = GalleryStore.load("time-habits", [TimeHabit].self) ?? []
        today = TimeDate(Date())
        super.init(args)
        today = TimeDate(now)
        if testMode, habits.isEmpty, args["test"] as? String != "empty" { habits = made() }
        // What Claude was asked to add is added; nothing is ever taken off or ticked for the person.
        // ("Read, walk" are two.)
        let asked = (args["habits"] as? [Any])?.prefix(20).compactMap { $0 as? String } ?? ["habits", "habit", "add", "name"].lazy.compactMap { args[$0] as? String }.first.map { commas(String($0.prefix(400))).components(separatedBy: CharacterSet(charactersIn: ",;\n")) } ?? []
        for h in asked { include(h, quiet: true) }
        plus.set("plus", 10.5, .semibold, CardLook.solid(0.52)); flame.set("flame.fill", 11, .medium, CardLook.solid(0.5))
        week.forEach { add($0) }
        add(head, flame, plus, field, notice, undo)
        undo.action = { [weak self] in self?.bringBack() }
        field.staysOpen = true          // several, one after the other; an empty line ends it
        field.onReturn = { [weak self] s in if s.trimmingCharacters(in: .whitespaces).isEmpty { CardKeys.release(self?.window) } else { self?.include(s) } }
        field.onEdit = { [weak self] _ in self?.tell("") }
        pills = TimeHabits.ideas.map { n in IslandButton(n, look: .pill) { [weak self] in self?.include(n) } }
        pills.forEach { add($0) }
        rebuild()
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func arrive() { beat(60) { [weak self] in guard let self, TimeDate(self.now) != self.today else { return }; self.today = TimeDate(self.now); self.draw() } }

    private func include(_ s: String, quiet: Bool = false) {
        let n = clean(s, 80).trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        if habits.contains(where: { $0.name.lowercased() == n.lowercased() }) { if !quiet { tell("“\(n)” is there already.") }; return }
        guard habits.count < TimeHabits.most else { tell("\(TimeText.number(TimeHabits.most)) habits fit on this card. A few that last are worth more than many."); return }
        habits.append(TimeHabit(name: n.prefix(1).uppercased() + n.dropFirst()))
        GalleryStore.save("time-habits", habits)
        if !quiet { field.stringValue = ""; notice.stringValue = ""; lost = nil; rebuild(); onChange() }
    }
    private func tell(_ s: String) { lost = nil; if notice.stringValue != s { notice.stringValue = s; onChange() } }
    /// Months of dots must not be gone for good by one press on a small cross: for a while they can be had back.
    private func takeOff(_ name: String) {
        guard let i = habits.firstIndex(where: { $0.name == name }) else { return }
        losses += 1
        let id = losses
        lost = (habits.remove(at: i), i, id)
        GalleryStore.save("time-habits", habits)
        notice.stringValue = "“\(name)” was taken off."
        rebuild(); onChange()
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in if let self, self.lost?.id == id { self.tell("") } }
    }
    private func bringBack() {
        guard let l = lost else { return }
        lost = nil; notice.stringValue = ""
        if !habits.contains(where: { $0.name == l.habit.name }) { habits.insert(l.habit, at: min(l.at, habits.count)); GalleryStore.save("time-habits", habits) }
        rebuild(); onChange()
    }
    private func rebuild() {
        lines = habits.map { h in
            if let l = lines.first(where: { $0.habit == h.name }) { return l }
            let l = Line(h.name) { [weak self] in self?.takeOff(h.name) }
            l.dots.onPress = { [weak self] i in self?.press(h.name, i) }
            l.dots.name = { [weak self] i in "\(h.name), \(self.map { TimeText.text($0.today.plus(i - 6).noon, "EEEEdMMMM") } ?? "")" }
            addSubview(l)
            return l
        }
        for v in subviews { if let l = v as? Line, !lines.contains(l) { l.removeFromSuperview() } }
        draw()
    }
    private func press(_ name: String, _ i: Int) {
        guard let k = habits.firstIndex(where: { $0.name == name }) else { return }
        let d = today.plus(i - 6).key
        if let at = habits[k].days.firstIndex(of: d) { habits[k].days.remove(at: at) } else { habits[k].days = Array((habits[k].days + [d]).sorted().suffix(2000)) }
        GalleryStore.save("time-habits", habits)
        draw()
    }
    private func draw() {
        for (l, h) in zip(lines, habits) {
            let n = h.streak(today), d = (0..<7).map { h.done(today.plus($0 - 6)) }
            if d != l.dots.done, isOn { CardLook.soften(l.dots) }
            l.dots.done = d
            l.streak.attributedStringValue = NSAttributedString(string: n > 0 ? TimeText.number(n) : "", attributes: [.font: CardLook.digits(n > 999 ? 11.5 : 14, .semibold), .foregroundColor: white(1)])
            l.arrange()
        }
        let done = habits.filter { $0.done(today) }.count
        let s = NSMutableAttributedString(string: done == habits.count ? "All done" : "\(TimeText.number(done)) of \(TimeText.number(habits.count))", attributes: [.font: islandFont(20, .semibold), .foregroundColor: white(1)])
        s.append(NSAttributedString(string: done == habits.count ? " for today" : " done today", attributes: [.font: islandFont(20, .regular), .foregroundColor: white(0.6)]))
        head.attributedStringValue = s
        var c = Calendar.current; c.locale = .current
        for (i, l) in week.enumerated() { l.stringValue = c.veryShortStandaloneWeekdaySymbols[c.component(.weekday, from: today.plus(i - 6).noon) - 1]; l.textColor = white(i == 6 ? 1 : 0.52) }
    }
    override func place(_ w: CGFloat) -> CGFloat {
        let none = habits.isEmpty
        for v in week + [head, flame] as [NSView] { v.isHidden = none }
        for p in pills { p.isHidden = !none }
        if none, notice.stringValue.isEmpty { notice.stringValue = "What would you like to do every day? Begin with one small thing." }
        notice.isHidden = notice.stringValue.isEmpty; undo.isHidden = lost == nil
        // The sentence, and behind it the way back.
        func says(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
            guard lost != nil else { return notice.flow(x, y, w - x) }
            let most = w - x - undo.width, n = min(notice.need, most)
            notice.stand(x, y + 12, most)
            undo.frame = NSRect(x: x + n + 2, y: y - 5, width: undo.width, height: 26)
            return 16
        }
        var y: CGFloat = 0
        if none {
            y = says(0, 0) + 12
            var x: CGFloat = 0
            for p in pills { if x + p.width > w { x = 0; y += 38 }; p.frame = NSRect(x: x, y: y, width: p.width, height: 30); x += p.width + 8 }
            y += 42
        } else {
            head.stand(0, 17, w)
            let dx = w - TimeHabits.tail - Dots.step * 7
            for (i, l) in week.enumerated() { l.stand(dx + Dots.step * CGFloat(i), 45, Dots.step, .center) }
            flame.frame = NSRect(x: w - 14, y: 33, width: 16, height: 15)
            y = 50
            for l in lines { l.frame = NSRect(x: -8, y: y, width: w + 16, height: 34); l.arrange(); y += 34 }
            y += 7
        }
        plus.frame = NSRect(x: -4, y: y + 1, width: 20, height: 20); field.frame = NSRect(x: 20, y: y + 2, width: w - 20, height: 18)
        y += 22
        if !none, !notice.isHidden { y += says(22, y + 6) + 6 }
        return y
    }
    override var tells: String { habits.isEmpty ? notice.stringValue : with(notice.stringValue, head.stringValue + "." + habits.map { "\n\($0.name): \($0.done(today) ? "done today" : "not yet today"), streak \(TimeText.span(Double($0.streak(today)) * 86_400, [.days], wide: true))" }.joined()) }

    /// Tests only.
    private func made() -> [TimeHabit] {
        func h(_ n: String, _ gaps: [Int], _ all: Int) -> TimeHabit { TimeHabit(name: n, days: (0..<all).filter { !gaps.contains($0) }.map { today.plus(-$0).key }.sorted()) }
        return [h("Read twenty pages", [], 12), h("Walk outside", [0, 3], 9), h("No phone in bed", [2, 5], 7), h("Practise the piano", [0, 1, 2, 4, 6], 7)]
    }
}
