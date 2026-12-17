"""Devices on the owner's own Tailscale network are already authenticated by Tailscale: trust them without a code.

A connection from a Tailscale address (100.64.0.0/10 or fd7a:115c:a1e0::/48) is looked up with `tailscale whois`;
if the device belongs to the same Tailscale user as this computer (not a shared or tagged node), it is paired
automatically. Anything else (LAN, other users' devices) still needs the 6-digit code once.
"""
from __future__ import annotations

import ipaddress
import json
import logging
import shutil
import subprocess
from typing import Optional

log = logging.getLogger("atalaya.tailnet")

TS_V4 = ipaddress.ip_network("100.64.0.0/10")
TS_V6 = ipaddress.ip_network("fd7a:115c:a1e0::/48")


def _tailscale() -> Optional[str]:
    return shutil.which("tailscale") or shutil.which("/Applications/Tailscale.app/Contents/MacOS/Tailscale")


def _json(args: list[str]) -> Optional[dict]:
    exe = _tailscale()
    if not exe:
        return None
    try:
        r = subprocess.run([exe, *args], capture_output=True, text=True, timeout=2)
        return json.loads(r.stdout) if r.returncode == 0 and r.stdout.strip() else None
    except (OSError, subprocess.TimeoutExpired, ValueError):
        return None


def is_tailscale_address(ip: str) -> bool:
    try:
        a = ipaddress.ip_address(ip.split("%")[0])
    except ValueError:
        return False
    return a in TS_V4 if a.version == 4 else a in TS_V6


def same_owner(ip: str) -> Optional[str]:
    """The device name if `ip` is one of this computer's owner's own Tailscale devices, else None."""
    if not is_tailscale_address(ip):
        return None
    me = _json(["status", "--json"])
    who = _json(["whois", "--json", ip])
    if not me or not who:
        return None
    my_user = (me.get("Self") or {}).get("UserID")
    node = who.get("Node") or {}
    user = (who.get("UserProfile") or {}).get("ID")
    if not my_user or node.get("Tags") or user != my_user:
        return None
    return str(node.get("ComputedName") or node.get("Name") or ip)
