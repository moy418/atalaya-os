"""Paths and settings. Linux: ~/.config/atalaya-os, ~/.local/state/atalaya-os. Windows: %APPDATA%\\AtalayaOS."""
from __future__ import annotations

import json
import os
import socket
import sys
import uuid
from dataclasses import asdict, dataclass, field, fields
from pathlib import Path
from typing import Optional


def config_dir() -> Path:
    if sys.platform == "win32":
        return Path(os.environ.get("APPDATA", Path.home())) / "AtalayaOS"
    return Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config")) / "atalaya-os"


def state_dir() -> Path:
    if sys.platform == "win32":
        return config_dir()
    return Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local" / "state")) / "atalaya-os"


@dataclass
class Settings:
    name: Optional[str] = None          # shown on the viewer; default "<hostname> (Linux|Windows)"
    bind: str = "0.0.0.0"
    port: int = 47700                   # mirrors the main monitor
    workspace_port: int = 0 if sys.platform == "win32" else 47701   # 0 = off. Linux: virtual monitor sized to the viewer
    # What the main port gives: "auto" picks per device (TV, tablet, phone -> a virtual screen of their own size;
    # desktop -> mirror), "mirror" or "workspace" force one. Linux only; elsewhere it is always mirror.
    main_mode: str = "auto"
    trust_tailnet: bool = False         # True: your own Tailscale devices (same login) connect without a pairing code
    bonjour: bool = True
    mirror_output: Optional[str] = None  # Linux output name (e.g. "DP-3"); default: the monitor at 0,0
    max_fps: int = 60
    command_key: str = "auto"           # auto | ctrl | super | omarchy | windows (see keymap.py)
    wake_display: bool = True           # turn a sleeping (DPMS off) monitor on while a viewer watches it
    input: bool = True                  # False: log input events instead of injecting them (dry run)
    workspace_linger_s: int = 20        # keep the virtual monitor this long after the viewer leaves
    workspace_scale: float = 0          # 0 = follow the viewer's density; e.g. 1.5 shows more on a big TV
    workspace_output: str = "ATALAYA"   # Linux headless virtual output name
    borrow_workspace: bool = True       # Linux: move main monitor's active workspace to the virtual output
    # Linux: on the virtual output, one app at a time (Hyprland "monocle") instead of tiling side by side.
    # "auto" = only when the viewer's screen is narrow (under single_app_width logical px, e.g. an iPad), "on", "off".
    single_app: str = "auto"
    single_app_width: int = 1700
    touch_compact: bool = True          # with one app at a time: no gaps, borders or rounded corners
    tv_layout: str = "scrolling"        # TV: Hyprland layout on the virtual output ("scrolling" = two side by side)
    tablet_scale: float = 1.5           # tablet: 2x (its own density) left too little room on an iPad mini
    tv_scale: float = 2.0               # TV: bigger text than the 1.75 it used before ("Tamaño" still overrides)
    # iPad/iPhone: the bar on the virtual output is zoomed and trimmed to these widgets' complement, so it is big
    # enough to touch (Omarchy only, and only with a bar that reads screen-zoom.json). The desk monitors keep theirs.
    touch_bar_zoom: float = 1.4
    touch_bar_hide: list = field(default_factory=lambda: [
        "omarchy.elsewhen", "omarchy.weather", "omarchy.system-update", "omarchy.tray",
        "omarchy.keyboard-layout", "omarchy.tailscale", "omarchy.agents", "omarchy.bluetooth",
        "omarchy.monitor"])

    @classmethod
    def load(cls, path: Optional[Path] = None) -> "Settings":
        path = path or config_dir() / "config.json"
        s = cls()
        if path.exists():
            data = json.loads(path.read_text("utf-8"))
            known = {f.name for f in fields(cls)}
            for k, v in data.items():
                if k in known:
                    setattr(s, k, v)
        return s

    def save_default(self, path: Optional[Path] = None) -> Path:
        path = path or config_dir() / "config.json"
        if not path.exists():
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(json.dumps(asdict(self), indent=2) + "\n", "utf-8")
        return path

    def display_name(self) -> str:
        if self.name:
            return self.name
        os_name = "Windows" if sys.platform == "win32" else "Linux"
        return f"{socket.gethostname().split('.')[0]} ({os_name})"


def host_id() -> str:
    path = config_dir() / "host-id"
    if path.exists():
        value = path.read_text().strip()
        if value:
            return value
    value = str(uuid.uuid4()).upper()
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(value + "\n")
    return value
