"""Per-device behaviour on the virtual output (backends/linux/profiles.py) and the bar's screen-zoom file."""
import asyncio
import json

from atalaya_host.backends.linux import LinuxBackend, omarchy
from atalaya_host.config import Settings


class StubHypr:
    """Just enough of Hyprland: workspaces, options and workspace rules (recorded, and applied to layouts)."""

    def __init__(self, workspaces):
        self.workspaces = workspaces
        self.evals = []

    async def request(self, cmd):
        return {"getoption general:layout": "str: dwindle\nset: true",
                "getoption general:gaps_in": "css gap data: 5 5 5 5\nset: true",
                "getoption general:gaps_out": "css gap data: 10 10 10 10\nset: true"}.get(cmd, "ok")

    async def eval(self, lua):
        self.evals.append(lua)
        for w in self.workspaces:
            if f'workspace = "{w["id"]}"' in lua and 'layout = "' in lua:
                w["tiledLayout"] = lua.split('layout = "')[1].split('"')[0]
        return "ok"

    async def json(self, what):
        return self.workspaces if what == "workspaces" else []


def backend_for(kind, width, settings=None):
    b = LinuxBackend(settings or Settings())
    b.viewer_kind = kind
    b.box = (0.0, 0.0, float(width), 800.0)
    return b


def test_profile_per_device():
    assert backend_for("tablet", 1180)._device_profile() == {
        "layout": "monocle", "gaps_in": 0, "gaps_out": 0, "no_border": True, "no_rounding": True}
    assert backend_for("phone", 430)._device_profile()["layout"] == "monocle"
    assert backend_for("tv", 1920)._device_profile() == {"layout": "scrolling"}
    assert backend_for("desktop", 2560)._device_profile() == {}
    # A narrow desktop window still gets one app at a time; "off" turns it off for everyone.
    assert backend_for("desktop", 1200)._device_profile()["layout"] == "monocle"
    assert backend_for("tablet", 1180, Settings(single_app="off"))._device_profile() == {}
    assert backend_for("tablet", 1180, Settings(touch_compact=False))._device_profile() == {"layout": "monocle"}


def test_profile_applied_then_restored(tmp_path):
    b = backend_for("tablet", 1180)
    out = b.workspace_output
    b.hypr = StubHypr([
        {"id": 11, "monitor": out, "tiledLayout": "scrolling"},   # the owner's own mode for this workspace
        {"id": 2, "monitor": "DP-2", "tiledLayout": "dwindle"},    # a desk monitor: never touched
    ])

    async def scenario():
        b._start_single_app()
        await asyncio.sleep(0.05)
        assert b.hypr.workspaces[0]["tiledLayout"] == "monocle"
        assert not any('workspace = "2"' in e for e in b.hypr.evals)
        zoom = json.loads(omarchy.SCREEN_ZOOM.read_text())
        assert zoom[out]["zoom"] == 1.4 and "omarchy.weather" in zoom[out]["hide"]
        await b._stop_single_app()

    asyncio.run(scenario())
    assert b.hypr.workspaces[0]["tiledLayout"] == "scrolling"           # its own layout is back
    last = b.hypr.evals[-1]
    assert "gaps_in = 5" in last and "gaps_out = 10" in last and "no_border = false" in last
    assert json.loads(omarchy.SCREEN_ZOOM.read_text()) == {}             # the bar is normal again


def test_tv_keeps_bar_normal():
    b = backend_for("tv", 1920)
    b.hypr = StubHypr([{"id": 41, "monitor": b.workspace_output, "tiledLayout": "dwindle"}])

    async def scenario():
        b._start_single_app()
        await asyncio.sleep(0.05)
        assert b.hypr.workspaces[0]["tiledLayout"] == "scrolling"
        assert not omarchy.SCREEN_ZOOM.exists() or json.loads(omarchy.SCREEN_ZOOM.read_text()) == {}
        await b._stop_single_app()

    asyncio.run(scenario())
    assert b.hypr.workspaces[0]["tiledLayout"] == "dwindle"


def test_screen_zoom_file():
    omarchy.set_screen_zoom("ATALAYA", {"zoom": 1.4, "hide": ["omarchy.tray"]})
    omarchy.set_screen_zoom("OTRA", {"zoom": 1.2})
    assert set(json.loads(omarchy.SCREEN_ZOOM.read_text())) == {"ATALAYA", "OTRA"}
    omarchy.set_screen_zoom("ATALAYA", None)
    assert set(json.loads(omarchy.SCREEN_ZOOM.read_text())) == {"OTRA"}
    omarchy.set_screen_zoom(None, None)
    assert json.loads(omarchy.SCREEN_ZOOM.read_text()) == {}


def test_old_font_bump_is_undone():
    omarchy.SHELL_TOML.write_text("[font]\nbase-size = 20\n")
    omarchy.SHELL_TOML_SAVED.write_text("[font]\nbase-size = 16\n")
    omarchy.restore_shell_font()
    assert omarchy.SHELL_TOML.read_text() == "[font]\nbase-size = 16\n"
    assert not omarchy.SHELL_TOML_SAVED.exists()


def test_windows_left_on_the_virtual_output_come_back_to_a_real_monitor():
    class Hypr:
        def __init__(self):
            self.sent = []

        async def monitors(self):
            return [{"name": "DP-3", "id": 0, "x": 0, "y": 0, "width": 2560, "height": 1440},
                    {"name": "DP-2", "id": 1, "x": 2560, "y": 0, "width": 1920, "height": 1080},
                    {"name": "ATALAYA", "id": 2, "x": 4096, "y": 0, "width": 3840, "height": 2160}]

        async def json(self, what):
            return [{"address": "0xa1", "monitor": 2, "mapped": True, "workspace": {"name": "41"}},
                    {"address": "0xa2", "monitor": 0, "mapped": True, "workspace": {"name": "1"}},
                    {"address": "0xa3", "monitor": 2, "mapped": True, "workspace": {"name": "special:minimized"}},
                    {"address": "bad\" });evil", "monitor": 2, "mapped": True, "workspace": {"name": "42"}}]

        async def dispatch(self, lua):
            self.sent.append(lua)
            return "ok"

    b = LinuxBackend(Settings())
    b.hypr = Hypr()
    asyncio.run(b._evacuate_windows())
    assert len(b.hypr.sent) == 1
    assert 'monitor = "DP-3"' in b.hypr.sent[0] and "address:0xa1" in b.hypr.sent[0]
