#!/bin/sh
# Puts the app on a simulator with a small library of invented songs and starts it. What follows is passed to the app.
#   Tools/simulator.sh                              an iPhone 18 Pro
#   CUE_DEVICE="iPhone 17 Pro" Tools/simulator.sh -silent YES -demo play,open,sound
#   CUE_EMPTY=1 Tools/simulator.sh                  without music
cd "$(dirname "$0")/.." || exit 1
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
D="${CUE_DEVICE:-iPhone 18 Pro}"
[ -d build/music ] || Tools/make-music.sh build/music >/dev/null
xcrun simctl boot "$D" 2>/dev/null; xcrun simctl bootstatus "$D" >/dev/null
xcrun simctl terminate "$D" app.cueplayer.Cue 2>/dev/null
xcrun simctl install "$D" build/Build/Products/Debug-iphonesimulator/Cue.app || exit 1
HOME_OF=$(xcrun simctl get_app_container "$D" app.cueplayer.Cue data)
if [ -z "$CUE_EMPTY" ]; then rsync -a build/music/ "$HOME_OF/Documents/"; else rm -rf "$HOME_OF/Documents/"* "$HOME_OF/Library/Application Support/Cue"; fi
xcrun simctl launch "$D" app.cueplayer.Cue "$@"
