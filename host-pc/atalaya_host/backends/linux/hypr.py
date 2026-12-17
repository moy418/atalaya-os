"""Hyprland IPC client (with a Sway stand-in) and monitor geometry helpers, plus the paths and constants the Linux backend shares."""
from __future__ import annotations

import asyncio
import json
import logging
import os
import re
import struct
from pathlib import Path


log = logging.getLogger("atalaya.linux")

ROOT = Path(__file__).resolve().parents[3]
HELPER = Path(os.environ.get("ATALAYA_HELPER", ROOT / "bin" / "atalaya-helper"))
WORKSPACE_OUTPUT = "ATALAYA"
RECORD = struct.Struct(">IBQ")
ADDR_RE = re.compile(r"^0x[0-9a-fA-F]+$")


def _lua_str(value: str) -> str:
    return json.dumps(value, ensure_ascii=False)

BTN_LEFT, BTN_RIGHT, BTN_MIDDLE = 0x110, 0x111, 0x112
BUTTONS = {"left": BTN_LEFT, "right": BTN_RIGHT, "middle": BTN_MIDDLE}


# ---------------------------------------------------------------------------------------------
def clean_scale(w: int, h: int, want: float) -> float:
    """Nearest scale to `want` (in Hyprland's 1/120 steps) that divides w and h into whole logical pixels.

    Hyprland rejects other scales with an on-screen "Invalid scale ... failed to find a clean divisor"."""
    base = round(want * 120)
    for d in range(0, 241):
        for k in (base - d, base + d):
            if 120 <= k <= 360 and (w * 120) % k == 0 and (h * 120) % k == 0:
                return k / 120
    return 1.0


# Hyprland IPC

class Hypr:
    def __init__(self) -> None:
        sig = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE")
        runtime = os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
        if not sig:
            # Started from a systemd user unit before the session exported it: pick the live instance.
            base = Path(runtime) / "hypr"
            candidates = sorted(base.glob("*/.socket.sock"), key=lambda p: p.stat().st_mtime, reverse=True) \
                if base.exists() else []
            if not candidates:
                raise RuntimeError("Hyprland is not running (no IPC socket)")
            sig = candidates[0].parent.name
        self.socket = str(Path(runtime) / "hypr" / sig / ".socket.sock")

    async def request(self, command: str) -> str:
        # Hyprland's socket can reset or stall briefly while outputs are reconfigured: retry a few times.
        last: Exception = RuntimeError("no attempt")
        for attempt in range(6):
            try:
                reader, writer = await asyncio.wait_for(asyncio.open_unix_connection(self.socket), 2)
                try:
                    writer.write(command.encode("utf-8"))
                    await writer.drain()
                    data = await asyncio.wait_for(reader.read(-1), 5)
                finally:
                    writer.close()
                if data or attempt == 5:
                    return data.decode("utf-8", "replace")
            except (OSError, asyncio.TimeoutError) as e:
                last = e
            await asyncio.sleep(0.05 * (attempt + 1))
        raise last

    async def json(self, what: str):
        return json.loads(await self.request(f"j/{what}"))

    async def dispatch(self, lua: str) -> str:
        out = await self.request(f"dispatch {lua}")
        if out.strip() != "ok":
            log.debug("dispatch %s -> %s", lua, out.strip())
        return out

    async def eval(self, lua: str) -> str:
        return await self.request(f"eval {lua}")

    async def monitors(self, all_: bool = False) -> list[dict]:
        return await self.json("monitors all" if all_ else "monitors")


class Sway:
    """Minimal stand-in for `Hypr` on other wlroots compositors (Sway and compatible), through `swaymsg`.

    Only what mirror mode needs: the output list. Hyprland-only extras (virtual outputs, on-screen banners,
    per-device layouts) become no-ops, and the backend switches itself to mirror mode."""

    name = "sway"

    async def _swaymsg(self, *args: str) -> str:
        proc = await asyncio.create_subprocess_exec("swaymsg", *args, stdout=asyncio.subprocess.PIPE,
                                                    stderr=asyncio.subprocess.DEVNULL)
        out, _ = await asyncio.wait_for(proc.communicate(), 5)
        return out.decode("utf-8", "replace")

    async def request(self, command: str) -> str:
        log.debug("compositor request ignored on Sway: %s", command[:60])
        return ""

    async def json(self, what: str):
        return []

    async def dispatch(self, lua: str) -> str:
        return await self.request(lua)

    async def eval(self, lua: str) -> str:
        return await self.request(lua)

    async def monitors(self, all_: bool = False) -> list[dict]:
        outputs = json.loads(await self._swaymsg("-r", "-t", "get_outputs") or "[]")
        mons = []
        for o in outputs:
            if not o.get("active", True) and not all_:
                continue
            mode = o.get("current_mode") or {}
            rect = o.get("rect") or {}
            transform = {"normal": 0, "90": 1, "180": 2, "270": 3}.get(str(o.get("transform", "normal")), 0)
            mons.append({"name": o["name"], "x": rect.get("x", 0), "y": rect.get("y", 0),
                         "width": mode.get("width", rect.get("width", 0)),
                         "height": mode.get("height", rect.get("height", 0)),
                         "scale": o.get("scale", 1) or 1, "transform": transform,
                         "description": f'{o.get("make", "")} {o.get("model", "")}'.strip(),
                         "dpmsStatus": o.get("power", o.get("dpms", True))})
        return mons


def use_sway() -> bool:
    """True on Sway (or another compositor that speaks swaymsg) when Hyprland isn't running."""
    return bool(os.environ.get("SWAYSOCK")) and not os.environ.get("HYPRLAND_INSTANCE_SIGNATURE")


def logical_box(m: dict) -> tuple[float, float, float, float]:
    """x, y, w, h of a monitor in Hyprland's global (logical) layout coordinates."""
    w, h = m["width"], m["height"]
    if m.get("transform", 0) % 2 == 1:
        w, h = h, w
    scale = m.get("scale", 1) or 1
    return m["x"], m["y"], w / scale, h / scale


def pixel_size(m: dict) -> tuple[int, int]:
    w, h = m["width"], m["height"]
    if m.get("transform", 0) % 2 == 1:
        w, h = h, w
    return w, h
