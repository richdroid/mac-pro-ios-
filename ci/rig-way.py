# Which way a finger of the rig's took the card, from the app's hand log: up, down, side, still, none (never on it).
# The app's own places: "down rest=x,y" as it was touched, "carry card=x,y" as it went.
import re, sys
try: log = open(sys.argv[1]).read()
except Exception: log = ''
num = r'(-?[\d.]+),(-?[\d.]+)'
downs = list(re.finditer(r' down rest=' + num, log))
if not downs: print('none'); sys.exit()
x0, y0 = map(float, downs[-1].groups())
went = [(float(x), float(y)) for x, y in re.findall(r' carry card=' + num, log[downs[-1].end():])]
if any(y < y0 - 8 for _, y in went): print('up')
elif any(y > y0 + 8 for _, y in went): print('down')
elif any(abs(x - x0) > 12 for x, _ in went): print('side')
else: print('still')
