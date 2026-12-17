#!/usr/bin/env bash
# Atalaya OS host for Linux (beta): checks the supported setup, builds and installs the user service.
# Supported directly: Hyprland (full) or Sway (mirror) on Wayland; NVENC on NVIDIA, software x264 otherwise.
# Anything else (GNOME, KDE, X11): see AGENT-INSTALL.md.
set -euo pipefail
cd "$(dirname "$0")"
ok=1
if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then echo "✓ Hyprland: full support (virtual screens per device)."
elif [[ -n "${SWAYSOCK:-}" ]]; then echo "✓ Sway: mirror of the main monitor (virtual screens need Hyprland)."
else echo "✗ Neither Hyprland nor Sway is running (this beta supports those two Wayland compositors)."; ok=0; fi
command -v nvidia-smi >/dev/null && echo "✓ NVIDIA: hardware encoding (NVENC)." || echo "· No NVIDIA GPU: the CPU will encode the video (software x264)."
for c in python3 make gcc pkg-config wayland-scanner wl-copy wtype notify-send; do
  command -v "$c" >/dev/null || { echo "✗ Missing: $c"; ok=0; }
done
pkg-config --exists libavcodec libswscale wayland-client 2>/dev/null || { echo "✗ Missing FFmpeg/Wayland development libraries."; ok=0; }
command -v pw-cli >/dev/null || echo "· No PipeWire tools (pw-cli): sound and the viewer's microphone will be off."
[[ -w /dev/uinput ]] || echo "! /dev/uinput is not writable: typing won't work until your user can write it (e.g. the 'input' group)."
if [[ $ok == 0 ]]; then
  echo
  echo "Your system isn't the tested setup or is missing packages (see docs/install-linux.md)."
  echo "Install them, or give AGENT-INSTALL.md to an AI coding agent to adapt Atalaya to your system."
  exit 1
fi
make
make install
echo
echo "Done. Atalaya OS host is running: systemctl --user status atalaya-os-host"
echo "Open the Atalaya viewer on your phone/tablet/TV and type the 6-digit code shown here."
