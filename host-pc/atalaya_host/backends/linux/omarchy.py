"""Omarchy shell tweaks for a remote touch viewer: the cloned bar's per-screen zoom (screen-zoom.json), and
cleanup of the older global font bump."""
from __future__ import annotations

import json
import logging
import os
from pathlib import Path
from typing import Optional


log = logging.getLogger("atalaya.linux")


# ---------------------------------------------------------------------------------------------

SHELL_TOML = Path.home() / ".config/omarchy/shell.toml"
SHELL_TOML_SAVED = Path.home() / ".local/state/atalaya-os/shell.toml.orig"


def restore_shell_font() -> None:
    """Put back the owner's shell.toml if a touch viewer's bigger font is still in it (e.g. after a crash)."""
    if not SHELL_TOML_SAVED.exists():
        return
    try:
        data = SHELL_TOML_SAVED.read_bytes()
        if data == b"\0missing":
            SHELL_TOML.unlink(missing_ok=True)
        else:
            tmp = SHELL_TOML.with_suffix(".toml.atalaya-tmp")
            tmp.write_bytes(data)
            os.replace(tmp, SHELL_TOML)
        SHELL_TOML_SAVED.unlink()
        log.info("restored the Omarchy shell font size")
    except OSError as e:
        log.warning("could not restore %s: %s", SHELL_TOML, e)


SCREEN_ZOOM = Path.home() / ".local/state/atalaya-os/screen-zoom.json"


def set_screen_zoom(output: Optional[str], entry: Optional[dict]) -> None:
    """Tell the cloned Omarchy bar how to draw on `output` ({"zoom", "hide"}), or clear it (None)."""
    try:
        cur = json.loads(SCREEN_ZOOM.read_text("utf-8")) if SCREEN_ZOOM.exists() else {}
        if not isinstance(cur, dict):
            cur = {}
    except (OSError, ValueError):
        cur = {}
    new = dict(cur)
    if output and entry:
        new[output] = entry
    elif output:
        new.pop(output, None)
    else:
        new = {}
    if new == cur and SCREEN_ZOOM.exists():
        return
    try:
        SCREEN_ZOOM.parent.mkdir(parents=True, exist_ok=True)
        tmp = SCREEN_ZOOM.with_suffix(".tmp")
        tmp.write_text(json.dumps(new), "utf-8")
        os.replace(tmp, SCREEN_ZOOM)
        log.info("bar on %s: %s", output or "all screens", entry or "normal")
    except OSError as e:
        log.warning("could not write %s: %s", SCREEN_ZOOM, e)


# ---------------------------------------------------------------------------------------------
# Stay awake while a viewer is connected: Omarchy's own "stay awake" switch (omarchy-toggle-idle) is a flag file.
# The lock screen can't be used comfortably from the TV or a phone, so the PC must not idle-lock under a viewer.
# OURS marks that the host set the flag, so the owner's own choice is never undone.

STAY_AWAKE = Path.home() / ".local/state/omarchy/indicators/stay-awake"
STAY_AWAKE_OURS = Path.home() / ".local/state/atalaya-os/stay-awake.ours"


def keep_awake() -> None:
    """Turn on Omarchy's stay-awake (no idle lock/screensaver) unless the owner already has it on."""
    if STAY_AWAKE.exists():
        return
    try:
        STAY_AWAKE.parent.mkdir(parents=True, exist_ok=True)
        STAY_AWAKE_OURS.parent.mkdir(parents=True, exist_ok=True)
        STAY_AWAKE_OURS.touch()
        STAY_AWAKE.touch()
        log.info("stay-awake on while a viewer is connected")
    except OSError as e:
        log.warning("could not turn on stay-awake: %s", e)


def allow_idle() -> None:
    """Undo keep_awake() (also at startup, after a crash). Leaves the flag alone if the owner set it."""
    if not STAY_AWAKE_OURS.exists():
        return
    try:
        STAY_AWAKE.unlink(missing_ok=True)
        STAY_AWAKE_OURS.unlink()
        log.info("stay-awake off: idle lock allowed again")
    except OSError as e:
        log.warning("could not turn off stay-awake: %s", e)
