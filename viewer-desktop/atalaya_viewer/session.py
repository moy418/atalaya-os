"""One connection to a host: handshake, pairing, video/audio decode and input, on a background asyncio thread.

The UI thread reads `state`, `latest_frame()` and calls the send_* methods; everything else runs here.
"""
from __future__ import annotations

import asyncio
import json
import struct
import threading
import time
from dataclasses import dataclass
from typing import Callable, Optional

import av

from atalaya_host import crypto
from atalaya_host import protocol as P
from atalaya_host.audio import AudioPacket
from atalaya_host.protocol import MessageType as T
from atalaya_host.video import VideoPacket, avcc_to_nals, nals_to_annexb

from .store import Store


@dataclass
class Target:
    name: str
    address: str
    port: int


class Session:
    CONNECTING, NEEDS_CODE, STREAMING, FAILED, CLOSED = "connecting", "needs_code", "streaming", "failed", "closed"

    def __init__(self, store: Store, target: Target, device_name: str, size: tuple[int, int], density: float,
                 audio: bool, on_clipboard: Callable[[str], None]):
        self.store = store
        self.target = target
        self.device_name = device_name
        self.size = size
        self.density = density
        self.audio_wanted = audio
        self.on_clipboard = on_clipboard
        self.state = self.CONNECTING
        self.error = ""
        self.host_name = target.name
        self.host_id = ""
        self.fps = 0.0
        self.rtt_ms: Optional[float] = None
        self.locked = False
        self.text_focus = False
        self._frame = None
        self._frame_seq = 0
        self._lock = threading.Lock()
        self._loop = asyncio.new_event_loop()
        self._thread = threading.Thread(target=self._run, name="atalaya-session", daemon=True)
        self._code_future: Optional[asyncio.Future] = None
        self._writer: Optional[asyncio.StreamWriter] = None
        self._channel = None
        self._decoder = av.CodecContext.create("h264", "r")
        self._audio_decoder = None
        self._resampler = None
        self._audio_out: list[bytes] = []
        self._frames_in_second = 0
        self._second_started = time.monotonic()
        self._started_stream = False
        self._closing = False

    # ------------------------------------------------------------------ UI-thread API
    def start(self) -> None:
        self._thread.start()

    def close(self) -> None:
        self._closing = True
        def _shut():
            if self._writer is not None:
                self._writer.close()
            for t in asyncio.all_tasks(self._loop):
                t.cancel()
        try:
            self._loop.call_soon_threadsafe(_shut)
        except RuntimeError:
            pass

    def submit_code(self, code: str) -> None:
        fut = self._code_future
        if fut is not None:
            self._loop.call_soon_threadsafe(lambda: fut.done() or fut.set_result(code))

    def latest_frame(self):
        with self._lock:
            return self._frame, self._frame_seq

    def take_audio(self) -> list[bytes]:
        with self._lock:
            out, self._audio_out = self._audio_out, []
        return out

    def send_input(self, event: dict) -> None:
        self._send_threadsafe(T.INPUT, json.dumps(event, separators=(",", ":")).encode())

    def send_screen_size(self, w: int, h: int) -> None:
        self.size = (w, h)
        self._send_threadsafe(T.SCREEN_SIZE, P.ScreenSize(w, h, self.density).encode())

    def send_clipboard(self, text: str) -> None:
        self._send_threadsafe(T.CLIPBOARD, P.encode_clipboard(text))

    def send_audio_enabled(self, on: bool) -> None:
        self.audio_wanted = on
        self._send_threadsafe(T.AUDIO_CONTROL, json.dumps({"enabled": on}).encode())

    def _send_threadsafe(self, type_byte: int, payload: bytes) -> None:
        if self.state != self.STREAMING:
            return
        try:
            self._loop.call_soon_threadsafe(lambda: self._send_now(type_byte, payload))
        except RuntimeError:
            pass

    # ------------------------------------------------------------------ network thread
    def _run(self) -> None:
        asyncio.set_event_loop(self._loop)
        try:
            self._loop.run_until_complete(self._main())
        except asyncio.CancelledError:
            pass
        except Exception as e:  # noqa: BLE001 - shown to the person
            if not self._closing:
                self._fail(str(e) or e.__class__.__name__)
        finally:
            if self.state not in (self.FAILED,):
                self.state = self.CLOSED
            self._loop.close()

    def _fail(self, message: str) -> None:
        self.error = message
        self.state = self.FAILED

    def _send_now(self, type_byte: int, payload: bytes = b"") -> None:
        if self._writer is None or self._writer.is_closing():
            return
        body = payload if P.is_plaintext(type_byte) else self._channel.seal(type_byte, payload)
        self._writer.write(P.encode_frame(type_byte, body))

    async def _read_frame(self, reader) -> tuple[int, bytes]:
        length, type_byte = P.HEADER.unpack(await reader.readexactly(5))
        payload = await reader.readexactly(length)
        if not P.is_plaintext(type_byte):
            payload = self._channel.open(type_byte, payload)
        return type_byte, payload

    async def _main(self) -> None:
        try:
            reader, self._writer = await asyncio.wait_for(
                asyncio.open_connection(self.target.address, self.target.port), 8)
        except (OSError, asyncio.TimeoutError):
            self._fail("connect")
            return
        identity = crypto.Identity.load_or_create(self.store.identity_path)
        ephemeral = crypto.Ephemeral()
        w, h = self.size
        hello = {"version": P.PROTOCOL_VERSION, "deviceName": self.device_name,
                 "ephemeralKey": P.b64(ephemeral.public_key), "identityKey": P.b64(identity.public_key),
                 "screenPixelWidth": w, "screenPixelHeight": h, "maxFPS": 60, "codecs": ["h264"],
                 "density": self.density, "deviceKind": "desktop",
                 "audioCodecs": ["opus"] if self.audio_wanted else None}
        self._writer.write(P.encode_frame(T.HELLO, P.dumps(hello)))
        type_byte, payload = await asyncio.wait_for(self._read_frame(reader), 10)
        if type_byte == T.AUTH_FAILED:
            self._fail(P.loads(payload).get("reason", "auth"))
            return
        if type_byte != T.HELLO_ACK:
            self._fail("protocol")
            return
        ack = P.HelloAck.decode(payload)
        transcript = crypto.transcript(ephemeral.public_key, ack.ephemeral_key, identity.public_key, ack.identity_key)
        if not crypto.Identity.verify(ack.signature, transcript, ack.identity_key):
            self._fail("signature")
            return
        pinned = self.store.pinned(ack.host_id)
        if pinned and pinned != P.b64(ack.identity_key) and not ack.needs_code:
            self._fail("key-changed")
            return
        self.host_name, self.host_id = ack.host_name, ack.host_id
        code = None
        if ack.needs_code:
            self._code_future = self._loop.create_future()
            self.state = self.NEEDS_CODE
            code = await self._code_future
            self._code_future = None
            self.state = self.CONNECTING
        self._channel = crypto.channel(ephemeral, ack.ephemeral_key, transcript, code, is_server=False)
        self._send_now(T.AUTH, P.encode_auth(identity.sign(transcript)))

        ping_seq, pings, last_ping = 0, {}, 0.0
        while True:
            try:
                type_byte, payload = await asyncio.wait_for(self._read_frame(reader), 15)
            except asyncio.TimeoutError:
                self._fail("timeout")
                return
            except (asyncio.IncompleteReadError, ConnectionError):
                if not self._closing:
                    self._fail("closed")
                return
            now = time.monotonic()
            if type_byte == T.AUTH_FAILED:
                self._fail(P.loads(payload).get("reason", "auth"))
                return
            if type_byte == T.SESSION_CONFIG:
                cfg = P.SessionConfig.decode(payload)
                self.store.pin(ack.host_id, P.b64(ack.identity_key))
                if cfg.audio_codec == "opus" and self._audio_decoder is None:
                    self._audio_decoder = av.CodecContext.create("opus", "r")
                    self._resampler = av.AudioResampler(format="s16", layout="stereo", rate=48000)
                self.state = self.STREAMING
                self._send_now(T.REQUEST_KEYFRAME)
            elif type_byte == T.VIDEO:
                self._on_video(VideoPacket.decode(payload))
            elif type_byte == T.AUDIO:
                self._on_audio(AudioPacket.decode(payload))
            elif type_byte == T.PONG:
                seq = struct.unpack(">Q", payload[:8])[0]
                if seq in pings:
                    self.rtt_ms = (now - pings.pop(seq)) * 1000
            elif type_byte == T.CLIPBOARD:
                try:
                    self.on_clipboard(P.decode_clipboard(payload))
                except Exception:  # noqa: BLE001
                    pass
            elif type_byte == T.LOCK_STATE:
                try:
                    self.locked = bool(P.loads(payload).get("locked"))
                except Exception:  # noqa: BLE001
                    pass
            elif type_byte == T.TEXT_FOCUS:
                try:
                    self.text_focus = bool(P.loads(payload).get("focused"))
                except Exception:  # noqa: BLE001
                    pass
            if self.state == self.STREAMING and now - last_ping > 1.0:
                ping_seq += 1
                pings[ping_seq] = now
                last_ping = now
                self._send_now(T.PING, struct.pack(">Q", ping_seq))
            if self._writer is not None:
                await self._writer.drain()

    def _on_video(self, pkt: VideoPacket) -> None:
        if not self._started_stream:
            if not pkt.is_keyframe:
                return
            self._started_stream = True
        data = b""
        if pkt.is_keyframe and pkt.parameter_sets:
            data += nals_to_annexb(pkt.parameter_sets)
        data += nals_to_annexb(avcc_to_nals(pkt.sample_data))
        try:
            frames = self._decoder.decode(av.Packet(data))
        except av.error.FFmpegError:
            self._started_stream = False
            self._send_now(T.REQUEST_KEYFRAME)
            return
        for f in frames:
            with self._lock:
                self._frame = f
                self._frame_seq += 1
            self._frames_in_second += 1
        now = time.monotonic()
        if now - self._second_started >= 1.0:
            self.fps = self._frames_in_second / (now - self._second_started)
            self._frames_in_second = 0
            self._second_started = now

    def _on_audio(self, pkt: AudioPacket) -> None:
        if self._audio_decoder is None or not self.audio_wanted:
            return
        try:
            for f in self._audio_decoder.decode(av.Packet(pkt.payload)):
                for r in self._resampler.resample(f):
                    with self._lock:
                        self._audio_out.append(bytes(r.planes[0])[: r.samples * 4])
                        if len(self._audio_out) > 25:  # never let audio lag behind: drop the oldest
                            del self._audio_out[:-10]
        except av.error.FFmpegError:
            pass
