# Changelog

## v0.1.0-beta (2026-12-17)

First public beta of Atalaya OS.

- Hosts: Mac (menu bar app, virtual screens, MCP agent server), Linux (Hyprland with virtual screens, or Sway
  mirroring; NVENC or software x264), Windows (untested).
- Mac host picks the next free port when another Atalaya host already uses 47700/47701.
- Viewers: iPhone/iPad, Apple TV, Android TV, Android phones and tablets (touch works as a trackpad), and a desktop viewer for Windows, Linux and Mac.
- Discovery with Bonjour, manual address for Tailscale/VPN, pairing with a 6-digit code.
- Protocol v1 with shared test vectors in Python, Java and Swift.
- Demo screen in the iPhone, iPad and Apple TV viewers.
- Optional microphone driver for the Mac (GPL-3.0, based on BlackHole).
