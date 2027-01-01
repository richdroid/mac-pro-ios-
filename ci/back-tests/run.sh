#!/bin/bash
# The TV or the Mac back in reach, and a song's clock meanwhile: the app's own functions, cut out of its sources word for word
# (start-tests/extract.py's `cut`), against a stand-in Mac. Usage: ci/back-tests/run.sh [SOURCES]
H=$(cd "$(dirname "$0")" && pwd); S=${1:-$H/../../TVApp/Sources}; T=$(mktemp -d /tmp/back-tests.XXXX); trap 'rm -rf $T' EXIT; bad=0
# What calls them on the pages, which no test of theirs can see.
calls() { grep -qF "$2" "$S/$1" || { echo "FAILED: $1 no longer has: $2"; bad=1; }; }
calls TVTitlePage.swift '.onChange(of: TVModel.tvOut(model)) { _, out in if !out { st.backInReach(model) } }'
calls TVViews.swift '.onChange(of: model.reachable) { _, back in if back { WatchFresh.back() } }'
calls TVMusic.swift 'MusicProgress(music: model.barMusic(music))'
# The page under a finger, and the list brought to his episode only once its rows are there.
calls TVTitlePage.swift 'moving: moves.on) }'
calls TVTitlePage.swift 'if !moves.on { follow() }'
calls TVTitlePage.swift 'while moves.tall < grown'
calls TVTitlePage.swift 'while choosingEpisode, moves.touched < from, moves.at == stood, asked < 15 {'
calls TVModel.swift 'noteLeft(s, heard: askedAt)'
calls TVBrowse.swift 'TVModel.current?.listedAnew()'
python3 "$H/extract.py" "$S" > $T/Extracted.swift || exit 2
${SWIFT_TURN:-} swiftc -swift-version 5 $T/Extracted.swift "$S/TVLanding.swift" "$H/Stubs.swift" "$H/main.swift" -o $T/run 2>&1 | grep -E "error" ; [ -x $T/run ] || exit 2
$T/run || bad=1
exit $bad
