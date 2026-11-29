#!/usr/bin/env python3
# Home back at its start after a size change (audit 2026-11-28, run 94: after a turn or a fold home rested 22-42 pt to the
# left for good). For each posture film of home, its last still against its own first still at rest (same mock clock, so
# the live tiles may differ but the title and headers do not): the horizontal shift of the title band and of the section
# headers, in points. Over 2 pt fails. Writes dist/home-offset.txt. Usage: home-offset.py DIST NAME...
import sys, os
try:
    from PIL import Image
    import numpy as np
except Exception as e:
    print(f"home-offset: no PIL/numpy ({e})"); sys.exit(0)
dist, names = sys.argv[1], sys.argv[2:]
out = []
def shift(a, b, y0, y1):
    H, W = a.shape
    A = a[int(H*y0):int(H*y1)].mean(0); B = b[int(H*y0):int(H*y1)].mean(0)
    span = W // 4
    best = min(range(-span, span + 1), key=lambda s: np.abs(A[max(0, s):W + min(0, s)] - B[max(0, -s):W - max(0, s)]).mean())
    return best
for n in names:
    shots = sorted([f for f in os.listdir(dist) if f.startswith(f"lfm-{n}-") and f.endswith(".png") and f[len(n)+5:-4].isdigit()],
                   key=lambda f: int(f[len(n)+5:-4]))
    end = os.path.join(dist, f"lfm-{n}-end.png")
    if not shots or not os.path.exists(end): out.append(f"{n} NO STILLS"); continue
    b = np.asarray(Image.open(end).convert('L')).astype(float)
    # The first still that shows something of the same shape: a display still dark (the inner display while folded, or
    # before the app has drawn on it) is no reference (run 95: posture-unfold-home-4 was black and read as a 162 pt shift).
    pick = None
    for f in shots:
        a = np.asarray(Image.open(os.path.join(dist, f)).convert('L')).astype(float)
        if a.shape == b.shape and a.mean() > 20: pick = f; break
    if pick is None: out.append(f"{n} NO REFERENCE STILL"); continue
    shots = [pick]
    if a.shape != b.shape: out.append(f"{n} SIZE {a.shape} vs {b.shape} ({shots[0]})"); continue
    scale = 3.0
    t = shift(a, b, 0.02, 0.14) / scale; h = shift(a, b, 0.14, 0.22) / scale
    ok = abs(t) <= 2 and abs(h) <= 2
    out.append(f"{n} {'OK' if ok else 'FAIL'} title {t:+.1f} pt, headers {h:+.1f} pt ({shots[0]} vs end)")
open(os.path.join(dist, "home-offset.txt"), "w").write("\n".join(out) + "\n")
print("\n".join(out))
