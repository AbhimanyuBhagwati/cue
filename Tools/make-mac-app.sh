#!/bin/sh
# Makes "Cue for iPhone.app": drop songs on it and they are on the iPhone; one button gives the app seven more days.
#   Tools/make-mac-app.sh            makes ~/Applications/Cue for iPhone.app
#   Tools/make-mac-app.sh FOLDER     makes it in FOLDER instead
# To remove it again, put the app in the Bin. Nothing else is installed.
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WHERE="${1:-$HOME/Applications}"
APP="$WHERE/Cue for iPhone.app"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
NEW="$WORK/new.app"
mkdir -p "$NEW/Contents/MacOS" "$NEW/Contents/Resources" "$WORK/icon.iconset"
xcrun swiftc -O -parse-as-library -target arm64-apple-macos26.0 -o "$NEW/Contents/MacOS/Cue for iPhone" "$ROOT/Tools/MacApp/main.swift"
xcrun swift "$ROOT/Tools/MacApp/icon.swift" "$(ls "$ROOT"/Cue/Assets.xcassets/AppIcon.appiconset/*.png | head -1)" "$WORK/icon.png"
for size in 16 32 128 256 512; do
  sips -z $size $size "$WORK/icon.png" --out "$WORK/icon.iconset/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) "$WORK/icon.png" --out "$WORK/icon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$WORK/icon.iconset" -o "$NEW/Contents/Resources/Cue.icns"
cat > "$NEW/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Cue for iPhone</string>
  <key>CFBundleDisplayName</key><string>Cue for iPhone</string>
  <key>CFBundleIdentifier</key><string>app.cueplayer.mac</string>
  <key>CFBundleExecutable</key><string>Cue for iPhone</string>
  <key>CFBundleIconFile</key><string>Cue</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>CueProject</key><string>$ROOT</string>
  <key>CFBundleDocumentTypes</key><array><dict>
    <key>CFBundleTypeName</key><string>Music</string>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSHandlerRank</key><string>None</string>
    <key>LSItemContentTypes</key><array><string>public.audio</string><string>public.folder</string><string>org.xiph.flac</string></array>
  </dict></array>
</dict>
</plist>
PLIST
codesign --force -s - "$NEW" >/dev/null 2>&1
mkdir -p "$WHERE"
# Only ever its own app is replaced.
if [ -e "$APP" ]; then
  [ "$(plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist" 2>/dev/null)" = app.cueplayer.mac ] || { echo "There is another app at $APP."; exit 1; }
  mv "$APP" "$WORK/old.app"
fi
mv "$NEW" "$APP"
touch "$APP"
echo "Made $APP"
