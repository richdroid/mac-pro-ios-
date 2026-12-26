#!/usr/bin/env python3
# One length per kind of move, none shorter.
# Reads the TV app's sources and fails where the same move is asked for with two lengths or curves. It knows only the
# moves named here; a new one is added with its rule.   python3 ci/motion-check.py [SOURCES_DIR]
import glob, os, re, sys
src = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'TVApp', 'Sources')
text = {os.path.basename(f): open(f).read() for f in glob.glob(src + '/*.swift')}
bad = []
def code(s): return '\n'.join(l for l in s.split('\n') if not l.lstrip().startswith('//'))
def uses(pattern, only=None):
    # (file, the animation asked for) of every withAnimation(...) { ...pattern... } on one line.
    out = []
    for f, s in text.items():
        if only and f != only: continue
        for l in code(s).split('\n'):
            for m in re.finditer(r'withAnimation\(((?:[^()]|\((?:[^()]|\([^()]*\))*\))*)\)\s*\{[^{}]*' + pattern, l): out.append((f, m.group(1).replace(' ', '')))
    return out
def one(name, pattern, want=None, least=1, only=None):
    got = uses(pattern, only)
    kinds = sorted(set(a for _, a in got))
    if len(got) < least: bad.append('%s: only %d places found, %d expected (the rule no longer matches the code)' % (name, len(got), least))
    if len(kinds) > 1 or (want and kinds and kinds != [want]): bad.append('%s: %s' % (name, ', '.join('%s in %s' % (a, f) for f, a in got)))
# Up next opens and closes on its own spring, from every key.
for f, a in uses(r'showing\.on\b'):
    if not a.endswith('queueSpring'): bad.append('Up next opened or closed with %s in %s' % (a, f))
if len(uses(r'showing\.on\b')) < 5: bad.append('Up next: fewer places than expected open or close it')
# The queue: its lengths are named once, and nowhere else in its file.
q = code(text['TVQueue.swift'])
if 'enum QueueMotion' not in q: bad.append('the queue has no QueueMotion: its lengths are asked for place by place')
else:
    named = q[q.index('enum QueueMotion'):]; named = named[:named.index('\n}') + 2]
    if re.search(r'\.snappy|\.spring\(', q.replace(named, '')): bad.append('the queue asks for a length of its own outside QueueMotion')
# A start leaving the lip.
one('a start leaving the lip', r'\bstarting = nil', '.easeOut(duration:0.3)', 3)
# A title's details landing.
one("a title's details landing", r'\b(seriesInfo|info) = i\b', '.easeOut(duration:0.25)', 4)
# The note under a TV setting leaving.
one('a TV setting note leaving', r'\bnote = nil', None, 2, only='TVManage.swift')
if bad:
    print('\n'.join('FAIL ' + b for b in bad)); sys.exit(1)
print('motion: 5 rules hold')
