// The Mac bridge's own island code, copied verbatim from mac-dash/tv.js (<island-state> block and islandThumb), so the
// simulator gets exactly the payloads the bridge pushes.
const fs = require("fs"), path = require("path"), os = require("os"), { execFile } = require("child_process");
// <island-state>
// --- The card kept live by push (2026-11-10): with the app closed, the title, play/pause and the bar's place still follow
// the TV. Which state, exactly as the app's own TVIsland.state() chooses it: nothing during AirPlay or with the TV
// offline; Mint's song when there's no session or the session is Mint's, and it plays or Mint is in front; otherwise
// the session, if it's Stremio's or YouTube's; never a sleeping TV that isn't playing, nor a paused player no longer in
// front. Times in a content-state are seconds since 2001-01-01, as ActivityKit reads a Date.
const APPLE_EPOCH = 978307200;
const ISLAND_APPS = { 'com.stremio.one': 'Stremio', 'com.google.android.youtube.tv': 'YouTube' };
const ISLAND_MINT = 'com.codex.musicwebtv';
function islandState(v, now = Date.now()) {
  if (!v || !v.online || (v.airplay && v.airplay.active)) return null;
  const cut = t => String(t || '').slice(0, 70);
  const timed = (st, position, sampledAt, duration) => {
    if (!Number.isFinite(position) || !(duration > 1000)) return st;
    const since = sampledAt ? Math.max(0, now - sampledAt) : 0;
    const at = Math.min(position + (st.playing ? since : 0), duration) / 1000, length = duration / 1000;
    st.length = Math.round(length * 10) / 10; st.progress = Math.round(at / length * 10000) / 10000;
    if (st.playing) { st.start = Math.round((now / 1000 - at - APPLE_EPOCH) * 10) / 10; st.end = Math.round((st.start + length) * 10) / 10; }
    return st;
  };
  const m = v.music, s = v.session;
  if (m && (!s || s.pkg === ISLAND_MINT) && (m.playing || v.app === ISLAND_MINT) && !(v.screen === 'asleep' && !m.playing)) {
    const st = timed({ title: cut(m.title || 'Mint'), subtitle: cut(m.artist), app: 'Mint', playing: !!m.playing }, m.position, m.sampledAt, m.duration);
    return { state: st, art: m.art || '' };
  }
  if (!s || !ISLAND_APPS[s.pkg]) return null;
  if (v.screen === 'asleep' && !s.playing) return null;
  if (!s.playing && v.app !== s.pkg) return null;
  const d = Array.isArray(s.description) ? s.description : [];
  const title = cut(s.show || d[0] || ISLAND_APPS[s.pkg]);
  let subtitle = '';
  if (s.pkg === 'com.stremio.one') { if (s.season && s.episode) subtitle = `S${s.season} E${s.episode}` + (s.episodeTitle ? ` · ${s.episodeTitle}` : ''); }
  else subtitle = d[1] || '';
  const st = timed({ title, subtitle: cut(subtitle) === title ? '' : cut(subtitle), app: ISLAND_APPS[s.pkg], playing: !!s.playing }, s.position, s.sampledAt, s.duration);
  return { state: st, art: s.art || '' };
}
// Whether what would be sent differs enough from what the card last got to be worth a push, and how urgent it is:
// 10 for play/pause, a new title, or the place moved by more than 5 s (a seek); 5 for anything else; 0 for nothing.
function islandChange(was, next) {
  if (!was) return 10;
  if (was.playing !== next.playing || was.title !== next.title) return 10;
  const place = st => st.playing ? st.start : (st.progress != null && st.length ? st.progress * st.length : null);
  const a = place(was), b = place(next);
  if ((a == null) !== (b == null) || (a != null && Math.abs(a - b) > 5)) return 10;
  if (was.subtitle !== next.subtitle || (was.artKey || '') !== (next.artKey || '') || (was.length || 0) !== (next.length || 0) || !!was.next !== !!next.next) return 5;
  return 0;
}
// When the card should grey itself if no more pushes come, in unix seconds.
function islandStale(st, nowSec) {
  if (st.playing) return st.end != null ? Math.round(st.end + APPLE_EPOCH + 120) : nowSec + 900;
  return st.pausedSince != null ? Math.round(st.pausedSince + APPLE_EPOCH + 300) : nowSec + 300;
}
// --- Cards started from here (2026-11-16; Richard, 2026-11-14: "notifs still dont work nor does the dynamic island"):
// until now a card could only begin with the app open in front of him, so a film started from the TV's own remote, the
// home screen, or after a card had ended never reached the island. The app hands over its push-to-start token; this
// starts a card when the TV begins playing something the card covers, as the app's own would.
// Which of the card's players say they're playing, from `dumpsys media_session` (package= then its state=PlaybackState).
function islandPlayingPkgs(out) {
  const pkgs = [Object.keys(ISLAND_APPS), ISLAND_MINT].flat(), on = new Set();
  let pkg = '';
  for (const line of String(out || '').split('\n')) {
    const p = /^\s*package=(\S+)/.exec(line);
    if (p) { pkg = p[1]; continue; }
    if (/state=PlaybackState \{state=PLAYING/.test(line) && pkgs.includes(pkg)) on.add(pkg);
  }
  return [...on].sort().join(',');
}
// One step of when to start a card. A start is due only on an edge: something began playing after a reading where
// nothing the card covers was. So a card he swiped away mid-film, or one already up, is never put back while that film
// plays; a card the app made, or the app open in front of him (it makes its own), takes the edge too. `pending`: a card
// started here whose own token hasn't come back, so it can't be updated or ended; another start would stand a second
// card beside it. Asked again at most once a minute while the same players play and the reading has no card to give
// (AirPlay from the phone, a title not known yet).
function islandArmStep(arm, playing, { cardUp, phoneOpen, pending, now }) {
  if (cardUp || phoneOpen) return { arm: { ready: false, seen: '', tried: 0 }, ask: false };
  if (!playing) return { arm: { ready: true, seen: '', tried: 0 }, ask: false };
  if (!arm.ready || pending) return { arm, ask: false };
  if (playing === arm.seen && now - arm.tried < 60000) return { arm, ask: false };
  return { arm: { ready: true, seen: playing, tried: now }, ask: true };
}
// The whole push that starts a card. The alert is what Apple asks for with a start: it lights the phone and opens the
// island for a moment, without a sound (where there's no island, its words are the banner: the title over the line
// under it; never the app's name, which says what does the work rather than what's on: the 11-18 gate).
function islandStartPayload(st, nowSec) {
  return { aps: { timestamp: nowSec, event: 'start', 'content-state': st, 'attributes-type': 'TVIslandAttributes', attributes: {},
    'stale-date': islandStale(st, nowSec), 'relevance-score': 50,
    alert: { title: st.title, body: st.subtitle || '' } } };
}
// </island-state>
const islandThumbs = new Map();
async function islandThumb(address) {
  if (!/^https?:\/\//.test(address || '')) return null;
  if (islandThumbs.has(address)) return islandThumbs.get(address);
  let made = null;
  const dir = await fs.promises.mkdtemp(path.join(os.tmpdir(), 'island-')).catch(() => null);
  try {
    const r = dir && await fetch(address, { signal: AbortSignal.timeout(8000) });
    if (r && r.ok) {
      const src = path.join(dir, 'in'), out = path.join(dir, 'out.jpg');
      await fs.promises.writeFile(src, Buffer.from(await r.arrayBuffer()));
      for (const [px, q] of [[104, 55], [88, 50], [72, 45], [60, 40], [48, 35]]) {
        const ok = await new Promise(done => execFile('/usr/bin/sips', ['-Z', String(px), '-s', 'format', 'jpeg', '-s', 'formatOptions', String(q), src, '--out', out], { timeout: 10000 }, err => done(!err)));
        if (!ok) break;
        const bytes = await fs.promises.readFile(out).catch(() => null);
        if (bytes && bytes.length && bytes.length <= 2300) { made = bytes.toString('base64'); break; }
      }
    }
  } catch {}
  if (dir) fs.promises.rm(dir, { recursive: true, force: true }).catch(() => {});
  if (islandThumbs.size > 30) islandThumbs.delete(islandThumbs.keys().next().value);
  islandThumbs.set(address, made);
  return made;
}
module.exports = { islandState, islandStartPayload, islandStale, islandThumb, APPLE_EPOCH };
