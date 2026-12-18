# Install the Atalaya host on Windows

> **Untested beta.** The Windows host is written but hasn't been tested on a real Windows machine yet. Expect
> rough edges and please report what you find.

**Requirements:** Windows 10 or 11, an administrator account for the installer, internet access (the installer
gets Python 3.12 and FFmpeg with `winget`).

## Install

**Easiest:** download `Atalaya-Windows-<version>.zip` from [Releases](https://github.com/moy418/atalaya-os/releases),
unzip it, double-click **Install Atalaya.cmd** and accept the administrator prompt. It runs the same installer as below.

**From source or by hand:**

1. Download or clone this repository.
2. Open **PowerShell as administrator** in the `host-pc` folder and run:

   ```powershell
   Set-ExecutionPolicy -Scope Process Bypass
   .\windows\install.ps1
   ```

   It installs Python 3.12 and FFmpeg (winget) if missing, copies the host to
   `%LOCALAPPDATA%\Programs\AtalayaOS`, creates a scheduled task **"Atalaya OS Host"** that starts when you sign
   in (as your user, not elevated), and opens the firewall: TCP 47700 from your local subnet and Tailscale,
   UDP 5353 (Bonjour) from your local subnet.

## Pair a viewer

The PC appears in the viewer as `<name> (Windows)`. Tap it; a notification shows the **6-digit code** (also in
`%APPDATA%\AtalayaOS\pairing-code.txt`). Type it on the viewer.

## What works

Mirror of the main screen (no virtual screens yet), keyboard, mouse, clipboard and audio, if all goes well.

## Uninstall

`.\windows\uninstall.ps1` as administrator (add `-Purge` to also delete `%APPDATA%\AtalayaOS`).
