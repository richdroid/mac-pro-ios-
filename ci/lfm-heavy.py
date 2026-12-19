#!/usr/bin/env python3
# Rotation's heaviest stacks from an `xctrace export` of a Time Profiler run (the time-profile table), as text for the
# release (run 165 review: launch black, fold stalls and the open-flat Start → now playing wait could not be named from
# the app's own main-thread sampler alone; this Mac can't profile, CI can). Streamed, so a big export never sits in memory.
# Usage: lfm-heavy.py EXPORT.xml [PROCESS-SUBSTRING] [TOP]
# Prints: the samples by thread; the TOP frames by inclusive weight over every thread of the process (self weight beside);
# the main thread's busy stretches over 100 ms; the 30 heaviest main-thread stacks (leaf first, 24 frames).
import sys, xml.etree.ElementTree as ET
from collections import Counter, defaultdict

path = sys.argv[1]
want = sys.argv[2] if len(sys.argv) > 2 else 'LastFM'
top = int(sys.argv[3]) if len(sys.argv) > 3 else 200
cache = {}

def val(e):
    r = e.get('ref')
    if r is not None: return cache.get(r)
    t = e.tag
    if t in ('backtrace', 'tagged-backtrace'):
        v = []
        for f in e.iter('frame'):
            fr = f.get('ref')
            if fr is not None: v.append(cache.get(fr, '?'))
            else:
                n = f.get('name') or f.get('addr') or '?'
                if f.get('id') is not None: cache[f.get('id')] = n
                v.append(n)
        v = tuple(v)
    elif t in ('weight', 'sample-time'):
        try: v = int(e.text or 0)
        except ValueError: v = 0
    else:
        v = e.get('fmt', '') or (e.text or '')
    if e.get('id') is not None: cache[e.get('id')] = v
    return v

incl = Counter(); selfw = Counter(); bythread = Counter(); stacks = Counter()
main = []
total = 0; rows = 0; t0 = None
ctx = ET.iterparse(path, events=('start', 'end'))
root = None
for ev, e in ctx:
    if ev == 'start':
        if root is None: root = e
        continue
    if e.tag != 'row': continue
    rows += 1
    t = th = pr = None; w = 1_000_000; bt = ()
    for c in e:
        v = val(c)
        # Ids defined inside a column (a thread's process, a frame's binary) are referred to by later rows.
        for d in c.iter():
            i = d.get('id')
            if i is not None and i not in cache: cache[i] = d.get('fmt', '') or d.get('name', '') or (d.text or '')
        if c.tag == 'sample-time': t = v
        elif c.tag == 'thread': th = v or ''
        elif c.tag == 'process': pr = v or ''
        elif c.tag == 'weight': w = v or w
        elif c.tag in ('backtrace', 'tagged-backtrace'): bt = v or ()
        else:
            b = c.find('.//backtrace')
            if b is not None and not bt: bt = val(b) or ()
    e.clear()
    if root is not None: root.clear()
    if want and pr is not None and want not in pr and want not in (th or ''): continue
    if not bt: continue
    total += w
    bythread[(th or '?')[:90]] += w
    for n in set(bt): incl[n] += w
    selfw[bt[0]] += w
    if th and ('main' in th.lower() or 'Main Thread' in th):
        stacks[bt[:24]] += w
        if t is not None: main.append((t, w))

ms = lambda w: w / 1e6
print(f'{path}: {rows} rows, {total / 1e6:.0f} ms of samples in processes matching "{want}"')
if not total: sys.exit()
print('\n-- by thread (ms)')
for k, v in bythread.most_common(12): print(f'{ms(v):9.0f}  {k}')
print(f'\n-- top {top} frames by inclusive weight, all threads (ms incl, ms self, % of samples)')
for n, v in incl.most_common(top): print(f'{ms(v):9.0f} {ms(selfw[n]):8.0f} {100 * v / total:5.1f}%  {n[:220]}')
if main:
    main.sort(); base = main[0][0]
    runs, cur = [], [main[0]]
    for a, b in zip(main, main[1:]):
        if b[0] - a[0] <= 3_000_000: cur.append(b)
        else: runs.append(cur); cur = [b]
    runs.append(cur)
    print('\n-- main thread busy over 100 ms (start s from first sample : ms)')
    print('  '.join(f'{(r[0][0] - base) / 1e9:.2f}:{(r[-1][0] - r[0][0]) / 1e6:.0f}' for r in runs if r[-1][0] - r[0][0] > 100e6) or 'none')
print('\n-- heaviest main-thread stacks (ms, leaf first)')
for st, v in stacks.most_common(30):
    print(f'\n{ms(v):7.0f} ms')
    for n in st: print(f'          {n[:200]}')
