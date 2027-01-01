# [layout]: Charts as the build before has it and as this one has it, still beside still, on one machine with the same made-up data. Sourced
# after lfm-sim.sh, lfm-films.sh and lfm-ab.sh. Every press is on a word read off the screen (lfm-ocr.swift), so nothing is asked of either
# build. A is the build before, B this one. ci/lfm-layout.py reads the two: each page's headings in order, then every word's place and size;
# what was meant to change stands in ci/lfm-layout-meant.txt with its reason, and anything else ends the job red.

lay_xy() { # WORDS: where they stand on the screen now (the topmost), as "x y"; nothing when they aren't there
  xcrun simctl io "$DEVICE" screenshot --display=$LD /tmp/lay.png > /dev/null 2>&1
  /tmp/ocr /tmp/lay.png | python3 ci/lfm-layout.py find "$*"
}
lay_tap() { # WORDS: pressed where they stand, looked for up to three times
  local xy n
  for n in 1 2 3; do xy=$(lay_xy "$*"); [ -n "$xy" ] && break; sleep 2; done
  if [ -z "$xy" ]; then echo "LAY NOT FOUND $LP $LB \"$*\"" | tee -a dist/layout-log.txt; return 1; fi
  $D "$DEVICE" touch $xy 0.05 > /dev/null || echo "tap failed"
  sleep ${LAY_WAIT:-4}
}
lay_still() { xcrun simctl io "$DEVICE" screenshot --display=$LD dist/lay/$LP.$1.$LB.png > /dev/null 2>&1; }
lay_open() { # the app opened anew
  xcrun simctl terminate "$DEVICE" $APP > /dev/null 2>&1; sleep 1
  xcrun simctl launch "$DEVICE" $APP -launchLog YES -tilesStill YES "$@" > /dev/null; sleep 13
}
lay_drag() { $D "$DEVICE" drag $1 $2 $3 $4 ${5:-1.0} > /dev/null || echo "drag failed"; sleep 2.5; }
lay_foot() { # NAME X STEPS: scrolled to its foot by the same drags, a still after each
  local i
  for i in $(seq 1 $3); do lay_drag $2 0.82 $2 0.42; lay_still $1$i; done
}
lay_back() { $D "$DEVICE" touch $LBACK 0.05 > /dev/null || echo "back failed"; sleep 4; }
lay_pose() { # folded upright open
  case $1 in
    folded) LD=1 LBACK="0.895 0.29" LOUT="0.3 0.04"; folded;;
    upright) LD=3 LBACK="0.06 0.04" LOUT="0.5 0.04"; upright;;
    open) LD=3 LBACK="0.948 0.22" LOUT="0.05 0.5"; flat;;
  esac
}

# Open flat: a press proved to land where it is meant (the other kind's list comes), the phone turned the other way if not.
lay_true() {
  local r
  for r in - 4 3; do
    [ $r != - ] && { $D "$DEVICE" rotate $r > /dev/null 2>&1; sleep 5; }
    lay_open -tab 1 -kind 1; LB=- lay_tap songs; [ -n "$(lay_xy top songs)" ] && { echo "touches true, open flat (rotate $r)"; return 0; }
  done
  return 1
}
# The page top to foot, for each kind.
lay_pages() {
  local k n=0
  for k in artists albums songs; do
    lay_open -tab 1 -kind $n; lay_still page-$k-0
    case $LP in
      folded) lay_foot page-$k- 0.5 7;;
      upright) lay_foot page-$k- 0.5 4;;
      open) lay_foot page-$k-left- 0.25 3; lay_foot page-$k-right- 0.6 3;;
    esac
    n=$((n + 1))
  done
}
# The page used, and looked at again each time.
lay_uses() {
  local k n i
  lay_open -tab 1 -kind 1; lay_still rest
  for k in artists songs albums; do lay_tap $k; lay_still kind-$k; done
  if [ $LP = open ]; then
    lay_tap "7 days"; lay_still stretch-open; lay_tap "30 days"; lay_still stretch-named; lay_tap "30 days"; lay_tap "7 days"; lay_still stretch-back
  else
    lay_drag 0.8 0.6 0.2 0.6 0.25; lay_still stretch-swiped; lay_drag 0.2 0.6 0.8 0.6 0.25; lay_still stretch-swiped-back
    lay_tap "30 days"; lay_still stretch-named
  fi
  lay_tap "report"; lay_still report; lay_back; lay_still report-back
  lay_tap "any time"; lay_still any-time; lay_back; lay_still any-time-back
  lay_tap "any time"; lay_tap "3 days"; lay_still days
  lay_tap "any time"
  for i in 1 2 3 4 5; do [ -n "$(lay_xy nov 22)" ] && break; if [ $LP = open ]; then lay_drag 0.8 0.75 0.2 0.75 0.4; else lay_drag 0.5 0.8 0.5 0.3 0.4; fi; done
  lay_tap "nov 22"; lay_still week
  # "show all", and closed again at its end.
  lay_open -tab 1 -kind 1
  local x=0.5; [ $LP = open ] && x=0.6
  for i in 1 2 3 4 5; do [ -n "$(lay_xy show all)" ] && break; lay_drag $x 0.82 $x 0.42; done
  lay_tap "show all"; lay_still all-open
  for i in $(seq 1 24); do [ -n "$(lay_xy show the top)" ] && break; $D "$DEVICE" drag $x 0.85 $x 0.15 0.12 > /dev/null; sleep 1.5; done
  lay_still all-end; lay_tap "show the top"; lay_still all-closed
  # The sheet up and let go. (Folded and upright only this build has a key for it: the other's still is the page untouched.)
  lay_open -tab 1 -kind 1
  if [ $LB = B ] || [ $LP = open ]; then LAY_WAIT=9 lay_tap "share"; xcrun simctl io "$DEVICE" screenshot --display=$LD dist/lay-sheet-$LP.$LB.png > /dev/null 2>&1; $D "$DEVICE" touch $LOUT 0.05 > /dev/null; sleep 4; fi
  lay_still shared
  xcrun simctl launch "$DEVICE" com.apple.Preferences > /dev/null 2>&1; sleep 5; xcrun simctl launch "$DEVICE" $APP > /dev/null 2>&1; sleep 5; lay_still came-back
  # What a row opens, and Back.
  n=0
  for k in artist album song; do
    lay_open -tab 1 -kind $n; $D "$DEVICE" touch $(aim_at lay-$k row1,0.5,0.63) 0.05 > /dev/null; sleep 7; lay_still opens-$k; lay_back; lay_still opens-$k-back; n=$((n + 1))
  done
  lay_open -hub home; lay_still start
}
# All six ways from one posture to another, on the page.
lay_turns() {
  lay_pose folded; lay_open -tab 1 -kind 1; lay_still turn-0
  $D "$DEVICE" pose open > /dev/null; sleep 9; LD=3; orient portrait 3 > /dev/null; sleep 5; lay_still turn-1-folded-to-upright
  orient landscape 3 > /dev/null; sleep 6; lay_still turn-2-upright-to-open
  orient portrait 3 > /dev/null; sleep 6; lay_still turn-3-open-to-upright
  $D "$DEVICE" pose closed > /dev/null; sleep 9; LD=1; lay_still turn-4-upright-to-folded
  orient landscape 1 > /dev/null; sleep 2; $D "$DEVICE" pose open > /dev/null; sleep 9; LD=3; orient landscape 3 > /dev/null; sleep 5; lay_still turn-5-folded-to-open
  $D "$DEVICE" pose closed > /dev/null; sleep 9; LD=1; orient portrait 1 > /dev/null; sleep 5; lay_still turn-6-open-to-folded
}
# The system's sheet after a fold and an opening under it: how many taps outside it takes, in each build. (Open flat both have a key.)
lay_sheet_fold() {
  lay_pose open; lay_open -tab 1 -kind 1
  LAY_WAIT=9 lay_tap "share" || return
  $D "$DEVICE" pose closed > /dev/null; sleep 8; $D "$DEVICE" pose open > /dev/null; sleep 9; orient landscape 3 > /dev/null; sleep 4
  local n=0
  while [ -n "$(lay_xy Copy)" ] && [ $n -lt 4 ]; do n=$((n + 1)); $D "$DEVICE" touch $LOUT 0.05 > /dev/null; sleep 4; done
  echo "SHEET AFTER A FOLD, open flat, $LB: gone after $n taps outside$([ $n -ge 4 ] && echo ' (still up)')" | tee -a dist/layout-log.txt
}

lay_publish() {
  rm -rf dist/layj; mkdir -p dist/layj
  local f; for f in dist/lay/*.png dist/lay-sheet-*.png; do [ -f "$f" ] && sips -s format jpeg -s formatOptions 80 -Z 1100 "$f" --out dist/layj/$(basename "$f" .png).jpg > /dev/null 2>&1; done
  { echo "$GITHUB_SHA layout run $GITHUB_RUN_NUMBER $LAY"; cat dist/layout.txt dist/layout-log.txt 2>/dev/null; } > layout-$LAY.txt
  (cd dist && zip -q0r ../layout-$LAY.zip layj words-*.tsv layout.txt layout-log.txt lands.txt 2>/dev/null)
  release; upload layout-$LAY.txt layout-$LAY.zip
}
# Each still read, the two builds compared. STAGE names the stills; not 0 when something differs that isn't on the list.
lay_compare() {
  /tmp/ocr dist/lay/$1 > dist/words-$2.tsv 2>/dev/null
  python3 ci/lfm-layout.py compare dist/words-$2.tsv ci/lfm-layout-meant.txt | tee -a dist/layout.txt
  return ${PIPESTATUS[0]}
}

lay_run() {
  # (The runner's shell ends a step at the first command that fails; here a difference is an answer, to be published.)
  set +e
  local bad=0
  LAY=$1; mkdir -p dist/lay; : > dist/layout.txt; : > dist/layout-log.txt
  swiftc -O -o /tmp/ocr ci/lfm-ocr.swift || return 1
  sim_setup ""; ab_install; ab_app A
  LP=$LAY; lay_pose $LP
  if [ $LP = open ]; then lay_true; else calibrate portrait $LD || { sim_again; calibrate portrait $LD; }; fi || { echo "TOUCHES LAND WRONG, $LP: not compared" | tee -a dist/layout-log.txt; lay_publish; return 1; }
  # First the page as it is opened, top to foot: a heading that moved ends it here (a word's place is said, and the rest is still looked at).
  for LB in A B; do ab_app $LB; lay_pages; done
  lay_compare "$LP.page-*.png" page; bad=$?
  lay_publish
  [ $bad = 2 ] && { echo "::error::THE PAGE ISN'T LAID OUT AS BEFORE, $LP: see layout-$LAY.txt"; return 1; }
  for LB in A B; do ab_app $LB; lay_uses; done
  if [ $LAY = folded ]; then LP=turns; for LB in A B; do ab_app $LB; lay_turns; done; LP=$LAY; fi
  if [ $LAY = open ]; then for LB in A B; do ab_app $LB; lay_sheet_fold; done; fi
  lay_compare "*.png" all; bad=$?
  crash_reports; lay_publish
  [ $bad = 0 ]
}
