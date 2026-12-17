"""The state LinuxBackend's parts share (workspace, profiles, input, apps), declared once for the type checker.

Each part is a mixin that reads and writes these attributes on the one LinuxBackend object; backend.py sets
them in __init__. The methods under TYPE_CHECKING are implemented by another part."""
from __future__ import annotations

import asyncio
from typing import TYPE_CHECKING, Optional

from ...config import Settings
from ..base import StreamPlan
from .hypr import Hypr
from .processes import CaptureProcess, PointerProcess
from .uinput import UInputKeyboard


class LinuxState:
    settings: Settings
    hypr: Hypr
    plan: Optional[StreamPlan]
    box: tuple[float, float, float, float]       # streamed output, global logical coordinates
    workspace_output: str
    viewer_kind: str                              # "phone" | "tablet" | "tv" | "desktop" (base.Backend)
    capture: Optional[CaptureProcess]
    pointer: Optional[PointerProcess]
    keyboard: Optional[UInputKeyboard]
    command_mode: str
    guard_class: Optional[str]
    # workspace.py
    _scale_override: Optional[float]
    _workspace_removal: Optional[asyncio.TimerHandle]
    _workspace_created: bool
    _borrowed: Optional[tuple[int, str]]          # workspace lent to the virtual output, and its home monitor
    _woke: Optional[str]
    # profiles.py
    _single: dict[int, tuple]                     # workspace -> (its own layout, profile fields applied)
    _single_task: Optional[asyncio.Task]
    _default_layout: Optional[str]
    _default_gaps: tuple[int, int]
    # input.py
    _mod_refs: dict[int, int]
    _pressed: dict[int, tuple[int, tuple[int, ...]]]
    # apps.py
    _icon_by_class: dict[str, str]

    if TYPE_CHECKING:
        def request_keyframe(self) -> None: ...
        async def _tune_keyboard_repeat(self) -> None: ...
        async def _move(self, nx: float, ny: float) -> None: ...
        def _start_single_app(self) -> None: ...
        async def _stop_single_app(self) -> None: ...
