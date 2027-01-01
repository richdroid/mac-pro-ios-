# The apps he added, every state in this posture (12-23, ci/mock-installs.js, a port each); read by ci/mp-films.sh, and run
# alone with MP_SET=installs. Judged by: no row without either a key that works or words that say why; both builds on an
# update; the press answered in the same second, "sent" only once the copy has gone; each failure in words, its key back.
# unsent: the phone forgets which copies it was sent. It kept them from one film to the next, so an update that should have
# waited under Updates read "Build 31 sent to this iPhone" before it was ever pressed (12-31).
unsent() { xcrun simctl terminate "$DEVICE" $MAC > /dev/null 2>&1; xcrun simctl spawn "$DEVICE" defaults delete $MAC otaOpened > /dev/null 2>&1; true; }
installfilms() {
  local d=$1 x=$2 P="-pretendInstaller YES -tab 1 -findBack YES"
  date; echo "install films $x"
  # A signed copy ready, the app not seen on the phone (he's away): Install, how far, sent.
  unsent; PORT=9141 shot installs-unseen$x $d 10 $P
  unsent; PORT=9141 PRE=9 film installs-unseen-press$x $d 14 "!seekspot 0.3 key.Lantern" $P
  # Apple's sign-in ended: the section, the two rows, a wrong password, the code, done; Pebble gets its Update.
  unsent; PORT=9142 shot installs-expired$x $d 10 $P
  PORT=9142 PRE=9 GAP=3 film installs-signin$x $d 14 "tap apple.signin;tap apple.email;!typing a@b.co;tap apple.password;!typing abcd;tap apple.go;!again apple.password;!typing abce;!again go;!again apple.code;!typing 123456;!again apple.done" $P
  # Turned down, and Apple out of reach: said, with Try Again; the press gets it ready, then it installs.
  PORT=9143 shot installs-failed$x $d 10 $P
  unsent; PORT=9143 PRE=9 GAP=8 film installs-again$x $d 14 "!seekspot 0.3 key.Pebble;!seekspot 0.3 key.Pebble" $P
  # An update in place: 24 → 31, sent, then the phone seen with 31.
  unsent; PORT=9144 shot installs-update$x $d 10 $P
  unsent; PORT=9144 PRE=9 film installs-update-press$x $d 34 "!seekspot 0.3 key.Lantern" $P
  # Away from home: a download that stops (then goes), and one that never starts.
  unsent; PORT=9145 PRE=9 GAP=11 film installs-away$x $d 14 "!seekspot 0.3 key.Lantern;!seekspot 0.3 key.Lantern;!seekspot 0.3 key.Kite" $P
  # The app's own page, and the Mac before this round.
  curl -s -m 5 http://127.0.0.1:9144/from-now  # the film before installed it: Lantern waits again
  unsent; PORT=9144 PRE=9 GAP=4 film installs-page$x $d 16 "!seek 0.3 install.Lantern;!again install.Lantern" $P
  unsent; PORT=9146 PRE=9 film installs-oldmac$x $d 8 "!seekspot 0.3 key.Lantern" $P
  PORT=9001
}
