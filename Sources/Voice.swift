import Accelerate
import Foundation

// Telling voices apart. Only numbers about the sound are kept, in memory, for 90 seconds; nothing is written down.
// What describes a voice: the shape of its sound (mel cepstra, without the first one, which is only the loudness), how much
// that shape moves, and its pitch; and beside that how far it stands above what else is heard, because music looks like a voice too. Only voiced moments count: they carry the voice, and noise hurts them least.

/// How a stretch of speech sounds. Numbers only.
struct VoicePrint {
    let seconds: Double         // of voiced speech in it
    let loud: Double            // dB, of the voiced parts
    let pitch: Double           // Hz, the middle one; 0 when it cannot be told
    let clear: Double           // dB it stands above whatever else is heard around it (music, a television, a fan); a quiet room: 25 or more
    let shape: [Float]          // VoiceSum.raw: means, spreads, pitch
}

/// Adds up moments of a voice. Sums of words can be added, so that any run of words is weighed without going back to the sound.
struct VoiceSum {
    static let n = 16                                // cepstra used
    static let bins = 74, lowest = Float(log2(62.0)) // the pitch is counted in steps of half a semitone from 62 Hz on
    static let raw = 2 * n + 2
    var count: Float = 0, pitched: Float = 0, loud: Float = 0, clear: Float = 0
    var one = [Float](repeating: 0, count: n), two = [Float](repeating: 0, count: n)
    var steps = [Float](repeating: 0, count: bins)

    var seconds: Double { Double(count) * VoiceEar.hop }

    mutating func add(_ c: UnsafePointer<Float>, pitch: Float, db: Float, clear over: Float) {
        count += 1; loud += db; clear += over
        for i in 0 ..< VoiceSum.n { one[i] += c[i]; two[i] += c[i] * c[i] }
        if pitch > 0 {
            pitched += 1
            steps[min(max(Int((pitch - VoiceSum.lowest) * 24), 0), VoiceSum.bins - 1)] += 1
        }
    }
    static func += (a: inout VoiceSum, b: VoiceSum) { a.add(b, 1) }
    static func -= (a: inout VoiceSum, b: VoiceSum) { a.add(b, -1) }
    private mutating func add(_ b: VoiceSum, _ sign: Float) {
        count += sign * b.count; pitched += sign * b.pitched; loud += sign * b.loud; clear += sign * b.clear
        var f = sign
        vDSP_vsma(b.one, 1, &f, one, 1, &one, 1, vDSP_Length(VoiceSum.n))
        vDSP_vsma(b.two, 1, &f, two, 1, &two, 1, vDSP_Length(VoiceSum.n))
        vDSP_vsma(b.steps, 1, &f, steps, 1, &steps, 1, vDSP_Length(VoiceSum.bins))
    }

    /// The pitch below which this part of the moments lies, as a power of two.
    private func pitch(_ part: Float) -> Float {
        var left = pitched * part
        for i in 0 ..< VoiceSum.bins {
            if steps[i] >= left, steps[i] > 0 { return VoiceSum.lowest + (Float(i) + left / steps[i]) / 24 }
            left -= steps[i]
        }
        return VoiceSum.lowest
    }

    var print: VoicePrint? {
        guard count > 0, pitched > 0 else { return nil }
        var s = [Float](repeating: 0, count: VoiceSum.raw)
        for i in 0 ..< VoiceSum.n {
            let m = one[i] / count
            s[i] = m
            s[VoiceSum.n + i] = log(max(two[i] / count - m * m, 0) + 0.02) / 2
        }
        let mid = pitch(0.5)
        s[2 * VoiceSum.n] = mid
        s[2 * VoiceSum.n + 1] = min(pitch(0.8) - pitch(0.2), 1)
        return VoicePrint(seconds: seconds, loud: Double(loud / count), pitch: Double(exp2(mid)), clear: Double(clear / count), shape: s)
    }
}

/// Listens along with the recogniser. All calls come on one serial queue.
final class VoiceEar {
    static let hop = 0.0125                          // a moment: 200 samples; it looks at 768 (48 ms)
    private static let step = 200, wide = 768, size = 1024, half = 512, order = vDSP_Length(10)
    private static let bands = 26, keep = 90.0
    private static let shortest = 32, longest = 250  // samples in one period: 500 ... 64 Hz

    // The same for every ear, worked out once.
    private static let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: wide, isHalfWindow: false)
    private static let mel: [Float] = {              // bands x bins, triangles from 180 to 4600 Hz
        func m(_ f: Double) -> Double { 1127 * log(1 + f / 700) }
        let lo = m(180), d = (m(4600) - lo) / Double(bands + 1)
        var t = [Float](repeating: 0, count: bands * half)
        for b in 0 ..< bands {
            for k in 1 ..< half {
                let x = (m(Double(k) * 16000 / Double(size)) - lo) / d - Double(b)
                t[b * half + k] = Float(max(0, 1 - abs(x - 1)))
            }
        }
        return t
    }()
    private static let cosines: [Float] = {          // cepstra x bands
        // (In small pieces: the compiler of Apple's command line tools gives up on the whole of it in one line.)
        let n = Double(bands), scale = (2 / n).squareRoot()
        var t: [Float] = []
        for c in 1 ... VoiceSum.n {
            for b in 0 ..< bands { let angle: Double = Double(c) * (Double(b) + 0.5) * Double.pi / n; t.append(Float(scale * cos(angle))) }
        }
        return t
    }()
    private static let low: [Float] = (0 ..< half).map { k in     // the pitch is looked for below 1.6 kHz
        let f = Float(k) * 16000 / Float(size)
        return f < 50 ? 0 : f < 1200 ? 1 : max(0, 1 - (f - 1200) / 800)
    }
    private static let fade: [Float] = {             // how much a window alone lowers the likeness at each distance
        let w = window, r0 = vDSP.sumOfSquares(w)
        return (0 ... longest + 1).map { l in vDSP.dot(w[0 ..< wide - l], w[l ..< wide]) / r0 }
    }()

    private let fft = vDSP_create_fftsetup(VoiceEar.order, FFTRadix(kFFTRadix2))
    private var past = [Float](repeating: 0, count: VoiceEar.wide), fresh = 0       // fresh: samples since the last moment
    private var buf = [Float](repeating: 0, count: VoiceEar.size)
    private var re = [Float](repeating: 0, count: VoiceEar.half), im = [Float](repeating: 0, count: VoiceEar.half)
    private var power = [Float](repeating: 0, count: VoiceEar.half), like = [Float](repeating: 0, count: VoiceEar.size)
    private var band = [Float](repeating: 0, count: VoiceEar.bands), noise: [Float] = [], cep = [Float](repeating: 0, count: VoiceSum.n)

    // The voiced moments of the last 90 s, oldest first. `gone` of them are too old and are thrown away now and then.
    private var times: [Double] = [], ceps: [Float] = [], pitches: [Float] = [], dbs: [Float] = []
    private var gone = 0
    private var levels: [Float] = []                 // of every voiced moment: how loud, dB, in the bands that are looked at
    private var ticks: [Double] = [], around: [Float] = []      // the same for all moments, voiced or not
    private var run: [(t: Double, db: Float, level: Float, pitch: Float, cep: [Float])] = []      // the voiced moments in a row, up to now

    deinit { if let fft { vDSP_destroy_fftsetup(fft) } }

    /// 25 ms of sound: 400 samples at 16 kHz. `at`: the second it begins at, on the recogniser's clock (which can start over at 0).
    func take(_ b: [Float], at: Double) {
        guard at.isFinite else { return }
        if let l = ticks.last {
            // The clock went back: what was heard from there on belongs to an older clock. Or it jumped: these sounds do not follow each other.
            if l >= at { cut(from: VoiceEar.lower(times, at)); let i = VoiceEar.lower(ticks, at); ticks.removeSubrange(i...); around.removeSubrange(i...) }
            if l >= at || at - l > 0.1 { run = []; fresh = 0; vDSP.clear(&past) }
        }
        var i = 0
        while i < b.count {
            let n = min(VoiceEar.step - fresh, b.count - i)
            past.withUnsafeMutableBufferPointer { p in
                let a = p.baseAddress!
                memmove(a, a + n, (p.count - n) * 4)
                b.withUnsafeBufferPointer { _ = memcpy(a + p.count - n, $0.baseAddress! + i, n * 4) }
            }
            i += n; fresh += n
            // Always 200 new samples for one moment, however long the blocks are.
            guard fresh == VoiceEar.step else { break }
            fresh = 0
            moment(at + (Double(i) - Double(VoiceEar.wide) / 2) / 16000)
        }
        while gone < times.count, times[gone] < at - VoiceEar.keep { gone += 1 }
        if gone > 2000 { cut(before: gone) }
        if let f = ticks.first, f < at - VoiceEar.keep - 20 { let i = VoiceEar.lower(ticks, at - VoiceEar.keep); ticks.removeSubrange(..<i); around.removeSubrange(..<i) }
    }

    func reset() {
        cut(from: 0); noise = []; run = []; ticks = []; around = []; fresh = 0
        vDSP.clear(&past)
    }

    private func cut(from i: Int) {
        times.removeSubrange(i...); pitches.removeSubrange(i...); dbs.removeSubrange(i...); levels.removeSubrange(i...); ceps.removeSubrange((i * VoiceSum.n)...)
        gone = min(gone, i)
    }
    private func cut(before i: Int) {
        times.removeSubrange(..<i); pitches.removeSubrange(..<i); dbs.removeSubrange(..<i); levels.removeSubrange(..<i); ceps.removeSubrange(..<(i * VoiceSum.n))
        gone = 0
    }
    /// The first moment at or after t.
    private static func lower(_ times: [Double], _ t: Double) -> Int {
        var a = 0, b = times.count
        while a < b { let m = (a + b) / 2; if times[m] < t { a = m + 1 } else { b = m } }
        return a
    }

    /// Looks at the last 48 ms, whose middle is at `t`.
    private func moment(_ t: Double) {
        guard let fft else { return }
        let half = VoiceEar.half, hn = vDSP_Length(half)
        // Without the steady part, which some microphones have: it would look like a low hum.
        var whole: Float = 0, middle: Float = 0
        vDSP_meanv(past, 1, &middle, vDSP_Length(VoiceEar.wide)); middle = -middle
        vDSP_vsadd(past, 1, &middle, &buf, 1, vDSP_Length(VoiceEar.wide))
        vDSP_svesq(buf, 1, &whole, vDSP_Length(VoiceEar.wide))
        vDSP_vmul(buf, 1, VoiceEar.window, 1, &buf, 1, vDSP_Length(VoiceEar.wide))
        guard whole < 1e6 else { vDSP.clear(&past); run = []; return }       // broken sound
        let db = 10 * log10(whole / Float(VoiceEar.wide) + 1e-12)
        re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { m in
            var z = DSPSplitComplex(realp: r.baseAddress!, imagp: m.baseAddress!)
            buf.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &z, 1, hn) }
            vDSP_fft_zrip(fft, &z, 1, VoiceEar.order, FFTDirection(FFT_FORWARD))
            z.realp[0] = 0; z.imagp[0] = 0                                  // no steady part
            vDSP_zvmags(&z, 1, &power, 1, hn)
            // Back again from the power: how much the sound is like itself a little later.
            vDSP_vmul(power, 1, VoiceEar.low, 1, z.realp, 1, hn)
            vDSP_vclr(z.imagp, 1, hn)
            vDSP_fft_zrip(fft, &z, 1, VoiceEar.order, FFTDirection(FFT_INVERSE))
            like.withUnsafeMutableBytes { vDSP_ztoc(&z, 1, $0.bindMemory(to: DSPComplex.self).baseAddress!, 2, hn) }
        } }
        vDSP_mmul(VoiceEar.mel, 1, power, 1, &band, 1, vDSP_Length(VoiceEar.bands), 1, hn)
        if noise.isEmpty { noise = band.map { $0 * 0.5 } }

        // The pitch: the first distance that is nearly as good as the best one.
        var best: Float = 0, at = 0
        if like[0] > 0 {
            let a = VoiceEar.shortest, b = VoiceEar.longest
            @inline(__always) func r(_ l: Int) -> Float { like[l] / like[0] / VoiceEar.fade[l] }
            var before = r(a - 1), now = r(a)
            for l in a ... b {
                let next = r(l + 1)
                if now > before, now >= next, now > best + (at == 0 ? 0 : 0.03 + 0.05 * log2(Float(l) / Float(at))) { best = now; at = l }
                before = now; now = next
            }
        }
        var over: Float = 0, under: Float = 0
        vDSP_sve(band, 1, &over, vDSP_Length(VoiceEar.bands)); vDSP_sve(noise, 1, &under, vDSP_Length(VoiceEar.bands))
        let level = 10 * log10(over + 1e-9)
        ticks.append(t); around.append(level)
        let voiced = at > 0 && best > 0.55 && db > -66 && over > under * 5
        // The noise of the room: falls fast, rises slowly, and hardly at all while someone speaks.
        for i in 0 ..< VoiceEar.bands {
            noise[i] = band[i] < noise[i] ? noise[i] * 0.8 + band[i] * 0.2 : min(band[i], noise[i] * (voiced ? 1.0005 : 1.015) + 1e-9)
        }
        guard voiced else { run = []; return }
        var top: Float = 0
        vDSP_maxv(band, 1, &top, vDSP_Length(VoiceEar.bands))
        for i in 0 ..< VoiceEar.bands { band[i] = log(max(band[i] - noise[i], band[i] * 0.3) + top * 2e-4) }
        vDSP_mmul(VoiceEar.cosines, 1, band, 1, &cep, 1, vDSP_Length(VoiceSum.n), 1, vDSP_Length(VoiceEar.bands))
        // Between two samples: the top of the curve through three points.
        let l = like[at - 1] / VoiceEar.fade[at - 1], m = like[at] / VoiceEar.fade[at], h = like[at + 1] / VoiceEar.fade[at + 1]
        let bend = l - 2 * m + h, shift = bend < 0 ? min(max((l - h) / (2 * bend), -0.5), 0.5) : 0
        let p = log2(16000 / (Float(at) + shift))
        // A voice glides. In a whisper or in noise a pitch may be found too, but it jumps about: such moments do not count.
        if let l = run.last, abs(p - l.pitch) > 0.1 { run = [] }
        run.append((t, db, level, p, cep))
        guard run.count >= 4 else { return }
        for m in run.count == 4 ? run[...] : run.suffix(1) {
            times.append(m.t); dbs.append(m.db); levels.append(m.level); pitches.append(m.pitch); ceps.append(contentsOf: m.cep)
        }
        if run.count > 8 { run.removeFirst(3) }
    }

    /// What is heard between the words from a second before to a second after: the level that a tenth of the moments stay under.
    private func quiet(_ from: Double, _ to: Double) -> Float {
        let a = VoiceEar.lower(ticks, from - 1), b = VoiceEar.lower(ticks, to + 1)
        guard b > a else { return -90 }
        var x = Array(around[a ..< b])
        vDSP.sort(&x, sortOrder: .ascending)
        return x[x.count / 10]
    }

    func sum(_ from: Double, _ to: Double) -> VoiceSum {
        var s = VoiceSum()
        guard from < to else { return s }
        ceps.withUnsafeBufferPointer { c in
            var i = max(VoiceEar.lower(times, from), gone), until = -Double.infinity, low: Float = 0
            while i < times.count, times[i] < to {
                if times[i] >= until { until = min(times[i] + 1, to); low = quiet(times[i], until) }
                s.add(c.baseAddress! + i * VoiceSum.n, pitch: pitches[i], db: dbs[i], clear: levels[i] - low)
                i += 1
            }
        }
        return s
    }

    /// What was heard between two moments; nil when there was too little voice in it. Kept for the last 90 s.
    func voice(_ from: Double, _ to: Double) -> VoicePrint? {
        let s = sum(from, to)
        return s.seconds < 0.25 ? nil : s.print
    }

    /// How many seconds of voice there were from this moment on.
    func voiced(since t: Double) -> Double { Double(times.count - max(VoiceEar.lower(times, t), gone)) * VoiceEar.hop }

    /// How much better two voices must explain the words than one before it is believed (natural logarithm): at all, more for
    /// each change of voice, and for a third voice.
    static var sure: (two: Double, change: Double, third: Double) = (5, 2, 8)
    static var few = 10.0

    /// For each word (its times) the number of the voice it was said in: 0 for the first one, 1 for another ... One voice: all 0.
    /// Never decided word by word: every run of words is weighed against all the others together. Similar voices count as one.
    func voices(_ words: [(from: Double, to: Double)]) -> [Int] {
        // Words with hardly any voice in them go with the one before.
        var parts: [VoiceSum] = [], of: [Int] = []
        for w in words {
            let s = sum(w.from, w.to)
            if s.count >= 6 || parts.isEmpty { parts.append(s) } else { parts[parts.count - 1] += s }
            of.append(parts.count - 1)
        }
        // Every run of words is tried, so a long text is looked at in groups of two or three words: it stays quick.
        if parts.count > 48 {
            let k = (parts.count + 47) / 48
            parts = stride(from: 0, to: parts.count, by: k).map { i in
                parts[i ..< min(i + k, parts.count)].reduce(into: VoiceSum()) { $0 += $1 }
            }
            of = of.map { $0 / k }
        }
        let n = parts.count
        guard n > 1 else { return [Int](repeating: 0, count: words.count) }

        func apart(_ x: VoiceSum, _ y: VoiceSum) -> Double {
            guard x.seconds >= 0.2, y.seconds >= 0.2, let p = x.print, let q = y.print else { return -.infinity }
            let s = VoiceScale.talk
            // One short word alone can sound like someone else (the last one of a sentence is low and long): it has to be clearer.
            let few = max(0, 1 - min(p.seconds, q.seconds) / 0.7) * VoiceEar.few
            return -s.same(s.place(p), p.seconds, s.place(q), q.seconds, fog: VoiceScale.fog(p.clear), VoiceScale.fog(q.clear)) - few
        }
        func groups(_ w: [Int]) -> [VoiceSum] {
            var g = [VoiceSum](repeating: VoiceSum(), count: 3)
            for i in 0 ..< n { g[w[i]] += parts[i] }
            return g
        }
        func changes(_ w: [Int]) -> Double { zip(w, w.dropFirst()).reduce(0) { $0 + ($1.0 == $1.1 ? 0 : 1) } }

        // Two voices: give the run of words to the other voice for which that helps most, as long as it helps.
        var who = [Int](repeating: 0, count: n), best = 0.0
        for round in 0 ..< 6 {
            var next: ClosedRange<Int>?
            let base = groups(who), now = changes(who)
            for i in 0 ..< n {
                var g = base
                for j in i ..< n {
                    g[who[j]] -= parts[j]; g[1 - who[j]] += parts[j]
                    // Only the two ends of the run can become a change or stop being one.
                    let ends = (i == 0 ? 0 : who[i] == who[i - 1] ? 1.0 : -1) + (j == n - 1 ? 0 : who[j] == who[j + 1] ? 1.0 : -1)
                    let v = apart(g[0], g[1]) - VoiceEar.sure.two - VoiceEar.sure.change * (now + ends)
                    if v > best + (round == 0 ? 0 : 1) { best = v; next = i ... j }
                }
            }
            guard let next else { break }
            for j in next { who[j] = 1 - who[j] }
        }
        guard best > 0 else { return [Int](repeating: 0, count: words.count) }
        // A third one: a run that is like neither.
        var third: [Int]?, top = 0.0
        let base = groups(who), before = changes(who)
        for i in 0 ..< n {
            var w = who, g = base
            for j in i ..< n {
                guard who[j] == who[i] else { break }
                w[j] = 2
                g[who[j]] -= parts[j]; g[2] += parts[j]
                let v = min(apart(g[2], g[0]), apart(g[2], g[1]), apart(g[0], g[1])) - VoiceEar.sure.third - VoiceEar.sure.change * (changes(w) - before)
                if v > top { top = v; third = w }
            }
        }
        if let third { who = third }
        var names: [Int: Int] = [:]
        for w in who where names[w] == nil { names[w] = names.count }
        return of.map { names[who[$0]] ?? 0 }
    }
}

/// How far apart voices are, worked out on many of them: the directions in which voices differ more than one voice does from
/// sentence to sentence, place to place and mood to mood. After `turn` one voice has a spread of about 1 in each of them.
struct VoiceScale {
    let uses: [Int], dims: Int
    let still: [Double], short: [Double], apart: [Double]      // spread of one voice; more of it for each 1/second; spread of all voices
    let zero: [Double], turn: [Double]

    func place(_ p: VoicePrint) -> [Double] {
        (0 ..< dims).map { k in
            var s = -zero[k]
            for (i, u) in uses.enumerated() { s += turn[k * uses.count + i] * Double(p.shape[u]) }
            return s
        }
    }
    func spread(_ k: Int, _ seconds: Double) -> Double { still[k] + short[k] / max(seconds, 0.1) }

    /// How much likelier it is (natural logarithm) that y comes from a voice known by its middle and how sure that is, than from any voice.
    func llr(_ y: [Double], _ seconds: Double, middle: [Double], doubt: [Double], wide: [Double]? = nil) -> Double {
        var s = 0.0
        for k in 0 ..< dims {
            let w = spread(k, seconds) * (wide?[k] ?? 1)
            let v = doubt[k] + w, u = apart[k] + w, d = y[k] - middle[k]
            // Long tails: one odd direction (a bad line, a cold) does not decide alone.
            s += VoiceScale.tail(d * d / v) - VoiceScale.tail(y[k] * y[k] / u) + 0.5 * log(u / v)
        }
        return s
    }
    static var nu = 8.0
    private static func tail(_ q: Double) -> Double { -0.5 * (nu + 1) * log(1 + q / nu) }

    /// Other sounds in the same moments (music, a television, a vacuum cleaner) change how a voice looks: the less it stands above
    /// them, the more room it is given. 1: clear.
    static func fog(_ clear: Double) -> Double { let x = max(0, clean - clear) / 6; return 1 + murk * x * x }
    static let clean = 15.0, murk = 1.5

    func same(_ x: [Double], _ sx: Double, _ y: [Double], _ sy: Double, fog fx: Double = 1, _ fy: Double = 1) -> Double {
        var m = x, p = x
        for k in 0 ..< dims { let w = spread(k, sx) * fx, q = 1 / apart[k] + 1 / w; m[k] = x[k] / w / q; p[k] = 1 / q }
        return llr(y, sy, middle: m, doubt: p, wide: [Double](repeating: fy, count: dims))
    }
}

/// Who the person is: learned from what was surely said by them.
struct VoiceMemory {
    private var known: [(x: [Double], sec: Double, fog: Double)] = []

    // lean: higher = later called another. steep: 0.8 is reached when another voice explains it e^(8.5 + lean) times better;
    // near: 0.3 when the known one does so e^(3.4 - lean) times better.
    // day: how much one voice differs from day to day. least: sentences needed to be sure. dim: dB above the rest that a sentence must have to be
    // learned. late: how many of the last sentences also count by themselves.
    static var lean = 0.0, steep = 0.163, near = 0.25, day = 1.0, least = 3, dim = 8.0, late = 8

    /// Only from clear speech: what has music or a television in it would teach those.
    mutating func learn(_ p: VoicePrint) {
        guard p.seconds >= 0.5, p.clear >= VoiceMemory.dim, p.shape.allSatisfy(\.isFinite) else { return }
        known.append((VoiceScale.memory.place(p), p.seconds, VoiceScale.fog(p.clear)))
        if known.count > 40 { known.removeFirst() }
    }

    /// Whether this is someone else: 0 the same voice ... 0.5 cannot tell ... 1 surely another. nil: not enough is known yet.
    /// After one or two sentences never "surely": they may have been bad ones, or somebody else's.
    func other(_ p: VoicePrint) -> Double? {
        guard let l = llr(p) else { return nil }
        let v = 1 / (1 + exp((l + VoiceMemory.lean > 0 ? VoiceMemory.near : VoiceMemory.steep) * (l + VoiceMemory.lean)))
        return known.count < VoiceMemory.least ? min(v, 0.5 + 0.1 * Double(known.count)) : v
    }
    func llr(_ p: VoicePrint) -> Double? {
        guard !known.isEmpty, p.clear.isFinite, p.shape.allSatisfy(\.isFinite) else { return nil }
        let y = VoiceScale.memory.place(p), all = llr(y, p, known[...])
        // If the person sounds different from before (or somebody else was learned at first), the last few sentences know better.
        return known.count > VoiceMemory.late ? max(all, llr(y, p, known.suffix(VoiceMemory.late))) : all
    }
    private func llr(_ y: [Double], _ p: VoicePrint, _ known: ArraySlice<(x: [Double], sec: Double, fog: Double)>) -> Double {
        let s = VoiceScale.memory, fog = VoiceScale.fog(p.clear)
        var m = y, d = y, wide = y
        for k in 0 ..< s.dims {
            var a = 1 / s.apart[k], b = 0.0
            for x in known { let w = 1 / (s.spread(k, x.sec) * x.fog); a += w; b += w * x.x[k] }
            // Sentences of one day are alike in more than the voice: many of them do not make it surer than a few different ones would.
            m[k] = b / a; d[k] = max(1 / a, VoiceMemory.day * s.still[k])
            // Someone whose voice moves more than most is given more room; never less than usual.
            var own = 0.0
            for x in known { let e = x.x[k] - m[k]; own += e * e / (s.spread(k, x.sec) * x.fog) }
            wide[k] = fog * max(1, (own + 8) / (Double(known.count - 1) + 8))
        }
        return s.llr(y, p.seconds, middle: m, doubt: d, wide: wide)
    }
}

// Worked out by check/scale.swift from about 380 voices of other languages (128 speakers, each also made higher and lower). In half of
// their sentences the person is excited, tired, loud or breathy, near another microphone, or in another room. `memory` is for a person
// over days, `talk` for one conversation.
extension VoiceScale {
    static let memory = VoiceScale(
        uses: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33], dims: 16,
        still: [0.524, 0.583, 0.338, 0.342, 0.434, 0.432, 0.504, 0.376, 0.242, 0.426, 0.584, 0.349, 0.273, 0.23, 0.397, 0.19],
        short: [0.641, 0.655, 0.903, 0.933, 0.761, 0.771, 0.727, 0.807, 0.983, 0.824, 0.619, 0.96, 0.94, 1.03, 0.854, 1],
        apart: [9.67, 4, 2.5, 2.13, 1.97, 1.71, 1.4, 1.2, 1.11, 1.03, 0.953, 0.894, 0.851, 0.806, 0.703, 0.647],
        zero: [-27.3, 2.65, -10.3, -6.37, 4.98, -1.65, -3.82, -0.22, 0.987, 0.925, 5.71, -6.41, 4.47, 6.42, -8.34, -7.34],
        turn: [
            -0.0441, -0.419, 0.493, 0.000238, 0.0654, 0.0458, -0.0159, 0.96, -0.338, -0.14, -0.0589, 0.165, -0.163, 0.36, -0.502, 0.265, 0.935, -2.12, 0.967, 0.21, 0.18, -0.625, 0.681, 0.704, 0.438, 0.265, 0.027, -0.284, 0.274, -0.266, -0.192, -0.639, -3.63, 0.0155,
            -0.0492, 0.0397, 0.0106, -0.0591, 0.053, -0.336, 0.433, 0.618, -2.39, 2.2, -1.57, 1.06, -0.164, 0.142, -0.361, -0.0194, -0.0488, 0.395, 0.156, -0.0727, 0.0224, -1.21, 0.844, -0.189, 0.0307, 0.194, -0.262, 0.173, -0.0241, -0.191, 0.193, 0.0861, 0.404, -0.201,
            0.135, -0.335, 0.176, 0.402, -0.43, 0.324, -0.482, -0.543, -0.0846, 1.05, 0.697, -1.77, 1.36, -0.639, 0.272, -0.114, 0.509, 1.55, -3.26, 1.45, -1.11, -0.0122, -0.566, 0.703, 0.447, 0.27, 0.311, 0.337, 0.587, 0.31, 0.0624, 0.0484, -1.24, -2.36,
            -0.281, 0.407, -0.108, 0.132, -0.211, -1.3, -0.387, 0.259, 0.0309, 0.0772, 1.37, -0.989, 0.406, -0.883, 0.852, -0.341, -2.13, 1.18, 1.46, -1.41, 0.623, 0.0406, 1.24, 0.878, 0.276, -0.401, 0.354, -0.0765, -0.0737, -0.288, -0.252, -0.438, -0.632, -0.339,
            -0.205, 0.0932, -0.0936, 0.0221, -1.37, 1.3, -1.99, 2.43, -0.833, 0.0695, -0.379, -0.219, -0.0413, 0.398, 0.0426, -0.315, 0.367, 0.796, 0.213, -0.171, 0.579, -0.0119, -0.104, 0.0273, -0.71, -0.167, -0.452, -0.0792, 0.129, 0.238, -0.544, 0.551, 0.826, 0.37,
            0.0136, 0.0772, 0.117, 0.167, -1.61, -0.383, 0.85, 0.044, 0.996, 0.00489, -1.18, 1.2, -0.675, 0.453, -0.656, 0.37, -0.0442, -0.00388, -0.657, 0.652, -0.335, 0.571, 1.06, -0.0539, 0.157, 0.0769, -0.733, -0.192, 0.369, -0.119, -0.286, -0.0991, -0.158, -1.25,
            -0.0797, 0.16, -0.0751, -0.715, -0.398, -0.0668, 1.32, -0.181, 0.548, 0.0393, 0.465, -2.17, 1.75, -0.993, 1.24, -0.817, 0.381, -0.486, 0.229, 0.586, 0.675, -0.894, -0.586, -0.5, -0.335, -0.367, -0.297, 0.0845, 0.27, -0.149, -0.287, 0.296, -0.636, 2.99,
            0.103, -0.393, 0.0998, -0.377, 0.578, -1.14, 0.917, 1.47, -0.178, -0.318, 0.82, -0.386, -1.09, 1.17, -0.585, 0.374, 0.562, 0.373, -0.379, 0.0579, -0.78, 0.283, -1.23, 0.0936, 0.225, -0.566, -0.181, 0.264, 0.271, 0.000658, 0.245, -0.092, -0.0324, -0.888,
            -0.11, -0.134, -0.428, 1.29, -0.344, -0.345, 0.31, 0.184, 0.209, -0.0488, -0.536, 0.34, -0.365, -0.771, 1.5, -0.943, 0.291, 0.868, 0.703, -0.159, 1.03, -1.31, -1.14, -0.32, 0.835, -0.747, 0.621, -0.0128, -0.0892, -0.695, 0.365, -0.612, 0.0515, 1.91,
            0.174, 0.0132, 0.0062, -0.148, 0.615, -0.312, 0.25, 0.82, 0.188, -0.879, -0.375, 0.259, 1.05, -3.18, 4.18, -1.87, 0.138, -1.58, -0.557, 0.121, -0.2, 0.744, 0.63, 0.313, 0.219, 0.123, -0.0537, -0.334, 0.415, 0.0309, 0.0125, 0.313, 0.256, -2.86,
            0.0725, -0.352, 0.823, -0.477, 0.202, -0.504, 0.237, -0.294, 0.418, -0.864, -0.631, 0.357, 0.472, -0.507, 1.03, -1.01, -1.06, -0.0184, 0.418, -0.127, -0.141, -1.27, 0.318, 0.559, 1.06, 0.358, -0.0542, -0.068, 0.88, 0.274, -0.223, -0.154, 0.716, 1.9,
            -0.301, 0.0802, -0.344, -0.358, -0.356, 0.997, 0.89, -0.424, -0.457, -0.62, 0.139, 0.321, 0.571, -0.367, -0.427, 0.147, -0.49, 1.28, 1.48, -2.35, 0.944, -0.535, 0.0902, 1.54, 0.86, -0.45, -0.231, -0.317, 0.255, 0.402, -0.351, -0.232, -0.395, -3.69,
            0.235, -0.0851, 0.517, 0.346, -0.624, -0.117, 1.11, -0.363, -1.34, -1.01, 2.25, 0.367, -0.664, -0.699, 0.975, -0.0478, 1.05, -0.602, 0.262, -0.929, -0.826, 0.031, 0.062, -0.576, -0.244, -0.503, 0.547, -0.172, 0.294, -0.328, 0.25, 0.927, 0.269, 0.56,
            0.417, -0.146, -0.102, 0.29, -0.285, -0.759, 0.302, 0.0951, -0.17, -0.238, -0.5, -0.763, 2.1, 0.418, -2.01, 0.902, 1.51, -2.57, 1.24, -0.433, -0.0552, 0.259, -0.69, 0.599, 0.724, -0.0969, 0.977, 0.199, 0.583, 0.0467, 0.77, -0.598, 0.664, -1.01,
            -0.126, 0.397, -0.583, 0.3, -0.234, 0.242, 0.332, 0.48, -0.732, -0.977, 0.327, 0.0713, -0.662, 1.01, -0.614, -0.0187, -1.12, -0.0402, -1.01, 1.56, -0.941, 0.891, 2.7, -0.556, -0.837, 1.48, 0.233, 0.275, 0.225, 0.364, 0.609, -0.53, -0.795, 0.4,
            -0.023, -0.025, -0.183, -0.378, 0.0146, -0.345, -0.326, -0.369, 0.244, -0.702, 0.132, 0.7, -0.354, -0.701, 0.541, -0.107, 2.21, 1.32, -1.09, 0.00867, -1.96, -2.96, 0.641, -0.957, -0.298, -0.578, 0.541, -0.154, 0.754, -0.359, 0.613, -0.571, -1.03, -0.562])

    static let talk = VoiceScale(
        uses: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 32], dims: 12,
        still: [0.241, 0.226, 0.208, 0.23, 0.215, 0.236, 0.103, 0.163, 0.319, 0.288, 0.248, 0.266],
        short: [0.43, 0.406, 0.42, 0.395, 0.416, 0.409, 0.484, 0.447, 0.349, 0.364, 0.392, 0.375],
        apart: [6.87, 2.8, 1.89, 1.44, 1.22, 1.11, 0.953, 0.89, 0.823, 0.686, 0.608, 0.512],
        zero: [35.1, -3.65, 0.669, 5.24, -14.8, -8.4, -6.98, 0.202, -0.879, -4.46, 2.39, 3.5],
        turn: [
            0.062, 0.204, -0.386, 0.166, -0.3, -0.0658, 0.0795, -0.543, 0.254, -0.0953, 0.087, 0.201, 0.0745, -0.203, 0.0573, -0.00945, 4.7,
            0.0367, 0.0674, -0.00255, 0.104, -0.107, 0.0349, 0.173, -0.663, 2.02, -2.05, 1.42, -1.13, 0.471, -0.212, 0.133, -0.0713, -0.583,
            0.0388, -0.317, 0.471, -0.819, 1.66, -1.54, 1.56, -1.36, 0.691, -0.317, 0.212, 0.333, -0.225, -0.165, 0.17, 0.109, -0.0191,
            0.303, 0.0625, 0.0727, 0.327, 0.06, 0.803, 0.31, 0.17, 0.1, -0.31, -1.36, 1.8, -1.79, 2.06, -1.66, 0.85, 0.295,
            -0.485, 0.583, -0.948, 0.854, -0.299, -0.138, 0.66, -0.955, 0.224, 0.297, -0.454, 0.557, -0.0221, -0.37, 0.301, -0.242, -1.52,
            -0.819, -0.328, -0.502, -0.208, -0.0703, 0.396, -0.482, 0.506, -0.355, -0.393, -0.299, 0.367, -0.254, 0.604, -0.834, 0.045, 0.0298,
            -0.167, 0.132, -0.0237, -0.395, -1.12, -0.718, 0.596, 0.483, 0.554, -0.0774, -0.777, 0.722, -0.617, 0.771, -0.607, 0.12, -0.679,
            0.0685, -0.515, 0.28, 0.402, -0.455, -0.0993, -0.434, -1.03, 0.808, 0.497, -1, 0.235, 0.463, -0.756, 0.49, -0.525, 0.0955,
            0.0542, -0.084, 0.109, -0.278, -0.111, 0.648, 0.882, 0.0821, 0.715, 0.796, -0.29, -1.14, 0.808, -0.565, 0.511, -0.239, -0.214,
            -0.088, -0.136, -0.0582, 0.0789, -0.45, 0.269, -0.301, -0.848, -0.202, 0.963, 1.05, -0.183, -0.32, 1.72, -2.8, 1.68, -0.422,
            0.0162, -0.0905, 0.102, 0.558, 0.333, -0.613, -0.622, 1.15, 0.469, 0.635, -0.00813, 0.269, -0.776, 0.488, -0.207, 0.0291, 0.241,
            0.214, -0.191, -0.109, 0.45, 0.092, -0.811, 0.981, 0.0623, -0.486, -0.383, 0.205, -1.19, 0.726, 0.665, -1.57, 0.436, 0.333])
}
