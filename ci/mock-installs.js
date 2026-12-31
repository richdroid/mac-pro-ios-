// The apps he added, one trouble a port (12-23), for ci/installs-films.sh: made-up apps on the stand-in Mac. iOS's own
// installer isn't on a simulator, so the app is launched with -pretendInstaller YES and the Mac here plays its fetches.
//   9141 away, never seen on the phone, a signed copy ready      9142 Apple's sign-in ended: one app waits, one is ready without its widgets
//   9143 turned down, and Apple out of reach                     9144 an update in place, seen on the phone at the end
//   9145 away: a download that stops, one that never starts      9146 the Mac before 12-23, which can't say any of this
const http = require('http'), crypto = require('crypto');
module.exports = (routes, status, screen) => {
  const link = n => `itms-services://?action=download-manifest&url=https%3A%2F%2Fmac-pro.example.ts.net%2Fota%2F${n}.plist`;
  const app = (name, build, had, o = {}) => ({ file: name + '.ipa', name, version: o.version || '2.' + build % 10, build, phoneBuild: had, installedAt: had ? Date.now() - 20 * 864e5 : 0, expires: had ? Date.now() + 340 * 864e5 : 0, state: 'waiting', message: '', own: true, ota: link(name), notes: [], builtAt: Date.now() - 36e5, sign: { state: 'ready', say: '', left: [] }, ...o });
  const serve = (port, make) => {
    const w = { taps: {}, at: {}, apple: null, ways: {}, tries: {} };
    http.createServer((q, s) => {
      const u = new URL(q.url, 'http://x'), send = (c, o) => { s.writeHead(c, { 'content-type': 'application/json' }); s.end(JSON.stringify(o)); }, file = u.searchParams.get('file') || '';
      if (u.pathname === '/from-now') { Object.assign(w, { taps: {}, at: {}, apple: null, ways: {}, tries: {} }); return s.end(); }
      const scene = make(w);
      if (u.pathname === '/api/status') { const m = JSON.parse(status()); const a = scene.apps(); m.iosApps = { ...m.iosApps, reachable: !!scene.reachable, via: '', apps: [...m.iosApps.apps, ...a], ...(scene.apple ? { apple: scene.apple() } : {}) }; return send(200, m); }
      if (u.pathname === '/api/ios-delivery') { if (!scene.way) return send(404, {}); w.ways[file] ||= Date.now(); const v = scene.way(file, (Date.now() - w.ways[file]) / 1000); if (v.over) delete w.ways[file]; return send(200, { state: v.state, ago: v.state === 'none' ? 0 : 500, got: v.got || 0, size: 48e6 }); }
      if (u.pathname === '/api/ios-apple') return send(200, scene.apple ? scene.apple() : { state: 'ok' });
      if (u.pathname === '/api/seal') return send(200, { jwk: keys.publicKey.export({ format: 'jwk' }), nonce: 'n' });
      const act = u.pathname.match(/^\/api\/action\/(ios-[a-z]+)$/);
      if (q.method === 'POST' && act) { let b = ''; q.on('data', c => { b += c; }); q.on('end', () => { let j = {}; try { j = JSON.parse(b); } catch {} if (j.sealed) j.secret = JSON.parse(crypto.privateDecrypt({ key: keys.privateKey, oaepHash: 'sha256', padding: crypto.constants.RSA_PKCS1_OAEP_PADDING }, Buffer.from(j.sealed, 'base64')).toString()).secret; const r = scene.act ? scene.act(act[1], j) : null; send(r && r.error ? 500 : 200, r || { ok: true }); }); return; }
      return routes(q, s, status);
    }).listen(port, '127.0.0.1').on('upgrade', (q, k) => screen(q, k));
  };
  const keys = crypto.generateKeyPairSync('rsa', { modulusLength: 2048 });
  // Asked at once, taken after 2 s, 48 MB in `secs`.
  const good = (t, secs = 6) => t < 2 ? { state: 'asked' } : t < 2 + secs ? { state: 'taking', got: 48e6 * (t - 2) / secs } : { state: 'sent', over: true };
  const sent = (w, f, a) => (w.at[f] ? { ...a, phoneBuild: a.build, installedAt: w.at[f], expires: Date.now() + 340 * 864e5, state: 'current', sentAt: w.at[f] } : a);
  const track = (w, f, v) => { if (v.state === 'sent') w.at[f] ||= Date.now(); return v; };
  const ok = () => ({ state: 'ok', since: 0, blocks: '', step: 'idle', say: '' });

  serve(9141, w => ({ apple: ok, apps: () => [sent(w, 'Lantern.ipa', app('Lantern', '31', '', { state: 'unknown' }))], way: (f, t) => track(w, f, good(t)) }));
  serve(9142, w => {
    const step = () => { const a = w.apple; if (!a) return 'idle'; const t = Date.now() - a.at; return a.kind === 'login' ? (t < 2000 ? 'working' : a.bad ? 'failed' : 'code') : t < 2500 ? 'working' : 'idle'; };
    const done = () => w.apple && w.apple.kind === 'code' && step() === 'idle', since = () => Date.now() - w.apple.at;
    return { apple: () => (done() ? ok() : { state: 'expired', since: 1, blocks: 'Pebble', step: step(), say: step() === 'failed' ? 'Apple didn’t take that email or password.' : '' }),
      apps: () => [app('Lantern', '31', '24', { sign: { state: 'ready', say: '', left: done() && since() > 8000 ? [] : ['Widgets'] } }),
        app('Pebble', '161', '160', done() ? (since() > 7000 ? {} : { ota: '', sign: { state: 'working', say: 'Getting it ready…', left: [] } }) : { ota: '', sign: { state: 'signin', say: 'Sign in to Apple again to get Pebble ready.', left: [] } })],
      // The first password is turned down, the next one goes through to the code.
      act: (n, j) => { if (n === 'ios-login') { w.tries.login = (w.tries.login || 0) + 1; w.apple = { kind: 'login', at: Date.now(), bad: w.tries.login === 1 }; } if (n === 'ios-code') w.apple = { kind: j.secret === 'sms' ? 'login' : 'code', at: Date.now() }; return { ok: true }; } };
  });
  serve(9143, w => ({ apple: ok, way: (f, t) => track(w, f, good(t)),
    apps: () => { const t = Date.now() - (w.taps.Pebble || 0), p = !w.taps.Pebble ? { state: 'failed', say: 'Apple turned this app down.', left: [] } : t < 5000 ? { state: 'working', say: 'Getting it ready…', left: [] } : { state: 'ready', say: '', left: [] };
      return [sent(w, 'Pebble.ipa', app('Pebble', '161', '160', { ota: p.state === 'ready' ? link('Pebble') : '', sign: p })), app('Kite', '33', '', { ota: '', sign: { state: 'waiting', say: 'The Mac can’t reach Apple right now.', nextAt: Date.now() + 12 * 60e3, left: [] } })]; },
    act: (n, j) => { if (n === 'ios-presign') w.taps[String(j.file).replace('.ipa', '')] = Date.now(); return { ok: true }; } }));
  serve(9144, w => ({ apple: ok, way: (f, t) => track(w, f, good(t, 9)), get reachable() { return !!w.at['Lantern.ipa'] && Date.now() - w.at['Lantern.ipa'] > 12000; },
    apps: () => { const a = sent(w, 'Lantern.ipa', app('Lantern', '31', '24', { notes: ['Opens the night sky you left', 'Widgets for the Lock Screen'] })); if (w.at['Lantern.ipa'] && Date.now() - w.at['Lantern.ipa'] > 12000) delete a.sentAt; return [a]; } }));
  serve(9145, w => ({ apple: ok, apps: () => [sent(w, 'Lantern.ipa', app('Lantern', '31', '24')), app('Kite', '33', '32')],
    // Lantern stops part way the first time and goes through the second; Kite never reaches the Mac.
    way: (f, t) => { if (f !== 'Lantern.ipa') return { state: 'none' }; if (w.tries.stopped) return track(w, f, good(t)); if (t < 6) return good(t, 9); w.tries.stopped = true; return { state: 'stopped', got: 21e6, over: true }; } }));
  serve(9146, () => ({ apps: () => [app('Lantern', '31', '24', { sign: undefined }), app('Kite', '33', '32', { sign: undefined, ota: '' })] }));
};
