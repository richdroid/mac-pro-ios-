# Reads the taps of ci/lfm-ab.sh (DIR/POSTURE-SCENE-N-BUILD.txt): for each build the time until the tapped page moves, until it is
# at rest, and the frames missed in the opening; the first two of each left out. python3 ci/lfm-ab.py DIR
import glob, os, random, re, statistics as st, sys

def peak(t):
    m = re.findall(r"peak_mb (\d+)", t)
    return int(m[-1]) if m else None

# Back by a tap, and the first tap of a launch: from the finger's lift to the first motion, to when the page that comes begins to be
# seen, the frames missed in the 3 s after, and the most memory held.
def read_other(t, what):
    k = "back" if what == "back" else "(?:hub|page)"
    m = re.search(rf"^t\s+([\d.]+) turn {k} (?:out at tap|first motion)", t, re.M)
    mv = re.search(rf"turn {k} [^\n]*?moves at (\d+) ms", t)
    if not m or not mv: return None
    tap = float(m[1])
    a = re.search(rf"turn {k} first motion with the render server (\d+) ms after the lift", t)
    s = re.findall(r"^t\s+([\d.]+) touch press [\d.]+ s travel \d+ fingers \d+ stall ([\d.]+) s", t, re.M)
    s = [float(b) for x, b in s if abs(float(x) - tap) < 0.6]
    f = [tuple(float(x) for x in q) for q in re.findall(r"^t\s+([\d.]+) frames\s+(\d+) late\s+(\d+) missed\s+(\d+) longest_ms\s+(\d+)", t, re.M)]
    f = [x for x in f if tap < x[0] <= tap + 3.05]
    q = re.search(r"load \{ ([\d.]+)", t)
    return {"lift": int(a[1]) if a else None, "moves": int(mv[1]), "stall": round(s[-1] * 1000) if s else None, "at": tap,
            "missed": sum(x[3] for x in f), "longest": max((x[4] for x in f), default=0), "peak": peak(t), "load": float(q[1]) if q else None}

def read(p):
    t = open(p, errors="ignore").read()
    what = os.path.basename(p).split("-")[1]
    if what == "back" or what.startswith("first"): return read_other(t, what)
    m = re.search(r"^t\s+([\d.]+) turn page tap", t, re.M)
    if not m: return None
    tap, r = float(m[1]), {}
    a = re.search(r"turn page answers at (\d+) ms", t)
    mv = re.search(r"turn page (continuum )?moves at (\d+) ms.*?cpu (\d+) ms", t)
    if not mv: return None
    r["answers"] = int(a[1]) if a else None
    r["moves"], r["cpu"] = int(mv[2]), int(mv[3])
    # At rest: the page's own growing or turn (350 ms) after it came in.
    i = re.search(r"turn page (?:page in|cover in at \d+ ms, with its title; the rest of the page) at (\d+) ms", t)
    r["rest"] = (int(i[1]) if i else int(mv[2])) + 350
    g = re.search(r"^t\s+([\d.]+) turn title lands", t, re.M)
    r["title"] = round((float(g[1]) - tap) * 1000) if g else None
    f = [tuple(float(x) for x in q) for q in re.findall(r"^t\s+([\d.]+) frames\s+(\d+) late\s+(\d+) missed\s+(\d+) longest_ms\s+(\d+)", t, re.M)]
    f = [x for x in f if tap < x[0] <= tap + 3.05]
    r["late"], r["missed"], r["longest"] = sum(x[2] for x in f), sum(x[3] for x in f), max((x[4] for x in f), default=0)
    q = re.search(r"load \{ ([\d.]+)", t); r["load"] = float(q[1]) if q else None
    r["peak"] = peak(t)
    return r

D, skip = sys.argv[1], 2
runs = {}
for p in glob.glob(os.path.join(D, "*-*-*-[AB].txt")):
    pos, scene, n, b = os.path.basename(p)[:-4].split("-")
    runs.setdefault((pos, scene), {}).setdefault(int(n), {})[b] = read(p)
for (pos, scene), rounds in sorted(runs.items()):
    print(f"\n{pos} {scene}: " + ", ".join(f"{b} {sum(1 for n, r in rounds.items() if n > skip and r.get(b))} read of {sum(1 for n in rounds if n > skip)}" for b in "AB"))
    for k in ("answers", "lift", "stall", "at", "moves", "rest", "title", "cpu", "late", "missed", "longest", "peak", "load"):
        v = {b: [r[b][k] for n, r in sorted(rounds.items()) if n > skip and r.get(b) and r[b].get(k) is not None] for b in "AB"}
        if min(map(len, v.values())) < 3: continue
        def said(x):
            q = st.quantiles(x, n=4); return f"median {st.median(x):7.1f}  middle half {q[0]:.0f}-{q[2]:.0f}  all {min(x):.0f}-{max(x):.0f}"
        # The difference of the medians, with 95 % of what drawing the rounds again would give.
        pair = [(r["A"][k], r["B"][k]) for n, r in sorted(rounds.items()) if n > skip and r.get("A") and r.get("B") and None not in (r["A"].get(k), r["B"].get(k))]
        if len(pair) < 3: continue
        random.seed(1); d = sorted(st.median(b for _, b in s) - st.median(a for a, _ in s) for s in ([random.choice(pair) for _ in pair] for _ in range(4000)))
        print(f"  {k:8} A {said(v['A'])}\n  {'':8} B {said(v['B'])}\n  {'':8} B - A {st.median(v['B']) - st.median(v['A']):+.1f} ({d[100]:+.0f} to {d[3899]:+.0f}), pair by pair {st.median(b - a for a, b in pair):+.1f}, B slower in {sum(b > a for a, b in pair)} of {len(pair)}")
