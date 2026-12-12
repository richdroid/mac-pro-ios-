# Branch CI only (chumby-ringfix-1212): from a devicehubctl tree dump, the point 4 pt inside the left edge and 6 pt above
# the bottom of the Lock Screen card's Snooze key touch, as normalized "x y" for devicehubctl drag. The key's face is
# found by its label; its touch reaches 16 pt left of the face and 14 pt below it (RingKeys.reach).
import re, sys
text = open(sys.argv[1], errors="ignore").read()
for line in text.splitlines():
    if "Snooze" not in line:
        continue
    n = [float(v) for v in re.findall(r"-?\d+(?:\.\d+)?", line)]
    if len(n) >= 4:
        x, y, w, h = n[-4:]
        print(line, file=sys.stderr)
        break
else:
    sys.exit("no Snooze line")
# screen size: the largest frame in the dump
frames = [[float(v) for v in re.findall(r"-?\d+(?:\.\d+)?", l)][-4:] for l in text.splitlines() if len(re.findall(r"-?\d+(?:\.\d+)?", l)) >= 4]
SW = max(f[0] + f[2] for f in frames); SH = max(f[1] + f[3] for f in frames)
px, py = x - 16 + 4, y + h + 14 - 6
print(f"{px / SW:.4f} {py / SH:.4f}")
