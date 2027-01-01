# The Last.fm app's simulator helpers, sourced by both jobs of .github/workflows/lastfm.yml (shots, then films).
# Needs: DEVICE booted with the app installed, D (devicehubctl), APP. Shots and stills land in dist/.

APP=local.macpro.LastFM

# Boot the Duo (or the first iPhone), install the app, and build Device Hub's command line for poses and touches.
sim_setup() {
  DEVICE=$(xcrun simctl list devices available -j | jq -r '[.devices[][] | select(.name | test("^iPhone"))] | (map(select(.name | test("Duo"))) + .)[0].udid')
  xcrun simctl list devices available | grep -m1 "$DEVICE"
  xcrun simctl boot "$DEVICE"
  xcrun simctl bootstatus "$DEVICE" -b
  [ -n "$1" ] && xcrun simctl install "$DEVICE" "$1"
  local PWD0=$PWD
  # devicehubctl 0.9.0 alongside the pin, for its hinge only: a fold through SpringBoard's own test service that never
  # touches DeviceHub (probe run 162: open flat and closed both landed with DeviceHub listing no controls).
  git clone -q https://github.com/ChrisThoma/devicehubctl.git /tmp/dhh && (cd /tmp/dhh && git checkout -q 698df05 && swift build -c release 2>&1 | tail -1) & local hpid=$!
  git clone -q https://github.com/ChrisThoma/devicehubctl.git /tmp/dh && (cd /tmp/dh && git checkout -q 3e58be2932794e47ee533ef2b992753bfc1c7337 && python3 $PWD0/ci/lfm-dh-arm.py Sources/devicehubctl/main.swift && swift build -c release 2>&1 | tail -1)
  # Only this build waited for: a bare wait would also wait on the step's tee (exec > >(tee ...)) and never return.
  wait $hpid
  D=/tmp/dh/.build/release/devicehubctl H=/tmp/dhh/.build/release/devicehubctl
  # Pointed at this device (Simulator.app's own flag) and given time, as the TV app's rig does.
  dh_open; sleep 20
  DH_SETUP=1 dh_ready
}

# DeviceHub from the selected Xcode, by its path. The xcode-27 image of 12-16 (20261216.0451.1) carries Xcode 27, 27.1
# (selected), 27.2 and 27.3 RC, and "open -a DeviceHub" launches 27.3 RC's, whose new control bar devicehubctl can't read:
# "No \"Closed\" control. This device has: " with an empty list on every job since (Rotation 158-161, main's TV and Mac Pro
# shots, tv-app-1216; probe run 162). 27.1's is the one devicehubctl was made with.
DH_APP="$(dirname "$(xcode-select -p)")/Applications/DeviceHub.app"
dh_open() {
  if [ -d "$DH_APP" ]; then open "$DH_APP" --args -CurrentDeviceUDID "$DEVICE"
  else echo "no DeviceHub at $DH_APP"; open -a DeviceHub --args -CurrentDeviceUDID "$DEVICE"; fi
}

# Device Hub answers for this device: its pose controls are listed (run 153's films job: DeviceHub opened 10 s after a
# 404 s build had not attached to the simulator yet, "No \"Closed\" control. This device has: " with an empty list, and every
# fold and turn of the films failed, leaving 25 black stubs). Asked again for up to 5 minutes, DeviceHub reopened and the
# simulator's window brought forward every 30 s (never quit); the job says so loudly if it never answers.
dh_detached() { printf '%s\n' "$1" | grep -Eq 'This device has: *$'; }
dh_ready() {
  local i out probe=${1:-closed}
  # Waited for once already and it never came: don't wait again for every pose.
  [ "${DH_DEAD:-0}" = 1 ] && return 1
  # Up to 5 minutes (the TV rig's r3 never attached in 2).
  for i in $(seq 1 60); do
    out=$($D "$DEVICE" pose $probe 2>&1)
    # Attached unless it lists no controls at all ("This device has: " and nothing after it); a pose it's already in is
    # refused with the others listed, and that's fine.
    if ! dh_detached "$out"; then echo "device hub ready after $((i * 5 - 5)) s"; return 0; fi
    # Once, at the two-minute mark of the first wait only (a reboot mid-film would cut the recording): the simulator booted
    # again and Device Hub pointed at it (TV rig r4/r5: the job that never attached did after this). The app stays installed.
    if [ $i = 24 ] && [ "${DH_SETUP:-0}" = 1 ]; then
      echo "device hub still not attached: rebooting the simulator"
      xcrun simctl shutdown "$DEVICE"; sleep 3; xcrun simctl boot "$DEVICE"; xcrun simctl bootstatus "$DEVICE" -b
      dh_open; sleep 15
    fi
    if [ $((i % 6)) = 0 ]; then
      echo "device hub not attached yet ($out)"
      # Brought forward with the device named, never quit: DeviceHub is Xcode 27's simulator host (there is no Simulator.app),
      # and quitting it cut CoreSimulatorService for the rest of run 155 ("Connection interrupted", every shot blank).
      # The device's display woken by a screenshot and a launch, as the TV rig does.
      dh_open
      xcrun simctl io "$DEVICE" screenshot /tmp/wake.png > /dev/null 2>&1
      xcrun simctl launch "$DEVICE" com.apple.Preferences > /dev/null 2>&1; sleep 2; xcrun simctl terminate "$DEVICE" com.apple.Preferences > /dev/null 2>&1
    fi
    sleep 5
  done
  echo "::error::DEVICE HUB NEVER ATTACHED: folds and turns will fail"
  DH_DEAD=1
  return 1
}

# Turn the phone until a display's screenshot has the shape wanted. Device Hub's rotate numbers didn't land the same way
# in every pose (run 2: "rotate 1" right after closing left the outer display sideways, and open flat 1 and 3 came out
# the other way round), so the shape is checked rather than assumed.
orient() {
  local want=$1 display=$2 r w h out
  # Portrait asked for by its number first on the inner display: an upside-down phone has a portrait shape too (run 179:
  # posture-inner ended upside down from 96 s). Never on the outer one: there "rotate 1" right after closing leaves it on
  # its side (run 2; run 180's shots: sent on the fresh simulator's first fold, every folded still came out in W8 and no
  # turn brought it back); pose_verify checks the outer display with the app in front instead.
  if [ $want = portrait ] && [ "$display" = 3 ]; then
    out=$($D "$DEVICE" rotate 1 2>&1); if dh_detached "$out"; then dh_ready; $D "$DEVICE" rotate 1 > /dev/null 2>&1; fi; sleep 3
  fi
  for r in 1 3 2 4 1 3; do
    xcrun simctl io "$DEVICE" screenshot --display=$display /tmp/o.png > /dev/null 2>&1
    w=$(sips -g pixelWidth /tmp/o.png 2>/dev/null | awk '/pixelWidth/{print $2}'); h=$(sips -g pixelHeight /tmp/o.png 2>/dev/null | awk '/pixelHeight/{print $2}')
    if [ -n "$w" ] && { { [ $want = portrait ] && [ "$w" -lt "$h" ]; } || { [ $want = landscape ] && [ "$w" -gt "$h" ]; }; }; then echo "orient $want $display: ${w}x${h}"; return 0; fi
    out=$($D "$DEVICE" rotate $r 2>&1); if dh_detached "$out"; then dh_ready; $D "$DEVICE" rotate $r || true; fi; sleep 4
  done
  echo "orient $want $display FAILED (${w}x${h})"
}

# Folded upright (display 1), open upright (display 3) or open flat (display 3).
# A pose that Device Hub refuses (its controls gone) waits for it to attach again, then is tried once more.
# Should DeviceHub never attach, closed and open are still swept by the hinge through SpringBoard (no turns without it).
dh_pose() {
  local out; out=$($D "$DEVICE" pose $1 2>&1)
  dh_detached "$out" || return 0
  echo "pose $1 refused: $out"
  dh_ready $1 && { $D "$DEVICE" pose $1; return 0; }
  case $1 in closed) $H "$DEVICE" hinge 0 1;; open) $H "$DEVICE" hinge 180 1;; partial) $H "$DEVICE" hinge 90 1;; esac || echo "hinge $1 failed"
  return 0
}
# Each names itself and the size the app must have in it: "w8" alone is said folded on its side too (run 207: the simulator
# had closed itself, the app said 678x466 w8, that passed for open flat, and 38 films of the dark inner display followed).
folded() { stopped && return 1; POSE_FN=folded POSE_SIZE=466x678; dh_pose closed; sleep 4; orient portrait 1; pose_verify wp; }
upright() { stopped && return 1; POSE_FN=upright POSE_SIZE=669x951; dh_pose open; sleep 8; orient portrait 3; sleep 4; pose_verify wp; }
flat() { stopped && return 1; POSE_FN=flat POSE_SIZE=951x669; dh_pose open; sleep 6; orient landscape 3; sleep 4; pose_verify w8; }
# What the app said ("951x669 w8") is the pose wanted.
pose_good() { [ -n "$1" ] && [ "$1" = "${POSE_SIZE:+$POSE_SIZE }${POSE_WANT}" ]; }

# The filming is over because it films nothing: said in dist/stopped.txt, and every pose and film after it is passed over.
stopped() { [ -f dist/stopped.txt ]; }
films_stop() {
  mkdir -p dist
  echo "FILMING STOPPED: $*" | tee -a dist/lands.txt > dist/stopped.txt
  echo "::error::FILMING STOPPED: $*"
}
# The simulator shut down and started again (the app and what it keeps stay), and the pose set anew.
sim_again() {
  echo "restarting the simulator"
  xcrun simctl shutdown "$DEVICE"; sleep 3; xcrun simctl boot "$DEVICE"; xcrun simctl bootstatus "$DEVICE" -b
  dh_open; sleep 15
  DH_DEAD=0; dh_ready
  [ -n "${POSE_FN:-}" ] && $POSE_FN
}
# Before a film: the pose is still the one set. By where the app last said it stood (the film before, or the pose's own check)
# and by the display it is filmed from being lit: with the phone the other way folded that one is dark, and a screenshot of
# it is 106 KB where the Home Screen's is megabytes. Set again if not.
pose_ready() {
  local name=$1 display=$2 said lit
  [ -n "${POSE_FN:-}" ] || return 0
  said=$(app_layout)
  lit=$(lit_bytes $display); [ "$lit" -lt 200000 ] && { sleep 3; lit=$(lit_bytes $display); }
  { [ -z "$said" ] || pose_good "$said"; } && [ "$lit" -ge 200000 ] && return 0
  echo "POSE SET AGAIN before $name: the app stood ${said:-unknown}, wanted $POSE_SIZE $POSE_WANT; display $display $lit bytes" | tee -a dist/lands.txt
  $POSE_FN; lit=$(lit_bytes $display)
  [ "$lit" -ge 200000 ] && return 0
  sim_again
}
lit_bytes() { rm -f /tmp/lit.png; xcrun simctl io "$DEVICE" screenshot --display=$1 /tmp/lit.png > /dev/null 2>&1; stat -f %z /tmp/lit.png 2>/dev/null || echo 0; }

# The pose checked by the app itself, not by a screenshot's shape (run 179: straight after prof-tapU the folded phone's
# screenshots were portrait while the app stood on its side in the W8 layout, and 27 folded films were filmed sideways).
# The app logs "layout WxH wp|w8" whenever its window changes shape (HitchLog); it is launched, read, and the phone turned
# until it says the layout wanted. POSE_WANT is what every film after it must start in (film's pose check).
app_layout() {
  local c; c=$(xcrun simctl get_app_container "$DEVICE" $APP data 2>/dev/null)
  grep -o 'layout [0-9]*x[0-9]* w[p8]' "$c/Library/Caches/hitches.txt" 2>/dev/null | tail -1 | cut -d' ' -f2-
}
pose_verify() {
  local want=$1 r got n lim tries swung=""
  POSE_WANT=$want
  [ "${DH_DEAD:-0}" = 1 ] && return 0
  hitches clear
  xcrun simctl launch "$DEVICE" $APP -hitchLog YES -hub home > /dev/null 2>&1
  # 2 too for Windows Phone: the app never takes upside down (not in its orientations), so it can only answer wp to it if
  # DeviceHub's numbers are a quarter out on the outer display (run 180's first fold: 1, 3 and 4 all left it in W8).
  case $want in wp) tries="- 1 3 1 4 1 2 1";; *) tries="- 3 4 3 1 3";; esac
  for r in $tries; do
    lim=12; if [ $r = - ]; then lim=36; else $D "$DEVICE" rotate $r > /dev/null 2>&1; fi
    n=0; got=""
    while [ $n -lt $lim ]; do sleep 0.5; got=$(app_layout); pose_good "$got" && break; n=$((n + 1)); done
    if pose_good "$got"; then
      echo "pose verified $want (rotate $r): app ${got}"
      xcrun simctl terminate "$DEVICE" $APP > /dev/null 2>&1; return 0
    fi
    echo "pose not $want after rotate $r: app ${got:-silent}"
    # Folded where it should be open, or open where it should be folded: no turn mends that. The hinge once more.
    case "${POSE_FN:-}:$got" in upright:466x678*|upright:678x466*|flat:466x678*|flat:678x466*|folded:669x951*|folded:951x669*)
      if [ -z "$swung" ]; then swung=1; echo "the hinge is the other way: swung again"
        if [ $POSE_FN = folded ]; then dh_pose open; sleep 5; dh_pose closed; else dh_pose closed; sleep 5; dh_pose open; fi; sleep 6
      fi;; esac
  done
  # Turned with the app closed, then launched again (run 180: on the outer display no turn reached the running app, which
  # stayed 678x466 w8 through 1, 3 and 4; "rotate 1" sent from the Home Screen and a fresh launch came up wp every time).
  case $want in wp) tries="1 2 1";; *) tries="3 4 3";; esac
  for r in $tries; do
    xcrun simctl terminate "$DEVICE" $APP > /dev/null 2>&1; sleep 1
    $D "$DEVICE" rotate $r > /dev/null 2>&1; sleep 3
    hitches clear
    xcrun simctl launch "$DEVICE" $APP -hitchLog YES -hub home > /dev/null 2>&1
    n=0; got=""
    while [ $n -lt 36 ]; do sleep 0.5; got=$(app_layout); pose_good "$got" && break; n=$((n + 1)); done
    if pose_good "$got"; then
      echo "pose verified $want (closed app, rotate $r): app ${got}"
      xcrun simctl terminate "$DEVICE" $APP > /dev/null 2>&1; return 0
    fi
    echo "pose not $want after closed-app rotate $r: app ${got:-silent}"
  done
  xcrun simctl terminate "$DEVICE" $APP > /dev/null 2>&1
  echo "::error::POSE NOT VERIFIED: wanted $want, the app says ${got:-nothing}"
  mkdir -p dist; echo "POSE NOT VERIFIED $want (app ${got:-silent})" >> dist/lands.txt
  return 1
}

# A film checked against the pose it was meant to be in, by the app's own layout lines: its first must be POSE_WANT, and a
# film that never turns the phone (no landscape/portrait/pose step) must never say w8 when it should be Windows Phone.
# A film in the wrong pose is refused (moved to dist/wrongpose/, never published as evidence) and filmed once more after the
# pose is set again. Prints "ok" or the reason.
pose_check() {
  local name=$1 f=dist/hitches-$1.txt first
  [ -n "${POSE_WANT:-}" ] && [ -f "$f" ] || { echo ok; return; }
  first=$(grep -o 'layout [0-9]*x[0-9]* w[p8]' "$f" | head -1 | cut -d' ' -f2-)
  [ -z "$first" ] && { echo ok; return; }
  if ! pose_good "$first"; then echo "began ${first}, wanted ${POSE_SIZE:-} $POSE_WANT"; return; fi
  case " $STEPS " in *landscape*|*portrait*|*" open"*|*" closed"*|*" partial"*) echo ok; return;; esac
  # Only the app's layout lines (run 180: "warm home w8", "warm page artist w8" from the off-screen warm-ups matched, every
  # folded film was refused twice and moved out, and the films ran out of time at 170 minutes).
  if [ "$POSE_WANT" = wp ] && grep -q 'layout [0-9]*x[0-9]* w8' "$f"; then echo "said w8 in a Windows Phone film"; return; fi
  # Nor end anywhere else (run 207's first open film ended folded, 466x678, and nothing was said).
  local last; last=$(grep -o 'layout [0-9]*x[0-9]* w[p8]' "$f" | tail -1 | cut -d' ' -f2-)
  if ! pose_good "$last"; then echo "ended ${last}, wanted ${POSE_SIZE:-} $POSE_WANT"; return; fi
  echo ok
}

# Touches checked, not assumed (gate on build 70: closed after the open-flat films, the outer display came up portrait but
# upside down, so its shape passed orient and every swipe arrived turned 180 degrees). One test swipe toward the next page
# on the profile pivot; the app logs where it landed ("land 1"); otherwise the phone is turned (Device Hub's numbers are
# UIDeviceOrientation's: 1 portrait, 2 upside down, 3 and 4 landscape) until a swipe lands on the next page. Needs a build
# that logs its landings (lastfm b7+, after 637c0a0). want: portrait|landscape.
calibrate() {
  local want=$1 display=$2 r l c w h
  for r in - 2 1 3 4 2 1; do
    if [ $r != - ]; then
      $D "$DEVICE" rotate $r || true; sleep 4
      xcrun simctl io "$DEVICE" screenshot --display=$display /tmp/o.png > /dev/null 2>&1
      w=$(sips -g pixelWidth /tmp/o.png 2>/dev/null | awk '/pixelWidth/{print $2}'); h=$(sips -g pixelHeight /tmp/o.png 2>/dev/null | awk '/pixelHeight/{print $2}')
      if [ -z "$w" ] || { [ $want = portrait ] && [ "$w" -gt "$h" ]; } || { [ $want = landscape ] && [ "$w" -lt "$h" ]; }; then continue; fi
    fi
    hitches clear
    xcrun simctl launch "$DEVICE" $APP -hitchLog YES -hub profile > /dev/null
    sleep 7
    $D "$DEVICE" drag 0.8 0.6 0.2 0.6 0.25 || true
    sleep 3
    c=$(xcrun simctl get_app_container "$DEVICE" $APP data 2>/dev/null)
    l=$(grep -o 'land -*[0-9]*' "$c/Library/Caches/hitches.txt" 2>/dev/null | head -1 | awk '{print $2}')
    xcrun simctl terminate "$DEVICE" $APP || true
    echo "calibrate $want $display (rotate $r): land ${l:-none}"
    if [ "$l" = 1 ]; then echo "calibrated $want $display (rotate $r)" >> dist/lands.txt; return 0; fi
  done
  echo "::error::CALIBRATION FAILED: $want display $display, a swipe never landed on the next page"
  echo "CALIBRATION FAILED $want $display" >> dist/lands.txt
  return 1
}

# Where each horizontal swipe of a film landed (the app's "land N" lines), checked: EXPECT="1 0 1 1" the whole
# sequence; otherwise a film whose first step is a side swipe must land its first on the next page. Written to
# dist/lands.txt (published) and as an error in the log; never silent.
lands() {
  local name=$1 got first
  got=$(grep -o 'land -*[0-9]*' dist/hitches-$name.txt 2>/dev/null | awk '{print $2}' | tr '\n' ' ' | sed 's/ *$//')
  first=${STEPS%% *}; first=${first%%:*}
  case "$STEPS" in *side*|*flick*) ;; *) return 0;; esac
  if [ -z "$got" ]; then echo "LANDS NONE $name (no landings logged)" >> dist/lands.txt; echo "::warning::LANDS NONE $name"; return 0; fi
  if [ -n "${EXPECT:-}" ]; then
    if [ "$got" = "$EXPECT" ]; then echo "LANDS OK $name: $got" >> dist/lands.txt
    else echo "LANDS WRONG $name: got [$got] want [$EXPECT]" >> dist/lands.txt; echo "::error::LANDS WRONG $name: got [$got] want [$EXPECT]"; fi
  elif [ "$first" = side ]; then
    if [ "${got%% *}" = 1 ]; then echo "LANDS OK $name: $got" >> dist/lands.txt
    else echo "LANDS WRONG $name: first side swipe landed ${got%% *}, not 1 ($got)" >> dist/lands.txt; echo "::error::LANDS WRONG $name: first side swipe landed ${got%% *}"; fi
  else echo "LANDS $name: $got" >> dist/lands.txt; fi
}

# One shot: name, display, wait, then the app's own arguments. A shot is checked for having rendered: a frame taken
# before the app drew (run 10's lfm-now-portrait.png was the bare ground) compresses to almost nothing, so one under
# 250 KB is taken again, up to three times, and named in the log if it never fills.
shot() {
  local name=$1 display=$2 wait=$3; shift 3
  xcrun simctl launch "$DEVICE" $APP -launchLog YES -tilesStill YES "$@"
  # TURN=landscape: turned with the app in front. The Home Screen never turns, so turning before the launch checked a
  # display that stayed upright and gave up (run 20: every -fland shot was upright).
  if [ -n "${TURN:-}" ]; then sleep 3; orient $TURN $display; fi
  sleep $wait
  local f=dist/lfm-$name.png n=0
  xcrun simctl io "$DEVICE" screenshot --display=$display $f > /dev/null 2>&1
  while [ "$(stat -f %z $f 2>/dev/null || echo 0)" -lt 250000 ] && [ $n -lt 3 ]; do
    n=$((n + 1)); echo "shot $name looked blank ($(stat -f %z $f 2>/dev/null) bytes), again ($n)"; sleep 4
    xcrun simctl io "$DEVICE" screenshot --display=$display $f > /dev/null 2>&1
  done
  [ "$(stat -f %z $f 2>/dev/null || echo 0)" -lt 250000 ] && echo "SHOT BLANK: $name"
  xcrun simctl terminate "$DEVICE" $APP || true
}

# A recording stopped, and never waited on for ever: run 35's shots step sat 90 minutes after posture-inner, where the
# old plain wait on the recorder was. Ten seconds to finish its file, then it's killed.
stop_rec() {
  kill -INT $REC 2>/dev/null
  local i=0
  while kill -0 $REC 2>/dev/null && [ $i -lt 20 ]; do sleep 0.5; i=$((i + 1)); done
  if kill -0 $REC 2>/dev/null; then echo "recording $1 would not stop; killed"; kill -9 $REC 2>/dev/null; fi
  wait $REC 2>/dev/null
}

# The app's own frame times for a film (-hitchLog: a line of totals, then a line a second), copied beside it as
# dist/hitches-NAME.txt. The gate reads smoothness from these numbers, not from the runner's recording; a film with no
# hitch log is no evidence of it.
hitches() {
  local c
  c=$(xcrun simctl get_app_container "$DEVICE" $APP data 2>/dev/null) || return
  if [ "$1" = clear ]; then rm -f "$c/Library/Caches/hitches.txt" "$c/Library/Caches/stalls.txt" "$c/Library/Caches/ready.txt" "$c/Library/Caches/aim.txt"; return; fi
  cp "$c/Library/Caches/hitches.txt" dist/hitches-$1.txt 2>/dev/null || echo "no hitch log: $1"
  # What the main thread was doing in each stall (LFMStalls.swift), named later by ci/lfm-stall-stacks.py.
  cp "$c/Library/Caches/stalls.txt" dist/stalls-$1.txt 2>/dev/null || true
  # The launch's own steps (LaunchLog): app init, the first frame and what it showed, home drawn.
  cp "$c/Library/Caches/launch-log.txt" dist/launch-$1.txt 2>/dev/null || true
}

# Where the app last said a named thing is (aim.txt), as "x y"; waited for up to 10 s, then read again until it has stood
# still for 1.5 s (8 s at most). Read once as its page was still arriving, the tag page's box was tapped 42 pt above where it
# came to rest and never took the keyboard (run 198, type-tag-portrait). Nothing printed if the app never says.
aim_read() { awk -v k="$2" '$1==k{p=$2" "$3} END{print p}' "$1/Library/Caches/aim.txt" 2>/dev/null; }
aim_still() {
  local c=$1 k=$2 n=0 same=0 xy="" was
  while [ $n -lt 20 ]; do xy=$(aim_read "$c" "$k"); [ -n "$xy" ] && break; sleep 0.5; n=$((n + 1)); done
  [ -z "$xy" ] && return 0
  n=0
  while [ $same -lt 3 ] && [ $n -lt 16 ]; do
    sleep 0.5; was=$xy; xy=$(aim_read "$c" "$k"); n=$((n + 1))
    if [ "$xy" = "$was" ]; then same=$((same + 1)); else same=0; fi
  done
  echo "$xy"
}

# Where the app says a named thing is (Caches/aim.txt), as "x y"; NAME,X,Y falls back to X Y after 10 s, and says so.
aim_at() {
  local film=$1 an=${2%%,*} c xy=""
  c=$(xcrun simctl get_app_container "$DEVICE" $APP data 2>/dev/null)
  xy=$(aim_still "$c" "$an")
  if [ -z "$xy" ]; then xy=$(echo "${2#*,}" | tr , ' '); echo "AIM MISSING $film $an" >> dist/lands.txt; else echo "AIM $film $an $xy" >> dist/lands.txt; fi
  echo "$xy"
}

# A touch made ready before the app is opened: X,Y,SECONDS after Start is drawn (its line in the launch log, in every build since
# 12-28), on the display being filmed. early_wait: until it is ready to go.
early_touch() {
  local c shape=$POSE_SIZE side=outer
  [ $1 = 3 ] && side=inner
  c=$(xcrun simctl get_app_container "$DEVICE" $APP data 2>/dev/null)
  rm -f /tmp/dh-armed "$c/Library/Caches/launch-log.txt"
  IFS=, read -r ex ey es <<< "$2"
  DH_ARM="$c/Library/Caches/launch-log.txt" DH_LINES="home drawn, picture fades|home made over its ground" DH_AFTER=$es DH_SHAPE=$shape \
    $D "$DEVICE" touch $ex $ey 0.05 --display $side & EARLY_PID=$!
  local n=0; while [ ! -f /tmp/dh-armed ] && [ $n -lt 160 ]; do sleep 0.25; n=$((n + 1)); done
  [ -f /tmp/dh-armed ] || echo "early touch not ready after 40 s"
}

# One film: name, display, seconds, then the app's own arguments; steps run while it records (STEPS="cmd:wait ...").
# A step may carry a place: tap=0.4,0.6:2 taps there after 2 s. Its stills (lfm-NAME-T.png, lfm-NAME-end.png) are taken
# as it runs. The pose is looked at before each, and the film after: one in the wrong pose, or with nothing on it, is filmed once
# more. Nothing on it twice in a row, or two films in a row that never got their pose, and the filming ends (films_stop), so
# a run can't go on for hours recording a dark display.
film() {
  # A commit tagged [just NAME,NAME] films those alone (their names without the posture at the end).
  if [ -n "$JUST" ]; then
    local short=${1%-portrait}; short=${short%-open}
    case ",$JUST," in *",$short,"*) set -- "$@" -nameStacks YES;; *) return 0;; esac
  fi
  stopped && { echo "== film $1 passed over: the filming was stopped"; return 1; }
  local rc
  pose_ready "$1" "$2"
  film_once "$@"; rc=$?
  if [ $rc = 1 ]; then ${POSE_FN:-true}
  elif [ $rc = 2 ]; then echo "NOT FILMED $1: nothing was recorded, once more after a restart" | tee -a dist/lands.txt; sim_again; fi
  if [ $rc != 0 ]; then FILM_AGAIN=1 film_once "$@"; rc=$?; fi
  case $rc in
    0) FILM_BAD=0;;
    2) films_stop "nothing was recorded of $1, twice in a row, the second time after restarting the simulator. The display being filmed is dark or the recorder is not writing. No film after this one was made.";;
    *) FILM_BAD=$((${FILM_BAD:-0} + 1))
       [ $FILM_BAD -ge 2 ] && films_stop "two films in a row, the last of them $1, never got the pose they were for (${POSE_FN:-?}, ${POSE_SIZE:-?}), each tried twice. No film after this one was made.";;
  esac
  return $rc
}
# One take: 0 filmed, 1 filmed in the wrong pose, 2 nothing filmed (a file under 20 KB).
film_once() {
  local name=$1 display=$2 secs=$3; shift 3
  echo "== film $name $(date -u +%T)"
  hitches clear
  local lc; lc=$(xcrun simctl get_app_container "$DEVICE" $APP data 2>/dev/null) && rm -f "$lc/Library/Caches/launch-log.txt"
  [ -n "${EARLY:-}" ] && early_touch $display "$EARLY"
  xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=$display --force dist/lfm-$name.mp4 > /dev/null 2>&1 & REC=$!
  sleep 3
  xcrun simctl launch "$DEVICE" $APP -launchLog YES -hitchLog YES "$@"
  local step cmd wait arg t=0
  for step in $STEPS; do
    cmd=${step%%:*}; wait=${step##*:}
    arg=""; case $cmd in *=*) arg=${cmd#*=}; cmd=${cmd%%=*};; esac
    sleep $wait; t=$((t + wait))
    case $cmd in
      # Two swipes, the second begun a fifth of a second after the first has been let go: it must never be thrown back.
      side2) $D "$DEVICE" drag 0.8 ${Y:-0.75} 0.2 ${Y:-0.75} 0.2 || echo "drag failed"; sleep 0.2; $D "$DEVICE" drag 0.8 ${Y:-0.75} 0.2 ${Y:-0.75} 0.2 || echo "drag failed";;
      sideback2) $D "$DEVICE" drag 0.2 ${Y:-0.75} 0.8 ${Y:-0.75} 0.2 || echo "drag failed"; sleep 0.2; $D "$DEVICE" drag 0.2 ${Y:-0.75} 0.8 ${Y:-0.75} 0.2 || echo "drag failed";;
      # Several touches by one quick finger: quick=X,Y+GAP,X,Y+GAP,X1,Y1,X2,Y2 (lfm-dh-arm.py, DH_THEN).
      quick) xy=${arg%%+*}; DH_THEN=${arg#*+} $D "$DEVICE" touch ${xy%,*} ${xy#*,} 0.05 || echo "quick failed";;
      # Back by a slow drag from the edge, held most of the way across before it's let go.
      edgeslow) $D "$DEVICE" drag ${EX:-0.01} 0.5 0.85 0.5 2.5 || echo "drag failed";;
      # Closed and opened again, as he does: the second opening is the one that must be whole in its first frame.
      relaunch) xcrun simctl terminate "$DEVICE" $APP || true; sleep 1; xcrun simctl launch "$DEVICE" $APP -launchLog YES -hitchLog YES "$@";;
      # Closed and opened again without the film's own -startReset (which would give Start back its first tiles): what he
      # changed on Start before the app closed has to be there when it opens (a pin made from nothing, run 185 #9).
      reopen) xcrun simctl terminate "$DEVICE" $APP || true; sleep 1
        local keep=() skip=0 a; for a in "$@"; do
          if [ $skip = 1 ]; then skip=0; continue; fi
          if [ "$a" = "-startReset" ]; then skip=1; continue; fi
          keep+=("$a"); done
        xcrun simctl launch "$DEVICE" $APP -launchLog YES -hitchLog YES ${keep[@]+"${keep[@]}"};;
      # Gone to the back, as he leaves it: another app in front for two seconds (the app keeps its picture of home for the
      # next launch, LFMLaunch.swift; a terminate alone never puts it in the back), then the Home Screen.
      away) xcrun simctl launch "$DEVICE" com.apple.Preferences > /dev/null 2>&1; sleep 3; xcrun simctl terminate "$DEVICE" com.apple.Preferences > /dev/null 2>&1;;
      # Come back to, after away: the app as it was left is brought to the front again, never closed (a page still waiting
      # shows its dots running again; a launch of an app that is running only fronts it).
      comeback) xcrun simctl launch "$DEVICE" $APP > /dev/null 2>&1 || echo "comeback failed";;
      fling) $D "$DEVICE" drag ${X:-0.5} 0.8 ${X:-0.5} 0.25 0.12 || echo "drag failed";;
      flingback) $D "$DEVICE" drag ${X:-0.5} 0.25 ${X:-0.5} 0.8 0.12 || echo "drag failed";;
      pull) $D "$DEVICE" drag ${X:-0.5} 0.3 ${X:-0.5} 0.85 0.9 || echo "drag failed";;
      # A deep, slow pull from just under the pivot's names (run 135 gate: pull's list moved ~25 pt, no refresh).
      pulllong) $D "$DEVICE" drag ${X:-0.5} 0.24 ${X:-0.5} 0.97 1.6 || echo "drag failed";;
      slow) $D "$DEVICE" drag ${X:-0.5} 0.75 ${X:-0.5} 0.35 0.9 || echo "drag failed";;
      # After its wait, waits (up to 45 s more) for the app to say a page is up with its content (Caches/ready.txt,
      # FilmReady.mark), so a slow host's gestures never come before the page (run 140: Charts' pans hit the launch).
      ready) c=$(xcrun simctl get_app_container "$DEVICE" $APP data 2>/dev/null); n=0
        while ! grep -qx "${arg}" "$c/Library/Caches/ready.txt" 2>/dev/null && [ $n -lt 225 ]; do sleep 0.2; n=$((n + 1)); done
        echo "ready $name $arg after $((n / 5)) s"; [ $n -ge 225 ] && echo "::warning::READY TIMEOUT $name $arg";;
      # (SX1, SX2: a wider swipe for a film that is not about the swipe itself and must be on the next page whatever the
      # runner does to it. 0.8 to 0.2 moves a pivot 0.56 of a page, let go at rest, with half a page the line: run 217's
      # edge-back-pivot got the drag's first quarter second late, followed 0.44 and sprang back, "land 0 drag 0.44 v 0.00".)
      side) $D "$DEVICE" drag ${SX1:-0.8} ${Y:-0.75} ${SX2:-0.2} ${Y:-0.75} 0.25 || echo "drag failed";;
      sideback) $D "$DEVICE" drag 0.2 ${Y:-0.75} 0.8 ${Y:-0.75} 0.25 || echo "drag failed";;
      sideslow) $D "$DEVICE" drag 0.75 ${Y:-0.75} 0.35 ${Y:-0.75} 1.2 || echo "drag failed";;
      # A slow drag well under half a page anywhere (a panorama section and an open-flat pane are narrower than the
      # screen, so sideslow's 0.4 passes half of them): must spring back.
      sideshort) $D "$DEVICE" drag 0.7 ${Y:-0.75} 0.5 ${Y:-0.75} 1.2 || echo "drag failed";;
      # A short fast throw (a fifth of the width in 60 ms): turns one page by its speed alone, as WP7's flick does.
      flick) $D "$DEVICE" drag 0.7 ${Y:-0.75} 0.5 ${Y:-0.75} 0.06 || echo "drag failed";;
      # Pulled up past a list's foot and let go (after flings have reached it): WP7's compression at the end.
      push) $D "$DEVICE" drag ${X:-0.5} 0.8 ${X:-0.5} 0.3 0.9 || echo "drag failed";;
      link) xcrun simctl openurl "$DEVICE" "$LINK" || echo "link failed";;
      edge) $D "$DEVICE" drag ${EX:-0.01} 0.5 0.9 0.5 0.8 || echo "drag failed";;
      # A press held 0.9 s (Start's edit state).
      hold) $D "$DEVICE" touch ${arg%,*} ${arg#*,} 0.9 || echo "hold failed";;
      # A drag between two places given as x1,y1,x2,y2 (a tile moved in Start's edit state).
      move) IFS=, read -r x1 y1 x2 y2 <<< "$arg"; $D "$DEVICE" drag $x1 $y1 $x2 $y2 1.0 || echo "move failed";;
      tap) if [ -n "$arg" ]; then $D "$DEVICE" touch ${arg%,*} ${arg#*,} 0.05 || echo "tap failed"; else $D "$DEVICE" touch ${TX:-0.3} ${TY:-0.3} 0.05 || echo "tap failed"; fi;;
      # A tap on a thing the app names where it is (Caches/aim.txt, FilmAim: "row1 x y" in fractions of the window),
      # waited for up to 10 s; aim=NAME,X,Y falls back to X,Y if it never says (run 172: the folded tap at (0.4, 0.62) fell
      # in the gap above "top artists" after a layout change, and four folded films never opened a page).
      # aimpress is the same with the finger held 0.35 s (short of a hold), so the press itself is seen: the tilt, W8's pointerDown.
      aim|aimpress) c=$(xcrun simctl get_app_container "$DEVICE" $APP data 2>/dev/null); an=${arg%%,*}; xy=$(aim_still "$c" "$an")
        if [ -z "$xy" ]; then xy=$(echo "${arg#*,}" | tr , ' '); [ "$xy" = "$an" ] && xy="0.4 0.75"; echo "::warning::AIM MISSING $name $an, tapped $xy"; echo "AIM MISSING $name $an" >> dist/lands.txt
        else echo "aim $name $an at $xy"; echo "AIM $name $an $xy" >> dist/lands.txt; fi
        $D "$DEVICE" touch $xy $([ $cmd = aimpress ] && echo 0.35 || echo 0.05) || echo "tap failed";;
      # A press by a thumb that rolls: roll=POINTS,X,Y, down and up a tenth of a second apart, POINTS further up the screen; rollaim=POINTS,NAME
      # the same on a thing the app names.
      roll|rollaim) local rp=${arg%%,*} rx ry rh=${POSE_SIZE##*x}
        if [ $cmd = rollaim ]; then xy=$(aim_at $name "${arg#*,}"); else xy=$(echo "${arg#*,}" | tr , ' '); fi
        rx=${xy% *}; ry=${xy#* }
        $D "$DEVICE" drag $rx $ry $rx $(awk "BEGIN{print $ry - $rp / ${rh:-951}}") 0.1 || echo "roll failed";;
      # A place pressed 0.35 s and let go.
      press) $D "$DEVICE" touch ${arg%,*} ${arg#*,} 0.35 || echo "press failed";;
      # A hold on a thing the app names (as aim): aimhold=NAME,X,Y. A drag from one named thing to another, each held a beat by
      # the finger's own slow start: aimmove=NAME,NAME (Start's edit state: a tile onto another's place).
      aimhold) xy=$(aim_at $name "$arg"); $D "$DEVICE" touch $xy 0.9 || echo "hold failed";;
      aimmove) x1=$(aim_at $name "${arg%%,*},0.27,0.6"); x2=$(aim_at $name "${arg#*,},0.7,0.6"); $D "$DEVICE" drag $x1 $x2 1.4 || echo "move failed";;
      open|partial|closed) $D "$DEVICE" pose $cmd || echo "pose failed";;
      portrait) orient portrait $display;;
      landscape) orient landscape $display;;
      shot) xcrun simctl io "$DEVICE" screenshot --display=$display dist/lfm-$name-$t.png;;
    esac
  done
  sleep $((secs > t ? secs - t : 1))
  xcrun simctl io "$DEVICE" screenshot --display=$display dist/lfm-$name-end.png
  stop_rec $name
  hitches $name
  # How long each tap waited, in the app's own words, for the run's summary: when the first thing moved ("answers at") and
  # when the page that comes began to ("moves at"), for hubs, pages and Back.
  grep -hoE "turn (hub|page|back) (answers at|moves at|w8 moves at|continuum moves at|continuum back moves at|picture back, moves at|page in at|cover in at) [0-9]+ ms(, with its title; the rest of the page at [0-9]+ ms)?" dist/hitches-$name.txt 2>/dev/null | sed "s/^/MOVES $name: /" >> dist/lands.txt || true
  # A long drag (a page dragged back from the edge), in numbers: for every press of a second or more that travelled 100 pt, the
  # frames drawn in each whole second under the finger (least and mean, of the 60 a second the simulator draws), the longest
  # frame, and how many times a second a page was laid out again ("laid": near none when the pages rest as they move). The
  # main thread's stacks for the same seconds are in stalls-NAME.txt (the app writes them out as the finger lifts).
  awk -v n="$name" '
    / frames / { t[k] = $2; f[k] = $4; L[k] = 0; D[k] = -1; for (i = 5; i < NF; i++) { if ($i == "longest_ms") L[k] = $(i + 1); if ($i == "laid") D[k] = $(i + 1) }; k++ }
    / touch press / { p = $5; tr = $8; if (p >= 1 && tr >= 100) { c = 0; s = 0; mn = 999; mx = 0; d = 0; dn = 0
        for (i = 0; i < k; i++) if (t[i] > $2 - p + 1 && t[i] <= $2) { c++; s += f[i]; if (f[i] < mn) mn = f[i]; if (L[i] > mx) mx = L[i]; if (D[i] >= 0) { d += D[i]; dn++ } }
        if (c > 0) printf "DRAG %s: %.1f s under the finger, %d pt: frames a second %d least, %.0f mean; longest frame %d ms; laid out %s a second\n", n, p, tr, mn, s / c, mx, (dn > 0 ? sprintf("%.0f", d / dn) : "?") } }
  ' dist/hitches-$name.txt >> dist/lands.txt 2>/dev/null || true
  local size; size=$(stat -f %z dist/lfm-$name.mp4 2>/dev/null || echo 0)
  if [ "$size" -lt 20000 ]; then
    echo "::error::NOTHING FILMED $name: $size bytes"; rm -f dist/lfm-$name.mp4
    xcrun simctl terminate "$DEVICE" $APP 2>/dev/null
    return 2
  fi
  local pc; pc=$(pose_check $name)
  if [ "$pc" != ok ]; then
    echo "::error::FILM IN THE WRONG POSE $name: $pc"
    xcrun simctl terminate "$DEVICE" $APP 2>/dev/null
    # The retake wrong too: kept and named, never lost (run 180 lost every upright tap film to dist/wrongpose/).
    if [ -n "${FILM_AGAIN:-}" ]; then echo "POSE WRONG $name (retake, kept): $pc" >> dist/lands.txt; return 1; fi
    echo "POSE WRONG $name: $pc" >> dist/lands.txt
    mkdir -p dist/wrongpose; mv -f dist/lfm-$name.mp4 dist/wrongpose/ 2>/dev/null; mv -f dist/hitches-$name.txt dist/wrongpose/ 2>/dev/null
    return 1
  fi
  lands $name
  # Gone before the film ended (build 89 open flat: the Home Screen from 8 s on): the device's own log of its last
  # minutes kept beside the film, and the crash report collected (crash_reports).
  if ! xcrun simctl terminate "$DEVICE" $APP 2>/dev/null; then
    echo "::error::APP GONE during film $name"
    echo "$name" >> dist/crashed.txt
    mkdir -p dist/crash
    xcrun simctl spawn "$DEVICE" log show --last 2m --style compact --predicate 'process == "LastFM" OR eventMessage CONTAINS "local.macpro.LastFM"' > /tmp/crash-log.txt 2>&1
    { grep -iE 'fatal|crash|exception|terminat|signal|jetsam|memory|watchdog|abort|assert|exited' /tmp/crash-log.txt | tail -120; echo "---- tail"; tail -150 /tmp/crash-log.txt; } > dist/crash/log-$name.txt
    crash_reports
  fi
  return 0
}

# The release, made if it isn't there yet; an upload tried three times.
release() {
  gh release view lastfm-latest >/dev/null 2>&1 || gh release create lastfm-latest --prerelease --title "Last.fm app" --notes "The Last.fm app's own build, shots and films (branch lastfm)." --target lastfm
}
# Fails (status 1) if any file never went up after three tries.
upload() {
  local f i ok rc=0
  for f in "$@"; do
    ok=0
    for i in 1 2 3; do gh release upload lastfm-latest "$f" --clobber && { ok=1; break; }; echo "upload $f failed ($i)"; sleep 15; done
    [ $ok = 1 ] || rc=1
  done
  return $rc
}

# The pictures so far, published while the rest is still being taken, so a pass can be looked at before the run ends:
# ZIP is the asset (shots.zip for the shots job, film-shots.zip for the films' stills), the stage is named in stage.txt.
early() {
  (cd dist && zip -qr ../early.zip . -i '*.png') && cp early.zip "$ZIP"
  echo "$GITHUB_SHA $1 run $GITHUB_RUN_NUMBER" > stage.txt
  release
  gh release upload lastfm-latest "$ZIP" stage.txt --clobber || echo "early upload failed ($1)"
  rm -f "$ZIP"
}

# The app's crash reports from the runner (the simulator's are written by the host's ReportCrash), each new one copied to
# dist/crash/ and read out by ci/lfm-crash.py (exception, the runtime's message, the crashed thread named by atos) into
# dist/crash/stacks.txt. Run while the app is still installed: atos reads its binary.
crash_reports() {
  local f b
  mkdir -p dist/crash
  for f in ~/Library/Logs/DiagnosticReports/LastFM*.ips ~/Library/Logs/DiagnosticReports/Retired/LastFM*.ips; do
    [ -f "$f" ] || continue
    b=$(basename "$f")
    [ -f "dist/crash/$b" ] && continue
    cp "$f" dist/crash/
    python3 ci/lfm-crash.py "dist/crash/$b" >> dist/crash/stacks.txt 2>&1
  done
}
