#!/bin/bash
# The start's own code against a stand-in Mac and TV (main.swift says what). Usage: run.sh [SOURCES] [-D OLD]
# With SOURCES of round 34 (3ef8175) and -D OLD the same tests show its faults.
H=$(cd "$(dirname "$0")" && pwd); S=${1:-$H/../../TVApp/Sources}; shift
T=$(mktemp -d /tmp/start-tests.XXXX); trap 'rm -rf $T' EXIT
python3 "$H/extract.py" "$S" > $T/Extracted.swift || exit 2
T2=${SWIFT_TURN:-}; $T2 swiftc -swift-version 5 "$@" $T/Extracted.swift "$S/TVLanding.swift" "$H/Stubs.swift" "$H/main.swift" -o $T/run 2>&1 | grep -E "error|warning: unre" ; [ -x $T/run ] || exit 2
$T/run "$H/pick-cases.json"
