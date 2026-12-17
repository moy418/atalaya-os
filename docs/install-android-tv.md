# Atalaya viewer for Android TV and Google TV

**Requirements:** Android TV / Google TV with Android 6.0 or later (also runs on Fire TV).

## Install the APK

1. Build the APK ([INSTALL.md](../INSTALL.md#6-viewer-on-android-tv--google-tv)); a signed APK on the Releases page is coming.
2. Install it with one of these:
   - **From a computer with adb:** turn on *Developer options → USB/Network debugging* on the TV, then
     `adb connect <tv-ip>:5555` and `adb install -r atalaya-android-tv-<version>.apk`.
   - **On the TV:** use a file manager or "Send files to TV", and allow installing unknown apps for it.

## Connect

1. Install and open a host on your computer.
2. Open **Atalaya OS** from the TV's apps. Computers on the same network appear by themselves (Bonjour).
3. Or choose **Agregar por IP** and type an address with the number pad (`ip` or `ip:port`).
4. Select a computer and type the **6-digit code** it shows.

## Remote

Move the pointer with the D-pad, OK = click. Hold Back or press Menu for options (keyboard, quick keys,
scroll and drag modes, quality, sound, apps). A USB/Bluetooth keyboard and mouse also work.

## Build it yourself

See [building.md](building.md#android-tv).
