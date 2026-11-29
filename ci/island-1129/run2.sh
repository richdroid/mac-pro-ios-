#!/bin/bash
# The card started by the app against a stand-in Mac (simctl's liveactivity pushes aren't taken by an unsigned build:
# "Source is not authorized"), then: its widget extension killed and ⏯ pressed; a state the card can't read (the
# Debug build's -islandBadField, the subtitle written as a number); ⏯ pressed on that. Lock Screen (cover sheet) shot
# after each, every press checked against what the stand-in Mac received.
# Usage: ci/island-1129/run2.sh <label> <TV.app> <devicehubctl>
set +e
L=$1; APP=$2; D=$3
H=$(cd "$(dirname "$0")" && pwd)
OUT=$PWD/dist/$L; mkdir -p $OUT
STEPS=$OUT/steps.txt; MOCKLOG=$OUT/mock.log; : > $MOCKLOG
say() { echo "$(date -u +%H:%M:%S) [$L] $*" | tee -a $STEPS; }
DEV=$(xcrun simctl list devices available -j | jq -r '[.devices[][] | select(.name | test("^iPhone"))] | (map(select(.name | test("Duo"))) + .)[0].udid')
xcrun simctl boot "$DEV" 2>/dev/null; xcrun simctl bootstatus "$DEV" -b > /dev/null
xcrun simctl uninstall "$DEV" local.macpro.TV 2>/dev/null
xcrun simctl install "$DEV" "$APP"
grep -q " tvmac$" /etc/hosts || echo "127.0.0.1 tvmac" | sudo tee -a /etc/hosts > /dev/null
node $H/mock.js 9100 $MOCKLOG & MOCK=$!
xcrun simctl spawn "$DEV" log stream --level debug --style compact \
  --predicate 'process == "TVWidget" OR process == "TV" OR process == "chronod" OR process == "liveactivitiesd" OR subsystem BEGINSWITH "com.apple.activitykit"' \
  > $OUT/sim-log.txt 2>&1 & LOGP=$!
wid() { pgrep -f 'TVWidget.appex/TVWidget' | head -1; }
tvp() { pgrep -f 'TV.app/TV' | head -1; }
shot() { sleep ${2:-6}; xcrun simctl io "$DEV" screenshot --display=1 $OUT/$1.png > /dev/null 2>&1; say "  $1: widget pid=$(wid) app pid=$(tvp)"; }
cover() { $D "$DEV" drag 0.2 0.002 0.2 0.8 0.5 > /dev/null 2>&1 || say "cover sheet drag failed"; sleep 2; }
away() { xcrun simctl launch "$DEV" com.apple.mobilesafari > /dev/null 2>&1; sleep 3; cover; }
keys() { grep -c "/api/tv/key" $MOCKLOG; }
# ⏯ on the cover sheet's card, where 10b-before-press of the first run put it (pause glyph at 580,1400 of 1375x2000).
press() { local n; n=$(keys); $D "$DEV" touch 0.42 0.688 0.08 > /dev/null 2>&1; sleep 7; if [ "$(keys)" -gt "$n" ]; then say "$1: ⏯ reached the Mac ($(grep /api/tv/key $MOCKLOG | tail -1 | cut -d' ' -f4-))"; else say "$1: ⏯ reached nothing"; fi; }

say "== the app's card, as on the phone"
xcrun simctl launch "$DEV" local.macpro.TV -address http://tvmac:9100 > /dev/null; sleep 14
away; shot 1-card 4
press "on the card"
shot 2-pressed 1
say "== the widget extension ended (kill -9 of its pid), then ⏯"
P=$(wid); [ -n "$P" ] && kill -9 $P; say "killed widget ${P:-(none running)}"
shot 3-killed 6
press "after the kill"
shot 4-killed-pressed 1
say "== a state the card can't read"
xcrun simctl terminate "$DEV" local.macpro.TV
xcrun simctl launch "$DEV" local.macpro.TV -address http://tvmac:9100 -islandBadField YES > /dev/null; sleep 6
curl -s http://127.0.0.1:9100/mock/next > /dev/null; sleep 12
away; shot 5-unreadable 4
shot 5b-unreadable-later 15
press "on the unreadable card"
shot 6-unreadable-pressed 1
say "== readable again"
xcrun simctl terminate "$DEV" local.macpro.TV
xcrun simctl launch "$DEV" local.macpro.TV -address http://tvmac:9100 > /dev/null; sleep 6
curl -s http://127.0.0.1:9100/mock/next > /dev/null; sleep 12
away; shot 7-readable 4
kill $LOGP $MOCK 2>/dev/null
cp ~/Library/Logs/DiagnosticReports/TV* $OUT/ 2>/dev/null
grep -i -E "decod|redact|placeholder|archive|jetsam|crash|terminat|corrupt|fatal" $OUT/sim-log.txt | grep -v -i "launchservices\|CFPrefs" | head -400 > $OUT/sim-log-notable.txt
xcrun simctl uninstall "$DEV" local.macpro.TV
