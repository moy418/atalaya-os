"""Wires the protocol to an OS backend: listeners, Bonjour, the active viewer, stream (re)configuration."""
from __future__ import annotations

import asyncio
import logging
import socket
import time
from typing import Any, Optional

from . import protocol as P
from .audio import AUDIO_CHANNELS, AUDIO_FRAME_MS, AUDIO_SAMPLE_RATE, AudioPacket
from .backends.base import Backend, StreamPlan
from .config import Settings, host_id, state_dir
from .crypto import Identity
from .mic import MicSink
from .net import HostSession
from .pairing import PairingStore
from .protocol import MessageType

log = logging.getLogger("atalaya.host")


class HostController:
    def __init__(self, settings: Settings, backend: Backend, identity: Identity, pairing: PairingStore,
                 host_id_value: Optional[str] = None):
        self.settings = settings
        self.backend = backend
        self.mic = MicSink()
        self.identity = identity
        self.pairing = pairing
        self.host_id = host_id_value or host_id()
        self.host_name = settings.display_name()
        self.sessions: set[HostSession] = set()
        self.active: Optional[HostSession] = None
        self.plan: Optional[StreamPlan] = None
        self._viewer_size = (0, 0)
        self._viewer_density = 2.0
        self._viewer_fps = 60
        self._config_lock = asyncio.Lock()
        self._input_queue: asyncio.Queue = asyncio.Queue()
        self._tasks: set[asyncio.Task] = set()
        self._servers: list[asyncio.AbstractServer] = []
        self._zeroconf: Any = None
        self._last_front: Optional[tuple[str, str]] = None
        self._last_locked: Optional[bool] = None
        self.stats = {"packets": 0, "keyframes": 0, "bytes": 0,
                      "audio_packets": 0, "audio_bytes": 0, "since": time.monotonic()}

    # -- lifecycle ------------------------------------------------------------------------------
    async def start(self) -> None:
        await self.backend.start()
        loop = asyncio.get_running_loop()
        ports = [(self.settings.port, False)]
        if self.settings.workspace_port:
            ports.append((self.settings.workspace_port, True))
        for port, workspace in ports:
            def factory(workspace: bool = workspace, main: bool = (port == self.settings.port)):
                session = HostSession(self, workspace)
                session.auto_mode = main and self._auto_mode()
                self.sessions.add(session)
                return session.protocol_factory()
            server = await loop.create_server(factory, self.settings.bind, port, reuse_address=True)
            self._servers.append(server)
            log.info("listening on %s:%d (%s)", self.settings.bind, port, "workspace" if workspace else "mirror")
        self._spawn(self._input_worker())
        self._spawn(self._front_app_worker())
        self._spawn(self._stats_worker())
        if self.settings.bonjour:
            await self._advertise()

    def _auto_mode(self) -> bool:
        """The main port chooses mirror or workspace per device (needs a backend with virtual screens)."""
        return bool(self.settings.workspace_port) and self.settings.main_mode in ("auto", "workspace")

    async def stop(self) -> None:
        for s in list(self.sessions):
            s.end("host stopping")
        for server in self._servers:
            server.close()
        if self._zeroconf is not None:
            try:
                await self._zeroconf.async_unregister_all_services()
                await self._zeroconf.async_close()
            except Exception as e:     # noqa: BLE001 - best effort on shutdown
                log.debug("zeroconf close: %s", e)
        await self.backend.stop_audio()
        await self.backend.stop_stream()
        await self.backend.viewer_gone()
        await self.backend.shutdown()
        for t in self._tasks:
            t.cancel()

    def _spawn(self, coro) -> asyncio.Task:
        task = asyncio.get_running_loop().create_task(coro)
        self._tasks.add(task)
        task.add_done_callback(self._task_done)
        return task

    def _task_done(self, task: asyncio.Task) -> None:
        self._tasks.discard(task)
        if not task.cancelled() and task.exception() is not None:
            log.error("task failed", exc_info=task.exception())

    async def _advertise(self) -> None:
        try:
            from zeroconf import IPVersion
            from zeroconf.asyncio import AsyncServiceInfo, AsyncZeroconf
        except ImportError:
            log.warning("zeroconf not installed: no Bonjour advertisement (add the PC by IP on the viewer)")
            return
        addresses = [socket.inet_aton(a) for a in lan_addresses()]
        if not addresses:
            log.warning("no LAN address found for Bonjour")
            return
        self._zeroconf = AsyncZeroconf(ip_version=IPVersion.V4Only)
        services = [(self.settings.port, self.host_name)]
        if self.settings.workspace_port and not self._auto_mode():
            services.append((self.settings.workspace_port, f"{self.host_name} · espacio"))
        for port, name in services:
            info = AsyncServiceInfo(f"{P.SERVICE_TYPE}.local.", f"{name}.{P.SERVICE_TYPE}.local.", port=port,
                                    addresses=addresses, server=f"{socket.gethostname().split('.')[0]}-atalaya.local.",
                                    properties={"v": str(P.PROTOCOL_VERSION), "id": self.host_id})
            try:
                await self._zeroconf.async_register_service(info, allow_name_change=True)
                log.info("Bonjour: %r on port %d (%s)", name, port, ", ".join(lan_addresses()))
            except Exception as e:     # noqa: BLE001 - mDNS must never take the host down
                log.warning("Bonjour registration failed: %s", e)

    # -- pairing UI -----------------------------------------------------------------------------
    def show_pairing_code(self, code: str, device: str) -> None:
        path = state_dir() / "pairing-code.txt"
        try:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(code + "\n")
            path.chmod(0o600)
        except OSError:
            pass
        log.info("pairing code for %s written to %s", device, path)
        self.backend.show_pairing_code(code, device)

    def code_for(self, identity_key: bytes) -> str:
        """A pending code stays valid for its device for 10 minutes across reconnects."""
        import time
        from . import crypto
        pend: Optional[dict] = getattr(self, "_pending_codes", None)
        if pend is None:
            pend = {}
            self._pending_codes = pend
        now = time.time()
        code, exp = pend.get(bytes(identity_key), ("", 0.0))
        if now > exp:
            code = crypto.random_code()
        pend[bytes(identity_key)] = (code, now + 600)
        return code

    def hide_pairing_code(self) -> None:
        getattr(self, "_pending_codes", {}).clear()
        try:
            (state_dir() / "pairing-code.txt").unlink()
        except OSError:
            pass
        self.backend.hide_pairing_code()

    # -- viewer ---------------------------------------------------------------------------------
    def viewer_connected(self, session: HostSession) -> None:
        old = self.active
        self.active = session
        if old is not None and old is not session:
            old.end("another device connected")
        h = session.hello
        assert h is not None
        self._viewer_size = (h.screen_pixel_width, h.screen_pixel_height)
        self._viewer_density = h.density or 2.0
        self._viewer_fps = min(max(h.max_fps, 30), 120)
        self._last_front = None
        self._last_locked = None
        self.backend.reset_workspace_scale()
        self.backend.viewer_kind = h.kind()
        if session.auto_mode:
            # One entry per computer on the viewers: the host picks the best mode for the device.
            session.workspace = self.settings.main_mode == "workspace" or (
                self.settings.main_mode == "auto" and self.backend.viewer_kind != "desktop")
        log.info("viewer %s is a %s", h.device_name, self.backend.viewer_kind)
        session.audio_negotiated = bool(h.audio_codecs and "opus" in h.audio_codecs and self.backend.supports_audio())
        session.audio_enabled = session.audio_negotiated
        log.info("viewer %s connected from %s (%s, audio=%s)", h.device_name, session.framed.peer,
                 "workspace" if session.workspace else "mirror",
                 "opus" if session.audio_negotiated else "off")
        self._spawn(self._configure(session, send_agent_state=True))

    def _make_audio_sink(self, session: HostSession):
        def audio_sink(packet: AudioPacket, session: HostSession = session) -> None:
            if self.active is session and session.audio_enabled:
                self.stats["audio_packets"] += 1
                self.stats["audio_bytes"] += len(packet.payload)
                session.framed.send_audio(packet)
        return audio_sink

    async def _apply_audio(self, session: HostSession) -> None:
        async with self._config_lock:
            if self.active is not session:
                return
            if session.audio_negotiated and session.audio_enabled:
                try:
                    await self.backend.start_audio(self._make_audio_sink(session))
                except Exception:      # noqa: BLE001
                    log.exception("audio capture failed")
            else:
                await self.backend.stop_audio()

    async def _configure(self, session: HostSession, send_agent_state: bool) -> None:
        async with self._config_lock:
            if self.active is not session:
                return
            fps = min(self._viewer_fps, self.settings.max_fps)
            w, h = self._viewer_size
            try:
                plan = await self.backend.plan_stream(w, h, self._viewer_density, fps, session.workspace)
            except Exception as e:     # noqa: BLE001 - report to the viewer instead of hanging
                log.exception("cannot plan the stream")
                session.framed.send(MessageType.AGENT_STATE, P.encode_agent_state())
                session.end(f"no display: {e}")
                return
            if self.active is not session:
                return
            self.plan = plan
            mic_ok = await asyncio.to_thread(self.mic.available)
            cfg = P.SessionConfig(
                plan.width,
                plan.height,
                plan.fps,
                "h264",
                audio_codec="opus" if session.audio_negotiated else None,
                audio_sample_rate=AUDIO_SAMPLE_RATE if session.audio_negotiated else None,
                audio_channels=AUDIO_CHANNELS if session.audio_negotiated else None,
                audio_frame_ms=AUDIO_FRAME_MS if session.audio_negotiated else None,
                workspace=True if session.workspace else None,
                display_scale=plan.scale if session.workspace else None,
                mic_input=True if mic_ok else None,
            )
            session.framed.send(MessageType.SESSION_CONFIG, cfg.encode())
            if send_agent_state:
                session.framed.send(MessageType.AGENT_STATE, P.encode_agent_state())

            def sink(packet, session=session):
                if self.active is session:
                    self.stats["packets"] += 1
                    self.stats["bytes"] += len(packet.sample_data)
                    if packet.is_keyframe:
                        self.stats["keyframes"] += 1
                    session.framed.send_video(packet)

            try:
                await self.backend.start_stream(plan, sink)
            except Exception:          # noqa: BLE001
                log.exception("capture failed")
            if send_agent_state:
                if session.audio_negotiated and session.audio_enabled:
                    try:
                        await self.backend.start_audio(self._make_audio_sink(session))
                    except Exception:  # noqa: BLE001
                        log.exception("audio capture failed")
                else:
                    await self.backend.stop_audio()

    def session_ended(self, session: HostSession) -> None:
        self.sessions.discard(session)
        if self.active is session:
            self.active = None
            if session.audio_negotiated:
                log.info("viewer %s disconnected (sent %d video frames, dropped %d; sent %d audio packets, dropped %d)",
                         session.device_name, session.framed.video_sent, session.framed.video_dropped,
                         session.framed.audio_sent, session.framed.audio_dropped)
            else:
                log.info("viewer %s disconnected (sent %d video frames, dropped %d)", session.device_name,
                         session.framed.video_sent, session.framed.video_dropped)
            self._spawn(self._viewer_gone(session))

    async def _viewer_gone(self, session: HostSession) -> None:
        async with self._config_lock:
            if self.active is None:
                await asyncio.to_thread(self.mic.close)
                await self.backend.stop_audio()
                await self.backend.stop_stream()
                await self.backend.viewer_gone()

    def handle_message(self, session: HostSession, type_byte: int, payload: bytes) -> None:
        f = session.framed
        if type_byte == MessageType.PING:
            f.send(MessageType.PONG, payload)
            return
        if session is not self.active:
            return
        if type_byte == MessageType.INPUT:
            self._input_queue.put_nowait(P.decode_input(payload))
        elif type_byte == MessageType.REQUEST_KEYFRAME:
            self.backend.request_keyframe()
        elif type_byte == MessageType.SCREEN_SIZE:
            size = P.ScreenSize.decode(payload)
            if size.density:
                self._viewer_density = size.density
            if (size.pixel_width, size.pixel_height) != self._viewer_size or size.density:
                self._viewer_size = (size.pixel_width, size.pixel_height)
                log.info("viewer resized to %dx%d, density %s", size.pixel_width, size.pixel_height, size.density)
                self._spawn(self._configure(session, send_agent_state=False))
        elif type_byte == MessageType.WATCH:
            self._spawn(self._configure(session, send_agent_state=False))
        elif type_byte == MessageType.CLIPBOARD:
            self._spawn(self.backend.set_clipboard(P.decode_clipboard(payload)))
        elif type_byte == MessageType.CLIPBOARD_REQUEST:
            self._spawn(self._send_clipboard(session))
        elif type_byte == MessageType.APP_LIST_REQUEST:
            self._spawn(self._send_apps(session))
        elif type_byte == MessageType.FOCUS_APP:
            pid, address = P.decode_focus_app(payload)
            self._spawn(self.backend.focus_app(pid, address))
        elif type_byte == MessageType.INSTALLED_APPS_REQUEST:
            self._spawn(self._send_installed(session))
        elif type_byte == MessageType.LAUNCH_APP:
            self._spawn(self.backend.launch_app(str(P.loads(payload)["path"])))
        elif type_byte == MessageType.DISPLAY_SCALE:
            scale = P.decode_display_scale(payload)
            if session.workspace:
                self._spawn(self._apply_display_scale(session, scale))
        elif type_byte == MessageType.SYSTEM_ACTION:
            try:
                action = P.decode_system_action(payload)
            except (P.ProtocolError, KeyError, ValueError) as e:
                log.info("viewer %s: ignoring gesture (%s)", session.device_name, e)   # newer viewer, older host
            else:
                log.info("viewer %s gesture action %s", session.device_name, action)
                self._spawn(self.backend.system_action(action))
        elif type_byte == MessageType.MENU_REQUEST:
            f.send(MessageType.MENU_BAR, P.encode_menu_bar())
        elif type_byte == MessageType.MIC_AUDIO:
            try:
                self.mic.feed(AudioPacket.decode(payload))
            except ValueError:
                pass
        elif type_byte == MessageType.AUDIO_CONTROL:
            enabled = P.decode_audio_control(payload)
            if session.audio_negotiated and session.audio_enabled != enabled:
                session.audio_enabled = enabled
                log.info("viewer %s set audio=%s", session.device_name, enabled)
                self._spawn(self._apply_audio(session))
        # pause / resume / agentDecision / releaseControl / agentSetup: there are no agents on the PC host.

    async def _send_clipboard(self, session: HostSession) -> None:
        text = await self.backend.get_clipboard()
        session.framed.send(MessageType.CLIPBOARD, P.encode_clipboard(text))

    async def _send_apps(self, session: HostSession) -> None:
        try:
            apps = await self.backend.app_list()
        except Exception:              # noqa: BLE001
            log.exception("app_list failed")
            apps = []
        session.framed.send(MessageType.APP_LIST, P.encode_app_list(apps))

    async def _send_installed(self, session: HostSession) -> None:
        try:
            apps = await self.backend.installed_apps()
        except Exception:              # noqa: BLE001
            log.exception("installed_apps failed")
            apps = []
        session.framed.send(MessageType.INSTALLED_APPS, P.encode_installed_apps(apps))

    async def _apply_display_scale(self, session: HostSession, scale: float) -> None:
        async with self._config_lock:
            if self.active is not session or not session.workspace:
                return
            applied = await self.backend.set_workspace_scale(scale)
            if applied is not None and self.active is session:
                log.info("viewer %s set workspace scale=%.4g", session.device_name, applied)
                session.framed.send(MessageType.DISPLAY_SCALE, P.encode_display_scale(applied))

    # -- workers --------------------------------------------------------------------------------
    async def _input_worker(self) -> None:
        q = self._input_queue
        while True:
            event = await q.get()
            # Pointer moves pile up quickly; only the latest one matters.
            while event.kind == "pointerMove" and not q.empty():
                nxt = q.get_nowait()
                if nxt.kind != "pointerMove":
                    await self._inject(event)
                event = nxt
            await self._inject(event)

    async def _inject(self, event: P.InputEvent) -> None:
        if not self.settings.input:
            log.info("input (dry run): %s", event)
            return
        try:
            await self.backend.handle_input(event)
        except Exception:              # noqa: BLE001
            log.exception("input failed: %s", event)

    async def _front_app_worker(self) -> None:
        while True:
            await asyncio.sleep(1.0)
            session = self.active
            if session is None or session.phase != "streaming":
                continue
            try:
                locked = await self.backend.is_locked()
            except Exception:          # noqa: BLE001
                locked = False
            if locked != self._last_locked:
                # First report of a session only when locked; viewers assume "unlocked" until told otherwise.
                if locked or self._last_locked is not None:
                    session.framed.send(MessageType.LOCK_STATE, P.encode_lock_state(locked))
                self._last_locked = locked
            try:
                front = await self.backend.front_app()
            except Exception:          # noqa: BLE001
                front = None
            if front and front != self._last_front:
                self._last_front = front
                session.framed.send(MessageType.FRONT_APP, P.encode_front_app(front[0], front[1]))

    async def _stats_worker(self) -> None:
        while True:
            await asyncio.sleep(30)
            s = self.stats
            dt = time.monotonic() - s["since"]
            if s["packets"]:
                log.info("stream: %.1f fps, %.2f Mbps, %d keyframes in the last %.0f s",
                         s["packets"] / dt, s["bytes"] * 8 / dt / 1e6, s["keyframes"], dt)
            if s["audio_packets"]:
                log.info("audio: %d packets, %.1f kbps in the last %.0f s",
                         s["audio_packets"], s["audio_bytes"] * 8 / dt / 1e3, dt)
            self.stats = {"packets": 0, "keyframes": 0, "bytes": 0,
                          "audio_packets": 0, "audio_bytes": 0, "since": time.monotonic()}


def lan_addresses() -> list[str]:
    """Private IPv4 addresses of this machine, excluding loopback, Tailscale (100.64/10) and container bridges."""
    import ipaddress
    candidates: set[str] = set()
    try:
        import subprocess
        import json as _json
        out = subprocess.run(["ip", "-j", "-4", "addr"], capture_output=True, text=True, timeout=3).stdout
        for iface in _json.loads(out or "[]"):
            name = iface.get("ifname", "")
            if name.startswith(("docker", "br-", "veth", "virbr", "tailscale", "tun", "wg", "lo")):
                continue
            for a in iface.get("addr_info", []):
                candidates.add(a.get("local", ""))
    except Exception:                  # noqa: BLE001 - Windows or no iproute2
        try:
            for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
                candidates.add(str(info[4][0]))
        except OSError:
            pass
    result = []
    for c in candidates:
        try:
            ip = ipaddress.ip_address(c)
        except ValueError:
            continue
        if ip.is_private and not ip.is_loopback and ip not in ipaddress.ip_network("100.64.0.0/10") \
                and ip not in ipaddress.ip_network("172.16.0.0/12"):
            result.append(c)
    return sorted(result)
