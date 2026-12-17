import Foundation

// Days, hours and months as he lived them, Foundation only, so ci/lfm-rules-test.sh tests them (streaks, the week and
// month reports and the day charts all bucket by these). `today` (on the app's clock) is in LFMHistory.swift.
enum LocalDay {
    // Days since 1970 on his own calendar, and the hour, as he lived them (the zone he was in is the one he's in now;
    // a trip abroad shifts a few hours, never a count).
    static func key(_ uts: Int) -> Int {
        let off = TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(uts)))
        return Int((Double(uts + off) / 86400).rounded(.down))
    }
    static func hour(_ uts: Int) -> Int {
        let off = TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(uts)))
        return ((uts + off) % 86400 + 86400) % 86400 / 3600
    }
    static func date(_ key: Int) -> Date {
        let utc = Date(timeIntervalSince1970: TimeInterval(key) * 86400)
        return utc.addingTimeInterval(-TimeInterval(TimeZone.current.secondsFromGMT(for: utc)))
    }
    // The calendar month of a day (year × 12 + month), by arithmetic (Hinnant's civil-from-days), cheap enough per play.
    static func month(_ key: Int) -> Int {
        let z = key + 719468, era = (z >= 0 ? z : z - 146096) / 146097
        let doe = z - era * 146097, yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100), mp = (5 * doy + 2) / 153
        let m = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (m <= 2 ? 1 : 0)) * 12 + m - 1
    }
}
