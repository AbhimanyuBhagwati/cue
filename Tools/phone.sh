#!/bin/sh
# Puts the app on the connected iPhone, and music into it.
# Needs, once: an Apple account in Xcode (Settings > Accounts) and Developer Mode on the iPhone
# (Settings > Privacy & Security). With a free Apple account the app opens for seven days.
#   Tools/phone.sh                    build, install, start
#   Tools/phone.sh install            build and install only
#   Tools/phone.sh renew              the same with a new signature, which gives seven new days; the music stays
#   Tools/phone.sh send FILE ...      copy songs and folders into the app; what is there already is left out
#   Tools/phone.sh list               what lies in the app's folder
# CUE_TEAM=XXXXXXXXXX picks a signing team when Xcode knows several.
CALLED="$PWD"
cd "$(dirname "$0")/.." || exit 1
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
BUNDLE=app.cueplayer.Cue
PROFILES="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' EXIT

xcrun devicectl list devices --timeout 15 --json-output "$TMP/devices.json" >/dev/null 2>&1
PHONE=$(/usr/bin/python3 -I - "$TMP/devices.json" <<'PY'
import json, sys
try: devices = json.load(open(sys.argv[1]))["result"]["devices"]
except Exception: devices = []
for d in devices:
    hw, conn, dev = (d.get(k, {}) for k in ("hardwareProperties", "connectionProperties", "deviceProperties"))
    if hw.get("deviceType") == "iPhone" and hw.get("reality") == "physical" \
       and conn.get("pairingState") == "paired" and conn.get("tunnelState") != "unavailable":
        print(d["identifier"], hw["udid"], dev.get("developerModeStatus", "unknown"))
        break
PY
)
read -r ID UDID MODE <<EOF
$PHONE
EOF
TEAM=${CUE_TEAM:-$(defaults read com.apple.dt.Xcode IDEProvisioningTeamByIdentifier 2>/dev/null |
  sed -nE 's/.*teamID = "?([A-Z0-9]{10})"?;.*/\1/p' | head -1)}

ready=yes
[ -n "$ID" ] || { echo "MISSING: no iPhone found. Plug it in, unlock it and tap Trust."; ready=no; }
[ -z "$ID" ] || [ "$MODE" = enabled ] || { echo "MISSING: Developer Mode is $MODE on the iPhone (Settings > Privacy & Security > Developer Mode)."; ready=no; }
[ -n "$TEAM" ] || { echo "MISSING: no signing team. Sign in under Xcode > Settings > Accounts."; ready=no; }
[ $ready = yes ] || exit 1

case "$1" in
send)
  shift
  n=$#
  while [ $n -gt 0 ]; do   # names are meant from where the command was typed
    case "$1" in --count|/*) set -- "$@" "$1" ;; *) set -- "$@" "$CALLED/$1" ;; esac
    shift; n=$((n - 1))
  done
  /usr/bin/python3 -I Tools/send.py "$ID" "$BUNDLE" "$@"
  exit $? ;;
list)
  xcrun devicectl device info files --device "$ID" --domain-type appDataContainer --domain-identifier "$BUNDLE" --subdirectory Documents --timeout 60 2>&1 | tail -n +3
  exit 0 ;;
renew)
  # Xcode uses the old signature until its last hour. Without it, it asks Apple for a new one.
  for p in "$PROFILES"/*.mobileprovision; do
    [ "$(security cms -D -i "$p" 2>/dev/null | plutil -extract Entitlements.application-identifier raw - 2>/dev/null)" = "$TEAM.$BUNDLE" ] || continue
    mkdir -p "$TMP/old" && mv "$p" "$TMP/old/"
  done ;;
esac

echo "Building..."
xcodebuild -project Cue.xcodeproj -scheme Cue -configuration Release \
  -destination "id=$UDID" -derivedDataPath build/phone -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
  DEVELOPMENT_TEAM="$TEAM" CODE_SIGN_IDENTITY="Apple Development" build > "$TMP/build.log" 2>&1 || {
  grep -E "error|BUILD" "$TMP/build.log" | sort -u
  [ ! -d "$TMP/old" ] || mv "$TMP/old/"* "$PROFILES/"
  exit 1; }
APP=build/phone/Build/Products/Release-iphoneos/Cue.app
echo "Installing..."
xcrun devicectl device install app --device "$ID" "$APP" > "$TMP/install.log" 2>&1 || { grep -iE "error|reason" "$TMP/install.log" | head -5; exit 1; }
UNTIL=$(security cms -D -i "$APP/embedded.mobileprovision" 2>/dev/null | plutil -extract ExpirationDate raw - 2>/dev/null)
echo "$UNTIL" > build/until      # the Mac app shows it
echo "Installed. It opens until $UNTIL (UTC)."
[ "$1" = install ] || [ "$1" = renew ] && exit 0
echo "Starting..."
xcrun devicectl device process launch --terminate-existing --device "$ID" "$BUNDLE" "$@" > "$TMP/launch.log" 2>&1 || {
  grep -iE "error|reason|denied|trust|locked" "$TMP/launch.log" | head -8
  echo "It is installed but would not start. Unlock the iPhone. If it says the developer is not trusted, allow it in Settings > General > VPN & Device Management."; exit 1; }
echo "Started."
