#!/bin/zsh
# Builds the Mac host as a DMG in dist/. Signs with Developer ID and notarizes when the signing secrets are set
# (see .github/workflows/release.yml); otherwise ad-hoc (macOS then asks the user to allow it on first open).
set -euo pipefail
setopt null_glob
cd "${0:A:h}/.."
VERSION=${1:?version}
PREFIX=${ATALAYA_BUNDLE_PREFIX:-io.github.atalaya-os}
B=build/release-mac
rm -rf $B dist/Atalaya-Mac-*.dmg; mkdir -p dist
SIGN=(CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=)
if [[ -n "${P12:-}" && -n "${TEAM_ID:-}" ]]; then
  KC=$RUNNER_TEMP/build.keychain; KCP=$(uuidgen)
  security create-keychain -p "$KCP" "$KC"; security set-keychain-settings -lut 3600 "$KC"; security unlock-keychain -p "$KCP" "$KC"
  echo "$P12" | base64 -d > "$RUNNER_TEMP/cert.p12"
  security import "$RUNNER_TEMP/cert.p12" -k "$KC" -P "$P12_PASSWORD" -T /usr/bin/codesign
  security set-key-partition-list -S apple-tool:,apple: -s -k "$KCP" "$KC" >/dev/null
  security list-keychains -d user -s "$KC" $(security list-keychains -d user | tr -d '"')
  SIGN=(CODE_SIGN_IDENTITY="Developer ID Application" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="$TEAM_ID"
        OTHER_CODE_SIGN_FLAGS=--timestamp)
fi
xcodebuild -project apple/Atalaya.xcodeproj -scheme AtalayaHost -configuration Release -derivedDataPath $B \
  ATALAYA_BUNDLE_PREFIX="$PREFIX" MARKETING_VERSION="${VERSION%%-*}" "${SIGN[@]}" build -quiet
APP=$B/Build/Products/Release/Atalaya.app
mkdir -p $B/dmg && cp -R "$APP" $B/dmg/ && ln -s /Applications $B/dmg/Applications
DMG=dist/Atalaya-Mac-$VERSION.dmg
hdiutil create -volname "Atalaya OS" -srcfolder $B/dmg -ov -format UDZO "$DMG" >/dev/null
if [[ -n "${P12:-}" && -n "${API_KEY_ID:-}" ]]; then
  codesign --sign "Developer ID Application" --timestamp "$DMG"
  echo "$API_KEY_P8" | base64 -d > "$RUNNER_TEMP/key.p8"
  xcrun notarytool submit "$DMG" --key "$RUNNER_TEMP/key.p8" --key-id "$API_KEY_ID" --issuer "$API_ISSUER" --wait
  xcrun stapler staple "$DMG"
  echo "Signed and notarized: $DMG"
else
  echo "Ad-hoc signed (not notarized): $DMG"
fi
