#!/usr/bin/env python3
# Two sets of pictures of the same screen at rest, from two builds: the pages must be the same picture.
# Usage: still-diff.py NAME NOW.png[,NOW2.png...] NEW.png[,NEW2.png...]
# Each picture is taken a few times (the Live dot beats every 10 s), so the closest pair counts. Fails (exit 1) when any
# value of any pixel differs by more than 2 of 255: that much is the rounding of a line drawn once and kept, against drawn
# each frame, and no eye or screen shows it. Says how many differ, by how much and where.
import subprocess, sys, struct, tempfile, os
LIMIT = 2
def read(png):
    t = tempfile.mktemp(suffix='.bmp')
    subprocess.run(['sips', '-s', 'format', 'bmp', png, '--out', t], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    b = open(t, 'rb').read(); os.unlink(t)
    off = struct.unpack('<I', b[10:14])[0]; w, h = struct.unpack('<ii', b[18:26]); bits = struct.unpack('<H', b[28:30])[0]
    step = bits // 8; row = (w * step + 3) // 4 * 4; up = h > 0; h = abs(h)
    return w, h, step, [b[off + (h - 1 - y if up else y) * row:][:w * step] for y in range(h)]
def diff(a, b):
    if a[:3] != b[:3]: return None
    w, h, step, _ = a; n = over = worst = 0; box = [w, h, -1, -1]
    for y, (p, q) in enumerate(zip(a[3], b[3])):
        if p == q: continue
        for i, (u, v) in enumerate(zip(p, q)):
            d = abs(u - v)
            if not d: continue
            n += 1; worst = max(worst, d)
            if d > LIMIT:
                over += 1; x = i // step
                box = [min(box[0], x), min(box[1], y), max(box[2], x), max(box[3], y)]
    return over, worst, n, box
name, now, new = sys.argv[1], [read(p) for p in sys.argv[2].split(',')], [read(p) for p in sys.argv[3].split(',')]
best = None
for a in now:
    for b in new:
        d = diff(a, b)
        if d and (best is None or d < best): best = d
if best is None: print(f'{name}: the pictures are of different sizes, {now[0][:2]} and {new[0][:2]}'); sys.exit(1)
over, worst, n, box = best
if over: print(f'{name}: DIFFERS: {over} values by more than {LIMIT} of 255 (most {worst}), inside x {box[0]}-{box[2]}, y {box[1]}-{box[3]} of {now[0][0]}x{now[0][1]}'); sys.exit(1)
print(f'{name}: the same ({n} values off by {worst} of 255 at most)')
