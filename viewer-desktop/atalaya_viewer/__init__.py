"""Atalaya desktop viewer: see and control another computer from Windows, Linux or a Mac."""
import os
os.environ.setdefault("PYGAME_HIDE_SUPPORT_PROMPT", "1")
os.environ.setdefault("SDL_VIDEO_X11_WMCLASS", "atalaya-viewer")  # matches the menu entry
os.environ.setdefault("SDL_VIDEO_WAYLAND_WMCLASS", "atalaya-viewer")
import sys
from pathlib import Path

__version__ = "0.1.0-beta"

try:  # the protocol code lives with the Linux/Windows host; share it instead of copying it
    import atalaya_host  # noqa: F401
except ImportError:
    sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "host-pc"))
