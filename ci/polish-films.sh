#!/bin/bash
# What jumps, what is slow and what is asked, filmed on this branch alone (alarm-1231-polish): polish-films.sh POSTURE...
# Each film's name is NAME-POSTURE; every one starts the app afresh from a pose of its own (ChumbyModel.pose).
set +e
mkdir -p dist; date; exec > >(tee dist/sim.log) 2>&1
rm -f /tmp/ring-stand.log; nohup node ci/mock-chumby.js > /tmp/mock.log 2>&1 &
sleep 2
APP=local.macpro.Chumby; H=http://127.0.0.1:9000
T() { local lim=$1; shift; "$@" & local p=$!; ( sleep $lim; kill -9 $p 2>/dev/null && echo "TIMED OUT ($lim s): $*" ) & local w=$!; wait $p; local r=$?; kill $w 2>/dev/null; return $r; }
say() { echo "== $(date +%H:%M:%S) $*"; python3 -c "import sys,time;print('%.2f'%time.time(),time.strftime('%H:%M:%S'),'FILM',*sys.argv[1:])" "$*" >> /tmp/ring-stand.log; }
DEVICE=$(xcrun simctl list devices available -j | jq -r '[.devices[][] | select(.name | test("^iPhone"))] | (map(select(.name | test("Duo"))) + .)[0].udid')
xcrun simctl boot "$DEVICE"; xcrun simctl bootstatus "$DEVICE" -b
T 400 xcrun simctl install "$DEVICE" build-sim/Build/Products/Release-iphonesimulator/Chumby.app
git clone -q https://github.com/ChrisThoma/devicehubctl.git /tmp/dh && (cd /tmp/dh && git checkout -q 3e58be2932794e47ee533ef2b992753bfc1c7337 && swift build -c release 2>&1 | tail -1)
D=/tmp/dh/.build/release/devicehubctl
open "$(dirname "$(xcode-select -p)")/Applications/DeviceHub.app" --args -CurrentDeviceUDID "$DEVICE"; sleep 20
xcrun simctl status_bar "$DEVICE" override --time 9:41 --batteryState discharging --batteryLevel 100
$D "$DEVICE" pose closed; sleep 5; d=1; POSE=folded
pose() {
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
open_() { T 60 xcrun simctl launch --terminate-running-process "$DEVICE" $APP "$@" > /dev/null; }
end_() { kill -INT $REC; wait $REC; say "end $N"; }
# name, scene, tab, pose, seconds from the launch; anything more goes to the app
film() { N=$1-$POSE; say "film $N"; xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=$d --force dist/$N.mp4 > /dev/null 2>&1 & REC=$!; sleep 3
  open_ -address $H/$2 -tab $3 -pose $4 -swipeLog YES "${@:6}"; sleep $5; end_
  cp "$(xcrun simctl get_app_container "$DEVICE" $APP data)/Library/Caches/swipe-log.txt" dist/$N-swipe.txt 2>/dev/null; }
# name, scene, tab, pose, seconds: one picture
still() { open_ -address $H/$2 -tab $3 -pose $4 "${@:6}"; sleep $5; T 60 xcrun simctl io "$DEVICE" screenshot --display=$d dist/$1-$POSE${M:+-$M}.png > /dev/null 2>&1; say "still $1-$POSE${M:+-$M}"; }
tap() { T 40 $D "$DEVICE" tap "$1" > /dev/null 2>&1 && say "tapped $1" || { say "no $1 to tap"; return 1; }; }
inner() { [ $POSE = folded ] && echo outer || echo inner; }
# the first thing on the screen whose name starts so (and is a ROLE), pressed by its whole name
press() { local L; T 60 $D "$DEVICE" --display $(inner) spots > /tmp/spots.txt 2>&1; L=$(grep -m1 -oE "${2:-[A-Za-z]+} \"$1[^\"]*\"" /tmp/spots.txt | cut -d'"' -f2)
  [ -n "$L" ] || { say "nothing named $1"; cut -c1-90 /tmp/spots.txt; return 1; }; T 40 $D "$DEVICE" tap "$L" > /dev/null 2>&1; say "pressed $L"; }
# a question asked from a page, and its box
ask() { still $1-before $2 $3 $4 ${7:-9}; tap "$5"; sleep 1.5; T 60 xcrun simctl io "$DEVICE" screenshot --display=$d dist/$1-$POSE.png > /dev/null 2>&1; say "asked $1"; }
push() { printf '%s' "$1" > /tmp/p.json; xcrun simctl push "$DEVICE" $APP /tmp/p.json; }

# The ringing card with nothing answering (12-31), beside itself in reach: light and dark, its Stop pressed, still tried, given up;
# the same card on the Alarms tab; and one film over the change, for its height. (No iPhone alarm here: no permission is given.)
pics() { local a; for a in light dark; do xcrun simctl ui "$DEVICE" appearance $a; sleep 2; T 60 xcrun simctl io "$DEVICE" screenshot --display=$d dist/card-$1-$POSE-$a.png > /dev/null 2>&1; done; xcrun simctl ui "$DEVICE" appearance light; say "still card-$1-$POSE"; }
pic() { T 60 xcrun simctl io "$DEVICE" screenshot --display=$d dist/card-$1-$POSE-$2.png > /dev/null 2>&1; say "still card-$1-$POSE-$2"; }
# One ring, one text size throughout (12-31: changed in the middle of a ring, the card keeps the taller size till its end). card: the four
# states on Home, the change to out of reach and the press on film, and the Alarms tab's. card big: the same at the largest text he can
# choose without the accessibility sizes, without the five minutes to giving up.
card() {
  local AT b=$1; xcrun simctl ui "$DEVICE" content_size $([ -n "$b" ] && echo extra-extra-extra-large || echo large); sleep 3
  AT=$(curl -s "$H/aringrun/ctl?new_his" | python3 -c 'import json,sys;print(int(json.load(sys.stdin)["at"]))')
  open_ -address $H/aringrun -tab 0 -notifyAsked YES; sleep $(( AT + 9 - $(date +%s) ))
  tap Close; sleep 3; pics ${b}reach
  N=card$b-$POSE; say "film $N"; xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=$d --force dist/$N.mp4 > /dev/null 2>&1 & REC=$!; sleep 3
  curl -s "$H/aringrun/ctl?down" > /dev/null; say "out of reach"; sleep 34
  pics ${b}away; tap Stop; local AT2=$(date +%s); sleep 8; end_; pics ${b}trying
  [ -z "$b" ] && { sleep $(( AT2 + 312 - $(date +%s) )); pics givenup; }
  # (upright the tab bar's names can't be tapped by name, 12-31: its place, as drawn)
  tap Alarms || { [ $P = up ] && T 60 $D "$DEVICE" --display inner touch 0.5 0.947 0.08 && say "touched Alarms"; }; sleep 3; pics ${b}alarms
  [ -z "$b" ] && { tap Stop; sleep 6; pics alarmspressed; }
  curl -s "$H/aringrun/ctl?up" > /dev/null; sleep 12; curl -s "$H/aringrun/ctl?stop" > /dev/null; sleep 6
  cp /tmp/ring-stand.log dist/; (cd dist && zip -q ../card$b-$POSE.zip card-*$POSE*.png ring-stand.log && rm -f card-*$POSE*.png); gh release upload alarm-1230 card$b-$POSE.zip dist/$N.mp4 --clobber
}
# The key pressed, in reach (12-31): "Snoozing…" and "Stopping…" on the key itself. Pictures with an answer that takes 17 s, on Home, on the
# snoozed card and in Alarms; two films with the usual 2.5 s, press to confirmed. keys big: the pictures at the largest size.
ringing() { AT=$(curl -s "$H/aringrun/ctl?new_${2:-his}" | python3 -c 'import json,sys;print(int(json.load(sys.stdin)["at"]))'); open_ -address $H/aringrun -tab $1 -notifyAsked YES; sleep $(( AT + 8 - $(date +%s) )); tap Close; sleep 3; }
over() { curl -s "$H/aringrun/ctl?stop" > /dev/null; sleep 5; }
keys() {
  local AT b=$1 t; xcrun simctl ui "$DEVICE" content_size $([ -n "$b" ] && echo extra-extra-extra-large || echo large); sleep 3
  [ "$PART" = move ] || for t in 0 2; do
    # (one ring for each "Snoozing…": the dark one came too late three times of four, 12-31)
    ringing $t; pics ${b}k$t-ringing; xcrun simctl ui "$DEVICE" appearance dark; sleep 2; curl -s "$H/aringrun/ctl?slow" > /dev/null; tap Snooze; pic ${b}k$t-snoozing dark; sleep 16; over
    xcrun simctl ui "$DEVICE" appearance light; ringing $t; curl -s "$H/aringrun/ctl?slow" > /dev/null; tap Snooze; pic ${b}k$t-snoozing light; sleep 18; pics ${b}k$t-snoozed
    tap Stop; pics ${b}k$t-snoozed-stopping; sleep 14; over; ringing $t; curl -s "$H/aringrun/ctl?slow" > /dev/null; tap Stop; pics ${b}k$t-stopping; sleep 14; over
  done
  # a long name, as from a work calendar
  [ "$PART" = move ] || for t in 0 2; do ringing $t long; pics ${b}k$t-long; tap Snooze; sleep 8; pics ${b}k$t-longsnoozed; over; done
  [ -z "$b" ] && [ -z "$STILLS" ] && for t in stop ended snooze; do   # (ended: by the Chumby itself)
    ringing 0; N=$PART-$t-$POSE; say "film $N"; xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=$d --force dist/$N.mp4 > /dev/null 2>&1 & REC=$!; sleep 3
    [ $t = snooze ] && { tap Snooze; sleep 8; }; if [ $t = ended ]; then curl -s "$H/aringrun/ctl?stop" > /dev/null; say "ended on the Chumby"; sleep 5; else tap Stop; fi; sleep 7; end_; over; gh release upload alarm-1230 dist/$N.mp4 --clobber
  done
  [ "$PART" = move ] && return
  cp /tmp/ring-stand.log dist/; (cd dist && zip -q ../keys2$b-$POSE.zip card-*$POSE*.png ring-stand.log && rm -f card-*$POSE*.png); gh release upload alarm-1230 keys2$b-$POSE.zip --clobber
}
if [ "$PART" = move ]; then for P in "$@"; do pose $P; keys; done; rm -f dist/*.mp4; ls -l dist; grep -q "end move-ended" dist/ring-stand.log; exit; fi
if [ "$PART" = keys ]; then for P in "$@"; do pose $P; STILLS=1; keys; keys big; done; rm -f dist/*.mp4; ls -l dist; grep -q "still card-k0-stopping" dist/ring-stand.log; exit; fi
if [ "$PART" = card ]; then for P in "$@"; do pose $P; card; [ $P = folded ] && card big; done; rm -f dist/*.mp4; ls -l dist; grep -q "still card-away" dist/ring-stand.log; exit; fi

# The changes of 12-31, 1:48 to 2:06 AM, never filmed. The editor (an own alarm) and Just this once (a calendar alarm with a long name),
# opened, changed, saved, cancelled, the keyboard up; then Tinker after the keyboard; then "Back to" as its card closes. Open flat first.
snap() { T 60 xcrun simctl io "$DEVICE" screenshot --display=$d dist/$1-$POSE.png > /dev/null 2>&1; say "still $1-$POSE"; }
rec() { N=$1-$POSE; say "film $N"; xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=$d --force dist/$N.mp4 > /dev/null 2>&1 & REC=$!; sleep 3; }
far() { curl -s "$H/aringrun/ctl?new_longfar" > /dev/null; }
send() { cp /tmp/ring-stand.log dist/; for f in dist/*-$POSE.mp4; do [ -f $f ] && gh release upload alarm-1230 $f --clobber && rm $f; done
  (cd dist && zip -qr ../five-$POSE.zip . -i '*.png' '*-swipe.txt' 'ring-stand.log' '*-spots.txt'); gh release upload alarm-1230 five-$POSE.zip --clobber; }
for P in "$@"; do
  pose $P; rm -f dist/*.png
  for M in light dark; do xcrun simctl ui "$DEVICE" appearance $M; far; still editor aringrun 2 editor 10; still editornew live 2 editornew 10; far; still justonce aringrun 0 justonce 11; done; M=; xcrun simctl ui "$DEVICE" appearance light
  send
  # the editor: the field touched (the keyboard up), Cancel; the wheel turned and saved
  far; rec editor; open_ -address $H/aringrun -tab 2 -pose editor; sleep 9; snap editor-open
  T 60 $D "$DEVICE" --display $(inner) spots > dist/editor-$P-spots.txt 2>&1; press Morning TextField || press Optional || tap Label; sleep 3; snap editor-keyboard
  tap Done || tap done || tap return; sleep 2; snap editor-keyboard-gone; tap Cancel; sleep 1; snap editor-cancel; press Discard; sleep 4; snap editor-cancelled; end_
  film editsave late3$P 2 editsavedemo 22
  # Just this once: ten minutes later and Set; five minutes later and Cancel
  far; rec justonce; open_ -address $H/aringrun -tab 0 -pose justonce; sleep 10; snap justonce-open; T 60 $D "$DEVICE" --display $(inner) spots > dist/justonce-$P-spots.txt 2>&1
  tap "Ten minutes later"; sleep 2; snap justonce-changed; tap Set; sleep 1; snap justonce-setting; sleep 7; snap justonce-set; end_
  far; rec justcancel; open_ -address $H/aringrun -tab 0 -pose justonce; sleep 10; tap "Five minutes later"; sleep 2; tap Cancel; sleep 3; snap justonce-cancelled; end_
  send
done
for P in "$@"; do pose $P; rm -f dist/*.png; film typing live 4 typing 22; film backusual livepin$P 0 backusualdemo 34; send; done
ls -l dist; grep -q "end backusual" dist/ring-stand.log; exit
for P in "$@"; do
  pose $P
  # B1. A change that the Chumby takes 11 s, then 20 s, to answer; moved for one ring; the same with one failure.
  if [ $P != flat ]; then
    film slow11 late11$P 2 editsavedemo 34; film slow20 late20$P 2 editsavedemo 44
    film refused failonce$P 2 editsavedemo 26
    film once11 late11once$P 0 backusualdemo 40
  else film save late3flat 2 editsavedemo 22; fi
  # The ringing page's octopus, whose clock stops once he is at rest: a Snooze, the ring at its end; nothing answering, and the answer back.
  if [ $P = up ]; then
    AT=$(curl -s "$H/aringrun/ctl?new_his" | python3 -c 'import json,sys;print(int(json.load(sys.stdin)["at"]))'); xcrun simctl spawn "$DEVICE" defaults write $APP address "$H/aringrun"
    open_ -tab 0; sleep $(( AT + 6 - $(date +%s) ))   # (an address given at the launch makes it a pose, and no page comes up)
    N=octopus-$P; say "film $N"; xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=$d --force dist/$N.mp4 > /dev/null 2>&1 & REC=$!; sleep 4; tap Snooze; sleep 135
    curl -s "$H/aringrun/ctl?down" > /dev/null; say "out of reach"; sleep 22; curl -s "$H/aringrun/ctl?up" > /dev/null; say "back"; sleep 12; end_
    # (the page's own line with nothing answering, light and dark: its contrast)
    curl -s "$H/aringrun/ctl?down" > /dev/null; sleep 45; pics page-away; curl -s "$H/aringrun/ctl?up" > /dev/null; sleep 12; curl -s "$H/aringrun/ctl?stop" > /dev/null; sleep 5
  fi
  # B3. Back to usual on Home; the list after the keyboard.
  film backusual livepin$P 0 backusualdemo 34
  film typing live 4 typing 22
  # B2. The nap's switch on a slow Chumby, and refused.
  film nap livenap 2 napswitch 26; curl -s $H/reset > /dev/null; film napfail livenapfail 2 napswitch 22; curl -s $H/reset > /dev/null
  # B2. The other controls on a Chumby 3 s slow, then on one that refuses everything: Skip and Undo, the night hold, the channel, an alarm's
  # switch; and Sounds' Stop, three seconds late and never. (The stand's log says when each press reached it.)
  if [ $P != flat ]; then
    for S in late3ctl$P fail; do
      N=controls-${S%ctl*}-$P; say "film $N"; xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=$d --force dist/$N.mp4 > /dev/null 2>&1 & REC=$!; sleep 3
      open_ -address $H/$S -tab 0; sleep 9; press 'Skip the '; sleep 9; press 'Undo the skip'; sleep 9
      T 60 $D "$DEVICE" --display $(inner) longpress Day 1.5 > /dev/null 2>&1; say "held Day"; sleep 9; press 'Channel, '; sleep 2; press 'News'; sleep 9
      open_ -address $H/$S -tab 2; sleep 9; press 'On' CheckBox; sleep 9; end_
    done
    for S in stopslow stopnever; do
      N=$S-$P; say "film $N"; xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=$d --force dist/$N.mp4 > /dev/null 2>&1 & REC=$!; sleep 3
      open_ -address $H/$S -tab 3; sleep 9; press 'Stop'; sleep 14; end_
    done
  fi
  # B5. The editors, light and dark. B4. The questions.
  for M in light dark; do
    xcrun simctl ui "$DEVICE" appearance $M
    still editor live 2 editor 9; still editornew live 2 editornew 9; still justonce live 0 justonce 9; still reskip skipped 2 reskip 11
    still caldaymissing live 2 caldaymissing 9
    for t in 0 1 2 3 4; do still tab$t live $t - 8; done
    still woke woke 3 wokescroll 10
    still shifts live 2 shifts 14 -mac $H/macshifts; still shiftsfail live 2 shifts 14 -mac $H/macshiftsfail
  done; M=; xcrun simctl ui "$DEVICE" appearance light
  ask restart live 4 - "Restart widgets"; ask reboot live 4 - "Reboot the Chumby"; ask delete live 2 editor "Delete alarm"
  # (the streams' own question: the list is in its Edit for six seconds, three after the launch)
  open_ -address $H/live -tab 3 -pose streamsedit; sleep 4; press 'Remove '; sleep 1.5; T 60 xcrun simctl io "$DEVICE" screenshot --display=$d dist/remove-$POSE.png > /dev/null 2>&1; say "asked remove"
  # B7. A pinned article's notice, touched: with the app open on Home, and with the app ended. (The question iOS asks first is
  # answered at the place it is drawn at, known from the alarm films.)
  if [ $P != flat ]; then
    xcrun simctl spawn "$DEVICE" defaults write $APP address "$H/live"
    open_ -tab 2; sleep 12; for k in 1 2; do T 30 $D "$DEVICE" --display $([ $P = up ] && echo inner || echo outer) touch 0.567 0.574 0.08; sleep 2; done
    PIN=$(curl -s $H/macpins/api/chumby/pins | jq -r '.pins[0].id'); say "pin $PIN"
    for K in open ended; do
      open_ -tab 0; sleep 9; [ $K = ended ] && { T 40 xcrun simctl launch "$DEVICE" com.apple.Preferences > /dev/null; sleep 3; xcrun simctl terminate "$DEVICE" $APP; }
      N=pin$K-$P; say "film $N"; xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=$d --force dist/$N.mp4 > /dev/null 2>&1 & REC=$!; sleep 3
      push "{\"aps\":{\"alert\":{\"title\":\"Pinned\",\"body\":\"A pinned article\"}},\"alert\":\"chumby-pin-$PIN\",\"pin\":\"$PIN\"}"; sleep 2.5
      T 60 $D "$DEVICE" --display $([ $P = up ] && echo inner || echo outer) touch 0.45 0.07 0.08; say "touched the notice"; sleep 14
      T 60 $D "$DEVICE" tap Back > /dev/null 2>&1; sleep 4; end_
    done
  fi
  cp /tmp/ring-stand.log dist/
  for f in dist/*-$P.mp4 dist/ring-stand.log; do [ -f $f ] && cp $f dist/polish-$(basename $f) && gh release upload alarm-1230 dist/polish-$(basename $f) --clobber; done
  (cd dist && zip -q ../polish-stills-$P.zip *-$P*.png *-$P-swipe.txt); gh release upload alarm-1230 polish-stills-$P.zip --clobber
  rm -f dist/polish-*
done
cp /tmp/mock.log dist/; ls -l dist
grep -q "FILM end" dist/ring-stand.log
