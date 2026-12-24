import AppKit
import AudioToolbox
import CoreAudio
import DiskArbitration
import IOKit.ps
import QuartzCore

// The widgets about the Mac itself: what it has left, what it is doing, and the few things one wants to change quickly.
//
// What can be read comes from Mac.swift. What the person presses is done here directly and not through Mac.run: that
// writes Claude's log, which should hold only what Claude did.

enum GalleryMac {
    static let items: [GalleryItem] = [
        GalleryItem(name: "battery", title: "Battery", symbol: "battery.75percent", about: "Charge, time left, health, and your other batteries.",
                    words: ["battery level", "battery life", "battery health", "how much battery", "akku", "akkustand", "batterie", "batería", "bateria", "batteria"], make: { GMacBattery($0) }),
        GalleryItem(name: "processor", title: "Processor", symbol: "cpu", about: "How busy the Mac is, and which apps cause it.",
                    words: ["cpu", "cpu usage", "cpu load", "why is my mac slow", "why is my mac so slow", "why is the fan on", "prozessor", "prozessorlast", "processeur", "procesador"],
                    takes: ["apps": "how many apps to list, 0 to 8 (4)"], make: { GMacProcessor($0) }),
        GalleryItem(name: "memory", title: "Memory", symbol: "memorychip", about: "How much is in use, and the largest apps.",
                    words: ["ram", "how much ram", "ram usage", "memory usage", "memory pressure", "arbeitsspeicher", "mémoire vive", "memoria ram"],
                    takes: ["apps": "how many apps to list, 0 to 8 (4)"], make: { GMacMemory($0) }),
        GalleryItem(name: "storage", title: "Storage", symbol: "internaldrive", about: "How much room is left, also on other disks.",
                    words: ["disk space", "free space", "storage space", "disk full", "how full is my disk", "how much disk space", "festplattenspeicher", "speicherplatz", "espace disque", "espacio en disco"], make: { GMacStorage($0) }),
        GalleryItem(name: "network", title: "Network", symbol: "arrow.up.arrow.down", about: "How fast the Mac is loading and sending right now.",
                    words: ["network speed", "network traffic", "internet speed", "download speed", "upload speed", "bandwidth usage", "netzwerk", "internetgeschwindigkeit", "débit internet", "velocidad de internet"],
                    takes: ["unit": "“bits” for Mbit/s, the way internet providers count; otherwise MB/s"], make: { GMacNetwork($0) }),
        GalleryItem(name: "wifi", title: "Wi-Fi", symbol: "wifi", about: "Signal, speed, and this Mac’s address in the network.",
                    words: ["wi fi", "wlan", "wifi signal", "signal strength", "my ip", "local ip", "ip address", "meine ip", "mon adresse ip", "mi ip"], make: { GMacWifi($0) }),
        GalleryItem(name: "bluetooth", title: "Bluetooth", symbol: "dot.radiowaves.left.and.right", about: "What is connected, and how full its batteries are.",
                    words: ["bluetooth devices", "bluetooth battery", "airpods battery", "headphones battery", "headphone battery", "mouse battery", "keyboard battery", "bluetooth geräte"], make: { GMacBluetooth($0) }),
        GalleryItem(name: "now-playing", title: "Now playing", symbol: "music.note", about: "The song in Spotify or Music, to pause or skip.",
                    words: ["what is playing", "what s playing", "whats playing", "what song is this", "what song is playing", "current song", "music controls", "welches lied ist das", "quelle est cette chanson", "qué canción es esta"], make: { GMacNowPlaying($0) }),
        GalleryItem(name: "volume", title: "Volume", symbol: "speaker.wave.2.fill", about: "How loud it is, with a slider and mute.",
                    words: ["volume slider", "volume control", "volume level", "sound volume", "lautstärke", "lautstaerke", "volumen del sonido"], make: { GMacVolume($0) }),
        GalleryItem(name: "brightness", title: "Brightness", symbol: "sun.max.fill", about: "How bright the screen is, with a slider.",
                    words: ["screen brightness", "display brightness", "brightness slider", "helligkeit", "bildschirmhelligkeit", "luminosité", "brillo de la pantalla", "brillo de pantalla"], make: { GMacBrightness($0) }),
        GalleryItem(name: "sound-output", title: "Sound output", symbol: "hifispeaker.fill", about: "Where the sound goes. One press switches.",
                    words: ["audio output", "output device", "audio device", "switch speakers", "change speakers", "change audio output", "tonausgabe", "audioausgabe", "sortie audio", "salida de audio"], make: { GMacOutput($0) }),
        GalleryItem(name: "running-apps", title: "Running apps", symbol: "square.stack.3d.up.fill", about: "Open apps, busiest first. Press one to go to it.",
                    words: ["which apps are open", "what apps are open", "which apps are running", "what apps are running", "active apps", "offene apps", "laufende apps", "geöffnete apps", "apps ouvertes", "apps abiertas"],
                    takes: ["apps": "how many to list before “more”, 1 to 20 (8)"], make: { GMacRunning($0) }),
        GalleryItem(name: "launcher", title: "Launcher", symbol: "square.grid.2x2.fill", about: "The apps you use most, one press away.",
                    words: ["app launcher", "launchpad", "favorite apps", "favourite apps", "most used apps", "app grid", "lieblingsapps", "apps favorites", "apps favoritas"],
                    takes: ["apps": "a list of app names to show on this card only, up to 12; without it the person’s own choice"], make: { GMacLauncher($0) }),
        GalleryItem(name: "badges", title: "Badges", symbol: "app.badge.fill", about: "The unread numbers from the Dock, in one place.",
                    words: ["app badges", "unread badges", "unread count", "unread counts", "how many unread", "notification badges", "ungelesene nachrichten", "messages non lus", "mensajes sin leer"], make: { GMacBadges($0) }),
        GalleryItem(name: "switches", title: "Switches", symbol: "switch.2", about: "Dark mode, stay awake, mute and desktop icons.",
                    words: ["quick switches", "quick settings", "quick toggles", "system switches", "system toggles", "dark mode switch", "keep awake switch", "schnelleinstellungen", "schnellschalter"],
                    takes: ["minutes": "how long “Stay awake” lasts, 1 to 1440 (180)"], make: { GMacSwitches($0) }),
        GalleryItem(name: "my-mac", title: "How is my Mac?", symbol: "stethoscope", about: "Whether anything needs attention, and why.",
                    words: ["how is my mac", "how s my mac", "is my mac ok", "is my mac okay", "is my mac healthy", "check my mac", "mac health", "mac status", "how is my mac doing", "wie geht s meinem mac"], make: { GMacHealth($0) }),
    ]
}

// MARK: - words, numbers, symbols

private enum GMac {
    /// Dark signs on the orange: white ones are too faint there.
    static let dark = NSColor(srgbRed: 0.13, green: 0.05, blue: 0.03, alpha: 1)

    /// The person's own way of writing numbers. Words of units stay English, like the sentences around them: "34 days
    /// ago" and not "34 Tage ago".
    static var here: Locale {
        let l = Locale.autoupdatingCurrent
        if l.language.languageCode == .english { return l }
        var c = Locale.Components(locale: l)
        c.languageComponents.languageCode = .english; c.languageComponents.script = nil
        return Locale(components: c)
    }
    /// 0 to 1 as "82%".
    static func percent(_ v: Double) -> String { (Double(whole(v)) / 100).formatted(.percent.precision(.fractionLength(0)).locale(here)) }
    static func count(_ n: Int) -> String { n.formatted(.number.locale(here)) }

    private static let bytes: [UnitInformationStorage] = [.kilobytes, .megabytes, .gigabytes, .terabytes], bits = ["kbit", "Mbit", "Gbit", "Tbit"]
    /// "24.4 GB": three figures are all an eye wants. `step`: memory is counted in steps of 1024. `steady`: keeps its
    /// decimals, for a number that changes every second. Bits are written out, because "Mb" beside "MB" only confuses.
    static func size(_ n: Double, step: Double = 1000, bits asBits: Bool = false, steady: Bool = false) -> String {
        var v = max(n.isFinite ? n : 0, 0) / step, i = 0
        while v >= 999.5, i < 3 { v /= step; i += 1 }
        let digits = i == 0 || v >= 99.95 ? 0 : i == 3 && v < 9.995 ? 2 : 1, style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength((steady ? digits : 0)...digits)).locale(here)
        if asBits { return v.formatted(style) + " " + bits[i] }
        // On the Mac it is "KB" everywhere.
        return Measurement(value: v, unit: bytes[i]).formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: style).locale(here)).replacingOccurrences(of: "kB", with: "KB")
    }
    static func memory(_ n: UInt64) -> String { size(Double(n), step: 1024) }
    static func rate(_ perSecond: Double, bits: Bool = false) -> String { size(perSecond * (bits ? 8 : 1), bits: bits, steady: true) + "/s" }
    /// "3 hr, 20 min"
    static func span(minutes: Int) -> String { Duration.seconds(max(minutes, 0) * 60).formatted(.units(allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 2).locale(here)) }
    static func days(_ n: Int) -> String { Duration.seconds(n * 86_400).formatted(.units(allowed: [.days], width: .wide).locale(here)) }
    /// Words that belong together: a line breaks before them and not between them.
    static func tied(_ s: String) -> String { s.replacingOccurrences(of: " ", with: "\u{A0}") }
    static func clock(_ d: Date) -> String { d.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: here)) }
    /// macOS takes some milliseconds to make each kind of number for the first time. That is done here once, in the
    /// background, so that no card stumbles when it fills.
    static let ready: Void = { _ = [percent(0.5), count(1000), size(1e9), size(1e9, steady: true), memory(1 << 30), rate(1e6), rate(1e6, bits: true), span(minutes: 90), days(2), clock(Date())] }()

    /// Whole percents, the way they are shown.
    static func whole(_ v: Double) -> Int { v.isFinite ? Int((min(max(v, 0), 1) * 100).rounded()) : 0 }

    /// A number set large, with its unit small beside it: "82%", "24.4 GB".
    static func big(_ s: String, _ size: CGFloat, _ side: NSTextAlignment = .left) -> NSAttributedString {
        let para = NSMutableParagraphStyle(); para.alignment = side; para.lineBreakMode = .byTruncatingTail
        let out = NSMutableAttributedString(string: s, attributes: [.font: CardLook.digits(size, .semibold), .foregroundColor: CardLook.white(1), .kern: -0.4, .paragraphStyle: para])
        guard let a = s.firstIndex(where: \.isNumber), let b = s.lastIndex(where: \.isNumber) else { return out }
        for r in [s.startIndex..<a, s.index(after: b)..<s.endIndex] where !r.isEmpty {
            out.addAttributes([.font: CardLook.digits((size * 0.56).rounded(), .semibold), .foregroundColor: CardLook.white(0.6), .kern: 0], range: NSRange(r, in: s))
        }
        return out
    }
    static func number(_ size: CGFloat, _ side: NSTextAlignment = .left) -> CountLabel { let l = CountLabel.make(); l.style = { big($0, size, side) }; return l }

    /// The first of these symbols that this macOS has.
    static func symbol(_ names: String...) -> String { names.first { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil } ?? "circle" }

    private static let icons = NSCache<NSString, NSImage>()
    /// An app's icon, kept, because lists ask for it again and again. Any thread.
    static func icon(_ u: URL?) -> NSImage? {
        guard let p = u?.path else { return nil }
        if let i = icons.object(forKey: p as NSString) { return i }
        let i = NSWorkspace.shared.icon(forFile: p)
        icons.setObject(i, forKey: p as NSString)
        return i
    }

    /// So warm that macOS slows the Mac down.
    static var hot: Bool { ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue }
}

private extension CountLabel {
    /// Counts to its value while somebody can see that. While the screen sleeps nothing moves, and the number would wait
    /// at zero: then it is simply set.
    func count(to s: String, _ animated: Bool = true) { set(s, animated: animated && CGDisplayIsAsleep(CGMainDisplayID()) == 0, fromZero: true) }
}

private extension NSTextField {
    /// Puts a label so that its letters begin at `x` (it keeps 2 points free at both sides). Returns where it ends below.
    @discardableResult func put(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat) -> CGFloat {
        let h = fitHeight(self, w + 4)
        frame = NSRect(x: x - 2, y: y, width: w + 4, height: h)
        return y + h
    }
}

// MARK: - what these widgets share

/// A widget with one small line for what did not work, and a way to do what the person pressed.
private class GMacBody: GalleryBody {
    private let note = islandLabel(11.5, .regular, 0.66, lines: 5)
    override init(_ args: [String: Any]) {
        super.init(args)
        add(note)
        DispatchQueue.global(qos: .userInitiated).async { GMac.ready }
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// In tests only: the made-up state to show. "real" looks at the Mac all the same.
    var sample: String? { guard testMode else { return nil }; let s = args["sample"] as? String ?? ""; return s == "real" ? nil : s }
    /// Nothing was shown yet. Until then the card keeps room for what is coming, so that it does not jump; and the first
    /// time numbers count up and bars fill, while after that they just change.
    private(set) var fresh = true
    func settled() { fresh = false; onChange() }
    func number(_ k: String, _ standard: Int, _ r: ClosedRange<Int>) -> Int {
        let v = (args[k] as? NSNumber)?.doubleValue ?? (args[k] as? String).flatMap(Double.init) ?? Double(standard)
        return v.isFinite ? min(max(Int(max(min(v, 1e6), -1e6)), r.lowerBound), r.upperBound) : standard
    }

    private var told: UInt64 = 0
    func tell(_ s: String?) { told = nowNs(); guard note.stringValue != s ?? "" else { return }; CardLook.words(note, s ?? ""); onChange() }
    /// What did not work is said for a while; then the next look takes the line away again.
    override func tick() { if !note.stringValue.isEmpty, msSince(told) > 12_000 { tell(nil) } }
    /// Places the line under everything else.
    func foot(_ y: CGFloat, _ w: CGFloat) -> CGFloat { note.isHidden = note.stringValue.isEmpty; return note.isHidden ? y : note.put(0, y + 10, w) }

    /// Claude9 is stopped: then nothing is changed, and the card says so. Asked first of all, before anything lights up.
    func halted() -> Bool {
        if Safety.shared.stopped { tell("Claude9 is stopped. Resume it in the notch first.") }
        return Safety.shared.stopped
    }
    func settings(_ pane: String) { if !halted(), sample == nil, let u = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(u) } }
    /// What was pressed and is not done yet, in one line for each thing that can be changed.
    private var waiting: [String: Int] = [:], lines: [String: DispatchQueue] = [:]
    /// Until it is done, an older reading must not draw over it.
    func pending(_ line: String = "") -> Bool { (waiting[line] ?? 0) > 0 }
    /// The person pressed something. It is done away from the main thread, and in its line one after the other: whoever
    /// presses twice quickly means the second. Then the card looks again.
    func press(_ line: String = "", _ job: @escaping () throws -> Void) {
        if halted() { return }
        tell(nil)
        if sample != nil { return }         // made-up content: nothing on the Mac is touched
        let q = lines[line] ?? DispatchQueue(label: "claude9.gallery.mac.press", qos: .userInitiated)
        lines[line] = q; waiting[line, default: 0] += 1
        q.async { [weak self] in
            let r = Result { try job() }
            DispatchQueue.main.async {
                guard let self else { return }
                self.waiting[line, default: 1] -= 1
                if case .failure(let e) = r { self.tell((e as? C9Error)?.msg ?? e.localizedDescription) }
                guard !self.pending(line) else { return }
                self.anew()
                // Some changes take a moment to arrive in macOS.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.look() }
            }
        }
    }
    /// Looks again, and drops a look that is still under way: it began before the change and would show the old state.
    /// (Only the base's part of `live`: what a widget listens to besides goes on.)
    func anew() { if isOn { super.live(false); super.live(true) } }
    private var due = false
    /// macOS told that something has changed, maybe while the card was still reading the old state. A volume key that is
    /// held down tells it many times over; a few looks are enough for that.
    func heard(after s: Double = 0.1) {
        guard isOn, !due else { return }
        due = true
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { [weak self] in self?.due = false; self?.anew() }
    }
    /// The pointer is on the card: a row must not move away under it, or the press would reach another one.
    var pointed: Bool { window.map { $0.isVisible && $0.frame.contains(NSEvent.mouseLocation) } ?? false }
}

// MARK: - parts

/// The last minute as a line. The newest value stands at the right edge and moves everything before it to the left.
private final class GMacTrace: NSView {
    private struct Line { let line = CAShapeLayer(), under = CAShapeLayer(), dot = CAShapeLayer(); var ink: NSColor }
    private let belt = CALayer(), ground = CALayer(), marks = [CALayer(), CALayer()]
    private var lines: [Line] = []
    private var past: [(at: Double, v: [Double])] = [], top = 1.0, drawn = CGSize.zero
    static let span = 60.0
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }

    /// The first ink is for the line that matters: it lies on top and the space under it is tinted.
    init(_ inks: [NSColor]) {
        super.init(frame: .zero)
        layer = CALayer(); wantsLayer = true; layer?.masksToBounds = true
        ground.backgroundColor = CardLook.white(0.12).cgColor
        for m in marks { m.backgroundColor = CardLook.white(0.055).cgColor; layer?.addSublayer(m) }
        layer?.addSublayer(ground); layer?.addSublayer(belt)
        lines = inks.map { Line(ink: $0) }
        for (i, l) in lines.enumerated().reversed() {
            l.under.fillColor = l.ink.withAlphaComponent(i == 0 ? 0.18 : 0).cgColor
            l.line.fillColor = nil; l.line.strokeColor = l.ink.cgColor; l.line.lineWidth = i == 0 ? 2 : 1.5; l.line.lineJoin = .round; l.line.lineCap = .round
            l.dot.fillColor = l.ink.cgColor
            belt.addSublayer(l.under); belt.addSublayer(l.line); layer?.addSublayer(l.dot)
        }
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// `at`: seconds of any clock. `top`: the value at the upper edge.
    func add(_ v: [Double], at: Double = Double(nowNs()) / 1e9, top new: Double = 1, _ animated: Bool = true) {
        let was = past.last, old = top
        // After a pause the line would claim to know what went on meanwhile.
        if let was, at - was.at > 12 { past = [] }
        past.append((at, v.map { $0.isFinite ? max($0, 0) : 0 }))
        past.removeAll { at - $0.at > GMacTrace.span + 4 }
        top = max(new, 1e-9)
        draw(from: animated && past.count > 1 ? was.map { (at - $0.at, top / old) } : nil)
    }
    /// The largest value of the last minute.
    var peak: Double { past.flatMap(\.v).max() ?? 0 }

    override func layout() { super.layout(); if bounds.size != drawn { draw(from: nil) } }

    private func draw(from: (secs: Double, scale: Double)?) {
        drawn = bounds.size
        guard let last = past.last, bounds.width > 20 else { return }
        // Below the ground there is room for the lower half of the dots.
        let r: CGFloat = 3, w = bounds.width - r - 1, h = bounds.height - r, room = h - r - 1
        func y(_ v: Double) -> CGFloat { h - 1 - room * CGFloat(min(v / top, 1)) }
        let slide = from.map { CGFloat($0.secs / GMacTrace.span) * w }
        CardLook.still {
            ground.frame = CGRect(x: 0, y: h, width: bounds.width, height: 1)
            for (m, v) in zip(marks, [top, top / 2]) { m.frame = CGRect(x: 0, y: y(v).rounded(), width: bounds.width, height: 1) }
            belt.anchorPoint = .zero; belt.bounds = CGRect(origin: .zero, size: bounds.size); belt.position = .zero
        }
        for (i, l) in lines.enumerated() {
            let p = past.map { pt(w - CGFloat((last.at - $0.at) / GMacTrace.span) * w, y($0.v[safe: i] ?? 0)) }, end = p[p.count - 1]
            let c = GMacTrace.curve(p, y(top), y(0)), f = c.mutableCopy() ?? CGMutablePath()
            f.addLine(to: pt(end.x, h)); f.addLine(to: pt(p[0].x, h)); f.closeSubpath()
            let was = l.dot.presentation()?.position ?? l.dot.position
            CardLook.still {
                l.line.path = c; l.under.path = f
                l.dot.path = ellipse(.zero, i == 0 ? r : 2.5, i == 0 ? r : 2.5); l.dot.position = end
            }
            if slide != nil, CardLook.moves { l.dot.add(CardLook.springy("position.y", was.y, end.y, 0.5), forKey: "rise") }
        }
        if let slide, CardLook.moves { belt.add(CardLook.springy("position.x", slide, 0, 0.5), forKey: "slide") }
        if let from, abs(from.scale - 1) > 0.01, CardLook.moves {
            // Another scale: the line shrinks or grows onto it from the ground.
            let s = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(0, h, 0), 1, from.scale, 1), 0, -h, 0)
            belt.add(CardLook.springy("sublayerTransform", NSValue(caTransform3D: s), NSValue(caTransform3D: CATransform3DIdentity), 0.5), forKey: "scale")
        }
    }

    /// A smooth line through the points. Between them it never leaves the space from `up` to `low`: a calm minute must
    /// not seem to dip below nothing.
    private static func curve(_ p: [CGPoint], _ up: CGFloat, _ low: CGFloat) -> CGMutablePath {
        let out = CGMutablePath()
        out.move(to: p[0])
        guard p.count > 2 else { p.dropFirst().forEach { out.addLine(to: $0) }; return out }
        func inside(_ x: CGFloat, _ y: CGFloat) -> CGPoint { pt(x, min(max(y, up), low)) }
        for i in 0..<(p.count - 1) {
            let a = p[max(i - 1, 0)], b = p[i], c = p[i + 1], d = p[min(i + 2, p.count - 1)]
            out.addCurve(to: c, control1: inside(b.x + (c.x - a.x) / 6, b.y + (c.y - a.y) / 6), control2: inside(c.x - (d.x - b.x) / 6, c.y - (d.y - b.y) / 6))
        }
        return out
    }
}

/// Rows with a small ring for how full something is, and its symbol inside.
private final class GMacMeters: NSView {
    struct Row { var symbol: String, title: String, detail: String?, value: String, part: Double?, ink: NSColor }
    private final class RowView: NSView {
        let ring = CardRing(3), disc = NSView(), glyph = Glyph(), title = islandLabel(12.5, .medium), detail = islandLabel(11, .regular, 0.52), value = islandLabel(12.5, .medium, 0.8)
        override var isFlipped: Bool { true }
        override init(frame: NSRect) {
            super.init(frame: frame)
            value.font = CardLook.digits(12.5, .medium); value.alignment = .right
            disc.wantsLayer = true; disc.layer?.backgroundColor = CardLook.white(0.12).cgColor; disc.layer?.cornerRadius = 16
            for v in [ring, disc, glyph, title, detail, value] as [NSView] { addSubview(v) }
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
        override func accessibilityLabel() -> String? { [title.stringValue, value.stringValue, detail.stringValue].filter { !$0.isEmpty }.joined(separator: ", ") }
    }
    private var views: [RowView] = []
    private(set) var rows: [Row] = []
    override var isFlipped: Bool { true }

    func set(_ new: [Row], _ animated: Bool = true) {
        while views.count > new.count { views.removeLast().removeFromSuperview() }
        for (i, r) in new.enumerated() {
            let old = i < views.count ? rows[i] : nil
            if old == nil { let v = RowView(frame: .zero); views.append(v); addSubview(v) }
            let v = views[i]
            if old?.symbol != r.symbol { v.glyph.set(r.symbol, 12, .semibold, CardLook.solid(0.8)) }
            // Without a reading there is no ring: an empty one would say "nothing left".
            v.ring.isHidden = r.part == nil; v.disc.isHidden = r.part != nil
            v.ring.ink = r.ink; v.ring.set(r.part ?? 0, animated)
            CardLook.words(v.title, r.title, old != nil); CardLook.words(v.detail, r.detail ?? "", old != nil); CardLook.words(v.value, r.value, old != nil)
            v.value.textColor = r.ink == CardLook.red ? r.ink : CardLook.white(0.9)
        }
        rows = new
    }
    func fit(_ w: CGFloat) -> CGFloat {
        for (i, v) in views.enumerated() {
            v.frame = NSRect(x: 0, y: CGFloat(i) * 42, width: w, height: 34)
            v.ring.frame = NSRect(x: 0, y: 1, width: 32, height: 32); v.glyph.frame = v.ring.frame; v.disc.frame = v.ring.frame
            let vw = v.value.stringValue.isEmpty ? 0 : CardLook.width(v.value.stringValue, v.value.font!), tw = w - 44 - (vw > 0 ? vw + 6 : 0), one = v.detail.stringValue.isEmpty
            v.detail.isHidden = one
            v.title.put(44, one ? 9 : 1.5, tw); v.detail.put(44, 18, tw)
            v.value.frame = NSRect(x: w - vw + 3, y: 9, width: vw, height: 17)
        }
        frame.size = CGSize(width: w, height: views.isEmpty ? 0 : CGFloat(views.count) * 42 - 8)
        return frame.height
    }
}

/// A symbol set large. `part` lights only so much of it: the waves of the Wi-Fi sign.
private final class GMacSign: NSView {
    private var image: NSImage?, ink = NSColor.white, now = ""
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    func set(_ name: String, _ size: CGFloat, _ ink: NSColor, part: Double? = nil) {
        let part = part.map { ($0 * 20).rounded(.up) / 20 }, key = "\(name) \(size) \(part ?? -1) \(ink)"
        guard key != now else { return }
        now = key; self.ink = ink
        image = (part.flatMap { NSImage(systemSymbolName: name, variableValue: $0, accessibilityDescription: nil) } ?? NSImage(systemSymbolName: name, accessibilityDescription: nil))?
            .withSymbolConfiguration(.init(pointSize: size, weight: .semibold))
        needsDisplay = true
    }
    override func draw(_ r: NSRect) { if let image { CardLook.symbol(image, ink, in: bounds) } }
}

/// A round button that lights up while what it stands for is on. Claude's own pointer does not press it.
private final class GMacDisc: NSView, WidgetHand {
    var symbol: String { didSet { if symbol != oldValue { paint() } } }
    var on = false { didSet { if on != oldValue { paint() } } }
    var name: String { didSet { toolTip = name } }
    var action: () -> Void = {}
    private let size: CGFloat, plain: Bool, isSwitch: Bool, side: CGFloat?, face = CALayer(), glyph = Glyph()
    private let title = islandLabel(11, .semibold, 1), note = islandLabel(10.5, .regular, 0.52)
    private var hot = false, down = false
    /// The small words under its name: "On", "until 14:30".
    var state: String { get { note.stringValue } set { note.stringValue = newValue } }
    /// `plain`: only the symbol, its disc shows while the pointer is on it. `isSwitch`: on or off, for VoiceOver. `side`: how
    /// large the disc is when it has its name and state under it. A press on those words counts as well.
    init(_ symbol: String, _ name: String, _ size: CGFloat, plain: Bool = false, isSwitch: Bool = false, side: CGFloat? = nil) {
        self.symbol = symbol; self.name = name; self.size = size; self.plain = plain; self.isSwitch = isSwitch; self.side = side
        super.init(frame: .zero)
        layer = CALayer(); wantsLayer = true
        layer?.addSublayer(face); addSubview(glyph)
        if side != nil { title.stringValue = name; for l in [title, note] { l.alignment = .center; addSubview(l) } }
        toolTip = name
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        paint()
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { super.hitTest(p) == nil ? nil : self }
    override func layout() {
        super.layout()
        let d = side.map { NSRect(x: (bounds.width - $0) / 2, y: 0, width: $0, height: $0) } ?? bounds
        CardLook.still { face.bounds = CGRect(origin: .zero, size: d.size); face.position = pt(d.midX, d.midY); face.cornerRadius = d.height / 2 }
        glyph.frame = d
        // "until 11:45 PM" may be a little wider than its column.
        title.frame = NSRect(x: 0, y: d.maxY + 7, width: bounds.width, height: 15); note.frame = NSRect(x: -8, y: d.maxY + 21, width: bounds.width + 16, height: 14)
    }
    private func paint() {
        let ink = on ? (hot ? petAccent.blended(withFraction: 0.12, of: .white) ?? petAccent : petAccent) : CardLook.white(down ? 0.26 : hot ? 0.2 : plain ? 0 : 0.12)
        CATransaction.begin(); CATransaction.setAnimationDuration(CardLook.moves ? 0.18 : 0); face.backgroundColor = ink.cgColor; CATransaction.commit()
        glyph.set(symbol, size, .semibold, on ? GMac.dark : .white)
    }
    /// It gives a little under the finger.
    private func give(_ in: Bool) {
        let to = CATransform3DMakeScale(`in` ? 0.93 : 1, `in` ? 0.93 : 1, 1), from = face.presentation()?.transform ?? face.transform
        CardLook.still { face.transform = to }
        if CardLook.moves { face.add(CardLook.springy("transform", NSValue(caTransform3D: from), NSValue(caTransform3D: to), 0.25), forKey: "give") }
    }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseEntered(with e: NSEvent) { hot = true; paint() }
    override func mouseExited(with e: NSEvent) { hot = false; paint() }
    override func viewDidHide() { hot = false; down = false; paint() }
    override func mouseDown(with e: NSEvent) { down = programBehind(e) != "Claude9"; if down { give(true); paint() } }
    override func mouseDragged(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) {
        let go = down && bounds.contains(convert(e.locationInWindow, from: nil))
        if down { down = false; give(false); paint() }
        if go { action() }
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityChildren() -> [Any]? { [] }
    override func accessibilityRole() -> NSAccessibility.Role? { isSwitch ? .checkBox : .button }
    override func accessibilityLabel() -> String? { name + (["", "On", "Off"].contains(state) ? "" : ", " + state) }
    override func accessibilityValue() -> Any? { isSwitch ? NSNumber(value: on ? 1 : 0) : nil }
    override func accessibilityPerformPress() -> Bool { guard !isHiddenOrHasHiddenAncestor else { return false }; action(); return true }
}

// MARK: - battery

/// Something with a battery of its own that is connected to the Mac.
private struct GMacGadget: Equatable {
    var name: String, kind: String, detail: String?, percent: Int?
    /// Which symbol stands for macOS's word for a kind (parts of it), and for words in a name.
    private static let kinds: [(symbol: String, kind: [String], words: [String])] = [
        ("headphones", ["headphone", "headset", "hands"], ["headphone", "headset", "earphone", "earbud", "buds", "beats", "ear", "kopfhörer", "casque", "écouteurs", "auriculares", "cuffie"]),
        ("keyboard.fill", ["keyboard"], ["keyboard", "keys", "tastatur", "clavier", "teclado", "tastiera"]),
        ("computermouse.fill", ["mouse"], ["mouse", "maus", "souris", "ratón"]),
        ("rectangle.and.hand.point.up.left.fill", ["trackpad"], ["trackpad", "touchpad"]),
        ("gamecontroller.fill", ["game", "joystick"], ["controller", "gamepad", "joystick", "dualsense", "dualshock", "xbox"]),
        ("hifispeaker.fill", ["speaker", "audio"], ["speaker", "homepod", "soundbar", "soundlink", "soundbox", "box", "lautsprecher", "enceinte", "altavoz"]),
        ("applewatch", ["watch"], ["watch"]),
        ("mic.fill", ["microphone"], ["microphone", "mikrofon"]),
        ("iphone", ["phone"], ["iphone", "phone"]),
        ("ipad", ["tablet"], ["ipad", "tablet"]),
        ("pencil", ["stylus"], ["pencil", "stylus"]),
    ]
    /// macOS's word for the kind counts first. Without one the name has to tell, by whole words or their beginning or end:
    /// "Clear" has an ear in it and "Xbox" a box, but neither is one.
    var symbol: String {
        let n = name.lowercased(), k = kind.lowercased(), words = n.split { !$0.isLetter }.map(String.init)
        if n.contains("airpods max") { return GMac.symbol("airpods.max", "airpodsmax", "headphones") }
        if n.contains("airpods pro") { return GMac.symbol("airpods.pro", "airpodspro", "headphones") }
        if n.contains("airpods") { return GMac.symbol("airpods", "headphones") }
        let all = GMacGadget.kinds
        func named(_ t: String) -> Bool { words.contains { $0 == t || t.count > 3 && ($0.hasPrefix(t) || $0.hasSuffix(t)) } }
        let s = (all.first { $0.kind.contains(where: k.contains) } ?? all.first { $0.words.contains(where: named) })?.symbol
        return s == "computermouse.fill" && n.contains("magic") ? "magicmouse.fill" : s ?? "dot.radiowaves.left.and.right"
    }
    /// Apple's keyboards and mice come twice: from the Mac's own list under their maker's name, and from Bluetooth under the
    /// one the person gave them. Then only the second is kept. Both are read moments apart, so they may differ a little.
    static func once(_ own: [GMacGadget], _ blue: [GMacGadget]) -> [GMacGadget] {
        let known = blue.filter { $0.percent != nil }
        return known + own.filter { o in !known.contains { b in o.name == b.name || o.symbol == b.symbol && abs((b.percent ?? 0) - (o.percent ?? -9)) <= 2 } }
    }
    var row: GMacMeters.Row {
        let low = (percent ?? 100) <= 15
        return .init(symbol: symbol, title: name, detail: detail ?? (kind.isEmpty ? nil : kind), value: percent.map { GMac.percent(Double($0) / 100) } ?? "", part: percent.map { Double($0) / 100 }, ink: low ? CardLook.red : CardLook.solid(0.8))
    }
    var said: String { name + (percent.map { ": " + GMac.percent(Double($0) / 100) } ?? "") + (detail.map { " (\($0))" } ?? "") }
}

/// What is connected through Bluetooth, from macOS's own report. That takes some tenths of a second and starts a small
/// program, so all widgets share one answer for a while.
private enum GMacBlue {
    private static let lock = NSLock()
    private static var last: (on: Bool, list: [GMacGadget])?, at: UInt64 = 0

    /// Away from the main thread.
    static func look(_ maxAge: Double = 45) throws -> (on: Bool, list: [GMacGadget]) {
        lock.lock(); defer { lock.unlock() }
        if let last, Double(nowNs() - at) / 1e9 < maxAge { return last }
        // Nothing is started while Claude9 is stopped or the screen is locked. What was known until then goes on standing there.
        if let last, Safety.shared.stopped || ScreenLock.blocked { return last }
        let r = try MacChild.run("/usr/sbin/system_profiler", ["-json", "SPBluetoothDataType"], seconds: 10, MacCall { false })
        let b = try read(Data(r.text.utf8))
        last = b; at = nowNs()
        return b
    }
    static func read(_ d: Data) throws -> (on: Bool, list: [GMacGadget]) {
        let b = try MacNet.readBluetooth(d)
        return (b.on, b.devices.map { d in
            // "left 80%, right 75%, case 60%" or just "80%". What is in the ears decides, not the case.
            let parts = (d.battery ?? "").components(separatedBy: ", ").compactMap { s in Int(s.filter(\.isNumber)).map { (String(s.prefix { $0.isLetter }), $0) } }
            let main = parts.filter { $0.0 != "case" }.map(\.1).min() ?? parts.first?.1
            let detail = parts.count < 2 ? nil : parts.map { "\($0.0) \(GMac.percent(Double($0.1) / 100))" }.joined(separator: ", ")
            return GMacGadget(name: clean(d.name, 60), kind: clean(d.kind, 40), detail: detail.map { $0.prefix(1).uppercased() + $0.dropFirst() }, percent: main)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
    }
}

/// macOS tells at once when the charger goes in or out. Main thread.
private final class GMacPowerWatch {
    private var source: CFRunLoopSource?, then: () -> Void = {}
    func start(_ then: @escaping () -> Void) {
        stop(); self.then = then
        let heard: IOPowerSourceCallbackType = { me in if let me { Unmanaged<GMacPowerWatch>.fromOpaque(me).takeUnretainedValue().then() } }
        source = IOPSNotificationCreateRunLoopSource(heard, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
    }
    func stop() { if let source { CFRunLoopSourceInvalidate(source) }; source = nil }
    deinit { stop() }
}

/// How the battery has aged, in macOS's own words, as System Settings shows it: Apple smooths the percentage, so what one
/// works out from the capacities is off by a point or two. The report starts a small program (a tenth of a second), and its
/// answer changes within weeks: it is asked for a few times a day.
enum GMacWear {
    struct Wear: Equatable { var cycles: Int, percent: Int?, service = false }        // service: macOS recommends one
    private static let lock = NSLock()
    private static var last: Wear?, next: UInt64 = 0

    /// Away from the main thread.
    static func look() -> Wear? {
        lock.lock(); defer { lock.unlock() }
        if nowNs() >= next, !Safety.shared.stopped, !ScreenLock.blocked {
            let r = try? MacChild.run("/usr/sbin/system_profiler", ["-json", "SPPowerDataType"], seconds: 10, MacCall { false }), w = r.flatMap { read(Data($0.text.utf8)) }
            last = w ?? last
            next = nowNs() + (w == nil ? 600 : 21_600) * 1_000_000_000
        }
        return last ?? MacPower.health().map { Wear(cycles: $0.cycles, percent: $0.percent) }
    }
    static func read(_ d: Data) -> Wear? {
        let l = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["SPPowerDataType"] as? [[String: Any]] ?? []
        func number(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue ?? (v as? String).flatMap { Int($0.filter(\.isNumber)) } }
        guard let h = l.compactMap({ $0["sppower_battery_health_info"] as? [String: Any] }).first, let c = number(h["sppower_battery_cycle_count"]) else { return nil }
        // For "Fair", "Poor" and "Check Battery" System Settings says "Service Recommended". A word nobody has seen yet is
        // no reason to frighten anyone.
        let state = (h["sppower_battery_health"] as? String ?? "").lowercased()
        return Wear(cycles: c, percent: (number(h["sppower_battery_health_maximum_capacity"]) ?? MacPower.health()?.percent).map { min(max($0, 0), 100) }, service: ["fair", "poor", "check", "service", "replace", "fail"].contains(where: state.contains))
    }
}

private final class GMacBattery: GMacBody {
    struct Found { var cell: MacPower.Battery?, health: GMacWear.Wear?, saving = false, others: [GMacGadget] = [] }
    private let ring = CardRing(8), number = GMac.number(23, .center), bolt = Glyph(), head = islandLabel(15, .semibold, 1, lines: 2), sub = islandLabel(12.5, .regular, 0.66, lines: 2), wear = islandLabel(11, .regular, 0.52, lines: 3), list = GMacMeters()
    private let watch = GMacPowerWatch()
    private var found = Found()
    override init(_ args: [String: Any]) { super.init(args); add(ring, number, bolt, head, sub, wear, list) }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var every: Double? { 20 }
    override func live(_ on: Bool) {
        super.live(on)
        if on, sample == nil { watch.start { [weak self] in self?.heard(after: 0.3) } } else { watch.stop() }
    }
    override var corner: String { found.saving && found.cell != nil ? "Low Power" : "" }

    override func fetch() throws -> Any? {
        if let sample { return GMacBattery.made(sample) }
        let cell = MacPower.battery()
        var f = Found(cell: cell, health: cell == nil ? nil : GMacWear.look(), saving: ProcessInfo.processInfo.isLowPowerModeEnabled)
        f.others = GMacGadget.once(MacPower.accessories().map { GMacGadget(name: clean($0.name, 60), kind: "", detail: nil, percent: $0.percent) }, (try? GMacBlue.look())?.list ?? [])
        if f.cell == nil, f.others.isEmpty { throw C9Error("This Mac has no battery, and nothing with a battery is connected.") }
        return f
    }
    /// The one line that matters, and the one under it.
    static func words(_ b: MacPower.Battery, now: Date = Date()) -> (String, String) {
        func at(_ m: Int) -> String { GMac.clock(now.addingTimeInterval(Double(m) * 60)) }
        if b.charging { return b.minutesToFull.map { ("Full in \(GMac.span(minutes: $0))", "Around \(at($0))") } ?? ("Charging", "macOS is still working out how long") }
        // From 95 percent on, a battery that is not charging counts as full: so Apple defines it.
        if b.plugged { return b.percent >= 95 ? ("Fully charged", "Connected to power") : ("Held at this level", "Connected to power, not charging") }
        return b.minutesLeft.map { ("\(GMac.span(minutes: $0)) left", "Until around \(at($0))") } ?? ("On battery", "macOS is still working out how long")
    }
    override func show(_ f: Any?) {
        guard let f = f as? Found else { return }
        found = f
        if let b = f.cell {
            let part = Double(b.percent) / 100, (a, z) = GMacBattery.words(b)
            ring.ink = b.plugged ? CardLook.green : b.percent <= 20 ? CardLook.red : petAccent
            ring.set(part); number.count(to: GMac.percent(part))
            bolt.set(b.charging ? "bolt.fill" : b.plugged ? "powerplug.fill" : nil, 11, .bold, CardLook.green)
            CardLook.words(head, a, !fresh); CardLook.words(sub, z, !fresh)
            wear.stringValue = f.health.map { h in
                (h.percent.map { "Health \(GMac.percent(Double($0) / 100)), " } ?? "") + GMac.tied("\(GMac.count(h.cycles)) charge cycle\(h.cycles == 1 ? "" : "s")") + (h.service ? "\nService recommended" : "")
            } ?? ""
        }
        list.set(f.others.prefix(6).map(\.row))
        settled()
    }
    override func place(_ w: CGFloat) -> CGFloat {
        let has = found.cell != nil || fresh
        for v in [ring, number, head, sub, wear] as [NSView] { v.isHidden = !has }
        bolt.isHidden = !(found.cell?.plugged ?? false)
        var y: CGFloat = 0
        if has {
            let side: CGFloat = 86, x = side + 16, tw = w - x
            ring.frame = NSRect(x: 0, y: 0, width: side, height: side)
            number.frame = NSRect(x: 8, y: bolt.isHidden ? 28 : 22, width: side - 16, height: 30)
            bolt.frame = NSRect(x: 33, y: 52, width: 20, height: 16)
            let h = [head, sub, wear].map { fitHeight($0, tw + 4) }, all = h.reduce(0, +) + 6
            var t = max((side - all) / 2, 0)
            t = head.put(x, t, tw) + 1; t = sub.put(x, t, tw) + 5; t = wear.put(x, t, tw)
            y = max(side, t)
        }
        list.isHidden = list.rows.isEmpty
        if !list.isHidden { let top = y + (has ? 16 : 0); list.frame.origin = NSPoint(x: 0, y: top); y = top + list.fit(w) }
        return foot(y, w)
    }
    override var said: String {
        var l: [String] = []
        if let b = found.cell { let (a, z) = GMacBattery.words(b); l.append("\(GMac.percent(Double(b.percent) / 100)). \(a). \(z)." + (wear.stringValue.isEmpty ? "" : " \(wear.stringValue).").replacingOccurrences(of: "\u{A0}", with: " ").replacingOccurrences(of: "\n", with: ". ")) }
        return (l + found.others.map(\.said)).joined(separator: "\n")
    }
}

// MARK: - processor and memory

/// What the person's apps use, read once for all widgets: two that ask shortly after one another would spoil each
/// other's sums. Any thread but the main one.
private enum GMacBusy {
    struct App { let name: String, icon: NSImage?; var symbol = "gearshape.fill"; let share: Double, memory: UInt64 }      // share: of the whole Mac, 0 to 1
    private static let lock = NSLock()
    private static var last: [App] = [], at: UInt64 = 0, since: [String: UInt64] = [:]

    /// The app that has kept the processor busy for some minutes or more: less is just work. If there are several, the
    /// one that has used the most of it since it began, and not the one that is merely the oldest.
    static func hard(after seconds: UInt64 = 180) -> (name: String, minutes: Int)? {
        lock.lock(); defer { lock.unlock() }
        func used(_ n: String) -> Double { Double(at - (since[n] ?? at)) * last.reduce(0) { $0 + ($1.name == n ? $1.share : 0) } }
        return since.filter { at - $0.value >= seconds * 1_000_000_000 }.keys.max { used($0) < used($1) }.map { ($0, Int((at - since[$0]!) / 60_000_000_000)) }
    }
    /// When an app that is busy now began to be. macOS has counted what each program used since it was started: one that
    /// was busy for most of that time has been so ever since. About the others nobody knows, so they begin now.
    private static func began(_ app: String) -> UInt64 {
        var pids = [pid_t](repeating: 0, count: 4096), tb = mach_timebase_info(), long: UInt64 = 0
        mach_timebase_info(&tb)
        let size = MemoryLayout<pid_t>.stride, n = Int(proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &pids, Int32(pids.count * size))) / size, now = mach_absolute_time()
        for p in pids.prefix(max(n, 0)) where p > 0 {
            var u = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &u) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(p, RUSAGE_INFO_V4, $0) } } == 0
            guard ok, now > u.ri_proc_start_abstime else { continue }
            let life = now - u.ri_proc_start_abstime
            if life > long, Double(u.ri_user_time + u.ri_system_time) > Double(life) * 0.5, let path = MacAccess.path(of: p), MacApps.owner(ofProgram: path) == app { long = life }
        }
        let ns = UInt64(Double(long) * Double(tb.numer) / Double(max(tb.denom, 1)))
        return at > ns ? at - ns : 0
    }
    static func all() -> [App] {
        lock.lock(); defer { lock.unlock() }
        let age = at == 0 ? .infinity : Double(nowNs() - at) / 1e9
        guard age > 1.8 else { return last }
        let list = MacLoad.busiest(2000, wait: age > 10)
        // Their names are those of the files; the running apps know what they are called in the person's language.
        var known: [String: (String, URL)] = [:]
        for a in NSWorkspace.shared.runningApplications {
            guard let u = a.bundleURL, u.pathExtension == "app", !u.deletingLastPathComponent().path.contains(".app/") else { continue }
            known[u.deletingPathExtension().lastPathComponent] = (a.localizedName ?? u.deletingPathExtension().lastPathComponent, u)
        }
        last = list.map { b in App(name: clean(known[b.app]?.0 ?? b.app, 60), icon: known[b.app].flatMap { GMac.icon($0.1) }, share: b.processor / 100, memory: b.memory) }
        at = nowNs()
        // On a crowded Mac even a program that never rests gets only a part of a core.
        let cores = Double(ProcessInfo.processInfo.activeProcessorCount), crowded = last.reduce(0) { $0 + $1.share } > 0.7
        var new: [String: UInt64] = [:]
        // One that breathes in between is still at it. After a pause what was noted is no longer worth anything.
        for (b, a) in zip(list, last) where a.share * cores >= (crowded ? 0.5 : since[a.name] == nil ? 0.8 : 0.6) { new[a.name] = min(new[a.name] ?? .max, age < 30 ? since[a.name] ?? began(b.app) : began(b.app)) }
        since = new
        return last
    }
    /// How busy the whole Mac is, 0 to 1, and the apps' part in it, measured over the same time. nil: macOS does not say.
    static func both() -> (load: Double, apps: [App])? {
        _ = MacLoad.processor()         // the first call only starts the clock
        let l = all()
        for _ in 0..<12 {
            // Both are read moments apart, and several cards may ask: still the whole is never less than its parts.
            if let p = MacLoad.processor(wait: true) { return (min(max(p / 100, l.reduce(0) { $0 + $1.share }), 1), l) }
            usleep(100_000)             // macOS counts an idle processor late
        }
        return nil
    }
    static func rows(_ l: [App], _ value: (App) -> String) -> [CardList.Row] { l.map { .init(image: $0.icon, symbol: $0.symbol, title: $0.name, value: value($0)) } }
}

private final class GMacProcessor: GMacBody {
    struct Found {
        let load: Double, apps: [GMacBusy.App], hot: Bool, past: [Double]       // past: only made up, for a picture
        init(_ load: Double, _ list: [GMacBusy.App], hot: Bool, past: [Double] = []) {
            // What the apps do not explain: macOS's own programs, which Claude9 may not look into, and private apps, which
            // it does not name.
            let own = GMacBusy.App(name: "macOS and the rest", icon: nil, symbol: "apple.logo", share: max(load - list.reduce(0) { $0 + $1.share }, 0), memory: 0)
            self.load = load; self.hot = hot; self.past = past
            apps = (list + [own]).sorted { ($0.share, $0.memory) > ($1.share, $1.memory) }
        }
    }
    private let number = GMac.number(32), word = islandLabel(12.5, .regular, 0.66), trace = GMacTrace([petAccent]), list = CardList()
    private var turn = 0
    private lazy var most = number("apps", 4, 0...8)
    override init(_ args: [String: Any]) { super.init(args); add(number, word, trace, list) }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var every: Double? { 2 }

    override func fetch() throws -> Any? {
        if let sample { return GMacProcessor.made(sample) }
        guard let (load, list) = GMacBusy.both() else { throw C9Error("macOS did not say how busy the processor is.") }
        return Found(load, list, hot: GMac.hot)
    }
    override func show(_ f: Any?) {
        guard let f = f as? Found else { return }
        number.count(to: GMac.percent(f.load), fresh)
        CardLook.words(word, f.hot ? "hot, and slowed down" : f.load < 0.3 ? "calm" : f.load < 0.75 ? "busy" : "working hard", !fresh)
        word.textColor = f.hot ? CardLook.red : CardLook.white(0.66)
        let now = Double(nowNs()) / 1e9
        for (i, v) in f.past.enumerated() where fresh { trace.add([v], at: now - Double(f.past.count - i) * 2, false) }
        trace.add([f.load], at: now)
        // The names change only every four seconds, so that they can be read.
        if turn % 2 == 0 { list.set(GMacBusy.rows(Array(f.apps.prefix(most))) { GMac.percent($0.share) }) }
        turn += 1
        settled()
    }
    override func place(_ w: CGFloat) -> CGFloat {
        number.frame = NSRect(x: -2, y: -5, width: max(number.width, 90), height: 40)
        word.put(number.width + 6, 14, w - number.width - 6)
        trace.frame = NSRect(x: 0, y: 40, width: w, height: 54)
        list.frame.origin = NSPoint(x: 0, y: 102)
        let h = max(list.fit(w), fresh ? CGFloat(most) * 28 : 0)
        return foot(h > 0 ? 100 + h : 94, w)
    }
    override var said: String { (["\(number.goal), \(word.stringValue)"] + list.rows.map { "\($0.title): \($0.value ?? "")" }).joined(separator: "\n") }
}

private final class GMacMemory: GMacBody {
    struct Found { var memory: MacLoad.Memory, apps: [GMacBusy.App] }
    private let ring = CardRing(8), number = GMac.number(23, .center), head = islandLabel(15, .semibold, 1, lines: 2), sub = islandLabel(12.5, .regular, 0.66, lines: 2), swap = islandLabel(11, .regular, 0.52, lines: 2), list = CardList()
    private lazy var most = number("apps", 4, 0...8)
    override init(_ args: [String: Any]) { super.init(args); add(ring, number, head, sub, swap, list) }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var every: Double? { 4 }

    override func fetch() throws -> Any? {
        if let sample { return GMacMemory.made(sample) }
        guard let m = MacLoad.memory() else { throw C9Error("macOS did not say how much memory is in use.") }
        return Found(memory: m, apps: GMacBusy.all().sorted { $0.memory > $1.memory })
    }
    override func show(_ f: Any?) {
        guard let f = f as? Found else { return }
        let m = f.memory, part = Double(m.used) / Double(max(m.total, 1)), tight = m.pressure != "normal"
        ring.ink = m.pressure == "high" ? CardLook.red : petAccent
        ring.set(part); number.count(to: GMac.percent(part))
        // macOS fills memory on purpose: how much is in use alone is no reason to worry, the pressure is.
        CardLook.words(head, m.pressure == "high" ? "Very tight" : tight ? "A little tight" : "Plenty of room", !fresh)
        CardLook.words(sub, "\(GMac.memory(m.used)) of \(GMac.memory(m.total)) in use", false)
        CardLook.words(swap, m.swap > 0 ? "Pressure \(m.pressure), " + GMac.tied("\(GMac.memory(m.swap)) moved to disk") : "Pressure \(m.pressure)", false)
        list.set(GMacBusy.rows(Array(f.apps.prefix(most))) { GMac.memory($0.memory) })
        settled()
    }
    override func place(_ w: CGFloat) -> CGFloat {
        let side: CGFloat = 86, x = side + 16, tw = w - x
        ring.frame = NSRect(x: 0, y: 0, width: side, height: side)
        number.frame = NSRect(x: 8, y: 28, width: side - 16, height: 30)
        var t = max((side - 6 - [head, sub, swap].map { fitHeight($0, tw + 4) }.reduce(0, +)) / 2, 0)
        t = head.put(x, t, tw) + 1; t = sub.put(x, t, tw) + 5; t = swap.put(x, t, tw)
        let y = max(side, t)
        list.frame.origin = NSPoint(x: 0, y: y + 12)
        let h = max(list.fit(w), fresh ? CGFloat(most) * 28 : 0)
        return foot(h > 0 ? y + 10 + h : y, w)
    }
    override var said: String { (["\(head.stringValue). \(sub.stringValue). \(swap.stringValue).".replacingOccurrences(of: "\u{A0}", with: " ")] + list.rows.map { "\($0.title): \($0.value ?? "")" }).joined(separator: "\n") }
}

// MARK: - storage

private final class GMacStorage: GMacBody {
    struct Found { var main: MacLoad.Storage, others: [MacLoad.Storage] }
    private let number = GMac.number(32), of = islandLabel(12.5, .regular, 0.66), bar = BarView(), full = islandLabel(11.5, .regular, 0.52, lines: 2), list = GMacMeters()
    private lazy var button = IslandButton("Storage settings", symbol: "gearshape.fill") { [weak self] in self?.settings("com.apple.settings.Storage") }
    private var found: Found?
    override init(_ args: [String: Any]) { super.init(args); add(number, of, bar, full, list, button) }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var every: Double? { 30 }

    /// Below this macOS begins to complain and has no room for updates. On a very large disk 5 percent is still plenty.
    static func short(_ s: MacLoad.Storage) -> Bool { s.free < 20_000_000_000 || s.free < 40_000_000_000 && Double(s.free) < Double(s.total) * 0.05 }
    static func bad(_ s: MacLoad.Storage) -> Bool { s.free < 8_000_000_000 }
    /// An installer that was opened is no place to put anything. (Disks macOS can only read are, by contrast, real ones.)
    static func others() -> [MacLoad.Storage] {
        let keys: Set<URLResourceKey> = [.volumeIsReadOnlyKey, .volumeNameKey, .volumeTotalCapacityKey]
        let all = (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: .skipHiddenVolumes) ?? []).filter { $0.path.hasPrefix("/Volumes/") }
        var out = MacLoad.otherDisks()
        guard !out.isEmpty, let s = DASessionCreate(nil) else { return out }
        for u in all {
            guard let v = try? u.resourceValues(forKeys: keys), v.volumeIsReadOnly == true, isImage(u, s) else { continue }
            if let i = out.firstIndex(where: { $0.name == v.volumeName ?? u.lastPathComponent && Int($0.total) == v.volumeTotalCapacity }) { out.remove(at: i) }
        }
        return out
    }
    /// How full it is. Not "100%" as long as something is free.
    static func full(_ s: MacLoad.Storage) -> Double { let u = 1 - Double(s.free) / Double(max(s.total, 1)); return s.free > 0 ? min(u, 0.99) : u }
    static func isImage(_ u: URL, _ s: DASession) -> Bool {
        let d = DADiskCreateFromVolumePath(nil, s, u as CFURL).flatMap { DADiskCopyDescription($0) } as? [String: Any]
        return d?[kDADiskDescriptionDeviceModelKey as String] as? String == "Disk Image"
    }

    override func fetch() throws -> Any? {
        if let sample { return GMacStorage.made(sample) }
        guard let s = MacLoad.storage() else { throw C9Error("macOS did not say how full the disk is.") }
        return Found(main: s, others: GMacStorage.others())
    }
    override func show(_ f: Any?) {
        guard let f = f as? Found else { return }
        found = f
        let s = f.main, used = GMacStorage.full(s), short = GMacStorage.short(s)
        number.count(to: GMac.size(Double(s.free)))
        of.stringValue = "free of \(GMac.size(Double(s.total)))"
        bar.set(used, true)
        full.stringValue = short ? "\(GMac.percent(used)) full. macOS needs some free space for updates and to stay fast." : "\(GMac.percent(used)) full"
        full.textColor = GMacStorage.bad(s) ? CardLook.red : CardLook.white(short ? 0.66 : 0.52)
        list.set(f.others.prefix(5).map { d in
            let u = GMacStorage.full(d)
            return .init(symbol: "externaldrive.fill", title: clean(d.name, 60), detail: "\(GMac.size(Double(d.free))) free of \(GMac.size(Double(d.total)))", value: GMac.percent(u), part: u, ink: CardLook.solid(0.8))
        })
        settled()
    }
    override func place(_ w: CGFloat) -> CGFloat {
        let nw = number.width
        number.frame = NSRect(x: -2, y: -5, width: nw + 6, height: 40)
        of.put(nw + 6, 14, w - nw - 6)
        bar.frame = NSRect(x: 0, y: 42, width: w, height: 8)
        var y = max(full.put(0, 58, w), 72)
        list.isHidden = list.rows.isEmpty
        if !list.isHidden { list.frame.origin = NSPoint(x: 0, y: y + 14); y += 14 + list.fit(w) }
        button.frame = NSRect(x: 0, y: y + 14, width: button.width, height: 28)
        return foot(y + 42, w)
    }
    override var said: String {
        guard let found else { return "" }
        return ([found.main] + found.others).enumerated().map { i, d in
            "\(d.name): \(GMac.size(Double(d.free))) free of \(GMac.size(Double(d.total))), " + (i == 0 ? full.stringValue : GMac.percent(GMacStorage.full(d)) + " full")
        }.joined(separator: "\n")
    }
}

// MARK: - network

private final class GMacNetwork: GMacBody {
    struct Found { var down: Double, up: Double, online: Bool; var past: [[Double]] = [] }
    private let down = GMac.number(22), up = GMac.number(22), arrows = [Glyph(), Glyph()], names = [islandLabel(11.5, .regular, 0.52), islandLabel(11.5, .regular, 0.52)], trace = GMacTrace([petAccent, CardLook.solid(0.75)])
    private var online = true
    /// "bits", "Mbit/s", "Mbps": a small b is a bit, a large one a byte.
    static func inBits(_ unit: Any?) -> Bool { (unit as? String).map { $0.lowercased().contains("bit") || $0.contains("bps") || $0.contains("b/s") } ?? false }
    private lazy var bits = GMacNetwork.inBits(args["unit"])
    override init(_ args: [String: Any]) {
        super.init(args)
        arrows[0].set("arrow.down", 13, .bold, petAccent); arrows[1].set("arrow.up", 13, .bold, CardLook.solid(0.75))
        names[0].stringValue = "Download"; names[1].stringValue = "Upload"
        add(down, up, arrows[0], arrows[1], names[0], names[1], trace)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var every: Double? { 1 }
    override var corner: String { online ? "" : "Not connected" }

    override func fetch() throws -> Any? {
        if let sample { return GMacNetwork.made(sample) }
        guard let s = MacNet.speed(wait: true) else { throw C9Error("macOS did not say how much goes through the network.") }
        return Found(down: s.down, up: s.up, online: MacNet.online)
    }
    override func show(_ f: Any?) {
        guard let f = f as? Found else { return }
        online = f.online
        down.count(to: GMac.rate(f.down, bits: bits), fresh)
        up.count(to: GMac.rate(f.up, bits: bits), fresh)
        let now = Double(nowNs()) / 1e9
        if fresh { for (i, v) in f.past.enumerated() { trace.add(v, at: now - Double(f.past.count - i), false) } }
        // At least 100 KB/s to the top, so that the murmur of an idle Mac stays the flat line it is.
        trace.add([f.down, f.up], at: now, top: max(max(trace.peak, f.down, f.up) * 1.08, 100_000))
        settled()
    }
    override func place(_ w: CGFloat) -> CGFloat {
        let half = (w - 12) / 2
        for (i, n) in [down, up].enumerated() {
            let x = CGFloat(i) * (half + 12)
            arrows[i].frame = NSRect(x: x - 2, y: 3, width: 17, height: 20)
            n.frame = NSRect(x: x + 17, y: -2, width: half - 15, height: 30)
            names[i].put(x + 19, 26, half - 19)
        }
        trace.frame = NSRect(x: 0, y: 52, width: w, height: 60)
        return foot(112, w)
    }
    override var said: String { (online ? "" : "Not connected. ") + "\(down.goal) coming in, \(up.goal) going out" }
}

// MARK: - Wi-Fi

private final class GMacWifi: GMacBody {
    struct Found { var wifi: MacNet.Wifi, address: String?, cable = false }
    private let sign = GMacSign(), head = islandLabel(17, .semibold, 1), sub = islandLabel(12.5, .regular, 0.66, lines: 2)
    private let address = islandLabel(15, .medium), what = islandLabel(11, .regular, 0.52)
    private lazy var copy = IslandButton("Copy", symbol: "doc.on.doc") { [weak self] in self?.copied() }
    private lazy var button = IslandButton("Wi-Fi settings", symbol: "gearshape.fill") { [weak self] in self?.settings("com.apple.wifi-settings-extension") }
    private var found: Found?
    override init(_ args: [String: Any]) {
        super.init(args)
        address.font = CardLook.digits(15, .medium); what.stringValue = "This Mac’s address in the network"
        copy.setAccessibilityLabel("Copy the address")
        add(sign, head, sub, address, what, copy, button)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var every: Double? { 4 }

    override func fetch() throws -> Any? {
        if let sample { return GMacWifi.made(sample) }
        guard let w = MacNet.wifi() else { throw C9Error("This Mac has no Wi-Fi.") }
        let l = MacNet.addresses()
        return Found(wifi: w, address: l.first { $0.name == "Wi-Fi" }?.address, cable: l.contains { $0.name == "Cable" })
    }
    override func show(_ f: Any?) {
        guard let f = f as? Found else { return }
        found = f
        let w = f.wifi
        sign.set(w.on ? "wifi" : "wifi.slash", 34, w.connected ? petAccent : CardLook.solid(0.5), part: w.on ? Double(w.bars) / 3 : nil)
        // macOS tells the network's name only to apps that may know where the person is. Claude9 does not ask for that.
        CardLook.words(head, !w.on ? "Wi-Fi is off" : !w.connected ? "Not connected" : w.name.map { clean($0, 60) } ?? "Connected", !fresh)
        head.toolTip = w.connected && w.name == nil ? "macOS shows the network’s name only to apps that may know where you are." : nil
        let signal = ["", "Weak signal", "Fair signal", "Strong signal"][min(max(w.bars, 0), 3)]
        CardLook.words(sub, w.connected ? signal + (w.megabits > 0 ? ", \(GMac.count(w.megabits)) Mbit/s" : "") : f.cable ? "The Mac is connected by cable." : "The Mac has no other connection.", !fresh)
        address.stringValue = f.address ?? ""
        settled()
    }
    private func copied() {
        guard let a = found?.address, !halted() else { return }
        if sample == nil { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(a, forType: .string) }
        copy.title = "Copied"; copy.symbol = "checkmark"; onChange()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in self?.copy.title = "Copy"; self?.copy.symbol = "doc.on.doc"; self?.onChange() }
    }
    override func place(_ w: CGFloat) -> CGFloat {
        let on = found?.wifi.connected ?? false, has = on && !address.stringValue.isEmpty
        sign.frame = NSRect(x: -2, y: 0, width: 50, height: 40)
        let h = fitHeight(head, w - 58) + 1 + fitHeight(sub, w - 58), t = max((40 - h) / 2, 0)
        var y = max(sub.put(62, head.put(62, t, w - 62) + 1, w - 62), 40)
        for v in [address, what, copy] as [NSView] { v.isHidden = !has }
        button.isHidden = on || fresh
        if fresh { return 90 }
        if has {
            address.put(0, y + 16, w - copy.width - 12); what.put(0, y + 35, w - copy.width - 12)
            copy.frame = NSRect(x: w - copy.width, y: y + 19, width: copy.width, height: 28)
            y += 50
        }
        if !on { button.frame = NSRect(x: 0, y: y + 14, width: button.width, height: 28); y += 42 }
        return foot(y, w)
    }
    override var said: String { "\(head.stringValue). \(sub.stringValue)" + (found?.wifi.connected == true && !address.stringValue.isEmpty ? "\nAddress: \(address.stringValue)" : "") }
}

// MARK: - Bluetooth

private final class GMacBluetooth: GMacBody {
    struct Found { var on: Bool, list: [GMacGadget] }
    private let words = islandLabel(12.5, .regular, 0.66, lines: 3), list = GMacMeters()
    private lazy var button = IslandButton("Bluetooth settings", symbol: "gearshape.fill") { [weak self] in self?.settings("com.apple.BluetoothSettings") }
    private var found = Found(on: true, list: [])
    override init(_ args: [String: Any]) { super.init(args); add(words, list, button) }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var every: Double? { 12 }

    override func fetch() throws -> Any? {
        if let sample { return try GMacBluetooth.made(sample) }
        let b = try GMacBlue.look(10)
        return Found(on: b.on, list: b.list)
    }
    override func show(_ f: Any?) {
        guard let f = f as? Found else { return }
        found = f
        words.stringValue = !f.on ? "Bluetooth is off." : f.list.isEmpty ? "Bluetooth is on, and nothing is connected." : ""
        list.set(f.list.prefix(8).map { g in var r = g.row; if r.ink != CardLook.red { r.ink = petAccent }; if r.detail == nil, g.percent == nil { r.detail = "Connected" }; return r })
        settled()
    }
    override func place(_ w: CGFloat) -> CGFloat {
        let has = !list.rows.isEmpty
        list.isHidden = !has; words.isHidden = has; button.isHidden = has || fresh
        if fresh { return 76 }
        if has { list.frame.origin = .zero; return foot(list.fit(w), w) }
        let y = words.put(0, 0, w)
        button.frame = NSRect(x: 0, y: y + 14, width: button.width, height: 28)
        return foot(y + 42, w)
    }
    override var said: String { found.list.isEmpty ? words.stringValue : found.list.map(\.said).joined(separator: "\n") }
}

// MARK: - what is playing

/// Spotify and Music. What they announce by themselves costs nothing. Their exact state comes from a script, which is run
/// only when the person has allowed that already, or has just pressed a button here (then macOS may ask).
private enum GMacPlayer {
    static let ids = ["Spotify": "com.spotify.client", "Music": "com.apple.Music"]
    struct State { var track: MacMusic.Track, at: Date }
    typealias Answer = (state: State?, app: String?, may: Bool)
    private static let lock = NSLock()
    private static var last: Answer = (nil, nil, true), asked = Date.distantPast, then = "", from = 0.0

    /// Open, and not one that the person keeps Claude9 out of.
    private static func may(_ app: String) -> Bool { MacMusic.isOpen(app) && !MacMusic.shut(app) }
    private static func place(_ app: String) -> URL? { ids[app].flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) } }
    private static func script(_ what: String, _ app: String) throws -> State? {
        MacMusic.track(try MacScript.run(app.lowercased(), [what], app: ids[app]!, MacCall { false }), app).map { State(track: $0, at: Date()) }
    }

    /// Away from the main thread. `may`: Claude9 is allowed to ask the app; if not, "nothing" only means that it is not known.
    static func now() -> Answer {
        let heard = MacMusic.nowPlaying(), open = ["Spotify", "Music"].filter(may), key = "\(open) \(heard?.app ?? "") \(heard?.playing ?? false) \(heard?.title ?? "")"
        // When the song began, or where it stands: that changes when somebody jumps within it. At its end it no longer runs.
        let began = heard.flatMap { t in t.length > 0 && t.position >= t.length ? nil : t.playing ? Date().timeIntervalSinceReferenceDate - t.position : t.position }
        lock.lock(); let old = last, due = key != then || began.map { abs($0 - from) > 2 } == true || Date().timeIntervalSince(asked) > 20; lock.unlock()
        guard due else { return old }           // its position runs on by itself
        // 10: a script may run without macOS asking the person anything.
        let new = choose(heard, open, allowed: { (try? MacAccess.automation(ids[$0]!)) == 10 }, ask: { try? script("now", $0) })
        lock.lock(); last = new; asked = Date(); then = key; from = began ?? from; lock.unlock()
        return new
    }
    /// What to show, out of what was announced and what the open apps say when they may be asked. If both are open and
    /// nothing was announced yet, the one that plays counts, and not simply the first.
    static func choose(_ heard: MacMusic.Track?, _ open: [String], allowed: (String) -> Bool, ask: (String) -> State?) -> Answer {
        let apps = heard.map { [$0.app] } ?? open
        guard let first = apps.first else { return (nil, nil, true) }
        let can = apps.filter(allowed), said = can.compactMap(ask), all = can.count == apps.count
        if let s = said.first(where: { $0.track.playing }) ?? said.first { return (s, s.track.app, true) }
        guard var t = heard else { return (nil, all ? first : apps.first { !can.contains($0) }, all) }
        // Music announces a song but not how far it is: without its own word there is no line to draw.
        if t.app == "Music" { t = .init(app: t.app, playing: t.playing, title: t.title, artist: t.artist, album: t.album, position: 0, length: 0) }
        return (State(track: t, at: Date()), t.app, all)
    }
    /// play, toggle, next, previous, or now: only look. `wanted`: the app the card is about. If none is open, one is opened
    /// in the background first.
    static func tell(_ what: String, _ wanted: String?) throws {
        var what = what, app = wanted.flatMap { may($0) ? $0 : nil } ?? MacMusic.nowPlaying()?.app ?? ["Spotify", "Music"].first(where: may)
        if app == nil {
            if what == "now" { return }         // it was quit in the meantime
            guard let a = ([wanted].compactMap { $0 } + ["Spotify", "Music"]).first(where: { place($0) != nil && !MacMusic.shut($0) }), let u = place(a) else {
                throw C9Error(["Spotify", "Music"].first { MacMusic.shut($0) && place($0) != nil }.map { "You keep Claude9 out of \($0)." } ?? "Neither Spotify nor Music is on this Mac.")
            }
            try GMacApps.open(u, front: false)
            Thread.sleep(forTimeInterval: 1.5)          // it takes orders only once it has started up
            app = a; what = "play"
        }
        defer { lock.lock(); then = ""; lock.unlock() }         // whatever came of it, the next look asks again
        _ = try script(what, app!)
    }
}

private final class GMacNowPlaying: GMacBody {
    struct Found { var state: GMacPlayer.State?, open: String?, may = true }
    private let title = islandLabel(17, .semibold, 1, lines: 2), artist = islandLabel(12.5, .regular, 0.66, lines: 2), bar = BarView(), gone = islandLabel(11, .regular, 0.52), left = islandLabel(11, .regular, 0.52)
    private let back = GMacDisc("backward.fill", "Previous", 14, plain: true), play = GMacDisc("play.fill", "Play", 18), next = GMacDisc("forward.fill", "Next", 14, plain: true)
    // The only place that makes macOS ask, and only after a press.
    private lazy var allow = IslandButton("Allow…", symbol: "hand.raised.fill", look: .accent) { [weak self] in let app = self?.found.open; self?.press { try GMacPlayer.tell("now", app) } }
    private var found = Found(state: nil, open: nil)
    override init(_ args: [String: Any]) {
        super.init(args)
        allow.personOnly = true
        gone.font = CardLook.digits(11); left.font = CardLook.digits(11); left.alignment = .right
        back.action = { [weak self] in self?.tell(player: "previous") }
        play.action = { [weak self] in self?.tell(player: "toggle") }
        next.action = { [weak self] in self?.tell(player: "next") }
        add(title, artist, bar, gone, left, back, play, next, allow)
        if !testMode { MacMusic.follow() }
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var every: Double? { 1 }
    override var corner: String { found.state?.track.app ?? "" }

    override func fetch() throws -> Any? {
        if let sample { return GMacNowPlaying.made(sample) }
        let n = GMacPlayer.now()
        return Found(state: n.state, open: n.app, may: n.may)
    }
    private var playing: Bool { found.state?.track.playing ?? false }
    private func tell(player what: String) {
        let app = found.state?.track.app ?? found.open
        if found.state == nil {
            // An app takes some seconds to start. A second press meanwhile would stop what the first one started.
            if halted() || pending() { return }
            if sample == nil { CardLook.words(artist, "One moment…"); onChange() }
        } else if halted() { return }
        else if what == "toggle" { button(play.symbol != "pause.fill") }        // at once; the next look corrects it
        press { try GMacPlayer.tell(what, app) }
    }
    private func button(_ on: Bool) { play.symbol = on ? "pause.fill" : "play.fill"; play.name = on ? "Pause" : "Play" }
    static func time(_ s: Double) -> String {
        let n = Int(min(max(s.isFinite ? s : 0, 0), 1e6))
        return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n % 3600 / 60, n % 60) : String(format: "%d:%02d", n / 60, n % 60)
    }
    /// Between two looks the position runs on by itself.
    override func tick() {
        super.tick()
        guard let s = found.state, s.track.length > 0 else { return }
        let at = min(s.track.position + (s.track.playing ? Date().timeIntervalSince(s.at) : 0), s.track.length)
        bar.set(at / s.track.length, false)
        gone.stringValue = GMacNowPlaying.time(at); left.stringValue = "-" + GMacNowPlaying.time(s.track.length.rounded() - at.rounded(.down))
    }
    override func show(_ f: Any?) {
        guard let f = f as? Found, !pending() else { return }
        let new = f.state?.track.title != found.state?.track.title
        found = f
        if let t = f.state?.track {
            CardLook.words(title, clean(t.title.isEmpty ? "Untitled" : t.title, 160), !fresh && new)
            CardLook.words(artist, [t.artist, t.album].filter { !$0.isEmpty }.map { clean($0, 80) }.joined(separator: " · "), !fresh && new)
        } else if let app = f.open, !f.may {
            CardLook.words(title, "\(app) is open", !fresh)
            CardLook.words(artist, "macOS lets Claude9 see and control what it plays only if you allow that.", !fresh)
        } else {
            CardLook.words(title, "Nothing is playing", !fresh)
            CardLook.words(artist, f.open.map { "\($0) is open. Press play to go on where you were." } ?? "Press play to start your music.", !fresh)
        }
        button(playing)
        tick()
        settled()
    }
    override func place(_ w: CGFloat) -> CGFloat {
        let on = (found.state?.track.length ?? 0) > 0
        var y = title.put(0, -1, w)
        artist.isHidden = artist.stringValue.isEmpty
        if !artist.isHidden { artist.maximumNumberOfLines = found.state == nil ? 2 : 1; y = artist.put(0, y + 2, w) }
        for v in [bar, gone, left] as [NSView] { v.isHidden = !on }
        if on {
            bar.frame = NSRect(x: 0, y: y + 12, width: w, height: 5)
            gone.put(0, y + 21, 80); y = left.put(w - 80, y + 21, 80) - 2
        }
        let mid = w / 2
        play.frame = NSRect(x: mid - 23, y: y + 10, width: 46, height: 46)
        back.frame = NSRect(x: mid - 23 - 24 - 38, y: y + 14, width: 38, height: 38); next.frame = NSRect(x: mid + 23 + 24, y: y + 14, width: 38, height: 38)
        for b in [back, next] { b.isHidden = found.state == nil }
        let unknown = found.state == nil && !found.may
        play.isHidden = fresh || unknown; allow.isHidden = !unknown
        if fresh { return 125 }
        if unknown { allow.frame = NSRect(x: 0, y: y + 14, width: allow.width, height: 28); return foot(y + 42, w) }
        return foot(y + 56, w)
    }
    override var said: String {
        guard let t = found.state?.track else { return "\(title.stringValue). \(artist.stringValue)" }
        return "\(t.playing ? "Playing" : "Paused") in \(t.app): \(title.stringValue)" + (artist.stringValue.isEmpty ? "" : ", \(artist.stringValue)") + (t.length > 0 ? " (\(gone.stringValue) of \(GMacNowPlaying.time(t.length)))" : "")
    }
}

// MARK: - sound

/// What Mac.swift can read but does not let others set.
private enum GMacSound {
    static let system = AudioObjectID(kAudioObjectSystemObject)
    static func place(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeOutput) -> AudioObjectPropertyAddress { .init(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain) }
    static let level = kAudioHardwareServiceDeviceProperty_VirtualMainVolume, silent = kAudioDevicePropertyMute, main = kAudioHardwarePropertyDefaultOutputDevice

    private static func write<T>(_ o: AudioObjectID, _ a: AudioObjectPropertyAddress, _ v: T) -> Bool {
        var a = a
        return can(o, a) && withUnsafePointer(to: v) { AudioObjectSetPropertyData(o, &a, 0, nil, UInt32(MemoryLayout<T>.size), UnsafeRawPointer($0)) } == noErr
    }
    private static func can(_ o: AudioObjectID, _ a: AudioObjectPropertyAddress) -> Bool {
        var a = a, yes = DarwinBoolean(false)
        return AudioObjectHasProperty(o, &a) && AudioObjectIsPropertySettable(o, &a, &yes) == noErr && yes.boolValue
    }
    static var canMute: Bool { MacSound.device().map { can($0.id, place(silent)) } ?? false }
    private static var name: String { MacSound.device()?.name ?? "This output" }
    /// 0 to 1.
    static func set(_ v: Double) throws {
        guard let d = MacSound.device()?.id, write(d, place(level), Float32(min(max(v, 0), 1))) else { throw C9Error("\(name) has no volume that macOS can set. Use its own buttons.") }
        if v > 0, MacSound.muted() { _ = write(d, place(silent), UInt32(0)) }
    }
    static func mute(_ on: Bool) throws {
        guard let d = MacSound.device()?.id, write(d, place(silent), UInt32(on ? 1 : 0)) else { throw C9Error("\(name) cannot be muted by macOS.") }
    }
    static func choose(_ d: MacSound.Device) throws {
        let alerts = place(kAudioHardwarePropertyDefaultSystemOutputDevice, kAudioObjectPropertyScopeGlobal), together = read(system, alerts) == MacSound.device()?.id
        guard write(system, place(main, kAudioObjectPropertyScopeGlobal), d.id) else { throw C9Error("macOS did not switch to \(d.name).") }
        // Someone who sends the alert sounds elsewhere wants them to stay there.
        if together { _ = write(system, alerts, d.id) }
    }
    private static func read(_ o: AudioObjectID, _ a: AudioObjectPropertyAddress) -> UInt32? {
        var a = a, v: UInt32 = 0, n = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectHasProperty(o, &a) && AudioObjectGetPropertyData(o, &a, 0, nil, &n, &v) == noErr ? v : nil
    }
    static func symbol(_ d: MacSound.Device) -> String { symbol(d.name, read(d.id, place(kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal)) ?? 0) }
    static func symbol(_ name: String, _ kind: UInt32) -> String {
        switch kind {
        case kAudioDeviceTransportTypeBuiltIn: return name.localizedCaseInsensitiveContains("headphone") || name.localizedCaseInsensitiveContains("kopfhörer") ? "headphones" : GMac.symbol("macbook", "laptopcomputer")
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeThunderbolt: return "display"
        case kAudioDeviceTransportTypeAirPlay: return GMac.symbol("airplay.audio", "airplayaudio")
        case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAutoAggregate: return "waveform"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            let s = GMacGadget(name: name, kind: "", detail: nil, percent: nil).symbol
            return s == "dot.radiowaves.left.and.right" ? "headphones" : s
        default: return "hifispeaker.fill"
        }
    }
}

/// Tells at once when the sound changes: the volume keys, another output. The first word with macOS's sound system takes
/// some 50 milliseconds and a sleepy device can take longer, so all of it happens in a line of its own.
private final class GMacSoundWatch {
    private static let q = DispatchQueue(label: "claude9.gallery.mac.sound", qos: .userInitiated)
    private var ends: [() -> Void] = [], device: AudioObjectID = 0, on = false, then: () -> Void = {}       // only touched in q
    /// `then` comes on the main thread.
    func start(_ then: @escaping () -> Void) { GMacSoundWatch.q.async { [self] in on = true; self.then = then; follow() } }
    func stop() { GMacSoundWatch.q.async { [self] in on = false; quiet() } }
    deinit { let e = ends; GMacSoundWatch.q.async { e.forEach { $0() } } }
    /// The sound may have gone elsewhere while Claude9 was stopped and heard nothing.
    func check(_ d: AudioObjectID) { GMacSoundWatch.q.async { [self] in if on, d != device { follow() } } }

    private func quiet() { ends.forEach { $0() }; ends = [] }
    private func follow() {
        quiet()
        for s in [GMacSound.main, kAudioHardwarePropertyDevices] { listen(GMacSound.system, GMacSound.place(s, kAudioObjectPropertyScopeGlobal)) }
        device = MacSound.device()?.id ?? 0
        guard device != 0 else { return }
        for s in [GMacSound.level, GMacSound.silent] { listen(device, GMacSound.place(s)) }
        // Some devices speak only about the volume of the whole or of the left and the right side.
        for side: AudioObjectPropertyElement in 0...2 { var a = GMacSound.place(kAudioDevicePropertyVolumeScalar); a.mElement = side; listen(device, a) }
    }
    private func listen(_ o: AudioObjectID, _ place: AudioObjectPropertyAddress) {
        var a = place
        // Kept as the block it is: only the very same one can be taken away again.
        let q = GMacSoundWatch.q, block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.heard() }
        guard AudioObjectHasProperty(o, &a), AudioObjectAddPropertyListenerBlock(o, &a, q, block) == noErr else { return }
        ends.append { var a = place; AudioObjectRemovePropertyListenerBlock(o, &a, q, block) }
    }
    private func heard() {
        guard on, !Safety.shared.stopped, Widgets.offstage || !ScreenLock.blocked else { return }
        if (MacSound.device()?.id ?? 0) != device { follow() }
        DispatchQueue.main.async(execute: then)
    }
}

/// Does only the newest of what comes in quickly: a slider moves faster than a device follows. Main thread.
private final class GMacLatest {
    private let q = DispatchQueue(label: "claude9.gallery.mac", qos: .userInteractive)
    private var next: (() throws -> Void)?
    /// Something is still being done: what was read before that is old.
    private(set) var busy = false
    /// When nothing more is to be done, with what went wrong at the end.
    var then: (Error?) -> Void = { _ in }
    func run(_ f: @escaping () throws -> Void) { next = f; if !busy { busy = true; go() } }
    private func go() {
        guard let f = next else { busy = false; return }
        next = nil
        q.async {
            let r = Result { try f() }
            DispatchQueue.main.async { [self] in
                if next != nil { return go() }
                busy = false
                if case .failure(let e) = r { then(e) } else { then(nil) }
            }
        }
    }
}

/// A slider with its symbol inside, as in Control Center.
private final class GMacLevel: NSView {
    let slider: CardSlider
    private let sign = GMacSign()
    private var symbol = "", waves = false
    var onMove: (_ v: Double, _ done: Bool) -> Void = { _, _ in }
    override var isFlipped: Bool { true }
    init(_ name: String) {
        slider = CardSlider(name)
        super.init(frame: .zero)
        addSubview(slider); addSubview(sign)
        slider.onMove = { [weak self] v, done in self?.paint(); self?.onMove(v, done) }
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    /// `waves`: the symbol has parts that light up with the level.
    func set(_ v: Double, _ symbol: String, waves: Bool = false, _ animated: Bool) { self.symbol = symbol; self.waves = waves; slider.set(v, animated); paint() }
    private func paint() { sign.set(symbol, 14, slider.value * Double(bounds.width) > 27 ? GMac.dark : CardLook.solid(0.75), part: waves ? slider.value : nil) }
    override func layout() { super.layout(); slider.frame = bounds; sign.frame = NSRect(x: 8, y: 0, width: 26, height: bounds.height); paint() }
}

private final class GMacVolume: GMacBody {
    struct Found { var level: Double?, muted: Bool, device: MacSound.Device?, symbol: String, mutes = true }
    private let level = GMacLevel("Volume"), mute = GMacDisc("speaker.slash.fill", "Mute", 14, isSwitch: true), glyph = Glyph(), device = islandLabel(12, .regular, 0.66)
    private let watch = GMacSoundWatch(), latest = GMacLatest()
    private var found: Found?
    override init(_ args: [String: Any]) {
        super.init(args)
        level.onMove = { [weak self] v, done in self?.moved(v, done) }
        latest.then = { [weak self] e in self?.settle(e) }
        mute.action = { [weak self] in guard let self, !self.halted() else { return }; let on = !self.mute.on; self.mute.on = on; self.press { try GMacSound.mute(on) } }
        add(level, mute, glyph, device)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var every: Double? { 10 }         // only in case macOS forgets to tell
    override var corner: String { found.map { $0.muted ? "Muted" : GMac.percent(level.slider.held ? level.slider.value : $0.level ?? 0) } ?? "" }
    override func live(_ on: Bool) {
        super.live(on)
        if on, sample == nil { watch.start { [weak self] in self?.heard() } } else { watch.stop() }
    }
    override func fetch() throws -> Any? {
        if let sample { return GMacVolume.made(sample) }
        guard let d = MacSound.device() else { throw C9Error("This Mac has no sound output at the moment.") }
        guard let v = MacSound.volume() else { throw C9Error("\(d.name) has no volume that macOS can set. Use its own buttons.") }
        return Found(level: v / 100, muted: MacSound.muted(), device: d, symbol: GMacSound.symbol(d), mutes: GMacSound.canMute)
    }
    private func moved(_ v: Double, _ done: Bool) {
        if halted() { if done { level.set(found?.level ?? 0, "speaker.wave.3.fill", waves: true, true) }; return }
        if var f = found { f.level = v; f.muted = f.muted && v <= 0; found = f; mute.on = f.muted; level.alphaValue = f.muted ? 0.45 : 1 }
        onChange()
        if sample == nil { latest.run { try GMacSound.set(v) } }
    }
    private func settle(_ e: Error?) {
        if let e { tell((e as? C9Error)?.msg ?? e.localizedDescription) }
        if !level.slider.held { anew() }
    }
    override func show(_ f: Any?) {
        guard let f = f as? Found, !level.slider.held, !latest.busy, !pending() else { return }
        found = f
        if let d = f.device?.id { watch.check(d) }
        level.set(f.level ?? 0, "speaker.wave.3.fill", waves: true, true)
        level.alphaValue = f.muted ? 0.45 : 1; mute.on = f.muted
        glyph.set(f.symbol, 12, .medium, CardLook.solid(0.66)); device.stringValue = clean(f.device?.name ?? "", 80)
        settled()
    }
    override func place(_ w: CGFloat) -> CGFloat {
        mute.isHidden = found?.mutes == false
        level.frame = NSRect(x: 0, y: 2, width: mute.isHidden ? w : w - 46, height: 34)
        mute.frame = NSRect(x: w - 34, y: 2, width: 34, height: 34)
        glyph.frame = NSRect(x: -1, y: 47, width: 20, height: 16)
        return foot(max(device.put(24, 47, w - 24), 62), w)
    }
    override var said: String { "\(found?.muted == true ? "Muted, set to " : "")\(GMac.percent(found?.level ?? 0)), \(device.stringValue)" }
}

private final class GMacOutput: GMacBody {
    struct Item: Equatable { var device: MacSound.Device, symbol: String, on: Bool }
    private let list = CardList(), watch = GMacSoundWatch()
    override init(_ args: [String: Any]) { super.init(args); add(list) }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var every: Double? { 10 }
    override func live(_ on: Bool) {
        super.live(on)
        if on, sample == nil { watch.start { [weak self] in self?.heard() } } else { watch.stop() }
    }
    override func fetch() throws -> Any? {
        if let sample { return GMacOutput.made(sample) }
        let now = MacSound.device()?.id, l = MacSound.devices().map { Item(device: $0, symbol: GMacSound.symbol($0), on: $0.id == now) }
        if l.isEmpty { throw C9Error("This Mac has no sound output at the moment.") }
        return l
    }
    override func show(_ f: Any?) {
        guard let l = f as? [Item], !pending() else { return }
        set(l)
        settled()
    }
    private func set(_ l: [Item]) {
        list.set(l.prefix(10).map { i in
            CardList.Row(symbol: i.symbol, title: clean(i.device.name, 80), value: i.on ? "In use" : nil, ink: i.on ? petAccent : nil, action: i.on ? nil : { [weak self] in
                guard let self, !self.halted() else { return }
                self.set(l.map { Item(device: $0.device, symbol: $0.symbol, on: $0.device == i.device) }); self.onChange()
                self.press { try GMacSound.choose(i.device) }
            })
        })
    }
    override func place(_ w: CGFloat) -> CGFloat { list.frame.origin = NSPoint(x: 0, y: -4); return foot(max(list.fit(w), fresh ? 84 : 0) - 8, w) }
    override var said: String { list.rows.map { $0.title + ($0.value == nil ? "" : " (in use)") }.joined(separator: "\n") }
}

// MARK: - brightness

/// The screens whose brightness macOS can set: the built-in one and Apple's own displays. macOS documents no call for it.
private enum GMacScreens {
    struct Screen: Equatable { let id: CGDirectDisplayID; var level: Double }
    private static let lib = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32

    static func all() -> [Screen] {
        guard let s = MacPrivate.symbol(lib, "DisplayServicesGetBrightness") else { return [] }
        let get = unsafeBitCast(s, to: Get.self)
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &n) == .success else { return [] }
        return ids.prefix(Int(n)).sorted { CGDisplayIsBuiltin($0) != 0 && CGDisplayIsBuiltin($1) == 0 }.compactMap { d in
            var v: Float = 0
            return get(d, &v) == 0 && v.isFinite ? Screen(id: d, level: Double(min(max(v, 0), 1))) : nil
        }
    }
    static func set(_ d: CGDirectDisplayID, _ v: Double) throws {
        guard let s = MacPrivate.symbol(lib, "DisplayServicesSetBrightness"), unsafeBitCast(s, to: Set.self)(d, Float(min(max(v, 0), 1))) == 0 else { throw C9Error("macOS did not change the brightness.") }
    }
    /// Main thread.
    static func name(_ d: CGDirectDisplayID) -> String {
        NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == d }?.localizedName ?? (CGDisplayIsBuiltin(d) != 0 ? "Built-in screen" : "Screen")
    }
}

private final class GMacBrightness: GMacBody {
    private var levels: [(id: CGDirectDisplayID, view: GMacLevel, name: NSTextField)] = [], screens: [GMacScreens.Screen] = []
    private let latest = GMacLatest()
    override init(_ args: [String: Any]) {
        super.init(args)
        latest.then = { [weak self] e in guard let self else { return }; if let e { self.tell((e as? C9Error)?.msg ?? e.localizedDescription) }; if !self.held { self.anew() } }
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    private var held: Bool { levels.contains { $0.view.slider.held } }
    override var every: Double? { 1 }
    override var corner: String { screens.count == 1 ? GMac.percent(levels.first.map { $0.view.slider.held ? $0.view.slider.value : screens[0].level } ?? 0) : "" }

    override func fetch() throws -> Any? {
        if let sample { return GMacBrightness.made(sample) }
        let l = GMacScreens.all()
        if l.isEmpty { throw C9Error("macOS can only change the brightness of the built-in screen and of Apple displays, and none of them is on.") }
        return l
    }
    override func show(_ f: Any?) {
        guard let l = f as? [GMacScreens.Screen], !held, !latest.busy else { return }
        if l.map(\.id) != levels.map(\.id) {
            levels.forEach { $0.view.removeFromSuperview(); $0.name.removeFromSuperview() }
            levels = l.map { s in
                let v = GMacLevel("Brightness"), n = islandLabel(12, .regular, 0.66)
                v.onMove = { [weak self] x, done in self?.moved(s.id, x, done) }
                n.stringValue = clean(sample == nil ? GMacScreens.name(s.id) : s.id == 1 ? "Built-in Retina Display" : "Studio Display", 80)
                add(v, n)
                return (s.id, v, n)
            }
        } else if l == screens, !fresh { return }          // nothing has changed, which is nearly always so
        screens = l
        for (s, v) in zip(l, levels) { v.view.set(s.level, "sun.max.fill", true) }
        settled()
    }
    private func moved(_ d: CGDirectDisplayID, _ v: Double, _ done: Bool) {
        guard let i = screens.firstIndex(where: { $0.id == d }) else { return }
        if halted() { if done { levels[i].view.set(screens[i].level, "sun.max.fill", true) }; return }
        screens[i].level = v
        onChange()
        if sample == nil { latest.run { try GMacScreens.set(d, v) } }
    }
    override func place(_ w: CGFloat) -> CGFloat {
        var y: CGFloat = 2
        for l in levels { l.view.frame = NSRect(x: 0, y: y, width: w, height: 34); y = l.name.put(0, y + 43, w) + 14 }
        return foot(levels.isEmpty ? 60 : y - 14, w)
    }
    override var said: String { zip(screens, levels).map { "\($0.1.name.stringValue): \(GMac.percent($0.0.level))" }.joined(separator: "\n") }
}

// MARK: - apps

/// Apps to open, for three widgets.
private enum GMacApps {
    struct App: Equatable { let name: String, url: URL; static func == (a: App, b: App) -> Bool { a.url == b.url } }

    /// Opens an app or brings it to the front, as a press on it in the Dock does. Away from the main thread.
    static func open(_ u: URL, front: Bool = true) throws {
        let name = u.deletingPathExtension().lastPathComponent
        guard FileManager.default.fileExists(atPath: u.path) else { throw C9Error("\(name) is no longer where it was.") }
        final class Box { var e: Error? }
        let c = NSWorkspace.OpenConfiguration(), done = DispatchSemaphore(value: 0), box = Box()
        c.activates = front
        NSWorkspace.shared.openApplication(at: u, configuration: c) { _, e in box.e = e; done.signal() }
        if done.wait(timeout: .now() + 20) == .success, let e = box.e { throw C9Error("\(name) could not be opened: \(e.localizedDescription)") }
    }
    /// Private apps, such as password managers, are not shown anywhere in Claude9.
    static func mayShow(_ u: URL) -> Bool { !MacApps.blocked(handling(bundle: Bundle(url: u)?.bundleIdentifier ?? "", name: u.deletingPathExtension().lastPathComponent)) }
    static func name(_ u: URL) -> String { clean((try? u.resourceValues(forKeys: [.localizedNameKey]).localizedName).map { $0.hasSuffix(".app") ? String($0.dropLast(4)) : $0 } ?? u.deletingPathExtension().lastPathComponent, 60) }
    /// What the person has put into the Dock, in its order.
    static func dock() -> [URL] {
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        let l = CFPreferencesCopyAppValue("persistent-apps" as CFString, "com.apple.dock" as CFString) as? [[String: Any]] ?? []
        return l.compactMap { i in
            guard let f = (i["tile-data"] as? [String: Any])?["file-data"] as? [String: Any], let s = f["_CFURLString"] as? String else { return nil }
            let u = s.hasPrefix("file:") ? URL(string: s) : URL(fileURLWithPath: s)
            return u.flatMap { $0.isFileURL && $0.pathExtension == "app" && FileManager.default.fileExists(atPath: $0.path) ? URL(fileURLWithPath: $0.path) : nil }
        }
    }
    static func open() -> [URL] { MacApps.running().compactMap(\.bundleURL).filter { $0.pathExtension == "app" }.map { URL(fileURLWithPath: $0.path) } }
}

/// Apps side by side, as in the Dock: a dot under those that are open, a number at the corner of those that have one.
private final class GMacGrid: NSView {
    struct Tile {
        var app: GMacApps.App, image: NSImage?; var open = false, badge = "", count: Int?, more = false
        /// The badge in words. Some apps put a dot or a word there.
        var news: String { badge.isEmpty ? "" : count != nil ? "\(badge) new" : badge.contains(where: \.isLetter) ? badge : "something new" }
    }
    private final class TileView: NSView, WidgetHand {
        let pic = NSImageView(), name = islandLabel(10.5, .medium, 0.66, lines: 2), badge = islandLabel(11.5, .bold), plate = NSView(), fill = CALayer(), dot = NSView()
        var action: () -> Void = {}, lead: CGFloat = 0, news = ""
        static let side: CGFloat = 52
        private var hot = false, down = false
        override var isFlipped: Bool { true }
        override init(frame: NSRect) {
            super.init(frame: frame)
            pic.imageScaling = .scaleProportionallyUpOrDown
            name.alignment = .center; badge.alignment = .center
            badge.font = CardLook.digits(11.5, .bold); badge.textColor = GMac.dark
            // A thin dark rim keeps it apart from the picture under it. (A layer's own border lets the fill shine out at its edge.)
            plate.wantsLayer = true; plate.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor; plate.layer?.cornerRadius = 11
            fill.backgroundColor = petAccent.cgColor; fill.cornerRadius = 9; plate.layer?.addSublayer(fill)
            dot.wantsLayer = true; dot.layer?.backgroundColor = petAccent.cgColor; dot.layer?.cornerRadius = 2
            for v in [pic, name, plate, badge, dot] as [NSView] { addSubview(v) }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func hitTest(_ p: NSPoint) -> NSView? { super.hitTest(p) == nil ? nil : self }
        override func layout() {
            super.layout()
            let side = TileView.side, x = (bounds.width - side) / 2, bw = max(CardLook.width(badge.stringValue, badge.font!) + 8, 22)
            pic.frame = NSRect(x: x, y: 0, width: side, height: side)
            dot.frame = NSRect(x: bounds.midX - 2, y: side + 1, width: 4, height: 4)
            name.frame = NSRect(x: 0, y: side + lead, width: bounds.width, height: bounds.height - side - lead)
            plate.frame = NSRect(x: min(x + side + 5 - bw / 2 - 4, bounds.width - bw), y: -3, width: bw, height: 22)
            badge.frame = NSRect(x: plate.frame.minX, y: plate.frame.minY + 3.5, width: bw, height: 16)
            CardLook.still { fill.frame = CGRect(x: 2, y: 2, width: bw - 4, height: 18) }
        }
        /// As in the Dock, the picture darkens while it is pressed.
        private func light() { pic.alphaValue = down ? 0.55 : 1; name.textColor = CardLook.white(hot ? 1 : 0.66) }
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
        override func mouseEntered(with e: NSEvent) { hot = true; light() }
        override func mouseExited(with e: NSEvent) { hot = false; light() }
        override func viewDidHide() { hot = false; down = false; light() }
        override func mouseDown(with e: NSEvent) { down = programBehind(e) != "Claude9"; light() }
        override func mouseDragged(with e: NSEvent) {}
        override func mouseUp(with e: NSEvent) { let go = down && bounds.contains(convert(e.locationInWindow, from: nil)); down = false; light(); if go { action() } }
        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityRole() -> NSAccessibility.Role? { .button }
        override func accessibilityLabel() -> String? { name.stringValue + (news.isEmpty ? "" : ", \(news)") + (dot.isHidden ? "" : ", open") }
        override func accessibilityPerformPress() -> Bool { guard !isHiddenOrHasHiddenAncestor else { return false }; action(); return true }
    }
    private var views: [TileView] = []
    private(set) var tiles: [Tile] = []
    var onPress: (GMacApps.App) -> Void = { _ in }
    override var isFlipped: Bool { true }

    func set(_ new: [Tile]) {
        while views.count > new.count { views.removeLast().removeFromSuperview() }
        for (i, t) in new.enumerated() {
            if i >= views.count { let v = TileView(frame: .zero); views.append(v); addSubview(v) }
            let v = views[i]
            if v.pic.image !== t.image { v.pic.image = t.image }
            v.name.stringValue = t.app.name; v.toolTip = t.app.name
            v.badge.stringValue = t.badge; v.badge.isHidden = t.badge.isEmpty; v.plate.isHidden = t.badge.isEmpty; v.news = t.news
            v.dot.isHidden = !t.open
            v.action = { [weak self] in self?.onPress(t.app) }
            v.needsLayout = true
        }
        tiles = new
    }
    /// It reaches a little over the text column at both sides, so that the pictures and not their names line up with it.
    /// `dots`: leaves room for them, even while none of the apps is open. Returns where it ends below.
    func fit(_ w: CGFloat, at top: CGFloat, dots: Bool) -> CGFloat {
        let one = (w + 12) / 4, lead: CGFloat = dots ? 7 : 2
        var y: CGFloat = 4
        for row in stride(from: 0, to: views.count, by: 4) {
            let l = views[row..<min(row + 4, views.count)], high = TileView.side + lead + (l.map { fitHeight($0.name, one) }.max() ?? 0)
            for (i, v) in l.enumerated() { v.lead = lead; v.frame = NSRect(x: CGFloat(i) * one, y: y, width: one, height: high); v.needsLayout = true }
            y += high + 12
        }
        frame = NSRect(x: -6, y: top - 4, width: w + 12, height: max(y - 12, 0))
        return views.isEmpty ? top : frame.maxY
    }
}

private final class GMacRunning: GMacBody {
    struct Item { var app: GMacApps.App, icon: NSImage?, share: Double }
    private let list = CardList()
    private var items: [Item] = [], all = false
    private lazy var most = number("apps", 8, 1...20)
    override init(_ args: [String: Any]) { super.init(args); add(list) }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var every: Double? { 3 }
    override var corner: String { items.isEmpty ? "" : "\(GMac.count(items.count)) open" }

    override func fetch() throws -> Any? {
        if let sample { return GMacRunning.made(sample) }
        var share: [String: Double] = [:]
        for a in GMacBusy.all() { share[a.name, default: 0] += a.share }
        let l = MacApps.running().compactMap { a -> Item? in
            guard let u = a.bundleURL else { return nil }
            let n = clean(a.localizedName ?? GMacApps.name(u), 60)
            return Item(app: .init(name: n, url: u), icon: GMac.icon(u), share: share[n] ?? 0)
        }
        if l.isEmpty { throw C9Error("No app is open.") }
        return l
    }
    override func show(_ f: Any?) {
        guard let new = f as? [Item] else { return }
        // Whole percents decide, or the calm ones would change places all the time.
        func order(_ i: Item) -> Int { GMac.whole(i.share) }
        var l = new.sorted { order($0) != order($1) ? order($0) > order($1) : $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending }
        if pointed {
            let was = items.map(\.app)
            l = was.compactMap { a in l.first { $0.app == a } } + l.filter { !was.contains($0.app) }
        }
        items = l
        draw()
        settled()
    }
    private func draw() {
        // One row for "more" is worth it only when it hides at least two.
        let n = all || items.count <= most + 1 ? items.count : most
        var rows = items.prefix(n).map { i in
            CardList.Row(image: i.icon, symbol: "app.fill", title: i.app.name, value: GMac.whole(i.share) > 0 ? GMac.percent(i.share) : nil, ink: GMac.whole(i.share) >= 10 ? petAccent : nil) { [weak self] in self?.press { try GMacApps.open(i.app.url) } }
        }
        if items.count > most + 1 { rows.append(.init(symbol: all ? "chevron.up" : "chevron.down", title: all ? "Fewer" : "\(GMac.count(items.count - n)) more", ink: CardLook.solid(0.52)) { [weak self] in self?.all.toggle(); self?.draw(); self?.onChange() }) }
        list.set(rows)
    }
    override func place(_ w: CGFloat) -> CGFloat {
        list.frame.origin = NSPoint(x: 0, y: -4)
        var h = list.fit(w)
        if fresh { let n = NSWorkspace.shared.runningApplications.lazy.filter { $0.activationPolicy == .regular }.count; h = CGFloat(n <= most + 1 ? n : most + 1) * 28 }
        return foot(max(h - 8, 0), w)
    }
    override var said: String { items.map { $0.app.name + (GMac.whole($0.share) > 0 ? ": \(GMac.percent($0.share))" : "") }.joined(separator: "\n") }
}

private final class GMacFlag {
    private let lock = NSLock()
    private var v = false
    var on: Bool { get { lock.lock(); defer { lock.unlock() }; return v } set { lock.lock(); v = newValue; lock.unlock() } }
}

private final class GMacLauncher: GMacBody {
    struct Found { var tiles: [GMacGrid.Tile], installed: [GMacApps.App]? }
    private let grid = GMacGrid(), empty = islandLabel(12.5, .regular, 0.66, lines: 3)
    private let field = CardField("Search apps"), lens = Glyph(), list = CardList(), bar = NSView(), count = islandLabel(11.5, .regular, 0.52)
    private lazy var choose = IslandButton("Choose apps", symbol: "checklist") { [weak self] in self?.turn(true) }
    private lazy var done = IslandButton("Done", look: .accent) { [weak self] in self?.turn(false) }
    private var tiles: [GMacGrid.Tile] = [], installed: [GMacApps.App] = [], found: [GMacApps.App] = [], chosen: [GMacApps.App] = []
    private var first = 0, turned: CGFloat = 0
    /// Set here on the main thread, read by the look in the background.
    private let mode = GMacFlag()
    private var choosing: Bool { get { mode.on } set { mode.on = newValue } }
    private static let most = 12, rows = 7
    /// Only for this card: what Claude or the person asked for by name.
    private let asked: [String]
    override init(_ args: [String: Any]) {
        let l = args["apps"] as? [Any] ?? (args["apps"] as? String)?.components(separatedBy: ",") ?? []
        asked = l.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        super.init(args)
        lens.set("magnifyingglass", 12, .semibold, CardLook.solid(0.52))
        bar.wantsLayer = true; bar.layer?.backgroundColor = CardLook.white(0.22).cgColor; bar.layer?.cornerRadius = 1.5
        count.alignment = .right
        grid.onPress = { [weak self] a in self?.press { try GMacApps.open(a.url) } }
        field.onEdit = { [weak self] _ in self?.search() }
        field.onReturn = { [weak self] _ in if let self, let a = self.found.first { self.pick(a) } }
        field.staysOpen = true
        add(grid, empty, choose, lens, field, list, bar, count, done)
        if sample == "choose" { choosing = true }
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var every: Double? { choosing ? nil : 4 }

    override func fetch() throws -> Any? {
        if let sample { return GMacLauncher.made(choosing ? "choose" : sample) }
        let running = GMacApps.open(), open = Set(running.map(\.path))
        var l: [URL]
        if !asked.isEmpty { l = asked.compactMap { try? MacApps.find($0) } }
        else if let kept = GalleryStore.load("launcher", [String].self) { l = kept.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) } }
        else { l = GMacApps.dock() + running }
        var seen = Set<String>()
        l = l.filter { seen.insert($0.path).inserted && GMacApps.mayShow($0) }
        let tiles = l.prefix(GMacLauncher.most).map { GMacGrid.Tile(app: .init(name: GMacApps.name($0), url: $0), image: GMac.icon($0), open: open.contains($0.path)) }
        guard choosing else { return Found(tiles: tiles, installed: nil) }
        let all = MacApps.installed().map { GMacApps.App(name: GMacApps.name($0.url), url: URL(fileURLWithPath: $0.url.path)) }
        all.forEach { _ = GMac.icon($0.url) }
        return Found(tiles: tiles, installed: all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
    }
    override func show(_ f: Any?) {
        guard let f = f as? Found else { return }
        tiles = f.tiles; grid.set(tiles)
        empty.stringValue = tiles.isEmpty ? asked.isEmpty ? "No apps are chosen yet." : "None of these apps is on this Mac." : ""
        if choosing, let all = f.installed { if installed.isEmpty { chosen = tiles.map(\.app) }; installed = all; search() }
        settled()
    }
    private func turn(_ on: Bool) {
        if on, halted() { return }
        choosing = on
        field.stringValue = ""; installed = []; chosen = []
        search()
        if !on { CardKeys.release(window) }
        tell(nil)
        anew()          // the rhythm is another one now
        onChange()
    }
    private func search() {
        let q = field.stringValue.trimmingCharacters(in: .whitespaces)
        // Those that are chosen stand first, as long as nothing is looked for.
        found = q.isEmpty ? chosen + installed.filter { !chosen.contains($0) } : installed.filter { $0.name.localizedStandardContains(q) }
        first = 0
        draw()
    }
    /// The rows from `first` on. A press only changes its own mark: the order stays, so that the next press finds its row.
    private func draw() {
        first = min(first, max(found.count - GMacLauncher.rows, 0))
        list.set(found[first..<min(first + GMacLauncher.rows, found.count)].map { a in
            let on = chosen.contains(a)
            return .init(image: GMac.icon(a.url), symbol: "app.fill", title: a.name, value: on ? "✓" : nil, ink: on ? petAccent : nil) { [weak self] in self?.pick(a) }
        })
        count.stringValue = !found.isEmpty ? "\(GMac.count(chosen.count)) of \(GMac.count(GMacLauncher.most)) chosen" : installed.isEmpty ? "Looking for apps…" : "No app has this name"
        onChange()
    }
    private func pick(_ a: GMacApps.App) {
        tell(nil)
        if let i = chosen.firstIndex(of: a) { chosen.remove(at: i) }
        else if chosen.count < GMacLauncher.most { chosen.append(a) }
        else { tell("There is room for \(GMac.count(GMacLauncher.most)) apps. Take one away first."); return }
        GalleryStore.save("launcher", chosen.map(\.url.path))
        draw()
    }
    override func wheel(_ e: NSEvent) {
        guard choosing, found.count > GMacLauncher.rows else { return }
        turned -= e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 14)
        let step = Int(turned / 28)
        guard step != 0 else { return }
        turned -= CGFloat(step) * 28
        let to = min(max(first + step, 0), found.count - GMacLauncher.rows)
        if to != first { first = to; draw() }
    }
    override func place(_ w: CGFloat) -> CGFloat {
        for v in [grid, choose] as [NSView] { v.isHidden = choosing }
        for v in [lens, field, list, count, done] as [NSView] { v.isHidden = !choosing }
        empty.isHidden = choosing || empty.stringValue.isEmpty
        bar.isHidden = !choosing || found.count <= GMacLauncher.rows
        guard choosing else {
            var y = grid.fit(w, at: 0, dots: true)
            if fresh { let n = asked.isEmpty ? GalleryStore.load("launcher", [String].self)?.count ?? GMacLauncher.most : asked.count; y = CGFloat((min(n, GMacLauncher.most) + 3) / 4) * 86 - 12 }
            if !empty.isHidden { y = empty.put(0, 0, w) }
            choose.isHidden = !asked.isEmpty
            if choose.isHidden { return foot(y, w) }
            choose.frame = NSRect(x: 0, y: y + 14, width: choose.width, height: 28)
            return foot(y + 42, w)
        }
        lens.frame = NSRect(x: -1, y: 2, width: 18, height: 18)
        field.frame = NSRect(x: 23, y: 1, width: w - 23, height: 20)
        list.frame.origin = NSPoint(x: 0, y: 30)
        _ = list.fit(w - 8)
        let high = CGFloat(GMacLauncher.rows) * 28, part = CGFloat(GMacLauncher.rows) / CGFloat(max(found.count, 1))
        if !bar.isHidden {
            let h = max(high * part, 24)
            bar.frame = NSRect(x: w + 5, y: 30 + (high - h) * CGFloat(first) / CGFloat(found.count - GMacLauncher.rows), width: 3, height: h)
        }
        done.frame = NSRect(x: 0, y: 30 + high + 12, width: done.width, height: 28)
        count.put(done.width + 12, 30 + high + 18.5, w - done.width - 12)
        return foot(30 + high + 40, w)
    }
    override var said: String { choosing ? "Choosing: " + chosen.map(\.name).joined(separator: ", ") : tiles.isEmpty ? empty.stringValue : tiles.map { $0.app.name + ($0.open ? " (open)" : "") }.joined(separator: "\n") }
}

// MARK: - badges

private final class GMacBadges: GMacBody {
    struct Found { var allowed: Bool, tiles: [GMacGrid.Tile] }
    private let number = GMac.number(32), of = islandLabel(12.5, .regular, 0.66), sign = GMacSign(), head = islandLabel(17, .semibold), words = islandLabel(12.5, .regular, 0.66, lines: 4), grid = GMacGrid()
    // The only place that makes macOS ask, and only after a press.
    private lazy var allow: IslandButton = {
        let b = IslandButton("Allow…", symbol: "hand.raised.fill", look: .accent) { [weak self] in
            guard let self, !self.halted(), self.sample == nil else { return }
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        b.personOnly = true
        return b
    }()
    private var found = Found(allowed: true, tiles: [])
    override init(_ args: [String: Any]) {
        super.init(args)
        grid.onPress = { [weak self] a in self?.press { try GMacApps.open(a.url) } }
        sign.set("checkmark.circle.fill", 32, CardLook.green); head.stringValue = "Nothing new"
        add(number, of, sign, head, words, grid, allow)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var every: Double? { 4 }

    override func fetch() throws -> Any? {
        if let sample { return GMacBadges.made(sample) }
        guard axTrusted() else { return Found(allowed: false, tiles: []) }
        return Found(allowed: true, tiles: GMacBadges.read())
    }
    /// The Dock tells screen readers what stands in the red circles.
    static func read() -> [GMacGrid.Tile] {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return [] }
        var out: [GMacGrid.Tile] = []
        for part in axAttr(appElement(dock.processIdentifier), "AXChildren") as? [AXUIElement] ?? [] {
            for item in axAttr(part, "AXChildren") as? [AXUIElement] ?? [] {
                var v: CFArray?
                guard AXUIElementCopyMultipleAttributeValues(item, ["AXSubrole", "AXURL", "AXStatusLabel"] as CFArray, [], &v) == .success, let l = v as? [Any], l.count == 3,
                      l[0] as? String == "AXApplicationDockItem", let s = l[2] as? String, !s.isEmpty, let u = l[1] as? URL, u.isFileURL, GMacApps.mayShow(u), !KeptOut.has(Bundle(url: u)?.bundleIdentifier ?? "") else { continue }
                out.append(tile(.init(name: GMacApps.name(u), url: URL(fileURLWithPath: u.path)), GMac.icon(u), s))
            }
        }
        return out
    }
    static func tile(_ a: GMacApps.App, _ image: NSImage?, _ text: String) -> GMacGrid.Tile {
        let c = count(text), long = text.count > 6
        return .init(app: a, image: image, badge: c.flatMap { long ? $0.n.formatted(.number.notation(.compactName).locale(GMac.here)) + ($0.more ? "+" : "") : nil } ?? clean(text, 6), count: c?.n, more: c?.more ?? false)
    }
    /// The number in a badge: "12", "1,204" or "1.204", "١٢"; "99+" is at least 99. nil: a dot or a word.
    static func count(_ s: String) -> (n: Int, more: Bool)? {
        let t = String(s.trimmingCharacters(in: .whitespacesAndNewlines).map { c in c.wholeNumberValue.flatMap { (0...9).contains($0) ? Character(String($0)) : nil } ?? c })
        guard t.range(of: "^([0-9]+|[0-9]{1,3}([,.'’٬\\s][0-9]{2,3})*[,.'’٬\\s][0-9]{3})\\+?$", options: .regularExpression) != nil else { return nil }
        return (min(Int(t.filter(\.isNumber)) ?? .max, 999_999_999), t.hasSuffix("+"))
    }
    override func show(_ f: Any?) {
        guard let f = f as? Found else { return }
        found = f
        let counts = f.tiles.compactMap(\.count), n = f.tiles.count
        if n > 0 {
            // Some apps show a dot or a word there instead of a number.
            number.count(to: GMac.count(counts.isEmpty ? n : counts.reduce(0, +)) + (f.tiles.contains(where: \.more) ? "+" : ""))
            of.stringValue = counts.isEmpty ? n == 1 ? "app has something new" : "apps have something new" : n == 1 ? "new in one app" : "new in \(GMac.count(n)) apps"
        }
        words.stringValue = !f.allowed ? "macOS lets only apps with the Accessibility permission read the numbers in the Dock." : n == 0 ? "No app in the Dock shows a number." : ""
        grid.set(Array(f.tiles.prefix(12)))
        settled()
    }
    override func place(_ w: CGFloat) -> CGFloat {
        let has = !found.tiles.isEmpty
        number.isHidden = !has; of.isHidden = !has; grid.isHidden = !has; words.isHidden = has; allow.isHidden = found.allowed
        sign.isHidden = has || !found.allowed; head.isHidden = sign.isHidden
        if fresh { for v in subviews { v.isHidden = true }; return 40 }
        if !sign.isHidden {
            sign.frame = NSRect(x: -2, y: 0, width: 40, height: 40)
            return foot(max(words.put(50, head.put(50, 0, w - 50) + 1, w - 50), 40), w)
        }
        guard has else {
            let y = words.put(0, 0, w)
            allow.frame = NSRect(x: 0, y: y + 14, width: allow.width, height: 28)
            return foot(y + 42, w)
        }
        number.frame = NSRect(x: -2, y: -5, width: number.width + 6, height: 40)
        of.put(number.width + 6, 14, w - number.width - 6)
        return foot(grid.fit(w, at: 50, dots: false), w)
    }
    override var said: String { found.tiles.isEmpty ? (found.allowed ? "\(head.stringValue). " : "") + words.stringValue : "\(number.goal) \(of.stringValue)\n" + found.tiles.map { "\($0.app.name): \($0.count == nil ? $0.news : $0.badge)" }.joined(separator: "\n") }
}

// MARK: - switches

/// Desktop icons without touching the Finder: the same setting as in System Settings › Desktop & Dock › Show Items.
/// macOS follows it by itself. While Stage Manager is on, another one counts.
private enum GMacDesktop {
    private static let place = "com.apple.WindowManager" as CFString
    private static func on(_ k: String) -> Bool { (CFPreferencesCopyAppValue(k as CFString, place) as? NSNumber)?.boolValue ?? false }
    private static var key: String { on("GloballyEnabled") ? "HideDesktop" : "StandardHideDesktopIcons" }
    static var hidden: Bool { CFPreferencesAppSynchronize(place); return on(key) }
    static func hide(_ yes: Bool) throws {
        CFPreferencesSetAppValue(key as CFString, yes as CFBoolean, place)
        guard CFPreferencesAppSynchronize(place), hidden == yes else { throw C9Error("macOS did not change the desktop icons.") }
    }
}

private final class GMacSwitches: GMacBody {
    enum Kind: Int, CaseIterable { case dark, awake, mute, icons }
    struct Found: Equatable { var on: [Bool?], awake: Date?, wifi: Wifi }      // nil: cannot be changed right now
    enum Wifi: Equatable { case absent, off, on(String) }
    private let discs: [GMacDisc], list = CardList()
    private var found: Found?
    private lazy var minutes = number("minutes", 180, 1...1440)
    override init(_ args: [String: Any]) {
        discs = [("moon.fill", "Dark mode"), ("cup.and.saucer.fill", "Stay awake"), ("speaker.slash.fill", "Mute"), ("eye.slash.fill", "Hide icons")].map { GMacDisc($0.0, $0.1, 19, isSwitch: true, side: 52) }
        super.init(args)
        discs[1].toolTip = "Keeps the Mac and its screen from going to sleep"; discs[3].toolTip = "Hides the icons on the desktop"
        for (k, d) in zip(Kind.allCases, discs) { d.action = { [weak self] in self?.turn(k) }; add(d) }
        add(list)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var every: Double? { 3 }

    override func fetch() throws -> Any? {
        if let sample { return GMacSwitches.made(sample) }
        let w = MacNet.wifi(), awake = MacPower.awakeUntil
        return Found(on: [MacDisplay.dark, awake != nil, GMacSound.canMute ? MacSound.muted() : nil, GMacDesktop.hidden], awake: awake, wifi: w.map { $0.on ? .on($0.connected ? "Connected" : "Not connected") : .off } ?? .absent)
    }
    private func turn(_ k: Kind) {
        let d = discs[k.rawValue], on = !d.on, minutes = minutes
        if halted() { return }
        d.on = on; d.state = on ? "On" : "Off"
        // Each in a line of its own: while macOS asks about the first, the others go on working.
        press("\(k)") {
            switch k {
            case .dark: _ = try MacScript.run("dark", [on ? "on" : "off"], app: "com.apple.systemevents", MacCall { false })
            case .awake: if on { try MacPower.keepAwake(minutes: Double(minutes)) } else { MacPower.letSleep() }
            case .mute: try GMacSound.mute(on)
            case .icons: try GMacDesktop.hide(on)
            }
        }
    }
    override func show(_ f: Any?) {
        guard let f = f as? Found else { return }
        found = f
        for k in Kind.allCases where !pending("\(k)") {
            let on = f.on[k.rawValue] ?? false, until = k == .awake ? f.awake : nil
            discs[k.rawValue].on = on
            discs[k.rawValue].state = until.map { "until \(GMac.clock($0))" } ?? (on ? "On" : "Off")
        }
        let settings: () -> Void = { [weak self] in self?.settings("com.apple.wifi-settings-extension") }
        switch f.wifi {
        case .absent: list.set([])
        case .off: list.set([.init(symbol: "wifi.slash", title: "Wi-Fi settings", value: "Off", action: settings)])
        case .on(let s): list.set([.init(symbol: "wifi", title: "Wi-Fi settings", value: s, action: settings)])
        }
        settled()
    }
    override func place(_ w: CGFloat) -> CGFloat {
        let here = discs.indices.filter { found?.on[$0] != nil }
        for i in discs.indices { discs[i].isHidden = !here.contains(i) }
        let one = (w + 12) / CGFloat(max(here.count, 1))
        for (n, i) in here.enumerated() { discs[i].frame = NSRect(x: -6 + CGFloat(n) * one, y: 2, width: one, height: 88) }
        list.isHidden = list.rows.isEmpty
        if list.isHidden { return foot(fresh ? 126 : 90, w) }
        list.frame.origin = NSPoint(x: 0, y: 100)
        return foot(98 + list.fit(w), w)
    }
    override var said: String {
        let l = discs.indices.filter { found?.on[$0] != nil }.map { "\(discs[$0].name): \(discs[$0].state.prefix(1).lowercased() + discs[$0].state.dropFirst())" }
        return (l + list.rows.map { "Wi-Fi: \($0.value?.lowercased() ?? "")" }).joined(separator: "\n")
    }
}

// MARK: - how is my Mac?

private final class GMacHealth: GMacBody {
    struct Facts {
        var disk: MacLoad.Storage?, memory: MacLoad.Memory?, battery: MacPower.Battery?, health: GMacWear.Wear?
        var load: Double?, hot = false, hard: (name: String, minutes: Int)? = nil, uptime: Double
    }
    enum State: Int { case fine, look, bad }
    struct Fact { var symbol: String, title: String, value: String, state = State.fine, sentence = "", advice = "" }
    private let sign = GMacSign(), head = islandLabel(17, .semibold, 1, lines: 3), sub = islandLabel(12.5, .regular, 0.66, lines: 4), list = CardList()
    private lazy var button = IslandButton("Storage settings", symbol: "gearshape.fill") { [weak self] in self?.settings("com.apple.settings.Storage") }
    private var full = false
    override init(_ args: [String: Any]) { super.init(args); add(sign, head, sub, list, button) }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var every: Double? { 6 }

    override func fetch() throws -> Any? {
        if let sample { return GMacHealth.made(sample) }
        let load = GMacBusy.both()?.load
        let battery = MacPower.battery()
        return Facts(disk: MacLoad.storage(), memory: MacLoad.memory(), battery: battery, health: battery == nil ? nil : GMacWear.look(), load: load, hot: GMac.hot, hard: GMacBusy.hard(), uptime: MacLoad.uptime())
    }
    /// What the facts mean. What is worth a look stands first, the worst at the top.
    static func judge(_ f: Facts) -> [Fact] {
        var l: [Fact] = []
        if let d = f.disk {
            let state: State = GMacStorage.bad(d) ? .bad : GMacStorage.short(d) ? .look : .fine
            l.append(.init(symbol: "internaldrive.fill", title: "Storage", value: "\(GMac.size(Double(d.free))) free", state: state, sentence: state == .bad ? "Your disk is almost full" : "Your disk is nearly full", advice: "Empty the Trash, or move large files to another disk."))
        }
        if let m = f.memory {
            l.append(.init(symbol: "memorychip.fill", title: "Memory", value: m.pressure == "high" ? "Very tight" : m.pressure == "normal" ? "Enough" : "A little tight", state: m.pressure == "high" ? .bad : .fine,
                           sentence: "Memory is very tight", advice: "Quit apps you are not using, the largest first."))
        }
        if let b = f.battery {
            let low = !b.plugged && b.percent <= 20, worn = f.health?.service == true || (f.health?.percent ?? 100) < 80, part = GMac.percent(Double(b.percent) / 100)
            l.append(.init(symbol: b.charging ? "battery.100percent.bolt" : "battery.75percent", title: "Battery", value: part + (f.health?.percent.map { ", health \(GMac.percent(Double($0) / 100))" } ?? ""), state: low ? b.percent <= 10 ? .bad : .look : worn ? .look : .fine,
                           sentence: low ? "The battery is nearly empty" : "The battery has aged", advice: low ? "Connect the Mac to power soon." : f.health?.service == true ? "macOS recommends a service. Apple can replace it." : "It holds clearly less than when it was new. Apple can replace it."))
        }
        if let h = f.hard {
            l.append(.init(symbol: "cpu.fill", title: h.name, value: "Busy for \(GMac.span(minutes: h.minutes))", state: .look, sentence: "\(h.name) is working hard", advice: "It has kept a processor core busy for most of that time. If that surprises you, quit it."))
        } else if let p = f.load {
            l.append(.init(symbol: "cpu.fill", title: "Processor", value: GMac.percent(p)))
        }
        if f.hot { l.append(.init(symbol: "thermometer.high", title: "Temperature", value: "Hot", state: .bad, sentence: "Your Mac is hot and has slowed down", advice: "Give it air, and quit what works hard.")) }
        let cal = Calendar.current, days = max(cal.dateComponents([.day], from: cal.startOfDay(for: Date().addingTimeInterval(-f.uptime)), to: cal.startOfDay(for: Date())).day ?? 0, 0)
        l.append(.init(symbol: "clock.arrow.circlepath", title: "Last restart", value: days == 0 ? "Today" : days == 1 ? "Yesterday" : "\(GMac.days(days)) ago", state: days >= 21 ? .look : .fine,
                       sentence: "It has been \(GMac.days(days)) since the last restart", advice: "A restart clears up what has piled up since, and lets updates finish."))
        return l.enumerated().sorted { $0.element.state.rawValue != $1.element.state.rawValue ? $0.element.state.rawValue > $1.element.state.rawValue : $0.offset < $1.offset }.map(\.element)
    }
    override func show(_ f: Any?) {
        guard let f = f as? Facts else { return }
        let l = GMacHealth.judge(f), odd = l.filter { $0.state != .fine }, worst = odd.first?.state ?? .fine
        func ink(_ s: State) -> NSColor { s == .fine ? CardLook.green : s == .look ? petAccent : CardLook.red }
        sign.set(worst == .fine ? "checkmark.circle.fill" : "exclamationmark.circle.fill", 32, ink(worst))
        let words = ["", "", "Two", "Three", "Four", "Five", "Six"]
        CardLook.words(head, odd.isEmpty ? "Your Mac is doing well" : odd.count == 1 ? odd[0].sentence : "\(words[min(odd.count, 6)]) things are worth a look", !fresh)
        CardLook.words(sub, odd.first?.advice ?? "Nothing needs your attention.", !fresh)
        list.set(l.map { .init(symbol: $0.symbol, title: $0.title, value: $0.value, ink: $0.state == .fine ? nil : ink($0.state)) })
        full = f.disk.map(GMacStorage.short) ?? false
        settled()
    }
    override func place(_ w: CGFloat) -> CGFloat {
        let x: CGFloat = 50, h = fitHeight(head, w - x + 4) + 2 + fitHeight(sub, w - x + 4)
        sign.frame = NSRect(x: -2, y: 0, width: 40, height: 40)
        let y = max(sub.put(x, head.put(x, max((40 - h) / 2, 0), w - x) + 2, w - x), 40)
        list.frame.origin = NSPoint(x: 0, y: y + 12)
        let b = y + 12 + list.fit(w)
        button.isHidden = !full
        if fresh { return 40 + 12 + 5 * 28 - 4 }
        guard full else { return foot(b - 4, w) }
        button.frame = NSRect(x: 0, y: b + 10, width: button.width, height: 28)
        return foot(b + 38, w)
    }
    override var said: String { (["\(head.stringValue). \(sub.stringValue)"] + list.rows.map { "\($0.title): \($0.value ?? "")" }).joined(separator: "\n") }
}

// MARK: - made-up states, for tests and pictures only

private extension GMacBattery {
    static func made(_ s: String) -> Found {
        let buds = GMacGadget(name: "AirPods Pro", kind: "Headphones", detail: "Left \(GMac.percent(0.84)), right \(GMac.percent(0.79)), case \(GMac.percent(0.51))", percent: 79), keys = GMacGadget(name: "Magic Keyboard", kind: "", detail: nil, percent: 12)
        switch s {
        case "charging": return Found(cell: .init(percent: 64, charging: true, plugged: true, minutesLeft: nil, minutesToFull: 48), health: .init(cycles: 214, percent: 92), others: [buds])
        case "full": return Found(cell: .init(percent: 100, charging: false, plugged: true, minutesLeft: nil, minutesToFull: nil), health: .init(cycles: 1012, percent: 78, service: true))
        case "held": return Found(cell: .init(percent: 80, charging: false, plugged: true, minutesLeft: nil, minutesToFull: nil), health: .init(cycles: 98, percent: nil))
        case "low": return Found(cell: .init(percent: 9, charging: false, plugged: false, minutesLeft: 21, minutesToFull: nil), health: .init(cycles: 214, percent: 92), saving: true)
        case "unknown": return Found(cell: .init(percent: 57, charging: false, plugged: false, minutesLeft: nil, minutesToFull: nil), health: nil)
        case "desk": return Found(cell: nil, health: nil, others: [keys, GMacGadget(name: "Magic Trackpad", kind: "", detail: nil, percent: 66), GMacGadget(name: "Die sehr lange Maus von Karl-Heinz im Arbeitszimmer", kind: "Mouse", detail: nil, percent: 100)])
        default: return Found(cell: .init(percent: 82, charging: false, plugged: false, minutesLeft: 384, minutesToFull: nil), health: .init(cycles: 214, percent: 92), others: [buds, keys])
        }
    }
}
private func madeApps(_ photos: Double = 0.07) -> [GMacBusy.App] {
    func a(_ n: String, _ p: String, _ s: Double, _ m: Double) -> GMacBusy.App { .init(name: n, icon: p.isEmpty ? nil : GMac.icon(URL(fileURLWithPath: p)), share: s, memory: UInt64(m * 1_073_741_824)) }
    return [a("Safari", "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app", 0.14, 2.9), a("Photos", "/System/Applications/Photos.app", photos, 1.4), a("Mail", "/System/Applications/Mail.app", 0.02, 0.62),
            a("node", "", 0.012, 0.21), a("Music", "/System/Applications/Music.app", 0.004, 0.35), a("Notes", "/System/Applications/Notes.app", 0, 0.18)]
}
private extension GMacProcessor {
    static func made(_ s: String) -> Found {
        let hard = s == "hard", base = hard ? 0.7 : 0.18
        let wave: [Double] = (0..<30).map { (i: Int) -> Double in
            let swing = 0.08 * sin(Double(i) / 3), grain = 0.05 * Double((i * 37) % 11) / 11, jump = i == 14 ? 0.3 : i == 15 ? 0.2 : 0
            return base + swing + grain + (hard ? jump / 2 : jump)
        }
        return Found(hard ? 0.93 : 0.28, madeApps(hard ? 0.66 : 0.07), hot: hard, past: wave)
    }
}
private extension GMacMemory {
    static func made(_ s: String) -> Found {
        let g = 1_073_741_824.0
        func m(_ u: Double, _ sw: Double, _ p: String) -> MacLoad.Memory { .init(used: UInt64(u * g), total: UInt64(24 * g), swap: UInt64(sw * g), pressure: p) }
        return Found(memory: s == "high" ? m(23.4, 11.2, "high") : s == "raised" ? m(21, 3.4, "raised") : m(15.6, 0, "normal"), apps: madeApps().sorted { $0.memory > $1.memory })
    }
}
private extension GMacStorage {
    static func made(_ s: String) -> Found {
        if s == "bad" { return Found(main: .init(name: "Macintosh HD", free: 3_140_000_000, total: 494_384_795_648), others: []) }
        if s == "short" { return Found(main: .init(name: "Macintosh HD", free: 11_800_000_000, total: 494_384_795_648), others: []) }
        return Found(main: .init(name: "Macintosh HD", free: 212_000_000_000, total: 494_384_795_648), others: s == "alone" ? [] : [.init(name: "Backup", free: 1_240_000_000_000, total: 2_000_000_000_000), .init(name: "Fotos und Filme aus der ganzen Familie", free: 48_000_000_000, total: 512_000_000_000)])
    }
}
private extension GMacNetwork {
    static func made(_ s: String) -> Found {
        if s == "off" { return Found(down: 0, up: 0, online: false, past: [[Double]](repeating: [0, 0], count: 59)) }
        let idle = s == "idle"
        let past: [[Double]] = (0..<59).map { (i: Int) -> [Double] in
            let t = Double(i), grain = Double((i * 37) % 11) / 11
            if idle { return [5_000 * grain, 1_800 * Double((i * 53) % 7) / 7] }
            let load: Double = i < 18 ? 220_000 + 90_000 * sin(t) : 17_500_000 * (1 - exp((17 - t) / 5)) + 1_900_000 * sin(t / 2.1) + 1_200_000 * grain
            return [max(load, 0), 900_000 + 520_000 * sin(t / 4) + 300_000 * grain]
        }
        return idle ? Found(down: 3_100, up: 900, online: true, past: past) : Found(down: 18_640_000, up: 1_320_000, online: true, past: past)
    }
}
private extension GMacWifi {
    static func made(_ s: String) -> Found {
        switch s {
        case "off": return Found(wifi: .init(on: false, connected: false, name: nil, bars: 0, megabits: 0), address: nil, cable: true)
        case "none": return Found(wifi: .init(on: true, connected: false, name: nil, bars: 0, megabits: 0), address: nil)
        case "weak": return Found(wifi: .init(on: true, connected: true, name: "Familie Schneider-Wiesengrund 5 GHz Gäste", bars: 1, megabits: 54), address: "192.168.178.142")
        default: return Found(wifi: .init(on: true, connected: true, name: nil, bars: 3, megabits: 1200), address: "192.168.1.23")
        }
    }
}
private extension GMacBluetooth {
    static func made(_ s: String) throws -> Found {
        if s == "off" { return Found(on: false, list: []) }
        if s == "none" { return Found(on: true, list: []) }
        let b = try GMacBlue.read(Data("""
        {"SPBluetoothDataType":[{"controller_properties":{"controller_state":"attrib_on"},"device_connected":[
          {"AirPods Pro":{"device_minorType":"Headphones","device_batteryLevelCase":"51%","device_batteryLevelLeft":"84%","device_batteryLevelRight":"79%"}},
          {"Magic Mouse":{"device_minorType":"Mouse","device_batteryLevelMain":"9%"}},
          {"Tastatur im Arbeitszimmer von Annemarie":{"device_minorType":"Keyboard","device_batteryLevelMain":"100%"}},
          {"Kitchen":{"device_minorType":"Speaker"}}]}]}
        """.utf8))
        return Found(on: b.on, list: b.list)
    }
}
private extension GMacNowPlaying {
    static func made(_ s: String) -> Found {
        func f(_ t: String, _ a: String, _ b: String, _ on: Bool, _ p: Double, _ l: Double, _ app: String = "Spotify") -> Found { Found(state: .init(track: .init(app: app, playing: on, title: t, artist: a, album: b, position: p, length: l), at: Date()), open: app) }
        switch s {
        case "none": return Found(state: nil, open: nil)
        case "open": return Found(state: nil, open: "Spotify")
        case "refused": return Found(state: nil, open: "Spotify", may: false)
        case "long": return f("Sinfonie Nr. 3 in d-Moll, erster Satz: Kräftig. Entschieden. (Aufnahme aus dem großen Saal, 1978)", "Orchester der erfundenen Philharmonie", "Gesammelte Werke", false, 1284, 4012, "Music")
        case "music": return f("Paper Boats", "The Invented Band", "Low Tide", true, 0, 0, "Music")
        case "japanese": return f("夜の電車", "架空の楽団", "静かな町", true, 12, 201)
        default: return f("Paper Boats", "The Invented Band", "Low Tide", true, 72, 225)
        }
    }
}
private extension GMacVolume {
    static func made(_ s: String) -> Found {
        Found(level: s == "low" ? 0.06 : s == "muted" ? 0.38 : 0.64, muted: s == "muted", device: .init(id: 1, name: s == "low" ? "Kopfhörer von Annemarie im Wohnzimmer oben links" : "MacBook Pro Speakers"), symbol: s == "low" ? "headphones" : GMac.symbol("macbook", "laptopcomputer"), mutes: s != "low")
    }
}
private extension GMacBrightness {
    static func made(_ s: String) -> [GMacScreens.Screen] { [.init(id: 1, level: s == "low" ? 0.04 : 0.72)] + (s == "two" ? [.init(id: 2, level: 0.35)] : []) }
}
private extension GMacOutput {
    static func made(_ s: String) -> [Item] {
        let l: [(String, UInt32)] = [("AirPods Pro", kAudioDeviceTransportTypeBluetooth), ("MacBook Pro Speakers", kAudioDeviceTransportTypeBuiltIn), ("Studio Display Speakers", kAudioDeviceTransportTypeThunderbolt), ("Living Room", kAudioDeviceTransportTypeAirPlay)]
        return (s == "one" ? [l[1]] : l).enumerated().map { i, d in Item(device: .init(id: UInt32(i + 1), name: d.0), symbol: GMacSound.symbol(d.0, d.1), on: i == 0) }
    }
}
private func madeApp(_ n: String, _ folder: String = "/System/Applications/") -> GMacApps.App { .init(name: n, url: URL(fileURLWithPath: folder + n + ".app")) }
private extension GMacRunning {
    static func made(_ s: String) -> [Item] {
        func i(_ n: String, _ share: Double) -> Item { let a = madeApp(n); return Item(app: a, icon: GMac.icon(a.url), share: share) }
        let l = [i("Photos", 0.21), i("Mail", 0.04), i("Music", 0.012), i("Notes", 0), i("Calendar", 0), i("Maps", 0), i("Preview", 0), i("Reminders", 0), i("Freeform", 0), i("Messages", 0), i("Stocks", 0)]
        return s == "few" ? Array(l.prefix(2)) : l
    }
}
private extension GMacLauncher {
    static func made(_ s: String) -> Found {
        let names = ["Mail", "Calendar", "Notes", "Reminders", "Photos", "Music", "Messages", "Maps", "System Settings", "Freeform", "App Store", "Preview"], open: Set = ["Mail", "Notes", "Music"]
        let t = names.prefix(s == "few" ? 3 : 12).map { n -> GMacGrid.Tile in let a = madeApp(n); return .init(app: a, image: GMac.icon(a.url), open: open.contains(n)) }
        return Found(tiles: s == "empty" ? [] : s == "choose" ? Array(t.prefix(5)) : t, installed: s == "choose" ? (names + ["Books", "Calculator", "Chess", "Clock", "Contacts", "Dictionary", "FaceTime", "Home", "News", "Podcasts", "Stocks", "Weather"]).sorted().map { madeApp($0) } : nil)
    }
}
private extension GMacBadges {
    static func made(_ s: String) -> Found {
        func t(_ n: String, _ b: String) -> GMacGrid.Tile { let a = madeApp(n); return tile(a, GMac.icon(a.url), b) }
        return Found(allowed: s != "refused", tiles: s == "none" || s == "refused" ? [] : s == "one" ? [t("Mail", "1,204")] : s == "large" ? [t("Mail", "123,456"), t("Messages", "99+"), t("Reminders", "Neu"), t("App Store", "7")] : s == "dots" ? [t("Messages", "•"), t("App Store", "•")] : [t("Mail", "12"), t("Messages", "3"), t("Reminders", "1"), t("App Store", "4"), t("System Settings", "1")])
    }
}
private extension GMacSwitches {
    static func made(_ s: String) -> Found {
        s == "less" ? Found(on: [true, false, nil, false], awake: nil, wifi: .off) : Found(on: [true, true, false, false], awake: Date().addingTimeInterval(10_020), wifi: .on("Connected"))
    }
}
private extension GMacHealth {
    static func made(_ s: String) -> Facts {
        let g = 1_073_741_824.0
        func m(_ u: Double, _ p: String) -> MacLoad.Memory { .init(used: UInt64(u * g), total: UInt64(24 * g), swap: 0, pressure: p) }
        var f = Facts(disk: .init(name: "Macintosh HD", free: 212_000_000_000, total: 494_384_795_648), memory: m(15.6, "normal"), battery: .init(percent: 82, charging: false, plugged: false, minutesLeft: 384, minutesToFull: nil), health: .init(cycles: 214, percent: 92), load: 0.14, uptime: 4.2 * 86_400)
        if s == "one" || s == "many" { f.disk = .init(name: "Macintosh HD", free: 21_400_000_000, total: 494_384_795_648) }
        if s == "many" { f.uptime = 34 * 86_400; f.hard = ("Der große Videoumwandler", 12); f.memory = m(23.6, "high"); f.hot = true; f.battery = .init(percent: 9, charging: false, plugged: false, minutesLeft: 20, minutesToFull: nil) }
        if s == "restart" { f.uptime = 34 * 86_400; f.battery = nil; f.health = nil }
        return f
    }
}
