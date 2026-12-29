#!/bin/bash
# What counts as a tap on the tab in front, run on a Mac: ci/tap-tests/run.sh (TapJudge is taken from Shared/Duo.swift as it is).
cd "$(dirname "$0")/../.." || exit 1; D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
{ echo 'import Foundation'; sed -n '/^enum TapJudge {/,/^}/p' Shared/Duo.swift; cat ci/tap-tests/tests.swift; } > "$D/main.swift"
swiftc -o "$D/t" "$D/main.swift" && "$D/t"
