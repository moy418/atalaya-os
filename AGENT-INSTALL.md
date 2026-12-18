<p><b>English</b> · <a href="AGENT-INSTALL.es.md">Español</a></p>

# Handout for an AI agent: install Atalaya OS for your user

You are an AI coding agent (Claude Code, Codex, Cursor, Gemini CLI or similar) helping a person install
**Atalaya OS**, an open-source remote desktop: a **host** runs on each computer, a **viewer** runs on their
phone, tablet or TV. This is a beta: use the downloads on the Releases page when the setup qualifies, and build from source otherwise.
The human-readable version of these steps is [INSTALL.md](INSTALL.md); use it as the reference for commands.

## Rules (read first)

- **Ask before** anything that needs `sudo`/administrator rights, installs system packages, downloads tools
  (Homebrew, Android SDK, winget packages), changes firewall rules, or installs on a phone/TV. Say exactly what
  and why. Let the person type their own passwords; never ask for them in chat.
- **macOS permission prompts** (Screen Recording, Accessibility, Local Network, Developer Mode) must be accepted
  by the person. Tell them what to click; do not try to automate System Settings.
- **Pairing codes** are shown on the computer and typed by the person on the viewer. Never post them anywhere.
- Don't commit or upload anything from the person's machine. Personal settings go in the gitignored files only:
  `apple/Config/Local.xcconfig` and `android-tv/local.properties`.
- Don't open port 47700 to the internet. For remote use, suggest Tailscale ([docs/remote-access.md](docs/remote-access.md)).
- If a step fails, stop and show the person the error and your proposed fix before trying something risky.

## Step 1. Ask the person

1. Which computers should be reachable? (Mac / Linux / Windows; on Linux, which compositor: Hyprland and Sway are
   supported directly; anything else needs adapting.)
2. Which devices will they watch from? (iPhone, iPad, Apple TV, Android phone/tablet/TV.)
3. iPhone/iPad: use the TestFlight link in the README. Is there a Mac with Xcode? (Needed only to build the Apple TV viewer or to build from source.)
4. Do they have an Apple ID / Apple Developer Team ID to sign with? (A free Apple ID works; apps then last 7 days.)

## Step 2. Check prerequisites (read-only)

- macOS: `sw_vers -productVersion` (14+), `xcodebuild -version` (tested with 27.3; older may fail).
- Linux: `echo $XDG_SESSION_TYPE` (wayland), `echo $HYPRLAND_INSTANCE_SIGNATURE $SWAYSOCK` (one non-empty), `nvidia-smi` (optional: without it, software video),
  `python3 --version` (3.10+), `pkg-config --exists libavcodec && echo ok`.
- Android: `java -version` (17+), an Android SDK path, `adb version`.
- Report what's missing and get permission before installing it.

## Step 2b. Prefer the downloads when they fit

If the person's setup is in the "Install directly" column and the [Releases](https://github.com/moy418/atalaya-os/releases)
page has a file for it (Mac DMG, Windows zip, Linux tarball, Android APK), use that instead of building: it is
faster and needs fewer tools. iPhone and iPad: TestFlight (link in the README). Build from source for Apple TV and for anything you adapt.

## Step 3. Get the code

```bash
git clone https://github.com/moy418/atalaya-os.git && cd atalaya-os
scripts/check-vectors.sh          # sanity check: prints "the three copies match"
```

## Step 4. Build and install what they chose

**Mac host and Apple viewers** (on the Mac):

```bash
cd apple
cp Config/Local.xcconfig.example Config/Local.xcconfig   # then set DEVELOPMENT_TEAM and ATALAYA_BUNDLE_PREFIX
(cd Packages/AtalayaKit && swift test)                   # protocol tests, must pass
xcodebuild -project Atalaya.xcodeproj -scheme AtalayaHost -configuration Release -derivedDataPath build build
open build/Build/Products/Release/Atalaya.app            # ask before copying it to /Applications
```

Then tell the person to grant **Screen Recording** and **Accessibility** and to reopen the app.

For an iPhone/iPad or Apple TV, the person connects the device and trusts the Mac; build and install with
`xcodebuild -scheme AtalayaViewer` (or `AtalayaTV`) `-destination 'id=<device id>' -allowProvisioningUpdates build`
and `xcrun devicectl device install app --device <device id> <path to .app>`. Ask before installing.

**Linux host:** `cd host-pc && make test`, then with permission `./install.sh`.
Check with `systemctl --user status atalaya-os-host`.

**Windows host:** with permission, double-click `host-pc\windows\Install Atalaya.cmd` (or `.\windows\install.ps1` in an administrator PowerShell inside `host-pc`).

**Android TV viewer:** `cd android-tv`, write `local.properties` (`sdk.dir=…`), then
`./gradlew :os:testDebugUnitTest :os:assembleRelease`; with permission, `adb install -r os/build/outputs/apk/release/os-release.apk`.

## Step 5. First connection (with the person)

1. Same Wi-Fi. Open the viewer; the computer should appear by itself.
2. The person taps it and types the 6-digit code the computer shows.
3. If it doesn't appear: add it by IP with **Add by address**; check the firewall (TCP 47700, UDP 5353).
   See [docs/troubleshooting.md](docs/troubleshooting.md).

## Step 4b. When the setup isn't the tested one: adapt it

Tested setups are in the README table ("Does my setup qualify for a direct install?"). For anything else, adapt
the code on the person's machine, explain each change before making it, and keep changes small. Useful pointers:

- **Linux, other compositor or desktop (GNOME, KDE, Sway, X11):** capture lives in `host-pc/native/linux/atalaya-helper.c`
  (wlr-screencopy: Hyprland and Sway work directly, mirror-only on Sway; GNOME/KDE need the xdg-desktop-portal
  ScreenCast + PipeWire path, X11 needs x11grab). Hyprland-only features (virtual output `ATALAYA`, per-device
  layouts) are in `host-pc/atalaya_host/backends/linux/hypr.py`, `workspace.py`, `profiles.py`, `omarchy.py`: on other
  desktops, fall back to mirror mode (`"main_mode": "mirror"`, `"workspace_port": 0` in `~/.config/atalaya-os/config.json`).
- **Linux, AMD or Intel GPU:** works as is: without NVENC the helper falls back to software `libx264`
  (`ATALAYA_ENCODER=x264` forces it). For lower CPU use you can add `h264_vaapi` in `open_encoder()`.
- **Linux, other distros:** same dependencies under other package names (Debian/Ubuntu: `build-essential
  pkg-config libwayland-dev libavcodec-dev libavutil-dev libswscale-dev wl-clipboard wtype libnotify-bin
  pipewire-bin libopus0 python3-venv`).
- **Windows:** `host-pc/atalaya_host/backends/windows.py` and `host-pc/windows/install.ps1` (untested).
- **Older Xcode:** fix the compile errors it reports (usually newer SwiftUI APIs) behind `if #available` checks.

Always run the tests after a change (`make -C host-pc test`, `swift test` in `apple/Packages/AtalayaKit`,
`./gradlew :os:testDebugUnitTest` in `android-tv`), and don't change the protocol (`docs/protocolo.md`) unless all
three implementations change together. If the adaptation works, offer the person to send it upstream as a pull
request so others can use it.

## Step 6. Finish

Tell the person what you installed and where, how to start/stop it, how to uninstall (each guide in `docs/` has
an Uninstall section for the hosts), and that it's a beta: bugs go to GitHub issues, security problems to [SECURITY.md](SECURITY.md).
