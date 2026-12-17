#!/bin/sh
# Copies the shared protocol vectors (source of truth: host-pc/tests/vectores/protocolo-v1.json) to Android and Swift.
set -e
cd "$(dirname "$0")/.."
src=host-pc/tests/vectores/protocolo-v1.json
cp "$src" android-tv/os/src/test/resources/protocolo-v1.json
cp "$src" apple/Packages/AtalayaKit/Tests/AtalayaKitTests/Resources/protocolo-v1.json
echo "Vectors copied. Now run the tests in all three: see docs/building.md."
