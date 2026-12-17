import CoreGraphics
import AtalayaKit

/// macOS virtual key codes (ANSI layout) and a parser for combos like "cmd+shift+t".
enum KeyMap {
    static let codes: [String: CGKeyCode] = MacKeys.byName.mapValues { CGKeyCode($0) }

    static let modifierNames: [String: CGEventFlags] = [
        "cmd": .maskCommand, "command": .maskCommand,
        "shift": .maskShift,
        "opt": .maskAlternate, "option": .maskAlternate, "alt": .maskAlternate,
        "ctrl": .maskControl, "control": .maskControl,
        "fn": .maskSecondaryFn
    ]

    /// "cmd+shift+t" -> (17, [.maskCommand, .maskShift]). Returns nil for unknown keys.
    static func parse(_ combo: String) -> (CGKeyCode, CGEventFlags)? {
        let parts = combo.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        var flags: CGEventFlags = []
        var key: CGKeyCode?
        for p in parts where !p.isEmpty {
            if let m = modifierNames[p] { flags.insert(m) } else if let k = codes[p] { key = k } else { return nil }
        }
        guard let key else { return nil }
        return (key, flags)
    }

    static func flags(_ m: KeyModifiers) -> CGEventFlags {
        var f: CGEventFlags = []
        if m.contains(.shift) { f.insert(.maskShift) }
        if m.contains(.control) { f.insert(.maskControl) }
        if m.contains(.option) { f.insert(.maskAlternate) }
        if m.contains(.command) { f.insert(.maskCommand) }
        return f
    }
}
