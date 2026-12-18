# Privacy Policy — Atalaya OS

*Last updated: December 17, 2026*

Atalaya OS is open-source software that lets you view and control your own computers from your other devices. This policy covers the Atalaya OS apps (the iPhone/iPad, Apple TV and Android TV viewers, and the Mac, Linux and Windows hosts).

## What we collect

Nothing. Atalaya OS has no accounts, no servers run by the project, no analytics, no advertising and no tracking. The developers never receive your screen, keystrokes, audio, files or any information about you or your devices.

## How the apps work

- The viewer connects **directly** to a host that you install on your own computer, over your local network (or a network you set up yourself, such as a VPN).
- Screen, audio and input travel only between your viewer and your host, encrypted end to end with standard cryptography (X25519, ChaCha20-Poly1305).
- Pairing uses a 6-digit code shown on the host. Pairing keys and the list of hosts you added are stored **only on your devices** (on Apple devices, in the Keychain and app storage).
- The viewer asks for **Local Network** access only to find hosts on your network. The host asks for screen-recording and accessibility permissions only to share your screen and receive your input.
- If you use the optional MCP agent interface on the Mac host, it listens only on your own computer (127.0.0.1), requires a token, and asks for your permission.

## TestFlight and app stores

If you install a beta through Apple TestFlight, Apple may share crash reports and feedback you choose to send with the developer, under Apple's own privacy policy. Atalaya OS itself sends nothing.

## Children

Atalaya OS is not directed at children and collects no data from anyone.

## Changes and contact

Changes to this policy will be published in this file in the repository. Questions: open an issue at https://github.com/moy418/atalaya-os/issues.
