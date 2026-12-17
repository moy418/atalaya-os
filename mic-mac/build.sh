#!/bin/zsh
# Atalaya microphone driver for macOS: BlackHole (GPL-3.0, github.com/ExistentialAudio/BlackHole) built under
# another name and configuration. Two devices share one buffer:
#   - "Atalaya Microphone": input only, visible (Zoom, FaceTime, etc. can pick it).
#   - "Atalaya (viewer voice)": output only, hidden; the Atalaya Mac host plays the viewer's voice into it.
#
# Usage:  ./build.sh            (Team ID from ATALAYA_TEAM_ID or ../apple/Config/Local.xcconfig; empty = ad-hoc)
# Needs: Xcode, git. Downloads BlackHole v0.7.3 the first time (asks nothing else).
set -e
here="${0:A:h}"
cd "$here"
tag="v0.7.3"
if [[ ! -d blackhole ]]; then
  git clone --depth 1 --branch "$tag" https://github.com/ExistentialAudio/BlackHole.git blackhole
  (cd blackhole && git apply ../patches/blackhole-uuid.patch)
fi
team="${ATALAYA_TEAM_ID:-}"
if [[ -z "$team" && -f ../apple/Config/Local.xcconfig ]]; then
  team=$(sed -n 's/^DEVELOPMENT_TEAM *= *//p' ../apple/Config/Local.xcconfig | tr -d ' ')
fi
prefix="${ATALAYA_BUNDLE_PREFIX:-}"
if [[ -z "$prefix" && -f ../apple/Config/Local.xcconfig ]]; then
  prefix=$(sed -n 's/^ATALAYA_BUNDLE_PREFIX *= *//p' ../apple/Config/Local.xcconfig | tr -d ' ')
fi
bundle="${prefix:-io.github.atalaya-os.dev}.mic"
cd blackhole
xcodebuild -project BlackHole.xcodeproj -scheme BlackHole -configuration Release -derivedDataPath ../build \
  DEVELOPMENT_TEAM="$team" PRODUCT_BUNDLE_IDENTIFIER=$bundle PRODUCT_NAME=AtalayaMic \
  GCC_PREPROCESSOR_DEFINITIONS='$GCC_PREPROCESSOR_DEFINITIONS
  kDriver_Name=\"Atalaya\"
  kPlugIn_BundleID=\"'$bundle'\"
  kHas_Driver_Name_Format=false
  kDevice_Name=\"Atalaya\ Microphone\"
  kDevice_HasInput=true kDevice_HasOutput=false kDevice_IsHidden=false
  kDevice2_Name=\"Atalaya\ \(viewer\ voice\)\"
  kDevice2_HasInput=false kDevice2_HasOutput=true kDevice2_IsHidden=true
  kManufacturer_Name=\"Atalaya\"
  kNumber_Of_Channels=1' build 2>&1 | grep -E "error|BUILD" | tail -5
ls -d ../build/Build/Products/Release/*.driver
