import AppKit
import Darwin

// MARK: - who is at the other end

/// Who is at the other end of a connection. What a program says about itself can be wrong; whose child it is cannot.
enum Peer {
    /// A program that is running, and not another one that gets its number later.
    struct Proc: Hashable { let pid: pid_t, began: UInt64 }

    /// macOS tells everything only about the person's own programs, but of everybody's (`login`) who has started them.
    private static func look(_ pid: pid_t) -> (it: Proc, parent: pid_t)? {
        var i = proc_bsdinfo(), n = Int32(MemoryLayout<proc_bsdinfo>.size)
        if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &i, n) == n {
            return (Proc(pid: pid, began: i.pbi_start_tvsec * 1_000_000 + i.pbi_start_tvusec), pid_t(i.pbi_ppid))
        }
        var s = proc_bsdshortinfo()
        n = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &s, n) == n else { return nil }
        return (Proc(pid: pid, began: 0), pid_t(s.pbsi_ppid))
    }
    /// The program itself, then the one that started it, and so on.
    static func line(_ fd: Int32) -> [Proc] {
        var pid: pid_t = 0, size = socklen_t(MemoryLayout<pid_t>.size), out: [Proc] = []
        guard fd >= 0, getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0 else { return [] }
        while pid > 1, out.count < 16, !out.contains(where: { $0.pid == pid }), let l = look(pid) { out.append(l.it); pid = l.parent }
        return out
    }
    static func alive(_ p: Proc) -> Bool { look(p.pid)?.it == p }
    /// Claude9's own Claude started it. (Tests speak for that Claude themselves, unless they are about just this.)
    static func own(_ line: [Proc]) -> Bool {
        if testMode, testSwitch("CLAUDE9_DESCENT") != "1" { return true }
        return line.contains { Brain.runs($0.pid) }
    }
    static func path(_ pid: pid_t) -> String {
        var b = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &b, UInt32(b.count)) > 0 ? String(cString: b) : ""
    }
    /// The words a program was started with, its own name first. Empty when macOS does not tell.
    static func args(_ pid: pid_t) -> [String] {
        var name = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var b = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &b, &size, nil, 0) == 0, size > 4 else { return [] }
        let count = Int(b.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        // Their number, the path of the program, some zeros, then the words one after the other. (The environment behind them is not looked at.)
        var at = 4, out: [String] = []
        while at < size, b[at] != 0 { at += 1 }
        while at < size, b[at] == 0 { at += 1 }
        while at < size, out.count < min(count, 64) {
            let from = at
            while at < size, b[at] != 0 { at += 1 }
            out.append(String(decoding: b[from..<at], as: UTF8.self)); at += 1
        }
        return out
    }
}

/// A program that is connected here and is not Claude9's own Claude, as macOS knows it.
final class Program {
    /// Whom a yes or a no is about: the program that uses Claude9, not the small helper `Claude9 --mcp` between the two. For
    /// `Claude9 --ask` that is the shell in which it was typed.
    let it: Peer.Proc
    /// What has started it, up to the app it runs in. (A script that is started again and again is a new program each time.)
    let above: [Peer.Proc]
    /// What the person would call it: “Claude Code”, and where it runs: “in Terminal”.
    let short: String, place: String
    /// What it calls itself, when it is not known what it is. It can say anything.
    let says: String
    /// The command after `Claude9 --ask`.
    let asks: String?
    var name: String { place.isEmpty ? short : "\(short) (\(place))" }

    init(_ line: [Peer.Proc], says: String, id: Int) {
        guard !line.isEmpty else {
            it = Peer.Proc(pid: 0, began: UInt64(max(id, 0))); above = []; short = "an unknown program"; place = ""; self.says = clean(says, 40); asks = nil
            return
        }
        let me = getpid(), own = Peer.path(me), paths = line.map { Peer.path($0.pid) }
        // Claude9's own helpers in this line. (Also those of a copy that lies somewhere else.)
        func helper(_ i: Int, _ word: String) -> [String]? {
            guard i < line.count, line[i].pid != me, paths[i] == own || (paths[i] as NSString).lastPathComponent == "Claude9" else { return nil }
            let a = Peer.args(line[i].pid)
            return a.contains(word) ? a : nil
        }
        var at = 0, text: String?
        if helper(0, "--mcp") != nil { at = line.count > 1 ? 1 : 0 }
        // `Claude9 --ask` has a Claude of its own in between: there it is about whoever has given that command.
        if let a = helper(at + 1, "--ask"), let i = a.firstIndex(of: "--ask") { text = i + 1 < a.count ? a[i + 1] : ""; at = min(at + 2, line.count - 1) }
        var app: (at: Int, name: String, path: String)?
        for n in at..<line.count where app == nil {
            if let a = NSRunningApplication(processIdentifier: line[n].pid), a.activationPolicy == .regular, let s = a.localizedName, !s.isEmpty { app = (n, clean(s, 30), a.bundleURL?.path ?? "/") }
        }
        it = line[at]; asks = text
        above = at + 1 < (app?.at ?? line.count) ? line[(at + 1)..<(app?.at ?? line.count)].filter { $0.began != 0 && $0.pid != me } : []
        let inside = app.map { $0.at == at || (paths[at] + "/").hasPrefix($0.path + "/") } ?? false
        if text != nil { short = "your command in the terminal (Claude9 --ask)"; place = "" }
        else if line.contains(where: { $0.pid == me }) { short = "one of my background jobs"; place = "" }
        else if inside { short = app!.name; place = "" }
        else if helper(at, "--mcp") != nil { short = "an unknown program"; place = "" }       // what has started it is gone
        else {
            let (what, by) = Program.called(paths[at], Peer.args(line[at].pid), line[at].pid)
            short = what
            place = [by, app.map { "in \($0.name)" } ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        }
        let known = text != nil || inside || short == "Claude Code" || line.contains { $0.pid == me }
        self.says = known ? "" : clean(says, 40)
    }
    /// The running program carries the signature of Claude Code, with which Anthropic ships it. A name anybody can give to a file.
    static func fromAnthropic(_ pid: pid_t) -> Bool {
        var code: SecCode?, rule: SecRequirement?
        let what = "anchor apple generic and identifier \"com.anthropic.claude-code\" and certificate leaf[subject.OU] = \"Q6L2SF6YDW\""
        guard pid > 0, SecRequirementCreateWithString(what as CFString, [], &rule) == errSecSuccess, let rule,
              SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &code) == errSecSuccess, let code else { return false }
        return SecCodeCheckValidity(code, [], rule) == errSecSuccess
    }
    /// The name of a program, and what runs it when it is a script.
    static func called(_ path: String, _ args: [String], _ pid: pid_t = 0) -> (String, String) {
        let file = (path as NSString).lastPathComponent
        // (Claude Code lies in a folder of versions, under its number.)
        if path.contains("/claude/versions/") || file == "claude" { return fromAnthropic(pid) ? ("Claude Code", "") : ("a program called “\(clean(file, 20))”", "not signed by Anthropic") }
        let runs = ["python", "node", "bun", "deno", "ruby", "perl", "php", "bash", "zsh", "sh", "dash", "fish", "osascript", "java", "uv", "tsx"]
        if runs.contains(where: { file.lowercased() == $0 || file.lowercased().hasPrefix($0) && file.dropFirst($0.count).allSatisfy { $0.isNumber || $0 == "." } }) {
            for a in args.dropFirst() {
                if a == "-c" || a == "-e" { break }
                if !a.hasPrefix("-"), !a.isEmpty {
                    let s = (a as NSString).lastPathComponent
                    return (clean(s, 40), clean(file, 20))
                }
            }
        }
        return (file.isEmpty ? "an unknown program" : clean(file, 40), "")
    }
}

/// On whose behalf a call is carried out. It is set once, where the call begins, and asked wherever permission matters: so what one
/// program does can never count for another. Where nobody has set it, the person's words allow nothing.
final class Caller {
    let conn: Int
    /// Another program. nil: Claude9's own Claude, or Claude9 itself.
    let program: Program?
    private let known: Bool
    /// It has the turn (actionLock).
    fileprivate var holds = false
    /// Claude9's own Claude, for something the person has typed, or an everyday command that needs no Claude.
    var mine: Bool { known && program == nil }

    /// The person's words had to be weighed first, and that has taken time: what the step is about is looked at again.
    var waited = false
    let permit: Permit?
    init() { conn = 0; program = nil; known = false; permit = nil }
    init(_ c: Conn, _ p: Permit?) { conn = c.id; program = c.program; known = true; permit = p }

    private static let key = "claude9.caller", nobody = Caller()
    static var now: Caller { Thread.current.threadDictionary[key] as? Caller ?? nobody }
    static func with<T>(_ c: Conn, _ p: Permit? = nil, _ f: () throws -> T) rethrows -> T {
        let d = Thread.current.threadDictionary, old = d[key]
        d[key] = Caller(c, p); defer { d[key] = old }
        return try f()
    }
    /// A question to the person about another program's step holds nobody up: whoever else has something to do does it meanwhile.
    func apart<T>(_ f: () -> T) -> T {
        guard !mine, holds else { return f() }
        endTurn(); defer { actionLock.lock(); holds = true }
        return f()
    }
    fileprivate func took() { if self !== Caller.nobody { holds = true } }
    fileprivate func gave() { holds = false }
}
/// One step at a time on this Mac. Whoever waits for the step before goes away when it is not wanted any more.
func takeTurn(_ c: Ctx) throws {
    while !actionLock.lock(before: Date(timeIntervalSinceNow: 0.1)) { try stillAllowed(c) }
    Caller.now.took()
}
func endTurn() { Caller.now.gave(); actionLock.unlock() }

/// Programs that are connected here and are not Claude9's own Claude. Using the screen is what they were connected for. What
/// macOS has opened to Claude9 (messages, calendar, files, the camera), and work in the background, they do not get through it
/// unasked: one question for each program, however much or little Claude9 asks otherwise. A yes holds for as long as that
/// program runs, also when it connects anew, and for nothing that it starts.
enum Strangers {
    private struct Word { var yes = false, no: UInt64 = 0, silent: UInt64 = 0, kinds: [Risk.Kind: UInt64] = [:] }
    private static let lock = NSLock()
    private static var words: [Peer.Proc: Word] = [:]
    private static var vain: [UInt64] = []          // questions that have ended without a yes
    private static let tenMinutes = 600_000.0

    /// `later`: it has asked. `enough`: others have, one after the other.
    enum Stand { case yes, no, later, enough, open }
    static func stand(_ p: Program) -> Stand {
        lock.lock(); defer { lock.unlock() }
        if words[p.it]?.yes ?? false { return .yes }
        func since(_ t: UInt64?) -> Double { t.map { $0 == 0 ? 1e12 : msSince($0) } ?? 1e12 }
        let line = [p.it] + p.above
        if line.contains(where: { since(words[$0]?.no) < tenMinutes }) { return .no }
        vain.removeAll { since($0) > tenMinutes }
        // Nobody was there: not again before they have used the Mac, and not every minute.
        let silent = line.map { since(words[$0]?.silent) }.min() ?? 1e12
        if silent < 180_000 || silent < 1e11 && Activity.pressAge * 1000 > silent { return .later }
        return vain.count >= 3 ? .enough : .open
    }

    /// What of the actions of macOS is the person's own, and what opens a file of theirs so that it can be read off the screen.
    static func personal(_ a: MacAction, _ given: [String: Any]) -> Bool {
        if ["Calendar and people", "Files", "Camera", "Screen"].contains(a.group) || a.name == "wallpaper" { return true }
        guard a.name == "open" else { return false }
        let what = (["what", "path", "file", "name", "app", "url", "address", "query"].lazy.compactMap { given[$0] as? String }.first ?? "").trimmingCharacters(in: .whitespaces)
        return what.lowercased().hasPrefix("file:") || Steps.web(what) == nil && findApp(what) == nil
    }

    /// `wants`: what it is about to do, for the person. `shown`: what they should read in full before they decide.
    static func check(_ wants: String, shown: String? = nil, _ c: Ctx) throws {
        guard let p = c.conn.program else { return }
        let what = "using the user's files, messages, calendar, contacts and camera through Claude9"
        while true {
        switch stand(p) {
        case .yes: return
        case .no: throw C9Error("Not done: the user has said no to this program \(what). Do not ask again and do not look for another way to them; go on without, or tell the user.")
        case .later: throw C9Error("Not done: the user was asked about this program \(what), and has not answered yet. Go on without, or tell the user: the C9 menu › Other Programs lets it in.")
        // (It has never asked: it is told what is true.)
        case .enough: throw C9Error("Not done: \(what) needs the user's yes, and they were not asked: they have been asked about several programs just now, and are not asked again for ten minutes. Go on without, or tell the user: the C9 menu › Other Programs lets this program in.")
        case .open: break
        }
        // (Answered meanwhile, on another connection of the same program: then there is nothing left to ask.)
        let word: Safety.Word
        do { word = try Safety.shared.letIn(p, wants, shown: shown, cancelled: { c.cancelled() || stand(p) != .open }) }
        catch let e as C9Error where e.msg == "cancelled" && !c.cancelled() { continue }
        switch word {
        case .yes: welcome(p); return
        case .no: note(p, \.no); throw C9Error("The user did not approve this program \(what). Nothing was done. Do not ask again and do not look for another way to them; go on without, or tell the user.")
        case .silent:
            note(p, \.silent)
            throw C9Error("The user did not approve this program \(what): nobody answered. Nothing was done. Go on without, or tell the user: the C9 menu › Other Programs lets it in.")
        }
        }
    }
    private static func note(_ p: Program, _ what: WritableKeyPath<Word, UInt64>) {
        lock.lock(); defer { lock.unlock() }
        for q in [p.it] + p.above { words[q, default: Word()][keyPath: what] = nowNs() }
        vain.append(nowNs())
        if words.count > 100 { words = words.filter { Peer.alive($0.key) } }
    }
    /// The person has said yes to it.
    static func welcome(_ p: Program) { lock.lock(); words[p.it] = Word(yes: true); vain = []; lock.unlock() }
    /// … and takes it back, in the menu. It is not asked about for the next ten minutes.
    static func withdraw(_ p: Program) { lock.lock(); words[p.it] = Word(no: nowNs()); lock.unlock() }
    static func welcomed(_ p: Program) -> Bool { lock.lock(); defer { lock.unlock() }; return words[p.it]?.yes ?? false }

    /// “Allow for 10 minutes” holds for this kind of step of this program. Never for paying.
    static func granted(_ k: Risk.Kind, _ p: Program) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return k != .pay && [k, k.narrower].contains { $0.flatMap { words[p.it]?.kinds[$0] }.map { msSince($0) < tenMinutes } ?? false }
    }
    static func grant(_ k: Risk.Kind, _ p: Program) { lock.lock(); words[p.it, default: Word()].kinds[k] = nowNs(); lock.unlock() }
}
