#!/bin/sh
# Checks the queue, the joins between songs, the equalizer and the reading of tags on the Mac, without a phone.
#   Tests/run.sh            every part, side by side
#   Tests/run.sh Joins      one part
#   CUE_REAL=FOLDER Tests/run.sh Files      also shows what is read from the music in a folder
cd "$(dirname "$0")/.." || exit 1
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
xcrun clang -O2 -Wall -target arm64-apple-macos26.0 -c Cue/Audio/Sound.c -o "$WORK/sound.o" &&
xcrun swiftc -O -target arm64-apple-macos26.0 -import-objc-header Cue/Audio/Cue-Bridging-Header.h Tests/*.swift \
  Cue/Audio/Reel.swift Cue/Audio/Stream.swift Cue/Audio/Tone.swift Cue/Audio/PlayQueue.swift Cue/Audio/Graph.swift Cue/Library/Tags.swift Cue/Library/Covers.swift Cue/Library/Song.swift \
  Cue/Library/Palette.swift "$WORK/sound.o" -o "$WORK/check" || exit 1
PARTS=${1:-$(sed -nE 's/^if section\("([A-Za-z-]+).*/\1/p' Tests/main.swift)}
for p in $PARTS; do
  mkdir "$WORK/$p"
  ( "$WORK/check" "$WORK/$p" "$p" > "$WORK/$p.txt" 2>&1; echo $? > "$WORK/$p.code" ) &
done
wait
bad=0
for p in $PARTS; do head -40 "$WORK/$p.txt"; [ "$(cat "$WORK/$p.code")" = 0 ] || bad=1; done
[ $bad = 0 ] && echo "All parts passed." || echo "SOMETHING FAILED."
exit $bad
