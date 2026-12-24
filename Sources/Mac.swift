import AppKit
import ApplicationServices
import AudioToolbox
import AVFoundation
import Contacts
import CoreAudio
import CoreBluetooth
import CoreWLAN
import EventKit
import IOKit.ps
import IOKit.pwr_mgt
import NaturalLanguage
import PDFKit
import ScreenCaptureKit
import SQLite3
import SystemConfiguration
import UniformTypeIdentifiers
import Vision

// The direct bridge into macOS: what Claude9 can do through macOS's own interfaces, without clicking through an app.
//
// `Mac.actions` is the list Claude works with. An action says what it would do (`does`), so the app can ask the person
// first, and then does it (`run`). Nothing here asks the person or shows a panel. The plain functions behind the
// actions stand in one enum per subject (MacPower, MacLoad, MacSound ...): typed, cheap, and never the cause of a
// permission question, so widgets may call them as often as they like.
//
// There is no action that runs a script, a command line or a program that Claude wrote. Other apps are scripted only
// with the fixed texts in MacScript.all, and what Claude or the person says reaches them as arguments.

// MARK: - what an action is

struct MacAction {
    let name: String
    let use: String                                     // for Claude: one line of at most 110 characters
    let does: ([String: Any]) -> Effect
    let run: ([String: Any], _ cancelled: () -> Bool) throws -> MacResult
    let group: String
    let also: [String]                                  // other names it answers to
    let takes: [MacArg]
}

enum Effect: Equatable {
    case none, change, send(String), delete(String), pay(String), power(String)
    /// For Safety.gate: what would happen and why it is asked. nil: no question needed.
    var question: (action: String, risk: String)? {
        switch self {
        case .none, .change: return nil
        case .send(let s): return (s, "this reaches other people or cannot be taken back")
        case .delete(let s): return (s, "this removes something or loses what is not saved")
        case .pay(let s): return (s, "this spends money")
        case .power(let s): return (s, "this interrupts what is running on the Mac")
        }
    }
}

struct MacResult {
    var text: String
    var image: Data? = nil          // JPEG, for Claude to look at
    var file: URL? = nil
    var undo: (() throws -> Void)? = nil    // any thread; may take a moment; says why it does nothing
    var widget: [String: Any]? = nil
    init(_ text: String, image: Data? = nil, file: URL? = nil, widget: [String: Any]? = nil, undo: (() throws -> Void)? = nil) {
        self.text = text; self.image = image; self.file = file; self.undo = undo; self.widget = widget
    }
}

// MARK: - arguments

struct MacArg {
    enum Kind {
        case text(Int)                      // longest length
        case number(ClosedRange<Double>)
        case flag
        case choice([String])               // "left/links/l": the first word is the answer, the others are understood
        case date
        case list(Int)                      // most entries; a single text counts as a list of one
    }
    let name: String
    let kind: Kind
    var must = false
    var also: [String] = []
}

/// Arguments after the check: right names, right types.
struct MacArgs {
    fileprivate var v: [String: Any] = [:]
    func text(_ k: String) -> String? { v[k] as? String }
    func num(_ k: String) -> Double? { v[k] as? Double }
    func flag(_ k: String) -> Bool? { v[k] as? Bool }
    func date(_ k: String) -> MacTime.Moment? { v[k] as? MacTime.Moment }
    func list(_ k: String) -> [String] { v[k] as? [String] ?? [] }
    func has(_ k: String) -> Bool { v[k] != nil }
    var isEmpty: Bool { v.isEmpty }

    /// Letters and digits only, in lower case: "Dark Mode", "dark_mode" and "darkMode" are the same name.
    static func key(_ s: String) -> String { String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }) }

    static func check(_ raw: [String: Any], _ action: String, _ takes: [MacArg]) throws -> MacArgs {
        var out = MacArgs()
        let names = takes.isEmpty ? "\(action) takes no arguments." : "\(action) takes " + takes.map { $0.name + ($0.must ? " (needed)" : "") }.joined(separator: ", ") + "."
        for (k, value) in raw.sorted(by: { $0.key < $1.key }) {
            let q = key(k)
            guard let a = takes.first(where: { key($0.name) == q }) ?? takes.first(where: { $0.also.contains { key($0) == q } }) else {
                throw C9Error("\(action) has no argument “\(clean(k, 40))”. \(names)")
            }
            if value is NSNull { continue }
            if let s = value as? String, s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            if out.v[a.name] != nil { throw C9Error("\(action): “\(a.name)” was given twice.") }
            out.v[a.name] = try read(value, a, action)
        }
        for a in takes where a.must && out.v[a.name] == nil { throw C9Error("\(action) needs “\(a.name)”. \(names)") }
        return out
    }

    private static func isBool(_ v: Any) -> Bool { (v as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false }

    private static func read(_ v: Any, _ a: MacArg, _ action: String) throws -> Any {
        func bad(_ want: String) -> C9Error { C9Error("\(action): “\(a.name)” must be \(want).") }
        switch a.kind {
        case .text(let most):
            let s = (v as? String) ?? (isBool(v) ? nil : (v as? NSNumber)?.stringValue)
            guard let s else { throw bad("text") }
            guard s.count <= most else { throw bad("at most \(most) characters long; it has \(s.count)") }
            return s
        case .number(let r):
            var d = isBool(v) ? nil : (v as? NSNumber)?.doubleValue
            if let s = v as? String { d = Double(s.trimmingCharacters(in: CharacterSet(charactersIn: " %+"))) }
            let want = "a number from \(MacArgs.plain(r.lowerBound)) to \(MacArgs.plain(r.upperBound))"
            guard let d, d.isFinite, r.contains(d) else { throw bad(want) }
            return d
        case .flag:
            if isBool(v), let b = v as? Bool { return b }
            switch (v as? NSNumber)?.stringValue ?? key(v as? String ?? "") {
            case "true", "yes", "on", "1", "ja", "an": return true
            case "false", "no", "off", "0", "nein", "aus": return false
            default: throw bad("true or false")
            }
        case .choice(let all):
            var s = key(v as? String ?? "")
            if isBool(v), let b = v as? Bool { s = b ? "on" : "off" }
            for c in all {
                let words = c.components(separatedBy: "/")
                if words.contains(where: { key($0) == s }) { return words[0] }
            }
            throw bad("one of " + all.map { $0.components(separatedBy: "/")[0] }.joined(separator: ", "))
        case .date:
            guard let s = v as? String, let m = MacTime.parse(s) else { throw bad("a moment like “2026-12-24 15:00”, “tomorrow 9:30”, “friday” or “in 2 hours”") }
            return m
        case .list(let most):
            let l: [String]
            if let s = v as? String { l = [s] } else if let x = v as? [String] { l = x } else { throw bad("a list of texts") }
            let kept = l.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            guard !kept.isEmpty, kept.count <= most, kept.allSatisfy({ $0.count <= 4096 }) else { throw bad("a list of 1 to \(most) texts") }
            return kept
        }
    }
    static func plain(_ d: Double) -> String { d == d.rounded() && abs(d) < 1e15 ? String(Int(d)) : String(format: "%.1f", d) }
}

// MARK: - a call: stop, lock, cancel and waiting

/// Carries an answer from one thread to another. Read only after the semaphore that says it is there.
final class MacBox<T> { var v: T; init(_ v: T) { self.v = v } }

/// One running action. It lives on the thread that called run(). Work on other threads gets only a Token, never the
/// caller's own `cancelled`, which must not outlive the call.
final class MacCall {
    final class Token {
        private let lock = NSLock(); private var ended = false
        /// The caller gave up waiting: stop, and put away what was begun.
        var over: Bool { lock.lock(); defer { lock.unlock() }; return ended || Safety.shared.stopped }
        fileprivate func end() { lock.lock(); ended = true; lock.unlock() }
    }
    private var ask: (() -> Bool)?
    init(_ cancelled: @escaping () -> Bool) { ask = cancelled }
    fileprivate func end() { ask = nil }

    static func allowed() throws {
        if Safety.shared.stopped { throw C9Error(stopText) }
        if ScreenLock.blocked { throw C9Error(ScreenLock.refusal) }
    }
    func check() throws {
        try MacCall.allowed()
        if ask?() ?? true { throw C9Error("cancelled") }
    }
    /// Waits for `sem`, looking around twenty times a second. False: the time is up.
    func wait(_ sem: DispatchSemaphore, _ seconds: Double) throws -> Bool {
        let end = nowNs() + UInt64(seconds * 1e9)
        while sem.wait(timeout: .now() + 0.05) == .timedOut {
            try check()
            if nowNs() >= end { return false }
        }
        return true
    }
    func pause(_ seconds: Double) throws { _ = try wait(DispatchSemaphore(value: 0), seconds) }
    /// Before an app comes to the front: whoever is writing in Claude9's own field keeps the keyboard until the words are sent.
    func whileTheyWrite() throws {
        guard uiEnabled, !Thread.isMainThread else { return }
        let t0 = nowNs()
        while Island.writing {
            if msSince(t0) > 40_000 { throw C9Error("Not done: the user is writing in Claude9's own field right now, and this would have taken their keyboard away. What they write reaches you when they send it; go on then.") }
            try pause(0.03)
        }
    }
    /// Asks again every few milliseconds until it is true or the time is up.
    func until(_ seconds: Double, every ms: UInt32 = 20, _ test: () -> Bool) throws -> Bool {
        let end = nowNs() + UInt64(seconds * 1e9)
        while !test() {
            try check()
            if nowNs() >= end { return false }
            usleep(ms * 1000)
        }
        return true
    }
    /// Runs something that cannot be interrupted on another thread, so a stop or a cancel never has to wait for it.
    func work<T>(_ seconds: Double, _ what: String, on q: DispatchQueue = .global(qos: .userInitiated), _ job: @escaping (Token) throws -> T) throws -> T {
        let box = MacBox<Result<T, Error>?>(nil), token = Token(), sem = DispatchSemaphore(value: 0)
        q.async { box.v = Result { try job(token) }; sem.signal() }
        do {
            guard try wait(sem, seconds) else { throw C9Error("\(what) did not answer within \(MacArgs.plain(seconds)) seconds.") }
        } catch { token.end(); throw error }
        return try box.v!.get()
    }
    /// The same for what belongs on the main thread.
    func onMain<T>(_ job: @escaping () throws -> T) throws -> T {
        if Thread.isMainThread { return try job() }
        return try work(5, "Claude9 itself", on: .main) { t in if t.over { throw C9Error("cancelled") }; return try job() }
    }
}

// MARK: - private interfaces, looked up by name

enum MacPrivate {
    private static let lock = NSLock()
    private static var found: [String: UnsafeMutableRawPointer] = [:]
    /// nil when this macOS does not have it: then the action says so instead of ending the app.
    static func symbol(_ library: String?, _ name: String) -> UnsafeMutableRawPointer? {
        lock.lock(); defer { lock.unlock() }
        if let p = found[name] { return p }
        let handle = library == nil ? UnsafeMutableRawPointer(bitPattern: -2) : dlopen(library!, RTLD_LAZY)     // -2: everything already loaded
        guard let handle, let p = dlsym(handle, name) else { return nil }
        found[name] = p
        return p
    }
    static func missing(_ what: String) -> C9Error { C9Error("This version of macOS offers no way to \(what) from another app.") }
}

// MARK: - child processes: macOS's own tools, with fixed command lines

enum MacChild {
    struct Out { let status: Int32; let text: String; let error: String }

    static func run(_ path: String, _ args: [String], input: String? = nil, seconds: Double, _ call: MacCall) throws -> Out {
        try call.check()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        // Only what a system tool needs: nothing of Claude9's own environment is handed on.
        p.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(), "USER": NSUserName(), "LANG": "en_US.UTF-8", "TMPDIR": NSTemporaryDirectory()]
        p.currentDirectoryURL = URL(fileURLWithPath: "/")
        let out = Pipe(), err = Pipe(), inp = Pipe()
        p.standardOutput = out; p.standardError = err
        p.standardInput = input == nil ? FileHandle.nullDevice : inp
        final class Got { var out = Data(), err = Data() }
        let got = Got(), ended = DispatchSemaphore(value: 0), drained = DispatchGroup()
        p.terminationHandler = { _ in ended.signal() }
        do { try p.run() } catch { throw C9Error("\(URL(fileURLWithPath: path).lastPathComponent) could not be started: \(error.localizedDescription)") }
        let q = DispatchQueue.global(qos: .userInitiated)
        q.async(group: drained) { got.out = (try? out.fileHandleForReading.readToEnd()) ?? Data() }
        q.async(group: drained) { got.err = (try? err.fileHandleForReading.readToEnd()) ?? Data() }
        if let input { q.async { try? inp.fileHandleForWriting.write(contentsOf: Data(input.utf8)); try? inp.fileHandleForWriting.close() } }
        do {
            guard try call.wait(ended, seconds) else { throw C9Error("\(URL(fileURLWithPath: path).lastPathComponent) took longer than \(MacArgs.plain(seconds)) seconds and was ended.") }
        } catch {
            // It is gone before the caller goes on, so that nobody writes into a folder that is being cleared away.
            p.terminate()
            if ended.wait(timeout: .now() + 0.3) == .timedOut { kill(p.processIdentifier, SIGKILL); _ = ended.wait(timeout: .now() + 0.5) }
            throw error
        }
        _ = drained.wait(timeout: .now() + 1)
        return Out(status: p.terminationStatus, text: String(decoding: got.out, as: UTF8.self), error: String(decoding: got.err, as: UTF8.self))
    }
}

// MARK: - permissions

/// macOS asks the person by itself at the first use, but only when the app it holds responsible carries a sentence
/// that says what for. Claude9 started from the Finder is responsible for itself. Started by another program, that
/// program is, and macOS ends Claude9 on the spot if the sentence is missing there. So it is looked up first.
enum MacAccess {
    /// For Claude9's Info.plist.
    static let infoKeys: [(key: String, text: String)] = [
        ("NSCameraUsageDescription", "Claude9 takes a picture or a short video when you ask for one, and shows you the mirror. The camera is off again right after."),
        ("NSMicrophoneUsageDescription", "Claude9 records sound with a video, and hears you while you talk to it."),
        ("NSCalendarsFullAccessUsageDescription", "Claude9 tells you what is coming up and adds or moves events when you ask."),
        ("NSRemindersFullAccessUsageDescription", "Claude9 reads your reminders, adds new ones and ticks them off when you ask."),
        ("NSContactsUsageDescription", "Claude9 looks up a person's number or address, so that you can just say their name."),
        ("NSBluetoothAlwaysUsageDescription", "Claude9 switches Bluetooth on or off when you ask."),
        ("NSAppleEventsUsageDescription", "Claude9 works with apps such as Music, Spotify, Notes, Messages and your browser when you ask."),
        ("NSDesktopFolderUsageDescription", "Claude9 finds, reads and saves files on your Desktop when you ask."),
        ("NSDocumentsFolderUsageDescription", "Claude9 finds, reads and saves files in your Documents folder when you ask."),
        ("NSDownloadsFolderUsageDescription", "Claude9 finds, reads and saves files in your Downloads folder when you ask."),
        ("NSRemovableVolumesUsageDescription", "Claude9 finds, reads and saves files on connected disks when you ask."),
        ("NSNetworkVolumesUsageDescription", "Claude9 finds, reads and saves files on network disks when you ask."),
    ]
    enum Thing: String {
        case camera = "Camera", microphone = "Microphone", calendar = "Calendars", reminders = "Reminders"
        case contacts = "Contacts", bluetooth = "Bluetooth", automation = "Automation"
        var key: String {
            switch self {
            case .camera: return "NSCameraUsageDescription"
            case .microphone: return "NSMicrophoneUsageDescription"
            case .calendar: return "NSCalendarsFullAccessUsageDescription"
            case .reminders: return "NSRemindersFullAccessUsageDescription"
            case .contacts: return "NSContactsUsageDescription"
            case .bluetooth: return "NSBluetoothAlwaysUsageDescription"
            case .automation: return "NSAppleEventsUsageDescription"
            }
        }
        var plain: String {
            switch self {
            case .camera: return "the camera"
            case .microphone: return "the microphone"
            case .calendar: return "your calendars"
            case .reminders: return "your reminders"
            case .contacts: return "your contacts"
            case .bluetooth: return "Bluetooth"
            case .automation: return "working with your other apps"
            }
        }
    }

    static func refused(_ t: Thing) -> C9Error {
        C9Error("Claude9 is not allowed to use \(t == .automation ? "that app" : t.plain). Turn Claude9 on in System Settings › Privacy & Security › \(t.rawValue).")
    }

    static func path(of pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : nil
    }
    private static func parent(of pid: pid_t) -> pid_t {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid], info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        return sysctl(&mib, 4, &info, &size, nil, 0) == 0 && size > 0 ? info.kp_eproc.e_ppid : 0
    }
    /// The process macOS holds responsible for this one: for a helper, its app.
    static func responsible(for me: pid_t = getpid()) -> pid_t {
        typealias Fn = @convention(c) (pid_t) -> pid_t
        if let s = MacPrivate.symbol(nil, "responsibility_get_pid_responsible_for_pid") {
            let p = unsafeBitCast(s, to: Fn.self)(me)
            if p > 0 { return p }
        }
        var top = me, cur = parent(of: top)
        for _ in 0..<64 where cur > 1 {
            if path(of: cur)?.contains(".app/Contents/") == true { top = cur }
            cur = parent(of: cur)
        }
        return top
    }
    /// The Info.plist macOS would look into for a program file: its bundle's, or the one built into the file.
    static func info(ofProgram path: String) -> [String: Any] {
        let exe = URL(fileURLWithPath: path), dir = exe.deletingLastPathComponent()
        if dir.lastPathComponent == "MacOS", dir.deletingLastPathComponent().lastPathComponent == "Contents",
           let d = NSDictionary(contentsOf: dir.deletingLastPathComponent().appendingPathComponent("Info.plist")) as? [String: Any] { return d }
        return CFBundleCopyInfoDictionaryForURL(exe as CFURL) as? [String: Any] ?? [:]
    }
    /// Throws the sentence for the person when macOS could not ask them (and would end Claude9 for trying).
    static func mayAsk(_ t: Thing) throws {
        if testMode || !uiEnabled { throw C9Error("Claude9 has no permission for \(t.plain) yet, and there is nobody to ask in this mode.") }
        let who = responsible()
        guard let program = path(of: who), hasKey(t.key, info(ofProgram: program)), hasKey(t.key, Bundle.main.infoDictionary ?? [:]) else {
            throw C9Error("Start Claude9 yourself from the Finder once so macOS can ask you for \(t.plain).")
        }
    }
    static func hasKey(_ k: String, _ info: [String: Any]) -> Bool { (info[k] as? String).map { !$0.isEmpty } ?? false }

    /// Lets macOS ask, and waits up to a minute: a person is reading.
    fileprivate static func ask(_ t: Thing, _ call: MacCall, _ request: (@escaping (Bool) -> Void) -> Void) throws {
        try mayAsk(t)
        final class Box { var ok = false }
        let box = Box(), sem = DispatchSemaphore(value: 0)
        request { box.ok = $0; sem.signal() }
        guard try call.wait(sem, 60) else { throw C9Error("macOS is asking for permission to use \(t.plain), and nobody has answered yet. Ask the person to answer, then try again.") }
        if !box.ok { throw refused(t) }
    }
    static func camera(_ media: AVMediaType, _ call: MacCall) throws {
        let t: Thing = media == .audio ? .microphone : .camera
        switch AVCaptureDevice.authorizationStatus(for: media) {
        case .authorized: return
        case .notDetermined: try ask(t, call) { done in AVCaptureDevice.requestAccess(for: media, completionHandler: done) }
        default: throw refused(t)
        }
    }
    /// macOS's own answer about one app, without bringing up a question. Then there is time for the person to answer.
    static func automation(_ bundle: String) throws -> Double {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundle)
        guard let d = target.aeDesc else { return 10 }
        switch AEDeterminePermissionToAutomateTarget(d, typeWildCard, typeWildCard, false) {
        case OSStatus(errAEEventNotPermitted): throw C9Error("Claude9 is not allowed to work with \(MacApps.name(ofBundle: bundle)). Turn it on in System Settings › Privacy & Security › Automation, under Claude9.")
        case OSStatus(errAEEventWouldRequireUserConsent): try mayAsk(.automation); return 60
        case OSStatus(procNotFound): return 60          // it is not open yet, so macOS cannot tell; the script opens it, and the question may come then
        default: return 10
        }
    }
}

// MARK: - moments in time

enum MacTime {
    struct Moment: Equatable { let date: Date; let wholeDay: Bool }     // wholeDay: no time of day was given

    private static let posix = Locale(identifier: "en_US_POSIX")
    private static func formatter(_ f: String) -> DateFormatter {
        let d = DateFormatter(); d.locale = posix; d.dateFormat = f; d.isLenient = false; return d
    }
    static func text(_ d: Date) -> String { formatter("EEE yyyy-MM-dd HH:mm").string(from: d) }
    static func day(_ d: Date) -> String { formatter("EEE yyyy-MM-dd").string(from: d) }
    static func clock(_ d: Date) -> String { formatter("HH:mm").string(from: d) }
    static func stamp(_ d: Date = Date()) -> String { formatter("yyyy-MM-dd 'at' HH.mm.ss").string(from: d) }
    static func iso(_ d: Date) -> String { let f = ISO8601DateFormatter(); f.timeZone = .current; return f.string(from: d) }
    static func span(_ seconds: Double) -> String {
        let m = Int(seconds / 60)
        if m < 1 { return "\(Int(seconds)) s" }
        if m < 60 { return "\(m) min" }
        return m < 1440 ? "\(m / 60) h \(m % 60) min" : "\(m / 1440) d \(m % 1440 / 60) h"
    }

    private static func groups(_ pattern: String, _ s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: "^" + pattern + "$"), let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } ?? "" }
    }
    /// "15:00", "3pm", "3:30 pm", "noon" as hour and minute.
    private static func time(_ s: String) -> (Int, Int)? {
        if s == "noon" { return (12, 0) }
        if s == "midnight" { return (0, 0) }
        guard let g = groups("(\\d{1,2})(?:[:.](\\d{2}))?(?::\\d{2})?\\s*(am|pm|uhr|h)?", s), var h = Int(g[1]) else { return nil }
        if g[2].isEmpty && g[3].isEmpty { return nil }      // a bare number is not a time
        let m = Int(g[2]) ?? 0
        if g[3] == "am" || g[3] == "pm" {
            guard (1...12).contains(h) else { return nil }
            h = h % 12 + (g[3] == "pm" ? 12 : 0)
        }
        return h < 24 && m < 60 ? (h, m) : nil
    }

    static func parse(_ text: String, now: Date = Date(), calendar cal: Calendar = .current) -> Moment? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, raw.count <= 60 else { return nil }
        let f = ISO8601DateFormatter()
        if let d = f.date(from: raw) { return Moment(date: d, wholeDay: false) }
        f.formatOptions.insert(.withFractionalSeconds)
        if let d = f.date(from: raw) { return Moment(date: d, wholeDay: false) }
        for p in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm"] {
            let x = formatter(p); x.calendar = cal; x.timeZone = cal.timeZone
            if let d = x.date(from: raw) { return Moment(date: d, wholeDay: false) }
        }
        let s = raw.lowercased().replacingOccurrences(of: ",", with: " ").split(separator: " ").joined(separator: " ")
        if s == "now" { return Moment(date: now, wholeDay: false) }
        if let g = groups("(?:in |\\+ ?)(\\d{1,5}|an?|half an) ?(s|sec|secs|seconds?|m|min|mins|minutes?|h|hours?|hrs?|d|days?|w|weeks?)", s) {
            let n = g[1].hasPrefix("a") ? 1 : g[1].hasPrefix("half") ? 0.5 : Double(g[1]) ?? 0
            switch g[2].prefix(1) {
            case "s": return Moment(date: now.addingTimeInterval(n), wholeDay: false)
            case "m": return Moment(date: now.addingTimeInterval(n * 60), wholeDay: false)
            case "h": return Moment(date: now.addingTimeInterval(n * 3600), wholeDay: false)
            default: return cal.date(byAdding: .day, value: Int(n) * (g[2].hasPrefix("w") ? 7 : 1), to: now).map { Moment(date: $0, wholeDay: false) }
            }
        }
        // A day, a time, or both in either order.
        func day(_ w: String) -> (Date, (Int, Int)?)? {
            let today = cal.startOfDay(for: now)
            func plus(_ n: Int) -> Date? { cal.date(byAdding: .day, value: n, to: today) }
            switch w {
            case "today": return (today, nil)
            case "tonight": return (today, (20, 0))
            case "tomorrow": return plus(1).map { ($0, nil) }
            case "yesterday": return plus(-1).map { ($0, nil) }
            default: break
            }
            if w.count == 10, w.dropFirst(4).hasPrefix("-") {
                let x = formatter("yyyy-MM-dd"); x.calendar = cal; x.timeZone = cal.timeZone
                return x.date(from: w).map { ($0, nil) }
            }
            var name = w, back = false
            if name.hasPrefix("next ") { name.removeFirst(5) } else if name.hasPrefix("last ") { name.removeFirst(5); back = true } else if name.hasPrefix("on ") { name.removeFirst(3) }
            let days = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
            guard name.count >= 3, let i = days.firstIndex(where: { $0 == name || (name.count <= 4 && $0.hasPrefix(name)) }) else { return nil }
            var n = (i + 1 - cal.component(.weekday, from: now) + 7) % 7
            if n == 0 { n = 7 }                     // named on that very day it means the next one
            return plus(back ? n - 7 - (n == 7 ? 7 : 0) : n).map { ($0, nil) }
        }
        func at(_ d: Date, _ t: (Int, Int)) -> Moment? { cal.date(bySettingHour: t.0, minute: t.1, second: 0, of: d).map { Moment(date: $0, wholeDay: false) } }
        if let d = day(s) { return d.1.map { at(d.0, $0) } ?? Moment(date: d.0, wholeDay: true) }
        if let t = time(s.hasPrefix("at ") ? String(s.dropFirst(3)) : s) { return at(cal.startOfDay(for: now), t) }
        let words = s.split(separator: " ").map(String.init).filter { $0 != "at" && $0 != "um" }
        for cut in 1..<max(2, words.count) where cut < words.count {
            let a = words[..<cut].joined(separator: " "), b = words[cut...].joined(separator: " ")
            if let d = day(a), let t = time(b) { return at(d.0, t) }
            if let t = time(a), let d = day(b) { return at(d.0, t) }
        }
        return nil
    }
    /// The end of the day a whole-day moment names; any other moment as it is.
    static func end(_ m: Moment) -> Date { m.wholeDay ? Calendar.current.date(byAdding: .day, value: 1, to: m.date) ?? m.date : m.date }
}

/// Short names for things with long ids ("e3" for an event), so Claude can point at one it was shown.
enum MacHandles {
    private static let lock = NSLock()
    private static var items: [String: Any] = [:], order: [String] = [], next = 1
    static func put(_ letter: String, _ v: Any) -> String {
        lock.lock(); defer { lock.unlock() }
        let k = "\(letter)\(next)"; next += 1
        items[k] = v; order.append(k)
        if order.count > 1000 { items[order.removeFirst()] = nil }
        return k
    }
    static func get<T>(_ k: String, _ type: T.Type) -> T? {
        lock.lock(); defer { lock.unlock() }
        return items[k.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[] "))] as? T
    }
}

// MARK: - battery and staying awake

enum MacPower {
    struct Battery: Equatable { let percent: Int; let charging: Bool; let plugged: Bool; let minutesLeft: Int?; let minutesToFull: Int? }
    /// nil on a Mac without one. Any thread, well under a millisecond.
    static func battery() -> Battery? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for s in list {
            guard let d = IOPSGetPowerSourceDescription(blob, s)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = d[kIOPSCurrentCapacityKey] as? Int, let most = d[kIOPSMaxCapacityKey] as? Int, most > 0 else { continue }
            let plugged = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            func minutes(_ k: String) -> Int? { (d[k] as? Int).flatMap { $0 > 0 ? $0 : nil } }      // -1: macOS is still working it out
            return Battery(percent: Int((Double(now) / Double(most) * 100).rounded()), charging: d[kIOPSIsChargingKey] as? Bool ?? false, plugged: plugged,
                           minutesLeft: plugged ? nil : minutes(kIOPSTimeToEmptyKey), minutesToFull: minutes(kIOPSTimeToFullChargeKey))
        }
        return nil
    }

    struct Health: Equatable { let cycles: Int; let percent: Int? }
    static func health() -> Health? {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard s != 0 else { return nil }
        defer { IOObjectRelease(s) }
        func value(_ k: String) -> Int? { (IORegistryEntryCreateCFProperty(s, k as CFString, nil, 0)?.takeRetainedValue() as? NSNumber)?.intValue }
        guard let c = value("CycleCount") else { return nil }
        let full = value("NominalChargeCapacity") ?? value("AppleRawMaxCapacity")
        return Health(cycles: c, percent: full.flatMap { f in value("DesignCapacity").flatMap { $0 > 0 ? min(100, Int(Double(f) / Double($0) * 100)) : nil } })
    }

    /// Apple keyboards, mice and trackpads that report their battery. No permission needed.
    static func accessories() -> [(name: String, percent: Int)] {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &it) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(it) }
        var out: [(String, Int)] = []
        while case let s = IOIteratorNext(it), s != 0 {
            defer { IOObjectRelease(s) }
            func value(_ k: String) -> Any? { IORegistryEntryCreateCFProperty(s, k as CFString, nil, 0)?.takeRetainedValue() }
            if let p = (value("BatteryPercent") as? NSNumber)?.intValue { out.append((value("Product") as? String ?? "Accessory", p)) }
        }
        return out
    }

    private static let lock = NSLock()
    private static var assertion: IOPMAssertionID = 0, until: Date?
    /// When the Mac may sleep again; nil when Claude9 is not keeping it awake.
    static var awakeUntil: Date? { lock.lock(); defer { lock.unlock() }; return until.flatMap { $0 > Date() ? $0 : nil } }
    /// macOS itself ends it after the time, even if Claude9 is gone by then.
    static func keepAwake(minutes: Double) throws {
        lock.lock(); defer { lock.unlock() }
        var id: IOPMAssertionID = 0
        let r = IOPMAssertionCreateWithDescription(kIOPMAssertPreventUserIdleDisplaySleep as CFString, "Claude9 keeps the Mac awake" as CFString, nil,
                                                   "You asked Claude9 to keep the Mac awake." as CFString, nil, minutes * 60, kIOPMAssertionTimeoutActionRelease as CFString, &id)
        guard r == kIOReturnSuccess else { throw C9Error("macOS did not agree to stay awake (error \(r)).") }
        if assertion != 0 { IOPMAssertionRelease(assertion) }
        assertion = id; until = Date().addingTimeInterval(minutes * 60)
    }
    static func letSleep() {
        lock.lock(); defer { lock.unlock() }
        if assertion != 0 { IOPMAssertionRelease(assertion); assertion = 0 }
        until = nil
    }

    fileprivate static func power(_ what: String, _ call: MacCall) throws -> MacResult {
        func pmset(_ a: String) throws { if try MacChild.run("/usr/bin/pmset", [a], seconds: 5, call).status != 0 { throw C9Error("macOS did not do it (\(a)).") } }
        switch what {
        case "lock":
            typealias Fn = @convention(c) () -> Int32
            guard let s = MacPrivate.symbol("/System/Library/PrivateFrameworks/login.framework/login", "SACLockScreenImmediate") else { throw MacPrivate.missing("lock the screen") }
            _ = unsafeBitCast(s, to: Fn.self)()
            return MacResult("The screen is locked. Claude9 does nothing more until you unlock it.")
        case "sleep": try pmset("sleepnow"); return MacResult("The Mac goes to sleep.")
        case "screensaver":
            try MacOpen.app(URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app"), front: true, call)
            return MacResult("The screen saver is on.")
        case "restart", "shut down", "log out":
            // macOS asks every app to quit first; one with unsaved work can still hold it up.
            _ = try MacScript.run("power", [what], app: "com.apple.systemevents", call)
            return MacResult("The Mac is asked to \(what). An app with unsaved work can hold this up.")
        default: throw C9Error("Unknown.")
        }
    }
}

// MARK: - processor, memory, storage, the Mac itself

enum MacLoad {
    private static let lock = NSLock(), diskLock = NSLock(), busyLock = NSLock()      // one each: a slow disk holds nobody else up
    private static var lastTicks: (busy: UInt64, all: UInt64, at: UInt64)?, lastLoad: Double?

    private static func ticks() -> (busy: UInt64, all: UInt64)? {
        var info = host_cpu_load_info(), n = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let host = mach_host_self(); defer { mach_port_deallocate(mach_task_self_, host) }
        let r = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &n) } }
        guard r == KERN_SUCCESS else { return nil }
        let t = info.cpu_ticks      // user, system, idle, nice
        let busy = UInt64(t.0) + UInt64(t.1) + UInt64(t.3)
        return (busy, busy + UInt64(t.2))
    }
    /// How busy the whole processor was since the last call, 0 to 100. The first call ever has nothing to compare
    /// with and gives nil, unless it may wait. macOS counts an idle processor late, so that can take up to a second.
    static func processor(wait: Bool = false) -> Double? {
        lock.lock(); defer { lock.unlock() }
        guard var now = ticks() else { return nil }
        if lastTicks == nil || nowNs() - lastTicks!.at > 60_000_000_000 {
            lastTicks = (now.busy, now.all, nowNs()); lastLoad = nil
            guard wait else { return nil }
            for _ in 0..<10 {
                lock.unlock(); usleep(100_000); lock.lock()       // a widget on the main thread must not wait for this
                now = ticks() ?? now
                if now.all > lastTicks!.all + 20 { break }
            }
        } else if nowNs() - lastTicks!.at < 300_000_000, let v = lastLoad { return v }        // several widgets ask at once
        guard let l = lastTicks, now.all > l.all + 20, now.busy >= l.busy else { return lastLoad }
        lastLoad = min(100, Double(now.busy - l.busy) / Double(now.all - l.all) * 100)
        lastTicks = (now.busy, now.all, nowNs())
        return lastLoad
    }

    struct Memory: Equatable { let used: UInt64; let total: UInt64; let swap: UInt64; let pressure: String; var percent: Int { Int(Double(used) / Double(max(total, 1)) * 100) } }
    /// Counted as Activity Monitor does: what apps hold, what is wired down, what is compressed.
    static func memory() -> Memory? {
        var s = vm_statistics64(), n = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let host = mach_host_self(); defer { mach_port_deallocate(mach_task_self_, host) }
        let r = withUnsafeMutablePointer(to: &s) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics64(host, HOST_VM_INFO64, $0, &n) } }
        guard r == KERN_SUCCESS else { return nil }
        let app = UInt64(s.internal_page_count) - min(UInt64(s.purgeable_count), UInt64(s.internal_page_count))
        let used = (app + UInt64(s.wire_count) + UInt64(s.compressor_page_count)) * UInt64(vm_kernel_page_size)
        var swap = xsw_usage(), size = MemoryLayout<xsw_usage>.stride
        sysctlbyname("vm.swapusage", &swap, &size, nil, 0)
        let level = MacLoad.number("kern.memorystatus_vm_pressure_level") ?? 1
        let total = ProcessInfo.processInfo.physicalMemory
        return Memory(used: min(used, total), total: total, swap: swap.xsu_used, pressure: level >= 4 ? "high" : level >= 2 ? "raised" : "normal")
    }

    struct Storage: Equatable { let name: String; let free: Int64; let total: Int64; var percentUsed: Int { total > 0 ? Int(Double(total - free) / Double(total) * 100) : 0 } }
    private static var storageCache: (Storage, UInt64)?
    /// The start disk. Free counts what macOS would clear by itself, as the Finder does. Asked at most every 20 s.
    static func storage() -> Storage? {
        diskLock.lock(); defer { diskLock.unlock() }
        if let c = storageCache, nowNs() - c.1 < 20_000_000_000 { return c.0 }
        guard let s = disk(URL(fileURLWithPath: "/System/Volumes/Data")) ?? disk(URL(fileURLWithPath: "/")) else { return nil }
        storageCache = (s, nowNs())
        return s
    }
    private static func disk(_ u: URL) -> Storage? {
        guard let v = try? u.resourceValues(forKeys: [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]),
              let total = v.volumeTotalCapacity, total > 0 else { return nil }
        let important = v.volumeAvailableCapacityForImportantUsage ?? 0
        return Storage(name: v.volumeName ?? u.lastPathComponent, free: important > 0 ? important : Int64(v.volumeAvailableCapacity ?? 0), total: Int64(total))
    }
    /// Other disks that are connected.
    static func otherDisks() -> [Storage] {
        (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes) ?? []).filter { $0.path.hasPrefix("/Volumes/") }.compactMap(disk)
    }

    struct Busy { let app: String; let processor: Double; let memory: UInt64 }      // processor: share of the whole Mac, 0 to 100
    private static var lastTimes: (times: [pid_t: UInt64], at: UInt64)?
    /// The person's own processes, added up per app. Claude9 may not look into the system's, so those are missing.
    /// Compared with the last call; the first one gives memory only, unless it may wait.
    static func busiest(_ count: Int = 5, wait: Bool = false) -> [Busy] {
        busyLock.lock(); defer { busyLock.unlock() }
        if wait, lastTimes == nil || nowNs() - lastTimes!.at > 5_000_000_000 { lastTimes = (times().mapValues { $0.time }, nowNs()); busyLock.unlock(); usleep(400_000); busyLock.lock() }
        let now = times(), at = nowNs(), old = lastTimes
        lastTimes = (now.mapValues { $0.time }, at)
        var sums: [String: (Double, UInt64)] = [:]
        var tb = mach_timebase_info(); mach_timebase_info(&tb)
        for (pid, p) in now {
            guard let app = MacApps.owner(ofProgram: p.path) else { continue }          // nil: a private app, never named
            var share = 0.0
            if let o = old, let before = o.times[pid], p.time > before, at > o.at {
                let ns = Double(p.time - before) * Double(tb.numer) / Double(max(tb.denom, 1))
                share = ns / Double(at - o.at) * 100 / Double(ProcessInfo.processInfo.activeProcessorCount)
            }
            let s = sums[app] ?? (0, 0)
            sums[app] = (s.0 + share, s.1 + p.memory)
        }
        return sums.map { Busy(app: $0.key, processor: min(100, $0.value.0), memory: $0.value.1) }
            .sorted { old == nil ? $0.memory > $1.memory : ($0.processor, $0.memory) > ($1.processor, $1.memory) }.prefix(count).map { $0 }
    }
    private static func times() -> [pid_t: (time: UInt64, memory: UInt64, path: String)] {
        var pids = [pid_t](repeating: 0, count: 4096)
        let n = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &pids, Int32(pids.count * MemoryLayout<pid_t>.stride)) / Int32(MemoryLayout<pid_t>.stride)
        var out: [pid_t: (UInt64, UInt64, String)] = [:]
        for pid in pids.prefix(Int(max(n, 0))) where pid > 0 {
            var u = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &u) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) } } == 0
            guard ok, let path = MacAccess.path(of: pid) else { continue }
            out[pid] = (u.ri_user_time + u.ri_system_time, u.ri_phys_footprint, path)
        }
        return out
    }

    static func number(_ name: String) -> Int? {
        var v = 0, size = MemoryLayout<Int>.stride
        guard sysctlbyname(name, &v, &size, nil, 0) == 0 else { return nil }
        return size == 4 ? Int(Int32(truncatingIfNeeded: v)) : v
    }
    static func string(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var b = [CChar](repeating: 0, count: size)
        return sysctlbyname(name, &b, &size, nil, 0) == 0 ? String(cString: b) : nil
    }
    /// Seconds since the Mac was started, sleep included.
    static func uptime() -> Double {
        var t = timeval(), size = MemoryLayout<timeval>.stride
        guard sysctlbyname("kern.boottime", &t, &size, nil, 0) == 0, t.tv_sec > 0 else { return ProcessInfo.processInfo.systemUptime }
        return Date().timeIntervalSince1970 - Double(t.tv_sec)
    }
    struct About { let name: String; let model: String; let chip: String; let cores: Int; let memory: UInt64; let system: String; let warm: Bool }
    static func about() -> About {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return About(name: SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "Mac", model: string("hw.model") ?? "Mac", chip: string("machdep.cpu.brand_string") ?? "",
                     cores: ProcessInfo.processInfo.processorCount, memory: ProcessInfo.processInfo.physicalMemory,
                     system: "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)", warm: ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue)
    }
    static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
    static func ram(_ bytes: UInt64) -> String { ByteCountFormatter.string(fromByteCount: Int64(min(bytes, UInt64(Int64.max))), countStyle: .memory) }
}

// MARK: - network, Wi-Fi, Bluetooth

enum MacNet {
    struct Link { let id: String; let name: String; let address: String }
    /// The Mac's own addresses, the one in use first. (The address the internet sees would need a question to a server.)
    static func addresses() -> [Link] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        let main = primary()?.id
        var out: [Link] = [], cur = first
        while let i = cur?.pointee {
            defer { cur = i.ifa_next }
            guard let a = i.ifa_addr, a.pointee.sa_family == UInt8(AF_INET), i.ifa_flags & UInt32(IFF_UP) != 0, i.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(a, socklen_t(a.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let id = String(cString: i.ifa_name)
            let kind = id.hasPrefix("utun") || id.hasPrefix("ipsec") || id.hasPrefix("ppp") ? "VPN" : id == wifiID ? "Wi-Fi" : id.hasPrefix("en") ? "Cable" : id
            out.append(Link(id: id, name: kind, address: String(cString: host)))
        }
        return out.filter { $0.id == main } + out.filter { $0.id != main }
    }
    private static func primary() -> (id: String, router: String?)? {
        guard let d = SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString) as? [String: Any], let id = d["PrimaryInterface"] as? String else { return nil }
        return (id, d["Router"] as? String)
    }
    static var router: String? { primary()?.router }
    static var online: Bool { primary() != nil }

    private static let lock = NSLock()
    private static var last: (down: UInt64, up: UInt64, at: UInt64)?, lastSpeed: (down: Double, up: Double)?
    /// Bytes per second since the last call; nil on the first, unless it may wait half a second.
    static func speed(wait: Bool = false) -> (down: Double, up: Double)? {
        lock.lock(); defer { lock.unlock() }
        if let l = last, nowNs() - l.at < 300_000_000, let s = lastSpeed { return s }
        guard var c = bytes() else { return lastSpeed }
        if last == nil || nowNs() - last!.at > 60_000_000_000 {
            last = (c.0, c.1, nowNs()); lastSpeed = nil
            guard wait else { return nil }
            lock.unlock(); usleep(500_000); lock.lock()       // see MacLoad.processor
            guard let later = bytes() else { return nil }
            c = later
        }
        guard let l = last else { return nil }
        let secs = Double(nowNs() - l.at) / 1e9
        guard secs > 0.05 else { return lastSpeed }
        lastSpeed = (c.0 >= l.down ? Double(c.0 - l.down) / secs : 0, c.1 >= l.up ? Double(c.1 - l.up) / secs : 0)
        last = (c.0, c.1, nowNs())
        return lastSpeed
    }
    /// Counted by the kernel in 64 bits, for real links only: a VPN's bytes pass through one of those as well.
    /// nil when the kernel gave no list this time: counting that as 0 would show an absurd speed the next time.
    private static func bytes() -> (UInt64, UInt64)? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0], size = 0
        guard sysctl(&mib, 6, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 6, &buf, &size, nil, 0) == 0 else { return nil }
        var down: UInt64 = 0, up: UInt64 = 0, at = 0
        buf.withUnsafeBytes { p in
            while at + MemoryLayout<if_msghdr>.size <= size {
                let len = Int(p.loadUnaligned(fromByteOffset: at, as: UInt16.self)), type = Int32(p[at + 3])
                if len == 0 { break }
                if type == RTM_IFINFO2, at + MemoryLayout<if_msghdr2>.size <= size {
                    let h = p.loadUnaligned(fromByteOffset: at, as: if_msghdr2.self)
                    if h.ifm_data.ifi_type == UInt8(IFT_ETHER) || h.ifm_data.ifi_type == UInt8(IFT_CELLULAR) { down += h.ifm_data.ifi_ibytes; up += h.ifm_data.ifi_obytes }
                }
                at += len
            }
        }
        return (down, up)
    }
    static func rate(_ perSecond: Double) -> String { MacLoad.size(Int64(perSecond)) + "/s" }

    private static let wifiID = CWWiFiClient.shared().interface()?.interfaceName
    struct Wifi { let on: Bool; let connected: Bool; let name: String?; let bars: Int; let megabits: Int }
    /// The network's name is only told to apps that may know where you are, so it is usually nil.
    static func wifi() -> Wifi? {
        guard let i = CWWiFiClient.shared().interface() else { return nil }
        let on = i.powerOn(), r = on ? i.rssiValue() : 0
        return Wifi(on: on, connected: on && r != 0, name: on ? i.ssid() : nil, bars: r == 0 ? 0 : r > -60 ? 3 : r > -72 ? 2 : 1, megabits: on ? Int(i.transmitRate()) : 0)
    }
    fileprivate static func setWifi(_ on: Bool) throws {
        guard let i = CWWiFiClient.shared().interface() else { throw C9Error("This Mac has no Wi-Fi.") }
        do { try i.setPower(on) } catch { throw C9Error("macOS did not switch Wi-Fi: \(error.localizedDescription)") }
    }

    private static let bluetoothLib = "/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth"
    /// Setting it needs an old call that macOS never documented; there is no other.
    fileprivate static func setBluetooth(_ on: Bool, _ call: MacCall) throws {
        switch CBManager.authorization {
        case .denied, .restricted: throw MacAccess.refused(.bluetooth)
        case .notDetermined: try MacAccess.mayAsk(.bluetooth)
        default: break
        }
        typealias Set = @convention(c) (Int32) -> Void
        typealias Get = @convention(c) () -> Int32
        guard let s = MacPrivate.symbol(bluetoothLib, "IOBluetoothPreferenceSetControllerPowerState"),
              let g = MacPrivate.symbol(bluetoothLib, "IOBluetoothPreferenceGetControllerPowerState") else { throw MacPrivate.missing("switch Bluetooth") }
        let set = unsafeBitCast(s, to: Set.self), get = unsafeBitCast(g, to: Get.self)
        try call.work(5, "Bluetooth") { _ in set(on ? 1 : 0) }
        guard try call.until(4, every: 100, { get() == (on ? 1 : 0) }) else { throw C9Error("Bluetooth did not switch \(on ? "on" : "off"). Check System Settings › Privacy & Security › Bluetooth.") }
    }
    struct Bluetooth { var on = false; var devices: [(name: String, kind: String, battery: String?)] = [] }
    /// From macOS's own report, which needs no permission. Takes some tenths of a second: not for a widget's every tick.
    fileprivate static func bluetooth(_ call: MacCall) throws -> Bluetooth {
        let r = try MacChild.run("/usr/sbin/system_profiler", ["-json", "SPBluetoothDataType"], seconds: 10, call)
        return try readBluetooth(Data(r.text.utf8))
    }
    static func readBluetooth(_ json: Data) throws -> Bluetooth {
        guard let j = try? JSONSerialization.jsonObject(with: json) as? [String: Any], let top = (j["SPBluetoothDataType"] as? [[String: Any]])?.first else {
            throw C9Error("macOS gave no report about Bluetooth.")
        }
        var out = Bluetooth()
        out.on = ((top["controller_properties"] as? [String: Any])?["controller_state"] as? String)?.hasSuffix("on") ?? false
        for d in top["device_connected"] as? [[String: Any]] ?? [] {
            for (name, v) in d {
                let p = v as? [String: Any] ?? [:]
                let parts = [("", "device_batteryLevelMain"), ("left ", "device_batteryLevelLeft"), ("right ", "device_batteryLevelRight"), ("case ", "device_batteryLevelCase")]
                    .compactMap { l, k in (p[k] as? String).map { l + $0 } }
                out.devices.append((name, p["device_minorType"] as? String ?? "", parts.isEmpty ? nil : parts.joined(separator: ", ")))
            }
        }
        return out
    }
}

// MARK: - sound

enum MacSound {
    struct Device: Equatable { let id: AudioDeviceID; let name: String }

    private static func address(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static func get<T>(_ o: AudioObjectID, _ a: AudioObjectPropertyAddress, _ start: T) -> T? {
        var a = a, v = start, size = UInt32(MemoryLayout<T>.stride)
        guard AudioObjectHasProperty(o, &a) else { return nil }
        return withUnsafeMutablePointer(to: &v) { AudioObjectGetPropertyData(o, &a, 0, nil, &size, $0) } == noErr ? v : nil
    }
    private static func set<T>(_ o: AudioObjectID, _ a: AudioObjectPropertyAddress, _ v: T) -> Bool {
        var a = a, can: DarwinBoolean = false
        guard AudioObjectHasProperty(o, &a), AudioObjectIsPropertySettable(o, &a, &can) == noErr, can.boolValue else { return false }
        return withUnsafePointer(to: v) { AudioObjectSetPropertyData(o, &a, 0, nil, UInt32(MemoryLayout<T>.stride), $0) } == noErr
    }
    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static let out = kAudioObjectPropertyScopeOutput
    private static let main = kAudioHardwareServiceDeviceProperty_VirtualMainVolume

    private static func current(_ input: Bool) -> AudioDeviceID? {
        get(system, address(input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice), AudioDeviceID(0)).flatMap { $0 == 0 ? nil : $0 }
    }
    private static func name(_ d: AudioDeviceID) -> String {
        var a = address(kAudioObjectPropertyName), v: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.stride)
        return AudioObjectGetPropertyData(d, &a, 0, nil, &size, &v) == noErr ? (v?.takeRetainedValue() as String?) ?? "Sound device" : "Sound device"
    }
    static func devices(input: Bool = false) -> [Device] {
        var a = address(kAudioHardwarePropertyDevices), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.stride)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter { d in
            var s = address(kAudioDevicePropertyStreams, input ? kAudioObjectPropertyScopeInput : out), n: UInt32 = 0
            return AudioObjectGetPropertyDataSize(d, &s, 0, nil, &n) == noErr && n > 0 && get(d, address(kAudioDevicePropertyIsHidden), UInt32(0)) != 1
        }.map { Device(id: $0, name: name($0)) }
    }
    static func device(input: Bool = false) -> Device? { current(input).map { Device(id: $0, name: name($0)) } }

    /// 0 to 100; nil when the output has no volume of its own (many monitors).
    static func volume() -> Double? { current(false).flatMap { get($0, address(main, out), Float32(0)) }.map { Double(($0 * 100).rounded()) } }
    static func muted() -> Bool { current(false).flatMap { get($0, address(kAudioDevicePropertyMute, out), UInt32(0)) } == 1 }
    fileprivate static func setVolume(_ v: Double) throws {
        guard let d = current(false), set(d, address(main, out), Float32(min(max(v, 0), 100) / 100)) else {
            throw C9Error("\(device()?.name ?? "This output") has no volume that macOS can set. Use its own buttons.")
        }
    }
    fileprivate static func setMuted(_ m: Bool) throws {
        guard let d = current(false), set(d, address(kAudioDevicePropertyMute, out), UInt32(m ? 1 : 0)) else { throw C9Error("\(device()?.name ?? "This output") cannot be muted by macOS.") }
    }
    fileprivate static func choose(_ d: Device, input: Bool) throws {
        guard set(system, address(input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice), d.id) else { throw C9Error("macOS did not switch to \(d.name).") }
        if !input { _ = set(system, address(kAudioHardwarePropertyDefaultSystemOutputDevice), d.id) }       // alerts go the same way
    }
    fileprivate static func find(_ q: String, input: Bool) throws -> Device {
        let all = devices(input: input)
        guard let i = MacApps.best(q, all.map(\.name)) else { throw C9Error("No sound \(input ? "input" : "output") is called “\(clean(q, 40))”. There is: \(all.map(\.name).joined(separator: ", ")).") }
        return all[i]
    }
}

/// Speaks a text aloud, in the language it is written in.
enum MacSpeech {
    private static let voice = AVSpeechSynthesizer(), q = DispatchQueue(label: "claude9.speech")
    private static var watch: DispatchSourceTimer?
    static var speaking: Bool { voice.isSpeaking }
    private static let lock = NSLock()
    private static var _words = ""
    /// What was read out last, or is just now.
    static var words: String { lock.lock(); defer { lock.unlock() }; return _words }
    static func language(of t: String) -> String? {
        let r = NLLanguageRecognizer(); r.processString(t)
        return r.dominantLanguage?.rawValue
    }
    fileprivate static func say(_ text: String, voice name: String?, speed: Double?) throws -> String {
        let u = AVSpeechUtterance(string: text), all = AVSpeechSynthesisVoice.speechVoices()
        if let name {
            guard let i = MacApps.best(name, all.map(\.name)) else { throw C9Error("No voice is called “\(clean(name, 40))”.") }
            u.voice = all[i]
        } else if let l = language(of: text) {
            // The person's own accent when the language is theirs, else the best voice there is for it.
            u.voice = Locale.preferredLanguages.first { $0.hasPrefix(l) }.flatMap { AVSpeechSynthesisVoice(language: $0) }
                ?? all.filter { $0.language.hasPrefix(l) }.max { $0.quality.rawValue < $1.quality.rawValue }
        }
        if let speed { u.rate = min(max(AVSpeechUtteranceDefaultSpeechRate * Float(speed), AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate) }
        q.sync {
            voice.stopSpeaking(at: .immediate)
            lock.lock(); _words = text; lock.unlock()
            voice.speak(u)
            watch?.cancel()
            let t = DispatchSource.makeTimerSource(queue: q)        // the emergency stop silences it as well
            t.schedule(deadline: .now() + 0.25, repeating: 0.25)
            var quiet = 0
            t.setEventHandler {
                if Safety.shared.stopped || ScreenLock.blocked { voice.stopSpeaking(at: .immediate) }
                quiet = voice.isSpeaking ? 0 : quiet + 1
                if quiet > 8 { watch?.cancel(); watch = nil }
            }
            t.resume(); watch = t
        }
        return u.voice?.name ?? "the standard voice"
    }
    static func stop() { q.sync { _ = voice.stopSpeaking(at: .immediate) } }
    /// An answer for the person, in their own voice settings.
    static func speak(_ text: String) { DispatchQueue.global(qos: .userInitiated).async { _ = try? say(text, voice: nil, speed: nil) } }
}

// MARK: - display

enum MacDisplay {
    private static let lib = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32

    /// The built-in screen first. macOS documents no call for brightness.
    private static func screens() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &n) == .success else { return [] }
        return ids.prefix(Int(n)).sorted { CGDisplayIsBuiltin($0) != 0 && CGDisplayIsBuiltin($1) == 0 }
    }
    private static func level(_ d: CGDirectDisplayID) -> Double? {
        guard let s = MacPrivate.symbol(lib, "DisplayServicesGetBrightness") else { return nil }
        var v: Float = 0
        return unsafeBitCast(s, to: Get.self)(d, &v) == 0 && v.isFinite ? Double((v * 100).rounded()) : nil
    }
    /// 0 to 100; nil when no connected screen lets macOS set it.
    static func brightness() -> Double? { for d in screens() { if let l = level(d) { return l } }; return nil }
    fileprivate static func setBrightness(_ v: Double) throws {
        guard let s = MacPrivate.symbol(lib, "DisplayServicesSetBrightness") else { throw MacPrivate.missing("change the brightness") }
        guard let d = screens().first(where: { level($0) != nil }), unsafeBitCast(s, to: Set.self)(d, Float(min(max(v, 0), 100) / 100)) == 0 else {
            throw C9Error("macOS can only change the brightness of the built-in screen and Apple displays, and none is on.")
        }
    }
    static var dark: Bool { CFPreferencesCopyValue("AppleInterfaceStyle" as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String == "Dark" }

    fileprivate static func wallpaper(_ f: URL, _ call: MacCall) throws -> MacResult {
        guard let t = UTType(filenameExtension: f.pathExtension), t.conforms(to: .image) else { throw C9Error("A wallpaper must be a picture.") }
        typealias Old = (screen: NSScreen, url: URL, options: [NSWorkspace.DesktopImageOptionKey: Any])
        let old: [Old] = try call.onMain {
            let ws = NSWorkspace.shared
            var o: [Old] = []
            for s in NSScreen.screens {
                if let u = ws.desktopImageURL(for: s) { o.append((s, u, ws.desktopImageOptions(for: s) ?? [:])) }
                try ws.setDesktopImageURL(f, for: s, options: [:])
            }
            return o
        }
        return MacResult("\(f.lastPathComponent) is the wallpaper now, on the desktop you are on.", undo: {
            DispatchQueue.main.async { for o in old { try? NSWorkspace.shared.setDesktopImageURL(o.url, for: o.screen, options: o.options) } }
        })
    }
}

// MARK: - fixed scripts for other apps

/// The only texts that are ever handed to osascript. What the person or Claude says is passed as an argument
/// (`on run argv`), so it can never become part of a script. Fields are parted by character 31, rows by 30.
enum MacScript {
    static let field = "\u{1F}", row = "\u{1E}"
    static let all: [String: String] = [
        "power": """
        on run argv
            tell application "System Events"
                if item 1 of argv is "restart" then
                    restart
                else if item 1 of argv is "shut down" then
                    shut down
                else if item 1 of argv is "log out" then
                    log out
                end if
            end tell
        end run
        """,
        "dark": """
        on run argv
            tell application "System Events" to tell appearance preferences to set dark mode to (item 1 of argv is "on")
        end run
        """,
        "spotify": """
        on run argv
            set f to character id 31
            set what to item 1 of argv
            tell application "Spotify"
                if what is "play" then
                    play
                else if what is "pause" then
                    pause
                else if what is "toggle" then
                    playpause
                else if what is "next" then
                    next track
                else if what is "previous" then
                    previous track
                else if what is "volume" then
                    set old to sound volume
                    set sound volume to (item 2 of argv as integer)
                    return old as text
                else if what is "link" then
                    play track (item 2 of argv)
                end if
                if what is not "now" then delay 0.3
                set s to player state as text
                if s is "stopped" then return s
                set t to current track
                return s & f & (name of t) & f & (artist of t) & f & (album of t) & f & ((player position) as integer) & f & (((duration of t) / 1000) as integer) & f & (sound volume)
            end tell
        end run
        """,
        "music": """
        on run argv
            set f to character id 31
            set what to item 1 of argv
            tell application "Music"
                if what is "play" then
                    play
                else if what is "pause" then
                    pause
                else if what is "toggle" then
                    playpause
                else if what is "next" then
                    next track
                else if what is "previous" then
                    previous track
                else if what is "volume" then
                    set old to sound volume
                    set sound volume to (item 2 of argv as integer)
                    return old as text
                else if what is "find" then
                    set q to item 2 of argv
                    set k to item 3 of argv
                    set lists to {}
                    if k is "any" or k is "playlist" then set lists to (every playlist whose name is q)
                    if (count of lists) is 0 and k is "playlist" then set lists to (every playlist whose name contains q)
                    if (count of lists) > 0 then
                        play item 1 of lists
                    else if k is "playlist" then
                        return "none"
                    else
                        if k is "artist" then
                            set r to (search library playlist 1 for q only artists)
                        else if k is "album" then
                            set r to (search library playlist 1 for q only albums)
                        else if k is "song" then
                            set r to (search library playlist 1 for q only songs)
                        else
                            set r to (search library playlist 1 for q)
                        end if
                        if (count of r) is 0 then return "none"
                        play item 1 of r
                    end if
                end if
                if what is not "now" then delay 0.3
                set s to player state as text
                if s is "stopped" then return s
                set t to current track
                return s & f & (name of t) & f & (artist of t) & f & (album of t) & f & ((player position) as integer) & f & ((duration of t) as integer) & f & (sound volume)
            end tell
        end run
        """,
        "chrome tabs": """
        on run argv
            set f to character id 31
            set r to character id 30
            set out to ""
            tell application "Google Chrome"
                repeat with w in windows
                    if mode of w is not "incognito" then
                        set a to active tab index of w
                        set ts to title of every tab of w
                        set us to URL of every tab of w
                        repeat with i from 1 to count of ts
                            set out to out & (id of w) & f & i & f & (i is a) & f & (item i of ts) & f & (item i of us) & r
                        end repeat
                    end if
                end repeat
            end tell
            return out
        end run
        """,
        "chrome tab": """
        on run argv
            tell application "Google Chrome"
                repeat with w in windows
                    if (id of w as text) is item 2 of argv then
                        set n to (item 3 of argv) as integer
                        if (URL of tab n of w) is not item 4 of argv then return "moved"
                        if item 1 of argv is "close" then
                            close tab n of w
                        else
                            set active tab index of w to n
                            set index of w to 1
                            activate
                        end if
                        return "ok"
                    end if
                end repeat
            end tell
            return "moved"
        end run
        """,
        "safari tabs": """
        on run argv
            set f to character id 31
            set r to character id 30
            set out to ""
            tell application "Safari"
                repeat with w in windows
                    try
                        set a to index of current tab of w
                        repeat with t in tabs of w
                            set u to URL of t
                            if u is missing value then set u to ""
                            set out to out & (id of w) & f & (index of t) & f & ((index of t) is a) & f & (name of t) & f & u & r
                        end repeat
                    end try
                end repeat
            end tell
            return out
        end run
        """,
        "safari tab": """
        on run argv
            tell application "Safari"
                repeat with w in windows
                    if (id of w as text) is item 2 of argv then
                        set t to tab ((item 3 of argv) as integer) of w
                        if (URL of t) is not item 4 of argv then return "moved"
                        if item 1 of argv is "close" then
                            close t
                        else
                            set current tab of w to t
                            set index of w to 1
                            activate
                        end if
                        return "ok"
                    end if
                end repeat
            end tell
            return "moved"
        end run
        """,
        "note add": """
        on run argv
            tell application "Notes"
                if item 2 of argv is "" then
                    set n to make new note with properties {body:item 1 of argv}
                else
                    set n to make new note at folder (item 2 of argv) with properties {body:item 1 of argv}
                end if
                return id of n
            end tell
        end run
        """,
        "note remove": """
        on run argv
            tell application "Notes" to delete note id (item 1 of argv)
        end run
        """,
        "notes find": """
        on run argv
            set f to character id 31
            set r to character id 30
            set out to ""
            set q to item 1 of argv
            set most to (item 2 of argv) as integer
            tell application "Notes"
                set found to (every note whose name contains q and password protected is false)
                if (count of found) < most then
                    repeat with n in (every note whose plaintext contains q and password protected is false)
                        if (count of found) ≥ most then exit repeat
                        if name of n does not contain q then set end of found to contents of n
                    end repeat
                end if
                repeat with i from 1 to count of found
                    if i > most then exit repeat
                    set n to item i of found
                    set t to plaintext of n
                    if (count of t) > 1500 then set t to (text 1 thru 1500 of t) & "…"
                    set out to out & (name of n) & f & ((modification date of n) as «class isot» as string) & f & t & r
                end repeat
            end tell
            return out
        end run
        """,
        "message send": """
        on run argv
            tell application "Messages"
                if item 3 of argv is "sms" then
                    set a to first account whose service type is SMS and enabled is true
                else
                    set a to first account whose service type is iMessage and enabled is true
                end if
                send (item 1 of argv) to participant (item 2 of argv) of a
            end tell
            return "ok"
        end run
        """,
    ]

    /// `app`: whose permission is needed (System Settings › Automation).
    static func run(_ name: String, _ args: [String], app: String, seconds: Double? = nil, _ call: MacCall) throws -> String {
        guard let script = all[name] else { throw C9Error("No script “\(name)”.") }
        if KeptOut.has(app) { throw C9Error("Not done: \(KeptOut.why(MacApps.name(ofBundle: app))).") }       // also an undo, or a card that asks by itself
        let limit = max(try MacAccess.automation(app), seconds ?? 10)
        // "-": the script comes on standard input, and everything after it is an argument, even with a dash in front.
        let r = try MacChild.run("/usr/bin/osascript", ["-"] + args, input: script, seconds: limit, call)
        if r.status == 0 { return r.text.hasSuffix("\n") ? String(r.text.dropLast()) : r.text }
        let who = MacApps.name(ofBundle: app)
        if r.error.contains("-1743") { throw C9Error("Claude9 is not allowed to work with \(who). Turn it on in System Settings › Privacy & Security › Automation, under Claude9.") }
        if r.error.contains("-600") || r.error.contains("-609") { throw C9Error("\(who) is not open.") }
        if r.error.contains("-1712") { throw C9Error("\(who) did not answer in time.") }
        // The app's own words without the script's line numbers.
        let why = r.error.replacingOccurrences(of: #"^.*execution error: "#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        throw C9Error("\(who) did not do it: \(clean(why, 160))")
    }
    static func rows(_ s: String) -> [[String]] { s.components(separatedBy: row).filter { !$0.isEmpty }.map { $0.components(separatedBy: field) } }
}

// MARK: - apps

enum MacApps {
    private static let lock = NSLock()
    private static var owners: [String: String?] = [:]
    private static var installedCache: (list: [(name: String, url: URL)], at: UInt64)?

    static func blocked(_ p: AppPolicy) -> Bool { if case .blocked = p { return true }; return false }

    /// The person has shut an app, or lets it be used again: whose program a file is gets named by the new rules.
    static func rulesChanged() { lock.lock(); owners = [:]; installedCache = nil; lock.unlock() }

    /// The app a program file belongs to (helpers count for the app around them); nil for a private app.
    static func owner(ofProgram path: String) -> String? {
        var key = path
        if let r = path.range(of: ".app/") { key = String(path[..<r.lowerBound]) + ".app" }
        lock.lock(); defer { lock.unlock() }
        if let o = owners[key] { return o }
        let u = URL(fileURLWithPath: key), name = key.hasSuffix(".app") ? u.deletingPathExtension().lastPathComponent : u.lastPathComponent
        let out: String? = blocked(appPolicy(bundle: key.hasSuffix(".app") ? Bundle(url: u)?.bundleIdentifier ?? "" : "", name: name)) ? nil : name
        if owners.count > 2000 { owners.removeAll() }
        owners[key] = out
        return out
    }
    static func name(ofBundle b: String) -> String {
        if b == "com.apple.systemevents" { return "System Events" }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: b)?.deletingPathExtension().lastPathComponent ?? b
    }

    /// The place of the best match in a list of names: the same, then one that starts with it, then one that has it.
    static func best(_ q: String, _ names: [String]) -> Int? {
        let k = MacArgs.key(q); guard !k.isEmpty else { return nil }
        let n = names.map { MacArgs.key($0) }
        if let i = n.firstIndex(of: k) ?? n.firstIndex(where: { $0.hasPrefix(k) }) ?? n.firstIndex(where: { $0.contains(k) }) { return i }
        let words = q.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        return words.isEmpty ? nil : names.firstIndex { let l = $0.lowercased(); return words.allSatisfy { l.contains($0) } }
    }

    /// Apps with a Dock icon that are running. Private ones are left out.
    static func running() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated && !blocked(cachedPolicy($0.processIdentifier)) }
    }
    /// Those the person keeps Claude9 out of as well: to bring them forward, hide, arrange or quit them.
    /// (Not one that is shut anyway, such as a password app: their list does not open it.)
    private static func present() -> [NSRunningApplication] {
        running() + NSWorkspace.shared.runningApplications.filter { a in
            let id = a.bundleIdentifier ?? ""
            return a.activationPolicy == .regular && !a.isTerminated && KeptOut.has(id) && !blocked(handling(bundle: id, name: a.localizedName ?? ""))
        }
    }
    /// The app on the person's list that goes by this name. Then it is meant, and not another one that is called something like it.
    private static func listed(_ q: String) -> (id: String, name: String)? {
        guard KeptOut.some else { return nil }
        let q = nickname(q), k = MacArgs.key(q.hasSuffix(".app") ? String(q.dropLast(4)) : q)
        if k.isEmpty { return nil }
        let l = KeptOut.list.filter { $0.id.lowercased() == q.lowercased() || MacArgs.key($0.name) == k || MacArgs.key(Trail.short(KeptOut.bare($0.name))) == k }
        // Two of the same name: the one that is open, else the app itself (a web app has the longer id).
        return l.count < 2 ? l.first : l.first { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.id).isEmpty } ?? l.min { $0.id.count < $1.id.count }
    }
    /// Those that may be opened: also one the person keeps Claude9 out of, so that nobody takes another app or a web page for it.
    static func installed() -> [(name: String, url: URL)] {
        lock.lock(); defer { lock.unlock() }
        if let c = installedCache, nowNs() - c.at < 60_000_000_000 { return c.list }
        var out: [(String, URL)] = [], seen = Set<String>()
        let fm = FileManager.default
        for dir in ["/Applications", NSHomeDirectory() + "/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities", "/System/Library/CoreServices/Applications"] {
            for item in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] {
                var found = [URL(fileURLWithPath: dir).appendingPathComponent(item)]
                if !item.contains("."), dir != "/System/Library/CoreServices/Applications" {           // a folder of apps, such as "Adobe"
                    found = ((try? fm.contentsOfDirectory(atPath: found[0].path)) ?? []).map { found[0].appendingPathComponent($0) }
                }
                for u in found where u.pathExtension == "app" {
                    let name = u.deletingPathExtension().lastPathComponent
                    guard !blocked(handling(bundle: Bundle(url: u)?.bundleIdentifier ?? "", name: name)), seen.insert(name).inserted else { continue }
                    out.append((name, u))
                }
            }
        }
        let finder = "/System/Library/CoreServices/Finder.app"
        out.append(("Finder", URL(fileURLWithPath: finder)))
        out.sort { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
        installedCache = (out, nowNs())
        return out
    }
    private static let nicknames = ["vscode": "Visual Studio Code", "vs code": "Visual Studio Code", "code": "Visual Studio Code", "chrome": "Google Chrome", "word": "Microsoft Word",
                                    "excel": "Microsoft Excel", "powerpoint": "Microsoft PowerPoint", "outlook": "Microsoft Outlook", "teams": "Microsoft Teams",
                                    "settings": "System Settings", "system preferences": "System Settings", "imessage": "Messages", "itunes": "Music", "apple music": "Music"]
    static func nickname(_ q: String) -> String { nicknames[q.lowercased().trimmingCharacters(in: .whitespaces)] ?? q }

    private static var faces: [URL: (id: String, name: String)] = [:]         // under the lock
    /// All of them with the names they go by: the one shown (Kalender) and their file's (Calendar). Those that run from somewhere
    /// else are in it too, and those the person keeps Claude9 out of, which are left out everywhere else.
    static func named() -> [KeptOut.Known] {
        let ws = NSWorkspace.shared, running = ws.runningApplications.filter { $0.activationPolicy == .regular && !blocked(handling(bundle: $0.bundleIdentifier ?? "", name: $0.localizedName ?? "")) }
        let urls = installed().map(\.url) + running.compactMap(\.bundleURL) + KeptOut.list.compactMap { ws.urlForApplication(withBundleIdentifier: $0.id) }
        var out: [KeptOut.Known] = []
        for u in urls {
            let face: (id: String, name: String)
            if let f = lock.withLock({ faces[u] }) { face = f } else {
                let n = (try? u.resourceValues(forKeys: [.localizedNameKey]))?.localizedName ?? u.lastPathComponent
                face = (Bundle(url: u)?.bundleIdentifier ?? "", n.hasSuffix(".app") ? String(n.dropLast(4)) : n)
                lock.withLock { faces[u] = face }
            }
            if !face.id.isEmpty { out.append((face.id, face.name, u.deletingPathExtension().lastPathComponent)) }
        }
        // What a running app calls itself can be shorter than both: Visual Studio Code.app is “Code”.
        return out + running.compactMap { a in a.bundleIdentifier.map { ($0, a.localizedName ?? "", "") } }
    }

    /// By name or bundle id, among the installed apps. Never by path: that could point at any program on the disk.
    static func find(_ q: String) throws -> URL? {
        let q = nickname(q)
        if case .blocked(let why) = handling(bundle: q, name: q) { throw C9Error("Not done: \(why)") }
        if let l = listed(q), let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: l.id) {
            if case .blocked(let why) = handling(bundle: l.id, name: l.name) { throw C9Error("Not done: \(why)") }
            return u
        }
        let all = installed()
        if q.contains("."), let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: q), all.contains(where: { $0.url.lastPathComponent == u.lastPathComponent }) { return u }
        return best(q.hasSuffix(".app") ? String(q.dropLast(4)) : q, all.map(\.name)).map { all[$0].url }
    }
    /// By the name an app shows, or by its file's: "Visual Studio Code" shows itself as "Code".
    static func match(_ q: String, _ all: [(name: String, file: String)]) -> Int? {
        let long = nickname(q)
        return best(long, all.map(\.name)) ?? best(long, all.map(\.file)) ?? best(q, all.map(\.name))
    }
    /// The running app of that name; nil when it is not open. Throws when Claude9 may not operate it. `kept`: it is only opened,
    /// hidden, arranged or quit, which is still done with an app that the person keeps Claude9 out of.
    static func opened(_ q: String, kept: Bool = false) throws -> NSRunningApplication? {
        let all = present()
        if case .blocked(let why) = appPolicy(bundle: "", name: q) { throw C9Error("Not done: \(why)") }
        if let l = listed(q) {
            guard kept else { throw C9Error("Not done: \(KeptOut.why(l.name)).") }
            return all.first { $0.bundleIdentifier == l.id }
        }
        guard let i = all.firstIndex(where: { $0.bundleIdentifier?.lowercased() == q.lowercased() })
                ?? match(q, all.map { ($0.localizedName ?? "", $0.bundleURL?.deletingPathExtension().lastPathComponent ?? "") }) else { return nil }
        if !kept, KeptOut.has(all[i].bundleIdentifier ?? "") { throw C9Error("Not done: \(KeptOut.why(all[i].localizedName ?? "")).") }
        if case .readOnly(let why) = cachedPolicy(all[i].processIdentifier) { throw C9Error("Not done: \(why)") }
        return all[i]
    }
    static func operable(_ q: String, kept: Bool = false) throws -> NSRunningApplication {
        guard let a = try opened(q, kept: kept) else { throw C9Error("No open app is called “\(clean(q, 40))”. Open are: \(running().compactMap(\.localizedName).sorted().joined(separator: ", ")).") }
        return a
    }
    /// The app in front, when Claude9 may operate it. A private one is not named. For arranging it only: also one that the
    /// person keeps Claude9 out of.
    static func front() throws -> NSRunningApplication {
        guard let f = NSWorkspace.shared.frontmostApplication else { throw C9Error("No app is in front. Name one with app.") }
        if let id = f.bundleIdentifier, KeptOut.has(id), !blocked(handling(bundle: id, name: f.localizedName ?? "")) { return f }
        switch cachedPolicy(f.processIdentifier) {
        case .blocked: throw C9Error("The app in front is one Claude9 does not operate. Name another with app.")
        case .readOnly(let why): throw C9Error("Not done: \(why)")
        default: return f
        }
    }

    fileprivate static func quit(_ names: [String], force: Bool, _ call: MacCall) throws -> MacResult {
        let apps = try names.map { try operable($0, kept: true) }
        if apps.contains(where: { $0.bundleIdentifier == "com.apple.finder" }) { throw C9Error("The Finder is always open; macOS does not let it quit.") }
        var gone: [URL] = [], stay: [String] = []
        for a in apps {
            try call.check()
            _ = force ? a.forceTerminate() : a.terminate()
        }
        _ = try call.until(6) { apps.allSatisfy(\.isTerminated) }
        for a in apps { if a.isTerminated { if let u = a.bundleURL { gone.append(u) } } else { stay.append(a.localizedName ?? "App") } }
        var t = gone.isEmpty ? "" : gone.map { $0.deletingPathExtension().lastPathComponent }.joined(separator: ", ") + (gone.count == 1 ? " has quit." : " have quit.")
        if !stay.isEmpty { t += " \(stay.joined(separator: ", ")) \(stay.count == 1 ? "is" : "are") still open, probably asking about something that is not saved." }
        return MacResult(t.trimmingCharacters(in: .whitespaces), undo: gone.isEmpty ? nil : {
            for u in gone { let c = NSWorkspace.OpenConfiguration(); c.activates = false; NSWorkspace.shared.openApplication(at: u, configuration: c) }
        })
    }
    fileprivate static func hide(_ names: [String], others: Bool, _ call: MacCall) throws -> MacResult {
        var list: [NSRunningApplication]
        if others {
            let keep = Set(try names.map { try operable($0, kept: true).processIdentifier } + (names.isEmpty ? [NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0] : []))
            list = present().filter { !keep.contains($0.processIdentifier) }
        } else { list = try names.map { try operable($0, kept: true) } }
        list = list.filter { a in if a.isHidden { return false }; if case .readOnly = cachedPolicy(a.processIdentifier) { return false }; return true }
        if list.isEmpty { return MacResult("Nothing to hide.") }
        for a in list { try call.check(); a.hide() }
        return MacResult("Hidden: \(list.compactMap(\.localizedName).joined(separator: ", ")).", undo: { for a in list { a.unhide() } })
    }
    /// Brings an app to the front, starting it when needed.
    fileprivate static func show(_ q: String, _ call: MacCall) throws -> MacResult {
        guard let u = try (try? operable(q, kept: true))?.bundleURL ?? find(q) else { throw C9Error("No app is called “\(clean(q, 40))”.") }
        let before = NSWorkspace.shared.frontmostApplication
        let how = try MacOpen.app(u, front: true, call)
        return MacResult("\(u.deletingPathExtension().lastPathComponent) \(how).", undo: { if let b = before, !b.isTerminated { b.activate() } })
    }
}

// MARK: - windows

enum MacWindows {
    static let spots = ["left/lefthalf", "right/righthalf", "top/tophalf", "bottom/bottomhalf", "top left/upper left", "top right/upper right", "bottom left/lower left", "bottom right/lower right",
                        "left third/first third", "middle third/center third/centre third", "right third/last third", "left two thirds", "right two thirds",
                        "full/fill/maximize/maximise/big", "centre/center/middle", "minimise/minimize", "restore/unminimize/unminimise", "full screen", "exit full screen", "next display/next screen/other display"]

    /// Where a window goes, in the space `a` that the menu bar and the Dock leave free. nil: not a place.
    static func frame(_ spot: String, in a: CGRect, size s: CGSize) -> CGRect? {
        func part(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            // Edges are rounded, not sizes, so that neighbours meet without a gap.
            let l = (a.minX + a.width * x).rounded(), t = (a.minY + a.height * y).rounded()
            return CGRect(x: l, y: t, width: (a.minX + a.width * (x + w)).rounded() - l, height: (a.minY + a.height * (y + h)).rounded() - t)
        }
        switch spot {
        case "left": return part(0, 0, 0.5, 1)
        case "right": return part(0.5, 0, 0.5, 1)
        case "top": return part(0, 0, 1, 0.5)
        case "bottom": return part(0, 0.5, 1, 0.5)
        case "top left": return part(0, 0, 0.5, 0.5)
        case "top right": return part(0.5, 0, 0.5, 0.5)
        case "bottom left": return part(0, 0.5, 0.5, 0.5)
        case "bottom right": return part(0.5, 0.5, 0.5, 0.5)
        case "left third": return part(0, 0, 1 / 3, 1)
        case "middle third": return part(1 / 3, 0, 1 / 3, 1)
        case "right third": return part(2 / 3, 0, 1 / 3, 1)
        case "left two thirds": return part(0, 0, 2 / 3, 1)
        case "right two thirds": return part(1 / 3, 0, 2 / 3, 1)
        case "full": return part(0, 0, 1, 1)
        case "centre":
            let w = min(s.width, a.width), h = min(s.height, a.height)
            return CGRect(x: (a.midX - w / 2).rounded(), y: (a.midY - h / 2).rounded(), width: w, height: h)
        default: return nil
        }
    }
    /// The places for two, three or four apps next to each other.
    static func share(_ n: Int) -> [String] {
        n == 2 ? ["left", "right"] : n == 3 ? ["left third", "middle third", "right third"] : ["top left", "top right", "bottom left", "bottom right"]
    }

    struct Win { let el: AXUIElement; let app: NSRunningApplication; let title: String; let frame: CGRect; let minimised: Bool; let full: Bool }

    private static func trusted() throws {
        guard axTrusted() else { throw C9Error("Claude9 has no Accessibility permission yet. Turn Claude9 on in System Settings › Privacy & Security › Accessibility.") }
    }
    fileprivate static func of(_ app: NSRunningApplication, named: Bool = true) -> [Win] {
        let root = appElement(app.processIdentifier)
        return ((axAttr(root, "AXWindows") as? [AXUIElement]) ?? []).compactMap { w in
            guard let f = axFrame(w) else { return nil }
            let sub = axString(w, "AXSubrole") ?? ""
            guard sub == "AXStandardWindow" || sub == "AXDialog" || sub == "AXFullScreenWindow" || sub.isEmpty, f.width > 40, f.height > 40 else { return nil }
            return Win(el: w, app: app, title: named ? axString(w, "AXTitle") ?? "" : "", frame: f, minimised: axBool(w, "AXMinimized"), full: axBool(w, "AXFullScreen"))
        }
    }
    /// Every app is asked at the same time, so one that is busy costs its 0.4 seconds only once.
    fileprivate static func list(_ apps: [NSRunningApplication], _ call: MacCall) throws -> [Win] {
        try trusted()
        return try call.work(5, "The open apps") { _ in
            let l = NSLock(); var out = [Int: [Win]]()
            DispatchQueue.concurrentPerform(iterations: apps.count) { i in let w = of(apps[i]); l.lock(); out[i] = w; l.unlock() }
            return (0..<apps.count).flatMap { out[$0] ?? [] }
        }
    }
    private static func pick(_ app: NSRunningApplication, title: String?) throws -> Win {
        try trusted()
        let shut = KeptOut.has(app.bundleIdentifier ?? ""), all = of(app, named: !shut), name = app.localizedName ?? "The app"
        guard !all.isEmpty else { throw C9Error("\(name) has no window open here.") }
        // Its titles are not read, and whether there is one of that name is not told either. Its front window can be arranged.
        if shut, title != nil { throw C9Error("Not done: \(KeptOut.why(name)). Without window, the one in front is arranged.") }
        if let title {
            guard let i = MacApps.best(title, all.map(\.title)) else { throw C9Error("\(name) has no window called “\(clean(title, 40))”. There is: \(all.map { "“\(clean($0.title, 40))”" }.joined(separator: ", ")).") }
            return all[i]
        }
        let root = appElement(app.processIdentifier)
        if let f = axElement(root, "AXFocusedWindow") ?? axElement(root, "AXMainWindow"), let w = all.first(where: { CFEqual($0.el, f) }) { return w }
        return all.first { !$0.minimised } ?? all[0]
    }

    /// The free space of every screen, counted from the top left as windows are, the main screen first.
    private static func areas(_ call: MacCall) throws -> [(whole: CGRect, free: CGRect)] {
        try call.onMain {
            let h = NSScreen.screens.first?.frame.maxY ?? 0
            func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height) }
            return NSScreen.screens.map { (flip($0.frame), flip($0.visibleFrame)) }
        }
    }
    static func screen(for w: CGRect, among a: [CGRect]) -> Int {
        func shared(_ r: CGRect) -> CGFloat { let i = r.intersection(w); return i.isNull ? 0 : i.width * i.height }
        return a.indices.max { shared(a[$0]) < shared(a[$1]) } ?? 0
    }
    private static func set(_ w: AXUIElement, _ f: CGRect, _ app: NSRunningApplication) {
        // Chrome and others slide their windows slowly while this is on, and end up somewhere else.
        let root = appElement(app.processIdentifier), fancy = axBool(root, "AXEnhancedUserInterface")
        if fancy { axSet(root, "AXEnhancedUserInterface", kCFBooleanFalse) }
        defer { if fancy { axSet(root, "AXEnhancedUserInterface", kCFBooleanTrue) } }
        var p = f.origin, s = f.size
        guard let pos = AXValueCreate(.cgPoint, &p), let size = AXValueCreate(.cgSize, &s) else { return }
        axSet(w, "AXSize", size); axSet(w, "AXPosition", pos); axSet(w, "AXSize", size)     // the first size may be cut by the old screen
    }
    /// Leaving full screen is an animation; a window cannot be placed before it is over.
    private static func normal(_ w: Win, _ call: MacCall) throws {
        if w.minimised { axSet(w.el, "AXMinimized", kCFBooleanFalse) }
        if w.full {
            axSet(w.el, "AXFullScreen", kCFBooleanFalse)
            _ = try call.until(2.5, every: 50) { !axBool(w.el, "AXFullScreen") }
            try call.pause(0.7)
        }
    }
    private static func back(_ w: Win) -> () -> Void {
        {
            if !w.full { axSet(w.el, "AXFullScreen", kCFBooleanFalse); set(w.el, w.frame, w.app) }
            if w.minimised { axSet(w.el, "AXMinimized", kCFBooleanTrue) }
            if w.full { axSet(w.el, "AXFullScreen", kCFBooleanTrue) }
        }
    }

    fileprivate static func place(_ q: String?, title: String?, _ spot: String, _ call: MacCall) throws -> MacResult {
        let app = try q.map { try MacApps.operable($0, kept: true) } ?? MacApps.front()
        let w = try pick(app, title: title), name = app.localizedName ?? "The window", undo = back(w)
        switch spot {
        case "minimise": axSet(w.el, "AXMinimized", kCFBooleanTrue); return MacResult("\(name) is minimised.", undo: undo)
        case "restore": try normal(w, call); return MacResult("\(name) is back.", undo: undo)
        case "full screen":
            guard axSet(w.el, "AXFullScreen", kCFBooleanTrue) else { throw C9Error("\(name) has no full screen for this window.") }
            return MacResult("\(name) is in full screen.", undo: undo)
        case "exit full screen": try normal(w, call); return MacResult("\(name) has left full screen.", undo: undo)
        default: break
        }
        try normal(w, call)
        let screens = try areas(call), at = screen(for: w.frame, among: screens.map(\.whole))
        var to: CGRect
        if spot == "next display" {
            guard screens.count > 1 else { throw C9Error("There is only one screen.") }
            let a = screens[at].free, b = screens[(at + 1) % screens.count].free
            to = CGRect(x: b.minX + (w.frame.minX - a.minX) / a.width * b.width, y: b.minY + (w.frame.minY - a.minY) / a.height * b.height,
                        width: min(w.frame.width, b.width), height: min(w.frame.height, b.height)).integral
            to.origin.x = min(max(to.minX, b.minX), b.maxX - to.width); to.origin.y = min(max(to.minY, b.minY), b.maxY - to.height)
        } else {
            guard screens.indices.contains(at), let f = frame(spot, in: screens[at].free, size: w.frame.size) else { throw C9Error("“\(spot)” is not a place.") }
            to = f
        }
        set(w.el, to, app)
        let now = axFrame(w.el) ?? to
        let off = abs(now.width - to.width) > 12 || abs(now.height - to.height) > 12
        return MacResult("\(name) is at \(spot)." + (off ? " It keeps a size of its own (\(Int(now.width))x\(Int(now.height)))." : ""), undo: undo)
    }

    fileprivate static func side(_ names: [String], _ call: MacCall) throws -> MacResult {
        guard (2...4).contains(names.count) else { throw C9Error("Name two to four apps.") }
        try trusted()           // before any app is started for nothing
        var wins: [Win] = []
        for q in names {
            var app = try MacApps.opened(q, kept: true)
            if app == nil {
                guard let u = try MacApps.find(q) else { throw C9Error("No app is called “\(clean(q, 40))”.") }
                try MacOpen.app(u, front: false, call)
                app = try MacApps.operable(u.deletingPathExtension().lastPathComponent, kept: true)
            }
            guard let app else { continue }
            if app.isHidden { app.unhide() }
            _ = try call.until(5, every: 80) { !of(app, named: false).isEmpty }
            let w = try pick(app, title: nil)
            if wins.contains(where: { $0.app == app }) { throw C9Error("\(app.localizedName ?? "An app") is named twice.") }
            wins.append(w)
        }
        let screens = try areas(call)
        guard let first = wins.first, !screens.isEmpty else { throw C9Error("No screen was found.") }
        let free = screens[screen(for: first.frame, among: screens.map(\.whole))].free
        for (w, spot) in zip(wins, share(wins.count)) {
            try call.check()
            try normal(w, call)
            if let f = frame(spot, in: free, size: w.frame.size) { set(w.el, f, w.app) }
            AXUIElementPerformAction(w.el, "AXRaise" as CFString)
        }
        for w in wins.reversed() { w.app.activate(); usleep(40_000) }
        return MacResult(wins.compactMap { $0.app.localizedName }.joined(separator: ", ") + " stand side by side.", undo: { for w in wins { back(w)() } })
    }
}

// MARK: - opening things

enum MacOpen {
    enum What: Equatable { case web(URL), file(URL), app(URL) }

    private static let endings: Set<String> = ["pdf", "txt", "md", "doc", "docx", "xls", "xlsx", "csv", "ppt", "pptx", "pages", "numbers", "key", "png", "jpg", "jpeg", "gif", "heic", "zip", "mov", "mp4", "mp3",
                                               "wav", "swift", "py", "js", "ts", "json", "html", "css", "sh", "rtf", "app", "dmg", "command", "webloc"]
    static func search(_ q: String) -> URL? {
        var c = URLComponents(string: "https://www.google.com/search")
        c?.queryItems = [URLQueryItem(name: "q", value: q)]
        let q = c?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        c?.percentEncodedQuery = q
        return c?.url
    }
    /// A web address, or nil. Only http and https: other kinds of address make apps do things (call, pay, run).
    static func web(_ s: String) throws -> URL? {
        let l = s.lowercased()
        if l.hasPrefix("http://") || l.hasPrefix("https://") {
            guard let u = URL(string: s) ?? s.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init(string:)), u.host?.isEmpty == false else { throw C9Error("“\(clean(s, 80))” is not a web address.") }
            return u
        }
        if !l.hasPrefix("localhost:"), l.range(of: "^[a-z][a-z0-9+.-]*:(?!\\d)", options: .regularExpression) != nil, !l.hasPrefix("file:") {
            throw C9Error("Claude9 opens web addresses (http, https), files, folders and apps, but no “\(clean(String(s.prefix { $0 != ":" }), 20)):” addresses.")
        }
        guard !l.contains(" "), l.range(of: "^(localhost|([a-z0-9-]+\\.)+[a-z]{2,24})(:\\d{2,5})?([/?#].*)?$", options: .regularExpression) != nil else { return nil }
        let host = l.prefix { !"/:?#".contains($0) }
        if host == l, let e = host.split(separator: ".").last, endings.contains(String(e)) { return nil }      // "report.pdf" is a file
        return URL(string: (host == "localhost" ? "http://" : "https://") + s)
    }
    static func sort(_ what: String) throws -> What {
        let s = what.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasPrefix("search:") {
            let q = s.dropFirst(7).trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty, let u = search(q) else { throw C9Error("open: what should be searched for?") }
            return .web(u)
        }
        if s.hasPrefix("/") || s.hasPrefix("~") || s.lowercased().hasPrefix("file:") { return .file(try MacFiles.place(s, .read)) }
        if let u = try web(s) { return .web(u) }
        if !s.contains("/"), let a = try MacApps.find(s) { return .app(a) }
        if let f = try? MacFiles.place(s, .read) { return .file(f) }
        throw C9Error("Nothing called “\(clean(s, 60))” was found: no app, and no file in your home folder, Desktop, Documents or Downloads. Give a full path, or use find first.")
    }

    private static let editors: Set<String> = ["com.apple.TextEdit", "com.microsoft.VSCode", "com.apple.dt.Xcode", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed", "com.panic.Nova", "com.sublimetext.4", "com.barebones.bbedit", "com.coteditor.CotEditor"]
    private static let running: Set<String> = ["command", "tool", "terminal", "workflow", "action", "scpt", "scptd", "applescript", "jar", "pkg", "mpkg", "app", "shortcut", "mobileconfig", "fileloc", "inetloc", "webloc",
                                               "prefpane", "url", "afploc", "ftploc", "vncloc", "alfredworkflow", "tcsh", "bundle", "plugin", "kext", "saver", "wflow", "osax", "dylib", "sh", "zsh", "bash", "csh", "fish", "ksh", "py", "pyw", "rb", "pl", "php", "ps1", "exe", "msi", "bat"]
    /// Terminals, code editors and System Settings: the apps the rest of Claude9 is careful with.
    static func hostsPrograms(_ p: AppPolicy) -> Bool { switch p { case .normal, .readOnly, .blocked: return false; default: return true } }

    /// Why opening this file could run something. Claude can write files, so opening one must never be a way to run it.
    static func runs(_ f: URL, in app: String?) -> String? {
        if let app, editors.contains(app) { return nil }
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: f.path, isDirectory: &dir) else { return nil }
        let e = f.pathExtension.lowercased(), t = UTType(filenameExtension: e)
        if running.contains(e) || (t?.conforms(to: .executable) ?? false) || (t?.conforms(to: .shellScript) ?? false) { return "it can run commands" }
        if dir.boolValue { return nil }
        if access(f.path, X_OK) == 0, t == nil || t!.identifier.hasPrefix("dyn.") { return "it is a program" }
        return nil
    }

    /// Opens a file, folder or address with an app, or with the app macOS uses for it.
    fileprivate static func open(_ a: MacArgs, _ call: MacCall) throws -> MacResult {
        let what = try sort(a.text("what") ?? ""), with = try a.text("in").map { q -> URL in
            guard let u = try MacApps.find(q) else { throw C9Error("No app is called “\(clean(q, 40))”.") }
            return u
        }
        let url: URL
        switch what {
        case .app(let u):
            if with != nil { throw C9Error("“\(u.deletingPathExtension().lastPathComponent)” is an app and cannot be opened in another one.") }
            return MacResult("\(u.deletingPathExtension().lastPathComponent) \(try app(u, front: !(a.flag("background") ?? false), call)).")
        case .web(let u), .file(let u): url = u
        }
        let taker = with ?? NSWorkspace.shared.urlForApplication(toOpen: url), id = taker.flatMap { Bundle(url: $0)?.bundleIdentifier } ?? ""
        let name = taker?.deletingPathExtension().lastPathComponent ?? "its app"
        if case .blocked(let why) = handling(bundle: id, name: name) { throw C9Error("Not done: \(why)") }
        if case .file(let f) = what {
            if let why = runs(f, in: with == nil ? nil : id) { throw C9Error("Not opened: \(why). Claude9 opens documents, not programs. The person can open it, or name a text editor with in.") }
            if hostsPrograms(handling(bundle: id, name: name)), !editors.contains(id), (try? f.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory != true { throw C9Error("Not opened: \(name) could run it.") }
        }
        try call.check()
        let c = NSWorkspace.OpenConfiguration()
        c.activates = !(a.flag("background") ?? false)
        if c.activates { try call.whileTheyWrite() }
        let sem = DispatchSemaphore(value: 0)
        final class Box { var e: Error? }
        let box = Box(), done: (NSRunningApplication?, Error?) -> Void = { _, e in box.e = e; sem.signal() }
        if let with { NSWorkspace.shared.open([url], withApplicationAt: with, configuration: c, completionHandler: done) } else { NSWorkspace.shared.open(url, configuration: c, completionHandler: done) }
        let answered = try call.wait(sem, 10)
        if let e = box.e { throw C9Error("macOS did not open it: \(e.localizedDescription)") }
        // It is open for the person. Whoever wants to read the page as well learns at once where that works.
        let shut = what == .web(url) && KeptOut.has(id) ? " It cannot be read or used there: the user keeps Claude9 out of \(name). For that, open it in another browser (in:)." : ""
        return MacResult("\(what == .web(url) ? url.host ?? "The page" : url.lastPathComponent) \(answered ? "is open" : "is being opened") in \(name).\(shut)")
    }
    /// Starts an app or brings it forward. Returns how that went, as the end of a sentence.
    @discardableResult
    fileprivate static func app(_ u: URL, front: Bool, _ call: MacCall) throws -> String {
        let id = Bundle(url: u)?.bundleIdentifier ?? "", name = u.deletingPathExtension().lastPathComponent
        if case .blocked(let why) = handling(bundle: id, name: name) { throw C9Error("Not done: \(why)") }
        try call.check()
        let c = NSWorkspace.OpenConfiguration(); c.activates = front
        if front { try call.whileTheyWrite() }
        let sem = DispatchSemaphore(value: 0)
        final class Box { var e: Error? }
        let box = Box()
        NSWorkspace.shared.openApplication(at: u, configuration: c) { _, e in box.e = e; sem.signal() }
        guard try call.wait(sem, 10) else { return "is still starting" }
        if let e = box.e { throw C9Error("\(name) could not be opened: \(e.localizedDescription)") }
        return front ? "is in front" : "is open in the background"
    }
}

// MARK: - files

enum MacFiles {
    /// Both can be pointed at a made-up folder by a test.
    static var home = NSHomeDirectory()
    static var trashFolder: URL?            // nil: the real Trash

    enum Purpose { case read, new, item }   // read: must exist; new: must not matter; item: the thing itself, a link not followed

    /// Resolved path of the part that exists, plus the rest. nil: a link that leads nowhere.
    private static func real(_ p: String) -> String? {
        var rest: [String] = [], cur = p
        while true {
            if let r = realpath(cur, nil) { defer { Darwin.free(r) }; return ([String(cString: r)] + rest.reversed()).joined(separator: "/").replacingOccurrences(of: "//", with: "/") }
            var st = stat()
            if lstat(cur, &st) == 0 || cur == "/" { return nil }
            let u = URL(fileURLWithPath: cur)
            rest.append(u.lastPathComponent); cur = u.deletingLastPathComponent().path
        }
    }
    /// Why a (resolved) path is off limits; nil when it is fine. `reading`: it is only opened, read or copied from.
    static func refusal(_ path: String, reading: Bool = false) -> String? {
        let h = (real(home) ?? home).lowercased(), p = path.lowercased()
        let parts: [String]
        if p == h { return nil }
        if p.hasPrefix(h + "/") {
            parts = p.dropFirst(h.count + 1).split(separator: "/").map(String.init)
            // Claude9's own workspace is there too: what background jobs have made can be opened, and copied to the person.
            let own = reading && parts.starts(with: ["library", "application support", "claude9", "workspace"]) && parts.last != "jobs.json"
            if parts.first == "library", !own { return "Claude9 does not work inside your Library folder, where apps keep their data." }
        } else if p == "/users/shared" || p.hasPrefix("/users/shared/") {
            parts = p.split(separator: "/").dropFirst(2).map(String.init)
        } else if p.hasPrefix("/volumes/") {
            parts = p.split(separator: "/").dropFirst(2).map(String.init)
            if ["system", "library", "private", "usr", "bin", "sbin"].contains(parts.first ?? "") || p.range(of: "/users/[^/]+/library(/|$)", options: .regularExpression) != nil {
                return "Claude9 does not work inside system folders."
            }
        } else { return "Claude9 works with files in your home folder, in the shared folder and on connected disks only." }
        if parts.contains(where: { $0.hasPrefix(".") }) { return "Claude9 does not work with hidden files and folders." }
        if parts.contains(where: { s in [".photoslibrary", ".aplibrary", ".musiclibrary", ".tvlibrary", ".keychain", ".keychain-db"].contains { s.hasSuffix($0) } }) { return "Claude9 does not look inside app libraries." }
        if parts.contains(where: secret) { return "Claude9 does not touch files that hold keys or passwords." }
        return nil
    }
    private static let secretEnds: Set<String> = ["pem", "p12", "pfx", "p8", "pk8", "ppk", "jks", "keystore", "kdbx", "kdb", "1pux", "1pif", "agilekeychain", "opvault", "keychain", "gpg", "asc", "ovpn", "wallet"]
    /// Files that by their name hold keys or passwords. (.key is also a Keynote deck: `place` looks at how it starts.)
    static func secret(_ name: String) -> Bool {
        let n = name.lowercased(), e = (n as NSString).pathExtension, stem = (n as NSString).deletingPathExtension
        if secretEnds.contains(e) || n.hasPrefix(".env") || e == "env" { return true }
        if ["id_rsa", "id_dsa", "id_ecdsa", "id_ed25519", "credentials", "wallet.dat", "htpasswd", "netrc"].contains(where: { n == $0 || stem == $0 || stem.hasPrefix($0 + " ") }) { return true }
        let telling = ["(passwords?|passwort|passwörter|passwd|passcodes?|(^|[^a-z])logins)([^a-z]|$)", "(^|[^a-z])(seed|recovery|backup)[ _-]?(phrase|codes?|keys?)([^a-z]|$)",
                       "(bitwarden|lastpass|dashlane|keepass|nordpass|enpass|proton ?pass).*(export|vault|backup)"]       // what password apps call the lists they save
        if telling.contains(where: { n.range(of: $0, options: .regularExpression) != nil }) { return true }
        return ["json", "yml", "yaml", "toml", "ini", "cfg", "conf", "plist", "xml", "txt", ""].contains(e)
            && n.range(of: "(^|[^a-z])(secrets?|credentials?|api[ _-]?keys?|private[ _-]?key|service[ _-]?account|access[ _-]?tokens?)([^a-z]|$)", options: .regularExpression) != nil && !n.contains("santa")
    }

    /// Turns what Claude gives as a path into a file it may use, or says why not.
    static func place(_ raw: String, _ why: Purpose) throws -> URL {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasPrefix("file://") { s = URL(string: s)?.path ?? String(s.dropFirst(7)) }
        guard !s.isEmpty, s.count < 1024, !s.contains("\0") else { throw C9Error("That is not a path.") }
        if s == "~" { s = home } else if s.hasPrefix("~/") { s = home + s.dropFirst(1) }
        else if s.hasPrefix("~") { throw C9Error("Claude9 does not work in other people's home folders.") }
        if s.split(separator: "/").contains("..") { throw C9Error("Give the path without “..”.") }
        let fm = FileManager.default
        if !s.hasPrefix("/") {
            let near = [home + "/" + s] + ["Desktop", "Documents", "Downloads"].map { "\(home)/\($0)/\(s)" }
            if let hit = near.first(where: { fm.fileExists(atPath: $0) }) { s = hit }
            else if why == .new {
                let top = s.split(separator: "/").first.map(String.init) ?? s
                s = s.contains("/") && fm.fileExists(atPath: home + "/" + top) ? home + "/" + s : home + "/Desktop/" + s
            } else { throw C9Error("“\(clean(raw, 80))” was not found in your home folder, Desktop, Documents or Downloads. Give the full path, or use find.") }
        }
        while s.count > 1, s.hasSuffix("/") { s.removeLast() }
        // Judged before anything is asked about it, and again once links are resolved.
        if let no = refusal(s, reading: why == .read), !s.hasPrefix("/private/"), !s.hasPrefix("/tmp") { throw C9Error("Not done: \(no)") }
        let u = URL(fileURLWithPath: s)
        guard let r = why == .item ? real(u.deletingLastPathComponent().path).map({ ($0 == "/" ? "" : $0) + "/" + u.lastPathComponent }) : real(s) else { throw C9Error("“\(u.lastPathComponent)” is a link that leads nowhere.") }
        if let no = refusal(r, reading: why == .read) { throw C9Error("Not done: \(no)") }
        if why != .new {
            var st = stat()
            if lstat(r, &st) != 0 {
                if errno == EPERM || errno == EACCES { throw noAccess(u) }
                throw C9Error("There is no “\(clean(u.lastPathComponent, 60))” in \(short(u.deletingLastPathComponent())).")
            }
            if u.pathExtension.lowercased() == "key", st.st_mode & S_IFMT == S_IFREG, let f = FileHandle(forReadingAtPath: r) {
                defer { try? f.close() }
                if (try? f.read(upToCount: 5)) == Data("-----".utf8) { throw C9Error("Not done: Claude9 does not touch files that hold keys or passwords.") }
            }
        }
        return URL(fileURLWithPath: r)
    }
    static func noAccess(_ u: URL) -> C9Error {
        C9Error("macOS does not let Claude9 into \(short(u.deletingLastPathComponent())). Turn that folder on for Claude9 in System Settings › Privacy & Security › Files & Folders.")
    }
    /// With ~ for the home folder, as people write it.
    static func short(_ u: URL) -> String {
        let h = real(home) ?? home
        return u.path == h ? "your home folder" : u.path.hasPrefix(h + "/") ? "~" + u.path.dropFirst(h.count) : u.path
    }
    static func isFolder(_ u: URL) -> Bool { var d: ObjCBool = false; return FileManager.default.fileExists(atPath: u.path, isDirectory: &d) && d.boolValue }
    static func exists(_ u: URL) -> Bool { var st = stat(); return lstat(u.path, &st) == 0 }
    /// The home folder and the folders macOS made in it are used, never moved, renamed or thrown away.
    private static func movable(_ u: URL) throws {
        // In lower case: to the disk "~/desktop" is the Desktop too.
        let h = (real(home) ?? home).lowercased(), p = u.path.lowercased()
        let own = ["desktop", "documents", "downloads", "movies", "music", "pictures", "public", "applications"].map { h + "/" + $0 }
        if p == h || own.contains(p) || (p.hasPrefix("/volumes/") && u.pathComponents.count <= 3) || p == "/users/shared" { throw C9Error("Not done: “\(u.lastPathComponent)” belongs to macOS and stays where it is.") }
    }

    @discardableResult
    static func trash(_ u: URL) throws -> URL {
        if let t = trashFolder {
            let to = free(t.appendingPathComponent(u.lastPathComponent))
            try FileManager.default.moveItem(at: u, to: to)
            return to
        }
        var at: NSURL?
        try FileManager.default.trashItem(at: u, resultingItemURL: &at)
        return (at as URL?) ?? u
    }
    /// The same name with a number when it is taken.
    static func free(_ u: URL) -> URL {
        guard exists(u) else { return u }
        let dir = u.deletingLastPathComponent(), e = u.pathExtension, stem = u.deletingPathExtension().lastPathComponent
        for n in 2..<10_000 {
            let v = dir.appendingPathComponent("\(stem) \(n)" + (e.isEmpty ? "" : "." + e))
            if !exists(v) { return v }
        }
        return dir.appendingPathComponent(UUID().uuidString + (e.isEmpty ? "" : "." + e))
    }
    /// How a file is right now. When somebody has worked on it since, it is theirs, and taking back an old step does not touch it.
    private static func mark(_ u: URL) -> String {
        var s = stat()
        guard lstat(u.path, &s) == 0 else { return "" }
        return s.st_mode & S_IFMT == S_IFDIR ? "\(s.st_ino)" : "\(s.st_ino) \(s.st_size) \(s.st_mtimespec.tv_sec).\(s.st_mtimespec.tv_nsec)"
    }
    private static func made(_ u: URL) -> () throws -> Void {
        let then = mark(u)
        return {
            guard exists(u) else { return }
            guard mark(u) == then else { throw C9Error("“\(clean(u.lastPathComponent, 60))” has been changed since. I left it as it is.") }
            _ = try trash(u)
        }
    }

    // MARK: finding

    static let kinds = ["pdf", "image/images/picture/pictures/photo/photos", "video/videos/movie/movies", "music/audio/sound/song", "document/documents/doc/word", "text", "spreadsheet/spreadsheets/excel",
                        "presentation/presentations/slides/powerpoint", "code/source", "archive/zip", "folder/folders", "any/file/files"]
    private static func types(_ k: String) -> [String] {
        switch k {
        case "pdf": return ["com.adobe.pdf"]
        case "image": return ["public.image"]
        case "video": return ["public.movie"]
        case "music": return ["public.audio"]
        case "document": return ["com.adobe.pdf", "org.openxmlformats.wordprocessingml.document", "com.microsoft.word.doc", "com.apple.iwork.pages.sffpages", "com.apple.iwork.pages.pages", "public.rtf", "com.apple.rtfd", "org.oasis-open.opendocument.text"]
        case "text": return ["public.text"]
        case "spreadsheet": return ["public.spreadsheet", "public.comma-separated-values-text"]
        case "presentation": return ["public.presentation"]
        case "code": return ["public.source-code", "public.script"]
        case "archive": return ["public.archive"]
        case "folder": return ["public.folder"]
        default: return []
        }
    }
    private static func quoted(_ s: String) -> String {
        s.unicodeScalars.filter { $0.value >= 32 }.map { "\\\"*".unicodeScalars.contains($0) ? "\\\($0)" : String($0) }.joined()
    }
    /// Spotlight's question. Every word must be there, in any order; what the person said cannot change the question itself.
    static func question(name: String?, kind: String?, words: String?, since: Date?, until: Date?, opened: Bool = false) -> String {
        var parts: [String] = []
        let when = opened ? "kMDItemLastUsedDate" : "kMDItemContentModificationDate"
        for w in (name ?? "").split(separator: " ") { parts.append("kMDItemFSName == \"*\(quoted(String(w)))*\"cd") }
        for w in (words ?? "").split(separator: " ") { parts.append("kMDItemTextContent == \"\(quoted(String(w)))*\"cdw") }
        let t = types(kind ?? "any")
        if !t.isEmpty { parts.append("(" + t.map { "kMDItemContentTypeTree == \"\($0)\"" }.joined(separator: " || ") + ")") }
        let f = ISO8601DateFormatter()
        if let since { parts.append("\(when) >= $time.iso(\(f.string(from: since)))") }
        if let until { parts.append("\(when) < $time.iso(\(f.string(from: until)))") }
        if parts.isEmpty { parts.append("kMDItemFSName != \"\"") }       // everything; == "*" finds nothing
        return parts.joined(separator: " && ")
    }
    struct Found { let url: URL; let date: Date?; let size: Int64 }
    /// Newest first. Files that Claude9 does not touch are not named either.
    static func spotlight(_ question: String, in scope: [String], limit: Int, opened: Bool = false, over: () -> Bool = { false }, allowed: (String) -> Bool = { refusal($0) == nil }) throws -> [Found] {
        let by = (opened ? kMDItemLastUsedDate : kMDItemContentModificationDate) as CFString
        guard let q = MDQueryCreate(kCFAllocatorDefault, question as CFString, nil, [by] as CFArray) else { throw C9Error("Spotlight did not understand the question.") }
        MDQuerySetSearchScope(q, scope as CFArray, 0)
        MDQuerySetSortOptionFlagsForAttribute(q, by, UInt32(kMDQueryReverseSortOrderFlag.rawValue))
        guard MDQueryExecute(q, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { throw C9Error("Spotlight does not answer. It may be switched off or still building its list.") }
        MDQueryDisableUpdates(q)
        var out: [Found] = []
        for i in 0..<MDQueryGetResultCount(q) {
            if out.count >= limit || over() { break }
            guard let p = MDQueryGetResultAtIndex(q, i) else { continue }
            let item = unsafeBitCast(p, to: MDItem.self)
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String, allowed(path) else { continue }
            out.append(Found(url: URL(fileURLWithPath: path), date: MDItemCopyAttribute(item, by) as? Date, size: (MDItemCopyAttribute(item, kMDItemFSSize) as? NSNumber)?.int64Value ?? 0))
        }
        return out
    }
    /// For a folder Spotlight does not cover: names only, up to 3 seconds.
    static func walk(_ dir: URL, name: String?, kind: String?, since: Date?, until: Date?, limit: Int, over: () -> Bool) -> [Found] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .contentTypeKey, .isDirectoryKey]
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let words = (name ?? "").lowercased().split(separator: " "), want = types(kind ?? "any").compactMap { UTType($0) }, t0 = nowNs()
        var out: [Found] = [], seen = 0
        for case let u as URL in e {
            seen += 1
            if e.level == 1, refusal(u.path) != nil { e.skipDescendants(); continue }       // the Library, when it is not hidden
            if seen > 50_000 || msSince(t0) > 3000 || over() { break }
            let n = u.lastPathComponent.lowercased()
            guard words.allSatisfy({ n.contains($0) }) else { continue }
            if refusal(u.path) != nil { e.skipDescendants(); continue }
            guard let v = try? u.resourceValues(forKeys: Set(keys)) else { continue }
            if !want.isEmpty, !want.contains(where: { v.contentType?.conforms(to: $0) ?? false }) { continue }
            let d = v.contentModificationDate
            if let since, (d ?? .distantPast) < since { continue }
            if let until, (d ?? .distantFuture) >= until { continue }
            out.append(Found(url: u, date: d, size: Int64(v.fileSize ?? 0)))
        }
        return Array(out.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }.prefix(limit))
    }
    fileprivate static func lines(_ f: [Found]) -> String {
        f.map { x in "\(short(x.url))\(isFolder(x.url) ? "/" : "")" + (x.date.map { " | " + MacTime.text($0) } ?? "") + (x.size > 0 ? " | " + MacLoad.size(x.size) : "") }.joined(separator: "\n")
    }
    fileprivate static func find(_ a: MacArgs, recent: Bool, _ call: MacCall) throws -> MacResult {
        let dir = try a.text("in").map { try place($0, .read) }
        if let dir, !isFolder(dir) { throw C9Error("“\(dir.lastPathComponent)” is not a folder.") }
        let name = a.text("name"), kind = a.text("kind"), words = a.text("words"), limit = Int(a.num("count") ?? (recent ? 15 : 30))
        let since = a.date("since")?.date ?? (recent ? Date().addingTimeInterval(-30 * 86_400) : nil), until = a.date("until").map(MacTime.end)
        if !recent, name == nil, words == nil, kind == nil, since == nil, until == nil { throw C9Error("find needs a name, kind, words or a date.") }
        let base = dir?.path ?? home
        let found = try call.work(10, "Spotlight") { t -> [Found] in
            let hits = Result { try spotlight(question(name: name, kind: kind, words: words, since: since, until: until, opened: recent), in: [base], limit: limit, opened: recent, over: { t.over }) }
            if recent || words != nil { return try hits.get() }         // only Spotlight knows these; its silence is not "nothing found"
            if let h = try? hits.get(), !h.isEmpty { return h }
            return walk(URL(fileURLWithPath: base), name: name, kind: kind, since: since, until: until, limit: limit, over: { t.over })
        }
        return MacResult(found.isEmpty ? "Nothing found." : "\(found.count) found, newest first:\n" + lines(found))
    }
    fileprivate static func list(_ u: URL, _ call: MacCall) throws -> MacResult {
        guard isFolder(u) else { throw C9Error("“\(u.lastPathComponent)” is not a folder.") }
        return try call.work(10, "The folder") { _ in
            let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
            let items: [URL]
            do { items = try FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles) } catch { throw noAccess(u.appendingPathComponent("x")) }
            let f = items.filter { refusal($0.path, reading: true) == nil }.map { i -> Found in
                let v = try? i.resourceValues(forKeys: keys)
                return Found(url: i, date: v?.contentModificationDate, size: Int64(v?.fileSize ?? 0))
            }.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            return MacResult(f.isEmpty ? "\(short(u)) is empty." : "\(f.count) in \(short(u)), newest first:\n" + lines(Array(f.prefix(100))) + (f.count > 100 ? "\n… and \(f.count - 100) more. Use find to narrow it down." : ""))
        }
    }

    // MARK: reading

    static let readLimit = 20_000
    private static let privateKey = "-----BEGIN [A-Z ]*PRIVATE KEY( BLOCK)?-----"
    private static let tokens = "(sk-[A-Za-z0-9_-]{20,}|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|xox[abprs]-[A-Za-z0-9-]{20,}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{35})"

    /// The words in a file, whole. Throws for what has none, and for files that hold a private key.
    static func content(_ u: URL) throws -> String {
        guard !isFolder(u) || u.pathExtension.lowercased() == "rtfd" else { throw C9Error("“\(u.lastPathComponent)” is a folder. Use list folder.") }
        let e = u.pathExtension.lowercased(), size = ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? NSNumber)?.intValue ?? 0
        var text: String
        func rich(_ t: NSAttributedString.DocumentType) throws -> String {
            guard size < 100_000_000 else { throw C9Error("“\(u.lastPathComponent)” is too large to read.") }
            return try NSAttributedString(url: u, options: [.documentType: t], documentAttributes: nil).string
        }
        switch e {
        case "pdf":
            guard let d = PDFDocument(url: u) else { throw C9Error("“\(u.lastPathComponent)” could not be read as a PDF.") }
            if d.isLocked { throw C9Error("“\(u.lastPathComponent)” is protected with a password.") }
            text = (0..<d.pageCount).map { i in autoreleasepool { "[page \(i + 1)]\n" + (d.page(at: i)?.string ?? "") } }.joined(separator: "\n")
            if d.pageCount > 0, text.count < d.pageCount * 14 { throw C9Error("“\(u.lastPathComponent)” has \(d.pageCount) pages of pictures without text. Open it, or use words on a picture of a page.") }
        case "docx": text = try rich(.officeOpenXML)
        case "doc": text = try rich(.docFormat)
        case "rtf": text = try rich(.rtf)
        case "rtfd": text = try rich(.rtfd)
        case "odt": text = try rich(.openDocument)
        default:
            guard size < 50_000_000 else { throw C9Error("“\(u.lastPathComponent)” is too large to read (\(MacLoad.size(Int64(size)))).") }
            let d: Data
            do { d = try Data(contentsOf: u) } catch { if (error as? CocoaError)?.code == .fileReadNoPermission { throw noAccess(u) }; throw error }
            if d.starts(with: [0xFF, 0xFE]) || d.starts(with: [0xFE, 0xFF]) { text = String(data: d, encoding: .utf16) ?? "" }
            else if d.prefix(8000).contains(0) { throw C9Error("“\(u.lastPathComponent)” is not a text (\(UTType(filenameExtension: e)?.localizedDescription ?? "unknown kind")). Claude9 reads text, Markdown, code, PDF, Word and RTF.") }
            else { text = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .windowsCP1252) ?? String(decoding: d, as: UTF8.self) }
        }
        if text.range(of: privateKey, options: .regularExpression) != nil { throw C9Error("Not read: this file holds a private key.") }
        text = text.replacingOccurrences(of: tokens, with: "[key left out]", options: .regularExpression)
        return text.replacingOccurrences(of: "\r\n", with: "\n")
    }
    fileprivate static func read(_ u: URL, from: Int, count: Int, _ call: MacCall) throws -> MacResult {
        let t = try call.work(20, "The file") { _ in try content(u) }        // a long PDF takes a while
        let all = t.count
        guard all > 0 else { return MacResult("\(u.lastPathComponent) is empty.", file: u) }
        guard from < all else { throw C9Error("“\(u.lastPathComponent)” has only \(all) characters.") }
        let a = t.index(t.startIndex, offsetBy: from), b = t.index(a, offsetBy: min(count, readLimit), limitedBy: t.endIndex) ?? t.endIndex
        let end = t.distance(from: t.startIndex, to: b)
        let head = from == 0 && end == all ? "\(u.lastPathComponent), \(all) characters:" : "\(u.lastPathComponent), characters \(from) to \(end) of \(all)" + (end < all ? " (go on with from:\(end)):" : ":")
        return MacResult(head + "\n" + t[a..<b], file: u)
    }

    // MARK: changing

    private static func parentExists(_ u: URL) throws {
        guard isFolder(u.deletingLastPathComponent()) else { throw C9Error("There is no folder \(short(u.deletingLastPathComponent())). Make it with new folder first.") }
    }
    fileprivate static func newFolder(_ u: URL) throws -> MacResult {
        if exists(u) { throw C9Error("“\(u.lastPathComponent)” exists already.") }
        // Undo takes away only the folders this made, and only while they are empty.
        var new = [u], up = u.deletingLastPathComponent()
        while !exists(up), up.path != "/" { new.append(up); up.deleteLastPathComponent() }
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return MacResult("Made the folder \(short(u)).", file: u, undo: { for f in new { rmdir(f.path) } })
    }
    /// What `write` would replace; nil when nothing is lost.
    static func replaces(_ a: MacArgs) -> URL? {
        guard a.flag("replace") == true, let u = a.text("path").flatMap({ try? place($0, .new) }), exists(u) else { return nil }
        return u
    }
    fileprivate static func write(_ u: URL, _ text: String, replace: Bool, append: Bool) throws -> MacResult {
        if isFolder(u) { throw C9Error("“\(u.lastPathComponent)” is a folder.") }
        if ["pdf", "docx", "doc", "xlsx", "pptx", "pages", "numbers", "key", "png", "jpg", "jpeg", "heic", "zip", "rtfd"].contains(u.pathExtension.lowercased()) { throw C9Error("write makes plain text files (txt, md, csv, html, code), no .\(u.pathExtension).") }
        try parentExists(u)
        let new = Data(text.utf8)
        guard exists(u) else {
            try new.write(to: u, options: .withoutOverwriting)
            return MacResult("Saved \(short(u)) (\(text.count) characters).", file: u, undo: made(u))
        }
        if append {
            // Added at the end, not written anew: the file keeps its tags and rights. Undo cuts it off again, unless
            // somebody else has changed the file since.
            let h = try FileHandle(forUpdating: u); defer { try? h.close() }
            if (try h.read(upToCount: 8000) ?? Data()).contains(0) { throw C9Error("“\(u.lastPathComponent)” is not a plain text file. Nothing was added.") }
            let old = try h.seekToEnd()
            try h.write(contentsOf: new)
            return MacResult("Added \(text.count) characters to \(short(u)).", file: u, undo: {
                guard let h = try? FileHandle(forUpdating: u) else { return }
                defer { try? h.close() }
                guard (try? h.seekToEnd()) == old + UInt64(new.count), (try? h.seek(toOffset: old)) != nil, (try? h.readToEnd()) == new else { return }
                try? h.truncate(atOffset: old)
            })
        }
        guard replace else { throw C9Error("\(short(u)) exists already. Use another name, append:true, or replace:true.") }
        let old = try trash(u)
        do { try new.write(to: u, options: .withoutOverwriting) } catch { try? FileManager.default.moveItem(at: old, to: u); throw error }
        return MacResult("Replaced \(short(u)) (\(text.count) characters). The old one is in the Trash.", file: u, undo: { [back = made(u)] in try back(); try FileManager.default.moveItem(at: old, to: u) })
    }
    /// Copying can be stopped between files. What was begun is taken away again.
    private final class Copier: NSObject, FileManagerDelegate {
        let over: () -> Bool
        init(_ over: @escaping () -> Bool) { self.over = over }
        func fileManager(_ f: FileManager, shouldCopyItemAt a: URL, to b: URL) -> Bool { !over() }
    }
    private static func target(_ item: URL, _ to: URL, many: Bool) throws -> URL {
        if isFolder(to) { return to.appendingPathComponent(item.lastPathComponent) }
        if many { throw C9Error("Several files need a folder that exists as to.") }
        return to
    }
    private static func into(_ item: URL, _ t: URL) throws {
        if t.path == item.path || t.path.hasPrefix(item.path + "/") { throw C9Error("“\(item.lastPathComponent)” cannot go into itself.") }
        if exists(t) { throw C9Error("\(short(t)) exists already. Nothing was replaced; use another name.") }
        if let no = refusal(t.path) { throw C9Error("Not done: \(no)") }
        try parentExists(t)
    }
    /// A name for what was moved or copied: "a.txt" or "3 files".
    private static func count(_ u: [URL]) -> String { u.count == 1 ? u[0].lastPathComponent : "\(u.count) files" }

    fileprivate static func copy(_ items: [URL], _ to: URL, _ call: MacCall) throws -> MacResult {
        if let u = items.first(where: { $0.path == (real(home) ?? home) }) { throw C9Error("Not done: “\(u.lastPathComponent)” is your whole home folder.") }
        let pairs = try items.map { i in (i, try target(i, to, many: items.count > 1)) }
        for (i, t) in pairs { try into(i, t) }
        try call.work(600, "Copying") { token in       // large folders take their time; a stop or cancel ends it
            let fm = FileManager(), d = Copier { token.over }; fm.delegate = d
            var made: [URL] = []
            do {
                for (i, t) in pairs {
                    // Somebody else may have put a file there in the meantime: that one is not ours to take away.
                    if exists(t) { throw C9Error("\(short(t)) exists already. Nothing was copied.") }
                    made.append(t); try fm.copyItem(at: i, to: t)
                    if token.over { throw C9Error("cancelled") }
                }
            } catch { for t in made { try? FileManager.default.removeItem(at: t) }; throw error }
            withExtendedLifetime(d) {}
        }
        let out = pairs.map(\.1)
        return MacResult("Copied \(count(items)) to \(short(out.count == 1 ? out[0] : to)).", file: out.first, undo: { [back = out.map(made)] in try back.forEach { try $0() } })
    }
    fileprivate static func move(_ items: [URL], _ to: URL, word: String = "Moved", _ call: MacCall) throws -> MacResult {
        let pairs = try items.map { i in (i, try target(i, to, many: items.count > 1)) }
        for (i, t) in pairs { try movable(i); try into(i, t) }
        // To another disk it is a copy, which takes time. All of them move, or none.
        try call.work(600, "Moving") { token in
            var done: [(URL, URL)] = []
            do {
                for (i, t) in pairs { if token.over { throw C9Error("cancelled") }; try FileManager.default.moveItem(at: i, to: t); done.append((i, t)) }
                if token.over { throw C9Error("cancelled") }        // the caller was told so already: everything goes back
            } catch { for (i, t) in done.reversed() { try? FileManager.default.moveItem(at: t, to: i) }; throw error }
        }
        return MacResult("\(word) \(count(items)) to \(short(pairs.count == 1 ? pairs[0].1 : to)).", file: pairs.first?.1, undo: {
            for (i, t) in pairs where !exists(i) { try? FileManager.default.moveItem(at: t, to: i) }
        })
    }
    fileprivate static func rename(_ u: URL, _ name: String, _ call: MacCall) throws -> MacResult {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, !n.contains("/"), !n.hasPrefix("."), n.utf8.count <= 250 else { throw C9Error("“\(clean(name, 60))” cannot be a file name.") }
        // "report" for "draft.pdf" becomes "report.pdf": the ending says which app opens it.
        let e = u.pathExtension, t = u.deletingLastPathComponent().appendingPathComponent(e.isEmpty || !(n as NSString).pathExtension.isEmpty || isFolder(u) ? n : n + "." + e)
        if t.path.lowercased() == u.path.lowercased(), t.path != u.path {      // only capitals changed: the disk calls them the same name
            try movable(u)
            // Some disks do tell capitals apart; there it may be another file.
            var a = stat(), b = stat()
            if lstat(u.path, &a) == 0, lstat(t.path, &b) == 0, a.st_ino != b.st_ino { throw C9Error("\(short(t)) exists already. Nothing was replaced; use another name.") }
            guard Darwin.rename(u.path, t.path) == 0 else { throw C9Error("macOS did not rename “\(u.lastPathComponent)”.") }
            return MacResult("Renamed to \(t.lastPathComponent).", file: t, undo: { Darwin.rename(t.path, u.path) })
        }
        try movable(u); try into(u, t)
        try FileManager.default.moveItem(at: u, to: t)
        return MacResult("Renamed \(u.lastPathComponent) to \(t.lastPathComponent).", file: t, undo: { if !exists(u) { try? FileManager.default.moveItem(at: t, to: u) } })
    }
    fileprivate static func trash(_ items: [URL], _ call: MacCall) throws -> MacResult {
        for i in items { try movable(i) }
        var gone: [(URL, URL)] = [], why = ""
        for i in items {
            do { try call.check(); gone.append((i, try trash(i))) } catch {
                if gone.isEmpty { throw error }
                why = " Only \(gone.count) of \(items.count) went: \((error as? C9Error)?.msg ?? error.localizedDescription)"       // what did go can still be undone
                break
            }
        }
        let list = gone
        return MacResult("Moved \(count(list.map(\.0))) to the Trash.\(why)", undo: { for (from, at) in list where !exists(from) { try? FileManager.default.moveItem(at: at, to: from) } })
    }
    fileprivate static func zip(_ items: [URL], _ to: URL?, _ call: MacCall) throws -> MacResult {
        if let u = items.first(where: { $0.path == (real(home) ?? home) }) { throw C9Error("Not done: “\(u.lastPathComponent)” is your whole home folder.") }
        var out = to ?? items[0].deletingLastPathComponent().appendingPathComponent(items.count > 1 ? "Archive.zip" : (isFolder(items[0]) ? items[0] : items[0].deletingPathExtension()).lastPathComponent + ".zip")
        if out.pathExtension.lowercased() != "zip" { out.appendPathExtension("zip") }
        if to == nil, refusal(out.path) != nil { out = URL(fileURLWithPath: home + "/Desktop/" + out.lastPathComponent) }
        if to == nil { out = free(out) } else if exists(out) { throw C9Error("\(short(out)) exists already.") }
        try parentExists(out)
        if let i = items.first(where: { out.path.hasPrefix($0.path + "/") }) { throw C9Error("“\(i.lastPathComponent)” cannot be zipped into itself. Give another place with to.") }
        var source = items[0], temp: URL?
        defer { if let temp { try? FileManager.default.removeItem(at: temp) } }
        if items.count > 1 {        // gathered in one folder first; on the same disk such copies take no space
            let t = out.deletingLastPathComponent().appendingPathComponent(".claude9-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: t, withIntermediateDirectories: false)
            temp = t; source = t
            try call.work(600, "Gathering the files") { token in
                let fm = FileManager(), d = Copier { token.over }; fm.delegate = d
                defer { withExtendedLifetime(d) {}; if token.over { try? FileManager.default.removeItem(at: t) } }      // the caller has gone and may have cleared up too early
                for i in items where !token.over { try fm.copyItem(at: i, to: free(t.appendingPathComponent(i.lastPathComponent))) }
            }
        }
        do {
            let r = try MacChild.run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc"] + (temp == nil ? ["--keepParent"] : []) + [source.path, out.path], seconds: 600, call)
            if r.status != 0 { throw C9Error("The zip could not be made: \(clean(r.error, 120))") }
        } catch { try? FileManager.default.removeItem(at: out); throw error }
        return MacResult("Zipped \(count(items)) as \(short(out)).", file: out, undo: made(out))
    }
    /// Unpacked beside the zip under a name that is free, as the Finder does it. Nothing is ever replaced.
    fileprivate static func unzip(_ u: URL, _ to: URL?, _ call: MacCall) throws -> MacResult {
        let l = try MacChild.run("/usr/bin/zipinfo", ["-1", u.path], seconds: 10, call)
        guard l.status == 0 else { throw C9Error("“\(u.lastPathComponent)” is not a zip that macOS can open.") }
        if l.text.split(separator: "\n").contains(where: { $0.hasPrefix("/") || $0.split(separator: "/").contains("..") }) { throw C9Error("Not unpacked: this zip tries to put files outside its folder.") }
        let sum = try MacChild.run("/usr/bin/zipinfo", ["-t", u.path], seconds: 10, call).text
        let bytes = sum.range(of: "[0-9]+ bytes uncompressed", options: .regularExpression).flatMap { Double(sum[$0].prefix { $0.isNumber }) } ?? 0
        let free = Double(((try? FileManager.default.attributesOfFileSystem(forPath: u.path))?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0)
        if bytes > free * 0.8 { throw C9Error("Not unpacked: it needs \(MacLoad.size(Int64(min(bytes, 1e18)))), and only \(MacLoad.size(Int64(free))) are free.") }
        let dir = to ?? u.deletingLastPathComponent()
        guard isFolder(dir) else { throw C9Error("There is no folder \(short(dir)).") }
        if refusal(dir.path) != nil { throw C9Error("Not unpacked: say in “to” which folder it should go to, for example ~/Desktop.") }
        let temp = dir.appendingPathComponent(".claude9-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: temp) }
        let r = try MacChild.run("/usr/bin/ditto", ["-x", "-k", u.path, temp.path], seconds: 600, call)
        guard r.status == 0 else { throw C9Error("It could not be unpacked" + (r.error.contains("assword") ? ": it is protected with a password." : ".")) }
        let inside = try FileManager.default.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil).filter { $0.lastPathComponent != "__MACOSX" }
        guard !inside.isEmpty else { throw C9Error("The zip is empty.") }
        let out: URL
        if inside.count == 1 {
            out = MacFiles.free(dir.appendingPathComponent(inside[0].lastPathComponent))
            try FileManager.default.moveItem(at: inside[0], to: out)
        } else {
            out = MacFiles.free(dir.appendingPathComponent(u.deletingPathExtension().lastPathComponent))
            try? FileManager.default.removeItem(at: temp.appendingPathComponent("__MACOSX"))
            try FileManager.default.moveItem(at: temp, to: out)
        }
        return MacResult("Unpacked to \(short(out)).", file: out, undo: made(out))
    }
    /// A folder of Claude9's own for pictures it takes.
    static func pictures() throws -> URL {
        let d = URL(fileURLWithPath: home).appendingPathComponent("Pictures/Claude9")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
}

// MARK: - clipboard and words in pictures

enum MacClipboard {
    /// From macOS 15.4 on, reading what another app copied can bring up a question by macOS.
    private static var free: Bool { if #available(macOS 15.4, *) { return NSPasteboard.general.accessBehavior == .alwaysAllow }; return true }

    fileprivate static func read(_ call: MacCall) throws -> MacResult {
        let pb = NSPasteboard.general
        if #available(macOS 15.4, *), pb.accessBehavior == .alwaysDeny { throw C9Error("Claude9 is not allowed to read the clipboard. Allow it in System Settings › Privacy & Security › Paste from Other Apps.") }
        // Password managers mark what they copy.
        let marks = Set((pb.types ?? []).map(\.rawValue))
        if !marks.isDisjoint(with: ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "com.agilebits.onepassword"]) { throw C9Error("Not read: what is on the clipboard is marked as secret.") }
        return try call.work(free ? 5 : 60, "macOS") { _ in
            if let files = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty {
                return MacResult("On the clipboard: \(files.count == 1 ? "a file" : "\(files.count) files")\n" + files.prefix(30).map { MacFiles.short($0) }.joined(separator: "\n"))
            }
            if let s = pb.string(forType: .string), !s.isEmpty {
                return MacResult(s.count > MacFiles.readLimit ? String(s.prefix(MacFiles.readLimit)) + "\n… (\(s.count) characters in all)" : s)
            }
            if let i = NSImage(pasteboard: pb), let cg = i.cgImage(forProposedRect: nil, context: nil, hints: nil) { return MacResult("A picture is on the clipboard, \(cg.width)x\(cg.height).", image: MacPicture.jpeg(cg)) }
            return MacResult("The clipboard is empty, or holds something without text.")
        }
    }
    fileprivate static func set(_ s: String) throws -> MacResult {
        let pb = NSPasteboard.general, old = free ? pb.string(forType: .string) : nil, from = KeptOut.origin()
        pb.clearContents()
        guard pb.setString(s, forType: .string) else { throw C9Error("macOS did not take it onto the clipboard.") }
        let mark = pb.changeCount
        KeptOut.put()
        return MacResult("On the clipboard: \(s.count) characters. ⌘V pastes them.", undo: old.map { o in { if pb.changeCount == mark { pb.clearContents(); pb.setString(o, forType: .string); KeptOut.put(from: from) } } })
    }
}

enum MacPicture {
    /// Smaller, for Claude to look at.
    static func jpeg(_ i: CGImage, longest: Int = 1000) -> Data? {
        let k = min(1, Double(longest) / Double(max(i.width, i.height, 1)))
        var out = i
        if k < 1 {
            let w = max(1, Int(Double(i.width) * k)), h = max(1, Int(Double(i.height) * k))
            guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            c.interpolationQuality = .high
            c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let s = c.makeImage() else { return nil }
            out = s
        }
        return NSBitmapImageRep(cgImage: out).representation(using: .jpeg, properties: [.compressionFactor: 0.75])
    }
    /// The picture file, turned the right way up and at most `longest` pixels.
    static func load(_ u: URL, longest: Int) -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(u as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: longest] as CFDictionary)
    }
    /// The text in a picture, line by line from the top. Done on this Mac.
    static func words(_ i: CGImage) throws -> String {
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate; r.usesLanguageCorrection = true; r.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: i).perform([r])
        return (r.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}

// MARK: - calendar and reminders

enum MacCalendar {
    private static let store = EKEventStore()
    static var allowed: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    static var remindersAllowed: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }

    private static func access(_ call: MacCall, reminders: Bool = false) throws {
        let t: MacAccess.Thing = reminders ? .reminders : .calendar
        switch EKEventStore.authorizationStatus(for: reminders ? .reminder : .event) {
        case .fullAccess: return
        case .notDetermined:
            try MacAccess.ask(t, call) { done in
                if reminders { store.requestFullAccessToReminders { ok, _ in done(ok) } } else { store.requestFullAccessToEvents { ok, _ in done(ok) } }
            }
            store.reset()       // what it read before the permission was empty
        case .writeOnly: throw C9Error("Claude9 may only add events, not read them. Give it full access in System Settings › Privacy & Security › Calendars.")
        default: throw MacAccess.refused(t)
        }
    }

    struct Event { let title: String; let start: Date; let end: Date; let allDay: Bool; let calendar: String; let place: String; let link: URL? }
    private static func plain(_ e: EKEvent) -> Event {
        Event(title: e.title ?? "Without a title", start: e.startDate, end: e.endDate, allDay: e.isAllDay, calendar: e.calendar?.title ?? "", place: e.location ?? "", link: e.url)
    }
    /// The next events, soonest first, running ones included. Empty while Claude9 has no permission; it never asks.
    static func next(_ n: Int = 3, within days: Int = 7) -> [Event] {
        guard allowed, !Safety.shared.stopped, !ScreenLock.blocked else { return [] }
        let now = Date()
        return events(now, now.addingTimeInterval(Double(days) * 86_400), nil).filter { $0.endDate > now }.prefix(n).map(plain)
    }
    private static func events(_ a: Date, _ b: Date, _ cals: [EKCalendar]?) -> [EKEvent] {
        store.events(matching: store.predicateForEvents(withStart: a, end: b, calendars: cals)).sorted { $0.startDate < $1.startDate }
    }
    private static func calendar(_ name: String?, _ type: EKEntityType, writable: Bool) throws -> EKCalendar? {
        guard let name else { return nil }
        let all = store.calendars(for: type).filter { !writable || $0.allowsContentModifications }
        guard let i = MacApps.best(name, all.map(\.title)) else { throw C9Error("No \(type == .event ? "calendar" : "list") is called “\(clean(name, 40))”. There is: \(all.map(\.title).joined(separator: ", ")).") }
        return all[i]
    }
    private static func line(_ e: EKEvent) -> String {
        let id = MacHandles.put("e", e)
        let when = e.isAllDay ? MacTime.day(e.startDate) + " all day" : MacTime.text(e.startDate) + "-" + (Calendar.current.isDate(e.startDate, inSameDayAs: e.endDate) ? MacTime.clock(e.endDate) : MacTime.text(e.endDate))
        return "[\(id)] \(when) | \(clean(e.title ?? "", 90)) | \(e.calendar?.title ?? "")" + ((e.location ?? "").isEmpty ? "" : " | " + clean(e.location ?? "", 60)) + (guests(e) > 0 ? " | \(guests(e)) guests" : "")
    }
    fileprivate static func list(_ a: MacArgs, _ call: MacCall) throws -> MacResult {
        try access(call)
        let from = a.date("from")?.date ?? Calendar.current.startOfDay(for: Date())
        let to = a.date("to").map(MacTime.end) ?? (a.date("from").map { $0.wholeDay ? MacTime.end($0) : $0.date.addingTimeInterval(86_400) } ?? from.addingTimeInterval(7 * 86_400))
        guard to > from, to.timeIntervalSince(from) < 4 * 366 * 86_400 else { throw C9Error("events: “to” must be after “from”, and at most four years later.") }
        let cal = try calendar(a.text("calendar"), .event, writable: false).map { [$0] }
        var l = events(from, to, cal)
        if let q = a.text("words") { l = l.filter { e in [e.title, e.location, e.notes].contains { $0?.localizedCaseInsensitiveContains(q) ?? false } } }
        return MacResult(l.isEmpty ? "No events from \(MacTime.text(from)) to \(MacTime.text(to))." : l.prefix(60).map(line).joined(separator: "\n") + (l.count > 60 ? "\n… and \(l.count - 60) more" : ""))
    }
    /// One event, by the short name `events` gave it or by words of its title.
    private static func one(_ q: String) throws -> EKEvent {
        if let e = MacHandles.get(q, EKEvent.self) { _ = e.refresh(); return e }        // it may have been changed since it was listed
        let now = Date(), hits = events(now.addingTimeInterval(-86_400), now.addingTimeInterval(90 * 86_400), nil).filter { $0.title?.localizedCaseInsensitiveContains(q) ?? false }
        guard let first = hits.first else { throw C9Error("No event in the next 90 days is called “\(clean(q, 60))”. Look it up with events.") }
        if hits.count > 1 { throw C9Error("Several events are called that. Give one of these names in brackets:\n" + hits.prefix(6).map(line).joined(separator: "\n")) }
        return first
    }
    private static func guests(_ e: EKEvent) -> Int { (e.attendees ?? []).filter { !$0.isCurrentUser }.count }
    /// What changing an event would mean for others. Looks only where Claude9 may already look.
    static func judge(_ q: String?, delete: Bool) -> Effect {
        guard let q, allowed, !Safety.shared.stopped, !ScreenLock.blocked else {
            // It cannot be looked up yet, and macOS may give the permission while `run` is at it: so it is asked about.
            return delete ? .delete("delete the event “\(clean(q ?? "", 60))”") : .send("change the event “\(clean(q ?? "", 60))”; if it has guests, they may be told")
        }
        guard let e = try? one(q) else { return delete ? .delete("delete the event “\(clean(q, 60))”") : .change }       // none or several: run refuses it
        let what = "“\(clean(e.title ?? "", 60))” on \(e.isAllDay ? MacTime.day(e.startDate) : MacTime.text(e.startDate))", n = guests(e)
        if delete { return .delete("delete the event \(what)" + (n > 0 ? " (its \(n) guests may be told)" : "")) }
        return n > 0 ? .send("change the event \(what); its \(n) guests may be told") : .change
    }
    private static func save(_ e: EKEvent) throws { do { try store.save(e, span: .thisEvent, commit: true) } catch { throw C9Error("The calendar did not take it: \(error.localizedDescription)") } }

    /// Start and end from the arguments. `length`: how long it is, in seconds, when no end is given.
    static func times(_ start: MacTime.Moment, _ end: MacTime.Moment?, minutes: Double?, allDay: Bool?, length: Double) throws -> (Date, Date, Bool) {
        let whole = allDay ?? (start.wholeDay && minutes == nil && (end?.wholeDay ?? true))
        if whole {
            let a = Calendar.current.startOfDay(for: start.date), b = end.map { Calendar.current.startOfDay(for: $0.date) } ?? Calendar.current.date(byAdding: .day, value: Int(length / 86_400), to: a) ?? a
            guard b >= a else { throw C9Error("The end is before the start.") }
            return (a, b, true)
        }
        var b = minutes.map { start.date.addingTimeInterval($0 * 60) } ?? start.date.addingTimeInterval(length)
        if let e = end {
            b = e.date
            // "tomorrow 15:00" to "16:00": a time alone was read as today's.
            if b <= start.date {
                let c = Calendar.current.dateComponents([.hour, .minute], from: b)
                b = Calendar.current.date(bySettingHour: c.hour ?? 0, minute: c.minute ?? 0, second: 0, of: start.date) ?? b
            }
        }
        guard b > start.date else { throw C9Error("The end is before the start.") }
        return (start.date, b, false)
    }
    fileprivate static func add(_ a: MacArgs, _ call: MacCall) throws -> MacResult {
        try access(call)
        guard let start = a.date("start") else { throw C9Error("event add needs start.") }
        let e = EKEvent(eventStore: store)
        e.title = a.text("title")
        (e.startDate, e.endDate, e.isAllDay) = try times(start, a.date("end"), minutes: a.num("minutes"), allDay: a.flag("all day"), length: 3600)
        e.location = a.text("place"); e.notes = a.text("notes")
        if let r = a.num("remind") { e.addAlarm(EKAlarm(relativeOffset: -r * 60)) }
        guard let cal = try calendar(a.text("calendar"), .event, writable: true) ?? store.defaultCalendarForNewEvents else { throw C9Error("There is no calendar that events can be added to.") }
        e.calendar = cal
        let clash = e.isAllDay ? [] : events(e.startDate, e.endDate, nil).filter { !$0.isAllDay && $0.endDate > e.startDate && $0.startDate < e.endDate }
        try call.check(); try save(e)
        return MacResult("Added: " + line(e) + (clash.isEmpty ? "" : "\nAt the same time: " + clash.prefix(3).map { "“\(clean($0.title ?? "", 50))”" }.joined(separator: ", ")), undo: { try? store.remove(e, span: .thisEvent, commit: true) })
    }
    fileprivate static func change(_ a: MacArgs, _ call: MacCall) throws -> MacResult {
        try access(call)
        let e = try one(a.text("event") ?? "")
        guard e.calendar?.allowsContentModifications ?? false else { throw C9Error("The calendar “\(e.calendar?.title ?? "")” cannot be changed.") }
        guard ["title", "start", "end", "minutes", "place", "notes"].contains(where: a.has) else { throw C9Error("event change: say what is new: title, start, end, minutes, place or notes.") }
        let old = (e.title, e.startDate, e.endDate, e.isAllDay, e.location, e.notes)
        if a.has("start") || a.has("end") || a.has("minutes") {
            let s = a.date("start") ?? MacTime.Moment(date: e.startDate, wholeDay: e.isAllDay)
            // A new day without a time keeps the time it had.
            var start = s
            if s.wholeDay, !e.isAllDay, a.has("start") {
                let c = Calendar.current.dateComponents([.hour, .minute], from: e.startDate)
                start = MacTime.Moment(date: Calendar.current.date(bySettingHour: c.hour ?? 0, minute: c.minute ?? 0, second: 0, of: s.date) ?? s.date, wholeDay: false)
            }
            // Whole days are counted, not timed: a holiday of three days stays one when it is moved.
            let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: e.startDate), to: Calendar.current.startOfDay(for: e.endDate)).day ?? 0
            let length = e.isAllDay ? max(3600, Double(days) * 86_400) : e.endDate.timeIntervalSince(e.startDate)
            (e.startDate, e.endDate, e.isAllDay) = try times(start, a.date("end"), minutes: a.num("minutes"), allDay: nil, length: length)
        }
        if let t = a.text("title") { e.title = t }
        if let p = a.text("place") { e.location = p }
        if let n = a.text("notes") { e.notes = n }
        do { try call.check(); try save(e) } catch { e.reset(); throw error }
        return MacResult("Changed: " + line(e), undo: { (e.title, e.startDate, e.endDate, e.isAllDay, e.location, e.notes) = old; try? save(e) })
    }
    fileprivate static func remove(_ q: String, _ call: MacCall) throws -> MacResult {
        try access(call)
        let e = try one(q), copy = EKEvent(eventStore: store)
        (copy.title, copy.startDate, copy.endDate, copy.isAllDay, copy.location, copy.notes) = (e.title, e.startDate, e.endDate, e.isAllDay, e.location, e.notes)
        copy.url = e.url; copy.calendar = e.calendar; copy.alarms = e.alarms
        let name = clean(e.title ?? "", 60)
        try call.check()
        do { try store.remove(e, span: .thisEvent, commit: true) } catch { throw C9Error("The calendar did not delete it: \(error.localizedDescription)") }
        return MacResult("Deleted “\(name)”.", undo: { try? save(copy) })       // as a new event, without its guests
    }

    // MARK: reminders

    struct Reminder { let title: String; let due: Date?; let list: String }
    private static func fetch(_ cals: [EKCalendar]?, seconds: Double, _ wait: (DispatchSemaphore) throws -> Bool) rethrows -> [EKReminder] {
        final class Box { var r: [EKReminder] = [] }
        let box = Box(), sem = DispatchSemaphore(value: 0)
        let id = store.fetchReminders(matching: store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: cals)) { box.r = $0 ?? []; sem.signal() }
        guard try wait(sem) else { store.cancelFetchRequest(id); return [] }
        return box.r.sorted { (due($0) ?? .distantFuture) < (due($1) ?? .distantFuture) }
    }
    private static func due(_ r: EKReminder) -> Date? { r.dueDateComponents.flatMap { Calendar.current.date(from: $0) } }
    /// Open reminders, the most urgent first. Empty without permission; it never asks. Background thread: up to a second.
    static func reminders(_ n: Int = 5) -> [Reminder] {
        guard remindersAllowed, !Safety.shared.stopped, !ScreenLock.blocked else { return [] }
        return fetch(nil, seconds: 1) { $0.wait(timeout: .now() + 1) == .success }.prefix(n).map { Reminder(title: $0.title ?? "", due: due($0), list: $0.calendar?.title ?? "") }
    }
    private static func line(_ r: EKReminder) -> String {
        "[\(MacHandles.put("r", r))] \(clean(r.title ?? "", 90))" + (due(r).map { " | " + (r.dueDateComponents?.hour == nil ? MacTime.day($0) : MacTime.text($0)) + ($0 < Date() ? " (overdue)" : "") } ?? "") + " | \(r.calendar?.title ?? "")"
    }
    fileprivate static func openReminders(_ a: MacArgs, _ call: MacCall) throws -> MacResult {
        try access(call, reminders: true)
        let cal = try calendar(a.text("list"), .reminder, writable: false).map { [$0] }
        var l = try fetch(cal, seconds: 8) { try call.wait($0, 8) }
        if let u = a.date("until").map(MacTime.end) { l = l.filter { (due($0) ?? .distantFuture) < u } }
        if let q = a.text("words") { l = l.filter { $0.title?.localizedCaseInsensitiveContains(q) ?? false } }
        return MacResult(l.isEmpty ? "No open reminders." : l.prefix(50).map { line($0) }.joined(separator: "\n") + (l.count > 50 ? "\n… and \(l.count - 50) more" : ""))
    }
    fileprivate static func addReminder(_ a: MacArgs, _ call: MacCall) throws -> MacResult {
        try access(call, reminders: true)
        let r = EKReminder(eventStore: store)
        r.title = a.text("title"); r.notes = a.text("notes")
        if let d = a.date("due") {
            r.dueDateComponents = Calendar.current.dateComponents(d.wholeDay ? [.year, .month, .day] : [.year, .month, .day, .hour, .minute], from: d.date)
            if !d.wholeDay { r.addAlarm(EKAlarm(absoluteDate: d.date)) }
        }
        guard let cal = try calendar(a.text("list"), .reminder, writable: true) ?? store.defaultCalendarForNewReminders() else { throw C9Error("There is no list that reminders can be added to.") }
        r.calendar = cal
        try call.check()
        do { try store.save(r, commit: true) } catch { throw C9Error("Reminders did not take it: \(error.localizedDescription)") }
        return MacResult("Added: " + line(r), undo: { try? store.remove(r, commit: true) })
    }
    fileprivate static func tick(_ q: String, _ call: MacCall) throws -> MacResult {
        try access(call, reminders: true)
        var r = MacHandles.get(q, EKReminder.self)
        _ = r?.refresh()
        if r == nil {
            let hits = try fetch(nil, seconds: 8) { try call.wait($0, 8) }.filter { $0.title?.localizedCaseInsensitiveContains(q) ?? false }
            if hits.count > 1 { throw C9Error("Several reminders are called that. Give one of these names in brackets:\n" + hits.prefix(6).map { line($0) }.joined(separator: "\n")) }
            r = hits.first
        }
        guard let r else { throw C9Error("No open reminder is called “\(clean(q, 60))”.") }
        r.isCompleted = true
        do { try store.save(r, commit: true) } catch { r.reset(); throw C9Error("Reminders did not take it: \(error.localizedDescription)") }
        return MacResult("Done: “\(clean(r.title ?? "", 80))”.", undo: { r.isCompleted = false; try? store.save(r, commit: true) })
    }
}

// MARK: - contacts

enum MacContacts {
    struct Person: Equatable { let name: String; let phones: [String]; let emails: [String] }
    static var allowed: Bool { CNContactStore.authorizationStatus(for: .contacts) == .authorized }
    /// The person keeps Claude9 out of Contacts: then nobody is looked up there, for nothing and nobody.
    static var shut: Bool { KeptOut.has("com.apple.AddressBook") }

    fileprivate static func access(_ call: MacCall) throws {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized: return
        case .notDetermined: try MacAccess.ask(.contacts, call) { done in CNContactStore().requestAccess(for: .contacts) { ok, _ in done(ok) } }
        default: throw MacAccess.refused(.contacts)
        }
    }
    /// Only when Claude9 already may; never asks.
    static func find(_ q: String, limit: Int = 8) -> [Person] {
        guard allowed, !shut, !Safety.shared.stopped, !ScreenLock.blocked else { return [] }
        let digits = q.filter(\.isNumber)
        let p = q.contains("@") ? CNContact.predicateForContacts(matchingEmailAddress: q)
            : isNumber(q) ? CNContact.predicateForContacts(matching: CNPhoneNumber(stringValue: digits.count > 6 ? q : digits)) : CNContact.predicateForContacts(matchingName: q)
        let keys: [CNKeyDescriptor] = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName), CNContactOrganizationNameKey as CNKeyDescriptor, CNContactPhoneNumbersKey as CNKeyDescriptor, CNContactEmailAddressesKey as CNKeyDescriptor]
        return ((try? CNContactStore().unifiedContacts(matching: p, keysToFetch: keys)) ?? []).prefix(limit).map { c in
            Person(name: CNContactFormatter.string(from: c, style: .fullName) ?? c.organizationName, phones: c.phoneNumbers.map(\.value.stringValue), emails: c.emailAddresses.map { $0.value as String })
        }
    }
    static func isNumber(_ s: String) -> Bool { s.filter(\.isNumber).count >= 3 && s.allSatisfy { $0.isNumber || " +-()/.".contains($0) } }
    /// The one address meant by a name, a number or an e-mail address. Two that fit are an error that names both.
    static func address(_ who: String, phone: Bool = true, email: Bool = true) throws -> (to: String, name: String) {
        let q = who.trimmingCharacters(in: .whitespacesAndNewlines)
        if isNumber(q) { return (q.filter { $0.isNumber || $0 == "+" }, q) }
        if q.contains("@"), !q.contains(" ") { return (q, q) }
        if shut { throw C9Error("Not done: the user has told Claude9 to keep out of Contacts, so nobody is looked up there. Give the \(!phone ? "e-mail address" : email ? "number or e-mail address" : "number") itself.") }
        return try pick(find(q), q, phone: phone, email: email)
    }
    static func pick(_ all: [Person], _ q: String, phone: Bool, email: Bool) throws -> (to: String, name: String) {
        func ways(_ p: Person) -> [String] { phone && !p.phones.isEmpty ? p.phones : email ? p.emails : [] }
        var fit = all.filter { !ways($0).isEmpty }
        let same = fit.filter { $0.name.compare(q, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        if same.count == 1 { fit = same }
        guard let p = fit.first else { throw C9Error("No contact called “\(clean(q, 40))” has \(phone ? "a number" : "an address"). Give the \(phone ? "number" : "e-mail address") itself.") }
        if fit.count > 1 { throw C9Error("Several people fit “\(clean(q, 40))”: \(fit.map(\.name).joined(separator: ", ")). Ask which one.") }
        let w = ways(p), distinct = Set(w.map { $0.filter { !" -()/.".contains($0) } })
        if distinct.count > 1 { throw C9Error("\(p.name) has several: \(w.joined(separator: ", ")). Ask which one, and give it directly.") }
        return (w[0].contains("@") ? w[0] : w[0].filter { $0.isNumber || $0 == "+" }, p.name)
    }
    /// Asks for Contacts only when a name has to be looked up.
    fileprivate static func resolve(_ who: String, phone: Bool = true, email: Bool = true, _ call: MacCall) throws -> (to: String, name: String) {
        if !isNumber(who), !who.contains("@"), !shut { try access(call) }
        return try address(who, phone: phone, email: email)
    }
    /// For the question to the person: the name and the address it stands for, as far as Claude9 may already know.
    static func shown(_ who: String) -> String { (try? address(who)).map { $0.name == $0.to || isNumber($0.name) ? $0.name : "\($0.name) (\($0.to))" } ?? clean(who, 60) }
}

// MARK: - messages, mail, calls

enum MacMessages {
    /// A test points this at a database it made up.
    static var file = NSHomeDirectory() + "/Library/Messages/chat.db"

    struct Message { let from: String; let mine: Bool; let text: String; let date: Date; let chat: String; let unread: Bool }

    /// The words out of a message's `attributedBody`: an archived NSAttributedString in the old "typedstream" form.
    /// Only the first string is taken, by hand: unarchiving would build whatever objects the bytes ask for.
    static func text(ofArchive d: Data) -> String? {
        let b = [UInt8](d), mark = Array("NSString".utf8)
        guard b.count > mark.count + 8, let at = (0...(b.count - mark.count)).first(where: { b[$0] == mark[0] && Array(b[$0..<($0 + mark.count)]) == mark }) else { return nil }
        var i = at + mark.count
        // Up to the "+" that stands before the string's length.
        let stop = min(b.count, i + 24)
        while i < stop, b[i] != 0x2B { i += 1 }
        i += 1
        guard i < b.count else { return nil }
        var n = Int(b[i]); i += 1
        if n == 0x81, i + 2 <= b.count { n = Int(b[i]) | Int(b[i + 1]) << 8; i += 2 }
        else if n == 0x82, i + 4 <= b.count { n = Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24; i += 4 }
        else if n >= 0x80 { return nil }
        guard n > 0, n <= b.count - i else { return nil }
        return String(bytes: b[i..<(i + n)], encoding: .utf8)
    }
    private static let codeWords = "(\\w*codes?|kode|código|codice|one[- ]time|einmal\\w*|otp|2fa|tan|pin|verif\\w*|bestätig\\w*|login|log[- ]?in|sign[- ]?in|anmeld\\w*|authenti\\w*|security|sicherheits\\w*|passwor[dt]|kennwort)"
    private static let codeShape = "(?<![\\d€$£]|\\d[.,:/-]|[€$£] )([A-Z]{1,3}-)?(\\d{4,8}|\\d{3}[- ]\\d{3}|\\b(?=[A-Za-z0-9]*\\d)(?=[A-Za-z0-9]*[A-Z])[A-Za-z0-9]{5,})(?![\\d.,€$£:/-]*\\d)"
    /// One-time codes are for the person alone. In doubt a message counts as one.
    static func holdsCode(_ t: String) -> Bool {
        t.range(of: "(?i)(^|[^a-zäöü])" + codeWords + "([^a-zäöü]|$)", options: .regularExpression) != nil && t.range(of: codeShape, options: .regularExpression) != nil
            || t.range(of: "@\\S+ #\\d{4,8}\\s*$", options: .regularExpression) != nil      // the form that lets browsers fill it in
    }

    /// Newest first. `with`: numbers and addresses of a person, or words of a group's name.
    static func latest(_ n: Int, with who: [String], unread: Bool, words: String?) throws -> (messages: [Message], codes: Int) {
        var db: OpaquePointer?
        let uri = "file:" + (file.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? file) + "?mode=ro"
        defer { sqlite3_close(db) }
        func fail() -> C9Error {
            let c = db.map { sqlite3_errcode($0) } ?? SQLITE_CANTOPEN
            return c == SQLITE_CANTOPEN || c == SQLITE_AUTH || c == SQLITE_PERM || c == SQLITE_IOERR
                ? C9Error("Claude9 may not read Messages yet. Turn Claude9 on in System Settings › Privacy & Security › Full Disk Access, then start it again.")
                : C9Error("Messages could not be read (\(db.map { String(cString: sqlite3_errmsg($0)) } ?? "no database")).")
        }
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { throw fail() }
        sqlite3_busy_timeout(db, 800)
        // Numbers are compared by their last nine digits: "+49 170 1234567" and "0170 1234567" are the same person.
        let ends = who.map { w in MacContacts.isNumber(w) ? "%" + String(w.filter(\.isNumber).suffix(9)) : w.contains("@") ? w : "" }.filter { !$0.isEmpty }
        let names = who.filter { !MacContacts.isNumber($0) && !$0.contains("@") }
        var also = ""
        if !who.isEmpty {
            // In a chat with that person both sides count; in a group only what the person wrote, unless the group is meant.
            also = " AND (" + (ends.map { _ in "h.id LIKE ? OR (c.style = 45 AND c.chat_identifier LIKE ?)" } + names.map { _ in "c.display_name LIKE ?" }).joined(separator: " OR ") + ")"
        }
        if unread { also += " AND m.is_from_me = 0 AND m.is_read = 0" }
        let sql = """
        SELECT m.text, m.attributedBody, m.date, m.is_from_me, h.id, c.display_name, m.is_read, m.cache_has_attachments
        FROM message m LEFT JOIN handle h ON h.ROWID = m.handle_id
        LEFT JOIN chat_message_join j ON j.message_id = m.ROWID LEFT JOIN chat c ON c.ROWID = j.chat_id
        WHERE m.associated_message_type = 0 AND m.item_type = 0\(also) ORDER BY m.date DESC LIMIT 2000
        """
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw fail() }
        defer { sqlite3_finalize(st) }
        var k: Int32 = 1
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)      // SQLite keeps its own copy of the text
        for p in ends.flatMap({ [$0, $0] }) + names.map({ "%\($0)%" }) { sqlite3_bind_text(st, k, p, -1, copy); k += 1 }
        func column(_ i: Int32) -> String? { sqlite3_column_text(st, i).map { String(cString: $0) } }
        var out: [Message] = [], codes = 0
        while out.count < n {
            let r = sqlite3_step(st)
            if r == SQLITE_DONE { break }
            guard r == SQLITE_ROW else { throw fail() }
            var t = column(0) ?? ""
            if t.isEmpty, let p = sqlite3_column_blob(st, 1) { t = text(ofArchive: Data(bytes: p, count: Int(sqlite3_column_bytes(st, 1)))) ?? "" }
            t = t.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { t = sqlite3_column_int(st, 7) != 0 ? "(an attachment)" : "" }
            if t.isEmpty { continue }
            if holdsCode(t) { codes += 1; continue }
            if let words, !t.localizedCaseInsensitiveContains(words) { continue }
            let raw = Double(sqlite3_column_int64(st, 2)), mine = sqlite3_column_int(st, 3) != 0
            out.append(Message(from: mine ? "me" : column(4) ?? "unknown", mine: mine, text: t, date: Date(timeIntervalSinceReferenceDate: raw > 1e11 ? raw / 1e9 : raw),
                               chat: column(5) ?? "", unread: !mine && sqlite3_column_int(st, 6) == 0))
        }
        return (out, codes)
    }
    fileprivate static func read(_ a: MacArgs, _ call: MacCall) throws -> MacResult {
        var who: [String] = []
        if let w = a.text("with") {
            // A name is looked up when Claude9 may already see Contacts; else it can still be the name of a group.
            who = MacContacts.isNumber(w) || w.contains("@") ? [w] : [w] + MacContacts.find(w, limit: 3).flatMap { $0.phones + $0.emails }
        }
        let n = Int(a.num("count") ?? 20), unread = a.flag("unread") ?? false, words = a.text("words")
        let r = try call.work(10, "Messages") { [who] _ in try latest(n, with: who, unread: unread, words: words) }
        var names: [String: String] = [:]
        func name(_ id: String) -> String {
            if let x = names[id] { return x }
            let x = MacContacts.find(id, limit: 1).first?.name ?? id
            names[id] = x
            return x
        }
        let note = r.codes > 0 ? "\n(\(r.codes) with a one-time code left out)" : ""
        if r.messages.isEmpty {
            let hint = who.count == 1 && !MacContacts.isNumber(who[0]) && MacContacts.shut ? " The user keeps Claude9 out of Contacts, so a name finds only groups: give the number or address of a person."
                : who.count == 1 && !MacContacts.isNumber(who[0]) && !MacContacts.allowed ? " To look people up by name Claude9 needs Contacts: use contacts first, or give the number." : ""
            return MacResult((unread ? "No unread messages." : "No messages found.") + hint + note)
        }
        return MacResult(r.messages.reversed().map { m in "\(MacTime.text(m.date)) \(m.mine ? "me" : name(m.from))\(m.chat.isEmpty ? "" : " in “\(clean(m.chat, 40))”")\(m.unread ? " (unread)" : ""): \(clean(m.text, 1000))" }.joined(separator: "\n") + note)
    }
    fileprivate static func send(_ to: String, _ text: String, sms: Bool, _ call: MacCall) throws -> MacResult {
        let p = try MacContacts.resolve(to, call)
        try call.check()
        _ = try MacScript.run("message send", [text, p.to, sms ? "sms" : "imessage"], app: "com.apple.MobileSMS", seconds: 15, call)
        return MacResult("Handed to Messages for \(p.name)\(p.name == p.to ? "" : " (\(p.to))"). If it cannot be delivered, Messages shows that beside it.")
    }
}

enum MacMail {
    /// A mailto: address with everything filled in.
    static func link(to: [String], cc: [String], bcc: [String], subject: String?, body: String?) -> URL? {
        var free = CharacterSet.alphanumerics; free.insert(charactersIn: "-._~@")
        func enc(_ s: String) -> String { s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n").addingPercentEncoding(withAllowedCharacters: free.intersection(CharacterSet(charactersIn: Unicode.Scalar(0)...Unicode.Scalar(127)))) ?? "" }
        var q: [String] = []
        if !cc.isEmpty { q.append("cc=" + cc.map(enc).joined(separator: ",")) }
        if !bcc.isEmpty { q.append("bcc=" + bcc.map(enc).joined(separator: ",")) }
        if let subject { q.append("subject=" + enc(subject)) }
        if let body { q.append("body=" + enc(body)) }
        return URL(string: "mailto:" + to.map(enc).joined(separator: ",") + (q.isEmpty ? "" : "?" + q.joined(separator: "&")))
    }
    fileprivate static func draft(_ a: MacArgs, _ call: MacCall) throws -> MacResult {
        func people(_ k: String) throws -> [String] { try a.list(k).flatMap { $0.split(whereSeparator: { ",;".contains($0) }).map(String.init) }.map { try MacContacts.resolve($0.trimmingCharacters(in: .whitespaces), phone: false, call).to } }
        let to = try people("to")
        if let p = (to + (try people("cc")) + (try people("bcc"))).first(where: { !$0.contains("@") }) { throw C9Error("“\(clean(p, 40))” is not an e-mail address.") }
        guard let u = link(to: to, cc: try people("cc"), bcc: try people("bcc"), subject: a.text("subject"), body: a.text("text")), u.absoluteString.utf8.count < 60_000 else { throw C9Error("The text is too long for a draft. Save it as a file and attach that.") }
        var with = NSWorkspace.shared.urlForApplication(toOpen: u)
        if let q = a.text("in") { guard let x = try MacApps.find(q) else { throw C9Error("No app is called “\(clean(q, 40))”.") }; with = x }
        guard let with else { throw C9Error("This Mac has no mail app set up.") }
        try mayFill(with)
        try call.check()
        let sem = DispatchSemaphore(value: 0)
        final class Box { var e: Error? }
        let box = Box()
        NSWorkspace.shared.open([u], withApplicationAt: with, configuration: NSWorkspace.OpenConfiguration()) { _, e in box.e = e; sem.signal() }
        _ = try call.wait(sem, 10)
        if let e = box.e { throw C9Error("The draft could not be opened: \(e.localizedDescription)") }
        return MacResult("The draft is open in \(with.deletingPathExtension().lastPathComponent)\(to.isEmpty ? "" : " for \(to.joined(separator: ", "))"). It has not been sent.")
    }
    /// Something is about to be written or begun in this app. One the person keeps Claude9 out of may be opened, but not that.
    static func mayFill(_ app: URL) throws {
        if let id = Bundle(url: app)?.bundleIdentifier, KeptOut.has(id) { throw C9Error("Not done: \(KeptOut.why(app.deletingPathExtension().lastPathComponent)).") }
    }
    /// facetime:, facetime-audio: or tel: for a number or an address.
    static func callLink(_ to: String, _ how: String) -> URL? {
        let s = to.contains("@") ? to : to.filter { $0.isNumber || $0 == "+" }
        guard !s.isEmpty, let e = s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: (how == "phone" ? "tel:" : how == "video" ? "facetime:" : "facetime-audio:") + e)
    }
    fileprivate static func ring(_ who: String, _ how: String, _ call: MacCall) throws -> MacResult {
        let p = try MacContacts.resolve(who, email: how != "phone", call)
        if how == "phone", p.to.contains("@") { throw C9Error("A phone call needs a number.") }
        guard let u = callLink(p.to, how) else { throw C9Error("“\(clean(who, 40))” cannot be called.") }
        if KeptOut.some, let x = NSWorkspace.shared.urlForApplication(toOpen: u) { try mayFill(x) }
        try call.check()
        guard NSWorkspace.shared.open(u) else { throw C9Error("macOS has no app that can call.") }
        return MacResult("Calling \(p.name). macOS may ask for a last click before it rings.")
    }
}

// MARK: - music

enum MacMusic {
    struct Track: Equatable { let app: String; let playing: Bool; let title: String; let artist: String; let album: String; let position: Double; let length: Double }
    private static let lock = NSLock()
    private static var last: (track: Track, at: Date)?, following = false
    private static let ids = ["Spotify": "com.spotify.client", "Music": "com.apple.Music"]
    /// The person keeps Claude9 out of this one: it is not asked for anything, and what it announces is not kept.
    static func shut(_ app: String) -> Bool { KeptOut.has(ids[app] ?? "") }
    static func rulesChanged() { lock.lock(); if let l = last, shut(l.track.app) { last = nil }; lock.unlock() }

    /// Call once at the start (main thread). Spotify and Music announce every change to all apps; that costs nothing and
    /// needs no permission.
    static func follow() {
        lock.lock(); let was = following; following = true; lock.unlock()
        if was { return }
        for (app, note) in [("Spotify", "com.spotify.client.PlaybackStateChanged"), ("Music", "com.apple.Music.playerInfo")] {
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name(note), object: nil, queue: .main) { n in
                if Safety.shared.stopped || ScreenLock.blocked { return }
                heard(app, n.userInfo ?? [:])
            }
        }
    }
    static func heard(_ app: String, _ i: [AnyHashable: Any], at: Date = Date()) {
        if shut(app) { return }
        let state = i["Player State"] as? String ?? "", ms = (i["Total Time"] as? NSNumber ?? i["Duration"] as? NSNumber)?.doubleValue ?? 0
        lock.lock(); defer { lock.unlock() }
        if state == "Stopped" || state.isEmpty { if last?.track.app == app { last = nil }; return }
        if state != "Playing", let l = last, l.track.app != app, l.track.playing { return }        // the other one is still playing
        last = (Track(app: app, playing: state == "Playing", title: i["Name"] as? String ?? "", artist: i["Artist"] as? String ?? "", album: i["Album"] as? String ?? "",
                      position: (i["Playback Position"] as? NSNumber)?.doubleValue ?? 0, length: ms / 1000), at)
    }
    /// What is playing, as last announced; the position runs on. nil: nothing, or nothing heard yet.
    static func nowPlaying(at now: Date = Date()) -> Track? {
        lock.lock(); let l = last; lock.unlock()
        guard let l, !shut(l.track.app), isOpen(l.track.app) || testMode else { return nil }
        let t = l.track, p = t.position + (t.playing ? now.timeIntervalSince(l.at) : 0)
        return Track(app: t.app, playing: t.playing, title: t.title, artist: t.artist, album: t.album, position: t.length > 0 ? min(p, t.length) : p, length: t.length)
    }
    static func isOpen(_ app: String) -> Bool { ids[app].map { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty } ?? false }
    private static func installed(_ app: String) -> Bool { ids[app].flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) } != nil }

    static func track(_ s: String, _ app: String) -> Track? {
        let p = s.components(separatedBy: MacScript.field)
        guard p.count >= 6 else { return nil }
        return Track(app: app, playing: p[0] == "playing", title: p[1], artist: p[2], album: p[3], position: Double(p[4]) ?? 0, length: Double(p[5]) ?? 0)
    }
    private static func say(_ t: Track?) -> String {
        guard let t else { return "Nothing is playing." }
        return "\(t.playing ? "Playing" : "Paused") in \(t.app): “\(clean(t.title, 80))” by \(clean(t.artist, 60))" + (t.album.isEmpty ? "" : ", from \(clean(t.album, 60))") + (t.length > 0 ? " (\(MacTime.span(t.position)) of \(MacTime.span(t.length)))" : "")
    }
    /// "https://open.spotify.com/track/ID?si=…" or "spotify:track:ID" as the form its script takes.
    static func spotifyLink(_ s: String) -> String? {
        guard let r = s.range(of: "(track|album|playlist|artist|episode|show)[:/][A-Za-z0-9]{10,40}", options: .regularExpression), s.hasPrefix("spotify:") || s.contains("open.spotify.com/") else { return nil }
        return "spotify:" + s[r].replacingOccurrences(of: "/", with: ":")
    }
    fileprivate static func music(_ a: MacArgs, _ call: MacCall) throws -> MacResult {
        let what = a.text("play"), action = a.text("do") ?? (what != nil || a.has("volume") ? nil : "now")
        let open = ["Spotify", "Music"].filter { isOpen($0) && !shut($0) }
        let link = what.flatMap(spotifyLink)
        var app = a.text("app") ?? (link != nil ? "Spotify" : nowPlaying()?.app ?? open.first)
        if app == nil {
            // Of the two only the one that they keep Claude9 out of plays, or is there: that is the answer then.
            app = action == "now" ? ["Spotify", "Music"].first { shut($0) && isOpen($0) } : nil
            if app == nil, action == "now" { return MacResult("Neither Spotify nor Music is open. What another app plays, macOS does not tell.") }
            if app == nil { app = installed("Spotify") && !shut("Spotify") && what == nil ? "Spotify" : installed("Music") && !shut("Music") ? "Music" : ["Spotify", "Music"].first { shut($0) && installed($0) } }
        }
        if let app, shut(app) { throw C9Error("Not done: \(KeptOut.why(app)).") }
        guard let app, installed(app), let id = ids[app] else { throw C9Error("There is no music app Claude9 can work with. Use media keys for others.") }
        if !isOpen(app) {
            if action == "now" { return MacResult("\(app) is not open.") }
            guard let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { throw C9Error("\(app) was not found.") }
            try MacOpen.app(u, front: false, call)
            _ = try call.until(6, every: 100) { isOpen(app) }
            try call.pause(1.5)     // it answers its scripts only once it has started up
        }
        let script = app.lowercased()
        func run(_ x: [String]) throws -> String { try MacScript.run(script, x, app: id, call) }
        var undo: (() -> Void)?
        if let v = a.num("volume") {
            let old = Double(try run(["volume", MacArgs.plain(v.rounded())])) ?? 50
            undo = { DispatchQueue.global().async { quietly { _ = try MacScript.run(script, ["volume", MacArgs.plain(old)], app: id, $0) } } }
            if what == nil, action == nil { return MacResult("\(app)'s own volume is \(Int(v)).", undo: undo) }
        }
        if let what {
            if app == "Spotify" {
                guard let link else {
                    guard let u = URL(string: "spotify:search:" + (what.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")), NSWorkspace.shared.open(u) else { throw C9Error("Spotify did not open.") }
                    return MacResult("Spotify shows what it found for “\(clean(what, 60))”. It starts only links by itself: click the right one, or give its Spotify link.")
                }
                return MacResult(say(track(try run(["link", link]), app)), undo: undo)
            }
            let r = try run(["find", what, a.text("kind") ?? "any"])
            if r == "none" { throw C9Error("“\(clean(what, 60))” is not in the Music library. What is only in Apple Music's catalogue cannot be started from outside.") }
            return MacResult(say(track(r, app)), undo: undo)
        }
        let r = try run([action ?? "now"])
        if ["play", "pause", "toggle"].contains(action ?? "") { undo = { DispatchQueue.global().async { quietly { _ = try MacScript.run(script, ["toggle"], app: id, $0) } } } }
        return MacResult(say(track(r, app)), undo: undo)
    }
    /// For an undo: a call of its own that nobody cancels.
    private static func quietly(_ f: (MacCall) throws -> Void) { try? f(MacCall { false }) }

    /// The play, next and previous keys of the keyboard, for whatever app plays now.
    fileprivate static func key(_ what: String, _ call: MacCall) throws -> MacResult {
        guard axTrusted() else { throw C9Error("Claude9 has no Accessibility permission yet. Turn Claude9 on in System Settings › Privacy & Security › Accessibility.") }
        let code = what == "next" ? 17 : what == "previous" ? 18 : 16
        // The key goes to whatever plays. Is all that is to be heard from apps that they keep Claude9 out of, it is one of those.
        if KeptOut.some, !testMode {
            let l = SoundUse.players().map { MacAccess.responsible(for: $0) }
            if let p = l.first, l.allSatisfy(KeptOut.has(pid:)) { throw C9Error("Not done: \(KeptOut.why(appName(p))).") }
        }
        try call.onMain {
            for down in [true, false] {
                let e = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00), timestamp: 0, windowNumber: 0, context: nil,
                                           subtype: 8, data1: code << 16 | (down ? 0xA : 0xB) << 8, data2: -1)?.cgEvent
                e?.setIntegerValueField(.eventSourceUserData, value: c9EventTag)
                e?.post(tap: .cghidEventTap)
            }
        }
        return MacResult("Pressed the \(what == "toggle" ? "play/pause" : what) key.")
    }
}

// MARK: - browser tabs, notes, shortcuts

enum MacBrowser {
    struct Tab: Equatable { let window: String; let index: Int; let active: Bool; let title: String; let address: String }
    private static let ids = ["Chrome": "com.google.Chrome", "Safari": "com.apple.Safari"]

    static func parse(_ s: String) -> [Tab] {
        MacScript.rows(s).compactMap { $0.count >= 5 ? Tab(window: $0[0], index: Int($0[1]) ?? 0, active: $0[2] == "true", title: $0[3], address: $0[4...].joined()) : nil }
    }
    /// Addresses can carry sign-in keys: those parts are left out.
    static func shown(_ a: String) -> String {
        guard var c = URLComponents(string: a) else { return clean(a, 200) }
        c.queryItems = c.queryItems?.map { i in i.name.range(of: "token|key|code|secret|session|auth|sig|password|pwd|sid", options: [.regularExpression, .caseInsensitive]) != nil ? URLQueryItem(name: i.name, value: "…") : i }
        if (c.fragment ?? "").contains("=") { c.fragment = nil }
        c.user = nil; c.password = nil
        return clean(c.string?.removingPercentEncoding ?? a, 200)
    }
    private static func browser(_ q: String?) throws -> String {
        let open = ["Chrome", "Safari"].filter { b in ids[b].map { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty } ?? false }
        if let q { guard open.contains(q) else { throw C9Error("\(q) is not open.") }; return q }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, may = open.filter { !KeptOut.has(ids[$0] ?? "") }
        // One that the person keeps Claude9 out of only when there is no other: then that is the answer.
        guard let b = may.first(where: { ids[$0] == front }) ?? may.first ?? open.first else { throw C9Error("Neither Chrome nor Safari is open.") }
        return b
    }
    fileprivate static func tabs(_ a: MacArgs, _ call: MacCall) throws -> MacResult {
        if a.has("switch"), a.has("close") { throw C9Error("tabs takes either switch or close.") }
        let b = try browser(a.text("in")), id = ids[b] ?? "", script = b.lowercased()
        if KeptOut.has(id) { throw C9Error("Not done: \(KeptOut.why(b)).") }
        let all = parse(try MacScript.run(script + " tabs", [], app: id, call))
        if all.isEmpty { return MacResult("\(b) has no open tabs" + (b == "Chrome" ? " (private windows are not looked at)." : ".")) }
        guard let q = a.text("switch") ?? a.text("close") else {
            if a.flag("front") == true { guard let t = all.first(where: \.active) else { return MacResult("No tab is in front.") }; return MacResult("“\(clean(t.title, 120))”\n\(shown(t.address))") }
            var last = "", n = 0
            return MacResult("Tabs in \(b):\n" + all.prefix(80).map { t in
                n += 1
                let w = t.window == last ? "" : "window\n"; last = t.window
                return "\(w)\(n)\(t.active ? " (in front)" : ""): \(clean(t.title, 80)) | \(clean(shown(t.address), 110))"
            }.joined(separator: "\n") + (all.count > 80 ? "\n… and \(all.count - 80) more" : ""))
        }
        let t: Tab
        if let n = Int(q) { guard all.indices.contains(n - 1) else { throw C9Error("There are only \(all.count) tabs.") }; t = all[n - 1] }
        else {
            guard let i = MacApps.best(q, all.map(\.title)) ?? all.firstIndex(where: { $0.address.localizedCaseInsensitiveContains(q) }) else { throw C9Error("No tab in \(b) fits “\(clean(q, 40))”.") }
            t = all[i]
        }
        let closing = a.has("close")
        guard try MacScript.run(script + " tab", [closing ? "close" : "switch", t.window, "\(t.index)", t.address], app: id, call) == "ok" else { throw C9Error("The tabs have changed in the meantime. List them again.") }
        if !closing { return MacResult("\(b) shows “\(clean(t.title, 80))”.") }
        let again = URL(string: t.address).flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }, app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        return MacResult("Closed “\(clean(t.title, 80))”.", undo: again.flatMap { u in app.map { x in { let c = NSWorkspace.OpenConfiguration(); c.activates = false; NSWorkspace.shared.open([u], withApplicationAt: x, configuration: c) } } })
    }
}

enum MacNotes {
    static func html(_ title: String?, _ text: String?) -> String {
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
        let lines = (text ?? "").replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").map { "<div>\($0.isEmpty ? "<br>" : esc($0))</div>" }.joined()
        return (title.map { "<div><h1>\(esc($0))</h1></div>" } ?? "") + (text == nil ? "" : lines)
    }
    private static let id = "com.apple.Notes"
    fileprivate static func add(_ title: String?, _ text: String?, folder: String?, _ call: MacCall) throws -> MacResult {
        if title == nil && text == nil { throw C9Error("note add needs title or text.") }
        let note = try MacScript.run("note add", [html(title, text), folder ?? ""], app: id, seconds: 15, call)
        return MacResult("Added the note “\(clean(title ?? text ?? "", 60))”.", undo: { DispatchQueue.global().async { _ = try? MacScript.run("note remove", [note], app: id, MacCall { false }) } })
    }
    fileprivate static func find(_ q: String, _ n: Int, _ call: MacCall) throws -> MacResult {
        // Looking inside hundreds of notes takes Notes a while.
        let rows = MacScript.rows(try MacScript.run("notes find", [q, "\(n)"], app: id, seconds: 25, call)).filter { $0.count >= 3 }
        return MacResult(rows.isEmpty ? "No note has “\(clean(q, 60))”. (Locked notes are not looked at.)" : rows.map { "“\(clean($0[0], 80))” (\($0[1].prefix(16).replacingOccurrences(of: "T", with: " ")))\n\($0[2])" }.joined(separator: "\n\n"))
    }
}

enum MacShortcuts {
    private static let tool = "/usr/bin/shortcuts"
    fileprivate static func names(_ call: MacCall) throws -> [String] {
        try MacChild.run(tool, ["list"], seconds: 10, call).text.split(separator: "\n").map(String.init)
    }
    fileprivate static func run(_ q: String, _ call: MacCall) throws -> MacResult {
        let all = try names(call)
        // The whole name only: the person was asked about this one, not about one that is called almost the same.
        guard let n = all.first(where: { $0 == q }) ?? all.first(where: { $0.lowercased() == q.lowercased() }) else {
            throw C9Error("No shortcut is called exactly “\(clean(q, 60))”." + (MacApps.best(q, all).map { " Did you mean “\(all[$0])”?" } ?? ""))
        }
        let r = try MacChild.run(tool, ["run", "--", n], seconds: 120, call)      // a shortcut may ask the person something
        guard r.status == 0 else { throw C9Error("“\(n)” ended with an error: \(clean(r.error, 160))") }
        return MacResult("“\(n)” has run." + (r.text.isEmpty ? "" : "\n" + r.text.prefix(4000)))
    }
}

// MARK: - pictures and recordings of the screen

enum MacScreen {
    fileprivate static func access() throws {
        guard !CGPreflightScreenCaptureAccess() else { return }
        if !testMode, uiEnabled { CGRequestScreenCaptureAccess() }
        throw C9Error("Claude9 may not see the screen yet. Turn Claude9 on in System Settings › Privacy & Security › Screen & System Audio Recording, then start it again.")
    }
    /// "100,200,640,480" as an area in screen points from the top left.
    static func area(_ s: String) throws -> CGRect {
        let n = s.split(whereSeparator: { ", x[]".contains($0) }).compactMap { Double($0) }
        guard n.count == 4, n.allSatisfy({ abs($0) < 100_000 }), n[2] >= 4, n[3] >= 4 else { throw C9Error("area must be x,y,width,height in screen points, like “100,200,640,480”.") }
        return CGRect(x: n[0], y: n[1], width: n[2], height: n[3])
    }
    private static func secret(_ app: SCRunningApplication) -> Bool {
        if app.processID == getpid() || MacApps.blocked(cachedPolicy(app.processID)) { return true }
        if #available(macOS 15, *) { return false }
        return app.bundleIdentifier == "com.apple.systempreferences"        // saved passwords were shown there before macOS 15
    }
    /// What is filmed or photographed, and the processes that are kept out of it: Claude9 itself and private apps, those
    /// whose windows are hidden at the moment included.
    /// `also`: programs of macOS that would show something of an app the person keeps Claude9 out of.
    fileprivate static func shot(app: NSRunningApplication?, area: CGRect?) async throws -> (filter: SCContentFilter, setup: SCStreamConfiguration, out: Set<pid_t>, also: Set<pid_t>) {
        let c = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false), cfg = SCStreamConfiguration()
        if let app {
            try mayRead(app.processIdentifier)          // they may have shut it since it was looked up
            let order = BG.windows(of: app.processIdentifier).filter { $0.layer == 0 }.map(\.id)
            guard let w = order.lazy.compactMap({ id in c.windows.first { $0.windowID == id } }).first else { throw C9Error("\(app.localizedName ?? "The app") has no window on this screen.") }
            let f = SCContentFilter(desktopIndependentWindow: w), k = CGFloat(max(1, f.pointPixelScale))
            cfg.width = max(2, Int(f.contentRect.width * k)); cfg.height = max(2, Int(f.contentRect.height * k))
            cfg.ignoreShadowsSingleWindow = true; cfg.showsCursor = false
            return (f, cfg, [], [])
        }
        func display(_ r: CGRect) -> SCDisplay? { c.displays.max { let a = $0.frame.intersection(r), b = $1.frame.intersection(r); return a.width * a.height < b.width * b.height } }
        guard let d = area.flatMap(display) ?? c.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? c.displays.first else { throw C9Error("No screen was found.") }
        let also = KeptOut.carriers(), out = c.applications.filter { secret($0) || also.contains($0.processID) }
        let f = SCContentFilter(display: d, excludingApplications: out, exceptingWindows: KeptOut.wallpaper(c, also))
        let k = CGFloat(max(1, f.pointPixelScale))
        var r = CGRect(origin: .zero, size: d.frame.size)
        if let area {
            r = area.intersection(d.frame).offsetBy(dx: -d.frame.minX, dy: -d.frame.minY)
            guard !r.isNull, r.width >= 4, r.height >= 4 else { throw C9Error("That area is not on any screen.") }
            cfg.sourceRect = r
        }
        cfg.width = Int(r.width * k); cfg.height = Int(r.height * k)
        cfg.showsCursor = false
        return (f, cfg, Set(out.map(\.processID)), also)
    }
    /// Private apps, and Claude9 itself, that have a window on the screen right now.
    private static func secretsOnScreen() -> Set<pid_t> {
        let l = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        return Set(l.compactMap { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value }).filter { $0 == getpid() || MacApps.blocked(cachedPolicy($0)) }
    }
    private static func windowApp(_ a: MacArgs) throws -> NSRunningApplication? {
        guard let q = a.text("app") else { return nil }
        let app = try MacApps.operable(q)
        if axTrusted(), Engine.shared.see(pid: app.processIdentifier).0.withheld { throw C9Error("Not done: part of that window belongs to an app that holds passwords.") }
        return app
    }
    private static func awaited<T>(_ call: MacCall, _ what: String, _ job: @escaping () async throws -> T) throws -> T {
        let box = MacBox<Result<T, Error>?>(nil), sem = DispatchSemaphore(value: 0)
        Task.detached { do { box.v = .success(try await job()) } catch { box.v = .failure(error) }; sem.signal() }
        guard try call.wait(sem, 10) else { throw C9Error("macOS did not hand over \(what) within 10 seconds.") }
        return try box.v!.get()
    }
    fileprivate static func picture(_ a: MacArgs, _ call: MacCall) throws -> MacResult {
        try access()
        let app = try windowApp(a), rect = try a.text("area").map(area)
        if let s = a.num("wait") { try call.pause(s) }
        let i = try awaited(call, "a picture") { let s = try await shot(app: app, area: rect); return try await SCScreenshotManager.captureImage(contentFilter: s.filter, configuration: s.setup) }
        guard let png = NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:]) else { throw C9Error("The picture could not be saved.") }
        let u = MacFiles.free(URL(fileURLWithPath: MacFiles.home).appendingPathComponent("Desktop/Screen \(MacTime.stamp()).png"))
        do { try png.write(to: u, options: .withoutOverwriting) } catch { throw MacFiles.noAccess(u) }
        var on = ""
        if a.flag("clipboard") ?? true { let pb = NSPasteboard.general; pb.clearContents(); if pb.setData(png, forType: .png) { on = " and on the clipboard" }; KeptOut.put() }
        return MacResult("Saved \(u.lastPathComponent) on the Desktop\(on), \(i.width)x\(i.height).", image: MacPicture.jpeg(i), file: u, undo: { _ = try? MacFiles.trash(u) })
    }

    // MARK: recording

    private static let lock = NSLock()
    private static var current: AnyObject?
    static var recording: Bool { lock.lock(); defer { lock.unlock() }; return current != nil }
    /// The person has shut an app, or lets it be used again: what is being filmed goes by that at once.
    static func rulesChanged() {
        lock.lock(); let c = current; lock.unlock()
        if #available(macOS 15, *) { (c as? Recorder)?.rulesChanged() }
    }

    /// Goes on by itself after `record` has answered: ends after its time, on stop, on the emergency stop, when the
    /// screen is locked, when the person shuts the app that is filmed, or when macOS ends it.
    @available(macOS 15, *) private final class Recorder: NSObject, SCStreamDelegate, SCRecordingOutputDelegate, @unchecked Sendable {
        let url: URL, app: NSRunningApplication?, area: CGRect?, until: Date
        let q = DispatchQueue(label: "claude9.record"), finished = DispatchSemaphore(value: 0)
        // All of these belong to `q`.
        private var stream: SCStream?, timer: DispatchSourceTimer?, ending = false, out = Set<pid_t>(), also = Set<pid_t>(), changing = false, stale = false
        init(url: URL, app: NSRunningApplication?, area: CGRect?, seconds: Double) { self.url = url; self.app = app; self.area = area; until = Date().addingTimeInterval(seconds) }

        func start(sound: Bool) async throws {
            let first = try await shot(app: app, area: area), cfg = first.setup
            cfg.showsCursor = true; cfg.minimumFrameInterval = CMTime(value: 1, timescale: 30); cfg.capturesAudio = sound; cfg.excludesCurrentProcessAudio = true
            let s = SCStream(filter: first.filter, configuration: cfg, delegate: self), o = SCRecordingOutputConfiguration()
            o.outputURL = url; o.outputFileType = .mov
            try s.addRecordingOutput(SCRecordingOutput(configuration: o, delegate: self))
            // A stop may come at any point up to here. It must not be lost: nobody would end the recording any more.
            guard q.sync(execute: { stream = s; return !ending }) else { throw C9Error("cancelled") }
            try await s.startCapture()
            let on = q.sync { () -> Bool in
                if ending { return false }
                out = first.out; also = first.also
                let t = DispatchSource.makeTimerSource(queue: q)
                t.schedule(deadline: .now() + 0.25, repeating: 0.25)
                t.setEventHandler { [weak self] in self?.look() }
                t.resume(); timer = t
                return true
            }
            if !on { try? await s.stopCapture(); try? FileManager.default.removeItem(at: url); throw C9Error("cancelled") }
        }
        func rulesChanged() { q.async { self.stale = true; self.look() } }
        private func look() {
            if ending { return }
            if Date() >= until || Safety.shared.stopped || ScreenLock.blocked { end(); return }
            if let app {
                guard KeptOut.has(app.bundleIdentifier ?? "") else { return }
                let begun = timer != nil
                end()
                if begun { Bar.shared.append("I have stopped filming \(app.localizedName ?? "that app"), because I keep out of it now. What was filmed until then is on your Desktop: \(url.lastPathComponent).", .note) }
                return
            }
            // A private app that shows a window only now is taken out of the picture.
            guard !changing, let s = stream, stale || KeptOut.carriers() != also || !secretsOnScreen().isSubset(of: out) else { return }
            changing = true; stale = false
            Task {
                do {
                    let new = try await shot(app: nil, area: area), kept = new.out, others = new.also
                    try await s.updateContentFilter(new.filter)
                    // When that changed nothing, the next try can wait a second.
                    q.async { let pause = kept == self.out ? 1.0 : 0; self.out = kept; self.also = others; self.q.asyncAfter(deadline: .now() + pause) { self.changing = false } }
                } catch { q.async { self.end() } }
            }
        }
        func end() {
            if ending { return }; ending = true
            timer?.cancel(); timer = nil
            guard let s = stream else { close(); return }
            Task { try? await s.stopCapture(); self.close() }
        }
        private func close() {
            lock.lock(); if current === self { current = nil }; lock.unlock()
            finished.signal()
        }
        func stream(_ s: SCStream, didStopWithError error: Error) { q.async { self.timer?.cancel(); self.ending = true; self.close() } }
        func recordingOutput(_ o: SCRecordingOutput, didFailWithError error: Error) { q.async { self.end() } }
    }
    fileprivate static func record(_ a: MacArgs, _ call: MacCall) throws -> MacResult {
        guard #available(macOS 15, *) else { throw C9Error("Recording the screen this way needs macOS 15 or later.") }
        lock.lock(); let running = current as? Recorder; lock.unlock()
        if a.flag("stop") == true {
            guard let r = running else { return MacResult("No recording is running.") }
            r.q.async { r.end() }
            _ = try call.wait(r.finished, 8)
            return MacResult("The recording is on the Desktop: \(r.url.lastPathComponent).", file: r.url, undo: { _ = try? MacFiles.trash(r.url) })
        }
        if running != nil { throw C9Error("A recording is running already. End it with stop:true.") }
        try access()
        let secs = a.num("seconds") ?? 30, app = try windowApp(a), rect = try a.text("area").map(area)
        let u = MacFiles.free(URL(fileURLWithPath: MacFiles.home).appendingPathComponent("Desktop/Recording \(MacTime.stamp()).mov"))
        let r = Recorder(url: u, app: app, area: rect, seconds: secs)
        lock.lock(); let free = current == nil; if free { current = r }; lock.unlock()
        guard free else { throw C9Error("A recording is running already. End it with stop:true.") }
        let sound = a.flag("sound") ?? false
        do { try awaited(call, "the screen") { try await r.start(sound: sound) } } catch { r.q.async { r.end() }; lock.lock(); if current === r { current = nil }; lock.unlock(); throw error }
        return MacResult("Recording for \(MacArgs.plain(secs)) seconds. It will be on the Desktop as \(u.lastPathComponent). stop:true ends it sooner.", file: u)
    }
}

// MARK: - camera

/// When a camera that has just been switched on sees properly: its picture has stopped getting brighter or darker.
/// Mac cameras do not say so themselves.
struct MacSettle {
    private var first = -1.0, last = -1.0, calm = 0
    static let least = 300.0, most = 1200.0     // ms after the first picture
    /// `brightness` 0 to 255, `at` in ms. True once the picture is good to take.
    mutating func add(_ brightness: Double, at: Double) -> Bool {
        if first < 0 { first = at }
        calm = last >= 0 && brightness > 6 && abs(brightness - last) <= max(1, last * 0.015) ? calm + 1 : 0
        last = brightness
        return at - first >= MacSettle.most || (at - first >= MacSettle.least && calm >= 4)
    }
}

enum MacCamera {
    private static let busy = NSLock()

    /// The camera in the Mac, unless another one is named. An iPhone is used only when it is asked for.
    fileprivate static func pick(_ q: String?) throws -> AVCaptureDevice {
        if let q {
            let all = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified).devices
            guard let i = MacApps.best(q, all.map(\.localizedName)) else { throw C9Error("No camera is called “\(clean(q, 40))”. There is: \(all.map(\.localizedName).joined(separator: ", ")).") }
            return all[i]
        }
        let own = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .unspecified).devices.first
        guard let d = own ?? AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified).devices.first else { throw C9Error("This Mac has no camera of its own. Name one with camera.") }
        return d
    }

    /// One use of the camera. Everything about the session happens on one queue, so `close` always comes after an
    /// `open` that was still on its way, and the camera is off in every case.
    private final class Use: NSObject, AVCapturePhotoCaptureDelegate, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureFileOutputRecordingDelegate {
        let session = AVCaptureSession(), q = DispatchQueue(label: "claude9.camera", qos: .userInitiated), frames = DispatchQueue(label: "claude9.camera.frames", qos: .userInitiated)
        let photo = AVCapturePhotoOutput(), look = AVCaptureVideoDataOutput(), movie = AVCaptureMovieFileOutput()
        let settled = DispatchSemaphore(value: 0), taken = DispatchSemaphore(value: 0), written = DispatchSemaphore(value: 0)
        private(set) var data: Data?, error: Error?
        private var settle = MacSettle(), ready = false, closed = false, starts: UInt64 = 0

        func open(_ d: AVCaptureDevice, film: Bool, sound: Bool, failed: @escaping (Error) -> Void) {
            q.async { [self] in
                if closed { return }
                do {
                    session.beginConfiguration()
                    let i = try AVCaptureDeviceInput(device: d)
                    if session.canAddInput(i) { session.addInput(i) }
                    if film {
                        session.sessionPreset = session.canSetSessionPreset(.high) ? .high : .medium
                        if sound, let m = AVCaptureDevice.default(for: .audio), let mi = try? AVCaptureDeviceInput(device: m), session.canAddInput(mi) { session.addInput(mi) }
                        if session.canAddOutput(movie) { session.addOutput(movie) }
                    } else {
                        session.sessionPreset = .photo
                        if session.canAddOutput(photo) { session.addOutput(photo); photo.maxPhotoQualityPrioritization = .balanced }
                    }
                    look.alwaysDiscardsLateVideoFrames = true
                    look.setSampleBufferDelegate(self, queue: frames)
                    if session.canAddOutput(look) { session.addOutput(look) }
                    session.commitConfiguration()
                    starts = nowNs()
                    session.startRunning()
                    if !session.isRunning { throw C9Error("The camera did not start. Another app may be using it.") }
                } catch { failed(error) }
            }
        }
        func close() {
            q.async { [self] in
                closed = true
                if movie.isRecording { movie.stopRecording() }
                if session.isRunning { session.stopRunning() }
                for i in session.inputs { session.removeInput(i) }
            }
        }
        func shoot() {
            q.async { [self] in
                guard !closed, photo.connection(with: .video) != nil else { error = C9Error("The camera gave no picture."); taken.signal(); return }
                let s = photo.availablePhotoCodecTypes.contains(.jpeg) ? AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg]) : AVCapturePhotoSettings()
                s.photoQualityPrioritization = .balanced
                photo.capturePhoto(with: s, delegate: self)
            }
        }
        func film(to u: URL, seconds: Double) {
            q.async { [self] in
                guard !closed, movie.connection(with: .video) != nil else { error = C9Error("The camera cannot film."); written.signal(); return }
                movie.maxRecordedDuration = CMTime(seconds: seconds, preferredTimescale: 600)
                movie.startRecording(to: u, recordingDelegate: self)
            }
        }
        func photoOutput(_ o: AVCapturePhotoOutput, didFinishProcessingPhoto p: AVCapturePhoto, error e: Error?) {
            data = p.fileDataRepresentation(); error = e
            close()                     // off before the file is even written
            taken.signal()
        }
        func fileOutput(_ o: AVCaptureFileOutput, didFinishRecordingTo u: URL, from: [AVCaptureConnection], error e: Error?) {
            // Reaching the length that was asked for is reported as an error too.
            if let e, !((e as NSError).userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool ?? false) { error = e }
            written.signal()
        }
        func captureOutput(_ o: AVCaptureOutput, didOutput b: CMSampleBuffer, from: AVCaptureConnection) {
            guard !ready, let px = CMSampleBufferGetImageBuffer(b) else { return }
            if settle.add(MacCamera.brightness(px), at: msSince(starts)) { ready = true; settled.signal() }
        }
    }
    /// Average brightness from a few thousand points, 0 to 255.
    static func brightness(_ px: CVPixelBuffer) -> Double {
        CVPixelBufferLockBaseAddress(px, .readOnly); defer { CVPixelBufferUnlockBaseAddress(px, .readOnly) }
        let planar = CVPixelBufferIsPlanar(px)
        guard let base = planar ? CVPixelBufferGetBaseAddressOfPlane(px, 0) : CVPixelBufferGetBaseAddress(px) else { return 0 }
        let w = CVPixelBufferGetWidth(px), h = CVPixelBufferGetHeight(px), row = planar ? CVPixelBufferGetBytesPerRowOfPlane(px, 0) : CVPixelBufferGetBytesPerRow(px)
        // Unplanar pictures from a camera are 32 bit colour (green is the second byte) or 4:2:2, where every second byte is brightness.
        let step = planar ? 1 : max(1, row / max(w, 1)), offset = planar ? 0 : CVPixelBufferGetPixelFormatType(px) == kCVPixelFormatType_422YpCbCr8_yuvs ? 0 : 1
        let p = base.assumingMemoryBound(to: UInt8.self)
        var sum = 0, n = 0
        for y in stride(from: h / 40, to: h, by: max(1, h / 40)) { for x in stride(from: w / 60, to: w, by: max(1, w / 60)) { sum += Int(p[y * row + x * step + offset]); n += 1 } }
        return n > 0 ? Double(sum) / Double(n) : 0
    }

    private static func start(_ a: MacArgs, film: Bool, sound: Bool, _ call: MacCall) throws -> Use {
        let d = try pick(a.text("camera")), use = Use()
        final class Box { var e: Error?; let l = NSLock() }
        let box = Box(), count = a.num("countdown") ?? 0, t0 = nowNs()
        use.open(d, film: film, sound: sound) { e in box.l.lock(); box.e = e; box.l.unlock(); use.settled.signal() }
        do {
            // The camera warms up during the countdown, so a countdown adds nothing to it.
            guard try call.wait(use.settled, 8) else { throw C9Error("The camera gave no picture within 8 seconds.") }
            box.l.lock(); let e = box.e; box.l.unlock()
            if let e { throw e }
            let left = count - msSince(t0) / 1000
            if left > 0 { try call.pause(left) }
        } catch { use.close(); throw error }
        return use
    }
    fileprivate static func photo(_ a: MacArgs, _ call: MacCall) throws -> MacResult {
        try MacAccess.camera(.video, call)
        guard busy.try() else { throw C9Error("The camera is already in use by Claude9.") }
        defer { busy.unlock() }
        let use = try start(a, film: false, sound: false, call)
        defer { use.close() }
        use.shoot()
        guard try call.wait(use.taken, 5) else { throw C9Error("The camera gave no picture.") }
        guard let d = use.data else { throw C9Error("The camera gave no picture\(use.error.map { ": " + $0.localizedDescription } ?? ".")") }
        let u = MacFiles.free(try MacFiles.pictures().appendingPathComponent("Photo \(MacTime.stamp()).jpg"))
        try d.write(to: u, options: .withoutOverwriting)
        return MacResult("Took a picture: \(u.lastPathComponent) in Pictures › Claude9.", image: MacPicture.load(u, longest: 1000).flatMap { MacPicture.jpeg($0) }, file: u, undo: { _ = try? MacFiles.trash(u) })
    }
    fileprivate static func video(_ a: MacArgs, _ call: MacCall) throws -> MacResult {
        let secs = a.num("seconds") ?? 10, sound = a.flag("sound") ?? true
        try MacAccess.camera(.video, call)
        if sound { try MacAccess.camera(.audio, call) }
        guard busy.try() else { throw C9Error("The camera is already in use by Claude9.") }
        defer { busy.unlock() }
        let use = try start(a, film: true, sound: sound, call)
        defer { use.close() }
        let u = MacFiles.free(try MacFiles.pictures().appendingPathComponent("Video \(MacTime.stamp()).mov"))
        use.film(to: u, seconds: secs)
        do {
            guard try call.wait(use.written, secs + 8) else { throw C9Error("The video did not come to an end.") }
            if let e = use.error { throw C9Error("The camera stopped filming: \((e as? C9Error)?.msg ?? e.localizedDescription)") }
        } catch {
            use.close(); _ = use.written.wait(timeout: .now() + 2)
            try? FileManager.default.removeItem(at: u)
            throw error
        }
        return MacResult("Filmed \(MacArgs.plain(secs)) seconds: \(u.lastPathComponent) in Pictures › Claude9.", file: u, undo: { _ = try? MacFiles.trash(u) })
    }
}

// MARK: - timer

enum MacTimer {
    static func widget(title: String?, seconds: Double?, minutes: Double?, hours: Double?, until: MacTime.Moment?, now: Date = Date()) throws -> (until: Date, widget: [String: Any]) {
        let length = (seconds ?? 0) + (minutes ?? 0) * 60 + (hours ?? 0) * 3600
        if (length > 0) == (until != nil) { throw C9Error("timer needs either a length (minutes, seconds, hours) or until.") }
        var end = until?.date ?? now.addingTimeInterval(length)
        if until != nil, end <= now, now.timeIntervalSince(end) < 86_400 { end = Calendar.current.date(byAdding: .day, value: 1, to: end) ?? end }    // "7:00", said in the evening
        guard end > now, end.timeIntervalSince(now) < 604_800 else { throw C9Error("The timer must end within the next 7 days.") }
        // The widget can be paused, and goes on after a new start of Claude9. It knows no more than a day.
        let left = end.timeIntervalSince(now)
        if left <= 86_400 { return (end, ["gallery": "timer", "with": ["seconds": left.rounded(), "label": title == "Timer" ? "" : title ?? ""]]) }
        return (end, ["kind": "timer", "title": title ?? "Timer", "until": MacTime.iso(end)])
    }
}

// MARK: - the list of actions

private func act(_ group: String, _ name: String, also: [String] = [], _ takes: [MacArg] = [], _ use: String,
                 does: @escaping (MacArgs) -> Effect = { _ in .change }, _ body: @escaping (MacArgs, MacCall) throws -> MacResult) -> MacAction {
    MacAction(name: name, use: use,
              does: { raw in (try? MacArgs.check(raw, name, takes)).map(does) ?? .none },        // wrong arguments: run will refuse them
              run: { raw, cancelled in
                  let a = try MacArgs.check(raw, name, takes)
                  return try withoutActuallyEscaping(cancelled) { ask in
                      let call = MacCall(ask)
                      defer { call.end() }
                      try call.check()
                      let effect = does(a)
                      if effect != .none { audit("mac \(name) (\(a.names))") }       // names of the arguments only, never what they say
                      do {
                          var r = try body(a, call)
                          if let undo = r.undo {
                              r.undo = { try MacCall.allowed(); try undo(); audit("mac \(name) undone") }
                          }
                          return r
                      } catch let e as C9Error { throw e } catch {
                          let n = error as NSError
                          if n.domain == NSCocoaErrorDomain, [NSFileReadNoPermissionError, NSFileWriteNoPermissionError].contains(n.code) {
                              throw C9Error("macOS does not let Claude9 into that folder. Turn it on for Claude9 in System Settings › Privacy & Security › Files & Folders.")
                          }
                          throw C9Error("\(name) did not work: \(error.localizedDescription)")
                      }
                  }
              }, group: group, also: also, takes: takes)
}
private extension MacArgs { var names: String { v.keys.sorted().joined(separator: ", ") } }

private func t(_ n: String, _ most: Int = 300, must: Bool = false, also: [String] = []) -> MacArg { MacArg(name: n, kind: .text(most), must: must, also: also) }
private func n(_ n: String, _ r: ClosedRange<Double>, must: Bool = false, also: [String] = []) -> MacArg { MacArg(name: n, kind: .number(r), must: must, also: also) }
private func f(_ n: String, also: [String] = []) -> MacArg { MacArg(name: n, kind: .flag, also: also) }
private func c(_ n: String, _ l: [String], must: Bool = false, also: [String] = []) -> MacArg { MacArg(name: n, kind: .choice(l), must: must, also: also) }
private func d(_ n: String, must: Bool = false, also: [String] = []) -> MacArg { MacArg(name: n, kind: .date, must: must, also: also) }
private func l(_ n: String, _ most: Int, must: Bool = false, also: [String] = []) -> MacArg { MacArg(name: n, kind: .list(most), must: must, also: also) }

private let onOff = ["on/yes/true/enable/start", "off/no/false/disable/stop"]
private func names(_ l: [String]) -> String { l.prefix(5).map { "“\(clean(URL(fileURLWithPath: $0).lastPathComponent, 50))”" }.joined(separator: ", ") + (l.count > 5 ? " and \(l.count - 5) more" : "") }
private func percent(_ d: Double?) -> String { d.map { "\(Int($0.rounded()))%" } ?? "unknown" }

enum Mac {
    static let actions: [MacAction] = seeing + sound + machine + apps + files + people + screen

    private static let seeing: [MacAction] = [
        act("Camera", "photo", also: ["selfie", "take a selfie", "take a picture", "take photo", "picture", "camera", "snapshot"], [n("countdown", 0...10, also: ["delay", "seconds"]), t("camera", 80)],
            "photo countdown:0-10, camera:name. Takes a selfie in about a second and shows it to you.") { a, k in try MacCamera.photo(a, k) },
        act("Camera", "video", also: ["film", "record video", "selfie video"], [n("seconds", 1...60, also: ["duration", "length"]), n("countdown", 0...10, also: ["delay"]), t("camera", 80), f("sound", also: ["audio"])],
            "video seconds:1-60, countdown:0-10, sound:false, camera:name. Films with the camera.") { a, k in try MacCamera.video(a, k) },
    ]

    private static let sound: [MacAction] = [
        act("Sound and speech", "volume", also: ["mute", "unmute", "sound", "sound volume"], [n("to", 0...100, also: ["level", "value", "percent", "set"]), n("by", -100...100, also: ["change"]), f("mute", also: ["muted"])],
            "volume to:0-100 | by:±n | mute:true or false. Without arguments: says how loud it is.", does: { $0.isEmpty ? .none : .change }) { a, _ in
            let old = MacSound.volume(), was = MacSound.muted()
            if a.isEmpty { return MacResult(was ? "Muted (\(percent(old)))." : "The volume is \(percent(old)).") }
            if a.has("to") && a.has("by") { throw C9Error("volume takes either to or by.") }
            if a.has("to") || a.has("by") {
                let new = min(max(a.num("to") ?? (old ?? 0) + (a.num("by") ?? 0), 0), 100)
                try MacSound.setVolume(new)
                if was, new > 0, a.flag("mute") == nil { try MacSound.setMuted(false) }
            }
            if let m = a.flag("mute") { try MacSound.setMuted(m) }
            return MacResult(MacSound.muted() ? "Muted." : "The volume is \(percent(MacSound.volume())).", undo: { if let old { try? MacSound.setVolume(old) }; try? MacSound.setMuted(was) })
        },
        act("Sound and speech", "output", also: ["sound output", "speaker", "speakers", "headphones", "audio device", "microphone"], [t("to", 80, also: ["name", "device", "output"]), t("input", 80, also: ["microphone"])],
            "output to:name | input:name. Lists or chooses speakers, headphones and the microphone.", does: { $0.isEmpty ? .none : .change }) { a, _ in
            if a.isEmpty {
                func row(_ i: Bool) -> String { let c = MacSound.device(input: i)?.id; return MacSound.devices(input: i).map { $0.name + ($0.id == c ? " (in use)" : "") }.joined(separator: ", ") }
                return MacResult("Sound goes to: \(row(false))\nMicrophones: \(row(true))")
            }
            let old = (MacSound.device(), MacSound.device(input: true))
            var said: [String] = []
            if let q = a.text("to") { let x = try MacSound.find(q, input: false); try MacSound.choose(x, input: false); said.append("Sound now goes to \(x.name).") }
            if let q = a.text("input") { let x = try MacSound.find(q, input: true); try MacSound.choose(x, input: true); said.append("The microphone is now \(x.name).") }
            return MacResult(said.joined(separator: " "), undo: {
                if a.has("to"), let o = old.0 { try? MacSound.choose(o, input: false) }
                if a.has("input"), let o = old.1 { try? MacSound.choose(o, input: true) }
            })
        },
        act("Sound and speech", "say", also: ["speak", "read aloud", "say aloud"], [t("text", 5000), t("voice", 60), n("speed", 0.5...2), f("stop")],
            "say text:words, voice:name, speed:0.5-2 | stop:true. Speaks aloud in the text's language.") { a, _ in
            if a.flag("stop") == true { MacSpeech.stop(); return MacResult("Silent.") }
            guard let s = a.text("text") else { throw C9Error("say needs text, or stop:true.") }
            let v = try MacSpeech.say(s, voice: a.text("voice"), speed: a.num("speed"))
            return MacResult("Speaking with \(v).", undo: { MacSpeech.stop() })
        },
        act("Sound and speech", "music", also: ["now playing", "what is playing", "spotify", "apple music", "song", "play music"],
            [c("do", ["now/status/what", "play/resume/start", "pause/stop", "toggle/play pause/playpause", "next/skip", "previous/back/prev"], also: ["action", "command"]), t("play", 200, also: ["what", "name", "query", "link"]),
             c("kind", ["song/track", "playlist", "artist", "album"]), c("app", ["Spotify", "Music/Apple Music/iTunes"]), n("volume", 0...100)],
            "music do:play|pause|next|previous | play:name or link, kind:playlist, app:Spotify|Music, volume:0-100.",
            does: { a in a.isEmpty || (a.text("do") == "now" && !a.has("play") && !a.has("volume")) ? .none : .change }) { a, k in try MacMusic.music(a, k) },
        act("Sound and speech", "media keys", also: ["media", "media key", "play pause key"], [c("press", ["toggle/play/pause/play pause", "next/skip", "previous/back/prev"], also: ["key", "do"])],
            "media keys press:toggle|next|previous. For players other than Spotify and Music.") { a, k in try MacMusic.key(a.text("press") ?? "toggle", k) },
    ]

    private static let machine: [MacAction] = [
        act("Display", "brightness", also: ["screen brightness"], [n("to", 0...100, also: ["level", "value", "percent", "set"]), n("by", -100...100, also: ["change"])],
            "brightness to:0-100 | by:±n. The built-in screen.", does: { $0.isEmpty ? .none : .change }) { a, _ in
            let old = MacDisplay.brightness()
            if a.isEmpty { return MacResult("The brightness is \(percent(old)).") }
            if a.has("to") && a.has("by") { throw C9Error("brightness takes either to or by.") }
            try MacDisplay.setBrightness(a.num("to") ?? (old ?? 50) + (a.num("by") ?? 0))
            return MacResult("The brightness is \(percent(MacDisplay.brightness())).", undo: { if let old { try? MacDisplay.setBrightness(old) } })
        },
        act("Display", "dark mode", also: ["dark", "appearance", "light mode"], [c("to", onOff + ["toggle/switch"], also: ["set", "state", "on"])],
            "dark mode to:on|off|toggle. Without arguments: says which it is.", does: { $0.isEmpty ? .none : .change }) { a, k in
            let was = MacDisplay.dark
            guard let to = a.text("to") else { return MacResult(was ? "Dark mode is on." : "Dark mode is off.") }
            let new = to == "toggle" ? !was : to == "on"
            if new == was { return MacResult("Dark mode is \(was ? "on" : "off") already.") }
            _ = try MacScript.run("dark", [new ? "on" : "off"], app: "com.apple.systemevents", k)
            return MacResult("Dark mode is \(new ? "on" : "off").", undo: { DispatchQueue.global().async { _ = try? MacScript.run("dark", [was ? "on" : "off"], app: "com.apple.systemevents", MacCall { false }) } })
        },
        act("Display", "keep awake", also: ["awake", "stay awake", "caffeinate", "no sleep"], [n("minutes", 1...1440, also: ["for"]), f("off", also: ["stop"])],
            "keep awake minutes:1-1440 | off:true. The Mac and its screen do not go to sleep.") { a, _ in
            if a.flag("off") == true { let was = MacPower.awakeUntil != nil; MacPower.letSleep(); return MacResult(was ? "The Mac may sleep again." : "Claude9 was not keeping the Mac awake.") }
            let m = a.num("minutes") ?? 60
            try MacPower.keepAwake(minutes: m)
            return MacResult("The Mac stays awake until \(MacTime.clock(Date().addingTimeInterval(m * 60))).", undo: { MacPower.letSleep() })
        },
        act("Display", "display off", also: ["screen off", "turn off display", "display sleep"], [],
            "display off. The screen goes dark; the Mac goes on working.") { _, k in
            guard try MacChild.run("/usr/bin/pmset", ["displaysleepnow"], seconds: 5, k).status == 0 else { throw C9Error("macOS did not switch the screen off.") }
            return MacResult("The screen is off. Any key brings it back.")
        },
        act("Display", "wallpaper", also: ["desktop picture", "background", "set wallpaper"], [t("path", 1024, must: true, also: ["file", "image", "to"])],
            "wallpaper path:image file.") { a, k in try MacDisplay.wallpaper(try MacFiles.place(a.text("path") ?? "", .read), k) },

        act("Network", "wifi", also: ["wi fi", "wlan", "wireless"], [c("to", onOff, also: ["set", "state", "on"])],
            "wifi to:on|off. Without arguments: its state. Off cuts you off from the person as well.", does: { $0.isEmpty ? .none : .change }) { a, _ in
            guard let w = MacNet.wifi() else { throw C9Error("This Mac has no Wi-Fi.") }
            guard let to = a.text("to") else {
                return MacResult(!w.on ? "Wi-Fi is off." : !w.connected ? "Wi-Fi is on, but not connected." : "Wi-Fi is connected\(w.name.map { " to “\($0)”" } ?? ""), signal \(w.bars) of 3, \(w.megabits) Mbit/s.")
            }
            try MacNet.setWifi(to == "on")
            return MacResult("Wi-Fi is \(to).", undo: { try? MacNet.setWifi(w.on) })
        },
        act("Network", "bluetooth", also: ["blue tooth"], [c("to", onOff, also: ["set", "state", "on"])],
            "bluetooth to:on|off. Without arguments: its state, connected devices and their batteries.", does: { $0.isEmpty ? .none : .change }) { a, k in
            guard let to = a.text("to") else {
                let b = try MacNet.bluetooth(k)
                return MacResult("Bluetooth is \(b.on ? "on" : "off")." + (b.devices.isEmpty ? (b.on ? " Nothing is connected." : "") : "\n" + b.devices.map { $0.name + ($0.kind.isEmpty ? "" : " (\($0.kind))") + ($0.battery.map { ": " + $0 } ?? "") }.joined(separator: "\n")))
            }
            try MacNet.setBluetooth(to == "on", k)
            return MacResult("Bluetooth is \(to).", undo: { DispatchQueue.global().async { try? MacNet.setBluetooth(to != "on", MacCall { false }) } })
        },
        act("Network", "network", also: ["ip", "ip address", "internet", "network speed", "connection"], [],
            "network. The Mac's addresses and how much is coming in and going out.", does: { _ in .none }) { _, _ in
            let s = MacNet.speed(wait: true), l = MacNet.addresses()
            return MacResult((MacNet.online ? "Connected" : "Not connected") + (l.isEmpty ? "." : ": " + l.map { "\($0.name) \($0.address)" }.joined(separator: ", ") + ".") + (MacNet.router.map { " Router \($0)." } ?? "")
                             + (s.map { " Now \(MacNet.rate($0.down)) in, \(MacNet.rate($0.up)) out." } ?? ""))
        },

        act("The Mac", "battery", also: ["power", "charge", "battery level"], [], "battery. Charge, time left, health, and connected keyboards and mice.", does: { _ in .none }) { _, _ in
            var s: [String] = []
            if let b = MacPower.battery() {
                s.append("\(b.percent)%, " + (b.charging ? "charging" + (b.minutesToFull.map { ", full in \(MacTime.span(Double($0) * 60))" } ?? "") : b.plugged ? "plugged in, not charging" : "on battery" + (b.minutesLeft.map { ", \(MacTime.span(Double($0) * 60)) left" } ?? "")) + ".")
                if let h = GMacWear.look() { s.append("\(h.cycles) charge cycles" + (h.percent.map { ", holds \($0)% of what it did when new" } ?? "") + ".") }
            } else { s.append("This Mac has no battery.") }
            s += MacPower.accessories().map { "\($0.name): \($0.percent)%." }
            return MacResult(s.joined(separator: " "))
        },
        act("The Mac", "storage", also: ["disk", "disk space", "free space"], [], "storage. Free space on the Mac and on connected disks.", does: { _ in .none }) { _, k in
            let l = try k.work(5, "A disk") { _ in [MacLoad.storage()].compactMap { $0 } + MacLoad.otherDisks() }
            return MacResult(l.map { "\($0.name): \(MacLoad.size($0.free)) free of \(MacLoad.size($0.total)) (\($0.percentUsed)% full)" }.joined(separator: "\n"))
        },
        act("The Mac", "memory", also: ["ram"], [], "memory. How much is in use, and whether it is getting tight.", does: { _ in .none }) { _, _ in
            guard let m = MacLoad.memory() else { throw C9Error("macOS did not say.") }
            return MacResult("\(MacLoad.ram(m.used)) of \(MacLoad.ram(m.total)) in use (\(m.percent)%), pressure \(m.pressure)" + (m.swap > 0 ? ", \(MacLoad.ram(m.swap)) moved to disk." : "."))
        },
        act("The Mac", "processor", also: ["cpu", "load", "cpu load"], [], "processor. How busy it is right now.", does: { _ in .none }) { _, _ in
            MacResult("The processor is \(percent(MacLoad.processor(wait: true))) busy." + (MacLoad.about().warm ? " The Mac is hot and slows itself down." : ""))
        },
        act("The Mac", "busiest apps", also: ["busiest", "top", "top apps", "processes", "why is my mac slow"], [n("count", 1...20)], "busiest apps count:1-20. By processor and memory.", does: { _ in .none }) { a, _ in
            MacResult(MacLoad.busiest(Int(a.num("count") ?? 6), wait: true).map { "\($0.app): \(String(format: "%.1f", $0.processor))% of the processor, \(MacLoad.ram($0.memory))" }.joined(separator: "\n"))
        },
        act("The Mac", "about", also: ["about this mac", "system", "mac", "system info", "uptime", "macos version", "version"], [], "about. Model, chip, memory, macOS version and how long it has been on.", does: { _ in .none }) { _, _ in
            let i = MacLoad.about()
            return MacResult("\(i.name): \(i.chip), \(i.cores) cores, \(MacLoad.ram(i.memory)), \(i.model), \(i.system). On for \(MacTime.span(MacLoad.uptime())).")
        },
        act("The Mac", "power control", also: ["lock", "lock screen", "sleep", "screensaver", "restart", "reboot", "shut down", "log out", "power off"],
            [c("do", ["lock/lock screen", "sleep", "screensaver/screen saver", "restart/reboot", "shut down/shutdown/power off/turn off", "log out/logout/sign out"], must: true, also: ["action", "to"])],
            "power control do:lock|sleep|screensaver|restart|shut down|log out.",
            does: { a in .power(["lock": "lock the screen", "sleep": "put the Mac to sleep", "screensaver": "start the screen saver", "restart": "restart the Mac", "shut down": "shut down the Mac", "log out": "log you out of the Mac"][a.text("do") ?? ""] ?? "change the power state") }) { a, k in
            try MacPower.power(a.text("do") ?? "", k)
        },
    ]

    private static let apps: [MacAction] = [
        act("Apps and windows", "apps", also: ["running apps", "open apps", "list apps", "installed apps"], [f("installed", also: ["all"]), t("name", 60, also: ["find"])],
            "apps installed:true, name:words. Open apps, or all that are installed.", does: { _ in .none }) { a, _ in
            if a.flag("installed") == true || a.has("name") {
                let l = MacApps.installed().map(\.name).filter { n in a.text("name").map { n.localizedCaseInsensitiveContains($0) } ?? true }
                return MacResult(l.isEmpty ? "No such app is installed." : "\(l.count) installed: " + l.joined(separator: ", "))
            }
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            return MacResult("Open: " + MacApps.running().map { ($0.localizedName ?? "?") + ($0.processIdentifier == front ? " (in front)" : $0.isHidden ? " (hidden)" : "") }.joined(separator: ", "))
        },
        act("Apps and windows", "open", also: ["launch", "start", "open app", "open file", "open url", "go to", "search", "web search", "google"], [t("what", 2000, must: true, also: ["path", "url", "app", "name", "file", "address", "query"]), t("in", 80, also: ["with"]), f("background")],
            "open what:app, file, folder, web address or “search: words”, in:app, background:true.") { a, k in try MacOpen.open(a, k) },
        act("Apps and windows", "show", also: ["activate", "bring to front", "focus", "switch to", "show app"], [t("app", 80, must: true, also: ["name"])], "show app:name. Brings it to the front.") { a, k in try MacApps.show(a.text("app") ?? "", k) },
        act("Apps and windows", "hide", also: ["hide app", "hide others"], [l("app", 20, also: ["apps", "name"]), f("others")], "hide app:name | others:true (all but the front app, or but app).") { a, k in
            guard a.has("app") || a.flag("others") == true else { throw C9Error("hide needs app, or others:true.") }
            return try MacApps.hide(a.list("app"), others: a.flag("others") ?? false, k)
        },
        act("Apps and windows", "quit", also: ["close app", "quit app", "exit", "force quit", "kill"], [l("app", 20, must: true, also: ["apps", "name"]), f("force")],
            "quit app:name or list, force:true (loses unsaved work).",
            does: { a in a.flag("force") == true ? .delete("force \(names(a.list("app"))) to quit; what is not saved there is lost") : .change }) { a, k in try MacApps.quit(a.list("app"), force: a.flag("force") ?? false, k) },
        act("Apps and windows", "windows", also: ["list windows", "window list"], [t("app", 80, also: ["name"])], "windows app:name. Every open window with its title and place.", does: { _ in .none }) { a, k in
            let apps = try a.text("app").map { [try MacApps.operable($0)] } ?? MacApps.running()
            if let x = apps.first(where: { KeptOut.has($0.bundleIdentifier ?? "") }) { throw C9Error("Not done: \(KeptOut.why(x.localizedName ?? "")).") }
            let l = try MacWindows.list(apps, k), all = Caller.now.program.map(Strangers.welcomed) ?? true
            return MacResult(l.isEmpty ? "No windows." : l.map { "\($0.app.localizedName ?? "?"): \(all || !TheirOwn.has($0.app.bundleIdentifier ?? "") ? "“\(clean($0.title, 70))”" : "(title not shown)") \(frameText($0.frame))" + ($0.minimised ? " minimised" : $0.full ? " full screen" : $0.app.isHidden ? " hidden" : "") }.joined(separator: "\n"))
        },
        act("Apps and windows", "place", also: ["place window", "move window", "arrange", "snap", "resize window", "maximize", "minimize", "window"], [c("to", MacWindows.spots, must: true, also: ["at", "where", "position"]), t("app", 80, also: ["name"]), t("window", 120, also: ["title"])],
            "place to:left|right|top left|left third|full|centre|minimise|full screen|next display, app:, window:title.") { a, k in
            try MacWindows.place(a.text("app"), title: a.text("window"), a.text("to") ?? "", k)
        },
        act("Apps and windows", "side by side", also: ["split screen", "split", "tile", "tile windows"], [l("apps", 4, must: true, also: ["app", "names"])], "side by side apps:[two to four names], from left to right.") { a, k in
            let l = a.list("apps")
            return try MacWindows.side(l.count == 1 ? l[0].components(separatedBy: CharacterSet(charactersIn: ",&+")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } : l, k)
        },
        act("Apps and windows", "tabs", also: ["browser tabs", "tab", "browser", "list tabs", "current page"], [t("switch", 200, also: ["to", "show"]), t("close", 200), f("front", also: ["current", "active"]), c("in", ["Chrome/Google Chrome", "Safari"], also: ["browser", "app"])],
            "tabs in:Chrome|Safari, front:true | switch:number or words | close:number or words.", does: { $0.has("switch") || $0.has("close") ? .change : .none }) { a, k in try MacBrowser.tabs(a, k) },
        act("Apps and windows", "shortcuts", also: ["shortcut", "list shortcuts", "run shortcut", "automation"], [t("run", 200, also: ["name"])], "shortcuts run:exact name. Without arguments: lists the person's own shortcuts.",
            does: { a in a.text("run").map { .send("run your shortcut “\(clean($0, 60))”, which does whatever it was made to do") } ?? .none }) { a, k in
            if let q = a.text("run") { return try MacShortcuts.run(q, k) }
            let n = try MacShortcuts.names(k)
            return MacResult(n.isEmpty ? "There are no shortcuts." : n.prefix(200).joined(separator: "\n"))
        },
        act("Apps and windows", "timer", also: ["set timer", "countdown", "alarm", "set a timer"], [n("minutes", 0...10_080, also: ["for"]), n("seconds", 0...604_800), n("hours", 0...168), d("until", also: ["at"]), t("title", 60, also: ["name", "label"])],
            "timer minutes:, seconds:, hours: | until:time, title:words.") { a, _ in
            let w = try MacTimer.widget(title: a.text("title"), seconds: a.num("seconds"), minutes: a.num("minutes"), hours: a.num("hours"), until: a.date("until"))
            return MacResult("The timer runs until \(MacTime.clock(w.until)).", widget: w.widget)
        },
    ]

    private static let files: [MacAction] = [
        act("Files", "find", also: ["find file", "find files", "search files", "spotlight"], [t("name", 200), c("kind", MacFiles.kinds, also: ["type"]), t("words", 200, also: ["containing", "text", "content"]), d("since", also: ["from", "after"]), d("until", also: ["to", "before"]), t("in", 1024, also: ["folder", "path"]), n("count", 1...30)],
            "find name:, kind:pdf|image|document|folder.., words:inside, since:, until:, in:folder, count:. Newest first.", does: { _ in .none }) { a, k in try MacFiles.find(a, recent: false, k) },
        act("Files", "recent", also: ["recent files", "latest files", "last files"], [c("kind", MacFiles.kinds, also: ["type"]), d("since", also: ["from"]), t("in", 1024, also: ["folder", "path"]), n("count", 1...30)],
            "recent kind:, since:, in:folder, count:. Files the person opened last.", does: { _ in .none }) { a, k in try MacFiles.find(a, recent: true, k) },
        act("Files", "list folder", also: ["list", "ls", "folder", "dir", "folder contents"], [t("path", 1024, must: true, also: ["folder", "in"])], "list folder path:folder.", does: { _ in .none }) { a, k in
            try MacFiles.list(try MacFiles.place(a.text("path") ?? "", .read), k)
        },
        act("Files", "read", also: ["read file", "cat", "file contents"], [t("path", 1024, must: true, also: ["file"]), n("from", 0...1e9, also: ["start", "offset"]), n("count", 1...20_000, also: ["length", "limit"])],
            "read path:file, from:character, count:≤20000. Text, code, PDF, Word, RTF.", does: { _ in .none }) { a, k in
            try MacFiles.read(try MacFiles.place(a.text("path") ?? "", .read), from: Int(a.num("from") ?? 0), count: Int(a.num("count") ?? 20_000), k)
        },
        act("Files", "show in finder", also: ["reveal", "reveal in finder", "show file"], [l("path", 50, must: true, also: ["paths", "file"])], "show in finder path:file.") { a, _ in
            let u = try a.list("path").map { try MacFiles.place($0, .item) }
            NSWorkspace.shared.activateFileViewerSelecting(u)
            return MacResult("The Finder shows \(names(u.map(\.path))).")
        },
        act("Files", "new folder", also: ["make folder", "create folder", "mkdir"], [t("path", 1024, must: true, also: ["name", "folder"])], "new folder path:folder.") { a, _ in try MacFiles.newFolder(try MacFiles.place(a.text("path") ?? "", .new)) },
        act("Files", "write", also: ["write file", "save file", "create file", "save text", "new file"], [t("path", 1024, must: true, also: ["file", "to"]), t("text", 2_000_000, must: true, also: ["content", "contents"]), f("append", also: ["add"]), f("replace", also: ["overwrite"])],
            "write path:file, text:, append:true | replace:true. A plain text file.",
            does: { a in MacFiles.replaces(a).flatMap { Permit.shared.undoable ? nil : .delete("replace \(MacFiles.short($0)) (the old one goes to the Trash)") } ?? .change }) { a, _ in
            if a.flag("append") == true && a.flag("replace") == true { throw C9Error("write takes either append or replace.") }
            return try MacFiles.write(try MacFiles.place(a.text("path") ?? "", .new), a.text("text") ?? "", replace: a.flag("replace") ?? false, append: a.flag("append") ?? false)
        },
        act("Files", "copy", also: ["copy file", "duplicate", "copy files"], [l("path", 200, must: true, also: ["paths", "file", "from"]), t("to", 1024, must: true)], "copy path:file or list, to:folder or new name.") { a, k in
            try MacFiles.copy(try a.list("path").map { try MacFiles.place($0, .read) }, try MacFiles.place(a.text("to") ?? "", .new), k)
        },
        act("Files", "move", also: ["move file", "move files", "mv"], [l("path", 200, must: true, also: ["paths", "file", "from"]), t("to", 1024, must: true)], "move path:file or list, to:folder.") { a, k in
            try MacFiles.move(try a.list("path").map { try MacFiles.place($0, .item) }, try MacFiles.place(a.text("to") ?? "", .new), k)
        },
        act("Files", "rename", also: ["rename file"], [t("path", 1024, must: true, also: ["file", "from"]), t("to", 255, must: true, also: ["name"])], "rename path:file, to:new name.") { a, k in
            try MacFiles.rename(try MacFiles.place(a.text("path") ?? "", .item), a.text("to") ?? "", k)
        },
        act("Files", "trash", also: ["delete", "delete file", "remove", "move to trash", "bin"], [l("path", 200, must: true, also: ["paths", "file"])], "trash path:file or list. To the Trash; it can be undone.",
            does: { .delete("move \(names($0.list("path"))) to the Trash") }) { a, k in try MacFiles.trash(try a.list("path").map { try MacFiles.place($0, .item) }, k) },
        act("Files", "zip", also: ["compress", "archive"], [l("path", 200, must: true, also: ["paths", "file"]), t("to", 1024)], "zip path:file or list, to:zip file.") { a, k in
            try MacFiles.zip(try a.list("path").map { try MacFiles.place($0, .read) }, try a.text("to").map { try MacFiles.place($0, .new) }, k)
        },
        act("Files", "unzip", also: ["extract", "unpack", "decompress"], [t("path", 1024, must: true, also: ["file"]), t("to", 1024, also: ["in"])], "unzip path:zip file, to:folder.") { a, k in
            try MacFiles.unzip(try MacFiles.place(a.text("path") ?? "", .read), try a.text("to").map { try MacFiles.place($0, .read) }, k)
        },
        act("Files", "clipboard", also: ["pasteboard", "copy text", "set clipboard", "read clipboard"], [t("set", 1_000_000, also: ["text", "to", "write"])], "clipboard set:text. Without arguments: reads it.", does: { $0.isEmpty ? .none : .change }) { a, k in
            if let s = a.text("set") { return try MacClipboard.set(s) }
            return try MacClipboard.read(k)
        },
        act("Files", "view", also: ["view file", "look at file", "show picture", "view picture", "view video", "view pdf", "watch", "watch video"],
            [t("path", 1024, must: true, also: ["file", "image", "video"]), n("page", 1...100_000), n("at", 0...1e6, also: ["second", "seconds", "time"])],
            "view path:file, page:, at:second. A picture of it for your eyes: photos, PDF pages, documents, videos (without at: twelve moments from all of it).", does: { _ in .none }) { a, k in
            try MacMedia.view(try MacFiles.place(a.text("path") ?? "", .read), page: a.num("page").map { Int($0) }, at: a.num("at"), k)
        },
        act("Files", "transcribe", also: ["transcript", "write down", "words in recording", "words in video", "speech to text", "subtitles", "listen to file"],
            [t("path", 1024, must: true, also: ["file", "audio", "video"]), t("language", 40, also: ["lang"])],
            "transcribe path:recording or video, language:. What is said in it, with times; much faster than playing it.", does: { _ in .none }) { a, k in
            try MacMedia.transcribe(try MacFiles.place(a.text("path") ?? "", .read), language: a.text("language"), k)
        },
        act("Files", "words in picture", also: ["words", "ocr", "text in picture", "read picture", "text in image"], [t("path", 1024, must: true, also: ["file", "image"])], "words in picture path:image file.", does: { _ in .none }) { a, k in
            let u = try MacFiles.place(a.text("path") ?? "", .read)
            return try k.work(20, "Reading the picture") { _ in
                guard let i = MacPicture.load(u, longest: 4000) else { throw C9Error("“\(u.lastPathComponent)” is not a picture.") }
                let s = try MacPicture.words(i)
                return MacResult(s.isEmpty ? "There are no words in it." : String(s.prefix(MacFiles.readLimit)), file: u)
            }
        },
    ]

    private static let people: [MacAction] = [
        act("Calendar and people", "events", also: ["calendar", "agenda", "schedule", "list events", "my day"], [d("from", also: ["start", "since", "on", "day"]), d("to", also: ["end", "until"]), t("calendar", 80), t("words", 100, also: ["find", "search", "name"])],
            "events from:date, to:date, calendar:, words:. Default: the next 7 days.", does: { _ in .none }) { a, k in try MacCalendar.list(a, k) },
        act("Calendar and people", "event add", also: ["calendar add", "add event", "new event", "create event", "schedule event", "add to calendar"],
            [t("title", 300, must: true, also: ["name", "summary"]), d("start", must: true, also: ["when", "from", "date"]), d("end", also: ["to", "until"]), n("minutes", 1...20_160, also: ["duration"]), f("all day", also: ["whole day"]), t("place", 300, also: ["location", "where"]), t("notes", 5000), t("calendar", 80), n("remind", 0...40_320, also: ["alert"])],
            "event add title:, start:, end: | minutes:, all day:true, place:, notes:, calendar:, remind:minutes before.") { a, k in try MacCalendar.add(a, k) },
        act("Calendar and people", "event change", also: ["change event", "move event", "edit event", "calendar change", "reschedule", "update event"],
            [t("event", 300, must: true, also: ["id", "which"]), t("title", 300), d("start", also: ["when", "from"]), d("end", also: ["to"]), n("minutes", 1...20_160, also: ["duration"]), t("place", 300, also: ["location"]), t("notes", 5000)],
            "event change event:e3 or its title, then what is new: title:, start:, end:, minutes:, place:, notes:.", does: { MacCalendar.judge($0.text("event"), delete: false) }) { a, k in try MacCalendar.change(a, k) },
        act("Calendar and people", "event delete", also: ["delete event", "remove event", "cancel event", "calendar delete"], [t("event", 300, must: true, also: ["id", "which", "title"])], "event delete event:e3 or its title.",
            does: { MacCalendar.judge($0.text("event"), delete: true) }) { a, k in try MacCalendar.remove(a.text("event") ?? "", k) },
        act("Calendar and people", "reminders", also: ["list reminders", "to do", "todos", "todo list", "tasks"], [t("list", 80), d("until", also: ["to", "due"]), t("words", 100, also: ["find"])], "reminders list:, until:date, words:. The open ones.", does: { _ in .none }) { a, k in try MacCalendar.openReminders(a, k) },
        act("Calendar and people", "reminder add", also: ["add reminder", "remind me", "new reminder", "add task", "add todo"], [t("title", 300, must: true, also: ["text", "name", "what"]), d("due", also: ["when", "at", "date"]), t("list", 80), t("notes", 5000)], "reminder add title:, due:moment, list:, notes:.") { a, k in try MacCalendar.addReminder(a, k) },
        act("Calendar and people", "reminder done", also: ["complete reminder", "tick off", "finish reminder", "task done"], [t("reminder", 300, must: true, also: ["id", "title", "which"])], "reminder done reminder:r5 or its title.") { a, k in try MacCalendar.tick(a.text("reminder") ?? "", k) },
        act("Calendar and people", "contacts", also: ["contact", "find contact", "address book", "phone number"], [t("find", 100, must: true, also: ["name", "who", "query"])], "contacts find:name, number or e-mail address.", does: { _ in .none }) { a, k in
            try MacContacts.access(k)
            let l = MacContacts.find(a.text("find") ?? "")
            return MacResult(l.isEmpty ? "No contact fits." : l.map { ([$0.name] + $0.phones + $0.emails).joined(separator: " | ") }.joined(separator: "\n"))
        },
        act("Calendar and people", "messages read", also: ["messages", "read messages", "texts", "imessages", "unread messages"], [t("with", 100, also: ["from", "who", "person", "chat"]), f("unread"), t("words", 100, also: ["find", "search"]), n("count", 1...100)],
            "messages read with:person, unread:true, words:, count:1-100. One-time codes are left out.", does: { _ in .none }) { a, k in try MacMessages.read(a, k) },
        act("Calendar and people", "message send", also: ["send message", "text", "imessage", "send text", "sms"], [t("to", 100, must: true, also: ["who", "person", "recipient"]), t("text", 5000, must: true, also: ["message", "body"]), f("sms")],
            "message send to:one person, text:, sms:true. Through Messages.",
            does: { .send("send this message to \(MacContacts.shown($0.text("to") ?? ""))") }) { a, k in try MacMessages.send(a.text("to") ?? "", a.text("text") ?? "", sms: a.flag("sms") ?? false, k) },
        act("Calendar and people", "mail draft", also: ["draft", "email", "mail", "new email", "compose", "draft email", "write email"], [l("to", 50, also: ["who"]), l("cc", 50), l("bcc", 50), t("subject", 500), t("text", 40_000, also: ["body", "message"]), t("in", 80, also: ["app", "with"])],
            "mail draft to:, cc:, bcc:, subject:, text:, in:Outlook. Opens the draft; the person sends it.") { a, k in try MacMail.draft(a, k) },
        act("Calendar and people", "call", also: ["phone", "facetime", "ring", "phone call"], [t("to", 100, must: true, also: ["who", "person", "number"]), c("how", ["audio/facetime audio", "video/facetime", "phone/tel/mobile"], also: ["with"])], "call to:person or number, how:audio|video|phone.",
            does: { .send("call \(MacContacts.shown($0.text("to") ?? ""))") }) { a, k in try MacMail.ring(a.text("to") ?? "", a.text("how") ?? "audio", k) },
        act("Calendar and people", "note add", also: ["add note", "new note", "create note", "make a note"], [t("title", 300), t("text", 100_000, also: ["body", "content"]), t("folder", 100)], "note add title:, text:, folder:. In Notes.") { a, k in try MacNotes.add(a.text("title"), a.text("text"), folder: a.text("folder"), k) },
        act("Calendar and people", "notes find", also: ["find note", "notes", "search notes", "find notes", "read note"], [t("words", 200, must: true, also: ["find", "query", "title", "name"]), n("count", 1...10)], "notes find words:, count:1-10.", does: { _ in .none }) { a, k in try MacNotes.find(a.text("words") ?? "", Int(a.num("count") ?? 5), k) },
    ]

    private static let screen: [MacAction] = [
        act("Screen", "save picture", also: ["screenshot", "save screenshot", "capture screen", "screen picture"], [t("app", 80, also: ["window"]), t("area", 60, also: ["region"]), n("wait", 0...10, also: ["delay"]), f("clipboard")],
            "save picture app:name | area:x,y,w,h, wait:seconds. The screen as PNG on Desktop and clipboard.") { a, k in try MacScreen.picture(a, k) },
        act("Screen", "record", also: ["record screen", "screen recording", "stop recording"], [n("seconds", 1...600, also: ["duration", "length"]), t("app", 80, also: ["window"]), t("area", 60, also: ["region"]), f("sound", also: ["audio"]), f("stop")],
            "record seconds:1-600, app: | area:x,y,w,h, sound:true | stop:true. Films the screen.") { a, k in try MacScreen.record(a, k) },
    ]

    private static let index: (same: [String: Int], words: [String: Int]) = {
        var same: [String: Int] = [:], words: [String: Int] = [:]
        for (i, a) in actions.enumerated() { same[MacArgs.key(a.name)] = i; words[sorted(a.name)] = i }
        for (i, a) in actions.enumerated() { for n in a.also { if same[MacArgs.key(n)] == nil { same[MacArgs.key(n)] = i }; if words[sorted(n)] == nil { words[sorted(n)] = i } } }
        return (same, words)
    }()
    /// "Add an event" and "event_add": the same words, whatever their order.
    private static func sorted(_ s: String) -> String {
        s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !["a", "an", "the", "my", "mac"].contains($0) }.sorted().joined(separator: " ")
    }
    static func action(_ name: String) -> MacAction? {
        let k = MacArgs.key(name)
        if k.isEmpty { return nil }
        return (index.same[k] ?? index.words[sorted(name)]).map { actions[$0] }
    }

    /// Some names say already what is wanted: "lock" is power control with do:lock. The app's `does` must see the same
    /// arguments as `run`, so ask both through here.
    static func filled(_ name: String, _ args: [String: Any]) -> [String: Any] {
        guard let a = action(name) else { return args }
        var out = args
        func add(_ k: String, _ v: Any) { if !a.takes.contains(where: { t in t.name == k && args.keys.contains { MacArgs.key($0) == MacArgs.key(k) || t.also.map(MacArgs.key).contains(MacArgs.key($0)) } }) { out[k] = v } }
        // As this action's list has it: "restart the Mac" says no more and no less than "restart".
        let said = ([a.name] + a.also).first { MacArgs.key($0) == MacArgs.key(name) } ?? a.also.first { sorted($0) == sorted(name) } ?? name, n = MacArgs.key(said)
        switch a.name {
        case "power control": if n != "powercontrol" { add("do", said) }
        case "volume": if n == "mute" { add("mute", true) } else if n == "unmute" { add("mute", false) }
        case "quit": if n == "forcequit" || n == "kill" { add("force", true) }
        case "hide": if n == "hideothers" { add("others", true) }
        case "place": if n == "maximize" { add("to", "full") } else if n == "minimize" { add("to", "minimise") }
        case "apps": if n == "installedapps" { add("installed", true) }
        case "record": if n == "stoprecording" { add("stop", true) }
        case "messages read": if n == "unreadmessages" { add("unread", true) }
        case "message send": if n == "sms" { add("sms", true) }
        case "call": if n == "phone" || n == "phonecall" { add("how", "phone") }
        case "music": if n == "spotify" { add("app", "Spotify") } else if n == "applemusic" { add("app", "Music") }
        case "tabs": if n == "currentpage" { add("front", true) }
        case "open":
            if ["search", "websearch", "google"].contains(n), let k = args.keys.first(where: { ["what", "query", "name"].contains(MacArgs.key($0)) }), let q = args[k] as? String, !q.lowercased().hasPrefix("search:") { out[k] = "search: " + q }
        default: break
        }
        return out
    }
    /// What the action would do with these arguments. .none as well when run would refuse them. (Nobody is looked up for a
    /// question about something that is not done anyway.)
    static func effect(_ name: String, _ args: [String: Any]) -> Effect {
        guard let a = action(name), (try? KeptOut.check(a.name)) != nil else { return .none }
        return a.does(filled(name, args))
    }

    static func run(_ name: String, _ args: [String: Any], cancelled: () -> Bool) throws -> MacResult {
        guard let a = action(name) else {
            let words = Set(sorted(name).split(separator: " ").map(String.init))
            let near = actions.filter { x in ([x.name] + x.also).contains { !words.isDisjoint(with: sorted($0).split(separator: " ").map(String.init)) } }.map(\.name)
            throw C9Error("There is no action “\(clean(name, 40))”. " + (near.isEmpty ? "There are: " + actions.map(\.name).joined(separator: ", ") : "Did you mean: " + near.joined(separator: ", ")) + ".")
        }
        try KeptOut.check(a.name)
        return try a.run(filled(name, args), cancelled)
    }

    /// Once at the start: does the few things whose first time takes 10 to 50 ms, in the background. Asks for nothing.
    static func warm() {
        DispatchQueue.global(qos: .utility).async {
            guard (try? MacCall.allowed()) != nil else { return }
            _ = guide; _ = MacApps.installed(); _ = MacSound.volume(); _ = MacLoad.storage(); _ = MacDisplay.brightness(); _ = MacNet.wifi()
            _ = MacLoad.processor(); _ = MacNet.speed(); _ = MacLoad.busiest(1); _ = GMacWear.look()
            MacMusic.follow()                   // so that it knows the song that began before anybody asked
        }
    }

    /// For Claude's instructions.
    static let guide: String = {
        var out = "Things the Mac does directly, in milliseconds. Prefer them to clicking. Moments: “2026-12-24 15:00”, “tomorrow 9:30”, “friday”, “in 2 hours”. Paths may start with ~.\n", last = ""
        for a in actions {
            if a.group != last { out += "\n\(a.group)\n"; last = a.group }
            out += a.use + "\n"
        }
        return out
    }()
}
