"""atalaya-host: command line.

  python -m atalaya_host run [--dry-run-input] [--port N] [--workspace-port N] [--no-bonjour]
  python -m atalaya_host devices | remove <fingerprint|name> | unlock | code | info
"""
from __future__ import annotations

import argparse
import asyncio
import logging
import signal
import sys

from .config import Settings, config_dir, host_id, state_dir
from .crypto import Identity
from .pairing import PairingStore


def make_backend(settings: Settings):
    if sys.platform == "win32":
        from .backends.windows import WindowsBackend
        return WindowsBackend(settings)
    from .backends.linux import LinuxBackend
    return LinuxBackend(settings)


async def run(settings: Settings) -> None:
    from .host import HostController
    identity = Identity.load_or_create(config_dir() / "identity.key")
    pairing = PairingStore(config_dir() / "paired-devices.json")
    controller = HostController(settings, make_backend(settings), identity, pairing)
    stop = asyncio.Event()
    loop = asyncio.get_running_loop()
    for sig in (signal.SIGINT, signal.SIGTERM):
        try:
            loop.add_signal_handler(sig, stop.set)
        except (NotImplementedError, RuntimeError):     # Windows
            signal.signal(sig, lambda *_: loop.call_soon_threadsafe(stop.set))
    logging.getLogger("atalaya").info("Atalaya host %r, id %s, key %s", controller.host_name, controller.host_id,
                                      Identity.fingerprint(identity.public_key))
    await controller.start()
    try:
        await stop.wait()
    finally:
        await controller.stop()


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="atalaya-host", description="Atalaya host for Linux and Windows")
    sub = ap.add_subparsers(dest="cmd")
    r = sub.add_parser("run", help="run the host (default)")
    r.add_argument("--dry-run-input", action="store_true", help="log input events instead of injecting them")
    r.add_argument("--port", type=int)
    r.add_argument("--workspace-port", type=int, help="0 disables the virtual-monitor listener")
    r.add_argument("--bind")
    r.add_argument("--no-bonjour", action="store_true")
    r.add_argument("--mirror-output")
    r.add_argument("--workspace-output", help="virtual output name in workspace mode (default: ATALAYA)")
    r.add_argument("--name")
    r.add_argument("-v", "--verbose", action="store_true")
    r.add_argument("--log-file", help="log to this file (rotated) instead of stderr")
    sub.add_parser("devices", help="list paired devices")
    rm = sub.add_parser("remove", help="forget a paired device")
    rm.add_argument("device", help="fingerprint (e.g. 3F2A-91C0) or name")
    sub.add_parser("unlock", help="unlock pairing after too many wrong codes")
    sub.add_parser("code", help="show the pairing code a device is waiting for")
    sub.add_parser("info", help="show this host's identity")
    sub.add_parser("init-config", help="write the default config file")
    args = ap.parse_args(argv)
    cmd = args.cmd or "run"

    store = PairingStore(config_dir() / "paired-devices.json")
    if cmd == "devices":
        for d in store.list():
            print(f"{d.fingerprint}  {d.name}")
        return 0
    if cmd == "remove":
        gone = store.remove(args.device)
        print("\n".join(f"removed {d.fingerprint} {d.name}" for d in gone) or "no such device")
        return 0 if gone else 1
    if cmd == "unlock":
        store.unlock()
        print("pairing unlocked")
        return 0
    if cmd == "code":
        p = state_dir() / "pairing-code.txt"
        print(p.read_text().strip() if p.exists() else "no device is waiting for a code")
        return 0
    if cmd == "info":
        ident = Identity.load_or_create(config_dir() / "identity.key")
        s = Settings.load()
        print(f"name: {s.display_name()}\nhost id: {host_id()}\nkey: {Identity.fingerprint(ident.public_key)}\n"
              f"config: {config_dir()}")
        return 0
    if cmd == "init-config":
        print(Settings().save_default())
        return 0

    settings = Settings.load()
    if getattr(args, "dry_run_input", False):
        settings.input = False
    for name in ("port", "workspace_port", "bind", "mirror_output", "workspace_output", "name"):
        v = getattr(args, name, None)
        if v is not None:
            setattr(settings, name, v)
    if getattr(args, "no_bonjour", False):
        settings.bonjour = False
    handlers: list[logging.Handler] | None = None
    if getattr(args, "log_file", None):
        from logging.handlers import RotatingFileHandler
        handlers = [RotatingFileHandler(args.log_file, maxBytes=2_000_000, backupCount=2, encoding="utf-8")]
    logging.basicConfig(level=logging.DEBUG if getattr(args, "verbose", False) else logging.INFO, handlers=handlers,
                        format="%(asctime)s %(levelname).1s %(name)s: %(message)s", datefmt="%Y-%m-%d %H:%M:%S")
    logging.getLogger("asyncio").setLevel(logging.WARNING)
    try:
        asyncio.run(run(settings))
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
