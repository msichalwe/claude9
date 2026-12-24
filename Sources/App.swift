import AppKit
import ApplicationServices
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var item: NSStatusItem!
    private let menu = NSMenu()

    func applicationDidFinishLaunching(_ n: Notification) {
        uiEnabled = true
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu.delegate = self
        item.menu = menu
        if offStage { item.isVisible = false }
        Safety.shared.onChange = { [weak self] in self?.refresh() }
        AgentHub.shared.onState = { [weak self] in self?.refresh() }
        KeyLayout.reload()              // before the hotkeys: the stop key is found in the active keyboard layout
        ScreenLock.start()
        if !offStage { Safety.shared.installHotKeys() }
        // Shows the system prompt the first time; the user grants it in System Settings.
        if !testMode { AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }
        Engine.shared.alwaysWatch = !UserDefaults.standard.bool(forKey: "watchOff")
        Engine.shared.start()
        let serving = startServer()
        NSApp.mainMenu = editMenu()
        Island.shared.menu = menu
        Island.shared.start()
        Parts.start()
        refresh()
        let first = !testMode && !UserDefaults.standard.bool(forKey: "metNine")
        if first {
            UserDefaults.standard.set(true, forKey: "metNine")
            Bar.shared.append("Hi, I’m Nine. I live up here in the notch and watch the screen with you. Press \(Safety.shared.barKeyLabel) anywhere, type what you want done and press Return. \(Safety.shared.stopHint).", .note)
        }
        if !serving {
            Bar.shared.append("Claude9 could not open its connection point (\(socketPath)), so Claude cannot reach it. Quit Claude9 and open it again; if this stays, see Console for “Claude9”.", .error)
            Bar.shared.show(takeKeyboard: false)
        }
        if Safety.shared.stopKeyLabel == nil, !offStage {
            // Said once at start, where it is seen: without the shortcut the menu is the only way to stop.
            Bar.shared.append("The emergency-stop shortcut could not be registered (another app may be using it). To stop Claude9, use the C9 menu › Emergency Stop.", .error)
            Bar.shared.show(takeKeyboard: false)
        }
        if Safety.shared.stopped {
            Bar.shared.append("The emergency stop is still on from before. Press Resume to let Claude act again.", .error)
        }
        // Find out now whether Claude can carry out typed commands by itself, and get it ready for the first one.
        DispatchQueue.global(qos: .userInitiated).async {
            if ClaudeSignIn.check() == false { if first { Bar.shared.append(ClaudeSignIn.howTo, .note) } } else { AgentHub.shared.warm() }
        }
        First.begin(new: first)
    }

    private func refresh() {
        item.button?.title = Safety.shared.stopped ? "⛔ C9 STOPPED" : (AgentHub.shared.running ? "C9 ●" : "C9")
        Island.shared.factsChanged()
    }

    /// Without it, ⌘C, ⌘V, ⌘X, ⌘A and ⌘Z would do nothing in the command field.
    private func editMenu() -> NSMenu {
        let bar = NSMenu(), item = NSMenuItem(), edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        item.submenu = edit; bar.addItem(item)
        return bar
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        Safety.shared.registerBarKey()          // (macOS may have taken or given back a shortcut meanwhile)
        let ax = AXIsProcessTrusted()
        m.addItem(withTitle: "Claude9 \(c9Version) — Accessibility: \(ax ? "granted" : "NOT granted")", action: nil, keyEquivalent: "")
        if !ax { add(m, "Open Accessibility Settings…", #selector(openAXSettings)) }
        m.addItem(.separator())
        add(m, "Ask Claude…   \(Safety.shared.barKeyLabel)", #selector(openBar))
        add(m, "New Conversation", #selector(newConversation))
        add(m, "Open Workspace", #selector(openWorkspace))
        add(m, "Widgets…", #selector(openGallery)).isEnabled = !Gallery.all.isEmpty
        let mind = m.addItem(withTitle: "What I Know About You", action: nil, keyEquivalent: ""), about = NSMenu()
        add(about, "Get to Know Me…", #selector(learnMe))
        add(about, "Show What You Know", #selector(showFacts))
        let daily = add(about, "Learn What Is New Once a Day", #selector(toggleLearning))
        daily.state = Mind.shared.growing ? .on : .off
        daily.toolTip = "From the sources you said yes to with “learn me”, when nobody is at the Mac and it is on power. Pieces of them go to Claude to be summed up."
        add(about, "Open Its Folder", #selector(openMind))
        mind.submenu = about
        let open = Offers.all.count + Unfinished.shared.all.filter { !$0.going && $0.kind != .later }.count
        add(m, "What Nine Is Doing" + (open == 0 ? "…" : " (\(open) for you)…"), #selector(showAtWork))
        add(m, "Plans…", #selector(showPlans))
        if AgentHub.shared.running { add(m, "Stop Current Task", #selector(stopTask)) }
        m.addItem(.separator())
        if Safety.shared.stopped { add(m, "Resume (allow Claude to act again)", #selector(resume)) }
        else { add(m, "Emergency Stop" + (Safety.shared.stopKeyLabel.map { "   \($0)" } ?? ""), #selector(stop)) }
        add(m, "Work Where I Can See It", #selector(toggleVisible)).state = Hands.visible ? .on : .off
        let asks = m.addItem(withTitle: "Ask Me First", action: nil, keyEquivalent: ""), levels = NSMenu()
        for (title, value) in [("Only before paying", Safety.Asking.payments), ("Before sending, deleting or paying, unless I said so", .sensible),
                               ("Always before sending, deleting or paying", .always), ("Before every action", .everything)] {
            let i = add(levels, title, #selector(pickAsking(_:)))
            i.representedObject = value.rawValue; i.state = Safety.shared.asking == value ? .on : .off
        }
        asks.submenu = levels
        // Apps it neither reads nor uses: the one in front, and those that are on the list already.
        let out = m.addItem(withTitle: "Keep Out Of", action: nil, keyEquivalent: ""), shut = NSMenu(), kept = KeptOut.list
        var apps = kept
        // (One that is never read anyway gains nothing from it.)
        if let a = trailApp, !apps.contains(where: { $0.id == a.id }), !MacApps.blocked(appPolicy(bundle: a.id, name: a.name)) { apps.insert(a, at: 0) }
        for a in apps {
            let i = add(shut, a.name, #selector(keepOut(_:)))
            i.representedObject = [a.id, a.name]; i.state = kept.contains { $0.id == a.id } ? .on : .off
            i.toolTip = "Claude9 neither reads nor uses an app with a check mark. It can still open it for you."
        }
        if apps.isEmpty { shut.addItem(withTitle: "Bring an app to the front to choose it here", action: nil, keyEquivalent: "") }
        out.state = kept.isEmpty ? .off : .on
        out.submenu = shut
        // Programs that are connected and not its own Claude: what they may use besides the screen, seen and changed here.
        let programs = Conns.programs
        if !programs.isEmpty {
            let who = m.addItem(withTitle: "Other Programs", action: nil, keyEquivalent: ""), l = NSMenu()
            for p in programs {
                let i = add(l, p.name, #selector(letIn(_:)))
                i.representedObject = p; i.state = Strangers.welcomed(p) ? .on : .off
                i.toolTip = "With a check mark this program may use your files, messages, calendar, contacts and camera through Claude9, and work in the background, for as long as it runs. It can use the screen in any case."
            }
            who.submenu = l
        }
        add(m, "Show the Pet Beside the Pointer", #selector(toggleCompanion)).state = Companion.shared.enabled ? .on : .off
        add(m, "Show Each Step in the Corner", #selector(toggleTicker)).state = Ticker.enabled ? .on : .off
        let cards = m.addItem(withTitle: "Cards Stay", action: nil, keyEquivalent: ""), stays = NSMenu()
        for s in Widget.Stay.allCases {
            let i = add(stays, s.name, #selector(pickStay(_:)))
            i.representedObject = s.rawValue; i.state = Widget.stay == s ? .on : .off
        }
        cards.submenu = stays
        add(m, "Keep Watching the Screen", #selector(toggleWatch)).state = Engine.shared.alwaysWatch ? .on : .off
        if CGPreflightScreenCaptureAccess() { add(m, "Live View of the Screen", #selector(toggleLive)).state = Senses.watches && Engine.shared.alwaysWatch ? .on : .off }
        m.addItem(.separator())
        let itself = m.addItem(withTitle: AutoWords.menu, action: nil, keyEquivalent: ""), hows = NSMenu(), quiet = Auto.shared.level == .off
        for l in [AutoLevel.off, .suggest, .prepare] {
            let i = add(hows, AutoWords.level(l), #selector(pickLevel(_:)))
            i.representedObject = l.rawValue; i.state = Auto.shared.level == l ? .on : .off; i.toolTip = AutoWords.menuHelp
        }
        hows.addItem(.separator())
        // (Those two need something to come from: with “only when I ask” nothing comes.)
        let hint = add(hows, "Point Out Problems on the Screen", #selector(toggleIdeas)); hint.state = Ideas.nudgesOn && !quiet ? .on : .off
        if quiet { hint.action = nil }
        hint.toolTip = "When something could not be saved, an error is shown or a call begins, one line in the notch offers help."
        let look = add(hows, "Look for What Needs Me", #selector(toggleLooks)); look.state = First.looks && !quiet ? .on : .off
        if quiet { look.action = nil }
        look.toolTip = "A few times a day Nine looks at what is new in your mail, messages and calendar, and tells you only what needs you. It only reads. What your own people write goes to your Claude in short pieces."
        hows.addItem(.separator())
        hows.addItem(withTitle: Auto.shared.line, action: nil, keyEquivalent: "")
        itself.submenu = hows
        // What it remembers of their day: names and times, on this Mac only.
        let past = m.addItem(withTitle: "Remember What I Work On", action: nil, keyEquivalent: ""), what = NSMenu(), trail = Trail.shared, until = trail.pausedUntil, on = trail.on || until != nil         // during a pause it is on, and only waits
        past.state = on && until == nil ? .on : on ? .mixed : .off
        add(what, "Remember Which Windows and Pages I Had Open", #selector(toggleTrail)).state = on ? .on : .off
        if on {
            add(what, until.map { "Paused Until \(DateFormatter.localizedString(from: $0, dateStyle: .none, timeStyle: .short)): Go On" } ?? "Pause for an Hour", #selector(pauseTrail))
            if let app = trailApp { add(what, trail.skipped.contains(app.id) ? "Remember \(app.name) Again" : "Leave Out \(app.name)", #selector(skipApp)) }
        }
        what.addItem(.separator())
        add(what, "Forget the Last Hour", #selector(forgetHour))
        add(what, "Forget Everything…", #selector(forgetTrail))
        what.addItem(.separator())
        let days = trail.daysKept
        what.addItem(withTitle: "Names, addresses and times, for \(Trail.days) days" + (days > 0 ? " (\(days) so far)" : ""), action: nil, keyEquivalent: "")
        past.submenu = what
        let voice = m.addItem(withTitle: "Voice", action: nil, keyEquivalent: ""), talk = NSMenu(), hold = Safety.shared.barKeyName
        add(talk, "Always Listen", #selector(pickAlways)).state = Senses.always ? .on : .off
        add(talk, hold.map { "Listen Only While I Hold \($0)" } ?? "Listen Only When I Ask For It", #selector(pickHold)).state = Senses.always ? .off : .on
        if Senses.always { add(talk, "Mute the Microphone" + (Safety.shared.muteKeyLabel.map { "   \($0)" } ?? ""), #selector(toggleMute)).state = Senses.isMuted ? .on : .off }
        talk.addItem(.separator())
        talk.addItem(withTitle: "When I pause, wait:", action: nil, keyEquivalent: "")
        for p in Senses.pauses {
            let i = add(talk, "\(p.name)   \(String(format: "%.1f", p.secs)) s", #selector(pickPause(_:)))
            i.representedObject = p.secs; i.state = abs(Senses.pause - p.secs) < 0.01 ? .on : .off; i.indentationLevel = 1
        }
        talk.addItem(.separator())
        add(talk, "Answer Out Loud When I Talk", #selector(toggleVoice)).state = Senses.speaks ? .on : .off
        add(talk, "Listen to What the Mac Plays", #selector(toggleMacEar)).state = Senses.hearsMac ? .on : .off
        voice.submenu = talk
        m.addItem(.separator())
        add(m, "Open Claude9 When I Log In", #selector(toggleLogin)).state = SMAppService.mainApp.status == .enabled ? .on : .off
        m.addItem(.separator())

        let who = m.addItem(withTitle: "Claude for Typed Commands", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let signedOut = ClaudeSignIn.known == false, live = AgentHub.shared.liveSession
        sub.addItem(withTitle: signedOut && !live ? "Claude Code is not signed in on this Mac: run “claude” in Terminal and type /login" : "Who does what I type:", action: nil, keyEquivalent: "")
        let own = add(sub, "Claude9’s own Claude (fastest)", #selector(pickOwn)), other = add(sub, "A Claude session I connected" + (live ? "" : " (none is listening now)"), #selector(pickSession))
        own.state = AgentHub.shared.toSession ? .off : .on; other.state = AgentHub.shared.toSession ? .on : .off
        sub.addItem(.separator())
        for (title, value) in [("Model: Opus (smartest, recommended)", "opus"), ("Model: Sonnet", "sonnet"), ("Model: Haiku (light)", "haiku"),
                               ("Model: your Claude Code default", "")] {
            let i = add(sub, title, #selector(pickModel(_:)))
            i.representedObject = value; i.state = AgentHub.shared.model == value ? .on : .off
        }
        sub.addItem(.separator())
        for (title, value) in [("Effort: low (fastest)", "low"), ("Effort: medium", "medium"), ("Effort: high", "high"),
                               ("Effort: your Claude Code default", "")] {
            let i = add(sub, title, #selector(pickEffort(_:)))
            i.representedObject = value; i.state = AgentHub.shared.effort == value ? .on : .off
        }
        who.submenu = sub

        m.addItem(.separator())
        add(m, "Copy “claude mcp add” Command", #selector(copyCommand))
        add(m, "Show Action Log", #selector(showLog))
        if benchApp != nil { add(m, "Open Benchmark Target Window", #selector(benchTarget)) }
        m.addItem(.separator())
        add(m, "Quit Claude9", #selector(quit))
    }

    @discardableResult private func add(_ m: NSMenu, _ title: String, _ sel: Selector) -> NSMenuItem {
        let i = m.addItem(withTitle: title, action: sel, keyEquivalent: ""); i.target = self; return i
    }

    private var ownExecutable: URL { Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]) }

    @objc private func openBar() { Bar.shared.show() }
    @objc private func newConversation() { AgentHub.shared.newConversation(); Bar.shared.show() }
    @objc private func openWorkspace() { Workspace.shared.show() }
    @objc private func openGallery() { Parts.showGallery() }
    @objc private func learnMe() { AgentHub.shared.submit("learn me") }
    @objc private func showFacts() { AgentHub.shared.submit("what do you know about me") }
    @objc private func toggleLearning() {
        Mind.shared.growing.toggle()
        // Without a first time there is nothing it could go on with.
        if Mind.shared.growing, !Mind.shared.hasLearned { Bar.shared.append("I’ll learn what is new once a day. First say “learn me”, so that I know from what.", .note) }
        else { Bar.shared.nod(Mind.shared.growing ? "I’ll learn once a day" : "I learn only when you say so") }
    }
    @objc private func openMind() { NSWorkspace.shared.open(Mind.folder) }
    @objc private func toggleLogin() {
        let s = SMAppService.mainApp
        do { if s.status == .enabled { try s.unregister() } else { try s.register() } }
        catch { Bar.shared.append("macOS did not take that: \(error.localizedDescription) You can set it yourself in System Settings › General › Login Items.", .error) }
        if s.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
    @objc private func stopTask() { AgentHub.shared.stopAll(reason: "stopped from the menu") }
    @objc private func stop() { Safety.shared.stop("menu") }
    @objc private func resume() { if byPerson("Resume") { Safety.shared.resume() } }
    /// As with the Resume button in the notch, only the person's own input counts.
    private func byPerson(_ item: String) -> Bool {
        if let who = stranger(NSApp.currentEvent) { Island.shared.refused(item, by: who); return false }
        return true
    }
    @objc private func letIn(_ i: NSMenuItem) {
        guard let p = i.representedObject as? Program, byPerson(p.short) else { return }
        if Strangers.welcomed(p) { Strangers.withdraw(p); Bar.shared.nod("\(p.short) may use the screen only") }
        else { Strangers.welcome(p); Bar.shared.nod("\(p.short) may use your files and messages") }
    }
    @objc private func pickAsking(_ i: NSMenuItem) { if let v = (i.representedObject as? String).flatMap(Safety.Asking.init(rawValue:)) { Safety.shared.asking = v } }
    @objc private func keepOut(_ i: NSMenuItem) {
        guard let a = i.representedObject as? [String], a.count == 2 else { return }
        // Any program may shut an app, but nothing is deleted then. Only the person opens it again.
        let other = stranger(NSApp.currentEvent)
        if !KeptOut.has(a[0]) { Bar.shared.append(KeptOut.shut([KeptOut.App(id: a[0], name: a[1])], sure: other == nil), .note); return }
        if let other { Island.shared.refused("Keep Out Of › \(a[1])", by: other); return }
        KeptOut.set(a[0], a[1], out: false)
        Bar.shared.nod("I may use \(a[1]) again")
    }
    @objc private func toggleVisible() { Hands.visible.toggle() }
    @objc private func pickOwn() { AgentHub.shared.toSession = false; AgentHub.shared.warm() }
    @objc private func pickSession() { AgentHub.shared.toSession = true }
    @objc private func toggleTicker() { Ticker.enabled.toggle() }
    @objc private func toggleCompanion() { Companion.shared.enabled.toggle() }
    @objc private func toggleWatch() {
        Engine.shared.alwaysWatch.toggle()
        UserDefaults.standard.set(!Engine.shared.alwaysWatch, forKey: "watchOff")
    }
    @objc private func showPlans() { PlanDesk.show() }
    @objc private func showAtWork() { if let i = Gallery.item("activity") { Gallery.show(i) } }
    @objc private func toggleIdeas() { Ideas.nudgesOn.toggle() }
    @objc private func toggleLooks() { First.looks.toggle() }
    @objc private func pickLevel(_ i: NSMenuItem) { if let l = (i.representedObject as? String).flatMap(AutoLevel.init(rawValue:)) { Auto.shared.level = l; Runner.levelChanged() } }
    private var trailApp: (id: String, name: String)? {
        let p = Engine.shared.frontPid
        guard p != 0, p != getpid(), let id = NSRunningApplication(processIdentifier: p)?.bundleIdentifier else { return nil }
        return (id, appName(p))
    }
    @objc private func toggleTrail() { let t = Trail.shared; t.on = !(t.on || t.pausedUntil != nil); Runner.levelChanged(); Bar.shared.nod(Trail.shared.on ? "I remember what you work on" : "I don’t remember it any more") }
    @objc private func pauseTrail() { let t = Trail.shared; if t.pausedUntil == nil { t.pause(until: Date().addingTimeInterval(3600)); Bar.shared.nod("Paused for an hour") } else { t.on = true; Bar.shared.nod("I remember again") } }
    @objc private func skipApp() {
        guard let a = trailApp else { return }
        let t = Trail.shared
        if t.skipped.contains(a.id) { t.skipped.remove(a.id); Bar.shared.nod("\(a.name) is remembered again") } else { t.skipped.insert(a.id); Runner.forget(.app(id: a.id, name: a.name)); Bar.shared.nod("\(a.name) is left out, and forgotten") }
    }
    @objc private func forgetHour() { Runner.forget(.since(Date().addingTimeInterval(-3600))); Bar.shared.append("The last hour is forgotten. What is open right now is not noted until you have been somewhere else.", .note) }
    @objc private func forgetTrail() {
        let a = NSAlert()
        a.messageText = "Forget everything you worked on?"
        a.informativeText = "Claude9 deletes the names and times it has noted on this Mac, and what it prepared from them. If Claude has been told some of it, your conversation starts afresh. Your files and windows are not touched."
        a.addButton(withTitle: "Forget Everything"); a.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        Runner.forget(.all)
        Bar.shared.append("Forgotten. What is open right now is not noted until you have been somewhere else.", .note)
    }
    @objc private func toggleLive() {
        if !Engine.shared.alwaysWatch { toggleWatch(); Senses.watches = true } else { Senses.watches.toggle() }
    }
    @objc private func pickAlways() { Senses.listen(true) }
    @objc private func pickHold() { Senses.listen(false) }
    @objc private func toggleMute() { Senses.toggleMute() }
    @objc private func pickPause(_ i: NSMenuItem) { if let v = i.representedObject as? Double { Senses.pause = v } }
    @objc private func toggleMacEar() { Senses.hearMac(!Senses.hearsMac) }
    @objc private func toggleVoice() { Senses.speaks.toggle(); if !Senses.speaks { MacSpeech.stop() } }
    @objc private func pickStay(_ i: NSMenuItem) { if let v = (i.representedObject as? String).flatMap(Widget.Stay.init(rawValue:)) { Widget.stay = v } }
    @objc private func pickModel(_ i: NSMenuItem) { AgentHub.shared.model = i.representedObject as? String ?? "" }
    @objc private func pickEffort(_ i: NSMenuItem) { AgentHub.shared.effort = i.representedObject as? String ?? "" }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func openAXSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc private func copyCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("claude mcp add --scope user claude9 -- \"\(ownExecutable.path)\" --mcp", forType: .string)
    }
    @objc private func showLog() {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Claude9")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        NSWorkspace.shared.open(dir)
    }
    /// The window of the tests is an app of its own: Claude9's own windows are never operated through Claude9.
    private var benchApp: URL? {
        let u = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("C9BenchTarget.app")
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }
    @objc private func benchTarget() { if let u = benchApp { NSWorkspace.shared.openApplication(at: u, configuration: NSWorkspace.OpenConfiguration()) } }

    func applicationWillTerminate(_ n: Notification) {
        // The Claude run that Claude9 started ends with it: it is not left acting with nothing to stop it.
        AgentHub.shared.stopAll(reason: "Claude9 is quitting", wait: true)
        if Parts.own { Trail.shared.flush() }
        Parts.quit()
        Engine.shared.sleepAgain()
        unlink(socketPath)
    }
}
