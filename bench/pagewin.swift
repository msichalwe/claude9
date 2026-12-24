// pagewin web|text|frame <file> [x y w h]: a small window of my own that shows a web page or a text, behind all others.
// "frame": the page has a bar with buttons of the program above it, as in a browser.
// pagewin visit <https address> [x y w h]: the same in front of the others, for a page from the web; it keeps no cookies.
// It never takes the keyboard and ends by itself after two minutes. For the test of reading everything that is written somewhere.
import AppKit
import WebKit
final class D: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    @objc func bar(_ b: NSButton) { w.title += " – the bar was used" }
}
let a = CommandLine.arguments, app = NSApplication.shared, d = D()
app.setActivationPolicy(.accessory); app.delegate = d
let n = a.dropFirst(3).compactMap(Double.init), r = n.count == 4 ? NSRect(x: n[0], y: n[1], width: n[2], height: n[3]) : NSRect(x: 40, y: 60, width: 760, height: 420)
let w = NSWindow(contentRect: r, styleMask: [.titled, .closable], backing: .buffered, defer: false); w.title = "Claude9 Page Target"; w.isReleasedWhenClosed = false
let file = a[1] == "visit" ? URL(string: a[2])! : URL(fileURLWithPath: a[2])
if a[1] == "text" {
    let s = NSTextView.scrollableTextView(); s.frame = NSRect(origin: .zero, size: r.size); s.autoresizingMask = [.width, .height]
    (s.documentView as! NSTextView).string = (try? String(contentsOf: file, encoding: .utf8)) ?? ""; w.contentView = s
} else {
    let c = WKWebViewConfiguration(); c.websiteDataStore = .nonPersistent(); c.mediaTypesRequiringUserActionForPlayback = .all
    let bar: CGFloat = a[1] == "frame" ? 40 : 0
    let v = WKWebView(frame: NSRect(x: 0, y: 0, width: r.width, height: r.height - bar), configuration: c); v.autoresizingMask = [.width, .height]
    if bar > 0 {
        let all = NSView(frame: NSRect(origin: .zero, size: r.size)); all.addSubview(v); w.contentView = all
        for (i, n) in ["Use the new side chat feature. Open the helper extension to continue your chat", "Downloads"].enumerated() {
            let b = NSButton(image: NSImage(systemSymbolName: ["bubble.left", "tray.and.arrow.down"][i], accessibilityDescription: n)!, target: d, action: #selector(D.bar)); b.setAccessibilityLabel(n); b.frame = NSRect(x: 10 + 90 * CGFloat(i), y: r.height - 34, width: 80, height: 28); b.autoresizingMask = [.minYMargin]; all.addSubview(b)
        }
    } else { w.contentView = v }
    if a[1] == "visit" { v.load(URLRequest(url: file)) } else { v.loadFileURL(file, allowingReadAccessTo: file.deletingLastPathComponent()) }
}
if a[1] == "visit" { w.orderFrontRegardless() } else { w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.normalWindow)) - 1); w.orderBack(nil) }
DispatchQueue.main.asyncAfter(deadline: .now() + 120) { exit(0) }
print(ProcessInfo.processInfo.processIdentifier); fflush(stdout)
app.run()
