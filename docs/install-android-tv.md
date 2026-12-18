# Atalaya viewer for Android (phones, tablets and TVs)

**Requirements:** Android 6.0 or later — a phone, a tablet, or an Android TV / Google TV (Fire TV may work but is untested).

## On a phone or tablet

1. On the phone, open the [Releases](https://github.com/moy418/atalaya-os/releases) page and download `Atalaya-Android-<version>.apk`.
2. Open the downloaded file and allow your browser to install unknown apps when Android asks. If Play Protect warns
   that the app is from an unknown developer, choose **Install anyway** (the beta isn't on the Play Store yet).
3. Open **Atalaya**, pick your computer (same Wi-Fi) and type the 6-digit code it shows.

The app runs in landscape. On a touchscreen the whole screen works like a laptop trackpad:

| Gesture | What it does |
|---|---|
| Move one finger | Moves the pointer |
| Tap | Click |
| Two-finger tap | Right-click |
| Move two fingers | Scroll |
| Touch and hold, then move | Drag |
| Three-finger tap, or the ⋯ button | Options (keyboard, apps, quality, leave) |

**Tip:** a Bluetooth or USB keyboard and mouse make it feel like sitting at the computer, on phones, tablets and TVs alike.

**Updating:** beta builds aren't signed with a permanent key yet, so to install a newer APK, uninstall the old one first
(you'll pair again with the 6-digit code).

Phone and tablet support is new in this beta: please [report](../CONTRIBUTING.md#reporting-bugs) anything odd, with your phone model.

## On a TV

1. Download `Atalaya-Android-<version>.apk` from the [Releases](https://github.com/moy418/atalaya-os/releases) page, or build it ([INSTALL.md](../INSTALL.md#6-viewer-on-android-tv--google-tv)).
2. Install it with one of these:
   - **From a computer with adb:** turn on *Developer options → USB/Network debugging* on the TV, then
     `adb connect <tv-ip>:5555` and `adb install -r Atalaya-Android-<version>.apk`.
   - **On the TV:** use a file manager or "Send files to TV", and allow installing unknown apps for it.

## Connect

1. Install and open a host on your computer.
2. Open **Atalaya OS** from the TV's apps. Computers on the same network appear by themselves (Bonjour).
3. Or choose **Agregar por IP** (the Android app's screens are in Spanish for now) and type an address with the number pad
   (`ip` or `ip:port`). Away from home, use the computer's Tailscale IP (`100.x.y.z`): names don't work here.
4. Select a computer and type the **6-digit code** it shows.

## Remote

Move the pointer with the D-pad, OK = click. Hold Back or press Menu for options (keyboard, quick keys,
scroll and drag modes, quality, sound, apps). A USB/Bluetooth keyboard and mouse also work.

## Build it yourself

See [building.md](building.md#android-tv).
