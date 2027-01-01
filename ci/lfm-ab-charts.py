# Reads the Charts films of ci/lfm-ab.sh (ab_charts): DIR/hitches-charts-WHAT-BUILDn.txt and stalls-charts-... beside it. For every press and
# drag: the longest the main thread stood still in it (0 to 0.35 s after), and once more after it (0.35 to 1.2 s); for a drag also while the
# finger was down. Then each film's longest frame, frames missed and most memory held. python3 ci/lfm-ab-charts.py DIR
import glob, os, re, statistics as st, sys

def read(h):
    t = open(h, errors="ignore").read()
    s = h.replace("hitches-", "stalls-")
    stalls = [(float(a), float(b)) for a, b in re.findall(r"^stall t ([\d.]+) ms ([\d.]+)", open(s, errors="ignore").read(), re.M)] if os.path.exists(s) else []
    head = re.search(r"missed (\d+) longest_ms (\d+) interval_ms [\d.]+ peak_mb (\d+)", t)
    rows = []
    for at, held, travel in re.findall(r"^t\s+([\d.]+) touch press ([\d.]+) s travel (\d+)", t, re.M):
        at, held, travel = float(at), float(held), int(travel)
        down = at - held
        w = lambda a, b: max([ms for x, ms in stalls if a <= x < b], default=0)
        n = lambda a, b: sum(ms for x, ms in stalls if a <= x < b)
        rows.append(dict(at=at, long=held, drag=travel > 40, held=w(down - .05, at - .02), first=w(at - .12 if travel <= 40 else at - .02, at + .35), later=w(at + .35, at + 1.2), work=n(down - .05, at + 1.2)))
    # Misses and the longest frame from the first press on, not the launch before it.
    f = [tuple(float(x) for x in q) for q in re.findall(r"^t\s+([\d.]+) frames\s+\d+ late\s+\d+ missed\s+(\d+) longest_ms\s+(\d+)", t, re.M)]
    L = lambda a, b: max([x[2] for x in f if x[0] >= a and x[0] - 1 < b], default=0)
    for q in rows: q.update(down=L(q["at"] - q["long"] - .05, q["at"] - q["long"] + .3), whole=L(q["at"] - q["long"] - .05, q["at"] + 1.2), land=L(q["at"] + .3, q["at"] + .9))
    first = float(re.search(r"^t\s+([\d.]+) touch press", t, re.M)[1]) if rows else 1e9
    f = [x for x in f if x[0] > first]
    return dict(rows=rows, missed=sum(x[1] for x in f), longest=max((x[2] for x in f), default=0), peak=int(head[3]) if head else 0)

D, runs = sys.argv[1], {}
for h in glob.glob(os.path.join(D, "hitches-charts-*.txt")):
    m = re.match(r"hitches-charts-(\w+)-([AB])(\d+)(-\w+)?\.txt", os.path.basename(h))
    if m: runs.setdefault(m[1], {}).setdefault(m[2], []).append((int(m[3]), read(h)))
# What the new build's long frames were made of, by its own word (HitchLog's "gap" lines), the longest first.
def gaps(h):
    return sorted(((int(m[2]), m[0][2:]) for m in re.finditer(r"^t\s+([\d.]+) gap (\d+) ms.*", open(h, errors="ignore").read(), re.M) if float(m[1]) > 9), reverse=True)[:6]
for what, by in sorted(runs.items()):
    print(f"\n{what}: " + ", ".join(f"{b} {len(v)} films" for b, v in sorted(by.items())))
    for b, v in sorted(by.items()):
        v = [x for _, x in sorted(v, key=lambda q: q[0])]
        r = [q for x in v for q in x["rows"]]
        if not r: print(f"  {b}: no presses read"); continue
        def said(k): x = [q[k] for q in r]; return f"median {st.median(x):4.0f} most {max(x):4.0f}"
        print(f"  {b} {len(r):3} touches | under the finger {said('held')} | at the lift {said('first')} | 0.35 to 1.2 s after {said('later')} | standing in all {said('work')} ms")
        print(f"      films: longest frame {[int(x['longest']) for x in v]} ms, missed {[int(x['missed']) for x in v]}, peak {[x['peak'] for x in v]} MB")
    # Each press's longest frame: as it comes down, and as its page lands (by the seconds they fall in).
    for k in ("down", "whole", "land"):
        m = {b: [st.median([q[k] for q in x["rows"]] or [0]) for _, x in sorted(v, key=lambda q: q[0])] for b, v in by.items()}
        al = {b: st.median([q[k] for _, x in v for q in x["rows"]] or [0]) for b, v in by.items()}
        if al.get("A") and "B" in al: print(f"    longest frame, {k:5}: A {al['A']:4.0f} B {al['B']:4.0f} ms = {al['B'] / al['A']:.0%}   rounds A {[int(x) for x in m['A']]} B {[int(x) for x in m['B']]}")
    n = min((len(x["rows"]) for v in by.values() for _, x in v), default=0)
    for i in range(n):
        cell = lambda b, k: st.median([x["rows"][i][k] for _, x in by.get(b, []) if len(x["rows"]) > i] or [0])
        print(f"    touch {i + 1:2} " + "  ".join(f"{b}: held {cell(b, 'held'):4.0f} lift {cell(b, 'first'):4.0f} after {cell(b, 'later'):4.0f}" for b in "AB"))
for h in sorted(glob.glob(os.path.join(D, "hitches-charts-again-*.txt"))):
    print(f"\nPRESSED AGAIN STRAIGHT AFTER A LANDING, {os.path.basename(h)[21:-4]}")
    for m in re.finditer(r"^t\s+([\d.]+) (touch press.*|land .*|turn page (?:answers|continuum moves).*|gap .*)", open(h, errors="ignore").read(), re.M):
        if float(m[1]) > 9: print("  " + m[0][:190])
print("\nTHE LONGEST FRAMES, AND WHAT WAS MADE IN THEM")
for h in sorted(glob.glob(os.path.join(D, "hitches-charts-*.txt"))):
    for _, l in gaps(h): print(f"  {os.path.basename(h)[15:-4]}: {l}")
