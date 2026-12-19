#!/usr/bin/env python3
# Rotation's heaviest stacks from an `xctrace export` of a Time Profiler run (the time-profile table), as text for the
# release (run 165 review: launch black, fold stalls and the open-flat Start → now playing wait could not be named from
# the app's own main-thread sampler alone; this Mac can't profile, CI can). Streamed, so a big export never sits in memory.
# Usage: lfm-heavy.py EXPORT.xml [PROCESS-SUBSTRING] [TOP]
# Prints: the samples by thread; the TOP frames by inclusive weight over every thread of the process (self weight beside);
# the main thread's stall windows (busy stretches over 250 ms: each one's heaviest stacks, and the frames that fill it,
# the app's own first); the main thread's busy stretches over 100 ms; the 30 heaviest main-thread stacks (leaf first).
import sys, xml.etree.ElementTree as ET
from collections import Counter, defaultdict

path = sys.argv[1]
# The process is named by its display name, Rotation (probe 170: filtering on LastFM kept nothing).
want = sys.argv[2] if len(sys.argv) > 2 else 'Rotation'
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
buckets = defaultdict(Counter)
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
    if t is not None:
        tag = 'main' if th and 'Main Thread' in th else ('t' + th.split('(')[1].split(')')[0] if th and '(' in th else '?')
        if any('StallSampler' in f for f in bt): tag = 'SAMPLER'
        buckets[t // 250_000_000][tag] += w
    for n in set(bt): incl[n] += w
    selfw[bt[0]] += w
    if th and ('main' in th.lower() or 'Main Thread' in th):
        stacks[bt[:24]] += w
        if t is not None: main.append((t, w, bt))

ms = lambda w: w / 1e6
print(f'{path}: {rows} rows, {total / 1e6:.0f} ms of samples in processes matching "{want}"')
if not total: sys.exit()
print('\n-- by thread (ms)')
for k, v in bythread.most_common(12): print(f'{ms(v):9.0f}  {k}')
# Who ran, every 250 ms: the main thread is often blocked rather than busy in a stall (off the CPU, so absent from its
# busy stretches), and what ran beside it says why (probe 170: the app's own stall sampler, in dladdr, while main waited).
if buckets:
    b0 = min(buckets)
    print('\n-- on-CPU ms per 250 ms (s from first sample: thread=ms, top 4)')
    for k in sorted(buckets):
        row = buckets[k]
        if sum(row.values()) < 60e6: continue
        print(f'{(k - b0) * 0.25:6.2f}  ' + '  '.join(f'{n}={v / 1e6:.0f}' for n, v in row.most_common(4)))
print(f'\n-- top {top} frames by inclusive weight, all threads (ms incl, ms self, % of samples)')
for n, v in incl.most_common(top): print(f'{ms(v):9.0f} {ms(selfw[n]):8.0f} {100 * v / total:5.1f}%  {n[:220]}')
runs = []
if main:
    main.sort(key=lambda r: r[0]); base = main[0][0]
    cur = [main[0]]
    for a, b in zip(main, main[1:]):
        if b[0] - a[0] <= 3_000_000: cur.append(b)
        else: runs.append(cur); cur = [b]
    runs.append(cur)
    print('\n-- main thread busy over 100 ms (start s from first sample : ms)')
    print('  '.join(f'{(r[0][0] - base) / 1e9:.2f}:{(r[-1][0] - r[0][0]) / 1e6:.0f}' for r in runs if r[-1][0] - r[0][0] > 100e6) or 'none')
    # The stall windows: what the main thread ran through each stretch over 250 ms, longest first (up to 8).
    app = want.lower()
    stalls = sorted((r for r in runs if r[-1][0] - r[0][0] > 250e6), key=lambda r: r[0][0] - r[-1][0])[:8]
    for r in stalls:
        sw = Counter(); fw = Counter(); tot = 0
        for _, w, bt in r:
            tot += w; sw[bt[:30]] += w
            for n in set(bt): fw[n] += w
        print(f'\n== stall at {(r[0][0] - base) / 1e9:.2f} s, {(r[-1][0] - r[0][0]) / 1e6:.0f} ms long, {tot / 1e6:.0f} ms sampled')
        print('-- frames in it (ms incl), the app\'s own and SwiftUI/UIKit/CA/ImageIO/dyld first')
        key = lambda kv: (0 if any(x in kv[0] for x in ('LastFM', 'LFM', 'Rotation', '$s7LastFM')) else 1, -kv[1])
        hot = [kv for kv in fw.items() if kv[1] >= tot * 0.03]
        for n, v in sorted(hot, key=key)[:45]: print(f'{ms(v):8.0f} {100 * v / tot:5.1f}%  {n[:200]}')
        print('-- heaviest stacks in it (leaf first)')
        for st, v in sw.most_common(5):
            print(f'\n{ms(v):7.0f} ms')
            for n in st: print(f'          {n[:200]}')
print('\n-- heaviest main-thread stacks (ms, leaf first)')
for st, v in stacks.most_common(30):
    print(f'\n{ms(v):7.0f} ms')
    for n in st: print(f'          {n[:200]}')
