// Writes the pushes for the island check into a folder, made by the bridge's own code (bridge-island.js) from a status
// like the one on 2026-11-29 08:26Z (a YouTube video with a 70+ character name, its still as the cover):
//   start.json      the bridge's push-to-start, exactly
//   upd-bridge.json the bridge's update for the same reading (its title cut by JS slice: "... | Th")
//   upd-app.json    the same reading as the app puts it on the card (title clipped to 69 + "…", the cover as HEIC)
//   upd-paused.json the bridge's update once paused
//   upd-lone.json   the bridge's update when its 70-unit cut lands inside an emoji (a lone surrogate in the JSON)
//   end.json        the bridge's end
// Usage: node mk.js <out dir> <thumb url> <heic file>
const fs = require('fs'), path = require('path');
const m = require('./bridge-island.js');
(async () => {
  const [out, thumbUrl, heicFile] = process.argv.slice(2);
  const now = Date.now(), nowSec = Math.floor(now / 1000);
  const title = 'Trump Has THANKSGIVING FROM HELL As US Air Force CYBER-ATTACKED!! | The Kyle Kulinski Show';
  const status = (playing, desc) => ({ online: true, app: 'com.google.android.youtube.tv', screen: 'on', airplay: { active: false },
    session: { pkg: 'com.google.android.youtube.tv', playing, description: desc || [title, 'Secular Talk'], position: 140000, sampledAt: now, duration: 1847000, art: thumbUrl } });
  const make = async (v) => {
    const found = m.islandState(v, now), st = found.state;
    const art = await m.islandThumb(found.art);
    if (art) { st.art = art; st.artKey = found.art.slice(0, 600); }
    return st;
  };
  const update = st => ({ aps: { timestamp: nowSec, event: 'update', 'stale-date': m.islandStale(st, nowSec), 'content-state': st } });
  const write = (name, p) => { const s = JSON.stringify(p); fs.writeFileSync(path.join(out, name), s); console.log(name, Buffer.byteLength(s), 'bytes'); };
  const st = await make(status(true));
  if (!st.art) throw new Error('no cover made');
  write('start.json', m.islandStartPayload(st, nowSec));
  write('upd-bridge.json', update(st));
  const app = { ...st, title: title.slice(0, 69) + '…', art: fs.readFileSync(heicFile).toString('base64') };
  write('upd-app.json', update(app));
  write('upd-paused.json', update(await make(status(false))));
  // A channel name whose 70th UTF-16 unit is the first half of an emoji: what cut() makes of it.
  const channel = 'Secular Talk Radio with Kyle Kulinski, live every weekday'.padEnd(69, '!') + '🎙 more';
  const lone = await make(status(true, [title, channel]));
  console.log('lone subtitle ends', JSON.stringify(lone.subtitle.slice(-3)));
  write('upd-lone.json', update(lone));
  write('end.json', { aps: { timestamp: nowSec + 1, event: 'end', 'dismissal-date': nowSec + 1, 'content-state': { ...st, playing: false } } });
})().catch(e => { console.error(e); process.exit(1); });
