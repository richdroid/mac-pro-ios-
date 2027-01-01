#!/bin/bash
# run.sh UDID OUT [OPENINGS]: each symbol effect in a test app of its own, opened that many times three ways: "new", with all the app had
# kept from before thrown away; "again", opened once more with it; and "warm", as new, but drawn once unseen right after the start (use 0;
# without "warm", use 0 is that same moment with nothing drawn). Taken in turns, so a slow spell of the machine falls on all.
cd "$(dirname "$0")" || exit 1; U=$1; OUT=$2; N=${3:-10}; ID=local.macpro.Effects; mkdir -p "$OUT"; A=$(mktemp -d)/Effects.app; mkdir -p "$A"
{ echo 'import Foundation'; sed -n '/^private final class LastTurn/,/^}/p; /^enum Stand {/,/^}/p' ../Eyes.swift | sed 's/^private final/final/'; } > "$A/../Stand.swift"
cat > "$A/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>$ID</string><key>CFBundleExecutable</key><string>Effects</string><key>CFBundleName</key><string>Effects</string>
<key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>1</string><key>CFBundleVersion</key><string>1</string><key>MinimumOSVersion</key><string>26.0</string>
<key>UILaunchScreen</key><dict/><key>LSRequiresIPhoneOS</key><true/><key>UIDeviceFamily</key><array><integer>1</integer></array></dict></plist>
P
xcrun -sdk iphonesimulator swiftc -O -swift-version 5 -parse-as-library -target "$(uname -m)-apple-ios26.0-simulator" -o "$A/Effects" Effects.swift "$A/../Stand.swift" || exit 2
codesign -s - "$A" && xcrun simctl install "$U" "$A" || exit 3
D=$(xcrun simctl get_app_container "$U" $ID data)
[ -n "$D" ] || exit 4
for i in $(seq 1 $N); do for f in none scale bounce replace magic magicbounce pulse variable; do for how in new again warm; do
  xcrun simctl terminate "$U" $ID 2>/dev/null; rm -f "$D/Documents/effects.txt"
  W=NO; [ $how = warm ] && W=YES; [ $how = again ] || rm -rf "$D/Library/Caches" "$D/tmp"/*
  xcrun simctl launch "$U" $ID -fx $f -warm $W > /dev/null
  for t in $(seq 1 60); do [ -f "$D/Documents/effects.txt" ] && break; sleep .5; done
  echo "== $f $how $i"; cat "$D/Documents/effects.txt" 2>/dev/null || echo "no answer in 30 s"
done; done; done > "$OUT/effects.txt"
python3 -I - "$OUT/effects.txt" <<'P' | tee "$OUT/effects-table.txt"
import re, sys
got = {}
for b in open(sys.argv[1]).read().split('== ')[1:]:
    f, how, i = b.split('\n')[0].split()
    for u, m, g in re.findall(r'(?m)^use (\d) main (\S+) frame (\S+)$', b): got.setdefault((f, how, int(u)), []).append((int(i), float(m), float(g)))
print('effect how use | openings | main without a turn: middle, longest, how many over 0.1 s | between frames: middle, longest, over 0.1 s | the very first opening: main, frame')
for k in sorted(got, key=lambda k: (list(dict.fromkeys(x[0] for x in got)).index(k[0]), ('new', 'again', 'warm').index(k[1]), k[2])):
    v = got[k]; m = sorted(x[1] for x in v); g = sorted(x[2] for x in v)
    print(*k, '|', len(v), '|', m[len(m) // 2], m[-1], sum(x > .1 for x in m), '|', g[len(g) // 2], g[-1], sum(x > .1 for x in g), '|', v[0][1], v[0][2])
P
