"""Where the viewer keeps its identity key, the hosts it paired with, and the addresses typed by hand."""
from __future__ import annotations

import json
import os
import sys
from dataclasses import asdict, dataclass
from pathlib import Path


def state_dir() -> Path:
    override = os.environ.get("ATALAYA_VIEWER_STATE")
    if override:
        return Path(override)
    if sys.platform == "win32":
        return Path(os.environ.get("APPDATA", Path.home() / "AppData/Roaming")) / "AtalayaViewer"
    if sys.platform == "darwin":
        return Path.home() / "Library/Application Support/Atalaya Viewer"
    return Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config")) / "atalaya-viewer"


@dataclass
class SavedHost:
    name: str
    address: str
    port: int


class Store:
    def __init__(self, root: Path | None = None):
        self.root = root or state_dir()
        self.root.mkdir(parents=True, exist_ok=True)
        self._pins_path = self.root / "pinned-hosts.json"
        self._hosts_path = self.root / "hosts.json"
        self._settings_path = self.root / "settings.json"

    @property
    def identity_path(self) -> Path:
        return self.root / "identity.key"

    # -- trust on first use: a host's identity key is pinned after the first successful pairing --
    def pinned(self, host_id: str) -> str | None:
        return self._read(self._pins_path, {}).get(host_id)

    def pin(self, host_id: str, key_b64: str) -> None:
        pins = self._read(self._pins_path, {})
        pins[host_id] = key_b64
        self._write(self._pins_path, pins)

    def forget_pin(self, host_id: str) -> None:
        pins = self._read(self._pins_path, {})
        pins.pop(host_id, None)
        self._write(self._pins_path, pins)

    def forget_all_pins(self) -> None:
        self._write(self._pins_path, {})

    # -- hosts added by address --
    def saved_hosts(self) -> list[SavedHost]:
        out = []
        for h in self._read(self._hosts_path, []):
            try:
                out.append(SavedHost(str(h["name"]), str(h["address"]), int(h["port"])))
            except (KeyError, TypeError, ValueError):
                continue
        return out

    def save_host(self, host: SavedHost) -> None:
        hosts = [h for h in self.saved_hosts() if (h.address, h.port) != (host.address, host.port)]
        hosts.insert(0, host)
        self._write(self._hosts_path, [asdict(h) for h in hosts[:20]])

    def remove_host(self, address: str, port: int) -> None:
        hosts = [h for h in self.saved_hosts() if (h.address, h.port) != (address, port)]
        self._write(self._hosts_path, [asdict(h) for h in hosts])

    # -- small settings --
    def setting(self, key: str, default):
        return self._read(self._settings_path, {}).get(key, default)

    def set_setting(self, key: str, value) -> None:
        s = self._read(self._settings_path, {})
        s[key] = value
        self._write(self._settings_path, s)

    @staticmethod
    def _read(path: Path, default):
        try:
            return json.loads(path.read_text())
        except (OSError, ValueError):
            return default

    @staticmethod
    def _write(path: Path, value) -> None:
        tmp = path.with_suffix(".tmp")
        tmp.write_text(json.dumps(value, indent=2))
        os.replace(tmp, path)


def parse_address(text: str, default_port: int = 47700) -> tuple[str, int] | None:
    """'192.168.1.20', 'my-pc.local', 'my-pc:47710' or '[fd7a::1]:47700' -> (host, port)."""
    t = text.strip()
    if not t:
        return None
    if t.startswith("["):
        end = t.find("]")
        if end < 0:
            return None
        host, rest = t[1:end], t[end + 1:]
        if rest.startswith(":") and rest[1:].isdigit():
            return host, int(rest[1:])
        return (host, default_port) if not rest else None
    if t.count(":") == 1:
        host, port = t.split(":")
        if port.isdigit() and 0 < int(port) < 65536 and host:
            return host, int(port)
        return None
    if " " in t:
        return None
    return t, default_port
