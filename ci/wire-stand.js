// The stand-in Mac for the wire's own connections (ci/link-tests.swift `lanes`): HTTP/2 with a certificate of its own, as
// Tailscale serves the dashboard, so everything a lane asks shares one connection. `node ci/wire-stand.js`, ports:
//   9131  alive but slow: the first look at the status takes 5 s, the storage 6 s; the pulse at once
//   9132  the first connection is dead: nothing on it is ever answered; later ones answer at once
//   9133  the first connection is cut after 0.4 s with whatever is out on it; later ones answer in 0.4 s
// /count?PATH says how often PATH was asked.
const http2 = require('http2'), fs = require('fs'), os = require('os'), path = require('path');
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'wire-')), key = path.join(dir, 'k'), cert = path.join(dir, 'c');
require('child_process').execFileSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', key, '-out', cert, '-days', '2', '-subj', '/CN=127.0.0.1'], { stdio: 'ignore' });
const tls = { key: fs.readFileSync(key), cert: fs.readFileSync(cert) };
fs.rmSync(dir, { recursive: true });
for (const port of [9131, 9132, 9133]) {
  const asks = {}, born = new WeakMap(); let sessions = 0;
  const s = http2.createSecureServer(tls);
  s.on('session', k => { born.set(k, ++sessions); k.on('error', () => {}); if (port === 9133 && sessions === 1) setTimeout(() => k.destroy(), 400); });
  s.on('stream', (st, h) => {
    const p = h[':path'], n = born.get(st.session); st.on('error', () => {});
    const say = (b, ms = 0) => setTimeout(() => { if (st.destroyed) return; st.respond({ ':status': 200 }); st.end(b); }, ms);
    if (p.startsWith('/count?')) return say(String(asks[p.slice(7)] || 0));
    asks[p] = (asks[p] || 0) + 1;
    if (port === 9132 && n === 1) return;
    if (port === 9133) return say('{}', 400 + (n === 1 ? 5000 : 0));
    if (port === 9131 && p === '/api/status' && asks[p] === 1) return say('{}', 5000);
    if (port === 9131 && p === '/api/mac/storage') return say('{}', 6000);
    say('{}');
  });
  s.on('error', e => { console.error(String(e)); process.exit(1); });
  s.listen(port, '127.0.0.1');
}
console.log('ready');
