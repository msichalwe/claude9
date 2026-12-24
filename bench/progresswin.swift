// progresswin <noun> <seconds> done|fail|gone|quit|stay [x y w h]: a small window of my own in which something goes on, behind all others.
// Its bar fills, the text counts along (“export: 35 %”), and at the end it says so, says that it failed, closes its window, ends, or stays as it is.
// It never takes the keyboard and ends by itself after two minutes. For the test of what Nine keeps an eye on.
import AppKit
let a = CommandLine.arguments, app = NSApplication.shared, noun = a[1], secs = Double(a[2]) ?? 6, end = a[3]
app.setActivationPolicy(.accessory)
let n = a.dropFirst(4).compactMap(Double.init), r = n.count == 4 ? NSRect(x: n[0], y: n[1], width: n[2], height: n[3]) : NSRect(x: 40, y: 60, width: 420, height: 130)
let w = NSWindow(contentRect: r, styleMask: [.titled, .closable], backing: .buffered, defer: false); w.title = "Holiday film"; w.isReleasedWhenClosed = false
let v = NSView(frame: NSRect(origin: .zero, size: r.size)), t = NSTextField(labelWithString: "Preparing the \(noun)…"), b = NSProgressIndicator(), c = NSButton(title: "Cancel", target: nil, action: nil)
t.frame = NSRect(x: 20, y: r.height - 44, width: r.width - 40, height: 20); b.frame = NSRect(x: 20, y: r.height - 74, width: r.width - 40, height: 16); c.frame = NSRect(x: r.width - 110, y: 14, width: 90, height: 28)
b.isIndeterminate = false; b.minValue = 0; b.maxValue = 100; b.style = .bar
v.addSubview(t); v.addSubview(b); v.addSubview(c); w.contentView = v
w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.normalWindow)) - 1); w.orderBack(nil)
let begun = Date(), Noun = noun.prefix(1).uppercased() + noun.dropFirst()
Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { k in
    let p = min(1, Date().timeIntervalSince(begun) / secs), most = end == "stay" ? 0.6 : 1.0
    b.doubleValue = min(p, most) * 100; t.stringValue = "\(Noun): \(Int(min(p, most) * 100)) %"
    guard p >= 1 else { return }
    k.invalidate()
    switch end {
    case "done": b.removeFromSuperview(); c.title = "OK"; t.stringValue = "\(Noun) finished"
    case "fail": b.removeFromSuperview(); c.title = "OK"; t.stringValue = "\(Noun) failed. There is not enough space on the disk."
    case "gone": w.close()
    case "quit": exit(0)
    default: break
    }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 120) { exit(0) }
print(ProcessInfo.processInfo.processIdentifier); fflush(stdout)
app.run()
