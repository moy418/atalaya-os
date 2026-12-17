# Security

Atalaya lets a device see and control a computer, so security bugs matter a lot. Thank you for reporting them.

## Reporting a vulnerability

Please **don't open a public issue**. Use GitHub's private vulnerability reporting
(**Security → Report a vulnerability** on this repository). Include the component (Mac host, Linux/Windows host,
viewer), the version and how to reproduce. We aim to answer within 7 days. This is a beta maintained by
volunteers: there is no bug bounty.

## Threat model (beta)

**What we protect:** the screen contents, the input you send, the clipboard and audio, and control of the
computer.

**Trust model**

- A computer only accepts viewers that are **paired**. Pairing needs the 6-digit code shown on the computer.
  Each side then pins the other's long-term Ed25519 identity key (trust on first use).
- Wrong codes: pairing pauses after 3 tries and locks after 10 until unlocked on the computer.
- Every session does an X25519 key exchange bound to both identities and (on first pairing) to the code; all
  messages after the greeting are encrypted and authenticated with ChaCha20-Poly1305. Details:
  [docs/protocolo.md](docs/protocolo.md).
- Optional conveniences, **off by default**: auto-pairing your own Tailscale devices (same Tailscale login,
  verified with `tailscale whois`), and a shared "household" key file that lets your own devices skip the code.
  The published apps never contain such a key.

**AI agents (Mac host).** The MCP server listens on `127.0.0.1` only and requires a bearer token created on
first launch (stored in the Keychain). Before an agent can act, a person must approve it on a viewer; touching
the screen pauses it. Sensitive apps (Terminal, password managers) need an extra confirmation, and actions are
logged. Anyone who can run code as your user on the Mac can read the token: treat the Mac as trusted.

**Out of scope / known limits**

- Someone who already controls your computer or a paired, unlocked device.
- Exposing port 47700 to the internet is not recommended; use Tailscale or a VPN.
- Traffic analysis (an observer can see that a session is happening and its bandwidth).
- The Windows host is untested.

**What's stored where**

| Data | Mac | Linux | Windows | Viewers |
|---|---|---|---|---|
| Identity keys, tokens | Keychain (`atalaya-os`) | `~/.config/atalaya-os` (0600) | `%APPDATA%\AtalayaOS` | Keychain / Android Keystore |
| Paired devices | app preferences | `~/.config/atalaya-os` | `%APPDATA%\AtalayaOS` | — |
| Pairing code (only while pairing) | `~/Library/Application Support/Atalaya OS` | `~/.local/state/atalaya-os` | `%APPDATA%\AtalayaOS` | — |

Nothing is sent to any server operated by the project: there is none.
