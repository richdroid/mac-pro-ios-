// /evening: a TV that lives. One evening's worth of state the app and the build change together: a film's or an episode's place
// runs on its own clock and is reported as the box reports it (the same reading until something changes), pause, seek, skip,
// next episode, albums, sleep and wake take effect a moment after the key, Continue watching moves as things are watched, and
// GET /evening/set changes what a person or a network would (see below). Made-up titles only.
//   /evening/reset            from the top: the home screen, a show left at S2 E9 a third in, a film half seen.
//   /evening/set?outage=10    every connection is dropped for that many seconds.
//   /evening/set?left=12      what's on is 12 s from its end; an episode then goes on to the next by itself, 5 s after its end.
//   /evening/set?watched=S2E11   he watched on at the TV while the phone lay elsewhere: Continue watching says so.
//   /evening/set?screen=asleep   the box asleep.
//   /evening/set?refuse=1     the next key is refused.
//   /evening/set?streams=3    an episode's or a film's streams take that many seconds to come.
//   /evening/set?many=9       that many streams for everything.
//   /evening/set?fail=1       the next throw doesn't start.
//   /evening/set?late=1       Continue watching isn't answered until late=0.
//   /evening/set?film=0.3     the film on, that far in; leaves=1: what's on is left part-way for the home screen.
//   /evening/set?secs=120     whatever is put on from now on is that long; secs=0 as it was.
//   /evening/set?play=S2E9    that episode is on already, a third in (&at=0.5 for half-way); song=0 the first song.
//   /evening/set?tv=off       the TV off the network for long, the Mac up: as the Mac then answers, each in its own time.
//   /evening/set?tv=going     the TV gone this moment: the Mac's readings hang for 8 s before it says so, and it takes the first
//                             key as if it had gone through. tv=on brings it back.
//   /evening/set?slow=2.5     the TV well and slow to be read: every status takes that many seconds and says how things stood when
//                             it was asked; keys are taken and it plays on. slow=0 ends it.
//   /evening/set?hang=1       the Mac itself silent: every line opens and nothing is ever answered, until hang=0.
const fs = require('fs');
const LOG = '/tmp/tv-evening.log';
const SHOW = 'tt1234567', SONGS = ['First Light', 'Second Wind', 'Third Rail', 'Fourth Wall', 'Fifth Season', 'Sixth Sense of Direction', 'Seventh Wave', 'Eighth Note'];
const STREAMS = [['1080p', 3.2, ''], ['1080p', 1.4, ''], ['4K', 18.4, 'HDR'], ['720p', 0.9, '']].map(([quality, gb, hdr], n) => ({ token: 's' + n, addon: 'Sample addon', name: quality, description: 'Sample.Film.2024.' + quality + '.WEB-DL.x264', quality, hdr, gb, instant: n < 3 }));
const LEN = { film: 6000000, ep: 2700000, song: 200000 };
module.exports = ({ tvStatus, posterFor, artFor, stillFor, screen }) => {
  let E;
  const fresh = () => ({ screen: 'on', app: 'com.google.android.tvlauncher', video: null, music: null, queue: [], modes: { shuffle: 0, repeat: 0 }, dead: 0, start: null, refuse: 0,
    cont: [{ title: 'Harbour Lights', imdb: SHOW, video: [2, 9], progress: 0.34 }, { title: 'The Night Ferry', imdb: 'tt7654321', progress: 0.5 }, { title: 'Paper Town', imdb: 'tt7654322', progress: 0.2 }] });
  E = fresh();
  const log = (what, body) => fs.appendFileSync(LOG, (Date.now() / 1000).toFixed(2) + ' ' + what + (body === undefined ? '' : ' ' + JSON.stringify(body)) + '\n');
  const eps = [1, 2, 3].flatMap(season => Array.from({ length: 16 }, (_, i) => ({ id: `${SHOW}:${season}:${i + 1}`, season, episode: i + 1, name: ['The Tide Table', 'Low Water', 'A Lamp in the Window', 'Fog Signal', 'The Long Pier', 'Rope Work', 'Slack Tide', 'The Pilot Boat'][i % 8] + (i > 7 ? ', Part Two' : ''), thumb: stillFor(season * 100 + i + 1), runtime: 45, overview: 'A made-up night at a made-up harbour.' })));
  const here = p => p.playing ? Math.min(p.len, p.pos + Date.now() - p.at) : p.pos;
  const settle = p => { p.pos = here(p); p.at = Date.now(); };
  const keep = v => {
    if (!v) return;
    const progress = +(here(v) / v.len).toFixed(3), was = E.cont.findIndex(c => c.imdb === v.imdb);
    if (was >= 0) E.cont.splice(was, 1);
    if (progress < 0.95) E.cont.unshift({ title: v.title, imdb: v.imdb, ...(v.ep ? { video: v.ep } : {}), progress });
  };
  const put = (title, imdb, ep, resume) => {
    keep(E.video);
    const len = E.secs ? E.secs * 1000 : ep ? LEN.ep : LEN.film;
    E.video = { title, imdb, ep, len, pos: Math.round((resume || 0) * len), at: Date.now(), playing: true }; E.music = E.music && { ...E.music, pos: here(E.music), at: Date.now(), playing: false };
    E.app = 'com.stremio.one'; keep(E.video); log('on', { title, ep, from: E.video.pos });
  };
  const song = n => { E.music = { n: (n + SONGS.length) % SONGS.length, len: LEN.song, pos: 0, at: Date.now(), playing: true }; E.queue = SONGS.slice(E.music.n + 1); if (E.video) { keep(E.video); E.video = null; } E.app = 'com.codex.musicwebtv'; log('song', SONGS[E.music.n]); };
  // What happens by itself: an episode running out, the next one 5 s later; a song running into the next.
  setInterval(() => {
    const v = E.video;
    if (v && v.playing && here(v) >= v.len) { settle(v); v.playing = false; v.ended = Date.now(); log('ended', v.ep || v.title); }
    if (v && v.ended && Date.now() - v.ended > 5000) { if (v.ep) put(v.title, v.imdb, [v.ep[0], v.ep[1] + 1], 0); else { keep(v); E.video = null; E.app = 'com.google.android.tvlauncher'; } }
    if (E.music && E.music.playing && here(E.music) >= E.music.len) song(E.music.n + 1);
  }, 200).unref();
  const scene = (q, s) => {
    if (!q.url.startsWith('/evening/')) return false;
    q.url = q.url.slice(8);
    const u = new URL(q.url, 'http://x'), path = u.pathname, now = Date.now(), P = u.searchParams;
    const json = (v, ms = 60 + Math.random() * 160) => { setTimeout(() => { if (Date.now() < E.dead) return s.destroy(); s.setHeader('content-type', 'application/json'); s.end(JSON.stringify(v)); }, ms); return true; };
    const read = f => { let b = ''; q.on('data', c => b += c); q.on('end', () => { let v = {}; try { v = JSON.parse(b || '{}'); } catch {} log(path.slice(8), v); f(v); }); return true; };
    if (path === '/reset') { E = fresh(); try { fs.unlinkSync(LOG); } catch {} log('reset'); return json({ ok: true }, 0); }
    if (path === '/set') {
      log('set', Object.fromEntries(P));
      if (P.has('outage')) { E.cold = true; E.dead = now + P.get('outage') * 1000; s.end('{}'); return true; }
      if (P.has('left') && E.video) { E.video.pos = E.video.len - P.get('left') * 1000; E.video.at = now; }
      if (P.has('screen')) { E.screen = P.get('screen'); if (E.screen === 'asleep') { keep(E.video); E.video = null; E.app = 'com.google.android.tvlauncher'; if (E.music) { settle(E.music); E.music.playing = false; } } }
      if (P.has('refuse')) E.refuse = +P.get('refuse');
      if (P.has('fail')) E.fail = +P.get('fail');
      if (P.has('streams')) E.streams = +P.get('streams');
      if (P.has('slow')) E.slow = +P.get('slow');
      if (P.has('many')) E.many = +P.get('many');
      if (P.has('secs')) E.secs = +P.get('secs');
      const on = /^S(\d+)E(\d+)$/.exec(P.get('play') || '');
      if (on) put('Harbour Lights', SHOW, [+on[1], +on[2]], +(P.get('at') || 0.34));
      if (P.has('song')) song(+P.get('song'));
      if (P.has('film')) put('The Night Ferry', 'tt7654321', null, +P.get('film'));
      if (P.has('leaves')) { if (E.video) keep(E.video); E.video = null; E.app = 'com.google.android.tvlauncher'; E.leftAt = now; log('left part-way', E.cont[0]); }
      if (P.has('tv')) { E.cold = true; E.gone = P.get('tv') === 'on' ? 0 : P.get('tv') === 'off' ? now - 1e6 : now; E.took = P.get('tv') !== 'going'; if (E.gone) E.start = null; }
      if (P.has('pic')) E.pic = +P.get('pic');
      if (P.has('hang')) { E.cold = true; E.hang = P.get('hang') !== '0'; if (!E.hang) (E.hung || []).splice(0).forEach(x => x.destroy()); }
      if (P.has('late')) { E.late = P.get('late') !== '0'; if (!E.late) (E.held || []).splice(0).forEach(f => f()); }
      const w = /^S(\d+)E(\d+)$/.exec(P.get('watched') || '');
      if (w) { E.cont = E.cont.filter(c => c.imdb !== SHOW); E.cont.unshift({ title: 'Harbour Lights', imdb: SHOW, video: [+w[1], +w[2]], progress: 0.12 }); }
      s.end('{}'); return true;
    }
    // The TV's screen, live: who asks and lets go is written down. It runs on even while the TV is gone (a real one falls silent),
    // so an app that goes on drawing it is caught. After a return its first picture takes 0.7 s, as a recording begun from nothing.
    if (path === '/api/tv/screen-live' && now >= E.dead && !E.hang) {
      log('screen asked'); s.on('close', () => log('screen let go'));
      if (!E.cold) return false;
      setTimeout(() => { if (!s.destroyed) screen(q, s); }, E.pic ?? 700); return true;
    }
    // A still after a return takes 2.3 s, as the Mac's does over the TV's Wi-Fi.
    if (path === '/api/tv/shot' && E.cold && !E.gone && !E.hang && now >= E.dead) { log('still asked'); q.url = '/api/tv/shot?after=1'; setTimeout(() => { if (!s.destroyed) screen(q, s); }, 2300); return true; }
    if (now < E.dead && path !== '/api/tv/applied') { s.destroy(); return true; }
    if (E.hang) { if (q.method === 'POST') read(() => {}); (E.hung = E.hung || []).push(s); return true; }
    if (E.gone) {
      const no = (ms, reason = 'tv-offline') => { setTimeout(() => { s.statusCode = 502; s.setHeader('content-type', 'application/json'); s.end(JSON.stringify({ error: reason === 'tv-offline' ? 'The TV isn’t answering on the network' : 'The TV did not answer', reason })); }, ms); return true; };
      const until = Math.max(0, E.gone + 7500 - now);
      if (path === '/api/tv/status') return json({ online: false, got: true }, until + 80);
      if (path === '/api/tv/key') return read(() => { if (!E.took) { E.took = true; json({ ok: true }); } else no(60, 'tv-no-answer'); });
      if (path === '/api/tv/play-stream') return read(b => {
        if (joins(b, s)) return; s = inFlight(b, s);
        s.writeHead(200, { 'content-type': 'application/x-ndjson', 'cache-control': 'no-store' }); s.write(JSON.stringify({ phase: 'got', at: 0 }) + '\n');
        setTimeout(() => { if (!E.gone) { log('the TV is back in time for', b.video); return launch(b, s); } log('the TV was not there for', b.video); s.end(JSON.stringify({ error: 'The TV isn’t answering on the network', reason: 'tv-offline' }) + '\n'); }, now - E.gone < 20000 ? 15000 : 2500);
      });
      if (path === '/api/tv/music-queue' || path === '/api/tv/music-detail') return json({ ok: false }, 300);
      if (path === '/api/tv/prepare') return read(() => json({ ok: true, awake: false, fresh: false }));
      if (path === '/api/tv/streams' || path === '/api/tv/shot') return no(1700);
      if (q.method === 'POST' && path !== '/api/tv/applied') return read(() => no(1700));
    }
    if (path === '/api/tv/status') {
      if (E.leftAt) { log('first read since it was left', ((now - E.leftAt) / 1000).toFixed(2) + ' s after'); E.leftAt = 0; }
      const v = JSON.parse(tvStatus); delete v.music; delete v.session;
      v.screen = E.screen; v.app = E.app; v.got = true;
      if (E.video) { const p = E.video, name = p.ep && (eps.find(e => e.season === p.ep[0] && e.episode === p.ep[1]) || {}).name;
        v.session = { pkg: 'com.stremio.one', playing: p.playing, description: [p.ep ? `${p.title} - S${String(p.ep[0]).padStart(2, '0')}E${String(p.ep[1]).padStart(2, '0')} - ${name}` : p.title], position: p.pos, sampledAt: p.at, duration: p.len, canSeek: true, art: posterFor(p.title), ...(p.ep ? { show: p.title, season: p.ep[0], episode: p.ep[1], episodeTitle: name } : {}) }; }
      if (E.music) { const m = E.music; v.music = { title: SONGS[m.n], artist: 'The Lanterns', album: 'Quiet Hours', art: artFor('Quiet Hours'), playing: m.playing, position: m.pos, duration: m.len, sampledAt: m.at }; }
      if (E.start) v.starting = { imdb: E.start.imdb, token: E.start.token, phase: E.start.phase, since: E.start.at };
      if (E.last && now - E.last.at < 30000) v.lastStart = E.last;
      return E.slow ? json(v, E.slow * 1000) : json(v);
    }
    if (path === '/api/tv/stremio' && !P.get('q')) {
      if (E.late) { log('home asked, held'); (E.held = E.held || []).push(() => { log('home answered late'); q.url = '/evening' + q.url; scene(q, s); }); return true; }
      log('home asked');
      const items = E.cont.map(c => ({ title: c.title, subtitle: c.video ? `S${c.video[0]} E${c.video[1]}` : `${Math.round((1 - c.progress) * 100)} min left`, art: posterFor(c.title), id: c.video ? `stremio:///detail/series/${c.imdb}/${encodeURIComponent(c.imdb + ':' + c.video.join(':'))}` : c.imdb, kind: c.video ? 'series' : 'movie', progress: c.progress, about: 'A made-up story of a harbour at night.' }));
      return json({ rows: [{ title: 'Continue watching', items }, { title: 'Popular movies', items: ['The Night Ferry', 'Paper Town', 'Seven Bridges', 'Low Tide', 'Up North', 'The Glass Orchard', 'Late Train', 'Signal'].map((title, n) => ({ title, subtitle: '2011 · ★ 7.4', art: posterFor(title), id: 'tt765432' + (n + 1), kind: 'movie', about: 'A made-up film.' })) }] }, 500);
    }
    if ((path === '/api/tv/stremio' || path === '/api/tv/discover') && P.get('q')) {
      const kind = path.endsWith('discover') ? (P.get('type') === 'series' ? 'series' : 'movie') : '', term = P.get('q').toLowerCase();
      const all = [{ title: 'Harbour Lights', kind: 'series', id: SHOW, subtitle: '2019 · ★ 8.4' }, { title: 'Low Tide', kind: 'movie', id: 'tt7654324', subtitle: '2014 · ★ 7.1' }, { title: 'The Low Road', kind: 'movie', id: 'tt7654399', subtitle: '2003 · ★ 6.2' }];
      const items = all.filter(i => (!kind || i.kind === kind) && i.title.toLowerCase().includes(term)).map(i => ({ ...i, art: posterFor(i.title), about: 'A made-up film.' }));
      return json({ rows: items.length ? [{ title: 'Results', items }] : [] }, 350);
    }
    // The answer itself is the mock's own.
    if (path === '/api/tv/streams') { log('streams asked', P.get('video')); if (!E.streams && !E.many) return false; setTimeout(() => { log('streams answered', P.get('video')); s.setHeader('content-type', 'application/json'); s.end(JSON.stringify({ streams: E.many ? Array.from({ length: E.many }, (_, n) => ({ ...STREAMS[n % 4], gb: +(18 - n * 1.7).toFixed(1), token: 's' + n })) : STREAMS })); }, (E.streams || 0.2) * 1000); return true; }
    if (path === '/api/tv/stremio-meta') return json({ about: 'A made-up story of a harbour at night.', episodes: P.get('type') === 'series' ? eps : [] }, 700);
    if (path === '/api/tv/music-queue') return json({ ok: true, items: E.queue.slice(0, +P.get('limit') || 60).map(t => ({ id: 'i.' + SONGS.indexOf(t), title: t, artist: 'The Lanterns', album: 'Quiet Hours', art: artFor('Quiet Hours'), duration_ms: LEN.song })), total: E.queue.length, ...E.modes, asked_at: now });
    if (path === '/api/tv/music-detail') { const m = E.music || { n: 0, len: LEN.song, pos: 0, at: now, playing: false };
      return json({ ok: true, title: SONGS[m.n], artist: 'The Lanterns', album: 'Quiet Hours', playing: m.playing, position_ms: here(m), duration_ms: m.len, airplay: false, asked_at: now,
        lyrics: { status: '', synced: true, lines: Array.from({ length: 24 }, (_, i) => [2000 + i * 4000, 6000 + i * 4000, `${SONGS[m.n]}, line ${i + 1} of the words`]) }, queue: { remaining: E.queue.length, items: E.queue.slice(0, 12).map(t => ({ title: t, artist: 'The Lanterns', album: 'Quiet Hours', art: artFor('Quiet Hours') })) } }, 300); }
    if (q.method !== 'POST') return false;
    if (path === '/api/tv/queue-op') return read(b => {
      if (E.refuse > 0) { E.refuse--; setTimeout(() => { s.statusCode = 503; s.end('{"error":"refused"}'); }, 1200); return; }
      const at = Math.max(0, Math.min(E.queue.length - 1, +b.at || 0));
      if (b.op === 'jump') { const t = E.queue[at]; setTimeout(() => song(SONGS.indexOf(t)), 1200); }
      else if (b.op === 'remove') E.queue.splice(at, 1);
      else if (b.op === 'move') { const [m] = E.queue.splice(+b.from, 1); E.queue.splice(+b.to, 0, m); }
      else if (b.op === 'shuffle' || b.op === 'repeat') E.modes[b.op] = +b.value || 0;
      json({ ok: true });
    });
    if (path === '/api/tv/key') return read(b => {
      const k = b.key, on = () => E.music && (!E.video || E.music.playing) ? E.music : E.video;
      if (E.refuse > 0) { E.refuse--; setTimeout(() => { s.statusCode = 503; s.end('{"error":"refused"}'); }, 300); return; }
      setTimeout(() => {
        const p = on();
        if (/^(play|pause|resume)$/.test(k) && p) { settle(p); p.playing = k === 'pause' ? false : k === 'resume' ? true : !p.playing; keep(E.video); }
        if ((k === 'next' || k === 'previous') && E.music && !E.video) song(E.music.n + (k === 'next' ? 1 : -1));
        if (k === 'home' || k === 'back') { if (E.video) { keep(E.video); E.video = null; } E.app = 'com.google.android.tvlauncher'; }
        if (k === 'wake') E.screen = 'on';
        if (k === 'sleep') { keep(E.video); E.video = null; E.app = 'com.google.android.tvlauncher'; E.screen = 'asleep'; if (E.music) { settle(E.music); E.music.playing = false; } }
        log('after ' + k, { screen: E.screen, playing: p && p.playing, at: p && Math.round(here(p) / 1000) });
      }, k === 'wake' || k === 'sleep' ? 1500 : 600);
      json({ ok: true });
    });
    if (/player-seek(-to)?$/.test(path)) return read(b => setTimeout(() => {
      const p = E.video; if (!p) return json({ error: 'nothing on' });
      p.pos = Math.max(0, Math.min(p.len, path.endsWith('-to') ? +b.ms || 0 : here(p) + (+b.steps || 0) * 10000)); p.at = Date.now(); if (b.play) p.playing = true;
      json({ ok: true, position: p.pos, duration: p.len }, 0);
    }, 900));
    if (path === '/api/tv/prepare') return read(b => json({ ok: true, awake: E.screen === 'on', fresh: !!b.token }));
    if (/\/(mint-open|music)$/.test(path)) return read(() => { setTimeout(() => song(0), 1500); json({ ok: true }, 1800); });
    if (path === '/api/tv/stop-playing') return read(() => { if (E.start) { E.start.off = true; E.start = null; } json({ ok: true }); });
    if (path === '/api/tv/play-stream') return read(b => { if (!joins(b, s)) launch(b, inFlight(b, s)); });
    return false;
  };
  // One start in flight, as the Mac has it: the same one asked about `again` joins it and hears its steps from there on.
  const inFlight = (b, s) => E.flight = { key: b.video || b.imdb, to: [s], headersSent: false, writeHead(...a) { this.headersSent = true; s.writeHead(...a); },
    write(v) { for (const t of this.to) try { t.write(v); } catch {} }, end(v) { for (const t of this.to) try { t.end(v); } catch {} if (E.flight === this) E.flight = null; } };
  const joins = (b, s) => {
    if (!b.again || !E.flight || E.flight.key !== (b.video || b.imdb)) return false;
    log('asked again: joined the start on its way', b.video || b.imdb); s.writeHead(200, { 'content-type': 'application/x-ndjson', 'cache-control': 'no-store' }); s.write(JSON.stringify({ phase: 'got', at: 0 }) + '\n');
    E.flight.to.push(s); return true;
  };
  // A start, as the Mac tells it line by line.
  const launch = (b, s) => {
      const imdb = String(b.imdb || b.id || (b.video || '').split(':')[0]), ep = /:(\d+):(\d+)$/.exec(String(b.video || '')), title = (b.receipt && b.receipt.title) || b.title || (ep ? 'Harbour Lights' : 'The Night Ferry');
      const me = E.start = { imdb, token: b.token || '', phase: 'awake', at: Date.now() }, wake = E.screen === 'on' ? 0 : 4000, line = v => { try { s.write(JSON.stringify({ ...v, at: Date.now() - me.at }) + '\n'); } catch {} };
      if (!s.headersSent) { s.writeHead(200, { 'content-type': 'application/x-ndjson', 'cache-control': 'no-store' }); line({ phase: 'got' }); }
      log('a start begins', b.video || title);
      if (E.fail > 0) { E.fail--; setTimeout(() => { log('did not start', b.video); E.start = null; E.last = { result: 'failed', token: me.token, at: Date.now() }; line({ failed: 'start', tried: [me.token], error: 'Didn’t start' }); s.end(); }, 3000); return; }
      [[wake, () => { E.screen = 'on'; line({ phase: 'awake' }); }], [wake + 200, () => { me.phase = 'sent'; line({ phase: 'sent' }); }], [wake + 2500, () => { me.phase = 'player'; E.app = 'com.stremio.one'; line({ phase: 'player' }); }],
        [wake + 5200, () => { me.phase = 'playing'; put(title, imdb, ep ? [+ep[1], +ep[2]] : null, b.resume || 0); line({ phase: 'playing' }); }],
        [wake + 5400, () => { E.start = null; E.last = { result: 'ok', token: me.token, at: Date.now() }; line({ ok: true, token: me.token }); s.end(); }]].forEach(([ms, f]) => setTimeout(() => { if (!me.off) f(); else s.end(); }, ms));
  };
  return scene;
};
