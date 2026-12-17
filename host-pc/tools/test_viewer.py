#!/usr/bin/env python3
"""A minimal Atalaya viewer for testing hosts (the Mac host or this one).

hello -> helloAck (signature + TOFU pin) -> [pairing code] -> auth -> sessionConfig -> video.

Examples:
  tools/test_viewer.py 127.0.0.1 --seconds 10 --png /tmp/frame.png
  tools/test_viewer.py my-mac.local --code-cmd "ssh me@my-mac.local cat '~/Library/Application Support/Atalaya/pairing-code.txt'"
  tools/test_viewer.py 127.0.0.1 --input-script steps.jsonl      # one InputEvent JSON (Swift shape) per line
"""
from __future__ import annotations

import argparse
import asyncio
import json
import os
import statistics
import struct
import subprocess
import sys
import time
import wave
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from atalaya_host import crypto  # noqa: E402
from atalaya_host import protocol as P  # noqa: E402
from atalaya_host.audio import AUDIO_CHANNELS, AUDIO_SAMPLE_RATE, AudioPacket, OpusDecoder  # noqa: E402
from atalaya_host.protocol import MessageType as T  # noqa: E402
from atalaya_host.video import VideoPacket, avcc_to_nals, nals_to_annexb  # noqa: E402

STATE = Path(os.environ.get("ATALAYA_TEST_VIEWER_STATE", Path.home() / ".local/state/atalaya-test-viewer"))


class Viewer:
    def __init__(self, args):
        self.args = args
        self.identity = crypto.Identity.load_or_create(STATE / "identity.key")
        self.ephemeral = crypto.Ephemeral()
        self.channel: crypto.SecureChannel | None = None
        self.config: P.SessionConfig | None = None
        self.packets: list[tuple[float, VideoPacket]] = []
        self.audio_packets: list[tuple[float, AudioPacket]] = []
        self.audio_pcm = bytearray()
        self.audio_gaps = 0
        self._expected_audio_seq: int | None = None
        self._audio_decoder: OpusDecoder | None = None
        self.unexpected_audio = 0
        self.pings: dict[int, float] = {}
        self.rtts: list[float] = []
        self.events: list[str] = []
        self.clipboard: str | None = None

    async def send(self, type_byte: int, payload: bytes = b"") -> None:
        body = payload if P.is_plaintext(type_byte) else self.channel.seal(type_byte, payload)
        self.writer.write(P.encode_frame(type_byte, body))
        await self.writer.drain()

    async def read_frame(self) -> tuple[int, bytes]:
        length, type_byte = P.HEADER.unpack(await self.reader.readexactly(5))
        payload = await self.reader.readexactly(length)
        if not P.is_plaintext(type_byte):
            payload = self.channel.open(type_byte, payload)
        return type_byte, payload

    async def get_code(self) -> str:
        a = self.args
        if a.code:
            return a.code
        for _ in range(60):
            text = ""
            if a.code_cmd:
                text = subprocess.run(a.code_cmd, shell=True, capture_output=True, text=True).stdout
            elif a.code_file and Path(a.code_file).exists():
                text = Path(a.code_file).read_text()
            text = text.strip()
            if len(text) == 6 and text.isdigit():
                return text
            await asyncio.sleep(0.5)
        raise SystemExit("no pairing code available")

    async def run(self) -> int:
        a = self.args
        t0 = time.monotonic()
        self.reader, self.writer = await asyncio.open_connection(a.host, a.port)
        hello = P.Hello(version=P.PROTOCOL_VERSION, device_name=a.name, ephemeral_key=self.ephemeral.public_key,
                        identity_key=self.identity.public_key, screen_pixel_width=a.width,
                        screen_pixel_height=a.height, max_fps=a.fps, codecs=["h264", "hevc"], density=a.density,
                        audio_codecs=(["opus"] if a.audio else None))
        if a.household:
            from atalaya_host import household
            key = household.load_key()
            assert key, "no household key"
            hello.household_proof = household.hello_proof(key, self.ephemeral.public_key, self.identity.public_key)
        await self.send(T.HELLO, hello.encode())
        type_byte, payload = await self.read_frame()
        if type_byte == T.AUTH_FAILED:
            print("auth failed:", P.loads(payload)["reason"])
            return 2
        assert type_byte == T.HELLO_ACK, type_byte
        ack = P.HelloAck.decode(payload)
        transcript = crypto.transcript(self.ephemeral.public_key, ack.ephemeral_key, self.identity.public_key,
                                       ack.identity_key)
        if not crypto.Identity.verify(ack.signature, transcript, ack.identity_key):
            print("host signature INVALID")
            return 3
        pins_path = STATE / "pinned-hosts.json"
        pins = json.loads(pins_path.read_text()) if pins_path.exists() else {}
        pinned = pins.get(ack.host_id)
        if pinned and pinned != P.b64(ack.identity_key):
            print("host key changed since pairing!")
            return 3
        print(f"helloAck: host {ack.host_name!r} id {ack.host_id} key {crypto.Identity.fingerprint(ack.identity_key)} "
              f"needsCode={ack.needs_code} (signature ok)")
        code = None
        if ack.needs_code:
            code = await self.get_code()
            print("using pairing code", code)
        self.channel = crypto.channel(self.ephemeral, ack.ephemeral_key, transcript, code, is_server=False)
        await self.send(T.AUTH, P.encode_auth(self.identity.sign(transcript)))

        deadline = None
        script_task = None
        ping_seq = 0
        last_ping = 0.0
        while True:
            timeout = 10 if deadline is None else max(0.01, deadline - time.monotonic())
            try:
                type_byte, payload = await asyncio.wait_for(self.read_frame(), timeout)
            except asyncio.TimeoutError:
                if deadline is not None:
                    break
                print("timed out waiting for the host")
                return 4
            except asyncio.IncompleteReadError:
                print("connection closed by host")
                break
            now = time.monotonic()
            if type_byte == T.AUTH_FAILED:
                print("auth failed:", P.loads(payload)["reason"])
                return 2
            if type_byte == T.SESSION_CONFIG:
                self.config = P.SessionConfig.decode(payload)
                print(f"sessionConfig after {now - t0:.2f}s: {P.loads(payload)}")
                if a.audio and self.config.audio_codec == "opus" and self._audio_decoder is None:
                    self._audio_decoder = OpusDecoder(
                        sample_rate=self.config.audio_sample_rate or AUDIO_SAMPLE_RATE,
                        channels=self.config.audio_channels or AUDIO_CHANNELS,
                    )
                pins[ack.host_id] = P.b64(ack.identity_key)
                STATE.mkdir(parents=True, exist_ok=True)
                pins_path.write_text(json.dumps(pins, indent=2))
                await self.send(T.REQUEST_KEYFRAME)
                if deadline is None:
                    deadline = now + a.seconds
                    if a.input_script:
                        script_task = asyncio.create_task(self.play_script(a.input_script))
                    if a.clipboard_set is not None:
                        await self.send(T.CLIPBOARD, P.encode_clipboard(a.clipboard_set))
                    if a.clipboard_get:
                        await self.send(T.CLIPBOARD_REQUEST)
                    if a.resize:
                        asyncio.get_running_loop().call_later(a.seconds / 2, lambda: asyncio.ensure_future(
                            self.send(T.SCREEN_SIZE, P.ScreenSize(*map(int, a.resize.split("x")), a.density).encode())))
            elif type_byte == T.VIDEO:
                pkt = VideoPacket.decode(payload)
                self.packets.append((now, pkt))
            elif type_byte == T.AUDIO:
                if not a.audio:
                    self.unexpected_audio += 1
                    continue
                apkt = AudioPacket.decode(payload)
                if self._expected_audio_seq is not None:
                    delta = (apkt.seq - self._expected_audio_seq) & 0xFFFFFFFF
                    if 0 < delta < 10000:
                        self.audio_gaps += delta
                self._expected_audio_seq = (apkt.seq + 1) & 0xFFFFFFFF
                self.audio_packets.append((now, apkt))
                if self._audio_decoder is not None:
                    self.audio_pcm += self._audio_decoder.decode(apkt.payload)
            elif type_byte == T.PONG:
                seq = struct.unpack(">Q", payload[:8])[0]
                if seq in self.pings:
                    self.rtts.append((now - self.pings.pop(seq)) * 1000)
            elif type_byte == T.CLIPBOARD:
                self.clipboard = P.decode_clipboard(payload)
                print("clipboard from host:", repr(self.clipboard))
            else:
                name = T(type_byte).name if type_byte in T._value2member_map_ else type_byte
                self.events.append(f"{name}: {payload[:200]!r}")
            if deadline is not None and now - last_ping > 0.5:
                ping_seq += 1
                self.pings[ping_seq] = now
                last_ping = now
                await self.send(T.PING, struct.pack(">Q", ping_seq))
        if script_task:
            await script_task
        self.writer.close()
        if self._audio_decoder is not None:
            self._audio_decoder.close()
        self.report()
        if self.unexpected_audio:
            return 6
        if a.audio and not self.audio_packets:
            return 7
        return 0 if self.packets else 5

    async def play_script(self, path: str) -> None:
        for line in Path(path).read_text().splitlines():
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            if line.startswith("sleep "):
                await asyncio.sleep(float(line.split()[1]))
                continue
            await self.send(T.INPUT, line.encode())

    def report(self) -> None:
        a = self.args
        for e in self.events:
            print("event", e)
        if not self.packets:
            print("NO VIDEO")
            return
        times = [t for t, _ in self.packets]
        keys = [p for _, p in self.packets if p.is_keyframe]
        span = times[-1] - times[0] if len(times) > 1 else 0
        total = sum(len(p.sample_data) for _, p in self.packets)
        print(f"video: {len(self.packets)} packets, {len(keys)} keyframes, {span:.1f}s, "
              f"{(len(self.packets) - 1) / span if span else 0:.1f} fps, {total * 8 / span / 1e6 if span else 0:.2f} Mbps")
        if keys:
            print(f"first keyframe: {len(keys[0].sample_data)} bytes, parameter sets "
                  f"{[len(s) for s in keys[0].parameter_sets]} (types {[s[0] & 0x1f for s in keys[0].parameter_sets]})")
        if a.local_clock:
            # Same machine: the host's pts is CLOCK_MONOTONIC µs at capture, like time.monotonic().
            lat = [(t - p.pts_micros / 1e6) * 1000 for t, p in self.packets]
            print(f"capture->received latency: median {statistics.median(lat):.1f} ms, "
                  f"p95 {sorted(lat)[int(len(lat) * 0.95) - 1]:.1f} ms, max {max(lat):.1f} ms")
        if self.rtts:
            print(f"ping rtt: median {statistics.median(self.rtts):.1f} ms over {len(self.rtts)}")
        # Write an Annex B stream starting at the first keyframe, decode a frame with ffmpeg.
        stream = bytearray()
        started = False
        for _, p in self.packets:
            if p.is_keyframe:
                started = True
                stream += nals_to_annexb(p.parameter_sets)
            if started:
                stream += nals_to_annexb(avcc_to_nals(p.sample_data))
        if a.h264:
            Path(a.h264).write_bytes(stream)
        if a.png and stream:
            tmp = Path(a.png).with_suffix(".h264")
            tmp.write_bytes(stream)
            r = subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", str(tmp), "-vf", "select=eq(n\\,0)",
                                "-frames:v", "1", "-update", "1", a.png], capture_output=True, text=True)
            if not a.h264:
                tmp.unlink()
            print("decoded frame ->", a.png if r.returncode == 0 else f"ffmpeg failed: {r.stderr.strip()}")
        if self.unexpected_audio:
            print(f"ERROR: received {self.unexpected_audio} unexpected audio packets without --audio")
        if a.audio:
            self._report_audio()

    def _report_audio(self) -> None:
        a = self.args
        if not self.audio_packets:
            print("NO AUDIO")
            return
        times = [t for t, _ in self.audio_packets]
        span = times[-1] - times[0] if len(times) > 1 else 0
        total_bytes = sum(len(p.payload) for _, p in self.audio_packets)
        kbps = (total_bytes * 8 / span / 1e3) if span > 0 else 0.0
        samples = len(self.audio_pcm) // 2
        peak = 0
        if samples:
            peak = max(abs(s) for (s,) in struct.iter_unpack("<h", self.audio_pcm))
        print(f"audio: {len(self.audio_packets)} packets, {span:.2f}s, {kbps:.1f} kbps, "
              f"gaps={self.audio_gaps}, decoded_bytes={len(self.audio_pcm)}, peak={peak}/32767")
        if a.local_clock:
            lat = [(t - p.pts_micros / 1e6) * 1000 for t, p in self.audio_packets]
            print(f"audio capture->received latency: median {statistics.median(lat):.1f} ms, "
                  f"p95 {sorted(lat)[max(0, int(len(lat) * 0.95) - 1)]:.1f} ms, max {max(lat):.1f} ms")
        if a.wav and self.audio_pcm:
            wav_path = Path(a.wav)
            wav_path.parent.mkdir(parents=True, exist_ok=True)
            rate = (self.config.audio_sample_rate if self.config else None) or AUDIO_SAMPLE_RATE
            ch = (self.config.audio_channels if self.config else None) or AUDIO_CHANNELS
            with wave.open(str(wav_path), "wb") as wf:
                wf.setnchannels(ch)
                wf.setsampwidth(2)
                wf.setframerate(rate)
                wf.writeframes(self.audio_pcm)
            print("decoded audio ->", wav_path)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("host")
    ap.add_argument("--port", type=int, default=P.DEFAULT_PORT)
    ap.add_argument("--name", default="atalaya-host test client")
    ap.add_argument("--width", type=int, default=2556)
    ap.add_argument("--height", type=int, default=1179)
    ap.add_argument("--fps", type=int, default=60)
    ap.add_argument("--density", type=float, default=2.0)
    ap.add_argument("--seconds", type=float, default=5)
    ap.add_argument("--household", action="store_true", help="send the household-key proof (no pairing code)")
    ap.add_argument("--code")
    ap.add_argument("--code-cmd")
    ap.add_argument("--code-file")
    ap.add_argument("--png")
    ap.add_argument("--h264")
    ap.add_argument("--input-script")
    ap.add_argument("--clipboard-set")
    ap.add_argument("--clipboard-get", action="store_true")
    ap.add_argument("--resize", help="send a screenSize WxH halfway through")
    ap.add_argument("--local-clock", action="store_true", help="host runs on this machine: report latency")
    ap.add_argument("--audio", action="store_true", help="advertise Opus audio support and decode audio packets")
    ap.add_argument("--wav", help="write decoded PCM audio to a WAV file (requires --audio)")
    return asyncio.run(Viewer(ap.parse_args()).run())


if __name__ == "__main__":
    sys.exit(main())
