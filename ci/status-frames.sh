#!/bin/bash
# Status's frames and its look (status-1223), one posture a job: ci/status-frames.sh folded|side|portrait|open
# Three builds of the app in turn: b344 (what he has), now (the branch this one was cut from) and new (this one). Wants
# them at apps/BUILD/MacPro.app. Leaves in dist/: films (film-*.mp4), a frame log beside each (frames-*.log, every 2 s),
# frames.txt (the table), stills (still-*.png), stills.txt (the comparison), and a line in PROBLEMS.txt for all that failed.
# The films that must be watched, each at its own speed, `new` beside `now`:
#   film-rest       a minute at rest, a reading a second: figures roll, charts move along, nothing stops or jumps
#   film-slow       two slow drags down and back, readings arriving
#   film-fast       flings down and back, the first the moment the page has come
#   film-open       the app opened on Status, and scrolled within a second of its first picture
#   film-back       away for 8 s and back, and scrolled at once
P=${1:-folded}
set +e
mkdir -p dist; exec > >(tee dist/sim.log) 2>&1
MAC=local.macpro.MacPro
DEVICE=$(xcrun simctl list devices available -j | jq -r '[.devices[][] | select(.name | test("^iPhone"))] | (map(select(.name | test("Duo"))) + .)[0].udid')
xcrun simctl boot "$DEVICE"; xcrun simctl bootstatus "$DEVICE" -b
node ci/mock-chumby.js > dist/mock.log 2>&1 & MOCK=$!
git clone -q https://github.com/ChrisThoma/devicehubctl.git /tmp/dh && (cd /tmp/dh && git checkout -q 3e58be2932794e47ee533ef2b992753bfc1c7337 && swift build -c release 2>&1 | tail -1)
D=/tmp/dh/.build/release/devicehubctl
hub() { open "$(dirname "$(xcode-select -p)")/Applications/DeviceHub.app" --args -CurrentDeviceUDID "$DEVICE"; }
problem() { echo "$1" | tee -a dist/PROBLEMS.txt; }
hub; sleep 20
for i in $(seq 1 36); do
  $D "$DEVICE" pose closed 2>&1 | grep -Eq 'This device has: *$' || break
  [ $((i % 6)) = 0 ] && hub
  [ $i = 36 ] && problem "the posture tool never attached"
  sleep 5
done
# Turned until a picture of the display says it is that shape: the tool's turns don't always take.
size() { xcrun simctl io "$DEVICE" screenshot --display=$1 /tmp/o.png > /dev/null 2>&1; sips -g pixelWidth -g pixelHeight /tmp/o.png | awk '/pixel/{print $2}' | xargs; }
turn() {
  local d=$1 want=$2 i s
  for i in 1 2 3 4 5; do
    s=($(size $d)); echo "display $d is ${s[0]}x${s[1]}, want $want"
    if [ $want = tall ] && [ "${s[0]:-0}" -lt "${s[1]:-0}" ]; then return 0; fi
    if [ $want = wide ] && [ "${s[0]:-0}" -gt "${s[1]:-0}" ]; then return 0; fi
    if [ $want = tall ]; then $D "$DEVICE" rotate 1; else $D "$DEVICE" rotate 3; fi
    sleep 5
  done
  problem "$P: the phone could not be turned $want"; return 1
}
xcrun simctl install "$DEVICE" apps/new/MacPro.app
xcrun simctl launch "$DEVICE" $MAC -address http://127.0.0.1:9123 -tab 0 > /dev/null; sleep 20
case $P in
  folded)   $D "$DEVICE" pose closed; sleep 6; N=1; turn 1 tall; X=0.4 ;;
  side)     $D "$DEVICE" pose closed; sleep 6; N=1; turn 1 wide; X=0.4 ;;
  portrait) $D "$DEVICE" pose open; sleep 8; N=3; turn 3 tall; X=0.5 ;;
  # Open flat Status is two pages: the right one has the charts and the dials.
  open)     $D "$DEVICE" pose open; sleep 8; N=3; turn 3 wide; X=0.72 ;;
esac
xcrun simctl terminate "$DEVICE" $MAC
xcrun simctl status_bar "$DEVICE" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4
swap() { xcrun simctl install "$DEVICE" apps/$1/MacPro.app; sleep 2; }
caches() { echo "$(xcrun simctl get_app_container "$DEVICE" $MAC data)/Library/Caches"; }
start() { xcrun simctl launch "$DEVICE" $MAC -tab 0 "$@" > /dev/null || problem "$P: the app did not launch ($*)"; }
# Ended, and its logs kept under the film's name.
stop() {
  local n=$1 c; c=$(caches)
  xcrun simctl terminate "$DEVICE" $MAC; sleep 1
  [ -f "$c/frame-log.txt" ] && mv "$c/frame-log.txt" dist/frames-$n.log || problem "no frame log: $n"
  [ -f "$c/swipe-log.txt" ] && mv "$c/swipe-log.txt" dist/swipe-$n.log
  [ -f "$c/stalls.txt" ] && mv "$c/stalls.txt" dist/stalls-$n.txt
}
drag() { $D "$DEVICE" drag "$@" > /dev/null || problem "$P: a drag failed ($*)"; }
record() { xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=$N --force dist/film-$1.mp4 > /dev/null 2>&1 & REC=$!; sleep 3; }
cut() { kill -INT $REC; wait $REC; }
LIVE="-address http://127.0.0.1:9121 -frameLog YES"
# At rest, not filmed (the recorder loads the machine): a minute, readings arriving. The figures that count.
rest() { start $LIVE; sleep 72; stop rest-$P-$1-$2; }
films() {
  local b=$1
  record rest-$P-$b; start $LIVE; sleep 66; cut; stop filmed-$P-$b-1
  record slow-$P-$b; start $LIVE; sleep 12
  for i in 1 2; do drag $X 0.78 $X 0.3 2.4; sleep 0.8; done; for i in 1 2; do drag $X 0.3 $X 0.78 2.4; sleep 0.8; done
  sleep 3; cut; stop slow-$P-$b-1
  record fast-$P-$b; start $LIVE; sleep 12
  for i in 1 2 3; do drag $X 0.8 $X 0.3 0.14; sleep 1.2; drag $X 0.8 $X 0.3 0.14; sleep 1.2; drag $X 0.3 $X 0.8 0.14; sleep 1.2; drag $X 0.3 $X 0.8 0.14; sleep 1.2; done
  sleep 3; cut; stop fast-$P-$b-1
  # Opened, and scrolled as soon as it is there: the page's rows below the fold are made in this first scroll.
  record open-$P-$b; start $LIVE; sleep 3.5
  for i in 1 2; do drag $X 0.8 $X 0.3 0.3; sleep 1; done; for i in 1 2; do drag $X 0.3 $X 0.8 0.3; sleep 1; done
  sleep 8; cut; stop open-$P-$b-1
  record back-$P-$b; start $LIVE; sleep 12
  xcrun simctl launch "$DEVICE" com.apple.Preferences > /dev/null; sleep 8; xcrun simctl launch "$DEVICE" $MAC > /dev/null; sleep 1
  for i in 1 2; do drag $X 0.8 $X 0.3 0.3; sleep 1; done; for i in 1 2; do drag $X 0.3 $X 0.8 0.3; sleep 1; done
  sleep 6; cut; stop back-$P-$b-1
  xcrun simctl terminate "$DEVICE" com.apple.Preferences
}
# The page at rest, for laying beside another build's: at its top and further down, with a Mac that never changes and one
# that gave twelve readings and stopped (the figures have rolled, the charts have slid, and all is still again). Three
# pictures each, 3.1 s apart, for the Live dot's beat. The scroll is a pose, not a finger, so both builds stop at one place.
stills() {
  local b=$1 k n
  for k in "top 9123 24" "heat 9123 24 -pose scrolled" "end 9123 26 -pose scrolledend" "after 9124 34" "heatafter 9124 34 -pose scrolled"; do
    set -- $k; local name=$1 port=$2 wait=$3; shift 3
    sleep 13; start -address http://127.0.0.1:$port "$@"; sleep $wait
    for n in 1 2 3; do xcrun simctl io "$DEVICE" screenshot --display=$N dist/still-$name-$P-$b-$n.png > /dev/null 2>&1; sleep 3.1; done
    xcrun simctl terminate "$DEVICE" $MAC
  done
}
# Once each unmeasured, so none is timed on its first launch.
for b in now new; do swap $b; start -address http://127.0.0.1:9123; sleep 15; xcrun simctl terminate "$DEVICE" $MAC; stills $b; done
for name in top heat end after heatafter; do
  l() { echo dist/still-$name-$P-$1-1.png,dist/still-$name-$P-$1-2.png,dist/still-$name-$P-$1-3.png; }
  python3 ci/still-diff.py "$name-$P" $(l now) $(l new) | tee -a dist/stills.txt
  [ ${PIPESTATUS[0]} = 0 ] || problem "Status at rest looks different: $(tail -1 dist/stills.txt)"
done
for r in 1 2; do for b in b344 now new; do swap $b; rest $b $r; done; done
for b in now new; do swap $b; films $b; done
# What fills the main thread, named: 30 s at rest with the stall sampler on.
for b in now new; do
  swap $b; start $LIVE -swipeLog YES; sleep 34; stop named-$P-$b-1
  python3 ci/stall-names.py apps/$b/MacPro.app dist/stalls-named-$P-$b-1.txt > dist/stalls-$P-$b.log 2>&1
done
# Reduce Motion: each reading is simply there. (Low Power has no switch in the simulator; it takes the same way.)
xcrun simctl spawn "$DEVICE" defaults write com.apple.Accessibility ReduceMotionEnabled -bool true; sleep 2
swap new; record calm-$P-new; start $LIVE; sleep 30; cut; stop calm-$P-new-1
xcrun simctl spawn "$DEVICE" defaults write com.apple.Accessibility ReduceMotionEnabled -bool false
python3 ci/frames-table.py dist || problem "Status's frames: $(grep FAILS dist/frames.txt | tr '\n' ' ')"
for f in ~/Library/Logs/DiagnosticReports/MacPro*; do [ -f "$f" ] && cp "$f" "dist/crash-$(basename "$f").log" && problem "a crash: $(basename "$f")"; done
kill $MOCK; date; du -sh dist
