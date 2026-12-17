"""Running and installed apps for the viewers' app lists: list, focus, launch on the viewer's workspace, icons."""
from __future__ import annotations

import asyncio
import configparser
import logging
import os
import shutil
from pathlib import Path
from typing import Optional

from ... import icons
from .hypr import ADDR_RE, _lua_str
from .state import LinuxState

log = logging.getLogger("atalaya.linux")


class AppsMixin(LinuxState):
    """Part of LinuxBackend (see backend.py); uses its attributes (self.hypr, self.settings, ...)."""

    # -- apps -----------------------------------------------------------------------------------
    async def front_app(self) -> Optional[tuple[str, str]]:
        w = await self.hypr.json("activewindow")
        if not isinstance(w, dict) or not w.get("class"):
            return None
        return str(w["class"]), str(w.get("initialTitle") or w.get("title") or w["class"])

    async def is_locked(self) -> bool:
        proc = await asyncio.create_subprocess_exec(
            "pgrep", "-x", "hyprlock", stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.DEVNULL)
        return await proc.wait() == 0

    def _is_visible_client(self, c: dict) -> bool:
        pid = int(c.get("pid", 0) or 0)
        ws_name = ((c.get("workspace") or {}).get("name") or "")
        return pid > 0 and bool(c.get("mapped", True)) and not ws_name.startswith("special")

    def _friendly_app_name(self, c: dict, name_map: dict[str, str]) -> str:
        cls = str(c.get("class") or "").strip()
        if cls:
            mapped = name_map.get(cls.lower())
            if mapped:
                return mapped
            tail = cls.rsplit(".", 1)[-1] if "." in cls else cls
            if tail:
                return tail[:1].upper() + tail[1:] if tail.islower() else tail
        return str(c.get("initialTitle") or c.get("title") or "App")

    async def app_list(self) -> list[dict]:
        clients = await self.hypr.json("clients")
        target = self.plan.target if self.plan else None
        mons = {m["id"]: m["name"] for m in await self.hypr.monitors()}
        _, name_map = self._scan_desktop_entries()
        out: list[dict] = []
        for c in clients:
            if not self._is_visible_client(c):
                continue
            pid = int(c["pid"])
            name = self._friendly_app_name(c, name_map)
            title = str(c.get("title") or c.get("initialTitle") or "")
            address = str(c.get("address") or "")
            on_ws = bool(target and mons.get(c.get("monitor")) == target)
            out.append({
                "id": pid,
                "name": name,
                "title": title,
                "address": address,
                "icon": None,
                "onWorkspace": on_ws,
            })
        # One entry per process: the iPhone viewer keys its list by pid (duplicates confuse SwiftUI). Keep the
        # window the person used most recently (lowest focusHistoryID); onWorkspace if any of its windows is there.
        hist = {str(c.get("address") or ""): int(c.get("focusHistoryID", 1 << 30)) for c in clients}
        by_pid: dict[int, dict] = {}
        for a in out:
            cur = by_pid.get(a["id"])
            if cur is None:
                by_pid[a["id"]] = a
                continue
            on_ws = cur["onWorkspace"] or a["onWorkspace"]
            if hist.get(a["address"], 1 << 30) < hist.get(cur["address"], 1 << 30):
                by_pid[a["id"]] = a
            by_pid[a["id"]]["onWorkspace"] = on_ws
        result = sorted(by_pid.values(), key=lambda a: (not a["onWorkspace"], a["name"].lower(), a["title"].lower()))
        classes = {a["address"]: str(c.get("class") or "") for c in clients for a in result
                   if str(c.get("address") or "") == a["address"]}
        pngs = await asyncio.to_thread(lambda: [self._icon_for_class(classes.get(a["address"], "")) for a in result])
        for a, png in zip(result, pngs):
            a["icon"] = png
        return result

    async def _move_client_to_workspace(self, client: dict, addr: str) -> None:
        mons = {m["name"]: m for m in await self.hypr.monitors()}
        ws_mon = mons.get(self.workspace_output)
        if not ws_mon:
            return
        ws_id = (ws_mon.get("activeWorkspace") or {}).get("id")
        if client.get("monitor") != ws_mon.get("id"):
            await self.hypr.dispatch(
                f'hl.dsp.window.move({{ monitor = {_lua_str(self.workspace_output)}, window = "address:{addr}" }})')
        elif isinstance(ws_id, int) and (client.get("workspace") or {}).get("id") != ws_id:
            await self.hypr.dispatch(
                f'hl.dsp.window.move({{ workspace = "{ws_id}", window = "address:{addr}" }})')

    async def focus_app(self, pid: int, address: Optional[str] = None) -> None:
        clients = await self.hypr.json("clients")
        target_client: Optional[dict] = None
        if address and ADDR_RE.match(address):
            for c in clients:
                if str(c.get("address") or "") == address:
                    target_client = c
                    break
        if target_client is None:
            for c in clients:
                if self._is_visible_client(c) and int(c.get("pid", 0)) == int(pid):
                    target_client = c
                    break
        if target_client is None or not ADDR_RE.match(str(target_client.get("address") or "")):
            await self.hypr.dispatch(f'hl.dsp.focus({{ window = "pid:{int(pid)}" }})')
            return
        addr = str(target_client["address"])
        if self.plan and self.plan.target == self.workspace_output:
            await self._move_client_to_workspace(target_client, addr)
        await self.hypr.dispatch(f'hl.dsp.focus({{ window = "address:{addr}" }})')

    async def alt_tab(self) -> None:
        """Alt+Tab from the couch: bring back the window used just before the current one."""
        clients = [c for c in await self.hypr.json("clients")
                   if self._is_visible_client(c) and ADDR_RE.match(str(c.get("address") or ""))]
        clients.sort(key=lambda c: int(c.get("focusHistoryID", 1 << 30)))
        if len(clients) < 2:
            return
        prev = clients[1]
        await self.focus_app(int(prev["pid"]), str(prev["address"]))

    def _desktop_dirs(self) -> list[Path]:
        dirs = [Path.home() / ".local/share/applications"]
        seen = {dirs[0]}
        raw = os.environ.get("XDG_DATA_DIRS", "/usr/local/share:/usr/share")
        for d in raw.split(":"):
            if not d.strip():
                continue
            p = Path(d) / "applications"
            if p not in seen:
                seen.add(p)
                dirs.append(p)
        fallback = Path("/usr/share/applications")
        if fallback not in seen:
            dirs.append(fallback)
        return dirs

    def _scan_desktop_entries(self) -> tuple[list[dict], dict[str, str]]:
        apps: dict[str, dict] = {}
        name_map: dict[str, str] = {}
        for d in self._desktop_dirs():
            if not d.is_dir():
                continue
            for f in sorted(d.glob("*.desktop")):
                if f.name in apps:
                    continue
                cp = configparser.ConfigParser(interpolation=None, strict=False)
                try:
                    cp.read(f, encoding="utf-8")
                    e = cp["Desktop Entry"]
                except (configparser.Error, KeyError, UnicodeDecodeError):
                    continue
                if e.get("Type") != "Application" or e.get("NoDisplay") == "true" or e.get("Hidden") == "true":
                    continue
                app_name = e.get("Name", f.stem)
                icon_name = e.get("Icon", "").strip()
                apps[f.name] = {"id": f.name, "name": app_name, "icon": None, "iconName": icon_name}
                name_map.setdefault(f.stem.lower(), app_name)
                wm_class = e.get("StartupWMClass", "").strip()
                if wm_class:
                    name_map.setdefault(wm_class.lower(), app_name)
                if icon_name:
                    self._icon_by_class.setdefault(f.stem.lower(), icon_name)
                    if wm_class:
                        self._icon_by_class.setdefault(wm_class.lower(), icon_name)
        return sorted(apps.values(), key=lambda a: a["name"].lower()), name_map

    async def installed_apps(self) -> list[dict]:
        apps, _ = self._scan_desktop_entries()
        names = [a.pop("iconName", "") for a in apps]
        pngs = await asyncio.to_thread(lambda: [icons.icon_png(n) if n else None for n in names])
        for a, png in zip(apps, pngs):
            a["icon"] = png
        return apps

    def _icon_for_class(self, cls: str) -> Optional[bytes]:
        cls = (cls or "").strip()
        if not cls:
            return None
        for key in (cls.lower(), cls.rsplit(".", 1)[-1].lower()):
            name = self._icon_by_class.get(key)
            if name:
                png = icons.icon_png(name)
                if png:
                    return png
        return icons.icon_png(cls) or icons.icon_png(cls.lower())

    async def _ensure_launched_on_workspace(self, before: set[str]) -> None:
        for _ in range(27):
            await asyncio.sleep(0.15)
            if self.plan is None or self.plan.target != self.workspace_output:
                return
            try:
                clients = await self.hypr.json("clients")
            except (OSError, asyncio.TimeoutError, ValueError):
                continue
            new_clients = [c for c in clients if self._is_visible_client(c)
                           and ADDR_RE.match(str(c.get("address") or ""))
                           and str(c["address"]) not in before]
            if not new_clients:
                continue
            c = new_clients[0]
            addr = str(c["address"])
            await self._move_client_to_workspace(c, addr)
            await self.hypr.dispatch(f'hl.dsp.focus({{ window = "address:{addr}" }})')
            return

    async def launch_app(self, app_id: str) -> None:
        if "/" in app_id or not app_id.endswith(".desktop"):
            return
        if not any(a["id"] == app_id for a in await self.installed_apps()):
            return
        in_workspace = bool(self.plan and self.plan.target == self.workspace_output)
        before: set[str] = set()
        if in_workspace:
            before = {str(c["address"]) for c in await self.hypr.json("clients") if c.get("address")}
            await self.hypr.dispatch(f'hl.dsp.focus({{ monitor = {_lua_str(self.workspace_output)} }})')
            await self._move(0.5, 0.5)
        launcher = ["uwsm-app", "--", app_id] if shutil.which("uwsm-app") else ["gtk-launch", app_id[:-8]]
        await asyncio.create_subprocess_exec(*launcher, stdout=asyncio.subprocess.DEVNULL,
                                             stderr=asyncio.subprocess.DEVNULL)
        if in_workspace:
            asyncio.get_running_loop().create_task(self._ensure_launched_on_workspace(before))
