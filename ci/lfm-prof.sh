# Rotation's motions profiled (Time Profiler on the main thread) beside the app's own hitch log, so each dropped frame
# is named from its stack, not guessed. Sourced after ci/lfm-sim.sh (DEVICE, D, APP, hitches).
steps() {
  local step cmd wait arg
  for step in $STEPS; do
    cmd=${step%%:*}; wait=${step##*:}
    arg=""; case $cmd in *=*) arg=${cmd#*=}; cmd=${cmd%%=*};; esac
    sleep $wait
    case $cmd in
      side) $D "$DEVICE" drag 0.8 ${Y:-0.75} 0.2 ${Y:-0.75} 0.25 || echo "drag failed";;
      sideback) $D "$DEVICE" drag 0.2 ${Y:-0.75} 0.8 ${Y:-0.75} 0.25 || echo "drag failed";;
      sideslow) $D "$DEVICE" drag 0.75 ${Y:-0.75} 0.35 ${Y:-0.75} 1.2 || echo "drag failed";;
      edgeslow) $D "$DEVICE" drag ${EX:-0.01} 0.5 0.85 0.5 2.5 || echo "drag failed";;
      edge) $D "$DEVICE" drag ${EX:-0.01} 0.5 0.9 0.5 0.8 || echo "drag failed";;
      fling) $D "$DEVICE" drag ${X:-0.5} 0.8 ${X:-0.5} 0.25 0.12 || echo "drag failed";;
      flingback) $D "$DEVICE" drag ${X:-0.5} 0.25 ${X:-0.5} 0.8 0.12 || echo "drag failed";;
      slow) $D "$DEVICE" drag ${X:-0.5} 0.75 ${X:-0.5} 0.35 0.9 || echo "drag failed";;
      tap) $D "$DEVICE" touch ${arg%,*} ${arg#*,} 0.05 || echo "tap failed";;
      # A tap on what the app names (Caches/aim.txt, FilmAim), as the films' aim step (probe 177: the upright first tap).
      aim) local c n=0 xy="" an=${arg%%,*}; c=$(xcrun simctl get_app_container "$DEVICE" $APP data 2>/dev/null)
        while [ $n -lt 20 ]; do xy=$(awk -v k="$an" '$1==k{p=$2" "$3} END{print p}' "$c/Library/Caches/aim.txt" 2>/dev/null); [ -n "$xy" ] && break; sleep 0.5; n=$((n + 1)); done
        if [ -z "$xy" ]; then xy=$(echo "${arg#*,}" | tr , ' '); echo "AIM MISSING $PNAME $an, tapped $xy"; else echo "aim $PNAME $an at $xy"; fi
        $D "$DEVICE" touch $xy 0.05 || echo "tap failed";;
      shot) xcrun simctl io "$DEVICE" screenshot --display=$PDISP dist/prof-$PNAME-$SECONDS.png > /dev/null 2>&1;;
      # Posture changes, as the films make them (posture-home: folded on Start, turned sideways and back).
      open|partial|closed) $D "$DEVICE" pose $cmd || echo "pose failed";;
      portrait) orient portrait $PDISP;;
      landscape) orient landscape $PDISP;;
    esac
  done
}
# prof NAME DISPLAY SECONDS app-args...: launched, profiled from about a second in for SECONDS, STEPS run meanwhile.
prof() {
  PNAME=$1 PDISP=$2; local secs=$3; shift 3
  hitches clear
  local c; c=$(xcrun simctl get_app_container "$DEVICE" $APP data 2>/dev/null) && rm -f "$c/Library/Caches/launch-log.txt"
  local L; L=$(xcrun simctl launch "$DEVICE" $APP -launchLog YES -hitchLog YES "$@"); local PID=${L##*: }
  ( xcrun xctrace record --template 'Time Profiler' --device "$DEVICE" --attach "$PID" --time-limit ${secs}s --output /tmp/p-$PNAME.trace > /tmp/p-$PNAME.log 2>&1 ) & local PROF=$!
  SECONDS=0
  steps
  for _ in $(seq 1 $((secs + 40))); do kill -0 $PROF 2>/dev/null || break; sleep 1; done
  kill $PROF 2>/dev/null; wait $PROF 2>/dev/null
  ( xcrun xctrace export --input /tmp/p-$PNAME.trace --xpath '/trace-toc/run[@number="1"]/data/table[@schema="time-profile"]' > /tmp/p-$PNAME.xml 2>/dev/null ) & local EXP=$!
  for _ in $(seq 1 90); do kill -0 $EXP 2>/dev/null || break; sleep 1; done
  kill $EXP 2>/dev/null
  { [ -s /tmp/p-$PNAME.xml ] && python3 ci/lfm-stalls.py /tmp/p-$PNAME.xml 6 > dist/stalls-$PNAME.txt 2>&1; } || { echo "profile failed"; tail -8 /tmp/p-$PNAME.log; } > dist/stalls-$PNAME.txt
  rm -rf /tmp/p-$PNAME.trace /tmp/p-$PNAME.xml
  hitches $PNAME
  c=$(xcrun simctl get_app_container "$DEVICE" $APP data 2>/dev/null) && cp "$c/Library/Caches/launch-log.txt" dist/launch-$PNAME.txt 2>/dev/null
  xcrun simctl terminate "$DEVICE" $APP || true
  echo "== $PNAME: $(head -1 dist/hitches-$PNAME.txt 2>/dev/null)"; head -40 dist/stalls-$PNAME.txt
  sleep 2
}
# Everything profiled in one posture (suffix, display).
profile_all() {
  local x=$1 d=$2
  # Launch on home and left: the first seconds (the rest films' 1-3 s freezes).
  STEPS="shot:6 shot:6" prof p-launch-home$x $d 14 -hub home
  STEPS="shot:6 shot:6" prof p-launch-you$x $d 14 -tab 0
  # Home: a tile tapped (turnstile out, hub in), Back by its button, then the now-playing tile and Back by the edge.
  STEPS="shot:5 tap=0.25,0.70:1 shot:3 tap=${BACKAT:-0.895,0.29}:1 shot:3 tap=0.3,0.45:1 shot:3 edgeslow:1 shot:3" prof p-home-tap$x $d 24 -hub home
  # The panorama swiped through and back.
  Y=0.6 STEPS="side:5 side:2 side:2 sideback:2 sideback:2 sideback:2 shot:1" prof p-home-pan$x $d 20 -hub home
  # Pivots: now playing through and round, the profile hub round (the wrap).
  Y=0.6 STEPS="side:5 side:2 side:2 side:2 sideback:2 sideback:2 shot:1" prof p-pivot-now$x $d 20 -hub nowPlaying
  Y=0.6 STEPS="side:5 side:2 side:2 side:2 side:2 sideback:2 shot:1" prof p-pivot-profile$x $d 20 -hub profile
  # A row's page pushed and popped (charts), and a long list scrolled (history).
  STEPS="tap=0.4,0.62:6 shot:3 tap=${BACKAT:-0.895,0.29}:1 shot:2 tap=0.4,0.62:2 shot:3 edgeslow:1 shot:2" prof p-tap-artist$x $d 22 -tab 1 -kind 0
  STEPS="slow:5 fling:2 fling:2 fling:2 flingback:2 flingback:2" prof p-scroll-history$x $d 18 -hub history
}

# The motions filmed (Release build), for the gate to read frame by frame beside each film's hitch log.
films_all() {
  local x=$1 d=$2
  STEPS="shot:4 tap=0.25,0.70:2 shot:1 shot:2 tap=${BACKAT:-0.895,0.29}:2 shot:1 shot:2" film home-tap$x $d 18 -hub home
  STEPS="tap=0.25,0.70:6 shot:2 edgeslow:1 shot:1 shot:3" film home-swipe$x $d 18 -hub home
  STEPS="tap=0.3,0.45:6 shot:2 tap=${BACKAT:-0.895,0.29}:2 shot:2" film home-now$x $d 16 -hub home
  Y=0.6 STEPS="side:6 shot:2 side:2 shot:2 side:2 shot:2 sideback:2 shot:1 sideback:2 sideback:2 shot:2" film home-pan$x $d 26 -hub home
  STEPS="shot:8 shot:8" film home-tiles$x $d 20 -hub home
  Y=0.6 STEPS="side:6 shot:2 side:2 shot:2 side:2 shot:2 sideback:2 shot:2" film pivot-wrap$x $d 22 -hub profile
  Y=0.6 STEPS="side:6 shot:2 side:2 shot:2 side:2 shot:2 sideback:2 sideback:2 sideback:2 shot:2" film pivot-now$x $d 26 -hub nowPlaying
  Y=0.6 STEPS="side:6 shot:2 side:2 shot:2 sideback:2 shot:2" film pivot-charts$x $d 20 -tab 1
  Y=0.6 STEPS="side:6 shot:2 edgeslow:2 shot:1 shot:3" film edge-back-pivot$x $d 18 -hub discover
  STEPS="tap=0.4,0.62:7 shot:1 shot:2 tap=${BACKAT:-0.895,0.29}:1 shot:1 shot:2" film tap-artist$x $d 18 -tab 1 -kind 0
  STEPS="slow:6 shot:2 fling:2 shot:2 fling:2 shot:2 flingback:2" film scroll-history$x $d 18 -hub history
  STEPS="shot:8 relaunch:2 shot:1 shot:2 shot:4" film launch-warm$x $d 20 -hub home
  # The detail pages' tops, opened from the charts and left at rest (the tray band only once scrolled).
  STEPS="tap=0.4,0.62:7 shot:3 slow:2 shot:2" film tap-album$x $d 16 -tab 1 -kind 1
}
# Scrolling as Richard named it (2026-11-25: "the side scrolling and scrolling in general is wayyy off"): a pivot and the
# panorama dragged slowly and thrown short, and a long list scrolled, flung to its foot, pulled past both ends.
films_scroll() {
  local x=$1 d=$2
  # A swipe turns a page, a slow drag under half a page springs back, each flick turns exactly one (run 9: sideslow's
  # 0.4 of the screen passes half a panorama section or an open-flat pane, as it did in 63; sideshort is 0.2).
  EXPECT="1 0 1 1" Y=0.6 STEPS="side:6 shot:2 sideshort:2 shot:2 flick:2 shot:2 flick:2 shot:2" film swipe-pivot$x $d 22 -hub profile
  # Open flat, home has no panorama (start and menu side by side): nothing to land.
  local he="0 1 -1"; [ "$x" = -open ] && he=""
  EXPECT="$he" Y=0.6 STEPS="sideshort:6 shot:2 flick:2 shot:2 sideback:2 shot:2" film swipe-home$x $d 20 -hub home
  STEPS="pull:6 shot:1 slow:2 fling:1 fling:1 fling:1 fling:1 push:2 shot:1 flingback:2 flingback:1 shot:2" film scroll-long$x $d 26 -hub history
}
# The folded wrap-back swipe that sprang back once (run 63 gate, blocker 1), three more times.
films_wrap() {
  for r in 1 2 3; do
    Y=0.6 STEPS="side:6 shot:2 side:2 shot:2 side:2 shot:2 sideback:2 shot:2 sideback:2 shot:2" film pivot-wrap-again$r 1 24 -hub profile
  done
}

# Build 62's motions, the ones Richard named (taps, Back, pans, pivots, pushes, launch), for the before numbers.
films_before() {
  local x=$1 d=$2
  STEPS="shot:4 tap=0.25,0.70:2 shot:1 shot:2 tap=${BACKAT:-0.895,0.29}:2 shot:1 shot:2" film home-tap$x $d 18 -hub home
  STEPS="tap=0.25,0.70:6 shot:2 edgeslow:1 shot:1 shot:3" film home-swipe$x $d 18 -hub home
  Y=0.6 STEPS="side:6 shot:2 side:2 shot:2 side:2 shot:2 sideback:2 shot:1 sideback:2 sideback:2 shot:2" film home-pan$x $d 26 -hub home
  Y=0.6 STEPS="side:6 shot:2 side:2 shot:2 side:2 shot:2 sideback:2 shot:2" film pivot-wrap$x $d 22 -hub profile
  Y=0.6 STEPS="side:6 shot:2 side:2 shot:2 side:2 shot:2 sideback:2 sideback:2 sideback:2 shot:2" film pivot-now$x $d 26 -hub nowPlaying
  STEPS="tap=0.4,0.62:7 shot:1 shot:2 tap=${BACKAT:-0.895,0.29}:1 shot:1 shot:2" film tap-artist$x $d 18 -tab 1 -kind 0
  STEPS="shot:8 relaunch:2 shot:1 shot:2 shot:4" film launch-warm$x $d 20 -hub home
}

# A command given SECS at most (macOS has no timeout(1)): interrupted first, as xctrace finishes its file on SIGINT,
# then a minute to write it before it is killed (run 166: 15 s was too short and every trace came back unreadable).
lim() {
  local s=$1; shift
  "$@" & local p=$!
  ( sleep $s < /dev/null > /dev/null 2>&1; echo "lim: interrupting after $s s: $*" >&2
    ps -axo pid,etime,command | grep -iE 'xctrace|instrument|ktrace|DTServiceHub|SecurityAgent|authorizationhost|coreauth' | grep -v grep | cut -c1-220 >&2
    kill -INT $p 2>/dev/null; sleep 60 < /dev/null > /dev/null 2>&1; kill -9 $p 2>/dev/null ) & local k=$!
  wait $p; local rc=$?
  kill $k 2>/dev/null; wait $k 2>/dev/null
  return $rc
}

# Time Profiler, the run 166 way and its fixes. Run 166's four recordings were killed (lim) after xctrace record never
# returned from a 14 s limit, and a killed recorder leaves "Document Missing Template Error". Now: the template's exact
# name from the runner's own list (PROF_TPL), the mode that finished a trial recording on this runner (PROF_MODE: sim =
# --device UDID, host = the Mac itself attached to the simulator app's pid, root = host as root), every command's log
# kept in dist/prof-records.txt with its time and status, generous limits, and a trace checked by its table of contents
# before anything is read from it.
PROF_TPL=${PROF_TPL:-}
prof_tpl() {
  [ -n "$PROF_TPL" ] && return
  PROF_TPL=$(xcrun xctrace list templates 2>/dev/null | sed -n 's/^\(Time Profiler\).*/\1/p' | head -1)
  [ -n "$PROF_TPL" ] || PROF_TPL=$(xcrun xctrace list templates 2>/dev/null | grep -i -m1 'time profil' | sed 's/ *([^)]*) *$//')
  [ -n "$PROF_TPL" ] || PROF_TPL="Time Profiler"
}
# Instruments asks for the task port of the process it records; on a runner nobody can answer that authorization (probe
# run 169 and run 166: "Attaching to: Rotation", then nothing until killed, dtsecurity and dtarbiter waiting beside it;
# probe 167 got through). Allowed outright here, as CI images do for lldb and Instruments, with developer mode on.
prof_auth() {
  [ -n "${PROF_AUTHED:-}" ] && return; PROF_AUTHED=1
  DevToolsSecurity -status
  sudo -n DevToolsSecurity -enable 2>&1
  sudo -n dscl . append /Groups/_developer GroupMembership "$USER" 2>&1
  sudo -n security authorizationdb write system.privilege.taskport allow 2>&1
  security authorizationdb read system.privilege.taskport 2>/dev/null | grep -A1 -E '<key>(rule|class)</key>' | tr -d '\t' | tr '\n' ' '; echo
}
# prof_record_mode MODE NAME SECS target-args... -> /tmp/h-NAME.trace (sim: --device UDID; simroot: the same as root; host:
# the Mac itself; root: the Mac as root)
prof_record_mode() {
  local m=$1 n=$2 secs=$3; shift 3
  prof_tpl
  local tr=/tmp/h-$n.trace t0=$SECONDS rc pre=() dev=()
  rm -rf $tr
  case $m in sim) dev=(--device "$DEVICE");; simroot) dev=(--device "$DEVICE"); pre=(sudo -n);; root) pre=(sudo -n);; esac
  echo "== record $n mode $m: ${pre[*]} xcrun xctrace record --template '$PROF_TPL' ${dev[*]} --time-limit ${secs}s --output $tr --no-prompt $*" >> dist/prof-records.txt
  lim $((secs + ${PROF_GRACE:-240})) "${pre[@]}" xcrun xctrace record --template "$PROF_TPL" "${dev[@]}" --time-limit ${secs}s --output $tr --no-prompt "$@" > /tmp/h-$n.log 2>&1
  rc=$?
  [ ${#pre[@]} -gt 0 ] && [ -e $tr ] && sudo -n chown -R "$(id -u):$(id -g)" $tr
  { echo "   rc $rc after $((SECONDS - t0)) s; trace $(du -sh $tr 2>/dev/null | cut -f1)"; tail -25 /tmp/h-$n.log | sed 's/^/   | /'; } >> dist/prof-records.txt
  tail -26 dist/prof-records.txt | grep -m1 ' rc '
  return $rc
}
# A trace that opens: its table of contents lists a time-profile table. Leaves /tmp/h-NAME-toc.xml.
prof_ok() {
  local n=$1 tr=/tmp/h-$1.trace
  [ -d $tr ] || return 1
  lim 180 xcrun xctrace export --input $tr --toc > /tmp/h-$n-toc.xml 2>/tmp/h-$n-toc.log
  { echo "   toc $n: $(wc -c < /tmp/h-$n-toc.xml) bytes; schemas: $(grep -o 'schema="[^"]*"' /tmp/h-$n-toc.xml | sort -u | tr '\n' ' ')"; head -5 /tmp/h-$n-toc.log | sed 's/^/   | /'; } >> dist/prof-records.txt
  grep -q 'schema="time-profile"' /tmp/h-$n-toc.xml
}
# Which mode finishes a 6 s recording attached to the app (launched here on Start, then terminated). Sets PROF_MODE.
prof_pick_mode() {
  [ -n "${PROF_MODE:-}" ] && return
  prof_auth >> dist/prof-records.txt 2>&1
  local L PID m
  # Each mode on an app of its own: a recorder killed while attached takes the app with it (probe 169: "Cannot find
  # process for provided pid" for the modes after a hung one).
  for m in sim simroot host root; do
    xcrun simctl terminate "$DEVICE" $APP 2>/dev/null; sleep 1
    L=$(xcrun simctl launch "$DEVICE" $APP -hub home); PID=${L##*: }
    sleep 8
    PROF_GRACE=60 prof_record_mode $m trial-$m 6 --attach "$PID"
    if prof_ok trial-$m; then PROF_MODE=$m; break; fi
  done
  xcrun simctl terminate "$DEVICE" $APP 2>/dev/null
  rm -rf /tmp/h-trial-*.trace
  echo "prof mode: ${PROF_MODE:-none}" | tee -a dist/prof-records.txt
  PROF_MODE=${PROF_MODE:-sim}
}

# The heaviest stacks of a trace as text for the release (run 165 review items 1, 6, 8): the table of contents, then the
# time-profile table reduced by ci/lfm-heavy.py to the main thread's stall windows (each busy stretch over 250 ms with its
# heaviest stacks and the app's frames in it), the top frames by weight and the main thread's heaviest stacks overall.
# dist/prof-NAME.txt; the trace itself is deleted (the disk is tight). PROF_DSYM, when set, symbolicates first.
heavy() {
  local n=$1 tr=/tmp/h-$1.trace out=dist/prof-$1.txt
  if ! prof_ok $n; then
    { echo "== $n ($GITHUB_SHA run $GITHUB_RUN_NUMBER): no readable trace (mode ${PROF_MODE:-?}, template '$PROF_TPL')"; grep -A30 "record $n " dist/prof-records.txt | head -40; cat /tmp/h-$n-toc.log 2>/dev/null | head -5; } > $out
    rm -rf $tr; head -20 $out; return
  fi
  if [ -n "${PROF_DSYM:-}" ] && [ -d "$PROF_DSYM" ]; then
    lim 300 xcrun xctrace symbolicate --input $tr --dsym "$PROF_DSYM" --output /tmp/h-$n-sym.trace > /tmp/h-$n-sym.log 2>&1 && [ -d /tmp/h-$n-sym.trace ] && { rm -rf $tr; mv /tmp/h-$n-sym.trace $tr; }
    echo "   symbolicate $n: $(tail -2 /tmp/h-$n-sym.log | tr '\n' ' ')" >> dist/prof-records.txt
  fi
  lim 600 xcrun xctrace export --input $tr --xpath '/trace-toc/run[@number="1"]/data/table[@schema="time-profile"]' > /tmp/h-$n.xml 2>/tmp/h-$n-x.log
  {
    echo "== $n ($GITHUB_SHA run $GITHUB_RUN_NUMBER, mode ${PROF_MODE:-?}, template '$PROF_TPL'): $(wc -c < /tmp/h-$n.xml | tr -d ' ') bytes exported"
    echo "-- toc (tables)"; grep -o '<table [^>]*>' /tmp/h-$n-toc.xml | cut -c1-200 | head -40
    [ -f dist/launch-$n.txt ] && { echo "-- the app's launch log (s after process start)"; cat dist/launch-$n.txt; }
    [ -f dist/hitches-$n.txt ] && { echo "-- the app's hitch log (first 40 lines)"; head -40 dist/hitches-$n.txt; }
    python3 ci/lfm-heavy.py /tmp/h-$n.xml Rotation 150 2>&1 || { echo "export unreadable"; tail -5 /tmp/h-$n-x.log; }
  } > $out
  # The export itself kept beside the reduction (gzipped), so a new reduction never needs a new recording.
  [ -s /tmp/h-$n.xml ] && gzip -c /tmp/h-$n.xml > dist/xml-$n.xml.gz
  rm -rf $tr /tmp/h-$n.xml /tmp/h-$n-toc.xml
  head -12 $out
}
# A launch profiled from the process's first instruction. Simulator mode: xctrace launches the installed app itself
# (--launch with its bundle), so pre-main (dyld, static initialisers) is in the trace. Host modes (or should that fail):
# every process recorded from a few seconds before a plain launch, and the app's rows kept. NAME DISPLAY SECONDS args...
heavy_launch() {
  local n=$1 secs=$3; shift 3
  prof_pick_mode
  local c app; c=$(xcrun simctl get_app_container "$DEVICE" $APP data 2>/dev/null) && rm -f "$c/Library/Caches/launch-log.txt" "$c/Library/Caches/hitches.txt"
  app=$(xcrun simctl get_app_container "$DEVICE" $APP app 2>/dev/null)
  xcrun simctl terminate "$DEVICE" $APP 2>/dev/null; sleep 2
  local ok=0
  if [ "$PROF_MODE" = sim ] || [ "$PROF_MODE" = simroot ]; then
    prof_record_mode $PROF_MODE $n $secs --launch -- "$app" -launchLog YES -hitchLog YES "$@"
    prof_ok $n && ok=1
  fi
  # Run 175: --launch sat at "Launching process" for 10 minutes and the all-processes fallback never finished writing
  # (rc 137 twice, 22 minutes, no trace). The fallback is now the attach that records every motion: the app launched by
  # simctl and recorded from its pid at once, which misses pre-main (the simulator's, not ours) but holds App.init to
  # the first frame, the part that is ours. Short grace: a hang costs 4 minutes, not 11.
  if [ $ok = 0 ]; then
    xcrun simctl terminate "$DEVICE" $APP 2>/dev/null; sleep 2
    local L PID; L=$(xcrun simctl launch "$DEVICE" $APP -launchLog YES -hitchLog YES "$@"); PID=${L##*: }
    PROF_GRACE=240 prof_record_mode $PROF_MODE $n $secs --attach "$PID"
  fi
  c=$(xcrun simctl get_app_container "$DEVICE" $APP data 2>/dev/null) && { cp "$c/Library/Caches/launch-log.txt" dist/launch-$n.txt; cp "$c/Library/Caches/hitches.txt" dist/hitches-$n.txt; } 2>/dev/null
  xcrun simctl terminate "$DEVICE" $APP 2>/dev/null
  heavy $n
}
# A motion profiled: the app launched, Time Profiler attached a few seconds in (after the launch's own work), STEPS run
# while it records. NAME DISPLAY SECONDS app-args...
heavy_motion() {
  local n=$1 secs=$3; PNAME=$1 PDISP=$2; shift 3
  prof_pick_mode
  hitches clear
  local L PID; L=$(xcrun simctl launch "$DEVICE" $APP -launchLog YES -hitchLog YES "$@"); PID=${L##*: }
  sleep 6
  ( prof_record_mode $PROF_MODE $n $secs --attach "$PID" ) & local P=$!
  sleep 3
  steps
  wait $P
  hitches $n
  xcrun simctl terminate "$DEVICE" $APP 2>/dev/null
  heavy $n
}

# One profile published the moment it is reduced (run 172: two of three hung for 11 minutes each; whatever is done goes up
# whatever happens after). Its text, the records so far and its raw export (gzipped) for a later reduction.
prof_pub() {
  local n=$1
  [ -n "${GH_TOKEN:-}" ] && [ -f dist/prof-$n.txt ] || return 0
  rm -f prof-xml-$n.zip; [ -f dist/xml-$n.xml.gz ] && (cd dist && zip -q0 ../prof-xml-$n.zip xml-$n.xml.gz)
  release
  upload dist/prof-$n.txt dist/prof-records.txt $( [ -f prof-xml-$n.zip ] && echo prof-xml-$n.zip ) || echo "profile upload $n failed"
}
