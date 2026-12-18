"""PC/Mac keyboard -> Atalaya key events.

Atalaya sends Mac virtual key codes (positional, ANSI layout) plus modifier flags, the same as the iPhone and
Android viewers. SDL scancodes are USB HID usage IDs, which are positional too, so the mapping is a fixed table.

Printable characters are sent as text instead (see `wants_text`), so Spanish or other layouts type the right
characters whatever layout the host uses. Keys with Ctrl/Alt/Cmd go as key events, for shortcuts.
"""
from __future__ import annotations

MOD_SHIFT, MOD_CONTROL, MOD_OPTION, MOD_COMMAND = 1, 2, 4, 8

# USB HID usage (SDL scancode) -> Mac virtual key code
HID_TO_MAC: dict[int, int] = {
    # letters a..z
    4: 0, 5: 11, 6: 8, 7: 2, 8: 14, 9: 3, 10: 5, 11: 4, 12: 34, 13: 38, 14: 40, 15: 37, 16: 46,
    17: 45, 18: 31, 19: 35, 20: 12, 21: 15, 22: 1, 23: 17, 24: 32, 25: 9, 26: 13, 27: 7, 28: 16, 29: 6,
    # digits 1..9, 0
    30: 18, 31: 19, 32: 20, 33: 21, 34: 23, 35: 22, 36: 26, 37: 28, 38: 25, 39: 29,
    # Enter Esc Backspace Tab Space
    40: 36, 41: 53, 42: 51, 43: 48, 44: 49,
    # - = [ ] \ (non-US #) ; ' ` , . /
    45: 27, 46: 24, 47: 33, 48: 30, 49: 42, 50: 42, 51: 41, 52: 39, 53: 50, 54: 43, 55: 47, 56: 44,
    57: 57,  # Caps Lock
    # F1..F12
    58: 122, 59: 120, 60: 99, 61: 118, 62: 96, 63: 97, 64: 98, 65: 100, 66: 101, 67: 109, 68: 103, 69: 111,
    # PrintScreen ScrollLock Pause -> F13 F14 F15
    70: 105, 71: 107, 72: 113,
    # Insert Home PageUp Delete End PageDown Right Left Down Up
    73: 114, 74: 115, 75: 116, 76: 117, 77: 119, 78: 121, 79: 124, 80: 123, 81: 125, 82: 126,
    # keypad: NumLock / * - + Enter 1..9 0 .
    83: 71, 84: 75, 85: 67, 86: 78, 87: 69, 88: 76, 89: 83, 90: 84, 91: 85, 92: 86, 93: 87, 94: 88,
    95: 89, 96: 91, 97: 92, 98: 82, 99: 65,
    100: 10,  # non-US backslash (the extra key next to left Shift on Spanish/ISO keyboards)
    103: 81,  # keypad =
    # F13..F16 on extended keyboards
    104: 105, 105: 107, 106: 113, 107: 106,
    127: 74, 128: 72, 129: 73,  # mute, volume up, volume down
    # modifiers
    224: 59, 225: 56, 226: 58, 227: 55, 228: 62, 229: 60, 230: 61, 231: 54,
}

MAC_CONTROL_L, MAC_CONTROL_R, MAC_COMMAND_L, MAC_COMMAND_R = 59, 62, 55, 54
CTRL_SCANCODES = {224, 228}
GUI_SCANCODES = {227, 231}
MODIFIER_SCANCODES = {224, 225, 226, 227, 228, 229, 230, 231, 57}
# Keys that never produce text, so they always go as key events.
NON_TEXT_MAC = {36, 53, 51, 48, 117, 114, 115, 116, 119, 121, 123, 124, 125, 126, 76, 71, 57,
                122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 74, 72, 73}


def modifiers(ctrl: bool, shift: bool, alt: bool, gui: bool, ctrl_as_command: bool) -> int:
    """Modifier flags for a key event. With `ctrl_as_command` (a PC controlling a Mac) Ctrl means ⌘ and the
    Windows/Super key means Control, so Ctrl+C copies on the Mac as a PC user expects."""
    m = MOD_SHIFT if shift else 0
    if alt:
        m |= MOD_OPTION
    if ctrl_as_command:
        if ctrl:
            m |= MOD_COMMAND
        if gui:
            m |= MOD_CONTROL
    else:
        if ctrl:
            m |= MOD_CONTROL
        if gui:
            m |= MOD_COMMAND
    return m


def mac_code(scancode: int, ctrl_as_command: bool) -> int | None:
    code = HID_TO_MAC.get(scancode)
    if code is None or not ctrl_as_command:
        return code
    swap = {MAC_CONTROL_L: MAC_COMMAND_L, MAC_CONTROL_R: MAC_COMMAND_R,
            MAC_COMMAND_L: MAC_CONTROL_L, MAC_COMMAND_R: MAC_CONTROL_R}
    return swap.get(code, code)


def wants_text(scancode: int, unicode: str, ctrl: bool, alt: bool, gui: bool) -> bool:
    """True when this key press should travel as typed text (sent from the TEXTINPUT event) rather than a key.

    Plain or Shift-ed printable keys are text. Ctrl+Alt (AltGr on Spanish/ISO keyboards: @ # [ ] { } ~ €) also
    produces text. Ctrl, Alt or Cmd alone means a shortcut, so the key goes as a key event.
    """
    code = HID_TO_MAC.get(scancode)
    if code is None or code in NON_TEXT_MAC or scancode in MODIFIER_SCANCODES:
        return False
    if gui:
        return False
    if ctrl and alt:  # AltGr
        return bool(unicode) and unicode.isprintable()
    if ctrl or alt:
        return False
    return True
