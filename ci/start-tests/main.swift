import Foundation

// Round 35, from the logic review of round 34: the start as the app really makes it (extract.py), against a Mac and a TV
// that do what the review describes. What is counted is what reaches the Mac: a send that is no `again` is a start.
// The one rule over the others: a throw of his is never refused.
setvbuf(stdout, nil, _IOLBF, 0)
@MainActor var failed = 0, passed = 0
@MainActor func check(_ ok: Bool, _ what: String) { if ok { passed += 1 } else { failed += 1; print("FAIL " + what) } }
typealias Step = (Send, TVBridge.Say) async throws -> [String: Any]
let lost = URLError(.networkConnectionLost), no: Double = -1
let heat = MediaItem(title: "Heat", id: "tt7654320")
@MainActor func film(playing: Bool, file: String? = nil) -> TVStatus.Session {
    .init(playing: playing, description: ["Heat"], position: 1_800_000, duration: 10_200_000, sampledAt: Date().timeIntervalSince1970 * 1000 + 60_000, streamFile: file)
}
@MainActor func world(_ session: TVStatus.Session? = nil) -> TVModel {
    let m = TVModel(); TVModel.current = m
    TVBridge.tv = TVStatus(session: session); TVBridge.sends = []; TVBridge.saysGot = true
    NextUp.shared.series = nil; NextUp.metas = [:]; PlayedStream.files = [:]
    return m
}
@MainActor var starts: Int { TVBridge.sends.filter { !$0.again }.count }
let s0 = StremioStream(token: "s0", description: "Heat.1080p.A"), s1 = StremioStream(token: "s1", description: "Heat.1080p.B")
@MainActor func run(_ m: TVModel, ago: Double = 0, again: Bool = false, byHand: Bool = true, stream: StremioStream = s0, switching: Bool = false, _ a: @escaping Step) async {
    TVBridge.answer = a
    // Any throw that is asked about again is asked by the app itself; `ago` puts his throw that far back.
    #if OLD
    m.startStream(item: heat, stream: stream, list: [s0, s1], receipt: ["id": "flick-1"], velocity: .zero, again: again, thrownAt: Date().addingTimeInterval(-ago), byHand: byHand)
    #else
    m.startStream(item: heat, stream: stream, list: [s0, s1], receipt: ["id": "flick-1"], velocity: .zero, again: again, thrownAt: Date().addingTimeInterval(-ago), byHand: byHand, switching: switching)
    #endif
    await m.shelfStart?.value
}
func oldYes(_ agoMs: Double) -> [String: Any] { agoMs < 0 ? ["ok": true, "token": "s0", "again": true] : ["ok": true, "token": "s0", "again": true, "ago": agoMs] }

@MainActor func tests() async {
    // H1. Thrown, the phone put away, the film played and stopped (or paused) with the TV's own remote, the app opened 40 s
    // after the throw: the line is dead, and the Mac says the start it was asked about ended well, 37 s ago.
    for (what, on) in [("stopped", nil), ("paused", film(playing: false))] as [(String, TVStatus.Session?)] {
        for (mac, ms) in [("", 37_000.0), (", a Mac that doesn't say when", no)] {
            let m = world(on)
            await run(m, ago: 40) { s, say in
                say("got"); if s.n == 1 { say("player"); throw lost }
                say("playing"); return oldYes(ms)
            }
            check(starts == 1, "H1: a film he has \(what) is not put on again by the app coming back\(mac) (\(starts) starts)")
            check(!m.said.contains("landed"), "H1: and nothing is felt for it (\(what)\(mac))")
        }
    }
    do {
        let m = world(film(playing: true))
        await run(m, ago: 40) { s, say in say("got"); if s.n == 1 { say("player"); throw lost }; say("playing"); return oldYes(37_000) }
        check(starts == 1 && m.said == ["landed"], "H1: still playing as he comes back, it lands, once (\(m.said))")
    }
    do {
        let m = world(film(playing: true))
        await run(m) { s, say in say("got"); say("player"); say("playing"); TVBridge.tv.session = nil; throw lost }
        check(TVBridge.sends.count == 1, "H1: a line that goes after the film has played is the end of it: nothing is asked, nothing sent (\(TVBridge.sends.count) sends)")
    }
    do {
        // A rejoin follows a start; Back on the TV's remote has ended it meanwhile.
        let m = world()
        await run(m, ago: 12, again: true, byHand: false) { s, say in say("got"); if s.again { throw TVBridge.Reanswer(was: CancellationError(), ago: 2) }; return ["ok": true] }
        check(starts == 0, "H1: a rejoin that hears the start was called off starts nothing (\(starts) starts)")
    }
    // Never refused: his throw's first send lost, and the Mac's old answer is of an earlier throw of the same film.
    for (mac, ms) in [("", 60_000.0), (", a Mac that doesn't say when", no)] {
        let m = world()
        await run(m) { s, say in if s.n == 1 { throw lost }; say("got"); if s.again { say("playing"); return oldYes(ms) }; say("player"); say("playing"); return ["ok": true, "token": "s0"] }
        check(starts == 2 && m.said == ["landed"], "his throw, its first send lost, an earlier start of that film a minute ago\(mac): it is sent as itself and lands (\(TVBridge.sends.count) sends, \(m.said))")
    }
    for was in ["Stopped", "no answer"] {
        let m = world()
        await run(m) { s, say in if s.n == 1 { throw lost }; say("got"); if s.again { throw TVBridge.Reanswer(was: was == "Stopped" ? CancellationError() : TVBridge.TVDown(reason: "tv-no-answer"), ago: 60) }; say("playing"); return ["ok": true, "token": "s0"] }
        check(m.said == ["landed"], "his throw, its first send lost, an earlier one ended \(was) a minute ago: it is sent as itself (\(m.said))")
    }
    // "Try again" is his press: what ended before it is not its answer, also when its own line drops on the way.
    for drop in [false, true] {
        let m = world()
        await run(m, ago: 25, again: true) { s, say in
            if drop, s.n == 1 { throw lost }
            say("got"); if s.again { say("playing"); return oldYes(9_000) }; say("player"); say("playing"); return ["ok": true, "token": "s0"]
        }
        check(starts == 1 && m.said == ["landed"], "\"Try again\"\(drop ? ", its line dropped once," : "") over a start that ended before the press: one new start (\(starts), \(m.said))")
    }
    // H3. The Mac restarted in the middle: it knows nothing. The app says it has been heard; a Mac that is told so starts
    // nothing; the old one takes the question for the throw (a start).
    do {
        let m = world()
        await run(m) { s, say in
            say("got"); if s.n == 1 { say("sent"); throw lost }
            if s.body["heard"] as? Bool == true { throw TVBridge.Over() }
            TVBridge.sends.append(Send(n: 99, body: [:])); say("playing"); return ["ok": true, "token": "s0"]
        }
        check(starts == 1, "H3: a bridge restarted in the middle of a start gives one start (\(starts))")
        check(m.said == ["forgotten"], "H3: and what became of it is said, with the way on (\(m.said))")
    }
    do {
        let m = world()
        await run(m) { s, say in
            say("got"); if s.n == 1 { say("sent"); throw lost }
            Task { @MainActor in try? await Task.sleep(nanoseconds: 200_000_000); TVBridge.tv.session = film(playing: true) }
            throw TVBridge.Over()
        }
        check(m.said == ["landed"], "H3: the film coming up after all, it lands (\(m.said))")
    }
    do {
        let m = world()
        await run(m) { s, say in if s.n == 1 { throw lost }; say("got"); say("player"); say("playing"); return ["ok": true, "token": "s0"] }
        check(TVBridge.sends.last?.body["heard"] == nil && m.said == ["landed"], "never told it was heard when it wasn't: the throw goes through (\(m.said))")
    }
    // Hours later: nothing sent, and no word about a film that may have played.
    do {
        let m = world(); m.away = true
        await run(m, ago: 3 * 3600) { s, say in throw lost }
        check(TVBridge.sends.count == 1 && m.said == ["quiet"], "opened hours after a throw that was never heard: quiet (\(m.said))")
    }
    // H5. Another stream of the film that is on, through the throw's own door.
    #if !OLD
    func thrown(_ m: TVModel, _ s: StremioStream, picked: Bool) async { Thrower.sendStream(m, item: heat, stream: s, list: [s0, s1], velocity: .zero, picked: picked); await m.shelfStart?.value }
    #else
    func thrown(_ m: TVModel, _ s: StremioStream, picked: Bool) async { Thrower.sendStream(m, item: heat, stream: s, list: [s0, s1], velocity: .zero); await m.shelfStart?.value }
    #endif
    for playing in [true, false] {
        let m = world(film(playing: playing, file: "Heat.1080p.A"))
        TVBridge.answer = { s, say in say("got"); say("playing"); return ["ok": true, "token": "s1"] }
        await thrown(m, s1, picked: true)
        check(TVBridge.sends.first?.body["switch"] as? Bool == true, "H5: another stream of the film \(playing ? "playing" : "paused") goes, as a switch (\(TVBridge.sends.count) sends)")
    }
    do {
        let m = world(film(playing: true, file: "Heat.1080p.A"))
        await thrown(m, s0, picked: true)
        check(TVBridge.sends.isEmpty, "H5: the very stream that plays: nothing to send")
        #if !OLD
        let twin = StremioStream(token: "s2", description: s0.description)
        TVBridge.answer = { s, say in say("got"); say("playing"); return ["ok": true, "token": "s2"] }
        Thrower.sendStream(m, item: heat, stream: twin, list: [s0, twin], velocity: .zero, picked: true); await m.shelfStart?.value
        check(TVBridge.sends.count == 1, "H5: the same file name from another add-on, chosen by him, goes")
        #endif
        let m2 = world(film(playing: true))
        await thrown(m2, s1, picked: false)
        check(TVBridge.sends.isEmpty, "H5: a stream the page ticked by itself never replaces the one playing")
        let m3 = world(film(playing: true))
        TVBridge.answer = { s, say in say("got"); say("playing"); return ["ok": true, "token": "s1"] }
        await thrown(m3, s1, picked: true)
        check(TVBridge.sends.count == 1, "H5: put on at the TV, no file named: the stream he chooses goes")
    }
    do {
        // The reading in hand names Heat all along: only the Mac's word lands a switch.
        let m = world(film(playing: true, file: "Heat.1080p.A"))
        var st = TVModel.Starting(title: "Heat", token: "s1"); st.since = Date().addingTimeInterval(-3); st.switching = true
        check(!m.names(TVBridge.tv, st), "H5: a reading of the film doesn't land another stream of it")
        st.landed = true
        check(m.names(TVBridge.tv, st), "H5: landed on the Mac's word, the reading takes over")
    }
    // H2. The TV has gone on to E3; the show's looked-up episode is still E2. Everything asked of the reading says E3.
    do {
        let m = world(.init(playing: true, description: ["Sample Show", "x"], show: "Sample Show", season: 1, episode: 3))
        let eps = (1...4).map { StremioEpisode(id: "tt1234567:1:\($0)", season: 1, episode: $0, name: "Episode \($0)", thumb: "") }
        let meta = StremioMeta(episodes: eps); NextUp.metas["tt1234567"] = meta
        NextUp.shared.series = .init(imdb: "tt1234567", title: "Sample Show", art: "", current: "tt1234567:1:2")
        func ep(_ n: Int) -> MediaItem { MediaItem(title: "Sample Show", id: NextUp.link("tt1234567", "tt1234567:1:\(n)"), kind: "series") }
        check(m.isOnTV(ep(3), .stremio), "H2: E3 is on, by the reading")
        check(!m.isOnTV(ep(2), .stremio), "H2: E2 is not, whatever the looked-up series still says")
        check(TitleState.episodeOnTV(item: ep(1), meta: meta, model: m)?.episode == 3, "H2: the page follows to E3, not to the one before")
        // The other way round: E3 thrown over E2 and landed; the lookup still at E2 or gone ahead.
        NextUp.shared.series = nil
        check(m.isOnTV(ep(3), .stremio), "H2: with the show not looked up")
        // No season and episode in the reading: the looked-up series is all there is.
        TVBridge.tv.session?.season = nil; TVBridge.tv.session?.episode = nil
        NextUp.shared.series = .init(imdb: "tt1234567", title: "Sample Show", art: "", current: "tt1234567:1:2")
        check(m.isOnTV(ep(2), .stremio) && !m.isOnTV(ep(3), .stremio), "H2: a reading with no number goes by the series")
        // Another show of the same name's list is no word on this one.
        TVBridge.tv.session = .init(description: ["Another Show"], show: "Another Show", season: 1, episode: 3); NextUp.shared.series = nil
        check(!m.isOnTV(ep(3), .stremio), "H2: another show's S1 E3 is not this one's")
        // One episode marked, never two: the Mac's word that this session is E2 marks E2 alone.
        NextUp.shared.series = .init(imdb: "tt1234567", title: "Sample Show", art: "", current: "tt1234567:1:3")
        TVBridge.tv.session = .init(description: ["Sample Show"], show: "Sample Show", season: 1, episode: 3)
        m.heardAs = ("tt1234567", "tt1234567:1:2", TVModel.mark(TVBridge.tv.session!))
        check((1...4).filter { m.isOnTV(ep($0), .stremio) }.count == 1, "H2: one episode is marked as playing, never two")
        TVBridge.tv.session?.season = nil; TVBridge.tv.session?.episode = nil
        check(m.isOnTV(ep(2), .stremio) && !m.isOnTV(ep(3), .stremio), "H2: with no number in the reading, the Mac's word for the session stands, for that one alone")
        m.heardAs = nil
        // S1 E12's start is not named by a reading of S1 E1.
        TVBridge.tv.session = .init(description: ["Sample Show"], sampledAt: Date().timeIntervalSince1970 * 1000 + 9000, show: "Sample Show", season: 1, episode: 1)
        var st = TVModel.Starting(title: "Sample Show", line: "S1 E12", token: "s0"); st.landed = true
        check(!m.names(TVBridge.tv, st), "H2: S1 E1 on the TV doesn't name a throw of S1 E12")
    }
    // An episode the show's list lacks: the one he chose, never the one playing.
    do {
        let m = world(.init(playing: true, description: ["The Bear"], show: "The Bear", season: 2, episode: 3))
        let meta = StremioMeta(episodes: (1...10).map { StremioEpisode(id: "tt14452776:2:\($0)", season: 2, episode: $0, name: "", thumb: "") })
        let e = TitleState.resumeEpisode(item: MediaItem(title: "The Bear", id: NextUp.link("tt14452776", "tt14452776:2:15"), kind: "series"), meta: meta, model: m, chosen: true)
        check(e?.id == "tt14452776:2:15", "a chosen S2 E15 the list lacks stays S2 E15 (\(e?.id ?? "none"))")
        TVBridge.tv.session?.episode = 15
        let on = TitleState.episodeOnTV(item: MediaItem(title: "The Bear", id: "tt14452776", kind: "series"), meta: meta, model: m)
        check(on?.episode == 15, "and playing on the TV, it is the one the page is on (\(on.map { "\($0.episode)" } ?? "none"))")
    }
    // H6. The failure's words, changed by the first reading that comes after them.
    #if !OLD
    do {
        func words(_ s: TVStatus, readAfter: Bool = true, why: String = TVModel.unreachedWord) -> String? {
            let m = world(); TVBridge.tv = s
            var st = TVModel.Starting(title: "Heat", token: "s0"); st.failed = true; st.note = why; st.againWhy = why
            m.starting = st; m.failure = (UUID(), Date()); m.tvReadAt = Date().addingTimeInterval(readAfter ? 1 : -1)
            m.settleFailure(s); return m.starting?.note
        }
        check(words(TVStatus()) == TVModel.lostWord, "H6: the TV answers and isn't starting it: it didn't reach the TV")
        check(words(TVStatus(), readAfter: false) == TVModel.unreachedWord, "H6: not on a reading from before the failure")
        check(words(TVStatus(starting: .init(imdb: "tt7654320"))) == TVModel.unreachedWord, "H6: the Mac is starting it: followed, not judged")
        check(words(TVStatus(lastStart: .init(result: "That stream didn’t start.", token: "s0", at: Date().timeIntervalSince1970 * 1000 + 500))) == "Didn’t start", "H6: it had it, and it ended: didn't start")
        check(words(TVStatus(online: false)) == TVModel.unreachedWord, "H6: the Mac answers and the TV doesn't: still so")
        check(words(TVStatus(), why: "Lost touch with the TV") == "Lost touch with the TV", "H6: only the words that have stopped being true change")
    }
    #else
    check(false, "H6: the failure's words don't change when the TV answers")
    #endif
}
Task { @MainActor in await tests(); print("\(passed) checks passed, \(failed) failed"); exit(failed == 0 ? 0 : 1) }
RunLoop.main.run()
