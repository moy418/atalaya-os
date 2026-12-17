"""Couch remote: TV scale per screen size, new SYSTEM_ACTIONs, alt-tab and media commands (Hyprland stubbed)."""
import asyncio

import pytest

from atalaya_host import protocol as P
from atalaya_host.backends.linux import LinuxBackend
from atalaya_host.backends.linux import backend as linux_backend
from atalaya_host.backends.linux.workspace import tv_scale_for
from atalaya_host.config import Settings


def test_tv_scale_follows_the_screen_size():
    assert tv_scale_for(3840, 2.0) == 2.0       # 4K: 1920 logical px, as before
    assert tv_scale_for(1920, 2.0) == 1.25      # 1080p: 1536 logical px, not the 960x540 that looked gigantic
    assert tv_scale_for(1280, 2.0) == 1.0       # never below 1
    assert tv_scale_for(3840, 3.0) == 2.5       # a bigger configured scale is still capped by the screen
    assert tv_scale_for(1920, 0) == 0           # 0 = "not configured": the caller falls back to the density
    assert tv_scale_for(0, 2.0) == 2.0


def test_new_actions_are_accepted_and_unknown_ones_still_rejected():
    for action in ("altTab", "volumeUp", "volumeDown", "toggleMute", "playPause", "nextTrack", "prevTrack",
                   "closeWindow"):
        assert P.decode_system_action(P.encode_system_action(action)) == action
    with pytest.raises(P.ProtocolError):
        P.decode_system_action(P.encode_system_action("formatDisk"))
    assert set(linux_backend.MEDIA_COMMANDS) <= P.COUCH_ACTIONS
    assert not (P.SYSTEM_ACTIONS & P.COUCH_ACTIONS)


class StubHypr:
    def __init__(self, clients):
        self.clients = clients
        self.dispatched = []

    async def json(self, what):
        return self.clients if what == "clients" else []

    async def dispatch(self, lua):
        self.dispatched.append(lua)
        return "ok"

    async def monitors(self, all_=False):
        return []


def client(addr, pid, hist, ws="1"):
    return {"address": addr, "pid": pid, "mapped": True, "focusHistoryID": hist, "workspace": {"name": ws},
            "monitor": 0, "class": "x", "title": "t"}


def test_alt_tab_focuses_the_previous_window():
    b = LinuxBackend(Settings())
    b.hypr = StubHypr([client("0xa", 10, 0), client("0xb", 11, 1), client("0xc", 12, 2),
                       client("0xd", 13, 3, ws="special:minimized")])
    asyncio.run(b.alt_tab())
    assert b.hypr.dispatched == ['hl.dsp.focus({ window = "address:0xb" })']


def test_alt_tab_with_one_window_does_nothing():
    b = LinuxBackend(Settings())
    b.hypr = StubHypr([client("0xa", 10, 0)])
    asyncio.run(b.alt_tab())
    assert b.hypr.dispatched == []


def test_media_actions_run_the_right_commands(monkeypatch):
    b = LinuxBackend(Settings())
    b.hypr = StubHypr([])
    ran = []

    async def fake_run(*argv):
        ran.append(argv)

    monkeypatch.setattr(b, "_run_quiet", fake_run)
    for a in ("volumeUp", "volumeDown", "toggleMute", "playPause"):
        asyncio.run(b.system_action(a))
    assert [r[0] for r in ran] == ["wpctl", "wpctl", "wpctl", "playerctl"]
    assert ran[0][-1] == "5%+" and ran[1][-1] == "5%-"
