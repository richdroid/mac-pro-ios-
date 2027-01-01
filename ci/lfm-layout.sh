# [layout]: Charts as the build before has it and as this one has it, still beside still, on one machine with the same made-up data. Sourced
# after lfm-sim.sh, lfm-films.sh and lfm-ab.sh. A is the build before, B this one. The stills are read and compared afterwards, on a Mac
# (lfm-ocr.swift, lfm-layout.py: each page's headings in order, then every word's place and size; the runners' machines have no text
# recogniser that works). What was meant to change stands in ci/lfm-layout-meant.txt with its reason; anything else is a fault.

lay_aim() { # NAME,X,Y: pressed where the app says it stands (both builds know the name), or at X,Y
  $D "$DEVICE" touch $(aim_at lay-$LP-$LB $1) 0.05 > /dev/null || echo "tap failed"; sleep ${LAY_WAIT:-4}
}
lay_at() { $D "$DEVICE" touch $1 $2 0.05 > /dev/null || echo "tap failed"; sleep ${LAY_WAIT:-4}; }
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
    folded) LD=1 LBACK="0.895 0.29" LOUT="0.3 0.04" KX="0.12 0.36 0.56" KY=0.21 NAME2="0.66 0.11" ALL="3 0.6" END="18 0.85"; folded;;
    upright) LD=3 LBACK="0.06 0.04" LOUT="0.5 0.04" KX="0.075 0.235 0.39" KY=0.193 NAME2="0.42 0.117" ALL="2 0.456" END="13 0.515"; upright;;
    open) LD=3 LBACK="0.948 0.22" LOUT="0.05 0.5" KX="0.145 0.227 0.306" KY=0.335 ALL="2 0.513" END="16 0.71" ALLX=65; flat;;
  esac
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
# The page used, and looked at again each time. (KX, KY: where the three kinds stand; NAME2: the second stretch's name.)
lay_uses() {
  local k n i x=0.5
  lay_open -tab 1 -kind 1; lay_still rest
  lay_at ${KX%% *} $KY; lay_still kind-artists; lay_at ${KX##* } $KY; lay_still kind-songs; k=${KX#* }; lay_at ${k% *} $KY; lay_still kind-albums
  if [ $LP = open ]; then
    lay_aim stretch,0.2,0.27; lay_still stretch-open
    k=$(aim_at lay-stretch stretch-first,0.2,0.33); lay_at ${k% *} $(echo "${k#* }" | awk '{print $1 + 40 / 669}'); lay_still stretch-named
    lay_aim stretch,0.2,0.27; lay_aim stretch-first,0.2,0.33; lay_still stretch-back
  else
    lay_drag 0.8 0.6 0.2 0.6 0.25; lay_still stretch-swiped; lay_drag 0.2 0.6 0.8 0.6 0.25; lay_still stretch-swiped-back
    lay_at $NAME2; lay_still stretch-named
  fi
  lay_aim chart-report,0.3,0.28; lay_still report; lay_back; lay_still report-back
  lay_aim any-time,0.15,0.28; lay_still any-time; lay_back; lay_still any-time-back
  lay_aim any-time,0.15,0.28; lay_aim preset-3-days,0.2,0.4; lay_still days
  lay_open -tab 1 -kind 1 -pose weeks; lay_still weeks
  if [ $LP = open ]; then lay_drag 0.8 0.75 0.2 0.75 0.25; lay_drag 0.8 0.75 0.2 0.75 0.25; lay_at 0.7 0.5
  else lay_drag 0.5 0.82 0.5 0.42; lay_drag 0.5 0.82 0.5 0.42; lay_drag 0.5 0.82 0.5 0.42; lay_at 0.4 0.6; fi
  lay_still week
  # "show all", and closed again at its end: the same drags bring the key to the same place in both builds (ALL: how many, where; END: on
  # through the 65 rows more).
  lay_open -tab 1 -kind 1; [ $LP = open ] && x=0.6
  for i in $(seq 1 ${ALL% *}); do lay_drag $x 0.82 $x 0.42; done; lay_still all-before; lay_at 0.${ALLX:-5} ${ALL#* }; lay_still all-open
  for i in $(seq 1 ${END% *}); do lay_drag $x 0.82 $x 0.42; done; lay_still all-end; lay_at 0.${ALLX:-5} ${END#* }; lay_still all-closed
  # The sheet up and let go. (Folded and upright only this build has a key for it: the other's still is the page untouched.)
  lay_open -tab 1 -kind 1
  if [ $LB = B ]; then LAY_WAIT=9 lay_aim share-chart,0.39,0.27; elif [ $LP = open ]; then LAY_WAIT=9 lay_at 0.389 0.624; fi
  lay_still sheet; { [ $LB = B ] || [ $LP = open ]; } && lay_at $LOUT; lay_still shared
  xcrun simctl launch "$DEVICE" com.apple.Preferences > /dev/null 2>&1; sleep 5; xcrun simctl launch "$DEVICE" $APP > /dev/null 2>&1; sleep 5; lay_still came-back
  # What a row opens, and Back.
  n=0
  for k in artist album song; do
    lay_open -tab 1 -kind $n; lay_aim row1,0.5,0.63; sleep 3; lay_still opens-$k; lay_back; lay_still opens-$k-back; n=$((n + 1))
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
# The system's sheet after a fold and an opening under it: a still after each tap outside it, in each build. (Open flat both have a key.)
lay_sheet_fold() {
  local n
  lay_pose open; lay_open -tab 1 -kind 1
  if [ $LB = B ]; then LAY_WAIT=9 lay_aim share-chart,0.39,0.27; else LAY_WAIT=9 lay_at 0.389 0.624; fi
  $D "$DEVICE" pose closed > /dev/null; sleep 8; $D "$DEVICE" pose open > /dev/null; sleep 9; orient landscape 3 > /dev/null; sleep 4
  lay_still sheetfold-0; for n in 1 2 3; do lay_at $LOUT; lay_still sheetfold-$n; done
}

# Open flat, the stretch's name in its narrower field, closed and in the open list: this build alone (a name cut holds it back).
lay_names() {
  local n args
  for n in week 6-months all-time past-day new-year; do
    case $n in
      week) args="-week 1795953600";;
      6-months) args="-period 4";;
      all-time) args="-period 6";;
      past-day) args="-period 0";;
      new-year) args="-week 1798372800 -weekName";;
    esac
    if [ $n = new-year ]; then lay_open -tab 1 -kind 1 $args "Dec 27 – Jan 2, 2027"; else lay_open -tab 1 -kind 1 $args; fi
    lay_still name-$n
    case $n in week|all-time|new-year) lay_aim stretch,0.2,0.27; lay_still name-$n-list;; esac
  done
}

lay_whole() {
  local i k
  for i in $(seq 1 80); do
    # (The second of the two apps doesn't start at its first launch on this simulator, whichever build it is: opened again.)
    [ $((i % 15)) = 0 ] && [ -z "$k" ] && { echo "HISTORY $LP $LB nothing yet, opened again" >> dist/lands.txt; lay_open -tab 1; }
    sleep 3; k=$(plutil -extract 'history\.state.complete' raw "$(ab_box)/Library/Preferences/$APP.plist" 2>/dev/null)
    { [ "$k" = true ] || [ "$k" = 1 ]; } && { echo "HISTORY $LP $LB whole after $((i * 3 + 13)) s" >> dist/lands.txt; sleep 8; return 0; }
  done
  echo "HISTORY $LP $LB NOT WHOLE: [$k]" >> dist/lands.txt; return 1
}
lay_publish() {
  rm -rf dist/layj; mkdir -p dist/layj
  local f; for f in dist/lay/*.png; do [ -f "$f" ] && sips -s format jpeg -s formatOptions 85 -Z 1200 "$f" --out dist/layj/$(basename "$f" .png).jpg > /dev/null 2>&1; done
  echo "$GITHUB_SHA layout run $GITHUB_RUN_NUMBER $LAY: $1, $(ls dist/layj | wc -l) stills" > layout-$LAY.txt
  rm -f layout-$LAY.zip; (cd dist && zip -qr ../layout-$LAY.zip layj lands.txt crash 2>/dev/null)
  release; upload layout-$LAY.zip layout-$LAY.txt
}

lay_run() {
  # (The runner's shell ends a step at the first command that fails; here one that fails is said, and the rest goes on.)
  set +e
  LAY=$1; LP=$1; mkdir -p dist/lay
  sim_setup ""; ab_install; ab_app A
  lay_pose $LP
  [ $LP = open ] || calibrate portrait $LD || { sim_again; calibrate portrait $LD; } || { lay_publish "TOUCHES LAND WRONG, not compared"; return 1; }
  # Each left open and alone until its history has been read in full (it says so in its defaults): until then Charts shows Last.fm's own
  # chart, without figures (runs 290 and 291 compared one with its history and one still without).
  # (From nothing both, as on a new phone: the one before had been opened already, to see the posture and the touches. So the two lines also
  # say how long a first read takes in each, left on Charts.)
  for LB in A B; do ab_app $LB; xcrun simctl terminate "$DEVICE" $APP > /dev/null 2>&1; xcrun simctl uninstall "$DEVICE" $APP; done
  ab_install
  for LB in $([ $LP = folded ] && echo B A || echo A B); do
    ab_app $LB; lay_open -tab 1
    # (Neither is judged until both have read their history: a page without it is another page.)
    lay_whole || { crash_reports; lay_publish "HISTORY NOT READ by $LB, nothing compared"; return 1; }
  done
  if [ $LAY = open ] && ! git log -1 --format=%B 2>/dev/null | grep -qF '[pages only]'; then LB=B; ab_app B; lay_names; lay_publish "the stretch's names"; fi
  for LB in A B; do ab_app $LB; lay_pages; done
  lay_publish "the page top to foot"
  git log -1 --format=%B 2>/dev/null | grep -qF '[pages only]' && { crash_reports; lay_publish "done, the pages alone"; return 0; }
  for LB in A B; do ab_app $LB; lay_uses; done
  lay_publish "and used"
  if [ $LAY = folded ]; then LP=turns; for LB in A B; do ab_app $LB; lay_turns; done; LP=$LAY; fi
  if [ $LAY = open ]; then for LB in A B; do ab_app $LB; lay_sheet_fold; done; fi
  crash_reports; lay_publish "done"
}
