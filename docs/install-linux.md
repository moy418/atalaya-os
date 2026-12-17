# Install the Atalaya host on Linux

> **Beta scope:** the Linux host currently supports **Hyprland (Wayland, wlroots protocols) with an NVIDIA GPU**
> (hardware H.264 with NVENC). It's developed on Omarchy. GNOME, KDE, X11 and AMD/Intel encoders are not
> supported yet; contributions welcome.

## 1. Requirements

- Hyprland session, NVIDIA driver with NVENC.
- Python 3.10+ with `venv`.
- Build tools for the small native helper: `gcc`, `make`, `pkg-config`, `wayland-scanner`, FFmpeg development
  libraries (`libavcodec`, `libavutil`, `libswscale`) built with `h264_nvenc`.
- Runtime tools: `wl-clipboard` (`wl-copy`, `wl-paste`), `wtype`, `libnotify` (`notify-send`), PipeWire
  (`pw-cli`, `pw-cat`, `pw-link`, `wpctl`), `libopus`.
- Write access to `/dev/uinput` for the virtual keyboard (usually: add yourself to the `input` group, or a udev
  rule, then log out and in).

Arch / Omarchy example:

```bash
sudo pacman -S --needed base-devel python wayland ffmpeg wl-clipboard wtype libnotify pipewire opus
```

## 2. Install

```bash
git clone https://github.com/<owner>/atalaya.git
cd atalaya/host-pc
make             # builds bin/atalaya-helper and the Python venv (downloads cryptography + zeroconf from PyPI)
make install     # creates ~/.config/atalaya-os/config.json and starts the systemd user service
```

Check it: `systemctl --user status atalaya-os-host` · logs: `journalctl --user -u atalaya-os-host -f`.

## 3. Firewall

Viewers connect to **TCP 47700** (and 47701 for the "space" mode). Bonjour uses **UDP 5353**. If you use a
firewall, allow those from your local network and from Tailscale (`100.64.0.0/10`) only. For ufw:

```bash
sudo ufw allow from <your LAN, e.g. 192.168.1.0/24> to any port 47700:47701 proto tcp
sudo ufw allow from <your LAN> to any port 5353 proto udp
sudo ufw allow in on tailscale0 to any port 47700:47701 proto tcp
```

## 4. Pair a viewer

Open the viewer: the PC appears as `<hostname> (Linux)`. Tap it; a notification on the PC shows the **6-digit
code** (also in `~/.local/state/atalaya-os/pairing-code.txt`). Type it on the viewer.
After too many wrong codes pairing locks; unlock with `.venv/bin/python -m atalaya_host unlock`.

## What the viewer sees

- Port 47700, **auto**: phones, tablets and TVs get their own virtual output (named `ATALAYA`) sized to the
  device; a desktop viewer mirrors the main monitor.
- Port 47701, **space**: always the virtual output.

Settings live in `~/.config/atalaya-os/config.json` (see `atalaya_host/config.py` for every option).

## Microphone

The viewer's microphone becomes a PipeWire source called **"Micrófono de Atalaya"** while you talk. It is never
linked to your speakers.

## Uninstall

`make uninstall`, then delete the folder and `~/.config/atalaya-os`, `~/.local/state/atalaya-os`.
