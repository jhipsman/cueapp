#!/usr/bin/env bash
# The nightly polish walk of the Apple TV app, on a macOS runner (from
# .github/workflows/polish.yml): builds the app and its walk-through
# (tools/polish/appletv, an Xcode project XcodeGen makes) for the Apple TV
# simulator, starts the stand-in server (tools/appletv/fake_cue.py), records
# the simulator's screen the whole time the walk runs, then photographs the
# screens the walk can't reach (Up Next needs an episode playing) and pulls
# out any crash report.
#
#   tools/polish/appletv-walk.sh <out-dir>
#
# Writes the same files as the Fire TV walk, so sheets.mjs treats both alike:
# steps.txt, rec/starts.txt + rec/part-01.mp4, cue-shots/*.png,
# walkthrough-status.txt (0 passed, 1 the walk failed, 2 it didn't build),
# crashes.txt (only if any), plus build.log, walk.log and server.log.
set -u
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
mkdir -p "$1"
out=$(cd "$1" && pwd)
mkdir -p "$out/rec" "$out/cue-shots"
port=8899
server="http://127.0.0.1:$port"
dd=$(mktemp -d)
now() { python3 -c 'import time; print("%.3f" % time.time())'; }
finish() { echo "$1" > "$out/walkthrough-status.txt"; kill "$fake" 2>/dev/null; exit 0; }

python3 "$repo/tools/appletv/fake_cue.py" "$port" > "$out/server.log" 2>&1 &
fake=$!

# The simulator: the newest tvOS, an Apple TV 4K.
runtime=$(xcrun simctl list runtimes tvOS -j | python3 -c 'import json,sys; r=[x for x in json.load(sys.stdin)["runtimes"] if x["isAvailable"]]; print(r[-1]["identifier"] if r else "")')
device=$(xcrun simctl list devicetypes -j | python3 -c 'import json,sys; d=[x for x in json.load(sys.stdin)["devicetypes"] if "Apple TV 4K" in x["name"]]; print(d[-1]["identifier"] if d else "")')
if [ -z "$runtime" ] || [ -z "$device" ]; then echo "No tvOS simulator on this runner" | tee "$out/build.log"; finish 2; fi
udid=$(xcrun simctl create polish "$device" "$runtime")
xcrun simctl boot "$udid"
xcrun simctl bootstatus "$udid" -b > /dev/null

# Build first, so the recording is all walk.
(cd "$here/appletv" && xcodegen generate --quiet) > "$out/build.log" 2>&1 || finish 2
xcodebuild build-for-testing -project "$here/appletv/CueTVWalk.xcodeproj" -scheme CueTVWalk \
  -destination "id=$udid" -derivedDataPath "$dd" >> "$out/build.log" 2>&1 || {
  grep -E "error:" "$out/build.log" | sort -u | head -40
  finish 2
}

# Record the screen from just before the walk until just after.
xcrun simctl io "$udid" recordVideo --codec=h264 --force "$out/rec/part-01.mp4" 2> "$dd/rec.log" &
rec=$!
for _ in $(seq 1 50); do grep -q "Recording started" "$dd/rec.log" 2>/dev/null && break; sleep 0.2; done
echo "part-01 $(now)" > "$out/rec/starts.txt"
sleep 2

status=0
# TEST_RUNNER_ hands CUE_OUT and CUE_SERVER to the walk.
TEST_RUNNER_CUE_OUT="$out" TEST_RUNNER_CUE_SERVER="$server" \
  xcodebuild test-without-building -project "$here/appletv/CueTVWalk.xcodeproj" -scheme CueTVWalk \
  -destination "id=$udid" -derivedDataPath "$dd" > "$out/walk.log" 2>&1 || status=1
# The walk writes steps.txt itself; if it couldn't, its printed lines do.
[ -s "$out/steps.txt" ] || grep -E "^[0-9]+\.[0-9]+ CueWalkThrough:" "$out/walk.log" > "$out/steps.txt" || true

sleep 2
kill -INT "$rec" 2>/dev/null
wait "$rec" 2>/dev/null || true

# Screens the walk can't reach, opened straight (the app's -shot screens).
for shot in upnext; do
  xcrun simctl terminate "$udid" me.cuetv.appletv 2>/dev/null || true
  xcrun simctl launch "$udid" me.cuetv.appletv -server "$server" \
    -profileToken polish -profileName Sam -accent "#2DD4BF" -shot "$shot" > /dev/null 2>&1 || continue
  sleep 8
  xcrun simctl io "$udid" screenshot "$out/cue-shots/shot-$shot.png" > /dev/null 2>&1 || true
done
xcrun simctl terminate "$udid" me.cuetv.appletv 2>/dev/null || true

# Crash reports from the app (the simulator's are kept on the Mac's own).
for f in ~/Library/Logs/DiagnosticReports/Cue[-_]*.ips ~/Library/Logs/DiagnosticReports/Cue.*.ips; do
  [ -f "$f" ] || continue
  mkdir -p "$out/crash-reports"
  cp "$f" "$out/crash-reports/"
  { echo "== $(basename "$f")"; head -c 6000 "$f"; echo; } >> "$out/crashes.txt"
done
grep -h "not in the stand-in" "$out/server.log" | sort | uniq -c > "$out/unknown-requests.txt" || true
[ -s "$out/unknown-requests.txt" ] || rm -f "$out/unknown-requests.txt"

xcrun simctl shutdown "$udid" 2>/dev/null || true
xcrun simctl delete "$udid" 2>/dev/null || true
finish "$status"
