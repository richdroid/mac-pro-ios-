#!/bin/bash
# The Device Hub probe (a commit tagged [hub probe]): no app build, no shots, no films, about fifteen minutes.
# Since 12-17 every job on the xcode-27 runners got "No \"Closed\" control. This device has: " with an empty list, so no
# fold or turn landed and every open shot was black. Probe run 162 found why: the image of 12-16 (20261216.0451.1) carries
# Xcode 27, 27.1 (selected), 27.2 and 27.3 RC, "open -a DeviceHub" launches 27.3 RC's, and its new control bar (Home, shot,
# record, rotate, three pose buttons along the bottom) has no "camera.viewfinder" button for devicehubctl to find.
# devicehubctl 0.9.0's hinge (through SpringBoard, no DeviceHub) did fold it open flat and closed.
# This runs ci/lfm-sim.sh's own setup and postures (27.1's DeviceHub opened by path, the hinge as the fallback) with the
# Settings app on screen, shoots both displays in each, then records 27.3's DeviceHub tree for a later devicehubctl fix.
# Everything goes in probe/, zipped onto the release by the workflow.
set +e
P=probe
mkdir -p $P dist
log() { echo "== $* ($(date -u +%T))"; }
shots() {
  xcrun simctl io "$DEVICE" screenshot --display=1 $P/$1-d1.png > /dev/null 2>&1
  xcrun simctl io "$DEVICE" screenshot --display=3 $P/$1-d3.png > /dev/null 2>&1
  echo "$1: d1 $(sips -g pixelWidth -g pixelHeight $P/$1-d1.png 2>/dev/null | awk '/pixel/{printf "%s ", $2}')$(stat -f %z $P/$1-d1.png) bytes, d3 $(sips -g pixelWidth -g pixelHeight $P/$1-d3.png 2>/dev/null | awk '/pixel/{printf "%s ", $2}')$(stat -f %z $P/$1-d3.png) bytes (black is 106123)"
}

{
  log runner
  echo "ImageOS=$ImageOS ImageVersion=$ImageVersion RUNNER_NAME=$RUNNER_NAME"
  sw_vers -productVersion; xcode-select -p; xcodebuild -version
  ls -d /Applications/Xcode*.app
  for a in /Applications/Xcode*.app/Contents/Applications/DeviceHub.app; do
    echo "$a $(defaults read "$a/Contents/Info" CFBundleShortVersionString) ($(defaults read "$a/Contents/Info" CFBundleVersion))"
  done
  xcrun simctl list runtimes
} > $P/env.txt 2>&1

swiftc -O ci/ax-dump.swift -o /tmp/ax-dump > $P/build-ax.txt 2>&1 &
AXB=$!

{
  . ci/lfm-sim.sh
  log "sim_setup (DH_APP=$DH_APP)"
  sim_setup ""
  wait $AXB
  for p in $(pgrep -x DeviceHub); do ps -o pid=,command= -p $p | cut -c1-250; done
  echo "controls: $($D "$DEVICE" controls 2>&1 | tr '\n' ';')"
  /tmp/ax-dump 40 8000 "$(pgrep -x DeviceHub | tr '\n' ' ')" > $P/ax-selected.txt 2>&1
  screencapture -x $P/desktop-selected.png
  xcrun simctl launch "$DEVICE" com.apple.Preferences > /dev/null 2>&1; sleep 3
  log folded; folded; shots folded
  log upright; upright; shots upright
  log flat; flat; shots flat
  log folded again; folded; shots folded2
  log "landscape folded"; orient landscape 1; shots fland
  screencapture -x $P/desktop-postures.png

  # The hinge alone, DeviceHub's answer aside.
  log hinge; $H "$DEVICE" hinge 180 1; sleep 3; shots hinge-open; $H "$DEVICE" hinge 0 1; sleep 3; shots hinge-closed

  # 27.3 RC's DeviceHub, for the record: quit 27.1's (this job's own VM, by pid), the simulator booted again (quitting
  # DeviceHub shuts it down), then the newest DeviceHub opened.
  log "27.3 DeviceHub"
  for p in $(pgrep -x DeviceHub); do kill -9 $p; done; sleep 5
  xcrun simctl boot "$DEVICE" 2>/dev/null; xcrun simctl bootstatus "$DEVICE" -b > /dev/null
  # By path: in run 163 "open -a" brought back 27.1's (LaunchServices reopens the one last run).
  NEWEST=$(ls -d /Applications/Xcode_*.app/Contents/Applications/DeviceHub.app | sort -V | tail -1)
  echo "newest: $NEWEST"
  open "$NEWEST" --args -CurrentDeviceUDID "$DEVICE"; sleep 40
  for p in $(pgrep -x DeviceHub); do ps -o pid=,command= -p $p | cut -c1-250; done
  echo "controls (27.3): $($D "$DEVICE" controls 2>&1 | tr '\n' ';')"
  /tmp/ax-dump 40 8000 "$(pgrep -x DeviceHub | tr '\n' ' ')" > $P/ax-newest.txt 2>&1
  screencapture -x $P/desktop-newest.png
  log done
} > $P/probe.log 2>&1
cat $P/probe.log
