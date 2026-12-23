import Foundation

// One thing he switches on and off that lives on Last.fm (a song's love, a tag on a thing): what he wants now, what Last.fm
// last confirmed, and what is out being sent. Foundation only, so ci/lfm-rules-test.sh tests it. One send at a time for each
// thing, so two quick presses can never arrive the wrong way round; what he pressed last is what is sent next; a send that
// fails with nothing newer goes back to the last confirmed state, never to "the state before the press", which may itself
// have been a press that never arrived.
struct Settle: Equatable {
    private(set) var confirmed: Bool
    private(set) var wanted: Bool
    private(set) var sending: Bool?
    // A send that failed may still have reached Last.fm (a time-out): the next press is sent even if it matches `confirmed`.
    private var unsure = false
    init(_ confirmed: Bool) { self.confirmed = confirmed; wanted = confirmed }

    var settled: Bool { sending == nil && wanted == confirmed }

    // A press: what to send now, or nothing when a send is out (it follows that one) or nothing changes.
    mutating func press(_ on: Bool) -> Bool? { wanted = on; return next() }

    // The send came back. `send`: what goes next (he pressed again meanwhile). `failed`: put back, and say so.
    mutating func answered(_ ok: Bool) -> (send: Bool?, failed: Bool) {
        guard let was = sending else { return (nil, false) }
        sending = nil
        if ok { confirmed = was; unsure = false; return (next(), false) }
        unsure = true
        if wanted != was { return (next(), false) }
        let changed = wanted != confirmed
        wanted = confirmed
        return (nil, changed)
    }

    // Another hand set it, later than his last press here (the widget's heart): that stands, confirmed.
    mutating func heard(_ on: Bool) {
        wanted = on
        if sending == nil { confirmed = on; unsure = false } else { unsure = true }
    }

    private mutating func next() -> Bool? {
        guard sending == nil, wanted != confirmed || unsure else { return nil }
        sending = wanted
        return wanted
    }
}

// The first `n` whose key hasn't come before, in their order. A plain loop on purpose: the same thing written as a lazy
// filter that remembers what it has seen is asked twice by `prefix`, answers differently the second time, and stops the
// app (Home's Charts tile before his week is counted, which is the first opening of a build; found 12-23 by the bench).
extension Sequence {
    func firstOfEach<K: Hashable>(_ n: Int, by key: (Element) -> K) -> [Element] {
        var seen = Set<K>(), out: [Element] = []
        for e in self where out.count < n && seen.insert(key(e)).inserted { out.append(e) }
        return out
    }
}
