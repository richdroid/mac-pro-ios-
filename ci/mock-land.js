// What stood between this app and his phone (12-23), a port each, for landfilms in ci/mp-films.sh. Made-up names only;
// `ordinary` answers as the ordinary stand-in Mac does.
//   9151  an app the Mac opens but never lists (a menu bar app)
//   9152  the Mac takes the press, then its status stops for 40 s
//   9153  refusals in words: the file and the folder gone, the speaker no longer paired, a startup item that needs an admin
//   9154  a message to a session is typed there, and its answer never comes
//   9155  its dashboard restarts from 12 s to 20 s, then turns this iPhone away until 60 s, until it knows him again
//   9156  Apple's sign-in ended, on a Mac whose dashboard can't say how a sign-in goes (its two new reads are 404)
//   9157  Software Update asked: 5 s of checking, then nothing new; its upgrade waits for room (with -pose upgrade-room)
const http = require('http');
module.exports = (ordinary, status, upgrade) => {
  const read = q => new Promise(r => { let b = ''; q.on('data', c => { b += c; }); q.on('end', () => { try { r(JSON.parse(b || '{}')); } catch { r({}); } }); });
  const clock = {}, state = {};
  const scene = async (q, s, port) => {
    const now = Date.now(), c = clock[port];
    if (!c || now - c.last > 20000) { clock[port] = { t0: now, last: now }; state[port] = {}; } else c.last = now;
    const t = (now - clock[port].t0) / 1000, st = state[port], u = new URL(q.url, 'http://x'), p = u.pathname, post = q.method === 'POST';
    const send = (code, v, after = 0) => { setTimeout(() => { s.statusCode = code; if (typeof v !== 'string') s.setHeader('content-type', 'application/json'); s.end(typeof v === 'string' ? v : JSON.stringify(v)); }, after); return true; };
    if ((port === 9151 || port === 9152) && post && p === '/api/action/app-open') { await read(q); st.opened = now; return send(200, { ok: true }, 600); }
    if (port === 9152 && st.opened && now - st.opened < 40000 && /^\/api\/(status|live)$/.test(p)) return true;
    if (port === 9153) {
      if (post && p === '/api/files/open') { await read(q); return send(404, { ok: false, say: 'That isn’t on the Mac any more.' }, 400); }
      if (p === '/api/files/list' && /Receipts/.test(u.searchParams.get('path') || '')) return send(404, { error: 'That folder isn’t there any more.', gone: true }, 300);
      if (post && p === '/api/mac/audio/select') { await read(q); return send(404, { ok: false, say: 'That speaker isn’t paired with the Mac any more.' }, 400); }
      if (post && p === '/api/mac/startup/action') { await read(q); return send(403, { error: 'Needs admin: run it on the Mac.' }, 400); }
    }
    if (port === 9154 && p === '/api/term') {
      if (post) { const j = await read(q); if (j.text) { st.typed = j.text; console.log('typed into the session:', j.text); } return true; }
      return send(200, { running: true, text: '╭─ Claude Code ─╮\n\n⏺ Updated widget.swift\n' + (st.typed ? `\n> ${st.typed}\n\n⏺ On it.\n` : '\n>\n') });
    }
    if (port === 9155 && t > 12 && t < 20) return send(502, '');
    if (port === 9155 && t >= 20 && t < 60) return send(403, 'Open this through Tailscale, signed in as the Mac owner.');
    if (port === 9156) {
      if (p === '/api/ios-apple' || p === '/api/ios-delivery') return send(404, 'Not here.');
      if (p === '/api/status') { const m = JSON.parse(status()); m.iosApps = { ...m.iosApps, reachable: false, apple: { state: 'expired', blocks: 'Kite', step: 'idle' }, apps: [...m.iosApps.apps, { file: 'Kite.ipa', name: 'Kite', version: '3.3', build: '33', phoneBuild: '32', installedAt: now - 9e8, expires: now + 9e9, state: 'waiting', message: '', own: true, ota: '' }] }; return send(200, m); }
    }
    if (port === 9157 && p === '/api/mac/updates') {
      if (u.searchParams.has('check') && !st.asked) { st.asked = now; console.log('Software Update asked'); }
      const checking = !!st.asked && now - st.asked < 5000;
      return send(200, { t: now, macos: { current: '26.7.2 (25G332)', checkedAt: st.asked && !checking ? st.asked + 5000 : now - 7200e3, checking, pending: [], error: null, autoInstall: false, risk: 'A macOS update removes the OpenCore root patches. Updates go through the macOS tab, which patches again after.' },
        oclp: { installed: '3.0.0', latest: '3.0.0', newer: false, patches: 'HEALTHY', healthy: true }, brew: null, apps: [{ name: 'Tailscale', installed: '1.104.4', how: 'Updates itself' }] }, 200);
    }
    return false;
  };
  for (const port of [9151, 9152, 9153, 9154, 9155, 9156, 9157]) {
    http.createServer(async (q, s) => { if (!(await scene(q, s, port))) ordinary(q, s); }).listen(port, '127.0.0.1').on('upgrade', upgrade);
  }
};
