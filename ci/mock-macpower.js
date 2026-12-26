// The bridge's power feeds (/api/mac/links, fans, temps, updates, storage, startup), as a stand-in Mac for the build's
// shots. Made-up names and addresses only (the repository is public). Returns true when it answered.
const now = () => Date.now();
const link = (id, name, state, detail, extra = {}) => ({ id, name, state, detail, checkedAt: now(), can: [], ...extra });
let restartAt = 0;
const notifsAll = [
  { id: '6733E63E-DEC7-4FA2-A7A4-5E53F1869DF7', app: 'Calendar', title: 'Shift', subtitle: '', body: 'Today at 4:30 PM', stack: false, kind: 'alert', closable: true },
  { id: 'A1B2C3D4-0000-1111-2222-333344445555', app: 'System Settings', title: 'App Background Activity', subtitle: '', body: '“Example Console” can run in the background. You can manage this in Login Items & Extensions.', stack: true, kind: 'alert', closable: true },
  { id: 'n3c9e1a2b4d5f', app: '', title: 'Some iCloud Data Isn’t Syncing', subtitle: '', body: 'Open iCloud settings to fix it.', stack: false, kind: 'banner', closable: true },
];
let notifsOn = notifsAll.slice(), notifsGoneAt = 0;
const feeds = {
  '/api/mac/links': () => ({ t: now(), healthAt: now(), links: [
    link('tailscale', 'Tailscale', 'up', 'Running · 4 of 6 devices online', { endpoint: '100.64.0.10 · mac-pro.example.ts.net', note: 'Never stopped from here: the phone reaches the Mac through it.' }),
    link('serve', 'Tailscale Serve', 'up', 'https → the bridge, tailnet only', { endpoint: 'https://mac-pro.example.ts.net', note: 'The bridge points it again every minute by itself.' }),
    link('funnel', 'Tailscale Funnel', 'off', 'Off, as it should be'),
    link('bridge', 'Bridge', 'up', 'Answering', { endpoint: '127.0.0.1:8787', pid: 4012, uptime: 51840, can: ['restart'], note: 'Back in a few seconds; the app reconnects by itself.' }),
    (now() - restartAt < 6000 ? link('public', 'Public link', 'starting', 'Tunnel running, no address yet', { endpoint: '', pid: 51234, uptime: Math.round((now() - restartAt) / 1000), can: ['restart'], note: 'A restart gives the public link a new address.' })
      : link('public', 'Public link', 'up', 'Cloudflare tunnel up', { endpoint: restartAt ? 'https://other-words.trycloudflare.com' : 'https://example-words.trycloudflare.com', pid: restartAt ? 51234 : 841, uptime: restartAt ? Math.round((now() - restartAt) / 1000) : 188400, can: ['restart'], note: 'A restart gives the public link a new address.' })),
    link('novnc', 'Screen link (noVNC)', 'up', 'Screen Sharing answers; Screen relays through the bridge', { endpoint: '/novnc', note: 'Status only. Screen Sharing is a macOS setting.' }),
    link('letterboxd', 'Letterboxd sign-in relay', 'up', 'Running, listening on 8767', { endpoint: '100.64.0.10:8767', pid: 8486, uptime: 187900, can: ['restart'] }),
    link('tv', 'TV link (adb)', 'up', 'Connected'),
    link('chumby-remote', 'Chumby proxy', 'up', 'Running', { endpoint: 'local.chumby-remote', pid: 40432, uptime: 75500, can: ['restart'] }),
    link('chumby', 'Chumby', 'up', 'Answering'),
    link('sessions', 'Claude sessions', 'up', '6 of 6 kept running · 2 others'),
  ] }),
  '/api/mac/fans': () => ({ t: now(), stale: false, fans: [{ index: 0, name: 'Main fan', rpm: 1184, min: 790, max: 1900, target: 1180, mode: 'auto' }], control: { state: 'needs-setup', installed: false, setup: 'sudo ~/code/Tools/macpro-console/helper/install-fan-helper.sh', title: 'Fan floor helper not installed', note: 'Speeds are read only and the Mac sets them.' } }),
  '/api/mac/temps': () => {
    const named = [['CPU', 'TCXc', 54, 88, 95], ['GPU A', 'TG0D', 44, 90, 100], ['GPU B', 'TG1D', 46, 90, 100], ['Memory', 'TM0P', 49, 85, 95], ['Chipset', 'TPCD', 52, 85, 95], ['Drive', 'TH0A', 41, 65, 75], ['Power supply', 'Tp0F', 38, 80, 90], ['Intake air', 'TA0P', 24, 40, 45]].map(([name, key, c, warn, hot]) => ({ name, key, c, warn, hot }));
    const all = [['TA0P', 'Air', 'Intake air', 24], ['TA0V', 'Air', 'Ambient', 21], ['TC0P', 'CPU', 'CPU proximity', 47], ['TC0c', 'CPU', 'CPU core 1', 53], ['TC1c', 'CPU', 'CPU core 2', 51], ['TC2c', 'CPU', 'CPU core 3', 52], ['TC3c', 'CPU', 'CPU core 4', 54], ['TCXc', 'CPU', 'CPU (hottest core)', 54], ['TG0D', 'GPU A', 'GPU A die', 44], ['TG0P', 'GPU A', 'GPU A proximity', 40], ['TG1D', 'GPU B', 'GPU B die', 46], ['TG1P', 'GPU B', 'GPU B proximity', 41], ['TH0A', 'Drive', 'Drive', 41], ['TM0P', 'Memory', 'Memory proximity', 49], ['TPCD', 'Chipset', 'Chipset die', 52], ['Tp0F', 'Power supply', 'Power supply', 38], ['TI0P', 'Other', 'Other · TI0P', 33]].map(([key, group, label, c]) => ({ key, group, label, c }));
    return { t: now(), stale: false, named, all, hottest: { name: 'CPU', c: 54 }, verdict: 'Normal' };
  },
  '/api/mac/updates': () => ({ t: now(), macos: { current: '26.7.2 (25G332)', checkedAt: now() - 7200e3, checking: false, pending: [], error: null, autoInstall: false, admin: true, command: 'softwareupdate --install --all --restart', risk: 'A macOS update removes the OpenCore root patches. Updates go through the macOS tab, which patches again after.' },
    oclp: { installed: '3.0.0', latest: '3.0.0-rc.5', latestPre: true, newer: false, patchedFor: '26.7.2', patches: 'HEALTHY: macOS 26.7.2 (25G332), OCLP 3.0.0', healthy: true, admin: true, command: 'open -a OpenCore-Patcher' }, brew: null,
    apps: [{ name: 'Tailscale', installed: '1.104.4', latest: null, how: 'Updates itself' }] }),
  '/api/mac/storage': () => ({ t: now(), volumes: [{ name: 'Macintosh HD', mount: '/System/Volumes/Data', total: 250790436864, free: 37826465792, kind: 'APFS', internal: true }],
    home: [['Library', 91e9], ['code', 48e9], ['.cache', 12e9], ['Applications', 9.8e9], ['.local', 6.1e9]].map(([name, bytes]) => ({ path: '/Users/you/' + name, name, bytes })), homeAt: now() - 300e3, cleanup: [] }),
  // The macOS upgrade as steps (/api/mac/upgrade): an update waiting, short of room (the same disk as
  // /api/mac/storage's, so the tiles agree), the nightly install failed twice.
  '/api/mac/upgrade': () => ({ t: now(), current: '26.7.2 (25G332)', target: { label: 'macOS Tahoe 26.7.3', version: '26.7.3', size: null }, free: 37826465792, total: 250790436864, required: 34.53e9, want: 41e9,
    cleanups: [{ id: 'trash', name: 'Trash', why: 'Things you already threw away', bytes: 1.1e9 }, { id: 'caches', name: 'App caches', why: 'Apps rebuild these when they next run', bytes: 3.8e9 }, { id: 'old-logs', name: 'Old logs', why: 'Rotated logs and crash reports over two weeks old', bytes: 7e6 }],
    folders: [['Virtual Machines', 69e9], ['Library', 22e9], ['code', 21.5e9], ['Applications', 4.2e9], ['Downloads', 1.6e9]].map(([n, bytes]) => ({ path: '/Users/you/' + n, name: '~/' + n, bytes })),
    patcher: { installed: '3.0.0', latest: '3.0.0', newer: false, ready: true }, agent: { installed: true, status: 'Update failed: not enough disk space', attempts: 2, max: 4, blocked: false, shortRoom: true, lastTry: '2026-11-20 03:30:04' },
    download: null, patches: { forBuild: '25G332', thisBuild: '25G332', ok: true }, phase: 'room' }),
  // The TV as the bridge says it (tv.js /api/tv/status): on, an episode playing in Stremio.
  '/api/tv/status': () => ({ online: true, at: now(), screen: 'on', app: 'com.stremio.one', session: { playing: true, description: ['Severance', 'Season 2 · Episode 4'] }, music: null }),
  '/api/mac/startup': () => ({ t: now(), items: [
    ['local.mac-dash', '/usr/local/bin/node ~/code/Tools/mac-dash/server.js', 4012, 'bridge'], ['local.mac-dash-tunnel', '/bin/bash ~/code/Tools/mac-dash/keep-tunnel.sh', 841, null],
    ['local.chumby-remote', '/usr/bin/python3 -I ~/code/chumby-remote/chumby_remote.py', 40432, null], ['local.keep-awake', '/usr/bin/caffeinate -ims', 702, null], ['local.claude-sessions', '/bin/bash ~/code/Tools/keep-sessions.sh', null, 'claude'],
  ].map(([label, program, pid, prot]) => ({ label, kind: 'agent', domain: 'user', path: '~/Library/LaunchAgents/' + label + '.plist', program, loaded: true, pid, lastExit: 0, runAtLoad: true, keepAlive: pid !== null, interval: pid === null ? 120 : null, disabled: false, protected: prot, editable: true }))
    .concat([{ label: 'local.oclp-tahoe.agent', kind: 'daemon', domain: 'system', path: '/Library/LaunchDaemons/local.oclp-tahoe.agent.plist', program: '/bin/bash /Library/Application Support/oclp-tahoe/agent.sh', loaded: true, pid: null, lastExit: 0, runAtLoad: true, keepAlive: false, interval: 300, disabled: false, protected: null, editable: false, command: 'sudo launchctl bootout system/local.oclp-tahoe.agent' }]) }),
};
// The Console on the Mac as the bridge relays it (API.md "Console remote"): a command is acked after 0.7 s, and changes
// the state that GET /api/mac/console reports.
const consoleState = { running: true, frontmost: true, fullscreen: true, page: 'temps', board: null, rotate: false, rotateSecs: 45, mode: 'desk', rotating: ['machine', 'media', 'home', 'work', 'tonight'], animations: 'full', display: 'awake', glance: false, at: Date.now() };
let filmAt = 0, filmAsked = 0, cycleAt = 0, cycleAsked = 0;
const clocks = {};
let pressed9061 = { n: 0, playing: true, vol: 50, lyricsOff: false, pos: 74, posAt: 0 }, last9061 = 0;   // back to the first song after 8 s without a read (a new film)
const coverAsked = { n: 0, at: 0 }, soundNow = { level: 62, muted: false, out: '' };
// 12-11, Keep Playing on Mac: 9071 AirPlay paused in the session (a FaceTime call), the Mac takes it on a press and hands it
// back on the next; 9072 the Mac already playing it. Back to the start after 8 s without a read (a new film).
let tk9071 = { mode: 'paused', at: 0, pos: 83.4 }, last9071 = 0;   // back to the first song after 8 s without a read (a new film)
module.exports = (q, s) => {
  const u = new URL(q.url, 'http://x');
  // Music on the Mac (the Dashboard's Music section), one state per port (ci/mock-chumby.js listens on each):
  // 9061 lyrics on, a song playing; 9062 lyrics on, waiting for a song; 9063 lyrics on, the speaker didn't connect;
  // 9064 lyrics on, a long real song title, and a press the Mac takes 40 s to answer ("Asking the Mac…");
  // 9065 lyrics off, and a press the Mac refuses (its answer in the footer); 9066 below. Any other port: lyrics off.
  const mp = q.socket.localPort;
  if (mp === 9061 && u.pathname === '/api/mac/music/session') { if (Date.now() - last9061 > 8000) pressed9061 = { n: 0, playing: true, vol: 50, lyricsOff: false, pos: 74, posAt: Date.now() }; last9061 = Date.now();
    // Round 6: End Session ends it, as the Mac does: disconnecting for 1.5 s, ended with the speaker free, then nothing playing.
    const e = pressed9061.ended && Date.now() - pressed9061.ended;
    if (e && q.method === 'GET') { s.end(JSON.stringify(e < 1500 ? { on: false, phase: 'ending', ending: { why: 'asked', speaker: 'HK Invoke_C20142' } } : e < 12000 ? { on: false, phase: 'ended', ended: { why: 'asked', speaker: 'HK Invoke_C20142', speakerFree: true, ago: Math.round(e / 1000) } } : { on: false, phase: 'idle' })); return true; }
  }
  const tick9061 = () => { const t = Date.now(); if (pressed9061.playing && pressed9061.posAt) pressed9061.pos += (t - pressed9061.posAt) / 1000; pressed9061.posAt = t; };
  if (mp === 9061) tick9061();
  const lyricsOn = mp >= 9061 && mp <= 9064;
  const musicNow = {
    9061: { state: 'playing', title: 'Sample Song', artist: 'Sample Artist', session: { on: true, speaker: 'HK Invoke_C20142', speakerConnected: true } },
    9062: { state: 'stopped', session: { on: true, speaker: 'HK Invoke_C20142', speakerConnected: true } },
    9063: { state: 'stopped', session: { on: true, speaker: 'HK Invoke_C20142', speakerConnected: false, speakerSay: 'HK Invoke didn’t connect. It may be playing for another device.' } },
    9064: { state: 'playing', title: 'Everything Now (Continued) [Live at Madison Square Garden, New York, 2018] – 2024 Remaster', artist: 'Arcade Fire', session: { on: true, speaker: 'HK Invoke_C20142', speakerConnected: true } },
  }[mp] || { state: 'stopped', session: { on: false } };
  // 9066: lyrics off, its first answer 8 s late, for the cold open's "Checking…".
  // The session card (11-28), GET /api/mac/music/session: 9061 lyrics up, playing; 9062 connecting the speaker;
  // 9063 the speaker didn't connect; 9064 a long title, a press answered after 40 s; 9065 a refused press;
  // 9066 the cold open; 9067 just ended, the speaker free; 9068 AirPlayed from another device (skips there). Else none.
  // The cover as the sender gave it (12-05): the mock's art (mock-chumby.js, port 9002), a second picture for the second song.
  // The song's place moves on as a real one does (it stood still, and the card's bar stepped back each read, gate 12-05):
  // a clock per port, restarted after 8 s without a read (a new film); 9061 keeps its own across presses.
  if (u.pathname === '/api/mac/music/session' && q.method === 'GET') { const c = clocks[mp]; if (!c || Date.now() - c.last > 8000) clocks[mp] = { t0: Date.now(), last: Date.now() }; else c.last = Date.now(); }
  const ran = clocks[mp] ? (Date.now() - clocks[mp].t0) / 1000 : 0;
  const song = { title: 'Sample Song', artist: 'Sample Artist', position: +(74 + ran).toFixed(1), duration: 212, playing: true, from: 'airplay', cover: 'http://127.0.0.1:9002/art.png' };
  const on = (o) => ({ on: true, phase: 'lyrics', elapsed: 754, speaker: 'HK Invoke_C20142', speakerConnected: true, speakerState: 'connected', music: 'playing', lyrics: true, lyricsOff: false, song, volume: { level: 62, of: 'music' }, airplay: false, sender: null, endsIn: null, ...o });
  const sessionNow = {
    // 12-02: as the bridge answers now for AirPlay from his iPhone: the Console's own lyrics (phase "airplay"), the
    // phone's remote offered (play/pause and skips reach it), the Mac's volume set by the phone's.
    9061: on({ song: { ...song, title: pressed9061.n ? 'Second Song' : song.title, artist: pressed9061.n ? 'Another Artist' : song.artist, cover: pressed9061.n ? 'http://127.0.0.1:9002/poster.png' : song.cover, position: +pressed9061.pos.toFixed(1), playing: pressed9061.playing }, phase: 'airplay', music: 'airplay', lyrics: false, lyricsOff: pressed9061.lyricsOff, airplay: true, remote: true, sender: 'An iPhone', volume: { level: pressed9061.vol, of: 'mac' }, ...(pressed9061.speakerOff ? { speakerConnected: false, speakerState: 'released' } : {}) }),
    9062: on({ phase: 'connecting', elapsed: 4, speakerConnected: false, speakerState: 'connecting', music: null, lyrics: false, song: { ...song, position: 3 } }),
    9063: on({ phase: 'lyrics', speakerConnected: false, speakerState: 'off', speakerSay: 'Couldn’t reach HK Invoke_C20142: it’s off, out of range or playing for another device.' }),
    9064: on({ song: { ...song, title: 'Everything Now (Continued) [Live at Madison Square Garden, New York, 2018] – 2024 Remaster', artist: 'Arcade Fire', cover: 'http://127.0.0.1:9002/square.png' } }),   // a pale cover (12-05 gate: white type on a light sleeve)
    9065: on({ song: { ...song, playing: false }, phase: 'lyrics' }),
    9067: { on: false, phase: 'ended', ended: { why: 'the AirPlay session closed', speaker: 'HK Invoke_C20142', speakerFree: true, ago: 3 } },
    // 9091 (12-14): a cover the Mac fails twice before it has it, as it did for his AirPlay songs; the card must get it.
    9091: on({ song: { ...song, cover: '/api/mac/airplay/cover?flaky=1' } }),
    9068: on({ phase: 'airplay', music: 'airplay', lyrics: false, airplay: true, remote: false, sender: 'Living Room iPad', volume: { level: 50, of: 'mac' } }),
  }[mp] || { on: false, phase: 'idle' };
  // 9069: a whole session in about a minute, for the film: connecting 0–8 s, finding the song 8–12, lyrics 12–55,
  // ending 55–59, ended after.
  // 9070: nothing playing for 15 s, a session with lyrics 15–40 s, then nothing again: the Dashboard's Music rows come
  // in and go, for the Mac Pro film (gate on macpro-polish-1202).
  if (u.pathname === '/api/mac/airplay/cover' && mp === 9091) {
    if (Date.now() - coverAsked.at > 30000) coverAsked.n = 0;
    coverAsked.at = Date.now();
    if (++coverAsked.n <= 2) { s.statusCode = 503; s.end(); return true; }
    require('http').get('http://127.0.0.1:9002/art.png', r => { s.setHeader('content-type', 'image/png'); r.pipe(s); }).on('error', () => { s.statusCode = 502; s.end(); });
    return true;
  }
  if (mp === 9071 || mp === 9072) {
    if (mp === 9071 && u.pathname === '/api/mac/music/session' && Date.now() - last9071 > 8000) tk9071 = { mode: 'paused', at: Date.now(), pos: 83.4 };
    if (mp === 9071 && u.pathname === '/api/mac/music/session') last9071 = Date.now();
    const st9071 = mp === 9072 ? { mode: 'mac', at: (clocks[mp] || { t0: Date.now() }).t0, pos: 83.4 } : tk9071;
    const pos = st9071.pos + (st9071.mode === 'paused' ? 0 : (Date.now() - st9071.at) / 1000);
    const tsong = { title: 'Sk8er Boi', artist: 'Avril Lavigne', duration: 204, cover: 'http://127.0.0.1:9002/art.png', position: +pos.toFixed(1) };
    if (u.pathname === '/api/mac/music/session' && q.method === 'GET') {
      const v = st9071.mode === 'mac'
        ? on({ phase: 'playing', music: 'playing', lyrics: false, airplay: false, remote: false, sender: 'An iPhone', song: { ...tsong, playing: true, from: 'mac' }, volume: { level: 62, of: 'mac' }, takeover: { title: 'Sk8er Boi', artist: 'Avril Lavigne', storeId: '1440840000', since: st9071.at }, canTakeover: false })
        : on({ phase: 'airplay', music: 'airplay', lyrics: false, airplay: true, remote: true, sender: 'An iPhone', song: { ...tsong, playing: st9071.mode === 'phone', from: 'airplay' }, volume: { level: 62, of: 'mac' }, takeover: null, canTakeover: st9071.mode === 'paused' });
      s.end(JSON.stringify(v)); return true;
    }
    if (q.method === 'POST' && mp === 9071 && u.pathname === '/api/mac/music/takeover') {
      console.log('mac music takeover'); setTimeout(() => { tk9071 = { mode: 'mac', at: Date.now(), pos }; s.end(JSON.stringify({ ok: true, say: '“Sk8er Boi” plays on the Mac from 1:23.' })); }, 2200); return true;
    }
    if (q.method === 'POST' && u.pathname === '/api/mac/music/handback') {
      console.log('mac music handback'); setTimeout(() => { if (mp === 9071) tk9071 = { mode: 'phone', at: Date.now(), pos }; s.end(JSON.stringify({ ok: true, say: 'The Mac paused.', title: 'Sk8er Boi', artist: 'Avril Lavigne', position: +pos.toFixed(2), storeId: '1440840000' })); }, 600); return true;
    }
  }
  if (u.pathname === '/api/mac/music/session' && q.method === 'GET' && mp === 9070) {
    if (!cycleAt || Date.now() - cycleAsked > 60000) cycleAt = Date.now(); cycleAsked = Date.now();
    const t = (Date.now() - cycleAt) / 1000;
    s.end(JSON.stringify(t >= 15 && t < 40 ? on({ phase: 'lyrics', elapsed: Math.round(t - 15), song: { ...song, position: t - 15 } }) : { on: false, phase: 'idle' })); return true;
  }
  if (u.pathname === '/api/mac/music/session' && q.method === 'GET' && mp === 9069) {
    if (!filmAt || Date.now() - filmAsked > 40000) filmAt = Date.now(); filmAsked = Date.now();
    const t = (Date.now() - filmAt) / 1000;
    const st = t < 8 ? on({ phase: 'connecting', elapsed: Math.round(t), speakerConnected: false, speakerState: 'connecting', music: null, lyrics: false, song: { ...song, position: t } })
      : t < 12 ? on({ phase: 'starting', elapsed: Math.round(t), music: 'finding', lyrics: false, song: { ...song, position: t } })
      : t < 55 ? on({ phase: 'lyrics', elapsed: Math.round(t), song: { ...song, position: t } })
      : t < 59 ? { on: false, phase: 'ending', ending: { why: 'the AirPlay session closed', speaker: 'HK Invoke_C20142' } }
      : { on: false, phase: 'ended', ended: { why: 'the AirPlay session closed', speaker: 'HK Invoke_C20142', speakerFree: true, ago: Math.round(t - 59) } };
    s.end(JSON.stringify(st)); return true;
  }
  if (u.pathname === '/api/mac/music/session' && q.method === 'GET') { if (mp === 9066) { setTimeout(() => s.end(JSON.stringify(sessionNow)), 8000); return true; } s.end(JSON.stringify(sessionNow)); return true; }
  // 9061's keys change what the session says, as the sender's remote does (12-02): Next moves to a second song, Pause pauses.
  if (q.method === 'POST' && u.pathname === '/api/mac/music/control' && mp === 9061) {
    let b = ''; q.on('data', c => b += c); q.on('end', () => { let cmd = ''; try { cmd = JSON.parse(b).cmd; } catch {}
      tick9061(); if (cmd === 'next') { pressed9061.n++; pressed9061.pos = 0; } else if (cmd === 'previous') { if (pressed9061.pos > 3) pressed9061.pos = 0; else { pressed9061.n = Math.max(0, pressed9061.n - 1); pressed9061.pos = 0; } } else if (cmd === 'playpause') pressed9061.playing = !pressed9061.playing;
      console.log('mac music control', cmd);
      setTimeout(() => s.end(JSON.stringify({ ok: true, via: 'sender' })), 400); });
    return true;
  }
  // Round 6: the speaker let go (and connected again), and End Session, change what 9061 says. 9065 refuses both.
  if (q.method === 'POST' && (u.pathname === '/api/mac/music/speaker' || u.pathname === '/api/mac/music/session') && mp === 9061) {
    let b = ''; q.on('data', c => b += c); q.on('end', () => { let j = {}; try { j = JSON.parse(b); } catch {}
      if (u.pathname.endsWith('speaker')) pressed9061.speakerOff = j.on === false; else if (j.on === false) pressed9061.ended = Date.now();
      console.log('mac music', u.pathname.split('/').pop(), j.on); setTimeout(() => s.end(JSON.stringify({ ok: true })), 900); });
    return true;
  }
  // 9061's volume and Lyrics as the bridge keeps them (12-05): each send is logged, so the film's log shows how often the
  // slider sent while it moved.
  if (q.method === 'POST' && (u.pathname === '/api/mac/music/volume' || u.pathname === '/api/mac/music/lyrics') && mp === 9061) {
    let b = ''; q.on('data', c => b += c); q.on('end', () => { let j = {}; try { j = JSON.parse(b); } catch {}
      if (u.pathname.endsWith('volume')) { pressed9061.vol = Math.round(+j.level); console.log('mac music volume', pressed9061.vol, Date.now() % 100000); setTimeout(() => s.end(JSON.stringify({ ok: true, volume: { level: pressed9061.vol, of: 'mac' } })), 60); }
      else { pressed9061.lyricsOff = j.on === false; console.log('mac music lyrics', j.on); setTimeout(() => s.end(JSON.stringify({ ok: true })), 300); } });
    return true;
  }
  if (q.method === 'POST' && ['/api/mac/music/lyrics', '/api/mac/music/speaker', '/api/mac/music/volume', '/api/mac/music/control', '/api/mac/music/continue'].includes(u.pathname)) {
    if (mp === 9064) { setTimeout(() => s.end(JSON.stringify({ ok: true })), 40000); return true; }
    if (mp === 9065) { s.end(JSON.stringify({ ok: false, say: 'Music on the Mac didn’t answer. Try again in a moment.' })); return true; }
    s.end(JSON.stringify({ ok: true })); return true;
  }
  if (u.pathname === '/api/mac/music/now') { if (mp === 9066) { setTimeout(() => s.end(JSON.stringify(musicNow)), 8000); return true; } s.end(JSON.stringify(musicNow)); return true; }
  // 12-14: as the bridge answers now, with kinds, the current output and the volume (Control's Sound card).
  if (u.pathname === '/api/mac/audio') { const hk = lyricsOn && mp !== 9063; s.end(JSON.stringify({ outputs: [{ id: 'hk', name: 'HK Invoke_C20142', kind: 'bluetooth', paired: true, connected: hk || soundNow.out === 'hk', current: (hk || soundNow.out === 'hk') && soundNow.out !== 'mbp' }, { id: 'mbp', name: 'Mac Pro Speakers', kind: 'builtin', connected: true, current: !(hk || soundNow.out === 'hk') || soundNow.out === 'mbp' }], preferred: 'hk', volume: { level: soundNow.level, muted: soundNow.muted } })); return true; }
  // Picking an output (12-22 flatten: each output is a row): switched after a short wait, as the Mac does, and back 20 s later so later shots see the usual outputs.
  if (q.method === 'POST' && u.pathname === '/api/mac/audio/select') { let b = ''; q.on('data', c => { b += c; }); q.on('end', () => { let j = {}; try { j = JSON.parse(b); } catch {} soundNow.out = j.id || ''; setTimeout(() => { soundNow.out = ''; }, 20000); setTimeout(() => s.end(JSON.stringify({ ok: true, done: true })), 900); }); return true; }
  if (q.method === 'POST' && u.pathname === '/api/mac/audio/volume') { let b = ''; q.on('data', c => { b += c; }); q.on('end', () => { let j = {}; try { j = JSON.parse(b); } catch {} if (j.level != null) soundNow.level = j.level; if (typeof j.muted === 'boolean') soundNow.muted = j.muted; setTimeout(() => s.end(JSON.stringify({ ok: true, volume: { level: soundNow.level, muted: soundNow.muted } })), 250); }); return true; }
  if (q.method === 'POST' && (u.pathname === '/api/mac/music/session' || u.pathname.startsWith('/api/mac/audio/'))) {
    if (mp === 9064) { setTimeout(() => s.end(JSON.stringify({ ok: true })), 40000); return true; }
    if (mp === 9065) { s.end(JSON.stringify({ ok: false, say: 'The Mac didn’t end it. Try again.' })); return true; }
    s.end(JSON.stringify({ ok: true })); return true;
  }
  if (u.pathname === '/api/mac/console' && q.method === 'GET') { s.end(JSON.stringify(lyricsOn ? { ...consoleState, frontmost: false } : consoleState)); return true; }
  if (u.pathname === '/api/mac/console' && q.method === 'GET') { s.end(JSON.stringify(consoleState)); return true; }
  // The actions mirror and shared dismissals (2026-11-13): nothing under way; a dismissal is taken.
  if (u.pathname === '/api/mac/actions/current') { s.end(JSON.stringify({ action: null })); return true; }
  if (u.pathname === '/api/mac/alerts/dismiss' && q.method === 'POST') { s.end(JSON.stringify({ ok: true })); return true; }
  // The Mac's notifications on its screen (notifs.js, 11-28): three, each closed by a swipe, or all at once; the three
  // come back 20 s after the last one closed, so a film in one posture leaves the next posture's shots their list.
  if (u.pathname.startsWith('/api/mac/notifications')) {
    if (notifsGoneAt && now() - notifsGoneAt > 20000) { notifsOn = notifsAll.slice(); notifsGoneAt = 0; }
    const feed = () => ({ ok: true, notifications: notifsOn });
    if (u.pathname === '/api/mac/notifications' && q.method === 'GET') { s.end(JSON.stringify(feed())); return true; }
    if (q.method !== 'POST') return false;
    let body = ''; q.on('data', c => { body += c; }); q.on('end', () => {
      let b = {}; try { b = JSON.parse(body); } catch {}
      const before = notifsOn.length;
      notifsOn = u.pathname.endsWith('/dismiss-all') ? [] : notifsOn.filter(n => n.id !== b.id);
      const closed = before - notifsOn.length; if (closed) notifsGoneAt = now();
      setTimeout(() => s.end(JSON.stringify({ ok: true, say: closed ? 'Dismissed.' : 'It’s already gone.', closed, ...feed() })), 600);
    });
    return true;
  }
  if (u.pathname === '/api/mac/console/command' && q.method === 'POST') {
    let body = ''; q.on('data', c => { body += c; }); q.on('end', () => {
      let b = {}; try { b = JSON.parse(body); } catch {}
      const cmd = b.cmd, arg = b.arg || '';
      if (cmd === 'page') { consoleState.page = arg; consoleState.board = null; }
      if (cmd === 'board' && (arg === 'next' || arg === 'previous')) {
        const r = consoleState.rotating, i = r.indexOf(consoleState.board);
        consoleState.board = r[i < 0 ? 0 : (i + (arg === 'next' ? 1 : -1) + r.length) % r.length]; consoleState.page = 'boards';
      } else if (cmd === 'board') { consoleState.board = arg === 'off' ? null : arg; if (arg !== 'off') consoleState.page = 'boards'; }
      if (cmd === 'rotate') consoleState.rotate = arg === 'on';
      if (cmd === 'glance') consoleState.glance = arg === 'on';
      if (cmd === 'animations') consoleState.animations = arg;
      if (cmd === 'display') consoleState.display = arg === 'wake' ? 'awake' : 'asleep';
      if (cmd === 'show') { consoleState.running = true; consoleState.frontmost = true; consoleState.fullscreen = true; }
      if (cmd === 'hide') consoleState.frontmost = false;
      setTimeout(() => s.end(JSON.stringify({ ok: true, acked: true, console: consoleState })), 700);
    });
    return true;
  }
  if (u.pathname === '/api/trend' && /^fan:\d$/.test(u.searchParams.get('m') || '')) {
    const t = now();
    s.end(JSON.stringify({ points: Array.from({ length: 1440 }, (_, i) => ({ t: t - (1440 - i) * 60000, v: Math.round(1000 + 120 * Math.sin(i / 120) + (i % 300 < 20 ? 300 : 0)) })) }));
    return true;
  }
  if (u.pathname === '/api/mac/storage/folder') {
    s.end(JSON.stringify({ path: u.searchParams.get('path'), measuring: false, at: now(), children: [['Caches', 21e9], ['Developer', 18e9], ['Application Support', 14e9], ['Containers', null, true], ['Logs', 2.2e9]].map(([name, bytes, priv]) => ({ name, bytes, dir: true, private: !!priv })) }));
    return true;
  }
  // mp's actions: a made-up action is refused (the app's probe), a dry run hands out a nonce, a run answers its line.
  if (u.pathname === '/api/mp') {
    if (q.method === 'GET') { s.statusCode = 404; s.end(JSON.stringify({ ok: false, command: u.searchParams.get('action') || '', say: 'Not an action the Mac takes from here.' })); return true; }
    let body = ''; q.on('data', c => { body += c; }); q.on('end', () => {
      let b = {}; try { b = JSON.parse(body); } catch {}
      if (b.dryRun) { s.setHeader('X-MP-Nonce', 'c0ffee00c0ffee00c0ffee00c0ffee00'); return s.end(JSON.stringify({ ok: true, command: b.action, dryRun: true, say: 'Dry run: would remove 3.5 GB. Nothing was removed.' })); }
      s.end(JSON.stringify({ ok: true, command: b.action, say: b.action === 'fix' ? 'All running; nothing needed fixing.' : 'Done.', rows: [{ part: 'tv', label: 'TV link', state: 'ok', say: 'Connected' }] }));
    });
    return true;
  }
  // A restart of the public link: starting for 6 s with a new process, then up again (the restart film).
  if (q.method === 'POST' && u.pathname === '/api/mac/links/action') { restartAt = now(); setTimeout(() => s.end(JSON.stringify({ ok: true, say: 'Public link restarted (now process 51234)' })), 1500); return true; }
  if (q.method === 'POST' && u.pathname.startsWith('/api/mac/') && u.pathname.endsWith('/action')) { s.end(JSON.stringify({ ok: true, say: 'Restarted (now process 51234)' })); return true; }
  const f = feeds[u.pathname];
  if (!f) return false;
  const v = f();
  // 9026's nightly install has given up (its status line says BLOCKED), so its upgrade says the same.
  if (mp === 9026 && u.pathname === '/api/mac/upgrade') v.agent = { ...v.agent, attempts: 4, blocked: true };
  s.end(JSON.stringify(v));
  return true;
};
