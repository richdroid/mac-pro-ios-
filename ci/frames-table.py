#!/usr/bin/env python3
# The frame logs (Sources/FrameLog.swift) of the Status films as one table: for each film, from FROM seconds in, how many
# frames came, how many late, the worst, and the late share, one build under another.
# Usage: frames-table.py DIR     reads DIR/frames-KIND-POSTURE-BUILD-ROUND.log; writes DIR/frames.txt.
# At rest the new build fails when over 5 % of its frames are late, or when it is no better than the build before it.
import glob, os, re, sys
d = sys.argv[1]; FROM = {'rest': 12, 'calm': 12, 'slow': 0, 'fast': 0, 'open': 0, 'back': 0}
got = {}
for f in glob.glob(f'{d}/frames-*.log'):
    m = re.match(r'frames-(\w+)-(\w+)-(\w+)-(\d+)\.log', os.path.basename(f))
    if not m: continue
    kind, posture, build, _ = m.groups(); g = got.setdefault((posture, kind), {}).setdefault(build, [0, 0, 0.0])
    for line in open(f):
        r = re.match(r'\s*([\d.]+) s\s+frames\s+(\d+)\s+late\s+(\d+)\s+worst\s+([\d.]+) ms', line)
        if r and float(r[1]) >= FROM.get(kind, 0): g[0] += int(r[2]); g[1] += int(r[3]); g[2] = max(g[2], float(r[4]))
out, bad = [], []
for (posture, kind), builds in sorted(got.items()):
    share = {b: 100 * v[1] / v[0] if v[0] else 100 for b, v in builds.items()}
    for b in ('b344', 'now', 'new'):
        if b in builds: v = builds[b]; out.append(f'{posture:9s} {kind:5s} {b:5s} frames {v[0]:6d}  late {v[1]:5d}  {share[b]:5.1f} %  worst {v[2]:7.1f} ms')
    if kind == 'rest' and 'new' in share and (share['new'] > 5 or ('now' in share and share['new'] >= share['now'])):
        bad.append(f"{posture} at rest: {share['new']:.1f} % of frames late" + (f" (before: {share['now']:.1f} %)" if 'now' in share else ''))
text = '\n'.join(out + [''] + (['FAILS: ' + x for x in bad] or ['At rest: passes in every posture filmed']))
print(text); open(f'{d}/frames.txt', 'w').write(text + '\n'); sys.exit(1 if bad else 0)
