import Foundation
import SQLite3

// His whole history, on the phone. Every scrobble since he joined is read once, newest first, into a small SQLite file;
// after that only what's new is asked for. Everything the app says about him as a listener (streaks, what's rising,
// first plays, eras) is worked out here from his own plays, never from a top list someone else ranked.
private let TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

// Row (one play as Last.fm gives it): LFMHistoryFile.swift.

// LocalDay (days, hours and months on his calendar): LFMCalendar.swift.
extension LocalDay {
    static var today: Int { key(Int(Clock.now.timeIntervalSince1970)) }
}

actor HistoryDB {
    static let shared = HistoryDB()
    // The screens' own connection, read only: what a screen asks (a chart, the library, a page) never waits behind the
    // history being kept, the insights worked out or track lengths filled in on the one above (run 12: Charts still
    // turning at 9 s). WAL lets the two read and write at once.
    static let reader = HistoryDB(reader: true)
    // A detail page's own connection (run 164 review, blocker 1: the upright artist page turned in hollow, his story 1.4 s
    // after the tap): a page's story never waits behind Charts' pivots and collages queued on `reader`.
    static let pages = HistoryDB(reader: true)
    // How many plays each artist (album, song) has, sorted, for a page's rank, kept until the file changes (PRAGMA
    // data_version): the rank was a group-by over every play, at every page opened.
    var rankCounts: [String: (version: Int, counts: [Int])] = [:]
    // The ways each artist is written in his plays (LFMData.swift, `written`), kept the same way. The writer's own changes
    // don't move its data_version, so it keeps none (`reads`).
    var spellings: (version: Int, names: [String: [String]])?
    var reads: Bool { isReader }
    private(set) var db: OpaquePointer?
    private let isReader: Bool
    static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent(LastFM.shared.mock ? "history-mock.sqlite" : "history.sqlite")
    }

    // Both kinds are opened on their first question, on the actor's own thread (#42: the writer opened its file, with its
    // journal and eight indexes to look over, where it was first named, on the main thread inside the launch: 228 samples in
    // HistoryDB.init across run 180's stalls). Nothing can be asked before it is open: every question goes through prepare().
    // The writer's is opened once for the whole app, and a reader opens only after it (LFMHistoryFile.swift: three opening
    // together after the app had been ended refused each other's questions, and a refused question read as "0 plays").
    init(reader: Bool = false) { isReader = reader }
    private var opened = false
    private static let writer: OpaquePointer? = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = HistoryDB.url
        // The build starts each launch it asks for afresh (-fresh YES), to film the first read.
        if UserDefaults.standard.bool(forKey: "fresh") { for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + s) } }
        return HistoryFile.openWriter(url.path)
    }()
    private func open() {
        opened = true
        // A reader waits here until the writer has the file open (Swift makes `writer` once, whoever asks first).
        let w = Self.writer
        db = isReader ? HistoryFile.openReader(Self.url.path) : w
        if db == nil { opened = false; misses += 1 }
    }

    // Questions this connection could not ask, or that did not run to their end. A screen never reads one as "none":
    // it asks through `known`, or compares this before and after.
    private(set) var misses = 0
    func refused() { misses += 1 }
    private func miss(_ rc: Int32, _ what: String) { misses += 1; HistoryFile.check(rc, db, String(what.prefix(48))) }

    // The one way to ask when "nothing" and "not known" must not be mixed up: nil if anything asked inside was refused or
    // cut short (never 0, never an empty list). Everything inside reads the file as it stood at one moment, so a count and
    // the list it belongs to agree. On any of the three connections:
    //     let week = await HistoryDB.reader.known { $0.between(from, to) }      // Int?; nil = not known yet
    private var asking = 0
    func known<T>(_ ask: (isolated HistoryDB) -> T) -> T? {
        if !opened { open() }
        guard db != nil else { return nil }
        let before = misses
        let outer = asking == 0
        if outer, !HistoryFile.exec(db, "BEGIN") { misses += 1; return nil }
        asking += 1
        let v = ask(self)
        asking -= 1
        if outer, !HistoryFile.exec(db, "COMMIT") { misses += 1; sqlite3_exec(db, "ROLLBACK", nil, nil, nil) }
        return misses == before ? v : nil
    }

    func prepare(_ sql: String) -> OpaquePointer? {
        if !opened { open() }
        guard db != nil else { return nil }
        var s: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &s, nil)
        if rc != SQLITE_OK { miss(rc, sql); sqlite3_finalize(s); return nil }
        return s
    }
    func rows(_ sql: String, _ binds: [Any] = [], _ each: (OpaquePointer) -> Void) {
        guard let s = prepare(sql) else { return }
        defer { sqlite3_finalize(s) }
        for (i, b) in binds.enumerated() {
            if let n = b as? Int { sqlite3_bind_int64(s, Int32(i + 1), sqlite3_int64(n)) }
            else if let t = b as? String { sqlite3_bind_text(s, Int32(i + 1), t, -1, TRANSIENT) }
        }
        var rc = sqlite3_step(s)
        while rc == SQLITE_ROW { each(s); rc = sqlite3_step(s) }
        // Ended by anything but its last row: what was read is not the answer.
        if rc != SQLITE_DONE { miss(rc, sql) }
    }
    func text(_ s: OpaquePointer, _ i: Int32) -> String { sqlite3_column_text(s, i).map { String(cString: $0) } ?? "" }
    func int(_ s: OpaquePointer, _ i: Int32) -> Int { Int(sqlite3_column_int64(s, i)) }

    func meta(_ k: String) -> String? { var v: String?; rows("SELECT v FROM meta WHERE k=?", [k]) { v = text($0, 0) }; return v }
    func setMeta(_ k: String, _ v: String) {
        // (A reader keeps nothing: what it worked out is worked out again.)
        guard !isReader, let s = prepare("INSERT OR REPLACE INTO meta(k, v) VALUES(?, ?)") else { return }
        sqlite3_bind_text(s, 1, k, -1, TRANSIENT); sqlite3_bind_text(s, 2, v, -1, TRANSIENT)
        let rc = sqlite3_step(s)
        if rc != SQLITE_DONE { miss(rc, "meta " + k) }
        sqlite3_finalize(s)
    }

    // A page's plays and their covers, in one transaction. Plays already kept are left as they are.
    @discardableResult func insert(_ rs: [Row]) -> Int {
        guard !rs.isEmpty else { return 0 }
        if !opened { open() }
        guard db != nil, HistoryFile.exec(db, "BEGIN IMMEDIATE") else { misses += 1; return 0 }
        let added = put(rs)
        // The plays kept have changed (HistoryFile.changed): what was counted from all of them is counted again.
        if added > 0, !HistoryFile.changed(db) { misses += 1 }
        if !HistoryFile.exec(db, "COMMIT") { misses += 1; sqlite3_exec(db, "ROLLBACK", nil, nil, nil); return 0 }
        return added
    }
    // The rows themselves, inside whoever's transaction it is (`plays: false`: only their covers' addresses): HistoryFile.put,
    // which keeps a play sent under a renamed name under the new one (LFMNames.swift).
    private func put(_ rs: [Row], plays: Bool = true) -> Int {
        let r = HistoryFile.put(db, rs, plays: plays, names: names())
        misses += r.refused
        return r.added
    }

    // MARK: One name per artist (LFMNames.swift)

    // The renamed names (was: now), read once and again whenever they have changed (Names.generation). A connection that
    // could not read them goes on with the ones it had.
    // Inside a read under way (`known`, a chart being counted) the file is seen as it was when the read began: the names
    // read there are used for that read and not taken as the latest (NameMap).
    private var nameMap = NameMap()
    private func names() -> [String: String] {
        if !opened { open() }
        return nameMap.current(gen: Names.generation, inRead: asking > 0) { Names.applied(db) }
    }
    // For the questions that ask case aside: the other name his plays of this one are kept under, if there is one that is
    // more than the same name in other capitals.
    func nowAnyCase(_ artist: String) -> String? {
        let m = names()
        guard !m.isEmpty else { return nil }
        let l = artist.lowercased()
        let to = m[artist] ?? m.first { $0.key.lowercased() == l }?.value
        return to.flatMap { $0.lowercased() == l ? nil : $0 }
    }
    // The name an artist's plays are kept under: every question that names an artist asks under this, so a page opened
    // with the name a play was sent under (the list of what he just played, a pin made before) finds its plays.
    func now(_ artist: String) -> String { names()[artist] ?? artist }
    // What the names step needs in one look: his plays by artist, what Last.fm has been asked, whether it is switched off.
    func nameStand() -> (counts: [String: Int], answers: [String: (now: String, asked: Int, applied: Int)], total: Int)? {
        known { h -> (counts: [String: Int], answers: [String: (now: String, asked: Int, applied: Int)], total: Int)? in
            guard let c = Names.counts(h.db), let a = Names.answers(h.db) else { h.misses += 1; return nil }
            return (c, a, h.count())
        } ?? nil
    }
    // Whether the names are to be looked at now: not switched off (meta "names"), and not already today ("namesDay").
    func nameDue() -> Bool? { known { $0.meta("names") != "off" && Int($0.meta("namesDay") ?? "") != LocalDay.today } }
    func nameAnswer(was: String, now: String) { if !opened { open() }; if !Names.answer(db, was: was, now: now, at: Int(Date().timeIntervalSince1970)) { misses += 1 } }
    func nameStop(_ was: String) { if !opened { open() }; Names.stop(db, was: was) }
    // How many names were renamed (0: none held in the file as counted, Names.rename); nil when the file refused and
    // nothing changed.
    func rename(_ pairs: [(was: String, now: String)], expect: [String: Int]) -> Int? {
        if !opened { open() }
        guard !isReader, db != nil else { return nil }
        return Names.rename(db, pairs, expect: expect)
    }
    func undoNames() -> Bool { if !opened { open() }; return !isReader && Names.undo(db) }
    // Whether the names are switched off in the file, and how many plays stand renamed; and switched on again.
    func nameState() -> (off: Bool, renamed: Int)? { if !opened { open() }; return Names.state(db) }
    func namesOn() -> Bool { if !opened { open() }; return !isReader && Names.on(db) }
    // The names in hand for what is keyed by a name outside this file (Names.hold).
    func nameBook() -> (now: [String: String], sent: [String: String])? {
        if !opened { open() }
        guard let now = Names.applied(db) else { return nil }
        if now.isEmpty { return ([:], [:]) }
        return Names.lastSent(db).map { (now, $0) }
    }

    // A stretch read again whole from Last.fm: what's kept for it is replaced, so a play he deleted or edited on the
    // website leaves the phone too (function-audit-1214 F3). Returns the change in the count.
    // Taken out and put back as one change (run 185: they were two, and the last two weeks are read again at every launch,
    // so a chart or a tile that read between them counted a fortnight with nothing in it: "7 days, 0 plays"). If any part
    // of it is refused the stretch stays as it was.
    @discardableResult func replace(from: Int, to: Int, with rs: [Row]) -> Int {
        if !opened { open() }
        // Nearly every launch the two weeks read again are, play for play, the two weeks kept: then nothing is taken out and
        // put back (it was some 800 rows and their four indexes rewritten at every launch, and it would count as a change to
        // the history each time: HistoryFile.changed). Only a cover Last.fm has gained since is added.
        if HistoryFile.holds(db, from: from, to: to, rs) == true {
            if HistoryFile.exec(db, "BEGIN IMMEDIATE") { _ = put(rs, plays: false); if !HistoryFile.exec(db, "COMMIT") { sqlite3_exec(db, "ROLLBACK", nil, nil, nil) } }
            return 0
        }
        let before = misses
        guard let n = HistoryFile.number(db, "SELECT COUNT(*) FROM plays"), HistoryFile.exec(db, "BEGIN IMMEDIATE") else { misses += 1; return 0 }
        // (With them go the first names of the renamed ones among them: put gives each play that comes back its own again.)
        for sql in ["DELETE FROM plays WHERE uts >= ? AND uts <= ?", "DELETE FROM spelled WHERE uts >= ? AND uts <= ?"] {
            guard let d = prepare(sql) else { continue }
            sqlite3_bind_int64(d, 1, sqlite3_int64(from)); sqlite3_bind_int64(d, 2, sqlite3_int64(to))
            let rc = sqlite3_step(d)
            if rc != SQLITE_DONE { miss(rc, "replace a stretch") }
            sqlite3_finalize(d)
        }
        _ = put(rs)
        if !HistoryFile.changed(db) { misses += 1 }
        guard misses == before, let after = HistoryFile.number(db, "SELECT COUNT(*) FROM plays"), HistoryFile.exec(db, "COMMIT") else {
            sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
            HistoryFile.say("history: a stretch read again was not kept; it stays as it was")
            // (Counted as a miss whatever refused: the launch's names step runs only on a stretch that was kept.)
            if misses == before { misses += 1 }
            return 0
        }
        return after - n
    }
    // What the first read had reached when the app was last open.
    struct Standing: Sendable { var complete = false, pin = 0, total = 0, coveredFrom = Int.max, read = 0; var done: [Bool]?; var years: [Int: Int] = [:] }
    // nil when the file didn't answer: never "nothing read yet" (that began a read of his whole history again).
    func standing() -> Standing? { known { $0.stand() } }
    private func stand() -> Standing {
        var k = Standing()
        k.complete = meta("complete") == "1"
        k.pin = Int(meta("pin") ?? "") ?? 0
        k.total = Int(meta("total") ?? "") ?? 0
        k.coveredFrom = Int(meta("coveredFrom") ?? "") ?? .max
        k.done = meta("done").map { $0.map { $0 == "1" } }
        let cal = Calendar.current
        for (d, n) in dayCounts() { k.read += n; k.years[cal.component(.year, from: LocalDay.date(d)), default: 0] += n }
        return k
    }
    // Plays before a moment, newest first, each with its record's cover (History's "all plays" further down).
    func older(than uts: Int, limit: Int) -> [Row] {
        var out: [Row] = []
        rows("SELECT p.uts, p.artist, p.album, p.track, a.url FROM plays p LEFT JOIN art a ON a.artist = p.artist AND a.album = p.album WHERE p.uts < ? ORDER BY p.uts DESC LIMIT ?", [uts, limit]) {
            out.append(Row(uts: int($0, 0), artist: text($0, 1), album: text($0, 2), track: text($0, 3), image: sqlite3_column_type($0, 4) == SQLITE_NULL ? nil : text($0, 4)))
        }
        return out
    }
    func count() -> Int { var n = 0; rows("SELECT COUNT(*) FROM plays") { n = int($0, 0) }; return n }
    // The catch-up's mark (the newest play up to which every play is kept; nil before the first catch-up of a file) and
    // the newest play in the file; nil if the file refused.
    func caught() -> (mark: Int?, newest: Int?)? { known { (Int($0.meta("caught") ?? ""), $0.newest()) } }
    func newest() -> Int? { var n: Int?; rows("SELECT MAX(uts) FROM plays") { n = sqlite3_column_type($0, 0) == SQLITE_NULL ? nil : int($0, 0) }; return n }
    func dayCounts() -> [Int: Int] { var d: [Int: Int] = [:]; rows("SELECT day, COUNT(*) FROM plays GROUP BY day") { d[int($0, 0)] = int($0, 1) }; return d }
    func hourCounts(since: Int = 0) -> [Int] { var h = [Int](repeating: 0, count: 24); rows("SELECT hour, COUNT(*) FROM plays WHERE uts >= ? GROUP BY hour", [since]) { h[max(0, min(23, int($0, 0)))] = int($0, 1) }; return h }
    func between(_ a: Int, _ b: Int) -> Int { var n = 0; rows("SELECT COUNT(*) FROM plays WHERE uts >= ? AND uts < ?", [a, b]) { n = int($0, 0) }; return n }
    func artists(from: Int, to: Int, limit: Int) -> [(String, Int)] {
        var out: [(String, Int)] = []
        rows("SELECT artist, COUNT(*) c FROM plays WHERE uts >= ? AND uts < ? GROUP BY artist ORDER BY c DESC LIMIT ?", [from, to, limit]) { out.append((text($0, 0), int($0, 1))) }
        return out
    }
    func plays(of artist: String, from: Int, to: Int) -> Int { var n = 0; rows("SELECT COUNT(*) FROM plays WHERE artist = ? AND uts >= ? AND uts < ?", [now(artist), from, to]) { n = int($0, 0) }; return n }
    func firstPlay(of artist: String) -> Int? { var n: Int?; rows("SELECT MIN(uts) FROM plays WHERE artist = ?", [now(artist)]) { n = sqlite3_column_type($0, 0) == SQLITE_NULL ? nil : int($0, 0) }; return n }
    // His most played album by an artist in a window, and its cover if one was ever seen.
    func cover(of artist: String, from: Int = 0) -> (album: String, url: String?)? {
        var album: String?
        rows("SELECT album, COUNT(*) c FROM plays WHERE artist = ? AND uts >= ? AND album != '' GROUP BY album ORDER BY c DESC LIMIT 1", [now(artist), from]) { album = text($0, 0) }
        guard let album else { return nil }
        var url: String?
        rows("SELECT url FROM art WHERE artist = ? AND album = ?", [now(artist), album]) { url = text($0, 0) }
        return (album, url)
    }
    func artURL(_ artist: String, _ album: String) -> String? { var u: String?; rows("SELECT url FROM art WHERE artist = ? AND album = ?", [now(artist), album]) { u = text($0, 0) }; return u }
    // How many calendar months had any music, and each artist heard in at least `min` of them: his canon.
    // Worked out once a day and kept (it moves by a month at a time), so a launch never waits on a scan of every play.
    func canon(share: Double = 0.6) -> (months: Int, names: Set<String>) {
        let today = LocalDay.today
        if let raw = meta("canon"), let d = raw.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           o["day"] as? Int == today, let m = o["months"] as? Int, let n = o["names"] as? [String] { return (m, Set(n)) }
        let asked = misses
        backfillMonths()
        var months = 0
        rows("SELECT COUNT(DISTINCT month) FROM plays") { months = int($0, 0) }
        var names = Set<String>()
        rows("SELECT artist, COUNT(DISTINCT month) m FROM plays GROUP BY artist HAVING m >= ?", [max(1, Int((Double(months) * share).rounded(.up)))]) { names.insert(text($0, 0)) }
        // Kept for the day only if every part of it was answered.
        if misses == asked, let d = try? JSONSerialization.data(withJSONObject: ["day": today, "months": months, "names": Array(names)]), let s = String(data: d, encoding: .utf8) { setMeta("canon", s) }
        return (months, names)
    }
    // Plays kept before months were (none on a phone that started with this build), given theirs once.
    func backfillMonths() {
        var missing = 0
        rows("SELECT COUNT(*) FROM plays WHERE month = 0") { missing = int($0, 0) }
        guard missing > 0, !isReader else { return }
        if !HistoryFile.exec(db, "UPDATE plays SET month = CAST(strftime('%Y', uts, 'unixepoch', 'localtime') AS INTEGER) * 12 + CAST(strftime('%m', uts, 'unixepoch', 'localtime') AS INTEGER) - 1 WHERE month = 0") { misses += 1 }
    }
    // Artists first heard after a moment, with how much since.
    // Kept for the day too: it reads every artist's first play.
    func discoveries(since: Int, minPlays: Int) -> [(String, Int, Int)] {
        let today = LocalDay.today
        if let raw = meta("discoveries"), let d = raw.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           o["day"] as? Int == today, let list = o["list"] as? [[Any]] {
            return list.compactMap { e in e.count == 3 ? (e[0] as? String).flatMap { n in (e[1] as? Int).flatMap { f in (e[2] as? Int).map { (n, f, $0) } } } : nil }
        }
        var out: [(String, Int, Int)] = []
        let asked = misses
        rows("SELECT artist, MIN(uts) f, COUNT(*) c FROM plays GROUP BY artist HAVING f >= ? AND c >= ? ORDER BY c DESC LIMIT 12", [since, minPlays]) { out.append((text($0, 0), int($0, 1), int($0, 2))) }
        if misses == asked, let d = try? JSONSerialization.data(withJSONObject: ["day": today, "list": out.map { [$0.0, $0.1, $0.2] }]), let s = String(data: d, encoding: .utf8) { setMeta("discoveries", s) }
        return out
    }
}

// MARK: - Reading the history in

// The first read: every page of his scrobbles, 200 at a time, newest first, up to four on their way at once within
// Last.fm's pace. The pages are counted back from a moment pinned at the start, so page 731 means the same plays
// tomorrow, and a read left half done (the app closed, the network gone) carries on where it was. Newest first means the
// last few months, which most of what he looks at needs, arrive in the first seconds.
@MainActor @Observable final class HistorySync {
    static let shared = HistorySync()
    private(set) var total = 0                  // scrobbles to read, as Last.fm counted them at the pin
    private(set) var read = 0                   // scrobbles read so far
    private(set) var complete = false
    private(set) var running = false
    private(set) var years: [Int: Int] = [:]   // plays per year read so far: the read draws his years as it goes
    private(set) var coveredFrom: Int = .max    // every play from this moment to now is on the phone
    private(set) var stuckSince: Date?          // the read has been failing since
    @ObservationIgnored var onProgress: (() -> Void)?
    @ObservationIgnored private var done: [Bool] = []
    @ObservationIgnored private var pageOldest: [Int: Int] = [:]
    @ObservationIgnored private var pin = 0

    // What the read had reached, from the last launch: the first frame shows it, not "0%" until the database answers.
    private init() {
        let d = UserDefaults.standard
        if d.bool(forKey: "fresh") { d.removeObject(forKey: "history.state"); return }
        guard let s = d.dictionary(forKey: "history.state") else { return }
        complete = s["complete"] as? Bool ?? false
        total = s["total"] as? Int ?? 0
        read = s["read"] as? Int ?? 0
        coveredFrom = s["coveredFrom"] as? Int ?? .max
        years = ((s["years"] as? [String: Int]) ?? [:]).reduce(into: [:]) { if let y = Int($1.key) { $0[y] = $1.value } }
    }
    private func save() {
        UserDefaults.standard.set(["complete": complete, "total": total, "read": read, "coveredFrom": coveredFrom,
                                   "years": years.reduce(into: [String: Int]()) { $0[String($1.key)] = $1.value }], forKey: "history.state")
    }

    var fraction: Double { total == 0 ? 0 : min(1, Double(read) / Double(total)) }

    func start() {
        guard !running else { return }
        running = true
        caughtUp = false
        level = (false, false)
        Task {
            // The file didn't answer (HistoryDB.standing): nothing is known to have changed, so nothing is told, saved or
            // read again; what the last launch kept stays on the screens, and the next time the app comes forward asks again.
            // What the row in settings says about names, first of all: the standing read next counts the plays as they
            // are then, and plays that arrive in this read are kept as the row says.
            await wantNames()
            guard await load() else { running = false; if again { again = false; start() } else { namesWorking = false }; return }
            await holdNames()
            onProgress?()
            if !complete { await firstRead() }
            if complete { await catchUp() }
            // The last two weeks read again whole: deleted or edited scrobbles leave, and backdated ones (the scrobbler's
            // catch-up) arrive even when newer plays were kept first (function-audit-1214 S5, F3).
            if complete { await recheck(since: Int(Date().timeIntervalSince1970) - 14 * 86400) }
            // Last of all, with the history whole and level with Last.fm: one name per artist (LFMNames.swift).
            await holdNames()
            if complete { await settleNames() }
            running = false
            // The row in settings was changed while this read was under way: once more, for it.
            if again { again = false; start() } else { namesWorking = false }
        }
    }

    // MARK: One name per artist, as Last.fm has it (LFMNames.swift)

    // This launch's catch-up was whole, and the two weeks read again were whole and are what is kept: only then are names
    // looked at, never during a first read or a catch-up, and never on a history that may be missing plays.
    @ObservationIgnored private var level = (caught: false, rechecked: false)
    // How many times names have changed in this launch: what was worked out from the old ones and is held in memory
    // (Charts, the Library) is worked out again.
    private(set) var edition = 0
    @ObservationIgnored var onNames: (() -> Void)?

    // His say (settings, "Last.fm's artist names"): on, artists are kept under the one name Last.fm lists them by; off,
    // every play goes back to the name it was sent with and stays so. Kept in the defaults ("names.off"); the file follows
    // at the start of the next read (wantNames), which the row starts at once.
    private(set) var namesOn = !UserDefaults.standard.bool(forKey: "names.off")
    // For the row itself: the file is being made to follow (putting every play back can take seconds, combining waits on
    // Last.fm), and switched on, whether the combining is still to come (a read that could not finish leaves it for the
    // next). A press meanwhile is taken at once as his say and carried out after the read under way.
    private(set) var namesWorking = false
    private(set) var namesAwaited = false
    @ObservationIgnored private var again = false
    func setNames(on: Bool) {
        guard on != namesOn else { return }
        namesOn = on
        namesWorking = true
        namesAwaited = on && !LastFM.shared.mock      // (the build's stand-in has nothing to combine)
        Names.wanted = on
        UserDefaults.standard.set(!on, forKey: "names.off")
        HistoryFile.say("history: names switched \(on ? "on" : "off") in settings")
        if running { again = true } else { start() }
    }
    private func wantNames() async {
        let d = UserDefaults.standard
        // The build's two switches say the same as the row: put back and left alone (-namesUndo YES), on again (-namesAgain YES).
        if d.bool(forKey: "namesUndo") { d.set(true, forKey: "names.off"); namesOn = false }
        if d.bool(forKey: "namesAgain") { d.set(false, forKey: "names.off"); namesOn = true }
        Names.wanted = namesOn
        let db = HistoryDB.shared
        guard let s = await db.nameState() else { return }
        if !namesOn, !s.off || s.renamed > 0 {
            if await db.undoNames() { HistoryFile.say("history: names put back as they were sent"); await namesChanged() }
        } else if namesOn, s.off {
            if await db.namesOn() { HistoryFile.say("history: names to be as Last.fm has them again") }
        }
    }

    // The names in hand for what is keyed by a name outside the history's file (a pin, a love): Names.hold.
    private func holdNames() async {
        if let b = await HistoryDB.shared.nameBook() { Names.hold(now: b.now, sent: b.sent) }
    }
    private func namesChanged() async {
        await holdNames()
        edition += 1
        save()
        onProgress?()
        onNames?()
    }

    // Once a day at most. Last.fm's own list of his artists is read whole (a thousand a page); it must add up to the plays
    // kept, or nothing is done (a play landed meanwhile: the next launch). The names it lacks are asked about, each once,
    // the answers kept as they come, so a launch that is closed half-way carries on at the next. Then the rule (Names.plan)
    // and one transaction (Names.rename): all of it or nothing.
    func settleNames() async {
        let db = HistoryDB.shared
        guard namesOn, complete, level.caught, level.rechecked, !LastFM.shared.mock else { return }
        guard await db.nameDue() == true else { return }
        var theirs: [String: Int] = [:]
        var page = 1
        while page <= 40 {
            guard let j = try? await LastFM.shared.call("user.gettopartists", ["period": "overall", "limit": "1000", "page": "\(page)"], keep: false, lane: .background) else { return }
            let list = j["topartists"]["artist"].array
            for a in list { if let n = a["playcount"].int, !a["name"].text.isEmpty { theirs[a["name"].text] = n } }
            if page >= (j["topartists"]["@attr"]["totalPages"].int ?? 1) || list.isEmpty { break }
            page += 1
        }
        // His plays by artist, read after the list (on the screens' connection: it reads every play). Each name is judged
        // by its own counts (Names.plan), so a list a play or two behind holds back only the names that play touches.
        guard !theirs.isEmpty, let now = await HistoryDB.reader.nameStand() else { return }
        // (What follows goes over every artist of his: off the main thread, the sums, the names to ask about in order, and
        // the rule itself further down.)
        let lists = theirs
        let look = await Task.detached(priority: .utility) { () -> (sum: Int, adrift: Int, lacking: [String]) in
            // Names renamed before whose plays no longer add up to Last.fm's count for the name they went to: Last.fm may
            // have changed its mind about one of them. Said, not acted on (the row in settings puts everything back).
            let went = Set(now.answers.values.filter { $0.applied == 1 }.map(\.now))
            return (lists.values.reduce(0, +), went.filter { lists[$0] != now.counts[$0] }.count, now.counts.keys.filter { lists[$0] == nil }.sorted())
        }.value
        if look.sum != now.total { HistoryFile.say("history: Last.fm's artists do not add up to the plays kept (\(look.sum - now.total) apart)") }
        if look.adrift > 0 { HistoryFile.say("history: \(look.adrift) names renamed before no longer add up to Last.fm's counts") }
        // A name once renamed that Last.fm lists apart again: no more plays are renamed from it.
        for (was, a) in now.answers where a.applied == 1 && theirs[was] != nil {
            HistoryFile.say("history: Last.fm lists a renamed name apart again; plays under it are no longer renamed")
            await db.nameStop(was)
        }
        var answers = now.answers.reduce(into: [String: String]()) { $0[$1.key] = $1.value.now }
        let at = Int(Date().timeIntervalSince1970)
        var asked = 0, more = false
        var asking = Names.Asking()
        for name in look.lacking {
            // Asked once; a name still not on Last.fm's list a month later is asked about again.
            if let a = now.answers[name], a.applied == 1 || at - a.asked < 30 * 86400 { continue }
            guard asked < 60 else { more = true; break }
            // (Switched off in settings while this waits on the network: no more of it.)
            guard namesOn else { return }
            var to = "", answered = true
            do {
                let j = try await LastFM.shared.call("artist.getcorrection", ["artist": name], keep: false, lane: .background)
                to = j["corrections"]["correction"]["artist"]["name"].string ?? ""
            } catch LFMError.api(let code, _) where Names.isAnswer(apiError: code) {
                // Last.fm answered, and has nothing for the name.
            } catch {
                // Anything else (offline, busy, a failing service) has said nothing about the name: nothing is kept for
                // it and it is passed over, so a name that fails every time does not hold up the ones after it. Three in
                // a row and the asking ends for this launch (Names.Asking).
                answered = false
            }
            asked += 1
            guard answered else { if asking.took(false) { continue } else { break } }
            _ = asking.took(true)
            if to == name { to = "" }
            await db.nameAnswer(was: name, now: to)
            answers[name] = to
        }
        if !asking.whole { HistoryFile.say("history: some names got no answer from Last.fm; asked again at the next launch") }
        let said = answers
        let plan = await Task.detached(priority: .utility) { Names.plan(history: now.counts, lastfm: lists, answers: said) }.value
        var settled = true
        // (Switched off meanwhile: nothing is renamed and the day is not marked. Names.rename looks once more itself.)
        guard namesOn else { return }
        if !plan.pairs.isEmpty {
            if let n = await db.rename(plan.pairs, expect: plan.expect) {
                if n > 0 { HistoryFile.say("history: \(n) names now as Last.fm has them"); await namesChanged() }
            } else { settled = false }
        }
        if !plan.left.isEmpty { HistoryFile.say("history: \(plan.left.count) names Last.fm's list lacks stay as they are") }
        // Looked at for today. With more names to ask, or a rename the file refused (a play that landed meanwhile), the next
        // launch goes on.
        if !more, settled, asking.whole, namesOn { await db.setMeta("namesDay", "\(LocalDay.today)") }
        // What was asked for in settings is done (as far as Last.fm answered; not when it stopped answering).
        if settled, namesOn, !asking.stopped { namesAwaited = false }
    }

    // Whether the history has been read back to a moment (all of it: from 0), for anything that shows a figure of his:
    // before it is, the figure is not known, and "0" or "nothing played" would be false.
    func knows(from: Int) -> Bool { complete || coveredFrom <= from }

    private func load() async -> Bool {
        LaunchLog.mark("history load")
        // Everything read and added up on the database's own thread, then set here in one step (#42: seven trips between it
        // and the main thread, each waiting its turn behind the launch, and thousands of days turned into years in between).
        // Asked again if it is refused (run 185: a refused standing was taken as "nothing read yet", saved, and the whole
        // history read from Last.fm again, with every figure on Home at 0 meanwhile).
        var standing: HistoryDB.Standing?
        for wait in [0.0, 0.5, 2.0] {
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1e9)) }
            standing = await HistoryDB.shared.standing()
            if standing != nil { break }
        }
        guard let k = standing else {
            LaunchLog.mark("history not loaded: the file did not answer")
            HistoryFile.say("history: the file did not answer at launch; left as the last launch knew it")
            return false
        }
        complete = k.complete; pin = k.pin; total = k.total
        coveredFrom = k.complete ? 0 : k.coveredFrom
        if let d = k.done { done = d }
        read = k.read
        if k.read > 0 { years = k.years }
        save()
        LaunchLog.mark("history loaded" + (complete ? "" : coveredFrom == .max ? ", none read yet" : ", part read"))
        return true
    }

    // Off the main thread: two hundred plays a page, up to sixty pages in a re-read (#42).
    private nonisolated static func parse(_ j: J) async -> [Row] {
        j["recenttracks"]["track"].array.compactMap { t in
            guard !t["@attr"]["nowplaying"].bool, let uts = t["date"]["uts"].int else { return nil }
            return Row(uts: uts, artist: t["artist"]["name"].string ?? t["artist"].text, album: t["album"].text, track: t["name"].text, image: Scrobble.bestImage(t["image"]))
        }
    }

    private func firstRead() async {
        let db = HistoryDB.shared
        if pin == 0 || done.isEmpty {
            pin = Int(Clock.now.timeIntervalSince1970)
            // The first page, asked until it comes, however long Last.fm is away: it gave up after eight tries (about
            // two and a half minutes) while the card went on saying "It carries on by itself".
            var first: J?
            var tries = 0
            while first == nil {
                if let j = try? await LastFM.shared.call("user.getrecenttracks", ["limit": "200", "page": "1", "to": "\(pin)"], keep: false, lane: .background) { first = j; break }
                tries += 1
                stuck()
                try? await Task.sleep(nanoseconds: UInt64(min(30, pow(2, Double(tries)))) * 1_000_000_000)
            }
            guard let j = first else { return }
            stuckSince = nil
            let pages = j["recenttracks"]["@attr"]["totalPages"].int ?? 0
            total = j["recenttracks"]["@attr"]["total"].int ?? 0
            done = [Bool](repeating: false, count: max(pages, 0))
            await db.setMeta("pin", "\(pin)"); await db.setMeta("total", "\(total)")
            if pages > 0 { await take(1, await Self.parse(j)) }
            // An account with no plays yet has nothing to read: read in full now, not "reading your history" for ever
            // (with no pages the read could never be called done).
            if pages == 0 {
                complete = true; coveredFrom = 0
                await db.setMeta("complete", "1")
                save()
                onProgress?()
                return
            }
        }
        // The pages still to read, in order; four readers take the next one each as they finish.
        nextPage = 0
        await withTaskGroup(of: Void.self) { g in
            for _ in 0..<4 {
                g.addTask { @MainActor in
                    while let p = self.claim() {
                        var tries = 0
                        while true {
                            if let j = try? await LastFM.shared.call("user.getrecenttracks", ["limit": "200", "page": "\(p)", "to": "\(self.pin)"], keep: false, lane: .background) {
                                await self.take(p, await Self.parse(j)); self.stuckSince = nil; break
                            }
                            tries += 1
                            self.stuck()
                            try? await Task.sleep(nanoseconds: UInt64(min(30, pow(2, Double(tries)))) * 1_000_000_000)
                        }
                    }
                }
            }
        }
        if !done.isEmpty, done.allSatisfy({ $0 }) {
            complete = true; coveredFrom = 0
            await db.setMeta("complete", "1")
            save()
            onProgress?()
        }
    }

    @ObservationIgnored private var nextPage = 0
    private func claim() -> Int? {
        while nextPage < done.count { nextPage += 1; if !done[nextPage - 1] { return nextPage } }
        return nil
    }

    private func stuck() { if stuckSince == nil { stuckSince = Date() } }

    // One page in: kept, counted, drawn into its year, and the stretch read without a gap moved back if it joins up.
    private func take(_ page: Int, _ rows: [Row]) async {
        let db = HistoryDB.shared
        // A page the file would not take is not a page read: left for the next start, never a hole called done.
        let refused = await db.misses
        let added = await db.insert(rows)
        guard await db.misses == refused else { return }
        read += added
        for r in rows { years[Calendar.current.component(.year, from: Date(timeIntervalSince1970: TimeInterval(r.uts))), default: 0] += 1 }
        guard page - 1 < done.count else { return }
        done[page - 1] = true
        pageOldest[page] = rows.map(\.uts).min() ?? pin
        var k = 0
        while k < done.count && done[k] { k += 1 }
        // The pages before the first gap, read whole: everything since the oldest play on the last of them is here.
        if k > 0, let oldest = pageOldest[k] ?? (k == done.count ? 0 : nil) { coveredFrom = k == done.count ? 0 : min(coveredFrom, oldest) }
        if page % 8 == 0 || k == done.count {
            save()
            await db.setMeta("done", String(done.map { $0 ? "1" : "0" }))
            if coveredFrom != .max { await db.setMeta("coveredFrom", "\(coveredFrom)") }
        }
        onProgress?()
    }

    // After the first read, only what's new since the mark: the newest play up to which every play is kept (CatchUpRun,
    // LFMHistoryFile.swift). The mark is the file's own ("caught"), set from its newest play the first time, and moved
    // only by a catch-up that was whole; whatever else puts plays in the file (a catch-up that failed half-way, the two
    // weeks read again, the plays seen on screen) never moves it, so nothing behind them is ever skipped.
    func catchUp() async {
        let db = HistoryDB.shared
        guard let stand = await db.caught() else { return }
        guard let mark = stand.mark ?? stand.newest else { caughtUp = true; return }
        let refused = await db.misses
        if stand.mark == nil { await db.setMeta("caught", "\(mark)") }
        var run = CatchUpRun(mark: mark)
        var page: Int? = 1
        var away = false
        while let p = page {
            guard let j = try? await LastFM.shared.call("user.getrecenttracks", ["limit": "200", "page": "\(p)", "from": "\(run.from)"], keep: false, lane: .background) else {
                away = true; page = run.took(nil); break
            }
            let rows = await Self.parse(j)
            read += await db.insert(rows)
            let attr = j["recenttracks"]["@attr"]
            page = run.took((rows.map(\.uts), attr["total"].int, attr["totalPages"].int))
        }
        // Not whole (a request failed, an answer came short or without its count), or the file refused a page: what came
        // is kept and the mark stays, so the whole stretch is asked for again. After a request that failed, the next time
        // the app looks at what's on (as before); after answers that all came but fell short of Last.fm's own count, at
        // the next launch, not at every look (the mark is safe either way).
        guard run.whole, await db.misses == refused else {
            // (Last.fm simply not reached at the first page is ordinary and says nothing.)
            if !away || run.page > 1 {
                HistoryFile.say("history: catch-up not whole (page \(run.page), \(run.got) of \(run.total.map { String($0) } ?? "no count")); asked again \(away ? "soon" : "at the next launch")")
            }
            if !away { caughtUp = true }
            if run.got > 0 { save(); onProgress?() }
            return
        }
        if run.mark != mark { await db.setMeta("caught", "\(run.mark)") }
        caughtUp = true
        level.caught = true
        save()
        onProgress?()
    }

    // Everything from `since` to now read again from Last.fm and put in place of what's kept for that stretch; only when
    // every page came, so a failed read never empties a stretch. The scrobbler asks for it after sending backdated plays.
    func recheck(since: Int) async {
        guard complete else { return }
        let to = Int(Date().timeIntervalSince1970)
        var all: [Row] = []
        var page = 1
        var total: Int?
        while page < 60 {
            guard let j = try? await LastFM.shared.call("user.getrecenttracks", ["limit": "200", "page": "\(page)", "from": "\(since)", "to": "\(to)"], keep: false, lane: .background) else { return }
            let rows = await Self.parse(j)
            all += rows
            if page == 1 { total = j["recenttracks"]["@attr"]["total"].int }
            let pages = j["recenttracks"]["@attr"]["totalPages"].int ?? 1
            if page >= pages || rows.isEmpty { break }
            page += 1
        }
        guard page < 60 else { return }
        // An answer with nothing in it, or a page short, is no error to the lines above (a 200 with an empty list passes them
        // all), and this runs at every launch: what it did bring is kept, so a backdated play still arrives, and nothing is
        // taken out. Before, such an answer would have emptied his last two weeks (the streak, the week, "your day", the widgets).
        let kept = await HistoryDB.shared.known { $0.between(since, to + 1) }
        guard let kept, HistoryFile.whole(total: total, got: all.count, kept: kept) else {
            HistoryFile.say("history: the last days read again came short (\(all.count) of \(total.map { String($0) } ?? "no count")); nothing taken out")
            let added = await HistoryDB.shared.insert(all)
            if added != 0 { read += added; save(); onProgress?() }
            return
        }
        let refused = await HistoryDB.shared.misses
        let change = await HistoryDB.shared.replace(from: since, to: to, with: all)
        if await HistoryDB.shared.misses == refused { level.rechecked = true }
        if change != 0 { read = max(0, read + change); save(); onProgress?() }
    }

    // Plays the app saw arrive while it was open. Only once the history has caught up since the last opening: the
    // catch-up starts from the newest play kept, so the screen's newest plays going in first moved that point past
    // everything played while the app was closed, and those plays never came (a hole in the streak and the counts after
    // a few days away). Until then the catch-up brings them itself; if it couldn't, it's tried again from here.
    @ObservationIgnored private var caughtUp = false
    func keep(_ s: [Scrobble]) async {
        guard complete, caughtUp else {
            if complete, !running { start() }
            return
        }
        let rows = s.compactMap { x -> Row? in x.date.map { Row(uts: Int($0.timeIntervalSince1970), artist: x.artist, album: x.album, track: x.title, image: x.image) } }
        read += await HistoryDB.shared.insert(rows)
    }
}

// MARK: - What it says about him

struct ArtistCount: Identifiable, Hashable, Sendable, Codable { var id: String { name }; let name: String; let plays: Int; var album: String = ""; var image: String? = nil; var isNew = false; var first: Int? = nil }

struct Band: Sendable, Codable { let lo: Int; let mid: Int; let hi: Int }
struct Pace: Sendable, Codable {
    let days: Int                     // days of this week so far, today included
    let now: Int                      // plays this week so far
    let usual: Int                    // the median of the weeks before at the same moment
    let weeks: Int                    // how many weeks before it was measured against
    let thisWeek: [Int]               // plays by day, cumulative, through today
    let usualBand: [Band]             // the weeks before, cumulative by day: middle half and median
    let lastWeek: [Int]
    var delta: Double { usual == 0 ? 0 : Double(now - usual) / Double(usual) }
}

// The artists that are always there: heard in at least six of every ten months he's listened, and how much of this
// week went to them.
struct Canon: Sendable, Codable {
    let artists: Int
    let months: Int
    let weekPlays: Int
    let weekTotal: Int
    let thisWeek: [ArtistCount]       // the canon's artists heard in the last seven days, most played first
    var share: Double { weekTotal == 0 ? 0 : Double(weekPlays) / Double(weekTotal) }
}

struct Rising: Sendable, Codable {
    let artist: String
    let album: String
    let image: String?
    let weekShare: Double             // of his plays in the last seven days
    let yearShare: Double             // of his plays in the year before that
    let weekPlays: Int
}

struct Insights: Sendable, Codable {
    var coveredFrom = Int.max
    var complete = false
    var days: [Int: Int] = [:]
    var streak: Int?
    var best: Int?
    var pace: Pace?
    var rising: Rising?
    var week: [ArtistCount] = []
    var discoveries: [ArtistCount] = []
    var hours: [Int] = []             // all his plays by hour of the day
    var hoursWeek: [Int] = []         // the last seven days by hour
    var dayStart = 6                  // his quietest hour: where his day begins
    var canon: Canon?
    // His seven and thirty days one stretch earlier, up to the same time of day (LocalDay.before, the one rule): what the
    // week and month tiles set their figure against, the same plays the report they open and Charts count. Checked on his
    // real history 12-23: the tile counted seven whole days before, the report the same length back from the first
    // midnight, Charts the rule, so one week read as three different changes. nil until that stretch is read (and in a
    // copy kept by a build before this): then the tile says no change at all.
    var weekBefore: Int? = nil
    var monthBefore: Int? = nil

    // The last worked out, kept, so the first frame of a launch shows them; they're worked out again behind it.
    static var file: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(LastFM.shared.mock ? "insights-mock.json" : "insights.json") }
    static func kept() -> Insights? {
        if UserDefaults.standard.bool(forKey: "fresh") { return nil }
        return (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Insights.self, from: $0) }
    }
    func keep() { if let d = try? JSONEncoder().encode(self) { try? d.write(to: Insights.file, options: .atomic) } }

    // Whether every one of his last `days` days is read: only then is a week's or a month's figure known (before, a tile
    // shows its picture and no number: "0" would be false).
    func knows(days n: Int) -> Bool { complete || (coveredFrom != .max && LocalDay.key(coveredFrom) <= LocalDay.today - n) }

    // nil when the file refused any part of it: what was known before stays (never a week of 0).
    static func work(coveredFrom: Int, complete: Bool) async -> Insights? {
        let db = HistoryDB.shared
        let refused = await db.misses
        let s = await worked(coveredFrom: coveredFrom, complete: complete)
        return await db.misses == refused ? s : nil
    }
    private static func worked(coveredFrom: Int, complete: Bool) async -> Insights {
        let db = HistoryDB.shared
        var s = Insights(coveredFrom: coveredFrom, complete: complete)
        guard coveredFrom != .max else { return s }
        let now = Int(Clock.now.timeIntervalSince1970)
        let cal = Calendar.current
        s.days = await db.dayCounts()
        // His clock: all of it, and the last seven days. His day starts at its quietest hour (a night owl's midnight is
        // the middle of his evening), once there's enough to know.
        s.hours = await db.hourCounts()
        s.hoursWeek = await db.hourCounts(since: LocalDay.last(days: 7, now: now).from)
        let b7 = LocalDay.before(days: 7, now: now), b30 = LocalDay.before(days: 30, now: now)
        if complete || coveredFrom <= b7.from { s.weekBefore = await db.between(b7.from, b7.to) }
        if complete || coveredFrom <= b30.from { s.monthBefore = await db.between(b30.from, b30.to) }
        if s.hours.reduce(0, +) > 2000, let q = s.hours.indices.min(by: { s.hours[$0] < s.hours[$1] }) { s.dayStart = q }
        let today = LocalDay.today
        let coveredDay = complete ? Int.min : LocalDay.key(coveredFrom) + 1

        // The streak: days in a row with something played, counting today once it has a play, or from yesterday until
        // it does (it isn't broken until the day is over). Known once the day it began after is read.
        var d = (s.days[today] ?? 0) > 0 ? today : today - 1
        var run = 0
        while (s.days[d] ?? 0) > 0 && d >= coveredDay { run += 1; d -= 1 }
        if d >= coveredDay { s.streak = run }
        if complete {
            var best = 0, cur = 0, last = Int.min
            for k in s.days.keys.sorted() where (s.days[k] ?? 0) > 0 { cur = k == last + 1 ? cur + 1 : 1; best = max(best, cur); last = k }
            s.best = best
        }

        // This week against his usual: each of the eight weeks before, measured to the same moment of its week.
        if let ws = cal.dateInterval(of: .weekOfYear, for: Clock.now)?.start {
            let start = Int(ws.timeIntervalSince1970)
            let elapsed = now - start
            let wsDay = LocalDay.key(start)
            let daysIn = max(1, min(7, today - wsDay + 1))
            var weeksBefore: [(Int, [Int])] = []
            for k in 1...8 {
                guard let b = cal.date(byAdding: .weekOfYear, value: -k, to: ws) else { continue }
                let bs = Int(b.timeIntervalSince1970)
                guard complete || bs >= coveredFrom else { break }
                let atMoment = await db.between(bs, bs + elapsed)
                let bDay = LocalDay.key(bs)
                var cum: [Int] = [], acc = 0
                for i in 0..<7 { acc += s.days[bDay + i] ?? 0; cum.append(acc) }
                weeksBefore.append((atMoment, cum))
            }
            if weeksBefore.count >= 4 {
                var cum: [Int] = [], acc = 0
                for i in 0..<daysIn { acc += s.days[wsDay + i] ?? 0; cum.append(acc) }
                let moments = weeksBefore.map(\.0).sorted()
                let band = (0..<7).map { i -> Band in
                    let v = weeksBefore.map { $0.1[i] }.sorted()
                    return Band(lo: v[v.count / 4], mid: v[v.count / 2], hi: v[(v.count * 3) / 4])
                }
                s.pace = Pace(days: daysIn, now: await db.between(start, now + 1), usual: moments[moments.count / 2], weeks: weeksBefore.count,
                              thisWeek: cum, usualBand: band, lastWeek: weeksBefore[0].1)
            }
        }

        // This week's artists, the last seven days rolling, and the one taking over: a much bigger share of the week
        // than of the year before it.
        let weekFrom = LocalDay.last(days: 7, now: now).from
        if complete || coveredFrom <= weekFrom {
            let top = await db.artists(from: weekFrom, to: now + 1, limit: 20)
            let weekTotal = await db.between(weekFrom, now + 1)
            var list: [ArtistCount] = []
            for (name, n) in top {
                let c = await db.cover(of: name, from: weekFrom)
                list.append(ArtistCount(name: name, plays: n, album: c?.album ?? "", image: c?.url))
            }
            let yearFrom = weekFrom - 365 * 86400
            if complete || coveredFrom <= yearFrom, weekTotal > 0 {
                let yearTotal = await db.between(yearFrom, weekFrom)
                var best: (Rising, Double)?
                for a in list.prefix(10) where a.plays >= 15 {
                    let share = Double(a.plays) / Double(weekTotal)
                    let usual = yearTotal == 0 ? 0 : Double(await db.plays(of: a.name, from: yearFrom, to: weekFrom)) / Double(yearTotal)
                    let lift = share / max(usual, 0.002)
                    guard share >= 0.08, lift >= 3 else { continue }
                    let score = share * log(lift)
                    if score > (best?.1 ?? 0) { best = (Rising(artist: a.name, album: a.album, image: a.image, weekShare: share, yearShare: usual, weekPlays: a.plays), score) }
                }
                s.rising = best?.0
            }
            // First heard in the last month, and played enough to count: only with the whole history read, since a first
            // play is only first if nothing older exists.
            if complete {
                let found = await db.discoveries(since: now - 30 * 86400, minPlays: 8)
                let newNames = Set(found.map(\.0))
                for i in list.indices where newNames.contains(list[i].name) { list[i].isNew = true }
                for (name, first, n) in found.prefix(6) {
                    let c = await db.cover(of: name)
                    s.discoveries.append(ArtistCount(name: name, plays: n, album: c?.album ?? "", image: c?.url, isNew: true, first: first))
                }
            }
            if complete, weekTotal > 0 {
                let (months, names) = await db.canon()
                if months >= 6, !names.isEmpty {
                    let mine = list.filter { names.contains($0.name) }
                    var inCanon = 0
                    for (name, n) in await db.artists(from: weekFrom, to: now + 1, limit: 400) where names.contains(name) { inCanon += n }
                    s.canon = Canon(artists: names.count, months: months, weekPlays: inCanon, weekTotal: weekTotal, thisWeek: mine)
                }
            }
            s.week = list
        }
        return s
    }
}
