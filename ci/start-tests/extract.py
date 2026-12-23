#!/usr/bin/env python3
# Round 35: the app's own functions, cut out of its sources word for word, so a test runs the call and not only the rule it
# asks (round 34's rule for an old yes was right and tested, and the call handed it the wrong word: a film he had stopped
# started again). Usage: extract.py SOURCES_DIR > Extracted.swift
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
flick, hand, model, page, play = read('TVFlick'), read('TVHand'), read('TVModel'), read('TVTitlePage'), read('TVPlayback')
print('import Foundation\nimport CoreGraphics\nimport QuartzCore')
print('extension TVModel {')
print(cut(flick, '    func startStream(item: MediaItem'))
for f in ['    func isOnTV(_', '    func isOn(imdb', '    func isPlayingOnTV(_']: print(cut(model, f))
print(cut(model, '    private func names(_'))
for f in ['    func isOtherStream(_', '    private func settleFailure(_']: print(cut(model, f, True))
print('}\n@MainActor enum Thrower {')
print(cut(hand, '    static func sendStream(_'))
print('}\nextension ShelfSend {')
for f in ['    static func takeRestart(_', '    static func progress(_', '    static func episodeLine(_', '    static func body(_']: print(cut(flick, f))
print('}\nextension TitleState {')
print(cut(page, '    static func episodeOnTV(item'))
for f in ['    static func episode(_ id', '    private static func unlisted(_']: print(cut(page, f, True))
print(cut(page, '    static func resumeEpisode(item'))
print('}\nextension NextUp {')
print(cut(play, '    static func number(_ id', True)); print(cut(play, '    static func after(_'))
print('}')
