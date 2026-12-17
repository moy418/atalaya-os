"""Paired viewer keys and brute-force protection (Host/Net/PairingStore.swift).

After 3 wrong codes pairing pauses for 60 s; after 10 it stays locked until `atalaya-host unlock`.
State lives in a JSON file so the CLI can list/remove devices and unlock while the service runs.
"""
from __future__ import annotations

import json
import os
import threading
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Optional

from .crypto import Identity
from .protocol import b64, unb64


@dataclass
class PairedDevice:
    identity_key: bytes
    name: str
    paired_at: float

    @property
    def fingerprint(self) -> str:
        return Identity.fingerprint(self.identity_key)


class PairingStore:
    def __init__(self, path: Path):
        self.path = path
        self._lock = threading.Lock()
        self._mtime = -1.0
        self.devices: list[PairedDevice] = []
        self.failures = 0
        self.locked_out = False
        self.paused_until = 0.0
        self._reload()

    # -- persistence -------------------------------------------------------------------------

    def _reload(self) -> None:
        try:
            st = self.path.stat()
        except FileNotFoundError:
            self.devices, self.failures, self.locked_out, self.paused_until = [], 0, False, 0.0
            self._mtime = -1.0
            return
        if st.st_mtime == self._mtime:
            return
        try:
            data = json.loads(self.path.read_text("utf-8"))
        except (OSError, ValueError):
            return
        self._mtime = st.st_mtime
        self.devices = [PairedDevice(unb64(d["identityKey"]), d.get("name", "?"), float(d.get("pairedAt", 0)))
                        for d in data.get("devices", [])]
        self.failures = int(data.get("failures", 0))
        self.locked_out = bool(data.get("lockedOut", False))
        self.paused_until = float(data.get("pausedUntil", 0.0))

    def _save(self) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        data = {
            "devices": [{"identityKey": b64(d.identity_key), "name": d.name, "pairedAt": d.paired_at,
                         "fingerprint": d.fingerprint} for d in self.devices],
            "failures": self.failures,
            "lockedOut": self.locked_out,
            "pausedUntil": self.paused_until,
        }
        tmp = self.path.with_suffix(".tmp")
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2, ensure_ascii=False)
        os.replace(tmp, self.path)
        self._mtime = self.path.stat().st_mtime

    # -- API ----------------------------------------------------------------------------------

    def is_paired(self, key: bytes) -> bool:
        with self._lock:
            self._reload()
            return any(d.identity_key == key for d in self.devices)

    def add(self, key: bytes, name: str) -> None:
        with self._lock:
            self._reload()
            self.devices = [d for d in self.devices if d.identity_key != key]
            self.devices.append(PairedDevice(key, name, time.time()))
            self.failures = 0
            self._save()

    def remove(self, selector: str) -> list[PairedDevice]:
        """Removes devices whose fingerprint or name matches `selector` (case-insensitive)."""
        with self._lock:
            self._reload()
            s = selector.strip().lower()
            gone = [d for d in self.devices if d.fingerprint.lower() == s or d.name.lower() == s]
            self.devices = [d for d in self.devices if d not in gone]
            self._save()
            return gone

    def list(self) -> list[PairedDevice]:
        with self._lock:
            self._reload()
            return list(self.devices)

    def pairing_blocked_reason(self) -> Optional[str]:
        with self._lock:
            self._reload()
            if self.locked_out:
                return "Pairing is locked after too many wrong codes. Unlock it on the PC: atalaya-host unlock"
            if self.paused_until > time.time():
                return f"Too many wrong codes. Try again in {int(self.paused_until - time.time()) + 1} s."
            return None

    def record_failure(self) -> None:
        with self._lock:
            self._reload()
            self.failures += 1
            if self.failures >= 10:
                self.locked_out = True
            elif self.failures % 3 == 0:
                self.paused_until = time.time() + 60
            self._save()

    def unlock(self) -> None:
        with self._lock:
            self._reload()
            self.failures = 0
            self.locked_out = False
            self.paused_until = 0.0
            self._save()
