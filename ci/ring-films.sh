#!/bin/bash
# The films of one ring (ring-1229.yml), each against a ring of its own, by its second: the page, iOS's own alarm, a Stop.
set +e
mkdir -p dist; exec > >(tee dist/sim.log) 2>&1
rm -f /tmp/ring-stand.log; nohup node ci/mock-chumby.js > /tmp/mock.log 2>&1 &
sleep 2
APP=local.macpro.Chumby; H=http://127.0.0.1:9000
T() { local lim=$1; shift; "$@" & local p=$!; ( sleep $lim; kill -9 $p 2>/dev/null && echo "TIMED OUT ($lim s): $*" ) & local w=$!; wait $p; local r=$?; kill $w 2>/dev/null; return $r; }
say() { echo "== $(date +%H:%M:%S) $*"; python3 -c "import sys,time;print('%.2f'%time.time(),time.strftime('%H:%M:%S'),'FILM',*sys.argv[1:])" "$*" >> /tmp/ring-stand.log; }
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
shot() { T 60 xcrun simctl io "$DEVICE" screenshot ${d:+--display=$d} dist/$1.png > /dev/null 2>&1; }
tree() { T 60 $D "$DEVICE" tree > dist/$1-tree.txt 2>&1; }
scene() { xcrun simctl spawn "$DEVICE" defaults write $APP address "$H/$1"; }
# WebDriverAgent, for the lock, iOS's own alarm and Settings (ci/ring-hand.py).
git init -q /tmp/wda && (cd /tmp/wda && git fetch -q --depth 1 https://github.com/appium/WebDriverAgent.git 02cb92f0e93c8b021443bcbb8eeb80932c113220 && git checkout -q FETCH_HEAD \
  && xcodebuild build-for-testing -project WebDriverAgent.xcodeproj -scheme WebDriverAgentRunner -destination "id=$DEVICE" -derivedDataPath /tmp/wda-dd CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO -quiet 2>&1 | grep -E "error:" | head -5)
hand_up() { nohup xcodebuild test-without-building -xctestrun "$(ls /tmp/wda-dd/Build/Products/*.xctestrun | head -1)" -destination "id=$DEVICE" -derivedDataPath /tmp/wda-dd > dist/wda.log 2>&1 & for k in $(seq 60); do curl -s -m 3 http://127.0.0.1:8100/status | grep -q '"ready" *: *true' && { echo "hand up"; return; }; sleep 3; done; echo "NO HAND"; tail -5 dist/wda.log; }
hand() { curl -s -m 3 http://127.0.0.1:8100/status > /dev/null || hand_up; say "$* -> $(T 120 python3 ci/ring-hand.py "$@" 2>&1 | tail -3)"; }
$D "$DEVICE" pose closed; sleep 5; d=1


touch() { T 30 $D "$DEVICE" touch $1 $2 0.08; }
tap() { T 40 $D "$DEVICE" tap "$1" > /dev/null 2>&1 && say "tapped $1" || { say "no $1 to tap"; return 1; }; }
front() { T 40 xcrun simctl launch "$DEVICE" $1 > /dev/null; say "in front: $1"; }
ctl() { curl -s "$H/aringrun/ctl?$1"; }
until_s() { local w=$(( AT + $1 - $(date +%s) )); [ $w -gt 0 ] && sleep $w; }
trace() { cp "$(xcrun simctl get_app_container "$DEVICE" $APP data)/Library/Caches/ring-trace.txt" dist/ring-trace.txt 2>/dev/null; cp /tmp/ring-stand.log dist/; }

on() { grep -q "backup armed" /tmp/ring-stand.log; }
# iOS answers "denied" here without asking; the app's own row for that opens its page in Settings, where the switch is.
permit() {
  say "permissions"; sed -i '' 's/backup armed/backup set/' /tmp/ring-stand.log
  scene aringrun; ctl new_quiet > /dev/null
  T 60 xcrun simctl launch --terminate-running-process "$DEVICE" $APP -tab 2; sleep 14
  tap "Allow"; sleep 4; tap "Allow"; sleep 4; shot $1-allowed
  local go
  for go in 1 2 3; do
    on && break
    xcrun simctl terminate "$DEVICE" com.apple.Preferences 2>/dev/null; front com.apple.Preferences; sleep 5
    hand alarms Chumby; shot $1-settings-$go
    T 60 xcrun simctl launch --terminate-running-process "$DEVICE" $APP -tab 2; sleep 15; shot $1-back-$go
  done
  xcrun simctl terminate "$DEVICE" com.apple.Preferences
  on && say "ALARMS ON" || say "ALARMS OFF"
}
alarm_stop() { hand press Stop; }
ring() { # kind: a new ring, the app started for it and in front
  AT=$(ctl new_$1 | python3 -c 'import json,sys;print(int(json.load(sys.stdin)["at"]))'); say "$1 rings at $(date -r $AT +%H:%M:%S)"
  T 60 xcrun simctl launch --terminate-running-process "$DEVICE" $APP -tab 0 > /dev/null; sleep 8
}
film() { until_s -12; N=$1; say "film $N"; xcrun simctl io "$DEVICE" recordVideo --codec=h264 ${d:+--display=$d} --force dist/$N.mp4 > /dev/null 2>&1 & REC=$!; }
shots() { local s; for s in "$@"; do until_s $s; shot $N-$s; done; }
# The ring left with nothing of it on the phone for the next one. (Films are published as they are: making them small took this
# machine up to 17 minutes each.)
cut_() {
  kill -INT $REC; wait $REC; say "end $N"; trace
  front $APP; ctl stop > /dev/null; sleep 12; say "cleared"
}

permit duo; on || { cp /tmp/ring-stand.log dist/; exit 0; }
# Does the lock work folded?
hand lock; shot lock-folded; LOCKED=$(python3 ci/ring-hand.py locked); say "folded, locked: $LOCKED"; hand unlock
# b. Locked: the iPhone's alarm there, and its Stop.
locked() { ring one; hand lock; film b-locked; shots 1 6 60 91 95 125; hand labels; alarm_stop; for k in 1 2 3; do shot b-stopped-$k; done; until_s 330; hand unlock; cut_; shot b-after; }
[ "$LOCKED" = True ] && locked
# h. Folded and upright, stopped on the Chumby itself with the iPhone's alarm due within the minute.
ring one; film h-folded; shots 6; until_s 60; touch 0.5 0.12; shots 80; until_s 100; ctl stop; for k in 1 2 3 4 5; do shot h-over-$k; done; shots 130 170; cut_
$D "$DEVICE" pose open; sleep 5; $D "$DEVICE" rotate 1; d=3; sleep 5
# c. In another app until both of the iPhone's alarms have come: its Stop, and nothing in its place.
ring one; front com.apple.Preferences; film c-other-app; shots 6 91; until_s 122; alarm_stop; shots 200; cut_
# d. Opened a minute and a half in, as the iPhone's alarm goes off.
ring one; front com.apple.Preferences; film d-opened-late; shots 6 91; until_s 93; front $APP; for k in 1 2 3 4 5; do shot d-opened-$k; done; until_s 125; tap "Stop the alarm"; shots 145 195; cut_
# u. The app left open with nobody there: the iPhone's alarm after three minutes and there it stays; a touch gives the page the ring.
ring one; film u-nobody; shots 6 92; until_s 290; touch 0.5 0.12; shots 292 295; until_s 310; tap "Stop the alarm"; shots 320 375; cut_
# g. A second alarm three minutes after the first; the second stopped; then past the first's last time and the second's own.
ring two; film g-second; shots 6 92; until_s 100; front com.apple.Preferences; until_s 190; front $APP; shots 194; tap "Stop the alarm"; shots 206 243 280; cut_
# i. Open flat, the Chumby and the Mac out of reach and back; then Snooze, and Stop in the snooze.
$D "$DEVICE" rotate 3; sleep 6; shot i0
ring one; film i-flat; shots 6; until_s 60; touch 0.2 0.12; until_s 72; ctl down; shots 88 91 95 104; ctl up; touch 0.2 0.12; shots 110 116; tap "Snooze, 2 min"; for k in 1 2 3; do shot i-snoozing-$k; done; shots 140; tap "Stop the alarm"; shots 150 210; cut_
# b again, on an iPhone with no fold, if this one wouldn't lock.
if [ "$LOCKED" != True ]; then
  xcrun simctl shutdown "$DEVICE"; sleep 5
  DEVICE=$(xcrun simctl list devices available -j | jq -r '[.devices[][] | select(.name | test("^iPhone [0-9]+")) | select(.name | test("Duo") | not)][0].udid'); xcrun simctl list devices | grep -m1 "$DEVICE"; d=
  xcrun simctl boot "$DEVICE"; xcrun simctl bootstatus "$DEVICE" -b; T 400 xcrun simctl install "$DEVICE" build-sim/Build/Products/Release-iphonesimulator/Chumby.app
  pkill -f "xcodebuild test-without-building"; sleep 3
  permit plain; on && locked
fi

cp /tmp/mock.log dist/mock.log; trace
xcrun simctl spawn "$DEVICE" log show --last 40m --style compact --predicate 'subsystem CONTAINS[c] "alarm" OR process CONTAINS[c] "alarm" OR process == "ClockAngel"' 2>/dev/null | grep -i -E "chumby|alert|fire|schedul|cancel" | tail -1500 > dist/os-alarms.log
ls -l dist
