"""Windows backend (UNTESTED on real Windows: written on the Linux side of the dual boot, statically checked).

Video: ffmpeg `ddagrab` (Desktop Duplication, GPU frames) -> optional `scale_d3d11` -> `h264_nvenc` -> FLV on
       stdout, parsed by video.FlvH264Demuxer. Keyframes come every 2 s (ffmpeg's CLI cannot force one on
       demand), so a keyframe request waits at most that long.
Input: SendInput (absolute mouse over the virtual desktop, wheel, VK keys with scan codes, Unicode text).
Clipboard: Win32 clipboard via ctypes. Pairing code: a toast notification + %APPDATA%\\AtalayaOS\\pairing-code.txt.
"""
from __future__ import annotations

import asyncio
import logging
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Optional

from .. import keymap
from ..config import Settings
from ..protocol import InputEvent
from ..video import FlvH264Demuxer
from .base import Backend, PacketSink, StreamPlan, bitrate_for, fit_size

log = logging.getLogger("atalaya.windows")

if sys.platform == "win32":
    import ctypes
    from ctypes import wintypes
else:   # keeps the module importable (and testable) on Linux
    ctypes = None  # type: ignore[assignment]
    wintypes = None  # type: ignore[assignment]

INPUT_MOUSE, INPUT_KEYBOARD = 0, 1
MOUSEEVENTF_MOVE, MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP = 0x0001, 0x0002, 0x0004
MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP, MOUSEEVENTF_MIDDLEDOWN, MOUSEEVENTF_MIDDLEUP = 0x0008, 0x0010, 0x0020, 0x0040
MOUSEEVENTF_WHEEL, MOUSEEVENTF_HWHEEL = 0x0800, 0x1000
MOUSEEVENTF_VIRTUALDESK, MOUSEEVENTF_ABSOLUTE = 0x4000, 0x8000
KEYEVENTF_EXTENDEDKEY, KEYEVENTF_KEYUP, KEYEVENTF_UNICODE, KEYEVENTF_SCANCODE = 0x1, 0x2, 0x4, 0x8
SM_XVIRTUALSCREEN, SM_YVIRTUALSCREEN, SM_CXVIRTUALSCREEN, SM_CYVIRTUALSCREEN = 76, 77, 78, 79
SM_CXSCREEN, SM_CYSCREEN = 0, 1
CF_UNICODETEXT, GMEM_MOVEABLE = 13, 0x0002
WHEEL_DELTA = 120
PIXELS_PER_NOTCH = 40.0
CREATE_NO_WINDOW = 0x08000000

BUTTON_FLAGS = {"left": (MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP),
                "right": (MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP),
                "middle": (MOUSEEVENTF_MIDDLEDOWN, MOUSEEVENTF_MIDDLEUP)}
MODIFIER_VK = {"ctrl": keymap.VK_LCONTROL, "shift": keymap.VK_LSHIFT, "alt": keymap.VK_LMENU, "super": keymap.VK_LWIN}

# "Opened dxgi output 0 with dimensions 2560x1440 (2560x1440) at offset 0,0"  (ffmpeg -loglevel verbose)
DDAGRAB_RE = re.compile(r"dxgi output (\d+) with dimensions (\d+)x(\d+).*?offset (-?\d+),\s*(-?\d+)")


def ffmpeg_path() -> str:
    candidates = [os.environ.get("ATALAYA_FFMPEG", ""),
                  str(Path(__file__).resolve().parents[2] / "ffmpeg" / "bin" / "ffmpeg.exe"),
                  shutil.which("ffmpeg") or ""]
    for c in candidates:
        if c and Path(c).exists():
            return c
    raise RuntimeError("ffmpeg.exe not found (run windows/install.ps1)")


def capture_command(ffmpeg: str, output_idx: int, plan: StreamPlan, gpu_scale: bool) -> list[str]:
    """ffmpeg command line for one stream (pure function, unit tested on Linux)."""
    bitrate = bitrate_for(plan.width, plan.height, plan.fps)
    src = f"ddagrab=output_idx={output_idx}:framerate={plan.fps}:draw_mouse=1"
    if gpu_scale and (plan.width, plan.height) != (plan.source_width, plan.source_height):
        src += f",scale_d3d11=width={plan.width}:height={plan.height}"
    return [ffmpeg, "-hide_banner", "-loglevel", "verbose", "-nostdin",
            "-f", "lavfi", "-i", src,
            "-c:v", "h264_nvenc", "-preset", "p2", "-tune", "ull", "-zerolatency", "1", "-delay", "0",
            "-rc", "vbr", "-b:v", str(bitrate), "-maxrate", str(bitrate * 3 // 2), "-bufsize", str(bitrate // 4),
            "-bf", "0", "-g", str(plan.fps * 2), "-forced-idr", "1", "-profile:v", "high",
            "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709",
            "-flush_packets", "1", "-fflags", "nobuffer", "-f", "flv", "-"]


class WindowsBackend(Backend):
    name = "windows"

    def __init__(self, settings: Settings):
        self.settings = settings
        self.proc: Optional[asyncio.subprocess.Process] = None
        self._reader: Optional[asyncio.Task] = None
        self._stderr: Optional[asyncio.Task] = None
        self.plan: Optional[StreamPlan] = None
        self.desktop_rect = (0, 0, 1920, 1080)     # x, y, w, h of the captured output on the virtual desktop
        self._gpu_scale: Optional[bool] = None
        self._mod_refs: dict[int, int] = {}
        self._pressed: dict[int, tuple[int, tuple[int, ...]]] = {}
        self._wheel_rest = [0.0, 0.0]
        self.command_mode = "windows" if settings.command_key == "auto" else settings.command_key
        self.output_idx = int(settings.mirror_output or 0) if str(settings.mirror_output or "0").isdigit() else 0

    def host_name(self) -> str:
        return self.settings.display_name()

    async def start(self) -> None:
        if ctypes is None:
            raise RuntimeError("the Windows backend only runs on Windows")
        try:   # physical pixels everywhere, whatever the display scaling
            ctypes.windll.user32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
        except (AttributeError, OSError):
            ctypes.windll.user32.SetProcessDPIAware()
        _setup_win32_prototypes()
        u = ctypes.windll.user32
        self.desktop_rect = (0, 0, u.GetSystemMetrics(SM_CXSCREEN), u.GetSystemMetrics(SM_CYSCREEN))
        ffmpeg_path()

    async def _supports_gpu_scale(self) -> bool:
        if self._gpu_scale is None:
            proc = await asyncio.create_subprocess_exec(ffmpeg_path(), "-hide_banner", "-filters",
                                                        stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL,
                                                        creationflags=CREATE_NO_WINDOW)
            out, _ = await proc.communicate()
            self._gpu_scale = b"scale_d3d11" in out
            log.info("ffmpeg scale_d3d11: %s", self._gpu_scale)
        return self._gpu_scale

    # -- video --------------------------------------------------------------------------------
    async def plan_stream(self, viewer_width: int, viewer_height: int, density: float, fps: int,
                          workspace: bool) -> StreamPlan:
        if workspace:
            log.info("virtual monitors are not supported on Windows: mirroring instead")
        _, _, sw, sh = self.desktop_rect
        if await self._supports_gpu_scale():
            w, h = fit_size(sw, sh, viewer_width or sw, viewer_height or sh)
        else:
            w, h = sw & ~1, sh & ~1       # no GPU scaler: send full size, the viewer scales it
        return StreamPlan(str(self.output_idx), sw, sh, w, h, fps)

    async def start_stream(self, plan: StreamPlan, sink: PacketSink) -> None:
        await self.stop_stream()
        self.plan = plan
        cmd = capture_command(ffmpeg_path(), self.output_idx, plan, bool(self._gpu_scale))
        log.info("starting: %s", " ".join(cmd))
        self.proc = await asyncio.create_subprocess_exec(*cmd, stdout=asyncio.subprocess.PIPE,
                                                         stderr=asyncio.subprocess.PIPE, creationflags=CREATE_NO_WINDOW)
        loop = asyncio.get_running_loop()
        self._reader = loop.create_task(self._read(self.proc, sink))
        self._stderr = loop.create_task(self._log(self.proc))

    async def _read(self, proc: asyncio.subprocess.Process, sink: PacketSink) -> None:
        assert proc.stdout
        demux = FlvH264Demuxer()
        while True:
            data = await proc.stdout.read(256 * 1024)
            if not data:
                break
            for packet in demux.feed(data):
                sink(packet)
        log.info("ffmpeg exited with %s", await proc.wait())

    async def _log(self, proc: asyncio.subprocess.Process) -> None:
        assert proc.stderr
        async for raw in proc.stderr:
            line = raw.decode(errors="replace").rstrip()
            m = DDAGRAB_RE.search(line)
            if m:
                _, w, h, x, y = map(int, m.groups())
                self.desktop_rect = (x, y, w, h)
                log.info("captured output at %d,%d size %dx%d", x, y, w, h)
            elif "error" in line.lower() or "warning" in line.lower():
                log.info("ffmpeg: %s", line)

    def request_keyframe(self) -> None:
        log.debug("keyframe request: the next periodic keyframe comes within 2 s")

    async def stop_stream(self) -> None:
        proc, self.proc = self.proc, None
        if proc and proc.returncode is None:
            proc.kill()
            await proc.wait()
        for t in (self._reader, self._stderr):
            if t:
                t.cancel()

    async def viewer_gone(self) -> None:
        self.plan = None
        for vk, _mods in list(self._pressed.values()):
            self._key_vk(vk, False)
        for vk in list(self._mod_refs):
            self._key_vk(vk, False)
        self._pressed.clear()
        self._mod_refs.clear()

    # -- input ----------------------------------------------------------------------------------
    def _send(self, *inputs) -> None:
        arr = (_INPUT * len(inputs))(*inputs)
        ctypes.windll.user32.SendInput(len(inputs), arr, ctypes.sizeof(_INPUT))

    def _mouse(self, flags: int, dx: int = 0, dy: int = 0, data: int = 0):
        inp = _INPUT(type=INPUT_MOUSE)
        inp.mi = _MOUSEINPUT(dx, dy, data & 0xFFFFFFFF, flags, 0, None)
        return inp

    def _abs(self, nx: float, ny: float) -> tuple[int, int]:
        """Normalized point on the captured output -> 0..65535 over the virtual desktop."""
        u = ctypes.windll.user32
        vx, vy = u.GetSystemMetrics(SM_XVIRTUALSCREEN), u.GetSystemMetrics(SM_YVIRTUALSCREEN)
        vw, vh = u.GetSystemMetrics(SM_CXVIRTUALSCREEN), u.GetSystemMetrics(SM_CYVIRTUALSCREEN)
        x, y, w, h = self.desktop_rect
        px = x + min(max(nx, 0.0), 1.0) * (w - 1)
        py = y + min(max(ny, 0.0), 1.0) * (h - 1)
        return int((px - vx) * 65535 / max(vw - 1, 1)), int((py - vy) * 65535 / max(vh - 1, 1))

    def _move(self, nx: float, ny: float) -> None:
        ax, ay = self._abs(nx, ny)
        self._send(self._mouse(MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK, ax, ay))

    async def handle_input(self, e: InputEvent) -> None:
        if e.kind == "pointerMove":
            self._move(e.x, e.y)
        elif e.kind == "pointerButton":
            self._move(e.x, e.y)
            down, up = BUTTON_FLAGS.get(e.button, BUTTON_FLAGS["left"])
            self._send(self._mouse(down if e.down else up))
        elif e.kind == "tap":
            self._move(e.x, e.y)
            down, up = BUTTON_FLAGS.get(e.button, BUTTON_FLAGS["left"])
            await asyncio.sleep(0.012)
            self._send(self._mouse(down))
            await asyncio.sleep(0.01)
            self._send(self._mouse(up))
        elif e.kind == "scroll":
            self._move(e.x, e.y)
            _, _, w, h = self.desktop_rect
            for axis, pixels, flag, sign in ((1, e.dy * h, MOUSEEVENTF_WHEEL, -1), (0, e.dx * w, MOUSEEVENTF_HWHEEL, 1)):
                self._wheel_rest[axis] += pixels * WHEEL_DELTA / PIXELS_PER_NOTCH
                amount = int(self._wheel_rest[axis])
                if amount:
                    self._wheel_rest[axis] -= amount
                    self._send(self._mouse(flag, data=sign * amount))
        elif e.kind == "key":
            self._key(e.code, e.down, e.modifiers)
        elif e.kind == "text":
            self._text(e.text)

    def _key_vk(self, vk: int, down: bool) -> None:
        scan = ctypes.windll.user32.MapVirtualKeyW(vk, 0)
        flags = (0 if down else KEYEVENTF_KEYUP) | (KEYEVENTF_EXTENDEDKEY if vk in keymap.VK_EXTENDED else 0)
        inp = _INPUT(type=INPUT_KEYBOARD)
        inp.ki = _KEYBDINPUT(vk, scan, flags, 0, None)
        self._send(inp)

    def _key(self, mac_code: int, down: bool, modifiers: int) -> None:
        if down:
            chord = keymap.translate(mac_code, modifiers, self.command_mode)
            vk = keymap.MAC_TO_VK.get(chord.key)
            if vk is None:
                return
            if mac_code in self._pressed:
                self._key(mac_code, False, modifiers)
            mods = tuple(MODIFIER_VK[m] for m in sorted(chord.mods))
            for m in mods:
                n = self._mod_refs.get(m, 0)
                if n == 0:
                    self._key_vk(m, True)
                self._mod_refs[m] = n + 1
            self._key_vk(vk, True)
            self._pressed[mac_code] = (vk, mods)
        else:
            pressed = self._pressed.pop(mac_code, None)
            if not pressed:
                return
            vk, mods = pressed
            self._key_vk(vk, False)
            for m in reversed(mods):
                n = self._mod_refs.get(m, 0)
                if n <= 1:
                    self._mod_refs.pop(m, None)
                    self._key_vk(m, False)
                else:
                    self._mod_refs[m] = n - 1

    def _text(self, text: str) -> None:
        for ch in text:
            if ch in "\r\n":
                self._key_vk(keymap.VK_RETURN, True)
                self._key_vk(keymap.VK_RETURN, False)
                continue
            if ch == "\t":
                self._key_vk(keymap.VK_TAB, True)
                self._key_vk(keymap.VK_TAB, False)
                continue
            units = ch.encode("utf-16-le")
            for i in range(0, len(units), 2):
                code = int.from_bytes(units[i:i + 2], "little")
                for flags in (KEYEVENTF_UNICODE, KEYEVENTF_UNICODE | KEYEVENTF_KEYUP):
                    inp = _INPUT(type=INPUT_KEYBOARD)
                    inp.ki = _KEYBDINPUT(0, code, flags, 0, None)
                    self._send(inp)

    # -- clipboard ------------------------------------------------------------------------------
    async def get_clipboard(self) -> str:
        return await asyncio.get_running_loop().run_in_executor(None, _clipboard_get)

    async def set_clipboard(self, text: str) -> None:
        await asyncio.get_running_loop().run_in_executor(None, _clipboard_set, text)

    # -- pairing UI -----------------------------------------------------------------------------
    def show_pairing_code(self, code: str, device: str) -> None:
        title = f"Emparejar {device}".replace("'", "")
        body = f"Código: {code[:3]} {code[3:]}"
        script = (
            "[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] > $null;"
            "$t = [Windows.UI.Notifications.ToastNotificationManager]::GetTemplateContent("
            "[Windows.UI.Notifications.ToastTemplateType]::ToastText02);"
            f"$x = $t.GetElementsByTagName('text'); $x.Item(0).InnerText = '{title}'; $x.Item(1).InnerText = '{body}';"
            "$n = [Windows.UI.Notifications.ToastNotification]::new($t); $n.Tag = 'atalaya-pairing';"
            "[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier("
            "'{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\\WindowsPowerShell\\v1.0\\powershell.exe').Show($n)")
        try:
            subprocess.Popen(["powershell", "-NoProfile", "-NonInteractive", "-Command", script],
                             creationflags=CREATE_NO_WINDOW)
        except OSError as e:
            log.warning("toast failed: %s", e)


# ---------------------------------------------------------------------------------------------
# ctypes structures (defined only on Windows)

if sys.platform == "win32":
    ULONG_PTR = ctypes.c_size_t

    class _MOUSEINPUT(ctypes.Structure):
        _fields_ = [("dx", wintypes.LONG), ("dy", wintypes.LONG), ("mouseData", wintypes.DWORD),
                    ("dwFlags", wintypes.DWORD), ("time", wintypes.DWORD), ("dwExtraInfo", ULONG_PTR)]

    class _KEYBDINPUT(ctypes.Structure):
        _fields_ = [("wVk", wintypes.WORD), ("wScan", wintypes.WORD), ("dwFlags", wintypes.DWORD),
                    ("time", wintypes.DWORD), ("dwExtraInfo", ULONG_PTR)]

    class _HARDWAREINPUT(ctypes.Structure):
        _fields_ = [("uMsg", wintypes.DWORD), ("wParamL", wintypes.WORD), ("wParamH", wintypes.WORD)]

    class _INPUTUNION(ctypes.Union):
        _fields_ = [("mi", _MOUSEINPUT), ("ki", _KEYBDINPUT), ("hi", _HARDWAREINPUT)]

    class _INPUT(ctypes.Structure):
        _anonymous_ = ("u",)
        _fields_ = [("type", wintypes.DWORD), ("u", _INPUTUNION)]
else:
    _MOUSEINPUT = _KEYBDINPUT = _INPUT = None  # type: ignore[assignment,misc]


def _setup_win32_prototypes() -> None:
    k, u = ctypes.windll.kernel32, ctypes.windll.user32
    k.GlobalAlloc.restype = wintypes.HGLOBAL
    k.GlobalAlloc.argtypes = [wintypes.UINT, ctypes.c_size_t]
    k.GlobalLock.restype = wintypes.LPVOID
    k.GlobalLock.argtypes = [wintypes.HGLOBAL]
    k.GlobalUnlock.argtypes = [wintypes.HGLOBAL]
    k.GlobalFree.argtypes = [wintypes.HGLOBAL]
    u.GetClipboardData.restype = wintypes.HANDLE
    u.SetClipboardData.restype = wintypes.HANDLE
    u.SetClipboardData.argtypes = [wintypes.UINT, wintypes.HANDLE]
    u.OpenClipboard.argtypes = [wintypes.HWND]


def _open_clipboard() -> bool:
    import time
    for _ in range(10):
        if ctypes.windll.user32.OpenClipboard(None):
            return True
        time.sleep(0.02)
    return False


def _clipboard_get() -> str:
    k, u = ctypes.windll.kernel32, ctypes.windll.user32
    if not _open_clipboard():
        return ""
    try:
        h = u.GetClipboardData(CF_UNICODETEXT)
        if not h:
            return ""
        p = k.GlobalLock(h)
        try:
            return ctypes.wstring_at(p)
        finally:
            k.GlobalUnlock(h)
    finally:
        u.CloseClipboard()


def _clipboard_set(text: str) -> None:
    k, u = ctypes.windll.kernel32, ctypes.windll.user32
    data = text.replace("\r\n", "\n").replace("\n", "\r\n").encode("utf-16-le") + b"\0\0"
    if not _open_clipboard():
        return
    try:
        u.EmptyClipboard()
        h = k.GlobalAlloc(GMEM_MOVEABLE, len(data))
        p = k.GlobalLock(h)
        ctypes.memmove(p, data, len(data))
        k.GlobalUnlock(h)
        if not u.SetClipboardData(CF_UNICODETEXT, h):
            k.GlobalFree(h)
    finally:
        u.CloseClipboard()
