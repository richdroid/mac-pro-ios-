# The jail's list of 12-30, all of it, in this posture (read by ci/mp-films.sh, MP_SET=jail). BEFORE: the build on his phone
# (364) for what must look the same. Every film's log of places (Caches/film.txt: "y temps0", "y name") is kept beside it as
# places-NAME.txt. Judged by:
#   places-fan-*     one height of "temps0" once the page is up, whatever the fan does; places-names: one height of "name"
#   status-*, was-status-*   the same picture, Mac answering and away
#   music-*          nothing jumps from connecting to not answering; never "Connected"
#   late-*           nothing on the page moves when its reading comes 3 s late
places() { local c; c=$(caches) && [ -f "$c/film.txt" ] && mv "$c/film.txt" "dist/places-$1.txt"; }
clearplaces() { local c; c=$(caches) && rm -f "$c/film.txt"; }
# taptill LABEL: pressed over and over, up to 14 s, until it takes: the first moment it can be.
taptill() { local IFS=$' \t\n' k; for k in $(seq 1 28); do $D "$DEVICE" tap "$1" > /dev/null 2>&1 && { echo "$1 took at try $k, $(date +%s)"; return 0; }; sleep 0.4; done; echo "$1 never took"; return 1; }
swapin() { xcrun simctl install "$DEVICE" "$1" && xcrun simctl privacy "$DEVICE" grant media-library $MAC; }
statuspair() { # which build, display, posture
  local w=$1 d=$2 x=$3
  PORT=9001 shot ${w}status$x $d 12 -tab 0
  PORT=9336 PRE=2 film ${w}status-away$x $d 58 "!sleep 24;!xcrun simctl io $DEVICE screenshot --display=$d dist/macpro-${w}status-away-still$x.png" -tab 0
  PORT=9001
}
jailfilms() {
  local d=$1 x=$2 F="-tab 5 -openLink macproapp://control/fans -findBack YES" H p
  date; echo "jail films $x"
  # M3: the fan at 0.3, 3 and 8 s, never, and the Mac gone; then a speed pressed the moment the fan lands.
  for p in 9331 9332 9333 9334; do clearplaces; PORT=$p PRE=2 film fan-$p$x $d 16 "" $F; places fan-$p$x; done
  clearplaces; PORT=9335 PRE=2 film fan-gone$x $d 44 "" $F; places fan-gone$x
  PORT=9332 PRE=2 film fan-press$x $d 6 "!taptill Cooler" $F
  # M3 and D-M1, D-M2: Status beside 364's; its figures changing for half a minute, with the frame log.
  statuspair "" $d $x
  PORT=9021 PRE=2 film status-live$x $d 30 "" -tab 0
  # The arrow on Status's parts, and each part's row.
  PORT=9001 PRE=9 GAP=3 film status-parts$x $d 3 "!seek 0.3 part.oclp;!seek 0.3 part.oclp" -tab 0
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
  # D-M4 and D-M5: every pushed page and tab, its name's height kept.
  clearplaces
  for p in health control/fans control/storage control/startup control/updates control/actions control/links control/processes macos control/documents control/restart settings; do
    local c; c=$(caches) && echo "== $p" >> "$c/film.txt"
    shot page-${p//\//-}$x $d 10 -tab 5 -openLink macproapp://$p -findBack YES
  done
  for H in 0 1 2 5 6; do local c; c=$(caches) && echo "== tab $H" >> "$c/film.txt"; shot tab$H$x $d 10 -tab $H -findBack YES; done
  for H in 1 6 24; do local c; c=$(caches) && echo "== history $H" >> "$c/film.txt"; shot history-${H}h$x $d 10 -tab 0 -openHistory cpu -historyHours $H -findBack YES; done
  places names$x
  PRE=9 GAP=2 film settings-foot$x $d 3 "drag 0.3 0.85 0.3 0.2 0.6;drag 0.3 0.85 0.3 0.2 0.6" -tab 9
  PRE=9 GAP=2 film control-foot$x $d 3 "drag 0.3 0.85 0.3 0.2 0.6;drag 0.3 0.85 0.3 0.2 0.6;drag 0.3 0.85 0.3 0.2 0.6" -tab 5
  # D-M7: a process opened in its row, and quit.
  PRE=9 GAP=3 film processes$x $d 4 "!seek 0.3 procs.row.43;!answer 'Quit Music?' Cancel" -tab 0 -openLink macproapp://control/processes
  # D-M2: Back by a touch where iOS put it.
  PRE=10 GAP=3 film back-fans$x $d 3 "!tapback" $F
  PRE=9 GAP=3 film back-history$x $d 3 "!tapback" -tab 0 -openHistory cpu -findBack YES
  # What had no picture: a speed by a tap and no box, the question boxes, alerts put away, the Screen, Claude.
  PRE=9 GAP=4 film fan-taps$x $d 3 "tap Coolest;tap Automatic" $F
  PRE=9 GAP=3 film ask-link$x $d 3 "!seek 0.3 part.bridge;!seek 0.3 link.bridge;!seek 0.3 link.bridge.restart" -tab 5 -openLink macproapp://health
  PRE=9 GAP=3 film ask-app$x $d 3 "!seek 0.7 'Quit Music'" -tab 1 -pose apps
  PRE=9 GAP=3 film ask-login$x $d 3 "!seek 0.3 logins.delete.Google" -tab 5 -ciLogins Apple,Google
  PORT=9061 PRE=9 GAP=3 film ask-session$x $d 3 "tap music.end" -tab 6
  PORT=9001 shot alerts$x $d 10 -tab 0 -pose alerts
  PRE=9 film alerts-away$x $d 6 "" -tab 0 -pose alertsdismiss
  # M10: the Screen, its first picture at the ordinary pace, a tap and a two-finger scroll's place; the stand-in's own
  # times are in mock.log.
  PRE=2 film screen-open$x $d 16 "" -tab 0 -openScreen YES
  # M11: the Files list, still, and after a scroll.
  shot files$x $d 10 -tab 5 -pose files
  PRE=9 GAP=2 film files-scrolled$x $d 3 "drag 0.3 0.7 0.3 0.45 0.6" -tab 5 -pose files
  # M12: each page with its reading 3 s late.
  for p in health control/storage control/startup control/updates control/links control/processes control/documents macos; do PORT=9337 PRE=2 film late-${p//\//-}$x $d 13 "" -tab 5 -openLink macproapp://$p; done
  for H in 1 2 5 6; do PORT=9337 PRE=2 film late-tab$H$x $d 13 "" -tab $H; done
  PORT=9001
  # M7: the apps he added.
  installfilms $d "$x"
  # Status on 364, last, since the app is swapped.
  [ -d "$BEFORE" ] && swapin "$BEFORE" && { shot warm364$x $d 20 -tab 0; statuspair was- $d $x; } || echo "no build of 364 to compare with" | tee -a dist/PROBLEMS.txt
}
