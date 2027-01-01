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
for b in bad: print("FAILED:", b)
if bad: sys.exit(1)
print("Charts' page: in its order, its posture told")
