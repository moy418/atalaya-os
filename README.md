<p align="center"><img src="docs/assets/logo.svg" width="112" alt="Atalaya logo"></p>

# Atalaya OS

See and control your computers from your phone, tablet or TV. Open source, no servers, end-to-end encrypted.

> **Beta (v0.1).** Things will break and change. Please [report what you find](CONTRIBUTING.md#reporting-bugs).
> Security issues: see [SECURITY.md](SECURITY.md).

*Atalaya* is Spanish for a watchtower.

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
| Android TV / Google TV (Android 6+) | Atalaya viewer APK | [docs/install-android-tv.md](docs/install-android-tv.md) |

Any viewer works with any host, in any mix: one Mac and an iPad, or a Mac, a Linux PC and a Windows PC with an
iPhone, an Apple TV and an Android TV. They all speak the same [protocol](docs/protocolo.md).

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

## Try it without a computer

Every viewer has a **Demo** screen (no network needed), so you can see the controls before installing a host.

## AI agents (Mac host)

The Mac host includes an MCP server for agents such as Claude Code. It only listens on the Mac itself
(`127.0.0.1:47701`), needs a token created on first launch, **asks for your permission on the viewer before
the agent takes control**, and you can pause it at any time by touching the screen. Details in
[docs/install-mac.md](docs/install-mac.md#ai-agents-mcp).

## Repository layout

| Folder | What | License |
|---|---|---|
| [`apple/`](apple) | Xcode project (XcodeGen): iPhone/iPad viewer, Apple TV viewer, shared `AtalayaKit` package | MIT |
| [`host-mac/`](host-mac) | Mac host sources (built from `apple/project.yml`) | MIT |
| [`host-pc/`](host-pc) | Linux and Windows host (Python, with a small C helper on Linux) | MIT |
| [`android-tv/`](android-tv) | Android TV viewer (Gradle, Java 17) | MIT |
| [`mic-mac/`](mic-mac) | Optional macOS microphone driver, based on BlackHole | **GPL-3.0** |
| [`docs/`](docs) | Install guides, building, protocol, troubleshooting | MIT |

Building everything from source: [docs/building.md](docs/building.md).

## License

MIT (see [LICENSE](LICENSE)), except [`mic-mac/`](mic-mac), which is a modified build of
[BlackHole](https://github.com/ExistentialAudio/BlackHole) and stays **GPL-3.0** (see
[mic-mac/LICENSE](mic-mac/LICENSE)). The driver is a separate program: the hosts only use it as an audio device
and do not link its code. Atalaya is not affiliated with Existential Audio.
