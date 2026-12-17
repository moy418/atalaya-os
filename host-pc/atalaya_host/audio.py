"""AudioPacket wire format and libopus ctypes bindings (48 kHz stereo, 20 ms frames)."""
from __future__ import annotations

import ctypes
import ctypes.util
import struct
from dataclasses import dataclass
from typing import Any, Optional

AUDIO_SAMPLE_RATE = 48000
AUDIO_CHANNELS = 2
AUDIO_FRAME_MS = 20
AUDIO_FRAME_SAMPLES = AUDIO_SAMPLE_RATE * AUDIO_FRAME_MS // 1000   # 960
AUDIO_PCM_FRAME_BYTES = AUDIO_FRAME_SAMPLES * AUDIO_CHANNELS * 2   # 3840 (s16le)
AUDIO_BITRATE = 192000
AUDIO_HEADER = struct.Struct(">BIQ")

OPUS_OK = 0
OPUS_APPLICATION_AUDIO = 2049
OPUS_APPLICATION_RESTRICTED_LOWDELAY = 2051
OPUS_SET_BITRATE_REQUEST = 4002
OPUS_SET_COMPLEXITY_REQUEST = 4010
OPUS_GET_LOOKAHEAD_REQUEST = 4027

_MAX_OPUS_PACKET = 4000
_libopus: Optional[Any] = None
_libopus_checked = False


@dataclass
class AudioPacket:
    """Encrypted audio frame payload: u8 flags | u32 BE seq | u64 BE pts µs | raw Opus frame."""
    flags: int
    seq: int
    pts_micros: int
    payload: bytes

    def encode(self) -> bytes:
        return AUDIO_HEADER.pack(
            self.flags & 0xFF,
            self.seq & 0xFFFFFFFF,
            self.pts_micros & 0xFFFFFFFFFFFFFFFF,
        ) + self.payload

    @classmethod
    def decode(cls, data: bytes) -> "AudioPacket":
        if len(data) < AUDIO_HEADER.size:
            raise ValueError("truncated audio packet")
        flags, seq, pts = AUDIO_HEADER.unpack_from(data, 0)
        return cls(flags, seq, pts, data[AUDIO_HEADER.size:])


class OpusError(RuntimeError):
    pass


def _load_libopus() -> Optional[Any]:
    global _libopus, _libopus_checked
    if _libopus_checked:
        return _libopus
    _libopus_checked = True
    candidates = ["/usr/lib/libopus.so", "libopus.so.0", "libopus.so"]
    found = ctypes.util.find_library("opus")
    if found:
        candidates.append(found)
    for name in candidates:
        try:
            lib = ctypes.CDLL(name)
        except OSError:
            continue
        lib.opus_strerror.argtypes = [ctypes.c_int]
        lib.opus_strerror.restype = ctypes.c_char_p

        lib.opus_encoder_create.argtypes = [ctypes.c_int32, ctypes.c_int, ctypes.c_int, ctypes.POINTER(ctypes.c_int)]
        lib.opus_encoder_create.restype = ctypes.c_void_p
        lib.opus_encode.argtypes = [
            ctypes.c_void_p,
            ctypes.POINTER(ctypes.c_int16),
            ctypes.c_int,
            ctypes.POINTER(ctypes.c_ubyte),
            ctypes.c_int32,
        ]
        lib.opus_encode.restype = ctypes.c_int32
        lib.opus_encoder_destroy.argtypes = [ctypes.c_void_p]
        lib.opus_encoder_destroy.restype = None
        # Variadic C function: leave argtypes unset.
        lib.opus_encoder_ctl.restype = ctypes.c_int

        lib.opus_decoder_create.argtypes = [ctypes.c_int32, ctypes.c_int, ctypes.POINTER(ctypes.c_int)]
        lib.opus_decoder_create.restype = ctypes.c_void_p
        lib.opus_decode.argtypes = [
            ctypes.c_void_p,
            ctypes.POINTER(ctypes.c_ubyte),
            ctypes.c_int32,
            ctypes.POINTER(ctypes.c_int16),
            ctypes.c_int,
            ctypes.c_int,
        ]
        lib.opus_decode.restype = ctypes.c_int
        lib.opus_decoder_destroy.argtypes = [ctypes.c_void_p]
        lib.opus_decoder_destroy.restype = None
        _libopus = lib
        return lib
    return None


def opus_available() -> bool:
    return _load_libopus() is not None


def _require_libopus() -> Any:
    lib = _load_libopus()
    if lib is None:
        raise OpusError("libopus is not available")
    return lib


def _opus_strerror(lib: Any, code: int) -> str:
    msg = lib.opus_strerror(code)
    return msg.decode("utf-8", "replace") if msg else f"error {code}"


class OpusEncoder:
    """Thin ctypes wrapper around libopus OpusEncoder for low-latency s16le PCM -> Opus."""

    def __init__(
        self,
        sample_rate: int = AUDIO_SAMPLE_RATE,
        channels: int = AUDIO_CHANNELS,
        frame_samples: int = AUDIO_FRAME_SAMPLES,
        bitrate: int = AUDIO_BITRATE,
        complexity: int = 10,
        low_delay: bool = True,
    ) -> None:
        lib = _require_libopus()
        self.lib = lib
        self.sample_rate = sample_rate
        self.channels = channels
        self.frame_samples = frame_samples
        self.pcm_bytes = frame_samples * channels * 2
        application = OPUS_APPLICATION_RESTRICTED_LOWDELAY if low_delay else OPUS_APPLICATION_AUDIO
        err = ctypes.c_int(0)
        st = lib.opus_encoder_create(sample_rate, channels, application, ctypes.byref(err))
        if not st or err.value != OPUS_OK:
            raise OpusError(f"opus_encoder_create failed: {_opus_strerror(lib, err.value)}")
        self._st: Optional[int] = int(st)
        self._out_buf = (ctypes.c_ubyte * _MAX_OPUS_PACKET)()
        try:
            self._ctl_int(OPUS_SET_BITRATE_REQUEST, bitrate)
            self._ctl_int(OPUS_SET_COMPLEXITY_REQUEST, complexity)
        except Exception:
            self.close()
            raise

    def _ctl_int(self, req: int, value: int) -> None:
        assert self._st is not None
        rc = self.lib.opus_encoder_ctl(ctypes.c_void_p(self._st), ctypes.c_int(req), ctypes.c_int(value))
        if rc != OPUS_OK:
            raise OpusError(f"opus_encoder_ctl({req}) failed: {_opus_strerror(self.lib, rc)}")

    def lookahead(self) -> int:
        if self._st is None:
            raise OpusError("encoder is closed")
        val = ctypes.c_int(0)
        rc = self.lib.opus_encoder_ctl(
            ctypes.c_void_p(self._st),
            ctypes.c_int(OPUS_GET_LOOKAHEAD_REQUEST),
            ctypes.byref(val),
        )
        if rc != OPUS_OK:
            raise OpusError(f"opus_encoder_ctl(GET_LOOKAHEAD) failed: {_opus_strerror(self.lib, rc)}")
        return int(val.value)

    def encode(self, pcm: bytes) -> bytes:
        if self._st is None:
            raise OpusError("encoder is closed")
        if len(pcm) != self.pcm_bytes:
            raise ValueError(f"expected {self.pcm_bytes} PCM bytes, got {len(pcm)}")
        pcm_ptr = ctypes.cast(ctypes.c_char_p(pcm), ctypes.POINTER(ctypes.c_int16))
        n = self.lib.opus_encode(
            ctypes.c_void_p(self._st),
            pcm_ptr,
            self.frame_samples,
            self._out_buf,
            _MAX_OPUS_PACKET,
        )
        if n < 0:
            raise OpusError(f"opus_encode failed: {_opus_strerror(self.lib, n)}")
        return bytes(self._out_buf[:n])

    def close(self) -> None:
        st, self._st = self._st, None
        if st is not None:
            self.lib.opus_encoder_destroy(ctypes.c_void_p(st))

    def __del__(self) -> None:
        self.close()


class OpusDecoder:
    """Thin ctypes wrapper around libopus OpusDecoder for Opus -> s16le PCM."""

    def __init__(
        self,
        sample_rate: int = AUDIO_SAMPLE_RATE,
        channels: int = AUDIO_CHANNELS,
        frame_samples: int = AUDIO_FRAME_SAMPLES,
    ) -> None:
        lib = _require_libopus()
        self.lib = lib
        self.sample_rate = sample_rate
        self.channels = channels
        self.frame_samples = frame_samples
        err = ctypes.c_int(0)
        st = lib.opus_decoder_create(sample_rate, channels, ctypes.byref(err))
        if not st or err.value != OPUS_OK:
            raise OpusError(f"opus_decoder_create failed: {_opus_strerror(lib, err.value)}")
        self._st: Optional[int] = int(st)
        self._max_samples = max(frame_samples, sample_rate * 120 // 1000)
        self._pcm_buf = (ctypes.c_int16 * (self._max_samples * channels))()

    def decode(self, payload: Optional[bytes]) -> bytes:
        if self._st is None:
            raise OpusError("decoder is closed")
        if payload is None:
            pkt_ptr = ctypes.POINTER(ctypes.c_ubyte)()
            pkt_len = 0
            target_samples = self.frame_samples
        else:
            pkt_arr = (ctypes.c_ubyte * len(payload)).from_buffer_copy(payload)
            pkt_ptr = ctypes.cast(pkt_arr, ctypes.POINTER(ctypes.c_ubyte))
            pkt_len = len(payload)
            target_samples = self._max_samples
        samples = self.lib.opus_decode(
            ctypes.c_void_p(self._st),
            pkt_ptr,
            pkt_len,
            self._pcm_buf,
            target_samples,
            0,
        )
        if samples < 0:
            raise OpusError(f"opus_decode failed: {_opus_strerror(self.lib, samples)}")
        byte_count = samples * self.channels * 2
        return ctypes.string_at(self._pcm_buf, byte_count)

    def close(self) -> None:
        st, self._st = self._st, None
        if st is not None:
            self.lib.opus_decoder_destroy(ctypes.c_void_p(st))

    def __del__(self) -> None:
        self.close()
