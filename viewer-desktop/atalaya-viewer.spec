# PyInstaller spec for the Atalaya desktop viewer. Build from this folder:  pyinstaller atalaya-viewer.spec
import sys
from pathlib import Path

here = Path(SPECPATH)
icon = str(here / "atalaya_viewer" / "icon.png")

a = Analysis(
    [str(here / "run_viewer.py")],
    pathex=[str(here), str(here.parent / "host-pc")],
    datas=[(icon, "atalaya_viewer")],
    hiddenimports=["atalaya_host.protocol", "atalaya_host.crypto", "atalaya_host.video", "atalaya_host.audio",
                   "zeroconf._utils.ipaddress", "zeroconf._handlers.answers"],
    excludes=["tkinter", "numpy"],
)
pyz = PYZ(a.pure)

if sys.platform == "darwin":
    exe = EXE(pyz, a.scripts, [], exclude_binaries=True, name="Atalaya Viewer", console=False, icon=icon)
    coll = COLLECT(exe, a.binaries, a.datas, name="Atalaya Viewer")
    app = BUNDLE(coll, name="Atalaya Viewer.app", icon=icon, bundle_identifier="io.github.atalaya-os.viewer-desktop",
                 info_plist={"NSLocalNetworkUsageDescription": "Atalaya finds and connects to your computers on this network.",
                             "NSBonjourServices": ["_atalaya._tcp"], "NSHighResolutionCapable": True,
                             "CFBundleShortVersionString": "0.1.0"})
else:
    exe = EXE(pyz, a.scripts, a.binaries, a.datas, name="Atalaya-Viewer", console=False, icon=icon)
