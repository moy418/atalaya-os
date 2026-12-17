#!/bin/zsh
# Captures the README screenshots from the simulators (demo mode: no computer, no network needed).
# Usage (on a Mac with Xcode): scripts/capture-demo-screens.sh [iphone-sim-id] [ipad-sim-id]
# Writes docs/assets/demo-iphone.png, demo-ipad.png, list-iphone.png.
set -e
cd "${0:A:h}/.."
B=/tmp/atalaya-demo-build
IPHONE=${1:-$(xcrun simctl list devices available | grep -m1 -E '^\s+iPhone' | grep -oE '[0-9A-F-]{36}')}
IPAD=${2:-$(xcrun simctl list devices available | grep -m1 -E '^\s+iPad' | grep -oE '[0-9A-F-]{36}')}
xcodebuild -project apple/Atalaya.xcodeproj -scheme AtalayaViewer -destination "generic/platform=iOS Simulator" \
  -derivedDataPath $B CODE_SIGNING_ALLOWED=NO build -quiet
APP=$B/Build/Products/Debug-iphonesimulator/Atalaya.app
BID=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Info.plist")
shot() {  # device, name, extra launch args...
  local dev=$1 name=$2; shift 2
  xcrun simctl boot "$dev" 2>/dev/null || true
  xcrun simctl bootstatus "$dev" -b >/dev/null
  xcrun simctl status_bar "$dev" override --time 9:41 --batteryState charged --batteryLevel 100 2>/dev/null || true
  xcrun simctl install "$dev" "$APP"
  xcrun simctl terminate "$dev" "$BID" 2>/dev/null || true
  xcrun simctl launch "$dev" "$BID" "$@" >/dev/null
  sleep 4
  xcrun simctl io "$dev" screenshot "docs/assets/$name.png" >/dev/null
  echo "docs/assets/$name.png"
}
mkdir -p docs/assets
shot "$IPHONE" list-iphone
shot "$IPHONE" demo-iphone -AtalayaDemo
[[ -n "$IPAD" ]] && shot "$IPAD" demo-ipad -AtalayaDemo
echo "Done."
