#!/bin/bash
# The Device Hub probe (a commit tagged [hub probe]): no app build, no shots, no films. Since 12-17 every job on the
# xcode-27 runners (Rotation runs 158-161, main's TV and Mac Pro shots, tv-app-1216) gets "No \"Closed\" control. This
# device has: " with an empty list from devicehubctl, so no fold or turn lands and every open shot is black. That
# message means DeviceHub's window held no AXButton with the identifier "camera.viewfinder". This writes down what the
# runner has (image, Xcode, DeviceHub, runtimes, device types, simctl's commands), what DeviceHub's windows really
# hold at each step, the desktop, and whether a fold through SpringBoard's own test service (devicehubctl's hinge,
# which never touches DeviceHub) lands. Everything goes in probe/, zipped onto the release by the workflow.
set +e
P=probe
mkdir -p $P
log() { echo "== $* ($(date -u +%T))"; }
# A command cut off after N seconds (macOS has no timeout).
to() { perl -e 'alarm shift; exec @ARGV' "$@"; }

{
  log runner
  echo "ImageOS=$ImageOS ImageVersion=$ImageVersion RUNNER_NAME=$RUNNER_NAME RUNNER_ARCH=$RUNNER_ARCH"
  sw_vers; uname -a; sysctl -n hw.model hw.ncpu hw.memsize
  log xcode
  xcode-select -p; xcodebuild -version
  for x in /Applications/Xcode*.app; do
    echo "$x $(defaults read "$x/Contents/Info" CFBundleShortVersionString 2>/dev/null) $(defaults read "$x/Contents/version" ProductBuildVersion 2>/dev/null) -> $(readlink "$x")"
    ls "$x/Contents/Developer/Applications" 2>/dev/null | sed 's/^/    /'
  done
  log devicehub apps
  for a in /Applications/Xcode*.app/Contents/Developer/Applications/DeviceHub.app /Applications/DeviceHub.app; do
    [ -d "$a" ] || continue
    echo "$a $(defaults read "$a/Contents/Info" CFBundleShortVersionString) ($(defaults read "$a/Contents/Info" CFBundleVersion)) $(defaults read "$a/Contents/Info" CFBundleIdentifier)"
  done
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -dump 2>/dev/null | grep -E '^path: .*DeviceHub\.app' | sort -u
  ID=$(defaults read "$(xcode-select -p)/Applications/DeviceHub.app/Contents/Info" CFBundleIdentifier 2>/dev/null)
  echo "DeviceHub defaults ($ID):"; defaults read "$ID" 2>&1 | head -60
  log coresimulator
  defaults read /Library/Developer/PrivateFrameworks/CoreSimulator.framework/Resources/Info CFBundleVersion 2>&1
  xcrun simctl list runtimes
  xcrun simctl list devicetypes | grep -i -E 'duo|fold|flip'
  xcrun simctl list devices
  log simctl help
  xcrun simctl help 2>&1
  xcrun simctl help io 2>&1 | head -60
  log tcc
  sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "select service,client,auth_value from access" 2>&1 | grep -i -E 'accessib|screen|postevent|listen' | head -40
  log processes
  pgrep -lf -i 'devicehub|simulator' | cut -c1-200
} > $P/env.txt 2>&1

DEVICE=$(xcrun simctl list devices available -j | jq -r '[.devices[][] | select(.name | test("^iPhone"))] | (map(select(.name | test("Duo"))) + .)[0].udid')
echo "DEVICE=$DEVICE" >> $P/env.txt
xcrun simctl boot "$DEVICE"; xcrun simctl bootstatus "$DEVICE" -b > /dev/null

# Both devicehubctls at once: the pin every workflow builds, and the newest (0.9.0: retries a window that lost its
# pose controls, and has hinge, a fold through SpringBoard's test service with no DeviceHub involved).
git clone -q https://github.com/ChrisThoma/devicehubctl.git /tmp/dhpin && (cd /tmp/dhpin && git checkout -q 3e58be2932794e47ee533ef2b992753bfc1c7337 && swift build 2>&1 | tail -1) > $P/build-pin.txt 2>&1 &
git clone -q https://github.com/ChrisThoma/devicehubctl.git /tmp/dhnew && (cd /tmp/dhnew && git log -1 --format='%h %ci %s' && swift build 2>&1 | tail -1) > $P/build-new.txt 2>&1 &
swiftc -O ci/ax-dump.swift -o /tmp/ax-dump > $P/build-ax.txt 2>&1 &
wait
PIN=/tmp/dhpin/.build/debug/devicehubctl NEW=/tmp/dhnew/.build/debug/devicehubctl AX=/tmp/ax-dump

stage() {
  local n=$1
  log "stage $n"
  for p in $(pgrep -x DeviceHub); do ps -o pid=,lstart=,command= -p $p | cut -c1-250; done
  $AX 40 8000 > $P/ax-$n.txt 2>&1
  echo "ax: $(grep -c . $P/ax-$n.txt) lines, windows $(grep -m1 '^windows:' $P/ax-$n.txt), camera.viewfinder $(grep -c 'camera.viewfinder' $P/ax-$n.txt)"
  screencapture -x $P/desktop-$n.png 2>&1
  xcrun simctl io "$DEVICE" screenshot --display=1 $P/d1-$n.png > /dev/null 2>&1
  xcrun simctl io "$DEVICE" screenshot --display=3 $P/d3-$n.png > /dev/null 2>&1
  echo "d1 $(stat -f %z $P/d1-$n.png 2>/dev/null) d3 $(stat -f %z $P/d3-$n.png 2>/dev/null) bytes"
  echo "pin controls: $(to 60 $PIN "$DEVICE" controls 2>&1 | tr '\n' ';')"
  echo "new controls: $(to 90 $NEW "$DEVICE" controls 2>&1 | tr '\n' ';')"
}

{
  log builds; cat $P/build-*.txt
  stage booted
  open -a DeviceHub --args -CurrentDeviceUDID "$DEVICE"; sleep 30
  stage opened
  sleep 60
  stage waited
  echo "new pose open: $(to 120 $NEW "$DEVICE" pose open 2>&1 | tr '\n' ';')"
  stage newpose
  # DeviceHub from the selected Xcode by its path (in case LaunchServices picks another Xcode's), quit first by its
  # pid (this is the job's own VM); the simulator booted again after, as quitting DeviceHub shuts it down.
  for p in $(pgrep -x DeviceHub); do kill $p; done; sleep 5
  xcrun simctl boot "$DEVICE" 2>/dev/null; xcrun simctl bootstatus "$DEVICE" -b > /dev/null
  open "$(xcode-select -p)/Applications/DeviceHub.app" --args -CurrentDeviceUDID "$DEVICE"; sleep 40
  stage explicit
  # The fold through SpringBoard: open flat, then closed, each display shot after.
  log hinge
  echo "hinge 180: $(to 120 $NEW "$DEVICE" hinge 180 2 2>&1 | tr '\n' ';')"; sleep 4
  xcrun simctl io "$DEVICE" screenshot --display=3 $P/hinge-open-d3.png > /dev/null 2>&1
  xcrun simctl io "$DEVICE" screenshot --display=1 $P/hinge-open-d1.png > /dev/null 2>&1
  echo "state: $(to 120 $NEW "$DEVICE" state 2>&1 | tr '\n' ';')"
  echo "hinge 0: $(to 120 $NEW "$DEVICE" hinge 0 2 2>&1 | tr '\n' ';')"; sleep 4
  xcrun simctl io "$DEVICE" screenshot --display=1 $P/hinge-closed-d1.png > /dev/null 2>&1
  xcrun simctl io "$DEVICE" screenshot --display=3 $P/hinge-closed-d3.png > /dev/null 2>&1
  echo "state: $(to 120 $NEW "$DEVICE" state 2>&1 | tr '\n' ';')"
  ls -l $P/hinge-*.png
  log done
} > $P/probe.log 2>&1
cat $P/probe.log
