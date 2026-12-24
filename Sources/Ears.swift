import AppKit
import AVFoundation
import CoreAudio
import ScreenCaptureKit
import Speech

/// Hearing. Turns what the person says (the microphone, only while they switched it on) and what the Mac plays
/// into words, on this Mac. Audio is never written to disk or sent anywhere: it lives in memory for less than a
/// second on its way to the recogniser. Of what the Mac played, the words of the last two minutes are kept, in memory.
/// Of the person's own voice only a few numbers are kept, in memory too: they tell it apart from other people's.
///
/// One serial queue (`Ears.q`) does all the work. The public functions may be called from any thread, and every
/// callback comes on the main thread. After stop() was called on the main thread, nothing more of that source arrives.
final class Ears {
    static let shared = Ears()
    enum Source { case microphone, mac }
    enum State: Equatable { case off, starting, listening, failed(String) }

    // Set these on the main thread, before the first start().
    var onState: ((Source) -> Void)?
    var onWords: ((_ s: Source, _ text: String, _ final: Bool) -> Void)?
    var onPause: ((_ s: Source, _ sentence: String) -> Void)?
    var onLevel: ((Float) -> Void)?
    /// The microphone. The words so far, and whose voice it is: 0 the person's … 1 surely another (nil: theirs is not known yet).
    var onLive: ((_ text: String, _ other: Double?) -> Void)?
    /// Somebody has stopped speaking for a moment: what was said, one part for each voice in it.
    var onParts: (([Talk.Part]) -> Void)?
    /// Somebody begins to speak, or stops.
    var onVoice: ((Bool) -> Void)?

    /// Seconds of quiet after which words are handed over. For the microphone that is only a breath: whether the person has
    /// finished is not decided here (see Talk).
    static func pause(_ s: Source) -> Double { s == .microphone ? 0.5 : 0.8 }

    static let q = DispatchQueue(label: "claude9.ears", qos: .userInteractive)
    /// Nothing may be heard now.
    static var blocked: Bool { Safety.shared.stopped || ScreenLock.hushed }
    /// Test runs only: stands in for the microphone and the Mac's sound.
    var testFeed: ((Source) -> EarFeed)?

    private let lock = NSLock()                      // guards the block below
    private var states: [Source: State] = [:]
    private var turn: [Source: Int] = [:]            // counts starts and stops: what an older turn still sends is dropped
    private var wanted: [Source: String] = [:]       // the language asked for last
    private var words: [String] = []
    private var said: [(at: Date, text: String)] = []
    private var saying = ""                          // the Mac's sentence that is not finished yet

    private final class Live {
        let turn: Int, line: EarLine
        var feed: EarFeed?, feedNo = 0
        var tries = 0, lastAudio = nowNs(), feedSince = nowNs(), running = false
        init(turn: Int, line: EarLine) { self.turn = turn; self.line = line }
    }
    private var live: [Source: Live] = [:]           // Ears.q
    private var ticker: DispatchSourceTimer?         // Ears.q
    private var asleep = false                       // Ears.q

    // The person's voice, in numbers. Ears.q.
    private var person = VoiceMemory(), loudness: [Double] = []     // how it sounds, and how loud it usually is
    private var prints: [Int: VoicePrint] = [:], mark = 0           // the last voices heard, until it is known whose they were
    private var device: String?

    private init() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { [weak self] _ in
            Ears.q.async { self?.sleep(true) }
        }
        nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { [weak self] _ in
            // The sound system needs a moment after waking.
            Ears.q.asyncAfter(deadline: .now() + 1) { self?.sleep(false) }
        }
    }

    func state(_ s: Source) -> State { lock.lock(); defer { lock.unlock() }; return states[s] ?? .off }

    // MARK: on and off

    /// Switches a source on. For the microphone this is the one place where macOS may ask the person for permission.
    /// Called again while the source is on, it only takes the new words (or starts over for another language).
    func start(_ s: Source, language: Locale? = nil, expect: [String] = []) {
        let lang = language ?? Ears.usualLanguage
        // Switching the Mac's sound on without words leaves those of the microphone alone.
        if s == .microphone || !expect.isEmpty { self.expect(expect) }
        lock.lock()
        let now = states[s] ?? .off
        if now == .starting || now == .listening, wanted[s] == lang.identifier { lock.unlock(); return }
        let t = (turn[s] ?? 0) + 1
        turn[s] = t; wanted[s] = lang.identifier
        lock.unlock()
        set(s, .starting, t)
        Ears.q.async { self.begin(s, t, lang) }
    }

    func stop(_ s: Source) {
        lock.lock()
        let t = (turn[s] ?? 0) + 1
        turn[s] = t
        let was = states[s] ?? .off
        states[s] = .off
        lock.unlock()
        Ears.q.async { self.end(s, t) }
        guard was != .off else { return }
        audit(s == .microphone ? "microphone off" : "stopped listening to the Mac's sound")
        DispatchQueue.main.async { if s == .microphone { self.onLevel?(0) }; self.onState?(s) }
        if s == .mac { Ears.q.asyncAfter(deadline: .now() + 121) { self.forgetOld() } }
    }

    /// This voice was surely the person's. `anew`: although it did not sound like it, so what is known of it is wrong.
    func learn(_ mark: Int, anew: Bool) {
        Ears.q.async {
            guard let p = self.prints[mark] else { return }
            if anew { self.person = VoiceMemory(); self.loudness = [] }
            self.person.learn(p)
            self.loudness.append(p.loud)
            if self.loudness.count > 15 { self.loudness.removeFirst() }
        }
    }
    /// Ears.q. Whose voice this is, and by how many decibels it is quieter than the person's usually.
    private func whose(_ p: VoicePrint?, keep: Bool) -> (other: Double?, far: Double, mark: Int) {
        guard let p else { return (loudness.isEmpty ? nil : 0.5, 0, 0) }
        let usual = loudness.sorted(), far = usual.isEmpty ? 0 : max(0, usual[usual.count / 2] - p.loud)
        guard keep else { return (person.other(p), far, 0) }
        mark += 1; prints[mark] = p; prints[mark - 8] = nil
        return (person.other(p), far, mark)
    }

    /// Words that are likely to be said now, such as app names and names on the screen. They replace the earlier ones.
    func expect(_ words: [String]) {
        var seen = Set<String>(), w: [String] = []
        for x in words {
            let t = x.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.count > 1, t.count <= 60, w.count < 100, seen.insert(t.lowercased()).inserted { w.append(t) }
        }
        lock.lock(); let same = Set(w) == Set(self.words); self.words = w; lock.unlock()
        if same { return }
        Ears.q.async { self.live.values.forEach { $0.line.expect(w) } }
    }

    /// The person is done speaking and says so (they let go of the keys): what was said so far is worked out now, without
    /// waiting for a pause. Its onPause comes first, then `done`; both on the main thread.
    func settle(_ s: Source, _ done: @escaping () -> Void) {
        Ears.q.async {
            guard let l = self.live[s] else { DispatchQueue.main.async(execute: done); return }
            l.line.settle { DispatchQueue.main.async(execute: done) }
        }
    }

    /// What the Mac said in the last `seconds` (120 at most), one sentence or so per line. Empty while Claude9 may not read.
    func heard(seconds: Double) -> String {
        if Ears.blocked { return "" }
        let from = Date().addingTimeInterval(-min(max(seconds, 0), 120))
        lock.lock(); defer { lock.unlock() }
        return (said.filter { $0.at >= from }.map(\.text) + (saying.isEmpty ? [] : [saying])).joined(separator: "\n")
    }

    private func forgetOld() {
        let from = Date().addingTimeInterval(-120)
        lock.lock(); said.removeAll { $0.at < from }; lock.unlock()
    }
    private func forgetAll() { lock.lock(); said = []; saying = ""; lock.unlock() }
    /// The person has shut an app, or lets it be heard again. What the Mac has said until now is forgotten, also the sentence that
    /// is only half understood, and nothing more is taken in until macOS records by the new rules. Any thread.
    func rulesChanged() {
        forgetAll()
        Ears.q.async { [self] in
            let l = live[.mac]
            l?.line.forget(); forgetAll()
            if let l { l.tries = 0; connect(.mac, l) }
        }
    }

    // MARK: on Ears.q

    private func current(_ s: Source, _ t: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return turn[s] == t }

    private func set(_ s: Source, _ st: State, _ t: Int) {
        lock.lock()
        guard turn[s] == t, states[s] != st else { lock.unlock(); return }
        states[s] = st
        lock.unlock()
        DispatchQueue.main.async { self.onState?(s) }
    }

    /// To the main thread, unless the source was switched off, or everything was stopped, in the meantime.
    private func tell(_ s: Source, _ t: Int, _ f: @escaping () -> Void) {
        DispatchQueue.main.async { if self.current(s, t), !Ears.blocked { f() } }
    }

    private func fail(_ s: Source, _ t: Int, _ why: String) {
        guard current(s, t) else { return }
        end(s, t)
        audit("hearing (\(s == .microphone ? "microphone" : "the Mac's sound")): \(clean(why, 200))")
        set(s, .failed(why), t)
        if s == .microphone { DispatchQueue.main.async { if self.current(s, t) { self.onLevel?(0) } } }
    }

    private func begin(_ s: Source, _ t: Int, _ lang: Locale) {
        guard current(s, t) else { return }
        end(s, t)
        if Safety.shared.stopped { return fail(s, t, "The emergency stop is on. Resume Claude9 first.") }
        if ScreenLock.hushed { return fail(s, t, "The screen is locked.") }
        lock.lock(); let w = words; lock.unlock()
        let line = EarLine(s, language: lang, expect: w, pause: Ears.pause(s))
        let l = Live(turn: t, line: line)
        line.onWords = { [weak self] text, final in
            guard let self else { return }
            if s == .mac { self.lock.lock(); self.saying = final ? "" : text; self.lock.unlock() }
            self.tell(s, t) { self.onWords?(s, text, final) }
        }
        if s == .microphone {
            line.whose = { [weak self] p, keep in self?.whose(p, keep: keep) ?? (nil, 0, 0) }
            line.onLive = { [weak self] text, other in self?.tell(s, t) { self?.onLive?(text, other) } }
            line.onParts = { [weak self] l in self?.tell(s, t) { self?.onParts?(l) } }
            line.onVoice = { [weak self] on in self?.tell(s, t) { self?.onVoice?(on) } }
        }
        line.onPause = { [weak self] text in
            guard let self else { return }
            if s == .mac { self.lock.lock(); self.said.append((Date(), text)); self.lock.unlock(); self.forgetOld() }
            self.tell(s, t) { self.onPause?(s, text) }
        }
        if s == .microphone { line.onLevel = { [weak self] v in self?.tell(s, t) { self?.onLevel?(v) } } }
        line.onReady = { [weak self, weak l] in if let l, l.running { self?.set(s, .listening, t) } }
        line.onTrouble = { [weak self] why in self?.fail(s, t, why) }
        live[s] = l
        line.open()
        connect(s, l)
        if ticker == nil {
            let k = DispatchSource.makeTimerSource(queue: Ears.q)
            k.schedule(deadline: .now() + 0.1, repeating: 0.1, leeway: .milliseconds(20))
            k.setEventHandler { [weak self] in self?.tick() }
            k.resume()
            ticker = k
        }
    }

    /// Ends what start number `t` or an earlier one began. A stop() can get here after a newer start() from another
    /// thread; that one goes on.
    private func end(_ s: Source, _ t: Int) {
        if s == .mac, Ears.blocked { forgetAll() }
        guard let l = live[s], l.turn <= t else { return }
        live[s] = nil
        if s == .microphone { prints = [:] }
        l.feedNo += 1
        l.feed?.stop()
        l.line.close()
        // An unfinished sentence of the Mac grows old like the finished ones.
        if s == .mac { lock.lock(); if !saying.isEmpty { said.append((Date(), saying)); saying = "" }; lock.unlock() }
        if live.isEmpty { ticker?.cancel(); ticker = nil }
    }

    /// Joins the microphone or the Mac's sound to the recogniser. Also used to join it again: the microphone was
    /// changed (AirPods put in or taken out), the Mac woke up, or macOS ended the recording.
    private func connect(_ s: Source, _ l: Live) {
        guard live[s] === l, !asleep else { return }
        l.feed?.stop()
        l.feedNo += 1
        let no = l.feedNo, t = l.turn
        let feed: EarFeed = (testMode ? testFeed?(s) : nil) ?? (s == .microphone ? MicFeed() : MacFeed())
        // The same voice sounds different through another microphone.
        if s == .microphone, !testMode, let d = MicFeed.device()?.uniqueID { if let was = device, was != d { person = VoiceMemory(); loudness = [] }; device = d }
        l.feed = feed
        l.feedSince = nowNs()
        l.running = false
        let began = { [weak self, weak l] in
            guard let self, let l, l.feedNo == no, !l.running else { return }
            l.running = true
            audit(s == .microphone ? "microphone on" : "listening to the Mac's sound")
            if l.line.ready { self.set(s, .listening, t) }
        }
        feed.start({ [weak l] sb in                     // on Ears.q
            guard let l, l.feedNo == no, !Ears.blocked else { return }
            l.lastAudio = nowNs()
            began()
            l.line.take(sb)
        }, { Ears.q.async(execute: began) }, { [weak self, weak l] why, again in
            Ears.q.async {
                guard let self, let l, l.feedNo == no else { return }
                if again { self.reconnect(s, l, why) } else { self.fail(s, t, why) }
            }
        })
    }

    private func reconnect(_ s: Source, _ l: Live, _ why: String) {
        l.feedNo += 1                                             // the old one has nothing more to say
        l.feed?.stop(); l.feed = nil
        if msSince(l.feedSince) > 15_000 { l.tries = 0 }          // it worked for a while: a new trouble, not the same one
        l.tries += 1
        if l.tries > 8 { return fail(s, l.turn, why) }
        let no = l.feedNo
        Ears.q.asyncAfter(deadline: .now() + (l.tries < 3 ? 0.3 : 2)) { if l.feedNo == no { self.connect(s, l) } }
    }

    private func sleep(_ on: Bool) {
        guard asleep != on else { return }
        asleep = on
        for (s, l) in live {
            if on { l.feedNo += 1; l.feed?.stop(); l.feed = nil } else { l.tries = 0; connect(s, l) }
        }
    }

    /// Ten times a second while something is on. The main app calls stop(), but this does not depend on it.
    private func tick() {
        if Ears.blocked {
            forgetAll()
            Array(live.keys).forEach { stop($0) }
            return
        }
        forgetOld()
        for (s, l) in live where !asleep {
            let quiet = msSince(l.lastAudio), tried = msSince(l.feedSince)
            // Sound that no longer arrives counts as quiet, so that a sentence begun before is still finished.
            if quiet > 300 { l.line.takeQuiet(0.1) }
            if l.feed == nil { continue }
            if s == .mac {
                // Its sound may well stop arriving, when nothing plays. But macOS's recording service hangs at times.
                if !l.running, tried > 10_000 { reconnect(s, l, "macOS does not hand over the Mac's sound.") }
            } else if quiet > 2500, tried > 5000 {
                // Either macOS's question is still open, or the microphone went silent without a word.
                if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined, testFeed == nil { l.feedSince = nowNs() } else {
                    reconnect(s, l, "The microphone gives no sound.")
                }
            }
        }
    }

    // MARK: languages and models

    /// The first language in System Settings.
    static var usualLanguage: Locale { Locale(identifier: Locale.preferredLanguages.first ?? Locale.current.identifier) }

    /// Whether Apple offers a model for this language. Also true when it is on this Mac already.
    static func canFetchModel(language: Locale) async -> Bool {
        guard #available(macOS 26, *) else { return false }
        if await DictationTranscriber.supportedLocale(equivalentTo: language) != nil { return true }
        return await SpeechTranscriber.supportedLocale(equivalentTo: language) != nil
    }

    /// Downloads macOS's speech model for a language. Never called by Claude9 itself: only when the person says so.
    static func fetchModel(language: Locale, progress: ((Double) -> Void)? = nil) async throws {
        guard #available(macOS 26, *) else { throw C9Error("Speech models can be added from macOS 26 on. Turn on Dictation for the language in System Settings › Keyboard instead.") }
        var mods: [any SpeechModule] = []
        if let l = await DictationTranscriber.supportedLocale(equivalentTo: language) { mods = [DictationTranscriber(locale: l, preset: .progressiveShortDictation)] }
        else if let l = await SpeechTranscriber.supportedLocale(equivalentTo: language) { mods = [SpeechTranscriber(locale: l, preset: .progressiveTranscription)] }
        guard !mods.isEmpty else { throw C9Error("macOS has no speech model for \(EarModel.name(language)).") }
        guard let req = try await AssetInventory.assetInstallationRequest(supporting: mods) else { return }      // already there
        let watch = progress.map { p in req.progress.observe(\.fractionCompleted) { v, _ in DispatchQueue.main.async { p(v.fractionCompleted) } } }
        defer { watch?.invalidate() }
        try await req.downloadAndInstall()
    }

    /// The same path fed from a file at the speed of speech, for tests. `at`: seconds from the start of the file until
    /// the result came out. `final` marks a whole utterance (after the pause), as onPause would give it.
    static func words(inFile url: URL, language: Locale) async throws -> [(text: String, final: Bool, at: Double)] {
        try await words(inFile: url, language: language, source: .microphone, expect: [], pause: 0.8)
    }

    static func words(inFile url: URL, language: Locale, source: Source, expect: [String], pause: Double) async throws -> [(text: String, final: Bool, at: Double)] {
        if blocked { throw C9Error("Claude9 may not listen now: the emergency stop is on or the screen is locked.") }
        let file = try AVAudioFile(forReading: url)
        guard file.length > 0, let all = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw C9Error("There is no sound in \(url.lastPathComponent).")
        }
        try file.read(into: all)
        let to16 = Resampler(EarLine.format)
        var samples = to16.floats(all)
        samples += [Float](repeating: 0, count: Int((pause + 1.2) * EarLine.rate))
        final class Out: @unchecked Sendable { var all: [(text: String, final: Bool, at: Double)] = []; var ready = false; var trouble: String? }
        let out = Out()
        let line = EarLine(source, language: language, expect: expect, pause: pause)
        defer { q.async { line.close() } }
        q.async {
            line.onReady = { out.ready = true }
            line.onTrouble = { out.trouble = $0 }
            line.open()
        }
        let t0 = nowNs()
        while true {
            let (ready, trouble) = q.sync { (out.ready, out.trouble) }
            if let trouble { throw C9Error(trouble) }
            if ready { break }
            if msSince(t0) > 10_000 { throw C9Error("The recogniser did not get ready within 10 s.") }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        let start = nowNs(), step = Int(EarLine.rate / 50)
        q.sync { line.onWords = { text, final in out.all.append((text, final, msSince(start) / 1000)) } }
        var i = 0
        while i < samples.count {
            let part = Array(samples[i ..< min(i + step, samples.count)])
            i += step
            let due = Double(min(i, samples.count)) / EarLine.rate * 1000 - msSince(start)
            if due > 0 { try await Task.sleep(nanoseconds: UInt64(due * 1_000_000)) }       // a sound is there once it was made
            if blocked { throw C9Error("Stopped.") }
            q.async { line.take(part) }
        }
        return q.sync { out.all }
    }
}

// MARK: - one line of hearing

/// A word, and when it was said, in seconds of the recogniser's sound.
struct EarWord { var text: String, from: Double, to: Double }
/// What a recogniser makes of a stretch of sound. The words with their times only come with the final one.
struct EarPiece { var from: Double, to: Double, text: String, final: Bool, words: [EarWord] = [] }

/// From sound to sentences, for one source: finds where someone speaks and where they stop, hands the sound to a
/// recogniser, and puts the pieces it gives back together. Everything here happens on Ears.q.
final class EarLine: @unchecked Sendable {
    static let rate = 16_000.0
    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
    private static let block = 400                    // samples looked at together: 25 ms

    var onWords: ((String, Bool) -> Void)?
    var onPause: ((String) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onReady: (() -> Void)?
    var onTrouble: ((String) -> Void)?
    // The microphone only (see Ears).
    var onLive: ((String, Double?) -> Void)?
    var onParts: (([Talk.Part]) -> Void)?
    var onVoice: ((Bool) -> Void)?
    var whose: ((VoicePrint?, Bool) -> (other: Double?, far: Double, mark: Int))?
    private(set) var ready = false
    /// For tests: which recogniser is at work, and how many were made.
    var label: String { rec?.label ?? "none" }
    private(set) var made = 0

    private let source: Ears.Source, language: Locale, pause: Double
    private var likely: [String]
    private var rec: EarRecogniser?
    private var models: [EarModel] = []               // the ones that can be used, best first
    private var recNo = 0, failures = 0, failedAt: UInt64 = 0
    private var closed = false
    private let to16 = Resampler(EarLine.format)

    private var rest: [Float] = []                    // less than one block
    private var before: [[Float]] = []                // the last moments, for when someone begins to speak or a new recogniser takes over
    private var now = 0.0                             // seconds of sound since the line was opened
    private var fed = 0.0                             // seconds given to this recogniser
    private var open_ = false                         // the recogniser gets the sound; closed while nothing is said
    private var lastLoud = -10.0, lastWord = -10.0
    private var top: Float = 0                        // the loudest moment since the last sentence
    private var lows: [Float] = [], low: Float = 1, lowBlocks = 0
    private var level: Float = 0, levelBlocks = 0, told: Float = -1

    private let ear: VoiceEar?                        // listens along for whose voice it is
    private var clock = 0.0                           // what the clock of this Mac said when `fed` was 0
    private var voiced = false                        // somebody is speaking just now
    private var soft: Float = 0, peak: Float = 0      // the loudness over a tenth of a second, and the most of it since the last cut
    private var near = -10.0, nearCut = -10.0         // when a voice as loud as that was last heard, and up to where it was cut

    private var pieces: [EarPiece] = []
    private var began = 0.0                           // when the first piece of this utterance came
    private var shown = ""
    private var done = -1.0                           // everything before this was handed over already
    private var cutting: Double?                      // the recogniser is asked for its last word up to here
    private var ends: [(at: Double, done: () -> Void)] = []      // who waits for everything up to there
    private var lasts: [(from: Double, done: () -> Void)] = []   // … and who still waits for the end of the last word
    private var stale = false, refreshed = -10.0      // the recogniser does not know the newest likely words yet

    init(_ s: Ears.Source, language: Locale, expect: [String], pause: Double) {
        source = s; self.language = language; likely = expect; self.pause = pause
        ear = s == .microphone ? VoiceEar() : nil
    }

    func open() {
        Task {
            let m = await EarModel.usable(for: self.source, self.language)
            let more = m.isEmpty ? await Ears.canFetchModel(language: self.language) : false
            Ears.q.async {
                guard !self.closed else { return }
                self.models = m
                if m.isEmpty {
                    self.onTrouble?(more ? "The speech model for \(EarModel.name(self.language)) is not on this Mac yet. It can be downloaded once, and then works without the internet."
                                         : "macOS cannot recognise \(EarModel.name(self.language)) on this Mac.")
                }
                else { self.renew() }
            }
        }
    }

    func close() {
        closed = true
        ends.forEach { $0.done() }; ends = []
        rec?.close(); rec = nil
        pieces = []; before = []; rest = []
        onWords = nil; onPause = nil; onLevel = nil; onReady = nil; onTrouble = nil
        onLive = nil; onParts = nil; onVoice = nil; whose = nil
    }

    /// Nothing of what was heard until now comes out any more: neither the words on show nor what the recogniser still works on.
    func forget() {
        rest = []; before = []; pieces = []; shown = ""
        renew()
    }

    /// macOS takes likely words only before a recogniser starts, not while it runs (tested on macOS 26.6). So the next
    /// quiet moment brings a new recogniser that knows them; the sound of the tenth of a second it needs is kept for it.
    func expect(_ w: [String]) { likely = w; stale = true }

    /// A new recogniser: at the start, after trouble, and every few minutes in a quiet moment, because one that
    /// runs for hours keeps growing. It gets the sound in `before` first, so nothing that is being said is lost.
    private func renew() {
        guard !closed, let m = models.first else { return }
        rec?.close()
        recNo += 1; made += 1
        let no = recNo
        if stale { stale = false; refreshed = now }
        fed = 0; done = -1; pieces = []; cutting = nil; open_ = false
        ear?.reset(); peak = 0; near = -10; nearCut = -10; speaks(false)
        ends = ends.map { (0, $0.done) }
        rec = m.make(expect: likely, ready: { [weak self] in
            Ears.q.async {
                guard let self, self.recNo == no, !self.closed, !self.ready else { return }
                self.ready = true
                self.onReady?()
            }
        }, heard: { [weak self] p in
            Ears.q.async { if let self, self.recNo == no, !self.closed { self.got(p) } }
        }, trouble: { [weak self] why in
            Ears.q.async { if let self, self.recNo == no, !self.closed { self.troubled(why) } }
        })
    }

    private func troubled(_ why: String) {
        if msSince(failedAt) > 30_000 { failures = 0 }
        failures += 1; failedAt = nowNs()
        if failures > 2 { failures = 0; models.removeFirst() }
        recNo += 1                                                 // one that failed can say so twice; once is enough
        let no = recNo
        rec?.close(); rec = nil
        open_ = false; cutting = nil
        // Words that were on show are still the person's words.
        if !pieces.isEmpty { before = []; hand(through: fed + 1, renewing: false) }
        if models.isEmpty { onTrouble?("Speech recognition stopped: \(why)"); return }
        Ears.q.asyncAfter(deadline: .now() + 0.2 * Double(failures)) { [weak self] in if let self, self.recNo == no { self.renew() } }
    }

    // MARK: sound in

    func take(_ sb: CMSampleBuffer) {
        guard let b = pcm(sb) else { return }
        take(to16.floats(b))
    }

    func takeQuiet(_ seconds: Double) {
        guard open_ || !pieces.isEmpty else { return }
        take([Float](repeating: 0, count: Int(seconds * EarLine.rate)))
    }

    func take(_ s: [Float]) {
        guard !closed else { return }
        rest += s
        var i = 0
        while rest.count - i >= EarLine.block { look(Array(rest[i ..< i + EarLine.block])); i += EarLine.block }
        rest.removeFirst(i)
    }

    private func look(_ b: [Float]) {
        now += 0.025
        var b = b, sum: Float = 0
        for v in b { sum += v * v }
        if !sum.isFinite { b = [Float](repeating: 0, count: b.count); sum = 0 }       // broken sound from a driver
        let loud = (sum / Float(b.count)).squareRoot()
        meter(loud)

        // What counts as quiet is learned from the room: the quietest moment of the last five seconds.
        low = min(low, loud); lowBlocks += 1
        if lowBlocks == 40 { lows.append(low); if lows.count > 5 { lows.removeFirst() }; low = 1; lowBlocks = 0 }
        let floor = max(min(lows.min() ?? 0.0005, low), 0.0001)
        if loud > max(floor * 3, 0.0015) { lastLoud = now }
        top = max(top, loud)
        before.append(b)
        // 0.6 s: the start of a word is softer than its middle. While the recogniser owes its last words, all of the time since.
        let most = cutting == nil ? 24 : 100
        if before.count > most { before.removeFirst(before.count - most) }

        // The old recogniser is asked for its last words first: on a busy Mac they can be seconds behind.
        if stale, rec != nil, pieces.isEmpty, cutting == nil, now - lastLoud > 1.5, now - refreshed > 2 { if open_ { cut() } else { renew() } }

        if !open_ {
            // (Or its words come only now: then they have to be handed over.)
            guard loud > max(floor * 2, 0.0008) || !pieces.isEmpty, rec != nil else { return }
            open_ = true
            before.forEach(give)
        } else { give(b) }
        clock = Double(nowNs()) / 1e9 - fed
        if let ear {
            soft += (loud - soft) * 0.25
            peak = max(peak, soft)
            if soft > peak * 0.3 { near = fed }
            // A voice, and not a key or a chair: a tenth of a second of sound with a pitch.
            speaks(voiced ? ear.voiced(since: fed - 0.25) > 0 : ear.voiced(since: fed - 0.25) >= 0.075)
        }
        if !lasts.isEmpty { heardOut() }

        if !pieces.isEmpty {
            let quiet = now - lastLoud, still = now - lastWord, p = pause
            // In a noisy room it never gets quiet; then no new words for a while means the same. And a voice that hardly
            // stands out from the noise sounds like quiet in between; then the words have to pause as long.
            let finished = (quiet >= p && still >= (top > floor * 8 ? min(p, 0.35) : p)) || still >= p + (source == .mac ? 1.6 : 0.8)
            // Someone who never pauses is cut at a small gap, or in the end anywhere, so that nothing grows without end.
            let long = now - began, most = source == .mac ? 20.0 : 60.0
            if finished || (long > most && quiet > 0.15) || long > most * 1.5 { cut() }
            // Whoever spoke has stopped, but somebody further away goes on, or a film does: what was said until then is not
            // kept waiting for them.
            else if ear != nil, cutting == nil, fed - near > 0.65, near > nearCut + 0.5, pieces.contains(where: { $0.from < near - 0.2 }) {
                nearCut = near + 0.15
                cut(through: nearCut)
            }
        } else if cutting == nil {
            if now - max(lastLoud, lastWord) > 3 {
                if fed > 60 { stale = true; return }               // it is asked for its last words first, and then a new one takes over
                open_ = false; before = []                         // the recogniser has had those
                peak = 0; speaks(false)
            } else if fed > 240, now - lastLoud > 0.6 || fed > 480 { cut() }       // noise, but nobody speaks (nor just began to)
        }
    }

    private func give(_ b: [Float]) { ear?.take(b, at: fed); fed += 0.025; rec?.feed(b) }
    private func speaks(_ v: Bool) { if v != voiced { voiced = v; onVoice?(v) } }

    private func meter(_ loud: Float) {
        guard onLevel != nil else { return }
        // -55 dB is a quiet room, -12 dB is speaking close to the microphone.
        let v = min(max((20 * log10(max(loud, 0.00001)) + 55) / 43, 0), 1)
        level += (v - level) * (v > level ? 0.6 : 0.18)            // up at once, down gently
        levelBlocks += 1
        guard levelBlocks >= 2 else { return }
        levelBlocks = 0
        let l = level < 0.01 ? 0 : level
        if l != 0 || told != 0 { told = l; onLevel?(l) }           // silence is told once
    }

    // MARK: words out

    /// A result for a stretch of sound replaces the unfinished ones it overlaps.
    private func got(_ p: EarPiece) {
        if p.to <= done + 0.05 { return }                          // came too late, that sentence is gone
        let old = pieces.map(\.text), from = p.from, to = p.to
        pieces.removeAll { !$0.final && $0.to > from && $0.from < max(to, from + 0.01) || (!$0.final && $0.from >= from) }
        if !p.text.trimmingCharacters(in: .whitespaces).isEmpty {
            if pieces.isEmpty { began = now }
            pieces.append(p)
            pieces.sort { $0.from < $1.from }
        }
        if pieces.map(\.text) != old { lastWord = now }
        show()
    }

    private func show() {
        let t = join(pieces)
        guard t != shown else { return }
        shown = t
        onWords?(t, false)
        if pieces.isEmpty { onParts?([]) }                         // it was no word after all: what was on show has come to nothing
        guard let onLive, let ear, let a = pieces.first else { return }
        let sum = ear.sum(a.from, fed)
        onLive(t, whose?(sum.seconds < 0.6 ? nil : sum.print, false).other)
    }

    private func join(_ p: [EarPiece]) -> String {
        let tight = ["zh", "yue", "ja", "th"].contains(language.language.languageCode?.identifier ?? "")
        var s = ""
        for x in p {
            if !tight, let a = s.last, let b = x.text.first, !a.isWhitespace, !b.isWhitespace { s += " " }
            s += x.text
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The person has finished. The recogniser is asked for its last word on everything up to here, which takes
    /// about 50 ms; if it does not answer in time, the words on show are taken as they are. (On a busy Mac it can be a second
    /// behind. Whoever is less patient than that cuts a sentence in half.)
    func settle(_ done: @escaping () -> Void) {
        guard !closed, rec != nil, open_ || !pieces.isEmpty else { return done() }
        lasts.append((now, done))
        heardOut()
    }
    /// Whoever lets go of the keys at the end of a sentence is often still in the middle of its last word. That one is heard
    /// out, but not the whole next sentence.
    private func heardOut() {
        guard let l = lasts.first, now - l.from > 0.7 || (ear?.voiced(since: fed - 0.15) ?? 0) == 0 else { return }
        ends += lasts.map { (fed, $0.done) }
        lasts = []
        cut()                                                      // when one is under way, the next follows it
    }
    private func reached(_ at: Double) {
        let there = ends.filter { $0.at <= at + 0.001 }
        ends.removeAll { $0.at <= at + 0.001 }
        there.forEach { $0.done() }
        if !ends.isEmpty { cut() }
    }

    /// `through`: only up to a moment that is over already, while somebody else is still speaking.
    private func cut(through: Double? = nil) {
        guard cutting == nil, let rec else { return }
        let at = through ?? fed, no = recNo
        cutting = at
        let finish = { [weak self] (late: Bool) in
            guard let self, self.recNo == no, self.cutting == at, !self.closed else { return }
            // In the middle of speech only what is certain is taken. The rest comes with the next pause.
            if through != nil, late || self.pieces.contains(where: { $0.from < at && !$0.final }) { self.cutting = nil; self.reached(at); return }
            self.hand(through: at, renewing: late)
        }
        rec.finish(through: at) { [weak self] in
            Ears.q.async {
                guard let self, self.recNo == no, self.cutting == at else { return }
                // The last results come on another path and may be a moment behind.
                let mine = self.pieces.filter { $0.from < at }
                if mine.isEmpty || mine.contains(where: { !$0.final }) { Ears.q.asyncAfter(deadline: .now() + 0.06) { finish(false) } }
                else { finish(false) }
            }
        }
        Ears.q.asyncAfter(deadline: .now() + 2) { finish(true) }
    }

    /// `renewing`: the recogniser is late. What it still says about this sentence would come out as the same command a
    /// second time, so a new one goes on from here.
    private func hand(through at: Double, renewing: Bool) {
        cutting = nil
        defer { reached(at) }
        let mine = pieces.filter { $0.from < at }
        if renewing, mine.isEmpty, fed < 240 { refreshed = now; return }     // late, and nothing on show yet: its words may still come
        pieces.removeAll { $0.from < at }
        done = max(done, at - 0.05, mine.map(\.to).max() ?? 0)
        let t = join(mine)
        let seen = !shown.isEmpty
        if !t.isEmpty || seen { onWords?(t, true) }
        shown = ""
        began = now; top = 0; peak = 0
        if !t.isEmpty { onPause?(t) }
        if let onParts, !t.isEmpty || seen { onParts(t.isEmpty ? [] : parts(mine)) }        // (none: what was on show has come to nothing)
        // Just after a sentence is also the moment for new likely words, and in a noisy room the only one.
        if renewing || fed > 240 || (stale && now - refreshed > 2) {
            before = Array(before.suffix(max(0, Int(((fed - at) / 0.025).rounded()))))     // only what came after it
            renew()
        } else if !pieces.isEmpty { show() }                       // they went on speaking in the meantime
    }
}

extension EarLine {
    /// The words of each voice, with their times by the clock of this Mac.
    private func parts(_ l: [EarPiece]) -> [Talk.Part] {
        guard let ear else { return [] }
        let words = l.flatMap { $0.words.isEmpty ? EarLine.spread($0) : $0.words }
        guard !words.isEmpty else { return [] }
        let who = ear.voices(words.map { ($0.from, $0.to) })
        var all: [(who: Int, text: String, from: Double, to: Double, sum: VoiceSum)] = []
        for (w, n) in zip(words, who) {
            let s = ear.sum(w.from, w.to)
            if let k = all.firstIndex(where: { $0.who == n }) { all[k].text += " " + w.text; all[k].to = w.to; all[k].sum += s } else { all.append((n, w.text, w.from, w.to, s)) }
        }
        let quiet = fed - (now - lastLoud)
        return all.map { p in
            let (other, far, mark) = whose?(p.sum.seconds < 0.25 ? nil : p.sum.print, true) ?? (nil, 0, 0)
            // (The recogniser often counts the silence after a word as part of it.)
            return Talk.Part(text: p.text, who: p.who, other: other, far: far, from: clock + p.from, to: clock + max(p.from + 0.1, min(p.to, quiet)), mark: mark)
        }
    }
    /// The recogniser did not say when each word came: they are spread evenly.
    static func spread(_ p: EarPiece) -> [EarWord] {
        let w = p.text.split(whereSeparator: \.isWhitespace), d = max(0.05, p.to - p.from) / Double(max(1, w.count))
        return w.enumerated().map { EarWord(text: String($1), from: p.from + d * Double($0), to: p.from + d * Double($0 + 1)) }
    }
}

/// Turns sound of any kind into one channel at the rate that is wanted. Keeps its place between buffers.
final class Resampler {
    private let to: AVAudioFormat
    private var conv: AVAudioConverter?
    init(_ to: AVAudioFormat) { self.to = to }

    func convert(_ b: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if b.frameLength == 0 { return nil }
        if b.format == to { return b }
        if conv?.inputFormat != b.format {                         // also when the microphone was changed
            conv = AVAudioConverter(from: b.format, to: to)
            conv?.downmix = true
        }
        guard let conv, let out = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: AVAudioFrameCount(Double(b.frameLength) * to.sampleRate / b.format.sampleRate) + 256) else { return nil }
        var given = false, err: NSError?
        conv.convert(to: out, error: &err) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true; status.pointee = .haveData
            return b
        }
        return err == nil && out.frameLength > 0 ? out : nil
    }

    func floats(_ b: AVAudioPCMBuffer) -> [Float] {
        guard let o = convert(b), let p = o.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: p[0], count: Int(o.frameLength)))
    }
}

private func pcm(_ sb: CMSampleBuffer) -> AVAudioPCMBuffer? {
    let n = CMSampleBufferGetNumSamples(sb)
    guard n > 0, n < 1_000_000, CMSampleBufferDataIsReady(sb), let d = CMSampleBufferGetFormatDescription(sb),
          CMFormatDescriptionGetMediaType(d) == kCMMediaType_Audio else { return nil }
    let f = AVAudioFormat(cmAudioFormatDescription: d)
    guard f.sampleRate > 0, let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(n)) else { return nil }
    b.frameLength = AVAudioFrameCount(n)
    return CMSampleBufferCopyPCMDataIntoAudioBufferList(sb, at: 0, frameCount: Int32(n), into: b.mutableAudioBufferList) == noErr ? b : nil
}

// MARK: - recognisers

protocol EarRecogniser: AnyObject {
    var label: String { get }
    /// 25 ms of sound, 16 kHz, one channel. Ears.q, like the rest.
    func feed(_ b: [Float])
    /// Settle everything up to this second of the sound that was fed.
    func finish(through: Double, _ done: @escaping () -> Void)
    func close()
}

/// A recogniser that can be used on this Mac without a download, for one language.
struct EarModel {
    enum Kind: String { case dictation, speech, older }
    let kind: Kind, locale: Locale

    static func name(_ l: Locale) -> String { Locale(identifier: "en").localizedString(forIdentifier: l.identifier) ?? l.identifier }

    /// Best first. For the person, macOS's dictation model comes first, because it gives each word as it is spoken,
    /// while the larger speech model gives them about once a second. For what the Mac plays it is the other way
    /// round: there it matters more to get long speech right.
    static func usable(for s: Ears.Source, _ want: Locale) async -> [EarModel] {
        var all: [EarModel] = []
        if #available(macOS 26, *) {
            // These lists say what is really there. AssetInventory.status says only "supported" for models that
            // are installed but not reserved by this app, though they work.
            let d = await best(want, DictationTranscriber.installedLocales, DictationTranscriber.supportedLocale(equivalentTo: want))
            var t: Locale?
            if SpeechTranscriber.isAvailable { t = await best(want, SpeechTranscriber.installedLocales, SpeechTranscriber.supportedLocale(equivalentTo: want)) }
            if let d { all.append(EarModel(kind: .dictation, locale: d)) }
            if let t { all.insert(EarModel(kind: .speech, locale: t), at: s == .mac ? 0 : all.count) }
        }
        if all.isEmpty, let l = best(want, Array(SFSpeechRecognizer.supportedLocales()), nil),
           SFSpeechRecognizer(locale: l)?.supportsOnDeviceRecognition == true { all.append(EarModel(kind: .older, locale: l)) }
        return all
    }

    /// The same language and region if there is one, otherwise the same language as spoken elsewhere.
    static func best(_ want: Locale, _ have: [Locale], _ equal: Locale?) -> Locale? {
        func id(_ l: Locale) -> String { l.identifier(.bcp47).lowercased() }
        if let l = have.first(where: { id($0) == id(want) }) ?? have.first(where: { equal != nil && id($0) == id(equal!) }) { return l }
        let same = have.filter { $0.language.languageCode == want.language.languageCode && $0.language.script == want.language.script }
        // English as spoken outside North America is closer to British English.
        let us = ["US", "CA", "PH"].contains(want.region?.identifier ?? "US")
        return same.first { $0.region?.identifier == (us ? "US" : "GB") } ?? same.min { id($0) < id($1) }
    }

    func make(expect: [String], ready: @escaping () -> Void, heard: @escaping (EarPiece) -> Void,
              trouble: @escaping (String) -> Void) -> EarRecogniser {
        if #available(macOS 26, *), kind != .older {
            return NewRecogniser(self, expect: expect, ready: ready, heard: heard, trouble: trouble)
        }
        return OldRecogniser(self, expect: expect, ready: ready, heard: heard, trouble: trouble)
    }
}

/// macOS 26: SpeechAnalyzer. It needs no permission of its own.
@available(macOS 26, *)
private final class NewRecogniser: EarRecogniser, @unchecked Sendable {
    let label: String
    private let analyzer: SpeechAnalyzer
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private var waiting: [[Float]] = []               // sound that came before the recogniser was ready
    private var format: AVAudioFormat?
    private var conv: Resampler?
    private var tasks: [Task<Void, Never>] = []
    private let trouble: (String) -> Void
    private var closed = false

    init(_ m: EarModel, expect: [String], ready: @escaping () -> Void, heard: @escaping (EarPiece) -> Void,
         trouble: @escaping (String) -> Void) {
        label = "\(m.kind.rawValue) \(m.locale.identifier)"
        self.trouble = trouble
        let stream: AsyncStream<AnalyzerInput>
        // A recogniser that is a minute behind is not coming back; feed() then reports trouble.
        (stream, input) = AsyncStream.makeStream(bufferingPolicy: .bufferingOldest(2400))
        let module: any SpeechModule
        let results: Task<Void, Never>
        // Results may come out of order with being closed: the caller drops those of an old recogniser.
        func listen<S: AsyncSequence>(_ seq: S, _ text: @escaping (S.Element) -> AttributedString) -> Task<Void, Never> where S.Element: SpeechModuleResult, S: Sendable {
            Task(priority: .high) {
                do {
                    for try await r in seq {
                        let t = text(r)
                        heard(EarPiece(from: r.range.start.seconds, to: r.range.end.seconds, text: String(t.characters), final: r.isFinal, words: r.isFinal ? NewRecogniser.words(t) : []))
                    }
                } catch { if !Task.isCancelled { trouble(error.localizedDescription) } }
            }
        }
        if m.kind == .speech {
            let t = SpeechTranscriber(locale: m.locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
            module = t; results = listen(t.results) { $0.text }
        } else {
            let t = DictationTranscriber(locale: m.locale, contentHints: [.shortForm], transcriptionOptions: [],
                                         reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: [.audioTimeRange])
            module = t; results = listen(t.results) { $0.text }
        }
        let an = SpeechAnalyzer(modules: [module], options: .init(priority: .high, modelRetention: .lingering))
        analyzer = an
        tasks = [results, Task(priority: .high) { [weak self] in
            do {
                guard let f = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module], considering: EarLine.format) else {
                    return trouble("the speech model is not installed")
                }
                if !expect.isEmpty { try await an.setContext(NewRecogniser.context(expect)) }
                try await an.prepareToAnalyze(in: f)
                try await an.start(inputSequence: stream)
                Ears.q.async {
                    guard let self, !self.closed else { return }
                    self.format = f; self.conv = Resampler(f)
                    self.waiting.forEach(self.send); self.waiting = []
                }
                ready()
            } catch { if !Task.isCancelled { trouble(error.localizedDescription) } }
        }]
    }

    private static func words(_ t: AttributedString) -> [EarWord] {
        t.runs.flatMap { run -> [EarWord] in
            guard let at = run.audioTimeRange else { return [] }
            return EarLine.spread(EarPiece(from: at.start.seconds, to: at.end.seconds, text: String(t[run.range].characters), final: true))
        }
    }

    private static func context(_ w: [String]) -> AnalysisContext {
        let c = AnalysisContext()
        c.contextualStrings = [.general: w]
        return c
    }

    func feed(_ b: [Float]) {
        if closed { return }
        if format != nil { return send(b) }
        waiting.append(b)
        if waiting.count > 1200 { waiting = []; trouble("the speech model did not start within 30 seconds") }
    }

    private func send(_ b: [Float]) {
        guard let src = AVAudioPCMBuffer(pcmFormat: EarLine.format, frameCapacity: AVAudioFrameCount(b.count)), let p = src.floatChannelData else { return }
        src.frameLength = AVAudioFrameCount(b.count)
        for i in 0 ..< b.count { p[0][i] = b[i] }
        guard let out = conv?.convert(src) else { return }
        if case .dropped = input.yield(AnalyzerInput(buffer: out)) { close(); trouble("the speech model fell behind") }
    }

    func finish(through s: Double, _ done: @escaping () -> Void) {
        let an = analyzer
        Task(priority: .high) {
            // Returns once the sound up to there was worked through; more sound has to keep coming, and it does.
            try? await an.finalize(through: CMTime(seconds: s, preferredTimescale: CMTimeScale(EarLine.rate)))
            done()
        }
    }

    func close() {
        if closed { return }
        closed = true; waiting = []
        input.finish()
        tasks.forEach { $0.cancel() }
        let an = analyzer
        Task { await an.cancelAndFinishNow() }
    }
}

/// Before macOS 26, or for a language only the older recogniser knows: SFSpeechRecognizer, kept on this Mac.
/// One request per utterance, because it works through one stretch of speech at a time. Needs its own permission.
private final class OldRecogniser: EarRecogniser {
    let label: String
    private let recogniser: SFSpeechRecognizer?
    private let heard: (EarPiece) -> Void, trouble: (String) -> Void
    private let likely: [String]
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var waiting: [[Float]] = [], allowed = false, closed = false
    private var fed = 0.0
    private var onDone: (() -> Void)?

    init(_ m: EarModel, expect: [String], ready: @escaping () -> Void, heard: @escaping (EarPiece) -> Void,
         trouble: @escaping (String) -> Void) {
        label = "older \(m.locale.identifier)"
        recogniser = SFSpeechRecognizer(locale: m.locale)
        likely = expect; self.heard = heard; self.trouble = trouble
        // Asking without this text in Info.plist would end the process.
        guard Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") != nil else {
            trouble("this copy of Claude9 was built without NSSpeechRecognitionUsageDescription")
            return
        }
        let go = { [weak self] in
            Ears.q.async {
                guard let self, !self.closed else { return }
                self.allowed = true
                let w = self.waiting; self.waiting = []
                w.forEach(self.send)
                ready()
            }
        }
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: go()
        case .notDetermined: SFSpeechRecognizer.requestAuthorization { $0 == .authorized ? go() : trouble("Speech Recognition was not allowed") }
        default: trouble("Speech Recognition is not allowed for Claude9 in System Settings › Privacy & Security")
        }
    }

    func feed(_ b: [Float]) {
        if closed { return }
        if allowed { return send(b) }
        waiting.append(b)
        if waiting.count > 1200 { waiting.removeFirst(600); fed += 15 }      // the person has not answered macOS's question yet
    }

    private func begin() {
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.requiresOnDeviceRecognition = true
        r.shouldReportPartialResults = true
        r.taskHint = .search
        r.contextualStrings = likely
        let from = fed
        request = r
        task = recogniser?.recognitionTask(with: r) { [weak self] res, err in
            Ears.q.async {
                guard let self, !self.closed else { return }
                if let res {
                    let l = res.isFinal ? res.bestTranscription.segments.map { EarWord(text: $0.substring, from: from + $0.timestamp, to: from + $0.timestamp + $0.duration) } : []
                    self.heard(EarPiece(from: from, to: max(self.fed, from + 0.1), text: res.bestTranscription.formattedString, final: res.isFinal, words: l))
                }
                // Recognition that is switched off or broken fails at once, again and again. ("No speech" takes longer.)
                if let err, res == nil, self.request === r, self.fed - from < 1 { return self.trouble(err.localizedDescription) }
                if res?.isFinal == true || err != nil {
                    // "No speech" is an error here, and a normal thing in a room.
                    if self.request === r { self.request = nil; self.task = nil }
                    self.onDone?(); self.onDone = nil
                }
            }
        }
    }

    private func send(_ b: [Float]) {
        if request == nil { begin() }
        fed += Double(b.count) / EarLine.rate
        guard let buf = AVAudioPCMBuffer(pcmFormat: EarLine.format, frameCapacity: AVAudioFrameCount(b.count)), let p = buf.floatChannelData else { return }
        buf.frameLength = AVAudioFrameCount(b.count)
        for i in 0 ..< b.count { p[0][i] = b[i] }
        request?.append(buf)
    }

    func finish(through: Double, _ done: @escaping () -> Void) {
        guard let r = request else { return done() }
        onDone = done
        r.endAudio()
        request = nil                                  // what is said next belongs to a new request
    }

    func close() {
        closed = true; waiting = []; onDone = nil
        task?.cancel(); task = nil; request = nil
    }
}

// MARK: - where the sound comes from

protocol EarFeed: AnyObject {
    /// `give` is called on Ears.q. `began`: it runs, though no sound may have come yet. `ended`: why it cannot go on,
    /// and whether trying again makes sense.
    func start(_ give: @escaping (CMSampleBuffer) -> Void, _ began: @escaping () -> Void, _ ended: @escaping (_ why: String, _ again: Bool) -> Void)
    func stop()
}

/// The microphone that is chosen in System Settings (but see `device`).
final class MicFeed: NSObject, EarFeed, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let work = DispatchQueue(label: "claude9.ears.mic", qos: .userInteractive)      // starting a microphone can take a while
    private let lock = NSLock()
    private var over = false
    private var session: AVCaptureSession?             // work
    private var watch: [NSObjectProtocol] = []         // work
    private var give: ((CMSampleBuffer) -> Void)?      // set once, before any sound
    private var ended: ((String, Bool) -> Void)?
    private var changed: AudioObjectPropertyListenerBlock?     // work

    private var isOver: Bool { lock.lock(); defer { lock.unlock() }; return over }

    /// Without this text in Info.plist macOS ends a process that touches the microphone, so it is looked up first.
    static func missingKey(in b: Bundle) -> String? {
        let k = "NSMicrophoneUsageDescription"
        return (b.object(forInfoDictionaryKey: k) as? String)?.isEmpty == false ? nil : k
    }

    func start(_ give: @escaping (CMSampleBuffer) -> Void, _ began: @escaping () -> Void, _ ended: @escaping (String, Bool) -> Void) {
        self.give = give; self.ended = ended
        if let k = MicFeed.missingKey(in: .main) {
            return ended("This copy of Claude9 cannot use the microphone: its Info.plist has no \(k).", false)
        }
        let no = "Claude9 is not allowed to use the microphone. Allow it in System Settings › Privacy & Security › Microphone."
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: work.async { self.run() }
        case .notDetermined: AVCaptureDevice.requestAccess(for: .audio) { ok in ok ? self.work.async { self.run() } : ended(no, false) }
        default: ended(no, false)
        }
    }

    private static var inputSetting: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    /// The input chosen in System Settings. Reads a setting; no sound.
    static func chosenInput() -> String? {
        var id = AudioDeviceID(0), n = UInt32(MemoryLayout<AudioDeviceID>.size), a = inputSetting
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &n, &id) == noErr, id != 0 else { return nil }
        var uid: Unmanaged<CFString>?
        a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        n = UInt32(MemoryLayout<CFString?>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &n, &uid) == noErr ? uid?.takeRetainedValue() as String? : nil
    }

    /// The one that is used. In place of a Bluetooth headset it is the microphone of the Mac itself, as long as its lid is
    /// open: a headset whose microphone is on plays music and films like a telephone, and Claude9 listens all day.
    static func device() -> AVCaptureDevice? {
        guard let d = chosenInput().flatMap({ AVCaptureDevice(uniqueID: $0) }) ?? AVCaptureDevice.default(for: .audio) else { return nil }
        guard [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(UInt32(bitPattern: d.transportType)) else { return d }
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &n)
        guard ids.prefix(Int(n)).contains(where: { CGDisplayIsBuiltin($0) != 0 }) else { return d }        // lid closed: the headset is all there is
        return AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices.first { UInt32(bitPattern: $0.transportType) == kAudioDeviceTransportTypeBuiltIn } ?? d
    }

    private func run() {
        if isOver || Ears.blocked { return }
        // Follow the choice first: AirPods that connect while the session starts would be missed otherwise.
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.ended?("The microphone was changed.", true) }
        var a = MicFeed.inputSetting
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, work, block) == noErr { changed = block }
        guard let dev = MicFeed.device() else {
            ended?("No microphone is connected.", true)
            return
        }
        let s = AVCaptureSession(), out = AVCaptureAudioDataOutput()
        guard let input = try? AVCaptureDeviceInput(device: dev), s.canAddInput(input), s.canAddOutput(out) else {
            ended?("The microphone “\(clean(dev.localizedName, 40))” cannot be used.", true)
            return
        }
        out.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: EarLine.rate, AVNumberOfChannelsKey: 1,
                             AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false]
        out.setSampleBufferDelegate(self, queue: Ears.q)
        s.beginConfiguration()
        s.addInput(input); s.addOutput(out)
        s.commitConfiguration()
        let nc = NotificationCenter.default
        watch.append(nc.addObserver(forName: .AVCaptureSessionRuntimeError, object: s, queue: nil) { [weak self] n in
            self?.ended?((n.userInfo?[AVCaptureSessionErrorKey] as? NSError)?.localizedDescription ?? "The microphone stopped.", true)
        })
        watch.append(nc.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: dev, queue: nil) { [weak self] _ in
            self?.ended?("The microphone was disconnected.", true)
        })
        session = s
        s.startRunning()
        if isOver { s.stopRunning() }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sb: CMSampleBuffer, from connection: AVCaptureConnection) {
        if !isOver { give?(sb) }
    }

    func stop() {
        lock.lock(); over = true; lock.unlock()                    // from here on no sound is passed on
        work.async {                                               // keeps this object until the microphone is really off
            self.watch.forEach { NotificationCenter.default.removeObserver($0) }
            self.watch = []
            var a = MicFeed.inputSetting
            if let b = self.changed { AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, self.work, b) }
            self.changed = nil
            self.session?.stopRunning()
            self.session = nil
        }
    }
}

/// What the Mac plays, through ScreenCaptureKit. No picture is taken. Left out are Claude9's own sounds and those
/// of apps Claude9 does not read.
final class MacFeed: NSObject, EarFeed, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var over = false
    private var stream: SCStream?
    private var launches: [NSObjectProtocol] = []
    private var give: ((CMSampleBuffer) -> Void)?
    private var ended: ((String, Bool) -> Void)?
    private var silent: Set<pid_t> = []                 // who is left out now

    private var isOver: Bool { lock.lock(); defer { lock.unlock() }; return over }

    private func filter() async throws -> SCContentFilter {
        let c = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let d = c.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? c.displays.first else { throw C9Error("No display found.") }
        let out = c.applications.filter { a in
            if a.processID == getpid() { return true }
            if case .blocked = cachedPolicy(a.processID) { return true }
            return false
        }
        lock.withLock { silent = Set(out.map(\.processID)) }
        return SCContentFilter(display: d, excludingApplications: out, exceptingWindows: [])
    }

    func start(_ give: @escaping (CMSampleBuffer) -> Void, _ began: @escaping () -> Void, _ ended: @escaping (String, Bool) -> Void) {
        self.give = give; self.ended = ended
        guard CGPreflightScreenCaptureAccess() else {
            return ended("Claude9 may not hear what the Mac plays. Allow it in System Settings › Privacy & Security › Screen & System Audio Recording, then restart Claude9.", false)
        }
        Task(priority: .high) {
            do {
                let cfg = SCStreamConfiguration()
                cfg.capturesAudio = true
                cfg.excludesCurrentProcessAudio = true
                cfg.sampleRate = Int(EarLine.rate)
                cfg.channelCount = 1
                // The stream always has a picture too. It is made tiny and rare, and nobody receives it.
                cfg.width = 2; cfg.height = 2
                cfg.minimumFrameInterval = CMTime(value: 60, timescale: 1)
                cfg.showsCursor = false
                let s = SCStream(filter: try await self.filter(), configuration: cfg, delegate: self)
                try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: Ears.q)
                if self.isOver || Ears.blocked { return }
                try await s.startCapture()
                if self.keep(s) { began() } else { try? await s.stopCapture() }
            } catch { self.report(error) }
        }
    }

    /// False when stop() was called while the stream was starting.
    private func keep(_ s: SCStream) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if over { return false }
        stream = s
        // A password manager opened later is left out too, and so is a shut app that ran without a window until now (a call comes in):
        // an app is in ScreenCaptureKit's list only once it has one.
        launches = [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didActivateApplicationNotification].map { name in
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: nil) { [weak self] n in
                guard let self, let pid = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier,
                      !self.lock.withLock({ self.silent.contains(pid) }), case .blocked = cachedPolicy(pid) else { return }
                for wait in [0.5, 3.0] {
                    DispatchQueue.global().asyncAfter(deadline: .now() + wait) { [weak self] in
                        guard let self, !self.isOver else { return }
                        Task { if let f = try? await self.filter() { try? await s.updateContentFilter(f) } }
                    }
                }
            }
        }
        return true
    }

    private func report(_ error: Error) {
        if isOver { return }
        let e = error as NSError
        let theirs = e.domain == SCStreamErrorDomain && (e.code == -3817 || e.code == -3801)        // the person ended it in the menu bar, or said no
        ended?(theirs ? "Listening to the Mac's sound was switched off in macOS." : (error as? C9Error)?.msg ?? error.localizedDescription, !theirs)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) { report(error) }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio, !isOver { give?(sb) }
    }

    func stop() {
        lock.lock()
        over = true
        let s = stream, l = launches
        stream = nil; launches = []
        lock.unlock()
        l.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        if let s { Task { try? await s.stopCapture() } }
    }
}

// MARK: - who else uses the sound

/// Whether the person is in a call or dictates to another app, and whether the Mac plays something: words without Claude's
/// name then count for nothing, or for less. Only macOS's list of who uses the sound is read, never the sound.
enum SoundUse {
    struct Now { var call = false, plays = false }
    static var now: Now { lock.lock(); defer { lock.unlock() }; return _now }
    static func pretend(_ n: Now) { lock.lock(); _now = n; lock.unlock() }      // test runs: what the person really plays is left out

    private static let lock = NSLock(), q = DispatchQueue(label: "claude9.sounduse", qos: .userInitiated)
    private static var _now = Now()
    private static var since: [pid_t: UInt64] = [:], first = true, looked: UInt64 = 0      // q; `since`: who uses a microphone, and since when

    /// The microphone goes on. Whoever uses it already and plays nothing does so all the time, such as a dictation tool: no call.
    static func begin() { q.async { first = true; since = [:]; looked = 0 }; look() }
    /// Somebody begins to speak: looked up again, beside everything else (it takes 20 to 80 ms).
    static func look() {
        guard !testMode else { return }
        q.async {
            guard looked == 0 || msSince(looked) > 2500 else { return }
            looked = nowNs()
            var ins: [pid_t: UInt64] = [:], n = Now()
            for u in users() {
                if u.plays { n.plays = true }
                guard u.hears else { continue }
                let t = since[u.pid] ?? (first ? 0 : looked)
                ins[u.pid] = t
                // A call hears and plays. Dictating to another app has begun a moment ago.
                if u.plays || t != 0 && msSince(t) < 300_000 { n.call = true }
            }
            since = ins; first = false
            lock.lock(); _now = n; lock.unlock()
        }
    }

    private static func at(_ s: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }
    private static func number<T>(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ none: T) -> T {
        var a = at(s), v = none, n = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(o, &a, 0, nil, &n, &v) == noErr ? v : none
    }
    /// Who is to be heard and does not listen: players, not calls. (20 to 80 ms.)
    static func players() -> [pid_t] { users().filter { $0.plays && !$0.hears }.map(\.pid) }
    private static func users() -> [(pid: pid_t, hears: Bool, plays: Bool)] {
        let all = AudioObjectID(kAudioObjectSystemObject)
        var a = at(kAudioHardwarePropertyProcessObjectList), n: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(all, &a, 0, nil, &n) == noErr, n > 0 else { return [] }
        var l = [AudioObjectID](repeating: 0, count: Int(n) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(all, &a, 0, nil, &n, &l) == noErr else { return [] }
        return l.prefix(Int(n) / MemoryLayout<AudioObjectID>.size).compactMap { o in
            let i = number(o, kAudioProcessPropertyIsRunningInput, UInt32(0)) != 0, p = number(o, kAudioProcessPropertyIsRunningOutput, UInt32(0)) != 0
            guard i || p else { return nil }
            let pid = number(o, kAudioProcessPropertyPID, pid_t(0))
            guard pid != getpid() else { return nil }
            var b = at(kAudioProcessPropertyBundleID), id: Unmanaged<CFString>?, z = UInt32(MemoryLayout<CFString?>.size)
            AudioObjectGetPropertyData(o, &b, 0, nil, &z, &id)
            // (A beep of the system is no film.)
            return id?.takeRetainedValue() as String? == "com.apple.systemsoundserverd" ? nil : (pid, i, p)
        }
    }
}
