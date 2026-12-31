import Foundation
import SQLite3
import CoreGraphics
import ImageIO

// Scrobbling's rules (LastFMApp/Sources/LFMScrobbleRules.swift), tested on their own: ci/lfm-rules-test.sh.
// One case per fault the 12-14 function audit found (~/.local/share/rotfix/function-audit-1214.md, S1-S4).

// His zone (the Bronx), set before anything reads TimeZone.current, so the calendar cases mean the same on any runner.
setenv("TZ", "America/New_York", 1); NSTimeZone.resetSystemTimeZone()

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

// 12-23, the week as he lives it (~/.local/share/rotfix/asks-audit-1223.md).
do {
    // The phone restarted: iOS hands the library over in part. The songs left out keep their counts, so when they are back
    // their new plays are found, all of them, and nothing old is taken for new.
    let kept: [UInt64: Int] = [1: 4, 2: 9, 3: 2]
    let part = ScrobbleRules.counts(kept: kept, read: [song(1, plays: 5, lastAgo: 900)])
    check(part == [1: 5, 2: 9, 3: 2], "library: a look cut short keeps the counts it left out", "\(part)")
    let back = [song(1, plays: 5, lastAgo: 900), song(2, plays: 11, lastAgo: 300), song(3, plays: 2, lastAgo: 7200)]
    let found = ScrobbleRules.caughtUp(back, before: part, now: now, queue: [], sent: [])
    check(found.map(\.item) == [2, 2], "library: and their two new plays are both found", "\(found.map(\.item))")
    let lost = ScrobbleRules.caughtUp(back, before: [1: 5], now: now, queue: [], sent: [])
    check(lost.map(\.item).sorted() == [2, 3], "library control: counts taken from the short look lose a play and invent one", "\(lost.map(\.item))")

    // An evening with no network, eight songs: the wait stays a minute; Last.fm's own failures still double.
    for c in [-1009, -1005, -1020, -999] { check(ScrobbleRules.phoneSide(c), "offline: \(c) is the phone's side") }
    check(!ScrobbleRules.phoneSide(-1001) && !ScrobbleRules.phoneSide(-1011), "offline: a timeout or a bad answer is Last.fm's")
    check(ScrobbleRules.phoneWait == 60, "offline: a minute, not a doubling wait")

    // What waits goes when its time comes, not with the next song that counts.
    let t = Int(now.timeIntervalSince1970)
    let one = PendingScrobble(artist: "a", title: "t", album: "", albumArtist: "", started: t - 900, duration: 200, how: "live", item: 1)
    var held = one; held.notBefore = t + 600
    check(ScrobbleRules.due([one], retryAt: nil, now: now), "due: something waits and nothing holds it")
    check(!ScrobbleRules.due([one], retryAt: now.addingTimeInterval(30), now: now), "due: not before the time it was said to go")
    check(ScrobbleRules.due([one], retryAt: now, now: now), "due: at that time")
    check(!ScrobbleRules.due([], retryAt: nil, now: now) && !ScrobbleRules.due([held], retryAt: nil, now: now), "due: never for an empty queue, or one held for tomorrow")

    // The look before a send: never blind while Last.fm or the network is away; not stopped for ever by a private profile.
    check(ScrobbleRules.waitsForTheLook(apiCode: nil) && ScrobbleRules.waitsForTheLook(apiCode: 11) && ScrobbleRules.waitsForTheLook(apiCode: 29), "look: no answer, nothing sent blind")
    check(!ScrobbleRules.waitsForTheLook(apiCode: 17), "look: a private profile doesn't stop the send")
}

// The live watch (LivePlay): one reading a second, as the scrobbler's ticker gives them.
func live(_ length: Double, at t0: Date = now) -> LivePlay {
    LivePlay(item: 7, artist: "Charli xcx", title: "360", album: "Brat", albumArtist: "Charli xcx", duration: length,
             started: t0, since: t0, position: 0)
}
// Plays `secs` seconds from `from` (position moving), returns the steps that weren't .none.
func play(_ l: inout LivePlay, from: Double, secs: Int, t0: Date) -> [LivePlay.Step] {
    var out: [LivePlay.Step] = []
    for k in 1...secs {
        let s = l.step(position: from + Double(k), playing: true, now: t0.addingTimeInterval(Double(k)))
        if s != .none { out.append(s) }
    }
    return out
}

// Threshold: half the length or four minutes, longer than 30 s.
do {
    var l = live(200)
    let steps = play(&l, from: 0, secs: 120, t0: now)
    check(steps == [.counted], "live: a 3:20 song counts once, at 1:40", "\(steps)")
    check(l.sent, "live: and is marked sent")
    var long = live(900)
    let first = play(&long, from: 0, secs: 239, t0: now)
    check(first.isEmpty, "live: a 15 min song hasn't counted at 3:59")
    check(long.step(position: 240, playing: true, now: now.addingTimeInterval(240)) == .counted, "live: and counts at 4:00")
    var short = live(25)
    check(play(&short, from: 0, secs: 25, t0: now).isEmpty, "live: a 25 s song never counts")
    check(short.skipNote(at: now.addingTimeInterval(25)) == "Under 30 seconds", "live: and is noted as under 30 s")
}

// Pauses: reported (pause/resume) and unreported (the position stops while the player still says playing, S6).
do {
    var l = live(300)
    _ = play(&l, from: 0, secs: 60, t0: now)
    l.pause(at: now.addingTimeInterval(60))
    check(abs(l.progress(at: now.addingTimeInterval(600)) - 60) < 0.01, "pause: time paused isn't listening")
    l.resume(at: now.addingTimeInterval(600))
    check(abs(l.progress(at: now.addingTimeInterval(630)) - 90) < 0.01, "pause: resumed, it counts on")
    // S6: stuck at 60 s for ten minutes while "playing".
    var f = live(300)
    _ = play(&f, from: 0, secs: 60, t0: now)
    var counted = false
    for k in 61...660 { if f.step(position: 60, playing: true, now: now.addingTimeInterval(Double(k))) == .counted { counted = true } }
    check(!counted, "S6 a frozen position never reaches the threshold")
    check(f.progress(at: now.addingTimeInterval(660)) < 70, "S6 frozen time isn't listening", "\(f.progress(at: now.addingTimeInterval(660)))")
    // Moves again: listening resumes from there.
    let after = play(&f, from: 60, secs: 100, t0: now.addingTimeInterval(660))
    check(after == [.counted], "S6 moving again, it counts at half way", "\(after)")
}

// Restarts (S8): a single reading near 0 is a route change, two in a row are a real restart.
do {
    var l = live(200)
    _ = play(&l, from: 0, secs: 150, t0: now)
    check(l.sent, "S8 setup: counted")
    let t = now.addingTimeInterval(151)
    check(l.step(position: 0, playing: true, now: t) == .none, "S8 one reading at 0: nothing yet")
    let back = l.step(position: 152, playing: true, now: t.addingTimeInterval(1))
    check(back == .none && l.sent && !l.restartSeen, "S8 the position comes back: same play, still sent", "\(back)")
    _ = l.step(position: 2, playing: true, now: t.addingTimeInterval(2))
    let again = l.step(position: 3, playing: true, now: t.addingTimeInterval(3))
    if case .restarted(let old) = again {
        check(old.sent, "S8 two readings near the start: a restart, the old play kept")
        check(!l.sent && l.base == old.base + 1, "S8 the new play starts unsent, one more in the counts")
    } else { check(false, "S8 two readings near the start: a restart", "\(again)") }
    // A restart early in a song (under 30 s heard) is a seek, not a new play.
    var e = live(200)
    _ = play(&e, from: 0, secs: 20, t0: now)
    _ = e.step(position: 1, playing: true, now: now.addingTimeInterval(21))
    check(e.step(position: 2, playing: true, now: now.addingTimeInterval(22)) == .none, "S8 seeking back in the first 30 s isn't a restart")
}

// Same song announced again (S12): ID 0 songs are the same only by title; going back in position is a new play.
do {
    var l = live(200); l.position = 50
    check(l.isSame(item: 7, title: "360", position: 51), "S12 same ID, moving on: the same play")
    check(!l.isSame(item: 7, title: "360", position: 10), "S12 same ID, back near the start: a new play")
    let z = LivePlay(item: 0, artist: "a", title: "One", album: "", albumArtist: "", duration: 200, started: now, position: 50)
    check(z.isSame(item: 0, title: "One", position: 52), "S12 ID 0 with the same title: the same play")
    check(!z.isSame(item: 0, title: "Two", position: 52), "S12 ID 0 with another title: a new song")
    check(!l.isSame(item: 8, title: "360", position: 52), "S12 another ID: a new song")
}

// Now playing once per play (S7), again only once it may have lapsed.
do {
    var l = live(200)
    check(l.announceDue(at: now), "S7 never told: due")
    l.announced = now
    check(!l.announceDue(at: now.addingTimeInterval(60)), "S7 told a minute ago: not again")
    check(l.announceDue(at: now.addingTimeInterval(200)), "S7 told a song's length ago: due again")
    var long = live(3600); long.announced = now
    check(!long.announceDue(at: now.addingTimeInterval(500)) && long.announceDue(at: now.addingTimeInterval(600)), "S7 at most every 10 min")
}

// Skips (S10): one that went on in the back isn't noted; under 10 s heard isn't noted.
do {
    var l = live(200)
    _ = play(&l, from: 0, secs: 40, t0: now)
    check(l.skipNote(at: now.addingTimeInterval(40)) == "Skipped before half way", "S10 skipped at 0:40: noted")
    l.lapsed = true
    check(l.skipNote(at: now.addingTimeInterval(40)) == nil, "S10 lapsed into the back: not noted")
    var q = live(200)
    _ = play(&q, from: 0, secs: 5, t0: now)
    check(q.skipNote(at: now.addingTimeInterval(5)) == nil, "S10 under 10 s heard: not noted")
}

// Queue dedupe, signature and form (S11).
do {
    let q = [PendingScrobble(artist: "a", title: "t", album: "", albumArtist: "", started: 1000, duration: 200, how: "live", item: 7)]
    check(ScrobbleRules.queued(q, item: 7, started: 1020), "queue: the same song within 30 s is queued already")
    check(!ScrobbleRules.queued(q, item: 7, started: 1300), "queue: a later play of it isn't")
    check(!ScrobbleRules.queued(q, item: 8, started: 1000), "queue: another song isn't")
    let base = ScrobbleRules.signatureBase(["method": "track.love", "api_key": "K", "sk": "S", "artist": "A", "format": "json", "callback": "x"], secret: "Z")
    check(base == "api_keyKartistAmethodtrack.loveskSZ", "sign: sorted names, no format/callback, secret last", base)
    let f = ScrobbleRules.form(["artist": "Björk", "track": "Jóga & Hyperballad", "x": "a+b=c"])
    check(f == "artist=Bj%C3%B6rk&track=J%C3%B3ga%20%26%20Hyperballad&x=a%2Bb%3Dc", "S11 form: UTF-8 escaped, reserved escaped", f)
}

// His calendar (LocalDay, LFMCalendar.swift), in New York: days turn at his midnight, through the clock changes.
do {
    func uts(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0) -> Int {
        var c = DateComponents(); c.year = y; c.month = mo; c.day = d; c.hour = h; c.minute = mi
        return Int(Calendar(identifier: .gregorian).date(from: c)!.timeIntervalSince1970)
    }
    let late = uts(2026, 12, 16, 23, 59), early = uts(2026, 12, 17, 0, 1)
    check(LocalDay.key(early) - LocalDay.key(late) == 1, "day: 11:59 PM and 12:01 AM are two days")
    check(LocalDay.key(uts(2026, 12, 16, 0, 1)) == LocalDay.key(late), "day: one day from midnight to midnight")
    check(LocalDay.hour(late) == 23 && LocalDay.hour(early) == 0, "hour: his hour, not UTC's")
    // Spring forward (Mar 8 2026) and fall back (Nov 1 2026): still one key a day, hours as the clock read.
    check(LocalDay.key(uts(2026, 3, 9, 0, 30)) - LocalDay.key(uts(2026, 3, 8, 23, 30)) == 1, "day: across spring forward")
    check(LocalDay.key(uts(2026, 11, 1, 23, 30)) == LocalDay.key(uts(2026, 11, 1, 0, 30)), "day: the 25-hour day is one day")
    check(LocalDay.hour(uts(2026, 3, 8, 3, 30)) == 3, "hour: after spring forward")
    let k = LocalDay.key(late)
    check(LocalDay.key(Int(LocalDay.date(k).timeIntervalSince1970)) == k, "day: date(key) is that day's midnight")
    check(LocalDay.hour(Int(LocalDay.date(k).timeIntervalSince1970)) == 0, "day: date(key) is at 0:00")
    check(LocalDay.month(k) == 2026 * 12 + 11, "month: December 2026", "\(LocalDay.month(k))")
    check(LocalDay.month(LocalDay.key(uts(2024, 2, 29, 12))) == 2024 * 12 + 1, "month: Feb 29 2024 is February")
    check(LocalDay.month(LocalDay.key(uts(2000, 3, 1, 12))) == 2000 * 12 + 2, "month: Mar 1 2000 is March")
    check(LocalDay.month(LocalDay.key(uts(1999, 12, 31, 12))) == 1999 * 12 + 11, "month: Dec 31 1999 is December")
}

// S5: after a call, the history is read again from the earliest caught-up play sent (live plays are never behind).
do {
    func p(_ started: Int, _ how: String) -> PendingScrobble {
        PendingScrobble(artist: "a", title: "t\(started)", album: "", albumArtist: "", started: started, duration: 200, how: how, item: UInt64(started))
    }
    check(ScrobbleRules.recheckFrom([p(500, "caught up"), p(300, "caught up"), p(900, "live")], current: nil) == 300,
          "S5 re-read from the earliest caught-up play")
    check(ScrobbleRules.recheckFrom([p(900, "live")], current: nil) == nil, "S5 live plays alone: nothing to re-read")
    check(ScrobbleRules.recheckFrom([p(500, "caught up")], current: 200) == 200, "S5 an earlier pending re-read stands")
    check(ScrobbleRules.recheckFrom([p(100, "caught up")], current: 200) == 100, "S5 across two calls, the earliest of both")
}

// Already on Last.fm (another scrobbler): same song by name, accents and case aside, within its window.
do {
    let q = PendingScrobble(artist: "Björk", title: "Jóga", album: "", albumArtist: "", started: 10_000, duration: 300, how: "caught up", item: 1)
    check(ScrobbleRules.alreadyThere(q, [(artist: "bjork", title: "JOGA", uts: 10_100)]), "dedupe: the same play from another scrobbler")
    check(!ScrobbleRules.alreadyThere(q, [(artist: "Björk", title: "Jóga", uts: 10_200)]), "dedupe: a length apart is another play")
    check(!ScrobbleRules.alreadyThere(q, [(artist: "Björk", title: "Hunter", uts: 10_000)]), "dedupe: another song at that time")
}

// Free ranges (#61): any days, either order, whole days, never past now.
do {
    func uts(_ y: Int, _ mo: Int, _ d: Int, _ h: Int) -> Int {
        var c = DateComponents(); c.year = y; c.month = mo; c.day = d; c.hour = h
        return Int(Calendar(identifier: .gregorian).date(from: c)!.timeIntervalSince1970)
    }
    let now = uts(2026, 12, 16, 15)
    let a = LocalDay.key(year: 2026, month: 12, day: 3), b = LocalDay.key(year: 2026, month: 12, day: 9)
    let s = LocalDay.span(b, a, now: now)
    check(s.from == uts(2026, 12, 3, 0) && s.to == uts(2026, 12, 10, 0), "range: Dec 3-9 is midnight to midnight, either order")
    let one = LocalDay.span(a, a, now: now)
    check(one.to - one.from == 86400, "range: one day is 24 h")
    let today = LocalDay.span(LocalDay.key(now), LocalDay.key(now), now: now)
    check(today.to == now + 1, "range: today stops at now")
    check(LocalDay.pastDay(now: now) == (now - 86400, now + 1), "range: the past day is the last 24 h")
    let lm = LocalDay.lastMonth(now: now)
    check(lm.from == uts(2026, 11, 1, 0) && lm.to == uts(2026, 12, 1, 0), "range: last month is November, whole")
    let jan = LocalDay.lastMonth(now: uts(2027, 1, 5, 9))
    check(jan.from == uts(2026, 12, 1, 0), "range: in January, last month is December")
    check(LocalDay.daysIn(month: 2, year: 2028) == 29 && LocalDay.daysIn(month: 2, year: 2027) == 28 && LocalDay.daysIn(month: 4, year: 2027) == 30,
          "picker: days in a month, leap years")
    check(LocalDay.parts(a) == (2026, 12, 3), "picker: a day key back to its date")
    check(LocalDay.parts(LocalDay.key(year: 2026, month: 3, day: 8)) == (2026, 3, 8), "picker: the spring-forward day")
}

// The files behind the scrobbler (FileLane, 12-23): written off the main thread, in the order asked for, the newest
// contents last, all of it on disk after a drain, and a live play in the counts before the next catch-up reads them.
do {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lane-\(getpid())")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let log = dir.appendingPathComponent("log.json"), counts = dir.appendingPathComponent("counts.json")
    let lane = FileLane("test")
    for i in 0..<200 { lane.write(log) { Data("\(i)".utf8) } }
    lane.drain()
    check((try? String(contentsOf: log, encoding: .utf8)) == "199", "files: the newest contents are the ones kept")
    // Counts taken, a play counted live, then read: the read is after both, whatever thread asked.
    let taken: [UInt64: Int] = [1: 4, 2: 9]
    lane.step { PlayCounts.write(taken, counts) }
    lane.step { PlayCounts.countLive(1, base: 4, counts) }
    let got = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var before: [UInt64: Int] = [:]
    Task { before = await lane.value { PlayCounts.read(counts) }; got.signal() }
    got.wait()
    check(before == [1: 5, 2: 9], "files: catch-up reads the counts after a live play is in them", "\(before)")
    // So the same play, its library count now risen, is not found a second time; without the step it would be.
    let lib = [song(1, plays: 5, lastAgo: 60), song(2, plays: 9, lastAgo: 9000)]
    check(ScrobbleRules.caughtUp(lib, before: before, now: now, queue: [], sent: []).isEmpty, "files: a play counted live is not caught up again")
    check(ScrobbleRules.caughtUp(lib, before: taken, now: now, queue: [], sent: []).count == 1, "files: control, the counts before it would send it twice")
    // Closed after the queue was written and before the counts were: the play is in the queue, and catch-up sees it there.
    let started = Int(now.timeIntervalSince1970) - 60 - 210
    let held = [PendingScrobble(artist: "Charli xcx", title: "Club classics 1", album: "Brat", albumArtist: "Charli xcx", started: started, duration: 210, how: "live", item: 1)]
    check(ScrobbleRules.caughtUp(lib, before: taken, now: now, queue: held, sent: []).isEmpty, "files: closed between the queue and the counts, the play is still sent once")
    // Counts never taken: a live play doesn't begin them (the first look must take every song's).
    let none = dir.appendingPathComponent("none.json")
    PlayCounts.countLive(3, base: 0, none)
    check(PlayCounts.read(none).isEmpty, "files: a live play never begins the counts by itself")
    try? FileManager.default.removeItem(at: dir)
}

// Taste (a friend's page): alike lists score high, unrelated ones zero, one shared obsession doesn't make a match.
do {
    let me = [("Charli xcx", 900), ("Caroline Polachek", 400), ("SOPHIE", 300), ("Kate Bush", 50)]
    check(abs(TasteMatch.score(me, me) - 1) < 1e-9, "taste: the same list is a perfect match")
    check(TasteMatch.score(me, [("Slayer", 500), ("Metallica", 300)]) == 0, "taste: nothing shared is zero")
    let one = TasteMatch.score(me, [("Charli xcx", 5000), ("Slayer", 900), ("Metallica", 800), ("Megadeth", 700), ("Anthrax", 600)])
    check(one < 0.45, "taste: one shared artist alone isn't very high", "\(one)")
    check(TasteMatch.word(0.7) == "super" && TasteMatch.word(0.2) == "medium" && TasteMatch.word(0.01) == "very low", "taste: the tasteometer's words")
    check(TasteMatch.shared(me, [("kate bush", 100), ("SOPHIE", 10), ("Slayer", 3)]) == ["SOPHIE", "Kate Bush"], "taste: shared artists, case aside, most shared first")
    check(TasteMatch.score([], me) == 0, "taste: an empty list scores zero")
}


// #61: a custom range over a clock change. New York, 2026: forward on March 8, back on November 1.
do {
    func uts(_ y: Int, _ mo: Int, _ d: Int, _ h: Int) -> Int {
        var c = DateComponents(); c.year = y; c.month = mo; c.day = d; c.hour = h
        return Int(Calendar(identifier: .gregorian).date(from: c)!.timeIntervalSince1970)
    }
    let end = uts(2026, 12, 22, 21)
    func key(_ mo: Int, _ d: Int) -> Int { LocalDay.key(year: 2026, month: mo, day: d) }
    let spring = LocalDay.span(key(3, 8), key(3, 8), now: end), fall = LocalDay.span(key(11, 1), key(11, 1), now: end)
    check(spring.from == uts(2026, 3, 8, 0) && spring.to == uts(2026, 3, 9, 0) && spring.to - spring.from == 23 * 3600, "clock change: the spring day is its own 23 hours", "\(spring)")
    check(fall.from == uts(2026, 11, 1, 0) && fall.to == uts(2026, 11, 2, 0) && fall.to - fall.from == 25 * 3600, "clock change: the autumn day is its own 25 hours", "\(fall)")
    let across = LocalDay.span(key(10, 30), key(11, 3), now: end)
    check(across.from == uts(2026, 10, 30, 0) && across.to == uts(2026, 11, 4, 0), "clock change: a range across it is midnight to midnight")
    check(LocalDay.key(across.to - 1) == key(11, 3) && LocalDay.key(across.to) == key(11, 4), "clock change: the last second is the last day's, the next is the day after's")
    check((0..<25).allSatisfy { LocalDay.key(fall.from + $0 * 3600) == key(11, 1) }, "clock change: every hour of the 25 is that day")
    let days = Set((0..<400).map { LocalDay.key(Int(LocalDay.date(key(1, 1) + $0).timeIntervalSince1970)) - $0 })
    check(days == [key(1, 1)], "clock change: every midnight of a year is its own day")
    setenv("TZ", "Australia/Sydney", 1); NSTimeZone.resetSystemTimeZone()
    let syd = LocalDay.key(year: 2026, month: 10, day: 4)
    check(LocalDay.hour(Int(LocalDay.date(syd).timeIntervalSince1970)) == 0, "clock change: midnight in Sydney the day it springs forward")
    setenv("TZ", "America/New_York", 1); NSTimeZone.resetSystemTimeZone()
}

// The heart and the tags (Settle): one send at a time, the last press last, back to what was confirmed.
do {
    var s = Settle(false)
    check(s.press(true) == true && s.sending == true, "settle: a press goes out at once")
    check(s.press(false) == nil && s.press(true) == nil, "settle: presses while one is out wait for it")
    var r = s.answered(true)
    check(r.send == nil && !r.failed && s.confirmed && s.settled, "settle: love, unlove, love ends loved with one send")
    _ = s.press(false); _ = s.press(true); _ = s.press(false)
    r = s.answered(true)
    check(r.send == nil && !s.confirmed && s.settled, "settle: the last press is the one that stands")
    _ = s.press(true); r = s.answered(false)
    check(r.failed && !s.wanted && s.settled, "settle: a failure goes back to the confirmed state")
    s = Settle(false)
    _ = s.press(true); _ = s.press(false)
    r = s.answered(false)
    check(r.send == false && !r.failed, "settle: a failed love he has taken back is still taken back on Last.fm")
    r = s.answered(false)
    check(!r.failed && !s.wanted, "settle: nothing to say when the end is where it began")
    s = Settle(false)
    _ = s.press(true); _ = s.press(false); _ = s.answered(true)
    r = s.answered(false)
    check(r.failed && s.wanted, "settle: the second send failing goes back to the first, which arrived")
    s = Settle(false); _ = s.press(true); s.heard(false)
    r = s.answered(true)
    check(r.send == false, "settle: the widget's newer word is sent after the one that was out")
    s = Settle(false); s.heard(true)
    check(s.confirmed && s.settled && s.press(true) == nil, "settle: the widget's word is confirmed already")
}

// The one rule for a week and for N days (LocalDay.last, 12-23): his days, today so far and the N - 1 before it.
do {
    setenv("TZ", "America/New_York", 1); tzset(); NSTimeZone.resetSystemTimeZone()
    func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0) -> Int {
        var c = DateComponents(); c.year = y; c.month = mo; c.day = d; c.hour = h; c.minute = mi
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/New_York")!
        return Int(cal.date(from: c)!.timeIntervalSince1970)
    }
    let now = at(2026, 12, 23, 21, 40)
    let w = LocalDay.last(days: 7, now: now)
    check(w.from == at(2026, 12, 17, 0), "week: 7 days on the 23rd begin at the 17th's midnight", "\(w.from)")
    check(w.to == now + 1, "week: and run to now")
    let byDate = LocalDay.span(LocalDay.key(year: 2026, month: 12, day: 17), LocalDay.key(year: 2026, month: 12, day: 23), now: now)
    check(byDate.from == w.from && byDate.to == w.to, "week: dec 17 to dec 23 by date is the same stretch as 7 days")
    check(LocalDay.last(days: 7, now: at(2026, 12, 23, 0, 5)).from == w.from, "week: the same seven days at five past midnight as at night")
    check(LocalDay.last(days: 1, now: now).from == at(2026, 12, 23, 0), "week: one day is today")
    let b = LocalDay.before(days: 7, now: now)
    check(b.from == at(2026, 12, 10, 0) && b.to == at(2026, 12, 16, 21, 40) + 1, "week: the week before is the seven days before those, to the same time of day", "\(b)")
    // Across the clocks going back (Nov 1, a 25-hour day): still his days, from a midnight.
    let fall = LocalDay.last(days: 7, now: at(2026, 11, 4, 12))
    check(fall.from == at(2026, 10, 29, 0), "week: seven of his days across the clock change", "\(fall.from)")
    check(LocalDay.last(days: 30, now: now).from == at(2026, 11, 24, 0), "30 days: today and the 29 before")
}

// The history file (LFMHistoryFile.swift), run 185's false zeros: Home's week "0", Charts "Nothing played in this stretch".
// A file left as iOS leaves it when it ends the app (the journal not folded in, nobody holding it), then the writer and the
// two readers arriving together, each on its own thread, as a launch does. With no wait (how it was) questions are refused
// and were read as "no rows"; with the app's wait, and with the writer first, every one is answered.
do {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lfm-history-\(getpid())")
    try? FileManager.default.removeItem(at: dir)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    var said: [String] = []
    let saidLock = NSLock()
    HistoryFile.listen { s in saidLock.lock(); said.append(s); saidLock.unlock() }
    // A history of 30,000 plays, read in full, still in its journal.
    let seed = dir.appendingPathComponent("seed.sqlite").path
    let w = HistoryFile.openWriter(seed)
    HistoryFile.exec(w, "PRAGMA wal_autocheckpoint=0")
    HistoryFile.exec(w, "BEGIN")
    var ins: OpaquePointer?
    sqlite3_prepare_v2(w, "INSERT INTO plays(uts, artist, album, track, day, hour, month) VALUES(?, 'a' || (? % 400), 'b', 't' || ?, ? / 86400, 0, 0)", -1, &ins, nil)
    for i in 0..<30_000 {
        sqlite3_reset(ins)
        for k in 1...4 { sqlite3_bind_int64(ins, Int32(k), sqlite3_int64(1_700_000_000 + i * 240)) }
        sqlite3_step(ins)
    }
    sqlite3_finalize(ins)
    HistoryFile.exec(w, "INSERT OR REPLACE INTO meta(k, v) VALUES('complete', '1')")
    HistoryFile.exec(w, "COMMIT")
    check(HistoryFile.number(w, "SELECT COUNT(*) FROM plays") == 30_000, "history file: the seed holds its plays")

    // One launch after the app was ended: the file and its journal as they lay, no index beside them.
    final class Tally: @unchecked Sendable { let lock = NSLock(); var refused = 0, wrong = 0
        func add(_ n: Int?, _ want: Int) { lock.lock(); if n == nil { refused += 1 } else if n != want { wrong += 1 }; lock.unlock() } }
    func launch(_ round: Int, patience: Int32, writerFirst: Bool, _ t: Tally) {
        let path = dir.appendingPathComponent("r\(round).sqlite").path
        for s in ["", "-wal"] { try? FileManager.default.removeItem(atPath: path + s); try? FileManager.default.copyItem(atPath: seed + s, toPath: path + s) }
        try? FileManager.default.removeItem(atPath: path + "-shm")
        let go = DispatchSemaphore(value: 0), done = DispatchGroup()
        var first: OpaquePointer?
        if writerFirst { first = HistoryFile.openWriter(path, patience: patience) }
        // The writer asks what the read had reached (HistoryDB.standing); each reader asks for a count (a chart, a tile).
        for who in 0..<3 {
            done.enter()
            Thread.detachNewThread {
                go.wait()
                let db = who == 0 ? (first ?? HistoryFile.openWriter(path, patience: patience)) : HistoryFile.openReader(path, patience: patience)
                if who == 0 { t.add(HistoryFile.number(db, "SELECT COUNT(*) FROM meta WHERE k = 'complete' AND v = '1'"), 1) }
                t.add(HistoryFile.number(db, "SELECT COUNT(*) FROM plays"), 30_000)
                sqlite3_close(db)
                done.leave()
            }
        }
        for _ in 0..<3 { go.signal() }
        done.wait()
        for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + s) }
    }
    let rounds = 30
    let old = Tally(), waits = Tally(), app = Tally()
    for r in 0..<rounds { launch(r, patience: 0, writerFirst: false, old) }
    let saidOld = said.count
    for r in 0..<rounds { launch(r, patience: HistoryFile.patience, writerFirst: false, waits) }
    for r in 0..<rounds { launch(r, patience: HistoryFile.patience, writerFirst: true, app) }
    check(old.refused > 0, "history file: control, with no wait the three arriving together are refused", "\(old.refused) of \(rounds * 4) questions")
    check(old.wrong == 0, "history file: control, a refused question is the only fault (none answered wrong)", "\(old.wrong)")
    check(saidOld >= old.refused, "history file: every refusal is said in the log", "\(saidOld) lines for \(old.refused)")
    check(waits.refused == 0 && waits.wrong == 0, "history file: each waiting its turn, all are answered", "\(waits.refused) refused, \(waits.wrong) wrong")
    check(app.refused == 0 && app.wrong == 0, "history file: the app's way (the writer first, then the readers), all are answered", "\(app.refused) refused, \(app.wrong) wrong")
    check(said.count == saidOld, "history file: and nothing is refused on the way", "\(said.dropFirst(saidOld).prefix(3))")
    print("     history file: no wait \(old.refused) refused of \(rounds * 4); waiting \(waits.refused); the app's way \(app.refused)")
    sqlite3_close(w)
    HistoryFile.listen { _ in }
}

// The last two weeks read again at every launch (HistorySync.recheck): only a whole answer may take the place of what is
// kept. An answer of 200 with nothing in it, or a page short, would have emptied the stretch.
do {
    check(HistoryFile.whole(total: 412, got: 412, kept: 409), "recheck: a whole answer replaces the stretch")
    check(HistoryFile.whole(total: 412, got: 413, kept: 409), "recheck: a play that arrived between two pages is still whole")
    check(!HistoryFile.whole(total: nil, got: 0, kept: 409), "recheck: an answer with no count takes nothing out")
    check(!HistoryFile.whole(total: nil, got: 200, kept: 409), "recheck: plays with no count take nothing out")
    check(!HistoryFile.whole(total: 412, got: 200, kept: 409), "recheck: a page short takes nothing out")
    check(!HistoryFile.whole(total: 0, got: 0, kept: 409), "recheck: nothing at all never replaces plays that are kept")
    check(HistoryFile.whole(total: 0, got: 0, kept: 0), "recheck: two weeks with nothing played, nothing kept, is whole")
}

// What is counted from all of his plays and kept across launches (the all-time chart) is counted again only when the plays
// kept have changed (HistoryFile.changed, said by whoever changes them); and the two weeks read again at every launch
// change nothing when they are, play for play, what is kept (HistoryFile.holds).
do {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lfm-changes-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let w = HistoryFile.openWriter(dir.appendingPathComponent("h.sqlite").path)
    func keep(_ uts: Int, _ artist: String, _ album: String, _ track: String) {
        HistoryFile.exec(w, "INSERT OR IGNORE INTO plays(uts, artist, album, track, day, hour, month) VALUES(\(uts), '\(artist)', '\(album)', '\(track)', 0, 0, 0)")
    }
    check(HistoryFile.changes(w) == 0, "changes: a file from before they were counted reads 0", "\(String(describing: HistoryFile.changes(w)))")
    check(HistoryFile.changed(w) && HistoryFile.changes(w) == 1, "changes: one change is counted")
    check(HistoryFile.changed(w) && HistoryFile.changed(w) && HistoryFile.changes(w) == 3, "changes: and each one after it")
    // (Control: a change that was not kept is not counted.)
    HistoryFile.exec(w, "BEGIN IMMEDIATE"); keep(50, "a", "b", "t"); HistoryFile.changed(w); HistoryFile.exec(w, "ROLLBACK")
    check(HistoryFile.changes(w) == 3 && HistoryFile.number(w, "SELECT COUNT(*) FROM plays") == 0, "changes: a change rolled back is not counted")
    check(HistoryFile.changes(nil) == nil, "changes: a file that is not open gives no number, not 0")
    keep(100, "a", "b", "t1"); keep(200, "a", "b", "t2"); keep(200, "c", "", "t9"); keep(300, "a", "b2", "t3"); keep(900, "z", "y", "x")
    let rows = [Row(uts: 100, artist: "a", album: "b", track: "t1", image: nil), Row(uts: 200, artist: "a", album: "b", track: "t2", image: "u"),
                Row(uts: 200, artist: "c", album: "", track: "t9", image: nil), Row(uts: 300, artist: "a", album: "b2", track: "t3", image: nil)]
    check(HistoryFile.holds(w, from: 100, to: 300, rows) == true, "holds: the same plays at the same seconds are held")
    check(HistoryFile.holds(w, from: 100, to: 300, rows + [rows[1]]) == true, "holds: a play sent twice (it sat on two pages) is still the same plays")
    check(HistoryFile.holds(w, from: 100, to: 300, Array(rows.dropLast())) == false, "holds: a play Last.fm no longer has is a change")
    check(HistoryFile.holds(w, from: 100, to: 300, rows + [Row(uts: 250, artist: "n", album: "", track: "new", image: nil)]) == false, "holds: a play not yet kept is a change")
    check(HistoryFile.holds(w, from: 100, to: 300, rows.map { $0.uts == 300 ? Row(uts: 300, artist: "a", album: "b3", track: "t3", image: nil) : $0 }) == false, "holds: an album Last.fm has changed is a change")
    check(HistoryFile.holds(w, from: 100, to: 300, rows.map { $0.uts == 100 ? Row(uts: 101, artist: "a", album: "b", track: "t1", image: nil) : $0 }) == false, "holds: the same play a second later is a change")
    check(HistoryFile.holds(w, from: 100, to: 900, rows) == false, "holds: a play kept in the stretch that Last.fm did not send is a change")
    check(HistoryFile.holds(w, from: 400, to: 800, []) == true, "holds: nothing kept and nothing sent is held")
    check(HistoryFile.holds(w, from: 100, to: 300, []) == false, "holds: nothing sent where plays are kept is a change")
    check(HistoryFile.holds(nil, from: 100, to: 300, rows) == nil, "holds: a file that is not open is not known to hold anything")
    sqlite3_close(w)
}

// One name per artist, as Last.fm has it (LFMNames.swift). The rule first: only names Last.fm's own list lacks, only
// when the counts add up to Last.fm's exactly.
do {
    let history = ["Alpha": 1200, "ALPHA (live)": 345, "Beta": 40, "beta": 2, "Gamma feat. X": 7, "Delta": 5, "Odd": 3, "Lone": 9, "Chi": 4]
    let lastfm = ["Alpha": 1545, "Beta": 42, "Gamma": 7, "Delta": 5, "Omega": 13, "Lone 2": 10]
    let answers = ["ALPHA (live)": "Alpha", "beta": "Beta", "Gamma feat. X": "Gamma", "Odd": "", "Lone": "Lone 2", "Chi": "Psi"]
    let plan = Names.plan(history: history, lastfm: lastfm, answers: answers)
    let pairs = plan.pairs.map { $0.was + ">" + $0.now }.sorted()
    check(pairs == ["ALPHA (live)>Alpha", "Gamma feat. X>Gamma", "beta>Beta"], "names: the three whose counts add up are renamed", "\(pairs)")
    check(plan.expect == ["Alpha": 1545, "Beta": 42, "Gamma": 7], "names: each to Last.fm's own count", "\(plan.expect)")
    let left = Dictionary(uniqueKeysWithValues: plan.left.map { ($0.name, $0.why) })
    check(left["Odd"] != nil && left["Lone"]?.contains("add up") == true && left["Chi"]?.contains("does not have") == true && left.count == 3,
          "names: no answer, counts that do not add up (9 against 10), and a name Last.fm's list lacks are left", "\(left)")
    check(!pairs.contains { $0.hasPrefix("Delta") }, "names: a name Last.fm's list has is never asked about")
    // (Controls: one play more or less at Last.fm and the pair is not taken; an answer not yet asked is waited for.)
    var off = lastfm; off["Alpha"] = 1544
    check(!Names.plan(history: history, lastfm: off, answers: answers).pairs.contains { $0.now == "Alpha" }, "names: one play short at Last.fm and nothing is renamed to that name")
    var two = history; two["Alpha II"] = 5; var twoL = lastfm; twoL["Alpha"] = 1550
    var twoA = answers
    check(!Names.plan(history: two, lastfm: twoL, answers: twoA).pairs.contains { $0.now == "Alpha" }, "names: a second name not asked about yet holds its group back")
    twoA["Alpha II"] = "Alpha"
    check(Names.plan(history: two, lastfm: twoL, answers: twoA).pairs.filter { $0.now == "Alpha" }.count == 2, "names: and once it is answered both go together")
    check(Names.plan(history: history, lastfm: lastfm, answers: ["Odd": "Odd"]).pairs.isEmpty, "names: its own name back is no other name")
}

// Then the file: all of it or nothing, each play's first name beside it, later plays following, the two weeks read again
// compared by the names they were sent under, and everything put back.
do {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lfm-names-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    var said: [String] = []
    HistoryFile.listen { said.append($0) }
    let w = HistoryFile.openWriter(dir.appendingPathComponent("h.sqlite").path)
    func n(_ sql: String) -> Int { HistoryFile.number(w, sql) ?? -1 }
    func dump() -> [String] { (Names.texts(w, "SELECT uts, artist, album, track FROM plays ORDER BY uts, artist, track") ?? []).map { $0.joined(separator: "|") } }
    var rows: [Row] = []
    for i in 0..<30 { rows.append(Row(uts: 1000 + i * 200, artist: i % 3 == 0 ? "ALPHA (live)" : "Alpha", album: i % 2 == 0 ? "One" : "", track: "t\(i % 7)", image: i % 2 == 0 ? "http://x/one.jpg" : nil)) }
    for i in 0..<5 { rows.append(Row(uts: 9000 + i * 200, artist: "Gamma feat. X", album: "G", track: "g\(i)", image: "http://x/g.jpg")) }
    for i in 0..<4 { rows.append(Row(uts: 12000 + i * 200, artist: "Lone", album: "", track: "l\(i)", image: nil)) }
    HistoryFile.exec(w, "BEGIN"); let first = HistoryFile.put(w, rows, names: [:]); HistoryFile.exec(w, "COMMIT")
    check(first.added == 39 && first.refused == 0 && n("SELECT COUNT(*) FROM spelled") == 0, "names: plays kept with no names renamed are kept as sent")
    Names.run(w, "INSERT INTO durations(artist, track, secs) VALUES('ALPHA (live)', 't0', 200)")
    Names.run(w, "INSERT INTO filled(artist, album) VALUES('ALPHA (live)', 'One')")
    Names.run(w, "INSERT INTO meta(k, v) VALUES('canon', 'x')")
    let before = dump(), changes = HistoryFile.changes(w) ?? -1
    let pairs = [(was: "ALPHA (live)", now: "Alpha"), (was: "Gamma feat. X", now: "Gamma")]
    // (Controls first: a count that is not Last.fm's, and two plays that would become one, change nothing at all.)
    check(Names.rename(w, pairs, expect: ["Alpha": 31, "Gamma": 99]) == 0 && dump() == before && n("SELECT COUNT(*) FROM spelled") == 0 && n("SELECT COUNT(*) FROM names") == 0
          && HistoryFile.changes(w) == changes && n("SELECT COUNT(*) FROM meta WHERE k = 'canon'") == 1, "names: a count that is not Last.fm's and nothing is renamed, nothing at all changed")
    Names.run(w, "INSERT INTO plays(uts, artist, album, track, day, hour, month) VALUES(1000, 'Alpha', 'One', 't0', 0, 0, 0)")
    let clash = dump()
    check(Names.rename(w, [pairs[0]], expect: ["Alpha": 31]) == 0 && dump() == clash, "names: the same song at the same second under both names and that name is not renamed")
    Names.run(w, "DELETE FROM plays WHERE uts = 1000 AND artist = 'Alpha'")
    check(dump() == before, "names: (the file as it was before the controls)")
    check(Names.rename(w, pairs, expect: ["Alpha": 30, "Gamma": 5]) == 2, "names: renamed when every count is Last.fm's")
    check(n("SELECT COUNT(*) FROM plays") == 39 && n("SELECT COUNT(*) FROM plays WHERE artist = 'Alpha'") == 30 && n("SELECT COUNT(*) FROM plays WHERE artist IN ('ALPHA (live)', 'Gamma feat. X')") == 0
          && n("SELECT COUNT(*) FROM plays WHERE artist = 'Gamma'") == 5, "names: as many plays as before, under Last.fm's names")
    check(n("SELECT COUNT(*) FROM spelled") == 15 && n("SELECT COUNT(*) FROM spelled WHERE was = 'ALPHA (live)' AND artist = 'Alpha'") == 10, "names: each renamed play has the name it was sent under beside it")
    check(n("SELECT COUNT(*) FROM art WHERE artist = 'Alpha' AND album = 'One'") == 1 && n("SELECT COUNT(*) FROM art WHERE artist = 'Gamma'") == 1
          && n("SELECT COUNT(*) FROM durations WHERE artist = 'Alpha' AND track = 't0'") == 1 && n("SELECT COUNT(*) FROM filled WHERE artist = 'Alpha'") == 1, "names: covers, lengths and filled albums follow")
    check(HistoryFile.changes(w) == changes + 1 && n("SELECT COUNT(*) FROM meta WHERE k = 'canon'") == 0, "names: counted as a change, and what was kept for the day from the old names is dropped")
    check(Names.applied(w) ?? [:] == ["ALPHA (live)": "Alpha", "Gamma feat. X": "Gamma"], "names: the renamed names are known", "\(String(describing: Names.applied(w)))")
    // The two weeks read again: Last.fm sends the names as they were sent; that is what is held.
    check(HistoryFile.holds(w, from: 0, to: 99999, rows) == true, "names: the plays as Last.fm sends them again are the plays kept")
    check(HistoryFile.holds(w, from: 0, to: 99999, rows.map { $0.artist == "ALPHA (live)" ? Row(uts: $0.uts, artist: "Alpha", album: $0.album, track: $0.track, image: nil) : $0 }) == false,
          "names: (control) the same plays sent under the new name are a change")
    // Plays that come later.
    let later = [Row(uts: 20000, artist: "ALPHA (live)", album: "Two", track: "t0", image: "http://x/two.jpg"), Row(uts: 20200, artist: "Alpha", album: "Two", track: "t1", image: nil),
                 Row(uts: 20400, artist: "Lone", album: "", track: "l9", image: nil)]
    let map = Names.applied(w) ?? [:]
    HistoryFile.exec(w, "BEGIN"); let more = HistoryFile.put(w, later, names: map); HistoryFile.exec(w, "COMMIT")
    check(more.added == 3 && n("SELECT COUNT(*) FROM plays WHERE artist = 'ALPHA (live)'") == 0 && n("SELECT COUNT(*) FROM plays WHERE artist = 'Alpha'") == 32
          && n("SELECT COUNT(*) FROM spelled WHERE uts = 20000 AND was = 'ALPHA (live)'") == 1 && n("SELECT COUNT(*) FROM spelled") == 16
          && n("SELECT COUNT(*) FROM art WHERE artist = 'Alpha' AND album = 'Two'") == 1, "names: a later play under a renamed name is kept under the new one, its own beside it")
    HistoryFile.exec(w, "BEGIN"); let again = HistoryFile.put(w, later, names: map); HistoryFile.exec(w, "COMMIT")
    check(again.added == 0 && n("SELECT COUNT(*) FROM plays") == 42, "names: and the same play sent again is not kept twice")
    check(HistoryFile.holds(w, from: 0, to: 99999, rows + later) == true, "names: later plays too are held as sent")
    HistoryFile.exec(w, "BEGIN"); let bare = HistoryFile.put(w, [Row(uts: 30000, artist: "ALPHA (live)", album: "", track: "t0", image: nil)], names: [:]); HistoryFile.exec(w, "COMMIT")
    check(bare.added == 1 && n("SELECT COUNT(*) FROM plays WHERE artist = 'ALPHA (live)'") == 1, "names: (control) without the names in hand the play is kept as sent")
    // A name kept apart by mistake is renamed again at the next look; what a love sends is the name last scrobbled.
    check(Names.rename(w, [(was: "ALPHA (live)", now: "Alpha")], expect: ["Alpha": 33]) == 1 && n("SELECT COUNT(*) FROM spelled") == 17, "names: a play that slipped in under the old name is renamed at the next look")
    let sent = Names.lastSent(w) ?? [:]
    check(sent[Names.song("Alpha", "t0")] == "ALPHA (live)" && sent[Names.song("Alpha", "t1")] == nil && sent[Names.song("Gamma", "g0")] == "Gamma feat. X",
          "names: a song is loved under the name its latest play was sent with", "\(sent)")
    // Last.fm later files the new name under yet another: the plays follow, and keep the name they were first sent under.
    check(Names.rename(w, [(was: "Alpha", now: "Alpha!")], expect: ["Alpha!": 33]) == 1, "names: a name renamed again")
    check(n("SELECT COUNT(*) FROM spelled WHERE artist = 'Alpha!' AND was = 'ALPHA (live)'") == 12 && n("SELECT COUNT(*) FROM spelled WHERE artist = 'Alpha!' AND was = 'Alpha'") == 21
          && (Names.applied(w) ?? [:])["ALPHA (live)"] == "Alpha!", "names: each play still has its first name, and the first names now go to the latest one")
    check(HistoryFile.holds(w, from: 0, to: 99999, rows + later + [Row(uts: 30000, artist: "ALPHA (live)", album: "", track: "t0", image: nil)]) == true, "names: and the plays are still held as Last.fm sends them")
    // A name Last.fm lists apart again: no more plays are renamed from it.
    Names.stop(w, was: "Gamma feat. X")
    check((Names.applied(w) ?? [:])["Gamma feat. X"] == nil && n("SELECT COUNT(*) FROM plays WHERE artist = 'Gamma'") == 5, "names: a name listed apart again renames no more plays; the ones renamed stay")
    // Put back.
    let gen = Names.generation
    check(Names.undo(w), "names: put back")
    let back = dump()
    let want = (before + ["20000|ALPHA (live)|Two|t0", "20200|Alpha|Two|t1", "20400|Lone||l9", "30000|ALPHA (live)||t0"]).sorted()
    check(back.sorted() == want, "names: every play is back under the name it was sent with", "\(Set(back).symmetricDifference(Set(want)).sorted().prefix(4))")
    check(n("SELECT COUNT(*) FROM spelled") == 0 && (Names.applied(w) ?? ["x": "y"]).isEmpty && n("SELECT COUNT(*) FROM meta WHERE k = 'names' AND v = 'off'") == 1 && Names.generation == gen + 1,
          "names: nothing is renamed any more, and the renaming is off until asked for again")
    check(Names.answers(w)?["ALPHA (live)"]?.now == "Alpha!", "names: Last.fm's answers are kept")
    check(!said.contains { $0.contains("refused") } , "names: nothing was refused along the way but the two controls", "\(said.filter { $0.contains("refused") })")
    sqlite3_close(w)
    HistoryFile.listen { _ in }
}

// The review of one name per artist (12-23), each finding first as a test that failed.
do {
    // 1. A song last sent as "Old", loved at Last.fm as "New" (its loved list gives its own name): it is that love, whichever
    // row asks, and what is sent is the name the love is under. Not on the loved list: the name it was last sent with.
    let now = ["Old": "New", "Older": "New"], sent = [Names.song("New", "Song"): "Old", Names.song("New", "Other"): "Old"]
    let loved = [(artist: "New", title: "Song"), (artist: "Else", title: "Other"), (artist: "Older", title: "Third"), (artist: "New", title: "Both"), (artist: "Old", title: "Both")]
    func love(_ a: String, _ t: String) -> String { Names.loveName(a, t, loved: loved, now: now, sent: sent) }
    check(love("New", "Song") == "New", "loves: a song loved under Last.fm's name is that love from a history row", love("New", "Song"))
    check(love("Old", "song") == "New", "loves: and from the list of what he just played, sent under the old name", love("Old", "song"))
    check(love("New", "Third") == "Older" && love("Old", "Third") == "Older", "loves: a love under another old name of the artist is found too")
    check(love("Old", "Both") == "Old" && love("New", "Both") == "New", "loves: loved under two of the artist's names, each row is its own love")
    check(love("New", "Other") == "Old", "loves: (control) not on the loved list under any of the artist's names: the name it was last sent with", love("New", "Other"))
    check(love("New", "Fourth") == "New" && love("Old", "Fourth") == "Old", "loves: (control) never sent under another name, not loved: the row's own name")
    check(love("Else", "Song") == "Else" && Names.loveName("New", "Song", loved: loved, now: [:], sent: [:]) == "New", "loves: (control) another artist's song of the same title, and no names renamed, are left alone")

    // 3. The names read inside a long read are the ones of that read's moment: they are not taken as the latest.
    var book = NameMap()
    _ = book.current(gen: 0, inRead: false) { [:] }
    let during = book.current(gen: 1, inRead: true) { [:] }                 // a chart being counted when the rename lands: it still sees the old file
    let after = book.current(gen: 1, inRead: false) { ["Old": "New"] }      // the next question, outside it
    check(during.isEmpty && after == ["Old": "New"], "names: names read inside a long read are read again after it", "\(after)")
    var reads = 0
    _ = book.current(gen: 1, inRead: false) { reads += 1; return ["Old": "New"] }
    check(reads == 0, "names: (control) and once read outside one they are not read at every question")
    check(book.current(gen: 2, inRead: false) { nil } == ["Old": "New"], "names: (control) a read that was refused keeps the ones in hand")

    // 5. Only "no such artist" is an answer; a service that is down or busy has said nothing about the name.
    check(Names.isAnswer(apiError: 6), "names: error 6 is an answer (nothing for that name)")
    check(![8, 11, 16, 29, 26, 10].contains { Names.isAnswer(apiError: $0) }, "names: errors 8, 11, 16 and 29 are not answers and are not kept as one")

    // 9. A new tile never takes an id a tile already has.
    check(Names.free("pin|artist|b||", taken: ["now", "pin|artist|a||"]) == "pin|artist|b||", "pins: (control) a free id is used as it is")
    let second = Names.free("pin|artist|b||", taken: ["pin|artist|b||"]), third = Names.free("pin|artist|b||", taken: ["pin|artist|b||", second])
    check(second != "pin|artist|b||" && third != second && third != "pin|artist|b||" && second.hasPrefix("pin|artist|b||"), "pins: an id already on Start gets a suffix, and the next another", "\(second) \(third)")
}
do {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lfm-names2-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    var said: [String] = []
    HistoryFile.listen { said.append($0) }
    let w = HistoryFile.openWriter(dir.appendingPathComponent("h.sqlite").path)
    func n(_ sql: String) -> Int { HistoryFile.number(w, sql) ?? -1 }
    func put(_ rs: [Row]) -> Int { HistoryFile.exec(w, "BEGIN"); let r = HistoryFile.put(w, rs, names: Names.applied(w) ?? [:]); HistoryFile.exec(w, "COMMIT"); return r.added }
    var rows: [Row] = []
    for i in 0..<20 { rows.append(Row(uts: 1000 + i * 200, artist: i % 2 == 0 ? "Old" : "New", album: "One", track: "t\(i % 5)", image: nil)) }
    for i in 0..<6 { rows.append(Row(uts: 9000 + i * 200, artist: "Sole", album: "", track: "s\(i)", image: nil)) }
    _ = put(rows)
    check(Names.rename(w, [(was: "Old", now: "New")], expect: ["New": 20]) == 1 && n("SELECT COUNT(*) FROM plays") == 26, "review: (the file renamed)")

    // 2. Last.fm lists the old name apart again: no more plays are renamed from it, and the plays already renamed, sent
    // again as they were first sent (the list of what he just played, the two weeks read again), are not kept twice.
    Names.stop(w, was: "Old")
    check(put(rows) == 0 && n("SELECT COUNT(*) FROM plays") == 26, "review: a renamed play sent again under its first name is not kept a second time", "\(n("SELECT COUNT(*) FROM plays")) plays")
    check(put([Row(uts: 50000, artist: "Old", album: "One", track: "t0", image: nil)]) == 1 && n("SELECT COUNT(*) FROM plays WHERE artist = 'Old'") == 1, "review: (control) a new play under that name is kept, as sent")
    // The same plays twice over are not "the plays kept".
    Names.run(w, "INSERT INTO plays(uts, artist, album, track, day, hour, month) VALUES(1000, 'Old', 'One', 't0', 0, 0, 0)")
    check(HistoryFile.holds(w, from: 0, to: 8999, Array(rows.prefix(20))) == false, "review: a play kept twice, under both names, is not held as the plays Last.fm sent")
    Names.run(w, "DELETE FROM plays WHERE uts = 1000 AND artist = 'Old'")
    check(HistoryFile.holds(w, from: 0, to: 8999, Array(rows.prefix(20))) == true, "review: (control) and without the second copy it is")
    // Put back with a play there under both names (a file an earlier build doubled): the renamed copy goes, nothing is refused.
    Names.run(w, "INSERT INTO plays(uts, artist, album, track, day, hour, month) VALUES(1000, 'Old', 'One', 't0', 0, 0, 0)")
    Names.run(w, "INSERT INTO plays(uts, artist, album, track, day, hour, month) VALUES(1400, 'Old', 'One', 't2', 0, 0, 0)")
    HistoryFile.exec(w, "INSERT OR REPLACE INTO meta(k, v) VALUES('namesDay', '20261223')")
    check(Names.undo(w), "review: put back although two plays are there under both names")
    check(n("SELECT COUNT(*) FROM plays") == 27 && n("SELECT COUNT(*) FROM plays WHERE artist = 'Old'") == 11 && n("SELECT COUNT(*) FROM plays WHERE artist = 'New'") == 10 && n("SELECT COUNT(*) FROM spelled") == 0,
          "review: every play once, under the name it was sent with", "\(n("SELECT COUNT(*) FROM plays")) plays, \(n("SELECT COUNT(*) FROM plays WHERE artist = 'Old'")) old")
    check(n("SELECT COUNT(*) FROM meta WHERE k = 'namesDay'") == 0, "review: putting back clears the day the names were last looked at")
    // Switched off by it, and on again: the day is clear both ways, so the names are looked at at the next read.
    check(Names.state(w).map { $0.off && $0.renamed == 0 } == true, "review: put back is switched off, with no play renamed")
    HistoryFile.exec(w, "INSERT OR REPLACE INTO meta(k, v) VALUES('namesDay', '20261223')")
    check(Names.on(w) && Names.state(w).map { !$0.off } == true && n("SELECT COUNT(*) FROM meta WHERE k = 'namesDay'") == 0, "review: switched on again clears the day too")

    // 6. One group that does not hold in the file (a name that is two to SQLite and one to Swift: an accent composed or
    // not) is left; the others are renamed.
    Names.run(w, "DELETE FROM meta WHERE k = 'names'")
    _ = put([Row(uts: 60000, artist: "Cafe\u{301}", album: "", track: "c1", image: nil), Row(uts: 60200, artist: "Caf\u{E9}", album: "", track: "c2", image: nil),
             Row(uts: 60400, artist: "Caf\u{E9} (live)", album: "", track: "c3", image: nil)])
    // (As Swift sees it "Café" has 2 plays here; in the file the composed one has 1.)
    let before = n("SELECT COUNT(*) FROM plays")
    let done = Names.rename(w, [(was: "Caf\u{E9} (live)", now: "Caf\u{E9}"), (was: "Sole", now: "Solo")], expect: ["Caf\u{E9}": 3, "Solo": 6])
    check(done == 1 && n("SELECT COUNT(*) FROM plays WHERE artist = 'Solo'") == 6 && n("SELECT COUNT(*) FROM plays WHERE artist = 'Sole'") == 0, "review: a group whose count holds is renamed though another's does not", "\(String(describing: done))")
    check(Names.texts(w, "SELECT COUNT(*) FROM plays WHERE artist = ?1", ["Caf\u{E9} (live)"])?.first?.first == "1" && n("SELECT COUNT(*) FROM plays") == before, "review: and the one that does not hold is left exactly as it was")
    check(Names.rename(w, [(was: "Caf\u{E9} (live)", now: "Caf\u{E9}")], expect: ["Caf\u{E9}": 3]) == 0, "review: (control) alone, it renames nothing and refuses nothing")
    sqlite3_close(w)
    HistoryFile.listen { _ in }
}

// The second review (12-23): loves outside the app and after an unlove, a third name, a name that always fails, the row
// switched off while names are being asked. Each first as a test that failed.
do {
    // A. The widget's heart and "Love this song" send the name the love is under, which the app hands over with the song.
    let kept = #"{"at":1,"title":"Song","artist":"Old","album":"A","started":1,"duration":200,"playing":true,"loved":true,"lovedAt":5}"#
    let f = try? JSONDecoder().decode(PlayingFacts.self, from: Data(kept.utf8))
    check(f != nil && f?.loveArtist == nil && f?.loveAs == "Old", "widget love: (control) a song handed over by an older build still reads, and is sent under the player's name")
    if var g = f {
        g.loveArtist = "New"
        check(g.loveAs == "New", "widget love: \"Love this song\" sends the name the love is under", g.loveAs)
        let again = (try? JSONEncoder().encode(g)).flatMap { try? JSONDecoder().decode(PlayingFacts.self, from: $0) }
        check(again?.loveArtist == "New" && again?.artist == "Old", "widget love: (control) that name is kept with the song, beside the player's")
        check(PlayingFacts.sends(artist: "Old", title: "Song", given: nil, facts: g) == "New", "widget love: the heart sends the name handed over for the song that is on")
        check(PlayingFacts.sends(artist: "Old", title: "Song", given: "New", facts: nil) == "New", "widget love: with the song no longer handed over, the name the widget was drawn with")
        check(PlayingFacts.sends(artist: "Old", title: "Other", given: nil, facts: g) == "Old", "widget love: (control) another song than the one on goes under the player's name")
        var h = g; h.loveArtist = nil
        check(PlayingFacts.sends(artist: "Old", title: "Song", given: "New", facts: h) == "Old", "widget love: (control) the app's latest word for the song on wins over the one the widget was drawn with")
        g.loveArtist = ""
        check(g.loveAs == "Old", "widget love: (control) an empty name is no name")
    }
    // "Love this song" for a song the app has not handed over (it was in the back when the song came on): the app's own rule.
    MainActor.assumeIsolated {
        check(PlayingFacts.under("Old", "Unseen") == "Old", "widget love: (control) in the widget's process, a song not handed over goes under the player's name")
        PlayingFacts.inApp = { a, t in Names.loveName(a, t, loved: [(artist: "New", title: "Unseen")], now: ["Old": "New"], sent: [:]) }
        check(PlayingFacts.under("Old", "Unseen") == "New", "widget love: \"Love this song\" for a song not handed over yet finds the love there is", PlayingFacts.under("Old", "Unseen"))
        check(PlayingFacts.under("Old", "Neither") == "Old", "widget love: (control) and one not loved goes under the player's name")
        PlayingFacts.inApp = nil
    }
    // (The record for the app stays under the player's name: that is what the app looks its presses up by.)
    let list = WidgetLoves.adding(.init(artist: "Old", title: "Song", loved: false, at: 10), to: [.init(artist: "old", title: "song", loved: true, at: 5)], now: 20)
    check(list.count == 1 && list.first?.artist == "Old" && list.first?.loved == false, "widget love: (control) the press is kept for the app under the player's name, the newest for the song")

    // B. A remembered press comes first: a song unloved under one name does not come back as loved under another once the
    // loved list is read again without it.
    let now = ["Old": "New", "Older": "New"], sent = [Names.song("New", "Gone"): "Old"]
    let loved = [(artist: "Old", title: "Both"), (artist: "Else", title: "Gone")]
    func love(_ a: String, _ t: String, _ p: [String: Double]) -> String { Names.loveName(a, t, loved: loved, now: now, sent: sent, pressed: p) }
    check(love("New", "Gone", [Names.song("New", "Gone"): 100]) == "New", "loves: unloved under Last.fm's name and gone from the loved list, the heart stays the one that was pressed", love("New", "Gone", [Names.song("New", "Gone"): 100]))
    check(love("Old", "Gone", [Names.song("New", "Gone"): 100]) == "New", "loves: and from a row under the old name too", love("Old", "Gone", [Names.song("New", "Gone"): 100]))
    check(love("New", "Gone", [Names.song("Old", "Gone"): 50, Names.song("Older", "Gone"): 100]) == "Older", "loves: pressed under two names, the newest press")
    check(love("New", "Both", [Names.song("New", "Both"): 100]) == "New", "loves: a remembered press comes before the loved list")
    check(love("New", "Gone", [:]) == "Old" && love("New", "Gone", [Names.song("New", "Other"): 100, Names.song("Else", "Gone"): 100]) == "Old", "loves: (control) no press for the song under any of the artist's names: the loved list, then the name last sent")
    check(love("Else", "Gone", [Names.song("New", "Gone"): 100]) == "Else", "loves: (control) another artist's song is left alone")

    // D. A name Last.fm keeps failing on is passed over; three in a row and the asking stops; the day is then not marked.
    var ask = Names.Asking()
    check(ask.took(true) && ask.whole, "names: (control) an answer, and the asking goes on whole")
    check(ask.took(false) && !ask.whole, "names: one name that fails is passed over, and the day is not marked")
    check(ask.took(true) && ask.took(false) && ask.took(false) && !ask.whole, "names: failures that are not three in a row do not stop the asking")
    check(!ask.stopped, "names: (control) and it is not said to have stopped")
    check(!ask.took(false) && ask.stopped, "names: three failures in a row stop the asking")
    var one = Names.Asking()
    _ = one.took(false); _ = one.took(false); _ = one.took(true)
    check(one.took(false) && one.took(false) && !one.took(false), "names: (control) an answer between starts the count again")
}
do {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lfm-names3-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    HistoryFile.listen { _ in }
    let w = HistoryFile.openWriter(dir.appendingPathComponent("h.sqlite").path)
    func n(_ sql: String) -> Int { HistoryFile.number(w, sql) ?? -1 }
    func put(_ rs: [Row], _ names: [String: String]) -> Int { HistoryFile.exec(w, "BEGIN"); let r = HistoryFile.put(w, rs, names: names); HistoryFile.exec(w, "COMMIT"); return r.added }
    var rows: [Row] = []
    for i in 0..<60 { rows.append(Row(uts: 1000 + i * 200, artist: i % 3 == 0 ? "Old" : "New", album: "One", track: "t\(i % 7)", image: nil)) }
    _ = put(rows, [:])
    // E. Switched off while the names were being asked about: nothing is renamed.
    Names.wanted = false
    check(Names.rename(w, [(was: "Old", now: "New")], expect: ["New": 60]) == 0 && n("SELECT COUNT(*) FROM plays WHERE artist = 'Old'") == 20 && n("SELECT COUNT(*) FROM spelled") == 0,
          "names: switched off before the rename, nothing is renamed", "\(n("SELECT COUNT(*) FROM plays WHERE artist = 'Old'")) old")
    Names.wanted = true
    check(Names.rename(w, [(was: "Old", now: "New")], expect: ["New": 60]) == 1 && n("SELECT COUNT(*) FROM plays WHERE artist = 'New'") == 60, "names: (control) switched on, it is")
    // C. The names say something else now (the old name goes to a third): a play kept under the name it was renamed to is
    // still that play.
    check(put(rows, ["Old": "Third"]) == 0 && n("SELECT COUNT(*) FROM plays") == 60, "names: a renamed play sent again while its first name goes to a third name is not kept a second time", "\(n("SELECT COUNT(*) FROM plays")) plays")
    check(put([Row(uts: 90000, artist: "Old", album: "One", track: "t0", image: nil)], ["Old": "Third"]) == 1 && n("SELECT COUNT(*) FROM plays WHERE artist = 'Third'") == 1 && n("SELECT COUNT(*) FROM spelled WHERE artist = 'Third' AND was = 'Old'") == 1,
          "names: (control) a new play under that name goes to the third, its own name beside it")
    check(HistoryFile.holds(w, from: 0, to: 80000, rows) == true, "names: (control) and the stretch still holds as the plays Last.fm sent")
    sqlite3_close(w)
}

// The catch-up (HistorySync.catchUp, CatchUpRun): three weeks away, 1,500 plays on eight pages, newest first, and the
// request for page 3 fails once. The way it was (the mark is the newest play in the file) never asks for pages 3 to 8
// again; with the mark kept apart, and moved only by a whole catch-up, the next one brings them all.
do {
    // Last.fm's side: plays one a minute, as their times; `from` is the oldest second wanted.
    let last = 1_800_000_000
    let played = (0..<1500).map { last - $0 * 60 }                       // newest first
    func answer(_ from: Int, _ page: Int, bare: Bool = false, short: Int = 0) -> (uts: [Int], total: Int?, pages: Int?) {
        let all = played.filter { $0 >= from }
        let rows = Array(all.dropFirst((page - 1) * 200).prefix(200).dropLast(short))
        return bare ? ([], nil, nil) : (rows, all.count, max(1, (all.count + 199) / 200))
    }
    let before = played.last! - 60                                        // the newest play kept before he went away
    // Control, the way it was: from the file's newest play, stop at the first failure, the kept plays move "newest".
    var kept: Set<Int> = [before]
    func oldWay(failAt: Int?) {
        let from = kept.max()! + 1
        var page = 1
        while page < 50 {
            if page == failAt { return }
            let a = answer(from, page)
            kept.formUnion(a.uts)
            if page >= (a.pages ?? 1) || a.uts.isEmpty { break }
            page += 1
        }
    }
    oldWay(failAt: 3); oldWay(failAt: nil); oldWay(failAt: nil)
    check(kept.count < played.count + 1, "catch-up: control, the way it was leaves a hole after one failed page", "\(played.count + 1 - kept.count) plays never asked for")

    // The app's way: CatchUpRun, its mark kept apart.
    var file: Set<Int> = [before]
    var mark = before
    @discardableResult func run(failAt: Int? = nil, bareAt: Int? = nil, shortAt: Int? = nil) -> CatchUpRun {
        var r = CatchUpRun(mark: mark)
        var page: Int? = 1
        while let p = page {
            if p == failAt { page = r.took(nil); break }
            let a = answer(r.from, p, bare: p == bareAt, short: p == shortAt ? 50 : 0)
            file.formUnion(a.uts)
            page = r.took(a)
        }
        mark = r.mark
        return r
    }
    let first = run(failAt: 3)
    check(!first.whole && mark == before, "catch-up: a failed page leaves the mark where it was", "mark moved \(mark - before) s")
    check(file.count == 401, "catch-up: and what did come is kept", "\(file.count)")
    // The two weeks read again, or the plays seen on screen, put newer plays in the file meanwhile: the mark is not theirs.
    file.insert(last + 600)
    let second = run()
    check(second.whole && file.isSuperset(of: played), "catch-up: the next one brings every play since the mark", "\(played.filter { !file.contains($0) }.count) missing")
    check(mark == last, "catch-up: and the mark moves to the newest play it brought", "\(mark - last)")
    // Nothing new: whole, and the mark stays.
    let third = run()
    check(third.whole && third.got == 0 && mark == last, "catch-up: nothing new is whole and moves nothing")
    // An answer with nothing in it and no count, and a page short, are not whole and move nothing.
    mark = before; file = [before]
    check(!run(bareAt: 1).whole && mark == before, "catch-up: an answer with no count is not whole")
    check(!run(shortAt: 2).whole && mark == before, "catch-up: a page short is not whole")
    check(run().whole && file.isSuperset(of: played) && mark == last, "catch-up: and the whole one after them loses nothing")
    // More than 49 pages away (the old limit, about three months of his listening): every page is asked for.
    let long = (0..<12_000).map { last - $0 * 60 }
    var r = CatchUpRun(mark: long.last! - 60), page: Int? = 1, seen = 0
    while let p = page {
        let rows = Array(long.dropFirst((p - 1) * 200).prefix(200))
        seen += rows.count
        page = r.took((rows, long.count, 60))
    }
    check(r.whole && seen == long.count && r.mark == last, "catch-up: sixty pages are read to the last", "\(seen) of \(long.count)")
}

// Home's Charts tile before his week is counted: each record once, newest first (12-23: the lazy form stopped the app).
do {
    let few = ["a", "a", "b", "c", "b"].firstOfEach(18, by: { $0 })
    check(few == ["a", "b", "c"], "covers: fewer than the tile holds, each once, in order", "\(few)")
    let many = (0..<60).map { "k\($0 % 40)" }.firstOfEach(18, by: { $0 })
    check(many.count == 18 && many.first == "k0" && many.last == "k17", "covers: no more than the tile holds", "\(many.count)")
    check([String]().firstOfEach(18, by: { $0 }).isEmpty, "covers: none of none")
}

// A report on any stretch (12-23): the days it is over, as he lived them.
do {
    func st(_ a: Int, _ b: Int) -> Stretch { Stretch(from: a, to: b, prevFrom: 0, prevTo: 0, name: "", before: "") }
    let t = Int(now.timeIntervalSince1970)
    for n in [7, 30, 90, 180, 365] { let w = LocalDay.last(days: n, now: t); check(st(w.from, w.to).days == n, "report: \(n) days are \(n)", "\(st(w.from, w.to).days)") }
    let d = LocalDay.pastDay(now: t)
    check(st(d.from, d.to).days == 1, "report: the past day is one day though it falls on two")
    // The week the clocks go back is 169 hours: seven days, not eight.
    let sun = LocalDay.key(year: 2026, month: 11, day: 1), w = LocalDay.span(sun - 3, sun + 3, now: Int.max - 1)
    check(st(w.from, w.to).days == 7 && w.to - w.from == 7 * 86400 + 3600, "report: a week with the clocks going back is seven days", "\(st(w.from, w.to).days)")
    let m = LocalDay.lastMonth(now: t)
    check(st(m.from, m.to).days == 30, "report: november is thirty", "\(st(m.from, m.to).days)")
}

// What stops an app outright (12-23): each of these ended it before.
do {
    check(ScrobbleRules.seconds(.infinity) == 0 && ScrobbleRules.seconds(.nan) == 0 && ScrobbleRules.seconds(-3) == 0, "stops: an endless station or no length is 0")
    check(ScrobbleRules.seconds(212.4) == 212.4 && Int(ScrobbleRules.seconds(1e300)) == 7 * 86400, "stops: a real length stays, a mad one fits an Int")
    // The clock set back behind the newest play: a chart of one month, never a range that runs backwards.
    check(LocalDay.through(24_300, 24_290) == 24_300...24_300 && LocalDay.through(2018, 2026).count == 9, "stops: a stretch never runs backwards")
    // An empty library, no counts, an empty queue, a library song with no length and no date.
    let blank = LibraryPlay(id: 1, plays: 3, last: nil, artist: "", title: "", album: "", albumArtist: "", duration: ScrobbleRules.seconds(.nan))
    check(ScrobbleRules.caughtUp([], before: [:], now: now, queue: [], sent: []).isEmpty && ScrobbleRules.caughtUp([blank], before: [:], now: now, queue: [], sent: []).isEmpty, "stops: nothing in, nothing out")
    check(TasteMatch.shared([], []).isEmpty && TasteMatch.score([], [("a", 1)]) == 0, "stops: nobody's listening against somebody's")
    // A name of 131 characters, and one of none, through the form and the signature.
    let long = String(repeating: "ß é — ", count: 22).prefix(131).description
    check(!ScrobbleRules.form(["artist": long, "album": ""]).isEmpty && ScrobbleRules.signatureBase(["artist": long], secret: "s").hasSuffix("s"), "stops: a 131-character name goes through")
}

// A list made as it is needed (Rows).
do {
    typealias R = RowsRule
    // Room: ten rows of 60 with three made, none, all, none at all, one; with spacing the last row has none after it.
    check(R.height(total: 10, made: 3, extent: 180, spacing: 0, nominal: 60, width: 400, seen: nil) == 600, "rows: the ones to come have their room")
    check(R.height(total: 10, made: 3, extent: 200, spacing: 10, nominal: 60, width: 400, seen: nil) == 690, "rows: room with spacing")
    check(R.height(total: 4, made: 0, extent: 0, spacing: 10, nominal: 60, width: 400, seen: nil) == 270, "rows: room before any is made")
    check(R.height(total: 0, made: 0, extent: 0, spacing: 10, nominal: 60, width: 400, seen: nil) == 0 && R.height(total: 1, made: 1, extent: 72, spacing: 10, nominal: 60, width: nil, seen: nil) == 72, "rows: none and one")
    let was = R.Seen(rows: 7, made: 10, extent: 655, width: 400)
    check(R.height(total: 10, made: 3, extent: 180, spacing: 0, nominal: 60, width: 400, seen: was) == 655, "rows: the same list has the room it had")
    check(R.height(total: 10, made: 3, extent: 180, spacing: 0, nominal: 60, width: 300, seen: was) == 600 && R.height(total: 8, made: 3, extent: 180, spacing: 0, nominal: 60, width: 400, seen: was) == 480, "rows: not at another width, nor a shorter list")
    check(R.keeps(nil, was) && !R.keeps(was, R.Seen(rows: 7, made: 4, extent: 240, width: 400)) && R.keeps(was, R.Seen(rows: 8, made: 4, extent: 240, width: 400)) && R.keeps(was, R.Seen(rows: 7, made: 4, extent: 300, width: 300)), "rows: the fullest of the same list is kept")
    // A tile's name on its picture: white reads on a dark foot, not on a light one, and one bright mark in it is no ground; under
    // the name a mosaic puts a picture it reads on when it has one, and leaves the rest where they were.
    do {
        let n = TileToneRule.side
        var g = [UInt8](repeating: 230, count: n * n)
        check(!TileToneRule.reads(g, x: 0...0.6, y: 0.8...1), "tile: no white name on a white cover")
        for j in 6..<n { for i in 0..<n { g[j * n + i] = 20 } }
        check(TileToneRule.reads(g, x: 0...0.6, y: 0.8...1) && !TileToneRule.reads(g, x: 0...0.6, y: 0.5...1), "tile: a dark foot reads, as far up as it goes")
        // White dots, a quarter of a black cover: dark on the whole, and nothing reads on them.
        let dots = (0..<(n * 6) * (n * 6)).map { k -> UInt8 in (k / (n * 6) % 6 < 3 && k % (n * 6) % 6 < 3) ? 240 : 2 }
        check(!TileToneRule.reads(TileToneRule.grid(dots, cell: 6), x: 0...0.6, y: 0.8...1) && TileToneRule.reads(TileToneRule.grid(dots.map { _ in 9 }, cell: 6), x: 0...0.6, y: 0.8...1), "tile: no name over white dots on black")
        g[7 * n + 2] = 250
        check(TileToneRule.reads(g, x: 0...1, y: 0.76...1) && !TileToneRule.reads([], x: 0...1, y: 0...1), "tile: one bright mark is no ground; nothing known, no")
        // The black under a tile's words: what that cover needs and no more.
        func cover(_ f: (Int, Int) -> UInt8) -> [UInt8] { (0..<n * n).map { f($0 % n, $0 / n) } }
        func light(_ l: Double, under a: Double) -> Double { 1.05 / (l * pow(1 - a, 2.2) + 0.05) }
        check(TileShadeRule.dark(cover { _, _ in 8 }) == 0, "tile: a dark cover's back is that cover as it is")
        check(abs(light(1, under: TileShadeRule.dark(cover { _, _ in 255 })) - 5) < 0.01, "tile: on a white cover its words are 5:1")
        let stripes = TileShadeRule.dark(cover { x, y in (x + y) % 4 < 2 ? 140 : 3 })
        check(abs(light(140.0 / 255, under: stripes) - 10) < 0.01, "tile: over stripes 10:1 at their lightest")
        check(TileShadeRule.dark(cover { x, _ in x == 0 || x == n - 1 ? 255 : 8 }) == 0, "tile: what lies outside the tile asks for nothing")
        check(TileShadeRule.dark(cover { _, y in y < 2 ? 255 : 8 }) > 0.5 && TileShadeRule.dark(cover { _, y in y < 2 ? 255 : 8 }, wide: 2.07) == 0, "tile: a wide one shows a band of its cover")
        check(TileShadeRule.dark(nil) > 0.7 && TileShadeRule.dark(nil) < 0.8, "tile: not known yet, as for a white one")
        // Now playing's quiet words on a light cover.
        check(QuietGroundRule.keeps([Double](repeating: 0.2, count: 50)) == 1, "ground: a dark one is left alone")
        let kept = QuietGroundRule.keeps([Double](repeating: 0.6, count: 50))
        check(kept < 0.75 && QuietGroundRule.contrast(ground: 0.6 * kept) >= 4.5, "ground: 60 % white is 4.5:1 on a light one")
        check(TileToneRule.placed([0, 1, 2, 3], foot: [2], reads: [1, 7], count: 9) == [0, 2, 1, 3], "mosaic: a dark one already on the tile goes under the name")
        check(TileToneRule.placed([0, 1, 2, 3], foot: [2], reads: [7], count: 9) == [0, 1, 7, 3] && TileToneRule.placed([0, 1, 2, 3], foot: [2], reads: [0], count: 9, fixed: [0]) == [0, 1, 2, 3], "mosaic: else one from the pool; the chart's first stays")
    }
    // The now playing tile's ground: white words on it at 4.5:1 or better whatever the cover, and never the last song's grey.
    do {
        var worst = 99.0
        for r in stride(from: 0.0, through: 1, by: 0.1) { for g in stride(from: 0.0, through: 1, by: 0.1) { for b in stride(from: 0.0, through: 1, by: 0.1) {
            worst = min(worst, NowTileRule.contrast(NowTileRule.ground((r, g, b))))
        } } }
        check(worst >= 4.5 && NowTileRule.contrast(NowTileRule.ground(nil)) >= 4.5, "now tile: white reads on every ground (worst \(worst))")
        let white = NowTileRule.ground((0.97, 0.97, 0.96)), black = NowTileRule.ground((0.03, 0.03, 0.05)), red = NowTileRule.ground((0.8, 0.1, 0.1))
        check(white == NowTileRule.neutral && black == NowTileRule.neutral && red.0 > red.1 * 3, "now tile: a white or black cover has the neutral ground, a red one a red")
    }
    // A pivot's name running off the right edge: never a stroke of a letter alone (folded, "dec 1 - dec 12" and "artists albums").
    check(PivotRule.shown(-40) == 0 && PivotRule.shown(5) == 0 && PivotRule.shown(18) == 0 && PivotRule.shown(25) > 0.4 && PivotRule.shown(32) == 1 && PivotRule.shown(200) == 1, "pivot: a sliver of the next name isn't drawn")
    // Every pass at rest ends with the screen and half of one more made, whatever the first row's height said.
    for heights in [[60.0], [20, 90, 60], [140, 40]] {
        var made = 1, passes = 0
        func tall(_ n: Int) -> CGFloat { (0..<n).reduce(CGFloat(0)) { $0 + CGFloat(heights[$1 % heights.count]) } }
        while passes < 30 {
            let e = tall(made), a = R.add(need: R.need(screen: 700, top: 120, aside: false, moving: false), extent: e, pitch: e / CGFloat(made), screen: 700, top: 120, moving: false, piece: 3).rows
            if a == 0 { break }
            made += a; passes += 1
        }
        check(tall(made) >= 930 && passes <= 5, "rows: at rest a screen and a half is made", "\(made) rows, \(passes) passes")
    }
    let slow = R.add(need: 1400, extent: 1000, pitch: 60, screen: 700, top: 0, moving: true, piece: 3), fast = R.add(need: 2400, extent: 1000, pitch: 60, screen: 700, top: -1000, moving: true, piece: 3)
    check(slow.rows == 3 && !slow.late && fast.rows == 13 && fast.late, "rows: a piece ahead of a scroll, all of it where the scroll outran them", "\(slow) \(fast)")
    check(R.add(need: -200, extent: 60, pitch: 60, screen: 700, top: 1300, moving: false, piece: 3).rows == 0 && R.add(need: 100, extent: 0, pitch: 0, screen: 700, top: 0, moving: false, piece: 3).rows == 0, "rows: nothing for a list far down, nothing without a height")
    check(R.first(need: 930, screen: 700, pitch: 60) == 16 && R.first(need: -400, screen: 700, pitch: 60) == 1 && R.first(need: 5000, screen: 700, pitch: 60) == 18 && R.first(need: 900, screen: 700, pitch: 0) == 1, "rows: the first frame's rows, however far down it was read")
    check(R.piece(was: 3, rows: 3, took: 0.060, aim: 0.040) == 3 && R.piece(was: 3, rows: 3, took: 0.400, aim: 0.040) == 2 && R.piece(was: 1, rows: 1, took: 1, aim: 0.040) == 1 && R.piece(was: 8, rows: 8, took: 0.001, aim: 0.040) == 8, "rows: a piece is one to eight")
    // Beside Back's box or not: a row far down made while the page is scrolled isn't taken for one at its top.
    check(R.rest(209, origin: 20) == 229 && R.rest(280, origin: 110) == 390 && R.rest(280, origin: nil) == .infinity && !(R.rest(0, origin: nil) < 229), "rows: where a row rests is its place in the page, whatever the scroll, and far down until known")
}

// Figures side by side, time said short, the songs' two lists and the ask above the keys (LFMFigures.swift; run 198).
do {
    let even = LeadRule.widths(301, gap: 16, count: 4, lead: 50), day = LeadRule.widths(301, gap: 16, count: 4, lead: 70), huge = LeadRule.widths(301, gap: 16, count: 4, lead: 400)
    check(even == Array(repeating: 63.25, count: 4), "figures: equal columns where each fits", "\(even)")
    check(day[0] == 70 && day[1] == day[3] && day[1] == 61 && day.reduce(0, +) + 48 == 301, "figures: the first has what it needs", "\(day)")
    check(huge[0] == 126.5 && huge.reduce(0, +) + 48 == 301, "figures: never more than half the row", "\(huge)")
    check(LeadRule.widths(301, gap: 16, count: 1, lead: 400) == [301] && LeadRule.widths(301, gap: 16, count: 0, lead: 9).isEmpty && LeadRule.widths(0, gap: 16, count: 4, lead: 70).allSatisfy { $0 == 0 }, "figures: one, none, no room")
    check(LeadRule.widths(301, gap: 16, count: 2, lead: 200) == [142.5, 142.5], "figures: two are halves")
    check(Spell.short(4 * 3600 + 51 * 60) == "4 h 51" && Spell.short(9 * 3600 + 59 * 60 + 59) == "9 h 59" && Spell.short(8 * 3600 + 60) == "8 h 01", "time said short")
    check(Spell.short(23 * 3600 + 59 * 60) == nil && Spell.short(48 * 60) == nil && Spell.short(2 * 3600 + 59) == nil && Spell.short(0) == nil, "time already short is left")
    let before = SongsRule(his: 10, theirs: 0, picked: 0, asked: false, heard: false), after = SongsRule(his: 10, theirs: 10, picked: 0, asked: true, heard: true), never = SongsRule(his: 10, theirs: 0, picked: 0, asked: true, heard: false)
    check(before == after && after == never && before.choice && before.shows == .his, "songs: his list and the choice over it stand the same before the answer, after it and without one")
    check(SongsRule(his: 10, theirs: 0, picked: 1, asked: false, heard: false).shows == .waiting && SongsRule(his: 10, theirs: 0, picked: 1, asked: true, heard: false).shows == .away && SongsRule(his: 10, theirs: 0, picked: 1, asked: true, heard: true).shows == .none && SongsRule(his: 10, theirs: 3, picked: 1, asked: true, heard: true).shows == .theirs, "songs: Last.fm's list says what it waits for")
    check(SongsRule(his: 0, theirs: 5, picked: 0, asked: true, heard: true) == SongsRule(his: 0, theirs: 5, picked: 1, asked: true, heard: true) && !SongsRule(his: 0, theirs: 5, picked: 0, asked: true, heard: true).choice, "songs: none of his, no choice")
    check(AskRule.lift(foot: 620, keys: 600) == 36 && AskRule.lift(foot: 584, keys: 600) == 0 && AskRule.lift(foot: 300, keys: 600) == 0, "ask: whole above the keys, and left alone where it is")
    let far = AskRule.move(foot: 790, keys: 600, at: 2000, most: 5000), near = AskRule.move(foot: 790, keys: 600, at: 2000, most: 2150), end = AskRule.move(foot: 790, keys: 600, at: 2000, most: 1900), clear = AskRule.move(foot: 500, keys: 600, at: 2000, most: 1900)
    check(far == (2206, 0) && near == (2150, 56) && end == (2000, 206) && clear == (2000, 0), "ask: the page goes on as far as it can and is given room for the rest", "\(far) \(near) \(end) \(clear)")
    // Given that room, the next look finds it whole.
    check(AskRule.move(foot: 790 - 150, keys: 600, at: 2150, most: 2206) == (2206, 0) && AskRule.lift(foot: 790 - 206, keys: 600) == 0 && AskRule.air >= AskRule.least, "ask: and then stands whole, sixteen points clear")
}

// The bar's place for a page's first frame and after a return (run 198: walk-start-portrait, dots-return-portrait).
do {
    typealias B = BarRule
    let up = CGSize(width: 669, height: 951), flat = CGSize(width: 951, height: 669), folded = CGSize(width: 466, height: 678), photo = CGSize(width: 678, height: 466)
    let rest = CGRect(x: 0, y: 31.5, width: 669, height: 44), large = CGRect(x: 0, y: 31.5, width: 669, height: 96), column = CGRect(x: 610, y: 0, width: 68, height: 466)
    check(B.read(rest, window: up, sides: 0) == .across(rest), "bar: read at rest")
    check(B.read(large, window: up, sides: 0) == .across(rest), "bar: just out of hiding, at a large title's height, it is the same place", "\(B.read(large, window: up, sides: 0))")
    check(B.read(column, window: up, sides: 0) == .unsound && B.read(column, window: photo, sides: 68) == .side, "bar: still a column in an upright window is no reading")
    check(B.read(rest, window: flat, sides: 0) == .unsound && B.read(CGRect(x: 0, y: -60, width: 669, height: 44), window: up, sides: 0) == .unsound && B.read(.zero, window: up, sides: 0) == .unsound, "bar: another window's, off the screen, none")
    check(B.workedOut(window: up, sides: 0, top: 31.5) == rest && B.workedOut(window: folded, sides: 68, top: 0) == nil && B.workedOut(window: flat, sides: 68, top: 0) == nil, "bar: where it must be")
    // The window as each step has it, the bar's frame then, and what the page is told: always the resting place.
    var p = BarPlaces()
    func ask(_ laid: CGSize, held: Bool, window: CGSize, bar: CGRect, sides: CGFloat) -> CGRect? {
        p.place("\(laid)", held: held) { if case .across(let f) = B.read(bar, window: window, sides: sides) { return f }; return B.workedOut(window: laid, sides: sides, top: 31.5) }
    }
    check(ask(up, held: false, window: up, bar: large, sides: 0) == rest, "bar: the first page of a first launch stands in its place")
    check(p.read("\(up)", rest) == (news: true, wrong: nil), "bar: at rest nothing moves")
    for n in 1...4 {
        // Left: the system photographs it lying down and standing up; back: the bar a column for a moment yet.
        check(ask(up, held: true, window: photo, bar: column, sides: 68) == rest && ask(up, held: false, window: up, bar: column, sides: 0) == rest, "bar: return \(n), the same place")
        check(p.read("\(up)", rest) == (news: false, wrong: nil), "bar: return \(n), nothing moves at rest")
    }
    // Left upright, back open flat, left again, back upright.
    check(ask(flat, held: false, window: flat, bar: column, sides: 68) == nil && p.read("\(flat)", nil) == (news: true, wrong: nil) && ask(up, held: true, window: photo, bar: column, sides: 68) == rest && ask(up, held: false, window: up, bar: large, sides: 0) == rest, "bar: a return in another posture and back")
    // Never read before the first photograph: still not taken from it; and a page told wrong is told again.
    var q = BarPlaces()
    let first = q.place("u", held: false) { rest }
    check(q.place("u", held: true) { nil } == first && q.read("u", CGRect(x: 0, y: 40, width: 669, height: 44)).wrong == .some(rest), "bar: held, what it was told; at rest, put right")
}

// Home's kept picture (run 198, open flat: launch-home-open).
do {
    typealias H = HomePictureRule
    let was = ["now wide", "profile medium", "today medium"]
    check(H.arrangement(was) == H.arrangement(was) && H.arrangement(was).count == 8 && H.arrangement(["a"]) == "e40c292c", "picture: of one arrangement, the same name at every launch")
    check(Set([was, ["now large", "profile medium", "today medium"], ["profile medium", "now wide", "today medium"], Array(was.dropLast()), was + ["pin|x medium"], []].map(H.arrangement)).count == 6, "picture: a tile resized, moved, unpinned or pinned makes another")
    check(H.refusal(songKnown: false, covers: 0, signs: 0, sinceCover: 9) != nil, "picture: never before anything is known, though nothing is on its way")
    check(H.refusal(songKnown: true, covers: 0, signs: 0, sinceCover: 9) == nil && H.refusal(songKnown: true, covers: 0, signs: 0, sinceCover: .infinity) == nil, "picture: a whole Home")
    check(H.refusal(songKnown: true, covers: 0, signs: 0, sinceCover: 0.2) != nil, "picture: not through a cover's fade")
    var covers = Coming(), signs = Coming()
    func ok(_ t: Double) -> Bool { H.refusal(songKnown: true, covers: covers.count(t, within: H.cover), signs: signs.count(t, within: H.sign), sinceCover: t - covers.lastEnd) == nil }
    let a = covers.begin(10), b = covers.begin(10)
    check(!ok(12), "picture: a cover still coming stands in its way")
    covers.end(a, 12); check(!ok(14), "picture: nor with one of two in")
    // (The same end for a cover that came and one asked for that there is none of.)
    covers.end(b, 14); check(ok(15), "picture: asked for, and there is none: no hindrance")
    covers.end(b, 15); covers.end(b, 15); let c = covers.begin(20)
    check(!ok(21), "picture: put down three times, the next one still counts")
    check(ok(51), "picture: one that never says it is done stops counting"); covers.end(c, 60)
    let s1 = signs.begin(60); check(!ok(62), "picture: a tile just come up on its sign may yet have its picture")
    check(ok(81), "picture: a tile whose design is its sign does not hold it up for good")
    signs.end(s1, 82); signs.end(s1, 82)
    // Taken off Start and put back, ten times over: as many up as down.
    for i in 0..<10 { let x = signs.begin(90 + Double(i)); signs.end(x, 90.5 + Double(i)) }
    check(signs.count(101, within: H.sign) == 0 && covers.count(101, within: H.cover) == 0 && ok(101), "picture: nothing left behind")
}

// A thumb that rolls: a tap, a pan, or nothing it could pan.
do {
    typealias R = RollRule
    check(R.lands(travel: 8, followed: false) && R.lands(travel: 8, followed: true), "roll: within ten points it is a tap")
    check(R.lands(travel: 14, followed: false) && R.lands(travel: 24, followed: false), "roll: with nothing to pan it lands")
    check(!R.lands(travel: 14, followed: true) && !R.lands(travel: 24, followed: true), "roll: a page that went with the thumb is a pan")
    check(!R.lands(travel: 40, followed: false) && !R.lands(travel: .infinity, followed: false), "roll: a swipe, or two fingers, never")
}

// A turn of the phone: which changes are one.
do {
    typealias T = TurnRule
    let up = CGSize(width: 669, height: 951), flat = CGSize(width: 951, height: 669), folded = CGSize(width: 466, height: 678), side = CGSize(width: 678, height: 466)
    check(T.quarter(up, flat) && T.quarter(flat, up) && T.quarter(folded, side), "turn: upright, flat, folded on its side")
    check(!T.quarter(up, folded) && !T.quarter(up, side) && !T.quarter(folded, flat) && !T.quarter(up, CGSize(width: 669, height: 600)), "turn: a fold, a keyboard are none")
}

// His week against his usual (LFMShared.swift; run 198: "↑ 0% more than usual by now" before his weeks were read).
do {
    let up = Against(now: 402, usual: 356), down = Against(now: 80, usual: 100), same = Against(now: 1001, usual: 1000)
    check(!Against(now: 402, usual: 0).known && up.known, "usual: nothing said until it is known")
    check(up.arrow == "↑" && up.figure == "13%" && up.words == "more than usual" && down.arrow == "↓" && down.figure == "20%" && down.words == "less than usual", "usual: more and less")
    check(same.known && same.arrow == nil && same.figure == "level" && same.words == "the same as usual" && Against(now: 999, usual: 1000) == same, "usual: a difference of nothing is level, either way")
}

// Which way the window lies with a keyboard up (run 200, type-tag folded; the ask box; search over the library).
do {
    let folded = CGSize(width: 466, height: 678), typing = CGSize(width: 466, height: 340), side = CGSize(width: 678, height: 466), up = CGSize(width: 669, height: 951), flat = CGSize(width: 951, height: 669)
    func see(_ s: [CGSize]) -> LiesRule { var r = LiesRule(); for x in s { r.see(x) }; return r }
    check(!see([folded]).sideways && !see([folded, typing]).sideways && !see([folded, typing, folded, typing]).short, "lies: folded, a keyboard up is no turn")
    check(see([folded, typing, side]).short && see([side, CGSize(width: 678, height: 200)]).short, "lies: turned sideways, typing or not")
    check(!see([side, folded, typing]).short && !see([up, CGSize(width: 669, height: 601)]).sideways, "lies: back from sideways; open upright with a keyboard")
    check(see([flat]).sideways && !see([flat]).short && !see([flat, CGSize(width: 951, height: 340)]).short, "lies: open flat is never short, keyboard or not")
    // A view made while the keyboard is already up knows the window's own height; another window's is not taken.
    var r = LiesRule(); r.see(typing, window: folded)
    check(!r.sideways, "lies: made under the keyboard, it goes by the window")
    var o = LiesRule(); o.see(folded, window: side); o.see(side, window: folded)
    check(o.short, "lies: a window still in its old shape is not mixed in")
    var z = LiesRule(); z.see(.zero, window: folded); check(!z.sideways, "lies: no size, no turn")
}

// When the new layout is made and when it comes in, the system's word on time, late or never (run 200, posture-now).
do {
    typealias T = TurnRule
    // One turn, played: its animation begins at `setup`, its word comes at `word` (nil: never), the new page takes `layout` of the main thread
    // (nothing is seen or heard meanwhile), a look every 1/60 s. When the page came in, and when the app was let go.
    func play(setup: Double, word: Double?, layout: Double, lasts: Double = 0.4) -> (letGo: Double, comes: Double) {
        var t = 0.0, freed: Double?, first: Double?, onTime = 0
        while t < 20 {
            t += 1.0 / 60
            let ended = word.map { t >= $0 } ?? false, ran = t >= setup ? t - setup : nil
            guard let f = freed else {
                if T.letGo(ended: ended, sized: t >= setup, since: t, ran: ran, lasts: lasts) != nil { freed = t; t += layout }
                continue
            }
            if first == nil { first = t } else { onTime += 1 }
            if T.comesIn(freed: t - f, frames: t - first!, onTime: onTime, ended: ended, sized: true, ran: ran, lasts: lasts) { return (f, t) }
        }
        return (freed ?? 99, 99)
    }
    let good = play(setup: 0.04, word: 0.48, layout: 0.3), late = play(setup: 0.04, word: 4.1, layout: 0.3), never = play(setup: 0.04, word: nil, layout: 0.3)
    check(good.comes < 0.9 && good.letGo >= 0.48, "turn: on time, the page is in 0.4 s after it", "\(good)")
    check(late.comes == never.comes && late.comes - 0.04 <= 0.4 + T.patience + 0.3 + 0.1, "turn: a late word, or none, holds nothing up", "\(late) \(never)")
    // Run 271's own first turn: begun at 0.257, its word due soon after 1.54, where the layout had already begun: it is waited for.
    let near = play(setup: 0.257, word: 1.75, layout: 3.4, lasts: 0.93)
    check(near.letGo >= 1.75 && near.letGo < 1.8, "turn: a word a little late is waited for", "\(near)")
    // A quarter turn: its new page, made while it plays, is not shown before the system's word, is there the moment that word comes, and
    // comes without it too; and nothing stands over the app for good, whatever the system says or leaves unsaid.
    func quarter(word: Double?, made: Double, lasts: Double = 0.4) -> Double {
        var t = 0.06 + made, on = 0
        while t < 20 {
            t += 1.0 / 60; on += 1
            if T.comesIn(freed: t - 0.06, frames: Double(on) / 60, onTime: on, ended: word.map { t >= $0 } ?? false, sized: true, ran: t - 0.04, lasts: lasts, quarter: true) { return t }
        }
        return 99
    }
    check(quarter(word: 0.48, made: 0.2) >= 0.48 && quarter(word: 0.48, made: 0.2) < 0.52, "turn: its title is there as the turn ends")
    check(quarter(word: 1.8, made: 0.2) >= 1.8 && quarter(word: 0.48, made: 1.0) < 1.14, "turn: never squeezed into a turn still going; a page long in the making as soon as it is made")
    check(quarter(word: nil, made: 0.2) < 2.6 && quarter(word: 9, made: 0.2) < 2.6, "turn: a word that never comes holds the title 2 s, no longer")
    check(!T.givesUp(since: 5.5) && T.givesUp(since: 8.1), "turn: a turn that never ends is given up")
    for setup in [0.04, 1.2, 99] {
        for lasts in [0.0, 0.4, 1.0] {
            let p = play(setup: setup, word: nil, layout: 0.5, lasts: lasts)
            check(p.comes < 5, "turn: with no word at all the page still comes", "\(setup) \(lasts) \(p)")
        }
    }
    let slow = play(setup: 1.227, word: 1.67, layout: 2.4)
    check(slow.letGo >= 1.67 && slow.comes <= slow.letGo + 2.4 + 0.1, "turn: a slow set-up does not lay the page out in mid turn", "\(slow)")
    check(T.letGo(ended: false, sized: true, since: 1.58, ran: 0.35, lasts: 0.4) == nil, "turn: the limit counts from the turn's beginning")
    check(T.letGo(ended: false, sized: true, since: 0.06, ran: nil, lasts: 0) == "window at its size" && T.letGo(ended: false, sized: false, since: 2.1, ran: nil, lasts: 0) == "no turn came", "turn: a fold with no turn; one that never came")
    // The window still in its old shape, or the turn still playing: no page yet, however well it draws.
    check(!T.comesIn(freed: 0.5, frames: 0.2, onTime: 9, ended: true, sized: false, ran: 0.6, lasts: 0.4) && !T.comesIn(freed: 0.2, frames: 0.1, onTime: 5, ended: false, sized: true, ran: 0.5, lasts: 0.4), "turn: no page into a turn still going")
}

// The motions taken from Microsoft's code (LFMMotionRule.swift; animation-sources A12, A13, A30, B12, B15, D2, D3, D8-D10).
do {
    func near(_ a: Double, _ b: Double, _ by: Double = 1e-6) -> Bool { abs(a - b) <= by }
    // A curve begins at nothing and ends at all of it; a straight line is its own time.
    for c in [Bezier.w8, .easeInOut, .linear, Continuum.outCurve, Continuum.pageCurve, Continuum.placeCurve, Continuum.lettersCurve, ListMotion.removeCurve] {
        check(c.at(0) == 0 && c.at(1) == 1 && c.at(-1) == 0 && c.at(2) == 1, "curve: from 0 to 1, and held outside its time", "\(c)")
    }
    check(near(Bezier.linear.at(0.3), 0.3, 1e-9) && near(Bezier.easeInOut.at(0.5), 0.5, 1e-9), "curve: a line is its time; ease in-out is half way at half time")
    // Windows 8's curve is most of the way after a fifth of its time (the published curve: 0.1, 0.9, 0.2, 1).
    check(Bezier.w8.at(0.2) > 0.75 && Bezier.w8.at(0.2) < 0.9, "curve: Windows 8's is most of the way after a fifth", "\(Bezier.w8.at(0.2))")
    // WinJS's two opacity curves are steps: all there from the first moment, all there until the last.
    check(Bezier.snapIn.at(0.02) >= 1 && Bezier.snapOut.at(0.9) <= 0 && Bezier.snapOut.at(0.999) < 1, "curve: snap-in is whole at once, snap-out whole until its end")

    // Continuum out: the page 120 ms to 1.1, the name 152 ms.
    typealias C = Continuum
    check(C.pageOut == 0.120 && C.nameOut == 0.152 && C.inTime == 0.350, "continuum: 120 ms, 152 ms and 350 ms")
    check(C.pageLeaving(0) == 1 && near(C.pageLeaving(C.pageOut), 1.1) && C.pageComing(0) == 0.5 && C.pageComing(C.inTime) == 1, "continuum: the page leaves to 1.1 and comes from 0.5")
    let w = C.screen
    let l0 = C.leaving(0, width: w), l1 = C.leaving(C.nameOut, width: w)
    check(l0 == C.Pose(sx: 1, sy: 1, dy: 0), "continuum: the name begins as the row drew it", "\(l0)")
    let c80 = cos(80 * Double.pi / 180)
    check(near(l1.sx, 1.5) && near(l1.sy, 1.5 * c80) && near(l1.dy, 150 * 1.5 * c80), "continuum: the name ends 1.5 wide, tipped to 80 degrees, its 150 px drop inside the tip", "\(l1)")
    // It is an ease in: next to nothing in the first half, and it sinks further on the way than where it ends.
    let lh = C.leaving(C.nameOut / 2, width: w)
    check(lh.dy < 20 && lh.sx < 1.06, "continuum: the name has hardly moved at half time", "\(lh)")
    let deepest = stride(from: 0.0, through: C.nameOut, by: 0.001).map { C.leaving($0, width: w).dy }.max() ?? 0
    check(deepest > 70 && deepest < 90, "continuum: the name sinks about 79 px of the source's screen at its deepest", "\(deepest)")
    check(near(C.leaving(C.nameOut, width: w / 2).dy, l1.dy / 2), "continuum: its distances are by the screen's width")
    // In: the title from 225 px below, 1.5 wide and tipped; at rest exactly the title; a little past its place on the way.
    let t0 = C.coming(0, width: w), t1 = C.coming(C.inTime, width: w)
    check(near(t0.dy, 225) && near(t0.sx, 1.5) && near(t0.sy, 1.5 * c80), "continuum: the title begins 225 px below, 1.5 wide, tipped to 80 degrees", "\(t0)")
    check(t1 == C.Pose(sx: 1, sy: 1, dy: 0), "continuum: the title ends as the page draws it", "\(t1)")
    let highest = stride(from: 0.0, through: C.inTime, by: 0.001).map { C.coming($0, width: w).dy }.min() ?? 0
    check(highest < -1 && highest > -40, "continuum: the title's place goes a little past and comes back (the source's curve)", "\(highest)")
    check(near(C.past(width: 669, reach: 25), stride(from: 0.0, through: C.inTime, by: 1.0 / 240).map { let p = C.coming($0, width: 669); return (p.sy - 1) * 25 - p.dy }.max() ?? 0) && C.past(width: 669, reach: 25) > 20, "continuum: the rise past its place is the source's whole, on a wide screen too")
    check(C.coming(0.1, width: w).dy < 225 * 0.35, "continuum: the title is most of the way up after 100 ms", "\(C.coming(0.1, width: w))")
    // One name on the glass at every moment, never two, never none.
    var names: [C.Name] = []
    for i in 0...600 { let n = C.name(at: Double(i) / 1000); if names.last != n { names.append(n) } }
    check(names == [.row, .title] && C.name(at: C.nameOut - 0.0001) == .row && C.name(at: C.nameOut) == .title, "continuum: the row's name, then the title, in one frame", "\(names)")
    // The plan: a page built in time comes with its title; a late one after it, the same way; the page's own title last.
    let quick = C.plan(pageReady: 0.09), late = C.plan(pageReady: 0.6)
    check(quick.titleAt == C.nameOut && quick.together && near(quick.landsAt, 0.502), "continuum: a page built in time comes with its title", "\(quick)")
    check(late.titleAt == C.nameOut && late.pageAt == 0.6 && !late.together && near(late.landsAt, 0.95), "continuum: a late page never holds the title back, and the page's own title waits for both", "\(late)")
    check(C.steps(C.nameOut) >= 18 && C.steps(C.inTime) == 42, "continuum: a look every 120th of a second", "\(C.steps(C.nameOut)) \(C.steps(C.inTime))")

    // Back from a continuum page: the page shrinks to half in 167 ms; then the one under it from 1.25 in 200 ms and the row
    // from 80 degrees and 100 px above in 250 ms.
    check(C.backOut == 0.167 && C.backIn == 0.2 && C.backNameIn == 0.25, "continuum back: 167 ms, 200 ms and 250 ms")
    check(C.backLeaving(0) == 1 && near(C.backLeaving(C.backOut), 0.5) && C.backLeaving(C.backOut / 2) > 0.93, "continuum back: the page shrinks to half, late", "\(C.backLeaving(C.backOut / 2))")
    check(C.backComing(0) == 1.25 && C.backComing(C.backIn) == 1 && C.backComing(0.1) < 1.06, "continuum back: the page under it from 1.25, most of the way in 100 ms", "\(C.backComing(0.1))")
    let b0 = C.backName(0, width: w), b1 = C.backName(C.backNameIn, width: w)
    check(near(b0.sx, 1) && near(b0.sy, c80) && near(b0.dy, -100 * c80), "continuum back: the row begins tipped to 80 degrees, its 100 px lift inside the tip, not grown", "\(b0)")
    check(b1 == C.Pose(sx: 1, sy: 1, dy: 0), "continuum back: the row ends as the list draws it", "\(b1)")
    check(near(C.backName(0, width: 200).dy, b0.dy / 2), "continuum back: its lift is by the screen's width")
    let bq = C.backPlan(pageReady: 0.02), bl = C.backPlan(pageReady: 0.3)
    check(bq.pageAt == C.backOut && near(bq.restAt, 0.417) && bl.pageAt == 0.3 && near(bl.restAt, 0.55), "continuum back: the page under comes when the other is gone, or when it is drawn", "\(bq) \(bl)")

    // The source's px are view pixels of a Windows Runtime phone app, 400 wide, not Silverlight's wider screen.
    check(C.screen == 400, "continuum: the source's screen is 400 view pixels wide")
    // The pivot's lines: 200, 400 and 600 px of that screen behind a page a whole width away, in step with it at rest.
    check(near(PivotSlide.behind(group: 1, distance: w, width: w), 200) && near(PivotSlide.behind(group: 2, distance: w, width: w), 400) && near(PivotSlide.behind(group: 3, distance: w, width: w), 600), "pivot: three groups 200, 400 and 600 px behind")
    check(PivotSlide.behind(group: 2, distance: 0, width: 390) == 0 && PivotSlide.behind(group: 0, distance: 300, width: 390) == 0, "pivot: at rest, and what rides with the page, nothing")
    check(near(PivotSlide.behind(group: 1, distance: -195, width: 390), -195 * 200 / C.screen) && PivotSlide.behind(group: 1, distance: 900, width: 390) == PivotSlide.behind(group: 1, distance: 390, width: 390), "pivot: from the left too, and never more than a page away")
    check(PivotSlide.behind(group: 7, distance: w, width: w) == 600, "pivot: three groups at most")

    // The side panel: 364 px, 550 ms, Windows 8's curve, both ways.
    check(SidePanel.x(0, showing: true) == 364 && SidePanel.x(SidePanel.time, showing: true) == 0 && SidePanel.x(0, showing: false) == 0 && SidePanel.x(0.55, showing: false) == 364, "panel: 364 px in 550 ms, in and out")
    check(SidePanel.x(0.11, showing: true) < 364 * 0.25, "panel: on Windows 8's curve", "\(SidePanel.x(0.11, showing: true))")

    // Rows added and removed.
    check(ListMotion.addDelay(othersMove: true) == 0.24 && ListMotion.addDelay(othersMove: false) == 0 && ListMotion.closeDelay(removed: true) == 0.06, "rows: a new row waits 240 ms for the others; they close up 60 ms after one goes")
    check(near(ListMotion.added(othersMove: true), 0.4) && near(ListMotion.added(othersMove: false), 0.12) && near(ListMotion.removed(othersMove: true), 0.46) && near(ListMotion.removed(othersMove: false), 0.12), "rows: how long a change takes")
    check(ListMotion.grows == 0.85 && ListMotion.foundTime == 0.117 && ListMotion.lostTime == 0.093, "rows: from 0.85; search results 117 ms in, 93 ms out")

    // The dots, the switch, the zoom.
    check(DotsFade.shown == 0.25 && DotsFade.hidden == 0.75, "dots: in over 0.25 s, out over 0.75 s")
    check(SwitchRule.place(on: false, dx: 23, travel: 46) == 0.5 && SwitchRule.place(on: true, dx: -100, travel: 46) == 0 && SwitchRule.place(on: false, dx: 500, travel: 46) == 1, "switch: the thumb follows the finger between its ends")
    check(!SwitchRule.lifted(on: false, dx: 2, travel: 46) && SwitchRule.lifted(on: true, dx: -2, travel: 46), "switch: a drag that comes back leaves it as it was")
    check(SwitchRule.lifted(on: false, dx: 30, travel: 46) && !SwitchRule.lifted(on: false, dx: 15, travel: 46) && !SwitchRule.lifted(on: true, dx: -30, travel: 46) && SwitchRule.lifted(on: true, dx: -10, travel: 46), "switch: a drag leaves it on the side the thumb is nearer")
    check(SwitchRule.eased(0) == 0 && SwitchRule.eased(0.05) == 1 && SwitchRule.eased(0.01) > 0.9, "switch: all but over in its first fifth (ExponentialEase out, 15)", "\(SwitchRule.eased(0.01))")
    check(ZoomRule.ask(zoomedOut: false, magnification: 0.8) == .zoom && ZoomRule.ask(zoomedOut: false, magnification: 1.3) == .bounce && ZoomRule.ask(zoomedOut: false, magnification: 0.95) == .nothing, "zoom: together zooms out, apart bounces")
    check(ZoomRule.ask(zoomedOut: true, magnification: 1.3) == .zoom && ZoomRule.ask(zoomedOut: true, magnification: 0.8) == .bounce, "zoom: zoomed out, the other way round")
    check(ZoomRule.bounced(zoomedOut: false) == 1.05 && near(ZoomRule.bounced(zoomedOut: true), 0.95) && ZoomRule.bounceTime == 0.333 && ZoomRule.factor == 0.65, "zoom: 1.05 and back, 333 ms each")

    // A press Last.fm must confirm: sent until it says yes, sure again after a refusal (back at what it last confirmed).
    var q = Settle(false)
    check(q.sure && Sent.strength(sure: true) == 1, "sent: nothing pressed is sure")
    _ = q.press(true)
    check(!q.sure && Sent.strength(sure: q.sure) == 0.6, "sent: pressed and out is drawn as sent, not as done")
    _ = q.press(false)
    check(!q.sure, "sent: pressed back while the first is out is still not sure")
    var a = q.answered(true)
    check(a.send == false && !q.sure, "sent: the second press goes next, still not sure")
    a = q.answered(true)
    check(q.sure && !q.confirmed, "sent: sure once Last.fm has answered the last press")
    _ = q.press(true); a = q.answered(false)
    check(a.failed && q.sure && !q.confirmed && !q.wanted, "sent: refused, it is back at what Last.fm last confirmed, and that is sure")
}

// His plays of what Last.fm names, whatever capitals it names it in (LFMPlaysOf.swift).
do {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rules-plays-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let w = HistoryFile.openWriter(dir.appendingPathComponent("h.sqlite").path)
    check(PlaysOf.spellings(w)?.isEmpty == true, "his plays of: none in a file with none")
    // (Two of them the same letters set two ways: one letter with its accent, and a letter and an accent after it.)
    let artists = ["The xx", "the XX", "Björk", "BJÖRK", "Bjo\u{308}rk", "björk ", "Étoile", "étoile", "CHVRCHES", "Chvrches", "A", "a", "Zed", "Ⅷ"]
    let songs = ["Intro", "INTRO", "Été", "ÉTÉ", "E\u{301}te\u{301}", "It's", "100%", "a_b"]
    var kept: [Row] = []
    for i in 0..<4000 { kept.append(Row(uts: 1_700_000_000 + i * 200, artist: artists[(i * 7 + i / 13) % artists.count], album: ["", "One", "ONE", "Two"][i % 4], track: songs[(i * 5 + i / 11) % songs.count], image: nil)) }
    HistoryFile.exec(w, "BEGIN"); _ = HistoryFile.put(w, kept, names: [:]); HistoryFile.exec(w, "COMMIT")
    let names = PlaysOf.spellings(w) ?? [:]
    check(names.values.reduce(0) { $0 + $1.count } == artists.count && Set(names.keys) == Set(artists.map { $0.lowercased() }), "his plays of: every artist, each way it is written", "\(names)")
    // Against the plays themselves, counted one by one.
    var wrong: [String] = []
    for a in artists + ["THE XX", "BJÖRK", "ÉTOILE", "zed", "nobody"] {
        let mine = kept.filter { $0.artist.lowercased() == a.lowercased() }, ways = names[a.lowercased()] ?? []
        if PlaysOf.plays(w, artist: ways) != mine.count { wrong.append(a) }
        let bySong = PlaysOf.each(.track, w, artist: ways) ?? [:], byAlbum = PlaysOf.each(.album, w, artist: ways) ?? [:]
        for t in songs + ["intro", "été", "none"] where (bySong[t.lowercased()] ?? 0) != mine.filter({ $0.track.lowercased() == t.lowercased() }).count { wrong.append(a + " / " + t) }
        for l in ["One", "two", "three"] where (byAlbum[l.lowercased()] ?? 0) != mine.filter({ $0.album.lowercased() == l.lowercased() }).count { wrong.append(a + " // " + l) }
    }
    check(wrong.isEmpty, "his plays of: artists, songs and albums in any capitals, accented ones too, as counted one by one", "\(wrong)")
    // Plain letters: what the question with the case aside answered, song by song.
    let old = HistoryFile.number(w, "SELECT COUNT(*) FROM plays WHERE artist = 'THE XX' COLLATE NOCASE AND track = 'intro' COLLATE NOCASE") ?? -1
    check(old > 0 && PlaysOf.each(.track, w, artist: names["the xx"] ?? [])?["intro"] == old, "his plays of: the same count as the slow question gave")
    // Never a look through every play: each question goes by an index to the artist's own rows.
    for q in ["SELECT COUNT(*) FROM plays WHERE artist = 'a'", "SELECT track, COUNT(*) FROM plays WHERE artist = 'a' GROUP BY track", "SELECT album, COUNT(*) FROM plays WHERE artist = 'a' GROUP BY album", "SELECT MIN(artist) FROM plays WHERE artist > 'a'"] {
        var s: OpaquePointer?, plan = ""
        sqlite3_prepare_v2(w, "EXPLAIN QUERY PLAN " + q, -1, &s, nil)
        while sqlite3_step(s) == SQLITE_ROW { plan += String(cString: sqlite3_column_text(s, 3)) + "; " }
        sqlite3_finalize(s)
        check(plan.contains("SEARCH") && plan.contains("COVERING INDEX") && !plan.contains("SCAN") && !plan.contains("TEMP"), "his plays of: by an index, " + q.prefix(28), plan)
    }
    sqlite3_close(w)
    check(PlaysOf.spellings(nil) == nil && PlaysOf.plays(nil, artist: ["a"]) == nil && PlaysOf.each(.track, nil, artist: ["a"]) == nil, "his plays of: a file that is not open gives no count, not 0")
}

// A widget's load on a bad network (LFMWidgetData.swift): over in its time with what there is, or the last good one.
do {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rules-widget-\(UUID().uuidString)")
    WClient.dir = dir.appendingPathComponent("small"); WClient.lasting = dir.appendingPathComponent("last")
    for d in [WClient.dir, WClient.lasting] { try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
    defer { try? FileManager.default.removeItem(at: dir) }
    WClient.account = ("key", "listener")
    WClient.limit = (asks: 3, cover: 2, whole: 4.5)
    final class Net: @unchecked Sendable {
        let lock = NSLock()
        var answers = true, covers = true, at = 0, most = 0, asked: [String] = [], wait = 0.1
        func begin(_ s: String) { lock.lock(); at += 1; most = max(most, at); asked.append(s); lock.unlock() }
        func end() { lock.lock(); at -= 1; lock.unlock() }
        func reset() { lock.lock(); most = 0; asked = []; lock.unlock() }
    }
    let net = Net()
    let picture: Data = {
        let c = CGContext(data: nil, width: 900, height: 900, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.4, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 900, height: 900))
        let out = NSMutableData(), d = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(d, c.makeImage()!, nil); CGImageDestinationFinalize(d)
        return out as Data
    }()
    WClient.fetch = { req in
        let url = req.url!.absoluteString, cover = url.hasPrefix("https://cover/")
        net.begin(url); defer { net.end() }
        // Nothing answers: silent until it is let go.
        try await Task.sleep(nanoseconds: (cover ? net.covers : net.answers) ? UInt64(net.wait * 1e9) : 60_000_000_000)
        let ok = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        if cover { return (picture, ok) }
        let uts = Int(Date().timeIntervalSince1970) - 600
        let body: String
        if url.contains("user.getinfo") { body = #"{"user":{"playcount":"4321"}}"# }
        else if url.contains("track.getinfo") { body = #"{"track":{"listeners":"10","playcount":"20","userplaycount":"3"}}"# }
        else { body = ##"{"recenttracks":{"track":[{"name":"Marble","artist":{"#text":"Nadia Sorel"},"album":{"#text":"Tender Horizons"},"image":[{"#text":"https://cover/a.png"}],"date":{"uts":"\##(uts)"}}],"@attr":{"total":"214"}}}"## }
        return (Data(body.utf8), ok)
    }
    func load(_ kind: String) -> (LFMEntry, Double) {
        let done = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable { var e = LFMEntry(date: Date()) }
        let box = Box(), t = Date()
        Task.detached { box.e = await WClient.load(kind); done.signal() }
        done.wait()
        return (box.e, Date().timeIntervalSince(t))
    }
    func empty() { for f in (try? FileManager.default.contentsOfDirectory(at: WClient.dir, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: f) } }
    // (A slow machine is given room: what is tested is that a load ends, not how fast this one is.)
    let room = 12.0

    net.answers = false; net.covers = false
    let (none, t0) = load("now")
    check(t0 < room && none.seen == nil && none.song == nil, "widget: nothing answers and nothing was ever seen: over in its time, empty", "\(t0) s")
    net.answers = true
    let (bare, t1) = load("now")
    check(t1 < room && bare.song?.title == "Marble" && bare.yours == 3 && bare.image(bare.song) == nil, "widget: a cover that never comes does not hold the song up", "\(t1) s")
    net.covers = true; empty()
    let (good, _) = load("now")
    check(good.image(good.song)?.cg.width == 600, "widget: the cover, decoded once at the size it is drawn", "\(good.image(good.song)?.cg.width ?? 0)")
    net.answers = false; net.covers = false
    let (again, t2) = load("now")
    check(t2 < room && again.song?.title == "Marble" && again.image(again.song) != nil && again.seen != nil, "widget: nothing answers: the kept answer and its cover", "\(t2) s")
    empty()
    let (last, t3) = load("now")
    check(t3 < room && last.song?.title == "Marble" && last.yours == 3 && last.seen.map { abs($0.timeIntervalSince(good.seen ?? .distantPast)) < 60 } == true && last.date > good.date, "widget: and with those gone too, the last good one, with when it was seen, never an empty tile", "\(t3) s, seen \(String(describing: last.seen)) against \(String(describing: good.seen)), yours \(String(describing: last.yours)) \(String(describing: last.song?.title))")
    net.answers = true; net.covers = true; empty(); net.reset(); net.wait = 0.3
    let (week, _) = load("week")
    check(week.weekPlays == 214 && week.groundImage != nil && net.most == 2 && net.asked.filter { $0.contains("audioscrobbler") }.count == 2, "widget: the week's two questions are asked together", "most \(net.most), asked \(net.asked.count), \(String(describing: week.weekPlays)), picture \(week.groundImage != nil)")
    empty(); net.reset()
    let (streak, _) = load("streak")
    check(streak.scrobbles == 4321 && streak.song?.title == "Marble" && net.most == 2, "widget: the streak's too")
}

// The phone pages' sizes against Windows Phone's own table (LFMMetrics.swift; Theme resources for Windows Phone,
// ff769552(v=vs.105)): a Windows Phone pixel is 0.8 pt, type is never under 15 pt and nothing touched is under 44 pt.
do {
    let table: [(String, CGFloat, CGFloat)] = [
        ("PhoneFontSizeSmall 18.667", WP.small, 15), ("PhoneFontSizeNormal 20", WP.normal, 16), ("PhoneFontSizeMedium 22.667", WP.medium, 18),
        ("PhoneFontSizeMediumLarge 25.333", WP.mediumLarge, 20), ("PhoneFontSizeLarge 32", WP.large, 26), ("PhoneFontSizeExtraLarge 42.667", WP.extraLarge, 34),
        ("PhoneFontSizeExtraExtraLarge 72", WP.title1, 58), ("PhoneFontSizeHuge 186.667", WP.huge, 149), ("the 24 px margin", WP.margin, 19),
        ("the 12 px gutter", WP.gutter, 10), ("PivotItem's 28 px top", WP.pivotTop, 22), ("the 173 px tile", WP.tile, 138),
    ]
    for (name, got, want) in table { check(got == want, "metrics: \(name) is \(Int(want)) pt", "\(got)") }
    check(WP.title1 < WP.huge && WP.sectionHeader <= WP.title1 && WP.large < WP.extraLarge && WP.normal < WP.large && WP.small <= WP.normal, "metrics: the ramp stands in order")
    check((17...40).allSatisfy { WP.pt(CGFloat($0)) >= WP.leastType && WP.pt(CGFloat($0)) <= CGFloat($0) }, "metrics: no type under 15 pt, none larger than it was")
    check(WP.rowArt + WP.rowGap >= WP.touch, "metrics: a list's row is a touch tall", "\(WP.rowArt + WP.rowGap)")
    // Folded (466 pt), open upright (669 pt) and three iPhone widths: Start's room is the section less its margin and 12 pt.
    for (w, peek, cols) in [(466.0, 38.0, 3), (669.0, 56.0, 4), (375.0, 38.0, 2), (390.0, 38.0, 2), (430.0, 38.0, 2)] as [(CGFloat, CGFloat, Int)] {
        let room = w - peek - WP.margin - 12
        let n = WP.columns(room, gap: 12)
        let tile = ((room - 12 * CGFloat(n - 1)) / CGFloat(n)).rounded(.down)
        check(n == cols && tile >= 110 && tile <= 175 && (tile - 12) / 2 >= WP.touch, "metrics: \(Int(w)) pt across is \(cols) tiles", "\(n) of \(tile)")
    }
}

// The old page in the new shape until the new one is drawn: its own size, from the top left corner (LFMSettle.swift, TurnRule.stands).
do {
    let up = CGSize(width: 669, height: 951)
    check(TurnRule.stands(up) == CGPoint(x: 334.5, y: 475.5), "turn: the old page stands from the top left corner at its own size")
}

// Which tiles an opening turns to new faces (LFMSettle.swift, HandoverRule).
do {
    let w = 100, h = 100
    var a = [UInt8](repeating: 60, count: w * h * 4), b = a
    for i in b.indices { b[i] = UInt8(60 + (i * 7) % 30) }
    check(!HandoverRule.changed(a, b, width: w, x: 10, y: 10, w: 40, h: 40), "handover: the same face drawn another way has not changed")
    // Other words: two lines of them, a twentieth of the tile.
    for y in 40..<43 { for x in 14..<40 { b[(y * w + x) * 4] = 240 } }
    check(HandoverRule.changed(a, b, width: w, x: 10, y: 10, w: 40, h: 40) && !HandoverRule.changed(a, b, width: w, x: 60, y: 10, w: 30, h: 40), "handover: other words have, and only the tile they are on")
    a = [UInt8](repeating: 200, count: w * h * 4)
    check(HandoverRule.changed(a, b, width: w, x: -20, y: 80, w: 40, h: 60) && !HandoverRule.changed(a, b, width: w, x: 200, y: 10, w: 40, h: 40) && HandoverRule.changed(a, [], width: w, x: 0, y: 0, w: 9, h: 9), "handover: half off the screen, wholly off it, nothing to compare with")
}

// A borrowed cover (LFMRowsRule.swift, StandInRule): no wrong album on the page, nothing false in the art cache.
do {
    // A song like the one playing, sent without a picture or an album; the artist's best known cover is "Winter Letters".
    let song = StandInRule.borrow(artistRow: false, album: "", cover: "Winter Letters")
    check(song.album == "" && song.standIn == "Winter Letters", "stand-in: a song's row takes the cover, never the cover's album as its own", "\(song)")
    // A song whose album is known keeps it, whatever cover it is shown with.
    let known = StandInRule.borrow(artistRow: false, album: "Amber Atlas", cover: "Winter Letters")
    check(known.album == "Amber Atlas" && known.standIn == "Winter Letters", "stand-in: a known album is kept")
    // The picture is kept under the record it is a picture of: not under the song's album, and not under no album at all.
    check(StandInRule.pictureAlbum(album: song.album, standIn: song.standIn) == "Winter Letters"
          && StandInRule.pictureAlbum(album: known.album, standIn: known.standIn) == "Winter Letters", "stand-in: the cache holds the cover under its own record only")
    check(StandInRule.pictureAlbum(album: "Amber Atlas", standIn: nil) == "Amber Atlas", "stand-in: a row's own picture is under its own album")
    // An artist's row: the cover's album is its album, as before, and nothing stands in.
    let artist = StandInRule.borrow(artistRow: true, album: "", cover: "Winter Letters")
    check(artist.album == "Winter Letters" && artist.standIn == nil, "stand-in: an artist's row is its cover's album")
    // No cover found: nothing changes, nothing stands in.
    let none = StandInRule.borrow(artistRow: false, album: "", cover: "")
    check(none.album == "" && none.standIn == nil, "stand-in: no cover, no stand-in")
    // A tile pinned from the row keeps no borrowed picture under the song's name.
    check(StandInRule.pinImage("u", standIn: "Winter Letters") == nil && StandInRule.pinImage("u", standIn: nil) == "u", "stand-in: a pin never keeps a borrowed picture")
}

// The stability pass of 12-25.
do {
    // Start's figures asked for while they were being worked out are worked out once more (they were dropped).
    var t = OnceMore()
    check(t.ask(), "once more: the first begins")
    check(!t.ask() && !t.ask(), "once more: asked while under way, it waits")
    check(t.over(), "once more: and is done again after")
    check(t.ask() && !t.over(), "once more: not again when nobody asked")
    // Covers: rows flung past book nothing. Ten ask at once: one goes, nine are told to wait a second and a half, and
    // the next turn stays a second and a half away (it was fifteen seconds).
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    var next = Date.distantPast
    var went = 0, longest = 0.0
    for _ in 0..<10 { if let w = CoverTurnRule.wait(now: t0, next: &next) { longest = max(longest, w) } else { went += 1 } }
    check(went == 1 && longest == 1.5 && next == t0.addingTimeInterval(1.5), "cover turn: nothing booked ahead", "\(went) \(longest)")
    check(CoverTurnRule.wait(now: t0.addingTimeInterval(1.5), next: &next) == nil, "cover turn: the next goes when its time comes")
    // "Last.fm isn't answering. This was read just now." is never said.
    check(!FromBeforeRule.says(readAt: 1000, now: 1030), "from before: read just now, nothing said")
    check(FromBeforeRule.says(readAt: 1000, now: 1000 + 600) && FromBeforeRule.says(readAt: 0, now: 5000), "from before: an old copy, or none, is said")
    let once = OnceFlag()
    check(once.first() && !once.first(), "once flag: true once")
    // An answer to an older question never goes over a newer one's.
    let q1 = Date(timeIntervalSince1970: 100), q2 = Date(timeIntervalSince1970: 102.5)
    check(AnswerOrder.takes(asked: q2, shown: q1) && !AnswerOrder.takes(asked: q1, shown: q2) && AnswerOrder.takes(asked: q1, shown: nil), "answer order: the older question's answer is not shown over the newer's")
    // The first turn's landing, come after a second turn began, does not call the second quiet.
    check(TurnQuiet.speaks(for: 4, now: 4) && !TurnQuiet.speaks(for: 4, now: 5), "turn: a landing speaks for its own turn alone")
    check(RestHoldRule.holds(finger: true, seen: false, now: 0, until: 0) && RestHoldRule.holds(finger: false, seen: true, now: 1, until: 1.2), "swipe: held under the finger and until the page has settled")
    check(!RestHoldRule.holds(finger: false, seen: false, now: 1, until: 2) && !RestHoldRule.holds(finger: false, seen: true, now: 2, until: 2), "swipe: never held without one, nor for good")
    check(!RestHoldRule.again(kept: [0, 0, 34, 84], given: [0, 0, 34, 84]) && !RestHoldRule.again(kept: [0, 0, 34, 84], given: nil), "swipe: a page that came to rest as it was is not laid out again")
    check(RestHoldRule.again(kept: [0, 0, 34, 84], given: [0, 0, 34, 0]) && RestHoldRule.again(kept: nil, given: [0, 0, 34, 84]), "swipe: a page at rest on other insets is")
    check(!StaleRule.showsDots(waited: 0.9, answered: false) && StaleRule.showsDots(waited: 1, answered: false) && !StaleRule.showsDots(waited: 5, answered: true), "stale: dots from a second without an answer")
    check(!StaleRule.showsAsOf(waited: 7.9, answered: false) && StaleRule.showsAsOf(waited: 8, answered: false) && !StaleRule.showsAsOf(waited: 30, answered: true), "stale: as of, from eight seconds, gone with an answer")
}

// ---- A tile while its picture is on its way (TileStandRule) ----
do {
    typealias R = TileStandRule
    check(R.ground(pictured: true, cover: true, address: true) == .picture && R.ground(pictured: true, cover: false, address: false) == .picture, "tile stand: the picture it has")
    check(R.ground(pictured: false, cover: true, address: true) == .cover, "tile stand: no picture yet, the record's cover when that is in hand")
    check(R.ground(pictured: false, cover: false, address: true) == .sign, "tile stand: a picture on its way, the tile's colour and its sign")
    check(R.ground(pictured: false, cover: false, address: false) == .name, "tile stand: no address for a picture, the record's name on its colour")
    check(!R.band(.sign, named: true, reads: false), "tile stand: no band on the tile's own colour")
    check(R.band(.picture, named: true, reads: false) && !R.band(.picture, named: true, reads: true), "tile stand: a band under the name only where the picture is too light")
    check(!R.band(.picture, named: false, reads: false) && !R.band(.cover, named: false, reads: false), "tile stand: never a band without its name")
    check(R.band(.cover, named: true, reads: false) && R.band(.name, named: true, reads: false), "tile stand: the band on the cover and on the name's colour as on a picture")
    check(R.peeks(header: true, picture: true, backdrop: false) && R.peeks(header: true, picture: false, backdrop: true), "tile stand: words behind a picture are peeked to")
    check(!R.peeks(header: false, picture: true, backdrop: true) && !R.peeks(header: true, picture: false, backdrop: false), "tile stand: no words, or no picture, no peek")
    check(R.named(peeks: false, up: false, leaving: true) && R.named(peeks: false, up: true, leaving: true), "tile stand: a tile with no words keeps its name through its turn")
    check(!R.named(peeks: true, up: true, leaving: false) && !R.named(peeks: true, up: false, leaving: true) && R.named(peeks: true, up: false, leaving: false), "tile stand: the name is down only while the words are up or leaving")
    check(R.picture("https://example.com/i/u/300x300/\(R.star).png") == nil && R.picture("") == nil && R.picture(nil) == nil, "tile stand: the star stand-in and an empty address are no picture")
    check(R.picture("https://example.com/i/u/300x300/abc.png") == "https://example.com/i/u/300x300/abc.png", "tile stand: a real address is kept")
}
// ---- end of TileStandRule ----

// What is on never waits on one bad line: the first try hangs, the second is asked beside it and wins.
func hedgeCases() async {
    func took(_ t: Date) -> Double { Date().timeIntervalSince(t) }
    let hang: @Sendable () async throws -> Int = { try await Task.sleep(nanoseconds: 30_000_000_000); return 1 }
    var t = Date()
    let hung = try? await Hedge.race(after: 0.25, limit: 2, first: hang, second: { 2 })
    check(hung?.value == 2 && hung?.second == true && took(t) > 0.2 && took(t) < 0.8, "hedge: the first connection hangs, the second answers", "\(String(describing: hung)) \(took(t))")
    t = Date()
    let asked = OnceFlag()
    let quick = try? await Hedge.race(after: 0.25, limit: 2, first: { 1 }, second: { _ = asked.first(); return 2 })
    check(quick?.value == 1 && quick?.second == false && took(t) < 0.2 && asked.first(), "hedge: a quick answer, and no second question")
    t = Date()
    let failedFirst = try? await Hedge.race(after: 1, limit: 2, first: { throw Hedge.TimedOut() }, second: { 2 })
    check(failedFirst?.value == 2 && took(t) < 0.5, "hedge: an answer of 500, the second is asked at once", "\(took(t))")
    t = Date()
    let both: (value: Int, second: Bool)? = try? await Hedge.race(after: 0.1, limit: 2, first: { throw Hedge.TimedOut() }, second: { throw Hedge.TimedOut() })
    check(both == nil && took(t) < 0.5, "hedge: no line at all (both fail at once), it says so at once")
    t = Date()
    let never = try? await Hedge.race(after: 0.1, limit: 0.5, first: hang, second: hang)
    check(never == nil && took(t) > 0.4 && took(t) < 1.2, "hedge: both hang, it gives up at its limit", "\(took(t))")
    t = Date()
    let used = Counter()
    let slowFirst = try? await Hedge.race(after: 0.1, limit: 2, first: { try await Task.sleep(nanoseconds: 300_000_000); used.add(); return 1 }, second: hang)
    check(slowFirst?.value == 1 && slowFirst?.second == false && took(t) < 0.9, "hedge: the first answers late, before the second: it wins")
    // The first try answering after the second has won: one answer is used, and the late one is called off.
    let late = Counter()
    let won = try? await Hedge.race(after: 0.1, limit: 2, first: { try await Task.sleep(nanoseconds: 400_000_000); late.add(); return 1 }, second: { 2 })
    try? await Task.sleep(nanoseconds: 600_000_000)
    check(won?.value == 2 && late.n == 0, "hedge: the first try, answering after the second has won, is never used", "\(late.n)")
}
final class Counter: @unchecked Sendable { private let l = NSLock(); private var v = 0; func add() { l.lock(); v += 1; l.unlock() }; var n: Int { l.lock(); defer { l.unlock() }; return v } }
// The hero's picture is the shown song's.
do {
    typealias H = HeroRule
    let before = H.Held(song: "a|one", photo: true)
    check(H.picture(song: "b|two", held: before, photoReady: false) == H.Held(song: "b|two", photo: false), "hero: a new song by another artist never keeps the picture before it")
    check(H.picture(song: "c|three", held: H.Held(song: "b|two", photo: false), photoReady: true).photo == false, "hero: a song whose artist's photo is ready has its cover")
    check(H.picture(song: "b|two", held: H.Held(song: "b|two", photo: false), photoReady: true, age: 0.4).photo == false, "hero: a photo arriving while the song stands changes nothing")
    check(H.picture(song: "b|two", held: H.Held(song: "b|two", photo: false), photoReady: true, age: 0.4, opening: true).photo == false, "hero: as the app opens, a photo read back within the first second changes nothing")
    check(H.picture(song: "a|one", held: nil, photoReady: true).photo == false, "hero: the first opening has the cover, with a photo ready too")
    check(H.wait(known: true, ready: false) == 0.25 && H.wait(known: true, ready: true) == 0 && H.wait(known: false, ready: false) == 0, "hero: a new song waits a quarter second for a photo kept on the phone, and for nothing else")
    let white = [UInt8](repeating: 255, count: 64), black = [UInt8](repeating: 4, count: 64)
    let dw = H.dim(white, x: 0.2...0.8, y: 0...0.3)
    check(dw > 0.5 && dw < 0.58, "hero: a white photo is darkened by a little over half under the title", "\(dw)")
    check(H.dim(black, x: 0.2...0.8, y: 0...0.3) == 0, "hero: a dark photo is not darkened at all")
    var half = black; half[2] = 255
    check(H.dim(half, x: 0.2...0.8, y: 0...0.3) > 0.5 && H.dim(half, x: 0.5...0.8, y: 0.5...0.9) == 0, "hero: only the stretch under the title counts")
    check(H.dim(nil, x: 0...1, y: 0...1) > 0.5, "hero: a photo not yet measured is taken for a light one")
    let lit = pow(1 - dw, 2.2)
    check(1.05 / (lit + 0.05) >= 4.4, "hero: white on the darkened white reads at 4.5:1", "\(1.05 / (lit + 0.05))")
    // The quiet lines read on the ground themselves.
    for (name, c) in [("orange", (0.86, 0.36, 0.2)), ("yellow", (0.95, 0.85, 0.2)), ("light blue", (0.55, 0.75, 0.95)), ("mid grey", (0.5, 0.5, 0.5)), ("last played's grey", (40.0 / 255, 40.0 / 255, 40.0 / 255))] {
        let g = H.ground(NowTileRule.ground(c))
        check(H.quiet(g.colour, g.quiet) >= 4.5 && NowTileRule.contrast(g.colour) >= 4.5, "hero: the state and the album read at 4.5:1 on \(name)", "\(H.quiet(g.colour, g.quiet)) at \(g.quiet)")
        check(max(g.colour.0, g.colour.1, g.colour.2) > 0.12, "hero: \(name) is not darkened to black for them", "\(g.colour)")
    }
    check(H.quiet(NowTileRule.ground((0.86, 0.36, 0.2)), 0.6) < 4.5, "hero: (the ground made for full white alone did not carry them)")
    // The words hang from the picture, in both cases, and the song's first line never moves.
    let u = 669.0 / 768, top = 184 * u, t = 148.0, gap = 10.0
    let w = H.width(screen: 951, u: u, tile: t, gap: gap)
    let cover = H.frame(width: w, height: 669, u: u, edge: 40 * u, rowTop: top, tile: t, gap: gap, photo: false)
    let photo = H.frame(width: w, height: 669, u: u, edge: 40 * u, rowTop: top, tile: t, gap: gap, photo: true)
    check(cover.side == w && cover.x == 0 && cover.foot == top + w && abs(cover.words - (cover.foot + 15 * u)) < 0.01, "hero: the cover is whole and the panel's full width, the words 15 u under it", "\(cover)")
    check(abs(photo.foot - (top + 2 * (t + gap))) < 0.01 && abs(photo.words - (photo.foot + 15 * u)) < 0.01, "hero: the photo ends on the third row's top edge, the words 15 u under it", "\(photo)")
    check(cover.words + H.wordsHeight * u < 669 && photo.words + H.wordsHeight * u < 669, "hero: the longest words fit under either")
    // Arranging Start: the bar across the foot changes neither the width nor the cover nor the words' place.
    let tEdit = 124.0, gEdit = 8.0
    check(H.width(screen: 951, u: u, tile: t, gap: gap) == w && H.width(screen: 951, u: u, tile: tEdit, gap: gEdit) != w, "hero: (from the arranging tiles the width would change: it is taken from the tiles at rest)")
    let coverEdit = H.frame(width: w, height: 669, u: u, edge: 40 * u, rowTop: top, tile: t, gap: gap, photo: false, bar: 72)
    check(coverEdit == cover, "hero: arranging, the cover and its words stand where they stood", "\(coverEdit)")
    let photoEdit = H.frame(width: w, height: 669, u: u, edge: 40 * u, rowTop: top, tile: t, gap: gap, photo: true, bar: 72)
    let covered = photo.words + H.wordsHeight * u - (669 - 72)
    check(covered > 0 && abs(photoEdit.words - (photo.words - covered)) < 0.01 && abs(photoEdit.foot - (photo.foot - covered)) < 0.01, "hero: arranging, the band under a photo rises by what the bar would cover and no more", "\(photoEdit) \(covered)")
    // Folded and turned: a cover that cannot have the full width stands on the words' edge.
    let small = H.frame(width: 200, height: 466, u: 0.8, edge: 32, rowTop: 147, tile: 90, gap: 6, photo: false)
    check(small.side < 200 && small.x == 32 && small.x + small.side <= 200 && small.words + H.wordsHeight * 0.8 <= 466, "hero: a cover short of the full width stands on the words' left edge", "\(small)")
    // A dark photo whose bright part is out of sight is no picture for a tile.
    var dark = [UInt8](repeating: 3, count: 64); for i in 0..<8 { dark[i] = 220 }
    check(TileStandRule.dull(dark) && !TileStandRule.dull(dark, y: 0...1), "tile: a dark photo whose bright part the wide cut leaves out is not used")
    var lit2 = [UInt8](repeating: 3, count: 64); lit2[28] = 90
    check(!TileStandRule.dull(lit2) && !TileStandRule.dull(nil) && TileStandRule.dull([UInt8](repeating: 0, count: 64)), "tile: one with something to see in sight is; one not yet measured is taken as it is")
    check(TileStandRule.picture(nil) == nil && TileStandRule.picture("") == nil, "tile: no address is no picture (a profile with none has its sign and name)")
}
do {
    // A cover on its way has the plain ground in its place, never the colour made from its name (it is not the cover's).
    typealias C = CoverStandRule
    typealias N = NowTileRule
    check(N.stands(was: "a|b|u", now: "a|b|u", wasPlaying: true, playing: true, pictured: true), "now tile: the next song of the same record keeps the cover still")
    check(!N.stands(was: "a|b|u", now: "a|c|v", wasPlaying: true, playing: true, pictured: true) && !N.stands(was: "a|b|u", now: "a|b|u", wasPlaying: true, playing: false, pictured: true), "now tile: another record, or the music stopping, turns it")
    check(!C.named(address: true, none: false, failed: false), "cover: on its way, its place is plain ground")
    check(!C.named(address: false, none: false, failed: false), "cover: no address yet, but one may be found: plain ground")
    check(C.named(address: true, none: false, failed: true) && C.named(address: false, none: true, failed: false), "cover: known not to come, the name stands there")
    check(!TideRule.shows(months: 0) && !TideRule.shows(months: 2) && TideRule.shows(months: 3), "tide: two months are no tide, three are")
}
do {
    // Scroll places: a pushed page's sections go with the page; two pages of one name keep their own.
    check(ScrollRule.gone("push2|artist x|wp|390", now: 2, left: 3) && !ScrollRule.gone("push1|artist x|wp|390", now: 2, left: 3), "scroll: Back takes the places of the page it leaves, and no other")
    check(!ScrollRule.gone("push10|a", now: 1, left: 2) && ScrollRule.gone("push10|a", now: 9, left: 11), "scroll: push1 is never push10")
    let a = ScrollRule.section(push: "push1|artist 5", name: "artist", header: "songs"), b = ScrollRule.section(push: "push2|artist 5", name: "artist", header: "songs")
    check(a != b && ScrollRule.gone(a, now: 1, left: 2) && !ScrollRule.gone(b, now: 1, left: 2), "scroll: a pushed pivot's section is forgotten with its page")
    check(ScrollRule.section(push: nil, name: "charts", header: "artists") == "charts|artists", "scroll: a hub's section keeps its hub's name")
}
do {
    // (Run beside the main thread, which waits: a wait at the top level would make every Task above the main thread's own.)
    let over = DispatchSemaphore(value: 0)
    Task.detached { await hedgeCases(); over.signal() }
    over.wait()
}

print("\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
