# A stretch's page in Charts keeps its order and is told its posture, never reads it: inside a Windows 8 hub's section the posture reads
# "not panes" and inside the pager the width is the phone's own, so a page that asks there lays itself out wrongly (628e30b2: the small
# figures went above the list, and open flat they were gone). Fails on that commit.
import re, sys
t = open(sys.argv[1]).read()
m = re.search(r"struct StretchPage: View.*?\n}\n", t, re.S)
assert m, "no StretchPage"
page = re.sub(r"//[^\n]*", "", m[0])
bad = [f"StretchPage reads {k} from where it stands" for k in ("paneLayout", "pageWidth") if re.search(r"@Environment\(\\\.%s\)" % k, page)]
whole = re.search(r"case \.whole:(.*?)case \.figures:", page, re.S)
parts = [(n, whole[1].find(n)) for n in ("lead(", "list(", "smallFigures(", "collage(")] if whole else []
if not whole or any(i < 0 for _, i in parts) or [i for _, i in parts] != sorted(i for _, i in parts):
    bad.append("a stretch's page isn't figures, list, small figures, collage: " + str(parts))
# A chart is put in its place with its page told, and the page listens (runs 288 and 291: a page left on its empty ranks, its chart there).
code = re.sub(r"//[^\n]*", "", t)
puts = re.findall(r"^.*\bc\.hit = hit.*$", code, re.M)
if len(puts) != 2 or any("told.came(ck)" not in p for p in puts): bad.append("a chart is put in its place and its page isn't told: " + str(puts))
if ".modifier(Hears(told: m.told" not in page: bad.append("a stretch's page doesn't listen for its chart")
for b in bad: print("FAILED:", b)
if bad: sys.exit(1)
print("Charts' page: in its order, its posture told, listening for its chart")
