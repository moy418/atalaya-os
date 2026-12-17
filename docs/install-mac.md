# Install the Atalaya host on a Mac

**Requirements:** macOS 14 Sonoma or later, Apple silicon or Intel. A viewer (iPhone, iPad, Apple TV or Android TV)
on the same network, or on the same Tailscale network.

> The Mac host uses a private CoreGraphics API (`CGVirtualDisplay`) for virtual screens, so it can't be sold
> in the Mac App Store. It's distributed as a signed, notarized DMG instead.

## 1. Install

- **Release (recommended):** download `Atalaya-<version>.dmg` from the GitHub
  [Releases](../../../releases) page, open it and drag **Atalaya** to Applications.
- **From source:** see [building.md](building.md#mac-host).

## 2. First launch and permissions

Open Atalaya. An eye icon appears in the menu bar (there is no Dock icon). macOS asks for these, once:

| Permission | Where | Why |
|---|---|---|
| Screen Recording | System Settings → Privacy & Security → Screen & System Audio Recording | send the screen and its sound to the viewer |
| Accessibility | System Settings → Privacy & Security → Accessibility | turn taps and keys from the viewer into clicks and typing |
| Local Network | asked on first launch | let viewers find the Mac with Bonjour |

After granting Screen Recording and Accessibility, **quit Atalaya from its menu and open it again** (macOS
applies them on the next launch).

## 3. Pair a viewer

1. Open the viewer on your phone, tablet or TV. The Mac appears in the list by itself (same Wi-Fi).
2. Tap it. The Mac shows a **6-digit code** in its menu bar panel (and a notification).
3. Type the code on the viewer. Done: next time it connects without a code.

No screen on the Mac (headless)? While pairing, the code is also in
`~/Library/Application Support/Atalaya OS/pairing-code.txt` (readable over SSH).

Too many wrong codes lock pairing for a while; unlock it from the menu bar panel.

## 4. What the viewer sees

By default each viewer gets its **own virtual screen** sized to the device (an iPad gets an iPad-shaped
desktop). The menu bar panel has an option to show viewers the Mac's real screen instead.

## Optional: use your phone's microphone on the Mac

Atalaya can play the viewer's microphone into a virtual microphone on the Mac, so Zoom, FaceTime or any app can
use it. This needs the separate **Atalaya Microphone** driver (GPL-3.0, based on BlackHole):

```bash
cd mic-mac
./build.sh      # downloads BlackHole v0.7.3 the first time and builds the driver
./install.sh    # asks for your password: copies it to /Library/Audio/Plug-Ins/HAL and restarts audio
```

Then in the viewer: **Más (···) → Usar mi micrófono en la computadora**, and pick **Atalaya Microphone** in your app.
Remove it: `sudo rm -rf /Library/Audio/Plug-Ins/HAL/AtalayaMic.driver && sudo killall coreaudiod`.

## AI agents (MCP)

The Mac host includes an MCP server so an AI agent (Claude Code or any MCP client) can use the Mac while you
watch from a viewer.

- It only listens on the Mac itself: `http://127.0.0.1:47701/mcp`.
- It needs a bearer token, created on first launch and kept in the Keychain.
- **The agent asks first:** nothing happens until you tap **Allow** on a viewer. Touch the screen at any time to
  pause it and take control back. Terminal and password apps need an extra yes. Every action is logged.
- By default the agent works on its own virtual screen, so it doesn't fight you for the mouse.

To connect Claude Code, open the menu bar panel → **Copy Claude Code command** and paste it in Terminal. It looks like:

```bash
claude mcp add --scope user --transport http atalaya http://127.0.0.1:47701/mcp \
  --header "Authorization: Bearer <token>"
```

Check it works: `scripts/mcp-smoke-test.sh <token>`.

## Away from home

See [remote-access.md](remote-access.md). In the menu bar panel you can also let your own Tailscale devices
(same Tailscale login) connect without a code; it's **off** by default.

## Uninstall

Quit Atalaya from its menu, drag it from Applications to the Trash, and optionally remove
`~/Library/Application Support/Atalaya OS` and the "atalaya-os" items in Keychain Access.
