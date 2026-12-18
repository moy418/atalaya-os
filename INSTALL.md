<p><b>English</b> · <a href="INSTALL.es.md">Español</a></p>

# Install Atalaya OS by hand (beta)

Two ways, both by hand:

- **Downloads** (quickest): get the files from the [Releases](../../releases) page. What each one needs:

  | File | Install |
  |---|---|
  | `Atalaya-Mac-<version>.dmg` (Mac host) | Open it, drag **Atalaya** to Applications, open it. If macOS says it can't check the app: System Settings → Privacy & Security → **Open Anyway**. Then allow Screen Recording and Accessibility (step 1.4 below). |
  | `Atalaya-Windows-<version>.zip` (Windows host, untested) | Unzip, double-click **Install Atalaya.cmd**, accept the administrator prompt. |
  | `Atalaya-Linux-<version>.tar.gz` (Linux host) | Extract it somewhere permanent (e.g. `~/atalaya-os`: the service runs from there) and run `./install.sh`. It checks your system first. |
  | `Atalaya-Android-<version>.apk` | Phones and tablets: open it on the device and allow the install. TVs: see [step 6](#6-viewer-on-android-tv--google-tv). |
  | `Atalaya-Viewer-Windows-<version>.exe`, `-Linux-…tar.gz`, `-Mac-…zip` | Desktop viewer: see [viewer-desktop/README.md](viewer-desktop/README.md). |
  | iPhone, iPad | TestFlight public beta: https://testflight.apple.com/join/Z4QnVpJd (or build from source, step 4). Apple TV: build from source (step 5). |

- **From source** (everything below): about 30–60 minutes the first time.

Want an AI agent to do it for you? Give it [AGENT-INSTALL.md](AGENT-INSTALL.md).

## Does my setup qualify for a direct install?

If everything you use is in the **"Install directly"** column, follow this guide as written.
If something is in the **"Use an AI agent"** column, give [AGENT-INSTALL.md](AGENT-INSTALL.md) to a coding agent
(Claude Code, Codex, Cursor…): it will check your system and adapt what's needed before installing.

| | Install directly (tested) | Use an AI agent to adapt |
|---|---|---|
| Mac host | macOS 14+ with the current Xcode (tested with 27.3) | older Xcode versions |
| Linux host | Hyprland (full: virtual screens) or Sway (mirror), any GPU: NVENC on NVIDIA, otherwise software x264. Tested on Omarchy/Arch (Hyprland) and in an Ubuntu 24.04 VM (Sway) | GNOME, KDE, X11, other compositors |
| Windows host | — (written but untested) | Windows 10/11 |
| iPhone / iPad | iOS 17+: [TestFlight](https://testflight.apple.com/join/Z4QnVpJd), or built from a Mac with Xcode | — |
| Apple TV | tvOS 17+, built from a Mac with Xcode | — |
| Android TV, phone, tablet | Android 6+: the APK from Releases (phones/tablets: new touch controls) | Fire TV |

You need two pieces:

- a **host** on each computer you want to reach (Mac, Linux or Windows);
- a **viewer** on each device you want to use (iPhone/iPad, Apple TV, Android phone, tablet or TV).

Start with one host and one viewer. The quickest first test is **Mac host + iPhone or iPad viewer**.

## 0. Get the code

```bash
git clone https://github.com/moy418/atalaya-os.git
cd atalaya-os
```

## 1. Host on a Mac (macOS 14+)

Needs: the current Xcode (developed and tested with Xcode 27.3; older versions may not build) (free, Mac App Store) and an Apple ID added in Xcode → Settings → Accounts
(a free Apple ID works).

1. Open `apple/Atalaya.xcodeproj` in Xcode.
2. Optional but recommended, so the permissions stick between builds:
   `cp apple/Config/Local.xcconfig.example apple/Config/Local.xcconfig`, then edit it: set `DEVELOPMENT_TEAM` to your
   Team ID (Xcode → Settings → Accounts → your team) and `ATALAYA_BUNDLE_PREFIX` to something of yours, like
   `com.yourname.atalaya`.
3. In the toolbar pick the scheme **AtalayaHost** and the destination **My Mac**, then press **Run** (⌘R).
4. An eye icon appears in the menu bar. macOS asks for **Screen Recording** and **Accessibility**: allow both in
   System Settings → Privacy & Security, then quit Atalaya from its menu and run it again.
5. To keep it: Product → Archive is for maintainers; for yourself, copy the built app from Xcode (Product → Show
   Build Folder in Finder → `Products/Debug/Atalaya.app`) to `/Applications`.

Details and the optional microphone driver: [docs/install-mac.md](docs/install-mac.md).

## 2. Host on Linux (Hyprland or Sway)

```bash
# Arch / Omarchy
sudo pacman -S --needed base-devel python wayland ffmpeg wl-clipboard wtype libnotify pipewire opus
# Ubuntu / Debian
sudo apt install build-essential pkg-config libwayland-dev libavcodec-dev libavutil-dev libswscale-dev \
  wl-clipboard wtype libnotify-bin pipewire-bin libopus0 python3-venv
cd host-pc
./install.sh    # checks your system, builds and installs the user service "atalaya-os-host"
```

Your user needs write access to `/dev/uinput` (for example the `input` group). Details:
[docs/install-linux.md](docs/install-linux.md).

## 3. Host on Windows 10/11 (untested)

Double-click `host-pc\windows\Install Atalaya.cmd` and accept the administrator prompt. It installs Python and
FFmpeg with winget if missing, starts the host when you sign in, and opens the firewall only to your local network and
Tailscale. Details: [docs/install-windows.md](docs/install-windows.md).

## 4. Viewer on iPhone or iPad (iOS 17+)

1. In Xcode, open `apple/Atalaya.xcodeproj` (same project as the Mac host).
2. Plug in the iPhone/iPad (or pick it over Wi-Fi), and turn on **Developer Mode** on it if asked
   (Settings → Privacy & Security → Developer Mode).
3. Pick the scheme **AtalayaViewer** and your device, then **Run**. With a free Apple ID the app works for 7 days;
   run it again from Xcode to renew.
4. No device at hand? Pick an iPhone simulator instead and tap **Try the demo**.

## 5. Viewer on Apple TV (tvOS 17+)

Pair the Apple TV with Xcode (Window → Devices and Simulators; on the TV: Settings → Remotes and Devices →
Remote App and Devices). Pick the scheme **AtalayaTV** and the Apple TV, then **Run**.

## 6. Viewer on Android TV / Google TV

Needs: JDK 17+ and the Android SDK (Android Studio installs both).

```bash
cd android-tv
cp local.properties.example local.properties   # set sdk.dir=/path/to/Android/sdk
./gradlew :os:assembleRelease                  # → os/build/outputs/apk/release/os-release.apk
adb connect <tv-ip>:5555                       # TV: Developer options → Network debugging
adb install -r os/build/outputs/apk/release/os-release.apk
```

## 7. Connect

1. Keep the computer and the device on the same Wi-Fi. Open the viewer: the computer appears by itself.
2. Tap it and type the **6-digit code** the computer shows.
3. Away from home: [docs/remote-access.md](docs/remote-access.md) (Tailscale).

Something off? [docs/troubleshooting.md](docs/troubleshooting.md). Please [report it](CONTRIBUTING.md#reporting-bugs).
