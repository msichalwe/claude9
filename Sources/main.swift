import AppKit
import ServiceManagement

// Claude9                         → menu bar app: holds the permissions, runs the engine, the command bar and the MCP socket
// Claude9 --mcp                   → stdio MCP server for Claude; forwards to the running app
// Claude9 --ask "do this"         → one typed command from a terminal, answered by Claude as it works
// Claude9 --at-login on|off|status → whether it starts by itself when the person logs in (the same switch as in the menu)
// Only in the build for tests (./build.sh test):
// Claude9 --bench-target [--quiet] [--extras] [--painted] → small test window used for tests and timing runs
// Claude9 --headless              → engine and socket, no menu bar, bar, hotkeys or confirmation panel

signal(SIGPIPE, SIG_IGN)

let argv = CommandLine.arguments
#if C9TEST
if argv.contains("--version") { print("\(c9Version) for tests"); exit(0) }     // (the tests look for this before they start anything)
#endif
if argv.contains("--version") { print(c9Version); exit(0) }
// `--agent` and `--aside` are added by Claude9 itself when it starts Claude for a typed command.
if argv.contains("--mcp") { runProxy(agent: argv.contains("--agent"), aside: argv.contains("--aside")) }
if let i = argv.firstIndex(of: "--ask") {
    guard i + 1 < argv.count else { FileHandle.standardError.write("usage: Claude9 --ask \"what to do\"\n".data(using: .utf8)!); exit(2) }
    runAsk(argv[i + 1])
}

if let i = argv.firstIndex(of: "--at-login") {
    let s = SMAppService.mainApp, what = i + 1 < argv.count ? argv[i + 1] : "status"
    do { if what == "on", s.status != .enabled { try s.register() } else if what == "off", s.status != .notRegistered { try s.unregister() } }
    catch { FileHandle.standardError.write("macOS did not take that: \(error.localizedDescription)\n".data(using: .utf8)!) }
    print([.enabled: "on", .notRegistered: "off", .requiresApproval: "waiting for approval in System Settings › General › Login Items"][s.status] ?? "off (macOS does not know this app yet)")
    exit(0)
}

#if C9TEST
if argv.contains("--headless") {
    KeyLayout.reload()
    KeyLayout.follow {}
    ScreenLock.start()
    Engine.shared.alwaysWatch = testSwitch("CLAUDE9_WATCH") == "1"
    Engine.shared.start()
    guard startServer() else { exit(1) }
    Local.shared.prepare()
    Unfinished.shared.start()
    RunLoop.main.run()
    exit(0)
}
#endif

let app = NSApplication.shared
#if C9TEST
if argv.contains("--bench-target") || Bundle.main.bundleIdentifier == "local.claude9.benchtarget" {
    let quiet = argv.contains("--quiet")
    let d: NSObject & NSApplicationDelegate = argv.contains("--painted") ? PaintedTargetDelegate() : BenchTargetDelegate(quiet: quiet, extras: argv.contains("--extras"))
    app.delegate = d
    app.setActivationPolicy(quiet ? .accessory : .regular)     // quiet: no Dock icon, never comes to the front
    app.run()
    exit(0)
}
#endif
if let fd = connectSocket() {          // already running
    close(fd)
    FileHandle.standardError.write("Claude9 is already running.\n".data(using: .utf8)!)
    exit(0)
}
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
