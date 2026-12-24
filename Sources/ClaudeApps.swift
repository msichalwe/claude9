import AppKit

/// Claude's own apps are used like any other: opening chats and sessions, writing to them, reading the answers. One thing in
/// them stays with the person: the questions in which Claude asks for a permission, and the settings that say how much it may
/// do without asking. An agent that could press "Allow" there would be waving itself through.
enum ClaudeApps {
    /// Tests: an app of mine that is to be taken for Claude's.
    static var pretend = ""
    static var notices = "com.apple.notificationcenterui"
    static func its(_ pid: pid_t) -> Bool { let b = bundleId(pid); return b.hasPrefix("com.anthropic.") || testMode && !pretend.isEmpty && b == pretend }

    private static func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive]) }
    private static func has(_ r: NSRegularExpression, _ s: String) -> Bool { r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }
    private static let end = "[\\s\\d.!⌘⏎↩⇧⌥⌃]*$"               // the shortcut can stand behind the name
    /// What answers such a question with yes. A chat can be called "Allow guests to upload": only the wordings of a button count.
    private static let yes = re("^(yes,? ?)?(always )?allow(\(end)| (once|always|all|access|it|this|that|for|in|on|until|anyway|and|bypass|tool|site|domain|folder|connection|network|command|edits?)\\b)"
        + "|^always allow\\b|^approve(\(end)| (once|always|all|and|plan|this|it|for)\\b)|^yes, (and|don.t|proceed|run)\\b|don.t ask again|^trust(\(end)| (this|folder|workspace|project|and)\\b)"
        + "|^accept(\(end)| (plan|and|all|once)\\b)|^(run|proceed|continue) (anyway|without)")
    /// How much it may do by itself.
    private static let mode = re("bypass permissions|skip permissions|^permission mode|^auto-?accept|^accept edits|^(turn on|enable|use|switch to) auto\\b|^auto mode")
    private static let modeItems: Set<String> = ["auto", "manual", "plan", "accept edits", "bypass permissions", "ask permissions", "default"]

    private static let ask = "Claude is asking the user for a permission there"
    private static func no(_ what: String) -> C9Error {
        C9Error("Not done: \(what). In Claude's own apps only the user answers permission questions and sets how much Claude may do by itself. Tell them in a few words that it is waiting for them, and go on with something else or stop. Do not try another route.")
    }

    /// Whether pressing something with this name is an answer that belongs to the person.
    static func reserved(_ label: String, role: String) -> Bool {
        let s = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, s.count < 90 else { return false }
        if has(yes, s) || has(mode, s) || Elsewhere.allows(s) { return true }
        return ["AXMenuItem", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXComboBox"].contains(role) && modeItems.contains(s.lowercased())
    }

    /// Before a click. `el`: what is there; nil when it cannot be told, and then nothing is pressed while a question is open.
    static func mayPress(_ pid: pid_t, _ el: AXUIElement?, _ info: ElInfo?) throws {
        try KeptOut.mayTouch(pid, el)
        // A notification in which macOS asks whether an app may do something: that answer is the person's as well.
        if let el, let i = info, bundleId(axPid(el)) == notices, [i.title, i.desc, i.value].contains(where: { has(yes, $0) || Elsewhere.allows($0) }) {
            throw C9Error("Not done: “\(clean(i.label, 40))” in a notification answers a permission question of macOS. Only the user answers those: tell them in a few words that it is waiting for them, and go on with something else or stop.")
        }
        guard its(pid) else { return }
        guard let el, var i = info else {
            if let p = question(pid) { throw no("\(ask) (“\(clean(p, 40))”), and what is at that point cannot be told") }
            return
        }
        var e = el
        for depth in 0..<4 {
            for s in [i.title, i.desc, i.value] where reserved(s, role: i.role) { throw no("“\(clean(s, 50))” is the user's to press") }
            if pressedByName.contains(i.role) && !i.label.isEmpty || depth == 3 { break }
            guard let p = i.parent else { break }
            e = p; i = elInfo(e)
            if !i.ok || ["AXWindow", "AXApplication", "AXWebArea", "AXScrollArea"].contains(i.role) { break }
        }
    }

    /// Before keys and text: a question that is open takes them as its answer (Return, 1, 2, Space).
    static func mayType(_ pid: pid_t, code: CGKeyCode? = nil, name: String = "", flags: CGEventFlags = []) throws {
        if KeptOut.some, bundleId(pid) == notices { try KeptOut.mayTouch(pid, nil) }        // the answer field in a banner
        guard its(pid) else { return }
        let cmd = flags.contains(.maskCommand), shift = flags.contains(.maskShift), ctrl = flags.contains(.maskControl)
        if cmd, shift, name == "m" { throw no("⇧⌘M opens the menu of permission modes") }
        if let code {
            let moves: Set<CGKeyCode> = [53, 116, 121, 115, 119]                       // Escape and the keys that scroll
            if moves.contains(code) || (cmd || ctrl) && code != 36 && code != 76 { return }
        }
        if let p = question(pid) { throw no("\(ask) (“\(clean(p, 40))”), and keys could answer it") }
    }

    /// The button of a permission question that is on the screen now, read afresh.
    static func question(_ pid: pid_t) -> String? {
        let (s, _) = Engine.shared.see(pid: pid, scope: "window", fresh: true, maxNodes: 1500)
        for n in s.nodes where n.enabled && pressedByName.contains(n.role) {
            // The button that shows the mode is always there; only an open question or menu counts.
            if has(yes, n.fullLabel) || n.role == "AXMenuItem" && reserved(n.fullLabel, role: n.role) { return n.fullLabel }
        }
        return nil
    }

    /// What typing there can bring about. `own`: Claude9's own Claude, which works on what the person has just typed.
    static func risk(_ pid: pid_t, _ deed: Deed, _ info: ElInfo?, own: Bool) -> Risk? {
        guard deed == .type else { return nil }
        var i = info
        if i == nil, case .element(_, let f) = focusOf(pid) { i = f }
        if let l = i?.label.lowercased(), l.contains("terminal") { return Risk(kind: .shell, why: "this is the terminal inside Claude, where text runs as commands") }
        return own ? nil : Risk(kind: .shell, why: "what is typed into Claude counts as your own words to it")
    }
}
