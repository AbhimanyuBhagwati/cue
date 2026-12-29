#!/bin/sh
# Uses the app in the simulator the way a person would, on two iPhones at the same time.
#   Tools/test.sh                      every flow on the newest and the oldest iOS the app runs on
#   Tools/test.sh testAddMoveRemoveClear     one of them
# The pictures the tests take lie in build/test/PLACE/pictures afterwards.
cd "$(dirname "$0")/.." || exit 1
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
if [ -n "$CUE_DEVICES" ]; then DEVICES="$CUE_DEVICES"; else DEVICES="iPhone 18 Pro,OS=27.3|iPhone 17 Pro,OS=26.0.1"; fi
ONLY=""
for name in "$@"; do
  group=$(awk -v want="func $name(" '/^final class/ { c = $3; sub(/:.*/, "", c) } index($0, want) { print c; exit }' CueUITests/*.swift)
  [ -n "$group" ] || { echo "There is no flow called $name."; exit 2; }
  ONLY="$ONLY -only-testing:CueUITests/$group/$name"
done
mkdir -p build/test
[ -d build/music ] || Tools/make-music.sh build/music > /dev/null
xcodebuild -project Cue.xcodeproj -scheme Cue -destination "generic/platform=iOS Simulator" -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO build-for-testing > build/test/build.log 2>&1 || { grep -E "error" build/test/build.log | sort -u; exit 1; }
RUN=$(ls -t build/Build/Products/*.xctestrun | head -1)
echo "$DEVICES" | tr '|' '\n' > build/test/devices
# The invented songs, fresh for every run.
while read -r device; do
  id=$(xcrun simctl list devices available -j | /usr/bin/python3 -I -c '
import json, sys
name, _, version = sys.argv[1].partition(",OS=")
for system, devices in json.load(sys.stdin)["devices"].items():
    for d in devices:
        if d["name"] == name and system.split("iOS-")[-1].replace("-", ".") in (version, version.rsplit(".", 1)[0]): print(d["udid"]); sys.exit()' "$device")
  [ -n "$id" ] || { echo "There is no $device here."; exit 2; }
  (
    xcrun simctl boot "$id" 2>/dev/null; xcrun simctl bootstatus "$id" >/dev/null 2>&1
    xcrun simctl ui "$id" appearance light
    xcrun simctl install "$id" build/Build/Products/Debug-iphonesimulator/Cue.app
    rsync -a build/music/ "$(xcrun simctl get_app_container "$id" app.cueplayer.Cue data)/Documents/"
    xcrun simctl shutdown "$id"
  ) </dev/null &
done < build/test/devices
wait
failed=0; pids=""
while read -r device; do
  place="build/test/$(echo "$device" | tr -cd 'A-Za-z0-9')"
  rm -rf "$place"; mkdir -p "$place"
  (
    # shellcheck disable=SC2086
    xcodebuild test-without-building -xctestrun "$RUN" -destination "platform=iOS Simulator,name=$device" -resultBundlePath "$place/result.xcresult" \
      -parallel-testing-enabled YES -parallel-testing-worker-count "${CUE_WORKERS:-2}" $ONLY > "$place/log.txt" 2>&1
    code=$?
    xcrun xcresulttool export attachments --path "$place/result.xcresult" --output-path "$place/raw" > /dev/null 2>&1
    /usr/bin/python3 -I - "$place" <<'PY'
import json, os, shutil, sys
place = sys.argv[1]
os.makedirs(place + "/pictures", exist_ok=True)
try: tests = json.load(open(place + "/raw/manifest.json"))
except Exception: tests = []
for t in tests:
    for a in t.get("attachments", []):
        name = a["suggestedHumanReadableName"].rsplit("_", 2)[0]
        if a["exportedFileName"].endswith(".png"):
            shutil.copy(f'{place}/raw/{a["exportedFileName"]}', f'{place}/pictures/{t["testIdentifier"].split("/")[-1].strip("()")} {name}.png')
        elif a["exportedFileName"].endswith(".txt"):
            open(f"{place}/said.txt", "a").write(open(f'{place}/raw/{a["exportedFileName"]}').read() + "\n")
PY
    rm -rf "$place/raw"
    exit $code
  ) &
  pids="$pids $!"
done < build/test/devices
for p in $pids; do wait "$p" || failed=1; done
while read -r device; do
  place="build/test/$(echo "$device" | tr -cd 'A-Za-z0-9')"
  echo "== $device"
  xcrun xcresulttool get test-results tests --path "$place/result.xcresult" 2>/dev/null | /usr/bin/python3 -I -c '
import json, sys
def walk(n, name=None):
    if n.get("nodeType") == "Test Case":
        print("  %-7s %s  %s" % (n.get("result", "?"), n["name"], n.get("duration", "")))
        def why(c):
            if c.get("nodeType") == "Failure Message": print("          " + " ".join(c["name"].split())[:200])
            for k in c.get("children", []): why(k)
        why(n)
    else:
        for c in n.get("children", []): walk(c)
try:
    for n in json.load(sys.stdin)["testNodes"]: walk(n)
except Exception as e: print("  no result:", e)'
  grep -h "^AUDIT" "$place/said.txt" 2>/dev/null | sort | uniq -c | cut -c1-220
done < build/test/devices
exit $failed
