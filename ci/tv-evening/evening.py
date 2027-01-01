#!/usr/bin/env python3
"""An evening with the TV app, played by a real finger: evening.py UDID DEVICEHUBCTL POSTURE DISPLAY OUT [part...]
Each part is one film with a log beside it (seconds into the film, what was done, what the screen said). Elements are found by
their words (Eyes.swift); a check that fails is written as NOT and never stops the evening."""
import json, os, re, signal, subprocess, sys, threading, time, urllib.request
U, HUB, POSE, DISP, OUT = sys.argv[1:6]
PARTS = sys.argv[6:]
APP, BASE = 'local.macpro.TV', 'http://127.0.0.1:9002/evening'
sh = lambda *a, t=60: subprocess.run(a, capture_output=True, text=True, errors='replace', timeout=t)
# The finger is told which display is live and how it stands: working both out took it 10 s of screenshots a touch.
os.environ['DH_TURNS'] = dict(openup='2', closed='0', open='1')[POSE]
def hub(*a):
    try: return sh(HUB, '--display', 'outer' if POSE == 'closed' else 'inner', U, *map(str, a))
    except subprocess.TimeoutExpired: print('the finger was stuck for 60 s:', *a, flush=True)
def get(p):
    try: return urllib.request.urlopen(BASE + p, timeout=5).read()
    except Exception as e: return repr(e).encode()
def wipe():  # everything the app saved in the film before goes (Eyes.swift)
    done = sh('xcrun', 'simctl', 'get_app_container', U, APP, 'data').stdout.strip() + '/Library/Caches/eyes-wiped.txt'
    if os.path.exists(done): os.remove(done)
    sh('xcrun', 'simctl', 'launch', '--terminate-running-process', U, APP, '-eyesWipe', 'YES'); end = time.time() + 40
    while time.time() < end and not os.path.exists(done): time.sleep(.1)
    print('the app starts from nothing' if os.path.exists(done) else 'NOT wiped: this film carries the last one’s ticks', flush=True); time.sleep(1)
class Film:
    def __init__(s, name):
        s.name = f'{name}-{POSE}'; s.log = open(f'{OUT}/{s.name}.txt', 'w'); s.n = 0
        s.p = subprocess.Popen(['xcrun', 'simctl', 'io', U, 'recordVideo', '--codec=h264', f'--display={DISP}', '--force', f'{OUT}/{s.name}.mp4'], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        os.set_blocking(s.p.stderr.fileno(), False); end = time.time() + 15; got = b''
        while time.time() < end and b'started' not in got.lower():
            time.sleep(.02)
            try: got += os.read(s.p.stderr.fileno(), 4096)
            except BlockingIOError: pass
        s.t0 = time.time(); s.say(f'film from {s.t0:.2f}')
    def say(s, *a): line = f'{time.time() - s.t0:7.2f} ' + ' '.join(map(str, a)); print(s.name, line, flush=True); s.log.write(line + '\n'); s.log.flush()
    def launch(s, tab, *more, fresh=True):
        s.say('launch' if fresh else 'back to the app')
        a = ['xcrun', 'simctl', 'launch'] + (['--terminate-running-process'] if fresh else []) + [U, APP] + ['-address', BASE, '-tab', str(tab), '-handLog', 'YES', '-flickFeel', 'YES', '-beat', 'YES', '-swipeLog', 'YES', *more]
        s.box = sh('xcrun', 'simctl', 'get_app_container', U, APP, 'data').stdout.strip() + '/Library/Caches/'
        if fresh and os.path.exists(s.box + 'hand-log.txt'): os.remove(s.box + 'hand-log.txt')
        # Once the app came up without a word of what it was started with, on its own saved tab and address: looked at, and started again.
        for go in range(3):
            r = sh(*a); time.sleep(.5)
            if r.returncode: s.say('launch said', r.stderr.strip()[-200:])
            if not fresh or '-address' in sh('ps', '-ww', '-o', 'args=', '-p', r.stdout.strip().split(' ')[-1] or '1').stdout: break
            s.say('started without its arguments, started again')
        was, s.pid = getattr(s, 'pid', ''), r.stdout.strip().split(' ')[-1]; s.kept = fresh or was == s.pid
        # What the start costs: the app's own processor time and the machine's load, ten seconds after it.
        def cost(p=s.pid, at=time.time()):
            time.sleep(max(0, at + 10 - time.time())); c = p.isdigit() and sh('ps', '-o', 'time=', '-p', p).stdout.strip(); s.say('START: the app has used', c or 'nothing, it is gone', 'of processor 10 s after its launch; load', os.getloadavg()[0].__round__(1))
        if fresh: threading.Thread(target=cost, daemon=True).start()
        if not s.kept: s.say(f'NOT the same app: {was} was gone, {s.pid} opened afresh')
    def ask(s, order='', wait=8):
        s.n += 1; k = f'{int(time.time() * 1000)}'; f = f'{s.box}eyes-{k}.txt'
        with open(s.box + 'eyes-ask.tmp', 'w') as h: h.write(f'{k} {order}\n')
        os.replace(s.box + 'eyes-ask.tmp', s.box + 'eyes-ask.txt'); end = time.time() + wait
        while time.time() < end:
            if os.path.exists(f): t = open(f).read(); os.remove(f); return [l.split('\t') for l in t.splitlines()]
            time.sleep(.02)
        s.say('NOT answered: the app is busy or gone'); return []
    def type(s, words): s.say('types', words); return s.ask('type ' + words, 20)
    def all(s): return [e for e in s.ask() if len(e) >= 6 and not e[0].startswith('#')]
    def find(s, rx, seen=None, top=0.0, foot=1.0):
        return [e for e in (seen or s.all()) if re.search(rx, e[0] + (' = ' + e[1] if e[1] and e[1] != 'Sent' else ''), re.I) and top <= float(e[3]) <= foot and 0 <= float(e[2]) <= 1]
    def wait(s, rx, most=12, note=True, **k):
        t = time.time()
        while time.time() - t < most:
            f = s.find(rx, **k)
            if f:
                if note: s.say(f'sees "{f[0][0]}{" = " + f[0][1] if f[0][1] else ""}" after {time.time() - t:.2f} s')
                return f[0]
            time.sleep(.1)
        s.say(f'NOT seen in {most} s: {rx}'); return None
    def screen(s, why=''):
        w = next((e for e in s.ask() if e[0] == '#window'), None)
        if w and abs(float(w[2]) - W) + abs(float(w[3]) - H) > 4: s.say(f'NOT standing as told: {POSE} is {W} by {H}, this is {w[2]} by {w[3]}. No more films this way'); s.end(); os._exit(3)
        s.say('screen', why, '| ' + ' | '.join((e[0] + ('=' + e[1] if e[1] else '') + (' (off)' if e[6:7] == ['off'] else ''))[:70] for e in s.all()[:60]))
    def touch(s, e, hold='0.08'):
        t = time.time(); r = hub('touch', e[2], e[3], hold); s.say('  the finger:', e[2], e[3], f'for {hold} s, done in {time.time() - t:.2f} s,', 'STUCK' if r is None else f'ended {r.returncode}', r and ' '.join((r.stdout + r.stderr).split())[-160:] or '')
    def tap(s, rx, most=8, rest=1.0, **k):
        e = s.wait(rx, most, note=False, **k)
        if e and k.get('foot') == ROWS_END and float(e[3]) > .955: e = [*e[:3], '.955', *e[4:]]  # a row half in sight is pressed on the half that is
        if e: s.say(f'TAP "{e[0]}" at {e[2]} {e[3]}'); s.touch(e); s.say('  up'); time.sleep(rest)
        if e and rx == '^Episodes$': s.landed()
        return e
    def landed(s):  # where a list of episodes opened: his own among the rows in sight?
        l = s.all(); his = re.search(r'S\d+ E(\d+) ·', ' | '.join(e[0] for e in l)); on = [int(e[0].split('.')[0]) for e in l if re.match(r'\d+\. ', e[0]) and .25 <= float(e[3]) <= .93]
        s.say('THE LIST OPENED', 'right' if his and int(his[1]) in on else 'NOT on his episode', '| his', his and his[1], '| in sight', on)
    def tab(s, name, rest=1.5):
        c = s.find(f'^{name}$'); c.sort(key=lambda e: max(float(e[2]), float(e[3])))
        if not c: s.say('NOT found: tab', name); return
        s.say('TAB', name, c[-1][2], c[-1][3]); s.touch(c[-1]); time.sleep(rest)
    def flick(s, x, y, dy=.34, hold=.32, t=.12): s.say(f'FLICK from {x} {y}'); hub('path', str(x), str(y), str(hold), str(x), str(max(.02, float(y) - dy)), str(t), '0'); s.say('  let go')
    def drag(s, x, y, x2, y2, t=.35, ease=1): hub('path', *map(str, (x, y, .03, x2, y2, t, ease)))
    # A swipe that scrolls a list of things that can be picked up: moving from its first moment, beside the rows.
    def scroll(s, up=True, x=None):
        x = x or dict(openup=5 / 669, closed=5 / 466, open=441 / 951)[POSE]; s.say('scrolls', 'up' if up else 'down')
        a, b = (.7, .96) if POSE != 'open' else (.3, .85); hub('path', x, a if up else b, -1, x, b if up else a, .2, 0); time.sleep(2)
    def end(s):
        for f in ('hand-log.txt', 'pic-log.txt', 'hitch-log.txt'):
            if os.path.exists(s.box + f): s.log.write(f'--- {f}\n' + open(s.box + f).read())
        # What the picture was drawn from and when a reading landed; and where the main thread stood whenever it had no turn for 0.3 s.
        if os.path.exists(s.box + 'swipe-log.txt'): s.log.write('--- the picture\n' + ''.join(l for l in open(s.box + 'swipe-log.txt') if ' pic ' in l))
        if os.path.exists(s.box + 'stacks.txt'): s.log.write('--- without a turn\n' + open(s.box + 'stacks.txt').read()[:60000])
        notes = re.findall(r'(?m)^(\S+) note said: (.*)$', open(s.box + 'hand-log.txt').read()) if os.path.exists(s.box + 'hand-log.txt') else None
        b = beats(s); slow = [(round(x[0] - x[1] - s.t0, 2), round(x[1], 2)) for x, y in zip(b, b[1:] + [(0, 0)]) if x[1] > 1 and y[1] < x[1]]; gaps = [(round(x[0] - s.t0, 2), round(y[0] - x[0], 2)) for x, y in zip(b, b[1:]) if y[0] - x[0] > 1.5]
        s.say('THE APP stood still (film second, for how long):', slow if b else 'no lines from it', '| THE MACHINE did:', gaps)
        s.say('NOTES said in this film (seconds since the app opened):', 'no log' if notes is None else notes or 'none')
        s.p.send_signal(signal.SIGINT)
        try: s.p.wait(40)
        except subprocess.TimeoutExpired: s.p.kill()
        s.log.close()
def leave(f, secs): f.say('leaves the app'); sh('xcrun', 'simctl', 'launch', U, 'com.apple.Preferences'); time.sleep(secs)

def away():  # hours away, the evening having moved on without the phone
    get('/reset'); f = Film('1-away'); f.launch(3); f.wait('S2 E9', 25); time.sleep(3); f.screen('Watch as he left it')
    leave(f, 2); get('/set?watched=S2E11'); f.say('the TV has gone on to S2 E11'); time.sleep(62)
    f.launch(3, fresh=False); f.wait('S2 E11', 12); time.sleep(3); f.screen('Watch, back'); f.end()
def show():  # Watch, the show, its episodes, a flick, playing
    get('/reset'); f = Film('2-show'); f.launch(3); f.wait('Harbour Lights', 25); time.sleep(4)
    f.tap('Harbour Lights', rest=2.5); f.screen('the show'); f.tap('^Episodes$', rest=1.6); f.screen('its episodes, S2 E9 on the card')
    e = f.wait('Slack Tide, Part Two|The Pilot Boat, Part Two|Fog Signal, Part Two|Low Water, Part Two', 4)
    f.tap('Low Water, Part Two', most=3, rest=2.0); f.screen('S2 E10 chosen')
    c = f.find('Harbour Lights.*(flick|S2 E10|card|play)') or f.find('Harbour Lights'); w = max(c, key=lambda e: float(e[4]) * float(e[5])) if c else ['', '', '.5', '.3']
    f.flick(w[2], w[3]); f.wait('Starting|Loading|Sending|Reaching|Opening', 3); f.screen('just thrown'); f.wait('^Pause$', 14); time.sleep(2.5); f.screen('playing'); f.end()
def play():  # the Remote with a film on: pause, play, skips, the bar, the next episode; its end; and out
    get('/reset'); f = Film('3-play'); f.launch(3); f.wait('Harbour Lights', 25); time.sleep(3)
    e = f.wait('Harbour Lights', 3); f.flick(e[2], e[3]); f.wait('^Pause$', 16); time.sleep(2); f.tab('Remote', 3); f.screen('the Remote')
    f.tap('^Pause$', rest=.15); f.wait('^Play$', 2); time.sleep(3); f.screen('paused'); f.tap('^Play$', rest=.15); f.wait('^Pause$', 2); time.sleep(2.5)
    f.tap('Forward 10', rest=.25); f.tap('Forward 10', rest=.25); f.tap('Forward 10', rest=3); f.screen('three skips'); f.tap('Back 10', rest=2.5)
    b = f.wait('^Position|Scrub|^Where', 2)
    if b: x, w = float(b[2]), float(b[4]); f.say('DRAG the bar'); hub('path', f'{x - w * .1:.3f}', b[3], '0.1', f'{x + w * .25:.3f}', b[3], '0.6', '1'); time.sleep(3.5); f.screen('after the bar')
    f.tap('Next episode', rest=.3); f.wait('Starting|Loading|Sending|Opening', 4); f.wait('S2 E10', 14); f.wait('^Pause$', 14); time.sleep(3); f.screen('the next episode')
    get('/set?left=8'); f.say('8 s from its end'); f.wait('S2 E11', 25); time.sleep(2.5); f.screen('gone on by itself')
    f.tab('Watch', 3); f.wait('S2 E11', 8); f.screen('Watch after two episodes'); f.tab('Remote', 2.5); f.tap('^Home$', rest=3); f.screen('out, on the home screen'); f.end()
def clock():  # the lip's time against the TV's, over more than two minutes
    get('/reset'); f = Film('4-clock'); f.launch(3); f.wait('Harbour Lights', 25); time.sleep(3)
    e = f.wait('Harbour Lights', 3); f.flick(e[2], e[3]); f.wait('^Pause$', 16); f.tab('Watch', 2)
    for i in range(5):
        l = f.find('min left', top=.0); f.say('lip:', [x[0] for x in l if x[0].startswith('TV')][:1] or [x[0] for x in l][:2], 'TV:', re.findall(rb'"position":(\d+),"sampledAt":(\d+)', get('/api/tv/status'))); time.sleep(48)
    f.end()
def search():  # a film by its name, thrown
    get('/reset'); f = Film('5-search'); f.launch(6); time.sleep(8); f.tap('Shows, films', rest=2.5); f.type('low t'); f.wait('Low Tide', 6); time.sleep(1.5); f.screen('low t')
    e = f.find('Low Tide')
    if e: f.flick(e[0][2], e[0][3]); f.wait('Starting|Loading|Sending|Opening', 3); f.wait('^Pause$', 14); time.sleep(2.5); f.screen('the film on')
    f.tab('Search', 2.5); f.screen('Search, back on it'); f.end()
def music():
    get('/reset'); f = Film('6-music'); f.launch(2); f.wait('Sample Album', 25); time.sleep(2); f.screen('Music, nothing on')
    e = f.find('Sample Album')
    if e: f.flick(e[0][2], e[0][3]); f.wait('First Light', 8); time.sleep(3)
    f.tab('Music', 2.5); f.screen('the album on')
    f.tap('^Next song$', rest=.1); f.wait('Second Wind', 3); time.sleep(2.5); f.tap('^Next song$', rest=.1); f.tap('^Next song$', rest=.1); f.wait('Fourth Wall', 4); time.sleep(3)
    f.tap('^Up next', rest=1.8); f.screen('Up next open'); f.tap('Sixth Sense', rest=.1); f.wait('^(Sixth Sense of Direction|Now playing.*Sixth)', 9); time.sleep(3); f.screen('jumped in the queue')
    get('/set?refuse=1'); f.say('the next one is refused'); f.tap('^Up next', rest=1.8); f.tap('^Seventh', rest=4); f.screen('a refused jump')
    f.tap('^Pause$', rest=2); f.tap('^Play$', rest=2)
    f.drag(.4 if POSE == 'closed' else .3, .8, .4 if POSE == 'closed' else .3, .35); time.sleep(4); f.screen('the words'); f.end()
def lock():  # locked mid-film and back; the TV put to sleep and woken; the network gone 10 s under a press
    get('/reset'); f = Film('7-lock'); f.launch(3); f.wait('Harbour Lights', 25); time.sleep(3)
    e = f.wait('Harbour Lights', 3); f.flick(e[2], e[3]); f.wait('^Pause$', 16); time.sleep(3)
    f.tab('Remote', 3); leave(f, 20); f.launch(0, fresh=False); f.wait('^Pause$', 5); time.sleep(3); f.screen('back after 20 s')
    get('/set?outage=10'); f.say('the network goes for 10 s'); f.tap('^Pause$', rest=0); f.wait('^Play$', 2)
    for i in range(6): f.screen(f'network out, look {i + 1}'); time.sleep(2)
    time.sleep(4); f.screen('network back')
    get('/set?refuse=1'); f.say('the next key is refused'); f.tap('^(Pause|Play)$', rest=1); f.screen('refused'); time.sleep(3); f.screen('and after')
    get('/set?screen=asleep'); f.say('the TV asleep'); time.sleep(4); f.screen('asleep'); f.tap('Turn.*on|^Power|Wake', rest=.3); f.screen('waking'); time.sleep(4.5); f.screen('awake')
    f.end()
NEXT = 'Harbour Lights'  # the show Continue watching has first
ROWS_TOP, ROWS_END = dict(openup=(.68, .92), closed=(.74, 1.03), open=(.38, .97))[POSE]  # where an episode's row can be pressed: under the seasons, over the tab bar
def nudge(f, up=False):  # a slow finger beside the rows: down a list by a row or two, never past it; or back up
    x = dict(openup=5 / 669, closed=5 / 466, open=441 / 951)[POSE]; f.say('a little', 'up' if up else 'down'); a = dict(openup=.66, closed=.74, open=.6)[POSE]; hub('path', x, *((a, '-1', x, a + .12) if up else ('.72', '-1', x, '.6')), '.8', '1'); time.sleep(1.2)  # up from inside the rows: folded, .6 is still the card over them
def row(f, rx):  # a row's still: its left end, wherever its middle is
    k = dict(top=.25, foot=.9 if POSE != 'open' else .97); e = f.wait(rx, 5, note=False, **k)
    for _ in range(3):  # under the fold of the page: brought up by a slow finger beside the rows
        if e: break
        x = dict(openup=5 / 669, closed=5 / 466, open=441 / 951)[POSE]; f.say('brings it up'); hub('path', x, '.72', '-1', x, '.5', '.8', '1'); time.sleep(1.2); e = f.wait(rx, 1, note=False, **k)
    f.say(f'the row "{e[0]}" at {e[3]}' if e else f'NOT seen: {rx}')
    return e and (f'{float(e[2]) - float(e[4]) / 2 + 74 / dict(openup=669, closed=466, open=951)[POSE]:.4f}', e[3])
def pick():  # an episode chosen, the page after it; the list closed by its own row; an episode thrown from its row
    get('/reset'); f = Film('8-pick'); f.launch(3); f.wait(NEXT, 25); time.sleep(4); f.tap(NEXT, rest=2.5)
    f.tap('^Episodes$', rest=2); f.screen('the list'); f.tap('^10. Low Water, Part Two', rest=2.5, foot=ROWS_END); f.screen('S2 E10 chosen')
    f.tap('^Episodes$', rest=2); f.screen('the list again'); f.tap('^10. Low Water, Part Two', rest=2.5, foot=ROWS_END); f.screen('closed by the chosen one')
    f.tap('^Episodes$', rest=2); f.screen('the list a third time'); at = row(f, '^11. A Lamp')
    if at: f.flick(*at, dy=.4); f.wait('Starting|Loading|Sending|Opening', 3); f.screen('thrown from its row'); f.wait('^Pause$', 14); time.sleep(3); f.screen('playing, the page gone over to it')
    back(f); f.screen('closed by its own row')
    f.tap('^Episodes$', rest=2.5); at = row(f, '^12. Fog Signal')
    if at: f.flick(*at, dy=.4); f.wait('Starting|Loading|Sending|Opening', 3); f.screen('the next one thrown over it'); f.wait('S2 E12 · ', 14); time.sleep(3); f.screen('and the page on that')
    f.tab('Remote', 3); f.tap('^Episodes, S2', rest=3); f.screen("the Remote's list, the same ticks")
    get('/set?left=8'); f.say('S2 E12 to its end, and the next by itself'); f.wait('Start over, or S2 E12', 30); time.sleep(4); f.screen('E12 watched'); f.end()
HEAD = dict(openup='.6236', closed='.6962', open='.3194')[POSE]
def held_key(f, rx, rest=2.5):  # a key of the seasons' line while it is held at the top of the rows: the app's names have it where it scrolled to
    e = next(iter(f.find(rx, top=-9, foot=9)), None)
    if not e: return f.say('NOT there:', rx)
    f.say(f'TAP "{e[0]}", held, at', e[2], HEAD); f.touch(['', '', e[2], HEAD]); time.sleep(rest)
def back(f):  # the list closed by its own key, in sight however far down it stands
    f.scroll(); f.tap('^Close episodes', rest=2.5, most=3)
def leavepage(f, rest=3):  # the system's own Back on a show's page: not among the names the app gives, so by its place
    x, y = dict(openup=('.062', '.19'), closed=('.894', '.294'), open=('.947', '.222'))[POSE]; f.say('TAP Back at', x, y); f.touch(['', '', x, y]); time.sleep(rest)
    if f.find('^Streams$'): f.say('NOT left: still the page')
def rowfail():  # an episode thrown from its row that doesn't start; then one that does, and the card tapped back by the thrown row
    get('/reset'); f = Film('11-rowfail'); f.launch(3); f.wait(NEXT, 25); time.sleep(4); f.tap(NEXT, rest=2.5)
    f.tap('^Episodes$', rest=2); get('/set?fail=9'); at = row(f, '^10. Low Water, Part Two')
    if at: f.flick(*at, dy=.4); f.wait('Starting|Loading|Sending|Opening', 3); f.wait('Didn.t start|Try again|Choose another', 30); time.sleep(1.5); f.screen('it did not start: the page as it was')
    get('/set?fail=0'); at = row(f, '^10. Low Water, Part Two')
    if at: f.flick(*at, dy=.4); f.wait('^Pause$', 16); time.sleep(3); f.screen('and now it did'); f.tap('^10. Low Water, Part Two', rest=2.5, foot=ROWS_END); f.screen('closed by the row he threw')
    f.end()
def big(f):  # the big card's middle: under the title folded, beside it otherwise
    c = [e for e in f.find(NEXT + '|Flick up to play|Playing on|No streams') if float(e[5]) > .12]; e = max(c, key=lambda e: float(e[4]) * float(e[5])) if c else None
    return (e[2], e[3]) if e else dict(openup=('.23', '.3'), closed=('.41', '.4'), open=('.25', '.5'))[POSE]
def card():  # the big card flicked right after an episode is picked: its streams there, coming after 3 s, and not there yet
    get('/reset'); f = Film('12-card'); f.launch(3); f.wait(NEXT, 25); time.sleep(4); f.tap(NEXT, rest=2.5); at = big(f)
    f.tap('^Episodes$', rest=2); f.tap('^10. Low Water, Part Two', rest=0, foot=ROWS_END); f.flick(*at); f.wait('Starting|Loading|Sending|Opening', 3); f.screen('S2 E10 picked and flicked'); f.wait('^Pause$', 16); time.sleep(3); f.screen('playing')
    get('/set?streams=3'); f.tap('^Episodes$', rest=2); f.tap('^11. A Lamp', rest=0, foot=ROWS_END); f.screen('S2 E11 picked, its streams on their way'); f.wait('1080p', 8); time.sleep(1.5); f.screen('its streams there')
    f.flick(*at); f.wait('Starting|Loading|Sending|Opening', 3); f.screen('S2 E11 flicked'); f.wait('^Pause$', 16); time.sleep(3)
    get('/set?streams=12'); f.tap('^Episodes$', rest=2); f.tap('^12. Fog Signal', rest=0, foot=ROWS_END); f.flick(*at); f.wait('Starting|Loading|Sending|Opening', 3); f.screen('S2 E12 flicked before its streams'); f.wait('^Pause$', 16); time.sleep(8); f.screen('playing, its streams come after'); f.end()
def dim():  # the Remote with a film on and the TV out of reach
    get('/reset'); f = Film('13-dim'); f.launch(3); f.wait(NEXT, 25); time.sleep(3)
    e = f.wait(NEXT, 3); f.flick(e[2], e[3]); f.wait('^Pause$', 16); f.tab('Remote', 3); f.screen('the Remote'); get('/set?outage=45'); f.say('the TV goes out of reach')
    for i in range(9): time.sleep(5); f.screen(f'out, look {i + 1}')
    time.sleep(8); f.screen('back in reach'); f.end()
def held():  # a card in his hand while the answer to coming back lands, then flicked; then one episode soon after another
    get('/reset'); f = Film('9-held'); f.launch(3); f.wait('S2 E9', 25); time.sleep(3)
    leave(f, 2); get('/set?watched=S2E11'); get('/set?late=1'); time.sleep(62)
    f.launch(3, fresh=False); e = f.wait('S2 E9', 15)
    if e:
        n = open(f.box + 'hand-log.txt').read().count('haptic pickup') if os.path.exists(f.box + 'hand-log.txt') else 0
        p = threading.Thread(target=lambda: f.flick(e[2], e[3], hold=9)); p.start(); end = time.time() + 40
        while time.time() < end and p.is_alive():
            if os.path.exists(f.box + 'hand-log.txt') and open(f.box + 'hand-log.txt').read().count('haptic pickup') > n: f.say('in his hand'); break
            time.sleep(.1)
        time.sleep(1.5); get('/set?late=0'); f.say('the answer lands'); p.join()
        f.wait('Starting|Loading|Sending|Opening', 3); f.screen('thrown'); f.wait('^Pause$', 14); time.sleep(6); f.screen('Watch, after')
        for ep in ('S2 E10', 'S2 E11'): get('/set?left=1'); f.say('one ends, the next begins'); f.wait('TV.*' + ep, 14); time.sleep(7); f.screen('Watch, ' + ep)
    f.end()
def out():  # Music with the TV out of reach
    get('/reset'); f = Film('10-out'); f.launch(2); f.wait('Sample Album', 25); time.sleep(2); e = f.find('Sample Album')
    if e: f.flick(e[0][2], e[0][3]); f.wait('First Light', 8); time.sleep(3)
    f.tab('Music', 2.5); f.screen('the album on'); get('/set?outage=45'); f.say('the TV goes out of reach')
    for i in range(12): time.sleep(4); f.screen(f'out, look {i + 1}')
    time.sleep(6); f.screen('back in reach'); f.end()
SAYS = r"isn.t answering|Can.t reach|Reaching the TV|didn.t get|Didn.t start"
def said(f, why, most=4):  # the words, or the app's own note of having said them: those on the Remote's picture are read out, not found
    if not f.wait(SAYS, most) and os.path.exists(f.box + 'hand-log.txt'): f.say('  the last it noted:', (re.findall(r'(?m)^.*(?:note said|no word from).*$', open(f.box + 'hand-log.txt').read()) or ['nothing'])[-1])
    f.screen(why)
def follow(f, rx, secs, step=.1):  # every change of what those words say, as often as the app answers
    was, end = None, time.time() + secs
    while time.time() < end:
        now = [e[0] + ('=' + e[1] if e[1] and not e[0].startswith('Position') else '') for e in f.find(rx)]
        if now != was: f.say('reads', now); was = now
        time.sleep(step)
def prime(tab=3):  # opened once with the TV there and an episode on, and closed: what he last had
    # Looked at, not assumed: once the app had written nothing in its half minute, and the film after it opened on an empty Watch.
    for go in range(3):
        began = time.time(); get('/reset'); get('/set?play=S2E9'); sh('xcrun', 'simctl', 'launch', '--terminate-running-process', U, APP, '-address', BASE, '-tab', str(tab), '-handLog', 'YES', '-keepRows', 'YES')
        box = sh('xcrun', 'simctl', 'get_app_container', U, APP, 'data').stdout.strip() + '/Library/Caches/'
        def kept(): return sorted(n for n in (os.listdir(box) if os.path.isdir(box) else []) if (n.startswith('tv-rows-') or n == 'tv.json') and os.path.getmtime(box + n) > began)
        while time.time() - began < 60 and len(kept()) < 3: time.sleep(1)
        time.sleep(max(4, 30 - (time.time() - began))); got = kept()
        sh('xcrun', 'simctl', 'terminate', U, APP); time.sleep(1); print('primed, kept:', got, f'in {time.time() - began:.0f} s', flush=True)
        if len(got) >= 3: return
PLAY, NEXTKEY = '^(Pause|Play|Play or pause)$', '^(Next episode|Next$)'  # a dimmed key says only what it is for
def dimmed(f, *keys):  # each pressed with the TV out, the next one 1.5 s later
    for k in keys: f.tap(k, most=3, rest=1.5); f.screen('a dimmed key: ' + k)
def throws(f):  # with the TV not there: a card on the shelf, the show's own card, an episode's row, the Remote, Music
    e = f.wait(NEXT, 25); time.sleep(5); f.screen('Watch, opened with the TV gone')
    e = f.find('^' + NEXT, top=.2)
    if not e: return f.say('NOT there: no card to throw')
    f.flick(e[0][2], e[0][3]); said(f, 'a card thrown from the shelf'); time.sleep(5); f.screen('and after')
    f.tap('^' + NEXT, rest=3, top=.2); f.screen('the show'); f.flick(*big(f)); said(f, 'its card thrown'); time.sleep(5); f.screen('and after')
    f.tap('^Episodes$', rest=2); at = row(f, '^10. Low Water, Part Two')
    if at: f.flick(*at, dy=.4); said(f, 'an episode thrown from its row'); time.sleep(5); f.screen('and after')
    f.tab('Remote', 3); f.screen('the Remote')
    dimmed(f, PLAY, NEXTKEY)
    f.tab('Music', 3); f.screen('Music'); e = f.find('Sample Album')
    if e: f.flick(e[0][2], e[0][3]); said(f, 'an album thrown'); time.sleep(4); f.screen('and after')
def off():  # the TV off the network since before he opened the app, the Mac up; then back
    prime(); get('/set?tv=off'); f = Film('14-off'); f.launch(3, '-keepRows', 'YES'); throws(f)
    get('/set?tv=on'); f.say('the TV is back'); f.tab('Remote', 0); f.wait('^(Pause|Play)$', 12); time.sleep(3); f.screen('the Remote, back')
    f.say('ten seconds with nothing pressed'); time.sleep(10); f.screen('nothing has started by itself'); starts(f, 0)
    f.tap('^Next episode', rest=.2); f.wait('Sending|Starting|Opening|Loading', 3); f.wait('S2 E10', 14); time.sleep(3); f.screen('and the next episode plays'); starts(f, 1)
    get('/set?tv=off'); f.say('gone again'); f.tab('Watch', 2); time.sleep(10)
    if not f.find('^Streams$|^Close episodes'): f.tap('^' + NEXT, rest=3, top=.2)
    f.flick(*big(f)); said(f, 'thrown, and said to have failed'); time.sleep(3)
    get('/set?tv=on'); f.say('the TV is back'); time.sleep(8); f.screen('nothing starts by itself'); starts(f, 1); f.tap('^Try again', most=3, rest=.2); f.screen('Try again pressed'); f.wait('^Pause$', 14); time.sleep(4); f.screen('and it plays'); starts(f, 2)
    f.tab('Watch', 1); f.tab('Watch', 2); e = f.find('^The Night Ferry', top=.2); f.say('' if e else 'NOT there: The Night Ferry'); get('/set?tv=going'); f.say('the TV goes, and he throws another at once')
    if e: f.flick(e[0][2], e[0][3])
    f.wait('isn.t answering|Can.t reach', 12); f.screen('said to have failed'); get('/set?tv=on'); f.say('the TV is back while that throw is still out'); follow(f, SAYS + '|^TV: |Try again', 20); f.screen('it landed after all: Playing, and no failure left'); starts(f, 3)
    # The key pressed while that throw is still out: it must be followed, not made twice.
    f.tab('Watch', 1); f.tab('Watch', 2); e = f.find('^' + NEXT, top=.2); f.say('' if e else 'NOT there: ' + NEXT); get('/set?tv=going'); f.say('the TV goes, and he throws the show')
    if e: f.flick(e[0][2], e[0][3])
    f.wait('isn.t answering|Can.t reach', 12); f.tap('^Try again', most=3, rest=0); f.screen('Try again pressed with the throw still out'); get('/set?tv=on'); f.say('the TV is back')
    follow(f, SAYS + '|^TV: |Try again', 20); f.screen('it plays, once'); starts(f, 4); f.end()
def starts(f, n):  # what the stand-in was really made to start in this film
    try: got = [l.split(' ', 1) for l in open('/tmp/tv-evening.log').read().splitlines() if ' a start begins' in l]
    except OSError: got = []
    f.say(f'the TV has started {len(got)} by the phone, {n} expected' + ('' if len(got) == n else ': NOT RIGHT'), got[-3:])
def silent():  # the Mac itself silent since before he opened it: thrown at once, and again once that is known
    prime(); get('/set?hang=1'); f = Film('15-silent'); f.launch(3, '-keepRows', 'YES'); e = f.wait(NEXT, 25); time.sleep(3); f.screen('Watch, opened on silence')
    e = f.find('^' + NEXT, top=.2)
    if e: f.flick(e[0][2], e[0][3]); said(f, 'thrown before anything is known'); follow(f, SAYS + '|Sending|^TV', 9); f.screen('and after')
    time.sleep(14); f.screen('known to be silent'); throws(f); get('/set?hang=0'); f.say('the Mac is back'); f.tab('Remote', 0); f.wait('^(Pause|Play)$', 15); time.sleep(3); f.screen('the Remote, back'); f.end()
def empty():  # nothing kept on the phone and the Mac silent: Watch's words come once and stand, and its rows come by themselves when it answers
    get('/reset'); get('/set?hang=1'); f = Film('36-empty'); f.launch(3); follow(f, 'Can.t reach the TV|Pull down|^Harbour', 75, .3); f.screen('the words stand')
    get('/set?hang=0'); f.say('the Mac is back'); f.wait(NEXT, 20); time.sleep(3); f.screen('its rows'); f.end()
def gone():  # the TV goes with an episode on: pause and next in the half minute before that is known, then a key of the pad
    get('/reset'); get('/set?play=S2E9'); f = Film('16-gone'); f.launch(0); f.wait('^Pause$', 25); time.sleep(6); f.screen('the Remote, an episode on')
    get('/set?tv=going'); f.say('the TV is gone'); f.tap('^Pause$', rest=0); said(f, 'pause pressed'); follow(f, SAYS + '|^Pause$|^Play$', 2.5)
    f.tap('^Forward 10', rest=0, most=2); said(f, 'a skip pressed'); time.sleep(1.5)
    f.tap('^Home$', rest=0, most=2); said(f, 'Home pressed'); follow(f, SAYS + '|^Pause$|^Play$|^Position', 22); f.screen('known by now')
    dimmed(f, '^Home$', '^Back$', '^Select', '^Up$', '^Menu$', PLAY, NEXTKEY, '^Start over|^Previous$', '^(Forward 10|Fast forward)'); get('/set?tv=on'); f.say('the TV is back'); time.sleep(8); f.screen('back')
    get('/set?tv=going'); f.say('the TV is gone again'); f.tap('^Next episode', rest=0); said(f, 'Next episode pressed'); follow(f, SAYS + '|Sending|^Pause$|^Play$|Try again', 12); f.screen('and after'); f.end()
def hang():  # the Mac falls silent in the middle of things: a key pressed 3 s later on the Remote, then on Music
    get('/reset'); get('/set?play=S2E9'); f = Film('35-hang'); f.launch(0); f.wait('^Pause$', 25); time.sleep(6)
    get('/set?hang=1'); f.say('the Mac falls silent'); time.sleep(3); f.tap('^Pause$', rest=0); follow(f, SAYS + '|^Pause$|^Play$', 8); f.screen('dimmed, and said, 8 s after the press?'); dimmed(f, '^Home$')
    get('/set?hang=0'); f.say('the Mac is back'); time.sleep(6); f.screen('back')
    get('/reset'); get('/set?song=0'); f.tab('Music', 4); f.screen('Music, a song on'); get('/set?hang=1'); f.say('the Mac falls silent'); time.sleep(3)
    f.tap('^Next song$', rest=0); follow(f, SAYS + '|^Position|First Light|Second Wind', 8); f.screen('the player as it was, dimmed?'); time.sleep(6); f.screen('its clock stands?'); get('/set?hang=0'); f.say('the Mac is back'); time.sleep(6); f.screen('back'); f.end()
def threads(f, name, secs=2):  # what the app's threads are doing, on this machine
    to = f'{OUT}/{name}.txt'
    for how in (['sample', f.pid, str(secs), '-mayDie', '-file', to], ['sudo', '-n', 'sample', f.pid, str(secs), '-mayDie', '-file', to], ['sudo', '-n', 'spindump', f.pid, str(secs), '-file', to]):
        try: r = sh(*how, t=240)
        except subprocess.TimeoutExpired: continue
        if os.path.exists(to) and 'Thread' in open(to, errors='replace').read(): return f.say('its threads are in', to)
        f.say('no threads from', how[:3], (r.stdout + r.stderr).strip()[-200:])
def beats(f):  # the app's own lines: (clock, seconds since its main thread had a turn, main's processor seconds, all of them)
    try: t = open(f.box + 'beat.txt').read()
    except OSError: return []
    return [tuple(map(float, m)) for m in re.findall(r'(?m)^(\S+) main (\S+) s ago, used (\S+) of (\S+)$', t)]
def freeze():  # the TV out and known to be: three dimmed keys, and what the app's main thread does after each. FZ_ARGS, FZ_LATE, FZ_QUIET
    args, late, quiet = os.environ.get('FZ_ARGS', '').split(), float(os.environ.get('FZ_LATE', '7.5')), os.environ.get('FZ_QUIET') == '1'
    get('/reset'); get('/set?play=S2E9'); f = Film('30-freeze'); f.launch(0, *args); f.wait('^Pause$', 25); time.sleep(6); f.screen('the Remote, an episode on')
    at = {k: (f.find(rx) or [None])[0] for k, rx in (('Home', '^Home$'), ('Up', '^Up$'), ('Next', '^(Next episode|Next$)'))}; f.say('the keys stand at', {k: e and e[2:4] for k, e in at.items()})
    stop, spells = threading.Event(), []
    def watch():  # a main thread with no turn for 1.5 s: its threads at once, and again 10 s and 30 s on
        since, took = None, 0
        while not stop.is_set():
            b = beats(f)[-1:]
            if b and time.time() - b[0][0] < 3 and b[0][1] > 1.5:
                if since is None: since, took = b[0][0] - b[0][1], 0; f.say(f'ITS MAIN THREAD HAS HAD NO TURN since {since - f.t0:.2f}')
                if took < 3 and time.time() - since > (0, 10, 30)[took]: took += 1; threads(f, f'stall-{len(spells) + 1}-{took}')
            elif b and since is not None and b[0][1] < .5: spells.append((since - f.t0, b[0][0] - b[0][1] - f.t0)); f.say(f'and has one again: {spells[-1][1] - spells[-1][0]:.2f} s without'); since = None
            time.sleep(.25)
    w = threading.Thread(target=watch, daemon=True); w.start()
    get('/set?tv=going'); f.say('the TV is gone'); f.tap('^Pause$', rest=0); said(f, 'pause pressed'); follow(f, SAYS + '|^Pause$|^Play$', 2.5)
    f.tap('^Forward 10', rest=0, most=2); said(f, 'a skip pressed'); time.sleep(1.5); f.tap('^Home$', rest=0, most=2); said(f, 'Home pressed, not known yet')
    known, end = None, time.time() + 40
    while not known and time.time() < end: known = (f.find('Can.t reach the TV') and time.time()) or None; time.sleep(.2)
    f.say('DECLARED OUT' if known else 'NOT declared out in 40 s'); known = known or time.time(); f.screen('known by now')
    time.sleep(max(0, known + late - time.time()))
    for k, e in at.items():
        if not e: f.say('NOT there before the TV went:', k); continue
        t = time.time(); f.say(f'PRESSES the dimmed {k}, {t - known:.2f} s after it was declared out'); f.touch(e); f.say('  up')
        end = time.time() + (6 if quiet else 1)
        while time.time() < end: time.sleep(.1)
        if not quiet: f.screen('after ' + k)
        end = time.time() + 150
        while time.time() < end and (beats(f)[-1:] or [(0, 0)])[0][1] > 1: time.sleep(.25)
        b = [x for x in beats(f) if x[0] >= t]; worst = max(b, key=lambda x: x[1], default=None)
        f.say(f'after {k}: the longest without a turn {worst[1]:.2f} s, over at {worst[0] - known:.2f} s after it was declared out' if worst else 'NO LINE from the app')
    f.screen('after the three'); time.sleep(3); threads(f, 'at-rest-with-the-TV-out'); stop.set(); w.join(5); f.say('SPELLS without a turn', [(round(a, 2), round(b, 2)) for a, b in spells])
    get('/set?tv=on'); f.say('the TV is back'); time.sleep(8); f.screen('back')
    try: open(f'{OUT}/beat.log', 'w').write(f'film from {f.t0:.2f}, declared out at {known:.2f}\n' + open(f.box + 'beat.txt').read())
    except OSError: f.say('no lines from the app')
    f.end()
def returns():  # the home screen on the Remote; the TV out and back, the Mac silent and back, and back with an episode on by then
    get('/reset'); f = Film('32-returns'); f.launch(0); f.wait('^Home$', 25); time.sleep(8); f.screen('the TV on its home screen')
    for who, go, come in (('the TV', '/set?tv=off', '/set?tv=on'), ('the Mac', '/set?hang=1', '/set?hang=0'), ('the TV, an episode on when it returns,', '/set?tv=off', '/set?tv=on')):
        get(go); f.say(who, 'goes'); f.wait('Can.t reach the TV', 60); time.sleep(4); b = beats(f); time.sleep(4); c = beats(f)
        if b and c and c[-1][0] > b[-1][0]: d = c[-1][0] - b[-1][0]; f.say(f'known to be out, over {d:.1f} s: main thread busy {(c[-1][2] - b[-1][2]) / d:.1%}, the app {(c[-1][3] - b[-1][3]) / d:.1%}')
        for k in ('^Home$', '^Up$'): f.tap(k, most=3, rest=1.5)
        f.screen('out')
        if 'episode' in who: get('/set?play=S2E9')
        get(come); f.say(who, 'is back'); time.sleep(7); f.screen('back')
    slowpic(f)
    try: f.say('the TV’s live screen:', ' | '.join(f'{float(l.split(" ", 1)[0]) - f.t0:.2f} {l.split(" ", 1)[1]}' for l in open('/tmp/tv-evening.log').read().splitlines() if ' screen ' in l or ' set ' in l))
    except OSError: pass
    f.end()
def pics(f, rx, after=0.0):  # the app's own lines about its picture since then: when, and what
    try: t = open(f.box + 'swipe-log.txt').read()
    except OSError: return []
    return [(float(m[1]), m[2]) for m in re.finditer(r'(?m) pic (\d+\.\d+) (.*)$', t) if float(m[1]) >= after and re.search(rx, m[2])]
def slowpic(f):  # back with the first picture 0.7 s away, a still TV's; 1.6 s, one with a video on; 2.5 s, worse than any measured: the page turns all the same; and a dimmed key pressed in the moment before it does
    for n in range(4):
        get('/set?tv=off'); f.say('the TV goes'); f.wait('Can.t reach the TV', 60); time.sleep(3); e = f.find('^Home$'); t = time.time()
        ms = (700, 1600, 2500, 2500)[n]; get(f'/set?pic={ms}&tv=on'); f.say('back, its first picture', ms / 1000, 's away')
        while n > 1 and e and time.time() - t < 6 and not pics(f, 'turn hold', t): time.sleep(.01)
        if n > 1 and e:
            at = time.time(); f.touch(e[0]); time.sleep(3); keys = [l.strip() for l in open('/tmp/tv-evening.log') if ' key ' in l and float(l.split(' ', 1)[0]) >= t]
            down = [h for h in pics(f, 'the TV is back', t)[:1]]; f.say(f'dimmed Home touched from {at - f.t0:.2f}, the page turned at {down[0][0] - f.t0:.2f}' if down else 'the page did NOT turn', '| the TV took', keys or 'NOTHING')
        time.sleep(4); f.screen('back')
    every = [float(l.split(' ', 1)[0]) for l in open('/tmp/tv-evening.log') if ' set ' in l and ('"tv":"on"' in l or '"hang":"0"' in l)]
    f.say('from the TV back to the page turning, seconds:', [round(x[0][0] - t, 2) if x else 'never' for t in every for x in [pics(f, 'the TV is back', t)]])
    kept = pics(f, 'back on the kept picture|back with no picture'); f.say(f'on the kept picture {len(kept)} of {len(every)} times:', ' | '.join(f'{t - f.t0:.2f} {w}' for t, w in pics(f, 'back on the kept|back with no picture|the kept picture stood')) or 'never'); get('/set?pic=700')
def follows():  # the show's page while the TV goes on by itself: left alone, its list open, its card in his hand; then the two that are his choice
    # Its page opened while the TV is on its home screen: the card of what's on leads to the Remote.
    get('/reset'); f = Film('34-follows'); f.launch(3); f.wait(NEXT, 25); time.sleep(4); f.tap('^' + NEXT, rest=3, top=.2); get('/set?play=S2E9'); time.sleep(5); f.screen('the page on S2 E9, and it is on')
    def over(ep, why): get('/set?left=2'); f.say(f'the TV goes on to {ep} in 7 s:', why)
    over('S2 E10', 'nobody touches the page'); time.sleep(13); f.screen('on S2 E10?')
    f.tap('^Episodes$', rest=2.5); nudge(f); f.screen('the list open, a little further down it'); over('S2 E11', 'the list open'); time.sleep(13); f.screen('the list where he left it?')
    f.tap('^Close episodes', rest=0, top=.1); time.sleep(3); f.screen('closed: on S2 E11?'); f.scroll()
    x, y = big(f); over('S2 E12', 'the card in his hand'); time.sleep(3); f.say('takes the card'); hub('path', x, y, '9', x, f'{float(y) + .012:.4f}', '.4', '1'); f.say('put back'); time.sleep(3); f.screen('on S2 E12?')
    w = threading.Thread(target=lambda: hub('path', '.5', '.75', '-1', '.5', '.55', '8', '0')); over('S2 E13', 'a finger dragging the page'); time.sleep(3); w.start(); w.join(); f.say('let go'); time.sleep(3); f.screen('on S2 E13?'); f.scroll()
    f.tap('^Episodes$', rest=2.5); f.tap('^(9|10|11|12|14|15|16)\\. ', rest=3, top=ROWS_TOP, foot=ROWS_END); f.screen('another episode picked'); over('S2 E14', 'another picked, not played'); time.sleep(13); f.screen('still the one he picked?')
    leavepage(f); get('/reset'); f.wait('^TV: Home', 12); time.sleep(4); f.tap('^' + NEXT, rest=3, top=.2); get('/set?play=S2E9'); time.sleep(5)
    at = row(f, '^720p')
    if at: f.touch(['', '', *at]); time.sleep(2)
    f.screen('opened afresh, another stream ticked'); over('S2 E10', 'another stream ticked'); time.sleep(13); f.screen('still S2 E9, 720p ticked?')
    # Watch itself while the TV goes on, the list kept from answering: the card in Continue watching and the lip, in one step.
    leavepage(f); get('/reset'); f.scroll(); f.wait('^TV: Home', 14); get('/set?play=S2E9'); time.sleep(7); get('/set?late=1'); f.screen('Watch, S2 E9 on'); SHELF = '^Harbour Lights, S2 E|^TV: Harbour'
    def shelf(): return next(iter(f.find('^Harbour Lights, S2 E', top=.2)), None)
    def sent(n, why): f.say('SENT', why, '|', asked()[n:] or ['nothing'])
    over('S2 E10', 'Watch open'); follow(f, SHELF, 15, .05); f.screen('the card on S2 E10?'); e, n = shelf(), len(asked())
    if e: f.flick(e[2], e[3]); follow(f, SHELF, 4, .05); f.screen('thrown: already on'); sent(n, 'the card of what is on | wanted nothing')
    time.sleep(5); e = shelf(); over('S2 E11', 'its card in his hand'); time.sleep(3)
    if e: w = threading.Thread(target=lambda: hub('path', e[2], e[3], '9', e[2], f'{float(e[3]) + .012:.4f}', '.4', '1')); f.say('takes the card'); w.start(); follow(f, SHELF, 9, .05); w.join(); f.say('put back'); follow(f, SHELF, 4, .05); f.screen('its place on S2 E11?')
    get('/reset'); f.wait('^TV: Home', 14); get('/set?play=S2E9'); time.sleep(9); get('/set?late=1'); e, n = shelf(), len(asked()); f.say('the card says', e and e[0]); over('S2 E10', 'the card of S2 E9 in his hand, then thrown'); time.sleep(3)
    if e: f.flick(e[2], e[3], hold=9); follow(f, SHELF, 5, .05); f.screen('thrown after the TV went on: what the lip says'); sent(n, 'taken on S2 E9, thrown with S2 E10 on | wanted nothing')
    time.sleep(5); get('/set?play=S2E10&at=0.4'); time.sleep(7); get('/set?leaves=1'); f.say('left part-way'); time.sleep(8); f.screen('the card on S2 E10, and how far'); e, n = shelf(), len(asked())
    if e: f.flick(e[2], e[3]); time.sleep(8); sent(n, 'the card of what was left | wanted S2 E10 from 0.4 on')
    get('/set?late=0'); time.sleep(6); f.screen('the list answers again'); f.end()
def resume():  # a page open while the TV leaves what it plays part-way: "Resumes at" comes and nothing moves; what is then sent; an episode without one; a film
    get('/reset'); f = Film('35-resume'); f.launch(3); f.wait(NEXT, 25); time.sleep(4); f.tap('^' + NEXT, rest=4, top=.2)
    def at(why): f.screen(why); f.say('ROWS', *(f'"{e[0][:14]}" {e[3]}' for e in f.find('^(Episodes|Streams|1080p|720p|4K)', top=.1)), '| resume:', *([f'"{e[0]}" {e[2]} {e[3]}' for e in f.find('^(Resumes|Start over|Plays from|From the start|Resume)')] or ['none']), '| its line:', *(f'"{e[0]}"' for e in f.find(r'^\d+ min left')))
    # 6 s: past the 5 s at which the app asks the TV.
    def leaves(why, x=6): f.say('the TV leaves it part-way:', why); get('/set?leaves=1'); time.sleep(x); at('left part-way')
    at('at rest, a third in'); get('/set?play=S2E9&at=0.4'); f.say('on at the TV'); time.sleep(6); at('it is on'); leaves('the page at its top')
    get('/set?play=S2E9&at=0.6'); time.sleep(6); f.scroll(up=False); at('on, the page further down'); leaves('the page further down'); f.scroll()
    f.tap('^Start over', rest=2); at('from the start instead'); f.tap('^Resume( instead)?$', rest=2); at('and back')
    x, y = big(f); f.flick(x, y, dy=.3); f.wait('Starting|Loading|Sending|Opening', 3); time.sleep(12); at('thrown again from the page'); leaves('after the throw')
    f.tap('^Episodes$', rest=2); f.tap('^10. Low Water, Part Two', rest=3, foot=ROWS_END); at('S2 E10, with nothing to resume'); leavepage(f)
    e = f.find('^The Night Ferry', top=.2)
    if e: f.touch(e[0]); time.sleep(4); at('a film, half seen'); get('/set?film=0.3'); time.sleep(6); at('the film on'); leaves('the film')
    f.end()
def start():  # what a start costs, no film running: the app as he opens it, with the films' own notes on, and another app for scale; then its threads
    log = open(f'{OUT}/start-{POSE}.txt', 'w')
    def say(*a): print('start', *a, flush=True); log.write(' '.join(map(str, a)) + '\n'); log.flush()
    secs = lambda t: sum(float(x) * 60 ** i for i, x in enumerate(reversed(t.split(':')))) if t else None
    notes = ['-handLog', 'YES', '-flickFeel', 'YES', '-beat', 'YES', '-swipeLog', 'YES']
    for what, app, more in (('the app', APP, []), ('the app, again', APP, []), ('the app, the films\' notes on', APP, notes), ('Settings', 'com.apple.Preferences', []), ('Settings, again', 'com.apple.Preferences', []), ('the app, a third time', APP, [])):
        sh('xcrun', 'simctl', 'terminate', U, app); time.sleep(6); t0 = time.time(); r = sh('xcrun', 'simctl', 'launch', U, app, *(['-address', BASE, '-tab', '3'] if app == APP else []), *more); pid = r.stdout.strip().split(' ')[-1]; came = time.time() - t0; was = []
        while time.time() - t0 < 20:
            c = pid.isdigit() and secs(sh('ps', '-o', 'time=', '-p', pid).stdout.strip()); was.append((round(time.time() - t0, 1), c)); time.sleep(.9)
        say(what, f'| launched after {came:.1f} s | seconds since: its processor seconds', ' '.join(f'{a}: {b}' for a, b in was), '| load', round(os.getloadavg()[0], 1), 'of', os.cpu_count())
    sh('xcrun', 'simctl', 'terminate', U, APP); time.sleep(5); w = subprocess.Popen(['sample', 'TV', '9', '-wait', '-mayDie', '-file', f'{OUT}/start-threads-{POSE}.txt'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); time.sleep(1)
    sh('xcrun', 'simctl', 'launch', U, APP, '-address', BASE, '-tab', '3')
    try: w.wait(120)
    except subprocess.TimeoutExpired: w.kill(); say('no threads')
def asked():  # the starts the stand-in was sent, in order: (clock, what)
    got = []
    for l in open('/tmp/tv-evening.log').read().splitlines():
        m = re.match(r'(\S+) play-stream (\{.*)', l)
        if m: b = json.loads(m[2]); got.append((float(m[1]), f"{b.get('video') or b.get('imdb')} " + ('restart' if b.get('restart') else f"resume {b['resume']}" if b.get('resume') else 'NO SPOT')))
    return got
def words(f, why): f.say(why, '| the page says:', *([f'"{e[0]}"' for e in f.find('^(Resumes|Start over$|Plays from|From the start|Resume)')] or ['nothing of a spot']), *(['| (its episodes are OPEN, over the line that says it)'] if f.find('^Close episodes') else []), '| the card:', *(f'"{e[0]}"' for e in f.find('^S2 E|Playing on')[:3]), '| the lip:', *(f'"{e[0]}"' for e in f.find('on the TV|^TV')[:2]))
def spots():  # where a start begins after the TV has left it: paused; played to its end, by its row; the TV out of reach; the phone away. Each as the stand-in was sent it
    get('/reset'); f = Film('37-spots'); f.launch(3); f.wait(NEXT, 25); time.sleep(4); f.tap('^' + NEXT, rest=4, top=.2); x, y = big(f)
    def left(): f.say('the TV left it at', re.findall(r'left part-way (.*)', open('/tmp/tv-evening.log').read())[-1:])
    def throw(why, want):
        n = len(asked()); words(f, why); f.flick(x, y, dy=.3); end = time.time() + 12
        while len(asked()) == n and time.time() < end: time.sleep(.2)
        f.say('SENT', why, '|', (asked()[n:] or ['NOTHING'])[0], '| wanted', want); f.wait('^TV: Pause|^Pause', 14); time.sleep(7); words(f, 'and it is on')
    get('/set?play=S2E9&at=0.4'); time.sleep(7); f.tap('^Pause', rest=3); words(f, 'paused on the TV'); get('/set?leaves=1'); time.sleep(8); left(); throw('1a paused, then left', 'the paused spot')
    get('/set?left=3'); f.say('3 s from its end, then S2 E10 by itself'); time.sleep(16); words(f, '1b S2 E10 is on'); f.screen('no "Resumes at" for the one that is on'); f.tap('^Episodes$', rest=2.5)
    for _ in range(3):  # the row before his, just over the ones in sight
        if f.find('^9\\. ', top=ROWS_TOP + .03, foot=ROWS_END): break
        nudge(f, up=True)
    f.tap('^9\\. ', rest=3, top=ROWS_TOP, foot=ROWS_END); throw('1b ended and gone on, S2 E9 by its row', 'restart')
    if f.find('^Close episodes'): f.say('NOT closed by the row: closed by its key'); back(f)
    get('/set?play=S2E10&at=0.02'); time.sleep(8); get('/set?leaves=1'); time.sleep(8); left(); f.screen('1g S2 E10 barely begun, and left'); throw('1g left at 2 %', 'the minute the page says, 0:54 and on')
    get('/set?play=S2E9&at=0.5'); time.sleep(8); get('/set?tv=going'); f.say('the TV is out of reach'); time.sleep(20); words(f, '1c while it is out'); get('/set?leaves=1'); time.sleep(1); get('/set?tv=on'); f.say('the TV is back, nothing on'); time.sleep(14); left(); throw('1c out of reach part-way, back with nothing on', 'the last read, or a fresh word further on')
    get('/set?leaves=1'); time.sleep(8); f.tap('^Start over$', rest=2); words(f, '1e Start over pressed'); n = len(asked()); f.flick(x, y, dy=.3); f.wait('^TV: Pause|^Pause', 16); time.sleep(4); f.say('SENT', '1e from the start |', (asked()[n:] or ['NOTHING'])[0], '| wanted restart'); get('/set?leaves=1'); time.sleep(8); left(); throw('1e left again in its first seconds', 'restart')
    get('/set?secs=120'); get('/set?play=S2E9&at=0.2'); f.say('an episode of two minutes, 24 s in'); time.sleep(7); leave(f, 50); f.say('the phone asleep by now, the TV stopped'); get('/set?leaves=1'); left(); time.sleep(55)
    f.launch(3, fresh=False); f.say('the phone back, its page open'); time.sleep(1.5); words(f, '1d at once'); time.sleep(8); throw('1d the phone away while it played, the TV stopped meanwhile', 'no later than where it was left, never restart'); get('/set?secs=0')
    # Watch as it stood, its rows not renewed yet, with an episode on it that has just ended by itself.
    leavepage(f); get('/reset'); f.scroll(); f.wait('S2 E9', 14); get('/set?play=S2E9&at=0.5'); time.sleep(12); get('/set?late=1'); get('/set?left=3'); f.say('1f S2 E9 ends by itself, Watch gets no new rows'); follow(f, '^Harbour Lights, S2 E|^TV: Harbour', 18, .05)
    f.screen('Watch, S2 E10 on'); e = f.find('^' + NEXT, top=.2); n = len(asked())
    if e: f.say('1f the shelf card says', f'"{e[0][0]}"', '| the lip:', *(f'"{z[0]}"' for z in f.find('^TV|on the TV')[:2])); f.flick(e[0][2], e[0][3]); end = time.time() + 12
    while e and len(asked()) == n and time.time() < end: time.sleep(.2)
    f.say('SENT 1f the shelf card of the show whose episode ended |', (asked()[n:] or ['NOTHING'])[0], '| wanted nothing: it says what is on'); f.screen('still S2 E10 on'); get('/set?late=0')
    f.say('ALL SENT', asked()); f.end()
def nextkey():  # Next on the Remote, ten times flat and four in the other two: each press sends its episode, or a line in the hand log says why not
    get('/reset'); f = Film('38-nextkey'); f.launch(3); f.wait(NEXT, 25); time.sleep(4); f.tap(NEXT, rest=3); at = row(f, '^4K'); said = []
    if at: f.flick(*at, dy=.4)
    f.wait('^Pause$', 16); time.sleep(3); f.tab('Remote', 3)
    for i in range(int(os.environ.get('NX_N', '10' if POSE == 'open' else '4'))):
        e = f.wait('^Next episode, S', 14); time.sleep((0, 3.6, 1, 2)[i % 4]); e = (f.find('^Next episode, S') or [e])[0]
        if not e: f.screen('no Next key'); break
        n, t = len(asked()), time.time(); f.say(f'NEXT {i + 1}: "{e[0]}" at {e[2]} {e[3]}'); f.touch(e, '0.08')
        while len(asked()) == n and time.time() < t + 12: time.sleep(.1)
        got = asked()[n:]; said.append(round(got[0][0] - t, 2) if got else None); f.say('  sent', got[0][1] if got else 'NOTHING in 12 s', said[-1])
        if not got:
            f.screen('nothing came of it'); time.sleep(.6)
            try: f.say('  the hand log ends:', ' / '.join(open(f.box + 'hand-log.txt').read().splitlines()[-8:]))
            except OSError: pass
        time.sleep(7)
    f.say('NEXT, from the finger to the stand-in, seconds (None: nothing sent):', said); f.end()
def late():  # how long the page goes on with what the TV has left: ten times, at no fixed moment of the app's own readings
    get('/reset'); f = Film('39-late'); f.launch(3); f.wait(NEXT, 25); time.sleep(4); f.tap('^' + NEXT, rest=4, top=.2); took = []
    for i in range(10):
        get('/set?play=S2E9&at=0.4'); time.sleep(7 + i * .53); t = time.time(); get('/set?leaves=1'); seen = None
        while not seen and time.time() < t + 12: seen = f.find('^Resumes at') and round(time.time() - t, 2); time.sleep(.05)
        read = re.findall(r'first read since it was left "(\S+) s', open('/tmp/tv-evening.log').read())[-1:]; took.append((float(read[0]) if read else None, seen)); f.say('LEFT', i + 1, '| the app asked the TV after, and the page had turned after:', took[-1]); time.sleep(3.5)
    f.say('LATE, all:', took); f.end()
def finger():  # the TV goes on to the next episode while the page is being dragged, and the finger stays down well past that
    get('/reset'); f = Film('40-finger'); f.launch(3); f.wait(NEXT, 25); time.sleep(4); f.tap('^' + NEXT, rest=3, top=.2)
    for n in (9, 10):
        get(f'/set?play=S2E{n}'); time.sleep(7); f.screen(f'S2 E{n} on'); w = threading.Thread(target=lambda: hub('path', '.5', '.75', '-1', '.5', '.5', '15', '0')); get('/set?left=1'); f.say(f'the TV goes on to S2 E{n + 1} in 6 s'); time.sleep(1.5)
        f.say('finger down'); w.start(); follow(f, '^S2 E\\d+|on the TV|^Resumes', 14); w.join(); f.say('let go'); follow(f, '^S2 E\\d+|on the TV|^Resumes', 6); f.screen('turned once he let go?'); f.scroll()
    f.end()
def versus():  # what a start costs, cold, ten each in turn on this machine: the build before, this one, and this one without the films' notes
    log = open(f'{OUT}/versus.txt', 'w'); boxes = {}; rows = {}
    def say(*a): print('versus', *a, flush=True); log.write(' '.join(map(str, a)) + '\n'); log.flush()
    notes = ['-handLog', 'YES', '-flickFeel', 'YES', '-swipeLog', 'YES']
    kinds = [('before', 'local.macpro.TVB', notes), ('this', APP, notes), ('this, no notes', APP, [])]
    def calm(*a, t=180):  # right after an install the machine can keep simctl waiting for minutes: said, and never the end of the whole part
        try: return sh(*a, t=t).stdout.strip()
        except subprocess.TimeoutExpired: say('NO answer in', t, 's:', *a[2:4]); return ''
    def settle(most=900):  # the phone still busy with its first hours: until three looks in a row find half the machine idle (its load stays in the twenties and up all through a run)
        t, good, idle = time.time(), 0, []
        while good < 3 and time.time() < t + most:
            time.sleep(8)
            try: idle.append(float(re.findall(r'([\d.]+)% idle', sh('top', '-l', '2', '-n', '0', '-s', '2').stdout)[-1]))
            except (subprocess.TimeoutExpired, IndexError): idle.append(0)
            good = good + 1 if idle[-1] >= 50 else 0
        say(f'waited {time.time() - t:.0f} s for the machine, idle {idle[-8:]} %, load {os.getloadavg()[0]:.1f}', '' if good == 3 else '| NOT at rest')
    settle()
    for a in {k[1] for k in kinds}: boxes[a] = calm('xcrun', 'simctl', 'get_app_container', U, a, 'data') + '/Library/Caches/'
    kinds = [k for k in kinds if boxes[k[1]].startswith('/Library') is False]
    if len(kinds) < 3: say('NO build before on this phone: this one alone')
    def one(app, more):
        get('/reset'); box = boxes[app]
        for n in ('beat.txt', 'eyes-ask.txt', 'stacks.txt', 'hand-log.txt'):
            if os.path.exists(box + n): os.remove(box + n)
        t0 = time.time(); pid = calm('xcrun', 'simctl', 'launch', U, app, '-address', BASE, '-tab', '3', '-beat', 'YES', *more).split(' ')[-1]; seen, n = None, 0
        while time.time() < t0 + 40 and not seen:
            n += 1; k = f'v{int(t0)}{n}'
            with open(box + 'eyes-ask.tmp', 'w') as h: h.write(k + ' \n')
            os.replace(box + 'eyes-ask.tmp', box + 'eyes-ask.txt'); end = time.time() + .6
            while time.time() < end and not os.path.exists(box + f'eyes-{k}.txt'): time.sleep(.01)
            if os.path.exists(box + f'eyes-{k}.txt') and NEXT in open(box + f'eyes-{k}.txt').read(): seen = time.time()
            time.sleep(.1)
        time.sleep(max(0, t0 + 14 - time.time()))
        b = open(box + 'beat.txt').read() if os.path.exists(box + 'beat.txt') else ''; m = re.search(r'began (\S+), here (\S+)', b)
        if pid.isdigit(): sh('kill', '-9', pid)  # its own process on this machine: no waiting for simctl
        else: calm('xcrun', 'simctl', 'terminate', U, app)
        for x in os.listdir(box):
            if re.match(r'eyes-v', x): os.remove(box + x)
        if not m or not seen or not pid.isdigit(): return None
        began, here = float(m[1]), float(m[2]); use = [(float(a) - began, float(c)) for a, c in re.findall(r'(?m)^(\S+) main \S+ s ago, used \S+ of (\S+)$', b)]
        stood = [float(c) for a, c in re.findall(r'(?m)^stood (\S+) for (\S+)$', b) if float(a) < began + 10]
        ms = [float(x) for x in re.findall(r'shelf check \d+: (\S+) ms', open(box + 'hand-log.txt').read() if os.path.exists(box + 'hand-log.txt') else '')]
        return dict(shelf=f'{sum(ms):.2f} ms in {len(ms)}' if ms else 'no word', cpu=min(use, key=lambda u: abs(u[0] - 10))[1] if use else None, page=round(seen - began, 2), stand=max(stood, default=0), here=round(here - began, 2), load=round(os.getloadavg()[0], 1))
    for name, app, more in kinds[:-1]: say('once first, not counted:', name, one(app, more)); time.sleep(5)
    settle(300)
    for i in range(14):  # ten each that were read; up to four rounds more for those that weren't
        if i >= 10 and all(sum(x is not None for x in rows[k[0]]) >= 10 for k in kinds): break
        for j in range(len(kinds)):  # each goes first as often
            name, app, more = kinds[(i + j) % len(kinds)]; time.sleep(6); r = one(app, more); rows.setdefault(name, []).append(r); say(i + 1, name, r)
    for name in rows:
        for k, what in (('cpu', 'processor seconds, first 10 s'), ('page', 'seconds to the first Watch page'), ('stand', 'longest stand of the main thread, first 10 s'), ('here', 'seconds to the app\'s own first line')):
            v = sorted(r[k] for r in rows[name] if r and r[k] is not None); base = sorted(r[k] for r in rows.get('before', []) if r and r[k] is not None)
            if v: a, b = v[len(v) // 2], base[len(base) // 2] if base else 0; say('SUM', name, '|', what, '| middle', a, '| least', v[0], '| most', v[-1], '| of', len(v), f'| against before {(a / b - 1) * 100:+.0f} %' if b else '')
def standing(f, since):  # where the app's own watch found its main thread, at the longest spell without a turn since then
    try: t = open(f.box + 'stacks.txt').read()
    except OSError: return 0, ''
    got = [(float(m[2]), m[3]) for m in re.finditer(r'(?ms)^== (\S+) main without a turn for (\S+) s\n(.*?)(?=^== |\Z)', t) if float(m[1]) >= since]
    return max(got, key=lambda g: g[0], default=(0, ''))
def first():  # opened FZ_N times with the TV out, each time from nothing: the first press on a dimmed key, then a second
    get('/reset'); get('/set?tv=off'); f = Film('33-first'); worst = []
    for i in range(int(os.environ.get('FZ_N', '10'))):
        # What drawing something for the first time leaves behind goes too, or only the first of them would be a first.
        sh('xcrun', 'simctl', 'terminate', U, APP); box = sh('xcrun', 'simctl', 'get_app_container', U, APP, 'data').stdout.strip()
        if box: sh('rm', '-rf', box + '/Library/Caches'); os.makedirs(box + '/Library/Caches', exist_ok=True)
        f.launch(0); e = f.wait('^Home$', 25); f.wait('Can.t reach the TV', 30); time.sleep(2.5)
        if i == 0: f.screen('the TV out')
        if not e: continue
        for k in (1, 2):
            t = time.time(); f.touch(e); time.sleep(2.5); long, where = standing(f, t); worst.append((i + 1, k, long))
            f.say(f'opening {i + 1}, press {k}: the longest without a turn', f'{long:.2f} s, and it stood in\n{where}' if long else 'under 0.3 s')
    f.say('without a turn for 0.3 s or more:', [w for w in worst if w[2]], 'of', len(worst), 'presses'); f.end()
def hammer():  # the TV out, dimmed keys pressed FZ_N times; with FZ_ASK=1 the screen is read all through each press, as the film that froze did just after one
    n, asks = int(os.environ.get('FZ_N', '20')), os.environ.get('FZ_ASK') == '1'
    get('/reset'); get('/set?play=S2E9'); f = Film('31-hammer'); f.launch(0, '-beat', 'YES', *os.environ.get('FZ_ARGS', '').split()); f.wait('^Pause$', 25); time.sleep(5)
    at = [(k, (f.find(rx) or [None])[0]) for k, rx in (('Home', '^Home$'), ('Up', '^Up$'), ('Next', '^(Next episode|Next$)'), ('Menu', '^Menu$'))]; at = [x for x in at if x[1]]
    get('/set?tv=going'); f.say('the TV is gone'); f.tap('^Pause$', rest=0); known, end = None, time.time() + 45
    while not known and time.time() < end: known = (f.find('Can.t reach the TV') and time.time()) or None; time.sleep(.2)
    f.say('DECLARED OUT' if known else 'NOT declared out in 45 s'); known = known or time.time(); stalls = 0; looks = [0, 0.0]
    for i in range(n):
        k, e = at[i % len(at)]; stop = threading.Event()
        def look():
            while not stop.is_set():
                t = time.time(); f.n += 1; key = f'h{f.n}'; to = f'{f.box}eyes-{key}.txt'
                with open(f.box + 'eyes-ask.tmp', 'w') as h: h.write(key + ' \n')
                os.replace(f.box + 'eyes-ask.tmp', f.box + 'eyes-ask.txt')
                while not stop.is_set() and not os.path.exists(to): time.sleep(.005)
                if os.path.exists(to): os.remove(to); looks[0] += 1; looks[1] = max(looks[1], time.time() - t)
        w = threading.Thread(target=look, daemon=True)
        if asks: w.start()
        t = time.time(); f.say(f'press {i + 1}, the dimmed {k}, {t - known:.1f} s after it was declared out'); f.touch(e); f.say('  up'); time.sleep(1.8)
        b = beats(f)[-1:]
        if not b or b[0][1] > 1 or time.time() - b[0][0] > 1.5:
            stalls += 1; f.say(f'IT STANDS STILL: {b}'); threads(f, f'stall-{stalls}-1', 3); end = time.time() + 150
            while time.time() < end and (beats(f)[-1:] or [(0, 9)])[0][1] > 1:
                time.sleep(1)
                if stalls == 1 and not os.path.exists(f'{OUT}/stall-1-2.txt') and time.time() - t > 30: threads(f, 'stall-1-2', 3)
            f.say(f'over {time.time() - t:.1f} s after the press, {time.time() - known:.1f} s after it was declared out')
        stop.set()
        if asks: w.join(3)
        if stalls >= 2: break
    x = [y for y in beats(f) if y[0] > known]; f.say(f'{stalls} stalls in {i + 1} presses; the longest without a turn {max([y[1] for y in x] or [-1]):.2f} s; the screen was read {looks[0]} times, the slowest {looks[1]:.2f} s')
    try: open(f'{OUT}/beat.log', 'w').write(f'film from {f.t0:.2f}, declared out at {known:.2f}\n' + open(f.box + 'beat.txt').read())
    except OSError: f.say('no lines from the app')
    f.end()
def gonemusic():  # the same on Music
    get('/reset'); get('/set?song=0'); f = Film('17-gonemusic'); f.launch(2); f.wait('^Pause$', 25); time.sleep(6); f.screen('Music, a song on')
    get('/set?tv=going'); f.say('the TV is gone'); f.tap('^Pause$', rest=0); said(f, 'pause pressed'); follow(f, SAYS + '|^Pause$|^Play$', 2.5)
    f.tap('^Next song$', rest=0, most=2); said(f, 'next pressed'); follow(f, SAYS + '|First Light|Second Wind|^Pause$|^Play$|^Position', 22); f.screen('known by now: the player there, dimmed, its clock standing?')
    dimmed(f, PLAY, '^Next song$', '^Previous song$'); get('/set?tv=on'); f.say('the TV is back'); time.sleep(8); f.screen('back'); f.end()
def nextep():  # an episode from a source he chose; the next from the Remote; one that doesn't start; one to its end, the lip read all through
    get('/reset'); f = Film('18-nextep'); f.launch(3); f.wait(NEXT, 25); time.sleep(4); f.tap(NEXT, rest=3); at = row(f, '^4K')
    if at: f.flick(*at, dy=.4)
    f.wait('^Pause$', 16); time.sleep(3); f.screen('S2 E9 from 4K'); f.tab('Remote', 3); f.tap('^Next episode, S2 E10', rest=0); f.wait('Sending|Starting|Opening|Loading', 3); f.screen('Next pressed: still the Remote'); f.wait('^Next episode, S2 E11', 14); time.sleep(3); f.screen('S2 E10 on')
    get('/set?fail=9'); f.tap('^Next episode, S2 E11', rest=0); f.wait('Didn.t start|Try again|Choose another|None of those', 40); time.sleep(1.5); f.screen('it did not start')
    get('/set?fail=0'); f.tap('Try again|Choose another', most=2, rest=3); f.screen('the way on'); f.wait('^(1080p|720p)', 8); time.sleep(2); f.screen('its page, to choose from')
    f.tab('Watch', 2); get('/set?play=S2E11&at=0.2'); time.sleep(3); get('/set?left=70'); f.say('70 s from its end'); follow(f, '^TV|min left|0:|^Pause$|^Play$', 84, .05); f.screen('gone on by itself')
    f.tab('Remote', 1); f.tab('Remote', 1); f.tap('^Start over', rest=1.2); f.tap('^Start over', rest=0); follow(f, '^TV: |^Start over', 10); f.screen('Previous twice: the episode before')
    time.sleep(12); e = f.find('^Start over'); f.say('' if e else 'NOT there: Previous')
    if e: f.say('PREVIOUS TWICE, a quarter second apart'); hub('twice', e[0][2], e[0][3], '.25'); f.say('  up'); follow(f, '^TV: |^Start over', 12); f.screen('the quick double: the episode before that, once')
    f.end()
def ticks():  # three episodes watched at the TV with the phone away; then Next pressed ten minutes into one
    get('/reset'); f = Film('19-ticks'); f.launch(3); f.wait('S2 E9', 25); time.sleep(3)
    leave(f, 2); get('/set?watched=S2E12'); f.say('the TV has gone on to S2 E12'); time.sleep(62)
    f.launch(3, fresh=False); f.wait('S2 E12', 12); time.sleep(3); f.tap(NEXT, rest=3); f.tap('^Episodes$', rest=2.5); f.screen('E9 to E11 watched, E12 not')
    get('/set?play=S2E12&at=0.2222'); f.say('S2 E12 on, ten minutes in'); time.sleep(3); f.tab('Remote', 3); f.tap('^Next episode, S2 E13', rest=.2); f.wait('^Next episode, S2 E14', 16); time.sleep(3)
    f.tap('^Episodes, S2', rest=3); f.screen('E12 left ten minutes in: not watched'); f.end()
def looks():  # Music with a song on: the page, its words, Up next; then Search: typed, results, one opened and back
    get('/reset'); get('/set?song=0'); f = Film('20-looks'); f.launch(2); f.wait('^Pause$', 25); time.sleep(5); f.screen('Music, a song on')
    f.tap('^Up next', rest=3); f.screen('Up next'); f.tap('^Up next|^Close', rest=3); x = .4 if POSE == 'closed' else .3; f.drag(x, .8, x, .35); time.sleep(3); f.screen('the words')
    f.tab('Search', 3); f.screen('Search'); f.tap('Shows, films', rest=2.5); f.type('harb'); f.wait(NEXT, 6); time.sleep(2); f.screen('harb')
    f.tap('^' + NEXT, rest=3.5, top=.12); f.screen('picked: the keyboard gone?'); leavepage(f); f.screen('back on Search'); f.end()
def ways():  # a page opened and left by Back and by a slow finger from the edge, twice; the tab in front tapped by a thumb that rolls
    get('/reset'); f = Film('21-ways'); f.launch(3); f.wait(NEXT, 25); time.sleep(4); w, h = dict(openup=(669, 951), closed=(466, 678), open=(951, 669))[POSE]
    for n in (1, 2):
        f.tap('^' + NEXT, rest=3, top=.2); f.screen(f'the show, opening {n}')
        if n == 1: leavepage(f, 2.5)
        else: f.say('SWIPE slowly from the edge'); f.drag(.004, .45, .9, .45, 1.4, 0); time.sleep(2.5)
        f.screen('left it')
    for r in (8, 14, 24):
        f.tap('^' + NEXT, rest=3, top=.2); c = f.find('^Watch$', top=.5 if POSE != 'open' else 0); c.sort(key=lambda e: max(float(e[2]), float(e[3])))
        if c: x, y = float(c[-1][2]), float(c[-1][3]); f.say(f'TAB Watch, the thumb rolls {r} pt'); hub('path', f'{x:.4f}', f'{y:.4f}', '0.03', f'{x + r / w * .7:.4f}', f'{y - r / h * .7:.4f}', '0.09', '0'); time.sleep(2.5); f.screen(f'after {r} pt: the page closed?')
    f.end()
def slow():  # a well TV whose readings take 2.5 s: pause, skips, play, next on the Remote, then on Music: not one note, nothing taken back
    get('/reset'); get('/set?play=S2E9'); f = Film('29-slow'); f.launch(0); f.wait('^Pause$', 25); time.sleep(5); get('/set?slow=2.5'); f.say('readings take 2.5 s from here'); time.sleep(4); f.screen('the Remote')
    K = SAYS + '|^Pause$|^Play$|^Position|too slow'
    f.tap('^Pause$', rest=0); follow(f, K, 7); f.screen('paused?'); f.tap('^Play$', rest=0); follow(f, K, 7); f.screen('playing?')
    f.tap('^Forward 10', rest=.25); f.tap('^Forward 10', rest=0); follow(f, K, 7); f.screen('twenty seconds on?')
    f.tap('^Pause$', rest=.7); f.tap('^(Play|Pause)$', rest=0); follow(f, K, 8); f.screen('pressed twice, 0.7 s apart')
    f.tap('^Next episode', rest=0); follow(f, SAYS + '|^TV: |Sending|Loading|^Next episode', 14); f.screen('the next episode')
    get('/set?slow=0'); get('/set?song=0'); f.say('a song on'); f.tab('Music', 4); get('/set?slow=2.5'); f.say('readings take 2.5 s from here'); time.sleep(3); f.screen('Music')
    f.tap('^Pause$', rest=0); follow(f, K, 7); f.screen('paused?'); f.tap('^Play$', rest=0); follow(f, K, 7); f.tap('^Next song$', rest=0); follow(f, K + '|First Light|Second Wind', 9); f.screen('the next song?')
    get('/set?slow=0'); f.end()
def lockcard():  # locked with an episode on: the card there, and the island
    get('/reset'); get('/set?play=S2E9'); f = Film('22-lockcard'); f.launch(0); f.wait('^Pause$', 25); time.sleep(6)
    r = sh(HUB, U, 'controls'); f.say('the device has', ' / '.join(r.stdout.split('\n'))[:600]); b = re.search(r'(?im)^\W*((?:Side|Lock|Sleep|Power)[^\n:]*)', r.stdout)
    sh('xcrun', 'simctl', 'launch', U, 'com.apple.Preferences'); f.say('another app in front: the island'); time.sleep(8)
    if b: r = sh(HUB, U, 'press', b.group(1).strip()); f.say('locked', r.stdout.strip()[-200:], r.stderr.strip()[-200:]); time.sleep(5); sh(HUB, U, 'press', b.group(1).strip()); f.say('and lit'); time.sleep(8)
    else: f.say('NOT locked: no such button')
    f.end()
W, H = dict(openup=(669, 951), closed=(466, 678), open=(951, 669))[POSE]
def rolled(f, name, r):  # the tab in front, tapped by a thumb that rolls that many points
    c = f.find(f'^{name}$', top=.5 if POSE != 'open' else 0); c.sort(key=lambda e: max(float(e[2]), float(e[3])))
    if not c: return f.say('NOT found: tab', name)
    x, y = float(c[-1][2]), float(c[-1][3]); f.say(f'TAB {name}, the thumb rolls {r} pt'); hub('path', f'{x:.4f}', f'{y:.4f}', '0.03', f'{x + r / W * .7:.4f}', f'{y - r / H * .7:.4f}', '0.09', '0'); time.sleep(2.5)
def refold():  # the list of episodes open while the phone is opened or folded, and back: last of its posture's parts, the phone is turned in it
    if POSE == 'openup': return
    get('/reset'); f = Film('41-refold'); f.launch(3); f.wait(NEXT, 25); time.sleep(4); f.tap('^' + NEXT, rest=3, top=.2); f.tap('^Episodes$', rest=2.5); f.landed(); f.screen('open on his episode')
    for to in ('open', 'closed') if POSE == 'closed' else ('closed', 'open'):
        f.say('the phone goes', to); sh(HUB, U, 'pose', to); time.sleep(6); f.landed(); f.screen('the phone ' + to)
    f.end()
def closes():  # the list of episodes opened and closed: by picking one, by the one he is on, by its key; at its top and further down
    get('/reset'); f = Film('23-closes'); f.launch(3); f.wait(NEXT, 25); time.sleep(4); f.tap('^' + NEXT, rest=3, top=.2)
    for why, how in (('another picked', '^10. Low Water'), ('the one he is on', '^10. Low Water'), ('its key', '^Close episodes')):
        f.tap('^Episodes$', rest=2.5); f.screen('open'); f.tap(how, rest=2.5, **({} if 'Close' in how else dict(foot=ROWS_END))); f.screen('closed by ' + why)
    f.tap('^Episodes$', rest=2); nudge(f); nudge(f); nudge(f); f.screen('further down it'); held_key(f, '^Close episodes'); f.screen('closed from there'); f.say('the list left open, the phone put away')
    f.tap('^Episodes$', rest=2.5); f.landed(); f.screen('open on his episode'); leave(f, 60); f.launch(3, fresh=False); time.sleep(3); f.landed(); f.screen('back a minute later: still on his episode?'); f.end()
def seasons():  # a long season to its end, and another season from there; the same on the Remote
    get('/reset'); f = Film('24-seasons'); f.launch(3); f.wait(NEXT, 25); time.sleep(4); f.tap('^' + NEXT, rest=3, top=.2); get('/set?play=S2E9'); time.sleep(5); f.tap('^Episodes$', rest=2.5)
    for i in range(5): nudge(f)
    f.screen('further down: the seasons in sight'); held_key(f, '^Season 3'); f.screen('Season 3'); held_key(f, '^Season 1'); f.screen('Season 1'); held_key(f, '^Close episodes')
    f.tab('Remote', 3); f.tap('^Episodes, S2', rest=3); f.screen("the Remote's list"); f.tap('^Season 3', rest=2.5); f.screen("the Remote's Season 3"); f.end()
def streams():  # four streams, then nine; coming fast, then after 3 s; the last one brought up over the bar
    get('/reset'); f = Film('25-streams'); f.launch(3); f.wait(NEXT, 25); time.sleep(4); f.tap('^' + NEXT, rest=.1, top=.2); f.wait('1080p', 8); time.sleep(3); f.screen('four streams at rest')
    f.scroll(up=False); f.screen('four, scrolled to the end'); get('/set?many=9'); get('/set?streams=3'); f.scroll(); leavepage(f)
    e = f.find('^The Night Ferry', top=.2)
    if e: f.touch(e[0]); f.say('the film opened, its streams 3 s away')
    f.wait('1080p', 9); time.sleep(3); f.screen('nine streams at rest'); f.tap('more', most=2, rest=2, top=.3); f.scroll(up=False); f.scroll(up=False); f.screen('nine, scrolled to the end'); f.end()
def calloff():  # a throw called off by pulling the lip down: from the shelf, from the page; and the next one plays
    get('/reset'); f = Film('26-calloff'); f.launch(3); f.wait(NEXT, 25); time.sleep(4); y0 = dict(openup=.135, closed=.066, open=.055)[POSE]
    def off(why):
        l = f.wait('^TV: .*(Sending|Starting|Loading|Opening)', 2); y = float(l[3]) if l else y0; f.say('pulls the lip down'); f.drag(.35, y, .35, y + .12, .18, 0); f.screen(why)
        time.sleep(9); f.screen('nine seconds on: nothing plays')
    e = f.find('^' + NEXT, top=.2)[0]; f.flick(e[2], e[3]); off('called off from the shelf')
    f.tap('^' + NEXT, rest=3, top=.2); f.flick(*big(f)); off('called off from its page')
    f.flick(*big(f)); f.wait('Sending|Starting|Loading|Opening', 3); f.wait('^Pause$', 14); time.sleep(2); f.screen('the very next one plays'); f.end()
def removes():  # songs swiped out of Up next: a long swipe, a short one and its key; gone, and still gone after the next readings
    get('/reset'); get('/set?song=0'); f = Film('27-removes'); f.launch(2); f.wait('^Pause$', 25); time.sleep(5); f.tap('^Up next', rest=3); f.screen('Up next')
    for name, far in (('Fourth Wall', .5), ('Sixth Sense', .16)):
        e = f.wait('^' + name, 4)
        if not e: continue
        x = min(.9, float(e[2]) + min(.18, float(e[4]) * .3)); f.say('swipes', name, 'to the left'); f.drag(x, e[3], max(.03, x - far), e[3], .25, 0); time.sleep(1.2)
        if far < .3: f.screen('open on Remove'); x = f'{float(e[2]) + float(e[4]) / 2 - 44 / W:.4f}'; f.say('TAP its Remove at', x, e[3]); f.touch(['', '', x, e[3]]); time.sleep(1.5)
        f.screen(name + ' removed'); time.sleep(8); f.screen('and after the next readings')
    f.end()
def tabs():  # the tab in front, by a thumb that rolls: Watch with a page open and again at its foot; Search's long results; Music with Up next open
    get('/reset'); get('/set?song=0'); f = Film('28-tabs'); f.launch(3); f.wait(NEXT, 25); time.sleep(4)
    gap = .505 if POSE == 'open' else None  # between the two columns
    for r in (8, 14, 24):
        f.tap('^' + NEXT, rest=3, top=.2); rolled(f, 'Watch', r); f.screen(f'{r} pt: the page closed?')
        f.scroll(up=False, x=gap); f.scroll(up=False, x=gap); f.screen('further down Watch'); rolled(f, 'Watch', r); f.screen(f'{r} pt: back at the top?')
    f.tab('Search', 3); f.tap('Shows, films', rest=2.5); f.type('the'); time.sleep(4); f.say('pulls the keyboard down'); x = gap or .01; f.drag(x, .45, x, .97, .5); time.sleep(1.5); f.scroll(up=False, x=gap); f.screen('results, further down'); rolled(f, 'Search', 14); f.screen('Search, 14 pt')
    f.tab('Music', 3); f.tap('^Up next', rest=3); f.screen('Up next open'); rolled(f, 'Music', 14); f.screen('Music, 14 pt'); f.end()
ALL = dict(refold=refold, versus=versus, spots=spots, nextkey=nextkey, late=late, finger=finger, start=start, hang=hang, empty=empty, freeze=freeze, hammer=hammer, first=first, returns=returns, follows=follows, resume=resume, closes=closes, seasons=seasons, streams=streams, calloff=calloff, removes=removes, tabs=tabs, slow=slow, off=off, silent=silent, gone=gone, gonemusic=gonemusic, nextep=nextep, ticks=ticks, looks=looks, ways=ways, lockcard=lockcard, away=away, show=show, play=play, clock=clock, search=search, music=music, lock=lock, pick=pick, held=held, out=out, rowfail=rowfail, card=card, dim=dim)
for p in PARTS or [k for k in ALL if k not in ('refold', 'versus', 'start', 'freeze', 'hammer', 'first')]:
    if p == 'gonemusic' and POSE != 'openup': continue  # its frames are owed once, upright
    try: wipe(); ALL[p]()
    except Exception as e: import traceback; traceback.print_exc(); print('PART', p, 'broke:', repr(e), flush=True); subprocess.run(['pkill', '-INT', '-f', f'simctl io {U} recordVideo']); time.sleep(3)
    try: open(f'{OUT}/{p}-{POSE}-tv.log', 'w').write(open('/tmp/tv-evening.log').read())
    except OSError: pass
