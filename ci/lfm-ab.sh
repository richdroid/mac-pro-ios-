# Two builds of the app measured against each other on one machine, sourced by the ab job of .github/workflows/lastfm.yml after
# ci/lfm-sim.sh and ci/lfm-films.sh. A commit tagged [ab RUN_A RUN_B] runs it alone, on the simulator builds those runs kept.
# (12-25: page openings of two runs differed by half, and four films of the same tap in one run by as much: only the same
# machine at the same time can tell two builds apart.)
# Both are installed side by side, each under its own id with its own data. Nothing is filmed while they are measured, and
# -launchLog is off: with it each named place on a page writes itself to a file, on the main thread in builds before 03a0d70.

ab_app() { APP=local.macpro.LastFM$1; }
ab_box() { xcrun simctl get_app_container "$DEVICE" $APP data 2>/dev/null; }

ab_install() {
  local b
  for b in A B; do
    mkdir -p ab-$b
    ditto -x -k build-$b/LastFM-sim.zip ab-$b
    # The widgets are left out of both: their ids belong to the app's own.
    rm -rf ab-$b/LastFM.app/PlugIns
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier local.macpro.LastFM$b" ab-$b/LastFM.app/Info.plist
    codesign -f -s - --deep ab-$b/LastFM.app
    xcrun simctl install "$DEVICE" ab-$b/LastFM.app && echo "installed $b"
  done
}

# How long the app has run, by its own log (written once a second).
ab_age() { awk 'NR==1{printf "%d", $3; exit}' "$1/Library/Caches/hitches.txt" 2>/dev/null; }
ab_until() { local n=0 a; while [ $n -lt 240 ]; do a=$(ab_age "$1"); [ "${a:-0}" -ge $2 ] && return 0; sleep 0.25; n=$((n + 1)); done; echo "never ran $2 s"; return 1; }

ab_args() { case $1 in row|back) echo "-tab 1 -kind 0";; tile|first*) echo "-hub home";; esac; }

# Where the row and the tile are, in each build (Start's tiles stand higher since a57359d).
ab_places() {
  local p=$1 b s an c xy
  for b in A B; do for s in row tile; do
    ab_app $b; hitches clear
    xcrun simctl launch "$DEVICE" $APP -launchLog YES -hitchLog YES $(ab_args $s) > /dev/null
    sleep 16
    an=row1; [ $s = tile ] && an=${AB_TILE_AT:-tile-topArtist}
    xy=$(aim_still "$(ab_box)" $an)
    echo "$p $b $s $an ${xy:-MISSING}" | tee -a dist/ab/places.txt
    eval "AT_${b}_$s='$xy'"
    xcrun simctl terminate "$DEVICE" $APP
  done; done
}

# One tap: the app opened anew, 10 s of its own time let pass, the tap, then until its page has moved and 3 s more. (The tap itself
# takes up to 8 s to land on a loaded machine: run 240 closed the app 6 s after sending it, and 75 taps of 84 were never read.)
ab_tap() {
  local p=$1 s=$2 i=$3 b=$4 c h at n
  ab_app $b; c=$(ab_box); h=$c/Library/Caches/hitches.txt; hitches clear
  eval "at=\$AT_${b}_$s"
  [ -n "$at" ] || return 1
  xcrun simctl launch "$DEVICE" $APP -hitchLog YES $(ab_args $s) > /dev/null
  ab_until "$c" 10
  $D "$DEVICE" touch $at 0.05 || echo "tap failed $p $s $i $b"
  n=0; while [ $n -lt 100 ] && ! grep -q 'turn page .*moves at' "$h" 2>/dev/null; do sleep 0.25; n=$((n + 1)); done
  [ $n -ge 100 ] && echo "no page $p $s $i $b"
  ab_until "$c" $(($(ab_age "$c") + 3))
  { echo "# $p $s $i $b load $(sysctl -n vm.loadavg)"; cat "$h"; } > dist/ab/$p-$s-$i-$b.txt
  xcrun simctl terminate "$DEVICE" $APP
}

# Back by a tap: the row's page opened, 4 s for it to be whole and at rest, Back, then 4 s more.
ab_back() {
  local p=$1 i=$2 b=$3 c h n
  ab_app $b; c=$(ab_box); h=$c/Library/Caches/hitches.txt; hitches clear
  eval "at=\$AT_${b}_row"
  [ -n "$at" ] || return 1
  xcrun simctl launch "$DEVICE" $APP -hitchLog YES $(ab_args back) > /dev/null
  ab_until "$c" 8
  $D "$DEVICE" touch $at 0.05 || echo "tap failed $p back $i $b"
  n=0; while [ $n -lt 100 ] && ! grep -q 'turn page .*moves at' "$h" 2>/dev/null; do sleep 0.25; n=$((n + 1)); done
  ab_until "$c" $(($(ab_age "$c") + 4))
  $D "$DEVICE" touch $AB_BACK 0.05 || echo "back failed $p $i $b"
  n=0; while [ $n -lt 100 ] && ! grep -q 'turn back .*moves at' "$h" 2>/dev/null; do sleep 0.25; n=$((n + 1)); done
  [ $n -ge 100 ] && echo "no way back $p $i $b"
  ab_until "$c" $(($(ab_age "$c") + 4))
  { echo "# $p back $i $b load $(sysctl -n vm.loadavg)"; cat "$h"; } > dist/ab/$p-back-$i-$b.txt
  xcrun simctl terminate "$DEVICE" $APP
}
# The first tap of a launch, landing on a tile 1 or 2 s after Start is drawn (early_touch), with no kept picture of Start.
ab_first() {
  local p=$1 w=$2 i=$3 b=$4 c h n
  ab_app $b; c=$(ab_box); h=$c/Library/Caches/hitches.txt; hitches clear; rm -rf "$c/Library/Caches/launch"
  eval "at=\$AT_${b}_tile"
  [ -n "$at" ] || return 1
  early_touch $AB_DISPLAY "${at/ /,},$w"
  xcrun simctl launch "$DEVICE" $APP -launchLog YES -hitchLog YES $(ab_args first) $( [ -n "$AB_WARM" ] && [ $b = B ] && echo "-noHubWarm YES") > /dev/null
  n=0; while [ $n -lt 160 ] && ! grep -qE 'turn (hub|page) .*moves at' "$h" 2>/dev/null; do sleep 0.25; n=$((n + 1)); done
  [ $n -ge 160 ] && echo "no hub $p first$w $i $b"
  ab_until "$c" $(($(ab_age "$c") + 5))
  { echo "# $p first$w $i $b load $(sysctl -n vm.loadavg)"; cat "$h"; } > dist/ab/$p-first$w-$i-$b.txt
  xcrun simctl terminate "$DEVICE" $APP
  wait $EARLY_PID 2>/dev/null
}
# [ab A B] [only upright] [back and first]: those two alone, upright. The same run twice: one build with (A) and without (B) now
# playing's hub made ahead, the first tap on now playing's tile 1, 2 and 5 s after Start is drawn.
ab_back_first() {
  local i w b
  local waits="1 2"
  AB_BACK="0.06 0.04" AB_DISPLAY=3
  AB_WARM=; [ "${AB% *}" = "${AB#* }" ] && { AB_WARM=1; AB_TILE_AT=tile-now; AB_N=${AB_N:-10}; waits="1 2 5"; }
  ab_places upright
  for i in $(seq 1 ${AB_N:-14}); do
    [ -n "$AB_WARM" ] || for b in A B; do ab_back upright $i $b; done
    for w in $waits; do for b in A B; do ab_first upright $w $i $b; done; done
    [ $((i % 4)) = 0 ] && { python3 ci/lfm-ab.py dist/ab > ab-results.txt; ab_publish; }
  done
  python3 ci/lfm-ab.py dist/ab | tee ab-results.txt
  ab_publish
}

ab_round() {
  local p=$1 i s b
  ab_places $p
  for i in $(seq 1 ${AB_ROW:-20}); do for s in row tile; do
    [ $s = tile ] && [ $i -gt ${AB_TILE:-14} ] && continue
    for b in A B; do ab_tap $p $s $i $b; done
  done; done
  python3 ci/lfm-ab.py dist/ab | tee ab-results.txt
  ab_publish
}
# [ab A B] [charts path] [only folded|upright]: Charts used the same way in each build, in turns, filmed: fifteen kinds and stretches chosen,
# the list scrolled, stretches swiped, a row opened and Back, the report and Back, a stretch of days. A round is every film of the one,
# then of the other. ci/lfm-ab-charts.py reads every press and drag: how long the main thread stood in it, and what for.
# A take is void when it opened another number of pages from rows than it was to (-1: void whatever it opened; a third word: another kind of
# opening): said at once, and its records put aside, so it is in no figure.
ab_void() {
  local n f; n=$(grep -c "turn ${3:-page} tap" dist/hitches-$1.txt 2>/dev/null); n=${n:-0}
  [ "$n" = "$2" ] && return 0
  echo "VOID $1: $n pages opened by a tap, wanted $2" | tee -a dist/lands.txt dist/void.txt; echo "::error::VOID $1"
  for f in dist/hitches-$1.txt dist/stalls-$1.txt; do [ -f $f ] && mv $f dist/void-$(basename $f); done
}
# A commit tagged [quick look] takes one round of the swipe, the scroll and Start alone: to name what their long frames are made of.
ab_wants() { [ -z "${AB_ONLY:-}" ] || case " $AB_ONLY " in *" $1 "*) ;; *) false;; esac; }
ab_charts() {
  local p=$1 i b d s back an
  # The simulator's own logging took up to half of a folded swipe's longest frame in both builds (run 288): off, for both.
  export SIMCTL_CHILD_OS_ACTIVITY_MODE=disable
  # Every touch proved before anything is measured: folded, run 288's phone lay the other way up, and each tap and swipe of its folded
  # takes landed turned round (the kinds' tap on a row, a pull for every fling).
  if [ $p = upright ]; then upright; d=3; s=-portrait; back=0.06,0.04; else folded; d=1; s=; back=0.895,0.29; fi
  calibrate portrait $d || { sim_again; calibrate portrait $d; } || { echo "::error::NOT MEASURED: touches land wrong, $p"; echo "NOT MEASURED: touches land wrong" > ab-results.txt; ab_charts_publish; return 1; }
  for b in A B; do ab_app $b; shot ab-ready-$b $d 40 -tab 0; shot ab-ready-charts-$b $d 14 -tab 1; done
  mkdir -p dist/ab
  for i in $(seq 1 ${AB_N:-3}); do for b in A B; do
    ab_app $b
    ab_wants choose && { if [ $p = upright ]; then films_charts_choose -$b$i$s 3 0.193 0.075 0.235 0.39 0.117 0.42; else films_charts_choose -$b$i 1 0.21 0.12 0.36 0.56 0.11 0.66; fi; }
    ab_wants choose && { ab_void charts-choose-$b$i$s 0; }
    ab_wants scroll && { STEPS="slow:9 fling:2 fling:2 fling:2 flingback:2 flingback:1 fling:1" film charts-scroll-$b$i$s $d 22 -tab 1; }
    ab_wants pivot && { Y=0.6 STEPS="side:9 side:2 side:2 side:2 sideback:2 sideback:2" film charts-pivot-$b$i$s $d 22 -tab 1; }
    ab_wants pivot && { grep -q "LANDS WRONG charts-pivot-$b$i$s:" dist/lands.txt && ab_void charts-pivot-$b$i$s -1; }
    ab_wants album && { STEPS="aim=row1:9 tap=$back:4 aim=row2:4 tap=$back:4 shot:3" film charts-album-$b$i$s $d 28 -tab 1; }
    ab_wants album && { ab_void charts-album-$b$i$s 2; }
    ab_wants report && { STEPS="aim=chart-report:9 tap=$back:4 aim=any-time:4 tap=$back:3 shot:4" film charts-report-$b$i$s $d 28 -tab 1; }
    ab_wants date && { STEPS="aim=any-time:9 slow:3 aim=range-from,0.4,0.67:2 tap=$back:4 tap=$back:4 shot:3" film charts-date-$b$i$s $d 30 -tab 1; }
    ab_wants home && { STEPS="fling:9 aim=tile-charts,0.25,0.7:2 tap=$back:5 aim=tile-charts,0.25,0.7:4 shot:4" film charts-home-$b$i$s $d 30 -hub home; }
    # (A tap the machine held for most of a second is a hold, and Start was being arranged: run 288, two takes of six.)
    ab_wants home && { ab_void charts-home-$b$i$s 2 hub; }
    # What he does straight after a page has landed answers at once: a second swipe 0.1 s after it, and a row tapped 0.1 s after the next (the
    # landing takes under 0.5 s). First a tap on nothing (beside the plays), which begins the chain.
    if [ -n "${AB_ONLY:-}" ]; then
      if [ $p = upright ]; then an="0.6,0.28 0.45"; else an="0.6,0.42 0.64"; fi
      STEPS="quick=${an% *}+0.6,0.8,0.6,0.2,0.6+0.57,0.8,0.6,0.2,0.6+0.57,0.5,${an#* }:10 tap=$back:6 quick=${an% *}+0.6,0.8,0.6,0.2,0.6+0.57,0.8,0.6,0.2,0.6+0.57,0.5,${an#* }:5 shot:4" film charts-again-$b$i$s $d 32 -tab 1
      ab_void charts-again-$b$i$s 2
    fi
    # Start arranged, and the tile he chose pressed again and again: run 288 had one frame of 1.8 s there, unexplained.
    [ -n "${AB_ONLY:-}" ] && STEPS="hold=0.13,0.65:9 tap=0.13,0.65:4 tap=0.13,0.65:4 tap=0.13,0.65:4 tap=0.13,0.65:4 shot:3" film charts-arrange-$b$i$s $d 30 -hub home
    done
    { cat dist/void.txt 2>/dev/null; python3 ci/lfm-ab-charts.py dist; } > ab-results.txt; ab_charts_publish
    [ $i = 1 ] && [ "$(wc -l < dist/void.txt 2>/dev/null || echo 0)" -ge 2 ] && { echo "::error::NOT MEASURED ON: two takes of the first round void"; return 1; }
  done
  # The sheet open flat, where the build before had its one share key: a still, to see where its actions stand.
  { [ $p = folded ] && [ -z "${AB_ONLY:-}" ]; } || return 0
  flat
  for b in A B; do ab_app $b; hitches clear
    xcrun simctl launch "$DEVICE" $APP -launchLog YES -tab 1 > /dev/null; sleep 14
    xcrun simctl io "$DEVICE" screenshot --display=3 dist/lfm-ab-ready-flat-$b.png
    if [ $b = A ]; then $D "$DEVICE" touch 0.389 0.624 0.05; else $D "$DEVICE" touch $(aim_at flat share-chart) 0.05; fi; sleep 8
    xcrun simctl io "$DEVICE" screenshot --display=3 dist/lfm-ab-ready-flat-sheet-$b.png
    xcrun simctl terminate "$DEVICE" $APP
  done
  ab_charts_publish
}
ab_charts_publish() {
  { echo "$GITHUB_SHA ab run $GITHUB_RUN_NUMBER $AB charts $CHARTS"; cat ab-results.txt; } > ab-$CHARTS.txt
  local b f
  for b in A B; do for f in dist/stalls-charts-*-$b[0-9]*.txt; do [ -f "$f" ] && [ ! -f "dist/stacks-$(basename "$f" .txt | sed 's/^stalls-//').txt" ] && perl -e 'alarm shift; exec @ARGV' 300 python3 ci/lfm-stall-stacks.py ab-$b/LastFM.app "$f" > "dist/stacks-$(basename "$f" .txt | sed 's/^stalls-//').txt" 2>&1; done; done
  (cd dist && zip -qr ../ab-logs-$CHARTS.zip films.log lands.txt launch-*.txt hitches-*.txt stalls-*.txt stacks-*.txt lfm-ab-ready-*.png 2>/dev/null)
  release; upload ab-$CHARTS.txt ab-logs-$CHARTS.zip
}
ab_publish() {
  { echo "$GITHUB_SHA ab run $GITHUB_RUN_NUMBER $AB"; cat dist/ab/places.txt; cat ab-results.txt 2>/dev/null; } > ab.txt
  (cd dist && zip -qr ../ab-logs.zip ab films.log lands.txt launch-*.txt hitches-*.txt 2>/dev/null)
  release; upload ab.txt ab-logs.zip
}

ab_run() {
  set +e
  mkdir -p dist/ab
  sim_setup ""
  ab_install
  if [ -n "$CHARTS" ]; then
    export SIM_ROOT=$(xcrun simctl list runtimes -j 2>/dev/null | python3 -c 'import json,sys; r=[x for x in json.load(sys.stdin)["runtimes"] if x.get("platform")=="iOS" and x.get("isAvailable")]; print(r[-1]["bundlePath"]+"/Contents/Resources/RuntimeRoot" if r else "")' 2>/dev/null)
    ab_charts $CHARTS; crash_reports
    # The first round's films alone, Start's left out (all of them were over the release's 2 GB, and the job was called failed for it).
    (cd dist && zip -q0 ../films-ab-$CHARTS.zip $(ls lfm-*[AB]1*.mp4 | grep -v home) && zip -qr ../films-ab-$CHARTS.zip crash crashed.txt 2>/dev/null)
    upload films-ab-$CHARTS.zip || echo "the films weren't kept"
    return
  fi
  if [ "$BACK_FIRST" = true ]; then
    ab_app A; upright
    for b in A B; do ab_app $b; shot ab-ready-$b 3 40 -tab 0; shot ab-ready-discover-$b 3 20 -tab 3; done
    ab_back_first; crash_reports; ab_publish
    return
  fi
  ab_app A; folded
  for b in A B; do ab_app $b; shot ab-ready-$b 1 40 -tab 0; shot ab-ready-discover-$b 1 20 -tab 3; done
  ab_round folded
  date
  ab_app B; upright
  ab_round upright
  date
  # The new build's Start open upright, and Start rearranged, left from a page and opened again.
  ab_app B
  STEPS="shot:6 shot:6 shot:6 shot:6 shot:6" film home-tiles-portrait 3 36 -hub home
  STEPS="shot:8 aimhold=tile-week,0.8,0.72:1 shot:2 aim=badge-size,0.9,0.6:1 shot:1 tap=0.02,0.62:2 aim=tile-now,0.3,0.3:2 shot:2 away:1 relaunch:2 shot:1 shot:1 shot:1 shot:2 shot:3" film start-again-portrait 3 34 -hub home
  crash_reports
  ab_publish
  (cd dist && zip -q0 ../films-ab.zip *.mp4 && zip -qr ../films-ab.zip crash crashed.txt 2>/dev/null)
  upload films-ab.zip
}
