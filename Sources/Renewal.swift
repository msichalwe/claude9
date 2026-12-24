import Foundation
import Security

/// A newer build of Claude9 lies where this one was started from: ./build.sh has made it, or somebody has put it there. Nine says
/// so in one line, and restarts when the person wants it and nothing is at work. With a certificate in the signature
/// (tools/signing-certificate.sh) macOS lets the new one keep what this one was allowed.
///
/// Everything here runs on Runner's queue.
enum Renewal {
    private struct Stamp: Equatable { let file: UInt64, size: Int64, at: Date }

    static let quick = testSwitch("CLAUDE9_RENEW") == "1"                               // (tests do not wait for a good moment)
    private static let id = "renewal"
    private static let place = Bundle.main.bundleURL, file = Bundle.main.executableURL
    // As it was when this copy was started. Later another one may lie there, so all of it is asked for in begin().
    private static let mine = stamp(), rule = requirement(), name = Bundle.main.bundleIdentifier
    private static var seen: Stamp?, told: Stamp?

    static func begin() {
        _ = (mine, rule, name, First.signature)
        guard !testMode else { return }
        let d = UserDefaults.standard, was = d.string(forKey: "ranAs")
        guard was != c9Version else { return }
        d.set(c9Version, forKey: "ranAs")
        if was != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { Bar.shared.nod("Updated to \(c9Version)") } }
    }

    /// Twice a minute: a glance at the date of the file, and nothing more as long as it is the same.
    static func look() {
        guard quick || !testMode, let mine, let s = stamp() else { return }             // nil: it is being written this moment
        guard s != mine else {                                                          // the one from before is back
            seen = nil
            if told != nil { told = nil; Offers.drop(id) }
            return
        }
        guard s != told else { return }
        // Two looks have to find the same. A build in the making changes, and it is signed last.
        guard s == seen else { seen = s; return }
        guard let b = build() else { return }
        told = s
        offer(b, s)
    }

    /// What lies there now, if it is whole, is Claude9, and comes from the same hand as this one.
    private static func build() -> (version: String, lasts: Bool)? {
        var c: SecStaticCode?
        guard SecStaticCodeCreateWithPath(place as CFURL, [], &c) == errSecSuccess, let c,
              SecStaticCodeCheckValidity(c, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate), nil) == errSecSuccess,
              let i = NSDictionary(contentsOf: place.appendingPathComponent("Contents/Info.plist")), i["CFBundleIdentifier"] as? String == name else { return nil }
        let same = rule.map { SecStaticCodeCheckValidity(c, [], $0) == errSecSuccess } ?? false
        // This one has a certificate, and that one has none or another. Nobody is led to it from here; whoever made it can open it.
        if First.signature, !same { return nil }
        return (i["CFBundleShortVersionString"] as? String ?? "", same)
    }

    private static func offer(_ b: (version: String, lasts: Bool), _ s: Stamp) {
        let new = !b.version.isEmpty && b.version != c9Version, stays = "It takes a few seconds. What is planned or still open stays"
        var o = Offer(id: id, kind: "renewal", line: new ? "Version \(b.version) of me is ready" : "A new build of me is ready", button: "Restart",
                      pill: new ? "Restart into \(b.version)" : "Restart into the new build",
                      why: stays + (b.lasts ? ", and so do the permissions." : ". macOS asks for the permissions again, because this build has no certificate."),
                      secs: 20, symbol: "arrow.triangle.2.circlepath", until: Date().addingTimeInterval(14 * 86_400), weight: 0.7, asked: true)
        o.still = { stamp() == s }
        o.yes = { First.renew() }
        Offers.put(o, now: quick)
    }

    private static func stamp() -> Stamp? {
        guard let f = file, let a = try? FileManager.default.attributesOfItem(atPath: f.path), let n = a[.systemFileNumber] as? UInt64, let z = a[.size] as? Int64, let d = a[.modificationDate] as? Date else { return nil }
        return Stamp(file: n, size: z, at: d)
    }
    /// What macOS remembers of this app when it is given a permission.
    private static func requirement() -> SecRequirement? {
        var c: SecCode?, s: SecStaticCode?, r: SecRequirement?
        guard SecCodeCopySelf([], &c) == errSecSuccess, let c, SecCodeCopyStaticCode(c, [], &s) == errSecSuccess, let s, SecCodeCopyDesignatedRequirement(s, [], &r) == errSecSuccess else { return nil }
        return r
    }
}
