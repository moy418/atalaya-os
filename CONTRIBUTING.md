# Contributing

Thanks for helping! Atalaya is a beta; small, focused pull requests are easiest to review.

## Reporting bugs

Open an issue with:
- what you did, what you expected and what happened;
- host OS and version (macOS / Linux distro + desktop / Windows) and the viewer (iPhone, iPad, Apple TV, Android TV);
- the host log: Mac `~/Library/Logs/Atalaya OS/host.log`, Linux `journalctl --user -u atalaya-os-host`, Windows
  `%APPDATA%\AtalayaOS\*.log`. **Remove addresses, names and pairing codes before posting.**

Security problems: [SECURITY.md](SECURITY.md), not public issues.

## Development

- Build and test instructions: [docs/building.md](docs/building.md).
- **Protocol changes** go first in [docs/protocolo.md](docs/protocolo.md), then regenerate the vectors and update
  all three implementations (Python, Java, Swift). New fields must be optional so older viewers and hosts keep
  working. `scripts/check-vectors.sh` must pass.
- Never commit secrets: no keys, tokens, signing files (`*.jks`, `Local.xcconfig`, `local.properties`), pairing
  codes, or personal addresses. `.gitignore` covers the usual ones.
- Code comments are in English or Spanish; user-facing docs in English.

## License of contributions

By contributing you agree that your contribution is licensed under the MIT License, except changes inside
`mic-mac/`, which are GPL-3.0.
