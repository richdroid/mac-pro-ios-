#!/usr/bin/env python3
# Round 35: the app's own functions, cut out of its sources word for word, so a test runs the call and not only the rule it
# asks (round 34's rule for an old yes was right and tested, and the call handed it the wrong word: a film he had stopped
# started again). The landing too: what marks a start as played was a stand-in at first, and a throw given up for another
# film's sake got through (gate B on r35, F1). Usage: extract.py SOURCES_DIR > Extracted.swift
import re, sys
src = sys.argv[1]
def read(f): return open('%s/%s.swift' % (src, f)).read()
# A declaration by the line it starts with, to the brace that closes it (strings and comments skipped).
def cut(text, start, optional=False):
    i = text.find(start)
    if i < 0:
        if optional: return ''
        sys.exit('not in the sources: ' + start)
    j, depth, n = i, 0, len(text)
    while j < n:
        two = text[j:j + 2]
        if two == '//': j = text.index('\n', j); continue
        if text[j:j + 2] == '#"': j = text.index('"#', j + 2) + 2; continue
        if text[j] == '"':
            j += 1
            while text[j] != '"':
                if text[j] == '\\' and text[j + 1] == '(':
                    p, j = 1, j + 2
                    while p:
                        if text[j] == '"':
                            j += 1
                            while text[j] != '"': j += 2 if text[j] == '\\' else 1
                        p += {'(': 1, ')': -1}.get(text[j], 0); j += 1
                    continue
                j += 2 if text[j] == '\\' else 1
            j += 1; continue
        if text[j] == '{': depth += 1
        elif text[j] == '}':
            depth -= 1
            if depth == 0: return text[i:j + 1].replace('private ', '') + '\n'
        j += 1
    sys.exit('never closed: ' + start)
def between(text, a, b):
    i = text.index(a); return text[i:text.index(b, i)]
# What keeps a card of a row the same card as what it says turns.
print(cut(read('TVBrowse'), 'enum ShelfPlace {'))
flick, hand, model, page, play = read('TVFlick'), read('TVHand'), read('TVModel'), read('TVTitlePage'), read('TVPlayback')
print('import Foundation\nimport CoreGraphics\nimport QuartzCore')
print('extension TVModel {')
print(cut(flick, '    func startStream(item: MediaItem'))
for f in ['    func isOnTV(_', '    func isOn(imdb', '    func isPlayingOnTV(_', '    private func names(_', '    func hasLanded(',
          # The start's life, from the throw to its end.
          '    func beginStart(_', '    func startPhase(_', '    private func startPhaseNow(_', '    func startPlayed(_', '    private func judged(_', '    private func startPlayedNow(_',
          '    private func landIfNamed()', '    private func landStart(_', '    func feelLanding(_', '    func startFailed(', '    private func startFailedNow(', '    func failStart(_',
          '    func startUnreached()', '    func startTVDown(_', '    static func downWord(_', '    func startCovered()', '    func startLost()', '    private func startStopped(_',
          '    func sameUnheard(_', '    private func rejoinIfStarting(_', '    func tryAgain()', '    func callOff()', '    func endQuietly()', '    func playsNow(_', '    func clearStart()']: print(cut(model, f))
for f in ['    func isOtherStream(_', '    private func settleFailure(_', '    private func failureStands()', '    func hasPlayed(_', '    func startForgotten()', '    private func wordsGo(_', '    func startSent()', '    private func startSentNow()']: print(cut(model, f, True))
# Where what has gone from the TV was left, for its open page.
for f in ['    static func onWords(_', '    struct Left {', '    private func noteLeft(_', '    private static func isOf(_', '    private static func listed(_', '    func listedAnew()', '    private func left(_', '    func leftSpot(_', '    func leftOver(_']: print(cut(model, f, True))
# The Continue watching card of a show the TV has gone on with.
for f in ['    struct Ahead: Equatable {', '    private static func number(_', '    private static var continuing: [MediaItem] {', '    func shelf(_ i', '    func shelf(_ r', '    func shelfMoves()', '    func shelfNow(_', '    private func aheads()']: print(cut(model, f, True))
if 'func isEpisodeBefore(' in model: print(cut(model, '    private func isEpisodeBefore('))
print(cut(model, '    var beforeNamed: Bool', True))
# What a reading does to a start (in the middle of publish).
print('    func followStart(_ s: TVStatus) {\n' + between(model, '            // A start this phone sent, followed through', '            // Kept for the next launch, written off') + '    }')
print('}\n@MainActor enum Thrower {')
print(cut(hand, '    static func sendStream(_')); print(cut(hand, '    static func sendPlain(_'))
print('}\n' + cut(flick, '@MainActor final class PlainOut', True) + 'extension ShelfSend {')
print(cut(flick, '    static func spot(_', True))
for f in ['    static func best(_', '    static func takeRestart(_', '    static func progress(_', '    static func episodeLine(_', '    static func body(_']: print(cut(flick, f))
print('}\nextension StremioStream {\n' + cut(flick, '    var over1080: Bool', True) + cut(flick, '    var tvStep: Int', True) + cut(flick, '    func sized(for', True) + '}\nextension TitleState {')
print(cut(page, '    var cardItem: MediaItem')); print(cut(page, '    var startOver: Bool {', True)); print(cut(page, '    private var whole: Double?', True)); print(cut(page, '    var line: String {', True)); print(cut(page, '    func resumeClock(_', True)); print(cut(page, '    static func preferred(_'))
print(cut(page, '    static func episodeOnTV(item'))
for f in ['    static func episode(_ id', '    private static func unlisted(_']: print(cut(page, f, True))
print(cut(page, '    static func resumeEpisode(item'))
for f in ['    private var hasPlayed: Bool', '    func sawOnTV(_', '    func nextOnTV(_', '    func followTV(_', '    func choose(_ e', '    func threwCard()', '    func wentOver(to', '    private func move(to']: print(cut(page, f, True))
print('}\nextension NextUp {')
print(cut(play, '    static func number(_ id', True)); print(cut(play, '    static func after(_'))
print('}')
