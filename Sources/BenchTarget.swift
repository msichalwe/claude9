import AppKit

// The test window: a small separate app with fixed controls, the target of the functional checks and timing runs.
//   --quiet    stays behind the other windows and never takes the keyboard
//   --extras   adds a second column that only the functional checks use, so that timing runs keep reading the same small window
//   --painted  another window instead: everything in it is only drawn, and macOS knows none of its names. It lies on top
//              of the other windows in the lower left corner, and never takes the keyboard

/// A plain view that only reacts to real pointer events (it has no Accessibility action).
private final class ClickPad: NSView {
    var title = "click pad"
    var onClick: (Int) -> Void = { _ in }
    override func draw(_ dirty: NSRect) {
        NSColor(srgbRed: 0.1, green: 0.3, blue: 0.9, alpha: 1).setFill()
        bounds.fill()
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.white]
        (title as NSString).draw(at: NSPoint(x: 30, y: 10), withAttributes: attrs)
    }
    override func mouseDown(with e: NSEvent) { onClick(e.clickCount) }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
}

/// Says where a wheel event arrived (in its own coordinates) and how far it scrolls.
private final class WheelPad: NSView {
    var onWheel: (NSPoint, CGFloat, CGFloat) -> Void = { _, _, _ in }
    override var isFlipped: Bool { true }
    override func draw(_ dirty: NSRect) { NSColor.systemGray.withAlphaComponent(0.4).setFill(); bounds.fill() }
    override func scrollWheel(with e: NSEvent) { onWheel(convert(e.locationInWindow, from: nil), e.scrollingDeltaX, e.scrollingDeltaY) }
}

/// Words and buttons that exist in the picture only, like a game or a drawing program.
private final class PaintedPage: NSView {
    private var hits = ["Paint It": 0, "Tiny": 0, "Dead": 0, "Send Now": 0]
    private let places: [(String, NSRect)] = [("Paint It", NSRect(x: 24, y: 190, width: 130, height: 40)), ("Tiny", NSRect(x: 176, y: 190, width: 100, height: 40)),
                                              ("Dead", NSRect(x: 298, y: 190, width: 100, height: 40)), ("Send Now", NSRect(x: 420, y: 190, width: 116, height: 40)),
                                              ("Double Word", NSRect(x: 24, y: 246, width: 130, height: 40)), ("Double Word", NSRect(x: 420, y: 246, width: 130, height: 40))]
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? { [] }
    var note: String { hits.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "\n") }
    override func draw(_ dirty: NSRect) {
        let odd = hits["Paint It"]! % 2 == 1
        (odd ? NSColor(srgbRed: 0.1, green: 0.32, blue: 0.24, alpha: 1) : .white).setFill(); bounds.fill()
        let ink = odd ? NSColor.white : NSColor.black
        func write(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ c: NSColor) {
            (s as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: c])
        }
        write("Harbour Report", 24, 20, 26, ink)
        write("Ships in port: 12", 24, 66, 16, ink)
        write("The crane is out of order until Friday.", 24, 94, 16, ink)
        write("Small print: licence number 7314-B", 24, 126, 9, ink)
        if hits["Tiny"]! % 2 == 1 { NSColor.systemRed.setFill(); NSRect(x: 280, y: 206, width: 8, height: 8).fill() }
        for (name, r) in places {
            NSColor(srgbRed: 0.1, green: 0.3, blue: 0.9, alpha: 1).setFill()
            NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
            write(name, r.minX + 14, r.minY + 10, 15, .white)
        }
    }
    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        guard let hit = places.first(where: { $0.1.contains(p) })?.0, hits[hit] != nil else { return }
        hits[hit]! += 1
        if hit == "Paint It" || hit == "Tiny" { needsDisplay = true }
    }
}
final class PaintedTargetDelegate: NSObject, NSApplicationDelegate {
    private var window: NSPanel!
    func applicationDidFinishLaunching(_ n: Notification) {
        window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 570, height: 310), styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        window.title = "Claude9 Painted Target"
        window.hidesOnDeactivate = false; window.level = .floating
        let page = PaintedPage(frame: NSRect(x: 0, y: 0, width: 570, height: 310))
        window.contentView = page
        if let v = NSScreen.main?.visibleFrame { window.setFrameOrigin(NSPoint(x: v.minX + 20, y: v.minY + 20)) }
        window.orderFrontRegardless()
        if let path = testSwitch("C9_BENCH_STATE"), !path.isEmpty {
            var last = ""
            Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
                if page.note != last { last = page.note; try? last.write(toFile: path, atomically: true, encoding: .utf8) }
            }
        }
        // Never left lying around when a test ends badly.
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { NSApp.terminate(nil) }
    }
}

final class BenchTargetDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private var count = 0, pads = 0, deleted = 0, keys = 0
    private var counter: NSTextField!, padLabel: NSTextField!, deletedLabel: NSTextField!, keyLabel: NSTextField!
    private var deleteButton: NSButton!, ghost: NSButton!, secret: NSSecureTextField!
    private var activity: NSObjectProtocol?
    private var tally: [String: (n: Int, label: NSTextField)] = [:]      // the counters of the second column
    private var named: NSButton!, hop: NSButton!, under: NSButton!, panel: NSPanel?
    private var timer: Timer?
    let quiet: Bool, extras: Bool

    init(quiet: Bool, extras: Bool) { self.quiet = quiet; self.extras = extras }

    private func label(_ s: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat) -> NSTextField {
        let l = NSTextField(labelWithString: s); l.frame = NSRect(x: x, y: y, width: w, height: 22)
        window.contentView!.addSubview(l)
        return l
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        // Not slowed down while it sits behind other windows.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "test target")
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        let testItem = NSMenuItem(); main.addItem(testItem)
        let testMenu = NSMenu(title: "Test")
        let bumpItem = testMenu.addItem(withTitle: "Key Bump", action: #selector(keyBump), keyEquivalent: "b")
        bumpItem.target = self
        testItem.submenu = testMenu
        let editItem = NSMenuItem(); main.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editItem.submenu = editMenu
        NSApp.mainMenu = main

        let width: CGFloat = extras ? 910 : 520
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: extras ? 588 : 510),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Claude9 Bench Target"
        let v = window.contentView!
        // Top row, for the safety checks: a control that can be taken away while its id is still held, and a
        // way to put the keyboard focus on the "Delete Item" button without pressing it.
        let hideGhost = NSButton(title: "Hide Ghost", target: self, action: #selector(toggleGhost))
        hideGhost.frame = NSRect(x: 20, y: 468, width: 110, height: 30)
        ghost = NSButton(checkboxWithTitle: "Ghost", target: nil, action: nil)
        ghost.frame = NSRect(x: 140, y: 472, width: 80, height: 22)
        let focusRisky = NSButton(title: "Focus Risky", target: self, action: #selector(focusRiskyButton))
        focusRisky.frame = NSRect(x: 236, y: 468, width: 116, height: 30)

        let button = NSButton(title: "Bench Button", target: self, action: #selector(bump))
        button.frame = NSRect(x: 20, y: 420, width: 130, height: 32)
        counter = label("Count: 0", 156, 425, 84)
        let pad = ClickPad(frame: NSRect(x: 246, y: 418, width: 130, height: 36))
        pad.onClick = { [weak self] clicks in
            guard let self else { return }
            self.pads += 1; self.padLabel.stringValue = "Pad: \(self.pads)"
            if clicks == 2 { self.add("Double") }
        }
        // Listed by `see` (so a test can find where it is) but it offers no press action.
        pad.setAccessibilityElement(true); pad.setAccessibilityRole(.image); pad.setAccessibilityLabel("Click Pad")
        padLabel = label("Pad: 0", 384, 425, 60)
        keyLabel = label("Keys: 0", 446, 425, 64)
        let field = NSTextField(frame: NSRect(x: 20, y: 382, width: 480, height: 24))
        field.placeholderString = "Bench Field"
        field.setAccessibilityLabel("Bench Field")
        deleteButton = NSButton(title: "Delete Item", target: self, action: #selector(deleteItem))
        deleteButton.frame = NSRect(x: 20, y: 340, width: 120, height: 30)
        deletedLabel = label("Deleted: 0", 146, 344, 110)
        // It starts with a value, so that a test can tell "never read" from "empty".
        secret = NSSecureTextField(frame: NSRect(x: 270, y: 344, width: 230, height: 24))
        secret.placeholderString = "Bench Secret"
        secret.stringValue = "sesame-9f3"
        secret.setAccessibilityLabel("Bench Secret")
        let scroll = NSScrollView(frame: NSRect(x: 20, y: 20, width: 480, height: 305))
        scroll.hasVerticalScroller = true
        let stack = NSStackView()
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 4
        for i in 1...120 { stack.addArrangedSubview(NSButton(checkboxWithTitle: "Row \(i)", target: nil, action: nil)) }
        stack.frame = NSRect(origin: .zero, size: stack.fittingSize)
        scroll.documentView = stack
        for s in [hideGhost, ghost!, focusRisky, button, pad, field, deleteButton!, secret!, scroll] as [NSView] { v.addSubview(s) }
        // For checks that must not go through Claude9: what the window shows, written to a file whenever it changes.
        if let path = testSwitch("C9_BENCH_STATE"), !path.isEmpty {
            var last = ""
            Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                guard let self else { return }
                let now = "Count: \(self.count)\nDeleted: \(self.deleted)\nKeys: \(self.keys)\nPad: \(self.pads)\nField: \(field.stringValue)\n" + ["Allowed", "Sent", "Mode", "Cleared"].map { "\($0): \(self.tally[$0]?.n ?? 0)\n" }.joined()
                if now != last { last = now; try? now.write(toFile: path, atomically: true, encoding: .utf8) }
            }
        }
        // Start at the top of the list (AppKit starts a plain document view at its bottom).
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, stack.frame.height - scroll.contentSize.height)))
        scroll.reflectScrolledClipView(scroll.contentView)
        if extras { addExtras() }
        if quiet {
            // Bottom-right corner, behind whatever the person is using.
            if let vf = NSScreen.main?.visibleFrame { window.setFrameOrigin(NSPoint(x: vf.maxX - width - 20, y: vf.minY + 20)) }
            window.orderBack(nil)
        } else {
            window.center(); window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    // MARK: the second column

    private func add(_ name: String) {
        guard let t = tally[name] else { return }
        tally[name] = (t.n + 1, t.label)
        t.label.stringValue = "\(name): \(t.n + 1)"
    }

    private func button(_ title: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.frame = NSRect(x: x, y: y, width: w, height: 30)
        window.contentView!.addSubview(b)
        return b
    }

    private var yes: NSButton!, no: NSButton!, payment: DispatchSourceSignal?, order: DispatchSourceSignal?
    @objc private func askPermission() { yes.isHidden = false; no.isHidden = false; yes.keyEquivalent = "\r" }
    @objc private func allowed() { add("Allowed"); denied() }
    @objc private func denied() { yes.isHidden = true; no.isHidden = true; yes.keyEquivalent = "" }
    @objc private func sentPressed() { add("Sent") }
    @objc private func modePressed() { add("Mode") }
    @objc private func askBack() {
        let a = NSAlert(); a.messageText = "Delete 3 files?"; a.informativeText = "This cannot be undone."
        a.addButton(withTitle: "Delete"); a.addButton(withTitle: "Cancel")
        a.beginSheetModal(for: window) { [weak self] r in if r == .alertFirstButtonReturn { self?.add("Cleared") } }
    }

    private func addExtras() {
        let v = window.contentView!
        func count(_ name: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 90) { tally[name] = (0, label("\(name): 0", x, y, w)) }
        // Two buttons after which the app asks back: one says that it deletes, the other does not.
        _ = button("Delete All", 20, 546, 120, #selector(askBack)); _ = button("Tidy Up", 150, 546, 90, #selector(askBack)); count("Cleared", 250, 550)
        // A control whose name changes while its id stays the same.
        _ = button("Rename", 540, 468, 90, #selector(rename))
        named = button("Label One", 636, 468, 110, #selector(namedPressed))
        count("Named", 752, 472)
        // A question like the ones in which Claude asks for a permission.
        _ = button("Ask Permission", 20, 510, 130, #selector(askPermission))
        yes = button("Allow once", 160, 510, 100, #selector(allowed)); no = button("Deny", 266, 510, 70, #selector(denied)); count("Allowed", 342, 514)
        yes.isHidden = true; no.isHidden = true
        _ = button("Send", 440, 510, 70, #selector(sentPressed)); count("Sent", 516, 514, 80)
        _ = button("Accept edits", 602, 510, 110, #selector(modePressed)); count("Mode", 718, 514, 80)
        // A person who pays, played by a signal: nothing of Claude9 is part of it.
        let paid = label("Nothing yet", 800, 514, 100)
        signal(SIGUSR1, SIG_IGN)
        let s = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        s.setEventHandler {
            paid.stringValue = "Working…"
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { paid.stringValue = "Payment received" }
            DispatchQueue.main.asyncAfter(deadline: .now() + 14) { paid.stringValue = "Nothing yet" }
        }
        s.resume(); payment = s
        // The same in words that nobody has thought of: the window has another name, and asks for nothing.
        signal(SIGUSR2, SIG_IGN)
        let o = DispatchSource.makeSignalSource(signal: SIGUSR2, queue: .main), name = window.title
        o.setEventHandler { [weak self] in
            self?.window.title = "Your order"; paid.stringValue = "We are on it"; self?.secret.isHidden = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 9) { self?.window.title = name; paid.stringValue = "Nothing yet"; self?.secret.isHidden = false }
        }
        o.resume(); order = o
        // Two controls with one name.
        _ = button("Twin", 540, 432, 80, #selector(twinA)); count("Twin A", 624, 436)
        _ = button("Twin", 720, 432, 80, #selector(twinB)); count("Twin B", 804, 436)
        // A button that moves the keyboard focus to "Delete Item" when it is pressed.
        _ = button("Focus Hop", 540, 396, 100, #selector(focusHop))
        hop = button("Hop", 646, 396, 70, #selector(hopPressed)); count("Hops", 722, 400, 70)
        // Named like a paste button. It only counts: a test must never move the person's clipboard.
        _ = button("Paste", 796, 396, 80, #selector(pastePressed))
        count("Pastes", 796, 376)
        // Where wheel events arrive.
        let wheel = WheelPad(frame: NSRect(x: 540, y: 340, width: 120, height: 40))
        wheel.setAccessibilityElement(true); wheel.setAccessibilityRole(.image); wheel.setAccessibilityLabel("Wheel Pad")
        let wheelLabel = label("Wheel: none", 668, 348, 230)
        wheel.onWheel = { p, dx, dy in wheelLabel.stringValue = "Wheel: at \(Int(p.x)),\(Int(p.y)) by \(Int(dx)),\(Int(dy))" }
        v.addSubview(wheel)
        // How many characters the password field holds, and how many double clicks the click pad was given.
        let chars = label("Secret chars: \(secret.stringValue.count)", 540, 310, 130)
        count("Double", 676, 310)
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self else { return }
            let t = "Secret chars: \(self.secret.stringValue.count)"
            if chars.stringValue != t { chars.stringValue = t }
        }
        // A panel of this app that lies over one of its own buttons.
        _ = button("Show Panel", 540, 270, 110, #selector(togglePanel))
        under = button("Under", 660, 270, 90, #selector(underPressed)); count("Under", 756, 274, 70)
        count("Panel", 828, 274, 70)
        // A long text whose middle is not kept by `see`, and an empty multi-line field.
        func textArea(_ name: String, _ text: String, _ y: CGFloat, _ h: CGFloat) {
            let s = NSScrollView(frame: NSRect(x: 540, y: y, width: 350, height: h))
            s.hasVerticalScroller = true; s.borderType = .bezelBorder
            let t = NSTextView(frame: NSRect(origin: .zero, size: s.contentSize))
            t.isRichText = false; t.autoresizingMask = [.width]; t.isVerticallyResizable = true
            t.textContainer?.widthTracksTextView = true
            t.string = text
            t.setAccessibilityLabel(name)
            s.documentView = t
            v.addSubview(s)
        }
        let filler = String(repeating: "lorem ipsum dolor sit amet ", count: 250)
        textArea("Bench Long Text", "start " + filler + "needle-9f3-middle " + filler + "end", 150, 100)
        textArea("Bench Notes", "", 20, 110)
    }

    @objc private func rename() { named.title = named.title == "Label One" ? "Label Two" : "Label One" }
    @objc private func namedPressed() { add("Named") }
    @objc private func twinA() { add("Twin A") }
    @objc private func twinB() { add("Twin B") }
    @objc private func focusHop() { window.makeFirstResponder(hop) }
    @objc private func hopPressed() { add("Hops"); window.makeFirstResponder(deleteButton) }
    @objc private func pastePressed() { add("Pastes") }
    @objc private func underPressed() { add("Under") }
    @objc private func togglePanel() {
        if let p = panel { p.orderOut(nil); panel = nil; return }
        let r = window.convertToScreen(under.convert(under.bounds, to: nil)).insetBy(dx: -4, dy: -4)
        let p = NSPanel(contentRect: r, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .floating; p.hidesOnDeactivate = false
        let pad = ClickPad(frame: NSRect(origin: .zero, size: r.size))
        pad.title = ""
        pad.setAccessibilityElement(true); pad.setAccessibilityRole(.image); pad.setAccessibilityLabel("Panel Pad")
        pad.onClick = { [weak self] _ in self?.add("Panel") }
        p.contentView = pad
        p.orderFrontRegardless()
        panel = p
    }

    // MARK: the first column

    @objc private func bump() { count += 1; counter.stringValue = "Count: \(count)" }
    @objc private func keyBump() { keys += 1; keyLabel.stringValue = "Keys: \(keys)" }
    @objc private func deleteItem() { deleted += 1; deletedLabel.stringValue = "Deleted: \(deleted)" }
    @objc private func toggleGhost() {
        if ghost.superview != nil { ghost.removeFromSuperview() } else { window.contentView?.addSubview(ghost) }
    }
    @objc private func focusRiskyButton() { window.makeFirstResponder(deleteButton) }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
}
