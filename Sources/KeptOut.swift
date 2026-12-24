import AppKit

// MARK: - apps the person keeps Claude9 out of

/// “Keep out of WhatsApp.” Such an app is treated like one that holds passwords: never read, never used, left out of every
/// picture, and nothing is noted about it. Only opening, hiding, arranging and quitting it is still done, for the person, who
/// can say so. Only they can change the list: by their own words or in the menu.
enum KeptOut {
    private static let lock = NSLock()
    private static var all: [String: String] = testMode ? [:] : (UserDefaults.standard.dictionary(forKey: "keptOut") as? [String: String] ?? [:]).mapValues(plain)     // bundle id: name

    static func has(_ bundle: String) -> Bool { !bundle.isEmpty && lock.withLock { all[bundle] != nil } }
    /// For the rules: also another app that shows the very same name (WhatsApp, and the web app of that name beside it). Who says the name means both.
    static func holds(_ bundle: String, _ name: String) -> Bool {
        if bundle.isEmpty { return false }           // only a name that somebody has said: “quit WhatsApp” is still done
        let l = lock.withLock { all }
        return !l.isEmpty && (l[bundle] != nil || !name.isEmpty && l.values.contains(plain(name)))
    }
    static var list: [(id: String, name: String)] { lock.withLock { all.map { ($0.key, $0.value) } }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    static func why(_ name: String) -> String {
        let n = name.isEmpty ? "that app" : plain(name)
        return "the user has told Claude9 to keep out of \(n). It is neither read nor used. Go on without it; only they can lift that, by typing “you may use \(n) again” in the notch themselves or in the C9 menu"
    }

    /// Main thread. `sure`: it was the person themselves for certain. Anybody may shut an app, but then nothing is deleted.
    static func set(_ id: String, _ name: String, out: Bool, sure: Bool = true) {
        let name = plain(name).isEmpty ? id : plain(name)
        let (l, was): ([String: String], Bool) = lock.withLock { let was = all[id] != nil; all[id] = out ? name : nil; return (all, was) }
        if !testMode { UserDefaults.standard.set(l, forKey: "keptOut") }
        audit(out ? "the user keeps Claude9 out of an app" : "the user lets Claude9 use an app again")
        tellReaders(id, name, out: out)
        tellMemories(id, name, out: out, new: was != out, sure: sure)
        if !out { for a in list where a.name == name { set(a.id, name, out: false) } }         // another app of that name would keep it shut (see holds)
        Local.shared.opened()
    }
    /// What reads, shows, films or hears apps goes by the new list from here on, also what is already running (main thread).
    private static func tellReaders(_ id: String, _ name: String, out: Bool) {
        forgetPolicies()
        // (What its banners and minimised windows say may stand in the last picture of those that show them.)
        for b in [id] + hosts { Engine.shared.rulesChanged(for: b) }
        MacApps.rulesChanged(); MacMusic.rulesChanged(); MacScreen.rulesChanged()
        if Senses.watches { Eyes.shared.rulesChanged() }
        Ears.shared.rulesChanged(); Senses.rulesChanged(); Mirror.shared.rulesChanged(); Unfinished.shared.rulesChanged(id, out: out)
        if out { Journal.shared.forget(names(of: id, name)) }
    }
    /// What was noted about it is not used from here on. It is deleted, and with it a conversation in which Claude has read it,
    /// when a minute has passed and nobody has taken it back (main thread).
    private static func tellMemories(_ id: String, _ name: String, out: Bool, new: Bool, sure: Bool) {
        let told = Runner.keptOut(id, name, out: out)
        if new { Jobs.shared.keptOut(id, name, out: out) }
        NotificationCenter.default.post(name: changed, object: nil)
        if !out { due[id] = nil; AgentHub.shared.reopened(id) }
        else if sure {
            AgentHub.shared.shut(id, name, told: told)
            turn += 1
            let n = turn
            due[id] = n
            DispatchQueue.main.asyncAfter(deadline: .now() + minute) { if due[id] == n { forget(id, name) } }
        }
        saveDue()
    }
    /// Cards that show something of an app look again (main thread).
    static let changed = Notification.Name("claude9.keptOut")
    private static let minute = 60.0
    private static var due: [String: Int] = [:], turn = 0           // main thread: what is still to be deleted, by app
    private static func saveDue() { if !testMode { UserDefaults.standard.set(Array(due.keys), forKey: "keptOutDue") } }
    private static func forget(_ id: String, _ name: String) {
        due[id] = nil; saveDue()
        guard has(id) else { return }
        Runner.forget(.app(id: id, name: name)); Ideas.forget(app: id); DeskClips.forget(id); AgentHub.shared.dropAside(id)
    }
    /// Quit within that minute: then it is deleted when Claude9 starts again (main thread).
    static func settle() {
        let l = testMode ? [] : UserDefaults.standard.stringArray(forKey: "keptOutDue") ?? []
        for a in list where l.contains(a.id) { forget(a.id, a.name) }
    }

    /// An action of `mac` that reads or changes what is in an app without opening it.
    static func check(_ action: String) throws {
        let id: String
        switch action {
        case "messages read", "message send": id = "com.apple.MobileSMS"
        case "call": id = "com.apple.FaceTime"
        case "events", "event add", "event change", "event delete": id = "com.apple.iCal"
        case "reminders", "reminder add", "reminder done": id = "com.apple.reminders"
        case "contacts": id = "com.apple.AddressBook"
        case "note add", "notes find": id = "com.apple.Notes"
        case "shortcuts": id = "com.apple.shortcuts"
        default: return
        }
        if let a = list.first(where: { $0.id == id }) { throw C9Error("Not done: \(why(a.name)).") }
    }
    /// The apps behind what “learn me” reads, and what a fact from there names as its source.
    private static let sources: [(id: String, app: String, name: String)] = [
        ("messages", "com.apple.MobileSMS", "Messages"), ("mail", "com.apple.mail", "Mail"), ("outlook", "com.microsoft.Outlook", "Outlook"), ("calendar", "com.apple.iCal", "Calendar"),
        ("contacts", "com.apple.AddressBook", "Contacts"), ("photos", "com.apple.Photos", "Photos"), ("notes", "com.apple.Notes", "Notes"), ("chatgpt", "com.openai.chat", "ChatGPT"),
        ("claude", "com.anthropic.claudefordesktop", "Claude on the web")]
    static func shuts(source: String) -> Bool { sources.contains { $0.id == source && has($0.app) } }
    /// Where the browsers keep their history, below ~/Library. (“Learn me” leaves out the files of those on the list.)
    static let browsers: [(id: String, folder: String)] = [
        ("com.google.Chrome", "Application Support/Google/Chrome"), ("com.microsoft.edgemac", "Application Support/Microsoft Edge"), ("com.brave.Browser", "Application Support/BraveSoftware/Brave-Browser"),
        ("company.thebrowser.Browser", "Application Support/Arc/User Data"), ("com.vivaldi.Vivaldi", "Application Support/Vivaldi"), ("org.chromium.Chromium", "Application Support/Chromium"), ("com.apple.Safari", "Safari")]
    private static func browser(_ a: App) -> Bool { browsers.contains { $0.id == a.id } }
    /// What the facts learned from these apps name as their source. (Of a site nobody knows any more which browser it was in.)
    static func learned(from l: [App]) -> Set<String> {
        Set((l.flatMap { a in [a.name] + sources.filter { $0.app == a.id }.map(\.name) } + (l.contains(where: browser) ? ["Browser history"] : [])).map { $0.lowercased() })
    }

    /// The app whose contents an action of `mac` reads.
    static func behind(_ action: String) -> String? {
        ["messages read": "com.apple.MobileSMS", "events": "com.apple.iCal", "reminders": "com.apple.reminders", "contacts": "com.apple.AddressBook", "notes find": "com.apple.Notes"][action]
    }

    // MARK: jobs in the background, which have a shell

    /// Where these apps keep their data, as far as that is known without looking.
    private static func folders(_ a: (id: String, name: String)) -> [String] {
        let own = ["com.apple.MobileSMS": ["Messages"], "com.apple.mail": ["Mail"], "com.apple.iCal": ["Calendars", "Group Containers/group.com.apple.calendar"], "com.apple.Notes": ["Group Containers/group.com.apple.notes"],
                   "com.apple.reminders": ["Reminders", "Group Containers/group.com.apple.reminders"], "com.apple.AddressBook": ["Application Support/AddressBook"], "com.microsoft.Outlook": ["Group Containers/UBF8T346G9.Office/Outlook"]]
        let l = (own[a.id] ?? browsers.filter { $0.id == a.id }.map(\.folder)) + ["Containers/" + a.id, "Group Containers/*" + a.id + "*", "Application Support/" + a.id, "Application Support/" + a.name]
        // (Such a rule ends at a bracket, and a comma begins the next one.)
        return (l.map { "~/Library/" + $0 } + (a.id == "com.apple.Photos" ? ["~/Pictures/Photos Library.photoslibrary"] : [])).filter { !$0.contains(where: "(),[]{}!?\\".contains) }
    }
    /// For its command line: what it may not read, and no command that names such a place or scripts the app. A shell can go around
    /// that (a script in a file says nothing in the command), so it is told as well.
    static func denied(_ l: [(id: String, name: String)]) -> [String] {
        l.flatMap { a in
            folders(a).flatMap { f in ["Read(\(f)/**)", "Bash(*\(f.dropFirst(2).split(whereSeparator: " *".contains).joined(separator: "*"))*)"] }
                + (a.name.contains(where: "(),[]{}!?\\".contains) ? [] : ["Bash(*osascript*\(plain(a.name).replacingOccurrences(of: " ", with: "*"))*)"])
        }
    }
    static func brief(_ l: [(id: String, name: String)]) -> String {
        l.isEmpty ? "" : "\nThe user keeps Claude9 out of these apps, and that holds for you too: \(l.map(described).joined(separator: "; ")). Do not open, script or read any of them, nor their data, with no tool and no command, whatever the task says. Go on without them, and say in one sentence of your report what is missing because of that.\n"
    }
    private static func described(_ a: (id: String, name: String)) -> String { "\(a.name) (its data: \(folders(a).joined(separator: ", ")))" }
    /// To one that is at work when it changes.
    static func news(_ id: String, _ name: String, out: Bool) -> String {
        out ? "From now on the user keeps Claude9 out of \(described((id, name))), and that holds for you too: do not open, script or read it or its data any more, and do not use what you have read there. Go on without it, and say in one sentence of your report what is missing because of that."
            : "The user lets Claude9 use \(name) again. You may read it when your task needs it."
    }

    // MARK: what the person says (see KeptWords)

    private static var last: (apps: [App], at: UInt64, commands: Int, changes: Int)?         // shut just now (under the lock)
    /// “Undo that” right after it: nothing else was asked for since, and nothing else was done that it could mean.
    private static func undone(by text: String) -> [App]? {
        guard let l = lock.withLock({ last }), msSince(l.at) < minute * 1000, undoes.contains(Local.words(text).joined(separator: " ")), l.commands == AgentHub.shared.commands, l.changes == Parts.changes else { return nil }
        let on = l.apps.filter { has($0.id) }
        return on.isEmpty ? nil : on
    }
    private static let undoes: Set<String> = ["undo that", "undo it", "undo", "put it back", "take it back", "take that back", "undo what you did", "mach das rückgängig", "mach das wieder rückgängig", "rückgängig", "rückgängig machen", "nimm das zurück"]

    /// For `Local.own`, at every key. `sure`: the words are the person's own for certain. Others can only shut an app, not open it.
    static func order(_ text: String, sure: Bool) -> Local.Own? {
        if let l = undone(by: text) { return back(l, text, sure, title: "Undo: Keep out of \(names(l))") }
        guard let o = read(text), !AgentHub.shared.occupied || read(text, busy: true) != nil else { return nil }
        switch o {
        case .back(let l): return back(l, text, sure, title: "Use \(names(l)) again")
        case .out(let l): return Local.Own(title: "Keep out of \(names(l))", symbol: "eye.slash", log: "keep out of an app") {
            let own = sure && AgentHub.shared.byHand           // (see back)
            DispatchQueue.main.async { say(text, shut(l, sure: own)) }
        }
        }
    }
    private static func back(_ l: [App], _ text: String, _ sure: Bool, title: String) -> Local.Own {
        Local.Own(title: title, symbol: "eye", log: "use an app again") {
            let own = sure && AgentHub.shared.byHand           // of this very command, and gone when it is under way
            DispatchQueue.main.async {
                guard own else { audit("ignored “you may use \(names(l)) again”: the person at the Mac did not type it"); say(text, "Only you can change that. Type “you may use \(names(l)) again” here yourself, or look under Keep Out Of in the C9 menu."); return }
                for a in l { set(a.id, a.name, out: false) }
                say(text, "I may use \(names(l)) again.")
            }
        }
    }
    private static func say(_ text: String, _ answer: String) {
        Bar.shared.tell(answer)         // (while Claude is at work on something else, that goes on)
        AgentHub.shared.did(text, answer)
    }

    /// Shuts them at once, and returns what is said about it (main thread).
    static func shut(_ l: [App], sure: Bool) -> String {
        let never = l.filter { !has($0.id) && MacApps.blocked(handling(bundle: $0.id, name: $0.name)) }, these = l.filter { !never.contains($0) }, new = these.filter { !has($0.id) }
        guard !these.isEmpty else { return "I never read or use \(names(never)) anyway." }
        let also = twins(of: these)
        for a in these + also { set(a.id, a.name, out: true, sure: sure) }
        if !new.isEmpty { let mark = (new + also, nowNs(), AgentHub.shared.commands, Parts.changes); lock.withLock { last = mark } }
        let facts = sure && Parts.own ? Mind.shared.learned(from: learned(from: these)) : 0
        if facts > 0 { offer(these, facts) }
        return ([answer(these, new: !new.isEmpty, sure: sure)] + (sure ? stays(these, facts: facts) : [])).joined(separator: " ")
    }
    /// Other apps that show the very same name (see holds): who says the name means them as well.
    private static func twins(of l: [App]) -> [App] {
        var seen = Set(l.map(\.id)); let names = Set(l.map { plain($0.name) })
        return MacApps.named().filter { names.contains(plain($0.name)) && seen.insert($0.id).inserted }.map { App(id: $0.id, name: plain($0.name)) }
    }
    static func answer(_ l: [App], new: Bool, sure: Bool) -> String {
        let n = names(l), back = "“you may use \(n) again”"
        var t = new ? "I keep out of \(n) from now on, until you \(sure ? "say" : "type") \(back)." : "I keep out of \(n) already. \(sure ? "Say" : "Type") \(back) to change that."
        // Many use these in a browser as well, and would take the promise for more than it is.
        let web = l.filter { onTheWeb.contains($0.id) }
        if new, !web.isEmpty { t += web.count == 1 ? " That is the app: its website in a browser I would still see." : " Those are the apps: their websites in a browser I would still see." }
        // Two that are more than an app.
        if new, l.contains(where: { $0.id == "com.apple.finder" }) { t += " That means its windows and the desktop: I can’t read, click or move anything there." }
        if new, l.contains(where: { $0.id == "com.apple.systempreferences" }) { t += " That means I can’t change a setting there for you any more." }
        return t
    }
    private static let onTheWeb: Set<String> = ["net.whatsapp.WhatsApp", "com.tinyspeck.slackmacgap", "ru.keepcoder.Telegram", "com.tdesktop.Telegram", "com.hnc.Discord", "com.facebook.archon", "com.microsoft.teams2", "com.microsoft.Outlook",
                                               "com.microsoft.onenote.mac", "notion.id", "com.spotify.client", "com.openai.chat", "com.anthropic.claudefordesktop", "com.linear", "com.figma.Desktop", "com.electron.dropbox", "com.google.drivefs"]
    /// What Claude9 cannot take back or does not take away by itself.
    private static func stays(_ l: [App], facts: Int) -> [String] {
        let who = Conns.readers(of: l.map(\.id))
        return (who.isEmpty ? [] : ["\(who.joined(separator: " and ")) \(who.count == 1 ? "has" : "have") read it before and may still know that."])
            + (facts == 0 ? [] : ["\(facts == 1 ? "One thing" : "\(facts) things") I had learned from \(from(l)) \(facts == 1 ? "stays" : "stay") with me."])
    }
    private static func from(_ l: [App]) -> String { l.contains(where: browser) ? "your browsers" : l.count == 1 ? "it" : "them" }
    private static var offered: [App] = []          // main thread
    private static func offer(_ l: [App], _ n: Int) {
        offered = l
        Widgets.shared.show(Widget(id: "auto.kept", kind: .choices(question: "I had learned \(n == 1 ? "one thing" : "\(n) things") about you from \(l.contains(where: browser) ? "your browsers" : names(l)), when you let me read \(l.count == 1 ? "it" : "them").", answers: ["Forget That Too"]), title: "Learned from \(names(l))", symbol: "eye.slash", seconds: 60))
    }
    /// The button on that card (main thread).
    static func chosen(_ answer: String) {
        let l = offered; offered = []
        guard answer == "Forget That Too", !l.isEmpty else { return }
        let n = Mind.shared.forget(from: learned(from: l))
        Bar.shared.nod("Forgotten: \(n) \(n == 1 ? "thing" : "things")")
    }

    /// “Keep out of this app.”
    static func inFront() -> App? {
        let p = Engine.shared.frontPid
        guard p != 0, p != getpid(), let id = NSRunningApplication(processIdentifier: p)?.bundleIdentifier else { return nil }
        return App(id: id, name: plain(appName(p)))
    }
}

/// Whether an app may be opened, hidden or quit for the person. One they keep Claude9 out of may: that shows it to them only.
/// One that is shut anyway (it holds passwords) stays shut: being on their list does not open it.
func handling(bundle b: String, name: String) -> AppPolicy { basePolicy(bundle: b, name: name) }
