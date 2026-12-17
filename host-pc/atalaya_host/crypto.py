"""Handshake and session encryption, byte-compatible with AtalayaKit/Crypto.swift (CryptoKit).

- Identity: Ed25519 (CryptoKit Curve25519.Signing), raw 32-byte keys.
- Ephemeral: X25519, raw 32-byte keys.
- Transcript: "atalaya-handshake-v1" | clientEph | serverEph | clientID | serverID.
- Keys: HKDF-SHA256(shared, salt = SHA256(transcript | "|code:" + code), info "atalaya c2s" / "atalaya s2c", 32).
- Frames: ChaCha20-Poly1305, nonce = 4 zero bytes | u64 BE counter (per direction), AAD = the type byte,
  wire body = ciphertext | 16-byte tag.
"""
from __future__ import annotations

import hashlib
import os
import secrets
import struct
from pathlib import Path
from typing import Optional

from cryptography.exceptions import InvalidSignature, InvalidTag
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey, Ed25519PublicKey
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
from cryptography.hazmat.primitives.ciphers.aead import ChaCha20Poly1305
from cryptography.hazmat.primitives.kdf.hkdf import HKDF

TRANSCRIPT_LABEL = b"atalaya-handshake-v1"
_RAW = serialization.Encoding.Raw


class DecryptError(Exception):
    pass


class Identity:
    """Long-term Ed25519 signing key."""

    def __init__(self, private_key: Ed25519PrivateKey):
        self._key = private_key

    @classmethod
    def generate(cls) -> "Identity":
        return cls(Ed25519PrivateKey.generate())

    @classmethod
    def load_or_create(cls, path: Path) -> "Identity":
        if path.exists():
            raw = path.read_bytes()
            if len(raw) == 32:
                return cls(Ed25519PrivateKey.from_private_bytes(raw))
        ident = cls.generate()
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp = path.with_suffix(".tmp")
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "wb") as f:
            f.write(ident.private_bytes())
        os.replace(tmp, path)
        return ident

    def private_bytes(self) -> bytes:
        return self._key.private_bytes(_RAW, serialization.PrivateFormat.Raw, serialization.NoEncryption())

    @property
    def public_key(self) -> bytes:
        return self._key.public_key().public_bytes(_RAW, serialization.PublicFormat.Raw)

    def sign(self, data: bytes) -> bytes:
        return self._key.sign(data)

    @staticmethod
    def verify(signature: bytes, data: bytes, public_key: bytes) -> bool:
        try:
            Ed25519PublicKey.from_public_bytes(public_key).verify(signature, data)
            return True
        except (InvalidSignature, ValueError):
            return False

    @staticmethod
    def fingerprint(public_key: bytes) -> str:
        """Same as Identity.fingerprint in Swift, e.g. "3F2A-91C0"."""
        h = hashlib.sha256(public_key).digest()[:4].hex().upper()
        return h[:4] + "-" + h[4:]


class Ephemeral:
    def __init__(self) -> None:
        self._key = X25519PrivateKey.generate()

    @property
    def public_key(self) -> bytes:
        return self._key.public_key().public_bytes(_RAW, serialization.PublicFormat.Raw)

    def shared_secret(self, peer_public: bytes) -> bytes:
        return self._key.exchange(X25519PublicKey.from_public_bytes(peer_public))


def transcript(client_ephemeral: bytes, server_ephemeral: bytes, client_identity: bytes,
               server_identity: bytes) -> bytes:
    return TRANSCRIPT_LABEL + client_ephemeral + server_ephemeral + client_identity + server_identity


def derive_keys(shared: bytes, transcript_bytes: bytes, code: Optional[str]) -> tuple[bytes, bytes]:
    """Returns (c2s, s2c)."""
    salt = hashlib.sha256(transcript_bytes + f"|code:{code or ''}".encode("utf-8")).digest()

    def hkdf(info: bytes) -> bytes:
        return HKDF(algorithm=hashes.SHA256(), length=32, salt=salt, info=info).derive(shared)

    return hkdf(b"atalaya c2s"), hkdf(b"atalaya s2c")


def channel(ephemeral: Ephemeral, peer_ephemeral: bytes, transcript_bytes: bytes, code: Optional[str],
            is_server: bool) -> "SecureChannel":
    c2s, s2c = derive_keys(ephemeral.shared_secret(peer_ephemeral), transcript_bytes, code)
    return SecureChannel(send_key=s2c, receive_key=c2s) if is_server else SecureChannel(send_key=c2s, receive_key=s2c)


def random_code() -> str:
    return f"{secrets.randbelow(1_000_000):06d}"


class SecureChannel:
    """ChaChaPoly with per-direction counter nonces. Not thread safe: one sender, one receiver."""

    def __init__(self, send_key: bytes, receive_key: bytes):
        self._send = ChaCha20Poly1305(send_key)
        self._recv = ChaCha20Poly1305(receive_key)
        self.send_counter = 0
        self.receive_counter = 0

    @staticmethod
    def nonce(counter: int) -> bytes:
        return b"\x00\x00\x00\x00" + struct.pack(">Q", counter)

    def seal(self, type_byte: int, plaintext: bytes) -> bytes:
        n = self.nonce(self.send_counter)
        self.send_counter += 1
        return self._send.encrypt(n, plaintext, bytes([type_byte]))

    def open(self, type_byte: int, message: bytes) -> bytes:
        if len(message) < 16:
            raise DecryptError("short message")
        n = self.nonce(self.receive_counter)
        self.receive_counter += 1
        try:
            return self._recv.decrypt(n, message, bytes([type_byte]))
        except InvalidTag as e:
            raise DecryptError("authentication failed") from e
