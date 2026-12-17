#!/bin/zsh
# Installs the "Atalaya Microphone" driver on this Mac. Asks for your password (copies to /Library and restarts audio).
set -e
D="${0:A:h}/build/Build/Products/Release/AtalayaMic.driver"
[[ -d "$D" ]] || { echo "Build it first: ${0:A:h}/build.sh"; exit 1; }
sudo rm -rf /Library/Audio/Plug-Ins/HAL/AtalayaMic.driver
sudo cp -R "$D" /Library/Audio/Plug-Ins/HAL/
sudo killall coreaudiod
sleep 3
system_profiler SPAudioDataType | grep -A3 "Atalaya" || echo "Not there yet: wait a few seconds and check System Settings > Sound > Input."
