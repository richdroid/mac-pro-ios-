import Foundation

// Scrobbling's rules as plain functions (Foundation only), so they are tested on their own: ci/lfm-rules-test.sh compiles
// this file with LastFMApp/Tests/main.swift and runs it on the Mac and in CI. The scrobbler
// (LFMScrobbler.swift) keeps the phone's side: the music player, the library, the queue on disk, the signed calls.
// Last.fm's rules (last.fm/api/scrobbling): a track over 30 s counts once played half its length or 4 min; stamped with its
// UTC start; up to 50 per call, oldest first; retry only when Last.fm is offline or busy (11, 16) or rate-limited (29),
// backing off; sign in again on 9; nothing older than 14 days is taken.

struct PendingScrobble: Codable, Hashable {
    let artist: String
    let title: String
    let album: String
    let albumArtist: String
    let started: Int
    let duration: Int?
    let how: String
    let item: UInt64
    // Held back until then (Last.fm's daily limit, ignored code 5: tried again the next UTC day, never dropped).
    var notBefore: Int? = nil
}

// A song in the library as catch-up reads it.
struct LibraryPlay: Sendable {
    let id: UInt64
    let plays: Int
    let last: Date?
    let artist: String
    let title: String
    let album: String
    let albumArtist: String
    let duration: Double
}

enum ScrobbleRules {
    static let batchSize = 50
    static let maxAge: TimeInterval = 14 * 86400

    // Two plays of one song closer than this are one play: half its length, at least 90 s. A live scrobble and the
    // library's later count of the same play land seconds apart; the same song played twice in a row lands a length apart.
    static func window(_ duration: Int?) -> Int { max((duration ?? 210) / 2, 90) }

    // A length or a place in a song as the player gives it: a live station's can be endless, and between songs there is none
    // (NaN). Either, made a whole number, stops the app; 0 is the player's own word for "not known".
    static func seconds(_ s: Double) -> Double { s.isFinite ? min(max(0, s), 7 * 86400) : 0 }

    static func norm(_ s: String) -> String {
        s.lowercased().folding(options: [.diacriticInsensitive], locale: nil).replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .whitespaces)
    }

    // A play scrobbled live: the library's count for the song as it began, plus this play, is where the next catch-up
    // starts, so a pause or a seek (which moves the library's last-played time) never makes catch-up send it again.
    static func liveBaseline(stored: Int?, base: Int) -> Int { max(stored ?? 0, base + 1) }

    // Songs whose play count rose since `before`: one scrobble per new play (at most 20 a song), the newest stamped back
    // from when it was last played by its length, earlier ones a length apart before it; none older than 14 days, none
    // already queued or sent (`sent`: artist, title, start), and no two overlapping.
    static func caughtUp(_ items: [LibraryPlay], before: [UInt64: Int], now: Date, queue: [PendingScrobble],
                         sent: [(artist: String, title: String, started: Int)]) -> [PendingScrobble] {
        let floor = now.addingTimeInterval(-maxAge + 600)
        var found: [PendingScrobble] = []
        for it in items {
            // A song not seen at the last look (new to the library) counts as one play, never its whole count.
            let new = before[it.id].map { it.plays - $0 } ?? 1
            guard new > 0, let last = it.last, last > floor else { continue }
            let len = it.duration > 30 ? it.duration : 210
            for k in 0..<min(new, 20) {
                let start = last.addingTimeInterval(-len * Double(k + 1))
                guard start > floor else { break }
                found.append(PendingScrobble(artist: it.artist, title: it.title, album: it.album, albumArtist: it.albumArtist,
                                             started: Int(start.timeIntervalSince1970), duration: it.duration > 0 ? Int(it.duration) : nil,
                                             how: "caught up", item: it.id))
            }
        }
        found = found.filter { f in
            let w = window(f.duration)
            return !queue.contains { $0.item == f.item && abs($0.started - f.started) < w } &&
                !sent.contains { norm($0.artist) == norm(f.artist) && norm($0.title) == norm(f.title) && abs($0.started - f.started) < w }
        }
        // Plays can't overlap: newest first, each one moved to end before the next one began.
        found.sort { $0.started > $1.started }
        var next = Int.max
        found = found.compactMap { f in
            let len = f.duration ?? 210
            let s = min(f.started, next == Int.max ? Int.max : next - len)
            guard Double(s) > floor.timeIntervalSince1970 else { return nil }
            next = s
            return PendingScrobble(artist: f.artist, title: f.title, album: f.album, albumArtist: f.albumArtist, started: s,
                                   duration: f.duration, how: f.how, item: f.item)
        }
        return found.reversed()
    }

    // The counts the next catch-up starts from: this look's, over what was kept. A song missing from this look keeps its count:
    // the library reads short while iOS is still opening it (after a restart, a sync), and counts taken from such a look
    // dropped every song it left out, which then came back as "new to the library": one play each at most, however many
    // there had been, and one for a song played by nobody since.
    static func counts(kept: [UInt64: Int], read items: [LibraryPlay]) -> [UInt64: Int] {
        kept.merging(items.map { ($0.id, $0.plays) }) { _, new in new }
    }

    // Something may go now: a play is waiting that isn't held for tomorrow, and no wait after a failure is running.
    static func due(_ queue: [PendingScrobble], retryAt: Date?, now: Date) -> Bool {
        (retryAt ?? .distantPast) <= now && !batch(queue, now: Int(now.timeIntervalSince1970)).isEmpty
    }

    // The next call's scrobbles: oldest first, fifty, none held back for later.
    static func batch(_ queue: [PendingScrobble], now: Int) -> [PendingScrobble] {
        Array(queue.filter { ($0.notBefore ?? 0) <= now }.sorted { $0.started < $1.started }.prefix(batchSize))
    }

    // What a failed call means for the scrobbles in it.
    enum Failure: Equatable {
        case retry      // offline, Last.fm away or busy (11, 16), rate-limited (29), any HTTP or network failure: back off, keep
        case reauth     // 9: the session was revoked: sign in again, keep
        case isolate    // 6, 13: one scrobble in the call is bad: send them one by one, drop only the bad one
    }
    static func failure(apiCode: Int?) -> Failure {
        switch apiCode {
        case 9?: return .reauth
        case 6?, 13?: return .isolate
        default: return .retry
        }
    }
    // The phone had no way out, or iOS ended the background time in the middle of it (URLError's codes): nothing is wrong at
    // Last.fm, so the wait doesn't grow. An evening of songs underground had made it hours, and home on Wi-Fi with the app
    // open nothing went until they had passed.
    static func phoneSide(_ urlError: Int) -> Bool { [-999, -1003, -1004, -1005, -1006, -1009, -1018, -1020].contains(urlError) }
    static let phoneWait: TimeInterval = 60
    // The look at what Last.fm already has, before a send, got no answer. Last.fm away or no network: nothing is sent blind
    // (that is how a play another scrobbler sent is counted twice); it waits with the rest. Any other refusal (17: his
    // listening is private) will never be answered, so the send goes on without the look.
    static func waitsForTheLook(apiCode: Int?) -> Bool { apiCode.map { [11, 16, 29].contains($0) } ?? true }
    // Seconds to wait after the nth failure in a row: 1, 2, 4 … minutes, at most 6 hours.
    static func backoff(attempt: Int) -> TimeInterval { min(60 * pow(2, Double(max(0, attempt - 1))), 6 * 3600) }

    // A scrobble Last.fm answered but ignored: kept for the next UTC day (5, the daily limit) or dropped, with why.
    static func ignored(_ code: Int, now: Int) -> (keepUntil: Int?, why: String) {
        switch code {
        case 5: return (nextUTCDay(after: now), "Daily limit reached: tried again tomorrow")
        case 1: return (nil, "Artist ignored by Last.fm")
        case 2: return (nil, "Track ignored by Last.fm")
        case 3: return (nil, "Too old for Last.fm")
        case 4: return (nil, "Time in the future")
        default: return (nil, "Ignored by Last.fm")
        }
    }
    static func nextUTCDay(after t: Int) -> Int { (t / 86400 + 1) * 86400 }
}

// MARK: - The song on now (the live watch), as plain values

// The song the system player has on, as the scrobbler tracks it. Every decision takes the time it is asked at, so the
// rules are tested without a player (LastFMApp/Tests): when a play counts, a pause the player never reported (S6), a
// restart against a momentary 0 (S8), the same song announced again (S12), now playing once per play (S7), skips (S10).
struct LivePlay: Equatable {
    let item: UInt64
    let artist: String
    let title: String
    let album: String
    let albumArtist: String
    let duration: Double
    let started: Date
    var played: Double = 0
    var since: Date?            // playing since (nil while paused)
    var sent = false
    var position: Double = 0
    // The library's play count for the song as this play began: the play, once scrobbled live, is base + 1 in the counts
    // the next catch-up compares with (function-audit-1214 S1).
    var base: Int = 0
    // Now playing told to Last.fm for this play, and when: once per play, again only if it may have lapsed (a resume
    // after a long pause), never on every seek, route change or resume (function-audit-1214 S7).
    var announced: Date?
    // The app went to the back during this play: what it heard of it stopped there (function-audit-1214 S10).
    var lapsed = false
    // The position stopped moving while the player still said "playing" (a pause from the Lock Screen it never reported,
    // function-audit-1214 S6): since when, so only real listening counts.
    var frozen: Date?
    // A reading near the start once: a restart only if the next reading agrees (S8: a route change reads 0 for a moment).
    var restartSeen = false

    func progress(at now: Date) -> Double { played + (since.map { now.timeIntervalSince($0) } ?? 0) }
    var progress: Double { progress(at: Date()) }
    // Last.fm's rule: longer than 30 s, and played half its length or four minutes, whichever comes first.
    var threshold: Double { min(duration / 2, 240) }
    func counts(at now: Date) -> Bool { duration > 30 && progress(at: now) >= threshold }
    var counts: Bool { counts(at: Date()) }

    mutating func pause(at now: Date) { if let s = since { played += now.timeIntervalSince(s); since = nil } }
    mutating func resume(at now: Date) { if since == nil { since = now } }

    // The player names a song again: it is this play still (a resume, a route change) when the ID matches, a song with no
    // library ID (0) also by title (S12), and the position hasn't gone back.
    func isSame(item other: UInt64, title t: String?, position pos: Double) -> Bool {
        other == item && (other != 0 || t == title) && pos + 2 >= position
    }

    // Now playing is due: never told for this play, or told long enough ago that Last.fm may have let it lapse.
    func announceDue(at now: Date) -> Bool {
        guard let a = announced else { return true }
        return now.timeIntervalSince(a) >= max(120, min(duration, 600))
    }

    // The play ends without counting: what the log says, or nil when nothing is noted (heard under 10 s, or it went on in
    // the back where catch-up sends it if it finished).
    func skipNote(at now: Date) -> String? {
        guard !sent, !counts(at: now), progress(at: now) > 10, !lapsed else { return nil }
        return duration <= 30 ? "Under 30 seconds" : "Skipped before half way"
    }

    enum Step: Equatable {
        case none
        case counted                    // it just reached the threshold: scrobble it now (sent is set)
        case restarted(LivePlay)        // played again from the top: the old play (scrobble it if it counts unsent)
    }

    // One reading of the player's position (once a second): restart, freeze, listening time, and the threshold.
    mutating func step(position pos: Double, playing: Bool, now: Date) -> Step {
        // Played again from the top (repeat one, or started over): the last play is done and a new one begins, but only
        // when two readings in a row agree (S8).
        if pos.isFinite, pos + 5 < position, pos < 15, progress(at: now) > 30 {
            if !restartSeen { restartSeen = true; return .none }
            if pos > 0.5 {
                let old = self
                self = LivePlay(item: item, artist: artist, title: title, album: album, albumArtist: albumArtist, duration: duration,
                                started: now.addingTimeInterval(-pos), since: playing ? now : nil, position: pos, base: base + 1)
                return .restarted(old)
            }
        }
        restartSeen = false
        if pos.isFinite {
            if abs(pos - position) < 0.5 {
                // Not moving: once for 5 s with "playing" still said, the time since it froze isn't listening.
                if let s = since {
                    if frozen == nil { frozen = now }
                    else if let f = frozen, now.timeIntervalSince(f) >= 5 { played += max(0, f.timeIntervalSince(s)); since = nil }
                }
            } else {
                frozen = nil
                if since == nil, playing { since = now }
            }
            position = pos
        }
        if !sent, counts(at: now) { sent = true; return .counted }
        return .none
    }
}

extension ScrobbleRules {
    // After a call that went through: where the phone's history must be read again from (function-audit-1214 S5). Plays
    // caught up are backdated behind ones the phone already keeps, so the earliest of them; live plays are never behind.
    static func recheckFrom(_ sent: [PendingScrobble], current: Int?) -> Int? {
        guard let b = sent.filter({ $0.how != "live" }).map(\.started).min() else { return current }
        return min(current ?? .max, b)
    }

    // Last.fm has this play already (another scrobbler, a second device): the same song, by name, within its window.
    static func alreadyThere(_ p: PendingScrobble, _ there: [(artist: String, title: String, uts: Int)]) -> Bool {
        there.contains { norm($0.artist) == norm(p.artist) && norm($0.title) == norm(p.title) && abs($0.uts - p.started) < window(p.duration) }
    }

    // Already queued: the same song starting within 30 s of a queued one.
    static func queued(_ queue: [PendingScrobble], item: UInt64, started: Int) -> Bool {
        queue.contains { $0.item == item && abs($0.started - started) < 30 }
    }

    // Last.fm's signature base: every parameter but `format` and `callback`, sorted by name, name then value, the secret
    // last (MD5 of it is api_sig).
    static func signatureBase(_ p: [String: String], secret: String) -> String {
        p.keys.filter { $0 != "format" && $0 != "callback" }.sorted().map { $0 + (p[$0] ?? "") }.joined() + secret
    }

    // A form body in RFC 3986's unreserved set, ASCII only: `.alphanumerics` is Unicode, so "Björk" went out as raw UTF-8
    // bytes (function-audit-1214 S11). Sorted, so the same call is the same body.
    static func form(_ p: [String: String]) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return p.keys.sorted().map { "\($0)=\(p[$0]!.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&")
    }
}

// MARK: - Its files

// Files written off the main thread, one after another in the order they were asked for (#42). The scrobbler wrote its whole
// log (400 entries) and the library's play counts (one per song he owns) on the main thread at every note and every
// scrobble, often with a finger down. The rule that keeps a scrobble from being lost or sent twice is an order: the queue
// is on disk before anything says its play is dealt with. So the queue itself is still written there and then by whoever
// changes it, and only what follows from it (the counts, the log) goes in this lane, after it, never before.
final class FileLane: @unchecked Sendable {
    private let q: DispatchQueue
    private let lock = NSLock()
    private var waiting: [URL: () -> Data?] = [:]
    init(_ name: String) { q = DispatchQueue(label: name, qos: .utility) }

    // The file's newest contents. Asked again before the first has been written, only the newest is.
    func write(_ url: URL, _ make: @escaping () -> Data?) {
        lock.lock()
        let first = waiting.updateValue(make, forKey: url) == nil
        lock.unlock()
        guard first else { return }
        q.async { [self] in
            lock.lock(); let m = waiting.removeValue(forKey: url); lock.unlock()
            if let d = m?() { try? d.write(to: url, options: .atomic) }
        }
    }
    // A read and a write as one step, after everything asked before it.
    func step(_ work: @escaping () -> Void) { q.async(execute: work) }
    func value<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { c in q.async { c.resume(returning: work()) } }
    }
    // Everything asked for so far is on disk when this returns (the app going to the back, a background refresh ending).
    func drain() { q.sync {} }
}

// How many times each song in the library had played when it was last looked at (scrobble-counts.json).
struct PlayCounts: Codable {
    var plays: [String: Int]
    static func read(_ url: URL) -> [UInt64: Int] {
        guard let d = try? Data(contentsOf: url), let c = try? JSONDecoder().decode(PlayCounts.self, from: d) else { return [:] }
        return c.plays.reduce(into: [:]) { if let id = UInt64($1.key) { $0[id] = $1.value } }
    }
    static func write(_ c: [UInt64: Int], _ url: URL) {
        let s = PlayCounts(plays: c.reduce(into: [:]) { $0["\($1.key)"] = $1.value })
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: url, options: .atomic) }
    }
    // A play scrobbled live is in the counts now, unless they were never taken (then the first look takes them all).
    static func countLive(_ item: UInt64, base: Int, _ url: URL) {
        var c = read(url)
        guard !c.isEmpty else { return }
        c[item] = ScrobbleRules.liveBaseline(stored: c[item], base: base)
        write(c, url)
    }
}
