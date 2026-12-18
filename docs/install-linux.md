# Install the Atalaya host on Linux

> **Beta scope:** Wayland with **Hyprland** (everything, including virtual screens sized to each device) or
> **Sway** (mirror of the main monitor). Video uses NVENC on NVIDIA GPUs and software x264 everywhere else.
> Developed on Omarchy (Hyprland + NVIDIA); pairing and streaming also tested on Ubuntu 24.04 with Sway and
> software encoding. GNOME, KDE and X11 aren't supported yet: an AI agent can adapt them (AGENT-INSTALL.md).

## 1. Requirements

- A Hyprland or Sway session. NVIDIA with NVENC is optional (faster); without it the CPU encodes.
- Python 3.10+ with `venv`.
- Build tools for the small native helper: `gcc`, `make`, `pkg-config`, `wayland-scanner`, FFmpeg development
  libraries (`libavcodec`, `libavutil`, `libswscale`) with `libx264` (and `h264_nvenc` for NVIDIA).
- Runtime tools: `wl-clipboard` (`wl-copy`, `wl-paste`), `wtype`, `libnotify` (`notify-send`), PipeWire
  (`pw-cli`, `pw-cat`, `pw-link`, `wpctl`), `libopus`.
- Write access to `/dev/uinput` for the virtual keyboard (usually: add yourself to the `input` group, or a udev
  rule, then log out and in).

Ubuntu / Debian: `sudo apt install build-essential pkg-config libwayland-dev libavcodec-dev libavutil-dev
libswscale-dev wl-clipboard wtype libnotify-bin pipewire-bin libopus0 python3-venv`

Arch / Omarchy example:

```bash
sudo pacman -S --needed base-devel python wayland ffmpeg wl-clipboard wtype libnotify pipewire opus
```

## 2. Install

**Easiest:** download `Atalaya-Linux-<version>.tar.gz` from [Releases](https://github.com/moy418/atalaya-os/releases),
extract it somewhere it can stay (for example `~/atalaya-os`, not a folder you'll clean up: the service runs from there),
and run `./install.sh` inside it.

**From source:**

```bash
git clone https://github.com/moy418/atalaya-os.git ~/atalaya-os
cd ~/atalaya-os/host-pc
./install.sh     # checks the system, builds the helper and venv (PyPI: cryptography, zeroconf), installs the service
```

The host types with a **US keyboard layout**. If your keyboard is Spanish or Latin American, accents and ñ still
arrive (they're typed as text), but some symbols may land on different keys.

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
