import Foundation

// Scrobbling's rules (LastFMApp/Sources/LFMScrobbleRules.swift), tested on their own: ci/lfm-rules-test.sh.
// One case per fault the 12-14 function audit found (~/.local/share/rotfix/function-audit-1214.md, S1-S4).

var failed = 0, passed = 0
func check(_ ok: Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
    if ok { passed += 1; print("ok   \(name)") } else { failed += 1; print("FAIL \(name) \(detail())") }
}

let now = Date(timeIntervalSince1970: 1_765_700_000)
func song(_ id: UInt64, plays: Int, lastAgo: TimeInterval, length: Double = 210) -> LibraryPlay {
    LibraryPlay(id: id, plays: plays, last: now.addingTimeInterval(-lastAgo), artist: "Charli xcx", title: "Club classics \(id)",
                album: "Brat", albumArtist: "Charli xcx", duration: length)
}

// S1: a 3:30 song scrobbled live at T, then paused 3 minutes, resumed, finished. The library's last-played moves later by the
// pause, so catch-up's stamp falls outside the duplicate window; the live baseline must stop it.
do {
    let base = 4
    var counts: [UInt64: Int] = [1: base]
    counts[1] = ScrobbleRules.liveBaseline(stored: counts[1], base: base)
    let start = Int(now.timeIntervalSince1970) - 210 - 180 - 60
    let lib = [song(1, plays: base + 1, lastAgo: 60)]
    let sent = [(artist: "Charli xcx", title: "Club classics 1", started: start)]
    let found = ScrobbleRules.caughtUp(lib, before: counts, now: now, queue: [], sent: sent)
    check(found.isEmpty, "S1 a paused song scrobbled live is not caught up again", "\(found.count) found")
    // Without the baseline (the old behaviour) the same play came back: proves the case is real.
    let old = ScrobbleRules.caughtUp(lib, before: [1: base], now: now, queue: [], sent: sent)
    check(old.count == 1, "S1 control: the window alone let it through", "\(old.count) found")
    // The baseline never goes down (a stored count already past it stays).
    check(ScrobbleRules.liveBaseline(stored: 9, base: 4) == 9, "S1 baseline never lowers a stored count")
    check(ScrobbleRules.liveBaseline(stored: nil, base: 0) == 1, "S1 baseline for a song new to the counts")
}

// S2: switched off, played, switched on: the counts are taken afresh on switching on, so nothing played while off is sent.
do {
    let lib = [song(1, plays: 7, lastAgo: 3600), song(2, plays: 3, lastAgo: 7200)]
    let stale: [UInt64: Int] = [1: 2, 2: 1]
    check(ScrobbleRules.caughtUp(lib, before: stale, now: now, queue: [], sent: []).count == 7, "S2 control: stale counts send every off play")
    let fresh = Dictionary(lib.map { ($0.id, $0.plays) }) { a, _ in a }
    check(ScrobbleRules.caughtUp(lib, before: fresh, now: now, queue: [], sent: []).isEmpty, "S2 counts taken on switching on send nothing")
}

// S3: 120 waiting go in three calls of 50, 50, 20, oldest first, in one go.
do {
    var q = (0..<120).map { i in PendingScrobble(artist: "a", title: "t\(i)", album: "", albumArtist: "", started: 1_765_000_000 + (119 - i) * 300,
                                                duration: 200, how: "caught up", item: UInt64(i)) }
    var calls: [Int] = []
    var lastStart = Int.min
    var ordered = true
    while case let b = ScrobbleRules.batch(q, now: Int(now.timeIntervalSince1970)), !b.isEmpty {
        calls.append(b.count)
        for p in b { if p.started < lastStart { ordered = false }; lastStart = p.started }
        let sent = Set(b.map { "\($0.item)|\($0.started)" })
        q.removeAll { sent.contains("\($0.item)|\($0.started)") }
    }
    check(calls == [50, 50, 20], "S3 120 queued go as 50, 50, 20", "\(calls)")
    check(ordered, "S3 oldest first across calls")
}

// S4: errors and ignored codes.
do {
    check(ScrobbleRules.failure(apiCode: 11) == .retry, "S4 11 offline: retry")
    check(ScrobbleRules.failure(apiCode: 16) == .retry, "S4 16 temporarily unavailable: retry")
    check(ScrobbleRules.failure(apiCode: 29) == .retry, "S4 29 rate limit: retry")
    check(ScrobbleRules.failure(apiCode: nil) == .retry, "S4 network failure: retry")
    check(ScrobbleRules.failure(apiCode: 9) == .reauth, "S4 9 invalid session: sign in again")
    check(ScrobbleRules.failure(apiCode: 6) == .isolate, "S4 6 invalid parameters: one by one")
    check(ScrobbleRules.failure(apiCode: 13) == .isolate, "S4 13 invalid signature: one by one")
    check(ScrobbleRules.backoff(attempt: 1) == 60 && ScrobbleRules.backoff(attempt: 2) == 120 && ScrobbleRules.backoff(attempt: 4) == 480,
          "S4 backoff doubles from a minute")
    check(ScrobbleRules.backoff(attempt: 40) == 6 * 3600, "S4 backoff stops at 6 hours")
    let t = Int(now.timeIntervalSince1970)
    let five = ScrobbleRules.ignored(5, now: t)
    check(five.keepUntil == ScrobbleRules.nextUTCDay(after: t) && five.keepUntil! > t && five.keepUntil! % 86400 == 0,
          "S4 5 daily limit: kept until the next UTC day")
    check(ScrobbleRules.ignored(3, now: t).keepUntil == nil, "S4 3 too old: dropped")
    // Held ones stay out of the next call until their time.
    let held = PendingScrobble(artist: "a", title: "held", album: "", albumArtist: "", started: t - 1000, duration: 200, how: "live", item: 1,
                               notBefore: five.keepUntil)
    let free = PendingScrobble(artist: "a", title: "free", album: "", albumArtist: "", started: t - 500, duration: 200, how: "live", item: 2)
    check(ScrobbleRules.batch([held, free], now: t).map(\.title) == ["free"], "S4 a held scrobble waits for its day")
    check(ScrobbleRules.batch([held, free], now: five.keepUntil!).count == 2, "S4 and goes once the day comes")
    // A queue written before notBefore existed still reads.
    let oldJSON = #"[{"artist":"a","title":"t","album":"","albumArtist":"","started":1,"duration":200,"how":"live","item":3}]"#
    check((try? JSONDecoder().decode([PendingScrobble].self, from: Data(oldJSON.utf8)))?.first?.notBefore == nil, "S4 old queue file still decodes")
}

// Catch-up basics the fixes must not break.
do {
    let lib = [song(1, plays: 3, lastAgo: 600)]
    let found = ScrobbleRules.caughtUp(lib, before: [1: 1], now: now, queue: [], sent: [])
    check(found.count == 2, "catch-up: two new plays, two scrobbles", "\(found.count)")
    check(found.count == 2 && found[1].started - found[0].started >= 210, "catch-up: plays never overlap")
    check(ScrobbleRules.caughtUp([song(1, plays: 2, lastAgo: 15 * 86400)], before: [1: 1], now: now, queue: [], sent: []).isEmpty,
          "catch-up: nothing older than 14 days")
    check(ScrobbleRules.caughtUp([song(9, plays: 30, lastAgo: 600)], before: [1: 1], now: now, queue: [], sent: []).count == 1,
          "catch-up: a song new to the library counts once")
    check(ScrobbleRules.window(600) == 300 && ScrobbleRules.window(60) == 90, "window: half the length, at least 90 s")
}

print("\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
