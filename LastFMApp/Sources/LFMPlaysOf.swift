import Foundation
import SQLite3

// How often he has played something Last.fm names, whatever capitals it names it in (Foundation and SQLite only, so
// ci/lfm-rules-test.sh tests it).
//
// The file's indexes mind the case, so "artist = ? COLLATE NOCASE" can use none of them: each such question went through every
// play he has, 75 to 160 ms on 226,000 of them, and an artist's page asked ten to fifty, one after another on the
// connection everything else he opens waits for (the code review after run 198). So the names come first: every way an artist
// is written in his plays, read by stepping from one name to the next along the index (a thousand steps, not 226,000 rows)
// and kept while the file is unchanged. Then each question is asked under the names as they are kept, which the indexes answer.
// Case is told as Swift tells it, accented letters too ("BJÖRK" is "Björk"); SQLite's NOCASE knows only a to z.
enum PlaysOf {
    enum Column: String { case album, track }

    // Every artist in his plays: the name in small letters, and each way it is written there. nil when the file refused.
    static func spellings(_ db: OpaquePointer?) -> [String: [String]]? {
        var out: [String: [String]] = [:]
        let ok = each(db, """
            WITH RECURSIVE a(x) AS (SELECT MIN(artist) FROM plays UNION ALL SELECT (SELECT MIN(artist) FROM plays WHERE artist > a.x) FROM a WHERE a.x IS NOT NULL)
            SELECT x FROM a WHERE x IS NOT NULL
            """, []) { let n = text($0, 0); out[n.lowercased(), default: []].append(n) }
        return ok ? out : nil
    }
    // His plays of the artist written these ways.
    static func plays(_ db: OpaquePointer?, artist written: [String]) -> Int? {
        var n = 0
        for w in written { guard each(db, "SELECT COUNT(*) FROM plays WHERE artist = ?", [w], { n += Int(sqlite3_column_int64($0, 0)) }) else { return nil } }
        return n
    }
    // His plays of each of that artist's songs or albums, by its name in small letters: one look along the artist's own part of
    // the index, whether one song is asked for or fifty.
    static func each(_ column: Column, _ db: OpaquePointer?, artist written: [String]) -> [String: Int]? {
        var out: [String: Int] = [:]
        for w in written {
            guard each(db, "SELECT \(column.rawValue), COUNT(*) FROM plays WHERE artist = ? GROUP BY \(column.rawValue)", [w], { out[text($0, 0).lowercased(), default: 0] += Int(sqlite3_column_int64($0, 1)) }) else { return nil }
        }
        return out
    }

    private static func text(_ s: OpaquePointer, _ i: Int32) -> String { sqlite3_column_text(s, i).map { String(cString: $0) } ?? "" }
    private static func each(_ db: OpaquePointer?, _ sql: String, _ binds: [String], _ row: (OpaquePointer) -> Void) -> Bool {
        var s: OpaquePointer?
        defer { sqlite3_finalize(s) }
        guard db != nil, HistoryFile.check(sqlite3_prepare_v2(db, sql, -1, &s, nil), db, String(sql.prefix(48))), let s else { return false }
        for (i, b) in binds.enumerated() { sqlite3_bind_text(s, Int32(i + 1), b, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        var rc = sqlite3_step(s)
        while rc == SQLITE_ROW { row(s); rc = sqlite3_step(s) }
        return HistoryFile.check(rc, db, String(sql.prefix(48)))
    }
}
