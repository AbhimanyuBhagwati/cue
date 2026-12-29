#!/bin/sh
# Builds the app for the simulator and says only what is wrong.
cd "$(dirname "$0")/.." || exit 1
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
mkdir -p build
xcodebuild -project Cue.xcodeproj -scheme Cue -configuration Debug -destination "generic/platform=iOS Simulator" \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO "${1:-build}" > build/log.txt 2>&1
code=$?
grep -E "^/.*(error|warning):" build/log.txt | sort -u | sed "s|$PWD/||"
[ $code = 0 ] && echo "Built." || { grep -E "^(error|ld|Undefined|clang)|BUILD FAILED" build/log.txt | head; exit 1; }
