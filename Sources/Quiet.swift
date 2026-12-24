import AppKit

/// Apps that hold what is most a person's own: what people write to them, their diary, contacts, notes and pictures.
/// Claude9's own Claude works in them like in any other. Another program asks once before it gets to see one (Strangers).
enum TheirOwn {
    private static let more: Set<String> = [
        "com.apple.FaceTime", "com.apple.mobilephone", "com.apple.AddressBook", "com.apple.iCal", "com.apple.reminders", "com.apple.Notes",
        "com.apple.Photos", "com.apple.journal", "com.apple.VoiceMemos", "com.apple.findmy", "com.apple.freeform", "com.apple.Stickies",
        "com.apple.ScreenContinuity",
        "org.mozilla.thunderbird", "com.freron.MailMate", "it.bloop.airmail2", "com.superhuman.electron", "com.flexibits.fantastical2.mac",
        "com.busymac.busycal3", "com.busymac.busycontacts", "com.bloombuilt.dayone-mac", "net.shinyfrog.bear", "com.evernote.Evernote",
    ]
    static let bundles = chatApps.union(mailApps).union(more)
    static func has(_ bundle: String) -> Bool { bundles.contains(bundle) || testMode && !bundle.isEmpty && testSwitch("CLAUDE9_THEIRS") == bundle }

    /// Claude9's own Claude looks everywhere, and so does a program that the person has let in.
    static func open(_ c: Conn) -> Bool { c.mine || c.program.map(Strangers.welcomed) ?? true }
    /// Asks where that is due. True: they were asked just now, so what is in front may be something else by now.
    static func ask(_ pid: pid_t, _ c: Ctx) throws -> Bool {
        guard !open(c.conn), has(bundleId(pid)) else { return false }
        try Strangers.check("look into \(appName(pid))", c)
        return true
    }
    /// Those that have a window on the screen right now.
    static func onScreen() -> Set<pid_t> { Set(Screen.windows().filter { $0.layer == 0 }.map(\.pid)).filter { has(bundleId($0)) } }

    /// What they are called on this Mac, as the log names them.
    static let names: Set<String> = {
        var out: Set<String> = ["Messages", "Mail", "FaceTime", "Phone", "Contacts", "Calendar", "Reminders", "Notes", "Photos", "Journal", "WhatsApp", "Telegram", "Signal", "Slack", "Discord", "Microsoft Teams", "Microsoft Outlook"]
        for b in bundles {
            guard let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: b) else { continue }
            out.insert(u.deletingPathExtension().lastPathComponent)
            let n = FileManager.default.displayName(atPath: u.path)
            out.insert(n.hasSuffix(".app") ? String(n.dropLast(4)) : n)
        }
        return out.filter { $0.count > 1 }
    }()
}

/// What the activity log keeps, and what another program reads about steps that are not its own: what kind of step it was, in
/// which app, and the names of buttons and menus. Nothing that the person has typed or was told, and nothing that stands in
/// their windows: a line of a list, a link, a cell and a picture are “called” what is in them.
enum Quiet {
    private static let named: Set<String> = ["Button", "MenuItem", "MenuBarItem", "MenuButton", "PopUpButton", "CheckBox", "RadioButton", "Tab", "Switch", "Toggle",
                                             "Slider", "ComboBox", "TextField", "SearchField", "DisclosureTriangle", "Incrementor"]
    /// Where people write to each other a button can be a whole conversation. Only these names are kept there.
    private static let usual: Set<String> = ["send", "delete", "archive", "trash", "move to trash", "junk", "reply", "reply all", "forward", "ok", "done", "cancel", "close", "back", "next", "save", "edit", "undo",
                                             "search", "compose", "new message", "new note", "new event", "attach", "call", "join", "leave", "mute", "unmute", "accept", "decline", "allow", "don’t allow", "post", "share", "open", "add"]

    /// Every “…” becomes “…”, unless it is the name of a button or a menu.
    static func line(_ s: String) -> String {
        guard s.contains("“") else { return s }
        let theirs = TheirOwn.names.contains { s.contains(" in \($0)") }
        var out = "", word = "", rest = Substring(s)
        while let c = rest.first {
            guard c == "“" else { out.append(c); if c.isLetter { word.append(c) } else if c != " " || out.hasSuffix("  ") { word = "" } else if rest.dropFirst().first != "“" { word = "" }; rest.removeFirst(); continue }
            // To the mark that closes it. A name can have such marks of its own; one that never closes goes to the end.
            var depth = 0, end = rest.endIndex, i = rest.startIndex
            while i < rest.endIndex {
                if rest[i] == "“" { depth += 1 } else if rest[i] == "”" { depth -= 1; if depth == 0 { end = rest.index(after: i); break } }
                i = rest.index(after: i)
            }
            let all = rest[rest.startIndex..<end], name = all.dropFirst().last == "”" ? all.dropFirst().dropLast() : all.dropFirst()
            let keeps = named.contains(word) && name.count <= 32 && !name.contains("“") && (!theirs || usual.contains(name.lowercased()))
            out += keeps ? String(all) : "“…”"
            word = ""; rest = rest[end...]
        }
        return out
    }
    /// What a title says without what the person has put in: “Learn a command: “tidy up”” is “Learn a command”.
    static func title(_ s: String) -> String {
        let l = line(s)
        return l.range(of: ": ").map { String(l[..<$0.lowerBound]) } ?? l
    }
}
