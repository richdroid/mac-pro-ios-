#!/bin/bash
# A dimmed key takes no press and its glass doesn't light: ci/dim-tests/run.sh, on a Mac, with no window.
cd "$(dirname "$0")/../.." || exit 1; D=$(mktemp -d); trap 'rm -rf "$D"' EXIT; S=TVApp/Sources; bad=0
fail() { echo "FAILED: $1"; bad=1; }
grep -q 'interactive(!still)' $S/TVPlayback.swift || fail "the keys' glass doesn't ask whether they are dimmed"
# (`bare`: the bar on the picture, which has no keys.) Every dimming on these pages goes through keysStill, so none can be added that leaves the glass lighting.
grep -nE 'Self\.dim : 1\)|\? 0\.35 : 1\)' $S/TVViews.swift $S/TVMusic.swift | grep -v 'keysStill\|p: bare ?' > "$D/loose"
while IFS= read -r l; do
  f=${l%%:*}; n=${l#*:}; n=${n%%:*}
  sed -n "$((n + 1)),$((n + 2))p" "$f" | grep -q keysStill || fail "dimmed, but its glass can light: $l"
done < "$D/loose"
{ echo 'import SwiftUI'; echo 'import AppKit'; sed -n '/^private struct KeysStillKey/,/^}/p' $S/TVPlayback.swift; cat ci/dim-tests/tests.swift; } > "$D/main.swift"
swiftc -swift-version 5 -o "$D/t" "$D/main.swift" && "$D/t" || bad=1
[ $bad = 0 ] && echo "dim tests: all pass"; exit $bad
