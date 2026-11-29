#!/bin/bash
# The Now Playing card's grey skeleton (2026-11-29): the bridge's own pushes sent to the simulator's card with
# `simctl push`, the Lock Screen (cover sheet) shot after each, the widget extension's pid and memory logged at every
# step, and a press on the card's ⏯ checked against what the stand-in Mac receives.
# Usage (CI, from the repo root): ci/island-1129/run.sh <TV.app> <devicehubctl>
set +e
APP=$1; D=$2
H=$(cd "$(dirname "$0")" && pwd)
OUT=$PWD/dist; mkdir -p $OUT; PAY=$OUT/pay; mkdir -p $PAY
STEPS=$OUT/steps.txt; MOCKLOG=$OUT/mock.log; : > $MOCKLOG
say() { echo "$(date -u +%H:%M:%S) $*" | tee -a $STEPS; }
DEV=$(xcrun simctl list devices available -j | jq -r '[.devices[][] | select(.name | test("^iPhone"))] | (map(select(.name | test("Duo"))) + .)[0].udid')
say "device $(xcrun simctl list devices available | grep -m1 "$DEV")"
xcrun simctl boot "$DEV"; xcrun simctl bootstatus "$DEV" -b > /dev/null
xcrun simctl install "$DEV" "$APP"
node $H/mock.js 9100 $MOCKLOG & MOCK=$!
sleep 1
$H/heic.sh $H/thumb.jpg $OUT/app-cover.heic | tee -a $STEPS
node $H/mk.js $PAY http://127.0.0.1:9100/thumb.jpg $OUT/app-cover.heic | tee -a $STEPS
xcrun simctl spawn "$DEV" log stream --level debug --style compact \
  --predicate 'process == "TVWidget" OR process == "chronod" OR process == "liveactivitiesd" OR subsystem BEGINSWITH "com.apple.activitykit" OR subsystem BEGINSWITH "com.apple.chrono" OR eventMessage CONTAINS "local.macpro.TV"' \
  > $OUT/sim-log.txt 2>&1 & LOGP=$!
wid() { pgrep -f 'TVWidget.appex/TVWidget' | head -1; }
mem() { local p; p=$(wid); say "  $1: widget pid=${p:-none} rss_kb=$( [ -n "$p" ] && ps -o rss= -p $p | tr -d ' ')"; }
TOPIC=local.macpro.TV.push-type.liveactivity
push() { local o; o=$(xcrun simctl push "$DEV" $TOPIC $PAY/$1 2>&1); say "push $1 rc=$? $o"; }
shot() { sleep ${2:-6}; xcrun simctl io "$DEV" screenshot --display=1 $OUT/$1.png > /dev/null 2>&1; mem $1; }
cover() { $D "$DEV" drag 0.2 0.002 0.2 0.8 0.5 > /dev/null 2>&1 || say "cover sheet drag failed"; sleep 2; }

# The app run once, as installed (no Mac address in a CI build: it reaches nothing), then closed.
xcrun simctl launch "$DEV" local.macpro.TV; sleep 8; xcrun simctl terminate "$DEV" local.macpro.TV
open -a DeviceHub; sleep 10
cover; shot 00-coversheet 1

say "== the bridge's start, exactly"
push start.json
# If the push-type topic isn't taken, the plain bundle with the same payload.
sleep 4; if [ -z "$(wid)" ]; then TOPIC=local.macpro.TV; say "no widget process after the start: retrying with topic $TOPIC"; push start.json; fi
shot 01-start 8
say "== the bridge's update"
push upd-bridge.json; shot 02-bridge
say "== the app and the bridge taking turns (titles '| T…' and '| Th'), as on 11-29 08:26:58-08:27:25"
for i in 1 2 3 4 5 6; do push upd-app.json; sleep 2; push upd-bridge.json; sleep 2; done
shot 03-pingpong 4
say "== the app's own state: HEIC cover"
push upd-app.json; shot 04-heic 8
say "== left alone a minute"
shot 05-minute 60
say "== a cut inside an emoji (lone surrogate in the content-state)"
push upd-lone.json; shot 06-lone 8
shot 06b-lone-later 20
say "== a good update after it"
push upd-bridge.json; shot 07-after-lone 8
say "== the widget extension ended (kill -9 of its own pid), nothing pushed"
P=$(wid); [ -n "$P" ] && kill -9 $P; say "killed ${P:-nothing}"
shot 08-killed 8
say "== then an update"
push upd-paused.json; shot 09-killed-update 8
push upd-bridge.json; shot 10-playing-again 8

say "== a press on ⏯: the app given the stand-in Mac's address"
echo "127.0.0.1 tvmac" | sudo tee -a /etc/hosts > /dev/null
C=$(xcrun simctl get_app_container "$DEV" local.macpro.TV data)
defaults write "$C/Library/Preferences/local.macpro.TV.plist" address http://tvmac:9100
# And the app kept running with the address given at launch, behind Safari: the press's intent runs in it.
xcrun simctl launch "$DEV" local.macpro.TV -address http://tvmac:9100; sleep 10
xcrun simctl launch "$DEV" com.apple.mobilesafari; sleep 4
push upd-bridge.json; sleep 2; cover; shot 10b-before-press 4
FOUND=""
for y in 0.30 0.33 0.36 0.39 0.42 0.45 0.48 0.51 0.54 0.57; do
  n=$(grep -c "/api/tv/key" $MOCKLOG)
  $D "$DEV" touch 0.5 $y 0.08 > /dev/null 2>&1
  sleep 5
  if [ "$(grep -c "/api/tv/key" $MOCKLOG)" -gt "$n" ]; then FOUND=$y; say "key reached the Mac from a press at y=$y"; shot 11-pressed 2; break; fi
  xcrun simctl io "$DEV" screenshot --display=1 $OUT/tap-$y.png > /dev/null 2>&1
  xcrun simctl launch "$DEV" com.apple.mobilesafari > /dev/null 2>&1; sleep 2; cover
done
[ -z "$FOUND" ] && say "no press reached the Mac"
if [ -n "$FOUND" ]; then
  say "== the same press on a card whose state didn't decode"
  push upd-bridge.json; sleep 6; push upd-lone.json; shot 12-lone-before-press 8
  n=$(grep -c "/api/tv/key" $MOCKLOG)
  $D "$DEV" touch 0.5 $FOUND 0.08 > /dev/null 2>&1; sleep 6
  if [ "$(grep -c "/api/tv/key" $MOCKLOG)" -gt "$n" ]; then say "press on the undecodable card: key reached the Mac"; else say "press on the undecodable card: nothing reached the Mac"; fi
  shot 13-lone-pressed 1
fi
push end.json; shot 14-end 6
kill $LOGP $MOCK 2>/dev/null
cp ~/Library/Logs/DiagnosticReports/*TVWidget* ~/Library/Logs/DiagnosticReports/*TV-* $OUT/ 2>/dev/null
grep -i -E "decod|redact|placeholder|archive|fail|error|jetsam|crash|terminat" $OUT/sim-log.txt | head -300 > $OUT/sim-log-notable.txt
ls $OUT
