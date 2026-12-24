import AppKit
// Reads sentences with invented lists of apps. Touches no screen, no app and no data of anybody.
typealias K = KeptOut.Known
let common: [(String, String, String, String)] = [       // id, English name, German name, file
    ("com.apple.MobileSMS", "Messages", "Nachrichten", "Messages"), ("com.apple.mail", "Mail", "Mail", "Mail"), ("com.apple.iCal", "Calendar", "Kalender", "Calendar"),
    ("com.apple.Notes", "Notes", "Notizen", "Notes"), ("com.apple.reminders", "Reminders", "Erinnerungen", "Reminders"), ("com.apple.AddressBook", "Contacts", "Kontakte", "Contacts"),
    ("com.apple.Safari", "Safari", "Safari", "Safari"), ("com.apple.finder", "Finder", "Finder", "Finder"), ("com.apple.systempreferences", "System Settings", "Systemeinstellungen", "System Settings"),
    ("com.apple.Music", "Music", "Musik", "Music"), ("com.apple.TV", "TV", "TV", "TV"), ("com.apple.Photos", "Photos", "Fotos", "Photos"), ("com.apple.Maps", "Maps", "Karten", "Maps"),
    ("com.apple.news", "News", "News", "News"), ("com.apple.stocks", "Stocks", "Aktien", "Stocks"), ("com.apple.Home", "Home", "Home", "Home"), ("com.apple.iBooksX", "Books", "Bücher", "Books"),
    ("com.apple.podcasts", "Podcasts", "Podcasts", "Podcasts"), ("com.apple.weather", "Weather", "Wetter", "Weather"), ("com.apple.clock", "Clock", "Uhr", "Clock"), ("com.apple.calculator", "Calculator", "Rechner", "Calculator"),
    ("com.apple.Preview", "Preview", "Vorschau", "Preview"), ("com.apple.TextEdit", "TextEdit", "TextEdit", "TextEdit"), ("com.apple.FaceTime", "FaceTime", "FaceTime", "FaceTime"), ("com.apple.freeform", "Freeform", "Freeform", "Freeform"),
    ("com.apple.shortcuts", "Shortcuts", "Kurzbefehle", "Shortcuts"), ("com.apple.Terminal", "Terminal", "Terminal", "Terminal"), ("com.apple.iWork.Numbers", "Numbers", "Numbers", "Numbers"), ("com.apple.iWork.Pages", "Pages", "Pages", "Pages"),
    ("com.apple.iWork.Keynote", "Keynote", "Keynote", "Keynote"), ("com.apple.Dictionary", "Dictionary", "Lexikon", "Dictionary"), ("com.apple.Chess", "Chess", "Schach", "Chess"), ("com.apple.VoiceMemos", "Voice Memos", "Sprachmemos", "VoiceMemos"),
    ("com.apple.findmy", "Find My", "Wo ist?", "FindMy"), ("com.apple.QuickTimePlayerX", "QuickTime Player", "QuickTime Player", "QuickTime Player"), ("com.apple.AppStore", "App Store", "App Store", "App Store"), ("com.apple.journal", "Journal", "Journal", "Journal"),
    ("com.apple.mobilephone", "Phone", "Telefon", "Phone"), ("com.apple.games", "Games", "Spiele", "Games"), ("com.apple.tips", "Tips", "Tipps", "Tips"), ("com.apple.Stickies", "Stickies", "Notizzettel", "Stickies"), ("com.apple.screenshot.launcher", "Screenshot", "Bildschirmfoto", "Screenshot"),
    ("com.apple.dt.Xcode", "Xcode", "Xcode", "Xcode"), ("net.whatsapp.WhatsApp", "\u{200E}WhatsApp", "\u{200E}WhatsApp", "WhatsApp"), ("com.tinyspeck.slackmacgap", "Slack", "Slack", "Slack"), ("us.zoom.xos", "zoom.us", "zoom.us", "zoom.us"),
    ("com.microsoft.teams2", "Microsoft Teams", "Microsoft Teams", "Microsoft Teams"), ("com.microsoft.Word", "Microsoft Word", "Microsoft Word", "Microsoft Word"), ("com.microsoft.Excel", "Microsoft Excel", "Microsoft Excel", "Microsoft Excel"),
    ("com.microsoft.Powerpoint", "Microsoft PowerPoint", "Microsoft PowerPoint", "Microsoft PowerPoint"), ("com.microsoft.Outlook", "Microsoft Outlook", "Microsoft Outlook", "Microsoft Outlook"), ("com.microsoft.VSCode", "Visual Studio Code", "Visual Studio Code", "Visual Studio Code"),
    ("com.google.Chrome", "Google Chrome", "Google Chrome", "Google Chrome"), ("org.mozilla.firefox", "Firefox", "Firefox", "Firefox"), ("company.thebrowser.Browser", "Arc", "Arc", "Arc"), ("com.spotify.client", "Spotify", "Spotify", "Spotify"),
    ("com.hnc.Discord", "Discord", "Discord", "Discord"), ("ru.keepcoder.Telegram", "Telegram", "Telegram", "Telegram"), ("org.whispersystems.signal-desktop", "Signal", "Signal", "Signal"), ("notion.id", "Notion", "Notion", "Notion"),
    ("com.cron.electron", "Notion Calendar", "Notion Calendar", "Notion Calendar"), ("md.obsidian", "Obsidian", "Obsidian", "Obsidian"), ("com.figma.Desktop", "Figma", "Figma", "Figma"), ("com.openai.chat", "ChatGPT", "ChatGPT", "ChatGPT"),
    ("com.anthropic.claudefordesktop", "Claude", "Claude", "Claude"), ("com.todesktop.cursor", "Cursor", "Cursor", "Cursor"), ("com.linear", "Linear", "Linear", "Linear"), ("com.culturedcode.ThingsMac", "Things", "Things", "Things3"), ("net.shinyfrog.bear", "Bear", "Bear", "Bear"),
    ("com.lukilabs.lukiapp", "Craft", "Craft", "Craft"), ("com.agiletortoise.Drafts-OSX", "Drafts", "Drafts", "Drafts"), ("com.bohemiancoding.sketch3", "Sketch", "Sketch", "Sketch"), ("com.valvesoftware.steam", "Steam", "Steam", "Steam"), ("org.videolan.vlc", "VLC", "VLC", "VLC"),
    ("jp.naver.line.mac", "LINE", "LINE", "LINE"), ("com.google.drivefs", "Google Drive", "Google Drive", "Google Drive"), ("com.electron.dropbox", "Dropbox", "Dropbox", "Dropbox"), ("com.flexibits.fantastical2.mac", "Fantastical", "Fantastical", "Fantastical"),
    ("com.adobe.Photoshop", "Adobe Photoshop 2026", "Adobe Photoshop 2026", "Adobe Photoshop 2026"), ("com.toggl.timer", "Timer", "Timer", "Timer"), ("com.focus", "Focus", "Focus", "Focus"), ("com.skype", "Skype", "Skype", "Skype"), ("com.facebook.archon", "Messenger", "Messenger", "Messenger")]
func mac(_ german: Bool) -> [K] { common.map { ($0.0, german ? $0.2 : $0.1, $0.3) } }
let front = KeptOut.App(id: "com.tinyspeck.slackmacgap", name: "Slack")
func read(_ t: String, busy: Bool, kept: [(id: String, name: String)], german: Bool) -> String {
    switch KeptOut.read(t, busy: busy, kept: kept, front: { front }, apps: { mac(german) }) {
    case nil: return "-"
    case .out(let l)?: return "OUT " + l.map { a in common.first { $0.0 == a.id }!.1.replacingOccurrences(of: "\u{200E}", with: "") }.joined(separator: "+")
    case .back(let l)?: return "BACK " + l.map { a in common.first { $0.0 == a.id }!.1.replacingOccurrences(of: "\u{200E}", with: "") }.joined(separator: "+")
    }
}
func lines(_ f: String) -> [String] { ((try? String(contentsOfFile: f, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init).filter { !$0.hasPrefix("#") } }
let everyApp = common.map { (id: $0.0, name: $0.1) }
let a = CommandLine.arguments
var wrong = 0
func ordinary(_ f: String, _ german: Bool, _ fine: Set<String> = []) {
    let l = lines(f); var n = 0
    for (what, busy, kept) in [("nothing on the list", false, []), ("the same, busy", true, []), ("everything on the list", false, everyApp), ("the same, busy", true, everyApp)] as [(String, Bool, [(id: String, name: String)])] {
        for t in l where !fine.contains(t) { let r = read(t, busy: busy, kept: kept, german: german); if r != "-" { n += 1; print("   \(what): \(t)  ->  \(r)") } }
    }
    wrong += n; print("\(f): \(l.count) ordinary sentences, \(n) wrongly taken for an order about an app")
}
func expect(_ f: String, _ german: Bool) {
    var bad = 0, n = 0
    for line in lines(f) {
        let p = line.components(separatedBy: " | ")
        guard p.count >= 2 else { print("?? \(line)"); bad += 1; continue }
        let want = p[1].trimmingCharacters(in: .whitespaces), busy = p.count > 2 && p[2].contains("busy"), all = p.count > 2 && p[2].contains("kept")
        n += 1
        let r = read(p[0], busy: busy, kept: all ? everyApp : [], german: german)
        if r != want { bad += 1; print("   \(p[0])  ->  \(r)   (wanted \(want)\(busy ? ", busy" : "")\(all ? ", kept" : ""))") }
    }
    wrong += bad; print("\(f): \(n) sentences, \(bad) wrong")
}
if a.count < 2 {
    expect("expect.en.txt", false); expect("expect.de.txt", true)
    // “use my notes again” does give Notes back, when Notes is on the list: that one is meant.
    ordinary("ordinary.en.txt", false, ["use my notes again"]); ordinary("ordinary.de.txt", true)
    exit(wrong == 0 ? 0 : 1)
}
switch a[1] {
case "one":
    for t in a.dropFirst(2) { print("\(t)  ->  \(read(t, busy: false, kept: [], german: false)) | busy \(read(t, busy: true, kept: [], german: false)) | kept \(read(t, busy: false, kept: everyApp, german: false)) | German Mac \(read(t, busy: false, kept: [], german: true)) kept \(read(t, busy: false, kept: everyApp, german: true))") }
case "speed":
    let l = lines(a[2]) + lines(a[3])
    let known = mac(false)
    for t in l { _ = KeptOut.read(t, kept: [], front: { front }, apps: { known }) }
    var worst: [(Double, String)] = []
    for t in l { let t0 = nowNs(); for _ in 0..<5 { _ = KeptOut.read(t, kept: everyApp, front: { front }, apps: { known }) }; worst.append((msSince(t0) / 5, t)) }
    worst.sort { $0.0 > $1.0 }
    print("mean \(worst.map(\.0).reduce(0, +) / Double(worst.count)) ms; slowest:"); for w in worst.prefix(12) { print(String(format: "  %.2f ms  %@", w.0, w.1)) }
case "denied": for r in KeptOut.denied(everyApp.filter { ["com.apple.MobileSMS", "net.whatsapp.WhatsApp", "com.microsoft.Outlook", "com.google.Chrome"].contains($0.id) }) { print(r) }
case "inside":               // whose helper a program is, by where it lies; the bundle ids of macOS's own apps are read from their files
    let l = [(id: "com.apple.MobileSMS", name: "Messages"), (id: "com.tinyspeck.slackmacgap", name: "Slack"), (id: "com.apple.mail", name: "Mail"), (id: "net.example.phone", name: "Phonely")]
    let made = ["/Applications/Slack.app/": "com.tinyspeck.slackmacgap", "/Applications/Slack.app/Contents/Frameworks/Slack Helper.app/": "com.tinyspeck.slackmacgap.helper", "/Applications/Phonely.app/": "", "/Applications/Phonely.app/Wrapper/Phonely.app/": "net.example.phone"]
    for (path, want) in [("/System/Applications/Messages.app/Contents/PlugIns/Messages Share Extension.appex/Contents/MacOS/Messages Share Extension", "Messages"),
                         ("/System/Applications/Mail.app/Contents/PlugIns/MailShareExtension.appex/Contents/MacOS/MailShareExtension", "Mail"),
                         ("/System/Applications/Notes.app/Contents/PlugIns/com.apple.Notes.SharingExtension.appex/Contents/MacOS/com.apple.Notes.SharingExtension", "-"),
                         ("/Applications/Slack.app/Contents/Frameworks/Slack Helper.app/Contents/MacOS/Slack Helper", "Slack"),
                         ("/Applications/Phonely.app/Wrapper/Phonely.app/PlugIns/Share.appex/Share", "Phonely"),
                         ("/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.WebContent.xpc/Contents/MacOS/com.apple.WebKit.WebContent", "-"), ("/usr/bin/true", "-"), ("", "-")] as [(String, String)] {
        let r = KeptOut.app(around: path, l) { made[$0] ?? KeptOut.Bundles.id($0) } ?? "-"
        print(r == want ? "ok  " : "BAD ", r, path)
    }
    let t0 = nowNs(); for _ in 0..<1000 { _ = KeptOut.app(around: "/System/Applications/Messages.app/Contents/PlugIns/X.appex/Contents/MacOS/X", l) }; print(String(format: "%.4f ms each", msSince(t0) / 1000))
default: print("one | speed | denied | inside, or nothing for all sentences")
}
