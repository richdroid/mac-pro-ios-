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
tap() { T 40 $D "$DEVICE" tap "$1" && say "tapped $1" || say "no $1 to tap"; }
front() { T 40 xcrun simctl launch "$DEVICE" $1 > /dev/null; say "in front: $1"; }
until_s() { local w=$(( AT + $1 - $(date +%s) )); [ $w -gt 0 ] && sleep $w; }
say "permissions"
scene aringprobe0
T 60 xcrun simctl launch --terminate-running-process "$DEVICE" $APP -tab 2; sleep 14
shot p1-launch; tree p1
for k in 2 3; do tap "Allow"; sleep 4; shot p$k-allow; done
if ! grep -q "backup armed" /tmp/ring-stand.log; then
  tap "Turn On"; sleep 6; shot p4-settings; tree p4; tap "Alarms"; sleep 3; shot p5-switched; tree p5
  if ! grep -q 'Alarms.*1' dist/p5-tree.txt; then
    xcrun simctl terminate "$DEVICE" com.apple.Preferences; front com.apple.Preferences; sleep 4; tap "Apps"; sleep 3; tap "Chumby"; sleep 3; tree p6; tap "Alarms"; sleep 3; shot p6-settings
  fi
  xcrun simctl terminate "$DEVICE" com.apple.Preferences
fi

ring() { # name: a new ring, the app started for it and in front
  scene $1; T 60 xcrun simctl launch --terminate-running-process "$DEVICE" $APP -tab 0; sleep 8
  AT=$(curl -s "$H/$1/ctl?look" | python3 -c 'import json,sys;print(int(json.load(sys.stdin)["at"]))'); say "$1 rings at $(date -r $AT +%H:%M:%S)"
}
film() { until_s -3; N=$1; say "film $N"; xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=$d --force dist/$N.mp4 > /dev/null 2>&1 & REC=$!; }
shots() { local s; for s in "$@"; do until_s $s; shot $N-$s; done; }
cut_() { kill -INT $REC; wait $REC; say "end $N"; cp "$(xcrun simctl get_app_container "$DEVICE" $APP data)/Library/Caches/ring-trace.txt" dist/ring-trace.txt; cp /tmp/ring-stand.log dist/; }

# a. The app in front and touched a minute in; Stop at 2:10; then past every time the alarm was set for.
ring aringa; film a-in-front; shots 6 40; until_s 60; touch 0.5 0.12; shots 88 92 118 122; tree a; until_s 130; tap "Stop"; shots 131 132 134 137 141 160 200; cut_
# d. Opened a minute and a half in, as the iPhone's alarm goes off.
ring aringd; front com.apple.Preferences; film d-opened-late; shots 6 91; until_s 93; front $APP; shots 94 95 96 98 104 121 130; tap "Stop"; shots 136 140 170 195; cut_
# c. In another app: its Stop, and the app opened while that Stop is on its way.
ring aringc; front com.apple.Preferences; film c-other-app; shots 6 60 91 93; tree c; until_s 96; tap "Stop"; until_s 97; front $APP; shots 98 100 103 107 122 140; cut_
# e. The app in front, then put away.
ring aringe; film e-put-away; until_s 60; touch 0.5 0.12; shots 92; until_s 100; front com.apple.Preferences; shots 102 122 140 152 162; tap "Stop"; shots 168 175; cut_
# b. Locked.
ring aringb; T 40 $D "$DEVICE" press "Lock" || T 40 $D "$DEVICE" press "Side Button" || T 40 $D "$DEVICE" press "Side button"; film b-locked; shots 6 60 91 95; tree b; tap "Stop"; shots 101 105 122 140; cut_
tap "Home"; T 40 $D "$DEVICE" press "Home"; sleep 3; shot b-after
# g. A second alarm three minutes after the first; the second stopped; then past the first's last time and the second's own.
ring aringtwo; film g-second; shots 6 92; until_s 100; front com.apple.Preferences; shots 181 184; until_s 190; front $APP; shots 192 196; tap "Stop"; shots 202 206 243 246 273 280; cut_
# h. Folded, stopped on the Chumby itself with the iPhone's alarm due within the minute.
$D "$DEVICE" pose closed; sleep 6; d=1; shot h0
ring aringh; film h-folded; shots 6; until_s 60; touch 0.5 0.12; shots 80; until_s 100; curl -s "$H/aringh/ctl?stop"; shots 101 102 103 105 108 130 170; cut_
# i. Open flat, the Chumby out of reach and back.
$D "$DEVICE" pose open; sleep 6; $D "$DEVICE" rotate 3; sleep 4; d=3; shot i0
ring aringi; film i-flat; shots 6; until_s 60; touch 0.2 0.12; until_s 72; curl -s "$H/aringi/ctl?down"; shots 88 91 95 104; curl -s "$H/aringi/ctl?up"; touch 0.2 0.12; shots 110 116; tap "Snooze"; shots 118 121 126; tap "Stop"; shots 130 136; cut_

cp /tmp/ring-stand.log dist/ring-stand.log; cp /tmp/mock.log dist/mock.log
xcrun simctl spawn "$DEVICE" log show --last 60m --style compact --predicate 'subsystem CONTAINS[c] "alarm" OR process CONTAINS[c] "alarm" OR process == "ClockAngel"' 2>/dev/null | grep -i -E "chumby|alert|fire|schedul|cancel" | tail -1500 > dist/os-alarms.log
ls -l dist
