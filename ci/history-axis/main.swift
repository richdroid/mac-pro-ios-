// The history charts' time axis, tested on its own (Sources/HistoryAxis.swift):
//   swiftc Sources/HistoryAxis.swift ci/history-axis/main.swift -o /tmp/history-axis-test && /tmp/history-axis-test
import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FAIL: " + what) } else { print("ok: " + what) } }

func cal(_ tz: String) -> Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: tz)!; return c }
func at(_ c: Calendar, _ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int) -> Date {
    c.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
}
// Labels as read: the narrow no-break space iOS puts before AM/PM compared as a space.
extension HistoryAxis.Tick { var text: String? { label.map { $0.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ") } } }
let us = Locale(identifier: "en_US"), gb = Locale(identifier: "en_GB")
let ny = cal("America/New_York")

func run(_ name: String, end: Date, hours: Int, width: Double = 330, c: Calendar = ny, locale: Locale = us) -> [HistoryAxis.Tick] {
    let t = HistoryAxis.ticks(domain: end.addingTimeInterval(-Double(hours) * 3600)...end, hours: hours, width: width, calendar: c, locale: locale)
    print(name + ": " + t.map { "\($0.text ?? "(no label)")" }.joined(separator: ", "))
    return t
}
func round(_ t: [HistoryAxis.Tick], every minutes: Int, c: Calendar = ny) -> Bool {
    t.allSatisfy { let m = c.component(.minute, from: $0.date), h = c.component(.hour, from: $0.date), s = c.component(.second, from: $0.date)
        return s == 0 && (minutes < 60 ? m % minutes == 0 : m == 0 && h % (minutes / 60) == 0) }
}

// 1 hour ending 12:04 AM: 11:15, 11:30, 11:45, 12 AM (the hour reads with AM/PM, the quarters without).
let a = run("1 h to 12:04 AM", end: at(ny, 2026, 12, 22, 0, 4), hours: 1)
check(round(a, every: 15), "1 h ticks on quarter hours")
check(a.compactMap(\.text) == ["11:15", "11:30", "11:45", "12 AM"], "1 h labels 11:15 11:30 11:45 12 AM")

// 1 hour ending 11:59 PM: 11 PM, 11:15, 11:30, 11:45; the 11 PM line at 1 min from the start would be cut: no label there.
let b = run("1 h to 11:59 PM", end: at(ny, 2026, 12, 21, 23, 59), hours: 1)
check(round(b, every: 15), "1 h to 11:59 PM on quarter hours")
check(b.map(\.date) == [at(ny, 2026, 12, 21, 23, 0), at(ny, 2026, 12, 21, 23, 15), at(ny, 2026, 12, 21, 23, 30), at(ny, 2026, 12, 21, 23, 45)], "1 h to 11:59 PM: 11:00, :15, :30, :45 lines")
check(b[0].label == nil && b.dropFirst().compactMap(\.text) == ["11:15", "11:30", "11:45"], "the line at the very start keeps its line, loses its label")

// Ending on a round time: the line at "now" itself is at the trailing edge, so its label would be cut: line kept, no label.
let r = run("1 h to 11:30 PM", end: at(ny, 2026, 12, 21, 23, 30), hours: 1)
check(r.first?.date == at(ny, 2026, 12, 21, 22, 30) && r.last?.date == at(ny, 2026, 12, 21, 23, 30), "round end: lines at both edges")
check(r.first?.label == nil && r.last?.label == nil, "round end: edge labels dropped")
check(r.dropFirst().dropLast().compactMap(\.text) == ["10:45", "11 PM", "11:15"], "round end: middle labels")
// The label nearest now, where it fits, is kept.
let n = run("1 h to 11:52 PM", end: at(ny, 2026, 12, 21, 23, 52), hours: 1)
check(n.last?.label == "11:45", "the line nearest now (7 min back) keeps its label")

// 6 hours: two-hourly when narrow, hourly when wide; 24 hours: 12 AM, 6 AM, 12 PM, 6 PM.
let s = run("6 h to 12:04 AM, narrow", end: at(ny, 2026, 12, 22, 0, 4), hours: 6)
check(round(s, every: 120), "6 h narrow on even hours")
check(s.compactMap(\.text) == ["8 PM", "10 PM"] && s.last?.label == nil, "6 h narrow labels; 12 AM, 4 min from now, would be cut: line only")
let w = run("6 h to 12:04 AM, wide", end: at(ny, 2026, 12, 22, 0, 4), hours: 6, width: 480)
check(round(w, every: 60) && w.count == 6, "6 h wide hourly")
let d = run("24 h to 11:59 PM", end: at(ny, 2026, 12, 21, 23, 59), hours: 24)
check(round(d, every: 360), "24 h on 6-hourly times")
check(d.compactMap(\.text) == ["6 AM", "12 PM", "6 PM"], "24 h labels 6 AM 12 PM 6 PM")
let d2 = run("24 h to 12:04 AM", end: at(ny, 2026, 12, 22, 0, 4), hours: 24)
check(d2.compactMap(\.text) == ["6 AM", "12 PM", "6 PM"] && d2.count == 4, "24 h to 12:04 AM: 12 AM line at the edge, its label cut")

// Across DST (New York: 2 AM -> 3 AM on 2026-03-08, 2 AM -> 1 AM on 2026-11-01): still on round local times.
let spring = run("6 h across spring forward", end: at(ny, 2026, 3, 8, 5, 10), hours: 6)
check(round(spring, every: 120), "spring forward: round local hours")
check(spring.compactMap(\.text) == ["12 AM", "4 AM"], "spring forward labels (2 AM doesn't exist that night)")
let fall = run("1 h across fall back", end: at(ny, 2026, 11, 1, 1, 40).addingTimeInterval(3600), hours: 1)
check(round(fall, every: 15), "fall back: quarter hours")
check(Set(fall.map(\.date)).count == fall.count, "fall back: no line twice")
check(fall.compactMap(\.text).allSatisfy { !$0.hasPrefix("0") }, "fall back: 12-hour labels never padded (1:45, not 01:45)")
let fall24 = run("24 h across fall back", end: at(ny, 2026, 11, 1, 12, 30), hours: 24)
check(round(fall24, every: 360), "fall back 24 h: 6-hourly local times")

// A 24-hour clock: "23:15", "00:00".
let g = run("1 h to 12:04 AM, en_GB", end: at(cal("Europe/London"), 2026, 12, 22, 0, 4), hours: 1, c: cal("Europe/London"), locale: gb)
check(g.compactMap(\.text) == ["23:15", "23:30", "23:45", "00:00"], "24-hour clock labels")
// A half-hour time zone (India): still on its own quarter hours.
let i = run("1 h, Asia/Kolkata", end: at(cal("Asia/Kolkata"), 2026, 12, 22, 0, 4), hours: 1, c: cal("Asia/Kolkata"))
check(round(i, every: 15, c: cal("Asia/Kolkata")), "half-hour zone: local quarter hours")

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
