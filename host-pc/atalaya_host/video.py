"""VideoPacket (AtalayaKit/VideoPacket.swift) and Annex B -> AVCC conversion for H.264.

VideoPacket: u8 flags (bit0 key) | u64 BE pts µs | u8 n | n x (u16 BE len, parameter set) | AVCC NAL units.
Parameter sets (SPS, PPS, without start codes) ride on keyframes only.
"""
from __future__ import annotations

import struct
from dataclasses import dataclass, field
from typing import Optional

NAL_SLICE = 1
NAL_IDR = 5
NAL_SEI = 6
NAL_SPS = 7
NAL_PPS = 8
NAL_AUD = 9


@dataclass
class VideoPacket:
    is_keyframe: bool
    pts_micros: int
    parameter_sets: list[bytes] = field(default_factory=list)
    sample_data: bytes = b""

    def encode(self) -> bytes:
        sets = self.parameter_sets[:255]
        parts = [struct.pack(">BQB", 1 if self.is_keyframe else 0, self.pts_micros & 0xFFFFFFFFFFFFFFFF, len(sets))]
        for p in sets:
            parts.append(struct.pack(">H", len(p)))
            parts.append(p)
        parts.append(self.sample_data)
        return b"".join(parts)

    @classmethod
    def decode(cls, data: bytes) -> "VideoPacket":
        if len(data) < 10:
            raise ValueError("truncated video packet")
        flags, pts, count = struct.unpack_from(">BQB", data, 0)
        off = 10
        sets = []
        for _ in range(count):
            if off + 2 > len(data):
                raise ValueError("truncated parameter set")
            (n,) = struct.unpack_from(">H", data, off)
            off += 2
            if off + n > len(data):
                raise ValueError("truncated parameter set")
            sets.append(data[off:off + n])
            off += n
        return cls(bool(flags & 1), pts, sets, data[off:])


def split_annexb(data: bytes) -> list[bytes]:
    """Splits an Annex B byte stream into NAL units (without start codes).

    A NAL unit never ends in a zero byte (rbsp_trailing_bits), so trailing zeros belong to the next
    4-byte start code or to trailing_zero_8bits and are dropped."""
    starts = []
    i = data.find(b"\x00\x00\x01")
    while i >= 0:
        starts.append(i + 3)
        i = data.find(b"\x00\x00\x01", i + 3)
    nals = []
    for k, s in enumerate(starts):
        end = starts[k + 1] - 3 if k + 1 < len(starts) else len(data)
        nal = data[s:end].rstrip(b"\x00")
        if nal:
            nals.append(nal)
    return nals


def avcc_to_nals(sample: bytes) -> list[bytes]:
    nals = []
    off = 0
    while off + 4 <= len(sample):
        (n,) = struct.unpack_from(">I", sample, off)
        off += 4
        nals.append(sample[off:off + n])
        off += n
    return nals


def nals_to_avcc(nals: list[bytes]) -> bytes:
    return b"".join(struct.pack(">I", len(n)) + n for n in nals)


def nals_to_annexb(nals: list[bytes]) -> bytes:
    return b"".join(b"\x00\x00\x00\x01" + n for n in nals)


class H264Packetizer:
    """Turns encoder access units (Annex B) into VideoPackets the iOS viewer can decode."""

    def __init__(self) -> None:
        self.sps: list[bytes] = []
        self.pps: list[bytes] = []

    def packetize(self, annexb: bytes, pts_micros: int, key_hint: bool = False) -> Optional[VideoPacket]:
        nals = split_annexb(annexb)
        sps, pps, rest = [], [], []
        is_idr = False
        for nal in nals:
            t = nal[0] & 0x1F
            if t == NAL_SPS:
                sps.append(nal)
            elif t == NAL_PPS:
                pps.append(nal)
            elif t == NAL_AUD:
                continue
            else:
                if t == NAL_IDR:
                    is_idr = True
                rest.append(nal)
        if sps:
            self.sps = sps
        if pps:
            self.pps = pps
        if not rest:
            return None
        key = is_idr or key_hint
        params = (self.sps + self.pps) if key else []
        if key and not params:
            return None   # cannot start a decoder without SPS/PPS
        return VideoPacket(key, pts_micros, params, nals_to_avcc(rest))


def parse_avcc_config(record: bytes) -> tuple[list[bytes], list[bytes], int]:
    """AVCDecoderConfigurationRecord -> (SPS list, PPS list, NAL length size)."""
    if len(record) < 7 or record[0] != 1:
        raise ValueError("not an avcC record")
    length_size = (record[4] & 3) + 1
    off = 5
    sps, pps = [], []
    n = record[off] & 0x1F
    off += 1
    for _ in range(n):
        (ln,) = struct.unpack_from(">H", record, off)
        sps.append(record[off + 2:off + 2 + ln])
        off += 2 + ln
    n = record[off]
    off += 1
    for _ in range(n):
        (ln,) = struct.unpack_from(">H", record, off)
        pps.append(record[off + 2:off + 2 + ln])
        off += 2 + ln
    return sps, pps, length_size


class FlvH264Demuxer:
    """Incremental FLV demuxer for an H.264 stream written by ffmpeg (`-f flv -`).

    FLV carries one encoded frame per tag, already AVCC, with the SPS/PPS in a sequence-header tag: no
    Annex B frame splitting (which costs a frame of latency) is needed. Used by the Windows backend."""

    def __init__(self) -> None:
        self._buf = bytearray()
        self._header_done = False
        self.sps: list[bytes] = []
        self.pps: list[bytes] = []
        self.length_size = 4

    def feed(self, data: bytes) -> list[VideoPacket]:
        self._buf += data
        out: list[VideoPacket] = []
        if not self._header_done:
            if len(self._buf) < 13:
                return out
            if bytes(self._buf[:3]) != b"FLV":
                raise ValueError("not an FLV stream")
            header_len = struct.unpack_from(">I", self._buf, 5)[0]
            if len(self._buf) < header_len + 4:
                return out
            del self._buf[:header_len + 4]          # header + PreviousTagSize0
            self._header_done = True
        while len(self._buf) >= 11:
            tag_type = self._buf[0] & 0x1F
            size = int.from_bytes(self._buf[1:4], "big")
            if len(self._buf) < 11 + size + 4:
                break
            ts = int.from_bytes(self._buf[4:7], "big") | (self._buf[7] << 24)
            body = bytes(self._buf[11:11 + size])
            del self._buf[:11 + size + 4]
            if tag_type != 9 or len(body) < 5:
                continue                              # audio / script data
            frame_type, codec = body[0] >> 4, body[0] & 0x0F
            if codec != 7:
                continue
            packet_type = body[1]
            payload = body[5:]
            if packet_type == 0:
                self.sps, self.pps, self.length_size = parse_avcc_config(payload)
                continue
            if packet_type != 1:
                continue
            nals = []
            off = 0
            ls = self.length_size
            while off + ls <= len(payload):
                size = int.from_bytes(payload[off:off + ls], "big")
                nals.append(payload[off + ls:off + ls + size])
                off += ls + size
            keep = [n for n in nals if n and (n[0] & 0x1F) not in (NAL_SPS, NAL_PPS, NAL_AUD)]
            for nal in nals:
                if nal and (nal[0] & 0x1F) == NAL_SPS:
                    self.sps = [nal]
                elif nal and (nal[0] & 0x1F) == NAL_PPS:
                    self.pps = [nal]
            if not keep:
                continue
            key = frame_type == 1 or any((n[0] & 0x1F) == NAL_IDR for n in keep)
            params = (self.sps + self.pps) if key else []
            if key and not params:
                continue
            out.append(VideoPacket(key, ts * 1000, params, nals_to_avcc(keep)))
        return out
