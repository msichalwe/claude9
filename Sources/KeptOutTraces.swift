import AppKit
import ScreenCaptureKit

// What an app that the person keeps Claude9 out of leaves in places that belong to others: its banners in Notification
// Center, its minimised windows in the Dock, what was copied in it.

extension KeptOut {
    /// Somebody is on the list. As long as nobody is, nothing in this file asks anybody for anything (but for the number of the clipboard).
    static var some: Bool { !list.isEmpty }
    static func has(pid: pid_t) -> Bool { some && has(bundleId(pid)) }

    // MARK: its names

    /// Without the marks that turn the direction of the text: WhatsApp's name begins with one.
    static func bare(_ s: String) -> String { String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.properties.generalCategory != .format })).trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Every name an app goes by on this Mac: as it stands on the list, in the Finder and in its menu.
    static func names(of id: String, _ name: String) -> [String] {
        var all = [name, Trail.short(bare(name))]
        if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { all += [FileManager.default.displayName(atPath: u.path), u.lastPathComponent] }
        all += NSRunningApplication.runningApplications(withBundleIdentifier: id).compactMap(\.localizedName)
        return Array(Set(all.map { n in let n = bare(n); return n.hasSuffix(".app") ? String(n.dropLast(4)) : n })).filter { $0.count > 1 }
    }
    /// One of the names stands in the text, as words of its own and spelled like the app: “Messages” is not in “3 new messages”.
    static func names(_ names: [String], in text: String) -> Bool {
        let t = bare(text)
        return names.contains { namesPartly(t, $0) || namesPartly(t, $0.uppercased()) }
    }

    // MARK: in the windows of others

    private static let dock = "com.apple.dock", search = "com.apple.Spotlight", stage = "com.apple.WindowManager", floating = "com.apple.PIPAgent"
    /// These show something of other apps in windows of their own: banners, minimised windows, what a search has found in
    /// messages and notes, the small windows of Stage Manager.
    static let hosts = [ClaudeApps.notices, dock, search, stage]
    static func shares(_ pid: pid_t) -> Bool { some && hosts.contains(bundleId(pid)) }
    static func noPicture(_ name: String) -> String { "\(name) can show something of an app that the user has told Claude9 to keep out of, so Claude9 takes no picture of it. see lists what belongs to other apps." }

    /// What stands in the windows of `pid` and belongs to an app on the list. It is neither listed nor pressed.
    static func veiled(_ pid: pid_t) -> Set<AXKey> {
        guard some else { return [] }
        let b = bundleId(pid)
        if b == dock { return Set(entries(pid).map(AXKey.init)) }
        guard hosts.contains(b) else { return [] }
        let all = list.flatMap { names(of: $0.id, $0.name) }, app = appElement(pid), w = axAttr(app, "AXWindows") as? [AXUIElement] ?? []
        return Set(notices(w.isEmpty ? [app] : w, part) { names(all, in: $0) }.map(AXKey.init))
    }

    /// A program that comes with an app on the list and runs by itself, such as WhatsApp in the Share menu of another app: what that
    /// app is called. (Not an app of its own in there, such as the Simulator in Xcode.) Costs nothing without a list.
    static func app(behind pid: pid_t) -> String? {
        guard some, NSRunningApplication(processIdentifier: pid)?.activationPolicy != .regular, let p = MacAccess.path(of: pid) else { return nil }
        return app(around: p, list)
    }
    static func app(around path: String, _ l: [(id: String, name: String)], _ id: (String) -> String = Bundles.id) -> String? {
        var from = path.startIndex
        while let r = path.range(of: ".app/", range: from..<path.endIndex) {
            from = r.upperBound
            let i = id(String(path[..<from]))
            if let a = l.first(where: { $0.id == i }) { return a.name }
        }
        return nil
    }
    /// The bundle id of the app at a path. Its file is read once only.
    enum Bundles {
        private static let lock = NSLock()
        private static var ids: [String: String] = [:]
        static func id(_ path: String) -> String {
            if let i = lock.withLock({ ids[path] }) { return i }
            let i = Bundle(path: path)?.bundleIdentifier ?? ""
            lock.withLock { ids[path] = i }
            return i
        }
    }

    struct Part<T> { var notice = false, words: [String] = [], kids: [T] = [] }
    private static let asked = ["AXSubrole", "AXTitle", "AXDescription", "AXValue", "AXChildren"] as CFArray
    private static func part(_ el: AXUIElement) -> Part<AXUIElement>? {
        var v: CFArray?
        let e = AXUIElementCopyMultipleAttributeValues(el, asked, AXCopyMultipleAttributeOptions(rawValue: 0), &v)
        if e == .cannotComplete { return nil }
        guard e == .success, let a = v as? [AnyObject], a.count == 5 else { return Part() }
        let s = a[0] as? String ?? ""
        return Part(notice: s.hasPrefix("AXNotificationCenterBanner") || s.hasPrefix("AXNotificationCenterAlert"), words: a[1...3].compactMap { $0 as? String }, kids: a[4] as? [AXUIElement] ?? [])
    }
    /// The notices (a pile of them counts as one) in which such a name stands. Where one stands outside of any notice, or
    /// where something does not answer, nobody can tell what else belongs to it: then it is the whole window.
    static func notices<T>(_ windows: [T], _ part: (T) -> Part<T>?, named: (String) -> Bool) -> [T] {
        var out: [T] = [], left = 4000
        // True: there is a name in it, and no notice around that.
        func look(_ el: T, _ within: Bool, _ depth: Int) -> Bool {
            left -= 1
            guard left > 0, depth < 60, let p = part(el) else { return true }
            let outer = p.notice && !within
            var hit = p.words.contains(where: named)
            for k in p.kids where !hit || !(within || outer) { if look(k, within || outer, depth + 1) { hit = true } }
            if hit, outer { out.append(el); return false }
            return hit
        }
        for w in windows where look(w, false, 0) { out.append(w) }
        return out
    }
    /// The Dock: minimised windows, which it names by their titles and not by their app, the menu of an app on the list, which names
    /// its windows, and Mission Control, where all windows stand by their titles.
    private static func entries(_ pid: pid_t) -> [AXUIElement] {
        func kids(_ el: AXUIElement) -> [AXUIElement] { axAttr(el, "AXChildren") as? [AXUIElement] ?? [] }
        let l = list.filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.id).isEmpty }
        if l.isEmpty { return [] }
        let all = l.flatMap { names(of: $0.id, $0.name) }
        func entry(_ i: AXUIElement) -> [AXUIElement] {
            switch axString(i, "AXSubrole") {
            case "AXMinimizedWindowDockItem": return [i]
            case "AXApplicationDockItem": return all.contains(bare(axString(i, "AXTitle") ?? "")) ? kids(i) : []
            default: return []
            }
        }
        return kids(appElement(pid)).flatMap { axString($0, "AXIdentifier")?.hasPrefix("mc") == true ? [$0] : kids($0).flatMap(entry) }
    }
    /// Before something in the windows of `pid` is pressed, or gets keys (`el` nil: nobody knows what is there).
    static func mayTouch(_ pid: pid_t, _ el: AXUIElement?) throws {
        guard some else { return }
        let l = list, v = veiled(pid)
        if v.isEmpty { return }
        var e = el, n = 0
        while let x = e, !v.contains(AXKey(el: x)), n < 60 { e = axElement(x, "AXParent"); n += 1 }
        if e != nil || el == nil { throw C9Error("Not done: \(why(l.count == 1 ? l[0].name : "")).") }
    }

    // MARK: in pictures

    /// Programs of macOS whose windows stay out of every picture of the screen, because they may show something of an app on
    /// the list: Notification Center with its banners and widgets, Spotlight, and while such an app is open Stage Manager, picture
    /// in picture, and the Dock if one of its windows lies in it, small but readable. `strip` false: without Stage Manager.
    static func carriers(strip: Bool = true) -> Set<pid_t> {
        let l = list
        guard !l.isEmpty else { return [] }
        func pids(_ id: String) -> [pid_t] { NSRunningApplication.runningApplications(withBundleIdentifier: id).map(\.processIdentifier) }
        var out = Set(pids(ClaudeApps.notices) + pids(search))
        let theirs = Set(l.flatMap { pids($0.id) })
        if theirs.isEmpty { return out }
        out.formUnion(pids(floating) + (strip ? pids(stage) : []))
        if away(theirs, CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []) {
            // (It may only be on another desktop: the Dock itself knows whether there is an entry for a window in it.)
            out.formUnion(pids(dock).filter { p in !axTrusted() || entries(p).contains { axString($0, "AXSubrole") == "AXMinimizedWindowDockItem" } })
        }
        return out
    }
    /// One of these has an ordinary window that is not on the screen.
    static func away(_ pids: Set<pid_t>, _ windows: [[String: Any]]) -> Bool {
        windows.contains { w in
            guard let p = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pids.contains(p), (w[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  (w[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue != true, let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b as CFDictionary) else { return false }
            return r.width > 40 && r.height > 40
        }
    }
    /// The wallpaper belongs to the Dock as well. It stays in the picture.
    static func wallpaper(_ c: SCShareableContent, _ also: Set<pid_t>) -> [SCWindow] {
        also.isEmpty ? [] : c.windows.filter { w in w.windowLayer < 0 && w.owningApplication.map { $0.bundleIdentifier == dock && also.contains($0.processID) } ?? false }
    }

    // MARK: what was copied there

    private enum Copied { static let lock = NSLock(); static var number = -1, from = "", front = "" }       // `lock` held for all of it
    private static func settle(_ n: Int) { if n != Copied.number { Copied.number = n; Copied.from = Copied.front } }
    /// This app has come to the front. What is new on the clipboard was copied in the one before it. (Only the number of the
    /// clipboard is looked at.)
    static func turned(to bundle: String, number n: Int = NSPasteboard.general.changeCount) { Copied.lock.withLock { settle(n); Copied.front = bundle } }
    /// The app in which it was copied; empty when nobody knows, or when Claude9 has put it there.
    static func origin(number n: Int = NSPasteboard.general.changeCount) -> String { Copied.lock.withLock { settle(n); return Copied.from } }
    /// Claude9 has put something there. `from`: it was there before, and that is where it came from.
    static func put(from bundle: String = "", number n: Int = NSPasteboard.general.changeCount) { Copied.lock.withLock { Copied.number = n; Copied.from = bundle } }
    /// Claude9 is about to press something in an app behind one on the list. When that copies, it is noted as copied there (by
    /// `copied`) and not in the app in front: the number of the clipboard before it. nil: nothing to note.
    static func willCopy(_ copies: @autoclosure () -> Bool, _ number: () -> Int = { NSPasteboard.general.changeCount }) -> Int? {
        guard some, has(Copied.lock.withLock { Copied.front }), copies() else { return nil }
        let n = number()
        _ = origin(number: n)
        return n
    }
    static func copied(_ before: Int?, in bundle: @autoclosure () -> String, _ number: () -> Int = { NSPasteboard.general.changeCount }) {
        guard let before else { return }
        for _ in 0..<25 {               // the app needs a moment for it
            let n = number()
            if n != before { put(from: bundle(), number: n); return }
            usleep(10_000)
        }
    }
    /// Before the clipboard is read, or put somewhere, for `c`. What was copied in an app on the list is given out only when
    /// the person's own command speaks of what they have copied: then they mean it. Work that began by itself has no such words.
    static func mayTake(_ c: Ctx, pasting: Bool = false) throws {
        guard some else { return }
        let from = origin()
        guard let app = list.first(where: { $0.id == from })?.name else { return }
        if c.conn.id == -1 { return }                   // their own command, carried out without Claude
        if c.conn.mine {
            let own = AgentHub.shared.current.own
            if pasting ? !own.isEmpty : speaksOfCopy(own) { return }
        }
        throw C9Error("Not done: what is on the clipboard was copied in \(app), and \(why(app)).")
    }
    static func speaksOfCopy(_ s: String) -> Bool { copyWords.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }
    private static let copyWords = try! NSRegularExpression(pattern: #"\bcop(y|i[aeé])|kopi|kopyala|\bclip(board)?\b|pasteboard|\bpast(e|ing)|zwischenablage|einf[uü]g|presse-papiers?|\bcoll(e|er|é|ez)\b|portapapeles|\bpega(r|lo|la|do)?\b|appunti|incolla|transfer[eê]ncia|klembord|plak|schow(ek|k)|wklej|\bpano|yapıştır|копир|буфер|встав|复制|複製|拷贝|剪贴|剪貼|粘贴|貼上|コピー|クリップボード|ペースト|貼り付|복사|클립보드|붙여"#, options: [.caseInsensitive])
}
