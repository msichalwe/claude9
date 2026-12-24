import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ScreenCaptureKit

struct ToolResult {
    var text: String
    var isError = false
    var image: String? = nil
    /// Of a command that Claude9 carries out by itself: what is worth telling the person.
    var said: String? = nil
    /// Text that follows `text`, already escaped for JSON (the control list is escaped once, when it is read).
    var escapedTail: [UInt8]? = nil
    var plainTail: String? = nil
    /// Called when the reply could not be handed to the client (it cancelled the request, or it is gone).
    var undelivered: (() -> Void)? = nil
    var full: String { plainTail.map { text + $0 } ?? text }
}

func num(_ v: Any?) -> Double? {
    guard let d = (v as? NSNumber)?.doubleValue, d.isFinite else { return nil }
    return d
}
/// A whole number from a JSON value. Numbers too large to be one are cut to ±1e15, never trapped on.
func int(_ v: Any?) -> Int? { num(v).map { Int(min(max($0, -1e15), 1e15)) } }
func flag(_ v: Any?) -> Bool { (v as? NSNumber)?.boolValue ?? false }

/// What a tool call knows about its caller.
struct Ctx {
    let conn: Conn
    let cancelled: () -> Bool
    var call = ""                               // Claude Code's own id for the call
}

// MARK: - tool list

private func prop(_ type: String, _ desc: String) -> [String: Any] { ["type": type, "description": desc] }
private func tool(_ name: String, _ desc: String, _ props: [String: Any], required: [String] = [], readOnly: Bool = false) -> [String: Any] {
    ["name": name, "description": desc,
     "inputSchema": ["type": "object", "properties": props, "required": required],
     "annotations": ["readOnlyHint": readOnly]]
}
private let appProp = prop("string", "App to work in: name or bundle id. It stays selected for later calls; \"frontmost\" goes back to following the front app. Default: the app selected earlier, else the frontmost app.")
private let fgProp = prop("boolean", "Bring the app to the front and use the real pointer and keyboard. Only when a result says the background route did not work.")
private let targetProps: [String: Any] = [
    "id": prop("integer", "Control id from see."),
    "label": prop("string", "Find the control by its visible name instead of id: the exact name first, then whole words in a longer name. When several different controls match, nothing is done and they are listed with their ids."),
    "role": prop("string", "With label: restrict to a role, e.g. Button, TextField, MenuItem."),
    "x": prop("number", "Screen x in points (top-left origin). Use with y when the control has no id. With an app selected the point is taken inside that app; otherwise it means whatever is on screen there."),
    "y": prop("number", "Screen y in points."),
    "app": appProp,
    "foreground": fgProp,
    "expect_app": prop("string", "Safety check: do nothing unless the target app's name contains this."),
]
private func withTarget(_ extra: [String: Any]) -> [String: Any] { targetProps.merging(extra) { a, _ in a } }

let toolDefs: [[String: Any]] = [
    tool("see", "Read the controls of an app's window through macOS Accessibility: fast, text only, no screenshot, and it works while the app is in the background. Each line: id Role \"label\" =\"value\" [x,y WxH]. Ids stay the same for the same control across calls. Only what is on screen is listed (scroll to reach the rest). Served from a warm cache when nothing changed. Password fields are never read.", [
        "app": appProp,
        "scope": ["type": "string", "enum": ["window", "app", "menubar", "page"], "description": "window (default), app (all windows and menus), menubar, or page: all that is written on the page or in the document, also what is scrolled away, as plain text (with query only the lines with those words; from goes on at that character)."],
        "from": prop("integer", "With scope page: the character to go on from."),
        "query": prop("string", "Only return lines containing this text (case-insensitive)."),
        "fresh": prop("boolean", "Bypass the cache and re-read now."),
        "max_nodes": prop("integer", "Cap on returned controls (default 1500, max 20000)."),
    ], readOnly: true),
    tool("click", "Click a control (by id or label) or a screen point. Works in the background: the user's pointer does not move and the app stays where it is. Uses the control's own Accessibility action when it has one, otherwise a click delivered to that app only. A click that would land on something else (the control is covered or scrolled away) is refused. Clicks on send/delete/pay controls ask the user first.", withTarget([
        "button": ["type": "string", "enum": ["left", "right"]],
        "count": prop("integer", "2 for double-click."),
        "mouse": prop("boolean", "Skip the Accessibility action and deliver pointer events at the control's position."),
    ])),
    tool("type", "Type text into a text control (id or label), or into the control that has the keyboard focus in the target app. Works in the background. Without replace the text is added at the cursor (at the end, when Claude9 itself puts the cursor in the field). Never types into password fields, and refuses when the app does not answer where the keyboard focus is.", withTarget([
        "text": prop("string", "Text to type (plain text: no control characters). In a single-line field a newline presses Return."),
        "replace": prop("boolean", "Replace the control's whole value instead of adding to it."),
        "enter": prop("boolean", "Press Return afterwards."),
    ]), required: ["text"]),
    tool("key", "Press a key or shortcut in the target app, e.g. cmd+s, return, tab, escape, shift+left, f5. Delivered to that app only, except with foreground: true, which is a real key press.", [
        "keys": prop("string", "Key combo."),
        "repeat": prop("integer", "Times to press (default 1, max 100)."),
        "app": appProp,
        "foreground": fgProp,
        "expect_app": prop("string", "Safety check: do nothing unless the target app's name contains this."),
    ], required: ["keys"]),
    tool("scroll", "Scroll a list, page or text view: at a control or point, or the main scrolling area of the target app's window. Works in the background.", withTarget([
        "direction": ["type": "string", "enum": ["up", "down", "left", "right"]],
        "amount": prop("integer", "Lines to scroll (default 5; a line is 40 points)."),
        "pages": prop("number", "Scroll by this many screenfuls instead, e.g. 1 or 0.5 (a screenful is nine tenths of what is visible)."),
    ]), required: ["direction"]),
    tool("wait", "Wait for the target app's window to change after the last action, for text to appear or disappear, or for a fixed time. Returns as soon as the condition holds. With user: hands a step to the person (paying, signing in, a code), watches the window and returns as soon as they are done.", [
        "text": prop("string", "Wait until a control whose name or value contains this text exists."),
        "gone": prop("string", "Wait until no control's name or value contains this text."),
        "ms": prop("integer", "Just sleep this long (max 30000)."),
        "timeout_ms": prop("integer", "Give up after this long (default 3000, max 30000; with user: default 120000, max 900000)."),
        "user": prop("string", "What the person does now, such as “Pay with your card”. They see it on a card. Give in text the words that will show when it has worked."),
        "app": appProp,
    ], readOnly: true),
    tool("screenshot", "Capture an image. With an app selected (or `app` given) it captures that app's window, even when other windows cover it; otherwise the main display. Use only when see does not show what you need (canvas, images, games). Password managers are left out of the picture.", [
        "app": appProp,
        "display": prop("boolean", "Capture the whole main display instead of one window."),
        "max_width": prop("integer", "Downscale to this width in pixels (default 1280)."),
    ], readOnly: true),
    tool("mac", "Something macOS does directly, in milliseconds and without the screen: files, windows, sound, display, network, battery, calendar, reminders, messages, music, a photo with the camera and more. action help lists all of them with their arguments.", [
        "action": prop("string", "Name of the action, or help."),
        "with": ["type": "object", "description": "Its arguments, e.g. {\"to\": 40}."],
    ], required: ["action"]),
    tool("open_app", "Open an installed app by name or bundle id (or reopen its window) without bringing it to the front, and select it as the app to work in.", [
        "name": prop("string", "App name or bundle id."),
        "front": prop("boolean", "Also bring it to the front."),
    ], required: ["name"]),
    tool("batch", "Run several steps in one call, in order; stops at the first failure. Use it whenever you can predict the next steps, e.g. click, type, key, wait, see.", [
        "steps": ["type": "array", "description": "Each step: {\"tool\": name, \"args\": {...}}. Up to 50; batch and listen cannot be nested. All steps are checked for form before the first one runs.",
                  "items": ["type": "object", "properties": ["tool": ["type": "string"], "args": ["type": "object"]], "required": ["tool"]]],
        "app": appProp,
        "foreground": prop("boolean", "Applies to every step that does not set it."),
    ], required: ["steps"]),
    tool("events", "What has been happening on the Mac since you last asked: the user switching apps, typing or going idle (timing only, never what they type), the screen being locked, windows changing, your own actions, confirmations and stops. Can wait for the next event.", [
        "wait_ms": prop("integer", "If there is nothing new, wait up to this long for an event (max 120000)."),
        "since": prop("integer", "Return events after this cursor (default: where your last call ended)."),
        "kinds": ["type": "array", "items": ["type": "string"], "description": "Only these kinds: app, window, user, act, ask, stop, say, agent."],
    ], readOnly: true),
    tool("listen", "Wait for the next command the user types into the Claude9 command bar (⌃Space). Call it in a loop to take commands live: do what the command says, report with say, then listen again.", [
        "wait_ms": prop("integer", "How long to wait (default 60000, max 600000)."),
    ], readOnly: true),
    tool("say", "Show a short message to the user in the Claude9 command bar, e.g. the result of a command.", [
        "text": prop("string", "The message."),
        "progress": prop("boolean", "You are still working on it and more follows (keeps the working state on). Leave it out for the result."),
        "then_listen": prop("boolean", "After showing it, wait for the user's next command (same as calling listen)."),
        "wait_ms": prop("integer", "With then_listen: how long to wait."),
    ], required: ["text"]),
    tool("status", "Claude9 state: permissions, emergency stop, screen lock, the selected app, what the user is doing, cache statistics.", [:], readOnly: true),
]

private let toolNames = Set(toolDefs.compactMap { $0["name"] as? String })
let actionLock = NSLock()
#if C9TEST
/// A copy that is being tested. All switches of the tests exist only in the build that is made for them (./build.sh test): set from
/// outside, in the app that people use, they would let any program answer for the person.
let testMode = ProcessInfo.processInfo.environment["CLAUDE9_TEST"] == "1"
func testSwitch(_ name: String) -> String? { ProcessInfo.processInfo.environment[name] }
#else
let testMode = false
func testSwitch(_ name: String) -> String? { nil }
#endif

func callTool(_ name: String, _ a: [String: Any], _ c: Ctx) -> ToolResult {
    Engine.shared.touch()
    return Caller.with(c.conn) {
        Ticker.from = c.conn.id == -1 ? .instant : Caller.now.program.map { .session(clean($0.short, 30)) } ?? .claude
        if c.conn.role == "agent", Steps.names.contains(name) { return Steps.call(name, a, c) }
        if c.conn.role == "agent", Parts.names.contains(name) { return Parts.call(name, a, c) }
        return runTool(name, a, c, inBatch: false)
    }
}

/// The type of every argument (and the words it can be), from the list above.
private let argTypes: [String: [String: (type: String, words: [String]?)]] = Dictionary(toolDefs.map { t in
    let props = (t["inputSchema"] as? [String: Any])?["properties"] as? [String: [String: Any]] ?? [:]
    return (t["name"] as? String ?? "", props.mapValues { ($0["type"] as? String ?? "", $0["enum"] as? [String]) })
}) { a, _ in a }

/// The arguments as the list above describes them. A flag or a number written as text ("true", "2") is taken for what it
/// says; anything else of the wrong type is refused by name, because the step would run without it. Null, and an empty text
/// where no text belongs, count as left out. Names a tool does not know, and x and y (they have an answer of their own), stay as they are.
private func checked(_ tool: String, _ given: [String: Any]) throws -> [String: Any] {
    guard let types = argTypes[tool] else { return given }
    var a = given
    for (k, v) in given {
        guard let t = types[k] else { continue }
        let s = (v as? String)?.trimmingCharacters(in: .whitespaces)
        if v is NSNull || s == "" && (t.type != "string" || t.words != nil) { a[k] = nil; continue }
        switch t.type {
        case "boolean":
            if v is NSNumber { continue }
            guard let yes = ["true": true, "false": false][s?.lowercased() ?? ""] else { throw C9Error("\(tool): \(k) must be true or false.") }
            a[k] = yes
        case "integer", "number":
            if v is NSNumber || k == "x" || k == "y" { continue }
            if let n = s.flatMap({ Int($0) }) { a[k] = n }
            else if let d = s.flatMap({ Double($0) }), d.isFinite { a[k] = d }
            else { throw C9Error("\(tool): \(k) must be a number.") }
        case "string":
            if let words = t.words {
                guard let w = s?.lowercased(), words.contains(w) else { throw C9Error("\(tool): \(k) must be \(words.joined(separator: " or ")), not “\(clean("\(v)", 30))”.") }
                a[k] = w
            } else if !(v is String), !(tool == "wait" && v is [Any] && given["user"] is String) {        // (waiting for the user takes several texts)
                // A whole number stands for its digits. A fraction does not: 1.50 has become 1.5 on the way here.
                guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), !CFNumberIsFloatType(n) else { throw C9Error("\(tool): \(k) must be text, in quotes.") }
                a[k] = n.stringValue
            }
        case "array":
            if k == "kinds", let s { a[k] = [s] }
            else if !(k == "kinds" ? v is [String] : v is [Any]) { throw C9Error("\(tool): \(k) must be a list\(k == "kinds" ? " of texts" : "").") }
        case "object":
            if v is [String: Any] { continue }
            guard let s, let o = (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] else { throw C9Error("\(tool): \(k) must be an object.") }
            a[k] = o            // it was written as text
        default: break
        }
    }
    return a
}

/// Of the several deeds of one step some have been done (a key that is pressed repeatedly, a text whose lines end with Return), or nobody can tell. (Under the turn.)
var partDone = false

func runTool(_ name: String, _ given: [String: Any], _ c: Ctx, inBatch: Bool) -> ToolResult {
    if uiEnabled { showStep(name, given, c) }
    do {
        let a = try checked(name, given)
        switch name {
        case "click", "type", "key", "scroll", "open_app", "drag":
            if name == "drag", c.conn.role != "agent" { throw C9Error("Unknown tool drag.") }
            try needAX(name)
            if Safety.shared.stopped { throw C9Error(stopText) }
            if ScreenLock.blocked { throw C9Error(ScreenLock.refusal) }
            try Hold.pass(c.cancelled)
            try takeTurn(c); defer { endTurn() }
            try stillAllowed(c)     // another call may have had the turn for a while
            if c.conn.knows != Hold.uses, name != "open_app" {
                c.conn.knows = Hold.uses
                throw C9Error("Not done: the user paused Claude and used the Mac themselves in between. In front is \(appName(Engine.shared.frontPid)) now, and the cursor may be somewhere else. Look again (see), then go on if the step still fits.")
            }
            actedSinceMark = false; partDone = false
            let began = nowNs()
            var worked = false
            defer { if uiEnabled { Island.did(worked) } }
            do {
                let text: String
                let hands = Hands.on(a, c)
                switch name {
                case "click": text = try hands ? Hands.click(a, c) : click(a, c)
                case "type": text = try hands ? Hands.type(a, c) : type(a, c)
                case "key": text = try hands ? Hands.key(a, c) : key(a, c)
                case "scroll": text = try hands ? Hands.scroll(a, c) : scroll(a, c)
                case "drag": text = try Hands.drag(a["from"] as? [String: Any] ?? [:], a["to"] as? [String: Any] ?? [:], c)
                default: text = try openApp(a, c)
                }
                worked = true
                return ToolResult(text: text)
            } catch let e as C9Error {
                if !partDone { Permit.shared.undone(since: began) }          // (the deed itself is the last thing of a step)
                guard actedSinceMark else { throw e }
                // It failed part-way: the log says so, and so does the answer, so the step is not blindly repeated.
                let line = "\(name) ended with an error after it may have acted: \(e.msg)"
                audit(line)
                Journal.shared.add("act", line)
                throw C9Error(e.msg + " (Part of this step may already have happened: check with see before trying again.)")
            }
        case "see":
            try needAX(name)
            if Safety.shared.stopped { throw C9Error(stopText) }
            if ScreenLock.blocked { throw C9Error(ScreenLock.unreadable) }
            c.conn.knows = Hold.uses
            return try see(a, c)
        case "wait": try needAX(name); return ToolResult(text: try wait(a, c))
        case "mac": try Hold.pass(c.cancelled); return try macAction(a["action"] as? String ?? "", a["with"] as? [String: Any] ?? [:], c)
        case "screenshot":
            if Safety.shared.stopped { throw C9Error(stopText) }
            if ScreenLock.blocked { throw C9Error(ScreenLock.unreadable) }
            return try screenshot(a, c)
        case "events": return ToolResult(text: events(a, c))
        case "listen":
            if inBatch { throw C9Error("listen cannot be a batch step.") }
            if c.conn.role == "agent" { throw C9Error("listen is not available in this run.") }
            return try listen(a, c)
        case "say":
            guard let text = a["text"] as? String, !text.isEmpty else { throw C9Error("say needs text.") }
            if c.conn.role == "agent" { return ToolResult(text: "Not needed: the text you write is already shown to the user.") }
            AgentHub.shared.say(text, conn: c.conn.id, progress: flag(a["progress"]), listens: c.conn.isListener || flag(a["then_listen"]), from: clean(c.conn.program?.short ?? "a program", 40))
            if flag(a["then_listen"]) && !inBatch { return try listen(a, c) }
            return ToolResult(text: uiEnabled ? "shown to the user" : "noted (no command bar in this mode)")
        case "status": return ToolResult(text: status(c))
        // Only in the build for tests, started with CLAUDE9_TEST=1. There is no hook that approves a confirmation, and none
        // that starts a program.
        case "_submit":         // stands in for a command typed into the bar
            guard testMode, let text = a["text"] as? String else { throw C9Error("Unknown tool \(name).") }
            AgentHub.shared.byHand = true
            AgentHub.shared.submit(text)
            return ToolResult(text: "submitted")
        case "_stop":           // stands in for the emergency stop key
            guard testMode else { throw C9Error("Unknown tool \(name).") }
            if a["on"] != nil, !flag(a["on"]) { DispatchQueue.main.sync { Safety.shared.resume() }; return ToolResult(text: "resumed") }
            Safety.shared.stop("test")
            return ToolResult(text: "stopped")
        case "_lock":           // stands in for the screen being locked
            guard testMode else { throw C9Error("Unknown tool \(name).") }
            ScreenLock.simulate(flag(a["on"]))
            return ToolResult(text: flag(a["on"]) ? "screen treated as locked" : "screen lock simulation off")
        case "_meant":          // what a message tells, and who has judged that; `person` and `claude`: what was said just before
            guard testMode else { throw C9Error("Unknown tool \(name).") }
            let t0 = nowNs(), v = Meant(a["text"] as? String ?? "", earlier: (a["person"] as? String).map { ($0, a["claude"] as? String ?? "") }).weigh()
            return ToolResult(text: "yes: \(v.yes.map { "\($0.key.rawValue)×\($0.value)" }.sorted().joined(separator: " ")) | no: \(v.no.map(\.rawValue).sorted().joined(separator: " ")) | by: \(v.by) | \(Int(msSince(t0))) ms")
        case "_permit":         // what a typed command allows and forbids by itself, going by the rules
            guard testMode, let text = a["text"] as? String else { throw C9Error("Unknown tool \(name).") }
            let k = Permit.kinds(in: text)
            return ToolResult(text: "yes: " + k.yes.map { "\($0.key.rawValue)×\($0.value)" }.sorted().joined(separator: " ") + " | no: " + k.no.map(\.rawValue).sorted().joined(separator: " "))
        case "_name":           // what pressing a button of that name would be taken for, and typing into a field of that name
            guard testMode, let text = a["text"] as? String else { throw C9Error("Unknown tool \(name).") }
            let k = labelRisk(text)?.kind           // (and at the end whether it is a post, or deletes for good)
            return ToolResult(text: "\(k?.whole.rawValue ?? "-") \(ClaudeApps.reserved(text, role: "AXButton") ? "theirs" : "-") \(fieldKind(text)) \(k.map { kindHere($0, text, bundle: "", asksBack: false).rawValue } ?? "-")")
        case "_welcome":        // the person has said yes to this program using their files and messages
            guard testMode else { throw C9Error("Unknown tool \(name).") }
            if let p = c.conn.program { Strangers.welcome(p) }
            return ToolResult(text: "welcome")
        case "_keep":           // the person keeps Claude9 out of an app, or lets it in again
            guard testMode else { throw C9Error("Unknown tool \(name).") }
            if let t = a["text"] as? String {
                switch KeptOut.read(t) { case .out(let l): return ToolResult(text: "out of \(KeptOut.names(l))"); case .back(let l): return ToolResult(text: "back into \(KeptOut.names(l))"); case nil: return ToolResult(text: "-") }
            }
            DispatchQueue.main.sync { KeptOut.set(a["id"] as? String ?? "", a["name"] as? String ?? "", out: a["out"] == nil || flag(a["out"])) }
            return ToolResult(text: "kept out of: " + KeptOut.list.map(\.name).joined(separator: ", "))
        case "_claude":         // an app of the tests that is treated as Claude's own
            guard testMode else { throw C9Error("Unknown tool \(name).") }
            if let l = a["label"] as? String { return ToolResult(text: ClaudeApps.reserved(l, role: a["role"] as? String ?? "AXButton") ? "the user's" : "free") }
            ClaudeApps.pretend = a["bundle"] as? String ?? ""
            return ToolResult(text: "taken for Claude's own app: \(ClaudeApps.pretend)")
        case "_guess":          // what a command would be taken to mean, without doing it
            guard testMode, let text = a["text"] as? String else { throw C9Error("Unknown tool \(name).") }
            return ToolResult(text: Local.shared.explain(text))
        case "_widget":         // tries one of the pet's widgets without showing it: what it says, how large it is
            guard testMode else { throw C9Error("Unknown tool \(name).") }
            return ToolResult(text: try widgetTest(a))
        case "_deliver":        // the files of a job that has ended, handed to the person
            guard testMode else { throw C9Error("Unknown tool \(name).") }
            let o = Results.deliver(Jobs.Job(id: Int(num(a["id"]) ?? 1), title: a["title"] as? String ?? "", brief: "", folder: URL(fileURLWithPath: a["folder"] as? String ?? "/"), model: "", state: .done, startedAt: Date(),
                                             endedAt: Date(), doing: "", steps: [], said: "", result: nil, files: a["files"] as? [String] ?? [], session: ""))
            return ToolResult(text: "\(o.delivered) \(o.place)\n" + o.files.map(\.path).joined(separator: "\n") + "\nmain \(o.main?.lastPathComponent ?? "none")")
        case "_watch":          // what Nine keeps an eye on
            guard testMode else { throw C9Error("Unknown tool \(name).") }
            return ToolResult(text: Lookout.hook(a))
        case "_plan":           // plans, the question for the screen, what they worked on
            guard testMode else { throw C9Error("Unknown tool \(name).") }
            return ToolResult(text: Runner.hook(a))
        case "_first":          // the first launch, with an invented home folder
            guard testMode else { throw C9Error("Unknown tool \(name).") }
            return ToolResult(text: First.hook(a))
        case "_turn":           // what waits for the person, and how it is judged
            guard testMode else { throw C9Error("Unknown tool \(name).") }
            return ToolResult(text: Unfinished.shared.hook(a))
        case "_round":          // the regular looks, with an invented world
            guard testMode else { throw C9Error("Unknown tool \(name).") }
            return ToolResult(text: Rounds.hook(a))
        case "_view":           // the live view: where Claude9 shows itself
            guard testMode, uiEnabled, Senses.allowed else { throw C9Error("Unknown tool \(name).") }
            return ToolResult(text: DispatchQueue.main.sync { Senses.testView(a["do"] as? String ?? "") })
        case "_hear":           // sound files and spoken sentences in place of a microphone
            guard testMode, uiEnabled, Senses.allowed else { throw C9Error("Unknown tool \(name).") }
            let what = a["do"] as? String ?? "state", said = a["text"] as? String ?? ""
            return ToolResult(text: Thread.isMainThread ? Senses.test(what, said) : DispatchQueue.main.sync { Senses.test(what, said) })
        case "_page":           // one look at a page as it is now, without waiting for it
            guard testMode else { throw C9Error("Unknown tool \(name).") }
            if let s = a["opened"] as? String, let u = URL(string: s) { return ToolResult(text: try Page.read(try targetPid(a, c), opened: (u, ""), c)) }
            if flag(a["glance"]) { return ToolResult(text: Page.glance(try targetPid(a, c))) }
            let t = Page.gather(try targetPid(a, c), most: 28_000)
            return ToolResult(text: "\(t.count) \(t.lines.count) \(t.loading ? 1 : 0) \(Int(t.ms)) \(t.failed ? 1 : 0) \(t.address)" + (flag(a["text"]) ? "\n" + t.lines.joined(separator: "\n") : ""))
        case "_ui":             // shows Claude9's own panels so a test can look at them
            guard testMode, uiEnabled else { throw C9Error("Unknown tool \(name).") }
            return ToolResult(text: uiTest(a))
        case "batch":
            if inBatch { throw C9Error("batch cannot be nested.") }
            return try batch(a, c)
        default: throw C9Error("Unknown tool \(name).")
        }
    } catch let e as C9Error {
        return ToolResult(text: e.msg, isError: true)
    } catch {
        return ToolResult(text: "\(error)", isError: true)
    }
}

func needAX(_ name: String) throws {
    if name != "open_app" && !axTrusted() {
        throw C9Error("Claude9 has no Accessibility permission yet. Ask the user to enable Claude9 in System Settings › Privacy & Security › Accessibility.")
    }
}

// MARK: - which app

/// `exact`: no app that is only called something like it.
func findApp(_ name: String, exact: Bool = false) -> NSRunningApplication? {
    let q = name.lowercased()
    let apps = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }
    let same = apps.first { $0.bundleIdentifier?.lowercased() == q }
        ?? apps.first { $0.localizedName?.lowercased() == q && $0.activationPolicy == .regular }
        ?? apps.first { $0.localizedName?.lowercased() == q }
        ?? apps.first { $0.activationPolicy != .prohibited && $0.bundleURL?.deletingPathExtension().lastPathComponent.lowercased() == q }
    // An installed app of exactly that name is the one that is meant, also when it is not running: "Mail" is never
    // Airmail, and "Calendar" never Notion Calendar.
    if same != nil || exact || installedApp(name) != nil { return same }
    // "Chrome" is Google Chrome also while Google Chrome Canary runs, but "Adobe" is nobody in particular.
    var like = appsLike(q)
    if like.isEmpty { like = appsLike(q, menuBar: true) }       // "CleanShot" is CleanShot X, which has no icon in the Dock
    return like.allSatisfy { namesPartly(calledLower($0), calledLower(like[0])) } ? like.first : nil
}
private func calledLower(_ a: NSRunningApplication) -> String { a.localizedName?.lowercased() ?? "" }

/// The running apps that a shorter name can stand for, the shortest name first: "Google Chrome" for "chrome", "iTerm2"
/// for "iterm", "Notes" for "note", but not "Xcode" for "code".
private func appsLike(_ q: String, menuBar: Bool = false) -> [NSRunningApplication] {
    NSWorkspace.shared.runningApplications.filter {
        let n = calledLower($0)
        return !$0.isTerminated && $0.activationPolicy == (menuBar ? .accessory : .regular)
            && (namesPartly(n, q) || (!menuBar && n.hasPrefix(q) && n.dropFirst(q.count).allSatisfy { $0.isNumber || $0 == "s" }))
    }.sorted { calledLower($0).count < calledLower($1).count }
}

/// An installed app, by bundle id or by name. A path is not a name (it could point at any program on the disk).
private func installedApp(_ name: String) -> URL? {
    if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: name) { return u }
    if name.contains("/") || name.hasPrefix(".") { return nil }
    return ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        .map { URL(fileURLWithPath: "\($0)/\(name).app") }.first { FileManager.default.fileExists(atPath: $0.path) }
}

/// Why no app was found for a name, and what to do about it.
private func noApp(_ name: String) -> C9Error {
    let there = installedApp(name) != nil, like = there ? [] : appsLike(name.lowercased()).compactMap(\.localizedName)
    return C9Error("No running app named “\(clean(name, 60))”. " + (there ? "It is installed but not running: start it with open_app."
        : like.count > 1 ? "Several come close: \(like.prefix(6).map { clean($0, 40) }.joined(separator: ", ")). Give the whole name." : "Use open_app first."))
}

/// The app this call works in: `app` if given (it becomes the connection's selected app), else the selected app, else the front app.
func targetPid(_ a: [String: Any], _ c: Ctx) throws -> pid_t {
    let pid = try chosenPid(a, c)
    return try TheirOwn.ask(pid, c) ? chosenPid(a, c) : pid
}
private func chosenPid(_ a: [String: Any], _ c: Ctx) throws -> pid_t {
    let conn = c.conn
    var alive: Bool?            // asked once: each answer is a call to macOS
    if let name = a["app"] as? String, !name.isEmpty {
        let q = name.lowercased()
        if q == "frontmost" { conn.select(nil, "") }
        else {
            if conn.targetName == q { alive = conn.targetAlive }
            if alive != true {
                // When the selected app of this name has quit, one that is called something like it does not take its place;
                // the same app, started anew, does.
                if let app = findApp(name, exact: alive == false) ?? (alive == false ? findApp(conn.targetBundle, exact: true) : nil) { conn.select(app, q); alive = true }
                else if alive == nil { throw noApp(name) }
            }
        }
    }
    let pid = conn.target
    if pid != 0 {
        // A selected app that quit stays selected: the next step must not land in whatever is in front instead.
        if !(alive ?? conn.targetAlive) {
            throw C9Error("Not done: the selected app (\(conn.targetName)) is no longer running. Open it again with open_app, name another app with app, or pass app: \"frontmost\" to follow the front app.")
        }
        return pid
    }
    let front = Engine.shared.frontPid
    guard front != 0 else { throw C9Error("No frontmost app yet. Name one with app.") }
    return front
}

enum Deed { case press, type }

/// What the app itself makes risky: typing in a terminal or an editor can run commands, and System Settings changes
/// the whole Mac. Looking around, scrolling and choosing where to look are none of that.
func appRisk(_ pid: pid_t, _ deed: Deed, _ info: ElInfo?) -> Risk? {
    var r: Risk?
    if ClaudeApps.its(pid) { return ClaudeApps.risk(pid, deed, info, own: Caller.now.mine) }
    if case .careful(let k) = cachedPolicy(pid) { r = k }
    else if hostsTerminal(pid) { r = Risk(kind: .shell, why: "\(appName(pid)) has a command line open inside it, where text can run commands") }
    guard let r else { return nil }
    let name = info?.label.lowercased() ?? ""
    switch (r.kind, deed) {
    case (.shell, .press):
        guard let info, pressedByName.contains(info.role) else { return nil }
        return ["run", "debug", "start", "execute", "build", "test", "deploy", "commit", "push", "install", "paste"].contains { namesPartly(name, $0) || name.hasPrefix($0) } ? r : nil
    case (.settings, .press):
        guard let info, ["AXCheckBox", "AXSwitch", "AXToggle", "AXRadioButton", "AXPopUpButton", "AXMenuItem", "AXButton", "AXSlider"].contains(info.role) else { return nil }
        return ["back", "forward", "close", "minimize", "zoom", "help", "search", "cancel", "done", "details", "show details"].contains(name) || info.role == "AXButton" && settingsParts.contains(name) ? nil : r
    case (.settings, .type):
        return info?.role == "AXSearchField" || info?.subrole == "AXSearchField" || name.contains("search") ? nil : r
    default: return r
    }
}

/// The parts of System Settings that are opened with a button. What is changed in them has switches, menus and buttons of its own.
private let settingsParts: Set<String> = [
    "about", "software update", "storage", "applecare & warranty", "airdrop & handoff", "airdrop & continuity", "autofill & passwords", "date & time", "language & region", "login items", "login items & extensions",
    "sharing", "startup disk", "time machine", "device management", "profiles", "general", "appearance", "accessibility", "battery", "energy", "wi-fi", "bluetooth", "network", "vpn", "displays", "sound", "notifications", "focus",
    "screen time", "lock screen", "touch id & password", "users & groups", "internet accounts", "wallpaper", "screen saver", "desktop & dock", "control center", "menu bar", "keyboard", "trackpad", "mouse", "printers & scanners",
    "privacy & security", "location services", "calendars", "contacts", "photos", "reminders", "files & folders", "full disk access", "app management", "camera", "microphone", "screen & system audio recording", "input monitoring", "automation", "analytics & improvements",
    "voiceover", "display", "spoken content", "read & speak", "descriptions", "audio", "captions", "voice control", "pointer control", "advanced",
    "allgemein", "info", "softwareupdate", "speicher", "teilen", "freigaben", "sprache & region", "datum & uhrzeit", "anmeldeobjekte", "général", "informations", "mise à jour logicielle", "stockage", "partage", "langue et région", "date et heure",
    "información", "actualización de software", "almacenamiento", "compartir", "idioma y región", "fecha y hora", "aggiornamento software", "spazio", "condivisione", "lingua e zona", "data e ora", "sobre", "atualização de software", "armazenamento", "compartilhamento", "idioma e região", "data e hora",
]

func mayRead(_ pid: pid_t) throws {
    if case .blocked(let why) = cachedPolicy(pid) { throw C9Error("Not done: \(why)") }
    Conn.calling?.read(of: pid)
}

/// Apps that are never operated: refused before anything is looked up in them.
func mayAct(_ pid: pid_t) throws {
    switch cachedPolicy(pid) {
    case .blocked(let why), .readOnly(let why): throw C9Error("Not done: \(why)")
    default: break
    }
}

/// Checks that run before every action on an app.
func begin(_ pid: pid_t, _ a: [String: Any]) throws {
    try mayAct(pid)
    if let want = (a["expect_app"] as? String)?.lowercased(), !want.isEmpty, !appName(pid).lowercased().contains(want) {
        throw C9Error("Not done: the target app is \(appName(pid)), not \(want).")
    }
    Engine.shared.pictureBefore(pid)
    Engine.shared.markAction(pid)
}

/// What a paste would put in, for the person who is asked about it. From macOS 15.4 on, reading the clipboard can
/// itself bring up a question by macOS; it is read only where the person has already settled that.
func clipboardPreview() -> String? {
    guard uiEnabled else { return nil }
    // macOS may have to ask the app that was copied from. One that hangs must hold up neither the question nor the main
    // thread (the notch, the menu, the stop key), so this waits for it on the side, and not for long.
    final class Out { var text = "" }
    let out = Out(), sem = DispatchSemaphore(value: 0)
    clipboardQueue.async {
        let pb = NSPasteboard.general
        if #available(macOS 15.4, *), pb.accessBehavior != .alwaysAllow {
            out.text = "(what is on the clipboard now; macOS does not let Claude9 look at it without asking you separately)"
        } else if pb.types?.contains(NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) ?? false {
            out.text = "(a secret entry from a password manager)"
        } else { out.text = pb.string(forType: .string) ?? "(the clipboard holds no text)" }
        sem.signal()
    }
    return sem.wait(timeout: .now() + 1) == .success ? out.text : "(the clipboard could not be read)"
}
private let clipboardQueue = DispatchQueue(label: "claude9.clipboard", qos: .userInitiated)

/// After the question about a paste, or a wait. `count`: the clipboard's change count from before it (nil: there was none).
private func sameClipboard(_ count: Int?) throws {
    if let count, count != NSPasteboard.general.changeCount {
        throw C9Error("Not done: something else was copied while this step was waiting, so the paste would no longer be what it was about.")
    }
}

/// For a question about a key: what has the keyboard now. False when the answer comes and that is another control, or the same one
/// with another name (a chat uses one field for everybody) or, for a key that `sends`, with another text.
func keyboardStays(_ pid: pid_t, sends: Bool) -> () -> Bool {
    guard case .element(let e, let i) = focusOf(pid) else { return { true } }
    let text = sends ? axString(e, "AXValue") : nil
    // (An app that has just come to the front takes a moment to say what has the keyboard.)
    return { soon(within: 400) { if case .element(let now, let j) = focusOf(pid) { return CFEqual(now, e) && j.label == i.label && (!sends || axString(now, "AXValue") == text) }; return false } }
}
/// `now` has the keyboard, and it is not the field that `text` goes into: it is another text field, or the same one after a chat or a
/// page has given that to somebody else (it goes by another name then).
func strayed(_ now: AXUIElement, _ i: ElInfo, from field: AXUIElement, _ was: ElInfo, _ text: String, _ pid: pid_t) -> Bool {
    let same = CFEqual(now, field), renamed = i.label != was.label
    if !textRoles.contains(i.role) || same && !renamed || !same && sameControl(now, field) { return false }
    if renamed && isChatApp(pid) { return true }
    if same && !isBrowser(pid) { return false }         // (an editor can name its field anew when the first letter comes)
    // A page can make its field anew, or hand the first letters to another one (a search field to the address bar): then the text is
    // in that one, or will be in a moment. Only letters and numbers count: a field may write capitals and curly quotes of its own.
    func plain(_ s: Substring) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
    let start = plain(text.prefix { $0 != "\n" }.prefix(20)).prefix(12), anew = same || !renamed || !elInfo(field).ok
    return start.isEmpty || !soon(within: 400) { let v = plain((axString(now, "AXValue") ?? "")[...]); return anew ? v.contains(start) : v.hasPrefix(start) }
}
let keyboardChanged = "the control that has the keyboard, or its text, has changed while this step was waiting."

/// A control can belong to a helper process that draws inside the app's window (a web page, an open panel).
/// The app's rules apply to it, and so do the helper's own.
func foreignRisk(_ el: AXUIElement, host: pid_t) throws -> Risk? {
    let p = axPid(el)
    guard p != 0, p != host else { return nil }
    switch cachedPolicy(p) {
    case .blocked(let why), .readOnly(let why): throw C9Error("Not done: \(why)")
    case .careful(let r): return r
    case .normal: return nil
    }
}

func done(_ text: String) -> String {
    audit(text)
    Journal.shared.add("act", text)
    return text
}

/// After anything that can take a while (waiting for the lock, for an answer, for the person to pause): the
/// stop, the screen lock and the client's own cancellation are looked at again before the step goes on.
func stillAllowed(_ c: Ctx) throws {
    if Safety.shared.stopped { throw C9Error(stopText) }
    if ScreenLock.blocked { throw C9Error(ScreenLock.refusal) }
    if c.cancelled() { throw C9Error("cancelled") }
}

/// Between the pieces of a step that takes a while: the call may have been taken back, or the user holds Claude. When they have used
/// the Mac themselves in that pause, the step ends: the rest would land somewhere else. So it does when they have shut the app.
private func between(_ sofar: String, _ cancelled: (() -> Bool)?, _ pid: pid_t) throws {
    try mayAct(pid)
    let cancelled = cancelled ?? { false }, uses = Hold.uses
    if cancelled() { throw C9Error("cancelled") }
    try Hold.pass(cancelled)
    if Hold.uses != uses { throw C9Error("Stopped: the user paused you here and used the Mac themselves in between. \(sofar) Look before you go on.") }
}

/// The person is typing in this very app. (What they write in Claude9's own command field cannot mix with keys that go to another app.)
private func typing(in pid: pid_t) -> Bool { Engine.shared.frontPid == pid && !Island.takesKeys && Activity.keyAge < 0.7 }
/// They are: wait for a pause rather than mix keystrokes with theirs.
private func yieldToUser(_ pid: pid_t, _ c: Ctx) throws {
    guard typing(in: pid) else { return }
    if !Activity.waitKeyboardIdle(quietMs: 700, maxMs: 4000) {
        throw C9Error("Not done: the user is typing in \(appName(pid)) right now. Try again in a moment, or work in another app.")
    }
    try stillAllowed(c)        // the wait above can take seconds
}

/// Looks again after the person was asked, or after a wait. That can take a minute, and a list that scrolls or reloads
/// meanwhile uses the same control for another item. It must be the same kind of control with the same name still (for a
/// point: at the same place, and nothing where there was nothing), and nothing risky may have come up around it.
/// `risks`: nil when its name was not judged before either. `was`: its frame before the question. `alone`: see isAlone. Returns
/// the control to act on.
@discardableResult
private func stillJudged(_ el: AXUIElement?, _ info: ElInfo?, _ risks: [Risk]?, at p: CGPoint? = nil, was: CGRect? = nil,
                         alone: Bool = false, pid: pid_t) throws -> AXUIElement? {
    var now = el, moved = false
    if let p {
        switch axHit(appElement(pid), p) {
        case .element(let h): now = h; moved = el.map { !(alone && was != nil && axFrame(h) == was && !elInfo($0).ok) && !alike($0, h) } ?? false
        case .none: now = nil
        case .unknown: throw C9Error(unreadPoint)
        }
    }
    let before = info.map { describe($0, pid: pid) }, i = now.map(elInfo)
    guard let now, let i, i.ok else {
        if p == nil { throw gone(pid) }
        guard let before else { return nil }        // nothing there then, nothing there now
        throw C9Error("Not done: \(before) is no longer there. Look again before going on.")
    }
    if moved || i.listedRole != info?.listedRole || i.label != info?.label {
        throw C9Error("Not done: \(i.label == info?.label ? "another " : "")\(describe(i, pid: pid)) is there now; \(before.map { "it was \($0)" } ?? "there was nothing") when this step began. Look again before going on.")
    }
    if p == nil, was != nil { try liveFrame(now, pid) }
    if let risks, let r = elementRisk(now, i), !risks.contains(where: { $0.why.hasSuffix(r.why) }) {
        throw C9Error("Not done: \(r.why), which was not so when this step began. Look again before going on.")
    }
    return now
}

/// After a question: words from the picture must still be written where they were.
func stillWritten(_ t: Resolved, _ base: pid_t) throws {
    guard let w = t.words, let p = t.point else { return }
    let t0 = nowNs()
    while msSince(t0) < 1200 {              // (the question itself may lie over them for a moment)
        if let now = try Senses.find(w, base) {
            if hypot(now.at.x - p.x, now.at.y - p.y) <= 8 { return }
            throw C9Error("Not done: “\(clean(w, 50))” is at another place now. Look again.")
        }
        usleep(60_000)
    }
    throw C9Error("Not done: “\(clean(w, 50))” is no longer written there. Look again.")
}

// MARK: - targeting

/// What a call pointed at.
struct Resolved {
    var el: AXUIElement?        // the control, when it was named by id or label
    var id: Int?                // its id in see
    var note = ""               // what the answer has to add about how it was found
    var point: CGPoint?         // the screen point, when the call gave x and y
    var host: pid_t             // the app whose window it is in
    var words: String? = nil    // found in the picture of the window: what is written at the point
}

let systemWide = AXUIElementCreateSystemWide()

/// The app whose window an element is shown in (the element itself can belong to a helper process).
func hostPid(_ el: AXUIElement) -> pid_t {
    if let w = axElement(el, "AXWindow") ?? axElement(el, "AXTopLevelUIElement") {
        let p = axPid(w)
        if p != 0 { return p }
    }
    return axPid(el)
}

func isRegularApp(_ pid: pid_t) -> Bool { NSRunningApplication(processIdentifier: pid)?.activationPolicy == .regular }

/// What macOS reports at a screen point where `top` has the uppermost window, looking past Claude9's own
/// click-through overlays (they let clicks pass, but Accessibility may still name them).
private func screenHit(_ p: CGPoint, top: pid_t) -> AXLookup {
    let hit = axHit(systemWide, p)
    if case .element(let e) = hit, axPid(e) == getpid() { return axHit(appElement(top), p) }
    return hit
}

/// The menu bar, the Dock and the desktop are drawn by macOS itself. True when what is at `p` in such a window is
/// an item of `pid` (one of its menus, say).
private func systemDrawn(_ top: Screen.Win, _ hit: AXLookup, for pid: pid_t) -> Bool {
    guard case .element(let e) = hit, !isRegularApp(top.pid), Screen.isSystemComponent(top.pid) else { return false }
    return axPid(e) == pid || hostPid(e) == pid
}

/// The app whose window is on top at a screen point, looking past Claude's own click-through cursor.
private func ownerOnScreen(_ p: CGPoint) throws -> pid_t? {
    guard let top = Screen.top(at: p, skipping: Island.through(p)) else { return nil }
    let own = C9Error("Claude9's own windows cannot be operated through Claude9.")
    if top.pid == getpid() { throw own }
    // The menu bar, the Dock and the desktop are drawn by macOS itself: Accessibility says whose item is there.
    if !isRegularApp(top.pid), Screen.isSystemComponent(top.pid), case .element(let e) = screenHit(p, top: top.pid) {
        let owner = hostPid(e)
        if owner == getpid() { throw own }
        if owner != 0 { return owner }
    }
    return top.pid
}

/// Before a real click or scroll at a screen point: `pid` must be what is on top there. Returns what the
/// screen reports at the point. (Asking the app itself would say nothing about a window that covers it.)
func frontHit(_ p: CGPoint, _ pid: pid_t) throws -> AXLookup {
    let at = "\(Int(p.x)),\(Int(p.y))"
    Island.letPass(p)
    guard let top = Screen.top(at: p, skipping: Island.through(p)) else {
        throw C9Error("Not done: there is no window at \(at).")
    }
    // (Asked of the notch itself: its window ignores the mouse while the pointer is elsewhere, and is not found then.)
    if top.pid == getpid() || Island.blocks(p) {
        throw C9Error("Not done: one of Claude9's own windows is at \(at) (a question to the user, the field they are writing in, or a card), and Claude9 does not click those. Try again in a few seconds, or take another way.")
    }
    let hit = screenHit(p, top: top.pid)
    if top.pid == pid || systemDrawn(top, hit, for: pid) { return hit }
    throw C9Error("Not done: \(top.owner) is on top at \(at), not \(appName(pid)), so the real pointer would act on \(top.owner) there. Move that window away, or pick a point where \(appName(pid)) is visible.")
}

/// The only one of that name in the window, as far as is known: what comes up at its place with the same name is the same thing, which
/// the page has made anew. (Of ten “Delete” buttons it can be the next one.)
func isAlone(_ i: ElInfo?, _ pid: pid_t) -> Bool {
    guard let i, let s = Engine.shared.latest(pid), !s.truncated else { return false }
    let name = clean(i.label)
    return s.nodes.filter { $0.label == name && $0.role == i.listedRole }.count == 1
}

/// The same thing, also in an app that gives a new element for it each time it is asked: then both have the same name and place. (Asked
/// now, not compared with what was noted: in a list that moves up by one, the next “Delete” is where the one before was.)
func alike(_ a: AXUIElement, _ b: AXUIElement) -> Bool {
    if CFEqual(a, b) { return true }
    let i = elInfo(a), j = elInfo(b)
    guard i.ok, i.role == j.role, i.label == j.label, let f = axFrame(a), f == axFrame(b) else { return false }
    // Any other app answers the same question the same way twice: there one lies on the other, the “OK” of a dialog on that of the window.
    let app = appElement(axPid(a)), top = { axElement($0, "AXTopLevelUIElement").flatMap(axFrame) }
    guard case .element(let x) = axHit(app, f.center), case .element(let y) = axHit(app, f.center) else { return false }
    return !CFEqual(x, y) && top(a) == top(b)
}

/// True when `hit` is the control `target`, something inside it, or something it sits in (up to its window)
/// that is reached without leaving a scrolling area.
func sameControl(_ hit: AXUIElement, _ target: AXUIElement) -> Bool {
    if alike(hit, target) { return true }
    var cur = hit
    for _ in 0..<40 {
        guard let p = axElement(cur, "AXParent") else { break }
        if CFEqual(p, target) { return true }
        cur = p
    }
    cur = target
    for _ in 0..<8 {
        guard let p = axElement(cur, "AXParent") else { break }
        let role = axString(p, "AXRole") ?? ""
        if role == "AXScrollArea" || role == "AXWebArea" || role == "AXApplication" { break }
        if CFEqual(p, hit) { return true }
        cur = p
    }
    return false
}

/// The button, link or the like inside `el` that a click on `hit` would press.
func innerButton(_ hit: AXUIElement, in el: AXUIElement) -> (AXUIElement, ElInfo)? {
    var cur = hit, found: (AXUIElement, ElInfo)?
    for _ in 0..<40 {
        if CFEqual(cur, el) { return found }
        let i = elInfo(cur)
        if found == nil, i.ok, buttonRoles.contains(i.role) { found = (cur, i) }
        guard let p = i.parent else { return nil }
        cur = p
    }
    return nil
}

/// What nobody was asked about yet: the risk of a button that lies inside the control that was judged.
func innerRisk(_ b: AXUIElement, _ i: ElInfo, _ pid: pid_t, judged: [Risk]) -> Risk? {
    [elementRisk(b, i), appRisk(pid, .press, i)].compactMap { $0 }.first { !judged.contains($0) }
}

/// Before a background pointer click that is aimed at a named control: what the app has at the point must be that control.
/// Returns what the answer has to add: a button inside it that the click lands on.
private func requireHittable(_ el: AXUIElement, at p: CGPoint, pid: pid_t, what: String, judged: [Risk]) throws -> String {
    let at = "\(Int(p.x)),\(Int(p.y))"
    switch axHit(appElement(pid), p) {
    case .unknown:
        throw C9Error("Not done: \(appName(pid)) did not answer when asked what is at \(at), so the click could land on something else. Try again.")
    case .none:
        throw C9Error("Not done: \(what) is not on screen at \(at) (it is scrolled out of view, or its window is hidden). Call see again.")
    case .element(let h):
        if sameControl(h, el) {
            guard let (b, i) = innerButton(h, in: el) else { return "" }
            try ClaudeApps.mayPress(pid, b, i)
            // "Delete" in the middle of a comment: nobody has judged that one or asked for it.
            if let r = innerRisk(b, i, pid, judged: judged) {
                throw C9Error("Not done: a click at \(at), in the middle of \(what), would press \(describe(i, pid: pid)), and \(r.why). Click that control by its own id or label if you mean it, or give x and y of another spot.")
            }
            return ", on \(describe(i, pid: pid)) inside it,"
        }
        if let hw = axElement(h, "AXWindow"), let ew = axElement(el, "AXWindow"), !CFEqual(hw, ew) {
            throw C9Error("Not done: \(what) is covered by another window of \(appName(pid)), or its window is not on this desktop, so a click at \(at) would land in the other window. Bring its window forward first.")
        }
        throw C9Error("Not done: \(what) is covered by another control or scrolled out of view, so a click at \(at) would land on something else. Call see again; to click whatever is at that spot use x and y.")
    }
}

/// The window a background pointer event at `p` is addressed to. When the point was judged by a control (the
/// one that was named, or the one the app reports there), that is the control's own window, so that what was
/// checked and where the event goes cannot differ. nil: that window could not be told apart on this screen.
private func deliveryWindow(pid: pid_t, at p: CGPoint, judged: AXUIElement?) -> BG.Win? {
    guard let judged else { return BG.window(pid: pid, at: p) }
    // A menu has no window element of its own: it is the app's top window at that point.
    guard let w = axElement(judged, "AXWindow") else { return BG.windows(of: pid).first { $0.frame.contains(p) } }
    guard let f = axFrame(w), let win = BG.window(pid: pid, matching: f), win.frame.insetBy(dx: -1, dy: -1).contains(p) else { return nil }
    return win
}

func gone(_ pid: pid_t) -> C9Error {
    C9Error("That control no longer exists (or \(appName(pid)) is not answering). Call see again.")
}

/// An id is only good for what it stood for when this client was shown it. A list that scrolls or reloads can give
/// the same place, and so the same id, to another item.
func checkSame(_ id: Int, _ info: ElInfo, _ c: Ctx) throws {
    if let m = Engine.shared.meta(id: id), !m.role.isEmpty, m.role != info.listedRole {
        throw C9Error("Not done: control \(id) changed since it was read (it was a \(m.role.dropFirst(2)), now a \(info.listedRole.dropFirst(2))). Call see again.")
    }
    let now = clean(info.label)
    guard let n = c.conn.shownNode(id) else {
        // From a list too old to compare with. It is still good, unless the control has had another name since it was first listed.
        guard let m = Engine.shared.meta(id: id), m.renamed || m.label != now else { return }
        throw C9Error("Not done: control \(id) comes from an older list and has had another name since; it now shows “\(clean(now, 60))”. Call see again (or name it by label).")
    }
    if now != n.label {
        throw C9Error("Not done: control \(id) now shows “\(clean(now, 60))”; it showed “\(clean(n.label, 60))” when you read it. Call see again (or name it by label).")
    }
}

/// A control named by id or label must still have a place on screen. One that was taken out of its window
/// can go on answering, and acting on it would do something nobody can see.
@discardableResult
private func liveFrame(_ el: AXUIElement, _ pid: pid_t) throws -> CGRect {
    guard let f = axFrame(el), f.width > 0, f.height > 0 else { throw gone(pid) }
    return f
}

/// Where a pointer click on a named control goes: the middle of the part of it that is not scrolled out of view.
private func clickPoint(_ el: AXUIElement, id: Int?, pid: pid_t) throws -> CGPoint {
    let live = try liveFrame(el, pid)
    if let id, let m = Engine.shared.meta(id: id), m.frame == live { return m.visible.center }
    return live.center
}

func resolve(_ a: [String: Any], base: pid_t, _ c: Ctx) throws -> Resolved? {
    let selected = c.conn.target != 0
    if a["id"] != nil {
        guard let id = int(a["id"]), let el = Engine.shared.element(id: id), let m = Engine.shared.meta(id: id) else {
            throw C9Error("Unknown id \(a["id"] ?? ""). Call see again.")
        }
        if selected, m.owner != base {
            throw C9Error("Not done: control \(id) is in \(appName(m.owner)), but the app selected for this connection is \(appName(base)). Pass app: \"\(appName(m.owner))\" to work there, or call see again.")
        }
        try KeptOut.mayTouch(m.owner, el)
        Engine.shared.pointed(at: id)
        return Resolved(el: el, id: id, point: nil, host: m.owner)
    }
    if let label = a["label"] as? String {
        guard !label.isEmpty else { throw C9Error("label cannot be empty.") }
        try mayAct(base)        // an action call does not search the window of an app it may not operate
        guard let (el, n, part) = try Engine.shared.find(text: label, role: a["role"] as? String, pid: base, told: { c.conn.didShow($0) }) else {
            throw C9Error("No control labelled “\(clean(label, 80))” in the window of \(appName(base)). Call see to check what is there.")
        }
        // A window with more controls than are read at once can hold another one of that name.
        return Resolved(el: el, id: n.id, note: part.map { ", but only the first \($0) controls of the window were looked through for that name" } ?? "", point: nil, host: base)
    }
    if a["x"] != nil || a["y"] != nil {
        guard let x = num(a["x"]), let y = num(a["y"]), abs(x) < 100_000, abs(y) < 100_000 else {
            throw C9Error("x and y must both be given, as screen coordinates in points.")
        }
        let p = CGPoint(x: x, y: y)
        if !selected {
            // No app is selected: the point means whatever is on screen there.
            return Resolved(el: nil, id: nil, point: p, host: try ownerOnScreen(p) ?? base)
        }
        // An app is selected: the point is taken inside that app, whatever covers it on screen. If the last
        // picture Claude saw was of the whole display, the point may come from another app's window in it.
        if c.conn.lastShotWasDisplay,
           let top = Screen.top(at: p, skipping: Island.through(p)), top.pid != base,
           !systemDrawn(top, screenHit(p, top: top.pid), for: base) {
            throw C9Error("Not done: at \(Int(x)),\(Int(y)) your last screenshot (the whole display) shows \(top.owner), but the selected app is \(appName(base)), so this would act inside \(appName(base)) underneath it. Pass app: \"frontmost\" to act on what the picture shows, or take a screenshot of \(appName(base)) (screenshot with app) or call see, and use those coordinates.")
        }
        return Resolved(el: nil, id: nil, point: p, host: base)
    }
    return nil
}

func perform(_ el: AXUIElement, _ action: String) -> Bool {
    actedSinceMark = true
    let r = AXUIElementPerformAction(el, action as CFString)
    if r == .failure { partDone = true }        // (the app may have done it all the same)
    // cannotComplete: the app is still busy handling it (for example it opened a dialog)
    return r == .success || r == .cannotComplete
}

/// Controls that are pressed, not typed into.
let buttonRoles: Set<String> = ["AXButton", "AXLink", "AXMenuItem", "AXMenuBarItem", "AXCheckBox", "AXRadioButton", "AXPopUpButton",
                                        "AXMenuButton", "AXTab", "AXDisclosureTriangle", "AXSwitch", "AXToggle"]
private let pressRoles = buttonRoles.union(["AXCell"])

/// A click done with the control's own Accessibility action. Returns what was done, or nil when there is no such route.
func axClick(_ el: AXUIElement, _ info: ElInfo, button: String, count: Int) -> String? {
    let actions = axActions(el)
    if button == "right" { return actions.contains("AXShowMenu") && perform(el, "AXShowMenu") ? "opened the menu of" : nil }
    if count >= 2 { return actions.contains("AXOpen") && perform(el, "AXOpen") ? "opened" : nil }
    if actions.contains("AXPress"), perform(el, "AXPress") { return "pressed" }
    if textRoles.contains(info.role) {
        let had = axBool(el, "AXFocused")
        guard axSet(el, "AXFocused", kCFBooleanTrue) else { return nil }
        // A click puts the cursor somewhere; a field that is merely given the focus selects all of its text
        // instead, and the next typing would replace it. (A password field's text is never read.)
        if !had, !info.secure { caretToEnd(el, onlyIfAllSelected: true) }
        return "put the cursor in"
    }
    // Text or an image inside a button or a row: act on what it sits in.
    var cur: AXUIElement? = el, curInfo = info
    for depth in 0..<3 {
        guard let e = cur else { break }
        if curInfo.role == "AXRow" { return axSet(e, "AXSelected", kCFBooleanTrue) ? "selected the row of" : nil }
        if depth > 0, pressRoles.contains(curInfo.role), axActions(e).contains("AXPress") {
            let grey = curInfo.enabled ? "" : ", but probably without effect (it is greyed out),"
            if perform(e, "AXPress") { return "pressed\(grey) the \(curInfo.role.dropFirst(2)) around" }
        }
        cur = curInfo.parent
        if let n = cur { curInfo = elInfo(n) }
    }
    return nil
}

/// A menu item or button that pastes: by its ⌘V shortcut (in any language), or by its English name.
func pastes(_ el: AXUIElement, _ info: ElInfo) -> Bool {
    guard ["AXMenuItem", "AXButton", "AXMenuButton"].contains(info.role) else { return false }
    if info.role == "AXMenuItem", axString(el, "AXMenuItemCmdChar")?.lowercased() == "v",
       ((axAttr(el, "AXMenuItemCmdModifiers") as? NSNumber)?.intValue ?? 0) & 8 == 0 { return true }      // 8: no Command
    let l = info.label.lowercased()
    return l == "paste" || l.hasPrefix("paste ")
}

/// The same for one that copies or cuts.
func copies(_ el: AXUIElement, _ info: ElInfo) -> Bool {
    guard ["AXMenuItem", "AXButton", "AXMenuButton"].contains(info.role) else { return false }
    if info.role == "AXMenuItem", ["c", "x"].contains(axString(el, "AXMenuItemCmdChar")?.lowercased() ?? ""),
       ((axAttr(el, "AXMenuItemCmdModifiers") as? NSNumber)?.intValue ?? 0) & 8 == 0 { return true }
    let l = info.label.lowercased()
    return l == "copy" || l == "cut" || l.hasPrefix("copy ")
}

/// A step in plain words, for the notch: what is being done, where, and never what is typed.
private func stepWords(_ name: String, _ a: [String: Any], in app: String) -> String {
    let what = (a["label"] as? String).map { "“\(clean($0, 34))”" }
    let place = app.isEmpty ? "" : " in \(clean(app, 26))"
    switch name {
    case "click": return what.map { "Clicking \($0)" } ?? "Clicking\(place)"
    case "type": return what.map { "Typing into \($0)" } ?? "Typing\(place)"
    case "key":
        // Characters pressed one at a time can be a code or a password: the notch does not spell them out.
        let k = a["keys"] as? String ?? "a key", parts = k.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        let plain = (parts.last ?? "+").count == 1 && !parts.contains { ["cmd", "command", "meta", "super", "ctrl", "control"].contains($0) }
        return "Pressing \(plain ? "a character key" : prettyKeys(k))\(place)"
    case "scroll": return "Scrolling \(clean(a["direction"] as? String ?? "", 8))\(place)"
    case "open_app": return "Opening \(clean(a["name"] as? String ?? "an app", 34))"
    case "see": return "Reading \(app.isEmpty ? "the screen" : clean(app, 30))"
    case "screenshot": return "Looking at \(app.isEmpty ? "the screen" : clean(app, 30))"
    case "wait": return (a["text"] as? String).map { "Waiting for “\(clean($0, 30))”" } ?? "Waiting\(place)"
    case "batch": return "Doing \((a["steps"] as? [Any])?.count ?? 0) steps\(place)"
    default: return name
    }
}

private func prettyKeys(_ s: String) -> String {
    let sign = ["cmd": "⌘", "command": "⌘", "shift": "⇧", "ctrl": "⌃", "control": "⌃", "opt": "⌥", "option": "⌥", "alt": "⌥",
                "return": "⏎", "enter": "⏎", "tab": "⇥", "escape": "esc", "delete": "⌫", "left": "←", "right": "→", "up": "↑", "down": "↓"]
    return clean(s, 24).lowercased().split(separator: "+").map { sign[String($0)] ?? ($0.count == 1 ? $0.uppercased() : String($0)) }.joined()
}

/// A tool call of Claude9's own run, as the notch shows it.
func stepText(_ name: String, _ input: Any?) -> String {
    let a = input as? [String: Any] ?? [:]
    return stepWords(name.replacingOccurrences(of: "mcp__claude9__", with: ""), a, in: a["app"] as? String ?? "")
}

/// Tells the notch that Claude is about to do this. Reading only makes the pet's eyes move; it has to cost nothing.
private func showStep(_ name: String, _ a: [String: Any], _ c: Ctx) {
    if Safety.shared.stopped || ScreenLock.blocked { return }          // it will be refused
    switch name {
    case "see", "screenshot": Island.read()
    case "click", "type", "key", "scroll", "open_app":
        let app = a["app"] as? String ?? (c.conn.target != 0 ? appName(c.conn.target) : "")
        if !c.conn.mine { Island.othersAt = nowNs() }
        Island.step(stepWords(name, a, in: app == "frontmost" ? "" : app))
    default: break
    }
}

func shortCaption(_ verb: String, _ info: ElInfo?) -> String {
    guard let info, !info.label.isEmpty else { return verb }
    let name = clean(info.label, 28)
    if verb == "click" { Island.step("Clicking “\(name)”", again: true) }
    return "\(verb) \(name)"
}

private let unreadPoint = "Not done: the app did not answer when Claude9 asked what is at that point. Try again in a moment."

// MARK: - see

func see(_ a: [String: Any], _ c: Ctx) throws -> ToolResult {
    let pid = try targetPid(a, c)
    try mayRead(pid)
    let scope = a["scope"] as? String ?? "window"
    if scope == "page" { return ToolResult(text: try Page.read(pid, find: a["query"] as? String ?? "", from: int(a["from"]) ?? 0, c)) }
    guard ["window", "app", "menubar"].contains(scope) else { throw C9Error("scope must be window, app, menubar or page.") }
    let maxNodes = min(max(int(a["max_nodes"]) ?? 1500, 1), 20_000)
    let (s, hit) = Engine.shared.see(pid: pid, scope: scope, fresh: flag(a["fresh"]), maxNodes: maxNodes)
    if s.failed {
        try mayRead(pid)        // (shut only now)
        throw C9Error("\(s.app) is not answering Accessibility requests right now (it may be busy, or showing a dialog that blocks it). Try again in a moment; screenshot still works.")
    }
    c.conn.lastShotWasDisplay = false
    var filtered: [String]?
    if let q = (a["query"] as? String)?.lowercased(), !q.isEmpty {
        var kept: [String] = [], ids = Set<Int>()
        for (i, l) in s.lines.enumerated() where l.lowercased().contains(q) { kept.append(l); ids.insert(s.nodes[i].id) }
        filtered = kept
        c.conn.didShow(s, ids: ids)
    } else { c.conn.didShow(s) }
    let count = filtered?.count ?? s.lines.count
    var head = "app: \(s.app)\(pid == Engine.shared.frontPid ? "" : " (in the background)") | window: \"\(clean(s.window, 60))\" | \(count) controls | "
    head += hit ? "cache hit, age \(Int(msSince(s.builtAt))) ms" : "read \(s.visited) elements in \(String(format: "%.1f", s.buildMs)) ms"
    if s.truncated { head += " | TRUNCATED: narrow with query or raise max_nodes" }
    if s.incomplete { head += " | INCOMPLETE: part of the window did not answer, so what is missing here may still be on screen" }
    if s.withheld { head += KeptOut.shares(pid) ? " | what belongs to an app that the user keeps Claude9 out of is left out" : " | part of this window belongs to an app that holds passwords and is left out" }
    if let t = scope == "window" ? Senses.written(s, wait: 1200) : nil { head += "\n" + t }
    else if s.nodes.isEmpty { head += "\n(no accessible controls: this app may draw its own UI, or has no window open; try screenshot, or open_app)" }
    if let filtered { return ToolResult(text: head + "\n" + filtered.joined(separator: "\n")) }
    return ToolResult(text: head, escapedTail: s.escaped, plainTail: s.text)
}

// MARK: - click

/// Like resolve. When nothing in the part that is on the screen has that name: something further down on the page, or the
/// place where it is written in the picture of the window (apps that draw their own content name nothing).
private func resolveOrRead(_ a: [String: Any], base: pid_t, _ c: Ctx) throws -> Resolved? {
    do { return try resolve(a, base: base, c) } catch let e as C9Error {
        guard let label = a["label"] as? String, e.msg.hasPrefix("No control") else { throw e }
        // (When only a part of the window was read, nothing but that very name will do: “Save” is also written in “Save as Draft”.)
        let part = !e.msg.hasPrefix("No control labelled")
        if a["role"] == nil, let el = Page.show(label, base, controls: part) { return Resolved(el: el, id: nil, point: nil, host: base) }
        guard !part, let w = try Senses.find(label, base) else { throw e }
        return Resolved(el: nil, id: nil, point: w.at, host: base, words: w.words)
    }
}

private func click(_ a: [String: Any], _ c: Ctx) throws -> String {
    let base = try targetPid(a, c)
    try mayRead(base)
    guard let t = try resolveOrRead(a, base: base, c) else { throw C9Error("click needs id, label, or x and y.") }
    let button = (a["button"] as? String) == "right" ? "right" : "left"
    let count = min(max(int(a["count"]) ?? 1, 1), 3)
    let forceMouse = flag(a["mouse"])
    let pid = t.host
    try begin(pid, a)
    defer { Engine.shared.didAct(pid) }
    let verb = count >= 2 ? "double-click" : button == "right" ? "right-click" : "click"

    // What the click is on. For a point: what the app has there.
    var el = t.el, info: ElInfo?
    if let p = t.point {
        switch axHit(appElement(pid), p) {
        case .element(let e): el = e
        case .none: break
        case .unknown: throw C9Error(unreadPoint)
        }
    }
    if let e = el {
        let i = elInfo(e)
        guard i.ok else { throw t.point == nil ? gone(pid) : C9Error(unreadPoint) }
        info = i
    }
    var frame = try t.point == nil ? el.map { try liveFrame($0, pid) } : nil
    if let id = t.id, a["id"] != nil, let info { try checkSame(id, info, c) }
    // Paste puts the clipboard into whatever has the keyboard focus: never into a password field.
    var isPaste = false
    if let el, let info, pastes(el, info) { try requireNonSecureFocus(pid); try KeptOut.mayTake(c, pasting: true); isPaste = true }
    let what = t.words.map { "the words “\(clean($0, 50))” in \(appName(pid))" } ?? info.map { describe($0, pid: pid) } ?? (t.point == nil ? "a control in \(appName(pid))" : "\(appName(pid))")
    try ClaudeApps.mayPress(pid, el, info)
    var risks: [Risk] = []
    if let w = t.words, let r = writtenRisk([w, a["label"] as? String ?? ""], pid, el) { risks.append(r) }
    if let el, let info, let r = elementRisk(el, info) { risks.append(r) }
    if let el, let r = try foreignRisk(el, host: pid) { risks.append(r) }
    if let r = appRisk(pid, .press, info) { risks.append(r) }
    if isPaste { risks += pastedRisks(pid) }
    var grey = ""
    // A greyed out control takes the press all the same, and does nothing with it.
    if !forceMouse, button == "left", let grew = el, let info, !info.enabled, buttonRoles.contains(info.role) {
        // What a closed menu says of its items can be old: those are tried. Anything else may come alive in a moment,
        // once the app has looked at what was typed.
        if ["AXMenuItem", "AXMenuBarItem"].contains(info.role) { grey = ", but it is greyed out, so probably without effect" } else {
            let t0 = nowNs()
            while !elInfo(grew).enabled {
                if msSince(t0) > 900 { throw C9Error("Not done: \(what) is greyed out right now, so pressing it does nothing. If it works all the same, pass mouse: true or foreground: true.") }
                try stillAllowed(c)
                usleep(20_000)
            }
            el = try stillJudged(grew, info, risks, at: t.point, was: frame, pid: pid)       // “Next” may have become “Pay now”
        }
    }
    // (While their words are weighed a list can move on just as well as while a question is open.)
    let early = !risks.isEmpty && Permit.shared.waits ? el.map(rowText) ?? "" : nil
    let asks = !Safety.shared.open(risks).isEmpty || Safety.shared.confirmAll
    let copied = isPaste && asks ? NSPasteboard.general.changeCount : nil
    if asks, frame == nil { frame = el.flatMap(axFrame) }
    let row = early ?? (asks ? el.map(rowText) ?? "" : "")         // ten “Delete” buttons differ only in that
    let alone = asks && t.point != nil && isAlone(info, pid)
    let waited = try Safety.shared.gate((t.point.map { "\(verb) at \(Int($0.x)),\(Int($0.y)) on \(what)" } ?? "\(verb) \(what)") + (row.isEmpty ? "" : ", in the row “\(row)”"),
                           risks: risks, cancelled: c.cancelled, shown: isPaste && asks ? clipboardPreview() : nil, inside: { [el] in inDialog(el) }, on: { [el] in el.map(pageOf) ?? "" != "" })
    if asks || waited {
        try mayAct(pid)             // (they can have shut the app since)
        el = try stillJudged(el, info, risks, at: t.point, was: frame, alone: alone, pid: pid)
        if asks || early != nil, let el, rowText(el) != row { throw C9Error("Not done: the row of that control has changed in the meantime. Look again before going on.") }
        try ClaudeApps.mayPress(pid, el, info)
        try stillWritten(t, base)
        if isPaste { try requireNonSecureFocus(pid); if asks { try sameClipboard(copied) } }
        Engine.shared.markAction(pid)       // what changed while the question was open is not what this step does
    }
    let copy = KeptOut.willCopy(el.flatMap { e in info.map { copies(e, $0) } } ?? false); defer { KeptOut.copied(copy, in: bundleId(pid)) }

    // 1. The control's own action: no pointer involved, works wherever the window is.
    let t0 = nowNs()
    if !forceMouse, let el, let info, let how = axClick(el, info, button: button, count: count) {
        let took = msSince(t0)
        if Companion.shared.active, let p = t.point ?? frame?.center { Companion.shared.show(at: p, shortCaption(verb, info), in: pid) }
        // Native Mac buttons animate an Accessibility press for about a tenth of a second before they answer.
        let slow = took > 60 && how == "pressed" && !isChromium(pid)
        return done("\(how) \(what)" + (slow ? " (the app took \(Int(took)) ms to answer; for many clicks on this kind of button, mouse: true is several times faster but unconfirmed)" : "") + grey) + t.note
    }
    // 2. A click at a point.
    let p: CGPoint
    if let pt = t.point { p = pt }
    else if let el { p = try clickPoint(el, id: t.id, pid: pid) }
    else { throw gone(pid) }
    let at = "\(Int(p.x)),\(Int(p.y))"
    if isChromium(pid) {
        throw C9Error("Not done: \(appName(pid)) is a Chromium/Electron app and ignores pointer events while it is not being used with the real pointer, and that spot has no Accessibility action. Click a control by id or label instead, or pass foreground: true.")
    }
    let inside = try t.point == nil ? el.map { try requireHittable($0, at: p, pid: pid, what: what, judged: risks) } ?? "" : ""
    guard let win = deliveryWindow(pid: pid, at: p, judged: el) else {
        throw C9Error(el == nil ? "That point (\(at)) is not inside a window of \(appName(pid))."
            : "Not done: the window that holds \(what) could not be matched to a window on this screen (it may be on another desktop, hidden or moving), so a click at \(at) could go to another window. Click it by id or label without mouse: true, or pass foreground: true.")
    }
    Companion.shared.show(at: p, shortCaption(verb, info), in: pid)
    guard try BG.click(pid: pid, win: win, at: p, button: button, count: count) else { throw C9Error("Could not create the click event.") }
    return done("clicked \(what) at \(at)\(inside) in the background (delivery is not confirmed: check with wait or see)") + t.note
}

// MARK: - type

private func axRange(_ location: Int, _ length: Int) -> AXValue? {
    var r = CFRange(location: location, length: length)
    return AXValueCreate(.cfRange, &r)
}

private func axRangeOf(_ v: AnyObject?) -> CFRange? {
    guard let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
    var r = CFRange()
    return AXValueGetValue(v as! AXValue, .cfRange, &r) ? r : nil
}

/// Puts the text cursor at the end of a field's text. `onlyIfAllSelected`: only when the whole text is selected,
/// which is what a field does when it is given the keyboard focus (typing would then replace all of it).
@discardableResult
func caretToEnd(_ el: AXUIElement, onlyIfAllSelected: Bool) -> Bool {
    guard let v = axString(el, "AXValue"), !v.isEmpty, let end = axRange(v.utf16.count, 0) else { return false }
    if onlyIfAllSelected {
        guard let sel = axRangeOf(axAttr(el, "AXSelectedTextRange")), sel.location == 0, sel.length == v.utf16.count else { return false }
    }
    return axSet(el, "AXSelectedTextRange", end)
}

/// Some apps carry out a change a moment after they have accepted it (a browser hands it to the page first). Judged at
/// once it counts as ignored, and the same text would go in a second time. Looks again for up to `ms` milliseconds.
@discardableResult
func soon(within ms: Double = 200, _ test: () -> Bool) -> Bool {
    let t0 = nowNs()
    while !test() {
        if msSince(t0) >= ms { return false }
        usleep(8000)
    }
    return true
}

/// Where the keyboard focus is once `el` has been given it.
private func focusAfterGiving(_ el: AXUIElement, _ pid: pid_t) throws -> (AXUIElement, ElInfo)? {
    soon { if case .element(let f, _) = focusOf(pid) { return sameControl(f, el) }; return false }
    return try requireNonSecureFocus(pid)
}

func windowOf(_ el: AXUIElement?, pid: pid_t) -> AXUIElement? {
    if let el, let w = axElement(el, "AXWindow") { return w }
    let app = appElement(pid)
    return axElement(app, "AXFocusedWindow") ?? axElement(app, "AXMainWindow") ?? (axAttr(app, "AXWindows") as? [AXUIElement])?.first
}

private func bgKey(pid: pid_t, el: AXUIElement?, code: CGKeyCode, flags: CGEventFlags, name: String, times: Int = 1,
                   window: AXUIElement? = nil, cancelled: (() -> Bool)? = nil) throws {
    let winEl = window ?? windowOf(el, pid: pid)
    let winID = BG.windowID(pid: pid, of: winEl)
    let shift = flags.contains(.maskShift)
    var ch = keyChars[name] ?? name
    if name.hasPrefix("f"), let n = Int(name.dropFirst()), (1...12).contains(n), let u = UnicodeScalar(0xF703 + n) { ch = String(u) }
    // A character key carries what that key types in the active keyboard layout.
    if name.count == 1 { ch = KeyLayout.character(of: code, shift: shift) ?? (shift ? shifted(name) : name) }
    var chars = ch
    // While Command is held a key can stand for another character (on a Russian layout ⌘ + м is ⌘V). Apps match
    // shortcuts against that one, and against what the key types.
    if flags.contains(.maskCommand), name.count == 1, let c = KeyLayout.commandCharacter(of: code, shift: shift) { chars = c }
    if flags.contains(.maskControl), !flags.contains(.maskCommand), name.count == 1,
       let u = name.unicodeScalars.first, (97...122).contains(u.value), let ctl = UnicodeScalar(u.value - 96) { chars = String(ctl) }
    let typed = KeyLayout.text(for: name, flags)
    try BG.withMainWindow(pid: pid, window: winEl) {
        for i in 0..<times {
            if i > 0 { partDone = true }
            try between("\(i) of \(times) presses were made.", cancelled, pid)
            if let typed { try BG.typeKeys(pid: pid, winID: winID, text: typed) }
            else { try BG.key(pid: pid, winID: winID, code: code, flags: flags, chars: chars, charsIgnoring: ch) }
        }
    }
}

/// Return in the background: the field's own confirm action when it has one, else the key itself. The key goes
/// to whatever has the keyboard focus in the app, so for a control that was judged it must be that control.
private func bgReturn(pid: pid_t, el: AXUIElement?, name: String) throws {
    if Safety.shared.stopped { throw C9Error(stopText) }
    if let el, axActions(el).contains("AXConfirm"), perform(el, "AXConfirm") { return }
    if let el {
        var focus = try requireNonSecureFocus(pid)
        if focus.map({ !sameControl($0.0, el) }) ?? true {
            axSet(el, "AXFocused", kCFBooleanTrue)
            focus = try focusAfterGiving(el, pid)
        }
        guard let (fe, _) = focus, sameControl(fe, el) else {
            let on = focus.map { describe($0.1, pid: pid) } ?? "something Claude9 cannot name"
            throw C9Error("Return was not pressed: the keyboard focus in \(appName(pid)) is on \(on), not on \(name), so the key would have gone there. What was typed before it stays.")
        }
    }
    try bgKey(pid: pid, el: el, code: 36, flags: [], name: "return")
}

/// Before real key presses: the keyboard must really be in `pid`. Claude9's own field gives it up first, unless the
/// person is writing in it: then their words come first, and they are probably about this very task.
func realKeyboardReady(_ pid: pid_t, _ c: Ctx, _ sofar: String = "Nothing was typed.") throws {
    if uiEnabled {
        let t0 = nowNs()
        while true {
            let state: Int = DispatchQueue.main.sync {
                if Island.menuOpen { return 1 }
                if !Bar.shared.hasKeyboard { return 0 }
                if Bar.shared.hasDraft || Activity.takenAge < 0.3 { return 1 }
                return Bar.shared.releaseKeyboard() ? 2 : 0
            }
            if state == 0 { break }
            if state == 2 { usleep(80_000); break }
            if msSince(t0) > 30_000 {
                throw C9Error("Not done: the user is writing in Claude9's own field, and real key presses would land in it. \(sofar)")
            }
            usleep(50_000)
            try stillAllowed(c)
        }
    }
    let t0 = nowNs()
    while true {
        if case .element(let app) = axLookup(systemWide, "AXFocusedApplication"), axPid(app) == pid { return }
        if msSince(t0) > 350 { throw C9Error("Not done: the keyboard is not in \(appName(pid)) right now (another app or panel has it). \(sofar)") }
        usleep(12_000)          // an app that has just come to the front takes a moment to get it
    }
}

let secureInputRefusal = "Not done: macOS reports that secure keyboard input is on, which normally means a password field has the keyboard (or an app such as Terminal has Secure Keyboard Entry turned on). Claude9 does not type then; ask the user to type it themselves."

private let pageKeys = C9Error("Not typed: the keyboard focus is on the page itself, not in a text field, so the characters would act as the page's keyboard shortcuts. Name the text field by id or label.")

/// Text as key events, a few characters at a time. They go to whatever has the keyboard focus in the app, and a page can
/// move that while a long text goes in (into a password field, for one): it is asked for again before every piece.
private func typePieces(_ text: String, pid: pid_t, winID: CGWindowID, focus: (el: AXUIElement, info: ElInfo)?, cancelled: (() -> Bool)?) throws {
    if let bad = keyTextProblem(text) {         // looked for in all of it before the first piece goes out
        throw C9Error("Not typed: the text contains \(bad), which would be pressed as a key here. Use the key tool for Tab, Return and other keys.")
    }
    var rest = Substring(text), sent = 0
    while !rest.isEmpty {
        if sent > 0 {
            func stop(_ why: String) -> C9Error { C9Error("Stopped after \(sent) of \(text.count) characters: \(why).") }
            try between("\(sent) of \(text.count) characters are there.", cancelled, pid)
            var at = focusOf(pid)
            soon(within: 1000) { if case .unknown = at { at = focusOf(pid) }; if case .unknown = at { return false }; return true }        // it may be busy
            switch at {
            case .element(let f, let i):
                if i.secure { throw stop("the keyboard focus has moved into a password field") }
                // A list of suggestions can have the focus while the keys still go to the field: only another text field counts.
                if let focus, strayed(f, i, from: focus.el, focus.info, text, pid) { throw stop("the keyboard focus has moved to \(describe(i, pid: pid))") }
            case .none: break
            case .unknown: throw stop("\(appName(pid)) no longer answers where the keyboard focus is")
            }
        }
        var piece = rest.prefix(16)
        while piece.utf16.count > 16, piece.count > 1 { piece.removeLast() }
        try BG.typeKeys(pid: pid, winID: winID, text: String(piece), cancelled: cancelled)
        sent += piece.count
        rest = rest.dropFirst(piece.count)
    }
}

/// Empties a field and makes sure that it is empty. Returns how it was done.
private func emptyField(_ el: AXUIElement?, _ info: ElInfo?, pid: pid_t, name: String) throws -> String {
    guard let el, let info else { throw C9Error("Not done: \(appName(pid)) names no control with the keyboard focus, so there is nothing to empty. Name the field by id or label.") }
    let old = axString(el, "AXValue")
    if old == "" { return "it was empty already" }
    func empty() -> Bool { axString(el, "AXValue") == "" }
    if axSettable(el, "AXValue"), axSet(el, "AXValue", "" as CFString) {
        if old == nil { return "cleared, not read back" }
        if soon(empty) { return "cleared" }
    }
    // Select All and Delete, as a person would, but only in a text field that has the keyboard focus for certain.
    if old != nil, textRoles.contains(info.role) {
        if !axBool(el, "AXFocused") { axSet(el, "AXFocused", kCFBooleanTrue) }
        if let (f, _) = try focusAfterGiving(el, pid), sameControl(f, el) {
            let win = windowOf(el, pid: pid), winID = BG.windowID(pid: pid, of: win)
            try BG.withMainWindow(pid: pid, window: win) {
                try BG.key(pid: pid, winID: winID, code: KeyLayout.selectAllKey, flags: .maskCommand, chars: "a", charsIgnoring: "a")
                try BG.key(pid: pid, winID: winID, code: 51, flags: [], chars: "\u{7f}", charsIgnoring: "\u{7f}")
            }
            if soon(empty) { return "cleared with key events" }
        }
    }
    throw C9Error("\(name) was not emptied: \(appName(pid)) did not take an empty text while in the background. Pass foreground: true to do it with the real keyboard; the app then comes to the front.")
}

/// Puts text into a control without the real keyboard. Returns how it was done.
private func insert(_ text: String, into el: AXUIElement?, info: ElInfo?, pid: pid_t, replace: Bool, name: String,
                    cancelled: (() -> Bool)? = nil) throws -> String {
    if Safety.shared.stopped { throw C9Error(stopText) }
    var focusedByUs = false
    if let el {
        var patience = 200.0        // an app that has just let one change pass is not waited for again
        if replace, axSettable(el, "AXValue") {
            let orig = axString(el, "AXValue")
            if axSet(el, "AXValue", text as CFString) {
                var now: String?
                patience = soon { now = axString(el, "AXValue"); return now == nil || now == text || now != orig } ? 200 : 0
                guard let now else { return "value set through Accessibility, not read back" }
                if now == text { return "value replaced through Accessibility" }
                if let orig, now != orig { return "value set through Accessibility; the control reformatted it, so it does not show exactly the text given" }
            }
        }
        if !axBool(el, "AXFocused") { focusedByUs = axSet(el, "AXFocused", kCFBooleanTrue) }
        if axSettable(el, "AXSelectedText") {
            let before = axString(el, "AXValue")
            var mode = replace ? "value replaced" : "inserted at the cursor", ready = true
            if replace {
                // (Where the old text cannot be selected, the new one would only be put beside it.)
                ready = before == "" || before.flatMap { axRange(0, $0.utf16.count) }.map { axSet(el, "AXSelectedTextRange", $0) } ?? false
            } else if focusedByUs, let before, !before.isEmpty, let sel = axRangeOf(axAttr(el, "AXSelectedTextRange")),
                      sel.location == 0, sel.length == before.utf16.count, let end = axRange(before.utf16.count, 0) {
                // A field that is given the focus selects all of its text, and typing would then replace it.
                // That was not asked for: the text goes at the end.
                axSet(el, "AXSelectedTextRange", end)
                mode = "appended"
            }
            if ready, axSet(el, "AXSelectedText", text as CFString) {
                var after: String?
                if before != nil { soon(within: patience) { after = axString(el, "AXValue"); return after != before || (replace && after == text) } }
                guard let before, let after else { return "\(mode) through Accessibility, not read back" }
                if after != before || (replace && after == text) { return "\(mode) through Accessibility" }
                // Accepted but nothing changed (some apps do this): fall through to key events.
            }
        }
    }
    // Key events go to whichever control has the keyboard focus in the app. That must not be a password field,
    // and when a control was named it must be that control.
    let focus = try focusedByUs ? el.flatMap { try focusAfterGiving($0, pid) } : requireNonSecureFocus(pid)
    if let el, let (fe, fi) = focus, !sameControl(fe, el) {
        throw C9Error("Not done: \(name) does not take text through Accessibility and did not take the keyboard focus (the focus is on \(describe(fi, pid: pid))), so key presses would go to that other control. Nothing was typed. Click the field first, then type without naming a control.")
    }
    if replace, !(info.map { textRoles.contains($0.role) } ?? false) {
        throw C9Error("Not done: the text there cannot be replaced through Accessibility, and Claude9 presses Select All only in text fields. Select the old text first, or type without replace.")
    }
    let before = el.flatMap { axString($0, "AXValue") }
    let winEl = windowOf(el, pid: pid)
    let winID = BG.windowID(pid: pid, of: winEl)
    try BG.withMainWindow(pid: pid, window: winEl) {
        if replace { try BG.key(pid: pid, winID: winID, code: KeyLayout.selectAllKey, flags: .maskCommand, chars: "a", charsIgnoring: "a") }
        try typePieces(text, pid: pid, winID: winID, focus: el.flatMap { e in info.map { (e, $0) } } ?? focus, cancelled: cancelled)
    }
    guard let el, let before else { return "sent as key events, not read back" }
    let t0 = nowNs()
    while msSince(t0) < 600 {           // (a busy app shows it late, and what counts as lost here is typed again)
        if let after = axString(el, "AXValue"), after != before || (replace && after == text) { return "sent as key events" }
        usleep(10_000)
    }
    if let info, case .element(let f, let i) = focusOf(pid), textRoles.contains(i.role), !sameControl(f, el), !strayed(f, i, from: el, info, text, pid) {
        return "sent as key events" + (i.label == info.label ? "" : "; they went into \(describe(i, pid: pid))")
    }
    throw C9Error("The text did not arrive: \(appName(pid)) ignored typing while in the background (the control's value did not change). Pass foreground: true to type with the real keyboard; the app then comes to the front.")
}

private func type(_ a: [String: Any], _ c: Ctx) throws -> String {
    guard let raw = a["text"] as? String else { throw C9Error("type needs text.") }
    let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    for u in text.unicodeScalars where u.value != 0x0A && u.value != 0x09 {
        if u.value < 0x20 || u.value == 0x7F || (0xF700...0xF7FF).contains(u.value) {
            throw C9Error("type takes text only: it contains the control character U+\(String(u.value, radix: 16, uppercase: true)). Use key for Return, Tab, Delete, Escape and the arrow keys.")
        }
    }
    let enter = flag(a["enter"]), replace = flag(a["replace"])
    let base = try targetPid(a, c)
    try mayRead(base)
    let r = try resolve(a, base: base, c)
    let pid = r?.host ?? base
    try begin(pid, a)
    try ClaudeApps.mayType(pid)
    defer { Engine.shared.didAct(pid) }
    let passwordRefusal = C9Error("Not done: this is a password field. Claude9 does not type passwords; ask the user to type it themselves.")

    // Where the text goes: a named control, a point that is clicked first, or whatever has the keyboard focus.
    var el: AXUIElement?, info: ElInfo?, clickAt: CGPoint?, clickJudged: AXUIElement?, clickInfo: ElInfo?, explicit = false, nowhere = false
    var risks: [Risk] = []
    if let r, let e = r.el {
        let i = elInfo(e)
        guard i.ok else { throw gone(pid) }
        try liveFrame(e, pid)
        if let id = r.id, a["id"] != nil { try checkSame(id, i, c) }
        el = e; info = i; explicit = true
    } else if let p = r?.point {
        switch axHit(appElement(pid), p) {
        case .element(let h):
            let i = elInfo(h)
            if !i.ok { throw C9Error(unreadPoint) }
            else if textRoles.contains(i.role) || i.secure { el = h; info = i; explicit = true }
            else if buttonRoles.contains(i.role) {
                throw C9Error("Not done: there is a \(i.role.dropFirst(2)) “\(clean(i.label, 40))” at that point, not a text control. Use click to press it.")
            } else {
                try ClaudeApps.mayPress(pid, h, i)
                clickAt = p; clickJudged = h
                if let rk = elementRisk(h, i) { risks.append(Risk(kind: rk.kind, why: "typing there starts with a click, and \(rk.why)", app: rk.app, asksBack: rk.asksBack)) }
                if let rk = try foreignRisk(h, host: pid) { risks.append(rk) }
                clickInfo = i
            }
        case .none: clickAt = p
        case .unknown: throw C9Error(unreadPoint)
        }
    } else {
        switch focusOf(pid) {
        case .element(let e, let i): el = e; info = i
        case .none: nowhere = true
        case .unknown:
            throw C9Error("Not done: \(appName(pid)) did not answer when asked where the keyboard focus is, so a password field cannot be ruled out. Try again, or name the control by id or label.")
        }
    }
    if let info {
        if info.secure { throw passwordRefusal }
        if buttonRoles.contains(info.role) {
            throw C9Error(explicit ? "Not done: \(describe(info, pid: pid)) is not a text control. Use click to press it."
                                   : "Not done: the keyboard focus in \(appName(pid)) is on \(describe(info, pid: pid)), not in a text control. Click the text field first, or name it by id or label.")
        }
    }
    let whereText = explicit ? describe(info!, pid: pid)
        : clickAt.map { "whatever takes the keyboard after a click at \(Int($0.x)),\(Int($0.y)) in \(appName(pid))" } ?? (nowhere ? appName(pid) : "the focused control in \(appName(pid))")
    // Not refused: an app without Accessibility can only be typed into like this. But it has to be said.
    let lost = nowhere ? "\(appName(pid)) names no control with the keyboard focus" : ""
    let multiline = info?.role == "AXTextArea"
    let pressesReturn = enter || (text.contains("\n") && !multiline)
    if pressesReturn, let rk = keyRisk(code: 36, flags: [], name: "return", pid: pid, target: el) { risks.insert(rk, at: 0) }
    // What stands in a field that is to be sent is looked at before anything has to be waited for: the weighing of their words, their answer, or their own typing.
    let held = risks.contains { $0.kind.whole == .send } && (Permit.shared.waits || typing(in: pid) || Safety.shared.confirmAll || !Safety.shared.open(risks).isEmpty) ? el.flatMap { axString($0, "AXValue") } : nil
    if let el, let info, !textRoles.contains(info.role) {
        if explicit, let rk = elementRisk(el, info) { risks.append(rk) }
        if !explicit, info.role == "AXWebArea" || isBrowser(pid) { throw pageKeys }
    }
    if let el, let rk = try foreignRisk(el, host: pid) { risks.append(rk) }
    if let r = appRisk(pid, .type, info) { risks.append(r); if r.kind == .shell { risks += commandRisks(text, app: pid, field: info?.label ?? "") } }
    let asks = !Safety.shared.open(risks).isEmpty || Safety.shared.confirmAll
    var action = "type \(text.count) characters into \(whereText)"
    if asks, replace {          // whoever says yes has to know that what is there now goes away
        let now = el.flatMap { axString($0, "AXValue") }.map { " (now \($0.count) characters)" } ?? ""
        action = text.isEmpty ? "delete all text in \(whereText)\(now)" : "replace all text in \(whereText)\(now) with \(text.count) characters"
    }
    action += (pressesReturn ? " and press Return" : "") + (nowhere ? " (\(lost))" : "")
    let clickFrame = asks ? clickJudged.flatMap(axFrame) : nil, alone = asks && clickAt != nil && isAlone(clickInfo, pid)
    let waited = try Safety.shared.gate(action, risks: risks, cancelled: c.cancelled, shown: text, inside: { [el] in inDialog(el ?? clickJudged) })
    func showCursor() { if Companion.shared.active, let p = clickAt ?? el.flatMap(axFrame)?.center { Companion.shared.show(at: p, "typing", in: pid) } }
    /// Each Return after the first can meet something new: a form that was sent, a dialog that opened. So can the first
    /// one, when there was a question or a wait before it, or a long text.
    func requireSameReturn(_ sofar: String) throws {
        if let rk = keyRisk(code: 36, flags: [], name: "return", pid: pid, target: el), !risks.contains(where: rk.same) {
            throw C9Error("Return was not pressed: \(rk.why), which was not so when this step began. \(sofar)")
        }
    }

    /// After a click that was made only to put the cursor somewhere: what has the keyboard focus now decides
    /// where the text goes and what Return does. Asks again when that brings a risk that was not approved.
    func adoptFocus(_ p: CGPoint) throws {
        guard let (fe, fi) = try requireNonSecureFocus(pid) else { el = nil; info = nil; return }
        // The focus counts only if it is where the click was. Otherwise the click did not move it, and the text
        // would go into whatever had the keyboard before.
        guard axFrame(fe)?.insetBy(dx: -4, dy: -4).contains(p) ?? false || clickJudged.map({ sameControl(fe, $0) }) ?? false else {
            throw C9Error("Not done: the click at \(Int(p.x)),\(Int(p.y)) did not put the keyboard there (the focus is on \(describe(fi, pid: pid))). Nothing was typed. Name the text field by id or label.")
        }
        if buttonRoles.contains(fi.role) {
            throw C9Error("Not done: the click at \(Int(p.x)),\(Int(p.y)) put the keyboard focus on \(describe(fi, pid: pid)), not in a text control. Nothing was typed.")
        }
        var late: [Risk] = []
        if pressesReturn, let rk = keyRisk(code: 36, flags: [], name: "return", pid: pid, target: fe), !risks.contains(where: rk.same) { late.append(rk) }
        if !textRoles.contains(fi.role), let rk = elementRisk(fe, fi), !risks.contains(where: { $0.why.hasSuffix(rk.why) }) { late.append(rk) }
        if !textRoles.contains(fi.role), fi.role == "AXWebArea" || isBrowser(pid) { throw pageKeys }
        if !late.isEmpty {
            try Safety.shared.gate("\(action) (the keyboard focus is now on \(describe(fi, pid: pid)))",
                                   risks: late, cancelled: c.cancelled, shown: text)
            // The answer can take a while: the focus must still be where it was.
            guard let (again, i) = try requireNonSecureFocus(pid), CFEqual(again, fe), i.label == fi.label else {
                throw C9Error("Not done: the keyboard focus moved while this step was waiting. Nothing was typed.")
            }
            risks += late; el = fe
            if pressesReturn { try requireSameReturn("Nothing was typed.") }
        }
        el = fe; info = fi
    }

    let before = nowNs()
    try yieldToUser(pid, c)
    if asks || waited || msSince(before) > 5 {       // the person was asked or was typing, or their words were weighed first: what was judged above may have changed
        try mayAct(pid)
        try ClaudeApps.mayType(pid)
        if let p = clickAt { clickJudged = try stillJudged(clickJudged, clickInfo, risks, at: p, was: clickFrame, alone: alone, pid: pid) }
        else {
            if let el, let info { try stillJudged(el, info, explicit ? risks : nil, pid: pid) }
            // (A chat has one field for everybody: it can hold a draft for somebody else now, and that would go out.)
            if let held, let el, axString(el, "AXValue") != held { throw C9Error("Not done: there is another text in \(whereText) now than when this step began. Nothing was typed. Look again.") }
            if pressesReturn { try requireSameReturn("Nothing was typed.") }
        }
        Engine.shared.markAction(pid)
    }
    if let p = clickAt {       // put the cursor there first
        if isChromium(pid) { throw C9Error("Not done: \(appName(pid)) ignores background clicks at a point. Give the text field's id or label, or pass foreground: true.") }
        guard let win = deliveryWindow(pid: pid, at: p, judged: clickJudged) else {
            throw C9Error("That point is not inside a window of \(appName(pid)) that Claude9 can address on this screen.")
        }
        guard try BG.click(pid: pid, win: win, at: p, button: "left", count: 1) else { throw C9Error("Could not create the click event.") }
        usleep(50_000)
        try adoptFocus(p)
    }
    showCursor()
    var how = "nothing to type"
    let parts = info?.role == "AXTextArea" ? [text] : text.components(separatedBy: "\n")
    var returns = 0
    let judged = nowNs()
    func pressReturn(after lines: Int) throws {
        if returns > 0 { usleep(30_000) }
        try between("\(lines) of \(parts.count) lines are there.", c.cancelled, pid)
        if returns > 0 || msSince(judged) > 100 { try requireSameReturn("It stopped after \(lines) of \(parts.count) lines.") }
        if !risks.isEmpty, let el, let info {
            let now = elInfo(el)
            if strayed(el, now, from: el, info, parts[lines - 1], pid) { throw C9Error("Return was not pressed: that field is \(describe(now, pid: pid)) now. What was typed before it stays.") }
        }
        try bgReturn(pid: pid, el: el, name: whereText)
        returns += 1; partDone = true
    }
    for (i, part) in parts.enumerated() {
        if Safety.shared.stopped { throw C9Error(stopText) }
        try between("\(i) of \(parts.count) lines are there.", c.cancelled, pid)
        if !part.isEmpty { how = try insert(part, into: el, info: info, pid: pid, replace: replace && i == 0, name: whereText, cancelled: c.cancelled) }
        else if replace && i == 0 { how = try emptyField(el, info, pid: pid, name: whereText) }
        if i < parts.count - 1 { try pressReturn(after: i + 1) }
    }
    if enter { try pressReturn(after: parts.count) }
    if returns == 0, clickAt == nil { Engine.shared.onlyTyped(pid) }
    return done("typed \(text.count) characters into \(whereText) (\(how)\(pressesReturn ? ", then Return" : ""))"
        + (nowhere ? ", but \(lost), so the text may not have arrived" : "")) + (r?.note ?? "")
}

// MARK: - key

/// The emergency stop and Claude9's own field are opened by the person, never by Claude.
func notOwnShortcut(code: CGKeyCode, _ combo: String, cmd: Bool, ctrl: Bool, opt: Bool) throws {
    if (code == KeyLayout.stopKey.code && cmd && ctrl && opt) || (code == 49 && ctrl && !cmd) {
        throw C9Error("Not done: \(combo) is one of Claude9's own shortcuts. It is pressed by the person, not by Claude.")
    }
}

/// Paste is known by its key as well as by its name: on a non-Latin layout ⌘V is written with another letter.
/// ⌃Y puts back the text last cut with ⌃K, in every Mac text field.
func isPaste(code: CGKeyCode, name: String, cmd: Bool, ctrl: Bool) -> Bool {
    (cmd && (name == "v" || code == CGKeyCode(kVK_ANSI_V) || KeyLayout.commandKey("v") == code))
        || (ctrl && !cmd && (name == "y" || code == CGKeyCode(kVK_ANSI_Y)))
}

private func key(_ a: [String: Any], _ c: Ctx) throws -> String {
    guard let combo = a["keys"] as? String else { throw C9Error("key needs keys.") }
    let (code, flags, name) = try parseCombo(combo)
    let n = min(max(int(a["repeat"]) ?? 1, 1), 100)
    let pid = try targetPid(a, c)
    try begin(pid, a)
    try ClaudeApps.mayType(pid, code: code, name: name, flags: flags)
    defer { Engine.shared.didAct(pid) }
    let cmd = flags.contains(.maskCommand), ctrl = flags.contains(.maskControl), opt = flags.contains(.maskAlternate)
    try notOwnShortcut(code: code, combo, cmd: cmd, ctrl: ctrl, opt: opt)
    // Letters, digits and symbols are text, and so is what ⌘V pastes: a password field gets none of it.
    let printable = (name.count == 1 || name == "space") && !cmd && !ctrl
    let paste = isPaste(code: code, name: name, cmd: cmd, ctrl: ctrl)
    if paste { try KeptOut.mayTake(c, pasting: true) }
    // A character key is logged as that, not by name: pressed one at a time they would spell out what was typed.
    let shownKey = printable ? "a character key" : combo
    let times = n > 1 ? " ×\(n)" : ""
    var risks: [Risk] = []
    if paste { risks += pastedRisks(pid) }
    if let r = keyRisk(code: code, flags: flags, name: name, pid: pid, times: n) { risks.append(r) }
    if printable || paste || code == 36 || code == 76, let r = appRisk(pid, .type, nil) { risks.append(r) }
    // What the key goes to is looked at before the person is asked. And before their words are weighed (open), when that is still to
    // come, or before they pause in their own typing: it can take seconds, and the keyboard can be somewhere else then.
    let waits = !risks.isEmpty && (Permit.shared.waits || typing(in: pid)), looks = waits || Safety.shared.confirmAll || !Safety.shared.open(risks).isEmpty
    let copied = paste && looks ? NSPasteboard.general.changeCount : nil
    let stays = looks ? keyboardStays(pid, sends: risks.contains { $0.kind.whole == .send }) : { true }
    let willAsk = waits ? !Safety.shared.open(risks).isEmpty || Safety.shared.confirmAll : looks
    let waited = try Safety.shared.gate("press \(shownKey)\(times) in \(appName(pid))", risks: risks,
                           cancelled: c.cancelled, shown: !willAsk ? nil : printable ? "the key: \(combo)" : paste ? clipboardPreview() : nil)
    let before = nowNs()
    try yieldToUser(pid, c)
    if willAsk || waited || msSince(before) > 5 {
        try mayAct(pid)
        try ClaudeApps.mayType(pid, code: code, name: name, flags: flags)
        // A dialog can have opened meanwhile, and the key would press its button now.
        if let r = keyRisk(code: code, flags: flags, name: name, pid: pid, times: n), !risks.contains(r) {
            throw C9Error("Not done: \(r.why), which was not so when this step began. Look with see before going on.")
        }
        if !stays() { throw C9Error("Not done: \(keyboardChanged) Nothing was pressed. Look again.") }
        try sameClipboard(copied)
        Engine.shared.markAction(pid)
    }
    let copy = KeptOut.willCopy(cmd && ["c", "x"].contains(name)); defer { KeptOut.copied(copy, in: bundleId(pid)) }
    let winEl = windowOf(nil, pid: pid)
    // Return, Space and Delete act on whatever has the keyboard focus, and one press can change what that is:
    // they are pressed one at a time, and each is judged again.
    let oneByOne = n > 1 && [36, 76, 49, 51, 117].contains(Int(code))
    if printable || paste { try requireNonSecureFocus(pid) }
    if Companion.shared.active, let f = winEl.flatMap(axFrame) { Companion.shared.show(at: CGPoint(x: f.midX - 40, y: f.minY + 36), printable ? "key" : combo, in: pid) }
    if n == 1 && flags.isEmpty && code == 36, case .element(let focused, _) = focusOf(pid),
       axActions(focused).contains("AXConfirm"), perform(focused, "AXConfirm") {
        return done("pressed return in \(appName(pid)) (the field's confirm action)")
    }
    if oneByOne {
        for i in 0..<n {
            if i > 0 {
                partDone = true
                usleep(30_000)
                try stillAllowed(c)
                try between("\(i) of \(n) presses were made.", c.cancelled, pid)
                if let r = keyRisk(code: code, flags: flags, name: name, pid: pid, times: n), !risks.contains(r) {
                    throw C9Error("Stopped after \(i) of \(n) presses: \(r.why), which was not so when this step began. Look with see before going on.")
                }
            }
            if name == "space" { try requireNonSecureFocus(pid) }
            try bgKey(pid: pid, el: nil, code: code, flags: flags, name: name, cancelled: c.cancelled)
        }
    } else {
        try bgKey(pid: pid, el: nil, code: code, flags: flags, name: name, times: n, window: winEl, cancelled: c.cancelled)
    }
    return done("pressed \(shownKey)\(times) in \(appName(pid)) (delivered to that app only)")
}

// MARK: - scroll

func scrollArea(from el: AXUIElement?) -> AXUIElement? {
    var cur = el
    for _ in 0..<40 {           // web pages are nested deep
        guard let e = cur else { return nil }
        if axString(e, "AXRole") == "AXScrollArea" { return e }
        cur = axElement(e, "AXParent")
    }
    return nil
}

/// The largest scroll area in a window.
func mainScrollArea(in root: AXUIElement) -> AXUIElement? {
    var queue = [root], best: AXUIElement?, bestArea: CGFloat = 0, visited = 0
    while !queue.isEmpty && visited < 400 {
        let e = queue.removeFirst(); visited += 1
        if axString(e, "AXRole") == "AXScrollArea", let f = axFrame(e), f.width * f.height > bestArea { best = e; bestArea = f.width * f.height }
        if let kids = axAttr(e, "AXChildren") as? [AXUIElement] { queue.append(contentsOf: kids.prefix(40)) }
    }
    return best
}

/// The innermost scroll area at a point of a window, for when the app does not say what is there.
private func scrollArea(in root: AXUIElement, at p: CGPoint) -> AXUIElement? {
    var queue = [root], best: AXUIElement?, bestArea = CGFloat.greatestFiniteMagnitude, visited = 0
    while !queue.isEmpty && visited < 400 {
        let e = queue.removeFirst(); visited += 1
        if axString(e, "AXRole") == "AXScrollArea" {
            guard let f = axFrame(e), f.contains(p) else { continue }
            if f.width * f.height < bestArea { best = e; bestArea = f.width * f.height }
        }
        if let kids = axAttr(e, "AXChildren") as? [AXUIElement] { queue.append(contentsOf: kids.prefix(40)) }
    }
    return best
}

private func scroll(_ a: [String: Any], _ c: Ctx) throws -> String {
    guard let dir = a["direction"] as? String, ["up", "down", "left", "right"].contains(dir) else {
        throw C9Error("scroll needs direction: up, down, left or right.")
    }
    let base = try targetPid(a, c)
    try mayRead(base)
    let r = try resolve(a, base: base, c)
    let pid = r?.host ?? base
    try begin(pid, a)
    defer { Engine.shared.didAct(pid) }
    var el = r?.el, p = r?.point
    if let e = el {
        p = try clickPoint(e, id: r?.id, pid: pid)
    } else if let pt = p, case .element(let h) = axHit(appElement(pid), pt) {
        el = h
    }
    if let el { _ = try foreignRisk(el, host: pid) }
    try Safety.shared.gate("scroll \(dir) in \(appName(pid))", risks: [], cancelled: c.cancelled, inside: { [el] in inDialog(el) || keyboardInDialog(pid) })
    let lines = min(max(int(a["amount"]) ?? 5, 1), 400)
    let pages = num(a["pages"]).map { min(max($0, 0.05), 50) }
    let horizontal = dir == "left" || dir == "right", forward = dir == "down" || dir == "right"
    // One measure on every route: a line is 40 points, a page is nine tenths of what is visible.
    func length(_ r: CGRect?) -> Double? { r.map { Double(horizontal ? $0.width : $0.height) } }
    func points(_ visible: Double?) -> Double { pages.map { $0 * 0.9 * (visible ?? 440) } ?? Double(lines) * 40 }
    if let id = r?.id, a["id"] != nil, let el { try checkSame(id, elInfo(el), c) }

    // 1. The scroll area's own scroll bar.
    var area = scrollArea(from: el)
    if area == nil, el == nil, let pt = r?.point {
        area = windowOf(nil, pid: pid).flatMap { scrollArea(in: $0, at: pt) }
        if area == nil {
            throw C9Error("Not done: \(appName(pid)) reports nothing that scrolls at \(Int(pt.x)),\(Int(pt.y)). Leave x and y out to scroll the main area of its window, or pass foreground: true to turn the wheel there.")
        }
    } else if area == nil, el == nil, let w = windowOf(nil, pid: pid) {
        var focused: AXUIElement?
        if case .element(let f, _) = focusOf(pid) { focused = f }
        area = scrollArea(from: focused) ?? mainScrollArea(in: w)
    }
    let pageAction = "AXScroll\(dir.prefix(1).uppercased() + dir.dropFirst())ByPage"
    func ownBar(_ a: AXUIElement) -> AXUIElement? {
        axElement(a, horizontal ? "AXHorizontalScrollBar" : "AXVerticalScrollBar").flatMap { axSettable($0, "AXValue") ? $0 : nil }
    }
    var bar = area.flatMap(ownBar)
    // A small text box in a long form has no bar of its own: then what is around it scrolls, as it does under the wheel.
    for _ in 0..<5 where bar == nil {
        guard let a = area, ![el, a].compactMap({ $0 }).contains(where: { axActions($0).contains(pageAction) }),
              let outer = scrollArea(from: axElement(a, "AXParent")) else { break }
        area = outer; bar = ownBar(outer)
    }
    if let area, let af = axFrame(area) {
        Companion.shared.show(at: p ?? af.center, "scroll \(dir)", in: pid)
        if let bar,
           let v0 = (axAttr(bar, "AXValue") as? NSNumber)?.doubleValue {
            let visible = Double(horizontal ? af.width : af.height)
            // How long the content is: the span of everything the scroll area holds (one document view, or
            // the rows themselves when the document view is not an Accessibility element).
            var content = visible
            if let kids = axAttr(area, "AXContents") as? [AXUIElement], !kids.isEmpty {
                let sample = kids.count <= 300 ? kids : Array(kids.prefix(150)) + Array(kids.suffix(150))
                var lo = Double.greatestFiniteMagnitude, hi = -Double.greatestFiniteMagnitude
                for k in sample {
                    guard let f = axFrame(k), f.width > 0, f.height > 0 else { continue }
                    lo = min(lo, Double(horizontal ? f.minX : f.minY)); hi = max(hi, Double(horizontal ? f.maxX : f.maxY))
                }
                if hi > lo { content = hi - lo }
            }
            let hidden = content > visible + 1 ? content - visible : nil        // how far it can scroll, when that is known
            var frac = hidden.map { points(visible) / $0 } ?? pages.map { $0 * 0.5 } ?? Double(lines) * 0.04
            frac = max(frac, 0.002)
            let v1 = min(max(v0 + (forward ? frac : -frac), 0), 1)
            if abs(v1 - v0) < 1e-6 { return done("already at the \(forward ? "end" : "start"): nothing to scroll \(dir) in \(appName(pid))") }
            // Read at once, a bar that moves a moment later would be scrolled a second time by the page action below.
            var now = v0
            if soon(within: axSet(bar, "AXValue", NSNumber(value: v1)) ? 200 : 0, { now = (axAttr(bar, "AXValue") as? NSNumber)?.doubleValue ?? v0; return abs(now - v0) > 1e-6 }) {
                let far = hidden.map { " by \(Int((abs(now - v0) * $0).rounded())) points" } ?? ""
                return done("scrolled \(dir)\(far) in \(appName(pid)) (now \(Int((now * 100).rounded()))% of the way through)")
            }
        }
    }
    // 2. Page actions that web content offers.
    for cand in [el, area].compactMap({ $0 }) where axActions(cand).contains(pageAction) {
        let visible = length(scrollArea(from: cand).flatMap(axFrame) ?? axFrame(cand)) ?? 440
        let times = max(1, Int((points(visible) / max(visible * 0.9, 1)).rounded()))
        var ok = false
        for i in 0..<times {
            if Safety.shared.stopped { throw C9Error(stopText) }
            try between("\(i) of \(times) pages are done.", c.cancelled, pid)
            ok = perform(cand, pageAction) || ok
        }
        if ok { return done("scrolled \(dir) \(times) page\(times == 1 ? "" : "s") in \(appName(pid))") }
    }
    // There is no third way: macOS drops wheel events that are sent to an app in the background.
    throw C9Error("Could not scroll \(appName(pid)) in the background: there is no scroll bar or page action at that place, and macOS does not deliver wheel events to apps in the background. Scroll another control, or pass foreground: true to scroll with the real pointer.")
}

// MARK: - wait

/// A window (or a sheet on one) that has not been closed. No answer counts as open.
private func stillOpen(_ w: AXUIElement, _ pid: pid_t) -> Bool {
    guard let all = axAttr(appElement(pid), "AXWindows") as? [AXUIElement] else { return true }
    let on = axElement(w, "AXParent")
    return all.contains { CFEqual($0, w) || (on != nil && CFEqual($0, on!)) }
}

private func wait(_ a: [String: Any], _ c: Ctx) throws -> String {
    defer { Engine.shared.waited(blind: a["ms"] != nil) }
    let t0 = nowNs()
    let timeout = min(max(num(a["timeout_ms"]) ?? 3000, 0), 30_000)
    func check() throws {
        if Safety.shared.stopped { throw C9Error(stopText) }
        if c.cancelled() { throw C9Error("cancelled") }
    }
    if let asked = num(a["ms"]) {
        let ms = min(max(asked, 0), 30_000)
        while msSince(t0) < ms { try check(); usleep(5000) }
        return "waited \(Int(ms)) ms" + (asked > 30_000 ? " (capped at 30000 ms)" : "")
    }
    // From here on the app's window is watched, and a locked screen shows nothing.
    func watching() throws {
        try check()
        if ScreenLock.blocked { throw C9Error(ScreenLock.unreadable) }
    }
    try watching()
    var pid = try targetPid(a, c)
    try mayRead(pid)
    if let what = a["user"] as? String, !what.trimmingCharacters(in: .whitespaces).isEmpty {
        let words = { (v: Any?) -> [String] in (v as? [Any] ?? v.map { [$0] } ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty } }
        return try Unfinished.shared.here(what, until: words(a["text"]), gone: words(a["gone"]), pid: pid, seconds: min(max((num(a["timeout_ms"]) ?? 120_000) / 1000, 1), 900), cancelled: c.cancelled)
    }
    let text = a["text"] as? String, gone = a["gone"] as? String
    if text?.isEmpty == true || gone?.isEmpty == true { throw C9Error("wait: text and gone cannot be empty.") }
    let eng = Engine.shared
    // A text too long to keep whole is looked through in full before it counts as not containing something.
    var looked: UInt64 = 0, inPicture = false
    func shows(_ s: Snapshot, _ q: String) -> Bool {
        if s.contains(text: q) || eng.containsInFull(s, q) { return true }
        // In a window that draws its own content the words are in the picture only. (Reading it takes a while: twice a second.)
        if msSince(looked) > 500 { inPicture = Senses.shows(q, s) ?? false; looked = nowNs() }
        return inPicture
    }
    if text != nil || gone != nil {
        var lastSeen = -1, lastPoll: UInt64 = 0, unanswered = 0, partial = false
        // The window in which the text that is to go was last seen: here, or in the list that this client has read.
        var home = gone.flatMap { g in c.conn.lastList(of: pid).flatMap { $0.contains(text: g) ? $0.windowElement : nil } }
        while true {
            try watching()
            try mayRead(pid)        // the person can shut the app in the middle of it
            // Waited for in whatever app is in front: what is waited for may be an app that comes up only now.
            if c.conn.target == 0, a["app"] == nil, eng.frontPid != 0, eng.frontPid != pid, text != nil { pid = eng.frontPid; if try TheirOwn.ask(pid, c) { pid = eng.frontPid }; try mayRead(pid); lastSeen = -1; unanswered = 0; partial = false }
            let ch = eng.changes(pid)
            if ch != lastSeen || nowNs() - lastPoll > 100_000_000 {
                lastSeen = ch; lastPoll = nowNs()
                let (s, _) = eng.see(pid: pid, fresh: true)
                if s.failed {
                    unanswered += 1         // not a picture of the window: it proves nothing either way
                } else {
                    // Matched against what the controls say, not against the printed lines (ids and positions are not text).
                    if let text, shows(s, text) { eng.consumeChanges(pid); return "“\(clean(text, 60))” appeared after \(Int(msSince(t0))) ms" }
                    if s.incomplete { unanswered += 1 }        // what is missing from it may still be there
                    if let gone, shows(s, gone) { home = s.windowElement }
                    else if let gone {
                        // Another window of the app may have the focus now. The text is gone only when its own window says so, or is closed.
                        var s = s
                        if let h = home, let w = s.windowElement, !CFEqual(h, w), stillOpen(h, pid) { s = eng.read(window: h, pid: pid) }
                        if s.failed || s.incomplete || shows(s, gone) { /* proves nothing, or it is still there */ }
                        else if s.truncated { partial = true }      // more controls than were read: its absence is not shown
                        else { eng.consumeChanges(pid); return "“\(clean(gone, 60))” gone after \(Int(msSince(t0))) ms" }
                    }
                }
            }
            if msSince(t0) > timeout {
                var why = "Timed out after \(Int(timeout)) ms waiting for \(text != nil ? "“\(clean(text!, 60))” to appear" : "“\(clean(gone!, 60))” to disappear")."
                if unanswered > 0 { why += " \(appName(pid)) did not answer \(unanswered) of the reads, or only in part." }
                if partial { why += " The window has more controls than are read at once, so its absence could not be confirmed." }
                throw C9Error(why)
            }
            usleep(2000)
        }
    }
    // Any change since just before the last action.
    let noPicture = !eng.hasMarker(pid)
    let base = eng.marker(pid)
    var baseHash: Int?
    let first = eng.see(pid: pid).0
    if !first.failed, !first.incomplete { baseHash = first.hash }
    var lastPoll = nowNs()
    while true {
        try watching()
        try mayRead(pid)
        var changed = eng.changes(pid) != base
        if !changed && nowNs() - lastPoll > 100_000_000 {      // apps that send no notifications
            lastPoll = nowNs()
            let s = eng.see(pid: pid, fresh: true).0
            if !s.failed, !s.incomplete {
                if let b = baseHash { changed = s.hash != b } else { baseHash = s.hash }
            }
        }
        if changed {
            // settle: until 30 ms pass with no further change (at most 500 ms)
            let s0 = nowNs(); var last = eng.changes(pid), quiet = nowNs()
            while msSince(quiet) < 30 && msSince(s0) < 500 {
                usleep(2000)
                if eng.changes(pid) != last { last = eng.changes(pid); quiet = nowNs() }
            }
            eng.consumeChanges(pid)
            return "\(appName(pid)) changed after \(Int(msSince(t0))) ms"
        }
        if msSince(t0) > timeout {
            throw C9Error("No change in \(appName(pid)) within \(Int(timeout)) ms."
                + (noPicture ? " (There was no action in this app before, so only changes from the start of this call counted.)" : ""))
        }
        usleep(2000)
    }
}

// MARK: - screenshot

/// `of`: the app whose window is meant, when the caller knows it already.
/// `part`: only that part of the window or of the screen, as sharp as the display has it.
func screenshot(_ a: [String: Any], _ c: Ctx, of known: pid_t = 0, part: CGRect? = nil) throws -> ToolResult {
    if !CGPreflightScreenCaptureAccess() {
        if !testMode { CGRequestScreenCaptureAccess() }        // a test run does not bring up macOS's question
        throw C9Error("Claude9 has no Screen Recording permission. Ask the user to enable Claude9 in System Settings › Privacy & Security › Screen & System Audio Recording, then restart Claude9.")
    }
    let wide = min(max(int(a["max_width"]) ?? 1280, 320), 4096), maxW = part == nil ? wide : 4096
    var winPid: pid_t = 0, winFrame: CGRect?
    if !flag(a["display"]) && (known != 0 || a["app"] != nil || c.conn.target != 0) {
        winPid = try known != 0 ? known : targetPid(a, c)
        try mayRead(winPid)
        if KeptOut.shares(winPid) { throw C9Error("Not done: \(KeptOut.noPicture(appName(winPid)))") }
        winFrame = windowOf(nil, pid: winPid).flatMap(axFrame)
        if winFrame == nil { throw C9Error("\(appName(winPid)) has no window to capture. Use open_app, or display: true.") }
        if Engine.shared.see(pid: winPid).0.withheld {
            throw C9Error("Not done: part of that window belongs to an app that holds passwords, so Claude9 takes no picture of it. see lists the rest of it.")
        }
    }
    // A picture of the whole screen shows every app that has a window there.
    if winPid == 0 { for p in Set(Screen.windows().filter { $0.layer == 0 }.map(\.pid)) { c.conn.read(of: p) } }
    // … but another program gets those that hold the person's own only when they have let it in: they are left out of its picture.
    let shut = winPid == 0 && !TheirOwn.open(c.conn) ? TheirOwn.onScreen() : []
    // The live view has it already, when it shows just that and is up to date.
    if shut.isEmpty, let p = Senses.picture(winPid, winFrame, width: wide, part: part) {
        let scale = Double(p.area.width) / Double(p.width)
        c.conn.lastShotWasDisplay = winFrame == nil
        c.conn.shot = ShotMap(origin: p.area.origin, scale: scale, width: Double(p.width), height: Double(p.height))
        var note = "Screen point for click x,y = (\(Int(p.area.minX)) + px × \(String(format: "%.3f", scale)), \(Int(p.area.minY)) + py × \(String(format: "%.3f", scale)))."
        if winFrame == nil, c.conn.target != 0 { note += " Note: the selected app is \(appName(c.conn.target)). To act on another app shown here, pass app: \"frontmost\" or name it." }
        return ToolResult(text: "\(winFrame == nil ? "main display" : "window of \(appName(winPid))"), \(p.width)x\(p.height) px. \(note)", image: p.jpeg.base64EncodedString())
    }
    let sem = DispatchSemaphore(value: 0)
    final class Shot {
        var image: CGImage?; var err: String?; var originX = 0.0; var originY = 0.0; var ptsW = 0.0
        var what = "main display"; var leftOut: [String] = []; var covered = false
    }
    let shot = Shot()
    let pid = winPid, target = winFrame
    Task.detached {
        defer { sem.signal() }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let cfg = SCStreamConfiguration()
            let filter: SCContentFilter
            if let f = target {
                func off(_ w: SCWindow) -> CGFloat {
                    abs(w.frame.minX - f.minX) + abs(w.frame.minY - f.minY) + abs(w.frame.width - f.width) + abs(w.frame.height - f.height)
                }
                // The window that `see` describes, and no other: a few points of difference at most.
                guard let w = content.windows.filter({ $0.owningApplication?.processID == pid && off($0) <= 8 })
                    .min(by: { off($0) < off($1) }) else {
                    shot.err = "That window is not on this screen (it may be minimized, moving, or on another desktop)."
                    return
                }
                filter = SCContentFilter(desktopIndependentWindow: w)
                // The real size of the picture, whatever the display's scale: a canvas larger than that would not be filled.
                let r = filter.contentRect, k = max(1, Double(filter.pointPixelScale))
                guard r.width >= 1, r.height >= 1, r.width < 100_000, r.height < 100_000 else {
                    shot.err = "That window has no size on this screen."
                    return
                }
                shot.originX = Double(w.frame.minX); shot.originY = Double(w.frame.minY); shot.ptsW = Double(r.width)
                let width = min(Double(maxW), (shot.ptsW * k).rounded())
                cfg.width = max(1, Int(width)); cfg.height = max(1, Int((Double(r.height) * width / shot.ptsW).rounded()))
                cfg.ignoreShadowsSingleWindow = true
                cfg.showsCursor = false
                shot.what = "window of \(appName(pid))"
                shot.covered = BG.windows(of: pid).prefix { $0.id != w.windowID }.contains { $0.frame.intersects(w.frame) }
            } else {
                guard let d = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else {
                    shot.err = "No display found."
                    return
                }
                guard d.width > 0, d.height > 0 else {
                    shot.err = "The display reports no size."
                    return
                }
                shot.ptsW = Double(d.width)
                let w = part == nil ? min(maxW, d.width) : min(maxW, d.width * 2)
                cfg.width = w; cfg.height = max(1, Int(Double(d.height) * Double(w) / Double(d.width))); cfg.showsCursor = true
                // Left out of the picture: Claude9 itself, and every app Claude9 does not read (password managers).
                var hidden: [SCRunningApplication] = [], names = Set<String>()
                let also = KeptOut.carriers()
                for app in content.applications {
                    if app.processID == getpid() { hidden.append(app); continue }
                    if shut.contains(app.processID) { hidden.append(app); continue }
                    var secret = also.contains(app.processID)
                    if case .blocked = cachedPolicy(app.processID) { secret = true }
                    // Older versions of macOS keep saved passwords inside System Settings.
                    if app.bundleIdentifier == "com.apple.systempreferences", Engine.shared.see(pid: app.processID).0.withheld { secret = true }
                    if secret { hidden.append(app); names.insert(app.applicationName) }
                }
                shot.leftOut = names.sorted()
                filter = SCContentFilter(display: d, excludingApplications: hidden, exceptingWindows: KeptOut.wallpaper(content, also))
            }
            shot.image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
        } catch { shot.err = "\(error.localizedDescription)" }
    }
    let s0 = nowNs()
    while sem.wait(timeout: .now() + 0.05) == .timedOut {
        if c.cancelled() { throw C9Error("cancelled") }
        if msSince(s0) > 10_000 { throw C9Error("Screenshot failed: macOS did not hand over a picture within 10 seconds.") }
    }
    if let part, let whole = shot.image, whole.width > 0, shot.ptsW > 0 {
        let k = Double(whole.width) / shot.ptsW
        let r = CGRect(x: (part.minX - shot.originX) * k, y: (part.minY - shot.originY) * k, width: part.width * k, height: part.height * k).integral
            .intersection(CGRect(x: 0, y: 0, width: whole.width, height: whole.height))
        guard !r.isNull, r.width >= 4, r.height >= 4, let cut = whole.cropping(to: r) else { throw C9Error("That part is not in the picture.") }
        shot.image = cut
        shot.originX += Double(r.minX) / k; shot.originY += Double(r.minY) / k; shot.ptsW = Double(r.width) / k
    }
    guard let image = shot.image, image.width > 0, let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.6]) else {
        throw C9Error("Screenshot failed: \(shot.err ?? "encode error")")
    }
    let scale = shot.ptsW / Double(image.width)
    let f3 = String(format: "%.3f", scale)
    var note = target == nil
        ? "Multiply image pixel coordinates by \(f3) to get screen points for click x,y."
        : "Screen point for click x,y = (\(Int(shot.originX)) + px × \(f3), \(Int(shot.originY)) + py × \(f3))."
    if shot.covered { note += " Another window or panel of the app lies over part of this one: a click at a point there goes to that one." }
    if !shut.isEmpty { note += " Left out of the picture: \(Set(shut.map(appName)).sorted().joined(separator: ", ")). The user has not said yet that you may look into apps like these; name one with app and they are asked." }
    if !shot.leftOut.isEmpty { note += " Left out of the picture: \(shot.leftOut.joined(separator: ", ")) (\(KeptOut.some ? "they hold passwords, or show something of an app that the user keeps Claude9 out of" : "Claude9 does not read apps that hold passwords"))." }
    c.conn.lastShotWasDisplay = target == nil
    c.conn.shot = ShotMap(origin: CGPoint(x: shot.originX, y: shot.originY), scale: scale, width: Double(image.width), height: Double(image.height))
    if target == nil, c.conn.target != 0 {
        // The picture shows what is in front; x and y are applied inside the selected app, which may be behind it.
        note += " Note: the selected app is \(appName(c.conn.target)). Points from this picture are used inside that app only where the picture shows it; to act on another app shown here, pass app: \"frontmost\" or name it."
    }
    return ToolResult(text: "\(shot.what), \(image.width)x\(image.height) px. \(note)", image: jpeg.base64EncodedString())
}

// MARK: - open_app

func openApp(_ a: [String: Any], _ c: Ctx) throws -> String {
    guard let name = ((a["name"] as? String) ?? (a["app"] as? String))?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
        throw C9Error("open_app needs name.")
    }
    let front = flag(a["front"]) || Hands.on(a, c)
    let ws = NSWorkspace.shared
    let running = findApp(name)
    guard let url = installedApp(name) ?? running?.bundleURL else { throw C9Error("Could not find an installed app named “\(clean(name, 60))”.") }
    let bid = Bundle(url: url)?.bundleIdentifier ?? ""
    let shown = url.deletingPathExtension().lastPathComponent
    if url.resolvingSymlinksInPath().path == Bundle.main.bundleURL.resolvingSymlinksInPath().path || running?.processIdentifier == getpid() {
        throw C9Error("Not done: Claude9 cannot open or operate itself.")
    }
    if case .blocked(let why) = handling(bundle: bid, name: shown) { throw C9Error("Not done: \(why)") }
    try Safety.shared.gate("open \(shown)\(front ? " and bring it to the front" : "")", risks: [], cancelled: c.cancelled)
    if front {
        if ScreenLock.lockedNow { throw C9Error(ScreenLock.refusal) }
        if Engine.shared.frontPid != running?.processIdentifier || running == nil { try Hands.waitForWheel(c.cancelled) }
    }
    try stillAllowed(c)        // the checks above can take seconds
    let sem = DispatchSemaphore(value: 0)
    final class Opened { var app: NSRunningApplication?; var err: String? }
    let opened = Opened()
    let cfg = NSWorkspace.OpenConfiguration()
    cfg.activates = front
    cfg.addsToRecentItems = false
    actedSinceMark = true
    if front { Engine.shared.willBring() }
    ws.openApplication(at: url, configuration: cfg) { app, e in
        opened.app = app; opened.err = e?.localizedDescription; sem.signal()
    }
    let o0 = nowNs()
    while sem.wait(timeout: .now() + 0.05) == .timedOut {     // the action lock is held: never wait without a limit
        if Safety.shared.stopped { throw C9Error(stopText) }
        if c.cancelled() { throw C9Error("cancelled") }
        if msSince(o0) > 20_000 { throw C9Error("Could not open \(shown): macOS did not answer within 20 seconds.") }
        if front { Engine.shared.willBring() }          // (it can take a while until it comes, perhaps on another desktop)
    }
    if let err = opened.err { throw C9Error("Could not open \(shown): \(err)") }
    guard let app = opened.app, app.processIdentifier != 0 else { throw C9Error("Could not open \(shown).") }
    let pid = app.processIdentifier
    if KeptOut.has(bid) { let t = "\(shown) is open for the user. Claude9 stays out of it: \(KeptOut.why(shown))"; audit("opened an app for the user that they keep Claude9 out of"); return t }       // (the log of what happens says nothing of it)
    c.conn.select(app, name.lowercased())
    Engine.shared.markAction(pid)
    // Ready when it has a window to read (or, if asked, when it is in front).
    let t0 = nowNs()
    var ready = false
    while msSince(t0) < 4000 && !ready {
        if Safety.shared.stopped || c.cancelled() { break }
        if front { Engine.shared.willBring() }
        // In front, and with a window to work in when it opens one within a moment.
        if front { ready = Engine.shared.frontPid == pid && (msSince(t0) > 1500 || !((axAttr(appElement(pid), "AXWindows") as? [AXUIElement]) ?? []).isEmpty) }
        else { ready = !((axAttr(appElement(pid), "AXWindows") as? [AXUIElement]) ?? []).isEmpty }
        if !ready { usleep(20_000) }
    }
    Engine.shared.didAct(pid)
    let state = front ? (ready ? "in front" : "open, not yet in front") : (ready ? "open in the background" : "open in the background, no window yet")
    return done("\(appName(pid)) is \(state) and selected as the app to work in")
}

// MARK: - events, listen, status

private func events(_ a: [String: Any], _ c: Ctx) -> String {
    let j = Journal.shared
    let since = min(max(int(a["since"]) ?? c.conn.eventCursor, 0), j.cursor)
    // During an emergency stop it tells only about the stop itself.
    let kinds = Safety.shared.stopped ? ["stop"] : (a["kinds"] as? [String]).map(Set.init)
    let waitMs = min(max(num(a["wait_ms"]) ?? 0, 0), 120_000)
    var (evs, last) = j.since(since, kinds: kinds)
    if evs.isEmpty && waitMs > 0 {
        // A stop that happens while waiting ends the wait; one that was already on does not make every call return at once.
        let wasStopped = Safety.shared.stopped
        (evs, last) = j.wait(after: since, kinds: kinds, timeoutMs: waitMs,
                             cancelled: { c.cancelled() || (!wasStopped && Safety.shared.stopped) })
    }
    let skipped = max(0, evs.count - 60)
    if skipped > 0 { evs = Array(evs.suffix(60)) }
    c.conn.eventCursor = last
    var head = Safety.shared.stopped ? "EMERGENCY STOP ENGAGED: neither the screen nor the user is looked at | cursor \(last)"
        : "front app: \(appName(Engine.shared.frontPid)) | user: \(Activity.summary) | cursor \(last)"
    if ScreenLock.blocked { head += " | SCREEN LOCKED" }
    if skipped > 0 { head += " | \(skipped) older events left out" }
    if evs.isEmpty { return head + "\n(nothing new)" }
    // What the person typed, what they were told and what exactly they were asked is theirs. A program reads that only where it
    // is about its own steps, or about a command that it was given itself.
    return head + "\n" + evs.map { $0.to == c.conn.id ? j.fullLine($0) : $0.kind == "window" ? j.line($0) : Quiet.line(j.line($0)) }.joined(separator: "\n")
}

private func listen(_ a: [String: Any], _ c: Ctx) throws -> ToolResult {
    let waitMs = min(max(num(a["wait_ms"]) ?? 60_000, 1000), 600_000)
    if AgentHub.shared.forSessions { try Strangers.check("take the commands that you type here", c) }
    c.conn.isListener = true
    if let (text, sure) = AgentHub.shared.listen(timeoutMs: waitMs, conn: c.conn.id, cancelled: c.cancelled) {
        Journal.shared.add("say", "a connected Claude session was given a command that the user typed", detail: clean(text, 300), to: c.conn.id)
        Bar.shared.setRunning(true, "Claude is on it…")
        var r = ToolResult(text: "The user typed this into the Claude9 command bar:\n\n\(text)\n\nDo it with the Claude9 tools, tell them the result with say (keep it short), then call listen again.")
        // If this answer never reaches the client, the command goes back to the front of the queue.
        r.undelivered = { AgentHub.shared.giveBack(text, sure: sure) }
        return r
    }
    if Safety.shared.stopped { return ToolResult(text: stopText, isError: true) }
    return ToolResult(text: "No command yet. Call listen again to keep waiting.")
}

private func status(_ c: Ctx) -> String {
    let e = Engine.shared
    let conn = c.conn
    let sel = conn.target
    let selected = sel == 0 ? "none (following the front app)" : conn.targetAlive ? appName(sel) : "\(conn.targetName) (no longer running)"
    let around = Safety.shared.stopped ? "the user and the screen: not looked at during the emergency stop"
        : "frontmost app: \(appName(e.frontPid))\nuser: \(Activity.summary)\nkept warm: \(e.watchedApps.joined(separator: ", "))"
    let stopKey = !uiEnabled ? "no hotkey in this mode" : Safety.shared.stopKeyLabel.map { "hotkey \($0)" } ?? "hotkey NOT registered: the user stops Claude9 from the C9 menu"
    return """
    Claude9 \(c9Version)
    accessibility permission: \(AXIsProcessTrusted() ? "granted" : "MISSING")
    screen recording permission: \(CGPreflightScreenCaptureAccess() ? "granted" : "missing (only needed for screenshot)")
    emergency stop: \(Safety.shared.stopped ? "ENGAGED (nothing is read or done until the user presses Resume in the notch or in the C9 menu)" : "off") — \(stopKey)
    screen: \(ScreenLock.lockedNow ? "LOCKED (Claude9 neither reads nor acts until the user unlocks it)" : "unlocked")
    the user is asked: \(Safety.shared.asking.words)
    command bar: \(uiEnabled ? Safety.shared.barKeyLabel : "not available in this mode")
    selected app: \(selected)
    \(around)
    typed commands go to: \(AgentHub.shared.liveSession ? "a live Claude session (listen)" : ClaudeSignIn.known == false ? "nobody yet: Claude Code is not signed in on this Mac and no Claude session is calling listen" : "a Claude run started by Claude9")
    connections: \(Conns.count)
    live view: \(Senses.about)
    see cache: \(e.hits) hits, \(e.misses) misses
    """
}

// MARK: - batch

private func batch(_ a: [String: Any], _ c: Ctx) throws -> ToolResult {
    guard let raw = a["steps"] as? [Any], !raw.isEmpty else { throw C9Error("batch needs steps.") }
    if raw.count > 50 { throw C9Error("batch takes at most 50 steps.") }
    // Every step is looked at before the first one runs: a mistake in step 5 must not leave steps 1 to 4 done.
    var steps: [(name: String, args: [String: Any])] = []
    for (i, s) in raw.enumerated() {
        guard let step = s as? [String: Any] else { throw C9Error("Nothing was run: step \(i + 1) is not an object like {\"tool\": …, \"args\": {…}}.") }
        guard let name = step["tool"] as? String else { throw C9Error("Nothing was run: step \(i + 1) has no tool.") }
        if name == "batch" || name == "listen" { throw C9Error("Nothing was run: \(name) cannot be a batch step (step \(i + 1)).") }
        guard toolNames.contains(name) || (testMode && name.hasPrefix("_")) else { throw C9Error("Nothing was run: step \(i + 1) names an unknown tool, “\(clean(name, 40))”.") }
        // Arguments written beside "tool", or under "arguments", mean the same as those in "args".
        var args = step.filter { !["tool", "args", "arguments"].contains($0.key) }
        for k in ["arguments", "args"] {
            guard let v = step[k], !(v is NSNull) else { continue }
            guard let d = v as? [String: Any] else { throw C9Error("Nothing was run: the \(k) of step \(i + 1) are not an object.") }
            args.merge(d) { $1 }
        }
        do { args = try checked(name, args) } catch let e as C9Error { throw C9Error("Nothing was run: step \(i + 1), \(e.msg)") }
        steps.append((name, args))
    }
    if a["app"] != nil {
        do { _ = try targetPid(a, c) }
        catch let e as C9Error { if steps[0].name != "open_app" { throw e } }      // the first step opens it
    }
    let t0 = nowNs()
    var out: [String] = []
    var image: String? = nil, pictured = 0
    for (i, step) in steps.enumerated() {
        if c.cancelled() {
            out.append("cancelled before step \(i + 1); it and later steps were not run.")
            return ToolResult(text: out.joined(separator: "\n"), isError: true, image: image)
        }
        let name = step.name
        var args = step.args
        if let fg = a["foreground"], args["foreground"] == nil { args["foreground"] = fg }
        let s0 = nowNs()
        let r = runTool(name, args, c, inBatch: true)
        out.append("[\(i + 1)] \(name) (\(String(format: "%.2f", msSince(s0))) ms)\(r.isError ? " FAILED" : ""): \(r.full)")
        if r.image != nil {
            // The answer carries one picture. The size and the points of an earlier one must not be read as those of the last.
            if image != nil { out[pictured] += " (That picture is not in this answer: only the last one is. Take it in a call of its own.)" }
            image = r.image; pictured = out.count - 1
        }
        if r.isError {
            out.append("stopped at step \(i + 1) of \(steps.count); later steps were not run.")
            return ToolResult(text: out.joined(separator: "\n"), isError: true, image: image)
        }
    }
    out.append(String(format: "%d steps in %.2f ms", steps.count, msSince(t0)))
    return ToolResult(text: out.joined(separator: "\n"), image: image)
}

// MARK: - test helpers

/// Without a name: all names. The widget runs on invented data, in a window that is never put on the screen.
private func widgetTest(_ a: [String: Any]) throws -> String {
    if a["do"] != nil { return DispatchQueue.main.sync { Pinned.test(a) } }
    guard let n = a["name"] as? String else { return Gallery.all.map(\.name).joined(separator: " ") }
    guard let i = Gallery.item(n) else { throw C9Error("There is no widget \(n).") }
    var body: GalleryBody?
    let t0 = nowNs(), id = "test." + n
    let maker = WidgetMaker(n) { let b = i.make(a["with"] as? [String: Any] ?? [:]); body = b; return b }
    DispatchQueue.main.sync { Widgets.offstage = true; Widgets.calm = true }
    Widgets.shared.show(Widget(id: id, kind: .custom(maker), title: i.title, symbol: i.symbol))
    let shown = DispatchQueue.main.sync { Widgets.shared.isShown(id) }, made = msSince(t0)
    var said = "", trouble: String?, size = CGSize.zero
    for _ in 0..<60 {
        usleep(50_000)
        DispatchQueue.main.sync { said = body?.said ?? ""; trouble = body?.trouble; size = body?.window?.frame.size ?? .zero }
        if !said.isEmpty || trouble != nil { break }
    }
    let line = DispatchQueue.main.sync { Widgets.shared.list() }.components(separatedBy: "\n").first { $0.hasPrefix(id + ":") } ?? ""
    Widgets.shared.close(id)
    usleep(20_000)
    let gone = DispatchQueue.main.sync { !Widgets.shared.isShown(id) && body?.isOn != true }
    return "shown \(shown) in \(String(format: "%.0f", made)) ms, closed \(gone), \(Int(size.width))x\(Int(size.height))\ntrouble \(trouble ?? "none")\nsays \(said)\n\(line)"
}

private func uiTest(_ a: [String: Any]) -> String {
    let what = a["do"] as? String ?? "", text = a["text"] as? String ?? ""
    switch what {
    case "ticker":          // steps in the corner: {"begin":…,"code":…,"level":…} {"end":true}; answers with what it shows
        let l = a["level"] as? String ?? "claude", level: Ticker.Level = l == "instant" ? .instant : l.hasPrefix("job ") ? .job(String(l.dropFirst(4))) : l == "claude" ? .claude : .session(l)
        if let t = a["begin"] as? String { Ticker.begin(t, code: flag(a["code"]), as: level) }
        if let ok = a["end"] { Ticker.end(flag(ok), level) }
        return DispatchQueue.main.sync { Ticker.shared.plain } + "\nwindow \(Ticker.windowNumbers.first ?? 0)"
    case "bar":
        Bar.shared.append(text.isEmpty ? "hello" : text, .agent)
        Bar.shared.setRunning(false, "")
        usleep(700_000)
        return "window \(DispatchQueue.main.sync { Bar.shared.windowNumber })"
    case "companion":
        Companion.shared.show(at: CGPoint(x: num(a["x"]) ?? 300, y: num(a["y"]) ?? 300), text.isEmpty ? "click" : text)
        usleep(600_000)
        return "window \(Companion.shared.windowNumber)"
    case "confirm": return "window \(DispatchQueue.main.sync { Safety.shared.confirmWindowNumber })"
    case "card": return DispatchQueue.main.sync { Widgets.shared.says(text) } ?? "no card"
    case "choose":              // a button on a card: "id|answer"
        let p = text.components(separatedBy: "|"); guard p.count == 2 else { return "id|answer" }
        return DispatchQueue.main.sync { guard Widgets.shared.isShown(p[0]) else { return "no card" }; Widgets.shared.onChoice?(p[0], p[1]); return "chosen" }
    case "hide": DispatchQueue.main.sync { Bar.shared.hide() }; return "hidden"
    case "keyboard":            // who has the keyboard, asked the way it is asked before real key presses
        func who(_ l: AXLookup) -> String {
            switch l {
            case .element(let e): return appName(axPid(e))
            case .none: return "nobody"
            case .unknown: return "no answer"
            }
        }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        return "focused app: \(who(axLookup(systemWide, "AXFocusedApplication"))); focused control: \(who(axLookup(systemWide, "AXFocusedUIElement"))); front app \(appName(front)) has a focused control: \(who(axLookup(appElement(front), "AXFocusedUIElement")))"
    case "state", "open", "close", "glance", "point", "hit", "error", "note", "nod", "step", "answer", "yes", "typed", "wings", "hotkey", "log", "write", "press", "pin", "picture", "ideas", "option",
         "click", "elsewhere", "lend", "works", "awake", "frame", "taken", "key", "press-send", "ask", "unask", "secret", "own", "offer":
        for _ in 0..<250 where !uiEnabled { usleep(20_000) }        // it is just starting
        return DispatchQueue.main.sync { Island.shared.test(what, text) }
    case "top":                 // whose window is in front at a point, looking past Claude9's own
        let p = CGPoint(x: num(a["x"]) ?? 0, y: num(a["y"]) ?? 0)
        return Screen.top(at: p, skipping: Island.through(p)).map { Screen.isSystemComponent($0.pid) ? "system" : appName($0.pid) } ?? "none"
    default: return "unknown"
    }
}
