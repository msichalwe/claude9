import AppKit

/// The widgets the person has pinned are there again, where they stood, when Claude9 starts the next time. Main thread.
enum Pinned {
    private struct One: Codable, Equatable { var widget: String, given: String, x: Double?, y: Double? }

    /// What a widget is told again when it comes back: what it shows. Never something it would then do once more, like
    /// putting a line on a list, starting a timer or throwing dice.
    private static let lasting: [String: [String]] = [
        "about": ["topic"], "note": ["name"], "recent-files": ["kind", "count"], "downloads": ["count"], "dictionary": ["word"], "qr": ["text"],
        "currency": ["amount", "from", "to", "text"], "units": ["value", "from", "to", "text"], "translator": ["to"], "processor": ["apps"],
        "memory": ["apps"], "running-apps": ["apps"], "launcher": ["apps"], "network": ["unit"], "clock": ["style", "city"],
        "world-clock": ["cities"], "sun": ["city"], "weather": ["city"], "breathing": ["pattern"],
    ]
    /// The camera does not come on by itself.
    private static let never: Set<String> = ["mirror"]

    private static var ready = false, last: [One] = []

    /// Once, at the start. From then on changes are kept.
    static func comeBack() {
        let l = GalleryStore.load("pinned", [One].self) ?? []
        ready = true
        for o in l {
            guard !never.contains(o.widget), let i = Gallery.item(o.widget) else { continue }
            let given = (try? JSONSerialization.jsonObject(with: Data(o.given.utf8))) as? [String: Any] ?? [:]
            Gallery.show(i, given)
            Widgets.shared.pin(Gallery.id(i, given), at: o.x.flatMap { x in o.y.map { CGPoint(x: x, y: $0) } })
        }
    }

    /// After every change of the cards: the widgets that are pinned now, the oldest first, and where the person has put them.
    static func keep(_ now: [(maker: WidgetMaker, at: CGPoint?)]) {
        guard ready else { return }
        let l = now.compactMap { p -> One? in
            guard !never.contains(p.maker.name), Gallery.item(p.maker.name) != nil else { return nil }
            let a = p.maker.given.filter { $0.key == "title" || lasting[p.maker.name]?.contains($0.key) == true }
            let d = JSONSerialization.isValidJSONObject(a) ? try? JSONSerialization.data(withJSONObject: a, options: .sortedKeys) : nil
            return One(widget: p.maker.name, given: d.map { String(decoding: $0, as: UTF8.self) } ?? "{}", x: p.at.map { Double($0.x) }, y: p.at.map { Double($0.y) })
        }
        guard l != last else { return }
        last = l
        GalleryStore.save("pinned", l)
    }

    /// Tests, off the screen: "pin" a widget, "close" one, or "restart": everything is gone, and then as at the next start.
    static func test(_ a: [String: Any]) -> String {
        Widgets.offstage = true; Widgets.calm = true
        let n = a["name"] as? String ?? "", with = a["with"] as? [String: Any] ?? [:], p = a["at"] as? [Double] ?? []
        switch a["do"] as? String {
        case "pin":
            guard let i = Gallery.item(n) else { return "There is no widget \(n)." }
            if !ready { comeBack() }
            Gallery.show(i, with); Widgets.shared.pin(Gallery.id(i, with), at: p.count == 2 ? CGPoint(x: p[0], y: p[1]) : nil)
        case "close": Widgets.shared.close(n)
        case "restart":
            ready = false
            for i in Gallery.all { Widgets.shared.close("gallery." + i.name) }
            _ = Widgets.shared.isShown("")
            last = []; comeBack()
        default: break
        }
        return Widgets.shared.list() + "\nkept " + last.map { "\($0.widget) \($0.given)" }.joined(separator: ", ") + "\n" + Widgets.shared.words()
    }
}
