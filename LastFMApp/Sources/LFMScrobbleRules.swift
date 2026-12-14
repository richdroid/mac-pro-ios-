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
