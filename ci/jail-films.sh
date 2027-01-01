# The jail's list of 12-30, all of it, in this posture (read by ci/mp-films.sh, MP_SET=jail). BEFORE: the build on his phone
# (364) for what must look the same. Every film's log of places (Caches/film.txt: "y temps0", "y name") is kept beside it as
# places-NAME.txt. Judged by:
#   places-fan-*     one height of "temps0" once the page is up, whatever the fan does; places-names: one height of "name"
#   status-*, was-status-*   the same picture, Mac answering and away
#   music-*          nothing jumps from connecting to not answering; never "Connected"
#   late-*           nothing on the page moves when its reading comes 3 s late
places() { local c; c=$(caches) && [ -f "$c/film.txt" ] && mv "$c/film.txt" "dist/places-$1.txt"; }
clearplaces() { local c; c=$(caches) && rm -f "$c/film.txt"; }
swapin() { xcrun simctl install "$DEVICE" "$1" && xcrun simctl privacy "$DEVICE" grant media-library $MAC; }
# cold: what the pages kept of the Mac's last answers is thrown away, as on a first opening ever.
cold() { local c; c=$(caches) && rm -rf "$c/feeds"; }
# seekspot X NAME: scrolls until NAME (findSpot) is well on the screen, then touches it there. For a key inside a row that
# is itself a button: by its name the tool pressed the row's middle (first run: Install opened the app's page).
seekspot() {
  local IFS=$' \t\n' k p
  for k in $(seq 1 24); do
    p=$(spot "$2"); [ -n "$p" ] && awk -v p="$p" 'BEGIN{split(p,a," "); exit !(a[2] > 0.12 && a[2] < 0.93)}' && { $D "$DEVICE" touch $p 0.08; echo "touched $2 at $p"; return 0; }
    # Down first, then back up: what was looked for may be over where the page stands (Kite, folded, 12-31).
    if [ $k -le 9 ]; then $D "$DEVICE" drag $1 0.8 $1 0.45 0.5; else $D "$DEVICE" drag $1 0.45 $1 0.8 0.5; fi; sleep 0.8
  done
  echo "no spot $2 on the screen"; return 1
}
# pressland LABEL: the row pressed over and over from the moment the page is there, up to 14 s; folded it is brought up first.
pressland() {
  local IFS=$' \t\n' k
  for k in $(seq 1 28); do
    $D "$DEVICE" tap "$1" > /dev/null 2>&1 && { echo "$1 took at try $k, $(date +%s)"; return 0; }
    $D "$DEVICE" tree 2>/dev/null | grep -q 'The Mac sets the speed' && $D "$DEVICE" drag 0.3 0.8 0.3 0.4 0.4
    sleep 0.4
  done
  echo "$1 never took"; return 1
}
# smooth NAME: the app's own log of the main thread's stalls over 40 ms (-swipeLog YES), beside the film.
clearsmooth() { local c; c=$(caches) && rm -f "$c/swipe-log.txt" "$c/stalls.txt"; }
smooth() { local c f; c=$(caches) && for f in swipe-log stalls; do [ -f "$c/$f.txt" ] && mv "$c/$f.txt" "dist/$f-$1.txt"; done; }
# fromnow: the stand-in's going away counted from here. It started afresh only after a minute without a question, and one
# film follows another in less: the second and third would have shown a Mac that never went.
fromnow() { curl -s -m 5 http://127.0.0.1:9336/from-now; }
awayagain() { # which build, display, posture: the Mac going away and coming back, three times, with what was redrawn
  local n
  for n in 1 2 3; do clearsmooth; fromnow; PORT=9336 PRE=2 film ${1}status-away$n$3 $2 58 "" -tab 0 -swipeLog YES; smooth ${1}status-away$n$3; sleep 5; done
  PORT=9001
}
# Typing in a sign-in sheet: the box keeps his finger and the keyboard stays (the sheet took it for a turn, 12-31).
claudetyping() { PORT=9083 PRE=9 GAP=3 film claude-typing$2 $1 4 "tap claude.code;!typing abc" -tab 2 -openLink macproapp://claude/signin -signInStage code; PORT=9001; }
# turned WANT: open flat (wide) or upright (tall), until a picture of the open display has that shape: a turn doesn't always take.
turned() {
  local IFS=$' \t\n' i z
  for i in 1 2 3 4 5; do
    xcrun simctl io "$DEVICE" screenshot --display=3 /tmp/turn.png > /dev/null 2>&1
    z=($(sips -g pixelWidth -g pixelHeight /tmp/turn.png | awk '/pixel/{print $2}'))
    [ $1 = tall ] && [ "${z[0]:-0}" -lt "${z[1]:-0}" ] && return 0
    [ $1 = wide ] && [ "${z[0]:-0}" -gt "${z[1]:-0}" ] && return 0
    if [ $1 = tall ]; then $D "$DEVICE" rotate 1; else $D "$DEVICE" rotate 3; fi; sleep 5
  done
  echo "the phone could not be turned $1" | tee -a dist/PROBLEMS.txt; return 1
}
# turntyping NAME PORT STEPS FIELD ARGS: open flat a box is typed in, then with the keyboard up the phone is turned upright,
# turned flat again, folded and opened, one letter more typed after each: how the sheet or page is laid out as it stands
# (still -moved), and whether what was typed is still there (still -typed). Ends open upright.
turntyping() {
  local IFS=$' \t\n' n=$1 p=$2 open=$3 f=$4 k t d r1 r3; shift 4
  curl -s -m 5 http://127.0.0.1:$p/from-now > /dev/null      # its stand-in begins afresh: an earlier film may have signed in
  turned wide; clearsmooth
  xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=3 --force dist/macpro-$n-open.mp4 > /dev/null 2>&1 & r3=$!
  sleep 3
  xcrun simctl launch "$DEVICE" $MAC -address http://127.0.0.1:$p -swipeLog YES "$@" > /dev/null; sleep 10
  ( IFS=';'; for t in $open; do
      if [ "${t#!}" != "$t" ]; then eval "${t#!}"; else eval "$D \"$DEVICE\" $t"; fi || { echo "touch failed in $n: $t"; echo "   on screen instead: $(onscreen)"; } | tee -a dist/PROBLEMS.txt
      sleep 3
    done )
  for k in 0-flat 1-upright 2-flat 3-folded 4-opened; do
    d=3
    case $k in
      1-*) turned tall ;;
      2-*) turned wide ;;
      # The outer display gives no film before the phone is folded (its recorder ended at once, 12-31).
      3-*) $D "$DEVICE" pose closed; d=1; xcrun simctl io "$DEVICE" recordVideo --codec=h264 --display=1 --force dist/macpro-$n-folded.mp4 > /dev/null 2>&1 & r1=$! ;;
      4-*) kill -INT $r1; ended $r1; $D "$DEVICE" pose open ;;
    esac
    sleep 5; echo "$n $k at $(date +%T)"
    xcrun simctl io "$DEVICE" screenshot --display=$d dist/macpro-$n-$k-moved.png > /dev/null 2>&1
    [ $k = 0-flat ] || $D "$DEVICE" tap "$f" > /dev/null 2>&1 || seek 0.3 "$f" || { echo "touch failed in $n $k: no $f"; echo "   on screen instead: $(onscreen)"; } | tee -a dist/PROBLEMS.txt
    sleep 2; typing x || echo "typing failed in $n $k" | tee -a dist/PROBLEMS.txt
    sleep 1; xcrun simctl io "$DEVICE" screenshot --display=$d dist/macpro-$n-$k-typed.png > /dev/null 2>&1
  done
  kill -INT $r3; ended $r3; kept dist/macpro-$n-open.mp4 dist/macpro-$n-folded.mp4
  xcrun simctl terminate "$DEVICE" $MAC || true
  smooth $n; turned tall
}
uprightagain() {
  local d=$1 x=-portrait
  date; echo "upright again"
  claudetyping $d $x
  awayagain "" $d $x
  cold; PORT=9337 PRE=2 film late-health$x $d 13 "" -tab 5 -openLink macproapp://health
  PORT=9001
  installfilms $d $x
  # With the keyboard up: both sheets, and a page with a box (every page's two panes go by PaneReader, shared by the apps).
  turntyping turn-apple 9142 "tap apple.signin;tap apple.email" apple.email -tab 1
  turntyping turn-claude 9083 "tap claude.code" claude.code -tab 2 -openLink macproapp://claude/signin -signInStage code
  turntyping turn-page 9001 "!seek 0.3 add.link;!seek 0.3 add.link.field" add.link.field -tab 1
  [ -d "$BEFORE" ] && swapin "$BEFORE" && { shot warm364$x $d 20 -tab 0; awayagain was- $d $x; PORT=9083 PRE=9 GAP=3 film was-claude-typing$x $d 4 "tap claude.code;!typing abc" -tab 2 -openLink macproapp://claude/signin -signInStage code; turntyping was-turn-apple 9142 "tap apple.signin;tap apple.email" apple.email -tab 1; } || echo "no build of 364 to compare with" | tee -a dist/PROBLEMS.txt
}
# The warden's round 8, in this posture: the Music card with its speaker never answering, and a page's "last read" line,
# with the text at its usual size and at the slider's largest. The app is dark whatever the phone is set to: one still of
# each in light says so. The line comes some 65 s after the stand-in stops answering: two asks left without an answer.
eight() {
  local IFS=$' \t\n' d=$1 x=$2 z y
  date; echo "round 8 $x"
  # The card again, and a second page's line, when the rest has been judged.
  [ "$JAIL_OPEN" = card ] && {
    for z in large extra-extra-extra-large; do
      y=$x; [ $z = large ] || y=$x-largest
      xcrun simctl ui "$DEVICE" content_size $z || echo "no text size $z" | tee -a dist/PROBLEMS.txt
      PORT=9116 PRE=2 film music-fails$y $d 32 "" -tab 6
      PORT=9113 shot music-notanswering$y $d 11 -tab 6
      [ $d = 3 ] || { going; PORT=9335 PRE=2 film fans-away$y $d 95 "" -tab 5 -openLink macproapp://control/fans; }
      # Storage asks every 20 s, too seldom to be seen away in 100 s (run of 12-31, 10 PM); this page every 10.
      going; PORT=9335 PRE=2 film startup-away$y $d 108 "" -tab 5 -openLink macproapp://control/startup
    done
    xcrun simctl ui "$DEVICE" content_size large; PORT=9001; return
  }
  PORT=9116 PRE=2 film music-fails$x $d 32 "" -tab 6
  for z in large extra-extra-extra-large; do
    y=$x; [ $z = large ] || y=$x-largest
    xcrun simctl ui "$DEVICE" content_size $z || echo "no text size $z" | tee -a dist/PROBLEMS.txt
    PORT=9113 shot music-notanswering$y $d 11 -tab 6
    going; PORT=9335 PRE=2 film fans-away$y $d 95 "" -tab 5 -openLink macproapp://control/fans
    going; PORT=9335 PRE=2 film storage-away$y $d 95 "" -tab 5 -openLink macproapp://control/storage
  done
  xcrun simctl ui "$DEVICE" content_size large
  going; PORT=9335 PRE=2 film macos-away$x $d 95 "" -tab 5 -openLink macproapp://macos
  xcrun simctl ui "$DEVICE" appearance light
  PORT=9113 shot music-notanswering$x-light $d 11 -tab 6
  going; PORT=9335 shot fans-away$x-light $d 104 -tab 5 -openLink macproapp://control/fans
  xcrun simctl ui "$DEVICE" appearance dark
  PORT=9001
}
# going: port 9335's Mac answers until the page is well up (26 s from here), then no more.
going() { curl -s -m 5 http://127.0.0.1:9335/from-now; ( sleep 14; curl -s -m 5 http://127.0.0.1:9335/from-now ) > /dev/null 2>&1 & }
# The warden's round 9, folded and held upright: the card playing, tried again and given up in one film; the line on four
# pages; Apps; Status beside 364's. Usual text first, then the largest.
ninth() {
  local IFS=$' \t\n' d=$1 z y p
  date; echo "round 9"
  for z in large extra-extra-extra-large; do
    y=-held; [ $z = large ] || y=-held-largest
    xcrun simctl ui "$DEVICE" content_size $z || echo "no text size $z" | tee -a dist/PROBLEMS.txt
    PORT=9117 PRE=2 film music-drops$y $d 40 "" -tab 6
    for p in control/fans control/storage control/startup macos; do going; PORT=9335 PRE=2 film away-${p#control/}$y $d 110 "" -tab 5 -openLink macproapp://$p; done
    curl -s -m 5 http://127.0.0.1:9144/from-now
    unsent; PORT=9144 PRE=12 film update-press$y $d 8 "!seekspot 0.3 key.Lantern" -pretendInstaller YES -tab 1 -findBack YES
    PORT=9001 PRE=12 film link-box$y $d 3 "!seek 0.3 add.link;!seek 0.3 add.link.field;!typing abc" -tab 1
  done
  xcrun simctl ui "$DEVICE" content_size large
  PORT=9001 shot status-held $d 12 -tab 0
  [ -d "$BEFORE" ] && swapin "$BEFORE" && { shot warm364-held $d 20 -tab 0; shot was-status-held $d 12 -tab 0; } || echo "no build of 364 to compare with" | tee -a dist/PROBLEMS.txt
  # How long each build takes to its first page, by the app's own log ("tab0 all appeared (process N ms)"), never with a
  # recorder on. In the films so far 364 always came last, on a phone that had been up for longer, and looked up to 2 s
  # quicker. Six goes each, turn about, the other one first from the fourth; the first start after an install isn't counted.
  local i b o
  [ -d "$BEFORE" ] && for i in 1 2 3 4 5 6; do
    o="now was"; [ $i -ge 4 ] && o="was now"
    for b in $o; do
      [ $b = now ] && swapin "$APP" || swapin "$BEFORE"
      shot launch-warm $d 14 -tab 0
      for p in a b; do sleep 3; clearsmooth; shot launch-last $d 14 -tab 0 -swipeLog YES; smooth launch-$b$i$p; done
      echo "start $b $i: $(grep -ho 'all appeared (process [0-9]* ms)' dist/swipe-log-launch-$b$i[ab].txt | grep -o '[0-9]*' | paste -sd ' ' -) ms, $(date +%T)"
    done
  done
}
jailfilms() {
  local d=$1 x=$2 F="-tab 5 -openLink macproapp://control/fans -findBack YES" H p whole=false
  [ $d = 1 ] && [ "$JAIL_FOLDED" = ninth ] && { ninth 1; return; }
  # Whole open upright; folded and open flat only what the first run found or missed (12-31). Upright's whole was judged on
  # 66b5bfe0; since then only what it found or missed (JAIL_UPRIGHT=whole for all of it again).
  if [ "$x" = -portrait ]; then
    [ "$JAIL_UPRIGHT" = whole ] || { uprightagain $d; return; }
    whole=true
  fi
  # Round 8's two fixes, in all three postures on one machine (12-31). JAIL_OPEN=whole for all of it again; "owed" for the
  # link's box through two turns and two folds, and Kite's press away from home open flat.
  [ $d = 3 ] && [ "$JAIL_OPEN" = owed ] && {
    turntyping turn-page 9001 "!seek 0.3 add.link;!seek 0.3 add.link.field" add.link.field -tab 1
    turned wide; unsent; PORT=9145 PRE=9 GAP=11 film installs-away$x 3 14 "!seekspot 0.3 key.Kite" -pretendInstaller YES -tab 1 -findBack YES
    return
  }
  [ $d = 3 ] && [ "$JAIL_OPEN" != whole ] && {
    [ -n "$JAIL_FOLDED" ] || { turned wide; eight 3 -open; turned tall; eight 3 -portrait; }
    # Flat again first: closed while it stood upright, the folded phone lay on its side (run of 12-31, 10 PM).
    turned wide; $D "$DEVICE" pose closed; sleep 5; eight 1 -folded; $D "$DEVICE" pose open; sleep 5
    return
  }
  date; echo "jail films $x"
  # M3: the fan at 0.3, 3 and 8 s, never, and the Mac gone; then a speed pressed the moment the fan lands.
  for p in 9331 9332 9333 9334; do clearplaces; cold; PORT=$p PRE=2 film fan-$p$x $d 16 "" $F; places fan-$p$x; done
  clearplaces; fromnow; PORT=9335 PRE=2 film fan-gone$x $d 90 "" $F; places fan-gone$x
  cold; PORT=9332 PRE=2 film fan-press$x $d 6 "!pressland 'Cooler, Never slower than 1,300 rpm'" $F
  # M3 and D-M1, D-M2: Status beside 364's; its figures changing for half a minute, with the frame log.
  $whole && PORT=9001 shot status$x $d 12 -tab 0
  awayagain "" $d $x
  clearsmooth; PORT=9021 PRE=2 film status-live$x $d 30 "" -tab 0 -swipeLog YES; smooth status-live$x
  PORT=9001
  $whole && {
  # M4.
  PORT=9114 shot music-connecting$x $d 11 -tab 6
  PORT=9115 shot music-retrying$x $d 11 -tab 6
  PORT=9113 shot music-notanswering$x $d 11 -tab 6
  PORT=9116 PRE=2 film music-fails$x $d 32 "" -tab 6
  PORT=9001
  # D-M3: Everything from each door, Check & restart's row, a part opened.
  shot everything$x $d 11 -tab 5 -openLink macproapp://health
  PRE=10 GAP=3 film everything-restart$x $d 5 "!seek 0.3 'Restart the Mac…'" -tab 5
  PRE=10 GAP=3 film everything-part$x $d 4 "!seek 0.3 part.oclp;!seek 0.3 part.oclp" -tab 5 -openLink macproapp://health
  PORT=9092 PRE=10 GAP=1 film cycle-row$x $d 20 "tap cycle-start" -tab 5 -openLink macproapp://health
  PORT=9001
  }
  # D-M4 and D-M5: every pushed page and tab, its name's height kept.
  clearplaces
  $whole && for p in health control/fans control/storage control/startup control/updates control/actions control/links control/processes macos control/documents control/restart settings; do
    local c; c=$(caches) && echo "== $p" >> "$c/film.txt"
    shot page-${p//\//-}$x $d 10 -tab 5 -openLink macproapp://$p -findBack YES
  done
  $whole && for H in 0 1 2 5 6; do local c; c=$(caches) && echo "== tab $H" >> "$c/film.txt"; shot tab$H$x $d 10 -tab $H -findBack YES; done
  for H in 1 6 24; do local c; c=$(caches) && echo "== history $H" >> "$c/film.txt"; shot history-${H}h$x $d 10 -tab 0 -openHistory cpu -historyHours $H -findBack YES; done
  places names$x
  $whole && {
  PRE=9 GAP=2 film settings-foot$x $d 3 "drag 0.3 0.85 0.3 0.2 0.6;drag 0.3 0.85 0.3 0.2 0.6" -tab 9
  PRE=9 GAP=2 film control-foot$x $d 3 "drag 0.3 0.85 0.3 0.2 0.6;drag 0.3 0.85 0.3 0.2 0.6;drag 0.3 0.85 0.3 0.2 0.6" -tab 5
  }
  # D-M7: a process opened in its row, and quit.
  PRE=9 GAP=3 film process-row$x $d 3 "!seek 0.3 procs.row.47;!seek 0.3 procs.row.47" -tab 0 -openLink macproapp://control/processes
  PRE=9 GAP=3 film processes$x $d 4 "!seek 0.3 'Music, A built-in macOS app, 6%';!answer 'Quit Music?' Cancel" -tab 0 -openLink macproapp://control/processes
  $whole && {
  # D-M2: Back by a touch where iOS put it.
  PRE=10 GAP=3 film back-fans$x $d 3 "!tapback" $F
  PRE=9 GAP=3 film back-history$x $d 3 "!tapback" -tab 0 -openHistory cpu -findBack YES
  }
  # What had no picture: a speed by a tap and no box, the question boxes, alerts put away, the Screen, Claude.
  PRE=9 GAP=4 film fan-taps$x $d 3 "!seek 0.3 'Coolest, Never slower than 1,600 rpm';!seek 0.3 'Automatic, The Mac sets the speed'" $F
  $whole && {
  PRE=9 GAP=3 film ask-link$x $d 3 "!seek 0.3 part.bridge;!seek 0.3 link.bridge;!seek 0.3 link.bridge.restart" -tab 5 -openLink macproapp://health
  PRE=9 GAP=3 film ask-app$x $d 3 "!seek 0.7 'Quit Music'" -tab 1 -pose apps
  PRE=9 GAP=3 film ask-login$x $d 3 "!seek 0.3 logins.delete.Google" -tab 5 -ciLogins Apple,Google
  PORT=9061 PRE=9 GAP=3 film ask-session$x $d 3 "tap music.end" -tab 6
  PORT=9001 shot alerts$x $d 10 -tab 0 -pose alerts
  PRE=9 film alerts-away$x $d 6 "" -tab 0 -pose alertsdismiss
  }
  PORT=9001
  # M10: the Screen, its first picture at the ordinary pace, a tap and a two-finger scroll's place; the stand-in's own
  # times are in mock.log.
  # The first opening after an install, once; then again, the one he sees nearly every time: the tools stand where they
  # stay from the first picture.
  PRE=9 film screen-open$x $d 6 "tap 'Got it'" -tab 0 -openScreen YES
  PRE=2 film screen-again$x $d 14 "!sleep 9;touch 0.5 0.85 0.08;drag 0.3 0.85 0.6 0.8 0.5" -tab 0 -openScreen YES
  # M11: the Files list, still, and after a scroll.
  $whole && {
  shot files$x $d 10 -tab 5 -pose files
  PRE=9 GAP=2 film files-scrolled$x $d 3 "drag 0.3 0.7 0.3 0.45 0.6" -tab 5 -pose files
  }
  # M12: each page with its reading 3 s late.
  for p in health control/storage control/startup control/updates control/links control/processes control/documents macos; do cold; PORT=9337 PRE=2 film late-${p//\//-}$x $d 13 "" -tab 5 -openLink macproapp://$p; done
  for H in 1 2 5 6; do cold; PORT=9337 PRE=2 film late-tab$H$x $d 13 "" -tab $H; done
  cold; PORT=9337 PRE=2 film late-history$x $d 13 "" -tab 0 -openHistory cpu
  PORT=9001
  claudetyping $d "$x"
  # M7: the apps he added.
  installfilms $d "$x"
  # Apple's sheet turned and folded while typing (12-31: its stand-in was signed in already in the upright run).
  [ $d = 3 ] && { turntyping turn-apple 9142 "tap apple.signin;tap apple.email" apple.email -tab 1; turned wide; }
  # The fan's first speed again in the two other postures (12-31, folded: a 1,000 nobody measured showed as it came in).
  [ $d = 3 ] && {
    turned tall; clearplaces; cold; PORT=9332 PRE=2 film fan-land-portrait 3 16 "" $F
    $D "$DEVICE" pose closed; sleep 5; cold; PORT=9332 PRE=2 film fan-land-folded 1 16 "" $F
    unsent; PORT=9145 PRE=9 GAP=4 film installs-away-folded 1 14 "!seekspot 0.3 key.Kite" -pretendInstaller YES -tab 1 -findBack YES
    $D "$DEVICE" pose open; sleep 5; turned wide
  }
  # Status on 364, last, since the app is swapped.
  [ -d "$BEFORE" ] && swapin "$BEFORE" && { shot warm364$x $d 20 -tab 0; { ! $whole || PORT=9001 shot was-status$x $d 12 -tab 0; }; awayagain was- $d $x; } || echo "no build of 364 to compare with" | tee -a dist/PROBLEMS.txt
  [ $d = 3 ] && [ -d "$BEFORE" ] && {
    turntyping was-turn-apple 9142 "tap apple.signin;tap apple.email" apple.email -tab 1
    # Upright's turn-page: the link's box closed at the first turn and what was typed was gone. In 364 too?
    turntyping was-turn-page 9001 "!seek 0.3 add.link;!seek 0.3 add.link.field" add.link.field -tab 1
  }
}
