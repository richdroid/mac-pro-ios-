#!/bin/bash
# The films of one ring (ring-1229.yml), each against a ring of its own, by its second: the page, iOS's own alarm, a Stop.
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


touch() { T 30 $D "$DEVICE" touch $1 $2 0.08; }
tap() { T 40 $D "$DEVICE" tap "$1" > /dev/null 2>&1 && say "tapped $1" || { say "no $1 to tap"; return 1; }; }
front() { T 40 xcrun simctl launch "$DEVICE" $1 > /dev/null; say "in front: $1"; }
ctl() { curl -s "$H/aringrun/ctl?$1"; }
until_s() { local w=$(( AT + $1 - $(date +%s) )); [ $w -gt 0 ] && sleep $w; }
trace() { cp "$(xcrun simctl get_app_container "$DEVICE" $APP data)/Library/Caches/ring-trace.txt" dist/ring-trace.txt 2>/dev/null; cp /tmp/ring-stand.log dist/; }
which ffmpeg > /dev/null || brew install -q ffmpeg > /dev/null 2>&1

say "permissions"
scene aringrun; ctl new_quiet > /dev/null
T 60 xcrun simctl launch --terminate-running-process "$DEVICE" $APP -tab 2; sleep 14
shot p1-launch
tap "Allow"; sleep 4; tap "Allow"; sleep 4; shot p2-allowed; tree p2
# iOS answers "denied" here without asking; the app's own row for that opens its page in Settings, where the switch is.
on() { grep -q "backup armed" /tmp/ring-stand.log; }
for go in 1 2; do
  on && break
  front $APP; sleep 4; tap "Turn On"; sleep 6; shot p3-settings-$go; tree p3-$go
  tap "Alarms"; sleep 3; shot p4-switched-$go; tree p4-$go
  T 60 xcrun simctl launch --terminate-running-process "$DEVICE" $APP -tab 2; sleep 12; shot p5-back-$go
done
on && say "ALARMS ON" || { say "ALARMS OFF"; OFF=1; }   # (off: only the films of the page itself, so the answer comes sooner)
# What Device Hub's menus offer (Lock is not among its window's keys).
osascript -e 'tell application "System Events" to tell process "DeviceHub" to get name of every menu item of every menu of every menu bar item of menu bar 1' > dist/menus.txt 2>&1
lock() {
  osascript -e 'tell application "System Events" to tell process "DeviceHub"' -e 'set frontmost to true' -e 'repeat with b in menu bar items of menu bar 1' -e 'repeat with m in menu items of menu 1 of b' -e 'if name of m is "Lock" or name of m is "Lock Screen" then' -e 'click m' -e 'return "locked from the menu"' -e 'end if' -e 'end repeat' -e 'end repeat' -e 'keystroke "l" using command down' -e 'return "Command-L"' -e 'end tell' 2>&1; }

ring() { # kind: a new ring, the app started for it and in front
  AT=$(ctl new_$1 | python3 -c 'import json,sys;print(int(json.load(sys.stdin)["at"]))'); say "$1 rings at $(date -r $AT +%H:%M:%S)"
  T 60 xcrun simctl launch --terminate-running-process "$DEVICE" $APP -tab 0 > /dev/null; sleep 8
}
film() { until_s -3; N=$1; say "film $N"; xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=$d --force dist/$N.mp4 > /dev/null 2>&1 & REC=$!; }
shots() { local s; for s in "$@"; do until_s $s; shot $N-$s; done; }
# The film made small enough to publish, and the ring left with nothing of it on the phone for the next one.
cut_() {
  kill -INT $REC; wait $REC; say "end $N"; trace
  ffmpeg -y -loglevel error -i dist/$N.mp4 -vf scale=720:-2 -fps_mode passthrough -c:v h264_videotoolbox -b:v 1800k dist/$N-s.mp4 && mv dist/$N-s.mp4 dist/$N.mp4
  front $APP; ctl stop > /dev/null; sleep 12; say "cleared"
}

if [ -z "$OFF" ]; then
# c. In another app: the iPhone's alarm, its Stop, and the app opened while that Stop is on its way.
ring one; front com.apple.Preferences; film c-other-app; shots 6 60 91 93; tree c; tap "Stop"; front $APP; for k in 1 2 3 4 5 6; do shot c-opened-$k; done; shots 130 150; cut_
# b. Locked.
ring one; say "$(lock)"; film b-locked; shots 1 6 60 91 95; tree b; tap "Stop"; for k in 1 2 3; do shot b-stopped-$k; done; shots 135 150; cut_; shot b-after
fi
# a. The app in front and touched a minute in; Stop slid at 2:10; then past every time the alarm was set for.
ring one; film a-in-front; shots 6 40; until_s 60; touch 0.5 0.12; shots 88 92 118 122; until_s 130; T 30 $D "$DEVICE" path 0.183 0.652 0.1 0.84 0.652 0.4 1; say "slid Stop"; for k in 1 2 3 4 5 6; do shot a-stopping-$k; done; shots 160 200; cut_
if [ -z "$OFF" ]; then
# d. Opened a minute and a half in, as the iPhone's alarm goes off.
ring one; front com.apple.Preferences; film d-opened-late; shots 6 91; until_s 93; front $APP; for k in 1 2 3 4 5; do shot d-opened-$k; done; shots 121 130; tap "Stop the alarm"; shots 145 170 195; cut_
# e. The app in front, then put away.
ring one; film e-put-away; until_s 60; touch 0.5 0.12; shots 92; until_s 100; front com.apple.Preferences; shots 104 122 140 152 162; tap "Stop"; shots 175; cut_
# g. A second alarm three minutes after the first; the second stopped; then past the first's last time and the second's own.
ring two; film g-second; shots 6 92; until_s 100; front com.apple.Preferences; shots 181 184; until_s 190; front $APP; shots 194; tap "Stop the alarm"; shots 206 243 246 273 280; cut_
fi
# h. Folded and upright, stopped on the Chumby itself with the iPhone's alarm due within the minute.
$D "$DEVICE" pose closed; sleep 6; $D "$DEVICE" rotate 3; sleep 4; d=1; shot h0
ring one; film h-folded; shots 6; until_s 60; touch 0.5 0.12; shots 80; until_s 100; ctl stop; for k in 1 2 3 4 5; do shot h-over-$k; done; shots 130 170; cut_
# i. Open flat, the Chumby and the Mac out of reach and back; then Snooze, and Stop in the snooze.
$D "$DEVICE" pose open; sleep 6; d=3; shot i0
ring one; film i-flat; shots 6; until_s 60; touch 0.2 0.12; until_s 72; ctl down; shots 88 91 95 104; ctl up; touch 0.2 0.12; shots 110 116; tap "Snooze, 2 min"; for k in 1 2 3; do shot i-snoozing-$k; done; shots 140; tap "Stop the alarm"; shots 150 160; cut_

cp /tmp/mock.log dist/mock.log; trace
xcrun simctl spawn "$DEVICE" log show --last 60m --style compact --predicate 'subsystem CONTAINS[c] "alarm" OR process CONTAINS[c] "alarm" OR process == "ClockAngel"' 2>/dev/null | grep -i -E "chumby|alert|fire|schedul|cancel" | tail -1500 > dist/os-alarms.log
ls -l dist
