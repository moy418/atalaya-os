"""Stream planning and the ATALAYA virtual output: create it sized to the viewer, set its scale, lend it the
main monitor's workspace and give it back, and remove it after the viewer leaves."""
from __future__ import annotations

import asyncio
import logging
import re
from typing import Optional

from ..base import StreamPlan, fit_size
from .hypr import WORKSPACE_OUTPUT, _lua_str, clean_scale, logical_box, pixel_size
from .state import LinuxState

ADDR_RE = re.compile(r"^0x[0-9a-fA-F]{1,16}$")
log = logging.getLogger("atalaya.linux")


TV_MIN_LOGICAL_WIDTH = 1536


def tv_scale_for(pixel_width: int, tv_scale: float) -> float:
    """Scale for a TV viewer: `tv_scale` (2.0) is right for a 4K screen (1920 logical px), but on a 1080p
    screen it leaves only 960x540 logical px and everything looks gigantic. Never go below ~1536 logical px
    wide: 1080p gets 1.25, 4K keeps 2.0. The viewer's "Tamaño" control still wins."""
    if not tv_scale or pixel_width <= 0:
        return tv_scale
    return max(1.0, min(tv_scale, pixel_width / TV_MIN_LOGICAL_WIDTH))


class WorkspaceMixin(LinuxState):
    """Part of LinuxBackend (see backend.py); uses its attributes (self.hypr, self.settings, ...)."""

    # -- stream planning ------------------------------------------------------------------------
    async def _mirror_monitor(self) -> dict:
        excluded = {self.workspace_output, WORKSPACE_OUTPUT}
        monitors = [m for m in await self.hypr.monitors() if m["name"] not in excluded]
        if not monitors:
            raise RuntimeError("no monitors")
        want = self.settings.mirror_output
        if want:
            for m in monitors:
                if m["name"] == want or want in (m.get("description") or ""):
                    return m
            log.warning("mirror_output %r not found, using the main monitor", want)
        at_origin = [m for m in monitors if m["x"] == 0 and m["y"] == 0]
        return (at_origin or sorted(monitors, key=lambda m: m["width"] * m["height"], reverse=True))[0]

    async def plan_stream(self, viewer_width: int, viewer_height: int, density: float, fps: int,
                          workspace: bool) -> StreamPlan:
        if workspace:
            if self._workspace_removal:
                self._workspace_removal.cancel()
                self._workspace_removal = None
            m = await self._ensure_workspace(viewer_width, viewer_height, density, fps)
        else:
            m = await self._mirror_monitor()
            if not m.get("dpmsStatus", True) and self.settings.wake_display:
                log.info("waking %s (DPMS off) for the viewer", m["name"])
                await self.hypr.dispatch(f'hl.dsp.dpms({{ action = "on", monitor = {_lua_str(m["name"])} }})')
                self._woke = m["name"]
                await asyncio.sleep(0.5)
        await self._tune_keyboard_repeat()     # again per viewer: a Hyprland config reload resets device rules
        self.box = logical_box(m)
        if workspace:
            self._start_single_app()
        sw, sh = pixel_size(m)
        w, h = fit_size(sw, sh, viewer_width or sw, viewer_height or sh)
        out_fps = max(10, min(fps, int(round(m.get("refreshRate", 60))) or 60))
        scale = float(m.get("scale", 1.0)) if workspace else None
        plan = StreamPlan(m["name"], sw, sh, w, h, out_fps, scale=scale)
        log.info("stream plan: %s %dx%d -> %dx%d @ %d fps (viewer %dx%d)", plan.target, sw, sh, w, h, out_fps,
                 viewer_width, viewer_height)
        return plan

    async def _ensure_workspace(self, vw: int, vh: int, density: float, fps: int) -> dict:
        vw, vh = min(vw, 4096) & ~1, min(vh, 4096) & ~1
        # Per device: a TV is read from the couch, so its 3x density would make apps huge; phones and tablets
        # keep their own density (what their OS uses); a tablet gets 1.5 for more room. The viewer's "Tamaño" (override) wins over all.
        kind_default = {"tv": tv_scale_for(vw, self.settings.tv_scale),
                        "tablet": getattr(self.settings, "tablet_scale", 0) or None}.get(self.viewer_kind)
        want = self._scale_override or self.settings.workspace_scale or kind_default or density or 2.0
        scale = clean_scale(vw, vh, min(max(want, 1.0), 3.0))
        out = self.workspace_output
        mons = {m["name"]: m for m in await self.hypr.monitors()}
        if out not in mons:
            await self.hypr.request(f"output create headless {out}")
            self._workspace_created = True
            log.info("created virtual output %s", out)
        await self.hypr.eval(f'hl.monitor({{ output = {_lua_str(out)}, mode = "{vw}x{vh}@{fps}", '
                             f'position = "auto", scale = {scale:g} }})')
        m: Optional[dict] = None
        for _ in range(40):
            mons = {m["name"]: m for m in await self.hypr.monitors()}
            m = mons.get(out)
            if m and (m["width"], m["height"]) == (vw, vh):
                await self._borrow_workspace()
                return m
            await asyncio.sleep(0.05)
        if m is None:
            raise RuntimeError("the virtual output did not appear")
        log.warning("virtual output is %dx%d, asked for %dx%d", m["width"], m["height"], vw, vh)
        return m

    def reset_workspace_scale(self) -> None:
        self._scale_override = None

    async def set_workspace_scale(self, scale: float) -> Optional[float]:
        if self.plan is None or self.plan.target != self.workspace_output:
            return None
        vw, vh = self.plan.source_width, self.plan.source_height
        applied = clean_scale(vw, vh, min(max(float(scale), 1.0), 3.0))
        self._scale_override = applied
        out = self.workspace_output
        await self.hypr.eval(f'hl.monitor({{ output = {_lua_str(out)}, mode = "{vw}x{vh}@{self.plan.fps}", '
                             f'position = "auto", scale = {applied:g} }})')
        m: Optional[dict] = None
        for _ in range(20):
            mons = {mon["name"]: mon for mon in await self.hypr.monitors()}
            cand = mons.get(out)
            if cand is not None:
                m = cand
                if abs(float(cand.get("scale", 0.0)) - applied) < 0.02:
                    break
            await asyncio.sleep(0.05)
        if m is not None:
            self.box = logical_box(m)
            actual = float(m.get("scale", applied))
        else:
            self.box = (self.box[0], self.box[1], vw / applied, vh / applied)
            actual = applied
        self.plan.scale = actual
        self._start_single_app()
        self.request_keyframe()
        log.info("workspace %s scale -> %.4g (logical box %s)", out, actual, self.box)
        return actual

    async def _borrow_workspace(self) -> None:
        """Bring what the main monitor shows to the virtual output, so the viewer doesn't start on an empty desk.

        The main monitor (often an OLED) may be switched off while someone uses the PC from the couch; its
        windows come to the viewer and go back when the viewer leaves."""
        if self._borrowed or not self.settings.borrow_workspace:
            return
        try:
            main = await self._mirror_monitor()
            ws = main.get("activeWorkspace") or {}
            wid = ws.get("id")
            if not isinstance(wid, int) or wid <= 0:
                return
            out = self.workspace_output
            await self.hypr.dispatch(f'hl.dsp.workspace.move({{ workspace = "{wid}", monitor = {_lua_str(out)} }})')
            await self.hypr.dispatch(f'hl.dsp.focus({{ monitor = {_lua_str(out)} }})')
            self._borrowed = (wid, main["name"])
            log.info("moved workspace %s from %s to %s", wid, main["name"], out)
        except (OSError, asyncio.TimeoutError, RuntimeError, KeyError) as e:
            log.warning("could not bring a workspace to the viewer: %s", e)

    async def _return_workspace(self) -> None:
        borrowed, self._borrowed = self._borrowed, None
        if not borrowed:
            return
        wid, home = borrowed
        try:
            if home in {m["name"] for m in await self.hypr.monitors()}:
                await self.hypr.dispatch(f'hl.dsp.workspace.move({{ workspace = "{wid}", monitor = {_lua_str(home)} }})')
                log.info("returned workspace %s to %s", wid, home)
        except (OSError, asyncio.TimeoutError, RuntimeError) as e:
            log.warning("could not return workspace %s: %s", wid, e)

    async def _evacuate_windows(self) -> None:
        """Whatever is still on the virtual output when it goes away (apps opened from the couch, on workspaces other
        than the lent one) comes back to a real monitor, so nothing stays on a screen nobody is looking at."""
        out = self.workspace_output
        try:
            mons = await self.hypr.monitors()
            real = [m for m in mons if m["name"] != out]
            ids = {m["name"]: m["id"] for m in mons}
            if not real or out not in ids:
                return
            home = next((m for m in real if m.get("x") == 0 and m.get("y") == 0), None) \
                or max(real, key=lambda m: m["width"] * m["height"])
            moved = 0
            clients = await self.hypr.json("clients")
            for c in clients if isinstance(clients, list) else []:
                ws = str((c.get("workspace") or {}).get("name", ""))
                if c.get("monitor") != ids[out] or not c.get("mapped", True) or ws.startswith("special:"):
                    continue
                addr = str(c.get("address", ""))
                if ADDR_RE.match(addr):
                    await self.hypr.dispatch(
                        f'hl.dsp.window.move({{ monitor = {_lua_str(home["name"])}, window = "address:{addr}" }})')
                    moved += 1
            if moved:
                log.info("moved %d window(s) from %s back to %s", moved, out, home["name"])
        except (OSError, asyncio.TimeoutError, RuntimeError, KeyError) as e:
            log.warning("could not bring windows back from %s: %s", out, e)

    async def _remove_workspace(self) -> None:
        self._workspace_removal = None
        out = self.workspace_output
        if self.plan and self.plan.target == out and self.capture:
            return       # a viewer came back
        await self._stop_single_app()
        await self._return_workspace()
        await self._evacuate_windows()
        if self.pointer and self.pointer.output == out:
            await self.pointer.stop()
            self.pointer = None
        await self.hypr.request(f"output remove {out}")
        self._workspace_created = False
        log.info("removed virtual output %s", out)
