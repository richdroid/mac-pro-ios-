#!/usr/bin/env python3
# Round 34: the title page must open on the episode that was chosen, and stay on it (gate A on r33: Episode 3 tapped, the
# page said S1 E2, the one the TV had on; the next-episode key did the same). Read from the app's swipe log of one film:
#   "row tapped S1 E3"                the row the finger landed on, in the Remote's episodes
#   "title asked: S1 E3, chosen"      the page asked for, and whether he chose that episode or tapped a show's card
#   "title page says S1 E3"           the line the page itself draws, each time it changes
# Usage: title-asked.py NAME [SAYS [TVGOESTO]]
#   SAYS      the lines the last page must have said, in order ("S1 E2,S1 E3" for a show's own card that follows the TV)
#   TVGOESTO  the episode the TV must have gone on to while that page was open ("1:4"), or the film proves nothing
# Prints one line per fault (into PROBLEMS.txt), nothing when all is well or the film opened no page.
import re, sys

name = sys.argv[1]
want = [s for s in (sys.argv[2] if len(sys.argv) > 2 else '').split(',') if s]
goes = sys.argv[3] if len(sys.argv) > 3 else ''
# The key for the episode after S1 E2. (A row tapped in the Remote's list is whichever row a finger can reach in that posture:
# the page is held to the row the app says was tapped, never to a fixed one; open upright it is Episode 4.)
if not want and name.startswith('next-back-'): want = ['S1 E3']
taps = name.startswith('eprow-tap-')
def read(path):
    try: return open(path).read().splitlines()
    except Exception: return []
log = read('dist/tv-%s-swipe.log' % name)
out = []
asks = [(i, m.group(1), bool(m.group(2))) for i, l in enumerate(log) for m in [re.search(r' title asked: (.*?)(, chosen)?$', l)] if m]
if (want or taps) and not asks: out.append('no title page was asked for')
if taps and asks and not any(' row tapped S' in l for l in log): out.append('no row was tapped')
for n, (i, line, chosen) in enumerate(asks):
    end = asks[n + 1][0] if n + 1 < len(asks) else len(log)
    says = [m.group(1) for l in log[i:end] for m in [re.search(r' title page says (S\d+ E\d+)$', l)] if m]
    said = ', '.join(says) or 'nothing'
    if chosen and re.match(r'S\d+ E\d+$', line):
        if not says: out.append('%s was chosen and the page never said which episode it is' % line)
        elif any(s != line for s in says): out.append('%s was chosen, the page said %s' % (line, said))
        tapped = next((m.group(1) for l in reversed(log[:i]) for m in [re.search(r' row tapped (S\d+ E\d+)$', l)] if m), None)
        # Only a row tapped for this page: the ask follows it at once.
        if tapped and any('row tapped' in l for l in log[max(0, i - 3):i]) and tapped != line: out.append('the row tapped was %s, the page asked for %s' % (tapped, line))
    if want and n == len(asks) - 1:
        if says != want: out.append('the page said %s, %s wanted' % (said, ', '.join(want)))
        if goes and not any(re.search(r'nextup series .*-> .*:%s$' % re.escape(goes), l) for l in log[i:end]):
            out.append('the TV never went on to %s while the page was open: nothing is proved' % goes)
# The still in his hand names the episode too, to the TV: it and the page must agree.
lifted = [m.group(1) for l in read('dist/tv-%s-applied.log' % name) for m in [re.search(r'flick-lift .*"line":"(S\d+ E\d+)"', l)] if m]
rows = [m.group(1) for l in log for m in [re.search(r' row tapped (S\d+ E\d+)$', l)] if m]
if lifted and rows and lifted[-1] != rows[-1]: out.append('the still lifted was %s, the row tapped %s' % (lifted[-1], rows[-1]))
for o in out: print('%s: %s' % (name, o))
