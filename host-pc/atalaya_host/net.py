"""Framed, encrypted TCP connection and the per-viewer handshake (FramedConnection.swift, HostSession.swift)."""
from __future__ import annotations

import asyncio
import collections
import logging
import socket
import struct
import sys
from typing import TYPE_CHECKING, Callable, Optional

from . import crypto, household, tailnet
from .audio import AudioPacket
from .protocol import (PROTOCOL_VERSION, FrameParser, Hello, HelloAck, MessageType, ProtocolError, decode_auth,
                       encode_auth_failed, encode_frame, is_plaintext)
from .video import VideoPacket

try:
    import fcntl
except ImportError:          # Windows
    fcntl = None  # type: ignore[assignment]

if TYPE_CHECKING:
    from .host import HostController

log = logging.getLogger("atalaya.net")

SIOCOUTQNSD = 0x894B   # Linux: bytes in the socket send queue not yet sent


def tune_socket(sock: socket.socket) -> None:
    """Low latency: no Nagle, keepalive, and a small unsent backlog in the kernel so congestion shows up in
    our own buffer (where the drop-delta logic can see it) instead of seconds of kernel queue."""
    try:
        sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_KEEPALIVE, 1)
        if hasattr(socket, "TCP_KEEPIDLE"):
            sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_KEEPIDLE, 10)
            sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_KEEPINTVL, 5)
            sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_KEEPCNT, 4)
        if hasattr(socket, "TCP_NOTSENT_LOWAT"):
            sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NOTSENT_LOWAT, 128 * 1024)
        if sys.platform == "win32":
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 256 * 1024)
        # Interactive video: DSCP AF41 (like Network.framework's .interactiveVideo service class).
        sock.setsockopt(socket.IPPROTO_IP, socket.IP_TOS, 0x88)
    except OSError as e:
        log.debug("socket tuning: %s", e)


def kernel_unsent(sock: Optional[socket.socket]) -> int:
    if sock is None or fcntl is None or sys.platform != "linux":
        return 0
    try:
        buf = fcntl.ioctl(sock.fileno(), SIOCOUTQNSD, b"\0\0\0\0")
        return struct.unpack("i", buf)[0]
    except OSError:
        return 0


class FramedConnection(asyncio.Protocol):
    """Length-prefixed frames, sealed with ChaChaPoly once `channel` is set."""

    max_video_in_flight = 3
    max_audio_backlog = 512 * 1024

    def __init__(self) -> None:
        self.transport: Optional[asyncio.Transport] = None
        self.sock: Optional[socket.socket] = None
        self.channel: Optional[crypto.SecureChannel] = None
        self.parser = FrameParser()
        self.closed = False
        self.peer = "?"
        self.on_frame: Callable[[int, bytes], None] = lambda t, p: None
        self.on_close: Callable[[Optional[Exception]], None] = lambda e: None
        self.on_decrypt_failure: Optional[Callable[[], None]] = None
        self.on_video_congested: Callable[[], None] = lambda: None
        self._written = 0                       # bytes handed to the transport so far
        self._video_ends: collections.deque[int] = collections.deque()
        self._video_broken = False
        self.video_sent = 0
        self.video_dropped = 0
        self.audio_sent = 0
        self.audio_dropped = 0

    # -- asyncio.Protocol -----------------------------------------------------------------------
    def connection_made(self, transport: asyncio.BaseTransport) -> None:
        assert isinstance(transport, asyncio.Transport)
        self.transport = transport
        self.sock = transport.get_extra_info("socket")
        peer = transport.get_extra_info("peername")
        self.peer = f"{peer[0]}:{peer[1]}" if peer else "?"
        if self.sock is not None:
            tune_socket(self.sock)   # type: ignore[arg-type]
        transport.set_write_buffer_limits(high=8 * 1024 * 1024)

    def data_received(self, data: bytes) -> None:
        if self.closed:
            return
        try:
            for type_byte, payload in self.parser.feed(data):
                if self.closed:
                    return
                self._deliver(type_byte, payload)
        except ProtocolError as e:
            log.warning("%s: %s", self.peer, e)
            self.close(e)

    def connection_lost(self, exc: Optional[Exception]) -> None:
        self._finish(exc)

    # -- receiving ------------------------------------------------------------------------------
    def _deliver(self, type_byte: int, payload: bytes) -> None:
        if is_plaintext(type_byte):
            self.on_frame(type_byte, payload)
            return
        if self.channel is None:
            self.close(ProtocolError(f"encrypted frame {type_byte} before the handshake"))
            return
        try:
            plain = self.channel.open(type_byte, payload)
        except crypto.DecryptError:
            if self.on_decrypt_failure is not None:
                handler = self.on_decrypt_failure
                self.on_decrypt_failure = None
                self.closed = True       # stop reading; the handler decides how to finish
                handler()
            else:
                self.close(ProtocolError("decrypt failed"))
            return
        self.on_frame(type_byte, plain)

    # -- sending --------------------------------------------------------------------------------
    def send(self, type_byte: int, payload: bytes = b"") -> None:
        if self.closed or self.transport is None:
            return
        body = payload
        if not is_plaintext(type_byte):
            if self.channel is None:
                return
            body = self.channel.seal(type_byte, payload)
        frame = encode_frame(type_byte, body)
        self._written += len(frame)
        self.transport.write(frame)

    def video_in_flight(self) -> int:
        """Video frames not yet handed to the network (our buffer plus the kernel's unsent queue)."""
        if self.transport is None:
            return 0
        pending = self.transport.get_write_buffer_size() + kernel_unsent(self.sock)
        sent_up_to = self._written - pending
        while self._video_ends and self._video_ends[0] <= sent_up_to:
            self._video_ends.popleft()
        return len(self._video_ends)

    def send_video(self, packet: VideoPacket) -> None:
        """Keyframes always go out. Delta frames are dropped while too many frames are in flight, and then until
        the next keyframe (a delta frame without its reference is useless)."""
        if self.closed:
            return
        if not packet.is_keyframe:
            if self._video_broken:
                self.video_dropped += 1
                return
            if self.video_in_flight() >= self.max_video_in_flight:
                self._video_broken = True
                self.video_dropped += 1
                self.on_video_congested()
                return
        else:
            self._video_broken = False
        self.send(MessageType.VIDEO, packet.encode())
        self._video_ends.append(self._written)
        self.video_sent += 1

    def send_audio(self, packet: AudioPacket) -> None:
        """Drop audio frames if the TCP send queue backs up so audio never falls far behind."""
        if self.closed or self.transport is None:
            return
        pending = self.transport.get_write_buffer_size() + kernel_unsent(self.sock)
        if pending > self.max_audio_backlog:
            self.audio_dropped += 1
            return
        self.send(MessageType.AUDIO, packet.encode())
        self.audio_sent += 1

    def send_final(self, type_byte: int, payload: bytes) -> None:
        """Bypasses the closed flag (AuthFailed after a decrypt failure), then closes once flushed."""
        if self.transport is not None and not self.transport.is_closing():
            self.transport.write(encode_frame(type_byte, payload))
            self.transport.close()        # flushes the buffer first
        self.closed = True

    def close(self, error: Optional[Exception] = None) -> None:
        self.closed = True
        if self.transport is not None:
            self.transport.abort() if error else self.transport.close()
        self._finish(error)

    def _finish(self, error: Optional[Exception]) -> None:
        self.closed = True
        handler = self.on_close
        self.on_close = lambda e: None
        handler(error)


class HostSession:
    """One viewer connection: handshake and pairing, then routing to the controller."""

    def __init__(self, controller: "HostController", workspace: bool):
        self.controller = controller
        self.workspace = workspace
        self.auto_mode = False      # main port: the host decides workspace vs mirror from the device kind
        self.framed = FramedConnection()
        self.phase = "awaiting_hello"
        self.hello: Optional[Hello] = None
        self.transcript = b""
        self.pairing_code: Optional[str] = None
        self.device_name = "viewer"
        self.audio_negotiated = False
        self.audio_enabled = False
        self._timeout: Optional[asyncio.TimerHandle] = None
        self.framed.on_frame = self._handle
        self.framed.on_close = self._closed
        self.framed.on_decrypt_failure = self._decrypt_failed
        self.framed.on_video_congested = lambda: controller.backend.request_keyframe()

    def protocol_factory(self) -> FramedConnection:
        loop = asyncio.get_running_loop()
        self._timeout = loop.call_later(15, self._handshake_timeout)
        return self.framed

    def _handshake_timeout(self) -> None:
        if self.phase == "awaiting_hello":
            log.info("%s: no hello, closing", self.framed.peer)
            self.framed.close()

    def end(self, reason: str) -> None:
        log.info("ending session with %s: %s", self.device_name, reason)
        self.framed.close()

    # -- handshake ------------------------------------------------------------------------------
    def _handle(self, type_byte: int, payload: bytes) -> None:
        try:
            if self.phase == "awaiting_hello" and type_byte == MessageType.HELLO:
                self._handle_hello(Hello.decode(payload))
            elif self.phase == "awaiting_auth" and type_byte == MessageType.AUTH:
                self._handle_auth(decode_auth(payload))
            elif self.phase == "streaming":
                self.controller.handle_message(self, type_byte, payload)
            else:
                log.warning("%s: unexpected message %s in %s", self.framed.peer, type_byte, self.phase)
                self.framed.close()
        except (KeyError, ValueError, TypeError, ProtocolError) as e:
            log.warning("%s: bad message %s: %r", self.framed.peer, type_byte, e)
            self.framed.close(e if isinstance(e, Exception) else None)

    def _handle_hello(self, h: Hello) -> None:
        if self._timeout:
            self._timeout.cancel()
        if h.version != PROTOCOL_VERSION:
            self._fail(f"This PC runs protocol {PROTOCOL_VERSION}, the device runs {h.version}. Update both apps.")
            return
        if len(h.ephemeral_key) != 32 or len(h.identity_key) != 32:
            self._fail("Bad keys.")
            return
        self.hello = h
        self.device_name = h.device_name
        pairing = self.controller.pairing
        needs_code = not pairing.is_paired(h.identity_key)
        if needs_code and household.verify_hello(h.household_proof, h.ephemeral_key, h.identity_key):
            pairing.add(h.identity_key, h.device_name)
            needs_code = False
            log.info("paired %s without a code: it carries the household key", h.device_name)
        if needs_code and self.controller.settings.trust_tailnet:
            ts_name = tailnet.same_owner(self.framed.peer.rsplit(":", 1)[0].strip("[]"))
            if ts_name:
                pairing.add(h.identity_key, h.device_name)
                needs_code = False
                log.info("paired %s without a code: it is the owner's own Tailscale device %s",
                         h.device_name, ts_name)
        if needs_code:
            reason = pairing.pairing_blocked_reason()
            if reason:
                self._fail(reason)
                return
        ephemeral = crypto.Ephemeral()
        server_identity = self.controller.identity
        self.transcript = crypto.transcript(h.ephemeral_key, ephemeral.public_key, h.identity_key,
                                            server_identity.public_key)
        if needs_code:
            # Same code for this device for 10 minutes: the person may leave the app to look it up.
            self.pairing_code = self.controller.code_for(h.identity_key)
            self.controller.show_pairing_code(self.pairing_code, h.device_name)
        ack = HelloAck(version=PROTOCOL_VERSION, host_name=self.controller.host_name,
                       host_id=self.controller.host_id, ephemeral_key=ephemeral.public_key,
                       identity_key=server_identity.public_key, signature=server_identity.sign(self.transcript),
                       needs_code=needs_code)
        self.framed.send(MessageType.HELLO_ACK, ack.encode())
        self.framed.channel = crypto.channel(ephemeral, h.ephemeral_key, self.transcript, self.pairing_code,
                                             is_server=True)
        self.phase = "awaiting_auth"
        log.info("%s (%s) says hello: %dx%d @%d fps, density %s, %s", h.device_name, self.framed.peer,
                 h.screen_pixel_width, h.screen_pixel_height, h.max_fps, h.density,
                 "needs code" if needs_code else "paired")
        # The person types the code on the device; give them a few minutes.
        self._timeout = asyncio.get_running_loop().call_later(300 if needs_code else 20, self._auth_timeout)

    def _auth_timeout(self) -> None:
        if self.phase == "awaiting_auth":
            log.info("%s: no auth, closing", self.device_name)
            self.framed.close()

    def _handle_auth(self, signature: bytes) -> None:
        assert self.hello is not None
        if self._timeout:
            self._timeout.cancel()
        if not crypto.Identity.verify(signature, self.transcript, self.hello.identity_key):
            self._fail("The device's identity could not be verified.")
            return
        if self.pairing_code is not None:
            self.controller.pairing.add(self.hello.identity_key, self.hello.device_name)
            self.controller.hide_pairing_code()
            log.info("paired %s (%s)", self.hello.device_name, crypto.Identity.fingerprint(self.hello.identity_key))
        self.framed.on_decrypt_failure = None
        _remember_trusted_ip(self.framed.peer.rsplit(":", 1)[0].strip("[]"), self.hello.device_name)
        self.phase = "streaming"
        self.controller.viewer_connected(self)

    def _decrypt_failed(self) -> None:
        if self.phase == "awaiting_auth" and self.pairing_code is not None:
            self.controller.pairing.record_failure()
            self.controller.hide_pairing_code()
            self._fail("Wrong code.")
        else:
            self.framed.close()

    def _fail(self, reason: str) -> None:
        log.info("refusing %s: %s", self.device_name, reason)
        self.framed.send_final(MessageType.AUTH_FAILED, encode_auth_failed(reason))
        self.framed._finish(None)

    def _closed(self, error: Optional[Exception]) -> None:
        _ = self.phase
        self.phase = "ended"
        if self._timeout:
            self._timeout.cancel()
        if error:
            log.info("%s closed: %r", self.device_name, error)
        self.controller.session_ended(self)


def _remember_trusted_ip(ip: str, device: str) -> None:
    """Note that `ip` just authenticated as a paired device. Deck reads this file (Deck auto-pairing)."""
    try:
        import json as _json
        import time as _time
        from .config import state_dir
        path = state_dir() / "trusted-ips.json"
        try:
            data = _json.loads(path.read_text())
        except (OSError, ValueError):
            data = {}
        now = _time.time()
        data = {k: v for k, v in data.items() if now - float(v.get("ts", 0)) < 7 * 86400}
        data[ip.removeprefix("::ffff:")] = {"device": device, "ts": now}
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp = path.with_suffix(".tmp")
        tmp.write_text(_json.dumps(data))
        tmp.chmod(0o600)
        tmp.replace(path)
    except Exception as e:  # never break a session over this
        log.debug("trusted-ips: %s", e)
