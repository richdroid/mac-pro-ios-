import Foundation
import Combine

var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String) { if ok { passed += 1 } else { failed += 1; print("FAILED: " + what) } }

// The show's page as the TV comes back.
@MainActor func page() async {
    let m = TVModel(), cache = StreamCache.shared
    func back(_ set: (TitleState) -> Void) async -> TitleState { let s = TitleState(); cache.asks = []; set(s); s.backInReach(m); await pause(0.5); return s }
    cache.answer = [StremioStream(token: "s0")]
    var s = await back { $0.note = (TVModel.unreachedWord, Date()); $0.noStreams = true; $0.streamsUnreachable = true }
    check(s.note == nil, "page: \"Can't reach the TV\" goes as the TV is back")
    check(cache.asks == [true] && s.streams.count == 1 && !s.noStreams, "page: streams it couldn't ask for are asked for afresh, once, and come (\(cache.asks))")
    s = await back { $0.note = ("That stream didn’t start", Date()); $0.noStreams = true }
    check(s.note != nil && cache.asks.isEmpty, "page: another note stays, and \"No streams found\" is an answer: not asked again")
    s = await back { $0.streams = [StremioStream(token: "s1")] }
    check(cache.asks.isEmpty && s.streams.first?.token == "s1", "page: streams that are there are left alone")
    s = await back { $0.meta = nil; $0.episodesFailed = true }
    check(s.episodeAsks == 1, "page: episodes it couldn't get are asked for")
    s = await back { $0.meta = nil; $0.episodesFailed = true; $0.episodesEmpty = true }
    check(s.episodeAsks == 0, "page: a show with none listed is not")
}
// The song's clock: Next and Pause with the TV in doubt, then found to be out.
@MainActor func song() async {
    func song(_ doubted: Bool) -> Song { let m = Song(); m.world.doubted = doubted; m.world.music = .init(title: "First Light", playing: true, position: 10_000, duration: 200_000, sampledAt: Date().timeIntervalSince1970 * 1000); return m }
    func at(_ m: Song) -> Double { let b = m.barMusic(m.world.music); return (b.playing ? b.position + Date().timeIntervalSince1970 * 1000 - b.sampledAt : b.position) / 1000 }
    func sung(_ m: Song) -> Double { (m.world.music.position + Date().timeIntervalSince1970 * 1000 - m.world.music.sampledAt) / 1000 }
    func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.12 }
    func out(_ m: Song) { m.world.out = true; m.screenFollows() }
    var m = song(false); _ = m.holdSkip(); check(at(m) == 0, "clock: Next with the TV well: at the start of the next song")
    m = song(true); await pause(0.3); let then = sung(m); _ = m.holdSkip(); let was = at(m)
    check(near(was, then), "clock: Next with the TV in doubt: it stops where it was (\(was))")
    await pause(0.8); check(at(m) == was, "clock: and stands (\(at(m)))")
    m.skipping = nil; out(m); check(near(at(m), was), "clock: the TV found to be out: still there, no leap (\(at(m)))")
    await pause(0.3); check(near(at(m), was), "clock: and stands while it is out (\(at(m)))")
    m = song(false); await pause(0.2); let press = sung(m); m.playHeld = (false, Date()); await pause(0.8); let held = at(m); m.playHeld = nil; out(m)
    check(near(at(m), held) && near(held, press), "clock: Pause unanswered, the TV out: it stands where it stood (\(held), \(at(m)))")
    m = song(false); m.playHeld = (false, Date()); m.playHeld = nil; await pause(0.8); let gone = sung(m); out(m)
    check(near(at(m), gone), "clock: a press long answered has no say in it (\(at(m)))")
    m.world.out = false; m.screenFollows(); await pause(0.2); check(near(at(m), sung(m)), "clock: back, it runs with the song (\(at(m)))")
    // The words stand with it.
    let w = Words(); var d = MusicDetail(); d.playing = true; d.synced = true; d.askedAt = Date().timeIntervalSince1970 * 1000
    d.lines = (0..<5).map { .init(id: $0, start: Double($0) * 200, end: 0, text: "line") }; w.detail = d
    w.settle(); let line = w.line; w.held = true; await pause(0.5); w.settle()
    check(w.line == line && w.untilNext() == nil, "lyrics: out of reach, they stand (\(line), \(w.line))")
    w.held = false; w.settle(); check(w.line > line, "lyrics: back, they are where the song is")
}
// Watch with nothing kept, the Mac silent, and then there.
@MainActor func watch() async {
    let home = BrowseStore.shared(.stremio), shelves = BrowseStore.discover("movie")
    TVBridge.silent = true; await shelves.load(); check(shelves.failed && !shelves.loading, "watch: silence is said")
    var seen: [Bool] = []; let eye = shelves.$failed.sink { seen.append($0) }
    let again = Task { await shelves.load() }; await pause(0.1); check(shelves.loading && shelves.failed, "watch: asked again, its words stand"); await again.value
    check(!seen.contains(false), "watch: they never blink")
    shelves.genre = "Drama"; let other = Task { await shelves.load() }; await pause(0.1); check(!shelves.failed, "watch: something else asked: a wait like any other"); await other.value; shelves.genre = ""
    // Two asks still out on the silence as the Mac comes back.
    let l1 = Task { await home.loadHome() }, l2 = Task { await shelves.load() }; await pause(0.1)
    TVBridge.silent = false; let t = Date(); WatchFresh.back()
    while home.rows.isEmpty || shelves.rows.isEmpty, Date().timeIntervalSince(t) < 3 { await pause(0.01) }
    check(Date().timeIntervalSince(t) < 0.3, "watch: the Mac back, its rows come by themselves, not after the old asks (\(Date().timeIntervalSince(t)))")
    check(!shelves.failed, "watch: and the words go"); await l1.value; await l2.value
    check(!shelves.rows.isEmpty && !home.rows.isEmpty && !shelves.failed && !home.failed, "watch: the old asks' silence, coming after, takes nothing away")
    TVBridge.asks = []; WatchFresh.back(); await pause(0.2); check(TVBridge.asks.isEmpty, "watch: rows there and fresh: nothing is asked (\(TVBridge.asks))")
    eye.cancel()
}
await page(); await song(); await watch()
print("\(passed) checks passed, \(failed) failed"); exit(failed == 0 ? 0 : 1)
