"""Mac virtual key codes (what the viewer sends, see AtalayaKit/MacKeys.swift) -> Linux evdev / Windows VK.

Mac codes are positional (ANSI layout), like evdev and Windows scan codes, so a US layout on the PC gives
the same characters the person typed on the iPhone's hardware keyboard.

Modifiers travel as flags on every key event. The Mac's Command key has no single PC equivalent, so
`translate()` applies a small, documented policy (see README):
  - Command -> Ctrl (copy/paste/undo/find/tabs... in PC apps),
  - on Omarchy (`command_mode="omarchy"`): Command+C/V/X -> Super+C/V/X (universal clipboard that also works
    in terminals), Command+Space -> Super+Space (menu), Command+Q -> Super+Q (close window),
  - Mac text navigation: Command+Left/Right -> Home/End, Command+Up/Down -> Ctrl+Home/End,
    Option+Left/Right/Backspace -> Ctrl+Left/Right/Backspace, Command+Tab -> Alt+Tab.
"""
from __future__ import annotations

from dataclasses import dataclass

from .protocol import MOD_COMMAND, MOD_CONTROL, MOD_OPTION, MOD_SHIFT

# -- evdev key codes (linux/input-event-codes.h) ----------------------------------------------
KEY_ESC, KEY_BACKSPACE, KEY_TAB, KEY_ENTER, KEY_SPACE = 1, 14, 15, 28, 57
KEY_LEFTCTRL, KEY_LEFTSHIFT, KEY_LEFTALT, KEY_LEFTMETA = 29, 42, 56, 125
KEY_RIGHTCTRL, KEY_RIGHTSHIFT, KEY_RIGHTALT, KEY_RIGHTMETA = 97, 54, 100, 126
KEY_CAPSLOCK = 58
KEY_HOME, KEY_UP, KEY_PAGEUP, KEY_LEFT, KEY_RIGHT, KEY_END, KEY_DOWN, KEY_PAGEDOWN = 102, 103, 104, 105, 106, 107, 108, 109
KEY_INSERT, KEY_DELETE = 110, 111
KEY_MUTE, KEY_VOLUMEDOWN, KEY_VOLUMEUP = 113, 114, 115

MAC_TO_EVDEV: dict[int, int] = {
    # letters
    0: 30, 1: 31, 2: 32, 3: 33, 4: 35, 5: 34, 6: 44, 7: 45, 8: 46, 9: 47, 11: 48, 12: 16, 13: 17, 14: 18,
    15: 19, 16: 21, 17: 20, 31: 24, 32: 22, 34: 23, 35: 25, 37: 38, 38: 36, 40: 37, 45: 49, 46: 50,
    # digits
    18: 2, 19: 3, 20: 4, 21: 5, 23: 6, 22: 7, 26: 8, 28: 9, 25: 10, 29: 11,
    # punctuation
    24: 13, 27: 12, 30: 27, 33: 26, 39: 40, 41: 39, 42: 43, 43: 51, 44: 53, 47: 52, 50: 41, 10: 86,
    # editing / navigation
    36: KEY_ENTER, 48: KEY_TAB, 49: KEY_SPACE, 51: KEY_BACKSPACE, 53: KEY_ESC, 117: KEY_DELETE,
    114: KEY_INSERT, 115: KEY_HOME, 119: KEY_END, 116: KEY_PAGEUP, 121: KEY_PAGEDOWN,
    123: KEY_LEFT, 124: KEY_RIGHT, 125: KEY_DOWN, 126: KEY_UP,
    # modifiers (when sent as keys)
    55: KEY_LEFTMETA, 54: KEY_RIGHTMETA, 56: KEY_LEFTSHIFT, 60: KEY_RIGHTSHIFT, 58: KEY_LEFTALT,
    61: KEY_RIGHTALT, 59: KEY_LEFTCTRL, 62: KEY_RIGHTCTRL, 57: KEY_CAPSLOCK,
    # function keys
    122: 59, 120: 60, 99: 61, 118: 62, 96: 63, 97: 64, 98: 65, 100: 66, 101: 67, 109: 68, 103: 87, 111: 88,
    105: 183, 107: 184, 113: 185, 106: 186, 64: 187, 79: 188, 80: 189, 90: 190,
    # keypad
    82: 82, 83: 79, 84: 80, 85: 81, 86: 75, 87: 76, 88: 77, 89: 71, 91: 72, 92: 73,
    65: 83, 67: 55, 69: 78, 75: 98, 76: 96, 78: 74, 81: 117, 71: 69,
    # media
    72: KEY_VOLUMEUP, 73: KEY_VOLUMEDOWN, 74: KEY_MUTE,
}

# -- Windows virtual-key codes --------------------------------------------------------------------
VK_BACK, VK_TAB, VK_RETURN, VK_SHIFT, VK_CONTROL, VK_MENU, VK_ESCAPE, VK_SPACE = 0x08, 0x09, 0x0D, 0x10, 0x11, 0x12, 0x1B, 0x20
VK_PRIOR, VK_NEXT, VK_END, VK_HOME, VK_LEFT, VK_UP, VK_RIGHT, VK_DOWN = 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x28
VK_INSERT, VK_DELETE, VK_LWIN, VK_RWIN = 0x2D, 0x2E, 0x5B, 0x5C
VK_LSHIFT, VK_RSHIFT, VK_LCONTROL, VK_RCONTROL, VK_LMENU, VK_RMENU = 0xA0, 0xA1, 0xA2, 0xA3, 0xA4, 0xA5
VK_F4 = 0x73

_MAC_LETTERS = {0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q",
                13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 31: "O", 32: "U", 34: "I", 35: "P", 37: "L", 38: "J",
                40: "K", 45: "N", 46: "M"}
_MAC_DIGITS = {18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9", 29: "0"}

MAC_TO_VK: dict[int, int] = {k: ord(v) for k, v in {**_MAC_LETTERS, **_MAC_DIGITS}.items()}
MAC_TO_VK.update({
    24: 0xBB, 27: 0xBD, 30: 0xDD, 33: 0xDB, 39: 0xDE, 41: 0xBA, 42: 0xDC, 43: 0xBC, 44: 0xBF, 47: 0xBE,
    50: 0xC0, 10: 0xE2,
    36: VK_RETURN, 48: VK_TAB, 49: VK_SPACE, 51: VK_BACK, 53: VK_ESCAPE, 117: VK_DELETE, 114: VK_INSERT,
    115: VK_HOME, 119: VK_END, 116: VK_PRIOR, 121: VK_NEXT, 123: VK_LEFT, 124: VK_RIGHT, 125: VK_DOWN, 126: VK_UP,
    55: VK_LWIN, 54: VK_RWIN, 56: VK_LSHIFT, 60: VK_RSHIFT, 58: VK_LMENU, 61: VK_RMENU, 59: VK_LCONTROL,
    62: VK_RCONTROL, 57: 0x14,
    122: 0x70, 120: 0x71, 99: 0x72, 118: 0x73, 96: 0x74, 97: 0x75, 98: 0x76, 100: 0x77, 101: 0x78, 109: 0x79,
    103: 0x7A, 111: 0x7B, 105: 0x7C, 107: 0x7D, 113: 0x7E, 106: 0x7F, 64: 0x80, 79: 0x81, 80: 0x82, 90: 0x83,
    82: 0x60, 83: 0x61, 84: 0x62, 85: 0x63, 86: 0x64, 87: 0x65, 88: 0x66, 89: 0x67, 91: 0x68, 92: 0x69,
    65: 0x6E, 67: 0x6A, 69: 0x6B, 75: 0x6F, 76: VK_RETURN, 78: 0x6D, 81: 0xBB, 71: 0x90,
    72: 0xAF, 73: 0xAE, 74: 0xAD,
})
# Keys that need KEYEVENTF_EXTENDEDKEY with SendInput.
VK_EXTENDED = {VK_PRIOR, VK_NEXT, VK_END, VK_HOME, VK_LEFT, VK_UP, VK_RIGHT, VK_DOWN, VK_INSERT, VK_DELETE,
               VK_LWIN, VK_RWIN, VK_RCONTROL, VK_RMENU, 0x6F, 0x90}

# Mac key codes used by the translation rules.
MK_LEFT, MK_RIGHT, MK_DOWN, MK_UP = 123, 124, 125, 126
MK_HOME, MK_END, MK_BACKSPACE, MK_TAB, MK_SPACE = 115, 119, 51, 48, 49
MK_C, MK_V, MK_X, MK_Q = 8, 9, 7, 12


@dataclass(frozen=True)
class Chord:
    """A key with the PC modifiers to hold around it. Modifier names: ctrl, shift, alt, super."""
    key: int                     # Mac key code (possibly rewritten, e.g. Left -> Home)
    mods: frozenset


def translate(code: int, modifiers: int, command_mode: str = "ctrl") -> Chord:
    """Applies the Command/Option policy. command_mode: "ctrl" | "super" | "omarchy" | "windows"."""
    shift = bool(modifiers & MOD_SHIFT)
    ctrl = bool(modifiers & MOD_CONTROL)
    alt = bool(modifiers & MOD_OPTION)
    cmd = bool(modifiers & MOD_COMMAND)
    mods: set[str] = set()
    if shift:
        mods.add("shift")
    if ctrl:
        mods.add("ctrl")

    key = code
    if cmd and command_mode != "super":
        # Mac text navigation.
        if code == MK_LEFT:
            return Chord(MK_HOME, frozenset(mods | ({"alt"} if alt else set())))
        if code == MK_RIGHT:
            return Chord(MK_END, frozenset(mods | ({"alt"} if alt else set())))
        if code == MK_UP:
            return Chord(MK_HOME, frozenset(mods | {"ctrl"}))
        if code == MK_DOWN:
            return Chord(MK_END, frozenset(mods | {"ctrl"}))
        if code == MK_TAB:
            return Chord(MK_TAB, frozenset(mods | {"alt"}))
        if command_mode == "omarchy" and code in (MK_C, MK_V, MK_X, MK_SPACE, MK_Q):
            return Chord(code, frozenset(mods | {"super"}))
        if command_mode == "windows":
            if code == MK_SPACE:
                return Chord(55, frozenset(mods))          # the Windows key alone opens Start/search
            if code == MK_Q:
                return Chord(118, frozenset(mods | {"alt"}))  # Alt+F4
        mods.add("ctrl")
        if alt:
            mods.add("alt")
        return Chord(key, frozenset(mods))
    if cmd:
        mods.add("super")
    if alt:
        if code in (MK_LEFT, MK_RIGHT, MK_BACKSPACE) and not cmd and command_mode != "super":
            mods.add("ctrl")
        else:
            mods.add("alt")
    return Chord(key, frozenset(mods))


# -- text typing on a US layout ---------------------------------------------------------------
# char -> (Mac key code, shift)
_US_SHIFTED = {"!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0",
               "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",", ">": ".",
               "?": "/", "~": "`"}
_MAC_BY_CHAR = {"-": 27, "=": 24, "[": 33, "]": 30, "\\": 42, ";": 41, "'": 39, ",": 43, ".": 47, "/": 44,
                "`": 50, " ": 49, "\n": 36, "\r": 36, "\t": 48}
_MAC_BY_CHAR.update({v.lower(): k for k, v in _MAC_LETTERS.items()})
_MAC_BY_CHAR.update({v: k for k, v in _MAC_DIGITS.items()})


def char_to_mac_key(ch: str):
    """(mac code, shift) for characters a US keyboard can type directly, else None."""
    if ch in _MAC_BY_CHAR:
        return _MAC_BY_CHAR[ch], False
    if len(ch) == 1 and "A" <= ch <= "Z":
        return _MAC_BY_CHAR[ch.lower()], True
    if ch in _US_SHIFTED:
        return _MAC_BY_CHAR[_US_SHIFTED[ch]], True
    return None
