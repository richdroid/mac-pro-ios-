// The stand-in Mac's troubles, for the films of what the app says and does through them (12-23, Sources/MacReach.swift).
// Each port is one trouble on a clock that starts with the app's first ask (again after 20 s without one). Made-up
// names only. `ordinary` answers as the ordinary stand-in Mac does.
//   9101  its dashboard restarts from 12 s to 46 s: every ask gets a bare 502, as Tailscale answers for it
//   9102  a press lands while it restarts: 503 "bridge-restarting" for 5 s after the first press, then it is taken
//   9103  on, but too busy: from 12 s to 52 s its door opens and nothing answers
//   9104  the connections open at 12 s go dead (the phone changed networks); new ones answer at once
//   9105  one page's reading (Storage) never comes; everything else does
//   9106  a song plays, and its readings stop from 14 s to 30 s
//   9107  no music: the speaker is connected, let go and connected again; the plain list is always the one before
//   9108  End Session's answer never comes, but the Mac ended it
//   9109  music starts at 14 s from his iPhone, stops at 34 s; the output and volume are changed at the Mac at 16 s
//   9110  the speaker loses its link mid-song at 14 s
//   9111  a song from his iPhone on the bridge of 12-23: play and pause as such, the volume in the light reading with its
//         time by the Mac's clock (40 s ahead of the phone's), a send taken after 0.6 s; the Mac turns itself to 35 at 26 s
//   9112  the same on a bridge from before: play and pause are 400 "Unknown command.", only the toggle works
//   9113  AirPlay to a speaker that never connected, the Mac's own speakers chosen: no sound
//   9114, 9115  the speaker connecting, and being tried again, for as long as the app looks
//   9116  a session's speaker as it went on 12-30: connecting, tried again from 10 s, given up at 18 s
//   9117  the same after it had played: connected, tried again from 12 s, given up at 20 s
// Nothing listens on 9199: the Mac truly out of reach.
const http = require('http');
module.exports = (ordinary, upgrade) => {
  const clock = {}, dead = new WeakSet(), born = new WeakMap();
  const state = {};
  const read = q => new Promise(r => { let b = ''; q.on('data', c => { b += c; }); q.on('end', () => { try { r(JSON.parse(b || '{}')); } catch { r({}); } }); });
  const song = t => ({ title: 'Sample Song', artist: 'Sample Artist', position: +(41 + t).toFixed(1), duration: 212, playing: true, from: 'airplay', cover: 'http://127.0.0.1:9002/art.png' });
  const session = (t, o = {}) => ({ on: true, phase: 'airplay', elapsed: Math.round(t), speaker: 'HK Invoke_C20142', speakerConnected: true, speakerState: 'connected', music: 'airplay', lyrics: false, lyricsOff: false, song: song(t), volume: { level: 48, of: 'mac' }, airplay: true, remote: true, sender: 'An iPhone', endsIn: null, takeover: null, canTakeover: false, ...o });
  const idle = { on: false, phase: 'idle', song: null, volume: null, airplay: false, remote: false, sender: null, takeover: null, canTakeover: false };
  const audio = (hk, level = 62) => ({ outputs: [{ id: 'hk', name: 'HK Invoke_C20142', kind: 'bluetooth', paired: true, connected: hk, current: hk }, { id: 'mbp', name: 'Mac Pro Speakers', kind: 'builtin', connected: true, current: !hk }], preferred: 'hk', volume: { level, muted: false } });
  const scene = async (q, s, port) => {
    const now = Date.now();
    const c = clock[port];
    if (!c || now - c.last > 20000) { clock[port] = { t0: now, last: now }; state[port] = {}; } else c.last = now;
    const t = (now - clock[port].t0) / 1000, st = state[port], u = new URL(q.url, 'http://x'), p = u.pathname, post = q.method === 'POST';
    const send = (code, v, after = 0) => { setTimeout(() => { s.statusCode = code; s.setHeader('content-type', 'application/json'); s.end(typeof v === 'string' ? v : JSON.stringify(v)); }, after); return true; };
    if (port === 9101 && t > 12 && t < 46) return send(502, '');
    if (port === 9102 && post && !/console|push|screen/.test(p)) {
      if (!st.pressed) st.pressed = now;
      if (now - st.pressed < 5000) { q.resume(); return send(503, { error: 'The Mac’s bridge is restarting. Try again in a moment.', reason: 'bridge-restarting' }); }
    }
    if (port === 9103 && t > 12 && t < 52) return true;
    if (port === 9104) {
      const k = q.socket;
      if (!born.has(k)) born.set(k, t);
      if (t > 12 && born.get(k) < 12) dead.add(k);
      if (dead.has(k)) return true;
    }
    if (port === 9105 && p === '/api/mac/storage') return true;
    const lines = { 9104: session(t), 9106: session(t), 9102: session(t) }[port];
    if (p === '/api/mac/music/session' && !post && port < 9111) {
      if (port === 9106 && t > 14 && t < 30) return true;
      if (port === 9108) {
        if (!st.ended) return send(200, session(t));
        return send(200, now - st.ended < 4000 ? { on: false, phase: 'ending', ending: { why: '', speaker: 'HK Invoke_C20142' } } : { on: false, phase: 'ended', ended: { why: 'ended from the phone', speaker: 'HK Invoke_C20142', speakerFree: true, ago: 2 } });
      }
      if (port === 9109) return send(200, t > 14 && t < 34 ? session(t - 14, t < 19 ? { phase: 'connecting', speakerConnected: false, speakerState: 'connecting' } : {}) : t >= 34 && t < 60 ? session(20, { airplay: false, remote: false, sender: null, song: { ...song(20), playing: false }, canTakeover: true, endsIn: Math.round(300 - (t - 34)) }) : idle);
      if (port === 9110) return send(200, session(t, t > 14 ? { speakerLost: true } : {}));
      if (lines) return send(200, lines);
      return send(200, idle);
    }
    if (port === 9108 && post && p === '/api/mac/music/session') { q.resume(); st.ended = now; console.log('mac music end, never answered'); return true; }
    // As the bridge does: the plain list is the last one read, the fresh one is read now (and becomes the last).
    if (p === '/api/mac/audio' && !post) {
      const hk = port === 9107 ? st.hk !== false : port === 9109 ? t > 16 : port === 9111 || port === 9112 || !!lines || port === 9108 || port === 9110;
      const real = audio(hk, port === 9109 && t > 16 ? 35 : 62);
      if (u.searchParams.has('fresh')) return setTimeout(() => { st.kept = real; send(200, real); }, 1200), true;
      const kept = st.kept || real; st.kept = real; return send(200, kept);
    }
    if (port === 9107 && post && p === '/api/mac/music/speaker') { const j = await read(q); console.log('mac music speaker', j.on); return setTimeout(() => { st.hk = !!j.on; send(200, { ok: true, say: j.on ? 'The Mac plays on HK Invoke now.' : 'The speaker is free.', session: idle }); }, 2500), true; }
    if (port === 9111 || port === 9112) {
      const newer = port === 9111, ahead = 40000;
      st.playing ??= true; st.vol ??= 48; st.pos ??= 41; st.at ??= now;
      if (st.playing) st.pos += (now - st.at) / 1000;
      st.at = now;
      if (newer && t > 26 && !st.turned) { st.turned = true; st.vol = 35; }
      if (post && p === '/api/mac/music/control') {
        const { cmd } = await read(q);
        console.log('mac music control', cmd, 'on', port);
        if (!newer && (cmd === 'play' || cmd === 'pause')) return send(400, { ok: false, say: 'Unknown command.' });
        st.playing = cmd === 'play' ? true : cmd === 'pause' ? false : cmd === 'playpause' ? !st.playing : st.playing;
        return send(200, { ok: true, via: 'sender', say: 'Done.' }, 300);
      }
      if (post && p === '/api/mac/music/volume') {
        const { level } = await read(q);
        console.log('mac music volume', level, 'on', port);
        setTimeout(() => { st.vol = level; send(200, { ok: true, volume: { level, of: 'mac', ...(newer ? { at: Date.now() + ahead } : {}) } }); }, 600);
        return true;
      }
      if (p === '/api/mac/music/session' && !post) {
        const lite = u.searchParams.get('lite') === '1';
        return send(200, session(t, { song: { ...song(0), position: +st.pos.toFixed(1), playing: st.playing }, volume: newer ? { level: st.vol, of: 'mac', at: now + ahead } : lite ? null : { level: st.vol, of: 'mac' } }));
      }
    }
    if (port === 9113 && p === '/api/mac/music/session' && !post) return send(200, session(t, { speakerConnected: false, speakerState: 'off', speakerSay: 'HK Invoke didn’t connect.' }));
    if (port > 9113 && p === '/api/mac/music/session' && !post) {
      const step = port === 9117 ? (t < 12 ? 'connected' : t < 20 ? 'retrying' : 'off') : port === 9114 ? 'connecting' : port === 9115 ? 'retrying' : t < 10 ? 'connecting' : t < 18 ? 'retrying' : 'off';
      return send(200, session(t, { phase: step === 'off' || step === 'connected' ? 'airplay' : 'connecting', speakerConnected: step === 'connected', speakerState: step, speakerSay: step === 'off' ? 'HK Invoke didn’t connect.' : '' }));
    }
    if (post && p === '/api/mac/music/control') { const j = await read(q); console.log('mac music control', j.cmd, 'on', port); return send(200, { ok: true, say: 'Done.' }, 400); }
    return false;
  };
  for (const port of [9101, 9102, 9103, 9104, 9105, 9106, 9107, 9108, 9109, 9110, 9111, 9112, 9113, 9114, 9115, 9116, 9117]) {
    http.createServer(async (q, s) => { if (!(await scene(q, s, port))) ordinary(q, s); }).listen(port, '127.0.0.1').on('upgrade', upgrade);
  }
};
