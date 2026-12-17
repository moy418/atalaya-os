"""App icons for the viewers' app lists (Linux): freedesktop icon name -> small PNG bytes.

Looks the name up in the icon themes (user, Yaru/Adwaita/breeze, hicolor) and pixmaps, prefers a scalable SVG or
the biggest PNG, and renders it to SIZE x SIZE with rsvg-convert / magick. Results are cached for the process.
"""
from __future__ import annotations

import logging
import shutil
import subprocess
from functools import lru_cache
from pathlib import Path
from typing import Optional

log = logging.getLogger("atalaya.icons")

SIZE = 128
THEMES = ["hicolor", "Yaru", "Adwaita", "breeze", "AdwaitaLegacy"]
BASES = [Path.home() / ".local/share/icons", Path.home() / ".icons", Path("/usr/share/icons")]
PIXMAPS = [Path("/usr/share/pixmaps")]


def _size_of(p: Path) -> int:
    for part in p.parts:
        if part == "scalable":
            return 10_000
        head = part.split("x")[0].split("@")[0]
        if "x" in part and head.isdigit():
            return int(head)
    return 0


def _candidates(name: str) -> list[Path]:
    found: list[Path] = []
    for base in BASES:
        for theme in THEMES:
            root = base / theme
            if not root.is_dir():
                continue
            for ext in ("svg", "png"):
                found += [p for p in root.glob(f"*/apps/{name}.{ext}")]
                found += [p for p in root.glob(f"apps/*/{name}.{ext}")]   # breeze layout
        if found:
            break
    if not found:
        for d in PIXMAPS:
            for ext in ("svg", "png"):
                p = d / f"{name}.{ext}"
                if p.is_file():
                    found.append(p)
    return found


def _render(path: Path) -> Optional[bytes]:
    try:
        if path.suffix == ".svg" and shutil.which("rsvg-convert"):
            cmd = ["rsvg-convert", "-w", str(SIZE), "-h", str(SIZE), "-a", str(path)]
        elif shutil.which("magick"):
            cmd = ["magick", "-background", "none", str(path), "-resize", f"{SIZE}x{SIZE}", "png:-"]
        else:
            return None
        r = subprocess.run(cmd, capture_output=True, timeout=5)
        return r.stdout if r.returncode == 0 and r.stdout.startswith(b"\x89PNG") else None
    except (OSError, subprocess.TimeoutExpired):
        return None


@lru_cache(maxsize=512)
def icon_png(name: str) -> Optional[bytes]:
    """PNG bytes for an Icon= value (name or absolute path), or None."""
    name = (name or "").strip()
    if not name or "\0" in name:
        return None
    if name.startswith("/"):
        p = Path(name)
        return _render(p) if p.is_file() and p.suffix in (".svg", ".png", ".xpm") else None
    if "/" in name:
        return None
    paths = _candidates(name)
    if not paths:
        return None
    best = max(paths, key=lambda p: (_size_of(p), p.suffix == ".svg"))
    return _render(best)
