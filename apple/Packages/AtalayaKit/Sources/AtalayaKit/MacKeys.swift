import Foundation

/// macOS virtual key codes (ANSI layout), shared by the host (agents' key combos) and the viewer
/// (hardware keyboards and the on-screen key bar).
public enum MacKeys {
    public static let byName: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26,
        "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35,
        "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44,
        "n": 45, "m": 46, ".": 47, "`": 50,
        "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51,
        "escape": 53, "esc": 53, "forwarddelete": 117,
        "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
        "left": 123, "right": 124, "down": 125, "up": 126,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97,
        "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111
    ]

    /// USB HID keyboard usage (what iPadOS reports for hardware keys) -> macOS key code.
    /// Modifier keys are not mapped: they travel as flags on the other keys.
    public static func fromHIDUsage(_ usage: Int) -> UInt16? {
        switch usage {
        case 0x04...0x1D:
            let letters: [UInt16] = [0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6]
            return letters[usage - 0x04]
        case 0x1E...0x27:
            let digits: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25, 29]
            return digits[usage - 0x1E]
        case 0x3A...0x45:
            let fkeys: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
            return fkeys[usage - 0x3A]
        default:
            let table: [Int: UInt16] = [
                0x28: 36, 0x29: 53, 0x2A: 51, 0x2B: 48, 0x2C: 49, 0x2D: 27, 0x2E: 24, 0x2F: 33,
                0x30: 30, 0x31: 42, 0x33: 41, 0x34: 39, 0x35: 50, 0x36: 43, 0x37: 47, 0x38: 44,
                0x39: 57, 0x4A: 115, 0x4B: 116, 0x4C: 117, 0x4D: 119, 0x4E: 121,
                0x4F: 124, 0x50: 123, 0x51: 125, 0x52: 126, 0x58: 76
            ]
            return table[usage]
        }
    }
}
