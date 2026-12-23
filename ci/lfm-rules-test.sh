#!/bin/bash
# Scrobbling's rules tested on their own (Foundation only), on the Mac or a CI runner: LastFMApp/Tests.
set -e
cd "$(dirname "$0")/.."
T=$(mktemp -d)
swiftc -O -o "$T/rules" LastFMApp/Sources/LFMScrobbleRules.swift LastFMApp/Sources/LFMCalendar.swift LastFMApp/Sources/LFMTaste.swift LastFMApp/Sources/LFMSettle.swift LastFMApp/Tests/main.swift -module-name RulesTest
"$T/rules"
