import AppKit
import QuartzCore

/// All the widgets at a glance. A click puts one on the screen, another click takes it away again.
final class GalleryPicker: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    static let shared = GalleryPicker()
    private var panel: IslandPanel?
    private let search = NSTextField(), count = islandLabel(11.5, .regular, 0.5)
    private let grid = PickerGrid(), scroll = NSScrollView()
    private lazy var ends = EdgeFade(scroll)
    private static let size = CGSize(width: 720, height: 560)

    /// Main thread.
    func show() {
        guard uiEnabled, !Gallery.all.isEmpty else { return }
        let p = panel ?? make()
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main ?? NSScreen.screens[0], v = screen.visibleFrame
        p.setFrame(NSRect(x: v.midX - Self.size.width / 2, y: v.midY - Self.size.height / 2, width: Self.size.width, height: Self.size.height), display: false)
        search.stringValue = ""
        fill()
        scroll.contentView.scroll(to: .zero)
        if backstage { p.level = .normal; p.orderBack(nil); return }
        p.wantsKey = true
        p.alphaValue = 0
        p.makeKeyAndOrderFront(nil)
        p.makeFirstResponder(search)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.16; p.animator().alphaValue = 1 }
    }

    func hide() {
        guard let p = panel, p.isVisible else { return }
        p.wantsKey = false
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.14; p.animator().alphaValue = 0 }, completionHandler: { p.orderOut(nil) })
    }

    var isOpen: Bool { panel?.isVisible ?? false }

    private func make() -> IslandPanel {
        let p = IslandPanel(size: Self.size)
        p.level = .floating; p.ignoresMouseEvents = false; p.hasShadow = true; p.isMovable = true; p.isMovableByWindowBackground = true
        p.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        p.delegate = self
        p.onEscape = { [weak self] in self?.escape() }
        let root = FlippedView(frame: NSRect(origin: .zero, size: Self.size))
        root.wantsLayer = true
        root.layer?.cornerRadius = 24; root.layer?.cornerCurve = .continuous; root.layer?.masksToBounds = true

        search.font = islandFont(18, .medium); search.textColor = .white
        search.isBordered = false; search.drawsBackground = false; search.focusRingType = .none
        search.cell?.usesSingleLineMode = true; search.cell?.isScrollable = true
        search.placeholderAttributedString = NSAttributedString(string: "Find a widget", attributes: [.font: islandFont(18, .medium), .foregroundColor: CardLook.white(0.45)])
        search.setAccessibilityLabel("Find a widget")
        search.delegate = self
        search.frame = NSRect(x: 28, y: 22, width: 420, height: 26)
        count.alignment = .right
        count.frame = NSRect(x: Self.size.width - 270, y: 28, width: 200, height: 16)
        let close = IslandButton("Close", symbol: "xmark", look: .plain) { [weak self] in self?.hide() }
        close.title = ""
        close.setAccessibilityLabel("Close")
        close.frame = NSRect(x: Self.size.width - 52, y: 20, width: 30, height: 30)

        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.scrollerStyle = .overlay; scroll.borderType = .noBorder
        scroll.frame = NSRect(x: 20, y: 66, width: Self.size.width - 40, height: Self.size.height - 66 - 16)
        scroll.documentView = grid
        for v in [search, count, close, scroll] { root.addSubview(v) }
        p.contentView = GlassPane(root, round: 24)
        panel = p
        return p
    }

    private func fill() {
        let t = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let items = Gallery.all.filter { i in
            t.isEmpty || i.title.lowercased().contains(t) || i.about.lowercased().contains(t) || i.name.contains(t) || i.words.contains { $0.contains(t) }
        }
        count.stringValue = t.isEmpty ? "\(items.count) widgets" : "\(items.count) of \(Gallery.all.count)"
        grid.show(items, width: scroll.contentSize.width)
        ends.set(6, grid.frame.height > scroll.contentSize.height ? 34 : 0)
    }

    private func escape() { if search.stringValue.isEmpty { hide() } else { search.stringValue = ""; fill() } }
    func controlTextDidChange(_ n: Notification) { fill(); scroll.contentView.scroll(to: .zero) }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.cancelOperation(_:)): escape(); return true
        case #selector(NSResponder.insertNewline(_:)): grid.first?.press(); return true
        default: return false
        }
    }
    func windowDidResignKey(_ n: Notification) { hide() }
}

private final class PickerGrid: NSView {
    override var isFlipped: Bool { true }
    private var tiles: [String: PickerTile] = [:]
    private(set) var first: PickerTile?

    func show(_ items: [GalleryItem], width: CGFloat) {
        let columns = 3, gap: CGFloat = 10, w = floor((width - gap * CGFloat(columns - 1)) / CGFloat(columns)), h: CGFloat = 74
        let wanted = Set(items.map(\.name))
        for (n, t) in tiles where !wanted.contains(n) { t.isHidden = true }
        first = nil
        for (i, item) in items.enumerated() {
            let t = tiles[item.name] ?? { let t = PickerTile(item); tiles[item.name] = t; addSubview(t); return t }()
            t.isHidden = false; t.isOn = Widgets.shared.isShown("gallery." + item.name)
            t.frame = NSRect(x: CGFloat(i % columns) * (w + gap), y: CGFloat(i / columns) * (h + gap), width: w, height: h)
            if i == 0 { first = t }
        }
        let rows = (items.count + columns - 1) / columns
        frame = NSRect(x: 0, y: 0, width: width, height: max(CGFloat(rows) * (h + gap), 1))
    }
}

private final class PickerTile: NSView {
    private let item: GalleryItem
    private let icon = NSImageView(), name = islandLabel(13, .semibold, 0.95), about = islandLabel(11, .regular, 0.58, lines: 2)
    private var over = false, down = false
    var isOn = false { didSet { paint() } }
    override var isFlipped: Bool { true }

    init(_ item: GalleryItem) {
        self.item = item
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 14; layer?.cornerCurve = .continuous
        icon.image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 17, weight: .medium))
        icon.imageScaling = .scaleNone
        name.stringValue = item.title; about.stringValue = item.about
        for v in [icon, name, about] { addSubview(v) }
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(item.title); setAccessibilityHelp(item.about)
        toolTip = item.about
        paint()
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        icon.frame = NSRect(x: 12, y: 12, width: 26, height: 26)
        name.frame = NSRect(x: 48, y: 11, width: bounds.width - 58, height: 17)
        about.frame = NSRect(x: 48, y: 29, width: bounds.width - 58, height: 32)
    }
    private func paint() {
        CardLook.still {
            layer?.backgroundColor = (isOn ? petAccent.withAlphaComponent(down ? 0.42 : over ? 0.34 : 0.26) : CardLook.white(down ? 0.17 : over ? 0.12 : 0.065)).cgColor
        }
        icon.contentTintColor = isOn ? .white : petAccent
        setAccessibilityValue(isOn ? "on the screen" : "")
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { over = true; paint() }
    override func mouseExited(with e: NSEvent) { over = false; down = false; paint() }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with e: NSEvent) { down = true; paint() }
    override func mouseUp(with e: NSEvent) {
        let hit = down && bounds.contains(convert(e.locationInWindow, from: nil))
        down = false; paint()
        if hit { press() }
    }
    override func accessibilityPerformPress() -> Bool { press(); return true }

    func press() {
        isOn.toggle()
        if isOn { Gallery.show(item) } else { Widgets.shared.close("gallery." + item.name) }
    }
}
