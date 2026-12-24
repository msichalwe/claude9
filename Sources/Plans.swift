import Foundation

// The schedule: when something is to happen (`Rhythm`), what (`Plan`), the list that outlives Claude9 (`PlanBook`), and
// how people say it (`PlanWords`). No AI in here, and nothing that runs by itself: see "wiring" at the end.

// MARK: - days as people count them

/// Days and minutes of the local clock. Only the time zone is taken from the calendar: with a Buddhist or a Japanese
/// calendar the months are the same ones. Days are numbered from 1 January 1970.
struct PlanClock {
    let zone: TimeZone, first: Int          // the day a week begins with, 1 = Sunday
    init(_ c: Calendar) { zone = c.timeZone; first = c.firstWeekday }
    private init(zone: TimeZone, first: Int) { self.zone = zone; self.first = first }

    private func ahead(_ t: Double) -> Double { Double(zone.secondsFromGMT(for: Date(timeIntervalSince1970: t))) }
    /// Seconds on the local clock since 1970.
    func local(_ d: Date) -> Double { let t = min(max(d.timeIntervalSince1970, -1e11), 1e11); return t + ahead(t) }
    func day(_ d: Date) -> Int { Int((local(d) / 86_400).rounded(.down)) }
    func minute(_ d: Date) -> Int { Int((local(d) / 60).rounded(.down)) - day(d) * 1440 }
    /// The moments at which the clock shows this: one, or two when it is put back. A time that the clock leaves out when it
    /// is put forward comes as much later as was left out: 2:30 is 3:30 on that day.
    func moments(_ day: Int, _ minute: Int) -> [Date] {
        let l = Double(day) * 86_400 + Double(minute) * 60, a = ahead(l - 100_000), b = ahead(l + 100_000)
        let x = l - a, y = l - b
        var out: [Double] = []
        if ahead(x) == a { out.append(x) }
        if y != x, ahead(y) == b { out.append(y) }
        if out.isEmpty { out = [x] }
        return out.sorted().map { Date(timeIntervalSince1970: $0) }
    }
    func date(_ day: Int, _ minute: Int) -> Date { moments(day, minute)[0] }
    /// The same place on the clock here as `d` has in another time zone.
    func moved(_ d: Date, from id: String?) -> Date {
        guard let id, let z = TimeZone(identifier: id), z != zone, abs(d.timeIntervalSince1970) < 1e11 else { return d }
        let s = PlanClock(zone: z, first: first).local(d), day = (s / 86_400).rounded(.down), min = ((s - day * 86_400) / 60).rounded(.down)
        return date(Int(day), Int(min)).addingTimeInterval(s - day * 86_400 - min * 60)
    }
    /// 0 … : the week that a day belongs to.
    func week(_ day: Int) -> Int { Int((Double(day - (first + 2) % 7 + 7) / 7).rounded(.down)) }

    static func weekday(_ day: Int) -> Int { ((day % 7 + 7) % 7 + 4) % 7 + 1 }
    static func day(_ y: Int, _ m: Int, _ d: Int) -> Int {
        let a = m > 2 ? y : y - 1, era = (a >= 0 ? a : a - 399) / 400, yoe = a - era * 400
        let doy = (153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + d - 1
        return era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
    }
    static func parts(_ day: Int) -> (y: Int, m: Int, d: Int) {
        let z = day + 719_468, era = (z >= 0 ? z : z - 146_096) / 146_097, doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365, doy = doe - (365 * yoe + yoe / 4 - yoe / 100), mp = (5 * doy + 2) / 153
        let m = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, doy - (153 * mp + 2) / 5 + 1)
    }
    static func length(_ y: Int, _ m: Int) -> Int { m == 2 ? (y % 4 == 0 && y % 100 != 0 || y % 400 == 0 ? 29 : 28) : [4, 6, 9, 11].contains(m) ? 30 : 31 }
    /// 1 January 2001, a Monday: what is counted from when nothing else is said. So “every 3 months” is January, April …
    static let zero = day(2001, 1, 1)
}

// MARK: - when

/// When something is to happen: a moment, a rhythm, or something that happens on this Mac.
struct Rhythm: Codable, Equatable {
    enum Unit: String, Codable { case once, minutes, hours, days, weeks, months, event }
    var unit: Unit
    var every = 1                  // every 2 weeks: 2
    var weekdays: [Int] = []       // 1 = Sunday … 7 = Saturday, sorted. weeks: on these. Everything else: only on these
    var monthDays: [Int] = []      // months: 1…31, -1 = the last day. A day that a month does not have falls on its last day
    var times: [Int] = []          // minutes after midnight, sorted
    var between: [Int]? = nil      // minutes and hours: only from … to, the end included. 22:00 to 6:00 goes over midnight
    var start: Date? = nil         // once: the moment. Otherwise: not before it, and what “every 2 weeks” counts from
    var end: Date? = nil           // not after it
    var event: Event? = nil
    /// Where `start` and `end` were said as a time on the clock: “tomorrow at 8” is 8 o’clock wherever the person is by then.
    /// nil: they are exact moments (“in 20 minutes”).
    var zone: String? = nil

    /// Nothing comes more often than every five minutes: each time costs some of the person's Claude plan.
    var eased: Rhythm { var r = self; if unit == .minutes { r.every = max(every, 5) }; return r }

    struct Event: Codable, Equatable {
        enum Kind: String, Codable { case opens, quits, file, back, power, battery, display }
        var kind: Kind
        /// opens, quits: an app’s name. file: a pattern like ~/Downloads/*.pdf. back: “day” is the first time that day.
        /// power, display: “” connected, “off” disconnected. battery: at how many percent or less, “20”.
        var what = ""
    }

    init(unit: Unit, every: Int = 1, weekdays: [Int] = [], monthDays: [Int] = [], times: [Int] = [], between: [Int]? = nil, start: Date? = nil, end: Date? = nil, event: Event? = nil, zone: String? = nil) {
        self.unit = unit; self.every = every; self.weekdays = weekdays; self.monthDays = monthDays; self.times = times
        self.between = between; self.start = start; self.end = end; self.event = event; self.zone = zone
    }
    /// What an older or a newer Claude9 has not written is as if it had not been said.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        unit = try c.decode(Unit.self, forKey: .unit)
        every = try c.decodeIfPresent(Int.self, forKey: .every) ?? 1
        weekdays = try c.decodeIfPresent([Int].self, forKey: .weekdays) ?? []; monthDays = try c.decodeIfPresent([Int].self, forKey: .monthDays) ?? []
        times = try c.decodeIfPresent([Int].self, forKey: .times) ?? []; between = try c.decodeIfPresent([Int].self, forKey: .between)
        start = try c.decodeIfPresent(Date.self, forKey: .start); end = try c.decodeIfPresent(Date.self, forKey: .end)
        event = try c.decodeIfPresent(Event.self, forKey: .event); zone = try c.decodeIfPresent(String.self, forKey: .zone)
    }

    /// The first time after `d`. nil: never again, or an event.
    func next(after d: Date, in c: Calendar = .current) -> Date? {
        let k = PlanClock(c), from = start.map { k.moved($0, from: zone) }
        guard let x = coming(d, from, k) else { return nil }
        if let end, x > k.moved(end, from: zone) { return nil }
        return x
    }

    private func coming(_ d: Date, _ from: Date?, _ k: PlanClock) -> Date? {
        let n = min(max(every, 1), 100_000), days = Set(weekdays)
        /// What comes next has to be later than this.
        let low = from.map { max(d, $0.addingTimeInterval(-0.001)) } ?? d
        let today = k.day(low), anchor = from.map(k.day) ?? PlanClock.zero
        let clock = times.isEmpty ? [540] : times.map { min(max($0, 0), 1439) }
        func on(_ day: Int) -> Date? { clock.map { k.date(day, $0) }.filter { $0 > low }.min() }

        switch unit {
        case .event: return nil
        case .once: return from.flatMap { $0 > d ? $0 : nil }

        case .minutes, .hours:
            let step = n * (unit == .hours ? 60 : 1)
            if between == nil, from != nil || step >= 1440 {
                // So many minutes after each other, whatever the clock does in between.
                let zero = from ?? k.date(PlanClock.zero, 0), secs = Double(step) * 60
                func at(_ low: Date) -> Date { low < zero ? zero : zero.addingTimeInterval(((low.timeIntervalSince(zero) / secs).rounded(.down) + 1) * secs) }
                var x = at(low)
                for _ in 0..<400 {
                    let day = k.day(x)
                    if days.isEmpty || days.contains(PlanClock.weekday(day)) { return x }
                    x = at(k.date(day + 1, 0).addingTimeInterval(-0.001))
                }
                return nil
            }
            // On the clock, from the beginning of each day or of the hours that were named.
            let a = min(max(between?.first ?? 0, 0), 1439)
            var b = between == nil ? 1439 : min(max(between?.last ?? 1439, 0), 1439)
            if b < a { b += 1440 }
            for day in today - 1...today + 9 where days.isEmpty || days.contains(PlanClock.weekday(day)) {
                // (Nothing long past is looked at: two hours of room for a clock that is put back.)
                let gone = (k.local(low) - Double(day) * 86_400) / 60 - 180
                var m = a + max(0, Int((gone - Double(a)) / Double(step))) * step, best: Date?
                while m <= b {
                    // Hours that the clock shows twice: what comes every hour or more often does so in both of them.
                    let all = k.moments(day + m / 1440, m % 1440), hit = (step <= 60 ? all : [all[0]]).first { $0 > low }
                    if let hit, best.map({ hit < $0 }) ?? true { best = hit }
                    if let best, k.date(day + m / 1440, m % 1440).timeIntervalSince(best) > 10_800 { break }
                    m += step
                }
                if let best { return best }
            }
            return nil

        case .days:
            var day = today
            if n > 1 { let off = ((day - anchor) % n + n) % n; if off > 0 { day += n - off } }
            for _ in 0..<16 {
                if days.isEmpty || days.contains(PlanClock.weekday(day)), let x = on(day) { return x }
                day += n
            }
            return nil

        case .weeks:
            let on7 = days.isEmpty ? [PlanClock.weekday(anchor)] : days
            for day in today...today + n * 7 + 14 where on7.contains(PlanClock.weekday(day)) && (k.week(day) - k.week(anchor)) % n == 0 {
                if let x = on(day) { return x }
            }
            return nil

        case .months:
            let a = PlanClock.parts(anchor), t = PlanClock.parts(today), want = monthDays.isEmpty ? [from == nil ? 1 : a.d] : monthDays
            let zero = a.y * 12 + a.m - 1
            var i = t.y * 12 + t.m - 1
            let off = ((i - zero) % n + n) % n; if off > 0 { i += n - off }
            for _ in 0..<4 {
                let y = i / 12, m = i % 12 + 1, l = PlanClock.length(y, m)
                let hits = Set(want.map { $0 < 0 ? l : min(max($0, 1), l) }).compactMap { d -> Date? in
                    let day = PlanClock.day(y, m, d)
                    return days.isEmpty || days.contains(PlanClock.weekday(day)) ? on(day) : nil
                }
                if let x = hits.min() { return x }
                i += n
            }
            return nil
        }
    }

    /// The last time in (`a`, `b`] that is wanted.
    func last(after a: Date, to b: Date, in c: Calendar, _ wanted: (Date) -> Bool = { _ in true }) -> Date? {
        guard b > a else { return nil }
        var back = 3600.0
        while true {
            let low = max(a, b.addingTimeInterval(-back))
            var x = low, best: Date?
            while let n = next(after: x, in: c), n <= b { if wanted(n) { best = n }; x = n }
            if let best { return best }
            if low <= a { return nil }
            back *= 4
        }
    }

    // MARK: in words

    /// “every weekday at 8:00”, “on the 1st of each month at 9:00”, “tomorrow at 7:30”, “when Excel opens”
    var words: String { words(now: Date(), in: .current) }

    static let dayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    static let monthNames = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    static func time(_ m: Int) -> String { "\(m / 60 % 24):" + (m % 60 < 10 ? "0" : "") + "\(m % 60)" }
    static func list(_ l: [String]) -> String { l.count < 2 ? l.first ?? "" : l.dropLast().joined(separator: ", ") + " and " + l[l.count - 1] }
    static func nth(_ n: Int) -> String { "\(n)" + (11...13).contains(n % 100).then("th", [1: "st", 2: "nd", 3: "rd"][n % 10] ?? "th") }
    /// “today at 18:00”, “tomorrow at 7:30”, “Friday at 9:00”, “31 December at 9:00”. `short`: without “at”.
    static func say(_ d: Date, now: Date, in c: Calendar, short: Bool = false) -> String {
        let k = PlanClock(c), day = k.day(d), here = k.day(now), p = PlanClock.parts(day)
        let name = day == here ? "today" : day == here + 1 ? "tomorrow" : day == here - 1 ? "yesterday" : (2...6).contains(day - here) ? dayNames[PlanClock.weekday(day) - 1]
            : "\(p.d) \(short ? String(monthNames[p.m - 1].prefix(3)) : monthNames[p.m - 1])" + (p.y == PlanClock.parts(here).y || (0...300).contains(day - here) ? "" : " \(p.y)")
        return name + (short ? " " : " at ") + time(k.minute(d))
    }

    func words(now: Date, in c: Calendar) -> String {
        let k = PlanClock(c), at = " at " + Rhythm.list((times.isEmpty ? [540] : times).map(Rhythm.time))
        let names = weekdays.sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }.map { Rhythm.dayNames[min(max($0, 1), 7) - 1] }        // Monday first
        let only = weekdays.isEmpty ? "" : weekdays == [2, 3, 4, 5, 6] ? " on weekdays" : weekdays == [1, 7] ? " on weekends" : " on " + Rhythm.list(names.map { $0 + "s" })
        var s: String
        switch unit {
        case .once:
            guard let start else { return "once" }
            let d = k.moved(start, from: zone), t = Rhythm.say(d, now: now, in: c)
            return t.first?.isNumber == true ? "on " + t : t
        case .event:
            let w = event?.what ?? ""
            switch event?.kind {
            case .opens: s = "when \(w) opens"
            case .quits: s = "when \(w) quits"
            case .file:
                let name = (w as NSString).lastPathComponent, dir = ((w as NSString).deletingLastPathComponent as NSString).lastPathComponent, end = name.dropFirst(2).replacingOccurrences(of: "*", with: "")
                let plain = ["pdf": "PDF", "xls": "Excel file", "doc": "Word file", "ppt": "PowerPoint file", "csv": "CSV file", "zip": "ZIP file"][end.lowercased()]
                s = "when " + (name == "*" || name == "*.*" ? "a file" : name.hasPrefix("*.") && !end.isEmpty ? "a new " + (plain ?? end.uppercased() + " file") : "“\(name.replacingOccurrences(of: "*", with: "…"))”") + (dir == "Desktop" ? " lands on the Desktop" : " lands in \(dir)")
            case .back: s = w == "day" ? "when you start your day" : "when you are back"
            case .power: s = w == "off" ? "when the Mac is unplugged" : "when the Mac is plugged in"
            case .battery: s = "when the battery is down to \(w.isEmpty ? "20" : w) %"
            case .display: s = w == "off" ? "when a display is disconnected" : "when a display is connected"
            case nil: s = "when something happens"
            }
            s += only
            if let b = between, b.count == 2 { s += " from \(Rhythm.time(b[0])) to \(Rhythm.time(b[1]))" }
        case .minutes, .hours:
            let one = unit == .hours ? "hour" : "minute"
            s = every <= 1 ? "every \(one)" : "every \(every) \(one)s"
            if let b = between, b.count == 2 { s += " from \(Rhythm.time(b[0])) to \(Rhythm.time(b[1]))" }
            s += only
        case .days:
            if every <= 1 { s = weekdays.isEmpty || weekdays.count == 7 ? "every day" : weekdays.count == 6 ? "every day except " + (1...7).filter { !weekdays.contains($0) }.map { Rhythm.dayNames[$0 - 1] }[0] : weekdays == [2, 3, 4, 5, 6] ? "every weekday" : "every " + Rhythm.list(names) } else { s = (every == 2 ? "every other day" : "every \(every) days") + only }
            s += at
        case .weeks:
            let l = Rhythm.list(names.isEmpty ? [Rhythm.dayNames[PlanClock.weekday(start.map { k.day(k.moved($0, from: zone)) } ?? PlanClock.zero) - 1]] : names)
            s = (every <= 1 ? "every \(l)" : every == 2 ? "every other \(l)" : "every \(every) weeks on \(l)") + at
        case .months:
            let from = start.map { PlanClock.parts(k.day(k.moved($0, from: zone))) }, l = monthDays.isEmpty ? [from?.d ?? 1] : monthDays
            let on = l.filter { $0 > 0 }.map(Rhythm.nth) + (l.contains(-1) ? ["last day"] : [])
            if every == 12, let from, l.count == 1 { s = "every year on " + (l[0] < 0 ? "the last day of " : "\(l[0]) ") + Rhythm.monthNames[from.m - 1] }
            else { s = every <= 1 ? "on the \(Rhythm.list(on)) of each month" : "every \(every) months on the \(Rhythm.list(on))" }
            s += only + at
        }
        if let end {
            let day = k.day(k.moved(end, from: zone)), p = PlanClock.parts(day)
            s += ", until \(p.d) \(Rhythm.monthNames[p.m - 1])" + (p.y == PlanClock.parts(k.day(now)).y ? "" : " \(p.y)")
        }
        return s
    }

    // MARK: as Claude writes it

    /// {"at":"2026-12-31 09:00"} · {"in":20} · {"every":"weekday","at":"8:00"} · {"every":"2 weeks","on":"fri","at":"16:00"} ·
    /// {"every":"month","on":[1,15,"last"],"at":"9:00"} · {"every":"2 hours","from":"9:00","to":"17:00","on":["mon","tue"]} ·
    /// {"opens":"Excel"} {"quits":"Excel"} {"file":"~/Downloads/*.pdf"} {"back":true} {"back":"day"} {"power":true} {"battery":20} {"display":true}
    /// With all of them "start" and "until", days as 2026-12-31.
    static func read(_ a: [String: Any], now: Date, in c: Calendar) throws -> Rhythm {
        let k = PlanClock(c)
        func list(_ v: Any?) -> [Any] { (v as? [Any]) ?? v.map { [$0] } ?? [] }
        func text(_ v: Any) -> String { ((v as? String) ?? "\(v)").trimmingCharacters(in: .whitespaces) }
        func short(_ s: String) -> String { s.count > 30 ? s.prefix(30) + "…" : s }
        func number(_ v: Any?) -> Double? {
            if let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.doubleValue.isFinite ? n.doubleValue : nil }
            return (v as? String).flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }.flatMap { $0.isFinite ? $0 : nil }
        }
        func yes(_ v: Any?) -> Bool { (v as? NSNumber)?.boolValue ?? !["false", "no", "off", ""].contains((v as? String)?.lowercased() ?? "") }
        func minute(_ v: Any) throws -> Int {
            guard let m = PlanWords.strict(text(v).lowercased()) else { throw C9Error("“\(short(text(v)))” is not a time of day: write 17:30.") }
            return m
        }
        func day(_ v: Any, _ key: String) throws -> (day: Int, minute: Int?) {
            let p = text(v).replacingOccurrences(of: "T", with: " ").split(separator: " ", maxSplits: 1).map(String.init), n = (p.first ?? "").split(separator: "-").compactMap { Int($0) }
            guard n.count == 3, (2000...2200).contains(n[0]), (1...12).contains(n[1]), (1...PlanClock.length(n[0], n[1])).contains(n[2]) else { throw C9Error("“\(key)” is a day such as 2026-12-31, with a time behind it if need be: 2026-12-31 09:00.") }
            return (PlanClock.day(n[0], n[1], n[2]), p.count > 1 ? try minute(p[1].count == 8 ? String(p[1].prefix(5)) : p[1]) : nil)
        }
        var r = Rhythm(unit: .once)

        // Something that happens on this Mac.
        let kinds: [Event.Kind] = [.opens, .quits, .file, .back, .power, .battery, .display]
        if let kind = kinds.first(where: { a[$0.rawValue] != nil }) {
            r.unit = .event
            let v = a[kind.rawValue]!, s = text(v)
            switch kind {
            case .opens, .quits:
                guard !s.isEmpty, s.count <= 60, !(v is NSNumber) else { throw C9Error("“\(kind.rawValue)” is the name of an app, such as Excel.") }
                r.event = Event(kind: kind, what: s)
            case .file: r.event = Event(kind: .file, what: try pattern(s))
            case .back:
                guard yes(v) else { throw C9Error("“back” is true, or \"day\" for the first time each day.") }
                r.event = Event(kind: .back, what: s == "day" ? "day" : "")
            case .battery:
                let n = number(v) ?? 20
                guard (1...99).contains(n) else { throw C9Error("“battery” is a number of percent, such as 20.") }
                r.event = Event(kind: .battery, what: "\(Int(n))")
            case .power, .display: r.event = Event(kind: kind, what: yes(v) ? "" : "off")
            }
        } else if let e = a["every"] {
            let said = text(e).lowercased()
            guard let s = PlanWords.rhythm(number(e) != nil ? "every \(said) minutes" : said.hasPrefix("every") ? said : "every " + said, now: now, in: c) else {
                throw C9Error("“every” is one of hour, day, weekday, week, month, or a number of them: “30 minutes”, “2 weeks”.")
            }
            r = s; r.start = nil; r.zone = nil
        }

        // On which days: names of weekdays, or days of the month.
        var weekdays: Set<Int> = [], dates: Set<Int> = []
        for v in list(a["on"]) {
            let s = text(v).lowercased()
            if let n = Int(s.trimmingCharacters(in: CharacterSet(charactersIn: "stndrh."))), (1...31).contains(n) { dates.insert(n) }
            else if s == "last" || s == "last day" || s == "-1" { dates.insert(-1) }
            else if s.hasPrefix("weekday") { weekdays.formUnion(2...6) } else if s.hasPrefix("weekend") { weekdays.formUnion([1, 7]) }
            else if let w = PlanWords.weekday(s) { weekdays.insert(w) }
            else { throw C9Error("“on” takes days of the week (\"mon\", \"fri\") or, with “every” month, days of the month (1, 15, \"last\").") }
        }
        if !dates.isEmpty {
            guard r.unit == .months else { throw C9Error("Days of the month in “on” need “every”: \"month\".") }
            r.monthDays = dates.sorted { ($0 < 0 ? 99 : $0) < ($1 < 0 ? 99 : $1) }
        }
        if !weekdays.isEmpty {
            guard r.unit != .once else { throw C9Error("“on” needs “every”: \"week\" for one that comes back. For a single time write “at”: \"2026-12-31 09:00\".") }
            if r.unit == .days, r.every == 1 { r.unit = weekdays.count >= 5 ? .days : .weeks }
            r.weekdays = weekdays.sorted()
        }

        // At what time.
        let at = list(a["at"])
        if r.unit == .once {
            if let v = a["in"] {
                guard let m = number(v), m > 0, m <= 60 * 24 * 366 else { throw C9Error("“in” is a number of minutes, such as 20.") }
                r.start = now.addingTimeInterval(m * 60)
            } else if let v = at.first {
                guard at.count == 1 else { throw C9Error("Several times in “at” need “every”: \"day\".") }
                r.zone = c.timeZone.identifier
                if let m = PlanWords.strict(text(v).lowercased()) {
                    if let s = a["start"] { r.start = k.date(try day(s, "start").day, m) }
                    else { r.start = [k.day(now), k.day(now) + 1].map { k.date($0, m) }.first { $0 > now } }
                }
                else { let d = try day(v, "at"); r.start = k.date(d.day, d.minute ?? 540) }
                guard let s = r.start, s > now else { throw C9Error("“at” \(short(text(v))) is past already. It is \(say(now, now: now, in: c)) now, \(stamp(now, c)).") }
            } else { throw C9Error("Say when: “at” a time, “in” minutes, “every” day, week or month with “at”, or “opens”, “quits”, “file”, “back”, “power”, “battery”, “display”.") }
            return r
        }
        if !at.isEmpty {
            guard [.days, .weeks, .months].contains(r.unit) else { throw C9Error("“at” does not go with \(r.unit == .event ? "something that happens" : "minutes and hours"): write “from” and “to” for the hours in which it may come.") }
            r.times = Array(Set(try at.map(minute))).sorted()
        } else if [.days, .weeks, .months].contains(r.unit), r.times.isEmpty { throw C9Error("“every” needs “at”: the time, such as \"8:00\".") }

        if a["from"] != nil || a["to"] != nil || a["between"] != nil {
            let b = list(a["between"]), f = a["from"] ?? b.first, t = a["to"] ?? (b.count > 1 ? b[1] : nil)
            guard [.minutes, .hours, .event].contains(r.unit), let f, let t else { throw C9Error("“from” and “to” go together, and only with “every” so many minutes or hours: \"from\":\"9:00\",\"to\":\"17:00\".") }
            r.between = [try minute(f), try minute(t)]
            if r.between![0] == r.between![1] { throw C9Error("“from” and “to” are the same time.") }
        }
        if let v = a["until"] ?? a["end"] { let d = try day(v, "until"); r.end = k.date(d.day, d.minute ?? 1439); r.zone = c.timeZone.identifier }
        if let v = a["start"] { let d = try day(v, "start"); r.start = k.date(d.day, d.minute ?? 0); r.zone = c.timeZone.identifier }
        r.settle(now, c)
        guard r.unit == .event || r.next(after: now, in: c) != nil else { throw C9Error("That never comes: “until” is before the first time.") }
        return r
    }
    /// What comes only every second time counts from its first time. Nobody has to know which week it was said in.
    mutating func settle(_ now: Date, _ c: Calendar) {
        if (unit == .minutes || unit == .hours) && between == nil {
            // An exact moment, unlike the start of a day: so many minutes stay so many on a flight, too.
            if start == nil { start = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 60).rounded(.down) * 60 + Double(every * (unit == .hours ? 3600 : 60))) }
            if end == nil { zone = nil }
            return
        }
        guard every > 1, [.days, .weeks, .months].contains(unit) else { return }
        var one = self; one.every = 1; one.end = nil
        if let first = one.next(after: now, in: c) { start = first; zone = c.timeZone.identifier }
    }
    static func stamp(_ d: Date, _ c: Calendar) -> String {
        let k = PlanClock(c), p = PlanClock.parts(k.day(d)); func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        return "\(p.y)-\(two(p.m))-\(two(p.d)) " + two(k.minute(d) / 60) + ":" + two(k.minute(d) % 60)
    }
    /// Only in the person's own folders, and only one folder at a time.
    static func pattern(_ s: String) throws -> String {
        let home = NSHomeDirectory() + "/", p = ((s.contains("/") ? s : "~/Downloads/" + s) as NSString).expandingTildeInPath
        let dir = (p as NSString).deletingLastPathComponent, name = (p as NSString).lastPathComponent, rest = p.dropFirst(home.count)
        guard p.hasPrefix(home), !p.contains("/../"), !p.hasSuffix("/.."), !dir.contains("*"), !rest.hasPrefix("Library"), !rest.hasPrefix("."), !name.isEmpty, name != ".." , p.count <= 400 else {
            throw C9Error("“file” is a name in one of the user’s folders, such as ~/Downloads/*.zip.")
        }
        return "~/" + rest
    }
}
private extension Bool { func then(_ a: String, _ b: String) -> String { self ? a : b } }

// MARK: - what

struct Plan: Codable, Equatable {
    enum How: String, Codable { case auto, background, screen }      // auto: Claude9 decides when it runs
    enum Missed: String, Codable { case once, skip }                 // the Mac slept or was off: do it once when it is back, or leave it out
    struct Run: Codable, Equatable { var at: Date; var ended: Date?; var state: String /* going, done, failed, skipped, missed */; var said: String; var files: [String] }
    var id: Int, name: String, task: String, rhythm: Rhythm
    var how = How.auto, missed = Missed.once, on = true
    var made: Date
    var runs: [Run] = []           // the last 12, newest at the end
    var skip: Date? = nil          // what comes up to this moment is left out
    var left: Int? = nil           // so many more times
    var own: String? = nil         // what the person has written themselves. Only that can allow something; nil: Claude wrote `task`
    var asked: Before? = nil       // what stood before it: Claude's question, when `own` is only “yes, every day”
    var watch: String? = nil       // it waits for something on the web: what, and what was seen there last (see Lookout). nil: an ordinary plan

    init(id: Int = 0, name: String, task: String, rhythm: Rhythm, how: How = .auto, missed: Missed = .once, on: Bool = true, made: Date = Date(), runs: [Run] = [], skip: Date? = nil, left: Int? = nil, own: String? = nil, asked: Before? = nil) {
        self.id = id; self.name = name; self.task = task; self.rhythm = rhythm; self.how = how; self.missed = missed; self.on = on; self.made = made; self.runs = runs; self.skip = skip; self.left = left; self.own = own; self.asked = asked
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id); task = try c.decode(String.self, forKey: .task); rhythm = try c.decode(Rhythm.self, forKey: .rhythm)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? PlanWords.name(task)
        how = (try? c.decodeIfPresent(How.self, forKey: .how)) ?? .auto; missed = (try? c.decodeIfPresent(Missed.self, forKey: .missed)) ?? .once
        on = try c.decodeIfPresent(Bool.self, forKey: .on) ?? true; made = try c.decodeIfPresent(Date.self, forKey: .made) ?? Date(timeIntervalSince1970: 0)
        runs = (try? c.decodeIfPresent([Run].self, forKey: .runs)) ?? []; skip = try c.decodeIfPresent(Date.self, forKey: .skip); left = try c.decodeIfPresent(Int.self, forKey: .left); own = try? c.decodeIfPresent(String.self, forKey: .own); asked = try? c.decodeIfPresent(Before.self, forKey: .asked); watch = try? c.decodeIfPresent(String.self, forKey: .watch)
    }
    /// It is at work now.
    var going: Bool { runs.last?.state == "going" }
}

// MARK: - the list

/// All plans, and what has been done of them. Thread-safe. Every change is in the file before the call returns.
///
/// An occurrence goes through three states: it is handed out (`due`), begun (`began`), ended (`ended`). In one run of
/// Claude9 it is handed out once and never again. Is Claude9 closed before it had begun, it is handed out again at the next
/// start, because nothing has been done of it. Is it closed after that, it counts as failed and is not repeated: half of it
/// may have been done, a mail may have gone out.
final class PlanBook {
    static let most = 40, runsKept = 12, handsKept = 300

    /// An occurrence that was handed out: when, and how far the clock was ahead of UTC there.
    /// In the file one number each: there are hundreds, and the file is written with every change.
    private struct Hand: Codable, Equatable {
        var t: Double, o: Double
        init(t: Double, o: Double) { self.t = t; self.o = o }
        init(from d: Decoder) throws { let n = try d.singleValueContainer().decode(Int.self), m = (n % 10_000 + 10_000) % 10_000; t = Double((n - m) / 10_000); o = Double(m - 5000) * 60 }
        func encode(to e: Encoder) throws { var c = e.singleValueContainer(); try c.encode(Int(t.rounded()) * 10_000 + Int((o / 60).rounded()) + 5000) }
    }
    private struct Kept: Codable {
        var plan: Plan
        var seen: Date                      // everything up to here has been dealt with
        var hands: [Hand] = []              // the last ones handed out, for a clock that is put back
        var open: [Open] = []               // handed out, not begun yet
        var again: [Open] = []              // put off: they come again at `until`. One for a time, several for events: every file counts
        var last: String?, lastAt: Date?    // the last event that set it off
        var day: Int?                       // back, “day”: the last day that counted
        var low = false                     // battery: it is below already
        struct Open: Codable, Equatable { var at: Date; var what: String?; var until: Date? }
        init(_ p: Plan, _ seen: Date) { plan = p; self.seen = seen }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            plan = try c.decode(Plan.self, forKey: .plan); seen = try c.decode(Date.self, forKey: .seen)
            hands = (try? c.decodeIfPresent([Hand].self, forKey: .hands)) ?? []; open = (try? c.decodeIfPresent([Open].self, forKey: .open)) ?? []
            again = (try? c.decodeIfPresent([Open].self, forKey: .again)) ?? []; last = try? c.decodeIfPresent(String.self, forKey: .last); lastAt = try? c.decodeIfPresent(Date.self, forKey: .lastAt)
            day = try? c.decodeIfPresent(Int.self, forKey: .day); low = (try? c.decodeIfPresent(Bool.self, forKey: .low)) ?? false
        }
    }
    private struct Shelf: Encodable { var version = 1, counter: Int, paused: Date?, plans: [Kept] }
    private struct Any1<T: Decodable>: Decodable { var v: T?; init(from d: Decoder) throws { v = try? T(from: d) } }
    private struct ShelfIn: Decodable { var counter: Int?, paused: Date?, plans: [Any1<Kept>] }

    private let lock = NSRecursiveLock(), file: URL?, clock: () -> Date
    private var cal: Calendar, list: [Kept] = [], counter = 0, _paused: Date?, bin: [Kept] = [], unsaved = false
    /// Why the list could not be read or written, for the person. nil: all is well.
    private(set) var trouble: String? { get { lock.withLock { _trouble } } set { lock.withLock { _trouble = newValue } } }
    private var _trouble: String?

    /// `calendar`: leave it out in the app. It then follows the Mac to another time zone; `.current` would stay behind.
    init(file: URL?, now: @escaping () -> Date = Date.init, calendar: Calendar = .autoupdatingCurrent) {
        self.file = file; clock = now; cal = calendar
        load()
    }
    var calendar: Calendar { get { lock.withLock { cal } } set { lock.withLock { cal = newValue } } }

    var all: [Plan] { lock.withLock { list.map(\.plan) } }
    func plan(_ id: Int) -> Plan? { lock.withLock { list.first { $0.plan.id == id }?.plan } }
    private func index(_ id: Int) -> Int? { list.firstIndex { $0.plan.id == id } }

    // MARK: changing it

    @discardableResult
    func add(_ p: Plan) throws -> Plan {
        try lock.withLock {
            let now = clock()
            var p = p
            p.task = String(p.task.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4000))
            guard !p.task.isEmpty else { throw C9Error("A plan needs a task: what is to be done.") }
            p.name = String(p.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60)); if p.name.isEmpty { p.name = PlanWords.name(p.task) }
            guard p.rhythm.unit == .event ? p.rhythm.event != nil : p.rhythm.next(after: now, in: cal) != nil else { throw C9Error("That time is past already, so it would never come. Name one that is still ahead.") }
            if let l = p.left, l < 1 { throw C9Error("“left” is how many more times it is to come: 1 or more.") }
            // What is over makes room. What is still to come never does.
            while list.count >= PlanBook.most {
                guard let n = list.firstIndex(where: { over($0) }) else { throw C9Error("There are \(PlanBook.most) plans already. One of them has to go first.") }
                list.remove(at: n)
            }
            if p.id <= 0 || index(p.id) != nil { counter += 1; p.id = counter } else { counter = max(counter, p.id) }
            list.append(Kept(p, now))
            save()
            return p
        }
    }
    func change(_ id: Int, _ f: (inout Plan) -> Void) {
        lock.withLock {
            guard let n = index(id) else { return }
            let old = list[n].plan, now = clock()
            var new = old
            f(&new)
            new.id = old.id
            guard new != old else { return }
            list[n].plan = new
            // Another time: what was waiting for the old one does not count any more. Switched on again: what has passed meanwhile is past.
            if new.rhythm != old.rhythm {
                drop(n, "It was given another time."); list[n].seen = now
                // One time that was left out was a time of the old rhythm. “Until Monday” holds for the new one, too, unless it would then never come.
                if new.skip == old.skip, let s = old.skip {
                    let one = s == .distantFuture || old.rhythm.next(after: s.addingTimeInterval(-1), in: cal).map { abs($0.timeIntervalSince(s)) < 1 } ?? false
                    if one || new.rhythm.unit != .event && new.rhythm.next(after: s, in: cal) == nil { list[n].plan.skip = nil }
                }
                // It had had its last time, and now it is to come again.
                if new.left == 0, old.left == 0 { list[n].plan.left = nil }
            }
            if new.on != old.on { list[n].seen = max(list[n].seen, now); if !new.on { drop(n, "It was switched off.") } }
            // They want the time after all that they had left out.
            if new.skip != old.skip, let s = old.skip, s > now, new.skip.map({ $0 < s }) ?? true { list[n].hands.removeAll { $0.t > now.timeIntervalSince1970 && $0.t < s.timeIntervalSince1970 + 1 } }
            // Where the person is by then, a time that was left out stays left out.
            if let s = new.skip, s != old.skip, s < .distantFuture { mark(n, s); list[n].again.removeAll { $0.until ?? $0.at <= s } }
            save()
        }
    }
    @discardableResult
    func remove(_ id: Int) -> Plan? {
        lock.withLock {
            guard let n = index(id) else { return nil }
            var k = list.remove(at: n)
            // A time that was waiting does not come back with it: its moment is over by then. A file is still there, also the one that was next.
            k.again = k.plan.rhythm.event?.kind == .file ? k.open.map { .init(at: $0.at, what: $0.what, until: $0.at.addingTimeInterval(-1)) } + k.again : []; k.open = []
            gone[id] = "It was deleted."
            bin.append(k); if bin.count > 10 { bin.removeFirst() }
            save()
            return k.plan
        }
    }
    /// Brings back what was removed last, or this one. (Not after a restart.)
    @discardableResult
    func undo(_ id: Int? = nil) -> Plan? {
        lock.withLock {
            guard let b = bin.lastIndex(where: { id == nil || $0.plan.id == id }) else { return nil }
            var k = bin.remove(at: b)
            if index(k.plan.id) != nil { counter += 1; k.plan.id = counter }
            while list.count >= PlanBook.most { guard let n = list.firstIndex(where: { over($0) }) else { bin.append(k); return nil }; list.remove(at: n) }
            // It stands where it stood. What came while it was gone does not count.
            k.seen = max(k.seen, clock())
            list.insert(k, at: list.firstIndex { $0.plan.id > k.plan.id } ?? list.count)
            save()
            return k.plan
        }
    }
    /// Gone for good: “undo” does not bring these back.
    func wipe(_ f: (Plan) -> Bool) { lock.withLock { for k in list where f(k.plan) { gone[k.plan.id] = "It was deleted." }; list.removeAll { f($0.plan) }; bin.removeAll { f($0.plan) }; save() } }
    /// Leaves out the next time: the one that waits for its moment now, if there is one. Returns when that would have been; nil for
    /// an event, which is left out all the same.
    @discardableResult
    func skipNext(_ id: Int) -> Date? {
        lock.withLock {
            guard let n = index(id) else { return nil }
            let event = list[n].plan.rhythm.unit == .event
            // (Whoever has it in hand asks `unwanted` before it begins, and notes that it was left out.)
            if !list[n].open.isEmpty { let o = list[n].open.removeFirst(); gone[id] = "You left it out."; save(); return event ? nil : o.at }
            // Of the files that wait for their turn, one is left out and not all.
            if event, !list[n].again.isEmpty { let o = list[n].again.removeFirst(); note(n, .init(at: o.at, ended: clock(), state: "skipped", said: "You left it out.", files: [])); save(); return nil }
            if event { change(id) { $0.skip = .distantFuture }; return nil }
            guard let at = coming(list[n]) else { return nil }
            change(id) { $0.skip = at }
            return at
        }
    }
    /// All of them, until then. .distantFuture: until further notice.
    var paused: Date? {
        get { lock.withLock { if let p = _paused, p <= clock() { return nil }; return _paused } }
        set { lock.withLock { settle(); _paused = newValue; if newValue != nil { for i in list.indices { drop(i, "All plans were paused.") } }; save() } }
    }
    /// What came during a pause is left out: it does not come in a bunch afterwards.
    private func settle() {
        guard let p = _paused else { return }
        let to = min(p, clock())
        for n in list.indices where list[n].seen < to { list[n].seen = to }
        if p <= clock() { _paused = nil }
    }

    /// Why what was waiting for its moment does not wait any more, by plan. Only as long as Claude9 runs.
    private var gone: [Int: String] = [:]
    private func drop(_ n: Int, _ why: String) {
        gone[list[n].plan.id] = why
        // Files that wait for their turn would vanish without a trace. (What has been handed out is noted by whoever has it.)
        if list[n].plan.rhythm.event?.kind == .file, let f = list[n].again.first { note(n, .init(at: f.at, ended: clock(), state: "skipped", said: (list[n].again.count == 1 ? "1 file that was waiting was" : "\(list[n].again.count) files that were waiting were") + " left out. " + (why.hasPrefix("It ") ? "The plan " + why.dropFirst(3) : why), files: [])) }
        list[n].open = []; list[n].again = []
    }
    /// Is this time of it still to be done? nil: yes. Otherwise what became of it meanwhile. (Not for “Run now”, which is no time of it.)
    func unwanted(_ id: Int, _ at: Date, _ what: String?) -> String? {
        lock.withLock {
            guard let n = index(id) else { return "It was deleted." }
            if let p = _paused, p > clock() { return "All plans were paused." }
            if !list[n].plan.on { return "It was switched off." }
            if list[n].plan.going, let r = list[n].plan.runs.last, abs(r.at.timeIntervalSince(at)) < 1 { return nil }
            return which(n, at, what) == nil ? gone[id] ?? "It was left out." : nil
        }
    }

    // MARK: when

    private func over(_ k: Kept) -> Bool {
        if k.plan.going || !k.open.isEmpty || !k.again.isEmpty { return false }
        if k.plan.left == 0 { return true }
        guard k.plan.rhythm.unit != .event else { return false }
        // What it has had already does not count: after a flight west the same 8:00 lies ahead once more.
        var x = base(k)
        for _ in 0..<PlanBook.handsKept + 2 {
            guard let n = k.plan.rhythm.next(after: x, in: cal) else { return true }
            if !had(k, n) { return false }
            x = n
        }
        return false
    }
    /// It has had its last time.
    func isOver(_ id: Int) -> Bool { lock.withLock { index(id).map { over(list[$0]) } ?? true } }

    /// Whether this occurrence has been handed out already. A clock that was put back shows the same moment again. And 8:00 in
    /// New York, some hours after 8:00 in Madrid, is the same 8:00; the next morning in Tokyo has another date.
    private func had(_ k: Kept, _ d: Date) -> Bool {
        let t = d.timeIntervalSince1970, free = k.plan.rhythm.unit == .minutes || k.plan.rhythm.unit == .hours, l = PlanClock(cal).local(d)
        return k.hands.contains { abs($0.t - t) < 1 || !free && abs($0.t + $0.o - l) < 1 }
    }
    private func mark(_ n: Int, _ d: Date) {
        guard d < .distantFuture else { return }
        list[n].hands.append(Hand(t: d.timeIntervalSince1970, o: PlanClock(cal).local(d) - d.timeIntervalSince1970))
        if list[n].hands.count > PlanBook.handsKept { list[n].hands.removeFirst(list[n].hands.count - PlanBook.handsKept) }
    }
    /// From when on something counts.
    private func base(_ k: Kept) -> Date {
        let now = clock()
        // The clock was put back: what lies between now and then comes again on it, and is known by `hands`.
        var b = min(k.seen, max(now, k.plan.made.addingTimeInterval(-1)))
        if let s = k.plan.skip, s < .distantFuture { b = max(b, s) }
        return b
    }
    private func coming(_ k: Kept) -> Date? {
        guard k.plan.on, _paused != .distantFuture else { return nil }
        let put = (k.plan.rhythm.event?.kind == .file ? k.again.first?.until : k.again.compactMap(\.until).min()).map { max($0, _paused ?? $0) }
        guard k.plan.left != 0, k.plan.rhythm.unit != .event else { return put }
        var x = max(base(k), _paused ?? .distantPast)
        for _ in 0..<PlanBook.handsKept + 2 {
            guard let n = k.plan.rhythm.next(after: x, in: cal) else { return put }
            if !had(k, n) { let n = waits(k, n) ?? n; return put.map { min($0, n) } ?? n }
            x = n
        }
        return put
    }
    /// Yesterday’s 8:00 at 7:50 would be done twice in ten minutes. It waits for today’s, and both are one.
    private func waits(_ k: Kept, _ at: Date) -> Date? {
        let now = clock(), u = k.plan.rhythm.unit
        guard k.plan.missed == .once, u == .days || u == .weeks || u == .months, now.timeIntervalSince(at) > 3600, let n = k.plan.rhythm.next(after: now, in: cal), n.timeIntervalSince(now) <= 1800, !had(k, n) else { return nil }
        return n
    }
    /// When it comes next. In the past: it is due.
    func next(_ id: Int) -> Date? { lock.withLock { index(id).flatMap { coming(list[$0]) } } }
    /// For one timer. In the past: call `due` now.
    var soonest: Date? { soonest { _ in true } }
    func soonest(_ wanted: (Plan) -> Bool) -> Date? { lock.withLock { list.filter { wanted($0.plan) }.compactMap(coming).min() } }

    /// How late something may be that only makes sense at its time.
    private static func grace(_ r: Rhythm) -> Double { r.unit == .minutes ? min(900, Double(max(r.every, 1)) * 30) : 900 }

    /// What is to be done now. Each occurrence is handed out once, and several missed ones of one plan are one: the last.
    /// `late`: seconds since its time. What is not `wanted` now is not lost: it is handed out another time.
    func due(_ wanted: (Plan) -> Bool = { _ in true }) -> [(plan: Plan, at: Date, late: Double)] {
        lock.withLock {
            if let p = _paused, p > clock() { return [] }
            if _paused != nil { settle(); unsaved = true }
            let now = clock()
            var out: [(plan: Plan, at: Date, late: Double)] = [], changed = unsaved
            for n in list.indices {
                let k = list[n]
                // A clock from before the plan was made is wrong (an empty battery: 1 January 2001). Nothing is concluded from it.
                guard k.plan.on, wanted(k.plan), now > k.plan.made.addingTimeInterval(-100_000) else { continue }
                if k.seen > now { list[n].seen = now; changed = true }
                // Of the files, one after the other: the next one when the plan is through with this one. Is the first of them put off, the others stay behind it.
                let file = k.plan.rhythm.event?.kind == .file
                if file, k.plan.going || !k.open.isEmpty { continue }
                let back = (file ? k.again.prefix(1) : k.again[...]).filter { ($0.until ?? now) <= now }
                if !back.isEmpty {
                    list[n].again.removeAll { back.contains($0) }; changed = true
                    for a in back {
                        // Handed out before Claude9 was closed, and by now it makes no sense any more.
                        if a.until == a.at, k.plan.missed == .skip, now.timeIntervalSince(a.at) > PlanBook.grace(k.plan.rhythm) {
                            note(n, .init(at: a.at, ended: now, state: "missed", said: "Claude9 was closed then.", files: [])); continue
                        }
                        list[n].open.append(.init(at: a.at, what: a.what, until: nil))
                        out.append((PlanBook.told(k.plan, a.what), a.at, max(0, now.timeIntervalSince(a.at))))
                    }
                    continue                                    // what has come since then waits for the next look
                }
                guard k.plan.left != 0, k.plan.rhythm.unit != .event, let at = k.plan.rhythm.last(after: base(list[n]), to: now, in: cal, { !had(list[n], $0) }), waits(list[n], at) == nil else { continue }
                changed = true
                let late = now.timeIntervalSince(at)
                list[n].seen = at; mark(n, at)
                if k.plan.missed == .skip, late > PlanBook.grace(k.plan.rhythm) {
                    note(n, .init(at: at, ended: now, state: "missed", said: "The Mac was asleep or off then.", files: []))
                    continue
                }
                if let l = k.plan.left { list[n].plan.left = l - 1 }
                list[n].open.append(.init(at: at, what: nil, until: nil))
                out.append((list[n].plan, at, late))
            }
            if changed { save() }
            return out.sorted { $0.at < $1.at }
        }
    }

    /// Something has happened on the Mac. Returns the plans that it sets off, each with the thing itself in its task.
    /// file: `what` is the path of the file. battery: the percent now, whenever they change and it is not charging.
    /// `now`: false when it has to wait until the plan is through with another file. `due` hands it out then.
    func happened(_ e: Rhythm.Event) -> [(plan: Plan, at: Date, now: Bool)] {
        lock.withLock {
            if let p = _paused, p > clock() { return [] }
            if _paused != nil { settle() }
            let now = clock(), k = PlanClock(cal)
            var out: [(plan: Plan, at: Date, now: Bool)] = [], changed = false
            for n in list.indices {
                let p = list[n].plan
                guard p.rhythm.unit == .event, let want = p.rhythm.event, want.kind == e.kind else { continue }
                if e.kind == .battery {
                    guard let has = Int(e.what) else { continue }
                    let low = has <= Int(want.what) ?? 20, was = list[n].low
                    // It has to have gone up a little in between: 20, 21, 20 is one time.
                    if low != was, low || has > (Int(want.what) ?? 20) + 3 { list[n].low = low; changed = true }
                    guard low, !was else { continue }
                } else if !PlanBook.fits(want, e) { continue }
                guard p.on, p.left != 0 else { continue }
                let key = e.kind == .battery ? "battery" : e.kind.rawValue + "|" + e.what.lowercased()
                // The same file again counts, unless it is still waiting: then it is read as it is by then.
                if e.kind == .file { if (list[n].open + list[n].again).contains(where: { $0.what == e.what }) || worked[work(p.id, e.what)].map({ now.timeIntervalSince($0) < 60 }) ?? false { continue } }
                else if list[n].last == key, let l = list[n].lastAt, abs(now.timeIntervalSince(l)) < 60 { continue }
                if !p.rhythm.weekdays.isEmpty, !p.rhythm.weekdays.contains(PlanClock.weekday(k.day(now))) { continue }
                if let b = p.rhythm.between, b.count == 2 { let m = k.minute(now); guard b[0] <= b[1] ? (b[0]...b[1]).contains(m) : m >= b[0] || m <= b[1] else { continue } }
                if let s = p.rhythm.start, now < k.moved(s, from: p.rhythm.zone) { continue }
                if let s = p.rhythm.end, now > k.moved(s, from: p.rhythm.zone) { continue }
                if want.kind == .back, want.what == "day" {
                    // Whoever is still up at one in the morning has not begun a new day.
                    let day = k.day(now.addingTimeInterval(-4 * 3600))
                    guard list[n].day != day else { continue }
                    list[n].day = day
                }
                changed = true
                list[n].last = key; list[n].lastAt = now
                if let s = p.skip {
                    if s == .distantFuture { list[n].plan.skip = nil; note(n, .init(at: now, ended: now, state: "skipped", said: "Left out, as you wished.", files: [])); continue }
                    if s > now { continue }
                }
                // More than anybody can work off: what comes on top is left out, and that is noted.
                if list[n].open.count + list[n].again.count >= PlanBook.room(p) { spill(n); continue }
                if let l = p.left { list[n].plan.left = l - 1 }
                let busy = e.kind == .file && (p.going || !list[n].open.isEmpty || !list[n].again.isEmpty)
                // (A second ago: `until` == `at` means that Claude9 was closed before it came to it.)
                if busy { list[n].again.append(.init(at: now, what: e.what, until: now.addingTimeInterval(-1))) }
                else { list[n].open.append(.init(at: now, what: e.what.isEmpty ? nil : e.what, until: nil)) }
                out.append((PlanBook.told(list[n].plan, e.what), now, !busy))
            }
            if changed { save() }
            return out
        }
    }
    /// So many may wait. Every file is work of its own; of an app that is opened again and again, twenty times are plenty.
    private static func room(_ p: Plan) -> Int { p.rhythm.event?.kind == .file ? 500 : 20 }
    private var spilled: [Int: (at: Date, count: Int, told: Bool)] = [:]
    /// One entry says how many there were: one for each would push everything else out of the history.
    private func spill(_ n: Int) {
        let id = list[n].plan.id, now = clock(), file = list[n].plan.rhythm.event?.kind == .file
        func words(_ c: Int) -> String { (file ? c == 1 ? "1 file was left out" : "\(c) files were left out" : c == 1 ? "One time was left out" : "\(c) times were left out") + ": too many were waiting already." }
        if let s = spilled[id], abs(now.timeIntervalSince(s.at)) < 3600, let r = list[n].plan.runs.lastIndex(where: { $0.state == "skipped" && $0.at == s.at }) {
            spilled[id]?.count = s.count + 1; list[n].plan.runs[r].said = words(s.count + 1); list[n].plan.runs[r].ended = now
        } else { spilled[id] = (now, 1, false); note(n, .init(at: now, ended: now, state: "skipped", said: words(1), files: [])) }
    }
    /// The plans for which something was left out because too much was waiting. Each one is named once.
    func overfull() -> [Plan] {
        lock.withLock {
            let l = spilled.filter { !$0.value.told }.keys
            for id in l { spilled[id]?.told = true }
            return l.compactMap(plan)
        }
    }
    /// The time that `skipNext` would leave out.
    func skippable(_ id: Int) -> Date? { lock.withLock { index(id).flatMap { list[$0].open.first?.at ?? coming(list[$0]) } } }
    /// How many are waiting for their turn.
    func waiting(_ id: Int) -> Int { lock.withLock { index(id).map { list[$0].open.count + list[$0].again.count } ?? 0 } }
    /// What had to wait only because the plan was still at work need not wait any longer.
    func hurry(_ id: Int) {
        lock.withLock {
            guard let n = index(id) else { return }
            let now = clock()
            for i in list[n].again.indices { if let u = list[n].again[i].until, u > now, u.timeIntervalSince(now) <= 61 { list[n].again[i].until = now } }
            save()
        }
    }
    /// Of those that were handed out and have not begun: by its file, by its time, or, for an event without either, the first.
    private func which(_ n: Int, _ at: Date, _ what: String?) -> Int? {
        let l = list[n].open
        if let what { return l.firstIndex { $0.what.map(PlanBook.line) == PlanBook.line(what) } }
        return l.firstIndex { abs($0.at.timeIntervalSince(at)) < 1 } ?? (list[n].plan.rhythm.unit == .event ? l.indices.first : nil)
    }
    /// A name may have a line break in it. In a task it has none.
    private static func line(_ s: String) -> String { s.filter { !$0.isNewline } }
    /// The files that a plan is at work on (.distantFuture), and since when it is through with one. Many programs save by putting a new
    /// file in the place of the old one: that must not set the same plan off again and again.
    private var worked: [String: Date] = [:]
    private func work(_ id: Int, _ what: String) -> String { "\(id)|" + PlanBook.line(what) }
    private func through(_ id: Int) {
        let now = clock()
        worked = worked.reduce(into: [:]) { l, x in
            if x.value == .distantFuture { l[x.key] = x.key.hasPrefix("\(id)|") ? now : x.value } else if abs(now.timeIntervalSince(x.value)) < 60 { l[x.key] = x.value }
        }
    }
    private static let arrival = "\n(The file that has arrived: "
    /// The file that a task is about, as `told` has written it there.
    static func arrived(_ task: String) -> String? { task.range(of: arrival, options: .backwards).flatMap { task.hasSuffix(")") ? String(task[$0.upperBound...].dropLast()) : nil } }
    static func bare(_ task: String) -> String { task.range(of: arrival, options: .backwards).map { String(task[..<$0.lowerBound]) } ?? task }
    /// Claude has to know which file it was.
    private static func told(_ p: Plan, _ what: String?) -> Plan {
        guard p.rhythm.event?.kind == .file, let what, !what.isEmpty else { return p }
        var p = p; p.task += "\(arrival)\(line(what)))"; return p
    }
    /// The plan as it is by now, for something that has waited.
    func current(_ id: Int, _ what: String?) -> Plan? { plan(id).map { PlanBook.told($0, what) } }
    private static func fits(_ want: Rhythm.Event, _ e: Rhythm.Event) -> Bool {
        switch want.kind {
        case .opens, .quits: return app(want.what) == app(e.what) && !app(e.what).isEmpty
        case .file:
            let p = (want.what as NSString).expandingTildeInPath, f = (e.what as NSString).expandingTildeInPath
            // One folder: `*` does not reach into the ones below. A name may be written in two ways (é).
            return (p as NSString).deletingLastPathComponent.lowercased() == (f as NSString).deletingLastPathComponent.lowercased() && !(f as NSString).lastPathComponent.hasPrefix(".") && !(f as NSString).lastPathComponent.hasPrefix("~$")
                && fnmatch((p as NSString).lastPathComponent.lowercased().precomposedStringWithCanonicalMapping, (f as NSString).lastPathComponent.lowercased().precomposedStringWithCanonicalMapping, 0) == 0
        case .back, .battery: return true
        case .power, .display: return (want.what == "off") == (e.what == "off")
        }
    }
    /// “Excel” is Microsoft Excel, “zoom” is zoom.us, “Photoshop” is Adobe Photoshop 2026. “Code” is not Xcode.
    static func app(_ s: String) -> String {
        var w = s.lowercased().replacingOccurrences(of: ".app", with: "").replacingOccurrences(of: ".us", with: "").split { !$0.isLetter && !$0.isNumber }.map(String.init)
        if w.count > 1, ["microsoft", "google", "adobe", "apple", "mozilla", "visual"].contains(w[0]) { w.removeFirst(); if w.count > 1, w[0] == "studio" { w.removeFirst() } }
        if w.first == "vs", w.count > 1 { w.removeFirst() }
        if w.count > 1, let l = w.last, l.count == 4, Int(l) != nil { w.removeLast() }
        return w.joined(separator: " ")
    }

    // MARK: what came of it

    private func note(_ n: Int, _ r: Plan.Run) {
        // What is at work stays the last one: that it is there is how anybody knows that it is at work.
        if r.state != "going", list[n].plan.going { list[n].plan.runs.insert(r, at: list[n].plan.runs.count - 1) } else { list[n].plan.runs.append(r) }
        if list[n].plan.runs.count > PlanBook.runsKept { list[n].plan.runs.removeFirst(list[n].plan.runs.count - PlanBook.runsKept) }
    }
    /// Right before the work begins, and before anything of it is done: from now on it is not handed out again.
    /// Also for “Run now” (`at`: now).
    func began(_ id: Int, at: Date, what: String? = nil) {
        lock.withLock {
            guard let n = index(id) else { return }
            if let o = which(n, at, what) { list[n].open.remove(at: o) }
            for i in list[n].plan.runs.indices where list[n].plan.runs[i].state == "going" { list[n].plan.runs[i].state = "failed"; list[n].plan.runs[i].said = "It was begun again before it had ended."; list[n].plan.runs[i].ended = clock() }
            through(id); if let what { worked[work(id, what)] = .distantFuture }
            note(n, .init(at: at, ended: nil, state: "going", said: "", files: []))
            save()
        }
    }
    /// `state`: done, failed or skipped.
    /// `open`: one that never began. What is going on stays as it is.
    func ended(_ id: Int, _ state: String, _ said: String, files: [String] = [], open: (at: Date, what: String?)? = nil) {
        lock.withLock {
            let now = clock(), said = String(said.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600)), files = Array(files.prefix(20))
            if open == nil { through(id) }
            guard let n = index(id) else {
                // Deleted while it was at work: “undo that” brings it back with what came of it.
                if open == nil, let b = bin.lastIndex(where: { $0.plan.id == id }), let i = bin[b].plan.runs.lastIndex(where: { $0.state == "going" }) {
                    bin[b].plan.runs[i].state = state; bin[b].plan.runs[i].said = said; bin[b].plan.runs[i].files = files; bin[b].plan.runs[i].ended = now
                }
                return
            }
            if let open {
                if let i = which(n, open.at, open.what) { list[n].open.remove(at: i) }
                note(n, .init(at: open.at, ended: now, state: state, said: said, files: files))
            } else if let i = list[n].plan.runs.lastIndex(where: { $0.state == "going" }) {
                list[n].plan.runs[i].state = state; list[n].plan.runs[i].said = said; list[n].plan.runs[i].files = files; list[n].plan.runs[i].ended = now
            } else {
                // The person did not want it this time: it had not begun yet.
                let at = list[n].open.isEmpty ? now : list[n].open.removeFirst().at
                note(n, .init(at: at, ended: now, state: state, said: said, files: files))
            }
            save()
        }
    }
    /// It was handed out, but cannot be done now (Claude is busy, “In 10 minutes”): it comes again then, as the same occurrence.
    /// `what`: the file that it was about.
    func putOff(_ id: Int, at: Date, until: Date, what: String? = nil) { putOff(id, [(at, what)], until: until) }
    /// Many at once: the file is written once.
    func putOff(_ id: Int, _ l: [(at: Date, what: String?)], until: Date) {
        lock.withLock {
            guard let n = index(id) else { return }
            for (at, what) in l {
                var o = Kept.Open(at: at, what: what, until: until)
                if let i = which(n, at, what) { o = list[n].open.remove(at: i); o.until = until }
                // Of a time, only the newest: several missed ones are one.
                if list[n].plan.rhythm.unit != .event { list[n].again = [] }
                // The oldest stays the first in the row.
                list[n].again.insert(o, at: list[n].again.firstIndex { $0.at > o.at } ?? list[n].again.count)
            }
            // (Files are counted as they arrive. One that is put off has been counted already.)
            if list[n].plan.rhythm.event?.kind != .file { while list[n].again.count > PlanBook.room(list[n].plan) { list[n].again.removeFirst(); spill(n) } }
            save()
        }
    }

    // MARK: the file

    private func load() {
        lock.withLock {
            guard let file else { return }
            guard let d = try? Data(contentsOf: file) else {
                if let a = try? FileManager.default.attributesOfItem(atPath: file.path) { trouble = "Your plans could not be read."; aside(file); if let l = read(spare(file)) { take(l, a[.modificationDate] as? Date ?? clock()); trouble = "Your list of plans could not be read. An earlier copy is in its place."; save() } }
                // Closed between putting the old file aside and writing the new one: the copy is all there is.
                else if let a = try? FileManager.default.attributesOfItem(atPath: spare(file).path), let l = read(spare(file)) { take(l, a[.modificationDate] as? Date ?? clock()); save() }
                return
            }
            if let l = PlanBook.decode(d) {
                take(l, .distantPast)
                if l.plans.contains(where: { $0.v == nil }) { copy(d); trouble = "One of your plans could not be read. It was put aside." }
            } else {
                // Damaged. The state before the last change is there: what has come up to then has been handed out.
                let when = (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate]) as? Date ?? clock()
                aside(file)
                if let l = read(spare(file)) { take(l, when); trouble = "Your list of plans was damaged. An earlier copy is in its place." } else { trouble = "Your list of plans was damaged and has been put aside." }
            }
            let now = clock()
            for n in list.indices {
                // Closed in the middle of it.
                for i in list[n].plan.runs.indices where list[n].plan.runs[i].state == "going" {
                    list[n].plan.runs[i].state = "failed"; list[n].plan.runs[i].said = "Claude9 was closed in the middle of it."; list[n].plan.runs[i].ended = now
                }
                // Handed out and not begun: once more. Of a time only the newest; of files each one.
                let files = list[n].plan.rhythm.event?.kind == .file
                if files || list[n].again.isEmpty { for o in files ? list[n].open[...] : list[n].open.suffix(1) { list[n].again.append(.init(at: o.at, what: o.what, until: files ? o.at.addingTimeInterval(-1) : o.at)) } }
                list[n].open = []
            }
            // What is over stays in the list for a week, for what came of it.
            list.removeAll { over($0) && ($0.plan.runs.last?.at ?? $0.plan.made) < now.addingTimeInterval(-7 * 86_400) }
            save()
        }
    }
    private static func decode(_ d: Data) -> ShelfIn? { let j = JSONDecoder(); j.dateDecodingStrategy = .secondsSince1970; return try? j.decode(ShelfIn.self, from: d) }
    private func read(_ u: URL) -> ShelfIn? { (try? Data(contentsOf: u)).flatMap(PlanBook.decode) }
    private func take(_ s: ShelfIn, _ seen: Date) {
        list = []
        for k in s.plans.compactMap(\.v).prefix(PlanBook.most) where index(k.plan.id) == nil { var k = k; if seen > .distantPast { if let l = k.plan.left, l > 0, k.plan.rhythm.unit != .event, k.plan.rhythm.last(after: k.seen, to: seen, in: cal) != nil { k.plan.left = l - 1 }; k.seen = max(k.seen, seen); k.open = []; k.again = [] }; list.append(k) }
        counter = max(s.counter ?? 0, list.map(\.plan.id).max() ?? 0); _paused = s.paused
    }
    private func spare(_ f: URL) -> URL { f.appendingPathExtension("before") }
    private func aside(_ f: URL) { let to = f.appendingPathExtension("damaged"); try? FileManager.default.removeItem(at: to); try? FileManager.default.moveItem(at: f, to: to) }
    private func copy(_ d: Data) { if let file { _ = PlanBook.write(d, file.appendingPathExtension("damaged")) } }

    /// Told after every change, on a background thread: the time for `soonest` may be another one now.
    var onChange: (() -> Void)? { get { lock.withLock { _onChange } } set { lock.withLock { _onChange = newValue } } }
    private var _onChange: (() -> Void)?

    /// Written next to it, readable only by the person, and put in its place in one step. On a full disk the old one stays, and
    /// the next change, or the next `due`, tries again.
    private func save() {
        if let f = _onChange { DispatchQueue.global(qos: .utility).async(execute: f) }
        guard let file else { return }
        let j = JSONEncoder(); j.dateEncodingStrategy = .secondsSince1970; j.outputFormatting = [.sortedKeys]
        guard let d = try? j.encode(Shelf(counter: counter, paused: _paused, plans: list)) else { unsaved = true; return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // The state before is kept as a second name of the old file: no copying.
        let was = spare(file).path
        if FileManager.default.fileExists(atPath: file.path) { let t = was + ".new"; unlink(t); if link(file.path, t) == 0 { rename(t, was) } }
        unsaved = !PlanBook.write(d, file)
        if unsaved { trouble = "Your plans could not be saved. Is the disk full?" } else if trouble?.hasPrefix("Your plans could not be saved") ?? false { trouble = nil }
    }
    private static func write(_ d: Data, _ to: URL) -> Bool {
        let t = to.path + ".new"
        unlink(t)
        let f = open(t, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard f >= 0 else { return false }
        var ok = d.withUnsafeBytes { (b: UnsafeRawBufferPointer) -> Bool in
            var at = 0
            while at < b.count { let n = Darwin.write(f, b.baseAddress! + at, b.count - at); if n < 0 { if errno == EINTR { continue }; return false }; at += n }
            return true
        }
        ok = fsync(f) == 0 && ok
        close(f)
        if ok, rename(t, to.path) == 0 { return true }
        unlink(t); return false
    }
}

// MARK: - files that arrive

/// A file in a folder that a plan, or a {"later"} step, looks into.
struct FolderFile {
    var path: String
    var key: String                 // its name and when it was written: written anew it is another one
    var size: Int64
    var changed: Date               // when it was written, or came into this folder (a copy keeps the old date of the file)
    /// The file itself, whatever becomes of it: renamed it keeps its number, and an app that puts a new file in its place with
    /// every save keeps its name and the date it was made. Known under one of them, it is known.
    var same: [String]
    var made: Date, written: Date, came: Date
    var whole: Bool                 // not empty, and nothing beside it says that it is still being loaded

    /// What an app only keeps for itself, or has not finished: ~$Budget.xlsx, Report.pdf.part
    static func ignored(_ name: String) -> Bool { name.hasPrefix(".") || name.hasPrefix("~$") || ["crdownload", "download", "part", "partial", "tmp"].contains((name as NSString).pathExtension.lowercased()) }
    /// `last`: when the file of that name was written. What lies beside it for longer is left over from a download that was given up.
    static func loading(_ name: String, _ all: Set<String>, last: (String) -> Date?) -> Bool {
        ["part", "crdownload", "download", "partial"].contains { let n = name + "." + $0; return all.contains(n) && (last(n) ?? Date()).timeIntervalSinceNow > -120 }
    }
    /// A name may be written in two ways (ü).
    static func fits(_ pattern: String, _ name: String) -> Bool { fnmatch(pattern.lowercased().precomposedStringWithCanonicalMapping, name.lowercased().precomposedStringWithCanonicalMapping, 0) == 0 }
}
/// What has arrived in a folder since it was first looked at.
struct FolderWatch {
    var changed: Date                       // the folder, at the last look. .distantPast: it is not there yet
    let begun: Date
    private var known: Set<String> = [], growing: [String: (size: Int64, since: Date, last: Date)] = [:]

    /// The first look: what is there already has not just arrived. `since`: except for what has come since then, while nobody could look.
    init(_ l: [FolderFile], changed: Date, since: Date?, now: Date) {
        self.changed = changed; begun = now
        for x in l {
            // (An old file that was only written in meanwhile has not arrived. One has that was still being loaded then, or is now.)
            let new = since.map { x.came > $0 || x.written > $0 && x.made > $0.addingTimeInterval(-3600) } ?? false
            if new || !x.whole && abs(now.timeIntervalSince(x.written)) < 3600 { grows(x, now) } else { known.formUnion(x.same) }
        }
    }
    /// Something is still on its way: the folder has to be looked at although nothing in it seems to change. What does not move
    /// for minutes (an empty file, a download that has stopped) is looked at less often.
    func open(_ beat: Int, _ now: Date) -> Bool { !growing.isEmpty && (beat % 10 == 0 || growing.values.contains { abs(now.timeIntervalSince($0.since)) < 300 }) }
    /// Up to here everything has been dealt with, for the next start of Claude9. What is just arriving has not been.
    /// (Not further back than needed: what came before that, and has been dealt with, would come a second time.)
    func upTo(_ now: Date) -> Date { growing.values.map(\.last).min().map { min(max($0, now.addingTimeInterval(-300)).addingTimeInterval(-0.01), now) } ?? now }
    /// One that is not whole will be written once more, and is found by that.
    private mutating func grows(_ x: FolderFile, _ now: Date) { growing[x.same[0]] = (x.size, now, x.whole ? x.changed : .distantFuture) }
    /// Those that are here now, whole, and were not known: each one once, the oldest first.
    mutating func look(_ l: [FolderFile], now: Date) -> [String] {
        var new: [FolderFile] = []
        for x in l {
            let id = x.same[0]
            if x.same.contains(where: known.contains) { known.formUnion(x.same); growing[id] = nil; continue }
            guard let g = growing[id], g.size == x.size else { grows(x, now); continue }
            // Nothing has been added for six seconds: a program that writes may pause for a moment.
            guard x.whole, abs(now.timeIntervalSince(g.since)) >= 5.5, abs(now.timeIntervalSince(x.written)) >= 5 else { continue }
            growing[id] = nil; known.formUnion(x.same); new.append(x)
        }
        let there = Set(l.flatMap(\.same))
        known.formIntersection(there); growing = growing.filter { there.contains($0.key) }
        return new.sorted { $0.came < $1.came }.map(\.path)
    }
}
private extension NSRecursiveLock { func withLock<T>(_ f: () throws -> T) rethrows -> T { lock(); defer { unlock() }; return try f() } }

// MARK: - what people say

/// No AI: only what is certain. Anything else is nil, and Claude gets the sentence.
///
/// A sentence is taken when it is a time and something for Claude9 to do, and nothing besides: the time at its beginning
/// or at its end, and a verb of Claude9’s work in front of the rest. Where the time may belong to a thing (a meeting on
/// Friday, a table for tomorrow, the weather tomorrow), it is not taken.
enum PlanWords {
    struct Found: Equatable {
        var rhythm: Rhythm; var task: String; var name: String
        /// “When I’m back, …” is meant once; “whenever I come back, …” is not.
        var left: Int? = nil
    }

    static func plan(_ text: String, now: Date, in c: Calendar) -> Found? {
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard said.count >= 8, said.count <= 400, !said.contains(where: \.isNewline), !said.contains("?") else { return nil }
        var s = Sentence(said, PlanClock(c), now, c.timeZone.identifier)
        return s.found(c)
    }
    /// “Send this file to Anna at 5” is about something in front of the person now. By then something else is there, so Claude,
    /// who sees it now, has to name it. After an event “it” is what has just come.
    static func points(_ f: Found) -> Bool {
        if f.rhythm.event?.kind == .file { return false }
        let w = f.task.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" }.map(String.init)
        let time: Set = ["week", "month", "morning", "afternoon", "evening", "year", "quarter", "weekend", "woche", "jahr"]
        for (i, x) in w.enumerated() {
            let next = i + 1 < w.count ? String(w[i + 1].prefix { $0.isLetter }) : ""        // “this week’s numbers”
            if ["this", "these", "those", "here", "selected", "diese", "diesen", "dieses", "dieser", "hier"].contains(x), !time.contains(next) { return true }
            if ["current", "aktuelle", "aktuellen"].contains(x), ["window", "tab", "page", "file", "document", "mail", "email", "fenster", "seite", "datei", "dokument"].contains(next) { return true }
        }
        return f.rhythm.unit != .event && w.prefix(3).contains { ["it", "them", "that"].contains($0) }
    }
    /// A plan for the list out of what was said.
    static func make(_ f: Found, now: Date) -> Plan { Plan(name: f.name, task: f.task, rhythm: f.rhythm, how: .auto, missed: missed(f.task, f.rhythm), made: now, left: f.left, own: f.task) }
    /// What only makes sense at its time is left out when the Mac was asleep: opening, playing, switching something, and what
    /// comes every few minutes anyway.
    static func missed(_ task: String, _ r: Rhythm) -> Plan.Missed {
        if r.unit == .minutes { return .skip }
        let w = Sentence.split(task).first.map { $0.s } ?? ""
        return ["open", "launch", "start", "play", "pause", "stop", "close", "quit", "turn", "switch", "lock", "mute", "unmute", "shut", "sleep", "restart", "hide", "set", "join"].contains(w) ? .skip : .once
    }

    /// “every …” as words, all of it. No task.
    static func rhythm(_ text: String, now: Date, in c: Calendar) -> Rhythm? {
        var s = Sentence(text, PlanClock(c), now, c.timeZone.identifier)
        guard let (w, e) = s.phrase(0), e == s.t.count, w.back else { return nil }
        s.anyHour = true
        guard var r = s.rhythm(w, c) else { return nil }
        if !w.clocked { r.times = [] }          // nobody has named an hour: whoever asks has to
        return r
    }
    /// A time of day as it is written on a 24-hour clock: 17:30, 8, 8:00, 8am, noon.
    static func strict(_ s: String) -> Int? {
        let t = Sentence.split(s)
        guard !t.isEmpty, let (k, e) = Sentence(tokens: t).clock(0), e == t.count else { return nil }
        return k.sure ? k.m : k.raw
    }
    static func weekday(_ s: String) -> Int? { Sentence.days[s.trimmingCharacters(in: CharacterSet(charactersIn: ". "))].map { $0 > 0 ? $0 : -$0 } }

    /// A short title: “Summarise my unread mail”.
    static func name(_ task: String) -> String {
        var w = (task.split(whereSeparator: \.isNewline).first.map(String.init) ?? "").split(separator: " ").map(String.init)
        // The first thing it says is enough: “check my mail and tell me what matters”.
        if let n = w.indices.first(where: { $0 >= 2 && (["and", "then"].contains(w[$0].lowercased()) || w[$0 - 1].hasSuffix(",") || w[$0 - 1].hasSuffix(";") || w[$0 - 1].hasSuffix(":")) }), n >= 3 { w = Array(w.prefix(n)) }
        var out = "", cut = false
        for x in w { if !out.isEmpty, out.count + x.count > 40 { cut = true; break }; out += (out.isEmpty ? "" : " ") + x }
        while cut, let l = out.split(separator: " ").last, out.contains(" "), ["and", "the", "a", "an", "to", "of", "in", "on", "for", "with", "my", "from", "into", "or", "if", "it's", "at", "by"].contains(l.lowercased()) { out = String(out.dropLast(l.count + 1)) }
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:.–—-!"))
        if out.count > 60 { out = String(out.prefix(59)) + "…" }
        return out.prefix(1).uppercased() + out.dropFirst()
    }

    enum Order: Equatable {
        case list, run(Int), pause(Int?, until: Date?), resume(Int?), skip(Int), remove(Int), time(Int, Rhythm), what(Int) /* what came of it */
    }
    static func order(_ text: String, plans: [Plan], now: Date, in c: Calendar) -> Order? {
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard said.count >= 4, said.count <= 160, !said.contains(where: \.isNewline) else { return nil }
        var s = Sentence(said, PlanClock(c), now, c.timeZone.identifier)
        return s.order(plans, c)
    }
}

/// One sentence, word by word.
struct Sentence {
    struct Tok { var s: String, r: Range<String.Index>, comma = false, colon = false }
    private(set) var t: [Tok]
    let text: String, k: PlanClock, now: Date, zone: String, deutsch: Bool
    /// Claude has written it: “at 6” is six in the morning.
    var anyHour = false

    init(_ text: String, _ k: PlanClock, _ now: Date, _ zone: String) { self.text = text; self.k = k; self.now = now; self.zone = zone; t = Sentence.split(text); deutsch = Sentence.isGerman(text.lowercased().split { !$0.isLetter }.map(String.init)) }
    init(tokens: [Tok]) { text = ""; k = PlanClock(Calendar(identifier: .gregorian)); now = Date(timeIntervalSince1970: 0); zone = "GMT"; t = tokens; deutsch = false }

    // MARK: words

    private static let slips: [String: String] = {
        var d: [String: String] = [:]
        for l in ["every: evry evrey evey evryy ervery eveery eevry everry evrery", "everyday: evryday everday evreyday eveyday", "tomorrow: tmrw tmr tmrow tomorow tommorow tommorrow tomorrw tomoro tomorro tomrrow tomarrow 2moro 2morrow tomorrrow tomorroww",
                  "tonight: tonite tonigt tongiht 2nite tonght", "morning: mornin mornng moring mroning morining mornig monring morng", "evening: evenin evning eveing evenning", "afternoon: afternon aftrnoon afternnon arvo", "night: nite nigth",
                  "weekday: wekday weekdy weekady weekdday weeday", "weekdays: wekdays weekdys weekadys weekdayz weedays", "weekend: wekend weeknd", "minutes: minuts mintues minutse minuets mins minute's minites", "minute: minut mintue min", "hours: hrs hors huors", "hour: hr hor huor", "o'clock: oclock o’clock",
                  "monday: munday mondy monady", "tuesday: teusday tuseday tuesdy tusday", "wednesday: wensday wednsday wedensday wendesday wednesay wedsday", "thursday: thrusday thurday thersday thursdy thusday", "friday: firday fryday fridy friady", "saturday: saterday satuday satruday saturdy", "sunday: sundy suday",
                  "when: whn wehn wen", "whenever: whenver wheneva whenevr whenerver", "open: opne opn oepn", "check: chek chekc cehck chcek chck", "show: shwo hsow", "send: sned", "summarise: sumarise summerise sumarize summerize sumarrise summarise summaries", "please: pls plz plese pleas", "clean: claen celan cleen", "back: bakc", "back up: backup back-up", "cleanup: clean-up", "i've: ive", "don't: dont", "what's: whats", "there's: theres",
                  "month: mnth monht", "week: wek", "weeks: weks", "half: haf", "download: donwload downlaod", "downloads: donwloads downlaods dowloads downlods", "start: strat satrt", "launch: lanch", "update: updaet udpate", "between: betwen bewteen beetween", "whatever: "] {
            let p = l.components(separatedBy: ": ")
            for w in p[1].split(separator: " ") where w != p[0] { d[String(w)] = p[0] }
        }
        return d
    }()
    /// The words that matter here, for what is mistyped in a way that is not in the list above.
    private static let targets = "every everyday monday tuesday wednesday thursday friday saturday sunday morning evening afternoon tomorrow tonight weekday weekdays weekend minute minutes midnight whenever between weekly monthly hourly summarise check clean delete remove cancel pause resume download downloads backup refresh screenshot schedule scheduled".split(separator: " ").map { Array($0) }
    /// Words that exist and are only a letter or two away from one of those (looked up in the system’s word list).
    private static let real = set("ever evert emery everyman wherever whatever whoever whomever whichever wheeler workdays workday mourning moaning mooning submarine summarily summary eventing clear clan cleat clap chock chuck cheek chick checky checker cleaner deplete depletes parse passe cause sundae sundry sturdy weakly hurly hourglass monthly removal remote remover cancer chancel resumes minuet downside downhill download backus schedular scheduler refreshing thermal minuten stunden starte")
    /// How many slips lie between two words: a letter too many, too few, another one, or two that have changed places.
    static func slipsBetween(_ a: [Character], _ b: [Character]) -> Int {
        var old = [Int](), row = Array(0...b.count)
        for i in 1...max(a.count, 1) where !a.isEmpty {
            var next = [i] + [Int](repeating: 0, count: b.count)
            for j in 1...max(b.count, 1) where !b.isEmpty {
                next[j] = min(row[j] + 1, next[j - 1] + 1, row[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { next[j] = min(next[j], old[j - 2] + 1) }
            }
            old = row; row = next
        }
        return row[b.count]
    }
    private static func mended(_ s: String) -> String {
        guard (4...13).contains(s.count), s.allSatisfy(\.isLetter), !real.contains(s), german[s] == nil, days[s] == nil, units[s] == nil, parts[s] == nil, !verbs.contains(s), !things.contains(s) else { return s }
        let a = Array(s)
        var best: String?, least = 9
        for t in targets where a[0] == t[0] {
            let most = t.count >= 8 ? 2 : 1
            guard abs(t.count - a.count) <= most else { continue }
            // “checks”, “cleaned”, “cancelled” are no mistakes.
            if a.starts(with: t), ["s", "d", "ed", "r", "er", "ly", "ing"].contains(String(a.dropFirst(t.count))) { return s }
            let n = slipsBetween(a, t)
            if n == 0 { return s }
            if n <= most, n <= least { best = n == least ? nil : String(t); least = n }
        }
        return best ?? s
    }
    /// German words, one for one. They are looked up only in a sentence that is German: `isGerman`.
    private static let german: [String: String] = {
        var d: [String: String] = [:]
        let table: [String] = ["every: jeden jede jedes jeder jedem alle", "daily: täglich taeglich", "weekly: wöchentlich woechentlich", "monthly: monatlich", "hourly: stündlich stuendlich", "day: tag", "days: tage tagen", "weekday: werktag wochentag arbeitstag", "weekdays: werktags wochentags werktagen wochentagen arbeitstagen", "weekend: wochenende", "weekends: wochenenden",
                  "week: woche", "weeks: wochen", "month: monat monats", "months: monate monaten", "year: jahr", "hour: stunde", "hours: stunden", "minute: minute", "minutes: minuten", "seconds: sekunden", "at: um gegen", "o'clock: uhr", "today: heute", "overmorrow: übermorgen uebermorgen", "morning: früh frueh vormittag", "evening: abend", "afternoon: nachmittag", "night: nacht", "noon: mittag", "midnight: mitternacht",
                  "monday: montag", "tuesday: dienstag", "wednesday: mittwoch", "thursday: donnerstag", "friday: freitag", "saturday: samstag sonnabend", "sunday: sonntag", "mondays: montags", "tuesdays: dienstags", "wednesdays: mittwochs", "thursdays: donnerstags", "fridays: freitags", "saturdays: samstags sonnabends", "sundays: sonntags",
                  "january: januar jänner", "february: februar", "march: märz maerz", "may: mai", "june: juni", "july: juli", "october: oktober", "december: dezember",
                  "and: und", "please: bitte", "two: zwei", "three: drei", "four: vier", "five: fünf fuenf", "six: sechs", "seven: sieben", "eight: acht", "nine: neun", "ten: zehn", "eleven: elf", "twelve: zwölf zwoelf", "fifteen: fünfzehn", "twenty: zwanzig", "thirty: dreißig dreissig", "a: ein eine einer einem einen", "on: am an", "between: zwischen", "from: von", "until: bis", "starting: ab", "except: außer ausser", "next: nächsten nächste nächster naechsten", "coming: kommenden", "this: diesen dieses diese", "then: dann"]
        for l in table {
            let p = l.components(separatedBy: ": ")
            for w in p[1].split(separator: " ") { d[String(w)] = p[0] }
        }
        return d
    }()
    /// What says something else together than word for word. The longer ones first.
    private static let germanPhrases: [([String], [String])] = {
        let table: [(String, String)] = [
        ("am letzten tag des monats", "on the last day of every month"), ("am letzten tag jedes monats", "on the last day of every month"), ("am letzten tag im monat", "on the last day of every month"), ("am ende jedes monats", "on the last day of every month"), ("am monatsende", "on the last day of every month"), ("am monatsanfang", "on the 1st of every month"),
        ("in einer halben stunde", "in half an hour"), ("in einer viertelstunde", "in 15 minutes"), ("in einer dreiviertelstunde", "in 45 minutes"), ("in anderthalb stunden", "in 1.5 hours"), ("in eineinhalb stunden", "in 1.5 hours"), ("jede halbe stunde", "every half hour"), ("alle halbe stunde", "every half hour"), ("alle halbe stunden", "every half hour"), ("jede viertelstunde", "every 15 minutes"), ("alle viertelstunde", "every 15 minutes"),
        ("einmal am tag", "every day"), ("einmal pro tag", "every day"), ("einmal in der woche", "once a week"), ("einmal die woche", "once a week"), ("einmal pro woche", "once a week"), ("einmal im monat", "once a month"), ("einmal pro monat", "once a month"), ("einmal pro stunde", "every hour"),
        ("heute abend", "tonight"), ("heute nacht", "tonight"), ("heute morgen", "this morning"), ("heute früh", "this morning"), ("heute mittag", "today noon"), ("heute nachmittag", "this afternoon"), ("jeden mittag", "every day noon"), ("jeden morgen", "every morning"), ("am morgen", "in the morning"), ("am vormittag", "in the morning"), ("am nachmittag", "in the afternoon"), ("am abend", "in the evening"), ("in der früh", "in the morning"), ("in der nacht", "at night"),
        ("am wochenende", "every weekend"), ("an wochenenden", "on weekends"), ("unter der woche", "on weekdays"), ("morgen früh", "tomorrow morning"), ("morgen vormittag", "tomorrow morning"), ("viertel nach", "quarter past"), ("viertel vor", "quarter to"),
        ("jedes monats", "of every month"), ("jeden monats", "of every month"), ("des monats", "of the month"), ("im monat", "of the month"), ("ab jetzt", "from now on"), ("ab sofort", "from now on"), ("von jetzt an", "from now on"), ("jeden zweiten", "every other"), ("jede zweite", "every other"), ("jedes zweite", "every other"), ("jeden dritten", "every third")]
        return table.map { p in (p.0.split(separator: " ").map(String.init), p.1.split(separator: " ").map(String.init)) }
    }()
    private static let germanSigns = set("jeden jede jedes jeder alle werktags wochentags täglich taeglich stündlich stuendlich wöchentlich monatlich montags dienstags mittwochs donnerstags freitags samstags sonntags uhr heute morgen minuten stunde stunden übermorgen montag dienstag mittwoch donnerstag freitag samstag sonntag wenn sobald falls zwischen abends morgens mittags nachts wochenende monat mitternacht das den dem beim meine meinen kannst könntest und mir ich ist nicht dezember januar februar märz oktober öffne zeig zeige prüf prüfe schick schicke mach räum fass lösch lösche")
    /// A sentence with words that only German has.
    static func isGerman(_ l: [String]) -> Bool { l.contains(where: germanSigns.contains) }
    /// Weekdays, 1 = Sunday; those that say “on Mondays” are negative.
    static let days: [String: Int] = {
        var d: [String: Int] = [:]
        for (i, l) in [["sunday", "sun"], ["monday", "mon"], ["tuesday", "tue", "tues"], ["wednesday", "wed", "weds"], ["thursday", "thu", "thur", "thurs"], ["friday", "fri"], ["saturday", "sat"]].enumerated() { for w in l { d[w] = i + 1 }; d[l[0] + "s"] = -(i + 1) }
        return d
    }()
    private static let months: [String: Int] = {
        var d: [String: Int] = [:]
        for (i, m) in Rhythm.monthNames.enumerated() { d[m.lowercased()] = i + 1; d[String(m.prefix(3)).lowercased()] = i + 1 }
        d["sept"] = 9; return d
    }()
    private static let units: [String: Int] = {       // seconds; days and more are negative
        var d: [String: Int] = [:]
        for (l, n) in [("minute minutes min", 60), ("hour hours", 3600), ("day days", -1), ("week weeks", -7), ("month months", -30), ("year years", -365)] { for w in l.split(separator: " ") { d[String(w)] = n } }
        return d
    }()
    private static let ones = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
    private static let tens = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50]
    private static let nths = ["first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9, "tenth": 10, "fifteenth": 15, "twentieth": 20, "thirtieth": 30]

    static func split(_ text: String) -> [Tok] {
        var out: [Tok] = [], i = text.startIndex
        func inside(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "'" || c == "’" }
        func add(_ r: Range<String.Index>) { out.append(Tok(s: text[r].lowercased().replacingOccurrences(of: "’", with: "'"), r: r)) }
        while i < text.endIndex {
            let ch = text[i]
            if ch == "@" { add(i..<text.index(after: i)); i = text.index(after: i); continue }
            guard inside(ch) else {
                if ",;–—".contains(ch), !out.isEmpty { out[out.count - 1].comma = true; if "–—".contains(ch), text.index(after: i) < text.endIndex, inside(text[text.index(after: i)]), i > text.startIndex, inside(text[text.index(before: i)]) { add(i..<text.index(after: i)); out[out.count - 1].s = "-" } }
                if ":\"“”„«»(){}[]=<>".contains(ch) { if out.isEmpty { out.append(Tok(s: ":", r: i..<text.index(after: i))) } else { out[out.count - 1].colon = true } }
                i = text.index(after: i); continue
            }
            var j = i
            // A sign inside a word belongs to it: 8:30, a.m., report.pdf, check-in, 1/2.
            while j < text.endIndex {
                let n = text.index(after: j)
                if inside(text[j]) { j = n } else if ".:-/_&+%".contains(text[j]), n < text.endIndex, inside(text[n]) { j = n } else { break }
            }
            add(i..<j); i = j
        }
        // One word that is two, and two that belong together.
        var l: [Tok] = []
        for (n, x) in out.enumerated() {
            var y = x
            y.s = x.s.hasPrefix("'") ? String(x.s.dropFirst()) : x.s
            if y.s.hasSuffix("'") { y.s.removeLast() }
            y.s = slips[y.s] ?? mended(y.s)
            func two(_ a: String, _ b: String) { var p = y, q = y; p.s = a; p.comma = false; p.colon = false; q.s = b; l.append(p); l.append(q) }
            if y.s == "everyday" { two("every", "day"); continue }
            if y.s == "back up", n + 1 < out.count { y.s = "backup" } else if y.s == "back up" { y.s = "backup" }
            if y.s == "a.m" || y.s == "p.m" { y.s = y.s == "a.m" ? "am" : "pm" }
            // 20min, 2h, 45mins
            let digits = y.s.prefix { $0.isNumber }, tail = String(y.s.dropFirst(digits.count))
            if !digits.isEmpty, digits.count < 5, ["min", "sec", "secs", "seconds", "mins", "minutes", "minute", "h", "hr", "hrs", "hours", "hour", "days", "weeks"].contains(tail) { two(String(digits), tail == "h" ? "hours" : slips[tail] ?? tail); continue }
            // mon-fri, 9-17
            let half = y.s.components(separatedBy: "-")
            if half.count == 2, days[half[0]] != nil && days[half[1]] != nil || [half[0], half[1]].allSatisfy({ h in h.first?.isNumber == true && h.allSatisfy { $0.isNumber || ":.apm".contains($0) } }) {
                var p = y; p.comma = false; p.colon = false; p.s = half[0]; l.append(p); p.s = "-"; l.append(p); p = y; p.s = half[1]; l.append(p); continue
            }
            l.append(y)
        }
        // working day, week day, 8 o clock
        for n in l.indices.reversed() where n + 1 < l.count {
            if ["work", "working", "business", "week"].contains(l[n].s), ["day", "days"].contains(l[n + 1].s), n > 0, ["every", "each", "on", "all"].contains(l[n - 1].s) { join(&l, n, 2, l[n + 1].s == "day" ? "weekday" : "weekdays") }
            else if l[n].s == "o", l[n + 1].s == "clock" { join(&l, n, 2, "o'clock") }
        }
        // “back up my files” and “backup my files” are the same.
        var i2 = 0
        while i2 + 1 < l.count { if l[i2].s == "back", l[i2 + 1].s == "up" { join(&l, i2, 2, "backup") }; i2 += 1 }
        return translated(l)
    }
    private static func join(_ l: inout [Tok], _ i: Int, _ n: Int, _ s: String) {
        let z = l[i + n - 1]
        l[i] = Tok(s: s, r: l[i].r.lowerBound..<z.r.upperBound, comma: z.comma, colon: z.colon)
        l.removeSubrange(i + 1..<i + n)
    }
    /// German words for times in English, each with its place in the sentence.
    private static func translated(_ l: [Tok]) -> [Tok] {
        guard isGerman(l.map(\.s)) else { return l }
        var out: [Tok] = [], i = 0
        func at(_ n: Int) -> String { n >= 0 && n < l.count ? l[n].s : "" }
        /// `n` words of it become these.
        func put(_ words: [String], _ n: Int) {
            let r = l[i].r.lowerBound..<l[i + n - 1].r.upperBound
            for (k, w) in words.enumerated() { let end = k == words.count - 1; out.append(Tok(s: w, r: r, comma: end && l[i + n - 1].comma, colon: end && l[i + n - 1].colon)) }
            i += n
        }
        let ordinal = ["ersten": 1, "erste": 1, "zweiten": 2, "dritten": 3, "fünfzehnten": 15, "zwanzigsten": 20]
        /// am 15., am ersten, jeden 1. und 15.
        func date(_ n: Int) -> Int? {
            guard let d = ordinal[at(n)] ?? (at(n).count < 3 ? Int(at(n)) : nil), (1...31).contains(d) else { return nil }
            let after = at(n + 1), before = at(n - 1)
            if ["uhr", "minuten", "stunden", "tage", "tagen", "wochen", "monate", "monaten"].contains(after) || days[german[after] ?? after] != nil { return nil }
            return before == "am" || before == "jeden" || before == "und" && date(n - 2) != nil ? d : nil
        }
        while i < l.count {
            if let (from, to) = germanPhrases.first(where: { p in p.0.indices.allSatisfy { at(i + $0) == p.0[$0] } }) { put(to, from.count); continue }
            let s = l[i].s, before = at(i - 1), clock = before == "uhr" || before.first?.isNumber == true || german[before].map(ones.contains) ?? false
            let onDay = days[german[before] ?? before] != nil
            if let d = date(i) { put([nth(d)], 1); continue }
            switch s {
            case "morgen": put([onDay ? "morning" : "tomorrow"], 1)
            case "halb": // halb neun: 8:30
                if let h = number(german[at(i + 1)] ?? at(i + 1)), (1...12).contains(h) { put(["\((h + 10) % 12 + 1):30"], 2) } else { put([s], 1) }
            case "morgens", "vormittags": put(clock ? ["in", "the", "morning"] : onDay ? ["morning"] : ["every", "morning"], 1)
            case "nachmittags": put(clock ? ["in", "the", "afternoon"] : onDay ? ["afternoon"] : ["every", "afternoon"], 1)
            case "abends": put(clock ? ["in", "the", "evening"] : onDay ? ["evening"] : ["every", "evening"], 1)
            case "nachts": put(clock ? ["at", "night"] : onDay ? ["night"] : ["every", "night"], 1)
            case "mittags": put(["every", "day", "noon"], 1)
            case "vor" where clock && number(german[at(i + 1)] ?? at(i + 1)) != nil: put(["to"], 1)
            case "nach" where clock && number(german[at(i + 1)] ?? at(i + 1)) != nil: put(["past"], 1)
            case "jeweils": i += 1
            case "immer" where at(i + 1) != "wenn": i += 1
            default: put([german[s] ?? s], 1)
            }
        }
        return out
    }
    private static func nth(_ n: Int) -> String { Rhythm.nth(n) }
    private static func number(_ s: String) -> Int? { if let n = Int(s), s.count < 5 { return n }; return ones.firstIndex(of: s) }

    private func w(_ i: Int) -> String { i >= 0 && i < t.count ? t[i].s : "" }
    /// A number, in figures or in words.
    private func num(_ i: Int) -> (n: Int, next: Int)? {
        if let n = Sentence.number(w(i)) { return (n, i + 1) }
        if let n = Sentence.tens[w(i)] { if let o = Sentence.ones.firstIndex(of: w(i + 1)), (1...9).contains(o) { return (n + o, i + 2) }; return (n, i + 1) }
        let p = w(i).split(separator: "-").map(String.init)
        if p.count == 2, let n = Sentence.tens[p[0]], let o = Sentence.ones.firstIndex(of: p[1]), (1...9).contains(o) { return (n + o, i + 1) }
        return nil
    }
    /// 1st, 15th, first, 24.
    private func nth(_ i: Int) -> Int? {
        let s = w(i)
        if let n = Sentence.nths[s] { return n }
        for e in ["st", "nd", "rd", "th"] where s.hasSuffix(e) { if let n = Int(s.dropLast(2)), (1...31).contains(n) { return n } }
        return nil
    }

    // MARK: times of day

    /// `raw`: as it was said. `sure`: nobody can take it for the other half of the day. `m`: then the minute of the day.
    struct Clock { var raw: Int, sure = false; var m: Int { raw } }
    enum Part { case morning, noon, afternoon, evening, night }
    private static let parts: [String: Part] = ["morning": .morning, "mornings": .morning, "afternoon": .afternoon, "afternoons": .afternoon, "evening": .evening, "evenings": .evening, "night": .night, "nights": .night]
    private static let usual: [Part: Int] = [.morning: 480, .noon: 720, .afternoon: 900, .evening: 1080, .night: 1320]

    /// The time that stands at `i`: 8, 8:30, 7am, half past eight, noon.
    func clock(_ i: Int) -> (Clock, Int)? {
        let s = w(i)
        if ["noon", "midday", "lunchtime"].contains(s) { return (Clock(raw: 720, sure: true), i + 1) }
        if s == "midnight" { return (Clock(raw: 0, sure: true), i + 1) }
        // half past eight, quarter to nine, ten past 7
        var part: Int?, j = i
        if s == "half", w(i + 1) == "past" { part = 30; j = i + 1 }
        else {
            let q = s == "a" && w(i + 1) == "quarter" ? i + 1 : i
            if w(q) == "quarter" { part = 15; j = q + 1 }
            else if let (n, e) = num(i), (1...59).contains(n) { let e = ["minutes", "minute"].contains(w(e)) ? e + 1 : e; if ["past", "to"].contains(w(e)), n % 5 == 0 || e > i + 1 { part = n; j = e } }
        }
        if let part, ["past", "to"].contains(w(j)) {
            guard let (h, e) = num(j + 1), (1...12).contains(h) else { return nil }
            var m = h * 60 + (w(j) == "past" ? part : -part); if m < 60 { m += 720 }
            return half(m, e)
        }
        // 8, 8:30, 8.30, 0830, 8am, 8:30pm, 8h30
        var body = s, half = ""
        for e in ["am", "pm"] where body.hasSuffix(e) && body.first?.isNumber == true { body.removeLast(2); half = e }
        if body.first?.isNumber == true {
            let p = body.split(whereSeparator: { ":.h".contains($0) }).map(String.init)
            guard (1...2).contains(p.count), p.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }) else { return nil }
            var h: Int, m = 0
            if p.count == 2 { guard p[0].count <= 2, p[1].count == 2, let a = Int(p[0]), let b = Int(p[1]) else { return nil }; h = a; m = b }
            else if p[0].count == 4 && half.isEmpty && (p[0].hasPrefix("0") || ["hours", ""].contains(w(i + 1)) || true), p[0].count == 4 { let n = Int(p[0]) ?? 9999; h = n / 100; m = n % 100; guard h < 21 || m % 5 == 0 else { return nil } }
            else { guard p[0].count <= 2, let a = Int(p[0]) else { return nil }; h = a }
            guard h <= 24, m < 60, h < 24 || m == 0 else { return nil }
            var e = i + 1
            if ["o'clock"].contains(w(e)) { e += 1; if p.count == 1, half.isEmpty, let (x, y) = num(e), (1...59).contains(x), w(e).count == 2 { m = x; e = y } }
            if !half.isEmpty { guard (1...12).contains(h) else { return nil }; return (Clock(raw: h % 12 * 60 + m + (half == "pm" ? 720 : 0), sure: true), e) }
            if h == 24 { h = 0 }
            let sure = h > 12 || h == 0 || p[0].count >= 2 && p[0].hasPrefix("0")
            return sure ? (Clock(raw: h * 60 + m, sure: true), e) : self.half(h * 60 + m, e)
        }
        // eight, eight thirty, eight oh five
        guard let h = Sentence.ones.firstIndex(of: s), (1...12).contains(h) else { return nil }
        var m = 0, e = i + 1
        if w(e) == "o'clock" { e += 1 }
        else if let (n, x) = num(e), (10...59).contains(n), Sentence.units[w(x)] == nil { m = n; e = x }
        else if ["oh", "o"].contains(w(e)), let n = Sentence.ones.firstIndex(of: w(e + 1)), (1...9).contains(n) { m = n; e += 2 }
        return self.half(h * 60 + m, e)
    }
    /// am, pm, “in the morning”.
    private func half(_ m: Int, _ e: Int) -> (Clock, Int) {
        if ["am", "pm"].contains(w(e)) { return (Clock(raw: m % 720 + (w(e) == "pm" ? 720 : 0), sure: true), e + 1) }
        if w(e) == "in", w(e + 1) == "the", let p = Sentence.parts[w(e + 2)], let x = Sentence.settled(Clock(raw: m), p) { return (Clock(raw: x, sure: true), e + 3) }
        if w(e) == "at", w(e + 1) == "night", let x = Sentence.settled(Clock(raw: m), .night) { return (Clock(raw: x, sure: true), e + 2) }
        return (Clock(raw: m), e)
    }
    /// Which half of the day is meant. nil: it does not fit, or nobody can tell.
    private static func settled(_ c: Clock, _ p: Part?, any: Bool = false) -> Int? {
        let h = c.raw / 60
        if c.sure {
            switch p {
            case .morning: return h < 12 ? c.raw : nil
            case .afternoon: return (12...18).contains(h) ? c.raw : nil
            case .evening: return h >= 16 ? c.raw : nil
            case .night: return h >= 18 || h < 7 ? c.raw : nil
            default: return c.raw
            }
        }
        switch p {
        case .morning: return h < 12 ? c.raw : nil
        case .afternoon: return h == 12 ? c.raw : h <= 6 ? c.raw + 720 : nil
        case .evening: return (4...11).contains(h) ? c.raw + 720 : nil
        case .night: return h == 12 ? c.raw - 720 : h >= 6 ? c.raw + 720 : c.raw
        default:
            if any { return c.raw }
            // “every weekday at 6” may be either. With minutes it is read off a clock.
            return h == 12 || h >= 7 ? c.raw : h == 6 ? c.raw % 60 == 0 ? nil : c.raw : c.raw + 720
        }
    }

    // MARK: a time

    /// What has been said about when, so far.
    struct When {
        var unit: Rhythm.Unit?, every = 1
        var days: Set<Int> = [], dates: [Int] = [], times: [Clock] = [], part: Part?
        var between: [Clock]?, day: Int?, tonight = false, after: Double?, month: Int?, hoursOn = false, quarter = false
        var from: Int?, to: Int?
        /// “twice a day at 9 and 17”: so many times have to be named. “for the next 5 days”: so long, in days or in seconds.
        var count: Int?, days4: Int?, seconds: Double?, toClock: Clock?
        /// It comes back.
        var back: Bool { unit != nil }
        var clocked: Bool { !times.isEmpty || part != nil || tonight }
        var empty: Bool { unit == nil && day == nil && after == nil && times.isEmpty && part == nil }
    }

    /// The longest phrase about time that begins at `i`, and where it ends.
    func phrase(_ i: Int) -> (When, Int)? {
        var x = When(), e = i
        if ["on", "at", "in", "from"].contains(w(i)) == false, w(i) == "and" { return nil }
        while e < t.count {
            if t[max(e - 1, 0)].colon, e > i { break }
            // “first thing tomorrow”, “first thing every morning”
            if w(e) == "first", w(e + 1) == "thing", x.part == nil, x.times.isEmpty { x.part = .morning; e += 2; continue }
            guard let n = but(&x, e) ?? again(&x, e) ?? once(&x, e) ?? hours(&x, e) ?? limits(&x, e) ?? clocks(&x, e) ?? part(&x, e) else { break }
            e = n
        }
        return e > i && !x.empty ? (x, e) : nil
    }

    /// monday, mondays, mon and thu, mon-fri, monday to friday
    private func weekdays(_ i: Int) -> (Set<Int>, plural: Bool, Int)? {
        guard let a = Sentence.days[w(i)] else { return nil }
        var l: Set<Int> = [abs(a)], plural = a < 0, e = i + 1
        if ["-", "to", "through", "thru", "til", "till", "until", "bis"].contains(w(e)), let b = Sentence.days[w(e + 1)] {
            var d = abs(a); while d != abs(b) { d = d % 7 + 1; l.insert(d) }
            return (l, true, e + 2)
        }
        while true {
            var n = e
            if ["and", "&"].contains(w(n)) { n += 1 } else if !t[e - 1].comma, Sentence.days[w(n)] == nil { break }
            if ["and", "on", "every"].contains(w(n)) { n += 1 }
            guard let b = Sentence.days[w(n)] else { break }
            // mon wed fri: a list like that is one that comes back
            l.insert(abs(b)); plural = plural || b < 0 || l.count > 2; e = n + 1
        }
        return (l, plural, e)
    }
    /// the 1st, the 1st and 15th, the first and the last day
    private func dates(_ i: Int) -> ([Int], Int)? {
        var l: [Int] = [], e = i
        while true {
            var n = e
            if !l.isEmpty { if ["and", "&"].contains(w(n)) { n += 1 } else if !t[e - 1].comma { break } }
            if w(n) == "on" { n += 1 }; if w(n) == "the" { n += 1 }
            if w(n) == "last", w(n + 1) == "day" { l.append(-1); e = n + 2 }
            else if let d = nth(n) { l.append(d); e = n + 1; if w(e) == "day" { e += 1 } }
            else { break }
        }
        return l.isEmpty ? nil : (l, e)
    }
    private func ofMonth(_ i: Int) -> Int? {
        if ["of", "in"].contains(w(i)) { if ["every", "each", "the", "a"].contains(w(i + 1)), w(i + 2) == "month" { return i + 3 }; return nil }
        if ["every", "each"].contains(w(i)), w(i + 1) == "month" { return i + 2 }
        return w(i) == "month" ? i + 1 : nil
    }

    /// every day except sunday, daily but not on weekends
    private func but(_ x: inout When, _ i: Int) -> Int? {
        guard let unit = x.unit, unit != .months, x.every == 1 || unit == .minutes || unit == .hours, unit != .weeks || !x.days.isEmpty else { return nil }
        var j = i + 1
        switch w(i) {
        case "except", "excluding", "excepting": if w(j) == "for" { j += 1 }
        case "but", "just": guard w(j) == "not" else { if w(i) == "but" { break }; return nil }; j += 1
        case "apart", "aside": guard w(j) == "from" else { return nil }; j += 1
        case "not": break
        default: return nil
        }
        if w(j) == "on" { j += 1 }; if w(j) == "the" { j += 1 }
        var off: Set<Int> = [], e = j + 1
        if ["weekend", "weekends"].contains(w(j)) { off = [1, 7] } else if w(j) == "weekdays" { off = [2, 3, 4, 5, 6] } else if let (d, _, f) = weekdays(j) { off = d; e = f } else { return nil }
        let left = (x.days.isEmpty ? Set(1...7) : x.days).subtracting(off)
        guard !left.isEmpty else { return nil }
        x.days = left; return e
    }

    /// Something that comes back.
    private func again(_ x: inout When, _ i: Int) -> Int? {
        guard x.day == nil, x.after == nil else { return nil }
        var j = i
        if w(j) == "on" || w(j) == "at", !["on", "at"].contains(w(j + 1)) { j += 1 }
        let on = j > i
        // More about one that has been named: “every week on Monday”, “every 3 months on the 1st”, “every hour on weekdays”
        if x.unit != nil {
            // “every weekday between 9 and 5 every 30 minutes”
            if x.unit == .days || x.unit == .weeks, x.every == 1, x.times.isEmpty, x.part == nil, ["every", "each", "hourly"].contains(w(j)) {
                var y = When()
                if let e = again(&y, j), y.unit == .minutes || y.unit == .hours { x.unit = y.unit; x.every = y.every; x.hoursOn = y.hoursOn; return e }
            }
            if x.days.isEmpty, x.dates.isEmpty, [.weeks, .minutes, .hours].contains(x.unit) || x.unit == .days && x.every > 1 {
                if let (d, p, e) = weekdays(j), on || p { x.days = d; return e }
                if ["weekdays", "workdays"].contains(w(j)) { x.days = [2, 3, 4, 5, 6]; return j + 1 }
                if ["weekends"].contains(w(j)) { x.days = [1, 7]; return j + 1 }
                if ["every", "each"].contains(w(j)), ["weekday", "workday"].contains(w(j + 1)) { x.days = [2, 3, 4, 5, 6]; return j + 2 }
            }
            if x.unit == .months, x.dates.isEmpty {
                if x.every == 12, let (d, m, e) = date(j) { x.dates = [d]; x.month = m; return e }
                if on || w(j) == "the", x.every < 12, let (d, e) = dates(j) { x.dates = d; return ofMonth(e) ?? e }
            }
            return nil
        }
        let s = w(j)
        if let n = ["once": 1, "twice": 2][s] ?? (["times", "x"].contains(w(j + 1)) ? num(j)?.n : nil), n > 0 {
            let e = s == "once" || s == "twice" ? j + 1 : j + 2
            if n > 1, ["a", "per", "each", "every"].contains(w(e)), w(e + 1) == "day" { x.unit = .days; x.count = n; return e + 2 }
        }
        // on the hour
        if s == "every" || s == "each", w(j + 1) == "full", w(j + 2) == "hour" { x.unit = .hours; x.hoursOn = true; return j + 3 }
        if s == "the", w(j + 1) == "top", w(j + 2) == "of", ["the", "every", "each"].contains(w(j + 3)), w(j + 4) == "hour" { x.unit = .hours; x.hoursOn = true; return j + 5 }
        if s == "every", w(j + 1) == "last", w(j + 2) == "day", let e = ofMonth(j + 3) { x.unit = .months; x.dates = [-1]; return e }
        // in the evenings, during the week
        if s == "in", w(j + 1) == "the", w(j + 2).hasSuffix("s"), let p = Sentence.parts[w(j + 2)] { x.unit = .days; x.part = p; return j + 3 }
        if s == "during", w(j + 1) == "the", w(j + 2) == "week" { x.unit = .days; x.days = [2, 3, 4, 5, 6]; return j + 3 }
        if s == "end", w(j + 1) == "of", ["every", "each"].contains(w(j + 2)), w(j + 3) == "month" { x.unit = .months; x.dates = [-1]; return j + 4 }
        if s == "the", ["end", "start", "beginning"].contains(w(j + 1)), w(j + 2) == "of", ["every", "each"].contains(w(j + 3)) {
            if w(j + 4) == "month" { x.unit = .months; x.dates = [w(j + 1) == "end" ? -1 : 1]; return j + 5 }
            if w(j + 4) == "week", w(j + 1) != "end" { x.unit = .weeks; x.days = [2]; return j + 5 }
            return nil
        }
        if let u: (Rhythm.Unit, Int) = ["daily": (.days, 1), "hourly": (.hours, 1), "weekly": (.weeks, 1), "monthly": (.months, 1), "yearly": (.months, 12), "annually": (.months, 12), "quarterly": (.months, 3), "fortnightly": (.weeks, 2)][s] { x.unit = u.0; x.every = u.1; x.quarter = s == "quarterly"; return j + 1 }
        if s == "nightly" { x.unit = .days; x.part = .night; return j + 1 }
        if ["weekdays", "workdays", "weekday", "workday", "weekend", "weekends"].contains(s), s.hasSuffix("s") || Sentence.parts[w(j + 1)] != nil {
            x.unit = .days; x.days = s.hasPrefix("weekend") ? [1, 7] : [2, 3, 4, 5, 6]
            return j + 1
        }
        if s == "once", ["a", "every", "per", "each"].contains(w(j + 1)), let u = Sentence.units[w(j + 2)] {
            x.unit = u == 60 ? .minutes : u == 3600 ? .hours : u == -1 ? .days : u == -7 ? .weeks : .months; if u == -365 { x.every = 12 }
            return j + 3
        }
        if let (d, p, e) = weekdays(j), p { x.unit = .weeks; x.days = d; if d == [2, 3, 4, 5, 6] { x.unit = .days }; return e }
        // The 1st and 15th come back. The 24th alone may be the next one.
        if let (d, e) = dates(j) {
            if let e = ofMonth(e) { x.unit = .months; x.dates = d; return e }
            if d.count > 1, on, Sentence.months[w(e)] == nil { x.unit = .months; x.dates = d; return e }
            return nil
        }
        guard ["every", "each", "all"].contains(s), s != "all" else { return nil }
        var n = j + 1, count = 1, counted = false
        if w(n) == "single" { n += 1 }
        if ["other", "second", "2nd", "alternate"].contains(w(n)), Sentence.units[w(n + 1)] != nil || Sentence.days[w(n + 1)] != nil || w(n + 1) == "weekday" {
            count = 2; counted = true; n += 1
            if w(n - 1) != "other", Sentence.days[w(n)] != nil, ofMonth(n + 1) != nil { return nil }         // the second Tuesday of the month
        } else if ["third", "3rd", "fourth", "4th"].contains(w(n)), [-1, -7, -30].contains(Sentence.units[w(n + 1)] ?? 0) { count = nth(n) ?? 1; counted = true; n += 1 }
        else if w(n) == "couple", w(n + 1) == "of" { count = 2; counted = true; n += 2 }
        else if let (c, e) = num(n), c > 0, Sentence.units[w(e)] != nil { count = c; counted = true; n = e }
        if w(n) == "half", w(n + 1) == "hour" || w(n + 1) == "an" && w(n + 2) == "hour" { x.unit = .minutes; x.every = 30; return n + (w(n + 1) == "an" ? 3 : 2) }
        if w(n) == "quarter" {
            if w(n + 1) == "hour" { x.unit = .minutes; x.every = 15; return n + 2 }
            if ["of", "an"].contains(w(n + 1)) { let h = w(n + 1) == "of" ? n + 3 : n + 2; guard w(h) == "hour" else { return nil }; x.unit = .minutes; x.every = 15; return h + 1 }
            guard !counted else { return nil }
            x.unit = .months; x.every = 3; x.quarter = true; return n + 1
        }
        if let u = Sentence.units[w(n)] {
            // “every minutes”, “every day off” are nothing.
            guard counted || !w(n).hasSuffix("s") else { return nil }
            switch u {
            case 60: x.unit = .minutes; case 3600: x.unit = .hours; case -1: x.unit = .days; case -7: x.unit = .weeks
            case -30: x.unit = .months
            default: x.unit = .months; count *= 12
            }
            x.every = count
            guard count <= [60: 1440, 3600: 168, -1: 366, -7: 104][u, default: 240] else { return nil }
            if u == 3600, w(n + 1) == "on", w(n + 2) == "the", w(n + 3) == "hour" { x.hoursOn = true; return n + 4 }
            return n + 1
        }
        if w(n) == "fortnight", !counted { x.unit = .weeks; x.every = 2; return n + 1 }
        if ["weekday", "workday"].contains(w(n)), !counted { x.unit = .days; x.days = [2, 3, 4, 5, 6]; return n + 1 }
        if w(n) == "weekend", !counted { x.unit = .days; x.days = [1, 7]; return n + 1 }
        if let p = Sentence.parts[w(n)], !counted { x.unit = .days; x.part = p; return n + 1 }
        if let (d, _, e) = weekdays(n) {
            guard !counted || d.count == 1 else { return nil }
            x.unit = d == [2, 3, 4, 5, 6] && !counted ? .days : .weeks; x.days = d; x.every = count; return e
        }
        if !counted, let (d, e) = dates(n), nth(n) != nil {        // every 1st and 15th; not “every third …”
            guard Sentence.days[w(e)] == nil, w(n).first?.isNumber == true || ofMonth(e) != nil else { return nil }
            x.unit = .months; x.dates = d; return ofMonth(e) ?? e
        }
        if !counted, let (d, m, e) = date(n) { x.unit = .months; x.every = 12; x.dates = [d]; x.month = m; return e }
        return nil
    }

    /// 24 december, december 24th, 24th of december, 24.12.
    private func date(_ i: Int) -> (d: Int, m: Int, Int)? {
        let j = w(i) == "the" ? i + 1 : i
        func ok(_ d: Int, _ m: Int, _ e: Int) -> (Int, Int, Int)? { (1...PlanClock.length(2024, m)).contains(d) ? (d, m, e) : nil }
        if let m = Sentence.months[w(j)] {
            let n = w(j + 1) == "the" ? j + 2 : j + 1
            return (nth(n) ?? (w(n).count < 3 ? Int(w(n)) : nil)).flatMap { ok($0, m, n + 1) }
        }
        if let d = nth(j) ?? (w(j).count < 3 ? Int(w(j)) : nil) { let n = w(j + 1) == "of" ? j + 2 : j + 1; return Sentence.months[w(n)].flatMap { ok(d, $0, n + 1) } }
        let p = w(j).split(separator: ".")
        if p.count == 2, w(j).contains("."), w(j).allSatisfy({ $0.isNumber || $0 == "." }), let a = Int(p[0]), let b = Int(p[1]), b <= 12, b >= 1, a > 12, p[1].count == 2 { return ok(a, b, j + 1) }
        return nil
    }
    /// The next day on which a date falls. 29 February: only in a year that has one.
    private func ahead(_ d: Int, _ m: Int) -> Int? {
        let today = k.day(now), y = PlanClock.parts(today).y
        return (y...y + 8).first { d <= PlanClock.length($0, m) && PlanClock.day($0, m, d) >= today }.map { PlanClock.day($0, m, d) }
    }
    /// A day that is named: today, tomorrow, friday, 24 december, 2026-12-31.
    private func single(_ i: Int) -> (Int, Int)? {
        let today = k.day(now), s = w(i)
        if s == "today" { return (today, i + 1) }
        if s == "tomorrow" { return (today + 1, i + 1) }
        if s == "overmorrow" { return (today + 2, i + 1) }
        let the = s == "the" ? i + 1 : i
        if w(the) == "day", w(the + 1) == "after", w(the + 2) == "tomorrow" { return (today + 2, the + 3) }
        let p = s.split(separator: "-").compactMap { Int($0) }
        if s.count == 10, p.count == 3, (2000...2200).contains(p[0]), (1...12).contains(p[1]), (1...PlanClock.length(p[0], p[1])).contains(p[2]) { let d = PlanClock.day(p[0], p[1], p[2]); return d >= today ? (d, i + 1) : nil }
        // “the 28th”: the next one. (Not “the 1st and 15th”, and not “the 28th of each month”.)
        let on = the > i || w(i - 1) == "on"
        if on, let d = nth(the), w(the).first?.isNumber == true, dates(i).map({ $0.0.count == 1 && ofMonth($0.1) == nil }) ?? false, Sentence.months[w(the + 1)] == nil, w(the + 1) != "of", w(the + 1) != "day" {
            var p = PlanClock.parts(today)
            for _ in 0..<4 {
                if d <= PlanClock.length(p.y, p.m), PlanClock.day(p.y, p.m, d) >= today { return (PlanClock.day(p.y, p.m, d), the + 1) }
                p.m += 1; if p.m > 12 { p.m = 1; p.y += 1 }
            }
        }
        // “monday next week”, “next week on monday”
        let thisMonday = today - (PlanClock.weekday(today) + 5) % 7
        if s == "next", w(i + 1) == "week" { let n = w(i + 2) == "on" ? i + 3 : i + 2; if let d = Sentence.days[w(n)], d > 0 { return (thisMonday + 7 + (d + 5) % 7, n + 1) } }
        if let d = Sentence.days[s], d > 0, w(i + 1) == "next", w(i + 2) == "week" { return (thisMonday + 7 + (d + 5) % 7, i + 3) }
        if ["this", "the"].contains(s), w(i + 1) == "coming", let d = Sentence.days[w(i + 2)], d > 0 { return (today + (d - PlanClock.weekday(today) + 6) % 7 + 1, i + 3) }
        let which = ["next", "this", "coming"].contains(s) ? s : "", j = which.isEmpty ? i : i + 1
        if let d = Sentence.days[w(j)], d > 0 {
            // “monday and thursday” without “every”: nobody can tell whether it comes back.
            if ["and", "&", "or", "-", "to"].contains(w(j + 1)), Sentence.days[w(j + 2)] != nil || w(j + 1) == "or" { return nil }
            if t[j].comma, Sentence.days[w(j + 1)] != nil { return nil }
            var n = (d - PlanClock.weekday(today) + 7) % 7
            // “next Friday” said on a Tuesday is this week’s for some and next week’s for others.
            let monday = (PlanClock.weekday(today) + 5) % 7, other = monday + (n == 0 ? 7 : n) > 6
            if which == "next" { guard other else { return nil }; if n == 0 { n = 7 } }
            if which == "this", monday + n > 6 { return nil }
            return (today + n, j + 1)
        }
        if which.isEmpty, let (d, m, e) = date(i), let day = ahead(d, m) {
            if let y = Int(w(e)), (2000...2200).contains(y) { guard d <= PlanClock.length(y, m), PlanClock.day(y, m, d) >= today else { return nil }; return (PlanClock.day(y, m, d), e + 1) }
            return (day, e)
        }
        return nil
    }

    /// Something that happens once.
    private func once(_ x: inout When, _ i: Int) -> Int? {
        guard x.unit == nil, x.day == nil, x.after == nil else { return nil }
        if w(i) == "tonight" { x.day = k.day(now); x.tonight = true; return i + 1 }
        if w(i) == "this", let p = Sentence.parts[w(i + 1)] { x.day = k.day(now); x.part = p; return i + 2 }
        // in 20 minutes, 20 minutes from now, in an hour and a half
        let into = w(i) == "in"
        // “in 3 days at 9”, “a week from today”: a day. “In 3 days” alone is the same time of day.
        if into || x.empty || !x.times.isEmpty, let (n, e) = daySpan(into ? i + 1 : i) {
            var y = When(); y.day = k.day(now) + n
            let f = w(e) == "from" && ["now", "today"].contains(w(e + 1)) ? e + 2 : into ? e : nil
            if let f {
                if x.times.isEmpty, x.part == nil, clocks(&y, f) == nil, part(&y, f) == nil, w(e + 1) != "today" { } else { x.day = k.day(now) + n; return f }
            } else if w(e) == "from", w(e + 1) == "tomorrow" { x.day = k.day(now) + n + 1; return e + 2 }
        }
        if into || x.empty, let (s, e) = span(into ? i + 1 : i) {
            if into, w(e) == "from", w(e + 1) == "now" { x.after = s; return e + 2 }
            if into { x.after = s; return ["time"].contains(w(e)) ? nil : w(e) == "or" && w(e + 1) == "so" ? e + 2 : e }
            if w(e) == "from", w(e + 1) == "now" { x.after = s; return e + 2 }
            if w(i) == "in" { return nil }
        }
        if let (d, e) = single(w(i) == "on" ? i + 1 : i) { x.day = d; return e }
        return nil
    }
    /// 3 days, two weeks, a week
    private func daySpan(_ i: Int) -> (Int, Int)? {
        guard let (n, e): (Int, Int) = ["a", "one"].contains(w(i)) ? (1, i + 1) : num(i), n > 0, let u = Sentence.units[w(e)], u == -1 || u == -7, n * -u <= 366 else { return nil }
        return (n * -u, e + 1)
    }
    /// 20 minutes, an hour, half an hour, 2 hours and 15 minutes, 1.5 hours, two and a half hours. In seconds.
    private func span(_ i: Int) -> (Double, Int)? {
        if w(i) == "half", ["an", "a"].contains(w(i + 1)), w(i + 2) == "hour" { return (1800, i + 3) }
        if ["a", "one"].contains(w(i)), w(i + 1) == "half", w(i + 2) == "hour" { return (1800, i + 3) }
        if w(i) == "three", w(i + 1) == "quarters", w(i + 2) == "of", w(i + 3) == "an", w(i + 4) == "hour" { return (2700, i + 5) }
        if w(i) == "a", w(i + 1) == "quarter", w(i + 2) == "of", w(i + 3) == "an", w(i + 4) == "hour" { return (900, i + 5) }
        var n: Double, e: Int
        if ["a", "an"].contains(w(i)) { if w(i + 1) == "couple" { n = 2; e = w(i + 2) == "of" ? i + 3 : i + 2 } else { n = 1; e = i + 1 } }
        else if let (a, b) = num(i) { n = Double(a); e = b; if w(e) == "and", w(e + 1) == "a", w(e + 2) == "half" { n += 0.5; e += 3 } }
        else if let d = Double(w(i).replacingOccurrences(of: ",", with: ".")), d > 0, d < 1000 { n = d; e = i + 1 }
        else { return nil }
        if ["seconds", "secs", "sec"].contains(w(e)), n >= 5 { return (n, e + 1) }
        guard n > 0, let u = Sentence.units[w(e)], u > -30 else { return nil }
        // Tomorrow at the same time is a day with 23 hours, too.
        if u < 0 {
            guard n == n.rounded(), n * Double(-u) <= 366 else { return nil }
            let day = k.day(now) + Int(n) * -u
            return (k.date(day, k.minute(now)).timeIntervalSince(now), e + 1)
        }
        guard n * Double(u) <= 366 * 86_400 else { return nil }
        var s = n * Double(u); e += 1
        if u == 3600, w(e) == "and" {
            if w(e + 1) == "a", w(e + 2) == "half" { return (s + 1800, e + 3) }
            if let (m, b) = num(e + 1), Sentence.units[w(b)] == 60 { s += Double(m) * 60; e = b + 1 }
        } else if u == 3600, let (m, b) = num(e), Sentence.units[w(b)] == 60 { s += Double(m) * 60; e = b + 1 }
        return (s, e)
    }

    /// between 9 and 5, from 9 to 17: only for what comes every so many minutes or hours.
    private func hours(_ x: inout When, _ i: Int) -> Int? {
        guard x.day == nil, x.after == nil, x.between == nil, ["between", "from"].contains(w(i)) || x.unit == .minutes || x.unit == .hours, ["between", "from"].contains(w(i)) || Sentence.number(w(i)) != nil || w(i).first?.isNumber == true, x.times.isEmpty else { return nil }
        let j = ["between", "from"].contains(w(i)) ? i + 1 : i
        guard let (a, e) = clock(j), ["and", "to", "till", "til", "until", "-", "through"].contains(w(e)), let (b, f) = clock(e + 1) else { return nil }
        if w(i) != "between", w(e) == "and" { return nil }
        x.between = [a, b]
        return f
    }
    /// starting monday, until 31 december
    private func limits(_ x: inout When, _ i: Int) -> Int? {
        if ["starting", "beginning", "from"].contains(w(i)), x.from == nil, x.unit != nil || w(i) != "from" {
            let j = ["on", "from"].contains(w(i + 1)) ? i + 2 : i + 1
            guard let (d, e) = single(j) else { return nil }
            x.from = d
            return w(e) == "on" && w(e + 1) != "the" && Sentence.days[w(e + 1)] == nil ? e + 1 : e
        }
        // for the next 5 days, for a week, for an hour
        if w(i) == "for", let unit = x.unit, x.days4 == nil, x.seconds == nil, x.to == nil {
            let j = w(i + 1) == "the" && w(i + 2) == "next" ? i + 3 : i + 1
            if let (n, e) = daySpan(w(j) == "week" ? j - 1 : j) ?? (w(j) == "week" ? (7, j + 1) : nil) { x.days4 = n; return e }
            if unit == .minutes || unit == .hours, x.between == nil, let (s, e) = w(j) == "hour" ? (3600, j + 1) : span(j) { x.seconds = s; return e }
            return nil
        }
        // every 10 minutes until 5
        if ["until", "till", "til"].contains(w(i)), x.unit == .minutes || x.unit == .hours, x.between == nil, x.to == nil, x.toClock == nil, let (c, e) = clock(i + 1), Sentence.units[w(e)] == nil, Sentence.months[w(e)] == nil { x.toClock = c; return e }
        if ["until", "till", "til"].contains(w(i)), x.to == nil, x.unit != nil {
            if let (d, e) = single(w(i + 1) == "the" && nth(i + 2) == nil ? i + 2 : i + 1) { x.to = d; return e }
            let j = w(i + 1) == "the" ? i + 2 : i + 1
            if w(j) == "end", w(j + 1) == "of" {
                let u = ["the", "this"].contains(w(j + 2)) ? j + 3 : j + 2, p = PlanClock.parts(k.day(now))
                if w(u) == "month" { x.to = PlanClock.day(p.y, p.m, PlanClock.length(p.y, p.m)); return u + 1 }
                if w(u) == "year" { x.to = PlanClock.day(p.y, 12, 31); return u + 1 }
            }
        }
        return nil
    }
    /// at 8, at 8 and 17, 7am
    private func clocks(_ x: inout When, _ i: Int) -> Int? {
        guard x.times.isEmpty, x.after == nil, x.between == nil, x.unit != .minutes, x.unit != .hours else { return nil }
        let about = ["around", "about", "exactly"], at = ["at", "@"].contains(w(i)) || about.contains(w(i)), j = at ? (about.contains(w(i + 1)) ? i + 2 : i + 1) : i
        guard let (c, f) = clock(j) else { return nil }
        let e = ["sharp", "exactly"].contains(w(f)) ? f + 1 : f
        func ends(_ e: Int) -> Bool {
            e >= t.count || t[e - 1].comma || ["and", "then", "please", "every", "each", "on", "starting", "until", "today", "tomorrow", "in", "tonight"].contains(w(e)) || Sentence.days[w(e)] != nil || Sentence.verbs.contains(w(e))
        }
        // “every day 8 glasses”, “friday 13”
        if !at, !c.sure, !(w(j).contains(":") || w(j) == "half" || w(e - 1) == "o'clock"), x.empty || !ends(e) { return nil }
        if !at, c.sure, x.empty, w(j).allSatisfy(\.isNumber) { return nil }
        // “at 5 percent”, “at 3 places”
        if at, !c.sure, Sentence.units[w(e)] != nil || ["percent", "%", "x", "times"].contains(w(e)) { return nil }
        var l = [c], end = e
        while true {
            var n = end
            if ["and", "&"].contains(w(n)) { n += 1 } else if !t[end - 1].comma { break }
            if w(n) == "and" { n += 1 }
            let again = ["at", "@"].contains(w(n)); if again { n += 1 }
            guard let (d, f) = clock(n), again || d.sure || ends(f), Sentence.units[w(f)] == nil else { break }
            l.append(d); end = f
        }
        x.times = l
        return end
    }
    private func part(_ x: inout When, _ i: Int) -> Int? {
        if let p = x.part, x.times.isEmpty, x.unit == .days || x.unit == .weeks, w(i) == "and", let q = Sentence.parts[w(i + 1) == "every" || w(i + 1) == "in" && w(i + 2) == "the" ? (w(i + 1) == "every" ? w(i + 2) : w(i + 3)) : w(i + 1)], q != p {
            // “every morning and evening”
            x.times = [p, q].map { Clock(raw: Sentence.usual[$0]!, sure: true) }; x.part = nil
            return i + (w(i + 1) == "every" ? 3 : w(i + 1) == "in" ? 4 : 2)
        }
        // “first thing tomorrow morning”
        if x.part == .morning, x.times.isEmpty { let j = w(i) == "in" && w(i + 1) == "the" ? i + 2 : i; if w(j) == "morning", !(w(i - 1) == "every") { return j + 1 } }
        guard x.part == nil, !x.tonight, x.between == nil, x.unit == .days || x.unit == .weeks || x.unit == nil && x.day != nil else { return nil }
        let j = w(i) == "in" && w(i + 1) == "the" ? i + 2 : w(i) == "at" && w(i + 1) == "night" ? i + 1 : i
        guard let p = Sentence.parts[w(j)] else { return nil }
        x.part = p
        return j + 1
    }

    // MARK: from words to a rhythm

    func rhythm(_ x: When, _ c: Calendar) -> Rhythm? {
        let today = k.day(now)
        if let s = x.after { return Rhythm(unit: .once, start: now.addingTimeInterval(s)) }
        guard let unit = x.unit else { return x.between == nil ? moment(x, today) : nil }
        guard x.between == nil || unit == .minutes || unit == .hours else { return nil }
        var r = Rhythm(unit: unit, every: x.every, weekdays: x.days.sorted())
        if unit == .minutes || unit == .hours {
            guard x.times.isEmpty, x.part == nil else { return nil }
            if let b = x.between {
                let from = b[0].sure || anyHour ? b[0].raw : Sentence.settled(b[0], nil) ?? b[0].raw
                // “between 9 and 5” ends in the afternoon, “from 10pm to 6am” the next morning.
                guard let to = b[1].sure || anyHour ? b[1].raw : [b[1].raw % 720, b[1].raw % 720 + 720].first(where: { $0 > from }) else { return nil }
                guard from != to else { return nil }
                r.between = [from, to]
            } else if x.hoursOn { r.start = Date(timeIntervalSince1970: k.date(today, (k.minute(now) / 60 + 1) * 60 % 1440).timeIntervalSince1970 + (k.minute(now) >= 1380 ? 86_400 : 0)) }
            if x.from != nil || x.to != nil { r.zone = zone; r.start = x.from.map { k.date($0, 0) }; r.end = x.to.map { k.date($0, 1439) } }
            r.settle(now, c)
            if let s = x.seconds { r.end = now.addingTimeInterval(s) }
            if let d = x.days4 { r.end = k.date(today + d, k.minute(now)); r.zone = zone }
            if let u = x.toClock {
                let l = u.sure || anyHour ? [u.raw] : [u.raw % 720, u.raw % 720 + 720]
                r.end = l.flatMap { [k.date(today, $0), k.date(today + 1, $0)] }.filter { $0 > now }.min(); r.zone = zone
                // Said in the evening, “until 5” would go on all night.
                guard let e = r.end, e.timeIntervalSince(now) <= 43_200 else { return nil }
            }
            return r.next(after: now, in: c) == nil ? nil : r
        }
        if let n = x.count { guard x.times.count == n else { return nil } }
        if x.times.isEmpty { r.times = [x.part.flatMap { Sentence.usual[$0] } ?? 540] }
        else {
            // “at 8 and 10 pm” may be two in the evening.
            if x.times.count > 1, x.part == nil { for (a, b) in zip(x.times, x.times.dropFirst()) where !a.sure && b.sure && b.raw > 720 && a.raw % 720 < b.raw - 720 && a.raw / 60 < 12 { return nil } }
            let l = x.times.compactMap { Sentence.settled($0, x.part, any: anyHour) }
            guard l.count == x.times.count else { return nil }
            r.times = Set(l).sorted()
        }
        if unit == .months { r.monthDays = x.dates.isEmpty ? [1] : Set(x.dates).sorted { ($0 < 0 ? 99 : $0) < ($1 < 0 ? 99 : $1) } }
        if unit == .weeks, x.days.isEmpty {
            // “every week at 9”: the day on which it was said, or the one it starts on.
            guard !x.times.isEmpty || x.from != nil || x.every > 1 || anyHour else { return nil }
            r.weekdays = [PlanClock.weekday(x.from ?? today)]
        }
        if x.to != nil || x.from != nil { r.zone = zone; r.start = x.from.map { k.date($0, 0) }; r.end = x.to.map { k.date($0, 1439) } }
        if unit == .months, x.every == 12 {
            guard let d = x.dates.first, let m = x.month else { return nil }
            // 29 February: in the other years on the 28th.
            let y = PlanClock.parts(today).y, at = (y...y + 1).map { k.date(PlanClock.day($0, m, min(d, PlanClock.length($0, m))), r.times[0]) }.first { $0 > now }
            r.start = at; r.zone = zone; return at == nil ? nil : r
        }
        if x.quarter, x.dates.isEmpty, x.from == nil { r.start = r.next(after: now, in: c); r.zone = zone; return r }
        r.settle(now, c)
        guard let first = r.next(after: now, in: c) else { return nil }
        // “for the next 5 days”: five of them, whether the first is today or tomorrow.
        if let d = x.days4 { r.end = k.date(k.day(first) + d - 1, 1439); r.zone = zone }
        return r
    }
    private func moment(_ x: When, _ today: Int) -> Rhythm? {
        func at(_ day: Int, _ m: Int) -> Rhythm? { let d = k.date(day, m); return d > now ? Rhythm(unit: .once, start: d, zone: zone) : nil }
        guard x.times.count <= 1, x.from == nil, x.to == nil, x.days4 == nil, x.seconds == nil else { return nil }
        guard let day = x.day else {
            // “at 8 …” alone: the next time a clock shows it, at an hour at which people are up.
            guard let t = x.times.first, x.part == nil else { return nil }
            let l = t.sure ? [t.raw] : [t.raw % 720, t.raw % 720 + 720].filter { (420...1379).contains($0) }
            // “at 6”, said in the evening: six in the morning, or tomorrow evening?
            if !t.sure, t.raw / 60 == 6, k.minute(now) >= 1080 { return nil }
            return l.flatMap { [k.date(today, $0), k.date(today + 1, $0)] }.filter { $0 > now }.min().map { Rhythm(unit: .once, start: $0, zone: zone) }
        }
        if x.tonight {
            guard let t = x.times.first else { return at(day, 1200) }
            guard let m = Sentence.settled(t, .night) ?? (t.sure ? nil : Sentence.settled(t, .evening)) else { return nil }
            // One in the morning, tonight, is tomorrow by the calendar.
            return at(m < 420 && k.minute(now) >= 420 ? day + 1 : day, m)
        }
        guard let t = x.times.first else { return x.part.map { at(day, Sentence.usual[$0]!) } ?? (day == today ? nil : at(day, 540)) }
        if t.sure, t.raw == 0, x.part == nil { return nil }         // midnight on Friday: before it or after it?
        if x.part == .night, let m = Sentence.settled(t, .night) { return m < 420 ? nil : at(day, m) }
        if day == today, !t.sure, x.part == nil { return [t.raw % 720, t.raw % 720 + 720].filter { $0 >= 420 }.compactMap { at(day, $0) }.first }
        return Sentence.settled(t, x.part).flatMap { at(day, $0) }
    }

    // MARK: something to do

    /// Each word list is split once.
    private static func set(_ s: String) -> Set<String> {
        setsLock.lock(); defer { setsLock.unlock() }
        if let x = sets[s] { return x }
        let x = Set(s.split(separator: " ").map(String.init)); sets[s] = x; return x
    }
    private static let setsLock = NSRecursiveLock()
    private static var sets: [String: Set<String>] = [:]
    /// What Claude9 can be told to do. (Not: buy, call, meet, drink. That is for the person, and a reminder.)
    fileprivate static let verbs = firm.union(nounish).union(germanVerbs).union(set("open launch start run play pause arrange rotate unpack rearrange tile show summarise summarize sum check clean tidy backup send email mail text message write draft create make generate prepare update refresh reload sync download export copy move rename sort organise organize archive empty delete remove close quit restart turn switch lock mute unmute set read tell give get fetch pull collect compile compare look see search find scan monitor watch track log record save print post publish translate list review convert compress test build deploy commit push analyse analyze shut sleep hide unsubscribe reply answer bring count calculate visit load capture take screenshot ensure join browse google highlight merge fill extract gather crunch verify upload zip unzip dim enable disable connect disconnect keep let work do put add import clear flag mark stop plan research optimise optimize proofread transcribe "
        + "look wake go change replace insert append adjust edit fix increase decrease raise lower reduce resize format block unblock hibernate use walk "))
    /// What is a verb and as often the name of a thing: a verb only in front of “the”, “my”, “all” …
    private static let nounish = set("report file process link label tag pin group plot chart graph measure total stack forward screenshot photograph test record log mark flag post match load filter crop pack map sample index paste list text mail message note scan crawl ping")
    private static let german1 = "öffne starte zeig prüf überprüf pruef räum sicher sichere fass schließ schliess such lad sortier erstell schau mach leer aktualisier spiel schick send sende speicher speichere liste stell sammel sammle vergleich vergleiche übersetz exportier importier kopier verschieb druck pack entpack beend beende hol ordne archivier bereite kontrollier schalt berechne zähl notier füll füg synchronisier schreib verfass lösch entfern komprimier konvertier wandel wandle fahr sperr minimier installier recherchier analysier trag bring geh ruf dimm teste lies gib sag benenn verarbeite"
    /// With and without the e: “prüf” and “prüfe”.
    private static let germanVerbs: Set<String> = set("lies gib sag").union(german1.split(separator: " ").flatMap { w -> [String] in let s = String(w); return s.hasSuffix("e") || ["lies", "gib"].contains(s) ? [s] : [s, s + "e"] })
    /// At the end of a German sentence: “jeden Freitag die Downloads aufräumen”.
    private static let infinitives = set("öffnen starten zeigen anzeigen prüfen überprüfen aufräumen sichern zusammenfassen schließen suchen herunterladen laden hochladen sortieren erstellen machen leeren aktualisieren abspielen schicken senden verschicken speichern abspeichern sammeln vergleichen übersetzen exportieren importieren kopieren verschieben drucken ausdrucken entpacken beenden ordnen archivieren vorbereiten kontrollieren einschalten ausschalten anschalten berechnen zählen notieren synchronisieren schreiben löschen entfernen komprimieren konvertieren umbenennen sperren recherchieren analysieren checken")
    /// At the end of a sentence a time belongs surely to these only.
    private static let firm = germanVerbs.union(set("go note reconnect have keep let convert gather grab assemble double-check doublecheck inspect examine reconcile consolidate combine digest wrap round sweep purge prune trim shrink optimise optimize validate verify deduplicate dedupe eject mount unmount reopen reboot relaunch restore redo rerun retry rebuild rotate recalculate total estimate evaluate assess skim browse crunch file finish resume continue commit fetch redeploy reindex defrag mirror rsync upgrade install turn wipe unzip unpack reformat rearrange do stop open launch start run play pause summarise summarize check clean tidy backup send email write draft create make generate prepare update refresh reload sync download export sort organise organize archive empty close quit restart turn switch lock mute unmute read fetch collect compile scan save print post publish review compress build deploy commit push shut log track count merge verify upload monitor clear import delete remove tell give get show pull screenshot list take rename copy move text message join analyse analyze see look research proofread transcribe set"))
    /// Work that people have done regularly, or at a certain time, even when no hour is said.
    private static let chores = set("do clean tidy backup empty sort organise organize archive summarise summarize update sync run send email check prepare compile export review generate purge prune sweep wipe archive reconcile leere leer sichere sicher räum räume sortier sortiere prüf prüfe")
    /// Things that have a time of their own.
    private static let dated = set("meeting meetings appointment appointments event events table reservation booking flight flights train bus taxi uber cab ticket tickets seat lunch dinner breakfast brunch drinks party concert game match movie film gym class lesson interview standup call calls webinar conference date birthday visit trip hotel delivery exam deadline talk shift alarm alarms timer timers reminder reminders invite invitation session workshop lecture slot weather forecast agenda schedule calendar appt sync-up catch-up termin besprechung wecker erinnerung treffen verabredung flug zug tisch reservierung geburtstag kalender")
    /// What people look for at a certain time: “check trains to Berlin tomorrow at 8” is about the train, and is to be done now.
    private static let offers = set("trains buses taxis cabs tables hotel hotels room rooms seats connection connections cinema movies showtimes züge flüge busse hotels zimmer tische plätze verbindung verbindungen kino filme")
    /// Here somebody says something, and the time may be a part of that.
    private static let clause = set("that i i'll i'm i've i'd we we'll we're we've he she they you you'll you're there's it's is are was were will would because if whether which who whose what where why how says saying said until since due when while meet meets see-you happens starts ends begins opens closes")
    /// Things of the house and of the body: Claude9 can only remind of them.
    private static let household = set("küche auto wohnung bad wäsche müll blumen pflanzen hund katze milch tabletten medikamente zähne herd ofen oil noise ball school haustür kinder oma opa einkauf dishwasher gutters shop store deal coffee tea beer tire tires tank grandma grandpa mom dad kid hotel airport diary weight diet flowers gift gifts present presents money cash euros dollars pounds francs parcel cheque smoking drinking parents wife husband son daughter office fence roof lawn boiler heating shoes clothes sheets towels gun passport kitchen house bathroom bedroom room car dishes garage teeth oven laundry stove door dog cat kids baby plants garden milk water pills pill medicine medication vitamins breakfast lunch dinner bed bath shower walk km miles marathon jog garbage bins fridge football soccer tennis basketball piano guitar yoga chess groceries homework")
    /// Finding and telling is Claude9’s work whatever it is about: “the news about garden design”.
    private static let about = set("summarise summarize find search research look send show give tell get read compile list compare collect gather google browse download export prepare create write draft translate fass fasse such suche zeig zeige")
    private static let polite = set("please claude claude9 nine hey ok okay then first just and also automatically always kindly bitte")

    /// Where the thing to do begins, after “please”, “can you”, “I want you to”, and whether it is one.
    private func task(_ i: Int, _ end: Int) -> Int? {
        let j = lead(i, end)
        return j < end && does(j, end) ? j : nil
    }
    private func lead(_ i: Int, _ end: Int) -> Int {
        var j = i
        func skip(_ l: String) -> Bool { let p = l.split(separator: " ").map(String.init); guard (0..<p.count).allSatisfy({ w(j + $0) == p[$0] && j + $0 < end }) else { return false }; j += p.count; return true }
        loop: while j < end {
            if Sentence.polite.contains(w(j)), !(w(j) == "first" && ["thing", "of", "day"].contains(w(j + 1))), !(w(j) == "just" && ["after", "before"].contains(w(j + 1))) { j += 1; continue }
            for l in ["kannst du", "könntest du", "koenntest du", "würdest du", "du sollst", "ich möchte dass du", "ich will dass du", "i'd want you to", "i'd love you to", "i'd love it if you could", "i'd appreciate it if you could", "i need claude to", "i want claude to", "i'd like claude to", "let claude", "you need to", "you have to", "you could", "you must", "feel free to", "try to", "would you mind", "it would be great if you could", "is it possible to", "can we", "could we", "i'd like it if you could", "can you", "could you", "would you", "will you", "i want you to", "i'd like you to", "i would like you to", "i need you to", "you should", "you can", "have claude", "to do this", "from now on", "remember to", "go ahead and", "make sure to", "make sure you", "go and"] where l != "remember to" && skip(l) { continue loop }
            break
        }
        // “kannst du mir jeden morgen …”
        if j > i, ["mir", "uns", "mal"].contains(w(j)) { j += 1 }
        return j
    }
    private func does(_ j: Int, _ end: Int) -> Bool {
        let v = w(j), n = j + 1 < end ? w(j + 1) : "", rest = (j + 1..<max(end, j + 1)).map(w)
        // “jeden freitag die downloads aufräumen”
        if end - j >= 2, Sentence.infinitives.contains(w(end - 1)), !Sentence.verbs.contains(v) {
            return deutsch || Sentence.set("die das den mein meine meinen alle").contains(v) ? !rest.contains(where: { Sentence.household.contains($0) || Sentence.set("ich wir er sie es man dass weil muss müssen will wollen soll sollen").contains($0) }) && !Sentence.set("ich wir er sie es man muss müssen will wollen soll sollen").contains(v) : false
        }
        guard Sentence.verbs.contains(v), !t[j].colon || end - j > 2 && !["write", "type", "text", "message", "note"].contains(v) else { return false }
        // (“The garden folder” is a folder.)
        // (And people are written to: “send mom the photos”, “the photos from grandma”.)
        let people = Sentence.set("mom dad mama papa grandma grandpa wife husband son daughter kid kids parents oma opa kinder")
        func written(_ i: Int) -> Bool {
            people.contains(rest[i]) && (["send", "email", "e-mail", "mail", "message", "text", "write", "forward", "schick", "schreib", "schreibe", "sende"].contains(v) || rest[..<i].contains { ["from", "about", "for", "to", "von", "über", "für", "an"].contains($0) } && n != "to")
        }
        if let h = rest.indices.first(where: { Sentence.household.contains(rest[$0]) && !written($0) }), !(h + 1 < rest.count && Sentence.set("table sheet list file files folder page site website app tracker chart document report notes note plan numbers statement overview dashboard status tracking price prices mail mails inbox calendar video videos playlist project budget bookings photos pictures data spreadsheet log listing listings ads stream feed newsletter tabelle liste ordner seite datei").contains(rest[h + 1])) {
            // Finding and telling: of “the news about garden design”, not of “flowers to mom”.
            guard rest[h] != "diary", !(people.contains(rest[h]) && ["check", "watch", "track", "monitor"].contains(v)) else { return false }
            guard Sentence.about.contains(v) || ["check", "prüf", "prüfe", "monitor", "track", "watch"].contains(v), rest[..<h].contains(where: { ["about", "on", "for", "of", "from", "in", "über", "von", "zu"].contains($0) }) && v != "send" || rest[..<h].contains("about") || ["search", "find", "research", "google"].contains(v) || v == "look" && n == "up" || ["check", "monitor"].contains(v) && h + 1 < rest.count && !["pressure", "every"].contains(rest[h + 1]) || ["parcel", "store", "rent"].contains(rest[h]) && Sentence.about.union(["check", "track"]).contains(v) else { return false }
        }
        // “print shop”, “play rehearsal”, “clean up day”: what is on, and nothing to do.
        let small = Sentence.set("the my a an all any every new these those this our your both its it me us")
        if let l = rest.last, Sentence.set("club group party practice rehearsal fair festival ceremony training night day mate match market concert tournament class").contains(l), !rest.contains(where: small.contains), end == t.count || t[j].r.lowerBound > t[0].r.lowerBound { return false }
        if Sentence.nounish.contains(v), !(["scan", "crawl"].contains(v) && ["for", "through"].contains(n)), !(v == "log" && ["in", "into", "on"].contains(n)), !(v == "print" && n == "to"), !(v == "report" && (n == "back" || n == "on")), !(v == "list" && n == "what"), !(v == "post" && ["to", "in"].contains(n)), !(["test", "log"].contains(v) && ["if", "whether", "how", "what"].contains(n)), !Sentence.set("the my a an all any every new these those this our your both its it me unread old last today's yesterday's them").contains(n), !(["list", "log", "text", "mail", "message", "scan", "test", "record", "mark", "post", "flag", "load"].contains(v) && end - j > 2 && !Sentence.set("of from about with to").contains(w(j + 2)) && !Sentence.set("with to of for in on").contains(n) && !Sentence.clause.contains(w(j + 2))) { return false }
        // “jeden tag um 8 gehe ich laufen”
        if Sentence.germanVerbs.contains(v), ["ich", "wir", "er", "man", "es"].contains(n) { return false }
        // “backup fails”, “run club meets”: that is told, not asked.
        if ["is", "are", "was", "ist", "sind", "wird", "beginnt", "startet", "läuft", "were", "will", "has", "had", "fails", "failed", "starts", "ends", "takes", "runs", "would", "should", "can", "must", "works", "happens", "seems", "looks", "gets", "never", "always"].contains(n) { return false }
        // “start of the show”, “close to midnight”: no verbs at all.
        if n == "of" || n == "to" && ["start", "close", "open"].contains(v) { return false }
        func next(_ l: String) -> Bool { Sentence.set(l).contains(n) }
        switch v {
        case "take": return next("a the") && rest.contains { ["screenshot", "snapshot", "picture"].contains($0) } || next("screenshots notes stock")
        case "do": return rest.contains { ["backup", "cleanup", "sync", "scan", "update", "check", "export", "research"].contains($0) }
        case "make": return next("sure") || rest.prefix(5).contains { Sentence.set("summary backup list copy report note file folder chart sheet screenshot overview digest playlist table document spreadsheet presentation graph draft page pdf brief briefing plan").contains($0) }
        case "get": return next("me the my all today's yesterday's") || n.hasSuffix("'s")
        case "tell", "give", "bring", "let": if w(j + 2) == "to" || rest.contains(where: { Sentence.set("nudge push call reminder shout heads-up kiss").contains($0) }) { return false }; return next(v == "bring" ? "me up" : "me us") && !(v == "let" && !rest.contains("know"))
        case "read": return next("me out my the through all new unread") && !rest.contains { ["book", "books", "pages", "chapter", "bible"].contains($0) }
        case "start", "keep", "stop": return !n.isEmpty && !n.hasSuffix("ing") && !next("work school")
        case "have": return n == "a" && w(j + 2) == "look"
        case "see", "look": return next("every again back in if whether what which how at for up into through whats what's") && !(v == "look" && next("for") && rest.count < 2)
        case "sum": return next("up")
        case "go": return next("through over") && rest.count > 1
        case "run": return !next("with in around to club errands late away out") && n.first?.isNumber != true && !rest.isEmpty
        case "check": return !next("mate") && !(n == "in" && !["on"].contains(w(j + 2))) && !(n == "out" && w(j + 2) == "of") && !rest.isEmpty
        case "show": return !next("up")
        case "log", "track": return !(next("my") && ["run", "runs", "workout", "workouts", "sleep", "steps", "meals"].contains(rest.last ?? "")) && !rest.isEmpty
        case "open", "close": return !(n == "a" && w(j + 2) == "bank") && !next("late early question mic house bar") && !rest.isEmpty
        case "visit": return rest.contains { ["page", "site", "website", "url", "link"].contains($0) || $0.contains(".") }
        case "review": return !next("with by")
        case "finish": return !next("work school") && !rest.isEmpty
        case "clean": return !rest.contains("windows") && !rest.isEmpty
        case "wake": return next("the") && ["mac", "computer", "display", "screen"].contains(w(j + 2))
        case "walk": return next("through")
        case "round", "wrap": return next("up")
        case "file", "change", "replace", "insert", "edit", "fix", "use": return next("the my all any new these this our it both them") || end - j > 3 && v != "file" && v != "use"
        case "plan": return next("my the") && !rest.contains(where: Sentence.dated.contains)
        case "turn", "switch": return rest.count > 1 && rest.contains { ["on", "off", "down", "up", "to", "into"].contains($0) }
        case "shut": return next("down")
        case "sleep": return next("the my")
        case "work": return next("on through")
        case "put", "add", "set": return !rest.contains { Sentence.dated.contains($0) } && !rest.isEmpty
        case "text", "message", "mail", "email", "reply", "answer": return !rest.isEmpty
        case "watch": return next("the my for") && !rest.contains { ["movie", "film", "show", "series", "game", "match", "news", "tv"].contains($0) }
        case "play": return !next("with") && !rest.isEmpty
        case "join": return !rest.isEmpty
        case "backup": return true
        default: return !rest.isEmpty || ["lock", "refresh", "restart", "sync"].contains(v)
        }
    }
    private func text(_ i: Int, _ e: Int) -> String {
        guard i < e else { return "" }
        return String(text[t[i].r.lowerBound..<t[e - 1].r.upperBound]).trimmingCharacters(in: CharacterSet(charactersIn: " ,;:.–—-\t"))
    }
    /// Another time in the rest: then there is more to it than one plan can say.
    private func timed(_ i: Int, _ e: Int) -> Bool {
        for n in i..<max(e, i) {
            if ["at", "@"].contains(w(n)), let (c, f) = clock(n + 1), f <= e, c.sure || f == e || ["and", "every", "on"].contains(w(f)) || t[f - 1].comma { return true }
            var x = When()
            if let f = again(&x, n), f <= e, !["daily", "weekly", "monthly", "hourly", "quarterly", "yearly", "nightly", "annually"].contains(w(n)) { return true }
            if w(n) == "in", n + 1 < e, let (_, f) = span(n + 1), f <= e { return true }
            if ["remind", "reminder", "alarm", "timer"].contains(w(n)) { return true }
            // “on the second tuesday of the month”
            if let d = Sentence.days[w(n)], d > 0, nth(n - 1) != nil || w(n - 1) == "last" { return true }
        }
        return false
    }
    private func found(_ x: When, _ words: [(Int, Int)], _ c: Calendar) -> PlanWords.Found? {
        guard let r = rhythm(x, c) else { return nil }
        let l = words.map { text($0.0, $0.1) }.filter { !$0.isEmpty }.joined(separator: " ")
        return l.isEmpty ? nil : .init(rhythm: r, task: l, name: PlanWords.name(l))
    }

    mutating func found(_ c: Calendar) -> PlanWords.Found? {
        guard t.count >= 3, t.count <= 70 else { return nil }
        // “write: every day at 8 I …”, “translate “every day at 8””
        if let q = t.firstIndex(where: \.colon), q < t.count - 1 {
            let head = text[..<t[q].r.upperBound], tail = text[t[q].r.upperBound...].prefix(2)
            guard !head.contains("\""), !tail.contains(where: { "\"“„«([{=<>".contains($0) }), !(q < 3 && Sentence.verbs.contains(w(0))) else { return nil }
        }
        if Sentence.set("remind reminder wake set-alarm erinnere erinner weck wecke don't dont never stop not").contains(w(0)) { return nil }
        for n in 0..<min(t.count, 7) where ["remind", "erinnere", "weck"].contains(w(n)) || w(n) == "wake" && w(n + 1) == "me" { return nil }
        // “hey claude, every …”
        var s = 0
        while s < t.count, Sentence.polite.contains(w(s)), !(w(s) == "first" && (["thing", "of", "day", "and"].contains(w(s + 1)) || Sentence.days[w(s + 1)] != nil)) { s += 1 }
        if w(s) == "from", w(s + 1) == "now", w(s + 2) == "on" { s += 3 }
        if ["schedule", "plan", "task", "routine"].contains(w(s)), t[s].colon { s += 1 } else if w(s) == "new", ["plan", "task", "routine"].contains(w(s + 1)), t[s + 1].colon { s += 2 }
        if let f = event(s, c) { return f }
        // “create a task that …”: what follows is it. So is “schedule a daily task to …”.
        if ["create", "make", "add", "schedule", "set", "setup", "start"].contains(w(s)) {
            var j = s + 1; if w(j) == "up" { j += 1 }
            while ["a", "an", "new", "the", "scheduled", "recurring", "repeating", "regular", "automatic"].contains(w(j)) { j += 1 }
            var x = When(); var e = j
            if let f = again(&x, j) { e = f }
            if ["task", "routine", "automation", "plan", "job"].contains(w(e)), ["to", "that", "which"].contains(w(e + 1)) || t[e].colon {
                let b = ["to", "that", "which"].contains(w(e + 1)) ? e + 2 : e + 1
                if x.unit != nil { return task(b, t.count).flatMap { j in ends(j, x, c) ?? (timed(j, t.count) ? nil : found(x, [(j, t.count)], c)) } }
                s = b
            }
        }
        // “can you every morning at 8 …”
        return begins(s, c) ?? begins(lead(s, t.count), c) ?? ends(task(s, t.count) ?? -1, nil, c) ?? eventLast(task(s, t.count) ?? -1, c)
    }

    /// The time stands first: “every weekday at 8 summarise my mail”, “every friday clean up my downloads at 4pm”.
    private func begins(_ s: Int, _ c: Calendar) -> PlanWords.Found? {
        guard let (x, e) = phrase(s), e < t.count, let j = task(e, t.count) else { return nil }
        let nouns = (j..<t.count).map(w), v = w(j)
        // “tomorrow at 7 book a table”, “tonight find me a restaurant”: that is to be done now.
        if !x.back, x.after == nil {
            if ["add", "put", "create", "make", "move", "set"].contains(v), nouns.contains(where: Sentence.dated.contains) { return nil }
            if x.times.isEmpty, ["find", "search", "google", "research", "browse", "compare"].contains(v) || x.part == nil && ["look", "add", "put", "get"].contains(v) { return nil }
            if x.times.isEmpty, x.day == k.day(now), !x.tonight, x.part == nil { return nil }
        } else if x.back, ["add", "put", "create", "set"].contains(v), nouns.contains(where: { ["event", "events", "meeting", "appointment", "calendar", "reminder", "alarm", "timer"].contains($0) }) { return nil }
        // The hour comes at the end.
        if x.times.isEmpty, x.unit != .minutes, x.unit != .hours, x.after == nil {
            for n in j + 2..<max(t.count, j + 2) where ["at", "@"].contains(w(n)) {
                var y = x
                guard let f = clocks(&y, n), !nouns.contains(where: { ["show", "meeting", "event"].contains($0) }) else { continue }
                if x.part == nil { let g = part(&y, f); if let g, g == t.count { return timed(j, n) ? nil : found(y, [(j, n)], c) } }
                if f == t.count { return timed(j, n) ? nil : found(y, [(j, n)], c) }
            }
        }
        // “tomorrow back up my notes in the evening”
        if x.times.isEmpty, x.part == nil, !x.tonight, x.day != nil || x.unit == .days || x.unit == .weeks, t.count - j > 4, w(t.count - 3) == "in", w(t.count - 2) == "the", let p = Sentence.parts[w(t.count - 1)] {
            var y = x; y.part = p; return timed(j, t.count - 3) ? nil : found(y, [(j, t.count - 3)], c)
        }
        // “at 8am and 8pm check the server every day”
        if !x.back, x.day == nil, !x.times.isEmpty {
            for n in j + 2..<max(t.count, j + 2) where !Sentence.set("for of from by per in on to and the").contains(w(n - 1)) {
                var y = When()
                if let f = again(&y, n), f == t.count, y.unit != .minutes, y.unit != .hours, y.part == nil { y.times = x.times; return timed(j, n) ? nil : found(y, [(j, n)], c) }
            }
        }
        // “every day … starting monday”, “… until friday”
        if x.back, x.from == nil, x.to == nil {
            for n in j + 2..<max(t.count, j + 2) where ["starting", "until", "beginning", "for", "except"].contains(w(n)) {
                var y = x; if (limits(&y, n) ?? but(&y, n)) == t.count { return timed(j, n) ? nil : found(y, [(j, n)], c) }
            }
        }
        // “every hour check my mail between 9 and 5”
        if x.unit == .minutes || x.unit == .hours, x.between == nil {
            for n in j + 2..<max(t.count, j + 2) where ["between", "from", "on", "weekdays"].contains(w(n)) {
                var y = x, f = n
                while f < t.count, let g = hours(&y, f) ?? again(&y, f) { f = g }
                if f == t.count { return timed(j, n) ? nil : found(y, [(j, n)], c) }
            }
        }
        return timed(j, t.count) ? nil : found(x, [(j, t.count)], c)
    }

    /// The time stands last, or before “and …”: “open zoom tomorrow at 7am”. `given`: the rhythm has been said already.
    private func ends(_ j: Int, _ given: When?, _ c: Calendar) -> PlanWords.Found? {
        // “test the site every hour”: with a rhythm and a “the” behind it, a word that may also be a thing is a verb.
        let firm = j >= 0 && Sentence.firm.contains(w(j)), soft = !firm && j >= 0 && !(w(j) == "change" && t.contains { $0.s == "to" }) && !["add", "put", "set", "move", "plan", "work", "join", "note", "post", "text", "message", "tag", "book", "walk"].contains(w(j)) && Sentence.verbs.contains(w(j)) && ["the", "my", "all", "our", "for", "if", "whether", "back", "on", "what", "new"].contains(w(j + 1))
        guard firm || soft else { return nil }
        for n in j + 1..<max(t.count, j + 1) {
            // “the weekly report” is a report.
            if ["daily", "weekly", "monthly", "hourly", "quarterly", "yearly", "nightly"].contains(w(n)), ["the", "my", "a", "our", "this", "new", "last"].contains(w(n - 1)) { continue }
            var x: When, e: Int
            if let given { x = given; guard let f = clocks(&x, n), f == t.count else { continue }; e = f }
            else { guard let p = phrase(n) else { continue }; (x, e) = p }
            let more = e < t.count
            if soft, more || !x.back && !(x.day != nil && x.clocked && ["record", "print", "test", "scan", "forward", "process"].contains(w(j))) || !(x.clocked || x.unit == .minutes || x.unit == .hours) { if x.back || x.day != nil { return nil }; continue }
            // The time in the middle: “check again in 10 minutes if the page is back”, “send me every morning at 8 a summary”.
            if more, given == nil, let l = middle(j, n, e, x) {
                guard !timed(j, n), !timed(e, t.count) else { return nil }
                return found(x, l, c)
            }
            if more {
                // Only one that stands for itself: “… every morning at 8 and tell me what matters”.
                guard x.clocked || x.after != nil || x.unit == .hours || x.unit == .minutes, ["and", "then"].contains(w(e)), task(e + 1, t.count) != nil, !timed(e, t.count) else {
                    if x.back || x.day != nil && !x.times.isEmpty { return nil }
                    continue
                }
            }
            guard given != nil || surely(j, n, x) else { return nil }
            guard !timed(j, n) else { return nil }
            return found(x, more ? [(j, n), (e, t.count)] : [(j, n)], c)
        }
        return nil
    }
    private func middle(_ j: Int, _ n: Int, _ e: Int, _ x: When) -> [(Int, Int)]? {
        let v = w(j), next = w(e), small = Sentence.set("me us again know back out up down mir uns nochmal erneut")
        guard x.after != nil || x.clocked || x.unit == .minutes || x.unit == .hours, (j + 1..<n).allSatisfy({ small.contains(w($0)) }) || deutsch else { return nil }
        // “fass meine mails jeden morgen um 8 zusammen”
        if e == t.count - 1, n - j >= 2, Sentence.set("zusammen auf aus an ab um ein her vor durch herunter runter hoch weg fort").contains(text(e, e + 1).lowercased()), Sentence.germanVerbs.contains(v), does(j, n) { return [(j, n), (e, t.count)] }
        guard (j + 1..<n).allSatisfy({ small.contains(w($0)) }) else { return nil }
        if ["check", "see", "look"].contains(v), ["if", "whether"].contains(next), t.count - e >= 3 { return [(j, n), (e, t.count)] }
        // What is written may be a time.
        if v == "write", w(j + 1) == "down", n == j + 2, ["what", "how"].contains(next) { return [(j, n), (e, t.count)] }
        guard !Sentence.set("write type text message translate say post note draft find search google research add put set move change rename schreib schreibe trag such suche").contains(v), x.after == nil || Sentence.set("open start close show send give tell check").contains(v),
              Sentence.set("a an the my our all any new unread whether if how what who which today's yesterday's ein eine einen die das der den meine mein meinen alle was wie").contains(next) || Sentence.set("ein eine einen die das der den").contains(text(e, e + 1).lowercased()),
              t.count - e >= 2, does(j, t.count) else { return nil }
        // “show me every day at 9 the team met”
        if (e..<t.count).contains(where: { ["met", "meets", "meet", "had", "was", "were"].contains(w($0)) }), !["if", "whether", "what", "how"].contains(next) { return nil }
        return [(j, n), (e, t.count)]
    }
    /// The time from `n` on says when, and not something about what stands before it.
    private func surely(_ j: Int, _ n: Int, _ x: When) -> Bool {
        let v = w(j), before = w(n - 1), l = (j + 1..<n).map(w), last = t[n - 1].comma
        guard n - j >= 2 || x.times.isEmpty == false && ["lock", "restart", "backup"].contains(v) || v == "backup", does(j, n) else { return false }
        if Sentence.set("for to from until till by before after of about since than due the this next last called named titled labelled and or with between during is are as like a an every each per versus vs in on at around").contains(before), !(["on", "in"].contains(before) && ["log", "turn", "switch"].contains(v)) { return false }
        // “check if the export is done in 20 minutes”
        let asks = ["check", "see", "look"].contains(v) && ["if", "whether"].contains(l.first ?? "")
        if asks {
            guard x.after != nil || x.back else { return false }
            return x.back ? x.unit == .minutes || x.unit == .hours : ["done", "finished", "ready", "over", "complete", "completed", "through", "arrived", "back", "there", "online", "up"].contains(before)
        }
        if l.contains(where: Sentence.clause.contains) || t[j..<n].contains(where: \.colon) { return false }
        // “the 3pm notes”, “the meeting every Monday at 9”: the time may be theirs.
        if l.contains(where: Sentence.dated.contains) {
            guard x.back, x.clocked, ["check", "summarise", "summarize", "send", "show"].contains(v), l.contains(where: { ["calendar", "agenda", "weather", "forecast", "schedule"].contains($0) }), !l.contains(where: { ["meeting", "meetings", "event", "events", "appointment"].contains($0) }) else { return false }
        }
        if !x.back, x.after == nil, Sentence.set("check look find show search get list see browse compare google such suche zeig zeige prüf prüfe schau").contains(v), l.contains(where: Sentence.offers.contains) { return false }
        if ["text", "message", "tell", "post", "write", "draft", "email", "mail", "note"].contains(v) {
            // What is written may end with a time. A thing to write (“a summary”, “the numbers”) does not.
            let things = Sentence.set("summary report numbers list update digest overview brief briefing draft note notes figures results sales review recap newsletter invoice status log entry the a my me")
            guard l.contains(where: things.contains), v != "note" || ["the", "my"].contains(l[0]), !(["text", "message"].contains(v) && !x.back) else { return false }
        }
        if ["move", "copy", "rename", "add", "put", "set", "delete", "remove", "join"].contains(v), !x.back { return v == "join" }
        if ["see", "look", "get", "show", "list"].contains(v), !x.clocked, x.after == nil { return false }
        if let _ = x.after {
            // “explain it in 2 minutes”, “write a story in 20 minutes” is how long, not when.
            return Sentence.set("open launch start run play pause check close quit refresh reload restart turn switch lock mute unmute shut send save look see stop show screenshot take update sync backup öffne starte schließe prüfe").contains(v)
        }
        if x.back { return x.clocked || x.unit == .minutes || x.unit == .hours || !x.dates.isEmpty && (Sentence.chores.contains(v) || (n..<t.count).contains { ["every", "each", "monthly"].contains(w($0)) }) || Sentence.chores.contains(v) }
        guard x.day != nil else {
            // “… on friday of each week at 9”: a day that could not be read is in what stands before.
            if l.contains(where: { Sentence.days[$0] != nil || ["today", "tomorrow", "tonight", "month", "week"].contains($0) }) { return false }
            // “open the door at 8”: a clock alone.
            if l.contains(where: { ["yesterday", "ago", "yesterday's"].contains($0) }) { return false }
            return !x.times.isEmpty && w(n) == "at" || !x.times.isEmpty && x.times[0].sure
        }
        if ["show", "list", "give", "tell", "get"].contains(v) { return !x.times.isEmpty && last == false && !l.contains("news") }
        if !x.times.isEmpty { return true }
        return (x.part != nil || x.tonight) && Sentence.chores.union(["shut", "restart"]).contains(v)
    }

    // MARK: something that happens

    /// “show me my budget when I open excel”: the same, said last. Everything behind “when” has to belong to it.
    private func eventLast(_ j: Int, _ c: Calendar) -> PlanWords.Found? {
        guard j >= 0, Sentence.firm.contains(w(j)) || ["add", "put", "change", "move", "tell", "give"].contains(w(j)) else { return nil }
        for n in j + 1..<max(t.count - 2, j + 1) {
            let l = (j + 1..<n).map(w)
            guard ["when", "whenever", "wenn", "sobald", "immer", "as", "every", "each", "after", "anytime", "once", "next", "the"].contains(w(n)) else { continue }
            // “tell me what happens when …” is a question. “Ask me when …” and “the time when …” are something else, too.
            // “what is new”, “what I missed” stand for themselves.
            let news = l.count > 1 && ["what", "what's"].contains(where: l.contains) && ["new", "missed", "changed", "happened", "up"].contains(l[l.count - 1])
            if l.contains(where: { Sentence.clause.contains($0) && $0 != "is" && !(news && ["what", "what's", "i", "has", "i've"].contains($0)) || ["happens", "time", "moment", "day"].contains($0) }) || l.last.map({ Sentence.set("for to from by of about and or like as than except only even").contains($0) }) ?? false { return nil }
            // “the sound it makes when …”
            if let i = l.lastIndex(of: "it"), i > 0, i < l.count - 1 { return nil }
            guard n - j >= 2 || w(j) == "backup", !timed(j, n), does(j, n) else { continue }
            if let f = event(n, c, last: j) { return f }
        }
        return nil
    }

    private func event(_ s: Int, _ c: Calendar, last: Int? = nil) -> PlanWords.Found? {
        var j = s, each = false, daily = false, one = false, after = false
        if ["next", "the"].contains(w(j)), w(j) == "next" || w(j + 1) == "next", w(w(j) == "the" ? j + 2 : j + 1) == "time", w(w(j) == "the" ? j + 3 : j + 2) == "i" { one = true; j += w(j) == "the" ? 2 : 1 }
        if ["every", "each"].contains(w(j)), w(j + 1) == "morning", ["when", "as"].contains(w(j + 2)) { daily = true; j += 2 }
        if w(j) == "in", w(j + 1) == "the", w(j + 2) == "morning", ["when", "as"].contains(w(j + 3)) { daily = true; j += 3 }
        if w(j) == "the", w(j + 1) == "first", w(j + 2) == "time", w(j + 3) == "i" { daily = true; j += 2 }
        switch w(j) {
        case "when", "as": if w(j) == "as" { guard w(j + 1) == "soon", w(j + 2) == "as" else { return nil }; j += 2 }
        case "whenever", "anytime": each = true
        case "any": guard w(j + 1) == "time" else { return nil }; each = true; j += 1
        case "after": guard w(j + 1) == "i" ? ["close", "quit", "exit"].contains(w(j + 2)) : (j + 2...j + 4).contains(where: { ["closes", "quits"].contains(w($0)) }) else { return nil }; after = true
        case "wenn", "sobald", "falls", "immer": return ereignis(j, last)
        case "every", "each": guard w(j + 1) == "time" else { return nil }; each = true; j += 1; if w(j + 1) == "that" { j += 1 }
        case "time" where daily || one: break
        case "if": guard last == nil else { return nil }
        case "once": one = true
        default: return nil
        }
        j += 1
        func out(_ e: Rhythm.Event, _ i: Int, _ left: Int? = nil) -> PlanWords.Found? { set(e, i, one ? 1 : left, last, s) }
        let mac = Sentence.set("mac laptop computer macbook desk machine imac pc notebook screen lid")
        func home(_ i: Int) -> Int? { ["my", "the", "this"].contains(w(i)) && mac.contains(w(i + 1)) ? i + 2 : nil }
        /// “in the morning”, “each day”: the first time that day.
        func morning(_ e: Int) -> Int? {
            if w(e) == "in", w(e + 1) == "the", w(e + 2) == "morning" { return e + 3 }
            if ["each", "every"].contains(w(e)), ["day", "morning"].contains(w(e + 1)) { return e + 2 }
            if ["for", "the"].contains(w(e)), w(w(e) == "for" ? e + 2 : e + 1) == "first", w(w(e) == "for" ? e + 3 : e + 2) == "time" { let f = w(e) == "for" ? e + 4 : e + 3; return w(f) == "today" ? nil : morning(f) ?? f }
            return nil
        }
        var i = j
        let been = ["i'm", "im"].contains(w(j))
        if w(j) == "i" || been {
            i += 1
            let first = ["first"].contains(w(i)); if first { i += 1; daily = true }
            // back at the Mac
            if been && w(i) == "back" || ["get", "come", "am"].contains(w(i)) && w(i + 1) == "back" || w(i) == "return" {
                var e = w(i) == "back" || w(i) == "return" ? i + 1 : i + 2
                if ["to", "at", "on", "in"].contains(w(e)), let h = home(e + 1) { e = h } else if ["online", "here", "again"].contains(w(e)) { e += 1 }
                else if w(e) == "from" { let f = ["my", "the", "a"].contains(w(e + 1)) ? e + 2 : e + 1; guard ["lunch", "break", "work", "school", "gym", "coffee", "meeting", "shop", "store", "walk", "trip", "vacation", "holiday"].contains(w(f)) else { return nil }; e = f + 1 }
                else if ["to", "at"].contains(w(e)), w(e + 1) == "work" { e += 2 }
                return out(.init(kind: .back, what: daily ? "day" : ""), e, each || daily ? nil : 1)
            }
            if ["unlock", "open", "wake", "start", "turn", "boot", "use", "touch", "switch"].contains(w(i)), !["use", "touch"].contains(w(i)) || daily, let h = home(["turn", "switch"].contains(w(i)) && w(i + 1) == "on" || ["wake", "boot", "start", "open"].contains(w(i)) && w(i + 1) == "up" ? i + 2 : i + 1) {
                var e = h
                if w(e) == "up" || ["turn", "switch"].contains(w(i)) && w(e) == "on" { e += 1 }
                if ["turn", "switch"].contains(w(i)), w(e) == "off" { return nil }
                if let f = morning(e) { daily = true; e = f }
                return out(.init(kind: .back, what: daily ? "day" : ""), e)
            }
            if ["log", "sign"].contains(w(i)), ["in", "on"].contains(w(i + 1)), !["to", "into"].contains(w(i + 2)) { var e = i + 2; if let f = morning(e) { daily = true; e = f }; return out(.init(kind: .back, what: daily ? "day" : ""), e) }
            if w(i) == "sit", w(i + 1) == "down" { var e = i + 2; if ["at", "to"].contains(w(e)), let h = home(e + 1) { e = h }; if let f = morning(e) { daily = true; e = f }; return out(.init(kind: .back, what: daily ? "day" : ""), e) }
            if ["start", "begin"].contains(w(i)) {
                if ["my", "the"].contains(w(i + 1)), ["day", "workday"].contains(w(i + 2)) { return out(.init(kind: .back, what: "day"), i + 3) }
                if ["work", "working"].contains(w(i + 1)) { return out(.init(kind: .back, what: "day"), morning(i + 2) ?? i + 2) }
            }
            // power and display
            let off = ["unplug", "disconnect"].contains(w(i))
            if off || ["plug", "connect", "attach"].contains(w(i)) {
                var e = i + 1; if ["in", "from"].contains(w(e)) { e += 1 }
                if ["to", "into"].contains(w(e)), w(i) == "connect" || w(i) == "plug" { e += 1 }
                if ["a", "an", "the", "my", "another"].contains(w(e)) { e += 1 }
                while ["external", "second", "big", "large", "other", "extra", "4k", "new", "office", "home", "usb-c"].contains(w(e)) { e += 1 }
                if ["display", "monitor", "screen"].contains(w(e)) { e += 1; if w(e) == "in" { e += 1 }; return out(.init(kind: .display, what: off ? "off" : ""), e) }
                if ["charger", "power", "mac", "laptop", "macbook", "adapter", "computer"].contains(w(e)), w(i) != "connect" || ["charger", "power", "adapter"].contains(w(e)) { e += 1; while ["in", "cable", "adapter", "cord", "supply"].contains(w(e)) { e += 1 }; return out(.init(kind: .power, what: off ? "off" : ""), e) }
                return nil
            }
            if ["download", "save"].contains(w(i)), !daily { return file(i + 1, landed: true, out) }
            let opens = ["open", "launch", "start"].contains(w(i)), quits = ["quit", "close", "exit"].contains(w(i))
            guard opens || quits, !daily, let (n, e) = app(["the", "my"].contains(w(i + 1)) && w(i + 3) == "app" ? i + 2 : i + 1, last: last != nil) else { return nil }
            return out(.init(kind: opens ? .opens : .quits, what: n), e)
        }
        if home(j) == j + 2, ["wakes", "starts", "boots"].contains(w(j + 2)) { let e = w(j + 3) == "up" ? j + 4 : j + 3; let f = morning(e); return out(.init(kind: .back, what: daily || f != nil ? "day" : ""), f ?? e) }
        guard !daily else { return nil }
        if w(j) == "there" && ["is", "are"].contains(w(j + 1)) || w(j) == "there's" { return file(w(j) == "there" ? j + 2 : j + 1, landed: true, out) }
        if ["the", "my"].contains(w(j)), w(j + 1) == "battery" || w(j) == "battery" {
            var e = j + 2
            guard ["is", "gets", "drops", "falls", "goes", "hits", "reaches", "runs", "sinks", "level", "low"].contains(w(e)) else { return nil }
            if w(e) == "level" { e += 1 }
            if w(e) != "low" { e += 1 }
            if w(e) == "running" { e += 1 }
            if w(e) == "low" { return out(.init(kind: .battery, what: "20"), e + 1) }
            while ["below", "under", "to", "at", "less", "than", "down", "beneath", "only"].contains(w(e)) { e += 1 }
            let p = w(e).hasSuffix("%") ? String(w(e).dropLast()) : w(e)
            guard let n = Int(p) ?? num(e)?.n, (1...99).contains(n) else { return nil }
            e = Int(p) != nil ? e + 1 : num(e)!.next
            if ["percent", "%"].contains(w(e)) { e += 1 }
            return out(.init(kind: .battery, what: "\(n)"), e)
        }
        if ["the", "my", "a", "an"].contains(w(j)), ["second", "external", "new", "big", "other"].contains(w(j + 1)), ["display", "monitor", "screen"].contains(w(j + 2)), w(j + 3) == "is" || w(j + 3) == "gets", ["connected", "attached", "plugged", "disconnected", "unplugged"].contains(w(j + 4)) {
            return out(.init(kind: .display, what: ["disconnected", "unplugged"].contains(w(j + 4)) ? "off" : ""), w(j + 5) == "in" ? j + 6 : j + 5)
        }
        if ["the", "my", "a"].contains(w(j)), ["charger", "power", "display", "monitor", "mac", "laptop", "macbook"].contains(w(j + 1)), ["is", "gets"].contains(w(j + 2)), ["connected", "plugged", "disconnected", "unplugged"].contains(w(j + 3)) {
            let kind: Rhythm.Event.Kind = ["display", "monitor"].contains(w(j + 1)) ? .display : .power
            return out(.init(kind: kind, what: w(j + 3).hasPrefix("dis") || w(j + 3).hasPrefix("un") ? "off" : ""), w(j + 4) == "in" ? j + 5 : j + 4)
        }
        if let (n, e) = app(j, until: ["opens", "starts", "launches", "is", "gets"]) {
            if ["is", "gets"].contains(w(e)) { guard ["opened", "started", "launched", "closed", "quit"].contains(w(e + 1)) else { return file(j, landed: false, out) }; return out(.init(kind: ["closed", "quit"].contains(w(e + 1)) ? .quits : .opens, what: n), e + 2) }
            return out(.init(kind: .opens, what: n), w(e + 1) == "up" ? e + 2 : e + 1)
        }
        if let (n, e) = app(j, until: ["quits", "closes"]) { return out(.init(kind: .quits, what: n), e + 1) }
        return after ? nil : file(j, landed: false, out)
    }
    /// What has been found, with its task: behind the event, or in front of it (`last`: where the task begins).
    private func set(_ e: Rhythm.Event, _ i: Int, _ left: Int?, _ last: Int?, _ s: Int) -> PlanWords.Found? {
        let l: String
        if let last { guard i == t.count else { return nil }; l = text(last, s) } else { guard let b = task(i, t.count), !timed(b, t.count) else { return nil }; l = text(b, t.count) }
        return l.isEmpty ? nil : .init(rhythm: Rhythm(unit: .event, event: e), task: l, name: PlanWords.name(l), left: left)
    }
    /// wenn ich excel öffne …, sobald eine pdf in downloads landet …
    private func ereignis(_ s: Int, _ last: Int?) -> PlanWords.Found? {
        var j = s, each = false
        if w(j) == "immer" { guard w(j + 1) == "wenn" else { return nil }; j += 1; each = true }
        j += 1
        func out(_ kind: Rhythm.Event.Kind, _ what: String, _ e: Int, _ left: Int? = nil) -> PlanWords.Found? { set(.init(kind: kind, what: what), e, left, last, s) }
        // (Words for times are English by now: “ein” is “a”, “an” is “on”.)
        func article(_ i: Int) -> Int { ["den", "das", "der", "die", "dem", "meinen", "mein", "meine", "meinem", "a", "neue", "neues", "neuer", "neuen", "externen", "zweiten", "großen"].contains(w(i)) ? article(i + 1) : i }
        let mac = Sentence.set("mac laptop rechner computer macbook"), screen = Sentence.set("monitor bildschirm display")
        let me = w(j) == "ich", i = me ? j + 1 : j, n = article(i)
        if me {
            var b = i; while ["wieder", "zurück", "zurueck", "da", "on", "at", "am"].contains(w(b)) || mac.contains(w(b)) && b > i { b += 1 }
            if ["bin", "komme"].contains(w(b)), (i..<b).contains(where: { ["zurück", "zurueck", "wieder"].contains(w($0)) }) { return out(.back, "", b + 1, each ? nil : 1) }
            if w(b) == "zurückkomme" || w(b) == "zurückkehre" { return out(.back, "", b + 1, each ? nil : 1) }
            if mac.contains(w(n)), ["entsperre", "aufklappe", "einschalte", "hochfahre", "starte", "aufwecke", "öffne", "anmache"].contains(w(n + 1)) { return out(.back, "", n + 2) }
            let on = Set(["anschließe", "anschliesse", "einstecke", "anstecke", "verbinde"]), off = Set(["abziehe", "ausstecke", "trenne", "abstecke"])
            if screen.contains(w(n)), on.union(off).contains(w(n + 1)) { return out(.display, off.contains(w(n + 1)) ? "off" : "", n + 2) }
            if ["ladekabel", "netzteil", "ladegerät", "strom", "mac", "laptop"].contains(w(n)), on.union(off).contains(w(n + 1)) { return out(.power, off.contains(w(n + 1)) ? "off" : "", n + 2) }
        }
        if ["akku", "batterie"].contains(w(n)) {
            let e = ["unter", "on", "auf", "bei", "at"].contains(w(n + 1)) ? n + 2 : n + 1
            if ["leer", "niedrig", "schwach"].contains(w(e)), w(e + 1) == "is" || w(e + 1) == "ist" { return out(.battery, "20", e + 2) }
            guard let m = Int(w(e).replacingOccurrences(of: "%", with: "")) ?? num(e)?.n, (1...99).contains(m) else { return nil }
            var f = e + 1; if w(f) == "prozent" { f += 1 }
            return ["fällt", "ist", "sinkt", "geht", "kommt", "hat"].contains(w(f)) ? out(.battery, "\(m)", f + 1) : nil
        }
        // (irgend)eine neue pdf in downloads landet
        var f = n
        if let p = Sentence.kinds[w(f)] ?? (["datei", "file", "download"].contains(w(f)) ? "*" : nil), !me || w(f) != "download" {
            f += 1; if ["datei", "dokument", "file"].contains(w(f)) { f += 1 }
            var folder = me ? "Downloads" : ""
            if ["in", "im", "auf", "on"].contains(w(f)) {
                let g = article(f + 1)
                guard let d = ["downloads": "Downloads", "download-ordner": "Downloads", "downloadordner": "Downloads", "downloads-ordner": "Downloads", "schreibtisch": "Desktop", "desktop": "Desktop", "dokumente": "Documents", "dokumenten": "Documents"][w(g)] else { return nil }
                folder = d; f = g + 1; if ["ordner"].contains(w(f)) { f += 1 }
            }
            let e = folder.isEmpty ? nil : ["gespeichert", "abgelegt", "geladen"].contains(w(f)) && w(f + 1) == "wird" ? f + 2 : (me ? ["herunterlade", "runterlade", "lade", "speichere"] : ["landet", "ankommt", "auftaucht", "erscheint", "liegt", "kommt", "eintrifft"]).contains(w(f)) ? f + 1 : nil
            if let e { return out(.file, "~/\(folder)/\(p)", e) }
        }
        for len in 1...3 {
            let e = n + len
            guard e <= t.count, w(e - 1) != "" else { return nil }
            let opens = me ? ["öffne", "starte", "aufmache", "öffnen"].contains(w(e)) : ["startet", "aufgeht", "öffnet"].contains(w(e)), quits = me ? ["schließe", "schliesse", "beende", "zumache"].contains(w(e)) : ["schließt", "zugeht"].contains(w(e))
            let done = !me && w(e + 1) == "wird" && ["geöffnet", "gestartet", "geschlossen", "beendet"].contains(w(e))
            if opens || quits || done { return name(n, e).flatMap { out(quits || ["geschlossen", "beendet"].contains(w(e)) ? .quits : .opens, $0, done ? e + 2 : e + 1) } }
            if ["die", "der", "das", "den", "a", "und", "and", "ich", "datei", "ordner", "tür", "fenster", "seite", "mail", "email", "in", "auf"].contains(w(e - 1)) { return nil }
        }
        return nil
    }

    private static let spelled = ["vs code": "VS Code", "vscode": "VS Code", "xcode": "Xcode", "powerpoint": "PowerPoint", "whatsapp": "WhatsApp", "facetime": "FaceTime", "textedit": "TextEdit", "imovie": "iMovie", "itunes": "iTunes", "garageband": "GarageBand", "indesign": "InDesign", "onenote": "OneNote", "chatgpt": "ChatGPT", "quicktime": "QuickTime", "github desktop": "GitHub Desktop"]
    /// The name of an app: up to three words, until something is to be done, or until one of `until`.
    /// `last`: nothing else comes behind it.
    private func app(_ i: Int, until: Set<String> = [], last: Bool = false) -> (String, Int)? {
        let no = Sentence.set("a an the my this that it its new file files document folder window tab page website link app something anything i you he she we they and or in on at to for with door meeting email mail's project sheet deck someone somebody nothing everything one is are does takes") 
        for n in 1...4 {
            let e = i + n
            if n > 1, until.isEmpty, w(e - 1) == "app", let x = name(i, e - 1) { return (x, e) }
            guard e <= t.count, !no.contains(w(e - 1)), w(e - 1) != "" else { return nil }
            let stops = until.isEmpty ? (last ? e == t.count : t[e - 1].comma || task(e, t.count) != nil) : until.contains(w(e))
            guard stops, n <= 3 else { if n > 3 { return nil }; continue }
            if !until.isEmpty, e >= t.count { return nil }
            return name(i, e).map { ($0, e) }
        }
        return nil
    }
    private func name(_ i: Int, _ e: Int) -> String? {
        let raw = String(text[t[i].r.lowerBound..<t[e - 1].r.upperBound])
        guard raw.count <= 40, !raw.contains(".") || raw.lowercased() == "zoom.us" else { return nil }
        return Sentence.spelled[raw.lowercased()] ?? (raw == raw.lowercased() ? raw.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ") : raw)
    }
    private static let kinds = ["pdf": "*.pdf", "pdfs": "*.pdf", "zip": "*.zip", "csv": "*.csv", "docx": "*.docx", "xlsx": "*.xlsx", "png": "*.png", "jpg": "*.jpg", "dmg": "*.dmg", "mp3": "*.mp3", "mp4": "*.mp4", "txt": "*.txt", "pptx": "*.pptx", "excel": "*.xls*", "word": "*.doc*", "powerpoint": "*.ppt*", "spreadsheet": "*.xls*", "zips": "*.zip", "csvs": "*.csv", "spreadsheets": "*.xls*", "presentation": "*.ppt*", "presentations": "*.ppt*", "epub": "*.epub", "gif": "*.gif", "svg": "*.svg", "json": "*.json", "wav": "*.wav", "mov": "*.mov", "heic": "*.heic", "jpeg": "*.jp*g"]
    /// “a pdf lands in downloads”, “a new file arrives on my desktop”. `landed`: that it arrives has been said.
    private func file(_ i: Int, landed: Bool, _ out: (Rhythm.Event, Int, Int?) -> PlanWords.Found?) -> PlanWords.Found? {
        var j = i, pattern0: String?
        let small = ["a", "an", "any", "another", "new", "some", "one", "more", "fresh"], many = Sentence.kinds[w(j)] != nil && w(j).hasSuffix("s") || ["files", "downloads"].contains(w(j))
        if w(j) == "something" || w(j) == "anything", !landed { pattern0 = "*"; j += w(j + 1) == "new" ? 1 : 0 }
        guard small.contains(w(j)) || many || pattern0 != nil else { return nil }
        while pattern0 == nil, small.contains(w(j)) { j += 1 }
        var pattern: String, e = j + 1
        if let p = pattern0 { pattern = p } else if let p = Sentence.kinds[w(j)] { pattern = p; if ["file", "document", "files", "archive"].contains(w(e)) { e += 1 } else if ["excel", "word", "powerpoint"].contains(w(j)) { return nil } }
        else if ["file", "download", "files", "downloads"].contains(w(j)) { pattern = "*" } else { return nil }
        if !landed {
            if ["download", "downloads"].contains(w(j)), ["finishes", "finish", "completes"].contains(w(e)) || w(e) == "is" && ["done", "finished", "complete"].contains(w(e + 1)) { return pattern0 == nil && w(i) != "the" ? out(.init(kind: .file, what: "~/Downloads/*"), w(e) == "is" ? e + 2 : e + 1, nil) : nil }
            if ["lands", "arrives", "appears", "comes", "drops", "goes", "shows", "pops", "turns", "ends", "land", "arrive", "appear", "come", "drop", "show", "pop"].contains(w(e)) { e += 1; if ["up", "in", "down"].contains(w(e)), w(e) != "in" || ["in", "to", "my", "on"].contains(w(e + 1)) && w(e + 1) != "my" { e += 1 } }
            else if w(e) == "is" || w(e) == "gets", ["saved", "added", "downloaded", "dropped", "moved", "put", "copied", "placed"].contains(w(e + 1)) { if w(e + 1) == "downloaded", !["in", "to", "into"].contains(w(e + 2)) { return out(.init(kind: .file, what: "~/Downloads/" + pattern), e + 2, nil) }; e += 2 }
            else { return nil }
        }
        if ["in", "into", "to", "on", "onto"].contains(w(e)) {
            e += 1; if ["my", "the"].contains(w(e)) { e += 1 }
            guard let f = ["downloads": "Downloads", "download": "Downloads", "desktop": "Desktop", "documents": "Documents", "pictures": "Pictures", "movies": "Movies", "music": "Music"][w(e)] else { return nil }
            e += 1; if w(e) == "folder" { e += 1 }
            return out(.init(kind: .file, what: "~/\(f)/\(pattern)"), e, nil)
        }
        // “when I download a pdf” needs no folder. “When a file arrives” does.
        return landed && w(i - 1) == "download" && w(e) != "from" ? out(.init(kind: .file, what: "~/Downloads/" + pattern), e, nil) : nil
    }

    // MARK: about the plans there are

    private static let planWords = set("plan plans task tasks routine routines schedule scheduled automation automations job jobs")
    /// Files and things that people also delete, stop and move: they are no name for a plan by themselves.
    private static let things = set("downloads download desktop project projects file files folder folders mail mails email emails inbox calendar documents document photos music notes note report reports page tab window app news sheet table text screen all everything")
    private static func stem(_ s: String) -> String { var x = s; for e in ["'s", "ing", "s"] where x.count > e.count + 3 && x.hasSuffix(e) { x.removeLast(e.count); break }; return x }

    /// How a plan can be called besides its name: “the friday cleanup”, “the daily backup”. By its rhythm, and by what it does.
    private func nicknames(_ p: Plan) -> (rhythm: Set<String>, task: Set<String>) {
        var r: Set<String> = []
        let y = p.rhythm, hour = y.times.first.map { $0 / 60 }
        switch y.unit {
        case .days, .weeks:
            if y.weekdays.count <= 3 { r.formUnion(y.weekdays.map { Rhythm.dayNames[min(max($0, 1), 7) - 1].lowercased() }) }
            if y.weekdays == [2, 3, 4, 5, 6] { r.formUnion(["weekday", "weekdays"]) }; if y.weekdays == [1, 7] { r.insert("weekend") }
            if y.every == 1, y.weekdays.isEmpty || y.weekdays.count >= 5 { r.insert("daily") }; if y.weekdays.count == 1, y.unit == .weeks || y.every == 1 { r.insert("weekly") }
        case .months: r.insert(y.every == 12 ? "yearly" : y.every == 3 ? "quarterly" : "monthly")
        case .hours: if y.every == 1 { r.insert("hourly") }
        default: break
        }
        if let h = hour, y.unit != .minutes, y.unit != .hours { r.insert(h < 5 || h >= 20 ? "nightly" : h < 12 ? "morning" : h < 17 ? "afternoon" : "evening"); if h >= 20 { r.formUnion(["night", "evening"]) } }
        return (Set(r.map(Sentence.stem)), Set(Sentence.split(String(p.task.prefix(200))).map { Sentence.stem($0.s) }))
    }
    private static let filler = set("the my a an that this which of up to in on for and it its your our thing thing's things stuff one das der die den dem mein meine meinen beim from about with called named")

    /// The plan that `l` names: all of these words belong to it, and enough of them. `sure`: the words must not mean anything
    /// else either, a file for example.
    private func named(_ l: [String], _ plans: [Plan], sure: Bool) -> Plan? {
        // “a backup” is a new one.
        if ["a", "an", "another", "new"].contains(l.first ?? "") { return nil }
        let said = l.filter { !Sentence.filler.contains($0) }
        let hinted = said.contains { Sentence.planWords.contains($0) }
        let core = said.map(Sentence.stem).filter { !Sentence.planWords.contains($0) && !Sentence.planWords.contains($0 + "s") }
        guard !core.isEmpty else { return hinted && plans.count == 1 && !said.contains { $0.hasSuffix("s") } ? plans[0] : nil }
        var full: [Plan] = [], part: [Plan] = []
        let loose = l.contains { ["thing", "thing's", "things", "stuff", "one"].contains($0) }
        for p in plans {
            let own = Sentence.split(p.name).map(\.s).filter { !Sentence.filler.contains($0) }.map(Sentence.stem)
            var set = Set(own); if set.contains("clean") { set.insert("cleanup") }; if set.contains("cleanup") { set.insert("clean") }
            let more = nicknames(p)
            func close(_ a: String, _ b: Set<String>) -> Bool { b.contains(a) || a.count >= 5 && b.contains { $0.first == a.first && abs($0.count - a.count) < 2 && $0.count >= 5 && Sentence.slipsBetween(Array(a), Array($0)) == 1 && !Sentence.things.contains(a) } }
            let hit = core.filter { close($0, set) }
            guard !hit.isEmpty, core.allSatisfy({ close($0, set) || more.rhythm.contains($0) || more.task.contains($0) }) else { continue }
            if own.allSatisfy({ o in core.contains { close($0, [o]) } || o == "clean" && core.contains("cleanup") }) { full.append(p); continue }
            // One word of it is enough when it is not the name of something else.
            let clear = hit.contains { !Sentence.things.contains($0) && !Sentence.things.contains($0 + "s") }
            // Of “exchange rates” that is the rates, of “backup the project” the backup. “The morning thing” says that it is one.
            let head = [own.last ?? ""] + (["backup", "clean", "cleanup"].contains(own.first ?? "") || Sentence.verbs.contains(own.first ?? "") ? [own.first ?? "", "cleanup"] : [])
            guard loose || hinted || hit.contains(where: { close($0, Set(head)) }) else { continue }
            let byRhythm = core.contains { more.rhythm.contains($0) && !set.contains($0) }
            if hinted && (hit.count == core.count || clear) || clear && (sure ? byRhythm : hit.count == core.count || byRhythm) { part.append(p) }
        }
        return full.count == 1 ? full[0] : full.isEmpty && part.count == 1 ? part[0] : nil
    }

    /// German orders, said in English words.
    private static let germanOrders: [([String], [String])] = {
        let table: [(String, String)] = [("zeig mir", "show me"), ("zeige mir", "show me"), ("was kam bei", "what came of"), ("was kam beim", "what came of"), ("was ist aus", "what came of"), ("was wurde aus", "what came of"), ("was hat", "what did"), ("wie lief", "how was"), ("wie war", "how was"), ("hat", "did"), ("was ist", "what is"), ("welche", "which"),
            ("ich brauche", "i don't need"), ("nicht mehr", "anymore"), ("nicht", "not"), ("kein", "no"), ("keine", "no"), ("keinen", "no"), ("führ", "run"), ("führe", "run"), ("mach", "run"), ("mache", "run"), ("starte", "run"), ("start", "run"), ("lass", "let"), ("pausier", "pause"), ("pausiere", "pause"), ("stopp", "pause"), ("stoppe", "pause"), ("halte", "pause"), ("halt", "pause"),
            ("lösch", "delete"), ("lösche", "delete"), ("entfern", "delete"), ("entferne", "delete"), ("streich", "delete"), ("streiche", "delete"), ("überspring", "skip"), ("überspringe", "skip"), ("setz", "resume"), ("setze", "resume"), ("aktivier", "resume"), ("aktiviere", "resume"), ("deaktivier", "pause"), ("deaktiviere", "pause"), ("verschieb", "move"), ("verschiebe", "move"), ("verleg", "move"), ("verlege", "move"), ("änder", "change"), ("ändere", "change"), ("schalt", "turn"), ("schalte", "turn"),
            ("jetzt", "now"), ("sofort", "now"), ("aufgaben", "tasks"), ("aufgabe", "task"), ("pläne", "plans"), ("plänen", "plans"), ("alles", "everything"), ("auf", "to"), ("wieder", "back"), ("sicherung", "backup"), ("laufen", "running"), ("gibt es", "are there"), ("morgige", "tomorrow's"), ("heutige", "today's"), ("nächste", "next"), ("für", "for"), ("vom", "of"), ("zum", "to"), ("auch", "please"), ("mal", "please")]
        return table.map { p in (p.0.split(separator: " ").map(String.init), p.1.split(separator: " ").map(String.init)) }
    }()
    private mutating func inEnglish() {
        guard deutsch || ["was", "wie", "welche", "zeig", "pausier", "pausiere", "lösch", "lösche", "überspring", "überspringe", "kein", "keine"].contains(w(0)) else { return }
        var out: [Tok] = [], i = 0
        while i < t.count {
            // The end of a verb that stands apart: mach … jetzt, setz … fort, lass … aus, was kam … raus
            if i == t.count - 1, i > 1, ["raus", "heraus", "fort", "rum", "durch", "weiter"].contains(w(i)) || ["on", "an"].contains(w(i)) && ["halte", "halt"].contains(w(0)) || w(i) == "aus" && ["führ", "führe"].contains(w(0)) || w(i) == "geworden" { break }
            let hit = Sentence.germanOrders.first { p in p.0.indices.allSatisfy { w(i + $0) == p.0[$0] } }
            let (words, n) = hit.map { ($0.1, $0.0.count) } ?? ([w(i)], 1)
            for (k, x) in words.enumerated() { out.append(Tok(s: x, r: t[i].r.lowerBound..<t[i + n - 1].r.upperBound, comma: k == words.count - 1 && t[i + n - 1].comma, colon: t[i].colon)) }
            i += n
        }
        // mach jetzt das backup, schalte das backup wieder ein
        if out.count > 2, out[1].s == "now" { let x = out.remove(at: 1); out.append(x) }
        if out.count > 2, out[0].s == "turn", ["a", "on"].contains(out[out.count - 1].s) { out[out.count - 1].s = "on" }
        // lass das backup heute aus, schalte das backup aus
        if let l = out.last?.s, ["aus", "weg", "ausfallen"].contains(l), out.count > 2 { if out[0].s == "let" { out[0].s = "skip"; out.removeLast() } else if out[0].s == "turn" { out[out.count - 1].s = "off" } }
        t = out
    }

    mutating func order(_ plans: [Plan], _ c: Calendar) -> PlanWords.Order? {
        inEnglish()
        var l = t.map(\.s)
        func cut(_ r: Range<Int>, _ x: inout Sentence, _ l: inout [String]) { x.t.removeSubrange(r); l.removeSubrange(r) }
        while let f = l.first, Sentence.polite.contains(f), l.count > 1, !(f == "just" && l.count == 2) { cut(0..<1, &self, &l) }
        for p in ["can you", "could you", "would you", "will you", "kannst du", "könntest du", "i want you to", "i'd like you to", "you can", "go ahead and"].map({ $0.split(separator: " ").map(String.init) }) where l.count > p.count + 1 && Array(l.prefix(p.count)) == p { cut(0..<p.count, &self, &l) }
        while let f = l.first, Sentence.polite.contains(f), l.count > 1 { cut(0..<1, &self, &l) }
        /// It has been said that it is about this moment, or that it is to be so once more.
        var now1 = false, again = false
        while let f = l.last, l.count > 1 {
            if ["please", "thanks", "claude", "bitte", "asap", "immediately"].contains(f) { cut(l.count - 1..<l.count, &self, &l) }
            else if f == "now", !["for", "from"].contains(l[l.count - 2]) { now1 = true; let n = l[l.count - 2] == "right" ? 2 : 1; cut(l.count - n..<l.count, &self, &l) }
            else if f == "away", l[l.count - 2] == "right" || l[l.count - 2] == "straight", l.count > 2 { now1 = true; cut(l.count - 2..<l.count, &self, &l) }
            else if f == "again", l.count > 2 { again = true; cut(l.count - 1..<l.count, &self, &l) }
            else if f == "me", l[l.count - 2] == "for", l.count > 3 { cut(l.count - 2..<l.count, &self, &l) }
            else { break }
        }
        guard t.count >= 1, t.count <= 22, !t.contains(where: \.colon) || t.allSatisfy({ !$0.colon || $0.s == w(t.count - 1) }) else { return nil }
        if Sentence.lists(l) { return .list }
        guard !plans.isEmpty else { return nil }

        if let o = whatCame(l, plans) { return o }
        guard !text.contains("?") || Sentence.set("can could kannst könntest").contains(text.lowercased().split(separator: " ").first.map(String.init) ?? "") else { return nil }

        // What is said in more than one word, or without a verb.
        func starts(_ s: String) -> Int? { let p = s.split(separator: " ").map(String.init); return l.count > p.count && Array(l.prefix(p.count)) == p ? p.count : nil }
        func ends(_ s: String) -> Int? { let p = s.split(separator: " ").map(String.init); return l.count > p.count + 1 && Array(l.suffix(p.count)) == p ? p.count : nil }
        var v = l[0], from = 1
        for (a, b) in [("get rid of", "delete"), ("throw out", "delete"), ("throw away", "delete"), ("leave out", "skip"), ("kick off", "run"), ("i want", "want"), ("i need", "want"), ("i'd like", "want"), ("i no longer need", "no longer"), ("i no longer want", "no longer"), ("fire off", "run"), ("fire up", "run"), ("go ahead with", "run"), ("bring back", "resume"), ("carry on with", "resume"), ("go on with", "resume"), ("hold off on", "pause"), ("hold off", "pause"), ("take a break from", "pause")] { if let n = starts(a) { v = b; from = n } }
        if v == "no longer" { return end0(l, from, plans) }
        // “start the backup up again”, “get the backup going again”
        if again, ["start", "get"].contains(v), l.count > 2, ["up", "going", "running", "started"].contains(l[l.count - 1]) { v = "resume"; cut(l.count - 1..<l.count, &self, &l) }
        // “leave the backup out tonight”
        if v == "leave", let n = l.firstIndex(of: "out"), n > 1 { v = "skip"; cut(n..<n + 1, &self, &l) }
        // “only run the morning brief on mondays”, “the exchange rates only on weekdays”
        var only = false
        if let n = l.firstIndex(of: "only"), n < l.count - 1 { only = true; cut(n..<n + 1, &self, &l); if n == 0 { v = l[0] } }
        if ["put", "place"].contains(v), let n = ends("on hold") ?? ends("on pause") ?? ends("on ice") { v = "pause"; cut(l.count - n..<l.count, &self, &l) }
        // “… until monday” stands behind it
        else if ["put", "place"].contains(v), let n = l.firstIndex(of: "hold") ?? l.firstIndex(of: "ice"), n > 2, l[n - 1] == "on", n + 1 < l.count { v = "pause"; cut(n - 1..<n + 1, &self, &l) }
        if v == "take", let n = ["off the list", "off my list", "off the schedule", "off my plans", "off the plans", "off my schedule"].compactMap(ends).first { v = "delete"; cut(l.count - n..<l.count, &self, &l) }
        // “i don't need the morning brief tomorrow” is about one time.
        if starts("i don't need") ?? starts("i don't want") ?? starts("no need for") != nil, let x = l.last, ["today", "tonight", "tomorrow"].contains(x) { v = "skip"; from = 3 }
        if let n = starts("i don't need") ?? starts("i don't want") ?? starts("don't need") ?? starts("we don't need"), let m = ends("anymore") ?? ends("any more") ?? ends("any longer") {
            // Somebody may say that of a thing, too: only by its whole name, and it can be brought back.
            return named(Array(l[n..<l.count - m]), plans, sure: true).map { .remove($0.id) }
        }
        if ["turn", "switch", "bring", "start", "put"].contains(v), l.count > 2 {
            // turn off the backup, turn the backup off, turn the backup back on
            if ["on", "off"].contains(l[1]), v != "start", v != "bring" { v += " " + l[1]; from = 2 }
            else if ["on", "off"].contains(l[l.count - 1]), v == "turn" || v == "switch" || l[l.count - 2] == "back" { v = v == "switch" ? "switch " + l[l.count - 1] : "turn " + l[l.count - 1]; cut(l.count - 1..<l.count, &self, &l); if l.count > 2, l[l.count - 1] == "back" { cut(l.count - 1..<l.count, &self, &l) } }
            else if v == "bring", l[l.count - 1] == "back" { v = "resume"; cut(l.count - 1..<l.count, &self, &l) }
        }
        if ["stop", "start", "resume", "quit", "continue", "keep"].contains(v), l.count > 2, ["doing", "running", "with", "making", "sending"].contains(l[1]) { from = 2; if v == "quit" { v = "stop" }; if v == "keep" { return nil } }
        if v == "let", l.count > 3, let n = l.firstIndex(of: "run"), n > 1 {
            // let the backup run now, … run again, … run at 9
            if n == l.count - 1 { v = again ? "resume" : "run"; cut(n..<n + 1, &self, &l) } else { v = "run"; cut(n..<n + 1, &self, &l); return moved(from, "make", plans, c) }
        }
        if again, v == "start" { v = "start again" }
        // “turn the backup off until monday”
        if ["turn", "switch"].contains(v), let n = l.firstIndex(where: { ["on", "off"].contains($0) }), n > 1, n + 1 < l.count, ["until", "till", "for", "this", "today", "tonight", "tomorrow"].contains(l[n + 1]) { v += " " + l[n]; cut(n..<n + 1, &self, &l) }
        if only || ["earlier", "later", "sooner"].contains(l[l.count - 1]), v != "skip", v != "pause" { return moved(["run", "do", "start", "make", "set", "check", "move", "push", "bring", "change", "want"].contains(v) ? from : 0, "", plans, c, otherwise: true) }
        // “the backup off”
        if l.count > 1, l.count < 6, ["on", "off"].contains(l[l.count - 1]), ![" on", " off"].contains(where: v.hasSuffix), let p = named(Array(l.dropLast()), plans, sure: true) { return l[l.count - 1] == "on" ? .resume(p.id) : .pause(p.id, until: nil) }
        var no = false
        if ["no", "not"].contains(v), l.count > 1 { no = true; if ["more", "need"].contains(l[1]) { return nil } }
        if ["don't", "do"].contains(v), l.count > 3, ["run", "do", "make", "start"].contains(l[v == "do" ? 2 : 1]), v != "do" || l[1] == "not" { no = true; from = v == "do" ? 3 : 2 }

        // A time at the end: until monday, tomorrow, to 7:30.
        var end = t.count, until: Date?, day: Int?
        func midnight(_ d: Int) -> Date { k.date(d, 0).addingTimeInterval(-1) }
        let today = k.day(now), nextMonday = today + 7 - (PlanClock.weekday(today) + 5) % 7
        search: for n in from..<max(t.count, from) where n > from || ["until", "till", "for"].contains(w(n)) {
            if ["until", "till", "til"].contains(w(n)) {
                if w(n + 1) == "further" && w(n + 2) == "notice" || w(n + 1) == "i" && ["say", "tell", "ask"].contains(w(n + 2)) { end = n; break }
                if ["new", "the"].contains(w(n + 1)), w(t.count - 1) == "year" || w(t.count - 1) == "year's", w(t.count - 2) == "new" { until = midnight(PlanClock.day(PlanClock.parts(today).y + 1, 1, 1)); end = n; break }
                if w(n + 1) == "next", n + 3 == t.count, w(n + 2) == "week" { until = midnight(nextMonday); end = n; break }
                if w(n + 1) == "next", n + 3 == t.count, w(n + 2) == "month" { let p = PlanClock.parts(today); until = midnight(PlanClock.day(p.y + (p.m == 12 ? 1 : 0), p.m % 12 + 1, 1)); end = n; break }
                if n + 2 == t.count, let m = Sentence.months[w(n + 1)] { let p = PlanClock.parts(today); until = midnight(PlanClock.day(p.y + (m <= p.m ? 1 : 0), m, 1)); end = n; break }
                if ["after", "the"].contains(w(n + 1)), w(n + 2) == "weekend" || w(n + 3) == "weekend" { if w(n + 1) == "after" || w(n + 2) == "after" { until = midnight(nextMonday); end = n; break }; return nil }
                if w(n + 1) == "the", nth(n + 2) != nil, n + 3 == t.count, let (d, _) = single(n + 1), d > today { until = midnight(d); end = n; break }
                guard let (x, e) = phrase(n + 1), e == t.count, !x.back, x.after == nil else { return nil }
                var y = x
                // “until Monday” ends when Monday begins, “until tomorrow morning” at eight, “until tonight” at eight.
                if x.times.isEmpty, x.part == nil, !x.tonight { guard let d = x.day, d > today else {
                        if let d = x.day, d == today, PlanClock.weekday(d) == abs(Sentence.days[w(n + 1)] ?? 0) { until = midnight(d + 7); end = n; break }
                        return nil }
                    until = midnight(d) }
                else { if y.times.isEmpty, y.day == nil { y.day = today }; guard let r = rhythm(y, c), let d = r.start else { return nil }; until = d.addingTimeInterval(-1) }
                end = n; break
            }
            let j = w(n) == "for" ? (w(n + 1) == "the" && w(n + 2) == "next" ? n + 3 : n + 1) : n
            if w(n) == "for" {
                if w(n + 1) == "now", n + 2 == t.count { end = n; break }
                if ["good", "ever"].contains(w(n + 1)), n + 2 == t.count { end = n; break }
                if let (a, e) = span(j) ?? (w(j) == "week" ? (7 * 86_400.0, j + 1) : nil), e == t.count { until = now.addingTimeInterval(a); end = n; break }
                if ["a", "one", "month"].contains(w(j)), w(j) == "month" || w(j + 1) == "month", (w(j) == "month" ? j + 1 : j + 2) == t.count {
                    let p = PlanClock.parts(today), m = p.m % 12 + 1, y = p.y + (p.m == 12 ? 1 : 0); until = k.date(PlanClock.day(y, m, min(p.d, PlanClock.length(y, m))), k.minute(now)); end = n; break
                }
            }
            // over the weekend, this friday, on friday
            if n > from, w(n) == "over", w(n + 1) == "the", w(n + 2) == "weekend", n + 3 == t.count { until = midnight(nextMonday); end = n; break }
            if n > from, no || v == "cancel" || v == "drop", ["this", "on"].contains(w(n)), n + 2 == t.count, let d = Sentence.days[w(n + 1)], d > 0 { day = today + (d - PlanClock.weekday(today) + 7) % 7; end = n; break }
            // (for) today, tonight, tomorrow, this week, the rest of the week
            if n > from, j + 1 == t.count, let d = ["today": 0, "tonight": 0, "tomorrow": 1][w(j)] { day = today + d; end = n; break }
            if n > from, j + 2 == t.count, w(j) == "tomorrow", ["morning", "evening", "night", "afternoon"].contains(w(j + 1)) { day = today + 1; end = n; break }
            if n > from, w(j) == "this", w(j + 1) == "week", j + 2 == t.count { until = midnight(nextMonday); end = n; break }
            if n > from, w(j) == "the", w(j + 1) == "rest", w(j + 2) == "of", ["the", "this"].contains(w(j + 3)), w(j + 4) == "week", j + 5 == t.count { until = midnight(nextMonday); end = n; break }
        }
        if v == "stop" || v == "pause" || v == "cancel" || v == "delete", end == t.count, l.count > 2, ["completely", "altogether", "entirely", "permanently", "forever"].contains(l[l.count - 1]) { end -= 1 }
        if no {
            // “don’t run the backup tonight” is about one time. Without a day it might be about all of them.
            guard day != nil || until != nil else { return nil }
            v = until != nil ? "pause" : "skip"
        }
        let every = Sentence.set("everything all plans tasks automations routines")
        func whole(_ a: [String]) -> Bool {
            let m = a.filter { !["my", "the", "of", "them", "your", "scheduled", "planned", "die", "meine"].contains($0) }
            return !m.isEmpty && m.allSatisfy { every.contains($0) } && (m.contains { $0 != "all" } || a.contains("them"))
        }
        let a = Array(l[min(from, end)..<end])

        switch v {
        case "pause", "disable", "turn off", "switch off", "suspend", "halt", "stop", "mute", "deactivate", "freeze", "hold", "snooze":
            guard !a.isEmpty else { return nil }
            if whole(a) { return day != nil || v == "stop" && !a.contains(where: { Sentence.planWords.contains($0) }) || v == "mute" ? nil : .pause(nil, until: until) }
            guard v != "mute", let p = named(a, plans, sure: v == "hold" && until == nil) else { return nil }
            // “pause the brief for today” is one that is left out
            if let day { return skipped(p, day, c) }
            return .pause(p.id, until: until)
        case "resume", "enable", "turn on", "switch on", "unpause", "reactivate", "activate", "reenable", "re-enable", "restart", "continue", "start again":
            guard !a.isEmpty, end == t.count else { return nil }
            if whole(a) { return v == "restart" || v == "start again" && !a.contains(where: { Sentence.planWords.contains($0) }) || v == "continue" && a.contains("everything") ? nil : .resume(nil) }
            guard let p = named(a, plans, sure: ["restart", "continue", "start again"].contains(v)) else { return nil }
            // “start the backup again”: one that is switched off is wanted back; one that is on has to run once more.
            return v == "start again" && p.on ? .run(p.id) : .resume(p.id)
        case "run", "do", "start", "execute", "trigger", "launch", "begin", "perform":
            // “run the backup”, not “run the backup every day at 9”, and not “run the backup tomorrow”.
            guard end == t.count else { return nil }
            if a.contains("instead") || a.contains("from") || a.count > 3 && a.suffix(3) == ["from", "now", "on"] { return moved(from, v, plans, c) }
            let b = a.count > 1 && ["once", "early"].contains(a[a.count - 1]) ? Array(a.dropLast()) : a
            return named(b, plans, sure: v != "run" && v != "do" && v != "execute" && v != "trigger" && !now1).map { .run($0.id) }
        case "skip", "omit":
            var a = a
            for (n, x) in a.enumerated() {
                if let d = ["tomorrow's": 1, "tomorrow": 1, "today's": 0, "today": 0, "tonight's": 0, "tonight": 0][x] { day = today + d; a.remove(at: n); break }
                let bare = x.hasSuffix("'s") ? String(x.dropLast(2)) : x
                if let d = Sentence.days[bare], d > 0, !plans.contains(where: { $0.name.lowercased().contains(bare) }), n > 0 && ["on", "this", "next"].contains(a[n - 1]) || x != bare || n == a.count - 1 { day = today + (d - PlanClock.weekday(today) + 7) % 7; a.remove(at: n); if n > 0, ["on", "this", "next"].contains(a[n - 1]) { a.remove(at: n - 1) }; break }
            }
            for x in ["just this once", "this once", "this time", "next time", "one time", "the next time", "just once"].map({ $0.split(separator: " ").map(String.init) }) where a.count > x.count && Array(a.suffix(x.count)) == x { a.removeLast(x.count); break }
            if a.count > 1, a.last == "once" { a.removeLast() }
            a.removeAll { ["next", "one", "coming", "run", "no", "not", "upcoming"].contains($0) }
            // “the cleanup this week”: when it comes once in it. What comes every day pauses until Monday.
            var week = until != nil
            if let n = a.firstIndex(of: "week's"), n > 0, a[n - 1] == "this" { a.removeSubrange(n - 1...n); week = true; until = midnight(nextMonday) }
            if week, until == midnight(nextMonday), let p = named(a, plans, sure: false), p.rhythm.unit == .weeks || p.rhythm.unit == .days { return p.rhythm.unit == .weeks && p.rhythm.weekdays.count == 1 && p.rhythm.next(after: now, in: c).map { k.day($0) < nextMonday } ?? false ? .skip(p.id) : .pause(p.id, until: until) }
            guard until == nil, let p = a.allSatisfy({ ["the", "my"].contains($0) }) ? (plans.count == 1 ? plans[0] : nil) : named(a, plans, sure: false) else { return nil }
            return day.map { skipped(p, $0, c) } ?? .skip(p.id)
        case "delete", "remove", "cancel", "drop", "forget", "kill", "scrap", "ditch", "erase", "unschedule", "bin", "trash", "dump":
            guard !a.isEmpty, until == nil else { return nil }
            // Tonight’s only, and not all of them.
            if let d = day ?? ["tomorrow's": 1, "today's": 0, "tonight's": 0][a[0]].map({ today + $0 }) { let b = Sentence.set("tomorrow's today's tonight's").contains(a[0]) ? Array(a.dropFirst()) : a; return named(b, plans, sure: false).flatMap { v == "cancel" || v == "drop" ? skipped($0, d, c) : nil } }
            if a[0] == "next" || a.count > 1 && a[1] == "next" { return v == "cancel" || v == "drop" ? named(a.filter { $0 != "next" }, plans, sure: false).map { .skip($0.id) } : nil }
            return named(a, plans, sure: true).map { .remove($0.id) }
        case "move", "change", "shift", "reschedule", "set", "push", "make", "switch", "put", "bring", "delay", "postpone", "schedule", "adjust":
            return moved(from, v, plans, c)
        default:
            // “morning brief now”, “the backup at 11 instead”: its name, and nothing else.
            if now1 {
                let b = v == "want" ? a : Sentence.set("give show get send").contains(v) ? Array(l.dropFirst(l.count > 1 && l[1] == "me" ? 2 : 1)) : l
                return named(b, plans, sure: true).map { .run($0.id) }
            }
            return v == "want" ? moved(from, "", plans, c, otherwise: true, sure: true) : moved(0, "", plans, c)
        }
    }
    private func end0(_ l: [String], _ from: Int, _ plans: [Plan]) -> PlanWords.Order? { named(Array(l[from...]), plans, sure: true).map { .remove($0.id) } }

    /// what came of the backup, did the backup run, show me the last result of …
    private func whatCame(_ l: [String], _ plans: [Plan]) -> PlanWords.Order? {
        var l = l
        if l.count > 4, l[l.count - 2] == "on" || l[l.count - 2] == "last", Sentence.days[l[l.count - 1]] != nil { l.removeLast(2) }
        for x in ["today", "yesterday", "last night", "this morning", "last time", "tonight", "last week", "so far", "properly", "ok", "okay", "yet", "well", "successfully", "alright", "all right"].map({ $0.split(separator: " ").map(String.init) }) where l.count > x.count + 3 && Array(l.suffix(x.count)) == x { l.removeLast(x.count) }
        let shapes: [(String, String)] = [("what came of", ""), ("what became of", ""), ("what came out of", ""), ("what happened with", ""), ("what happened to", ""), ("what's the result of", ""), ("what is the result of", ""), ("what are the results of", ""), ("what was in", ""), ("what's in", ""), ("how did", "go"), ("how did", "turn out"), ("how did", "do"), ("how did", "work out"), ("how was", ""), ("how is", "doing"), ("how's", "doing"), ("how is", "going"), ("how's", "going"), ("how are", "doing"), ("did", "run"), ("did", "go through"), ("did", "work"), ("did", "work out"), ("did", "happen"), ("did", "succeed"), ("did", "fail"), ("did", "finish"), ("did", "complete"), ("has", "run"), ("has", "finished"), ("have", "finished"), ("is", "done"), ("is", "finished"), ("was", "successful"), ("was", "done"), ("what did", "do"), ("what did", "say"), ("what did", "find"), ("what did", "find out"), ("what did", "come up with"), ("what did", "bring"), ("what did", "show"), ("what did", "turn up"), ("what did", "produce"),
            ("any news from", ""), ("any news on", ""), ("any results from", ""), ("result of", ""), ("results of", ""), ("the result of", ""), ("the results of", ""), ("results from", ""), ("show me the result of", ""), ("show me the results of", ""), ("show me the results from", ""), ("show the result of", ""), ("show the results of", ""), ("show me the last result of", ""), ("show the last result of", ""), ("what was the result of", ""), ("what were the results of", ""), ("when did", "run"), ("when did", "last run"), ("when was the last", ""), ("status of", ""), ("last result of", ""), ("last results of", ""), ("show me what came of", ""), ("did anything come of", ""), ("show me what", "found"), ("show me what", "did"), ("show me what", "said"), ("show me the last", ""), ("show me the latest", ""), ("show the last", ""), ("open the last", ""), ("show me", "result"), ("show me", "results"), ("show", "result"), ("show", "results"), ("what did", "gemacht"), ("what did", "gefunden"), ("did", "geklappt"), ("did", "funktioniert"), ("what came of", "geworden")]
        for (a, b) in shapes {
            let x = a.split(separator: " ").map(String.init), y = b.split(separator: " ").map(String.init)
            guard l.count > x.count + y.count, Array(l.prefix(x.count)) == x, Array(l.suffix(y.count)) == y else { continue }
            var m = Array(l.dropFirst(x.count).dropLast(y.count))
            m.removeAll { ["last", "latest", "today", "today's", "yesterday", "yesterday's", "tonight's", "morning's", "run", "result", "results"].contains($0) }
            // “show me the last report” may be a file.
            if let p = named(m, plans, sure: a.hasSuffix("last") || a.hasSuffix("latest")) { return .what(p.id) }
        }
        return nil
    }
    /// It is left out only when it would really come on that day.
    private func skipped(_ p: Plan, _ day: Int, _ c: Calendar) -> PlanWords.Order? {
        guard let n = p.rhythm.next(after: max(now, p.skip.map { $0 < .distantFuture ? $0 : now } ?? now), in: c), k.day(n) == day else { return nil }
        return .skip(p.id)
    }
    /// “move the morning brief to 7:30”, “change the backup to every other day at 9pm”, “run the backup at 11pm instead”,
    /// “the morning brief an hour earlier”. `v`: "" when there is no verb; then it has to say that something is to be otherwise.
    private func moved(_ from: Int, _ v: String, _ plans: [Plan], _ c: Calendar, otherwise: Bool = false, sure: Bool = false) -> PlanWords.Order? {
        var end = t.count, instead = otherwise
        if w(end - 1) == "instead" { end -= 1; instead = true } else if end > 3, w(end - 3) == "from", w(end - 2) == "now", w(end - 1) == "on" { end -= 3; instead = true }
        if w(end - 1) == "only" { end -= 1 }
        if v == "", (from..<max(end - 1, from)).contains(where: { w($0) == "should" && ["run", "start", "happen", "come", "be"].contains(w($0 + 1)) }) { instead = true }
        // “at 5pm instead of 4”, “to 9 instead of 8”
        if let n = (from..<max(end, from)).first(where: { w($0) == "instead" && w($0 + 1) == "of" }), n + 2 < end {
            var x = When(); let at = w(n + 2) == "at" ? n + 3 : n + 2
            guard clock(at)?.1 == end || phrase(n + 2)?.1 == end || again(&x, n + 2) == end || single(n + 2)?.1 == end else { return nil }
            end = n; instead = true
        }
        var s = self; s.t = Array(t.prefix(end))
        /// What stands before the time: the plan, without the time it had.
        func object(_ n: Int) -> [String] {
            var a = (from..<n).map(w)
            while let l = a.last, ["run", "start", "happen", "come", "go", "should", "just", "back", "forward", "forwards", "be"].contains(l) { a.removeLast() }
            // “change the time of the backup to 9”, “move the brief from 8 to 7:30”
            if let o = a.firstIndex(of: "of"), a[..<o].allSatisfy({ ["the", "time", "start", "schedule"].contains($0) }) { a = Array(a[(o + 1)...]) }
            if let o = a.lastIndex(of: "from"), o > 0 { let (k, e) = s.phrase(from + o + 1).map { ($0.0.empty, $0.1) } ?? s.clock(from + o + 1).map { (false, $0.1) } ?? (true, 0); if !k, e == n { a = Array(a[..<o]) } }
            if a.count > 1, ["time", "schedule"].contains(a[a.count - 1]) { a.removeLast() }
            return a
        }
        // “by an hour”, “an hour earlier”, “half an hour later”
        if !["change", "schedule", "switch"].contains(v) {
            for n in from + 1..<max(end, from + 1) {
                let by = w(n) == "by" ? n + 1 : n
                guard let (secs, e) = s.span(by), secs.truncatingRemainder(dividingBy: 60) == 0, secs < 43_200 else { continue }
                let way: Int
                if e == end - 1, let x = ["earlier": -1, "sooner": -1, "later": 1, "back": 1, "forward": -1][w(e)] { way = x }
                else if e == end, by > n || ["delay", "postpone", "push", "bring"].contains(v) || ["back", "forward"].contains(w(n - 1)) { let b = (from..<n).map(w).last ?? ""; if ["forward", "up"].contains(b) || v == "bring" { way = -1 } else if ["back", "out"].contains(b) || ["push", "delay", "postpone"].contains(v) { way = 1 } else { continue } }
                else { continue }
                guard let p = named(object(n).filter { $0 != "up" && $0 != "out" }, plans, sure: v == ""), [.days, .weeks, .months].contains(p.rhythm.unit), !p.rhythm.times.isEmpty else { return nil }
                var r = p.rhythm; let l = r.times.map { $0 + way * Int(secs / 60) }
                guard l.allSatisfy({ (0..<1440).contains($0) }) else { return nil }
                r.times = l; return .time(p.id, r)
            }
        }
        for n in from + 1..<max(end, from + 1) {
            let to = ["to", "for"].contains(w(n)) || w(n) == "until" && ["push", "delay", "postpone"].contains(v) ? n + 1 : n
            if to == n, !(["make", "set", "run", "do", "put", "schedule", "start"].contains(v) || instead) { continue }
            if to == n, ["run", "do", "start"].contains(v), !instead, w(n) != "from" { continue }
            if v == "", !instead, to == n { continue }
            // “to every day at 8” and “to 7:30”: a clock without “at” is one here.
            var x = When(), e = to
            if let (y, f) = s.phrase(to) { x = y; e = f }
            else {
                let at = ["at"].contains(w(to)) ? to + 1 : to
                if let (k, f) = s.clock(at) { x.times = [k]; e = f }
            }
            if e < end, x.times.isEmpty, x.unit != nil || x.day != nil, let (k, f) = s.clock(e), f == end { x.times = [k]; e = f }
            if x.empty { x = When(); if let f = s.hours(&x, to) { e = f } }
            guard e == end, !x.empty || x.between != nil, x.after == nil else { continue }
            let a = object(n)
            guard let p = named(a, plans, sure: sure || v == "" && !instead || (v == "move" || v == "put" || v == "schedule") && !x.back && x.between == nil && !x.times.allSatisfy { $0.sure || $0.raw % 60 != 0 }) else { return nil }
            guard p.rhythm.unit != .event || x.back else { return nil }
            // Other hours for what comes every so often.
            if x.unit == nil, let b = x.between {
                guard [.minutes, .hours].contains(p.rhythm.unit) else { return nil }
                var y = When(); y.unit = p.rhythm.unit; y.every = p.rhythm.every; y.between = b; y.days = Set(p.rhythm.weekdays)
                return s.rhythm(y, c).map { .time(p.id, $0) }
            }
            if let d = x.day {
                // “to thursday”: another day of the week. A date, or tomorrow, would be one time only.
                guard p.rhythm.unit == .weeks, p.rhythm.weekdays.count == 1, x.part == nil, !x.tonight, Sentence.days[w(to)] != nil || w(to) == "on" && Sentence.days[w(to + 1)] != nil else { return nil }
                var r = p.rhythm; r.weekdays = [PlanClock.weekday(d)]
                if !x.times.isEmpty { guard let l = near(x, r.times.first ?? 540) else { return nil }; r.times = l }
                if r.every > 1 { r.start = nil; r.settle(now, c) }
                return .time(p.id, r)
            }
            if x.back {
                // “make it weekly”: at the hour it has.
                var y = x; if !x.clocked, [.days, .weeks, .months].contains(x.unit) { y.times = p.rhythm.times.map { Clock(raw: $0, sure: true) } }
                guard var r = s.rhythm(y, c) else { return nil }
                if [.minutes, .hours].contains(r.unit), [.minutes, .hours].contains(p.rhythm.unit) {
                    // More or less often, but in the same hours as before.
                    if r.between == nil, let b = p.rhythm.between { r.between = b; r.start = nil; r.zone = nil }
                    if r.weekdays.isEmpty { r.weekdays = p.rhythm.weekdays }
                }
                if !x.clocked, !p.rhythm.times.isEmpty, [.days, .weeks, .months].contains(r.unit) { r.times = p.rhythm.times; if r.every > 1 { r.start = nil; r.settle(now, c) } }
                else if x.part == nil, x.times.contains(where: { !$0.sure }), let l = near(x, p.rhythm.times.first ?? 540), !p.rhythm.times.isEmpty { r.times = l }
                return .time(p.id, r)
            }
            guard [.days, .weeks, .months].contains(p.rhythm.unit), !x.times.isEmpty, let old = p.rhythm.times.first, let l = near(x, old) else { return nil }
            var r = p.rhythm; r.times = l
            return .time(p.id, r)
        }
        return nil
    }
    /// “to 11” for something at ten in the evening is eleven in the evening.
    private func near(_ x: When, _ old: Int) -> [Int]? {
        let l = x.times.compactMap { k -> Int? in k.sure ? k.raw : x.part != nil ? Sentence.settled(k, x.part) : [k.raw % 720, k.raw % 720 + 720].min { abs($0 - old) < abs($1 - old) } }
        return l.count == x.times.count ? Set(l).sorted() : nil
    }
    /// “show my plans”, “what is scheduled”. Not “my schedule”: that is the calendar.
    private static func lists(_ l: [String]) -> Bool {
        var s = l.joined(separator: " ").replacingOccurrences(of: "what's", with: "what is")
        if s.hasPrefix("what do you do "), [" automatically", " by yourself", " on your own"].contains(where: s.hasSuffix) { return true }
        for x in [" at the moment", " right now", " currently", " automatically", " by yourself", " on your own", " for me", " today", " regularly", " in the background", " for you", " for me automatically"] where s.hasSuffix(x) && s.count > x.count + 8 { s = String(s.dropLast(x.count)) }
        if ["what is scheduled", "what is planned", "what have you planned", "what have you scheduled", "what do you have planned", "what do you have scheduled", "what have you got planned", "what have you got scheduled", "what is on your schedule", "what is on your list", "what do you have on your list", "what are you doing", "what is on the schedule", "what are you going to do", "what is coming up for you", "what runs", "what runs automatically", "what do you do automatically", "what are you doing automatically", "what do you do by yourself", "what do i have scheduled", "what have i scheduled", "what have i got scheduled", "what do you do every day", "what do you do for me every day", "what have i got you doing every day", "what have i got you doing", "what do i have you doing", "what do i have you doing every day", "what have you got lined up", "what do you have lined up", "what is lined up", "show me your schedule", "show your schedule", "was ist geplant", "what is geplant", "what did you geplant", "zeig meine pläne", "meine pläne", "geplante aufgaben", "show me everything you do", "show me everything that is scheduled", "show everything scheduled", "list everything scheduled", "what do you do every week"].contains(s) { return true }
        var m = l.filter { !set("show me list open see view display the my your all of what is are what's which do does i you have there got give manage edit up please current currently active existing any running run set right now still paused exist everything doing for automatically currently on every single meine die alle zeig").contains($0) }
        if m.first == "schedule", m.count == 2 { m = m[1] == "tasks" || m[1] == "list" ? ["scheduled", "tasks"] : m }
        let k = m.joined(separator: " ")
        // “which jobs do I have”, “open the plans” may be about a file: only the words that mean nothing else.
        guard ["plans", "scheduled tasks", "scheduled plans", "scheduled", "planned tasks", "automations", "scheduled jobs", "routines", "recurring tasks", "scheduled things", "claude's plans", "tasks scheduled", "tasks planned", "scheduled automations", "geplante tasks", "geplanten tasks"].contains(k), k != "scheduled" || l.contains("tasks") || l.contains("is") || l.contains("things") || l.contains("everything") else { return false }
        return !(l.first == "open" && k == "plans" && l.contains("the")) && !(l.contains("edit")) && !(l.contains("on") && k == "plans")
    }
}

// MARK: - wiring
//
// `PlanBook.shared` is in PlansCard.swift (its file lies in Claude9’s own folder). Any thread may use it.
//
//  start      Read `PlanBook.shared` once on a background thread. Is `trouble` set, say it once.
//  one timer  Set for `soonest` (at once when that is past, never longer than an hour), and again after `onChange`.
//             When it fires, after waking (NSWorkspace.didWakeNotification), and when the clock or the time zone changes
//             (.NSSystemClockDidChange, .NSSystemTimeZoneDidChange): `due()`.
//  due        Only when it can be done: not while Safety.shared.stopped or ScreenLock.blocked. What is not asked for is not lost.
//             For each: `began(id, at:)` right before the work starts, `ended(id, "done"/"failed", said, files:)` afterwards.
//             Not now (Claude is busy, “In 10 minutes”): `putOff(id, at:, until:)`. The person says no: `ended(id, "skipped", …)`.
//  happened   opens/quits: NSWorkspace didLaunch/didTerminateApplication, localizedName. back: the unlock, or first input after
//             a long pause. power, battery, display, file: see `Rhythm.Event`. Files: only when complete.
//  a command  `PlanWords.order`, then `PlanWords.plan`, before Instant and Claude. nil: it is not ours.
