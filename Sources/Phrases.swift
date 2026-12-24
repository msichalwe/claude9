import Foundation

/// Everyday phrases for the Mac itself ("take a selfie", "battery", "dark mode", "lock the screen") and the one Mac
/// action each stands for. Only whole phrases count: "take a picture of the sea and send it to Ana" is for Claude.
enum Phrases {
    struct Found { let title: String, symbol: String, action: String, with: [String: Any] }

    private static let filler: Set<String> = ["please", "pls", "can", "could", "would", "will", "you", "hey", "hi", "nine", "claude", "claude9", "ok", "okay", "now", "the", "my",
                                              "me", "a", "an", "of", "quick", "quickly", "just", "for", "some", "so", "s", "again"]
    private static let same: [String: String] = ["macbook": "mac", "computer": "mac", "laptop": "mac", "pic": "picture", "photo": "picture", "photograph": "picture", "snap": "take", "shoot": "take",
                                                 "maximise": "maximize", "centre": "center", "middle": "center", "display": "screen", "monitor": "screen", "wlan": "wifi", "whats": "what's",
                                                 "dont": "don't", "percentage": "percent", "secs": "seconds", "sec": "seconds", "second": "seconds", "min": "minutes", "mins": "minutes",
                                                 "minute": "minutes", "hour": "hours", "hrs": "hours", "disable": "off", "deactivate": "off", "enable": "on", "activate": "on", "todos": "todo", "recording": "record"]
    private static let numbers: [String: Double] = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "ten": 10, "half": 50, "max": 100, "maximum": 100, "full": 100, "minimum": 0, "zero": 0]

    /// The words that count, in one spelling.
    private static func normal(_ text: String) -> [String] {
        var s = " " + text.lowercased().replacingOccurrences(of: "’", with: "'") + " "
        for (a, b) in [("wi-fi", "wifi"), ("wi fi", "wifi"), ("blue tooth", "bluetooth"), ("to-do", "todo"), ("to do list", "todo list"), ("screen shot", "screenshot"), ("screen saver", "screensaver"), (" right now ", " ")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        return s.split { !($0.isLetter || $0.isNumber || $0 == "'") }.map { same[String($0)] ?? String($0) }
            .flatMap { $0.hasSuffix("'s") && ["what's", "how's", "where's", "it's"].contains($0) ? [String($0.dropLast(2)), "is"] : [$0] }
            .filter { !filler.contains($0) }
    }

    /// `apps`: the names of the installed apps.
    static func find(_ text: String, apps: [String]) -> Found? {
        // Something with a comma, a line break or a question about it has more to it than one of these.
        guard text.utf8.count <= 90, !text.contains(where: { ",;:\n\"“”/@".contains($0) }) else { return nil }
        let w = normal(text), set = Set(w)
        guard !w.isEmpty, w.count <= 9 else { return nil }
        func number(_ s: String) -> Double? { s.first?.isNumber ?? false ? Double(s) : nil }
        let n = w.compactMap(number).first
        func has(_ s: String...) -> Bool { s.contains(where: set.contains) }
        /// Nothing else is said than these words and at most one number.
        func only(_ s: String) -> Bool { let ok = Set(s.split(separator: " ").map(String.init)); return w.allSatisfy { ok.contains($0) || number($0) != nil } && w.filter { number($0) != nil }.count < 2 }
        func say(_ title: String, _ symbol: String, _ action: String, _ with: [String: Any] = [:]) -> Found { Found(title: title, symbol: symbol, action: action, with: with) }
        let line = w.joined(separator: " ")

        // The camera, and pictures of the screen.
        if has("screenshot") || (has("screen") && has("picture", "capture", "grab", "print")), only("screenshot screen take capture grab make save picture print whole full entire get another new to desktop clipboard copy and") {
            return say("Take a picture of the screen", "camera.viewfinder", "save picture", has("clipboard", "copy") ? ["clipboard": true] : [:])
        }
        if has("selfie") || (has("take") && has("picture")), only("take picture selfie camera webcam with in seconds after myself us another new snapshot countdown") {
            return say(n.map { "Take a selfie in \(Int(min($0, 10))) seconds" } ?? "Take a selfie", "camera", "photo", n.map { ["countdown": min($0, 10)] } ?? [:])
        }
        if has("record"), has("screen"), only("record screen seconds minutes start take make") {
            let s = min(max((n ?? 30) * (has("minutes") ? 60 : 1), 1), 600)
            return say("Film the screen for \(Int(s)) seconds", "record.circle", "record", ["seconds": s])
        }

        // Locking and resting.
        if has("lock"), only("lock screen mac") { return say("Lock the screen", "lock", "power control", ["do": "lock"]) }
        if ["sleep", "sleep mac", "put mac to sleep", "mac sleep", "make mac sleep"].contains(line) { return say("Put the Mac to sleep", "moon.zzz", "power control", ["do": "sleep"]) }
        if has("screensaver"), only("screensaver start show turn on run open") { return say("Start the screen saver", "sparkles.tv", "power control", ["do": "screensaver"]) }
        if has("screen"), has("off"), only("turn switch off screen mac") { return say("Switch the screen off", "display", "display off") }
        if (has("awake") && !has("off", "stop")) || line == "don't let mac sleep" || line == "don't sleep mac", only("keep stay mac screen awake hours minutes don't let sleep it") {
            let m = min(max((n ?? 1) * (n == nil || has("hours") ? 60 : 1), 1), 1440)
            return say("Keep the Mac awake \(m == 60 ? "for an hour" : m.truncatingRemainder(dividingBy: 60) == 0 ? "for \(Int(m / 60)) hours" : "for \(Int(m)) minutes")", "cup.and.saucer", "keep awake", ["minutes": m])
        }

        // Switches.
        let turning = "turn switch on off go to set toggle make it mac use put in into change is what which am i connected status mode"
        if set.isSuperset(of: ["dark", "mode"]) || set.isSuperset(of: ["light", "mode"]), !has("is", "what", "which"), only("dark light " + turning) {
            let on = has("dark") != has("off")
            return has("toggle") ? say("Switch between dark and light", "circle.lefthalf.filled", "dark mode", ["to": "toggle"])
                : say(on ? "Switch to dark mode" : "Switch to light mode", on ? "moon" : "sun.max", "dark mode", ["to": on ? "on" : "off"])
        }
        for (thing, name, symbol) in [("wifi", "Wi-Fi", "wifi"), ("bluetooth", "Bluetooth", "wave.3.right")] where has(thing) && only(thing + " " + turning) {
            if has("on") != has("off"), !has("is", "what", "which", "am", "toggle") { return say("Turn \(name) \(has("off") ? "off" : "on")", symbol, thing, ["to": has("off") ? "off" : "on"]) }
            if has("is", "what", "which", "status") || w.count == 1 { return say("Look at \(name)", symbol, thing) }
        }

        // Louder, brighter. "volume up" alone is a key.
        let level = n ?? w.compactMap { numbers[$0] }.first, amounts = " set turn make put change it to at by up down percent level all way half max maximum full minimum zero higher lower"
        if let l = level, l >= 0, l <= 100, has("volume", "sound"), only("volume sound" + amounts) {
            if has("by") || (n != nil && has("up", "down", "higher", "lower") && !has("to", "at")) {
                let by = has("down", "lower") ? -l : l
                return say("Turn the volume \(by < 0 ? "down" : "up") by \(Int(l))%", by < 0 ? "speaker.wave.1" : "speaker.wave.3", "volume", ["by": by])
            }
            return say("Set the volume to \(Int(l))%", l == 0 ? "speaker.slash" : "speaker.wave.2", "volume", ["to": l])
        }
        if has("brightness", "brighter", "dimmer", "dim", "darker") {
            if let l = level, l >= 0, l <= 100, has("brightness"), !has("by"), n == nil || has("to", "at", "set") || !has("up", "down", "higher", "lower"), only("brightness screen" + amounts) {
                return say("Set the brightness to \(Int(l))%", "sun.max", "brightness", ["to": max(l, 5)])
            }
            if only("brightness brighter dimmer dim darker screen bit little" + amounts), has("brighter", "dimmer", "dim", "darker", "up", "down", "higher", "lower") {
                let down = has("dimmer", "dim", "darker", "down", "lower"), by = n ?? 15
                return say(down ? "Make the screen darker" : "Make the screen brighter", down ? "sun.min" : "sun.max", "brightness", ["by": down ? -by : by])
            }
        }

        // How things are.
        let asking = " how much many is what left have do i got level percent status check show tell on it remaining still charge charged free usage used in use full there at mac address life health busy pressure available am using which does and long has been running"
        if has("battery"), only("battery" + asking) { return say("Look at the battery", "battery.75", "battery") }
        if has("storage") || set.isSuperset(of: ["disk", "space"]) || set.isSuperset(of: ["free", "space"]) || set.isSuperset(of: ["space", "left"]), only("storage disk space" + asking) { return say("Look at the free space", "internaldrive", "storage") }
        if has("ram") || (has("memory") && has("usage", "pressure", "used")), only("ram memory" + asking) { return say("Look at the memory in use", "memorychip", "memory") }
        if has("cpu", "processor"), only("cpu processor" + asking) { return say("Look at the processor", "cpu", "processor") }
        if has("ip"), only("ip" + asking) { return say("Look up the address of this Mac", "network", "network") }
        if has("uptime"), only("uptime" + asking) { return say("Look at this Mac", "laptopcomputer", "about") }
        if has("slow", "slowing"), has("mac", "everything"), only("why what is mac slow slowing down everything it") { return say("Find out what keeps the Mac busy", "gauge", "busiest apps") }
        if has("playing", "song"), has("what", "which"), only("what which is song playing this track on called") { return say("Look up what is playing", "music.note", "music") }
        if has("clipboard"), only("what is on in clipboard show copied") { return say("Look at the clipboard", "doc.on.clipboard", "clipboard") }
        if has("what", "which"), has("open", "running"), only("what which apps programs are open running i have do") { return say("Look which apps are open", "square.stack.3d.up", "apps") }
        if has("what", "which"), has("windows"), only("what which windows are open i have do") { return say("Look which windows are open", "macwindow.on.rectangle", "windows") }

        // The day.
        if has("today", "tomorrow", "week", "agenda", "schedule", "day"), has("calendar", "agenda", "schedule", "meetings", "events", "appointments", "day") || line.hasPrefix("what do i have"),
           !(w.first == "schedule" && has("meetings", "events", "appointments")), line != "day" || text.lowercased().contains("my day"),
           only("what is on in calendar agenda schedule meetings events appointments day today tomorrow this week do i have any are there show check look like does today's tomorrow's") {
            if has("week") { return say("Look at the week", "calendar", "events") }
            let d = has("tomorrow", "tomorrow's") ? "tomorrow" : "today"
            return say("Look at \(d == "today" ? "the day" : "tomorrow")", "calendar", "events", ["from": d])
        }
        if has("reminders", "todo"), has("what", "show", "list", "check"), only("what is on in reminders todo list show check are open left do i have") { return say("Look at the reminders", "checklist", "reminders") }
        if line == "play music" || line == "resume music" || line == "start music" || line == "put on music" { return say("Play music", "play", "music", ["do": "play"]) }

        // Folders.
        if has("open", "show", "go"), only("open show go to folder downloads documents applications pictures movies desktop home music in finder") {
            let places = ["downloads": "Downloads", "documents": "Documents", "applications": "/Applications", "pictures": "Pictures", "movies": "Movies", "desktop": "Desktop", "home": "", "music": "Music"]
            let named = w.filter { places[$0] != nil }, sayFolder = has("folder", "finder")
            // "open music" is the app, "show desktop" moves the windows away.
            if named.count == 1, let p = places[named[0]], sayFolder || !["home", "music"].contains(named[0]), named[0] != "desktop" || sayFolder || has("open") {
                return say("Open the folder \(p.isEmpty ? "of your home" : named[0].capitalized)", "folder", "open", ["what": p.hasPrefix("/") ? p : "~/" + p])
            }
        }

        // Windows.
        if line.hasPrefix("hide"), has("others", "other", "else"), only("hide others other apps windows everything else all") { return say("Hide the other apps", "eye.slash", "hide", ["others": true]) }
        if has("window", "third", "half") || has("maximize") || (has("snap", "tile") && !has("side")) {
            let rest = w.filter { !["put", "move", "snap", "place", "make", "window", "this", "it", "to", "on", "in", "side", "half", "tile", "current", "app", "corner", "at"].contains($0) }.joined(separator: " ")
            let spots = ["left": "left", "right": "right", "top": "top", "bottom": "bottom", "top left": "top left", "left top": "top left", "top right": "top right", "bottom left": "bottom left",
                         "bottom right": "bottom right", "left third": "left third", "center third": "middle third", "right third": "right third", "center": "centre", "maximize": "full", "full size": "full",
                         "next screen": "next display", "other screen": "next display"]
            if let s = spots[rest], !(has("half") && s == "full") { return say(s == "full" ? "Make the window as large as the screen" : "Put the window \(s == "next display" ? "on the other display" : s == "centre" ? "in the centre" : "at the " + s)", "rectangle.lefthalf.inset.filled", "place", ["to": s]) }
        }
        if let r = text.range(of: "side by side", options: .caseInsensitive) ?? text.range(of: "split screen", options: .caseInsensitive) {
            var names = text; names.removeSubrange(r)
            let skip: Set<String> = ["put", "open", "place", "show", "arrange", "please", "with", "the", "my", "in", "on", "windows", "window", "and", "&", "+", "next", "to", "of"]
            let known = Dictionary(apps.flatMap { a -> [(String, String)] in let l = a.lowercased(); return [(l, a)] + (l.split(separator: " ").count > 1 ? [(String(l.split(separator: " ").last!), a)] : []) }, uniquingKeysWith: { a, _ in a })
            var out: [String] = [], part: [String] = []
            func end() -> Bool { if part.isEmpty { return true }; guard let a = known[part.joined(separator: " ")] else { return false }; out.append(a); part = []; return true }
            for x in names.lowercased().split(whereSeparator: { " ,".contains($0) }).map(String.init) { if skip.contains(x) { if !end() { return nil } } else { part.append(x) } }
            if end(), (2...4).contains(out.count) { return say(out.joined(separator: " and ") + " side by side", "rectangle.split.2x1", "side by side", ["apps": out]) }
        }
        return nil
    }
}
