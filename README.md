<p align="center"><img src="docs/assets/banner.png" alt="Atalaya OS: a watchtower whose light reaches phones, tablets, TVs and computers" width="100%"></p>

<p align="center">
  <a href="https://atalaya.houseofmoy.us"><img alt="Website" src="https://img.shields.io/badge/website-atalaya.houseofmoy.us-FFB547?style=flat-square&labelColor=2A3B6E"></a>
  <a href="https://github.com/moy418/atalaya-os/releases"><img alt="Release" src="https://img.shields.io/github/v/release/moy418/atalaya-os?include_prereleases&style=flat-square&labelColor=2A3B6E&color=EDF0F6&label=release"></a>
  <a href="https://testflight.apple.com/join/Z4QnVpJd"><img alt="TestFlight" src="https://img.shields.io/badge/iPhone%20%26%20iPad-TestFlight-EDF0F6?style=flat-square&labelColor=2A3B6E"></a>
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-EDF0F6?style=flat-square&labelColor=2A3B6E"></a>
</p>

<p align="center"><b>English</b> · <a href="README.es.md">Español</a></p>

<p align="center"><b><a href="https://atalaya.houseofmoy.us">Website</a></b> · <a href="https://github.com/moy418/atalaya-os/releases">Downloads</a> · <a href="INSTALL.md">Install by hand</a> · <a href="AGENT-INSTALL.md">Install with your AI agent</a></p>

# Atalaya OS

**Your computers, on every screen you own.** See and control a Mac, Linux or Windows computer from an iPhone,
iPad, Android phone or tablet, Apple TV, Android TV or another computer, at home or away. Open source, no accounts, no servers, end-to-end encrypted.

<p align="center"><img src="docs/assets/overview.svg" width="760" alt="Viewers on iPhone, iPad, Apple TV and Android TV connect directly to hosts on Mac, Linux and Windows"></p>

- **A screen that fits the device.** On a Mac or Linux PC, each phone, tablet or TV gets its own virtual display
  sized to it, so an iPad gets an iPad-shaped desktop instead of a squinty mirror.
- **Real input.** Touch, trackpad gestures, hardware keyboards with ⌘⌥⌃⇧, TV remotes, clipboard both ways.
- **Sound both ways.** Hear the computer on your device, and (optionally) use your phone's microphone as the computer's mic.
- **AI agents with a hand on the brake.** On the Mac, an MCP server lets agents like Claude Code use the computer
  while you watch; they ask first and pause the moment you touch the screen.
- **Private by design.** Devices pair with a 6-digit code and talk directly, encrypted. Nothing goes through a server,
  because there isn't one.

> **Beta (v0.1).** Expect rough edges. Please [report what you find](CONTRIBUTING.md#reporting-bugs).
> Security issues: [SECURITY.md](SECURITY.md). Privacy: [PRIVACY.md](PRIVACY.md) — Atalaya OS collects nothing.

*Atalaya* is Spanish for a watchtower.

## Does my setup qualify for a direct install?

If everything you use is in the **"Install directly"** column, follow [INSTALL.md](INSTALL.md) as written.
If something is in the **"Use an AI agent"** column, give [AGENT-INSTALL.md](AGENT-INSTALL.md) to a coding agent
(Claude Code, Codex, Cursor…): it will check your system and adapt what's needed before installing.

| | Install directly (tested) | Use an AI agent to adapt |
|---|---|---|
| Mac host | macOS 14+ with the current Xcode (tested with 27.3) | older Xcode versions |
| Linux host | Hyprland (full: virtual screens) or Sway (mirror), any GPU: NVENC on NVIDIA, otherwise software x264. Tested on Omarchy/Arch (Hyprland) and in an Ubuntu 24.04 VM (Sway) | GNOME, KDE, X11, other compositors |
| Windows host | — (written but untested) | Windows 10/11 |
| iPhone / iPad | iOS 17+: [TestFlight](https://testflight.apple.com/join/Z4QnVpJd), or built from a Mac with Xcode | — |
| Apple TV | tvOS 17+, built from a Mac with Xcode | — |
| Android TV | Android 6+ TV: the APK from Releases | Fire TV |
| Windows, Linux or Mac (viewer) | The desktop viewer from Releases (new) | other CPUs (ARM Linux/Windows) |
| Android phone / tablet | Android 6+, same APK: touch works as a trackpad (new, not yet tried on many phones) | — |

## Install

- **Ready-made downloads:** on the [Releases](../../releases) page (see what each one needs below).
- **By hand:** [INSTALL.md](INSTALL.md), step by step (about 30–60 minutes the first time; this beta is built
  from source).
- **With your AI agent:** give [AGENT-INSTALL.md](AGENT-INSTALL.md) to Claude Code, Codex, Cursor or any coding
  agent and it will set things up with you, asking before anything that needs your password or a download.

## See it first: demo mode

The iPhone, iPad and Apple TV viewers have a **Demo** screen that needs no computer and no network: a sample desktop where you can try the
pointer, windows and the AI-agent explainer before installing a host. On iPhone/iPad tap **Try the demo**; on
Apple TV pick **Demo**.

<p align="center"><img src="docs/assets/demo-linux-host.png" width="720" alt="A Linux desktop (Sway) as received and decoded by an Atalaya viewer"></p>
<p align="center"><sub>A real frame received by an Atalaya viewer from the Linux host: Sway on Ubuntu 24.04, software H.264, paired with a 6-digit code.</sub></p>

## What do I install?

You need one **host** on each computer you want to reach, and one **viewer** on each device you want to use.

| I want to reach… | Install on that computer | Guide |
|---|---|---|
| a Mac (macOS 14+) | Atalaya host for Mac (menu bar app) | [docs/install-mac.md](docs/install-mac.md) |
| a Linux PC (Hyprland/wlroots, Wayland) | Atalaya host for Linux (Python service) | [docs/install-linux.md](docs/install-linux.md) |
| a Windows PC (10/11) | Atalaya host for Windows (**untested beta**) | [docs/install-windows.md](docs/install-windows.md) |

| I want to use… | Install | Guide |
|---|---|---|
| iPhone or iPad (iOS 17+) | Atalaya viewer for iOS | [docs/install-iphone-ipad.md](docs/install-iphone-ipad.md) |
| Apple TV (tvOS 17+) | Atalaya viewer for tvOS | [docs/install-apple-tv.md](docs/install-apple-tv.md) |
| Windows, Linux or Mac computer | Atalaya Viewer (desktop) | [viewer-desktop/README.md](viewer-desktop/README.md) |
| Android phone, tablet or TV (Android 6+) | Atalaya viewer APK | [docs/install-android-tv.md](docs/install-android-tv.md) |

Any viewer works with any host, in any mix: one Mac and an iPad, or a Mac, a Linux PC and a Windows PC with an
iPhone, an Apple TV and an Android TV. They all speak the same [protocol](docs/protocolo.md).

**Recommended: a keyboard and a mouse.** Touch works, but for real work connect a Bluetooth or USB keyboard and
mouse to the device you watch from:

| Viewer | Keyboard | Mouse / trackpad |
|---|---|---|
| iPad | ✅ | ✅ |
| iPhone | ✅ | — (use touch) |
| Android phone, tablet or TV | ✅ | ✅ |
| Windows, Linux or Mac (desktop viewer) | ✅ your own | ✅ your own |
| Apple TV | — (use the remote) | — |

**Away from home?** Put the computer and the device on [Tailscale](docs/remote-access.md) (or any VPN) and add
the computer by its address.

## How it works

- **Find:** hosts announce themselves on the local network with Bonjour/mDNS (`_atalaya._tcp`, port 47700).
  Viewers list them by themselves. Anything else (Tailscale, other subnets) is added by name or IP.
- **Pair:** the first time, the host shows a **6-digit code** and you type it on the viewer. Each side then
  remembers the other's identity key. Wrong codes lock pairing for a while.
- **Stream:** H.264/HEVC video and Opus audio, encrypted with keys from an X25519 handshake (ChaCha20-Poly1305).
  Touch, keyboard, mouse and remote-control input go back the same way.
- **No accounts, no cloud:** devices talk to each other directly. There is no Atalaya server.

| Feature | Mac host | Linux host | Windows host |
|---|---|---|---|
| Screen, keyboard, mouse, touch | ✅ | ✅ | 🧪 untested |
| Virtual screen sized to the viewer | ✅ (private `CGVirtualDisplay` API) | ✅ (Hyprland headless output) | — (mirror only) |
| Computer audio on the viewer | ✅ | ✅ | 🧪 |
| Viewer's microphone as a computer mic | ✅ (optional driver, GPL) | ✅ (PipeWire) | — |
| AI agents (MCP) that ask before acting | ✅ | — | — |

## AI agents (Mac host)

The Mac host includes an MCP server for agents such as Claude Code. It only listens on the Mac itself
(`127.0.0.1:47701`), needs a token created on first launch, **asks for your permission on the viewer before
the agent takes control** (approve from an iPhone or iPad viewer; the Android and Apple TV viewers can't answer that prompt yet, so don't keep only those connected while an agent asks), and you can pause it at any time by touching the screen. Details in
[docs/install-mac.md](docs/install-mac.md#ai-agents-mcp).

## Repository layout

| Folder | What | License |
|---|---|---|
| [`apple/`](apple) | Xcode project: Mac host, iPhone/iPad viewer, Apple TV viewer, shared `AtalayaKit` package | MIT |
| [`host-mac/`](host-mac) | Mac host sources (built from `apple/project.yml`) | MIT |
| [`host-pc/`](host-pc) | Linux and Windows host (Python, with a small C helper on Linux) | MIT |
| [`android-tv/`](android-tv) | Android viewer for TVs, phones and tablets (Gradle, Java 17) | MIT |
| [`viewer-desktop/`](viewer-desktop) | Desktop viewer for Windows, Linux and Mac (Python, PyAV, pygame-ce) | MIT |
| [`mic-mac/`](mic-mac) | Optional macOS microphone driver, based on BlackHole | **GPL-3.0** |
| [`docs/`](docs) | Install guides, building, protocol, troubleshooting | MIT |

Building everything from source: [docs/building.md](docs/building.md). Regenerating the README screenshots:
`scripts/capture-demo-screens.sh` (Mac with Xcode).

## Beta status

| Piece | Status |
|---|---|
| Mac host | builds and runs; virtual displays, audio, MCP agents |
| iPhone / iPad viewer | builds; demo mode; UI mostly in Spanish for now |
| Apple TV viewer | basic (pointer, click, keyboard); compile-tested |
| Android viewer (TV, phone, tablet) | builds and passes its tests; phone/tablet touch controls are new; not yet tried on many devices |
| Linux host | Hyprland (virtual screens) or Sway (mirror); hardware or software encoding. Pairing and streaming tested end to end with the command-line test viewer on Ubuntu 24.04 + Sway in a VM; daily use on Omarchy (Hyprland) |
| Windows host | written, **untested** |
| Downloads | Mac DMG, Windows zip, Linux tarball and Android APK on [Releases](../../releases). Until the maintainer's signing keys are added, the Mac app isn't notarized (macOS asks you to allow it once) and the APK uses a test key |
| iPhone / iPad downloads | TestFlight public beta: [https://testflight.apple.com/join/Z4QnVpJd](https://testflight.apple.com/join/Z4QnVpJd) (Apple TV: build from source for now) |

## License

MIT (see [LICENSE](LICENSE)), except [`mic-mac/`](mic-mac), which is a modified build of
[BlackHole](https://github.com/ExistentialAudio/BlackHole) and stays **GPL-3.0** (see
[mic-mac/LICENSE](mic-mac/LICENSE)). The driver is a separate program: the hosts only use it as an audio device
and do not link its code. Atalaya is not affiliated with Existential Audio.
