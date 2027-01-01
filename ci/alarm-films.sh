#!/bin/bash
# The films of a ring, whoever stops it and however the phone was left (alarm-1230.yml), each against a ring of its own, by its
# second. alarm-films.sh SCENE[-POSTURE]...: up (open upright), folded, flat (open on its side).
set +e
mkdir -p dist; date; exec > >(tee dist/sim.log) 2>&1
rm -f /tmp/ring-stand.log; nohup node ci/mock-chumby.js > /tmp/mock.log 2>&1 &
sleep 2
APP=local.macpro.Chumby; H=http://127.0.0.1:9000
T() { local lim=$1; shift; "$@" & local p=$!; ( sleep $lim; kill -9 $p 2>/dev/null && echo "TIMED OUT ($lim s): $*" ) & local w=$!; wait $p; local r=$?; kill $w 2>/dev/null; return $r; }
say() { echo "== $(date +%H:%M:%S) $*"; python3 -c "import sys,time;print('%.2f'%time.time(),time.strftime('%H:%M:%S'),'FILM',*sys.argv[1:])" "$*" >> /tmp/ring-stand.log; }
DEVICE=$(xcrun simctl list devices available -j | jq -r '[.devices[][] | select(.name | test("^iPhone"))] | (map(select(.name | test("Duo"))) + .)[0].udid')
xcrun simctl list devices available | grep -m1 "$DEVICE"
xcrun simctl boot "$DEVICE"; xcrun simctl bootstatus "$DEVICE" -b
T 400 xcrun simctl install "$DEVICE" build-sim/Build/Products/Release-iphonesimulator/Chumby.app
(git init -q /tmp/wda && (cd /tmp/wda && git fetch -q --depth 1 https://github.com/appium/WebDriverAgent.git 02cb92f0e93c8b021443bcbb8eeb80932c113220 && git checkout -q FETCH_HEAD \
  && xcodebuild build-for-testing -project WebDriverAgent.xcodeproj -scheme WebDriverAgentRunner -destination "id=$DEVICE" -derivedDataPath /tmp/wda-dd CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO -quiet 2>&1 | grep -E "error:" | head -5)) & WDA=$!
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
wait $WDA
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
  # iOS's own question ("Would Like to Send You Notifications") isn't in Device Hub's tree: left there, it lay over Settings too.
  allow() { T 30 $D "$DEVICE" touch 0.567 0.574 0.08; sleep 3; }
  tap "Allow" || allow; sleep 2; tap "Allow" || allow; shot $1-allowed
  local go
  for go in 1 2 3 4 5 6; do
    on && break
    xcrun simctl terminate "$DEVICE" com.apple.Preferences 2>/dev/null; front com.apple.Preferences; sleep 9
    hand alarms Chumby; shot $1-settings-$go
    T 60 xcrun simctl launch --terminate-running-process "$DEVICE" $APP -tab 2; sleep 15; shot $1-back-$go; on || allow
  done
  xcrun simctl terminate "$DEVICE" com.apple.Preferences
  on && say "ALARMS ON" || say "ALARMS OFF"
}
alarm_stop() { hand press Stop; }
ring() { # kind: a new ring, the app started for it and in front
  AT=$(ctl new_$1 | python3 -c 'import json,sys;print(int(json.load(sys.stdin)["at"]))'); say "$1 rings at $(date -r $AT +%H:%M:%S)"
  T 60 xcrun simctl launch --terminate-running-process "$DEVICE" $APP -tab ${TAB:-0} > /dev/null; sleep 8; TAB=
}
film() { until_s -12; N=$1; say "film $N"; xcrun simctl io "$DEVICE" recordVideo --codec=h264 ${d:+--display=$d} --force dist/$N.mp4 > /dev/null 2>&1 & REC=$!; }
shots() { local s; for s in "$@"; do until_s $s; shot $N-$s; done; }
# (iOS clears the top of the screen for a picture, and the alarm's banner with it: in these runs none is taken once a film runs)
[ "$PART" = page ] || [ "$PART" = gone ] && eval "$(declare -f shot | sed '1s/shot/shot_/')" && shot() { [ -n "$REC$RUN" ] || shot_ "$@"; }
# The ring left with nothing of it on the phone for the next one. (Films are published as they are: making them small took this
# machine up to 17 minutes each.)
cut_() {
  kill -INT $REC; wait $REC; REC=; say "end $N"; trace
  front $APP; ctl stop > /dev/null; sleep 12; say "cleared"
}


POSE=folded
pose() { # up | folded | flat
  [ "$POSE" = "$1" ] && return
  case $POSE-$1 in
    folded-up) $D "$DEVICE" pose open; sleep 5; $D "$DEVICE" rotate 1;;
    folded-flat) $D "$DEVICE" pose open;;
    up-flat) $D "$DEVICE" rotate 3;;
    flat-up) $D "$DEVICE" rotate 1;;
    up-folded) $D "$DEVICE" rotate 3; sleep 5; $D "$DEVICE" pose closed;;
    flat-folded) $D "$DEVICE" pose closed;;
  esac
  POSE=$1; d=3; [ $1 = folded ] && d=1; sleep 6; say "posture $1"
}
# Where something on the screen is, by its words: x y w h, fractions of the picture. Device Hub's tree is larger than the picture and
# lower (Home's Stop read 0.71 1.10 upright, drawn at 0.668 0.804): put right by what the films show.
spot() { T 60 $D "$DEVICE" --display $(shown) spots > dist/$N-spots.txt 2>&1; grep -m${2:-1} -E "$1" dist/$N-spots.txt | tail -1 | cut -d" " -f1-4 | awk -v P=$POSE '{ o = P == "up" ? .222 : P == "folded" ? .3126 : .3155; printf "%.4f %.4f %.4f %.4f\n", $1*.9357, $2*.9357-o, $3*.9357, $4*.9357 }'; }
# A real touch on it, held $2 s (what `tap` does is the accessibility press, which touches nothing). Stop on Home's card and the slider
# are at places known from the films, folded and upright.
finger() { local at=""; [ "$1" = 'Button "Stop"' ] && case $POSE in up) at="0.668 0.763";; folded) at="0.6 0.85";; esac
  # (Snooze beside it: read off the tree, it was touched a quarter of the screen too high, 12-31)
  [ "$1" = 'Button "Snooze"' ] && case $POSE in up) at="0.31 0.763";; folded) at="0.2 0.85";; esac
  [ -n "$at" ] || at=$(spot "$1" ${3:-1}); [ -n "$at" ] || { say "no $1 on the screen"; return 1; }; set -- "$1" "${2:-0.08}" $at; touch_ $3 $4 $2; say "finger on $1 at $3 $4, $2 s"; }
# (30 s wasn't always enough on a busy machine: the finger was taken away before it had touched, and "one touch" was still written.
# The display is told, which saves it looking at pictures of both first.)
shown() { [ $POSE = folded ] && echo outer || echo inner; }
touch_() { local r; T 90 $D "$DEVICE" --display $(shown) touch $1 $2 $3; r=$?; say "touch at $1 $2: $([ $r = 0 ] && echo landed || echo "FAILED $r")"; return $r; }
slide() { local to; case $POSE in up) to="0.183 0.652 0.1 0.84 0.652 0.4 1";; folded) to="0.124 0.872 0.1 0.72 0.872 0.4 1";;
  *) to=$(spot '"Stop the alarm"' | python3 -c "
import sys; t=sys.stdin.read().split()
if t: x,y,w,h=map(float,t); l=x-w/2; print('%.4f %.4f 0.1 %.4f %.4f 0.4 1'%(l+w*0.11,y,l+w*0.97,y))");; esac
  [ -n "$to" ] || { say "no slider"; return 1; }; T 90 $D "$DEVICE" --display $(shown) path $to && say "slid Stop: $to"; }
# Stop on the iPhone's own alarm, at its place in the films; open flat by its words (slow).
alarm_stop() { case $POSE in up) touch_ 0.912 0.062 0.08;; folded) touch_ 0.76 0.096 0.08;; *) hand press Stop; return;; esac; say "finger on the iPhone alarm's Stop"; }
few() { local k; for k in 1 2 3; do shot $N-$1-$k; done; }
open_() { T 60 xcrun simctl launch --terminate-running-process "$DEVICE" $APP "$@" > /dev/null; sleep ${W:-10}; }
box() { xcrun simctl get_app_container "$DEVICE" $APP data; }
away() { front com.apple.Preferences; }
S=com.apple.Preferences

# The rings of Rulings 13 and 14 (12-31), filmed only around what they are to show: a film of our moving page is some 3 MB a second, one
# of seven minutes couldn't be published, and filming keeps the machine busy. What is not filmed is in the logs: the alarms iOS lists
# and the app keeps, second by second. clip FROM: a film from then on; noclip TO: until then.
clip() { until_s $(($1-4)); C=$((C+1)); say "film $N-$C"; xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=$d --force dist/$N-$C.mp4 > /dev/null 2>&1 & REC=$!; until_s $1; }
noclip() { until_s $1; kill -INT $REC; wait $REC; REC=; say "end $N-$C"; }
clear_() { trace; ctl up > /dev/null; front $APP; ctl stop > /dev/null; sleep 12; say "cleared"; }
down_() { ctl down > /dev/null; say "out of reach"; }
card_stop() { finger 'Button "Stop"'; say "Stop on the card"; }
its_stop() { alarm_stop; say "Stop on the alarm: $1"; }
back_() { ring his; until_s 60; touch_ 0.5 0.12 0.08; say "one touch"; until_s 65; down_; clip $1; until_s 140; ctl up > /dev/null; say "the Chumby back"; }   # filmed from $1
# Folded the banner is touched by its place, as soon as the app says it has put it up (the hand's look can take longer than it stays).
note_() { [ $POSE = folded ] || { hand notice "Chumby didn" 30; return; }
  local k f n; f="$(box)/Library/Caches/ring-trace.txt"; n=$(grep -c "page up" "$f")
  up_() { local q; for q in $(seq $1); do [ $(grep -c "page up" "$f") -gt $n ] && { say "the app says the page is up"; return 0; }; sleep 0.5; done; return 1; }
  for k in $(seq 200); do tail -3 "$f" | grep -q "notice: " && break; sleep 0.2; done; say "the notice is put up"; sleep 1.6
  touch_ 0.42 0.085 0.08; say "touched the notice"; up_ 16 && { sleep 3; return; }
  say "the page is not up: the notice again, from Notification Center"; sheet_; sleep 2; hand notice "Chumby didn" 20; up_ 16 || say "THE NOTICE DID NOT OPEN THE PAGE"; sleep 3; }
# What the Mac sends for the same ring, as it reaches his phone (12-31: the films had none of it): the payload of push.js ringNotify, by the
# simulator's own push, a file on this machine. The Mac's id for it (apns-collapse-id, "chumby-ring-<minute>") can't be given this way: iOS
# gives one of its own, so the phone's own quiet notice for the ring stays beside it in Notification Center, which on the phone it doesn't.
# mac_ TITLE BODY [no keys]
mac_() { local f=/tmp/mac-ring.json r c='"category":"CHUMBY_RING",'; [ -n "$3" ] && c=
  printf '{"aps":{"alert":{"title":"%s","body":"%s"},"thread-id":"chumby","interruption-level":"time-sensitive","sound":"default",%s"relevance-score":1},"alert":"chumby-ring","ring":{"id":"ci-%s","name":"Morning","sound":"Morning Mix","at":%s,"snoozed":false,"snooze":2}}' "$1" "$2" "$c" $AT $AT > $f
  r=$(T 30 xcrun simctl push "$DEVICE" $APP $f 2>&1); say "the Mac's push \"$1\": $(echo $r | tail -c 120)"; }
ringing_() { mac_ "Alarm ringing · $(date -r $AT '+%-I:%M %p')" "Morning · Morning Mix"; }
nag_() { mac_ "Ringing again · since $(date -r $AT '+%-I:%M %p')" "Morning · Use Stop or Snooze on the alarm" nokeys; }
stopped_() { local k; for k in $(seq 40); do awk '/CHUMBY rings/{x=0} /CHUMBY stop/{x=1} END{exit !x}' /tmp/ring-stand.log && break; sleep 0.5; done; say "the Chumby has stopped"; }
# This simulator can't be locked (12-31: "Timed out while waiting until the screen gets locked", and the film showed Settings). Notification
# Center pulled down over the app is the same list the Lock Screen has: the ring's card and its notices in it.
sheet_() { T 60 $D "$DEVICE" --display $(shown) path 0.35 0.003 0.05 0.35 0.75 0.35 1; say "Notification Center pulled down ($?)"; }
gone_() { C=0; case $x in
# jo. Just this once, folded, on a daily alarm of its own, 24 minutes off: ten minutes later, set by a finger; a picture while it saves (the
# stand answers after 6 s); then Home, and Alarms, where it is listed. The stand's log has what iOS lists and what the app keeps.
jo) AT=$(ctl new_far | python3 -c 'import json,sys;print(int(json.load(sys.stdin)["at"]))'); say "far rings at $(date -r $AT +%H:%M:%S)"
  W=14 open_ -tab 0; say "before"; shot_ $N-0-home
  xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=$d --force dist/$N.mp4 > /dev/null 2>&1 & REC=$!; sleep 3; say "film $N"
  touch_ 0.34 0.795 0.08; say "finger on Home's card"; sleep 4; shot_ $N-1-open; tap "Ten minutes later"; sleep 2; shot_ $N-2-later
  touch_ 0.897 0.381 0.08; say "finger on the check"; sleep 1.5; shot_ $N-3-saving; say "picture while it saves"; sleep 2; shot_ $N-4-saving; sleep 14; shot_ $N-5-home; say "set"
  W=14 open_ -tab 2; shot_ $N-6-alarms; say "listed"; sleep 8
  kill -INT $REC; wait $REC; REC=; say "end $N"; sleep 20;;
# i. Settings in front, nobody touches: the simulator's first alarm, thrown away. u. The page in front, not filmed: whether filming it is what
# makes the alarm late to be drawn.
i) ring his; away; until_s 150;;
u) ring his; until_s 245;;   # (opening the app counts as him for three minutes: the alarm is held till about 200 s)
# p. In reach, nobody there: the page gone at iOS's word, Home's card with its Stop; Stop there. t. Alarms behind the page, one touch at a
# minute: the alarm by five minutes; a touch brings the page back; Stop.
p) ring his; clip 0; noclip 30; clip 135; noclip 240; clip 255; card_stop; noclip 277;;
# w. The whole of a ring from another app, l. with Notification Center down: everything that says it rings (notice, card, the iPhone's alarm). w ends
# by the alarm's own Stop, l by a Stop on the Chumby.
w) ring his; away; clip 0; until_s 125; its_stop "from another app"; noclip 150;;
l) ring his; away; sheet_; clip 0; until_s 140; ctl stop; say "stopped on the Chumby"; noclip 155;;
# mp, mw, mx, ml: the Mac's pushes for the ring at 6 s and "Ringing again" at 65: the page up; another app in front; the same with the first
# at 12 s, when this simulator has the card up (on his phone the card comes 3 s after the minute, the push 6); Notification Center down. ms, mf: a push that
# comes late, 3 and 14 s after a Stop the Chumby has confirmed: from another app; on the page.
mp) ring his; clip 0; until_s 6; ringing_; until_s 65; nag_; noclip 78;;
mw|mx) ring his; away; clip 0; until_s $([ $x = mw ] && echo 6 || echo 12); ringing_; until_s 65; nag_; noclip 105;;
ml) ring his; away; sheet_; clip 0; until_s 6; ringing_; until_s 65; nag_; noclip 105;;
ms) ring his; away; clip 116; until_s 122; its_stop "from another app"; stopped_; sleep 3; nag_; sleep 11; nag_; sleep 9; noclip 0;;
mf) ring his; clip 20; until_s 25; slide; say "Stop on the page"; stopped_; sleep 3; ringing_; sleep 11; nag_; sleep 9; noclip 0;;
t) TAB=2; ring his; until_s 60; touch_ 0.5 0.12 0.08; say "one touch"; clip 235; until_s 320; touch_ 0.6 $([ $POSE = folded ] && echo 0.665 || echo 0.562) 0.08; say "a touch"; sleep 5; slide; say "Stop on the page"; sleep 10; noclip 0;;   # (beside "My alarms", on nothing: on an alarm's row it opened the editor first, and the page came 1.3 s after it; 12-31, upright)
# n. Out of reach from 75 s, the page still up: Home's card keeps a Stop; pressed; the ring's next at five minutes; Stop on it; quiet.
n) ring his; clip 71; down_; until_s 185; card_stop; noclip 207; clip 296; until_s 335; its_stop "the last"; noclip 350; clip 466; noclip 520;;   # (the last: the trying ends, five minutes from the press)
# nt. The same with Channels behind the page (Alarms has a Stop of its own on its card, seen 12-31 upright): how long no Stop is on the screen.
nt) TAB=1; ring his; clip 71; down_; noclip 175;;
# v. Out of reach, Stop on the page, twice (the slide takes up to 40 s to land, and the page is there for 50 after the touch: folded it was too late, 12-31); the Chumby back before the alarm that stayed: the kept Stop lands, and it never comes.
v) ring his; until_s 60; touch_ 0.5 0.12 0.08; until_s 150; touch_ 0.5 0.12 0.08; down_; clip 160; slide; say "Stop on the page"; sleep 12; slide; say "Stop on the page again"; noclip 212
  clip 246; ctl up > /dev/null; say "the Chumby back"; noclip 270; clip 296; noclip 325;;
# o. From another app: Stop on the alarm, then on the one that stayed.
o) ring his; away; until_s 98; down_; clip 160; its_stop "nothing answering"; noclip 182; clip 296; until_s 335; its_stop "the last"; noclip 350; until_s 525;;
# kr. Home's card, an alarm of the ring's own ten to twenty-five seconds off (the finger takes 2 to 16 s to land; 12-31, upright, it landed after the alarm): Stop, answered, and it never comes over "Stopping…". kx. The same with nothing
# answering: it rings within the minute; stopped, none is left.
kr) ring his; until_s 20; tap Close; clip 58; until_s 64; card_stop; noclip 115;;
kx) ring his; until_s 20; tap Close; until_s 52; down_; clip 58; until_s 64; card_stop; until_s 170; its_stop "the last"; noclip 182; until_s 330;;
# ks. The Chumby answers a Stop and rings on: one alarm, at the ring's own five minutes; stopped there, none is left.
ks) ring his; away; ctl stuck > /dev/null; clip 126; until_s 130; its_stop "the Chumby rings on"; noclip 158; clip 296; until_s 335; its_stop "the last"; noclip 350; until_s 400;;
# kn. The same, and the notice that says so is touched: the app opens on the ringing page, with its Stop.
kn) ring his; away; ctl stuck > /dev/null; clip 126; until_s 130; its_stop "the Chumby rings on"; note_; say "the page is $(tail -1 "$(box)/Library/Caches/ring-trace.txt")"; sleep 12; noclip 0;;
# sn. Out of reach, not yet known to Home (it says so after 25 s): Snooze on its card says it can't reach the Chumby, and the iPhone's alarms
# keep their times. Stop pressed while it still says "Snoozing…" (15 s): it takes; one alarm stays, stopped there, and none is left.
sn) ring his; until_s 20; tap Close; clip 40; until_s 42; down_; until_s 45; finger 'Button "Snooze"'; say "Snooze on the card"; sleep 3; card_stop; noclip 82; clip 88; until_s 130; its_stop "the last"; noclip 146; until_s 330;;
# x. One touch, then out of reach; the Chumby back while the iPhone's alarm sounds, nobody touching (12-31: that took the alarm down): it
# sounds on; then a touch gives the page back. y, z. Back the same way, then stopped, or snoozed, on the Chumby itself: the alarm goes.
# h. Stopped on the Chumby itself, the page up.
x) back_ 85; until_s 175; touch_ 0.9 0.4 0.08; say "a touch"; sleep 15; noclip 0;;   # (beside the Chumby, on nothing)
y) back_ 115; until_s 160; ctl stop; say "stopped on the Chumby"; noclip 180; until_s 330;;
z) back_ 115; until_s 160; ctl snooze; say "snoozed on the Chumby"; noclip 180; until_s 230;;
h) ring his; until_s 60; touch_ 0.5 0.12 0.08; clip 96; until_s 100; ctl stop; noclip 125; clip 296; noclip 312;;
esac; clear_; }

scene_() { local x=${1%%-*} P=${1#*-}; [ $P = $1 ] && P=up; pose $P; N=db-$x-$P; say "SCENE $1"
# (B, S: b and s below, among the scenes of a run that films the others)
case $x in B) x=b; N=b-$P;; S) x=s; N=s-$P;; *) [ "$PART" = gone ] && { gone_; return; };; esac
case $x in
# a. The app in front, touched a minute in: Stop slid at 2:10. Upright, past the second backup's time (5 min), all quiet.
a) ring his; film $N; shots 6 40; until_s 60; touch_ 0.5 0.12 0.08; shots 92; until_s 128; slide; few stopping; shots 150; [ $P = up ] && shots 250 312; cut_;;
# c. In another app: the iPhone's alarm, its Stop. d. Opened as it sounds. e. Put away.
c) ring his; away; film $N; until_s 91; shots 95; until_s $((100+M)); alarm_stop; few stopping; shots 125 160; cut_;;
# i, j. In another app, and nobody touches: the iPhone's alarm left to ring to three minutes. Two rings, the first and the second this
# simulator draws. No picture is taken: iOS clears the top of the screen for one, and the alarm's banner with it.
i|j) ring his; away; film $N; until_s 180; cut_;;
d) ring his; away; film $N; until_s 95; front $APP; few opened; until_s 125; slide; few stopping; shots 145; cut_;;
e) ring his; film $N; until_s 60; touch_ 0.5 0.12 0.08; until_s 100; away; shots 104 162; alarm_stop; few stopping; shots 185; cut_;;
# g. A second ring three minutes after the first, the first never stopped.
g) ring two; film $N; shots 6 92; until_s 100; away; until_s 190; front $APP; shots 194; slide; few stopping; shots 206 243 280; cut_;;
# q. The app ended before the ring.
q) ring his; away; until_s -20; xcrun simctl terminate "$DEVICE" $APP; say "app ended"; film $N; until_s 91; shots 95; until_s 104; alarm_stop; few stopping; shots 130 180 312; cut_;;
# h. Stopped on the Chumby itself 100 s in; past the second backup's time.
h) ring his; film $N; shots 6; until_s 60; touch_ 0.5 0.12 0.08; shots 80; until_s 100; ctl stop; few over; shots 105 130 170 312; cut_;;
# t. One touch a minute in, then nobody: the iPhone's alarm by 5 min. A touch then gives the page back, and Stop. x. The same with
# the Chumby and the Mac out of reach from just after the touch.
t) ring his; film $N; until_s 60; touch_ 0.5 0.12 0.08; say "one touch"; shots 180 240 270 302; touch_ 0.5 0.5 0.08; say "a touch"; few back; sleep 3; slide; few stopping; shots 335; cut_;;
x) ring his; film $N; until_s 60; touch_ 0.5 0.12 0.08; say "one touch"; until_s 65; ctl down; shots 80 95 110 125 140 155; ctl up; cut_;;
# n. The app left open with nobody there, then everything out of reach: Stop on the iPhone's alarm, a minute, two; the second backup, never
# stopped, comes at 5 min; Stop, and three minutes with nothing. o. The same from another app.
n) ring his; film $N; until_s 160; ctl down; until_s 170; shot $N-up; alarm_stop; few stopping; shots 180 230 290 304; until_s $((308+M)); alarm_stop; few stopping2; shots 370 430 495; ctl up; cut_;;
o) ring his; away; film $N; until_s 98; ctl look > /dev/null; ctl down; until_s 108; shot $N-up; alarm_stop; few stopping; shots 118 168 228 280 304; until_s 308; alarm_stop; few stopping2; shots 370 430 495; ctl up; cut_;;
# p. Left open with nobody there, the iPhone's alarm up over it (untouched, u): one short touch on Stop on Home's ringing card. m. Held 0.8 s.
p) [ "$PART" = old364 ] && T 400 xcrun simctl install "$DEVICE" "$OLD"
  ring his; film $N; if [ "$PART" = old364 ]; then until_s 190; slide; sleep 3; elif [ "$PART" = page ]; then until_s 265; else until_s $((212+M/2)); shot $N-before; fi; finger 'Button "Stop"'; few stopping; shots 235; cut_;;
# pp. The page left up under the iPhone's alarm (12-31, the app isn't made inactive by it): Stop slid on the page beneath it, no pictures.
pp) ring his; film $N; until_s 265; say "the page is $(tail -1 "$(box)/Library/Caches/ring-trace.txt")"; slide; sleep 20; cut_;;
m) ring his; film $N; until_s 212; shot $N-before; finger 'Button "Stop"' 0.8; few stopping; shots 235; cut_;;
# v. The Chumby out of reach with the page up and his hand on it: Stop there, touched again as it is tried; the iPhone's alarm, its
# Stop; the Chumby back.
v) ring his; film $N; until_s 60; touch_ 0.5 0.12 0.08; until_s 150; touch_ 0.5 0.12 0.08; until_s 170; ctl down; until_s 184; slide; say "Stop on the page, nothing answering"; sleep 6; touch_ 0.5 0.12 0.08; sleep 8; touch_ 0.5 0.12 0.08
  until_s 300; alarm_stop; say "Stop on the iPhone alarm"; until_s 330; ctl up; until_s 350; cut_;;
# k. The page closed by him, then Stop on Home's card.
k) ring his; film $N; shots 8; until_s 20; tap "Close"; sleep 4; shot $N-home; finger 'Button "Stop"'; few stopping; shots 50 100; cut_;;
# b. Alarms lost under 364, this build put over it and opened: the alarm set again sounds; Stop, and quiet.
b) ctl new_soon > /tmp/soon; AT=$(python3 -c 'import json;print(int(json.load(open("/tmp/soon"))["at"]))'); say "soon rings at $(date -r $AT +%H:%M:%S)"
  T 400 xcrun simctl install "$DEVICE" "$OLD"; W=16 open_ -tab 0
  # (12-30: the launch that takes them away once ran into its limit, and nothing was gone: it is tried until the app itself has said so)
  for k in 1 2 3; do : > "$(box)/Documents/ci-lose"; sleep 8; grep "MAC test alarms taken away" /tmp/ring-stand.log | awk -v t=$((AT-400)) '$1>t' | grep -q . && break; W=16 open_ -tab 0; done
  W=16 open_ -tab 0; say "364 opened again over what iOS has left: $(grep "ALARMS iOS" /tmp/ring-stand.log | tail -1 | cut -d' ' -f3-10)"
  T 400 xcrun simctl install "$DEVICE" "$NEW"; W=16 open_ -tab 0; say "the new build opened: $(grep "ALARMS iOS" /tmp/ring-stand.log | tail -1 | cut -d' ' -f3-10)"
  away; film $N; until_s 91; shots 95; until_s $((104+M/2)); alarm_stop; few stopping; shots 160 200; cut_;;
# r. The Mac's quiet push with this build and its alarms lost, the app not opened: in the background, ended by the system, ended by him.
# (the simulator refuses a push with nothing to show: here it has words, and the same rest)
r) T 400 xcrun simctl install "$DEVICE" "$HOOK"
  AT=$(ctl new_far | python3 -c 'import json,sys;print(int(json.load(sys.stdin)["at"]))'); say "far rings at $(date -r $AT +%H:%M:%S)"; W=16 open_ -tab 0
  words() { local n=$(date +%s); printf '{"aps":{%s"content-available":1},"plan":{"at":%s,"from":%s,"until":%s,"rings":[{"at":%s,"name":"Morning","sound":"Morning Mix"}],"escalate":[240,60]}}' "$1" $n $((AT-60)) $((AT+60)) $AT; }
  push() { words "$2" > /tmp/p.json; local o; o=$(xcrun simctl push "$DEVICE" $APP /tmp/p.json 2>&1); say "push: $1 ($?) $(echo $o | tail -c 400)"; sleep 40; say "after push, pid $(pid_)"; }
  pid_() { xcrun simctl spawn "$DEVICE" launchctl list | grep "UIKitApplication:$APP" | awk '{print $1}'; }
  lost() { : > "$(box)/Documents/ci-lose"; sleep 5; say "alarms taken away"; }
  SHOW='"alert":{"title":"Test","body":"Test"},'
  away; sleep 3; lost; words > "$(box)/Documents/ci-push.json"; say "handed to the app's own handler, in the background"; sleep 20
  lost; push "nothing to show" ""; lost; push "with words, in the background" "$SHOW"
  lost; sleep 45; push "with words, suspended" "$SHOW"
  W=8 open_ -tab 0; away; sleep 2; lost; kill -9 $(pid_); sleep 5; push "with words, ended by the system" "$SHOW"
  W=8 open_ -tab 0; away; sleep 2; lost; xcrun simctl terminate "$DEVICE" $APP; sleep 5; push "with words, app ended" "$SHOW"
  W=16 open_ -tab 0; say "opened"; T 400 xcrun simctl install "$DEVICE" "$NEW"; W=12 open_ -tab 0; trace;;
# s. The Backup alarm's own line in Alarms. 1: iOS's alarms taken away, the app left and come back to (they are set again): the line
# while that runs. 2: iOS refuses new ones too: the line says which isn't set. 3: iOS takes them again, come back to: it goes by itself.
s) xcrun simctl install "$DEVICE" "$HOOK"; ctl new_far > /dev/null; DOC=$(box)/Documents; rm -f $DOC/ci-refuse; X=0.5; [ $P = folded ] && X=0.4
  open_ -tab 2; for k in 1 2 3 4 5 6 7; do T 20 $D "$DEVICE" drag $X 0.75 $X 0.25 0.15; sleep 0.7; done; sleep 2
  words() { spot x > /dev/null; say "$1: $(grep -o -E '(Next: |Not set for |Rings full)[^"]*' dist/$N-spots.txt | head -1)"; shot $N-$2; }
  xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=$d --force dist/$N.mp4 > /dev/null 2>&1 & REC=$!
  sleep 2; words "as it is" 0; : > $DOC/ci-lose; sleep 4; words "taken away, app in front" 1
  : > $DOC/ci-refuse; : > $DOC/ci-lose; sleep 8; words "taken away, and iOS refuses" 2
  rm -f $DOC/ci-refuse; sleep 12; words "iOS takes them again" 3
  away; sleep 6; front $APP; sleep 6; words "come back to" 5
  kill -INT $REC; wait $REC; say "end $N"; trace;;
# w. Build 364, iOS's alarms taken away: the Backup alarm switched off, five seconds, on. Then the same flipped at once.
w) T 400 xcrun simctl install "$DEVICE" "$OLD"; ctl new_far > /dev/null; DOC=$(box)/Documents; rm -f $DOC/ci-refuse; X=0.5; [ $P = folded ] && X=0.4
  open_ -tab 2; for k in 1 2 3 4 5 6 7; do T 60 $D "$DEVICE" --display $(shown) drag $X 0.75 $X 0.25 0.15; sleep 0.7; done; sleep 2
  xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=$d --force dist/$N.mp4 > /dev/null 2>&1 & REC=$!
  # (the card is shorter with it off, and the switch stands lower: its place is read again before each press. Folded, the tree's
  # own heights were the picture's on 12-30 and larger, as upright, on 12-31: a tab bar said to run past the foot tells which.)
  place() { if [ $P = folded ] && spot x > /dev/null; ! awk '/RadioButton/ && $2 > 1 { f = 1 } END { exit !f }' dist/$N-spots.txt && [ $P = folded ]; then spot x > /dev/null; Y=$(grep -m1 'Backup alarm' dist/$N-spots.txt | cut -d" " -f2); else Y=$(spot 'Backup alarm' | cut -d" " -f2); fi; say "the switch at $XX $Y: $(grep -m1 -o 'Backup alarm.*' dist/$N-spots.txt)"; }
  sleep 2; XX=0.709; [ $P = up ] && XX=0.893; place
  : > $DOC/ci-lose; sleep 6; shot $N-lost; say "taken away"
  touch_ $XX $Y 0.08; sleep 5; shot $N-off; place; touch_ $XX $Y 0.08; say "ON pressed"; sleep 12; shot $N-on; place; say "off, 5 s, on"; cp /tmp/ring-stand.log ring-stand-$PART.log; up_ ring-stand-$PART.log
  : > $DOC/ci-lose; sleep 6; say "taken away again"; place
  T 90 $D "$DEVICE" --display $(shown) touch $XX $Y 0.05 & local one=$!; T 90 $D "$DEVICE" --display $(shown) touch $XX $Y 0.05; wait $one; sleep 10; shot $N-flip; say "flipped at once"
  kill -INT $REC; wait $REC; say "end $N"; trace;;
# y. Real fingers on everything else (the window's own watcher takes nothing): a switch, the time wheel, a tab, with no ring and with one
# on; then the swipe back.
y) rm -f "$(box)/Library/Caches/tab-log.txt"; AT=$(ctl new_acts | python3 -c 'import json,sys;print(int(json.load(sys.stdin)["at"]))'); say "acts rings at $(date -r $AT +%H:%M:%S)"
  at() { grep "^$1 " "$(box)/Library/Caches/back-at.txt" | sed -n "${2:-1}p" | awk '{print $(NF-1), $NF}'; }
  acts() {
    finger '(CheckBox|Switch|Button).*"On"' 0.08 2; sleep 3.5; shot $N-$1-switch-off; finger '(CheckBox|Switch|Button).*"On"' 0.08 2; sleep 3.5; shot $N-$1-switch-on
    finger '"[^"]*Later' 0.08; sleep 3; shot $N-$1-editor
    local w; w=$(spot "o’clock|o'clock|[Hh]ours|Picker|Slider|Incrementor"); say "wheel at $w"
    [ -n "$w" ] && T 30 $D "$DEVICE" path $(python3 -c "
x,y,w,h=map(float,'$w'.split()); print('%.4f %.4f 0.05 %.4f %.4f 0.35 0'%(x,y,x,y-0.09))"); sleep 2; shot $N-$1-wheel
    local c; c=$(at close); say "Cancel at $c"; [ -n "$c" ] && touch_ $c 0.08; sleep 2.5; shot $N-$1-cancelled
    # the sheet may ask first
    finger '"Discard[^"]*"|"Don.t Save"' 0.08; sleep 1.5
    local t; t=$(at tab 4); touch_ $t 0.08; sleep 1.5; shot $N-$1-tab4; t=$(at tab 3); touch_ $t 0.08; sleep 1.5; shot $N-$1-tab3; say "tabs"
  }
  W=9 open_ -tab 2 -findBack YES; xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=$d --force dist/$N.mp4 > /dev/null 2>&1 & REC=$!
  sleep 2; acts quiet; until_s 9; shot $N-ring; tap "Close"; sleep 2; acts ringing; ctl stop > /dev/null; sleep 5
  W=9 open_ -tab 2 -pose calsettings -findBack YES; shot $N-pushed; T 30 $D "$DEVICE" drag 0.004 0.5 0.8 0.5 0.3; sleep 2; shot $N-swiped; say "swiped back"
  kill -INT $REC; wait $REC; say "end $N"; trace;;
# z. A tab tapped again by a thumb that rolls (the 12-29 run), on Alarms and Sounds.
z) for q in "alarms 2 3" "sounds 3 4"; do set -- $q; N=z-$1-$P
    scene live; open_ -tab $2 -findBack YES; sleep 2; C=$(box)/Library/Caches; XY=$(grep '^tab ' $C/back-at.txt | sed -n "$3p" | awk '{print $3, $4}'); WH=$(grep '^window' $C/back-at.txt | tr x ' ' | awk '{print $2, $3}'); say "$N tab at $XY ($WH)"
    rm -f $C/tab-log.txt; mark() { echo "$(python3 -c 'import time;print("%.2f"%time.time())') $*" >> $C/tab-log.txt; }
    X=0.5; [ $P = folded ] && X=0.4; [ $P = flat ] && X=0.7
    down() { $D "$DEVICE" drag $X 0.75 $X 0.3 0.12; sleep 0.9; $D "$DEVICE" drag $X 0.75 $X 0.3 0.12; sleep ${1:-1.6}; }
    for r in "10 0.07" "20 0.18"; do down; mark "PRESS roll $r"; $D "$DEVICE" path $(python3 -c "
x,y,w,h,r,s=map(float,'$XY $WH $r'.split()); k=r*0.7071
print(x,y,0.03,x-k/w,y-k/h,s,0)"); sleep 2.6; done
    down 0.05; mark "PRESS while running"; touch_ $XY 0.08; sleep 2.6; mark END; cp $C/tab-log.txt dist/$N-tab-log.txt; say "end $N"
  done; scene aringrun;;
esac; }
NEW=$PWD/build-sim/Build/Products/Release-iphonesimulator/Chumby.app; OLD=$PWD/../old/build-sim/Build/Products/Release-iphonesimulator/Chumby.app; HOOK=$PWD/../hook/build-sim/Build/Products/Release-iphonesimulator/Chumby.app
# In these two runs the banner is left alone for a minute at least before a press, and iOS's own log is kept whole.
FULL=0; case $PART in oslog|old364|page|gone) FULL=1;; esac; [ $FULL = 1 ] && M=60 || M=0
# What iOS itself writes about alarms, all of it, set and cancel too, as it happens; and every second whether the app's process is there, the
# machine's load, whether it films, and how much log there is (12-31: what makes an alarm late to be drawn).
if [ $FULL = 1 ]; then
  xcrun simctl spawn "$DEVICE" log stream --level debug --style compact --predicate 'process == "mobiletimerd" OR subsystem CONTAINS[c] "AlarmKit"' > dist/os-all.log 2>&1 & STREAM=$!
  ( while sleep 1; do echo "$(date +%H:%M:%S) $(pgrep -f 'Chumby.app/Chumby' | tr '\n' ' ')| $(pgrep -lf 'ClockAngel|WidgetRenderer|chronod' | sed 's/ .*\// /' | tr '\n' ' ')| load $(sysctl -n vm.loadavg | tr -d '{}') | film $(pgrep -f 'simctl io.*recordVideo' > /dev/null && echo on || echo off) | log lines $(wc -l < dist/os-all.log)"; done > dist/pids.txt ) & PIDS=$!
fi
# Notices too, as on his phone (12-31: in some runs iOS's question was answered, in others never put, and a whole pass was filmed without).
# The app is made to ask again by its launch, the question is answered as it stands on the screen, and the app's own word on its settings
# decides whether it worked. A picture of each try is published.
notes_on() { local l; l=$(grep "MAC settings show previews" /tmp/ring-stand.log | grep -v FILM | tail -1); [ -n "$l" ] && ! echo "$l" | grep -qE "not asked|-> denied"; }
notes_() {
  local k; for k in 1 2 3 4; do
    notes_on && break
    xcrun simctl terminate "$DEVICE" $APP; T 60 xcrun simctl launch "$DEVICE" $APP -tab 0 -notifyAsked NO > /dev/null; sleep $((10+5*k)); shot notes-$k; up_ dist/notes-$k.png
    tap "Allow" || { [ $k = 1 ] || hand press Allow; } ; [ $k -ge 3 ] && T 30 $D "$DEVICE" --display $(shown) touch $([ $k = 3 ] && echo 0.62 0.6 || echo 0.567 0.574) 0.08; sleep 3; W=14 open_ -tab 0
    say "asked for notices, try $k"
  done; notes_on && say "NOTICES ON" || say "NOTICES OFF"
}
up_() { gh release upload ${REL:-alarm-1230} "$@" --clobber; }
permit duo; on || { cp /tmp/ring-stand.log dist/; echo "NO PERMISSION: nothing filmed"; exit 1; }
[ "$PART" = gone ] && notes_
RUN=1
for x in "$@"; do
  scene_ $x; cp /tmp/ring-stand.log dist/ring-stand-${GITHUB_REF_NAME#alarm-}.log; up_ dist/ring-stand-${GITHUB_REF_NAME#alarm-}.log
  if [ $FULL = 1 ]; then
    xcrun simctl spawn "$DEVICE" log show --start "$(date -r $((AT+80)) '+%Y-%m-%d %H:%M:%S')" --style compact --predicate 'process == "SpringBoard" AND (eventMessage CONTAINS[c] "alarm" OR eventMessage CONTAINS[c] "aperture" OR eventMessage CONTAINS[c] "activity")' 2>/dev/null | cut -c1-400 | tail -8000 > dist/os-screen-$x.log
    # (and what it did with the app's own notices, from the ring's minute on)
    xcrun simctl spawn "$DEVICE" log show --start "$(date -r $((AT-5)) '+%Y-%m-%d %H:%M:%S')" --style compact --predicate 'process == "SpringBoard" AND subsystem CONTAINS[c] "UserNotif" AND eventMessage CONTAINS[c] "chumby"' 2>/dev/null | cut -c1-300 | head -3000 > dist/os-note-$x.log
    cp dist/os-all.log os-all.log; cp dist/pids.txt pids.txt; zip -qj os-${GITHUB_REF_NAME#alarm-}-$x.zip os-all.log pids.txt dist/os-screen-$x.log dist/os-note-$x.log; up_ os-${GITHUB_REF_NAME#alarm-}-$x.zip
  fi
  [ "$PART" = old364 ] && mv dist/$N.mp4 dist/${GITHUB_REF_NAME#alarm-}-$N.mp4   # (never over the new build's)
  for f in dist/*.mp4; do [ -f $f ] && up_ $f && rm $f; done
done
[ $FULL = 1 ] && kill $STREAM $PIDS 2>/dev/null; cp /tmp/mock.log dist/mock.log; trace
xcrun simctl spawn "$DEVICE" log show --last 90m --style compact --predicate 'process == "mobiletimerd"' 2>/dev/null | grep -i -E "alert|due|dismiss" | cut -c1-220 | tail -1500 > dist/os-alarms.log
ls -l dist
# A run that filmed nothing is a failure, never a success.
grep -q "FILM end" dist/ring-stand.log
