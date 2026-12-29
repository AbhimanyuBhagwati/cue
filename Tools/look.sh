#!/bin/sh
# One picture of a screen: Tools/look.sh DEVICE light|dark NAME DEMO   (into build/looks). The app must be installed already.
cd "$(dirname "$0")/.." || exit 1
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
mkdir -p build/looks
xcrun simctl ui "$1" appearance "$2"
xcrun simctl launch --terminate-running-process "$1" app.cueplayer.Cue -silent YES -demo "$4" >/dev/null || exit 1
sleep "${5:-3.2}"
xcrun simctl io "$1" screenshot "build/looks/$3.png" >/dev/null 2>&1
