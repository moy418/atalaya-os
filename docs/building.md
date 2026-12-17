# Building from source

Everything below works from a fresh clone. Personal settings (Team ID, bundle IDs, Android application ID and
signing) live in gitignored files; the repository has none.

## Apple: Mac host, iPhone/iPad viewer, Apple TV viewer

Requirements: macOS 14+ and the current Xcode (tested with Xcode 27.3; older ones may not build). The Xcode project is committed: open `apple/Atalaya.xcodeproj`.

```bash
cd apple
cp Config/Local.xcconfig.example Config/Local.xcconfig   # optional for simulators; needed to sign
```

`Config/Local.xcconfig` sets `DEVELOPMENT_TEAM` (your Apple Team ID) and `ATALAYA_BUNDLE_PREFIX` (a reverse-DNS
prefix you own; targets add `.host`, `.viewer` and `.tv`). After adding or removing source files, regenerate the
project with `python3 tools/generate-xcodeproj.py`.

### Mac host

```bash
xcodebuild -project Atalaya.xcodeproj -scheme AtalayaHost -configuration Release \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
```

To run it with permissions that stick, sign it with your Team (open the project in Xcode and run **AtalayaHost**,
or build without `CODE_SIGNING_ALLOWED=NO` once `Local.xcconfig` is set).

### iPhone, iPad and Apple TV

```bash
# iOS simulator
xcodebuild -project Atalaya.xcodeproj -scheme AtalayaViewer \
  -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build build
# tvOS (compile only)
xcodebuild -project Atalaya.xcodeproj -scheme AtalayaTV \
  -destination 'generic/platform=tvOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
```

### Shared protocol package (AtalayaKit) tests

```bash
cd apple/Packages/AtalayaKit && swift test
```

### Release (maintainers)

- Mac host: archive **AtalayaHost** signed with a *Developer ID Application* certificate, notarize with
  `xcrun notarytool submit … --wait`, staple, and package a DMG (e.g. `hdiutil create`).
- iOS and tvOS: archive and upload to App Store Connect, then a TestFlight external group with a public link.

## Android TV

Requirements: JDK 17 or 21, Android SDK (platform 36, build-tools 35). Android Studio installs both.

```bash
cd android-tv
cp local.properties.example local.properties   # set sdk.dir, and your applicationId if you publish
./gradlew :os:testDebugUnitTest :os:assembleRelease
# -> os/build/outputs/apk/release/os-release.apk
```

Without signing settings, the release APK is signed with the debug key (fine for trying it, not for publishing).
For a published APK set `atalaya.signing.*` in `local.properties` (or the `ATALAYA_SIGNING_*` environment variables).

## Linux / Windows host

```bash
cd host-pc
make test        # Python venv + tests (no native helper needed)
make check       # tests + pyflakes + mypy
make             # also builds the native Linux helper (see install-linux.md for dependencies)
```

## Protocol test vectors

The three implementations (Python, Java, Swift) check the same fixed vectors. Source of truth:
`host-pc/tests/vectores/protocolo-v1.json`.

```bash
scripts/check-vectors.sh        # the three copies must be identical
# after an intentional protocol change:
host-pc/.venv/bin/python host-pc/tools/generar-vectores.py && scripts/sync-vectors.sh
```

## Microphone driver (Mac, GPL-3.0)

```bash
cd mic-mac && ./build.sh && ./install.sh
```
