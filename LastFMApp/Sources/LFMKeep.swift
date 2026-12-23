import Foundation

// Files written off the main thread, one after another in the order they were asked for (#42). The scrobbler wrote its whole
// log (400 entries) and the library's play counts (one per song he owns) on the main thread at every note and every
// scrobble, often with a finger down. The rule that keeps a scrobble from being lost or sent twice is an order: the queue
// is on disk before anything says its play is dealt with. So the queue itself is still written there and then by whoever
// changes it, and only what follows from it (the counts, the log) goes in this lane, after it, never before.
// Foundation only, so ci/lfm-rules-test.sh runs it.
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
