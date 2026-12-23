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
        // The offset at that midnight itself, not at midnight in Greenwich: east of it, on the day the clocks change, those differ.
        let near = utc.addingTimeInterval(-TimeInterval(TimeZone.current.secondsFromGMT(for: utc)))
        return utc.addingTimeInterval(-TimeInterval(TimeZone.current.secondsFromGMT(for: near)))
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

// From one month or year to a later one, for a chart's ends. `a...b` stops the app when b comes before a, and the end here is
// the phone's own clock: set back, or read in another time zone on New Year's Eve, it can stand before the newest play kept.
extension LocalDay { static func through(_ a: Int, _ b: Int) -> ClosedRange<Int> { a...max(a, b) } }

// What a report is about: a stretch, the one it is set against, and what they are called. Charts hands over exactly the two it
// counts itself ("7 days" against the same days a week earlier, up to this time of day), so the report's figures are the chart's.
struct Stretch: Hashable, Sendable {
    let from: Int, to: Int
    let prevFrom: Int, prevTo: Int      // none (both 0) for all time
    let name: String
    let before: String                  // "the week before", "the 3 months before"
    // The days in it as he lived them. Counted by dividing its seconds it was a day too many in the week the clocks go back;
    // "past day" is 24 hours, one day though they fall on two.
    var days: Int { to - from <= 86401 ? 1 : max(1, LocalDay.key(to - 1) - LocalDay.key(from) + 1) }
}

// Any stretch he chooses (Richard, 11-11: "u can do whatever like i just wanna pull from the past day or whatever").
extension LocalDay {
    // From the first chosen day's midnight to the midnight after the last, either order; never past `now`.
    static func span(_ a: Int, _ b: Int, now: Int) -> (from: Int, to: Int) {
        let lo = min(a, b), hi = max(a, b)
        return (Int(date(lo).timeIntervalSince1970), min(Int(date(hi + 1).timeIntervalSince1970), now + 1))
    }
    // The last 24 hours, to the second.
    static func pastDay(now: Int) -> (from: Int, to: Int) { (now - 86400, now + 1) }
    // The calendar month before this one, whole.
    static func lastMonth(now: Int) -> (from: Int, to: Int) {
        let cal = Calendar.current, d = Date(timeIntervalSince1970: TimeInterval(now))
        let thisStart = cal.dateInterval(of: .month, for: d)!.start
        let lastStart = cal.date(byAdding: .month, value: -1, to: thisStart)!
        return (Int(lastStart.timeIntervalSince1970), Int(thisStart.timeIntervalSince1970))
    }
    // The days in a calendar month (for the date picker's day column).
    static func daysIn(month: Int, year: Int) -> Int {
        var c = DateComponents(); c.year = year; c.month = month; c.day = 1
        let cal = Calendar(identifier: .gregorian)
        return cal.range(of: .day, in: .month, for: cal.date(from: c)!)!.count
    }
    // A day key from a calendar date, and back.
    static func key(year: Int, month: Int, day: Int) -> Int {
        var c = DateComponents(); c.year = year; c.month = month; c.day = day; c.hour = 12
        return key(Int(Calendar(identifier: .gregorian).date(from: c)!.timeIntervalSince1970))
    }
    static func parts(_ key: Int) -> (year: Int, month: Int, day: Int) {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date(key).addingTimeInterval(43200))
        return (c.year!, c.month!, c.day!)
    }
}

// THE RULE for "this week", "7 days", "30 days" and every "N months" (Richard's apps count as he lives; run 185, second review 10: the
// week tile said 817 and the report it opens 849, because one counted his days and the other rolled 7 x 24 hours back from
// the second it was asked). Everywhere the app says a week or a number of days it means HIS DAYS: today so far and the
// N - 1 whole days before it, from that first day's midnight on his own calendar. "dec 17 - dec 23" chosen by date and
// "7 days" on the 23rd are the same plays. Only "past day" is the last 24 hours to the second (pastDay, his 11-11 words).
// The stretch it is set against is the same days one stretch earlier, up to the same time of day, so a morning is never
// measured against whole days.
extension LocalDay {
    static func last(days n: Int, now: Int) -> (from: Int, to: Int) {
        (Int(date(key(now) - (max(n, 1) - 1)).timeIntervalSince1970), now + 1)
    }
    static func before(days n: Int, now: Int) -> (from: Int, to: Int) {
        let n = max(n, 1), today = key(now)
        let into = now - Int(date(today).timeIntervalSince1970)
        return (Int(date(today - (2 * n - 1)).timeIntervalSince1970), Int(date(today - n).timeIntervalSince1970) + into + 1)
    }
}
