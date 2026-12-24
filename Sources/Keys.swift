import AppKit
import Carbon.HIToolbox

// MARK: - key names

/// Key codes by name. Named keys (return, tab, arrows, F-keys) are the same on every keyboard. Letters, digits
/// and symbols are listed by their place on a US keyboard: that is only the fallback, used when the active
/// keyboard layout is not known or has no such character (see KeyLayout).
let keyCodes: [String: CGKeyCode] = {
    var m: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25,
        "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38,
        "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50,
        "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51, "escape": 53, "esc": 53,
        "forwarddelete": 117, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
        "left": 123, "right": 124, "down": 125, "up": 126,
    ]
    let f: [CGKeyCode] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
    for (i, c) in f.enumerated() { m["f\(i + 1)"] = c }
    return m
}()

/// The characters AppKit expects a key event to carry (needed for events delivered straight to one app).
let keyChars: [String: String] = [
    "return": "\r", "enter": "\r", "tab": "\t", "space": " ", "delete": "\u{7f}", "backspace": "\u{7f}",
    "escape": "\u{1b}", "esc": "\u{1b}", "forwarddelete": "\u{f728}", "home": "\u{f729}", "end": "\u{f72b}",
    "pageup": "\u{f72c}", "pagedown": "\u{f72d}", "up": "\u{f700}", "down": "\u{f701}", "left": "\u{f702}", "right": "\u{f703}",
]

private let shiftedSymbols: [(Character, String)] = [
    ("!", "1"), ("@", "2"), ("#", "3"), ("$", "4"), ("%", "5"), ("^", "6"), ("&", "7"), ("*", "8"), ("(", "9"), (")", "0"),
    ("_", "-"), ("+", "="), ("{", "["), ("}", "]"), ("|", "\\"), (":", ";"), ("\"", "'"), ("<", ","), (">", "."), ("?", "/"), ("~", "`"),
]

/// US-layout key for a printable ASCII character: (key code, needs shift). Fallback for KeyLayout.
let asciiKeys: [Character: (CGKeyCode, Bool)] = {
    var m: [Character: (CGKeyCode, Bool)] = [:]
    for (name, code) in keyCodes where name.count == 1 { m[name.first!] = (code, false) }
    m[" "] = (49, false)
    for ch in "abcdefghijklmnopqrstuvwxyz" { if let c = keyCodes[String(ch)] { m[Character(String(ch).uppercased())] = (c, true) } }
    for (s, base) in shiftedSymbols { if let c = keyCodes[base] { m[s] = (c, true) } }
    return m
}()

/// The character a key produces with Shift held on a US keyboard. Fallback for KeyLayout.
func shifted(_ key: String) -> String {
    if let s = shiftedSymbols.first(where: { $0.1 == key }) { return String(s.0) }
    return key.uppercased()
}

// MARK: - the active keyboard layout

/// Which key produces which character in the keyboard layout that is active now. A shortcut such as cmd+z, or
/// the "." of the emergency-stop key, means the key that carries that character on the person's keyboard, which
/// is a different key on AZERTY, QWERTZ, Dvorak and others.
enum KeyLayout {
    struct Key { let code: CGKeyCode; let shift: Bool }

    private static let lock = NSLock()
    private static var plain: [String: Key] = [:]               // character → the key that types it
    private static var command: [String: CGKeyCode] = [:]       // character a key produces while Command is held
    private static var byCode: [CGKeyCode: (plain: String, shifted: String)] = [:]
    private static var commandByCode: [CGKeyCode: (plain: String, shifted: String)] = [:]  // the same, while Command is held

    /// The main block of the keyboard. The number pad is left out, or it would claim the digits and the period.
    private static let mainKeys: [CGKeyCode] = (0...50).filter { ![36, 48, 51].contains($0) }.map { CGKeyCode($0) } + [93, 94]

    /// Reads the active layout (or, for a check of these tables, the one that is given). Main thread only (the
    /// Text Input Sources calls require it). Called at start and whenever the person switches layout.
    static func reload(from given: TISInputSource? = nil) {
        var p: [String: Key] = [:], c: [String: CGKeyCode] = [:], b: [CGKeyCode: (plain: String, shifted: String)] = [:]
        var cb: [CGKeyCode: (plain: String, shifted: String)] = [:]
        if let src = given ?? TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
           let raw = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) {
            let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
            let kbd = UInt32(LMGetKbdType())
            data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
                guard let layout = buf.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return }
                func chars(_ code: CGKeyCode, _ mods: UInt32) -> String? {
                    var dead: UInt32 = 0
                    var len = 0
                    var out = [UniChar](repeating: 0, count: 4)
                    let st = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), mods, kbd,
                                            OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &len, &out)
                    guard st == noErr, len > 0 else { return nil }
                    let s = String(utf16CodeUnits: out, count: len)
                    return s.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F }) ? s : nil
                }
                let shiftMod = UInt32((shiftKey >> 8) & 0xFF), cmdMod = UInt32((cmdKey >> 8) & 0xFF)
                for code in mainKeys {
                    let plainCh = chars(code, 0), shiftCh = chars(code, shiftMod)
                    if let s = plainCh, p[s] == nil { p[s] = Key(code: code, shift: false) }
                    let cmdCh = chars(code, cmdMod)
                    if let s = cmdCh?.lowercased(), c[s] == nil { c[s] = code }
                    b[code] = (plainCh ?? "", shiftCh ?? "")
                    cb[code] = (cmdCh ?? "", chars(code, cmdMod | shiftMod) ?? "")
                }
                // Characters that need Shift come second, so a character that has its own key keeps it.
                for code in mainKeys { if let s = b[code]?.shifted, !s.isEmpty, p[s] == nil { p[s] = Key(code: code, shift: true) } }
            }
        }
        lock.lock(); plain = p; command = c; byCode = b; commandByCode = cb; lock.unlock()
    }

    /// The key that types `ch` in the active layout, and whether it needs Shift.
    static func key(typing ch: String) -> Key? { lock.lock(); defer { lock.unlock() }; return plain[ch] }
    /// The key that produces `ch` while Command is held, which is how apps match their shortcuts.
    static func commandKey(_ ch: String) -> CGKeyCode? { lock.lock(); defer { lock.unlock() }; return command[ch] }
    /// The character a key produces, alone or with Shift.
    static func character(of code: CGKeyCode, shift: Bool) -> String? {
        lock.lock(); defer { lock.unlock() }
        guard let e = byCode[code] else { return nil }
        let s = shift ? e.shifted : e.plain
        return s.isEmpty ? nil : s
    }
    /// The character a key produces while Command is held (with Shift too, if asked). On a Russian layout, or on
    /// “Dvorak – QWERTY ⌘”, that is not the character the key types.
    static func commandCharacter(of code: CGKeyCode, shift: Bool = false) -> String? {
        lock.lock(); defer { lock.unlock() }
        guard let e = commandByCode[code] else { return nil }
        let s = shift ? e.shifted : e.plain
        return s.isEmpty ? nil : s
    }
    /// The character itself, when the active layout has no key for it: on a Russian layout "j" is sent as text, because the
    /// key that a US keyboard has there types "о". nil: there is a key, or it is a shortcut (those go by their key).
    static func text(for name: String, _ flags: CGEventFlags) -> String? {
        guard name.count == 1, loaded, flags.intersection([.maskCommand, .maskControl, .maskAlternate]).isEmpty, key(typing: name) == nil else { return nil }
        let ch = flags.contains(.maskShift) ? shifted(name) : name
        return key(typing: ch) == nil ? ch : nil
    }
    /// The key of the emergency stop (⌃⌥⌘ and the key that carries "." while Command is held, which on some
    /// layouts is not the key that types "."), and whether it needs Shift.
    static var stopKey: Key {
        if let c = commandKey(".") { return Key(code: c, shift: false) }
        return key(typing: ".") ?? Key(code: 47, shift: false)
    }
    /// The key for "select all" (Command with the key that carries A).
    static var selectAllKey: CGKeyCode { commandKey("a") ?? key(typing: "a")?.code ?? 0 }
    /// True once a layout has been read.
    static var loaded: Bool { lock.lock(); defer { lock.unlock() }; return !plain.isEmpty }

    private static var following = false            // main thread
    private static var listeners: [() -> Void] = [] // main thread

    /// Main thread. Reads the layout again whenever the person switches keyboard layout, then calls `then`.
    static func follow(_ then: @escaping () -> Void) {
        listeners.append(then)
        guard !following else { return }
        following = true
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main) { _ in
            reload()
            for f in listeners { f() }
        }
    }
}

// MARK: - shortcuts

/// Parses "cmd+shift+s" into a key code, modifier flags and the key's name. The name is the one the shortcut goes
/// by on any layout: cmd+м on a Russian layout is the V key, so it comes back as "v" (and is treated as a paste).
func parseCombo(_ combo: String) throws -> (CGKeyCode, CGEventFlags, String) {
    var flags: CGEventFlags = []
    var key: String?, capital = false
    // " " is the space bar, and in "+" and "cmd++" the last plus is the key.
    var text = combo == " " ? "space" : combo.trimmingCharacters(in: .whitespaces)
    guard !text.isEmpty else { throw C9Error("key needs the name of a key, like return or cmd+s.") }
    if text == "+" || text.hasSuffix("++") { text.removeLast() }
    for raw in text.split(separator: "+", omittingEmptySubsequences: false).map(String.init) {
        let given = raw.trimmingCharacters(in: .whitespaces), part = given.lowercased()
        switch part {
        case "cmd", "command", "meta", "super": flags.insert(.maskCommand)
        case "shift": flags.insert(.maskShift)
        case "alt", "option", "opt": flags.insert(.maskAlternate)
        case "ctrl", "control": flags.insert(.maskControl)
        case "fn": flags.insert(.maskSecondaryFn)
        case "", "plus":
            if key != nil { throw C9Error("'\(combo)' names more than one key.") }
            key = "+"
        default:
            if key != nil { throw C9Error("'\(combo)' is not a valid shortcut: one key plus modifiers (cmd, shift, alt, ctrl, fn).") }
            key = part; capital = given.count == 1 && given != part
        }
    }
    // "G" is Shift and G. In a shortcut it is only how the key is written: "cmd+S" is cmd+s.
    if capital, flags.isEmpty { flags.insert(.maskShift) }
    let unknown = C9Error("Unknown key in '\(combo)'. Use names like cmd+s, return, tab, escape, left, f5.")
    guard let k = key else { throw unknown }
    // Named keys sit in the same place on every keyboard.
    if k.count > 1 {
        guard let code = keyCodes[k] else { throw unknown }
        return (code, flags, k)
    }
    func canonical(_ code: CGKeyCode) -> String {
        let latin = k.unicodeScalars.allSatisfy { $0.isASCII }
        guard flags.contains(.maskCommand) || (flags.contains(.maskControl) && !latin),
              let c = KeyLayout.commandCharacter(of: code)?.lowercased(), c.count == 1 else { return k }
        return c
    }
    // A character: the key that carries it in the active layout.
    if flags.contains(.maskCommand), let code = KeyLayout.commandKey(k) { return (code, flags, canonical(code)) }
    if let found = KeyLayout.key(typing: k) {
        if found.shift { flags.insert(.maskShift) }
        return (found.code, flags, canonical(found.code))
    }
    if k == "+", let code = keyCodes["="] { flags.insert(.maskShift); return (code, flags, "=") }
    guard let code = keyCodes[k] else { throw unknown }
    return (code, flags, k)
}
