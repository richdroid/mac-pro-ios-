# The words of two builds' stills against each other (ci/lfm-layout.sh).
# find WORDS < words: where they stand, the topmost, as "x y" (the middle of them). compare WORDS.tsv MEANT.txt: exit 1 when something differs
# that isn't meant to, 2 when a page's headings stand in another order. MEANT.txt: STILL (a pattern) <tab> A, B or AB <tab> WORD (a pattern) <tab> reason.
import collections, difflib, fnmatch, os, re, sys

def read(lines):
    out = collections.OrderedDict()
    for l in lines:
        p = l.rstrip("\n").split("\t")
        if len(p) < 4: continue
        x, y, w, h = map(float, p[2].split())
        out.setdefault(p[0], []).append(dict(t=p[1], x=x, y=y, w=w, h=h, n=int(p[3])))
    return out
def plain(t): return re.sub(r"[^a-z0-9#%]", "", t.lower())

if sys.argv[1] == "find":
    want = [plain(w) for w in sys.argv[2].split()]
    words = [w for v in read(sys.stdin).values() for w in v if plain(w["t"])]
    hits = []
    for i in range(len(words) - len(want) + 1):
        run = words[i:i + len(want)]
        if all(plain(a["t"]) == b for a, b in zip(run, want)) and max(abs(a["y"] - run[0]["y"]) for a in run) < 0.02: hits.append(run)
    if hits:
        r = min(hits, key=lambda r: round(r[0]["y"], 2))
        a, b = r[0], r[-1]
        print("%.4f %.4f" % ((a["x"] + b["x"] + b["w"]) / 2, sum(w["y"] + w["h"] / 2 for w in r) / len(r)))
    sys.exit(0)

words = read(open(sys.argv[2]))
meant = [l.rstrip("\n").split("\t") for l in open(sys.argv[3]) if l.strip() and not l.startswith("#")]
def is_meant(still, b, w):
    for m in meant:
        if fnmatch.fnmatch(still, m[0]) and b in m[1] and re.fullmatch(m[2], plain(w["t"])): return m[3]
HEAD = re.compile(r"(artists|albums|songs|plays|listening|top|collage|size|any|time|report|share|show|all|the|vs|week|weeks|last|days?|months?|year|charts|new|entries|of|by|world|worlds)$")
stills = collections.OrderedDict()
for f, v in words.items():
    m = re.match(r"(.*)\.([AB])\.png$", os.path.basename(f))
    if m: stills.setdefault(m[1], {})[m[2]] = v
faults, moved, seen = 0, False, collections.Counter()

# The headings of each page in order, top to foot.
pages = collections.OrderedDict()
for s, by in stills.items():
    m = re.match(r"(\w+)\.page-(\w+)-", s)
    if m: pages.setdefault((m[1], m[2]), []).append((s, by))
def heads(ss, b):
    out = []
    for s, by in ss:
        # Words that stand on one line, by their middles (the reader's own lines break differently from still to still); open flat, each
        # column's for itself.
        rows = []
        for w in sorted((w for w in by.get(b, []) if plain(w["t"]) and not (is_meant(s, b, w) or "").startswith("the key")), key=lambda w: w["y"] + w["h"] / 2):
            if rows and w["y"] + w["h"] / 2 - rows[-1][0]["y"] - rows[-1][0]["h"] / 2 < 0.013: rows[-1].append(w)
            else: rows.append([w])
        runs = []
        for r in rows:
            r.sort(key=lambda w: w["x"]); runs.append([r[0]])
            for w in r[1:]:
                if w["x"] - runs[-1][-1]["x"] - runs[-1][-1]["w"] > 0.13: runs.append([w])
                else: runs[-1].append(w)
        for r in runs:
            t = " ".join(plain(w["t"]) for w in r)
            if t and all(HEAD.fullmatch(p) or re.fullmatch(r"\d+", p) for p in t.split()) and re.search("[a-z]", t) and t not in ("new",):
                t = re.sub(r"\d+", "#", t)
                if t not in out[-14:]: out.append(t)
    return out
for (p, k), ss in pages.items():
    a, b = heads(ss, "A"), heads(ss, "B")
    print(f"HEADINGS {p} {k} " + ("the same" if a == b else "DIFFERENT") + "\n  A " + " | ".join(a) + "\n  B " + " | ".join(b))
    if a != b: faults += 1; moved = True

# Every word's place and size. What scrolls may stand a little higher or lower as a whole (two drags are never quite the same).
for s, by in stills.items():
    if len(by) < 2: print(f"ONLY ONE OF {s}"); faults += 1; continue
    norm = lambda v: [dict(w, k=re.sub(r"\d+", "#", plain(w["t"]))) for w in v if plain(w["t"]) and not re.fullmatch(r"\d{1,2}:\d\d", w["t"]) and len(plain(w["t"])) > 1]
    A, B = norm(by["A"]), norm(by["B"])
    near = [(b["y"] - a["y"]) for a in A for b in B if a["t"] == b["t"] and len(a["k"]) > 3 and abs(a["x"] - b["x"]) < 0.01 and abs(a["y"] - b["y"]) < 0.2]
    dy = max(near, key=lambda d: sum(abs(d - e) < 0.004 for e in near), default=0)
    left = list(B); lost = []
    for a in A:
        ok = [b for b in left if (a["k"] == b["k"] or difflib.SequenceMatcher(None, a["k"], b["k"]).ratio() > 0.74) and abs(a["x"] - b["x"]) < 0.02 and min(abs(b["y"] - a["y"]), abs(b["y"] - a["y"] - dy)) < 0.009]
        if not ok: lost.append(("A", a)); continue
        b = min(ok, key=lambda b: abs(b["y"] - a["y"] - dy) + abs(a["x"] - b["x"])); left.remove(b)
        if max(a["h"], b["h"]) / max(min(a["h"], b["h"]), 1e-6) > 1.17 and len(a["k"]) > 3 and abs(a["h"] - b["h"]) > 0.0035: lost.append(("size", dict(a, t=a["t"] + f" {a['h']:.4f} and {b['h']:.4f} high", b=b)))
    lost += [("B", b) for b in left]
    said = []
    for b, w in lost:
        why = is_meant(s, b, w) if b != "size" else None
        # What may move along its row may not leave it.
        if why and why.startswith("moved") and not any(plain(v["t"]) == plain(w["t"]) and min(abs(v["y"] - w["y"]), abs(abs(v["y"] - w["y"]) - abs(dy))) < 0.009 for v in by["B" if b == "A" else "A"]): why = None
        if why: seen[why] += 1; continue
        edge = b != "size" and abs(dy) > 0.0005 and (w["y"] < 0.34 + abs(dy) or w["y"] > 0.93 - abs(dy))
        if edge or (b != "size" and (w["y"] > 0.955 or w["y"] < 0.012)): continue
        said.append(f"{'size' if b == 'size' else 'only in ' + b} \"{w['t']}\" at {w['x']:.3f},{w['y']:.3f}")
    print(f"{s}: " + (f"{len(said)} DIFFERENT (scrolled {dy:+.3f})\n    " + "\n    ".join(said[:30]) if said else "the same" + (f" (scrolled {dy:+.3f})" if abs(dy) > 0.002 else "")))
    if said: faults += 1
for r, n in seen.items(): print(f"MEANT {n} words: {r}")
print(f"LAYOUT {'AS BEFORE' if not faults else str(faults) + ' TO EXPLAIN'}")
sys.exit(2 if moved else 1 if faults else 0)
