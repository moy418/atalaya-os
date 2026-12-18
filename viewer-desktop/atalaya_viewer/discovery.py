"""Finds Atalaya hosts on the local network (Bonjour / mDNS, service _atalaya._tcp)."""
from __future__ import annotations

import threading
from dataclasses import dataclass

SERVICE = "_atalaya._tcp.local."


@dataclass(frozen=True)
class Found:
    name: str
    address: str
    port: int


class Discovery:
    def __init__(self):
        self._lock = threading.Lock()
        self._found: dict[str, Found] = {}
        self._zc = None
        self._browser = None
        self.error = ""

    def start(self) -> None:
        try:
            from zeroconf import ServiceBrowser, ServiceStateChange, Zeroconf
        except ImportError as e:
            self.error = str(e)
            return

        def changed(zeroconf, service_type, name, state_change):
            if state_change is ServiceStateChange.Removed:
                with self._lock:
                    self._found.pop(name, None)
                return
            info = zeroconf.get_service_info(service_type, name, timeout=2000)
            if not info or not info.port:
                return
            addrs = info.parsed_addresses()
            v4 = [a for a in addrs if ":" not in a]
            addr = (v4 or addrs or [None])[0]
            if not addr:
                return
            label = name[: -len("." + service_type)] if name.endswith("." + service_type) else name
            with self._lock:
                self._found[name] = Found(label, addr, info.port)

        try:
            self._zc = Zeroconf()
            self._browser = ServiceBrowser(self._zc, SERVICE, handlers=[changed])
        except OSError as e:
            self.error = str(e)

    def hosts(self) -> list[Found]:
        with self._lock:
            return sorted(self._found.values(), key=lambda f: f.name.lower())

    def stop(self) -> None:
        if self._zc is not None:
            try:
                self._zc.close()
            except Exception:  # noqa: BLE001
                pass
