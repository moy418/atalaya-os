# Atalaya OS host for Linux and Windows

Shares this computer's screen with the Atalaya viewers (iPhone, iPad, Apple TV, Android phone, tablet or TV) and lets them
control it: H.264 video (NVENC, or software x264 without NVIDIA), Opus audio, keyboard, mouse, gestures, clipboard and apps. It speaks the
same [protocol](../docs/protocolo.md) as the Mac host.

- **Linux:** Hyprland (virtual screens) or Sway (mirror) on Wayland, any GPU. Downloaded the tarball? Keep this folder where it is and run `./install.sh`. Guide: https://github.com/moy418/atalaya-os/blob/main/docs/install-linux.md
- **Windows:** written but **untested**. Downloaded the zip? Double-click **Install Atalaya.cmd**. Guide: https://github.com/moy418/atalaya-os/blob/main/docs/install-windows.md

```bash
make test        # tests only
make check       # tests + pyflakes + mypy
make && make install   # Linux: build the helper, venv and the systemd user service
```

| Port | Viewer sees |
|---|---|
| 47700 | auto: phones, tablets and TVs get a virtual screen of their own size; desktops mirror the main monitor |
| 47701 | always the virtual screen (`ATALAYA` output) |

## Keyboard: the ⌘ key from Apple devices

- ⌘ works as **Ctrl** (⌘Z, ⌘F, ⌘T, ⌘W…).
- On Omarchy: ⌘C/⌘V/⌘X → Super+C/V/X (universal copy and paste), ⌘Space → menu, ⌘Q → close window.
- Mac-style navigation: ⌘←/→ = Home/End, ⌥←/→/⌫ = Ctrl+←/→/⌫, ⌘Tab = Alt+Tab.
- Accents, ñ and emoji are typed with `wtype`. The host assumes a **US** keyboard layout.

## Code map

| File | What |
|---|---|
| `atalaya_host/protocol.py`, `crypto.py`, `video.py`, `audio.py` | protocol v1, handshake and encryption, packets |
| `atalaya_host/net.py`, `pairing.py`, `tailnet.py`, `household.py` | sessions, 6-digit pairing, optional Tailscale and shared-key trust |
| `atalaya_host/host.py`, `config.py`, `__main__.py` | the service, settings (`~/.config/atalaya-os/config.json`) and CLI |
| `atalaya_host/backends/linux/` | Hyprland, capture helper, virtual output, uinput keyboard |
| `atalaya_host/backends/windows.py` | Windows (ffmpeg ddagrab, SendInput) |
| `native/linux/atalaya-helper.c` | wlr-screencopy → swscale → h264_nvenc, plus a virtual pointer |
| `tests/` | pytest, including the shared protocol vectors |
| `tools/generar-vectores.py`, `tools/test_viewer.py` | regenerate the vectors; a command-line test viewer |
