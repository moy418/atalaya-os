# Atalaya Viewer for Windows, Linux and Mac

See and control another computer that runs an Atalaya host (Mac, Linux or Windows) from your own desktop or laptop,
with your keyboard and mouse. Same protocol, pairing and encryption as the phone and TV viewers.

## Download

From [Releases](https://github.com/moy418/atalaya-os/releases):

| File | How to open it |
|---|---|
| `Atalaya-Viewer-Windows-<version>.exe` | Double-click it. If Windows SmartScreen says it protected your PC: **More info → Run anyway** (the beta isn't signed yet). |
| `Atalaya-Viewer-Linux-<version>.tar.gz` | Extract it and run `./install.sh` inside the folder: it adds **Atalaya Viewer** to your apps menu (no sudo; `./install.sh --uninstall` removes it). Or just run `./Atalaya-Viewer`. x86-64; any desktop, X11 or Wayland. |
| `Atalaya-Viewer-Mac-<version>.zip` | Unzip and open **Atalaya Viewer**. If macOS says it can't check it: System Settings → Privacy & Security → **Open Anyway**. Apple silicon Macs. |

## Use it

1. Start the Atalaya host on the computer you want to reach.
2. Open Atalaya Viewer (**Info** has a quick guide; **Options** has language, sound, Ctrl-as-Cmd, full screen, connection info and forget paired computers). Computers on the same network show up by themselves; or type an address
   (`192.168.1.20`, `my-pc.local`, a Tailscale name or `100.x.y.z`, with `:port` if it isn't 47700).
3. The first time, type the 6-digit code the other computer shows.

| Key | What it does |
|---|---|
| **F11** | Full screen |
| **F12** or the **≡** button (top right) | Session menu: connection info, full screen, sound, Ctrl-as-Cmd, disconnect |
| **F1** | Help (on the home screen) |
| everything else | goes to the other computer (Esc, Alt+Tab inside the window, shortcuts…) |

- **Controlling a Mac from a PC:** Ctrl works as ⌘ (Ctrl+C copies) and the Windows key as Control. Turn it off in the F12 menu.
- Typed text arrives as text, so Spanish and other keyboard layouts give the right characters (ñ, accents, @ with AltGr).
- Clipboard: copy something on your computer, click back into the window, and paste it on the other one.
- The window can be any size: on a Mac or Hyprland host it gets a screen of that size; on others the screen is scaled.

## Run from source

```bash
cd viewer-desktop
python3 -m pip install -r requirements.txt   # cryptography, zeroconf, av (FFmpeg), pygame-ce
python3 -m atalaya_viewer
```

It shares the protocol code in [`../host-pc/atalaya_host`](../host-pc/atalaya_host). Tests: `python3 -m pytest tests`.
Package with `pyinstaller atalaya-viewer.spec`.
