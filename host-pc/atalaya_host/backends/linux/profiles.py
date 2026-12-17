"""Per-device behaviour on the virtual output (iPad/iPhone: one app at a time, compact, big bar; TV: two side by
side), applied with Hyprland workspace rules and undone when the viewer leaves."""
from __future__ import annotations

import asyncio
import logging
import re
from typing import Collection

from .hypr import _lua_str
from .omarchy import set_screen_zoom
from .state import LinuxState

log = logging.getLogger("atalaya.linux")


class DeviceProfileMixin(LinuxState):
    """Part of LinuxBackend (see backend.py); uses its attributes (self.hypr, self.settings, ...)."""

    # -- one app at a time on a small screen -----------------------------------------------------
    def _device_profile(self) -> dict:
        """How Hyprland should behave on the virtual output for this viewer (workspace-rule fields)."""
        kind = self.viewer_kind or ""
        mode = (self.settings.single_app or "auto").lower()
        narrow = self.box[2] < self.settings.single_app_width
        single = mode in ("on", "true", "yes") or (mode == "auto" and (narrow or kind in ("phone", "tablet")))
        if mode in ("off", "false", "no"):
            single = False
        prof: dict[str, object]
        if single:
            # Small touch screen: one app fills the space, no gaps, borders or rounded corners to waste it.
            prof = {"layout": "monocle"}
            if self.settings.touch_compact:
                prof.update({"gaps_in": 0, "gaps_out": 0, "no_border": True, "no_rounding": True})
            return prof
        if kind == "tv" and self.settings.tv_layout:
            return {"layout": self.settings.tv_layout}      # "scrolling": at most two apps side by side
        return {}

    def _start_single_app(self) -> None:
        if self._single_task and not self._single_task.done():
            return
        self._single_task = asyncio.get_running_loop().create_task(self._single_app_loop())

    @staticmethod
    def _lua_value(v) -> str:
        if isinstance(v, bool):
            return "true" if v else "false"
        if isinstance(v, (int, float)):
            return f"{v:g}"
        return _lua_str(str(v))

    async def _workspace_rule(self, wid: int, fields: dict) -> None:
        body = ", ".join(f"{k} = {self._lua_value(v)}" for k, v in fields.items())
        await self.hypr.eval(f'hl.workspace_rule({{ workspace = "{wid}", {body} }})')

    async def _global_defaults(self) -> dict:
        if self._default_layout is None:
            vals = {}
            for opt in ("general:layout", "general:gaps_in", "general:gaps_out"):
                try:
                    out = await self.hypr.request(f"getoption {opt}")
                    line = out.splitlines()[0] if out else ""
                    vals[opt] = line.split(":", 1)[1].strip() if ":" in line else ""
                except (OSError, asyncio.TimeoutError, RuntimeError):
                    vals[opt] = ""
            def first_int(v: str, d: int) -> int:
                nums = re.findall(r"-?\d+", v)
                return int(nums[0]) if nums else d
            self._default_layout = vals["general:layout"] or "dwindle"
            self._default_gaps = (first_int(vals["general:gaps_in"], 5), first_int(vals["general:gaps_out"], 10))
        return {"gaps_in": self._default_gaps[0], "gaps_out": self._default_gaps[1],
                "no_border": False, "no_rounding": False}

    async def _restore_layouts(self, keep: Collection[int] = ()) -> None:
        defaults = await self._global_defaults()
        for wid in [w for w in self._single if w not in keep]:
            own, applied = self._single.pop(wid)
            fields = {"layout": own or self._default_layout}
            fields.update({k: v for k, v in defaults.items() if k in applied})
            try:
                await self._workspace_rule(wid, fields)
            except (OSError, asyncio.TimeoutError, RuntimeError):
                pass

    async def _single_app_loop(self) -> None:
        """Workspaces on the virtual output follow the viewer's device profile (iPad/iPhone: one app at a time,
        compact; TV: two side by side). A workspace that leaves the output, or all of them when the viewer
        goes, gets its own layout and the desktop's gaps back, so the real monitors stay as the owner set them."""
        out = self.workspace_output
        try:
            while True:
                on_out: set[int] = set()
                prof = self._device_profile()
                if prof.get("layout") == "monocle" and self.viewer_kind in ("phone", "tablet") \
                        and self.settings.touch_bar_zoom > 1:
                    set_screen_zoom(out, {"zoom": self.settings.touch_bar_zoom,
                                          "hide": list(self.settings.touch_bar_hide or [])})
                else:
                    set_screen_zoom(out, None)
                if prof:
                    for w in await self.hypr.json("workspaces"):
                        wid = w.get("id")
                        if w.get("monitor") != out or not isinstance(wid, int) or wid <= 0:
                            continue
                        on_out.add(wid)
                        if wid not in self._single or self._single[wid][1] != frozenset(prof):
                            own = self._single[wid][0] if wid in self._single else w.get("tiledLayout")
                            self._single[wid] = (own if own != "monocle" else "", frozenset(prof))
                            await self._workspace_rule(wid, prof)
                            log.info("workspace %s on %s: %s (was %s)", wid, out, prof, own)
                        elif w.get("tiledLayout") != prof.get("layout", w.get("tiledLayout")):
                            await self._workspace_rule(wid, prof)
                await self._restore_layouts(keep=on_out)
                await asyncio.sleep(1.0)
        except asyncio.CancelledError:
            raise
        except Exception as e:  # never let this take the stream down
            log.warning("device layout stopped: %s", e)

    async def _stop_single_app(self) -> None:
        task, self._single_task = self._single_task, None
        if task:
            task.cancel()
            try:
                await task
            except (asyncio.CancelledError, Exception):
                pass
        await self._restore_layouts()
        set_screen_zoom(self.workspace_output, None)
