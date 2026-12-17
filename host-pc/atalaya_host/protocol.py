"""Atalaya wire protocol: frame layout, message types and the JSON shapes of the Swift `Codable` structs.

Source of truth: Packages/AtalayaKit/Sources/AtalayaKit/{Messages,FramedConnection}.swift.

Frame: u32 payload length (big-endian) | u8 message type | payload.
Swift's JSONEncoder writes `Data` as base64, enums with associated values as
`{"case": {"label": value, ...}}` and unlabeled associated values as `"_0"`.
"""
from __future__ import annotations

import base64
import json
import math
import struct
from dataclasses import dataclass
from enum import IntEnum
from typing import Any, Iterator, Optional

PROTOCOL_VERSION = 1
SERVICE_TYPE = "_atalaya._tcp"
DEFAULT_PORT = 47700
MAX_PAYLOAD = 32 * 1024 * 1024
HEADER = struct.Struct(">IB")


class MessageType(IntEnum):
    HELLO = 1
    HELLO_ACK = 2
    AUTH_FAILED = 6
    AUTH = 3
    SESSION_CONFIG = 5
    VIDEO = 10
    AUDIO = 11
    REQUEST_KEYFRAME = 12
    AUDIO_CONTROL = 13
    MIC_AUDIO = 14          # visor -> host: micrófono del visor (Opus mono); solo si SESSION_CONFIG micInput
    INPUT = 20
    SCREEN_SIZE = 22
    TEXT_FOCUS = 23
    DISPLAY_SCALE = 24
    SYSTEM_ACTION = 25
    CLIPBOARD = 30
    CLIPBOARD_REQUEST = 31
    APP_LIST_REQUEST = 32
    APP_LIST = 33
    FOCUS_APP = 34
    MENU_REQUEST = 35
    MENU_BAR = 36
    MENU_PICK = 37
    FRONT_APP = 38
    LOCK_STATE = 39
    AGENT_STATE = 40
    AGENT_REQUEST = 41
    AGENT_DECISION = 42
    PAUSE = 43
    RESUME = 44
    AGENT_ACTIVITY = 45
    WATCH = 46
    AGENT_SETUP = 47
    RELEASE_CONTROL = 48
    PING = 50
    PONG = 51
    INSTALLED_APPS_REQUEST = 60
    INSTALLED_APPS = 61
    LAUNCH_APP = 62


PLAINTEXT_TYPES = frozenset({MessageType.HELLO, MessageType.HELLO_ACK, MessageType.AUTH_FAILED})


def is_plaintext(type_byte: int) -> bool:
    return type_byte in (1, 2, 6)


class ProtocolError(Exception):
    pass


def encode_frame(type_byte: int, body: bytes) -> bytes:
    if len(body) > MAX_PAYLOAD:
        raise ProtocolError("payload too large")
    return HEADER.pack(len(body), type_byte) + body


class FrameParser:
    """Incremental parser: feed bytes, get (type byte, payload) tuples.

    Unknown type bytes are passed through as ints; the session decides (it must still decrypt them to keep the
    nonce counter in step)."""

    def __init__(self) -> None:
        self._buf = bytearray()

    def feed(self, data: bytes) -> Iterator[tuple[int, bytes]]:
        self._buf += data
        while len(self._buf) >= 5:
            length, type_byte = HEADER.unpack_from(self._buf, 0)
            if length > MAX_PAYLOAD:
                raise ProtocolError(f"frame of {length} bytes exceeds the limit")
            if len(self._buf) < 5 + length:
                return
            payload = bytes(self._buf[5:5 + length])
            del self._buf[:5 + length]
            yield type_byte, payload


# ---------------------------------------------------------------------------------------------
# JSON helpers (Swift Codable compatible)

def b64(data: bytes) -> str:
    return base64.b64encode(data).decode("ascii")


def unb64(text: str) -> bytes:
    return base64.b64decode(text, validate=True)


def dumps(obj: dict) -> bytes:
    # Compact like Swift's JSONEncoder; drop None so Swift optionals decode as nil.
    return json.dumps({k: v for k, v in obj.items() if v is not None}, separators=(",", ":"),
                      ensure_ascii=False).encode("utf-8")


def loads(payload: bytes) -> Any:
    return json.loads(payload.decode("utf-8"))


DEVICE_KINDS = ("phone", "tablet", "tv", "desktop")


@dataclass
class Hello:
    version: int
    device_name: str
    ephemeral_key: bytes
    identity_key: bytes
    screen_pixel_width: int
    screen_pixel_height: int
    max_fps: int
    codecs: list[str]
    density: Optional[float] = None
    audio_codecs: Optional[list[str]] = None
    device_kind: Optional[str] = None      # "phone" | "tablet" | "tv" | "desktop" (optional; inferred if absent)
    household_proof: Optional[bytes] = None  # HMAC with the household key (household.py): no pairing code

    @classmethod
    def decode(cls, payload: bytes) -> "Hello":
        d = loads(payload)
        raw_audio = d.get("audioCodecs")
        audio_codecs = [str(c) for c in raw_audio] if isinstance(raw_audio, list) else None
        return cls(version=int(d["version"]), device_name=str(d["deviceName"]),
                   ephemeral_key=unb64(d["ephemeralKey"]), identity_key=unb64(d["identityKey"]),
                   screen_pixel_width=int(d["screenPixelWidth"]), screen_pixel_height=int(d["screenPixelHeight"]),
                   max_fps=int(d["maxFPS"]), codecs=list(d.get("codecs", [])),
                   density=(float(d["density"]) if d.get("density") is not None else None),
                   audio_codecs=audio_codecs,
                   device_kind=(str(d["deviceKind"]) if d.get("deviceKind") in DEVICE_KINDS else None),
                   household_proof=(unb64(d["householdProof"]) if isinstance(d.get("householdProof"), str)
                                    else None))

    def kind(self) -> str:
        """What the viewer is: sent by new viewers, guessed from name and screen for old ones."""
        if self.device_kind:
            return self.device_kind
        name = self.device_name.lower()
        words = name.replace("(", " ").replace(")", " ").split()
        if "tv" in words or "tele" in words or "television" in name:
            return "tv"
        if "ipad" in name or "tablet" in name:
            return "tablet"
        if "iphone" in name or "phone" in name:
            return "phone"
        long_side = max(self.screen_pixel_width, self.screen_pixel_height)
        if self.screen_pixel_width > self.screen_pixel_height and long_side >= 3000 and (self.density or 0) >= 2.5:
            return "tv"
        return "tablet" if min(self.screen_pixel_width, self.screen_pixel_height) >= 1400 else "phone"

    def encode(self) -> bytes:
        return dumps({"version": self.version, "deviceName": self.device_name,
                      "ephemeralKey": b64(self.ephemeral_key), "identityKey": b64(self.identity_key),
                      "screenPixelWidth": self.screen_pixel_width, "screenPixelHeight": self.screen_pixel_height,
                      "maxFPS": self.max_fps, "codecs": self.codecs, "density": self.density,
                      "audioCodecs": self.audio_codecs,
                      **({"householdProof": b64(self.household_proof)} if self.household_proof else {})})


@dataclass
class HelloAck:
    version: int
    host_name: str
    host_id: str
    ephemeral_key: bytes
    identity_key: bytes
    signature: bytes
    needs_code: bool

    def encode(self) -> bytes:
        return dumps({"version": self.version, "hostName": self.host_name, "hostID": self.host_id,
                      "ephemeralKey": b64(self.ephemeral_key), "identityKey": b64(self.identity_key),
                      "signature": b64(self.signature), "needsCode": self.needs_code})

    @classmethod
    def decode(cls, payload: bytes) -> "HelloAck":
        d = loads(payload)
        return cls(version=int(d["version"]), host_name=str(d["hostName"]), host_id=str(d["hostID"]),
                   ephemeral_key=unb64(d["ephemeralKey"]), identity_key=unb64(d["identityKey"]),
                   signature=unb64(d["signature"]), needs_code=bool(d["needsCode"]))


def encode_auth(signature: bytes) -> bytes:
    return dumps({"signature": b64(signature)})


def decode_auth(payload: bytes) -> bytes:
    return unb64(loads(payload)["signature"])


def encode_auth_failed(reason: str) -> bytes:
    return dumps({"reason": reason})


@dataclass
class SessionConfig:
    pixel_width: int
    pixel_height: int
    fps: int
    codec: str = "h264"
    agent_display: Optional[bool] = None
    audio_codec: Optional[str] = None
    audio_sample_rate: Optional[int] = None
    audio_channels: Optional[int] = None
    audio_frame_ms: Optional[int] = None
    workspace: Optional[bool] = None
    display_scale: Optional[float] = None
    mic_input: Optional[bool] = None   # el host acepta el micrófono del visor (MIC_AUDIO)

    def encode(self) -> bytes:
        return dumps({"pixelWidth": self.pixel_width, "pixelHeight": self.pixel_height, "fps": self.fps,
                      "codec": self.codec, "agentDisplay": self.agent_display,
                      "audioCodec": self.audio_codec, "audioSampleRate": self.audio_sample_rate,
                      "audioChannels": self.audio_channels, "audioFrameMs": self.audio_frame_ms,
                      "workspace": self.workspace, "displayScale": self.display_scale,
                      "micInput": self.mic_input})

    @classmethod
    def decode(cls, payload: bytes) -> "SessionConfig":
        d = loads(payload)
        return cls(int(d["pixelWidth"]), int(d["pixelHeight"]), int(d["fps"]), str(d["codec"]),
                   d.get("agentDisplay"),
                   audio_codec=(str(d["audioCodec"]) if d.get("audioCodec") is not None else None),
                   audio_sample_rate=(int(d["audioSampleRate"]) if d.get("audioSampleRate") is not None else None),
                   audio_channels=(int(d["audioChannels"]) if d.get("audioChannels") is not None else None),
                   audio_frame_ms=(int(d["audioFrameMs"]) if d.get("audioFrameMs") is not None else None),
                   workspace=(bool(d["workspace"]) if d.get("workspace") is not None else None),
                   display_scale=(float(d["displayScale"]) if d.get("displayScale") is not None else None),
                   mic_input=(bool(d["micInput"]) if d.get("micInput") is not None else None))


def encode_audio_control(enabled: bool) -> bytes:
    return dumps({"enabled": bool(enabled)})


def decode_audio_control(payload: bytes) -> bool:
    return bool(loads(payload)["enabled"])


def encode_display_scale(scale: float) -> bytes:
    return dumps({"scale": float(scale)})


SYSTEM_ACTIONS = frozenset({"closeWindow", "nextWorkspace", "prevWorkspace", "fullscreen", "launcher", "minimize"})
# Couch-remote extension (2026-12-02). Kept apart from SYSTEM_ACTIONS because the shared test vectors pin that set in
# the three implementations. A host that does not know these just logs and ignores them.
COUCH_ACTIONS = frozenset({"altTab", "volumeUp", "volumeDown", "toggleMute", "playPause", "nextTrack", "prevTrack"})


def encode_system_action(action: str) -> bytes:
    return dumps({"action": action})


def decode_system_action(payload: bytes) -> str:
    action = str(loads(payload)["action"])
    if action not in SYSTEM_ACTIONS and action not in COUCH_ACTIONS:
        raise ProtocolError(f"unknown system action: {action!r}")
    return action


def decode_display_scale(payload: bytes) -> float:
    scale = float(loads(payload)["scale"])
    if not math.isfinite(scale) or scale <= 0:
        raise ProtocolError(f"invalid display scale: {scale!r}")
    return scale


@dataclass
class ScreenSize:
    pixel_width: int
    pixel_height: int
    density: Optional[float] = None

    @classmethod
    def decode(cls, payload: bytes) -> "ScreenSize":
        d = loads(payload)
        return cls(int(d["pixelWidth"]), int(d["pixelHeight"]),
                   float(d["density"]) if d.get("density") is not None else None)

    def encode(self) -> bytes:
        return dumps({"pixelWidth": self.pixel_width, "pixelHeight": self.pixel_height, "density": self.density})


def encode_agent_state(controlling: bool = False, paused: bool = False) -> bytes:
    return dumps({"controlling": controlling, "paused": paused})


def encode_clipboard(text: str) -> bytes:
    return dumps({"text": text})


def decode_clipboard(payload: bytes) -> str:
    return str(loads(payload)["text"])


def encode_front_app(bundle_id: str, name: str) -> bytes:
    return dumps({"bundleID": bundle_id, "name": name})


def encode_lock_state(locked: bool) -> bytes:
    return dumps({"locked": locked})


def encode_text_focus(focused: bool, y: Optional[float] = None) -> bytes:
    return dumps({"focused": focused, "y": y})


def encode_app_list(apps: list[dict]) -> bytes:
    """apps: [{"id": pid, "name": str, "icon": bytes|None, "onWorkspace": bool, "title"?: str, "address"?: str}]"""
    out = []
    for a in apps:
        item: dict[str, Any] = {"id": int(a["id"]), "name": a["name"], "onWorkspace": bool(a.get("onWorkspace", False))}
        if a.get("title"):
            item["title"] = str(a["title"])
        if a.get("address"):
            item["address"] = str(a["address"])
        if a.get("icon"):
            item["icon"] = b64(a["icon"])
        out.append(item)
    return json.dumps({"apps": out}, separators=(",", ":"), ensure_ascii=False).encode("utf-8")


def encode_focus_app(pid: int, address: Optional[str] = None) -> bytes:
    return dumps({"pid": int(pid), "address": address})


def decode_focus_app(payload: bytes) -> tuple[int, Optional[str]]:
    d = loads(payload)
    addr = d.get("address")
    return int(d.get("pid", 0)), (str(addr) if addr else None)


def encode_installed_apps(apps: list[dict]) -> bytes:
    """apps: [{"id": str, "name": str, "icon": bytes|None}]"""
    out = []
    for a in apps:
        item = {"id": a["id"], "name": a["name"]}
        if a.get("icon"):
            item["icon"] = b64(a["icon"])
        out.append(item)
    return json.dumps({"apps": out}, separators=(",", ":"), ensure_ascii=False).encode("utf-8")


def encode_menu_bar(app_name: str = "", menus: Optional[list] = None) -> bytes:
    return json.dumps({"appName": app_name, "menus": menus or []}, separators=(",", ":")).encode("utf-8")


# ---------------------------------------------------------------------------------------------
# Input events

MOD_SHIFT = 1
MOD_CONTROL = 2
MOD_OPTION = 4
MOD_COMMAND = 8


@dataclass
class InputEvent:
    """kind: pointerMove | pointerButton | scroll | key | text | tap."""
    kind: str
    x: float = 0.0
    y: float = 0.0
    button: str = "left"
    down: bool = False
    click_count: int = 1
    dx: float = 0.0
    dy: float = 0.0
    code: int = 0
    modifiers: int = 0
    text: str = ""


def decode_input(payload: bytes) -> InputEvent:
    d = loads(payload)
    if not isinstance(d, dict) or len(d) != 1:
        raise ProtocolError(f"bad input event: {d!r}")
    kind, v = next(iter(d.items()))
    if kind == "pointerMove":
        return InputEvent(kind, x=float(v["x"]), y=float(v["y"]))
    if kind == "pointerButton":
        return InputEvent(kind, x=float(v["x"]), y=float(v["y"]), button=str(v["button"]), down=bool(v["down"]),
                          click_count=int(v.get("clickCount", 1)))
    if kind == "scroll":
        return InputEvent(kind, x=float(v["x"]), y=float(v["y"]), dx=float(v["dx"]), dy=float(v["dy"]))
    if kind == "key":
        return InputEvent(kind, code=int(v["code"]), down=bool(v["down"]), modifiers=int(v.get("modifiers", 0)))
    if kind == "text":
        return InputEvent(kind, text=str(v["_0"]))
    if kind == "tap":
        return InputEvent(kind, x=float(v["x"]), y=float(v["y"]), button=str(v["button"]),
                          click_count=int(v.get("clickCount", 1)))
    raise ProtocolError(f"unknown input event {kind!r}")


def encode_input(e: InputEvent) -> bytes:
    """Same JSON the Swift viewer produces (used by the test viewer)."""
    if e.kind == "pointerMove":
        v: dict = {"x": e.x, "y": e.y}
    elif e.kind == "pointerButton":
        v = {"x": e.x, "y": e.y, "button": e.button, "down": e.down, "clickCount": e.click_count}
    elif e.kind == "scroll":
        v = {"x": e.x, "y": e.y, "dx": e.dx, "dy": e.dy}
    elif e.kind == "key":
        v = {"code": e.code, "down": e.down, "modifiers": e.modifiers}
    elif e.kind == "text":
        v = {"_0": e.text}
    elif e.kind == "tap":
        v = {"x": e.x, "y": e.y, "button": e.button, "clickCount": e.click_count}
    else:
        raise ProtocolError(e.kind)
    return json.dumps({e.kind: v}, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
