// Sample Chumby answers so the cloud build can screenshot every tab without a real device.
const http = require('http');
const alarm = (o) => ({ name: '', enabled: '1', time: '420', when: 'weekday', type: 'beep', arg: 'Beep', param: '', param_description: 'Beep', duration: '30', snooze: '9', auto_dismiss: '0', action: '', action_param: '', backup: '0', backupDelay: '5', own: '', ...o });
const data = {
  tok: { t: 'test' },
  // Every key the real a=sys and a=state carry (chalarm.c do_sys, do_state), so the build reads what the phone reads.
  sys: { ok: true, up: 291000, memFree: 22000, memTotal: 62000, night: 0, cached: 18000, buffers: 3600, tmpUsed: 4000, playerRss: 12000, procs: 44, pspFree: 3100, load: 0.42, wifi: 71, vol: 40, shuffle: 0, airplayOn: true, chan: 'Default', cp: '2.8.87b3', lock: '', wall: 1, ring: '', nap: 0, resets: 0, resetAt: 0, tw: ['NASA', 'BBCBreaking'], twopts: 'new 0 0 0', roms: [] },
  state: {
    ok: true, local: '', volume: 80, fade: 30, next: 0, pending: false, shuffle: 0, channel: 'Default', skipped: null,
    ringing: null, music: null, song: null, rang: null, missed: [], calOverride: 1, calTpl: null, pandoraLast: '',
    alarms: [alarm({ name: 'Work', time: '405' }), alarm({ name: 'Weekend', time: '570', when: 'weekend', enabled: '0', type: 'audio', arg: 'directurl', param_description: 'Jazz Radio' })],
    streams: [{ id: 's1', name: 'Jazz Radio', url: 'http://example.com/jazz.mp3', mimetype: 'audio/mpeg' }],
    tones: ['Beep', 'Bells', 'Chime'], channels: [{ id: 'A', name: 'Default' }, { id: 'B', name: 'News' }],
    pandora: [{ id: '1', name: 'Morning Mix' }], pandoraScan: '',
    schedule: [{ time: '22:30', cmd: 'night', val: 'on' }, { time: '07:00', cmd: 'night', val: 'off' }],
    channelNames: ['Default', 'News'], widgetNames: ['Clock', 'Weather', 'X', 'NYT Top Headlines', 'NYT'], mine: [{ name: 'X', secs: 60 }, { name: 'NYT', secs: 45 }],
  },
  chlist: { cur: 'A', names: [['W3', 'Moon Phase']], channels: [{ id: 'A', conf: [['W1', '1', '30'], ['W2', '0', '0'], ['W5', '1', '45']], list: [['#', 'Default'], ['W1', 'Clock', '30'], ['W2', 'Weather', '15'], ['W5', 'NYT Top Headlines', '45']] }, { id: 'B', conf: [], list: [['#', 'News'], ['W4', 'NYT', '45']] }] },
};
// The Chumby's clock, as a=state gives it: "now" in seconds and "local" as its wall time.
const clockNow = () => { const d = new Date(), p = n => String(n).padStart(2, '0'); return { now: Math.floor(d / 1000), local: `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}T${p(d.getHours())}:${p(d.getMinutes())}` }; };
const stateNow = v => ({ ...v, ...clockNow() });
// What the real do_save turns down, so a save the Chumby would refuse fails here too (a backupDelay of 0 cost every nap
// from 11-05 while the build saw nothing). Returns the Chumby's own error, or null.
const ALARM_KEYS = ['name', 'enabled', 'time', 'when', 'type', 'arg', 'param', 'param_description', 'duration', 'snooze', 'auto_dismiss', 'action', 'action_param', 'backup', 'backupDelay', 'own'];
// As of 510ac74 a missing or odd backupDelay is written as the stock 5, never refused; text over its length or with a
// control character is "bad text"; tpl must name an alarm in the list.
const TEXT_MAX = { name: 64, arg: 64, param: 1024, param_description: 128, action_param: 64 };
function saveProblem(f) {
  const n = +f.get('n');
  if (!/^\d+$/.test(f.get('n') || '') || n > 16) return 'bad count';
  if (f.has('tpl') && !(/^\d+$/.test(f.get('tpl')) && +f.get('tpl') < n)) return 'bad tpl';
  const range = { enabled: [0, 1], duration: [-1, 1440], snooze: [1, 120], auto_dismiss: [0, 1], backup: [0, 1], time: [0, 2e9] };
  for (let i = 0; i < n; i++) {
    for (const [k, max] of Object.entries(TEXT_MAX)) {
      const v = f.get(i + '_' + k) || '';
      if (v.length > max || /[\x00-\x1f]/.test(v)) return 'bad text';
    }
    if (!['once', 'daily', 'weekday', 'weekend', 'sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday'].includes(f.get(i + '_when'))) return 'bad choice';
    if (!['none', 'beep', 'audio', 'widget'].includes(f.get(i + '_type')) || !['', 'profile', 'nightmode', 'power', 'bright'].includes(f.get(i + '_action') || '')) return 'bad choice';
    for (const [k, [lo, hi]] of Object.entries(range)) {
      const v = f.get(i + '_' + k) || '';
      if (!/^-?\d+$/.test(v) || +v < lo || +v > hi) return 'bad number';
    }
    if (f.get(i + '_when') !== 'once' && +f.get(i + '_time') > 1439) return 'bad time';
  }
  return null;
}
http.createServer((q, s) => {
  // /reset (12-14): each posture's nap films start from a Nap that is set, and the pins from a Mac still waking.
  if (q.url === '/reset') { delete chumbyLive.livenap; delete chumbyLive.livenapfail; delete macPinsLate.n; s.end('ok'); return; }
  if (macMusic(q, s)) return;      // a stand-in Mac's Music, for Sounds' "Play a song from the Mac"
  if (chumbyScene(q, s)) return;   // the Chumby app's poses; see the block at the end
  const a = new URL(q.url, 'http://x').searchParams.get('a');
  if (a === 'save' && q.method === 'POST') {
    let body = ''; q.on('data', c => body += c);
    q.on('end', () => { const why = saveProblem(new URLSearchParams(body)); s.setHeader('content-type', 'application/json'); s.end(JSON.stringify(why ? { ok: false, error: why } : { ok: true })); });
    return;
  }
  if (a === 'state') { s.setHeader('content-type', 'application/json'); s.end(JSON.stringify(stateNow(data.state))); return; }
  if (a === 'shot') { s.setHeader('content-type', 'image/jpeg'); s.end(require('fs').readFileSync(__dirname + '/shot.jpg')); return; }
  if (a === 'cat') { s.end('<a href="/guide/AB-1/category"><img alt="Clocks"></a>'); return; }
  // Outside the live scenes nothing changes, so the two actions that are confirmed by reading the state back answer as an
  // older Chumby does, and the app goes its older way.
  if (q.method === 'POST') { s.end(a === 'once' || a === 'pstation' ? '{"ok":false,"error":"unknown action"}' : '{"ok":true}'); return; }
  if (data[a]) { s.setHeader('content-type', 'application/json'); s.end(JSON.stringify(data[a])); return; }
  s.statusCode = 404; s.end();
}).listen(9000, '127.0.0.1');
// And a sample Mac for the Mac Pro app.
// The bridge's power feeds (Connections, Fans & temperatures, Updates, Storage, Startup items).
const macPower = require('./mock-macpower.js');
const macMock = JSON.parse(require('fs').readFileSync(__dirname + '/mock-status.json'));
// The same disk as /api/mac/storage's Macintosh HD (mock-macpower.js), so the Storage tile and the page it opens agree
// (designer gate, 2026-11-19: the tile said 196 GB free of 466 GB, the page 35 GB free of 234 GB).
const macDisk = { total: 250790436864, free: 37826465792 };
macMock.disk = { total: macDisk.total, used: macDisk.total - macDisk.free, free: macDisk.free };
{ // Times relative to now, so the screenshots show what a real day looks like.
  const now = Date.now(), plan = macMock.usage.plan;
  // Read 2 minutes before each answer, not before the stand-in started: an hour into the build the shots said "Plan last
  // read 1h 2m ago" on a plan the real Mac reads every few minutes (designer, 2026-11-11). Stamped as each answer goes.
  plan.at = -4242; plan.fiveHourResets = now + 3 * 3600e3; plan.sevenDayResets = now + 4 * 86400e3;
  // As the real Mac reports it since November: Claude no longer sends a 5-hour limit for this plan.
  plan.fiveHour = null; plan.fiveHourResets = null;
  macMock.iosApps.apps.forEach(a => { if (a.expires) { a.expires = now + 6 * 86400e3; a.installedAt = now - 86400e3; } });
  macMock.usage.hours.forEach((h, i, all) => { h.t = now - (all.length - 1 - i) * 3600e3; });
  macMock.claude.sessions = [
    { name: 'Tahoe upgrade', status: 'busy', cwd: '~/code', remote: true, updated: now - 240000, key: null, restartable: false, stuck: false },
    { name: 'TV plugin', status: 'busy', cwd: '~/code', remote: true, updated: now - 7200000, key: 'tv', restartable: true, stuck: true },
    { name: 'Chumby widget', status: 'idle', cwd: '~/code', remote: true, updated: now - 3600000, key: 'chumby', restartable: true, stuck: false },
    { name: 'build', status: 'stopped', cwd: '~/code', remote: false, updated: null, key: 'build', restartable: true, stuck: false },
  ];
}
// The apps as the real Mac reports them (2026-11-07): most idle at 0 % CPU, each app's memory with its helpers', one busy,
// and one that has quit with no figures (an older Mac still listed those), which the phone must leave out.
macMock.apps = [
  { name: 'Calendar', pid: 9, front: false },
  { name: 'Claude', pid: 10, cpu: 0.7, mem: 1790000000, hidden: true, bundle: 'com.anthropic.claudefordesktop' }, { name: 'Code', pid: 11, cpu: 0, mem: 1450000000, hidden: true, bundle: 'com.microsoft.VSCode' },
  { name: 'Finder', pid: 13, cpu: 0, mem: 132000000, hidden: true, bundle: 'com.apple.finder' }, { name: 'Google Chrome', pid: 12, cpu: 14.2, mem: 2160000000, hidden: true, bundle: 'com.google.Chrome' },
  { name: 'Music', pid: 14, cpu: 0, mem: 399000000, hidden: true, bundle: 'com.apple.Music' }, { name: 'System Settings', pid: 15, cpu: 0, mem: 137000000, hidden: true, bundle: 'com.apple.systempreferences' },
  { name: 'Tailscale', pid: 16, cpu: 0, mem: 105000000, hidden: true, bundle: 'io.tailscale.ipn.macsys' }, { name: 'Terminal', pid: 17, cpu: 2.4, mem: 363000000, hidden: false, bundle: 'com.apple.Terminal' },
  // 12-21: the bridge's hidden and bundle, so the rows offer Hide or Show; the Mac's own Console keeps a plain row.
  // Round 3, real proportions: the Console hides what isn't in use, so every app is hidden but the one he showed (Terminal).
  { name: 'MacPro Console', pid: 19, cpu: 1.1, mem: 150000000, hidden: false, bundle: 'local.macpro.console' },
];
macMock.installed = ['Calendar', 'Claude', 'Code', 'Finder', 'Google Chrome', 'Music', 'Safari', 'System Settings', 'Tailscale', 'Terminal', 'TextEdit', 'VLC'];
macMock.displayOn = false;
const macStatusAt = JSON.stringify(macMock);
let macStatus = macStatusAt.replace('"at":-4242', `"at":${Date.now() - 120000}`);
setInterval(() => { macStatus = macStatusAt.replace('"at":-4242', `"at":${Date.now() - 120000}`); }, 30000);
const macProc = (pid, name, cpu, mem, locked, title, purpose, count) => ({ pid, start: 'Fri Oct 30 23:11:35 2026', name, cpu, mem: mem * 1048576, locked, title, purpose, count });
const macProcRows = [
  macProc(40, 'Google Chrome Helper', 84, 1610, null, 'Google Chrome', 'App', 9),
  macProc(41, 'WindowServer', 22, 240, 'System process', 'Screen drawing', 'Draws everything on the screen', 1),
  macProc(42, 'claude', 12, 690, 'Claude session', 'Claude session — Mac Pro app', 'A Claude Code session working on this Mac', 1),
  macProc(43, 'Music', 6, 380, null, 'Music', 'A built-in macOS app', 3),
  macProc(44, 'node', 3, 310, 'The dashboard', 'Mac Pro bridge', 'Runs the phone app’s connection to this Mac', 1),
  macProc(45, 'mds', 2.4, 190, 'System process', 'Spotlight', 'Indexes files so search finds them', 6),
  macProc(47, 'shairport-sync', 1.8, 24, 'Background service', 'AirPlay receiver', 'Receives music sent to this Mac over AirPlay', 1),
  macProc(48, 'MacProConsole', 1.1, 150, 'Background service', 'Console (Mac screen)', 'The full-screen dashboard on the Mac’s own display', 1),
  macProc(49, 'Terminal', 0.8, 346, null, 'Terminal', 'A built-in macOS app', 1),
  macProc(50, 'Finder', 0.4, 125, null, 'Finder', 'A built-in macOS app', 1),
  macProc(51, 'cloudflared', 0.2, 38, 'Background service', 'Public link', 'Keeps the public link up', 1),
  macProc(46, 'mediaanalysisd', 0, 490, 'System process', 'Photos', 'Analyses and syncs the photo library', 1),
];
// A process quit is out of the list for a minute, as on the Mac (it was told gone and listed all the same; round 6). Finder (50)
// stays even when forced, for the answer to a force that doesn't work.
const procsGone = {};
const macProcs = () => { const l = macProcRows.filter(p => !(procsGone[p.pid] && Date.now() - procsGone[p.pid] < 60000)); return JSON.stringify({ cpu: l, mem: l.slice().sort((a, b) => b.mem - a.mem) }); };
// His apps' own icons for the Apps tab, from the repo's icon sets.
const appIcon = (q, s) => { const n = decodeURIComponent(q.url.slice('/ios/icon/'.length)), f = { 'MacPro.ipa': 'Assets.xcassets', 'Chumby.ipa': 'ChumbyApp/Assets.xcassets', 'TV.ipa': 'TVApp/Assets.xcassets' }[n]; try { const png = require('fs').readFileSync(f ? require('path').join(__dirname, '..', f, 'AppIcon.appiconset/icon.png') : require('path').join(__dirname, 'mock-icons', n.replace(/\.ipa$/, '') + '.png')); s.setHeader('content-type', 'image/png'); s.end(png); } catch { s.statusCode = 404; s.end(); } };
// The Mac's routes, for the still Mac (9001) and the one whose figures move (9021).
// Apps he added himself, as the Mac reads their packages (made-up apps, no real names): Lantern with nothing found in
// public, Pebble with its GitHub releases (1.7 out, 1.6 on the phone). Kite isn't known: the Mac before this answers 404.
const ipaInfo = file => {
  const now = Date.now(), d = 86400e3;
  const base = { addedAt: now - 2 * d, installedAt: now - 2 * d, signed: { team: 'Example Team', created: now - 2 * d, expires: now + 361 * d, development: true } };
  if (file === 'Lantern.ipa') return { info: { ...base, name: 'Lantern', bundle: 'com.example.lantern', version: '2.1.0', build: '24', size: 84705521, unpacked: 171860758, minimumOS: '15.0', devices: 'iPhone and iPad', category: 'Entertainment', languages: 51, sdk: 'iOS 27.1', copyright: '', extensions: ['Widgets'], asks: [], capabilities: [], cameSigned: null, source: { kind: 'files' }, own: false }, history: null, historyPending: false };
  if (file === 'Pebble.ipa') return { info: { ...base, signed: { ...base.signed, expires: now + 340 * d }, name: 'Pebble', bundle: 'io.github.example.pebble', version: '1.6', build: '160', size: 13767495, unpacked: 46924980, minimumOS: '14.0', devices: 'iPhone and iPad', category: 'Productivity', languages: 3, sdk: 'iOS 26.2', copyright: '© 2026 Example Developer', extensions: [], asks: ['Camera', 'Saving to Photos'], capabilities: ['iCloud'], cameSigned: { team: 'Example Developer', created: now - 40 * d, expires: now + 325 * d, development: false }, source: { kind: 'link', host: 'github.com', url: 'https://github.com/example/pebble/releases/download/v1.6/Pebble.ipa' }, own: false },
    history: { from: 'GitHub', link: 'https://github.com/example/pebble/releases', by: '', entries: [
      { version: '1.7', at: now - 3 * d, notes: ['# New', 'Notes can be pinned to the top of a stack', 'A widget for the note you pinned', '# Fixed', 'Photos taken in the app keep their date', 'Search finds words inside checklists'] },
      { version: '1.6', at: now - 26 * d, notes: ['Stacks can be shared with a link', 'Dark icons for the Home Screen', 'Faster opening with thousands of notes'] },
      { version: '1.5', at: now - 74 * d, notes: [] },
      { version: '1.4.2', at: now - 400 * d, notes: ['Fixes a crash when importing from Files'] },
    ] }, historyPending: false };
  return null;
};
const termWins = [{ id: 901, name: 'dot — -zsh — 80×24', visible: true }, { id: 877, name: 'dot — claude — 112×36', visible: false }, { id: 864, name: 'dot — Check Mac system and Tailscale | dot — codex — 112×36', visible: false }, { id: 812, name: 'dot — rc.command — 80×24', visible: false }];
// A small PDF Quick Look can draw (12-15: the old one had no xref and stayed black): a letter page with a few lines.
const mockPdf = () => {
  const text = 'BT /F1 22 Tf 72 700 Td (Lease renewal) Tj /F1 12 Tf 0 -36 Td (Apartment 4C, 12 months from January 1.) Tj 0 -18 Td (Sign and return by December 31.) Tj ET';
  const objs = ['<</Type/Catalog/Pages 2 0 R>>', '<</Type/Pages/Kids[3 0 R]/Count 1>>', '<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Contents 4 0 R/Resources<</Font<</F1 5 0 R>>>>>>', `<</Length ${text.length}>>\nstream\n${text}\nendstream`, '<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>'];
  let out = '%PDF-1.4\n'; const at = [];
  objs.forEach((o, i) => { at.push(out.length); out += `${i + 1} 0 obj\n${o}\nendobj\n`; });
  const x = out.length;
  out += `xref\n0 ${objs.length + 1}\n0000000000 65535 f \n` + at.map(n => String(n).padStart(10, '0') + ' 00000 n \n').join('') + `trailer\n<</Size ${objs.length + 1}/Root 1 0 R>>\nstartxref\n${x}\n%%EOF\n`;
  return Buffer.from(out, 'latin1');
};
// Check & restart (MacCycle.swift, 12-15), by port: 9091 the last run all in order (two hours ago); 9092 a run started
// from the button, a step a second, with the bridge restarting at its end (three seconds of 503s, as the real one), then
// all in order; 9093 the last run with two that need him and one fixed.
const CYCLE_STEPS = [['network', 'Home Wi-Fi'], ['internet', 'Internet'], ['tailscale', 'Remote access'], ['tunnel', 'Public link'], ['bridge', 'Mac dashboard'], ['airplay', 'AirPlay to the Mac'], ['console', 'Console'], ['chumby', 'Chumby'], ['tv', 'TV'], ['folio', 'Folio'], ['sessions', 'Claude sessions'], ['disk', 'Disk space']];
let cycleRunAt = 0;
const cycleMock = (q, s) => {
  // 9093: Everything's own parts agree with that run (the Chumby and the TV down), so the page never says both.
  if (q.socket.localPort === 9093 && q.url.startsWith('/api/mac/health')) {
    const p = [['tailscale', 'ok', 'Running'], ['serve', 'ok', 'https → bridge'], ['bridge', 'ok', 'Answering'], ['sessions', 'ok', '6 of 6 kept running · 2 others'], ['tv', 'bad', 'The TV isn’t answering on its adb port (asleep, off, or adb turned off at the TV)'], ['letterboxd', 'ok', 'Sign-in relay running'], ['chumby', 'bad', 'Not answering (asleep, off Wi-Fi, or chumby-remote down)'], ['oclp', 'ok', 'HEALTHY: macOS 26.7.2, OCLP 3.0.0'], ['stuck', 'ok', 'Nothing stuck'], ['memory', 'ok', 'Normal pressure · 6.4 GB swap in use']];
    s.end(JSON.stringify({ ok: false, at: Date.now(), parts: p.map(([part, state, say]) => ({ part, state, say })) })); return true;
  }
  if (!q.url.startsWith('/api/mac/cycle')) return false;
  const port = q.socket.localPort, now = Date.now();
  const steps = f => CYCLE_STEPS.map(([id, name], i) => ({ id, name, ...f(id, i) }));
  if (q.url.startsWith('/api/mac/cycle/start')) { if (port === 9092 && (!cycleRunAt || now - cycleRunAt > 30000)) cycleRunAt = now; s.end('{"ok":true,"started":true}'); return true; }
  if (port === 9092 && cycleRunAt) {
    const t = (now - cycleRunAt) / 1000;
    if (t > 12.5 && t < 15.5) { s.statusCode = 503; s.end('{"error":"The Mac’s bridge is restarting. Try again in a moment.","reason":"bridge-restarting"}'); return true; }
    if (t < 16) { s.end(JSON.stringify({ id: cycleRunAt, why: 'phone', state: 'running', startedAt: cycleRunAt, endedAt: 0, held: '', line: '', steps: steps((id, i) => ({ state: i < Math.floor(t) ? 'ok' : i === Math.floor(t) || (id === 'bridge' && t >= 5) ? 'running' : 'pending', say: '' })) })); return true; }
    s.end(JSON.stringify({ id: cycleRunAt, why: 'phone', state: 'done', startedAt: cycleRunAt, endedAt: cycleRunAt + 16000, held: '', line: 'All in order · fixed Mac dashboard', steps: steps(id => ({ state: id === 'bridge' ? 'fixed' : 'ok', say: '' })) })); return true;
  }
  if (port === 9093) { s.end(JSON.stringify({ id: now - 900000, why: 'schedule', state: 'done', startedAt: now - 900000, endedAt: now - 891000, held: '', line: '2 need you: Chumby, TV', steps: steps(id => ({ state: id === 'chumby' || id === 'tv' ? 'needs-you' : id === 'folio' ? 'fixed' : 'ok', say: '' })) })); return true; }
  s.end(JSON.stringify({ id: now - 7200000, why: 'login', state: 'done', startedAt: now - 7200000, endedAt: now - 7192000, held: '', line: 'All 12 in order', steps: steps(() => ({ state: 'ok', say: '' })) }));
  return true;
};
// A zip with its files stored as they are (no compression): enough for a Pages document's preview picture.
// (crc, the PNG maker's, below.)
const storedZip = files => {
  const locals = [], centrals = []; let off = 0;
  for (const [name, data] of files) {
    const n = Buffer.from(name), sum = crc(data);
    const l = Buffer.alloc(30); l.writeUInt32LE(0x04034b50, 0); l.writeUInt16LE(20, 4); l.writeUInt32LE(sum, 14); l.writeUInt32LE(data.length, 18); l.writeUInt32LE(data.length, 22); l.writeUInt16LE(n.length, 26);
    const c = Buffer.alloc(46); c.writeUInt32LE(0x02014b50, 0); c.writeUInt16LE(20, 4); c.writeUInt16LE(20, 6); c.writeUInt32LE(sum, 16); c.writeUInt32LE(data.length, 20); c.writeUInt32LE(data.length, 24); c.writeUInt16LE(n.length, 28); c.writeUInt32LE(off, 42);
    locals.push(l, n, data); centrals.push(c, n); off += 30 + n.length + data.length;
  }
  const cd = Buffer.concat(centrals), e = Buffer.alloc(22); e.writeUInt32LE(0x06054b50, 0); e.writeUInt16LE(files.length, 8); e.writeUInt16LE(files.length, 10); e.writeUInt32LE(cd.length, 12); e.writeUInt32LE(off, 16);
  return Buffer.concat([...locals, cd, e]);
};
const appHidden = {};
// 12-22, presses that answer: an app launched from the phone is in the next status; VLC never opens; the Mac's clipboard is
// slow to come (2.5 s), and the Screen can't bring Music to the front.
const appsLaunched = [];
// Round 6, as the real bridge is: app-quit answers at once and the list changes later (Music 3 s after; Finder never goes,
// so Force Quit is offered), and upgrade-run answers at once, its log moving 3 s later and its status line 9 s later.
const appsQuit = {};
let upgradeAt = 0;
// Get, on Add from a link: the Mac says it is getting it for 6 s, then that the link had no app behind it (an example address).
let fetchAt = 0;
const withFetch = m => { const t = Date.now() - fetchAt; if (m.iosApps && t < 6000) m.iosApps.fetch = { state: 'working', message: 'Downloading' }; else if (m.iosApps && t < 20000) m.iosApps.fetch = { state: 'failed', message: 'There was no app at that link.' }; };
const seal = require('crypto').generateKeyPairSync('rsa', { modulusLength: 2048 }).publicKey.export({ format: 'jwk' });
const withHidden = t => { const ran = Date.now() - upgradeAt; if (!Object.keys(appHidden).length && !appsLaunched.length && !Object.keys(appsQuit).length && ran > 60000 && Date.now() - fetchAt > 20000) return t; const m = JSON.parse(t); withFetch(m); m.apps = (m.apps || []).filter(a => !(appsQuit[a.pid] && Date.now() > appsQuit[a.pid])); if (m.upgrade && ran > 3000 && ran < 60000) { m.upgrade.log += '\n12-23 02:10 tick: macOS 26.7.2 (25G332)'; if (ran > 9000) m.upgrade.status = m.upgrade.status.replace(/^\S+ \S+/, new Date(upgradeAt + 9000).toISOString().slice(0, 19).replace('T', ' ')); } (m.apps || []).push(...appsLaunched); (m.apps || []).forEach(a => { if (a.pid in appHidden) a.hidden = appHidden[a.pid]; }); return JSON.stringify(m); };
// The fan, its slowest speed set by the app and kept, answered as slowly as the Mac does it. /away in front of the address
// (never answering) is every scene's; here a floor of 1,600 on port 9025 is the one that fails.
let fanFloor = null;
const fanRoute = (q, s) => {
  if (q.url === '/api/mac/fans') { s.end(JSON.stringify({ t: Date.now(), stale: false, fans: [{ index: 0, name: 'Main fan', rpm: fanFloor || 792, min: 790, max: 1900, target: fanFloor || 790, mode: 'auto' }], control: { state: 'ready', mode: fanFloor ? 'floor' : 'auto', floor: fanFloor, factoryFloor: 790, max: 1900, presets: [{ name: 'A little cooler', rpm: 1000 }, { name: 'Cooler', rpm: 1300 }, { name: 'Coolest', rpm: 1600 }] } })); return true; }
  if (q.url !== '/api/mac/fans/floor') return false;
  let b = ''; q.on('data', d => { b += d; }); q.on('end', () => setTimeout(() => {
    const a = JSON.parse(b || '{}');
    if (q.socket.localPort === 9025 && a.rpm === 1600) { s.statusCode = 500; return s.end(JSON.stringify({ ok: false, error: 'The fan didn’t change. Try again.' })); }
    fanFloor = a.auto ? null : a.rpm; s.end(JSON.stringify({ ok: true }));
  }, 900));
  return true;
};
const macRoutes = (q, s, status, live) => { if (q.url.startsWith('/ios/icon/')) return appIcon(q, s); s.setHeader('content-type', 'application/json'); if (fanRoute(q, s)) return; if (cycleMock(q, s)) return; /* A program quit from Everything's Programs card (12-09): gone after a moment, as on the Mac. */ if (q.url === '/api/procs/quit') { let b = ''; q.on('data', c => { b += c; }); q.on('end', () => { let j = {}; try { j = JSON.parse(b); } catch {} /* Finder (13) and, on History's list, Music (43) hold on when asked politely, so the Force Quit path can be filmed. */ const holds = j.pid === 50 || ((j.pid === 13 || j.pid === 43) && !j.force); setTimeout(() => { if (!holds) procsGone[j.pid] = Date.now(); s.end(JSON.stringify({ gone: !holds })); }, holds ? 2500 : 700); }); return; } if (macPower(q, s)) return; if (q.url.startsWith('/api/trend')) { const now = Date.now(); if (new URL(q.url, 'http://x').searchParams.get('m') === 'disk') { /* The disk in bytes, filling slowly through a day as a real one does, with a cleanup at 4 AM-ish. */ return s.end(JSON.stringify({ points: Array.from({ length: 1440 }, (_, i) => { const v = i === 1439 ? macDisk.free : macDisk.free + (1440 - i) * 9e6 - (i > 900 ? 0 : 6e9) + 4e8 * Math.sin(i / 37); return { t: now - (1440 - i) * 60000, v, peak: v }; }) })); } const m = new URL(q.url, 'http://x').searchParams.get('m'); if (m && m.startsWith('temp:')) { const c = (JSON.parse(macStatus).temps.find(t => 'temp:' + t.name === m) || { c: 45 }).c; return s.end(JSON.stringify({ points: Array.from({ length: 1440 }, (_, i) => { const v = i === 1439 ? c : c - 4 + 3 * Math.sin(i / 90) + 1.5 * Math.sin(i / 11); return { t: now - (1440 - i) * 60000, v, peak: v + 1 }; }) })); } /* Speeds in bytes a second, ending at the figure the Status tile shows, so the two screens agree. */ const scale = m === 'rx' ? 1500 : m === 'tx' ? 260 : 1, end = m === 'rx' ? 52000 : m === 'tx' ? 9000 : null; return s.end(JSON.stringify({ points: Array.from({ length: 1440 }, (_, i) => { const v = 14 + 9 * Math.sin(i / 90) + 5 * Math.sin(i / 7) + (i % 211 < 12 ? 38 : 0); const pv = i === 1439 && end ? end : Math.max(1, v) * scale; return { t: now - (1440 - i) * 60000, v: pv, peak: scale === 1 ? Math.min(100, v + 12) : Math.max(pv, (v + 12) * scale) }; }).filter((_, i) => i < 600 || i > 660) })); } if (q.url.startsWith('/api/ios-history')) { const file = new URL(q.url, 'http://x').searchParams.get('file'), now = Date.now(), told = JSON.parse(require('fs').readFileSync(require('path').join(__dirname, '..', 'whats-new.json'), 'utf8'))[file] || {}; return s.end(JSON.stringify({ builds: Object.keys(told).sort((x, y) => y - x).map((b, i) => ({ build: b, at: now - (i < 3 ? (2 + 3 * i) : 26 + 20 * i) * 3600000, notes: told[b] })) })); } if (q.url.startsWith('/api/ios-info')) { /* A second late, as a Mac over Tailscale is: the first open must not fill in. */ const i = ipaInfo(new URL(q.url, 'http://x').searchParams.get('file')); return setTimeout(() => { if (!i) { s.statusCode = 404; return s.end('{"error":"not found"}'); } s.end(JSON.stringify(i)); }, 1000); } if (q.url.startsWith('/api/term')) return s.end(JSON.stringify({ running: true, text: '╭─ Claude Code ─╮\n\n> fix the widget\n\n⏺ Updated widget.swift\n\n  Teach auto mode about your environment?\n  ❯ 1. Yes\n    2. Not now\n    3. Don\'t show again\n\n  Enter to confirm · Esc to cancel' })); /* Downloads on the Mac (macpro-remote-1214): a folder of his kind of files, From iPhone inside it, and a fetch that takes a moment. */ if (q.url.startsWith('/api/files/list')) { const now = Date.now(), sub = new URL(q.url, 'http://x').searchParams.get('path') || '', place = new URL(q.url, 'http://x').searchParams.get('place') || 'downloads'; if (place === 'documents') return setTimeout(() => s.end(JSON.stringify({ place, path: '', name: 'Documents', denied: true, asking: true, files: [] })), 300); if (place === 'desktop') return setTimeout(() => s.end(JSON.stringify({ place, path: '', name: 'Desktop', total: 3, files: [['Shift swap.pages', 2.2e6, 40, false], ['Notes.txt', 3.4e3, 600, false], ['Old Mac stuff', null, 30000, true]].map(([name, size, min, dir, pkg]) => ({ name, size, at: now - min * 60000, dir, ...(pkg ? { pkg: true } : {}), ...((!dir && /\.(png|pdf|heic)$/i.test(name)) || pkg ? { thumb: true } : {}) })) })), 300); /* Round 5: Receipts holds 2026, which holds December (three levels), and a folder under Downloads is read in 1.5 s, as the real bridge is slower than the top: the read-ahead must hide it. */ const nested = { 'Receipts': [['2026', null, 2900, true], ['Old receipts.pdf', 120e3, 90000, false]], 'Receipts/2026': [['December', null, 2900, true], ['November.pdf', 98e3, 40000, false]], 'Receipts/2026/December': [['Con Ed.pdf', 88e3, 2900, false], ['Verizon.pdf', 64e3, 3100, false]] }; const rows = sub === 'From iPhone' ? [['IMG_4126.HEIC', 2.9e6, 4], ['Boarding pass.pdf', 310e3, 52], ['Trip.mov', 48e6, 4000]].map(([name, size, min]) => ({ name, size, at: now - min * 60000, dir: false, ...(/\.(png|pdf|heic)$/i.test(name) ? { thumb: true } : {}) })) : nested[sub] ? nested[sub].map(([name, size, min, dir]) => ({ name, size, at: now - min * 60000, dir, ...(!dir && /\.pdf$/i.test(name) ? { thumb: true } : {}) })) : sub ? [] : [['Lease renewal.pdf', 820e3, 3, false], ['From iPhone', null, 4, true], ['Screenshot 2026-12-13 at 22.14.06.png', 1.4e6, 95, false], ['chumby-firmware-1.0.7.zip', 61e6, 300, false], ['Receipts', null, 2900, true], ['Visual Studio Code.app', null, 6000, false, true], ['setlist.txt', 2.1e3, 9000, false], ['IMG_3988.MOV', 212e6, 14000, false]].map(([name, size, min, dir, pkg]) => ({ name, size, at: now - min * 60000, dir, ...(pkg ? { pkg: true } : {}), ...((!dir && /\.(png|pdf|heic)$/i.test(name)) || pkg ? { thumb: true } : {}) })); return setTimeout(() => s.end(JSON.stringify({ path: sub, name: sub ? sub.split('/').pop() : 'Downloads', total: rows.length, files: rows })), sub ? 1500 : 300); } if (q.url.startsWith('/api/files/thumb')) { /* An app's own icon, as the bridge draws it from its .icns (12-21: a pale square read as no icon). */ if (/\.app(&|$)/.test(decodeURIComponent(q.url))) { s.setHeader('content-type', 'image/png'); return s.end(require('fs').readFileSync(require('path').join(__dirname, 'mock-icons', 'mac-app.png'))); } return http.get('http://127.0.0.1:9002/' + (/IMG|Screenshot/.test(decodeURIComponent(q.url)) ? 'poster.png' : 'square.png'), r => { s.setHeader('content-type', 'image/png'); r.pipe(s); }).on('error', () => { s.statusCode = 404; s.end(); }); } if (q.url.startsWith('/api/files/open')) { return setTimeout(() => s.end(JSON.stringify({ ok: true, say: 'Opened on the Mac.' })), 600); } if (q.url.startsWith('/api/files/get')) { const want = new URL(q.url, 'http://x').searchParams.get('path') || ''; if (/\.png$/.test(want)) { return http.get('http://127.0.0.1:9002/art.png', r => { const parts = []; r.on('data', c => parts.push(c)); r.on('end', () => { const b = Buffer.concat(parts); s.setHeader('content-type', 'application/octet-stream'); s.setHeader('content-length', b.length); setTimeout(() => s.end(b), 800); }); }).on('error', () => { s.statusCode = 502; s.end(); }); } /* A film and a Pages document (12-21 round 3), so Quick Look's drawing of both is filmed: the film is one this run already recorded, the document a zip holding its preview picture, as Pages saves it. */ if (/\.mov$/i.test(want) || /\.pages$/i.test(want)) { let b; try { /* Round 5: a real Pages document, Apache Tika's openly licensed test file (Apache-2.0, tika-parser-apple-module test-documents/testPages.pages), never one of his. */ b = /\.mov$/i.test(want) ? require('fs').readFileSync(require('fs').existsSync('dist/qlsample.mov') ? 'dist/qlsample.mov' : require('fs').readdirSync('dist').filter(f => /^macpro-gear.*\.mp4$/.test(f)).map(f => 'dist/' + f)[0]) : require('fs').readFileSync(require('path').join(__dirname, 'testPages.pages')); } catch (e) { s.statusCode = 404; return s.end('{"error":"not found"}'); } s.setHeader('content-type', 'application/octet-stream'); s.setHeader('content-length', b.length); return setTimeout(() => s.end(b), 1200); } const body = /\.txt$/.test(want) ? Buffer.from('Setlist, Friday\n\n1. Blackout\n2. Starting Over\n3. Everything Now\n4. Pretty Boy Swag\n') : mockPdf(); s.setHeader('content-type', 'application/octet-stream'); s.setHeader('content-length', body.length); return setTimeout(() => s.end(body), 1200); } if (q.url.startsWith('/api/files/recent')) { const now = Date.now(); return s.end(JSON.stringify({ folder: '~/Downloads/From iPhone', files: [['IMG_4126.HEIC', 2.9e6, 4], ['Boarding pass.pdf', 310e3, 52], ['apple.com.webloc', 240, 190], ['Shopping list.txt', 1.2e3, 1500], ['Trip.mov', 48e6, 4000], ['IMG_4101.HEIC', 3.1e6, 9000]].map(([name, size, min]) => ({ name, size, at: now - min * 60000, dir: false })) })); } if (q.url.startsWith('/api/mac/health')) { const p = [['tailscale', 'Running'], ['serve', 'https → bridge'], ['bridge', 'Answering'], ['sessions', '6 of 6 kept running · 2 others'], ['tv', 'Connected'], ['letterboxd', 'Sign-in relay running'], ['chumby', 'Answering'], ['oclp', 'HEALTHY: macOS 26.7.2, OCLP 3.0.0'], ['stuck', 'Nothing stuck'], ['memory', 'Normal pressure · 6.4 GB swap in use']]; return s.end(JSON.stringify({ ok: true, at: Date.now(), parts: p.map(([part, say]) => ({ part, state: 'ok', say })) })); } if (q.url.startsWith('/api/mac/prerestart')) { const p = [['oclp', 'Patches healthy'], ['updates', 'No macOS update will install'], ['filevault', 'Off; no password at boot'], ['autologin', 'Logs in by itself'], ['tailscale', 'Starts at login'], ['work', 'Nothing long-running'], ['keep', 'Scripts from /tmp kept in ~/.local/share/keep-after-reboot']]; return s.end(JSON.stringify({ ok: true, at: Date.now(), parts: p.map(([part, say]) => ({ part, state: 'ok', say })) })); } /* Each apps film starts from the Mac as it was (every app hidden but Terminal). */ if (q.url === '/mock/reset-apps') { Object.keys(appHidden).forEach(k => delete appHidden[k]); appsLaunched.length = 0; Object.keys(appsQuit).forEach(k => delete appsQuit[k]); return s.end('{"ok":true}'); } /* One app hidden or shown (12-21 round 3): the next status says so, as the Mac's does, so the phone's check of its answer passes. Terminal can be hidden, Chrome shown. */ if (q.url === '/api/action/app-hide' || q.url === '/api/action/app-show') { let b = ''; q.on('data', c => { b += c; }); q.on('end', () => { let j = {}; try { j = JSON.parse(b); } catch {} const hide = q.url.endsWith('hide'); appHidden[j.pid] = hide; /* The bridge's answer (showfront 12-21): its own reading after the press. Show is ok only in front; with the Mac's display asleep (his usual) it's shown but can't be in front: ok:false, asleep:true, HTTP 500. */ let awake = true; try { awake = JSON.parse(status()).displayOn !== false; } catch {} const a = hide ? { ok: true, hidden: true } : awake ? { ok: true, hidden: false, frontmost: true } : { ok: false, hidden: false, frontmost: false, asleep: true, error: 'The Mac’s display is asleep. It’s shown and comes up in front when the display wakes.' }; setTimeout(() => { if (!a.ok) s.statusCode = 500; s.end(JSON.stringify(a)); }, 300); }); return; } if (q.url === '/api/action/app-open' || q.url === '/api/action/app-activate') { let b = ''; q.on('data', c => { b += c; }); q.on('end', () => { let j = {}; try { j = JSON.parse(b); } catch {} const bad = j.name === 'VLC' || j.bundle === 'com.apple.Music'; setTimeout(() => { if (bad) { s.statusCode = 500; return s.end('{"ok":false}'); } if (j.name && !appsLaunched.some(a => a.name === j.name)) appsLaunched.push({ name: j.name, pid: 900 + appsLaunched.length, cpu: 0, mem: 210e6, hidden: false, bundle: 'com.apple.' + j.name }); s.end('{"ok":true}'); }, bad ? 1500 : 2000); }); return; } if (q.url === '/api/action/upgrade-run') { q.resume(); /* 9025's Mac takes it and nothing starts, as when a check already runs. */ if (q.socket.localPort !== 9025 && Date.now() - upgradeAt > 60000) upgradeAt = Date.now(); return setTimeout(() => s.end('{"ok":true}'), 400); } if (q.url === '/api/action/ios-fetch') { q.resume(); fetchAt = Date.now(); return setTimeout(() => s.end('{"ok":true}'), 700); } if (q.url === '/api/seal') return s.end(JSON.stringify({ nonce: 'mock', jwk: seal })); if (q.url === '/api/action/app-quit' || q.url === '/api/action/app-kill') { let b = ''; q.on('data', c => { b += c; }); q.on('end', () => { let j = {}; try { j = JSON.parse(b); } catch {} if (j.pid !== 13 || q.url.endsWith('kill')) appsQuit[j.pid] = Date.now() + 3000; setTimeout(() => s.end('{"ok":true}'), 200); }); return; } if (q.url === '/api/clipboard') { if (q.method === 'POST') { q.resume(); q.on('end', () => setTimeout(() => s.end('{"ok":true}'), 1500)); return; } return setTimeout(() => s.end(JSON.stringify({ text: 'Sample text from the Mac', count: 4 })), 2500); } if (q.url.startsWith('/api/action/show-all')) { termWins.forEach(w => { w.visible = true; }); return s.end('{"ok":true}'); } if (q.url.startsWith('/api/action/hide-others')) { termWins.forEach((w, i) => { if (i > 0) w.visible = false; }); return s.end('{"ok":true}'); } if (q.url.startsWith('/api/mac/terminal-windows')) { /* Terminal's windows as his Mac has them: the new one, and live sessions hidden behind it (Show All and Hide Others change them). */ return s.end(JSON.stringify({ windows: termWins })); } if (q.url.startsWith('/api/mac/windows')) { /* The Screen's sample picture (RemoteScreen.showSample): one Terminal window in front. */ return s.end(JSON.stringify({ display: { w: 1680, h: 1050 }, front: { name: 'Terminal', pid: 463, bundle: 'com.apple.Terminal' }, windows: [{ pid: 463, app: 'Terminal', x: 240, y: 230, w: 900, h: 620 }], apps: [['Terminal', 463, 'com.apple.Terminal', false, true], ['Safari', 498, 'com.apple.Safari', true, false], ['Finder', 519, 'com.apple.finder', true, false], ['Music', 530, 'com.apple.Music', true, false], ['MacPro Console', 81465, 'local.macpro.console', false, false]].map(([name, pid, bundle, hidden, front]) => ({ name, pid, bundle, hidden, front })) })); } if (q.url === '/api/live' && live) return s.end(live()); s.end(q.url === '/api/status' ? withHidden(status()) : q.url === '/api/procs' ? macProcs() : '{}'); };
http.createServer((q, s) => macRoutes(q, s, () => macStatus.replace('"healthBad":0', '"healthBad":0,"healthAt":' + (Date.now() - 240e3)))).listen(9001, '127.0.0.1').on('upgrade', (q, k) => mockScreen(q, k));
// The fan slow to answer, each of its readings: 0.3 s on 9331, 3 s on 9332, 8 s on 9333, never on 9334. On 9335 the Mac
// answers for 12 s and then not at all (a minute's quiet, or /from-now, starts it afresh); on 9336 it is gone from 12 s to 45 s. On 9337
// every page's own reading comes 3 s after it is asked for, the Mac's status and its live figures at once.
const slowFan = { 9331: 300, 9332: 3000, 9333: 8000, 9334: Infinity }; let goneFrom = 0, goneAsked = 0;
for (const p of [9331, 9332, 9333, 9334, 9335, 9336, 9337]) http.createServer((q, s) => {
  if (q.url === '/from-now') { goneFrom = goneAsked = Date.now(); return s.end(); }
  if (p === 9335 || p === 9336) { if (Date.now() - goneAsked > 60000) goneFrom = Date.now(); goneAsked = Date.now(); const t = Date.now() - goneFrom; if (t > 12000 && (p === 9335 || t < 45000)) return; }
  const go = () => macRoutes(q, s, liveMacStatus, liveMacLive), wait = p === 9337 ? (/^\/api\/(status|live)/.test(q.url) || q.method !== 'GET' ? 0 : 3000) : q.url === '/api/mac/fans' ? slowFan[p] || 0 : 0;
  if (!wait) go(); else if (wait < Infinity) setTimeout(go, wait);
}).listen(p, '127.0.0.1').on('upgrade', (q, k) => mockScreen(q, k));
// The same Mac with its display awake (round 3): Show on the Mac brings the app in front and says so.
http.createServer((q, s) => macRoutes(q, s, () => macStatus.replace('"displayOn":false', '"displayOn":true'))).listen(9025, '127.0.0.1').on('upgrade', (q, k) => mockScreen(q, k));
// The apps he added, a trouble a port (mock-installs.js, 9141 to 9146).
require('./mock-installs.js')((q, s, status) => macRoutes(q, s, status), () => macStatus, (q, k) => mockScreen(q, k));
// Round 5: the nightly install given up on (macOS page: "Start 26.7.3 again" takes him to the Upgrade section).
http.createServer((q, s) => macRoutes(q, s, () => macStatus.replace('"status":"2026-11-13 03:32:47 HEALTHY: macOS 26.7.2 (25G332), OCLP 3.0.0-rc.5"', '"status":"2026-11-13 03:32:47 BLOCKED: macOS Tahoe 26.7.3-25G342 failed 4 times"'))).listen(9026, '127.0.0.1').on('upgrade', (q, k) => mockScreen(q, k));
// The same Mac with its readings changing every second, as the real one's do, for the films of a page pulled past
// its end and let go while readings land (Richard, 2026-11-08: "it doesnt bounce back naturally its like a sudden move
// back"): the CPU and memory figures, the history lines, a reading that's seldom there, and an app that comes and goes
// in Open on the Mac, so rows change height. Only on its own port: every other shot keeps the still Mac.
const liveHist = { v: null, at: 0 };
const liveMac = () => {
  const n = Math.floor(Date.now() / 1000), m = JSON.parse(macStatus);
  m.cpu.total = 8 + (n * 7) % 41; m.cpu.per = m.cpu.per.map((v, i) => 3 + ((n * 13 + i * 5) % 57));
  m.mem.used = 1.2e10 + ((n * 11) % 23) * 2e8;
  m.load = [0.8 + (n % 9) / 4, 1.1, 0.9];
  m.net.rxRate = 20000 + ((n * 17) % 61) * 3000; m.net.txRate = 4000 + ((n * 5) % 13) * 900;
  // One rolling history, a sample added and the oldest dropped each second, as the bridge's own ring.
  // Each new sample from the still Mac's own history (never from the rolling one, whose products decayed to nothing
  // within the hour: the charts lay flat at the foot open flat, gate on 5dea295).
  if (!liveHist.v) { liveHist.v = JSON.parse(JSON.stringify(m.hist)); liveHist.base = JSON.parse(macStatus).hist; liveHist.at = n; }
  for (; liveHist.at < n; liveHist.at++) for (const k of Object.keys(liveHist.v)) { const h = liveHist.v[k], b = liveHist.base[k]; h.push(b[(liveHist.at + k.length) % b.length] * (0.7 + (liveHist.at % 5) / 8)); h.shift(); }
  m.hist = JSON.parse(JSON.stringify(liveHist.v));
  // The cards agree with the line's newest sample, as the bridge's busier card is that sample (12-09).
  if (m.gpu && m.hist.gpu) { const g = Math.round(m.hist.gpu[m.hist.gpu.length - 1]); m.gpu.gpus[0].busy = g; m.gpu.total = Math.max(g, m.gpu.gpus[1].busy); }
  m.temps.forEach((t, i) => { t.c = Math.round(t.c + ((n * (i + 3)) % 7) - 3); });
  // Every 8 s a figure loses and gains a digit, for the films of a unit beside its rolling number (gate 2 on
  // chumby-fix-1127): CPU 100 %, 99, 9, 10; the first sensor 100°F, then 99°F.
  const step = n % 8;
  if (step < 4) m.cpu.total = [100, 99, 9, 10][step];
  if (step === 0) m.temps[0].c = 37.8; else if (step === 1) m.temps[0].c = 37.2;
  if (n % 2) m.apps.push({ name: 'TextEdit', pid: 18, cpu: 0, mem: 88000000, hidden: true, bundle: 'com.apple.TextEdit' });
  if (n % 3 === 0) m.apps.splice(m.apps.findIndex(a => a.name === 'Music'), 1);
  return m;
};
const liveMacStatus = () => JSON.stringify(liveMac());
const liveMacLive = () => { const m = liveMac(); return JSON.stringify({ uptime: m.uptime, load: m.load, cpu: m.cpu, mem: m.mem, net: m.net, hist: m.hist, temps: m.temps, displayOn: m.displayOn }); };
http.createServer((q, s) => macRoutes(q, s, liveMacStatus, liveMacLive)).listen(9021, '127.0.0.1').on('upgrade', (q, k) => mockScreen(q, k));
// The same Mac under load (9031), as his was on 2026-11-11: every reading takes 2 to 5 s to come and every seventh
// never comes at all. The Mac is there the whole time, so the app must never say it can't reach it.
let slowReads = 0;
http.createServer((q, s) => {
  if (!/^\/api\/(live|status)/.test(q.url)) return macRoutes(q, s, liveMacStatus, liveMacLive);
  if (++slowReads % 7 === 0) return q.socket.destroy();
  setTimeout(() => macRoutes(q, s, liveMacStatus, liveMacLive), 2000 + (slowReads * 733) % 3000);
}).listen(9031, '127.0.0.1').on('upgrade', (q, k) => mockScreen(q, k));
// The Mac as his really reads (9041), for the films of Status at rest and pulled (Richard, 2026-11-11: "that same
// resizing issue in the mac pro app is still happening"): the shape of the bridge's own answers on a busy night (made-up
// values, nothing of his). Eight top processes whose names and order change with each reading, some long; network rates
// from a few KB/s to tens of MB/s, so a figure's width changes; 120-point histories; the uptime counting on; the health
// counted (healthBad 0); every reading 0.1 to 0.9 s late, as over Tailscale with the Mac loaded. Asked for at the phone's
// own pace (live every second, everything every 10 s), never faster.
const realBoot = Date.now() / 1000 - 49000;
const realNames = ['Claude Code', 'node', 'WindowServer', 'Google Chrome Helper (Renderer)', 'awk', 'sysmond', 'otool-classic', 'fileproviderd', 'mds_stores', 'Code Helper (Plugin)', 'kernel_task', 'swift-frontend'];
const realMac = () => {
  const now = Date.now() / 1000, n = Math.floor(now), m = JSON.parse(macStatus);
  m.uptime = Math.floor(now - realBoot);
  m.healthBad = 0;
  m.cpu.total = 80 + (n * 7) % 19; m.cpu.per = m.cpu.per.map((v, i) => 70 + ((n * 13 + i * 5) % 30));
  m.mem.used = 1.45e10 + ((n * 11) % 23) * 3e7; m.mem.total = 34359738368;
  m.load = [29 + (n % 9), 33.4, 28.3];
  const rx = [3477, 21907, 48427151, 159693, 6879, 628813, 12716515, 42351], tx = [2971, 746060, 17843, 311321, 4296, 819439, 9610, 148404];
  m.net.rxRate = rx[n % rx.length] * (0.9 + (n % 3) / 10); m.net.txRate = tx[(n * 3) % tx.length];
  m.hist.gpu = Array.from({ length: 120 }, (_, i) => 28 + ((n - 120 + i) * 5) % 17); for (const k of Object.keys(m.hist).filter(k => k !== 'gpu')) { const h = Array.from({ length: 120 }, (_, i) => { const j = n - 120 + i; return k === 'cpu' ? 80 + (j * 7) % 19 : k === 'mem' ? 43 + (j % 3) : (rx[(j * 5) % rx.length] / (k === 'tx' ? 9 : 1)); }); m.hist[k] = h; }
  m.temps = [['CPU', 81.7], ['GPU A', 62.9], ['GPU B', 63.1], ['Memory', 59.2], ['Chipset', 59], ['Drive', 52.1], ['Power supply', 63.8], ['Intake air', 30.6]].map(([name, c], i) => ({ name, c: Math.round((c + ((n * (i + 3)) % 5) * 0.4 - 0.8) * 10) / 10 }));
  m.gpu = { gpus: [{ busy: 30 + (n % 9), vramUsed: 6.1e8, vramTotal: 1.088e9 }, { busy: 6 + (n % 5), vramUsed: 4.2e8, vramTotal: 1.652e9 }], total: 30 + (n % 9) }; m.procs = Array.from({ length: 8 }, (_, i) => { const name = realNames[(n * 5 + i * 7) % realNames.length]; return { pid: 1000 + ((n + i * 3) % 12), cpu: Math.round((24.8 - i * 2.6 + (n % 4)) * 10) / 10, mem: Math.round(((n + i) % 7) * 6) / 10, name }; });
  m.disk.free = macDisk.free - (n % 50) * 4e5; m.disk.total = macDisk.total; m.disk.used = m.disk.total - m.disk.free;
  m.at = n * 1000;
  return m;
};
const realLive = () => { const m = realMac(); return JSON.stringify({ uptime: m.uptime, load: m.load, cpu: m.cpu, mem: m.mem, net: m.net, hist: m.hist, temps: m.temps, displayOn: m.displayOn }); };
let realReads = 0;
http.createServer((q, s) => {
  if (!/^\/api\/(live|status)/.test(q.url)) return macRoutes(q, s, () => JSON.stringify(realMac()), realLive);
  setTimeout(() => macRoutes(q, s, () => JSON.stringify(realMac()), realLive), 100 + (++realReads * 373) % 800);
}).listen(9041, '127.0.0.1').on('upgrade', (q, k) => mockScreen(q, k));
// The same Mac on 9042, where an alert (and an eighth app) arrives 20 s after the app first asks: for the film that leaves
// Status for Apps while it comes, then goes back (resize regate: a tab coming back must not change in one frame).
let alertFrom = 0, alertAsked = 0;
const alertMac = () => { const m = realMac(); if (Date.now() - alertFrom > 20000) { m.alerts = [{ id: 'temp:CPU', level: 'warning', kind: 'temp', metric: 'CPU', title: 'CPU is hot', detail: '192°F', since: alertFrom + 20000, c: 89 }]; m.healthBad = 1; } return m; };
http.createServer((q, s) => { if (!alertFrom || Date.now() - alertAsked > 25000) alertFrom = Date.now(); alertAsked = Date.now(); macRoutes(q, s, () => JSON.stringify(alertMac()), realLive); }).listen(9042, '127.0.0.1').on('upgrade', (q, k) => mockScreen(q, k));
// A cold open over a slow link (9051): every reading takes 4 s to come, so the app opens on last time's figures and must
// look fully live, never dimmed, while the first answer comes (Richard, 2026-11-12: "it was slightly darkened").
http.createServer((q, s) => {
  if (!/^\/api\/(live|status)/.test(q.url)) return macRoutes(q, s, liveMacStatus, liveMacLive);
  setTimeout(() => macRoutes(q, s, liveMacStatus, liveMacLive), 4000);
}).listen(9051, '127.0.0.1').on('upgrade', (q, k) => mockScreen(q, k));
// A Mac that doesn't answer for 40 s from GET /arm (9052), then answers again: nothing may be said before ~25 s.
let deadUntil = 0;
http.createServer((q, s) => {
  if (q.url === '/arm') { deadUntil = Date.now() + 40000; return s.end('armed'); }
  if (Date.now() < deadUntil && /^\/api\//.test(q.url)) return;   // never answered: the request hangs until the app gives up
  macRoutes(q, s, liveMacStatus, liveMacLive);
}).listen(9052, '127.0.0.1').on('upgrade', (q, k) => mockScreen(q, k));
// The same Mac behind his link's speed, for the Screen's first picture as he waits for it (2026-11-07).
http.createServer((q, s) => { if (q.url.startsWith('/ios/icon/')) return appIcon(q, s); s.setHeader('content-type', 'application/json'); s.end(q.url === '/api/status' ? macStatus : '{}'); }).listen(9011, '127.0.0.1').on('upgrade', (q, k) => mockScreen(q, k, true));
// The same Mac opened while its display is asleep or waking, as Screen Sharing really answers then (2026-11-10): a 2 x 2
// rectangle for the first whole-screen request, then only what changes, and the whole screen only when asked again.
http.createServer((q, s) => { if (q.url.startsWith('/ios/icon/')) return appIcon(q, s); s.setHeader('content-type', 'application/json'); s.end(q.url === '/api/status' ? macStatus : '{}'); }).listen(9012, '127.0.0.1').on('upgrade', (q, k) => mockScreen(q, k, false, true));
// And that Mac sitting idle: after the 2 x 2 answer nothing on it changes, so it sends nothing until asked again.
http.createServer((q, s) => { if (q.url.startsWith('/ios/icon/')) return appIcon(q, s); s.setHeader('content-type', 'application/json'); s.end(q.url === '/api/status' ? macStatus : '{}'); }).listen(9013, '127.0.0.1').on('upgrade', (q, k) => mockScreen(q, k, false, 'idle'));
// The Screen as video (mp-screen): the bridge's H.264 path, replayed from a stream its own helper made.
// A Mac with Apple Music's lyrics up (ci/mock-macpower.js reads the port): the Dashboard's Music section with its card aside.
// 9061 also has nothing left on the Mac's screen, for Status without its notifications row.
for (const p of [9061, 9062, 9063, 9064, 9065, 9066, 9067, 9068, 9069, 9070, 9071, 9072]) http.createServer((q, s) => macRoutes(q, s, () => p === 9061 ? macStatus.replace(/"macNotifications":\s*\d+/, '"macNotifications":0') : macStatus)).listen(p, '127.0.0.1');
// The Mac's troubles, a port each (mock-link.js): restarting, busy, a dead connection, one slow page, music that stops answering.
require('./mock-link.js')((q, s) => macRoutes(q, s, liveMacStatus, liveMacLive), (q, k) => mockScreen(q, k));
// What stood between this app and his phone (mock-land.js, 9151 to 9157).
require('./mock-land.js')((q, s) => macRoutes(q, s, liveMacStatus, liveMacLive), () => macStatus, (q, k) => mockScreen(q, k));
// 12-12, Claude's sign-in (claude-auth.js on the bridge): 9081 signed in, 9082 ending in two days, 9083 needing sign-in
// (with its Status banner row), 9084 the sheet's sign-in going through (signed in after the code), 9085 a code that didn't work.
const authSignedAt = {};
const claudeAuthMac = p => {
  const j = JSON.parse(macStatus), now = Date.now(), D = 864e5;
  const st = p === 9081 || (p === 9084 && authSignedAt[p] && now - authSignedAt[p] < 30000) ? 'ok' : p === 9082 ? 'expiring' : 'needed';
  j.claude.auth = { state: st, email: 'name@example.com', expiresAt: now + (st === 'ok' ? 27 * D : st === 'expiring' ? 2 * D : -3600e3), checkedAt: now };
  if (st !== 'ok') j.alerts = [{ id: 'claude:signin', level: st === 'needed' ? 'critical' : 'warning', kind: 'claude', metric: null, since: now - 600e3, pushed: true,
    title: st === 'needed' ? 'Claude needs you to sign in' : 'Claude’s sign-in ends ' + new Date(now + 2 * D).toLocaleDateString('en-US', { weekday: 'short', month: 'short', day: 'numeric' }),
    detail: st === 'needed' ? 'Sessions on the Mac can’t run until you do.' : 'Sign in again before then.' }];
  return JSON.stringify(j);
};
const claudeLoginMock = (q, s, p) => {
  if (q.method !== 'POST' || !q.url.startsWith('/api/claude/login/')) return false;
  s.setHeader('content-type', 'application/json');
  const step = q.url.slice('/api/claude/login/'.length);
  console.log('claude login', p, step);
  if (step === 'start') { authSignedAt[p] = 0; setTimeout(() => s.end(JSON.stringify({ ok: true, url: 'https://claude.com/cai/oauth/authorize?code=true&sample=1', email: 'name@example.com', endsAt: Date.now() + 600e3 })), 700); return true; }
  if (step === 'code') {
    if (p === 9085) { setTimeout(() => { s.statusCode = 400; s.end(JSON.stringify({ ok: false, say: 'That code didn’t work. Codes only work once, so start again.', restart: true })); }, 1500); return true; }
    setTimeout(() => { authSignedAt[p] = Date.now(); s.end(JSON.stringify({ ok: true, email: 'name@example.com', expiresAt: Date.now() + 30 * 864e5 })); }, 2200); return true;
  }
  s.end('{"ok":true}'); return true;
};
for (const p of [9081, 9082, 9083, 9084, 9085]) http.createServer((q, s) => { if (!claudeLoginMock(q, s, p)) macRoutes(q, s, () => claudeAuthMac(p)); }).listen(p, '127.0.0.1');
for (const p of [9091, 9092, 9093]) http.createServer((q, s) => macRoutes(q, s, () => macStatus)).listen(p, '127.0.0.1');
http.createServer((q, s) => macRoutes(q, s, () => macStatus)).listen(9014, '127.0.0.1').on('upgrade', (q, k) => mockScreen(q, k, false, false, true));
// A Mac that wants its access code, for the Mac Pro app's shot of the sign-in row.
http.createServer((q, s) => { s.statusCode = 401; s.setHeader('content-type', 'application/json'); s.end('{"error":"Sign in to the Mac Pro."}'); }).listen(9003, '127.0.0.1');
// And a sample TV for the TV app, with drawn pictures so banner crops, posters and the wall can be judged.
const zlib = require('zlib');
const crcTable = Array.from({ length: 256 }, (_, n) => { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; return c >>> 0; });
const crc = b => { let c = 0xffffffff; for (const x of b) c = crcTable[(c ^ x) & 255] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0; };
const chunk = (t, d) => { const n = Buffer.alloc(4), r = Buffer.alloc(4), b = Buffer.concat([Buffer.from(t), d]); n.writeUInt32BE(d.length); r.writeUInt32BE(crc(b)); return Buffer.concat([n, b, r]); };
const png = (w, h, a, b) => {
  const raw = Buffer.alloc((w * 3 + 1) * h);
  for (let y = 0, o = 0; y < h; y++) { o++; for (let x = 0; x < w; x++) { const t = (x / w + y / h) / 2; for (let c = 0; c < 3; c++) raw[o++] = a[c] + (b[c] - a[c]) * t; } }
  const head = Buffer.alloc(13); head.writeUInt32BE(w, 0); head.writeUInt32BE(h, 4); head[8] = 8; head[9] = 2;
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', head), chunk('IDAT', zlib.deflateSync(raw)), chunk('IEND', Buffer.alloc(0))]);
};
// Pictures drawn pixel by pixel (RGBA), for the box's photo on Status and a still of the TV's home screen: something that
// reads as the real thing in the build's shots, rather than a flat square (r18). Drawn here; nothing personal in them.
const paint = (w, h, at) => {
  const raw = Buffer.alloc((w * 4 + 1) * h);
  for (let y = 0, o = 0; y < h; y++) { o++; for (let x = 0; x < w; x++) { const p = at(x, y); for (let c = 0; c < 4; c++) raw[o++] = Math.max(0, Math.min(255, p[c])); } }
  const head = Buffer.alloc(13); head.writeUInt32BE(w, 0); head.writeUInt32BE(h, 4); head[8] = 8; head[9] = 6;
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', head), chunk('IDAT', zlib.deflateSync(raw)), chunk('IEND', Buffer.alloc(0))]);
};
const inRound = (x, y, x0, y0, w, h, r) => { const cx = Math.max(x0 + r, Math.min(x, x0 + w - r)), cy = Math.max(y0 + r, Math.min(y, y0 + h - r)); return (x - cx) ** 2 + (y - cy) ** 2 <= r * r && x >= x0 && x < x0 + w && y >= y0 && y < y0 + h; };
// A small black streaming box at a slight angle of light: soft top sheen, a status light at the front.
const boxPhoto = paint(320, 320, (x, y) => {
  if (inRound(x, y, 50, 70, 220, 200, 34)) {
    const sheen = Math.max(0, 1 - (y - 70) / 90) * 46, edge = inRound(x, y, 54, 74, 212, 192, 30) ? 0 : 22;
    if ((x - 160) ** 2 + (y - 250) ** 2 < 16) return [255, 255, 255, 230];
    return [14 + sheen + edge, 14 + sheen + edge, 16 + sheen + edge, 255];
  }
  // Its shadow on the table.
  const d = ((x - 160) / 130) ** 2 + ((y - 282) / 18) ** 2;
  return d < 1 ? [0, 0, 0, Math.round(90 * (1 - d))] : [0, 0, 0, 0];
});
// The launcher's home screen: a wide recommendation row, then two rows of app banners, on its dark ground.
const homeTiles = [[[190, 50, 40], [70, 20, 60]], [[40, 120, 190], [20, 40, 90]], [[220, 170, 60], [140, 60, 30]], [[40, 160, 120], [20, 60, 70]]];
const appTiles = [[230, 30, 30], [20, 20, 20], [124, 77, 255], [245, 245, 245], [15, 15, 15], [229, 9, 20], [229, 160, 13], [30, 30, 30]];
const homeStill = paint(960, 540, (x, y) => {
  const bg = [18 + y / 30, 22 + y / 30, 30 + y / 24, 255];
  for (let i = 0; i < 4; i++) {
    const x0 = 60 + i * 215, y0 = 70;
    if (x >= x0 && x < x0 + 200 && y >= y0 && y < y0 + 200 && inRound(x, y, x0, y0, 200, 200, 8)) {
      const [a, b] = homeTiles[i], t = (y - y0) / 200; return [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, 255];
    }
  }
  for (let r = 0; r < 2; r++) for (let i = 0; i < 4; i++) {
    const x0 = 60 + i * 215, y0 = 300 + r * 105;
    if (inRound(x, y, x0, y0, 200, 92, 6)) { const c = appTiles[r * 4 + i]; return [c[0], c[1], c[2], 255]; }
  }
  return bg;
});
const pictures = { wide: png(284, 160, [200, 40, 60], [240, 150, 40]), square: png(160, 160, [230, 230, 240], [120, 200, 240]), poster: png(234, 352, [40, 70, 120], [220, 120, 70]), art: png(300, 300, [190, 40, 120], [30, 90, 200]) };
const tvBase = 'http://127.0.0.1:9002';
// Covers of our own, painted here (no film's or record's art): six kinds of picture, light and dark, busy and plain, chosen
// and coloured by the name they are asked for, at a poster's, a still's or a record's shape. So a row of cards, a title
// page and the wall behind them can be judged as they will look with real covers, not on one gradient (12-23).
const hashOf = s => { let h = 2166136261; for (const c of String(s)) { h ^= c.charCodeAt(0); h = Math.imul(h, 16777619); } return h >>> 0; };
const hsl = (h, s, l) => { h = ((h % 360) + 360) % 360 / 360; const q = l < 0.5 ? l * (1 + s) : l + s - l * s, p = 2 * l - q, f = t => { t = (t + 1) % 1; return t < 1 / 6 ? p + (q - p) * 6 * t : t < 1 / 2 ? q : t < 2 / 3 ? p + (q - p) * (2 / 3 - t) * 6 : p; }; return [f(h + 1 / 3) * 255, f(h) * 255, f(h - 1 / 3) * 255]; };
const mixc = (a, b, t) => { t = Math.max(0, Math.min(1, t)); return [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t]; };
const painted = {};
const coverSize = { poster: [280, 420], art: [300, 300], square: [300, 300], still: [400, 225] };
const cover = (w, h, seed) => {
  const key = w + 'x' + h + ':' + seed; if (painted[key]) return painted[key];
  const k = hashOf(seed), style = k % 6, hue = (k >>> 5) % 360, r = ((k >>> 14) & 255) / 255, m = Math.min(w, h), A = w / h;
  const rnd = n => { const v = Math.sin(n * 12.9898 + (k % 997)) * 43758.5453; return v - Math.floor(v); };
  const near = (x, y, cx, cy, rad) => (x - cx * w) ** 2 + (y - cy * h) ** 2 < (rad * m) ** 2;
  const light = style === 1 || style === 4;
  const at = (x, y) => {
    const u = x / w, v = y / h;
    if (style === 0) {  // a town at night: dark, busy
      const c = Math.floor(u * 9), top = 1 - (0.22 + 0.45 * rnd(c));
      if (v > top) {
        const fx = (u * 9) % 1, row = Math.floor(y / (h * 0.028));
        if (((fx > 0.2 && fx < 0.4) || (fx > 0.6 && fx < 0.8)) && row % 2 === 0 && rnd(c * 31 + row) > 0.45) return [250, 212, 120];
        return hsl(hue, 0.3, 0.05 + 0.03 * (c % 3));
      }
      if (near(x, y, 0.72, 0.2, 0.09)) return [240, 235, 212];
      return mixc(hsl(hue, 0.5, 0.1), hsl(hue + 40, 0.6, 0.34), v);
    }
    if (style === 1) {  // a sun over hills: light, plain
      let c = near(x, y, 0.5, 0.38, 0.22) ? hsl(hue + 20, 0.9, 0.56) : mixc(hsl(hue, 0.7, 0.88), hsl(hue + 30, 0.8, 0.72), v);
      for (let i = 0; i < 3; i++) if (v > 0.56 + 0.12 * i + 0.05 * Math.sin(u * (4 + i * 2) + i * 2 + r * 6)) c = hsl(hue + 180, 0.35, 0.46 - 0.12 * i);
      return c;
    }
    if (style === 2) {  // bold bands: busy, bright
      const b = Math.floor((u * A + v) * 4 + r * 3) % 3;
      return b === 0 ? hsl(hue, 0.75, 0.5) : b === 1 ? hsl(hue + 140, 0.7, 0.6) : [245, 240, 230];
    }
    if (style === 3) {  // a figure on a plain field: dark, plain
      if (near(x, y, 0.5, 0.4, 0.13) || ((x - 0.5 * w) / (0.3 * w)) ** 2 + ((y - 0.8 * h) / (0.24 * h)) ** 2 < 1) return hsl(hue + 30, 0.6, 0.62);
      return mixc(hsl(hue, 0.45, 0.18), hsl(hue, 0.5, 0.32), v);
    }
    if (style === 4) {  // a boat on the sea: light
      if (v < 0.5) {
        if (y > 0.3 * h && Math.abs(x - 0.35 * w) < (y - 0.3 * h) * 0.35 * A + 1 && y < 0.47 * h) return [252, 252, 252];
        if (y >= 0.47 * h && Math.abs(x - 0.35 * w) < 0.08 * w) return [70, 44, 40];
        return mixc([236, 243, 250], hsl(hue, 0.5, 0.8), v * 2);
      }
      const band = Math.floor((v - 0.5) * 14 + 0.6 * Math.sin(u * 10 + Math.floor((v - 0.5) * 14)));
      return hsl(200 + hue % 40, 0.6, 0.36 + 0.05 * (((band % 3) + 3) % 3));
    }
    const ring = Math.floor(Math.hypot(x - 0.3 * w, y - 0.65 * h) / m * 9);  // rings: dark, busy
    return ring % 2 ? hsl(hue + ring * 18, 0.7, 0.5) : hsl(hue, 0.4, 0.12);
  };
  return painted[key] = paint(w, h, (x, y) => {
    let c = at(x, y);
    // A poster's lettering, as two bars at its foot (no words): pale on a dark cover, dark on a light one.
    if (h > w) { const u = x / w, v = y / h, ink = light ? [30, 30, 40] : [250, 250, 250];
      if (v > 0.86 && v < 0.888 && u > 0.1 && u < 0.4 + 0.45 * r) c = mixc(c, ink, 0.9); else if (v > 0.906 && v < 0.922 && u > 0.1 && u < 0.42) c = mixc(c, ink, 0.6); }
    return [c[0], c[1], c[2], 255];
  });
};
const posterFor = t => tvBase + '/poster.png?n=' + encodeURIComponent(t), artFor = t => tvBase + '/art.png?n=' + encodeURIComponent(t), stillFor = t => tvBase + '/still.png?n=' + encodeURIComponent(t);
// After the three rows every scene has had: a full row with long and short names in it, and a row with nothing in it.
const tvMoreRows = [
  { title: 'New and notable', items: ['Io', 'The Long Goodbye of the Last Lighthouse Keeper on the Northern Shore', 'Late Train', 'Night Harbour', 'A Quiet Valley in Winter', 'Up North', 'Paper Town', 'The Glass Orchard', 'Seven Bridges', 'Ash', 'An Unreasonably Long Title That Goes On and Then Some More', 'Low Tide', 'Signal', 'The Cartographer’s Daughter']
    .map((t, n) => ({ title: t, subtitle: `${2011 + n} · ★ ${(6.1 + (n * 7 % 30) / 10).toFixed(1)}`, art: posterFor(t), id: 'tt88800' + (10 + n), kind: n % 4 === 3 ? 'series' : 'movie', about: n % 2 ? 'A made-up film.' : 'A made-up film about a long night on the coast, a borrowed car and three people who each think the other two know the way home. It runs a little long, and the description does too, so that the page shows what a real one looks like when it wraps over several lines.' })) },
  { title: 'From your list', items: [] }];

// Mint's queue as the mock holds it (see /api/tv/queue-op): 242 songs, the first dozen with real names.
const mockQueue = ['Lazy Days', 'To the Moon', 'Orinoco Flow', 'Sail Away', 'Evening Falls', 'Anywhere Is', 'Caribbean Blue', 'Book of Days', 'Only Time', 'Wild Child', 'Storms in Africa', 'Exile']
  .map((title, i) => ({ id: 'i.' + (1000 + i), title, artist: i % 2 ? 'Smokepurpp' : 'Enya', album: 'Sample Album', art: artFor(title), duration_ms: 200000 }))
  .concat(Array.from({ length: 230 }, (_, i) => ({ id: 'i.' + (2000 + i), title: 'Queued Song ' + (i + 1), artist: 'Sample Artist', album: 'Sample Album', art: artFor('q' + i % 6), duration_ms: 190000 })));
const mockModes = { shuffle: 0, repeat: 0 };
const mockQueue0 = JSON.stringify(mockQueue);
const tvApps = [['com.codex.musicwebtv', 'Mint Music', 1], ['com.mint.letterboxd', 'Letterboxd', 1], ['com.stremio.one', 'Stremio', 1], ['com.google.android.youtube.tv', 'YouTube', 1], ['com.google.android.youtube.tvmusic', 'YouTube Music', 1], ['com.netflix.ninja', 'Netflix', 1], ['com.plexapp.android', 'Plex', 1], ['com.apple.atve.androidtv.appletv', 'Apple TV', 1], ['com.android.tv.settings', 'Settings', 1], ['com.google.android.play.games', 'Google Play Games', 1], ['flar2.homebutton', 'Button Mapper', 1]];
const tvStatus = JSON.stringify({ online: true, screen: 'on', app: 'com.stremio.one', volume: 12, volumeMax: 25,
  music: { title: 'Sample Song', artist: 'Sample Artist', album: 'Sample Album', art: artFor('Sample Song'), playing: true, position: 40000, duration: 180000, sampledAt: Date.now() },
  apps: tvApps.map(([pkg, name, wide]) => ({ pkg, name, hasIcon: true, wide: !!wide })) });
const film = (t, more) => ({ film_slug: t.toLowerCase().replace(/[ ,]+/g, '-'), film_title: t, film_year: '1971', poster_url: posterFor(t), ...more });
const tvFilms = JSON.stringify({ signedIn: true,
  watchlist: ['Dirty Harry', 'Chinatown', 'Heat', 'Alien', 'Ran', 'Klute', 'Thief', 'Le Samourai'].map(t => film(t, { friends_count: '4', friends_rating_avg: '3.5' })),
  friends: ['Battle Heater', 'Paris, Texas', 'Ran', 'Vertigo', 'Stalker', 'Tampopo', 'Ikiru', 'Paris, Texas'].map(t => film(t, { friend_name: 'a friend', rating: '4.0' })) });
const tvMint = JSON.stringify({ rows: ['Recently played', 'Made for you', 'New releases'].map(title => ({ title, items: ['Sample Album', 'Another Album', 'Third Album', 'Fourth Album'].map(t => ({ title: t, subtitle: 'Sample Artist', art: artFor(t), id: 'https://music.apple.com/us/album/' + title + t, kind: 'album' })) })) });
// Continue watching leads with a YouTube video left half-watched on the TV, as the Mac sends it (kind youtube, a wide still,
// the second to resume from), ahead of Stremio's own.
const tvYouTubeCard = { title: 'A sample video that goes on a bit', subtitle: '1 h 20 min left · Sample Channel', art: tvBase + '/api/tv/shot', id: 'dQw4w9WgXcQ', kind: 'youtube', resume: 754, progress: 0.4 };
const tvStremio = JSON.stringify({ rows: ['Continue watching', 'Popular movies', 'Popular series'].map(title => ({ title, items: [...(title === 'Continue watching' ? [tvYouTubeCard] : []), ...['Heat', 'Alien', 'Chinatown', 'Thief', 'Collateral', 'Ronin', 'Sorcerer'].map((t, n) => ({ title: t, subtitle: title === 'Continue watching' ? `Continue · ${85 - 11 * n}m left` : '1995 · ★ 8.3', art: posterFor(t), id: (title === 'Popular series' ? 'tt123456' : 'tt765432') + n, kind: title === 'Popular series' ? 'series' : 'movie', progress: title === 'Continue watching' ? +(1 - (85 - 11 * n) / 170).toFixed(3) : t === 'Alien' ? 0.4 : undefined, about: n ? 'A sample description of the film.' : 'A made-up film about a long night in a big city: a careful man who plans everything, another who never lets go, and the hours in which each works out what the other will do next. The description runs on for a few lines, as a real one does, so that the page shows how it reads closed and opened.' }))] })).concat(tvMoreRows) });
// Painted ahead, one at a time between requests, so the first page that asks for a row of them isn't kept waiting on
// the painting (about a tenth of a second each).
{ const ahead = [...new Set((tvStremio + tvFilms + tvMint + mockQueue0.slice(0, 4000)).match(/\/(poster|art|still)\.png\?n=[^"]*/g) || [])];
  const next = () => { const u = ahead.shift(); if (!u) return; const m = /^\/(\w+)\.png\?n=(.*)$/.exec(u), [w, h] = coverSize[m[1]]; cover(w, h, m[1] + ':' + decodeURIComponent(m[2])); setImmediate(next); };
  setImmediate(next); }
// A TV with a player open, for the shots of what the app shows then. Asked for by putting /stremio or /youtube in front
// of the address, so every other shot gets the same answers as before.
const tvScene = scene => {
  const v = JSON.parse(tvStatus), now = Date.now();
  if (scene === 'stremio') { v.app = 'com.stremio.one'; v.session = { pkg: 'com.stremio.one', playing: true, description: ['Sample Series', 'S1E2 Episode 2'], position: 1260000, sampledAt: now, duration: 3480000, canSeek: true, art: posterFor('Sample Series') }; }
  // A film nearly over, for Start over and for skips still on their way.
  if (scene === 'ending') { v.app = 'com.stremio.one'; v.session = { pkg: 'com.stremio.one', playing: true, description: ['Heat'], position: 7600000, sampledAt: now, duration: 8000000, canSeek: true, art: posterFor('Heat') }; }
  // The Mac looks a YouTube video up by its title and sends its still as the session's art, and its length.
  if (scene === 'youtube') { v.app = 'com.google.android.youtube.tv'; v.session = { pkg: 'com.google.android.youtube.tv', playing: true, description: ['A sample video', 'Sample Channel'], position: 95000, sampledAt: now, duration: 600000, canSeek: false, art: tvBase + '/api/tv/shot' }; }
  return JSON.stringify(v);
};
function tvRoute(q, s) {
  // Every POST the TV app makes, under any scene, for the flick films' proof of what was and wasn't sent.
  if (q.method === 'POST' && q.url.includes('/api/tv/')) { try { require('fs').appendFileSync('/tmp/tv-posts.log', Date.now() + ' POST ' + q.url + '\n'); } catch {} }
  // The Remote's keys with what each one said, under any scene, for the key-by-key check (a second listener on the body;
  // the route below reads it as well, both attached in this same turn).
  if (q.method === 'POST' && /\/api\/tv\/(key|tv-on|power-toggle|text|sleep)$/.test(q.url)) {
    let kb = ''; q.on('data', c => kb += c);
    q.on('end', () => { try { require('fs').appendFileSync('/tmp/tv-keys.log', JSON.stringify({ at: Date.now(), url: q.url, body: JSON.parse(kb || '{}') }) + '\n'); } catch {} });
  }
  // /nometa: the real scene with a show's episodes never answered (the Mac out of reach for that one ask), for the show's
  // page saying so with Try Again.
  if (q.url.startsWith('/nometa/')) {
    if (q.url.includes('/api/tv/stremio-meta')) { s.statusCode = 503; return s.end('{"error":"unavailable"}'); }
    q.url = '/real' + q.url.slice(7);
  }
  // The Mac's speakers (the bridge's /api/mac/audio), with stand-in names: the current one, a wired one, and a Bluetooth
  // pair not connected that connects after 1.5 s when chosen.
  if (/^\/(?:[a-z]+\/)?api\/mac\/audio(\/select)?$/.test(q.url.split('?')[0])) {
    const st = tvRoute.audio || (tvRoute.audio = { current: 'bt:00-00-00-00-00-01', linked: false });
    const outs = () => [
      { id: 'bt:00-00-00-00-00-01', name: 'Living Room Speaker', kind: 'bluetooth', paired: true, connected: true },
      { id: 'ca:BuiltInSpeakerDevice', name: 'Built-in Output', kind: 'builtin', paired: false, connected: true },
      { id: 'bt:00-00-00-00-00-02', name: 'Sample Headphones', kind: 'bluetooth', paired: true, connected: st.linked },
    ].map(o => ({ ...o, current: o.id === st.current }));
    s.setHeader('content-type', 'application/json');
    if (q.url.endsWith('/select')) {
      let b = ''; q.on('data', c => b += c);
      q.on('end', () => { let id = ''; try { id = JSON.parse(b).id; } catch {} setTimeout(() => { if (id === 'bt:00-00-00-00-00-02') st.linked = true; st.current = id; const o = outs().find(x => x.id === id); s.end(JSON.stringify({ ok: !!o, current: o ? o.name : null, say: o ? `The Mac plays on ${o.name} now.` : 'That isn’t one of the Mac’s speakers.' })); }, 1500); });
      return;
    }
    return setTimeout(() => s.end(JSON.stringify({ outputs: outs(), airplay: { running: true, playing: false, title: '', artist: '' } })), 600);
  }
  // Frames the app took longer than 34 ms to draw, in any scene, kept for the build (r21: stalls as numbers).
  if (q.method === 'POST' && /\/api\/tv\/hitch$/.test(q.url)) {
    let body = ''; q.on('data', c => body += c);
    q.on('end', () => { try { for (const h of JSON.parse(body).hitches || []) require('fs').appendFileSync('/tmp/tv-hitches.log', `${new Date(h.at).toISOString()} ${h.note ? 'ASSERT ' + h.note : h.mark ? 'MARK ' + h.mark : h.ms + ' ms'}\n`); } catch {} s.setHeader('content-type', 'application/json'); s.end('{"ok":true}'); });
    return;
  }
  // /evening: a TV that lives, for the evening's films (ci/tv-evening/scene.js).
  if ((tvRoute.evening = tvRoute.evening || require('./tv-evening/scene.js')({ tvStatus, posterFor, artFor, stillFor, screen: tvPose }))(q, s)) return;
  if (tvPose(q, s)) return;
  const scene = (q.url.match(/^\/(stremio|youtube|ending|longabout)(?=\/)/) || [])[1];
  if (scene) q.url = q.url.slice(scene.length + 1);
  // A film whose description runs well past four lines, for the words opened in place (the TV search branch's films).
  if (scene === 'longabout' && q.url.startsWith('/api/tv/stremio-meta')) {
    s.setHeader('content-type', 'application/json');
    return s.end(JSON.stringify({ about: 'A made-up crew of careful thieves plans one last job in a city that never seems to sleep, while a detective who has given everything to the work closes in on them. Both men are the best at what they do, and both know it. Over one long week the two circle each other through the streets, the docks and the diners at four in the morning, until a single meeting over coffee changes what either of them thought the job was for. Written for the screenshot, and long enough to be cut at four lines.', episodes: [] }));
  }
  if (scene && q.url === '/api/tv/status') { s.setHeader('content-type', 'application/json'); return s.end(tvScene(scene)); }
  // Skips take the real player a few seconds, so the shot catches them still on their way.
  if (scene && q.method === 'POST' && q.url === '/api/tv/player-seek') { s.setHeader('content-type', 'application/json'); return setTimeout(() => s.end(JSON.stringify({ ok: true, position: 7630000, duration: 8000000 })), 6000); }
  if (q.url.startsWith('/api/tv/mint')) {
    s.setHeader('content-type', 'application/json');
    // A search only answers with what matches it, as the real bridge does; the plain list otherwise.
    const want = (new URL(q.url, 'http://x').searchParams.get('q') || '').trim().toLowerCase();
    if (!want) return s.end(tvMint);
    const all = JSON.parse(tvMint), seen = new Set();
    const items = (all.rows || []).flatMap(r => r.items || []).filter(i => (i.title + ' ' + (i.subtitle || '')).toLowerCase().includes(want) && !seen.has(i.id) && seen.add(i.id));
    return s.end(JSON.stringify({ rows: items.length ? [{ title: 'Music', items }] : [] }));
  }
  if (q.url.startsWith('/api/tv/streams')) { s.setHeader('content-type', 'application/json'); return s.end(JSON.stringify({ streams: [['1080p', '1080p', 3.2, ''], ['1080p', '1080p', 1.4, ''], ['4K HDR', '4K', 18.4, 'HDR'], ['720p', '720p', 0.9, '']].map(([name, quality, gb, hdr], n) => ({ token: 's' + n, addon: 'Sample addon', name, description: 'Sample.Film.2024.' + quality + '.WEB-DL.x264', quality, hdr, gb, instant: n < 3 })) })); }
  if (q.url.startsWith('/api/tv/discover')) {
    s.setHeader('content-type', 'application/json');
    // A search of the catalogue answers as the real one does: one "Results" list of that kind (films or shows), the
    // titles that hold the words. The Apps page's search asks this for films and for shows.
    const u = new URL(q.url, 'http://x'), term = (u.searchParams.get('q') || '').trim().toLowerCase();
    if (!term) return s.end(tvStremio);
    const series = u.searchParams.get('type') === 'series', seen = new Set();
    // A long-running show with films of its own name (Richard, 12-03: "if I'm looking up SpongeBob obviously I'm trying
    // to look up the TV show"): the catalogue answers both kinds, the films first in their own list as the real one does.
    if ('spongebob'.startsWith(term) || term.startsWith('sponge')) {
      const art = id => `https://images.metahub.space/poster/medium/${id}/img`;
      const films = [{ title: 'The SpongeBob SquarePants Movie', subtitle: '2004 · ★ 7.1', art: art('tt0345950'), id: 'tt0345950', kind: 'movie' },
                     { title: 'The SpongeBob Movie: Sponge Out of Water', subtitle: '2015 · ★ 6.0', art: art('tt2279373'), id: 'tt2279373', kind: 'movie' }];
      const shows = [{ title: 'SpongeBob SquarePants', subtitle: '1999 · ★ 8.2', art: art('tt0206512'), id: 'tt0206512', kind: 'series' }];
      return s.end(JSON.stringify({ rows: [{ title: 'Results', items: series ? shows : films }] }));
    }
    // A little-known show named exactly as a film (the real catalogue has "Heat" the series, second among shows): the
    // film must still lead.
    // A tie with nothing of his in it: a film first among films, a show of the same name second among shows. The film
    // must lead (the catalogue's order before the kind: gate on ab9deca).
    if (term === 'fargo' || 'fargo'.startsWith(term) && term.length >= 3) return s.end(JSON.stringify({ rows: [{ title: 'Results', items: series
      ? [{ title: 'Fargo Nights', subtitle: '2021 · ★ 6.4', art: '', id: 'tt9900011', kind: 'series' }, { title: 'Fargo', subtitle: '2014 · ★ 8.9', art: '', id: 'tt2802850', kind: 'series' }]
      : [{ title: 'Fargo', subtitle: '1996 · ★ 8.1', art: '', id: 'tt0116282', kind: 'movie' }] }] }));
    if (term === 'heat' && series) return s.end(JSON.stringify({ rows: [{ title: 'Results', items: [
      { title: 'Heat Wave', subtitle: '2022 · ★ 6.1', art: '', id: 'tt9900001', kind: 'series' },
      { title: 'Heat', subtitle: '2010 · ★ 5.2', art: '', id: 'tt9900002', kind: 'series' }] }] }));
    const hits = JSON.parse(tvStremio).rows.flatMap(r => r.items).filter(i => (i.kind === 'series') === series && i.kind !== 'youtube' && i.title.toLowerCase().includes(term) && !seen.has(i.title) && seen.add(i.title));
    return s.end(JSON.stringify({ rows: hits.length ? [{ title: 'Results', items: hits }] : [] }));
  }
  // The TV's settings and its apps, for Settings' pages (TV settings, Apps on the TV).
  if (q.url === '/api/tv/manage') { s.setHeader('content-type', 'application/json'); return s.end(JSON.stringify({ settings: { sleep_after: 3600000, screensaver_after: 600000, animations: 0.5, cec_auto_off: 1 }, volume: 8, volumeMax: 15, canArrange: true, apps: tvApps.filter(a => a[0] !== 'com.google.android.play.games').map((a, i) => ({ pkg: a[0], name: a[1], hasIcon: true, wide: true, removable: !['com.codex.musicwebtv', 'com.android.tv.settings', 'flar2.homebutton'].includes(a[0]), row: 'APPS' })) })); }
  if (q.url.startsWith('/api/tv/stremio-meta')) { s.setHeader('content-type', 'application/json'); return s.end(JSON.stringify({ about: 'A sample series, for the screenshot.', episodes: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10].flatMap(n => [1, 2, 3, 4, 5, 6, 7, 8, 9].filter(season => n <= (season % 3 ? 10 : 6)).map(season => ({ id: 'tt1234567:' + season + ':' + n, season, episode: n, name: n % 2 ? 'Episode ' + n : 'Episode ' + n + ': The One Where Everybody Finally Comes Home for the Long Weekend', thumb: stillFor(season * 100 + n), runtime: 21 + (n % 3), overview: 'A made-up afternoon goes sideways when the family visits.' }))) })); }
  // Mint's queue and the phone's edits to it (Mint 0.9.109): a list kept here, so a film of a drag, a swipe and a jump
  // shows the list changing as the real one does. The play modes too.
  if (q.url === '/api/tv/queue-reset') { mockQueue.splice(0, mockQueue.length, ...JSON.parse(mockQueue0)); mockModes.shuffle = 0; mockModes.repeat = 0; s.setHeader('content-type', 'application/json'); return s.end('{"ok":true}'); }
  if (q.url.startsWith('/api/tv/music-queue')) {
    s.setHeader('content-type', 'application/json');
    const limit = Math.max(1, Math.min(500, +new URL(q.url, 'http://x').searchParams.get('limit') || 60));
    return s.end(JSON.stringify({ ok: true, items: mockQueue.slice(0, limit), total: mockQueue.length, shuffle: mockModes.shuffle, repeat: mockModes.repeat, asked_at: Date.now() }));
  }
  if (q.method === 'POST' && q.url === '/api/tv/queue-op') {
    let b = ''; q.on('data', c => b += c); q.on('end', () => {
      let j = {}; try { j = JSON.parse(b); } catch {}
      const at = Math.max(0, Math.min(mockQueue.length - 1, +j.at || 0));
      if (j.op === 'remove') mockQueue.splice(at, 1);
      else if (j.op === 'jump') mockQueue.splice(0, at + 1);
      else if (j.op === 'move') { const [m] = mockQueue.splice(+j.from, 1); mockQueue.splice(+j.to, 0, m); }
      else if (j.op === 'shuffle') mockModes.shuffle = +j.value ? 1 : 0;
      else if (j.op === 'repeat') mockModes.repeat = +j.value || 0;
      try { require('fs').appendFileSync('/tmp/tv-home-applied.log', Date.now() + ' POST /api/tv/queue-op ' + b.slice(0, 200) + '\n'); } catch {}
      s.setHeader('content-type', 'application/json'); s.end('{"ok":true}');
    });
    return;
  }
  // Mint's own screen for the song on: its words, timed, and what plays after it (the Playing tab mirrors both).
  if (q.url.startsWith('/api/tv/music-detail')) {
    s.setHeader('content-type', 'application/json');
    const words = ['The first line of a sample song', 'A second line that runs a little longer than the first', '', 'Here the chorus comes around', 'And says the same thing twice', 'And says the same thing twice', 'A quiet line', 'The last line of a sample song'];
    return s.end(JSON.stringify({ ok: true, title: 'Sample Song', artist: 'Sample Artist', album: 'Sample Album', playing: true, position_ms: 40000, duration_ms: 180000, airplay: false, asked_at: Date.now(),
      lyrics: { status: '', synced: true, line: 3, lines: words.map((w, i) => [25000 + i * 5000, 30000 + i * 5000, w]) },
      queue: { remaining: mockQueue.length, items: mockQueue.slice(0, 12) } }));
  }
  if (q.url.startsWith('/api/tv/recs')) { s.setHeader('content-type', 'application/json'); return s.end(JSON.stringify({ films: ['Rope', 'Match Point', 'Blue Velvet', 'Klute'].map(title => ({ title, year: '1990', slug: title.toLowerCase(), imdb: 'tt1234567', art: posterFor(title), why: 'Because you liked Heat' })) })); }
  // A search for the show on the TV finds it, as the real catalogue would (the app looks a series up by name when its
  // rows don't carry it).
  if (q.url.startsWith('/api/tv/stremio') && /sample\+?%20?series|sample series/i.test(decodeURIComponent(q.url.replace(/\+/g, ' ')))) {
    s.setHeader('content-type', 'application/json');
    return s.end(JSON.stringify({ rows: [{ title: 'Series', items: [{ title: 'Sample Series', subtitle: '2 seasons', art: posterFor('Sample Series'), id: 'tt1234567', kind: 'series' }] }] }));
  }
  // The app says Continue watching is on screen (r27: asked for, but never applied, open).
  // What a held card sends from a shelf (the tv-flick shelf films): logged beside the app's own word of where it is.
  if (q.method === 'POST' && /^\/api\/tv\/(flick-lift|flick-cancel|timing|play-stream|send|stremio-open|mint-open|flick|prepare)$/.test(q.url)) {
    let b = ''; q.on('data', c => b += c); q.on('end', () => { try { require('fs').appendFileSync('/tmp/tv-home-applied.log', Date.now() + ' POST ' + q.url + ' ' + b.slice(0, 900) + '\n'); } catch {} });
  }
  if (q.url.startsWith('/api/tv/applied')) { try { require('fs').appendFileSync('/tmp/tv-home-applied.log', Date.now() + ' ' + q.url + '\n'); } catch {} s.setHeader('content-type', 'application/json'); return s.end('{"ok":true}'); }
  if (q.url.startsWith('/api/tv/stremio')) {
    // Logged, so CI can assert the Watch tab really asked for Stremio's home (r26: open, Continue watching never loaded).
    try { require('fs').appendFileSync('/tmp/tv-home-fetches.log', Date.now() + ' ' + q.url + '\n'); } catch {}
    s.setHeader('content-type', 'application/json'); return s.end(tvStremio);
  }
  if (q.url === '/api/tv/device-image') { s.setHeader('content-type', 'image/png'); return s.end(boxPhoto); }
  if (q.url === '/api/tv/device') { const up = [12, 18, 9, 22, 30, 14, 11, 16, 25, 19]; s.setHeader('content-type', 'application/json'); return s.end(JSON.stringify({ model: 'onn. 4K Streaming Box', android: '14', resolution: '1920x1080', wifi: 'Home Wi-Fi', ip: '192.168.1.2', uptime: 122000, cpu: 18, memUsed: 1.4e9, memTotal: 2e9, diskUsed: 3.3e9, diskTotal: 4.7e9, tempC: 46, rxRate: 2.4e6, txRate: 8e4, hist: { cpu: up, mem: up.map(x => x + 50), rx: up, tx: up } })); }
  // The TV's home screen, for the stage's TV and the Remote's still (shot.jpg was a photo of a Chumby).
  if (q.url === '/api/tv/shot') { s.setHeader('content-type', 'image/png'); return s.end(homeStill); }
  // The apps' real banners wherever the repo has them (ci/tv-icons), so every scene shows what his TV shows, never a
  // made-up gradient a fallback has to stand in for (r17: text-only tiles on the open Remote).
  if (q.url.startsWith('/api/tv/icon')) {
    s.setHeader('content-type', 'image/png');
    const pkg = new URL(q.url, 'http://x').searchParams.get('pkg') || '', file = __dirname + '/tv-icons/' + pkg + '.png';
    if (/^[\w.]+$/.test(pkg) && require('fs').existsSync(file)) return s.end(require('fs').readFileSync(file));
    const a = tvApps.find(x => x[0] === pkg); return s.end(a && a[2] ? pictures.wide : pictures.square);
  }
  // Sending to the TV takes a moment there, so the waiting can be seen.
  if (q.method === 'POST' && /play-stream|stremio-open|mint-open/.test(q.url)) { s.setHeader('content-type', 'application/json'); return setTimeout(() => s.end('{"ok":true}'), 3000); }
  { const m = /^\/(poster|art|square|still)\.png(?:\?n=(.*))?$/.exec(q.url); if (m) { s.setHeader('content-type', 'image/png'); const [w, h] = coverSize[m[1]]; return s.end(cover(w, h, m[1] + ':' + decodeURIComponent(m[2] || ''))); } }
  // An episode's own still, wide as a real one is (the episodes' rows, the Remote's and Playing's picture of one).
  
  s.setHeader('content-type', 'application/json');
  s.end(q.url === '/api/tv/status' ? tvStatus : q.url === '/api/tv/letterboxd' ? tvFilms : '{"ok":true}');
}
http.createServer(tvRoute).listen(9002, "127.0.0.1");

// ---- Chumby app poses (separate block) -------------------------------------------------------------------------------
// Asked for by a path in front of the address (http://127.0.0.1:9000/ringing and so on), so every shot above gets the same
// answers as before. Anything a scene doesn't change falls through to the answers above.
// Pandora's history, for "Woke up to", each ring with every song it played (Richard, 2026-11-12: "does the woke up to tab
// account for multiple songs playing over the course of a single alarm"). Times follow each song's real length.
//  - The latest weekend morning (Weekend, 9:30): four songs back to back, then he stopped it partway into the fourth and
//    put on Feeling Good himself 8 minutes later, inside the alarm's 30: that one never shows as woken up to.
//  - Yesterday 2:40 PM (Calendar: Shift, gone from the alarm list): one song, snoozed after 100 s, the re-ring 9 minutes
//    later playing two more; all three are the Shift ring's.
//  - The weekend before: two songs, the second following the first as it ended.
{
  const songs = [], rings = [], d = new Date(), weekends = [];
  for (let back = 1; weekends.length < 2 && back < 14; back++) {
    const day = new Date(d.getFullYear(), d.getMonth(), d.getDate() - back, 9, 30);
    if (day.getDay() === 0 || day.getDay() === 6) weekends.push(day.getTime() / 1000);
  }
  const play = (t, title, artist, album) => songs.push({ t, title, artist, album });
  const [w1, w2] = weekends;
  rings.push({ t: w1, name: 'Weekend' });
  play(w1 + 12, 'So What', 'Miles Davis', 'Kind of Blue');                       // 9:48
  play(w1 + 563, 'Take Five', 'Dave Brubeck', "Dave Brubeck's Greatest Hits");    // 5:24
  play(w1 + 891, 'Naima', 'John Coltrane', 'Giant Steps');                       // 4:25
  play(w1 + 1161, 'Cantaloupe Island', 'Herbie Hancock', 'Empyrean Isles');      // 5:34, stopped about 2 min in
  play(w1 + 1661, 'Feeling Good', 'Nina Simone', 'I Put a Spell On You');        // his own, after stopping
  rings.push({ t: w2, name: 'Weekend' });
  play(w2 + 70, 'Freddie Freeloader', 'Miles Davis', 'Kind of Blue');             // 9:48
  play(w2 + 640, 'Take Five', 'Dave Brubeck', "Dave Brubeck's Greatest Hits");
  const cal = new Date(d.getFullYear(), d.getMonth(), d.getDate() - 1, 14, 40).getTime() / 1000;
  rings.push({ t: cal, name: 'Calendar: Shift' });
  play(cal + 12, 'Save Tonight', 'Eagle-Eye Cherry', 'Desireless');               // snoozed at +100, rings again at +640
  play(cal + 652, 'My Funny Valentine', 'Chet Baker', 'Chet Baker Sings');        // 2:19
  play(cal + 794, "'Round Midnight", 'Thelonious Monk', 'Genius of Modern Music, Vol. 1');
  // A ring with no name (a test ring, or "Ring now" from the web page) three days ago: its header is the time alone.
  const plain = new Date(d.getFullYear(), d.getMonth(), d.getDate() - 3, 16, 0).getTime() / 1000;
  rings.push({ t: plain, name: '' });
  play(plain + 9, 'Summertime', 'The Sundays', 'Static & Silence');
  // A one-song ring nine days back: its header carries the date, and one cover wide falls back to "Wed, Nov 4" whole.
  const old = new Date(d.getFullYear(), d.getMonth(), d.getDate() - 9, 7, 15).getTime() / 1000;
  rings.push({ t: old, name: 'Early shift' });
  play(old + 11, 'Pagan Poetry', 'Björk', 'Vespertine');
  data.hist = { ok: true, songs: songs.sort((x, y) => y.t - x.t), rings: rings.sort((x, y) => y.t - x.t) };
}
// The live scenes keep what's saved and what's ringing, for the films of Snooze, Stop and a nap set and cancelled.
const chumbyLive = { live: { sys: { ...data.sys, ring: '' }, state: JSON.parse(JSON.stringify(data.state)) },
  liveringing: { sys: { ...data.sys, ring: 'r\tWork\tBeep' }, state: JSON.parse(JSON.stringify(data.state)) },
  // The same ring read through the Mac's cache: for seven seconds after a Snooze or Stop, a=sys is the copy taken just
  // before it (still "ringing", its age in X-Chumby-Age), while a=ring answers at once. The card must hold what the
  // Chumby confirmed and never go back to Ringing on the old copy.
  livestale: { sys: { ...data.sys, ring: 'r\tWork\tBeep' }, state: JSON.parse(JSON.stringify(data.state)) },
  // A channel of six widgets, for a reorder dragged with a real finger.
  livemany: { sys: { ...data.sys, ring: '' }, state: JSON.parse(JSON.stringify(data.state)),
    chlist: { ...data.chlist, channels: [{ id: 'A', conf: [['W1', '1', '30'], ['W2', '1', '15'], ['W5', '1', '45'], ['W6', '1', '30'], ['W7', '1', '30'], ['W8', '1', '20']],
      list: [['#', 'Default'], ['W1', 'Clock', '30'], ['W2', 'Weather', '15'], ['W5', 'NYT Top Headlines', '45'], ['W6', 'Flickr Interesting', '30'], ['W7', 'Stock Ticker', '30'], ['W8', 'Word of the Day', '20']] }, data.chlist.channels[1]] } },
  livelate: { sys: { ...data.sys, ring: 'r\tWork\tBeep' }, state: JSON.parse(JSON.stringify(data.state)) },
  // 12-13: a ringing Chumby that answers a Stop or Snooze in 5.5 s, as his does while it rings (12-12: 4 to 6 s).
  liveslow: { sys: { ...data.sys, ring: 'r\tWork\tBeep' }, state: JSON.parse(JSON.stringify(data.state)) },
  livestill: { sys: { ...data.sys, ring: 'r\tWork\tBeep' }, state: JSON.parse(JSON.stringify(data.state)) },
  // 12-23: a ringing Chumby whose panel is restarting, as the 12-24 device build answers: a Stop or Snooze is "queued"
  // (done false), a=ring shows the press "waiting" beside a line that still says ringing, and 20 s on the panel is back
  // and carries it out. The app must say it is waiting, send nothing more, and say "stopped" only then.
  livequeued: { sys: { ...data.sys, ring: 'r\tWork\tBeep' }, state: JSON.parse(JSON.stringify(data.state)) },
  // 12-25: liveended<n>: it rings, and 9 s after it is first read it is stopped on the Chumby itself (its line empties, its
  // history has the "stop" row): the ringing page says so and goes. livenoway<n>: 4 s after it is first read nothing
  // answers for 12 s (the phone's way to it is gone), so a Stop pressed then can't get through, and lands when it is back.
};
// 12-29: aring<name>, a whole ring from before it: the alarm is set for the first minute at least 45 s after the scene is first
// asked for, or begun again at the same address (ctl?new_<kind>: the app keeps the address it first read), rings 2 s into it, and goes on until it is stopped: by the app (a Stop takes 2.5 s, as his does while it rings),
// or on the Chumby itself (/aring<name>/ctl?stop). A Snooze is 2 min and it rings again after it. ctl?down and ctl?up: nothing
// answers in between. The kind "two": a second alarm, 3 min after the first, that rings whatever became of the first; "quiet": an alarm an hour away; "far": 24 minutes; "soon": 5; "his": the second backup
// 5 min in, as on his phone; "acts": a second alarm four hours on, to change.
// Everything that happens to it, and everything the app tells the Mac (port 9055), goes to /tmp/ring-stand.log by the clock.
const standLog = s => { const d = new Date(); try { require('fs').appendFileSync('/tmp/ring-stand.log', `${(d / 1000).toFixed(2)} ${d.toTimeString().slice(0, 8)} ${s}\n`); } catch {} };
const aringScene = (name, kind) => {
  if (chumbyLive[name] && !kind) return chumbyLive[name];
  if (chumbyLive[name]) for (const t of chumbyLive[name].timers) clearTimeout(t);
  const now = Date.now(), two = kind === 'two', at = Math.ceil((now + (kind === 'quiet' ? 3600000 : kind === 'far' ? 1440000 : kind === 'soon' ? 300000 : 45000)) / 60000) * 60000;
  const day = ms => { const d = new Date(ms); return String(d.getHours() * 60 + d.getMinutes()); };
  const st = JSON.parse(JSON.stringify(data.state)), music = { type: 'audio', arg: 'pandora', param: '1', param_description: 'Morning Mix', when: 'daily', snooze: '2' };
  const first = kind === 'long' ? 'Calendar: Harbor Office: Quarterly Supplier Review' : 'Morning';   // (long: as from a work calendar; made up)
  st.alarms = [alarm({ ...music, name: first, time: day(at) }), ...(two ? [alarm({ ...music, name: 'Second', time: day(at + 180000) })] : []), ...(kind === 'acts' ? [alarm({ ...music, name: 'Later', time: day(at + 14400000) })] : [])];
  st.escalate = kind === 'his' || kind === 'long' ? [240, 60] : two ? [180, 60] : [60, 60]; st.ends = [];   // (two: the first's second backup, 4 min in, falls after the second has begun)
  const live = chumbyLive[name] = { sys: { ...data.sys, ring: '' }, state: st, at, timers: [] };
  const ring = (n, t) => { live.sys.ring = `r\t${n}\tMorning Mix`; live.state.rang = { t: Math.floor(t / 1000) + 2, name: n }; standLog(`${name} CHUMBY rings ${n}`); };
  live.end = (kind, until) => {
    const n = live.sys.ring.split('\t')[1]; clearTimeout(live.again);
    live.sys.ring = until ? `s\t${n}\tMorning Mix\t${Math.floor(until / 1000)}` : '';
    live.state.ends = live.ends = [{ t: Math.floor(Date.now() / 1000), kind, name: n, ...(until ? { until: Math.floor(until / 1000) } : {}) }, ...live.state.ends];
    if (until) live.timers.push(live.again = setTimeout(() => ring(n, until), until - Date.now()));
    standLog(`${name} CHUMBY ${kind} ${n}`);
  };
  live.timers.push(setTimeout(() => ring(first, at), at + 2000 - now));
  if (two) live.timers.push(setTimeout(() => { if (live.sys.ring) live.end('replaced'); ring('Second', at + 180000); }, at + 182000 - now));
  standLog(`${kind || name} set for ${new Date(at).toTimeString().slice(0, 8)}`);
  return live;
};
// The Mac's notification desk, as far as the app tells it things: what it holds, what is up, each press.
http.createServer((q, s) => {
  let b = ''; q.on('data', c => b += c);
  q.on('end', () => {
    let j = {}; try { j = JSON.parse(b); } catch {}
    if (j.kind === 'backup-report') standLog(`MAC backup: ${j.summary} | ${(j.armed || []).filter(x => x.fire * 1000 < Date.now() + 1800e3).map(x => new Date(x.fire * 1000).toTimeString().slice(0, 8) + (x.live ? '' : ' NOT LISTED')).join(' ')} | sounding ${j.sounding}`);
    if (j.kind === 'backup-report') { const by = {}; for (const x of j.armed || []) (by[x.ring] = by[x.ring] || []).push(`+${x.fire - x.ring}${x.live ? '' : ' LOST'}`); standLog(`ALARMS iOS lists ${j.alarms}, the app keeps ${(j.armed || []).length}: ${Object.keys(by).sort().map(r => new Date(r * 1000).toString().slice(0, 21) + ' [' + by[r].join(' ') + ']').join('; ')}`); }
    else if (j.kind === 'ring-plan') standLog(`MAC ring-plan: notices for ${(j.rings || []).map(r => new Date(r * 1000).toString().slice(0, 21)).join(', ')}; ${(j.cards || []).length} cards`);
    else if (j.kind === 'ring-diag') standLog(`MAC ${j.from} ${j.press} -> ${j.outcome} ${j.ms} ms`);
    else if (j.kind && j.kind !== 'ring-diag') standLog(`MAC ${j.kind}`);
    if (Object.values(chumbyLive).some(l => l.down)) return;   // (out of reach with the Chumby: ctl?down)
    s.setHeader('content-type', 'application/json'); s.end('{"ok":true}');
  });
}).listen(9055, '127.0.0.1');
const endScene = name => { if (!chumbyLive[name]) chumbyLive[name] = { first: Date.now(), sys: { ...data.sys, ring: 'r\tWork\tBeep' }, state: JSON.parse(JSON.stringify(data.state)) }; return chumbyLive[name]; };
// Sounds as Richard's looks (build 281, 11-13): long Pandora station names on every alarm and on calendar alarms, and
// "Woke up to" with three one-song rings whose artists run to two lines (soundsreal), or the five rings of the sample
// history, several songs each (soundsmany). Both are live, so a sound picked in a film is kept as the Chumby keeps it.
function soundsState() {
  const st = [['21', 'Sunny Day Real Estate Radio'], ['22', 'Cocteau Twins & Slowdive Radio'], ['23', 'Starflyer 59 Radio'], ['24', 'My Bloody Valentine and Shoegaze Essentials Radio']];
  const p = i => ({ type: 'audio', arg: 'pandora', param: st[i][0], param_description: st[i][1] });
  const fire = Math.floor(Date.now() / 60000) + 3 * 1440;
  return { ...JSON.parse(JSON.stringify(data.state)), pandora: st.map(([id, name]) => ({ id, name })),
    calTpl: alarm({ name: 'Calendar: Shift', when: 'once', time: String(fire), ...p(2) }),
    alarms: [alarm({ name: 'omg', time: '660', when: 'daily', ...p(0) }), alarm({ name: 'hell nah', time: '885', when: 'weekday', ...p(1) }),
             alarm({ name: 'Weekend', time: '570', when: 'weekend', ...p(3) }), alarm({ name: 'Calendar: Shift', when: 'once', time: String(fire), ...p(2) })] };
}
function soundsHist(scene) {
  if (scene === 'soundsmany') return data.hist;
  const d = new Date(), at = (back, h, m) => new Date(d.getFullYear(), d.getMonth(), d.getDate() - back, h, m).getTime() / 1000;
  const r1 = at(1, 10, 0), r2 = at(2, 13, 30), r3 = at(3, 14, 40);
  return { ok: true, rings: [{ t: r1, name: '' }, { t: r2, name: '' }, { t: r3, name: '' }],
    songs: [{ t: r1 + 12, title: 'Twilight', artist: 'bôa', album: 'Twilight' },
            { t: r2 + 12, title: "I Don't Care", artist: 'LSD And The Search For God', album: 'LSD And The Search For God' },
            { t: r3 + 12, title: 'Adore', artist: 'Glixen', album: 'She Wants To Be Seen' }] };
}
// The next Work alarm (6:45 on a weekday), as the Chumby names a skipped one.
function nextWork() {
  const d = new Date();
  for (let i = 0; i < 8; i++) {
    const t = new Date(d.getFullYear(), d.getMonth(), d.getDate() + i, 6, 45);
    if (t > d && t.getDay() !== 0 && t.getDay() !== 6) return { name: 'Work', at: t.getTime() / 1000, when: 'weekday' };
  }
}
const songScene = { at: 0 };
// An alarm's next ring at or after `from` (ms), as the panel works it out, or null.
function nextRing(a, from) {
  if (a.enabled !== '1') return null;
  if (a.when === 'once') { const t = +a.time * 60000; return t >= from ? t : null; }
  const days = ['sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday'], d0 = new Date(from);
  for (let i = 0; i < 9; i++) {
    const d = new Date(d0.getFullYear(), d0.getMonth(), d0.getDate() + i, Math.floor(+a.time / 60), +a.time % 60), w = d.getDay();
    if (d.getTime() < from) continue;
    if (a.when === 'daily' || (a.when === 'weekday' && w > 0 && w < 6) || (a.when === 'weekend' && (w === 0 || w === 6)) || a.when === days[w]) return d.getTime();
  }
  return null;
}
// The skip a=skip name=&at= leaves: that alarm's next ring, if it's at or after `at` (epoch minutes; now when 0).
function pinned(state, name, at) {
  const from = Math.max(Date.now(), at * 60000);
  for (const a of state.alarms) {
    if (a.name !== name) continue;
    const t = nextRing(a, Date.now());
    if (t !== null && t >= from - 59999) return { name, at: Math.floor(t / 60000) * 60, when: a.when };
  }
  return null;
}
// What do_save writes, given the list it held: never the stock backup beeper; every "Calendar: " alarm with the shared
// calendar set (tpl=I makes alarm I's the set) unless sent with I_own=1, which keeps what was sent and comes back with
// own="1" (chumby 2c90cc9; every other alarm reads own=""); one copy per name, repeat and time (the one that's on, then the later);
// and Rick's newest_wins: an alarm that's on and wasn't in the saved list (by name|when|time) turns every other alarm
// off, Calendar, Catch-up and Nap alarms apart. So switching on one already in the list is a plain toggle.
const TPL_KEYS = ['type', 'arg', 'param', 'param_description', 'duration', 'snooze', 'auto_dismiss', 'action', 'action_param', 'backup', 'backupDelay'];
function kept(state, f) {
  const n = +f.get('n') || 0, sent = Array.from({ length: n }, (_, i) => Object.fromEntries(ALARM_KEYS.map(k => [k, f.get(i + '_' + k) || ''])));
  const isCal = a => a.name.startsWith('Calendar: '), helper = a => a.name === 'Catch-up' || a.name === 'Nap', key = a => a.name + '|' + a.when + '|' + a.time;
  if (f.has('tpl')) state.calTpl = { ...Object.fromEntries(TPL_KEYS.map(k => [k, sent[+f.get('tpl')][k]])), name: '', enabled: '', time: '', when: '', own: '' };
  const old = new Set(state.alarms.map(key)), counts = a => a.enabled === '1' && !helper(a) && !isCal(a);
  const added = sent.map(a => counts(a) && !old.has(key(a)));
  const any = added.some(Boolean);
  const out = sent.map((a, i) => {
    const own = isCal(a) && a.own === '1';
    const b = { ...a, ...(isCal(a) && !own && state.calTpl ? Object.fromEntries(TPL_KEYS.map(k => [k, state.calTpl[k]])) : {}), backup: '0', own: own ? '1' : '' };
    if (!/^\d+$/.test(b.backupDelay) || +b.backupDelay > 120) b.backupDelay = '5';
    if (any && counts(a) && !added[i]) b.enabled = '0';
    return b;
  });
  return out.filter((a, i) => !out.some((b, j) => j !== i && key(b) === key(a) && (b.enabled === '1' && a.enabled !== '1' || (j > i && (b.enabled === '1') === (a.enabled === '1')))));
}
const reachClock = {};
function chumbyScene(q, s) {
  const a = new URL(q.url, 'http://x').searchParams.get('a');
  // A real 320 x 240 capture from the Chumby on every Chumby shot, so the hero can be judged.
  const shot = () => { s.setHeader('content-type', 'image/jpeg'); s.end(require('fs').readFileSync(__dirname + '/chumby-screen.jpg')); return true; };
  // The route failing, not the Chumby (2026-11-11, "i hate opening the app and getting an its offline message"):
  // blip: for the first 7 s after the app opens nothing answers (each request hangs past the app's 8 s timeout and is
  //       dropped), then everything answers as usual. Nothing about it may reach the screen.
  // gone: nothing ever answers. Only after about 25 s, with every route tried, may a calm line say so.
  // back: nothing answers for the first 40 s, long enough for the line to come, then everything does; the line must
  //       leave in one spring with nothing left behind.
  // A request after a quiet minute is a new launch, which starts the clock again.
  const reach = (q.url.match(/^\/(blip|gone|back)\//) || [])[1];
  if (reach) {
    const now = Date.now(), r = reachClock[reach];
    if (!r || now - r.last > 60000) reachClock[reach] = { start: now, last: now }; else r.last = now;
    if (reach === 'gone' || now - reachClock[reach].start < (reach === 'back' ? 40000 : 7000)) { setTimeout(() => s.destroy(), 9000); return true; }
    return false;
  }
  if (a === 'shot' && !/^\/slow\//.test(q.url)) return shot();
  const m = q.url.match(/^\/(aring\w*|late\d+[a-z]*|ringing|snoozed|dead|slow|failonce[a-z]*|fail|live|livepin[a-z]*|liveringing|livestale|livelate|liveslow|livestill|livequeued|liveended\d*|livenoway\d*|livemany|skipped|playing|night|songchange|orphan|onceonly|calonly|moved|precedencedaily|precedencepast|precedence|livenapfail|livenap|nap|missed|soundsreal|soundsmany|soundsfail|soundsslow|soundsplay|soundsrefused|woke|stopslow|stopnever|stopsong|airplaying|toneslow|tonefail|birdsongfail|birdsong|quietday|noalarm)\//);
  if (!m) return false;
  const scene = m[1];
  // failonce…: a live copy of the sample whose first save is turned down after 3 s ("can't write") and whose next is
  // taken after 2 s, for a Retry that lands. Each name is its own copy, so each film starts fresh.
  if (scene.startsWith('failonce') && !chumbyLive[scene]) chumbyLive[scene] = { sys: { ...data.sys, ring: '' }, state: JSON.parse(JSON.stringify(data.state)), failsLeft: 1 };
  // livenap (12-14, the nap switch that looked stuck): a live copy with the Nap set 21 minutes out, whose saves are taken
  // but answered after 4 s, as his took about 10 s, for the film of the nap switched off in the list.
  // livenapfail: the same, whose first save is turned down after 3 s ("can't write"), for the switch going back on with its note.
  if ((scene === 'livenap' || scene === 'livenapfail') && !chumbyLive[scene]) { const st = JSON.parse(JSON.stringify(data.state)); st.alarms = [...st.alarms, alarm({ name: 'Nap', when: 'once', time: String(Math.floor(Date.now() / 60000) + 21), duration: '5' })]; chumbyLive[scene] = { sys: { ...data.sys, ring: '' }, state: st, ...(scene === 'livenapfail' ? { failsLeft: 1 } : {}) }; }
  // livepin… (12-25): a live copy whose panel takes 12 s to pin a skip or let one go, as a real panel can take 10 to 20 s: the
  // answer says "pending" with the skip as it was, and a=state changes 12 s later. Each name is its own copy.
  if (scene.startsWith('livepin') && !chumbyLive[scene]) chumbyLive[scene] = { sys: { ...data.sys, ring: '' }, state: JSON.parse(JSON.stringify(data.state)) };
  // late11, late20, late3 (with letters after, a copy each): every save is taken at once, its answer N seconds later (12-31).
  if (scene.startsWith('late')) {
    if (!chumbyLive[scene]) chumbyLive[scene] = { sys: { ...data.sys, ring: '' }, state: JSON.parse(JSON.stringify(data.state)) };
    standLog(`${scene} ${q.method} ${a}`);
    if (q.method === 'POST') { const end = s.end.bind(s); s.end = (...x) => { setTimeout(() => end(...x), parseInt(scene.slice(4)) * 1000); return s; }; }
  }
  if (scene === 'livenap' && q.method === 'POST') { const end = s.end.bind(s); s.end = (...x) => { setTimeout(() => end(...x), 4000); return s; }; }
  const json = v => { s.setHeader('content-type', 'application/json'); s.end(JSON.stringify(v)); return true; };
  // The Chumby's backup (12-23, the 12-24 device build's answers; a plain alarm beep since that evening, "Backup beep" in
  // the app, the scenes keeping their names): a=ring says "backup" on with an empty ring line until
  // Stop (cmd ringoff) is answered "backup stopped" 1.5 s later. birdsongfail: the Stop gets no answer worth the name.
  if (scene === 'birdsong' || scene === 'birdsongfail') {
    const t = Math.floor(Date.now() / 1000), b = (birdsongs[scene] = birdsongs[scene] || { since: t - 40, on: true });
    if (a === 'ring') return json(b.on ? { ok: true, ring: '', backup: { on: true, due: b.since - 120, since: b.since } } : { ok: true, ring: '' });
    if (a === 'cmd' && q.method === 'POST' && new URL(q.url, 'http://x').searchParams.get('c') === 'ringoff') {
      q.resume();
      if (scene === 'birdsongfail') { setTimeout(() => json({ ok: false, error: 'No answer' }), 1500); return true; }
      setTimeout(() => { b.on = false; json({ ok: true, done: true, how: 'backup stopped', ring: '', now: { t: t + 2, ring: '', hook: true } }); }, 1500);
      return true;
    }
  }
  // noalarm (12-23): every alarm switched off, so nothing rings next and Home has no alarm card under the remote.
  if (scene === 'noalarm' && a === 'state') return json({ ...stateNow(data.state), skipped: null, alarms: data.state.alarms.map(x => ({ ...x, enabled: '0' })) });
  // quietday (12-23): today is a calendar day, so the daily alarm is passed over; the calendar's alarm rang 90 minutes
  // ago (in the day's first two hours: it rings 90 minutes from now), for the note on the daily alarm's row.
  if (scene === 'quietday' && a === 'state') {
    const now = Math.floor(Date.now() / 60000), past = new Date().getHours() >= 2, m = now + (past ? -90 : 90);
    return json({ ...stateNow(data.state), skipped: null, ends: past ? [{ t: m * 60 + 180, kind: 'stop', name: 'Calendar: Shift' }] : [],
      alarms: [alarm({ name: 'omg', when: 'daily', time: '660' }), alarm({ name: 'Calendar: Shift', when: 'once', time: String(m), enabled: past ? '0' : '1' })] });
  }
  // A tone tried from a sound's list (12-23): both scenes answer the try 1.5 s late, so the wheel is seen before Stop.
  // toneslow takes the Stop 1.5 s late too (the wheel, then the try again); tonefail never answers it as done ("No
  // answer"), so Stop comes back with its note and goes by itself when the tone's 6 s are up.
  if ((scene === 'toneslow' || scene === 'tonefail') && a === 'test' && q.method === 'POST') {
    const stop = new URL(q.url, 'http://x').searchParams.has('stop');
    q.resume();
    setTimeout(() => json(stop && scene === 'tonefail' ? { ok: false, error: 'No answer' } : { ok: true }), 1500);
    return true;
  }
  if (scene.startsWith('sounds')) {
    if (a === 'hist') return json(soundsHist(scene));
    // soundsfail: every save is turned down after 3 s, for the film of a pick that doesn't reach the Chumby.
    if (scene === 'soundsfail') {
      if (q.method === 'POST') { q.resume(); setTimeout(() => json({ ok: false, error: "can't write" }), 3000); return true; }
      if (a === 'state') return json(stateNow(soundsState()));
      if (a === 'sys') return json({ ...data.sys, ring: '' });
      return false;
    }
    if (!chumbyLive[scene]) chumbyLive[scene] = { sys: { ...data.sys, ring: '' }, state: soundsState() };
    // soundsrefused (11-26 gate): a real-sized list, 12 stations, so a note at the list's end would be off screen
    if (scene === 'soundsrefused' && chumbyLive[scene].state.pandora.length < 12)
      chumbyLive[scene].state.pandora.push(...['Built to Spill Radio', 'Duster Radio', 'Mazzy Star Radio', 'Alvvays Radio', 'Beach House Radio', 'Hum Radio', 'Failure Radio', 'Codeine Radio'].map((name, i) => ({ id: String(31 + i), name })));
    // soundsslow: every save is taken, but its answer comes after 4 s, for the film of a pick on a slow Chumby (no flip-flop).
    if (scene === 'soundsslow' && q.method === 'POST') { const end = s.end.bind(s); s.end = (...x) => { setTimeout(() => end(...x), 4000); return s; }; }
  }
  if (scene.startsWith('aring')) {
    const ctl = (q.url.match(/\/ctl\?(\w+)/) || [])[1], live = aringScene(scene, ctl && ctl.startsWith('new_') ? ctl.slice(4) : '');
    if (ctl) { standLog(`${scene} ctl ${ctl}`); if (ctl === 'stop' && live.sys.ring) live.end('stop'); if (ctl === 'snooze' && live.sys.ring) live.end('snooze', Date.now() + 540000); if (ctl === 'stuck') live.stuck = true; if (ctl === 'slow') live.slow = true; if (ctl === 'down') live.down = true; if (ctl === 'up') live.down = false; return json({ ok: true, at: live.at / 1000 }); }
    if (live.down) { q.socket.destroy(); return true; }
    if (a === 'hist') return json({ ...data.hist, ends: live.state.ends });
    const c = a === 'cmd' && q.method === 'POST' && new URL(q.url, 'http://x').searchParams.get('c');
    if (c === 'ringoff' || c === 'ringsnooze') {
      q.resume(); standLog(`${scene} press ${c}`);
      // (stuck: it answers a Stop, and rings on)
      if (live.stuck && c === 'ringoff') { setTimeout(() => json({ ok: false, error: 'still ringing' }), 2500); return true; }
      const none = !live.sys.ring || (c === 'ringsnooze' && live.sys.ring[0] !== 'r');
      setTimeout(() => {
        if (!none) live.end(c === 'ringoff' ? 'stop' : 'snooze', c === 'ringoff' ? 0 : Date.now() + 120000);
        json({ ok: true, done: true, how: none ? 'nothing ringing' : 'hook', ring: live.sys.ring });
      }, none ? 300 : live.slow ? 17000 : 2500);   // (slow: long enough for pictures of the key pressed)
      return true;
    }
  }
  if (/^live(ended|noway)/.test(scene)) {
    // (each scene's first asks, to the shots' log: the film's length is counted from the first, and a slow start is seen)
    const fresh = !chumbyLive[scene], live = endScene(scene), t = Date.now() - live.first;
    if (fresh || (live.asks = (live.asks || 0) + 1) < 12) try { require('fs').appendFileSync('/tmp/chumby-ring-asks.log', `${new Date().toISOString()} ${scene} ${fresh ? 'first' : t + 'ms'} ${a || q.url}\n`); } catch {}
    if (scene.startsWith('liveended') && t > 9000 && live.sys.ring) { live.sys.ring = ''; live.ends = [{ t: Math.floor(Date.now() / 1000), kind: 'stop', name: 'Work' }]; }
    if (scene.startsWith('livenoway') && t > 4000 && t < 16000) { q.socket.destroy(); return true; }
    if (a === 'hist') return json({ ...data.hist, ends: live.ends || [] });
  }
  if (chumbyLive[scene]) {
    const live = chumbyLive[scene];
    if (q.method === 'POST') {
      let body = '';
      q.on('data', c => body += c);
      q.on('end', () => {
        const qs = new URL(q.url, 'http://x').searchParams, f = new URLSearchParams(body);
        if (scene === 'livestale' && a === 'cmd' && /^ring/.test(qs.get('c') || '')) live.stale = { at: Date.now(), body: { ...live.sys } };
        // Stop and Snooze, answered as the Chumby's chalarm does since 11-20: it waits for its panel's line to change and
        // says {ok, done, how, ring}. livestale is the older Chumby (a bare ok at once); livelate answers done:false and
        // its line changes 1.5 s after that (the app must read a=ring until it does); livestill says "still ringing"
        // to the first Stop and takes the second.
        if (a === 'cmd' && /^ring(off|snooze)$/.test(qs.get('c') || '')) {
          const c = qs.get('c'), idle = live.sys.ring === '';
          // every Stop and Snooze that reaches the Chumby, for the build's log (12-11: the phone alarm's keys)
          try { require('fs').appendFileSync('/tmp/chumby-ring-cmds.log', `${new Date().toISOString()} ${scene} ${c} (was ${JSON.stringify(live.sys.ring)})\n`); } catch {}
          const apply = () => {
            if (c === 'ringoff') live.sys.ring = '';
            else if (/^r/.test(live.sys.ring)) live.sys.ring = live.sys.ring.replace(/^r/, 's') + '\t' + (Math.floor(Date.now() / 1000) + 540);   // the hook's line: rings again at EPOCH
          };
          if (scene === 'livestale') { apply(); return json({ ok: true }); }
          if (idle) return json({ ok: true, done: true, how: 'nothing ringing', ring: '' });
          if (scene === 'livequeued') {
            const secs = () => Math.floor(Date.now() / 1000);
            live.press = { what: c === 'ringoff' ? 'stop' : 'snooze', at: secs(), state: 'waiting' };
            setTimeout(() => { apply(); live.press = { ...live.press, state: 'done', when: secs(), why: 'carried out by the panel that came back' }; }, 20000);
            setTimeout(() => json({ ok: true, done: false, how: 'queued', ring: live.sys.ring, now: { t: secs(), press: live.press } }), 1500);
            return;
          }
          if (scene === 'livelate') { setTimeout(apply, 2500); setTimeout(() => json({ ok: true, done: false, how: 'tap sent', ring: live.sys.ring }), 1000); return; }
          if (scene === 'livestill' && c === 'ringoff' && !live.refused) { live.refused = true; setTimeout(() => json({ ok: false, error: 'still ringing' }), 1500); return; }
          setTimeout(() => { apply(); json({ ok: true, done: true, how: 'hook', ring: live.sys.ring }); }, scene === 'liveslow' ? 5500 : 700);
          return;
        }
        // The panel's own skip, as the Chumby answers it: pinned by name (and the ring at or after `at`, epoch minutes)
        // since chumby 2c90cc9, an unknown name leaving no skip; without a name, the next Work. One pin only: a new skip
        // replaces it. (The hook's same-minute rule, a second copy due that minute skipped too, applies only to a copy
        // with the same name; the mock never rings, so there's nothing more to it here.)
        if (a === 'skip') {
          const name = qs.get('name');
          if (name !== null && (name.length > 64 || /[\x00-\x1f]/.test(name))) return json({ ok: false, error: 'bad name' });
          if (qs.get('at') !== null && !/^\d+$/.test(qs.get('at'))) return json({ ok: false, error: 'bad at' });
          const pin = name ? pinned(live.state, name, +(qs.get('at') || 0)) : nextWork();
          if (scene.startsWith('livepin')) { setTimeout(() => { live.state.skipped = pin; }, 12000); return json({ ok: true, pending: true, skipped: live.state.skipped }); }
          live.state.skipped = pin;
          return json({ ok: true, pending: false, skipped: live.state.skipped });
        }
        if (a === 'unskip') {
          if (scene.startsWith('livepin')) { setTimeout(() => { live.state.skipped = null; }, 12000); return json({ ok: true, pending: true, skipped: live.state.skipped }); }
          live.state.skipped = null; return json({ ok: true, pending: false, skipped: null });
        }
        // "Just this once" in one request, as the Chumby answers it (chumby 9d3c1a1): the one-off joins the list switched
        // on, any earlier one by that name replaced, no other alarm touched, and the skip is pinned to the usual ring.
        if (a === 'once') {
          const name = f.get('name') || '', at = +f.get('at'), to = +f.get('to'), oname = f.get('oname') || '';
          if (!/ \(just this once\)$/.test(oname) || / \(just this once\)$/.test(name)) return json({ ok: false, error: 'bad name' });
          if (!(at > 0 && to >= at && to <= at + 720)) return json({ ok: false, error: 'bad time' });
          const orig = live.state.alarms.find(x => x.name === name && x.enabled === '1');
          if (!orig) return json({ ok: false, error: 'no such alarm' });
          const one = { ...orig, name: oname, enabled: '1', when: 'once', time: String(to), backup: '0', backupDelay: '5', own: '' };
          if (f.get('type') !== null) for (const k of ['type', 'arg', 'param', 'param_description', 'duration', 'snooze', 'auto_dismiss']) one[k] = f.get(k) || '';
          live.state.alarms = [...live.state.alarms.filter(x => x.name !== oname), one];
          live.state.skipped = pinned(live.state, name, at);
          return json({ ok: true, confirmed: live.state.skipped !== null, pending: false, skipped: live.state.skipped });
        }
        // A Pandora station from its share link: the answer comes at once, the result in the state.
        if (a === 'pstation') {
          const id = ((f.get('u') || '').match(/station\/play\/(\d+)/) || [])[1], k = f.get('k') || '';
          live.state.pandoraAdd = id ? `${k}\tok\t${id}\tDream Pop Radio` : `${k}\terr\tthat link isn't a Pandora station`;
          if (id) live.state.pandora = [...live.state.pandora.filter(p => p.id !== id), { id, name: 'Dream Pop Radio' }];
          return json({ ok: true, pending: true });
        }
        // A Pandora station played now (chumby 2767a9a): the answer at once, the panel's music naming the station about
        // 6 s later as the Chumby's does once a track plays (its first song in the state with it); Stop clears it.
        if (a === 'play') {
          const id = qs.get('s') || '', st = (live.state.pandora || []).find(p => p.id === id);
          if (!st) return json({ ok: false, error: 'bad station' });
          // soundsrefused (11-26): the Chumby's own no, as its hook gives it when an alarm is under 20 minutes away by its
          // list (chalarm 468fcc73: "started": false, "why")
          if (scene === 'soundsrefused') return json({ ok: true, pending: false, station: st.name, started: false, why: 'an alarm rings in 12 min' });
          clearTimeout(live.playing);
          live.playing = setTimeout(() => {
            live.state.music = { source: 'pandora', label: st.name, state: id, playing: true };
            live.state.song = { t: Math.floor(Date.now() / 1000), title: 'Seagull', artist: 'Slowdive', album: 'Pygmalion' };
          }, 6000);
          return json({ ok: true, pending: false, station: st.name });
        }
        if (a === 'cmd' && qs.get('c') === 'stopmusic') { clearTimeout(live.playing); live.state.music = null; }
        // A channel chosen in the app stays chosen, so the channel shown doesn't snap back on the next reading.
        if (a === 'cmd' && qs.get('c') === 'channel') { live.state.channel = qs.get('v'); live.sys.chan = qs.get('v'); }
        // The volume, applied by the panel about two seconds after the command, as on the real Chumby (11-18).
        if (a === 'cmd' && qs.get('c') === 'volume') { const v = +qs.get('v'); setTimeout(() => { live.sys.vol = v; }, 2000); }
        // A channel's list saved: kept, and the channel reloaded as the Chumby does (about half a minute, with its readings
        // of what's playing blank for the first seconds), so a film shows the list holding still through it.
        if (a === 'chedit') {
          const id = qs.get('p'), ch = (live.chlist = live.chlist || JSON.parse(JSON.stringify(data.chlist))).channels.find(c => c.id === id);
          if (ch) ch.conf = Array.from({ length: +f.get('n') || 0 }, (_, i) => [f.get(i + '_id'), f.get(i + '_on'), f.get(i + '_secs')]);
          const was = live.sys.chan; live.sys.chan = ''; setTimeout(() => { live.sys.chan = was; }, 6000);
          return json({ ok: true, missing: 0 });
        }
        if (a === 'save' && live.failsLeft !== undefined) {
          if (live.failsLeft > 0) { live.failsLeft--; setTimeout(() => json({ ok: false, error: "can't write" }), 3000); return; }
          const why = saveProblem(f);
          if (!why) { live.state.alarms = kept(live.state, f); live.state.volume = +f.get('v'); live.state.fade = +f.get('f'); }
          setTimeout(() => json(why ? { ok: false, error: why } : { ok: true }), 2000);
          return;
        }
        if (a === 'save') {
          const why = saveProblem(f);
          if (why) return json({ ok: false, error: why });
          live.state.alarms = kept(live.state, f);
          live.state.volume = +f.get('v'); live.state.fade = +f.get('f');
          if (scene.startsWith('aring')) standLog(`${scene} saved: ${live.state.alarms.map(x => `${x.name} ${x.time} ${x.enabled ?? x.on ?? ''}`).join(', ')}`);
        }
        json({ ok: true });
      });
      return true;
    }
    // The live scene's readings move as the real Chumby's do (its uptime, load, free memory and Wi-Fi), so a reading
    // changes Home's status rows every poll, as on his phone: the film of Home pulled past its end (chumby-homepull-
    // portrait) must show every one of them held while the page is past its end, not landing under the pull.
    if (a === 'sys' && live.stale && Date.now() - live.stale.at < 7000) { s.setHeader('X-Chumby-Age', String((Date.now() - live.stale.at) / 1000)); return json(live.stale.body); }
    if (a === 'sys') { const n = Math.floor(Date.now() / 1000); return json(scene === 'live' ? { ...live.sys, up: live.sys.up + n % 100000, load: 0.3 + (n % 7) / 10, memFree: live.sys.memFree - (n % 5) * 400, wifi: 60 + (n * 7) % 31 } : live.sys); }
    if (a === 'state') return json(stateNow(live.state));
    if (a === 'chlist' && live.chlist) return json(live.chlist);
    // The hook's ringing line alone, as the Chumby's a=ring answers it (chumby 11-18).
    if (a === 'ring') return json(live.press ? { ok: true, ring: live.sys.ring, press: live.press } : { ok: true, ring: live.sys.ring });
    return false;
  }
  if (scene === 'slow') {
    // The first run, before anything has come back: nothing answers for half a minute.
    setTimeout(() => { if (a === 'shot') return shot(); if (data[a]) return json(data[a]); s.statusCode = 404; s.end(); }, 30000);
    return true;
  }
  if (a === 'shot') return shot();
  // Work rings with Beep, so that's what the card says.
  if (scene === 'ringing' && a === 'sys') return json({ ...data.sys, ring: 'r\tWork\tBeep' });
  if (scene === 'snoozed' && a === 'sys') return json({ ...data.sys, ring: 's\tWork\tBeep' });
  // The panel's own word on the ring, as the real a=state carries it: when it began (rang) and, snoozed, until when.
  if ((scene === 'ringing' || scene === 'snoozed') && a === 'state') {
    const t = Math.floor(Date.now() / 1000), began = t - (scene === 'ringing' ? 40 : 160);
    return json({ ...stateNow(data.state), rang: { t: began, name: 'Work' },
      ringing: scene === 'ringing' ? { state: 'ringing', name: 'Work', sound: 'Beep' } : { state: 'snoozing', name: 'Work', sound: 'Beep', until: t + 431 } });
  }
  if (scene === 'skipped' && a === 'state') return json({ ...stateNow(data.state), skipped: nextWork() });
  // Work moved for one ring by "just this once": its one-off ten minutes after the usual time, the Chumby's skip pinned
  // to the usual ring.
  if (scene === 'moved' && a === 'state') {
    const w = nextWork();
    return json({ ...stateNow(data.state), skipped: w, alarms: [...data.state.alarms, alarm({ name: 'Work (just this once)', when: 'once', time: String(Math.floor(w.at / 60) + 10), backupDelay: '5' })] });
  }
  // A "just this once" for Work, ten minutes after its usual ring, with the Chumby's skip no longer on that ring: both
  // would ring, which the app says plainly with the two ways back.
  // Ruling 12-04: tomorrow's shift (the app's sample plan: 6 PM, its wake 3:20 PM) taken by his own 1 PM one-off. The
  // list as the app's calendar save leaves it: the day's calendar alarm held off at 1 PM, omg (the no-work default) on
  // and kept quiet that day, Work off. Next alarm reads 1 PM tomorrow.
  if (scene === 'precedence' && a === 'state') {
    const d = new Date(), one = new Date(d.getFullYear(), d.getMonth(), d.getDate() + 1, 13, 0), m = String(Math.floor(one / 60000));
    return json({ ...stateNow(data.state), skipped: null, alarms: [alarm({ name: 'Work', time: '405', enabled: '0' }), alarm({ name: 'omg', when: 'daily', time: '660' }),
      alarm({ name: 'Up early', when: 'once', time: m }), alarm({ name: 'Calendar: Shift', when: 'once', time: m, enabled: '0' })] });
  }
  // The same day taken by a nameless daily 1 PM he made (12-04's real case): omg the no-work default, both on.
  if (scene === 'precedencedaily' && a === 'state') {
    const d = new Date(), one = new Date(d.getFullYear(), d.getMonth(), d.getDate() + 1, 13, 0), m = String(Math.floor(one / 60000));
    return json({ ...stateNow(data.state), skipped: null, alarms: [alarm({ name: 'Work', time: '405', enabled: '0' }), alarm({ name: 'omg', when: 'daily', time: '660' }),
      alarm({ name: '', when: 'daily', time: '780' }), alarm({ name: 'Calendar: Shift', when: 'once', time: m, enabled: '0' })] });
  }
  // After his alarm: today's shift (the app's caldaypast plan, its wake 40 minutes off), the calendar alarm held off at
  // the minute his one-off rang, 30 minutes ago; the one-off itself has left the list.
  if (scene === 'precedencepast' && a === 'state') {
    const m = String(Math.floor(Date.now() / 60000) - 30);
    return json({ ...stateNow(data.state), skipped: null, rang: { t: +m * 60 + 2, name: 'Up early' }, alarms: [alarm({ name: 'Work', time: '405', enabled: '0' }), alarm({ name: 'omg', when: 'daily', time: '660' }),
      alarm({ name: 'Calendar: Shift', when: 'once', time: m, enabled: '0' })] });
  }
  // onceonly (12-22, chumby-hotfix-1222): his own one-time alarm is the next ring (Work off), so Just this once opens
  // on it and its header reads "set for", never "usually" (88cb948).
  if (scene === 'onceonly' && a === 'state') {
    const m = String(Math.floor(Date.now() / 60000) + 180);
    return json({ ...stateNow(data.state), skipped: null, alarms: [alarm({ name: 'Work', time: '405', enabled: '0' }), alarm({ name: 'Up early', when: 'once', time: m })] });
  }
  // calonly (12-22): a calendar day's alarm is the next ring (Work off), for Just this once on a calendar alarm: it keeps
  // "usually" and the calendar's words (a calendar alarm is once on the Chumby, but its usual time is the calendar's).
  if (scene === 'calonly' && a === 'state') {
    const m = String(Math.floor(Date.now() / 60000) + 200);
    return json({ ...stateNow(data.state), skipped: null, alarms: [alarm({ name: 'Work', time: '405', enabled: '0' }), alarm({ name: 'Calendar: CR Shift: Screener', when: 'once', time: m })] });
  }
  if (scene === 'orphan' && a === 'state') {
    const w = nextWork();
    return json({ ...stateNow(data.state), skipped: null, alarms: [...data.state.alarms, alarm({ name: 'Work (just this once)', when: 'once', time: String(Math.floor(w.at / 60) + 10), backupDelay: '5' })] });
  }
  // The panel's own report of the ring in a=state too, as the real one gives it beside a=sys "ring".
  if (scene === 'ringing' && a === 'state') return json({ ...stateNow(data.state), ringing: { state: 'ringing', name: 'Work', sound: 'Beep', until: 0 } });
  if (scene === 'snoozed' && a === 'state') return json({ ...stateNow(data.state), ringing: { state: 'snoozing', name: 'Work', sound: 'Beep', until: 0 } });
  // A Pandora wake-up 5 minutes ago with no song logged yet; 8 s into the scene the Chumby's state names the first song,
  // so "Woke up to" (Sounds) must gain its tile live.
  // A wake-up 10 minutes ago, still playing: 8 s into the scene the Chumby's state names its first song and 16 s in its
  // second, as Pandora moves on, so "Woke up to" (Sounds) gains a new group, then a second tile in it, live. The ring is
  // in the state's "rang" as the real one gives it, and in the history once its songs are.
  if (scene === 'songchange' && (a === 'state' || a === 'hist')) {
    songScene.at ||= Date.now();
    const now = Date.now() / 1000, fire = Math.floor(now / 60) - 10, since = Date.now() - songScene.at;
    const wake = alarm({ name: 'Wake', time: String(fire), when: 'once', type: 'audio', arg: 'pandora', param: '1', param_description: 'Morning Mix' });
    const live = [{ t: fire * 60 + 12, title: 'Naima', artist: 'John Coltrane', album: 'Giant Steps' }, { t: fire * 60 + 280, title: 'Take Five', artist: 'Dave Brubeck', album: "Dave Brubeck's Greatest Hits" }]
      .filter((x, i) => since > (i ? 16000 : 8000));
    const rang = { t: fire * 60, name: 'Wake' };
    if (a === 'hist') return json({ ok: true, songs: [...live.slice().reverse(), ...data.hist.songs], rings: [rang, ...data.hist.rings] });
    // The wake-up's music is still playing, so Now and Woke up to tell the same story.
    return json({ ...stateNow(data.state), alarms: [...data.state.alarms, wake], song: live[live.length - 1] || null, rang, music: { source: 'pandora', label: 'Pandora Radio', state: 'playing', playing: true } });
  }
  // A nap set 20 minutes from now, as the app's chips or Control Center leave it: the one "Nap" one-off, a short Beep.
  if (scene === 'nap' && a === 'state') {
    return json({ ...stateNow(data.state), alarms: [...data.state.alarms, alarm({ name: 'Nap', when: 'once', time: String(Math.floor(Date.now() / 60000) + 20), duration: '5' })] });
  }
  // Three alarms from the last day that went wrong, one of each kind the Missed card names: missed outright, rang late,
  // and rang with no sound heard.
  if (scene === 'missed' && a === 'state') {
    const now = Date.now() / 1000;
    return json({ ...stateNow(data.state), missed: [{ at: now - 9 * 3600, rang: false, name: 'Weekend' }, { at: now - 5 * 3600, rang: true, name: 'Work' }, { at: now - 40 * 60, rang: true, silent: true, name: 'Nap' }] });
  }
  // Pandora playing a song it started a minute and a half ago, for Sounds' Now.
  // woke (12-17, "the woke up to section is broken like wrong album art and weird formatting"): his real history from
  // 12-12 to 12-17 (ci/woke-1217.json), moved by whole days so the 12-17 3:25 PM CR Shift ring is the latest past one,
  // with Khalid's "Location" playing now, as on his Home at 9:25 PM. Covers come from the real iTunes lookup.
  if (scene === 'woke' && (a === 'state' || a === 'hist')) {
    const w = JSON.parse(require('fs').readFileSync(require('path').join(__dirname, 'woke-1217.json'), 'utf8'));
    const ring = 1797539100, now = Date.now() / 1000;
    let shift = 0; while (ring + shift + 4 * 3600 > now) shift -= 86400; while (ring + shift + 86400 + 4 * 3600 <= now) shift += 86400;
    const songs = w.songs.map(x => ({ ...x, t: x.t + shift })).filter(x => x.t < now - 600 && x.title !== 'Location');
    const loc = { t: Math.floor(now - 90), title: 'Location', artist: 'Khalid', album: 'American Teen' };
    const rings = w.rings.map(r => ({ ...r, t: r.t + shift })), ends = w.ends.map(e => ({ ...e, t: e.t + shift }));
    if (a === 'hist') return json({ ok: true, songs: [loc, ...songs].sort((x, y) => y.t - x.t), rings, ends });
    return json({ ...stateNow(data.state), song: loc, rang: rings[0], music: { source: 'pandora', label: 'Step On Me Radio', state: 'playing', playing: true } });
  }
  // Stop on the Now card (12-22): stopslow goes quiet 3 s after the press, stopnever keeps playing; airplaying is a phone's
  // AirPlay on the Chumby, stopped the same way. Each launch starts afresh (a state asked for over 25 s after the Stop).
  if (scene === 'stopslow' || scene === 'stopnever' || scene === 'stopsong' || scene === 'airplaying') {
    const st = global.stopDemo = global.stopDemo || {};
    if (a === 'cmd' && new URL(q.url, 'http://x').searchParams.get('c') === 'stopmusic') { st[scene] = Date.now(); return json({ ok: true }); }
    const since = st[scene] ? Date.now() - st[scene] : -1, quiet = scene !== 'stopnever' && since > 3000 && since < 25000;
    const music = scene === 'airplaying' ? { source: 'airplay', label: 'Sample Phone', state: '', playing: true } : { source: 'pandora', label: 'Sample Radio', state: '1', playing: true };
    if (a === 'state') return json({ ...stateNow(data.state), music: quiet ? null : music, ...(scene === 'stopsong' ? { song: { t: Math.floor(Date.now() / 1000) - 60, title: 'Seagull', artist: 'Slowdive', album: 'Pygmalion' } } : {}) });
  }
  if (scene === 'playing' && a === 'state') return json({ ...stateNow(data.state), music: { source: 'pandora', label: 'Pandora Radio', state: 'playing', playing: true } });
  // Night mode on, for Home's day/night pill lit as Night.
  if (scene === 'night' && a === 'sys') return json({ ...data.sys, night: 1 });
  if (scene === 'playing' && a === 'hist') return json({ ok: true, songs: [{ t: Date.now() / 1000 - 90, title: 'Blue in Green', artist: 'Miles Davis', album: 'Kind of Blue' }, ...data.hist.songs] });
  if (scene === 'dead') {
    // The Mac answers, but says the Chumby itself hasn't for 25 minutes.
    if (a === 'health') return json({ up: false, lastSeen: Date.now() / 1000 - 25 * 60 });
    if (a === 'sys' || a === 'state' || a === 'chlist') { s.statusCode = 502; s.end(); return true; }
  }
  // Every save turned down, the way a Chumby that can't write its alarm file turns one down (any change can meet this;
  // "bad count" only ever meets an added alarm, so a failed switch-off must not show it).
  // Three seconds before saying so, as a slow write would, so "Trying again…" is seen at rest on a retry.
  if (scene === 'fail' && q.method === 'POST') { setTimeout(() => json({ ok: false, error: "can't write" }), 3000); return true; }
  return false;
}

// ---- TV app poses (separate block) -----------------------------------------------------------------------------------
// Real assets where the sample pictures hid misses: the TV's own banners (one of them, YouTube Music's, really is a white
// logo on white, which the app must never show as it is), and the Watch tab's rows as the bridge really sends them, with
// the personal rows swapped for public titles. Then scenes asked for by a path in front of the address:
//   /tour         Mint playing, its cover changing every 5 s, so a tab tour shows whether the art behind each page keeps up.
//   /flickstream  A stream flick end to end: play-stream takes about 6 s and reports each step as a line of NDJSON, while
//                 the status goes from the home screen to Stremio open, its player paused, then playing.
//   /blankbanner  YouTube Music's banner as it once came from the Mac, white on white, to show the app's drawn one.
//   /cold         Status as the real box first answers after a quiet spell: no CPU reading, nothing moving, no history.
//   /rasleep /roffline /ryoutube /rmint /rmintplain /ridle /repisode
//                 The Remote's states: the TV asleep, the TV not answering, a YouTube video playing, Mint's music only,
//                 nothing on (the home screen), and a Stremio episode part way through. rmintplain is rmint with a song
//                 whose words have no times (Mint's untimed lyrics), for the Playing tab's plain words and Show all.
//   /rfilm /rjoin /rstall
//                 The live picture's own states: a Stremio film playing with its poster (the stream stops for it); joining
//                 a recording under way, as the bridge does it (headers at once, then after 1.2 s everything since the last
//                 key frame in one write, counted in x-replay-frames, then 30 a second), on the home screen; and a
//                 stream that answers and never sends a picture, with no still to be had either, on the home screen.
//   /fslowlist    freal's list, answered after 2 s.
//   /fnormal /fslow /ffail /foffline /falready /fbridgeon /fjoined
//                 The flick's starts (tv-iphone.md §2.5a): play-stream as NDJSON with each step's time since the request
//                 (awake 0, sent 120, player 2000, playing 3200); slow (playing at 9 s); failing (two fallbacks retried,
//                 then failed:"start"); the TV not answering for 2 s; and the film already playing on the TV, where nothing
//                 may be sent. Status carries starting and lastStart, prepare answers {ok, awake, fresh}, and every send is
//                 logged to /tmp/tv-flick-sends.log (GET /<scene>/reset clears it). bridgeon: the bridge finds it already
//                 on and answers {ok, alreadyOn} at once; joined: the answer carries joined:true. Both are plain successes.
//   /funreach /fcovered /ftvdown
//                 Round 33. unreach: play-stream is taken and never answered, not a byte (the phone away with no way to the
//                 Mac), while readings go on answering: the app's own watch must say "Reaching the TV…" and then "Can't
//                 reach the TV right now", with the same send as the way on. tvdown: the Mac answers "got" and then that
//                 the TV isn't answering (reason tv-offline): said as that, no stream set apart. covered: the start gets its player, another app comes up
//                 over it twice, and the Mac ends it as {error:"Stopped", covered:"<package>"} (bridge patch 1223).
//                 Every NDJSON start (but offline's and unreach's) opens with {"phase":"got"} the moment it arrives, as the
//                 patched bridge does.
//   /fnogot /fpick /flost /flostquiet /fpaused /fpausedfront
//                 Gate B on round 32 (12-23). nogot: the bridge as it is live today: no "got", no `got` in its status, 404
//                 for throw-state, and not a byte of the start for 6 s (its look at the box on a slow night), while its
//                 status says the start is under way: the app may say it is reaching the TV and must never say it can't.
//                 pick: the same older bridge with the start unknown to its status for the first 4 s (a pick's lookup): the
//                 app asks `again` and joins, and one start is logged. lost: the first send is taken and its start runs
//                 (playing at 16 s), its answer never comes, and the Mac answers nothing at all for 9 s (the tailnet out
//                 one way); after that readings and `again` are answered. lostquiet: the same with playing at 9 s and a
//                 status that says nothing of it until an `again` has been answered. In both, the sends log's "start"
//                 lines count the starts: one, whatever is pressed. unreach (changed): nothing at all is answered from the
//                 first throw on (the phone away with no way to the Mac), where it used to go on answering readings.
//                 paused: Heat paused at 30:00 behind the home screen; a throw of it must be sent and bring it back,
//                 playing. pausedfront: paused with Stremio in front; the Mac answers {ok, alreadyOn} and plays it on.
//                 And in every flick scene: a second send marked `again` joins the start in flight or hears the ended
//                 one's answer (logged "again-joined", "again-answered"), each start is logged as "start", and
//                 stop-playing ends the start there and then (it used to play on: r32's call-off film ended "on the TV").
//   /fother       Round 34. Another film is playing when one is thrown, the status still says the start before it went well
//                 (lastStart ok, token s0, the token this throw has too), and the TV has the thrown film's name only 1.2 s
//                 after the Mac's "playing". The landing must be on that word: not on the old one, not on the other film,
//                 not on the late name. Every flick scene now logs "plays" and "start-ended" with their own times.
//   /flostlong /fawaystop /fawaypause /frestart
//                 Round 35. lostlong: lost, silent for 16 s and playing at 21 s: "Try again" is pressed by a finger while it is
//                 the only thing that helps. awaystop, awaypause: the throw is taken and plays at 3.2 s, its line goes silent at
//                 1.5 s and every other with it (the phone in his pocket) until GET /<scene>/back, when they are all dead and
//                 the film has been stopped, or paused, at the TV: nothing may start. restart: the Mac goes 1.8 s in and comes
//                 back knowing nothing, the link already out and playing at 12 s, as his starts do: one "start", and it lands. falready: another
//                 stream of Heat goes with `switch` and is played in its place; the same one is answered alreadyOn.
//   /real         The real bridge's quirks, not the sample's perfect answers (Richard, 2026-11-05: bugs on his TV never
//                 showed here). A Stremio episode playing from 0:00 with no length for its first 20 s, then the catalogue's
//                 rounded 26 min against a real 21:55 (put right by the first seek); Mint's paused song still listed beside
//                 it; status answers 0.3–0.9 s late, every seventh 2 s; play and pause reaching the status 2.2 s after the
//                 key; a stream send taking about 12 s across its steps and starting the episode over; the playing show
//                 in Continue watching; a Stremio home of short rows; and the TV not answering from 30 to 35 s in. Every
//                 send to the TV is logged to /tmp/tv-real-sends.log, so a flow that must not re-send can be checked.
// And /api/tv/screen-live, a short canned H.264 stream of a drawn home screen, sent at 30 frames a second, looping.
function tvPose(q, s) {
  if (tvGoesOn(q, s)) return true;
  const fs = require('fs');
  const json = v => { s.setHeader('content-type', 'application/json'); s.end(typeof v === 'string' ? v : JSON.stringify(v)); return true; };
  const scene = (q.url.match(/^\/(tour|flickstream|blankbanner|cold|rtvoff|rtvwaking|rtvawayfilm|rtvaway|rcecoff|rasleep|roffline|ryoutubebare|ryoutube|rmintplain|rmidturn|rskip|rsame|rlost|rseeklost|rawaystuck|raway|rwakecec|rpressfail|rpowerstuck|rpowerslow|rpower|rsongend|rmint|rcycle|ridle|repisode|rfilm|rjoin|rstall|rnoruntime|realscrub|reallong|real|live|fnormal|fslow|ffail|foffline|funreach|fcovered|ftvdown|falready|fbridgeon|fjoined|fnogot|fpick|flostquiet|flost|fpausedfront|fpaused|fother|flostlong|fawaystop|fawaypause|frestart|slowhome|slowdev|outage|fslowlist|freal|wsparse)(?=\/)/) || [])[1];
  if (scene) q.url = q.url.slice(scene.length + 1);
  const path = q.url.split('?')[0], query = new URL(q.url, 'http://x').searchParams;
  // /rmidturn (r26, gate A on r25: the mid-turn wait never logged): Heat, then the song for one reading only, then the home
  // screen. With the app's -midTurnProbe asking again 150 ms into the song's turn, the home screen's reading lands inside
  // that turn and must wait for it ("waits … for the turn under way").
  // r27 (gate A on r26: no evidence, the probe's reading came 1.56 s and 0.79 s after the song's): counted from the app's
  // own first reading, not from the reset. Timed from the reset, a slow launch made the first reading the song itself, a
  // cold reading the probe leaves alone, and the turn it did probe (song to home) had nothing after it. Now the first
  // reading is always Heat; the song comes on the first reading 6.5 s after that, past the launch's prewarms and stalls
  // (3.5-5 s after the first reading on CI), and is answered once; every reading after it is the home screen.
  if (scene === 'rmidturn' && path === '/reset') { tvPose.midturn = { first: 0, phase: 0 }; return json({ ok: true }); }
  // Round 31, a press and its answer (GET /<scene>/reset first; the app's "-press next@9" presses):
  //   /rskip        Mint playing, its clock running; next and previous change the song 2 s after each key.
  //   /rpressfail   the same song with every key, queue edit and TV setting refused after 0.4 s.
  //   /rpower       a film playing; sleep and wake take effect 2.5 s after the key.
  //   /rpowerstuck  the same, the key taken and the TV never going to sleep.
  //   /rsongend     Mint playing behind the home screen, 12 s from its end on the first reading, that same reading ever
  //                 after: the song runs out by the clock alone, and the face must turn whole.
  // Round 32:
  //   /raway        a film paused on the box, the Sony on PlayStation 5; "tv-on" (or the sleep key, as the bridge takes it
  //                 then) brings the Sony to the box 3 s later.
  //   /rawaystuck   the same, the Sony never coming over.
  //                 Round 33, reset with ?unknown=1: 3 s after "tv-on" the box no longer hears which input the Sony
  //                 shows (input '', as the bridge has it until an active-source message comes) and never hears "box".
  //                 The phone must stop saying "On PlayStation 5", claim nothing, and let the ask go unsaid, two
  //                 seconds after that reading (round 34; at 12 s before).
  //   /rpowerslow   rpower with the first reading 4 s late: Power pressed before it, on the kept reading.
  //   /rsame        Mint playing, next taken and the song never changing.
  //   /rlost        Mint playing; once any key has been taken, no reading is ever answered again.
  //   /rseeklost    a film; Start over takes effect 3 s later and its own answer never comes.
  //   /rwakecec     box and Sony asleep; wake brings the box up at once and the Sony says "coming on" for 28 s.
  if (/^r(skip|same|lost|seeklost|away|awaystuck|wakecec|pressfail|power|powerstuck|powerslow|songend)$/.test(scene || '')) {
    if (path === '/reset' || !tvPose.press || tvPose.press.scene !== scene) tvPose.press = { scene, song: 0, began: Date.now() - 40000, asleep: false, home: false, first: 0, unknownMode: path === '/reset' && query.get('unknown') === '1' };
    if (path === '/reset') return json({ ok: true });
    const st = tvPose.press, now = Date.now();
    if (q.method === 'POST' && scene === 'rpressfail' && /\/(key|queue-op|setting)$/.test(path)) { q.resume(); setTimeout(() => { s.statusCode = 503; json({ error: 'refused' }); }, 400); return true; }
    if (q.method === 'POST' && path === '/api/tv/key') {
      let b = ''; q.on('data', c => b += c); q.on('end', () => {
        let k = ''; try { k = JSON.parse(b).key; } catch {}
        if (scene !== 'rsame' && scene !== 'rlost' && (k === 'next' || k === 'previous')) setTimeout(() => { st.song = Math.max(0, st.song + (k === 'next' ? 1 : -1)); st.began = Date.now(); }, 2000);
        st.keyed = true;
        if (scene === 'raway' && k === 'sleep') setTimeout(() => { st.here = true; }, 3000);
        if (scene === 'rwakecec' && k === 'wake') st.woke = Date.now();
        if (/^rpower(slow)?$/.test(scene) && (k === 'sleep' || k === 'wake')) setTimeout(() => { st.asleep = k === 'sleep'; st.home = true; }, 2500);
        json({ ok: true });
      });
      return true;
    }
    if (q.method === 'POST' && path === '/api/tv/tv-on') { q.resume(); if (scene === 'raway') setTimeout(() => { st.here = true; }, 3000); if (scene === 'rawaystuck' && st.unknownMode) setTimeout(() => { st.unknown = true; }, 3000); json({ ok: true }); return true; }
    if (q.method === 'POST' && path === '/api/tv/player-seek-to' && scene === 'rseeklost') { q.resume(); setTimeout(() => { st.began = Date.now() + 3000000; }, 3000); return true; }
    if (path === '/api/tv/status') {
      if (scene === 'rlost' && st.keyed) return true;
      if (scene === 'rpowerslow' && !st.first) { st.first = now + 4000; }
      if (scene === 'rpowerslow' && now < st.first) { setTimeout(() => tvPose(Object.assign(q, { url: '/rpowerslow/api/tv/status' }), s), st.first - now + 5); return true; }
      const v = JSON.parse(tvStatus);
      if (/^raway/.test(scene)) {
        delete v.music; v.app = 'com.stremio.one';
        v.session = { pkg: 'com.stremio.one', playing: false, description: ['Heat'], position: 3000000, sampledAt: now, duration: 10200000, canSeek: true, art: posterFor('Heat') };
        v.cec = st.here ? { enabled: true, tv: 'on', input: 'box', brand: 'Sony' } : st.unknown ? { enabled: true, tv: 'on', input: '', brand: 'Sony' } : { enabled: true, tv: 'on', input: 'other', source: 'PlayStation 5', brand: 'Sony' };
      } else if (scene === 'rwakecec') {
        delete v.music; v.app = 'com.google.android.tvlauncher';
        const up = st.woke ? now - st.woke : -1;
        if (up < 0) v.screen = 'asleep';
        v.cec = { enabled: true, tv: up < 0 ? 'off' : up < 28000 ? 'waking' : 'on', input: 'box', brand: 'Sony' };
      } else if (/^r(power|seeklost)/.test(scene)) {
        delete v.music;
        if (st.home) { v.app = 'com.google.android.tvlauncher'; if (st.asleep) v.screen = 'asleep'; }
        else { v.app = 'com.stremio.one'; v.session = { pkg: 'com.stremio.one', playing: true, description: ['Heat'], position: 3000000 + (now - st.began), sampledAt: now, duration: 10200000, canSeek: true, art: posterFor('Heat') }; }
      } else if (scene === 'rsongend') {
        st.first = st.first || now;
        v.app = 'com.google.android.tvlauncher';
        v.music = { ...v.music, position: 168000, duration: 180000, sampledAt: st.first };
      } else {
        v.app = 'com.codex.musicwebtv';
        v.music = { ...v.music, title: ['Sample Song', 'Second Song', 'Third Song', 'Fourth Song'][st.song % 4], art: tvBase + '/art' + (st.song % 3) + '.png', position: now - st.began, sampledAt: now };
      }
      return json(v);
    }
  }
  if (scene === 'real') { tvReal.known = false; tvReal.long = false; return tvReal(q, s, path, query, json); }
  // The same show with a name that takes two lines and words that run past every reserve: the cut description (faded,
  // "More") and, open flat, the poster's budget under a two-line name with "On the TV" at the foot.
  if (scene === 'reallong') { tvReal.known = false; tvReal.long = true; return tvReal(q, s, path, query, json); }
  // The real scene with the episode's length known from the start, for the shot of a drag along the bar with its bubble.
  if (scene === 'realscrub') { tvReal.known = true; tvReal.long = false; return tvReal(q, s, path, query, json); }
  if (/^f(normal|real|slowlist|slow|fail|offline|unreach|covered|tvdown|already|bridgeon|joined|nogot|pick|lostquiet|lost|pausedfront|paused|other|lostlong|awaystop|awaypause|restart)$/.test(scene || '')) return tvFlickStart(scene.slice(1), q, s, path, json);
  // The prepare call's answer everywhere else too, in the bridge's own shape.
  if (q.method === 'POST' && path === '/api/tv/prepare') { let b = ''; q.on('data', c => b += c); q.on('end', () => { let v = {}; try { v = JSON.parse(b || '{}'); } catch {} json({ ok: true, awake: true, fresh: !!v.token }); }); return true; }
  // /slowdev: the box slow to answer (its readings take 4 s), so leaving Status or pushing Settings cuts a request short,
  // as on a slow tunnel: nothing may be said for that (gate HOLD of 8446178).
  if (scene === 'slowdev' && path === '/api/tv/device' && !q.delayed) { q.delayed = true; setTimeout(() => { if (!s.destroyed) tvRoute(q, s); }, 4000); return true; }
  // /slowhome: Stremio's home answered after 5 s, so Watch's waiting row (its skeleton cards) is filmed at rest.
  if (scene === 'slowhome' && path === '/api/tv/stremio' && !query.get('q') && !q.delayed) { q.delayed = true; setTimeout(() => { if (!s.destroyed) tvRoute(q, s); }, 5000); return true; }
  // /outage: the Mac gone from 10 s to 50 s after GET /outage/reset (every connection dropped, as with Tailscale down),
  // then back. Nothing may be said for about 25 s; then a calm amber "Can't reach the Mac", cleared on its return.
  if (scene === 'outage' && path === '/reset') { tvPose.outage = query.has('far') ? Date.now() + 1e9 : Date.now(); return json({ ok: true }); }
  if (scene === 'outage') { const t = Date.now() - (tvPose.outage || 0); if (t > 10000 && t < 50000) { s.destroy(); return true; } }
  if (scene === 'cold' && path === '/api/tv/device') {
    return json({ model: 'onn. 4K Streaming Box', android: '14', resolution: '1920x1080', wifi: 'Home Wi-Fi', ip: '192.168.1.2', uptime: 122000, cpu: 0, memUsed: 1.4e9, memTotal: 2e9, diskUsed: 3.3e9, diskTotal: 4.7e9, tempC: 46, rxRate: 0, txRate: 0, hist: { cpu: [], mem: [], rx: [], tx: [] } });
  }
  if (path === '/api/tv/icon') {
    const blank = __dirname + '/tv-icons-blank/' + query.get('pkg') + '.png';
    const file = scene === 'blankbanner' && fs.existsSync(blank) ? blank : __dirname + '/tv-icons/' + query.get('pkg') + '.png';
    if (fs.existsSync(file)) { s.setHeader('content-type', 'image/png'); s.end(fs.readFileSync(file)); return true; }
    return false;
  }
  if (path === '/api/tv/discover' && !query.get('q') && !query.get('genre')) {
    tvPose.discover = tvPose.discover || JSON.parse(fs.readFileSync(__dirname + '/tv-discover.json'));
    const kindRows = tvPose.discover[query.get('type') === 'series' ? 'series' : 'movie'];
    // /wsparse: a catalogue with only two lists (Watch open on its side must not leave a pane empty).
    if (scene === 'wsparse') return json({ ...kindRows, rows: kindRows.rows.slice(0, 2) });
    return json(kindRows);
  }
  // A still taken after a key press: the same picture here, at once.
  if (path === '/api/tv/shot' && q.url !== '/api/tv/shot') { s.setHeader('content-type', 'image/png'); s.end(homeStill); return true; }
  if (/^\/art[0-2]\.png$/.test(path)) {
    const tones = [[[200, 60, 40], [40, 20, 90]], [[30, 150, 110], [10, 40, 60]], [[230, 190, 60], [120, 30, 120]]][+path[4]];
    s.setHeader('content-type', 'image/png'); s.end(png(300, 300, tones[0], tones[1])); return true;
  }
  // Mint's screen for a song whose words have no times: only the words, more than the dozen the Playing tab shows at first.
  if (scene === 'rmintplain' && path === '/api/tv/music-detail') {
    const verse = ['Words that come with no times at all', 'Set down plainly, one after another', 'A line about a long drive home', 'And another about the rain', ''];
    const words = [...verse, ...verse, ...verse, 'And the last line, on its own'];
    return json({ ok: true, title: 'Sample Song', artist: 'Sample Artist', album: 'Sample Album', playing: true, position_ms: 40000, duration_ms: 180000, airplay: false, asked_at: Date.now(),
      lyrics: { status: '', synced: false, lines: words.map(w => [0, 0, w]) },
      queue: { remaining: 7, items: ['Next Song', 'Another Song', 'Third Song'].map(title => ({ title, artist: 'Sample Artist', album: 'Sample Album', duration_ms: 200000, art: artFor(title) })) } });
  }
  // No picture to be had: the stream answers and stays silent, and no still comes either.
  if (scene === 'rstall' && path === '/api/tv/screen-live') { s.writeHead(200, { 'content-type': 'video/h264', 'cache-control': 'no-store' }); s.flushHeaders(); return true; }
  if (scene === 'rstall' && path === '/api/tv/shot') { s.writeHead(503); s.end(); return true; }
  if (path === '/api/tv/screen-live') {
    // Cut into pictures at each slice that starts one, and sent a picture every 33 ms, over and over.
    if (!tvPose.units) {
      const d = fs.readFileSync(__dirname + '/tv-screen.h264'), cuts = [];
      for (let i = 0; i + 3 <= d.length; i++) if (d[i] === 0 && d[i + 1] === 0 && d[i + 2] === 1) cuts.push(i > 0 && d[i - 1] === 0 ? i - 1 : i);
      const units = []; let pending = [];
      cuts.forEach((at, k) => {
        const end = k + 1 < cuts.length ? cuts[k + 1] : d.length, nal = d.subarray(at, end), head = nal[nal[2] === 1 ? 3 : 4];
        const type = head & 31, first = (nal[(nal[2] === 1 ? 3 : 4) + 1] & 0x80) !== 0;
        if ((type === 1 || type === 5) && first && pending.some(n => { const t = n[n[2] === 1 ? 3 : 4] & 31; return t === 1 || t === 5; })) { units.push(Buffer.concat(pending)); pending = []; }
        pending.push(nal);
      });
      if (pending.length) units.push(Buffer.concat(pending));
      tvPose.units = units;
    }
    // Joining: the catch-up the bridge sends a viewer arriving mid-recording, all at once, then the live pictures.
    const replay = scene === 'rjoin' ? Math.min(60, tvPose.units.length) : 0;
    s.writeHead(200, { 'content-type': 'video/h264', 'cache-control': 'no-store', 'x-replay-frames': String(replay) });
    let n = 0, timer = null;
    const go = () => { timer = setInterval(() => { s.write(tvPose.units[n % tvPose.units.length]); n++; }, 33); };
    const wait = replay ? setTimeout(() => { s.write(Buffer.concat(tvPose.units.slice(0, replay))); n = replay; go(); }, 1200) : (go(), null);
    q.on('close', () => { clearTimeout(wait); clearInterval(timer); });
    return true;
  }
  // /rcycle: what's on changes every 8 s, as it does on his TV (a show, a film, nothing, Mint, then an episode whose
  // length isn't known), so the Remote is filmed for anything that moves or resizes as a state comes and goes.
  const midTurn = () => {
    const m = tvPose.midturn || (tvPose.midturn = { first: 0, phase: 0 });
    if (path === '/api/tv/status') {
      const now = Date.now();
      if (!m.first) m.first = now;
      if (m.phase === 0 && now - m.first >= 6500) m.phase = 1; else if (m.phase === 1) m.phase = 2;
    }
    return ['rfilm', 'rmint', 'ridle'][m.phase];
  };
  const sc = scene === 'rcycle' ? ['repisode', 'rfilm', 'ridle', 'rmint', 'rnoruntime'][Math.floor(Date.now() / 8000) % 5] : scene === 'rmidturn' ? midTurn() : scene;
  if (/^r(tvoff|tvwaking|tvawayfilm|tvaway|cecoff|asleep|offline|youtube|youtubebare|mint|idle|episode|film|join|stall|noruntime)$/.test(sc || '') && path === '/api/tv/status') {
    const v = JSON.parse(tvStatus), now = Date.now();
    // Which sc's status the app really asked for, so a shot showing the sample's song can be told apart from one that
    // never reached its sc (review of dfd490e: ryoutubebare showed Mint's Sample Song).
    try { fs.appendFileSync('/tmp/tv-sc-status.log', sc + '\n'); } catch {}
    if (sc === 'rasleep') { v.screen = 'asleep'; v.app = 'com.google.android.tvlauncher'; delete v.session; delete v.music; }
    if (sc === 'roffline') { v.online = false; delete v.session; }
    // The television behind the box, over HDMI-CEC: turned off with its own remote while the box is awake; on another
    // device that names itself; and CEC off on the box (only Status says so).
    if (sc === 'rtvoff') { v.app = 'com.google.android.tvlauncher'; delete v.session; delete v.music; v.cec = { enabled: true, tv: 'off', input: 'box', brand: 'Sony' }; }
    // Coming on (a Sony takes 12 to 20 s), showing its last input meanwhile as his does: "Coming on", never "On PlayStation 5" and its key for a moment.
    if (sc === 'rtvwaking') { v.app = 'com.google.android.tvlauncher'; delete v.session; delete v.music; v.cec = { enabled: true, tv: 'waking', input: 'other', source: 'PlayStation 5', brand: 'Sony', others: ['PlayStation 5'] }; }
    if (sc === 'rtvaway') { v.app = 'com.google.android.tvlauncher'; delete v.session; delete v.music; v.cec = { enabled: true, tv: 'on', input: 'other', source: 'PlayStation 5', brand: 'Sony', keys: true, others: ['PlayStation 5'] }; }
    // His real case: a film left paused for the PlayStation. The bar and keys stay under the dark picture; play brings the TV back.
    if (sc === 'rtvawayfilm') { v.app = 'com.stremio.one'; delete v.music; v.session = { pkg: 'com.stremio.one', playing: false, description: ['Heat'], position: 3000000, sampledAt: now, duration: 10200000, canSeek: true, art: posterFor('Heat') }; v.cec = { enabled: true, tv: 'on', input: 'other', source: 'PlayStation 5', brand: 'Sony' }; }
    if (sc === 'rcecoff') { v.app = 'com.google.android.tvlauncher'; delete v.session; delete v.music; v.cec = { enabled: false }; }
    // A video the Mac hasn't found yet: no still, no length, only where it's got to (the yt-dlp search can take half a
    // minute or miss; r35: the Playing tab showed an empty box).
    if (sc === 'ryoutubebare') { v.app = 'com.google.android.youtube.tv'; delete v.music; v.session = { pkg: 'com.google.android.youtube.tv', playing: true, description: ['Lil B - Gotham City [ Music Video ] [ Official ]', 'Lil B'], position: 83000, sampledAt: now, canSeek: false }; }
    if (sc === 'ryoutube') { v.app = 'com.google.android.youtube.tv'; delete v.music; v.session = { pkg: 'com.google.android.youtube.tv', playing: true, description: ['Sample Video', 'Sample Channel'], position: 95000, sampledAt: now, duration: 610000, canSeek: false, art: tvBase + '/api/tv/shot' }; }
    // The song mid-play as the shot is taken: the sample's own reading is stamped when the mock started, so by the shot
    // the song had run out (3:00 / -0:00, gate dd1a).
    if (sc === 'rmint' || sc === 'rmintplain') { v.app = 'com.codex.musicwebtv'; delete v.session; v.music.sampledAt = now; }
    if (sc === 'ridle') { v.app = 'com.google.android.tvlauncher'; delete v.session; delete v.music; }
    if (sc === 'rjoin' || sc === 'rstall') { v.app = 'com.google.android.tvlauncher'; delete v.session; delete v.music; }
    if (sc === 'rfilm') { v.app = 'com.stremio.one'; delete v.music; v.session = { pkg: 'com.stremio.one', playing: true, description: ['Heat'], position: 3000000, sampledAt: now, duration: 10200000, canSeek: true, art: posterFor('Heat') }; }
    if (sc === 'repisode') { v.app = 'com.stremio.one'; delete v.music; v.session = { pkg: 'com.stremio.one', playing: true, description: ['Sample Series', 'S1E2 Episode Two'], position: 1260000, sampledAt: now, duration: 3480000, canSeek: true }; }
    return json(v);
  }
  // /live: the readings change under his finger, as the real box's do: every two seconds the last three apps come and go
  // (the Apps page's "Tools and settings" row with them) and the song pauses and plays (the Remote's player), so a fling
  // film on this scene shows whether a reading landing as a page is pulled past its end snaps it back (2026-11-08).
  if (scene === 'live' && path === '/api/tv/status') {
    const v = JSON.parse(tvStatus), odd = Math.floor(Date.now() / 2000) % 2 === 1;
    if (odd) v.apps = v.apps.slice(0, -3);
    v.music = { ...v.music, playing: !odd, sampledAt: Date.now() };
    return json(v);
  }
  if (scene === 'tour' && path === '/api/tv/status') {
    const v = JSON.parse(tvStatus);
    v.app = 'com.codex.musicwebtv';
    v.music = { ...v.music, art: tvBase + '/art' + (Math.floor(Date.now() / 5000) % 3) + '.png', sampledAt: Date.now() };
    return json(v);
  }
  if (scene === 'flickstream') {
    // How far into the start it is: nothing sent in the last 20 s is a fresh start.
    const t = tvPose.sent && Date.now() - tvPose.sent < 20000 ? (Date.now() - tvPose.sent) / 1000 : -1;
    if (path === '/api/tv/status') {
      const v = JSON.parse(tvStatus), now = Date.now();
      delete v.music;
      // Awake on the home screen first, as in every other shot of the sample TV, so nothing says it's waking.
      if (t < 2.4) v.app = 'com.google.android.tvlauncher';
      else v.app = 'com.stremio.one';
      if (t >= 3.6) v.session = { pkg: 'com.stremio.one', playing: t >= 5.2, description: ['Heat'], position: t >= 5.2 ? (t - 5.2) * 1000 : 0, sampledAt: now, duration: 10200000, canSeek: true };
      return json(v);
    }
    if (q.method === 'POST' && path === '/api/tv/play-stream') {
      tvPose.sent = Date.now();
      if (!/ndjson/.test(q.headers.accept || '')) { setTimeout(() => json({ ok: true }), 6000); return true; }
      s.writeHead(200, { 'content-type': 'application/x-ndjson', 'cache-control': 'no-store' });
      const lines = [[1200, { phase: 'awake' }], [2400, { phase: 'opening' }], [3600, { phase: 'player' }], [5200, { phase: 'playing' }], [6000, { ok: true }]];
      lines.forEach(([at, v]) => setTimeout(() => { s.write(JSON.stringify(v) + '\n'); if (v.ok) s.end(); }, at));
      return true;
    }
  }
  return false;
}

// Round 34. /rgoeson: an episode playing (S1 E2) and the TV going on to another by itself, `after` seconds after the app's
// first reading (GET /rgoeson/reset?after=14&to=3 first). A page of an episode he chose must stay on it through that; a show's
// own page, opened from its card in Continue watching here, goes with the TV. Everything else is the sample's.
function tvGoesOn(q, s) {
  // Round 35. /rgodead: the same episode staying on, and from the first throw on nothing at all is answered (the phone cut off).
  const kind = (q.url.match(/^\/(rgoeson|rgodead)(?=\/)/) || [])[1];
  if (!kind) return false;
  q.url = q.url.slice(kind.length + 1);
  const u = new URL(q.url, 'http://x'), json = v => { s.setHeader('content-type', 'application/json'); s.end(JSON.stringify(v)); return true; };
  if (u.pathname === '/reset' || !tvGoesOn.st) tvGoesOn.st = { first: 0, after: +(u.searchParams.get('after') || 14) * 1000, to: +(u.searchParams.get('to') || 3) };
  if (u.pathname === '/reset') return json({ ok: true });
  const st = tvGoesOn.st, now = Date.now();
  if (kind === 'rgodead') {
    st.after = Infinity;
    if (q.method === 'POST' && u.pathname === '/api/tv/play-stream') st.dead = true;
    if (st.dead) { q.resume(); return true; }
  }
  if (u.pathname === '/api/tv/status') {
    st.first = st.first || now;
    const v = JSON.parse(tvStatus), on = now - st.first >= st.after, n = on ? st.to : 2;
    v.app = 'com.stremio.one'; delete v.music;
    v.session = { pkg: 'com.stremio.one', playing: true, description: ['Sample Series', 'S1E' + n + ' Episode ' + n], position: on ? now - st.first - st.after : 1260000 + now - st.first, sampledAt: now, duration: 3480000, canSeek: true };
    return json(v);
  }
  if (u.pathname === '/api/tv/stremio' && !u.searchParams.get('q')) {
    const v = JSON.parse(tvStremio);
    v.rows[0].items.unshift({ title: 'Sample Series', subtitle: '2 seasons', art: posterFor('Sample Series'), id: 'tt1234567', kind: 'series' });
    return json(v);
  }
  return false;
}

// The flick scenes. The film thrown is the first in Continue watching ("Heat", a made-up sample's title already used above).
function tvFlickStart(kind, q, s, path, json) {
  const fs = require('fs'), now = Date.now(), LOG = '/tmp/tv-flick-sends.log';
  if (path === '/reset') {
    // A start still running from the film before ends with it.
    if (tvFlickStart.flight) { tvFlickStart.flight.timers.forEach(clearTimeout); for (const o of tvFlickStart.flight.outs) { try { o.end(); } catch {} } }
    tvFlickStart.flight = null; tvFlickStart.st = null; tvFlickStart.alreadyAt = 0; try { fs.unlinkSync(LOG); } catch {} return json({ ok: true });
  }
  const st = tvFlickStart.st && tvFlickStart.st.kind === kind ? tvFlickStart.st : (tvFlickStart.st = { kind, sent: 0, token: '', result: '', endedAt: 0, phase: '' });
  const log = (what, body) => fs.appendFileSync(LOG, JSON.stringify({ at: now, scene: kind, what, body }) + '\n');
  // The same with the time it is written, for a line from a start's own clock.
  const note = (what, body) => fs.appendFileSync(LOG, JSON.stringify({ at: Date.now(), scene: kind, what, body }) + '\n');
  const read = f => { let b = ''; q.on('data', c => b += c); q.on('end', () => { let v = {}; try { v = JSON.parse(b || '{}'); } catch {} f(v); }); return true; };
  const film = { pkg: 'com.stremio.one', description: ['Heat'], sampledAt: now, duration: 10200000, canSeek: true, art: posterFor('Heat') };
  // Where things are on the phone's screen is the film's own business: told also while the stand-in Mac is silent (r34: the
  // key on the lip told its place into the silence, and no finger could press it).
  if (path === '/api/tv/applied') return false;
  // Round 35. awaystop, awaypause: GET /back, as he opens the app again: every line held since is dead, the Mac answers, and
  // the film that played meanwhile has been stopped (or paused) with the TV's own remote.
  if (path === '/back') { for (const h of st.held || []) { try { h.destroy(); } catch {} } st.held = []; st.deafUntil = 0; st.left = kind === 'awaypause' ? 'paused' : 'stopped'; note('back', { left: st.left }); return json({ ok: true }); }
  if (/^away/.test(kind) && st.deafUntil && now < st.deafUntil) (st.held = st.held || []).push(s);
  // Answering nothing at all (unreach from its first throw on; lost for 9 s after its first): the socket is kept, silent.
  if (st.deafUntil && now < st.deafUntil) { if (q.method === 'POST') read(b => log('unanswered ' + path.slice(8), b)); return true; }
  // Whether this stand-in is the patched bridge (says "got", and says so in its status) or the one live today.
  const says = !['offline', 'nogot', 'pick'].includes(kind);
  if (path === '/api/tv/throw-state') {
    if (!says) { s.statusCode = 404; return json({ error: 'unknown' }); }
    const fl = tvFlickStart.flight;
    return json({ got: true, seen: (st.seen || []).includes(new URL(q.url, 'http://x').searchParams.get('id') || ''), flight: !!(fl && !fl.ended), ...(fl && !fl.ended ? { starting: { imdb: 'tt7654320', token: st.token, phase: st.phase || 'start', since: st.sent } } : {}) });
  }
  if (path === '/api/tv/status') {
    const v = JSON.parse(tvStatus);
    delete v.music;
    if (says) v.got = true;
    // Paused at 30:00 until something is thrown: behind the home screen, or with Stremio in front.
    if ((kind === 'paused' || kind === 'pausedfront') && !st.sent) { v.app = kind === 'paused' ? 'com.google.android.tvlauncher' : 'com.stremio.one'; v.session = { ...film, playing: false, position: 1800000 }; return json(v); }
    // lostquiet: nothing of the start is said until an `again` has been answered.
    if (kind === 'lostquiet' && !st.told) { v.app = 'com.google.android.tvlauncher'; return json(v); }
    // Already playing: the clock runs on from 30:00, as a real one does, rather than one spot repeated with a fresh time.
    // The Mac names the file it started; another stream thrown at it (`switch`) is played in its place, the old one on until then.
    if (kind === 'already') { tvFlickStart.alreadyAt = tvFlickStart.alreadyAt || now; v.app = 'com.stremio.one'; v.session = { ...film, playing: true, position: 1800000 + (now - tvFlickStart.alreadyAt), streamFile: st.result === 'ok' ? 'switched' : 'Sample.File.1080p.WEB', streamOf: 'tt7654320' }; if (st.sent && !st.result) v.starting = { imdb: 'tt7654320', token: st.token, phase: st.phase || 'awake', since: st.sent }; if (st.result && now - st.endedAt < 30000) v.lastStart = { result: st.result, token: st.token, at: st.endedAt }; return json(v); }
    // Back from his pocket: the film he had put on, stopped or paused at the TV.
    if (st.left) { v.app = st.left === 'paused' ? 'com.stremio.one' : 'com.google.android.tvlauncher'; if (st.left === 'paused') v.session = { ...film, playing: false, position: 1500000 }; if (st.result && now - st.endedAt < 30000) v.lastStart = { result: st.result, token: st.token, at: st.endedAt }; return json(v); }
    // Restarted in the middle: it knows nothing of the start, and the link that had gone out plays all the same.
    if (kind === 'restart' && st.forgot) { v.app = 'com.stremio.one'; if (now - st.sent > 12000) v.session = { ...film, playing: true, position: now - st.sent - 12000 }; return json(v); }
    const t = st.sent ? now - st.sent : -1;
    const playAt = st.playAt || (kind === 'slow' ? 9000 : 3200);
    // other: another film on the TV, playing on until the thrown one's player comes; the Mac's status still carries how the
    // last start ended, under the token (s0) this throw sends too, as the bridge's does for 30 s after a start; and the
    // TV's own name for the thrown film comes 1.2 s after the Mac has said it plays (Stremio's title follows its player).
    if (kind === 'other' && (t < 0 || t < playAt + 1200)) {
      v.app = 'com.stremio.one';
      v.lastStart = { result: 'ok', token: 's0', at: (st.sent || now) - 5000 };
      if (t < playAt) { if (t < 2000) v.session = { ...film, description: ['Night Harbour'], playing: true, position: 2400000 + (t < 0 ? now % 600000 : t) }; if (t >= 0) v.starting = { imdb: 'tt7654320', token: st.token, phase: st.phase || 'awake', since: st.sent }; }
      else { v.session = { ...film, description: [], playing: true, position: t - playAt }; delete v.session.art; if (st.result === 'ok') v.lastStart = { result: 'ok', token: st.token, at: st.endedAt }; }
      return json(v);
    }
    if (t < 0 || (st.result && st.result !== 'ok')) v.app = 'com.google.android.tvlauncher';
    // A failing start (ffail) never reads as playing on its own clock: it ends in its error (12-15, gate A on bee4e25:
    // the status said playing at 3.2 s, before the 4 s failure, and the phone confirmed a start that failed).
    else if (st.result === 'ok' || (t >= playAt && kind !== 'fail' && kind !== 'covered' && kind !== 'unreach' && kind !== 'tvdown')) {
      // What plays is what was thrown (round 33): the film by default, else the title the throw's receipt named, with its
      // season and episode when it was an episode. Until now every start read as "Heat", so an episode thrown from a
      // shelf was never named by the TV and its landing came by the late way out (r32 shelf-throw: "names it (late)").
      const ep = /:(\d+):(\d+)$/.exec(st.video || '');
      const named = st.title && st.title !== 'Heat' ? { description: [st.title], ...(ep ? { show: st.title, season: +ep[1], episode: +ep[2] } : {}) } : {};
      v.app = 'com.stremio.one'; v.session = { ...film, ...named, playing: true, position: Math.round((st.resume || 0) * film.duration) + Math.max(0, t - playAt) };
    }
    // pick: the older bridge's status knows nothing of the start while its pick is looked up (4 s here).
    else if (kind === 'pick' && t < 4000) v.app = 'com.google.android.tvlauncher';
    else { v.app = t >= 2000 + (st.playAt ? st.playAt - 3200 : 0) ? 'com.stremio.one' : 'com.google.android.tvlauncher'; v.starting = { imdb: 'tt7654320', token: st.token, phase: st.phase || 'awake', since: st.sent }; }
    if (st.result && now - st.endedAt < 30000) v.lastStart = { result: st.result, token: st.token, at: st.endedAt };
    return json(v);
  }
  // freal: the list as the bridge really hands it over (describeStream in tv.js): a dozen rows from several addons, long
  // release names cut at 110 characters, Dolby Vision and HDR10+, dubbed and multi-audio files, a 61 GB remux, rows not
  // ready yet, and a service row that opens its own app. Made-up release groups; the film's name is a public catalogue's.
  if ((kind === 'real' || kind === 'slowlist') && path.startsWith('/api/tv/streams')) {
    const rows = [
      ['Torrentio', '1080p', '', 'Heat.1995.REMASTERED.1080p.BluRay.x264.DTS-HD.MA.5.1-SAMPLEGRP', 14.2, true, false, ''],
      ['Torrentio', '4K', 'Dolby Vision', 'Heat 1995 2160p UHD BluRay DoVi HDR10 HEVC TrueHD 7.1 Atmos-SAMPLEGRP', 61.4, true, false, ''],
      ['Torrentio', '1080p', '', 'Heat (1995) Directors Definitive Edition 1080p BluRay 10bit HEVC 6CH x265 SampleRelease', 4.1, true, false, ''],
      ['MediaFusion', '1080p', 'HDR10+', 'Heat.1995.1080p.AMZN.WEB-DL.DDP5.1.HDR10Plus.H.265-SAMPLE', 7.8, false, false, ''],
      ['Torrentio', '720p', '', 'Heat.1995.720p.BrRip.x264.YIFY-ish.SampleCut.Extended.Version.With.A.Very.Long.Name.That.Goes.On.And.On', 1.3, true, false, ''],
      ['Torrentio', '1080p', '', 'Heat.1995.MULTi.1080p.BluRay.x264-SAMPLEFR', 9.6, true, true, 'Multi-audio'],
      ['Comet', '4K', 'HDR', 'Heat.1995.2160p.4K.WEB.x265.10bit.AAC5.1-[SAMPLE]', 11.2, false, false, ''],
      ['Torrentio', '480p', '', 'Heat 1995 480p DVDRip XviD AC3 Sample', 0.7, false, false, ''],
      ['Torrentio', '1080p', '', 'Heat.1995.iTALiAN.ENGLiSH.1080p.BluRay.x264-SAMPLEiT', 10.9, false, true, ''],
    ].map(([addon, quality, hdr, file, gb, instant, dubbed, lang], n) => ({ token: 'r' + n, addon, dubbed, name: [quality, hdr].filter(Boolean).join(' '), description: file.slice(0, 110), quality, hdr, gb, instant, service: false, lang }));
    rows.push({ token: 'rsvc', addon: 'WatchHub', dubbed: false, name: 'Netflix', description: 'Watch on Netflix (subscription)', quality: '', hdr: '', gb: 0, instant: false, service: true, lang: '' });
    // slowlist: the same list, two seconds coming (his addons on a slow night), so the page's waiting rows are filmed.
    if (kind === 'slowlist') { setTimeout(() => json({ streams: rows }), 2000); return true; }
    return json({ streams: rows });
  }
  // Watch's first card is the film itself here (elsewhere a video leads the row), so the shelf films throw what is on.
  if (path === '/api/tv/stremio' && !/[?&]q=/.test(q.url)) { const v = JSON.parse(tvStremio); v.rows[0].items = v.rows[0].items.filter(i => /^tt/.test(i.id)); return json(v); }
  if (q.method === 'POST' && path === '/api/tv/prepare') return read(b => { log('prepare', b); setTimeout(() => json({ ok: true, awake: true, fresh: !!b.token }), 300); });
  if (q.method === 'POST' && path === '/api/tv/key') return read(b => { log('key', b); json({ ok: true }); });
  if (q.method === 'POST' && /^\/api\/tv\/flick-(lift|cancel)$/.test(path)) return read(b => { log(path.slice(8), b); json({ ok: true }); });
  // The app's hand-off timing (frame hitches from release to landing), so the build's log has a line to read.
  // Volume: only ever the "setting" (the box's own HDMI volume), never a CEC volume key.
  if (q.method === 'POST' && path === '/api/tv/setting') return read(b => { log('setting', b); json({ ok: true }); });
  if (q.method === 'POST' && path === '/api/tv/timing') return read(b => { log('timing', b); json({ ok: true }); });
  if (q.method === 'POST' && /^\/api\/tv\/(flick|open|stremio-open|film|send|mint-open|music|stop-playing)$/.test(path)) return read(b => {
    log(path.slice(8), b);
    if (path.endsWith('stop-playing')) {
      // The start ends here: no step of it comes after, whoever is listening hears Stopped, and the status stays on
      // the home screen (gate B on r32, M4: the slow scene played on after the call-off).
      const fl = tvFlickStart.flight;
      if (fl && !fl.ended) { fl.timers.forEach(clearTimeout); fl.ended = true; fl.answer = { error: 'Stopped' }; for (const o of fl.outs) { try { o.write(JSON.stringify(fl.answer) + '\n'); o.end(); } catch {} } fl.outs.clear(); log('start-stopped', {}); }
      st.result = 'stopped'; st.endedAt = Date.now();
    }
    json({ ok: true });
  });
  if (q.method === 'POST' && path === '/api/tv/play-stream') return read(b => {
    log('play-stream', b);
    const head = () => { if (!s.headersSent) s.writeHead(200, { 'content-type': 'application/x-ndjson', 'cache-control': 'no-store' }); };
    const ndjson = /ndjson/.test(q.headers.accept || '');
    if (b.receipt && b.receipt.id) st.seen = [...(st.seen || []), String(b.receipt.id)];
    // unreach: never answered and never begun, and from here on nothing else is answered either.
    if (kind === 'unreach') { st.deafUntil = Infinity; return; }
    // `again`, as the bridge has it: the same send joins the start in flight (hearing the step it is on, then the rest),
    // or hears the ended one's answer once more; nothing starts twice. With neither, it starts here as itself.
    const fl0 = tvFlickStart.flight;
    if (b.again && ndjson && fl0 && !fl0.ended) {
      log('again-joined', { phase: st.phase });
      head(); if (says) s.write(JSON.stringify({ phase: 'got', at: 0 }) + '\n');
      // The older bridge says nothing to a joiner while the start is still at its first step.
      if (st.phase && st.phase !== 'start') s.write(JSON.stringify({ phase: st.phase, at: 0 }) + '\n');
      fl0.joined = true; fl0.outs.add(s);
      return;
    }
    if (b.again && ndjson && fl0 && fl0.ended && fl0.answer && Date.now() - st.endedAt < 120000) {
      log('again-answered', fl0.answer);
      st.told = true;
      head(); if (says) s.write(JSON.stringify({ phase: 'got', at: 0 }) + '\n');
      if (fl0.answer.ok) s.write(JSON.stringify({ phase: 'playing', at: 0 }) + '\n');
      s.end(JSON.stringify({ ...fl0.answer, again: true, ago: Date.now() - st.endedAt }) + '\n');
      return;
    }
    // restart: a Mac that knows nothing, told it has had this throw, starts nothing (bridge patch r35); untold, it starts.
    if (kind === 'restart' && st.forgot && b.again && b.heard === true) { log('over', {}); head(); s.write(JSON.stringify({ phase: 'got', at: 0 }) + '\n'); s.end(JSON.stringify({ error: 'Stopped', over: true }) + '\n'); return; }
    log('start', { title: (b.receipt && b.receipt.title) || '', again: !!b.again });
    const begun = Date.now(), tokens = [b.token, ...(Array.isArray(b.fallbacks) ? b.fallbacks : [])].filter(x => typeof x === 'string').slice(0, 3);
    // lost, lostquiet: taken, and then the Mac is not heard from at all for 9 s; this send's own answer never comes.
    // lostlong: silent for 16 s, so "Try again" stands long enough for a finger, and is the only thing that helps.
    const lost = kind === 'lost' || kind === 'lostquiet' || kind === 'lostlong';
    if (lost) st.deafUntil = begun + (kind === 'lostlong' ? 16000 : 9000);
    if (/^away/.test(kind)) setTimeout(() => { const fl = tvFlickStart.flight; if (fl) fl.outs.delete(s); (st.held = st.held || []).push(s); st.deafUntil = Infinity; }, 1500);
    if (kind === 'restart') setTimeout(() => { const fl = tvFlickStart.flight; if (fl) { fl.timers.forEach(clearTimeout); fl.outs.clear(); } tvFlickStart.flight = null; st.forgot = true; note('restarted', {}); try { s.destroy(); } catch {} }, 1800);
    const old = kind === 'nogot' || kind === 'pick';
    st.playAt = kind === 'lost' ? 16000 : kind === 'lostlong' ? 21000 : kind === 'lostquiet' ? 9000 : old ? 9200 : 0;
    Object.assign(st, { sent: begun, token: tokens[0] || '', result: '', endedAt: 0, phase: old ? 'start' : 'awake', resume: typeof b.resume === 'number' ? b.resume : 0 , title: (b.receipt && b.receipt.title) || '', video: typeof b.video === 'string' ? b.video : '' });
    const steps = [];
    if (kind === 'tvdown') {
      // The Mac is there and the TV is not (the bridge's own 502 line): its reason, 1.5 s in.
      steps.push([1500, { error: 'The TV isn’t answering on the network', reason: 'tv-offline' }]);
    } else if (kind === 'covered') {
      steps.push([0, { phase: 'awake' }], [120, { phase: 'sent' }], [2000, { phase: 'player' }], [3400, { phase: 'covered' }], [3600, { phase: 'sent' }],
        [6000, { error: 'Stopped', covered: 'com.android.vending', token: tokens[0] || '' }]);
    } else if (kind === 'fail') {
      // Each stream tried in turn, the next one after a failed start, then given up.
      tokens.forEach((tok, n) => {
        const base = n * 2000;
        if (n) steps.push([base, { phase: 'retry', n }]);
        if (!n) steps.push([0, { phase: 'awake' }]);
        steps.push([base + 120, { phase: 'sent' }]);
      });
      // As the bridge says it (tv.js answer.tried): every stream it tried under this send.
      steps.push([tokens.length * 2000, { error: 'That stream didn’t start on the TV', failed: 'start', token: tokens[tokens.length - 1] || '', tried: tokens }]);
    } else if (kind === 'bridgeon' || kind === 'pausedfront' || kind === 'already' && !b.switch) {
      // The bridge found it already on the TV (the phone hadn't known): every step at once and a plain yes, nothing sent.
      steps.push([0, { phase: 'awake' }], [60, { phase: 'player' }], [120, { phase: 'playing' }], [180, { ok: true, alreadyOn: true, token: tokens[0] || '' }]);
    } else {
      // nogot, pick: the first step is 6 s in (the older bridge's look at the box, or its pick's lookup, on a slow night).
      const playAt = st.playAt || (kind === 'slow' ? 9000 : 3200), d = old ? 6000 : playAt > 9000 ? playAt - 9000 : 0;
      // Joined: a second identical send rides along with the start already under way, and hears the same yes.
      steps.push([old ? d : 0, { phase: 'awake' }], [120 + d, { phase: 'sent' }], [2000 + d, { phase: 'player' }], [playAt, { phase: 'playing' }], [playAt + 200, { ok: true, token: tokens[0] || (b.pick ? 's0' : ''), ...(b.pick ? { description: 'Picked by the Mac (1080p)' } : {}), ...(kind === 'joined' ? { joined: true } : {}) }]);
    }
    // Not answering: not a byte for 2 s, then the start as usual.
    const delay = kind === 'offline' ? 2000 : 0;
    const finish = v => { if (v.ok) { st.result = 'ok'; } else if (v.error) { st.result = v.error; } if (v.ok || v.error) st.endedAt = Date.now(); if (v.phase) st.phase = v.phase; if (v.phase === 'playing') note('plays', { at: Date.now() }); if (v.ok || v.error) note('start-ended', { at: Date.now(), result: v.ok ? 'ok' : v.error }); if (v.phase === 'retry') st.token = tokens[v.n] || st.token; };
    if (!ndjson) {
      const last = steps[steps.length - 1];
      return setTimeout(() => { steps.forEach(([, v]) => finish(v)); json(last[1]); }, delay + last[0]);
    }
    // The start, on its own clock: whoever is listening (this send, unless its answer is lost; and any that join) hears
    // each step, and stop-playing ends it.
    const fl = tvFlickStart.flight = { ended: false, begun: false, answer: null, timers: [], outs: new Set(lost ? [] : [s]) };
    // The patched bridge's first word, in one trip's time.
    if (says && !lost) { head(); s.write(JSON.stringify({ phase: 'got', at: 0 }) + '\n'); }
    for (const [at, v] of steps) fl.timers.push(setTimeout(() => {
      if (fl.ended) return;
      finish(v); fl.begun = true;
      for (const o of fl.outs) { try { if (o === s) head(); o.write(JSON.stringify({ ...v, ...(fl.joined && v.ok ? { joined: true } : {}), at: Date.now() - begun }) + '\n'); if (v.ok || v.error) o.end(); } catch {} }
      if (v.ok || v.error) { fl.ended = true; fl.answer = v; fl.outs.clear(); }
    }, at + delay));
  });
  return false;
}

// The /real scene. Made-up titles and pictures only: the repo is public, so nothing from his own watching.
function tvReal(q, s, path, query, json) {
  const fs = require('fs'), now = Date.now();
  // CI starts each flow from the top: the episode at 0:00, no length yet, and an empty send log.
  if (path === '/reset') { tvReal.state = null; tvReal.hold = false; try { fs.unlinkSync('/tmp/tv-real-sends.log'); } catch {} return json({ ok: true }); }
  // The TV, once gone at 30 s, stays gone until /release, so the build's shot of it gone never misses (r33, r34: the phone
  // showed it gone at 37-43 s one run and 42-46 s the next, and both shots landed outside).
  if (path === '/hold-offline') { tvReal.hold = true; return json({ ok: true }); }
  if (path === '/release') { tvReal.hold = false; if (tvReal.state) tvReal.state.back = Date.now(); return json({ ok: true }); }
  // A fresh launch (nothing asked for 15 s) starts the episode again from 0:00.
  const r = tvReal.state && now - tvReal.state.last < 15000 ? tvReal.state
    : (tvReal.state = { start: now, asks: 0, playing: true, pos: 0, posAt: now, seeked: false, flips: [] });
  r.last = now;
  const t = (now - r.start) / 1000;
  const REAL_MS = 1315000, CATALOGUE_MS = 1560000;
  const here = () => r.playing ? r.pos + (now - r.posAt) : r.pos;
  // Each key reaches the status a little after it was pressed, as on the box.
  r.flips = r.flips.filter(f => { if (now < f.at) return true; r.pos = here(); r.posAt = now; r.playing = f.playing; return false; });
  const log = (what, body) => fs.appendFileSync('/tmp/tv-real-sends.log', JSON.stringify({ t: Math.round(t * 10) / 10, what, body }) + '\n');
  const late = (ms, f) => { setTimeout(f, ms); return true; };
  const read = f => { let b = ''; q.on('data', c => b += c); q.on('end', () => { let v = {}; try { v = JSON.parse(b || '{}'); } catch {} f(v); }); return true; };
  const NAME = tvReal.long ? 'The Remarkably Long Saga of the Upper Valley Family' : 'Sample Show';
  const ABOUT = tvReal.long
    ? 'A made-up comedy about a made-up family who run the last hardware shop in a valley that keeps flooding. Each season follows one winter: the river rises, the shop moves its stock upstairs, and someone in the family falls for someone they should not. Nobody in it is real, and none of it happened, but it goes on long enough to need a More.'
    : 'A made-up comedy about a made-up family.';
  const show = { title: NAME, subtitle: 'S2 E3', art: posterFor(NAME), id: 'tt1234567', kind: 'series', progress: 0.1, about: ABOUT };
  const home = { rows: [
    { title: 'Continue watching', items: [show, { title: 'A Long Film', subtitle: '88 min left', art: posterFor('A Long Film'), id: 'tt7654321', kind: 'movie', progress: 0.3, about: 'A made-up film.' }] },
    { title: 'Popular movies', items: ['Heat', 'Night Harbour'].map((title, n) => ({ title, subtitle: '1995 · ★ 8.3', art: posterFor(title), id: 'tt76543' + n, kind: 'movie', about: 'A made-up film.' })) },
    { title: 'Popular series', items: [NAME, 'Quiet Valley', 'Paper Town'].map((title, n) => ({ title, subtitle: '2004 · ★ 8.7', art: posterFor(title), id: n ? 'tt12345' + n : 'tt1234567', kind: 'series', about: 'A made-up series.' })) },
    { title: 'New and notable', items: [{ title: 'Late Train', subtitle: '2025', art: posterFor('Late Train'), id: 'tt7654399', kind: 'movie', about: 'A made-up film.' }] },
  ] };
  if (path === '/api/tv/status') {
    r.asks++;
    const v = JSON.parse(tvStatus);
    if (t >= 30 && (t < 35 || tvReal.hold) && !r.back) { v.online = false; delete v.music; return late(400, () => json(v)); }
    v.app = 'com.stremio.one';
    // Mint's session stays listed, paused, after a film has started over it.
    v.music = { title: 'A Paused Song', artist: 'Some Band', album: 'Some Album', art: artFor('A Paused Song'), playing: false, position: 61000, duration: 214000, sampledAt: now - 600000 };
    // The episode a throw has put on, from when it plays (r35), else the third.
    const [se, ep] = r.thrown || [2, 3], two = n => String(n).padStart(2, '0');
    const session = { pkg: 'com.stremio.one', playing: r.playing, description: [NAME + ` - S${two(se)}E${two(ep)} - ` + (ep === 3 ? 'The Third One' : 'Episode ' + ep)], position: Math.max(0, Math.round(here())), sampledAt: now, canSeek: true, art: posterFor(NAME), show: NAME, season: se, episode: ep, episodeTitle: ep === 3 ? 'The Third One' : 'Episode ' + ep };
    if (r.seeked || tvReal.known) session.duration = REAL_MS; else if (t >= 20) session.duration = CATALOGUE_MS;
    v.session = session;
    return late(r.asks % 7 === 0 ? 2000 : 300 + Math.round(Math.random() * 600), () => json(v));
  }
  // The series lookup takes a few seconds, as the real catalogue can, so ⏭ pressed before it's in shows its light (r21).
  if (path === '/api/tv/stremio-meta') {
    const eps = [1, 2, 3, 4].flatMap(n => [1, 2, 3].map(season => ({ id: 'tt1234567:' + season + ':' + n, season, episode: n, name: n % 2 ? 'Episode ' + n : 'Episode ' + n + ': The One Where Everybody Finally Comes Home for the Long Weekend', thumb: stillFor(season * 100 + n), runtime: 21 + (n % 3), overview: 'A made-up afternoon goes sideways when the family visits.' })));
    return late(3000, () => json({ about: ABOUT, episodes: eps }));
  }
  if (path === '/api/tv/stremio' || (path === '/api/tv/discover' && !query.get('genre'))) {
    const term = (query.get('q') || '').toLowerCase();
    if (!term) return late(700, () => json(home));
    const all = home.rows.flatMap(x => x.items), seen = new Set();
    // The catalogue's own search (discover) answers one kind, and quickly; Stremio's answers both, slowly.
    const kind = path === '/api/tv/discover' ? (query.get('type') === 'series' ? 'series' : 'movie') : null;
    const hits = all.filter(i => i.title.toLowerCase().includes(term) && (!kind || (i.kind === 'series') === (kind === 'series')) && !seen.has(i.id) && seen.add(i.id));
    return late(kind ? 150 : 900, () => json({ rows: hits.length ? [{ title: 'Results', items: hits }] : [] }));
  }
  if (q.method === 'POST' && path === '/api/tv/timing') return read(b => { log('timing', b); json({ ok: true }); });
  if (q.method === 'POST' && path === '/api/tv/key') return read(b => {
    log('key', b);
    const k = String(b.key || '');
    // "play" is the box's play/pause key: it turns whatever is on.
    // "resume" is MEDIA_PLAY: it only ever plays.
    if (/^(play|pause|playpause|play_pause|media_play_pause|resume)$/.test(k)) r.flips.push({ at: Date.now() + 2200, playing: k === 'pause' ? false : k === 'resume' ? true : !(r.flips.length ? r.flips[r.flips.length - 1].playing : r.playing) });
    json({ ok: true, r: 'sent' });
  });
  if (q.method === 'POST' && /^\/api\/tv\/player-seek(-to)?$/.test(path)) return read(b => {
    log(path.slice(8), b);
    late(1500, () => {
      r.pos = path.endsWith('-to') ? Math.max(0, +b.ms || 0) : Math.max(0, here() + (+b.steps || 0) * 10000); r.posAt = Date.now(); r.seeked = true;
      if (path.endsWith('-to') && b.play) r.playing = true;
      json({ ok: true, position: r.pos, duration: REAL_MS });
    });
  });
  if (q.method === 'POST' && /^\/api\/tv\/(play-stream|flick|open|prepare|stremio-open|film|send|mint-open|music|stop-playing)$/.test(path)) return read(b => {
    log(path.slice(8), b);
    if (path === '/api/tv/prepare') return late(1200, () => json({ ok: true, awake: true, fresh: !!b.token }));
    if (path !== '/api/tv/play-stream') return late(800, () => json({ ok: true }));
    // As the real box: the episode playing is stopped and the stream starts over from 0:00 about 12 s later.
    const steps = [[800, { phase: 'awake' }], [1400, { phase: 'opening' }], [7100, { phase: 'player' }], [12000, { phase: 'playing' }], [12400, { ok: true }]];
    r.playing = false; r.pos = 0; r.posAt = Date.now(); r.seeked = false;
    const put = /:(\d+):(\d+)$/.exec(String(b.video || ''));
    setTimeout(() => { r.playing = true; r.pos = 0; r.posAt = Date.now(); if (put) r.thrown = [+put[1], +put[2]]; }, 11900);
    if (!/ndjson/.test(q.headers.accept || '')) return late(12400, () => json({ ok: true }));
    s.writeHead(200, { 'content-type': 'application/x-ndjson', 'cache-control': 'no-store' });
    steps.forEach(([at, v]) => setTimeout(() => { s.write(JSON.stringify(v) + '\n'); if (v.ok) s.end(); }, at));
  });
  return false;
}

// A stand-in for the Mac's Screen Sharing behind the dashboard's bridge, for the Mac Pro app's measuring shots of the
// remote screen: the bridge's handshake, then a page of lyrics that scrolls a little every 16 ms, sent as raw pixels.
// Every answer is held back 45 ms, about a trip over Tailscale, so asking for one picture at a time shows what it costs.
// It logs how many pictures a second it sends.
// A stand-in for the Mac's Screen Sharing. The app's pixel format is honoured (32-bit BGRX or 16-bit 5-6-5). With
// `slow`, it behaves as the real Mac does over his link (2026-11-07): the whole screen as one ZRLE rectangle, a busy
// wallpaper so it's about as big as the Mac's, and everything sent at 358 KB/s, the speed his sessions showed.
// With `sleepy`, the first whole-screen request gets a 2 x 2 rectangle, as from a Mac whose display was asleep.
// With `video` and a phone that asks ?video=1, it answers as the bridge does with its video helper running: {"video":true}
// before the Mac's first words, then a stream the real helper made (mac-dash's screen-video.test.js against its own
// stand-in Mac at 350 KB/s and 45 ms: a page scrolling, a rest, a window dragged, a rest), sent at the times it was
// sent there and played again from its key picture for as long as the film runs (ci/screen-video.rfb and .json).
function videoReplay() {
  if (videoReplay.msgs !== undefined) return videoReplay.msgs;
  videoReplay.msgs = null;
  try {
    const fs = require('fs'), path = require('path');
    const b = fs.readFileSync(path.join(__dirname, 'screen-video.rfb')), when = new Map(JSON.parse(fs.readFileSync(path.join(__dirname, 'screen-video.json'), 'utf8')));
    const msgs = [{ at: 0, data: b.subarray(0, 24 + b.readUInt32BE(20)), init: true }];
    let o = msgs[0].data.length, last = 0;
    while (o + 16 <= b.length) {
      const enc = b.readInt32BE(o + 12), w = b.readUInt16BE(o + 8), h = b.readUInt16BE(o + 10);
      const n = enc === 0x48323634 ? 28 + b.readUInt32BE(o + 24) : enc === -239 ? 16 + w * h * 4 + ((w + 7) >> 3) * h : 16;
      if (o + n > b.length) break;
      if (enc === 0x48323634) last = when.get(b.readUInt32BE(o + 16)) ?? last;
      msgs.push({ at: last, data: b.subarray(o, o + n), key: enc === 0x48323634 && (b[o + 20] & 1) === 1 });
      o += n;
    }
    videoReplay.msgs = msgs;
    console.log(`mock screen video: ${msgs.length} messages, ${(last / 1000).toFixed(1)} s`);
  } catch (e) { console.log('mock screen video: no recording,', e.message); }
  return videoReplay.msgs;
}
function mockScreen(req, sock, slow = false, sleepy = false, video = false) {
  // When each step happens, against the film's own launch time in the log, to tell the phone's wait from the stand-in's.
  const opened = Date.now();
  const stamp = what => console.log(`mock screen ${slow ? 'slow' : sleepy || 'plain'} ${what} at ${Date.now()} (+${Date.now() - opened} ms)`);
  stamp('upgrade');
  const busy = slow || sleepy;
  let dozing = sleepy;
  const key = req.headers['sec-websocket-key'];
  if (!key || !req.url.startsWith('/novnc/ws/vnc')) return sock.destroy();
  const accept = require('crypto').createHash('sha1').update(key + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest('base64');
  sock.write(`HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ${accept}\r\nSec-WebSocket-Protocol: binary\r\n\r\n`);
  sock.setNoDelay(true);
  const W = 1280, H = 800, LAG = 45;
  const frame = data => {
    const n = data.length;
    const head = n < 126 ? Buffer.from([0x82, n]) : n < 65536 ? Buffer.from([0x82, 126, n >> 8, n & 255])
      : Buffer.concat([Buffer.from([0x82, 127, 0, 0, 0, 0]), (b => (b.writeUInt32BE(n), b))(Buffer.alloc(4))]);
    if (!sock.destroyed) { sock.write(head); sock.write(data); }
  };
  // Slow: bytes leave at 358 KB/s, in 20 ms slices, as a link that speed would deliver them.
  const RATE = 358000, outbox = [];
  const pump = slow ? setInterval(() => {
    let budget = RATE / 50;
    while (budget > 0 && outbox.length) {
      const b = outbox[0];
      if (b.length <= budget) { outbox.shift(); budget -= b.length; frame(b); }
      else { frame(b.subarray(0, budget)); outbox[0] = b.subarray(budget); budget = 0; }
    }
  }, 20) : null;
  // Sleepy: in pieces of 32 KB, as the real bridge passes on what Screen Sharing writes. One 4 MB message took the
  // app's WebSocket seconds to hand over (15 s and more in the build's simulator), and held up everything behind it.
  const pieces = data => { for (let at = 0; at < data.length; at += 32768) frame(data.subarray(at, at + 32768)); };
  const later = data => setTimeout(() => (slow ? outbox.push(data) : sleepy ? pieces(data) : frame(data)), LAG);
  // Colours as 0xRRGGBB, put in the app's pixel format when sent.
  let bpp = 32;
  const bg = 0x1c162c, bright = 0xebebf5, dim = 0x786e96, side = 0x121216;
  // Sleepy: a small part of the screen changes a few times a second, as a quiet desktop does.
  const band = sleepy ? { x: 440, y: 260, w: 400, h: 280 } : { x: 240, y: 120, w: 800, h: 560 };
  // The wallpaper of the slow stand-in: noise in 2 × 2 blocks over a gradient, which deflates about as well as a
  // real desktop does.
  const wall = (X, Y) => {
    let n = (X * 73856093) ^ (Y * 19349663); n = Math.imul(n ^ (n >>> 13), 1274126177); n ^= n >>> 16;
    const t = Y / H;
    const r = 205 + (t * 30 | 0) + (n & 15), g = 120 + (t * 40 | 0) + ((n >> 4) & 31), b = 175 + ((n >> 9) & 31);
    return (Math.min(r, 255) << 16) | (Math.min(g, 255) << 8) | Math.min(b, 255);
  };
  // Sleepy: the wallpaper is worked out once, when the first such session opens (it takes this script seconds), so the
  // whole picture is ready as fast as the real Mac's when it's asked for.
  if (sleepy && !mockScreen.wallpaper) {
    const all = new Uint32Array(W * H);
    for (let Y = 0; Y < H; Y++) for (let X = 0; X < W; X++) all[Y * W + X] = wall(X, Y);
    mockScreen.wallpaper = all;
  }
  const paint = (x0, y0, w, h, scroll) => {
    const out = new Uint32Array(w * h);
    if (sleepy && w === W && h === H) {
      // The saved wallpaper with the band's page on top.
      out.set(mockScreen.wallpaper);
      const inner = paint(band.x, band.y, band.w, band.h, scroll);
      for (let y = 0; y < band.h; y++) out.set(inner.subarray(y * band.w, (y + 1) * band.w), (band.y + y) * W + band.x);
      return out;
    }
    for (let y = 0; y < h; y++) {
      const Y = y0 + y, row = y * w;
      if (Y < band.y || Y >= band.y + band.h) {
        if (busy) for (let x = 0; x < w; x++) out[row + x] = wall(x0 + x, Y); else out.fill(side, row, row + w);
        continue;
      }
      out.fill(bg, row, row + w);
      if (busy) for (let x = 0; x < w; x++) { const X = x0 + x; if (X < band.x || X >= band.x + band.w) out[row + x] = wall(X, Y); }
      // A line every 56 px, 22 px tall and of varying length; the one in the middle bright, the rest dim.
      const v = Y - band.y + scroll, k = Math.floor(v / 56);
      if (v % 56 >= 22) continue;
      const len = 260 + ((k * 137) % 420), mid = Math.abs(Y - (band.y + band.h / 2)) < 30;
      const from = Math.max(x0, band.x + 40), to = Math.min(x0 + w, band.x + 40 + len);
      if (to > from) out.fill(mid ? bright : dim, row + (from - x0), row + (to - x0));
    }
    return out;
  };
  const wide = c => ((((c >> 19) & 31) << 11) | (((c >> 10) & 63) << 5) | ((c >> 3) & 31));
  // Raw pixels: 4 bytes BGRX, or 2 bytes 5-6-5, little-endian.
  const raw = px => {
    const out = Buffer.alloc(px.length * (bpp / 8));
    if (bpp === 32) px.forEach((c, i) => out.writeUInt32LE(c, i * 4)); else px.forEach((c, i) => out.writeUInt16LE(wide(c), i * 2));
    return out;
  };
  // ZRLE: 64-pixel tiles, solid where they're one colour, raw otherwise, in compact pixels (3 bytes, or 2), through one
  // deflate stream for the whole connection.
  const deflate = zlib.createDeflate();
  let zchain = Promise.resolve();
  const zrle = (px, w, h) => {
    // Written straight into one buffer: a Buffer per pixel took the CI runner seconds per picture.
    const size = bpp === 32 ? 3 : 2, out = Buffer.alloc(Math.ceil(w / 64) * Math.ceil(h / 64) + w * h * size);
    let at = 0;
    const put = c => {
      if (size === 3) { out[at++] = c & 255; out[at++] = (c >> 8) & 255; out[at++] = (c >> 16) & 255; }
      else { const v = wide(c); out[at++] = v & 255; out[at++] = v >> 8; }
    };
    for (let ty = 0; ty < h; ty += 64) for (let tx = 0; tx < w; tx += 64) {
      const tw = Math.min(64, w - tx), th = Math.min(64, h - ty), first = px[ty * w + tx];
      let solid = true;
      for (let y = 0; y < th && solid; y++) for (let x = 0; x < tw; x++) if (px[(ty + y) * w + tx + x] !== first) { solid = false; break; }
      if (solid) { out[at++] = 1; put(first); continue; }
      out[at++] = 0;
      for (let y = 0; y < th; y++) for (let x = 0; x < tw; x++) put(px[(ty + y) * w + tx + x]);
    }
    const input = out.subarray(0, at);
    return new Promise(res => {
      const got = []; const take = d => got.push(d);
      deflate.on('data', take);
      deflate.write(input);
      deflate.flush(zlib.constants.Z_SYNC_FLUSH, () => { deflate.off('data', take); res(Buffer.concat(got)); });
    });
  };
  const update = (x, y, w, h, scroll) => {
    const head = Buffer.alloc(16);
    head.writeUInt16BE(1, 2);
    head.writeUInt16BE(x, 4); head.writeUInt16BE(y, 6); head.writeUInt16BE(w, 8); head.writeUInt16BE(h, 10);
    const px = paint(x, y, w, h, scroll);
    if (!slow) { head.writeInt32BE(0, 12); later(Buffer.concat([head, raw(px)])); return; }
    head.writeInt32BE(16, 12);
    zchain = zchain.then(() => zrle(px, w, h)).then(z => {
      const len = Buffer.alloc(4); len.writeUInt32BE(z.length);
      later(Buffer.concat([head, len, z]));
    });
  };
  let stage = 0, pending = 0, scroll = 0, sent = -1, count = 0, buf = Buffer.alloc(0), msgs = Buffer.alloc(0);
  // Like a real server: an answer goes out when there's a request waiting and the page has moved since the last one.
  // Slow, the page holds still: a moving page there would only queue behind the first picture, as on the real link.
  const answer = () => { if (pending > 0 && sent !== scroll) { pending--; sent = scroll; count++; update(band.x, band.y, band.w, band.h, scroll); } };
  let ticks = 0;
  const tick = setInterval(() => { if (!slow && sleepy !== 'idle' && (!sleepy || ++ticks % 12 === 0)) scroll += 3; answer(); }, 16);
  const report = setInterval(() => { if (count) console.log(`mock screen: ${Math.round(count / 2)} pictures a second`); count = 0; }, 2000);
  const replay = video && /[?&]video=1/.test(req.url) ? videoReplay() : null;
  let replayTimer = null;
  const play = () => {
    // From the first key picture each time round, at the recorded times, a second's rest between rounds.
    const from = replay.findIndex(m => m.key), t0 = Date.now() - replay[from].at;
    let i = from;
    const next = () => {
      if (sock.destroyed) return;
      while (i < replay.length && replay[i].at <= Date.now() - t0) frame(replay[i++].data);
      if (i >= replay.length) { replayTimer = setTimeout(play, 1000); return; }
      replayTimer = setTimeout(next, Math.max(1, replay[i].at - (Date.now() - t0)));
    };
    next();
  };
  const stop = () => { clearInterval(tick); clearInterval(report); clearTimeout(replayTimer); if (pump) clearInterval(pump); sock.destroy(); };
  sock.on('close', stop); sock.on('error', stop);
  later(Buffer.from('RFB 003.008\n'));
  const fromApp = d => {
    msgs = Buffer.concat([msgs, d]);
    for (;;) {
      if (stage === 0) { if (msgs.length < 12) return; msgs = msgs.subarray(12); stage = 1; later(Buffer.from([1, 1])); continue; }
      if (stage === 1) { if (msgs.length < 1) return; msgs = msgs.subarray(1); stage = 2; later(Buffer.alloc(4)); continue; }
      if (stage === 2) {
        if (msgs.length < 1) return;
        msgs = msgs.subarray(1); stage = 3;
        if (replay) {
          // As from a Mac whose display was asleep: the bridge says it's waking it, and the Mac's first words come 2.5 s on.
          const waking = Buffer.from(JSON.stringify({ waking: true }));
          if (!sock.destroyed) { sock.write(Buffer.from([0x81, waking.length])); sock.write(waking); }
          setTimeout(() => {
            const said = Buffer.from(JSON.stringify({ video: true }));
            if (!sock.destroyed) { sock.write(Buffer.from([0x81, said.length])); sock.write(said); }
            frame(replay[0].data); stamp('server init (video)'); play();
          }, LAG + 2500);
          continue;
        }
        const init = Buffer.alloc(28);
        init.writeUInt16BE(W, 0); init.writeUInt16BE(H, 2);
        Buffer.from([32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0, 0, 0, 0]).copy(init, 4);
        init.writeUInt32BE(4, 20); init.write('Mock', 24);
        later(init); stamp('server init');
        continue;
      }
      if (!msgs.length) return;
      const t = msgs[0];
      const need = t === 0 ? 20 : t === 2 ? (msgs.length >= 4 ? 4 + 4 * msgs.readUInt16BE(2) : 4) : t === 3 ? 10 : t === 4 ? 8 : t === 5 ? 6
        // 250 and 251 are the app's own messages to the bridge (a smooth scroll, and its hello). Read as one byte each,
        // the hello's three zero bytes began a 20-byte message that swallowed every request after it, three bytes out
        // of step for good: the stand-in sent the first four pictures and then nothing, in every film since 2026-11-05.
        : t === 6 ? (msgs.length >= 8 ? 8 + msgs.readUInt32BE(4) : 8) : t === 250 ? 8 : t === 251 ? 4 : t === 252 ? 8 : 1;
      if (msgs.length < need) return;
      const m = msgs.subarray(0, need); msgs = msgs.subarray(need);
      if (t === 0) bpp = m[4] === 16 ? 16 : 32;
      if (t === 3 && !replay) {
        if (m[1] === 0 && dozing) { dozing = false; if (sleepy === 'idle') sent = scroll; update(0, 0, 2, 2, scroll); }
        else if (m[1] === 0) { count++; sent = scroll; stamp('whole asked'); update(0, 0, W, H, scroll); }
        else { pending++; answer(); }
      }
    }
  };
  sock.on('data', d => {
    buf = Buffer.concat([buf, d]);
    for (;;) {
      if (buf.length < 2) return;
      let n = buf[1] & 127, at = 2;
      if (n === 126) { if (buf.length < 4) return; n = buf.readUInt16BE(2); at = 4; }
      else if (n === 127) { if (buf.length < 10) return; n = Number(buf.readBigUInt64BE(2)); at = 10; }
      if (buf.length < at + 4 + n) return;
      const op = buf[0] & 15, mask = buf.subarray(at, at + 4), data = Buffer.from(buf.subarray(at + 4, at + 4 + n));
      for (let i = 0; i < n; i++) data[i] ^= mask[i & 3];
      buf = buf.subarray(at + 4 + n);
      if (op === 8) return stop();
      // A ping is answered, as the real bridge's WebSocket does. Unanswered, the app's check on coming to the front
      // (2 s, no answer) dropped every film's first connection and opened a second, which looked like a 2 to 3 s
      // sign-in on the open display (the designer's fourth review).
      if (op === 9) { if (!sock.destroyed && n < 126) { sock.write(Buffer.from([0x8a, n])); sock.write(data); } stamp('ping answered'); continue; }
      if (op === 2 || op === 0) fromApp(data);
    }
  });
}

// ---- A stand-in Mac's Music (mac-dash music.js) -----------------------------------------------------------------------
// The app is launched with -mac http://127.0.0.1:9000/mac<name>, so each film has its own Mac: /api/music/search answers
// from a list of jazz records (one with the long names a real library has) after 9 s and at most 25, as his library
// answers (measured 11-12: 8 to 12 s, capped at 25 by the Mac), play answers after about 17 s as the real one does (Music, AirPlay to the Chumby,
// then its 4 s check), now names the song for a minute after, and stop clears it. A name starting "macfail" has the play
// turned down after 6 s with the real Mac's words for the Chumby dropping the song.
const macSongs = [
  ['00000000000000A1', 'Blue in Green', 'Miles Davis', 'Kind of Blue', 337], ['00000000000000A2', 'So What', 'Miles Davis', 'Kind of Blue', 562],
  ['00000000000000A8', 'All Blues (Live at the Plugged Nickel, Chicago, December 1965) [Remastered]', 'The Miles Davis Quintet', 'The Complete Live at the Plugged Nickel 1965 (Legacy Edition)', 1103],
  ['00000000000000A3', 'Blue Train', 'John Coltrane', 'Blue Train', 643], ['00000000000000A4', 'Freddie Freeloader', 'Miles Davis', 'Kind of Blue', 589],
  ['00000000000000A5', 'Blue Monk', 'Thelonious Monk', 'Thelonious Alone in San Francisco', 248], ['00000000000000A6', 'Take Five', 'The Dave Brubeck Quartet', 'Time Out', 324],
  ['00000000000000A7', 'Blue Rondo à la Turk', 'The Dave Brubeck Quartet', 'Time Out', 404],
  ['00000000000000B0', 'Blue Bossa', 'The Standards Trio', 'Blue Standards', 180],
  ['00000000000000B1', 'Bluesette', 'The Standards Trio', 'Blue Standards', 187],
  ['00000000000000B2', 'Blue Skies', 'The Standards Trio', 'Blue Standards', 194],
  ['00000000000000B3', 'Blue Moon', 'The Standards Trio', 'Blue Standards', 201],
  ['00000000000000B4', 'Blues for Alice', 'The Standards Trio', 'Blue Standards', 208],
  ['00000000000000B5', 'Blue Seven', 'The Standards Trio', 'Blue Standards', 215],
  ['00000000000000B6', 'Blues March', 'The Standards Trio', 'Blue Standards', 222],
  ['00000000000000B7', 'Blue Light Blues', 'The Standards Trio', 'Blue Standards', 229],
  ['00000000000000B8', 'Blue Haze', 'The Standards Trio', 'Blue Standards', 236],
  ['00000000000000B9', 'Blue Room', 'The Standards Trio', 'Blue Standards', 243],
  ['00000000000000BA', 'Blue Lou', 'The Standards Trio', 'Blue Standards', 250],
  ['00000000000000BB', 'Blue and Sentimental', 'The Standards Trio', 'Blue Standards', 257],
  ['00000000000000BC', 'Blue Minor', 'The Standards Trio', 'Blue Standards', 264],
  ['00000000000000BD', 'Blue Prelude', 'The Standards Trio', 'Blue Standards', 271],
  ['00000000000000BE', 'Blue Turning Grey Over You', 'The Standards Trio', 'Blue Standards', 278],
  ['00000000000000BF', 'Blue Daniel', 'The Standards Trio', 'Blue Standards', 285],
  ['00000000000000C0', 'Blue Gardenia', 'The Standards Trio', 'Blue Standards', 292],
  ['00000000000000C1', 'Blue Champagne', 'The Standards Trio', 'Blue Standards', 299],
].map(([id, name, artist, album, secs]) => ({ id, name, artist, album, secs }));
const macNow = {};
const birdsongs = {};
const macPinsLate = {};
// Pinned articles (mac-dash chumby-pins.js): /mac<name>/api/chumby/pins. A Mac named "macpins" has five, "macnopins" none.
const macPins = () => { const now = Date.now(), m = 60000; return [['NYT', 'Why the Fed held rates, and what it says about spring', 22 * m], ['The Hill', 'House passes stopgap bill hours before the deadline', 3.5 * 60 * m], ['Wikipedia', 'Cephalopod', 26 * 60 * m], ['Politico', 'Inside the quiet fight over the farm bill and a very long headline that has to wrap', 3 * 24 * 60 * m], ['The Nation', 'The case for slow mail', 9 * 24 * 60 * m]].map(([source, title, ago], i) => ({ id: 'a1b2c3d4e' + i, t: now - ago, source, title, url: 'https://example.com/' + i })); };
// His work schedule sent to the Mac (mac-dash shifts-import.js, 12-11): /mac<name>/api/shifts/import takes the .xlsx and,
// after about the 4 s the real one takes, answers with the shifts it added. A Mac named "macshiftsfail" says he isn't on it.
function macShifts(q, s) {
  const m = q.url.match(/^\/(mac[\w-]*)\/api\/shifts\/import/);
  if (!m) return false;
  const parts = []; q.on('data', c => parts.push(c)); q.on('end', () => setTimeout(() => {
    const body = Buffer.concat(parts); s.setHeader('content-type', 'application/json');
    if (q.method !== 'POST' || q.headers['x-dash'] !== '1') { s.statusCode = 403; return s.end('{"error":"bad origin"}'); }
    if (body.length < 100 || body.slice(0, 2).toString() !== 'PK') { s.statusCode = 400; return s.end(JSON.stringify({ ok: false, say: 'That is not an .xlsx spreadsheet.' })); }
    if (m[1] === 'macshiftsfail') { s.statusCode = 422; return s.end(JSON.stringify({ ok: false, say: 'You are not on that schedule: no shifts with your name were found.' })); }
    const shifts = ['Sun 12-13 18:00 → Mon 02:00  CR Shift: Screener', 'Mon 12-14 18:00 → Tue 02:00  CR Shift: Screener', 'Wed 12-16 14:00 → Wed 22:00  CR Shift: Front Desk', 'Thu 12-17 18:00 → Fri 02:00  CR Shift: Screener', 'Sat 12-19 10:00 → Sat 18:00  CR Shift: Training'];
    s.end(JSON.stringify({ ok: true, say: `Added ${shifts.length} shifts to your Calendar.`, shifts }));
  }, 4000));
  return true;
}
const macPinsGone = {};
// Radio on the Chumby (mac-dash chumby-radio.js, 12-25): /mac<name>/api/chumby/radio. Every stand-in Mac has it. One named
// "macradio…" has four favourites and KEXP playing a song; "macradiostopped" was stopped for an alarm and says so; any
// other has no favourites and nothing playing. A play takes 2.5 s (the real one waits for the station's first sound),
// then "starting" for 3 s, as the Chumby takes to say it plays. "Static FM" never starts and says why.
const radioStations = [['r1', 'WNYC 93.9 FM', 'news, public radio', 'United States', 'AAC+', 64], ['r2', 'KEXP 90.3 FM Seattle', 'indie, eclectic', 'United States', 'MP3', 128],
  ['r3', 'SomaFM Groove Salad', 'ambient, chillout', 'United States', 'MP3', 128], ['r4', 'BBC Radio 6 Music', 'alternative', 'United Kingdom', 'AAC', 320],
  ['r5', 'KEXP: The greatest radio station in the galaxy, Seattle and the world', 'indie', 'United States', 'AAC', 162], ['r6', 'Radio Paradise Main Mix', 'eclectic, rock', 'United States', 'AAC', 320],
  ['r7', 'Static FM', 'test', 'Nowhere', 'MP3', 128], ['r8', 'Radio Swiss Jazz', 'jazz', 'Switzerland', 'MP3', 128]]
  .map(([id, name, tags, country, codec, bitrate]) => ({ id, name, url: 'https://radio.invalid/' + id, tags, country, codec, bitrate, hls: 0, logo: '' }));
const radios = {};
function macRadio(mac, what, q, s) {
  const R = radios[mac] || (radios[mac] = { favs: mac.startsWith('macradio') ? radioStations.slice(0, 4) : [], st: mac.startsWith('macradio') ? radioStations[1] : null,
    state: mac === 'macradio' ? 'playing' : 'stopped', since: 0, note: mac === 'macradiostopped' ? 'Stopped for the 7:00 AM alarm.' : '' });
  const pub = x => ({ ...x, fav: R.favs.some(f => f.id === x.id), wake: 'http://mac.invalid/c/radio/wake/' + x.id + '.mp3' });
  const now = () => {
    if (R.state === 'starting' && Date.now() - R.since > 3000) R.state = 'playing';
    const live = R.state === 'playing';
    return { state: R.state, station: R.st ? pub(R.st) : null, title: live ? 'Christmas Love' : '', artist: live ? 'Rotary Connection' : '', art: '', note: R.note, sound: live };
  };
  const json = (v, wait = 0) => setTimeout(() => { s.setHeader('content-type', 'application/json'); s.end(JSON.stringify(v)); }, wait);
  const whole = (wait, extra = {}) => json({ ok: true, ...extra, now: now(), favs: R.favs.map(pub) }, wait);
  if (q.headers['x-dash'] !== '1') { s.statusCode = 403; return s.end('{"error":"bad origin"}'); }
  if (q.method === 'GET' && what === '') return whole(0);
  if (q.method === 'GET' && what === '/search') {
    const t = (new URL(q.url, 'http://x').searchParams.get('q') || '').toLowerCase();
    return json({ ok: true, stations: radioStations.filter(x => x.name.toLowerCase().includes(t)).map(pub) }, 600);
  }
  if (q.method === 'GET') { s.statusCode = 404; return s.end('{"error":"no picture"}'); }
  const parts = []; q.on('data', c => parts.push(c)); q.on('end', () => {
    let b = {}; try { b = JSON.parse(Buffer.concat(parts).toString() || '{}'); } catch {}
    const start = st => {
      if (st.id === 'r7') return json({ ok: false, error: '“Static FM” didn’t start: the station sent nothing in 9 seconds.', now: now(), favs: R.favs.map(pub) }, 9000);
      setTimeout(() => { R.st = st; R.state = 'starting'; R.since = Date.now(); R.note = ''; whole(0); }, 2500);
    };
    if (what === '/play') { const st = b.id ? R.favs.find(x => x.id === b.id) : radioStations.find(x => x.id === (b.station || {}).id); return st ? start(st) : json({ ok: false, error: 'That station isn’t in the list any more.', now: now() }); }
    if (what === '/resume') return R.st ? start(R.st) : json({ ok: false, error: 'Nothing to play yet: pick a station.', now: now() });
    if (what === '/next' || what === '/prev') { const i = R.favs.findIndex(x => R.st && x.id === R.st.id), n = R.favs.length; return n ? start(R.favs[(i + (what === '/next' ? 1 : n - 1) + n) % n]) : json({ ok: false, error: 'Add a favourite first: Next and Previous go through your favourites.', now: now() }); }
    if (what === '/pause') { R.state = 'paused'; return whole(700); }
    if (what === '/stop') { R.state = 'stopped'; return whole(700); }
    if (what === '/seen') { R.note = ''; return whole(0); }
    if (what === '/fav') { const st = radioStations.find(x => x.id === (b.station || {}).id); if (st) { R.favs = R.favs.filter(x => x.id !== st.id); if (b.on !== false) R.favs.push(st); } return whole(300); }
    s.statusCode = 404; s.end('{"error":"no"}');
  });
}
function macMusic(q, s) {
  if (macShifts(q, s)) return true;
  const radio = q.url.match(/^\/(mac[\w-]*)\/api\/chumby\/radio(\/[a-z]+)?/);
  if (radio) { macRadio(radio[1], radio[2] || '', q, s); return true; }
  const pins = q.url.match(/^\/(mac[\w-]*)\/api\/chumby\/pins/);
  // "macpinslate" (12-14): a Mac still waking over Tailscale, its first four asks dropped, then the five pins.
  if (pins && pins[1] === 'macpinslate' && (macPinsLate.n = (macPinsLate.n || 0) + 1) <= 4) { q.socket.destroy(); return true; }
  // A pin taken off (DELETE /pins/<id>, Edit's disc on Tinker) stays off, as on the real Mac (12-15).
  if (pins && q.method === 'DELETE') { const id = q.url.split('?')[0].split('/').pop(); (macPinsGone[pins[1]] = macPinsGone[pins[1]] || new Set()).add(id); s.setHeader('content-type', 'application/json'); return s.end('{"ok":true}'), true; }
  if (pins) { s.setHeader('content-type', 'application/json'); const gone = macPinsGone[pins[1]] || new Set(); return s.end(JSON.stringify({ ok: true, pins: pins[1] === 'macnopins' ? [] : macPins().filter(p => !gone.has(p.id)) })), true; }
  const m = q.url.match(/^\/(mac[\w-]*)\/api\/music\/(\w+)/);
  if (!m) return false;
  const [, mac, op] = m, qs = new URL(q.url, 'http://x').searchParams;
  const json = (v, wait = 0) => setTimeout(() => { s.setHeader('content-type', 'application/json'); s.end(JSON.stringify(v)); }, wait);
  if (op === 'search') {
    const t = (qs.get('q') || '').toLowerCase();
    json({ ok: true, songs: macSongs.filter(x => [x.name, x.artist, x.album].some(f => f.toLowerCase().includes(t))).slice(0, 25) }, 9000);
  } else if (op === 'now') {
    const n = macNow[mac], on = n && Date.now() - n.at < 60000;
    json(on ? { ok: true, state: 'playing', onChumby: true, playing: true, song: { name: n.song.name, artist: n.song.artist, album: n.song.album } } : { ok: true, state: 'stopped', onChumby: false, playing: false });
  } else if (op === 'play' && q.method === 'POST') {
    const song = macSongs.find(x => x.id === qs.get('id'));
    if (!song) json({ ok: false, error: 'That song is no longer in the Mac’s library.' }, 1500);
    else if (mac.startsWith('macfail')) json({ ok: false, error: 'The Chumby didn’t take the song. Try again in a moment.' }, 6000);
    else setTimeout(() => { macNow[mac] = { song, at: Date.now() }; json({ ok: true }); }, 17000);
  } else if (op === 'stop' && q.method === 'POST') {
    delete macNow[mac]; json({ ok: true }, 800);
  } else { s.statusCode = 404; s.end(); }
  return true;
}
// For the films and stills of Status's frames (status-1223). The Mac keeps 120 samples of each history, two minutes; the
// stand-in's own had 4 to 7, so its charts slid 20 times as fast as the real ones and cost the display a fifth of what
// they do. These three Macs keep 120. 9121: every figure changes each second. 9123: nothing ever changes. 9124: twelve
// readings, a second apart, then still, so what's left on screen when figures have rolled and charts have slid can be laid
// beside another build's. Each run of 9124 begins with the first ask after 12 s of none.
const longMac = n => {
  const m = JSON.parse(macStatus), line = (a, b, p) => Array.from({ length: 120 }, (_, i) => Math.round(a + b * Math.abs(Math.sin((n + i) * p)) * (0.5 + (((n + i) * 7) % 10) / 20)));
  m.hist = { cpu: line(8, 40, 0.7), mem: line(40, 6, 0.05), rx: line(20000, 180000, 0.9), tx: line(4000, 12000, 1.3), gpu: line(2, 20, 0.3) };
  m.cpu.total = m.hist.cpu[119]; m.load = [0.8 + (n % 9) / 4, 1.1, 0.9]; m.mem.used = m.mem.total * m.hist.mem[119] / 100;
  m.net.rxRate = m.hist.rx[119]; m.net.txRate = m.hist.tx[119];
  if (m.gpu) { m.gpu.gpus[0].busy = m.hist.gpu[119]; m.gpu.total = Math.max(m.hist.gpu[119], m.gpu.gpus[1].busy); }
  m.temps.forEach((t, i) => { t.c = Math.round(t.c + ((n * (i + 3)) % 7) - 3); });
  m.procs.forEach((p, i) => { p.cpu = Math.max(0, p.cpu + ((n * (i + 2)) % 5) - 2); });
  return m;
};
const longStatus = at => () => JSON.stringify(longMac(at()));
const longLive = at => () => { const m = longMac(at()); return JSON.stringify({ uptime: m.uptime, load: m.load, cpu: m.cpu, mem: m.mem, net: m.net, hist: m.hist, temps: m.temps, displayOn: m.displayOn }); };
const longPort = (port, at) => http.createServer((q, s) => macRoutes(q, s, longStatus(at), longLive(at))).listen(port, '127.0.0.1').on('upgrade', (q, k) => mockScreen(q, k));
longPort(9121, () => Math.floor(Date.now() / 1000));
longPort(9123, () => 40);
const twelve = { began: 0, asked: 0 };
longPort(9124, () => { const now = Date.now(); if (now - twelve.asked > 12000) twelve.began = now; twelve.asked = now; return 40 + Math.min(12, Math.floor((now - twelve.began) / 1000)); });
