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

upright() { [ "$POSE" = upright ] && return; $D "$DEVICE" pose open; sleep 5; $D "$DEVICE" rotate 1; POSE=upright; d=3; sleep 5; }
scene_() { case $1 in
# a. The app in front and touched a minute in; Stop slid at 2:10; then past every time the alarm was set for.
a) upright; ring one; film a-in-front; shots 6 40; until_s 60; touch 0.5 0.12; shots 92 122; until_s 130; T 30 $D "$DEVICE" path 0.183 0.652 0.1 0.84 0.652 0.4 1; say "slid Stop"; for k in 1 2 3 4; do shot a-stopping-$k; done; shots 160 200; cut_;;
# c. In another app until both of the iPhone's alarms have come: its Stop, and nothing in its place.
c) upright; ring one; front com.apple.Preferences; film c-other-app; shots 6 91; until_s 122; alarm_stop; shots 200; cut_;;
# d. Opened a minute and a half in, as the iPhone's alarm goes off.
d) upright; ring one; front com.apple.Preferences; film d-opened-late; shots 6 91; until_s 93; front $APP; for k in 1 2 3 4 5; do shot d-opened-$k; done; until_s 125; tap "Stop the alarm"; shots 145 195; cut_;;
# e. The app in front, then put away.
e) upright; ring one; film e-put-away; until_s 60; touch 0.5 0.12; until_s 100; front com.apple.Preferences; shots 104 140 162; alarm_stop; shots 175; cut_;;
# g. A second alarm three minutes after the first; the second stopped; then past the first's last time and the second's own.
g) upright; ring two; film g-second; shots 6 92; until_s 100; front com.apple.Preferences; until_s 190; front $APP; shots 194; tap "Stop the alarm"; shots 206 243 280; cut_;;
# q. The app ended before the ring: iOS rings both of its alarms by itself; Stop on the one up, and nothing in its place.
q) upright; ring one; front com.apple.Preferences; until_s -20; xcrun simctl terminate "$DEVICE" $APP; say "app ended"; film q-ended; shots 6 91; until_s 125; alarm_stop; shots 200; cut_;;
# u. The app left open with nobody there: the iPhone's alarm after three minutes and there it stays; a touch gives the page the ring.
u) upright; ring one; film u-nobody; shots 6 92; until_s 290; touch 0.5 0.12; shots 292 295; until_s 310; tap "Stop the alarm"; shots 320 375; cut_;;
# h. Folded and upright, stopped on the Chumby itself with the iPhone's alarm due within the minute. (Before any other pose.)
h) ring one; film h-folded; shots 6; until_s 60; touch 0.5 0.12; shots 80; until_s 100; ctl stop; for k in 1 2 3 4 5; do shot h-over-$k; done; shots 130 170; cut_;;
# i. Open flat, the Chumby and the Mac out of reach and back; then Snooze, and Stop in the snooze. (After the upright ones.)
i) upright; $D "$DEVICE" rotate 3; sleep 6; POSE=flat; shot i0
  ring one; film i-flat; shots 6; until_s 60; touch 0.2 0.12; until_s 72; ctl down; shots 88 91 95 104; ctl up; touch 0.2 0.12; shots 110 116; tap "Snooze, 2 min"; for k in 1 2 3; do shot i-snoozing-$k; done; shots 140; tap "Stop the alarm"; shots 150 210; cut_;;
# n. The app left open with nobody there, then the Chumby out of reach: Stop on the iPhone's alarm, tried once more a minute on
# ("not there" is what it should find), and three minutes with nothing. o. The same from another app.
n) upright; ring one; film n-no-answer-open; shots 170; until_s 185; ctl down; until_s 190; shot n-190; alarm_stop; shots 198 215; until_s 262; shot n-262; alarm_stop; shots 320 392; ctl up; cut_;;
o) upright; ring one; front com.apple.Preferences; film o-no-answer-away; shots 95; ctl down; until_s 128; alarm_stop; shots 136 160; until_s 200; shot o-200; alarm_stop; shots 260 325; ctl up; cut_;;
# k. The page closed by him, then one press on Stop on Home's ringing card.
k) upright; ring one; film k-home-stop; shots 8; until_s 20; tap "Close"; sleep 4; shot k-home; tap "Stop"; for k in 1 2 3 4; do shot k-stopping-$k; done; shots 50 135; cut_;;
# p. The app left open with nobody there, the iPhone's alarm up over it: one press on Stop on Home's ringing card. m. The same, the
# thumb held on it for most of a second.
p) upright; ring one; film p-home-stop-alarm; until_s 215; shot p-before; touch 0.668 0.804; say "touched Home's Stop"; for k in 1 2 3 4; do shot p-stopping-$k; done; shots 235 300; cut_;;
m) upright; ring one; film m-home-stop-held; until_s 215; shot m-before; T 30 $D "$DEVICE" touch 0.668 0.804 0.8; say "held Home's Stop"; for k in 1 2 3 4; do shot m-stopping-$k; done; shots 235 300; cut_;;
# b. Alarms lost under 364, this build put over it and opened: the alarm set again sounds; Stop, and quiet.
b) upright; OLD=$PWD/../old/build-sim/Build/Products/Release-iphonesimulator/Chumby.app
  open_() { T 60 xcrun simctl launch --terminate-running-process "$DEVICE" $APP "$@" > /dev/null; sleep ${W:-10}; }
  ctl new_soon > /tmp/soon; AT=$(python3 -c 'import json;print(int(json.load(open("/tmp/soon"))["at"]))'); say "soon rings at $(date -r $AT +%H:%M:%S)"
  T 400 xcrun simctl install "$DEVICE" "$OLD"; open_ -tab 0; open_ -tab 0 -cilose; say "lost behind its back"
  T 400 xcrun simctl install "$DEVICE" build-sim/Build/Products/Release-iphonesimulator/Chumby.app; W=16 open_ -tab 0; say "the new build opened"
  front com.apple.Preferences; film b-set-again; shots 95; until_s 110; alarm_stop; shots 118 160 240; cut_;;
# w. The iPhone's alarms after the app is put on again (an update), after a restart, and after the switch in Settings is turned
# off and on: what iOS still has, and what the app sets again. No film: the lists, by the clock.
w) NEW=build-sim/Build/Products/Release-iphonesimulator/Chumby.app; ctl new_quiet > /dev/null; look() { say "alarms: $1"; T 60 xcrun simctl launch --terminate-running-process "$DEVICE" $APP -tab 0 > /dev/null; sleep 25; trace; }
  look "before"
  T 400 xcrun simctl install "$DEVICE" $NEW; look "this build put over it"
  T 400 xcrun simctl install "$DEVICE" $NEW; look "and once more"
  xcrun simctl shutdown "$DEVICE"; sleep 5; xcrun simctl boot "$DEVICE"; xcrun simctl bootstatus "$DEVICE" -b > /dev/null; sleep 20; look "restarted"
  front com.apple.Preferences; hand alarms Chumby 0; xcrun simctl terminate "$DEVICE" com.apple.Preferences; front com.apple.Preferences; hand alarms Chumby 1; look "switched off and on"; look "once more";;
# r. The build he has (364), its alarms lost behind its back: whether the Mac's quiet pushes give the next ring its own again.
# "suspended": another app in front; "closed": its process ended by the system; "swiped": ended as by him. No film.
r) OLD=$PWD/../old/build-sim/Build/Products/Release-iphonesimulator/Chumby.app
  T 400 xcrun simctl install "$DEVICE" "$OLD"
  AT=$(ctl new_far | python3 -c 'import json,sys;print(int(json.load(sys.stdin)["at"]))'); say "far rings at $(date -r $AT +%H:%M:%S)"
  open_() { T 60 xcrun simctl launch --terminate-running-process "$DEVICE" $APP "$@" > /dev/null; sleep 16; }
  # by the simulator's own push; `hand_over` gives the same words to the app's own handler
  push() { printf '%s' "$2" > /tmp/p.json; local o; o=$(xcrun simctl push "$DEVICE" $APP /tmp/p.json 2>&1); say "push: $1 ($?) $(echo $o | cut -c1-200)"; sleep ${3:-30}; }
  hand_over() { printf '%s' "$2" > "$(xcrun simctl get_app_container "$DEVICE" $APP data)/Documents/ci-push.json"; say "handed: $1"; sleep ${3:-12}; }
  DROP='{"aps":{"content-available":1},"ringPlan":{"drop":['$AT']}}'
  plan() { local n=$(date +%s); printf '{"aps":{"content-available":1},"plan":{"at":%s,"from":%s,"until":%s,"rings":[{"at":%s,"name":"Morning","sound":"Morning Mix"}],"escalate":[60,60]}}' $n $((AT-60)) $((AT+60)) $AT; }
  handled() { say "rings marked as dealt with: $(xcrun simctl spawn "$DEVICE" defaults read $APP backupHandledRings 2>&1 | tr -d '\n ' | cut -c1-120)"; }
  pid_() { xcrun simctl spawn "$DEVICE" launchctl list | grep "UIKitApplication:$APP" | awk '{print $1}'; }
  switch_() { xcrun simctl terminate "$DEVICE" $APP; xcrun simctl spawn "$DEVICE" defaults write $APP backupAlarmOn -bool $1; open_ -tab 0; say "the switch: $1"; }
  lose() { switch_ NO; switch_ YES; open_ -tab 0 -cilose; say "lost behind its back"; }
  lose
  say "IN THE BACKGROUND"; front com.apple.Preferences; sleep 2; hand_over "the Mac's wake alone" "$(plan)" 6; hand_over "drop" "$DROP" 6; hand_over "wake with the ring" "$(plan)" 12; handled
  say "IN THE BACKGROUND, the Mac out of reach"; lose; front com.apple.Preferences; ctl down; hand_over "drop" "$DROP" 25; ctl up; open_ -tab 3; say "after"; handled
  say "AGAIN, for the ring"; lose; front com.apple.Preferences; sleep 2; hand_over "drop" "$DROP" 6; hand_over "wake with the ring" "$(plan)" 12
  say "BY THE SIMULATOR'S PUSH, suspended"; sleep 40; push "the Mac's wake alone" "$(plan)"
  say "BY THE SIMULATOR'S PUSH, closed"; P=$(pid_); kill -9 $P; sleep 8; push "the Mac's wake alone" "$(plan)" 40; say "running now: pid $(pid_)"; P=$(pid_); [ -n "$P" ] && kill -9 $P
  say "waiting for the ring"; until_s 100; shot r-alarm-at-90; say "a minute and a half in"; ctl stop; sleep 5; xcrun simctl terminate "$DEVICE" $APP
  T 60 xcrun simctl spawn "$DEVICE" log show --last 6m --style compact --predicate 'process == "mobiletimerd"' 2>/dev/null | grep -i "alert" | cut -c1-200 > dist/r-os.log;;
# v. The new build over that state (after r): it sets the lost ones again by itself, each once, and touches nothing the second time.
v) ctl new_quiet > /dev/null; T 400 xcrun simctl install "$DEVICE" "$OLD"; lose; T 400 xcrun simctl install "$DEVICE" build-sim/Build/Products/Release-iphonesimulator/Chumby.app; open_ -tab 0; say "the new build opened"; open_ -tab 0; say "and again"; trace;;
esac; }
# (The phone locked can't be filmed: neither WebDriverAgent nor Device Hub locks this simulator. In order: h first, i last.)
POSE=folded; permit duo; on || { cp /tmp/ring-stand.log dist/; exit 0; }
for x in $(cat ci/ring-scenes.txt); do scene_ $x; cp /tmp/ring-stand.log dist/; gh release upload ring-1229 dist/ring-stand.log --clobber; done

cp /tmp/mock.log dist/mock.log; trace
xcrun simctl spawn "$DEVICE" log show --last 40m --style compact --predicate 'subsystem CONTAINS[c] "alarm" OR process CONTAINS[c] "alarm" OR process == "ClockAngel"' 2>/dev/null | grep -i -E "chumby|alert|fire|schedul|cancel" | tail -1500 > dist/os-alarms.log
ls -l dist
