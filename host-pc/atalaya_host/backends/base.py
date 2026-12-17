"""What the platform-independent host needs from an OS backend."""
from __future__ import annotations

from dataclasses import dataclass
from typing import Callable, Optional

from ..audio import AudioPacket
from ..protocol import InputEvent
from ..video import VideoPacket

PacketSink = Callable[[VideoPacket], None]
AudioSink = Callable[[AudioPacket], None]


@dataclass
class StreamPlan:
    """What the host will stream for one viewer."""
    target: str          # output / display identifier
    source_width: int    # pixels of the captured display
    source_height: int
    width: int           # encoded size (even)
    height: int
    fps: int
    scale: Optional[float] = None


def fit_size(src_w: int, src_h: int, max_w: int, max_h: int, limit: int = 4096) -> tuple[int, int]:
    """Largest even size with the source's aspect ratio that fits max_w x max_h (never upscales)."""
    if src_w <= 0 or src_h <= 0:
        return 1920, 1080
    max_w = max(64, min(max_w, limit))
    max_h = max(64, min(max_h, limit))
    scale = min(max_w / src_w, max_h / src_h, 1.0)
    w = int(round(src_w * scale)) & ~1
    h = int(round(src_h * scale)) & ~1
    return max(w, 64), max(h, 64)


def bitrate_for(width: int, height: int, fps: int) -> int:
    """Same curve as the Mac host (ScreenStreamer.swift)."""
    return min(60_000_000, max(8_000_000, int(width * height * fps * 0.07)))


class Backend:
    """Override what the platform supports. All coroutine methods run on the host's event loop."""

    viewer_kind: str = "phone"   # "phone" | "tablet" | "tv" | "desktop": set by the host per viewer

    name = "base"

    def host_name(self) -> str:
        raise NotImplementedError

    async def start(self) -> None:
        """Called once when the host starts."""

    async def shutdown(self) -> None:
        """Called once when the host stops."""

    # -- video --------------------------------------------------------------------------------
    async def plan_stream(self, viewer_width: int, viewer_height: int, density: float, fps: int,
                          workspace: bool) -> StreamPlan:
        raise NotImplementedError

    async def start_stream(self, plan: StreamPlan, sink: PacketSink) -> None:
        raise NotImplementedError

    def request_keyframe(self) -> None:
        raise NotImplementedError

    async def stop_stream(self) -> None:
        raise NotImplementedError

    async def viewer_gone(self) -> None:
        """No viewer is connected any more (release keys, tear down virtual displays later)."""

    # -- audio (optional) ---------------------------------------------------------------------
    def supports_audio(self) -> bool:
        return False

    async def start_audio(self, sink: AudioSink) -> None:
        pass

    async def stop_audio(self) -> None:
        pass

    # -- input --------------------------------------------------------------------------------
    async def handle_input(self, event: InputEvent) -> None:
        raise NotImplementedError

    # -- clipboard ----------------------------------------------------------------------------
    async def get_clipboard(self) -> str:
        return ""

    async def set_clipboard(self, text: str) -> None:
        pass

    # -- pairing UI ---------------------------------------------------------------------------
    def show_pairing_code(self, code: str, device: str) -> None:
        pass

    def hide_pairing_code(self) -> None:
        pass

    # -- apps & workspace scale (optional) ----------------------------------------------------
    async def app_list(self) -> list[dict]:
        return []

    async def focus_app(self, pid: int, address: Optional[str] = None) -> None:
        pass

    async def installed_apps(self) -> list[dict]:
        return []

    async def launch_app(self, app_id: str) -> None:
        pass

    async def system_action(self, action: str) -> None:
        """Window-manager action from a viewer gesture (protocol.SYSTEM_ACTIONS). Default: unsupported."""
        return None

    async def set_workspace_scale(self, scale: float) -> Optional[float]:
        return None

    def reset_workspace_scale(self) -> None:
        pass

    async def front_app(self) -> Optional[tuple[str, str]]:
        """(bundle-like id, name) of the focused app."""
        return None

    async def is_locked(self) -> bool:
        """True while the lock screen covers the desktop (the viewer sees only the lock screen)."""
        return False
