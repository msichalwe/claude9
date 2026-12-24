import AppKit

// Runs Jobs against test/claude. Arguments: first | second | third | crash | after | broken. See run.sh.
signal(SIGPIPE, SIG_IGN)
setvbuf(stdout, nil, _IONBF, 0)
let env = ProcessInfo.processInfo.environment
let stub = env["C9_STUB"]!
var bad = 0, good = 0
func check(_ ok: Bool, _ what: String, _ more: @autoclosure () -> String = "") { if ok { good += 1; print("  ok    \(what)") } else { bad += 1; print("  WRONG \(what)  \(more())") } }
let J = Jobs.shared
struct Seen { let at: UInt64; let job: Jobs.Job }
let lock = NSLock(); var seen: [Int: [Seen]] = [:]; var offMain = 0
func log(_ id: Int) -> [Seen] { lock.lock(); defer { lock.unlock() }; return seen[id] ?? [] }
@discardableResult func until(_ s: Double, _ f: () -> Bool) -> Bool { let t = nowNs(); while msSince(t) < s * 1000 { if f() { return true }; usleep(5000) }; return f() }
func ended(_ id: Int) -> Bool { switch J.job(id)!.state { case .done, .failed, .stopped: return true; default: return false } }
func go(_ brief: String, title: String = "Test job", folder: String? = nil) -> Jobs.Job { try! J.start(title: title, brief: brief, folder: folder, model: "opus", effort: "high") }
func refused(_ f: () throws -> Void) -> String? { do { try f(); return nil } catch { return (error as? C9Error)?.msg ?? "\(error)" } }
func why(_ id: Int) -> String { if case .failed(let w) = J.job(id)!.state { return w }; return "(\(J.job(id)!.state))" }
func runs() -> [[String: Any]] { (try? String(contentsOfFile: stub + "/runs.log", encoding: .utf8))?.split(separator: "\n").compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] } ?? [] }
func alive(_ p: Int) -> Bool {
    var i = proc_bsdinfo(); let n = Int32(MemoryLayout<proc_bsdinfo>.size)
    return proc_pidinfo(pid_t(p), PROC_PIDTBSDINFO, 0, &i, n) == n && i.pbi_status != UInt32(SZOMB)
}
/// The arguments of every process this test can see (in a sandbox: the ones that came from it, orphans too).
func sleepers() -> [String] {
    var pids = [pid_t](repeating: 0, count: 8192)
    let n = proc_listallpids(&pids, Int32(pids.count * 4))
    var list: [String] = []
    for p in pids.prefix(max(0, Int(n))) where p > 1 {
        var mib = [CTL_KERN, KERN_PROCARGS2, p], size = 65536, buf = [UInt8](repeating: 0, count: 65536)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > 4 else { continue }
        let args = String(decoding: buf[4..<min(size, 600)].map { $0 == 0 ? 32 : $0 }, as: UTF8.self)
        guard args.range(of: "sleep[ (]+30[0-9]", options: .regularExpression) != nil else { continue }
        // Only those of this run: other parts of the tests may be running beside it, in folders of their own.
        var v = proc_vnodepathinfo(); let len = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        if proc_pidinfo(p, PROC_PIDVNODEPATHINFO, 0, &v, len) == len {
            let dir = withUnsafeBytes(of: &v.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if let mine = ProcessInfo.processInfo.environment["C9_DIR"], dir.contains("/jobt-"), !dir.replacingOccurrences(of: "/private/", with: "/").hasPrefix(mine.replacingOccurrences(of: "/private/", with: "/")) { continue }
        }
        if let mine = ProcessInfo.processInfo.environment["C9_DIR"], let r = args.range(of: "/jobt-[a-z-]+/", options: .regularExpression), !mine.contains(args[r]) { continue }
        list.append("\(p) \(args.prefix(400))")
    }
    return list
}
func openRuns() -> Int { runs().filter { alive($0["pid"] as! Int) }.count }

/// macOS asks for a password because of what a job runs (the window itself is played by a flag).
func password() {
    var there = false, idle = 0.0, said: [Jobs.Asking?] = []
    Jobs.prompt = { there }; Jobs.untouched = { idle }
    Jobs.limits.tick = 0.1; Jobs.limits.alone = 0.8; Jobs.limits.asking = 6; Jobs.limits.silence = 60
    J.onAsking = { a in lock.lock(); said.append(a); lock.unlock() }
    func now() -> [Jobs.Asking?] { lock.lock(); defer { lock.unlock() }; return said }
    func began() -> Jobs.Job { let j = go("SCENE password", title: "Phone app"); until(4) { J.job(j.id)!.command.contains("simctl") && sleepers().count >= 1 }; usleep(150_000); return j }
    print("a command of a job brings up the question")
    let a = began(); there = true
    check(until(2) { now().last.flatMap { $0 }?.job == a.id }, "the person is told whose it is", "\(now())")
    check(now().last.flatMap { $0 }.map { $0.title == "Phone app" && $0.command.contains("simctl") } == true, "with its title and the command", "\(now())")
    usleep(1_200_000)
    check(!sleepers().isEmpty && now().count == 1, "while somebody is there it waits, and says it once", "\(now()) \(sleepers())")
    var t = nowNs(); J.doWithout()
    check(until(3) { sleepers().isEmpty }, String(format: "“Do Without” ends the whole command line, its next line too (%.0f ms)", msSince(t)), sleepers().joined(separator: "\n"))
    there = false
    check(until(1) { now().last! == nil }, "and the card goes")
    check(until(5) { ended(a.id) } && J.job(a.id)!.state == .done && J.job(a.id)!.result?.contains("needs an administrator again") == true, "the job is told, and goes on without it", "\(J.job(a.id)!)")
    print("nobody there")
    let b = began(); there = true; idle = 900
    t = nowNs()
    check(until(4) { sleepers().isEmpty }, String(format: "after a while it goes on without by itself (%.0f ms)", msSince(t)))
    there = false
    check(until(5) { J.job(b.id)!.state == .done }, "and the job ends well", "\(J.job(b.id)!)")
    print("the person gives it")
    idle = 0; let c = began(), n = now().count; there = true
    check(until(2) { now().count == n + 1 }, "told again"); there = false
    check(until(2) { now().count == n + 2 && now().last! == nil }, "the card goes by itself")
    check(!sleepers().isEmpty, "and the command goes on"); J.stop(c.id); until(4) { sleepers().isEmpty }
    print("not the job's")
    let d = go("SCENE password", title: "Old command"); until(4) { !sleepers().isEmpty }
    usleep(16_000_000); let k = now().count; there = true; usleep(500_000)
    check(now().count == k && !sleepers().isEmpty, "a question that comes long after its command began is not put down to it", "\(now())")
    there = false; J.stop(d.id); until(4) { sleepers().isEmpty }
    there = true; usleep(300_000); check(now().count == k, "nor one while no job works"); there = false
}

func first() {
    print("normal job")
    var t = nowNs()
    let a = go("Make a page. SCENE normal", title: "  My: page/for „Ann“ …\n--x ")
    check(msSince(t) < 50, String(format: "start returns at once (%.1f ms)", msSince(t)))
    check(a.state == .starting && a.folder.path.hasSuffix("/Claude9/Workspace/My-page-for-Ann-x"), "own folder: \(a.folder.lastPathComponent)")
    check(until(8) { ended(a.id) }, "ends")
    var j = J.job(a.id)!
    check(j.state == .done && j.result == "Report: the page is in index.html." && j.endedAt != nil, "done with its report", "\(j)")
    check(Set(j.files) == ["index.html", "out/picture.png"], "files: \(j.files)")
    check(j.steps.map { $0.state } == [2, 2, 2] && j.steps[1].text == "Make the picture", "steps done")
    usleep(300_000)
    let l = log(a.id)
    check(l.contains { $0.job.steps.map { $0.state } == [2, 1, 0] }, "steps seen on the way")
    print("        doing: " + l.map { $0.job.doing }.reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } }.joined(separator: " / "))
    check(l.contains { $0.job.doing == "Writing index.html" } && l.contains { $0.job.doing == "Running the picture script" }, "doing is in plain words")
    check(l.last?.job.state == .done, "the last call says done")
    print("        workspace \(Jobs.workspace.path)")
    let args = runs().last!["args"] as! [String]
    print("        args: \(args.map { $0.count > 60 ? String($0.prefix(40)) + "…" : $0 }.joined(separator: " "))")
    check(!args.joined(separator: " ").lowercased().contains("bypass") && !args.contains { $0.contains("dangerously") } && args[args.firstIndex(of: "--permission-mode")! + 1] == "auto", "permission mode auto, nothing around it")
    check(args[args.firstIndex(of: "--disallowedTools")! + 1] == "mcp__claude9__*", "without the tools for the screen")
    check(runs().last!["cwd"] as? String == a.folder.path, "runs in its folder")
    check((try? FileManager.default.attributesOfItem(atPath: Jobs.workspace.path))?[.posixPermissions] as? Int == 0o700, "workspace readable by the user only")
    check((try? FileManager.default.attributesOfItem(atPath: Jobs.workspace.path + "/jobs.json"))?[.posixPermissions] as? Int == 0o600, "so is the list")

    print("tell after the end: same process, same conversation")
    let before = runs().count
    t = nowNs()
    try! J.tell(a.id, "Make it blue")
    check(until(5) { J.job(a.id)!.result?.hasPrefix("turn 2: Make it blue") == true && ended(a.id) }, String(format: "went on (%.0f ms)", msSince(t)), "\(J.job(a.id)!)")
    check(runs().count == before, "no second process")
    check(until(6) { openRuns() == 0 }, "closed after the idle time")
    try! J.tell(a.id, "And round")
    check(until(5) { J.job(a.id)!.result?.hasPrefix("turn 3: And round") == true }, "then started again with --resume")
    check((runs().last!["args"] as! [String]).contains("--resume"), "resume is in the arguments")

    print("the task tools, words")
    let k = go("SCENE tasks"); until(5) { ended(k.id) }
    j = J.job(k.id)!
    check(j.steps.map { "\($0.text)\($0.state)" } == ["One2", "Two1"], "steps from TaskCreate and TaskUpdate", "\(j.steps)")
    let w = go("SCENE words"); until(8) { ended(w.id) }
    usleep(250_000)
    let words = log(w.id).map { $0.job.doing }.reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } }
    print("        " + words.joined(separator: " / "))
    for x in ["Running a command", "Installing dependencies", "Creating zip", "Reading b c.txt", "Searching the web for “best tea”", "Reading example.com", "Finding sources", "Using find place", "Working", "Reading 3 pages"] { check(words.contains(x), x) }

    print("a message in the middle")
    let m = go("SCENE middle"); until(3) { J.job(m.id)!.doing == "Checking part 2" }
    try! J.tell(m.id, "use green"); usleep(250_000); try! J.tell(m.id, "\"quotes\"\nand lines")
    until(6) { ended(m.id) }
    check(J.job(m.id)!.result == "heard: use green; \"quotes\"\nand lines", "both read in the same turn", "\(J.job(m.id)!.result ?? "-")")
    let q = go("SCENE late"); until(3) { J.job(q.id)!.doing == "Checking" }
    try! J.tell(q.id, "one more thing")
    check(until(6) { ended(q.id) } && J.job(q.id)!.result == "turn 2: one more thing", "a message still in the queue when the turn ends: done only after it", "\(J.job(q.id)!)")
    usleep(250_000)
    check(log(q.id).filter { $0.job.state == .done }.count == 1, "and done was said once")
    let g = go("SCENE again")
    until(3) { J.job(g.id)!.result == "started it" }
    check(until(4) { J.job(g.id)!.state == .working } && until(4) { J.job(g.id)!.state == .done } && J.job(g.id)!.result == "now it is really done", "goes on by itself after its report")

    print("stop")
    let s = go("SCENE long")
    until(3) { J.job(s.id)!.doing == "Running the slow tests" }; usleep(300_000)
    check(sleepers().contains { $0.contains("301") }, "its programs are running")
    t = nowNs(); J.stop(s.id)
    check(J.job(s.id)!.state == .stopped, String(format: "stopped at once (%.1f ms)", msSince(t)))
    check(until(4) { !sleepers().contains { _ in true } }, String(format: "everything it started is gone (%.0f ms)", msSince(t)), sleepers().joined(separator: "\n"))
    try! J.tell(s.id, "go on after all")
    check(until(6) { J.job(s.id)!.state == .done } && J.job(s.id)!.result?.hasPrefix("turn 2: go on after all") == true, "goes on when told", "\(J.job(s.id)!)")
    let s2 = go("SCENE stubborn"); until(3) { J.job(s2.id)!.doing == "Running forever" }
    t = nowNs(); J.stop(s2.id); try! J.tell(s2.id, "right away")
    check(until(8) { J.job(s2.id)!.state == .done }, String(format: "one that ignores everything is killed, and told more at once goes on after that (%.0f ms)", msSince(t)))
    J.stop(9999)
    let dir = env["C9_DIR"]! + "/theirs"; try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let v = go("SCENE server", folder: dir); until(4) { ended(v.id) }
    check(until(2) { sleepers().contains { $0.contains("303") } }, "a server put into the background, in a folder of the person's own", "\(why(v.id)) \(sleepers())")
    J.stop(v.id)
    check(until(4) { sleepers().isEmpty }, "is ended with the job's process", sleepers().joined(separator: "\n"))

    print("errors")
    for (text, want) in [("Claude AI usage limit reached|1893456000", "free again"), ("You've hit your limit · resets 3pm (Europe/Berlin)", "resets 3pm"), ("API Error: Connection error.", "internet"),
                         ("API Error: 529 {\"type\":\"error\",\"error\":{\"type\":\"overloaded_error\"}}", "too busy"), ("Something odd happened", "Something odd"),
                         ("There's an issue with the selected model (x)", "another one"), ("Not logged in · Please run /login", "not signed in")] {
        let e = go("SCENE error \(text)"); until(5) { ended(e.id) }
        check(why(e.id).contains(want), why(e.id), text)
    }
    let b = go("SCENE broke"); until(5) { ended(b.id) }; check(why(b.id).contains("broke off"), why(b.id))
    check(ClaudeSignIn.known != false, "asked again whether it is signed in, and went on")
    let c = go("SCENE kill"); until(5) { ended(c.id) }
    check(why(c.id).contains("was ended before") && J.job(c.id)!.files == ["half.txt"], "killed: \(why(c.id)) \(J.job(c.id)!.files)")
    check(until(2) { !sleepers().contains { $0.contains("302") } }, "what the crashed one left running is gone")
    try! J.tell(c.id, "try again"); check(until(5) { J.job(c.id)!.state == .done }, "and it goes on when told")
    let x = go("SCENE exit"); until(5) { ended(x.id) }; check(why(x.id).contains("something broke"), why(x.id))
    let y = go("SCENE report-and-exit"); until(5) { ended(y.id) }; check(J.job(y.id)!.result == "last words" && J.job(y.id)!.state == .done, "report, then gone at once: still done")

    print("long lines")
    let u0 = usage()
    t = nowNs()
    let big = go("SCENE big"); check(until(30) { ended(big.id) } && J.job(big.id)!.result == "big done", String(format: "10 tool results of 5 MB and one 5 MB file: %.1f s", msSince(t) / 1000))
    print(String(format: "        this program: %.2f s of processor time, memory peak %.0f MB (before: %.0f MB)", usage().cpu - u0.cpu, usage().peak, u0.peak))
    check(J.job(big.id)!.said.count == 20_000 && J.job(big.id)!.files == ["big.txt"], "kept short")

    print("how often the app is told")
    let f = go("SCENE flood"); until(15) { ended(f.id) }; usleep(300_000)
    let fl = log(f.id), span = Double(fl.last!.at - fl.first!.at) / 1e9
    check(Double(fl.count) / span < 6.5 && fl.last!.job.state == .done, String(format: "400 steps in %.1f s: %d calls, %.1f a second, the last one says done", span, fl.count, Double(fl.count) / span))
    check(offMain == 0, "always on the main thread")
}

func usage() -> (cpu: Double, peak: Double) {
    var r = rusage(); getrusage(RUSAGE_SELF, &r)
    return (Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6, Double(r.ru_maxrss) / 1e6)
}

func second() {
    print("silence")
    let m = go("SCENE mute"), s = go("SCENE quiet")
    check(until(12) { ended(m.id) && ended(s.id) }, "both end")
    print("        \(why(m.id))\n        \(why(s.id))")
    check(why(m.id).contains("did not answer") && why(s.id).contains("said nothing"), "each says what happened"); check(until(9) { openRuns() == 0 }, "their processes are gone")
    let e = go("SCENE slowexit"); until(5) { ended(e.id) }
    check(until(14) { openRuns() == 0 }, "one that is slow to leave is ended")

    print("four at once, two in one folder")
    let four = (1...4).map { go("SCENE plain wait=1.0 ", title: "Four \($0)") }
    usleep(500_000)
    let st = four.map { J.job($0.id)!.state }
    check(st.filter { $0 == .working }.count == 3 && st[3] == .starting, "3 work, one waits: “\(J.job(four[3].id)!.doing)”")
    check(until(6) { four.allSatisfy { J.job($0.id)!.state == .done } }, "the fourth got its turn")
    let dir = env["C9_DIR"]! + "/project"; try? FileManager.default.createDirectory(atPath: dir + "/sub", withIntermediateDirectories: true)
    let a = go("SCENE plain wait=0.6 ", title: "Alpha", folder: dir), b = go("SCENE plain", title: "Beta", folder: dir.uppercased().replacingOccurrences(of: env["C9_DIR"]!.uppercased(), with: env["C9_DIR"]!) + "/sub/"), c = go("SCENE plain", title: "Gamma")
    until(3) { J.job(c.id)!.state == .done }
    check(J.job(c.id)!.state == .done && J.job(b.id)!.state == .starting, "same folder waits, another does not: “\(J.job(b.id)!.doing)”")
    check(until(5) { J.job(b.id)!.state == .done && J.job(a.id)!.state == .done }, "then it begins")
    let w = (1...3).map { _ in go("SCENE plain wait=0.5 ") }, stopped = go("SCENE plain")
    J.stop(stopped.id); usleep(1_200_000)
    check(J.job(stopped.id)!.state == .stopped && !runs().contains { ($0["cwd"] as? String) == stopped.folder.path }, "stopped while waiting: never started")
    _ = w
    let many = (0..<20).compactMap { _ in try? J.start(title: "Many", brief: "SCENE plain wait=0.3 ", folder: nil, model: "", effort: "") }
    check(many.count < 20, "a queue that grows without end is refused after \(many.count)")
    check(Set(many.map { $0.folder.path }).count == many.count, "same title, folders of their own: \(many.last!.folder.lastPathComponent)")
    check(until(15) { many.allSatisfy { ended($0.id) } }, "all of them end")

    print("folders and words that are refused")
    let home = FileManager.default.homeDirectoryForCurrentUser.path, fm = FileManager.default
    for d in ["/.ssh/x", "/Documents/ok", "/Library/Preferences", "/other/.aws"] { try? fm.createDirectory(atPath: home + d, withIntermediateDirectories: true) }
    try? fm.createSymbolicLink(atPath: home + "/Documents/link", withDestinationPath: home + "/.ssh/x"); try? "x".write(toFile: home + "/Documents/f.txt", atomically: false, encoding: .utf8)
    for d in ["~", "/", "/Users", "/System/Library", "/Library/Fonts", "~/Library", "~/Library/Preferences", "~/.ssh", "~/.SSH/x", "~/Documents/link", "~/other", "/usr/bin", "~/nothing", "~/Documents/f.txt", "Documents", "~/Documents/../", Jobs.workspace.path] {
        let r = refused { _ = try J.start(title: "x", brief: "SCENE plain", folder: d, model: "", effort: "") }
        check(r != nil, "\(d): \(r ?? "ALLOWED")")
    }
    check(refused { _ = try J.start(title: "x", brief: "SCENE plain", folder: "~/Documents/ok", model: "", effort: "") } == nil, "a folder in Documents is fine")
    check(refused { _ = try J.start(title: "x", brief: "SCENE plain", folder: w[0].folder.path, model: "", effort: "") } == nil, "so is the folder of an earlier job")
    for (m, e) in [("--dangerously-skip-permissions", ""), ("opus x", ""), ("opus", "huge")] { check(refused { _ = try J.start(title: "x", brief: "b", folder: nil, model: m, effort: e) } != nil, "refused: \(m) \(e)") }
    check(refused { _ = try J.start(title: "x", brief: "  ", folder: nil, model: "", effort: "") } != nil && refused { try J.tell(12345, "x") } == "There is no job 12345.", "empty brief, unknown job")
    let odd = go("SCENE plain", title: "--dangerously-skip-permissions"); until(5) { ended(odd.id) }
    check(!(runs().last!["args"] as! [String]).contains("--dangerously-skip-permissions"), "a title is never an option: “\(odd.title)”")
    until(8) { J.all.allSatisfy { ended($0.id) } }

    print("emergency stop and a locked screen")
    let r1 = go("SCENE long"), r2 = go("SCENE stubborn"); until(4) { J.job(r1.id)!.doing.hasPrefix("Running the") && J.job(r2.id)!.doing.hasPrefix("Running f") }
    var t = nowNs()
    Safety.shared.stop("test")
    check(refused { _ = try go2() } == stopText && refused { try J.tell(r1.id, "x") } == stopText, "nothing starts, nothing is told")
    J.stopAll(wait: true)
    check(J.job(r1.id)!.state == .stopped && openRuns() == 0 && !sleepers().contains { _ in true }, String(format: "stopAll(wait:) returned after %.0f ms and nothing is left", msSince(t)), sleepers().joined(separator: "\n"))
    Safety.shared.resume()
    let r3 = go("SCENE long"); until(4) { J.job(r3.id)!.state == .working }
    t = nowNs(); Safety.shared.stop("test")
    check(until(4) { J.job(r3.id)!.state == .stopped }, String(format: "ends by itself too if the app forgets stopAll (%.0f ms)", msSince(t)))
    Safety.shared.resume()
    ScreenLock.simulate(true)
    let l = go("SCENE plain"); usleep(700_000)
    check(J.job(l.id)!.state == .starting, "screen locked: “\(J.job(l.id)!.doing)”")
    ScreenLock.simulate(false)
    check(until(5) { J.job(l.id)!.state == .done }, "begins after it is unlocked")

    print("many threads")
    DispatchQueue.concurrentPerform(iterations: 200) { i in
        switch i % 5 {
        case 0: _ = try? J.start(title: "T\(i)", brief: "SCENE plain wait=0.1 ", folder: nil, model: "", effort: "")
        case 1: _ = J.all
        case 2: try? J.tell(J.all.first?.id ?? 1, "more \(i)")
        case 3: _ = J.job(i)
        default: J.stop(J.all.randomElement()?.id ?? 1)
        }
    }
    check(until(20) { J.all.allSatisfy { ended($0.id) } }, "all jobs end", "\(J.all.filter { !ended($0.id) })")
    check(J.all.count == 50 && J.all.first!.id > J.all.last!.id, "the newest 50 are kept, newest first")
    J.stopAll(wait: true)
    check(openRuns() == 0, "no process left")
}
func go2() throws -> Jobs.Job { try J.start(title: "x", brief: "x", folder: nil, model: "", effort: "") }

func threads() -> Int { var i = proc_taskinfo(); let n = Int32(MemoryLayout<proc_taskinfo>.size); return proc_pidinfo(getpid(), PROC_PIDTASKINFO, 0, &i, n) == n ? Int(i.pti_threadnum) : -1 }
func handles() -> Int { (0..<1024).filter { fcntl(Int32($0), F_GETFD) >= 0 }.count }
func dialect(_ s: String) { try! s.write(toFile: stub + "/dialect", atomically: false, encoding: .utf8) }
func said(_ id: Int) -> [String] { ((try? String(contentsOfFile: stub + "/sessions/" + J.job(id)!.session, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }

func third() {
    let fm = FileManager.default, dir = env["C9_DIR"]! + "/person"
    print("a job that never got an answer")
    let m = go("SCENE mute"); until(6) { ended(m.id) }
    check(why(m.id).contains("did not answer"), "fails")
    J.stop(m.id); until(4) { openRuns() == 0 }
    // The conversation has begun on Claude Code's side, so its number is taken.
    let old = J.job(m.id)!.session
    try! J.tell(m.id, "SCENE plain go on"); until(6) { ended(m.id) }
    check(J.job(m.id)!.state == .done && J.job(m.id)!.session != old, "can be told to go on", why(m.id))

    print("a Claude Code that reports messages in another way, or not at all")
    for d in ["system", "none"] {
        dialect(d)
        let a = go("SCENE plain"); until(5) { ended(a.id) }
        try! J.tell(a.id, "SCENE plain more"); until(2) { J.job(a.id)!.result?.hasPrefix("turn 2") == true }
        usleep(1_500_000)
        check(said(a.id).count == 2 && J.job(a.id)!.state == .done, "“\(d)”: a message is given once", "\(said(a.id).count) turns, \(J.job(a.id)!.state)")
        J.stop(a.id)
    }
    dialect("")

    print("results")
    let e = go("SCENE softerror"); until(5) { ended(e.id) }
    check(why(e.id).contains("broke off"), "error_during_execution without is_error is not a success", why(e.id))
    let o = go("SCENE odd"); until(5) { ended(o.id) }
    check(J.job(o.id)!.state == .done && J.job(o.id)!.result == "odd done", "lines nobody expects are passed over", "\(J.job(o.id)!)")
    let r = go("SCENE bigreport"); until(5) { ended(r.id) }
    check(J.job(r.id)!.result!.count <= 20_000, "a report of 3 MB is cut", "\(J.job(r.id)!.result!.count)")

    print("two jobs, one folder: one has reported but is not really finished")
    try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let a = go("SCENE again", title: "Alpha", folder: dir); until(3) { J.job(a.id)!.state == .done }
    let b = go("SCENE plain wait=1.5 ", title: "Beta", folder: dir)
    var both = false
    until(6) { let x = J.job(a.id)!.state, y = J.job(b.id)!.state; if x == .working && y == .working { both = true }; return ended(b.id) }
    check(!both && J.job(b.id)!.state == .done, "never both at work")
    J.stop(a.id); J.stop(b.id)

    print("files of the person")
    for f in ["theirs.txt", "theirs2.txt", "before.txt"] { try? "x".write(toFile: dir + "/" + f, atomically: false, encoding: .utf8) }
    let past: [FileAttributeKey: Any] = [.modificationDate: Date(timeIntervalSinceNow: -90_000)]
    for f in ["theirs.txt", "theirs2.txt", "before.txt"] { try? fm.setAttributes(past, ofItemAtPath: dir + "/" + f) }
    let hold = env["C9_DIR"]! + "/hold"; try? fm.createDirectory(atPath: hold, withIntermediateDirectories: true); usleep(2_200_000)
    try? "x".write(toFile: hold + "/unpacked.txt", atomically: false, encoding: .utf8); try? fm.setAttributes(past, ofItemAtPath: hold + "/unpacked.txt")
    let p = go("SCENE plain wait=1.0 ", folder: dir); until(3) { J.job(p.id)!.state == .working }
    var opened: [UInt8] = [1]; setxattr(dir + "/theirs.txt", "com.apple.lastuseddate#PS", &opened, 1, 0, 0)        // what macOS does when a file is opened
    chmod(dir + "/theirs2.txt", 0o600)
    try? fm.moveItem(atPath: hold + "/unpacked.txt", toPath: dir + "/unpacked.txt")
    until(5) { ended(p.id) }
    check(J.job(p.id)!.files == ["unpacked.txt"], "a file that was only opened is not the job's; one that arrived with an old date is", "\(J.job(p.id)!.files)")
    usleep(1_200_000); try? "y".write(toFile: dir + "/before.txt", atomically: false, encoding: .utf8); usleep(1_500_000)
    try! J.tell(p.id, "SCENE plain more"); usleep(100_000); until(5) { ended(p.id) }
    check(J.job(p.id)!.files == ["unpacked.txt"], "nor is what the person changed between two orders", "\(J.job(p.id)!.files)")
    J.stop(p.id)

    print("an app that the job opened")
    let g = go("SCENE opens"); until(5) { ended(g.id) }
    let apps = sleepers().filter { $0.contains("304") }
    check(apps.count == 1, "runs", "\(apps)")
    J.stop(g.id); until(3) { openRuns() == 0 }; usleep(800_000)
    check(sleepers().filter { $0.contains("304") }.count == 1, "stays: it is the person's now")
    for x in apps { kill(pid_t(x.split(separator: " ")[0])!, SIGKILL) }

    print("large and odd words")
    let huge = String(repeating: "Wörter und so weiter. ", count: 100_000)
    var t = nowNs()
    let h = try! J.start(title: "", brief: "SCENE plain \(huge)", folder: nil, model: "", effort: ""), ms = msSince(t)
    check(ms < 300, String(format: "a brief of 2 MB without a title: start took %.0f ms", ms)); until(8) { ended(h.id) }
    check(J.job(h.id)!.state == .done, "and it is done", why(h.id))
    for (n, x) in ["..", "/", "\u{0}\u{7}", "👩‍👩‍👧 family", ".hidden", String(repeating: "ü👩‍👩‍👧", count: 300), "a/../../b", "\u{202E}evil"].enumerated() {
        let j = go("SCENE plain", title: x); until(6) { ended(j.id) }
        check(J.job(j.id)!.state == .done && j.folder.deletingLastPathComponent().lastPathComponent == "Workspace" && !j.folder.lastPathComponent.hasPrefix("."), "title \(n): “\(j.folder.lastPathComponent.prefix(30))”", why(j.id))
    }

    print("one that reads nothing any more")
    J.stopAll(wait: true); usleep(300_000)
    let t0 = threads(), h0 = handles()
    let d = go("SCENE deaf"); until(3) { J.job(d.id)!.doing == "Thinking" || J.job(d.id)!.doing == "Think" }; usleep(200_000)
    t = nowNs(); for _ in 0..<4 { try? J.tell(d.id, huge) }
    check(msSince(t) < 1000, String(format: "8 MB of instructions: tell returned after %.0f ms", msSince(t)))
    J.stop(d.id); check(until(4) { openRuns() == 0 }, "stopped, its process is gone"); usleep(500_000)

    print("stopped at the moment they start programs")
    var left = 0
    for i in 0..<60 { autoreleasepool {
        let xs = (0..<3).map { _ in go("SCENE long") }; until(3) { J.job(xs[i % 3].id)!.doing == "Running the slow tests" }; usleep(UInt32(i % 12) * 300)
        J.stopAll(wait: true)
        for x in sleepers() {
            usleep(60_000); guard getpgid(pid_t(x.split(separator: " ")[0])!) != -1 else { continue }       // it was in its last millisecond
            left += 1; print("       round \(i): \(x.prefix(60)) parent \(getpgid(pid_t(x.split(separator: " ")[0])!))"); kill(pid_t(x.split(separator: " ")[0])!, SIGKILL) }
    } }
    check(left == 0, "60 times 3 jobs: nothing is left when stopAll(wait:) returns", "\(left) left")

    print("stopped at every moment")
    for i in 0..<40 {
        let x = go("SCENE plain wait=0.05 "); usleep(UInt32(i) * 4000)
        if i % 4 == 0 { Safety.shared.stop("test"); J.stopAll(wait: false); Safety.shared.resume() } else { J.stop(x.id) }
        if i % 3 == 0 { try! J.tell(x.id, "on"); if i % 2 == 0 { J.stop(x.id) } }
    }
    check(until(15) { J.all.allSatisfy { ended($0.id) } }, "every job ends", "\(J.all.filter { !ended($0.id) })")
    J.stopAll(wait: true); usleep(800_000)
    check(openRuns() == 0, "no process left", "\(openRuns())")
    check(threads() <= t0 + 4 && handles() <= h0 + 3, "no threads or open files pile up: \(t0) to \(threads()) threads, \(h0) to \(handles()) files")
}

func crash() {      // Claude9 ends without a word while jobs work
    let d = go("SCENE plain", title: "Finished"); until(5) { ended(d.id) }
    let a = go("SCENE stubborn", title: "Cut off"); until(5) { J.job(a.id)!.doing == "Running forever" }; usleep(200_000)
    print("  left behind: \(openRuns()) processes"); _exit(0)
}
func after() {
    print("after a crash and a restart")
    let l = J.all
    check(l.count == 2 && l[0].title == "Cut off" && l[0].state == .stopped && l[1].state == .done && l[1].result?.hasPrefix("turn 1") == true, "both listed, the working one as stopped", "\(l)")
    check(until(3) { openRuns() <= 0 }, "the process that outlived the crash is ended", "\(openRuns())")
    try! J.tell(l[0].id, "go on"); check(until(6) { J.job(l[0].id)!.state == .done } && J.job(l[0].id)!.result?.hasPrefix("turn 2: go on") == true, "goes on from where it was")
    J.stopAll(wait: true)
    try? FileManager.default.removeItem(atPath: stub + "/sessions/" + l[1].session)
    try! J.tell(l[1].id, "make it red"); check(until(6) { ended(l[1].id) }, "a conversation that is gone")
    let j = J.job(l[1].id)!
    let text = (try? String(contentsOfFile: stub + "/sessions/" + j.session, encoding: .utf8)) ?? ""
    check(j.state == .done && j.session != l[1].session && text.contains("SCENE plain") && text.contains("turn 1") && text.contains("make it red"), "begins a new one with the brief, the old report and what was said", "\(j) \(text)")
    let n = go("SCENE plain"); check(n.id == l[0].id + 1, "numbers go on")
    until(5) { ended(n.id) }
    J.stopAll(wait: true)
    check(openRuns() == 0 && sleepers().isEmpty, "no process left")
}

func broken() {     // run.sh put half a list in its place
    print("a list that cannot be read")
    check(J.all.isEmpty && (try? String(contentsOfFile: Jobs.workspace.path + "/jobs.json.unreadable", encoding: .utf8)) == "{\"next\":7,\"jobs\":[{", "put aside, not overwritten")
    let a = go("SCENE plain"); check(until(5) { J.job(a.id)!.state == .done }, "jobs run all the same")
}

Jobs.limits.idleClose = 2; Jobs.limits.tick = 0.4; Jobs.limits.firstLine = 2; Jobs.limits.silence = 3; Jobs.limits.held = 3
if CommandLine.arguments[1] == "first" { Jobs.limits.silence = 20 }
J.onChange = { j in lock.lock(); if !Thread.isMainThread { offMain += 1 }; seen[j.id, default: []].append(Seen(at: nowNs(), job: j)); lock.unlock() }
Thread.detachNewThread {
    if ScreenLock.blocked { print("The screen is locked: jobs would wait. Unlock it and run again."); exit(3) }
    switch CommandLine.arguments[1] { case "first": first(); case "second": second(); case "third": third(); case "crash": crash(); case "broken": broken(); case "password": password(); default: after() }
    J.stopAll(wait: true)
    print("\(CommandLine.arguments[1]): \(good) good, \(bad) wrong"); exit(bad == 0 ? 0 : 1)
}
RunLoop.main.run()
