#!/usr/bin/env bash
# Atalaya OS host for Linux (beta): checks the supported setup, builds and installs the user service.
# Supported directly: Hyprland on Wayland with an NVIDIA GPU. Anything else: see AGENT-INSTALL.md.
set -euo pipefail
cd "$(dirname "$0")"
ok=1
[[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] || { echo "✗ Hyprland is not running (this beta needs Hyprland on Wayland)."; ok=0; }
command -v nvidia-smi >/dev/null || { echo "✗ No NVIDIA driver found (this beta encodes with NVENC)."; ok=0; }
for c in python3 make gcc pkg-config wayland-scanner wl-copy wtype notify-send pw-cli; do
  command -v "$c" >/dev/null || { echo "✗ Missing: $c"; ok=0; }
done
pkg-config --exists libavcodec libswscale wayland-client 2>/dev/null || { echo "✗ Missing FFmpeg/Wayland development libraries."; ok=0; }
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
