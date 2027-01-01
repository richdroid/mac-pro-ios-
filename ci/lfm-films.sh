# The films, one function per posture (12-23), sourced by the films jobs of .github/workflows/lastfm.yml after ci/lfm-sim.sh.
# Each job films its own posture on a simulator of its own and publishes its own zip, frame times, crash list and
# films-POSTURE.txt as it finishes; films.txt, hitches.txt and crashes.txt are then put together from those of the same commit.
# Trimmed 12-23: the Time Profiler recordings (every film's stalls are already named by stalls-read.txt), the scroll and link
# repeats, and films that showed what another shows (home-swipe, home-now, home-pan beside home-wrap, home-peek-drag, tap-track,
# pan-name, home-open-pan-nobg). What each film is for: /tmp/rot183-claims.md and warden-checklist.md.

# Presses by a thumb that rolls 14 and 24 pt before it lifts, each thing in a film of its own, with plain taps between: a row, Back, the
# heart, a tile. Up to 10 pt is a tap everywhere; past it the page under the thumb is seen to follow, or the press lands.
# $1: the posture's end of the name, $2 the display, $3 where Back is.
films_rolled() {
  STEPS="rollaim=14,row1,0.4,0.75:7 shot:3 rollaim=24,row1,0.4,0.75:1 shot:3" film rolled-row$1 $2 26 -tab 1 -kind 0
  STEPS="aim=row1,0.4,0.75:7 roll=14,$3:3 shot:3 aim=row1,0.4,0.75:1 roll=24,$3:3 shot:3" film rolled-back$1 $2 28 -tab 1 -kind 0
  STEPS="rollaim=14,heart,0.55,0.35:7 shot:2 rollaim=24,heart,0.55,0.35:2 shot:2" film rolled-heart$1 $2 18 -tab 0 -pose track
  STEPS="rollaim=14,tile-now,0.3,0.34:7 shot:3 tap=$3:1 shot:3 rollaim=24,tile-now,0.3,0.34:1 shot:3" film rolled-tile$1 $2 28 -hub home
}

# Songs in twos off one record, each two off another: on Start's tile, then on now playing's own page. Same record, the
# cover stands still. $1: the posture's end of the name, $2 the display.
films_record() {
  STEPS="shot:6 shot:5 shot:5 shot:5" film record-tile$1 $2 32 -hub home -mockAdvance 7 -mockRecord YES -nowSize wide
  STEPS="shot:6 shot:5 shot:5 shot:5" film record-page$1 $2 32 -hub nowPlaying -mockAdvance 7 -mockRecord YES
}

# Charts used as it is used: kinds and stretches chosen one after another, fifteen presses, a second apart. The words are pressed where
# they stand in every build (they have no name to be found by): the kinds, and the next stretch's name beside the one he is on.
# $1: the posture's end of the name, $2 the display, $3 the kinds' line, $4 to $6 where each kind is, $7 the names' line, $8 the next name.
films_charts_choose() {
  local a="tap=$4,$3" b="tap=$5,$3" c="tap=$6,$3" n="tap=$8,$7"
  STEPS="$a:9 $c:1 $b:1 $n:1 $a:2 $c:1 $n:1 $b:2 $a:1 $c:1 $b:1 $n:1 $c:2 $a:1 $b:1 shot:2" film charts-choose$1 $2 34 -tab 1
}

# No row ever with another's cover, number or bar. A kind chosen and chosen back as fast as a hand can, then a choice with a swipe begun
# before it has rested, and four choices faster than that rest; again with every cover four seconds late, so covers come to
# rows that have moved on. $1: the posture's end of the name, $2 the display, $3 the kinds' line, $4 to $6 where each kind is.
films_charts_rows() {
  local a=$4,$3 b=$5,$3 c=$6,$3 on=0.8,0.6,0.2,0.6 back=0.2,0.6,0.8,0.6 m f
  for m in rows late; do
    f=; [ $m = late ] && f="-mockSlowArt YES"
    STEPS="quick=$a+0.25,$b+0.25,$a+0.25,$b:9 shot:3 quick=$c+0.3,$on:2 shot:3 quick=$a+0.2,$b+0.2,$c+0.2,$a+0.3,$on+0.3,$on:2 shot:3 quick=$b+0.3,$back+0.3,$c+0.3,$back:2 shot:6" film charts-$m$1 $2 40 -tab 1 $f
  done
}
# The recorder's own check: the phone at rest between touches, nothing else drawing, eight presses and drags. stamp_ms below 0 says the
# first tick of its clock carried the time of a frame before the finger (motion lines in lands.txt).
films_recorder() {
  stopped && return 0
  if [ -n "$JUST" ]; then case ",$JUST," in *,recorder,*) ;; *) return 0;; esac; fi
  local c i
  c=$(xcrun simctl get_app_container "$DEVICE" $APP data 2>/dev/null); rm -f "$c/Library/Caches/motion.txt"
  xcrun simctl launch "$DEVICE" $APP -launchLog YES -motionFile YES -tab 1 > /dev/null; sleep 14
  for i in 1 2 3 4; do
    $D "$DEVICE" touch 0.36 0.21 0.05 || echo "tap failed"; sleep 5
    $D "$DEVICE" drag 0.5 0.75 0.5 0.55 0.6 || echo "drag failed"; sleep 5
    $D "$DEVICE" drag 0.5 0.55 0.5 0.75 0.6 || echo "drag failed"; sleep 5
  done
  sed 's/^/RECORDER /' "$c/Library/Caches/motion.txt" >> dist/lands.txt 2>/dev/null || echo "RECORDER wrote nothing" >> dist/lands.txt
  xcrun simctl terminate "$DEVICE" $APP || true
}

# The system's sheet by the app's own log ($1, or the running app's): up from when it is hung until the app says it has closed.
share_up() {
  local f=$1
  [ -n "$f" ] || f="$(xcrun simctl get_app_container "$DEVICE" $APP data 2>/dev/null)/Library/Caches/launch-log.txt"
  grep -hE "share sheet (hangs at|closed)|share [a-z]+ sheet up at" "$f" 2>/dev/null | tail -1 | grep -qv "sheet closed"
}
# The finger, for the sharing films: with the sheet up it presses only the places beside it. (A press meant for the key under it fell on
# "Reminders" in runs 291 and 292, and the films after it showed its question.)
share_touch() {
  if [ "$2" = touch ] && share_up; then
    case "$3 $4" in "0.05 0.5"|"0.5 0.04"|"0.3 0.04"|"0.88 0.9") ;; *) echo "SHARE HELD BACK: a press at $3 $4, the sheet is up" >> dist/lands.txt; return 0;; esac
  fi
  $SHARE_HAND "$@"
}
# One film, and what the app's log says came of it. Something chosen in the sheet, or a sheet that never closed: said, and the simulator
# started again, so the next film begins clean.
share_film() {
  local f=dist/launch-$1.txt; rm -f "$f"
  film "$@"
  [ -f "$f" ] || return 0
  echo "SHARE $1: $(share_said "$f")" >> dist/lands.txt
  share_said "$f" | grep -q WRONG && { stopped || sim_again; }
  return 0
}
share_said() {
  local n u c w=""
  n=$(grep -cE "share [a-z]+ pressed" "$1"); u=$(grep -cE "share [a-z]+ sheet up at" "$1"); c=$(grep -c "share sheet closed: nothing chosen" "$1")
  grep "share sheet closed" "$1" | grep -qv "nothing chosen" && w="WRONG: something in the sheet was chosen, "
  share_up "$1" && w="${w}WRONG: the sheet never closed, or something opened from it, "
  [ "$u" = 0 ] && w="${w}WRONG: no sheet came, "
  echo "${w}pressed $n, up $u, closed $c"
}
# Sharing: the ranked chart and the collage, each at one press. The system's sheet is let go by a tap above it, then another kind is
# shared. A picture that takes a second and a half (the dots), one that never comes ("retry", then "share" again), one that takes too
# long. $1: the posture's end of the name, $2 the display, $3 a place outside the sheet.
films_share() {
  # ([pages only]: what an earlier run's open flat films missed. Nothing of the other postures again.)
  [ -n "$JUST" ] && [ "$1" != -open ] && git log -1 --format=%B 2>/dev/null | grep -qF '[pages only]' && return 0
  # (The sheet's "Reminders" asks for the contacts when it is opened, and its question lies over every film after it: answered beforehand.)
  xcrun simctl privacy "$DEVICE" grant contacts com.apple.reminders > /dev/null 2>&1
  local hand=$D; SHARE_HAND=$D; D=share_touch
  STEPS="aim=share-chart:8 shot:3 tap=$3:1 shot:2 aim=share-chart:1 shot:3 tap=$3:1 shot:2" share_film share-ranked$1 $2 28 -tab 1
  if [ "$1" = -open ]; then STEPS="aim=share-collage:8 shot:3 tap=$3:1 shot:2" share_film share-collage$1 $2 18 -tab 1
  else local to="slow:7 slow:2 slow:2 slow:2"; [ "$1" = -portrait ] && to="slow:7 slow:2"
    STEPS="$to shot:2 aim=share-collage:1 shot:3 tap=$3:1 shot:2" share_film share-collage$1 $2 32 -tab 1; fi
  # (Open flat one press: the second fell on the sheet, on "Reminders", whose question about contacts then lay over every film after it.)
  local again="aim=share-chart:0 "; [ "$1" = -open ] && again=
  STEPS="aim=share-chart:8 ${again}shot:3 tap=$3:1 shot:2" share_film share-not-ready$1 $2 24 -tab 1 -shareSlow 3.5
  STEPS="aim=share-chart:8 shot:1 aim=share-chart:1 shot:3 tap=$3:1 shot:2" share_film share-fails$1 $2 24 -tab 1 -shareFail 1
  # A week of the list and days of his own, each shared from its chart. (Past the stretches the list is weeks alone, wherever it stops;
  # open flat they are the hub's last section.)
  local w="fling:7 fling:1 shot:2 tap=0.4,0.6:1"; [ "$1" = -open ] && w="side:7 side:2 shot:2 tap=0.7,0.5:1"
  STEPS="$w shot:3 aim=share-chart:1 shot:3 tap=$3:1 shot:2" share_film share-week$1 $2 32 -tab 1 -pose weeks
  STEPS="aim=share-chart:9 shot:3 tap=$3:1 shot:2" share_film share-days$1 $2 22 -tab 1 -pose range
  # The phone turned or folded with the sheet up: the sheet by its key again, let go, and the key pressed once more.
  case "$1" in
    -portrait)
      STEPS="aim=share-chart:8 shot:3 landscape:1 shot:6 tap=0.05,0.5:1 shot:2 aim=share-chart:1 shot:3 portrait:1 shot:6 tap=$3:1 shot:2 aim=share-chart:1 shot:3 tap=$3:1 shot:2" share_film share-turn$1 $2 60 -tab 1
      STEPS="aim=share-chart:8 shot:3 closed:1 open:6 shot:6 tap=$3:1 shot:2 aim=share-chart:1 shot:3 tap=$3:1 shot:2" share_film share-shut$1 $2 46 -tab 1;;
    -open) STEPS="aim=share-collage:8 shot:3 portrait:1 shot:6 tap=0.5,0.04:1 shot:2 landscape:1 shot:6 aim=share-collage:1 shot:3 tap=$3:1 shot:2" share_film share-turn$1 $2 46 -tab 1;;
    *) STEPS="aim=share-chart:8 shot:3 open:1 closed:6 shot:6 tap=0.88,0.9:1 shot:2 tap=$3:1 shot:2 aim=share-chart:1 shot:3 tap=$3:1 shot:2" share_film share-shut$1 $2 46 -tab 1;;
  esac
  D=$hand
}
# Charts opened over and over (runs 288 and 291: a page left on its empty ranks with its chart there), each time a still and what the app's
# own log says of the page in front: "shows what came", or "LEFT BEHIND". Twenty launches straight onto it; ten told of nothing as a chart
# comes (-netOnly), which show how often SwiftUI's own word is missed and that the look after it mends it; opened from Start; a stretch
# changed and a kind chosen while the chart is on its way; the app away when it comes. $1: the posture.
films_charts_opens() {
  # (opens-loading: only the three with a stretch changed and a kind chosen while the chart is on its way.)
  case ",$JUST," in *,charts-opens,*|*,opens-loading,*) ;; *) return 0;; esac
  stopped && return 0
  git log -1 --format=%B 2>/dev/null | grep -qF '[pages only]' && [ $1 != open ] && return 0
  local full=1; case ",$JUST," in *,charts-opens,*) ;; *) full=;; esac
  . ci/lfm-layout.sh
  local c i n=0 w; LB=B LAY=$1 LP=$1; lay_pose $1
  c=$(xcrun simctl get_app_container "$DEVICE" $APP data 2>/dev/null)
  opens_go() { # ARGS: the app opened anew
    xcrun simctl terminate "$DEVICE" $APP > /dev/null 2>&1; rm -f "$c/Library/Caches/launch-log.txt" "$c/Library/Caches/ready.txt"; sleep 1
    xcrun simctl launch "$DEVICE" $APP -launchLog YES -tilesStill YES "$@" > /dev/null
  }
  opens_ready() { for w in $(seq 1 100); do grep -qx "$1" "$c/Library/Caches/ready.txt" 2>/dev/null && return; sleep 0.3; done; echo "OPENS $LP: $1 never said it was up" >> dist/lands.txt; }
  opens_read() { # NAME: until the page in front says what it shows (40 s), then a still
    for w in $(seq 1 80); do grep -qE "in front: (shows|LEFT)" "$c/Library/Caches/launch-log.txt" 2>/dev/null && break; sleep 0.5; done
    n=$((n + 1)); w=dist/lfm-opens-$LP-$(printf %02d $n)-$1.png
    xcrun simctl io "$DEVICE" screenshot --display=$LD $w > /dev/null 2>&1; sips -Z 700 $w > /dev/null 2>&1
    echo "OPENS $LP $(printf %02d $n) $1: $(grep -h "page " "$c/Library/Caches/launch-log.txt" 2>/dev/null | cut -d' ' -f4- | sort | uniq -c | sed 's/^ *//' | tr '\n' ';')" >> dist/lands.txt
  }
  [ -n "$full" ] && for i in $(seq 1 20); do opens_go -tab 1 -kind $((i % 3)); opens_read straight; done
  [ -n "$full" ] && for i in $(seq 1 10); do opens_go -tab 1 -kind $((i % 3)) -netOnly YES; opens_read control; done
  [ -n "$full" ] && for i in 1 2 3; do opens_go -hub home; sleep 9; [ $LP = folded ] && lay_drag 0.5 0.8 0.5 0.3 0.3; LAY_WAIT=1 lay_aim tile-charts,0.25,0.7; opens_read from-start; done
  for i in 1 2 3; do
    opens_go -tab 1 -chartSlow 8; opens_ready hub-charts; sleep 1
    if [ $LP = open ]; then LAY_WAIT=1 lay_aim stretch,0.2,0.27; w=$(aim_at opens-stretch stretch-first,0.2,0.33); LAY_WAIT=1 lay_at ${w% *} $(echo "${w#* }" | awk '{print $1 + 80 / 669}')
    else lay_drag 0.8 0.6 0.2 0.6 0.25; fi
    LAY_WAIT=1 lay_at ${KX%% *} $KY; sleep 9; opens_read while-loading
  done
  [ -n "$full" ] && for i in 1 2 3; do
    opens_go -tab 1 -chartSlow 8; opens_ready hub-charts
    xcrun simctl launch "$DEVICE" com.apple.Preferences > /dev/null 2>&1; sleep 12; xcrun simctl launch "$DEVICE" $APP > /dev/null 2>&1; sleep 4; opens_read away
  done
  xcrun simctl terminate "$DEVICE" $APP > /dev/null 2>&1
  grep "^OPENS $LP" dist/lands.txt | awk '{t++} /in front: shows/{s++} /LEFT BEHIND/{l++} END {print "OPENS '$LP' IN ALL: " t " openings, " s+0 " show their chart, " l+0 " left behind"}' >> dist/lands.txt
}
# The pictures themselves, made by the same press, taken out of the app: what they are, their size, and the sheet over them.
films_share_files() {
  stopped && return 0
  if [ -n "$JUST" ]; then case ",$JUST," in *,share-files,*) ;; *) return 0;; esac; fi
  local c n
  share_file() {
    n=$1; shift
    c=$(xcrun simctl get_app_container "$DEVICE" $APP data 2>/dev/null); rm -rf "$c/Library/Caches/share"; hitches clear
    xcrun simctl launch "$DEVICE" $APP -launchLog YES "$@" > /dev/null; sleep 9
    $D "$DEVICE" touch $(aim_at share-$n share-chart) 0.05 || echo "tap failed"
    sleep 6; xcrun simctl io "$DEVICE" screenshot --display=1 dist/lfm-share-sheet-$n.png
    for f in "$c"/Library/Caches/share/*; do
      [ -f "$f" ] || { echo "SHARE FILE $n: none" >> dist/lands.txt; continue; }
      echo "SHARE FILE $n: $(basename "$f") $(file -b "$f") $(stat -f %z "$f") bytes" >> dist/lands.txt
      sips -s format png "$f" --out "dist/lfm-share-file-$n.png" > /dev/null
    done
    xcrun simctl terminate "$DEVICE" $APP || true
  }
  share_file albums -tab 1 -kind 1; share_file artists -tab 1 -kind 0; share_file songs -tab 1 -kind 2 -period 2
  share_file three -tab 1 -kind 1 -shareRows 3; share_file one -tab 1 -kind 2 -shareRows 1; share_file long -tab 1 -kind 1 -shareLong YES
  share_file bare -tab 1 -kind 1 -mockNoArt YES; share_file days -tab 1 -kind 1 -pose range
  share_save save 0.329,0.824 "0.615 0.625"
  share_save refused 0.329,0.824 "0.385 0.625" told
}
# "Save Image" pressed in the sheet, never asked before: the system asks, with the app's own words, and is allowed. The app must still be
# running and the picture in the phone's photos. $1 name, $2 where the action stands in the sheet, $3 where "Allow" (or "Don't Allow")
# is, $4 "told": stills of what the app says straight after it. (Refused, the system leaves "Save Image" out of the sheet from then on.)
share_save() {
  local c m n p k
  m=$HOME/Library/Developer/CoreSimulator/Devices/$DEVICE/data/Media/DCIM
  xcrun simctl privacy "$DEVICE" reset photos-add $APP; hitches clear
  n=$(find "$m" -type f 2>/dev/null | wc -l)
  p=$(xcrun simctl launch "$DEVICE" $APP -launchLog YES -tab 1); p=${p##* }; sleep 9
  $D "$DEVICE" touch $(aim_at share-$1 share-chart) 0.05 || echo "tap failed"; sleep 7
  $D "$DEVICE" touch ${2%,*} ${2#*,} 0.05 || echo "tap failed"; sleep 5
  xcrun simctl io "$DEVICE" screenshot --display=1 dist/lfm-share-$1.png
  # Its question answered with "Allow", so the picture is saved and the question stands over no later film.
  $D "$DEVICE" touch $3 0.05 || echo "tap failed"
  [ -n "${4:-}" ] && for k in 1 2 3 4 5 6 7 8; do sleep 0.7; xcrun simctl io "$DEVICE" screenshot --display=1 dist/lfm-share-$1-told$k.png; done
  sleep 5; xcrun simctl io "$DEVICE" screenshot --display=1 dist/lfm-share-$1-after.png
  c=$(xcrun simctl get_app_container "$DEVICE" $APP data 2>/dev/null)
  grep -hE "share sheet closed" "$c/Library/Caches/launch-log.txt" 2>/dev/null | sed "s/^/SHARE SAVE $1: /" >> dist/lands.txt
  kill -0 $p 2>/dev/null && c="still running" || c="CLOSED"
  echo "SHARE SAVE $1: app $c, photos before $((n)) after $(($(find "$m" -type f 2>/dev/null | wc -l)))" >> dist/lands.txt
  xcrun simctl terminate "$DEVICE" $APP || true
}

# A tile tapped 1, 2 and 5 s after Start is drawn at a launch, the first thing touched, the touch made ready before the app is opened
# (early_touch). First with no kept picture of Start, as after an update, then on the kept one. $1: the posture's end of the name, $2 the
# display, $3 the tile's place.
films_first_tap() {
  local w c
  for w in 1 2 5; do
    c=$(xcrun simctl get_app_container "$DEVICE" $APP data 2>/dev/null) && rm -rf "$c/Library/Caches/launch"
    EARLY=$3,$w STEPS="shot:14 shot:2" film first-tap-cold$w$1 $2 18 -hub home
    EARLY=$3,$w STEPS="shot:14 shot:2" film first-tap-kept$w$1 $2 18 -hub home
  done
}

films_run() {
  sim_setup sim-app/LastFM.app
  ZIP=film-shots-$1.zip
  date
  # A commit tagged [fresh films] films only how Start comes up to date (12-25).
  if [ "$FRESH" = true ]; then films_fresh $1; date; films_after $1; return; fi
  case $1 in
    upright) films_upright;;
    folded) films_folded;;
    open) films_open;;
  esac
  # A commit tagged [and fresh] films that too, after the posture's own.
  if [ "$FRESH_TOO" = true ]; then date; films_fresh $1; fi
  date
  films_after $1
}

# How Start comes up to date (an old Start must not look current while no answer
# comes). The first line to Last.fm dead (-mockHangFirst): dots a second after opening, the second try's answer
# two and a half seconds after ("fresh answered ... try=2" in the launch log), then left and come back to. No line at all
# (-mockHangAll): dots, then "as of" where now playing stands from eight seconds, and no words of blame before twenty-five.
# And as it is on a good line.
films_fresh() {
  local d s
  case $1 in upright) upright; d=3; s=-portrait;; folded) folded; d=1; s=;; open) flat; d=3; s=-open;; esac
  films_warm $d
  STEPS="shot:1 shot:1 shot:1 shot:1 shot:2 shot:4 away:1 comeback:3 shot:2" film fresh-hang$s $d 24 -hub home -mockHangFirst YES
  STEPS="shot:1 shot:2 shot:3 shot:3 shot:3 shot:4 shot:10" film fresh-hang-all$s $d 36 -hub home -mockHangAll YES
  STEPS="shot:1 shot:1 shot:2 away:1 comeback:3 shot:1 shot:2" film fresh-normal$s $d 18 -hub home
}

# The history read in full and Discover's first list, before anything is filmed.
films_warm() {
  shot films-ready $1 40 -tab 0
  shot films-ready-discover $1 20 -tab 3
}

# A pin made from nothing and kept through the app closing (run 185 #9), read from the film's launch log, which both
# launches write to: Start said it had nothing pinned, a tile was pinned, and Start opened again with it. One line in
# films-POSTURE.txt, proven or not.
pin_proof() {
  stopped && return 0
  local f=dist/launch-$1.txt first last made
  first=$(grep -m1 ' start: ' "$f" 2>/dev/null); last=$(grep ' start: ' "$f" 2>/dev/null | tail -1); made=$(grep -m1 ' tile pinned ' "$f" 2>/dev/null)
  if [ "$(grep -c ' start: ' "$f" 2>/dev/null)" -ge 2 ] && echo "$first" | grep -q 'nothing pinned' && [ -n "$made" ] && echo "$last" | grep -q ', pinned '; then
    echo "PIN PROVEN $1: ${first#* s } | ${made#* s } | reopened, ${last#* s }" >> dist/lands.txt
  else
    echo "PIN NOT PROVEN $1: first [${first#* s }] made [${made#* s }] reopened [${last#* s }]" >> dist/lands.txt; echo "::warning::PIN NOT PROVEN $1"
  fi
}

# Open upright, the posture he holds: judged first.
films_upright() {
  upright
  films_warm 3
  # Opened as he opens it (A1, #32): first with nothing kept (the entrance), then again after it has been in the back, on the
  # picture of home as last seen; and the first 25 s of it untouched, so everything the launch still does shows in the frame
  # times (#42). Before any other film, on a simulator that has just been warmed.
  STEPS="shot:1 shot:2 shot:6 away:1 relaunch:3 shot:1 shot:1 shot:3 shot:10 shot:10" film launch-home-portrait 3 44 -hub home
  # The first tap (#35, #25, #26, #34, #33): continuum as WinJS plays it (A12, A13): the artist's name tips, grows and sinks
  # out of its row in 152 ms while the page grows to 1.1 and goes (120 ms); in the frame it is gone the title is 225 px (of
  # 480) below its place, tipped, and comes up in 350 ms; the page grows from half its size. Read at 0.017 s steps from the
  # log's "turn page out at tap"; "turn page page in at" says whether the page came with its title. Back by a slow drag.
  STEPS="aim=row1,0.4,0.75:7 shot:1 shot:2 edgeslow:1 shot:1 shot:3" film tap-artist-portrait 3 20 -tab 1 -kind 0
  # First and second visit in one launch: row 1's artist, Back by the bar's button, row 2's artist.
  STEPS="aim=row1,0.4,0.75:7 shot:2 tap=0.06,0.04:2 shot:1 aim=row2,0.4,0.8:3 shot:2" film tap-twice-portrait 3 24 -tab 1 -kind 0
  STEPS="aim=row1,0.4,0.75:7 shot:2 tap=0.06,0.04:2 shot:2" film tap-album-portrait 3 16 -tab 1 -kind 1
  # A row with no picture on it, opened and left: its page's plain place comes with its name.
  STEPS="aim=row1,0.4,0.75:7 shot:2 tap=0.06,0.04:2 shot:2" film tap-bare-portrait 3 16 -tab 1 -kind 1 -mockNoArt YES
  # Friends' listening as recommendations (#109): Discover turned back to "friends", down the page, a row's Apple Music.
  Y=0.6 STEPS="shot:8 sideback:1 shot:3 slow:1 shot:2 fling:1 shot:2 flingback:2 aim=apple1,0.9,0.4:2 shot:4 comeback:2 shot:1 shot:3" film friends-walk-portrait 3 38 -hub discover
  # The heart (#69, the 12-22 audit): loved and unloved quickly, then a send that fails: put back with its note.
  STEPS="aim=heart,0.55,0.35:6 aim=heart,0.55,0.35:1 aim=heart,0.55,0.35:1 shot:1 shot:3" film love-portrait 3 18 -tab 0 -pose track
  STEPS="aim=heart,0.55,0.35:6 shot:1 shot:1 shot:3" film love-fails-portrait 3 16 -tab 0 -pose track -mockLoveFail YES
  # The page's title tapped after a scroll: back to the top (#48).
  STEPS="fling:7 fling:1 shot:2 tap=0.3,0.085:2 shot:2" film top-tap-portrait 3 18 -tab 1
  # A pushed hub scrolled down, Back, the same page again: it must stand at its top. Then a section scrolled down and its title,
  # the small capitals above it and the current pivot's name tapped in turn: each glides it to the top (12-27, no film judged yet).
  STEPS="aim=row1,0.4,0.75:7 shot:2 slow:2 slow:1 shot:2 tap=0.06,0.04:2 shot:2 aim=row1,0.4,0.75:3 shot:2 shot:3" film hub-reopen-portrait 3 30 -tab 1 -kind 0
  STEPS="fling:7 fling:1 shot:2 tap=0.42,0.122:2 shot:3 fling:1 fling:1 shot:2 tap=0.3,0.085:2 shot:3" film title-to-top-portrait 3 28 -tab 1
  # A tag added and taken off (#69).
  STEPS="shot:7 aim=tag1,0.2,0.4:1 shot:2 aim=tag1,0.2,0.4:1 shot:2" film tag-portrait 3 16 -tab 0 -pose tags
  # Typing with the phone open upright (run 185, findings 8c and 12; no film in any posture had shown a word typed). The
  # app puts the letters in through the field's own insertText (-typeDemo, LFMFilmType.swift) once a field has the keyboard;
  # hitches.txt says "type demo: typed N of M letters, field kept and holds ..." or "FIELD LOST". Search: the row tapped,
  # the page and its keyboard, "glass" a letter at a time with results under it, the first thing found opened, Back to the
  # results as left. Then a new tag typed and added, and a question typed into the ask box at the foot of his page.
  films_typing_ready
  STEPS="aim=lib-search,0.3,0.19:7 shot:4 shot:5 aim=find1,0.4,0.4:1 shot:3 tap=0.06,0.04:2 shot:1 shot:3" film_typed type-search-portrait 3 34 -tab 2 -typeDemo glass
  STEPS="aim=tag-field,0.35,0.3:7 shot:4 shot:6 aim=tag-add,0.9,0.3:1 shot:1 shot:3" film_typed type-tag-portrait 3 30 -tab 0 -pose tags -typeDemo "night drive"
  STEPS="aim=ask-field,0.4,0.6:9 shot:4 shot:6 shot:3" film_typed type-ask-portrait 3 30 -tab 0 -panel 0 -pose ask -typeDemo "my top song"
  # An artist he has never played, opened from Discover's first "for you" row (run 185, second review 14: it opened on "yours" with
  # nothing under it): the page leads with Last.fm's songs, and nothing on it moves after it lands.
  STEPS="aim=rec1,0.3,0.3:8 shot:1 shot:2 shot:3 tap=0.06,0.04:2 shot:2" film new-artist-portrait 3 22 -hub discover
  # Last.fm gone (12-23 ship bar A9): Discover's pages from the phone's own copy, each saying so; a pull that brings nothing and
  # a love that can't be sent, each with its note.
  Y=0.6 STEPS="shot:12 fling:1 shot:2 flingback:1 side:2 shot:2 sideback:2 sideback:2 shot:3 pulllong:2 shot:2 shot:4" film down-walk-portrait 3 40 -hub discover -mockDown YES
  STEPS="aim=heart,0.55,0.35:8 shot:1 shot:1 shot:3" film down-love-portrait 3 18 -tab 0 -pose track -mockDown YES
  # The date picker used upright (#61): a month, a day, then done.
  STEPS="shot:6 tap=0.5,0.72:1 shot:2 aim=date-done,0.12,0.88:1 shot:3" film date-pick-portrait 3 18 -tab 0 -pose date
  Y=0.6 STEPS="side:6 shot:2 side:2 shot:2 sideback:2 sideback:2 shot:2" film pivot-charts-portrait 3 18 -tab 1
  # The all-time chart kept across launches (KeptCharts): counted once and kept, the app ended while the mock goes on playing
  # (a song every 4 s, so the plays kept have changed), then opened again: the kept chart is there with the page, and the
  # count behind it takes its place as a cut, no bare header and no blink. launch-charts-kept-portrait.txt says which it was:
  # "chart all … kept shown", then "counted again" (or "kept is current" if nothing had changed).
  STEPS="shot:8 relaunch:2 shot:1 shot:1 shot:2 shot:4" film charts-kept-portrait 3 24 -tab 1 -period 6 -mockAdvance 4
  Y=0.6 STEPS="side:6 shot:2 side:2 shot:2 sideback:2 shot:2" film pivot-now-portrait 3 18 -hub nowPlaying
  STEPS="slow:6 shot:2 fling:2 shot:2 fling:2 shot:2 fling:2 shot:2 flingback:2" film scroll-charts-portrait 3 26 -tab 1
  films_charts_choose -portrait 3 0.193 0.075 0.235 0.39 0.117 0.42
  films_charts_rows -portrait 3 0.193 0.075 0.235 0.39
  films_share -portrait 3 0.5,0.04
  films_charts_opens upright
  # Rows upright (LFMParts.swift): Discover flung down the moment it is up and back, then a place far down kept over a
  # row opened and Back by the bar's button. (Charts' own flings are scroll-charts-portrait, above.)
  STEPS="ready=hub-discover:1 fling:0 fling:1 shot:1 flingback:1 flingback:1 shot:2" film rows-flick-portrait 3 18 -hub discover
  STEPS="ready=hub-discover:1 fling:1 fling:1 shot:2 tap=0.4,0.5:1 shot:3 tap=0.06,0.04:1 shot:1 shot:2" film rows-back-portrait 3 24 -hub discover
  # A row pressed and let go (#37, #35): the tilt, then continuum (the name drops, the title rises, the page grows on a still
  # ground, its figures fading in). Then Back by the bar's button (#39), continuum's way back: the page shrinks to half in
  # 167 ms, the list comes from 1.25 in 200 ms with the row's name coming down to its place in 250; one name at every
  # moment. The log says "continuum back" and "its row's name coming back".
  STEPS="aimpress=row1,0.4,0.75:7 shot:3 tap=0.06,0.04:1 shot:1 shot:2" film press-artist-portrait 3 18 -tab 1 -kind 0
  # A pivot's name tapped (#44): the names in 250 ms, the page in 350.
  STEPS="shot:6 tap=0.42,0.122:1 shot:2 tap=0.42,0.122:1 shot:2" film pivot-name-portrait 3 16 -tab 2
  # A list pulled past its foot and its top (#43).
  STEPS="slow:6 fling:1 fling:1 fling:1 fling:1 fling:1 fling:1 fling:1 push:2 shot:2" film list-end-portrait 3 24 -tab 1
  # The ring, and a minute of Start's tiles turning (#110, #28): a still every 5 s.
  Y=0.6 EXPECT="1 1 1 1 -1 -1" STEPS="side:6 side:2 side:2 shot:1 side:2 shot:2 sideback:2 shot:2 sideback:2 shot:2" film home-wrap-portrait 3 24 -hub home
  STEPS="shot:6 shot:5 shot:5 shot:5 shot:5 shot:5 shot:5 shot:5 shot:5 shot:5 shot:5 shot:5" film home-tiles-portrait 3 64 -hub home -startReset YES
  # The now playing tile turning once to each new song (12-24), then its medium size turning to its words and back.
  STEPS="shot:6 shot:5 shot:5 shot:5 shot:5 shot:5 shot:5 shot:5" film now-tile-portrait 3 44 -hub home -mockAdvance 9
  STEPS="shot:6 shot:5 shot:5 shot:5 shot:5 shot:5 shot:5" film now-tile-medium-portrait 3 38 -hub home -nowSize medium
  STEPS="shot:6 aim=tile-now,0.45,0.5:2 shot:3 tap=0.06,0.04:2 shot:2 aim=tile-friends,0.5,0.7:2 shot:3 tap=0.06,0.04:2 shot:2 aim=tile-week,0.8,0.7:2 shot:3 tap=0.06,0.04:2 shot:3" film walk-start-portrait 3 44 -hub home
  # Every tile turned to its words, for its stills: what each back stands on, and whether it reads there.
  STEPS="shot:6 shot:2" film home-backs-portrait 3 10 -hub home -tileBacks YES -nowSize medium -tilesStill YES
  STEPS="shot:4 edgeslow:4 shot:1 shot:3" film edge-back-portrait 3 16 -hub charts
  # From Start, so that there is a page under the one dragged: as it is, then with that page left in the window, unseen (UnderPage).
  STEPS="aim=tile-charts,0.8,0.5:7 shot:3 edgeslow:3 shot:1 shot:3" film edge-back-start-portrait 3 24 -hub home
  STEPS="aim=tile-charts,0.8,0.5:7 shot:3 edgeslow:3 shot:1 shot:3" film edge-back-keep-portrait 3 24 -hub home -keepUnder YES
  STEPS="aim=row1,0.4,0.75:7 shot:3 edge:1 shot:1 shot:3" film back-swipe-slow-portrait 3 20 -tab 1 -kind 0
  films_first_tap -portrait 3 0.13,0.645
  films_rolled -portrait 3 0.06,0.04
  films_record -portrait 3
  STEPS="shot:3 shot:2 shot:4" film collage-pick-portrait 3 14 -tab 1 -kind 0 -pose collage -pickerDemo YES
  # Dates he chooses (run 198: after the chart the script pressed Back, which left Charts for Home, and tapped a tile there):
  # "from" opened, a day chosen, done; the chart of those days; "any time" again from Charts, and their report.
  STEPS="shot:7 aim=range-from,0.5,0.76:1 shot:2 tap=0.5,0.72:1 aim=date-done,0.12,0.88:2 shot:2 aim=range-chart,0.10,0.90:1 shot:3 shot:2 aim=any-time,0.7,0.198:1 shot:2 aim=range-report,0.27,0.90:1 shot:3 shot:3" film range-custom-portrait 3 34 -tab 1 -pose weeks
  # Charts' "report": the 12 months he stands on, as a report, and Back to them (12-23). Then an album's song opened from now
  # playing's own album page, its name flying as on the album's page.
  STEPS="shot:7 aimpress=chart-report,0.88,0.19:1 shot:1 shot:3 slow:1 shot:2 tap=0.06,0.04:2 shot:2" film chart-report-portrait 3 26 -tab 1 -period 5
  # The loved shelf keeps up with the heart: its first song unloved from its hold menu leaves it, the count one less.
  STEPS="shot:7 aimhold=loved1,0.4,0.3:1 shot:1 aim=menu-love,0.3,0.4:1 shot:1 shot:2" film loved-shelf-portrait 3 16 -tab 2 -shelf 3
  STEPS="shot:7 slow:1 shot:2 aimpress=now-song2,0.3,0.6:1 shot:1 shot:2 tap=0.06,0.04:2 shot:2" film now-album-song-portrait 3 22 -hub nowPlaying -panel 3
  # Start's edit state upright: a tile held, dragged, made another size, done (#62).
  # The tile taken by its name; it and the others are where the app says they are after each step.
  STEPS="shot:6 aimhold=tile-week,0.8,0.72:1 shot:2 aimmove=tile-week,tile-profile:1 shot:1 shot:2 aim=badge-size,0.9,0.6:1 shot:2 aim=badge-size,0.9,0.6:1 shot:2 tap=0.02,0.62:2 shot:3" film start-edit-portrait 3 32 -hub home -startReset YES
  # Pinned from "on repeat" by its hold menu: home lands on Start at the new tile; the app closed and opened again, it is still
  # there (#58). Then from a page: the line at the top, and Start at the tile on the way back.
  Y=0.6 STEPS="shot:5 sideback:2 aimhold=repeat1,0.27,0.5:2 shot:1 aim=menu-pin,0.3,0.3:1 shot:1 shot:2 relaunch:2 shot:6 fling:1 fling:1 fling:1 shot:2" film pin-portrait 3 34 -hub home
  STEPS="aimhold=row1,0.4,0.75:7 shot:1 aim=menu-pin,0.3,0.3:1 shot:1 shot:1 tap=0.06,0.04:3 shot:2 shot:2" film pin-page-portrait 3 24 -tab 1 -kind 0
  # A pin made from nothing (run 185 #9): Start as first seen, down to its foot with no such tile on it; the first of "on
  # repeat" held and pinned; home back on Start with the new tile at its foot; the app closed and opened (without the reset),
  # Start down to its foot again, the tile still there. pin_proof reads the same from the launch log.
  Y=0.6 STEPS="shot:5 fling:1 fling:1 fling:1 fling:1 shot:2 sideback:2 aimhold=repeat1,0.27,0.5:2 shot:1 aim=menu-pin,0.3,0.3:1 shot:1 shot:2 shot:2 reopen:1 shot:6 fling:1 fling:1 fling:1 fling:1 shot:2" film pin-made-portrait 3 46 -hub home -startReset YES
  pin_proof pin-made-portrait
  # Start's lower rows, at rest after each scroll (#63, #65); the panorama under a slow finger, its layers' rates (#13, #111).
  STEPS="shot:6 slow:1 shot:2 shot:4 slow:1 shot:2 shot:4" film start-down-portrait 3 26 -hub home
  Y=0.6 STEPS="sideslow:6 shot:2 sideslow:2 shot:2 sideshort:2 shot:2" film home-pan-portrait 3 20 -hub home
  # Reduce Motion (#31), upright: a page opened and Back, and Start at rest: one fade each, every tile still.
  xcrun simctl spawn "$DEVICE" defaults write com.apple.Accessibility ReduceMotionEnabled -bool true
  STEPS="aimpress=row1,0.4,0.75:7 shot:1 shot:2 tap=0.06,0.04:1 shot:2" film reduce-tap-portrait 3 16 -tab 1 -kind 0
  STEPS="shot:6 shot:6 shot:6" film reduce-tiles-portrait 3 22 -hub home
  xcrun simctl spawn "$DEVICE" defaults write com.apple.Accessibility ReduceMotionEnabled -bool false
  # Postures changed live, the inner display filmed (#40, #41).
  STEPS="slow:6 shot:2 landscape:6 shot:2 partial:6 shot:2 open:6 shot:2 portrait:6 shot:2" film posture-inner 3 44 -tab 1
  upright
  STEPS="shot:4 landscape:6 shot:2 partial:6 shot:2 open:6 shot:2 portrait:6 shot:2" film posture-home-inner 3 44 -hub home
  upright
  # The turn each way on a song's page.
  STEPS="landscape:8 shot:2 portrait:6 shot:2" film posture-song-inner 3 26 -tab 0 -pose track
  upright
  # Folded shut and opened again on a page scrolled down (A6, #41: the same page and row after; #40: how long each takes).
  # The outer display is filmed by posture-fold-page in films_folded; this one is the inner.
  STEPS="aim=row1,0.4,0.75:7 shot:2 slow:2 shot:2 closed:2 open:7 shot:1 shot:2 portrait:5 shot:3" film posture-unfold-page 3 40 -tab 1 -kind 0
  upright
  STEPS="shot:4 closed:6 shot:2 open:8 shot:2 portrait:6 shot:3" film posture-unfold-home 3 36 -hub home
  # Every change between the three postures, on Charts, Start and now playing: turned, turned back, shut and opened upright, turned, shut
  # and opened again on its side, turned back. (The outer display's side of it is posture-shut in films_folded.)
  for p in "charts -tab 1" "home -hub home" "now -tab 0 -panel 1"; do
    upright
    STEPS="shot:7 landscape:6 shot:2 portrait:6 shot:2 closed:5 open:7 shot:2 landscape:6 shot:2 closed:5 open:7 shot:2 portrait:6 shot:2" film posture-all-${p%% *} 3 66 ${p#* }
  done
  # Now playing with a song on (thing 3, #70): down the page past the figures, the drifting name and the mix, and back.
  STEPS="shot:7 slow:1 shot:2 fling:1 shot:2 flingback:2 shot:2" film now-scroll-portrait 3 20 -tab 0 -panel 1 -mockHere YES
  # "send now" (#114): it goes, the list empties and "latest" says scrobbled; then one that fails, with its note.
  STEPS="shot:5 aim=send-now,0.11,0.63:1 shot:1 shot:2 shot:2" film send-now-portrait 3 14 -hub scrobbling -scrobbleState connected -mockQueue YES
  STEPS="shot:5 aim=send-now,0.11,0.63:1 shot:1 shot:2 shot:5" film send-fails-portrait 3 18 -hub scrobbling -scrobbleState connected -mockQueue YES -mockSendFail YES
  # The range picker by a preset (#61): "the past 3 days", charted.
  STEPS="shot:6 aim=preset-3-days,0.3,0.34:1 shot:1 shot:3" film range-preset-portrait 3 16 -tab 1 -pose weeks
  # "any time" by a finger, the first time, once the charts have stood a while.
  STEPS="shot:16 aim=any-time,0.7,0.198:1 shot:2 shot:2" film any-first-portrait 3 26 -tab 1
  # The small capitals on Back's row as a pushed page's scroll starts (run 185 follow-up): they fade out over the
  # scroll's first points, never cut off whole in one frame, and are whole again when the page is back at its top.
  STEPS="shot:7 slow:1 shot:2 flingback:2 shot:2" film caps-scroll-portrait 3 18 -tab 0 -pose artist
  # A song's "about": all of Last.fm's words there as the page arrives, nothing to press for the rest (12-23: "why would i
  # press more song details in a song tile i click"); the page scrolled over them.
  STEPS="shot:10 slow:1 shot:1 shot:2 slow:1 shot:1 shot:2" film more-portrait 3 20 -tab 0 -pose track -poseAt about
  # "show all" under what search found (the keyboard put away by a pull first, so the button is clear of it), then the rows.
  STEPS="aim=lib-search,0.3,0.19:7 shot:4 pull:5 shot:2 aim=find-all,0.5,0.55:1 shot:1 shot:2 slow:1 shot:2" film_typed show-all-portrait 3 28 -tab 2 -typeDemo glass
  # "show all" under his eras, on the story.
  STEPS="shot:9 aim=eras-all,0.5,0.8:1 shot:1 shot:2 slow:1 shot:2" film eras-all-portrait 3 18 -tab 0 -panel 3 -poseAt eras
  # An album played through, in history: opened to its songs and closed.
  # "all plays" past its first two hundred, from the phone's own history: the list runs on, no dots and no end.
  STEPS="shot:6 fling:1 fling:1 fling:1 fling:1 fling:1 fling:1 fling:1 fling:1 fling:1 fling:1 fling:1 fling:1 shot:2 fling:1 shot:2" film history-more-portrait 3 30 -hub history -panel 1
  STEPS="shot:6 aim=run1,0.5,0.16:1 shot:1 shot:2 aim=run1,0.5,0.16:1 shot:1 shot:2" film run-open-portrait 3 16 -hub history -panel 1
  # A page left waiting (a biography whose answer is held 25 s), the app left and come back to: its dots run again, and the
  # words fade in when they come.
  STEPS="shot:6 shot:2 away:1 comeback:3 shot:1 shot:2 shot:3 shot:8 away:1 comeback:3 shot:2 away:2 comeback:3 shot:3" film dots-return-portrait 3 30 -tab 0 -pose bio -mockHold artist.getinfo
  # The scrobbler's switch thrown off and on again (D3: 0.05 s, all but a cut). Last: the switch is a setting that is kept.
  STEPS="shot:5 aim=toggle,0.5,0.25:1 shot:1 shot:1 aim=toggle,0.5,0.25:1 shot:1 shot:2" film switch-portrait 3 14 -hub scrobbling -panel 1 -scrobbleState connected
  # The same switch taken by its thumb (D3: "it follows the finger while dragged"): from on, the thumb dragged to the off end
  # and let go there (off), dragged back (on); the pivot's page holds still under the finger both times. After the tap film,
  # for the same reason: it ends on, as it began.
  STEPS="shot:5 aimmove=toggle-on,toggle-off:1 shot:1 shot:2 aimmove=toggle-off,toggle-on:1 shot:1 shot:2" film switch-drag-portrait 3 16 -hub scrobbling -panel 1 -scrobbleState connected
}

# The keyboard's first-use card ("Speed up your typing by sliding your finger across the letters", seen over the keys in run
# 185's folded search-push) marked as seen before a typing film, in each place a simulator has kept that mark.
films_typing_ready() {
  local d k
  for d in com.apple.keyboard.preferences com.apple.Preferences com.apple.keyboard.ContinuousPath; do
    for k in DidShowContinuousPathIntroduction DidShowGestureKeyboardIntroduction; do
      xcrun simctl spawn "$DEVICE" defaults write $d $k -bool true > /dev/null 2>&1 || true
    done
  done
}

# A typing film, then what the app said of it, into lands.txt beside the taps: the letters it put in and what the field
# held at the end, or that the field was lost under the keyboard (an error: that is the fault the film is for).
film_typed() {
  film "$@" || { stopped && return 1; }
  local said; said=$(grep -hE "type demo: (typed|FIELD LOST|no field)" dist/hitches-$1.txt 2>/dev/null | tail -1)
  case "$said" in
    *"field kept"*) echo "TYPED $1: ${said#*type demo: }" >> dist/lands.txt;;
    *) echo "::error::TYPING FILM $1: ${said:-the app said nothing of the typing}"; echo "TYPED WRONG $1: ${said:-nothing said}" >> dist/lands.txt;;
  esac
  # The ask's row over the keyboard, as the app measured it (AboveKeyboard): said for every keyboard, whole or not.
  case "$1" in type-ask*)
    said=$(grep -hoE "ask row .*" dist/hitches-$1.txt 2>/dev/null | tail -1)
    case "$said" in *"whole above the keyboard"*) echo "ASK $1: $said" >> dist/lands.txt;;
      *) echo "::error::ASK BOX $1: ${said:-the app said nothing of it}"; echo "ASK WRONG $1: ${said:-nothing said}" >> dist/lands.txt;; esac;;
  esac
}

# Folded, Windows Phone 7 and 8.
films_folded() {
  folded
  STEPS="shot:6 shot:8 shot:8" film sync 1 34 -tab 0 -fresh YES -mockSyncSlow YES -pose sync
  films_warm 1
  STEPS="aim=row1,0.4,0.75:7 shot:1 shot:2 tap=0.895,0.29:1 shot:1 shot:2" film tap-artist 1 18 -tab 1 -kind 0
  STEPS="aim=row1,0.4,0.75:7 shot:1 shot:2 tap=0.895,0.29:1 shot:1 shot:2" film tap-album 1 18 -tab 1 -kind 1
  STEPS="aim=row1,0.4,0.75:7 shot:2 tap=0.895,0.29:2 shot:1 aim=row2,0.4,0.8:3 shot:2" film tap-twice 1 24 -tab 1 -kind 0
  STEPS="aim=row1,0.4,0.75:7 shot:2 tap=0.895,0.29:2 shot:2" film tap-bare 1 16 -tab 1 -kind 1 -mockNoArt YES
  STEPS="shot:4 edgeslow:4 shot:1 shot:3" film edge-back 1 16 -hub charts
  STEPS="slow:7 shot:1 fling:1 fling:1 shot:2 flingback:1 shot:2" film rows-flick 1 18 -tab 1
  STEPS="shot:7 aimpress=chart-report,0.5,0.29:1 shot:1 shot:3 slow:1 shot:2 tap=0.895,0.29:2 shot:2" film chart-report 1 26 -tab 1 -period 5
  STEPS="shot:7 slow:1 shot:2 aimpress=now-song2,0.3,0.6:1 shot:1 shot:2 tap=0.895,0.29:2 shot:2" film now-album-song 1 22 -hub nowPlaying -panel 3
  STEPS="shot:4 aim=tile-profile,0.25,0.70:2 shot:1 shot:2 tap=0.895,0.29:2 shot:1 shot:2" film home-tap 1 18 -hub home
  # A tile pressed near its corner and held a third of a second: it tips toward the finger from the frame after the touch
  # (WP7's tilt; at its middle, as home-tap presses it, a tile only sinks), and its hub then opens.
  STEPS="shot:4 aimpress=tile-profile-corner,0.1,0.72:2 shot:1 shot:2" film press-tile 1 12 -hub home
  STEPS="aim=row1,0.4,0.75:7 shot:3 edge:1 shot:1 shot:3" film back-swipe-slow 1 20 -tab 1 -kind 0
  STEPS="aimpress=row1,0.4,0.75:7 shot:3" film press-artist 1 13 -tab 1 -kind 0
  STEPS="shot:6 tap=0.55,0.11:1 shot:2" film pivot-name 1 12 -tab 1
  STEPS="shot:4 landscape:6 shot:2 portrait:6 shot:2" film posture-home 1 24 -hub home
  STEPS="landscape:6 shot:2 portrait:6 shot:2" film posture-now 1 22 -tab 0 -panel 1
  STEPS="landscape:8 shot:2 portrait:6 shot:2" film posture-artist 1 24 -tab 0 -pose artist
  # Opened and shut on a page scrolled down, the outer display filmed (A6, #40, #41).
  STEPS="aim=row1,0.4,0.75:7 shot:2 slow:2 shot:2 open:2 closed:8 shot:1 shot:2 shot:3" film posture-fold-page 1 34 -tab 1 -kind 0
  for p in "charts -tab 1" "home -hub home" "now -tab 0 -panel 1"; do
    folded
    STEPS="shot:7 open:5 closed:7 shot:2 landscape:4 open:5 closed:7 shot:2 portrait:5 shot:2" film posture-shut-${p%% *} 1 48 ${p#* }
  done
  folded
  folded
  STEPS="shot:6 shot:5 shot:5 shot:5 shot:5 shot:5 shot:5 shot:5 shot:5 shot:5 shot:5 shot:5" film home-tiles 1 64 -hub home -startReset YES
  Y=0.6 STEPS="shot:8 sideback:1 shot:3 slow:1 shot:2 fling:1 shot:2 aim=apple1,0.8,0.4:2 shot:4 comeback:2 shot:1 shot:3" film friends-walk 1 36 -hub discover
  STEPS="aim=heart,0.5,0.4:6 aim=heart,0.5,0.4:1 aim=heart,0.5,0.4:1 shot:1 shot:3" film love 1 18 -tab 0 -pose track
  STEPS="aim=heart,0.5,0.4:6 shot:1 shot:1 shot:3" film love-fails 1 16 -tab 0 -pose track -mockLoveFail YES
  STEPS="fling:7 fling:1 shot:2 tap=0.3,0.085:2 shot:2" film top-tap 1 18 -tab 1
  # A pushed hub scrolled down, Back, the same page again: it must stand at its top. Then a section scrolled down and its title,
  # the small capitals above it and the current pivot's name tapped in turn: each glides it to the top (12-27, no film judged yet).
  STEPS="aim=row1,0.4,0.75:7 shot:2 slow:2 slow:1 shot:2 tap=0.895,0.29:2 shot:2 aim=row1,0.4,0.75:3 shot:2 shot:3" film hub-reopen 1 30 -tab 1 -kind 0
  STEPS="fling:7 fling:1 shot:2 tap=0.55,0.11:2 shot:3 fling:1 fling:1 shot:2 tap=0.3,0.085:2 shot:3" film title-to-top 1 28 -tab 1
  STEPS="sideslow:6 shot:2 side:2 shot:2 side:2 shot:2 side:2 shot:2 sideback:2 shot:1 sideback:2 sideback:2 shot:2" film pan-start 1 28 -tab 0
  Y=0.6 EXPECT="1 1 1 1 -1 -1" STEPS="side:6 side:2 side:2 shot:1 side:2 shot:2 sideback:2 shot:2 sideback:2 shot:2" film home-wrap 1 24 -hub home
  X=0.4 Y=0.6 STEPS="side:6 shot:1 fling:2 shot:1 sideback:2 shot:2 tap=0.88,0.55:2 shot:2" film home-peek 1 22 -hub home
  Y=0.6 STEPS="side:6 shot:2 side:2 shot:2 side:2 shot:2 sideback:2 shot:1 sideback:2 sideback:2 shot:2" film pivot-charts 1 26 -tab 1
  Y=0.6 STEPS="side:6 shot:2 side:2 shot:2 side:2 shot:2 sideback:2 sideback:2 sideback:2 shot:2" film pivot-library 1 24 -tab 2
  Y=0.6 STEPS="side:6 shot:2 side:2 shot:2 side:2 shot:2 sideback:2 sideback:2 sideback:2 shot:2" film pivot-now 1 26 -hub nowPlaying
  Y=0.6 STEPS="side:6 shot:2 side:2 shot:2 side:2 shot:2 sideback:2 shot:2" film pivot-wrap 1 22 -hub profile
  Y=0.6 STEPS="side2:6 shot:2 side2:2 shot:2 sideback2:2 shot:2 sideback2:2 shot:2" film pivot-quick 1 24 -tab 1
  # Its first swipe only takes the pivot to its second page, for the drag from the edge that follows: a wide one (see `side`), begun clear of the strip on the right.
  SX2=0.04 Y=0.6 STEPS="side:6 shot:2 edgeslow:2 shot:1 shot:3" film edge-back-pivot 1 18 -hub discover
  STEPS="tap=0.15,0.19:6 shot:2 shot:3 edgeslow:3 shot:2" film search-push 1 20 -tab 2
  # Typed, folded (run 185, 8c): "glass" into search with its results, the first opened, Back to the results; a new tag.
  films_typing_ready
  STEPS="aim=lib-search,0.15,0.19:7 shot:4 shot:5 aim=find1,0.4,0.45:1 shot:3 tap=0.895,0.29:2 shot:1 shot:3" film_typed type-search 1 34 -tab 2 -typeDemo glass
  STEPS="aim=tag-field,0.35,0.35:7 shot:4 shot:6 aim=tag-add,0.85,0.35:1 shot:1 shot:3" film_typed type-tag 1 30 -tab 0 -pose tags -typeDemo "night drive"
  # Folded the keyboard leaves the window wider than tall, which was read as the phone on its side and the page made again without
  # the box (run 198). The ask at the foot of his page; then search, typed in and swiped away slowly with the keys up, the
  # library under it on the shelf he left and in its place all the way across.
  STEPS="aim=ask-field,0.4,0.6:9 shot:4 shot:6 shot:3" film_typed type-ask 1 30 -tab 0 -panel 0 -pose ask -typeDemo "my top song"
  STEPS="aim=lib-search,0.15,0.19:7 shot:4 shot:5 edgeslow:1 shot:1 shot:3" film_typed search-away 1 28 -tab 2 -typeDemo glass
  STEPS="slow:10 shot:2 fling:2 shot:2 fling:2 shot:2 pull:2 flingback:2 flingback:2" film scroll-now 1 26 -tab 0 -panel 1
  STEPS="slow:6 shot:2 fling:2 shot:2 fling:2 shot:2 fling:2 shot:2 flingback:2 flingback:2 flingback:2" film scroll-you 1 30 -tab 0
  STEPS="slow:6 shot:2 fling:2 shot:2 fling:2 shot:2 fling:2 shot:2 fling:2 shot:2 flingback:2 flingback:2 flingback:2" film scroll-story 1 34 -tab 0 -panel 3
  STEPS="slow:6 shot:2 fling:2 shot:2 fling:2 shot:2 fling:2 shot:2 flingback:2 flingback:2" film scroll-charts 1 28 -tab 1
  films_charts_choose "" 1 0.21 0.12 0.36 0.56 0.11 0.66
  films_charts_rows "" 1 0.21 0.12 0.36 0.56
  films_recorder
  films_share "" 1 0.3,0.04
  films_charts_opens folded
  films_share_files
  STEPS="slow:7 shot:2 fling:2 shot:2 fling:2 shot:2 fling:2 shot:2 edge:2 shot:2" film artist-scroll 1 26 -tab 0 -pose artist
  STEPS="slow:6 fling:1 fling:1 fling:1 fling:1 fling:1 fling:1 shot:1 push:2 shot:2" film scroll-foot 1 24 -tab 1
  STEPS="shot:1 shot:2 shot:6 away:1 relaunch:3 shot:1 shot:1 shot:3 shot:10 shot:10" film launch-home 1 44 -hub home
  films_first_tap "" 1 0.7575,0.7425
  STEPS="shot:6 shot:2" film home-backs 1 10 -hub home -tileBacks YES -nowSize medium -tilesStill YES
  films_rolled "" 1 0.895,0.29
  films_record "" 1
  STEPS="shot:8 relaunch:2 shot:1 shot:2 shot:4" film launch-warm 1 30 -tab 0
  STEPS="shot:3 shot:2 shot:4" film collage-pick 1 14 -tab 1 -kind 0 -pose collage -pickerDemo YES
  # The library's order by the phone's own ListPicker (it was iOS's menu): opened, the second (by name) chosen, the list in it.
  STEPS="shot:7 tap=0.55,0.355:1 shot:2 tap=0.55,0.42:2 shot:3" film sort-pick 1 14 -tab 2
  STEPS="shot:6 aimhold=tile-today,0.7,0.8:1 shot:2 aim=badge-size,0.84,0.9:1 shot:2 aim=badge-size,0.84,0.9:1 shot:2 tap=0.02,0.62:2 shot:3" film start-edit 1 26 -hub home -startReset YES
  STEPS="shot:6 aimhold=tile-today,0.7,0.8:1 shot:2 aimmove=tile-today,tile-profile:1 shot:1 shot:2 tap=0.02,0.62:2 shot:3" film start-move 1 24 -hub home -startReset YES
  # Rearranged, left from a page, and opened again: never on a picture of the old arrangement (run 237: its tiles stood twice).
  STEPS="shot:8 aimhold=tile-today,0.7,0.8:1 shot:2 aim=badge-size,0.84,0.9:1 shot:1 tap=0.02,0.62:2 aim=tile-now,0.45,0.48:2 shot:2 away:1 relaunch:2 shot:1 shot:1 shot:1 shot:2 shot:3" film start-again 1 34 -hub home
  STEPS="shot:6 slow:1 shot:2 shot:4 slow:1 shot:2 shot:4" film start-down 1 26 -hub home
  Y=0.6 STEPS="shot:5 sideback:2 aimhold=repeat1,0.27,0.47:2 shot:1 aim=menu-pin,0.3,0.2:1 shot:1 shot:2 relaunch:2 shot:6 fling:1 fling:1 fling:1 fling:1 shot:2" film pin-cover 1 36 -hub home
  # A pin made from nothing, folded (run 185 #9; as pin-made-portrait).
  Y=0.6 STEPS="shot:5 fling:1 fling:1 fling:1 fling:1 fling:1 shot:2 sideback:2 aimhold=repeat1,0.27,0.47:2 shot:1 aim=menu-pin,0.3,0.2:1 shot:1 shot:2 shot:2 reopen:1 shot:6 fling:1 fling:1 fling:1 fling:1 fling:1 shot:2" film pin-made 1 48 -hub home -startReset YES
  pin_proof pin-made
  STEPS="shot:6 aim=tile-now,0.45,0.48:2 shot:3 tap=0.895,0.29:2 shot:2 aim=tile-profile,0.25,0.78:2 shot:3 tap=0.895,0.29:2 shot:2 aim=tile-today,0.66,0.78:2 shot:3 tap=0.895,0.29:2 shot:2 fling:2 shot:2 aim=tile-charts,0.25,0.7:2 shot:3 tap=0.895,0.29:2 shot:2 aim=tile-library,0.7,0.7:2 shot:3 tap=0.895,0.29:2 shot:3" film walk-start 1 70 -hub home
  STEPS="shot:6 hold=0.4,0.42:1 shot:1 shot:2 tap=0.2,0.577:2 shot:2 hold=0.4,0.42:1 shot:2 tap=0.5,0.12:1 shot:2 pulllong:2 shot:1 shot:1 shot:2" film hold-song 1 32 -hub history -panel 1 -mockSyncSlow YES
  STEPS="shot:6 hold=0.4,0.42:1 shot:1 shot:1 tap=0.2,0.765:2 shot:2 shot:2 tap=0.1,0.69:2 shot:1 tap=0.1,0.69:2 shot:2" film hold-tag 1 26 -hub history -panel 1
  STEPS="shot:7 tap=0.3,0.39:2 shot:2 shot:3" film any-days 1 18 -tab 1 -pose weeks
  Y=0.6 STEPS="shot:5 side:2 shot:1 hold=0.2,0.41:1 shot:1 shot:1 aim=menu-pin,0.3,0.56:2 shot:1 sideback:2 shot:3" film pin-word 1 24 -hub home
  # The date picker used (#61): a year, a month, a day, then its tick.
  STEPS="shot:6 fling:1 shot:2 tap=0.5,0.62:1 shot:2 shot:2" film date-pick 1 18 -tab 0 -pose date
  # Dates he chooses, folded (as range-custom-portrait): "from" and its page under the list of stretches, a day, done, the chart
  # of those days, "any time" again and their report.
  STEPS="shot:7 slow:1 aim=range-from,0.4,0.67:2 shot:2 tap=0.5,0.62:1 aim=date-done,0.2,0.92:2 shot:2 aim=range-chart,0.2,0.88:1 shot:3 shot:2 aim=any-time,0.25,0.33:1 slow:2 shot:2 aim=range-report,0.5,0.88:1 shot:3 shot:3" film range-custom 1 42 -tab 1 -pose weeks
  # The song on this phone: pause, then next (#70).
  STEPS="shot:6 aim=pause,0.45,0.8:1 shot:2 aim=pause,0.45,0.8:1 shot:2" film transport 1 16 -tab 0 -panel 1 -mockHere YES
  # Rows folded, its place far down kept over a fold (LFMParts.swift; no other film scrolls a list down before the fold):
  # Discover flung down twice, opened and closed again. The rows made at the kept place run as wide as they did before
  # it; only one that rests beside Back at the top of the page is short of the strip (ClearOfBox).
  STEPS="ready=hub-discover:1 fling:1 fling:1 shot:2 open:2 shot:2 closed:8 shot:2 flingback:1 flingback:2 shot:2" film rows-fold 1 36 -hub discover
  # Reduce Motion (#31): a page opened and Start at rest, everything faded or still.
  xcrun simctl spawn "$DEVICE" defaults write com.apple.Accessibility ReduceMotionEnabled -bool true
  STEPS="aim=row1,0.4,0.75:7 shot:1 shot:2 tap=0.895,0.29:1 shot:2" film reduce-tap 1 16 -tab 1 -kind 0
  STEPS="shot:6 shot:6 shot:6" film reduce-tiles 1 22 -hub home
  xcrun simctl spawn "$DEVICE" defaults write com.apple.Accessibility ReduceMotionEnabled -bool false
  STEPS="shot:5 aim=send-now,0.2,0.9:1 shot:1 shot:2 shot:2" film send-now 1 14 -hub scrobbling -scrobbleState connected -mockQueue YES
  STEPS="shot:5 aim=send-now,0.2,0.9:1 shot:1 shot:2 shot:5" film send-fails 1 18 -hub scrobbling -scrobbleState connected -mockQueue YES -mockSendFail YES
  # What opens in place, folded (as films_upright's): a song's "about", whole, scrolled over; an album played through in
  # history; a waiting page's dots after the app is left and come back to.
  STEPS="shot:10 slow:1 shot:1 shot:2 slow:1 shot:1 shot:2" film more 1 20 -tab 0 -pose track -poseAt about
  STEPS="shot:6 aim=run1,0.4,0.3:1 shot:1 shot:2 aim=run1,0.4,0.3:1 shot:1 shot:2" film run-open 1 16 -hub history -panel 1
  STEPS="shot:6 shot:2 away:1 comeback:3 shot:1 shot:2 shot:3 shot:8" film dots-return 1 30 -tab 0 -pose bio -mockHold artist.getinfo
  # The same open flat with now playing's sizes, one opened after another: the first leaves its picture, the second is not of it.
  flat
  shot home-now-wide-open 3 14 -hub home -nowSize wide
  STEPS="shot:3 shot:1 shot:1 shot:2 shot:3" film start-large-open 3 14 -hub home -nowSize large
  shot home-now-large-open 3 9 -hub home -nowSize large
}

# Open flat, Windows 8.1.
films_open() {
  flat
  films_warm 3
  # Opened as he opens it, open flat (run 185 O4: none of 26 launches here had a kept picture, one stood black 12 to 18 s):
  # first with whatever is kept, then again after it has been in the back, on the picture of the Windows 8 home as last
  # seen ("first frame: home as last seen" and "picture kept 951x669" in launch-launch-home-open.txt).
  STEPS="shot:1 shot:2 shot:6 away:1 relaunch:3 shot:1 shot:1 shot:3 shot:10" film launch-home-open 3 36 -hub home
  films_first_tap -open 3 0.5647,0.573
  STEPS="shot:6 shot:2" film home-backs-open 3 10 -hub home -tileBacks YES -nowSize medium -tilesStill YES
  films_rolled -open 3 0.948,0.22
  films_record -open 3
  # The now playing tile rising to each new song (12-24).
  STEPS="shot:6 shot:5 shot:5 shot:5 shot:5 shot:5 shot:5 shot:5" film now-tile-open 3 44 -hub home -mockAdvance 9 -nowSize wide
  # The same with every picture four seconds late: the first section changes once a song, picture, ground and words together.
  STEPS="shot:6 shot:5 shot:5 shot:5 shot:5" film now-tile-open-slow 3 30 -hub home -mockAdvance 9 -nowSize wide -mockSlowArt YES
  # The press, the hub's exit and the page's entrance (#33, #34, #37, #38).
  STEPS="aim=row1,0.72,0.62:7 shot:1 shot:2 edgeslow:1 shot:1 shot:3" film tap-artist-open 3 20 -tab 1 -kind 0
  STEPS="aim=row1,0.72,0.62:7 shot:2 tap=0.948,0.22:2 shot:2" film tap-album-open 3 16 -tab 1 -kind 1
  STEPS="aim=row1,0.72,0.62:7 shot:2 tap=0.948,0.22:2 shot:1 aim=row2,0.72,0.7:3 shot:2" film tap-twice-open 3 24 -tab 1 -kind 0
  STEPS="aim=row1,0.72,0.62:7 shot:2 tap=0.948,0.22:2 shot:2" film tap-bare-open 3 16 -tab 1 -kind 1 -mockNoArt YES
  # The press held long enough to be seen (#37), on a row and on a Start tile, and Back by the bar's button from each (#39).
  STEPS="aimpress=row1,0.72,0.62:7 shot:2 tap=0.948,0.22:2 shot:1 shot:2" film press-artist-open 3 18 -tab 1 -kind 0
  STEPS="shot:5 press=0.72,0.6:2 shot:2 tap=0.948,0.22:2 shot:1 shot:2" film press-tile-open 3 18 -hub home
  STEPS="shot:5 aim=tile-today,0.8,0.35:2 shot:1 shot:2 edgeslow:3 shot:1 shot:3" film home-open-back 3 24 -hub home
  Y=0.55 STEPS="shot:5 tap=0.2,0.5:2 shot:3 tap=0.948,0.22:2 shot:2 tap=0.73,0.33:2 shot:2 shot:3 tap=0.948,0.22:2 shot:2 tap=0.9,0.6:2 shot:3 tap=0.948,0.22:2 shot:3" film walk-hub-open 3 44 -hub home
  # W8.1's live tiles for a minute (#110, #28).
  Y=0.55 STEPS="shot:3 side:2 shot:5 shot:5 shot:5 shot:5 shot:5 shot:5 shot:5 shot:5 shot:5 shot:5 shot:5" film home-open-tiles 3 66 -hub home -startReset YES
  Y=0.6 STEPS="ready=hub-discover:3 shot:2 side:2 shot:2 side:2 shot:2 side:2 shot:2 shot:2" film friends-walk-open 3 26 -hub discover
  STEPS="aim=heart,0.28,0.24:6 aim=heart,0.28,0.24:1 aim=heart,0.28,0.24:1 shot:1 shot:3" film love-open 3 18 -tab 0 -pose track
  STEPS="aim=heart,0.28,0.24:6 shot:1 shot:1 shot:3" film love-fails-open 3 16 -tab 0 -pose track -mockLoveFail YES
  STEPS="shot:7 shot:2 tap=0.62,0.5:2 shot:1 shot:3" film semantic-zoom 3 18 -hub home -zoomOut YES
  STEPS="shot:7 shot:2 tap=0.70,0.45:2 shot:1 shot:3" film semantic-zoom-menu 3 18 -hub home -zoomOut YES
  # A pinch apart, which the hub zoomed in cannot follow (B12; CI's touch tool cannot pinch, so -zoomBounce makes the swell a
  # pinch makes): 4 s in the hub swells to 1.05 in 333 ms, holds, and goes back in 333 ms. The log says "zoom bounce".
  STEPS="shot:3 shot:1 shot:1 shot:2" film semantic-zoom-bounce 3 10 -hub home -zoomBounce YES
  Y=0.55 STEPS="shot:3 side:2 side:2 shot:1 side:2 side:2 shot:2 sideback:2 sideback:2 sideback:2 sideback:2 shot:1 flick:2 shot:2 sideshort:2 shot:3" film home-open-pan 3 40 -hub home
  Y=0.6 STEPS="ready=charts-list:1 shot:2 side:2 shot:2 side:2 shot:2 sideback:2 shot:2" film hub-charts-open 3 22 -hub charts
  Y=0.6 STEPS="ready=hub-profile:3 shot:2 side:2 shot:2 sideback:2 shot:2" film hub-profile-open 3 18 -hub profile
  # A long list makes its rows as they are needed (Rows, LFMParts.swift): the ones in sight and half a screen more with
  # the page, the rest a piece a turn at rest or ahead of the scroll. Discover open flat, its first section flung down the
  # moment the hub is up, twice, and back: no stretch of the section may ever be in sight without its rows, the scroll's bar
  # may not jump, and the log's "rows …: N made at once under a scroll" says where a fling outran the pieces. Then the
  # same with every list made whole (-rowsLater NO), for the two "moves at" lines and the frame times side by side. Then
  # his place far down a list kept: flung down twice, a row opened, Back, and the same rows stand where they stood.
  X=0.3 STEPS="ready=hub-discover:1 fling:0 fling:1 shot:1 flingback:1 flingback:1 shot:2 side:1 fling:1 shot:2" film rows-flick-open 3 24 -hub discover
  X=0.3 STEPS="ready=hub-discover:1 fling:0 fling:1 shot:1 flingback:1 flingback:1 shot:2 side:1 fling:1 shot:2" film rows-flick-off-open 3 24 -hub discover -rowsLater NO
  X=0.3 STEPS="ready=hub-discover:1 fling:1 fling:1 shot:2 tap=0.3,0.5:1 shot:3 tap=0.948,0.22:1 shot:1 shot:2" film rows-back-open 3 24 -hub discover
  # The same hub panned the moment it is up, then again: a section off to the side has the rows its screen shows from the
  # hub's first frame, so none may come into sight without them.
  Y=0.6 STEPS="ready=hub-discover:1 side:0 shot:1 side:1 shot:2 sideback:2 sideback:1 shot:2" film rows-pan-open 3 20 -hub discover
  STEPS="shot:4 edgeslow:4 shot:1 shot:3" film edge-back-open 3 16 -hub discover
  X=0.72 STEPS="slow:6 shot:2 fling:2 shot:2 fling:2 shot:2 flingback:2" film scroll-now-open 3 18 -tab 0
  X=0.72 STEPS="slow:7 shot:2 fling:2 shot:2 edge:2 shot:2" film artist-scroll-open 3 20 -tab 0 -pose artist
  STEPS="shot:4 aim=picker,0.13,0.89:2 shot:2 aim=picker-last,0.13,0.80:2 shot:3" film collage-pick-open 3 16 -tab 1 -kind 0 -pose collage
  # A late stretch on show (12 months), its drop-down opened: every stretch in the list whole, and the first one chosen.
  STEPS="ready=charts-list:4 aim=stretch,0.2,0.265:1 shot:2 aim=stretch-first,0.2,0.27:2 shot:3" film stretch-pick-open 3 16 -tab 1 -period 5 -kind 2
  # (As range-custom-portrait: a day chosen in the calendar, the chart, then the report by "any time" again.)
  STEPS="shot:7 aim=range-from,0.56,0.33:1 shot:2 aim=day-pick,0.66,0.30:1 shot:1 aim=date-done,0.16,0.38:1 shot:2 aim=range-chart,0.45,0.564:1 shot:3 shot:2 aim=any-time,0.337,0.268:1 shot:2 aim=range-report,0.56,0.564:1 shot:3 shot:3" film range-custom-open 3 34 -tab 1 -pose weeks
  STEPS="shot:7 aimpress=chart-report,0.39,0.332:1 shot:1 shot:3 shot:2 tap=0.948,0.22:2 shot:2" film chart-report-open 3 24 -tab 1 -period 5
  films_share -open 3 0.05,0.5
  films_charts_opens open
  # The album's section stands at the hub's far end, its songs under two rows of figures: scrolled to first.
  X=0.62 STEPS="shot:7 slow:1 shot:2 aimpress=now-song2,0.6,0.7:1 shot:1 shot:2 tap=0.948,0.22:2 shot:2" film now-album-song-open 3 22 -hub nowPlaying -panel 3
  STEPS="ready=charts-list:4 aimhold=row1,0.70,0.45:1 shot:2 aim=menu-pin,0.72,0.5:1 shot:1 shot:2 tap=0.948,0.22:2 shot:2 shot:2" film pin-open 3 24 -hub charts
  # A pin made from nothing, open flat (run 185 #9): Start and its far end with no such tile; Charts by its tile, the first
  # row held and pinned, the line at the foot; Back, and Start goes to the new tile; the app closed and opened (without the
  # reset), Start's far end again, the tile still there.
  Y=0.55 STEPS="shot:5 side:2 shot:2 sideback:2 aim=tile-charts,0.56,0.55:2 ready=charts-list:3 aimhold=row1,0.70,0.45:2 shot:2 aim=menu-pin,0.72,0.5:1 shot:1 tap=0.948,0.22:2 shot:2 shot:2 reopen:1 shot:6 side:2 shot:2" film pin-made-open 3 46 -hub home -startReset YES
  pin_proof pin-made-open
  STEPS="shot:5 aimhold=tile-today,0.8,0.35:1 shot:2 aim=bar-resize,0.14,0.92:1 shot:1 aim=size-wide,0.16,0.72:1 shot:2 aimmove=tile-today,tile-profile:1 shot:2 aim=bar-done,0.93,0.92:1 shot:3" film start-edit-open 3 28 -hub home -startReset YES
  # Start's colour, open flat (never filmed before 12-23; B15): a tile held for the edit bar, "colour" pressed: the pane comes
  # from the right edge, 364 px in 550 ms, Start still showing beside it; a colour picked (Start changes under it); done: out
  # the same way. The log says "colour panel shown".
  STEPS="shot:5 aimhold=tile-today,0.8,0.35:1 shot:2 aim=bar-colour,0.86,0.92:1 shot:1 shot:1 aim=pair-teal,0.83,0.16:1 shot:2 aim=colour-done,0.96,0.07:1 shot:1 shot:2" film start-colour-open 3 26 -hub home -startReset YES
  STEPS="shot:6 shot:8" film now-open-drift 3 18 -hub nowPlaying
  X=0.72 STEPS="fling:7 fling:1 shot:2 tap=0.15,0.13:2 shot:2" film top-tap-open 3 18 -tab 1
  # A pushed hub scrolled down, Back, the same page again: it must stand at its top. Then a section scrolled down and its title,
  # the small capitals above it and the current pivot's name tapped in turn: each glides it to the top (12-27, no film judged yet).
  X=0.72 STEPS="aim=row1,0.72,0.62:7 shot:2 slow:2 slow:1 shot:2 tap=0.948,0.22:2 shot:2 aim=row1,0.72,0.62:3 shot:2 shot:3" film hub-reopen-open 3 30 -tab 1 -kind 0
  X=0.72 STEPS="fling:7 fling:1 shot:2 tap=0.15,0.13:2 shot:3 fling:1 fling:1 shot:2 tap=0.15,0.08:2 shot:3" film title-to-top-open 3 28 -tab 1
  # Typed, open flat (run 185, 8c): the library's own box, results in the list beside it, the first opened, Back.
  films_typing_ready
  STEPS="aim=lib-field,0.15,0.3:7 shot:4 shot:5 aim=find1,0.7,0.35:1 shot:3 tap=0.948,0.22:2 shot:1 shot:3" film_typed type-search-open 3 34 -tab 2 -typeDemo glass
  # A day chosen in the calendar (it was tapped below the month's last row), then done.
  STEPS="shot:6 aim=day-pick,0.66,0.30:1 shot:1 shot:1 aim=date-done,0.16,0.38:1 shot:3" film date-pick-open 3 18 -tab 0 -pose date
  STEPS="shot:5 aim=send-now,0.17,0.86:1 shot:1 shot:2 shot:2" film send-now-open 3 14 -hub scrobbling -scrobbleState connected -mockQueue YES
  STEPS="shot:6 aim=preset-3-days,0.2,0.34:1 shot:1 shot:3" film range-preset-open 3 16 -tab 1 -pose weeks
  # What opens in place, open flat, where Windows 8.1 times it (B18: the others move for 367 ms, what is revealed fades in
  # 167 ms after 200): a song's "about", whole; "show all" under what search found; an album played through.
  STEPS="shot:7 slow:1 shot:1 shot:2 slow:1 shot:1 shot:2" film more-open 3 18 -tab 0 -pose track
  X=0.42 STEPS="shot:8 aim=find-all,0.42,0.74:1 shot:1 shot:2 slow:1 shot:2" film show-all-open 3 18 -tab 2 -pose search
  STEPS="shot:6 aim=run1,0.9,0.34:1 shot:1 shot:2 aim=run1,0.9,0.34:1 shot:1 shot:2" film run-open-open 3 16 -hub history -panel 1
}

# A film the app died in (dist/crashed.txt): its reports read while the app is still installed; this posture's crash list
# written every run, empty or not; the simulator shut down before any film is shrunk.
films_after() {
  crash_reports
  mkdir -p dist/crash; cp dist/crashed.txt dist/crash/ 2>/dev/null
  if [ -s dist/crashed.txt ]; then
    local C; C=$(xcrun simctl get_app_container "$DEVICE" $APP data 2>/dev/null) && (cd "$C" && find . -type f -exec ls -la {} + > "$GITHUB_WORKSPACE/dist/crash/container.txt" 2>&1)
  fi
  (cd dist/crash && zip -q "$GITHUB_WORKSPACE/crash-logs-$1.zip" * 2>/dev/null) || zip -q crash-logs-$1.zip /dev/null
  echo "$GITHUB_SHA crashes run $GITHUB_RUN_NUMBER $1 ($(ls dist/lfm-*.mp4 2>/dev/null | wc -l | tr -d ' ') films): $(cat dist/crashed.txt 2>/dev/null | tr '\n' ' ')" > crashes-$1.txt
  release; upload crash-logs-$1.zip crashes-$1.txt
  xcrun simctl shutdown "$DEVICE"
}

# One list out of the three postures', this commit's only (the others' may be an older run's, or not up yet).
films_merge() {
  local what=$1 p
  mkdir -p merge; rm -f merge/$what-*.txt
  for p in upright folded open; do
    if [ -f "$what-$p.txt" ]; then cp "$what-$p.txt" merge/; else gh release download lastfm-latest -p "$what-$p.txt" -D merge --clobber 2>/dev/null; fi
    [ -f merge/$what-$p.txt ] && head -1 merge/$what-$p.txt | grep -q "$GITHUB_SHA" && cat merge/$what-$p.txt
  done > $what.txt
  [ -s $what.txt ] && upload $what.txt
}

films_publish() {
  local P=$1 Z f n z
  case $P in upright) Z=films-upright.zip;; folded) Z=films.zip;; open) Z=films-flat.zip;; esac
  mkdir -p dist small
  # The step may have been cut at its limit before films_after: the crash list is written all the same.
  [ -f crashes-$P.txt ] || { echo "$GITHUB_SHA crashes run $GITHUB_RUN_NUMBER $P (films cut at the limit): $(cat dist/crashed.txt 2>/dev/null | tr '\n' ' ')" > crashes-$P.txt; release; upload crashes-$P.txt; }
  (cd dist && zip -qr ../film-shots-$P.zip . -i '*.png' || zip -q ../film-shots-$P.zip /dev/null)
  release
  upload film-shots-$P.zip
  swiftc -O -o /tmp/lfm-shrink ci/lfm-shrink.swift 2>&1 | tail -3
  bash ci/lfm-shrink-all.sh dist small 1200 3 | tee dist/publish.log
  (cd small && ls -la >> ../dist/publish.log; zip -q0 ../$Z *.mp4 2>/dev/null)
  [ -f $Z ] || zip -q $Z /dev/null
  UPFAIL=""; upload $Z || UPFAIL=" UPLOAD-FAILED"
  (echo "$GITHUB_SHA films run $GITHUB_RUN_NUMBER $P$UPFAIL"; cat dist/lands.txt 2>/dev/null; cd small && ls -la *.mp4 2>/dev/null) > films-$P.txt
  { echo "$GITHUB_SHA hitches run $GITHUB_RUN_NUMBER $P"; for f in dist/hitches-*.txt; do [ -f "$f" ] && echo "$(basename "$f" .txt | sed 's/^hitches-//') $(head -1 "$f")"; done; } > hitches-$P.txt
  # Tap to first motion and to the page, film by film, where they can be read at a glance.
  { echo "$GITHUB_SHA motion run $GITHUB_RUN_NUMBER $P"; grep -H -E 'turn .*(answers|moves|lands)|posture (fade|still up|still in|turn begun|window at|no turn|turn done)|warm |memory |tile flip|love ' dist/hitches-*.txt 2>/dev/null | sed 's#^dist/hitches-##'; } > motion-$P.txt
  python3 -m pip install --quiet --break-system-packages pillow numpy 2>/dev/null || python3 -m pip install --quiet pillow numpy 2>/dev/null || true
  [ $P = upright ] && { python3 ci/home-offset.py dist posture-home-inner posture-unfold-home || true; }
  export SIM_ROOT=$(xcrun simctl list runtimes -j 2>/dev/null | python3 -c 'import json,sys; r=[x for x in json.load(sys.stdin)["runtimes"] if x.get("platform")=="iOS" and x.get("isAvailable")]; print(r[-1]["bundlePath"]+"/Contents/Resources/RuntimeRoot" if r else "")' 2>/dev/null)
  ls dist/stalls-*.txt >/dev/null 2>&1 && python3 ci/lfm-stall-stacks.py sim-app/LastFM.app dist/stalls-*.txt > dist/stalls-read.txt 2>&1 || true
  for f in dist/stalls-*.txt; do [ -f "$f" ] || continue; n=$(basename "$f" .txt | sed 's/^stalls-//'); [ "$n" = read ] && continue; perl -e 'alarm shift; exec @ARGV' 300 python3 ci/lfm-stall-stacks.py sim-app/LastFM.app "$f" > dist/stacks-$n.txt 2>&1 || true; done
  (cd dist && zip -q ../films-logs-$P.zip films.log publish.log lands.txt launch-*.txt hitches-*.txt home-offset.txt stalls-*.txt stalls-read.txt stacks-*.txt 2>/dev/null || zip -q ../films-logs-$P.zip /dev/null)
  upload hitches-$P.txt motion-$P.txt films-logs-$P.zip films-$P.txt
  films_merge films; films_merge hitches; films_merge crashes
  # What there is has been published; a filming that was stopped ends the job as failed, saying why.
  if stopped; then echo "::error::$(cat dist/stopped.txt)"; return 1; fi
}
