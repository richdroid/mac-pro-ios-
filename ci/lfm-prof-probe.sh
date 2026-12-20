#!/bin/bash
# The Time Profiler probe (a commit tagged [prof probe]): Release built for the simulator, the Duo booted, ONE cold
# launch and ONE fold (posture-home: folded Start turned sideways and back) recorded with xctrace, exported and reduced
# by ci/lfm-heavy.py to dist/prof-prof-*.txt (and the raw exports as dist/xml-*.xml.gz); then open flat Start's hero
# tapped to now playing the same way. About 25 minutes; nothing else runs.
# Why (run 166): all four profiles of the films job came back "0 bytes exported ... Document Missing Template Error".
# The films' hitch logs say why: walk-hub-open's app ran 123.9 s for a 14 s recording, i.e. xctrace record never
# returned after its time limit, lim() sent SIGINT at 104 s and SIGKILL at 119 s, and a killed recorder leaves a trace
# bundle with no template in it. Its own log was never printed. So this probe prints everything (the runner's template
# list, every xctrace command, its log and how long it took) and tries the recording three ways until one finishes:
# the simulator by UDID, the host Mac attached to the app's pid (a simulator app is a host process), and the host as
# root (Instruments may wait on an authorization dialog no one can answer on a runner).
# Sourced pieces: ci/lfm-sim.sh (sim_setup, folded, orient), ci/lfm-prof.sh (steps, prof_pick_mode, heavy_launch, heavy_motion).
set +e
cd "$(dirname "$0")/.."
mkdir -p dist
. ci/lfm-sim.sh
. ci/lfm-prof.sh
APPB=${1:-build-sim/Build/Products/Release-iphonesimulator/LastFM.app}
DSYM=${APPB}.dSYM
log() { echo "== $* ($(date -u +%T))"; }
# Each profile published the moment it is reduced (probe run 168 hung after the fold, past its step and job limits, and
# published nothing): what is done goes up whatever happens after.
pub() {
  local n=$1
  [ -n "${GH_TOKEN:-}" ] || return 0
  (cd dist && zip -q0 ../prof-xml-$n.zip xml-$n.xml.gz 2>/dev/null)
  release
  # The app's whole hitch log beside it (probe 177: the "moves at" lines fall after the first 40 lines the reduction keeps).
  [ -f dist/hitches-$n.txt ] && cp dist/hitches-$n.txt dist/prof-hitches-$n.txt
  upload dist/prof-$n.txt dist/prof-records.txt dist/prof-env.txt ${2:+prof-xml-$n.zip} $( [ -f dist/prof-hitches-$n.txt ] && echo dist/prof-hitches-$n.txt ) || echo "upload $n failed"
}
# The whole probe given 55 minutes at most, its own pid named (never a broad kill).
# Its children by pid too (a recorder or export left behind would hold the step's log pipe open and keep it running).
tree() { local c; for c in $(pgrep -P $1); do tree $c; echo $c; done; }
# The sleep holds no pipe of the step's (killed with its subshell at the end, a sleep left on the log pipe would keep the
# step open for the rest of its half hour).
ME=$$; ( sleep 3300 < /dev/null > /dev/null 2>&1; my=$(sh -c 'echo $PPID'); echo "probe watchdog: 55 minutes, stopping $ME and its children"
  ps -o pid,etime,command -p "$(tree $ME | tr '\n' ',' | sed 's/,$//')" 2>/dev/null | cut -c1-200
  for p in $(tree $ME); do [ $p != $my ] && kill -TERM $p 2>/dev/null; done; kill -TERM $ME ) & WD=$!

{
  log env
  sw_vers -productVersion; xcode-select -p; xcodebuild -version
  xcrun xctrace version
  log "xctrace list templates"; xcrun xctrace list templates
  log "xctrace list instruments (head)"; xcrun xctrace list instruments 2>&1 | head -60
  log "DevToolsSecurity"; prof_auth
  id
  ls -d "$DSYM" 2>&1
} > dist/prof-env.txt 2>&1
cat dist/prof-env.txt

prof_tpl; echo "template: '$PROF_TPL'"
export PROF_DSYM=$DSYM

log sim_setup
sim_setup "$APPB"
xcrun xctrace list devices 2>&1 | tee -a dist/prof-env.txt | head -30
folded
# The mock's history read once, so the launch recorded is a cold process on a warm store, as his phone opens it.
xcrun simctl launch "$DEVICE" $APP -hub home; sleep 30; xcrun simctl terminate "$DEVICE" $APP; sleep 2

# The simulator by UDID records (probe 167: trial 41 s, launch 249 s, fold 64 s to finish). What failed in 168-170 was
# time: after "Reached specified time limit, ending recording..." xctrace takes minutes to write its file on this runner,
# and 170's launch was killed at 256 s in that state. So no trial, ten minutes' grace per recording, the fold and the
# open-flat push (attached, quicker to finish) before the launch, each published as it lands.
export PROF_MODE=sim PROF_GRACE=600
log "posture-home"
STEPS="shot:4 landscape:6 shot:2 portrait:6 shot:2" heavy_motion prof-posture-home 1 26 -hub home
pub prof-posture-home xml
# Probe 177: the upright first tap (run 176: 755 ms to motion, the page in as an empty box, every figure in one frame),
# recorded three ways by launch argument: as built (hidden parts left out of the first frame), as run 176 had it (drawn
# at 0.001), and each entering part drawn in its own layer (drawingGroup). Same film as tap-artist-portrait.
upright
log "tapU"
STEPS="aim=row1,0.4,0.75:6 shot:2 shot:2" heavy_motion prof-tapU 3 14 -tab 1 -kind 0
pub prof-tapU xml
log "tapU-176"
STEPS="aim=row1,0.4,0.75:6 shot:2 shot:2" heavy_motion prof-tapU-176 3 14 -tab 1 -kind 0 -entersAlpha 0.001
pub prof-tapU-176 xml
log "tapU-layer"
STEPS="aim=row1,0.4,0.75:6 shot:2 shot:2" heavy_motion prof-tapU-layer 3 14 -tab 1 -kind 0 -entersIsolate 1
pub prof-tapU-layer xml
xcrun simctl shutdown "$DEVICE"
kill $WD 2>/dev/null
log done
