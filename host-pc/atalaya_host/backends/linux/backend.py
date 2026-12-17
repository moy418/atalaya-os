"""Linux backend for Hyprland (Wayland) with an NVIDIA GPU.

Video: bin/atalaya-helper (wlr-screencopy -> swscale -> h264_nvenc), one process per stream.
Pointer: Hyprland's cursor.move dispatcher (exact global coordinates on the streamed output) plus a wlr virtual
         pointer (bin/atalaya-helper pointer) for buttons and smooth scrolling.
Keyboard: a uinput device (US layout positions); characters a US keyboard can't type go through wtype.
Clipboard: wl-copy / wl-paste. Pairing code: notify-send + ~/.local/state/atalaya-os/pairing-code.txt.

Modes: "mirror" streams an existing monitor (default: the one at 0,0); "workspace" creates a Hyprland headless
output named ATALAYA sized to the viewer (like the Mac host's virtual display) and removes it a little after
the viewer leaves.
"""
from __future__ import annotations

import asyncio
import logging
import os
import shutil
from pathlib import Path
from typing import Optional

from ...audio import opus_available
from ...config import Settings
from ..base import AudioSink, Backend, PacketSink, StreamPlan
from .hypr import BUTTONS, HELPER, WORKSPACE_OUTPUT, Hypr, Sway, _lua_str, use_sway
from .uinput import UInputKeyboard
from .processes import AudioCaptureProcess, CaptureProcess, PointerProcess
from .omarchy import allow_idle, keep_awake, restore_shell_font, set_screen_zoom
from .workspace import WorkspaceMixin
from .profiles import DeviceProfileMixin
from .input import InputMixin
from .apps import AppsMixin

log = logging.getLogger("atalaya.linux")


# Couch remote: volume through WirePlumber, media keys through playerctl (both ship with Omarchy).
MEDIA_COMMANDS: dict[str, tuple[str, ...]] = {
    "volumeUp": ("wpctl", "set-volume", "-l", "1.0", "@DEFAULT_AUDIO_SINK@", "5%+"),
    "volumeDown": ("wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", "5%-"),
    "toggleMute": ("wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"),
    "playPause": ("playerctl", "play-pause"),
    "nextTrack": ("playerctl", "next"),
    "prevTrack": ("playerctl", "previous"),
}


class LinuxBackend(WorkspaceMixin, DeviceProfileMixin, InputMixin, AppsMixin, Backend):
    name = "linux"

    def __init__(self, settings: Settings):
        self.settings = settings
        self.hypr = Sway() if use_sway() else Hypr()
        if isinstance(self.hypr, Sway):
            log.info("Sway detected: mirror mode only (virtual screens need Hyprland)")
            # No virtual outputs outside Hyprland: always mirror the main monitor.
            settings.main_mode = "mirror"
            settings.workspace_port = 0
        self.capture: Optional[CaptureProcess] = None
        self.audio_capture: Optional[AudioCaptureProcess] = None
        self._audio_sink: Optional[AudioSink] = None
        self._audio_restart_attempts = 0
        self.pointer: Optional[PointerProcess] = None
        self.keyboard: Optional[UInputKeyboard] = None
        self.plan: Optional[StreamPlan] = None
        self.box = (0.0, 0.0, 1.0, 1.0)          # streamed output, global logical coordinates
        self.workspace_output = settings.workspace_output or WORKSPACE_OUTPUT
        self._scale_override: Optional[float] = None
        self._mod_refs: dict[int, int] = {}
        self._pressed: dict[int, tuple[int, tuple[int, ...]]] = {}
        self._notification_id: Optional[str] = None
        self._workspace_removal: Optional[asyncio.TimerHandle] = None
        self._workspace_created = False
        self._icon_by_class: dict[str, str] = {}             # window class / desktop id -> Icon= name
        self._borrowed: Optional[tuple[int, str]] = None   # workspace lent to the virtual output, and its home
        self._single: dict[int, tuple] = {}    # workspaces under a device profile -> (own layout, fields applied)
        self._default_gaps = (5, 10)
        self._single_task: Optional[asyncio.Task] = None
        self._default_layout: Optional[str] = None
        self._woke: Optional[str] = None
        self._restart_attempts = 0
        cmd = settings.command_key
        if cmd == "auto":
            cmd = "omarchy" if Path("/usr/share/omarchy").exists() or (Path.home() / ".local/share/omarchy").exists() \
                else "ctrl"
        self.command_mode = cmd
        # Safety net for tests: only type into windows of this class.
        self.guard_class = os.environ.get("ATALAYA_INPUT_GUARD_CLASS")

    def host_name(self) -> str:
        return self.settings.display_name()

    async def start(self) -> None:
        if not HELPER.exists():
            raise RuntimeError(f"{HELPER} is missing: run `make -C native/linux`")
        if self.settings.input:
            try:
                self.keyboard = UInputKeyboard()
                log.info("uinput keyboard ready (Command key mode: %s)", self.command_mode)
            except OSError as e:
                log.error("no keyboard input: cannot open /dev/uinput (%s); see README", e)
            await self._tune_keyboard_repeat()
        restore_shell_font()      # a bigger touch font left behind by an older version
        set_screen_zoom(None, None)
        allow_idle()              # stay-awake left on by a crash mid-session
        await self.hypr.monitors()

    async def _tune_keyboard_repeat(self) -> None:
        # Key-ups from the iPhone ride Wi-Fi and can arrive a few hundred ms late; with the desktop's 250 ms
        # repeat delay that turns into doubled letters and extra spaces. Give only this keyboard a longer delay.
        try:
            await self.hypr.eval('hl.device({ name = "atalaya-virtual-keyboard", repeat_delay = 600, '
                                 'repeat_rate = 30 })')
        except (OSError, asyncio.TimeoutError) as e:
            log.warning("could not set the virtual keyboard's repeat delay: %s", e)

    async def shutdown(self) -> None:
        await self.stop_audio()
        await self.stop_stream()
        if self.pointer:
            await self.pointer.stop()
        if self._workspace_created:
            await self._remove_workspace()
        if self.keyboard:
            self.keyboard.close()

    # -- stream ---------------------------------------------------------------------------------
    async def start_stream(self, plan: StreamPlan, sink: PacketSink) -> None:
        await self.stop_stream()
        self.plan = plan
        self._restart_attempts = 0
        keep_awake()
        self.capture = CaptureProcess(plan, sink, lambda rc: self._capture_died(plan, sink))
        await self.capture.start()
        if self.pointer is None or not self.pointer.alive or self.pointer.output != plan.target:
            if self.pointer:
                await self.pointer.stop()
            self.pointer = PointerProcess(plan.target)
            try:
                await self.pointer.start()
            except Exception as e:      # noqa: BLE001
                log.error("virtual pointer unavailable: %s", e)

    def _capture_died(self, plan: StreamPlan, sink: PacketSink) -> None:
        if self.plan is not plan or self._restart_attempts >= 5:
            return
        self._restart_attempts += 1

        async def restart() -> None:
            await asyncio.sleep(1.0)
            if self.plan is plan:
                log.info("restarting capture (attempt %d)", self._restart_attempts)
                self.capture = CaptureProcess(plan, sink, lambda rc: self._capture_died(plan, sink))
                await self.capture.start()
        asyncio.get_running_loop().create_task(restart())

    def request_keyframe(self) -> None:
        if self.capture:
            self.capture.request_keyframe()

    async def stop_stream(self) -> None:
        cap, self.capture = self.capture, None
        if cap:
            await cap.stop()

    def supports_audio(self) -> bool:
        return bool((shutil.which("parec") or shutil.which("pw-record")) and opus_available())

    async def start_audio(self, sink: AudioSink) -> None:
        await self.stop_audio()
        if not self.supports_audio():
            log.warning("audio capture unavailable (parec/pw-record or libopus missing)")
            return
        self._audio_sink = sink
        self._audio_restart_attempts = 0
        self.audio_capture = AudioCaptureProcess(sink, lambda rc: self._audio_died(sink))
        await self.audio_capture.start()

    def _audio_died(self, sink: AudioSink) -> None:
        if self._audio_sink is not sink or self._audio_restart_attempts >= 5:
            return
        self._audio_restart_attempts += 1

        async def restart() -> None:
            await asyncio.sleep(1.0)
            if self._audio_sink is sink:
                log.info("restarting audio capture (attempt %d)", self._audio_restart_attempts)
                self.audio_capture = AudioCaptureProcess(sink, lambda rc: self._audio_died(sink))
                await self.audio_capture.start()
        asyncio.get_running_loop().create_task(restart())

    async def stop_audio(self) -> None:
        self._audio_sink = None
        ac, self.audio_capture = self.audio_capture, None
        if ac:
            await ac.stop()

    async def viewer_gone(self) -> None:
        self.plan = None
        allow_idle()
        self._scale_override = None
        if self.keyboard:
            self.keyboard.release_all()
        self._mod_refs.clear()
        self._pressed.clear()
        if self.pointer:
            for b in BUTTONS.values():
                self.pointer.send(f"b {b} 0")
        if self._workspace_created and self._workspace_removal is None:
            loop = asyncio.get_running_loop()
            self._workspace_removal = loop.call_later(
                self.settings.workspace_linger_s, lambda: loop.create_task(self._remove_workspace()))

    # -- clipboard ------------------------------------------------------------------------------
    async def get_clipboard(self) -> str:
        try:
            proc = await asyncio.create_subprocess_exec("wl-paste", "--no-newline", "--type", "text",
                                                        stdout=asyncio.subprocess.PIPE,
                                                        stderr=asyncio.subprocess.DEVNULL)
            out, _ = await asyncio.wait_for(proc.communicate(), 3)
            return out.decode("utf-8", "replace")
        except (OSError, asyncio.TimeoutError):
            return ""

    async def set_clipboard(self, text: str) -> None:
        proc = await asyncio.create_subprocess_exec("wl-copy", "--type", "text/plain;charset=utf-8",
                                                    stdin=asyncio.subprocess.PIPE)
        await proc.communicate(text.encode("utf-8"))

    # -- pairing UI -----------------------------------------------------------------------------
    async def system_action(self, action: str) -> None:
        """Gestures from the iPad/iPhone: act on the window the viewer is looking at."""
        if self.hypr is None:
            return
        out = self.plan.target if self.plan else None
        if out:
            await self.hypr.dispatch(f'hl.dsp.focus({{ monitor = {_lua_str(out)} }})')
        cmd = {
            "closeWindow": "hl.dsp.window.close()",
            "nextWorkspace": 'hl.dsp.focus({ workspace = "m+1" })',
            "prevWorkspace": 'hl.dsp.focus({ workspace = "m-1" })',
            "fullscreen": 'hl.dsp.window.fullscreen({ mode = "fullscreen" })',
            "minimize": 'hl.dsp.window.move({ workspace = "special:minimized", follow = false })',
        }.get(action)
        if cmd:
            await self.hypr.dispatch(cmd)
        elif action == "launcher":
            await asyncio.create_subprocess_exec("omarchy-menu", "toggle", "root", stdout=asyncio.subprocess.DEVNULL,
                                                 stderr=asyncio.subprocess.DEVNULL)
        elif action == "altTab":
            await self.alt_tab()
        elif action in MEDIA_COMMANDS:
            await self._run_quiet(*MEDIA_COMMANDS[action])

    async def _run_quiet(self, *argv: str) -> None:
        """Start a helper command and wait for it; a missing program is logged, never raised."""
        try:
            proc = await asyncio.create_subprocess_exec(*argv, stdout=asyncio.subprocess.DEVNULL,
                                                        stderr=asyncio.subprocess.DEVNULL)
            await asyncio.wait_for(proc.wait(), 3)
        except (OSError, asyncio.TimeoutError) as e:
            log.warning("%s failed: %s", argv[0], e)

    def show_pairing_code(self, code: str, device: str) -> None:
        async def notify() -> None:
            try:
                proc = await asyncio.create_subprocess_exec(
                    "notify-send", "--print-id", "--app-name=Atalaya OS", "--urgency=critical",
                    "--expire-time=300000", f"Emparejar {device}", f"Código: {code[:3]} {code[3:]}",
                    stdout=asyncio.subprocess.PIPE)
                out, _ = await proc.communicate()
                self._notification_id = out.decode().strip() or None
            except OSError as e:
                log.warning("notify-send failed: %s", e)
            # "No molestar" hides notify-send, so also draw Hyprland's own on-screen banner (ignores DND).
            try:
                await self.hypr.request(f"notify 1 300000 rgb(4D73D9) fontsize:30 "
                                        f"Atalaya OS · {device} pide emparejar — código {code[:3]} {code[3:]}")
                self._hypr_banner = True
            except (OSError, asyncio.TimeoutError, RuntimeError) as e:
                log.warning("hyprctl notify failed: %s", e)
        asyncio.get_running_loop().create_task(notify())

    def hide_pairing_code(self) -> None:
        if getattr(self, "_hypr_banner", False):
            self._hypr_banner = False
            asyncio.get_running_loop().create_task(self.hypr.request("dismissnotify"))
        nid, self._notification_id = self._notification_id, None
        if not nid:
            return

        async def close() -> None:
            try:
                proc = await asyncio.create_subprocess_exec(
                    "gdbus", "call", "--session", "--dest", "org.freedesktop.Notifications", "--object-path",
                    "/org/freedesktop/Notifications", "--method", "org.freedesktop.Notifications.CloseNotification",
                    nid, stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.DEVNULL)
                await proc.wait()
            except OSError:
                pass
        asyncio.get_running_loop().create_task(close())
