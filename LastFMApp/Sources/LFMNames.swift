import Foundation
import SQLite3

// One name per artist, as Last.fm has it.
//
// user.getrecenttracks gives every play the artist's name as it was scrobbled; Last.fm's own lists (his library, his
// charts on the site) file some of those names under another one (a correction: "A" is listed as "B"). On a long
// history that is a few dozen names, the count of artists a little higher than Last.fm's, and now and then one of the
// most played standing as two rows where Last.fm shows one.
//
// The rule, all of it:
//   - only a name his history has and Last.fm's own list of his artists (user.gettopartists, overall) lacks is asked
//     about, of artist.getcorrection, once (the answer is kept, "none" too);
//   - the names that Last.fm files under one other name are taken together, and only when his plays under them and under
//     that name add up to Last.fm's own count for it, exactly. Anything else is left as it is;
//   - the plays are renamed in one transaction, each with the name it was sent under kept beside it (`spelled`), so the
//     whole thing can be put back (Names.undo); a failure at any step leaves the file as it was;
//   - plays that come later under a renamed name are kept under the new one, with theirs beside them the same way
//     (HistoryFile.put), and the two weeks read again at every launch are compared by the names they were sent under
//     (HistoryFile.holds), so nothing is taken out and put back because of a rename;
//   - what is sent to Last.fm does not change: the scrobbler never reads the history, and a love is sent under the name
//     the song was last scrobbled with (Names.sent).
//
// Foundation and SQLite only: the rules are tested on their own (LastFMApp/Tests).
private let TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

enum Names {
    // MARK: The rule

    struct Plan {
        var pairs: [(was: String, now: String)] = []      // to rename
        var expect: [String: Int] = [:]                    // each name they go to, and Last.fm's count for it
        var left: [(name: String, why: String)] = []       // names Last.fm's list lacks that stay as they are
    }
    // history: his plays by artist as kept. lastfm: Last.fm's own list of his artists with its counts. answers: what
    // artist.getcorrection said for a name ("" for none; no entry: not asked yet).
    static func plan(history: [String: Int], lastfm: [String: Int], answers: [String: String]) -> Plan {
        var plan = Plan()
        var groups: [String: [String]] = [:]
        for name in history.keys.sorted() where lastfm[name] == nil {
            guard let to = answers[name] else { plan.left.append((name, "not asked yet")); continue }
            if to.isEmpty || to == name { plan.left.append((name, "Last.fm has no other name for it")); continue }
            groups[to, default: []].append(name)
        }
        for (to, names) in groups.sorted(by: { $0.key < $1.key }) {
            guard let theirs = lastfm[to] else { names.forEach { plan.left.append(($0, "Last.fm's list does not have the name it gave")) }; continue }
            let ours = (history[to] ?? 0) + names.reduce(0) { $0 + (history[$1] ?? 0) }
            guard ours == theirs else { names.forEach { plan.left.append(($0, "the counts do not add up (\(ours) here, \(theirs) at Last.fm)")) }; continue }
            names.forEach { plan.pairs.append(($0, to)) }
            plan.expect[to] = theirs
        }
        return plan
    }

    // MARK: The file

    static let tables = [
        // A name Last.fm was asked about: what it files it under ("" for nothing), when it was asked, and whether his plays
        // under it have been renamed (1), or were and Last.fm has since listed the name apart again (2: no more are).
        "CREATE TABLE IF NOT EXISTS names(was TEXT PRIMARY KEY, now TEXT NOT NULL, asked INTEGER NOT NULL, applied INTEGER NOT NULL DEFAULT 0) WITHOUT ROWID",
        // A renamed play (by its key in `plays` as it is now) and the name it was sent under.
        "CREATE TABLE IF NOT EXISTS spelled(uts INTEGER NOT NULL, artist TEXT NOT NULL, track TEXT NOT NULL, was TEXT NOT NULL, PRIMARY KEY(uts, artist, track)) WITHOUT ROWID",
    ]

    // One statement with its texts and numbers bound, run to its end. false when the file refused.
    @discardableResult static func run(_ db: OpaquePointer?, _ sql: String, _ binds: [Any] = []) -> Bool {
        var s: OpaquePointer?
        defer { sqlite3_finalize(s) }
        guard db != nil, HistoryFile.check(sqlite3_prepare_v2(db, sql, -1, &s, nil), db, String(sql.prefix(48))) else { return false }
        bind(s, binds)
        var rc = sqlite3_step(s)
        while rc == SQLITE_ROW { rc = sqlite3_step(s) }
        return HistoryFile.check(rc, db, String(sql.prefix(48)))
    }
    static func number(_ db: OpaquePointer?, _ sql: String, _ binds: [Any]) -> Int? {
        var s: OpaquePointer?
        defer { sqlite3_finalize(s) }
        guard db != nil, HistoryFile.check(sqlite3_prepare_v2(db, sql, -1, &s, nil), db, String(sql.prefix(48))) else { return nil }
        bind(s, binds)
        let rc = sqlite3_step(s)
        guard rc == SQLITE_ROW else { HistoryFile.check(rc, db, String(sql.prefix(48))); return nil }
        return Int(sqlite3_column_int64(s, 0))
    }
    // Rows of texts (and numbers as texts); nil when the file refused or the read was cut short.
    static func texts(_ db: OpaquePointer?, _ sql: String, _ binds: [Any] = [], quiet: Bool = false) -> [[String]]? {
        var s: OpaquePointer?
        defer { sqlite3_finalize(s) }
        guard db != nil else { return nil }
        let rc0 = sqlite3_prepare_v2(db, sql, -1, &s, nil)
        guard quiet ? rc0 == SQLITE_OK : HistoryFile.check(rc0, db, String(sql.prefix(48))) else { return nil }
        bind(s, binds)
        var out: [[String]] = []
        let n = sqlite3_column_count(s)
        var rc = sqlite3_step(s)
        while rc == SQLITE_ROW {
            out.append((0..<n).map { i in sqlite3_column_text(s, i).map { String(cString: $0) } ?? "" })
            rc = sqlite3_step(s)
        }
        guard quiet ? rc == SQLITE_DONE : HistoryFile.check(rc, db, String(sql.prefix(48))) else { return nil }
        return out
    }
    private static func bind(_ s: OpaquePointer?, _ binds: [Any]) {
        for (i, b) in binds.enumerated() {
            if let n = b as? Int { sqlite3_bind_int64(s, Int32(i + 1), sqlite3_int64(n)) }
            else if let t = b as? String { sqlite3_bind_text(s, Int32(i + 1), t, -1, TRANSIENT) }
        }
    }

    // The names whose plays are kept under another (was: now). nil when the file did not answer (asked quietly: a
    // connection that could not read them goes on with the ones it knew, and asks again).
    static func applied(_ db: OpaquePointer?) -> [String: String]? {
        texts(db, "SELECT was, now FROM names WHERE applied = 1", quiet: true).map { rows in rows.reduce(into: [:]) { $0[$1[0]] = $1[1] } }
    }
    // Everything Last.fm has been asked: the name it gave ("" for none), when, and whether it is applied.
    static func answers(_ db: OpaquePointer?) -> [String: (now: String, asked: Int, applied: Int)]? {
        texts(db, "SELECT was, now, asked, applied FROM names").map { rows in rows.reduce(into: [:]) { $0[$1[0]] = ($1[1], Int($1[2]) ?? 0, Int($1[3]) ?? 0) } }
    }
    // An answer kept (a name already renamed keeps what it was renamed to).
    @discardableResult static func answer(_ db: OpaquePointer?, was: String, now: String, at: Int) -> Bool {
        run(db, "INSERT INTO names(was, now, asked) VALUES(?1, ?2, ?3) ON CONFLICT(was) DO UPDATE SET now = excluded.now, asked = excluded.asked WHERE applied != 1", [was, now, at])
    }
    // His plays by artist, as kept.
    static func counts(_ db: OpaquePointer?) -> [String: Int]? {
        texts(db, "SELECT artist, COUNT(*) FROM plays GROUP BY artist").map { rows in rows.reduce(into: [:]) { $0[$1[0]] = Int($1[1]) ?? 0 } }
    }
    // A name once renamed that Last.fm lists apart again: plays that come under it from now on keep it. (The ones already
    // renamed stay until they are put back: Names.undo.)
    @discardableResult static func stop(_ db: OpaquePointer?, was: String) -> Bool {
        let ok = run(db, "UPDATE names SET applied = 2 WHERE was = ?1 AND applied = 1", [was])
        if ok { moved() }
        return ok
    }

    // Plays under `was` that would land on a play already kept under `now` (the same song at the same second under both
    // names): such a name is left as it is, with the others that go to the same one.
    static func clashes(_ db: OpaquePointer?, was: String, now: String) -> Int? {
        number(db, "SELECT COUNT(*) FROM plays a JOIN plays b ON b.uts = a.uts AND b.track = a.track AND b.artist = ?2 WHERE a.artist = ?1", [was, now])
    }

    // The plays under each `was` renamed to its `now`, all of them or none: one transaction, each play's first name kept
    // beside it, their covers, lengths and filled albums following, and at the end every name they went to must hold
    // exactly Last.fm's count for it (`expect`) and the file exactly as many plays as before. false: nothing changed.
    static func rename(_ db: OpaquePointer?, _ pairs: [(was: String, now: String)], expect: [String: Int], at: Int = Int(Date().timeIntervalSince1970)) -> Bool {
        let pairs = pairs.filter { $0.was != $0.now }
        guard db != nil, !pairs.isEmpty, HistoryFile.exec(db, "BEGIN IMMEDIATE") else { return false }
        var why = ""
        func work() -> Bool {
            guard let before = HistoryFile.number(db, "SELECT COUNT(*) FROM plays") else { why = "no count"; return false }
            for (was, now) in pairs {
                // The same song at the same second under both names would be one play afterwards: not renamed.
                guard clashes(db, was: was, now: now) == 0 else { why = "two plays would become one"; return false }
                // Plays renamed before (to the name now being renamed) keep their first name and follow; the others get
                // this one as theirs.
                guard run(db, "UPDATE spelled SET artist = ?2 WHERE artist = ?1", [was, now]),
                      run(db, "INSERT OR IGNORE INTO spelled(uts, artist, track, was) SELECT uts, ?2, track, artist FROM plays WHERE artist = ?1", [was, now]),
                      run(db, "UPDATE plays SET artist = ?2 WHERE artist = ?1", [was, now]),
                      run(db, "INSERT OR IGNORE INTO art(artist, album, url) SELECT ?2, album, url FROM art WHERE artist = ?1", [was, now]),
                      run(db, "INSERT OR IGNORE INTO durations(artist, track, secs) SELECT ?2, track, secs FROM durations WHERE artist = ?1", [was, now]),
                      run(db, "INSERT OR IGNORE INTO filled(artist, album) SELECT ?2, album FROM filled WHERE artist = ?1", [was, now]),
                      run(db, "UPDATE names SET now = ?2 WHERE now = ?1 AND applied = 1", [was, now]),
                      run(db, "INSERT INTO names(was, now, asked, applied) VALUES(?1, ?2, ?3, 1) ON CONFLICT(was) DO UPDATE SET now = excluded.now, applied = 1", [was, now, at]),
                      number(db, "SELECT COUNT(*) FROM plays WHERE artist = ?1", [was]) == 0 else { why = "a step was refused"; return false }
            }
            // (A play back under the name it was first sent with is not a renamed play.)
            guard run(db, "DELETE FROM spelled WHERE was = artist") else { why = "a step was refused"; return false }
            for (now, n) in expect {
                guard number(db, "SELECT COUNT(*) FROM plays WHERE artist = ?1", [now]) == n else { why = "a count is not Last.fm's"; return false }
            }
            guard HistoryFile.number(db, "SELECT COUNT(*) FROM plays") == before else { why = "the number of plays changed"; return false }
            // What was worked out from the old names and kept for the day is worked out again.
            guard run(db, "DELETE FROM meta WHERE k IN ('canon', 'discoveries')"), HistoryFile.changed(db) else { why = "a step was refused"; return false }
            return true
        }
        guard work(), HistoryFile.exec(db, "COMMIT") else {
            sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
            HistoryFile.say("history: names not changed (\(why.isEmpty ? "not kept" : why)); everything stays as it was")
            return false
        }
        moved()
        return true
    }

    // Every renamed play back under the name it was sent with, all of them or none, and the renaming switched off
    // (meta "names" = "off") until it is asked for again. The answers stay.
    static func undo(_ db: OpaquePointer?) -> Bool {
        guard db != nil, HistoryFile.exec(db, "BEGIN IMMEDIATE") else { return false }
        func work() -> Bool {
            guard let before = HistoryFile.number(db, "SELECT COUNT(*) FROM plays"),
                  let rows = texts(db, "SELECT uts, artist, track, was FROM spelled") else { return false }
            for r in rows {
                // (A first name whose play is no longer kept changes nothing, and goes with the rest below.)
                guard run(db, "UPDATE plays SET artist = ?4 WHERE uts = ?1 AND artist = ?2 AND track = ?3", [Int(r[0]) ?? 0, r[1], r[2], r[3]]) else { return false }
            }
            return run(db, "DELETE FROM spelled") && run(db, "UPDATE names SET applied = 0 WHERE applied != 0")
                && run(db, "INSERT OR REPLACE INTO meta(k, v) VALUES('names', 'off')")
                && run(db, "DELETE FROM meta WHERE k IN ('canon', 'discoveries')") && HistoryFile.changed(db)
                && HistoryFile.number(db, "SELECT COUNT(*) FROM plays") == before
        }
        guard work(), HistoryFile.exec(db, "COMMIT") else {
            sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
            HistoryFile.say("history: names not put back; everything stays as it was")
            return false
        }
        moved()
        return true
    }

    // For each song of a renamed artist, the name its latest play was sent under, when that is not the name it has now
    // (key: Names.song). What a love sends (Names.sent).
    static func lastSent(_ db: OpaquePointer?) -> [String: String]? {
        texts(db, """
            SELECT p.artist, p.track, COALESCE(s.was, p.artist), MAX(p.uts) FROM plays p
            LEFT JOIN spelled s ON s.uts = p.uts AND s.artist = p.artist AND s.track = p.track
            WHERE p.artist IN (SELECT DISTINCT artist FROM spelled) GROUP BY p.artist, p.track
            """).map { rows in rows.reduce(into: [:]) { if $1[2] != $1[0] { $0[song($1[0], $1[1])] = $1[2] } } }
    }
    static func song(_ artist: String, _ title: String) -> String { (artist + "\u{1}" + title).lowercased() }

    // MARK: The names in hand

    // For what is keyed by a name outside the history's file (a pin on Start, a love): the renamed names and, for each
    // song of theirs, the name it was last sent under. Kept in a small file so they are there at the first frame, and
    // read again from the history at every launch and after every change (HistorySync).
    private static let lock = NSLock()
    private static var gen = 0
    private static var book: (now: [String: String], sent: [String: String])?
    private static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("names.json")
    }
    // How many times the names kept have changed in this launch: each connection to the history reads them again then.
    static var generation: Int { lock.lock(); defer { lock.unlock() }; return gen }
    private static func moved() { lock.lock(); gen += 1; lock.unlock() }
    private static func held() -> (now: [String: String], sent: [String: String]) {
        if let book { return book }
        var b: (now: [String: String], sent: [String: String]) = ([:], [:])
        if let d = try? Data(contentsOf: file), let o = try? JSONDecoder().decode([String: [String: String]].self, from: d) { b = (o["now"] ?? [:], o["sent"] ?? [:]) }
        book = b
        return b
    }
    static func hold(now: [String: String], sent: [String: String]) {
        lock.lock()
        let same = book.map { $0.now == now && $0.sent == sent } ?? false
        book = (now, sent)
        lock.unlock()
        guard !same else { return }
        if now.isEmpty, sent.isEmpty { try? FileManager.default.removeItem(at: file); return }
        if let d = try? JSONEncoder().encode(["now": now, "sent": sent]) { try? d.write(to: file, options: .atomic) }
    }
    // The name an artist's plays are kept under (itself, nearly always).
    static func now(_ artist: String) -> String {
        lock.lock(); defer { lock.unlock() }
        return held().now[artist] ?? artist
    }
    // The name a song of that artist was last scrobbled under: what a love of it is sent with, and keyed by, as before the
    // plays were renamed.
    static func sent(_ artist: String, _ title: String) -> String {
        lock.lock(); defer { lock.unlock() }
        let b = held()
        guard !b.sent.isEmpty else { return artist }
        return b.sent[song(artist, title)] ?? artist
    }
}

extension HistoryFile {
    // The rows themselves, inside whoever's transaction it is (`plays: false`: only their covers' addresses). A play
    // sent under a renamed name (`names`, was: now) is kept under the new one, with the one it came with beside it.
    // Returns how many plays were added and how many steps the file refused.
    static func put(_ db: OpaquePointer?, _ rs: [Row], plays: Bool = true, names: [String: String]) -> (added: Int, refused: Int) {
        guard !rs.isEmpty else { return (0, 0) }
        var p: OpaquePointer?, a: OpaquePointer?, w: OpaquePointer?
        defer { sqlite3_finalize(p); sqlite3_finalize(a); sqlite3_finalize(w) }
        guard db != nil,
              check(sqlite3_prepare_v2(db, "INSERT OR IGNORE INTO plays(uts, artist, album, track, day, hour, month) VALUES(?,?,?,?,?,?,?)", -1, &p, nil), db, "keep plays"),
              check(sqlite3_prepare_v2(db, "INSERT OR IGNORE INTO art(artist, album, url) VALUES(?,?,?)", -1, &a, nil), db, "keep covers") else { return (0, 1) }
        if !names.isEmpty, !check(sqlite3_prepare_v2(db, "INSERT OR IGNORE INTO spelled(uts, artist, track, was) VALUES(?,?,?,?)", -1, &w, nil), db, "keep a first name") { return (0, 1) }
        var added = 0, refused = 0
        for r in rs {
            let artist = names[r.artist] ?? r.artist
            if plays {
                sqlite3_reset(p)
                sqlite3_bind_int64(p, 1, sqlite3_int64(r.uts))
                sqlite3_bind_text(p, 2, artist, -1, TRANSIENT); sqlite3_bind_text(p, 3, r.album, -1, TRANSIENT); sqlite3_bind_text(p, 4, r.track, -1, TRANSIENT)
                let day = LocalDay.key(r.uts)
                sqlite3_bind_int64(p, 5, sqlite3_int64(day)); sqlite3_bind_int64(p, 6, sqlite3_int64(LocalDay.hour(r.uts))); sqlite3_bind_int64(p, 7, sqlite3_int64(LocalDay.month(day)))
                let rc = sqlite3_step(p)
                if rc == SQLITE_DONE {
                    if sqlite3_changes(db) > 0 {
                        added += 1
                        if artist != r.artist {
                            sqlite3_reset(w)
                            sqlite3_bind_int64(w, 1, sqlite3_int64(r.uts))
                            sqlite3_bind_text(w, 2, artist, -1, TRANSIENT); sqlite3_bind_text(w, 3, r.track, -1, TRANSIENT); sqlite3_bind_text(w, 4, r.artist, -1, TRANSIENT)
                            if sqlite3_step(w) != SQLITE_DONE { refused += 1; check(sqlite3_errcode(db), db, "keep a first name") }
                        }
                    }
                } else { refused += 1; check(rc, db, "keep a play") }
            }
            if let u = r.image, !r.album.isEmpty {
                sqlite3_reset(a)
                sqlite3_bind_text(a, 1, artist, -1, TRANSIENT); sqlite3_bind_text(a, 2, r.album, -1, TRANSIENT); sqlite3_bind_text(a, 3, u, -1, TRANSIENT)
                sqlite3_step(a)
            }
        }
        return (added, refused)
    }
}
