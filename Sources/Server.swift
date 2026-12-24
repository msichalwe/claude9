import AppKit

let c9Version = "0.13.0"

var socketPath: String {
    if let p = testSwitch("CLAUDE9_SOCKET"), !p.isEmpty { return p }
    return supportDir().appendingPathComponent("mcp.sock").path
}

/// nil when the path does not fit in a socket address (it would be cut short and name another file).
private func makeAddr(_ path: String) -> sockaddr_un? {
    var addr = sockaddr_un()
    let cap = MemoryLayout.size(ofValue: addr.sun_path)         // 104 on macOS
    guard path.utf8.count < cap else { return nil }
    addr.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutablePointer(to: &addr.sun_path) { p in
        p.withMemoryRebound(to: CChar.self, capacity: cap) { _ = strlcpy($0, path, cap) }
    }
    return addr
}

private func tune(_ fd: Int32, accepted: Bool = false) {
    var on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    // A whole `see` reply fits in the buffer, so it goes out in one write.
    var size: Int32 = 262_144
    setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &size, socklen_t(MemoryLayout<Int32>.size))
    setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &size, socklen_t(MemoryLayout<Int32>.size))
    if accepted {
        // A client that stops reading must not hold up Claude9: after this long the connection is dropped.
        var tv = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }
}

func connectSocket() -> Int32? {
    guard var addr = makeAddr(socketPath) else { return nil }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    let r = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    if r != 0 { close(fd); return nil }
    tune(fd)
    return fd
}

@discardableResult
private func writeAll(_ fd: Int32, _ data: Data) -> Bool {
    data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) -> Bool in
        var off = 0
        while off < buf.count {
            let n = write(fd, buf.baseAddress! + off, buf.count - off)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { return false }
            off += n
        }
        return true
    }
}

/// Writes several pieces as one stream without joining them first.
@discardableResult
private func writeAll(_ fd: Int32, _ parts: [UnsafeRawBufferPointer]) -> Bool {
    var iov = parts.compactMap { p in p.baseAddress.map { iovec(iov_base: UnsafeMutableRawPointer(mutating: $0), iov_len: p.count) } }
    var i = 0
    while i < iov.count {
        let n = iov.withUnsafeBufferPointer { writev(fd, $0.baseAddress! + i, Int32($0.count - i)) }
        if n < 0 && errno == EINTR { continue }
        if n < 0 || (n == 0 && iov[i].iov_len > 0) { return false }
        var left = n
        while i < iov.count, left >= iov[i].iov_len { left -= iov[i].iov_len; i += 1 }
        if left > 0 { iov[i].iov_base += left; iov[i].iov_len -= left }
    }
    return true
}

/// Reads newline-delimited messages from fd and calls handler for each line.
private func readLines(_ fd: Int32, _ handler: (Data) -> Void) {
    var buf = Data()
    var chunk = [UInt8](repeating: 0, count: 65536)
    while true {
        let n = read(fd, &chunk, chunk.count)
        if n < 0 && errno == EINTR { continue }
        if n <= 0 { return }
        buf.append(chunk, count: n)
        while let nl = buf.firstIndex(of: 0x0A) {
            let line = buf.subdata(in: buf.startIndex..<nl)
            buf.removeSubrange(buf.startIndex...nl)
            if !line.isEmpty { handler(line) }
        }
        if buf.count > 16_000_000 { return }        // no line is this long: not an MCP client
    }
}

/// The inside of a JSON string for `s`.
func jsonEscaped(_ s: String) -> String { String(decoding: jsonEscapedBytes(s), as: UTF8.self) }
func jsonEscapedBytes(_ s: String) -> [UInt8] {
    var out = [UInt8]()
    out.reserveCapacity(s.utf8.count + 16)
    for b in s.utf8 {
        switch b {
        case 0x22: out.append(0x5C); out.append(0x22)
        case 0x5C: out.append(0x5C); out.append(0x5C)
        case 0x0A: out.append(0x5C); out.append(0x6E)
        case 0x0D: out.append(0x5C); out.append(0x72)
        case 0x09: out.append(0x5C); out.append(0x74)
        case 0..<0x20:
            let hex: [UInt8] = Array("0123456789abcdef".utf8)
            out.append(contentsOf: [0x5C, 0x75, 0x30, 0x30, hex[Int(b >> 4)], hex[Int(b & 15)]])
        default: out.append(b)
        }
    }
    return out
}

// MARK: - connections

/// Where the pixels of a picture are on the screen (points, from the top left).
struct ShotMap { let origin: CGPoint; let scale, width, height: Double }

/// One connected MCP client. Each keeps its own selected app and its own place in the event feed.
final class Conn {
    let fd: Int32
    let id: Int
    private let writeLock = NSLock()
    private let stateLock = NSLock()
    private let queue: DispatchQueue          // one client's actions run in the order they were sent
    private var pending = 0
    private var _closed = false
    private var _target: pid_t = 0
    private var _targetApp: NSRunningApplication?
    private var _targetName = ""
    private var _shot: ShotMap?
    private var given: [Int: Node] = [:]
    private var _lastShotWasDisplay = false
    private var _facing: pid_t = 0
    private var _cursor = 0
    private var _listener = false
    private var _role = "", _aside = false, _greeted = false, _client: String?
    private var _line: [Peer.Proc]?, _program: Program?, _cards: Set<String> = []
    private var cancelledIds = Set<String>()
    /// The window lists this client was given, newest first (with a query: only the ids in the lines it got).
    private var shown: [(list: Snapshot, ids: Set<Int>?)] = []

    init(fd: Int32, id: Int) {
        self.fd = fd; self.id = id
        queue = DispatchQueue(label: "claude9.conn.\(id)", qos: .userInteractive)
    }

    private func locked<T>(_ body: () -> T) -> T { stateLock.lock(); defer { stateLock.unlock() }; return body() }

    /// The app that was in front when Claude was last told what is on the screen. 0: not known.
    var facing: pid_t { get { locked { _facing } } set { locked { _facing = newValue } } }
    /// The pauses that this Claude knows of (Hold.uses): it has seen the screen since the last one.
    var knows: Int { get { locked { _knows } } set { locked { _knows = newValue } } }
    private var _knows = Hold.uses
    /// The turn of Claude in which it has handed something to the person last. Only used on this connection's own queue.
    var handedIn = 0
    /// The app this client is working in (0: whichever app is in front).
    var target: pid_t { locked { _target } }
    var targetName: String { locked { _targetName } }
    var targetBundle: String { locked { _targetApp?.bundleIdentifier ?? "" } }
    /// False once the selected app has quit. The selection is kept, so the next step is refused instead of
    /// landing in whatever app is in front.
    var targetAlive: Bool {
        let (pid, app) = locked { (_target, _targetApp) }
        if pid == 0 { return true }
        if app?.isTerminated ?? false { return false }
        return !(kill(pid, 0) != 0 && errno == ESRCH)
    }
    /// nil: follow the front app.
    func select(_ app: NSRunningApplication?, _ name: String) {
        locked { _target = app?.processIdentifier ?? 0; _targetApp = app; _targetName = app == nil ? "" : name }
    }

    /// The connection whose call is carried out on this thread: what is read there has been read by its Claude.
    static var calling: Conn? { Thread.current.threadDictionary["claude9.conn"] as? Conn }
    func during<T>(_ f: () -> T) -> T {
        let d = Thread.current.threadDictionary, before = d["claude9.conn"]
        d["claude9.conn"] = self
        defer { d["claude9.conn"] = before }
        return f()
    }
    private var _reads: [String: UInt64] = [:], _lastRead: (pid: pid_t, at: UInt64) = (0, 0)
    /// It has been shown something of this app. When the person keeps Claude9 out of it later, that decides who has to forget it.
    func read(_ bundle: String) {
        if bundle.isEmpty || KeptOut.has(bundle) { return }
        locked { _reads[bundle] = nowNs() }
        if mine { Conns.agentRead(bundle) }
    }
    func read(of pid: pid_t) {
        if locked({ let same = _lastRead.pid == pid && msSince(_lastRead.at) < 500; if !same { _lastRead = (pid, nowNs()) }; return same }) { return }
        read(bundleId(pid))
    }
    func reads(since: UInt64) -> Set<String> { locked { Set(_reads.filter { $0.value >= since }.keys) } }

    func didShow(_ s: Snapshot, ids: Set<Int>? = nil) {
        read(of: s.pid)
        locked {
            if ids == nil, let last = shown.first, last.list === s, last.ids == nil { return }
            shown.insert((s, ids), at: 0)
            if shown.count > 8 { shown.removeLast() }
            if given.count > 30_000 { given.removeAll() }
            for n in s.nodes where ids?.contains(n.id) ?? true { given[n.id] = n }
        }
    }
    /// What an id stood for when this client was last shown it, however long ago. nil: it never was.
    func shownNode(_ id: Int) -> Node? { locked { given[id] } }
    func didShow(_ n: Node) { locked { given[n.id] = n } }
    /// The last whole list of an app's window this client was given.
    func lastList(of pid: pid_t) -> Snapshot? { locked { shown.first { $0.list.pid == pid && $0.ids == nil }?.list } }
    /// The last picture this client was given.
    var shot: ShotMap? { get { locked { _shot } } set { locked { _shot = newValue } } }
    /// The last picture this client took was of the whole display, not of the selected app's window.
    var lastShotWasDisplay: Bool { get { locked { _lastShotWasDisplay } } set { locked { _lastShotWasDisplay = newValue } } }
    var eventCursor: Int { get { locked { _cursor } } set { locked { _cursor = newValue } } }
    var isListener: Bool { get { locked { _listener } } set { locked { _listener = newValue } } }
    /// "agent": it has the tools of Claude9's own Claude. That it is that Claude says only `mine`.
    var role: String { locked { _role } }
    /// Claude9's own Claude, for what the person types; not a run from a terminal (`Claude9 --ask`), and not a program that only says so.
    var mine: Bool { locked { _role == "agent" && !_aside } }
    /// It says who it is. That counts once, before the first thing it asks for, and both parts at the same moment: a program
    /// that greets again and again is never in between.
    func greet(role: String, aside: Bool) -> Bool {
        locked { if _greeted { return false }; _greeted = true; _role = role; _aside = aside; return true }
    }
    /// It has begun to work here: from now on it is who it is.
    func settled() { locked { _greeted = true } }
    /// What it calls itself. The first word counts.
    var client: String { get { locked { _client ?? "" } } set { locked { if _client == nil { _client = newValue } } } }
    /// Who is at the other end, and who has started that. Looked at once.
    var line: [Peer.Proc] {
        if let l = locked({ _line }) { return l }
        let l = Peer.line(fd)
        return locked { if _line == nil { _line = l }; return _line! }
    }
    /// The program that has connected Claude9. nil: Claude9's own Claude.
    var program: Program? {
        if mine { return nil }
        if let p = locked({ _program }) { return p }
        let p = Program(line, says: client, id: id)
        return locked { if _program == nil { _program = p }; return _program! }
    }
    /// The cards another program has put on the screen.
    var cards: Set<String> { get { locked { _cards } } set { locked { _cards = newValue } } }
    var closed: Bool { locked { _closed } }
    var idle: Bool { locked { pending == 0 } }

    func cancel(_ key: String) { locked { if cancelledIds.count > 256 { cancelledIds.removeAll() }; cancelledIds.insert(key) } }
    func isCancelled(_ key: String) -> Bool { locked { cancelledIds.contains(key) } }
    func clearCancel(_ key: String) { locked { _ = cancelledIds.remove(key) } }

    func enqueue(_ work: @escaping () -> Void) {
        locked { pending += 1 }
        queue.async { work(); self.locked { self.pending -= 1 } }
    }

    /// False when the data did not go out: the client is gone, or it stopped reading.
    @discardableResult
    func send(_ data: Data) -> Bool {
        writeLock.lock(); defer { writeLock.unlock() }
        if closed { return false }
        if writeAll(fd, data) { return true }
        locked { _closed = true }
        Darwin.shutdown(fd, SHUT_RDWR)          // ends this connection's reader, which closes it
        return false
    }

    /// Three pieces that make one message. The middle one (a whole control list) is sent from where it is kept.
    func send(_ head: String, _ body: [UInt8], _ tail: String) -> Bool {
        writeLock.lock(); defer { writeLock.unlock() }
        if closed { return false }
        var head = head, tail = tail
        let ok = head.withUTF8 { h in
            body.withUnsafeBytes { b in
                tail.withUTF8 { t in writeAll(fd, [UnsafeRawBufferPointer(h), b, UnsafeRawBufferPointer(t)]) }
            }
        }
        if ok { return true }
        locked { _closed = true }
        Darwin.shutdown(fd, SHUT_RDWR)
        return false
    }

    @discardableResult
    func send(json obj: [String: Any]) -> Bool {
        guard var d = try? JSONSerialization.data(withJSONObject: obj) else { return false }
        d.append(0x0A)
        return send(d)
    }

    func shutdown() {
        writeLock.lock(); defer { writeLock.unlock() }
        locked { _closed = true }
        close(fd)
    }
}

enum Conns {
    private static let lock = NSLock()
    private static var all: [Int: Conn] = [:]

    static func add(_ c: Conn) { lock.lock(); all[c.id] = c; lock.unlock() }
    static func remove(_ c: Conn) { lock.lock(); all.removeValue(forKey: c.id); lock.unlock() }
    static var count: Int { lock.lock(); defer { lock.unlock() }; return all.count }
    private static var listeners: [Conn] { lock.lock(); defer { lock.unlock() }; return all.values.filter { $0.isListener && !$0.closed } }
    /// Claude9's own Claude, when it is connected.
    static var agent: Conn? { lock.lock(); defer { lock.unlock() }; return all.values.filter { $0.mine && !$0.closed }.max { $0.id < $1.id } }
    /// The other programs that are connected, each of them once.
    static var programs: [Program] {
        lock.lock(); let l = all.values.filter { !$0.closed && !$0.mine }.sorted { $0.id < $1.id }; lock.unlock()
        var seen = Set<Peer.Proc>()
        return l.compactMap(\.program).filter { seen.insert($0.it).inserted }
    }
    /// A client that has called `listen` at least once is still connected.
    static var hasListener: Bool { listeners.contains(where: TheirOwn.open) }
    /// What the person types may go to this one.
    static func takes(_ id: Int) -> Bool { listeners.contains { $0.id == id && TheirOwn.open($0) } }
    /// This one takes answers: it is connected and calls `listen`.
    static func listens(_ id: Int) -> Bool { listeners.contains { $0.id == id } }
    private static var byAgent: [String: UInt64] = [:]
    fileprivate static func agentRead(_ bundle: String) { lock.lock(); byAgent[bundle] = nowNs(); lock.unlock() }
    /// What Claude9's own Claude has been shown since then, also through a connection that has ended.
    static func agentReads(since t: UInt64) -> Set<String> { lock.lock(); defer { lock.unlock() }; return Set(byAgent.filter { $0.value >= t }.keys) }
    /// Programs that have read one of these apps and have a memory of their own. Claude9's own Claude is not among them.
    static func readers(of ids: [String]) -> [String] {
        lock.lock(); let l = all.values.filter { !$0.mine && !$0.closed }; lock.unlock()
        let names = l.filter { !$0.reads(since: 0).isDisjoint(with: ids) }.map { $0.isListener ? "The Claude session in your other window" : $0.client.isEmpty ? "Another connected program" : "The connected program “\(clean($0.client, 40))”" }
        return Array(Set(names)).sorted()
    }

    /// Sends a Claude Code channel event to the clients that take typed commands. Clients that did not
    /// enable channels ignore it. Sent from a background queue: a client that is slow to read never holds up the caller.
    static func pushChannel(_ text: String) {
        let targets = listeners.filter(TheirOwn.open)
        guard !targets.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            for c in targets {
                c.send(json: ["jsonrpc": "2.0", "method": "notifications/claude/channel",
                              "params": ["content": text, "meta": ["source_kind": "command_bar"]]])
            }
        }
    }
}

// MARK: - MCP (JSON-RPC 2.0, newline-delimited)

private let serverInstructions = """
Claude9 operates this Mac for the user. By default the tools work in the background: the user's pointer does not move, \
their front app stays in front, and they keep working while you act. A client that takes the user's typed commands with \
`listen` works in front of them instead, with the real pointer and keyboard (foreground: false goes back to the background). Name the app to work in with `app`; it stays selected \
for later calls. Read with `see` (Accessibility text, fast, cached); use `screenshot` only when see does not show what you need. \
Target controls by id or label; ids come from `see`, so read again after the window changes. Put steps you can predict into \
one `batch`. After an action use `wait` instead of sleeping. `events` tells you what the user and the screen have been doing \
since you last asked. To take commands the user types into the Claude9 bar (⌃Space), call `listen` in a loop and reply with \
`say`. Otherwise pass foreground: true when a result says the background route did not work, or when the user wants to watch. If a tool says the emergency stop is \
engaged, the screen is locked, or the user did not approve an action, stop and tell the user; never look for another route. \
While the Mac's screen is locked Claude9 neither reads nor acts (macOS hides app contents then); `events` reports the unlock. \
Never type passwords or payment details.
"""

/// The protocol revisions this server implements. A client that asks for another one is offered the newest of these.
private let supportedProtocols: Set<String> = ["2024-11-05", "2025-06-18"]

private func idJSON(_ id: Any) -> String {
    if let s = id as? String { return "\"" + jsonEscaped(s) + "\"" }
    if let n = id as? NSNumber { return CFNumberIsFloatType(n) ? "\(n.doubleValue)" : "\(n.int64Value)" }
    return "null"
}

private func sendToolResult(_ c: Conn, id: Any, _ r: ToolResult, ms: Double) -> Bool {
    var s = "{\"jsonrpc\":\"2.0\",\"id\":" + idJSON(id) + ",\"result\":{\"content\":[{\"type\":\"text\",\"text\":\""
    s += jsonEscaped(r.text)
    var end = "\"}"
    if let img = r.image { end += ",{\"type\":\"image\",\"data\":\"" + img + "\",\"mimeType\":\"image/jpeg\"}" }
    end += "],\"isError\":" + (r.isError ? "true" : "false") + ",\"_meta\":{\"claude9/ms\":" + String(format: "%.4f", ms) + "}}}\n"
    if let list = r.escapedTail { return c.send(s, list, end) }       // escaped once, when the screen was read
    return c.send(Data((s + end).utf8))
}

private func runCall(_ c: Conn, id: Any, key: String, name: String, args: [String: Any], call: String = "") {
    // Cancelled, or the client left, before it started: nothing is done for a client that is not there.
    if c.isCancelled(key) || c.closed { c.clearCancel(key); return }
    let t0 = nowNs()
    let own = c.mine            // its steps end when the person types something new
    let r = c.during { callTool(name, args, Ctx(conn: c, cancelled: { c.isCancelled(key) || c.closed || (own && AgentHub.shared.interrupted) }, call: call)) }
    let cancelled = c.isCancelled(key)
    c.clearCancel(key)
    // The client is no longer waiting for this reply, or it could not be handed over.
    if cancelled || c.closed { r.undelivered?(); return }
    if !sendToolResult(c, id: id, r, ms: msSince(t0)) { r.undelivered?() }
}

private func rpcError(_ c: Conn, _ id: Any, _ code: Int, _ message: String) {
    c.send(json: ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
}

private func handleLine(_ c: Conn, _ line: Data) {
    guard let any = try? JSONSerialization.jsonObject(with: line, options: [.fragmentsAllowed]) else {
        rpcError(c, NSNull(), -32700, "Parse error")
        return
    }
    guard let msg = any as? [String: Any] else {
        rpcError(c, NSNull(), -32600, "Invalid Request: one JSON-RPC object per line (batches are not supported)")
        return
    }
    guard let method = msg["method"] as? String else {
        if msg["result"] != nil || msg["error"] != nil { return }              // a response: nothing to do
        if let id = msg["id"], !(id is NSNull) { rpcError(c, id, -32600, "Invalid Request: no method") }
        return
    }
    let params = msg["params"] as? [String: Any] ?? [:]
    guard let id = msg["id"], !(id is NSNull) else {                            // a notification
        switch method {
        case "notifications/cancelled": if let rid = params["requestId"] { c.cancel("\(rid)") }
        case "claude9/hello":
            // Any program can say that it is Claude9's own Claude. It is that only when that Claude has started it; otherwise it
            // may work, but nothing the person has allowed their own Claude counts for it.
            let role = params["role"] as? String ?? ""
            guard c.greet(role: role, aside: flag(params["aside"]) || role == "agent" && !Peer.own(c.line)) else { return }
            // It may connect only after its first command has gone out: the ids in that command are known to it.
            if c.mine, let s = Now.last { c.didShow(s) }
        default: break
        }
        return
    }
    switch method {
    case "initialize":
        c.client = (params["clientInfo"] as? [String: Any])?["name"] as? String ?? ""
        c.eventCursor = max(0, Journal.shared.cursor - 10)      // the first `events` call shows a little history
        let asked = params["protocolVersion"] as? String ?? ""
        c.send(json: ["jsonrpc": "2.0", "id": id, "result": [
            "protocolVersion": supportedProtocols.contains(asked) ? asked : "2025-06-18",
            "capabilities": ["tools": [String: Any](), "experimental": ["claude/channel": [String: Any]()]],
            "serverInfo": ["name": "claude9", "version": c9Version],
            "instructions": c.role == "agent" ? "" : serverInstructions]])
    case "ping":
        c.send(Data(("{\"jsonrpc\":\"2.0\",\"id\":" + idJSON(id) + ",\"result\":{}}\n").utf8))
    case "tools/list":
        // Claude9's own Claude has a few tools of its own, made for speed.
        c.send(Data(("{\"jsonrpc\":\"2.0\",\"id\":" + idJSON(id) + ",\"result\":{\"tools\":" + ToolText.json(c.role == "agent" ? Steps.tools + Parts.tools : toolDefs) + "}}\n").utf8))
    case "tools/call":
        guard let name = params["name"] as? String, !name.isEmpty else { rpcError(c, id, -32602, "Invalid params: tools/call needs name"); return }
        guard params["arguments"] == nil || params["arguments"] is NSNull || params["arguments"] is [String: Any] else {
            rpcError(c, id, -32602, "Invalid params: arguments must be an object"); return
        }
        let args = params["arguments"] as? [String: Any] ?? [:]
        let key = "\(id)"
        c.settled()
        let longPoll = name == "listen" || (name == "say" && flag(args["then_listen"])) || (name == "events" && (num(args["wait_ms"]) ?? 0) > 0)
        if longPoll {
            // Waits for the user: must not hold up this client's other calls.
            Thread.detachNewThread { runCall(c, id: id, key: key, name: name, args: args) }
        } else if (name == "see" || name == "status") && c.idle && c.role != "agent" {
            runCall(c, id: id, key: key, name: name, args: args)        // nothing queued: answer on this thread
        } else {
            let call = c.role == "agent" ? (params["_meta"] as? [String: Any])?["claudecode/toolUseId"] as? String ?? "" : ""
            if name == "do", !call.isEmpty { Round.arrived(call, try? Steps.list(args)) }
            c.enqueue { runCall(c, id: id, key: key, name: name, args: args, call: call) }
        }
    default:
        rpcError(c, id, -32601, "Method not found: \(method)")
    }
}

/// The list of tools as text, its fields always in the same order. Claude fills them in the order in which it has read them,
/// and a card can only be shown while Claude writes it when its id and title come before its rows. (Words that are the same
/// every time are also the ones that Claude's servers can keep ready.)
enum ToolText {
    private static let order: [String: Int] = {
        let l = ["name", "title", "type", "description", "enum", "anyOf", "items", "inputSchema", "annotations", "additionalProperties", "properties", "required"]
        return Dictionary(uniqueKeysWithValues: l.enumerated().map { ($1, $0) })
    }()
    private static let fields: [String: Int] = {
        // A card: what it is, then what stands around it, then what fills it. A step: in the order of the description of `do`.
        let l = ["say", "look", "kind", "id", "title", "symbol", "near", "seconds", "footer", "subtitle", "source", "columns", "head", "mark", "note", "ask", "topic", "site", "unit", "style", "labels",
                 "rows", "facts", "steps", "values", "series", "pictures", "picture", "caption", "text", "question", "answers", "progress", "detail", "in_seconds",
                 "app", "open", "click", "label", "x", "y", "double", "right", "type", "into", "enter", "replace", "key", "times", "menu", "scroll", "pages", "at", "drag", "to", "read", "from", "wait", "gone",
                 "mac", "widget", "with", "close", "card", "yours", "until", "next", "plan", "do", "name", "task", "when", "every", "in", "back", "file", "missed", "how", "later", "drop", "watch", "who", "web", "below", "above", "sheet"]
        return Dictionary(uniqueKeysWithValues: l.enumerated().map { ($1, $0) })
    }()

    static func json(_ v: Any, inFields: Bool = false, needed: [String] = []) -> String {
        if let d = v as? [String: Any] {
            let rank = inFields ? fields : order
            // (The sentence that closes a card is written after its rows.)
            func place(_ k: String) -> (Int, Int, String) { (inFields && needed.contains(k) ? 0 : 1, k == "say" && d["rows"] != nil ? 998 : rank[k] ?? 999, k) }
            return "{" + d.keys.sorted { place($0) < place($1) }.map { k in
                leaf(k) + ":" + json(d[k]!, inFields: !inFields && k == "properties", needed: k == "properties" ? d["required"] as? [String] ?? [] : [])
            }.joined(separator: ",") + "}"
        }
        if let a = v as? [Any] { return "[" + a.map { json($0) }.joined(separator: ",") + "]" }
        return leaf(v)
    }
    private static func leaf(_ v: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }
}

/// Listens on a user-only Unix socket. The app owns the macOS permissions; MCP clients reach it through `Claude9 --mcp`.
/// False when the socket could not be opened.
@discardableResult
func startServer() -> Bool {
    let path = socketPath
    guard var addr = makeAddr(path) else {
        NSLog("Claude9: the socket path is too long (\(path.utf8.count) bytes, at most 103): \(path)")
        return false
    }
    // One Claude9 per socket: a second copy must not take the socket away from the first. The lock is held
    // for as long as this process lives.
    let lockFd = open(path + ".lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    if lockFd >= 0, flock(lockFd, LOCK_EX | LOCK_NB) != 0 {
        NSLog("Claude9: another Claude9 is already serving \(path)")
        exit(1)
    }
    if let other = connectSocket() {
        close(other)
        NSLog("Claude9: another Claude9 is already serving \(path)")
        exit(1)
    }
    unlink(path)
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { NSLog("Claude9: cannot create a socket: \(String(cString: strerror(errno)))"); return false }
    _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    let oldMask = umask(0o077)                  // the socket is never open to other users, not even for a moment
    let r = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    let bindErr = errno
    umask(oldMask)
    guard r == 0 else { NSLog("Claude9: cannot bind \(path): \(String(cString: strerror(bindErr)))"); close(fd); return false }
    chmod(path, 0o600)
    guard listen(fd, 16) == 0 else { NSLog("Claude9: cannot listen on \(path): \(String(cString: strerror(errno)))"); close(fd); return false }
    Thread.detachNewThread {
        var next = 1
        while true {
            let cfd = accept(fd, nil, nil)
            if cfd < 0 { usleep(10_000); continue }
            var uid: uid_t = 0, gid: gid_t = 0
            if getpeereid(cfd, &uid, &gid) != 0 || uid != getuid() { close(cfd); continue }   // same user only
            _ = fcntl(cfd, F_SETFD, FD_CLOEXEC)
            tune(cfd, accepted: true)
            let c = Conn(fd: cfd, id: next)
            next += 1
            Conns.add(c)
            Thread.detachNewThread {
                readLines(cfd) { handleLine(c, $0) }
                Conns.remove(c)
                c.shutdown()
                AgentHub.shared.connectionEnded(c.id)
            }
        }
    }
    return true
}

// MARK: - stdio proxy (`Claude9 --mcp`)

func runProxy(agent: Bool, aside: Bool) -> Never {
    signal(SIGPIPE, SIG_IGN)
    var fd = connectSocket()
    // Start the app (it holds the Accessibility permission), then retry. Not for a test socket: whoever
    // set it starts the app that listens there.
    if fd == nil, (testSwitch("CLAUDE9_SOCKET") ?? "").isEmpty {
        let exe = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
        let bundle = exe.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        if bundle.pathExtension == "app" {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            p.arguments = ["-g", bundle.path]
            if (try? p.run()) != nil { p.waitUntilExit() }
        }
        for _ in 0..<50 where fd == nil { usleep(100_000); fd = connectSocket() }
    }
    guard let sock = fd else {
        readLines(0) { line in
            guard let msg = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let id = msg["id"], !(id is NSNull) else { return }
            let err: [String: Any] = ["jsonrpc": "2.0", "id": id, "error": ["code": -32000, "message": "Claude9.app is not running. Open Claude9.app and try again."]]
            if var d = try? JSONSerialization.data(withJSONObject: err) { d.append(0x0A); writeAll(1, d) }
        }
        exit(1)
    }
    if agent {
        let hello = "{\"jsonrpc\":\"2.0\",\"method\":\"claude9/hello\",\"params\":{\"role\":\"agent\",\"aside\":\(aside ? "true" : "false")}}\n"
        writeAll(sock, Data(hello.utf8))
    }
    Thread.detachNewThread {
        var chunk = [UInt8](repeating: 0, count: 262_144)
        while true {
            let n = read(sock, &chunk, chunk.count)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { exit(0) }
            if !chunk.withUnsafeBytes({ writeAll(1, [UnsafeRawBufferPointer(rebasing: $0[..<n])]) }) { exit(0) }
        }
    }
    var chunk = [UInt8](repeating: 0, count: 65536)
    while true {
        let n = read(0, &chunk, chunk.count)
        if n < 0 && errno == EINTR { continue }
        if n <= 0 { exit(0) }
        if !chunk.withUnsafeBytes({ writeAll(sock, [UnsafeRawBufferPointer(rebasing: $0[..<n])]) }) { exit(0) }
    }
}
