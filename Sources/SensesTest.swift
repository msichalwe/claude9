import AppKit
import AVFoundation

/// Test runs only: sound files stand in for the microphone and for what the Mac plays, at the speed of speech. Between
/// them there is the faint noise of an empty room. The real microphone is never touched in a test run.
final class EarStage: EarFeed {
    private static let lock = NSLock()
    private static var waiting: [Ears.Source: [Float]] = [:]
    private static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
    private let source: Ears.Source
    private var timer: DispatchSourceTimer?
    init(_ s: Ears.Source) { source = s }

    /// Played into it next. How long it is, in seconds.
    static func play(_ path: String, _ s: Ears.Source) throws -> Double {
        let f = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        guard let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)) else { return 0 }
        try f.read(into: b)
        guard let c = AVAudioConverter(from: f.processingFormat, to: format),
              let o = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(b.frameLength) * 48_000 / f.processingFormat.sampleRate) + 4096) else { return 0 }
        var given = false
        c.convert(to: o, error: nil) { _, st in st.pointee = given ? .endOfStream : .haveData; defer { given = true }; return given ? nil : b }
        let l = Array(UnsafeBufferPointer(start: o.floatChannelData![0], count: Int(o.frameLength)))
        lock.lock(); waiting[s, default: []] += l; lock.unlock()
        return Double(l.count) / 48_000
    }
    private static func next(_ n: Int, _ s: Ears.Source) -> [Float] {
        lock.lock(); defer { lock.unlock() }
        let have = min(n, waiting[s]?.count ?? 0), l = Array(waiting[s]?.prefix(have) ?? [])
        if have > 0 { waiting[s]!.removeFirst(have) }
        return l + (have..<n).map { _ in Float.random(in: -0.0004...0.0004) }
    }

    func start(_ give: @escaping (CMSampleBuffer) -> Void, _ began: @escaping () -> Void, _ ended: @escaping (_ why: String, _ again: Bool) -> Void) {
        let t0 = nowNs(), t = DispatchSource.makeTimerSource(flags: .strict, queue: Ears.q)
        var i = 0
        timer = t
        t.schedule(deadline: .now(), repeating: 0.02)
        t.setEventHandler { [source] in
            while Double(i) / 48 <= msSince(t0) {
                if let b = EarStage.buffer(EarStage.next(960, source), at: i) { give(b) }
                i += 960
            }
        }
        t.resume()
        began()
    }
    func stop() { timer?.cancel(); timer = nil }

    private static func buffer(_ l: [Float], at i: Int) -> CMSampleBuffer? {
        guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(l.count)) else { return nil }
        b.frameLength = AVAudioFrameCount(l.count)
        for (j, x) in l.enumerated() { b.floatChannelData![0][j] = x }
        var sb: CMSampleBuffer?, tm = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000), presentationTimeStamp: CMTime(value: Int64(i), timescale: 48_000), decodeTimeStamp: .invalid)
        CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: format.formatDescription, sampleCount: l.count,
                             sampleTimingEntryCount: 1, sampleTimingArray: &tm, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sb)
        guard let sb, CMSampleBufferSetDataBufferFromAudioBufferList(sb, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: b.audioBufferList) == noErr else { return nil }
        return sb
    }
}

extension Senses {
    /// Main thread. "own": the areas that are painted over, and next to them the windows of this app as AppKit has them.
    static func testView(_ what: String) -> String {
        if what == "settle" { settle(); return about }
        func text(_ r: CGRect) -> String { "\(Int(r.minX)),\(Int(r.minY)),\(Int(r.width)),\(Int(r.height))" }
        if what == "effect" {       // what the picture did since the last click
            return "state \(Eyes.shared.state) quick \(Eyes.shared.isQuick) press \(Hands.lastPress.map { "\(Int($0.x)),\(Int($0.y))" } ?? "none") \(Int(msSince(Hands.pressedAt))) ms ago"
                + "\nchanged " + Eyes.shared.changed(since: Hands.pressedAt).map(text).joined(separator: " ")
                + "\nown " + shownHere().map(text).joined(separator: " ")
        }
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        settle()
        return "areas " + shownHere().map(text).joined(separator: " ") + "\nwindows " + NSApp.windows.filter { $0.isVisible && $0.alphaValue > 0.02 }
            .map { "\(String(describing: Swift.type(of: $0)))/\($0.level.rawValue):" + text(CGRect(x: $0.frame.minX, y: top - $0.frame.maxY, width: $0.frame.width, height: $0.frame.height)) }.joined(separator: " ")
    }

    /// Main thread.
    static func test(_ what: String, _ text: String) -> String {
        Ears.shared.testFeed = { EarStage($0) }
        switch what {
        case "listen": listen(text != "off")
        case "mac": hearMac(text != "off")
        case "down": keyDown()
        case "up": keyUp()
        case "words", "sentence", "quiet": pretend(what, text)
        case "mute": mute(text != "off")
        case "pause": pause = Double(text) ?? 0.9
        case "around":              // what else uses the sound: “call”, “film”, or nothing
            SoundUse.pretend(.init(call: text.contains("call"), plays: text.contains("film")))
        case "aloud": pretend(aloud: text)
        case "play", "play mac":
            do { return String(format: "%.2f", try EarStage.play(text, what == "play" ? .microphone : .mac)) } catch { return "0 \(error.localizedDescription)" }
        case "short": return short(text)
        case "speaks": speaks = text != "off"
        case "heard": return heardNow ?? "nothing"
        default: break
        }
        let i = Island.shared
        return "mic \(listens ? "on" : "off") mac \(hearsMac ? "on" : "off") held \(isHeld) open \(i.fieldOpen) keyboard \(i.hasKeyboard) spoken “\(lastSpoken)” field “\(i.fieldText)”\n" + testState
    }
}
