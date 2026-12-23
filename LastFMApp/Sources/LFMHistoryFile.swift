import Foundation
import SQLite3

// The history file's connections, opened one way (Foundation and SQLite only, so the rules tests open the file exactly as
// the app does: LastFMApp/Tests/main.swift, "history file").
//
// Run 185, both reviews: Home's week said "0" on flat magenta, Charts "Nothing played in this stretch", the library
// "0 artists", in about a third of the launches. The cause: since the writer's open was taken off the launch (602904f) the
// writer and the two readers reached the file in the same moments, each on its own thread. After the app has been ended
// without closing it (how iOS ends every app), the first to arrive replays the journal under a lock; the others were
// refused at once (SQLITE_BUSY), and a refused question was read as "no rows": a week of nothing, a history "not read
// yet". HistorySync then saved that and read his whole history from Last.fm again.
// Now: every connection waits its turn (5 s at most), the writer is opened before any reader, and whatever SQLite still
// refuses is said in the log and counted (HistoryDB.misses), so a question that wasn't answered is "not known", never 0.
enum HistoryFile {
    // How long a question waits for the file before it gives up, in ms.
    static let patience: Int32 = 5000

    // Whatever SQLite says that isn't "fine", passed on once (the app: its hitch log and the phone's motion log).
    private static let lock = NSLock()
    private static var hear: (String) -> Void = { _ in }
    static func listen(_ f: @escaping (String) -> Void) { lock.lock(); hear = f; lock.unlock() }
    static func say(_ s: String) { lock.lock(); let f = hear; lock.unlock(); f(s) }

    static func fine(_ rc: Int32) -> Bool { rc == SQLITE_OK || rc == SQLITE_DONE || rc == SQLITE_ROW }
    // An answer looked at: said if it isn't fine. True when it is.
    @discardableResult static func check(_ rc: Int32, _ db: OpaquePointer?, _ what: @autoclosure () -> String) -> Bool {
        if fine(rc) { return true }
        let why = db.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? ""
        say("history: \(what()) refused (\(rc) \(why))")
        return false
    }
    @discardableResult static func exec(_ db: OpaquePointer?, _ sql: String) -> Bool {
        check(sqlite3_exec(db, sql, nil, nil, nil), db, String(sql.prefix(48)))
    }

    static let schema = [
        "PRAGMA journal_mode=WAL", "PRAGMA synchronous=NORMAL",
        "CREATE TABLE IF NOT EXISTS plays(uts INTEGER NOT NULL, artist TEXT NOT NULL, album TEXT NOT NULL, track TEXT NOT NULL, day INTEGER NOT NULL, hour INTEGER NOT NULL, PRIMARY KEY(uts, artist, track)) WITHOUT ROWID",
        "CREATE INDEX IF NOT EXISTS plays_artist ON plays(artist, uts)",
        "CREATE INDEX IF NOT EXISTS plays_day ON plays(day)",
        "CREATE TABLE IF NOT EXISTS art(artist TEXT NOT NULL, album TEXT NOT NULL, url TEXT NOT NULL, PRIMARY KEY(artist, album)) WITHOUT ROWID",
        "CREATE TABLE IF NOT EXISTS meta(k TEXT PRIMARY KEY, v TEXT NOT NULL)",
        // Phase 2: albums and tracks read as fast as artists (the library, the pages, the charts), and each track's
        // length as Last.fm gives it, for listening time.
        "CREATE INDEX IF NOT EXISTS plays_album ON plays(artist, album, uts)",
        "CREATE INDEX IF NOT EXISTS plays_track ON plays(artist, track, uts)",
        "CREATE TABLE IF NOT EXISTS durations(artist TEXT NOT NULL COLLATE NOCASE, track TEXT NOT NULL COLLATE NOCASE, secs INTEGER NOT NULL, PRIMARY KEY(artist, track)) WITHOUT ROWID",
        "CREATE TABLE IF NOT EXISTS filled(artist TEXT NOT NULL, album TEXT NOT NULL, PRIMARY KEY(artist, album)) WITHOUT ROWID",
        // One name per artist, as Last.fm has it (LFMNames.swift): two small tables beside the plays.
    ] + Names.tables

    // The one connection that writes: the file made if it isn't there, the journal of a launch that was ended replayed,
    // the tables looked over. nil only if the file can't be opened at all.
    static func openWriter(_ path: String, patience: Int32 = HistoryFile.patience) -> OpaquePointer? {
        var h: OpaquePointer?
        let rc = sqlite3_open_v2(path, &h, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard check(rc, h, "open to write") else { sqlite3_close(h); return nil }
        sqlite3_busy_timeout(h, patience)
        for sql in schema { exec(h, sql) }
        // Each play's month, added to files made before it was kept (asked for at every open it was an error every time).
        var has = false, asked = false
        var s: OpaquePointer?
        if check(sqlite3_prepare_v2(h, "PRAGMA table_info(plays)", -1, &s, nil), h, "table_info") {
            var step = sqlite3_step(s)
            while step == SQLITE_ROW { if sqlite3_column_text(s, 1).map({ String(cString: $0) }) == "month" { has = true }; step = sqlite3_step(s) }
            asked = check(step, h, "table_info")
        }
        sqlite3_finalize(s)
        if asked, !has { exec(h, "ALTER TABLE plays ADD COLUMN month INTEGER NOT NULL DEFAULT 0") }
        return h
    }

    // A connection that only reads (the screens' own, so a chart never waits behind the history being kept). Opened after
    // the writer in the app: a reader can't replay the journal by itself.
    static func openReader(_ path: String, patience: Int32 = HistoryFile.patience) -> OpaquePointer? {
        var h: OpaquePointer?
        let rc = sqlite3_open_v2(path, &h, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil)
        guard check(rc, h, "open to read") else { sqlite3_close(h); return nil }
        sqlite3_busy_timeout(h, patience)
        return h
    }

    // Whether a stretch read again from Last.fm may take the place of what is kept for it (HistorySync.recheck): only an
    // answer that says how many plays the stretch holds and brought every one of them, and never nothing at all in place
    // of plays that are kept. Anything less is added to what is kept, and takes nothing out.
    static func whole(total: Int?, got: Int, kept: Int) -> Bool {
        guard let total, total >= 0, got >= total else { return false }
        return got > 0 || kept == 0
    }

    // One question with one number for its answer; nil when it was refused. (The tests' and the standing's small asks.)
    static func number(_ db: OpaquePointer?, _ sql: String) -> Int? {
        var s: OpaquePointer?
        defer { sqlite3_finalize(s) }
        guard db != nil, check(sqlite3_prepare_v2(db, sql, -1, &s, nil), db, String(sql.prefix(48))) else { return nil }
        let rc = sqlite3_step(s)
        guard rc == SQLITE_ROW else { check(rc, db, String(sql.prefix(48))); return nil }
        return Int(sqlite3_column_int64(s, 0))
    }
}

// One play as Last.fm gives it.
struct Row: Sendable { let uts: Int; let artist: String; let album: String; let track: String; let image: String? }

extension HistoryFile {
    // How many times the plays kept have changed (meta "changes"; 0 in a file from before it was counted). What is counted
    // from all of his plays and kept across launches (the all-time chart: seconds on a long history, at every launch)
    // is counted again only when this has moved. nil when the file refused.
    static func changes(_ db: OpaquePointer?) -> Int? { number(db, "SELECT COALESCE((SELECT CAST(v AS INTEGER) FROM meta WHERE k = 'changes'), 0)") }
    // Said by whoever changes the plays, inside its own transaction.
    @discardableResult static func changed(_ db: OpaquePointer?) -> Bool {
        exec(db, "INSERT INTO meta(k, v) VALUES('changes', '1') ON CONFLICT(k) DO UPDATE SET v = CAST(CAST(v AS INTEGER) + 1 AS TEXT)")
    }
    // Whether the plays kept from one moment to another (both included) are exactly these: the same plays at the same
    // seconds, with the same albums. A play kept under another name than it was sent with (Names) is compared by the one
    // it was sent with, which is the one Last.fm sends again. nil when the file refused.
    static func holds(_ db: OpaquePointer?, from: Int, to: Int, _ rs: [Row]) -> Bool? {
        var s: OpaquePointer?
        defer { sqlite3_finalize(s) }
        guard db != nil, check(sqlite3_prepare_v2(db, "SELECT p.uts, COALESCE(s.was, p.artist), p.album, p.track FROM plays p LEFT JOIN spelled s ON s.uts = p.uts AND s.artist = p.artist AND s.track = p.track WHERE p.uts >= ? AND p.uts <= ?", -1, &s, nil), db, "holds a stretch") else { return nil }
        sqlite3_bind_int64(s, 1, sqlite3_int64(from)); sqlite3_bind_int64(s, 2, sqlite3_int64(to))
        func key(_ uts: Int, _ artist: String, _ album: String, _ track: String) -> String { "\(uts)\u{1}\(artist)\u{1}\(album)\u{1}\(track)" }
        func text(_ i: Int32) -> String { sqlite3_column_text(s, i).map { String(cString: $0) } ?? "" }
        var have = Set<String>()
        var kept = 0
        var rc = sqlite3_step(s)
        while rc == SQLITE_ROW { kept += 1; have.insert(key(Int(sqlite3_column_int64(s, 0)), text(1), text(2), text(3))); rc = sqlite3_step(s) }
        guard check(rc, db, "holds a stretch") else { return nil }
        // (Counted too: a play kept twice, under the name it was sent with and under the one it was renamed to, is one
        // play to the comparison above and two in the file. Then the stretch is put right by being replaced.)
        return kept == have.count && have == Set(rs.map { key($0.uts, $0.artist, $0.album, $0.track) })
    }
}

// One catch-up (HistorySync.catchUp), its rules on their own so they can be tested: what has been played since the mark,
// the newest play up to which every play is known to be kept.
// The mark used to be "the newest play in the file", and the pages come newest first: with pages 1 and 2 kept and page 3
// failed, the newest play had moved past everything on pages 3 to 8, and no later catch-up asked for them (the two
// weeks read again at every launch healed only a hole younger than that). It also stopped after 49 pages and called
// itself done, and took an answer with nothing in it for "nothing new". Now the mark is kept in the file and moves only
// when a catch-up was whole: Last.fm said how many plays there are, every page came, and that many arrived.
struct CatchUpRun {
    // Asked from here (the mark, and one second).
    let from: Int
    private(set) var page = 1
    private(set) var got = 0
    private(set) var total: Int?
    private(set) var newest: Int?
    private(set) var whole = false
    // Far more than any stretch away (400,000 plays); a run that reaches it is not whole.
    static let most = 2000
    init(mark: Int) { from = mark + 1 }
    // A page's answer (nil: the request failed): its plays' times, and what Last.fm said of the stretch. Returns the next
    // page to ask for, or nil when the run is over (`whole` then says how).
    mutating func took(_ a: (uts: [Int], total: Int?, pages: Int?)?) -> Int? {
        guard let a else { return nil }
        if page == 1 { total = a.total }
        got += a.uts.count
        if let m = a.uts.max() { newest = max(newest ?? m, m) }
        // The pages as Last.fm counts them now: plays that arrive while it is read push the oldest onto a further page.
        if a.uts.isEmpty || page >= (a.pages ?? 1) {
            if let total, total >= 0, got >= total { whole = true }
            return nil
        }
        guard page < Self.most else { return nil }
        page += 1
        return page
    }
    // Where the mark stands after this run: moved to the newest play it brought only if it was whole.
    var mark: Int { whole ? max(from - 1, newest ?? 0) : from - 1 }
}
