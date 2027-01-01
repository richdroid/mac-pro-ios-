#!/usr/bin/env python3
# The functions back-tests runs, as they stand in the app. Usage: extract.py SOURCES_DIR > Extracted.swift
import os, re, sys
src = sys.argv[1]
rig = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'start-tests', 'extract.py')).read()
exec(rig[rig.index('def read(f)'):rig.index('def between(')])  # `read` and `cut`
model, page, browse, lyrics = read('TVModel'), read('TVTitlePage'), read('TVBrowse'), read('TVLyrics')
def line(text, start): i = text.index(start); return text[i:text.index('\n', i)].replace('private(set) ', '').replace('private ', '') + '\n'
print('import Foundation\nimport Combine')
print(cut(browse, 'struct MediaItem: Codable')); print(cut(browse, 'struct MediaRow: Codable')); print(cut(browse, 'private struct BrowseAnswer'))
print('@MainActor\n' + cut(browse, 'final class BrowseStore').replace('.sleep(nanoseconds: 350_000_000)', '.sleep(nanoseconds: 1)'))
print('@MainActor ' + cut(browse, 'enum WatchFresh'))
print('@MainActor class SongModel {\n    let world = World()')
for l in ['    struct Skip {', '    private(set) var skipping: Skip?', '    private(set) var playHeld: (', '    @ObservationIgnored private var stood: (', '    @ObservationIgnored private var outAt: Date?']: print(line(model, l).replace('@ObservationIgnored ', ''))
for f in ['    func barMusic(_', '    private func holdSkip()', '    private func screenFollows()']: print(cut(model, f))
print('}\nextension TitleState {')
for f in ['    func backInReach(_', '    func findStreams(']: print(cut(page, f))
print('}\nextension Words {')
for f in ['    func settle(', '    func untilNext()']: print(cut(lyrics, f))
print('}')
print(cut(lyrics, 'struct MusicDetail: Equatable'))
