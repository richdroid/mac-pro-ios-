#!/bin/bash
# Before anything is filmed: the build just made opens and stays open (12-23: run 190 filmed 100 minutes of an app that
# stopped on Home at every first opening). On a phone it was never on, then again, then on two hubs, 9 s each, on the
# mock; a launch that ends in that time is written to dist/STOPPED at once, with the crash read out, and that fails the build.
# Usage: ci/lfm-smoke.sh APP_BUNDLE     (needs only simctl: no Device Hub, so in the posture the simulator starts in)
. ci/lfm-sim.sh
DEVICE=$(xcrun simctl list devices available -j | jq -r '[.devices[][] | select(.name | test("^iPhone"))] | (map(select(.name | test("Duo"))) + .)[0].udid')
t0=$(date +%s); xcrun simctl boot "$DEVICE"; xcrun simctl bootstatus "$DEVICE" -b | tail -1; echo "booted after $(( $(date +%s) - t0 )) s"
xcrun simctl uninstall "$DEVICE" $APP 2>/dev/null; xcrun simctl install "$DEVICE" "$1" || exit 1
bad=0
try() { # name, args…
  local name=$1 out pid; shift
  out=$(xcrun simctl launch "$DEVICE" $APP -launchLog YES "$@"); pid=${out##*: }
  sleep 9
  if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then echo "stays open: $name"
  elif [[ "$pid" =~ ^[0-9]+$ ]]; then echo "::error::THE APP STOPPED: $name ($*)"; echo "stopped: $name ($*)" >> dist/STOPPED; bad=1
  else echo "::warning::no launch: $name ($out)"; fi
  xcrun simctl terminate "$DEVICE" $APP 2>/dev/null; sleep 1
}
try "first opening"
try "second opening"
for h in charts profile; do try "$h" -hub $h; done
xcrun simctl io "$DEVICE" screenshot dist/smoke.png > /dev/null 2>&1
if [ $bad = 1 ]; then sleep 8; crash_reports; sed 's/^/::error::/' dist/crash/stacks.txt 2>/dev/null | head -20; head -60 dist/crash/stacks.txt >> dist/STOPPED 2>/dev/null; fi
xcrun simctl shutdown "$DEVICE"
exit $bad
