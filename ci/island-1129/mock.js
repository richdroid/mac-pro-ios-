// A stand-in Mac for the island check: the cover, a TV playing the same YouTube video, and every request logged
// (so a press on the card shows up as POST /api/tv/key). Usage: node mock.js <port> <log file>
const http = require('http'), fs = require('fs'), path = require('path');
const [port, logFile] = process.argv.slice(2);
const started = Date.now();
let playing = true, channel = 'Secular Talk';
http.createServer((q, s) => {
  let body = '';
  q.on('data', d => body += d);
  q.on('end', () => {
    fs.appendFileSync(logFile, `${new Date().toISOString()} ${q.method} ${q.url} ${body.slice(0, 300)}\n`);
    if (q.url.startsWith('/thumb.jpg')) { s.setHeader('content-type', 'image/jpeg'); return s.end(fs.readFileSync(path.join(__dirname, 'thumb.jpg'))); }
    s.setHeader('content-type', 'application/json');
    // A new line under the name on demand, so the app has a change to put on the card.
    if (q.url.startsWith('/mock/next')) channel = channel === 'Secular Talk' ? 'Secular Talk Live' : 'Secular Talk';
    if (q.url.startsWith('/api/tv/key')) { try { const k = JSON.parse(body).key; if (k === 'pause') playing = false; if (k === 'resume' || k === 'play') playing = true; } catch {} }
    if (q.url.startsWith('/api/tv/status')) return s.end(JSON.stringify({ online: true, app: 'com.google.android.youtube.tv', screen: 'on', airplay: { active: false, kind: '', playing: false, title: '', artist: '', handoff: '' },
      session: { pkg: 'com.google.android.youtube.tv', playing, description: ['Trump Has THANKSGIVING FROM HELL As US Air Force CYBER-ATTACKED!! | The Kyle Kulinski Show', channel],
        position: 140000 + (playing ? Date.now() - started : 0), sampledAt: Date.now(), duration: 1847000, art: `http://127.0.0.1:${port}/thumb.jpg` } }));
    s.end(JSON.stringify({ ok: true, live: true }));
  });
}).listen(Number(port), '0.0.0.0');
