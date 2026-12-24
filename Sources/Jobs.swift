import AppKit

/// Added to the system prompt of a job: work that a stronger Claude does by itself, in a folder, without the screen.
let jobBrief = """
You work for a person through Claude9, an app on their Mac. This is a background job: nobody watches and nobody answers questions, so decide sensibly and finish the work. The current folder was chosen for this work: use it without asking, and create and change nothing outside it. If it holds a CLAUDE.md, README or similar, read that first and keep to its conventions. Keep a short to-do list when there are several steps. Check your own work by running it, and fix what fails. Never send or post anything, never buy anything, never delete the person's own files, never touch settings. If something is refused, do not look for a way around it; say so in the report. Nobody can type a password: never run anything that makes macOS ask for an administrator (sudo, installers, the first setup of Xcode). Before the iPhone simulator or xcodebuild, run “xcodebuild -checkFirstLaunchStatus”: when that fails, Xcode has never been set up on this Mac, so do without both and say so. End only when nothing of yours is still running. What the person should get lies at the top of the current folder at the end, under clear names; what you needed only for yourself (scripts, notes, downloads) goes into a subfolder called work. Claude9 then hands the finished files to them, so do not write where the folder is. Your last message is the report, in plain words: what you made, what is worth knowing about it, and what is unsure. Never ask them to run a command or to move a file. At most 6 short sentences.
"""

// MARK: - processes

/// What a job has started, and the programs those started. Asked from the system by process number together with
/// the start time: a number that was given to another program since is then never mistaken for the job's own.
private enum Procs {
    /// When it was started, in microseconds; nil when there is no such process (one that has only not been collected yet counts as gone).
    static func started(_ pid: pid_t) -> UInt64? { info(pid).map { $0.pbi_start_tvsec * 1_000_000 + $0.pbi_start_tvusec } }
    static func parent(_ pid: pid_t) -> pid_t? { info(pid).map { pid_t($0.pbi_ppid) } }

    private static func info(_ pid: pid_t) -> proc_bsdinfo? {
        var i = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &i, size) == size, i.pbi_status != UInt32(SZOMB) else { return nil }
        return i
    }

    /// Everything below `pid`, children of children included.
    static func below(_ pid: pid_t) -> [pid_t: UInt64] {
        var all: [pid_t: UInt64] = [:], next = [pid]
        while let p = next.popLast(), all.count < 2000 {
            var kids = [pid_t](repeating: 0, count: 512)
            let n = proc_listchildpids(p, &kids, Int32(kids.count * MemoryLayout<pid_t>.size))
            for k in kids.prefix(max(0, min(Int(n), kids.count))) where k > 1 && all[k] == nil {
                if let s = started(k) { all[k] = s; next.append(k) }
            }
        }
        return all
    }

    /// Programs that a job put into the background ("server &"): the shell that started them is gone, so nothing leads
    /// from the job to them any more. They are known by a mark in their environment. macOS does not show that for its
    /// own programs (sh, sleep); those are known by working in the job's folder, if that is one Claude9 made (`folder`).
    static func orphans(mark: String, folder: String?, since: UInt64) -> [pid_t: UInt64] {
        var pids = [pid_t](repeating: 0, count: 8192), found: [pid_t: UInt64] = [:]
        let n = Int(proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &pids, Int32(pids.count * MemoryLayout<pid_t>.size))) / MemoryLayout<pid_t>.size
        let sign = Data("CLAUDE9_JOB=\(mark)".utf8)
        for p in pids.prefix(max(0, n)) {
            guard let i = info(p), i.pbi_ppid == 1, i.pbi_start_tvsec * 1_000_000 + i.pbi_start_tvusec >= since else { continue }
            var mine = false
            var mib = [CTL_KERN, KERN_PROCARGS2, p], size = 0
            if sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 {
                var buf = Data(count: size)
                mine = buf.withUnsafeMutableBytes { sysctl(&mib, 3, $0.baseAddress, &size, nil, 0) } == 0 && buf.range(of: sign) != nil
            }
            if !mine, let folder {
                var v = proc_vnodepathinfo()
                let len = Int32(MemoryLayout<proc_vnodepathinfo>.size)
                if proc_pidinfo(p, PROC_PIDVNODEPATHINFO, 0, &v, len) == len {
                    let dir = withUnsafeBytes(of: &v.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
                    mine = dir == folder || dir.hasPrefix(folder + "/")
                }
            }
            // "open" hands its environment on to the app it starts. Such an app is the person's from then on, like any other
            // on their screen, perhaps their browser: it is never ended. It leads a process group of its own; what a shell started does not.
            if mine && i.pbi_pgid == UInt32(p) && NSRunningApplication(processIdentifier: p) != nil { continue }
            if mine { found[p] = i.pbi_start_tvsec * 1_000_000 + i.pbi_start_tvusec }
        }
        return found
    }

    /// Ends these processes and what they started since, up to their very last moment. Returns once they are gone, or after
    /// about a second and a half.
    static func end(_ list: [pid_t: UInt64]) {
        var left = list
        func alive() -> [pid_t] { left.filter { started($0.key) == $0.value }.map { $0.key } }
        /// What has come to it. A shell that is told to leave may just be starting its next program.
        func more() -> [pid_t] {
            var new: [pid_t] = []
            for p in alive() { for (k, s) in below(p) where left[k] != s { left[k] = s; new.append(k) } }
            return new
        }
        _ = more()
        for p in alive() { kill(p, SIGTERM) }
        let t0 = nowNs()
        while !alive().isEmpty, msSince(t0) < 400 { usleep(10_000); for p in more() { kill(p, SIGTERM) } }
        // Until they are really gone: only then do the programs that they leave behind show up as nobody's.
        while !alive().isEmpty, msSince(t0) < 1500 { _ = more(); for p in alive() { kill(p, SIGKILL) }; usleep(10_000) }
    }
}

// MARK: - reading lines

/// Cuts a stream into lines without ever holding more than it has to. A tool result (a line of type "user") can be
/// megabytes long and nothing in it is needed, so past a small size the rest of such a line is not even kept.
private struct LineCutter {
    private var line = Data()
    private var skipping = false
    static let toolResultMax = 64 << 10, lineMax = 32 << 20

    /// `emit(nil)`: a line that was too long to keep went by.
    mutating func feed(_ bytes: UnsafeRawBufferPointer, _ emit: (Data?) -> Void) {
        var rest = bytes[...]
        while !rest.isEmpty {
            let nl = rest.firstIndexOfNewline
            let piece = rest[rest.startIndex..<(nl ?? rest.endIndex)]
            if !skipping {
                line.append(contentsOf: UnsafeRawBufferPointer(rebasing: piece))
                if line.count > LineCutter.lineMax || (line.count > LineCutter.toolResultMax && LineCutter.isToolResult(line)) { skipping = true; line = Data() }
            }
            guard let nl else { return }
            if skipping { emit(nil) } else if !line.isEmpty { emit(line) }
            skipping = false; line = Data()
            rest = rest[(nl + 1)...]
        }
    }

    static func isToolResult(_ d: Data) -> Bool { d.prefix(64).range(of: Data(#""type":"user""#.utf8)) != nil }
}

private extension Slice where Base == UnsafeRawBufferPointer {
    /// memchr: a 5 MB line is looked through in about a millisecond.
    var firstIndexOfNewline: Int? {
        let b = UnsafeRawBufferPointer(rebasing: self)
        guard let p = b.baseAddress, let hit = memchr(p, 0x0A, b.count) else { return nil }
        return startIndex + (UnsafeRawPointer(hit) - p)
    }
}

// MARK: - jobs

/// Heavy work in the background: coding, research, long documents. One Claude Code process per job, in a folder of
/// its own. Claude9's light Claude starts a job, goes on talking with the person and reads the result later.
/// Everything here may be called from any thread. State lives on the queue `q`; nothing slow is done there.
final class Jobs {
    /// Only for the menu bar app, never in its --mcp and --ask processes: the first use reads the list and ends what a crash left running.
    static let shared = Jobs()

    enum State: Equatable { case starting, working, done, failed(String), stopped }
    struct Step { var text: String; var state: Int }        // 0 waiting, 1 running, 2 done
    struct Job {
        let id: Int
        var title: String
        var brief: String
        var folder: URL
        var model: String
        var state: State
        var startedAt: Date
        var endedAt: Date?
        var doing: String           // one plain line about the present step
        var command = ""            // the shell command it is running, when it is one
        var steps: [Step]
        var said: String            // the last thing it wrote
        var result: String?         // its final report
        var files: [String]         // made or changed, relative to the folder, newest first, at most 200
        var session: String
        var cut: Cut?               // it was not meant itself when it was stopped
    }
    /// The emergency stop; or Claude9 was closed, or broke down.
    enum Cut: String, Codable { case stop, quit }

    /// Called on the main thread, at most about 5 times a second per job, and always once more when a job ends.
    /// Set it on the main thread.
    var onChange: ((Job) -> Void)?

    /// Seconds, and how many. Changed only by tests, before the first job.
    struct Limits {
        var atOnce = 3, waiting = 12, remembered = 50
        var idleClose = 600.0       // a process that nobody told anything for this long is closed
        var firstLine = 120.0       // Claude Code has to say something by then
        var silence = 2400.0        // and while it works never be silent longer than this (one command may take 10 minutes)
        var held = 30.0             // a message that is not picked up after the turn ended
        var alone = 60.0, asking = 600.0    // macOS asks for a password: this long with nobody there, or at most
        var tick = 2.0
    }
    static var limits = Limits()

    private let q = DispatchQueue(label: "claude9.jobs", qos: .userInitiated)
    private var recs: [Rec] = []                // oldest first
    private var nextId = 1
    private var timer: DispatchSourceTimer?

    /// One entry of the job's own to-do list.
    private struct Task: Codable { var id: String?; var text: String; var state: Int; var use: String? }

    private final class Rec {
        var job: Job
        let effort: String
        var tools: [String]?                    // nil: everything a job may use
        var unattended = false                  // planned for this hour: it begins although the screen is locked
        var began = false                       // there is a conversation that can be gone on with
        var numberUsed = false                  // its session number was given to a process; Claude Code begins only one conversation with it
        var since: Date                         // when the present order was given: what is newer in the folder counts as the job's
        var pending: [String] = []              // told, not yet handed to a process
        var tasks: [Task] = []
        var run: Run?
        var launching = false
        var waitingSince = nowNs()
        var toldAt: UInt64 = 0, dirty = false, planned = false          // onChange: when last, and whether one is due
        var erased = false                      // to be forgotten as soon as its process is gone
        let alone: Bool                         // work that Claude9 began by itself: nothing of it is kept that is not in its folder
        var called: String { alone ? "(its own idea)" : "“\(clean(job.title, 60))”" }        // in the journal, where the names of what they had open do not belong
        var folderKey: String                   // for comparing folders: the Mac's file system ignores case
        init(_ j: Job, effort: String) { job = j; self.effort = effort; since = j.startedAt; folderKey = Jobs.key(j.folder.path); alone = Jobs.isAlone(j.folder) }
        var active: Bool { job.state == .starting || job.state == .working }
        /// Takes one of the places, and its folder.
        var occupied: Bool { launching || run?.busy == true }
    }

    private struct Outcome { var why: String?; var text: String }       // why: nil when it went well

    private final class Run {
        let proc = Process(), input = Pipe(), out = Pipe(), err = Pipe()
        let writer = DispatchQueue(label: "claude9.job.input")          // a full pipe holds up only this queue
        let resumed: Bool
        // On Jobs.q:
        var busy = true                         // a turn is running
        var closing = false                     // on its way out: nothing it still says counts
        var gone = false
        var settling = false
        var outgoing: [(id: String, text: String, started: Bool)] = []
        var lifecycle = false                   // this Claude Code says when it has read a message
        var mark = 0                            // goes up with everything said to it and everything it does
        var held: Outcome?, heldAt: UInt64 = 0  // the turn ended, but a message is still waiting in its queue
        var later: Outcome?                     // another report, while the one before was still being taken in
        var output = false
        var firstLine = false, lastLine = nowNs(), idleSince = nowNs()
        var alike = ("", 0)                     // steps of one kind that run side by side
        // From several threads:
        private let lock = NSLock()
        private var kids: [pid_t: UInt64] = [:]
        private var began: UInt64 = 0
        private var _cleaned = false
        private var _ending = false

        private let sign: String, ownFolder: String?

        init(resumed: Bool, mark: String, ownFolder: String?) { self.resumed = resumed; sign = mark; self.ownFolder = ownFolder }
        var unread: [String] { outgoing.filter { !$0.started && !$0.text.isEmpty }.map { $0.text } }
        var hasUnread: Bool { outgoing.contains { !$0.started } }

        /// Notes what the process has started so far, so that all of it can be ended even if the process itself is gone by then.
        func noteKids() {
            guard proc.isRunning else { return }
            let now = Procs.below(proc.processIdentifier), at = Procs.started(proc.processIdentifier) ?? 0
            lock.lock(); if began == 0 { began = at }
            kids = kids.filter { Procs.started($0.key) == $0.value }.merging(now) { _, b in b }; lock.unlock()
        }
        /// Once the process itself is gone.
        func endKids() {
            lock.lock(); var k = kids; kids = [:]; let since = began; lock.unlock()
            // A program that was just being started belongs for a moment to a shell that is going away, and is found only
            // after that. So it looks until there was nothing two times in a row.
            let t0 = nowNs()
            var none = 0
            while none < 2 && msSince(t0) < 3000 {
                if since != 0 { k.merge(Procs.orphans(mark: sign, folder: ownFolder, since: since)) { a, _ in a } }
                if k.isEmpty { none += 1; usleep(25_000) } else { none = 0; Procs.end(k); k = [:] }
            }
        }
        var cleaned: Bool {
            get { lock.lock(); defer { lock.unlock() }; return _cleaned }
            set { lock.lock(); _cleaned = newValue; lock.unlock() }
        }
        /// The command that has started a program within the last seconds: its topmost process, and when that began.
        func newest(within seconds: Double) -> (pid_t, UInt64)? {
            guard proc.isRunning else { return nil }
            let own = proc.processIdentifier, all = Procs.below(own), after = UInt64((Date().timeIntervalSince1970 - seconds) * 1e6)
            guard var p = all.filter({ $0.value > after }).max(by: { $0.value < $1.value })?.key else { return nil }
            while let up = Procs.parent(p), up != own, all[up] != nil { p = up }
            return all[p].map { (p, $0) }
        }
        func claimEnding() -> Bool { lock.lock(); defer { lock.unlock() }; if _ending { return false }; _ending = true; return true }

        func write(_ o: [String: Any]) {
            guard var d = try? JSONSerialization.data(withJSONObject: o, options: [.withoutEscapingSlashes]) else { return }
            d.append(0x0A)
            writer.async { try? self.input.fileHandleForWriting.write(contentsOf: d) }      // a process that is gone is noticed elsewhere
        }

        /// Ends the process and everything it started. Returns at once. Closing its input is how it is asked to
        /// leave by itself; `interrupt` first ends the turn, which also ends the command it is running.
        func end(interrupt: Bool, patience: Double) {
            guard claimEnding() else { return }
            if interrupt { write(["type": "control_request", "request_id": "stop", "request": ["subtype": "interrupt"]]) }
            writer.async { try? self.input.fileHandleForWriting.close() }
            Thread.detachNewThread {
                let p = self.proc
                func wait(_ ms: Double) {
                    let t0 = nowNs()
                    var n = 0
                    while p.isRunning && msSince(t0) < ms { if n % 5 == 0 { self.noteKids() }; n += 1; usleep(20_000) }
                }
                wait(patience * 1000)
                if p.isRunning { self.noteKids(); p.terminate(); wait(1200) }
                if p.isRunning { self.noteKids(); kill(p.processIdentifier, SIGKILL) }
            }
        }
    }

    // MARK: what the app calls

    /// Any thread; returns at once. The job begins as soon as there is a place for it.
    /// `tools`: the only ones it gets. `unattended`: it begins while the screen is locked, too (a job sees and touches nothing on it). `known`: is told its number before anybody else hears of it.
    @discardableResult
    func start(title: String, brief: String, folder: String?, model: String, effort: String, tools: [String]? = nil, unattended: Bool = false, known: ((Int) -> Void)? = nil) throws -> Job {
        if Safety.shared.stopped { throw C9Error(stopText) }
        let brief = brief.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !brief.isEmpty else { throw C9Error("Not started: the brief is empty. Say what the job has to make, and everything it needs to know; it cannot see this conversation.") }
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines), effort = effort.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // Both become arguments of a command line: nothing that could be read as another option.
        guard model.range(of: #"^([A-Za-z0-9][A-Za-z0-9._:/@\[\]-]*)?$"#, options: .regularExpression) != nil else {
            throw C9Error("Not started: “\(clean(model, 40))” is not the name of a model. Use for example opus or sonnet.")
        }
        guard ["", "low", "medium", "high", "xhigh", "max"].contains(effort) else {
            throw C9Error("Not started: the effort “\(clean(effort, 20))” does not exist. Use low, medium, high, xhigh or max.")
        }
        var name = Jobs.oneLine(title, 80)
        if name.isEmpty { name = Jobs.oneLine(brief, 50) }
        try q.sync {
            if recs.filter({ $0.job.state == .starting && $0.run == nil }).count >= Jobs.limits.waiting {
                throw C9Error("Not started: \(Jobs.limits.waiting) jobs are already waiting for their turn. Wait until some have ended, or stop those that are not needed.")
            }
        }
        let dir: URL
        if let f = folder?.trimmingCharacters(in: .whitespacesAndNewlines), !f.isEmpty { dir = try Jobs.checkFolder(f) } else { dir = try Jobs.newFolder(name) }
        return q.sync {
            let r = Rec(Job(id: nextId, title: name, brief: brief, folder: dir, model: model, state: .starting, startedAt: Date(), endedAt: nil,
                            doing: "Getting started", steps: [], said: "", result: nil, files: [], session: UUID().uuidString.lowercased()), effort: effort)
            r.tools = tools; r.unattended = unattended
            known?(r.job.id)
            nextId += 1
            recs.append(r)
            forgetOld()
            Journal.shared.add("agent", "job \(r.job.id) was started", detail: r.called)
            audit("job \(r.job.id) started\((folder ?? "").isEmpty ? "" : " in a folder of theirs") (model \(model.isEmpty ? "default" : model))")
            schedule()
            changed(r); save()
            return r.job
        }
    }

    /// More instructions. A working job reads them right after its present step; one that has ended goes on from where it was.
    func tell(_ id: Int, _ text: String) throws {
        if Safety.shared.stopped { throw C9Error(stopText) }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw C9Error("Nothing was said to the job: the text is empty.") }
        try q.sync {
            guard let r = recs.first(where: { $0.job.id == id && !$0.erased }) else { throw C9Error("There is no job \(id).") }
            if let run = r.run, run.busy, !run.closing, !run.gone, r.active {
                send(text, says: text, to: run)
                Journal.shared.add("agent", "job \(id) was told more while it works")
                return
            }
            r.pending.append(text)
            if r.job.state != .starting {
                r.job.state = .starting; r.job.endedAt = nil; r.job.doing = "Getting started"; r.job.cut = nil; r.waitingSince = nowNs(); r.since = Date()
                Journal.shared.add("agent", "job \(id) goes on with new instructions", detail: r.called)
                audit("job \(id) goes on")
            }
            schedule()
            changed(r); save()
        }
    }

    /// Ends the job's work and everything it started. What it made so far stays, and `tell` can take it up again.
    func stop(_ id: Int) { q.sync { if let r = recs.first(where: { $0.job.id == id }) { halt(r); r.job.cut = nil }; schedule(); save() } }

    /// Ends all jobs, the waiting ones too. `wait`: do not return until every process is gone (used when Claude9 quits).
    func stopAll(wait: Bool) {
        let runs: [Run] = q.sync {
            for r in recs { halt(r, wait ? .quit : .stop) }
            save()
            return recs.compactMap { $0.run }
        }
        guard wait, !runs.isEmpty else { return }
        let t0 = nowNs()
        while runs.contains(where: { !$0.cleaned }) && msSince(t0) < 4000 { usleep(20_000) }
        for r in runs where r.proc.isRunning { kill(r.proc.processIdentifier, SIGKILL) }
        for r in runs where !r.cleaned { r.endKids() }
    }

    func job(_ id: Int) -> Job? { q.sync { recs.first { $0.job.id == id && !$0.erased }?.job } }
    var all: [Job] { q.sync { recs.reversed().filter { !$0.erased }.map { $0.job } } }

    /// The person has said that it is to be forgotten: it is ended, and nothing of it stays, neither its words here nor its
    /// folder, if Claude9 made that. Not on the main thread.
    func erase(_ ids: Set<Int>) {
        q.sync {
            for r in recs where ids.contains(r.job.id) && !r.erased {
                r.erased = true
                r.pending.removeAll(); r.tasks = []
                if let run = r.run, !run.closing { run.closing = true; run.end(interrupt: run.busy, patience: 0.4) }
                r.job.state = .stopped; r.job.endedAt = Date()
                r.job.title = "Forgotten"; r.job.brief = ""; r.job.doing = ""; r.job.command = ""; r.job.said = ""; r.job.result = nil; r.job.files = []; r.job.steps = []
                audit("job \(r.job.id) forgotten")
                report(r)           // whoever still shows it has nothing left to show
            }
            schedule(); save()
        }
    }
    /// Its process may still write into the folder: that goes when the process has gone.
    private func clearErased() {
        for r in recs where r.erased && r.run == nil && !r.launching { if Jobs.ifOwn(r.job.folder) != nil { try? FileManager.default.removeItem(at: r.job.folder) } }
        recs.removeAll { $0.erased && $0.run == nil && !$0.launching }
    }

    /// A folder for work that Claude9 begins by itself. Such a job is not written down by Claude Code: its conversation would hold
    /// the names and the text of the person's documents, where nobody finds it to delete it.
    static func isAlone(_ f: URL) -> Bool { isAlone(name: f.lastPathComponent) && ifOwn(f) != nil }
    /// "auto-" and the time. A job of the person's can be called “auto-renewal letters”, and its folder then as well: that one is theirs.
    static func isAlone(name: String) -> Bool { name.range(of: #"^auto-\d{9,12}$"#, options: .regularExpression) != nil }
    /// Called before such a job begins or goes on, not on the queue: puts back what it reads. Returns why it cannot begin.
    static var prepare: ((Job) -> String?)?

    /// Where jobs without a folder of the person's own work, and where the list of jobs is kept.
    static var workspace: URL {
        let dir = supportDir().appendingPathComponent("Workspace", isDirectory: true)
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var st = stat()
        if lstat(dir.path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR, st.st_mode & 0o077 != 0 { chmod(dir.path, 0o700) }
        return dir
    }

    // MARK: whose turn it is (on q)

    /// Lets waiting jobs begin, the longest waiting first, as far as there are places and their folders are free.
    private func schedule() {
        defer { keepTime() }
        clearErased()
        let waiting = recs.filter { $0.job.state == .starting && !$0.occupied }.sorted { $0.waitingSince < $1.waitingSince }
        guard !waiting.isEmpty else { return }
        // Nothing begins while the person has stopped everything or is away, except for what they have planned for this hour;
        // what is running already goes on when they lock the screen.
        let away = ScreenLock.blocked
        for r in waiting {
            var why: String?
            if Safety.shared.stopped { why = "Waiting: the emergency stop is on" }
            else if away, !r.unattended { why = "Waiting until the screen is unlocked" }
            else if let other = recs.first(where: { $0 !== r && $0.occupied && Jobs.overlap($0.folderKey, r.folderKey) }) {
                why = "Waiting: “\(clean(other.job.title, 40))” is still working in this folder"
            } else if recs.filter({ $0.occupied }).count >= Jobs.limits.atOnce { why = "Waiting for another job to end" }
            else if r.run?.closing == true || r.run?.gone == true { continue }         // its last process is still leaving; asked again when it has
            if let why {
                if r.job.doing != why { r.job.doing = why; changed(r) }
                continue
            }
            r.job.doing = "Getting started"
            changed(r)
            // A process that has reported stays for a while and may go on by itself: not beside another job in the same folder.
            let idle = recs.filter { $0 !== r && $0.run != nil && Jobs.overlap($0.folderKey, r.folderKey) }.compactMap { $0.run }
            if !idle.isEmpty { for run in idle where !run.closing { close(run) }; continue }        // asked again when they are gone
            if let run = r.run { run.busy = true; handOver(r, run) } else { launch(r) }
        }
    }

    /// One timer for everything that is a matter of time. It runs only while there is something to look after.
    private func keepTime() {
        let needed = recs.contains { $0.run != nil || $0.job.state == .starting }
        if !needed { timer?.cancel(); timer = nil; return }
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + Jobs.limits.tick, repeating: Jobs.limits.tick, leeway: .milliseconds(200))
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t
        t.resume()
    }

    private func tick() {
        if Safety.shared.stopped { for r in recs { halt(r, .stop) }; save() }          // the app calls stopAll too; this is the second lock on the door
        lookForPrompt()
        for r in recs {
            guard let run = r.run, !run.closing, !run.gone else { continue }
            run.noteKids()
            func age(_ t: UInt64) -> Double { msSince(t) / 1000 }
            if !run.busy {
                if age(run.idleSince) > Jobs.limits.idleClose { close(run) }
            } else if run.settling { continue }
            else if let held = run.held {
                if age(max(run.heldAt, run.lastLine)) > Jobs.limits.held { run.held = nil; settle(r, run, held) }
            } else if age(run.lastLine) > (run.firstLine ? Jobs.limits.silence : Jobs.limits.firstLine) {
                settle(r, run, Outcome(why: run.firstLine
                    ? "Claude Code said nothing for \(Int(Jobs.limits.silence / 60)) minutes, so the job was ended. What it made so far is in its folder; tell it to go on to try again."
                    : "Claude Code started but did not answer. Tell the job to go on to try again.", text: ""))
            }
        }
        schedule()
    }

    // MARK: macOS asks for a password (on q)

    /// A command of a job has made macOS itself ask for a password, in a window that does not say what it is for. The command waits for the
    /// answer, and nobody may be there. So the person is told whose it is, and the job can do without.
    struct Asking: Equatable { var job: Int; var title: String; var command: String }
    /// Called on the main thread when that happens, and with nil when the question is gone.
    var onAsking: ((Asking?) -> Void)?
    /// Whether macOS shows such a window, and for how long nobody has touched the Mac. Changed only by tests.
    static var prompt: () -> Bool = {
        let p = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.SecurityAgent").map(\.processIdentifier))
        return !p.isEmpty && Screen.windows().contains { p.contains($0.pid) }
    }
    static var untouched: () -> Double = { Activity.anyAge }
    private var prompted = false, asking: (what: Asking, top: pid_t, begun: UInt64, at: UInt64)?

    private func lookForPrompt() {
        let there = recs.contains { $0.run?.busy == true } && Jobs.prompt()
        defer { prompted = there }
        guard there else { if asking != nil { asking = nil; tellAsking() }; return }
        if let a = asking {
            // Nobody there: it does not hold up the job, and does not stand on the screen all night.
            let s = msSince(a.at) / 1000
            if (s > Jobs.limits.alone && Jobs.untouched() > s) || s > Jobs.limits.asking { without(a) }
        } else if !prompted {
            // It may be about something that the person is doing themself. A job's command has begun just before, or it is none of its business.
            for r in recs {
                guard let run = r.run, run.busy, !run.closing, let (top, begun) = run.newest(within: 15) else { continue }
                asking = (Asking(job: r.job.id, title: r.job.title, command: r.job.command.isEmpty ? r.job.doing : r.job.command), top, begun, nowNs())
                Journal.shared.add("agent", "macOS asks for a password because of job \(r.job.id)")
                tellAsking()
                return
            }
        }
    }
    private func tellAsking() { let a = asking?.what; DispatchQueue.main.async { self.onAsking?(a) } }

    /// The person does not want to give it. Any thread.
    func doWithout() { q.async { if let a = self.asking { self.without(a) } } }

    /// Ends the whole command line, not only the program that asks: its next line might ask again.
    private func without(_ a: (what: Asking, top: pid_t, begun: UInt64, at: UInt64)) {
        asking = nil
        tellAsking()
        guard Procs.started(a.top) == a.begun else { return }
        DispatchQueue.global(qos: .userInitiated).async { Procs.end(Procs.below(a.top).merging([a.top: a.begun]) { x, _ in x }) }
        guard let r = recs.first(where: { $0.job.id == a.what.job }), let run = r.run, run.busy, !run.closing, !run.gone, r.active else { return }
        audit("job \(r.job.id): a command that needed an administrator's password was ended")
        send("Your last command made macOS ask for an administrator's password. Nobody gives it, so Claude9 has ended that command. Do without it: do not run it or anything else that needs an administrator again, and say in one sentence of your report what is missing because of that.", says: "", to: run)
    }

    private func close(_ run: Run) { run.closing = true; run.end(interrupt: false, patience: 5) }

    /// The person keeps Claude9 out of an app, or not any more. Jobs at work are told; the others hear it when they go on, for
    /// that takes a new process then. Any thread.
    func keptOut(_ id: String, _ name: String, out: Bool) {
        q.async {
            for r in self.recs where !r.alone {
                guard let run = r.run, !run.closing, !run.gone else { continue }
                if !run.busy { self.close(run) } else if r.active { self.send(KeptOut.news(id, name, out: out), says: "", to: run) }
            }
        }
    }

    private func halt(_ r: Rec, _ cut: Cut? = nil) {
        r.pending.removeAll()
        if r.active {
            r.job.state = .stopped; r.job.endedAt = Date(); r.job.doing = ""; r.job.cut = cut
            Journal.shared.add("agent", "job \(r.job.id) was stopped", detail: r.called)
            audit("job \(r.job.id) stopped")
            changed(r, now: true)
            if r.run != nil { listFiles(r) { r, files in if r.job.state == .stopped, !r.erased { r.job.files = files; self.changed(r, now: true); self.save() } } }
        }
        guard let run = r.run, !run.closing else { return }
        run.closing = true
        run.end(interrupt: run.busy, patience: 0.4)
    }

    // MARK: a process

    private func launch(_ r: Rec) {
        r.launching = true
        let folder = r.job.folder.path, job = r.alone ? r.job : nil
        // Looking for Claude Code can take seconds the first time, so not on the queue.
        DispatchQueue.global(qos: .userInitiated).async {
            var why: String?
            let claude = ClaudeCode.path()
            if claude == nil { why = "Claude Code was not found on this Mac. Install it and sign in by running “claude” in Terminal once; then tell this job to go on." }
            else if ClaudeSignIn.known == false, ClaudeSignIn.check() == false { why = Jobs.signedOut }
            else { do { _ = try Jobs.checkFolder(folder) } catch { why = (error as? C9Error)?.msg ?? "The job's folder cannot be used: \(folder)" } }
            if why == nil, let job { why = Jobs.prepare?(job) }
            self.q.async {
                r.launching = false
                // Stopped while this was looked up; or stopped and told again, which is the same as going on.
                if r.job.state == .starting && !Safety.shared.stopped {
                    if let why { self.fail(r, why) } else if let claude { self.spawn(r, claude) }
                }
                self.schedule()
            }
        }
    }

    private func spawn(_ r: Rec, _ claude: String) {
        if r.alone { r.began = false }          // there is no conversation to go on with: it gets its brief and its last report again
        if !r.began { if r.numberUsed { r.job.session = UUID().uuidString.lowercased() }; r.numberUsed = true }
        let run = Run(resumed: r.began, mark: r.job.session, ownFolder: Jobs.ifOwn(r.job.folder))
        // "auto": Claude Code itself decides what is safe and refuses the rest. Nobody is there to be asked, and it is never told to skip that.
        var args = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--permission-mode", "auto"]
        if !r.job.model.isEmpty { args += ["--model", r.job.model] }
        if !r.effort.isEmpty { args += ["--effort", r.effort] }
        args += r.began ? ["--resume", r.job.session] : ["--session-id", r.job.session]
        // Files, a shell and the web, nothing else: not the person's connected accounts (nobody would see what it sends),
        // not their screen, and no jobs of its own. It also starts within a second that way. A project's own settings do
        // not count: with nobody to ask whether the folder can be trusted, its hooks would simply run.
        let kept = r.alone ? [] : KeptOut.list         // (one that Claude9 has begun by itself has no shell, and reads only its copies)
        args += ["--strict-mcp-config", "--disallowedTools", "mcp__claude9__*"] + KeptOut.denied(kept) + ["--setting-sources", "user"]
        if r.alone { args.append("--no-session-persistence") }
        if let t = r.tools { args += ["--tools", t.joined(separator: ",")] }
        args += ["--name", r.job.title, "--append-system-prompt", jobBrief + KeptOut.brief(kept)]
        let p = run.proc
        p.executableURL = URL(fileURLWithPath: claude)
        p.arguments = args
        p.currentDirectoryURL = r.job.folder
        var env = ClaudeCode.environment(claude)
        env["ENABLE_TOOL_SEARCH"] = ProcessInfo.processInfo.environment["ENABLE_TOOL_SEARCH"]       // a job has the person's own tools, which can be many
        env["PWD"] = r.job.folder.path
        env["CLAUDE9_JOB"] = r.job.session          // how programs it leaves behind are recognised
        p.environment = env
        p.standardInput = run.input; p.standardOutput = run.out; p.standardError = run.err
        _ = fcntl(run.input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        final class Tail { var data = Data(); let lock = NSLock() }
        let tail = Tail(), outDone = DispatchSemaphore(value: 0), errDone = DispatchSemaphore(value: 0)
        p.terminationHandler = { [weak self] p in
            run.endKids()                           // first: a program it left behind would hold the pipes open
            // What it said last is still in them.
            _ = outDone.wait(timeout: .now() + 1); _ = errDone.wait(timeout: .now() + 0.3)
            run.cleaned = true
            tail.lock.lock(); let text = String(decoding: tail.data, as: UTF8.self); tail.lock.unlock()
            let killed = p.terminationReason == .uncaughtSignal, status = p.terminationStatus
            self?.q.async { self?.exited(r, run, status: status, killed: killed, said: text) }
        }
        do { try p.run() } catch {
            fail(r, "Claude Code could not be started: \(error.localizedDescription)")
            return
        }
        r.run = run
        run.noteKids()
        Thread.detachNewThread {
            let fd = run.err.fileHandleForReading.fileDescriptor
            var buf = [UInt8](repeating: 0, count: 4096)
            while true {
                let n = read(fd, &buf, buf.count)
                if n <= 0 { if n < 0 && errno == EINTR { continue }; break }
                tail.lock.lock()
                tail.data.append(contentsOf: buf[0..<n])
                if tail.data.count > 6000 { tail.data = Data(tail.data.suffix(3000)) }
                tail.lock.unlock()
            }
            errDone.signal()
        }
        Thread.detachNewThread { [weak self] in
            let fd = run.out.fileHandleForReading.fileDescriptor
            var buf = [UInt8](repeating: 0, count: 256 << 10), cutter = LineCutter()
            while true {
                let n = read(fd, &buf, buf.count)
                if n <= 0 { if n < 0 && errno == EINTR { continue }; break }
                autoreleasepool {
                    buf.withUnsafeBytes { all in
                        cutter.feed(UnsafeRawBufferPointer(rebasing: all[0..<n])) { line in
                            // Read here, away from the queue; then handed over one at a time, so a flood of output waits in the pipe.
                            let o = line.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
                            self?.q.sync { self?.heard(r, run, o) }
                        }
                    }
                }
            }
            outDone.signal()
        }
        handOver(r, run)
        save()
    }

    /// Gives the process what it has not been told yet: the brief if the conversation is new, and what was said since.
    private func handOver(_ r: Rec, _ run: Run) {
        let said = r.pending.joined(separator: "\n\n")
        r.pending.removeAll()
        var text = said
        if !r.began {
            text = r.job.brief
            if let old = r.job.result, !old.isEmpty { text += "\n\nYou worked on this before, in this folder, and reported:\n\(old)" }
            if !said.isEmpty { text += "\n\nAdded since:\n\(said)" }
        }
        run.held = nil
        send(text, says: said, to: run)
    }

    private func send(_ text: String, says: String, to run: Run) {
        let id = UUID().uuidString.lowercased()
        run.outgoing.removeAll { $0.started }
        run.outgoing.append((id, says, false))
        run.mark += 1
        run.lastLine = nowNs()
        run.write(["type": "user", "uuid": id, "message": ["role": "user", "content": [["type": "text", "text": text]]] as [String: Any]])
    }

    private func exited(_ r: Rec, _ run: Run, status: Int32, killed: Bool, said: String) {
        guard r.run === run, !run.gone else { return }
        run.gone = true
        if run.closing || !run.busy {               // ended by Claude9, or while it had nothing to do
            r.run = nil
            schedule(); save()
            return
        }
        if run.settling { return }                  // its report is being taken in: that ends the job
        if let held = run.held { run.held = nil; settle(r, run, held); return }
        if isLost(run, said) { startOver(r, run); return }
        var why = "Claude Code was ended before the job was finished. What it made so far is in its folder; tell it to go on to continue."
        let tail = said.trimmingCharacters(in: .whitespacesAndNewlines)
        if !killed {
            why = tail.isEmpty ? "Claude Code ended before the job was finished (exit \(status)). Tell it to go on to continue." : Jobs.plain(tail)
        }
        settle(r, run, Outcome(why: why, text: ""))
    }

    /// The conversation this process was to go on with is not there any more (Claude Code clears out old ones).
    private func isLost(_ run: Run, _ text: String) -> Bool { run.resumed && !run.output && text.lowercased().contains("no conversation found") }

    /// Then the job begins a new one, with its brief, its last report and what it was told now.
    private func startOver(_ r: Rec, _ run: Run) {
        r.pending = run.outgoing.map { $0.text }.filter { !$0.isEmpty } + r.pending
        r.began = false
        r.job.state = .starting
        run.busy = false
        if run.gone { r.run = nil } else { close(run) }
        schedule(); save()
    }

    // MARK: how a turn ends (on q)

    /// Looks through the folder, which can take a moment, and then ends the turn, unless something new was said or done meanwhile.
    private func settle(_ r: Rec, _ run: Run, _ how: Outcome) {
        run.settling = true
        let mark = run.mark
        listFiles(r) { r, files in
            run.settling = false
            guard r.run === run, !run.closing else {
                if run.gone, r.run === run { r.run = nil; self.schedule() }
                return
            }
            if let next = run.later { run.later = nil; self.settle(r, run, next); return }
            if run.mark != mark && !run.gone {
                if run.hasUnread { run.held = how; run.heldAt = nowNs() }     // else it is at work again and reports again
                return
            }
            r.job.files = files
            run.busy = false
            run.idleSince = nowNs()
            // Only what is known to be unread is given again: else it would be done over and over by a Claude Code that does not say what it has read.
            if run.lifecycle || !run.output { r.pending = run.unread + r.pending }
            run.outgoing.removeAll()
            if run.gone { r.run = nil } else if how.why != nil { run.closing = true; run.end(interrupt: true, patience: 1) }     // a new process when told to go on
            if let why = how.why { self.fail(r, why); self.schedule(); return }
            r.job.result = how.text.isEmpty ? r.job.said : how.text
            if !r.pending.isEmpty {
                // It was told more and left without reading it: that is still to be done.
                r.job.state = .starting; r.job.doing = "Getting started"; r.waitingSince = nowNs()
                self.changed(r)
            } else {
                r.job.state = .done; r.job.endedAt = Date(); r.job.doing = ""
                Journal.shared.add("agent", "job \(r.job.id) is done", detail: r.called)
                audit("job \(r.job.id) done")
                self.changed(r, now: true)
                // Its copies are deleted now, so what it still remembers of them goes as well.
                if r.alone, let run = r.run, !run.closing { self.close(run) }
            }
            self.schedule(); self.save()
        }
    }

    private func fail(_ r: Rec, _ why: String) {
        r.job.state = .failed(why); r.job.endedAt = Date(); r.job.doing = ""
        Journal.shared.add("agent", "job \(r.job.id) failed", detail: "\(r.called): \(clean(why, 200))")
        audit("job \(r.job.id) failed: \(clean(why, 60))")
        changed(r, now: true); save()
    }

    /// `use` is called on the queue.
    private func listFiles(_ r: Rec, _ use: @escaping (Rec, [String]) -> Void) {
        let folder = r.job.folder, since = r.since, known = r.job.files
        DispatchQueue.global(qos: .utility).async {
            let files = Jobs.madeFiles(folder, since: since, known: known)
            self.q.async { use(r, files) }
        }
    }

    // MARK: what a job says (on q)

    private func heard(_ r: Rec, _ run: Run, _ o: [String: Any]?) {
        guard r.run === run, !run.closing, !run.gone else { return }
        run.lastLine = nowNs()
        guard let o, var type = o["type"] as? String else { run.alike = ("", 0); return }
        if o["state"] as? String != "queued" { run.firstLine = true }           // having received a message is not an answer yet
        let own = !(o["parent_tool_use_id"] is String)              // not from a helper that the job started
        if o["subtype"] as? String == "command_lifecycle" { type = "command_lifecycle" }        // it has come in both shapes
        switch type {
        case "system":
            switch o["subtype"] as? String {
            case "init":
                // A continued conversation may get another number: the next one has to go on from that.
                if let s = o["session_id"] as? String, UUID(uuidString: s) != nil, s.lowercased() != r.job.session.lowercased() { r.job.session = s; save() }
                working(r, run)
            case "api_retry": r.job.doing = "Waiting for an answer from Claude"; changed(r)
            default: break
            }
        case "command_lifecycle":
            guard let id = o["command_uuid"] as? String, let s = o["state"] as? String, s != "queued" else { return }
            run.lifecycle = true
            guard let i = run.outgoing.firstIndex(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame }) else { return }
            let news = !run.outgoing[i].started
            run.outgoing[i].started = true
            if s == "started" { run.held = nil; working(r, run) }
            else if news, !run.hasUnread, let held = run.held { run.held = nil; settle(r, run, held) }      // dropped unread: nothing more will come
        case "assistant":
            guard let m = o["message"] as? [String: Any], let content = m["content"] as? [[String: Any]] else { return }
            run.output = true
            run.mark += 1
            run.held = nil; run.later = nil
            if !r.began { r.began = true; save() }
            working(r, run, byItself: true)
            for c in content {
                switch c["type"] as? String {
                case "text":
                    let t = (c["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if own && !t.isEmpty { r.job.said = String(t.prefix(20_000)) }
                case "tool_use": step(r, run, c["name"] as? String ?? "", c["input"] as? [String: Any] ?? [:], use: c["id"] as? String, own: own)
                default: break
                }
            }
            changed(r)
        case "user":
            run.alike = ("", 0)
            if own { numberTasks(r, o) }
        case "result":
            let text = String((o["result"] as? String ?? "").prefix(20_000))
            let bad = (o["is_error"] as? NSNumber)?.boolValue == true || (o["subtype"] as? String ?? "success") != "success"
            var how = Outcome(why: nil, text: text)
            if bad {
                let errors = (o["errors"] as? [Any])?.compactMap { $0 as? String } ?? []
                let why = text.isEmpty ? errors.joined(separator: " ") : text
                if isLost(run, why) { startOver(r, run); return }
                how.why = Jobs.plain(why.isEmpty ? o["subtype"] as? String ?? "" : why)
            }
            if !run.busy { return }
            // Something said in the meantime is still in its queue: it goes on with that by itself, and reports again.
            if run.lifecycle && run.hasUnread { run.held = how; run.heldAt = nowNs(); return }
            if run.settling { run.later = how } else { settle(r, run, how) }
        default: break
        }
    }

    /// It has begun, or gone on by itself after its report (something it had left running came to an end).
    private func working(_ r: Rec, _ run: Run, byItself: Bool = false) {
        if r.job.state == .working { return }
        if !run.busy {
            guard byItself, r.job.state == .done else { return }
            run.busy = true
        }
        r.job.state = .working; r.job.endedAt = nil
        changed(r); save()
    }

    private func step(_ r: Rec, _ run: Run, _ name: String, _ a: [String: Any], use: String?, own: Bool) {
        switch name {
        case "TodoWrite":
            guard own, let list = a["todos"] as? [[String: Any]] else { return }
            r.tasks = list.prefix(100).map { Task(id: nil, text: Jobs.oneLine($0["content"] as? String ?? "", 120), state: Jobs.taskState($0["status"]), use: nil) }
        case "TaskCreate":
            guard own, r.tasks.count < 100 else { return }
            if !r.tasks.isEmpty && r.tasks.allSatisfy({ $0.state == 2 }) && r.tasks.allSatisfy({ $0.id == nil }) { r.tasks.removeAll() }
            r.tasks.append(Task(id: nil, text: Jobs.oneLine(a["subject"] as? String ?? a["description"] as? String ?? "", 120), state: 0, use: use ?? ""))
        case "TaskUpdate":
            guard own, let id = (a["taskId"] as? String) ?? (a["taskId"] as? NSNumber)?.stringValue else { return }
            // Its number was in the answer to TaskCreate. If that was not seen: they are numbered in the order they were made.
            guard let i = r.tasks.firstIndex(where: { $0.id == id })
                    ?? Int(id).flatMap({ n in n > 0 && r.tasks.indices.contains(n - 1) && r.tasks[n - 1].id == nil ? n - 1 : nil }) else { return }
            r.tasks[i].id = id
            if let s = a["status"] as? String { r.tasks[i].state = s == "deleted" ? -1 : Jobs.taskState(s) }
            if let t = a["subject"] as? String, !t.isEmpty { r.tasks[i].text = Jobs.oneLine(t, 120) }
        default:
            if ["Write", "Edit", "MultiEdit", "NotebookEdit"].contains(name),
               let f = a["file_path"] as? String ?? a["notebook_path"] as? String, let rel = Jobs.relative(f, to: r.job.folder.path) {
                r.job.files.removeAll { $0 == rel }
                r.job.files.insert(rel, at: 0)
                if r.job.files.count > 200 { r.job.files.removeLast() }
            }
            run.alike = run.alike.0 == name ? (name, run.alike.1 + 1) : (name, 1)
            if let t = Jobs.words(name, a, alike: run.alike.1) { r.job.doing = t }
            r.job.command = name == "Bash" ? Jobs.oneLine(a["command"] as? String ?? "", 140) : ""
            return
        }
        r.job.steps = r.tasks.filter { $0.state >= 0 && !$0.text.isEmpty }.map { Step(text: $0.text, state: $0.state) }
        if r.job.doing.isEmpty || r.job.doing == "Getting started" { r.job.doing = "Planning the steps" }
    }

    /// "Task #3 created successfully": the number that later changes to that entry use.
    private func numberTasks(_ r: Rec, _ o: [String: Any]) {
        guard r.tasks.contains(where: { $0.use != nil && $0.id == nil }),
              let content = (o["message"] as? [String: Any])?["content"] as? [[String: Any]] else { return }
        for c in content {
            guard let use = c["tool_use_id"] as? String, let i = r.tasks.firstIndex(where: { $0.use == use && $0.id == nil }) else { continue }
            let text = c["content"] as? String ?? (c["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined() ?? ""
            if let m = text.range(of: #"#\d+"#, options: .regularExpression) { r.tasks[i].id = String(text[m].dropFirst()) }
        }
    }

    private static func taskState(_ v: Any?) -> Int { switch v as? String { case "in_progress": return 1; case "completed": return 2; default: return 0 } }

    // MARK: telling the app

    private func changed(_ r: Rec, now: Bool = false) {
        let gap = 200.0, age = r.toldAt == 0 ? gap : msSince(r.toldAt)
        r.dirty = true
        if now || age >= gap { report(r); return }
        if r.planned { return }
        r.planned = true
        q.asyncAfter(deadline: .now() + .milliseconds(Int(gap - age) + 1)) { r.planned = false; if r.dirty { self.changed(r) } }
    }

    private func report(_ r: Rec) {
        r.dirty = false
        r.toldAt = nowNs()
        let j = r.job
        DispatchQueue.main.async { self.onChange?(j) }
    }

    // MARK: remembering

    private struct Saved: Codable {
        var id: Int, title: String, brief: String, folder: String, model: String, effort: String, state: String, why: String?
        var started: Date, ended: Date?, session: String, began: Bool, said: String, result: String?, files: [String], tasks: [Task]
        var pid: Int32?, pidStarted: UInt64?, tools: [String]?, cut: Cut?
    }
    private struct Book: Codable { var next: Int; var jobs: [Saved] }
    private static var bookFile: URL { workspace.appendingPathComponent("jobs.json") }

    private func forgetOld() {
        while recs.count > Jobs.limits.remembered, let i = recs.firstIndex(where: { !$0.active && $0.run == nil && !$0.launching }) { recs.remove(at: i) }
    }

    private func save() {
        let list = recs.filter { !$0.erased }.map { r -> Saved in
            var state = "", why: String?
            switch r.job.state {
            case .starting: state = "starting"
            case .working: state = "working"
            case .done: state = "done"
            case .stopped: state = "stopped"
            case .failed(let w): state = "failed"; why = w
            }
            let pid = r.run.flatMap { $0.proc.isRunning ? $0.proc.processIdentifier : nil }
            return Saved(id: r.job.id, title: r.job.title, brief: r.job.brief, folder: r.job.folder.path, model: r.job.model, effort: r.effort, state: state, why: why,
                         started: r.job.startedAt, ended: r.job.endedAt, session: r.job.session, began: r.began, said: r.job.said, result: r.job.result,
                         files: r.job.files, tasks: r.tasks, pid: pid, pidStarted: pid.flatMap { Procs.started($0) }, tools: r.tools, cut: r.job.cut)
        }
        guard let d = try? JSONEncoder().encode(Book(next: nextId, jobs: list)) else { return }
        // Written beside it and moved into place: a crash in the middle leaves the old list, never half of one.
        let file = Jobs.bookFile.path, new = file + ".new"
        let fd = open(new, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return }
        let whole = d.withUnsafeBytes { b -> Bool in
            var at = 0
            while at < b.count { let n = Darwin.write(fd, b.baseAddress! + at, b.count - at); if n <= 0 { return false }; at += n }
            return true
        }
        Darwin.close(fd)
        if !whole { unlink(new); return }           // the disk is full: the old list is better than half a new one
        if rename(new, file) != 0 { unlink(new) }
    }

    private init() {
        let file = Jobs.bookFile
        guard let d = try? Data(contentsOf: file) else { return }
        guard let book = try? JSONDecoder().decode(Book.self, from: d) else {
            // Not readable: put aside rather than overwritten.
            rename(file.path, file.path + ".unreadable")
            return
        }
        for s in book.jobs.sorted(by: { $0.id < $1.id }) where UUID(uuidString: s.session) != nil && s.folder.hasPrefix("/") && s.id > 0 {
            var state = State.stopped
            if s.state == "done" { state = .done } else if s.state == "failed" { state = .failed(s.why ?? "The job failed.") }
            let r = Rec(Job(id: s.id, title: s.title, brief: s.brief, folder: URL(fileURLWithPath: s.folder, isDirectory: true), model: s.model, state: state,
                            startedAt: s.started, endedAt: s.ended ?? Date(), doing: "",
                            steps: s.tasks.filter { $0.state >= 0 && !$0.text.isEmpty }.map { Step(text: $0.text, state: $0.state) },
                            said: s.said, result: s.result, files: s.files, session: s.session), effort: s.effort)
            r.began = s.began; r.numberUsed = true; r.tasks = s.tasks; r.tools = s.tools
            r.job.cut = ["starting", "working"].contains(s.state) ? .quit : s.cut
            recs.append(r)
            // Claude9 crashed and this job's process outlived it, with nobody to stop it. It is ended, unless it
            // still has a parent: then another Claude9 is running it.
            if let pid = s.pid, let at = s.pidStarted {
                let own = Jobs.ifOwn(r.job.folder), sign = s.session
                DispatchQueue.global(qos: .userInitiated).async {
                    if Procs.started(pid) == at { if Procs.parent(pid) == 1 { Procs.end([pid: at]) } else { return } }
                    let left = Procs.orphans(mark: sign, folder: own, since: at)
                    if !left.isEmpty { Procs.end(left) }
                }
            }
        }
        nextId = max(book.next, (recs.last?.job.id ?? 0) + 1)
        save()
    }

    // MARK: folders

    private static func key(_ path: String) -> String { path.precomposedStringWithCanonicalMapping.lowercased() }
    private static func overlap(_ a: String, _ b: String) -> Bool { a == b || a.hasPrefix(b + "/") || b.hasPrefix(a + "/") }
    private static func real(_ path: String) -> String? {
        guard let p = realpath(path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }

    /// The path of a folder that Claude9 made for a job; nil for one of the person's own.
    private static func ifOwn(_ folder: URL) -> String? { folder.path.hasPrefix((real(workspace.path) ?? workspace.path) + "/") ? folder.path : nil }

    /// The folder with all links followed, or why a job may not work there.
    private static func checkFolder(_ given: String) throws -> URL {
        let shown = clean(given, 120)
        var path = given
        if path == "~" || path.hasPrefix("~/") { path = FileManager.default.homeDirectoryForCurrentUser.path + path.dropFirst() }
        guard path.hasPrefix("/") else { throw C9Error("The job needs the full path of a folder, not “\(shown)”. Leave the folder out and it gets a new one of its own.") }
        var st = stat()
        guard let real = real(path), stat(real, &st) == 0 else { throw C9Error("There is no folder “\(shown)”. Leave the folder out and the job gets a new one of its own.") }
        guard st.st_mode & S_IFMT == S_IFDIR else { throw C9Error("“\(shown)” is a file, not a folder. Give the folder it is in, or leave the folder out.") }
        let k = key(real), home = key(Jobs.real(FileManager.default.homeDirectoryForCurrentUser.path) ?? NSHomeDirectory())
        let space = key(Jobs.real(workspace.path) ?? workspace.path)
        func inside(_ p: String) -> Bool { k == p || k.hasPrefix(p + "/") }
        if k == "/" || k == home || home.hasPrefix(k + "/") { throw C9Error("A job does not work in “\(shown)” itself: that is everything the user has. Give a folder further in, or leave the folder out.") }
        if inside("/system") || inside("/library") || (inside(home + "/library") && !k.hasPrefix(space + "/")) {
            throw C9Error("A job does not work in “\(shown)”: it belongs to macOS and to apps. Give a folder of the user's own, or leave the folder out.")
        }
        let secret: Set<String> = [".ssh", ".gnupg", ".aws", ".azure", ".kube", ".claude", "gcloud", "keychains"]
        var holds = !secret.isDisjoint(with: k.split(separator: "/").map(String.init))
        for s in [".ssh", ".gnupg", ".aws", "Keychains"] where !holds { var x = stat(); holds = lstat(real + "/" + s, &x) == 0 }
        if holds { throw C9Error("A job does not work in “\(shown)”: keys or sign-ins are kept there. Give another folder, or leave the folder out.") }
        guard st.st_uid == getuid() else { throw C9Error("“\(shown)” does not belong to the user, so a job does not work there. Give a folder of their own, or leave the folder out.") }
        return URL(fileURLWithPath: real, isDirectory: true)
    }

    /// A new folder in the workspace, named after the title.
    private static func newFolder(_ title: String) throws -> URL {
        var name = String(title.map { $0.isLetter || $0.isNumber || $0 == "_" || $0 == " " ? $0 : "-" })
        name = name.replacingOccurrences(of: #"[ -]*-[ -]*"#, with: "-", options: .regularExpression).replacingOccurrences(of: #" +"#, with: " ", options: .regularExpression)
        let edge = CharacterSet(charactersIn: "- ")
        name = String(name.trimmingCharacters(in: edge).prefix(50)).trimmingCharacters(in: edge)
        while name.utf8.count > 200 { name.removeLast() }
        if name.isEmpty { name = "Job" }
        let base = URL(fileURLWithPath: real(workspace.path) ?? workspace.path, isDirectory: true)
        for n in 1...9999 {
            let dir = base.appendingPathComponent(n == 1 ? name : "\(name) \(n)", isDirectory: true)
            if mkdir(dir.path, 0o700) == 0 { return dir }           // fails when there is one already, so two jobs never get the same
            if errno != EEXIST { break }
        }
        throw C9Error("Not started: no folder for the job could be made in \(base.path) (\(String(cString: strerror(errno)))).")
    }

    private static func relative(_ file: String, to folder: String) -> String? {
        let path = (file.hasPrefix("/") ? file : folder + "/" + file) as NSString
        let std = path.standardizingPath
        if std.hasPrefix(folder + "/") { return String(std.dropFirst(folder.count + 1)) }
        // The same place by another name (/tmp is /private/tmp).
        guard let dir = real(path.deletingLastPathComponent) else { return nil }
        let full = dir + "/" + path.lastPathComponent
        return full.hasPrefix(folder + "/") ? String(full.dropFirst(folder.count + 1)) : nil
    }

    /// Files that are new or changed since the job began, newest first. Looked up in the folder itself, because most of what a
    /// job makes comes out of programs it runs. Stops after a second: a big project is then listed in part.
    private static func madeFiles(_ folder: URL, since: Date, known: [String]) -> [String] {
        var found: [String: Date] = [:]
        let base = folder.path, from = since.addingTimeInterval(-1), t0 = nowNs()
        func when(_ rel: String) -> (Date, Bool)? {
            var st = stat()
            guard lstat(base + "/" + rel, &st) == 0 else { return nil }
            func date(_ t: timespec) -> Date { Date(timeIntervalSince1970: Double(t.tv_sec) + Double(t.tv_nsec) / 1e9) }
            let m = date(st.st_mtimespec), c = date(st.st_ctimespec)
            // Unpacked and copied files keep an old date of their own; then it counts when they came into the folder. The change
            // date alone says nothing: it also moves when the person only opens a file.
            let added = m < from && c >= from ? (try? URL(fileURLWithPath: base + "/" + rel).resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate : nil
            return (added ?? m, st.st_mode & S_IFMT == S_IFDIR)
        }
        for f in known { if let (d, dir) = when(f), !dir { found[f] = d } }
        let skip: Set<String> = ["node_modules", "__pycache__", "venv", "DerivedData", "Pods"], whole: Set<String> = ["app", "bundle", "framework", "xcodeproj", "xcassets", "photoslibrary"]
        if let e = FileManager.default.enumerator(atPath: base) {
            var n = 0
            while let rel = e.nextObject() as? String {
                n += 1
                if n > 50_000 || (n % 64 == 0 && msSince(t0) > 1000) { break }
                let name = (rel as NSString).lastPathComponent
                if name.hasPrefix(".") || skip.contains(name) { e.skipDescendants(); continue }
                guard let (d, dir) = when(rel) else { continue }
                if dir { if whole.contains((name as NSString).pathExtension.lowercased()) { e.skipDescendants() } else { continue } }
                if d >= from { found[rel] = d }
            }
        }
        return found.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(200).map { $0.key }
    }

    // MARK: words

    private static func oneLine(_ s: String, _ max: Int) -> String {
        let t = s.prefix(4 * max + 200).unicodeScalars.map { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) ? " " : String($0) }.joined()
            .split(separator: " ").joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: "- "))       // a leading dash would be an option
        return t.count > max ? String(t.prefix(max - 1)).trimmingCharacters(in: .whitespaces) + "…" : t
    }

    private static let verbs: Set<String> = ["add", "analyze", "build", "calculate", "check", "clean", "clone", "collect", "combine", "commit", "compare", "compile",
        "compute", "confirm", "convert", "copy", "count", "create", "delete", "download", "draft", "draw", "execute", "explore", "export", "extract", "fetch", "find", "fix",
        "format", "gather", "generate", "get", "import", "initialize", "inspect", "install", "investigate", "launch", "lint", "list", "load", "look", "make", "measure",
        "merge", "move", "open", "parse", "prepare", "preview", "print", "read", "remove", "rename", "render", "research", "review", "run", "scan", "search", "set", "show",
        "sort", "split", "start", "stop", "summarize", "test", "try", "unpack", "update", "validate", "verify", "view", "wait", "write"]

    /// "Run the tests" → "Running the tests".
    private static func ongoing(_ s: String) -> String {
        let t = oneLine(s, 80)
        guard let first = t.split(separator: " ").first.map({ $0.lowercased() }), verbs.contains(first) else { return t }
        var v = first
        if ["run", "set", "get", "stop", "split"].contains(v) { v += String(v.suffix(1)) }
        else if v.hasSuffix("e") { v.removeLast() }
        return v.prefix(1).uppercased() + v.dropFirst() + "ing" + t.dropFirst(first.count)
    }

    /// One step in plain words. nil: not worth a line of its own.
    private static func words(_ name: String, _ a: [String: Any], alike n: Int) -> String? {
        func file(_ k: String = "file_path") -> String { oneLine(((a[k] as? String ?? "") as NSString).lastPathComponent, 50) }
        switch name {
        case "Write": return "Writing \(file())"
        case "Edit", "MultiEdit": return "Editing \(file())"
        case "NotebookEdit": return "Editing \(file("notebook_path"))"
        case "Read": return n > 1 ? "Reading \(n) files" : "Reading \(file())"
        case "Bash":
            let d = a["description"] as? String ?? "", cmd = a["command"] as? String ?? ""
            // Sometimes the description is the command again; that says nothing to a person.
            if d.isEmpty || d == cmd || d.range(of: #"&&|\|\||[|;<>$`]"#, options: .regularExpression) != nil { return "Running a command" }
            return ongoing(d)
        case "Grep", "Glob", "LS": return "Looking through the files"
        case "WebSearch": return n > 1 ? "Searching the web for \(n) things" : "Searching the web for “\(oneLine(a["query"] as? String ?? "", 60))”"
        case "WebFetch":
            if n > 1 { return "Reading \(n) pages" }
            let host = (a["url"] as? String).flatMap { URL(string: $0)?.host } ?? "a page"
            return "Reading \(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)"
        case "Task", "Agent":
            let d = ongoing(a["description"] as? String ?? "")
            return n > 1 ? "\(n) helpers are at work" : d.isEmpty ? "A helper is at work" : d
        case "BashOutput", "TaskOutput", "Monitor": return "Waiting for a command to finish"
        case "Skill": return "Looking up how to do this"
        case "ToolSearch", "TaskList", "TaskGet", "KillShell", "TaskStop", "": return nil
        default: return name.hasPrefix("mcp__") ? "Using \(oneLine((name.components(separatedBy: "__").last ?? "a tool").replacingOccurrences(of: "_", with: " "), 40))" : "Working"
        }
    }

    private static let signedOut = "Claude Code on this Mac is not signed in. Open Terminal, run “claude”, type /login and follow it; then tell this job to go on."
    /// Why it failed, for the person: their Claude is told as well how a job goes on, they have a button for that.
    static func forPerson(_ why: String) -> String {
        why.replacingOccurrences(of: "the user's Claude plan", with: "your Claude plan")
            .replacingOccurrences(of: #"[;,] (?:then )?tell (?:it|the job|this job) to go on[^.]*\."#, with: ".", options: .regularExpression)
            .replacingOccurrences(of: #" Tell (?:it|the job|this job) to go on[^.]*\."#, with: "", options: .regularExpression)
    }

    /// Claude Code's own error message as a sentence that says what happened and what to do.
    private static func plain(_ why: String) -> String {
        let m = why.lowercased()
        func has(_ list: String...) -> Bool { list.contains { m.contains($0) } }
        if ClaudeSignIn.looksSignedOut(why) || has("oauth token", "failed to authenticate", "please log in") { ClaudeSignIn.set(false); return signedOut }
        if has("credit balance") { return "The Claude account has no credit left, so the job could not go on. Tell it to go on once there is." }
        if m.range(of: #"(hit|reached|exceeded) your .{0,40}limit|usage limit|limit reached"#, options: .regularExpression) != nil {
            var back = ""
            if let r = why.range(of: #"\|\d{9,11}\b"#, options: .regularExpression), let t = Double(why[r].dropFirst()) {
                let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short; f.doesRelativeDateFormatting = true
                back = " It is free again: \(f.string(from: Date(timeIntervalSince1970: t)))."
            } else if let r = why.range(of: #"resets [^\n.|]{2,50}"#, options: [.regularExpression, .caseInsensitive]) { back = " It \(why[r].prefix(1).lowercased() + why[r].dropFirst())." }
            return "The limit of the user's Claude plan is reached, so the job could not go on.\(back) Tell it to go on after that."
        }
        if has("overloaded", "api error: 5", "internal server error", "service unavailable", "rate_limit", "rate limit", "api error: 429") {
            return "Claude's servers are too busy right now. Tell the job to go on in a few minutes."
        }
        if has("connection error", "unable to connect", "enotfound", "econnrefused", "econnreset", "etimedout", "enetunreach", "getaddrinfo", "fetch failed", "socket hang up", "network", "request timed out") {
            return "The job lost the connection to Claude. Check the internet connection, then tell it to go on."
        }
        if has("prompt is too long", "context window") { return "The job became too long for Claude to go on with. Start a new job in the same folder for the rest." }
        if has("selected model", "model_not_found", "not_found_error") { return "The model this job was to use is not available to this Claude account. Start it again with another one." }
        if has("error_max_turns", "error_max_budget") { return "The job was cut off because it took too many steps. Tell it to go on to continue." }
        if m.isEmpty || m == "error_during_execution" { return "Claude Code broke off in the middle of the job. What it made so far is in its folder; tell it to go on to continue." }
        return "The job ended with an error: \(clean(why, 300))"
    }
}
