#!/usr/bin/env python3
# The bisect of See all's first push (fix round 5): for every swipe log given, each push's time from asked to landed and
# the longest main-thread turn inside it. Usage: pins-bisect.py bisect-*.txt
import sys, re, os
print("%-34s %8s %8s %8s %8s  %s" % ("log", "p1 land", "p1 busy", "p2 land", "p2 busy", "counts"))
for f in sys.argv[1:]:
    rows = []
    for line in open(f, errors="replace"):
        m = re.match(r"([\d.]+) (.*)", line.rstrip())
        if m: rows.append((float(m.group(1)), m.group(2)))
    out = []; counts = ""
    for n in (1, 2):
        t0 = next((t for t, s in rows if s.startswith("bisect: push %d asked" % n)), None)
        t1 = next((t for t, s in rows if s.startswith("bisect: push %d landed" % n)), None)
        if t0 is None and n == 1:
            # The film's pose (pinsedit): the page's own marks.
            t0 = next((t for t, s in rows if s == "pins: push asked"), None)
            t1 = next((t for t, s in rows if s == "pins: push landed"), None)
        if t0 is None or t1 is None: out += ["-", "-"]; continue
        busy = [int(re.search(r"(\d+) ms", s).group(1)) for t, s in rows if t0 <= t <= t1 + 0.05 and s.startswith("main busy")]
        out += ["%.0f" % ((t1 - t0) * 1000), str(max(busy) if busy else 0)]
        counts = next((s.split("landed ")[1] for t, s in rows if s.startswith("bisect: push %d landed" % n)), "")
    print("%-34s %8s %8s %8s %8s  %s" % (os.path.basename(f).replace(".txt", ""), *out, counts))
