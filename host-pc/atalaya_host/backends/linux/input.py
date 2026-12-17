"""Pointer, keyboard and text input from the viewer."""
from __future__ import annotations

import asyncio
import logging
import os
import shutil

from ... import keymap
from ...protocol import InputEvent
from .hypr import BTN_LEFT, BUTTONS
from .uinput import MODIFIER_KEYS
from .state import LinuxState

log = logging.getLogger("atalaya.linux")


class InputMixin(LinuxState):
    """Part of LinuxBackend (see backend.py); uses its attributes (self.hypr, self.settings, ...)."""

    # -- input ----------------------------------------------------------------------------------
    def _global(self, nx: float, ny: float) -> tuple[int, int]:
        x, y, w, h = self.box
        nx, ny = min(max(nx, 0.0), 1.0), min(max(ny, 0.0), 1.0)
        return int(x + nx * (w - 1)), int(y + ny * (h - 1))

    async def _move(self, nx: float, ny: float) -> None:
        gx, gy = self._global(nx, ny)
        await self.hypr.dispatch(f"hl.dsp.cursor.move({{ x = {gx}, y = {gy} }})")

    async def _guard_ok(self, what: str) -> bool:
        if not self.guard_class:
            return True
        active = await self.hypr.json("activewindow")
        ok = isinstance(active, dict) and active.get("class") == self.guard_class
        if ok and self.plan:
            # ...and that window must be on the streamed output.
            ids = {m["name"]: m["id"] for m in await self.hypr.monitors()}
            ok = active.get("monitor") == ids.get(self.plan.target)
        if not ok:
            log.warning("input guard: %s blocked, active window is %r", what,
                        active.get("class") if isinstance(active, dict) else None)
        return ok

    async def handle_input(self, e: InputEvent) -> None:
        if e.kind == "pointerMove":
            await self._move(e.x, e.y)
        elif e.kind == "pointerButton":
            await self._move(e.x, e.y)
            if self.pointer and await self._guard_ok("button"):
                self.pointer.send(f"b {BUTTONS.get(e.button, BTN_LEFT)} {1 if e.down else 0}")
        elif e.kind == "tap":
            # One click per tap: the viewer's clickCount counts taps, and apps detect double clicks by timing.
            await self._move(e.x, e.y)
            if self.pointer and await self._guard_ok("tap"):
                b = BUTTONS.get(e.button, BTN_LEFT)
                await asyncio.sleep(0.012)
                self.pointer.send(f"b {b} 1")
                await asyncio.sleep(0.01)
                self.pointer.send(f"b {b} 0")
        elif e.kind == "scroll":
            await self._move(e.x, e.y)
            if self.pointer:
                _, _, w, h = self.box
                self.pointer.send(f"s {e.dx * w:.2f} {e.dy * h:.2f}")
        elif e.kind == "key":
            await self._key(e.code, e.down, e.modifiers)
        elif e.kind == "text":
            await self._text(e.text)

    def _mod_press(self, code: int) -> None:
        n = self._mod_refs.get(code, 0)
        if n == 0 and self.keyboard:
            self.keyboard.key(code, True)
        self._mod_refs[code] = n + 1

    def _mod_release(self, code: int) -> None:
        n = self._mod_refs.get(code, 0)
        if n <= 1:
            self._mod_refs.pop(code, None)
            if self.keyboard:
                self.keyboard.key(code, False)
        else:
            self._mod_refs[code] = n - 1

    async def _key(self, mac_code: int, down: bool, modifiers: int) -> None:
        if not self.keyboard:
            return
        if down:
            if not await self._guard_ok("key"):
                return
            chord = keymap.translate(mac_code, modifiers, self.command_mode)
            ev = keymap.MAC_TO_EVDEV.get(chord.key)
            if ev is None:
                log.debug("unmapped Mac key %d", mac_code)
                return
            if mac_code in self._pressed:       # auto-repeat from the viewer: release first
                await self._key(mac_code, False, modifiers)
            mods = tuple(MODIFIER_KEYS[m] for m in sorted(chord.mods))
            for m in mods:
                self._mod_press(m)
            self.keyboard.key(ev, True)
            self._pressed[mac_code] = (ev, mods)
        else:
            pressed = self._pressed.pop(mac_code, None)
            if pressed is None:
                return
            ev, mods = pressed
            self.keyboard.key(ev, False)
            for m in reversed(mods):
                self._mod_release(m)

    async def _tap(self, mac_code: int, shift: bool) -> None:
        mods = keymap.MOD_SHIFT if shift else 0
        await self._key(mac_code, True, mods)
        await asyncio.sleep(0.004)
        await self._key(mac_code, False, mods)
        await asyncio.sleep(0.004)

    async def _text(self, text: str) -> None:
        if not await self._guard_ok("text"):
            return
        pending = ""
        for ch in text:
            mapped = keymap.char_to_mac_key(ch) if self.keyboard else None
            if mapped is None:
                pending += ch
                continue
            if pending:
                await self._wtype(pending)
                pending = ""
            await self._tap(*mapped)
        if pending:
            await self._wtype(pending)

    async def _wtype(self, text: str) -> None:
        if not shutil.which("wtype"):
            log.warning("wtype is not installed: cannot type %d non-ASCII characters", len(text))
            return
        env = dict(os.environ)
        if "UTF" not in (env.get("LC_ALL") or env.get("LANG") or "").upper():
            env["LC_ALL"] = "C.UTF-8"
        proc = await asyncio.create_subprocess_exec("wtype", "--", text, env=env)
        await proc.wait()
