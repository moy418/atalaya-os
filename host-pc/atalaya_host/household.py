"""The household key: one secret shared by the owner's own Atalaya apps and computers.

It is built into the apps installed on the owner's devices (iPhone, iPad, TV) and stored on each computer, so
those devices connect without a pairing code. Proofs are HMAC-SHA256 over the handshake's public keys, so a
proof cannot be reused for another connection (the attacker would also need the ephemeral private key).

File: ~/.config/atalaya-os/household.key (Windows: %APPDATA%\\AtalayaOS\\household.key)  (base64 of 32 random bytes, mode 600). No file -> feature off.
"""
from __future__ import annotations

import base64
import hashlib
import hmac
import os
import time
from functools import lru_cache
from pathlib import Path
from typing import Optional

HELLO_LABEL = b"atalaya-household-v1"
DECK_LABEL = b"atalaya-deck-v1"


def key_path() -> Path:
    base = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config"))
    if os.name == "nt":
        base = Path(os.environ.get("APPDATA", Path.home()))
    return base / "atalaya-os" / "household.key"


@lru_cache(maxsize=1)
def load_key() -> Optional[bytes]:
    try:
        key = base64.b64decode(key_path().read_text().strip(), validate=True)
    except (OSError, ValueError):
        return None
    return key if len(key) >= 32 else None


def hello_proof(key: bytes, ephemeral_key: bytes, identity_key: bytes) -> bytes:
    return hmac.new(key, HELLO_LABEL + ephemeral_key + identity_key, hashlib.sha256).digest()


def verify_hello(proof: Optional[bytes], ephemeral_key: bytes, identity_key: bytes,
                 key: Optional[bytes] = None) -> bool:
    key = key if key is not None else load_key()
    if not key or not proof:
        return False
    return hmac.compare_digest(proof, hello_proof(key, ephemeral_key, identity_key))


def deck_proof(key: bytes, ts: int) -> str:
    """Header value for Deck's /api/autopair: "<unix seconds>.<base64 hmac>"."""
    mac = hmac.new(key, DECK_LABEL + str(ts).encode(), hashlib.sha256).digest()
    return f"{ts}.{base64.b64encode(mac).decode()}"


def verify_deck(header: str, key: Optional[bytes] = None, now: Optional[float] = None, window: int = 120) -> bool:
    key = key if key is not None else load_key()
    if not key or not header or "." not in header:
        return False
    ts_s, _ = header.split(".", 1)
    try:
        ts = int(ts_s)
    except ValueError:
        return False
    if abs((now if now is not None else time.time()) - ts) > window:
        return False
    return hmac.compare_digest(header.encode(), deck_proof(key, ts).encode())
