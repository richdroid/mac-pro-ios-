#!/bin/bash
# The films of one ring (ring-1229.yml). First what this simulator can show at all: iOS's own alarm, unlocked and locked.
set +e
mkdir -p dist; exec > >(tee dist/sim.log) 2>&1
rm -f /tmp/ring-stand.log; nohup node ci/mock-chumby.js > /tmp/mock.log 2>&1 &
sleep 2
APP=local.macpro.Chumby; H=http://127.0.0.1:9000
T() { local lim=$1; shift; "$@" & local p=$!; ( sleep $lim; kill -9 $p 2>/dev/null && echo "TIMED OUT ($lim s): $*" ) & local w=$!; wait $p; local r=$?; kill $w 2>/dev/null; return $r; }
say() { echo "== $(date +%H:%M:%S) $*"; python3 -c "import time;print('%.2f'%time.time(),time.strftime('%H:%M:%S'),'FILM','''$*''')" >> /tmp/ring-stand.log; }
DEVICE=$(xcrun simctl list devices available -j | jq -r '[.devices[][] | select(.name | test("^iPhone"))] | (map(select(.name | test("Duo"))) + .)[0].udid')
xcrun simctl list devices available | grep -m1 "$DEVICE"
xcrun simctl boot "$DEVICE"; xcrun simctl bootstatus "$DEVICE" -b
T 400 xcrun simctl install "$DEVICE" build-sim/Build/Products/Release-iphonesimulator/Chumby.app
git clone -q https://github.com/ChrisThoma/devicehubctl.git /tmp/dh && (cd /tmp/dh && git checkout -q 3e58be2932794e47ee533ef2b992753bfc1c7337 \
  && F=$(grep -rl 'args\[1\] == "touch" || args\[1\] == "drag"' Sources) \
  && python3 -c 'import sys; f,p=sys.argv[1:]; m="if args[1] == \"touch\" || args[1] == \"drag\" {"; s=open(f).read(); assert m in s; open(f,"w").write(s.replace(m, open(p).read()+m, 1))' "$F" "$GITHUB_WORKSPACE/ci/flick-hands/devicehub-path.swift" \
  && swift build -c release 2>&1 | tail -1)
D=/tmp/dh/.build/release/devicehubctl
open "$(dirname "$(xcode-select -p)")/Applications/DeviceHub.app" --args -CurrentDeviceUDID "$DEVICE"; sleep 20
shot() { T 60 xcrun simctl io "$DEVICE" screenshot --display=$d dist/$1.png > /dev/null 2>&1; }
tree() { T 60 $D "$DEVICE" tree > dist/$1-tree.txt 2>&1; }
scene() { xcrun simctl spawn "$DEVICE" defaults write $APP address "$H/$1"; }
$D "$DEVICE" pose open; sleep 4; $D "$DEVICE" rotate 1; d=3; sleep 4
$D "$DEVICE" controls | tee dist/controls.txt

say "permissions"
scene aringprobe0; xcrun simctl spawn "$DEVICE" defaults read $APP address
T 60 xcrun simctl launch --terminate-running-process "$DEVICE" $APP -tab 2; sleep 12
shot p1-launch; tree p1
T 40 $D "$DEVICE" tap "Allow"; sleep 4; shot p2-after-allow; tree p2
T 40 $D "$DEVICE" tap "Allow"; sleep 3; shot p3-after-allow2
T 40 $D "$DEVICE" tap "Turn On"; sleep 6; shot p4-settings; tree p4
T 40 $D "$DEVICE" tap "Alarms"; sleep 3; shot p5-switched; tree p5
T 60 xcrun simctl terminate "$DEVICE" com.apple.Preferences

ring() { # name: a new ring; answers its second
  scene $1; T 60 xcrun simctl launch --terminate-running-process "$DEVICE" $APP -tab 0; sleep 8
  AT=$(curl -s "$H/$1/ctl?look" | python3 -c 'import json,sys;print(int(json.load(sys.stdin)["at"]))'); say "$1 rings at $(date -r $AT +%H:%M:%S)"
}
until_s() { local w=$(( $1 - $(date +%s) )); [ $w -gt 0 ] && sleep $w; }
say "probe, another app in front"
ring aringprobe1; shot q0-planned; xcrun simctl launch "$DEVICE" com.apple.Preferences
xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=$d --force dist/probe-other.mp4 > /dev/null 2>&1 & REC=$!
for s in 5 88 92 95 100 118 124; do until_s $((AT+s)); shot q1-other-$s; done; tree q1
T 40 $D "$DEVICE" tap "Stop"; sleep 5; shot q2-stopped; kill -INT $REC; wait $REC
say "probe, locked"
ring aringprobe2; T 40 $D "$DEVICE" press "Lock" || T 40 $D "$DEVICE" press "Side Button"; sleep 3; shot r0-locked
xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=$d --force dist/probe-locked.mp4 > /dev/null 2>&1 & REC=$!
for s in 5 60 92 95 100 124; do until_s $((AT+s)); shot r1-locked-$s; done; tree r1
T 40 $D "$DEVICE" tap "Stop"; sleep 6; shot r2-stopped; kill -INT $REC; wait $REC
cp /tmp/ring-stand.log dist/ring-stand.log; cp /tmp/mock.log dist/mock.log
xcrun simctl spawn "$DEVICE" log show --last 20m --style compact --predicate 'subsystem CONTAINS[c] "alarm" OR process CONTAINS[c] "alarm" OR process == "ClockAngel"' 2>/dev/null | grep -i -E "chumby|alert|fire|schedul|cancel" | tail -600 > dist/os-alarms.log
ls dist
