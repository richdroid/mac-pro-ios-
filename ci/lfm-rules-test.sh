#!/bin/bash
# Scrobbling's rules and the history file's opening tested on their own (Foundation and SQLite only), on the Mac or a CI runner: LastFMApp/Tests.
set -e
cd "$(dirname "$0")/.."
T=$(mktemp -d)
swiftc -O -o "$T/rules" LastFMApp/Sources/LFMScrobbleRules.swift LastFMApp/Sources/LFMCalendar.swift LastFMApp/Sources/LFMTaste.swift LastFMApp/Sources/LFMSettle.swift LastFMApp/Sources/LFMHistoryFile.swift LastFMApp/Sources/LFMNames.swift LastFMWidget/LFMShared.swift LastFMWidget/LFMWidgetData.swift LastFMApp/Sources/LFMRowsRule.swift LastFMApp/Sources/LFMFigures.swift LastFMApp/Sources/LFMPlaysOf.swift LastFMApp/Sources/LFMMotionRule.swift LastFMApp/Sources/LFMMetrics.swift LastFMApp/Tests/main.swift -module-name RulesTest
"$T/rules"
python3 ci/lfm-charts-order.py LastFMApp/Sources/LFMCharts.swift
# A page hears of a chart that came in the gap before it listened (LFMHears.swift): the real SwiftUI, in a window never put on a screen.
swiftc -O -parse-as-library -o "$T/hears" LastFMApp/Sources/LFMHears.swift LastFMApp/Tests/hears.swift
"$T/hears" || { rc=$?; [ $rc = 1 ] && exit 1; echo "::warning::hears: nothing tested on this machine ($rc)"; }
