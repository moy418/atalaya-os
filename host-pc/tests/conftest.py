"""Keep tests away from the real desktop files (Omarchy shell config, the bar's screen-zoom file)."""
import pytest


@pytest.fixture(autouse=True)
def _isolated_omarchy_files(tmp_path, monkeypatch):
    from atalaya_host.backends.linux import omarchy
    monkeypatch.setattr(omarchy, "SCREEN_ZOOM", tmp_path / "screen-zoom.json")
    monkeypatch.setattr(omarchy, "SHELL_TOML", tmp_path / "shell.toml")
    monkeypatch.setattr(omarchy, "SHELL_TOML_SAVED", tmp_path / "shell.toml.orig")
    monkeypatch.setattr(omarchy, "STAY_AWAKE", tmp_path / "stay-awake")
    monkeypatch.setattr(omarchy, "STAY_AWAKE_OURS", tmp_path / "stay-awake.ours")


@pytest.fixture(autouse=True)
def _no_real_hyprland(monkeypatch):
    """A test that forgets to stub Hyprland must fail, not reconfigure the owner's real desktop."""
    from atalaya_host.backends.linux import hypr

    # A fake instance, so the backend can be built on machines (and CI) without Hyprland running.
    monkeypatch.setenv("HYPRLAND_INSTANCE_SIGNATURE", "atalaya-tests")
    async def refuse(self, command):
        raise RuntimeError(f"tests must not talk to the real Hyprland (asked: {command!r})")

    monkeypatch.setattr(hypr.Hypr, "request", refuse)
