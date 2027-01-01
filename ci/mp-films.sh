#!/bin/bash
# The Mac Pro app's shots and films in one posture of the Duo, against the stand-in Mac: ci/mp-films.sh folded|portrait|open.
# One job per posture, side by side (round 6: all three in one job took 2 h 40 min). Leaves dist/*.png, *.mp4, *.log and,
# for every touch that didn't land, a line in dist/PROBLEMS.txt with what was on screen instead, and a picture of it.
POSTURE=${1:-folded}
# "link": only the films of the Mac in trouble (linkfilms), about a quarter of an hour. "land": only landfilms, about ten minutes.
SET=${2:-all}
set +e
mkdir -p dist
exec > >(tee dist/sim.log) 2>&1
# Nothing here may stand still for ever: a folded run on 12-31 hung before its first film and held its machine for two hours.
# Any simctl call has 90 s (a boot or an install 5 min: one machine of 12-31 took more than 90 s to install), a touch 60; a recorder told to stop has 30, then it is ended.
# What fails is said in dist/ERRORS.txt, whatever the caller does with the output (12-31: a check threw its own error away, and
# emptied a good phone three times).
R=$GH_TOKEN; unset GH_TOKEN      # for kept alone
limited() { perl -e 'alarm shift; exec @ARGV or exit 127' "$@"; }
failed() { local rc=$1 e=$2; shift 2; { echo "$(date +%T) $rc: $*" | cut -c1-200; tail -4 "$e" | cut -c1-300 | sed 's/^/   /'; } >> dist/ERRORS.txt; }
xcrun() {
  local rc e
  case "$*" in *recordVideo*) ;; *) e=$(mktemp /tmp/said.XXXXXX) ;; esac
  case "$*" in
    *recordVideo*) exec /usr/bin/xcrun "$@" 2>> dist/recorders.log ;;  # always in the background, so its number is the recorder's own
    *"simctl boot"*|*"simctl install"*|*"simctl erase"*|*"simctl privacy"*) limited 300 /usr/bin/xcrun "$@" 2> "$e"; rc=$? ;;
    *) limited ${LIMIT:-90} /usr/bin/xcrun "$@" 2> "$e"; rc=$? ;;
  esac
  [ $rc = 0 ] || failed $rc "$e" "$@"
  cat "$e" >&2; rm -f "$e"
  [ $rc = 142 ] && echo "$(date +%T) stood still, ended: xcrun $*" | cut -c1-200 >> dist/STUCK.txt
  return $rc
}
ended() {
  local IFS=$' \t\n' p i
  for p in "$@"; do
    for i in $(seq 1 60); do kill -0 $p 2>/dev/null || continue 2; sleep 0.5; done
    echo "$(date +%T) a recorder never ended" >> dist/STUCK.txt; kill -9 $p; wait $p 2>/dev/null
  done
}
# kept FILE…: a film goes up as soon as it is made, between two films, so a run that stops half way loses none.
kept() {
  local f; [ -n "$R" ] || return 0
  cp dist/sim.log "sim-$POSTURE.log"
  for f in "$@" "sim-$POSTURE.log"; do [ -s "$f" ] && { GH_TOKEN=$R limited 120 gh release upload mp-1230 "$f" --clobber || echo "$f did not go up (it is in the zip at the end)"; }; done
}
DEVICE=$(xcrun simctl list devices available -j | jq -r '[.devices[][] | select(.name | test("^iPhone"))] | (map(select(.name | test("Duo"))) + .)[0].udid')
xcrun simctl boot "$DEVICE"
xcrun simctl bootstatus "$DEVICE" -b
xcrun simctl install "$DEVICE" "${APP:-build-sim/Build/Products/Debug-iphonesimulator/MacPro.app}"
# 12-21 fix round: Apple Music granted before the first launch. The 12-21 run reset it for the takeover-press film; iOS's
# "Allow Mac Pro to access Apple Music?" question then covered every later shot and film (30-35 touches failed).
xcrun simctl privacy "$DEVICE" grant media-library local.macpro.MacPro || echo "media-library grant failed" | tee -a dist/PROBLEMS.txt
node ci/mock-chumby.js > dist/mock.log 2>&1 & MOCK=$!
sleep 3
# No Mac to talk to, no films (12-23: two stand-ins wanted one port, it died at the start, and 18 films showed "Can't reach the Mac").
kill -0 $MOCK 2>/dev/null || { echo "::error::the stand-in Mac died: $(grep -m1 Error dist/mock.log)"; echo "the stand-in Mac died" >> dist/PROBLEMS.txt; exit 1; }
git clone -q https://github.com/ChrisThoma/devicehubctl.git /tmp/dh && (cd /tmp/dh && git checkout -q 3e58be2932794e47ee533ef2b992753bfc1c7337 && swift build -c release 2>&1 | tail -1)
[ -x /tmp/dh/.build/release/devicehubctl ] || { echo "::error::no devicehubctl"; echo "devicehubctl was not built" >> dist/PROBLEMS.txt; exit 1; }
D=/tmp/dhx; cat > $D <<X
#!/bin/bash
o=\$(mktemp /tmp/dho.XXXXXX)
perl -e 'alarm 60; exec @ARGV' /tmp/dh/.build/release/devicehubctl "\$@" > \$o 2> \$o.e; rc=\$?
[ \$rc = 0 ] || { echo "\$(date +%T) \$rc: devicehubctl \$*" | cut -c1-200; cat \$o \$o.e | tail -3 | cut -c1-300 | sed 's/^/   /'; } >> "$PWD/dist/ERRORS.txt"
cat \$o; cat \$o.e >&2; rm -f \$o \$o.e; exit \$rc
X
chmod +x $D
# 9ced2ef: DeviceHub from the selected Xcode by path (the runner's Xcode 27.3 RC DeviceHub has a bar devicehubctl can't read).
open "$(dirname "$(xcode-select -p)")/Applications/DeviceHub.app" --args -CurrentDeviceUDID "$DEVICE"; sleep 20
# Asked until it lists this device's controls (tv-app-1216's rig): up to 3 min, brought forward every 30 s, one reboot.
dh_ready() {
  local want=$1 i out
  for i in $(seq 1 36); do
    out=$($D "$DEVICE" pose $want 2>&1)
    if ! printf '%s\n' "$out" | grep -Eq 'This device has: *$'; then echo "device hub ready after $((i * 5 - 5)) s"; return 0; fi
    if [ $i = 24 ]; then
      echo "device hub still not attached: rebooting the simulator"
      xcrun simctl shutdown "$DEVICE"; sleep 3; xcrun simctl boot "$DEVICE"; xcrun simctl bootstatus "$DEVICE" -b
      open "$(dirname "$(xcode-select -p)")/Applications/DeviceHub.app" --args -CurrentDeviceUDID "$DEVICE"; sleep 15
    fi
    if [ $((i % 6)) = 0 ]; then
      echo "device hub not attached yet ($out)"
      open "$(dirname "$(xcode-select -p)")/Applications/DeviceHub.app" --args -CurrentDeviceUDID "$DEVICE"
      xcrun simctl io "$DEVICE" screenshot /tmp/wake.png > /dev/null 2>&1
    fi
    sleep 5
  done
  echo "DEVICE HUB NEVER ATTACHED" | tee -a dist/PROBLEMS.txt
  return 1
}
MAC=local.macpro.MacPro
# Where the app laid out a control (-findBack YES: Caches/back-at.txt "spot NAME x y"), as touch fractions.
caches() { local c; c=$(xcrun simctl get_app_container "$DEVICE" $MAC data 2>/dev/null) && echo "$c/Library/Caches"; }
spot() { local c; c=$(caches) && awk -v n="$1" '$1 == "spot" && $2 == n {print $3" "$4}' "$c/back-at.txt" 2>/dev/null | head -1; }
# Touches starting with "!" run as shell (not devicehubctl). Every helper resets IFS: film() splits touches on ';'.
TREE=/tmp/mp-tree.txt
# has NAME: NAME is on the last tree read, by its identifier or its whole label.
has() { grep -q -- " id=$1\$" $TREE || grep -Fqi -- "\"$1\"" $TREE; }
# onscreen: what the screen says now, in a line, for a miss.
# A field with no words of its own is given by its identifier.
onscreen() { $D "$DEVICE" tree 2>/dev/null | sed -E 's/^[A-Za-z]+ "".* id=(.*)$/[\1]/; s/^[A-Za-z]+ "([^"]*)".*/\1/' | grep -v '^$' | awk '!seen[$0]++' | paste -sd '|' - | cut -c1-900; }
# seek X ID [LABEL...]: scrolls down (drags at X, a fraction of the width) until ID or a LABEL is on the screen's tree, and
# taps it. The tree is read once a step, not once a name with a 5 s wait each (round 5 ran out half way down macOS).
# Y1 and Y2: where the drag runs, for a page with the keyboard up or a panel of its own.
seek() {
  local IFS=$' \t\n' k c x=$1; shift
  for k in $(seq 1 28); do
    $D "$DEVICE" tree > $TREE 2>&1
    for c in "$@"; do has "$c" && $D "$DEVICE" tap "$c" 2>&1 && { echo "seek $c after $((k - 1)) drags"; return 0; }; done
    [ $k = 28 ] && break
    $D "$DEVICE" drag $x ${Y1:-0.8} $x ${Y2:-0.22} 0.5; sleep 0.8
  done
  echo "none of $* after 27 drags"; return 1
}
# seekonly X ID: seek without the tap at its end. swiperow ID: a slow drag to the left along ID's own row, to half way.
seekonly() {
  local IFS=$' \t\n' k
  for k in $(seq 1 28); do
    $D "$DEVICE" tree > $TREE 2>&1; has "$2" && return 0
    $D "$DEVICE" drag $1 ${Y1:-0.8} $1 ${Y2:-0.22} 0.5; sleep 0.8
  done
  echo "no $2 after 28 drags"; return 1
}
swiperow() {
  local IFS=$' \t\n' p
  p=$(spot "$1"); [ -n "$p" ] || { echo "no spot $1"; return 1; }
  set -- $p; $D "$DEVICE" drag $1 $2 $(awk -v x=$1 'BEGIN{print (x - 0.3 > 0.03 ? x - 0.3 : 0.03)}') $2 0.6
}
# again LABEL: a tap tried for up to 15 s (a menu's and a question's items reach the tree some seconds after they show).
again() { local IFS=$' \t\n' k; for k in 1 2 3 4 5 6; do $D "$DEVICE" tap "$1" > /dev/null 2>&1 && { echo "tapped $1 at try $k"; return 0; }; sleep 1; done; echo "no $1 in 6 tries"; return 1; }
# answer QUESTION BUTTON: waits for a question to be up, by its title, then presses its button: the row or card it hangs
# off often has a key of the same name, and only the question's is on the tree while it is up (End Session, folded).
answer() {
  local IFS=$' \t\n' k
  for k in 1 2 3 4 5 6 7 8; do
    $D "$DEVICE" tree > $TREE 2>&1
    has "$1" && $D "$DEVICE" tap "$2" 2>&1 && { echo "answered $1 with $2"; return 0; }
    sleep 1
  done
  echo "no question $1, or no $2 in it"; return 1
}
# tapspot NAME [X Y]: a touch where the app laid NAME out (-findBack YES), waited for up to 12 s; X Y, where it is in this
# posture, if the app never says.
tapspot() {
  local IFS=$' \t\n' p k
  for k in 1 2 3 4 5 6 7 8; do p=$(spot "$1"); [ -n "$p" ] && break; sleep 1.5; done
  [ -z "$p" ] && [ -n "$2" ] && { p="$2 $3"; echo "no spot $1: touched at $p"; }
  [ -n "$p" ] || { echo "no spot $1"; return 1; }
  $D "$DEVICE" touch $p 0.08
}
# typing TEXT: with the keyboard on screen, a key at a time. devicehubctl's own type looks for the space bar, which a web
# address's keyboard and the number pad don't have. A box that starts a sentence shows its first keys as capitals.
typing() {
  local IFS=$' \t\n' k i ch
  for k in 1 2 3 4 5; do $D "$DEVICE" tree > $TREE 2>&1; has "${1:0:1}" && break; sleep 1; done
  for ((i = 0; i < ${#1}; i++)); do ch=${1:$i:1}; $D "$DEVICE" tap "$ch" > /dev/null 2>&1 || $D "$DEVICE" tap "$(printf %s "$ch" | tr a-z A-Z)" 2>&1 || { echo "no key $ch on the keyboard"; return 1; }; done
}
# tapback: a real touch on the system's Back, where iOS put it in this posture (-findBack YES).
tapback() { local IFS=$' \t\n' p c; c=$(caches) && p=$(head -1 "$c/back-at.txt" 2>/dev/null); if [ -z "$p" ] || [ "$p" = none ]; then echo "no back: $p"; return 1; fi; $D "$DEVICE" touch $p 0.08; }
PORT=9001
film() {
  local n=$1 d=$2 tail=$3 touches=$4; shift 4
  xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=$d --force dist/macpro-$n.mp4 > /dev/null 2>&1 & REC=$!
  sleep 3
  xcrun simctl launch "$DEVICE" $MAC -address http://127.0.0.1:$PORT -frameLog YES "$@" > /dev/null
  sleep ${PRE:-8}
  ( IFS=';'; k=0; for t in $touches; do
      k=$((k + 1))
      if [ "${t#!}" != "$t" ]; then out=$(eval "${t#!}" 2>&1); else out=$(eval "$D \"$DEVICE\" $t" 2>&1); fi
      rc=$?; [ -n "$out" ] && echo "$out" | cut -c1-300
      if [ $rc != 0 ]; then
        { echo "touch failed in $n: $t"; echo "   on screen instead: $(onscreen)"; } | tee -a dist/PROBLEMS.txt
        xcrun simctl io "$DEVICE" screenshot --display=$d "dist/miss-$n-$k.png" > /dev/null 2>&1
        # The jail's set: a step that finds nothing ends the film's steps and turns the run red (it ran on, and the films
        # after the miss showed a page nobody had asked for).
        [ "$MP_SET" = jail ] && { echo "::error::$n: nothing found for: $t"; break; }
      fi
      sleep ${GAP:-2.5}
    done )
  sleep $tail
  xcrun simctl io "$DEVICE" screenshot --display=$d dist/macpro-$n-end.png > /dev/null 2>&1
  kill -INT $REC; ended $REC
  xcrun simctl terminate "$DEVICE" $MAC || true
  kept dist/macpro-$n.mp4
}
shot() {
  local n=$1 d=$2 wait=$3; shift 3
  xcrun simctl launch "$DEVICE" $MAC -address http://127.0.0.1:$PORT "$@" > /dev/null
  sleep $wait
  xcrun simctl io "$DEVICE" screenshot --display=$d dist/macpro-$n.png > /dev/null 2>&1
  xcrun simctl terminate "$DEVICE" $MAC || true
}
. ci/installs-films.sh
. ci/jail-films.sh
posture() {
  [ "$MP_SET" = installs ] && { installfilms "$1" "$2"; return; }
  [ "$MP_SET" = jail ] && { jailfilms "$1" "$2"; return; }
  local d=$1 x=$2 sx=$3 sy=$4 look=$5 hx=$6 hy=$7 hw=$8 lx=$9 ly=${10} ax=${11} ay=${12}
  date; echo "posture $x"
  # Polish 12-15: every tab, Settings (cold and from the gear), the metric page, the Screen, Claude's sign-in.
  for T in 0 1 2 5 6; do shot tab$T$x $d 9 -tab $T; done
  shot tab9$x $d 9 -tab 9
  PRE=8 GAP=2 film gear$x $d 3 "tap gear" -tab 0
  shot history$x $d 9 -tab 0 -openHistory cpu
  # Round 3 (12-22, the time axis): every period, round clock times and every line labelled where it fits;
  # the same chart for memory, download and a temperature; then a film switching 1 h, 6 h, 24 h and a slow scrub
  # (slower than 20 pt/s, so the 0.4 s hold starts it) across at least one round line.
  for H in 1 6 24; do shot history-${H}h$x $d 9 -tab 0 -openHistory cpu -historyHours $H; done
  shot history-mem-1h$x $d 9 -tab 0 -openHistory mem -historyHours 1
  shot history-rx-6h$x $d 9 -tab 0 -openHistory rx -historyHours 6
  shot history-temp-24h$x $d 9 -tab 0 -openHistory "temp:CPU" -historyHours 24
  # Round 5: a slow scrub at 6 h and at 24 h too (the readout's exact times), then 1 h.
  PRE=9 GAP=3 film history-axis$x $d 3 "!tapspot range.6;drag $hx $hy $(python3 -c "print(round($hx+$hw,3))") $hy 5;!tapspot range.24;drag $hx $hy $(python3 -c "print(round($hx+$hw,3))") $hy 5;!tapspot range.1;drag $hx $hy $(python3 -c "print(round($hx+$hw,3))") $hy 5" -tab 0 -openHistory cpu -findBack YES
  shot screen$x $d 10 -tab 0 -pose screen -openScreen YES
  PORT=9083 shot claude-signin-card$x $d 10 -tab 2
  PORT=9083 shot claude-signin-sheet$x $d 10 -tab 2 -openLink macproapp://claude/signin
  PORT=9001 shot claude-end$x $d 9 -tab 2 -pose claudecard
  PORT=9001
  # Control's Files card and its pages: whole-point rows (no 1 px gap), folders, Quick Look sliding in.
  shot control$x $d 10 -tab 5
  # Control arriving cold (owed since 12-15: Sent recently must not jump in under the cards).
  PRE=6 film control-arrive$x $d 4 "" -tab 5
  shot files$x $d 10 -tab 5 -pose files
  shot files-desktop$x $d 10 -tab 5 -pose filesdesktop
  # Round 4 (flatten): folders open in place, any depth, on the one page; a second tap closes one. Round 5: three
  # levels (Receipts › 2026 › December), each read in 1.5 s by the mock and read ahead, so each opens on its contents.
  PRE=9 GAP=3 film files-folder$x $d 3 "tap files.folder.Receipts;tap files.folder.2026;tap files.folder.December;tap files.folder.Receipts;tap 'files.folder.From iPhone'" -tab 5 -pose files
  # Round 5: Open on the Mac from a file's row (asked first) and from its preview (said in words).
  PRE=9 GAP=3 film files-onmac$x $d 4 "tap 'files.onmac.$look';!again 'Open on the Mac'" -tab 5 -pose files
  PRE=9 GAP=4 film files-look-onmac$x $d 4 "tap 'files.file.$look';!tapspot bar.Open_on_Mac $lx $ly" -tab 5 -pose files -findBack YES
  PRE=9 GAP=4 film files-fetch$x $d 9 "tap 'files.file.$look'" -tab 5 -pose files
  PRE=9 GAP=4 film files-image$x $d 9 "tap 'files.file.Screenshot 2026-12-13 at 22.14.06.png'" -tab 5 -pose files
  # Round 3: a film and a Pages document in Quick Look (the mock serves a film this run recorded, and a Pages zip
  # with its preview). Folded the film's row is below the fold: the list is dragged up first.
  PRE=9 GAP=4 film files-movie$x $d 9 "drag 0.3 0.8 0.3 0.45 0.6;tap 'files.file.IMG_3988.MOV'" -tab 5 -pose files
  PRE=9 GAP=4 film files-pages$x $d 9 "tap 'files.file.Shift swap.pages'" -tab 5 -pose filesdesktop
  # Control's Sound card: cold arrival, mute twice, the volume dragged from its thumb (this posture's place), the output menu.
  PORT=9001 PRE=12 GAP=2.5 film sound$x $d 3 "tap sound.mute;tap sound.mute;drag $sx $sy $(python3 -c "print(round($sx-0.15,3))") $sy 1.2;tap sound.output.hk" -tab 5 -pose sound
  # Check & restart (macpro-cycle-1215, merged): last run in order, two needing him, and the button pressed.
  PORT=9091 shot cycle-ok$x $d 11 -tab 5 -openLink macproapp://health
  PORT=9093 shot cycle-needs$x $d 11 -tab 5 -openLink macproapp://health
  PRE=10 GAP=1 PORT=9092 film cycle-press$x $d 24 "tap cycle-start" -tab 5 -openLink macproapp://health
  # Round 5: Control › Restart the Mac…: Everything arrives with the Restart section leading, nothing scrolling
  # after; its checks opened in place. Then the section's red state.
  PRE=10 GAP=3 PORT=9091 film restart-section$x $d 4 "!seek 0.3 'Restart the Mac…';tap restart.checks" -tab 5
  PORT=9001
  shot restart-open$x $d 11 -tab 5 -pose restart
  shot restart-red$x $d 11 -tab 5 -pose restartred
  # Everything's parts opened in place (folded, upright; open flat in the card beside): macOS patches with Check for
  # updates asked and run; then the dashboard's Bridge row opened and its Restart asked (the question left up).
  PRE=10 GAP=3 film everything-parts$x $d 16 "!seek 0.3 part.oclp;!seek 0.3 health.macos.check;!again 'Check now'" -tab 5 -openLink macproapp://health
  PRE=10 GAP=3 film everything-links$x $d 4 "!seek 0.3 part.bridge;!seek 0.3 link.bridge;!seek 0.3 link.bridge.restart" -tab 5 -openLink macproapp://health
  # A link restarted for real: asked, its key waiting, "Starting", then up again with "Started just now".
  PRE=10 GAP=3 film link-restart$x $d 24 "!seek 0.3 part.bridge;!seek 0.3 link.public;!seek 0.3 link.public.restart;!answer 'Restart Public link?' Restart" -tab 5 -openLink macproapp://health
  # The merged macOS & updates page: from Status's row, and with an upgrade waiting (it leads with Upgrade), scrolled.
  # Round 5: the log's Show all opens in place, once, and the page scrolls to its last line (no box inside it).
  PRE=9 GAP=3 film macos-merged$x $d 4 "!seek 0.3 upgrade.log.toggle 'Show all';drag 0.3 0.85 0.3 0.15 0.6;drag 0.7 0.85 0.7 0.15 0.6;drag 0.3 0.85 0.3 0.15 0.6;drag 0.7 0.85 0.7 0.15 0.6;drag 0.3 0.85 0.3 0.15 0.6;drag 0.7 0.85 0.7 0.15 0.6" -tab 5 -pose upgrade-room
  # The macOS page's one update check, asked (the question left up), and a given-up install started again (9026).
  PRE=10 GAP=3 film macos-check$x $d 18 "!seek 0.3 macos.check;!again 'Check now'" -tab 0 -pose macosrow -openLink macproapp://macos
  # The same press when nothing new starts (9025): it says so after 20 s.
  PORT=9025 PRE=10 GAP=3 film update-quiet$x $d 30 "!seek 0.3 macos.check;!again 'Check now'" -tab 0 -pose macosrow -openLink macproapp://macos
  PORT=9026 PRE=10 GAP=3 film start-again$x $d 4 "!seek 0.3 macos.startagain" -tab 0 -pose macosrow -openLink macproapp://macos
  PORT=9001
  # Back, a real touch where iOS put it: Everything, the macOS page, and History with its processes all shown.
  PRE=10 GAP=3 film back-everything$x $d 4 "!tapback" -tab 5 -openLink macproapp://health -findBack YES
  PRE=10 GAP=3 film back-macos$x $d 4 "!tapback" -tab 0 -pose macosrow -openLink macproapp://macos -findBack YES
  PRE=9 GAP=3 film back-history$x $d 4 "!seek 0.4 procs.all;!tapback" -tab 0 -openHistory cpu -findBack YES
  # History's row → Quit? → Music holds on (the mock) → Force Quit.
  PRE=9 GAP=4 film history-quit$x $d 9 "drag 0.5 0.85 0.5 0.2 0.8;tap procs.row.43;!answer 'Quit Music?' Quit;!answer 'Music didn’t quit. Force it?' 'Force Quit'" -tab 0 -openHistory cpu
  # Show all, then a program that stays even when forced (Finder): the last word is that it is still running.
  PRE=9 GAP=4 film history-quit-stays$x $d 8 "!seek 0.4 procs.all;!seek 0.4 procs.row.50;!answer 'Quit Finder?' Quit;!answer 'Finder didn’t quit. Force it?' 'Force Quit'" -tab 0 -openHistory cpu
  # Passwords on Control with two made-up saved logins (-ciLogins, memory only): one filled, one deleted from its
  # red key (asked first), New sign-in opened in place, a password typed, Fill on Mac.
  PRE=9 GAP=3 film logins$x $d 4 "!seek 0.3 logins.fill.Apple;!seek 0.3 logins.delete.Google;!again Delete;!seek 0.3 logins.new;!seek 0.3 logins.password;!typing example;!Y1=0.4 Y2=0.15 seek 0.3 logins.fillnew" -tab 5 -ciLogins Apple,Google
  # Add from a link on Apps: opened in place, a link typed, Get, then the field (and the keyboard) gone.
  PRE=9 GAP=3 film add-link$x $d 12 "!seek 0.3 add.link;!seek 0.3 add.link.field;!typing x.co/a.ipa;tap add.link.get" -tab 1
  # Settings: the Custom budget field typed into and saved.
  PRE=9 GAP=3 film budget$x $d 4 "tap budget.field;!typing 75;tap budget.save" -tab 9 -pose budget-custom
  shot macos-page$x $d 10 -tab 0 -pose macosrow -openLink macproapp://macos
  # The Dashboard: Music first, then the pages as keys of their own (a few pressed).
  PRE=10 GAP=2.5 film dash-pages$x $d 3 "!seek 0.3 page.overview;!seek 0.3 page.storage;!seek 0.3 page.temps" -tab 6 -pose consoleboard
  # History lists its processes on its page; Show all opens the rest in place.
  PRE=9 GAP=3 film history-procs$x $d 3 "!seek 0.4 procs.all" -tab 0 -openHistory cpu
  PORT=9001
  # 12-21: Apps' open apps, all hidden by the Console but Terminal (round 3, real proportions): Google Chrome's row's menu says Show on the Mac, Terminal's Hide on the Mac
  # (pressed: "Hidden on the Mac" grey in the figures' place for 3 s, the rows never moving).
  shot apps$x $d 9 -tab 1 -pose apps
  # Round 3: every press made, in every posture, by the items' words (an item with an identifier never reached the
  # tree), and no status-bar touch to close a menu (it scrolled Apps to the top, Terminal off screen upright).
  # Chrome shown, Terminal hidden, then both put back, so the next posture starts the same; the tree is logged if an
  # item can't be found.
  # A menu item reaches DeviceHub's tree up to ~8 s after the menu opens (CI 6d7ccad): tried again 3 s later; on a
  # miss the tree is logged and the menu closed, so the next row can be tapped. The mock's apps are put back first.
  # Round 3b: then by place, the row's icon, which the menu's one item opens over (BackFinder's spot).
  curl -s -X POST http://127.0.0.1:9001/mock/reset-apps > /dev/null
  PRE=9 GAP=3.5 film apps-menu$x $d 4 "tap 'apps.show.Google Chrome';tap apps.hide.Terminal;tap apps.show.Terminal;tap 'apps.hide.Google Chrome'" -tab 1 -pose apps
  # The mock's 9001 has the Mac's display asleep, as his is: Show says "Shown; the Mac's screen is off". 9025 has it
  # awake: Show brings Chrome in front ("On screen on the Mac", the row "On screen ·"), then Hide puts it back.
  curl -s -X POST http://127.0.0.1:9001/mock/reset-apps > /dev/null
  # Presses that answer (12-22): Launch another app › Safari: "Opening Safari…" with a spinner, "Safari is open" and
  # its row; then VLC, which the mock refuses after 1.5 s: the reason, in red, in the row's place. Copy from Mac waits
  # 2.5 s in its circle, then ticks. The Screen's panel › Music is refused: a short line over the picture.
  PRE=9 GAP=4.5 film apps-launch$x $d 3 "!seek 0.7 apps.launch 'Launch another app';!again Safari;!seek 0.7 apps.launch 'Safari is open' 'Launch another app';!again VLC" -tab 1 -pose apps
  curl -s -X POST http://127.0.0.1:9001/mock/reset-apps > /dev/null
  PRE=9 GAP=1.2 film quick-copy$x $d 4 "tap 'Copy from Mac'" -tab 0
  # The Screen's own login sheet: Control's rows, a red key and its question (round 6: a swipe was the only way).
  PRE=14 GAP=3 film screen-login$x $d 3 "tap 'Sign In';tap logins.delete.Google;!again Delete" -tab 0 -pose screenpanel -openScreen YES -ciLogins Apple,Google
  PRE=14 GAP=2 film screen-refused$x $d 3 "!Y1=0.45 Y2=0.2 seek 0.25 panel.app.Music" -tab 0 -pose screenpanel -openScreen YES
  # Quit judged by the Mac's list read after the press (round 6): Music goes 3 s after it is asked; Finder stays, and is
  # offered Force Quit.
  PRE=9 GAP=4 film apps-quit$x $d 12 "!seek 0.7 'Quit Music';!again Quit;!seek 0.7 'Quit Finder';!again Quit" -tab 1 -pose apps
  curl -s -X POST http://127.0.0.1:9001/mock/reset-apps > /dev/null
  PORT=9025 PRE=9 GAP=3.5 film apps-awake$x $d 4 "tap 'apps.show.Google Chrome';tap 'apps.hide.Google Chrome'" -tab 1 -pose apps
  PORT=9001
  # Keep Playing on Mac (macpro-takeover-1211, merged 12-21): both states still, then pressed and handed back.
  PORT=9071 shot takeover-paused$x $d 11 -tab 6 -pose consoleboard -openLink macproapp://music
  PORT=9072 shot takeover-onmac$x $d 11 -tab 6 -pose consoleboard -openLink macproapp://music
  PRE=10 PORT=9072 film takeover-back$x $d 5 "tap music.handback" -tab 6 -pose consoleboard -openLink macproapp://music
  # Round 4: what the ••• menu held is on the card (Continue on iPhone, End Session), seen without a tap.
  PRE=10 PORT=9071 film music-actions$x $d 3 "" -tab 6 -pose consoleboard -openLink macproapp://music
  PORT=9001
  # Round 5, Music idle (9001): a tap on the card itself opens AirPlay, and so does its one AirPlay key.
  PRE=10 GAP=3 film music-card-tap$x $d 4 "!tapspot music.art $ax $ay" -tab 6 -pose consoleboard -findBack YES
  PRE=10 GAP=3 film music-choose$x $d 4 "tap music.choose" -tab 6 -pose consoleboard
  # A session (9061): the speaker capsule asked and let go, Continue on iPhone, End Session asked and ended.
  # The question's own End Session, not the card's capsule of the same words (round 5 pressed that one again).
  PORT=9061 PRE=10 GAP=4 film music-press$x $d 14 "tap switch.speaker;!again 'Let HK Invoke Go';tap music.end;!answer 'End the session?' 'End Session'" -tab 6 -pose consoleboard -openLink macproapp://music
  PORT=9061 PRE=10 GAP=3 film music-continue$x $d 4 "tap music.continue" -tab 6 -pose consoleboard -openLink macproapp://music
  # And refused, both (9065): the reason on the card, everything back as it was.
  PORT=9065 PRE=10 GAP=5 film music-refused$x $d 4 "tap switch.speaker;!again 'Let HK Invoke Go';tap music.end;!answer 'End the session?' 'End Session'" -tab 6 -pose consoleboard -openLink macproapp://music
  # Idle 15 s, a session 15-40 s, idle again (9070): nothing under the card moves on the Dashboard.
  PORT=9070 PRE=6 film music-flow$x $d 44 "" -tab 6 -pose consoleboard
  PORT=9001
  # The AirPlay card's cover, which the Mac fails twice before it has it: it must arrive by itself.
  PORT=9091 PRE=4 film cover-retry$x $d 10 "" -tab 6 -pose consoleboard -openLink macproapp://music
  # Last in the posture (12-21): the press and the handback, Apple Music already granted, so no question can stay up
  # over the next posture's shots.
  PRE=12 GAP=6 PORT=9071 film takeover-press$x $d 4 "tap music.takeover;tap music.handback" -tab 6 -pose consoleboard -openLink macproapp://music
  PORT=9001
  # Status once more at the end of the posture (round 3: tab0-open was the Home Screen in round 2).
  shot status-end$x $d 10 -tab 0
}
# The Mac in trouble (12-23, ci/mock-link.js, a port each): what the app says, when, and what a press does meanwhile.
# Judged by: "Can't reach the Mac" only in link-away; nothing said before about 25 s; figures and the song going on
# within about 5 s of a dead connection; every press answered with what happened.
linkfilms() {
  local d=$1 x=$2
  date; echo "link films $x"
  # First an ordinary look, so there is a last reading to open on.
  shot link-before$x $d 9 -tab 6
  PORT=9101 PRE=2 film link-restart$x $d 56 "" -tab 6
  PORT=9102 PRE=10 film link-press-restarting$x $d 12 "tap music.next" -tab 6
  PORT=9103 PRE=2 film link-busy$x $d 60 "" -tab 5
  PORT=9104 PRE=2 film link-dead$x $d 28 "" -tab 6
  PORT=9104 PRE=2 film link-dead-status$x $d 28 "" -tab 0
  PORT=9105 PRE=2 film link-slowpage$x $d 56 "" -tab 5 -openLink macproapp://control/storage
  PORT=9106 PRE=2 film link-music-quiet$x $d 36 "" -tab 6
  PORT=9107 PRE=10 GAP=8 film link-speaker$x $d 8 "tap switch.speaker;tap switch.speaker" -tab 6
  PORT=9108 PRE=10 GAP=6 film link-end$x $d 14 "tap music.end;!answer 'End the session?' 'End Session'" -tab 6
  PORT=9109 PRE=2 film link-music-flow$x $d 46 "" -tab 6
  PORT=9109 PRE=2 film link-sound$x $d 28 "" -tab 5
  PORT=9110 PRE=2 film link-speaker-lost$x $d 26 "" -tab 6
  # The bridge of 12-23 and the one before it: the key does what it shows; his volume holds, then the Mac's own turn to 35
  # shows; dist/mock.log has every command sent (pause, play; on 9112 each is refused once, then playpause).
  PORT=9111 PRE=10 GAP=4 film music-key$x $d 16 "tap music.playpause;tap music.playpause" -tab 6
  PORT=9112 PRE=10 GAP=4 film music-key-older$x $d 6 "tap music.playpause;tap music.playpause" -tab 6
  PORT=9111 PRE=2 film music-volume$x $d 32 "" -tab 6 -musicPress volume
  PORT=9113 PRE=2 film music-no-speaker$x $d 14 "" -tab 6
  PORT=9199 PRE=2 film link-away$x $d 44 "" -tab 6
  PORT=9199 PRE=2 film link-away-status$x $d 44 "" -tab 0
  PORT=9001
}
# What the outside read held the app for (12-23, ci/mock-land.js, a port each). Judged by:
#   land-open-unlisted  never "is open": a question mark, "doesn’t list VLC as open", in grey, gone after 6 s
#   land-open-unheard   the same, "hasn’t answered since"; never a tick
#   land-gone           Receipts says "That folder isn’t there any more.", the file "That isn’t on the Mac any more."
#   land-speaker        "That speaker isn’t paired with the Mac any more.", the speaker shown as before
#   land-admin          "Needs admin: run it on the Mac.", nothing about this iPhone's account
#   land-message        after 25 s: "this may have been sent", the box empty; Put It Back fills it
#                       (dist/mock.log: "typed into the session" once)
#   land-door           "The Mac dashboard is restarting." until it lets the phone in at 60 s; never "doesn’t recognise"
#   land-apple          Sign In: "can’t sign in to Apple from here yet", no wait, never "stopped answering"
#   land-check          Installed, Update waiting and the patcher's rows there; Check now: "Checking…" at once, "Checked:
#                       nothing new", then Check now again (dist/mock.log: "Software Update asked" once)
#   land-storage        Open Storage under the folders, opening Storage; the risk line under macOS updates
#   land-facts          a link's address and process on the one tap
#   land-swipe          a login swiped away by its Delete, the other still there
#   land-idle-note      nothing playing: what Lyrics and the speaker are for, on the card, nothing cut
landfilms() {
  local d=$1 x=$2
  date; echo "land films $x"
  PORT=9151 PRE=9 film land-open-unlisted$x $d 16 "!seek 0.7 apps.launch 'Launch another app';!again VLC" -tab 1 -pose apps
  PORT=9152 PRE=9 film land-open-unheard$x $d 44 "!seek 0.7 apps.launch 'Launch another app';!again VLC" -tab 1 -pose apps
  PORT=9153 PRE=9 GAP=3 film land-gone$x $d 4 "tap files.folder.Receipts;tap 'files.onmac.setlist.txt';!again 'Open on the Mac'" -tab 5 -pose files
  PORT=9153 PRE=12 GAP=3 film land-speaker$x $d 4 "tap sound.output.hk" -tab 5 -pose sound
  PORT=9153 PRE=10 GAP=3 film land-admin$x $d 4 "!seek 0.3 'Chumby link';tap Restart;!answer 'Restart Chumby link?' Restart" -tab 5 -openLink macproapp://control/startup
  PORT=9154 PRE=11 GAP=2 film land-message$x $d 4 "tap session.message;!typing run;tap Send;!sleep 28;tap session.putback" -tab 2 -pose session
  PORT=9155 PRE=2 film land-door$x $d 72 "" -tab 6
  PORT=9156 PRE=9 GAP=3 film land-apple$x $d 5 "tap apple.signin;tap apple.email;!typing a@b.co;tap apple.password;!typing abcd;tap apple.go" -tab 1
  PORT=9157 PRE=10 GAP=3 film land-check$x $d 16 "!seek 0.3 macos.checknow" -tab 0 -pose macosrow -openLink macproapp://macos
  PORT=9157 PRE=10 GAP=3 film land-storage$x $d 5 "!seek 0.3 upgrade.storage" -tab 5 -pose upgrade-room
  PORT=9001 PRE=10 GAP=3 film land-facts$x $d 3 "!seek 0.3 link.bridge" -tab 5 -openLink macproapp://control/links
  # From the name to the left and no further than half the row: its Delete shows, then is pressed.
  PORT=9001 PRE=9 GAP=3 film land-swipe$x $d 4 "!seekonly 0.3 logins.fill.Google;drag 0.3 0.7 0.3 0.45 0.6;!swiperow logins.row.Google;tap Delete" -tab 5 -ciLogins Apple,Google -findBack YES
  PORT=9001 shot land-idle-note$x $d 11 -tab 6 -pose consoleboard
  PORT=9001
}
# After a rotation: one launch, unfilmed, before the posture's first shot (round 2's first open flat launch was not
# running when its shot was taken: tab0-open showed the Home Screen).
warm() { xcrun simctl launch "$DEVICE" $MAC -address http://127.0.0.1:9001 -tab 0 > /dev/null; sleep 15; xcrun simctl terminate "$DEVICE" $MAC || echo "warm launch was not running" | tee -a dist/sim-notes.log; sleep 2; }
dh_ready closed || true; sleep 5
# The phone has to start the app before anything is filmed: up to three goes, the phone started again between them.
awake() {
  local i t=$SECONDS
  for i in 1 2 3; do
    # Started, and still there 10 s later: only an app that is running can be ended. (A picture was asked for here at first, of
    # no display in particular: a phone with two gives none, so on 12-31 a phone that had started the app was emptied three times.)
    LIMIT=240 xcrun simctl launch "$DEVICE" $MAC -address http://127.0.0.1:9001 -tab 0 && { sleep 10; xcrun simctl io "$DEVICE" screenshot --display=1 dist/awake-$i.png; xcrun simctl terminate "$DEVICE" $MAC; } && { echo "the phone is awake (go $i)"; return 0; }
    [ $i = 3 ] || [ $((SECONDS - t)) -gt 1200 ] && break
    # Its own start had gone wrong (12-31: "Data Migration Failed", and nothing could be opened): emptied, and begun again.
    echo "the phone doesn't start the app (go $i): emptied and started again"
    xcrun simctl shutdown "$DEVICE"; sleep 5; xcrun simctl erase "$DEVICE"; xcrun simctl boot "$DEVICE"; xcrun simctl bootstatus "$DEVICE" -b | tail -2
    xcrun simctl install "$DEVICE" "${APP:-build-sim/Build/Products/Debug-iphonesimulator/MacPro.app}"; xcrun simctl privacy "$DEVICE" grant media-library $MAC
    open "$(dirname "$(xcode-select -p)")/Applications/DeviceHub.app" --args -CurrentDeviceUDID "$DEVICE"; sleep 20; dh_ready closed || true
  done
  echo "the phone never started the app (go $i, $((SECONDS - t)) s)" | tee -a dist/PROBLEMS.txt; exit 1
}
awake
# A film for Quick Look (served by the mock as IMG_3988.MOV) that opens on the app, not the Home Screen: recorded
# once the app is up.
xcrun simctl launch "$DEVICE" $MAC -address http://127.0.0.1:9001 -tab 0 > /dev/null; sleep 20
xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=1 --force dist/qlsample.mov > /dev/null 2>&1 & QREC=$!
sleep 5; kill -INT $QREC; ended $QREC; xcrun simctl terminate "$DEVICE" $MAC || true
# The run's first launch is slow to its first read: once, unfilmed, so every film is an ordinary cold start.
xcrun simctl launch "$DEVICE" $MAC -address http://127.0.0.1:9001 -tab 5 > /dev/null; sleep 25; xcrun simctl terminate "$DEVICE" $MAC || true
case $POSTURE in
folded)
  [ $SET = link ] && linkfilms 1 "" ||
  { [ -n "$MP_SET" ] || landfilms 1 ""; [ $SET = land ]; } ||
  posture 1 "" 0.479 0.59 "Lease renewal.pdf" 0.25 0.55 0.33 0.66 0.07 0.2 0.25 ;;
portrait)
  dh_ready open || true; sleep 5
  $D "$DEVICE" rotate 1 || true; sleep 5; warm
  [ $SET = land ] || [ -n "$MP_SET" ] || linkfilms 3 -portrait
  [ $SET = link ] || [ -n "$MP_SET" ] || landfilms 3 -portrait
  [ $SET = link ] || [ $SET = land ] ||
  posture 3 -portrait 0.40 0.567 setlist.txt 0.30 0.42 0.23 0.594 0.05 0.2 0.2 ;;
open)
  dh_ready open || true; sleep 5; warm
  [ $SET = link ] && linkfilms 3 -open ||
  { [ -n "$MP_SET" ] || landfilms 3 -open; [ $SET = land ]; } ||
  posture 3 -open 0.688 0.359 "Lease renewal.pdf" 0.15 0.60 0.16 0.84 0.071 0.6 0.25 ;;
esac
[ "$MP_SET" = jail ] && { date; [ -s dist/PROBLEMS.txt ] && exit 1; exit 0; }
[ "$MP_SET" = installs ] && { date; exit 0; }
# Round 5: a posture change with a row open, both displays filmed: open flat with Receipts open in Files (then
# Everything with Remote access chosen), folded, open again.
foldfilm() {
  local n=$1 t=$2; shift 2
  xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=3 --force dist/macpro-$n-open.mp4 > /dev/null 2>&1 & R3=$!
  xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=1 --force dist/macpro-$n-folded.mp4 > /dev/null 2>&1 & R1=$!
  sleep 3
  xcrun simctl launch "$DEVICE" $MAC -address http://127.0.0.1:9001 "$@" > /dev/null
  sleep 10
  eval "$D \"$DEVICE\" $t" || { echo "touch failed: $t"; echo "touch failed in $n: $t" >> dist/PROBLEMS.txt; }
  sleep 3; $D "$DEVICE" pose closed; sleep 7
  xcrun simctl io "$DEVICE" screenshot --display=1 dist/macpro-$n-folded.png > /dev/null 2>&1
  $D "$DEVICE" pose open; sleep 7
  xcrun simctl io "$DEVICE" screenshot --display=3 dist/macpro-$n-end.png > /dev/null 2>&1
  kill -INT $R3 $R1; ended $R3 $R1
  xcrun simctl terminate "$DEVICE" $MAC || true
}
[ $POSTURE = open ] && [ $SET = all ] && foldfilm fold-files "tap files.folder.Receipts" -tab 5 -pose files
[ $POSTURE = open ] && [ $SET = all ] && foldfilm fold-everything "tap part.remote" -tab 5 -openLink macproapp://health
date; ls dist | wc -l; du -sh dist
# Any crash of the app, for the logs.
for f in ~/Library/Logs/DiagnosticReports/MacPro*; do [ -f "$f" ] && cp "$f" "dist/crash-$(basename "$f").log"; done; true
