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
    .init(playing: playing, description: ["Heat"], position: 1_800_000, duration: 10_200_000, streamFile: file)
}
@MainActor var keep: [TVModel] = []
@MainActor func world(_ session: TVStatus.Session? = nil) -> TVModel {
    let m = TVModel(); TVModel.current?.callOff(); TVModel.current = m; keep.append(m)
    TVBridge.tv = TVStatus(session: session); TVBridge.sends = []; TVBridge.saysGot = true; HandFeel.felt = []; HandLog.lines = []
    // The TV as it stood before he threw: read a moment ago.
    m.status = TVBridge.tv; if m.status?.session != nil { m.status?.session?.sampledAt = Date().timeIntervalSince1970 * 1000 - 500 }
    NextUp.shared.series = nil; NextUp.metas = [:]; PlayedStream.files = [:]
    return m
}
// How it ended for him: landed (once), the words on the lip, or nothing said at all.
@MainActor func out(_ m: TVModel) -> String {
    let n = HandFeel.felt.filter { $0 == "landed" }.count
    if n > 1 { return "landed \(n) times" }
    if let st = m.starting, st.failed { return st.note ?? "Didn’t start" }
    return n == 1 ? "landed" : m.starting == nil ? "quiet" : "still \(m.starting?.phase ?? "sending")"
}
let touch = "Lost touch with the TV", never = "That didn’t reach the TV"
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
    // The app reads the TV as it goes, start or no start.
    let polls = Task { @MainActor in while !Task.isCancelled { await m.load(); try? await Task.sleep(nanoseconds: 250_000_000) } }
    await m.shelfStart?.value
    polls.cancel()
}
func oldYes(_ agoMs: Double) -> [String: Any] { agoMs < 0 ? ["ok": true, "token": "s0", "again": true] : ["ok": true, "token": "s0", "again": true, "ago": agoMs] }

// Whether the TV has it on, on a reading taken now.
@MainActor func on(_ m: TVModel, _ i: MediaItem) -> Bool { m.status = TVBridge.tv; return m.isOnTV(i, .stremio) }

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
            check(out(m) != "landed", "H1: and nothing is felt for it (\(what)\(mac))")
        }
    }
    do {
        let m = world(film(playing: true))
        await run(m, ago: 40) { s, say in say("got"); if s.n == 1 { say("player"); throw lost }; say("playing"); return oldYes(37_000) }
        check(starts == 1 && out(m) == "landed", "H1: still playing as he comes back, it lands, once (\(out(m)))")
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
        check(starts == 2 && out(m) == "landed", "his throw, its first send lost, an earlier start of that film a minute ago\(mac): it is sent as itself and lands (\(TVBridge.sends.count) sends, \(out(m)))")
    }
    for was in ["Stopped", "no answer"] {
        let m = world()
        await run(m) { s, say in if s.n == 1 { throw lost }; say("got"); if s.again { throw TVBridge.Reanswer(was: was == "Stopped" ? CancellationError() : TVBridge.TVDown(reason: "tv-no-answer"), ago: 60) }; say("playing"); return ["ok": true, "token": "s0"] }
        check(out(m) == "landed", "his throw, its first send lost, an earlier one ended \(was) a minute ago: it is sent as itself (\(out(m)))")
    }
    // "Try again" is his press: what ended before it is not its answer, also when its own line drops on the way.
    for drop in [false, true] {
        let m = world()
        await run(m, ago: 25, again: true) { s, say in
            if drop, s.n == 1 { throw lost }
            say("got"); if s.again { say("playing"); return oldYes(9_000) }; say("player"); say("playing"); return ["ok": true, "token": "s0"]
        }
        check(starts == 1 && out(m) == "landed", "\"Try again\"\(drop ? ", its line dropped once," : "") over a start that ended before the press: one new start (\(starts), \(out(m)))")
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
        check(out(m) == touch, "H3: and what became of it is said, with the way on (\(out(m)))")
    }
    do {
        let m = world()
        await run(m) { s, say in
            say("got"); if s.n == 1 { say("sent"); throw lost }
            // His starts take about 10 s from the link to the picture (gate B on r35, F3).
            Task { @MainActor in try? await Task.sleep(nanoseconds: 10_000_000_000); TVBridge.tv.session = film(playing: true) }
            throw TVBridge.Over()
        }
        check(out(m) == "landed", "H3: the film coming up after all, it lands (\(out(m)))")
    }
    do {
        let m = world()
        await run(m) { s, say in if s.n == 1 { throw lost }; say("got"); say("player"); say("playing"); return ["ok": true, "token": "s0"] }
        check(TVBridge.sends.last?.body["heard"] == nil && out(m) == "landed", "never told it was heard when it wasn't: the throw goes through (\(out(m)))")
    }
    // F1 (gate B on r35). He throws Y, then X; X's first send is lost, and Y ends on the Mac just after, under the token X has
    // too (s0: a place in a list). X is his last word: it goes, and it lands on its own film.
    do {
        let m = world()
        await run(m) { s, say in
            if s.n == 1 {
                TVBridge.tv = TVStatus(session: .init(description: ["Another Film"], position: 1000, duration: 6_000_000), lastStart: .init(result: "ok", token: "s0", at: Date().timeIntervalSince1970 * 1000 + 200))
                try? await Task.sleep(nanoseconds: 900_000_000); throw lost
            }
            say("got"); if s.again, s.n == 2 { throw TVBridge.Unseen() }
            say("player"); TVBridge.tv = TVStatus(session: film(playing: true)); say("playing"); return ["ok": true, "token": "s0"]
        }
        check(starts == 2 && out(m) == "landed", "F1: another film's ending under the same token never takes his throw's place (\(TVBridge.sends.count) sends, \(out(m)))")
        check(!HandLog.lines.contains { $0.contains("the line went after it had played") }, "F1: nor is it taken as played")
    }
    do {
        // The same status over his own film, his line lost: the reading that names it lands it, once.
        let m = world()
        await run(m) { s, say in
            if s.n == 1 { say("got"); try? await Task.sleep(nanoseconds: 1_300_000_000)
                TVBridge.tv = TVStatus(session: film(playing: true), lastStart: .init(result: "ok", token: "s0", at: Date().timeIntervalSince1970 * 1000)); try? await Task.sleep(nanoseconds: 900_000_000); throw lost }
            say("got"); say("playing"); return oldYes(500)
        }
        check(TVBridge.sends.count == 1 && out(m) == "landed", "his own, by the reading that names it, with nothing asked again (\(TVBridge.sends.count) sends, \(out(m)))")
    }
    do {
        // Lost twice: the send, and the new one after the old answer. It never got there, and that is said.
        let m = world()
        await run(m) { s, say in if !s.again { throw lost }; say("got"); say("playing"); return oldYes(60_000) }
        check(out(m) == never, "a throw lost twice over is said, never let go as played (\(out(m)))")
    }
    // Hours later: nothing sent, and no word about a film that may have played.
    do {
        let m = world(); m.away = true
        await run(m, ago: 3 * 3600) { s, say in throw lost }
        check(TVBridge.sends.count == 1 && out(m) == "quiet", "opened hours after a throw that was never heard: quiet (\(out(m)))")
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
    #if !OLD
    do {
        // F2. Forty minutes since the last reading the app kept (only its clock had run): at 0.176 then, 0.412 now.
        let m = world(film(playing: true, file: "Heat.1080p.A"))
        m.status?.session?.sampledAt = Date().timeIntervalSince1970 * 1000 - 40 * 60_000
        TVBridge.answer = { s, say in say("got"); say("playing"); return ["ok": true, "token": "s1"] }
        await thrown(m, s1, picked: true)
        let at = TVBridge.sends.first?.body["resume"] as? Double ?? -1
        check(abs(at - 0.412) < 0.002, "F2: another stream of a playing film goes at the spot he is at now (\(at))")
        // In its last minutes: no spot of ours, and never from the top.
        let m2 = world(.init(playing: true, description: ["Heat"], position: 10_000_000, duration: 10_200_000, streamFile: "Heat.1080p.A"))
        await thrown(m2, s1, picked: true)
        check(TVBridge.sends.first?.body["restart"] == nil && TVBridge.sends.first?.body["switch"] as? Bool == true, "F2: in its last minutes it goes with no spot, and not from the top")
        // The Mac restarted since: it can't name the file, and the one he threw last is what is on.
        let m3 = world(film(playing: true)); PlayedStream.set("tt7654320/", s0.description)
        await thrown(m3, s0, picked: true)
        check(TVBridge.sends.isEmpty, "H5: his own stream thrown again, the Mac unable to name it: the film isn't started over")
        await thrown(m3, s1, picked: true)
        check(TVBridge.sends.count == 1, "H5: and another one goes")
    }
    #endif
    do {
        // The reading in hand names Heat all along: only the Mac's word lands a switch.
        let m = world(film(playing: true, file: "Heat.1080p.A"))
        var st = TVModel.Starting(title: "Heat", token: "s1"); st.since = Date().addingTimeInterval(-3); st.switching = true
        TVBridge.tv.session?.sampledAt = Date().timeIntervalSince1970 * 1000; m.status = TVBridge.tv
        check(!m.names(TVBridge.tv, st), "H5: a reading of the film doesn't land another stream of it")
        st.landed = true
        check(m.names(TVBridge.tv, st), "H5: landed on the Mac's word, the reading takes over")
    }
    // A show's page and the TV going on: the episode he chose leads until it has been on, then the page goes with the TV.
    #if !OLD
    do {
        NextUp.shared.series = nil
        let eps = (9...13).map { StremioEpisode(id: "tt1234567:2:\($0)", season: 2, episode: $0, name: "Episode \($0)", thumb: "") }, meta = StremioMeta(episodes: eps)
        let show = MediaItem(title: "Sample Show", id: "tt1234567", kind: "series")
        func on(_ n: Int, _ m: TVModel, _ p: TitleState) { m.status = TVStatus(session: .init(playing: true, description: ["Sample Show"], show: "Sample Show", season: 2, episode: n)); p.sawOnTV(m); p.followTV(m) }
        func page(_ n: Int) -> (TVModel, TitleState) { RecentFlicks.shared.list = []; return (world(), TitleState(show, meta, at: eps[n - 9])) }
        do { let (m, p) = page(9); on(9, m, p); on(10, m, p); on(11, m, p); check(p.episode?.episode == 11, "nothing chosen: the page goes with the TV") }
        do { let (m, p) = page(9); on(9, m, p); p.choose(eps[3]); on(10, m, p); check(p.episode?.episode == 12, "E12 picked and not thrown: the TV going on to E10 leaves it") }
        do {
            let (m, p) = page(9); p.threwCard(); p.sentToken = "s2"; p.chosen = "s2"; p.ownTick = "s0"; p.sentAt = Date()
            on(8, m, p); check(p.episode?.episode == 9, "E9 thrown and not on yet: it stays")
            on(9, m, p); on(10, m, p); check(p.episode?.episode == 10 && p.sentToken == nil, "E9 thrown, been on, the TV gone on to E10: so has the page")
            on(11, m, p); check(p.episode?.episode == 11, "and on to E11")
        }
        do {
            let (m, p) = page(9); p.sentToken = "s2"; p.chosen = "s2"; p.sentAt = Date().addingTimeInterval(-60)
            RecentFlicks.shared.add(.init(title: "Sample Show", art: "", imdb: "tt1234567", type: "series", video: eps[0].id, episode: "S2 E9", at: Date()))
            on(10, m, p); check(p.episode?.episode == 10, "E9 landed while he was on the Remote, next pressed there: the page is on E10")
        }
        do {
            let (m, p) = page(9); p.sentToken = "s2"; p.chosen = "s2"; p.sentAt = Date(); on(9, m, p); p.choose(eps[3]); on(10, m, p)
            check(p.episode?.episode == 12, "E9 been on, then E12 picked: his pick stands")
        }
        do { let (m, p) = page(9); on(9, m, p); p.picked = true; p.chosen = "s1"; p.ownTick = "s0"; on(10, m, p); check(p.episode?.episode == 9, "another stream ticked for E9: the page stays") }
        do { let (m, p) = page(9); on(9, m, p); p.thrownRow = eps[2]; on(11, m, p); check(p.episode?.episode == 9, "a row's throw on its way: the page waits for its landing (goOver)") }
        do {
            let (m, p) = page(9); on(9, m, p); StreamCache.shared.none = [eps[1].id]; on(10, m, p)
            check(p.episode?.episode == 9 && p.nextOnTV(m)?.episode == 10, "E10's streams not in hand: the page stands whole on E9 until they are")
            for _ in 0..<20 where p.listIn == nil { try? await Task.sleep(nanoseconds: 10_000_000) }
            p.followTV(m); check(p.episode?.episode == 10, "and goes over once they have been asked for"); StreamCache.shared.none = []
        }
        RecentFlicks.shared.list = []
    }
    #endif
    // H2. The TV has gone on to E3; the show's looked-up episode is still E2. Everything asked of the reading says E3.
    do {
        let m = world(.init(playing: true, description: ["Sample Show", "x"], show: "Sample Show", season: 1, episode: 3))
        let eps = (1...4).map { StremioEpisode(id: "tt1234567:1:\($0)", season: 1, episode: $0, name: "Episode \($0)", thumb: "") }
        let meta = StremioMeta(episodes: eps); NextUp.metas["tt1234567"] = meta
        NextUp.shared.series = .init(imdb: "tt1234567", title: "Sample Show", art: "", current: "tt1234567:1:2")
        func ep(_ n: Int) -> MediaItem { MediaItem(title: "Sample Show", id: NextUp.link("tt1234567", "tt1234567:1:\(n)"), kind: "series") }
        check(on(m, ep(3)), "H2: E3 is on, by the reading")
        check(!on(m, ep(2)), "H2: E2 is not, whatever the looked-up series still says")
        m.status = TVBridge.tv
        check(TitleState.episodeOnTV(item: ep(1), meta: meta, model: m)?.episode == 3, "H2: the page follows to E3, not to the one before")
        // The other way round: E3 thrown over E2 and landed; the lookup still at E2 or gone ahead.
        NextUp.shared.series = nil
        check(on(m, ep(3)), "H2: with the show not looked up")
        // No season and episode in the reading: the looked-up series is all there is.
        TVBridge.tv.session?.season = nil; TVBridge.tv.session?.episode = nil
        NextUp.shared.series = .init(imdb: "tt1234567", title: "Sample Show", art: "", current: "tt1234567:1:2")
        check(on(m, ep(2)) && !on(m, ep(3)), "H2: a reading with no number goes by the series")
        // Another show of the same name's list is no word on this one.
        TVBridge.tv.session = .init(description: ["Another Show"], show: "Another Show", season: 1, episode: 3); NextUp.shared.series = nil
        check(!on(m, ep(3)), "H2: another show's S1 E3 is not this one's")
        // One episode marked, never two: the Mac's word that this session is E2 marks E2 alone.
        NextUp.shared.series = .init(imdb: "tt1234567", title: "Sample Show", art: "", current: "tt1234567:1:3")
        TVBridge.tv.session = .init(description: ["Sample Show"], show: "Sample Show", season: 1, episode: 3)
        m.heardAs = ("tt1234567", "tt1234567:1:2", TVModel.mark(TVBridge.tv.session!))
        check((1...4).filter { on(m, ep($0)) }.count == 1, "H2: one episode is marked as playing, never two")
        TVBridge.tv.session?.season = nil; TVBridge.tv.session?.episode = nil
        check(on(m, ep(2)) && !on(m, ep(3)), "H2: with no number in the reading, the Mac's word for the session stands, for that one alone")
        m.heardAs = nil
        // S1 E12's start is not named by a reading of S1 E1.
        TVBridge.tv.session = .init(description: ["Sample Show"], sampledAt: Date().timeIntervalSince1970 * 1000 + 9000, show: "Sample Show", season: 1, episode: 1)
        var st = TVModel.Starting(title: "Sample Show", line: "S1 E12", token: "s0"); st.landed = true
        m.status = TVBridge.tv
        check(!m.names(TVBridge.tv, st), "H2: S1 E1 on the TV doesn't name a throw of S1 E12")
    }
    // Round 36, from r35's films. The lip stood on "Playing" for good whenever the start was let go inside the landing's own 0.3 s
    // animation: named by the TV's reading at once, it stays landed until that is over, then goes.
    do {
        let m = world()
        TVBridge.answer = { s, say in say("got"); TVBridge.tv.session = film(playing: true); say("playing"); return ["ok": true, "token": "s0"] }
        m.startStream(item: heat, stream: s0, list: [s0, s1], receipt: ["id": "flick-1"], velocity: .zero, again: false, thrownAt: Date(), byHand: true)
        var landedFor = 0.0, seen: Date?
        for _ in 0..<150 {
            if m.starting?.landed == true { if seen == nil { seen = m.landedAt == .distantPast ? Date() : m.landedAt } }
            else if let from = seen { landedFor = Date().timeIntervalSince(from); break }
            await m.load(); try? await Task.sleep(nanoseconds: 10_000_000)
        }
        check(seen != nil && landedFor >= 0.39 && landedFor < 1.5, String(format: "the start is let go after the landing's animation, not inside it (%.2f s)", landedFor))
        check(m.starting == nil && HandFeel.felt == ["landed"], "and it is let go, one landing felt")
    }
    // A second throw just after a landing (gate B on r36, A1): the landed start is still held for its 0.4 s, and its letting go
    // ended the new one. Two throws, two landings, and the second's steps on the lip.
    for ms in [100, 600] as [UInt64] {
        let m = world()
        let polls = Task { @MainActor in while !Task.isCancelled { await m.load(); try? await Task.sleep(nanoseconds: 50_000_000) } }
        TVBridge.answer = { s, say in say("got"); TVBridge.tv.session = film(playing: true); say("playing"); return ["ok": true, "token": "s0"] }
        m.startStream(item: heat, stream: s0, list: [s0, s1], receipt: ["id": "flick-1"], velocity: .zero, again: false, thrownAt: Date(), byHand: true)
        for _ in 0..<200 where HandFeel.felt.isEmpty { try? await Task.sleep(nanoseconds: 5_000_000) }
        try? await Task.sleep(nanoseconds: ms * 1_000_000)
        let alien = MediaItem(title: "Alien", id: "tt7654321")
        TVBridge.answer = { s, say in
            say("got"); try? await Task.sleep(nanoseconds: 1_200_000_000)
            TVBridge.tv.session = .init(playing: true, description: ["Alien"], position: 0, duration: 7_000_000); say("playing"); return ["ok": true, "token": "s0"]
        }
        m.startStream(item: alien, stream: s0, list: [s0, s1], receipt: ["id": "flick-2"], velocity: .zero, again: false, thrownAt: Date(), byHand: true)
        try? await Task.sleep(nanoseconds: 800_000_000)
        check(m.starting?.title == "Alien" && m.starting?.landed == false, "A1: thrown \(ms) ms after a landing, the new start keeps its place on the lip (\(m.starting?.title ?? "none"))")
        await m.shelfStart?.value; try? await Task.sleep(nanoseconds: 900_000_000); polls.cancel()
        check(HandFeel.felt == ["landed", "landed"] && m.starting == nil, "A1: \(ms) ms after, two throws, two landings (\(HandFeel.felt))")
    }
    // A row of the show's page thrown, E2 over E3 (r35's pagerow-throw): the TV's reading says E3 for 2.6 s after the Mac's word.
    do {
        let e3 = TVStatus.Session(playing: true, description: ["Sample Show"], show: "Sample Show", season: 2, episode: 3), m = world(e3)
        func ep(_ n: Int) -> MediaItem { MediaItem(title: "Sample Show", subtitle: "S2 E\(n)", id: NextUp.link("tt1234567", "tt1234567:2:\(n)"), kind: "series") }
        check(on(m, ep(3)), "pagerow: E3 is on before the throw")
        TVBridge.answer = { s, say in say("got"); say("playing"); return ["ok": true, "token": "s0"] }
        m.startStream(item: ep(2), stream: s0, list: [s0, s1], receipt: ["id": "flick-1"], velocity: .zero, again: false, thrownAt: Date(), byHand: true)
        await m.shelfStart?.value
        check(m.starting?.landed == true, "pagerow: landed on the Mac's word")
        check(!on(m, ep(3)), "pagerow: from then on E3 is no longer said to be on")
        try? await Task.sleep(nanoseconds: 2_100_000_000)
        check(m.starting?.landed == true, "pagerow: the old episode in the reading doesn't end it (the lip said S2 E3)")
        TVBridge.tv.session?.episode = 2; TVBridge.tv.session?.sampledAt = nil
        try? await Task.sleep(nanoseconds: 700_000_000)
        check(m.starting == nil && on(m, ep(2)) && !on(m, ep(3)), "pagerow: the reading of E2 does, and E2 alone is on")
        check(HandFeel.felt == ["landed"], "pagerow: one landing (\(HandFeel.felt))")
    }
    // An episode the show's list lacks: the one he chose, never the one playing.
    do {
        let m = world(.init(playing: true, description: ["The Bear"], show: "The Bear", season: 2, episode: 3))
        let meta = StremioMeta(episodes: (1...10).map { StremioEpisode(id: "tt14452776:2:\($0)", season: 2, episode: $0, name: "", thumb: "") })
        let e = TitleState.resumeEpisode(item: MediaItem(title: "The Bear", id: NextUp.link("tt14452776", "tt14452776:2:15"), kind: "series"), meta: meta, model: m, chosen: true)
        check(e?.id == "tt14452776:2:15", "a chosen S2 E15 the list lacks stays S2 E15 (\(e?.id ?? "none"))")
        TVBridge.tv.session?.episode = 15
        m.status = TVBridge.tv
        let bear = TitleState.episodeOnTV(item: MediaItem(title: "The Bear", id: "tt14452776", kind: "series"), meta: meta, model: m)
        check(bear?.episode == 15, "and playing on the TV, it is the one the page is on (\(bear.map { "\($0.episode)" } ?? "none"))")
    }
    // "1080p for tv" (Richard, 11-13): what the page and a shelf offer by themselves.
    do {
        _ = world()
        let a = StremioStream(token: "s0", description: "A.1080p"), b = StremioStream(token: "s1", description: "B.1080p"), uhd = StremioStream(token: "s2", description: "C.2160p", quality: "4K"), hd = StremioStream(token: "s3", description: "D.720p", quality: "720p")
        let list = [a, b, uhd, hd]
        // The table the Mac's own choice is held to as well (pick-cases.json, beside this file).
        let table = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments.last!)))) as? [String: Any]
        let cases = table?["cases"] as? [[String: Any]] ?? []
        check(cases.count >= 39, "the table of cases is there (\(cases.count))")
        for c in cases {
            let order = c["order"] as? [String]
            // By the app's own rule (a Mac that sends no places), then by the Mac's places.
            for placed in [false, true] where !placed || order != nil {
                var farAway = false
                let rows = (c["list"] as? [String] ?? []).map { r -> StremioStream in
                    let p = r.components(separatedBy: " "), marks = p.dropFirst(2)
                    if marks.contains("x") { farAway = true }
                    return StremioStream(token: p[0], description: "Harbour.Lights.2019." + p[0], quality: p[1], dubbed: marks.contains("d"), stalled: marks.contains("s") ? true : nil,
                                         gb: marks.contains("h") ? 35.2 : 4, place: placed ? order?.firstIndex(of: p[0]) : nil).sized(for: "movie")
                }
                // An add-on out of reach is something only the Mac knows.
                if farAway, !placed { check(order != nil, "a case only the Mac's places can settle has them: \(c["what"] ?? "")"); continue }
                PlayedStream.files = [:]
                if let l = c["last"] as? String { PlayedStream.set("tt9000001/", "Harbour.Lights.2019." + l) }
                let got = TitleState.preferred(rows, key: "tt9000001/", avoid: Set(c["avoid"] as? [String] ?? []))?.token
                check(got == c["pick"] as? String, "the TV's stream\(placed ? " by the Mac's places" : ""), \(c["what"] ?? ""): \(got ?? "none")")
            }
        }
        // Passed over, but still his to pick: the row he puts his finger on goes as he picked it, failed lately or not.
        do {
            let hd = StremioStream(token: "s0", description: "A.1080p"), bad = StremioStream(token: "s1", description: "B.720p", quality: "720p", stalled: true)
            let m = world(); TVBridge.answer = { s, say in say("got"); say("playing"); return ["ok": true, "token": "s1"] }
            Thrower.sendStream(m, item: heat, stream: bad, list: [hd, bad], velocity: .zero, picked: true); await m.shelfStart?.value
            check(TVBridge.sends.first?.body["token"] as? String == "s1", "a row that failed lately goes when he picks it himself")
        }
        // The Mac's places win over the app's own rule, and what is set apart on the page is still passed over.
        PlayedStream.files = [:]
        let sent = [StremioStream(token: "p0", place: 2), StremioStream(token: "p1", quality: "4K", place: 0), StremioStream(token: "p2", quality: "720p", place: 1)]
        check(ShelfSend.best(sent)?.token == "p1", "the Mac's first is the first")
        check(ShelfSend.best(sent, avoid: ["p1"])?.token == "p2", "and with that one tried, its next")
        check(ShelfSend.best(sent, avoid: ["p0", "p1", "p2"]) == nil, "and with all tried, none")
        // Huge, by the Mac's own limit.
        func huge(_ gb: Double?, _ type: String) -> Bool { StremioStream(token: "g", gb: gb).sized(for: type).huge == true }
        check(!huge(25, "movie") && huge(25.1, "movie") && !huge(7.5, "series") && huge(7.6, "series") && !huge(nil, "movie"), "huge is over 25 GB for a film, 7.5 GB for an episode")
        let plain = StremioStream(token: "h1", description: "H1"), remux = StremioStream(token: "h2", description: "H2", huge: true), other = StremioStream(token: "h3", description: "H3")
        check(ShelfSend.body(heat, plain, [remux, plain, other], avoid: [], fromStart: false, spot: nil)["fallbacks"] as? [String] == ["h3"], "a huge file doesn't stand in for an ordinary one")
        check(ShelfSend.body(heat, remux, [remux, plain, other], avoid: [], fromStart: false, spot: nil)["fallbacks"] as? [String] == ["h1", "h3"], "an ordinary one does for a huge one he chose")
        var unnamed = uhd; unnamed.quality = nil; unnamed.name = "4K HDR"
        check(ShelfSend.best([unnamed, hd])?.token == "s3", "4K known by its name alone")
        let m = world(); TVBridge.answer = { s, say in say("got"); say("playing"); return ["ok": true, "token": "s2"] }
        Thrower.sendStream(m, item: heat, stream: uhd, list: list, velocity: .zero, picked: true); await m.shelfStart?.value
        check(TVBridge.sends.first?.body["token"] as? String == "s2", "a 4K row he picks goes as he picked it")
    }
    // It plays by the Mac's word before a reading names it: what the Remote shows then is never the film that was on before.
    #if !OLD
    do {
        let m = world(.init(playing: true, description: ["Low Tide"], position: 938_000, duration: 2_700_000))
        var waited = 0, old = 0
        let eyes = Task { @MainActor in
            while !Task.isCancelled {
                if m.starting?.played == true, m.status?.session?.showName == "Low Tide" { waited += 1; if !m.beforeNamed { old += 1 } }
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
        }
        Task { @MainActor in try? await Task.sleep(nanoseconds: 1_400_000_000); TVBridge.tv.session = film(playing: true) }
        await run(m) { _, say in say("got"); say("player"); say("playing"); return ["ok": true, "token": "s0"] }
        for _ in 0..<200 where m.starting != nil { try? await Task.sleep(nanoseconds: 20_000_000); await m.load() }
        eyes.cancel()
        check(waited > 5 && old == 0, "played by the Mac's word, the reading still on the film before: that film is not shown (\(waited) looks, \(old) of them wrong)")
        check(!m.beforeNamed && m.starting == nil && out(m) == "landed", "and once a reading names it, the reading is shown (\(out(m)))")
    }
    #endif
    // H6. The failure's words, changed by the first reading that comes after them.
    #if !OLD
    do {
        func words(_ s: TVStatus, readAfter: Bool = true, why: String = TVModel.unreachedWord) -> String? {
            let m = world(); TVBridge.tv = s
            var st = TVModel.Starting(title: "Heat", token: "s0"); st.failed = true; st.note = why; st.againWhy = why
            m.status = s; m.starting = st; m.failure = (UUID(), Date()); m.tvReadAt = Date().addingTimeInterval(readAfter ? 1 : -1)
            m.settleFailure(s); return m.starting?.note
        }
        check(words(TVStatus()) == TVModel.lostWord, "H6: the TV answers and isn't starting it: it didn't reach the TV")
        check(words(TVStatus(), readAfter: false) == TVModel.unreachedWord, "H6: not on a reading from before the failure")
        check(words(TVStatus(starting: .init(imdb: "tt7654320"))) == TVModel.unreachedWord, "H6: the Mac is starting it: followed, not judged")
        check(words(TVStatus(lastStart: .init(result: "That stream didn’t start.", token: "s0", at: Date().timeIntervalSince1970 * 1000 + 500))) == "Didn’t start", "H6: it had it, and it ended: didn't start")
        check(words(TVStatus(online: false)) == TVModel.unreachedWord, "H6: the Mac answers and the TV doesn't: still so")
        for out in [true, false] {
            let m = world(), t = FlickTarget(item: heat, source: .stremio); TVBridge.tv = TVStatus()
            var st = TVModel.Starting(title: "Heat", token: "s0"); st.failed = true; st.againWhy = TVModel.unreachedWord; st.note = st.againWhy
            m.status = TVBridge.tv; m.startingTarget = t; m.sendOut = out ? t.lineage : nil; m.starting = st; m.failure = (UUID(), Date()); m.tvReadAt = Date().addingTimeInterval(1)
            m.settleFailure(m.status!)
            check(m.starting?.note == (out ? nil : TVModel.lostWord) && m.starting?.failed == !out, "H6: its line \(out ? "still out: the words and their key go, the throw is on its way" : "back: it didn't reach the TV")")
            if out { m.starting = st; m.status?.online = false; m.settleFailure(m.status!); check(m.starting?.failed == true, "H6: not while the TV is still silent") }
            check(!m.endedLost, "H6: and what the Mac had is still asked about by \"Try again\"")
        }
        do {
            let m = world(); var st = TVModel.Starting(title: "Heat", token: "s0"); st.failed = true; st.againWhy = TVModel.unreachedWord
            m.starting = st; m.resend = { [weak m] _ in m?.beginStart(.init(title: "Heat", token: "s0"), target: FlickTarget(item: heat, source: .stremio), flick: nil) }
            m.tryAgain()
            check(m.cleared == 0 && m.starting?.failed == false, "\"Try again\": the new start takes the failed one's place, with nothing shown between them")
            m.starting = st; m.resend = { _ in }; m.tryAgain()
            check(m.starting == nil, "\"Try again\" with nothing to start: the words go")
            m.reachable = false; m.beginStart(.init(title: "Heat", token: "s0"), target: FlickTarget(item: heat, source: .stremio), flick: nil)
            check(m.starting?.phase == "reaching", "thrown at a TV known to be out: \"Reaching\" from the first frame")
            m.clearStart(); m.reachable = true
        }
        check(words(TVStatus(), why: "Lost touch with the TV") == "Lost touch with the TV", "H6: only the words that have stopped being true change")
    }
    #else
    check(false, "H6: the failure's words don't change when the TV answers")
    #endif
}
#if !OLD
// "Can’t reach the TV · Try again" stands, and the throw it speaks of is still out: its line may land it yet, and the key may be
// pressed at any moment of that.
let clip = MediaItem(title: "Harbour at Dawn", id: "abc123", kind: "youtube")
@MainActor func clipOn() -> TVStatus.Session { .init(pkg: "com.google.android.youtube.tv", playing: true, description: ["Harbour at Dawn"], position: 100, duration: 60_000) }
@MainActor func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
@MainActor func stillOut() async {
    // A film. Pressed before the Mac's start, in the middle of it, and just as it plays.
    for (when, at) in [("before the TV is back", 0.5), ("as the TV starts it", 1.3), ("as it comes to play", 1.75)] {
        let m = world(); var began = 0
        // The Mac: one start in flight, which a send that asks `again` joins (the bridge's playFlight).
        let t0 = Date(); func left(_ s: Double) async { await pause(max(0, s - Date().timeIntervalSince(t0))) }
        TVBridge.answer = { s, say in
            say("got"); if !s.again || began == 0 { began += 1 }
            await left(1); say("awake"); await left(1.2); say("sent"); await left(1.7); say("player"); await left(2)
            TVBridge.tv.session = film(playing: true); say("playing"); return ["ok": true, "token": "s0", "joined": s.again]
        }
        m.startStream(item: heat, stream: s0, list: [s0, s1], receipt: ["id": "flick-1"], velocity: .zero, thrownAt: Date(), byHand: true)
        m.resend = { [weak m] _ in m?.startStream(item: heat, stream: s0, list: [s0, s1], receipt: ["id": "flick-1"], velocity: .zero, again: true, thrownAt: t0, byHand: true) }
        await pause(0.3); m.startTVDown("tv-offline"); check(m.starting?.note == TVModel.unreachedWord, "still out: said to be out of reach")
        await left(at)
        if at > 1 { check(m.starting?.failed == false && m.starting?.note == nil, "still out: the TV's first step takes the words away (\(out(m)))") }
        m.tryAgain(); await pause(0.05); check(m.starting?.failed == false, "still out: pressed \(when), the words go")
        for _ in 0..<40 where HandFeel.felt.last != "landed" { await pause(0.05); await m.load() }
        check(m.wordless == 0, "still out: the words and the failure go in one change (\(m.wordless))")
        check(began == 1 && starts == 1, "still out: \"Try again\" \(when) starts nothing a second time (\(began) starts)")
        check(out(m) == "landed", "still out: pressed \(when), it lands once (\(out(m)))")
    }
    // A video: one answer, no steps, and no way to ask after it.
    func threw(_ answers: @escaping (Int) async throws -> Void) -> TVModel {
        let m = world(); TVBridge.plain = []; TVBridge.plainAnswer = answers
        var t = FlickTarget(item: clip, source: .stremio); t.send = ("send", ["text": "x"]); t.lands = "com.google.android.youtube.tv"
        Thrower.sendPlain(m, target: t); return m
    }
    do {
        let m = threw { _ in await pause(1.2); TVBridge.tv.session = clipOn() }
        await pause(0.3); m.startTVDown("tv-offline"); await pause(0.1); await m.load()
        check(m.wordless == 0, "a video still out: the words and the failure go in one change (\(m.wordless))")
        check(m.starting?.failed == false && m.starting?.note == nil, "a video still out, the TV back: the words go, it is on its way (\(out(m)))")
        TVBridge.tv.online = false; m.startTVDown("tv-offline"); m.tryAgain(); await pause(0.1); TVBridge.tv.online = true
        check(m.starting?.failed == false && TVBridge.plain.count == 1, "a video still out: \"Try again\" sends nothing more (\(TVBridge.plain.count) sends)")
        for _ in 0..<60 where HandFeel.felt.last != "landed" { await pause(0.05) }
        check(TVBridge.plain.count == 1 && out(m) == "landed", "a video still out: and it lands, once (\(TVBridge.plain.count), \(out(m)))")
    }
    do {
        let m = threw { _ in await pause(0.8); TVBridge.tv.session = clipOn() }
        await pause(0.3); m.startTVDown("tv-offline"); for _ in 0..<60 where HandFeel.felt.last != "landed" { await pause(0.05) }
        check(out(m) == "landed" && TVBridge.plain.count == 1, "a video taken after all, nothing pressed: the words go (\(out(m)))")
    }
    do {
        let m = threw { n in await pause(0.2); if n == 1 { throw TVBridge.TVDown(reason: "tv-offline") }; TVBridge.tv.session = clipOn() }
        await pause(0.4); check(m.starting?.failed == true, "a video refused: said")
        m.tryAgain(); for _ in 0..<60 where HandFeel.felt.last != "landed" { await pause(0.05) }
        check(TVBridge.plain.count == 2 && out(m) == "landed", "a video refused, its answer in: \"Try again\" sends it (\(TVBridge.plain.count), \(out(m)))")
    }
    do {
        let m = threw { _ in await pause(0.5); throw TVBridge.TVDown(reason: "tv-offline") }
        await pause(0.1)
        TVBridge.answer = { _, say in say("got"); await pause(1); say("playing"); TVBridge.tv.session = film(playing: true); return ["ok": true, "token": "s0"] }
        m.startStream(item: heat, stream: s0, list: [s0], receipt: ["id": "flick-2"], velocity: .zero, thrownAt: Date(), byHand: true)
        await pause(0.7); check(m.starting?.failed == false, "a film thrown after a video that then fails: nothing of it is said of the film (\(out(m)))")
        await m.shelfStart?.value; check(!HandFeel.felt.contains("failed"), "and nothing felt")
    }
    check(PlainRule.joins(same: true, age: 29) && !PlainRule.joins(same: true, age: 31) && !PlainRule.joins(same: false, age: 1), "a line older than the Mac's own wait is dead: sent anew")
}
// What the TV has gone on from, for the page that was open meanwhile: its card's spot, and where a throw of it begins.
@MainActor func left() async {
    let link = { (n: Int) in "stremio:///detail/series/tt1234567/tt1234567:2:\(n)" }
    let meta = StremioMeta(episodes: (1...12).map { StremioEpisode(id: "tt1234567:2:\($0)", season: 2, episode: $0, name: "", thumb: "") })
    // On it at 20 of 45 minutes, read `ago` seconds since; the card said a third in when the page was opened.
    func on(_ n: Int, _ at: Double, ago: Double = 0, playing: Bool = true) -> TVStatus.Session {
        .init(playing: playing, description: ["Harbour Lights"], position: at * 60_000, duration: 45 * 60_000, sampledAt: (Date().timeIntervalSince1970 - ago) * 1000, show: "Harbour Lights", season: 2, episode: n)
    }
    func page(_ m: TVModel) -> TitleState { TVModel.current = m; return TitleState(MediaItem(title: "Harbour Lights", id: link(9), kind: "series", progress: 0.34), meta, at: meta.episodes[8]) }
    // `read`: how long ago the TV was last read with what stands now.
    func goes(_ m: TVModel, to s: TVStatus, read: Double = 0) { if let now = m.status, now.online { m.noteLeft(now, heard: Date().addingTimeInterval(-read)) }; m.noteLeft(s); m.status = s }
    func spot(_ st: TitleState) -> Double { ShelfSend.progress(st.cardItem) ?? -1 }
    var m = world(on(9, 20)), st = page(m)
    check(abs(spot(st) - 20 / 45) < 0.001, "left: on the TV, the page's spot is the TV's (\(spot(st)))")
    goes(m, to: TVStatus(session: nil))
    check(abs(spot(st) - 20 / 45) < 0.001, "left: stopped at 20 minutes, the page and its throw go on from there, not from the card's third (\(spot(st)))")
    let sent = ShelfSend.body(st.cardItem, s0, [s0], avoid: [], fromStart: false, spot: ShelfSend.progress(st.cardItem))
    check(abs((sent["resume"] as? Double ?? -1) - 20 / 45) < 0.002, "left: and that is what is sent (\(sent))")
    m = world(on(9, 44.9)); st = page(m); m.status = TVStatus(session: on(9, 44.9, ago: 10)); goes(m, to: TVStatus(session: on(10, 0)))
    check(spot(st) >= 0.97, "left: played to its end and gone on: nothing to resume (\(spot(st)))")
    st.episode = meta.episodes[7]; check(spot(st) != 1, "left: said of that episode alone")
    m = world(on(9, 20, ago: 0, playing: false)); st = page(m); m.status?.session?.sampledAt = 0; goes(m, to: TVStatus(session: nil))
    check(abs(spot(st) - 20 / 45) < 0.001, "left: paused, its clock did not run on (\(spot(st)))")
    m = world(on(9, 20)); _ = page(m); goes(m, to: TVStatus(session: nil)); st = page(m)
    check(abs(spot(st) - 20 / 45) < 0.001, "left: a page opened since goes by it too, its card's word being older (\(spot(st)))")
    m = world(on(9, 20)); st = page(m); goes(m, to: TVStatus(online: false, session: nil))
    check(abs(spot(st) - 20 / 45) < 0.001, "left: the TV out of reach part-way: the spot last read, not the card's older one (\(spot(st)))")
    goes(m, to: TVStatus(session: nil))
    check(abs(spot(st) - 20 / 45) < 0.001, "left: and back with nothing on, still that (\(spot(st)))")
    // The phone away while it plays, the TV stopped meanwhile: nothing was read of when, so what was last read is what is known.
    m = world(on(9, 20)); st = page(m); m.status = TVStatus(session: on(9, 20, ago: 1560)); goes(m, to: TVStatus(session: nil), read: 1560)
    check(abs(spot(st) - 20 / 45) < 0.001, "left: read at 20 minutes, looked at again 26 minutes on, the TV stopped meanwhile: not taken for played to its end (\(spot(st)))")
    // What reaches the Mac, each as he throws it: the start as the app makes it.
    // (A spot to the hundredth; the last half-second is the test's own.)
    func thrown(_ m: TVModel, _ i: MediaItem) async -> String {
        if let now = m.status { TVBridge.tv = now }
        TVBridge.sends = []; TVBridge.answer = { _, say in say("got"); return ["ok": true, "token": "s0"] }
        m.startStream(item: i, stream: s0, list: [s0], receipt: ["id": "flick-1"], velocity: .zero, thrownAt: Date(), byHand: true, switching: false)
        await m.shelfStart?.value
        guard let b = TVBridge.sends.first?.body else { return "nothing sent" }
        return b["restart"] as? Bool == true ? "restart" : (b["resume"] as? Double).map { String(format: "resume %.2f", $0 - 0.001) } ?? "no spot"
    }
    m = world(on(9, 20, playing: false)); st = page(m); m.status?.session?.sampledAt = 0; goes(m, to: TVStatus(session: nil))
    var w = await thrown(m, st.cardItem); check(w == "resume 0.44", "sent: paused at 20 minutes, the TV leaves it, thrown again (\(w))")
    m = world(on(9, 44.9)); st = page(m); m.status = TVStatus(session: on(9, 44.9, ago: 10)); goes(m, to: TVStatus(session: on(10, 0)))
    w = await thrown(m, st.cardItem); check(w == "restart", "sent: ended and gone on, thrown again from its list (\(w))")
    m = world(on(9, 20)); st = page(m); goes(m, to: TVStatus(online: false, session: nil)); goes(m, to: TVStatus(session: nil))
    w = await thrown(m, st.cardItem); check(w == "resume 0.44", "sent: the TV out of reach part-way, back with nothing on (\(w))")
    m = world(on(9, 20)); st = page(m); m.status = TVStatus(session: on(9, 20, ago: 1560)); goes(m, to: TVStatus(session: nil), read: 1560)
    w = await thrown(m, st.cardItem); check(w == "resume 0.44", "sent: the phone away while it played, the TV stopped meanwhile (\(w))")
    // The next one on by itself while the phone was away: when it began says when this one ended.
    m = world(on(9, 20)); st = page(m); m.status = TVStatus(session: on(9, 20, ago: 1860)); goes(m, to: TVStatus(session: on(10, 5)), read: 1860)
    w = await thrown(m, st.cardItem); check(w == "restart", "sent: played to its end with the phone away, the next one on by itself (\(w))")
    m = world(on(9, 20)); st = page(m); m.status = TVStatus(session: on(9, 20, ago: 1860)); goes(m, to: TVStatus(session: on(10, 21)), read: 1860)
    w = await thrown(m, st.cardItem); check(w == "resume 0.67", "sent: the next one put on part-way through it (\(w))")
    m = world(on(9, 20)); st = page(m); m.status = TVStatus(session: on(9, 20, ago: 1860)); goes(m, to: TVStatus(online: false, session: nil), read: 1860); goes(m, to: TVStatus(session: on(10, 5)))
    w = await thrown(m, st.cardItem); check(w == "restart", "sent: the same, the TV out of reach in between (\(w))")
    m = world(on(9, 44.9)); st = page(m); goes(m, to: TVStatus(session: on(10, 0))); m.status = TVStatus(session: on(10, 10)); goes(m, to: TVStatus(session: nil))
    w = await thrown(m, st.cardItem); check(w == "restart", "sent: ended, the next one watched a while and left: the ended one still starts over (\(w))")
    st.episode = meta.episodes[9]; w = await thrown(m, st.cardItem); check(w == "resume 0.22", "sent: and the one left goes on from where it was left (\(w))")
    m = world(on(9, 20)); st = page(m); goes(m, to: TVStatus(session: nil)); m.status = TVStatus(session: on(9, 0)); goes(m, to: TVStatus(session: nil))
    w = await thrown(m, st.cardItem); check(w == "resume 0.44", "sent: a start that didn't hold takes nothing from it (\(w))")
    // Continue watching, come again since.
    func cont(_ p: Double) -> [MediaRow] { [MediaRow(title: "Continue watching", items: [MediaItem(title: "Harbour Lights", id: link(9), kind: "series", progress: p)])] }
    for (what, says, want) in [("further on: he watched on at the TV", 0.8, "resume 0.80"), ("as it was", 0.34, "resume 0.44"), ("a little behind, as it is written now and then", 0.4, "resume 0.44")] {
        m = world(on(9, 20)); BrowseStore.s.rows = cont(0.34); st = page(m); m.status = TVStatus(session: on(9, 20, ago: 1560)); goes(m, to: TVStatus(session: nil), read: 1560); BrowseStore.s.rows = cont(says)
        w = await thrown(m, st.cardItem); check(w == want, "sent: Continue watching fresh, \(what) (\(w))")
    }
    m = world(on(9, 44.9)); BrowseStore.s.rows = cont(0.34); st = page(m); goes(m, to: TVStatus(session: on(10, 0))); BrowseStore.s.rows = cont(0.94); m.status = TVStatus(session: nil)
    w = await thrown(m, st.cardItem); check(w == "restart", "sent: ended, and Continue watching still says its last minutes (\(w))")
    for i in m.lefts.indices { m.lefts[i].at -= 3600 }; BrowseStore.s.rows = cont(0.2)
    w = await thrown(m, st.cardItem); check(w == "resume 0.20", "sent: an hour on, watched again elsewhere: Continue watching's (\(w))")
    // He went back on purpose with the TV's own remote, the phone asleep: a lower word, not taken while it may be an earlier save of
    // the same evening, and asked again once it can't be. The list that brings it is the same one all along.
    m = world(on(9, 20)); BrowseStore.s.rows = cont(0.34); st = page(m); m.status = TVStatus(session: on(9, 20, ago: 1560)); goes(m, to: TVStatus(session: nil), read: 1560)
    m.lefts[0].at -= 120; BrowseStore.s.rows = cont(0.2)
    w = await thrown(m, st.cardItem); check(w == "resume 0.44", "sent: Continue watching lower, two minutes after it was left: not yet (\(w))")
    m.lefts[0].at -= 540; m.noteLeft(TVStatus(session: nil))
    w = await thrown(m, st.cardItem); check(w == "resume 0.20", "sent: the same lower word, eleven minutes after: taken (\(w))")
    // Its end seen by the phone, and the list's last word of it a minute before that end, for good: still its end.
    m = world(on(9, 44.9)); BrowseStore.s.rows = cont(0.34); st = page(m); goes(m, to: TVStatus(session: nil)); BrowseStore.s.rows = cont(0.94); m.lefts[0].at -= 660; m.noteLeft(TVStatus(session: nil))
    w = await thrown(m, st.cardItem); check(w == "restart", "sent: ended, and the list never said more than its credits (\(w))")
    // The ending watched again on purpose, the phone away: another word than the one refused, once the ten minutes are over.
    m.noteLeft(TVStatus(session: nil)); BrowseStore.s.rows = cont(0.92)
    w = await thrown(m, st.cardItem); check(w == "resume 0.92", "sent: ended, and eleven minutes after it the list says another minute of its ending: news (\(w))")
    m = world(on(9, 44.9)); BrowseStore.s.rows = cont(0.34); st = page(m); goes(m, to: TVStatus(session: nil)); BrowseStore.s.rows = cont(0.92); m.lefts[0].at -= 300; BrowseStore.s.rows = cont(0.94)
    w = await thrown(m, st.cardItem); check(w == "restart", "sent: ended, and another word of its ending inside the ten minutes: no news yet (\(w))")
    m.lefts[0].at -= 400; m.noteLeft(TVStatus(session: nil))
    w = await thrown(m, st.cardItem); check(w == "restart", "sent: nor that same one after them (\(w))")
    // The phone asleep: the first list comes twenty minutes after the end, with the ending's word it will keep.
    m = world(on(9, 44.9)); BrowseStore.s.rows = cont(0.34); st = page(m); goes(m, to: TVStatus(session: nil)); m.lefts[0].at -= 1200; BrowseStore.s.rows = cont(0.94)
    w = await thrown(m, st.cardItem); check(w == "restart", "sent: ended, and the first list after it, twenty minutes on, says its last minutes: no news (\(w))")
    m.noteLeft(TVStatus(session: nil)); w = await thrown(m, st.cardItem); check(w == "restart", "sent: nor at the next reading (\(w))")
    BrowseStore.s.rows = cont(0.91); w = await thrown(m, st.cardItem); check(w == "resume 0.91", "sent: then another minute of it: news (\(w))")
    // What the page says and what is sent go by one line: barely begun, it is said and sent; under that, neither.
    for p in [0.004, 0.01, 0.011, 0.019, 0.5, 0.969, 0.97, 1] {
        let b = ShelfSend.body(st.cardItem, s0, [s0], avoid: [], fromStart: false, spot: p)
        check((b["resume"] != nil) == SpotRule.resumes(p) && (p < 0.97 || b["restart"] as? Bool == true), "said and sent at \(p): \(SpotRule.resumes(p)), \(b)")
    }
    m = world(on(10, 0.9)); st = page(m); st.episode = meta.episodes[9]; st.episode?.runtime = 45; goes(m, to: TVStatus(session: nil)); BrowseStore.s.rows = []
    w = await thrown(m, st.cardItem); check(w == "resume 0.02" && st.progress.map(SpotRule.resumes) == true && st.progress.flatMap(st.resumeClock) == "0:54", "left at 2 %: the page says 0:54 and that is what is sent (\(w), \(st.progress.flatMap(st.resumeClock) ?? "nothing"))")
    // Start over, and stopped again in its first seconds: from the start stands, on its page and from anywhere. His throw is the
    // app's own here, as the page and the shelf make it.
    func lets(_ m: TVModel, _ i: MediaItem, over: Bool? = nil) async -> String {
        if let now = m.status { TVBridge.tv = now }
        TVBridge.sends = []; TVBridge.answer = { _, say in say("got"); return ["ok": true, "token": "s0"] }
        Thrower.sendStream(m, item: i, stream: s0, list: [s0], velocity: .zero, startOver: over); await m.shelfStart?.value
        guard let b = TVBridge.sends.first?.body else { return "nothing sent" }
        return b["restart"] as? Bool == true ? "restart" : (b["resume"] as? Double).map { String(format: "resume %.2f", $0 - 0.001) } ?? "no spot"
    }
    for known in ["the TV", "the card"] {
        m = world(known == "the TV" ? on(9, 20) : nil); BrowseStore.s.rows = cont(0.34); st = page(m); if known == "the TV" { goes(m, to: TVStatus(session: nil)) }
        st.startOver = true; w = await lets(m, st.cardItem, over: st.startOver); check(w == "restart", "over: Start over, its spot known from \(known) (\(w))")
        m.status = TVStatus(session: on(9, 20 / 60)); goes(m, to: TVStatus(session: nil))
        check(st.startOver, "over: stopped after 20 seconds, its page still says from the start (\(known))")
        let shelf = MediaItem(title: "Harbour Lights", id: link(9), kind: "series", progress: 0.34)
        w = await lets(m, shelf); check(w == "restart", "over: and thrown from the shelf it begins there (\(known): \(w))")
        let fresh = page(m); check(fresh.startOver && spot(fresh) > 0.3, "over: a page opened since says so too, and can still go back to the old spot (\(known): \(spot(fresh)))")
        fresh.startOver = false; w = await lets(m, fresh.cardItem, over: fresh.startOver); check(w == (known == "the TV" ? "resume 0.44" : "resume 0.34") || w == "resume 0.33", "over: \"Resume instead\" goes there (\(known): \(w))")
        m.status = TVStatus(session: on(9, 30)); goes(m, to: TVStatus(session: nil))
        w = await lets(m, shelf); check(!st.startOver && w == "resume 0.67", "over: watched on to 30 minutes and left: it resumes there, page and shelf (\(known): \(st.startOver), \(w))")
    }
    m = world(on(9, 20)); BrowseStore.s.rows = cont(0.34); st = page(m); goes(m, to: TVStatus(session: nil)); _ = await lets(m, st.cardItem); m.status = TVStatus(session: on(9, 0.2)); goes(m, to: TVStatus(session: nil))
    w = await lets(m, st.cardItem); check(!st.startOver && w == "resume 0.44", "over: a start that wasn't from the start and didn't hold keeps the spot (\(st.startOver), \(w))")
    // The shelf goes with the TV: the card, the lip and the throw say one episode.
    func row(_ n: Int, _ p: Double) -> [MediaRow] { [MediaRow(title: "Continue watching", items: [MediaItem(title: "The Night Ferry", subtitle: "50 min left", id: "tt7654321", progress: 0.5), MediaItem(title: "Harbour Lights", subtitle: "S2 E\(n)", id: link(n), kind: "series", progress: p)])] }
    func card(_ m: TVModel) -> MediaItem { m.shelf(BrowseStore.s.rows[0]).items[1] }
    func ep(_ i: MediaItem) -> Int { i.stremioRef?.video.flatMap(EpisodeRule.number)?.episode ?? 0 }
    func reads(_ m: TVModel, _ s: TVStatus) { goes(m, to: s); m.shelfMoves() }
    func shelved(_ p: Double = 0.34, _ n: Int = 9) -> TVModel { let m = world(on(9, 44.9)); BrowseStore.s.rows = row(n, p); m.shelfMoves(); return m }
    m = shelved(); check(card(m) == BrowseStore.s.rows[0].items[1], "shelf: on the episode it names, the list's own card")
    reads(m, TVStatus(session: on(10, 0))); check(card(m).subtitle == "S2 E10" && ep(card(m)) == 10 && card(m).progress == nil, "shelf: gone on to the next by itself, it says that one in the same reading (\(card(m)))")
    check(m.shelf(BrowseStore.s.rows[0]).items[0] == BrowseStore.s.rows[0].items[0], "shelf: the others stand")
    // One card whose words turn, not a card taken away and another brought in its place (its poster went dim and back: folded and flat).
    let places = { (r: MediaRow) in ShelfPlace.cards(r).map(\.id) }, old = BrowseStore.s.rows[0]
    check(places(m.shelf(old)) == places(old), "shelf: the card is the same one on the next episode (\(places(old)), \(places(m.shelf(old))))")
    check(places(row(10, 0)[0]) == places(old), "shelf: and when the list itself brings the next")
    check(Set(places(old)).count == 2 && ShelfPlace.cards(m.shelf(old)).map(\.item) == m.shelf(old).items, "shelf: each in its place, with its own words")
    let twice = MediaRow(title: old.title, items: old.items + row(10, 0)[0].items.suffix(1)); check(Set(places(twice)).count == 3, "shelf: two episodes of one show listed are two cards (\(places(twice)))")
    check(places(MediaRow(title: "Recommended", items: old.items)) == old.items.map(\.id), "shelf: any other row by its own names")
    check(m.isPlayingOnTV(card(m), .stremio), "shelf: and thrown it is on already: nothing is sent, the ended one is not started over")
    let drawn = m.ahead; m.status = TVStatus(session: on(10, 3)); m.shelfMoves(); check(m.ahead == drawn, "shelf: nothing changes with the readings while it plays")
    reads(m, TVStatus(online: false, session: nil)); check(ep(card(m)) == 10, "shelf: the TV out of reach, still that one")
    m = shelved(); reads(m, TVStatus(session: on(10, 0))); m.status = TVStatus(session: on(10, 20)); reads(m, TVStatus(session: nil))
    check(ep(card(m)) == 10 && abs((card(m).progress ?? 0) - 20 / 45) < 0.001, "shelf: left part-way, it says so and how far (\(card(m)))")
    w = await lets(m, card(m)); check(w == "resume 0.44", "shelf: and a throw goes on there (\(w))")
    BrowseStore.s.rows = row(9, 0.99); check(ep(card(m)) == 10, "shelf: the list a moment later, still on the ended one: no news")
    m.aheadAt["tt1234567"]? -= 660; BrowseStore.s.rows = row(9, 0.995); check(ep(card(m)) == 10, "shelf: nor eleven minutes after, its last minutes")
    BrowseStore.s.rows = row(9, 0.3); check(ep(card(m)) == 9, "shelf: gone back to it elsewhere: the list's")
    m = shelved(); reads(m, TVStatus(session: on(10, 0))); reads(m, TVStatus(session: nil)); BrowseStore.s.rows = row(9, 0.3); check(ep(card(m)) == 10, "shelf: an older save of the same evening: not yet")
    BrowseStore.s.rows = row(10, 0.02); check(card(m) == BrowseStore.s.rows[0].items[1], "shelf: the list has caught up: its own card")
    BrowseStore.s.rows = row(9, 0.3); check(ep(card(m)) == 9, "shelf: and what it says after that stands")
    m = shelved(); reads(m, TVStatus(session: on(10, 0))); reads(m, TVStatus(session: .init(playing: true, description: ["The Night Ferry"], position: 1, duration: 6_000_000, sampledAt: 0))); check(ep(card(m)) == 10, "shelf: a film on since, still the episode it got to")
    m = shelved(); reads(m, TVStatus(session: on(10, 0))); reads(m, TVStatus(session: on(9, 1))); check(ep(card(m)) == 9, "shelf: the one before put on again: the list's own")
    m = shelved(0.34, 11); reads(m, TVStatus(session: on(10, 0))); check(ep(card(m)) == 11, "shelf: an earlier one put on: the list stands")
    m = world(on(10, 5)); BrowseStore.s.rows = []; m.shelfMoves(); BrowseStore.s.rows = row(9, 0.98); check(ep(card(m)) == 10 && (card(m).progress ?? 0) > 0.1, "shelf: opened with the TV on a later one, the list coming after the reading (\(card(m)))")
    m = shelved(); let took = card(m); Hand.shared.lifted = "card"; reads(m, TVStatus(session: on(10, 0))); check(card(m) == took, "shelf: in his hand, it stays the one he took")
    check(ep(m.shelfNow(took)) == 10 && m.isPlayingOnTV(m.shelfNow(took), .stremio), "shelf: let go upward, it is on already: the ended one is not started over")
    Hand.shared.lifted = nil; try? await Task.sleep(nanoseconds: 60_000_000); check(ep(card(m)) == 10, "shelf: put back, its place says what is on")
    let next = card(m); m.status = TVStatus(session: on(10, 44.9)); Hand.shared.lifted = "card"; reads(m, TVStatus(session: on(11, 0))); check(ep(card(m)) == 10 && ep(m.shelfNow(next)) == 11, "shelf: the same with a card the TV had moved on already (\(ep(card(m))), \(ep(m.shelfNow(next))))")
    Hand.shared.lifted = nil; try? await Task.sleep(nanoseconds: 60_000_000); check(ep(card(m)) == 11, "shelf: and its place after it")
    let own = MediaItem(title: "Harbour Lights", subtitle: "S2 E9", id: link(9), kind: "series"); check(m.shelfNow(own) == own, "shelf: an episode he picked himself, from its page's list, is that episode")
    let kitsu = MediaItem(title: "Harbour Lights", subtitle: "S2 E9", id: "stremio:///detail/series/kitsu:12/kitsu:2:9", kind: "series", progress: 0.3)
    m = world(on(9, 44.9)); BrowseStore.s.rows = [MediaRow(title: "Continue watching", items: [kitsu])]; reads(m, TVStatus(session: on(10, 0))); check(m.shelf(kitsu) == kitsu && m.shelfNow(kitsu) == kitsu, "shelf: a show by another kind of id keeps the list's card")
    // An open list laid out anew stands on the row it stood on: every row, in rooms of other sizes, and at the list's end.
    for (start, held, h) in [(70.0, 76.0, 92.0), (260.0, 76.0, 92.0)] as [(CGFloat, CGFloat, CGFloat)] {
        for i in 1..<24 {
            let y = ListPlace.offset(row: i, start: start, held: held, height: h)
            check(y <= 1 || ListPlace.row(at: y, start: start, held: held, height: h, count: 24) == i && ListPlace.row(at: y + 20, start: start, held: held, height: h, count: 24) == i, "list: row \(i) at \(y)")
        }
        check(ListPlace.row(at: 0, start: start, held: held, height: h, count: 24) == nil, "list: at the page's top, nothing to put back")
        check(ListPlace.row(at: 9000, start: start, held: held, height: h, count: 24) == 23, "list: past the last, the last")
        check(ListPlace.row(at: 500, start: start, held: held, height: h, count: 0) == nil, "list: no rows")
    }
    BrowseStore.s.rows = []
    #if !NOCLOCK
    // A film's minute, as its page says it and as it is sent.
    let ferry = MediaItem(title: "The Night Ferry", subtitle: "50 min left", id: "tt7654321", progress: 0.5), length = 6_000_000.0
    m = world(.init(playing: false, description: ["The Night Ferry"], position: 0.301 * length, duration: length, sampledAt: 0)); TVModel.current = m
    st = TitleState(ferry, StremioMeta(episodes: []), at: nil); check(st.item.progress.flatMap(st.resumeClock) == "50:00", "film: its card's own spot, half of a hundred minutes")
    check(st.line == "70 min left", "film: on the TV at 0.301, the page says what the lip says (\(st.line))")
    goes(m, to: TVStatus(session: nil)); let says = st.progress.flatMap(st.resumeClock) ?? "nothing"
    check(says == "30:06", "film: left at 0.301, its page says that minute (\(says))")
    check(st.line == "70 min left", "film: left there, its line goes with \"Resumes at 30:06\" (\(st.line))")
    _ = await lets(m, st.cardItem); let went = TVBridge.sends.first?.body["resume"] as? Double ?? -1; check(went == 0.301, "film: and that is what is sent (\(went))")
    TVModel.current = world()
    for (words, p) in [("50 min left", 0.5), ("49 min left", 0.512), ("85 min left", 0.07), ("1 min left", 0.985)] {  // nothing newer known: the card's own words, to the minute
        let own = TitleState(MediaItem(title: "Paper Town", subtitle: words, id: "tt7654322", progress: p), StremioMeta(episodes: []), at: nil).line; check(own == words, "film: nothing newer known, its card's own words (\(own), \(words))")
    }
    for (words, p) in [("1997", 0.5), ("", 0.5), ("Drama", nil)] as [(String, Double?)] {
        let own = TitleState(MediaItem(title: "Paper Town", subtitle: words, id: "tt7654322", progress: p), StremioMeta(episodes: []), at: nil).line; check(own == words, "film: a line with no minutes stands (\(own))")
    }
    #endif
}
#endif
Task { @MainActor in
    #if !OLD
    await stillOut(); await left()
    #endif
    await tests(); print("\(passed) checks passed, \(failed) failed"); exit(failed == 0 ? 0 : 1) }
RunLoop.main.run()
