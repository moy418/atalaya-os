"""The virtual keyboard: a uinput device typing US-layout key positions."""
from __future__ import annotations

import fcntl
import logging
import os
import struct
import time

from ... import keymap

log = logging.getLogger("atalaya.linux")


# ---------------------------------------------------------------------------------------------
# uinput keyboard

UI_SET_EVBIT = 0x40045564
UI_SET_KEYBIT = 0x40045565
UI_DEV_SETUP = 0x405C5503
UI_DEV_CREATE = 0x5501
UI_DEV_DESTROY = 0x5502
EV_SYN, EV_KEY, SYN_REPORT = 0, 1, 0
BUS_VIRTUAL = 0x06
MODIFIER_KEYS = {"ctrl": keymap.KEY_LEFTCTRL, "shift": keymap.KEY_LEFTSHIFT, "alt": keymap.KEY_LEFTALT,
                 "super": keymap.KEY_LEFTMETA}


class UInputKeyboard:
    def __init__(self, name: str = "Atalaya virtual keyboard"):
        self.fd = os.open("/dev/uinput", os.O_WRONLY | os.O_NONBLOCK)
        fcntl.ioctl(self.fd, UI_SET_EVBIT, EV_KEY)
        fcntl.ioctl(self.fd, UI_SET_EVBIT, EV_SYN)
        for code in range(1, 256):
            fcntl.ioctl(self.fd, UI_SET_KEYBIT, code)
        setup = struct.pack("<HHHH80sI", BUS_VIRTUAL, 0x1209, 0xA7A1, 1, name.encode()[:79], 0)
        fcntl.ioctl(self.fd, UI_DEV_SETUP, setup)
        fcntl.ioctl(self.fd, UI_DEV_CREATE)
        self.down: set[int] = set()

    def _emit(self, type_: int, code: int, value: int) -> None:
        now = time.time()
        os.write(self.fd, struct.pack("qqHHi", int(now), int((now % 1) * 1e6), type_, code, value))

    def key(self, code: int, down: bool) -> None:
        self._emit(EV_KEY, code, 1 if down else 0)
        self._emit(EV_SYN, SYN_REPORT, 0)
        (self.down.add if down else self.down.discard)(code)

    def release_all(self) -> None:
        for code in list(self.down):
            self.key(code, False)

    def close(self) -> None:
        try:
            self.release_all()
            fcntl.ioctl(self.fd, UI_DEV_DESTROY)
        finally:
            os.close(self.fd)
