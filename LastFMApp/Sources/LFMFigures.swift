import Foundation

// How a row of figures is laid out and how a stretch of time is said where there is little room, Foundation only, so
// ci/lfm-rules-test.sh tests them.

// The columns of a row of figures: equal, unless the first (his listening time, the longest) needs more than its share. Then
// it has what it needs, half the row at most, and the others share the rest.
enum LeadRule {
    static func widths(_ width: Double, gap: Double, count n: Int, lead: Double) -> [Double] {
        guard n > 0 else { return [] }
        let room = max(0, width - gap * Double(n - 1)), even = room / Double(n)
        guard n > 1 else { return [room] }
        let first = min(max(even, lead.rounded(.up)), max(even, room / 2))
        return [first] + Array(repeating: (room - first) / Double(n - 1), count: n - 1)
    }
}

enum Spell {
    // "4 h 51", "9 h 05": hours and minutes in a narrow column. Nil where `duration`'s own words are already short ("48 min",
    // "2 h", and from ten hours the hours alone: "23 h").
    static func short(_ secs: Int) -> String? {
        let h = secs / 3600, m = (secs % 3600) / 60
        guard h > 0, h < 10, m > 0 else { return nil }
        return "\(h) h " + (m < 10 ? "0" : "") + "\(m)"
    }
}

// The songs on an artist's page: whose list is showing, whether the choice of lists stands over it, and what stands in for a
// list that isn't there. The choice has its place from the moment his own songs are known, whether or not Last.fm has answered
// (run 198: it came in with the answer and pushed his songs 50 pt down as he reached for one).
struct SongsRule: Equatable {
    enum Shows: Equatable { case his, theirs, waiting, none, away }
    let choice: Bool
    let shows: Shows
    // `asked`: the wait for Last.fm's answer is over. `heard`: it did answer.
    init(his: Int, theirs: Int, picked: Int, asked: Bool, heard: Bool) {
        choice = his > 0
        if his > 0, picked == 0 { shows = .his }
        else if theirs > 0 { shows = .theirs }
        else { shows = !asked ? .waiting : heard ? .none : .away }
    }
}

// The ask's row over the keyboard: how much further up it must go to stand whole above the keys with `air` under it.
enum AskRule {
    static let air = 16.0
    // Under this it is not clear.
    static let least = 12.0
    static func lift(foot: Double, keys: Double) -> Double { max(0, foot + air - keys) }
    // Where the page goes for that, from `at`, and how much room it must be given first: it can't be scrolled past `most`.
    static func move(foot: Double, keys: Double, at y: Double, most: Double) -> (to: Double, room: Double) {
        let want = y + lift(foot: foot, keys: keys)
        return (max(y, min(want, most)), max(0, want - max(y, most)))
    }
}
