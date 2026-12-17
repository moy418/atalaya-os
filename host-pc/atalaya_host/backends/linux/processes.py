"""Child processes: bin/atalaya-helper for screen capture and the virtual pointer, and the audio capture."""
from __future__ import annotations

import asyncio
import logging
import shutil
import time
from typing import Optional

from ...audio import (AUDIO_CHANNELS, AUDIO_FRAME_MS, AUDIO_FRAME_SAMPLES, AUDIO_PCM_FRAME_BYTES,
                      AUDIO_SAMPLE_RATE, AudioPacket, OpusEncoder)
from ...video import H264Packetizer
from ..base import AudioSink, PacketSink, StreamPlan, bitrate_for
from .hypr import HELPER, RECORD

log = logging.getLogger("atalaya.linux")


# ---------------------------------------------------------------------------------------------
# helper processes

class CaptureProcess:
    def __init__(self, plan: StreamPlan, sink: PacketSink, on_exit):
        self.plan = plan
        self.sink = sink
        self.on_exit = on_exit
        self.proc: Optional[asyncio.subprocess.Process] = None
        self.packetizer = H264Packetizer()
        self._reader: Optional[asyncio.Task] = None
        self._stderr: Optional[asyncio.Task] = None
        self.stopping = False
        self.frames = 0

    async def start(self) -> None:
        p = self.plan
        bitrate = bitrate_for(p.width, p.height, p.fps)
        self.proc = await asyncio.create_subprocess_exec(
            str(HELPER), "capture", "--output", p.target, "--width", str(p.width), "--height", str(p.height),
            "--fps", str(p.fps), "--bitrate", str(bitrate),
            stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE,
            limit=64 * 1024 * 1024)
        self._reader = asyncio.get_running_loop().create_task(self._read())
        self._stderr = asyncio.get_running_loop().create_task(self._log())

    async def _read(self) -> None:
        assert self.proc and self.proc.stdout
        out = self.proc.stdout
        try:
            while True:
                header = await out.readexactly(RECORD.size)
                length, flags, pts = RECORD.unpack(header)
                data = await out.readexactly(length - 9)
                packet = self.packetizer.packetize(data, pts, key_hint=bool(flags & 1))
                if packet is not None:
                    self.frames += 1
                    self.sink(packet)
        except asyncio.IncompleteReadError:
            pass
        rc = await self.proc.wait()
        if not self.stopping:
            log.warning("capture helper exited with %s", rc)
            self.on_exit(rc)

    async def _log(self) -> None:
        assert self.proc and self.proc.stderr
        async for line in self.proc.stderr:
            log.info("%s", line.decode(errors="replace").rstrip())

    def request_keyframe(self) -> None:
        if self.proc and self.proc.stdin and not self.proc.stdin.is_closing():
            self.proc.stdin.write(b"k")

    async def stop(self) -> None:
        self.stopping = True
        if not self.proc:
            return
        if self.proc.returncode is None:
            try:
                assert self.proc.stdin
                self.proc.stdin.write(b"q")
                await self.proc.stdin.drain()
            except (BrokenPipeError, ConnectionResetError):
                pass
            try:
                await asyncio.wait_for(self.proc.wait(), 2)
            except asyncio.TimeoutError:
                self.proc.kill()
                await self.proc.wait()
        for t in (self._reader, self._stderr):
            if t:
                t.cancel()


class PointerProcess:
    """Buttons and scrolling through a wlr virtual pointer."""

    def __init__(self, output: str):
        self.output = output
        self.proc: Optional[asyncio.subprocess.Process] = None

    async def start(self) -> None:
        self.proc = await asyncio.create_subprocess_exec(
            str(HELPER), "pointer", "--output", self.output, stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE, stderr=None)
        assert self.proc.stdout
        line = await asyncio.wait_for(self.proc.stdout.readline(), 5)
        if line.strip() != b"ready":
            raise RuntimeError("virtual pointer helper failed to start")

    def send(self, line: str) -> None:
        if self.proc and self.proc.stdin and self.proc.returncode is None:
            self.proc.stdin.write((line + "\n").encode())

    @property
    def alive(self) -> bool:
        return self.proc is not None and self.proc.returncode is None

    async def stop(self) -> None:
        if self.proc and self.proc.returncode is None:
            self.send("q")
            try:
                await asyncio.wait_for(self.proc.wait(), 2)
            except asyncio.TimeoutError:
                self.proc.kill()


def _audio_capture_command() -> list[str]:
    if shutil.which("parec"):
        return [
            "parec", "-d", "@DEFAULT_MONITOR@", "--raw", "--format=s16le",
            f"--rate={AUDIO_SAMPLE_RATE}", f"--channels={AUDIO_CHANNELS}",
            f"--latency-msec={AUDIO_FRAME_MS}", f"--process-time-msec={AUDIO_FRAME_MS}",
            "--client-name=Atalaya", "--stream-name=Atalaya Audio",
        ]
    if shutil.which("pw-record"):
        return [
            "pw-record", "-P", "stream.capture.sink=true", "--raw", "--format", "s16",
            "--rate", str(AUDIO_SAMPLE_RATE), "--channels", str(AUDIO_CHANNELS),
            "--latency", f"{AUDIO_FRAME_MS}ms", "-",
        ]
    raise RuntimeError("neither parec nor pw-record is available")


class AudioCaptureProcess:
    """Captures the default PipeWire/PulseAudio sink monitor as 48 kHz stereo PCM and encodes Opus frames."""

    def __init__(self, sink: AudioSink, on_exit):
        self.sink = sink
        self.on_exit = on_exit
        self.proc: Optional[asyncio.subprocess.Process] = None
        self._reader: Optional[asyncio.Task] = None
        self._stderr: Optional[asyncio.Task] = None
        self.stopping = False
        self.frames = 0

    async def start(self) -> None:
        cmd = _audio_capture_command()
        self.proc = await asyncio.create_subprocess_exec(
            *cmd,
            stdin=asyncio.subprocess.DEVNULL,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
            limit=1024 * 1024,
        )
        log.info("audio capture started: %s", cmd[0])
        self._reader = asyncio.get_running_loop().create_task(self._read())
        self._stderr = asyncio.get_running_loop().create_task(self._log())

    async def _read(self) -> None:
        assert self.proc and self.proc.stdout
        out = self.proc.stdout
        encoder = OpusEncoder(sample_rate=AUDIO_SAMPLE_RATE, channels=AUDIO_CHANNELS,
                              frame_samples=AUDIO_FRAME_SAMPLES, low_delay=True)
        seq = 0
        try:
            while True:
                pcm = await out.readexactly(AUDIO_PCM_FRAME_BYTES)
                pts = time.monotonic_ns() // 1000
                payload = encoder.encode(pcm)
                self.frames += 1
                self.sink(AudioPacket(0, seq, pts, payload))
                seq = (seq + 1) & 0xFFFFFFFF
        except asyncio.IncompleteReadError:
            pass
        finally:
            encoder.close()
        rc = await self.proc.wait()
        if not self.stopping:
            log.warning("audio capture exited with %s", rc)
            self.on_exit(rc)

    async def _log(self) -> None:
        assert self.proc and self.proc.stderr
        async for line in self.proc.stderr:
            log.debug("audio: %s", line.decode(errors="replace").rstrip())

    async def stop(self) -> None:
        self.stopping = True
        if not self.proc:
            return
        if self.proc.returncode is None:
            self.proc.terminate()
            try:
                await asyncio.wait_for(self.proc.wait(), 2)
            except asyncio.TimeoutError:
                self.proc.kill()
                await self.proc.wait()
        for t in (self._reader, self._stderr):
            if t:
                t.cancel()
