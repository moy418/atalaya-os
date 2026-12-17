#!/bin/sh
# Fails if the three copies of the protocol test vectors differ.
set -e
cd "$(dirname "$0")/.."
a=host-pc/tests/vectores/protocolo-v1.json
for b in android-tv/os/src/test/resources/protocolo-v1.json apple/Packages/AtalayaKit/Tests/AtalayaKitTests/Resources/protocolo-v1.json; do
  cmp -s "$a" "$b" || { echo "Different: $b (run scripts/sync-vectors.sh)"; exit 1; }
done
echo "Protocol vectors: the three copies match."
